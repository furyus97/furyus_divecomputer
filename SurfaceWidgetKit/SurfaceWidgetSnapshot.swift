//
//  SurfaceWidgetSnapshot.swift
//  SurfaceWidgetKit — 아이폰 앱·NoFlyWidget·워치 앱·DiveCoreComplications 네 타깃이 함께 컴파일하는 공유 폴더.
//
//  v2.2 lane E (2026-09): 비행금지 최소 대기·수면 휴식 위젯과 워치 컴플리케이션의 데이터 계약.
//
//  ━━━ 왜 필요한가 ━━━
//  Live Activity는 시스템 캡(활성 8 h / 잠금화면 12 h)으로 사라져 18~24 h 비행금지를 끝까지 보여 주지 못한다.
//  위젯과 컴플리케이션은 캡이 없지만 별도 프로세스라 앱의 UserDefaults·로그를 읽을 수 없다 — 그래서 앱이
//  App Group(`group.furyus.dev.DiveComputer1`)에 작은 스냅샷을 쓰고, 위젯은 그것만 읽는다.
//
//  ━━━ 규칙 ━━━
//  - 이 파일은 **순수 데이터와 순수 계산**만 둔다(UI·WidgetKit 없음). 인코드/디코드와 표시 판정이 여기서
//    결정되므로 두 테스트 타깃이 직접 검증한다.
//  - 로컬 전용이다 — CloudKit 필드를 추가하지 않는다(Production 스키마 잠김). 값은 기존 데이터(로그의
//    noFlyUntil, NoFlyEngine 결과)에서 파생된다.
//  - App Group 컨테이너는 **기기마다 따로**다. 아이폰 쪽은 아이폰 앱만, 워치 쪽은 워치 앱만 쓴다 — 두 기기의
//    값을 합치는 코드는 없고 필요도 없다.
//  - 새 필드는 `init(from:)`에 `decodeIfPresent ?? 기본값`으로 추가하고 레거시 JSON 테스트를 함께 단다
//    (기본값만으로는 Codable 필드가 선택적이 되지 않는다 — CLAUDE.md WatermarkSettings 사건).
//  - 문구는 '비행 안전/비행 가능' 같은 의학적 판정을 쓰지 않는다. 표시하는 것은 '최소 대기 종료'다.
//

import Foundation

// MARK: - Snapshot

