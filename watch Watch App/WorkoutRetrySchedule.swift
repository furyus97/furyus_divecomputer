//
//  WorkoutRetrySchedule.swift
//  watch Watch App
//
//  워크아웃(.underwaterDiving) 시작 재시도의 순수 판정 — 시리즈 안의 시도 간격, 실패한 시리즈 뒤의 새 시리즈,
//  새 시리즈 전에 남은 세션을 회수할지, 시도가 착용자가 푼 워터락을 되돌릴 수 있는지.
//  시작 실패는 화면 수심의 근거가 아니다: 여기의 어떤 판정도 수심 표시를 바꾸지 않는다.
//  HealthKit을 모른다 — 원장(WorkoutStartupLedger)과 조건 값만 받는다(표 테스트용).
//

import Foundation

// 시작 실패 보고의 NSError domain·code. 어떤 코드도 '영구 거부'로 분류하지 않는다 —
// 실제 코드가 기기에서 확인되기 전에는 모두 상한 안에서 다시 시도하고, 매번 기록만 한다.
nonisolated struct WorkoutFailureCode: Equatable, Sendable {
    // HKErrorDomain과 HKError.Code.errorAnotherWorkoutSessionStarted — WorkoutRetryScheduleTests가 HealthKit 값과 대조한다.
    static let healthKitDomain = "com.apple.healthkit"
    static let anotherWorkoutSessionStarted = 8

    let domain: String
    let code: Int

    init(domain: String, code: Int) {
        self.domain = domain
        self.code = code
    }

    init?(_ error: Error?) {
        guard let error else { return nil }
        let ns = error as NSError
        self.init(domain: ns.domain, code: ns.code)
    }

    // 다른 워크아웃 세션이 이미 있다는 거부 — 남은 세션을 회수하지 않으면 다음 시리즈도 같은 이유로 실패한다.
    var isAnotherWorkoutSessionStarted: Bool {
        domain == Self.healthKitDomain && code == Self.anotherWorkoutSessionStarted
    }
}

// 새 시리즈 전에 시스템에 남은 워크아웃을 회수할지, 그 결과를 얼마나 기다릴지. 회수는 비동기라 그동안 세션 생성이 워터락 요청 뒤로
// 밀린다 — 남은 세션이 생길 수 있는 두 경우(이 프로세스의 첫 시작, 직전 실패가 '다른 워크아웃이 이미 있음')에만 한다.
nonisolated enum WorkoutRecoveryGate {

    // 회수 결과가 이만큼 안 오면 시도 1을 연다. 회수가 응답하지 않으면 워크아웃이 영영 시작되지 않는다.
    static let timeoutSeconds: TimeInterval = 2

    // 살아 있는 다이브를 영속 상태에서 이어받을 때(스쿠버 수중 재부팅 복구·프리다이브 세션 재개)의 한도. 그 다이브의 워크아웃이
    // 시스템에 남아 있을 수 있다 — 회수보다 먼저 새 세션을 만들면 남은 세션이 밀려나 한 다이브가 건강 기록 둘로 쪼개진다.
    // 길게 잡지 않는다: 수중 재부팅 복구는 수심이 안정될 때까지 15 s(DiveSessionController.recoveryTimeoutSeconds)만 기다리고,
    // 권한 한계 아래의 수심이 워크아웃 없이 오는지는 확인되지 않았다. 남은 워크아웃이 없는데 회수 응답이 늦으면 그 창을
    // 회수 대기가 다 쓰고 다이브가 센서 상실 hold로 떨어진다 — 워크아웃 시작·첫 측정·안정 3 s가 들어갈 몫을 남긴다.
    static let restoringSessionTimeoutSeconds: TimeInterval = 4

    // 시스템이 남은 워크아웃을 알려 왔을 때(앱 델리게이트 handleActiveWorkoutRecovery)의 한도. 살아 있는 워크아웃이 있다는
    // 근거가 있으니, 새 세션이 그것을 밀어내지 않게 회수해 이어 쓸 때까지 길게 기다린다.
    static let lingeringWorkoutReportedTimeoutSeconds: TimeInterval = 10

    static func timeout(restoringPersistedSession: Bool, systemReportedLingeringWorkout: Bool) -> TimeInterval {
        guard restoringPersistedSession else { return timeoutSeconds }
        return systemReportedLingeringWorkout ? lingeringWorkoutReportedTimeoutSeconds : restoringSessionTimeoutSeconds
    }

    // 한도가 찼을 때 더 기다릴 시간(없으면 nil). 시스템의 알림과 다이브 화면의 복원 가운데 무엇이 먼저인지는 정해져 있지 않다 —
    // 한도를 고른 뒤에 알림이 왔으면 그 한도까지 마저 기다린다.
    static func extraWait(afterWaiting waited: TimeInterval, restoringPersistedSession: Bool,
                          systemReportedLingeringWorkout: Bool) -> TimeInterval? {
        let limit = timeout(restoringPersistedSession: restoringPersistedSession,
                            systemReportedLingeringWorkout: systemReportedLingeringWorkout)
        return limit > waited ? limit - waited : nil
    }

    static func recoversFirst(checkedThisProcess: Bool, lastFailure: WorkoutFailureCode?) -> Bool {
        !checkedThisProcess || (lastFailure?.isAnotherWorkoutSessionStarted ?? false)
    }
}

