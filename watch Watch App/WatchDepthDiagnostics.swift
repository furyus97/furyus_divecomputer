//
//  WatchDepthDiagnostics.swift
//  watch Watch App
//
//  수심 경로 진단 스냅샷 — 아이폰 피드백 첨부 한 통으로 '권한 한계 아래의 수심이 왜 오지 않았는가'를 가르기 위한 기록.
//  기기·OS·앱 빌드, CoreMotion의 한계 관측, 마지막 워크아웃 실패, HealthKit 수심 경로의 통계를 싣는다.
//  심박·위치·계정 식별자는 싣지 않는다. UserDefaults 키 하나에 저장하고 applicationContext(contextKey)로 아이폰에 보낸다.
//  기록만 한다 — 어떤 판정도 이 값을 읽지 않는다.
//

import Foundation
#if canImport(CoreMotion)
import CoreMotion
#endif

struct WatchDepthDiagnostics: Codable, Equatable {

    static let schemaVersion = 1
    // 저장 키 — 첫 실행 퍼지와 원격 계정 삭제 목록이 이 상수를 그대로 쓴다(문자열을 옮겨 적지 않는다).
    static let storageKey = "watchDepthDiagnostics.v1"
    // 아이폰 PairedWatchDepthDiagnostics.contextKey와 같은 문자열이어야 한다 — 다르면 아이폰이 언제나 '모름'으로 읽는다.
    static let contextKey = "watchDepthDiag"
    // 원격 계정 삭제가 진단을 지운 시각(epoch s) — 아이폰 PairedWatchDepthDiagnostics.clearedAtContextKey와 같은 문자열.
    // 키만 빼면 아이폰은 '새 context에 키가 없음'을 '이미 받은 것을 둠'으로 읽어, 삭제 전 다이브의 스냅샷이 남는다.
    static let clearedAtContextKey = "watchDepthDiagClearedAt"
    // 인코딩 상한. 넘으면 저장도 송신도 하지 않는다 — applicationContext의 다른 키(설정·탱크)까지 밀려나면 안 된다.
    static let maxEncodedBytes = 8_192
    // 워크아웃 실패를 아이폰에 보내기 전의 대기 — 한 시도의 두 채널 보고와 원장 판정을 한 번의 송신으로 묶는다.
    static let failurePublishDelay: TimeInterval = 5

    var schema: Int = WatchDepthDiagnostics.schemaVersion
    var capturedAt: Double?
    var reason: String?
    var device: Device?
    var motion: Motion?
    var workout: Workout?
    var lastWorkoutEvent: WorkoutEvent?
    var depthPath: DepthPath?
    var debugHooks: DebugHooks?

    init(schema: Int = WatchDepthDiagnostics.schemaVersion, capturedAt: Double? = nil, reason: String? = nil,
         device: Device? = nil, motion: Motion? = nil, workout: Workout? = nil,
         lastWorkoutEvent: WorkoutEvent? = nil, depthPath: DepthPath? = nil, debugHooks: DebugHooks? = nil) {
        self.schema = schema
        self.capturedAt = capturedAt
        self.reason = reason
        self.device = device
        self.motion = motion
        self.workout = workout
        self.lastWorkoutEvent = lastWorkoutEvent
        self.depthPath = depthPath
        self.debugHooks = debugHooks
    }