/// 위젯이 읽는 단일 스냅샷. 모든 필드는 선택적이라 '다이브 없음'도 정상 상태다.
nonisolated struct SurfaceWidgetSnapshot: Codable, Equatable, Sendable {
    /// 스키마 버전 — 구조가 바뀌어도 디코더가 모르는 키는 무시하고 아는 키만 읽는다.
    nonisolated static let currentSchema = 1

    var schema: Int
    /// 최소 비행금지 대기의 종료 시각(DAN/UHMS 12/18/24 h 티어 — NoFlyEngine 결과). nil = 기록된 대기 없음.
    var minimumWaitEnd: Date?
    /// 마지막 스쿠버 다이브 종료 시각 — 수면 휴식의 기준점. 프리다이브 세션은 제외한다
    ///   (`DiveAnalysisEngine.surfaceIntervalHours`와 같은 규칙).
    var lastDiveEnd: Date?
    /// 마지막 스쿠버 다이브 요약 — 시작 시각·최대 수심(m)·시간(s).
    var lastDiveStart: Date?
    var lastDiveMaxDepthMeters: Double?
    var lastDiveDurationSeconds: Double?
    /// 깊이 표시 단위 — 위젯은 앱 설정을 직접 읽지 못하므로 스냅샷에 싣는다.
    var usesFeet: Bool
    /// 기록 시각(진단용). 변경 판정에서는 제외한다 — 매 기록이 '변경'이 되면 위젯 리로드가 헛돈다.
    var updatedAt: Date?
    /// 2.2 (lane timezone, 오너 결정 §8): 마지막 다이브의 시간대 — '마지막 다이브 · 9월 26일'을 다이브 현지 날짜로 적는다.
    ///   nil = 모름(구 스냅샷·시간대 없는 로그) → 이 기기 시간대. 표시는 DiveLocalTime.
    var lastDiveTimeZone: DiveTimeZoneStamp?

    init(schema: Int = SurfaceWidgetSnapshot.currentSchema,
         minimumWaitEnd: Date? = nil,
         lastDiveEnd: Date? = nil,
         lastDiveStart: Date? = nil,
         lastDiveMaxDepthMeters: Double? = nil,
         lastDiveDurationSeconds: Double? = nil,
         usesFeet: Bool = false,
         updatedAt: Date? = nil,
         lastDiveTimeZone: DiveTimeZoneStamp? = nil) {
        self.schema = schema
        self.minimumWaitEnd = minimumWaitEnd
        self.lastDiveEnd = lastDiveEnd
        self.lastDiveStart = lastDiveStart
        self.lastDiveMaxDepthMeters = lastDiveMaxDepthMeters
        self.lastDiveDurationSeconds = lastDiveDurationSeconds
        self.usesFeet = usesFeet
        self.updatedAt = updatedAt
        self.lastDiveTimeZone = lastDiveTimeZone
    }

    private enum CodingKeys: String, CodingKey {
        case schema, minimumWaitEnd, lastDiveEnd, lastDiveStart
        case lastDiveMaxDepthMeters, lastDiveDurationSeconds, usesFeet, updatedAt
        case lastDiveTimeZone   // 2.2 (lane timezone)
    }

    /// 모든 키를 `decodeIfPresent ?? 기본값`으로 읽는다 — 키가 빠진 구 스냅샷도, 모르는 키가 섞인 신 스냅샷도 디코드된다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? Self.currentSchema
        minimumWaitEnd = try c.decodeIfPresent(Date.self, forKey: .minimumWaitEnd)
        lastDiveEnd = try c.decodeIfPresent(Date.self, forKey: .lastDiveEnd)
        lastDiveStart = try c.decodeIfPresent(Date.self, forKey: .lastDiveStart)
        lastDiveMaxDepthMeters = try c.decodeIfPresent(Double.self, forKey: .lastDiveMaxDepthMeters)
        lastDiveDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .lastDiveDurationSeconds)
        usesFeet = try c.decodeIfPresent(Bool.self, forKey: .usesFeet) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        // 2.2 (lane timezone): 구 스냅샷엔 키가 없다 → nil. 값이 깨져도 스냅샷 전체를 버리지 않는다.
        lastDiveTimeZone = try? c.decodeIfPresent(DiveTimeZoneStamp.self, forKey: .lastDiveTimeZone)
    }

    /// 표시에 영향을 주는 내용이 같은가 — `updatedAt`만 다른 기록은 같은 것으로 본다.
    func hasSameContent(as other: SurfaceWidgetSnapshot) -> Bool {
        var a = self, b = other
        a.updatedAt = nil
        b.updatedAt = nil
        return a == b
    }

    /// 표시할 데이터가 하나도 없는가(비행금지·다이브 모두 없음).
    var isEmpty: Bool { minimumWaitEnd == nil && lastDiveEnd == nil }

    /// 로그아웃 시 남길 부분 — 안전 정보(최소 대기)만 남기고 다이브 세부는 지운다.
    ///   Live Activity가 로그아웃 뒤에도 비행금지 카운트다운을 유지하는 것과 같은 판단이다.
    func minimumWaitOnly() -> SurfaceWidgetSnapshot {
        SurfaceWidgetSnapshot(minimumWaitEnd: minimumWaitEnd, usesFeet: usesFeet, updatedAt: updatedAt)
    }
}

// MARK: - Store (App Group UserDefaults)

