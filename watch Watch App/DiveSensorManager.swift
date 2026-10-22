//
//  DiveSensorManager.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import Foundation
import CoreMotion
import HealthKit
import Combine
import os

#if os(watchOS)
import WatchKit
#endif

// MARK: - Debug Logging Utility

/// Release 빌드에서 print 출력 제거 — App Review + 성능 최적화
/// @autoclosure: Release에서 문자열 생성 자체를 스킵 (인터폴레이션 비용 제거)
@inline(__always)
func diveLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}

/// 에러 전용 로거 — Release에서도 os.Logger로 기록
/// Instruments/Console.app에서 확인 가능, stdout 출력은 제거
private let _diveErrorLogger = Logger(subsystem: "dev.furyus.DiveComputer", category: "Error")

@inline(__always)
func diveError(_ message: @autoclosure () -> String) {
    let msg = message()
    #if DEBUG
    print("❌ \(msg)")
    #endif
    _diveErrorLogger.error("\(msg)")
}

// MARK: - v2.1.3 Workout 시작 진단 로거

/// v2.1.3 (2026-09-27, 오너 실기기 보고 '워크아웃 시작 실패' 토스트): 출시 빌드에서 워크아웃 시작 실패의 원인을 읽을 수 있게 한다.
///   diveError는 privacy 인자 없이 기록해 Console·sysdiagnose에서 HealthKit 오류 문장이 전부 `<private>`로 가려졌다 —
///   2.1.2까지 첫 실패의 정체를 알 길이 없었다. diveError 자체는 임의 문장을 싣으므로 그대로 두고, 워크아웃 이벤트만
///   이 로거로 **모든 필드를 public**으로 남긴다. 싣는 것은 상태·세션 식별자·횟수·HK 오류 domain/code/설명뿐이다(개인정보 없음).
///   읽는 법: Mac Console.app → 짝지은 워치 선택 → `subsystem:dev.furyus.DiveComputer category:Workout`.
private let _workoutDiagLogger = Logger(subsystem: "dev.furyus.DiveComputer", category: "Workout")

/// v2.1.3: Workout 진단 한 줄(.notice, 모든 필드 public). 필드는 `k=v`로 공백 구분한다.
nonisolated func workoutDiag(_ event: String, _ fields: [(String, String)] = []) {
    let body = fields.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
    _workoutDiagLogger.notice("wk \(event, privacy: .public) \(body, privacy: .public)")
}

/// v2.1.3: HealthKit 오류를 진단 필드로 — domain·code·설명(+ underlying domain·code). 오류가 없으면 빈 배열.
nonisolated func workoutErrorFields(_ error: Error?) -> [(String, String)] {
    guard let error else { return [] }
    let ns = error as NSError
    var fields: [(String, String)] = [("domain", ns.domain), ("code", "\(ns.code)"), ("desc", ns.localizedDescription)]
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
        fields.append(("uDomain", underlying.domain))
        fields.append(("uCode", "\(underlying.code)"))
    }
    return fields
}

/// v2.1.3: 진단용 세션 꼬리표(주소 기반, 16진). 같은 세션이 보낸 이벤트끼리 짝지어 읽는 용도 — 개인정보가 아니다.
nonisolated func workoutSessionTag(_ id: ObjectIdentifier?) -> String {
    guard let id else { return "-" }
    return String(UInt(bitPattern: id.hashValue), radix: 16)
}

// MARK: - Water Temperature Sample Admission

/// v2.0.1 (감사 3라운드 F049): 수온 표본 채택 규칙 — 수심 경로와 같은 계약을 수온에 적용한다.
///   **채택은 '더 새로운가'**, 측정 나이는 그 값을 '지금 수온'으로 써도 되는지를 정한다.
///
///   종전 결함 두 가지:
///   1. 최대 300 s 묵은 HK 표본을 채택한 뒤 신선도 시계를 수신 시각(`Date()`)으로 찍어 나이를 지웠다. 그 표본은
///      이후 90 s 동안 계기(`tempIsMeasured`)·저수온 경보·로그 적립에 '지금 수온'으로 쓰였다 — 최악 약 6.5분 전 물.
///   2. 순서 가드가 없어, 늦게 도착한 HK 배치(몇 분 전 측정)가 몇 초 전 CM 실측을 덮어쓰고 새 표본으로 한 번 더 적립됐다.
///
///   수심 쪽 교훈과의 차이: 수심은 '스트림 생존'과 '값 갱신' 두 시계가 필요했고 경보가 전달 지연에 맞춰
///   보정돼 있었다. 수온은 표시 전용 단일 시계라(감압·가스·상승·NDL 입력 아님) 측정 시각이 정직한 기준이다.
///   훗날 수온 스트림 생존성이 필요해지면 이 시계를 재사용하지 말고 별도 시계를 둘 것.
enum WaterTemperatureSampleAdmission {
    /// 측정 나이가 이보다 작을 때만 '지금 수온'이다. CM 수온 수신 주기(~60 s)보다 여유 있게(v5 r 2026-05-29의 90 s).
    static let freshWindow: TimeInterval = 90

    enum Decision: Equatable {
        /// 채택 — `sampleTime`이 새 신선도·순서 시계 값이다(측정 시각, 미래 시각은 now로 클램프).
        case accept(sampleTime: Date)
        /// 이전 다이브 표본 차단용 나이 상한 초과.
        case rejectTooOld
        /// 이미 채택한 표본보다 새롭지 않다(지연 배치·중복 전달).
        case rejectNotNewer
    }

    static func decide(measuredAt: Date,
                       now: Date,
                       lastAcceptedSampleTime: Date,
                       maxSampleAge: TimeInterval) -> Decision {
        // 시계 차로 미래 시각이 찍힌 표본이 신선도를 앞당겨 늘리거나 이후 실측을 막지 못하게 한다.
        let sampleTime = min(measuredAt, now)
        guard now.timeIntervalSince(sampleTime) <= maxSampleAge else { return .rejectTooOld }
        guard sampleTime > lastAcceptedSampleTime else { return .rejectNotNewer }
        return .accept(sampleTime: sampleTime)
    }

    /// 마지막 채택 표본의 **측정 시각** 기준 신선도.
    static func isFresh(lastSampleTime: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastSampleTime) < freshWindow
    }
}

// MARK: - Sensor Readiness State

/// 센서 하드웨어 + 권한 통합 상태
/// 하드웨어 존재 여부, HealthKit 권한 상태, 디버그 모드를 통합하여
/// UI 표시 + Ready/Dive 진입 가드에 단일 소스로 사용
///
/// 상태 전이:
///   앱 시작 → .permissionPending (Ultra) 또는 .unsupported (non-Ultra)
///   requestPermissions 성공 → .ready
///   requestPermissions 실패 → .permissionDenied
///   디버그 모드 ON → .debugOnly (하드웨어 무관)
///   디버그 모드 OFF → 이전 상태로 복원
enum DiveSensorReadiness: String, Equatable {
    /// Ultra 하드웨어 + HK 권한 완료 — 실제 다이빙 가능
    case ready = "Ready"
    /// Ultra 하드웨어 있으나 HK 권한 미요청/진행 중
    case permissionPending = "Permission Pending"
    /// Ultra 하드웨어 있으나 HK 권한 거부/에러 — CM 수심감지만 가능, 다이빙 불가
    case permissionDenied = "Permission Denied"
    /// 디버그 모드 활성 — 시뮬레이션으로 다이빙 테스트 가능
    case debugOnly = "Debug Only"
    /// 비-Ultra 하드웨어 (수심 센서 없음) — 시뮬레이션만 가능, 다이빙 불가
    case unsupported = "Unsupported Hardware"

    /// Ready 모드 진입 가능 여부
    var canEnterReadyMode: Bool {
        self == .ready || self == .debugOnly
    }

    /// 실제 Dive 시작 가능 여부
    var canStartDive: Bool {
        self == .ready || self == .debugOnly
    }

    /// 권한 관련 문제로 오버레이 표시 필요
    var needsPermissionOverlay: Bool {
        self == .permissionDenied || self == .unsupported
    }

    /// 하드웨어가 지원되는지 (Ultra 계열)
    var hasHardware: Bool {
        self != .unsupported && self != .debugOnly
    }

    /// 사용자에게 보여줄 상태 설명 (v5 r 2026-05-29: 로컬라이즈 — 라이브 노출 경로 영어 지원)
    var localizedDescription: String {
        switch self {
        case .ready:
            return "sensor.status.ready".localized
        case .permissionPending:
            return "sensor.status.permission_pending".localized
        case .permissionDenied:
            return "sensor.status.permission_denied".localized
        case .debugOnly:
            return "sensor.status.debug".localized
        case .unsupported:
            return "sensor.status.unsupported".localized
        }
    }
}

// MARK: - Sensor Freshness

/// 센서 데이터 신선도 (사용자 가시 상태)
/// AlarmEngine의 SensorStatus와 별도 — UI 배지 표시 전용
enum SensorFreshness: Equatable {
    case live                   // 정상 수신 중
    case delayed(seconds: Int)  // 5~15초 지연 (노란 경고)
    case lost                   // 15초+ 수신 없음 (빨간 경고)
}

/// 수심 데이터 소스 (CSV 로그 + 디버그용)
enum DepthSource: String {
    case cm = "CM"          // CMWaterSubmersionManager (Apple Watch Ultra, ≤6m)
    case hk = "HK"          // HealthKit anchored query
    case blend = "BLEND"    // 만들어지지 않는다(switch 호환용) — 살아 있는 CM 옆의 HK는 수심이 되지 않는다
    case debug = "DEBUG"    // 디버그 수심 오버라이드
    case none = "NONE"      // 초기 상태 (수신 없음)
}

// 전체 화면 'NO DEPTH SENSOR'의 게시 상태 — DepthAvailabilityPolicy.decide의 overlay와 같은 값이다.
// handoffPending은 switch·진단 CSV 호환용으로만 남아 있고 만들어지지 않는다.
enum DepthAvailability: Equatable {
    case available
    case handoffPending
    case unavailable(DepthUnavailableReason)

    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }
}

enum DepthUnavailableReason: String, Equatable {
    case authorizedLimitWithoutFallback = "CM_LIMIT_NO_FALLBACK"
    case allSourcesStale = "ALL_SOURCES_STALE"
    case workoutStartupFailed = "WORKOUT_START_FAILED"
    case healthKitQueryFailed = "HK_QUERY_FAILED"
}

enum DiveWorkoutStartupState: Equatable {
    case idle
    case starting(attempt: Int)
    case active
    case failed(message: String)
}

/// CM 상태/권한 한계 판정은 HealthKit·UI와 분리해 순수 로직으로 유지한다.
/// 실제 기기 없이도 6m 핸드오프 회귀 테스트가 가능하다.
struct DepthSourceArbitration {
    static let nearAuthorizedLimitRatio = 0.90

    static func cmRequiresFallback(
        state: CMDepthLimitState,
        depthMeters: Double?,
        maximumDepthMeters: Double?
    ) -> Bool {
        if state.requiresAlternateSource { return true }
        guard let depthMeters, let maximumDepthMeters,
              depthMeters.isFinite, maximumDepthMeters.isFinite,
              maximumDepthMeters > 0 else { return false }
        return depthMeters >= maximumDepthMeters * nearAuthorizedLimitRatio
    }
}

/// Apple Watch 센서 데이터를 관리하는 클래스
/// Ultra 모델에서는 실제 센서 사용, 일반 모델에서는 시뮬레이션
/// ★ v1.1: @MainActor 적용 — 모든 @Published 프로퍼티 접근이 메인 스레드에서 보장됨
@MainActor
class DiveSensorManager: ObservableObject {
    
    // MARK: - Published Properties

    /// v2.0: 원시 수심만 게시 — 필터링은 DepthFusionPipeline에서 처리
    @Published var rawDepth: Double = 0.0           // 원시 수심 (필터링 전)
    @Published var heartRate: Int = 0               // 심박수 (BPM)
    @Published var isUsingRealSensors: Bool = false // 실제 센서 사용 여부

