//
//  DiveViewModel.swift
//  DiveComputer
//
//  DiveMainView의 비-UI 상태를 관리하는 ViewModel
//
//  v2.0: DiveCoordinator, DiveStateEngine, PresentationThrottle 추가
//  기존 @Published 프로퍼티는 DiveMainView 리팩토링 완료까지 유지
//  DiveMainView는 @StateObject vm을 통해 접근
//

import SwiftUI
import Combine

#if os(watchOS)
import WatchKit
import WatchConnectivity

/// P1-1 (2026-07 검증 리뷰): 다이브 종료 확인창 출처 — manual만 비자동(60초 만료·수심 자동
/// 닫기 없음), 자동 출처(surfacing/stuckShallow)와 레거시 더블탭을 명시 구분한다.
/// v2.0.1 (오너 결정 2026-09-13 자동 종료): `waterExit`(출수 확인창) 삭제. 출수는 이제 확인창이 아니라
///   ScubaSurfaceEndPolicy가 판정한다((A) 워터락 해제 / (B) 물 밖 2분). 그 창은 손목이 물에 들락날락할
///   때마다 새로 열리며 .notification과 60초 카운트다운을 반복했고, 거짓 '수심 없음' 오버레이를 가리는
///   유일한 수단이었다. 남은 surfacing/stuckShallow 창은 CM 증거가 없을 때의 대체 경로다.
enum DiveEndPromptSource: String {
    case manual = "manual-button"
    case surfacing = "surfacing"
    case stuckShallow = "stuck-shallow"
    case legacyDoubleTap = "double-tap"

    /// 자동 출처 여부 — 60초 무응답 만료·재하강 자동 닫기 경로가 적용되는 창.
    var isAuto: Bool { self != .manual }
}

@MainActor
final class DiveViewModel: ObservableObject {

    // MARK: - Layer 1: Raw Sensor

    let sensorManager = DiveSensorManager()

    // MARK: - Layer 2: Fused Computation (v2.0)

    let coordinator = DiveCoordinator()
    var stateEngine: DiveStateEngine { coordinator.stateEngine }

    // MARK: - Layer 3: Presentation (v2.0)

    var presentation: PresentationThrottle { coordinator.presentation }

    // MARK: - Managers

    let powerPolicy = PowerPolicyManager()
    let temperatureEstimator = WaterTemperatureEstimator()
    let diveLocationManager = DiveLocationManager()
    let sampleBuffer = DiveSampleBuffer()
    let routeEstimator = RouteEstimator()

    // MARK: - Session Controller (워터락/워크아웃 중앙 제어)
    let sessionController = DiveSessionController()

    // MARK: - Core Engine (감압/안전 계산 코디네이터)
    /// v2.0: coordinator.coreEngine으로도 접근 가능
    var coreEngine: DiveCoreEngine { coordinator.coreEngine }

    // 하위 호환: 기존 코드에서 직접 참조하던 엔진들
    var decoEngine: DecoEngine { coreEngine.decoEngine }
    var alarmEngine: AlarmEngine { coreEngine.alarmEngine }
    var ndlStabilizer: NDLStabilizer { coreEngine.ndlStabilizer }
    let realTimeAnalyzer = RealTimeAnalyzer()
    let connectivity = WatchConnectivityManager.shared

    // MARK: - Dive Core State

    @Published var isDiving: Bool = false
    @Published var diveSeconds: Int = 0
    @Published var surfaceSeconds: Int = 0
    @Published var submergedSeconds: Int = 0