nonisolated enum SurfaceWidgetStore {
    /// 네 타깃의 entitlements에 같은 값이 있어야 한다(SurfaceWidgetContractTests가 고정).
    static let appGroupID = "group.furyus.dev.DiveComputer1"
    static let snapshotKey = "surfaceWidget.snapshot.v1"

    /// App Group 기본값 저장소. entitlement가 없으면(프로비저닝 전) 시스템이 앱 전용 도메인을 돌려주므로
    ///   위젯은 아무것도 읽지 못하고 '다이브 없음'을 그린다 — 크래시나 잘못된 값은 없다.
    static func sharedDefaults() -> UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static func encode(_ snapshot: SurfaceWidgetSnapshot) -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return try? e.encode(snapshot)
    }

    /// 손상·빈 데이터는 nil(= 다이브 없음)로 떨어진다. 절대 throw하지 않는다.
    static func decode(_ data: Data?) -> SurfaceWidgetSnapshot? {
        guard let data, !data.isEmpty else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(SurfaceWidgetSnapshot.self, from: data)
    }

    static func load(from defaults: UserDefaults? = SurfaceWidgetStore.sharedDefaults()) -> SurfaceWidgetSnapshot? {
        decode(defaults?.data(forKey: snapshotKey))
    }

    /// 저장하고, **표시 내용이 바뀌었을 때만** true를 돌려준다(호출부는 true일 때만 위젯을 리로드한다).
    ///   nil 또는 빈 스냅샷은 키를 지운다.
    @discardableResult
    static func save(_ snapshot: SurfaceWidgetSnapshot?,
                     to defaults: UserDefaults? = SurfaceWidgetStore.sharedDefaults()) -> Bool {
        guard let defaults else { return false }
        let existing = decode(defaults.data(forKey: snapshotKey))
        guard let snapshot, !snapshot.isEmpty else {
            guard existing != nil else { return false }
            defaults.removeObject(forKey: snapshotKey)
            return true
        }
        if let existing, existing.hasSameContent(as: snapshot) { return false }
        guard let data = encode(snapshot) else { return false }
        defaults.set(data, forKey: snapshotKey)
        return true
    }

    /// 계정 삭제·원격 초기화 — 키를 지운다. 지운 것이 있으면 true.
    @discardableResult
    static func clear(in defaults: UserDefaults? = SurfaceWidgetStore.sharedDefaults()) -> Bool {
        save(nil, to: defaults)
    }
}

// MARK: - Widget kinds / deep links

nonisolated enum SurfaceWidgetKind {
    static let minimumWait = "DiveCoreMinimumWait"
    static let surfaceInterval = "DiveCoreSurfaceInterval"
    /// 워치 전용 — 다이브 전에 앱을 여는 단순 런처.
    static let launcher = "DiveCoreLauncher"
}

nonisolated enum SurfaceWidgetDeepLink {
    static let scheme = "divecore"
    static let host = "widget"
    static let minimumWait = URL(string: "divecore://widget/minimum-wait")!
    static let surfaceInterval = URL(string: "divecore://widget/surface-interval")!
    static let launcher = URL(string: "divecore://widget/launch")!

    /// 위젯이 연 URL인가 — 앱은 이 URL로 오늘(비행금지 카드가 있는) 탭을 연다.
    static func isWidgetLink(_ url: URL) -> Bool {
        url.scheme == scheme && url.host == host
    }
}

// MARK: - Display state (pure)

/// 최소 대기 표시 상태.
nonisolated enum SurfaceWidgetMinimumWait: Equatable, Sendable {
    /// 기록된 대기가 없다(또는 끝난 지 24 h가 지났다).
    case none
    /// 대기 중 — `start`는 게이지의 기준 시작(보통 마지막 다이브 종료), `end`는 최소 대기 종료.
    case active(start: Date, end: Date)
    /// 최소 대기가 끝났다 — 끝난 시각을 24 h 동안 보여 준다(앱 홈 카드의 해제 슬롯과 같은 기간).
    case ended(end: Date)
}

/// 수면 휴식 표시 상태.
nonisolated enum SurfaceWidgetSurfaceInterval: Equatable, Sendable {
    case none
    /// 마지막 다이브 종료 이후(48 h 이내).
    case since(Date)
    /// 48 h를 넘었다 — 반복 다이빙 판정 창(NoFlyEngine.repetitiveWindow) 밖이라 초 단위 타이머 대신 '48 h 이상'.
    case beyondWindow(Date)
}

/// 원형·코너 컴플리케이션처럼 초 단위 타이머가 들어가지 않는 자리에 쓰는 짧은 시간 표기.
nonisolated enum SurfaceWidgetCompactTime: Equatable, Sendable {
    case hours(Int)
    case underOneHour
}

