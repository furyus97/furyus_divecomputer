//
//  WorkoutStartupLedger.swift
//  watch Watch App
//
//  워크아웃(.underwaterDiving) 시작의 단일 판정 원장. 세션은 ObjectIdentifier로만 구별하고 시각은 인자로 받는다(표 테스트용).
//   · 시도마다 토큰 하나. 첫 실패 보고가 토큰을 소모하고, 같은 시도의 다른 채널 보고(didFail·beginCollection·종료 알림)는 무시된다.
//     이것이 없으면 HealthKit 실패 한 번이 시도 둘을 쓰고 재시도 둘을 예약한다.
//   · 지금 시도의 세션이 아닌 세션의 이벤트는 무시된다(세지 않고, 재무장하지 않고, 현재 참조를 지우지 않는다).
//     밀려난 형제·끝낸 세션의 실패가 살아 있는 시도를 죽이지 않게.
//   · beginCollection 실패라도 세션이 돌고 있으면 그 시도는 활성이다(decideCollectionFailure) — 도는 세션을 끊지 않는다.
//   · 서로 다른 maxAttempts개의 시도가 실패하면 그 시리즈가 실패다(.fail). 그 순간 세대를 올려 이 시리즈의 재시도·늦은 성공이
//     아무것도 되살리지 못하게 한다. 다음 시리즈는 WorkoutRetrySchedule이 새 세대로 연다 — 종결 상태는 없다.
//   · 착용자 해제 게이트가 거절한 시도(refuseAttempt)도 세션 없이 그 시리즈를 같은 방식으로 실패로 닫는다.
//   · 활성 세션 자신의 종료/실패(OS 회수)는 재무장이다.
//

import Foundation