    // Ready Mode
    // v1.2 (2026-06 정밀): Ready/armed 상태를 WatchSettingsManager에 미러(ready-mode-settings-guard).
    //   isReadyMode 전이가 enter/cancel/diving-진입 등 여러 경로에 흩어져 있어, 단일 didSet 퍼널로
    //   모두 포착해 armed 중 아이폰 설정/탱크 push 덮어쓰기를 차단. (DiveViewModel은 @MainActor)
    @Published var isReadyMode: Bool = false {
        didSet {
            WatchSettingsManager.shared.setReadyActive(isReadyMode)
        }
    }
    @Published var readyModeStartTime: Date? = nil
    @Published var readyModeElapsedSeconds: Int = 0
    @Published var readyModeDepthSustainSeconds: Int = 0
    /// v1.1.5 (2026-07): Ready 중 시스템 워터락이 '실제로 걸렸음'을 관측했는지 — Crown 해제 감지의 arm 플래그.
    ///   true인 상태에서 OS 워터락이 풀리면(사용자가 크라운을 길게 누름) Ready를 끝낸다.
    ///   시뮬레이터/디버그 모드에선 시스템 워터락이 없어 절대 arm되지 않음(동작 불변).
    /// v2.1 (2026-09-25, 오너 실기기 보고): readyWaterLockEngaged → readyWaterLockSeen. 판정은
    ///   UnderwaterAutoMount.readyUnlock, 입력은 **OS 레벨**(osWaterLockActive)이다 — 종전 감시는 앱 플래그를 읽었다.
    ///   @Published가 아니고 영속하지 않는다(재실행 시 false → 유령 엣지 없음).
    var readyWaterLockSeen: Bool = false
    /// v2.1.1 (2026-09-25, 리뷰 반영): 이번 Ready를 물속 마운트가 켰는가 — 그 Ready는 물 접촉 중의 해제·취소로 끝나지 않는다
    ///   (UnderwaterAutoMount.holdsReadyInWater). @Published 아님, 영속 안 함.
    var readyArmedUnderwater: Bool = false
    /// v2.1.2 (2026-09-26, 오너 실기기 보고 '해제해도 다시 잠긴다'): 착용자가 OS 워터락을 풀었는가(잠김→풀림 엣지 래치).
    ///   true면 물속 근거 없이 언더워터 런타임 세션을 다시 시작하지 않는다 — 시작이 워터락을 자동으로 켜기 때문이다
    ///   (RuntimeSessionStartPolicy). 다시 잠기면, 그리고 Ready·다이빙·프리다이브 시작·종료 때 false. @Published 아님, 영속 안 함.
    var waterLockReleasedByWearer: Bool = false
    /// 직전에 관측한 OS 워터락(nil = 아직 관측 전). 래치의 엣지 판정용.
    var lastObservedOSWaterLock: Bool? = nil

    // Depth tracking
    @Published var lastDepth: Double = 0.0
    @Published var ascentRate: Double = 0.0
    @Published var ascentRateRaw: Double = 0.0
    @Published var ascentOK: Bool = true
    @Published var maxDepthRaw: Double = 0.0

    // Average depth
    @Published var depthSampleSum: Double = 0.0
    @Published var depthSampleCount: Int = 0
    @Published var avgDepth: Double = 0.0

    // Safety
    @Published var maxDepthLimit: Double = 40.0
    @Published var depthLimitWarning: Bool = false
    @Published var safetyStopRequired: Bool = false
    @Published var safetyStopSeconds: Int = 0
    @Published var safetyStopDepth: Double = DiveThresholds.safetyStopNominalDepth
    @Published var safetyStopCompleted: Bool = false
    @Published var showSafetyStopCompleteBanner: Bool = false
    @Published var surfaceIntervalSeconds: Int = 0
    @Published var lastDiveEndTime: Date? = nil
    @Published var recommendedSurfaceInterval: Int = 3600

    // GPS
    @Published var entryCoordinate: DiveCoordinate? = nil
    @Published var exitCoordinate: DiveCoordinate? = nil

    // Temperature
    @Published var tempSamples: [Double] = []
    @Published var minTemp: Double = 99.0
    @Published var maxTemp: Double = -99.0
    /// v2.0.1 (감사 3라운드): 로그 수온에 마지막으로 적립한 센서 표본의 시각 — 같은 표본을 두 번 쌓지 않는다.
    ///   화면에 그리지 않으므로 @Published가 아니다.
    var lastAccumulatedTemperatureSampleAt: Date = .distantPast

    // No-fly
    @Published var noFlyUntil: Date? = nil
    @Published var noFlyRemainingSeconds: Int = 0
    @Published var isRepetitiveDive: Bool = false

    // Deco violation
    @Published var decoViolationRemainingSeconds: Int = 0
    @Published var showDecoViolationAlert: Bool = false

    // Battery
    @Published var batteryLevel: Float = 1.0