nonisolated enum SurfaceWidgetLogic {
    /// 최소 대기가 끝난 뒤 '종료' 상태를 보여 주는 기간.
    static let endedDisplayWindow: TimeInterval = 24 * 3600
    /// 수면 휴식을 타이머로 세는 기간 — NoFlyEngine의 반복 판정 창과 같다.
    static let surfaceIntervalWindow: TimeInterval = 48 * 3600
    /// 게이지 기준 시작을 모를 때의 창(가장 긴 티어 24 h).
    static let fallbackGaugeWindow: TimeInterval = 24 * 3600
    /// 한 타임라인이 미리 만드는 기간.
    static let timelineHorizon: TimeInterval = 48 * 3600

    static func minimumWait(_ snapshot: SurfaceWidgetSnapshot?, now: Date) -> SurfaceWidgetMinimumWait {
        guard let end = snapshot?.minimumWaitEnd else { return .none }
        if end > now {
            return .active(start: gaugeStart(snapshot: snapshot, end: end), end: end)
        }
        if now.timeIntervalSince(end) < endedDisplayWindow { return .ended(end: end) }
        return .none
    }

    /// 게이지의 시작점 — 마지막 다이브 종료가 대기 종료보다 앞이고 48 h 안이면 그것, 아니면 24 h 창.
    static func gaugeStart(snapshot: SurfaceWidgetSnapshot?, end: Date) -> Date {
        if let last = snapshot?.lastDiveEnd, last < end, end.timeIntervalSince(last) <= surfaceIntervalWindow {
            return last
        }
        return end.addingTimeInterval(-fallbackGaugeWindow)
    }

    /// 남은 비율(1 = 막 시작, 0 = 끝). 게이지 값.
    static func remainingFraction(start: Date, end: Date, now: Date) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, end.timeIntervalSince(now) / total))
    }

    static func surfaceInterval(_ snapshot: SurfaceWidgetSnapshot?, now: Date) -> SurfaceWidgetSurfaceInterval {
        guard let last = snapshot?.lastDiveEnd else { return .none }
        // 시계가 뒤로 간 경우(미래 종료 시각)에는 지금부터 센다 — 음수 타이머를 그리지 않는다.
        let start = min(last, now)
        if now.timeIntervalSince(start) >= surfaceIntervalWindow { return .beyondWindow(start) }
        return .since(start)
    }

    /// 초 단위로 반올림한 남은/경과 시간. 타임라인 항목 시각(정확히 k 시간 경계)의 부동소수 오차가
    ///   한 시간짜리 표기 차이로 번지지 않게 한다(반올림 오차는 0.5초 미만).
    private static func wholeSeconds(_ interval: TimeInterval) -> Int {
        Int(interval.rounded())
    }

    /// 남은 최소 대기의 짧은 표기 — **올림**(짧게 보이는 방향으로 틀리지 않는다). 끝났으면 nil.
    ///   1 h를 넘으면 `hours(올림)`, 1 h 이하이면 `underOneHour`.
    static func compactRemaining(until end: Date, now: Date) -> SurfaceWidgetCompactTime? {
        let secs = wholeSeconds(end.timeIntervalSince(now))
        guard secs > 0 else { return nil }
        if secs > 3600 { return .hours((secs + 3599) / 3600) }
        return .underOneHour
    }

    /// 수면 휴식의 경과 시간(내림 — 휴식을 실제보다 길게 보이지 않는다). 1 h 미만이면 nil(호출부는 초 타이머를 쓴다).
    static func elapsedWholeHours(since start: Date, now: Date) -> Int? {
        let secs = wholeSeconds(now.timeIntervalSince(start))
        guard secs >= 3600 else { return nil }
        return secs / 3600
    }

    /// 표시가 바뀌는 시각들(지금 포함, 오름차순). 초 단위 숫자는 Text의 timer 스타일이 스스로 세므로
    ///   여기엔 **시 단위 표기와 상태 전환 시각만** 들어간다 — 타임라인 리로드 없이 48 h를 버틴다.
    static func timelineDates(for snapshot: SurfaceWidgetSnapshot?, now: Date) -> [Date] {
        var stamps: Set<TimeInterval> = [now.timeIntervalSince1970]
        guard let snapshot else { return [now] }
        let horizon = now.addingTimeInterval(timelineHorizon)
        func add(_ d: Date) {
            if d > now && d <= horizon { stamps.insert(d.timeIntervalSince1970) }
        }
        if let end = snapshot.minimumWaitEnd {
            // 올림 표기가 바뀌는 경계: end − k h (k ≥ 1). k = 1에서 '1 h 미만'으로 바뀐다.
            for k in 1...48 { add(end.addingTimeInterval(-Double(k) * 3600)) }
            add(end)                                        // 대기 → 종료
            add(end.addingTimeInterval(endedDisplayWindow)) // 종료 → 없음
        }
        if let last = snapshot.lastDiveEnd {
            for k in 1...48 { add(last.addingTimeInterval(Double(k) * 3600)) } // k = 48에서 '48 h 이상'
        }
        return stamps.sorted().map { Date(timeIntervalSince1970: $0) }
    }

    /// 다음 타임라인을 요청할 시각. 남은 전환이 없으면 nil(= 앱이 새로 쓸 때까지 리로드 안 함).
    static func reloadDate(for snapshot: SurfaceWidgetSnapshot?, now: Date) -> Date? {
        let dates = timelineDates(for: snapshot, now: now)
        guard dates.count > 1, let last = dates.last else { return nil }
        return last
    }
}