    // 모든 칸이 없어도, 칸 하나의 형이 틀려도 나머지는 읽는다 — 스냅샷 하나가 깨져 진단 전체를 잃지 않게.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = c.diagValue(Int.self, .schema) ?? WatchDepthDiagnostics.schemaVersion
        capturedAt = c.diagValue(Double.self, .capturedAt)
        reason = c.diagValue(String.self, .reason)
        device = c.diagValue(Device.self, .device)
        motion = c.diagValue(Motion.self, .motion)
        workout = c.diagValue(Workout.self, .workout)
        lastWorkoutEvent = c.diagValue(WorkoutEvent.self, .lastWorkoutEvent)
        depthPath = c.diagValue(DepthPath.self, .depthPath)
        debugHooks = c.diagValue(DebugHooks.self, .debugHooks)
    }

    // MARK: - 칸

    struct Device: Codable, Equatable {
        var model: String?
        var osVersion: String?
        var osBuild: String?
        var appVersion: String?
        var appBuild: String?
        var sdk: String?
        var depthCapability: String?

        init(model: String? = nil, osVersion: String? = nil, osBuild: String? = nil, appVersion: String? = nil,
             appBuild: String? = nil, sdk: String? = nil, depthCapability: String? = nil) {
            self.model = model
            self.osVersion = osVersion
            self.osBuild = osBuild
            self.appVersion = appVersion
            self.appBuild = appBuild
            self.sdk = sdk
            self.depthCapability = depthCapability
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = c.diagValue(String.self, .model)
            osVersion = c.diagValue(String.self, .osVersion)
            osBuild = c.diagValue(String.self, .osBuild)
            appVersion = c.diagValue(String.self, .appVersion)
            appBuild = c.diagValue(String.self, .appBuild)
            sdk = c.diagValue(String.self, .sdk)
            depthCapability = c.diagValue(String.self, .depthCapability)
        }
    }

    // CoreMotion 측정의 관측. band = 마지막으로 아는 수심 6.0–6.6 m(권한 최대 6 m의 110 %까지), beyond = 그 너머.
    struct Motion: Codable, Equatable {
        var authorization: Int?
        var submersionAvailable: Bool?
        var maximumDepth: Double?
        var lastState: String?
        var deepestDepth: Double?
        var measurements = 0
        var bandMeasurements = 0
        var bandDepthNil = 0
        var bandPressureNil = 0
        var beyondMeasurements = 0
        var beyondDepthNil = 0
        var beyondPressureNil = 0

        init(authorization: Int? = nil, submersionAvailable: Bool? = nil, maximumDepth: Double? = nil,
             lastState: String? = nil, deepestDepth: Double? = nil) {
            self.authorization = authorization
            self.submersionAvailable = submersionAvailable
            self.maximumDepth = maximumDepth
            self.lastState = lastState
            self.deepestDepth = deepestDepth
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            authorization = c.diagValue(Int.self, .authorization)
            submersionAvailable = c.diagValue(Bool.self, .submersionAvailable)
            maximumDepth = c.diagValue(Double.self, .maximumDepth)
            lastState = c.diagValue(String.self, .lastState)
            deepestDepth = c.diagValue(Double.self, .deepestDepth)
            measurements = c.diagValue(Int.self, .measurements) ?? 0
            bandMeasurements = c.diagValue(Int.self, .bandMeasurements) ?? 0
            bandDepthNil = c.diagValue(Int.self, .bandDepthNil) ?? 0
            bandPressureNil = c.diagValue(Int.self, .bandPressureNil) ?? 0
            beyondMeasurements = c.diagValue(Int.self, .beyondMeasurements) ?? 0
            beyondDepthNil = c.diagValue(Int.self, .beyondDepthNil) ?? 0
            beyondPressureNil = c.diagValue(Int.self, .beyondPressureNil) ?? 0
        }
    }

    // 스냅샷 순간의 워크아웃 상태와 이번 다이브의 실패 횟수.
    struct Workout: Codable, Equatable {
        var healthKitEnabled: Bool?
        var healthDataAvailable: Bool?
        var shareAuthorization: Int?
        var active: Bool?
        var startupState: String?
        var degraded: Bool?
        var failedSeries = 0
        var reArms = 0
        var failureReports = 0
        var ignoredReports = 0
        var deepSourceWarning: Bool?
        // 이번 다이브에 워크아웃이 한 번이라도 활성이 됐는가(수집 없이 유지한 세션 포함). active/startupState/degraded는
        // 다이브 끝(stopDiveWorkout) 뒤의 스냅샷이면 멈추기 직전의 값이다 — 멈춘 뒤의 값은 늘 idle이다.
        var everActive: Bool?

        init(healthKitEnabled: Bool? = nil, healthDataAvailable: Bool? = nil, shareAuthorization: Int? = nil,
             active: Bool? = nil, startupState: String? = nil, degraded: Bool? = nil, failedSeries: Int = 0,
             reArms: Int = 0, deepSourceWarning: Bool? = nil, everActive: Bool? = nil) {
            self.healthKitEnabled = healthKitEnabled
            self.healthDataAvailable = healthDataAvailable
            self.shareAuthorization = shareAuthorization
            self.active = active
            self.startupState = startupState
            self.degraded = degraded
            self.failedSeries = failedSeries
            self.reArms = reArms
            self.deepSourceWarning = deepSourceWarning
            self.everActive = everActive
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            healthKitEnabled = c.diagValue(Bool.self, .healthKitEnabled)
            healthDataAvailable = c.diagValue(Bool.self, .healthDataAvailable)
            shareAuthorization = c.diagValue(Int.self, .shareAuthorization)
            active = c.diagValue(Bool.self, .active)
            startupState = c.diagValue(String.self, .startupState)
            degraded = c.diagValue(Bool.self, .degraded)
            failedSeries = c.diagValue(Int.self, .failedSeries) ?? 0
            reArms = c.diagValue(Int.self, .reArms) ?? 0
            failureReports = c.diagValue(Int.self, .failureReports) ?? 0
            ignoredReports = c.diagValue(Int.self, .ignoredReports) ?? 0
            deepSourceWarning = c.diagValue(Bool.self, .deepSourceWarning)
            everActive = c.diagValue(Bool.self, .everActive)
        }
    }

    // 원장이 판정한 마지막 워크아웃 실패 보고. channel = init(세션 생성 예외) · begin(beginCollection 실패) ·
    // fail(didFailWithError) · end(시작 중·활성 세션의 종료) · unavail(HealthKit 사용 불가). kept = 수집 실패에도 세션을 유지했다.
    struct WorkoutEvent: Codable, Equatable {
        var channel: String?
        var domain: String?
        var code: Int?
        var underlyingDomain: String?
        var underlyingCode: Int?
        var detail: String?
        var attempt: Int?
        var appState: Int?
        var sessionState: Int?
        var shareAuthorization: Int?
        var decision: String?
        var kept: Bool?
        var at: Double?

        init(channel: String? = nil, domain: String? = nil, code: Int? = nil, underlyingDomain: String? = nil,
             underlyingCode: Int? = nil, detail: String? = nil, attempt: Int? = nil, appState: Int? = nil,
             sessionState: Int? = nil, shareAuthorization: Int? = nil, decision: String? = nil, kept: Bool? = nil,
             at: Double? = nil) {
            self.channel = channel
            self.domain = domain
            self.code = code
            self.underlyingDomain = underlyingDomain
            self.underlyingCode = underlyingCode
            self.detail = detail
            self.attempt = attempt
            self.appState = appState
            self.sessionState = sessionState
            self.shareAuthorization = shareAuthorization
            self.decision = decision
            self.kept = kept
            self.at = at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            channel = c.diagValue(String.self, .channel)
            domain = c.diagValue(String.self, .domain)
            code = c.diagValue(Int.self, .code)
            underlyingDomain = c.diagValue(String.self, .underlyingDomain)
            underlyingCode = c.diagValue(Int.self, .underlyingCode)
            detail = c.diagValue(String.self, .detail)
            attempt = c.diagValue(Int.self, .attempt)
            appState = c.diagValue(Int.self, .appState)
            sessionState = c.diagValue(Int.self, .sessionState)
            shareAuthorization = c.diagValue(Int.self, .shareAuthorization)
            decision = c.diagValue(String.self, .decision)
            kept = c.diagValue(Bool.self, .kept)
            at = c.diagValue(Double.self, .at)
        }
    }

    // HealthKit 수심 경로의 이번 다이브 통계. lag = 새 측정의 (수신 − 측정) 초.
    struct DepthPath: Codable, Equatable {
        var deliveriesInitial = 0
        var deliveriesUpdate = 0
        var deliveriesBuilder = 0
        var newMeasurements = 0
        var pumpRuns = 0
        var pumpSuccesses = 0
        var lagMedian: Double?
        var lagMax: Double?
        var maxClockAge: Double?
        var sensorLostCount = 0
        var overlayCount = 0
        var hkSources: [String] = []
        var maxSampleCount = 0
        var multiValueSampleSeen = false
        var depthSource: String?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            deliveriesInitial = c.diagValue(Int.self, .deliveriesInitial) ?? 0
            deliveriesUpdate = c.diagValue(Int.self, .deliveriesUpdate) ?? 0
            deliveriesBuilder = c.diagValue(Int.self, .deliveriesBuilder) ?? 0
            newMeasurements = c.diagValue(Int.self, .newMeasurements) ?? 0
            pumpRuns = c.diagValue(Int.self, .pumpRuns) ?? 0
            pumpSuccesses = c.diagValue(Int.self, .pumpSuccesses) ?? 0
            lagMedian = c.diagValue(Double.self, .lagMedian)
            lagMax = c.diagValue(Double.self, .lagMax)
            maxClockAge = c.diagValue(Double.self, .maxClockAge)
            sensorLostCount = c.diagValue(Int.self, .sensorLostCount) ?? 0
            overlayCount = c.diagValue(Int.self, .overlayCount) ?? 0
            hkSources = c.diagValue([String].self, .hkSources) ?? []
            maxSampleCount = c.diagValue(Int.self, .maxSampleCount) ?? 0
            multiValueSampleSeen = c.diagValue(Bool.self, .multiValueSampleSeen) ?? false
            depthSource = c.diagValue(String.self, .depthSource)
        }
    }

    // DEBUG 빌드의 수영장 시험 훅 상태. 출시 빌드는 이 칸을 비운다(nil).
    struct DebugHooks: Codable, Equatable {
        var cmLimit2m: Bool?
        var skipWorkout: Bool?
        var forcePump: Bool?

        init(cmLimit2m: Bool? = nil, skipWorkout: Bool? = nil, forcePump: Bool? = nil) {
            self.cmLimit2m = cmLimit2m
            self.skipWorkout = skipWorkout
            self.forcePump = forcePump
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            cmLimit2m = c.diagValue(Bool.self, .cmLimit2m)
            skipWorkout = c.diagValue(Bool.self, .skipWorkout)
            forcePump = c.diagValue(Bool.self, .forcePump)
        }
    }

    // MARK: - 인코딩·저장

    // 키를 정렬해 같은 스냅샷이 언제나 같은 바이트가 되게 한다 — 송신은 바이트가 바뀔 때만 한다.
    static func encoded(_ snapshot: WatchDepthDiagnostics) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot), data.count <= maxEncodedBytes else { return nil }
        return data
    }

    static func decoded(_ data: Data?) -> WatchDepthDiagnostics? {
        guard let data, !data.isEmpty, data.count <= maxEncodedBytes else { return nil }
        return try? JSONDecoder().decode(WatchDepthDiagnostics.self, from: data)
    }

    static func storedData(_ defaults: UserDefaults = .standard) -> Data? {
        guard let data = defaults.data(forKey: storageKey), decoded(data) != nil else { return nil }
        return data
    }

    static func store(_ data: Data, _ defaults: UserDefaults = .standard) {
        defaults.set(data, forKey: storageKey)
    }

    // MARK: - 순수 도우미

    static let maxTextLength = 120
    static let maxSources = 4
    static let keptLags = 64
    static let bandLowerMeters = 6.0
    static let bandUpperMeters = 6.6

    // 문자열 칸의 길이 상한 — 오류 설명·번들 식별자가 아무리 길어도 스냅샷이 상한을 넘지 않게.
    static func clip(_ s: String?, _ limit: Int = maxTextLength) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.count <= limit ? s : String(s.prefix(limit))
    }

    // 초·미터는 소수 둘째 자리까지만 남긴다. 유한하지 않은 값은 싣지 않는다.
    static func rounded(_ x: Double?) -> Double? {
        guard let x, x.isFinite else { return nil }
        return (x * 100).rounded() / 100
    }

    static func median(_ xs: [Double]) -> Double? {
        let finite = xs.filter { $0.isFinite }.sorted()
        guard !finite.isEmpty else { return nil }
        let mid = finite.count / 2
        return finite.count % 2 == 1 ? finite[mid] : (finite[mid - 1] + finite[mid]) / 2
    }

    enum DepthBand: Equatable { case below, band, beyond }

    // 측정이 수심을 주면 그 수심, 주지 않으면 마지막으로 아는 수심으로 대역을 가린다(권한 최대 6 m의 100–110 %가 band).
    static func depthBand(measured: Double?, lastKnown: Double) -> DepthBand {
        let reference: Double
        if let measured, measured.isFinite { reference = measured } else { reference = lastKnown }
        guard reference.isFinite else { return .below }
        if reference > bandUpperMeters { return .beyond }
        if reference >= bandLowerMeters { return .band }
        return .below
    }

    // "Version 27.0 (Build 24R5091f)" → "24R5091f"
    static func osBuild(fromVersionString s: String) -> String? {
        guard let r = s.range(of: "Build ") else { return nil }
        let build = s[r.upperBound...].prefix { $0.isLetter || $0.isNumber }
        return build.isEmpty ? nil : String(build)
    }

    // 워크아웃 진단 이벤트 → 실패 보고의 채널. HKWorkoutSessionState: ended = 3, stopped = 6.
    static func failureChannel(event: String, fields: [String: String]) -> String? {
        switch event {
        case "session_init_failed": return "init"
        case "begin_done": return fields["ok"] == "0" ? "begin" : nil
        case "sess_fail": return "fail"
        case "sess_state": return (fields["to"] == "3" || fields["to"] == "6") ? "end" : nil
        default: return nil
        }
    }

    // 원장 판정 줄(ledger on=…)이 어느 채널의 판정인가.
    static func ledgerChannel(on: String) -> String? {
        switch on {
        case "fail_init": return "init"
        case "fail_begin": return "begin"
        case "sess_fail": return "fail"
        case "sess_end": return "end"
        case "fail_unavail": return "unavail"
        default: return nil
        }
    }

    // 워크아웃이 활성이 됐다는 진단 줄인가 — 정상 시작(ledger on=begin_ok decision=activate), 수집 없이 유지(begin_fail_kept),
    // 남은 세션 채택(adopted).
    static func isWorkoutActivation(event: String, fields: [String: String]) -> Bool {
        switch event {
        case "ledger": return fields["on"] == "begin_ok" && fields["decision"] == "activate"
        case "begin_fail_kept", "adopted": return true
        default: return false
        }
    }

    // HealthKit 샘플의 소스 번들 식별자에서 UUID 모양의 조각을 '*'로 바꾼다. 워치가 쓴 샘플의 소스는
    // com.apple.health.<기기 UUID> 꼴이라, 그대로 두면 그 워치를 가리키는 고정 식별자가 피드백 첨부에 실린다.
    // 진단에는 '누가 썼는가'(Apple 기기 · 이 앱 · 다른 앱)만 필요하다. 진단 CSV의 src 칸도 이 값을 쓴다.
    static func sanitizedSource(_ source: String?) -> String? {
        guard let source else { return nil }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return uuidPattern.stringByReplacingMatches(in: source, options: [], range: range, withTemplate: "*")
    }

    private static let uuidPattern = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

    // 진단 필드 배열 → 사전. 같은 키가 둘이면 앞의 것(이벤트 고유 필드가 기본 칸보다 앞에 온다).
    static func fieldMap(_ fields: [(String, String)]) -> [String: String] {
        var map: [String: String] = [:]
        for (k, v) in fields where map[k] == nil { map[k] = v }
        return map
    }

    // MARK: - 기기 정보

    static func currentDevice(bundle: Bundle = .main, processInfo: ProcessInfo = .processInfo) -> Device {
        let v = processInfo.operatingSystemVersion
        let info = bundle.infoDictionary
        return Device(model: clip(WatchDepthCapability.modelIdentifier, 32),
                      osVersion: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
                      osBuild: clip(osBuild(fromVersionString: processInfo.operatingSystemVersionString), 32),
                      appVersion: clip(info?["CFBundleShortVersionString"] as? String, 32),
                      appBuild: clip(info?["CFBundleVersion"] as? String, 32),
                      sdk: clip(info?["DTSDKName"] as? String, 48),
                      depthCapability: WatchDepthCapability.current.rawValue)
    }

    static var motionAuthorizationRaw: Int? {
        #if canImport(CoreMotion) && os(watchOS)
        return CMWaterSubmersionManager.authorizationStatus.rawValue
        #else
        return nil
        #endif
    }

    // MARK: - 기록기

    // 다이브 동안 쌓는 값. 수심·워크아웃 경로가 사건마다 부르고, 스냅샷은 snapshot(...)이 만든다.
    // 다이브마다 새로 센다(beginDive). 마지막 워크아웃 실패만 다이브를 넘어 남는다 — 그것이 다음 제보에서 가장 먼저 읽힐 값이다.
    struct Recorder: Equatable {
        private(set) var motion = Motion()
        private(set) var depthPath = DepthPath()
        private(set) var lags: [Double] = []
        private(set) var failureReports = 0
        private(set) var ignoredReports = 0
        private(set) var lastEvent: WorkoutEvent?
        private(set) var pendingEvent: WorkoutEvent?
        private var pumpAwaitingDelivery = false
        private var sensorLostActive = false
        // 워크아웃을 멈추기 직전의 상태 — stopDiveWorkout이 상태를 지우기 전에 남긴다. 다시 활성이 되면 지운다.
        struct WorkoutStop: Equatable {
            var active: Bool
            var startupState: String
            var degraded: Bool
        }
        private(set) var workoutAtStop: WorkoutStop?
        private(set) var workoutEverActive = false
        private(set) var deepSourceWarningSeen = false

        init(lastEvent: WorkoutEvent? = nil) {
            self.lastEvent = lastEvent
        }

        mutating func beginDive(carrying lastEvent: WorkoutEvent?) {
            self = Recorder(lastEvent: lastEvent)
        }

        mutating func noteCM(depth: Double?, pressureKPa: Double?, state: String, maximumDepth: Double?,
                             lastKnownDepth: Double) {
            motion.measurements += 1
            motion.lastState = WatchDepthDiagnostics.clip(state, 24)
            if let m = WatchDepthDiagnostics.rounded(maximumDepth) { motion.maximumDepth = m }
            if let d = depth, d.isFinite, d > (motion.deepestDepth ?? -.infinity) {
                motion.deepestDepth = WatchDepthDiagnostics.rounded(d)
            }
            switch WatchDepthDiagnostics.depthBand(measured: depth, lastKnown: lastKnownDepth) {
            case .below:
                break
            case .band:
                motion.bandMeasurements += 1
                if depth == nil { motion.bandDepthNil += 1 }
                if pressureKPa == nil { motion.bandPressureNil += 1 }
            case .beyond:
                motion.beyondMeasurements += 1
                if depth == nil { motion.beyondDepthNil += 1 }
                if pressureKPa == nil { motion.beyondPressureNil += 1 }
            }
        }

        mutating func noteHKDelivery(via: String, isNewMeasurement: Bool, lag: TimeInterval, sampleCount: Int,
                                     source: String?) {
            switch via {
            case "initial": depthPath.deliveriesInitial += 1
            case "update": depthPath.deliveriesUpdate += 1
            case "builder": depthPath.deliveriesBuilder += 1
            default: break
            }
            if isNewMeasurement {
                depthPath.newMeasurements += 1
                if pumpAwaitingDelivery {
                    depthPath.pumpSuccesses += 1
                    pumpAwaitingDelivery = false
                }
                if lag.isFinite, lag >= 0 {
                    lags.append(lag)
                    if lags.count > WatchDepthDiagnostics.keptLags { lags.removeFirst(lags.count - WatchDepthDiagnostics.keptLags) }
                    if lag > (depthPath.lagMax ?? -.infinity) { depthPath.lagMax = WatchDepthDiagnostics.rounded(lag) }
                }
            }
            depthPath.maxSampleCount = max(depthPath.maxSampleCount, sampleCount)
            if sampleCount > 1 { depthPath.multiValueSampleSeen = true }
            if let s = WatchDepthDiagnostics.clip(WatchDepthDiagnostics.sanitizedSource(source), 80),
               !depthPath.hkSources.contains(s),
               depthPath.hkSources.count < WatchDepthDiagnostics.maxSources {
                depthPath.hkSources.append(s)
            }
        }

        // 워크아웃을 멈추기 직전(stopDiveWorkout의 첫 줄). 멈춘 뒤의 상태는 늘 idle이라 그 뒤의 스냅샷에는 이 값을 싣는다.
        mutating func noteWorkoutStop(active: Bool, startupState: String, degraded: Bool) {
            workoutAtStop = WorkoutStop(active: active, startupState: startupState, degraded: degraded)
        }

        mutating func notePumpRequery() {
            depthPath.pumpRuns += 1
            pumpAwaitingDelivery = true
        }

        // 보간 틱마다. 다이브 중에만 센다 — 물 밖에서 시계가 흐르는 것은 정상이다.
        mutating func noteDepthClock(age: TimeInterval, lost: Bool, diveActive: Bool) {
            guard diveActive else {
                sensorLostActive = false
                return
            }
            if age.isFinite, age > (depthPath.maxClockAge ?? -.infinity) {
                depthPath.maxClockAge = WatchDepthDiagnostics.rounded(age)
            }
            if lost && !sensorLostActive { depthPath.sensorLostCount += 1 }
            sensorLostActive = lost
        }

        mutating func noteOverlayShown() {
            depthPath.overlayCount += 1
        }

        // 워크아웃 진단 한 줄을 본다. 실패 채널의 줄은 판정을 기다리게 두고, 그 채널의 원장 판정이 오면 마지막 실패로 올린다.
        // 원장이 무시한 보고(남의 세션·같은 시도의 두 번째 채널)는 올리지 않는다. 참이면 저장·송신할 때다.
        mutating func noteWorkoutDiagnostic(event: String, fields: [(String, String)], at: Date,
                                            shareAuthorization: () -> Int?) -> Bool {
            let f = WatchDepthDiagnostics.fieldMap(fields)
            // 워크아웃이 활성이 되는 세 줄(정상 시작 · 수집 없이 유지 · 회수 채택). 활성이 됐으면 앞서 멈춘 기록은 끝 상태가 아니다.
            if WatchDepthDiagnostics.isWorkoutActivation(event: event, fields: f) {
                workoutEverActive = true
                workoutAtStop = nil
            }
            if event == "deep_source_warning" { deepSourceWarningSeen = true }
            if let channel = WatchDepthDiagnostics.failureChannel(event: event, fields: f) {
                pendingEvent = Self.event(channel: channel, fields: f, at: at, shareAuthorization: shareAuthorization())
                return false
            }
            if event == "ledger", let on = f["on"], let channel = WatchDepthDiagnostics.ledgerChannel(on: on),
               let decision = f["decision"] {
                if decision.hasPrefix("ignore") {
                    if pendingEvent?.channel == channel { pendingEvent = nil }
                    ignoredReports += 1
                    return false
                }
                var e: WorkoutEvent
                if let pending = pendingEvent, pending.channel == channel {
                    e = pending
                } else {
                    e = Self.event(channel: channel, fields: f, at: at, shareAuthorization: shareAuthorization())
                }
                pendingEvent = nil
                e.decision = WatchDepthDiagnostics.clip(decision, 32)
                e.kept = decision == "activate"
                lastEvent = e
                failureReports += 1
                return true
            }
            return event == "deep_source_warning"
        }

        private static func event(channel: String, fields f: [String: String], at: Date,
                                  shareAuthorization: Int?) -> WorkoutEvent {
            WorkoutEvent(channel: channel,
                         domain: WatchDepthDiagnostics.clip(f["domain"], 64),
                         code: f["code"].flatMap { Int($0) },
                         underlyingDomain: WatchDepthDiagnostics.clip(f["uDomain"], 64),
                         underlyingCode: f["uCode"].flatMap { Int($0) },
                         detail: WatchDepthDiagnostics.clip(f["desc"]),
                         attempt: (f["n"] ?? f["att"]).flatMap { Int($0) },
                         appState: f["app"].flatMap { Int($0) },
                         sessionState: f["ss"].flatMap { Int($0) },
                         shareAuthorization: shareAuthorization,
                         at: (at.timeIntervalSince1970 * 1000).rounded() / 1000)
        }

        // 호출부가 준 문자열도 여기서 길이를 자른다 — 스냅샷이 상한을 넘으면 저장·송신이 통째로 빠진다.
        func snapshot(capturedAt: Date, reason: String, device: Device, motionStatus: Motion, workout: Workout,
                      depthSource: String?, debugHooks: DebugHooks?) -> WatchDepthDiagnostics {
            // 메서드 참조 대신 클로저로 감싼다 — 참조는 격리 없는 함수 값이 되어 Swift 6에서 오류가 된다.
            let clip: (String?, Int) -> String? = { WatchDepthDiagnostics.clip($0, $1) }
            let dev = Device(model: clip(device.model, 32), osVersion: clip(device.osVersion, 32),
                             osBuild: clip(device.osBuild, 32), appVersion: clip(device.appVersion, 32),
                             appBuild: clip(device.appBuild, 32), sdk: clip(device.sdk, 48),
                             depthCapability: clip(device.depthCapability, 24))
            var m = motion
            m.authorization = motionStatus.authorization
            m.submersionAvailable = motionStatus.submersionAvailable
            if m.maximumDepth == nil { m.maximumDepth = WatchDepthDiagnostics.rounded(motionStatus.maximumDepth) }
            var w = workout
            if let stop = workoutAtStop {
                w.active = stop.active
                w.startupState = stop.startupState
                w.degraded = stop.degraded
            }
            w.startupState = clip(w.startupState, 24)
            w.failureReports = failureReports
            w.ignoredReports = ignoredReports
            w.everActive = workoutEverActive || (w.active ?? false)
            if deepSourceWarningSeen { w.deepSourceWarning = true }
            var d = depthPath
            d.lagMedian = WatchDepthDiagnostics.rounded(WatchDepthDiagnostics.median(lags))
            d.depthSource = WatchDepthDiagnostics.clip(depthSource, 16)
            return WatchDepthDiagnostics(capturedAt: (capturedAt.timeIntervalSince1970 * 1000).rounded() / 1000,
                                         reason: WatchDepthDiagnostics.clip(reason, 32),
                                         device: dev, motion: m, workout: w, lastWorkoutEvent: lastEvent,
                                         depthPath: d, debugHooks: debugHooks)
        }
    }
}

private extension KeyedDecodingContainer {
    // 없거나 형이 틀린 칸은 nil — 던지지 않는다.
    func diagValue<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}