    // Decompression (Bühlmann)
    @Published var gfLow: Double = 0.70
    @Published var gfHigh: Double = 0.85
    @Published var maxDepth: Double = 0.0
    @Published var tissuesPN2: [Double] = Array(repeating: 0.7405, count: 16)
    /// v1.1.7 (2026-09 감사 P1): 래치된 GF-Low 앵커(첫 정지 수심, m). 0 = 미래치.
    ///   DecoEngine이 무상태이므로 조직 분압과 마찬가지로 여기서 소유하고 매 틱 되돌려준다.
    ///   다이빙 시작 시 0으로 리셋되고, 감압 의무가 해소되면 엔진이 0을 반환해 자연 해제된다.
    @Published var gfAnchorDepthM: Double = 0
    @Published var ceiling: Double = 0.0
    @Published var ndl: Int = 99
    @Published var ndlModelHistory: [Int] = []
    @Published var ndlEverFinite: Bool = false
    @Published var displayedNDL: Int = 99
    @Published var decoRequired: Bool = false
    // v1.1.6: 이번 다이브에 감압 의무가 한 번이라도 있었는지 래치(표면 도달 시 decoRequired가 자동 해제돼도 유지).
    //   완료된 감압 다이브가 무감압으로 과소 기록되어 비행금지 시간(24h→12/18h)이 짧아지던 문제 수정용.
    @Published var decoWasRequiredThisDive: Bool = false
    // 이번 다이브에 수심을 잃은 누적 시간(초, 영속하지 않는다)과 지금 이어지는 한 번의 상실 시간, 그 결과 래치.
    //   누적에는 30 s 이상 이어진 상실만 통째로 들어간다(DecoReadingsValidity.advanced). 틱에서 세고, 다이브가 재개될 때
    //   센서 상실 hold와 앱이 죽어 있던 구간을 더한다. 래치가 서면 NDL·TTS는 다이브 끝까지 '--'다. 영속본은 DiveSessionStore.decoReadingsInvalid.
    var depthLossSecondsThisDive: Double = 0
    var depthLossEpisodeSecondsThisDive: Double = 0
    @Published var decoReadingsInvalidThisDive: Bool = false
    // v1.1.6: 직전 스쿠버 다이브의 지연 finalize 클로저 — 재잠수 직전 즉시 flush해 로그 유실 방지(비영속, 관찰 불필요).
    var pendingScubaFinalize: (() -> Void)? = nil
    // v1.1.x: 예상 잔여 가스(GTR) 추정 — 실시간 잔압계 없음. 개인화 SAC 기반 누적 소비량(L).
    //   다이브 시작 시 리셋. lastGasDiveSeconds 델타로 소비를 누적(diveSeconds 갭보정과 정합). gasBaseline은 시작 시 1회 로드.
    @Published var estimatedGasUsedLiters: Double = 0
    var lastGasDiveSeconds: Int = 0
    /// v2.0.1 (감사 3라운드 F052): 가스 추정 전용 심박 래치 — 틱에서 쓰이고 아무 화면도 직접 그리지 않으므로 @Published가 아니다.
    var gasHeartRateLatch = GasEstimator.HeartRateLatch()
    var gasBaseline: PersonalBaseline = PersonalBaseline()
    /// v2.2 (lane B): 이번 다이브의 산소 노출(CNS%·OTU). DiveCoreEngine이 매 틱 적산해 돌려주고 여기서 소유한다
    ///   (GF 앵커와 같은 왕복). nil = 추적하지 않음 — 다이브 시작·수중 재개에서 장부로부터 시작한다.
    ///   가스·탱크 페이지(page 4)가 읽으므로 @Published다(같은 틱에 diveSeconds도 바뀌어 body 평가 횟수는 늘지 않는다).
    @Published var oxygenExposure: OxygenExposureState? = nil
    /// 위 값이 적산된 diveSeconds — 가스의 lastGasDiveSeconds와 같은 델타 규칙(갭 보정과 자동 정합).
    var lastO2ExposureDiveSeconds: Int = 0
    /// 다이브 사이 산소 노출 장부(잔류 CNS·24 h OTU)의 메모리 사본 — 원본은 DiveSessionStore.oxygenExposureLedger.
    ///   화면은 틱마다 다시 그려지므로 @Published가 아니다(수면에서 잔류 CNS 표시가 이 값을 읽는다).
    var oxygenLedger: OxygenExposureLedger = DiveSessionStore.oxygenExposureLedger
    @Published var decoStopMinutes: Int = 0
    @Published var firstStopDepth: Double = 0.0       // 첫 감압 정지 수심 (m)
    @Published var firstStopMinutes: Int = 0          // 첫 감압 정지 필요 시간 (분)
    @Published var decoSchedule: [DecoStopInfo] = []  // 전체 감압 스케줄 (가장 깊은 → 3m)
    @Published var decoStopRemainingSeconds: Int = 0  // 현재 정지에서 남은 시간 (초, 사용자가 정지 수심에 있을 때 카운트다운)
    @Published var decoStopActive: Bool = false       // 사용자가 정지 수심에 있는지 여부
    // v1.1.4 (2026-06, 안전): 직전 tick의 firstStopMinutes — 엔진이 정지시간을 '늘린' 순간을 감지해
    //   카운트다운을 위로 재동기화(과소표시 방지)하기 위함. 정지 중 깊게 홀드 등으로 의무가 커질 때 사용.
    var previousFirstStopMinutes: Int = 0
    @Published var predictedNDL3min: Int = 99
    // v1.1.4 (2026-07, 실사용 감사 HIGH): CM 물 접촉 상태(WaterSubmersionDidBegin~End 사이 true).
    //   Ready 모드 5분 타임아웃이 수몰 상태를 무시하고 해제(입수 대기 중 자동시작 기계 언마운트)되지
    //   않도록, tick1s의 타임아웃 판정이 이 플래그를 읽어 물 접촉 중엔 해제를 보류한다.
    /// v1.1.5 (2026-07, 외부 리뷰 P1): Bool → 3-상태. .unknown(이벤트 미수신 — 권한 거부/미지원/재실행
    ///   직후/누락)과 .confirmedExited(DidEnd 실관측)를 구분해, '증거 부재'가 자동 종료 근거로 오용되지
    ///   않게 한다. DidBegin → .submerged, DidEnd → .confirmedExited. 리셋 없음(기기 상태 추적).
    var waterContactEvidence: WaterContactEvidence = .unknown