// MARK: - Presentation (pure)
//
// 상태 → (문구 키, 타이머 방향, 색 토큰) 매핑. 뷰는 이 값을 그리기만 한다 — 매핑이 뷰의 switch 안에 있으면
//   '대기 중 카운트다운을 카운트업으로', '종료 분기에 없음 문구를' 같은 실수를 렌더 스모크 테스트가 잡지 못한다
//   (크기만 본다). 표 테스트: SurfaceWidgetPresentationTests.

/// 의미색 토큰 — 뷰는 이 값을 색으로 바꾸기만 한다(SurfaceWidgetTokens.headerColor / valueColor).
nonisolated enum SurfaceWidgetTone: Equatable, Sendable {
    /// Stop Amber — 최소 대기 중.
    case caution
    /// Pressure Cyan — 수면 휴식 진행 중.
    case current
    /// 종료·없음·48 h 초과 — 판정색 없음(해제색·체크마크를 쓰지 않는다).
    case neutral
}

/// 큰 값 자리.
nonisolated enum SurfaceWidgetPrimary: Equatable, Sendable {
    /// 최소 대기 종료까지 **줄어드는** 초 단위 타이머.
    case countdown(end: Date)
    /// 마지막 다이브 종료부터 **늘어나는** 초 단위 타이머.
    case countUp(since: Date)
    /// 타이머 대신 그리는 상태 문구(키).
    case state(key: String)

    /// 타이머가 아닌 상태 문구 자리인가 — 뷰의 글자 크기·줄 수가 다르다.
    var isState: Bool {
        if case .state = self { return true }
        return false
    }

    /// 값의 색 — 카운트다운 = caution, 카운트업 = current, 상태 문구 = neutral.
    var tone: SurfaceWidgetTone {
        switch self {
        case .countdown: return .caution
        case .countUp: return .current
        case .state: return .neutral
        }
    }
}

/// 값 아래 세부 줄.
nonisolated enum SurfaceWidgetDetail: Equatable, Sendable {
    /// 형식 키(%@ = 짧은 시각)와 그 시각.
    case time(formatKey: String, date: Date)
    /// 마지막 다이브 요약(요약이 있을 때만 그린다). 홈 화면 본문은 꼬리줄이 요약을 싣으므로 그리지 않는다.
    case lastDiveSummary
}