nonisolated struct WorkoutStartupLedger: Equatable {
    typealias SessionID = ObjectIdentifier

    /// 발급된 시도 하나. beginCollection 완료·생성 예외·재시도 클로저가 이것을 들고 돌아온다.
    struct Ticket: Equatable {
        let generation: Int
        let attempt: Int
        let token: Int
    }

    enum Phase: String, Equatable {
        case idle, starting, active, failed
    }

    enum IgnoreReason: String, Equatable {
        /// 이미 닫힌(무효화된) 시작 시리즈의 이벤트 — 정지·최종 실패·새 시리즈 뒤에 도착한 것.
        case staleGeneration
        /// 지금 시도의 세션이 아닌 세션이 보낸 이벤트(밀려난 형제·이미 끝낸 세션·지난 시도의 세션).
        case notCurrentSession
        /// 이 시도의 결과는 이미 정해졌다 — 같은 실패의 두 번째 채널 보고, 또는 실패 판정 뒤의 늦은 성공.
        case alreadyDecided
        /// 현재 세션이지만 활성도 아니고 결과가 정해지지 않은 시도도 아닌데 온 종료 알림(방어용 — 구성상 도달하지 않는다).
        case notActive
        /// 보낸 쪽을 알 수 없는 보고(티켓도 세션도 없음).
        case unattributed
    }

    enum Decision: Equatable {
        case ignore(IgnoreReason)
        case retry(nextAttempt: Int)
        case fail
        case activate
        /// 활성 세션을 OS가 회수했다(H10) — 호출부가 재무장 캡 안에서 새 시리즈를 연다.
        case reArm

        var diagText: String {
            switch self {
            case .ignore(let r): return "ignore_\(r.rawValue)"
            case .retry(let n): return "retry\(n)"
            case .fail: return "fail"
            case .activate: return "activate"
            case .reArm: return "rearm"
            }
        }
    }

    let maxAttempts: Int
    private(set) var generation = 0
    private(set) var phase: Phase = .idle
    /// 이 시리즈에서 마지막으로 발급한 시도 번호(0 = 아직 없음).
    private(set) var attempt = 0
    /// 이 시리즈에서 실패로 판정된 **서로 다른** 시도의 수.
    private(set) var failedAttempts = 0
    /// 지금 시도(또는 활성)의 세션.
    private(set) var currentSession: SessionID?
    /// 시작 시리즈가 마지막으로 진전한 시각 — 워치독이 '멈춘 시작'을 가르는 데 쓴다.
    private(set) var progressAt: Date?
    private var lastIssuedToken = 0
    /// 결과가 아직 정해지지 않은 시도의 토큰. nil이면 이미 정해졌다(소모).
    private var liveToken: Int?
    /// 예약된 재시도 번호 — 시도 하나의 실패는 재시도를 하나만 예약한다.
    private var pendingRetryAttempt: Int?

    init(maxAttempts: Int) {
        self.maxAttempts = max(1, maxAttempts)
    }

    func isCurrent(_ session: SessionID) -> Bool { currentSession == session }

    /// 시작 중이면 마지막 진전 뒤 흐른 시간, 아니면 nil.
    func inFlightAge(now: Date) -> TimeInterval? {
        guard phase == .starting else { return nil }
        return max(0, now.timeIntervalSince(progressAt ?? now))
    }

    /// 새 시작 시리즈를 연다. 이전 시리즈의 티켓·예약 재시도·세션 이벤트는 모두 무효가 된다.
    @discardableResult
    mutating func beginSeries(at now: Date) -> Int {
        generation &+= 1
        clearSeries()
        phase = .starting
        progressAt = now
        return generation
    }

    /// 진행 중인 시리즈를 닫는다(워크아웃 정지·센서 정지·워치독 해체). 늦은 콜백과 예약 재시도가 모두 무효가 된다.
    @discardableResult
    mutating func invalidate() -> Int {
        generation &+= 1
        clearSeries()
        phase = .idle
        return generation
    }

    /// 시도를 발급한다. 세대가 맞고, 1번은 새 시리즈의 첫 시도일 때만, 2번 이상은 **그 번호로 예약된 재시도가 있을 때만**.
    ///   → 같은 번호의 재시도가 두 번 와도 세션은 하나만 만들어진다.
    mutating func issueAttempt(generation g: Int, attempt n: Int, at now: Date) -> Ticket? {
        guard isIssuable(generation: g, attempt: n) else { return nil }
        pendingRetryAttempt = nil
        attempt = n
        lastIssuedToken &+= 1
        liveToken = lastIssuedToken
        currentSession = nil
        progressAt = now
        return Ticket(generation: g, attempt: n, token: lastIssuedToken)
    }

    // 발급할 차례인 시도를 거절한다 — 착용자가 수면에서 워터락을 풀어, 새 세션이 그 해제를 되돌릴 수 있다. 그 시리즈는 실패로 닫힌다:
    // 세대를 올려 예약된 재시도·늦은 보고가 아무것도 되살리지 못하게 하고, 다음 시리즈는 재시도 일정이 연다(WorkoutRetrySchedule).
    // issueAttempt가 같은 인자로 발급했을 때만 거절이 성립한다(참). 이미 도는 시도·지난 세대·예약 없는 번호는 거절하지 않는다(거짓).
    mutating func refuseAttempt(generation g: Int, attempt n: Int) -> Bool {
        guard isIssuable(generation: g, attempt: n) else { return false }
        generation &+= 1
        pendingRetryAttempt = nil
        currentSession = nil
        phase = .failed
        progressAt = nil
        return true
    }

    // 세대가 맞고, 진행 중인 시도가 없고, 1번은 새 시리즈의 첫 시도일 때만, 2번 이상은 그 번호로 예약된 재시도가 있을 때만.
    private func isIssuable(generation g: Int, attempt n: Int) -> Bool {
        guard g == generation, phase == .starting, liveToken == nil else { return false }
        if n == 1 { return attempt == 0 && pendingRetryAttempt == nil }
        return pendingRetryAttempt == n
    }

    /// 방금 만든 세션을 발급한 시도에 묶는다. 이 세션만이 이 시도의 성공·실패를 보고할 수 있다.
    @discardableResult
    mutating func bind(_ session: SessionID, to ticket: Ticket) -> Bool {
        guard ticket.generation == generation, ticket.token == liveToken else { return false }
        currentSession = session
        return true
    }

    /// 회수한 워크아웃을 이 시리즈의 활성 세션으로 받는다(시도를 발급하기 전에만).
    mutating func adopt(_ session: SessionID, generation g: Int) -> Bool {
        guard g == generation, phase == .starting, attempt == 0, liveToken == nil, pendingRetryAttempt == nil else {
            return false
        }
        currentSession = session
        phase = .active
        progressAt = nil
        return true
    }

    /// 실패 보고 판정.
    ///   - ticket: beginCollection 완료·세션 생성 예외·HealthKit 사용 불가(발급한 시도를 안다). 델리게이트 didFail은 nil.
    ///   - session: 보낸 세션(didFail·beginCollection). 생성 예외는 nil.
    ///   - retryAllowed: false면 남은 시도가 있어도 시리즈 실패(HealthKit 설정 꺼짐).
    mutating func decideFailure(ticket: Ticket?, session: SessionID?, retryAllowed: Bool, at now: Date) -> Decision {
        guard ticket != nil || session != nil else { return .ignore(.unattributed) }
        if let ticket, ticket.generation != generation { return .ignore(.staleGeneration) }
        if let session, session != currentSession { return .ignore(.notCurrentSession) }
        if phase == .active {
            // 활성 세션 자신의 didFail = OS 회수(H10). 시작 티켓이 달린 보고는 활성 뒤의 늦은 중복이다.
            guard ticket == nil else { return .ignore(.alreadyDecided) }
            phase = .idle
            currentSession = nil
            return .reArm
        }
        guard phase == .starting, let live = liveToken else { return .ignore(.alreadyDecided) }
        if let ticket, ticket.token != live { return .ignore(.alreadyDecided) }

        liveToken = nil
        currentSession = nil
        failedAttempts += 1
        if retryAllowed, attempt < maxAttempts {
            pendingRetryAttempt = attempt + 1
            progressAt = now
            return .retry(nextAttempt: attempt + 1)
        }
        // 시리즈 실패 — 세대를 올려 이 시리즈로 예약된 재시도·늦은 성공이 아무것도 되살리지 못하게 한다.
        generation &+= 1
        pendingRetryAttempt = nil
        phase = .failed
        progressAt = nil
        return .fail
    }

    // beginCollection 실패 판정. 지금 시도의 세션이 아직 돌고 있으면(sessionRunning) 실패로 세지 않고 활성으로 둔다 —
    //   수집만 열리지 않았을 뿐 세션은 살아 있다. 끊으면 다음 시작이 같은 이유로 실패하는 동안 세션 없이 잠수한다.
    //   세션이 돌지 않으면 decideFailure와 같다(토큰·세션·세대 검사 포함).
    mutating func decideCollectionFailure(ticket: Ticket, session: SessionID, sessionRunning: Bool,
                                          retryAllowed: Bool, at now: Date) -> Decision {
        if sessionRunning, ticket.generation == generation, session == currentSession,
           phase == .starting, let live = liveToken, ticket.token == live {
            liveToken = nil
            phase = .active
            progressAt = nil
            return .activate
        }
        return decideFailure(ticket: ticket, session: session, retryAllowed: retryAllowed, at: now)
    }

    /// beginCollection 성공 판정 — 지금 시도의, 지금 세션의, 아직 결과가 정해지지 않은 성공만 활성이다.
    mutating func decideSuccess(ticket: Ticket, session: SessionID) -> Decision {
        guard ticket.generation == generation else { return .ignore(.staleGeneration) }
        guard session == currentSession else { return .ignore(.notCurrentSession) }
        guard phase == .starting, let live = liveToken, ticket.token == live else { return .ignore(.alreadyDecided) }
        liveToken = nil
        phase = .active
        progressAt = nil
        return .activate
    }

    // 세션이 .ended/.stopped로 바뀌었다는 알림 판정. 활성인 **현재** 세션은 재무장(OS 회수) 대상이다.
    //   결과가 아직 정해지지 않은 지금 시도의 세션이 끝난 것은 그 시도의 실패 보고다 — decideFailure와 같은 토큰으로 판정해
    //   종료만 알리는 실패에 원장이 .starting에 멈추지 않게 한다. 앱이 스스로 끝내는 세션은 end() 전에 원장을 닫거나
    //   현재 참조를 비우므로 여기서 notCurrentSession이 된다.
    mutating func decideSessionEnded(_ session: SessionID, retryAllowed: Bool, at now: Date) -> Decision {
        guard session == currentSession else { return .ignore(.notCurrentSession) }
        if phase == .starting, liveToken != nil {
            return decideFailure(ticket: nil, session: session, retryAllowed: retryAllowed, at: now)
        }
        guard phase == .active else { return .ignore(.notActive) }
        phase = .idle
        currentSession = nil
        return .reArm
    }

    private mutating func clearSeries() {
        attempt = 0
        failedAttempts = 0
        currentSession = nil
        liveToken = nil
        pendingRetryAttempt = nil
        progressAt = nil
    }
}