    /// v2.0.1 (감사 P2 ×2): 위 증거를 **관측한 시각**.
    ///
    ///   종전에는 값만 있고 시각이 없었다. 선언 주석의 '리셋 없음(기기 상태 추적)'은 의도였지만,
    ///   읽는 쪽 다섯 군데는 이 값을 '지금 상태'로 썼다. 대입은 CM 알림 두 곳뿐이고 CM은 **상태가
    ///   바뀔 때만** 게시하므로, CM이 침묵하면 마지막 값이 다음 다이브까지 그대로 따라간다.
    ///   여기서 결함 둘이 나왔다:
    ///     · S3′(DiveTickPlanner): 1차 다이브 출수의 .confirmedExited가 남아, 2차 다이브 28 m에서
    ///       HK writer가 죽어도 SENSOR LOST critical이 아니라 무표시 caution으로 강등됐다.
    ///     · 프리다이브 idle: DidEnd가 오지 않아 .submerged로 고정되면 30분 자동 종료가 매번 보류돼,
    ///       워크아웃·Extended Runtime·보간 타이머가 배터리가 닳을 때까지 돌았다.
    ///
    ///   원칙은 DiveTickPlanner의 '증거 부재는 근거가 아니다'와 같다 — 낡은 증거도 근거가 아니다.
    var waterContactEvidenceAt: Date = .distantPast

    /// 물 접촉 증거가 아직 '지금'을 말한다고 볼 수 있는가.
    ///   완화(경고 약화·자동 종료 보류) 쪽으로만 쓴다 — 신선하지 않으면 보수적으로 판단한다.
    func waterContactEvidenceIsFresh(within seconds: TimeInterval = 60) -> Bool {
        Date().timeIntervalSince(waterContactEvidenceAt) <= seconds
    }