nonisolated struct SurfaceWidgetPresentation: Equatable, Sendable {
    /// 머리줄·게이지 틴트.
    let tone: SurfaceWidgetTone
    let primary: SurfaceWidgetPrimary
    let detail: SurfaceWidgetDetail
    /// 잠금화면 인라인 — 문구 키들(공백으로 잇는다) 뒤에 선택적 타이머.
    let inlineKeys: [String]
    let inlineTimer: SurfaceWidgetPrimary?
}

extension SurfaceWidgetLogic {
    nonisolated static func presentation(_ state: SurfaceWidgetMinimumWait) -> SurfaceWidgetPresentation {
        switch state {
        case .active(_, let end):
            return SurfaceWidgetPresentation(tone: .caution,
                                             primary: .countdown(end: end),
                                             detail: .time(formatKey: "widget.min_wait.ends_fmt", date: end),
                                             inlineKeys: ["widget.inline.min_wait"],
                                             inlineTimer: .countdown(end: end))
        case .ended(let end):
            return SurfaceWidgetPresentation(tone: .neutral,
                                             primary: .state(key: "widget.min_wait.ended"),
                                             detail: .time(formatKey: "widget.min_wait.ended_at_fmt", date: end),
                                             inlineKeys: ["widget.inline.min_wait_ended"],
                                             inlineTimer: nil)
        case .none:
            // '기록된 대기 없음' — 3 m 미만 다이브처럼 NoFlyEngine에 들어가지 않은 다이브 뒤에도 이 상태다.
            //   허가('대기 없음')로 읽히지 않게 문구는 '기록'을 말한다(widget.min_wait.none).
            return SurfaceWidgetPresentation(tone: .neutral,
                                             primary: .state(key: "widget.min_wait.none"),
                                             detail: .lastDiveSummary,
                                             inlineKeys: ["widget.inline.min_wait_none"],
                                             inlineTimer: nil)
        }
    }

    nonisolated static func presentation(_ state: SurfaceWidgetSurfaceInterval) -> SurfaceWidgetPresentation {
        switch state {
        case .since(let start):
            return SurfaceWidgetPresentation(tone: .current,
                                             primary: .countUp(since: start),
                                             detail: .lastDiveSummary,
                                             inlineKeys: ["widget.inline.si"],
                                             inlineTimer: .countUp(since: start))
        case .beyondWindow:
            return SurfaceWidgetPresentation(tone: .neutral,
                                             primary: .state(key: "widget.si.over_48h"),
                                             detail: .lastDiveSummary,
                                             inlineKeys: ["widget.inline.si", "widget.compact.over_48h"],
                                             inlineTimer: nil)
        case .none:
            return SurfaceWidgetPresentation(tone: .neutral,
                                             primary: .state(key: "widget.si.none"),
                                             detail: .lastDiveSummary,
                                             inlineKeys: ["widget.si.none"],
                                             inlineTimer: nil)
        }
    }
}

// MARK: - Formatting (pure, locale-aware)

nonisolated enum SurfaceWidgetFormat {
    /// 깊이 — 정수 반올림(Live Activity와 같은 규칙: 피트는 어디서나 정수, 미터도 위젯에선 정수).
    ///   단위 기호 m/ft는 번역하지 않는다(SI·관용 기호).
    static func depth(meters: Double, usesFeet: Bool, locale: Locale = .current) -> String {
        let value = usesFeet ? meters * 3.28084 : meters
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        let n = f.string(from: NSNumber(value: value.rounded())) ?? "\(Int(value.rounded()))"
        return "\(n) \(usesFeet ? "ft" : "m")"
    }

    /// 다이브 시간(분, 반올림).
    static func durationMinutes(_ seconds: Double) -> Int {
        max(0, Int((seconds / 60).rounded()))
    }

    /// 짧은 시각 — 사용자의 12/24시간 설정을 따른다(앱 본체·Live Activity와 같은 형식).
    static func shortTime(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: date)
    }

    /// 짧은 날짜(월·일) — 지역화 템플릿.
    static func shortDate(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        // 2.2 (lane timezone): 다이브 시각 표기는 공유 도우미 하나(DiveLocalTime)를 지난다 — 호출부가 다이브 현지 시간대를 넘긴다.
        DiveLocalTime.templateDate(date, template: "MMMd", in: timeZone, locale: locale)
    }
}