// HK 워치독의 writer(워크아웃) 재무장 판정 — 순수 함수. 재무장은 살아 있을 수도 있는 세션을 끊으므로 마지막 수단이다.
// 침묵이 silenceBeforeReArm을 넘고, 그 사이 리더 재실행이 minRequeriesBeforeReArm회 이상 있었고, 이번 다이브에
// 물 접촉 증거가 있고, 시작이 진행 중이 아니고, 예산이 남았을 때만 한다. 하나라도 빠지면 멀쩡한 세션을 끊는다.
nonisolated enum WorkoutWriterWatchdog {

    // 시작 시리즈가 이만큼 진전이 없으면 멈춘 시작으로 보고 재무장을 허용한다(정상 시작은 3회 시도해도 약 10 s 안).
    static let startupStallSeconds: TimeInterval = 30

    // writer가 죽었다고 볼 침묵 길이. 리더 재실행 주기(2–5 s)보다 충분히 길어야 재실행이 먼저 시도된다.
    static let silenceBeforeReArm: TimeInterval = 45

    // 침묵 구간 안에 리더 재실행이 이만큼은 있어야 한다 — 읽으려는 시도 없이 writer를 탓하지 않는다.
    static let minRequeriesBeforeReArm = 5

    // 마른 갑판 표기(dryHealthyWorkout)가 인정하는 CM .notSubmerged 보고의 최대 나이.
    // 이보다 오래 조용하면 CM이 죽었을 수 있으므로 물 밖이라고 적지 않는다.
    static let dryReportMaxAge: TimeInterval = 30

    // CM이 지금 물 밖이라고 보고하는가 — 최신 물 상태 보고가 .notSubmerged이고 dryReportMaxAge 안이다.
    // 침묵은 건조가 아니다: 오래된 .notSubmerged는 거짓이다.
    static func cmRecentlyReportedDry(lastNotSubmergedAt: Date, lastSubmergedReportAt: Date?, now: Date) -> Bool {
        guard now.timeIntervalSince(lastNotSubmergedAt) <= dryReportMaxAge else { return false }
        if let submerged = lastSubmergedReportAt, submerged >= lastNotSubmergedAt { return false }
        return true
    }

    // 침묵을 재기 시작하는 시각 — 다섯 가운데 가장 늦은 것.
    // HealthKit 수심이 필요해지기 전이나 워크아웃이 막 살아난(또는 막 재무장한) 직후의 조용함은 writer의 침묵이 아니다.
    // 마지막 배달만 기준으로 삼으면 한계 대역에 처음 들어선 순간 '영원히 조용했다'가 되어 멀쩡한 세션을 끊는다.
    static func silenceReference(lastHKDepthTime: Date, lastSampleDeliveredAt: Date, hkNeededSince: Date,
                                 workoutActivatedAt: Date, lastReArmAt: Date) -> Date {
        max(lastHKDepthTime, lastSampleDeliveredAt, hkNeededSince, workoutActivatedAt, lastReArmAt)
    }

    enum Skip: String, Equatable {
        case hkAlive, healthKitOff, capReached, startupInFlight, dryHealthyWorkout, noWaterContact, pumpNotTried
    }

    enum Decision: Equatable {
        case reArm
        case skip(Skip)

        var diagText: String {
            switch self {
            case .reArm: return "rearm"
            case .skip(let s): return "skip_\(s.rawValue)"
            }
        }
    }

    struct Input: Equatable {
        // silenceReference 뒤 흐른 시간.
        var hkSilentSeconds: TimeInterval
        // 그 침묵 구간 안에 있었던 리더 재실행 횟수.
        var pumpRequeriesWhileSilent: Int
        var healthKitEnabled: Bool
        var reArmCount: Int
        var maxReArm: Int
        // 워크아웃 시작이 진행 중이면 마지막 진전 뒤 흐른 시간, 아니면 nil.
        var startupInFlightSeconds: TimeInterval?
        var workoutActive: Bool
        // 이번 다이브에 물 접촉 증거(DidBegin·수락된 수심 샘플·CM 잠김 보고)가 하나라도 있었는가.
        var waterContactThisDive: Bool
        // CM이 지금 물 밖이라고 보고하는가(cmRecentlyReportedDry).
        var cmRecentlyReportedDry: Bool
    }

    static func decide(_ i: Input) -> Decision {
        guard i.hkSilentSeconds > silenceBeforeReArm else { return .skip(.hkAlive) }
        guard i.healthKitEnabled else { return .skip(.healthKitOff) }
        guard i.reArmCount < i.maxReArm else { return .skip(.capReached) }
        if let age = i.startupInFlightSeconds, age < startupStallSeconds { return .skip(.startupInFlight) }
        if i.workoutActive, !i.waterContactThisDive, i.cmRecentlyReportedDry { return .skip(.dryHealthyWorkout) }
        guard i.waterContactThisDive else { return .skip(.noWaterContact) }
        guard i.pumpRequeriesWhileSilent >= minRequeriesBeforeReArm else { return .skip(.pumpNotTried) }
        return .reArm
    }

    // 재무장 예산의 선택 — 물 접촉 증거가 없는(갑판) 재무장은 수중 예산과 따로 센다.
    // 판정이 물 접촉 증거를 요구하므로 워치독은 갑판 예산을 쓰지 않는다. 호출부는 고른 쪽을 올린다.
    static func budgetCount(waterContactThisDive: Bool, wetReArmCount: Int, dryReArmCount: Int) -> Int {
        waterContactThisDive ? wetReArmCount : dryReArmCount
    }
}