    /// v2.0 (오너 결정): 이번 다이브에서 액션 버튼으로 찍은 지점들. 다이브 시작 시 비운다.
    ///   @Published가 아니다 — 어떤 body도 이 배열을 읽지 않으므로 게시하면 1Hz 뷰 무효화만 늘어난다.
    var diveMarkers: [DiveMarker] = []
    // v1.1.4 (2026-07, 실사용 감사): 이번 다이브 종료 시 saveDiveLogLocally가 저장한 canonical record id.
    //   sendDiveLogToiPhone이 lastDive-date 휴리스틱 대신 이 값을 우선 사용 — SwiftData 일시 저장 실패 시
    //   한 다이브가 두 UUID(전송본 A / 저장본 B)로 갈라져 iPhone 근접-dedup이 route/출수GPS 사본을
    //   영구 드롭하던 문제 방지. 사용 후 nil로 소거(교차 다이브 오염 방지).
    var lastSavedDiveRecordID: UUID? = nil
    // v1.1.4 (2026-07, 리뷰 P1): 다이브 시작 시점의 탱크/GF 스냅샷 — 로그 저장/전송의 단일 진실.
    //   endDive는 setDivingActive(false)로 pendingSettings/pendingTankConfig를 '로그 저장보다 먼저'
    //   적용하므로, 저장 시점에 현재 tankConfig/GF를 다시 읽으면 방금 끝난 다이브 로그에 '다음 다이브용'
    //   Nitrox/GF/압력이 섞인다. performDiveStartInitialization(pendingTankConfig 적용 직후)에서 확정
    //   기록하고, 저장 경로는 이 스냅샷을 우선 사용한다(nil=수중 재부팅 후 새 프로세스 → 영속값 폴백,
    //   pending 큐 덕에 다이브 중 영속값 불변이라 동일 결과).
    var diveTankConfigSnapshot: TankConfig? = nil
    var diveGfLowSnapshot: Double? = nil
    var diveGfHighSnapshot: Double? = nil
    // v1.1.4 (2026-07, 리뷰 P1 후속): diveMode도 시작 스냅샷 — endDive의 pending 전체 적용이
    //   저장 전에 diveMode를 바꾸면 방금 끝난 다이브 로그의 모드가 어긋나던 것 방지.
    var diveModeSnapshot: DiveMode? = nil
    // 2.2 (lane timezone, 오너 결정 §8): 다이브 시작 시의 시간대 — 로그의 표시용 현지 시각의 근거.
    //   performDiveStartInitialization이 기록하고(DiveSessionStore.diveStartTimeZone에도 영속), 수중 재부팅 복구는
    //   restorePersistedDiveState가 영속값으로 되살린다. 저장 경로는 이 값을 우선한다.
    var diveTimeZoneSnapshot: DiveTimeZoneStamp? = nil
    // v1.1.4 (2026-07, 델타 감사 HIGH): 다이브 세션 세대 — endDive의 지연 finalize(HK 콜백/10s 폴백)가
    //   그 사이 시작된 '새' 다이브(postDive→diving 재잠수 경로)의 상태를 저장/정리로 클로버하지 않도록,
    //   finalize 클로저가 캡처한 세대와 현재 세대가 다르면 전체를 스킵한다(재잠수=같은 물리 세션 계속).
    var diveSessionGeneration: Int = 0

    // Dive Session Stats
    @Published var freeDiveCount: Int = 0
    @Published var lastDiveDepth: Double = 0.0
    @Published var lastDiveTime: Int = 0
    @Published var bestDiveDepth: Double = 0.0
    @Published var bestDiveTime: Int = 0
    @Published var totalBottomTime: Int = 0
    @Published var surfaceIntervalStart: Date? = nil
    @Published var currentDiveHRMin: Int = 999
    @Published var currentDiveHRMax: Int = 0
    @Published var lastDiveHRMin: Int = 0
    @Published var lastDiveHRMax: Int = 0

    // Alarm state
    @Published var alarmBanner: AlarmBannerState = .idle
    @Published var alarmEngineActiveAlarms: [ActiveAlarm] = []

    // AI Risk
    @Published var riskIndex: Int = 0
    @Published var riskLevel: RiskLevel = .low
    @Published var displayedRiskIndex: Int = 0
    @Published var riskIndexHistory: [Int] = []
    @Published var stressDetected: Bool = false
    @Published var riskComponents = RiskComponents()

    // Display data snapshot
    @Published var displayData = DiveDisplayData()

    // Safety stop overlay (깜빡임 방지)
    @Published var showSafetyStopOverlay: Bool = false
    @Published var safetyStopOnDelayCount: Int = 0
    @Published var safetyStopPauseTime: Date? = nil