// 워크아웃 시도의 워터락 게이트. 런타임 세션 재시작 게이트(RuntimeSessionStartPolicy)와 같은 규칙에 지금 읽은 OS 잠금을 얹는다 —
// 틱이 아직 보지 못한 착용자 해제(마지막 관측은 잠김, 지금은 풀림)도 해제다. 래치는 바꾸지 않고 그 값만 계산한다.
enum WorkoutAttemptLockGate {

    static func allows(lastObservedOSLocked: Bool?, osLockedNow: Bool, releasedLatch: Bool, diverUnderwater: Bool) -> Bool {
        let released = RuntimeSessionStartPolicy.wearerReleaseLatch(previousOSLocked: lastObservedOSLocked,
                                                                    osLocked: osLockedNow,
                                                                    released: releasedLatch)
        return RuntimeSessionStartPolicy.mayStart(wearerReleasedLock: released, diverUnderwater: diverUnderwater)
    }
}

// 시작 재시도의 간격과 실행 조건. 종결 상태는 없다 — 실패한 시리즈 뒤에도 다이브가 살아 있으면 새 시리즈를 연다.
// 상한(maxSeriesPerDive)이 영구 거부에서 헛도는 배터리를 막는다. 시리즈에는 콜백(토스트·햅틱)이 없다.
// 예산은 셋이다: 예약한 시리즈의 상한(maxSeriesPerDive — 실패한 시리즈를 모두 센다), 입수 몫, 잠수 시작 몫(각각 WorkoutEntryReserve).
// 물에 들어간 순간(CM DidBegin)과 프리다이브 잠수 시작의 시도는 자기 몫만 보므로 수면에서 예약이 상한을 다 써도 남는다.
// 앱 활성은 예약을 앞당기지 않는다. 두 몫은 서로 나눠 쓰지 않는다 — 수면에서 손목이 물을 드나들며 입수 몫을 다 써도 잠수 시작 몫은 남는다.
// 최악(시도 3개씩, 한 시리즈 7 s 안): 스쿠버 다이브 예약 12 + 입수 12 = 24 시리즈, 프리다이브 세션은 잠수 시작 12를 더해 36.
nonisolated enum WorkoutRetrySchedule {

    // 다이브 하나에서 예약이 새 시리즈를 여는 실패 시리즈 수의 상한(첫 시리즈 포함). 입수 몫으로 연 시리즈의 실패도 센다.
    static let maxSeriesPerDive = 12

    // 실행 순간 기다려야 하는 상태(백그라운드·착용자 해제)였을 때 다시 볼 때까지의 간격. 상한을 쓰지 않는다.
    static let blockedRecheckSeconds: TimeInterval = 10

    // 시리즈 안에서 이 시도 전의 대기. 앞 세션이 정리될 시간을 둔다 — 1 s 간격 세 번은 2–4 s 뒤 풀리는 실패도 놓쳤다.
    static func attemptDelay(beforeAttempt attempt: Int) -> TimeInterval {
        switch attempt {
        case ...1: return 0
        case 2: return 2
        default: return 5
        }
    }

    // 실패한 시리즈가 failed개가 된 뒤 다음 시리즈까지의 대기. 상한에 닿으면 nil(더 열지 않는다).
    static func seriesDelay(afterFailedSeries failed: Int) -> TimeInterval? {
        guard failed >= 1, failed < maxSeriesPerDive else { return nil }
        switch failed {
        case 1: return 10
        case 2: return 20
        default: return 30
        }
    }

    struct Conditions: Equatable {
        var diveActive: Bool
        var workoutActive: Bool
        var healthKitEnabled: Bool
        var debugMode: Bool
        var appInBackground: Bool
        // 다이브 화면이 주는 워터락 게이트 — 착용자가 푼 잠금을 새 세션이 되돌릴 수 있는 상황이면 false.
        var wearerAllowsRestart: Bool
    }

    enum Wait: String, Equatable {
        case background, wearerReleasedLock
    }

    enum Drop: String, Equatable {
        case staleSeries, notFailed, diveInactive, debugMode, healthKitOff, workoutActive, budgetSpent
        // 앱 활성: 예약한 다음 시리즈의 때가 아직 아니다(예약이 그때 연다).
        case notDue
        // 입수·잠수 시작: 그 계기의 몫을 다 썼다 / 그 몫으로 연 앞 시리즈에서 간격이 덜 지났다.
        case entryReserveSpent, entryTooSoon
    }

    // 즉시 시도의 계기 — 앱이 앞에 옴(scenePhase .active), 물에 들어감(CM DidBegin), 프리다이브 잠수 시작(1 m 이상 잠수 판정).
    enum ImmediateTrigger: String, Equatable {
        case foreground, waterEntry, dipStart
    }

    enum Verdict: Equatable {
        case start
        case wait(Wait)
        case drop(Drop)

        var diagText: String {
            switch self {
            case .start: return "start"
            case .wait(let w): return "wait_\(w.rawValue)"
            case .drop(let d): return "drop_\(d.rawValue)"
            }
        }
    }

    // 새 시리즈를 지금 열 것인가.
    //   scheduledGeneration: 예약한 재시도는 그 실패 시리즈의 세대를 들고 온다(다른 경로가 새 시리즈를 열었으면 버린다).
    //   nil은 세대를 묻지 않는 판정이다 — 즉시 시도는 decideImmediate가 이것 위에 자기 예산을 얹는다.
    // '기다림'은 상황이 풀리면 다시 볼 수 있는 것, '버림'은 이 예약이 더 할 일이 없는 것이다.
    static func decide(scheduledGeneration: Int?, ledger: WorkoutStartupLedger, failedSeries: Int,
                       conditions c: Conditions) -> Verdict {
        if let drop = commonDrop(scheduledGeneration: scheduledGeneration, ledger: ledger, conditions: c) { return .drop(drop) }
        guard failedSeries < maxSeriesPerDive else { return .drop(.budgetSpent) }
        return waitOrStart(c)
    }

    // 즉시 시도를 지금 열 것인가. 버림 이유가 기다림보다 앞이다(decide와 같다).
    //   앱 활성: 예약한 다음 시리즈의 때(실패 뒤 seriesDelay)가 지났을 때만 연다 — 앞당기지 않는다. 손목을 몇 번 들든 쓰는
    //     시리즈의 수와 속도는 예약과 같고, 기다리던(백그라운드) 시리즈를 10 s 재확인보다 먼저 여는 것뿐이다.
    //   입수·잠수 시작: 예약 상한 대신 그 계기의 몫(reserve — 호출부가 계기에 맞는 것을 준다)을 본다 — 수면에서 상한을 다 썼어도
    //     물에 들어간 순간의 시도는 남는다.
    static func decideImmediate(_ trigger: ImmediateTrigger, ledger: WorkoutStartupLedger, failedSeries: Int,
                                secondsSinceSeriesFailed: TimeInterval, reserve: WorkoutEntryReserve, now: Date,
                                conditions c: Conditions) -> Verdict {
        if let drop = commonDrop(scheduledGeneration: nil, ledger: ledger, conditions: c) { return .drop(drop) }
        switch trigger {
        case .foreground:
            guard failedSeries < maxSeriesPerDive else { return .drop(.budgetSpent) }
            guard let delay = seriesDelay(afterFailedSeries: failedSeries), secondsSinceSeriesFailed >= delay else {
                return .drop(.notDue)
            }
        case .waterEntry, .dipStart:
            if let refusal = reserve.refusal(at: now) { return .drop(refusal) }
        }
        return waitOrStart(c)
    }

    // 예산과 무관하게 버리는 이유.
    private static func commonDrop(scheduledGeneration: Int?, ledger: WorkoutStartupLedger, conditions c: Conditions) -> Drop? {
        if let g = scheduledGeneration, g != ledger.generation { return .staleSeries }
        guard ledger.phase == .failed else { return .notFailed }
        guard c.diveActive else { return .diveInactive }
        guard !c.debugMode else { return .debugMode }
        guard c.healthKitEnabled else { return .healthKitOff }
        guard !c.workoutActive else { return .workoutActive }
        return nil
    }

    private static func waitOrStart(_ c: Conditions) -> Verdict {
        guard !c.appInBackground else { return .wait(.background) }
        guard c.wearerAllowsRestart else { return .wait(.wearerReleasedLock) }
        return .start
    }
}