    /// v1.1.7 (2026-09, 출시 감사): 액션 버튼 존재 여부(추정). watchOS는 이를 직접 묻는 공개 API가
    ///   없지만, 액션 버튼이 있는 기종과 수중 수심 하드웨어가 있는 기종(Ultra 계열)은 현재 동일하다.
    ///   STA/DYN은 수심 센서가 없어도 성립하므로 비-Ultra 워치에서도 실행될 수 있는데, 그때
    ///   Water Lock 화면이 "ACTION 버튼을 누르세요"라고만 안내하면 존재하지 않는 버튼을 가리킨다
    ///   (타이머를 멈출 방법이 화면에 없다). 이 값이 false면 크라운 잠금 해제 안내로 대체한다.
    nonisolated static var hasActionButton: Bool {
        if #available(watchOS 9.0, *) {
            return CMWaterSubmersionManager.waterSubmersionAvailable
        }
        return false
    }
    @Published var heading: Double = 0.0            // 나침반 방향 (0-360°)
    @Published var isWorkoutActive: Bool = false    // 워크아웃 세션 활성 여부
    // 깊은 수심원 경고 토스트 뒤에 측정된 새 HealthKit 수심이 들어온 횟수. DiveMainView가 **변화**를 보고 'Depth readings resumed'
    // (toast.dive_session_restored) 캡슐과 햅틱 하나를 낸다(WorkoutRestoredNotice). 값 자체에는 의미가 없다 — 증가가 사건이다.
    @Published private(set) var workoutRestoredNoticeCount = 0
    @Published var sensorWaterTemperature: Double? = nil   // 실제 센서 수온 (°C) — HealthKit/CM에서 수신
    /// v5 r (2026-05-29): 마지막 '신규' 수온 표본 시각 — stale 캐시값 재투입 방지용
    /// v2.0.1 (감사 3라운드 F049): **측정 시각**(HK endDate, CM은 수신 시각)이다. 종전에는 채택 순간 `Date()`로
    ///   찍어 표본의 나이를 지웠다 — 300 s 전 측정이 채택되면 그 뒤 90 s 동안 '지금 수온'으로 표시·경보·로그에
    ///   쓰였다(최악 약 6.5분 전 물의 값). 이 시계는 채택 순서 키도 겸한다: 단조 증가만 한다.
    private var lastTemperatureUpdate: Date = .distantPast
    /// 최근 신규 수온 수신 여부 (이 시간 지나면 estimator 추정 폴백으로 전환)
    /// v5 r (2026-05-29): 30s → 90s. CMWaterSubmersion 실제 수온 수신 주기(~60s)보다 짧으면
    ///   정상 다이브 중에도 센서↔추정 표시가 토글되며 수온이 24°C 앵커로 흔들림. 90s로 완화해
    ///   '영구 stale 고착 방지' 의도는 유지하되 정상 cadence에서는 안정적으로 센서값 유지.
    /// v2.0.1 (감사 3라운드 F049): 90 s는 이제 **측정 나이** 기준이다(WaterTemperatureSampleAdmission.isFresh).
    var hasFreshSensorTemperature: Bool {
        WaterTemperatureSampleAdmission.isFresh(lastSampleTime: lastTemperatureUpdate, now: Date())
    }
    /// v2.0.1 (감사 3라운드 F051·F058·F050): 마지막 **새** 센서 수온 표본을 받은 시각(읽기 전용).
    ///   로그 적립은 이 값이 바뀔 때만 한 번 한다 — 매 틱 적립하면 90 s 신선도 창 동안 끊긴 스트림의
    ///   마지막 값이 계속 쌓이고, 평균이 표본이 아니라 체류 시간 가중이 된다.
    var lastTemperatureSampleAt: Date { lastTemperatureUpdate }

    /// 센서 + 권한 통합 상태 (UI 가드 + 오버레이 표시의 단일 소스)
    @Published private(set) var sensorReadiness: DiveSensorReadiness = .permissionPending

    // v2.0 하위 호환: DiveMainView가 아직 참조하는 프로퍼티 (리팩토링 완료 후 제거)
    @Published var depth: Double = 0.0              // → DepthFusionPipeline.displayDepth
    @Published var internalDepth: Double = 0.0      // → DepthFusionPipeline.computeDepth
    /// v4.0.8 (audit fix S1): ceiling 위반 알람용 — surface snap 비적용 Kalman 출력.
    /// internalDepth가 다이빙 중 5초 stuck 후 0으로 snap돼 ceiling 알람을 무력화하는 edge-case 회피.
    @Published var bypassSnapDepth: Double = 0.0
    @Published var sensorFreshness: SensorFreshness = .live  // → DepthFusionPipeline.sensorFreshness
    @Published private(set) var depthAvailability: DepthAvailability = .available
    @Published private(set) var workoutStartupState: DiveWorkoutStartupState = .idle
    @Published private(set) var lastHKDepthQueryErrorMessage: String? = nil
    @Published private(set) var lastCMSensorErrorMessage: String? = nil
    @Published private(set) var lastCMSensorErrorAt: Date? = nil

    /// v1.2 (2026-06 점검9): CM 최신 수면 기압(bar) — 고도 보정용. nil = 미수신(비Ultra/권한 거부/디버그).
    ///   의도적으로 @Published 미사용: CM 측정 주기마다 view invalidation 방지 — DiveMainView가
    ///   다이브 시작·Ready 진입 시점에만 1회 읽는 스냅샷 소스라 관찰이 불필요.
    private(set) var latestSurfacePressureBar: Double? = nil

    /// 마지막 수심 업데이트 시간 (DepthFusionPipeline에서 sensor freshness 판정에 사용)
    /// v4.0.1: monotonic 사용 → DST/시간대 변경 시 false-positive 방지
    var timeSinceLastSensorUpdate: TimeInterval {
        max(0.0, ProcessInfo.processInfo.systemUptime - lastDepthUpdateMonotonic)
    }

    // 마지막 수락 측정이 '도착한' 뒤의 시간. 수락 경로만 찍는다 — 늦게 도착한 측정이 되감지 않고,
    // 측정이 아닌 것(물 밖 keep-alive·다이브 시작·리셋)이 줄이지 않는다.
    var timeSinceLastAcceptedDepthArrival: TimeInterval {
        max(0.0, ProcessInfo.processInfo.systemUptime - lastAcceptedDepthReceivedMonotonic)
    }

    // 새 측정이 staleAfter 넘게 도착하지 않았다 — 그 뒤의 수심은 이미 받은 측정의 반복이다.
    // 측정 쌍의 속도를 0으로 내리고(sparseDepthRateMps), 프리다이브 프로파일이 그 초를 반복으로 표시한다.
    // 디버그 수심 모드의 수심은 매 틱 새로 주어지는 값이다(수락 경로를 타지 않아 도착 시계가 서지 않는다) — 반복이 아니다.
    var isDepthHeld: Bool {
        if debugModeActive { return false }
        return timeSinceLastAcceptedDepthArrival > DepthAvailabilityPolicy.staleAfter
    }

    // 배달 나이 — 도착 뒤 시간과 통합 시계 나이 가운데 작은 쪽(다이브 시작·리셋이 시계를 지금으로 찍은 것을 따른다).
    // 통합 시계는 늦게 도착한 HK 측정을 측정 시각 쪽으로 되감으므로, 배달 주기 자체는 이것으로 잰다
    // (AlarmInput.depthDeliveryAge — SENSOR DELAY 한 에피소드가 배달 주기를 넘겼는가).
    var timeSinceLastDepthDelivery: TimeInterval {
        min(timeSinceLastSensorUpdate, timeSinceLastAcceptedDepthArrival)
    }

    // 마지막 수락 측정이 낡았는가(AlarmEngine → SENSOR DELAY). 임계는 DepthAvailabilityPolicy.staleAfter 한 곳이다.
    // 시계는 monotonic — DST 변경에도 흔들리지 않는다.
    var isStale: Bool {
        timeSinceLastSensorUpdate > DepthAvailabilityPolicy.staleAfter
    }

    // 수심 측정이 끊겼는가 — SENSOR LOST·프리다이브 샘플 중단·센서 유실 자동 종료의 입력.
    // 판정은 통합 신선도 시계의 나이 하나다(DepthAvailabilityPolicy). 워크아웃·배달 주기를 섞으면 살아 있는 수심을 가린다.
    var isUnavailable: Bool {
        depthVerdict.unavailable
    }

    private var depthVerdict: DepthAvailabilityPolicy.Verdict {
        DepthAvailabilityPolicy.decide(clockAge: timeSinceLastSensorUpdate,
                                       hkIsPrimary: hkIsPrimaryDepthSource,
                                       receivedThisDive: depthSampleReceivedThisDive)
    }

    // 지금 수심이 HealthKit에만 달려 있는가(CM이 한계 접근·초과를 보고했거나 마지막 수락 수심이 한계 대역 이상).
    // 마지막 수락이 HK라는 것만으로는 아니다(DepthAvailabilityPolicy.hkIsPrimary).
    var hkIsPrimaryDepthSource: Bool {
        DepthAvailabilityPolicy.hkIsPrimary(
            cmState: cmDepthLimitState,
            lastAcceptedDepth: rawDepth,
            cmMaximumDepth: cmAuthorizedMaximumDepth)
    }

    // 이번 틱의 측정 속도 읽기(SparseAscentRate) — 원천은 수락한 수심을 준 출처가 정한다(CoreMotion이면 틱 차분, HealthKit이면 9 s 기준 간격).
    // '모름'의 기준은 도착이다. isStale로 재지 않는다: 통합 시계는 늦게 도착한 측정을 되감아(10 s 넘게 늦으면 도착하자마자 낡음)
    // 속도가 한 틱도 살지 못하고, 물 밖 keep-alive가 그 시계를 찍는 동안에는 모름이 끝나지 않는다.
    private var measuredRateReading: SparseAscentRate.Reading {
        sparseAscentRate.reading(now: ProcessInfo.processInfo.systemUptime, depthHeld: isDepthHeld)
    }

    // 측정 속도(m/s, 양수 = 하강) — DiveCoreEngine이 1 Hz 틱 차분 대신 쓴다. nil이면 CoreMotion이 수심이라 틱 차분이다.
    // 속도를 모르면 0이다(ascentRateUnknown).
    var sparseDepthRateMps: Double? { measuredRateReading.rateMps }

    // 속도를 모른다(표시 '--') — 새 수락 측정이 staleAfter 넘게 도착하지 않았거나(HK는 새 HK 측정) 아직 쌍이 없다.
    var ascentRateUnknown: Bool { measuredRateReading.unknown }

    // 측정 상태의 읽기 전용 사본 — 진단·테스트용(어떤 측정이 어느 모드로 들어갔는가).
    var sparseRateState: SparseAscentRate { sparseAscentRate }

    // 마지막으로 잰 속도(m/s, 양수 = 하강). 켜진 상승 경보를 다음 측정이 반증할 때까지 유지하는 데만 쓴다(AscentAlarmHold).
    var sparsePairRateMps: Double? { measuredRateReading.pairRateMps }

    var hasRecentCMSensorError: Bool {
        guard let lastCMSensorErrorAt else { return false }
        return Date().timeIntervalSince(lastCMSensorErrorAt) <= 20.0
    }

    /// v1.2 (2026-06 실사용 점검): 동작 및 피트니스(CoreMotion) 권한 거부 여부.
    ///   CM 수심·자동 입수 감지는 이 권한에 의존하지만 sensorReadiness는 HK 권한 기준(.ready)이라
    ///   거부를 감지하지 못함. 거부 시 자동 감지만 죽고 수동 시작(액션 버튼)·워크아웃 HK 수심은
    ///   정상이므로 차단 용도가 아닌 안내(토스트/로그) 용도로만 사용할 것.
    var isMotionPermissionDenied: Bool {
        guard isUsingRealSensors else { return false }
        if #available(watchOS 10.0, *) {
            let status = CMWaterSubmersionManager.authorizationStatus
            return status == .denied || status == .restricted
        }
        return false
    }

    private var canStartAuthorizedSensorMonitoring: Bool {
        !isUsingRealSensors || sensorReadiness == .ready || sensorReadiness == .debugOnly
    }

    /// 수심 변화율 (m/s, 양수=하강, 음수=상승) — DepthFilter 고주기(4-10Hz) 기반
    /// v2.0: DepthFusionPipeline.velocity로 이관 예정, 하위 호환용 유지
    var depthRate: Double { depthFilter.depthRate }

    /// v5 r (2026-05-29): auto-zero 안정화 완료 여부 — 수중 재부팅 복구가 calcDepth를 신뢰할 시점 판단용
    var isDepthStabilized: Bool { depthFilter.isAutoZeroStabilized }

    // MARK: - Private Properties

    private let healthStore = HKHealthStore()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    /// H10: HKWorkoutSession/Builder delegate 전달용(ObservableObject는 NSObject delegate 직접 채택 불가).
    private let workoutForwarder = WorkoutSessionForwarder()
    /// OS가 워크아웃을 회수했을 때 재무장 횟수(다이브당) — 무한 재무장 루프 방지용 캡.
    private var workoutReArmCount = 0
    private let maxWorkoutReArm = 3
    /// v2.1.3 (델타 리뷰): 물 접촉 증거가 생기기 전(갑판)의 워치독 재무장 횟수 — 수중 예산(workoutReArmCount)과 따로
    ///   센다(WorkoutWriterWatchdog.budgetCount). 캡은 같은 maxWorkoutReArm, 리셋도 같은 자리(새 다이브).
    private var workoutDryReArmCount = 0
    /// v2.1.3: 워크아웃 시작의 세대·시도·시도 토큰·현재 세션 식별을 한곳에서 판정한다(WorkoutStartupLedger).
    ///   종전의 `workoutStartGeneration` 정수 하나는 재시도와 최종 실패에서 오르지 않았고, 이벤트가 어느 세션에서
    ///   왔는지 몰라 실패 한 번을 최종 실패로 부풀렸다 — 그 카운터는 이 원장으로 대체됐다.
    ///   최대 시도 수(종전 maxWorkoutStartupAttempts = 3)는 `workoutLedger.maxAttempts`가 단일 소스다.
    private var workoutLedger = WorkoutStartupLedger(maxAttempts: 3)
    // 이번 다이브에서 실패로 끝난 시작 시리즈 수 — WorkoutRetrySchedule의 상한 기준. 새 다이브 분기에서만 0이 된다.
    private var workoutFailedSeriesThisDive = 0
    // 마지막으로 시리즈가 실패한 시각 — 앱 활성 즉시 시도가 '예약한 다음 시리즈의 때'를 잰다(앞당기지 않게).
    private var lastWorkoutSeriesFailedAt: Date = .distantPast
    // 즉시 시도의 몫 — 입수(CM DidBegin)와 프리다이브 잠수 시작이 따로 갖는다. 수면에서 예약이 상한을 다 써도 남고,
    // 수면에서 손목이 물을 드나들며 입수 몫을 다 써도 잠수 시작 몫은 남는다.
    private var workoutEntryReserve = WorkoutEntryReserve()
    private var workoutDipReserve = WorkoutEntryReserve()
    // 이 프로세스에서 남은 워크아웃 회수를 이미 해 봤는가, 그리고 직전에 센 시작 실패의 domain·code(WorkoutRecoveryGate의 입력).
    // 프로세스 단위다 — 센서 매니저는 다이브 화면과 함께 새로 생기므로(다이브가 끝나면 화면이 닫힌다) 인스턴스에 두면
    // 런처에서 시작하는 모든 다이브가 '첫 시작'이 되어 회수를 먼저 하고, 세션이 워터락 요청 뒤에 생긴다.
    private static var processWorkoutRecoveryChecked = false
    private static var processLastWorkoutFailure: WorkoutFailureCode? = nil
    private var workoutRecoveryCheckedThisProcess: Bool {
        get { Self.processWorkoutRecoveryChecked }
        set { Self.processWorkoutRecoveryChecked = newValue }
    }
    private var lastWorkoutFailure: WorkoutFailureCode? {
        get { Self.processLastWorkoutFailure }
        set { Self.processLastWorkoutFailure = newValue }
    }
    // 시스템이 남은 워크아웃과 함께 앱을 다시 실행했는가(앱 델리게이트 handleActiveWorkoutRecovery가 알린다). 프로세스 단위다.
    // 이어받는 다이브의 회수 한도가 읽는다(WorkoutRecoveryGate.timeout).
    private(set) static var systemReportedLingeringWorkout = false
    static func noteSystemReportedLingeringWorkout() {
        systemReportedLingeringWorkout = true
    }
    // 회수를 기다리는 시리즈의 세대. 회수 결과와 타임아웃 가운데 먼저 온 쪽만 시도 1을 연다.
    private var workoutRecoveryPendingGeneration: Int? = nil
    // 지금 영속 상태에서 살아 있는 다이브를 이어받는 호출 안인가(restoringPersistedSession이 감싼 동안만 참).
    private(set) var workoutStartRestoresPersistedSession = false
    // 수집이 열리지 않은 채 유지한 세션인가. 다이브 끝에 저장하면 빈 워크아웃이 건강 기록에 남으므로 버린다.
    private(set) var workoutCollectionDegraded = false
    // 다이브 화면이 주입하는 두 판정 — 워크아웃 재시도가 착용자가 푼 워터락을 되돌려도 되는가, 지금 깊은 수심원 경고를 낼 다이브 맥락인가.
    // 주입 전이나 화면이 사라진 뒤에는 둘 다 '아니오'다(재시도·경고 없음).
    var workoutRetryAllowed: @MainActor () -> Bool = { false }
    var deepSourceWarningContext: @MainActor () -> DeepSourceWarning.DiveContext = { .notDiving }
    // 다이브 화면이 주입하는 세 번째 판정 — 이 세션이 수심을 기록하는가(스쿠버 · 수심 종목 프리다이브). 아니면(STA 등) 펌프가 쉰다.
    // 기본은 '예'다 — 주입이 빠져도 HealthKit 수심을 당기는 쪽이 안전하다.
    var hkDepthCaptureWanted: @MainActor () -> Bool = { true }
    // 다이브 화면이 주입하는 네 번째 판정 — 다이브 전 Ready가 무장돼 있고 물속 증거가 있는가. 참이면 다이브가 아니어도 펌프가
    // 쿼리를 다시 실행한다(HKDepthPump.Input.readyArmedInWater). 기본은 '아니오'다 — 주입 없이 다이브 밖에서 HealthKit을 당기지 않는다.
    var hkPumpReadyInWater: @MainActor () -> Bool = { false }
    // 깊은 수심원 경고가 난 횟수. 다이브 화면이 증가를 보고 토스트·햅틱을 낸다 — 값 자체에는 뜻이 없다.
    @Published private(set) var deepSourceWarningCount = 0
    private var deepSourceWarningFiredThisDive = false
    // 워크아웃 실패 토스트가 다이버에게 **실제로 보였는가**의 기억(WorkoutRestoredNotice).
    // 새 HealthKit 수심 측정을 받는 자리(ingestHKDepth)가 묻고, stopDiveWorkout이 지운다.
    private var workoutRestoredNotice = WorkoutRestoredNotice()
    private var workoutStartCallbacks: [(Bool) -> Void] = []
    private var heartRateQuery: HKQuery?
    private var depthQuery: HKQuery?
    // v1.2 (2026-06 hk-query-cost): HK 수심 쿼리 앵커 영속화 — 워치독 재시작 시
    //   전체 underwaterDepth 이력을 재조회/재정렬하지 않고 마지막 앵커 이후의
    //   NEW 샘플만 받아 UI 잰크/메모리/배터리 절감. 결과/업데이트 핸들러에서 갱신.
    //   nil이면 첫 실행(앵커 없음). 전체 센서 정지(stopRealSensors)에서만 nil로 리셋.
    private var depthQueryAnchor: HKQueryAnchor?
    private var temperatureQuery: HKQuery?
    /// v1.1.7: 수온 쿼리 앵커 — 재시작 시 전체 이력을 다시 받지 않게 한다(수심 리더와 동일 패턴).
    private var temperatureQueryAnchor: HKQueryAnchor?
    /// 채택 가능한 수온 표본의 최대 나이. 이보다 오래된 값은 '지금 수온'이 아니다.
    static let maxTemperatureSampleAge: TimeInterval = 300

    // 수심 필터링 — Kalman + Hysteresis + Surface Snap + Auto-Zero
    private let depthFilter = DepthFilter()
    private var lastDepthUpdateTime: Date = Date()
    /// v4.0.1 (Apr 28): monotonic 시계 — DST/시간대 변경에도 안전한 freshness 판정용.
    /// ProcessInfo.processInfo.systemUptime 기반으로 wall-clock 점프(DST 1시간 변경)에도 영향 받지 않음.
    /// 안전 critical 경로(센서 stale/unavailable 판정)에서만 사용.
    private var lastDepthUpdateMonotonic: TimeInterval = ProcessInfo.processInfo.systemUptime
    private(set) var hasReceivedDepthData: Bool = false  // 실제 수심 데이터를 받은 적 있는지 (false positive 방지)
    private var depthUpdateTimer: Timer?
    private var lastInterpolationTick: Date = Date()  // Timer 중단 감지용
    private var interpolationInterval: TimeInterval = 0.1  // 기본 10Hz (PowerPolicy에 의해 변경)
    private var hasLoggedAutoZero: Bool = false  // auto-zero 안정화 로그 1회 출력 플래그

    // 수심 소스 중재: 권한 한계 이내 CM은 저지연 우선, near/past-cap에서는 HK 우선.
    // 시각은 '콜백 수신 시각'이 아니라 실제 measurement/sample 시각을 보존한다.
    private var lastCMDepthTime: Date = .distantPast
    private var lastHKDepthTime: Date = .distantPast
    private var latestCMDepth: Double? = nil
    private var latestHKDepth: Double? = nil
    /// v2.0.1: CM이 마지막으로 **"물에 잠기지 않음"을 능동 보고**한 시각 — 물 밖 증거(cmReportsOutOfWater)의 원천.
    private var lastCMNotSubmergedAt: Date = .distantPast
    /// v2.0.1: HK가 **무엇이든** 배달한 마지막 시각 — 워치독의 리더/라이터 생존 판정용(수락 여부 무관).
    private var lastHKSampleDeliveredAt: Date = .distantPast
    /// v2.0.1: 이번 다이브(setDiveActive(true) 이후)에 수심 샘플을 한 번이라도 받았는가.
    ///   hasReceivedDepthData는 다이브 사이에도 세워지고(수면 휴식 중 헹굼·수면 수영) 복구 게이트가 읽으므로
    ///   '입수 전' 판정에 쓰면 두 번째 다이브에서 틀린다 — 그래서 다이브 단위 플래그를 따로 둔다.
    private var depthSampleReceivedThisDive = false
    /// v2.0.1: '물 밖' 증거로 인정하는 CM .notSubmerged 보고의 최대 나이.
    private let cmOutOfWaterEvidenceMaxAge: TimeInterval = 5.0
    /// v2.0.1 (감사 3라운드): CM **스트림 생존** 창 — '지금 물속인가'가 아니라 '센서가 응답은 하는가'.
    ///   CM은 상태가 바뀔 때만 알림을 게시하므로 물 접촉 '상태'는 조용히 굳는다. 반면 측정 콜백은
    ///   물 안팎을 가리지 않고 계속 오므로(물 밖 .notSubmerged 측정 포함 — f7264b8 실기기 근거),
    ///   그 시각이 '침묵한 CM'과 '조용히 물에 떠 있는 다이버'를 가르는 유일한 축이다.
    private let cmStreamLivenessMaxAge: TimeInterval = 60.0
    private var latestCMMeasurementTime: Date = .distantPast
    private var latestHKMeasurementTime: Date = .distantPast
    private var cmDepthLimitState: CMDepthLimitState = .unknown
    private var cmAuthorizedMaximumDepth: Double? = nil
    private let hkLiveSampleMaxAge: TimeInterval = 5.0

    // 수심을 준 출처별 측정 속도(SparseAscentRate). 새 HK 측정은 수심을 누가 주든 ingestHKDepth가 열에 쌓고, 출처는 수락 경로가 정한다.
    private var sparseAscentRate = SparseAscentRate()
    // 마지막 수락 측정이 도착한 monotonic 시각(timeSinceLastAcceptedDepthArrival). recordAcceptedDepthSample만 찍는다.
    private var lastAcceptedDepthReceivedMonotonic: TimeInterval = 0
    // CoreMotion 측정이 마지막으로 '지금 수심'의 증거였던 측정 시각(DeepSourceWarning.cmMeasurementSuppliesDepth).
    // 한계 초과·센서 오류 보고와 한계에 고정된 값은 찍지 않는다. CoreMotion 오류가 나면 지운다 — CM이 '지금' 수심을 주지 않는다는 뜻(cmSuppliesLiveDepth).
    private var lastLiveCMDepthAt: Date = .distantPast
    // 같은 증거의 시각을 **오류가 지우지 않는** 시계로 한 번 더 든다(깊은 수심원 경고의 침묵 기준). 찍는 자리는 lastLiveCMDepthAt와 같은 한 곳이고,
    // 리셋은 다이브 완전 초기화뿐이다. handleCMSensorError가 lastLiveCMDepthAt만 지우므로, 한계 대역을 맴돌다 CoreMotion 오류가 나도 침묵의 시작은
    // CM이 실제로 마지막으로 수심을 준 시각 그대로다 — 지우면 시작이 HK 주 소스 시각(맴돈 시간만큼 옛날)으로 되돌아가 HK가 흐르는데도 곧바로 알렸다(2.2.2 리뷰).
    private var cmLiveDepthEndedAt: Date = .distantPast
    // CoreMotion 값이 권한 최대 수심에 고정됐는가(DepthAvailabilityPolicy.CMPinnedValue) — 한계 대역의 수심이 읽는다.
    private var cmPinnedValue = DepthAvailabilityPolicy.CMPinnedValue()

    // DepthFilter의 auto-zero/복구 카운터를 보간 틱이 아닌 실제 샘플로만 구동.
    private var acceptedDepthSampleSequence: UInt64 = 0
    private var processedDepthSampleSequence: UInt64 = 0
    private var latestAcceptedDepthSampleTime: Date = .distantPast
    private var lastProcessedDepthSampleTime: Date = .distantPast

    // 현재 활성 수심 소스 (CSV 로그 + 디버그용)
    private(set) var currentDepthSource: DepthSource = .none

    // 나침반 — CompassView에서 직접 @ObservedObject로 관찰하여 나침반만 리렌더링
    let compassManager = CompassManager()

    // 나침반 heading 저빈도 포워딩 타이머 (1Hz)
    private var compassForwardingTimer: Timer?

    // 시뮬레이션용
    private var simulationTimer: Timer?
    private var hasRealHeartRate: Bool = false   // HealthKit에서 실제 심박수를 받았는지
    /// v1.1.7 (2026-09): 최근 30초 이내에 **실제** 심박 표본을 받았는가.
    ///   프리다이브 엔진이 심박 추이를 기록하기 전에 이 게이트를 통과시켜, 시뮬레이션/스테일 값이
    ///   최저·평균 심박을 오염시키지 않게 한다(같은 30초 기준을 시뮬레이션 억제에도 쓴다).
    var hasRealHeartRateSample: Bool {
        guard hasRealHeartRate, let t = lastHeartRateTime else { return false }
        return Date().timeIntervalSince(t) < 30
    }
    private var lastHeartRateTime: Date? = nil   // 마지막 심박수 수신 시간

    // NotificationCenter 옵저버 토큰
    private var cmDepthObserverToken: NSObjectProtocol?
    private var cmTempObserverToken: NSObjectProtocol?
    private var cmErrorObserverToken: NSObjectProtocol?
    // v1.2 (2026-06 점검9): CM 수면 기압 옵저버 — 고도 보정
    private var cmSurfacePressureObserverToken: NSObjectProtocol?
    // v3.2: CMWaterSubmersion begin/end 옵저버 — auto-zero 수중 보호
    private var submersionBeginObserverToken: NSObjectProtocol?
    private var submersionEndObserverToken: NSObjectProtocol?

    // HK 워치독 — writer(워크아웃)가 조용히 죽었는지만 본다. 리더 쿼리의 재실행은 펌프가 한다.
    private var hkWatchdogTimer: Timer?
    private let hkWatchdogInterval: TimeInterval = 10.0

    // HK 수심 펌프 — 앵커 쿼리를 다시 실행해 권한 한계 아래의 수심을 당겨 온다(판정은 HKDepthPump).
    private var hkDepthPumpTimer: Timer?
    private var hkPump = HKDepthPump.Ledger()
    // 수심 쿼리의 실행을 마지막으로 시도한 시각과, 지금 쿼리가 첫 결과를 아직 돌려주지 않았는가.
    // 결과가 오기 전에 끊으면 그 쿼리가 줄 값을 받지 못한다.
    private var depthQueryAttemptedAt: Date = .distantPast
    private var depthQueryInitialResultsPending = false
    // 이미 본 것보다 새로운 HK 측정을 마지막으로 받은 시각 — 펌프가 '스트림이 스스로 흐르는가'를 재는 기준이다.
    private var lastNewHKMeasurementAt: Date = .distantPast
    // 측정 나이 가드(20 s) 안의 새 HK 측정(0 근처로 버릴 값 제외)을, **받는 순간 CoreMotion이 수심을 주고 있지 않았을 때** 마지막으로 받은 시각 —
    // 깊은 수심원 경고가 'CM이 멈춘 뒤 HK 수심이 왔는가'를 여기서 읽는다(2.2.2). 살아 있는 CM 옆의 HK(한계 대역 keep-alive)는 찍지 않는다.
    // 앞 잠수·앞 구간의 값은 그대로 남으므로 경고 판정이 기준 시각과 견줘 읽는다(DeepSourceWarning.hkDeliveredSinceOrigin).
    private var lastHKDepthDeliveryWhileCMSilentAt: Date = .distantPast
    // 워치독이 writer의 침묵을 재기 시작하는 시각들(WorkoutWriterWatchdog.silenceReference).
    private var hkNeededSince: Date? = nil
    private var workoutActivatedAt: Date = .distantPast
    private var lastWriterReArmAt: Date = .distantPast
    // 빌더가 수집을 알린 횟수(다이브마다). 처음 몇 번만 진단 로그에 남긴다.
    private var builderCollectDiagCount = 0

    // 수심 경로 진단 스냅샷의 기록기(WatchDepthDiagnostics). 기록만 한다 — 수심·경보·워크아웃 판정은 이 값을 읽지 않는다.
    private var depthDiag = WatchDepthDiagnostics.Recorder()
    private var depthDiagPublishWork: DispatchWorkItem?
    // 스냅샷을 저장하는 곳. 테스트만 바꾼다.
    var depthDiagnosticsDefaults: UserDefaults = .standard

    // 디버그 모드: 수심 오버라이드 (시뮬레이터/실기기 모두에서 테스트용)
    @Published var debugModeActive: Bool = false
    @Published var debugDepth: Double = 0.0      // 디버그용 수심 (미터)

    // 다이빙 중 0m 보호 (DiveMainView에서 설정)
    // 다이빙 활성 시 센서 갭으로 인한 0m 드롭 방지
    private(set) var isDiveActive: Bool = false
    private var lastValidDepth: Double = 0.0       // 마지막 유효 수심 (>0.3m)
    private var zeroDepthCounter: Int = 0          // 연속 0m 카운터 (보간 틱 단위)
    /// v3.0: 15→5 — Apple Depth 앱 수준 빠른 수면 복귀 (1.5초→0.5초)
    /// 센서 갭 보호는 유지하면서 "1.4m 고착" 문제 근본 해결
    private let zeroDepthHoldTicks: Int = 5

    // 비다이빙(pre-entry) 0m 보호: isDiveActive=false 상태에서도
    // 최근 유효 수심이 있으면 짧은 홀드 로 센서 전환 갭 보호
    /// v3.0: 10→3 — 비다이빙 상태에서는 더 짧은 보호 (1초→0.3초)
    private let preEntryHoldTicks: Int = 3

    // ── EMA Pre-Filter (Kalman 앞단 스무딩) ──
    // 센서 노이즈를 사전 제거하여 Kalman 입력 품질 향상
    // 상황별 동적 alpha + spike rejection + stddev 안정도 체크
    private var emaSmoothedDepth: Double = 0.0      // EMA 스무딩된 수심 (m)
    private var emaInitialized: Bool = false         // 첫 유효 값 수신 여부
    private var lastStableDepth: Double = 0.0       // 스파이크 판정 기준 (마지막 안정 수심)
    private var consecutiveSpikeRejectCount: Int = 0  // 연속 스파이크 거부 카운터
    private let maxConsecutiveSpikeRejects: Int = DepthSpikeHold.maxRejectedTicks  // v2.8: 1초 at 10Hz — 센서 전환 시 빠른 적응 (2초→1초)
    private var spikeRejectStartedAt: TimeInterval = 0  // 이번 거부 구간의 첫 틱 시각(monotonic) — 4 Hz(AOD·저전력)에서 10틱이 2.5 s가 되지 않게
    private var recentDepthBuffer: [Double] = []    // 최근 3초 원시 수심 (stddev 계산용)
    private let stddevBufferSize: Int = 30          // 3s at 10Hz

    /// 해수/담수 밀도 설정 (DiveMainView에서 호출)
    func setWaterDensity(_ density: Double) {
        depthFilter.setWaterDensity(density)
    }

    /// 다이빙 모드 활성화/비활성화 (DiveMainView에서 호출)
    /// DepthFilter의 surface snap 억제 + 0m 보호 로직 동시 제어
    func setDiveActive(_ active: Bool) {
        // 이미 활성인데 다시 부르는 곳이 있다 — 센서 상실 hold·복구 무장의 마감(endDive 앞의 시드)과 수중 재부팅 재개.
        // 그 호출은 새 다이브가 아니므로 다이브 단위 진단 기록을 비우지 않는다.
        let wasActive = isDiveActive
        isDiveActive = active
        depthFilter.setDiveMode(active)
        if active {
            // v2.0 (2026-09, 실기기 현장 버그): **다이브 시작 시점에도 신선도 시계를 지금으로 찍는다.**
            //
            //   [증상] 실기기 울트라에서 배 위/육상에서 앱을 켜고 Ready로 무장한 뒤 액션 버튼으로
            //   다이빙을 시작하면, 입수하기도 전에 빨간 "수심 센서 없음 — 백업 컴퓨터로 안전하게
            //   상승하세요"(transientDepthUnavailableView)가 즉시 뜨고 8초 뒤 다이빙이 자동 종료됐다.
            //
            //   [원인] 물 밖에서는 CMWaterSubmersionManager가 깊이를 주지 않는다
            //   (updateDepthFromSubmersion의 `guard let depthMeters` 조기반환 → recordAcceptedDepthSample
            //   미호출). 그래서 timeSinceLastSensorUpdate는 **앱 실행 시점부터** 단조 증가하고,
            //   화면을 읽고 버튼을 두 번 누르는 사이 15초는 쉽게 넘는다. 그 상태로 다이브가 시작되면
            //   refreshDepthAvailability()의 `guard isDiveActive`가 열리면서 **첫 틱에 곧바로**
            //   .unavailable(.allSourcesStale)로 떨어졌다.
            //
            //   즉 다이브 시작이 '입수 전 대기 시간'을 신선도로 물려받은 것이 결함이었다.
            //   아래 resetSensorState()의 ":수심 갱신 시간을 현재로 세팅 → stale/lost 경고 즉시 발생 방지"가
            //   정확히 이 목적인데 종료 경로에만 걸려 있었다 — 시작 쪽에도 같은 의도를 적용한다.
            //
            //   [안전 방향] 경고를 없애는 것이 아니라 **세기 시작하는 시점을 옳게 잡는** 것이다.
            //   실제로 센서가 죽어 있으면 다이브 시작 15초 뒤에 정확히 같은 경고가 뜬다. 늦춰지는 구간은
            //   정의상 다이버가 수면에 있는 시작 직후 15초뿐이다.
            //
            //   resetSensorState() 전체를 부르지 않는 이유: 그것은 hasReceivedDepthData·EMA·필터 상태까지
            //   지우는데, 수중 재부팅 복구가 이 함수를 통해 무장한다(DiveSessionController.restoreFromPersistence).
            //   그 경로에서 상태를 날리면 복구 판정이 망가진다. 여기서는 신선도 시계만 만진다.
            lastDepthUpdateTime = Date()
            lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime
            // v2.0.1: 입수 전 판정은 다이브 단위다 — hasReceivedDepthData(복구 게이트용)는 건드리지 않는다.
            depthSampleReceivedThisDive = false
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): 출수 래치·onset·물 밖 적립도 다이브 단위다.
            //   추적 플래그 자체는 여기서 켜지 않는다 — 프리다이브·복구 무장도 이 함수를 부른다.
            lastSubmersionEventWasExit = false
            submersionBeganThisDive = false   // v2.1 (2026-09-25): 입수 전 물 밖 증거의 래치도 다이브 단위다
            diveActiveSince = Date()          // v2.1.3: 워치독의 '이번 다이브 물 접촉 증거' 기준 시각
            // 펌프의 물러서기와 워치독의 침묵 기준도 다이브 단위다 — 지난 다이브의 빈 재실행·필요 시각을 물려받지 않는다.
            hkPump.reset()
            hkNeededSince = nil
            // 깊은 수심원 경고도 다이브마다 한 번이다.
            deepSourceWarningFiredThisDive = false
            // 진단 통계도 다이브 단위다. 마지막 워크아웃 실패만 저장본에서 이어받는다(원격 삭제가 지웠으면 이어받지 않는다).
            // 이미 활성인 채 다시 부른 시드에서는 비우지 않는다 — 비우면 hold·복구 대기의 기록이 session_end 스냅샷에서 0으로 남는다.
            if !wasActive {
                depthDiag.beginDive(carrying: WatchDepthDiagnostics.decoded(
                    WatchDepthDiagnostics.storedData(depthDiagnosticsDefaults))?.lastWorkoutEvent)
            }
            // 측정 쌍의 속도(sparseAscentRate)는 다이브 시작에 비우지 않는다 — 측정의 연속이지 다이브 단위가 아니다.
            // 비우면 Ready(권한 한계 아래)에서 시작한 다이브의 첫 HK 계단이 틱 차분으로 읽혀 거짓 급상승이 된다.
            exitOnsetAt = nil
            depthAtExitOnset = 0
            outOfWaterCredit = ScubaOutOfWaterCredit.State()
        } else {
            // 다이빙 종료 시 전체 센서 상태 리셋
            resetSensorState()
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): 다이브가 끝나면 스쿠버 출수 추적도 끈다.
            //   (resetSensorState 안이 아니라 여기다 — stopDiveWorkout도 resetSensorState를 부른다.)
            scubaSurfaceExitTrackingEnabled = false
        }
    }

    /// 센서 관련 상태를 안전하게 초기화하는 단일 함수
    /// 호출 시점: 다이빙 종료, 비정상 종료, 앱 재시작, 포그라운드 복귀
    /// 워크아웃이나 쿼리는 건드리지 않음 — 상태 플래그만 리셋
    func resetSensorState() {
        // 0m 보호 상태
        zeroDepthCounter = 0
        lastValidDepth = 0.0

        // 센서 신선도 → .live (물 밖에서 거짓 SENSOR 경고 방지)
        sensorFreshness = .live
        depthAvailability = .available
        lastCMSensorErrorMessage = nil
        lastCMSensorErrorAt = nil
        lastHKDepthQueryErrorMessage = nil

        // 수신 플래그 리셋 (false positive 방지)
        hasReceivedDepthData = false
        depthSampleReceivedThisDive = false

        // 수심 갱신 시간을 현재로 세팅 → stale/lost 경고 즉시 발생 방지
        lastDepthUpdateTime = Date()
        lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime

        // EMA Pre-Filter 상태 리셋
        emaSmoothedDepth = 0.0
        emaInitialized = false
        lastStableDepth = 0.0
        consecutiveSpikeRejectCount = 0
        recentDepthBuffer.removeAll()

        acceptedDepthSampleSequence = 0
        processedDepthSampleSequence = 0
        latestAcceptedDepthSampleTime = .distantPast
        lastProcessedDepthSampleTime = .distantPast

        diveLog("🔄 Sensor state reset: freshness=.live, depth flags cleared")
    }

    /// 다이빙 세션 완전 초기화 — 모든 수심/센서 상태를 공장 초기화 수준으로 리셋
    /// 호출 시점: 앱 재시작, depth<0.2m 10초 지속, submersion false 10초, 워크아웃 종료, 비정상 종료
    /// resetSensorState()와 달리 수심 값, DepthFilter, 소스 추적까지 모두 초기화
    func hardResetDiveSession(reason: String) {
        // 1. 기존 resetSensorState() 호출 (0m 보호, freshness, 수신 플래그)
        resetSensorState()

        // 2. 수심 값 완전 초기화
        rawDepth = 0.0
        depth = 0.0
        internalDepth = 0.0
        bypassSnapDepth = 0.0

        // 3. DepthFilter 완전 리셋 (Kalman, surface snap, auto-zero)
        depthFilter.reset()

        // 4. 소스 추적 리셋
        currentDepthSource = .none
        lastCMDepthTime = .distantPast
        lastLiveCMDepthAt = .distantPast
        cmLiveDepthEndedAt = .distantPast
        cmPinnedValue = DepthAvailabilityPolicy.CMPinnedValue()
        sparseAscentRate.reset()
        lastHKDepthTime = .distantPast
        latestCMDepth = nil
        latestHKDepth = nil
        latestCMMeasurementTime = .distantPast
        latestHKMeasurementTime = .distantPast
        lastCMNotSubmergedAt = .distantPast
        lastHKSampleDeliveredAt = .distantPast
        lastNewHKMeasurementAt = .distantPast
        lastHKDepthDeliveryWhileCMSilentAt = .distantPast
        deepSourceWarningFiredThisDive = false
        hkNeededSince = nil
        hkPump.reset()
        cmDepthLimitState = .unknown
        cmAuthorizedMaximumDepth = nil

        // 5. isDiveActive 해제
        isDiveActive = false
        depthFilter.setDiveMode(false)
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 세션 완전 초기화 — 스쿠버 출수 추적·증거·적립도 끈다.
        scubaSurfaceExitTrackingEnabled = false
        lastSubmersionEventWasExit = false
        submersionBeganThisDive = false
        exitOnsetAt = nil
        depthAtExitOnset = 0
        outOfWaterCredit = ScubaOutOfWaterCredit.State()

        diveLog("🔥 Hard reset dive session: \(reason)")
    }

    // MARK: - Initialization
    
    init() {
        checkDeviceCapabilities()
        setupCompass()
        setupCMDepthObserver()
    }

    /// CMWaterSubmersionManager에서 수심 데이터를 수신하는 옵저버
    private func setupCMDepthObserver() {
        cmDepthObserverToken = NotificationCenter.default.addObserver(
            forName: .CMDepthUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let update = notification.object as? CMDepthMeasurementUpdate {
                Task { @MainActor [weak self] in
                    self?.updateDepthFromSubmersion(update)
                }
            } else if let depthMeters = notification.object as? Double {
                // 이전 통지 producer/테스트 호환. 상태·maximumDepth가 없으므로
                // 정상 CM 샘플로만 취급하되, 배포 경로는 구조체 통지를 사용한다.
                let update = CMDepthMeasurementUpdate(
                    depthMeters: depthMeters,
                    state: .unknown,
                    maximumDepthMeters: nil,
                    measuredAt: Date()
                )
                Task { @MainActor [weak self] in self?.updateDepthFromSubmersion(update) }
            }
        }
        // CM 수온 데이터 수신 옵저버
        cmTempObserverToken = NotificationCenter.default.addObserver(
            forName: .CMTemperatureUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let tempCelsius = notification.object as? Double {
                Task { @MainActor [weak self] in
                    self?.updateTemperatureFromSubmersion(tempCelsius)
                }
            }
        }
        // v1.2 (2026-06 점검9): CM 수면 기압(bar) 수신 — 최신값만 보관 (스냅샷 소스)
        cmSurfacePressureObserverToken = NotificationCenter.default.addObserver(
            forName: .CMSurfacePressureUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let surfaceBar = notification.object as? Double {
                Task { @MainActor [weak self] in
                    self?.latestSurfacePressureBar = surfaceBar
                }
            }
        }
        cmErrorObserverToken = NotificationCenter.default.addObserver(
            forName: .CMSensorError,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let error = notification.object as? Error {
                Task { @MainActor [weak self] in
                    self?.handleCMSensorError(error)
                }
            }
        }

        // v3.2: CMWaterSubmersion begin/end 이벤트 구독
        // 수중에서 앱 시작 시 auto-zero 잘못된 offset 채택 방어
        submersionBeginObserverToken = NotificationCenter.default.addObserver(
            forName: .WaterSubmersionDidBegin,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.depthFilter.handleSubmersionBegin()
                // v2.0.1 (오너 결정 2026-09-13 자동 종료): 물 접촉 — 출수 래치를 내리고 onset을 닫는다.
                //   물 밖 적립은 멈추되 되돌리지 않는다(5 s 이상 잠김이면 다음 측정·DidEnd에서 0).
                self.lastSubmersionEventWasExit = false
                // v2.1 (2026-09-25): 이번 다이브에 물 접촉이 한 번이라도 있었다 — 입수 전 물 밖 증거를 영구히 끈다
                //   (다이브 시작에서만 내린다). 그 뒤의 수면 증거는 DidEnd 래치를 요구하는 일반 경로가 맡는다.
                self.submersionBeganThisDive = true
                self.exitOnsetAt = nil
                if self.scubaSurfaceExitTrackingEnabled {
                    self.outOfWaterCredit = ScubaOutOfWaterCredit.step(self.outOfWaterCredit, .submersionBegan(at: Date()))
                }
                // v2.0.1 (출시 게이트 진단): DidBegin 시각 — 1~3 s 손목 담그기가 적립을 되돌리지 않는지,
                //   5 s 이상 잠김이 0으로 되돌리는지(게이트 6)를 아래 DidEnd 행과 짝지어 읽는다.
                #if os(watchOS)
                if DiveDebugLogger.shared.isLogging {
                    DiveDebugLogger.shared.event("cm_begin", [
                        ("rawDepth", String(format: "%.3f", self.rawDepth)),
                        ("credit", String(format: "%.1f", self.scubaOutOfWaterCreditSeconds)),
                        ("tracking", self.scubaSurfaceExitTrackingEnabled ? "1" : "0")
                    ])
                }
                #endif
                // 입수는 워크아웃 재시도의 기회다 — 실패한 시리즈 뒤 기다리는 중이면 지금 한 번 연다(워터락 게이트를 거친다).
                // 예약 상한이 아니라 입수 몫을 쓴다.
                self.retryWorkoutStartNow(.waterEntry, reason: "cm_begin")
            }
        }
        submersionEndObserverToken = NotificationCenter.default.addObserver(
            forName: .WaterSubmersionDidEnd,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.depthFilter.handleSubmersionEnd()
                // v4.0 (Apr 27): CM 수면 확정 시 EMA 캐시도 리셋 → spike rejection이
                // 새 baseline (0m 근처)을 즉시 수용 (기존: lastStableDepth=2.4m이면 1초 거부)
                self.consecutiveSpikeRejectCount = self.maxConsecutiveSpikeRejects  // 다음 샘플 강제 수용
                self.recentDepthBuffer.removeAll()
                self.recentDepthBuffer.reserveCapacity(self.stddevBufferSize)
                // v2.0.1 (오너 결정 2026-09-13 자동 종료): 최신 CM 이벤트 = 출수. 물 밖 증거의 한 조건이다
                //   (시간 창이 아니라 상태 일치 — DidEnd와 측정 콜백 사이 지연은 측정된 적이 없다).
                self.lastSubmersionEventWasExit = true
                if self.scubaSurfaceExitTrackingEnabled {
                    self.outOfWaterCredit = ScubaOutOfWaterCredit.step(self.outOfWaterCredit, .submersionEnded(at: Date()))
                }
                // v2.0.1 (출시 게이트 진단): 게이트 2(출수 후 DidEnd 지연)와 게이트 3(출수 시점의 마지막
                //   수중 CM 수심 분포 — 1.2 m 상한의 근거). 바로 위 주석이 "DidEnd와 측정 콜백 사이
                //   지연은 측정된 적이 없다"고 적어 둔 그 수치를 여기서 처음 남긴다.
                #if os(watchOS)
                if DiveDebugLogger.shared.isLogging {
                    DiveDebugLogger.shared.event("cm_end", [
                        ("lastCmDepth", self.latestCMDepth.map { String(format: "%.3f", $0) } ?? "nil"),
                        ("lastCmAge", String(format: "%.2f", max(0, min(Date().timeIntervalSince(self.lastCMDepthTime), 99_999)))),
                        ("lastMeasAge", String(format: "%.2f", max(0, min(Date().timeIntervalSince(self.latestCMMeasurementTime), 99_999)))),
                        ("rawDepth", String(format: "%.3f", self.rawDepth)),
                        ("credit", String(format: "%.1f", self.scubaOutOfWaterCreditSeconds)),
                        ("tracking", self.scubaSurfaceExitTrackingEnabled ? "1" : "0")
                    ])
                }
                #endif
            }
        }
    }
    
    deinit {
        // deinit에서 @MainActor 메서드 직접 호출 불가 (strict concurrency)
        // Timer와 NotificationCenter 해제만 수행
        depthUpdateTimer?.invalidate()
        simulationTimer?.invalidate()
        compassForwardingTimer?.invalidate()
        // v1.1.7 (2026-09, 출시 감사): hkWatchdogTimer만 해제 목록에서 빠져 있었다.
        //   Timer는 RunLoop가 강한 참조를 쥐고 반복 발화하므로, 해제하지 않으면
        //   센서 매니저가 사라진 뒤에도 워치독이 계속 돌며 self를 붙잡는다.
        hkWatchdogTimer?.invalidate()
        hkDepthPumpTimer?.invalidate()
        if let token = cmDepthObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = cmTempObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = cmErrorObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = cmSurfacePressureObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = submersionBeginObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = submersionEndObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
    }
    
    // MARK: - Public Methods

    /// 보간 타이머 주기 변경 (PowerPolicyManager에서 호출)
    /// 주기가 실제 변경되었을 때만 타이머 재시작
    func updateInterpolationInterval(_ newInterval: TimeInterval) {
        guard abs(newInterval - interpolationInterval) > 0.001 else { return }
        interpolationInterval = newInterval
        // 타이머가 활성 상태이면 새 주기로 재시작
        if depthUpdateTimer?.isValid == true {
            startDepthInterpolation()
        }
    }

    /// 수심 보간 타이머가 중단되었는지 확인하고 필요 시 재시작
    /// AOD/백그라운드 복귀 후 호출
    func ensureInterpolationTimerActive() {
        let gap = Date().timeIntervalSince(lastInterpolationTick)
        if gap > 1.0 || !(depthUpdateTimer?.isValid ?? false) {
            // 타이머가 중단됨 — 재시작
            startDepthInterpolation()
        }
    }

    /// 센서 모니터링 시작
    /// 중복 호출 방지: 기존 타이머/쿼리를 먼저 정리
    func startMonitoring() {
        guard canStartAuthorizedSensorMonitoring else {
            diveError("Sensor monitoring blocked — readiness=\(sensorReadiness.rawValue)")
            return
        }

        // 기존 타이머/쿼리 정리 (중복 실행 방지)
        depthUpdateTimer?.invalidate()
        depthUpdateTimer = nil
        simulationTimer?.invalidate()
        simulationTimer = nil

        if isUsingRealSensors {
            startRealSensors()
        } else {
            startSimulation()
            // 시뮬레이션 모드에서도 HealthKit 심박수 쿼리 시작 (실제 기기에서 실심박수 표시)
            startHeartRateSensor()
        }

        // 수심 보간 타이머 시작 (10Hz — HealthKit 배치 사이를 매끄럽게 보간)
        startDepthInterpolation()

        // 나침반 시작
        compassManager.startUpdating()
    }

    /// HealthKit OFF에서도 CM 통지→DepthFilter→UI 파이프라인의 보간 타이머는 필요하다.
    /// HK reader/workout은 시작하지 않고 비-HK 수심 처리만 구동한다.
    func startCoreMotionDepthProcessingOnly() {
        depthUpdateTimer?.invalidate()
        startDepthInterpolation()
        compassManager.startUpdating()
    }

    /// 센서 모니터링 중지
    func stopMonitoring() {
        if isUsingRealSensors {
            stopRealSensors()
        } else {
            stopSimulation()
            // 시뮬레이션 모드에서도 심박수 쿼리가 실행 중이면 정지 (누수 방지)
            if let query = heartRateQuery {
                healthStore.stop(query)
                heartRateQuery = nil
            }
        }

        // 수심 보간 타이머 중지
        depthUpdateTimer?.invalidate()
        depthUpdateTimer = nil

        // HK 워치독·펌프 중지
        stopHKWatchdog()
        stopHKDepthPump()

        // 나침반 중지
        compassManager.stopUpdating()
        compassForwardingTimer?.invalidate()
        compassForwardingTimer = nil
    }
    
    // MARK: - Private Methods - Compass
    
    private func setupCompass() {
        // 저빈도(1Hz) heading 포워딩 — displayData, 로그 등 비-compass UI에서 사용
        // 나침반 화면(CompassView)은 compassManager를 직접 @ObservedObject로 관찰 (30fps)
        // 이전 방식: 30fps heading → DiveSensorManager @Published → DiveMainView body 전체 invalidate (성능 문제)
        // 개선: CompassView만 30fps 리렌더, DiveMainView body는 1Hz heading만 수신
        compassForwardingTimer?.invalidate()
        compassForwardingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.heading = self.compassManager.heading
            }
        }
    }
    
    /// 나침반 방향을 문자열로 반환
    func headingString() -> String {
        compassManager.headingString()
    }
    
    /// HealthKit 권한 요청 + sensorReadiness 상태 업데이트
    ///
    /// 결과에 따라 sensorReadiness가 다음으로 전이:
    ///   허용(워크아웃 share 승인) → .ready (하드웨어 있는 경우) 또는 .unsupported 유지
    ///   거부/에러(워크아웃 share 거부 포함) → .permissionDenied (하드웨어 있는 경우) 또는 .unsupported 유지
    ///   디버그 모드 → 권한 결과 무관하게 .debugOnly로 오버라이드 가능
    ///
    /// v1.2 (2026-06 실사용 점검): requestAuthorization의 success는 '시트 처리 성공'일 뿐,
    ///   사용자가 전부 거부해도 true가 옴 → share 타입(워크아웃)의 authorizationStatus로 거부를 검출.
    ///   (read 타입(심박 등)의 거부는 HealthKit 프라이버시 정책상 앱이 알 수 없음)
    func requestPermissions(completion: @escaping (Bool) -> Void) {
        #if DEBUG
        // 📸 프로모 스크린샷/영상 캡처 전용: `-promoDepth`/`-promoFreedive` 인자면 HealthKit 권한 시트를
        //   띄우지 않고 즉시 성공 처리한다 — 시뮬레이터 디버그 센서(setDebugDepth)가 수심을 구동하므로
        //   HK가 불필요. DEBUG 빌드 + 캡처 인자에서만 발화하므로 Release/실사용 흐름에는 전혀 영향 없음.
        let promoCapture = ProcessInfo.processInfo.arguments.contains("-promoDepth")
            || ProcessInfo.processInfo.arguments.contains("-promoFreedive")
        if promoCapture {
            if !debugModeActive { setDebugMode(true) }
            sensorReadiness = .debugOnly
            completion(true)
            return
        }
        #endif
        guard HKHealthStore.isHealthDataAvailable() else {
            // v1.1.7 (2026-09, 현장 버그): 여기서 무조건 .unsupported로 내리던 것이
            //   "다이빙 중에 갑자기 '수심 센서 미지원 기기'가 뜨고 사용 불가"의 원인이었다.
            //
            //   1) isHealthDataAvailable()가 false인 것은 **HealthKit이 지금 못 쓰인다**는 뜻이지
            //      하드웨어가 없다는 뜻이 아니다. 울트라에서도 잠금·시스템 업데이트 등으로 일시적으로
            //      false가 될 수 있다. 이 함수의 다른 모든 전이는 `if isUsingRealSensors` 뒤에 있는데
            //      이 줄만 하드웨어 판정을 무시했다.
            //   2) .unsupported는 PermissionDeniedOverlay에서 **재시도 버튼이 없는** 종착 상태다
            //      (사용자가 바꿀 수 없는 하드웨어 문제라는 전제). 게다가 하드웨어 재검사(
            //      checkDeviceCapabilities)는 init에서 한 번만 도므로 한 번 걸리면 앱 재실행 전까지
            //      복구 경로가 없었다.
            //
            //   하드웨어가 있으면 복구 가능한 .permissionDenied로 보낸다(재시도 버튼 + 안내).
            //   하드웨어가 없을 때만 .unsupported를 유지한다.
            if sensorReadiness != .debugOnly {
                sensorReadiness = isUsingRealSensors ? .permissionDenied : .unsupported
            }
            diveLog("⚠️ HealthKit unavailable — readiness → \(sensorReadiness.rawValue) (hardware: \(isUsingRealSensors ? "present" : "absent"))")
            completion(false)
            return
        }

        // v1.1.7 (2026-09, 현장 버그): 다이빙이 진행 중이면 readiness를 **내리지 않는다**.
        //   .onAppear는 손목 내림/AOD 복귀·시트 닫힘·시스템 재실행으로 다이빙 도중에도 발화하고,
        //   그때 권한 재요청이 실패하면 이미 정상 동작 중인 세션이 차단 상태로 뒤집혔다.
        //   진행 중인 다이빙의 센서 파이프라인은 이미 살아 있으므로, 결과는 보고하되 상태는 보존한다.
        if isDiveActive && sensorReadiness == .ready {
            diveLog("ℹ️ 다이빙 중 권한 재요청 — readiness 보존(.ready)")
            completion(true)
            return
        }

        // v1.1.7: 권한 타입 목록은 PermissionPrimer(런처 사전 허용 시트)와 단일 소스 공유 — 두 경로가 다른 타입을 요청해
        //   한쪽만 허용되는 불일치를 구조적으로 차단.
        let typesToShare = PermissionPrimer.healthTypesToShare
        let typesToRead = PermissionPrimer.healthTypesToRead

        healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead) { success, error in
            DispatchQueue.main.async { [self] in
                // v1.2 (2026-06 실사용 점검): success == '요청 처리 성공' ≠ '사용자 허용'.
                //   워크아웃(share) 거부 시 .underwaterDiving 워크아웃 세션을 못 열어
                //   HK 수심(CM 6m 한계 너머)이 영영 안 들어옴 — .ready로 오진하면
                //   심박 '--'/워크아웃 미저장/6m 초과 수심 미갱신이 조용히 진행됨.
                //   share 타입은 authorizationStatus로 거부 검출 가능(read 타입은 불가) →
                //   거부 시 설계대로 .permissionDenied 전이(차단 toast + 복구 안내 오버레이, 보수적).
                let workoutShareDenied =
                    healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingDenied
                if success && !workoutShareDenied {
                    diveLog("✅ HealthKit authorization granted")
                    // 하드웨어가 있으면 .ready, 없으면 .unsupported 유지
                    if isUsingRealSensors {
                        sensorReadiness = .ready
                    }
                } else {
                    if let error = error {
                        diveError("HealthKit authorization error: \(error.localizedDescription)")
                    }
                    if workoutShareDenied {
                        diveLog("⚠️ HealthKit workout sharing denied — dive blocked until re-enabled")
                    }
                    // 하드웨어가 있으면 .permissionDenied, 없으면 .unsupported 유지
                    if isUsingRealSensors {
                        sensorReadiness = .permissionDenied
                    }
                }
                completion(success && !workoutShareDenied)
            }
        }
    }
    
    /// 시뮬레이션 상태 업데이트 (외부에서 호출)
    func updateSimulationState(isSubmerged: Bool, depth: Double, ascentRate: Double) {
        guard !isUsingRealSensors else { return }

        // HealthKit에서 실제 심박수를 받고 있으면 시뮬레이션 심박수를 덮어쓰지 않음
        // 최근 30초 이내에 실제 데이터가 있으면 실제 데이터 유지
        if hasRealHeartRate, let lastTime = lastHeartRateTime, Date().timeIntervalSince(lastTime) < 30 {
            return // 실제 심박수 데이터 유지
        }

        // HealthKit 데이터가 없는 경우에만 시뮬레이션 심박수 사용 (시뮬레이터용)
        #if targetEnvironment(simulator)
        if isSubmerged {
            let baseHR = 65
            let depthFactor = Int(depth * 2)
            let activityFactor = abs(ascentRate) > 0.3 ? 10 : 0
            self.heartRate = baseHR + depthFactor + activityFactor + Int.random(in: -3...3)
        } else {
            self.heartRate = 65 + Int.random(in: -2...2)
        }
        #endif
        // 실기기에서 HealthKit 데이터가 아직 없으면 0 유지 (표시에서 "--"로 처리)
    }
    
    // MARK: - Private Methods - Device Capabilities
    
    /// 하드웨어 재검사 — 오버레이의 '재시도'에서 호출한다.
    ///
    /// v1.1.7 (2026-09, 현장 버그): checkDeviceCapabilities는 init에서만 돌았다. 그래서 한 번
    /// .unsupported로 잘못 내려가면 하드웨어를 다시 보지 않아 앱을 재실행하기 전까지 복구 경로가
    /// 없었다. 재시도는 권한만이 아니라 하드웨어 판정부터 다시 한다.
    func recheckDeviceCapabilities() {
        guard sensorReadiness != .debugOnly else { return }
        checkDeviceCapabilities()
    }

    private func checkDeviceCapabilities() {
        // Apple Watch Ultra 하드웨어 감지
        // CMWaterSubmersionManager 가용 여부로 판단 (Ultra 전용)

        #if targetEnvironment(simulator)
        isUsingRealSensors = false
        sensorReadiness = .unsupported
        diveLog("⚠️ Running in Simulator - Using simulation mode")
        #else
        // v1.1.7 (2026-09, 감사): 하드웨어 판정을 HealthKit 가용성과 **분리**하고 단조(monotone)로 만든다.
        //
        //   종전에는 세 분기 모두 HKHealthStore.isHealthDataAvailable()을 전제로 해서, 그것이 일시적으로
        //   false면(잠금·시스템 업데이트 — requestPermissions의 v1.1.7 주석이 명시한 바로 그 조건)
        //   실제 울트라에서도 isUsingRealSensors = false, .unsupported로 떨어졌다. 그런데
        //   isUsingRealSensors를 쓰는 곳은 이 함수뿐이라 한 번 false가 되면 프로세스 수명 내내 남고,
        //   그 뒤로는 startMonitoring()이 시뮬레이션 분기를 타고(HK 리더 미시작), SENSOR LOST 경보가
        //   억제되고(DiveTickPlanner S2), 수중 복구 게이트가 영영 발화하지 못한다(H2 — 조직 로딩 동결).
        //   오버레이의 '재시도'가 이 경로를 직접 호출하므로, 현장 버그를 고치려고 넣은 버튼이 같은
        //   버그를 다시 만들 수 있었다.
        //
        //   이제 하드웨어는 CMWaterSubmersionManager.waterSubmersionAvailable(울트라 전용 하드웨어 신호,
        //   HealthKit과 무관)만으로 판단하고, **true에서 false로 강등하지 않는다**. HealthKit이 없어서
        //   막히는 것은 권한 문제이므로 복구 가능한 .permissionDenied로 보낸다.
        let hardwarePresent: Bool
        if #available(watchOS 10.0, *) {
            hardwarePresent = CMWaterSubmersionManager.waterSubmersionAvailable
        } else if #available(watchOS 9.0, *) {
            hardwarePresent = HKObjectType.quantityType(forIdentifier: .underwaterDepth) != nil
        } else {
            hardwarePresent = false
        }
        // 승격만 허용 — 한 번 감지한 하드웨어는 일시적 신호로 되돌리지 않는다.
        if hardwarePresent { isUsingRealSensors = true }

        if !isUsingRealSensors {
            sensorReadiness = .unsupported
            diveLog("⚠️ No depth hardware — simulation mode")
        } else if HKHealthStore.isHealthDataAvailable() {
            sensorReadiness = .permissionPending
            diveLog("✅ Ultra hardware detected (CMWaterSubmersion available)")
        } else {
            // 하드웨어는 있는데 HealthKit이 지금 안 된다 — 복구 가능한 상태로.
            sensorReadiness = .permissionDenied
            diveLog("⚠️ Ultra hardware present but HealthKit unavailable — readiness → permissionDenied")
        }
        #endif
    }
    
    // MARK: - Real Sensors
    
    private func startRealSensors() {
        // 워크아웃 세션은 다이빙 시작 시 startDiveWorkout()에서 시작됨
        // 여기서는 수심/심박수/수온 모니터링 쿼리만 시작
        // v1.2 (2026-06 P0 개인정보): HealthKit 토글 OFF면 HK READ 쿼리(수심/심박/수온)를
        //   아예 시작하지 않는다 — 시스템 권한이 이미 허용돼 있어도 토글 OFF는 'HK 미사용' 의사이므로
        //   런타임 HK 읽기를 차단한다. CMWaterSubmersion 수심(~6m, 비-HK)은 별개로 그대로 동작.
        //   (startDepthSensor/HeartRate/WaterTemperature도 동일 가드를 자체 보유 — 워치독 등 다른 진입점 방어)
        guard WatchSettingsManager.shared.settings.enableHealthKit else {
            diveLog("ℹ️ HealthKit 비활성(사용자 설정) — HK 수심/심박/수온 쿼리 미시작. CM 수심(~6m)만 사용")
            return
        }
        startDepthSensor()
        startHeartRateSensor()
        startWaterTemperatureSensor()
        ensureHKTimersStarted()
    }
    
    private func stopRealSensors() {
        workoutLedger.invalidate()  // 대기 중인 startup retry/callback 무효화 (v2.1.3: 원장이 세대를 소유)
        workoutStartupState = .idle
        finishWorkoutStartCallbacks(success: false, source: "stopRealSensors")
        // 센서 쿼리 먼저 정리
        if let query = depthQuery {
            healthStore.stop(query)
            depthQuery = nil
        }
        // v1.2 (2026-06 hk-query-cost): 전체 정지 시에만 앵커 리셋 — 다음 다이빙은
        //   새 baseline에서 시작(이전 다이빙 앵커 이월 방지). 워치독 재시작 경로는 미리셋.
        depthQueryAnchor = nil
        temperatureQueryAnchor = nil   // v1.1.7: 수온 anchor도 같은 시점에 초기화(수심과 동일 계약)

        if let query = heartRateQuery {
            healthStore.stop(query)
            heartRateQuery = nil
        }

        if let query = temperatureQuery {
            healthStore.stop(query)
            temperatureQuery = nil
        }

        // Workout 세션 종료 — endCollection → finishWorkout 완전 체인. 수집이 열리지 않은 세션은 저장하지 않고 버린다.
        if let session = workoutSession {
            session.end()
        }
        if let builder = workoutBuilder, workoutCollectionDegraded {
            builder.discardWorkout()
        } else if let builder = workoutBuilder {
            builder.endCollection(withEnd: Date()) { success, error in
                if let error = error {
                    diveError("Error ending workout builder: \(error.localizedDescription)")
                    return
                }
                guard success else { return }
                builder.finishWorkout { _, error in
                    if let error = error {
                        diveError("Error finishing workout: \(error.localizedDescription)")
                    }
                }
            }
        }
        workoutSession = nil
        workoutBuilder = nil
        workoutCollectionDegraded = false
        isWorkoutActive = false
    }
    
    // 워크아웃 세션(.underwaterDiving)의 시작 시리즈를 연다.
    // 권한 한계 아래의 수심 샘플(HealthKit underwaterDepth)을 누가 언제 쓰는지는 실기기에서 확인되지 않았다 —
    // 그래서 수심 리더와 펌프는 워크아웃의 상태를 보지 않고 돈다.
    private func beginWorkoutStartup() {
        #if DEBUG
        // 시험 훅(워크아웃 생략): 워치독·OS 회수 재무장도 이 함수로 세션을 연다 — 여기서도 만들지 않는다.
        if DepthTestHooks.shared.skipWorkout {
            logWorkoutDiagnostic("series_skip", [("why", "test_skip")])
            return
        }
        #endif
        let generation = workoutLedger.beginSeries(at: Date())
        startWorkoutSession(generation: generation, attempt: 1)
    }

    // 새 시작 시리즈를 연다. 남은 세션의 회수는 WorkoutRecoveryGate가 허락할 때만(이 프로세스의 첫 시작, 직전 실패가
    // '다른 워크아웃이 이미 있음') — 그 밖에는 곧바로 세션을 만들어, 다이브 시작에서 세션 생성이 워터락 요청보다 앞선다.
    private func openWorkoutSeries(reason: String) {
        let recoverFirst = WorkoutRecoveryGate.recoversFirst(checkedThisProcess: workoutRecoveryCheckedThisProcess,
                                                             lastFailure: lastWorkoutFailure)
        logWorkoutDiagnostic("series_open", [("path", recoverFirst ? "recover" : "direct"), ("why", reason)] + lastWorkoutFailureFields)
        if recoverFirst {
            recoverLingeringWorkoutThenStart()
        } else {
            beginWorkoutStartup()
        }
    }

    // 직전에 센 시작 실패의 domain·code — 재시도 진단 줄마다 붙인다(실제 거부 코드는 기기에서 아직 확인되지 않았다).
    private var lastWorkoutFailureFields: [(String, String)] {
        guard let f = lastWorkoutFailure else { return [("lastDomain", "-"), ("lastCode", "-")] }
        return [("lastDomain", f.domain), ("lastCode", "\(f.code)")]
    }

    // 시도 하나 = 원장이 발급한 티켓 하나 = 세션 하나. 재시도 클로저도 여기로 들어오며, 원장이 세대·예약 번호를
    // 확인해 발급을 거절하면(세대가 바뀜·같은 번호 중복·시리즈 실패 뒤) 아무것도 만들지 않는다.
    private func startWorkoutSession(generation: Int, attempt: Int) {
        guard let ticket = workoutLedger.issueAttempt(generation: generation, attempt: attempt, at: Date()) else {
            logWorkoutDiagnostic("attempt_skip", [("reqGen", "\(generation)"), ("n", "\(attempt)")])
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            finishWorkoutStartupFailure("Health data is unavailable", failure: nil, ticket: ticket, sessionID: nil, origin: "unavail")
            return
        }

        workoutStartupState = .starting(attempt: attempt)

        // 새 세션을 만들기 전에 앞 세션 객체가 끝나지 않은 채 남아 있지 않게 한다 — 덮어쓰면 고아가 '한 번에 하나' 규칙으로
        // 밀려나며 보낸 실패가 살아 있는 시도를 죽인다. 발급 직후라 원장의 현재 세션은 비어 있다(남은 참조는 현재 세션이 아니다).
        if let previous = workoutSession {
            logWorkoutDiagnostic("orphan_end", [("prev", workoutSessionTag(ObjectIdentifier(previous))),
                                                ("prevState", "\(previous.state.rawValue)")])
            if previous.state != .ended { previous.end() }
            workoutSession = nil
            workoutBuilder = nil
        }
        workoutCollectionDegraded = false

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .underwaterDiving
        configuration.locationType = .outdoor

        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            let sessionID = ObjectIdentifier(session)
            workoutSession = session
            workoutBuilder = builder
            workoutLedger.bind(sessionID, to: ticket)

            // 델리게이트 — OS가 세션을 회수하면 감지해 재무장한다. 전달자는 보낸 세션을 함께 넘겨 원장이 지금 시도의 것인지 가린다.
            workoutForwarder.owner = self
            session.delegate = workoutForwarder
            builder.delegate = workoutForwarder
            logWorkoutDiagnostic("session_created", [("n", "\(attempt)"), ("new", workoutSessionTag(sessionID))])

            let dataSource = HKLiveWorkoutDataSource(
                healthStore: healthStore,
                workoutConfiguration: configuration
            )
            builder.dataSource = dataSource
            // 기본 수집 목록에 수심이 들어 있는지 기록만 한다. 목록은 바꾸지 않는다.
            if attempt == 1 {
                logWorkoutDiagnostic("data_source", [("types", Self.collectedTypeNames(dataSource.typesToCollect))])
            }

            let startDate = Date()
            session.startActivity(with: startDate)
            builder.beginCollection(withStart: startDate) { [weak self, weak session] success, error in
                let ok = success && error == nil
                let message = error?.localizedDescription ?? "beginCollection returned success=false"
                let errorFields = workoutErrorFields(error)
                let failure = WorkoutFailureCode(error)
                // 보고 순간 세션이 돌고 있는가 — 돌고 있으면 수집 실패로 세션을 끊지 않는다.
                let sessionRunning = session?.state == .running
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.logWorkoutDiagnostic("begin_done", [
                        ("ok", ok ? "1" : "0"), ("n", "\(attempt)"), ("from", workoutSessionTag(sessionID)),
                        ("isCur", self.workoutLedger.isCurrent(sessionID) ? "1" : "0"),
                        ("running", sessionRunning ? "1" : "0")
                    ] + errorFields)
                    guard ok else {
                        self.finishWorkoutCollectionFailure(message, failure: failure, ticket: ticket, sessionID: sessionID,
                                                            sessionRunning: sessionRunning)
                        return
                    }
                    // 완료한 세션이 지금 시도의 세션이고 그 시도의 결과가 아직 정해지지 않았을 때만 활성이다.
                    let decision = self.workoutLedger.decideSuccess(ticket: ticket, session: sessionID)
                    self.logWorkoutDiagnostic("ledger", [("on", "begin_ok"), ("n", "\(attempt)"), ("decision", decision.diagText)])
                    guard decision == .activate else { return }
                    self.isWorkoutActive = true
                    self.workoutActivatedAt = Date()
                    self.workoutStartupState = .active
                    self.lastHKDepthQueryErrorMessage = nil
                    self.lastWorkoutFailure = nil
                    self.finishWorkoutStartCallbacks(success: true, source: "begin_ok")
                    diveLog("✅ Workout session started (.underwaterDiving, attempt \(attempt))")
                }
            }
        } catch {
            logWorkoutDiagnostic("session_init_failed", [("n", "\(attempt)")] + workoutErrorFields(error))
            finishWorkoutStartupFailure(error.localizedDescription, failure: WorkoutFailureCode(error), ticket: ticket,
                                        sessionID: nil, origin: "init")
        }
    }

    // 티켓이 있는 실패 보고(세션 생성 예외·HealthKit 사용 불가). 원장이 판정한다 —
    // 같은 시도의 두 번째 보고와 지금 세션이 아닌 세션의 보고는 무시된다.
    private func finishWorkoutStartupFailure(_ message: String, failure: WorkoutFailureCode?, ticket: WorkoutStartupLedger.Ticket,
                                             sessionID: ObjectIdentifier?, origin: String) {
        let decision = workoutLedger.decideFailure(ticket: ticket, session: sessionID,
                                                   retryAllowed: WatchSettingsManager.shared.settings.enableHealthKit,
                                                   at: Date())
        logWorkoutDiagnostic("ledger", [("on", "fail_\(origin)"), ("n", "\(ticket.attempt)"), ("decision", decision.diagText)])
        noteCountedWorkoutFailure(decision, failure)
        applyStartupFailureDecision(decision, message: message)
    }

    // beginCollection 실패 보고. 세션이 아직 돌고 있으면 끊지 않는다 — 세션·빌더를 두고 활성으로 본다(수집만 열리지 않음).
    // 세션이 돌지 않을 때만 그 시도의 실패로 센다(원장 decideCollectionFailure).
    private func finishWorkoutCollectionFailure(_ message: String, failure: WorkoutFailureCode?, ticket: WorkoutStartupLedger.Ticket,
                                                sessionID: ObjectIdentifier, sessionRunning: Bool) {
        let decision = workoutLedger.decideCollectionFailure(ticket: ticket, session: sessionID, sessionRunning: sessionRunning,
                                                             retryAllowed: WatchSettingsManager.shared.settings.enableHealthKit,
                                                             at: Date())
        logWorkoutDiagnostic("ledger", [("on", "fail_begin"), ("n", "\(ticket.attempt)"),
                                        ("running", sessionRunning ? "1" : "0"), ("decision", decision.diagText)])
        guard decision != .activate else {
            keepWorkoutWithoutCollection(attempt: ticket.attempt, failure: failure)
            return
        }
        noteCountedWorkoutFailure(decision, failure)
        applyStartupFailureDecision(decision, message: message)
    }

    // 수집이 열리지 않았지만 도는 세션을 이 다이브의 워크아웃으로 둔다. 끝낼 때 저장하지 않고 버린다(stopDiveWorkout).
    private func keepWorkoutWithoutCollection(attempt: Int, failure: WorkoutFailureCode?) {
        isWorkoutActive = true
        workoutCollectionDegraded = true
        workoutActivatedAt = Date()
        workoutStartupState = .active
        logWorkoutDiagnostic("begin_fail_kept", [("n", "\(attempt)"),
                                                 ("domain", failure?.domain ?? "-"),
                                                 ("code", failure.map { "\($0.code)" } ?? "-")])
        finishWorkoutStartCallbacks(success: true, source: "begin_fail_kept")
        diveLog("⚠️ Workout collection did not begin but the session is running — kept (attempt \(attempt))")
    }

    // 시리즈를 연 호출 밖에서 시작하는 시도 — 시도 2·3, 회수나 앞 세션 정리를 기다린 시도 1. 그 순간 착용자 해제 게이트를 다시 묻는다
    // (다이브 화면이 지금 읽은 OS 잠금으로 답한다). 닫혀 있으면 세션을 만들지 않고 시리즈를 실패로 닫는다 — 다음 시리즈는 재시도 일정이
    // 같은 게이트를 보며 상한을 쓰지 않고 기다렸다가 연다.
    private func startDeferredWorkoutAttempt(generation: Int, attempt: Int) {
        guard !workoutRetryAllowed() else {
            startWorkoutSession(generation: generation, attempt: attempt)
            return
        }
        guard workoutLedger.refuseAttempt(generation: generation, attempt: attempt) else {
            logWorkoutDiagnostic("attempt_skip", [("reqGen", "\(generation)"), ("n", "\(attempt)")])
            return
        }
        logWorkoutDiagnostic("attempt_refused", [("n", "\(attempt)"), ("why", "wearerReleasedLock")])
        applyStartupFailureDecision(.fail, message: "wearer released Water Lock before attempt \(attempt)")
    }

    // 원장이 센 실패만 '직전 실패'로 남긴다. 무시된 보고(남의 세션·같은 시도의 두 번째 채널)는 남기지 않는다.
    private func noteCountedWorkoutFailure(_ decision: WorkoutStartupLedger.Decision, _ failure: WorkoutFailureCode?) {
        switch decision {
        case .retry, .fail: lastWorkoutFailure = failure
        case .ignore, .activate, .reArm: break
        }
    }

    // 원장 판정의 적용 — 시리즈 안의 재시도 하나 예약, 또는 시리즈 실패. 원장이 이미 셌으므로 여기서는 세지 않는다.
    // 여기 오는 세션은 이미 죽었거나 한 번도 돌지 않았다 — 끝내지 않으면 다음 시도의 세션에 밀려 고아가 된다.
    // 시리즈 실패는 원장이 판정 순간 세대를 올린 뒤에 온다. 시작 콜백은 그때 한 번이고, 다음 시리즈는 콜백 없이 예약한다.
    private func applyStartupFailureDecision(_ decision: WorkoutStartupLedger.Decision, message: String) {
        switch decision {
        case .retry(let nextAttempt):
            diveError("Workout startup failed (attempt \(nextAttempt - 1)/\(workoutLedger.maxAttempts)): \(message)")
            workoutSession?.end()
            workoutSession = nil
            workoutBuilder = nil
            isWorkoutActive = false
            workoutStartupState = .starting(attempt: nextAttempt)
            let generation = workoutLedger.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + WorkoutRetrySchedule.attemptDelay(beforeAttempt: nextAttempt)) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, generation == self.workoutLedger.generation else { return }
                    self.startDeferredWorkoutAttempt(generation: generation, attempt: nextAttempt)
                }
            }
        case .fail:
            diveError("Workout startup series failed (attempt \(workoutLedger.attempt)/\(workoutLedger.maxAttempts)): \(message)")
            let failedGeneration = workoutLedger.generation   // 원장이 .fail 판정(또는 시도 거절)에서 이미 올린 세대
            workoutSession?.end()
            workoutSession = nil
            workoutBuilder = nil
            isWorkoutActive = false
            workoutStartupState = .failed(message: message)
            workoutFailedSeriesThisDive += 1
            lastWorkoutSeriesFailedAt = Date()   // 다음 시리즈의 때는 여기서부터 잰다(예약·앱 활성 같은 기준)
            finishWorkoutStartCallbacks(success: false, source: "series_fail")
            scheduleWorkoutRetrySeries(afterFailureGeneration: failedGeneration)
        case .ignore, .activate, .reArm:
            // .ignore: 같은 시도의 두 번째 보고·남의 세션 — 세지 않고, 끝내지 않고, 참조를 지우지 않는다.
            // .activate·.reArm은 여기로 오지 않는다(수집 실패의 유지와 OS 회수는 각자 처리한다).
            break
        }
    }

    // 실패한 시리즈 뒤 WorkoutRetrySchedule의 간격으로 새 시리즈를 예약한다. 상한에 닿으면 더 열지 않는다.
    private func scheduleWorkoutRetrySeries(afterFailureGeneration failedGeneration: Int) {
        guard let delay = WorkoutRetrySchedule.seriesDelay(afterFailedSeries: workoutFailedSeriesThisDive) else {
            logWorkoutDiagnostic("retry_series", [("decision", "budget_spent"), ("series", "\(workoutFailedSeriesThisDive)")]
                                 + lastWorkoutFailureFields)
            return
        }
        logWorkoutDiagnostic("retry_series", [("decision", "scheduled"), ("delay", String(format: "%.0f", delay)),
                                              ("series", "\(workoutFailedSeriesThisDive)"), ("failGen", "\(failedGeneration)")]
                             + lastWorkoutFailureFields)
        checkWorkoutRetrySeries(scheduledGeneration: failedGeneration, after: delay)
    }

    // 예약한 재시도의 실행 판정. 실행 순간 다시 본다 — 다이브가 끝났거나 다른 경로가 새 시리즈를 열었으면 버리고,
    // 백그라운드·착용자 해제처럼 풀릴 수 있는 이유면 상한을 쓰지 않고 다시 본다.
    private func checkWorkoutRetrySeries(scheduledGeneration: Int, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let verdict = WorkoutRetrySchedule.decide(scheduledGeneration: scheduledGeneration, ledger: self.workoutLedger,
                                                          failedSeries: self.workoutFailedSeriesThisDive,
                                                          conditions: self.workoutRetryConditions)
                self.logWorkoutDiagnostic("retry_series", [("decision", verdict.diagText), ("failGen", "\(scheduledGeneration)"),
                                                           ("diveActive", self.isDiveActive ? "1" : "0")])
                switch verdict {
                case .start:
                    self.openWorkoutSeries(reason: "retry")
                case .wait:
                    self.checkWorkoutRetrySeries(scheduledGeneration: scheduledGeneration,
                                                 after: WorkoutRetrySchedule.blockedRecheckSeconds)
                case .drop:
                    break
                }
            }
        }
    }

    // 앱이 다시 앞에 왔거나(scenePhase .active) 물에 들어갔을 때(CM DidBegin) 또는 프리다이브 잠수가 시작됐을 때 — 실패한 시리즈 뒤
    // 기다리는 중이면 지금 한 번 연다. 다른 때(시작 중·활성·다이브 아님)에는 아무것도 하지 않는다.
    // 앱 활성은 예약한 다음 시리즈의 때가 됐을 때만, 입수·잠수 시작은 각자의 몫으로 연다(WorkoutRetrySchedule.decideImmediate).
    func retryWorkoutStartNow(_ trigger: WorkoutRetrySchedule.ImmediateTrigger, reason: String) {
        let now = Date()
        let verdict = WorkoutRetrySchedule.decideImmediate(trigger, ledger: workoutLedger, failedSeries: workoutFailedSeriesThisDive,
                                                           secondsSinceSeriesFailed: now.timeIntervalSince(lastWorkoutSeriesFailedAt),
                                                           reserve: trigger == .dipStart ? workoutDipReserve : workoutEntryReserve,
                                                           now: now, conditions: workoutRetryConditions)
        switch verdict {
        case .start:
            switch trigger {
            case .waterEntry: workoutEntryReserve.noteOpened(at: now)
            case .dipStart: workoutDipReserve.noteOpened(at: now)
            case .foreground: break
            }
            logWorkoutDiagnostic("retry_series", [("decision", "start_now"), ("why", reason),
                                                  ("series", "\(workoutFailedSeriesThisDive)"),
                                                  ("entry", "\(workoutEntryReserve.opened)"), ("dip", "\(workoutDipReserve.opened)")])
            openWorkoutSeries(reason: reason)
        case .wait:
            logWorkoutDiagnostic("retry_series", [("decision", verdict.diagText), ("why", reason)])
        case .drop:
            // 앱 활성의 버림(대개 '때가 아님')은 손목을 들 때마다 나므로 남기지 않는다. 입수·잠수 시작의 버림은 드물어 남긴다.
            if trigger != .foreground {
                logWorkoutDiagnostic("retry_series", [("decision", verdict.diagText), ("why", reason),
                                                      ("entry", "\(workoutEntryReserve.opened)"), ("dip", "\(workoutDipReserve.opened)")])
            }
        }
    }

    // 재시도 실행 조건. 워터락 게이트는 다이브 화면이 준다(주입 전에는 거짓 — 재시도하지 않는다).
    private var workoutRetryConditions: WorkoutRetrySchedule.Conditions {
        WorkoutRetrySchedule.Conditions(diveActive: isDiveActive, workoutActive: isWorkoutActive,
                                        healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit,
                                        debugMode: debugModeActive, appInBackground: appIsInBackground,
                                        wearerAllowsRestart: workoutRetryAllowed())
    }

    private var appIsInBackground: Bool {
        #if os(watchOS)
        return WKApplication.shared().applicationState == .background
        #else
        return false
        #endif
    }

    // DiveMainView가 깊은 수심원 경고의 토스트(toast.workout_unavailable_depth_fmt)를 실제로 띄웠다.
    // 그 뒤에 측정된 새 HealthKit 수심이 들어오면 'Depth readings resumed'(toast.dive_session_restored)를 한 번 알린다(WorkoutRestoredNotice).
    func noteWorkoutFailureToastShown() {
        workoutRestoredNotice.noteFailureToastShown(at: Date())
        logWorkoutDiagnostic("restore_notice", [("on", "failure_toast")])
    }

    // HealthKit 측정이 수심이 됐다(수락, 또는 한계 대역에서 CM 대신 쓰임). 실패 토스트 뒤에 측정됐다면 수심이 돌아온 것이다 — 한 번 알린다.
    // 워크아웃이 활성이 된 것만으로는 알리지 않는다: 그것은 수심이 온다는 증거가 아니다.
    private func noteFreshHKDepthForRestoredNotice(measuredAt: Date) {
        guard workoutRestoredNotice.freshDepthArrived(measuredAt: measuredAt) else { return }
        workoutRestoredNoticeCount &+= 1
        logWorkoutDiagnostic("restore_notice", [("on", "restored"), ("src", "fresh_hk_depth")])
        diveLog("✅ HealthKit depth arrived after the failure toast — notifying the diver")
    }

    private func finishWorkoutStartCallbacks(success: Bool, source: String) {
        let callbacks = workoutStartCallbacks
        workoutStartCallbacks.removeAll()
        logWorkoutDiagnostic("callbacks", [("ok", success ? "1" : "0"), ("src", source), ("n", "\(callbacks.count)")])
        callbacks.forEach { $0(success) }
    }

    // MARK: - H10: 워크아웃 OS 회수 감지/복구
    /// HKWorkoutSession 상태 변화(forwarder 경유, HK 큐 → 메인 디스패치).
    /// 의도적 종료는 stopDiveWorkout()가 isWorkoutActive를 먼저 내리므로, 여기서 isWorkoutActive==true면
    /// "예기치 않은 OS 회수"로 보고 죽은 세션을 정리한 뒤(HR/수온 동결 방지) 재무장한다(다이브당 캡).
    /// v2.1.3: 보낸 세션이 **활성인 현재 세션**일 때만이다(원장 decideSessionEnded). 끝낸 세션·밀려난 형제·지난 시도의
    ///   세션이 보낸 .ended/.stopped는 무시한다 — 종전에는 그것이 방금 활성이 된 새 세션의 회수로 읽혀 현재 참조를
    ///   버리고 재무장 예산을 썼고, 새로 연 세션이 살아 있는 세션을 밀어냈다.
    ///   시작 중인 **지금 시도의** 세션이 끝난 것은 그 시도의 실패로 판정한다(재시도·최종 실패 — 원장이 한 번만 센다).
    fileprivate func handleWorkoutSessionStateChange(to toState: HKWorkoutSessionState, from session: HKWorkoutSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let sessionID = ObjectIdentifier(session)
            self.logWorkoutDiagnostic("sess_state", [("from", workoutSessionTag(sessionID)),
                                                     ("isCur", self.workoutLedger.isCurrent(sessionID) ? "1" : "0"),
                                                     ("to", "\(toState.rawValue)")])
            guard toState == .ended || toState == .stopped else { return }
            let decision = self.workoutLedger.decideSessionEnded(sessionID,
                                                                 retryAllowed: WatchSettingsManager.shared.settings.enableHealthKit,
                                                                 at: Date())
            self.logWorkoutDiagnostic("ledger", [("on", "sess_end"), ("decision", decision.diagText)])
            switch decision {
            case .retry, .fail:
                // 결과가 정해지지 않은 지금 시도의 세션이 끝났다 = 그 시도의 실패(오류 코드 없음). 원장이 토큰을 소모했으므로
                // 같은 시도의 didFail·beginCollection 보고는 뒤에 와도 무시된다.
                self.noteCountedWorkoutFailure(decision, nil)
                self.applyStartupFailureDecision(decision, message: "Workout session ended during startup (state=\(toState.rawValue))")
                return
            case .ignore, .activate:
                return   // 남의 세션의 종료 — 앱이 스스로 끝낸 세션(정상·의도적 종료) 포함
            case .reArm:
                break
            }
            diveError("⚠️ Workout session unexpectedly ended by OS (state=\(toState.rawValue)) — re-arming")
            self.isWorkoutActive = false
            self.workoutSession = nil   // 죽은 세션 참조 정리 → startWorkoutSession이 깨끗이 새로 생성
            self.workoutBuilder = nil
            guard WatchSettingsManager.shared.settings.enableHealthKit else { return }
            guard self.workoutReArmCount < self.maxWorkoutReArm else {
                diveError("⚠️ Workout re-arm cap (\(self.maxWorkoutReArm)) reached — HR/temp off for rest of dive (CoreMotion depth unaffected)")
                return
            }
            self.workoutReArmCount += 1
            self.beginWorkoutStartup()
            // 리더·워치독·펌프가 죽어 있으면 함께 살린다(살아 있으면 건드리지 않는다).
            self.ensureHealthKitReadersStarted()
        }
    }

    /// v2.1.3: didFailWithError — 보낸 세션을 원장에 물어 판정한다.
    ///   · 지금 시도의 세션(시작 중): 그 시도의 실패로 한 번만 계산(두 번째 채널 보고는 무시).
    ///   · 활성인 현재 세션: OS 회수(H10) — 종전과 같이 재무장.
    ///   · 그 밖의 세션(밀려난 형제·끝낸 세션·지난 시도): 기록만 하고 버린다. 시도로 세지 않고, 재무장하지 않고,
    ///     현재 참조를 지우지 않는다. 종전에는 이것이 '지금 시도'의 실패로 계산돼 살아 있는 새 세션을 끝냈다.
    fileprivate func handleWorkoutSessionFailure(_ error: Error, from session: HKWorkoutSession) {
        let message = error.localizedDescription
        let errorFields = workoutErrorFields(error)
        let failure = WorkoutFailureCode(error)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let sessionID = ObjectIdentifier(session)
            self.logWorkoutDiagnostic("sess_fail", [("from", workoutSessionTag(sessionID)),
                                                    ("isCur", self.workoutLedger.isCurrent(sessionID) ? "1" : "0")] + errorFields)
            diveError("⚠️ Workout session failed: \(message)")
            let decision = self.workoutLedger.decideFailure(ticket: nil, session: sessionID,
                                                            retryAllowed: WatchSettingsManager.shared.settings.enableHealthKit,
                                                            at: Date())
            self.logWorkoutDiagnostic("ledger", [("on", "sess_fail"), ("decision", decision.diagText)])
            switch decision {
            case .ignore(let reason):
                diveLog("ℹ️ Workout failure ignored (\(reason.rawValue)) — not the current attempt's session")
                return
            case .retry, .fail:
                self.noteCountedWorkoutFailure(decision, failure)
                self.applyStartupFailureDecision(decision, message: message)
                return
            case .activate:
                return
            case .reArm:
                break
            }
            // H10: didFailWithError = HK underwaterDepth(6m 초과)+심박+수온 전부 소실.
            //   정상 상태변화 경로(handleWorkoutSessionStateChange)와 동일하게, 다이빙 활성
            //   중(isWorkoutActive==true)이었다면 보수적으로 재무장한다. 재무장 실패가 다이빙
            //   자체를 끝내지는 않음 — CoreMotion 수심 코어(rawDepth→DepthFilter)는 워크아웃과
            //   독립이므로 건드리지 않는다(stopDiveWorkout의 수심 리셋 회피).
            //   v2.1.3: 원장이 .reArm을 내는 것은 활성인 현재 세션의 실패뿐이다(종전의 wasActive 가드와 같은 뜻).
            self.isWorkoutActive = false
            self.workoutSession = nil   // 죽은 세션 참조 정리 → startWorkoutSession이 깨끗이 새로 생성
            self.workoutBuilder = nil
            guard WatchSettingsManager.shared.settings.enableHealthKit else { return }
            guard self.workoutReArmCount < self.maxWorkoutReArm else {
                diveError("⚠️ Workout re-arm cap (\(self.maxWorkoutReArm)) reached after failure — HR/temp off for rest of dive (CoreMotion depth unaffected)")
                return
            }
            self.workoutReArmCount += 1
            self.beginWorkoutStartup()
            // 리더·워치독·펌프가 죽어 있으면 함께 살린다(살아 있으면 건드리지 않는다).
            self.ensureHealthKitReadersStarted()
        }
    }

    /// HKWorkoutSession/Builder delegate를 DiveSensorManager로 전달하는 경량 NSObject.
    /// (DiveSensorManager는 ObservableObject라 NSObject delegate를 직접 채택할 수 없음)
    /// v2.1.3: 모든 세션이 이 전달자 하나를 공유하므로 **보낸 세션을 반드시 함께 넘긴다** — 종전에는 버려서, 어느 세션의
    ///   실패·종료든 지금 시도의 것으로 계산됐다.
    final class WorkoutSessionForwarder: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
        weak var owner: DiveSensorManager?
        func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
            owner?.handleWorkoutSessionStateChange(to: toState, from: workoutSession)
        }
        func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
            owner?.handleWorkoutSessionFailure(error, from: workoutSession)
        }
        func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
            owner?.handleWorkoutBuilderCollected(collectedTypes, from: workoutBuilder)
        }
        func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    }

    // 워크아웃 빌더의 수심 통계를 수심원으로 쓸 것인가. false로 바꾸면 빌더 경로만 사라진다(앵커 쿼리·펌프는 그대로).
    nonisolated static let builderDepthSourceEnabled = true

    // 빌더가 모은 수심의 최신 값을 앵커 쿼리 샘플과 같은 수락 경로에 넣는다(HK 큐 → 메인).
    // 수락 규칙이 같으므로 빌더 값이 앵커 쿼리의 더 새로운 측정을 되돌리지 못한다.
    fileprivate func handleWorkoutBuilderCollected(_ collectedTypes: Set<HKSampleType>, from builder: HKLiveWorkoutBuilder) {
        let typeNames = Self.collectedTypeNames(collectedTypes)
        var reading: HKDepthReading.Reading? = nil
        if Self.builderDepthSourceEnabled,
           let depthType = HKObjectType.quantityType(forIdentifier: .underwaterDepth),
           collectedTypes.contains(depthType),
           let statistics = builder.statistics(for: depthType) {
            reading = HKDepthReading.builderReading(
                mostRecentMeters: statistics.mostRecentQuantity()?.doubleValue(for: HKUnit.meter()),
                intervalEnd: statistics.mostRecentQuantityDateInterval()?.end)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.builderCollectDiagCount < Self.builderCollectDiagLimit {
                self.builderCollectDiagCount += 1
                self.logWorkoutDiagnostic("builder_collect", [("types", typeNames), ("depth", reading == nil ? "0" : "1")])
            }
            guard let reading else { return }
            self.ingestHKDepth([reading], via: .builder)
        }
    }

    private static let builderCollectDiagLimit = 5

    nonisolated private static func collectedTypeNames<T: HKSampleType>(_ types: Set<T>) -> String {
        types.map { $0.identifier.replacingOccurrences(of: "HKQuantityTypeIdentifier", with: "") }
            .sorted().joined(separator: "|")
    }

    /// v2.1.3: Workout 진단 — 기본 상태(세대·원장 단계·시도·활성·현재 세션·세션 상태·대기 콜백·재무장 수·앱 상태)를 붙여
    ///   `workoutDiag`로 남기고, 개발자 모드 CSV가 켜져 있으면 같은 내용을 `wk_*` 이벤트 행으로 미러링한다.
    ///   DiveMainView의 토스트 관찰도 이 함수를 쓴다. 기록만 한다 — 어떤 상태도 바꾸지 않는다.
    func logWorkoutDiagnostic(_ event: String, _ fields: [(String, String)] = [], csvMinInterval: TimeInterval = 0) {
        let currentID = workoutSession.map { ObjectIdentifier($0) }
        var base: [(String, String)] = [
            ("gen", "\(workoutLedger.generation)"),
            ("ph", workoutLedger.phase.rawValue),
            ("att", "\(workoutLedger.attempt)"),
            ("act", isWorkoutActive ? "1" : "0"),
            ("cur", workoutSessionTag(currentID)),
            ("ss", workoutSession.map { "\($0.state.rawValue)" } ?? "-"),
            ("wait", "\(workoutStartCallbacks.count)"),
            ("rearm", "\(workoutReArmCount)"),
            ("ser", "\(workoutFailedSeriesThisDive)"),
            ("deg", workoutCollectionDegraded ? "1" : "0")
        ]
        #if os(watchOS)
        base.append(("app", "\(WKApplication.shared().applicationState.rawValue)"))
        #endif
        let all = fields + base
        workoutDiag(event, all)
        #if os(watchOS)
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.event("wk_\(event)", minInterval: csvMinInterval, all)
        }
        #endif
        // 원장이 판정한 실패는 진단 스냅샷의 '마지막 워크아웃 실패'가 된다 — 곧바로 저장하고 잠시 뒤 아이폰에 보낸다.
        if depthDiag.noteWorkoutDiagnostic(event: event, fields: all, at: Date(),
                                           shareAuthorization: { self.workoutShareAuthorizationRaw }) {
            persistDepthDiagnosticsAndSchedulePublish()
        }
    }

    // MARK: - 수심 경로 진단 스냅샷

    private var workoutShareAuthorizationRaw: Int {
        healthStore.authorizationStatus(for: HKObjectType.workoutType()).rawValue
    }

    private var workoutStartupStateText: String {
        switch workoutStartupState {
        case .idle: return "idle"
        case .starting(let attempt): return "starting\(attempt)"
        case .active: return "active"
        case .failed: return "failed"
        }
    }

    // 지금의 진단 스냅샷. 심박·위치·계정 식별자는 싣지 않는다(WatchDepthDiagnostics).
    func depthDiagnosticsSnapshot(reason: String, now: Date = Date()) -> WatchDepthDiagnostics {
        #if DEBUG
        let hooks: WatchDepthDiagnostics.DebugHooks? = WatchDepthDiagnostics.DebugHooks(
            cmLimit2m: DepthTestHooks.shared.cmLimit2m, skipWorkout: DepthTestHooks.shared.skipWorkout,
            forcePump: DepthTestHooks.shared.forcePump)
        #else
        let hooks: WatchDepthDiagnostics.DebugHooks? = nil
        #endif
        let motionStatus = WatchDepthDiagnostics.Motion(
            authorization: WatchDepthDiagnostics.motionAuthorizationRaw,
            submersionAvailable: WatchDepthCapability.submersionAvailable,
            maximumDepth: cmAuthorizedMaximumDepth ?? WatchDepthCapability.observedCMMaximumDepthMeters)
        let workout = WatchDepthDiagnostics.Workout(
            healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit,
            healthDataAvailable: HKHealthStore.isHealthDataAvailable(),
            shareAuthorization: workoutShareAuthorizationRaw,
            active: isWorkoutActive,
            startupState: workoutStartupStateText,
            degraded: workoutCollectionDegraded,
            failedSeries: workoutFailedSeriesThisDive,
            reArms: workoutReArmCount,
            deepSourceWarning: deepSourceWarningFiredThisDive)
        return depthDiag.snapshot(capturedAt: now, reason: reason, device: WatchDepthDiagnostics.currentDevice(),
                                  motionStatus: motionStatus, workout: workout,
                                  depthSource: currentDepthSource.rawValue, debugHooks: hooks)
    }

    // 스냅샷을 저장하고 applicationContext로 아이폰에 보낸다 — 세션 끝(DiveMainView.finishDiagnosticCapture)과 워크아웃 실패 뒤.
    func publishDepthDiagnostics(reason: String) {
        depthDiagPublishWork?.cancel()
        depthDiagPublishWork = nil
        guard let data = WatchDepthDiagnostics.encoded(depthDiagnosticsSnapshot(reason: reason)) else { return }
        WatchDepthDiagnostics.store(data, depthDiagnosticsDefaults)
        WatchConnectivityManager.shared.publishDepthDiagnosticsContext(data)
    }

    // 실패는 곧바로 저장한다(앱이 죽어도 다음 연결에서 보낸다). 송신은 한 시도의 보고들을 묶어 잠시 뒤 한 번.
    private func persistDepthDiagnosticsAndSchedulePublish() {
        if let data = WatchDepthDiagnostics.encoded(depthDiagnosticsSnapshot(reason: "workout_failure")) {
            WatchDepthDiagnostics.store(data, depthDiagnosticsDefaults)
        }
        depthDiagPublishWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.publishDepthDiagnostics(reason: "workout_failure") }
        }
        depthDiagPublishWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + WatchDepthDiagnostics.failurePublishDelay, execute: work)
    }

    /// v2.1.3: 워크아웃 시작이 진행 중이면 마지막 진전 뒤 흐른 시간(워치독의 '시작 중 재무장 금지'와 '멈춘 시작' 판정 입력).
    private var workoutStartupInFlightSeconds: TimeInterval? {
        guard case .starting = workoutStartupState else { return nil }
        return workoutLedger.inFlightAge(now: Date()) ?? 0
    }

    /// 다이빙 시작 시 워크아웃 활성화 (.underwaterDiving — 수심/수온 HealthKit 데이터 수신)
    /// v3.0: 대기 상태에서는 워크아웃 없음 → 여기서 새로 생성
    func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {
        if let completion {
            workoutStartCallbacks.append(completion)
        }
        // HealthKit을 끄면 워크아웃도 HK 리더도 시작하지 않는다(사용자의 선택).
        // CoreMotion은 권한 한계(약 6 m)까지만 수심을 주므로 그 아래의 수심은 없다 —
        // 아이폰 설정의 토글 설명(general.healthkit_desc)이 이것을 알린다.
        guard WatchSettingsManager.shared.settings.enableHealthKit else {
            diveLog("⚠️ HealthKit 비활성(사용자 설정) — HK 워크아웃/HR 미시작. CM 수심은 ~6m 한정 → 6m 초과 측정 불가")
            logWorkoutDiagnostic("start_request", [("branch", "hk_off")])
            workoutStartupState = .failed(message: "HealthKit disabled")
            finishWorkoutStartCallbacks(success: false, source: "hk_off")
            return
        }


        // writer가 샘플을 생성해도 reader가 정지돼 있으면 >CM 한계 수심을 받지 못한다.
        // 다이브 시작은 depth/HR/temp reader + watchdog을 멱등적으로 보장한다.
        ensureHealthKitReadersStarted()

        if isWorkoutActive {
            logWorkoutDiagnostic("start_request", [("branch", "join_active")])
            workoutStartupState = .active
            finishWorkoutStartCallbacks(success: true, source: "join_active")
            return
        }
        if case .starting = workoutStartupState {
            logWorkoutDiagnostic("start_request", [("branch", "join_starting")])
            return  // 이미 진행 중 — 추가 completion은 최종 결과에서 함께 호출
        }
        #if DEBUG
        // 시험 훅(워크아웃 생략): 세션을 만들지 않는다 — 위에서 보장한 리더와 펌프만으로 HealthKit 수심이 오는지 본다.
        if DepthTestHooks.shared.skipWorkout {
            logWorkoutDiagnostic("start_request", [("branch", "test_skip")])
            workoutStartupState = .failed(message: "test hook: workout skipped")
            finishWorkoutStartCallbacks(success: false, source: "test_skip")
            return
        }
        #endif

        workoutReArmCount = 0   // 새 다이브 — OS 회수 재무장 카운터 리셋(H10)
        workoutFailedSeriesThisDive = 0   // 새 다이브 — 시작 재시도 상한(WorkoutRetrySchedule)도 새로 센다
        lastWorkoutSeriesFailedAt = .distantPast
        workoutEntryReserve = WorkoutEntryReserve()   // 입수·잠수 시작 몫도 다이브(프리다이브는 세션)마다
        workoutDipReserve = WorkoutEntryReserve()
        workoutDryReArmCount = 0   // v2.1.3 (델타 리뷰): 갑판 재무장 예산도 새 다이브마다 리셋
        lastWriterReArmAt = .distantPast
        builderCollectDiagCount = 0
        // 잔여 워크아웃이 있으면 수심 필터를 리셋하는 stopDiveWorkout 대신,
        // 세션 참조만 종료한 뒤 OS 정리 유예를 두고 재시작한다.
        if workoutSession != nil {
            diveLog("🔄 Stale workout found — stopping before dive start")
            logWorkoutDiagnostic("start_request", [("branch", "stale")])
            let generation = workoutLedger.beginSeries(at: Date())
            let staleSession = workoutSession
            workoutSession = nil
            workoutBuilder = nil
            staleSession?.end()
            workoutStartupState = .starting(attempt: 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, generation == self.workoutLedger.generation else { return }
                    self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)
                }
            }
        } else {
            // 회수를 먼저 할지는 WorkoutRecoveryGate가 정한다. 회수하지 않으면 이 호출 안에서 세션이 만들어진다 —
            // 호출부(DiveSessionController.enableWaterLock)의 워터락 요청보다 앞이다.
            logWorkoutDiagnostic("start_request", [("branch", "new")])
            openWorkoutSeries(reason: "start")
        }
    }

    // 시스템에 남은 .underwaterDiving 워크아웃을 회수해 최근 것은 이어 쓰고(같은 다이브의 복구), 오래된 것은 저장하고 끝낸 뒤
    // 새로 시작한다. 회수 결과가 한도(WorkoutRecoveryGate.timeout — 영속 상태에서 다이브를 이어받는 중이면 조금 길고, 시스템이
    // 남은 워크아웃을 알려 왔으면 더 길다) 안에 안 오면 기다리지 않고 시도 1을 연다 — 결과와 타임아웃 가운데 먼저 온 쪽만
    // 연다(workoutRecoveryPendingGeneration).
    private func recoverLingeringWorkoutThenStart() {
        let generation = workoutLedger.beginSeries(at: Date())
        workoutStartupState = .starting(attempt: 1)
        workoutRecoveryPendingGeneration = generation
        let requestedAt = Date()
        let restoring = workoutStartRestoresPersistedSession
        let timeout = WorkoutRecoveryGate.timeout(restoringPersistedSession: restoring,
                                                  systemReportedLingeringWorkout: Self.systemReportedLingeringWorkout)
        logWorkoutDiagnostic("recover_request", [("timeout", String(format: "%.0f", timeout)),
                                                 ("restore", restoring ? "1" : "0"),
                                                 ("lingering", Self.systemReportedLingeringWorkout ? "1" : "0")])
        healthStore.recoverActiveWorkoutSession { [weak self] session, error in
            let errorFields = workoutErrorFields(error)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let late = self.workoutRecoveryPendingGeneration != generation
                self.workoutRecoveryCheckedThisProcess = true
                let age = session?.startDate.map { String(format: "%.0f", Date().timeIntervalSince($0)) } ?? "-"
                self.logWorkoutDiagnostic("recover_done", [
                    ("found", session == nil ? "0" : "1"),
                    ("rState", session.map { "\($0.state.rawValue)" } ?? "-"),
                    ("ageSec", age),
                    ("stale", generation == self.workoutLedger.generation ? "0" : "1"),
                    ("late", late ? "1" : "0"),
                    ("ms", String(format: "%.0f", Date().timeIntervalSince(requestedAt) * 1000))
                ] + errorFields)
                if late {
                    // 타임아웃이 이미 이 시리즈의 시도 1을 열었다. 요청 전부터 있던 세션만 끝낸다 — 시작 시각을 모르거나
                    // 요청 뒤에 시작된 세션은 지금 시도의 세션일 수 있으므로 건드리지 않는다.
                    if generation == self.workoutLedger.generation, let session, session !== self.workoutSession,
                       let started = session.startDate, started < requestedAt {
                        self.endRecoveredWorkout(session)
                    }
                    return
                }
                self.workoutRecoveryPendingGeneration = nil
                guard generation == self.workoutLedger.generation else { return }
                guard let session else {
                    if let error { diveLog("ℹ️ No lingering workout to recover (\(error.localizedDescription))") }
                    self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)
                    return
                }
                switch LingeringWorkoutPolicy.decide(startDate: session.startDate, now: Date()) {
                case .adopt:
                    self.adoptRecoveredWorkout(session, generation: generation)
                case .endThenStart:
                    diveLog("🧹 Ending a stale lingering workout (started \(session.startDate.map { "\($0)" } ?? "unknown")) before starting a new one")
                    self.endRecoveredWorkoutThenStart(session, generation: generation)
                }
            }
        }
        scheduleWorkoutRecoveryTimeout(generation: generation, after: timeout, waited: timeout, restoring: restoring)
    }

    // 회수 한도가 찼다 — 결과가 아직 없으면 시도 1을 연다. 그 사이 시스템이 남은 워크아웃을 알려 왔으면 그 한도까지 마저 기다린다.
    private func scheduleWorkoutRecoveryTimeout(generation: Int, after delay: TimeInterval, waited: TimeInterval, restoring: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.workoutRecoveryPendingGeneration == generation else { return }
                if let extra = WorkoutRecoveryGate.extraWait(afterWaiting: waited, restoringPersistedSession: restoring,
                                                             systemReportedLingeringWorkout: Self.systemReportedLingeringWorkout) {
                    self.logWorkoutDiagnostic("recover_extend", [("reqGen", "\(generation)"),
                                                                 ("waited", String(format: "%.0f", waited)),
                                                                 ("extra", String(format: "%.0f", extra))])
                    self.scheduleWorkoutRecoveryTimeout(generation: generation, after: extra, waited: waited + extra,
                                                        restoring: restoring)
                    return
                }
                self.workoutRecoveryPendingGeneration = nil
                self.workoutRecoveryCheckedThisProcess = true
                self.logWorkoutDiagnostic("recover_timeout", [("reqGen", "\(generation)"),
                                                              ("waited", String(format: "%.0f", waited))])
                guard generation == self.workoutLedger.generation else { return }
                self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)
            }
        }
    }

    // 영속 상태에서 살아 있는 다이브를 이어받는 호출(스쿠버 수중 재부팅 복구·프리다이브 세션 재개)을 감싼다. 그 안에서 연 워크아웃
    // 시리즈는 남은 워크아웃의 회수를 더 기다린다(WorkoutRecoveryGate.timeout). 감싼 호출이 끝나면 되돌린다 — 그 뒤 시리즈는 종전 한도다.
    func restoringPersistedSession(_ restoring: Bool, _ body: () -> Void) {
        let previous = workoutStartRestoresPersistedSession
        workoutStartRestoresPersistedSession = restoring
        defer { workoutStartRestoresPersistedSession = previous }
        body()
    }

    // 회수한 워크아웃을 저장하고 끝낸 뒤, OS 정리 유예(1 s)를 두고 새로 시작한다.
    // 회수한 세션에는 우리 델리게이트가 없으므로 그 종료 이벤트는 이쪽으로 오지 않는다.
    private func endRecoveredWorkoutThenStart(_ session: HKWorkoutSession, generation: Int) {
        endRecoveredWorkout(session)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, generation == self.workoutLedger.generation else { return }
                self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)
            }
        }
    }

    private func endRecoveredWorkout(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        session.end()
        builder.endCollection(withEnd: Date()) { _, _ in
            builder.finishWorkout { _, _ in }
        }
    }

    /// v2.1.2: 회수한 워크아웃을 이 다이브의 세션으로 쓴다 — 델리게이트·라이브 데이터 소스를 다시 연결한다.
    /// v2.1.3: **.running/.paused만** 이어 쓴다. 종전에는 상태를 보지 않아 이미 끝난(.ended)·멈춘(.stopped)·시작되지 않은
    ///   세션도 '성공'으로 콜백해, 토스트는 없지만 워크아웃도 없는(6 m 아래 수심 없음) 다이브가 조용히 가능했다.
    ///   그 밖의 상태는 끝내고 새로 시작한다(.endThenStart와 같은 처리 — LingeringWorkoutPolicy는 그대로).
    private func adoptRecoveredWorkout(_ session: HKWorkoutSession, generation: Int) {
        guard session.state == .running || session.state == .paused else {
            logWorkoutDiagnostic("adopt_refused", [("rState", "\(session.state.rawValue)"), ("reason", "state")])
            endRecoveredWorkoutThenStart(session, generation: generation)
            return
        }
        guard workoutLedger.adopt(ObjectIdentifier(session), generation: generation) else {
            logWorkoutDiagnostic("adopt_refused", [("rState", "\(session.state.rawValue)"), ("reason", "ledger")])
            endRecoveredWorkoutThenStart(session, generation: generation)
            return
        }
        let builder = session.associatedWorkoutBuilder()
        workoutSession = session
        workoutBuilder = builder
        workoutForwarder.owner = self
        session.delegate = workoutForwarder
        builder.delegate = workoutForwarder
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore,
                                                     workoutConfiguration: session.workoutConfiguration)
        if session.state == .paused { session.resume() }
        workoutCollectionDegraded = false
        isWorkoutActive = true
        workoutActivatedAt = Date()
        workoutStartupState = .active
        lastHKDepthQueryErrorMessage = nil
        logWorkoutDiagnostic("adopted", [("rState", "\(session.state.rawValue)"), ("new", workoutSessionTag(ObjectIdentifier(session)))])
        finishWorkoutStartCallbacks(success: true, source: "adopt")
        diveLog("♻️ Adopted a recovered workout session (started \(session.startDate.map { "\($0)" } ?? "unknown"))")
    }

    // MARK: - Removed: startMonitoringWorkout / startMonitoringOnlySession
    // v3.0: 대기 상태에서는 .underwaterDiving 워크아웃을 생성하지 않음
    // 이유: HealthKit 기록 오염, 배터리 소모, App Review 리스크
    // 대기 수심 감지: CMWaterSubmersionManager가 워크아웃 없이 제공
    // 심박수 모니터링: startHeartRateSensor()를 onAppear에서 직접 호출
    // HK 수심/수온 쿼리: startDiveWorkout() 시에만 활성화 (실제 다이빙)

    /// 다이빙 종료 시 워크아웃 세션 종료 + HealthKit 저장 + 수심/수온 리셋
    /// .underwaterDiving 워크아웃 — session.end() 호출로 깔끔하게 종료됨
    /// completion은 finishWorkout 완료 후 호출 — 모니터링 재시작에 사용
    /// v2.1.3: file/line은 진단 전용(대기 중 시작 콜백을 false로 비운 호출부를 Workout 로그에 남긴다). 호출부는 바뀌지 않는다.
    func stopDiveWorkout(file: String = #fileID, line: Int = #line, completion: (() -> Void)? = nil) {
        workoutLedger.invalidate()  // 대기 중 startup retry 무효화 (v2.1.3: 원장이 세대를 소유)
        workoutRestoredNotice.reset()   // 이 다이브의 실패 기억은 다음 다이브의 수심을 '복구'로 부르지 않는다
        // 아래에서 지우기 전에 멈추기 직전의 상태를 진단에 남긴다 — 다이브 끝 스냅샷이 늘 'idle'로 읽히지 않게.
        depthDiag.noteWorkoutStop(active: isWorkoutActive, startupState: workoutStartupStateText,
                                  degraded: workoutCollectionDegraded)
        workoutStartupState = .idle
        finishWorkoutStartCallbacks(success: false, source: "stop@\(file):\(line)")
        // 1. 워크아웃 세션 종료
        if let session = workoutSession {
            session.end()
            diveLog("🛑 Workout session ended")
        }

        // 2. 빌더 수집 종료 + HealthKit 저장 → completion. 수집이 열리지 않은 세션은 저장하지 않고 버린다(빈 워크아웃 방지).
        if let builder = workoutBuilder, workoutCollectionDegraded {
            builder.discardWorkout()
            diveLog("🗑️ Workout without collection discarded")
            DispatchQueue.main.async { completion?() }
        } else if let builder = workoutBuilder {
            builder.endCollection(withEnd: Date()) { success, error in
                if let error = error {
                    diveError("Error ending workout builder: \(error.localizedDescription)")
                    DispatchQueue.main.async { completion?() }
                    return
                }
                guard success else {
                    diveLog("⚠️ endCollection returned success=false — skipping finishWorkout")
                    DispatchQueue.main.async { completion?() }
                    return
                }
                builder.finishWorkout { workout, error in
                    if let error = error {
                        diveError("Error finishing workout: \(error.localizedDescription)")
                    } else {
                        diveLog("✅ Workout saved to HealthKit")
                    }
                    DispatchQueue.main.async { completion?() }
                }
            }
        } else {
            completion?()
        }

        // 3. 참조 정리
        workoutSession = nil
        workoutBuilder = nil
        workoutCollectionDegraded = false
        isWorkoutActive = false
        #if DEBUG
        DepthTestHooks.shared.diveEnded()   // 시험 훅(CM 한계 2 m)은 다이브 하나에만 — 다음 다이브는 실측 수심으로 시작한다
        #endif

        // 4. 수심/수온 데이터 리셋 (stale 수심 방지)
        //    디버그 모드에서는 수심 리셋 금지 — debugDepth가 유일한 소스
        if !debugModeActive {
            rawDepth = 0.0
            depth = 0.0
            internalDepth = 0.0
            bypassSnapDepth = 0.0
            depthFilter.reset()
            resetSensorState()  // 통합 리셋: freshness, depth flags, update time
            sensorWaterTemperature = nil  // 수온 리셋 (새 세션에서 다시 수신 대기)
        }

        diveLog("🔓 Dive workout ended")
    }
    
    // HealthKit 수심 앵커 쿼리를 (다시) 실행한다. 실행 중인 쿼리는 멈추고, 저장한 앵커에서 이어받는다.
    // 워치독·펌프 타이머는 여기서 만들지 않는다 — 재실행마다 타이머가 새로 서면 판정 주기가 그만큼 밀린다.
    private func startDepthSensor() {
        // HealthKit 토글이 꺼져 있으면 읽지 않는다. 펌프와 H10 재무장에서도 들어오므로 읽는 자리에서 직접 막는다.
        guard WatchSettingsManager.shared.settings.enableHealthKit else {
            diveLog("ℹ️ HealthKit 비활성 — HK 수심 센서 미시작 (CM 수심 ~6m만 사용)")
            return
        }
        // 실행하지 못하고 돌아가도 시도 시각은 남긴다 — 남기지 않으면 펌프가 매 틱 다시 부른다.
        depthQueryAttemptedAt = Date()
        guard #available(watchOS 9.0, *) else { return }
        guard HKHealthStore.isHealthDataAvailable() else { return }
        guard let depthType = HKObjectType.quantityType(forIdentifier: .underwaterDepth) else { return }

        // 앵커는 지우지 않는다 — 다음 쿼리가 마지막으로 받은 샘플 뒤부터 이어받는다.
        if let existingQuery = depthQuery {
            healthStore.stop(existingQuery)
            depthQuery = nil
        }

        // 최근 5분의 샘플만 본다(끝은 열려 있어 진행 중인 다이브의 샘플은 항상 들어온다).
        // 지난 다이브의 값은 수락 경로의 측정 나이 가드가 따로 막는다.
        let depthLookback: TimeInterval = 300
        let depthPredicate = HKQuery.predicateForSamples(
            withStart: Date().addingTimeInterval(-depthLookback),
            end: nil,
            options: []
        )

        let query = HKAnchoredObjectQuery(
            type: depthType,
            predicate: depthPredicate,
            anchor: depthQueryAnchor,
            limit: HKObjectQueryNoLimit
        ) { [weak self] query, samples, deletedObjects, newAnchor, error in
            let errorMessage = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // 멈춘 쿼리의 늦은 콜백은 버린다 — 받으면 앵커가 뒤로 돌아가 같은 샘플이 다시 배달된다.
                // 그래서 첫 결과가 늦게 오는 동안 쿼리를 끊지 않게, 펌프가 이 응답 시간으로 기다림을 정한다.
                guard query === self.depthQuery else { return }
                self.depthQueryInitialResultsPending = false
                self.hkPump.noteInitialResults(latency: Date().timeIntervalSince(self.depthQueryAttemptedAt))
                if let errorMessage {
                    self.handleDepthQueryError(errorMessage, phase: "initial")
                    return
                }
                if let newAnchor = newAnchor { self.depthQueryAnchor = newAnchor }
                self.processDepthSamples(samples, via: .initial)
            }
        }

        query.updateHandler = { [weak self] query, samples, deletedObjects, newAnchor, error in
            let errorMessage = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard query === self.depthQuery else { return }
                if let errorMessage {
                    self.handleDepthQueryError(errorMessage, phase: "update")
                    return
                }
                if let newAnchor = newAnchor { self.depthQueryAnchor = newAnchor }
                self.processDepthSamples(samples, via: .update)
            }
        }

        healthStore.execute(query)
        depthQuery = query
        depthQueryInitialResultsPending = true
    }

    // 쿼리 오류는 기록만 한다. 수심을 가릴지는 마지막 수락 측정의 나이가 정한다.
    private func handleDepthQueryError(_ message: String, phase: String) {
        lastHKDepthQueryErrorMessage = message
        diveError("HK underwaterDepth query \(phase) error: \(message)")
    }

    // HK 워치독 — 수심 writer(워크아웃)가 조용히 죽었는지를 hkWatchdogInterval마다 본다.
    // 리더 쿼리는 건드리지 않는다(펌프의 일). 판정은 WorkoutWriterWatchdog.decide다.
    private func startHKWatchdog() {
        guard WatchSettingsManager.shared.settings.enableHealthKit else { return }
        hkWatchdogTimer?.invalidate()
        hkWatchdogTimer = Timer.scheduledTimer(withTimeInterval: hkWatchdogInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard !self.debugModeActive else { return }
                guard self.isDiveActive else { return }
                // CoreMotion이 권한 한계 안에서 수심을 주고 있으면 HealthKit이 조용해도 writer의 문제가 아니다.
                let now = Date()
                let cmAge = now.timeIntervalSince(self.lastCMDepthTime)
                guard cmAge > 3.0 || self.cmSourceRequiresFallback else { return }
                // 물 밖이면 HealthKit 수심이 없는 것이 정상이다 — 재무장하면 입수 전에 예산을 쓴다.
                guard !self.cmReportsOutOfWater else { return }

                // 침묵은 HealthKit이 수심의 주 소스가 된 뒤, 워크아웃이 살아난 뒤부터 잰다.
                // 마지막 배달만 보면 한계 대역에 처음 들어선 순간 멀쩡한 세션을 끊는다.
                self.refreshHKNeededSince(now: now)
                let silenceFrom = WorkoutWriterWatchdog.silenceReference(
                    lastHKDepthTime: self.lastHKDepthTime,
                    lastSampleDeliveredAt: self.lastHKSampleDeliveredAt,
                    hkNeededSince: self.hkNeededSince ?? now,
                    workoutActivatedAt: self.workoutActivatedAt,
                    lastReArmAt: self.lastWriterReArmAt)
                let hkAge = now.timeIntervalSince(silenceFrom)
                let pumpRequeries = self.hkPump.requeries(since: silenceFrom)
                // 물 접촉 증거 전(갑판)의 재무장은 갑판 예산에서 센다 — 수중 예산을 입수 전에 쓰지 않게.
                let wetThisDive = self.waterContactObservedThisDive
                let reArmBudgetUsed = WorkoutWriterWatchdog.budgetCount(waterContactThisDive: wetThisDive,
                                                                        wetReArmCount: self.workoutReArmCount,
                                                                        dryReArmCount: self.workoutDryReArmCount)
                let writerDecision = WorkoutWriterWatchdog.decide(.init(
                    hkSilentSeconds: hkAge,
                    pumpRequeriesWhileSilent: pumpRequeries,
                    healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit,
                    reArmCount: reArmBudgetUsed,
                    maxReArm: self.maxWorkoutReArm,
                    startupInFlightSeconds: self.workoutStartupInFlightSeconds,
                    workoutActive: self.isWorkoutActive,
                    waterContactThisDive: self.waterContactObservedThisDive,
                    cmRecentlyReportedDry: self.cmRecentlyReportedDry))
                if writerDecision != .skip(.hkAlive) {
                    self.logWorkoutDiagnostic("watchdog", [
                        ("decision", writerDecision.diagText),
                        ("hkAge", String(format: "%.0f", min(hkAge, 99_999))),
                        ("cmAge", String(format: "%.0f", min(cmAge, 99_999))),
                        ("pump", "\(pumpRequeries)"),
                        ("wet", wetThisDive ? "1" : "0"),
                        ("cmDry", self.cmRecentlyReportedDry ? "1" : "0"),
                        ("dryRearm", "\(self.workoutDryReArmCount)")
                    ], csvMinInterval: writerDecision == .reArm ? 0 : 30)
                }
                if writerDecision == .reArm {
                    diveError("⚠️ [HK Watchdog] HK depth dead \(String(format: "%.0f", hkAge))s — re-arming workout writer (\(wetThisDive ? "wet" : "dry") \(reArmBudgetUsed + 1)/\(self.maxWorkoutReArm))")
                    self.isWorkoutActive = false
                    self.lastWriterReArmAt = now
                    if wetThisDive { self.workoutReArmCount += 1 } else { self.workoutDryReArmCount += 1 }
                    // 앞 세션의 종료를 기다린 뒤 새 세션을 연다 — 같은 턴에 열면 OS가 앞 세션을 진행 중으로 보고 거부한다.
                    // 죽은 세션은 endCollection 콜백이 오지 않을 수 있어 '콜백 또는 1.5 s' 중 먼저 오는 쪽에서 한 번만 연다.
                    // 수심은 리셋하지 않는다(다이브 중 수심 0 방지).
                    let oldSession = self.workoutSession
                    let oldBuilder = self.workoutBuilder
                    self.workoutSession = nil
                    self.workoutBuilder = nil
                    // 해체 순간 원장을 닫는다 — 옛 세션의 늦은 실패·종료가 새 시리즈에 계산되지 않고,
                    // 지연 재시작은 세대가 그대로이고 다이브가 살아 있을 때만 돈다.
                    let rearmGeneration = self.workoutLedger.invalidate()
                    var didRestart = false
                    let restart: () -> Void = { [weak self] in
                        guard let self = self, !didRestart else { return }
                        didRestart = true
                        guard self.workoutLedger.generation == rearmGeneration, self.isDiveActive else {
                            self.logWorkoutDiagnostic("watchdog_restart_skip", [("rearmGen", "\(rearmGeneration)"),
                                                                                ("diveActive", self.isDiveActive ? "1" : "0")])
                            return
                        }
                        diveLog("🔧 [HK Watchdog] old session torn down — starting new workout writer")
                        self.beginWorkoutStartup()
                        if self.temperatureQuery == nil { self.startWaterTemperatureSensor() }
                    }
                    oldSession?.end()
                    if let oldBuilder = oldBuilder {
                        Task { @MainActor in
                            try? await oldBuilder.endCollection(at: Date())
                            restart()
                        }
                    } else {
                        restart()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { restart() }
                }
            }
        }
    }

    private func stopHKWatchdog() {
        hkWatchdogTimer?.invalidate()
        hkWatchdogTimer = nil
    }

    // HealthKit이 수심의 주 소스가 된 시각을 붙잡아 둔다(아니면 nil). 워치독이 writer의 침묵을 여기서부터 잰다.
    private func refreshHKNeededSince(now: Date) {
        if isDiveActive, hkIsPrimaryDepthSource {
            if hkNeededSince == nil { hkNeededSince = now }
        } else {
            hkNeededSince = nil
        }
    }

    // HK 수심 펌프 — HKDepthPump.tickInterval마다 판정하고, 재실행이면 앵커 쿼리를 다시 실행한다.
    private func startHKDepthPump() {
        guard WatchSettingsManager.shared.settings.enableHealthKit else { return }
        hkDepthPumpTimer?.invalidate()
        hkDepthPumpTimer = Timer.scheduledTimer(withTimeInterval: HKDepthPump.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hkDepthPumpTick()
                self?.checkDeepSourceWarning()
            }
        }
    }

    private func stopHKDepthPump() {
        hkDepthPumpTimer?.invalidate()
        hkDepthPumpTimer = nil
    }

    // 권한 한계 아래에서 새 수심이 한참 오지 않는다는 증거가 모였는지 펌프와 같은 주기로 본다(DeepSourceWarning). 다이브마다 한 번 신호만 올리고,
    // 토스트·햅틱은 다이브 화면이 낸다. 주 소스 시각(hkNeededSince)은 바로 앞의 펌프 틱이 갱신했다.
    // 침묵의 시작은 CoreMotion이 마지막으로 수심을 준 시각(cmLiveDepthEndedAt — CM 오류가 지우지 않는다)과 주 소스 시각 중 늦은 쪽이다 — 두 나이를 넘기고 순수 판정이 고른다.
    private func checkDeepSourceWarning() {
        let now = Date()
        let input = deepSourceWarningInput(at: now)
        guard DeepSourceWarning.shouldFire(input) else { return }
        deepSourceWarningFiredThisDive = true
        deepSourceWarningCount &+= 1
        logWorkoutDiagnostic("deep_source_warning", [
            ("primarySec", String(format: "%.0f", input.hkPrimarySeconds ?? -1)),
            ("cmSilentSec", String(format: "%.0f", min(input.secondsSinceCMLiveDepth, 99_999))),
            ("pump", "\(input.pumpRequeriesSincePrimary)"),
            ("scuba", input.context.scubaDiving ? "1" : "0"),
            ("fdDip", input.context.freediveDepthDip ? "1" : "0")
        ] + lastWorkoutFailureFields)
    }

    // 판정의 입력 — 지금 시각만 매개변수다(시험이 가짜 시각으로 읽는다). 배선의 유일한 자리다.
    func deepSourceWarningInput(at now: Date) -> DeepSourceWarning.Input {
        DeepSourceWarning.Input(
            context: deepSourceWarningContext(),
            hkPrimarySeconds: hkNeededSince.map { now.timeIntervalSince($0) },
            secondsSinceCMLiveDepth: now.timeIntervalSince(cmLiveDepthEndedAt),
            secondsSinceHKSample: now.timeIntervalSince(lastHKDepthDeliveryWhileCMSilentAt),
            workoutActive: isWorkoutActive && !workoutCollectionDegraded,
            pumpRequeriesSincePrimary: hkNeededSince.map { hkPump.requeries(since: $0) } ?? 0,
            alreadyFired: deepSourceWarningFiredThisDive,
            cmSupplyingDepth: cmSuppliesLiveDepth(at: now))
    }

    // SENSOR LOST(isUnavailable)가 서기까지 남은 시간(s) — 이미 섰으면 0 이하. 깊은 수심원 경고의 햅틱이 곧 울릴 SENSOR LOST를 비껴 가려고 읽는다
    // (DeepSourceWarningHaptic). 판정과 같은 입력(통합 신선도 시계의 나이·HK 주 구간·이번 다이브에 받은 적)과 같은 한계(DepthAvailabilityPolicy)다.
    var secondsUntilSensorLost: TimeInterval {
        DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: timeSinceLastSensorUpdate,
                                                        hkIsPrimary: hkIsPrimaryDepthSource,
                                                        receivedThisDive: depthSampleReceivedThisDive)
    }

    // CoreMotion이 지금 수심을 주고 있는가 — 마지막으로 '지금 수심'의 증거였던 CM 측정이 cmSilenceSeconds 안이다.
    // 한계 초과·센서 오류 보고의 값과 한계에 고정된 값은 증거가 아니다(DeepSourceWarning.cmMeasurementSuppliesDepth).
    func cmSuppliesLiveDepth(at now: Date) -> Bool {
        now.timeIntervalSince(lastLiveCMDepthAt) <= HKDepthPump.cmSilenceSeconds
    }

    // 펌프의 한 틱. 입력에 워크아웃 상태가 없다 — 워크아웃이 시작에 실패해도 수심 읽기는 계속 시도한다.
    // 물 밖(cmReportsOutOfWater)과 CoreMotion이 수심을 주는 얕은 물에서는 쉰다.
    private func hkDepthPumpTick() {
        let now = Date()
        refreshHKNeededSince(now: now)
        let cmAge = now.timeIntervalSince(lastCMDepthTime)
        #if DEBUG
        // 시험 훅(펌프 강제): CoreMotion이 수심을 주는 얕은 물에서도 HealthKit이 필요하다고 본다. 펌프 판정에만 넣는다 —
        // 수심 선택(한계 대역)은 실제 CoreMotion 상태를 그대로 쓴다.
        let pumpForcedByTestHook = DepthTestHooks.shared.forcePump
        #else
        let pumpForcedByTestHook = false
        #endif
        let input = HKDepthPump.Input(
            diveActive: isDiveActive,
            healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit,
            debugMode: debugModeActive,
            cmReportsOutOfWater: cmReportsOutOfWater,
            cmRequiresFallback: cmSourceRequiresFallback || pumpForcedByTestHook,
            secondsSinceCMDepth: cmAge,
            latestCMDepth: latestCMDepth,
            secondsSinceLastDelivery: now.timeIntervalSince(lastNewHKMeasurementAt),
            secondsSinceLastRequery: now.timeIntervalSince(depthQueryAttemptedAt),
            consecutiveEmptyRequeries: hkPump.consecutiveEmpty,
            initialResultsPending: depthQueryInitialResultsPending,
            initialResultsWait: hkPump.resultsWait,
            depthCaptureWanted: isUsingRealSensors && hkDepthCaptureWanted(),
            readyArmedInWater: !isDiveActive && hkPumpReadyInWater())
        guard HKDepthPump.shouldRequery(input) else { return }
        hkPump.noteRequery(at: now, replacingPendingQuery: depthQueryInitialResultsPending)
        depthDiag.notePumpRequery()
        #if os(watchOS)
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.event("hk_pump", [
                ("n", "\(hkPump.totalRequeries)"),
                ("got", "\(hkPump.totalDeliveries)"),
                ("empty", "\(hkPump.consecutiveEmpty)"),
                ("sinceNew", String(format: "%.1f", min(input.secondsSinceLastDelivery, 99_999))),
                ("cmAge", String(format: "%.1f", min(cmAge, 99_999))),
                ("fallback", input.cmRequiresFallback ? "1" : "0"),
                ("forced", pumpForcedByTestHook ? "1" : "0"),
                ("ready", input.readyArmedInWater ? "1" : "0"),
                ("wait", String(format: "%.0f", input.initialResultsWait)),
                ("cut", input.initialResultsPending ? "1" : "0"),
                ("cmDepth", latestCMDepth.map { String(format: "%.2f", $0) } ?? "nil"),
                ("anchor", depthQueryAnchor == nil ? "0" : "1")
            ])
        }
        #endif
        startDepthSensor()
    }

    // 워치독과 펌프 타이머는 없을 때만 만든다. 리더를 여는 모든 길이 이것을 부른다 —
    // 타이머가 없으면 권한 한계 아래의 수심이 첫 값 뒤로 갱신되지 않는다.
    private func ensureHKTimersStarted() {
        if hkWatchdogTimer == nil { startHKWatchdog() }
        if hkDepthPumpTimer == nil { startHKDepthPump() }
    }

    // HealthKit 리더(수심·심박·수온)와 타이머를 중복 없이 살린다. 워크아웃(writer)과는 따로다.
    private func ensureHealthKitReadersStarted() {
        guard WatchSettingsManager.shared.settings.enableHealthKit else { return }
        if depthQuery == nil { startDepthSensor() }
        if heartRateQuery == nil { startHeartRateSensor() }
        if temperatureQuery == nil { startWaterTemperatureSensor() }
        ensureHKTimersStarted()
    }

    /// v1.2 (2026-06 P0 개인정보): HealthKit 토글 변경을 런타임에 반영.
    ///   기존 START-가드(startRealSensors/startDepthSensor/startHeartRateSensor/
    ///   startWaterTemperatureSensor/startDiveWorkout)는 '시작'만 막을 뿐, 세션 진행 중
    ///   iPhone push로 enableHealthKit이 false로 뒤집혀도 이미 실행 중인 HK READ 쿼리
    ///   (수심/심박/수온)와 워치독은 계속 돌아 사용자의 'HK 미사용' 의사를 위반했다.
    ///   여기서 OFF 시 그 쿼리들을 즉시 정지한다.
    ///   - 정지 대상: depthQuery / heartRateQuery / temperatureQuery + HK 워치독.
    ///   - 불침범: CMWaterSubmersion 수심(~6m, 비-HK)·DepthFilter·deco 엔진은 그대로 둔다
    ///     (stopRealSensors의 수심 리셋/워크아웃 종료 체인은 건드리지 않음 — 진행 중 다이빙
    ///      코어 보존). 워크아웃 세션 자체는 startDiveWorkout 가드+재무장 가드가 이미 차단.
    ///   - true는 권한을 재확인한 뒤 reader/watchdog을 즉시 복구한다.
    // 갭 보상용 HK 수심 이력 — (구간 시작, 측정 시각, 그 샘플 구간의 최대 수심, 최신 값). ingestHKDepth가 배치 전체를 쌓고
    // 1시간이 지난 것을 버린다. 갭 보상과 프리다이브 늦은 최대만 읽는다(화면 수심 경로는 읽지 않는다).
    private var hkDepthHistory: [(start: Date?, end: Date, depth: Double, latest: Double)] = []

    /// v1.1.5: 새 다이브 시작 시 갭-보상 이력 초기화 — 리뷰 P-1: 수면 suspend 후 인텐트 재잠수의
    ///   첫 tick에서 tickGap이 suspend 구간 전체를 포괄해, 300s 룩백 쿼리가 넣어둔 '직전 다이브'
    ///   말미 샘플이 hkGapMax로 잡혀 수면 인터벌을 그 수심으로 과잉 로딩(과보수)하는 것을 차단.
    ///   조직 연속성은 carry-forward가 담당하므로 이력 초기화는 새 다이브의 갭 보상 범위만 정리한다.
    func clearHKDepthHistoryForNewDive() {
        hkDepthHistory.removeAll()
        pendingHistoricalMaxDepth = 0
    }

    /// v1.1.5 (2026-07): 늦게 도착한 HK 배치의 과거 샘플 최대수심 — (샘플 endDate가 3s 이전인 것만 적립).
    ///   갭 보상 tick 이후 배치가 도착하는 race의 잔여분을 tick1s가 매초 소비해 조직 로딩·세션 최대에 반영.
    private var pendingHistoricalMaxDepth: Double = 0

    /// v1.1.5: 적립된 과거 배치 최대수심을 1회 소비(consume-and-clear). 없으면 nil.
    func consumePendingHistoricalMaxDepth() -> Double? {
        guard pendingHistoricalMaxDepth > 0 else { return nil }
        let v = pendingHistoricalMaxDepth
        pendingHistoricalMaxDepth = 0
        return v
    }

    /// v1.1.5: 주어진 시각 이후(갭 구간)에 관측된 HK 수심의 최대값 — 없으면 nil.
    ///   DiveMainView 갭 보상이 양 끝값+이월최대에 더해 이 값을 로딩 수심에 포함한다(보수 방향 전용).
    func hkMaxDepth(since start: Date) -> Double? {
        var maxV: Double? = nil
        for s in hkDepthHistory where s.end >= start {
            if maxV == nil || s.depth > maxV! { maxV = s.depth }
        }
        return maxV
    }

    // 프리다이브 잠수(dipStart에 시작 판정)에 돌릴 수 있는 HK 수심의 최대 — 없으면 nil. 구간 최대는 그 구간이 이 잠수에서
    // 시작했을 때만 센다(HKDepthReading.valueAttributable — 판정 직전 몇 초 포함, 앞 잠수의 끝 previousDipEndedAt 이후).
    // 앞 잠수에 걸친 샘플의 최대가 이번 잠수 기록에 오르지 않게.
    func hkDipMaxDepth(since dipStart: Date, previousDipEndedAt: Date?) -> Double? {
        var maxV: Double? = nil
        for s in hkDepthHistory where s.end >= dipStart {
            let v = HKDepthReading.valueAttributable(toDipStartingAt: dipStart, previousDipEndedAt: previousDipEndedAt,
                                                     intervalStart: s.start, maxDepth: s.depth, mostRecentDepth: s.latest)
            if maxV == nil || v > maxV! { maxV = v }
        }
        return maxV
    }

    // HK 원시 수심을 화면·엔진 수심(calcDepth)의 단위로 — 수면 오프셋과 담수 밀도 보정(칼만·EMA 없이).
    // 늦은 최대를 프리다이브 잠수 최대(calcDepth로 쌓인 값)와 견줄 때 쓴다.
    func correctedDepth(fromRawHK raw: Double) -> Double {
        depthFilter.correctedDepth(fromRaw: raw)
    }

    func applyHealthKitEnabled(_ enabled: Bool) {
        if enabled {
            let restartReaders: () -> Void = { [weak self] in
                guard let self else { return }
                self.lastHKDepthQueryErrorMessage = nil
                self.ensureHealthKitReadersStarted()
                diveLog("✅ HealthKit 재활성 — HK 수심/심박/수온 reader+워치독 복구")
            }
            if sensorReadiness == .ready || sensorReadiness == .debugOnly {
                restartReaders()
            } else {
                requestPermissions { success in
                    guard success else { return }
                    restartReaders()
                }
            }
            return
        }
        if let query = depthQuery {
            healthStore.stop(query)
            depthQuery = nil
        }
        if let query = heartRateQuery {
            healthStore.stop(query)
            heartRateQuery = nil
        }
        if let query = temperatureQuery {
            healthStore.stop(query)
            temperatureQuery = nil
        }
        stopHKWatchdog()
        stopHKDepthPump()
        lastHKDepthTime = .distantPast
        diveLog("ℹ️ HealthKit 비활성(런타임 토글 OFF) — HK 수심/심박/수온 쿼리+워치독 정지. CM 수심(~6m)은 유지")
    }

    // 앵커 쿼리가 준 샘플을 읽기(HKDepthReading)로 바꿔 수락 경로에 넘긴다.
    private func processDepthSamples(_ samples: [HKSample]?, via: HKDepthReading.Via) {
        guard let quantitySamples = samples as? [HKQuantitySample],
              !quantitySamples.isEmpty else { return }
        ingestHKDepth(quantitySamples.compactMap { HKDepthReading.read($0) }, via: via)
    }

    // HealthKit 수심의 수락 경로 — 앵커 쿼리(첫 결과·갱신)와 워크아웃 빌더가 모두 여기로 들어온다.
    // 길이 달라도 규칙은 하나다: 측정 나이 20 s 안, CoreMotion이 방금 값을 줬으면 생존 기록만, 더 새로운 측정만 수심이 된다.
    // private이 아닌 것은 테스트가 실제 수락 경로를 직접 몰기 위해서다(호출부는 쿼리 처리와 빌더 둘뿐).
    func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {
        // 디버그 모드에서는 실제 센서 데이터 무시
        guard !debugModeActive else { return }
        guard !readings.isEmpty else { return }

        // 배치 전체를 갭 보상 이력에 남긴다. 화면 수심은 가장 새 측정 하나만 쓰므로, 몰려온 배치의 중간 값(더 깊었던
        // 구간)을 버리면 그 구간의 조직 로딩이 빠진다. 값이 여럿인 샘플은 구간 최대를 남긴다(로딩의 보수 방향).
        do {
            let historyNow = Date()
            for reading in readings {
                hkDepthHistory.append((start: reading.intervalStart, end: reading.measuredAt, depth: reading.maxDepth,
                                       latest: reading.depth))
                // 화면이 소비하지 못하는 지난 측정(3 s 이전)의 최대는 따로 적립해 tick1s가 조직 로딩·세션 최대에 반영한다.
                if reading.measuredAt < historyNow.addingTimeInterval(-3.0) {
                    pendingHistoricalMaxDepth = max(pendingHistoricalMaxDepth, reading.maxDepth)
                }
            }
            hkDepthHistory.removeAll { historyNow.timeIntervalSince($0.end) > 3600 }
        }

        // 가장 새 측정
        guard let latest = readings.max(by: { $0.measuredAt < $1.measuredAt }) else { return }
        let latestDepth = latest.depth
        let now = Date()
        let sampleAge = max(0, now.timeIntervalSince(latest.measuredAt))

        // 진단용 값과 스트림 생존 시각은 수락 여부와 무관하게 남긴다.
        // '가장 최근 HK 측정'은 뒤로 돌아가지 않는다 — 한계 대역의 수심이 이 값과 그 나이를 읽는다.
        let isNewMeasurement = latest.measuredAt > latestHKMeasurementTime
        if latest.measuredAt >= latestHKMeasurementTime {
            latestHKDepth = latestDepth
            latestHKMeasurementTime = latest.measuredAt
        }
        lastHKSampleDeliveredAt = now
        // 수락·거부를 가리지 않고 배달마다 한 줄 — 어느 길로, 얼마나 늦게, 누가 쓴 샘플이 왔는지를 CSV로 읽는다.
        #if os(watchOS)
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.event("hk_sample", [
                ("via", via.rawValue),
                ("n", "\(readings.count)"),
                ("meas", String(format: "%.3f", latest.measuredAt.timeIntervalSince1970)),
                ("age", String(format: "%.2f", sampleAge)),
                ("lag", String(format: "%.2f", now.timeIntervalSince(latest.measuredAt))),
                ("depth", String(format: "%.3f", latestDepth)),
                ("count", "\(latest.count)"),
                ("avg", String(format: "%.3f", latest.average)),
                ("mostRecent", latest.mostRecent.map { String(format: "%.3f", $0) } ?? "-"),
                ("max", String(format: "%.3f", latest.maxDepth)),
                ("src", WatchDepthDiagnostics.sanitizedSource(latest.source) ?? "-"),
                ("withinMaxAge", sampleAge <= DiveThresholds.hkDepthMaxSampleAge ? "1" : "0"),
                ("live", sampleAge <= hkLiveSampleMaxAge ? "1" : "0"),
                ("newer", latest.measuredAt > latestAcceptedDepthSampleTime ? "1" : "0"),
                ("depthSrc", currentDepthSource.rawValue),
                ("rawBefore", String(format: "%.3f", rawDepth))
            ])
        }
        #endif
        // 펌프는 새 측정만 배달로 센다 — 같은 측정이 다시 와도 스트림이 흐르는 것이 아니다.
        if isNewMeasurement {
            lastNewHKMeasurementAt = now
            hkPump.noteDelivery()
        }
        depthDiag.noteHKDelivery(via: via.rawValue, isNewMeasurement: isNewMeasurement,
                                 lag: now.timeIntervalSince(latest.measuredAt), sampleCount: latest.count, source: latest.source)

        // 측정 나이가 hkDepthMaxSampleAge를 넘으면 이번 다이브의 수심이 아니다(이전 다이브·세그먼트).
        // 수심도 어떤 시계도 갱신하지 않는다 — 끊긴 센서가 그대로 드러난다.
        guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }
        // 깊은 수심원 경고가 읽는 'CM이 멈춘 뒤 HK 수심이 왔다'. 0 근처로 버릴 값은 세지 않는다 — 수심이 멈춘 채 경고가 그 값에 가려진다.
        // 받는 순간 CM이 수심을 주고 있었으면(한계 대역 keep-alive, 예열 구간) 세지 않는다 — 그 측정은 CM이 멈춘 뒤의 침묵을 지우지 못한다(2.2.2).
        let nearZeroNoise = HKDepthAcceptance.isNearZeroNoise(latest: latestDepth, anchor: handoffAnchorDepth,
                                                              cmAge: now.timeIntervalSince(lastCMDepthTime),
                                                              cmRequiresFallback: cmSourceRequiresFallback)
        if DeepSourceWarning.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: isNewMeasurement, nearZeroNoise: nearZeroNoise,
                                                                     cmSupplyingDepth: cmSuppliesLiveDepth(at: now)) {
            lastHKDepthDeliveryWhileCMSilentAt = now
        }
        // 새 HK 측정은 수심을 누가 주든 상승속도의 측정 열에 쌓인다(0 근처로 버릴 값은 제외) — 펌프가 4 m부터 돌아 한계 대역에 닿기 전에 열이 따뜻하다.
        noteHKMeasurementsForRate(readings, now: now)
        // 그 안에서는 나이로 거부하지 않는다. 존재하는 가장 새 측정을 버리면 화면에 더 낡은 값이 남는다.
        // 나이는 신선도 시계에만 남긴다(아래 freshnessStamp).

        // CM이 방금 값을 줬으면 CM이 수심이다 — HK는 스트림 생존만 기록한다(rawDepth는 CM 값 그대로).
        // 어느 수심에서나 CM 측정이 한두 번 빠져도 CM이 수심이다(cmLiveSeconds 안) — 수심 없는 보고·그보다 긴 침묵에서야 HK가 수심이 된다.
        // 1 s로 두면 빠진 틈에 도착한 HK(CM보다 몇 십 cm 깊은 편차)가 수심이 됐다가 다음 CM 값에서 되돌아가, 그 계단이 상승으로 읽힌다.
        // 이 분기는 아래 '더 새로운가' 가드보다 앞이어야 한다: CM이 수락 시각을 매초 지금으로 밀어 올리므로
        // 가드가 먼저면 이 구간의 HK 샘플이 전부 중복 취급되고 한계에 고정된 CM 옆의 '더 깊은 HK'도 반영되지 않는다.
        if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {
            lastHKDepthTime = now
            // CM 값이 한계에 고정됐을 때만 대역 수심을 다시 정한다(양쪽으로 — 지난 HK 값을 붙잡지 않는다). 고정되지 않은 CM은 그대로 수심이다.
            // 신선도 시계는 만지지 않는다 — CM이 1초 안에 찍었다.
            if cmSourceRequiresFallback, cmPinnedValue.isPinned, let cmDepth = latestCMDepth {
                let banded = DepthAvailabilityPolicy.limitBandDepth(cm: cmDepth,
                                                                     cmPinned: true,
                                                                     cmPinnedSince: cmPinnedValue.pinnedSince,
                                                                     hk: latestHKDepth, hkMeasuredAt: latestHKMeasurementTime,
                                                                     now: now)
                rawDepth = banded
                currentDepthSource = banded > cmDepth ? .hk : .cm
                // 대역 수심이 HK 값이 됐을 때만 수심이 돌아온 것이다. 이 분기는 수락 경로를 타지 않아 속도의 원천도 여기서 HK로 옮긴다.
                if banded > cmDepth {
                    noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime)
                    sparseAscentRate.noteHKOwnsDepth()
                }
            }
            return
        }

        // 더 새로운 측정만 수심이 된다. 중복·역순 샘플은 수심을 되돌리지 않고 스트림 생존만 남긴다.
        guard latest.measuredAt > latestAcceptedDepthSampleTime else {
            markHKStreamAlive(receivedAt: now)
            return
        }
        lastHKDepthQueryErrorMessage = nil

        acceptHKDepth(latestDepth, measuredAt: latest.measuredAt, now: now)
    }

    // HK 측정 하나를 수심으로 받는다. 수락 값은 순수 판정 하나가 정한다(HKDepthAcceptance — 0 근처 거부, 한계 대역, CM→HK 전환의 섞기).
    // 버린 0 근처 값은 수심도 신선도 시계도 갱신하지 않는다.
    private func acceptHKDepth(_ depth: Double, measuredAt: Date, now: Date) {
        let cmAge = now.timeIntervalSince(lastCMDepthTime)
        switch HKDepthAcceptance.decide(latest: depth, anchor: handoffAnchorDepth, cmAge: cmAge,
                                        cmRequiresFallback: cmSourceRequiresFallback) {
        case .discardNearZero:
            return
        case .accept(let acceptedDepth, let source):
            rawDepth = acceptedDepth
            currentDepthSource = source
        }
        // 스트림 생존은 수신 시각. 통합 신선도 시계는 측정이 늦은 만큼만 되감는다
        // (DepthAvailabilityPolicy.hkFreshnessStamp) — 늦은 측정이 계속되면 SENSOR DELAY가 뜬다.
        // 필터 dt에는 측정 시각을 넘긴다: 수신 시각을 쓰면 몰려온 샘플 간격이 0에 가까워져 상승속도가 튄다.
        lastHKDepthTime = now
        let freshnessStamp = DepthAvailabilityPolicy.hkFreshnessStamp(receivedAt: now, measuredAt: measuredAt,
                                                                      liveMaxAge: hkLiveSampleMaxAge)
        recordAcceptedDepthSample(measuredAt: measuredAt, freshnessAt: freshnessStamp)
        // 수락한 측정은 곧 보여 줄 수 있는 수심이다.
        setDepthAvailability(.available)
        // 수심이 된 측정만 '복구'다 — 버린 값(0 근처)이나 수심이 되지 못한 값으로 알리면 멈춘 수심 위에 '복구됨'이 뜬다.
        noteFreshHKDepthForRestoredNotice(measuredAt: measuredAt)
    }

    // CM이 수심 없는 보고로 수심을 주지 않게 됐다 — 마지막 수락 측정 뒤에 잰 HK 측정이 이미 와 있으면(살아 있는 CM 옆이라 생존 기록과
    // 측정 열에만 남았던 값) 그 값이 지금 수심이다. 한계를 넘는 하강의 마지막 CM 직전에 온 HK가 다음 배달까지 화면에서 사라지지 않게.
    private func adoptNewestHKDepthAfterCoreMotionStops() {
        let now = Date()
        guard let depth = latestHKDepth, latestHKMeasurementTime > latestAcceptedDepthSampleTime,
              now.timeIntervalSince(latestHKMeasurementTime) <= DiveThresholds.hkDepthMaxSampleAge else { return }
        acceptHKDepth(depth, measuredAt: latestHKMeasurementTime, now: now)
    }

    // 새 HK 측정을 상승속도의 측정 열에 쌓는다(엔진 수심 단위, 측정 시각). 20 s보다 낡은 측정과 0 근처로 버릴 값은 열에 넣지 않는다.
    // 열은 앞 측정보다 새로운 것만 받는다(SparseAscentRate) — 같은 측정이 다시 와도 쌍이 생기지 않는다.
    private func noteHKMeasurementsForRate(_ readings: [HKDepthReading.Reading], now: Date) {
        let uptime = ProcessInfo.processInfo.systemUptime
        let cmAge = now.timeIntervalSince(lastCMDepthTime)
        for reading in readings.sorted(by: { $0.measuredAt < $1.measuredAt }) {
            guard now.timeIntervalSince(reading.measuredAt) <= DiveThresholds.hkDepthMaxSampleAge,
                  !HKDepthAcceptance.isNearZeroNoise(latest: reading.depth, anchor: handoffAnchorDepth, cmAge: cmAge,
                                                     cmRequiresFallback: cmSourceRequiresFallback) else { continue }
            sparseAscentRate.noteHKMeasurement(depth: depthFilter.correctedDepth(fromRaw: reading.depth),
                                               measuredAt: min(now, reading.measuredAt), arrivedAt: uptime)
        }
    }

    /// CMWaterSubmersionManager에서 수심 데이터를 직접 수신할 때 호출
    /// CM 소스가 HK보다 빠른 주기로 데이터를 제공하므로 항상 우선 적용
    func updateDepthFromSubmersion(_ update: CMDepthMeasurementUpdate) {
        #if DEBUG
        // 시험 훅(CM 한계 2 m): 이 함수의 모든 판단이 '한계가 2 m인 CoreMotion'의 측정을 보게 맨 앞에서 바꾼다.
        // 실측 수심은 cm_meas의 cmTrue 칸에만 남는다.
        let cmLimitTest = DepthTestHooks.shared.cmLimit2m
        let cmLimitTestFields: [(String, String)] = cmLimitTest
            ? [("cmTrue", update.depthMeters.map { String(format: "%.3f", $0) } ?? "nil")] : []
        let update = cmLimitTest ? DepthTestCMLimit.apply(update) : update
        #else
        let cmLimitTestFields: [(String, String)] = []
        #endif
        // 디버그 모드에서는 실제 센서 데이터 무시
        guard !debugModeActive else { return }

        // NaN/Infinity 방어
        let oldState = cmDepthLimitState
        let oldMaximum = cmAuthorizedMaximumDepth
        cmDepthLimitState = update.state
        cmAuthorizedMaximumDepth = update.maximumDepthMeters
        latestCMMeasurementTime = update.measuredAt
        if update.state == .notSubmerged { lastCMNotSubmergedAt = Date() }
        // v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): CM이 **잠김 상태를 능동 보고**한 시각을 남긴다.
        //   센서 상실 hold의 N₂ 보상 구간이 여기까지 연장된다 — 얕은 수심 엔타이틀먼트라 30 m에서는
        //   수심이 HK에서 오므로 'HK 사망 + CM 생존'이 hold의 정상적인 모습이고, 그 다이브를 증거 없음
        //   예산(15분)으로 자르면 정상적인 긴 다이브의 로딩이 잘린다(비보수).
        //   `.sensorDepthError`·`.unknown`은 **증거가 아니다** — 젖은/결로된 센서가 갑판에서 낼 수 있는
        //   상태라, 그것을 '아직 수중'으로 읽으면 갑판 방치가 절대 상한까지 30 m 로딩이 된다.
        //   switch를 전수로 두어 CM 상태가 늘어나면 여기서 판단을 다시 하게 만든다.
        switch update.state {
        case .submergedShallow, .submergedDeep, .approachingMaxDepth, .pastMaxDepth:
            cmLastSubmergedReportAt = Date()
        case .notSubmerged, .sensorDepthError, .unknown:
            break
        }
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 출수 onset — **깊이 없는 .notSubmerged 측정만** 연다.
        //   그 밖의 측정(잠김 상태·깊이가 있는 측정·미상)은 물 접촉이거나 증거가 아니므로 닫는다.
        //   이 처리는 아래 keep-alive 분기보다 **앞**이어야 한다 — keep-alive 확장이 scubaSurfaceExitEvidence를 읽는다.
        //   onset 수심은 그 순간의 rawDepth다(물 밖에서 CM은 깊이를 주지 않으므로 마지막 수중 값).
        let isNilDepthNotSubmerged = update.state == .notSubmerged && update.depthMeters == nil
        if isNilDepthNotSubmerged {
            if exitOnsetAt == nil {
                exitOnsetAt = Date()
                depthAtExitOnset = rawDepth
            }
        } else {
            exitOnsetAt = nil
        }
        // (B) 물 밖 2분의 적립은 UI 틱이 아니라 CM 측정마다 — AOD·백그라운드 틱 정지가 시간을 부풀리지 못한다.
        //   수신 시각 기준·간격당 5 s 상한·15 s 침묵 리셋(ScubaOutOfWaterCredit).
        if scubaSurfaceExitTrackingEnabled {
            outOfWaterCredit = ScubaOutOfWaterCredit.step(outOfWaterCredit, .cmMeasurement(
                at: Date(),
                kind: ScubaOutOfWaterCredit.kind(for: update.state),
                depth: update.depthMeters,
                surfaceExitEvidence: isNilDepthNotSubmerged && scubaSurfaceExitEvidence))
        }
        // v2.0.1 (출시 게이트 진단): CM 측정마다 한 줄. 물 밖에서 깊이 없는 .notSubmerged가 계속
        //   오는지와 그 주기(게이트 1), 출수 직전 마지막 수중 수심(게이트 3), 적립 곡선(게이트 6)을
        //   CSV만으로 답할 수 있어야 한다. evidence/credit은 **바로 위 적립 단계가 본 값**이고
        //   (lastCMNotSubmergedAt·exitOnsetAt은 이 함수 앞쪽에서 이미 이번 측정으로 갱신됐다),
        //   rawBefore는 이 측정을 반영하기 **전**의 원시 수심이다 — onset 수심과 같은 값이라
        //   1.2 m 상한의 근거를 그대로 읽을 수 있다(이번 측정의 수심은 depth 칸에 따로 있다).
        //   적립 블록이 닫힌 뒤에 넣어 배선 계약이 압축 문자열로 고정한 문장을 끊지 않는다.
        //   수집이 꺼져 있으면 Bool 한 번 읽고 끝난다. 수중 1 Hz 행이라 줄마다 fsync하지 않는다.
        #if os(watchOS)
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.event("cm_meas", [
                ("state", update.state.rawValue),
                ("depth", update.depthMeters.map { String(format: "%.3f", $0) } ?? "nil"),
                ("nilNotSub", isNilDepthNotSubmerged ? "1" : "0"),
                ("onset", exitOnsetAt == nil ? "0" : "1"),
                ("onsetDepth", String(format: "%.3f", depthAtExitOnset)),
                ("evidence", scubaSurfaceExitEvidence ? "1" : "0"),
                ("credit", String(format: "%.1f", scubaOutOfWaterCreditSeconds)),
                ("tracking", scubaSurfaceExitTrackingEnabled ? "1" : "0"),
                ("rawBefore", String(format: "%.3f", rawDepth)),
                ("measAge", String(format: "%.2f", max(0, min(Date().timeIntervalSince(update.measuredAt), 99_999)))),
                ("pressure", update.pressureKPa.map { String(format: "%.2f", $0) } ?? "nil"),
                ("maxDepth", update.maximumDepthMeters.map { String(format: "%.2f", $0) } ?? "nil")
            ] + cmLimitTestFields)
        }
        #endif
        // 진단 스냅샷: 권한 한계 근처(6.0–6.6 m)와 그 너머에서 수심·압력이 비는지. rawDepth는 이 측정을 반영하기 전의 수심이다.
        depthDiag.noteCM(depth: update.depthMeters, pressureKPa: update.pressureKPa, state: update.state.rawValue,
                         maximumDepth: update.maximumDepthMeters, lastKnownDepth: rawDepth)
        if oldState != update.state || oldMaximum != update.maximumDepthMeters {
            let maxText = update.maximumDepthMeters.map { String(format: "%.1fm", $0) } ?? "unknown"
            diveLog("ℹ️ CM depth state=\(update.state.rawValue), maximumDepth=\(maxText)")
        }
        // 한계에 고정된 값인지 센다 — 수심 없는 보고는 반복을 끊는다.
        cmPinnedValue.note(depth: update.depthMeters, maximumDepth: update.maximumDepthMeters, measuredAt: update.measuredAt)
        guard let depthMeters = update.depthMeters, depthMeters.isFinite else {
            if update.state.requiresAlternateSource {
                // CM이 한계 밖이라 값을 주지 않는다. 이미 온 더 새 HK 측정이 있으면 그 값이 수심이고, 없으면 마지막 수심은 그대로 두고 시계가 흐르게 한다.
                lastCMDepthTime = .distantPast
                adoptNewestHKDepthAfterCoreMotionStops()
            } else if update.state == .notSubmerged,
                      !depthSampleReceivedThisDive || rawDepth < DiveThresholds.surfaceConfirmDepth || scubaSurfaceExitEvidence {
                // v2.0 (2026-09): **입수 전 한정** — CM이 "잠기지 않음"을 보고하는 것 자체가
                //   센서가 살아서 응답하고 있다는 증거다. 깊이가 없는 이유가 설명되므로
                //   신선도 시계를 살려 둔다.
                //
                //   [왜 필요한가] preEntryAbortSec를 8s → 180s로 늘리면서, 배 위에서 무장한 채
                //   대기하는 15~180초 구간이 새로 생겼다. 그 구간에서 timeSinceLastSensorUpdate가
                //   15초를 넘으면 refreshDepthAvailability가 ALL_SOURCES_STALE을 찍고
                //   입수도 안 한 다이버에게 "백업 컴퓨터로 상승하세요"가 뜬다 — 배 위에서는 무의미한
                //   지시이고, 같은 화면을 무시하게 만드는 방향이다.
                //
                //   [왜 안전한가] 세 겹으로 좁혔다.
                //     1. v2.0.1: **입수 전(이번 다이브에서 수심 미수신)이거나, 마지막 원시 수심이 수면대(< 0.6 m)**일
                //        때만. 종전 조건 `!hasReceivedDepthData`는 다이브 단위가 아니었다 — 수면 휴식 중 한 번
                //        젖으면(헹굼·수면 수영) 두 번째 다이브 무장 15 s 뒤 오버레이, 30 s에 센서 유실 자동 종료가
                //        났고, 입수 전 수면 튐(0.3 m) 한 번에도 유지가 꺼졌다. 수면대 조건은 출수 뒤 팔이 물 밖에
                //        있을 때의 거짓 ALL_SOURCES_STALE도 막는다. 수심 0.6 m 이상에서는 적용되지 않으므로
                //        수중에서 센서가 죽는 경우는 영향 없음.
                //        v2.0.1 (오너 결정 2026-09-13 자동 종료): 세 번째 경우 — **스쿠버 출수 증거**
                //        (scubaSurfaceExitEvidence: 스쿠버 추적 켜짐 + 최신 CM 이벤트 DidEnd + onset 이후 물 접촉
                //        신호 없음 + onset 수심 ≤ 1.2 m). 마지막 수중 샘플이 0.6~1.2 m였던 출수(벽을 잡고 팔을
                //        물 밖에 걸친 현장 보고)에서 15 s 뒤 거짓 '수심 센서 없음' 오버레이와 .failure가 나던 것을
                //        막는다 — 그 오버레이를 가리던 출수 확인창은 삭제됐다. 수중에서는 증거가 거짓이다:
                //        잠김 측정·수락된 샘플·DidBegin이 onset을 닫고, 침묵한 CM은 5 s 뒤 증거를 잃는다.
                //        프리다이브·복구 무장은 추적을 켜지 않으므로 FreediveStateEngine의 isUnavailable은 불변이다.
                //     2. `.notSubmerged`를 **적극적으로 수신했을 때만**. CM이 침묵하면(측정 자체가
                //        끊기면) 시계는 그대로 흘러 15초 뒤 경고가 뜬다 — 침묵은 여전히 고장으로 본다.
                //     3. hasReceivedDepthData를 여기서 세우지 않는다. 수중 재부팅 복구 게이트
                //        (DiveMainView의 completeRecovery 조건)는 그 플래그를 보므로 영향 없다.
                lastDepthUpdateTime = Date()
                lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime
                // 물 밖이다 — 측정 쌍을 끊는다. 붙잡은 속도가 수면에서 남지 않고, 다시 잠긴 첫 측정이 물 밖 시간을 건너 쌍이 되지 않는다.
                sparseAscentRate.reset()
            }
            return
        }
        // CM이 수심을 줬다 — 한계 대역(권한 최대 수심의 90 % 이상, 접근·초과 상태)에서도 그 값이 수심이다.
        // 대역에서 CM을 버리거나 깊은 쪽으로만 받으면, 상승하는 동안 숫자가 멈췄다가 한 번에 뛴다.
        let cmDepth = max(0, depthMeters)
        let previousCMDepth = latestCMDepth
        latestCMDepth = cmDepth
        lastCMDepthTime = update.measuredAt
        if DeepSourceWarning.cmMeasurementSuppliesDepth(state: update.state, depth: cmDepth, previousDepth: previousCMDepth,
                                                       maximumDepth: update.maximumDepthMeters) {
            lastLiveCMDepthAt = update.measuredAt
            cmLiveDepthEndedAt = update.measuredAt
        }
        lastCMSensorErrorMessage = nil
        lastCMSensorErrorAt = nil
        if DepthSourceArbitration.cmRequiresFallback(
            state: update.state,
            depthMeters: cmDepth,
            maximumDepthMeters: update.maximumDepthMeters
        ) {
            // 대역에서도 살아 있는 CM 값이 수심이다. CM 값이 한계에 고정됐을 때만 측정 5 s 안의 더 깊은 HK가 이긴다
            // (고정된 얕은 값이 지금 수심으로 읽히지 않게).
            let banded = DepthAvailabilityPolicy.limitBandDepth(cm: cmDepth,
                                                                 cmPinned: cmPinnedValue.isPinned,
                                                                 cmPinnedSince: cmPinnedValue.pinnedSince,
                                                                 hk: latestHKDepth, hkMeasuredAt: latestHKMeasurementTime,
                                                                 now: Date())
            rawDepth = banded
            currentDepthSource = banded > cmDepth ? .hk : .cm
        } else {
            rawDepth = cmDepth
            currentDepthSource = .cm
        }
        recordAcceptedDepthSample(measuredAt: update.measuredAt)
        setDepthAvailability(.available)
        // 대역 수심이 HK 값이면 그 측정이 수심이 된 것이다(keep-alive 분기와 같은 규칙).
        if currentDepthSource == .hk { noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime) }
    }

    private func handleCMSensorError(_ error: Error) {
        lastCMSensorErrorMessage = error.localizedDescription
        lastCMSensorErrorAt = Date()
        cmDepthLimitState = .sensorDepthError
        lastCMDepthTime = .distantPast
        // CM이 '지금' 수심을 주지 않는다 — cmSuppliesLiveDepth만 내린다. cmLiveDepthEndedAt(깊은 수심원 경고의 침묵 시작)은 건드리지 않는다:
        // 오류는 침묵이 시작된 시각이 아니고, 지우면 한계 대역을 맴돌던 다이브의 침묵이 HK 주 소스 시각으로 되돌아가 곧바로 알린다.
        lastLiveCMDepthAt = .distantPast
        cmPinnedValue = DepthAvailabilityPolicy.CMPinnedValue()
        diveError("CM sensor error: \(error.localizedDescription)")

        #if os(watchOS)
        let restarted = WaterSubmersionManager.shared.restartAfterSensorError(reason: error.localizedDescription)
        diveLog(restarted ?
            "🔄 CM fallback recovery requested — WaterSubmersion restarted" :
            "⚠️ CM fallback recovery skipped/throttled")

        if DiveDebugLogger.shared.isLogging {
            let freshStr: String
            switch sensorFreshness {
            case .live: freshStr = "live"
            case .delayed(let s): freshStr = "delay\(s)"
            case .lost: freshStr = "lost"
            }
            DiveDebugLogger.shared.log(
                cmDepth: nil,
                hkDepth: nil,
                rawDepth: rawDepth,
                effectiveRaw: rawDepth,
                kalmanOut: depthFilter.internalDepth,
                displayDepth: depth,
                internalDepth: internalDepth,
                isDiveActive: isDiveActive,
                zeroCounter: zeroDepthCounter,
                lastValidDepth: lastValidDepth,
                sensorFreshness: freshStr,
                depthRate: depthFilter.depthRate,
                depthSource: currentDepthSource.rawValue,
                emaSmoothed: internalDepth,
                reason: "cm_sensor_error:\(error.localizedDescription)"
            )
        }
        #endif
    }

    private var cmSourceRequiresFallback: Bool {
        DepthSourceArbitration.cmRequiresFallback(
            state: cmDepthLimitState,
            depthMeters: latestCMDepth,
            maximumDepthMeters: cmAuthorizedMaximumDepth
        )
    }

    /// v2.0.1 (감사 P1 — 물 밖 증거): CM이 **지금 물 밖**이라고 능동 보고하고(최근 5 s 안의 .notSubmerged),
    ///   마지막 원시 수심도 수면대(< surfaceConfirmDepth)다. 두 조건이 함께일 때만 '물 밖'으로 본다.
    ///   CM이 침묵하면(증거 없음) 거짓 — 침묵은 여전히 고장 후보다. 수중에서 CM이 잘못 보고해도
    ///   원시 수심이 수면대가 아니면 거짓이다. 복구 판정·워치독이 이 값을 쓴다.
    ///   근거(실기기): 입수 전 유지(f7264b8)가 물 밖 .notSubmerged 측정 수신에만 의존하는데, 2.0 (146) 실기기
    ///   육상 시험에서 경고가 사라졌다 — 물 밖에서도 CM이 .notSubmerged 측정을 보낸다는 뜻이다.
    var cmReportsOutOfWater: Bool {
        guard Date().timeIntervalSince(lastCMNotSubmergedAt) <= cmOutOfWaterEvidenceMaxAge else { return false }
        return rawDepth < DiveThresholds.surfaceConfirmDepth
    }

    /// v2.0.1 (감사 3라운드): CM이 아직 응답하는가. **상태를 묻지 않는다** — 마지막 측정 콜백 시각만 본다.
    ///   프리다이브 idle 자동 종료 보류가 이 값을 쓴다: 낡은 `.submerged`가 보류 근거가 되려면
    ///   그 값을 게시한 센서가 살아 있어야 한다. 죽은 CM의 마지막 상태는 증거가 아니다.
    var cmStreamIsAlive: Bool {
        Date().timeIntervalSince(latestCMMeasurementTime) <= cmStreamLivenessMaxAge
    }

    /// v2.1.3: 현재 다이브가 시작된(setDiveActive(true)) 시각. 워치독의 '이번 다이브' 판정 기준.
    private var diveActiveSince: Date = .distantFuture

    // 이번 다이브에 물 접촉 증거가 하나라도 있었는가 — DidBegin · 수락된 수심 샘플(CM이든 HK든) ·
    // CM의 잠김 상태 능동 보고(한계 밖 .pastMaxDepth 포함: 수중 재부팅 복구처럼 DidBegin이 지난 다이브에 속한 경우).
    // 워치독은 이 증거가 있어야 writer를 재무장한다 — 없으면 HK 수심이 조용한 것이 정상일 수 있다.
    var waterContactObservedThisDive: Bool {
        submersionBeganThisDive || depthSampleReceivedThisDive
            || (cmLastSubmergedReportAt.map { $0 >= diveActiveSince } ?? false)
    }

    // CM이 지금 물 밖이라고 보고하는가 — 최신 물 상태 보고가 .notSubmerged이고 dryReportMaxAge(30 s) 안이다.
    // 침묵·`.sensorDepthError`·`.unknown`은 물 밖 보고가 아니다(동작·피트니스 거부, CM 사망이면 거짓).
    // 워치독은 이 값을 건너뛴 사유의 표기(마른 갑판 / 물 접촉 증거 없음)에만 쓴다.
    var cmRecentlyReportedDry: Bool {
        WorkoutWriterWatchdog.cmRecentlyReportedDry(lastNotSubmergedAt: lastCMNotSubmergedAt,
                                                    lastSubmergedReportAt: cmLastSubmergedReportAt,
                                                    now: Date())
    }

    // MARK: - v2.0.1 (오너 결정 2026-09-13 자동 종료): 스쿠버 출수 증거 · 물 밖 적립

    /// 스쿠버 다이브의 수면 자동 종료(ScubaSurfaceEndPolicy)와 keep-alive 확장을 여는 스위치.
    ///   켜는 곳은 DiveMainView의 스쿠버 시작 두 경로(performDiveStartInitialization / onDiveResume)뿐이다.
    ///   프리다이브(startFreediveWorkout)와 복구 무장(restoreFromPersistence)은 켜지 않는다 — 켜면 keep-alive
    ///   확장이 FreediveStateEngine이 읽는 isUnavailable을 바꾼다. 끄는 곳은 setDiveActive(false)와
    ///   hardResetDiveSession이다. **resetSensorState에서는 끄지 않는다** — stopDiveWorkout이 그것을 불러,
    ///   다이브 도중 워크아웃 재무장만으로 기능이 조용히 꺼진다.
    private var scubaSurfaceExitTrackingEnabled = false
    /// 이번 다이브의 최신 CM 이벤트가 DidEnd인가(DidBegin이 내린다).
    private var lastSubmersionEventWasExit = false
    /// v2.1 (2026-09-25): 이번 다이브에서 DidBegin을 한 번이라도 관측했는가 — 한 방향 래치.
    ///   켜는 곳은 DidBegin 옵저버, 끄는 곳은 setDiveActive(true)와 hardResetDiveSession뿐이다.
    private var submersionBeganThisDive = false
    /// 깊이 없는 .notSubmerged 측정으로 열린 출수 onset. 물 접촉 신호(수락된 샘플·잠김 측정·DidBegin)가 닫는다.
    private var exitOnsetAt: Date? = nil
    /// onset을 연 순간의 원시 수심 — 1.2 m를 넘으면 믿을 수 있는 출수가 아니다.
    private var depthAtExitOnset: Double = 0
    /// v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): CM이 **잠김 상태를 능동 보고**한 마지막 시각.
    ///   침묵은 적히지 않는다(침묵은 증거가 아니다). `.sensorDepthError`·`.unknown`도 적히지 않는다 —
    ///   젖은/결로된 센서가 갑판에서 낼 수 있는 상태라 '아직 수중'의 증거가 아니다.
    ///   센서 상실 hold의 N₂ 보상 구간이 이 시각까지 연장된다(SensorLostHoldWindow.boundedEnd).
    ///   UI 틱이 아니라 **CM 측정 콜백**에서 찍는다 — AOD·손목 내림으로 틱이 멈춰도 구간이 줄지 않는다.
    private(set) var cmLastSubmergedReportAt: Date? = nil
    /// 열려 있는 출수 onset의 시각. 물 접촉 신호(수락된 샘플·잠김 측정·DidBegin)가 닫으면 nil로 돌아온다 —
    ///   한 방향 래치가 아니다. 센서 상실 hold가 이 값을 보상 구간의 끝점으로 쓴다.
    ///   scubaSurfaceExitEvidence와 달리 추적 스위치·DidEnd 래치를 요구하지 **않는다**: hold는 항상
    ///   재실행 경로라 크래시 전의 DidBegin/DidEnd가 없고 추적도 켜지지 않는다(켜는 곳은
    ///   performDiveStartInitialization / onDiveResume뿐). '침묵은 증거가 아니다'는 그대로다 —
    ///   onset은 **능동 측정**으로만 열린다.
    var cmExitOnsetAt: Date? { exitOnsetAt }
    /// (B) 물 밖 시간 적립(CM 측정 단위).
    private var outOfWaterCredit = ScubaOutOfWaterCredit.State()

    func setScubaSurfaceExitTracking(_ enabled: Bool) {
        scubaSurfaceExitTrackingEnabled = enabled
        diveLog("🌊 Scuba surface-exit tracking \(enabled ? "ON" : "OFF")")
    }

    /// '물 밖'은 CM의 **능동 보고**만 증거다 — 침묵은 증거가 아니다. 판정은 ScubaSurfaceExitEvidence 단일 소스.
    var scubaSurfaceExitEvidence: Bool {
        ScubaSurfaceExitEvidence.isOutOfWater(.init(
            trackingEnabled: scubaSurfaceExitTrackingEnabled,
            secondsSinceNotSubmergedReport: Date().timeIntervalSince(lastCMNotSubmergedAt),
            lastEventWasExit: lastSubmersionEventWasExit,
            exitOnsetOpen: exitOnsetAt != nil,
            depthAtExitOnset: depthAtExitOnset))
    }

    /// v2.1 (2026-09-25, 오너 실기기 보고): 입수 이력이 없는 다이브(갑판 수동 시작)의 '물 밖' 증거 —
    ///   ScubaSurfaceEndPolicy가 그 다이브의 워터락 해제를 종료로 받는 근거. 판정은 isPreEntryDry 단일 소스.
    ///   keep-alive·신선도 시계에는 쓰지 않는다(그쪽은 scubaSurfaceExitEvidence만 읽는다).
    var scubaPreEntryDryEvidence: Bool {
        ScubaSurfaceExitEvidence.isPreEntryDry(.init(
            trackingEnabled: scubaSurfaceExitTrackingEnabled,
            secondsSinceNotSubmergedReport: Date().timeIntervalSince(lastCMNotSubmergedAt),
            submersionBeganThisDive: submersionBeganThisDive,
            exitOnsetOpen: exitOnsetAt != nil,
            depthAtExitOnset: depthAtExitOnset))
    }

    /// (B)에 적립된 물 밖 시간(초). 추적이 꺼져 있으면 0.
    var scubaOutOfWaterCreditSeconds: TimeInterval {
        scubaSurfaceExitTrackingEnabled ? outOfWaterCredit.creditedSeconds : 0
    }

    // 수심으로 쓰지 않은 HK 샘플(중복·역순)은 HK 스트림 생존 시각만 남긴다.
    // 통합 신선도 시계까지 찍으면 수심이 멈춘 채 SENSOR DELAY·SENSOR LOST·전체 화면 경고가 전부 침묵한다.
    private func markHKStreamAlive(receivedAt now: Date) {
        lastHKDepthTime = now
    }

    // 전체 화면 경고의 사유(로그·진단 CSV용 표기). 판정에는 쓰지 않는다.
    private var currentDepthUnavailableReason: DepthUnavailableReason {
        guard hkIsPrimaryDepthSource else { return .allSourcesStale }
        if lastHKDepthQueryErrorMessage != nil { return .healthKitQueryFailed }
        return .authorizedLimitWithoutFallback
    }

    /// 수락한 수심 샘플을 **두 시계**에 기록한다 — 목적이 달라 기준 시각도 다르다.
    ///   · 필터 dt(`latestAcceptedDepthSampleTime`): **측정 시각**. 칼만 속도(= 상승속도)는 샘플 사이의
    ///     실제 간격이 필요하다. 배달 시각을 쓰면 배치로 몰려온 샘플 간격이 0에 가까워져 속도가 튄다.
    ///   · 신선도(`lastDepthUpdateTime` / `lastDepthUpdateMonotonic`): `freshnessAt`이 있으면 그 시각(수신),
    ///     없으면 측정 시각. HK는 배치 지연이 있어 호출부가 수신 시각을 넘긴다(v2.0.1 — 호출부 주석).
    ///     CM은 측정 즉시 전달되므로 기존대로 측정 시각을 쓴다.
    private func recordAcceptedDepthSample(measuredAt: Date, freshnessAt: Date? = nil) {
        let now = Date()
        let boundedDate = min(now, measuredAt)
        let freshnessDate = min(now, freshnessAt ?? boundedDate)
        let freshnessAge = max(0, now.timeIntervalSince(freshnessDate))
        lastDepthUpdateTime = freshnessDate
        lastDepthUpdateMonotonic = max(0, ProcessInfo.processInfo.systemUptime - freshnessAge)
        latestAcceptedDepthSampleTime = boundedDate
        lastAcceptedDepthReceivedMonotonic = ProcessInfo.processInfo.systemUptime
        acceptedDepthSampleSequence &+= 1
        // 측정 속도의 원천 — 방금 수락한 수심을 준 출처가 정한다(CM이면 그 측정, HK면 열은 이미 ingestHKDepth가 쌓았다, 블렌드는 측정이 아니다).
        switch currentDepthSource {
        case .cm:
            sparseAscentRate.noteCMOwnsDepth(depth: depthFilter.correctedDepth(fromRaw: rawDepth), measuredAt: boundedDate,
                                             arrivedAt: ProcessInfo.processInfo.systemUptime)
        case .hk:
            // HK가 수심이 되는 길은 CM이 수심을 주지 않을 때뿐이다(수심 없는 보고·cmLiveSeconds 넘는 침묵·고정된 CM).
            sparseAscentRate.noteHKOwnsDepth()
        case .blend, .debug, .none:
            break
        }
        hasReceivedDepthData = true
        depthSampleReceivedThisDive = true
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 수락된 CM·HK 샘플은 물 접촉의 증거다 — 출수 onset을 닫는다.
        //   (마지막 문장이어야 한다: 첫 문장 `let now = Date()`는 SensorWarningScopeTests가 고정한다.)
        exitOnsetAt = nil
    }

    // 전체 화면 경고의 게시 상태를 정책의 overlay에 맞춘다(보간 틱마다).
    // 다이브가 아닐 때는 판정하지 않는다 — 물 밖에서는 수심이 오지 않는 것이 정상이다.
    private func refreshDepthAvailability() {
        guard isDiveActive else { return }
        if depthVerdict.overlay {
            setDepthAvailability(.unavailable(currentDepthUnavailableReason))
        } else {
            setDepthAvailability(.available)
        }
    }

    // 값이 바뀔 때만 게시한다 — 같은 값을 다시 대입해도 화면 전체가 다시 그려진다.
    // 다이브 중 전체 화면이 새로 서는 순간은 진단 스냅샷에 센다.
    private func setDepthAvailability(_ value: DepthAvailability) {
        guard depthAvailability != value else { return }
        if value.isUnavailable && isDiveActive { depthDiag.noteOverlayShown() }
        depthAvailability = value
    }

    private var handoffAnchorDepth: Double {
        max(lastValidDepth, internalDepth, depth, rawDepth)
    }

    // MARK: - Water Temperature Sensor (HealthKit)

    /// HealthKit waterTemperature 실시간 쿼리
    /// .underwaterDiving 워크아웃에서만 수온 데이터가 기록됨
    private func startWaterTemperatureSensor() {
        // v1.2 (2026-06 P0 개인정보): HealthKit 토글 OFF면 HK waterTemperature READ 쿼리 미시작.
        //   읽기 소스에서 직접 가드해 토글을 존중(다른 진입점 추가 시에도 안전). 수온은 비-안전 표시용.
        guard WatchSettingsManager.shared.settings.enableHealthKit else {
            diveLog("ℹ️ HealthKit 비활성 — HK 수온 센서 미시작")
            return
        }
        guard #available(watchOS 9.0, *) else { return }
        guard HKHealthStore.isHealthDataAvailable() else { return }
        guard let tempType = HKObjectType.quantityType(forIdentifier: .waterTemperature) else { return }

        // 기존 쿼리가 실행 중이면 먼저 정지
        if let existingQuery = temperatureQuery {
            healthStore.stop(existingQuery)
            temperatureQuery = nil
        }

        // v1.1.7 (2026-09, 실기기 전 감사): predicate/anchor가 nil이라 첫 콜백이 **HealthKit의 수온
        //   이력 전체**를 실어 왔고, processTemperatureSamples가 그중 가장 최신 것을 지금 수온으로
        //   채택했다 — 오늘 아침 8 °C 다이브의 값이 24 °C 물에서 '현재 수온'이 된다. 그러면
        //   저수온 알람이 즉시 발화하고 한 번만 울리는 래치가 소모돼, 진짜 저수온 경고는 그 다이브
        //   내내 다시 울리지 못한다(경고 누락 방향). 수심 리더가 쓰는 것과 같은 방어를 적용한다:
        //   날짜 predicate + anchor 유지 + 샘플 나이 검사.
        let recentOnly = HKQuery.predicateForSamples(
            withStart: Date().addingTimeInterval(-Self.maxTemperatureSampleAge),
            end: nil,
            options: []
        )
        let query = HKAnchoredObjectQuery(
            type: tempType,
            predicate: recentOnly,
            anchor: temperatureQueryAnchor,
            limit: HKObjectQueryNoLimit
        ) { [weak self] query, samples, deletedObjects, anchor, error in
            Task { @MainActor [weak self] in
                if let anchor { self?.temperatureQueryAnchor = anchor }
                self?.processTemperatureSamples(samples)
            }
        }

        query.updateHandler = { [weak self] query, samples, deletedObjects, anchor, error in
            Task { @MainActor [weak self] in
                if let anchor { self?.temperatureQueryAnchor = anchor }
                self?.processTemperatureSamples(samples)
            }
        }

        healthStore.execute(query)
        temperatureQuery = query
        diveLog("✅ Water temperature sensor query started")
    }

    private func processTemperatureSamples(_ samples: [HKSample]?) {
        guard let quantitySamples = samples as? [HKQuantitySample],
              !quantitySamples.isEmpty else { return }

        let tempUnit = HKUnit.degreeCelsius()
        let sorted = quantitySamples.sorted { $0.endDate < $1.endDate }

        guard let latest = sorted.last else { return }
        let tempValue = latest.quantity.doubleValue(for: tempUnit)

        // NaN/Infinity 방어 + 합리적 범위 검증 (-2~45°C)
        guard tempValue.isFinite, tempValue >= -2.0, tempValue <= 45.0 else {
            diveLog("⚠️ Invalid water temperature: \(tempValue)°C — ignored")
            return
        }

        // v1.1.7: 나이 검사 — predicate를 통과해도 경계에서 오래된 샘플이 올 수 있다.
        // v2.0.1 (감사 3라운드 F049): 채택은 '더 새로운가'(순서 가드) + 이전 다이브 차단용 나이 상한, 신선도는
        //   측정 시각 기준. 종전에는 순서 가드가 없어 늦게 도착한 HK 배치가 몇 초 전 CM 실측을 덮어썼고,
        //   채택 즉시 Date()로 찍어 나이를 지웠다. 또 main.async로 쓰기를 미뤄 연속 배치 두 개가 모두 가드를
        //   통과할 수 있었다 — 이 함수는 이미 @MainActor에서 불리므로 판정과 쓰기를 같은 흐름에서 끝낸다.
        let now = Date()
        switch WaterTemperatureSampleAdmission.decide(measuredAt: latest.endDate,
                                                      now: now,
                                                      lastAcceptedSampleTime: lastTemperatureUpdate,
                                                      maxSampleAge: Self.maxTemperatureSampleAge) {
        case .rejectTooOld:
            diveLog("⏭️ Stale HK water temperature (\(Int(now.timeIntervalSince(latest.endDate)))s old) — ignored")
        case .rejectNotNewer:
            diveLog("⏭️ HK water temperature not newer than the last accepted sample — ignored")
        case .accept(let sampleTime):
            applyAcceptedWaterTemperature(tempValue, sampleTime: sampleTime)
            diveLog("🌡️ Water temperature (HK): \(String(format: "%.1f", tempValue))°C, \(Int(now.timeIntervalSince(sampleTime)))s old")
        }
    }

    /// CMWaterSubmersionManager에서 수온 데이터를 직접 수신할 때 호출
    /// v2.0.1 (감사 3라운드 F049): HK 경로와 같은 채택 규칙을 거친다. CM 알림은 현재 `CMWaterTemperature.date`를
    ///   싣지 않아(WaterSubmersionManager) 수신 시각을 측정 시각으로 쓴다 — CM은 콜백 즉시 전달이라 차이가 작다.
    func updateTemperatureFromSubmersion(_ tempCelsius: Double, measuredAt: Date = Date()) {
        guard tempCelsius.isFinite, tempCelsius >= -2.0, tempCelsius <= 45.0 else { return }
        // v1.1.2 (2026-06 audit): @MainActor + Task{@MainActor} 호출부 → 중복 main.async 제거(동기 실행).
        guard case .accept(let sampleTime) = WaterTemperatureSampleAdmission.decide(
            measuredAt: measuredAt,
            now: Date(),
            lastAcceptedSampleTime: lastTemperatureUpdate,
            maxSampleAge: Self.maxTemperatureSampleAge
        ) else {
            diveLog("⏭️ CM water temperature not admitted (older than the last accepted sample)")
            return
        }
        applyAcceptedWaterTemperature(tempCelsius, sampleTime: sampleTime)
        diveLog("🌡️ Water temperature (CM): \(String(format: "%.1f", tempCelsius))°C")
    }

    /// v2.0.1 (감사 3라운드 F049): 채택된 수온 표본의 유일한 쓰기 지점 — 값과 측정 시각을 함께 갱신한다.
    private func applyAcceptedWaterTemperature(_ tempCelsius: Double, sampleTime: Date) {
        sensorWaterTemperature = tempCelsius
        lastTemperatureUpdate = sampleTime
        // v4.0.1: 차가운 물 적응형 필터링 — 5°C 이하에서 측정 노이즈 증가
        depthFilter.setWaterTemperature(tempCelsius)
    }

    // MARK: - Depth Interpolation (DepthFilter 기반)

    /// DepthFilter를 통해 수심 보간 (주기는 PowerPolicy에 의해 결정)
    /// Kalman Filter + Hysteresis + Surface Snap 파이프라인 적용
    private func startDepthInterpolation() {
        depthUpdateTimer?.invalidate()
        lastInterpolationTick = Date()
        let dt = interpolationInterval
        depthUpdateTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.processDepthTick(dt: dt)
            }
        }
    }

    /// 10Hz 수심 보간 틱 — Timer에서 호출
    /// 별도 메서드로 분리하여 Swift 컴파일러 type-check 부담 완화
    private func processDepthTick(dt: Double) {
            self.lastInterpolationTick = Date()

            // 디버그 모드: 외부에서 지정한 수심을 직접 사용
            // 센서/stale decay/DepthFilter를 완전히 우회 — debugDepth가 유일한 소스
            if self.debugModeActive {
                let dbgDepth = max(0, self.debugDepth)
                self.rawDepth = dbgDepth
                let rounded = (dbgDepth * 10).rounded() / 10
                self.depth = rounded
                self.internalDepth = dbgDepth
                self.bypassSnapDepth = dbgDepth  // v4.0.8 (S1): debug 모드에서도 일관성 유지
                // lastDepthUpdateTime 갱신: stale data decay가 디버그 수심을 0으로 만드는 것 방지
                self.lastDepthUpdateTime = Date()
                self.lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime
                return
            }

            self.refreshDepthAvailability()

            // Stale data 감지: 센서 데이터가 일정 시간 안 오면 마지막 유효 수심 유지
            // 마지막 유효 수심 유지 + SENSOR 경고 표시, 수면 감지는 CMWaterSubmersion에 위임
            // 30초 이상 센서 미수신 시에만 0으로 리셋 (앱 종료 후 재시작 등 비정상 상황)
            let timeSinceLastUpdate = Date().timeIntervalSince(self.lastDepthUpdateTime)
            var effectiveRaw = self.rawDepth

            // v2.8: 다이빙 중 센서 유실 시 last valid depth 유지 (0 강제 금지)
            // 문제: HK가 1회만 수신 후 중단 → 60초 후 depth=0 강제 → 16m에서 0m 표시 (위험)
            // 수정: 다이빙 중에는 절대 0으로 강제하지 않음, 센서 경고(sensorFreshness=lost)만 표시
            //       비다이빙은 30초 후 0으로 리셋 (기존 동작 유지)
            if !self.isDiveActive {
                let staleTimeout: TimeInterval = 30.0
                if timeSinceLastUpdate > staleTimeout && effectiveRaw > 0.0 {
                    effectiveRaw = 0.0
                }
            }
            // 다이빙 중: effectiveRaw = rawDepth 그대로 유지 (stale이어도 마지막 유효 수심 표시)
            // sensorFreshness가 .lost로 전환되어 UI에 "SENSOR" 경고 배지가 표시됨

            // ━━━ 0m / Near-Zero 드롭 보호 (다이빙 중 + 비다이빙 모두) ━━━
            // 문제: CM(≤6m)이 멈추고 HK가 배치로 지연 도착 → 센서 갭에서 rawDepth=0 또는
            //        HK가 near-zero(0.2~0.5m) 값을 배치로 보내 9m 다이빙 중 수심 급락
            // 해결: lastValidDepth 기반 동적 임계값으로 보호 — 깊을수록 보호 범위 확대
            //
            // 동적 near-zero 임계값:
            //   lastValidDepth ≤ 2m → 고정 0.3m (얕은 수심에서 과보호 방지)
            //   lastValidDepth > 2m → lastValidDepth × 0.15 (최소 0.5m)
            //   예: 9m 다이빙 → 임계값 1.35m, 20m → 3.0m → 센서 노이즈 완전 차단
            if self.lastValidDepth > 0.3 {
                let holdLimit = self.isDiveActive ? self.zeroDepthHoldTicks : self.preEntryHoldTicks

                // 동적 near-zero 임계값 계산
                // v2.9: 최대 0.8m로 캡핑 — 이전 최대 3.0m(20m 다이빙 시)는
                //   수면 복귀 후 1.4m 센서 잔류값을 유효로 인식하는 버그 유발
                //   0.8m 캡: 센서 갭 보호는 유지하면서 얕은 수심 인식 정확도 대폭 향상
                let nearZeroThreshold: Double
                if self.lastValidDepth <= 2.0 {
                    nearZeroThreshold = 0.3   // 얕은 수심: 보수적 (기존과 동일)
                } else {
                    // 깊은 수심: lastValidDepth의 10% (최소 0.5m, 최대 0.8m)
                    nearZeroThreshold = min(0.8, max(0.5, self.lastValidDepth * 0.10))
                }

                if effectiveRaw < nearZeroThreshold {
                    // near-zero 값 수신 — 카운터 증가, 유효 수심 유지
                    self.zeroDepthCounter += 1
                    if self.zeroDepthCounter < holdLimit {
                        // 홀드 기간 내 → 마지막 유효 수심 유지 (센서 갭으로 간주)
                        effectiveRaw = self.lastValidDepth
                    }
                    // holdLimit 이상 연속 near-zero → 실제 수면 복귀로 인정, effectiveRaw 통과
                } else {
                    // 유효 수심 수신 → 카운터 리셋, 유효 수심 갱신
                    self.zeroDepthCounter = 0
                    self.lastValidDepth = effectiveRaw
                }
            } else if effectiveRaw > 0.3 {
                // 유효 수심 최초 감지 → 추적 시작
                self.lastValidDepth = effectiveRaw
                self.zeroDepthCounter = 0
            }

            // 신선도 배지·로그용 상태. lost는 isUnavailable과 같은 판정이어야 한다 — 배지와 SENSOR LOST가 어긋나면 안 된다.
            if self.isUnavailable {
                self.sensorFreshness = .lost
            } else if timeSinceLastUpdate > 5.0 {
                self.sensorFreshness = .delayed(seconds: Int(timeSinceLastUpdate))
            } else {
                self.sensorFreshness = .live
            }
            // 진단 스냅샷: 다이브 중 통합 신선도 시계의 최대 나이와 SENSOR LOST에 들어간 횟수.
            self.depthDiag.noteDepthClock(age: self.timeSinceLastSensorUpdate, lost: self.sensorFreshness == .lost,
                                          diveActive: self.isDiveActive)

            // ━━━ EMA Pre-Filter: Auto-Zero 보정 후 적용 ━━━
            // 핵심: auto-zero 보정 전 raw(대기압 오프셋 포함)로 EMA를 초기화하면
            //       spike rejection이 보정값을 거부 → 수면에서 2m+ 고착 버그 발생
            // 해결: DepthFilter에서 auto-zero 보정된 값을 먼저 얻고, 그 값으로 EMA 적용

            // Step 0: DepthFilter로 auto-zero 보정된 수심 얻기 (1차 통과)
            // 이 단계에서 auto-zero, 밀도 보정, Kalman, surface snap 모두 적용됨
            let isNewSensorSample = self.acceptedDepthSampleSequence != self.processedDepthSampleSequence
            let sensorSampleDt: Double? = {
                guard isNewSensorSample else { return nil }
                guard self.lastProcessedDepthSampleTime != .distantPast else { return dt }
                return max(dt, self.latestAcceptedDepthSampleTime.timeIntervalSince(self.lastProcessedDepthSampleTime))
            }()
            let firstPassResult = self.depthFilter.update(
                rawDepth: effectiveRaw,
                dt: dt,
                rawHint: effectiveRaw,
                isNewSensorSample: isNewSensorSample,
                sensorSampleDt: sensorSampleDt
            )
            if isNewSensorSample {
                self.processedDepthSampleSequence = self.acceptedDepthSampleSequence
                self.lastProcessedDepthSampleTime = self.latestAcceptedDepthSampleTime
            }

            // auto-zero 안정화 전에는 EMA 비활성 — 보정 안 된 값으로 초기화 방지
            // auto-zero 안정화 후에만 EMA 초기화 + 적용
            let emaAlpha: Double
            var spikeRejected = false
            var currentStddev: Double = 0.0
            let preFilteredDepth: Double

            if !self.depthFilter.isAutoZeroStabilized {
                // auto-zero 안정화 전: EMA 바이패스, DepthFilter 결과 직접 사용
                emaAlpha = 0.0
                preFilteredDepth = effectiveRaw
                // ★ v1.1: auto-zero 전에도 0.5m 미만은 0m 표시
                self.depth = firstPassResult.display < 0.5 ? 0.0 : firstPassResult.display
                self.internalDepth = firstPassResult.internal_
                self.bypassSnapDepth = self.depthFilter.bypassSnapDepth  // v4.0.8 (S1): ceiling 알람용
            } else {
                // auto-zero 안정화 완료 — 보정된 수심 기반으로 EMA 적용
                // 보정된 수심 = DepthFilter의 internalDepth (Kalman 출력, auto-zero 적용 후)
                let correctedDepth = firstPassResult.internal_

                // Step 1: Spike Rejection (방향 비대칭) — v1.1.2 (2026-06 audit FILTER-LAT-001)
                //   CM(≤6m)→HK(예 13m) 전환 시 |13-5|=8m 점프 발생. 깊은 방향은 항상 보수적이므로
                //   '즉시' 수용해 데코/최대수심/상승률 과소표시를 막는다(아래 jump>thr 분기).
                //   얕은 방향의 급변(한 틱 >2m 상승=물리적 글리치)만 스파이크 후보로 maxConsecutiveSpikeRejects
                //   틱(=10틱/1s @10Hz) 동안 이전(더 깊은) 안정값 유지(과대표시=보수적) 후 force-accept.
                if self.emaInitialized && self.lastStableDepth > 0.3 {
                    let spikeThreshold = max(2.0, self.lastStableDepth * 0.50)
                    let jump = correctedDepth - self.lastStableDepth
                    if jump > spikeThreshold {
                        // v1.1.2 (2026-06 audit FILTER-LAT-001): 더 깊은 방향 점프는 '즉시' 수용.
                        //   6m CM→HK 전환의 정상적 +수심 점프(예 5m→13m)를 스파이크로 오인해 최대 1-2s
                        //   동결하면 internalDepth→calcDepth→데코/최대수심/상승률이 그 구간 과소표시(비보수적).
                        //   깊은 방향은 항상 보수적(과대표시=안전)이고, correctedDepth는 이미 Kalman 출력이라
                        //   단발 raw 노이즈는 여기 도달 전에 평활화됨 → 거부하지 않는다.
                        self.consecutiveSpikeRejectCount = 0
                        self.emaSmoothedDepth = correctedDepth
                        self.lastStableDepth = correctedDepth
                    } else if -jump > spikeThreshold {
                        // 얕은 방향의 급변(>임계, 한 틱에 >2m 상승=물리적으로 센서 글리치)만 스파이크 후보.
                        //   잠깐의 얕은 오독을 즉시 믿지 않고 이전(더 깊은) 안정값 유지(과대표시=보수적).
                        //   N틱 연속 지속 시 진짜 상승으로 판정해 강제 수용.
                        let tickAt = ProcessInfo.processInfo.systemUptime
                        if self.consecutiveSpikeRejectCount == 0 { self.spikeRejectStartedAt = tickAt }
                        self.consecutiveSpikeRejectCount += 1
                        if DepthSpikeHold.forcesAccept(rejectedTicks: self.consecutiveSpikeRejectCount,
                                                       heldSeconds: tickAt - self.spikeRejectStartedAt) {
                            self.consecutiveSpikeRejectCount = 0
                            self.emaSmoothedDepth = correctedDepth
                            self.lastStableDepth = correctedDepth
                        } else {
                            spikeRejected = true
                        }
                    } else {
                        self.consecutiveSpikeRejectCount = 0
                    }
                } else {
                    self.consecutiveSpikeRejectCount = 0
                }

                // Step 2: 3초 Stddev 안정도 체크
                // stddev > 0.8m → 고변동 환경 (파도, 서지, 보트 근접) → alpha 낮춰 안정성 강화
                self.recentDepthBuffer.append(correctedDepth)
                if self.recentDepthBuffer.count > self.stddevBufferSize {
                    self.recentDepthBuffer.removeFirst()
                }
                var isHighVariance = false
                if self.recentDepthBuffer.count >= 10 {
                    let mean = self.recentDepthBuffer.reduce(0, +) / Double(self.recentDepthBuffer.count)
                    let variance = self.recentDepthBuffer.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
                                   / Double(self.recentDepthBuffer.count)
                    currentStddev = sqrt(variance)
                    isHighVariance = currentStddev > 0.8
                }

                // Step 3: Dynamic Alpha 선택
                // v3.0: Apple Depth 앱 수준 반응성 — EMA를 거의 pass-through로 축소
                //   이전: α 0.25~0.50 → 100-200ms 추가 지연 (DepthFilter Kalman 이후 이중 스무딩)
                //   현재: α 0.60~0.85 → 잔류 지터만 억제, 지연 거의 없음 (<50ms)
                //   Kalman이 이미 충분히 평활화하므로 EMA는 스파이크 후처리 역할만 유지
                // v4.0.2 (Apr 28): 사용자 보고 "수심 반응 늦음" → α 추가 상승 (이중 스무딩 거의 제거)
                //   spike rejection 로직은 유지 → 안전성 보장. EMA는 spike 후처리 역할만 수행.
                if isHighVariance {
                    emaAlpha = 0.75       // 고변동 환경 → 살짝 부드럽게 (이전 0.60 → 0.75)
                } else if correctedDepth < 3.0 {
                    emaAlpha = 0.90       // 얕은 수심 → 거의 pass-through (이전 0.75 → 0.90, -50ms)
                } else if self.depthFilter.depthRate < 0 {
                    emaAlpha = 0.92       // 상승 중 → near pass-through (이전 0.85 → 0.92, 안전 critical)
                } else if self.depthFilter.depthRate > 0.5 {
                    emaAlpha = 0.92       // 빠른 하강 → near pass-through (수심 즉시 추적)
                } else {
                    emaAlpha = 0.90       // 기본 정상 → 거의 pass-through (이전 0.75 → 0.90)
                }

                // Step 4: EMA 적용 (보정된 수심 기반)
                if !self.emaInitialized {
                    // 첫 보정된 유효 값 → 직접 초기화
                    self.emaSmoothedDepth = correctedDepth
                    self.lastStableDepth = correctedDepth
                    self.emaInitialized = true
                } else if !spikeRejected {
                    // 정상 값 → EMA 스무딩 + 안정 수심 갱신
                    self.emaSmoothedDepth = emaAlpha * correctedDepth + (1.0 - emaAlpha) * self.emaSmoothedDepth
                    self.lastStableDepth = correctedDepth
                }
                // 스파이크 거부 시 emaSmoothedDepth는 이전 값 유지
                preFilteredDepth = max(0.0, self.emaSmoothedDepth)

                // Step 5: EMA 스무딩된 값으로 최종 display/internal 설정
                // display: 0.1m 단위 반올림
                // v3.0: 0.15→0.05 — Apple Depth 앱과 동일한 5cm 정밀 스냅
                //        5cm 이하만 0.0으로 스냅, 5cm+ 즉시 표시
                //        (DepthFilter.surfaceSnapThreshold = 0.05와 일치)
                if preFilteredDepth < 0.05 {
                    self.depth = 0.0
                } else {
                    self.depth = (preFilteredDepth * 10).rounded() / 10
                }
                self.internalDepth = preFilteredDepth
                self.bypassSnapDepth = self.depthFilter.bypassSnapDepth  // v4.0.8 (S1): ceiling 알람용
            }

            // ━━━ CSV 디버그 로그 (활성 시에만) ━━━
            #if os(watchOS)
            if DiveDebugLogger.shared.isLogging {
                let cmAge = Date().timeIntervalSince(self.lastCMDepthTime)
                let hkAge = Date().timeIntervalSince(self.lastHKDepthTime)
                let freshStr: String
                switch self.sensorFreshness {
                case .live: freshStr = "live"
                case .delayed(let s): freshStr = "delay\(s)"
                case .lost: freshStr = "lost"
                }
                DiveDebugLogger.shared.log(
                    cmDepth: cmAge < 3.0 ? self.latestCMDepth : nil,
                    hkDepth: hkAge < self.hkLiveSampleMaxAge ? self.latestHKDepth : nil,
                    rawDepth: self.rawDepth,
                    effectiveRaw: effectiveRaw,
                    kalmanOut: self.depthFilter.internalDepth,
                    displayDepth: self.depth,
                    internalDepth: self.internalDepth,
                    isDiveActive: self.isDiveActive,
                    zeroCounter: self.zeroDepthCounter,
                    lastValidDepth: self.lastValidDepth,
                    sensorFreshness: freshStr,
                    depthRate: self.depthFilter.depthRate,
                    depthSource: self.currentDepthSource.rawValue,
                    emaSmoothed: preFilteredDepth,
                    emaAlpha: emaAlpha,
                    spikeRejected: spikeRejected,
                    stddev3s: currentStddev
                )
            }
            #endif

            // Auto-zero 안정화 완료 로그 (1회만)
            if !self.hasLoggedAutoZero && self.depthFilter.isAutoZeroStabilized {
                self.hasLoggedAutoZero = true
                let offset = self.depthFilter.currentSurfaceOffset
                diveLog("🎯 Surface auto-zero stabilized: offset = \(String(format: "%.3f", offset))m, corrected depth = \(String(format: "%.2f", self.depth))m")
            }
    }

    /// 디버그용: 수심 오버라이드 활성화/비활성화
    func setDebugMode(_ active: Bool) {
        debugModeActive = active
        // 디버그 수심은 수락 경로를 지나지 않는다 — 실센서의 측정 쌍 속도를 들고 가면 디버그 수심 위에 낡은 속도가 남는다.
        sparseAscentRate.reset()
        if active {
            currentDepthSource = .debug
            depthAvailability = .available
            sensorReadiness = .debugOnly
        } else {
            // 디버그 해제 시 수심 리셋
            debugDepth = 0.0
            rawDepth = 0.0
            depth = 0.0
            internalDepth = 0.0
            bypassSnapDepth = 0.0
            depthFilter.reset()
            currentDepthSource = .none
            // EMA 상태도 리셋
            emaSmoothedDepth = 0.0
            emaInitialized = false
            lastStableDepth = 0.0
            consecutiveSpikeRejectCount = 0
            recentDepthBuffer.removeAll()
            // v4.0.7 (May 11): sensorReadiness 복원 — 권한 재검증 즉시 트리거
            // 이전: .permissionPending으로만 설정 → 다음 외부 호출까지 readiness 미갱신
            // 수정: requestPermissions 자동 호출로 즉시 readiness 갱신 (디버그 OFF → 실센서 즉시 복귀)
            if isUsingRealSensors {
                sensorReadiness = .permissionPending
                requestPermissions { _ in
                    // 권한 결과는 내부적으로 sensorReadiness를 갱신함
                    // 콜백 결과는 별도 처리 불필요 (UI는 @Published 변경으로 자동 반응)
                }
            } else {
                sensorReadiness = .unsupported
            }
        }
        diveLog(active ? "🔧 Debug mode ON" : "🔧 Debug mode OFF")
    }

    /// 디버그용: 수심 설정
    func setDebugDepth(_ meters: Double) {
        guard debugModeActive else { return }
        debugDepth = max(0, meters)
    }
    
    /// 심박수 HK 쿼리 시작 (워크아웃 세션 없이도 동작)
    /// onAppear에서 권한 획득 후 직접 호출 가능
    func startHeartRateSensor() {
        // HealthKit 비활성 시 HR 쿼리 미시작(개인정보 신뢰).
        guard WatchSettingsManager.shared.settings.enableHealthKit else {
            diveLog("ℹ️ HealthKit 비활성 — 심박수 센서 미시작")
            return
        }
        guard canStartAuthorizedSensorMonitoring else {
            diveError("Heart rate sensor start blocked — readiness=\(sensorReadiness.rawValue)")
            return
        }

        guard HKHealthStore.isHealthDataAvailable() else { return }

        guard let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }

        // 기존 쿼리가 실행 중이면 먼저 정지 (쿼리 누수 방지)
        if let existingQuery = heartRateQuery {
            healthStore.stop(existingQuery)
            heartRateQuery = nil
        }

        // 실시간 심박수를 받기 위해 최근 데이터만 쿼리
        let datePredicate = HKQuery.predicateForSamples(
            withStart: Date().addingTimeInterval(-10),
            end: nil,
            options: .strictStartDate
        )
        
        let query = HKAnchoredObjectQuery(
            type: heartRateType,
            predicate: datePredicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] query, samples, deletedObjects, anchor, error in
            Task { @MainActor [weak self] in
                self?.processHeartRateSamples(samples)
            }
        }

        query.updateHandler = { [weak self] query, samples, deletedObjects, anchor, error in
            Task { @MainActor [weak self] in
                self?.processHeartRateSamples(samples)
            }
        }
        
        healthStore.execute(query)
        heartRateQuery = query
        
        diveLog("✅ Heart rate sensor query started")
    }
    
    private func processHeartRateSamples(_ samples: [HKSample]?) {
        guard let samples = samples as? [HKQuantitySample],
              !samples.isEmpty else { return }

        // 타임스탬프 기준 최신 샘플 선택 (HealthKit이 배치로 전달할 수 있음)
        let sorted = samples.sorted { $0.endDate < $1.endDate }
        guard let latest = sorted.last else { return }

        let heartRateUnit = HKUnit.count().unitDivided(by: .minute())
        let bpm = latest.quantity.doubleValue(for: heartRateUnit)

        // NaN/Inf 및 비정상 범위 검증 (생리학적 범위: 20~250 BPM)
        guard bpm.isFinite, bpm >= 20, bpm <= 250 else {
            diveLog("⚠️ Invalid heart rate value: \(bpm) — ignored")
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.heartRate = Int(bpm)
            self?.hasRealHeartRate = true
            self?.lastHeartRateTime = Date()
            diveLog("💓 Heart rate updated: \(Int(bpm)) BPM (real)")
        }
    }
    
    // MARK: - Simulation
    
    private func startSimulation() {
        diveLog("🎮 Starting simulation mode")
        
        // 시뮬레이션 타이머 (1초마다 업데이트)
        simulationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard self != nil else { return }
            // 외부에서 updateSimulationState()를 호출하여 업데이트
            // 여기서는 기본값만 유지
        }
        
        // 초기값 설정
        self.depth = 0.0
        self.heartRate = 65
    }
    
    private func stopSimulation() {
        simulationTimer?.invalidate()
        simulationTimer = nil
    }
}