    // Dive end confirmation
    @Published var showDiveEndConfirmation: Bool = false
    @Published var diveEndConfirmCountdown: Int = 60
    @Published var diveEndConfirmed: Bool = false
    /// P1-1 (2026-07 검증 리뷰): 확인창 출처 상태 머신 — String source + Bool 2개를 단일 enum으로 교체.
    ///   해제 조건(일반: 재하강 / stuck: 엔진 카운터 리셋 관측 / manual: 수심 조건 자동 닫기 없음),
    ///   60초 만료 경로(자동 출처만), 최종 DiveEndReason 매핑의 단일 소스.
    var diveEndPromptSource: DiveEndPromptSource? = nil

    /// 이번 다이빙 세션에서 실제 입수(수심 > 1.2m) 이력 존재 여부
    @Published var hasSubmergedThisDive: Bool = false

    // Haptic cooldowns
    @Published var depthAlarmFired: Bool = false
    @Published var timeAlarmFired: Bool = false
    @Published var tempAlarmFired: Bool = false

    // Background / AOD
    @Published var lastTickTime: Date = Date()
    @Published var backgroundEntryTime: Date? = nil
    @Published var isInBackground: Bool = false
    @Published var lowPowerMode: Bool = false

    // Logging
    @Published var log: [LogEntry] = [LogEntry("App launched")]

    // Runtime session
    #if os(watchOS)
    @Published var runtimeSession: WKExtendedRuntimeSession? = nil
    @Published var runtimeSessionDelegate: DiveRuntimeSessionDelegate? = nil
    /// v1.2 (2026-06 실사용 잔여): Ready Mode 런타임 세션 재시작 백오프 상태 —
    ///   비의도 invalidation(.resignedFrontmost/.suppressedBySystem) 시 무지연 재생성 타이트 루프 방지.
    ///   UI 비표시 내부 상태라 @Published 불필요. 다이빙/프리다이브 재시작 경로에는 비접촉(Ready 전용).
    var readyRuntimeRestartLastAttemptAt: Date = .distantPast
    var readyRuntimeRestartWindowStartedAt: Date = .distantPast
    var readyRuntimeRestartAttemptsInWindow: Int = 0
    #endif

    // MARK: - Computed (센서 바로가기)

    /// ★ depth는 sensorManager에서 10Hz로 자동 전파 (init에서 Combine 구독)
    /// 이전: computed property → SwiftUI가 변경 감지 못함 → 1Hz tick에서만 갱신 (뚝뚝 끊김)
    /// v2.0: @Published + 5Hz 전파 → 부드러운 실시간 수심 표시
    /// v3.0: 5Hz → 10Hz — Apple Depth 앱과 동일한 100ms 갱신 주기, 지연 50% 감소
    /// v1.1.7 (2026-09 성능): 10Hz 수심 3종을 LiveDepthStream으로 이관.
    ///   여기에 @Published로 두면 100ms마다 DiveViewModel의 objectWillChange가 발화해
    ///   이 객체를 @StateObject로 관찰하는 DiveMainView의 body가 통째로 재평가된다(실측 6회/초).
    ///   `let`(관찰 아님)으로 소유만 하므로 스트림 쓰기는 DiveMainView를 무효화하지 않는다.
    ///   10Hz 갱신이 필요한 화면은 이 객체를 직접 @ObservedObject로 관찰한다.
    let liveDepthStream = LiveDepthStream()