// 즉시 시도 한 계기의 몫 — 입수(CM DidBegin)와 프리다이브 잠수 시작이 하나씩 갖는다. 수면의 예약·앱 활성은 쓰지 못한다.
// 다이브(프리다이브는 세션)마다 maxSeries번, 이 몫으로 연 앞 시리즈에서 minSpacingSeconds 뒤에만 연다 — 손목이 물을 드나들어도
// 1분에 한 시리즈다. 1분은 잠수 하나(하강·상승)와 그 뒤 휴식보다 짧아 잠수마다 한 번은 열린다.
nonisolated struct WorkoutEntryReserve: Equatable {
    static let maxSeries = 12
    static let minSpacingSeconds: TimeInterval = 60

    private(set) var opened = 0
    private(set) var lastOpenedAt: Date? = nil

    // 지금 열 수 없는 이유. nil이면 열 수 있다. 간격이 NaN이면 열지 않는다.
    func refusal(at now: Date) -> WorkoutRetrySchedule.Drop? {
        guard opened < Self.maxSeries else { return .entryReserveSpent }
        if let last = lastOpenedAt, !(now.timeIntervalSince(last) >= Self.minSpacingSeconds) { return .entryTooSoon }
        return nil
    }

    mutating func noteOpened(at now: Date) {
        opened += 1
        lastOpenedAt = now
    }
}