    // MARK: - 1Hz 틱 조율 상태 (v1.1.7 구조 정리)
    //
    // tick1s가 소유하던 @State를 여기로 옮겼다. 전부 화면에 렌더되지 않는 조율/스로틀 상태라
    // **@Published가 아니다** — @Published로 두면 매 틱 objectWillChange가 발화해
    // DiveMainView body가 재평가된다(10Hz 수심 스트림에서 실측했던 것과 같은 비용).
    // vm의 수명은 DiveMainView의 @StateObject라 뷰와 같으므로 @State에서 옮겨도 수명은 불변이다.
    var decoGeneration: Int = 0
    var decoTasksInFlight: Int = 0
    var lastTissueAdvanceTime: Date = Date()
    var pendingLoadDepthMax: Double = 0.0
    var lastHKBlockNoticeAt: Date = .distantPast
    var lastSensorLostHoldHapticAt: Date? = nil
    /// v2.0.1 (감사 3라운드): 센서 상실 hold에서 **마지막으로 '아직 수중'이라고 볼 수 있었던 시각**.
    ///   hold 중 1 Hz로 전진하되, CM이 물 밖을 능동 보고하면 거기서 멈춘다. finalizeSensorLostHold의
    ///   N₂ 보상 구간 **끝점**이 이 값이다 — 갑판에 방치된 hold 시간이 30 m 로딩으로 적재되지 않게.
    var sensorLostHoldSubmergedUntil: Date = .distantPast
    /// v2.0.1: '수심 없음' .failure 햅틱 마지막 발화 — 30 s 안 재진입은 오버레이만(떨림마다 울리지 않도록).
    var lastDepthUnavailableHapticAt: Date? = nil
    /// 2.2.2 (160): 다이브 화면이 마지막으로 낸 **실패 햅틱**(`.failure` — AlarmEngine critical 3연타·프리다이브 sensorLost·전체 화면 경고·deco 위반·치명 배터리)의 시각.
    ///   깊은 수심원 경고의 토스트 햅틱이 같은 순간 울린 다른 실패 햅틱을 보고 비킨다(DeepSourceWarningHaptic). 렌더되지 않는 조율 상태라 @Published가 아니다.
    var lastFailureHapticAt: Date? = nil
    var lastSurfaceDecoAlertAt: Date = .distantPast
    var osWaterLockActive: Bool = false

    // v2.0.1 (오너 결정 2026-09-13 자동 종료): 스쿠버 수면 자동 종료 — ScubaSurfaceEndPolicy의 호출부 상태.
    //   전부 렌더되지 않는 조율 상태라 @Published가 아니고, 뷰 @State도 아니다(tick1s 추출 시 코디네이터가
    //   init 시점 값을 붙드는 함정 — diveSurfacePressureBar와 같은 이유로 vm이 소유한다).
    //   영속하지 않는다: 재실행한 vm은 scubaWasOsWaterLocked = false로 시작하므로 유령 해제 엣지가 생길 수 없고,
    //   다이브 시작·재개에서는 **OS를 새로 읽어** 시드한다(영속된 diveSession.waterLockActive로 시드 금지).
    /// 직전 틱(또는 옵저버)이 본 **OS** 워터락 레벨. 앱 플래그(sessionController.isWaterLockActive) 아님.
    var scubaWasOsWaterLocked: Bool = false
    /// 잠김 → 풀림 엣지 래치 — 다이빙 틱마다 소비되고, 다이빙이 아니면 매 틱 버린다.
    var scubaUnlockEdgePending: Bool = false
    /// 수면 증거 없이 풀린 해제의 10 s 대기 창 시작 시각.
    var scubaUnlockArmedAt: Date? = nil
    /// 무장 창 동안 DidBegin 재잠금을 건너뛰었는가 — 창이 종료 없이 닫히면 틱이 수중 터치 차단을 복원한다.
    var scubaReLockSuppressedDuringUnlockWindow: Bool = false
    /// 감압 보류 로그 스로틀(30 s).
    var lastScubaSurfaceEndLogAt: Date = .distantPast

    /// v2.0.1 (감사 P1): **감압 의무를 진 채 수면에 도달했는가** — 다이브 단위 래치.
    ///
    ///   요약의 DECO 칸은 종전에 endDive 시점의 **순간** decoRequired를 읽었다. 그런데 수면
    ///   off-gassing은 24 m +2분이면 약 24 s, 30 m +5분이면 약 50 s 만에 의무를 해제하는 반면,
    ///   endDive는 출수 뒤 60 s 카운트다운(또는 surfacing 180 s + 60 s)을 거친다. 그래서
    ///   **감압을 생략하고 올라온 다이브가 요약에 초록 'OK'로 찍혔다.**
    ///
    ///   decoWasRequiredThisDive(= 다이브 중 한 번이라도 의무가 있었나)와는 다른 값이다:
    ///   정지를 모두 지킨 정상 감압 다이브는 그쪽은 참이지만 이쪽은 거짓이어야 한다.
    var surfacedWithDecoObligation: Bool = false

    /// 고도 보정 — 다이브 시작 시 1회 스냅샷한 수면 기압(bar). min(측정, 1.0) 클램프.
    ///
    /// v1.1.7 (2026-09): DiveMainView의 @State에서 여기로 이관.
    ///   틱에서 읽어 DecoEngine.tick(pAtm:)으로 넘기고, 다이브 시작 시 갱신되는 값인데
    ///   뷰 로컬 @State라 tick1s를 코디네이터로 추출할 때 함정이 된다 —
    ///   코디네이터가 init 시점에 복사하면 '갱신 이전의 1.0'을 붙들게 되고,
    ///   DecoEngine 주석이 증명하듯 pAtm이 실제보다 크면 천장이 얕아지고 NDL이 길어진다
    ///   (비보수 = 부상 방향). 소유권을 vm으로 옮겨 그 경로를 원천 차단한다.
    ///   렌더에 쓰이지 않으므로 @Published가 아니다(매 다이브 시작 시 불필요한 body 무효화 방지).
    var diveSurfacePressureBar: Double = 1.0

    /// v2.0.1 (감사 P0): 위 값이 **측정 없이 폴백(1.0)으로 확정됐는가.**
    ///
    ///   [결함] 다이브 화면에 들어오면 새 DiveSensorManager가 만들어지고 latestSurfacePressureBar는
    ///   nil이다 — 이 값은 CM 수면 기압 통지로만 채워진다. 물가에서 Ready → 액션 버튼으로 바로
    ///   시작하면 그 사이에 통지가 한 번도 안 올 수 있고, 그러면 시작 스냅샷이 else 분기로 가서
    ///   pAtm을 1.0으로 확정한다. 입수 직후 첫 CM 측정이 0.79(해발 약 2,000 m)를 채워도 **다시
    ///   채택하지 않는다.** DecoEngine 주석이 증명하듯 실제보다 큰 pAtm은 천장을 얕게, NDL을 길게
    ///   만든다 — 비보수 = 부상 방향이다.
    ///
    ///   [수정] 측정 없이 폴백했으면 '미확정'으로 표시해 두고, 다이브 중 첫 유효 측정을 **1회만**,
    ///   그리고 **더 낮을 때만**(보수 방향) 채택한다. 채택하면 이 플래그를 내린다.
    var surfacePressureIsProvisional: Bool = false


    var depth: Double { liveDepthStream.depth }
    var calcDepth: Double { liveDepthStream.calcDepth }
    var bypassSnapDepth: Double { liveDepthStream.bypassDepth }
    var heartRate: Int { sensorManager.heartRate }
    var temp: Double { temperatureEstimator.estimatedTemperature }
    var tempDisplay: Int { temperatureEstimator.displayTemperatureInt }
    var heading: Double { sensorManager.heading }

    // 10Hz 수심 전파용 Combine (v3.0: 5Hz → 10Hz)
    private var depthCancellable: AnyCancellable?

    // MARK: - Init

    init() {
        // 초기화는 DiveMainView.onAppear에서 수행 (settingsManager 필요)
        // v2.0: sessionController ↔ stateEngine 연결
        sessionController.stateEngine = stateEngine

        // ★ 10Hz 수심 전파: sensorManager.depth(10Hz)를 100ms 간격으로 스로틀링하여
        //   @Published liveDepth에 반영 → SwiftUI 자동 렌더 → Apple Depth 앱 수준 반응성
        // v3.0: 200ms→100ms — 표시 지연 50% 감소, 실시간성 대폭 향상
        depthCancellable = sensorManager.$depth
            .throttle(for: .milliseconds(100), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] newDepth in
                guard let self else { return }
                self.liveDepthStream.depth = newDepth
                self.liveDepthStream.calcDepth = self.sensorManager.internalDepth
                self.liveDepthStream.bypassDepth = self.sensorManager.bypassSnapDepth  // v4.0.8 (S1)
                // v1.1.2 (2026-06 audit CADENCE-01): 큰 수심 숫자(presentation.depthFormatted)를 1Hz tick1s가
                //   아니라 이 100ms 스트림에서 직접 갱신 → 애플 Depth 앱처럼 sub-second로 흐름. tick1s의
                //   update(displayDepth:)는 vm.depth(=liveDepth) 동일 소스라 값 충돌 없음(나머지 지표는 계속 1Hz).
                self.coordinator.presentation.updateDepthFast(displayDepth: newDepth)
            }
    }
}

#endif
