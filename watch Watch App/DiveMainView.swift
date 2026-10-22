//
//  DiveMainView.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import SwiftUI
import CoreLocation
import Foundation
import Combine

#if os(watchOS)
import WatchKit
import WatchConnectivity

// MARK: - Screens



// MARK: - Log / Session Models





// 📸 v2.1 (2026-09-23): 다이브 계기판 레이아웃의 캡처 오버라이드 — DEBUG 빌드에서만 존재한다.
//   종전: 두 호출부가 `-promoLegacy`/`-promoV5`를 #if DEBUG 밖에서 직접 읽어, 출시 빌드에도 다이버의
//   레이아웃 선택(settings → activeDisplayConfig.useLegacyDiveLayout)을 런치 인자가 뒤집는 입력 경로가 남아 있었다.
//   프로젝트의 다른 프로모/디버그 훅과 같은 방식으로 가둔다 — watchApp.swift의 PromoCapture 참고.
//   Release에서는 인자 검사 자체가 컴파일에서 빠져 항상 "오버라이드 없음"이므로 사용자 설정이 유일한 입력이다.
//   캡처 도구(워치 캡처 스크립트, 홍보 이미지/README.md)는 DEBUG 빌드에서 종전과 동일하게 동작한다.
enum PromoLayoutOverride {
    /// true = 클래식(미니멀) 강제, false = 테크니컬(V5) 강제, nil = 오버라이드 없음(사용자 설정을 따른다).
    static var forcedLegacyLayout: Bool? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-promoLegacy") { return true }
        if args.contains("-promoV5") { return false }
        return nil
        #else
        return nil
        #endif
    }

    /// 사용자 설정값에 캡처 오버라이드를 얹은 최종 레이아웃. Release에서는 항상 userSetting 그대로다.
    static func resolve(userSetting: Bool) -> Bool {
        forcedLegacyLayout ?? userSetting
    }
}

// MARK: - Main View

struct DiveMainView: View {
    private static func initialBottomPageIndex() -> Int {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let flagIndex = args.firstIndex(of: "-DiveInitialPage"),
           args.indices.contains(flagIndex + 1),
           let page = Int(args[flagIndex + 1]) {
            return min(max(page, 0), 9)
        }
        if let assignment = args.first(where: { $0.hasPrefix("DiveInitialPage=") }),
           let value = assignment.split(separator: "=", maxSplits: 1).last,
           let page = Int(value) {
            return min(max(page, 0), 9)
        }
        if let page = UserDefaults.standard.object(forKey: "DiveInitialPage") as? Int {
            return min(max(page, 0), 9)
        }
        #endif

        return 0
    }

    // MARK: - ViewModel (모든 비-UI 상태 관리)
    @StateObject private var vm = DiveViewModel()

    // v1.2: 프리다이빙 상태 엔진 (diveMode == .freedive 일 때만 구동, 스쿠버 경로와 분리)
    @StateObject private var freediveEngine = FreediveStateEngine()
    /// 프리다이브 세션 종료 재진입 가드 (idle 자동종료 + 더블탭 중복 저장 방지)
    @State private var freediveSessionEnding = false
    /// 프리다이브 안전 이벤트 시각 배너 (햅틱과 함께 화면에도 표시)
    @State private var freediveBanner: FreediveBanner? = nil
    @State private var freediveBannerSeq = 0   // 배너 표시 시퀀스 — 동일 값 배너 재발화 시 조기 해제 방지
    /// 2.2 (프리다이빙 알림): 정보 알림의 한 줄 배너(FreediveAlertCue) — 경고 배너가 떠 있으면 그리지 않는다.
    @State private var freediveCue: FreediveAlertCue? = nil
    @State private var freediveCueSeq = 0
    /// 2.2 (오너 결정 2026-09-27 §12): 'Depth readings resumed' 캡슐(WorkoutRestoredOverlay) — 실패 토스트 뒤 워크아웃이 돌아왔을 때 3 s.
    @State private var workoutRestoredVisible = false
    @State private var workoutRestoredSeq = 0
    /// 스쿠버 V5 비엔진 알람(목표 수심/시간·저수온·수심제한) 원인 칩 — 햅틱과 함께 시각 표시
    @State private var v5AuxAlarm: FreediveBanner? = nil
    @State private var v5AuxAlarmSeq = 0
    /// v2.1 (2026-09-22, 전체 점검): 안전정지 미완료 배너 플래그의 직전 틱 값 — V5 칩을 상승 엣지에서 한 번만 띄운다.
    @State private var safetyStopIncompleteCueSeen = false
    /// STA/DYN 수동 잠수에서 목표 도달 알람이 이번 잠수에 이미 발화했는지
    @State private var freediveManualTargetFired = false
    // v2.0: 세션 시작 시 종목/설정 스냅샷 — iPhone 설정 동기화가 세션 중 들어와도 종목·임계값·화면이
    //   바뀌지 않게(엔진 sessionActive 잠금과 함께 이중 방어). 모든 세션 중 경로는 이 스냅샷만 읽는다.
    @State private var freediveSessionDiscipline: FreediveDiscipline = .depth
    @State private var freediveSessionSettings = FreediveSettings()
    /// 세션 시작 시 실제 수심 수집 여부를 고정. HK-off DYN/DNF는 타이머 전용이므로 false.
    @State private var freediveDepthCaptureEnabled = false
    /// 실제 시스템 Water Lock 상태의 UI 스냅샷. 잠금 중에는 터치 컨트롤을 비대화형 계기로 치환한다.
    @State private var freediveWaterLockActive = false
    /// v1.1.7 (2026-09, 오너 결정): 워터락 해제(잠김 → 풀림) 에지 감지용 직전 값.
    ///   프리다이브는 **수면 복귀로 세션이 끝나지 않는다** — 수면은 한 번의 잠수가 끝나고 휴식이
    ///   시작되는 지점일 뿐이다. 세션의 끝을 선언하는 것은 다이버뿐이고, 그 제스처가 워터락 해제다.
    @State private var freediveWasOsWaterLocked = false
    /// 워터락 해제로 뜬 '세션 종료?' 확인. 자동 카운트다운 없음 —
    ///   화면을 보려고 푼 것일 수도 있으므로 무응답이 세션을 끝내면 안 된다.
    @State private var showFreediveEndPrompt = false
    /// v2.0.1 (감사 P1): 떠 있는 종료 확인창이 액션 버튼으로 열렸는지 — 재잠금 규칙에서 제외하기 위해.
    ///   워터락 중 크라운은 잠금 해제에 소비되므로 액션 버튼 창은 '잠긴 상태'로 뜬다.
    /// v2.0.1 (감사 3라운드): 워터락 중 액션 버튼 종료의 '한 번 더' 창이 열린 시각.
    ///   잠긴 동안에는 확인창을 띄울 수 없으므로(탭이 막힌다) 배너 + 재누름으로 두 번 확인을 만든다.
    @State private var freediveEndArmedAt: Date? = nil
    /// v2.0.1 (감사 3라운드 F015): 이 워치에서 프리다이브 안전 고지에 동의하지 않은 채 신규 세션이 시작되려 했다.
    @State private var showFreediveSafetyNoticeGate = false
    @State private var freediveSafetyGateStartWorkout = false

    struct FreediveBanner: Equatable {
        enum Kind { case info, warn, danger }
        let text: String
        let kind: Kind
        var color: Color {
            switch kind {
            case .info:   return Color(red: 0.0, green: 0.85, blue: 0.35)
            case .warn:   return Color(red: 1.0, green: 0.7, blue: 0.0)
            case .danger: return Color(red: 1.0, green: 0.27, blue: 0.27)
            }
        }
        var icon: String {
            switch kind {
            case .info:   return "checkmark.circle.fill"
            case .warn:   return "exclamationmark.triangle.fill"
            case .danger: return "exclamationmark.octagon.fill"
            }
        }
    }

    // UI-only state
    @State private var screen: DiveScreen = .main
    @State private var lastCrownPressTime: Date? = nil
    @State private var showDebugPanel: Bool = false
    @State private var debugCrownDepth: Double = 0.0
    /// v4.0.8 (audit fix M8): 액션 버튼 차단 시(권한/lockout) 사용자 가시 toast.
    @State private var blockReasonToast: String? = nil
    @State private var ascentWarningFlash: Bool = false
    @State private var ndlBlinking: Bool = false

    // v3.3: 배터리 경고 상태 (다이빙 중 화면에 표시)
    @State private var showBatteryWarning: Bool = false
    @State private var batteryWarningLevel: AlarmLevel = .caution
    @State private var batteryWarningDismissAt: Date? = nil
    @State private var batteryWarningFired: Bool = false   // 20% 1회성
    @State private var batteryLowFired: Bool = false       // 10% 1회성
    @State private var batteryCriticalFired: Bool = false  // 5% 최초 발화 래치
    /// v1.1.4 (2026-07, 안전 리뷰): 5% critical 배터리 마지막 재알림 시각 — 이전엔 1회 발화 후 5초 뒤 배너가
    /// 사라지고 재알림이 없어 수중에서 놓칠 수 있었다. 이제 critical 배너는 '지속' + 30초마다 햅틱 재알림.
    @State private var lastCriticalBatteryAlertAt: Date? = nil
    /// v1.1.4 (2026-07): 센서 상실 hold 중 마지막 반복 햅틱 시각(~10초 cadence).
    private var lastSensorLostHoldHapticAt: Date? { get { vm.lastSensorLostHoldHapticAt } nonmutating set { vm.lastSensorLostHoldHapticAt = newValue } }
    private var lastDepthUnavailableHapticAt: Date? { get { vm.lastDepthUnavailableHapticAt } nonmutating set { vm.lastDepthUnavailableHapticAt = newValue } }
    private var lastFailureHapticAt: Date? { get { vm.lastFailureHapticAt } nonmutating set { vm.lastFailureHapticAt = newValue } }

    // Digital Crown bottom paging (scuba mode)
    @State private var bottomPageIndex: Int = DiveMainView.initialBottomPageIndex()
    @State private var crownAccumulator: Double = 0.0
    @State private var lastActionButtonTime: Date? = nil
    @State private var isInitialized: Bool = false

    // UX Enhancement: Dive lifecycle feedback overlays
    @State private var showDiveStartSplash: Bool = false
    @State private var showDiveSummary: Bool = false
    @State private var showWaterlockReleased: Bool = false
    @State private var summaryMaxDepth: Double = 0
    /// v2.1 (2026-09-25): 요약의 다이브가 로그로 남았는가 — finalize의 minLogDepth 가드와 같은 임계(DiveThresholds.diveEntryDepth).
    private var summaryDiveWasLogged: Bool { summaryMaxDepth >= DiveThresholds.diveEntryDepth }
    @State private var summaryDuration: Int = 0
    @State private var summaryAvgDepth: Double = 0
    /// 요약의 수온 — 로그에 저장되는 값과 같은 '다이브 평균'(°C). 수온 샘플이 없으면 nil.
    @State private var summaryTemp: Double? = nil
    // Phase 4 (조건 3): 요약에 표시할 출수 시점 감압 위반 여부(표시 전용 — 출수 시 의무 잔존 = 위반)
    @State private var summaryDecoViolated: Bool = false
    // Phase 4 (조건 3): 세대 토큰 — 이전 세션의 지연 task(1.5s/5s)가 새 세션 UI를 오염시키지 않게.
    @State private var diveUIGeneration: Int = 0
    // Phase 4 (조건 2): hold-to-confirm 진행 중 시각 피드백. 창 출처는 vm.diveEndPromptSource(P1-1 enum).
    @State private var isHoldingEndDive: Bool = false
    // P1-2: OS Water Lock 단일 권위 — tick마다 WKInterfaceDevice에서 폴링(UI 판단은 이 값만 사용).
    private var osWaterLockActive: Bool { get { vm.osWaterLockActive } nonmutating set { vm.osWaterLockActive = newValue } }

    // Always On Display
    @Environment(\.isLuminanceReduced) var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase

    // Settings (View-level access for UI rendering)
    @StateObject private var settingsManager = WatchSettingsManager.shared

    // Persistent storage — v1.1.7 (2026-09): @AppStorage → DiveSessionStore(원시 UserDefaults) 경유.
    //   종전 주석은 "must stay in View — @AppStorage is property wrapper"였는데, 그 제약의 전제인
    //   '뷰 갱신 손실'이 이 4개에는 성립하지 않는다 — body/ViewBuilder에서 읽히는 곳이 0건이다.
    //   키 문자열·기본값·저장 위치(UserDefaults.standard)는 전부 동일하며, 키 정의가
    //   DiveSessionStore.Key 한 곳으로 모여 원격 wipe/최초 실행 퍼지 목록과 자동으로 일치한다.
    //   ⚠️ 이 값을 화면에 표시하게 되면 vm의 @Published로 미러링할 것(그때는 갱신이 필요해진다).
    private var decoViolationUntilTimestamp: Double {
        get { DiveSessionStore.decoViolationUntilTimestamp }
        nonmutating set { DiveSessionStore.decoViolationUntilTimestamp = newValue }
    }
    private var lastSessionJSON: String {
        get { DiveSessionStore.lastSessionJSON }
        nonmutating set { DiveSessionStore.lastSessionJSON = newValue }
    }
    private var noFlyUntilTimestamp: Double {
        get { DiveSessionStore.noFlyUntilTimestamp }
        nonmutating set { DiveSessionStore.noFlyUntilTimestamp = newValue }
    }
    private var tissuesPN2JSON: String {
        get { DiveSessionStore.tissuesPN2JSON }
        nonmutating set { DiveSessionStore.tissuesPN2JSON = newValue }
    }

    // NotificationCenter 옵저버 토큰
    @State private var notificationTokens: [NSObjectProtocol] = []

    // Deco Task 직렬화 — 비동기 감압 계산 레이스 컨디션 방지
    // generation이 다르면 stale Task 결과를 무시
    private var decoGeneration: Int { get { vm.decoGeneration } nonmutating set { vm.decoGeneration = newValue } }

    // v1.2 (2026-06 audit V2): 조직 로딩 워터마크 — tissuesPN2가 어느 벽시계 시점까지 전진했는지 추적.
    //   generation guard로 결과가 폐기되어도 워터마크는 전진하지 않으므로, 다음에 '적용'되는 결과의
    //   dtSeconds = (now - 워터마크)가 폐기/스킵된 구간을 자동 재포함 → 로딩 1초도 영구 유실되지 않음.
    //   결과가 실제 적용될 때만, 디스패치 시 캡처한 dt만큼 정확히 전진(이중 가산 불가 —
    //   generation guard상 마지막 디스패치 결과만 적용될 수 있음).
    private var lastTissueAdvanceTime: Date { get { vm.lastTissueAdvanceTime } nonmutating set { vm.lastTissueAdvanceTime = newValue } }
    // v1.1.7 (감사 P2): 이번 finalize가 '복구 seeding'으로 시작됐는가 — 크래시로 수심 기록이 절단된
    //   세션(<3m 시드)이 스노클 게이트에 걸려 no-fly 0이 되지 않도록 finalize에서 지속시간 판정을 추가한다.
    @State private var finalizeFromRecoveredSession = false
    // v1.2 (2026-06 audit V2): 워터마크 이후 미적용 구간의 보수적 로딩 수심(스킵/폐기 틱 포함 최대 모델수심).
    //   폐기·스킵된 틱의 수심이 현재보다 깊었던 경우(상승 중) N2 과소 로딩 방지. 결과 적용 시 0으로 리셋.
    private var pendingLoadDepthMax: Double { get { vm.pendingLoadDepthMax } nonmutating set { vm.pendingLoadDepthMax = newValue } }
    // v1.2 (2026-06 P3): HK-OFF 자동입수 차단 알림 마지막 발화 시각 — 햅틱/토스트 10s 쿨다운용.
    private var lastHKBlockNoticeAt: Date { get { vm.lastHKBlockNoticeAt } nonmutating set { vm.lastHKBlockNoticeAt = newValue } }
    /// v1.1.5 (2026-07): surfacing + 감압 의무 잔존 지속 경보(10s 주기)의 마지막 발화 시각.
    private var lastSurfaceDecoAlertAt: Date { get { vm.lastSurfaceDecoAlertAt } nonmutating set { vm.lastSurfaceDecoAlertAt = newValue } }
    // v1.2 (2026-06 audit V2): 진행 중 감압 계산 수 — 계산이 1초를 넘으면 매 틱의 generation 증가가
    //   직전 결과를 전부 폐기(조직 동결 + actor 큐 무한 증가)하므로, in-flight 중에는 정상 틱의
    //   디스패치를 건너뛴다(경과 초·수심은 워터마크/pendingLoadDepthMax가 이월). 갭 보정은 항상 디스패치.
    private var decoTasksInFlight: Int { get { vm.decoTasksInFlight } nonmutating set { vm.decoTasksInFlight = newValue } }

    // v1.2 (2026-06 점검9): 고도 보정 — 다이브 시작 시 1회 스냅샷한 수면 기압(bar).
    //   min(측정, 1.0) 클램프 저장 ⇒ 항상 <=1.0 (DecoEngine 배치8 증명: 임계값 단조 하강 ⇒ NDL 비증가 — 보수 방향만).
    //   다이브 중 불변 — 시작 스냅샷 고정(천장/NDL 기준 일관성). 1.0 = 기존(해수면) 동작과 동일.
    // v1.1.7 (2026-09): 소유권을 vm으로 이관(선언은 DiveViewModel). 수명은 동일하다 —
    //   vm은 이 뷰의 @StateObject이므로 뷰가 사라지면 함께 사라진다. 즉 "수중 재부팅 복구 시
    //   1.0 복귀"라는 기존 동작도 그대로다(회귀 아님). 이관 이유는 DiveViewModel의 주석 참조.
    private var diveSurfacePressureBar: Double { get { vm.diveSurfacePressureBar } nonmutating set { vm.diveSurfacePressureBar = newValue } }

    // Timer
    private let tick = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    // MARK: - ViewModel Convenience Accessors

    // 단위 설정 (빠른 참조)
    private var depthSymbol: String { settingsManager.settings.depthUnit.symbol }
    /// v2.1 (단위 점검): "…6 m 초과 수심"의 6 m(CoreMotion 얕은 수심 엔타이틀먼트 한계)를 사용자 단위로 — 이웃 토스트
    ///   toast.workout_unavailable_depth_fmt와 같은 방식. 네 호출부가 한 문장을 쓴다.
    private var healthKitRequiredScubaToast: String {
        String(format: "toast.healthkit_required_scuba".localized,
               AlarmDepthText.phrase(meters: 6.0, unit: settingsManager.settings.depthUnit))
    }

    /// 미터 → 사용자 단위 정수 문자열(심볼 제외). 감압/안전정지 등 raw-meter 표시 변환용.
    private func depthStr(_ meters: Double) -> String {
        let v = settingsManager.settings.depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: meters) : meters
        return "\(Int(v.rounded()))"
    }

    // Managers (vm 경유)
    private var sensorManager: DiveSensorManager { vm.sensorManager }
    private var powerPolicy: PowerPolicyManager { vm.powerPolicy }
    private var coreEngine: DiveCoreEngine { vm.coreEngine }
    private var decoEngine: DecoEngine { vm.decoEngine }
    private var temperatureEstimator: WaterTemperatureEstimator { vm.temperatureEstimator }
    private var diveLocationManager: DiveLocationManager { vm.diveLocationManager }
    private var alarmEngine: AlarmEngine { vm.alarmEngine }
    private var ndlStabilizer: NDLStabilizer { vm.ndlStabilizer }
    private var sampleBuffer: DiveSampleBuffer { vm.sampleBuffer }
    private var realTimeAnalyzer: RealTimeAnalyzer { vm.realTimeAnalyzer }
    private var connectivity: WatchConnectivityManager { vm.connectivity }
    private var sessionController: DiveSessionController { vm.sessionController }
    /// v2.0.1 (감사 3라운드 · 실제 화면 검증에서 발견): 지금 화면의 수심과 수심 파생값(NDL·TTS·상승속도·STOP)이
    ///   **측정값이 아닌가** — 센서 상실 hold, 또는 수중 재부팅 뒤 복구 대기(≤15 s). 복구 대기 화면은 재부팅으로
    ///   초기화된 DEPTH 0 · NDL ∞ · TTS 0을 그려, 18 m에 있는 다이버에게 '수면·무제한'으로 읽혔다(시뮬레이터 캡처).
    ///   복구 대기 항은 `!isDiving`으로 묶는다: 대기는 정의상 isDiving == false이고, 대기 중 어떤 경로로든 다이브가
    ///   다시 시작됐다면(FSM 재진입 등) 그때는 수심 파이프라인이 살아 있다 — **살아 있는 수심을 가리는 쪽은 부상 방향**이다.
    ///   hold 항은 묶지 않는다(hold 중 isDiving=true는 finalize 직전 시딩 순간뿐이고 곧바로 endDive가 온다).
    private var depthReadingsUnavailable: Bool {
        sessionController.sensorLostHoldActive || (sessionController.pendingUnderwaterRecovery && !isDiving)
    }

    /// v1.2 (2026-06 정밀): 게이트 단일 초크포인트. 라우터/tick1s/탭 핸들러는 settings.diveMode를
    ///   직접 신뢰하지 말고 반드시 이 값을 경유한다. 게이트 OFF면 영속/수신 값과 무관하게 항상 .scuba로
    ///   강등 → 검증 안 된 프리다이브 엔진이 스쿠버 안전 파이프라인(감압/NDL/천장/안전정지/노플라이)을
    ///   우회하는 것을 차단. 게이트 ON 전환 시 settings.diveMode 그대로 → 정상 동작.
    private var effectiveDiveMode: DiveMode {
        guard FreediveThresholds.freediveEnabled else { return .scuba }
        // v2.0.1 (감사): 스쿠버 다이브가 끝난 뒤 요약·감압 위반 화면이 떠 있는 동안에는 스쿠버로 고정한다.
        //   다이브 중 iPhone에서 바꾼 diveMode는 큐잉됐다가 finalize 직후 적용되는데, 그 순간 이 분기가
        //   프리다이브로 넘어가 아직 읽지 않은 요약이 — 그리고 같은 함수에서 방금 켠 감압 위반 화면이 —
        //   프리다이브 시작 화면으로 바뀌었다. 스쿠버로만 고정하므로 프리다이브 세션에는 영향이 없다.
        if isDiveEnding || showDiveSummary || showDecoViolationAlert, vm.diveModeSnapshot == .scuba {
            return .scuba
        }
        return settingsManager.settings.diveMode
    }

    /// v1.2 (2026-06 P0): 스쿠버 + HealthKit OFF면 다이브 시작/arm 차단 신호.
    //   사유: CMWaterSubmersion은 shallow 엔타이틀먼트로 ~6m까지만 수심 제공, 6m 초과 수심은
    //   .underwaterDiving HK 워크아웃에서만 옴(DiveSensorManager.startDiveWorkout L875 가드).
    //   HK가 꺼지면 깊이가 ~6m에 멈춰 deco/NDL이 frozen-shallow 수심으로 돌아가 비안전 →
    //   arm/시작 시점에 하드 차단(진행 중 다이브는 가드 !isDiving로 불간섭). 프리다이브는 미해당.
    private var scubaHealthKitMissing: Bool {
        effectiveDiveMode == .scuba && !settingsManager.settings.enableHealthKit
    }

    /// 프리다이브 세션 진행 중 — 스쿠버 isDiving 대신 이 플래그로 런타임/AOD/정리 로직을 가드.
    private var freediveSessionActive: Bool {
        effectiveDiveMode == .freedive && settingsManager.isDivingActive
    }

    /// v2.0: 엔진 세션 시작 전에는 실제 계기판을 노출하지 않는다. 특히 수심 종목이 HK OFF/권한 거부로
    /// 차단된 상태에서 0m READY가 떠 실제로 사용할 수 있는 세션처럼 보이던 UX를 방지한다.
    private var freediveStartupBlocked: Bool {
        guard settingsManager.settings.freediveDiscipline.usesDepthSensor else { return false }
        return !settingsManager.settings.enableHealthKit
            || sensorManager.sensorReadiness == .permissionDenied
            || sensorManager.sensorReadiness == .unsupported
    }

    private var freediveStartupStatusText: String {
        if settingsManager.settings.freediveDiscipline.usesDepthSensor,
           !settingsManager.settings.enableHealthKit {
            return "toast.healthkit_required_freedive_depth".localized
        }
        return sensorManager.sensorReadiness.localizedDescription
    }

    // Sensor shortcuts
    private var heading: Double { vm.heading }
    private var depth: Double { vm.depth }
    private var calcDepth: Double { vm.calcDepth }
    private var heartRate: Int { vm.heartRate }
    /// v2.0.1 (감사): 스쿠버 경로에 쓰는 심박 — 최근(30 s) 실측 표본이 있을 때만. 심박은 한 번 들어오면
    ///   무효화되지 않아, 센서가 끊겨도 마지막 값이 1 Hz 실측처럼 로그·가스 추정·계기에 계속 쓰였다.
    ///   0 = 없음(모든 소비처가 0을 '미수신'으로 처리한다 — 로그 필터, GasEstimator.hrFactor, HR 셀).
    ///   프리다이브 경로는 이미 같은 게이트(hasRealHeartRateSample)를 쓴다. 홍보 캡처는 주입값 유지.
    private var liveHeartRate: Int {
        sensorManager.hasRealHeartRateSample || PromoCapture.isActive ? heartRate : 0
    }
    private var temp: Double { vm.temp }
    /// 입수 좌표로 채용할 수 있는 GPS fix의 최대 나이(초). DiveRouteLocationManager.entryFixMaxAge와 같은 값 —
    /// 두 경로가 같은 기준으로 '지금 좌표인가'를 판정해야 한다.
    private let entryFixMaxAgeSeconds: TimeInterval = 300
    private var tempDisplay: Int { vm.tempDisplay }

    // Dive state shortcuts (read-only computed → vm.published)
    private var isDiving: Bool { get { vm.isDiving } nonmutating set { vm.isDiving = newValue } }
    private var diveSeconds: Int { get { vm.diveSeconds } nonmutating set { vm.diveSeconds = newValue } }
    private var surfaceSeconds: Int { get { vm.surfaceSeconds } nonmutating set { vm.surfaceSeconds = newValue } }
    private var submergedSeconds: Int { get { vm.submergedSeconds } nonmutating set { vm.submergedSeconds = newValue } }
    private var isReadyMode: Bool { get { vm.isReadyMode } nonmutating set { vm.isReadyMode = newValue } }
    private var readyModeStartTime: Date? { get { vm.readyModeStartTime } nonmutating set { vm.readyModeStartTime = newValue } }
    private var readyModeElapsedSeconds: Int { get { vm.readyModeElapsedSeconds } nonmutating set { vm.readyModeElapsedSeconds = newValue } }
    private var readyModeDepthSustainSeconds: Int { get { vm.readyModeDepthSustainSeconds } nonmutating set { vm.readyModeDepthSustainSeconds = newValue } }
    private var lastDepth: Double { get { vm.lastDepth } nonmutating set { vm.lastDepth = newValue } }
    private var ascentRate: Double { get { vm.ascentRate } nonmutating set { vm.ascentRate = newValue } }
    private var ascentRateRaw: Double { get { vm.ascentRateRaw } nonmutating set { vm.ascentRateRaw = newValue } }
    private var ascentOK: Bool { get { vm.ascentOK } nonmutating set { vm.ascentOK = newValue } }
    private var maxDepthRaw: Double { get { vm.maxDepthRaw } nonmutating set { vm.maxDepthRaw = newValue } }
    private var depthSampleSum: Double { get { vm.depthSampleSum } nonmutating set { vm.depthSampleSum = newValue } }
    private var depthSampleCount: Int { get { vm.depthSampleCount } nonmutating set { vm.depthSampleCount = newValue } }
    private var avgDepth: Double { get { vm.avgDepth } nonmutating set { vm.avgDepth = newValue } }
    private var maxDepthLimit: Double { get { vm.maxDepthLimit } nonmutating set { vm.maxDepthLimit = newValue } }
    private var depthLimitWarning: Bool { get { vm.depthLimitWarning } nonmutating set { vm.depthLimitWarning = newValue } }
    private var safetyStopRequired: Bool { get { vm.safetyStopRequired } nonmutating set { vm.safetyStopRequired = newValue } }
    private var safetyStopSeconds: Int { get { vm.safetyStopSeconds } nonmutating set { vm.safetyStopSeconds = newValue } }
    private var safetyStopDepth: Double { get { vm.safetyStopDepth } nonmutating set { vm.safetyStopDepth = newValue } }
    private var safetyStopCompleted: Bool { get { vm.safetyStopCompleted } nonmutating set { vm.safetyStopCompleted = newValue } }
    private var showSafetyStopCompleteBanner: Bool { get { vm.showSafetyStopCompleteBanner } nonmutating set { vm.showSafetyStopCompleteBanner = newValue } }
    private var surfaceIntervalSeconds: Int { get { vm.surfaceIntervalSeconds } nonmutating set { vm.surfaceIntervalSeconds = newValue } }
    private var lastDiveEndTime: Date? { get { vm.lastDiveEndTime } nonmutating set { vm.lastDiveEndTime = newValue } }
    private var recommendedSurfaceInterval: Int { get { vm.recommendedSurfaceInterval } nonmutating set { vm.recommendedSurfaceInterval = newValue } }
    private var entryCoordinate: DiveCoordinate? { get { vm.entryCoordinate } nonmutating set { vm.entryCoordinate = newValue } }
    private var exitCoordinate: DiveCoordinate? { get { vm.exitCoordinate } nonmutating set { vm.exitCoordinate = newValue } }
    private var tempSamples: [Double] { get { vm.tempSamples } nonmutating set { vm.tempSamples = newValue } }
    private var minTemp: Double { get { vm.minTemp } nonmutating set { vm.minTemp = newValue } }
    private var maxTemp: Double { get { vm.maxTemp } nonmutating set { vm.maxTemp = newValue } }
    private var noFlyUntil: Date? { get { vm.noFlyUntil } nonmutating set { vm.noFlyUntil = newValue } }
    private var noFlyRemainingSeconds: Int { get { vm.noFlyRemainingSeconds } nonmutating set { vm.noFlyRemainingSeconds = newValue } }
    private var isRepetitiveDive: Bool { get { vm.isRepetitiveDive } nonmutating set { vm.isRepetitiveDive = newValue } }
    private var decoViolationRemainingSeconds: Int { get { vm.decoViolationRemainingSeconds } nonmutating set { vm.decoViolationRemainingSeconds = newValue } }
    private var showDecoViolationAlert: Bool { get { vm.showDecoViolationAlert } nonmutating set { vm.showDecoViolationAlert = newValue } }
    private var batteryLevel: Float { get { vm.batteryLevel } nonmutating set { vm.batteryLevel = newValue } }
    private var gfLow: Double { get { vm.gfLow } nonmutating set { vm.gfLow = newValue } }
    private var gfHigh: Double { get { vm.gfHigh } nonmutating set { vm.gfHigh = newValue } }
    private var maxDepth: Double { get { vm.maxDepth } nonmutating set { vm.maxDepth = newValue } }
    private var tissuesPN2: [Double] { get { vm.tissuesPN2 } nonmutating set { vm.tissuesPN2 = newValue } }
    private var ceiling: Double { get { vm.ceiling } nonmutating set { vm.ceiling = newValue } }
    private var ndl: Int { get { vm.ndl } nonmutating set { vm.ndl = newValue } }
    private var ndlModelHistory: [Int] { get { vm.ndlModelHistory } nonmutating set { vm.ndlModelHistory = newValue } }
    private var ndlEverFinite: Bool { get { vm.ndlEverFinite } nonmutating set { vm.ndlEverFinite = newValue } }
    private var displayedNDL: Int { get { vm.displayedNDL } nonmutating set { vm.displayedNDL = newValue } }
    private var decoRequired: Bool { get { vm.decoRequired } nonmutating set { vm.decoRequired = newValue } }
    private var decoStopMinutes: Int { get { vm.decoStopMinutes } nonmutating set { vm.decoStopMinutes = newValue } }
    private var firstStopDepth: Double { get { vm.firstStopDepth } nonmutating set { vm.firstStopDepth = newValue } }
    private var firstStopMinutes: Int { get { vm.firstStopMinutes } nonmutating set { vm.firstStopMinutes = newValue } }
    private var decoSchedule: [DecoStopInfo] { get { vm.decoSchedule } nonmutating set { vm.decoSchedule = newValue } }
    private var decoStopRemainingSeconds: Int { get { vm.decoStopRemainingSeconds } nonmutating set { vm.decoStopRemainingSeconds = newValue } }
    private var decoStopActive: Bool { get { vm.decoStopActive } nonmutating set { vm.decoStopActive = newValue } }
    private var predictedNDL3min: Int { get { vm.predictedNDL3min } nonmutating set { vm.predictedNDL3min = newValue } }
    private var freeDiveCount: Int { get { vm.freeDiveCount } nonmutating set { vm.freeDiveCount = newValue } }
    private var lastDiveDepth: Double { get { vm.lastDiveDepth } nonmutating set { vm.lastDiveDepth = newValue } }
    private var lastDiveTime: Int { get { vm.lastDiveTime } nonmutating set { vm.lastDiveTime = newValue } }
    private var bestDiveDepth: Double { get { vm.bestDiveDepth } nonmutating set { vm.bestDiveDepth = newValue } }
    private var bestDiveTime: Int { get { vm.bestDiveTime } nonmutating set { vm.bestDiveTime = newValue } }
    private var totalBottomTime: Int { get { vm.totalBottomTime } nonmutating set { vm.totalBottomTime = newValue } }
    private var surfaceIntervalStart: Date? { get { vm.surfaceIntervalStart } nonmutating set { vm.surfaceIntervalStart = newValue } }
    private var currentDiveHRMin: Int { get { vm.currentDiveHRMin } nonmutating set { vm.currentDiveHRMin = newValue } }
    private var currentDiveHRMax: Int { get { vm.currentDiveHRMax } nonmutating set { vm.currentDiveHRMax = newValue } }
    private var lastDiveHRMin: Int { get { vm.lastDiveHRMin } nonmutating set { vm.lastDiveHRMin = newValue } }
    private var lastDiveHRMax: Int { get { vm.lastDiveHRMax } nonmutating set { vm.lastDiveHRMax = newValue } }
    private var log: [LogEntry] { get { vm.log } nonmutating set { vm.log = newValue } }
    private var alarmBanner: AlarmBannerState { get { vm.alarmBanner } nonmutating set { vm.alarmBanner = newValue } }
    private var alarmEngineActiveAlarms: [ActiveAlarm] { get { vm.alarmEngineActiveAlarms } nonmutating set { vm.alarmEngineActiveAlarms = newValue } }
    private var riskIndex: Int { get { vm.riskIndex } nonmutating set { vm.riskIndex = newValue } }
    private var riskLevel: RiskLevel { get { vm.riskLevel } nonmutating set { vm.riskLevel = newValue } }
    private var displayedRiskIndex: Int { get { vm.displayedRiskIndex } nonmutating set { vm.displayedRiskIndex = newValue } }
    private var riskIndexHistory: [Int] { get { vm.riskIndexHistory } nonmutating set { vm.riskIndexHistory = newValue } }
    private var stressDetected: Bool { get { vm.stressDetected } nonmutating set { vm.stressDetected = newValue } }
    private var riskComponents: RiskComponents { get { vm.riskComponents } nonmutating set { vm.riskComponents = newValue } }
    private var displayData: DiveDisplayData { get { vm.displayData } nonmutating set { vm.displayData = newValue } }
    private var showSafetyStopOverlay: Bool { get { vm.showSafetyStopOverlay } nonmutating set { vm.showSafetyStopOverlay = newValue } }
    private var safetyStopOnDelayCount: Int { get { vm.safetyStopOnDelayCount } nonmutating set { vm.safetyStopOnDelayCount = newValue } }
    private var safetyStopPauseTime: Date? { get { vm.safetyStopPauseTime } nonmutating set { vm.safetyStopPauseTime = newValue } }
    private var showDiveEndConfirmation: Bool { get { vm.showDiveEndConfirmation } nonmutating set { vm.showDiveEndConfirmation = newValue } }
    private var diveEndConfirmCountdown: Int { get { vm.diveEndConfirmCountdown } nonmutating set { vm.diveEndConfirmCountdown = newValue } }
    private var diveEndConfirmed: Bool { get { vm.diveEndConfirmed } nonmutating set { vm.diveEndConfirmed = newValue } }
    private var hasSubmergedThisDive: Bool { get { vm.hasSubmergedThisDive } nonmutating set { vm.hasSubmergedThisDive = newValue } }
    private var depthAlarmFired: Bool { get { vm.depthAlarmFired } nonmutating set { vm.depthAlarmFired = newValue } }
    private var timeAlarmFired: Bool { get { vm.timeAlarmFired } nonmutating set { vm.timeAlarmFired = newValue } }
    private var tempAlarmFired: Bool { get { vm.tempAlarmFired } nonmutating set { vm.tempAlarmFired = newValue } }
    private var lastTickTime: Date { get { vm.lastTickTime } nonmutating set { vm.lastTickTime = newValue } }
    private var backgroundEntryTime: Date? { get { vm.backgroundEntryTime } nonmutating set { vm.backgroundEntryTime = newValue } }
    private var isInBackground: Bool { get { vm.isInBackground } nonmutating set { vm.isInBackground = newValue } }
    private var lowPowerMode: Bool { get { vm.lowPowerMode } nonmutating set { vm.lowPowerMode = newValue } }
    #if os(watchOS)
    private var runtimeSession: WKExtendedRuntimeSession? { get { vm.runtimeSession } nonmutating set { vm.runtimeSession = newValue } }
    private var runtimeSessionDelegate: DiveRuntimeSessionDelegate? { get { vm.runtimeSessionDelegate } nonmutating set { vm.runtimeSessionDelegate = newValue } }

    /// v1.2 (2026-06 실사용 잔여): Ready Mode 런타임 세션 재시작 백오프 상수 —
    ///   WaterSubmersionManager.restartAfterSensorError(8s 쿨다운+분당 3회 캡) 패턴 미러.
    ///   Ready는 정상 단발 invalidation의 즉시 1회 재시작을 살리기 위해 쿨다운 5s.
    private let readyRuntimeRestartCooldown: TimeInterval = 5.0
    private let readyRuntimeRestartWindow: TimeInterval = 60.0
    private let readyRuntimeRestartMaxPerWindow = 3
    #endif

    // Helpers that depend on settingsManager (kept in View)
    private var isDecoViolationLockout: Bool {
        decoViolationUntilTimestamp > Date().timeIntervalSince1970
    }

    /// 수심을 오래 잃은 다이브의 NDL·TTS는 끝까지 '--'다(DecoReadingsValidity, 오너 결정 2026-10-09). 스쿠버 화면이 NDL·TTS를 찍는 DiveMainView의 면은 이 하나를 거친다.
    private var decoReadingsInvalidForDisplay: Bool { isDiving && vm.decoReadingsInvalidThisDive }

    /// 누적 수심 상실이 임계(60 s)에 닿았으면 래치를 세우고 영속한다 — 틱과 다이브 재개(hold·앱이 죽어 있던 구간)가 같은 자리로 온다. 표시만 바꾼다.
    private func latchDecoReadingsIfDepthLossIsLong() {
        guard !vm.decoReadingsInvalidThisDive,
              DecoReadingsValidity.isInvalid(accumulatedLossSeconds: vm.depthLossSecondsThisDive) else { return }
        vm.decoReadingsInvalidThisDive = true
        DiveSessionStore.decoReadingsInvalid = true
        addLog("🚫 Depth lost \(Int(vm.depthLossSecondsThisDive)) s this dive — NDL/TTS shown as -- for the rest of the dive")
    }

    private var decoStopMinutesDisplayText: String {
        // v1.2 (2026-06 정밀): 표시 임계값을 엔진 상한과 동기화 (DecoEngine.decoStopMaxMinutes=600).
        //   과거 240 캡은 241~600분의 실제 총감압을 "240+"로 축소 표기 → 진실값 표시로 교정 (표시값 전용, 감압 계산 불변).
        decoStopMinutes > 600 ? "600+" : "\(decoStopMinutes)"
    }

    /// 현재 테마
    private var currentTheme: DiveColorTheme {
        DiveColorTheme.theme(for: settingsManager.activeDisplayConfig.colorTheme)
    }

    /// 현재 렌더러
    private var renderer: DiveDisplayRenderer {
        DiveDisplayRenderer(
            config: settingsManager.activeDisplayConfig,
            theme: currentTheme,
            data: displayData
        )
    }

    /// 스쿠버 수심 숫자가 지금 값인가 — SENSOR DELAY·SENSOR LOST와 같은 센서 상태 판정(틱의 sensorStat와 같은 인자)에서 나온다.
    ///   원인 칩은 더 높은 경보에 자리를 내줘서 낡은 수심을 가린다(감압·NDL·ppO₂ 경고 중). 숫자 색은 칩과 독립이다.
    private var scubaDepthSignal: ScubaDepthSignal {
        ScubaDepthSignal.from(DiveTickPlanner.sensorStatus(
            isDiving: isDiving,
            isUsingRealSensors: sensorManager.isUsingRealSensors,
            isUnavailable: sensorManager.isUnavailable,
            isStale: sensorManager.isStale,
            isSurfacing: vm.stateEngine.phase == .surfacing,
            waterExitConfirmed: vm.waterContactEvidence == .confirmedExited && vm.waterContactEvidenceIsFresh()))
    }

    /// 수심 숫자 색의 경보 수준 — 엔진 배너 수준에 수심 신호(낡음 주황 · 끊김 빨강)를 더한다. 센서 상실 hold는 늘 빨강이다.
    private var scubaDepthAlarmLevelRaw: Int {
        if sessionController.sensorLostHoldActive { return 2 }
        guard isDiving else { return 0 }
        let banner = alarmBanner.level == .critical ? 2 : (alarmBanner.level == .warning ? 1 : 0)
        return scubaDepthSignal.alarmLevelRaw(base: banner)
    }

    /// v2.0: 활성 프리다이브 세션 화면 — body 내 인라인 이니셜라이저가 타입체커 시간 한계를 넘겨 분리.
    ///   종목/설정은 세션 스냅샷 사용(세션 중 iPhone 동기화로 화면·흐름이 바뀌지 않게).
    private var freediveActiveScreen: some View {
        let s = freediveSessionSettings
        // v2.0 (UX): 야드 풀은 m로 환산해 기록(저장 단위는 항상 m — 1yd = 0.9144m). 표시는 원 단위.
        let poolMeters = Double(s.dynPoolLength) * (s.dynPoolLengthIsYards ? 0.9144 : 1.0)
        // v2.0 (P1 오탐 수정): 수면 대기/휴식 중 staleness는 정상(Apple: 수면에선 depth 샘플 없음·
        //   정지 시 업데이트 중단 가능) — 잠수/수영 중일 때만 '신호 없음'(적색)으로 표시.
        // 잠수/수영 중 수심이 5 s 넘게 새 측정을 받지 못하면 '늦음'(주의색, 숫자는 그대로) — 끊김 판정(isUnavailable)이
        // 서기 전에도 다이버가 붙잡힌 값임을 안다. 스쿠버는 SENSOR DELAY 칩이 같은 isStale을 알린다.
        let depthSignal = FreediveDisplayRules.depthSignal(
            isUnavailable: sensorManager.isUnavailable,
            isStale: sensorManager.isStale,
            attemptActive: freediveEngine.phase == .diving || freediveEngine.isManualDiveActive)
        let signalAvailable = depthSignal != .lost
        let signalDelayed = depthSignal == .delayed
        // v1.1.7 (2026-09): 오너 시안(FREEDIVING COMPUTER)의 계기 3페이지 + 제어 1페이지 크라운 페이저.
        //   제어 화면(FreediveMainScreen)은 그대로 한 페이지로 편입된다 — STA/DYN은 타이머를 사람이
        //   눌러 시작·정지하므로 제어가 사라지면 종목 자체가 성립하지 않는다.
        return FreediveReferencePager(
            engine: freediveEngine,
            discipline: freediveSessionDiscipline,
            depthUnit: settingsManager.settings.depthUnit,
            temperatureUnit: settingsManager.settings.temperatureUnit,
            heartRate: sensorManager.hasRealHeartRateSample && heartRate > 0 ? heartRate : nil,
            waterTemperature: freediveDisplayWaterTemp,
            poolLength: poolMeters,
            poolIsYards: s.dynPoolLengthIsYards,
            staTargetSeconds: s.staTargetTime,
            dynTargetDisplay: Double(s.dynTargetDistance),
            isWaterLockActive: freediveWaterLockActive || osWaterLockActive,
            // v1.1.7 (2026-09, 실기기 전 점검): 수심 종목의 기본 화면은 계기 0페이지다. 신호가 끊기면
            //   그 화면의 큰 수심 숫자가 마지막 값에 얼어붙는데, 종전에는 표시가 흰색 그대로여서
            //   다이버가 스테일임을 알 방법이 없었다(신호 표시는 제어 페이지에만 있었다).
            isDepthSignalAvailable: signalAvailable,
            isDepthSignalDelayed: signalDelayed
        ) {
            freediveControlScreen(poolMeters: poolMeters, signalAvailable: signalAvailable, signalDelayed: signalDelayed)
        }
    }

    /// 시안 히어로의 TEMP 셀 값(℃, 정수). **없으면 nil** — 계기에 추정치를 사실처럼 적지 않는다.
    ///   수심 종목은 로그에 저장하는 것과 같은 추정기 값(temp)을 쓰고, STA/DYN/DNF는 수심이 없어
    ///   추정이 불가하므로 센서 수온이 신선할 때만 표시한다(updateFreediveTemperatureManual과 동일 규칙).
    ///   v2.0.1 (감사 3라운드 F060): 수심 종목도 센서 수온이 신선할 때만 표시한다. 종전의 `temp > -50` 분기는
    ///   추정기 값(24 °C 앵커)을 돌려줘 이 nil 계약에 도달할 수 없었다 — 센서가 없는 다이브에 24 °C가 사실처럼 찍혔다.
    private var freediveDisplayWaterTemp: Int? {
        guard let sensorTemp = sensorManager.sensorWaterTemperature,
              sensorManager.hasFreshSensorTemperature else { return nil }
        return Int(sensorTemp.rounded())
    }

    /// 프리다이브 제어 페이지 — 타이머 토글·랩 입력·세션 종료. 페이저의 한 페이지로 마운트된다.
    private func freediveControlScreen(poolMeters: Double, signalAvailable: Bool, signalDelayed: Bool) -> some View {
        let s = freediveSessionSettings
        return FreediveMainScreen(
            engine: freediveEngine,
            depthUnit: settingsManager.settings.depthUnit,
            discipline: freediveSessionDiscipline,
            depthStyle: s.depthStyle,
            onToggleTimer: { toggleFreediveManualTimer() },
            onEndSession: { endFreediveSession() },
            onSetLaps: { laps in
                // DYN/DNF 랩 입력 → 거리 = 풀길이 × 랩 (실측 입력만 기록 — 목표값 저장 금지)
                freediveEngine.setLapsForLastDive(laps, poolLength: poolMeters,
                                                  poolIsYards: s.dynPoolLengthIsYards)
            },
            targetDepth: s.targetDepth,
            maxDiveTime: s.maxDiveTime,
            staTargetTime: s.staTargetTime,
            dynTargetDistance: s.dynTargetDistance,
            dynPoolLength: s.dynPoolLength,
            dynPoolIsYards: s.dynPoolLengthIsYards,
            capturesDepth: freediveDepthCaptureEnabled,
            isDepthSignalAvailable: signalAvailable,
            isDepthSignalDelayed: signalDelayed,
            isWaterLockActive: freediveWaterLockActive,
            // 페이저의 페이지 점(하단 ~10pt)이 이 화면의 버튼 도크 위에 겹치지 않게 비운다.
            extraBottomInset: 11,
            // v1.1.7: 10Hz 스트림을 그대로 넘겨 이 화면만 100ms로 갱신(부모는 1Hz 유지).
            depthStream: vm.liveDepthStream
        )
    }

    var body: some View {
        ZStack {
            if effectiveDiveMode == .freedive {
                // ── v1.2: 프리다이빙 모드 — 전용 화면 (스쿠버 NDL/감압 레이아웃과 완전 분리) ──
                // v2.0: 종목/설정은 세션 스냅샷 사용(세션 중 iPhone 동기화로 화면·흐름이 바뀌지 않게).
                if freediveEngine.sessionActive && freediveSessionActive {
                    // v2.0: 파라미터가 많아 타입체커 한계에 걸리므로 헬퍼로 분리(freediveActiveScreen).
                    freediveActiveScreen
                    // 시스템 AOD가 이미 밝기를 낮춘다. 수중 잠수 중 추가 감광은 최소화해 핵심 수심/시간을
                    // 읽을 수 있게 하고, 수면 대기에서는 기존 배터리·번인 보호 수준을 유지한다.
                    .opacity(isLuminanceReduced
                             ? (freediveEngine.phase == .diving ? 0.80 : 0.60)
                             : 1.0)
                    .saturation(isLuminanceReduced
                                ? (freediveEngine.phase == .diving ? 0.90 : 0.75)
                                : 1.0)
                } else {
                    FreediveSessionStartupScreen(
                        discipline: settingsManager.settings.freediveDiscipline,
                        depthStyle: settingsManager.settings.freediveSettings.depthStyle,
                        statusText: freediveStartupStatusText,
                        isBlocked: freediveStartupBlocked,
                        // v1.1.7 (2026-09, 출시 감사 P2): 여기서 endFreediveSession을 부르면
                        //   freediveEngine.endSession()이 clearInProgress()로 **크래시 스냅샷을 지운다**.
                        //   이 화면은 세션이 아직 시작되지 못한 상태(권한/센서 차단)라 지울 것이 없고,
                        //   지워지는 것은 직전 실행에서 중단된 잠수(freediveDiveInProgress_v1)뿐이다 —
                        //   22 m 잠수 도중 앱이 죽고 재실행에서 차단 화면이 떴을 때 '취소'가 그 잠수를
                        //   영구히 없앴다. 세션 미시작이면 화면만 닫는다(복구 블롭 보존).
                        onCancel: { cancelFreediveStartup() }
                    )
                }
            } else if isLuminanceReduced {
                // ── Always On (손목 내림) — 메인 화면과 동일 레이아웃, 밝기만 감소 ──
                // v1.1.6: 센서 상실 hold(NO SENSOR) 중엔 AOD(손목 내림)에서도 지시 화면을 노출한다 —
                //   기존엔 wrist-up(scubaUltraDiveComputerView)일 때만 보여, 손목 내린 다이버는 10초 햅틱만 받고
                //   '상승하라' 시각 지시를 놓쳤다. (10초 간격 위험 햅틱은 그대로 유지)
                // v2.0 (2026-09, 실기기 확인): **응답을 요구하거나 안전을 알리는 모달은 AOD에서도 그린다.**
                //   종전에는 이 분기가 sensorLostHoldActive 하나만 보고 나머지를 통째로 건너뛰었다.
                //   그래서 손목을 내린 다이버에게 다음 둘이 보이지 않았다:
                //     · diveEndConfirmationView — 60초 자동 종료 카운트다운이 도는 창이다. 안 그리면
                //       응답할 기회 없이 시간이 흐른다. 위 v1.1.6이 sensorLostHoldView를 넣은 것과 같은 이유다.
                //     · decoViolationAlertView — 감압 의무 미완 수면 도달 경고. 다이버가 시각적으로
                //       확인해야 할 사실이고, 하필 이 상태에서 손목이 내려가 있을 확률이 높다
                //       (finalize가 HK 콜백 ≤10초 안에서 돌고 그때는 워터락 중이다).
                //   순서는 메인 분기(scubaUltraDiveComputerView)의 우선순위와 같게 유지한다.
                //
                //   부작용 검토: 두 뷰 모두 .onAppear에 타이머 무장이 없다. 감압 위반의 8초 자동 해제는
                //   세팅 지점(finalize)에 있고(.onAppear는 햅틱만) — 그 이동 자체가 "AOD에서는 이 뷰가
                //   생성되지 않는다"를 근거로 한 v2.0 수정이었다. 이제 AOD에서도 생성되므로 그 근거는
                //   약해지지만 타이머를 되돌리지는 않는다: 세팅 지점 무장이 어느 경로에서도 정확하다.
                //
                //   여기 넣지 않은 것들(splash / waterlockReleased / summary / SURFACE)은 응답을
                //   요구하지 않거나 손목을 올려야 도달하는 상태다. 다만 다이브 종료 후 AOD가 계속
                //   다이브 계기를 그리는 문제(요약·NO-FLY 대신)는 남아 있다 — 오너 판단 대기.
                if sessionController.sensorLostHoldActive && !sessionController.sensorLostHoldOverlayCollapsed {
                    sensorLostHoldView
                } else if showDiveEndConfirmation {
                    diveEndConfirmationView
                } else if showDecoViolationAlert {
                    decoViolationAlertView
                } else {
                    aodMainView
                }
            } else {
                // ── 스쿠버 모드 — 고정 상단 + Digital Crown 하단 전환 ──
                scubaUltraDiveComputerView
            }
        }
        // 스쿠버 모드: 상하 safe area 확장 — 좌상단 빈공간 활용 + 하단 잘림 방지
        .ignoresSafeArea()
        // v2.0.1 (감사 3라운드 F015): 세션 시작 상류의 프리다이브 안전 고지(FreediveSafetyNoticeGate).
        //   ⚠️ .alert를 이 체인에 직접 붙이면 body 전체가 타입 검사 한계를 넘는다 — 수식어 구조체로 뺐다.
        .modifier(FreediveSafetyNoticeGate(isPresented: $showFreediveSafetyNoticeGate) {
            FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)
            beginFreediveSession(startWorkout: freediveSafetyGateStartWorkout)
        })
        // ── Ready Mode 오버레이 (ZStack 레벨 — 스쿠버/프리다이빙 모두 커버) ──
        .overlay {
            if isReadyMode && !isDiving {
                readyModeOverlayView
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: isReadyMode)
            }
        }
        // ── 2.2: 프리다이브 정보 알림 배너(수심·시간 표지, 목표, 휴식) ──
        //   (리뷰) **이 자리여야 한다** — 아래의 전체 화면 'NO DEPTH SENSOR'와 세션 종료 확인보다 먼저 붙여야 그것들이
        //   이 배너를 덮는다. 첫 판은 종료 확인 뒤에 붙어, 긴 로케일에서 줄바꿈된 '백업 컴퓨터로 상승' 지시와 LAST DEPTH 위에
        //   검정 캡슐이 그려질 수 있었다. 경고 배너(warn/danger)가 떠 있으면 그리지 않는다(info 배너는 위, 이것은 아래 — 공존).
        .modifier(FreediveAlertCueOverlay(
            cue: (effectiveDiveMode == .freedive && !freediveWarningBannerShown) ? freediveCue : nil,
            accent: FreediveAccent(freediveSessionDiscipline).color))
        // ── 2.2 (§12): 'Depth readings resumed' — 같은 아래 밴드, 같은 이유로 전체 화면 경고·종료 확인보다 먼저 붙는다(그것들이 덮는다).
        .modifier(WorkoutRestoredOverlay(isVisible: workoutRestoredVisible))
        // 마지막으로 수락한 수심이 DepthAvailabilityPolicy의 overlay 임계보다 낡았을 때만 숫자를 가린다.
        // 그 전에는 낡은 값이라도 숫자를 보이고 SENSOR DELAY·SENSOR LOST가 낡은 정도를 알린다. 감압 계산은 마지막 수심으로 계속 돈다.
        .overlay {
            // v2.0.1: 오버레이와 .failure 햅틱(onChange(of: depthAvailability))이 **같은 술어**를 쓴다 —
            //   depthUnavailableWarningApplies 참조. 둘이 따로 놀아 햅틱만 울리던 경로들이 있었다.
            if sensorManager.depthAvailability.isUnavailable,
               depthUnavailableWarningApplies,
               !showDiveEndConfirmation {
                transientDepthUnavailableView
            }
        }
        // ── Phase 5 (§D-2): Ready 중 다이브 브리프 칩 — 표시 전용(설정 자동 적용 없음, TTL 24h) ──
        .overlay(alignment: .bottom) {
            if UIRenewal.phase5DiveBrief, isReadyMode, !isDiving,
               let brief = connectivity.pendingDiveBrief, brief.isFresh() {
                let currentO2 = settingsManager.tankConfig.oxygenPercent
                let currentGFLow = Int((settingsManager.settings.conservativeLevel.gfLow * 100).rounded())
                let currentGFHigh = Int((settingsManager.settings.conservativeLevel.gfHigh * 100).rounded())
                let gasMismatch = brief.gasO2Percent != currentO2
                let gfMismatch = brief.gfLow != currentGFLow || brief.gfHigh != currentGFHigh
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text("BRIEF")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(SlateColors.current)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text("\(depthStr(brief.targetDepth))\(depthSymbol)·\(brief.bottomTimeMin)min·\(brief.gasLabel)·GF\(brief.gfLow)/\(brief.gfHigh)")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(SlateColors.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    // P1-5: 표시 전용 명시 + 실제 설정 불일치 경고 — 브리프가 적용된 것처럼 오인 금지.
                    HStack(spacing: 4) {
                        Text("PLAN ONLY · NOT APPLIED")
                            .font(.system(size: 8, weight: .black))
                            .foregroundColor(SlateColors.textDim)
                        if gasMismatch {
                            Text("≠ GAS \(currentO2 <= 21 ? "AIR" : "EAN\(currentO2)")")
                                .font(.system(size: 8, weight: .black))
                                .foregroundColor(SlateColors.caution)
                        }
                        if gfMismatch {
                            Text("≠ GF\(currentGFLow)/\(currentGFHigh)")
                                .font(.system(size: 8, weight: .black))
                                .foregroundColor(SlateColors.caution)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(SlateColors.surface.opacity(0.95))
                .clipShape(RoundedRectangle(cornerRadius: SlateRadius.container))
                .padding(.bottom, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(String(format: "a11y.vnext.brief_format".localized,
                                                "\(depthStr(brief.targetDepth))\(depthSymbol)",
                                                brief.bottomTimeMin, brief.gasLabel,
                                                "\(brief.gfLow)/\(brief.gfHigh)")))
            }
        }
        // ── 프리다이브 세션 종료 확인 (워터락 해제 트리거) ──
        // 페이저의 어느 페이지에 있든 떠야 하므로 화면 전체 오버레이다(제어 페이지의
        // confirmationDialog는 그 페이지에 있을 때만 열 수 있다).
        // v1.1.7 (2026-09, 실기기 전 감사): 확인창이 떠 있는 동안 뒤 화면을 접근성 트리에서
        //   감춘다. 종전에는 VoiceOver 포커스가 어두워진 뒤쪽으로 넘어가 타이머 시작/정지
        //   버튼까지 활성화할 수 있었다 — 화면은 '종료할까요?'인데 다른 동작이 실행된다.
        .accessibilityHidden(effectiveDiveMode == .freedive && showFreediveEndPrompt)
        .overlay {
            if effectiveDiveMode == .freedive, showFreediveEndPrompt {
                freediveEndPromptOverlay
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: showFreediveEndPrompt)
            }
        }
        // ── 프리다이브 안전 이벤트 시각 배너 (햅틱과 함께, 수중/운동 중 시각 피드백) ──
        .overlay(alignment: .top) {
            if effectiveDiveMode == .freedive, let banner = freediveBanner {
                freediveBannerView(banner)
                    .padding(.top, 30)
                    .padding(.horizontal, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.25), value: freediveBanner)
            }
        }
        // v3.4 R5+R6: 통합 경고 배너 스택 — 알람이 항상 위(우선순위), 배터리는 아래
        // 이전: 두 overlay가 같은 .top position 사용 → 배터리 배너가 중요 알람 가림
        //      + padding(.top, 2)로 시스템 시계(55pt safe area) 충돌
        // 수정: 단일 VStack으로 우선순위 스택 + padding(.top, 32)로 시계 영역 회피
        .overlay(alignment: .top) {
            // v4.0.8 (audit fix M1): 배너 z-order 명시적 정의 + Safety stop incomplete UI (U5).
            //   우선순위: Ceiling 위반 / 알람 (이미 alarmBanner.level 로 정렬) > Safety incomplete > 배터리.
            //   isDiving 가드 제거: incomplete 배너는 surfacing 진입 직후에 떠야 하므로 phase 무관 표시.
            VStack(spacing: 4) {
                // 1순위: 알람 배너 (안전 치명적 — 항상 위, diving phase 한정)
                // v5 r (2026-05-28): V5 NEW 모드에서는 사용자 요청으로 batch banner 숨김.
                // 안전 정보는 햅틱 + ASC RATE/NDL 색상 변화 + 수심 영역 강조로 전달됨.
                if isDiving && alarmBanner.level >= .warning && !alarmBanner.message.isEmpty
                   && settingsManager.activeDisplayConfig.useLegacyDiveLayout {
                    alarmBannerTappable
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(3)
                }
                // v1.1.4 (2026-06, 사용자 요청): V5 NEW 레이아웃의 알람 원인 칩(메인+aux)은 상단 오버레이에서
                //   제거하고 MAX 줄 우측 소형 칩(ScubaMainScreenV2.alarmCauseCode)으로 이동했다. 상단 중앙 칩이
                //   큰 DEPTH 숫자를 덮던 문제 때문. 원인 식별은 MAX 줄 칩 + 수심/NDL/ASC 색상 변화 + 햅틱으로.
                // 2순위: Safety Stop Incomplete (surfacing 시 5초간) — U5
                // v2.1 (2026-09-22, 전체 점검): 클래식 전용 — 형제 배너(알람 · 배터리)처럼 레이아웃 게이트를 건다. 이 배너만
                //   게이트가 없어 채워진 주황 타일이 V5 히어로의 DEPTH 라벨 행과 수심 숫자를 5초간 덮었다(채워진 타일 금지).
                //   V5는 알람 원인 칩('STOP MISSED', tick1s의 상승 엣지 → showV5AuxAlarm)으로 같은 순간을 알린다.
                if alarmEngine.safetyStop.showIncompleteBanner && settingsManager.activeDisplayConfig.useLegacyDiveLayout {
                    safetyStopIncompleteBanner
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(2)
                }
                // 3순위: 배터리 경고
                // v2.0.1 (감사): V5에서는 타일 배너를 그리지 않는다(채워진 타일 금지·시계 영역 침범 금지) — 원인 칩으로 간다.
                if isDiving && showBatteryWarning && settingsManager.activeDisplayConfig.useLegacyDiveLayout {
                    batteryWarningBanner
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(1)
                }
                // 4순위: 액션 버튼 차단 사유 toast (M8)
                if let toast = blockReasonToast {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 12, weight: .bold))
                        // v2.1 (2026-09-22, 전체 점검): 두 줄 제한이 영어에서도 문장 뒤를 잘랐다 — 지금은 'No new depth below 20 ft —
                        //   use your backup computer.'지만 그때는 'workout failed. Use your backup…'처럼 **잘린 쪽이 행동 지시**였다. 줄 수는 WatchTopBannerText가 정한다.
                        Text(toast)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(WatchTopBannerText.toastLines)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(Color.red.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    // 2.2 리뷰: Datum 클래식에서도 종전 자리(위끝 y 20 · 좌우 여백 4) — 스택의 y 17·좌우 0은 Datum 배너의 것이다.
                    .modifier(DatumClassicToastPlacement(active: datumClassicBanners))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(0)
                }
                // 5순위: v1.2 (2026-06 P0): HealthKit OFF 영구 사전 안내 — idle/pre-dive에서만 표시.
                //   입수 전 사용자가 HK를 켜야 함을 인지하도록(차단 토스트는 시작 시도 시 3초만 뜸).
                //   !isDiving && !isReadyMode 가드로 수중 in-dive 레이아웃(불가침)은 절대 건드리지 않음.
                if scubaHealthKitMissing && !isDiving && !isReadyMode {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.slash.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("predive.healthkit_off_hint".localized)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(WatchTopBannerText.toastLines)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(Color.orange.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .modifier(DatumClassicToastPlacement(active: datumClassicBanners))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(0)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: blockReasonToast)
            .animation(.easeInOut(duration: 0.25), value: alarmBanner.message)
            .animation(.easeInOut(duration: 0.3), value: showBatteryWarning)
            .animation(.easeInOut(duration: 0.3), value: alarmEngine.safetyStop.showIncompleteBanner)
            // v1.1.4 (2026-06): 상단 헤더 행 유지(총 6pt = 이 4 + 칩 자체 2).
            //   ★ 이전 실험(116)은 칩을 하단으로 내렸다가 오히려 DECO/안전정지 카드(캔버스 y178~229,
            //     안전정지 인라인 카드는 y109~231로 하단 대부분)를 덮어 더 심각한 가림 발생(사용자 리포트).
            //   V5 캔버스(205×251)는 [상단=큰 DEPTH 숫자 y23~111] + [하단=DECO/안전정지 카드 y109~231]로
            //   꽉 차 '중간 빈 간격'이 존재하지 않는다(특히 안전정지 시). 따라서 알람 원인 칩이 수심 숫자와
            //   하단 카드를 '둘 다' 피할 수 있는 유일한 위치는 상단 헤더('DEPTH m / DECO / 시계') 행뿐이다.
            //   칩은 가로 중앙 정렬 + 소형(캡슐)이라 이 행에서 시계와 겹치지 않고 숫자도 비가림(주석 L2774~).
            // 2.2 (fix/classic-truncation): 클래식(Datum OFF)에서는 스택을 캔버스 좌표 y 20에 고정한다(안전 영역 무시) — 클래식 배너의
            //   첫 줄은 시계 왼쪽, 둘째 줄은 시계 아래여야 하고 그 경계가 안전 영역 높이에 따라 흔들리면 안 된다(ClassicTopBannerLayout).
            //   울트라 3에서 종전 위치(안전 영역 16 + 4)와 같은 y 20이라 같은 스택의 토스트는 그대로다. V5는 종전 값(4, 무시 없음).
            // 2.2 (추가 결정 5 · 리뷰): Datum 클래식은 y 17(Datum 배너의 첫 줄 자리) · 좌우 여백 0이고, 토스트·안내는 DatumClassicToastPlacement로
            //   종전 자리(y 20 · 좌우 4)에 선다 — 좌우 안전 영역은 Datum 배너만 제 몸에서 무시한다(classicTopBannerIgnoredEdges 주석).
            .padding(.top, classicTopBannerStackTop)
            .padding(.horizontal, classicTopBannerStackHorizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: classicTopBannerIgnoredEdges)
        }
        // ── 권한 거부 오버레이 (실기기 전용) ──
        // 시뮬레이터에서는 권한 시스템이 다르게 동작하므로 #if로 격리.
        // 프로덕션(실기기)에서는 정상적으로 권한 거부 시 오버레이 표시.
        .overlay {
            #if !targetEnvironment(simulator)
            if !isDiving && !freediveSessionActive && sensorManager.sensorReadiness.needsPermissionOverlay {
                PermissionDeniedOverlay(
                    readiness: sensorManager.sensorReadiness,
                    // v1.2 (2026-06 P0 개인정보): HK OFF면 권한 재요청을 발화하지 않음(미사용 의사 존중).
                    //   재활성 시에는 권한만 다시 묻고 끝내지 않고 센서/프리다이브 세션까지 실제 재개한다.
                    onRetry: { retrySensorPermissionsFromOverlay() },
                    // v2.1 (2026-09-22, 전체 점검): 닫기. 거부 후 HealthKit은 권한 시트를 다시 띄우지 않아 재시도만으로는
                    //   빠져나갈 수 없었고, 불투명 카드가 프리다이브 시작 화면의 취소 버튼까지 덮었다.
                    onBack: permissionOverlayBackAction
                )
            }
            #endif
        }
        .onChange(of: settingsManager.settings.conservativeLevel) { _, newLevel in
            // v4.0.8 (audit fix): 다이빙/Ready 중 GF 변경은 진행 중인 다이빙에 적용하지 않음.
            //   사유: 조직 부하는 옛 GF 가정으로 누적됐는데 GF만 바꾸면 NDL이 점프하거나
            //   감압 의무가 한순간 사라져 보일 수 있음 — diver safety 위협.
            //   새 GF는 다음 다이빙 시작 시점(performDiveStartInitialization)에 1회 확정 적용됨.
            //   (Ready→diving은 같은 DiveMainView 마운트라 onAppear 미재발화 — 시작 초기화가 담당.)
            guard !isDiving && !isReadyMode else {
                addLog("⚙️ GF change deferred to next dive: \(Int(newLevel.gfLow*100))/\(Int(newLevel.gfHigh*100))")
                return
            }
            gfLow = newLevel.gfLow
            gfHigh = newLevel.gfHigh
            addLog("⚙️ GF updated: \(Int(newLevel.gfLow*100))/\(Int(newLevel.gfHigh*100))")
        }
        .onChange(of: settingsManager.settings.enableHealthKit) { _, enabled in
            // v1.2 (2026-06 P0 개인정보): HK 토글이 런타임에 꺼지면(주로 iPhone push 수신)
            //   이미 실행 중인 HK READ 쿼리(수심/심박/수온)+워치독을 즉시 정지한다.
            //   기존 START-가드는 '미시작'만 보장하므로 세션 중 OFF는 여기서 STOP까지 처리.
            //   CM 수심(~6m, 비-HK)·deco 엔진은 불침범. ON 전환은 reader+워치독을 즉시 복구.
            // v1.2 (2026-06 P0 regression fix): 다이빙/Ready 중 OFF 전환은 HK 깊이 쿼리를 종료하지 않는다.
            //   진행 중 종료 시 수심이 CM ~6m 캡에 동결돼 deco/NDL 과소보수(비안전). WatchSettingsManager가
            //   세션 중 enableHealthKit을 보존하므로 보통 이 분기는 안 타지만, 다른 경로로 세션 중 false가
            //   들어와도 여기서 한 번 더 막는다. 켜는 전환과 수면(비다이빙) OFF는 그대로 적용.
            guard enabled || (!isDiving && !isReadyMode) else {
                addLog("⚙️ HealthKit OFF deferred — dive/Ready active (HK reads kept alive)")
                return
            }
            sensorManager.applyHealthKitEnabled(enabled)
            addLog(enabled ? "⚙️ HealthKit enabled" : "⚙️ HealthKit disabled — HK reads stopped")
        }
        .onChange(of: settingsManager.settings.waterType) { _, newType in
            // v1.2 (2026-06 실사용 잔여): GF와 동일 게이트 — 다이빙/Ready 중 수신된 해수/담수 변경은
            //   즉시 적용하지 않는다. 즉시 적용하면 표시 수심·deco 입력이 한 틱에 ~2.5% 점프해
            //   '진행 중 감압 계산 불변' 원칙(CLAUDE.md)에 어긋남.
            //   적용 시점: 다음 다이빙 시작 1회(performDiveStartInitialization). Ready→diving은 같은
            //   DiveMainView 마운트라 onAppear가 재발화하지 않으므로, 시작 초기화에서 확정한다.
            guard !isDiving && !isReadyMode else {
                addLog("⚙️ Water type change deferred to next dive: \(newType.rawValue)")
                return
            }
            applyWaterType(newType)
        }
        .onAppear {
            guard !isInitialized else { return }
            isInitialized = true

            // v1.1.6: 미완료(크래시/재부팅) 프리다이브 세션 복구 — 스쿠버 수중-재부팅 복구와 대칭.
            recoverOrphanFreediveSessionIfNeeded()

            // 📸 프로모 캡처 모드(DEBUG + -promoDepth/-promoFreedive): 위치/GPS 시작을 건너뛴다 —
            //   캡처엔 GPS가 불필요하고, 시뮬레이터 위치 권한 시트가 다이브 화면을 가리기 때문.
            #if DEBUG
            let promoCapture = ProcessInfo.processInfo.arguments.contains("-promoDepth")
                || ProcessInfo.processInfo.arguments.contains("-promoFreedive")
            #else
            let promoCapture = false
            #endif

            // ── Phase 1: 상태 복원 (권한 불필요) ──
            restorePersistedDiveState()
            loadLastSessionIfAny()
            setupNotificationObserver()
            installDiveScreenHooks()
            setupSessionController()
            // v1.1.7 (2차 감사): setupSessionController → restoreFromPersistence의 stale(>12h) 분기가
            //   NoFlyEngine.registerUnfinalizedDive로 noFlyUntilTimestamp를 '새로' 쓸 수 있는데,
            //   그 위 restorePersistedDiveState는 이미 지나간 뒤라 vm.noFlyUntil이 비어 있다.
            //   → 이 시점에 다시 채택(더 늦은 값만). 채택하지 않으면 이후 persistDiveState가 0으로 덮어써
            //     방금 등록한 잔여 비행금지가 소거된다.
            adoptPersistedNoFlyIfLater()

            // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치(수심계 6 m 한계·수심계 없음)에서 스쿠버 모드로 마운트됐고,
            //   위 복원이 살아 있는 스쿠버 상태(다이브·Ready·센서 상실 hold·수중 재부팅 복구)를 만들지 않았으면 여기서 닫는다 —
            //   40 m 눈금의 idle 계기와 그 FSM을 돌리지 않고 런처의 설명 카드로 돌아간다. 복원 **뒤**에 판정하므로
            //   복구할 다이브가 있으면 절대 닫지 않는다(진행 중 상태는 끊지 않는다). 런처·액션 버튼·물속 마운트·로그북이
            //   먼저 막으므로 보통은 도달하지 않는 안전망이다.
            if WatchDepthCapability.closesIdleScubaView(
                mode: effectiveDiveMode,
                capability: WatchDepthCapability.current,
                liveScubaState: isDiving || isReadyMode
                    || sessionController.sensorLostHoldActive || sessionController.pendingUnderwaterRecovery) {
                addLog("🚫 Scuba view closed — this watch does not offer scuba (\(WatchDepthCapability.current.rawValue))")
                UserDefaults.standard.set(false, forKey: "LaunchInReadyMode")
                _ = UnderwaterAutoMount.consumePendingUnderwaterReadyArm()
                NotificationCenter.default.post(name: .ExitDiveView, object: nil)
                return
            }

            // Estimated Dive Route — 입수 GPS 사전 확보 시작
            if !promoCapture { DiveRouteLocationManager.shared.prepareEntry() }

            // ── Phase 2: 설정 적용 ──
            let cl = settingsManager.settings.conservativeLevel
            gfLow = cl.gfLow
            gfHigh = cl.gfHigh

            // 해수/담수 밀도 적용
            applyWaterType(settingsManager.settings.waterType)

            #if os(watchOS)
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            batteryLevel = max(0, WKInterfaceDevice.current().batteryLevel)
            #endif

            // ── Phase 3: 권한 → 센서 (순차) ──
            // v1.2 (2026-06 P0 개인정보): HK 비활성(사용자 설정)이면 HK 권한 시트를 띄우지 않는다.
            //   START-가드가 HK 쿼리를 막더라도 onAppear에서 권한 요청을 발화하면 'HK 미사용' 의사에 어긋남.
            //   단, CM 수심(WaterSubmersionManager, 비-HK ~6m)·GPS 시작은 이 클로저가 유일한 onAppear 진입점이므로
            //   조기 return 시 CM 수심/자동입수·다이브루트가 통째로 죽는다 → 여기서 직접 시작해 보존한다.
            //   비-실센서(시뮬/디버그) 경로는 startMonitoring()이 readiness 가드를 통과하므로 함께 시도.
            //   재활성 시 다음 onAppear(또는 권한 오버레이 재시도)에서 권한 요청 가능(HK-on 흐름 불변).
            guard settingsManager.settings.enableHealthKit else {
                diveLog("ℹ️ HealthKit 비활성 — onAppear 권한 요청 생략. CM 수심/GPS만 시작")
                if !sensorManager.isUsingRealSensors {
                    sensorManager.startMonitoring()
                    sensorManager.startHeartRateSensor()
                } else {
                    sensorManager.startCoreMotionDepthProcessingOnly()
                }
                #if os(watchOS)
                if !PromoCapture.isActive { WaterSubmersionManager.shared.start() }
                if !promoCapture { diveLocationManager.startUpdating() }
                #endif
                // v1.1.4 (2026-07, 실사용 감사 HIGH / v1.2 게이트 대비): HK-off + 프리다이브 모드면 아래
                //   requestPermissions completion의 프리다이브 세션 init(엔진 startSession/런타임/워크아웃,
                //   L990~)이 통째로 건너뛰어져 '화면은 프리다이브인데 세션·수심(>6m)·경보가 없는' 무경고
                //   상태였다. 스쿠버 HK-off 차단과 동일하게 명시 안내를 띄운다(세션은 시작하지 않음 — 현재
                //   게이트 OFF라 도달 불가; v1.2 출시 전 STA/DYN 비-HK 허용 여부 재설계는 freedive_plan 참조).
                // v2.0 (P1 정책 확정): HK-off에서 종목별 분기 —
                //   · 수심 종목(CWT/CWTB/FIM): 차단. >6m 수심은 다이브 워크아웃이 필요해 세션이 무의미/무경고 위험.
                //     안내도 스쿠버 문구가 아닌 프리다이브 전용 문구로 명확화.
                //   · STA/DYN/DNF(수동 타이머): 워크아웃 없이 허용 — 타이머·랩 기록은 HK와 무관.
                //     (HR/센서 수온만 미수집 — 세션 로그에는 수온 nil로 정직 기록.)
                if effectiveDiveMode == .freedive {
                    if settingsManager.settings.freediveDiscipline.usesDepthSensor {
                        addLog("🚫 HealthKit OFF — depth freedive blocked (>6m depth needs the dive workout)", haptic: .failure)
                        showBlockToast("toast.healthkit_required_freedive_depth".localized)
                    } else {
                        beginFreediveSession(startWorkout: false)
                    }
                }
                // v2.1 (2026-09-22, 전체 점검): Start SCUBA 카드·액션 버튼의 Ready 요청(LaunchInReadyMode)을 이 분기에서도
                //   소비한다. 종전에는 아래 requestPermissions 완료 클로저만 플래그를 읽어, HK가 꺼져 있으면 요청이 조용히
                //   버려지고 0 m 계기판만 남았다 — '왜 시작되지 않는지'를 말하는 HK 토스트(enterReadyMode의 거절)도 뜨지 않았다.
                //   enterReadyMode는 HK 꺼짐을 거절하며 토스트를 띄운다(Ready에는 들어가지 않는다). 탈출은 idle 탈출구가 맡는다.
                let shouldLaunchReady = UserDefaults.standard.bool(forKey: "LaunchInReadyMode")
                UserDefaults.standard.set(false, forKey: "LaunchInReadyMode")
                let armedByUnderwaterMount = UnderwaterAutoMount.consumePendingUnderwaterReadyArm()
                if shouldLaunchReady && !isReadyMode && !isDiving && effectiveDiveMode == .scuba {
                    enterReadyMode()
                    vm.readyArmedUnderwater = isReadyMode && armedByUnderwaterMount
                }
                return
            }
            sensorManager.requestPermissions { [self] success in
                // sensorReadiness는 requestPermissions 내부에서 자동 갱신됨
                // .ready / .permissionDenied / .unsupported 중 하나로 전이
                diveLog(success ?
                    "✅ Sensor permissions granted (readiness: \(sensorManager.sensorReadiness.rawValue))" :
                    "⚠️ Sensor permissions denied (readiness: \(sensorManager.sensorReadiness.rawValue))")

                let shouldStartSensors = !sensorManager.isUsingRealSensors ||
                    sensorManager.sensorReadiness == .ready ||
                    sensorManager.sensorReadiness == .debugOnly

                if shouldStartSensors {
                    sensorManager.startMonitoring()
                    sensorManager.startHeartRateSensor()

                    #if os(watchOS)
                    if !PromoCapture.isActive { WaterSubmersionManager.shared.start() }
                    if !promoCapture { diveLocationManager.startUpdating() }

                    // v1.2 (2026-06 실사용 점검): 동작 및 피트니스(CoreMotion) 권한 거부 안내.
                    //   CM 수심이 죽으면 자동 입수 감지(idle/armed→diving 전이)가 전부 무력화되지만
                    //   sensorReadiness는 HK 기준 .ready라 기존 권한 오버레이로는 잡히지 않음.
                    //   차단은 하지 않음(액션 버튼 수동 시작 + 워크아웃 HK 수심은 정상 동작) — 토스트+로그로 탈출구만 안내.
                    if sensorManager.isMotionPermissionDenied {
                        addLog("⚠️ Motion & Fitness denied — CM depth/auto-detect unavailable")
                        showBlockToast("permission.motion.denied.toast".localized)
                    }
                    #endif
                } else {
                    addLog("🚫 Sensor monitoring blocked — \(sensorManager.sensorReadiness.localizedDescription)")
                }

                // 디버그 모드 (설정에서 ON이면 — 온보딩 → 메인 전환 시)
                if settingsManager.debugModeEnabled && !sensorManager.debugModeActive {
                    sensorManager.setDebugMode(true)
                    debugCrownDepth = 0.0
                    sensorManager.setDebugDepth(0.0)
                    addLog("🔧 Debug mode ON (from settings)")
                }

                #if DEBUG
                // 📸 Promo screenshot hook (temporary): force a dive at a given depth, e.g. `-promoDepth 18.5`.
                let promoArgs = ProcessInfo.processInfo.arguments
                if let pi = promoArgs.firstIndex(of: "-promoDepth"),
                   promoArgs.indices.contains(pi + 1) {
                    if !sensorManager.debugModeActive { sensorManager.setDebugMode(true) }
                    let arg = promoArgs[pi + 1]
                    // 📹 `-promoDepth animate` → 실시간 다이브 프로파일 애니메이션(영상 캡처용):
                    //   하강→바닥→상승→안전정지→수면을 매끄럽게 구동. 그 외에는 고정 수심 스냅샷.
                    if arg == "animate" {
                        // 정적 경로와 동일한 1.6s 지연 — 센서 파이프라인(권한 콜백→startMonitoring→
                        // 보간 타이머)이 뜨기 전에 시작하면 초기 피드가 유실될 수 있다.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { startPromoDiveAnimation() }
                        addLog("📹 promoDepth animate — running dive profile")
                    } else if let pd = Double(arg) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { setDebugDepth(pd) }
                        addLog("📸 promoDepth \(pd)m")
                    }
                    // ⚠️ 캡처 프로토콜: 주입 다이빙 중 프로세스를 terminate하면 diveSession.state가
                    //   "diving"으로 영속돼, 다음 실행이 복구 경로(수중 재부팅+센서 상실 추정)로
                    //   NO-SENSOR hold를 띄운다 — 정상 안전 동작이며 캡처 실패 원인. 재캡처 전
                    //   `simctl spawn <udid> defaults delete <bundle> diveSession.state`로 소거할 것.
                }
                // 📸 v1.2: `-promoFreedive [depth|static|dynamic]` → 프리다이빙 모드/종목 강제 (캡처/검증용)
                if let fi = promoArgs.firstIndex(of: "-promoFreedive") {
                    settingsManager.settings.diveMode = .freedive
                    if promoArgs.indices.contains(fi + 1),
                       let disc = FreediveDiscipline(rawValue: promoArgs[fi + 1]) {
                        settingsManager.settings.freediveDiscipline = disc
                    }
                    addLog("📸 promoFreedive \(settingsManager.settings.freediveDiscipline.rawValue)")
                }
                #endif

                // v1.2: 프리다이빙 모드 진입 시 세션 시작 + 설정 동기화 (게이트 경유 — OFF면 진입 안 함)
                if effectiveDiveMode == .freedive {
                    let needsDepth = settingsManager.settings.freediveDiscipline.usesDepthSensor
                    if needsDepth && !shouldStartSensors {
                        // 수심 종목은 실제 워크아웃 수심이 준비되지 않으면 시작하지 않는다. 0m 계기판/무경고
                        // 세션 대신 StartupScreen + 권한 오버레이에서 명시적으로 복구 또는 취소한다.
                        addLog("🚫 Depth freedive blocked — sensor permission/hardware unavailable", haptic: .failure)
                        showBlockToast("toast.healthkit_required_freedive_depth".localized)
                    } else {
                        beginFreediveSession(startWorkout: shouldStartSensors)
                    }
                }

                addLog(sensorManager.isUsingRealSensors ?
                    (shouldStartSensors ? "✅ Real Sensors Active (Ultra)" : "🚫 Real Sensors Blocked")
                    : "⚠️ Simulation Mode")

                if shouldStartSensors {
                    // 대기 시 워크아웃 미생성 — 다이빙 진입(enableWaterLock) 시에만 시작
                    addLog("📋 Sensor monitoring active (no workout)")
                }

                // Quick Launch 처리 (Action Button 온보딩 스킵 + Start SCUBA 카드 진입)
                // v4.0.9: 0.3초 지연 제거 — 진입 즉시 Ready Mode 시각화로 응답성 개선.
                // 센서/state engine 초기화는 setupSessionController 등이 onAppear 같은 frame에서 수행하므로 안전.
                // v4.0.9 b: 플래그 read와 clear를 묶고, 이미 Ready/Diving 중이면 중복 진입 방지.
                let shouldLaunchReady = UserDefaults.standard.bool(forKey: "LaunchInReadyMode")
                UserDefaults.standard.set(false, forKey: "LaunchInReadyMode")
                // v2.1.1 (리뷰 반영): 이 Ready를 물속 마운트가 요청했는가 — 한 번짜리 신호라 무장 여부와 무관하게 여기서 지운다.
                let armedByUnderwaterMount = UnderwaterAutoMount.consumePendingUnderwaterReadyArm()
                // Ready Mode는 스쿠버 전용. 프리다이브는 즉시 세션 시작이라 스쿠버 READY 오버레이/arm을
                // 띄우면 안 됨(Action Button 경로가 모드 무관하게 LaunchInReadyMode를 켜는 케이스 방어).
                if shouldLaunchReady && !isReadyMode && !isDiving && effectiveDiveMode == .scuba {
                    let tc = settingsManager.tankConfig
                    let gasName = tc.tankType == .air ? "Air" : "EAN\(tc.oxygenPercent)"
                    addLog("⚠️ Quick launch: \(gasName) O₂\(tc.oxygenPercent)%, \(String(format: "%.0f", tc.volumeLiters))L, \(String(format: "%.0f", tc.startBar))bar")
                    enterReadyMode()
                    vm.readyArmedUnderwater = isReadyMode && armedByUnderwaterMount
                }
            }
        }
        .onReceive(tick) { _ in
            tick1s()
        }
        .onChange(of: sensorManager.sensorFreshness) { oldValue, newValue in
            guard isDiving || isReadyMode else { return }
            guard oldValue != newValue else { return }

            switch newValue {
            case .live:
                if oldValue != .live {
                    addLog("✅ Sensor updates restored")
                }
            case .delayed(let seconds):
                addLog("⚠️ Sensor updates delayed (\(seconds)s)")
            case .lost:
                addLog("🚨 Sensor updates lost")
            }
        }
        .onChange(of: sensorManager.depthAvailability) { oldValue, newValue in
            guard isDiving || freediveSessionActive else { return }
            guard oldValue != newValue else { return }
            switch newValue {
            case .available:
                if oldValue.isUnavailable { addLog("✅ Live depth restored") }
                // v2.0.1 (출시 게이트 진단): 복구 시각이 있어야 게이트 7의 '벽에서의 거짓 NO DEPTH SENSOR'가
                //   몇 초짜리 순간 결함인지 진짜 상실인지 CSV만으로 구분된다.
                if DiveDebugLogger.shared.isLogging {
                    DiveDebugLogger.shared.event("depth_avail", diagDepthAvailFields(from: oldValue))
                }
            case .handoffPending:
                // 만들어지지 않는 상태다(DepthAvailability 주석). switch를 전수로 두기 위해 남긴다.
                addLog("⚠️ Depth source handoff pending")
            case .unavailable(let reason):
                // v2.0.1 (출시 게이트 진단): 게이트 7 — 출수 직후 벽을 잡았을 때 'NO DEPTH SENSOR'와
                //   .failure가 뜨는지. 오버레이 술어·30 s 감쇠·출수 증거를 같은 줄에 남겨 원인을 바로 읽는다.
                //   case 맨 앞이라 아래 if/else 사슬(SensorWarningScopeTests가 문자열로 고정한다)은 불변.
                if DiveDebugLogger.shared.isLogging {
                    DiveDebugLogger.shared.event("depth_unavail", diagDepthUnavailFields(reason: reason, wasUnavailable: oldValue.isUnavailable))
                }
                // v2.0.1 (감사): 이 햅틱은 AlarmEngine의 sustain·cooldown을 거치지 않는 별도 채널이라 세 가지를 막는다.
                //   1. 사유만 바뀐 전이(.unavailable(a) → .unavailable(b))는 같은 사건이다 — 재알림하지 않는다.
                //   2. 오버레이가 뜨지 않는 상태(프리다이브 수면 휴식·STA, 종료 확인창)에서는 울리지 않는다 —
                //      depthUnavailableWarningApplies 참조. S3(출수 중 SENSOR LOST 완화)를 이 채널이 우회했었다.
                //   3. 30 s 안의 재진입은 오버레이만 다시 띄우고 햅틱은 생략한다(떨림마다 울리지 않도록).
                //      지속되는 상실은 AlarmEngine SENSOR LOST(critical, 3 s 반복 햅틱)가 계속 알린다.
                if oldValue.isUnavailable {
                    addLog("🚨 DEPTH UNAVAILABLE reason → \(reason.rawValue)")
                } else if !depthUnavailableWarningApplies || showDiveEndConfirmation {
                    addLog("ℹ️ Depth unavailable (\(reason.rawValue)) outside the warning scope — logged only")
                } else if let last = lastDepthUnavailableHapticAt, Date().timeIntervalSince(last) < 30 {
                    addLog("🚨 DEPTH UNAVAILABLE (\(reason.rawValue)) — re-entry within 30 s, overlay only")
                } else {
                    lastDepthUnavailableHapticAt = Date()
                    addLog("🚨 DEPTH UNAVAILABLE (\(reason.rawValue)) — use backup and ascend", haptic: .failure)
                }
            }
        }
        .onChange(of: sessionController.workoutStartupFailed) { _, failed in
            // 시작 시리즈의 결과는 Workout 로그에만 남긴다 — 실패해도 화면·햅틱은 조용하다. 재시도는 센서 매니저가 이어 가고,
            // 다이버에게는 권한 한계 아래에서 새 수심이 30 s 넘게 오지 않을 때만 알린다(deepSourceWarningCount — DeepSourceWarning).
            sensorManager.logWorkoutDiagnostic(failed ? "toast_gate" : "toast_clear",
                                               [("diving", isDiving ? "1" : "0"), ("ready", isReadyMode ? "1" : "0"),
                                                ("diveSec", "\(diveSeconds)"), ("scuba", effectiveDiveMode == .scuba ? "1" : "0")])
            if failed {
                let sm = sensorManager
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak sm] in sm?.logWorkoutDiagnostic("after_toast") }
                addLog("ℹ️ Workout start series failed — retrying without an alert")
            }
        }
        .onChange(of: sensorManager.deepSourceWarningCount) { _, _ in
            presentDeepSourceWarning()
        }
        .onChange(of: sensorManager.workoutRestoredNoticeCount) { _, _ in
            // 2.2 (오너 결정 §12): 실패 토스트 뒤 워크아웃이 활성이 됐다(지연 재시작 · 워치독 재무장 · 새 시작 요청).
            presentWorkoutRestoredNotice()
        }
        .onChange(of: sensorManager.hasRecentCMSensorError) { oldValue, newValue in
            guard isDiving || isReadyMode else { return }
            guard oldValue != newValue else { return }

            if newValue, let message = sensorManager.lastCMSensorErrorMessage {
                addLog("🚨 CM sensor error — \(message)")
            } else if oldValue && !newValue {
                addLog("✅ CM sensor feed restored")
            }
        }
        // (foreground/active 전환 시 워터락 재적용 제거 — 사용자가 해제 가능하도록)
        .onReceive(NotificationCenter.default.publisher(for: .ExtendedRuntimeSessionExpiring)) { _ in
            #if os(watchOS)
            // 런타임 세션 만료 시 다이빙/Ready/프리다이브/센서상실 hold 중일 때만 재시작
            // 다이빙 종료 후에는 재시작하지 않음 (워터락 해제 방해 방지)
            // v1.1.4 (2026-07, 실사용 감사): (a) 센서 상실 hold도 keep-alive 대상에 포함 — hold 중 손목
            //   내림으로 앱이 suspend되면 10초 반복 햅틱과 센서복귀 재개(retryRecoveryFromHold) 감시가
            //   멈춘다(HK 워크아웃이 살아있으면 대부분 유지되지만, 워크아웃까지 죽은 최악 케이스 보강).
            //   (b) diving/freedive 브랜치도 Ready와 동일한 백오프(5s 쿨다운+분당 3회 캡) 적용 — 예전엔
            //   무제한 즉시 재시작이라 .sessionInProgress/.suppressedBySystem 반복 실패 시 생성-실패-알림
            //   루프가 시스템 콜백 속도로 돌며 배터리를 태웠다(v1.2 백오프가 Ready에만 적용됐던 잔여).
            //   정상 단발 만료는 첫 시도가 쿨다운을 항상 통과하므로 재시작 지연 없음(동작 동일).
            // v2.1.2 (2026-09-26, 오너 실기기 보고): 착용자가 워터락을 풀면 시스템이 세션을 끝낸다(Apple 문서). 그 순간의 OS 값을
            //   먼저 래치에 넣는다 — 재시작 게이트가 이 해제를 보고, 수면에서는 세션을 다시 시작하지 않는다(재시작 = 자동 재잠금).
            noteOSWaterLockForRuntimeGate(WKInterfaceDevice.current().isWaterLockEnabled)
            if isDiving || freediveSessionActive || isReadyMode || sessionController.sensorLostHoldActive {
                runtimeSession = nil
                runtimeSessionDelegate = nil
                guard runtimeSessionMayStart else {
                    addLog("🔓 Runtime session ended by the wearer's Water Lock release — not restarting at the surface")
                    return
                }
                let stateLabel = isDiving ? "diving"
                    : freediveSessionActive ? "freedive"
                    : isReadyMode ? "ready" : "sensor-lost-hold"
                let now = Date()
                if now.timeIntervalSince(vm.readyRuntimeRestartWindowStartedAt) > readyRuntimeRestartWindow {
                    vm.readyRuntimeRestartWindowStartedAt = now
                    vm.readyRuntimeRestartAttemptsInWindow = 0
                }
                if now.timeIntervalSince(vm.readyRuntimeRestartLastAttemptAt) < readyRuntimeRestartCooldown {
                    diveLog("⚠️ Runtime session restart throttled (\(stateLabel), cooldown) — resumes on next foreground")
                } else if vm.readyRuntimeRestartAttemptsInWindow >= readyRuntimeRestartMaxPerWindow {
                    diveLog("⚠️ Runtime session restart suppressed (\(stateLabel), cap \(readyRuntimeRestartMaxPerWindow)/min) — resumes on next foreground")
                } else {
                    vm.readyRuntimeRestartLastAttemptAt = now
                    vm.readyRuntimeRestartAttemptsInWindow += 1
                    startExtendedRuntimeSession()
                    addLog("🔄 Runtime Session restarted (\(stateLabel)) [\(vm.readyRuntimeRestartAttemptsInWindow)/\(readyRuntimeRestartMaxPerWindow)]")
                }
            } else {
                // 다이빙/Ready 아닌 상태에서는 재시작하지 않고 정리만
                runtimeSession = nil
                runtimeSessionDelegate = nil
                diveLog("ℹ️ Runtime Session expired — not restarting (idle state)")
            }
            #endif
        }
        .onDisappear {
            removeNotificationObservers()
            removeDiveScreenHooks()

            // Clean up resources when NOT diving (battery savings)
            // If diving (또는 프리다이브 세션 중), everything must keep running for safety
            if !isDiving && !freediveSessionActive {
                #if os(watchOS)
                // Stop GPS updates (battery savings)
                diveLocationManager.stopUpdating()
                // Estimated Dive Route — entry prep GPS도 같이 정지 (배터리 보호)
                DiveRouteLocationManager.shared.stopEntryPrep()

                // Stop runtime session if not in ready mode
                if !isReadyMode {
                    stopExtendedRuntimeSession()
                }
                #endif

                // Stop WaterSubmersion if not in ready mode
                // (ready mode needs submersion detection)
                if !isReadyMode {
                    WaterSubmersionManager.shared.stop()
                }
            }
        }
        // MARK: - ScenePhase 변경 감지 (다이빙 중 백그라운드 보호)
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        // MARK: - AOD 전환 시 런타임 세션 보호 + 전력 정책 업데이트
        .onChange(of: isLuminanceReduced) { _, reduced in
            #if os(watchOS)
            if isDiving || freediveSessionActive {
                // AOD 진입/복귀 시 런타임 세션 상태 확인 (프리다이브 세션도 보호)
                ensureRuntimeSessionActive()
                if reduced {
                    addLog("🌙 AOD mode — data continues")
                }
            }
            // 전력 정책 업데이트 (AOD 전환) — v2.0: 프리다이브 세션도 다이빙 매트릭스(P1)
            powerPolicy.update(isDiving: isDiving || freediveSessionActive, isLuminanceReduced: reduced, isLowPowerMode: lowPowerMode, depthChangeRate: sensorManager.depthRate)
            #endif
        }
        // MARK: - 전력 정책 → 보간 타이머 주기 변경
        .onChange(of: powerPolicy.timerInterval) { _, newInterval in
            sensorManager.updateInterpolationInterval(newInterval)
        }
        // MARK: - 다이빙 상태 변경 → 전력 정책 업데이트
        .onChange(of: isDiving) { _, diving in
            powerPolicy.update(isDiving: diving, isLuminanceReduced: isLuminanceReduced, isLowPowerMode: lowPowerMode, depthChangeRate: sensorManager.depthRate)
        }
        // MARK: - 디버그 모드 토글 (설정에서 ON/OFF)
        .onChange(of: settingsManager.debugModeEnabled) { _, enabled in
            if enabled {
                // 다이빙 중이면 디버그 모드 활성화 불가
                if isDiving {
                    settingsManager.debugModeEnabled = false
                    addLog("⚠️ Cannot enable debug during dive")
                    return
                }
                // 센서 디버그 모드만 활성화 — 패널은 DEBUG 버튼으로 수동 오픈
                if !sensorManager.debugModeActive {
                    sensorManager.setDebugMode(true)
                    debugCrownDepth = 0.0
                    sensorManager.setDebugDepth(0.0)
                    addLog("🔧 Debug mode ON")
                    #if os(watchOS)
                    WKInterfaceDevice.current().play(.notification)
                    #endif
                }
            } else {
                exitDebugMode()
            }
        }
        // 탭 = 마커(다이빙 중) 또는 더블탭 감지
        .onTapGesture {
            handleTap()
        }
        // 디버그 패널: DIVE MODE 탭으로 열기
        .overlay {
            if showDebugPanel {
                debugPanelView
            }
        }
    }

    // MARK: - Debug Panel (시뮬레이션 테스트)

    /// 디버그 수심 변경 헬퍼 (surfaceSeconds 리셋 포함)
    // MARK: - v1.2 Freediving 1Hz tick

    /// 프리다이빙 전용 1Hz tick — 깊이/속도를 FreediveStateEngine에 먹이고 이벤트를 햅틱/배너로 처리.
    /// ⚠️ 임계값(진입/SWB/수면휴식)은 Ultra 실수중 데이터로 튜닝 필요(FreediveThresholds).
    /// v2.0 (P1 정책): 프리다이브 세션 공통 시작 — HK-on 정상 경로와 HK-off 수동 종목 경로가 공유.
    /// - Parameter startWorkout: HK 워크아웃 시작 여부. HK-off의 STA/DYN/DNF는 false(HR·센서수온 없이 타이머만).
    /// v2.0 (P0): 로그 태그(CWT/CWTB/FIM/STA/DYN/DNF) → 종목/스타일 역매핑 — 세션 재개 시 원 세션 종목 복원.
    private func freediveDiscipline(fromLogTag tag: String?) -> (discipline: FreediveDiscipline, style: FreediveDepthStyle) {
        switch tag {
        case "STA": return (.staticApnea, .cwt)
        case "DYN": return (.dynamicApnea, .cwt)
        case "DNF": return (.dynamicNoFins, .cwt)
        case "CWTB": return (.depth, .cwtb)
        case "FIM": return (.depth, .fim)
        default: return (.depth, .cwt)   // "CWT" 또는 구버전(nil)
        }
    }

    private func beginFreediveSession(startWorkout: Bool) {
        // v2.0.1 (감사 P2): 세션 단위로 물 접촉 증거를 되돌린다(재개 포함).
        //   이전 세션의 .submerged가 남아 있으면 30분 idle 자동 종료가 매번 보류돼, CM이 죽은 채로는
        //   세션이 영영 끝나지 않는다. .unknown은 보류하지 않으므로(증거 부재는 보류 근거가 아니다)
        //   안전한 방향이며, 실제로 물속이면 다음 DidBegin이 즉시 다시 세운다.
        vm.waterContactEvidence = .unknown
        vm.waterContactEvidenceAt = .distantPast
        // v2.0 (P0 세션 복구): idle 창 이내의 영속 활성 세션이 있으면 새로 시작하지 않고 '재개' —
        //   완료 서브잠수·휴식 타이머·세션 시작 시각·원 세션의 종목/설정 스냅샷을 그대로 이어간다.
        //   (진행 중이던 개별 잠수는 종료 시각이 없어 복구 불가 — 기록을 위조하지 않는다.)
        //
        // v1.1.7 (2026-09, 실기기 전 점검): **종목을 바꿨으면 재개하지 않는다.** 재개 창이 600초에서
        //   1800초로 길어지면서, STA 세션을 끝내지 않은 채 수심 종목으로 바꿔 들어가면 30분 동안
        //   설정과 무관하게 옛 STA 세션이 되살아났다(캡처로 확인). 종목 변경은 '이전 세션은 끝났다'는
        //   명시적 신호다 — 재개를 건너뛰면 아래 recoverOrphan 경로가 옛 세션을 로그로 보존한다.
        var resumedExistingSession = false
        if let resumed = FreediveStateEngine.loadResumableSession(),
           freediveDiscipline(fromLogTag: resumed.disciplineTag).discipline
             == settingsManager.settings.freediveDiscipline {
            resumedExistingSession = true
            let mapped = freediveDiscipline(fromLogTag: resumed.disciplineTag)
            freediveSessionDiscipline = mapped.discipline
            if let s = resumed.settings {
                freediveSessionSettings = s
            } else {
                // 구버전 영속(설정 스냅샷 없음): 현재 설정 + 태그의 스타일로 근사
                var s = settingsManager.settings.freediveSettings
                s.depthStyle = mapped.style
                freediveSessionSettings = s
            }
            freediveDepthCaptureEnabled = freediveSessionDiscipline.usesDepthSensor
                || (freediveSessionDiscipline.isDynamicFamily && startWorkout && DiveSensorManager.hasActionButton)
            freediveEngine.resumeSession(resumed)   // 내부에서 설정 스냅샷·집계·휴식 기준 복원
            addLog("🔁 Freedive session resumed — \(resumed.subDives.count) dive(s) kept, rest timer continued")
        } else {
            // ── 신규 세션 ──
            // v2.0.1 (감사 3라운드 F015): 안전 고지는 워치의 모드 선택 UI(설정·온보딩)에만 걸려 있었다. 아이폰이
            //   settings.diveMode = .freedive를 푸시하면 워치는 고지를 한 번도 보지 않은 채 여기로 와 세션을 시작했다
            //   ("혼자 잠수하지 말 것 / 이 앱은 블랙아웃을 감지하지 못한다"). 게이트를 세션 시작 상류로 옮긴다.
            //   재개(위 분기)는 이미 시작된 세션이라 막지 않는다 — 수면 휴식 중인 다이버의 기록을 끊으면 안 된다.
            guard FreediveSafetyNotice.acceptedVersion >= FreediveSafetyNotice.currentVersion else {
                freediveSafetyGateStartWorkout = startWorkout
                showFreediveSafetyNoticeGate = true
                addLog("📜 Freedive safety notice not accepted on this watch — session start deferred")
                return
            }
            // v1.1.7: 종목이 바뀌어 재개를 건너뛴 경우, 남아 있는 옛 세션을 먼저 로그로 보존한다.
            //   (그대로 두면 startSession의 clearOrphanState가 지워 기록이 사라진다.)
            if FreediveStateEngine.loadResumableSession() != nil {
                addLog("🔀 Discipline changed — previous freedive session finalized before starting a new one")
                saveOrphanFreediveSessionIfAny()
            }
            // v2.0: 세션 스냅샷 — 이후 모든 세션 중 경로는 이 스냅샷만 사용(설정 동기화 불변성).
            freediveSessionDiscipline = settingsManager.settings.freediveDiscipline
            freediveSessionSettings = settingsManager.settings.freediveSettings
            // 수심 종목은 워크아웃 필수라 항상 true. DYN/DNF는 워크아웃이 실제 시작되는 세션에서만
            // 수심/프로파일을 기록한다. v2.0.1: 그리고 수심 하드웨어(울트라)가 있을 때만 — 정적 신호
            // hasActionButton(= CMWaterSubmersionManager.waterSubmersionAvailable)으로 판정한다. 비-울트라에서
            // 켜면 수심원이 없어 15 s 뒤 센서 상실 배너와 '수심 센서 없음' 경고가 났다. HK-off 허용 경로는 timer-only로 고정해 0m/센서손실 오표시를 막는다.
            freediveDepthCaptureEnabled = freediveSessionDiscipline.usesDepthSensor
                || (freediveSessionDiscipline.isDynamicFamily && startWorkout && DiveSensorManager.hasActionButton)
            freediveEngine.updateSettings(freediveSessionSettings)   // startSession 전 = 잠금 전
            freediveEngine.startSession(logTag: freediveSessionDiscipline.logTag(
                depthStyle: freediveSessionSettings.depthStyle))
        }
        // 진단 CSV는 프리다이브 세션도 연다 — 6 m 아래의 HK 배달·CM 한계 상태를 잠수마다 읽으려면 필요하다.
        // 워크아웃 시작보다 앞이어야 그 시작 진단 줄이 파일에 들어간다. 세션 끝(endFreediveSession)에서 닫고 보낸다.
        if isDiagnosticLoggingEnabled {
            DiveDebugLogger.shared.start()
            DiveDebugLogger.shared.event("freedive_start", [("discipline", freediveSessionDiscipline.rawValue),
                                                           ("resumed", resumedExistingSession ? "1" : "0")])
        }
        freediveSessionEnding = false
        showFreediveEndPrompt = false
        freediveWasOsWaterLocked = osWaterLockActive
        // v1.1.7 (2026-09, 출시 감사): 진입/이탈 좌표 — 종전에는 finalize가 둘 다 nil로 저장해
        //   프리다이브 로그만 지도에 뜨지 않았다(같은 로그 화면을 스쿠버와 공유한다). 프리다이브는
        //   세션 대부분을 수면에서 보내므로 스쿠버와 달리 GPS가 실제로 잡힌다. 직전 스쿠버 다이브의
        //   좌표가 남아 엉뚱한 위치로 저장되지 않도록 여기서 반드시 비운다.
        entryCoordinate = nil
        exitCoordinate = nil
        #if os(watchOS)
        if !PromoCapture.isActive { diveLocationManager.startUpdating() }
        #endif
        // 수온 추적 리셋 (이전 다이브 잔류 방지) — updateFreediveTemperature가 매 tick 갱신.
        tempSamples = []
        minTemp = 99.0
        maxTemp = -99.0
        vm.lastAccumulatedTemperatureSampleAt = sensorManager.lastTemperatureSampleAt   // v2.0.1: 시작 전 표본은 적립하지 않는다
        temperatureEstimator.reset()
        // 세션 동안 DiveMainView 유지(런처로 안 돌아가게).
        // 스쿠버 Ready Mode와 달리 프리다이브는 수면에서 즉시 세션 시작(대기 단계 없음).
        settingsManager.setDivingActive(true)
        // 스쿠버 phase 기반 정리가 프리다이브를 오인하지 않도록 모드 표시.
        sessionController.sessionMode = .freedive
        #if os(watchOS)
        // 화면 꺼짐/손목 내림에도 1Hz tick·햅틱 유지(STA 호흡정지·수심 SWB 경보) — 스쿠버와 동일.
        // v2.1.2: 새 세션 — 해제 래치를 비운 뒤 시작한다. 참고: 시작이 워터락을 자동으로 켜므로(Apple 문서) 수면에서도 잠긴다 —
        //   아래 '시스템 워터락은 걸지 않음'은 워크아웃 쪽 이야기다. 착용자가 풀면 그 뒤로는 수면에서 다시 잠그지 않는다.
        resetRuntimeGateLatch()
        startExtendedRuntimeSession()
        #endif
        // 워크아웃(HR + 수온/수심 센서) — 시스템 워터락은 걸지 않음(수심: 첫 입수에 engageWaterLockOnly).
        if startWorkout {
            // 재개한 세션이면 그 세션의 워크아웃이 시스템에 남아 있을 수 있다 — 회수를 길게 기다린다.
            sensorManager.restoringPersistedSession(resumedExistingSession) {
                sessionController.startFreediveWorkout()
            }
        } else {
            addLog("ℹ️ Freedive — no workout (HK off/blocked): timer-only session, no HR/sensor temp")
        }
        // v1.1.7 (2026-09, 출시 감사): 스쿠버 직후 프리다이빙 경고. 잔류 질소가 있는 상태의 무호흡
        //   반복 잠수는 DCS 위험을 높인다는 것이 DAN의 일관된 권고다. 이 앱은 프리다이브 모드에서
        //   감압 계산을 돌리지 않으므로 화면 어디에도 그 사실이 드러나지 않는다 — 진입 시 1회 알린다.
        //   차단이 아니라 고지다(판단은 다이버 몫, 스쿠버 락아웃도 v5 r에서 경고 전용으로 바뀌었다).
        if let noFly = vm.noFlyUntil, noFly > Date() {
            addLog("⚠️ Freedive started with residual nitrogen (no-fly active until \(noFly))")
            showFreediveBanner("freedive.alert.residual_n2".localized, kind: .warn)
            WKInterfaceDevice.current().play(.notification)
        }
        addLog("🌊 Freedive session started (\(freediveSessionDiscipline.rawValue))")
    }

    /// 권한 오버레이 재시도 성공 후 센서 모니터링을 실제로 재가동하고, 시작 전 차단됐던 프리다이브
    /// 수심 세션도 이어서 초기화한다. 이전 구현은 requestPermissions만 호출해 오버레이가 사라져도
    /// startMonitoring/startFreediveWorkout이 영원히 시작되지 않았다.
    private func retrySensorPermissionsFromOverlay() {
        guard settingsManager.settings.enableHealthKit else { return }

        // v1.1.7 (2026-09, 현장 버그): 권한만이 아니라 **하드웨어 판정부터** 다시 한다.
        //   HealthKit 일시 불가가 .unsupported로 잘못 매핑되면 종전에는 앱 재실행 말고 길이 없었다.
        sensorManager.recheckDeviceCapabilities()

        sensorManager.requestPermissions { [self] _ in
            let canStartSensors = !sensorManager.isUsingRealSensors
                || sensorManager.sensorReadiness == .ready
                || sensorManager.sensorReadiness == .debugOnly
            guard canStartSensors else {
                addLog("🚫 Sensor permission retry failed — \(sensorManager.sensorReadiness.localizedDescription)")
                return
            }

            sensorManager.startMonitoring()
            sensorManager.startHeartRateSensor()
            #if os(watchOS)
            if !PromoCapture.isActive { WaterSubmersionManager.shared.start() }
            diveLocationManager.startUpdating()
            #endif

            if effectiveDiveMode == .freedive, !freediveEngine.sessionActive {
                beginFreediveSession(startWorkout: true)
            }
        }
    }

    /// v2.0 (P0 혼합노출): 프리다이브 동안에도 스쿠버 조직 질소를 '공기 호흡 상한' 가정으로 적산한다.
    ///
    /// 근거: Bühlmann은 폐가 주변압 공기로 연속 환기된다고 가정한다 — 실제 무호흡 흡수는 폐 내 유한
    /// N2가 상한이라 항상 그보다 작다(엄격한 보수 상한). 수면 구간의 탈기는 실제 수면 호흡이므로 정당.
    /// 이렇게 하면 반복 심도 프리다이빙 ↔ 스쿠버 혼합 노출에서 다음 스쿠버 다이브가 과대평가된(보수)
    /// 시작 조직으로 계산된다. 종전 '동결'은 로딩을 0으로 치는 방향이 비보수적이었다(P0 리뷰).
    ///
    /// 적용 범위(스쿠버 개념 비표시 원칙 유지):
    /// - 결과는 tissuesPN2만 갱신 — NDL/천장/DECO 배너/정지 카운트다운/햅틱 등 스쿠버 UI·알람 부작용 없음.
    /// - 프리다이브가 no-fly를 새로 만들지 않는다(표시 정책 — 프리다이브 화면·로그에 no-fly 없음).
    ///   조직 상태만 이월되어, 이후 스쿠버 다이브의 NDL/no-fly가 정직한 시작점에서 계산된다.
    /// - 스쿠버와 동일한 워터마크/in-flight/generation 규약 공유(dt·수심 이월, 이중 가산 없음) +
    ///   40m 인증 경계 보수 마진(sensorLimitLoadDepth)도 동일 적용.
    ///
    /// ⚠️ 이 '공기 호흡 상한' 정책 자체는 다이빙의학 검토 대상(FREEDIVE_FIELD_TEST §7-c) — 검토 전까지
    ///   '항상 더 보수적인 쪽'을 택한 엔지니어링 기본값이다(반복 무호흡 DCS는 Bühlmann 적용 범위 밖).
    private func advanceFreediveTissueAccounting(now: Date) {
        pendingLoadDepthMax = max(pendingLoadDepthMax, sensorLimitLoadDepth(calcDepth))
        // v1.1.7 (2026-09, 실기기 전 감사): **틱 공백을 수면 탈기로 청구하지 않는다.**
        //   이 경로에는 스쿠버의 갭 보상이 없어서, 워치가 앱을 잠시 재운 사이(손목 내림·메모리
        //   압력)의 경과 시간이 '재개 틱에서 관측한 수심'으로 통째로 적분됐다. 그 공백이 잠수
        //   구간을 덮고 재개 시점이 수면이면 30 m 무호흡이 수면 휴식으로 계산된다 —
        //   이후 스쿠버 다이브의 시작 조직 부하가 과소평가되는 비보수 방향이다.
        //   공백 동안 엔진이 .diving이었다면 그 잠수의 최대 수심을 하한으로 쓴다(보수 방향).
        if freediveEngine.phase == .diving || freediveEngine.isManualDiveActive {
            pendingLoadDepthMax = max(pendingLoadDepthMax,
                                      sensorLimitLoadDepth(freediveEngine.currentDiveMaxDepth))
        }
        guard decoTasksInFlight == 0 else { return }   // 경과 초·수심은 워터마크/pending으로 이월(스쿠버 규약)
        decoGeneration += 1
        let capturedGen = decoGeneration
        let currentTissues = tissuesPN2
        let currentGfLow = gfLow
        let currentGfHigh = gfHigh
        let currentPAtm = diveSurfacePressureBar
        let engine = decoEngine
        let dtTissue = min(max(Int(now.timeIntervalSince(lastTissueAdvanceTime)), 1), 86400)
        let loadDepth = pendingLoadDepthMax
        decoTasksInFlight += 1
        Task { @MainActor in
            let result = await engine.tick(
                depthMeters: loadDepth,
                dtSeconds: dtTissue,
                tissuesPN2: currentTissues,
                maxDepth: loadDepth,          // 스케줄 필드는 폐기 — 조직 적분에는 미사용
                gfLow: currentGfLow,
                gfHigh: currentGfHigh,
                fN2: 0.79,                    // 무호흡 = 공기. 스쿠버 탱크 fN2(나이트록스)와 무관.
                pAtm: currentPAtm
            )
            decoTasksInFlight -= 1
            guard capturedGen == decoGeneration else { return }
            lastTissueAdvanceTime = lastTissueAdvanceTime.addingTimeInterval(Double(dtTissue))
            pendingLoadDepthMax = (pendingLoadDepthMax > loadDepth) ? pendingLoadDepthMax : 0.0
            tissuesPN2 = result.tissuesPN2    // 조직만 반영 — 나머지 DecoResult 필드는 의도적으로 무시
        }
    }

    private func tickFreedive() {
        // 권한 확인/차단 중에는 기본값 엔진을 틱하지 않는다. 세션 시작 전 자동 잠수 감지·센서 상실
        // 이벤트·idle 종료가 발생해 StartupScreen 뒤에서 상태가 변하는 것을 방지한다.
        guard freediveEngine.sessionActive && freediveSessionActive else { return }
        freediveWaterLockActive = sessionController.isWaterLockActive
        // 진단 CSV의 문맥 칸 — 프리다이브는 스쿠버 틱(setContext)을 지나지 않으므로 여기서 넣는다(잠수 중인지 수면인지).
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.setContext(.init(phase: "freedive", safetyStopPhase: "-",
                                                    sessionState: freediveEngine.phase.rawValue))
        }

        // v1.1.7 (2026-09, 출시 감사): 심박을 엔진에 1Hz로 공급한다. 이 배선이 없어서
        //   FreediveStateEngine.recordHeartRate의 유일한 호출부가 DEBUG 프리뷰 하네스뿐이었고,
        //   Release에서는 모든 서브잠수의 minHR이 nil, 심박 추이가 항상 비어 있었다.
        //   sensorManager가 실제 심박을 받은 경우에만 넘긴다(기본값 0/스테일 값 오염 방지).
        if sensorManager.hasRealHeartRateSample, heartRate > 0 {
            freediveEngine.recordHeartRate(heartRate)
        }

        // v1.1.7: 진입 좌표는 첫 fix가 잡히는 즉시 한 번만 채운다(세션 시작 시점엔 보통 아직 nil).
        if entryCoordinate == nil, let fix = diveLocationManager.currentCoordinate {
            entryCoordinate = fix
        }

        // v2.0 (P1 수정): 프리다이브 세션도 '다이빙' 전력 매트릭스 적용 — 이전엔 이 경로가 tick1s에서
        //   조기 반환해 전력 정책이 스쿠버 isDiving(false)만 보고 수면/AOD(2Hz)/저전력(1Hz)으로 강등됐다.
        //   상승속도·수면 안전 알림(SWB)·1s sustain 진입 감지는 4–10Hz 보간 정확도가 필요하다.
        //   isDiving=true로 스쿠버와 동일 매트릭스(AOD/저전력에서도 최소 4Hz, 이동 시 10Hz) 사용.
        #if os(watchOS)
        powerPolicy.update(isDiving: true,
                           isLuminanceReduced: isLuminanceReduced,
                           isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                           depthChangeRate: sensorManager.depthRate)
        #endif
        // STA/DYN/DNF는 자동 감지를 쓰지 않음 → 수동 타이머. 단, DYN/DNF는 (얕게) 물속을 이동하므로
        // 워크아웃 수심으로 현재/최대 수심 + 프로파일을 수집한다(STA는 수심 무의미 → 미수집).
        // v2.0: 종목은 세션 스냅샷 — 세션 중 설정 동기화로 흐름이 바뀌지 않게.
        guard freediveSessionDiscipline.usesDepthSensor else {
            let isDYN = freediveSessionDiscipline.isDynamicFamily
            // P2: STA/DYN 수동 세션도 idle 자동종료 이벤트를 처리(잊고 방치 시 워크아웃/런타임 무한유지 방지).
            // v2.0: distance는 전달하지 않음 — 거리는 setLapsForLastDive(랩×풀길이 실측 입력)만이 유일 소스.
            // v2.0 (P2): 센서 상실 전달 — 스테일 수심이 DYN/DNF 최대수심·프로파일에 유입되지 않게 + 1회 경고.
            let captureDepth = isDYN && freediveDepthCaptureEnabled
            // 새 측정 없이 반복된 초는 프로파일에 표시한다 — 수심 경로와 같은 규칙(FreediveStateEngine.Input.isDepthHeld).
            for e in freediveEngine.tickManual(now: Date(), depth: calcDepth, captureDepth: captureDepth,
                                               isSensorUnavailable: captureDepth && sensorManager.isUnavailable,
                                               isDepthHeld: captureDepth && sensorManager.isDepthHeld) {
                handleFreediveEvent(e)
            }
            updateFreediveTemperatureManual()   // v1.2: STA/DYN도 수온 수집(센서 수온 신선 시)
            checkFreediveManualTargetAlarm()    // v1.2: STA 목표 호흡정지 시간 도달 알람(설정과 동작 일치)
            return
        }
        updateFreediveTemperature()   // v1.2: 프리다이브도 수온 추적(스쿠버 tick 미실행으로 누락되던 것)
        // 늦게 도착한 HealthKit 측정의 최대를 진행 중인 잠수의 최대에 올린다 — 수심 숫자가 놓친 반환점이 로그에 남게.
        // 매 틱 소비한다: 수면에서 남겨 두면 다음 잠수가 앞 잠수의 값을 최대로 받는다. 틱보다 앞이어야 이 틱에 끝나는 잠수에 들어간다.
        // 두 값은 원시 HK 수심이라 잠수 최대(calcDepth — 수면 오프셋·담수 밀도 보정)와 같은 단위로 옮긴 뒤 견준다.
        // 이번 잠수의 상한은 이 잠수에 돌릴 수 있는 측정만 센다(앞 잠수에 걸친 샘플의 구간 최대는 빼고 최신 값만).
        // 경계는 앞 잠수의 끝(기록된 마지막 서브잠수의 endedAt)과 시작 판정 직전 몇 초다(HKDepthReading.valueAttributable).
        if let lateMax = FreediveLateMaxDepth.value(
            pending: sensorManager.consumePendingHistoricalMaxDepth().map { sensorManager.correctedDepth(fromRawHK: $0) },
            inDiveHKMax: freediveEngine.currentDiveStartedAt.flatMap {
                sensorManager.hkDipMaxDepth(since: $0, previousDipEndedAt: freediveEngine.subDives.last?.endedAt)
            }.map { sensorManager.correctedDepth(fromRawHK: $0) }),
           freediveEngine.noteLateMaxDepth(lateMax) {
            addLog("📏 Late HK batch max folded into freedive dive max: \(String(format: "%.1f", lateMax))m")
            if DiveDebugLogger.shared.isLogging {
                DiveDebugLogger.shared.event("fd_late_max", [("max", String(format: "%.3f", lateMax))])
            }
        }
        let events = freediveEngine.tick(.init(
            depth: calcDepth,
            velocity: sensorManager.depthRate,      // m/s (+하강)
            now: Date(),
            isSensorUnavailable: sensorManager.isUnavailable,
            isDepthHeld: sensorManager.isDepthHeld  // 새 측정이 5 s 넘게 도착하지 않은 초 — 프로파일에 반복으로 표시한다
        ))
        for e in events { handleFreediveEvent(e) }
    }

    /// v1.2: 프리다이브 수온 추적 — 스쿠버 tick과 동일 로직(센서 수온 우선 + 수심 추정 폴백, 잠수 중 샘플 수집).
    ///   수심 종목 전용. (STA/DYN도 워크아웃은 시작되지만 수심 추정 폴백이 무의미 → 전용 경로 updateFreediveTemperatureManual 사용.)
    private func updateFreediveTemperature() {
        if let sensorTemp = sensorManager.sensorWaterTemperature, sensorManager.hasFreshSensorTemperature {
            temperatureEstimator.updateWithSensorTemperature(sensorTemp)
        }
        let submerged = freediveEngine.phase == .diving
        temperatureEstimator.updateTemperature(depth: calcDepth, isSubmerged: submerged)
        // 잠수 중(수면 0.5m 초과)에만 샘플 수집 — 수면 대기 중 공기 온도 혼입 방지.
        // v1.1.7 (출시 감사): 스쿠버 경로와 같은 이유로 센서 수온만 적립한다(추정값 미기록).
        // v2.0.1 (감사 3라운드 F051): 스쿠버 경로와 같은 결함의 복제본이었다 — 센서 원값을 새 표본마다 한 번만.
        if submerged && calcDepth > 0.5, let sensorTemp = freshUnaccumulatedSensorTemperature() {
            let currentTemp = sensorTemp
            tempSamples.append(currentTemp)
            // v2.0 (2026-09, 전체 감사): 300개 상한을 제거했다. 이 배열은 **평균 계산에만** 쓰이고
            //   (freedive 1550, scuba 7294/7393 — 시계열로 렌더되는 곳이 없다) 1Hz 적립이라,
            //   상한이 있으면 '마지막 300초'만 남아 waterTempAvg가 다이브 전체 평균이 아니라
            //   안전정지 구간 평균이 됐다. 서모클라인이 있는 40분 다이브에서 바닥 12 °C·정지 24 °C면
            //   로그에 '최저 12 / 평균 24 / 최고 24'라는 모순된 요약이 남는다(min/max는 별도 스칼라라
            //   정확했다). 배열은 다이브마다 비우므로(tempSamples = []) 증가는 다이브 길이로 제한된다.
            minTemp = min(minTemp, currentTemp)
            maxTemp = max(maxTemp, currentTemp)
        }
    }

    /// v2.0.1 (감사 3라운드 F051·F058·F050): 로그 수온에 적립할 **새 센서 표본** — 표본마다 한 번만 값을 돌려준다.
    ///   세 경로(스쿠버·프리다이브 수심·STA/DYN)가 같은 규칙을 쓴다. 신선하지 않거나 이미 쌓은 표본이면 nil.
    private func freshUnaccumulatedSensorTemperature() -> Double? {
        guard let t = sensorManager.sensorWaterTemperature, sensorManager.hasFreshSensorTemperature else { return nil }
        let sampledAt = sensorManager.lastTemperatureSampleAt
        guard sampledAt > vm.lastAccumulatedTemperatureSampleAt else { return nil }
        vm.lastAccumulatedTemperatureSampleAt = sampledAt
        return t
    }

    /// v1.2: STA/DYN 수온 추적 — 수심 센서가 없어 추정 불가하므로 실제 센서 수온(CMWaterSubmersion)만 사용.
    ///   센서 수온은 워치가 물에 잠겼을 때만 신선하게 들어오므로, 신선할 때만(=물속) 샘플 수집 → 공기 온도 혼입 방지.
    private func updateFreediveTemperatureManual() {
        guard let sensorTemp = sensorManager.sensorWaterTemperature,
              sensorManager.hasFreshSensorTemperature else { return }
        temperatureEstimator.updateWithSensorTemperature(sensorTemp)
        // v2.0.1 (감사 3라운드 F050): 신선도 창(90 s) 동안 같은 표본을 매 틱 쌓지 않는다.
        guard freshUnaccumulatedSensorTemperature() != nil else { return }
        tempSamples.append(sensorTemp)
        // v2.0 (2026-09, 전체 감사): 300개 상한을 제거했다. 이 배열은 **평균 계산에만** 쓰이고
        //   (freedive 1550, scuba 7294/7393 — 시계열로 렌더되는 곳이 없다) 1Hz 적립이라,
        //   상한이 있으면 '마지막 300초'만 남아 waterTempAvg가 다이브 전체 평균이 아니라
        //   안전정지 구간 평균이 됐다. 서모클라인이 있는 40분 다이브에서 바닥 12 °C·정지 24 °C면
        //   로그에 '최저 12 / 평균 24 / 최고 24'라는 모순된 요약이 남는다(min/max는 별도 스칼라라
        //   정확했다). 배열은 다이브마다 비우므로(tempSamples = []) 증가는 다이브 길이로 제한된다.
        minTemp = min(minTemp, sensorTemp)
        maxTemp = max(maxTemp, sensorTemp)
    }

    /// v1.2: STA 목표 호흡정지 시간 도달 알람 — 수동 타이머 경로엔 엔진 이벤트가 없어 여기서 직접 발화.
    ///   (아이폰 설정의 "목표 도달 알림" 토글과 동작 일치. DYN 목표거리는 실측 불가 → 미발화.)
    private func checkFreediveManualTargetAlarm() {
        // v2.0: 세션 스냅샷 사용 — 세션 중 설정 동기화로 목표가 바뀌지 않게.
        let s = freediveSessionSettings
        guard freediveSessionDiscipline == .staticApnea,
              s.enableTargetAlarm,
              freediveEngine.isManualDiveActive,
              !freediveManualTargetFired,
              freediveEngine.currentDiveElapsed >= Double(s.staTargetTime) else { return }
        freediveManualTargetFired = true
        // 2.2 (프리다이빙 알림): 수심 목표와 같은 알림 배너로 — 햅틱(.success)은 그대로, 값은 목표 시간.
        presentFreediveCue(.targetTime(seconds: s.staTargetTime))
    }

    // v2.0: (제거) freediveDYNDistance — 설정 '목표 거리'를 서브잠수 distance로 저장하던 경로 폐지.
    //   거리는 setLapsForLastDive(풀길이 × 랩, 사용자 입력)만이 유일한 기록 소스다(실측 오해 방지).

    /// STA/DYN/DNF 수동 잠수 시작/정지 토글 (수심 종목은 자동 감지라 무시).
    /// 화면의 명시적 START/STOP 버튼 또는 Action Button이 호출한다(젖은 손 물리 조작 유지).
    private func toggleFreediveManualTimer() {
        guard !freediveSessionDiscipline.usesDepthSensor else { return }
        let now = Date()
        if freediveEngine.isManualDiveActive {
            freediveEngine.endManualDive(now: now)   // v2.0: 목표거리 저장 제거 — 랩 입력만 거리로 기록
            WKInterfaceDevice.current().play(.stop)
        } else {
            freediveManualTargetFired = false   // 새 잠수 — STA 목표 알람 재무장
            // v1.1.7 (2026-09, 실기기 전 감사): beginDive가 낸 이벤트를 전달한다 —
            //   수면휴식 부족 경고(.surfaceIntervalShort)가 STA/DYN/DNF에서 한 번도 뜨지 않았다.
            // v2.1 (2026-09-22, 전체 점검): 이제 startManualDive는 .diveStarted만 낸다. 휴식 부족 경고는 잠수가 유효
            //   필터를 통과해 기록될 때 tickManual이 낸다(위 tick 경로에서 이미 전달) — 3초 안에 멈춘 실수 탭이
            //   경고를 울리고 휴식 타이머를 되돌리던 결함(FreediveStateEngine PreDiveSnapshot). 전달 루프는 그대로 둔다.
            for event in freediveEngine.startManualDive(now: now) { handleFreediveEvent(event) }
            // v2.0 (P1 배선): STA/DYN/DNF도 잠수 시작 시 시스템 워터락 무장 — 수중 정전용량 터치가
            //   정지/종료 버튼을 오작동시키지 않게(Apple: Water Lock = 수중 터치 방지, Crown으로만 해제).
            //   잠긴 동안 화면은 ACTION 독으로 전환되고 정지는 Action Button(toggle 동일 경로)이 담당.
            //   수면 회복 조작(랩/다음/종료)은 시스템 워터락 특성상 Crown 해제 후 가능 — Workout 수영과 동일 UX.
            if !sessionController.isWaterLockActive {
                sessionController.engageWaterLockOnly()
            }
            freediveWaterLockActive = sessionController.isWaterLockActive
            WKInterfaceDevice.current().play(.start)
        }
    }

    /// 프리다이브 세션 종료 — 집계 저장(로컬+아이폰 전송) 후 런처 복귀 + 워크아웃/워터락 해제.
    /// 시작 전(권한/센서 차단) 프리다이브 화면의 '취소' — 엔진 세션이 아직 없으므로 종료 절차를
    /// 밟지 않는다. 복구 대기 중인 중단-잠수 스냅샷을 지우지 않는 것이 핵심이다.
    private func cancelFreediveStartup() {
        guard !freediveEngine.sessionActive else {
            endFreediveSession()   // 방어: 실제로 세션이 살아 있으면 정상 종료 경로
            return
        }
        // v1.1.7 (2026-09, 실기기 전 점검): 스냅샷을 '남겨두는' 것만으로는 취소가 성립하지 않는다.
        //   freediveSessionActive_v1이 살아 있으면 WatchRootView.hasRecoverableDiveSession이 참이라
        //   런처로 나가자마자 다이브 화면이 다시 마운트돼, 취소 버튼이 아무 일도 하지 않는 것처럼 보였다.
        //   지우는 대신 **로그로 보존한 뒤** 정리한다 — 중단된 잠수도 남고 화면도 빠져나간다.
        saveOrphanFreediveSessionIfAny()
        FreediveStateEngine.clearOrphanState()
        addLog("↩️ Freedive startup cancelled — interrupted session saved as a log")
        settingsManager.setDivingActive(false)
        sessionController.sessionMode = .scuba
        #if os(watchOS)
        stopExtendedRuntimeSession()
        diveLocationManager.stopUpdating()
        #endif
        NotificationCenter.default.post(name: .ExitDiveView, object: nil)
    }

    private func endFreediveSession() {
        // 재진입 가드: idle 자동종료 + 사용자 더블탭이 겹쳐 finalize가 2회 호출되면 이중 저장 발생.
        guard !freediveSessionEnding else { return }
        freediveSessionEnding = true
        showFreediveEndPrompt = false
        resetRuntimeGateLatch()   // v2.1.2

        // 진행 중 잠수가 있으면 먼저 마감해 마지막 잠수도 기록(P1 데이터 유실 방지).
        // v2.0: 종목은 세션 스냅샷 사용.
        if !freediveSessionDiscipline.usesDepthSensor {
            // STA/DYN/DNF: 수동 타이머 진행 중이면 마감(거리는 랩 입력만 — 목표값 미기록).
            if freediveEngine.isManualDiveActive {
                freediveEngine.endManualDive(now: Date())
            }
        } else {
            // 수심 종목: 보통 수면에서 종료되지만, 센서 손실/Action Button 강제 종료로 .diving 중일 수 있음.
            //   진행 중이면 마감(아니면 no-op) — endFreediveSession이 .diving에서 호출될 수 있는 유일 경로.
            freediveEngine.forceFinalizeCurrentDive(now: Date())
        }
        finalizeFreediveEnd()
        freediveEngine.endSession()   // v2.0: 세션 잠금 해제(updateSettings 재허용) — finalize 후

        // 워크아웃은 종목 무관 시작됐을 수 있으므로 항상 종료(누수 방지, 미시작이면 no-op).
        sensorManager.stopDiveWorkout { }
        sensorManager.setDiveActive(false)   // DepthFilter 다이빙 모드 OFF + 센서 상태 리셋
        finishDiagnosticCapture()   // 세션 시작에서 연 진단 CSV를 닫고 아이폰으로 보낸다
        sessionController.reconcileWaterLockAfterSessionEnd()
        freediveWaterLockActive = sessionController.isWaterLockActive
        #if os(watchOS)
        // 진입 시 시작한 Extended Runtime Session 정리(누수 방지).
        stopExtendedRuntimeSession()
        #endif
        // 다음 스쿠버 다이브가 phase 기반 정리를 정상 적용하도록 모드 복원.
        sessionController.sessionMode = .scuba
        #if os(watchOS)
        diveLocationManager.stopUpdating()   // v1.1.7: 세션 GPS 정지(배터리 누수 방지)
        #endif
        settingsManager.setDivingActive(false)
        WKInterfaceDevice.current().play(.success)
        // 런처 즉시 복귀
        NotificationCenter.default.post(name: .ExitDiveView, object: nil)
    }

    /// 세션 집계 → DiveLog 저장(워치 SwiftData) + 아이폰 전송(서브잠수 포함)
    private func finalizeFreediveEnd() {
        // v2.0: 실제 세션 시각 사용 — 잠수+휴식 합산으로 시작 시각을 '추정'하지 않는다.
        //   startedAt = startSession 시점(엔진이 세션 내내 보존), endedAt = 지금, 총휴식 = 경과 − 총잠수.
        let summary = freediveEngine.sessionSummary(endedAt: Date())
        guard summary.diveCount > 0 else {
            addLog("ℹ️ Freedive session — no valid dives, not saved")
            return
        }

        // 수심 종목은 updateFreediveTemperature가 잠수 중 샘플 수집 → 실제 평균. 샘플 없으면(STA/DYN 등)
        // -99 센티넬 → makeDiveLog가 nil 처리(가짜 수온 미저장).
        let avgTemp: Double = tempSamples.isEmpty ? -99.0 : tempSamples.reduce(0, +) / Double(tempSamples.count)

        // 워치 로컬(SwiftData)에 서브잠수 포함 저장 → DiveLogStore.attemptSave가 record.id로
        // '서브잠수 포함' 로그를 iPhone에 단일 전송(makeDiveLog가 freediveSubDives 동봉).
        // 이전엔 별도 UUID 명시 전송을 추가로 보내 다른-id 중복검사에 걸려 서브잠수 유실(이중 전송 버그) → 단일화.
        DiveLogStore.shared.saveDiveLog(
            startTime: summary.startedAt,          // v2.0: 실제 시작(추정 아님)
            endTime: summary.endedAt,              // v2.0: 실제 종료
            duration: summary.totalDiveTime,       // 총 잠수시간(수면휴식 제외)
            diveMode: DiveMode.freedive.rawValue,
            maxDepth: summary.sessionMaxDepth,
            avgDepth: 0,
            temperature: avgTemp,
            maxAscentRate: 0,
            ndlMin: 99,
            entryCoordinate: entryCoordinate,
            exitCoordinate: exitCoordinate ?? diveLocationManager.currentCoordinate,
            depthSamples: [],
            heartRateSamples: [],
            freediveSubDives: summary.subDives,
            freediveDiscipline: summary.disciplineTag,               // v2.0: 종목 태그(CWT/…/DNF)
            freediveSurfaceRestTime: summary.totalSurfaceRestTime,   // v2.0: 총 수면휴식(실측 분리 저장)
            // 2.2 (lane timezone): 세션 시작 시의 시간대. 없으면 2.2 이전에 시작한 세션을 재개한 경우뿐 — 추정으로 적는다.
            timeZone: summary.timeZone ?? .capture(at: summary.startedAt, source: .inferredAtMigration)
        )

        saveTotalDives(loadTotalDives() + 1)
        FreediveStateEngine.clearOrphanState()   // v1.1.6: 정상 종료 — 복구 orphan 제거
        persistDiveState()   // v2.0 (P0 혼합노출): 세션 종료 시 조직 스냅샷 영속(이월 N2 보존)
        addLog("🌊 Freedive session saved — \(summary.diveCount) dives, max \(String(format: "%.1f", summary.sessionMaxDepth))m")
    }

    /// v1.1.6: 앱 재실행 시 미완료(크래시/재부팅) 프리다이브 세션 복구 — 누적 서브잠수를 로그로 저장.
    ///   활성 세션 중(engine에 서브잠수 존재)이면 건너뜀. DiveLogStore UUID 중복검사가 만일의 중복도 흡수.
    private func recoverOrphanFreediveSessionIfNeeded() {
        guard freediveEngine.subDives.isEmpty else { return }
        // v2.0 (P0): idle 창 이내의 재개 가능 세션은 로그로 강제 마감하지 않는다 — 프리다이브 진입 시
        //   beginFreediveSession이 세션을 '재개'한다. (게이트 OFF/스쿠버 진입이면 아래 폴백으로 로그만 보존.)
        // v1.1.7: 재개 창 안이라도 **종목이 다르면** 재개하지 않으므로(beginFreediveSession) 여기서
        //   마감해도 된다 — 그 판정을 여기서도 같은 규칙으로 미러한다.
        if effectiveDiveMode == .freedive,
           let resumable = FreediveStateEngine.loadResumableSession(),
           freediveDiscipline(fromLogTag: resumable.disciplineTag).discipline
             == settingsManager.settings.freediveDiscipline { return }
        saveOrphanFreediveSessionIfAny()
    }

    /// 남아 있는 프리다이브 orphan 세션을 **로그로 보존하고 상태를 정리한다.**
    /// 재개하지 않기로 결정한 모든 경로(종목 변경, 차단 화면 취소, 스쿠버 진입)가 공유한다 —
    /// 데이터를 지우는 대신 저장하는 것이 이 함수의 존재 이유다.
    private func saveOrphanFreediveSessionIfAny() {
        guard let orphan = FreediveStateEngine.loadOrphanState() else {
            // 서브잠수 0개인 잔여 세션 메타(첫 잠수 전 사망 후 idle 창 초과/비프리다이브 진입) 정리 —
            //   저장할 기록이 없으므로 재개 대상에서 제외하고 활성 플래그만 소거.
            FreediveStateEngine.clearOrphanState()
            return
        }
        var subs = orphan.subDives
        // v2.0 (P0 후속): 재개 창을 넘긴 세션의 '진행 중이던 잠수'도 마지막 관측 시각까지로 정직 마감해
        //   보존한다(시작·최대수심·부분 프로파일 — 관측을 넘는 추정 없음, incomplete 표시).
        if let ip = orphan.inProgress {
            let duration = max(0, ip.lastSampleAt.timeIntervalSince(ip.startedAt))
            let valid = duration >= Double(FreediveThresholds.minValidDiveSec)
                && (ip.isManual || ip.maxDepth >= FreediveThresholds.minValidDiveDepth)
            if valid {
                var sub = FreediveSubDive(
                    index: subs.count + 1,
                    maxDepth: ip.maxDepth,
                    duration: duration,
                    surfaceIntervalBefore: subs.last?.endedAt
                        .map { max(0, ip.startedAt.timeIntervalSince($0)) } ?? 0
                )
                sub.depthSamples = ip.samples.isEmpty ? nil : ip.samples
                sub.heldSampleIndices = ip.samples.isEmpty ? nil : ip.heldSampleIndices
                sub.incomplete = true
                sub.startedAt = ip.startedAt
                sub.endedAt = ip.lastSampleAt
                subs.append(sub)
            }
        }
        guard !subs.isEmpty else {
            FreediveStateEngine.clearOrphanState()   // 유효 기록 없음(수초 노이즈뿐) — 메타만 정리
            return
        }
        let sessionMax = subs.map(\.maxDepth).max() ?? 0
        let totalTime = subs.reduce(0.0) { $0 + $1.duration }
        let startTime = orphan.start   // 실제 세션 시작(엔진이 세션 내내 영속)
        // v2.0: 종료 시각 = 마지막 서브잠수의 실제 endedAt(기록됨). 구버전 orphan(endedAt 없음)만
        //   잠수+휴식 합산 폴백 — 새 데이터에는 추정을 쓰지 않는다.
        let endTime: Date
        if let lastEnd = subs.compactMap(\.endedAt).max() {
            endTime = lastEnd
        } else {
            let span = subs.reduce(0.0) { $0 + $1.duration + $1.surfaceIntervalBefore }
            endTime = startTime.addingTimeInterval(max(span, totalTime))
        }
        let restTime = max(0, endTime.timeIntervalSince(startTime) - totalTime)
        DiveLogStore.shared.saveDiveLog(
            startTime: startTime,
            endTime: endTime,
            duration: totalTime,
            diveMode: DiveMode.freedive.rawValue,
            maxDepth: sessionMax,
            avgDepth: 0,
            temperature: -99.0,
            maxAscentRate: 0,
            ndlMin: 99,
            entryCoordinate: nil,
            exitCoordinate: nil,
            depthSamples: [],
            heartRateSamples: [],
            freediveSubDives: subs,
            freediveDiscipline: orphan.disciplineTag,   // v2.0: 종목 태그도 복구(구버전 orphan은 nil)
            freediveSurfaceRestTime: restTime,
            // 2.2 (lane timezone): 영속된 세션 시간대 — 재실행이 귀국 뒤라도 세션 당시 현지 시각을 적는다.
            //   2.2 이전에 시작한 orphan은 nil → 지금 이 기기의 시간대를 추정으로(inferredAtMigration).
            timeZone: orphan.timeZone ?? .capture(at: startTime, source: .inferredAtMigration)
        )
        saveTotalDives(loadTotalDives() + 1)
        FreediveStateEngine.clearOrphanState()
        addLog("🌊 Recovered freedive session — \(subs.count) dives, max \(String(format: "%.1f", sessionMax))m")
    }

    // 진단 CSV fd_dip_end 행의 칸 — 기록된 잠수 그대로(번호, 시작·끝 epoch s, 최대 수심, 1 Hz 샘플 수와 그 가운데 반복으로 표시된 수, 불완전 여부).
    private func freediveDipEndFields(_ sub: FreediveSubDive) -> [(String, String)] {
        [("index", "\(sub.index)"),
         ("start", sub.startedAt.map { String(format: "%.3f", $0.timeIntervalSince1970) } ?? "-"),
         ("end", sub.endedAt.map { String(format: "%.3f", $0.timeIntervalSince1970) } ?? "-"),
         ("max", String(format: "%.3f", sub.maxDepth)),
         ("samples", "\(sub.depthSamples?.count ?? 0)"),
         ("held", "\(sub.heldSampleIndices?.count ?? 0)"),
         ("incomplete", sub.incomplete == true ? "1" : "0")]
    }

    private func handleFreediveEvent(_ event: FreediveStateEngine.Event) {
        switch event {
        case .diveStarted:
            WKInterfaceDevice.current().play(.start)
            // 진단 CSV의 잠수 경계 — 한 세션의 잠수들이 한 파일에 쌓인다.
            if DiveDebugLogger.shared.isLogging {
                DiveDebugLogger.shared.event("fd_dip_start", [("index", "\(freediveEngine.subDives.count + 1)")])
            }
            // 잠수 시작은 입수와 같은 워크아웃 재시도의 기회다 — 손목이 수면에서 물에 잠긴 채면 CM DidBegin이 다시 오지 않는다.
            // 예약 상한도 입수 몫도 아닌 잠수 시작 몫을 쓴다(수면의 물 튐이 입수 몫을 다 써도 남는다). 실패한 시리즈 뒤 기다리는
            // 중이 아니면 아무것도 하지 않는다.
            sensorManager.retryWorkoutStartNow(.dipStart, reason: "fd_dip")
            // 재입수 = '아직 안 끝났다' — 워터락 해제로 떠 있던 종료 확인은 닫는다.
            if showFreediveEndPrompt {
                showFreediveEndPrompt = false
                addLog("🌊 Re-descent — freedive end prompt dismissed")
            }
            // 수심 종목: 실제 입수에서 워터락을 무장한다. Water Lock은 수면 도달로 자동 해제되지 않고
            // 사용자가 Crown을 길게 눌러야 풀리므로, 잠긴 세션에서는 다음 잠수까지 그대로 유지될 수 있다.
            // engageWaterLockOnly = 워크아웃 재시작 없음(잠수마다 HealthKit 워크아웃 중복 생성·DepthFilter 리셋 방지).
            if freediveSessionDiscipline.usesDepthSensor,
               !sessionController.isWaterLockActive {
                sessionController.engageWaterLockOnly()
            }
            freediveWaterLockActive = sessionController.isWaterLockActive
        case .diveEnded(let sub):
            WKInterfaceDevice.current().play(.stop)
            if DiveDebugLogger.shared.isLogging {
                DiveDebugLogger.shared.event("fd_dip_end", freediveDipEndFields(sub))
            }
            // v2.0 (P0 혼합노출): 서브잠수마다 조직 스냅샷 영속 — 프리다이브로 적산된 N2가 크래시로
            //   유실되지 않게(스쿠버의 인다이브 10초 주기 영속과 동일 취지, 프리다이브는 잠수 종료 단위).
            persistDiveState()
        case .targetDepthReached(let meters):
            // 2.2 (프리다이빙 알림): 기존 목표 도달 알림을 확장 — 햅틱(.success)은 그대로, 배너가 목표 수심을
            //   사용자 단위로 적는다(종전 '목표 도달'). 같은 깊이의 간격 표지는 엔진이 흡수한다(FreediveAlertPolicy).
            presentFreediveCue(.targetDepth(meters: meters, unit: settingsManager.settings.depthUnit))
        case .depthMark(let meters):
            presentFreediveCue(.depthMark(meters: meters, unit: settingsManager.settings.depthUnit))
        case .diveTimeMark(let seconds):
            presentFreediveCue(.diveTime(seconds: seconds))
        case .restTimeReached(let seconds):
            presentFreediveCue(.rest(seconds: seconds))
        case .diveTimeLimit:
            WKInterfaceDevice.current().play(.directionUp)
            showFreediveBanner("freedive.alert.timelimit".localized, kind: .warn)
        case .blackoutRisk:
            // v2.0 (P0 재설계): '치명 경고'가 아닌 정보성 알림 — 블랙아웃은 상승속도로 감지 불가(DAN).
            //   지시형 문구/danger 프레이밍 제거, 기본 비활성(설정 opt-in). 문구는 관찰 사실만 전달.
            WKInterfaceDevice.current().play(.directionUp)
            showFreediveBanner("freedive.alert.blackout".localized, kind: .warn)
        case .surfaceIntervalShort:
            WKInterfaceDevice.current().play(.retry)
            showFreediveBanner("freedive.alert.si_short".localized, kind: .warn)
        case .sessionForceEnd:
            // v1.1.7 (2026-09, 실기기 전 점검): 죽은 수심 센서 / 폭주한 수동 타이머 — 조건 없이 종료한다.
            //   이 둘은 '물속이면 유지' 판단의 대상이 아니다: 물속이 오히려 정상 상태이므로 보류하면
            //   워크아웃과 Extended Runtime이 배터리가 닳을 때까지 살아남고 기록도 남지 않는다.
            addLog("⏹️ Freedive force-end (sensor dead or manual timer runaway)")
            endFreediveSession()
        case .sessionIdleEnd:
            // 수면 장시간 무활동 → 세션 자동 종료(집계 저장 후 런처 복귀). 저장하므로 데이터 유실 없음.
            //
            // v1.1.7 (2026-09, 출시 감사): **아직 물에 있으면 종료하지 않는다.** 10분 임계는 실제
            //   프리다이빙에서 일상적이다 — 30~40 m CWT 후 회복은 보통 10~20분이고, 첫 잠수 전
            //   라인·부이·버디 준비도 그만큼 걸린다. 그 사이 세션이 조용히 끝나고 런처로 빠지면
            //   이후 잠수가 아예 기록되지 않는다(사용자는 계속 기록 중이라고 믿는다).
            //   물 접촉 증거나 워터락이 살아 있으면 유휴가 아니라 '수면 휴식'으로 본다.
            // v1.1.7 (2026-09, 감사 2차): 판정은 **물 접촉 증거**만 본다. 워터락은 물속 증거가 아니다 —
            //   Apple 워터락은 크라운을 길게 눌러야 풀리므로(watchOS 9+) 물 밖에 나온 뒤에도 계속 켜져 있고, 그 항을
            //   OR로 두면 수심 종목 세션은 영영 자동 종료되지 않았다(워크아웃·Extended Runtime·보간
            //   타이머가 배터리가 닳을 때까지 유지, 로그는 orphan에만 남음).
            //   임계 자체도 600 → 1800초로 올렸고, 엔진이 이 이벤트를 1회만 emit하도록 래치했다.
            // v2.0.1 (감사 P2 → 3라운드 정정): 보류 조건은 증거의 **나이**가 아니라 CM의 **생존**이다.
            //   [앞선 판] waterContactEvidenceIsFresh()(60 s)를 요구했다. 그런데 이 이벤트는 정의상
            //   마지막 수면복귀로부터 sessionIdleEndSec(1800 s) 뒤에 발화한다 — 그 시점에 60 s 이내의
            //   CM 상태 변화가 있을 수 없다(있었다면 idle이 아니다). 보류 분기가 **구조적으로 도달
            //   불가**가 됐고, 아직 물에 있는 다이버의 세션이 30분마다 조용히 끝나는 원래 결함이
            //   그대로 돌아왔다 — 이 안전망이 존재하는 이유가 바로 그것이다.
            //   [지금] CM이 아직 응답하는가만 본다. CM은 상태가 바뀔 때만 **알림**을 게시하지만
            //   **측정 콜백**은 물 안팎을 가리지 않고 계속 오므로, 스트림 생존이 '침묵한 CM'과
            //   '조용히 물에 떠 있는 다이버'를 가르는 유일한 축이다. CM이 죽었으면 낡은 .submerged는
            //   근거가 아니므로 예정대로 종료한다 — P2가 막으려던 배터리 소진도 그대로 막힌다.
            if vm.waterContactEvidence == .submerged, sensorManager.cmStreamIsAlive {
                addLog("⏸️ Freedive idle threshold reached but still submerged — session kept")
                showFreediveBanner("freedive.alert.still_in_water".localized, kind: .info)
            } else {
                addLog("⏹️ Freedive session idle — auto-ending")
                endFreediveSession()
            }
        case .sensorLost:
            // v2.0 (P1): 센서 끊김 즉시 시각+햅틱 — 화면의 마지막 수심이 스테일임을 명시.
            //   (자동 안전망: 얕으면 60s, 깊으면 절대 상한에서 엔진이 잠수 마감 — 기존 동작 유지)
            // 2.2.2: playHaptic을 거쳐 실패 햅틱 시각을 남긴다(같은 순간의 깊은 수심원 경고 햅틱이 비킨다). 진동 자체는 그대로 .failure 하나다.
            playHaptic(.failure)
            showFreediveBanner("freedive.alert.sensor_lost".localized, kind: .danger)
            addLog("📡 Freedive — depth sensor signal lost (stale depth held)")
        }
    }

    /// 2.2: 경고 배너(warn/danger)가 떠 있는가 — info 배너(아직 물속·수면에서 종료)는 경고가 아니다.
    private var freediveWarningBannerShown: Bool {
        freediveBanner.map { $0.kind != .info } ?? false
    }

    /// 워크아웃(HK 수심 > CoreMotion 한계)을 쓰는 세션이 진행 중인가 — 실패 토스트와 복구 캡슐이 **같은 술어**로 갈린다.
    ///   (2.2 §12에서 토스트의 인라인 식을 그대로 옮겼다 — 동작 동일.)
    private var workoutDepthSessionActive: Bool {
        effectiveDiveMode == .scuba
            ? (isDiving || isReadyMode)
            : (freediveSessionActive && (freediveSessionDiscipline.usesDepthSensor || freediveDepthCaptureEnabled))
    }

    /// 2.2 (오너 결정 2026-09-27 §12): 'Depth readings resumed'(toast.dive_session_restored, 2.2.2 문구) — 단일 햅틱 + 3 s 캡슐(아래 밴드, 탭을 받지 않음) + VoiceOver 알림.
    ///   DiveSensorManager가 **실패 토스트가 실제로 보인 뒤에 측정된** HealthKit 측정이 수심이 됐을 때만 신호를 올린다(WorkoutRestoredNotice) —
    ///   워크아웃 활성이나 버린 값(0 근처)으로는 올리지 않는다.
    ///   세션이 이미 끝났으면(워크아웃을 쓰는 세션이 없음) 조용히 넘긴다. 아직 떠 있는 실패 토스트는 거둔다 — '백업을 쓰라'와
    ///   '복구됨'이 한 화면에 함께 있지 않게. 같은 밴드의 프리다이브 정보 배너도 비킨다(드문 사건이고, 6 m 아래 수심이 돌아왔다는 쪽이 중요하다).
    private func presentWorkoutRestoredNotice() {
        guard workoutDepthSessionActive else {
            addLog("ℹ️ Workout restored outside a depth session — restored notice skipped")
            return
        }
        addLog("✅ Depth readings resumed after the no-new-depth toast", haptic: .success)
        if blockReasonToast == workoutFailureToastText { blockReasonToast = nil }
        freediveCue = nil
        AccessibilityNotification.Announcement("toast.dive_session_restored".localized).post()
        workoutRestoredSeq += 1
        let seq = workoutRestoredSeq
        withAnimation { workoutRestoredVisible = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + WorkoutRestoredNoticeLayout.displaySeconds) {
            // 이 호출이 띄운 캡슐이 아직 최신일 때만 해제.
            if workoutRestoredSeq == seq { withAnimation { workoutRestoredVisible = false } }
        }
    }

    // 깊은 수심원 경고의 토스트 문장. 복구 캡슐이 아직 떠 있는 그 토스트만 골라 거두는 데도 쓴다.
    // 6 m는 문장 안의 값이라 이웃 토스트(healthKitRequiredScubaToast)·심사 노트·너비 시험과 같은 '6 m' / '20 ft'(공백 있음, AlarmDepthText.phrase)로 쓴다.
    private var workoutFailureToastText: String {
        String(format: "toast.workout_unavailable_depth_fmt".localized,
               AlarmDepthText.phrase(meters: 6.0, unit: settingsManager.settings.depthUnit))
    }

    // 권한 한계 아래에서 새 수심이 30 s 넘게 오지 않았다(DeepSourceWarning) — 다이브마다 한 번, 토스트 문장과 실패 햅틱.
    // 토스트가 실제로 떴으므로 그 뒤에 측정된 새 HealthKit 수심이 들어오면 'Depth readings resumed'(toast.dive_session_restored)가 이어진다.
    // 2.2.2 (160): 이 순간 SENSOR LOST(스쿠버 AlarmEngine critical · 프리다이브 엔진 .sensorLost)도 같은 30 s 침묵으로 선다 — 두 독립한 1 Hz 타이머라
    //   순서가 정해져 있지 않고, 다이브 화면에는 두 실패 햅틱을 서로 비켜 주는 장치가 없었다. 문장은 즉시 보이고 **햅틱만** 늦춰 정한다(DeepSourceWarningHaptic):
    //   이미 울린 다른 실패 햅틱, 곧 울릴 SENSOR LOST(서기까지 남은 시간), 이미 나간 'Depth readings resumed'를 본다. 비키는 쪽은 이 알림이다.
    //   복구 토큰은 센서 매니저의 workoutRestoredNoticeCount다 — 토스트 문장(blockReasonToast)으로 '아직 떠 있는가'를 읽지 않는다:
    //   토스트는 문장 길이로 3 s(짧은 ko·ja·zh 문장)에 걷히므로 그 판정은 같은 3 s의 햅틱을 매번 지우고, 다른 차단 토스트가 덮어도 지운다.
    private func presentDeepSourceWarning() {
        addLog("🚨 No new depth reading below the CoreMotion limit for \(Int(DeepSourceWarning.silenceSeconds)) s")
        showBlockToast(workoutFailureToastText)
        sensorManager.noteWorkoutFailureToastShown()
        let toastAt = Date()
        let restoredCountAtToast = sensorManager.workoutRestoredNoticeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + DeepSourceWarningHaptic.settleSeconds) {
            decideDeepSourceHaptic(toastAt: toastAt, restoredCountAtToast: restoredCountAtToast, isRecheck: false)
        }
    }

    // 토스트 햅틱의 판정(첫 판정과, 곧 설 SENSOR LOST를 지나친 뒤의 다시 보기 한 번). 순수 규칙은 DeepSourceWarningHaptic.decide다.
    private func decideDeepSourceHaptic(toastAt: Date, restoredCountAtToast: Int, isRecheck: Bool) {
        // 그 사이 세션이 끝났으면 울리지 않는다(복구 캡슐과 같은 술어).
        guard workoutDepthSessionActive else { return }
        switch DeepSourceWarningHaptic.decide(toastAt: toastAt, now: Date(), otherFailureHapticAt: lastFailureHapticAt,
                                              sensorLostDueIn: sensorManager.secondsUntilSensorLost,
                                              depthResumedSinceToast: sensorManager.workoutRestoredNoticeCount != restoredCountAtToast,
                                              isRecheck: isRecheck) {
        case .play:
            playHaptic(.failure)
        case .yieldToFailureHaptic:
            addLog("ℹ️ No-new-depth haptic yielded to another failure haptic")
        case .withdrawnDepthResumed:
            addLog("ℹ️ No-new-depth haptic withdrawn — depth readings resumed")
        case .recheck(let after):
            addLog("ℹ️ No-new-depth haptic deferred — SENSOR LOST is due")
            DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                decideDeepSourceHaptic(toastAt: toastAt, restoredCountAtToast: restoredCountAtToast, isRecheck: true)
            }
        }
    }

    // 깊은 수심원 경고를 낼 수 있는 맥락 — 스쿠버 다이빙 중이거나, 수심 종목 프리다이브의 잠수 중.
    private var deepSourceWarningDiveContext: DeepSourceWarning.DiveContext {
        DeepSourceWarning.DiveContext(
            scubaDiving: effectiveDiveMode == .scuba && isDiving,
            freediveDepthDip: freediveSessionActive && freediveSessionDiscipline.usesDepthSensor
                && freediveEngine.phase == .diving)
    }

    // 센서 매니저가 이 화면의 상태로 내리는 판정들을 건다 — 워크아웃 시도의 워터락 게이트(workoutAttemptMayStart), 깊은 수심원
    // 경고의 맥락, 수심 기록 여부, 물속 Ready의 펌프. 클로저가 화면을 붙잡으므로 onDisappear가 걷는다.
    private func installDiveScreenHooks() {
        sensorManager.workoutRetryAllowed = { workoutAttemptMayStart }
        sensorManager.deepSourceWarningContext = { deepSourceWarningDiveContext }
        sensorManager.hkDepthCaptureWanted = { hkDepthCaptureWanted }
        sensorManager.hkPumpReadyInWater = { readyArmedInWater }
    }

    private func removeDiveScreenHooks() {
        sensorManager.workoutRetryAllowed = { false }
        sensorManager.deepSourceWarningContext = { .notDiving }
        sensorManager.hkDepthCaptureWanted = { true }
        sensorManager.hkPumpReadyInWater = { false }
    }

    // 다이브 전 Ready가 무장돼 있고 물속 증거가 있는가 — HealthKit 수심 펌프만 이 값을 본다(쿼리 재실행뿐, 워크아웃·잠금은 열지 않는다).
    // 권한 한계 아래에서 연 Ready는 HealthKit 말고는 수심이 없어, 재실행이 없으면 1.2 m·10 s 자동 시작이 서지 않는다.
    // 물 접촉 판정은 물속 Ready의 것(UnderwaterAutoMount.holdsReadyInWater)을 읽기만 한다 — 누가 Ready를 켰는지는 묻지 않는다.
    private var readyArmedInWater: Bool {
        isReadyMode && !isDiving
            && UnderwaterAutoMount.holdsReadyInWater(armedByUnderwaterMount: true,
                                                     calcDepth: calcDepth,
                                                     submergedEvidence: vm.waterContactEvidence == .submerged,
                                                     cmReportsOutOfWater: sensorManager.cmReportsOutOfWater)
    }

    // HealthKit 수심을 당겨 올 세션인가 — 스쿠버(Ready·센서 상실 hold·복구 대기 포함)이거나 수심을 기록하는 프리다이브 세션.
    // STA·수심 없는 DYN은 아니다: 재실행이 가져올 수심이 없다.
    private var hkDepthCaptureWanted: Bool {
        effectiveDiveMode == .scuba || freediveDepthCaptureEnabled
    }

    /// 2.2: 전체 화면 'NO DEPTH SENSOR'가 떠 있는가 — body의 오버레이와 **같은 술어**(SensorWarningScopeTests가 그쪽 문장을 고정).
    private var freediveDepthUnavailableOverlayShown: Bool {
        sensorManager.depthAvailability.isUnavailable && depthUnavailableWarningApplies && !showDiveEndConfirmation
    }

    /// 2.2 (프리다이빙 알림): 정보 알림 — 알림별 햅틱 패턴 + 3초 한 줄 배너. 모달이 아니고 탭을 받지 않는다.
    ///   (리뷰) **경고가 이긴다**: 경고 배너·전체 화면 경고·종료 확인이 떠 있으면 표지·시간·휴식 알림은 진동도 배너도 내지 않는다
    ///   (FreediveAlertCueGate). 엔진은 경고가 난 그 tick에만 미루므로, 경고 배너가 떠 있는 3–5초 동안 다음 tick의 표지가
    ///   화면에 아무 설명 없이 진동하던 구멍을 여기서 막는다. 목표 도달의 .success는 종전대로 항상 울린다.
    private func presentFreediveCue(_ cue: FreediveAlertCue) {
        let gate = FreediveAlertCueGate.decide(isTarget: cue.haptic == .targetReached,
                                               warningBannerShown: freediveWarningBannerShown,
                                               fullScreenWarningShown: freediveDepthUnavailableOverlayShown,
                                               endPromptShown: showFreediveEndPrompt)
        if gate.playHaptic { cue.haptic.play() }
        guard gate.showBanner else {
            addLog("🔕 Freedive cue suppressed under a warning: \(cue.labelKey) \(cue.value)")
            return
        }
        if gate.announce { AccessibilityNotification.Announcement(cue.announcement).post() }
        freediveCueSeq += 1
        let seq = freediveCueSeq
        withAnimation { freediveCue = cue }
        DispatchQueue.main.asyncAfter(deadline: .now() + FreediveAlertCue.displaySeconds) {
            // 이 호출이 띄운 배너가 아직 최신일 때만 해제 — 뒤이은 알림을 앞 타이머가 지우지 않게.
            if freediveCueSeq == seq { withAnimation { freediveCue = nil } }
        }
    }

    /// 프리다이브 시각 배너 표시 — 햅틱과 함께. danger는 길게(5s), 그 외 3s 후 자동 해제.
    private func showFreediveBanner(_ text: String, kind: FreediveBanner.Kind,
                                    ttlOverride: TimeInterval? = nil) {
        freediveBannerSeq += 1
        let seq = freediveBannerSeq
        withAnimation { freediveBanner = FreediveBanner(text: text, kind: kind) }
        let ttl: TimeInterval = ttlOverride ?? ((kind == .danger) ? 5 : 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + ttl) {
            // 이 호출이 띄운 배너가 아직 최신일 때만 해제 — 동일 값(블랙아웃 재발화 등)이 교체해도
            // 이전 타이머가 새 배너를 조기 해제하지 않게(값 동일성 가드의 맹점 수정).
            if freediveBannerSeq == seq { withAnimation { freediveBanner = nil } }
        }
    }

    @ViewBuilder
    /// 워터락 해제 후 뜨는 세션 종료 확인. 다이버는 방금 잠금을 풀었으므로 터치가 살아 있다.
    /// 자동 종료 카운트다운은 두지 않는다 — 무응답이 세션을 끝내면 '화면을 보려고 푼' 다이버의
    /// 이후 잠수가 통째로 기록되지 않는다.
    private var freediveEndPromptOverlay: some View {
        let accent = FreediveAccent(freediveSessionDiscipline).color
        return ZStack {
            Color.black.opacity(0.94).ignoresSafeArea()
            VStack(spacing: 10) {
                Text("freedive.end_prompt.title".localized)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(String(format: "freedive.end_prompt.detail".localized, locale: .current, freediveEngine.diveCount))   // v2.1: .stringsdict 복수형(1 dive / pl 1·2–4·5+)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                Button {
                    endFreediveSession()
                } label: {
                    Text("freedive.end_session".localized)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(accent)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    showFreediveEndPrompt = false
                    addLog("↩️ Freedive end prompt dismissed — session continues")
                } label: {
                    Text("freedive.end_prompt.continue".localized)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
        }
    }

    private func freediveBannerView(_ banner: FreediveBanner) -> some View {
        HStack(spacing: 6) {
            Image(systemName: banner.icon).font(.system(size: 13, weight: .bold))
            Text(banner.text)
                .font(.system(size: 13, weight: .heavy))
                .lineLimit(2).minimumScaleFactor(0.75)
        }
        .foregroundColor(.black)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(banner.color)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    #if DEBUG
    /// 📹 프로모 영상 캡처 전용: 실시간 다이브 프로파일을 매끄럽게 구동한다(하강→바닥→상승→안전정지→수면).
    ///   15Hz로 debug 수심을 갱신 — DepthFilter(Kalman+EMA+10Hz 보간)가 부드럽게 렌더링한다.
    ///   ~30초 1회 프로파일. DEBUG + `-promoDepth animate`에서만 호출되므로 Release 무영향.
    private func startPromoDiveAnimation() {
        if !sensorManager.debugModeActive { sensorManager.setDebugMode(true) }
        // 📹 홍보 영상용 프로파일: '수심 홀드 → 안전정지 홀드'. 홀드를 길게 잡아, 필터가 정착한
        //   꼬리 구간(상승속도≈0, 초록)만 편집에 쓴다. 중간 상승은 편집에서 크로스페이드로 감춘다.
        //   (시간초, 목표수심) 키프레임 — 선형 보간. 정착 위해 각 홀드 ~12s+ 유지.
        let keyframes: [(Double, Double)] = [
            (0.0, 18.0), (20.0, 18.0),   // 바닥 18m 홀드 — 초기 하강잔류가 ~14s에 완전 정착(ASC≈0 초록)
            (21.4, 5.0),                  // 안전정지 수심으로 상승(편집서 감춤)
            (21.4, 5.0), (40.0, 5.0)      // 안전정지 5m 홀드 — ~34s에 정착(ASC≈0 초록, 카운트다운)
        ]
        let start = Date()
        let hz = 15.0
        var tickCount = 0
        Timer.scheduledTimer(withTimeInterval: 1.0 / hz, repeats: true) { [self] timer in
            let t = Date().timeIntervalSince(start)
            if t >= keyframes.last!.0 { setDebugDepth(0.0); timer.invalidate(); return }
            // 현재 구간 찾기 + 선형 보간
            var depth = 0.0
            for i in 0..<(keyframes.count - 1) {
                let (t0, d0) = keyframes[i], (t1, d1) = keyframes[i + 1]
                if t >= t0 && t < t1 {
                    let f = (t - t0) / max(0.001, t1 - t0)
                    depth = d0 + (d1 - d0) * f
                    break
                }
            }
            setDebugDepth(depth)
            // 📹 v2.1.1 (2026-09-25, 웹사이트 영상 재촬영): 시뮬레이터에는 수온 센서가 없어 계기가 `--`를 그린다.
            //   실제 CM 수온 경로(updateTemperatureFromSubmersion — 채택 규칙 동일)로 3초마다 표본을 넣는다.
            //   바닥 23°C · 얕은 곳 25°C(수온약층). 보간한 `depth`로 고른다 — 이 클로저 안에서 @State(debugCrownDepth)를
            //   읽으면 캡처 시점 값(0)이 돌아와 늘 얕은 쪽이 골라졌다. DEBUG + `-promoDepth animate` 전용.
            if tickCount % Int(hz * 3) == 0 {
                sensorManager.updateTemperatureFromSubmersion(depth > 10 ? 23.0 : 25.0)
            }
            tickCount += 1
        }
    }
    #endif

    private func setDebugDepth(_ newDepth: Double) {
        debugCrownDepth = max(0, min(60, newDepth))
        sensorManager.setDebugDepth(debugCrownDepth)
        if debugCrownDepth > 1.5 {
            surfaceSeconds = 0
            submergedSeconds = max(submergedSeconds, 1)

            // v5 r (2026-05-29): debug 모드 강제 진입 — NDL/MAX/안전정지 즉시 동작
            // 이전엔 DiveStateEngine entry sustain (1~3초)을 기다려야 했으나, 시뮬레이터
            // 테스트 흐름에선 panel로 수심 점프 후 즉시 결과 보고 싶음.
            if sensorManager.debugModeActive && !isDiving {
                vm.stateEngine.forceEnterDiving(reason: "Debug: forced entry (debug panel)")
                if isReadyMode {
                    isReadyMode = false
                    readyModeStartTime = nil
                    readyModeElapsedSeconds = 0
                    readyModeDepthSustainSeconds = 0
                }
                performDiveStartInitialization()
                addLog("🔧 Debug fast-entry to diving at \(String(format: "%.1f", debugCrownDepth))m")
            }
        }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.click)
        #endif
    }

    /// 디버그 패널: 버튼으로 수심 조절 (Digital Crown 사용 안함 — TabView 충돌 방지)
    private var debugPanelView: some View {
        VStack(spacing: 3) {
            // 헤더
            HStack {
                Text("🔧 DEBUG")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(.orange)
                Spacer()
                // 패널만 닫기 (수심 유지)
                Button {
                    toggleDebugMode(false)
                } label: {
                    Text("HIDE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.gray.opacity(0.5))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)

            // 현재 수심 표시
            Text("\(String(format: "%.1f", debugCrownDepth))m")
                .font(.system(size: 32, weight: .bold, design: .monospaced))
                .foregroundColor(.cyan)
                .padding(.vertical, 2)

            // ±조절 버튼 (위쪽: 미세, 아래쪽: 대폭)
            HStack(spacing: 8) {
                // -5m
                debugAdjustButton("-5", delta: -5.0, color: .blue)
                // -1m
                debugAdjustButton("-1", delta: -1.0, color: .blue.opacity(0.7))
                // -0.5m
                debugAdjustButton("-.5", delta: -0.5, color: .blue.opacity(0.5))
                // +0.5m
                debugAdjustButton("+.5", delta: 0.5, color: .orange.opacity(0.5))
                // +1m
                debugAdjustButton("+1", delta: 1.0, color: .orange.opacity(0.7))
                // +5m
                debugAdjustButton("+5", delta: 5.0, color: .orange)
            }

            // 프리셋 버튼들 (자주 쓰는 수심)
            HStack(spacing: 4) {
                debugPresetButton("0", depth: 0.0)
                debugPresetButton("3", depth: 3.0)
                debugPresetButton("5", depth: 5.0)
                debugPresetButton("10", depth: 10.0)
                debugPresetButton("20", depth: 20.0)
                debugPresetButton("30", depth: 30.0)
                debugPresetButton("40", depth: 40.0)
            }

            // EXIT 버튼 (디버그 모드 완전 종료)
            Button {
                exitDebugMode()
            } label: {
                Text("EXIT DEBUG")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.7))
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.95))
    }

    /// ±조절 버튼 (수심 증감)
    private func debugAdjustButton(_ label: String, delta: Double, color: Color) -> some View {
        Button {
            setDebugDepth(debugCrownDepth + delta)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 28, height: 26)
                .background(color.opacity(0.3))
                .cornerRadius(4)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// 프리셋 수심 버튼
    private func debugPresetButton(_ label: String, depth: Double) -> some View {
        let isActive = abs(debugCrownDepth - depth) < 0.1
        return Button {
            setDebugDepth(depth)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(isActive ? .black : .white)
                .frame(width: 24, height: 22)
                .background(isActive ? Color.cyan : Color.white.opacity(0.15))
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
    }

    /// 디버그 패널 토글 (패널을 닫아도 디버그 모드는 유지됨)
    private func toggleDebugMode(_ on: Bool) {
        if on {
            // 패널 열기 + 디버그 모드 활성화
            showDebugPanel = true
            if !sensorManager.debugModeActive {
                sensorManager.setDebugMode(true)
                debugCrownDepth = depth // 현재 수심에서 시작
                sensorManager.setDebugDepth(debugCrownDepth)
                addLog("🔧 Debug mode ON")
            }
        } else {
            // 패널만 닫기 (디버그 모드는 유지 — 수심 설정 유지됨)
            showDebugPanel = false
            addLog("🔧 Debug panel closed (depth=\(String(format: "%.1f", debugCrownDepth))m maintained)")
        }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.notification)
        #endif
    }

    /// 디버그 모드 완전 종료 (수심 리셋)
    private func exitDebugMode() {
        showDebugPanel = false
        sensorManager.setDebugMode(false)
        debugCrownDepth = 0.0
        // 설정 토글도 OFF로 동기화 (onChange 재진입 방지 — 이미 false면 무시됨)
        if settingsManager.debugModeEnabled {
            settingsManager.debugModeEnabled = false
        }
        addLog("🔧 Debug mode OFF — real sensors restored")
        #if os(watchOS)
        WKInterfaceDevice.current().play(.notification)
        #endif
    }

    // MARK: - 센서 상태 인디케이터 (제거됨 — 실사용 시 불필요)
    
    // MARK: - Center View Mode (깜빡임 방지)


    // MARK: - Main Depth Content (비율 기반 — 컨테이너 fill)


    // MARK: - Normal Footer (Dynamic — config.footerFields 기반)


    /// NDL 전용 푸터 존 (프로그레스 바 + 블링킹)
    private var ndlFooterZone: some View {
        VStack(spacing: 2) {
            Text("label.ndl".localized)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(currentTheme.labelTertiary)
                .tracking(1)

            NDLProgressBar(ndl: displayedNDL, maxNDL: 99)
                .padding(.horizontal, 6)

            Text(displayedNDL >= 99 ? "∞" : "\(displayedNDL)")
                .font(DiveTypography.Watch.primaryValue)
                .foregroundColor(currentTheme.ndlColor(for: displayedNDL))
                .monospacedDigit()
                .opacity(ndlBlinking ? 0.6 : 1.0)  // v4.0.8 (audit fix U3): 0.2 → 0.6, 수중 가독성 개선
                .animation(nil, value: displayedNDL)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    /// 일반 필드 푸터 존
    /// .animation(nil) 적용: 숫자 변경 시 불필요한 애니메이션 제거
    private func genericFooterZone(for field: DiveDataField) -> some View {
        let rendered = renderer.render(field: field)
        return VStack(spacing: 2) {
            Text(rendered.label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(currentTheme.labelTertiary)
                .tracking(1)

            Text(rendered.value)
                .font(DiveTypography.Watch.primaryValue)
                .foregroundColor(rendered.valueColor)
                .monospacedDigit()
                .animation(nil, value: rendered.value)

            if !rendered.unit.isEmpty {
                Text(rendered.unit)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(currentTheme.labelTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    // MARK: - Safety Stop Footer (Figma SafetyStop.tsx — 3-Zone)

    private var safetyStopFooter: some View {
        // 구간 하한과 정지 수심은 엔진의 것을 읽는다 — 감압 정지에서 이어진 정지에 3.0 m·5 m를 쓰면
        // 3 m 정지에 떠 있는 다이버에게 '5m 하강'을 지시한다.
        let inZone = depth >= alarmEngine.safetyStop.zoneLowerBound && depth <= 6.0
        let tooDeep = depth > 6.0
        let progress = CGFloat(max(0, 180 - safetyStopSeconds)) / 180.0
        let timeText = "\(safetyStopSeconds / 60):\(String(format: "%02d", safetyStopSeconds % 60))"

        let safetyCardBg = Color(.sRGB, red: 0.08, green: 0.08, blue: 0.09)
        let safetyCardRadius: CGFloat = 16

        // Phase 1 (Pressure Slate): 3단 램프(yellow→orange→red)의 중간 raw .orange 폐기 —
        //   단일 의미 원칙(amber=caution, red=critical)에 따라 2단(앰버→레드)으로 통합.
        //   긴급도 전달은 ≤60s 레드 전환 + 카운트다운 수치가 담당.
        let timerColor: Color = safetyStopSeconds <= 60 ? DiveColors.figmaRed :
                                DiveColors.figmaYellow

        // v1.1.7 (2차 감사): 하드코딩 영어 제거 — 워터락 중 다이버가 보는 유일한 지시문이 13개 언어에서
        //   미번역이었다. 데코 카드가 이미 쓰는 동일 키(deco.*_fmt, 14개 언어 존재)로 통일.
        let stopDepthText = "\(depthStr(alarmEngine.safetyStop.nominalDepth))\(depthSymbol)"
        let statusText: String = inZone
            ? String(format: "deco.hold_at_fmt".localized, stopDepthText)
            : tooDeep ? String(format: "deco.ascend_to_fmt".localized, stopDepthText)
                      : String(format: "deco.descend_to_fmt".localized, stopDepthText)
        let statusColor: Color = inZone ? DiveColors.figmaGreen : DiveColors.figmaYellow

        return Group {
            if showSafetyStopCompleteBanner {
                // ── 안전정지 완료 ──
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(DiveColors.figmaGreen)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("label.safety_stop".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용, 레이아웃 불변
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundColor(DiveColors.figmaGreen)
                            .tracking(0.8)
                        Text("label.complete".localized)   // v1.1.7 (2차 감사): 하드코딩 영어 → 로컬라이즈
                            .font(.system(size: 18, weight: .black, design: .rounded))
                            .foregroundColor(DiveColors.figmaGreen)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: safetyCardRadius)
                        .fill(DiveColors.figmaGreen.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: safetyCardRadius)
                                .stroke(DiveColors.figmaGreen.opacity(0.4), lineWidth: 1)
                        )
                        // 2.3 Datum (§1.6): 클래식 재도안은 채운 타일이 없다 — 카드 내용은 그대로, 바탕·테두리만 뺀다.
                        //   플래그가 꺼져 있으면 불투명도 1(종전 그대로).
                        .opacity(DatumClassicOverride.tileOpacity)
                )
                .transition(.opacity)
            } else {
                // ── 안전정지 카운트다운 — 풀 카드 ──
                VStack(spacing: 4) {
                    // v2.1 (2026-09-22, 전체 점검): 머리줄이 ru·pt-BR의 HOLD, de/es/pl/ru의 ASCEND/DESCEND에서 카드 안쪽 폭
                    //   (165pt)을 넘어 두 줄로 접혔다 — 두 Text 모두 줄 제한이 없었다. 카드 높이(77pt)는 이미 꽉 차 있어 줄을
                    //   늘릴 수 없다. 한 줄에 들어가면 종전 모습(라벨 · 지시), 안 들어가면 **지시만** 그린다 — 카드 자체가 안전정지
                    //   카드라 라벨은 문맥이고, 지시('5m 유지'/'5m로 상승')가 이 화면의 유일한 행동 지시다. 둘 다 잘리지 않는다.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            Text("label.safety_stop".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용, 레이아웃 불변
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundColor(DiveColors.figmaYellow)
                                .tracking(0.8)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(statusText)
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundColor(statusColor)
                                .lineLimit(1)
                        }
                        Text(statusText)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundColor(statusColor)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }

                    Text(timeText)
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundColor(timerColor)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)

                    // Progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(white: 0.15))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(timerColor)
                                .frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: safetyCardRadius)
                        .fill(safetyCardBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: safetyCardRadius)
                                .stroke(DiveColors.figmaYellow.opacity(0.3), lineWidth: 1)
                        )
                        .opacity(DatumClassicOverride.tileOpacity)   // 2.3 Datum (§1.6): 위와 같다
                )
            }
        }
        .animation(.easeInOut(duration: 0.3), value: showSafetyStopCompleteBanner)
    }

    // MARK: - DECO Bottom Card (Ultra Layout)

    private var decoBottomCard: some View {
        let stopDepth = firstStopDepth > 0 ? firstStopDepth : max(3.0, ceil(ceiling / 3.0) * 3.0)
        let isAtStop = depth <= stopDepth + 1.5 && depth >= stopDepth - 1.5
        let isCeilingViolation = depth < ceiling

        let decoCardBg = Color(.sRGB, red: 0.08, green: 0.08, blue: 0.09)
        let decoCardRadius: CGFloat = 16

        let statusText: String
        let statusColor: Color
        if isCeilingViolation {
            statusText = "instr.ceiling_violation".localized // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용 (천장 위반), 레이아웃 불변
            statusColor = DiveColors.v5AccentRed   // v1.1.7: 시스템 .red(#FF3B30) → 팔레트 토큰(#FF5156)
        } else if depth > stopDepth + 1.5 {
            statusText = String(format: "deco.ascend_to_fmt".localized, "\(depthStr(stopDepth))\(depthSymbol)") // v1.2 (2026-06 P1): KO 현지화 — 단위심볼(m/ft) 보존 위해 %@ 포맷, 레이아웃 불변
            statusColor = DiveColors.deco
        } else if isAtStop {
            statusText = String(format: "deco.hold_at_fmt".localized, "\(depthStr(stopDepth))\(depthSymbol)") // v1.2 (2026-06 P1): KO 현지화 — 단위심볼 보존 %@ 포맷, 레이아웃 불변
            statusColor = DiveColors.safe
        } else {
            statusText = String(format: "deco.descend_to_fmt".localized, "\(depthStr(stopDepth))\(depthSymbol)") // v1.2 (2026-06 P1): KO 현지화 — 단위심볼 보존 %@ 포맷, 레이아웃 불변
            statusColor = DiveColors.ndlWarning
        }

        // 카운트다운 표시 문자열 (MM:SS)
        let countdownText: String = {
            let secs = decoStopRemainingSeconds
            let m = secs / 60
            let s = secs % 60
            return String(format: "%d:%02d", m, s)
        }()

        return VStack(spacing: 3) {
            // 헤더
            HStack {
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(DiveColors.deco)
                    // v1.1.7 (2026-09, 감사): 하드코딩 영문 → 로컬라이즈. 한국어 기기에서 이 카드의
                    //   나머지("수면까지", "정지", "+N개 더")는 한국어인데 제목만 영어였고, 같은 상태의
                    //   전체화면 오버레이는 이미 alarm.deco_required를 쓴다.
                    Text(decoStopActive ? "label.deco_stop".localized : "alarm.deco_required".localized)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundColor(decoStopActive ? DiveColors.safe : DiveColors.deco)
                        .tracking(0.5)
                }
                Spacer()
                // v1.1.4 (2026-06, 안전 리뷰): 현재 '해야 할 행동'(CEILING 위반/정지수심까지 상승/정지 유지/
                //   정지수심까지 하강)을 헤더에서 가장 크게 — 다이버가 스케줄 숫자를 읽기 전에 지금 행동을 즉시
                //   인지하게 한다. 8→12pt heavy. 색상은 기존대로 위반=red/상승=deco/유지=safe/하강=경고.
                //   레이아웃 불변(같은 헤더 행에서 reflow, minimumScaleFactor로 폭 초과 방지).
                Text(statusText)
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundColor(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            if decoStopActive {
                // ── 정지 수심 도달: 안전정지 스타일 카운트다운 ──
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Text("deco.at".localized) // v1.2 (2026-06 P1): KO 현지화 (현재 정지 수심 라벨), 레이아웃 불변
                            .font(.system(size: 9, weight: .bold, design: .rounded))   // v1.1.7: 7→9 (마스크 너머 가독 하한)
                            .foregroundColor(DiveColors.v5LabelGray)
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(depthStr(stopDepth))
                                .font(.system(size: 20, weight: .black, design: .rounded))
                                .foregroundColor(DiveColors.safe)
                                .monospacedDigit()
                            Text(depthSymbol)
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .foregroundColor(Color(white: 0.4))
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Rectangle().fill(DiveColors.safe.opacity(0.3)).frame(width: 1, height: 26)

                    VStack(spacing: 0) {
                        Text("deco.remaining".localized) // v1.2 (2026-06 P1): KO 현지화 (남은 정지 시간 라벨), 레이아웃 불변
                            .font(.system(size: 9, weight: .bold, design: .rounded))   // v1.1.7: 7→9 (마스크 너머 가독 하한)
                            .foregroundColor(DiveColors.v5LabelGray)
                        Text(countdownText)
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundColor(decoStopRemainingSeconds > 0 ? DiveColors.safe : DiveColors.deco)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                // ── 정지 수심에 아직 도달하지 않음: TOTAL을 지배적으로 + 스케줄 ──
                HStack(spacing: 8) {
                    // 왼쪽: TOTAL (지배적 크기)
                    VStack(alignment: .leading, spacing: -2) {
                        Text("label.total_to_surface".localized) // v1.2 (2026-06 P1): KO 현지화 (수면까지)
                            .font(.system(size: 9, weight: .bold, design: .rounded))   // v1.1.7: 7→9 (마스크 너머 가독 하한)
                            .foregroundColor(DiveColors.v5LabelGray)
                            .tracking(0.3)
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(decoReadingsInvalidForDisplay ? "--" : decoStopMinutesDisplayText)
                                .font(.system(size: 26, weight: .black, design: .rounded))
                                .foregroundColor(decoReadingsInvalidForDisplay ? ScubaMainScreenV2.invalidDecoValueColor
                                                 : (decoStopMinutes > 10 ? DiveColors.deco : DiveColors.ndlWarning))
                                .monospacedDigit()
                            Text("unit.min_suffix".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용 (분), 레이아웃 불변
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundColor(DiveColors.v5LabelGray)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle().fill(DiveColors.deco.opacity(0.3)).frame(width: 1, height: 36)

                    // 오른쪽: 스케줄 (위에서 아래로 = 깊은 → 얕은)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("deco.stops".localized) // v1.2 (2026-06 P1): KO 현지화 (감압 정지 스케줄 헤더), 레이아웃 불변
                            .font(.system(size: 9, weight: .bold, design: .rounded))   // v1.1.7: 7→9 (마스크 너머 가독 하한)
                            .foregroundColor(DiveColors.v5LabelGray)
                            .tracking(0.3)
                        if decoSchedule.isEmpty {
                            HStack(spacing: 3) {
                                Text("\(depthStr(stopDepth))\(depthSymbol)")
                                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                                    .foregroundColor(DiveColors.deco)
                                Text("·")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundColor(DiveColors.v5LabelGray)
                                Text("\(firstStopMinutes)'")
                                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                            }
                        } else {
                            // 상위 2개 정지만 표시 (가독성 우선, 폰트 크게)
                            ForEach(Array(decoSchedule.prefix(2).enumerated()), id: \.offset) { _, stop in
                                HStack(spacing: 3) {
                                    Text("\(depthStr(stop.depth))\(depthSymbol)")
                                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                                        .foregroundColor(DiveColors.deco)
                                        .frame(minWidth: 28, alignment: .trailing)
                                    Text("·")
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .foregroundColor(DiveColors.v5LabelGray)
                                    Text("\(stop.minutes)'")
                                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                                        .foregroundColor(.white)
                                        .monospacedDigit()
                                }
                            }
                            // 정지가 3개 이상이면 +N more 표시
                            if decoSchedule.count > 2 {
                                Text(String(format: "deco.more_stops_fmt".localized, decoSchedule.count - 2)) // v1.2 (2026-06 P1): KO 현지화 (추가 정지 개수), 레이아웃 불변
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundColor(DiveColors.v5LabelGray)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: decoCardRadius)
                .fill(decoCardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: decoCardRadius)
                        .stroke(DiveColors.deco.opacity(0.4), lineWidth: 1)
                )
                // 2.3 Datum (§1.6): 클래식 재도안은 채운 타일이 없다 — 감압 안내·스케줄은 그대로, 바탕·테두리만 뺀다.
                .opacity(DatumClassicOverride.tileOpacity)
        )
    }

    // MARK: - Main Dive View (Garmin/Suunto Style)

    // MARK: - Main Dive View (Professional Instrument Panel)
    //
    // 설계 원칙:
    //   1) 수심이 화면을 지배 — 1초 안에 읽을 수 있어야 함
    //   2) 모든 요소는 명확한 목적이 있어야 함 — 장식 요소 없음
    //   3) 시각적 우선순위: 수심 > 경고 > 다이빙 시간 > 보조 데이터
    //   4) 우상단은 시스템 시계 영역 — UI 배치 금지

    // MARK: - Apple Watch Ultra Scuba UI (Figma recreation)

    var scubaUltraDiveComputerView: some View {
        Group {
            if sessionController.sensorLostHoldActive && !sessionController.sensorLostHoldOverlayCollapsed {
                // v1.1.4 (2026-07, 안전 리뷰): 수중 재부팅 후 센서 영구 상실 추정 → 자동 종료 대신 'NO SENSOR' hold.
                // v2.0.1 (오너 결정 #2): 액션 버튼으로 접으면 아래 계기 화면이 보인다 — 수심 파생값은 '--',
                //   수심 자리는 적색 점멸, 원인 칩은 SENSOR LOST로 hold가 계속됨을 알린다.
                sensorLostHoldView
            } else if showDiveEndConfirmation {
                diveEndConfirmationView
            } else if showDecoViolationAlert {
                decoViolationAlertView
            } else if showDiveStartSplash {
                diveStartSplashView
            } else if showWaterlockReleased {
                waterlockReleasedView
            } else if showDiveSummary {
                diveSummaryView
            } else if !sessionController.sensorLostHoldActive && !isDiving && !isReadyMode && lastDiveEndTime != nil && !sessionController.pendingUnderwaterRecovery && (noFlyRemainingSeconds > 0 || surfaceIntervalSeconds < 6 * 3600) {
                // v2.0.1: hold는 isDiving == false라 접은 hold가 이 SURFACE 화면으로 떨어지면 '수면 모드'로 읽힌다 — 제외.
                // v2.1 (2026-09-22, 전체 점검): **수중 재부팅 복구 대기(≤15 s)도 제외한다.** 대기도 isDiving == false인
                //   살아 있는 다이브인데, 재실행 시 restorePersistedDiveState가 직전 다이브의 lastDiveEndTime(48 h 이내)과
                //   비행금지를 되살려 놓으므로 그날 두 번째 다이브에서 이 조건이 참이 됐다 — 18 m의 다이버에게
                //   'SURFACE · 비행금지 11h 20min · 수면 휴식 95:12'가 떴다. 대기 화면은 '--' 계기판이어야 한다
                //   (depthReadingsUnavailable 참조). 이 항과 hold 항을 합치면 정확히 `!depthReadingsUnavailable`이다(!isDiving 하에서).
                // v5 p (2026-05-28): SURFACE 화면 = 다이빙 종료 후 표시.
                // 조건: 다이빙 종료 + (NoFly 남음 OR 6시간 이내) — 너무 오래된 다이빙은 자동 hide
                // DESAT (수면 휴식 경과) = surfaceIntervalSeconds (0부터 카운트업).
                V5SurfaceModeView(
                    noFlyRemainingSeconds: noFlyRemainingSeconds,
                    surfaceIntervalSeconds: surfaceIntervalSeconds
                )
            } else if UIRenewal.phase4WatchRenderer {
                // Phase 4 (Pressure Slate §D-3): VNext 렌더러 — 렌더만 교체, tick1s·엔진 비접촉.
                //   flag OFF(Release·-uirLegacy) = 기존 V5/클래식 그대로(3-렌더러 병행).
                VNextDiveScreen(
                    vm: vm,
                    depthSymbol: depthSymbol,
                    maxDepthText: vm.presentation.maxDepthFormatted,
                    currentDepthMeters: depth,
                    maxDepthMeters: maxDepth,
                    diveTimeText: DiveFormatting.timeString(from: diveSeconds),
                    tempText: vnextTempText,
                    displayedNDL: displayedNDL,
                    decoRequired: decoRequired,
                    firstStopDepthText: depthStr(firstStopDepth),
                    ceilingText: ceilingDisplayText,          // P1-3: 연속 ceiling(STOP과 구분)
                    ttsMinutes: displayTTSMinutes,              // P1-3: V5 동일 표시 계산 공용화
                    ascentDisplayValue: vnextAscentValueText,   // P1-3: ft/m 변환 표시
                    ascentUnitLabel: vnextAscentUnitLabel,
                    tempUnitLabel: vnextTempUnitLabel,
                    safetyStopActive: showSafetyStopOverlay || decoStopActive,
                    safetyStopRemainingSeconds: showSafetyStopOverlay
                        ? max(0, safetyStopSeconds)
                        : (decoStopActive ? max(0, decoStopRemainingSeconds) : firstStopMinutes * 60),
                    heartRate: liveHeartRate,
                    gasTimeRemainingMin: (isDiving && liveGasEstimate.gasTimeRemainingMin >= 0)
                        ? liveGasEstimate.gasTimeRemainingMin : nil,
                    // v1.1.7: 이미 계산된 예비압 판정을 그대로 전달(표시 전용 — 산식 불변).
                    gasBelowReserve: isDiving && liveGasEstimate.belowReserve
                    // 2026-07-25 (오너 지시): End 버튼 제거 — 다이브 중 터치 컨트롤 없음(순수 계기).
                    //   수동 종료 경로는 자동 감지(출수/수면/얕은수심 고착)의 확인 화면이 전담.
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScubaMainScreenV2(
                    showsDebugChip: sensorManager.debugModeActive && !showDebugPanel,
                    debugChipText: sensorManager.debugModeActive && !showDebugPanel ? String(format: "%.1f", debugCrownDepth) : nil,
                    diveModeTitle: "DIVE MODE",
                    depthFormatted: depthReadingsUnavailable ? "--" : vm.presentation.depthFormatted,
                    maxDepth: maxDepth,
                    ascentRateDisplay: vm.presentation.ascentRateDisplay,
                    ndl: displayedNDL,
                    ndlBlinking: ndlBlinking,
                    diveTime: DiveFormatting.timeString(from: diveSeconds),
                    avgDepth: avgDepth,
                    tempDisplay: tempDisplay,
                    tankConfig: loadTankConfig(),
                    gasEstimate: isDiving ? liveGasEstimate : nil,
                    heading: heading,
                    gfLow: gfLow,
                    gfHigh: gfHigh,
                    isDiving: isDiving,
                    decoRequired: decoRequired,
                    heartRate: liveHeartRate,
                    batteryLevel: batteryLevel,
                    batteryIconName: batteryIconName,
                    batteryColor: batteryColor,
                    isReadyMode: isReadyMode,
                    // 안전정지/DECO 시 하단 카드. v5 레이아웃은 hero가 inline으로 처리해 이 override를 무시하지만,
                    // 클래식(legacy) 레이아웃은 이 override로 안전정지 카운트다운 + 단계별 감압(decoBottomCard)을 표시한다.
                    // (이전엔 nil이라 클래식 라이브 화면에서 안전정지/감압 안내가 누락됨 — AOD 호출부와 동일하게 맞춤.)
                    bottomOverride: showSafetyStopOverlay ? AnyView(safetyStopFooter) :
                                   decoRequired && isDiving ? AnyView(decoBottomCard) : nil,
                    bottomPageIndex: $bottomPageIndex,
                    displayConfig: settingsManager.activeDisplayConfig,
                    // v5.0 (2026-05-28): 새 V5 시안 props
                    depthMeters: depthReadingsUnavailable ? 0 : depth,
                    firstStopDepth: firstStopDepth,
                    firstStopMinutes: firstStopMinutes,
                    decoTotalMinutes: decoStopMinutes,
                    // v1.2 (2026-06 정밀): 화살표/ASC를 알람과 같은 엔진 calcDepth-delta rate에서 공급 —
                    //   sensorManager.depthRate(Kalman windowed)는 HK 샘플 갭에 0으로 수렴해 상승속도 과소표시.
                    //   presentation.ascentRateDisplay(m/min, 엔진 EMA)를 m/s로 환산해 알람 로직과 시각 지표 일치. 알람 경로 무변경.
                    ascentRateMps: vm.presentation.ascentRateDisplay / 60.0,
                    // 계단 수심(측정 쌍의 속도)일 때는 화면이 그린 수심의 변화로 속도를 만들지 않는다 — 계단을 속도로 읽는다.
                    localAscentFallbackAllowed: sensorManager.sparseDepthRateMps == nil,
                    // v5 j: 안전정지 또는 DECO 활성 시 v5SafetyStopReference 자동 + 실시간 카운트
                    // v5 r (2026-05-29): 카운트 카드는 '실제 정지 수심에 도달(decoStopActive)'했을 때만 표시.
                    //   deco 의무는 수심 옆 DECO 배지로 항상 알림 — 60m에서 "↑3m 가라"는 직상승 오해 방지.
                    isSafetyStopActive: showSafetyStopOverlay || decoStopActive,
                    // v2.0 (오너 요청): 정지 전에도 STOP AT이 '무엇이 예정돼 있는지'를 말한다.
                    //   설정된 안전정지 수심과 표준 3분(AlarmEngine.totalSeconds).
                    plannedSafetyStopDepth: safetyStopDepth,
                    plannedSafetyStopSeconds: 180,
                    safetyStopPlanned: safetyStopRequired && !safetyStopCompleted,
                    // v5 o: DECO 시엔 실시간 decoStopRemainingSeconds 사용 (사용자가 정지 수심에 있을 때 카운트다운).
                    //       decoStopActive가 false (아직 정지 수심 도달 전)면 firstStopMinutes * 60 (정적 안내).
                    safetyStopRemainingSeconds: showSafetyStopOverlay
                        ? max(0, safetyStopSeconds)
                        : (decoStopActive ? max(0, decoStopRemainingSeconds) : firstStopMinutes * 60),
                    safetyStopDepth: showSafetyStopOverlay ? safetyStopDepth : firstStopDepth,
                    // v2.1 (2026-09-22, 전체 점검): 구간 밖에서 멈춘 안전정지의 엔진 잔여 — STOP AT이 예정값 '5m / 3:00' 대신
                    //   엔진이 들고 있는 남은 시간을 그린다(ScubaMainScreenV2.heldSafetyStopSeconds).
                    safetyStopEngineRemainingSeconds: safetyStopSeconds,
                    // v5 n / 📸 v2.1 (2026-09-23): 캡처 오버라이드는 PromoLayoutOverride 한 곳 — Release에선 사용자 설정 그대로.
                    useLegacyLayout: PromoLayoutOverride.resolve(userSetting: settingsManager.activeDisplayConfig.useLegacyDiveLayout),

                    // v5 r (2026-05-28): V5 NEW에서 banner 대신 DEPTH 색상/깜빡임으로 alarm 표시
                    alarmLevelRaw: scubaDepthAlarmLevelRaw,
                    depthSignalRaw: isDiving ? scubaDepthSignal.rawValue : 0,
                    alarmFlashing: (isDiving && alarmBanner.isFlashing) || sessionController.sensorLostHoldActive,
                    alarmCauseCode: v5CauseChipInfo?.code,
                    alarmCauseIcon: v5CauseChipInfo?.icon,
                    alarmCauseColor: v5CauseChipInfo?.color ?? DiveColors.v5AccentOrange,
                    depthDerivedValuesUnavailable: depthReadingsUnavailable,
                    decoReadingsInvalid: isDiving && vm.decoReadingsInvalidThisDive,   // 수심을 오래 잃은 다이브 — NDL·TTS는 끝까지 '--'(DecoReadingsValidity)
                    ascentRateUnknown: isDiving && vm.presentation.ascentRateUnknown,    // 새 측정이 한동안 오지 않아 속도를 모른다 — ASC RATE '--'
                    tempIsMeasured: sensorManager.hasFreshSensorTemperature,
                    oxygenCNSPercent: oxygenCNSForDisplay,      // v2.2 (lane B): 가스·탱크 페이지
                    oxygenOTU24h: oxygenOTU24hForDisplay,
                    oxygenCNSKnown: oxygenCNSKnownForDisplay,           // v2.2 (cns 레인): '—' = 데이터 부족
                    oxygenOTU24hKnown: oxygenOTU24hKnownForDisplay,
                    oxygenModelRangeExceeded: oxygenModelRangeExceededForDisplay,
                    compassManager: sensorManager.compassManager,
                    isDebugMode: sensorManager.debugModeActive && !PromoCapture.hidesDebugChrome,
                    onDebugTap: {
                        showDebugPanel.toggle()
                        #if os(watchOS)
                        WKInterfaceDevice.current().play(.click)
                        #endif
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        // v2.1 (2026-09-22, 전체 점검): idle 탈출구 — Ready가 거절되면(HealthKit 꺼짐 · 권한 거부 · 감압 위반 잠금) 또는
        //   로그북 START DIVE로 Ready 없이 들어오면 0 m 계기판에 갇혔다. 판정은 IdleDiveViewExit 한 곳이다.
        .overlay {
            // 리뷰 반영(2026-09-22): V5는 첫 페이지(히어로)에서만 — 페이지 2·4는 'DEPTH m'·'TANK START' 라벨이 그 모서리(x 12..)에서
            //   시작해 갈매기표가 라벨 위에 겹쳤다. 클래식 레이아웃은 헤더 아이콘 자리를 대신하므로 페이지와 무관하다.
            if idleDiveViewExitAvailable
                && IdleDiveViewExit.cornerIsFree(legacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout,
                                                 pageIndex: bottomPageIndex) {
                idleDiveViewExitButton
            }
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): idle 탈출구를 그려도 되는가 — 살아 있는 다이브(hold · 복구 대기)와 물 접촉 중에는 아니다.
    private var idleDiveViewExitAvailable: Bool {
        IdleDiveViewExit.isAvailable(
            isScuba: effectiveDiveMode == .scuba,
            isDiving: isDiving,
            isReadyMode: isReadyMode,
            isDiveEnding: isDiveEnding,
            sessionActive: settingsManager.isDivingActive,
            sensorLostHoldActive: sessionController.sensorLostHoldActive,
            pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
            modalShowing: showDiveEndConfirmation || showDecoViolationAlert || showDiveStartSplash
                || showWaterlockReleased || showDiveSummary,
            inWater: vm.waterContactEvidence == .submerged || calcDepth >= IdleDiveViewExit.inWaterDepthMeters)
    }

    /// 시계의 왼쪽 거울 자리(내비게이션 막대의 뒤로 가기 자리)에 갈매기표 하나. 타일 없음 — 검정 위의 회색 글리프.
    ///   클래식 레이아웃은 헤더의 물결 아이콘 자리를 검정으로 덮고 그 자리에 그린다('‹ DIVE MODE').
    private var idleDiveViewExitButton: some View {
        // 📸 v2.1 (2026-09-23): 캡처 오버라이드는 PromoLayoutOverride 한 곳 — Release에선 사용자 설정 그대로.
        let legacy = PromoLayoutOverride.resolve(userSetting: settingsManager.activeDisplayConfig.useLegacyDiveLayout)
        return GeometryReader { geo in
            // V5 캔버스는 min(w/205, h/251)로 균일 확대·가운데 정렬, 클래식은 확대 없이 좌상단 기준이다.
            let scale = legacy ? 1 : min(geo.size.width / 205, geo.size.height / 251)
            let originX = legacy ? 0 : (geo.size.width - 205 * scale) / 2
            let originY = legacy ? 0 : (geo.size.height - 251 * scale) / 2
            let center = legacy ? IdleDiveViewExit.legacyGlyphCenter : IdleDiveViewExit.glyphCenter
            Button(action: exitIdleDiveView) {
                ZStack {
                    if legacy {
                        Rectangle()
                            .fill(Color.black)
                            .frame(width: IdleDiveViewExit.legacyIconMask.width,
                                   height: IdleDiveViewExit.legacyIconMask.height)
                    }
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(white: 0.8))
                }
                .frame(width: IdleDiveViewExit.hitSize, height: IdleDiveViewExit.hitSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: originX + center.x * scale, y: originY + center.y * scale)
            .accessibilityLabel(Text("common.close".localized))
        }
        .ignoresSafeArea()
    }

    /// v2.1 (2026-09-22, 전체 점검): 권한 거부 오버레이의 닫기 — 프리다이브 시작 차단 화면이면 그 화면의 취소와 같은 동작,
    ///   스쿠버 idle이면 idle 탈출구와 같은 동작. 살아 있는 세션·다이브 위에서는 버튼을 내지 않는다(nil).
    private var permissionOverlayBackAction: (() -> Void)? {
        if effectiveDiveMode == .freedive {
            return freediveSessionActive ? nil : { cancelFreediveStartup() }
        }
        return idleDiveViewExitAvailable ? { exitIdleDiveView() } : nil
    }

    /// idle 다이브 뷰를 닫고 런처로 — Ready 취소와 같은 통로(.ExitDiveView). 판정을 한 번 더 본다(탭과 틱 사이의 상태 변화).
    private func exitIdleDiveView() {
        guard idleDiveViewExitAvailable else { return }
        addLog("↩️ Idle dive view closed by user", haptic: .click)
        NotificationCenter.default.post(name: .ExitDiveView, object: nil)
    }

    // v3.3 정리: `mainDiveView`와 `scubaFixedLayoutView`는 dead code였음 (어디서도 참조되지 않음)
    // 실제 렌더링은 `scubaUltraDiveComputerView` (`ScubaMainScreenV2` 사용)만 담당
    // 중복 dive end confirmation / decoViolation overlay 렌더링도 함께 제거됨

    // MARK: - Figma Component: Ascent Rate + NDL Bar


    // MARK: - Figma Component: Metric Card (TIME / AVG / TEMP)


    // MARK: - Dive Time Header (상단 좌측 — 시스템 시계 회피)
    //
    // 우상단은 watchOS 시스템 시계 영역 → 좌측 정렬만 사용
    // 다이빙 시간 = 3번째 우선순위 (수심, 경고 다음)

    /// 통일 계기판 헤더 — 모든 탭에서 공유
    /// tab == nil: 메인 다이빙 화면 (녹화 빨간점 표시)
    /// tab != nil: 서브 탭 (탭 라벨 표시)
    private func instrumentHeader(tab: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let tab = tab {
                Text(tab)
                    .font(.system(size: 10, weight: .black))
                    .foregroundColor(DiveColors.figmaCyan)
                    .tracking(1)
            } else {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .opacity(isDiving ? 1 : 0)
            }

            Text(DiveFormatting.timeString(from: diveSeconds))
                .font(.system(size: 15, weight: .heavy, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.white)
                .animation(nil, value: diveSeconds)

            HStack(spacing: 2) {
                Image(systemName: "heart.fill")
                    .foregroundColor(liveHeartRate > 0 ? DiveColors.figmaRed : Color(white: 0.3))
                    .font(.system(size: 8))
                if liveHeartRate > 0 {
                    Text("\(liveHeartRate)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(Color(white: 0.6))
                        .animation(nil, value: liveHeartRate)
                } else {
                    Text("--")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(white: 0.3))
                }
            }

            if batteryLevel >= 0 {
                HStack(spacing: 2) {
                    Image(systemName: batteryIconName)
                        .foregroundColor(batteryColor)
                        .font(.system(size: 8))
                    Text("\(Int(batteryLevel * 100))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(Color(white: 0.6))
                }
            }

            Spacer(minLength: 0)

            if isReadyMode && !isDiving {
                Text("READY")
                    .font(.system(size: 9, weight: .black))
                    .foregroundColor(.black)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(DiveColors.figmaYellow)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }

            if decoRequired {
                Text("DECO")
                    .font(.system(size: 9, weight: .black))
                    .foregroundColor(.black)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(DiveColors.figmaRed)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
    }

    // MARK: - Dive End Confirmation Overlay

    /// v2.1 (2026-09-22, 전체 점검): 두 조판 중 **들어가는 첫째**를 그린다 — 평소는 종전 모습(regular), 선택 행이 쌓여
    ///   넘치면 dense. 종전 단일 VStack은 고착 얕은 수심·감압 변형에서 251pt를 넘어 위아래가 잘렸다(CONTINUE DIVE가
    ///   화면 밖으로 약 20pt, 첫 줄은 시계 행). 조판값과 근거는 DiveEndPromptLayout, 예산은 테스트가 14개 언어로 잰다.
    ///   위 여백은 시스템 시계 행(y 8..28)을 비운다.
    private var diveEndConfirmationView: some View {
        ViewThatFits(in: .vertical) {
            diveEndPromptContent(DiveEndPromptLayout.regular(compact: compactWatch))
            diveEndPromptContent(DiveEndPromptLayout.dense(compact: compactWatch))
        }
        .padding(.horizontal, DiveEndPromptLayout.horizontalPadding)
        .padding(.top, DiveEndPromptLayout.topInset)
        .padding(.bottom, DiveEndPromptLayout.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.94).ignoresSafeArea())
    }

    /// 카운트다운 — Phase 4 수동 창은 표시하지 않음(자동 종료 없음, 조건 2).
    /// ⚠️ 2026-07-25 현재 `.manual` 생산자 없음(End 버튼 폐기) — 이 값은 항상 참이라
    ///   카운트다운은 상시 노출된다. 수동 종료 진입점을 되살릴 때만 다시 유효해진다.
    ///   (판정 로직 자체는 DiveEndPromptLogic에 테스트와 함께 보존)
    private var diveEndPromptShowsCountdown: Bool {
        !(UIRenewal.phase4WatchRenderer && vm.diveEndPromptSource == .manual)
    }

    private func diveEndPromptContent(_ m: DiveEndPromptLayout.Metrics) -> some View {
        // v2.1 (2026-09-22, 전체 점검): 정보 블록 · (최소 간격을 가진) 여백 · 버튼 블록. 여백을 스택의 자식 사이 간격에
        //   섞지 않아야 세로 합이 예측된다 — DiveEndPromptLayout.contentHeight와 같은 식이다.
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: m.spacing) {
                // v4.0.8 (audit fix M12): 센서 이상으로 종료 시 사유 명시.
                // v2.1 (2026-09-22, 전체 점검): 줄 제한 2가 es/it/pl/ru의 긴 사유를 잘랐다 — 세로로 자라게 두고, 넘치면 dense가
                //   이 진단 행을 뺀다(이 창에서 행동으로 이어지지 않는 문구다).
                if m.showsReadinessRow && sensorManager.sensorReadiness != .ready && sensorManager.sensorReadiness != .debugOnly {
                    HStack(spacing: 4) {
                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                            .font(.system(size: 11))
                            .foregroundColor(DiveColors.figmaYellow)
                        Text(sensorManager.sensorReadiness.localizedDescription)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DiveColors.figmaYellow)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // 현재 수심 표시 (수중이면 강조)
                if depth > 1.0 {
                    HStack(spacing: 2) {
                        Text(vm.presentation.depthFormatted)
                            .font(.system(size: m.depthSize, weight: .black, design: .monospaced))
                            .foregroundColor(DiveColors.figmaCyan)
                        Text(depthSymbol)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(white: 0.4))
                    }
                    Text("label.still_submerged".localized)
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(DiveColors.figmaYellow)
                        .tracking(1)
                        .lineLimit(1)
                }

                // v1.1.5 (2026-07, 외부 리뷰 P1): 감압 의무 잔존 시 확인창 안에 위반 경고 명시 —
                //   V5 위험 칩이 이 전면 확인창에 가려질 수 있으므로, 사용자가 실제로 보는 화면에 직접 표시.
                if decoRequired {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .black))
                        Text("label.deco_violation".localized)
                            .font(.system(size: 11, weight: .black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundColor(DiveColors.figmaRed)
                }

                // P1-2 재검증: 확인 중 핵심 계기 — Release 공용(무플래그). CEIL=연속 ceiling(안전 올림),
                //   STOP=첫 정지 수심, TTS=V5 동일 표시식, 상승률은 사용자 단위(ft/min·m/min).
                // v2.1 (2026-09-22, 전체 점검): 감압 분기에서는 상승률을 붙이지 않는다. 'CEIL 3.0m · STOP 3m · TTS 4MIN'만으로
                //   ≈177pt인데 상승률('0 m/min' ≈46pt)과 행(173pt)을 나눠 써서 0.75 하한에서도 넘쳤고 **TTS가 잘렸다**
                //   ('TTS 4M…', 피트에서는 'TTS 1…'). 감압 줄이 한 줄을 다 쓴다. 과속 상승은 아래 알람 문구가 말한다.
                if decoRequired {
                    Text(DiveEndPromptLayout.decoInstrumentText(ceiling: ceilingDisplayText, stop: depthStr(firstStopDepth),
                                                                unit: depthSymbol, ttsMinutes: displayTTSMinutes,
                                                                ttsInvalid: decoReadingsInvalidForDisplay))
                        .font(.system(size: 11, weight: .black))
                        .foregroundColor(DiveColors.figmaRed)
                        .lineLimit(1)
                        .minimumScaleFactor(DiveEndPromptLayout.instrumentMinimumScale)
                        .monospacedDigit()
                } else {
                    HStack(spacing: 6) {
                        Text("NDL \(decoReadingsInvalidForDisplay ? "--" : (displayedNDL >= 99 ? "∞" : "\(displayedNDL)"))")
                            .font(.system(size: 11, weight: .black))
                            .foregroundColor(decoReadingsInvalidForDisplay ? ScubaMainScreenV2.invalidDecoValueColor
                                             : DiveColors.ndlColor(for: displayedNDL))
                        Text("\(vnextAscentValueText) \(vnextAscentUnitLabel.lowercased())")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(white: 0.7))
                    }
                    .lineLimit(1)
                    .monospacedDigit()
                }
                // v2.1 (2026-09-22, 전체 점검): 한 줄 + 0.75(7.5pt)는 8pt 하한 아래였고 긴 문구(de alarm.depth_sensor_limit
                //   ≈298pt)는 그래도 잘렸다. 두 줄까지 두고 바닥을 8.0pt로 올린다 — 모든 알람 문구가 들어가는지 테스트가 잰다.
                if vm.presentation.alarmBanner.level != .info {
                    Text(vm.presentation.alarmBanner.message)
                        .font(.system(size: 10, weight: .black))
                        .foregroundColor(vm.presentation.alarmBanner.level == .critical ? DiveColors.figmaRed : DiveColors.figmaYellow)
                        .lineLimit(DiveEndPromptLayout.alarmLines)
                        .minimumScaleFactor(DiveEndPromptLayout.alarmMinimumScale)
                        .multilineTextAlignment(.center)
                }

                if m.countdownInline {
                    // dense: 제목과 카운트다운이 한 줄 — 진행 막대는 생략(숫자가 남은 시간을 말한다).
                    HStack(spacing: DiveEndPromptLayout.inlineCountdownSpacing) {
                        Text("dive.end_confirmation".localized)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(DiveEndPromptLayout.inlineTitleMinimumScale)
                        if diveEndPromptShowsCountdown {
                            Text("\(diveEndConfirmCountdown)")
                                .font(.system(size: m.countdownSize, weight: .black, design: .monospaced))
                                .foregroundColor(diveEndConfirmCountdown <= 10 ? DiveColors.figmaRed : .white)
                                .monospacedDigit()
                                .fixedSize()
                        }
                    }
                } else {
                    if diveEndPromptShowsCountdown {
                        Text("\(diveEndConfirmCountdown)")
                            .font(.system(size: m.countdownSize, weight: .black, design: .monospaced))
                            .foregroundColor(diveEndConfirmCountdown <= 10 ? DiveColors.figmaRed : .white)
                            .monospacedDigit()

                        // v4.0.8 (audit fix M2): 60초 자동 종료 progress bar — 사용자가 시간 인지 가능.
                        if m.showsProgressBar {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.15))
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(diveEndConfirmCountdown <= 10 ? DiveColors.figmaRed : DiveColors.figmaYellow)
                                        .frame(width: geo.size.width * (Double(60 - diveEndConfirmCountdown) / 60.0))
                                }
                            }
                            .frame(height: 4)
                            .padding(.horizontal, 4)
                        }
                    }

                    Text("dive.end_confirmation".localized)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: m.spacing)
            VStack(spacing: m.spacing) {
                // 종료 버튼 — Phase 4 수동 창은 2.5초 hold 2차 확인(조건 2), 그 외 기존 즉시 버튼.
                // ⚠️ 2026-07-25 현재 `.manual` 생산자 없음 → hold 분기는 도달 불가, 항상 즉시 버튼.
                //   ("vnext.hold_to_end" 14로케일 키는 재도입 대비 보존 — 미사용이지 누락 아님)
                if UIRenewal.phase4WatchRenderer && vm.diveEndPromptSource == .manual {
                    Text("vnext.hold_to_end".localized)
                        .font(.system(size: 14, weight: .black))
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                        .foregroundColor(isHoldingEndDive ? .black : DiveColors.figmaRed)
                        .frame(maxWidth: .infinity, minHeight: 44)   // Phase 6: 글러브 타깃
                        .background(isHoldingEndDive ? DiveColors.figmaRed : DiveColors.figmaRed.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 2.5, maximumDistance: 30) {
                            confirmEndDive()
                        } onPressingChanged: { pressing in
                            isHoldingEndDive = pressing
                            if pressing { playHaptic(.click) }
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(Text("vnext.hold_to_end".localized))
                } else {
                    Button(action: { confirmEndDive() }) {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 12))
                            Text("dive.end_button".localized)
                                .font(.system(size: 14, weight: .black))
                                .minimumScaleFactor(DiveEndPromptLayout.buttonMinimumScale)
                                .lineLimit(1)
                        }
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, m.buttonVerticalPadding)
                        .background(DiveColors.figmaRed)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                // 계속 다이빙 버튼 — 시안, 다이빙 지속을 명확히 표현
                Button(action: { cancelEndDive() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "figure.pool.swim")
                            .font(.system(size: 12))
                        Text("dive.continue_button".localized)
                            .font(.system(size: 14, weight: .black))
                            .minimumScaleFactor(DiveEndPromptLayout.buttonMinimumScale)
                            .lineLimit(1)
                    }
                    .foregroundColor(DiveColors.figmaCyan)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, m.buttonVerticalPadding)
                    .background(Color(white: 0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - UX: Dive Start Splash (2초간 "DIVING" 표시)

    private var diveStartSplashView: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 28))
                .foregroundColor(DiveColors.figmaCyan)
            // v2.1 (2026-09-22, 전체 점검 — 폴란드어 라이브 다이브 캡처): 28pt + 자간 4는 한 단어가 화면 폭보다 길면
            //   **단어 중간에서** 줄을 바꿨다 — pl `NURKOWANI / E`, ru `ПОГРУЖЕНИ / Е`. de `TAUCHGANG LÄUFT`는 두 줄.
            //   한 줄로 고정하고 폭에 맞게 줄인다(가장 긴 de도 8pt 하한 위 — DiveStartSplashFitTests가 잰다).
            Text("label.diving".localized)
                .font(.system(size: DiveStartSplash.titleSize, weight: .black))
                .foregroundColor(DiveColors.figmaCyan)
                .tracking(DiveStartSplash.titleTracking)
                .lineLimit(1)
                .minimumScaleFactor(DiveStartSplash.titleMinimumScale)
            Text("label.water_lock_on".localized)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(DiveColors.v5LabelGray)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, DiveStartSplash.horizontalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.95).ignoresSafeArea())
    }

    // MARK: - UX: Waterlock Released Confirmation

    private var waterlockReleasedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.open.fill")
                .font(.system(size: 32))
                .foregroundColor(DiveColors.figmaGreen)
            Text("label.unlocked".localized)
                .font(.system(size: 18, weight: .black))
                .foregroundColor(DiveColors.figmaGreen)
                .tracking(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.95).ignoresSafeArea())
    }

    /// v1.1.4 (2026-07, 안전 리뷰): 수중 재부팅 후 센서 영구 상실 추정 hold 화면 — 자동 종료 대신 강한 신호 유지.
    ///   워터락은 유지되고(수중에서 자동 해제 금지) 백업 컴퓨터로 확인·상승한다. 로그는 hold 진입이 아니라
    ///   종료(finalizeSensorLostHold→endDive) 시 한 번만 완성본으로 저장된다(중복 로그 방지). 실제 종료 경로는
    ///   출수(수면 자동 인식) 또는 Crown으로 워터락 해제 후 화면 탭이다(.onTapGesture — 'Action Button 3초'는 미배선).
    private var sensorLostHoldView: some View {
        VStack(spacing: 10) {
            Image(systemName: "sensor.tag.radiowaves.forward.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(DiveColors.v5AccentRed)
            Text("recovery.no_sensor_title".localized)
                .font(.system(size: 17, weight: .black))
                .foregroundColor(DiveColors.v5AccentRed)
                .tracking(1)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Text("recovery.no_sensor_ascend".localized)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 8)
            Text("recovery.no_sensor_end_hint".localized)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(white: 0.65))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            // v2.0.1 (오너 결정 #2): 워터락 중에도 되는 출구를 화면이 알려야 한다 — 접을 뿐 경고는 계속된다.
            Text("recovery.no_sensor_action_hint".localized)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(white: 0.65))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.97).ignoresSafeArea())
        // v1.1.4 (2026-07, 안전 리뷰 수정): 실제로 동작하는 종료 경로. 워터락 중엔 탭이 시스템에 막히므로
        //   Crown으로 워터락을 풀어야 하고(그때 CM이 살아있으면 WaterSubmersionDidEnd로 자동 종료됨),
        //   CM이 죽어 자동이 안 오면 잠금해제 후 화면을 탭해 수동 종료한다. (이전 문구의 '액션버튼 길게'는
        //   beginForceEnd 호출자가 없어 실제로 미배선 → 문구-동작 불일치였음.)
        .contentShape(Rectangle())
        .onTapGesture { finalizeSensorLostHold() }
    }

    /// v2.0.1 (감사): '수심 없음' 경고(전체화면 오버레이 + .failure 햅틱)가 **적용되는 상태** — 두 채널의 단일 술어.
    ///   · 스쿠버: 다이브 중(isDiving).
    ///   · 프리다이브: **수심을 쓰는 세션**(수심 종목, 또는 울트라에서 수심을 기록하는 DYN)의 잠수 중.
    ///     STA와 비-울트라 DYN은 수심 센서가 없거나 쓰지 않는다 — 종전에는 세션 시작 15 s 뒤부터
    ///     '수심 센서 없음 — 백업 컴퓨터로 상승' 전체화면이 모든 홀드를 덮었고, 불투명한 오버레이가 탭을 삼켜
    ///     (비-울트라엔 액션 버튼도 없다) 홀드 정지 버튼을 누를 수 없었다.
    ///     프리다이브 수면 휴식 중에는 적용되지 않는다(1d6132f 불변식 — 팔을 부표에 걸쳐 둔 휴식마다 햅틱이 울렸다).
    ///   · 센서 상실 hold 중에는 hold 화면이 대신 말한다.
    private var depthUnavailableWarningApplies: Bool {
        let depthDisciplineActive: Bool
        if effectiveDiveMode == .scuba {
            depthDisciplineActive = isDiving
        } else {
            let sessionUsesDepth = freediveSessionDiscipline.usesDepthSensor || freediveDepthCaptureEnabled
            depthDisciplineActive = sessionUsesDepth
                && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive)
        }
        return depthDisciplineActive && !sessionController.sensorLostHoldActive
    }

    // 수심 측정이 overlay 임계를 넘겨 끊겼을 때의 전체 화면. 다이브를 끝내지 않고, 다음 수심이 수락되면 바로 사라진다.
    // 마지막 수심 줄을 지우면 안 된다 — 다이버가 백업 컴퓨터와 견줄 유일한 값이다.
    private var transientDepthUnavailableView: some View {
        VStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(DiveColors.v5AccentRed)
            Text("recovery.no_sensor_title".localized)
                .font(.system(size: 17, weight: .black))
                .foregroundColor(DiveColors.v5AccentRed)
                .multilineTextAlignment(.center)
            Text("recovery.no_sensor_ascend".localized)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            Text(String(format: "label.last_depth_fmt".localized, "\(depthStr(max(depth, calcDepth)))\(depthSymbol)"))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(Color(white: 0.6))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.97).ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }

    // MARK: - UX: Post-Dive Summary (레거시: 5초 자동 소멸 / Phase 4: Done까지 유지 — 조건 3)

    private var diveSummaryView: some View {
        ScrollView {
        VStack(spacing: 6) {
            // v2.1 (2026-09-22, 워치 디자인 점검): 제목은 **시계 왼쪽 폭 안에서 왼쪽 정렬**이다. 종전에는 가운데 정렬이라
            //   영어 'DIVE COMPLETE'의 마지막 글자가 시스템 시계(x 150..193, y 8..28)에 덮였다(실제 다이브 캡처로 확인) —
            //   한국어 '다이브 완료'는 짧아서 드러나지 않았다. 시계는 앱이 그 위에 그릴 수 없는 영역이라 글자가 가려진다.
            //   폭 예산은 히어로와 같은 규칙: 왼쪽 여백 20에서 x 148까지 128pt. 긴 언어(de 'TAUCHGANG ABGESCHLOSSEN')는
            //   두 줄로 접힌다 — 축소는 0.85(10.2pt)까지만, 잘림 없음. SummaryHeaderClockZoneTests가 14개 언어를 실측한다.
            Text("label.dive_complete".localized)
                .font(.system(size: DiveSummaryHeader.fontSize, weight: .black))
                .foregroundColor(DiveColors.figmaGreen)
                .tracking(DiveSummaryHeader.tracking)
                .lineLimit(2)
                .minimumScaleFactor(DiveSummaryHeader.minimumScale)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: DiveSummaryHeader.titleWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, DiveSummaryHeader.leadingInset)

            Rectangle()
                .fill(DiveColors.figmaGreen.opacity(0.3))
                .frame(height: 1)
                .padding(.horizontal, 20)

            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text("MAX")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    // v1.2 (2026-06 P2): 사용자 단위 변환 — 기존엔 raw 미터값을 ft 라벨과 함께 표시(피트 사용자 오표시).
                    Text(depthStr(summaryMaxDepth))
                        .font(.system(size: compactWatch ? 19 : 22, weight: .black, design: .monospaced))
                        .foregroundColor(DiveColors.figmaCyan)
                        .monospacedDigit()
                    Text(depthSymbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color(white: 0.4))
                }
                .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(Color(white: 0.2))
                    .frame(width: 1, height: 40)

                VStack(spacing: 2) {
                    Text("TIME")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text(DiveFormatting.timeString(from: summaryDuration))
                        .font(.system(size: compactWatch ? 19 : 22, weight: .black, design: .monospaced))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    // v1.1.5 (2026-07): 값이 이미 MM:SS(장시간 H:MM:SS)라 "min" 라벨은 "32:45 min"으로
                    //   오해를 유발("32.75분?"). 콜론 포맷이 자체 설명적이므로 단위 라벨 제거(높이만 유지).
                    Text(" ")
                        .font(.system(size: 9, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 8)

            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text("AVG")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    // v1.2 (2026-06 P2): 사용자 단위 변환 (raw 미터 → ft/m).
                    // v2.1 (2026-09-22, 전체 점검): 0 = 모름(복구 finalize가 누적값을 되살리지 못한 다이브)이면 '—', 단위 없음.
                    //   'AVG 0.0 m'는 옆의 실측 MAX와 함께 측정값처럼 읽혔다. 높이는 TIME 칸처럼 빈 글자로 유지한다.
                    let avgKnown = DiveSummaryAvgDepth.isKnown(summaryAvgDepth)
                    Text(avgKnown ? depthStr(summaryAvgDepth) : DiveSummaryAvgDepth.unknownText)
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(white: 0.7))
                        .monospacedDigit()
                    Text(avgKnown ? depthSymbol : " ")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color(white: 0.4))
                }
                .frame(maxWidth: .infinity)

                // 수온 샘플이 없었던 다이브에서는 칸 자체를 그리지 않는다 — 없는 값을 0°로 적지 않는다.
                if let summaryTemp {
                    Rectangle()
                        .fill(Color(white: 0.2))
                        .frame(width: 1, height: 30)

                    VStack(spacing: 2) {
                        Text("TEMP")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(DiveColors.v5LabelGray)
                        // v1.2 (2026-06 P2): °F 설정 반영 + 단위 라벨 동적화 (기존엔 섭씨값+하드코딩 'C').
                        Text("\(settingsManager.settings.temperatureUnit == .fahrenheit ? Int(UnitConversion.celsiusToFahrenheit(summaryTemp).rounded()) : Int(summaryTemp.rounded()))°")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(white: 0.7))
                            .monospacedDigit()
                        Text(settingsManager.settings.temperatureUnit == .fahrenheit ? "F" : "C")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(white: 0.4))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)

            // P1-2 재검증: 요약 푸터(No-Fly·SI·DECO·저장 상태·OS 잠금 라인·Done)는
            //   Release 공용 — 렌더러 플래그와 무관(5초 자동 소멸 폐지의 대체 흐름).
            summaryPhase4Footer
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.95).ignoresSafeArea())
    }

    /// Phase 4 (조건 3) 요약 푸터 — 값은 기존 계산 소스 그대로(노플라이/SI는 라이브 카운터).
    private var summaryPhase4Footer: some View {
        VStack(spacing: 6) {
            Rectangle()
                .fill(Color(white: 0.2))
                .frame(height: 1)
                .padding(.horizontal, 20)

            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text("NO FLY")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text(noFlyRemainingSeconds > 0
                         ? "\(Int((Double(noFlyRemainingSeconds) / 3600.0).rounded(.up)))h"
                         : "—")
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundColor(noFlyRemainingSeconds > 0 ? DiveColors.figmaYellow : Color(white: 0.7))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                Rectangle().fill(Color(white: 0.2)).frame(width: 1, height: 30)

                VStack(spacing: 2) {
                    // v1.1.7 (2026-09 감사): "SURF INT"는 이 앱이 만든 임의 축약이라 비영어권에서 해독이 안 됐다.
                    //   MAX/AVG/TEMP/NO FLY/DECO는 모든 다이브 컴퓨터가 쓰는 계기 관례어라 그대로 두고,
                    //   표면휴식만 실제 다이빙 표준 약어인 "SI"(Surface Interval — PADI 테이블/컴퓨터 공용)로 바꾼다.
                    Text("SI")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text(DiveFormatting.timeString(from: surfaceIntervalSeconds))
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(white: 0.7))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                Rectangle().fill(Color(white: 0.2)).frame(width: 1, height: 30)

                VStack(spacing: 2) {
                    Text("DECO")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text(summaryDecoViolated ? "VIOL" : "OK")
                        .font(.system(size: 16, weight: .black, design: .monospaced))
                        .foregroundColor(summaryDecoViolated ? DiveColors.figmaRed : DiveColors.figmaGreen)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 8)

            // P1-2: OS 워터락이 아직 걸려 있으면 잠금 해제 안내 — 실제 해제 후에만 Done 활성.
            if osWaterLockActive {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                    // 감사 확정(2026-07-25): 표시 텍스트만 영문 하드코딩이고 VoiceOver만
                    // 로케일화돼 있던 불일치 — 같은 키를 표시에도 사용(계기 고정 용어 아님).
                    // 긴 로케일 대비 2줄 허용(1줄 minSF 0.75로는 40mm에서 잘림).
                    Text("a11y.dive_ended_unlock".localized)
                        .font(.system(size: 10, weight: .black))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .minimumScaleFactor(0.75)
                }
                .foregroundColor(DiveColors.figmaYellow)
                .accessibilityLabel(Text("a11y.dive_ended_unlock".localized))
            }

            // 저장 상태 — finalize(isDiveEnding) 완료 전 'Saving…', 완료 후 'Saved'.
            HStack(spacing: 4) {
                if isDiveEnding {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .bold))
                    Text("vnext.saving".localized)
                        .font(.system(size: 11, weight: .bold))
                } else if summaryDiveWasLogged {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("vnext.saved".localized)
                        .font(.system(size: 11, weight: .bold))
                } else {
                    // v2.1 (2026-09-25, 리뷰 반영): 입수 임계(1.2 m)에 못 미친 다이브는 로그·아이폰 전송을 건너뛴다
                    //   (finalize의 minLogDepth 가드). 갑판 수동 시작 뒤 워터락 해제로 끝낸 다이브가 그 경우인데, 요약이
                    //   '저장됨 ✓'이라 말하면 로그북에 없는 다이브를 찾게 된다.
                    Image(systemName: "minus.circle")
                        .font(.system(size: 10, weight: .bold))
                    Text("vnext.not_saved".localized)
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundColor(isDiveEnding ? DiveColors.figmaYellow
                             : (summaryDiveWasLogged ? DiveColors.figmaGreen : Color(white: 0.6)))

            // Done — 저장 finalize 완료 + 실제 워터락 해제 전엔 비활성(조건 3).
            Button {
                showDiveSummary = false
                NotificationCenter.default.post(name: .ExitDiveView, object: nil)
            } label: {
                Text("vnext.done".localized)
                    .font(.system(size: 14, weight: .black))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)   // Phase 6: 글러브 타깃
                    .background(DiveColors.figmaGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            // P1-2: Done 게이트도 OS 워터락 단일 권위(osWaterLockActive) — 앱 플래그 미사용.
            .disabled(isDiveEnding || osWaterLockActive)
            .opacity((isDiveEnding || osWaterLockActive) ? 0.4 : 1.0)
            .padding(.horizontal, 8)
        }
    }

    // MARK: - 감압 위반 락아웃 메인 화면 (중앙 뷰)


    /// v4.0.8 (audit fix U2): Deco lockout 강제 해제 — 5초 long-press.
    @State private var lockoutOverrideProgress: Double = 0
    @State private var lockoutOverrideTask: Task<Void, Never>? = nil

    private var decoLockoutOverrideButton: some View {
        VStack(spacing: 2) {
            Text("lockout.long_press_override".localized)
                .font(.system(size: 8, weight: .semibold))
                .foregroundColor(Color(white: 0.6))
                .multilineTextAlignment(.center)
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.15))
                    .frame(height: 8)
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(DiveColors.figmaRed.opacity(0.8))
                        .frame(width: geo.size.width * lockoutOverrideProgress, height: 8)
                }
                .frame(height: 8)
            }
            .frame(maxWidth: 100)
        }
        .gesture(
            LongPressGesture(minimumDuration: 5.0, maximumDistance: 30)
                .onChanged { _ in
                    if lockoutOverrideTask == nil {
                        lockoutOverrideTask = Task { @MainActor in
                            for i in 1...50 {
                                try? await Task.sleep(nanoseconds: 100_000_000)
                                if Task.isCancelled { return }
                                lockoutOverrideProgress = Double(i) / 50.0
                            }
                        }
                    }
                }
                .onEnded { _ in
                    decoViolationUntilTimestamp = 0
                    decoViolationRemainingSeconds = 0
                    lockoutOverrideProgress = 0
                    lockoutOverrideTask?.cancel()
                    lockoutOverrideTask = nil
                    addLog("🔓 Deco lockout MANUALLY OVERRIDDEN by user (long-press 5s)", haptic: .failure)
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onEnded { _ in
                    if lockoutOverrideProgress < 1.0 {
                        lockoutOverrideTask?.cancel()
                        lockoutOverrideTask = nil
                        lockoutOverrideProgress = 0
                    }
                }
        )
    }

    // MARK: - 감압 위반 경고 오버레이

    private var decoViolationAlertView: some View {
        VStack(spacing: 8) {
            Spacer()

            // 경고 아이콘
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 36))
                .foregroundColor(DiveColors.figmaRed)

            Text("label.deco_violation".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용
                .font(.system(size: 16, weight: .black))
                .foregroundColor(DiveColors.figmaRed)

            Text("deco.violation.body".localized)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color(white: 0.7))
                .multilineTextAlignment(.center)

            // v5 r (2026-05-29): 24h 락아웃 정책 제거 → 비차단 경고 안내로 교체 (거짓 정보 방지).
            //   이전엔 자물쇠+"24시간 다이빙 차단"을 표시했으나 실제로는 차단하지 않음 → 다이버 오인.
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                Text("deco.violation.advisory".localized)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundColor(.orange)
            .multilineTextAlignment(.center)
            .padding(.top, 4)

            Spacer()

            // 확인 버튼
            Button(action: { showDecoViolationAlert = false }) {
                Text("common.ok".localized)
                    .font(.system(size: 14, weight: .black))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(DiveColors.figmaRed)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.96).ignoresSafeArea())
        // v5 r (2026-05-29) 안전 수정: 물속에서는 터치가 안 되므로 탭으로만 닫히는 모달이 다이버를 가둘 수 있음.
        //   8초 후 자동 닫힘 + 햅틱. (정책: 24h 하드 락아웃 제거 — 차단하지 않고 경고만, 로그 기록 + NoFly 유지.
        //   락아웃 타임스탬프는 더 이상 설정되지 않으며 락아웃 화면은 dead code.)
        // v2.0 (감사): 자동 해제 타이머는 세팅 지점(finalize)으로 옮겼다 — AOD에서는 이 뷰가
        //   생성되지 않아 .onAppear가 영영 실행되지 않기 때문이다. 여기서는 햅틱만 남긴다
        //   (화면을 실제로 본 시점에 울리는 것이 맞고, 타이머를 여기서도 걸면 이중 무장이 된다).
        .onAppear {
            playHaptic(.failure)
        }
    }

    /// v4.0.8 (audit fix M8): 차단 이유 toast 표시 (자동 사라짐).
    /// v2.1 (2026-09-22, 전체 점검): 표시 시간을 글자 수에 맞춘다(3–6 s) — 세 줄짜리 행동 지시를 3초에 읽을 수 없었다.
    ///   그리고 **자기 토스트만** 지운다. 전에는 3초 뒤 무엇이 떠 있든 nil로 만들어, 앞 토스트의 타이머가 1초 전에 뜬
    ///   새 토스트를 1초 만에 지웠다.
    private func showBlockToast(_ message: String) {
        blockReasonToast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + WatchTopBannerText.toastDuration(for: message)) {
            if blockReasonToast == message { blockReasonToast = nil }
        }
    }

    // MARK: - v4.0.8 (audit fix U5): Safety Stop Incomplete Banner

    /// 안전정지 미완료 알림 — surfacing 진입 시 5초간 자동 표시.
    /// 햅틱은 AlarmEngine 가 이미 발화 (CAUTION double pattern); 이건 시각 cue.
    /// 2.2 (fix/classic-truncation): 클래식(Datum OFF)은 시계를 비켜 가는 ClassicTopBanner로 그린다 — 종전 띠는 화면 폭 전체라
    ///   영어 'SAFETY STOP INCOMPLETE'의 끝('ETE')이 시계 밑에 있었다(실오버레이 캡처). 글자는 알람 배너와 같은 10pt(종전 11pt):
    ///   세 배너가 한 기하·한 측정을 쓰고, pl·ru도 세 줄 안(수심 숫자 위)에서 끝난다.
    /// 2.2 (오너 추가 결정 5, 2026-09-28 — Datum 클래식 켜기 전 필수): else(= Datum 클래식 — 배너 게이트가 클래식 전용이라 V5는 오지 않는다)는
    ///   종전 채운 주황 띠(스택 y 4, 시계 밑) 대신 DatumTopBanner다 — 주의색 글자·글리프·헤어라인, 채운 면 없음, 첫 줄은 머리줄 자리.
    @ViewBuilder
    private var safetyStopIncompleteBanner: some View {
        if classicClockNotchBanners {
            ClassicTopBanner(text: "alarm.safety_stop_incomplete".localized,
                             icon: "exclamationmark.triangle.fill",
                             iconWidth: ClassicTopBannerLayout.alarmIconWidth,
                             foreground: .white,
                             background: Color.orange.opacity(0.92))
        } else {
            DatumTopBanner(text: "alarm.safety_stop_incomplete".localized,
                           icon: "exclamationmark.triangle.fill",
                           iconWidth: ClassicTopBannerLayout.alarmIconWidth,
                           color: DatumTopBannerTone.safetyStopIncomplete)
        }
    }

    // MARK: - v3.3: Alarm Banner (탭하면 acknowledge)

    /// 탭 가능한 알람 배너 — 물리적 조건이 지속되어도 사용자 인지 시 깜빡임/반복 햅틱 중단
    // MARK: - v5 Compact Alarm Cause Chip (V5 NEW 모드 — 풀배너 대신 원인만 compact 표시)

    /// 최상위 활성 알람 (원인 칩용) — 레벨+우선순위(deco/ppo2 우선) 정렬, 배너와 동일 기준.
    private var v5TopAlarm: ActiveAlarm? {
        alarmEngine.topPriorityAlarm
    }

    /// v1.1.4 (2026-06): V5 알람 원인 칩 정보 — MAX 줄 우측 소형 칩용(상단 오버레이 칩 대체).
    ///   엔진 알람(warning 이상) 우선, 없으면 비엔진 aux 알람(목표/저수온/수심제한). isDiving 한정.
    ///   v2.0.2 (2026-09): **레이아웃 한정이 아니다.** 클래식(레거시)도 같은 판정을 받되, 상단 배너가
    ///   구조적으로 못 내보내는 두 센서 원인(SENSOR DELAY · 센서 상실 hold)만 가져간다 — 배너 조건은
    ///   `isDiving && alarmBanner.level >= .warning`이라 caution 과 isDiving == false 가 둘 다 빠진다.
    ///   엔진 알람·배터리는 클래식에 이미 배너가 있으므로 칩으로 중복시키지 않는다. aux(목표/저수온/
    ///   수심제한/감압 위반)는 클래식에도 시각 신호가 전혀 없는 같은 계열의 구멍이지만, 코드가 로컬라이즈
    ///   문자열이라 14개 로케일 폭 실측이 선행돼야 해 별건으로 남긴다(V5 히어로 102pt에서도 미측정).
    ///   nil이면 칩 미표시.
    ///   v2.0.1 (감사 3라운드 · 오너 결정 #1·#2): 우선순위를 AlarmCauseChipPolicy 한 곳으로 옮겼다.
    ///   센서 상실 hold(SENSOR LOST) > 천장 위반(CEILING ↓, 물속일 때만) > 엔진 알람(warning 이상)
    ///   > SENSOR DELAY(caution) > 배터리 > aux. 순위 근거는 AlarmCauseChipPolicy.choose 주석에 있다.
    ///   v2.2 (cns 레인): CNS 100 % 래치 칸이 엔진 알람 바로 아래에 들어가고, 래치 중에는 배터리 치명·danger aux가 그 위다(V5만).
    ///   2.2 통합 w1 → 오너 추가 결정 2 #1(2026-09-27): 래치 뒤에 새로 뜬 행동 가능한 경고(엔진 경고 셋 · STOP MISSED)가 활성인 동안
    ///   그 위로 간다(AlarmCauseChipPolicy.latchWarningPreemptionEnabled = true). 해제되면 'CNS 100%' 칩이 돌아온다.
    ///   SENSOR DELAY는 AlarmEngine의 **같은 활성 알람**에서 파생된다 — 햅틱을 낸 규칙이 활성인 동안만 칩이
    ///   있고, 해제되는 틱에 함께 사라진다(SensorDelayIndicatorTests). 종전에는 caution을 칩이 걸러
    ///   원인 없는 진동만 남았다.
    private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {
        // 2.2 통합 w1: CNS 100 % 래치 **뒤에** 새로 뜬, 지금 행동할 수 있는 엔진 경고(급상승·NDL·ppO₂ 1.4) — 엔진의 활성 알람과 래치
        //   시각에서만 판정한다. 칩을 가져가는 것은 choose의 게이트(latchWarningPreemptionEnabled — 오너 추가 결정 2 #1로 켜짐)가 켜져
        //   있을 때다. 이 호출부는 게이트 인자를 넘기지 않는다(기본 인자가 그 값이다 — 근거는 AlarmCauseChipPolicy.choose).
        let latchPreemptingWarning = alarmEngine.cnsCriticalLatched
            ? AlarmCauseChipPolicy.actionableWarningNewerThanCnsLatch(alarmEngine.activeAlarms, latchedAt: alarmEngine.cnsCriticalLatchedAt)
            : nil
        let kind = AlarmCauseChipPolicy.choose(
            isDiving: isDiving,
            sensorLostHoldActive: sessionController.sensorLostHoldActive,
            // 천장 위반은 배너가 아니라 **활성 알람**에서 읽는다(바로 아래 sensorDelayActive 와 같은 출처).
            //   배너가 무엇을 들고 있든 위반이 가려지지 않는다. 두 값은 같은 틱의 같은 객체에서 나온다 —
            //   alarmBanner/alarmEngineActiveAlarms 는 coreOutput 에서 한 문장 블록으로 함께 갱신되고,
            //   .idle 로 내리는 유일한 자리(다이브 시작 초기화)는 바로 앞에서 coreEngine.reset() 이
            //   alarmEngine.reset() 까지 부른다.
            // 물 밖 증거는 tick1s 의 수면 감압 경보(:5181)와 **같은 단일 소스**를 쓴다 — 그래야 '물 밖'에
            //   대한 두 화면의 판단이 갈리지 않는다. 물 밖이면 칩은 빨간 DECO 로 남는다(재하강 지시 금지).
            ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(alarmEngine.activeAlarms,
                                                                               outOfWaterEvidence: sensorManager.scubaSurfaceExitEvidence),
            // v2.2 (lane B 리뷰): CNS 80 %(caution)는 이 칸에 들어가지 않는다 — 안전정지 일시중지의 warning 배너와 짝지으면
            //   CNS 가 warning 처럼 올라 SENSOR DELAY·배터리·aux 를 누른다. CNS caution 은 맨 아래 칸(cnsCautionActive)으로.
            engineAlarmAtLeastWarning: alarmBanner.level >= .warning && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(v5TopAlarm),
            sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(alarmEngine.activeAlarms),
            batteryWarningShown: showBatteryWarning,
            auxAlarmPresent: v5AuxAlarm != nil,
            cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(alarmEngine.activeAlarms),
            // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 %는 엔진 **래치**에서 — 수면 게이트·안전정지 배너가 배너를 가져가도
            //   다이브 끝까지 칩이 남는다(잠깐 떴다 사라지는 경고 금지).
            cnsCriticalLatched: alarmEngine.cnsCriticalLatched,
            actionableWarningNewerThanCnsLatch: latchPreemptingWarning != nil,
            // 'STOP MISSED'(안전정지 미완료) — 래치 중에도 활성인 동안 칩을 가져간다(게이트 켜짐). V5에서만(클래식은 aux를 칩으로 그리지 않는다, 아래 게이트).
            auxAlarmIsActionableWarning: !settingsManager.activeDisplayConfig.useLegacyDiveLayout
                && (v5AuxAlarm.map { AlarmCauseChipPolicy.auxIsActionableWarning(text: $0.text) } ?? false),
            // v2.2 (cns 레인 리뷰): 래치 중에도 칩을 가져가는 두 치명 신호 — 배터리 ≤ 5 %와 danger aux(수면 'DECO VIOLATION'·수심 한계).
            //   래치가 그 위였을 때는 수면 감압 위반의 10초 `.failure`가 'CNS 100%' 칩 아래에서 울렸다. 근거는 AlarmCauseChipPolicy.choose.
            //   클래식은 두 원인 모두 칩으로 그리지 않으므로(aux는 미표시, 배터리는 자체 배너) 거기서는 CNS 칩을 지우기만 한다 → V5만.
            batteryCriticalShown: !settingsManager.activeDisplayConfig.useLegacyDiveLayout
                && showBatteryWarning && batteryWarningLevel == .critical,
            auxAlarmIsDanger: !settingsManager.activeDisplayConfig.useLegacyDiveLayout && v5AuxAlarm?.kind == .danger)
        #if DEBUG
        // 시험 훅(CM 한계 2 m)이 켜져 있으면 다른 원인이 칩을 원하지 않을 때 'TEST 2M'을 띄운다 — 실측 수심을 버리고 있다는 표시.
        // 가장 낮은 자리다: 실제 원인(센서·감압·배터리)을 가리지 않는다.
        if kind == .none, DepthTestHooks.shared.cmLimit2m {
            return (DepthTestHooks.cmLimitChipIcon, DepthTestHooks.cmLimitChipCode, DiveColors.v5AccentOrange)
        }
        #endif
        // v2.0.2 (2026-09): 레이아웃 게이트를 판정 **뒤로** 옮긴다 — 두 레이아웃이 한 판정을 공유한다.
        //   2.0.1의 시각 수정(원인 칩)이 V5 경로에만 붙어, 클래식에서는 SENSOR DELAY가 진동만 남고
        //   센서 상실 hold는 원인을 말할 자리가 화면에 하나도 없었다(배너는 isDiving + warning 게이트).
        //   게이트는 하나뿐이다 — 렌더러(ScubaMainScreenV2.depthSection)는 코드 문자열을 다시 거르지
        //   않는다. 같은 결정을 타입이 다른 두 곳에서(Kind vs String) 내리면 조용히 갈라진다.
        //   v2.2 (lane B 리뷰): CNS caution 도 클래식이 가져간다 — 클래식 배너는 warning 이상이라 80 %를 구조적으로 못 낸다
        //   (SENSOR DELAY 와 같은 이유). 칩이 없으면 클래식에서 80 % 햅틱이 화면 없이 울린다.
        //   v2.2 (cns 레인): CNS 100 %도 클래식이 칩으로 가져간다 — 단 클래식 배너가 이미 그 문장을 싣고 있을 때는 겹치지 않는다
        //   (안전정지 배너가 배너를 가져간 동안·수면에서는 칩이 대신 남는다).
        if settingsManager.activeDisplayConfig.useLegacyDiveLayout,
           kind != .sensorLostHold, kind != .sensorDelay, kind != .cnsCaution, kind != .actionableWarning,
           !(kind == .cnsCritical && !AlarmCauseChipPolicy.classicBannerCarriesCnsCritical(bannerLevel: alarmBanner.level, topAlarm: v5TopAlarm)) { return nil }
        switch kind {
        case .sensorLostHold:
            return ("sensor.tag.radiowaves.forward.fill", AlarmCauseChipPolicy.sensorLostCode, DiveColors.v5AccentRed)
        case .ceilingViolation:
            // 천장 위반은 감압 필요와 같은 AlarmType.deco 라 v5AlarmCauseDisplay(top.type) 로는 갈리지
            //   않는다 — 종전에는 두 상태가 똑같은 'DECO' + 위 화살표였고 주황/빨강 색만 달랐다.
            //   색은 상태 술어 뒤에서만 쓰는 토큰이라 여기서는 고정 빨강이 맞다(위반은 정의상 critical).
            //   이 케이스에 가드나 분기를 넣지 말 것 — 정책이 이미 판정을 끝냈고, 여기서 nil 을 돌리면
            //   다섯 페이지 전부에서 알람 시각이 **통째로 사라진다**(HEAD 보다 나쁘다).
            //   CeilingViolationChipTests 가 이 케이스 본문을 문자 단위로 고정한다.
            return (AlarmCauseChipPolicy.ceilingViolationIcon, AlarmCauseChipPolicy.ceilingViolationCode, DiveColors.v5AccentRed)
        case .engineAlarm:
            guard let top = v5TopAlarm else { return nil }
            let d = v5AlarmCauseDisplay(top.type)
            let c: Color = (alarmBanner.level == .critical) ? DiveColors.v5AccentRed : DiveColors.v5AccentOrange
            return (d.icon, d.code, c)
        case .actionableWarning:
            // 2.2 통합 w1: CNS 100 % 래치 뒤의 새 경고(게이트 latchWarningPreemptionEnabled — 오너 추가 결정 2 #1로 켜짐) — 그 원인의 코드
            //   (ASCENT·NDL·PPO₂)를 경고 색(주황)으로. 색은 이 케이스 자체가 상태 술어다(경고 규칙이 활성일 때만 온다). 클래식도 그린다:
            //   클래식 배너는 최상위(CNS 치명) 문장에 묶여 있다.
            guard let warning = latchPreemptingWarning else { return nil }
            let d = v5AlarmCauseDisplay(warning.type)
            return (d.icon, d.code, DiveColors.v5AccentOrange)
        case .sensorDelay:
            return ("clock.badge.exclamationmark", AlarmCauseChipPolicy.sensorDelayCode, DiveColors.v5AccentOrange)
        case .battery:
            // v2.0.1 (감사): 배터리 경고는 V5에서 상단 타일 배너 대신 이 칩으로(치명 ≤5%는 다이브 끝까지 유지).
            let pct = Int(batteryLevel * 100)
            let color: Color = batteryWarningLevel == .critical ? DiveColors.v5AccentRed : DiveColors.v5AccentOrange
            return ("battery.0percent", "BATT \(pct)%", color)
        case .aux:
            guard let aux = v5AuxAlarm else { return nil }
            return (aux.icon, aux.text, aux.color)
        case .cnsCritical:
            // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 % — 고정 빨강, 다이브 끝까지. 색은 이 케이스 자체가 상태 술어다(래치).
            return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCriticalCode, DiveColors.v5AccentRed)
        case .cnsCaution:
            // v2.2 (lane B 리뷰): CNS 80 % — 주황(caution). 색은 이 케이스 자체가 상태 술어다(규칙이 활성일 때만 온다).
            return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCode, DiveColors.v5AccentOrange)
        case .none:
            return nil
        }
    }

    /// 알람 종류 → (SF심볼, 짧은 코드). 다이브 표준 약어라 비로컬라이즈(DECO 배지와 동일 관용).
    private func v5AlarmCauseDisplay(_ type: AlarmType?) -> (icon: String, code: String) {
        switch type {
        case .ascentRate: return ("arrow.up.circle.fill", "ASCENT")
        case .ndl:        return ("timer", "NDL")
        case .deco:       return ("arrow.up.to.line", "DECO")
        case .ppo2:       return ("lungs.fill", "PPO₂")
        case .safetyStop: return ("pause.circle.fill", "SAFETY STOP")
        case .sensor:     return ("sensor.tag.radiowaves.forward.fill", "SENSOR")
        // v2.2 (lane B): 산소 노출 누적 — 순위 근거는 AlarmCauseChipPolicy.cnsCode 주석.
        case .cns:        return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCode)
        case .depthLimit:
            // v1.1.7 (2차 감사): 하드코딩 "40M" 제거 — 피트 사용자는 화면 전체가 ft인데 칩만 미터였다.
            //   센서 한계값을 사용자 단위로 변환 + 행동 문구도 로컬라이즈(14개 언어 — 2.2 통합 w2부터 'SHALLOWER' 계열).
            //   v2.1: 토큰은 AlarmDepthText 한 곳에서 만든다 — 미니멀 상단 배너(alarm.depth_sensor_limit*)와 같은 값("40M" / "131FT").
            let limitText = AlarmDepthText.token(meters: DiveThresholds.sensorMaxDepthNominal,
                                                 unit: settingsManager.settings.depthUnit)
            return ("gauge", String(format: "alarm.depth_limit_fmt".localized, limitText))
            // v1.1.4 (2026-07, 안전 리뷰): 40m 센서 한계 초과 시
            //   가장 눈에 띄는 신호(칩)가 'DEPTH LIMIT'(무행동)이라 약했다 → 즉시 행동 'ASCEND'를 명시.
            //   (Apple도 Ultra 다이빙을 40m/130ft 이내 훈련된 레크리에이션으로 안내 — 초과 시 상승·백업 신호.)
            //   2.2 통합 w2 (오너 결정 2026-09-27 §3 문구 규칙): 행동은 남기되 'ASCEND' 대신 'SHALLOWER'(de FLACHER, ko 얕게 …)다 —
            //   무조건 상승이 아니라 수심을 줄이라는 말. 폭은 AscendWordingTests가 워치 UIFont로 잰다(피트 es·pt-BR만 ≈ 8.8pt로 축소).
        case .none:       return ("exclamationmark.triangle.fill", "ALARM")
        }
    }

    // v1.1.4 (2026-06): 기존 상단 오버레이 칩(v5AlarmCauseChip / v5AuxCauseChip)은 큰 DEPTH 숫자를
    //   가려 제거하고, MAX 줄 우측 소형 칩(ScubaMainScreenV2.alarmCauseCode, v5CauseChipInfo로 주입)으로
    //   대체했다. 원인 코드/아이콘은 v5AlarmCauseDisplay(:) + v5AuxAlarm에서 그대로 재사용한다.

    /// 비엔진 알람 원인을 V5 칩으로 잠깐 표시 (햅틱과 함께). danger 5s, 그 외 4s.
    private func showV5AuxAlarm(_ text: String, kind: FreediveBanner.Kind) {
        v5AuxAlarmSeq += 1
        let seq = v5AuxAlarmSeq
        withAnimation { v5AuxAlarm = FreediveBanner(text: text, kind: kind) }
        let ttl: TimeInterval = (kind == .danger) ? 5 : 4
        DispatchQueue.main.asyncAfter(deadline: .now() + ttl) {
            if v5AuxAlarmSeq == seq { withAnimation { v5AuxAlarm = nil } }
        }
    }

    private var alarmBannerTappable: some View {
        let level = alarmBanner.level
        let isAcknowledged = (alarmBanner.acknowledgedAlarmId != nil)
        let bgColor: Color = {
            switch level {
            case .critical: return Color.red.opacity(ClassicAlarmBannerFlash.criticalBackgroundAlpha)
            case .warning: return Color.orange.opacity(0.85)
            case .caution: return Color.yellow.opacity(0.85)
            case .info: return Color.blue.opacity(0.7)
            }
        }()

        return Button(action: {
            alarmEngine.acknowledgeCurrentAlarm()
            #if os(watchOS)
            WKInterfaceDevice.current().play(.click)
            #endif
        }) {
            // v5 o: 알람 배너 컴팩트화 — DECO/안전정지 정보 가리지 않게 한 줄 작은 사이즈
            // v1.1.4 (2026-07, 실사용 감사): 깜빡임을 TimelineView로 실제 구동. 예전 `flashOpacity`는
            //   어디서도 값이 바뀌지 않는 @State 상수(항상 1.0)라 repeatForever 애니메이션에 변화값이
            //   없어 CRITICAL 배너가 정적으로만 렌더됐다(설계상 깜빡임 no-op). V5의 수심 숫자 깜빡임과
            //   동일한 TimelineView 패턴 — flashing 아닐 땐 paused로 갱신 정지(전력 영향 없음).
            TimelineView(.animation(minimumInterval: 0.5, paused: !alarmBanner.isFlashing)) { timeline in
                // 2.2 (fix/classic-truncation): 클래식(Datum OFF)은 첫 줄을 시계 왼쪽(x ≤ W − 63)에, 나머지를 시계 아래 전체 폭에 둔다
                //   (ClassicTopBanner). 종전 띠는 화면 폭 전체라 긴 문구의 끝이 시계 밑으로 들어갔다. 글자·아이콘·색·점멸·확인 표시는
                //   종전과 같다(배경만 0.86–1.0 맥동 — ClassicAlarmBannerFlash). 정지 일시중지 지시 'RETURN TO 5M m:ss'는 영어 등에서 시계 왼쪽
                //   한 줄이고, 긴 로케일은 카운트다운이 시계 아래 둘째 줄에 온다 — 종전에는 터키어 '… DÖNÜN 2:37'의 카운트다운이 시계 밑이었다
                //   (실오버레이 캡처).
                // 2.2 (오너 추가 결정 5, 2026-09-28 — Datum 클래식 켜기 전 필수): else(= Datum 클래식)는 종전 채운 띠 대신 DatumTopBanner다 —
                //   채운 면 없이 상태색(위험 빨강 · 경고 주황) 글자·글리프·헤어라인, 첫 줄은 머리줄 자리(시계 왼쪽), 나머지는 시계 아래.
                //   문구(정지 일시중지 'RETURN TO 5M m:ss'·둘째 줄 안내 포함)·탭 확인·점멸 여부는 종전 그대로다. 확인하면 체크가 줄 끝이 아니라
                //   앞 글리프 자리에 온다(글이 다시 흐르지 않는다), 점멸은 수심 숫자와 같은 펄스(최저 0.72)다. 이 TimelineView(0.5 s)는 클래식
                //   배경 맥동용이다 — Datum 배너는 제 펄스를 쓴다.
                if classicClockNotchBanners {
                    ClassicTopBanner(text: alarmBanner.message,
                                     icon: level == .critical ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill",
                                     iconWidth: ClassicTopBannerLayout.alarmIconWidth,
                                     foreground: .black,
                                     background: bgColor.opacity(ClassicAlarmBannerFlash.backgroundFactor(
                                        isFlashing: alarmBanner.isFlashing,
                                        time: timeline.date.timeIntervalSinceReferenceDate)),
                                     acknowledged: isAcknowledged)
                } else {
                    DatumTopBanner(text: alarmBanner.message,
                                   icon: level == .critical ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill",
                                   iconWidth: ClassicTopBannerLayout.alarmIconWidth,
                                   color: DatumTopBannerTone.alarm(level),
                                   flashing: alarmBanner.isFlashing,
                                   acknowledged: isAcknowledged)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(String(format: "a11y.alarm_banner".localized, alarmBanner.message)))
    }

    /// 2.2 (fix/classic-truncation): 클래식 상단 배너 세 개가 시계를 비켜 가는 배치(ClassicTopBanner)인가 — 클래식이고 Datum 플래그가
    ///   꺼져 있을 때만. V5는 이 배너를 그리지 않고, Datum 클래식은 DatumTopBanner다(추가 결정 5 — datumClassicBanners).
    ///   2.2 (추가 결정 5): 'Datum 플래그'는 클래식 판정 한 곳(DatumClassicGate)이다 — 클래식 화면·테마와 같은 스위치.
    private var classicClockNotchBanners: Bool {
        ClassicTopBannerLayout.appliesClockNotch(useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout,
                                                 datum: DatumClassicGate.isOn)
    }

    /// 2.2 (오너 추가 결정 5, 2026-09-28): 클래식 상단 배너가 Datum 배너(DatumTopBanner)인가 — 클래식이고 시계 비킴 배치(Datum OFF)가
    ///   아닐 때, 곧 Datum 클래식. 판정은 classicClockNotchBanners 하나에서 온다(Datum 스위치를 두 번 읽지 않는다).
    private var datumClassicBanners: Bool {
        settingsManager.activeDisplayConfig.useLegacyDiveLayout && !classicClockNotchBanners
    }

    /// 상단 오버레이 스택의 위 여백 — 두 클래식은 캔버스 좌표(안전 영역 무시와 짝): Datum OFF는 ClassicTopBanner의 y 20, Datum은 첫 줄이
    ///   머리줄 자리에 오는 y 17(DatumTopBannerLayout.headTop). V5는 종전 4(무시 없음).
    ///   2.2 리뷰(2026-09-28): y 17은 **Datum 배너의 자리**다. 같은 스택의 토스트·HealthKit 안내(채운 타일 — Datum 이전의 표면)는
    ///   DatumClassicToastPlacement가 3pt 내려 종전 위끝 y 20(Datum OFF와 같고, 울트라 3에서는 155의 안전 영역 16 + 4와도 같다)에 둔다 —
    ///   첫 판은 스택 전체를 올려 토스트가 시계 영역으로 3pt 더 들어가고 idle 탈출 갈매기표 칸을 더 덮었다.
    private var classicTopBannerStackTop: CGFloat {
        classicClockNotchBanners ? ClassicTopBannerLayout.stackTop : (datumClassicBanners ? DatumTopBannerLayout.headTop : 4)
    }

    /// 두 클래식은 위 안전 영역을 무시한다(캔버스 좌표) — V5는 빈 집합(종전과 같다). 좌우 안전 영역은 스택이 지킨다(토스트는 종전 폭).
    ///   2.2 리뷰(2026-09-28): 첫 판은 Datum 클래식에서 스택 전체가 좌우도 무시해 토스트가 좌우로 약 2pt 넓어졌다. 좌우 무시는 이제
    ///   **Datum 배너만** 한다(DatumTopBanner의 `.ignoresSafeArea(edges: .horizontal)`) — Datum 화면은 안전 영역 없이 화면 전체에 놓여
    ///   (헤어라인이 울트라 3에서 x 11 = 캔버스 원점 3 + 8, 캡처 실측) 배너도 그 격자에 서야 가림막이 머리줄·수심 라벨 첫 글자를 덮는다.
    ///   배너가 스택 가장자리(= 안전 영역 경계)에 닿아야 그 무시가 먹으므로 Datum 클래식의 스택은 좌우 여백이 0이고(classicTopBannerStack
    ///   HorizontalPadding), 토스트가 제 좌우 여백 4를 되돌린다(DatumClassicToastPlacement).
    private var classicTopBannerIgnoredEdges: Edge.Set {
        (classicClockNotchBanners || datumClassicBanners) ? .top : []
    }

    /// 상단 오버레이 스택의 좌우 여백 — 종전 4(토스트와 Datum OFF 배너가 공유). Datum 클래식만 0: Datum 배너가 스택 가장자리에 닿아 좌우
    ///   안전 영역을 스스로 무시하게(바로 위 주석). 그 스택의 토스트·안내는 DatumClassicToastPlacement로 4를 되돌린다.
    private var classicTopBannerStackHorizontalPadding: CGFloat {
        datumClassicBanners ? 0 : ClassicTopBannerLayout.stackHorizontalPadding
    }

    // v1.1.4: flashOpacity @State 제거 — 값이 바뀐 적 없는 dead 상수였고(깜빡임 no-op의 원인),
    //   배너 깜빡임은 TimelineView가 직접 구동한다(위 legacyAlarmBanner 참조).

    // MARK: - v3.3: Battery Warning Banner

    /// 다이빙 중 배터리 부족 경고 배너 — 자동 dismiss (수중 워터락으로 탭 dismiss 제한됨)
    /// v3.4 (option #3): 짧게 표시(3~5초) + 독특한 햅틱 시퀀스로 레벨 구분
    private var batteryWarningBanner: some View {
        let pct = Int(batteryLevel * 100)
        let (icon, title, color): (String, String, Color) = {
            switch batteryWarningLevel {
            case .critical:
                return ("exclamationmark.triangle.fill", String(format: "battery.critical_warning".localized, pct), .red)
            case .warning:
                return ("battery.25", String(format: "battery.low_warning".localized, pct), .orange)
            default:
                return ("battery.50", String(format: "battery.caution_warning".localized, pct), .yellow)
            }
        }()

        // 수중 워터락 상태에서는 터치가 막혀서 탭 dismiss 불가
        // → 자동 dismiss 타이머(3~5초)에만 의존, 화면은 단순히 정보 표시
        // 2.2 (fix/classic-truncation): 클래식(Datum OFF)은 ClassicTopBanner — 첫 줄은 시계 왼쪽, 나머지는 시계 아래. 종전 띠는 한 줄
        //   고정(12pt, 바닥 0.75)이라 de·it·pl·pt-BR·ru의 치명 문구('ZAKOŃCZ NURKOWANIE — BATERIA 20%')가 9pt에서도 넘쳐
        //   말줄임됐고, 끝은 시계 밑이었다. 이제 알람 배너와 같은 10pt로 줄을 바꿔 전부 보인다.
        // 2.2 (오너 추가 결정 5, 2026-09-28): else(= Datum 클래식)는 종전 채운 띠(12pt 한 줄 · 시계 밑) 대신 DatumTopBanner —
        //   ≤ 5 %는 위험색, 그 위는 주의색 글자·글리프·헤어라인(DatumTopBannerTone.battery), 채운 면 없음.
        //   2.2 리뷰(2026-09-28): ≤ 5 %(치명)는 **점멸한다**(수심 숫자와 같은 DatumAlarmPulse, 최저 0.72 — 위험색 3.71:1). 채운 빨간 띠를
        //   뺀 자리를 메울 것이 필요했다: 배터리는 엔진 알람이 아니라 수심 숫자가 빨갛게 숨 쉬지 않고(alarmLevelRaw는 alarmBanner에서만),
        //   클래식은 'BATT n%' 원인 칩도 그리지 않는다(배너가 이미 그 문장을 싣는다 — 칩은 같은 말을 한 줄 아래 되풀이할 뿐이고, CNS 100 %
        //   래치 칩의 순서를 클래식에서 바꾸게 된다). 워터락 중에는 크라운으로 페이지 3의 빨간 배터리 값에 갈 수 없으므로, 이 배너가 30초마다의
        //   `.failure` 햅틱과 짝을 이루는 유일한 시각이다. 치명 배터리는 다이브 끝까지 남으므로 점멸도 끝까지다(탭 확인 없음 — 워터락에서는 어차피
        //   탭이 막힌다). 10·20 %(주의)는 점멸하지 않는다.
        return Group {
            if classicClockNotchBanners {
                ClassicTopBanner(text: title,
                                 icon: icon,
                                 iconWidth: ClassicTopBannerLayout.batteryIconWidth,
                                 foreground: .black,
                                 background: color.opacity(0.9))
            } else {
                DatumTopBanner(text: title,
                               icon: icon,
                               iconWidth: ClassicTopBannerLayout.batteryIconWidth,
                               color: DatumTopBannerTone.battery(batteryWarningLevel),
                               flashing: batteryWarningLevel == .critical)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(format: "a11y.battery_warning".localized, pct)))
    }

    /// 2.3 Datum (오너 결정 2026-09-27 §1.9): Ready 점검표의 값 — 종전 오버레이와 **같은 입력**만 쓴다.
    ///   가스·GF·수질은 이 다이브가 실제로 쓸 pending 값, 잠금은 OS 레벨(osWaterLockActive), 물속 유지는 readyHeldInWater,
    ///   남은 시간은 ReadyAutoCancelCountdown. 이상 상태는 기존 술어(감압 위반 잠금 · HealthKit · 센서 준비 · 동작 권한 · 배터리)를
    ///   ReadyPreDiveCheck가 모은다. 판정·동작은 하나도 바꾸지 않는다 — 뷰에 넘겨 그리기만 한다.
    private var datumReadyModel: DatumReadyModel {
        let tc = (settingsManager.pendingTankConfig ?? loadTankConfig()).validated()
        let s = settingsManager.pendingSettings ?? settingsManager.settings
        return DatumReadyModel(
            modeText: "dive_mode.scuba".localized,
            gasText: tc.tankType == .air ? "AIR" : "EAN\(tc.oxygenPercent)",
            gfText: s.conservativeLevel.gfDisplayString,
            depthText: vm.presentation.depthFormatted,
            depthUnit: depthSymbol,
            waterText: s.waterType == .saltwater ? "ready.water_sea".localized : "ready.water_fresh".localized,
            anomalies: ReadyPreDiveCheck.anomalies(
                decoViolationLockout: isDecoViolationLockout,
                healthKitMissing: scubaHealthKitMissing,
                sensorReadiness: sensorManager.sensorReadiness,
                motionPermissionDenied: sensorManager.isMotionPermissionDenied,
                batteryLevel: batteryLevel),
            remainingSeconds: ReadyAutoCancelCountdown.remainingSeconds(elapsed: readyModeElapsedSeconds,
                                                                        timeout: DiveThresholds.scubaReadyTimeoutSec),
            autoStartSeconds: readyModeDepthSustainSeconds,
            autoStartRequired: DiveThresholds.scubaReadySustainSec,
            waterLocked: osWaterLockActive,
            heldInWater: readyHeldInWater)
    }

    // MARK: - Ready Mode Overlay

    /// 2.3 Datum (§1.9): Ready 플래그(UIRenewal.datumReady, 2.2 Release ON)가 켜지면 Ready는 점검표(DatumReadyOverlay)로 그린다 — **시각만**.
    ///   해제·취소·시간 초과·깊이 자동 시작·물속 무장은 tick1s·cancelReadyMode·enterReadyMode(동결)가 그대로 결정하고,
    ///   취소 버튼의 동작도 같은 cancelReadyMode다. 플래그가 꺼져 있으면 종전 오버레이(legacyReadyModeOverlayView) 그대로다.
    @ViewBuilder
    private var readyModeOverlayView: some View {
        if UIRenewal.datumReady {
            DatumReadyOverlay(model: datumReadyModel, onCancel: cancelReadyMode)
        } else {
            legacyReadyModeOverlayView
        }
    }

    /// 플래그를 끈 Ready(롤백) — 2.2(154)의 오버레이 그대로다. 액센트는 154의 상수 DiveColors.pressureCyan(#16C7D9)으로 적는다
    ///   (리뷰 2026-09-28): 종전의 DiveColors.figmaCyan은 워치 팔레트 플래그(datumFreedivePalette, Release ON)를 따라 보드 블루가 되므로,
    ///   Ready 플래그 한 줄만 되돌리면 READY 글자·수심·해수 표시가 154의 Pressure Cyan이 아니라 보드 블루로 그려졌다 — 클래식 롤백이
    ///   DatumClassicGate.accent로 막은 것과 같은 '토큰을 거친 플래그 누수'다. 이 본문은 플래그를 따르는 색 토큰을 쓰지 않는다
    ///   (watch DatumClassicGateTests.testTheRollbackReadyOverlayDrawsNoFlagDependentColor).
    private var legacyReadyModeOverlayView: some View {
        let timeout = DiveThresholds.scubaReadyTimeoutSec
        // v2.1 (2026-09-22, 전체 점검): 물 접촉으로 타임아웃이 보류된 동안 0:00에 멈추지 않는다 — 실제 해제 상한까지 센다.
        let remaining = ReadyAutoCancelCountdown.remainingSeconds(elapsed: readyModeElapsedSeconds, timeout: timeout)
        let sustainRequired = DiveThresholds.scubaReadySustainSec
        // v2.1 (2026-09-22, 전체 점검): 세로 예산(ReadyOverlayLayout). AUTO-START 진행 중에는 두 안내 **대신** 진행률을,
        //   워터락이 걸려 있으면 크라운 안내를·풀려 있으면 취소 버튼을 그린다(둘 중 하나 — 잠금 중 버튼은 누를 수 없다).
        //   워터락 판정은 OS 값(osWaterLockActive, tick이 매 초 동기화) — 앱 플래그가 아니다.
        let autoStartInProgress = readyModeDepthSustainSeconds > 0
        let waterLocked = osWaterLockActive
        // v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready가 물 접촉 중이면 해제·취소가 Ready를 끝내지 않는다 — 그러니 '해제하면
        //   준비 종료' 안내도, 취소 버튼도 그리지 않는다(누르면 아무 일도 없을 약속을 화면에 두지 않는다).
        let heldInWater = readyHeldInWater

        // v2.1: 행 블록 · 여백 · (워터락이 풀렸을 때만) 취소 버튼. 여백을 행 사이 간격에 섞지 않아야 세로 합이 예측된다.
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: ReadyOverlayLayout.spacing) {
                // 펄스 READY 인디케이터
                Text("READY")
                    .font(.system(size: 30, weight: .black))
                    .foregroundColor(DiveColors.pressureCyan)
                    .tracking(4)
                    .opacity(remaining % 2 == 0 ? 1.0 : 0.8)

                // 현재 수심 (실시간) — 정수 표시
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(vm.presentation.depthFormatted)
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                        .foregroundColor(depth > 0.3 ? DiveColors.pressureCyan : .white)
                        .animation(nil, value: vm.presentation.depthFormatted)
                    Text(depthSymbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                }

                // 남은 시간 카운트다운 (v5 r 2026-05-29: '자동 해제'임을 명시 — 사용자가 무엇을 기다리는지 인지)
                VStack(spacing: 0) {
                    Text("ready.auto_cancel".localized)
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .kerning(0.5)
                    Text("\(remaining / 60):\(String(format: "%02d", remaining % 60))")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(remaining < 60 ? DiveColors.figmaYellow : DiveColors.v5LabelGray)
                }

                // 다이빙 설정 요약 — 가스 / GF / 수질 (사용자 점검용)
                //
                // v2.0 (2026-09, 사용성 감사): **이 다이브가 실제로 쓸 값**을 보여준다.
                //   Ready 중 아이폰에서 가스나 GF를 바꾸면 그 변경은 pending으로 큐잉되고
                //   다이브 시작 시점에 확정 적용된다(applyPendingSettingsForDiveStart/TankConfig).
                //   그런데 이 점검 줄은 확정 전 값을 읽어, 보트에서 가장 흔한 동작 — 워치를 무장해 둔
                //   채 폰에서 탱크를 바꾸는 것 — 을 하면 화면은 옛 가스를 보여주고 다이브는 새 가스로
                //   시작했다. 점검하라고 만든 줄이 점검을 통과시키면 안 된다.
                HStack(spacing: 8) {
                    // 가스 믹스
                    let tc = (settingsManager.pendingTankConfig ?? loadTankConfig()).validated()
                    HStack(spacing: 2) {
                        Image(systemName: "aqi.medium")
                            .font(.system(size: 8))
                        Text(tc.tankType == .air ? "AIR" : "EAN\(tc.oxygenPercent)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(DiveColors.figmaGreen)

                    // GF
                    HStack(spacing: 2) {
                        Text("GF")
                            .font(.system(size: 8, weight: .bold))
                        Text((settingsManager.pendingSettings ?? settingsManager.settings)
                                .conservativeLevel.gfDisplayString)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(Color(white: 0.6))

                    // v4.0.1: 수질 (담수/해수) — 잘못 설정 시 수심 0.45m 오차 발생 → 사용자 사전 점검 가능
                    // v4.0.3 (Apr 28): 하드코딩 "SEA"/"FRESH" → 다국어 키
                    // v2.0: 수질도 확정될 값으로 — 가스·GF와 같은 pending 경로를 탄다.
                    let readyWater = (settingsManager.pendingSettings ?? settingsManager.settings).waterType
                    HStack(spacing: 2) {
                        Image(systemName: readyWater == .saltwater ? "water.waves" : "drop")
                            .font(.system(size: 8))
                        Text(readyWater == .saltwater ? "ready.water_sea".localized : "ready.water_fresh".localized)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(readyWater == .saltwater ? DiveColors.pressureCyan : DiveColors.figmaYellow)
                }

                if autoStartInProgress {
                    // 수심 자동 진입 진행률 (1.2m 이상일 때) — v2.1: 두 안내 대신(더하지 않는다). 하강 중인 ≤10 s 창이다.
                    ProgressView(value: Double(readyModeDepthSustainSeconds), total: Double(sustainRequired))
                        .tint(DiveColors.figmaGreen)
                        .padding(.horizontal, 16)
                        .scaleEffect(y: 2.0)   // 프로그레스바 높이 2배
                    // v2.1 (2026-09-22, 전체 점검): 14개 언어 모두 영어('AUTO-START n/10s')였다 — 옆의 AUTO-CANCEL은 번역돼 있었다.
                    Text(String(format: "ready.auto_start_fmt".localized, readyModeDepthSustainSeconds, sustainRequired))
                        .font(.system(size: 11, weight: .black))
                        .foregroundColor(DiveColors.figmaGreen)
                        .lineLimit(1)
                        .minimumScaleFactor(ReadyOverlayLayout.autoStartMinimumScale)
                } else {
                    // 안내 텍스트 — 수중 환경/AOD 대비 가독성 (semibold + 흰색 85%, 노란 강조 dot)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(DiveColors.figmaYellow)
                            .frame(width: 6, height: 6)
                        Text("ready.action_button_hint".localized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color(white: 0.85))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // v1.1.4 (2026-06, 안전 리뷰): Ready 모드에서 시스템 워터락이 켜져 터치가 막힌다. 화면/취소 버튼을
                    //   쓰려면 Digital Crown으로 해제해야 함을 명시 — 앱은 시스템 워터락을 프로그램으로 풀 수 없으므로
                    //   이 안내가 없으면 사용자가 잠긴 화면에 갇힐 수 있다(리뷰 지적).
                    // v2.0 (2026-09, 사용성 감사)는 제스처를 '돌리기'로 바꿨다 — '크라운 길게 누르기는 Siri'라는 추론이었다.
                    // v2.1 (2026-09-25, 오너 실기기 보고 "워터락이 풀리지 않는다"): **그 추론이 틀렸다.** 길게 누르기가 Siri인 것은
                    //   워터락이 꺼져 있을 때뿐이다. Apple Support 108352: watchOS 9 이상은 "Unlocked"가 뜰 때까지 크라운을
                    //   **길게 누르기**, 돌리기는 watchOS 8 이하 방식이다. 이 앱의 최소 버전은 watchOS 10이라, '돌리기' 안내를
                    //   따르면 잠금이 실제로 풀리지 않는다. 7월 실기기 수정(34bc7142)도 길게 누르기로 해제했다고 적었다.
                    //   Start SCUBA 직후 첫 화면이고 그 시점엔 터치가 이미 죽어 있어서, 여기서 막히면
                    //   300초 타임아웃을 잠긴 채로 기다리는 것 말고 할 수 있는 게 없다.
                    // v2.1 (2026-09-22, 전체 점검): 워터락이 걸려 있을 때만 — 풀려 있으면 아래 취소 버튼이 탈출구다. 그리고 이 안내가
                    //   세로 예산에서 **줄어드는 쪽이 되지 않도록** 세로로 자라게 고정한다(fixedSize) — 예산은 테스트가 잰다.
                    if waterLocked && !heldInWater {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color(white: 0.68))
                            Text("ready.crown_unlock_hint".localized)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color(white: 0.68))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Spacer(minLength: waterLocked ? 0 : ReadyOverlayLayout.spacing)

            // 취소 버튼 — v1.1.5: 실기기에선 Crown 해제 순간 tick 감시가 Ready를 자동 취소하므로(이 버튼을
            //   탭할 새 없이 종료됨) 사실상 디버그/시뮬레이터(시스템 워터락 부재 → 자동 취소 미발동) 전용 폴백.
            // v2.1 (2026-09-22, 전체 점검): 그래서 **워터락이 풀려 있을 때만** 그린다. 잠금 중에는 누를 수 없는 버튼이
            //   세로 예산 ≈41pt를 차지해 유일한 탈출 안내(크라운)를 줄이고 있었다.
            if !waterLocked && !heldInWater {
                Button(action: cancelReadyMode) {
                    Text("button.cancel".localized)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                        .background(Color(white: 0.2))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ReadyOverlayLayout.horizontalPadding)
        .padding(.top, ReadyOverlayLayout.topInset)
        .padding(.bottom, ReadyOverlayLayout.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // v2.1: 캔버스(251pt)에 직접 놓는다 — 안전 영역 높이가 기기마다 달라 예산을 잴 수 없었다. 위 여백이 시계 행을 비운다.
        .ignoresSafeArea()
        .background(Color.black.opacity(0.92).ignoresSafeArea())
    }

    // MARK: - 안전 정지 화면 (Figma SafetyStop.tsx)

    var safetyStopView: some View {
        let inZone = depth >= 3.0 && depth <= 6.0
        let tooDeep = depth > 6.0
        let progress = CGFloat(max(0, 180 - safetyStopSeconds)) / 180.0

        return VStack(spacing: 3) {
            // "SAFETY STOP" — Figma v2: text-base yellow pulse
            Text("label.safety_stop".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용, 레이아웃 불변
                .font(.system(size: 11, weight: .black))
                .foregroundColor(DiveColors.figmaYellow)
                .tracking(2)

            if inZone {
                // 정상: 대형 수심 + 카운트다운 — 정수 표시
                Text(vm.presentation.depthFormatted)
                    .font(.system(size: 48, weight: .black, design: .monospaced))
                    .foregroundColor(DiveColors.figmaGreen)
                    .monospacedDigit()
                    .animation(nil, value: vm.presentation.depthFormatted)

                // HOLDING 상태
                Text("label.holding".localized)   // v1.1.7 (2차 감사): 하드코딩 영어 → 로컬라이즈
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(DiveColors.figmaGreen)

                // 진행 바
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(white: 0.15))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(DiveColors.figmaYellow)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 6)
                .padding(.horizontal, 12)

            } else if tooDeep {
                // 너무 깊음 — 수심 yellow, 정수 표시
                Text(vm.presentation.depthFormatted)
                    .font(.system(size: 48, weight: .black, design: .monospaced))
                    .foregroundColor(DiveColors.figmaYellow)
                    .monospacedDigit()
                    .animation(nil, value: vm.presentation.depthFormatted)

                Text("ADJUST")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(DiveColors.figmaYellow)

                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                    Text("instr.ascend_to_5m".localized) // v1.2 (2026-06 P1): KO 현지화 (5M 상승), 고정 5M 안전정지
                        .font(.system(size: 11, weight: .black))
                }
                .foregroundColor(DiveColors.figmaYellow)

                if safetyStopSeconds == 180 {
                    Text("TIMER RESET")
                        .font(.system(size: 10, weight: .black))
                        .foregroundColor(DiveColors.figmaRed)
                }

            } else {
                // 너무 얕음 — 정수 표시
                Text(vm.presentation.depthFormatted)
                    .font(.system(size: 48, weight: .black, design: .monospaced))
                    .foregroundColor(DiveColors.figmaYellow)
                    .monospacedDigit()
                    .animation(nil, value: vm.presentation.depthFormatted)

                Text("ADJUST")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(DiveColors.figmaYellow)

                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                    Text("instr.descend_to_5m".localized) // v1.2 (2026-06 P1): KO 현지화 (5M 하강), 고정 5M 안전정지
                        .font(.system(size: 11, weight: .black))
                }
                .foregroundColor(DiveColors.figmaYellow)
            }
        }
    }
    
    // MARK: - 감압 정지 화면 (v2: 명확한 Ceiling/Stop/Time 분리)
    //
    // UX 원칙:
    //   - Ceiling = Bühlmann 모델이 계산한 절대 상한선 (이 위로 상승 금지)
    //   - Stop Depth = 실제 정지 목표 수심 (ceiling을 3m 단위 올림)
    //   - Deco Time = 이동(정지 간 포함) + 정지 체류를 합친 총 감압 소요 시간
    //   - Safety Stop은 감압 상태에서 절대 표시하지 않음 (tick1s에서 차단됨)

    var decoStopView: some View {
        let stopDepth = max(3.0, ceil(ceiling / 3.0) * 3.0)  // 3m 단위 올림
        let isAtStop = depth <= stopDepth + 1.0 && depth >= stopDepth - 2.0  // 정지 구간
        let isCeilingViolation = depth < ceiling  // ceiling 위반 (ceiling보다 얕음)

        return VStack(spacing: 3) {
            // ── 헤더: DECO REQUIRED (빨간색, 긴급성 강조) ──
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(DiveColors.deco)
                    .font(.system(size: 12))
                Text("alarm.deco_required".localized) // v1.2 (2026-06 P1): KO 현지화 — 기존 키 재사용 (DECO 약어 유지)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(DiveColors.deco)
                    .tracking(0.5)
            }

            // ── Ceiling 위반 경고 (ceiling보다 위에 있을 때만 표시) ──
            if isCeilingViolation {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11))
                    Text("instr.above_ceiling".localized) // v1.2 (2026-06 P1): KO 현지화 (천장 초과 즉시 하강)
                        .font(.system(size: 9, weight: .heavy))
                }
                .foregroundColor(.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            // ── 메인 수치 3열: CEIL | STOP | TIME ──
            HStack(alignment: .center, spacing: 0) {
                // 좌: Ceiling (모델 계산값 — 절대 상한선)
                VStack(spacing: 0) {
                    Text("CEIL")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(String(format: "%.0f", ceiling))
                            .font(.system(size: 22, weight: .black, design: .monospaced))
                            .foregroundColor(isCeilingViolation ? .red : DiveColors.deco)
                            .monospacedDigit()
                        Text(depthSymbol)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(white: 0.4))
                    }
                }
                .frame(maxWidth: .infinity)

                // 구분선
                Rectangle()
                    .fill(DiveColors.deco.opacity(0.3))
                    .frame(width: 1, height: 30)

                // 중앙: Stop Depth (실제 정지 목표 수심)
                VStack(spacing: 0) {
                    Text("STOP")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(depthStr(stopDepth))
                            .font(.system(size: 22, weight: .black, design: .monospaced))
                            .foregroundColor(isAtStop ? DiveColors.safe : DiveColors.deco)
                            .monospacedDigit()
                        Text(depthSymbol)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(white: 0.4))
                    }
                }
                .frame(maxWidth: .infinity)

                // 구분선
                Rectangle()
                    .fill(DiveColors.deco.opacity(0.3))
                    .frame(width: 1, height: 30)

                // 우: Deco Time (이동+정지 포함 총 감압 소요 시간)
                VStack(spacing: 0) {
                    Text("TOTAL")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(decoStopMinutesDisplayText)
                            .font(.system(size: 22, weight: .black, design: .monospaced))
                            .foregroundColor(decoStopMinutes > 10 ? DiveColors.deco : DiveColors.ndlWarning)
                            .monospacedDigit()
                        Text("MIN")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(white: 0.4))
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // ── 현재 상태 표시줄 ──
            HStack(spacing: 4) {
                // 현재 수심
                Text(String(format: "NOW %.1fM", depth))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(isAtStop ? DiveColors.safe : DiveColors.ndlWarning)

                if depth > stopDepth + 1.0 {
                    // 정지 구간보다 깊음 → 올라가라
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(DiveColors.deco)
                    Text(String(format: "instr.ascend_to_fmt".localized, String(format: "%.0f", stopDepth))) // v1.2 (2026-06 P1): KO 현지화 (%@M 상승), 기존 %.0f 포맷 유지
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(DiveColors.deco)
                } else if isAtStop {
                    // 정지 구간에 있음 → 대기
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(DiveColors.safe)
                    Text("HOLD \(String(format: "%.0f", stopDepth))M")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(DiveColors.safe)
                } else if isCeilingViolation {
                    // ceiling 위반
                    Image(systemName: "exclamationmark.octagon.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.red)
                    Text("instr.ceiling_violation".localized) // v1.2 (2026-06 P1): KO 현지화 (천장 위반)
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(.red)
                } else {
                    // ceiling 아래이지만 stop보다 얕음
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(DiveColors.ndlWarning)
                    Text(String(format: "instr.descend_to_fmt".localized, String(format: "%.0f", stopDepth))) // v1.2 (2026-06 P1): KO 현지화 (%@M 하강), 기존 %.0f 포맷 유지
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(DiveColors.ndlWarning)
                }
            }
        }
    }

    // MARK: - 수면 휴식 시간 화면

    var surfaceIntervalView: some View {
        let remaining = recommendedSurfaceInterval - surfaceIntervalSeconds
        let isReady = remaining <= 0

        return VStack(spacing: 3) {
            // "SURFACE INTERVAL" — Figma v2: text-lg font-black
            Text("label.surface_interval".localized) // v1.2 (2026-06 P1): KO 현지화 (수면 휴식)
                .font(.system(size: 12, weight: .black))
                .foregroundColor(DiveColors.figmaCyan)
                .tracking(1)

            // Large timer — Figma v2: 90px → 48pt
            Text(DiveFormatting.timeString(from: surfaceIntervalSeconds))
                .font(DiveTypography.Watch.megaValue)
                .foregroundColor(.white)
                .monospacedDigit()

            // "ELAPSED" label — Figma v2: text-base
            Text("ELAPSED")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(DiveColors.v5LabelGray)
                .tracking(1)

            // Remaining time — Figma v2: text-sm + text-lg
            if !isReady {
                HStack(spacing: 4) {
                    Text("REMAINING:")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text(DiveFormatting.timeString(from: remaining))
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(DiveColors.figmaYellow)
                }
            } else {
                Text("READY TO DIVE")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(DiveColors.figmaGreen)
            }

            // Progress bar — Figma v2: h-0.5
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(white: 0.12))
                        .frame(height: 3)

                    RoundedRectangle(cornerRadius: 2)
                        .fill(isReady ? DiveColors.figmaGreen : DiveColors.figmaCyan)
                        .frame(width: geo.size.width * min(1.0, recommendedSurfaceInterval > 0 ? Double(surfaceIntervalSeconds) / Double(recommendedSurfaceInterval) : 1.0), height: 3)
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Always On Display V2 (메인 화면과 동일 레이아웃)

    /// AOD: 메인 다이빙 화면과 동일한 뷰를 60% 밝기로 표시.
    /// Phase 4 (§D-8): VNext는 축약 사본이 아닌 전용 AOD 레이아웃 — VNextDiveScreen이
    /// isLuminanceReduced 환경으로 자체 aodLayout(수심·NDL/DECO·SafetyEdgeLine,
    /// critical 시 AlarmBannerView)을 렌더한다. (구 SafetyRailView는 2026-07-25 분리·대체)
    @ViewBuilder
    private var aodMainView: some View {
        if UIRenewal.phase4WatchRenderer {
            VNextDiveScreen(
                vm: vm,
                depthSymbol: depthSymbol,
                maxDepthText: vm.presentation.maxDepthFormatted,
                currentDepthMeters: depth,
                maxDepthMeters: maxDepth,
                diveTimeText: DiveFormatting.timeString(from: diveSeconds),
                tempText: vnextTempText,
                displayedNDL: displayedNDL,
                decoRequired: decoRequired,
                firstStopDepthText: depthStr(firstStopDepth),
                ceilingText: ceilingDisplayText,
                ttsMinutes: displayTTSMinutes,
                ascentDisplayValue: vnextAscentValueText,
                ascentUnitLabel: vnextAscentUnitLabel,
                tempUnitLabel: vnextTempUnitLabel,
                safetyStopActive: showSafetyStopOverlay || decoStopActive,
                safetyStopRemainingSeconds: 0,
                heartRate: liveHeartRate,
                gasTimeRemainingMin: nil,
                gasBelowReserve: false   // AOD는 GTR 미표시(gasTimeRemainingMin: nil)
            )
        } else {
        legacyAODMainView
        }
    }

    @ViewBuilder
    private var legacyAODMainView: some View {
        ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: depthReadingsUnavailable ? "--" : vm.presentation.depthFormatted,
            maxDepth: maxDepth,
            ascentRateDisplay: vm.presentation.ascentRateDisplay,
            ndl: displayedNDL,
            ndlBlinking: false,
            diveTime: DiveFormatting.timeString(from: diveSeconds),
            avgDepth: avgDepth,
            tempDisplay: tempDisplay,
            tankConfig: loadTankConfig(),
            gasEstimate: isDiving ? liveGasEstimate : nil,
            heading: heading,
            gfLow: gfLow,
            gfHigh: gfHigh,
            isDiving: isDiving,
            decoRequired: decoRequired,
            heartRate: liveHeartRate,
            batteryLevel: batteryLevel,
            batteryIconName: batteryIconName,
            batteryColor: batteryColor,
            isReadyMode: isReadyMode,
            bottomOverride: showSafetyStopOverlay ? AnyView(safetyStopFooter) :
                           decoRequired && isDiving ? AnyView(decoBottomCard) : nil,
            bottomPageIndex: $bottomPageIndex,
            displayConfig: settingsManager.activeDisplayConfig,
            // v5.0 (2026-05-28): 새 V5 시안 props (AOD 모드 동일 적용)
            depthMeters: depthReadingsUnavailable ? 0 : depth,
            firstStopDepth: firstStopDepth,
            firstStopMinutes: firstStopMinutes,
            decoTotalMinutes: decoStopMinutes,
            // v1.2 (2026-06 정밀): AOD도 main과 동일 — 화살표/ASC를 엔진 calcDepth-delta rate(presentation.ascentRateDisplay m/min)에서 공급.
            ascentRateMps: vm.presentation.ascentRateDisplay / 60.0,
            localAscentFallbackAllowed: sensorManager.sparseDepthRateMps == nil,   // main view와 같은 규칙
            // v5 r (2026-05-29): main view와 동일 — 카운트 카드는 정지 수심 도달 시에만(DECO 배지로 의무 알림)
            isSafetyStopActive: showSafetyStopOverlay || decoStopActive,
            plannedSafetyStopDepth: safetyStopDepth,
            plannedSafetyStopSeconds: 180,
            safetyStopPlanned: safetyStopRequired && !safetyStopCompleted,
            safetyStopRemainingSeconds: showSafetyStopOverlay
                ? max(0, safetyStopSeconds)
                : (decoStopActive ? max(0, decoStopRemainingSeconds) : firstStopMinutes * 60),
            safetyStopDepth: showSafetyStopOverlay ? safetyStopDepth : firstStopDepth,
            safetyStopEngineRemainingSeconds: safetyStopSeconds,   // v2.1: 위 호출과 같다(AOD 화면)
            useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout,
            // v5 r (2026-05-29): AOD에서도 알람 시 DEPTH 색상 표시 (배터리 위해 깜빡임은 OFF — 정적 주황/빨강)
            alarmLevelRaw: scubaDepthAlarmLevelRaw,
            depthSignalRaw: isDiving ? scubaDepthSignal.rawValue : 0,
            alarmFlashing: false,
            alarmCauseCode: v5CauseChipInfo?.code,
            alarmCauseIcon: v5CauseChipInfo?.icon,
            alarmCauseColor: v5CauseChipInfo?.color ?? DiveColors.v5AccentOrange,
            depthDerivedValuesUnavailable: depthReadingsUnavailable,
            decoReadingsInvalid: isDiving && vm.decoReadingsInvalidThisDive,   // 수심을 오래 잃은 다이브 — NDL·TTS는 끝까지 '--'(DecoReadingsValidity)
            ascentRateUnknown: isDiving && vm.presentation.ascentRateUnknown,    // 새 측정이 한동안 오지 않아 속도를 모른다 — ASC RATE '--'
            tempIsMeasured: sensorManager.hasFreshSensorTemperature,
            oxygenCNSPercent: oxygenCNSForDisplay,      // v2.2 (lane B): AOD도 같은 값
            oxygenOTU24h: oxygenOTU24hForDisplay,
            oxygenCNSKnown: oxygenCNSKnownForDisplay,           // v2.2 (cns 레인): AOD도 같은 판정
            oxygenOTU24hKnown: oxygenOTU24hKnownForDisplay,
            oxygenModelRangeExceeded: oxygenModelRangeExceededForDisplay,
            compassManager: sensorManager.compassManager
        )
        // v5 r (2026-05-29): 0.6 → 0.82. watchOS AOD가 이미 시스템 차원에서 휘도를 낮춰 전력을 절감하므로,
        //   우리 추가 dimming(0.6)은 라벨 가독성만 해쳤음. 0.82로 완화해 핵심 지표가 물속에서도 읽히게.
        .opacity(0.82)
    }

    // MARK: - Always On Display (레거시 — 미사용, 참조용)


    // MARK: - Compass — 프로 다이브 컴퓨터 회전 방위 다이얼 (CompassView.swift)
    // v1.1.4 (2026-07): 수평 테이프 → 완전 원형 회전 다이얼. CompassView가 CompassManager를 직접 관찰(30fps 격리)
    //   → 방위 다이얼만 리렌더, DiveMainView body 전체 invalidation 방지. 수심/NDL은 1Hz 값으로 주입.
    //   상단 60% 회전 다이얼(러버 ▲ 고정) + 중심 방위 숫자 + 하단 수심(주)·NDL(보조). Heading Lock UI 준비(비활성).

    var compassView: some View {
        VStack(spacing: 0) {
            instrumentHeader(tab: "COMPASS")

            CompassView(
                compassManager: sensorManager.compassManager,
                depthText: vm.presentation.depthFormatted,
                depthUnit: depthSymbol,
                depthColor: DiveColors.depthColor(for: depth),
                ndlText: displayedNDL >= 99 ? "∞" : "\(displayedNDL)",
                ndlColor: DiveColors.ndlColor(for: displayedNDL),
                targetHeading: nil   // Heading Lock — UI 준비 완료, 기본 비활성
            )
        }
        .background(Color.black.ignoresSafeArea())
    }
    
    // MARK: - Stats View (Figma Stats.tsx — 2×3 Color-bordered Grid)

    var statsView: some View {
        VStack(spacing: 0) {
            instrumentHeader(tab: "STATS")

            // ── 동적 Figma 컬러 보더 카드 그리드 (config.statsFields 기반) ──
            VStack(spacing: 3) {
                let fields = settingsManager.activeDisplayConfig.statsFields
                let rows = stride(from: 0, to: fields.count, by: 2).map { i in
                    Array(fields[i..<min(i + 2, fields.count)])
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 3) {
                        ForEach(row, id: \.self) { field in
                            let rendered = renderer.render(field: field)
                            FigmaStatCardCompact(
                                label: rendered.label,
                                value: rendered.value,
                                unit: rendered.unit,
                                valueColor: rendered.valueColor,
                                borderColor: rendered.borderColor
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            Spacer(minLength: 0)

            // ── Figma 구분선 ──
            Rectangle()
                .fill(Color(white: 0.15))
                .frame(height: 2)
                .padding(.horizontal, 8)

            // ── 하단 3존 푸터: NDL / DEPTH / GF ──
            FigmaBottomStats(items: [
                (label: "NDL", value: displayedNDL >= 99 ? "∞" : "\(displayedNDL)", unit: "MIN", color: DiveColors.ndlColor(for: displayedNDL)),
                (label: "DEPTH", value: vm.presentation.depthFormatted, unit: "M", color: DiveColors.depthColor(for: depth)),
                (label: "GF", value: "\(Int(gfLow * 100))/\(Int(gfHigh * 100))", unit: "", color: .white)
            ])
            .padding(.vertical, 3)
        }
        .background(Color.black.ignoresSafeArea())
    }

    // MARK: - Unified Status Bar (Figma-style — shared across all tabs)


    // MARK: - Sensor Freshness Badge

    /// 센서 신선도 배지 — .live일 때는 빈 뷰, .delayed → 노란 안테나, .lost → 빨간 경고
    @ViewBuilder
    private func sensorFreshnessBadge(compact: Bool = false) -> some View {
        switch sensorManager.sensorFreshness {
        case .live:
            EmptyView()
        case .delayed:
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 9))
                .foregroundColor(DiveColors.figmaYellow)
        case .lost:
            if compact {
                HStack(spacing: 1) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(DiveColors.figmaRed)
                    if isDiving {
                        Text("STALE")
                            .font(.system(size: 8, weight: .black))
                            .foregroundColor(DiveColors.figmaRed)
                    }
                }
            } else {
                HStack(spacing: 1) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(DiveColors.figmaRed)
                    Text(isDiving ? "SENSOR LOST" : "SENSOR")
                        .font(.system(size: 8, weight: .black))
                        .foregroundColor(DiveColors.figmaRed)
                }
            }
        }
    }

    @ViewBuilder
    private func sensorHealthBadge(compact: Bool = false) -> some View {
        if sensorManager.hasRecentCMSensorError {
            if compact {
                Image(systemName: "wave.3.right.circle.fill")
                    .font(.system(size: 8))
                    .foregroundColor(DiveColors.figmaRed)
            } else {
                HStack(spacing: 1) {
                    Image(systemName: "wave.3.right.circle.fill")
                        .font(.system(size: 8))
                        .foregroundColor(DiveColors.figmaRed)
                    Text("CM")
                        .font(.system(size: 8, weight: .black))
                        .foregroundColor(DiveColors.figmaRed)
                }
            }
        } else {
            sensorFreshnessBadge(compact: compact)
        }
    }


    private func compactZone(label: String, value: String, unit: String, color: Color) -> some View {
        VStack(spacing: 0) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(DiveColors.labelTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 9, weight: .semibold))   // v1.1.7: 7→9
                        .foregroundColor(DiveColors.labelTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }


    // MARK: - Tissue (Figma TissueLoad.tsx — 160pt percentage + bar chart)

    var tissueView: some View {
        let ambientBar = 1.0 + (depth / 10.0)
        let maxLoading = DecoEngine.maxTissueLoading(tissuesPN2)
        let loadPercent = min(100, max(0, Int(maxLoading * 100)))

        return VStack(spacing: 0) {
            instrumentHeader(tab: "TISSUE")

            Spacer(minLength: 0)

            // ── 대형 퍼센트 표시 (Figma v2 100px → 44pt watch) ──
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(loadPercent)")
                    .font(.system(size: 44, weight: .black, design: .monospaced))
                    .foregroundColor(DiveColors.tissueColor(for: maxLoading))
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(DiveColors.tissueColor(for: maxLoading))
            }

            Text("NITROGEN LOAD")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Color(white: 0.4))
                .tracking(1)
                .padding(.bottom, 4)

            // 16-compartment 바 차트
            TissueBarChart(tissuesPN2: tissuesPN2, ambient: ambientBar, coefficientsA: ZHL16C_N2.a, coefficientsB: ZHL16C_N2.b)
                .frame(height: 52)
                .padding(.horizontal, 10)

            // 구획 번호 표시
            HStack {
                Text("1")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color(white: 0.3))
                Spacer()
                Text("8")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color(white: 0.3))
                Spacer()
                Text("16")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color(white: 0.3))
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 0)

            // ── Figma 구분선 ──
            Rectangle()
                .fill(Color(white: 0.15))
                .frame(height: 2)
                .padding(.horizontal, 8)

            // ── 하단 3존: DEPTH / MAX / NDL ──
            FigmaBottomStats(items: [
                (label: "DEPTH", value: vm.presentation.depthFormatted, unit: "M", color: DiveColors.depthColor(for: depth)),
                // Phase 1 (Pressure Slate): MAX는 정보성 지표 — 앰버(주의 시맨틱) 상시 점등이
                //   같은 행 NDL 경고색(#FFB224)과 충돌하므로 중립 백색으로 (앰버=caution 단일 의미 보존).
                (label: "MAX", value: vm.presentation.maxDepthFormatted, unit: "M", color: DiveColors.labelPrimary),
                decoRequired
                    ? (label: "CEIL", value: String(format: "%.0f", ceiling), unit: "M", color: DiveColors.figmaRed)
                    : (label: "NDL", value: displayedNDL >= 99 ? "∞" : "\(displayedNDL)", unit: "MIN", color: DiveColors.ndlColor(for: displayedNDL))
            ])
            .padding(.vertical, 4)
        }
        .background(Color.black.ignoresSafeArea())
    }

    // MARK: - Log (Session Log)

    var logView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                instrumentHeader(tab: "LOG")
                Button {
                    saveSessionSnapshot()
                    addLog("💾 Saved", haptic: .click)
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .foregroundColor(DiveColors.figmaCyan)
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 12)
            }

            // 로그 리스트 (Figma Log.tsx style)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(log.reversed().prefix(20)) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(DiveFormatting.shortTime(entry.date))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(white: 0.4))
                            Text(entry.message)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(white: 0.07))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.15), lineWidth: 1))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)
            }

            // ── Figma 하단 3존 ──
            Rectangle()
                .fill(Color(white: 0.15))
                .frame(height: 2)
                .padding(.horizontal, 8)

            FigmaBottomStats(items: [
                (label: "DEPTH", value: vm.presentation.depthFormatted, unit: "M", color: DiveColors.depthColor(for: depth)),
                // Phase 1 (Pressure Slate): MAX 정보성 지표 — 앰버 상시 점등 제거(위 주석과 동일 근거).
                (label: "MAX", value: vm.presentation.maxDepthFormatted, unit: "M", color: DiveColors.labelPrimary),
                (label: "TEMP", value: "\(tempDisplay)°", unit: "C", color: DiveColors.figmaCyan)
            ])
            .padding(.vertical, 4)
        }
        .background(Color.black.ignoresSafeArea())
    }

    // MARK: - Tick / Dive logic

    /// v1.2 (2026-06 out-of-range 40m): 수심계 40m 한계 구간 deco 조직 로딩 입력 보정 — 고정 측정-경계 캡.
    /// 본 앱은 ≤40m 인증 범위(Apple 3rd-party Ultra 다이브앱 제한). 센서 캡 구간(≥39.5m)에서는 보고 수심이
    /// ~40m에 동결되지만, 시간-램프로 65m까지 추정하던 과거 동작을 폐기한다(>40m는 인증 범위 밖이라
    /// deco를 추정하지 않고 DEPTH_LIMIT critical 알람이 '즉시 상승'을 신호 — DECIDED out-of-range 정책).
    ///   loadDepth = max(실측 + 마진 3m, 한계 40m + 마진 3m)  (= 캡 구간에서 ~43m 고정, 시간성분 없음)
    /// 시간성분(sensorCapZoneSince/램프상수)·체류추적은 제거됨. 캡 구간에서도 반환값은 항상 ≥ 실측 + 마진
    /// 으로 측정 경계의 +3m 보수 마진은 유지한다(동결 수심을 그대로 쓰는 비보수보다 보수적).
    /// ⚠️ 표시 수심·maxDepth·로그·상태엔진에는 절대 미적용 — 호출부는 modelDepth/갭 보상 두 곳뿐.
    /// 구간 이탈(<39.5m) 시 즉시 정상 복귀(마진 미적용). 이 함수는 상태를 읽지 않는 순수 함수다(틱당 다중 호출 안전).
    private func sensorLimitLoadDepth(_ measured: Double) -> Double {
        guard measured >= DiveThresholds.sensorMaxDepthCapZone else { return measured }
        return max(
            measured + DiveThresholds.sensorMaxDepthLoadMargin,
            DiveThresholds.sensorMaxDepthHardLimit + DiveThresholds.sensorMaxDepthLoadMargin
        )
    }

    /// v2.0.1 (감사 P0): 다이브 시작 시 **측정이 없어** 1.0으로 폴백한 고도 보정 기압을,
    /// 입수 후 도착한 첫 유효 측정으로 1회 채택한다.
    ///
    ///   [결함] 다이브 화면 진입 때 새 DiveSensorManager가 만들어지고 latestSurfacePressureBar는
    ///   nil이다(CM 수면 기압 통지로만 채워진다). 물가에서 Ready → 액션 버튼으로 바로 시작하면
    ///   그 사이 통지가 없을 수 있고, 시작 스냅샷이 pAtm을 1.0으로 확정한 뒤 **다시 보지 않았다.**
    ///   해발 2,000 m(수면 약 0.79 bar)에서 pAtm 1.0은 DecoEngine 주석의 증명대로 천장을 얕게,
    ///   NDL을 길게 만든다 — 비보수 = 부상 방향이다.
    ///
    ///   [보수 방향 보장] 두 겹이다. (1) 시작 스냅샷과 **같은 sanity 윈도우**(0.6...1.1)를 쓰고
    ///   min(측정, 1.0)으로 클램프한다. (2) 현재 값보다 **낮을 때만** 채택한다 — 채택이 pAtm을
    ///   올리는 일은 없으므로 NDL이 늘어나거나 천장이 얕아지는 방향으로는 절대 움직이지 않는다.
    ///   유효 측정을 한 번 본 뒤에는(더 낮지 않더라도) 미확정 표시를 내려 매 틱 재시도하지 않는다.
    private func adoptDeferredSurfacePressureIfNeeded() {
        guard vm.surfacePressureIsProvisional, isDiving else { return }
        guard let measured = sensorManager.latestSurfacePressureBar,
              (0.6...1.1).contains(measured) else { return }
        vm.surfacePressureIsProvisional = false
        // v2.0.1 (감사): 영속본도 같이 내린다 — 안 내리면 재부팅 재개가 이미 확정된 pAtm을
        //   다시 '미확정'으로 되살려 매 틱 채택을 재시도한다.
        DiveSessionStore.surfacePressureProvisional = false
        let adopted = min(measured, 1.0)
        guard adopted < diveSurfacePressureBar else { return }   // 보수 방향으로만
        diveSurfacePressureBar = adopted
        UserDefaults.standard.set(diveSurfacePressureBar, forKey: "diveSession.surfacePressureBar")
        addLog("⛰️ Altitude pAtm adopted late — \(String(format: "%.3f", measured)) bar → pAtm \(String(format: "%.3f", adopted))")
    }

    /// v2.0.1 (오너 결정 2026-09-13 자동 종료): **OS** 워터락 레벨을 샘플해 잠김 → 풀림 엣지를 래치한다.
    ///   입력은 반드시 OS 값(osWaterLockActive 또는 WKInterfaceDevice.current().isWaterLockEnabled)이다 —
    ///   앱 플래그(sessionController.isWaterLockActive)는 사용자 동작 없이 true → false로 바뀌는 쓰기 경로가
    ///   여럿이라 거기서 엣지를 뽑으면 다이버가 아무것도 안 했는데 다이브가 끝난다.
    ///   틱과 두 CM 옵저버(DidEnd 뒤, DidBegin 재잠금 앞)가 부른다 — DidEnd에서 플래그가 내려간 직후
    ///   DidBegin 재잠금이 다음 틱보다 먼저 와도 해제 엣지가 지워지지 않게(sampleLock은 엣지를 OR로 보존).
    private func noteScubaOsWaterLock(_ isLocked: Bool) {
        let sampled = ScubaSurfaceEndPolicy.sampleLock(wasLocked: vm.scubaWasOsWaterLocked,
                                                       isLocked: isLocked,
                                                       edgePending: vm.scubaUnlockEdgePending)
        // v2.0.1 (출시 게이트 진단): OS 워터락이 뒤집힌 순간만 한 줄 — 크라운을 길게 누른 시점과
        //   isWaterLockEnabled 플립 사이의 반응 시간(출시 게이트 4)을 CSV에서 직접 재야 한다.
        //   평상시 비용은 Bool 비교 한 번이고, 플립일 때만 수집 여부를 읽는다.
        if isLocked != vm.scubaWasOsWaterLocked, DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.event("waterlock", diagWaterLockFields(isLocked: isLocked, edge: sampled.edgePending))
        }
        vm.scubaWasOsWaterLocked = sampled.wasLocked
        vm.scubaUnlockEdgePending = sampled.edgePending
    }

    private func tick1s() {
        // Apple API 계약: Water Lock은 `notSubmerged`로 풀리지 않고 사용자가 Crown으로 해제할 때까지 유지된다.
        // 매초 시스템 상태를 단일 권위로 동기화해 잠긴 화면에 터치 컨트롤이 다시 나타나지 않게 한다.
        sessionController.synchronizeWaterLockState()
        // P1-2: UI 판단(End 버튼 노출·요약 잠금 라인·Done 게이트)은 OS isWaterLockEnabled 단일 권위 —
        //   앱 플래그(clearWaterLockFlag)로 시스템 상태를 덮어쓰지 않고, 위 synchronize가 앱 플래그를
        //   OS에 맞춰 reconcile한다(실기기 경로).
        osWaterLockActive = WKInterfaceDevice.current().isWaterLockEnabled
        // v2.1.2 (오너 실기기 보고 '해제해도 다시 잠긴다'): 착용자 해제 래치 — 세션 재시작 게이트의 입력(RuntimeSessionStartPolicy).
        noteOSWaterLockForRuntimeGate(osWaterLockActive)

        // v2.0.1 (감사 P0): 측정 없이 1.0으로 확정된 고도 보정 기압을 뒤늦게 1회 채택한다.
        //   여기 둔 이유: latestSurfacePressureBar는 @Published가 아니라(매 측정마다 뷰 무효화를
        //   피하려는 의도) onChange로 관찰할 수 없다 — 폴링 지점은 이 틱뿐이다.
        adoptDeferredSurfacePressureIfNeeded()

        // v1.2: 프리다이빙 모드는 스쿠버 파이프라인(감압/NDL/안전정지/route)을 전부 건너뛰고
        //       전용 엔진만 1Hz 구동한다. 스쿠버 경로는 한 줄도 실행되지 않음.
        // v1.2 (2026-06 정밀): effectiveDiveMode 경유 — 게이트 OFF면 .scuba로 강등돼 스쿠버 안전
        //   파이프라인이 항상 실행됨(검증 안 된 프리다이브 엔진으로의 우회 차단).
        // ── 수중 재부팅 복구 (Phase 2) ── v5 r (2026-05-29)
        // 이전: completeRecovery/checkRecoveryTimeout이 dead-code인 DiveCoordinator.tick에만 배선돼
        //   실제로 호출되지 않음 → 재부팅 시 phase/tissue는 복원되나 isDiving이 재설정 안 돼
        //   시간/최대수심 추적·다이브 종료 로깅이 멈춤. 활성 경로(tick1s)로 재배선.
        // v1.1.4 (2026-07, 안전 리뷰 WARNING-2): 센서 상실 hold 중 실제 센서가 되살아나면 복구를 재무장 →
        //   아래 게이트가 같은 틱에 completeRecovery를 수행(수중=onDiveResume 갭로딩 재개 / 수면=정상 종료).
        //   hold 내내 isDiving=false로 조직 로딩이 동결돼 no-fly/deco가 과소보고되던 엣지를 닫는다.
        // v1.1.7 (2026-09, 출시 감사 P1): 프리다이브 세션 중에는 스쿠버 복구 해소를 돌리지 않는다.
        //   restoreFromPersistence(enteringFreedive:)가 애초에 무장하지 않으므로 보통은 도달하지
        //   않지만, 세션 도중 다른 경로로 무장되더라도 completeRecovery의 stopDiveWorkout()이
        //   프리다이브 워크아웃을 죽이는 일은 없어야 한다(2차 방어선).
        let scubaRecoveryAllowed = effectiveDiveMode != .freedive
        if scubaRecoveryAllowed,
           sessionController.sensorLostHoldActive,
           sensorManager.isUsingRealSensors,
           sensorManager.isDepthStabilized,
           !sensorManager.isUnavailable {
            sessionController.retryRecoveryFromHold()
        }

        if scubaRecoveryAllowed, sessionController.pendingUnderwaterRecovery {
            // auto-zero 안정화된 실제 센서 수심이 도착하면 수중/수면 분기, 아니면 15초 타임아웃까지 대기
            // v1.1.7 (2026-09, 실기기 전 감사 P1): **실제 수심 샘플을 한 번이라도 받았는지**를 함께 본다.
            //   isDepthStabilized만으로는 부족했다 — setDiveMode(true)가 offset 동결과 동시에 안정화
            //   플래그를 켜 버려, 복구 무장 직후 첫 틱(calcDepth 아직 0.0)에 게이트가 통과했고
            //   '수면 재부팅'으로 판정돼 25 m에서 다이브가 종료됐다. DepthFilter 쪽에서 두 의미를
            //   분리했고, 여기서도 샘플 도착을 독립적으로 요구해 2중으로 막는다.
            if sensorManager.isUsingRealSensors,
               sensorManager.isDepthStabilized,
               sensorManager.hasReceivedDepthData,
               !sensorManager.isUnavailable {
                sessionController.completeRecovery(calcDepth: calcDepth)
            } else {
                sessionController.checkRecoveryTimeout(outOfWaterEvidence: sensorManager.cmReportsOutOfWater)
            }
        }

        if effectiveDiveMode == .freedive {
            // ── 워터락 해제 = '세션 끝' 선언 ──
            // v1.1.7 (2026-09, 오너 결정): 스쿠버는 수면 복귀가 다이브의 끝이지만 프리다이브는 아니다.
            //   한 세션은 여러 번의 무호흡 잠수와 그 사이 수면 휴식으로 이루어지고, 수면 복귀는
            //   서브잠수 하나가 끝났다는 뜻일 뿐이다(handleFreediveEvent의 .diveEnded는 조직 스냅샷만
            //   영속한다). 따라서 세션의 끝은 다이버가 직접 선언해야 하고, 물에서 나온 다이버가
            //   실제로 하는 동작이 크라운을 길게 눌러 워터락을 푸는 것이다(watchOS 9+).
            //
            //   다만 워터락이 켜진 동안 크라운은 '잠금 해제'에 소비되므로, 페이지를 넘기려는 다이버도
            //   먼저 풀어야 한다 — 기기는 '보려고 해제'와 '끝내려고 해제'를 구분하지 못한다.
            //   그래서 즉시 종료가 아니라 **확인창**을 띄운다. 무응답 자동 종료도 없다(수면 휴식은
            //   10~20분이 예사다). 재입수하면 확인창은 닫히고 다음 하강에서 워터락이 다시 걸린다.
            //   판정은 FreediveWaterLockPolicy 단일 소스(순수 함수 — 시뮬레이터에 시스템 워터락이
            //   없어 화면으로 재현할 수 없으므로 계약은 테스트로 고정한다).
            //   **수면에서만** 제안한다: 잠수 중 해제는 세션의 끝이 아니고, 그 순간 종료 UI를 띄우면
            //   물속에서 오탭으로 세션이 끝날 수 있다(액션 버튼 종료 가드와 동일한 조건).
            switch FreediveWaterLockPolicy.decide(.init(
                sessionActive: freediveSessionActive,
                engineSessionActive: freediveEngine.sessionActive,
                atSurface: freediveEngine.phase == .surface && !freediveEngine.isManualDiveActive,
                wasLocked: freediveWasOsWaterLocked,
                isLocked: osWaterLockActive,
                promptShown: showFreediveEndPrompt)) {
            case .showPrompt:
                showFreediveEndPrompt = true
                playHaptic(.notification)
                addLog("🔓 Water Lock released at surface — freedive end prompt shown")
            case .dismissPrompt:
                showFreediveEndPrompt = false
                addLog("🌊 Freedive end prompt dismissed (re-lock or dive resumed)")
            case .none:
                break
            }
            freediveWasOsWaterLocked = osWaterLockActive

            // v1.1.7 (2026-09, 출시 감사 P1): 배터리/런타임 건강 틱은 프리다이브에서도 돈다.
            //   종전에는 이 early return 위에 없어서, 프리다이브 세션 내내 저배터리 경고가 한 번도
            //   뜨지 않았다(무호흡 세션은 수십 분~수 시간이다).
            tickBatteryAndRuntimeHealth()

            // 스쿠버 수중 재부팅 복구 플래그가 남아 있으면 조직 적산을 멈춘다.
            //   DiveTickPlanner H2와 같은 이유다 — 복구 대기 중에는 calcDepth가 0에 가까운데 그대로
            //   적산하면, TissueRestorePolicy가 크레딧 없이 복원해 둔 조직 부하를 수면 속도로 탈기시켜
            //   비행금지·감압이 과소 보고된다(비보수 방향).
            //
            // v1.1.7 (2026-09, 실기기 전 점검): 종전 주석은 "복구 처리는 위로 올렸으므로 매 틱
            //   진행된다"고 했지만, 그 뒤 복구 해소 블록이 scubaRecoveryAllowed(= 프리다이브 아님)로
            //   게이트되면서 **사실이 아니게 됐다.** 프리다이브에서 이 플래그가 어떤 경로로든 켜지면
            //   해소할 코드가 없어 조직 적산이 세션 내내 얼어붙는다. 지금은
            //   restoreFromPersistence(enteringFreedive:)가 애초에 무장하지 않아 도달 불가지만,
            //   '도달 불가라서 안전한' 상태를 얼어붙는 쪽으로 두지 않는다 — 스쿠버 전용 상태가
            //   프리다이브 세션에 남아 있으면 그건 잔재이므로 여기서 정리한다.
            if sessionController.pendingUnderwaterRecovery || sessionController.sensorLostHoldActive {
                sessionController.clearScubaRecoveryStateForFreedive()
                addLog("🧹 Scuba recovery residue cleared inside freedive session")
            }
            if !sessionController.pendingUnderwaterRecovery && !sessionController.sensorLostHoldActive {
                // v2.0 (P0 혼합노출): '조직 동결'을 '공기 호흡 상한 적산'으로 교체 — 실제 수심 프로파일을
                //   조직 모델에 공급한다. 동결은 수면 가짜 탈기 크레딧은 막지만, 반복 심도 무호흡의 실제
                //   N2 로딩을 0으로 치는 방향(이후 스쿠버의 시작 조직 과소평가 = 비보수)이 남아 있었다.
                advanceFreediveTissueAccounting(now: Date())
            }
            tickFreedive()
            return
        }

        sessionController.sessionMode = .scuba

        // v2.0.1 (오너 결정 2026-09-13 자동 종료): OS 워터락 레벨 샘플 — 위 osWaterLockActive(OS 단일 권위).
        //   Ready·hold·복구 대기(모두 isDiving == false)에서는 엣지·무장을 매 틱 버린다 — 다이브 밖의 해제가
        //   다음 다이브로 넘어가지 않게. 다이브 시작·재개는 OS를 새로 읽어 시드한다.
        noteScubaOsWaterLock(osWaterLockActive)
        if !isDiving {
            vm.scubaUnlockEdgePending = false
            vm.scubaUnlockArmedAt = nil
            vm.scubaReLockSuppressedDuringUnlockWindow = false
        }

        // v1.1.4 (2026-07, 안전 리뷰): 센서 상실 hold 중 ~10초마다 강한 햅틱 재알림 — 화면을 못 봐도
        //   '상승·백업'을 계속 인지시킨다. (오버레이는 sensorLostHoldView가 지속 표시.)
        if sessionController.sensorLostHoldActive {
            let now = Date()
            // v2.0.1 (감사 3라운드): '아직 수중' 증거 창을 1 Hz로 연장한다 — 물 밖 증거가 잡히면 멈춘다.
            //   finalizeSensorLostHold의 N₂ 보상 구간 끝점이 이 값이다.
            if !sensorManager.cmReportsOutOfWater { vm.sensorLostHoldSubmergedUntil = now }
            #if DEBUG
            // 📸 캡처 전용: 시뮬레이터에는 액션 버튼이 없어 접힌 hold 화면을 확인할 방법이 없다.
            if ProcessInfo.processInfo.arguments.contains("-promoCollapseSensorLostHold"),
               !sessionController.sensorLostHoldOverlayCollapsed {
                sessionController.toggleSensorLostHoldOverlay()
            }
            #endif
            if lastSensorLostHoldHapticAt == nil || now.timeIntervalSince(lastSensorLostHoldHapticAt!) >= 10 {
                lastSensorLostHoldHapticAt = now
                playCriticalBatteryHaptic()
            }
            // v1.1.4 (2026-07, 실사용 감사): hold 중 런타임 세션 유지 — 손목 내림 suspend로 반복 햅틱과
            //   센서복귀 재개 감시가 멈추지 않게(가드+running 체크로 멱등, 비활성 시에만 시작).
            #if os(watchOS)
            ensureRuntimeSessionActive()
            #endif
        } else if lastSensorLostHoldHapticAt != nil {
            lastSensorLostHoldHapticAt = nil
        }

        // Estimated Dive Route — 1Hz 샘플링 (다이빙 중에만)
        // v1.1.2 (2026-06): AOD/백그라운드에서 1Hz 타이머가 정지하면 합쳐진 실제 경과시간(routeDt)을 전달해
        //   dead-reckoning 거리 과소집계를 방지. lastTickTime 읽기는 non-mutating이며 갱신은 아래 갭 블록이 전담.
        // v2.0.1 (감사 3라운드 F073/F097): 나침반 화면이 `--°`로 거절하는 방위를 경로에 적분하지 않도록
        //   같은 유효성 플래그를 넘긴다. 무효 tick도 샘플(수심 프로파일)은 남는다 — RouteEstimator.tick 주석 참조.
        if isDiving {
            let routeDt = Date().timeIntervalSince(lastTickTime)
            vm.routeEstimator.tick(depth: calcDepth,
                                    heading: sensorManager.compassManager.heading,
                                    headingValid: sensorManager.compassManager.isHeadingValid,
                                    dt: routeDt)
        }

        // ── Timer suspension gap 감지 ──
        // watchOS가 Timer를 suspend한 경우 (AOD, 백그라운드)
        // 다이빙 시간과 조직 로딩이 정확하도록 보상
        let now = Date()
        let tickGap = now.timeIntervalSince(lastTickTime)
        lastTickTime = now

        // v1.1.5 (2026-07, 외부 리뷰 P1 — 배치-재개 tick race): 갭 보상 tick '이후' 도착한 HK 배치의
        //   과거 최대수심을 매초 소비해 반영 — pendingLoadDepthMax(다음 deco 디스패치의 로딩 수심 하한,
        //   기존 이월 메커니즘에 합류)와 세션 최대수심(로그/NoFly/요약) 양쪽에 전파한다.
        if isDiving, let lateBatchMax = sensorManager.consumePendingHistoricalMaxDepth() {
            pendingLoadDepthMax = max(pendingLoadDepthMax, sensorLimitLoadDepth(lateBatchMax))
            if lateBatchMax > maxDepthRaw {
                maxDepthRaw = lateBatchMax
                sessionController.saveCurrentDepth(maxDepthRaw)
                let roundedLateMax = (lateBatchMax * 10).rounded() / 10
                if roundedLateMax > maxDepth { maxDepth = roundedLateMax }
                addLog("📏 Late HK batch max folded into session max: \(String(format: "%.1f", lateBatchMax))m")
            }
        }

        // H1: 갭 보정을 수행한 틱은 아래 정상 deco 오프로드를 건너뛴다 — 같은 틱에서 decoGeneration이
        //     이중 증가하면 갭보정 Task의 generation guard가 실패해 놓친 N2 로딩이 폐기됨(NDL 과소평가).
        // v1.1.7 (2026-09 특성화): 갭 판정을 DiveTickPlanner(순수 함수, DiveTickPlannerTests가 고정)로
        //   위임. 임계(2.0s)·상한(24h)·missedTicks 산식은 그대로이며 결정만 밖으로 뺐다.
        var didCompensateGap = false
        let plannedGapSeconds = DiveTickPlanner.gapCompensationSeconds(
            isDiving: isDiving, tickGapSeconds: tickGap)
        if plannedGapSeconds > 0 {
            // Timer가 suspend되었다가 재개됨
            do {
                // 보수적 보정: 갭을 절대 "조용히 스킵"하지 않는다.
                //   - 이전엔 missedTicks>=300(5분)이면 시간/조직 로딩을 모두 건너뛰어 장시간 suspend 시
                //     경과시간과 N2 로딩이 크게 과소평가됐다(안전상 위험한 방향).
                //   - 과거엔 3600s 상한으로 시간/로딩을 함께 절단했으나(>1h suspend 시 N2 로딩 과소 → 위험),
                //     조직 로딩은 applyTissueLoading의 폐형식 지수(exp)라 O(1)이고(반복 없음) 더 긴 로딩은
                //     항상 더 보수적(수심에선 흡기 한계로 단조 수렴, 표면 근처에선 무해)이므로 로딩 상한을 제거한다.
                //   - 경과시간(diveSeconds)도 실제 벽시계를 반영해야 하므로 절단하지 않되, 손상된 lastTickTime
                //     (clock skew/비정상 Date)에 대비한 물리적 상한(24h)만 둔다. 실제 수중 suspend는 배터리/하드웨어
                //     상 이 한계를 넘을 수 없으며, 넘는다면 이미 off-scale 상태이므로 24h 클램프는 의무를 줄이지 않는다.
                let gapCompSeconds = plannedGapSeconds
                diveSeconds += gapCompSeconds

                // 감압 모델 catchup (보수적 수심 기준으로 놓친 시간 보상)
                // decoGeneration 증가: 이후 정상 deco tick의 stale 결과가 이 결과를 덮어쓰는 것을 방지
                do {
                    didCompensateGap = true   // H1: 이 틱은 갭 보정 → 아래 정상 오프로드 스킵
                    decoGeneration += 1
                    let capturedGen = decoGeneration
                    let tankO2 = Double(loadTankConfig().oxygenPercent)
                    let gapTissues = tissuesPN2
                    // 보수적 로딩 수심: 재개 수심(calcDepth)과 갭 시작 수심(lastDepth) 중 더 깊은 값.
                    //   갭 중 상승했다면 더 깊은 시작 수심으로 로딩 → N2 과소평가 방지(로딩이 줄지 않음).
                    // v1.2 (2026-06 audit V2): 갭 직전 폐기/스킵된 정상 틱 구간의 최대 모델수심(pendingLoadDepthMax)도 포함.
                    // v1.2 (2026-06 실사용 잔여): 40m 센서 캡 구간 보수 마진(sensorLimitLoadDepth)을 갭 경로에도 적용.
                    // v1.1.5 (2026-07, 외부 리뷰 확정): 갭 '중간'의 최대수심도 포함 — 양 끝값+이월최대만으로는
                    //   갭 내 10→30→10m 왕복의 30m가 유실돼 조직 로딩 과소평가(비보수)였다. suspend 중 도착한
                    //   HK 배치 전체 이력(hkDepthHistory)에서 갭 구간 최대를 조회해 로딩 수심에 반영.
                    //   (CM(≤6m) 구간은 이력 API 부재로 커버 불가 — 조직 영향이 지배적인 >6m는 HK가 커버.)
                    let hkGapMax = sensorManager.hkMaxDepth(since: now.addingTimeInterval(-tickGap)) ?? 0.0
                    let gapCalcDepth = max(max(sensorLimitLoadDepth(calcDepth), sensorLimitLoadDepth(lastDepth)),
                                           max(pendingLoadDepthMax, sensorLimitLoadDepth(hkGapMax)))
                    // v1.1.5 (2026-07, 외부 리뷰 P1): 갭 중 실측 최대수심을 '세션 최대수심'에도 전파 —
                    //   조직 로딩에만 반영하면 로그 maxDepth·NoFly 판단(로그 최대수심 기반)·요약이 갭 이전의
                    //   얕은 값으로 남아 비보수였다(5→20→5m 갭 시 로그/NoFly가 5m). HK 샘플은 실측이므로
                    //   raw 그대로 전파(sensorLimitLoadDepth 마진은 모델 전용이라 미적용). 아래 gapMaxDepth
                    //   캡처 '이전'에 수행해 이번 갭 디스패치 결과부터 반영.
                    if hkGapMax > maxDepthRaw {
                        maxDepthRaw = hkGapMax
                        sessionController.saveCurrentDepth(maxDepthRaw)
                        let roundedGapMax = (hkGapMax * 10).rounded() / 10
                        if roundedGapMax > maxDepth { maxDepth = roundedGapMax }
                        addLog("📏 Gap-interval max depth folded into session max: \(String(format: "%.1f", hkGapMax))m (HK batch)")
                    }
                    let gapMaxDepth = maxDepth
                    let gapGfLow = gfLow
                    let gapGfHigh = gfHigh
                    // v1.2 (2026-06 점검9): 시작 스냅샷 고정 pAtm(<=1.0 클램프) — 정상 tick 경로와 동일 기준
                    let gapPAtm = diveSurfacePressureBar
                    // 조직 로딩 catchup은 절단하지 않는다: 폐형식 지수라 O(1)이고, 더 긴 로딩은 항상
                    //   더 보수적(과소평가 방지). 수심에선 gapCalcDepth=max(calcDepth,lastDepth)로 더 깊게 로딩,
                    //   표면 근처에선 평형으로 수렴해 무해. (diveSeconds 클램프와 분리)
                    // v1.2 (2026-06 audit V2): 조직 보상 초는 missedTicks가 아닌 워터마크 기준 경과시간 —
                    //   갭 직전 in-flight 폐기로 아직 적용되지 못한 초까지 포함해 유실/이중가산을 모두 차단.
                    //   (diveSeconds 가산은 위 missedTicks 기반 그대로 — 시간 부기와 조직 전진은 분리)
                    let gapTissueSeconds = min(max(Int(now.timeIntervalSince(lastTissueAdvanceTime)), 1), 86400)
                    pendingLoadDepthMax = gapCalcDepth   // 이 결과가 폐기되어도 보수적 수심이 다음 디스패치로 이월

                    // v2.0 (2026-09, 전체 감사): 흡기 fN2 — **정상 틱과 같은 규칙을 갭 경로에도 적용한다.**
                    //   v1.1.7이 정상 틱에 atSurfaceForGas 게이트를 넣을 때 "수중 갭 보상 경로는 isDiving
                    //   전용(탱크 호흡)이라 불변"이라고 단정했는데, 그 단정이 틀렸다: isDiving은 surfacing
                    //   페이즈 내내(수면에서 surfaceAutoEndSec=300초) 참이고, 그동안 다이버는 레귤레이터가
                    //   아니라 대기를 호흡한다. 수면 구간의 갭을 EAN 흡기 분압(EAN32면 0.637 bar,
                    //   공기 0.740 bar)으로 적분하면 실제보다 빠르게 탈기돼 다음 반복 다이브의 NDL이
                    //   길게 나온다 — 비보수 방향.
                    //   판정 기준은 gapCalcDepth(갭 구간의 **보수적 최대** 수심)다. 그 값이 수면이면
                    //   갭 전체가 수면이었다는 뜻이고, 깊으면 종전대로 탱크 가스로 적재한다(보수 유지).
                    let gapAtSurfaceForGas = gapCalcDepth <= DiveThresholds.surfaceConfirmDepth
                    let fN2 = (isDiving && !gapAtSurfaceForGas) ? max(0.0, (100.0 - tankO2) / 100.0) : 0.79
                    decoTasksInFlight += 1
                    let engine = decoEngine
                    let gapGfAnchor = vm.gfAnchorDepthM
                    Task { @MainActor in
                        let result = await engine.compensateGap(
                            depthMeters: gapCalcDepth,
                            missedSeconds: gapTissueSeconds,
                            tissuesPN2: gapTissues,
                            maxDepth: gapMaxDepth,
                            gfLow: gapGfLow,
                            gfHigh: gapGfHigh,
                            fN2: fN2,
                            pAtm: gapPAtm,
                            gfAnchorDepthM: gapGfAnchor   // v1.1.7: 갭 경로도 앵커 유지
                        )
                        decoTasksInFlight -= 1
                        // stale 결과 무시: 이 Task 이후 새 generation이 시작되었으면 적용하지 않음
                        // (폐기 시 워터마크 미전진 → 이 구간 로딩은 다음 적용 결과의 dt가 재포함 — 유실 없음)
                        guard capturedGen == decoGeneration else { return }
                        // 적용 시에만 워터마크 전진 — 디스패치 때 캡처한 초만큼 정확히 (분수 초는 이월)
                        lastTissueAdvanceTime = lastTissueAdvanceTime.addingTimeInterval(Double(gapTissueSeconds))
                        // v1.2 (2026-06 P0): 메인 경로(L4814)와 동일한 race 수정 — 갭 계산 중 도착한 더 깊은
                        //   in-flight 샘플(하강 피크)을 무조건 0으로 폐기하면 조직 과소로딩(비보수적). gapCalcDepth보다
                        //   깊은 값이 있으면 다음 디스패치로 이월, 더 깊은 것이 없을 때만 0으로 리셋.
                        pendingLoadDepthMax = (pendingLoadDepthMax > gapCalcDepth) ? pendingLoadDepthMax : 0.0
                        tissuesPN2 = result.tissuesPN2
                        ceiling = result.ceiling
                        vm.gfAnchorDepthM = result.gfAnchorDepthM   // v1.1.7: 갭 경로도 앵커 보관
                        ndl = result.ndlMinutes
                        decoRequired = result.decoRequired
                        if result.decoRequired && !vm.decoWasRequiredThisDive {
                            // v1.1.7 (감사 P1): 래치를 세션 키로 영속 — 다이브 중 프로세스 종료(워치독/메모리 압박) 후
                            //   복구 finalize가 새 vm(래치 false)으로 실행되면 감압 다이브가 무감압(12/18h)으로
                            //   과소 청구되던 문제. 복원은 restorePersistedDiveState, 정리는 finalize/다이브 시작.
                            vm.decoWasRequiredThisDive = true
                            UserDefaults.standard.set(true, forKey: "diveSession.decoWasRequired")
                        }   // v1.1.6: 감압-이력 래치
                    }
                }
            }
        }

        // ── DiveDisplayData 스냅샷은 tick1s() 최하단에서 빌드 (모든 @State 갱신 완료 후) ──
        // 이전 위치(여기)에서 빌드하면 maxDepth/ascentRate/temp 등이 1프레임 뒤처짐

        // ── 저전력 모드 주기적 체크 ──
        #if os(watchOS)
        let currentLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if currentLowPower != lowPowerMode {
            lowPowerMode = currentLowPower
            // 전력 정책 업데이트
            powerPolicy.update(isDiving: isDiving, isLuminanceReduced: isLuminanceReduced, isLowPowerMode: currentLowPower, depthChangeRate: sensorManager.depthRate)
            if currentLowPower && isDiving {
                addLog("🔋 Low Power Mode ON — dive continues")
                // 런타임 세션 재확인 (저전력 모드에서 invalidate될 수 있음)
                ensureRuntimeSessionActive()
            } else if !currentLowPower && isDiving {
                addLog("🔋 Low Power Mode OFF")
            }
        }
        // v5 r (2026-05-29): 매 tick 전력정책 갱신 — depthChangeRate 기반 diving↔divingStable 전환 활성화.
        //   이전엔 update()가 isDiving/AOD/저전력 토글 시에만 호출돼 정주행 구간이 10Hz로 고착(배터리 낭비).
        //   PowerPolicyManager.update의 `guard newState != currentState`가 thrashing을 막음.
        if isDiving {
            powerPolicy.update(isDiving: true, isLuminanceReduced: isLuminanceReduced,
                               isLowPowerMode: lowPowerMode, depthChangeRate: sensorManager.depthRate)
        }
        #endif

        tickBatteryAndRuntimeHealth()
        // 안전 경고 애니메이션 트리거 — v3.0: 9m/min 이상에서 경고 시작
        let shouldFlashAscent = abs(ascentRate * 60) > 9.0 && isDiving
        if shouldFlashAscent != ascentWarningFlash {
            withAnimation(shouldFlashAscent ? .easeInOut(duration: 0.3).repeatForever(autoreverses: true) : .default) {
                ascentWarningFlash = shouldFlashAscent
            }
        }
        let shouldBlinkNDL = displayedNDL < 3 && displayedNDL >= 0 && isDiving && !decoRequired
        if shouldBlinkNDL != ndlBlinking {
            withAnimation(shouldBlinkNDL ? .easeInOut(duration: 0.5).repeatForever(autoreverses: true) : .default) {
                ndlBlinking = shouldBlinkNDL
            }
        }

        // 스쿠버 NDL 경고/햅틱은 AlarmEngine(CoreEngineOutput.hapticEvents) 단일 소스 사용

        tickTargetHaptics()
        // 시뮬레이션 모드일 때만 상태 업데이트
        if !sensorManager.isUsingRealSensors {
            sensorManager.updateSimulationState(
                isSubmerged: isDiving,
                depth: depth,
                ascentRate: ascentRate
            )
        }
        
        tickTemperature()
        tickCountdowns()
        // 평균 수심 계산 (다이빙 중에만) — 누적 합산으로 진정한 평균값 계산
        // calcDepth 사용: 히스테리시스 없는 Kalman 출력으로 정확한 평균
        if isDiving && calcDepth > 0.5 {
            depthSampleSum += calcDepth
            depthSampleCount += 1
            avgDepth = depthSampleCount > 0 ? depthSampleSum / Double(depthSampleCount) : 0
        }

        // ── Ready의 워터락 해제 ──
        // v1.1.5 (2026-07, 사용자 요청): Ready 중 Crown 워터락 해제 = 준비 종료 의사. 종전엔 'Crown 길게 눌러 해제 →
        //   취소 버튼 탭' 2단계였고, 수면에선 해제 직후 시스템이 물 접촉으로 재잠금해 버튼을 탭할 틈이 없었다 →
        //   해제 관측 즉시 Ready를 끝낸다. arm 조건: 이번 Ready에서 워터락 '걸림'을 실제 관측한 뒤에만(시뮬레이터·
        //   디버그의 미잠금 상태에서 오발화 방지). 진행 중 다이빙(isDiving)에는 적용하지 않는다 — 다이브의 해제는
        //   ScubaSurfaceEndPolicy가 판정한다.
        // v2.1 (2026-09-25, 오너 실기기 보고 "Ready에서 워터락을 풀어도 종료가 안 된다"):
        //   · 입력은 **OS 레벨**(osWaterLockActive — tick 서두에서 WKInterfaceDevice로 샘플)이다. 종전 감시는 앱 플래그
        //     (sessionController.isWaterLockActive)를 읽었는데, 그 플래그에는 사용자 동작 없이 바뀌는 쓰기 경로가 여럿 있다.
        //   · 판정은 UnderwaterAutoMount.readyUnlock 한 곳(표 테스트). Ready는 1.2 m 이내에서만 끝난다(더 깊으면 곧 자동
        //     시작될 다이브다). idle 계기의 해제는 아무것도 닫지 않는다(리뷰 반영 — 물속 자동 마운트 계기를 닫으면 하강이
        //     기록되지 않는다). idle 계기는 해제 뒤 나타나는 수동 탈출구(‹)로 닫는다.
        //   · 센서 상실 hold·수중 재부팅 복구 대기는 isDiving == false인 살아 있는 다이브라 먼저 제외한다(2차 방어선 —
        //     enterReadyMode가 두 상태를 이미 거부한다).
        //   · 해제 제스처는 크라운 **길게 누르기**다(watchOS 9+, Apple Support 108352). 돌리기는 watchOS 8 이하 방식이다.
        // v2.1.1 (2026-09-25, 리뷰 반영): 물속 마운트가 켠 Ready는 물 접촉 중의 해제로 끝나지 않는다(readyHeldInWater) —
        //   끝내면 계기가 런처로 닫혀 이어지는 하강이 기록되지 않는다. 물 밖(CM 능동 보고)에서는 종전대로 끝난다.
        if isReadyMode && !isDiving && !sessionController.sensorLostHoldActive && !sessionController.pendingUnderwaterRecovery {
            let readyUnlock = UnderwaterAutoMount.readyUnlock(seen: vm.readyWaterLockSeen,
                                                              osLocked: osWaterLockActive,
                                                              calcDepth: calcDepth,
                                                              keepArmedInWater: readyHeldInWater)
            vm.readyWaterLockSeen = readyUnlock.seen
            switch readyUnlock.action {
            case .endReady:
                addLog("🔓 Crown unlock during Ready — ending Ready (user exit intent)")
                endReadyMode(cause: .crownUnlock)
                return  // Ready 종료 — 이번 tick 나머지 스킵 (auto-start return과 동일 패턴)
            case .refusedUnderwater:
                addLog("🔓 Crown unlock during Ready at \(String(format: "%.1f", calcDepth))m — refused, Ready stays armed")
            case .keptArmedInWater:
                addLog("🔓 Crown unlock during underwater-armed Ready at \(String(format: "%.1f", calcDepth))m — in water, Ready stays armed")
            case .none:
                break
            }
        }

        // ── Ready Mode: auto-start depth/sustain/timeout은 DiveThresholds 기준 ──
        if isReadyMode && !isDiving {
            readyModeElapsedSeconds += 1

            // 타임아웃 경과 시 자동 취소
            // v1.1.4 (2026-07, 실사용 감사 HIGH): 타임아웃이 수몰 상태를 무시하고 발화 → 장비점검+입수 대기가
            //   5분을 넘긴 다이버가 '이미 물속인데' Ready가 조용히 해제되어 자동시작 기계가 통째로 언마운트됐다.
            //   물 접촉(CM WaterSubmersionDidBegin~End) 또는 유의미한 수심(≥0.3m) 동안은 해제를 보류하고
            //   자동시작 판정(아래 else 블록)을 계속 돌린다. 방수 오탐(빗물/린스통)으로 무한 유지되지 않도록
            //   절대 상한(6×타임아웃=30분)에서는 무조건 해제한다. 물에서 나오면 기존 타임아웃이 즉시 발화.
            let readyTimeout = DiveThresholds.scubaReadyTimeoutSec
            let waterContact = vm.waterContactEvidence == .submerged || calcDepth >= 0.3
            let hardCap = readyTimeout * ReadyAutoCancelCountdown.hardCapMultiplier   // v2.1: Ready 화면의 카운트다운과 같은 출처
            // v1.1.4 (2026-07, 델타 감사): 하드캡도 '실제 입수 진행 중'(수심 ≥ 진입 임계)에는 발화 보류 —
            //   30분 경계에 정확히 하강 중이면 자동시작 지속 카운트가 도는 채로 Ready를 해제해버렸다.
            //   린스통/빗물 오탐(수심 <1.2m 부유)은 여전히 하드캡이 정리한다(배터리 보호 목적 유지).
            let descentInProgress = calcDepth >= DiveThresholds.diveEntryDepth
            if (readyModeElapsedSeconds >= hardCap && !descentInProgress)
                || (readyModeElapsedSeconds >= readyTimeout && !waterContact) {
                let timeoutMin = readyTimeout / 60
                addLog(readyModeElapsedSeconds >= hardCap
                       ? "⏹️ Ready Mode timed out (hard cap \(hardCap / 60) min)"
                       : "⏹️ Ready Mode timed out (\(timeoutMin) min)")
                endReadyMode(cause: .timeout)
            } else {
                if readyModeElapsedSeconds >= readyTimeout && readyModeElapsedSeconds % 60 == 0 {
                    addLog("⏳ Ready timeout deferred — water contact detected (auto-start stays armed)")
                }
                let readyDepthThreshold = DiveThresholds.diveEntryDepth
                let readyResetDepth = DiveThresholds.diveEntryResetDepth
                // v5 r (2026-05-29): debug 모드는 1초 만에 자동 입수 — NDL/maxDepth 즉시 보이도록
                let readyDepthSustainRequired = sensorManager.debugModeActive ? 1 : DiveThresholds.scubaReadySustainSec

                // 표시용 depth가 아닌 계산 depth 기준으로 ready auto-start 판정
                if calcDepth >= readyDepthThreshold {
                    readyModeDepthSustainSeconds += 1
                    if readyModeDepthSustainSeconds >= readyDepthSustainRequired {
                        // v1.1.2 (2026-06 audit): Ready 10s 수심 지속 = 확실한 입수. 기존 exitReadyModeAndStartDive()는
                        //   isReadyMode만 끄고 DiveStateEngine 자동 전이에 맡겼는데, FSM 입수는 하강속도>0.15m/s(3s)도
                        //   요구(evaluateDiveEntry) → 천천히 하강/호버 시 미충족이라 Ready UI는 사라지고 다이브 세션·
                        //   워터락·감압 타이머가 시작 안 되는 갭이 있었다. Action Button 수동 시작과 '동일한' 정식
                        //   시작 시퀀스로 확정 시작한다(HK-off 가드 → forceEnterDiving[velocity/sustain 우회] →
                        //   persistence → 워터락·워크아웃 → performDiveStartInitialization). 10s 수심지속은 너울
                        //   false-trigger(0.15 게이트가 막는 케이스)보다 훨씬 강한 입수 증거라 속도무관 시작이 안전.
                        guard !scubaHealthKitMissing else {
                            // HK OFF: 시작 차단 + Ready 유지(설정에서 HK 켜도록 안내). 10s 쿨다운으로 햅틱 스팸 방지.
                            if Date().timeIntervalSince(lastHKBlockNoticeAt) > 10 {
                                lastHKBlockNoticeAt = Date()
                                addLog("🚫 HealthKit OFF — Ready auto-start blocked (>6m needs dive workout)", haptic: .failure)
                                showBlockToast(healthKitRequiredScubaToast)
                            }
                            return
                        }
                        addLog("🤿 Auto-start from Ready Mode (depth ≥ \(String(format: "%.1f", readyDepthThreshold))m for \(readyDepthSustainRequired)s)", haptic: .start)
                        isReadyMode = false
                        readyModeStartTime = nil
                        readyModeElapsedSeconds = 0
                        readyModeDepthSustainSeconds = 0
                        let autoFromPhase = vm.stateEngine.phase
                        vm.stateEngine.forceEnterDiving(reason: "Ready auto-start — depth sustained \(readyDepthSustainRequired)s (velocity-independent)")
                        sessionController.handlePhaseTransition(from: autoFromPhase, to: .diving)
                        sessionController.enableWaterLock()      // 워크아웃 + 시스템 워터락
                        performDiveStartInitialization()         // isDiving=true + 세션 초기화
                        return  // 이번 tick 나머지 건너뛰기 — 다음 tick부터 diving 처리
                    }
                } else if calcDepth < readyResetDepth {
                    readyModeDepthSustainSeconds = 0
                }
            }
        }

        // ── v2.0: DiveStateEngine tick (DiveCoordinator 경유) ──
        // DiveCoordinator.tick()에서 StateEngine, FusionPipeline, CoreEngine 모두 조율
        // 여기서는 기존 tick1s() 하위 호환을 위해 전이 후 콜백만 처리
        let currentCalc = calcDepth

        if isDiving {
            diveSeconds += 1

            // ── v1.1.x: 예상 잔여 가스(GTR) 누적 — diveSeconds 델타 기반이라 suspend 갭보정과 자동 정합.
            //   실시간 잔압계 없음: 고정 기본 SAC × 수심압력 × 심박보정 × 보수마진(추정치, 측정 아님).
            // v1.1.x (P1 안전 수정): 갭 보정 틱은 감압 모델과 동일한 보수 수심을 사용한다.
            //   calcDepth 하나만 쓰면 수중 재부팅/suspend 후 얕은 수심으로 복귀 시 놓친 깊은 구간의 소비를
            //   얕은 현재 수심으로 과소 적분해 GTR이 낙관적으로 보일 수 있다. 갭이면 max(현재, pendingLoadDepthMax
            //   = gapCalcDepth = max(현재, 갭시작수심, 이월최대))로 적분하고, 그 보수 수심으로 스플래시 게이트도 판정.
            // v2.0.1 (감사 3라운드 F052): 심박을 **잃은** 틱에 소비율이 hrFactor 1.0(낙관 끝)으로 떨어지지 않게, 이번 다이브의
            //   마지막 실측 심박을 유지해 넘긴다(GasEstimator.HeartRateLatch). 18 m·HR 110에서 유실 즉시 59.7 → 49.3 L/min,
            //   GTR 10 → 12분이 표식 없이 늘고 그 구간 누적 소비는 회수되지 않았다. 표시·기록(HR 셀·샘플)은 실측 그대로다.
            vm.gasHeartRateLatch.observe(live: liveHeartRate)
            let gasDt = Double(diveSeconds - vm.lastGasDiveSeconds)
            if gasDt > 0 {
                let gasDepth = didCompensateGap ? max(calcDepth, pendingLoadDepthMax) : calcDepth
                if gasDepth > 0.5 {   // 수면 근처(스플래시) 구간은 소비 미가산
                    vm.estimatedGasUsedLiters += GasEstimator.gasUsedLiters(
                        depth: gasDepth, heartRate: vm.gasHeartRateLatch.effectiveBPM(live: liveHeartRate),
                        dtSeconds: gasDt, baseline: vm.gasBaseline)
                }
                vm.lastGasDiveSeconds = diveSeconds
            }

            // ── v2.5: 센서 안정화 보호 구간 (최초 3초) ──
            // 진입 직후 depth spike 무시, maxDepth 업데이트 차단
            // AlarmEngine도 별도 guard로 이 구간에서 알람 차단
            let isStabilizing = diveSeconds <= DiveThresholds.sensorStabilizationSec

            // maxDepth 안정화: 단조 증가만 허용 (다이빙 중 절대 감소 불가)
            // v2.5: 안정화 구간에서는 maxDepth 업데이트 차단 (spike 방지)
            let currentCalcDepth = calcDepth
            if !isStabilizing && currentCalcDepth > maxDepthRaw {
                maxDepthRaw = currentCalcDepth
                // v5 r (2026-05-29): 재부팅 복구용 수심 영속 — saveCurrentDepth가 그동안 어디서도 호출되지
                //   않아 recoveredLastDepth가 항상 0이었음. 최대수심을 저장해 복구 시 로그 maxDepth를 복원.
                sessionController.saveCurrentDepth(maxDepthRaw)
            }

            // ━━━ 입수 이력 추적: 실제 1.2m 이상 하강 시 설정 ━━━
            // v2.5: 안정화 구간 이후에만 설정
            let submergedDepth = DiveThresholds.diveEntryDepth
            if !isStabilizing && !hasSubmergedThisDive && currentCalcDepth > submergedDepth {
                hasSubmergedThisDive = true
            }
            // 표시 maxDepth는 라운딩된 raw가 현재 표시값 + 0.05m 이상일 때만 갱신
            // 한번 설정된 maxDepth는 다이빙 중 감소 불가
            let roundedMax = (maxDepthRaw * 10).rounded() / 10
            if roundedMax > maxDepth {
                maxDepth = roundedMax
            }

            // ── AI Analytics: 1Hz 샘플 수집 + Risk Index 업데이트 ──
            let maxLoading = DecoEngine.maxTissueLoading(tissuesPN2)

            let sample = DiveSample(
                timestamp: TimeInterval(diveSeconds),
                depth: depth,
                heartRate: liveHeartRate,
                temperature: temp,
                heading: heading,
                ascentRate: ascentRate,
                ndl: ndl,
                ceiling: ceiling,
                tissueLoad: maxLoading
            )
            sampleBuffer.append(sample)

            // 반복 다이빙 표면 휴식 시간 (시간 단위)
            let siHours: Double = {
                if let lastEnd = lastDiveEndTime {
                    return Date().timeIntervalSince(lastEnd) / 3600.0
                }
                return 24.0
            }()
            realTimeAnalyzer.setSurfaceInterval(hours: siHours)
            realTimeAnalyzer.tick(depth: depth, heartRate: liveHeartRate,
                                  ascentRate: ascentRate, temperature: temp)
            riskIndex = realTimeAnalyzer.riskIndex
            riskLevel = realTimeAnalyzer.riskLevel
            stressDetected = realTimeAnalyzer.stressDetected
            riskComponents = realTimeAnalyzer.components

            // Risk Index UI 안정화 (10초 이동평균 + 5포인트 임계값)
            // 매초 바뀌는 raw 값 대신 안정적인 값만 UI에 표시
            riskIndexHistory.append(riskIndex)
            if riskIndexHistory.count > 10 {
                riskIndexHistory.removeFirst()
            }
            let avgRisk = riskIndexHistory.reduce(0, +) / max(1, riskIndexHistory.count)
            if riskIndexHistory.count <= 1 {
                // 첫 값 → 즉시 반영
                displayedRiskIndex = avgRisk
            } else if abs(avgRisk - displayedRiskIndex) >= 5 {
                // 5 이상 차이 나야 업데이트 (R2↔R3 같은 미세 진동 완전 차단)
                displayedRiskIndex = avgRisk
            }

            // ── 주기적 조직 상태 저장 (10초마다) ──
            // v4.0.8 (audit fix S2): 30초 → 10초로 단축. 다이빙 중 크래시 시 손실되는 N2 데이터를
            // 1/3로 감소. UserDefaults는 OS가 disk write를 batch하므로 빈도 증가 영향 미미.
            // 재시작 시 off-gassing 시뮬레이션으로 정확한 복원 (line 5070+).
            if diveSeconds % 10 == 0 {
                persistDiveState()
            }

            // ── v2.0.1 (오너 결정 2026-09-13 자동 종료): 수면 자동 종료 — (A) 워터락 해제 / (B) 물 밖 2분 ──
            //   워터락이 켜진 수면에서는 END DIVE를 누를 수 없다. 판정은 ScubaSurfaceEndPolicy 단일 소스(순수 함수,
            //   표 테스트)이고, 여기서는 입력을 모아 결과를 적용할 뿐이다.
            //   · 해제 엣지는 OS 레벨(osWaterLockActive / vm.scubaUnlockEdgePending)에서만 온다.
            //   · 위치: 프리다이브 early return 뒤, 상태엔진 틱과 확인창 트리거 앞. 다이빙 중에는 여기까지 조기
            //     반환이 없다(Ready 블록의 return은 isReadyMode && !isDiving 안).
            //   · 센서 상실 hold·수중 재부팅 복구 대기는 isDiving == false라 여기 오지 않는다(정책도 먼저 거부).
            //   · 물 밖 증거는 틱마다 한 번 읽는다 — 정책·확인창 게이트·수면 감압 경보가 같은 값을 본다.
            //   · atLiveSurface: FSM surfacing + 0.6 m 미만 + 수심 라이브. 새 샘플 없이 신선도 시계가 다시 찍히는
            //     경우는 입수 전이거나 CM의 능동 .notSubmerged뿐이고, 입수 전에는 hasSubmergedThisDive가 거짓이다.
            //   · 종료 순간 알림은 .notification 1회 + 기존 요약·마무리 햅틱뿐 — 새 문구 없음.
            let surfaceExitEvidence = sensorManager.scubaSurfaceExitEvidence
            // v2.1 (2026-09-25, 오너 실기기 보고): 입수 이력이 없는 다이브(갑판 수동 시작)의 물 밖 증거 —
            //   그 다이브의 워터락 해제를 종료로 받는 유일한 근거(ScubaSurfaceExitEvidence.isPreEntryDry).
            let surfacePreEntryDryEvidence = sensorManager.scubaPreEntryDryEvidence
            let surfaceEndArmedBefore = vm.scubaUnlockArmedAt
            let surfaceEnd = ScubaSurfaceEndPolicy.decide(.init(
                now: Date(),
                isDiving: isDiving,
                isDiveEnding: isDiveEnding,
                hasSubmergedThisDive: hasSubmergedThisDive,
                sensorLostHoldActive: sessionController.sensorLostHoldActive,
                pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
                unlockEdgePending: vm.scubaUnlockEdgePending,
                osIsLocked: osWaterLockActive,
                unlockArmedAt: vm.scubaUnlockArmedAt,
                calcDepth: calcDepth,
                outOfWaterEvidence: surfaceExitEvidence,
                atLiveSurface: vm.stateEngine.phase == .surfacing
                    && calcDepth < DiveThresholds.surfaceConfirmDepth
                    && !sensorManager.isStale
                    && !sensorManager.isUnavailable,
                outOfWaterCreditSeconds: sensorManager.scubaOutOfWaterCreditSeconds,
                preEntryDryEvidence: surfacePreEntryDryEvidence,
                decoRequired: decoRequired))
            // 엣지는 이 틱에서 소비된다 — 거부된 엣지를 다음 틱으로 넘기지 않는다(물속 해제가 수면에서 발화 금지).
            vm.scubaUnlockEdgePending = false
            let unlockWindowClosedWithoutEnd = surfaceEndArmedBefore != nil
                && surfaceEnd.unlockArmedAt == nil
                && surfaceEnd.endReason == nil
            vm.scubaUnlockArmedAt = surfaceEnd.unlockArmedAt
            // v2.0.1 (출시 게이트 진단): 자동 종료 판정은 지금까지 addLog(메모리 500줄 + lastSessionJSON 120줄)에만
            //   남아 CSV로도 폰으로도 나가지 않았다 — 물 밖 2분, 짧은 물 튐, 감압 보류, 거부 사유를
            //   실기기에서 확인할 방법이 없었다. 간격 규칙은 DiveDebugLogger.surfaceEndInterval 단일 소스다:
            //   판정이 움직인 틱은 0 s(절대 버리지 않는다), 감압 보류·물 밖 대기는 10 s 하트비트,
            //   평상시는 기록 없음. `.deferredForDeco`는 수면 간격 내내 참이라 스로틀이 없으면
            //   1 Hz로 행 + fsync가 무한히 쌓인다(아래 같은 상태의 addLog가 30 s 스로틀인 이유와 같다).
            //   게이트가 먼저라 수집이 꺼져 있으면 Bool 한 번 읽고 끝난다(간격 계산도 하지 않는다).
            if DiveDebugLogger.shared.isLogging,
               let diagInterval = DiveDebugLogger.surfaceEndInterval(unlock: surfaceEnd.unlock, outOfWater: surfaceEnd.outOfWater, exitEvidence: surfaceExitEvidence) {
                DiveDebugLogger.shared.event("surface_end", minInterval: diagInterval,
                                             diagSurfaceEndFields(surfaceEnd, evidence: surfaceExitEvidence))
            }
            if let surfaceEndReason = surfaceEnd.endReason {
                addLog("🏁 Surface auto-end — \(surfaceEndReason.rawValue) (calc \(String(format: "%.2f", calcDepth))m, out-of-water \(Int(sensorManager.scubaOutOfWaterCreditSeconds))s)")
                vm.diveEndPromptSource = nil
                isHoldingEndDive = false
                playHaptic(.notification)
                endDive(reason: surfaceEndReason)
                return  // 종료 후 이번 tick 나머지 로직 스킵
            }
            // 무장 창이 종료 없이 닫혔는데(만료·재하강·재잠금) 그동안 DidBegin 재잠금을 건너뛰었고 지금 물속이면,
            //   건너뛴 재잠금을 여기서 복원한다 — 수중 터치 차단 안전망(아래 확인창 해제 경로의 재잠금과 같은 형태).
            if unlockWindowClosedWithoutEnd {
                if vm.scubaReLockSuppressedDuringUnlockWindow,
                   vm.waterContactEvidence == .submerged,
                   !sessionController.isWaterLockActive {
                    sessionController.engageWaterLockOnly()
                    addLog("🔒 Water lock re-engaged (unlock window closed while submerged)")
                }
                vm.scubaReLockSuppressedDuringUnlockWindow = false
            }
            // 거부·무장·감압 보류는 로그만(진동 없음 — 오너 기본값). 감압 보류는 30 s에 한 번.
            switch surfaceEnd.unlock {
            case .armed:
                addLog("🔓 Water Lock released without surface evidence — waiting \(Int(ScubaSurfaceEndPolicy.unlockArmWindow))s for exit evidence")
            case .refused(let refusal):
                addLog("🔓 Water Lock release did not end dive — refused: \(refusal)")
            case .none, .end:
                break
            }
            if surfaceEnd.outOfWater == .deferredForDeco,
               Date().timeIntervalSince(vm.lastScubaSurfaceEndLogAt) >= 30 {
                vm.lastScubaSurfaceEndLogAt = Date()
                addLog("⏸️ Out of water ≥ 2 min but deco obligation remains — auto-end deferred")
            }

            // ── 스쿠버 수면 도달 시 다이빙 종료 확인 (SessionController surfacing 상태 연동) ──
            // 핵심 조건: hasSubmergedThisDive — 이번 세션에서 실제 입수(1.2m+) 이력 필수
            //   false(입수 전 수면 대기) → 종료 팝업 절대 표시 안 함
            //   true(다이빙 후 수면 복귀) → 90초 경과 시 확인 프롬프트 표시
            //
            // v4.0 (Apr 27): STUCK-SHALLOW도 트리거 — diving 상태에서 depth 필터가
            //   stuck (2.4m 등)이라 surfacing 진입 못 해도, 사용자가 수동으로 종료할 수 있어야 함.
            //   조건: phase=.diving AND depth<3m AND |velocity|<0.1 for 60s+.
            //
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): 이 두 확인창은 이제 **CM 증거가 없을 때의 대체 경로**다
            //   (동작·피트니스 권한 거부, CM 무응답, 마지막 수중 수심 > 1.2 m). 물 밖 증거가 있고 calcDepth가
            //   1.2 m 이내면 위 정책이 끝내므로 띄우지 않는다 — 벽에서 손목이 들락날락할 때마다 60초 카운트다운과
            //   진동이 반복되던 현장 결함. 증거가 있어도 수심이 1.2 m 위에 고착돼 있으면 stuck-shallow 창은 그대로
            //   떠야 한다 — 엔진의 150 s 강제 종료보다 보이는 카운트다운이 앞선다는 보장(아래 C2 주석).
            let surfaceEndPolicyOwnsEnd = surfaceExitEvidence && calcDepth <= DiveThresholds.reDescentDepth
            if isDiving && !showDiveEndConfirmation && !diveEndConfirmed && hasSubmergedThisDive && !surfaceEndPolicyOwnsEnd {
                let normalSurfacing = vm.stateEngine.phase == .surfacing &&
                    vm.stateEngine.surfacingSeconds >= DiveThresholds.scubaEndConfirmSurfacingSec
                // v4.1 (SAFETY-CRITICAL): 감압 의무/안전 정지 진행 중에는 STUCK-SHALLOW 종료 프롬프트 금지.
                // 이 프롬프트는 60초 무응답 시 confirmEndDive()→endDive()로 자동 종료되므로,
                // 3~5m 안전/감압 정지에서 가만히 있는 다이버를 의무 도중 종료시킬 수 있음. FSM 가드와 짝을 이룸.
                // v4.1.1 (regression fix): safetyStop은 실제 정지 수심(>=3.0m)에서만 블로킹 — stuck-shallow에서
                //   동결된 안전정지가 종료 프롬프트를 영구 억제하는 것 방지(FSM 가드와 일관). decoRequired는 자가해제.
                //   하한은 엔진이 정한다 — 감압 정지에서 이어지는 정지는 1.5 m부터 센다(FSM과 같은 값).
                let obligationPending = decoRequired
                    || (safetyStopRequired && !safetyStopCompleted && calcDepth >= alarmEngine.safetyStopObligationFloor)
                // v1.1.5 (2026-07, 외부 리뷰 C2): 순간 속도 조건(|depthRate|<0.05) 제거 — 엔진 카운터(≥60)가
                //   단일 권위. 기존엔 |v|가 0.05~0.10에 머무는 동안 엔진 카운터(60s 후 히스테리시스 게이트 0.10)만
                //   전진해, 트리거가 카운터 90~149에서 늦게 발화하면 60초 카운트다운이 도중에 엔진 강제종료
                //   (stuckShallowTimeoutSec 150)에 잘렸다. 카운터만 조건으로 쓰면 창이 정확히 60에 떠서
                //   만료(120) < 강제종료(150)가 항상 성립 — '보이는 카운트다운 선행' 보장이 실제가 된다.
                //   의무가 방금 풀린 틱에는 열지 않는다 — FSM이 이 틱 뒤에서 그 엣지의 카운터를 지운다.
                let stuckShallowDiving = DiveStateEngine.stuckShallowPromptOpens(
                    phaseIsDiving: vm.stateEngine.phase == .diving,
                    depth: calcDepth,
                    stuckSeconds: vm.stateEngine.stuckShallowDivingSecondsForUI,
                    obligationPending: obligationPending,
                    obligationPendingAtLastTick: vm.stateEngine.stuckObligationPendingAtLastTick)

                if normalSurfacing {
                    triggerDiveEndConfirmation(source: .surfacing, detail: "\(vm.stateEngine.surfacingSeconds)s")
                } else if stuckShallowDiving {
                    triggerDiveEndConfirmation(source: .stuckShallow, detail: "\(String(format: "%.1f", calcDepth))m")
                }
            }

            // v1.1.5 (2026-07, 외부 리뷰 P1): surfacing + 감압 의무 잔존 동안 '지속' 경보 — AlarmEngine은
            //   surfacing 진입 시 clearAll(수면 스팸 억제, 설계 불변)하므로 뷰 레벨에서 10초 주기로
            //   강한 햅틱 + 위험 칩을 반복한다. 의무 해소(off-gassing) 또는 다이브 종료 시 자연 중단.
            //   전환 엣지 1회성(위 t.to == .surfacing 블록)이 cadence 기준점을 세팅한다.
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): **물 밖 증거에서도** 반복한다. (A)는 감압 의무 중 거부,
            //   (B)는 보류이므로 다이브는 수면에서 계속된다. 그런데 calcDepth가 0.6~1.2 m에 고착되면 FSM은 .diving에
            //   머물고(DepthFilter가 다이브 모드에서 위쪽 오프셋을 막는다), AlarmEngine은 1.0 m 미만에서 경보를
            //   모두 지운다 — 그 상태에서는 반복 경보가 하나도 없었다.
            if (vm.stateEngine.phase == .surfacing || surfaceExitEvidence) && decoRequired {
                // v2.0.1 (감사 P1): 요약의 DECO 판정을 여기서 래치한다. endDive 시점의 순간
                //   decoRequired는 수면 off-gassing으로 이미 꺼져 있을 수 있어(24 m +2분 ≈ 24 s),
                //   감압을 생략하고 올라온 다이브가 초록 'OK'로 요약됐다.
                if !vm.surfacedWithDecoObligation {
                    vm.surfacedWithDecoObligation = true
                    DiveSessionStore.surfacedWithDecoObligation = true
                }
                if Date().timeIntervalSince(lastSurfaceDecoAlertAt) >= 10 {
                    lastSurfaceDecoAlertAt = Date()
                    playHaptic(.failure)
                    showV5AuxAlarm("label.deco_violation".localized, kind: .danger)
                }
            }

            // 확인 다이얼로그 카운트다운
            if showDiveEndConfirmation {
                // 확인 화면 자동 해제 조건 — 출처별 (종료보다 우선 체크):
                // v1.1.5 (2026-07, 외부 리뷰): stuck-shallow 출처 창은 '엔진 카운터 리셋 관측'이 해제 조건.
                //   기존 통합 조건(재하강 currentCalc>1.2m)은 stuck-shallow 트리거 수심대(1.2~5m)에서
                //   창을 같은 tick에 즉시 닫아 — 창이 렌더도 못 되고 1Hz 재트리거 햅틱 스팸만 남긴 채 —
                //   엔진 강제종료(stuckShallowTimeoutSec)가 어떤 가시적 경고도 없이 발화하게 만들었다.
                //   엔진 카운터는 수심≥5m 이탈·|v|≥게이트 움직임·의무 발생 시 0으로 리셋되므로(정지 상태의
                //   실제 해소 증거) 그 관측을 해제 조건으로 쓴다 — 다이버가 햅틱에 반응해 핀킥 수준으로
                //   움직이면(카운터 60 이후 게이트는 히스테리시스 0.10 m/s — 미세 드리프트로는 안 닫힘) 창이
                //   자동으로 닫히고 다이빙이 계속된다(터치/Crown 불필요). phase==.diving 가드는 엔진
                //   강제종료 tick(카운터가 0으로 리셋되며 postDive 전이)을 '재개'로 오인하지 않기 위함.
                // P1 재검증: 해제 판정은 DiveEndPromptLogic.shouldDismiss 단일 소스(테스트됨).
                //   v2.0.1 (오너 결정 2026-09-13 자동 종료): waterExit 창은 삭제됐다 — 출수는 ScubaSurfaceEndPolicy가
                //   판정하고, 열려 있던 창은 (A)/(B) 종료 시 endDive가 닫는다.
                let confirmationDismissed = vm.diveEndPromptSource.map { source in
                    DiveEndPromptLogic.shouldDismiss(
                        source: source,
                        currentDepth: currentCalc,
                        reDescentDepth: DiveThresholds.reDescentDepth,
                        waterEvidence: vm.waterContactEvidence,
                        stuckCounterResolved: vm.stateEngine.phase == .diving
                            && vm.stateEngine.stuckShallowDivingSecondsForUI == 0
                    )
                } ?? (currentCalc > DiveThresholds.reDescentDepth)
                if confirmationDismissed {
                    showDiveEndConfirmation = false
                    diveEndConfirmed = false  // 리셋 → 다음 정지/수면에서 다시 확인 가능
                    vm.diveEndPromptSource = nil
                    addLog("🔄 Dive resumed — confirmation dismissed")
                    // v1.1.5 (2026-07): 확인 창 동안 submersion 재잠금을 보류하므로(WaterSubmersionDidBegin 가드),
                    //   다이브 재개가 확정되는 이 지점에서 워터락을 재무장해 수중 터치 차단 안전망을 복원한다.
                    //   손목이 물에서 안 나왔으면 submersion 전이 이벤트가 다시 안 오므로 여기가 유일한 재무장 지점.
                    if !sessionController.isWaterLockActive {
                        sessionController.engageWaterLockOnly()
                        addLog("🔒 Water lock re-engaged (dive resumed from end-confirmation)")
                    }
                } else if let src = vm.diveEndPromptSource, !DiveEndPromptLogic.countdownRuns(source: src) {
                    // P1-1/조건 2: 수동으로 연 확인 창은 60초 무응답 자동 종료 없음 —
                    //   카운트다운을 진행하지 않는다(명시적 hold 확인·'계속 다이빙'만 유효).
                    //   v2.0.1 (오너 결정 2026-09-13 자동 종료): '출수 승격'은 삭제됐다(.waterExit 제거).
                } else {
                    diveEndConfirmCountdown -= 1
                    if diveEndConfirmCountdown <= 0 {
                        // v1.1.5 (2026-07, 오너 결정 "독립적 출수 증거 없이는 자동 종료 금지" — 3-상태 개정):
                        //   stuck-shallow 출처 창의 무응답 만료 자동 종료는 오직 .confirmedExited(DidEnd
                        //   실관측)에서만. .submerged는 물론 .unknown(권한 거부/미지원/이벤트 누락 — 증거
                        //   '부재')도 종료 근거가 아니므로 '계속 다이빙' 처리(창 닫기 + 엔진 카운터 리셋 →
                        //   정지 지속 시 ~60초 후 재발화 = 주기 리마인더). 워터락 재무장으로 안전망 복원.
                        //   일반(수면 출수/surfacing) 창의 만료 자동 종료는 기존 동작 유지.
                        if vm.diveEndPromptSource == .stuckShallow && vm.waterContactEvidence != .confirmedExited {
                            showDiveEndConfirmation = false
                            diveEndConfirmed = false
                            vm.diveEndPromptSource = nil
                            vm.stateEngine.resetStuckShallowCounter()
                            addLog("💧 Stuck-shallow prompt expired but water contact active — continuing dive (no exit evidence)")
                            if !sessionController.isWaterLockActive {
                                sessionController.engageWaterLockOnly()
                                addLog("🔒 Water lock re-engaged (stuck prompt expired, dive continues)")
                            }
                        } else {
                            // P1 재검증: 만료는 countdownExpired로 기록 — 사용자 confirmed 아님.
                            resolveEndPrompt(.countdownExpired)
                            return  // 종료 후 이번 tick 나머지 로직 스킵
                        }
                    }
                }
            }

            // 자동 종료는 DiveSessionController가 처리 (surfacing 3분 → onDiveEnd 콜백)
            // 프리다이빙 자동 종료도 SessionController가 처리
        }
        
        // 수면 휴식 시간 계산
        if !isDiving, let lastEnd = lastDiveEndTime {
            surfaceIntervalSeconds = Int(Date().timeIntervalSince(lastEnd))
        } else if isDiving {
            surfaceIntervalSeconds = 0
        }
        
        // 수심 제한 경고 (40m)
        if depth >= maxDepthLimit {
            if !depthLimitWarning {
                depthLimitWarning = true
                addLog("🔴 DEPTH LIMIT! Max \(Int(maxDepthLimit))M", haptic: .failure)
                showV5AuxAlarm("alarm.chip.depth_limit".localized, kind: .danger)
            }
        } else if depth < maxDepthLimit - 5.0 {
            depthLimitWarning = false
        }

        // ── DiveStateEngine 1Hz tick — 자동 phase 전이 ──
        // idle/armed → diving: DiveThresholds entry profile
        // diving → surfacing: DiveThresholds surface profile
        // surfacing → postDive: DiveThresholds auto-end profile
        // v2.6: sensorManager.depthRate 사용 — fusionPipeline.update()가 미호출이라 velocity=0 고정 버그 수정
        // sensorManager.depthRate는 10Hz DepthFilter에서 실시간 계산되므로 신뢰성 높음
        let stateInput = StateEngineInput(
            depth: calcDepth,
            velocity: sensorManager.depthRate,
            decoRequired: decoRequired,
            safetyStopActive: safetyStopRequired && !safetyStopCompleted,
            isDebugMode: sensorManager.debugModeActive,
            isSensorUnavailable: sensorManager.isUnavailable,
            waterContactEvidence: vm.waterContactEvidence,   // v1.1.5: stuck-shallow 강제종료의 출수 증거(3-상태)
            safetyStopObligationFloor: alarmEngine.safetyStopObligationFloor
        )
        let stateOutput = vm.stateEngine.tick(stateInput)

        // Process phase transitions
        // v1.1.4 (2026-07, 안전 리뷰 WARNING-1): 센서 상실 hold 중에는 FSM 전이 처리를 건너뛴다. hold 중엔
        //   isDiving=false·pendingUnderwaterRecovery=false라, 센서 사멸로 calcDepth가 ~0로 흘러 FSM이 postDive로
        //   드리프트하면 handlePhaseTransition이 "postDive"를 영속하고 executeWaterlockCommand(.disable)이 워터락
        //   플래그를 지워, 이후 재부팅-복구가 '수중 추정' hold로 재진입하지 못하게 깨진다. hold가 세션 상태의
        //   소유자이므로 전이로 인한 persistence/워터락 변경을 차단한다(종료는 finalizeSensorLostHold만 담당).
        if let t = stateOutput.transition, !sessionController.sensorLostHoldActive {
            // v1.2 (2026-06 P0): HK OFF 스쿠버 자동 입수(idle/armed→diving)는 어떤 부작용도 생기기 전에 차단한다.
            //   왜 여기(handlePhaseTransition/executeWaterlockCommand 이전)인가:
            //   handlePhaseTransition(.→.diving)은 state="diving"+startTime을 영속하고, executeWaterlockCommand(.enable)은
            //   WKInterfaceDevice 시스템 워터락을 물리적으로 건다(.enable). 일단 걸리면 해제 API가 없고(크라운만 가능),
            //   clearWaterLockFlag()는 '플래그'만 지워 사용자가 워터락에 갇힌다. 따라서 영속/워터락이 발생하기 전에
            //   engine만 reset()하고 즉시 반환해 FSM·isDiving·persistence를 idle로 유지한다.
            //   (다이브 시작 안 함 = 조기종료 아님, 조직 로딩 없음; 토스트+영구 힌트로 HK 켜도록 안내).
            //   진행 중 다이브는 !isDiving 가드로 불간섭. 프리다이브는 scubaHealthKitMissing이 .scuba 한정이라 불간섭.
            if t.to == DivePhaseV2.diving && !isDiving && scubaHealthKitMissing {
                vm.stateEngine.reset()
                // v1.2 (2026-06 P3): 알림 쿨다운 — FSM이 ~3s마다 재진입 시도하므로 매번 .failure 햅틱이
                //   수중에서 반복돼 거슬림. engine reset은 항상 수행하되 햅틱+토스트는 10s에 1회만
                //   (영구 사전 힌트 배너가 요구사항은 상시 전달). depthLimitWarning 래치와 동일 패턴.
                if Date().timeIntervalSince(lastHKBlockNoticeAt) > 10 {
                    lastHKBlockNoticeAt = Date()
                    addLog("🚫 HealthKit OFF — FSM auto dive-entry blocked before waterlock/persistence, engine reset to idle", haptic: .failure)
                    showBlockToast(healthKitRequiredScubaToast)
                }
                return
            }
            sessionController.handlePhaseTransition(from: t.from, to: t.to)
            sessionController.executeWaterlockCommand(stateOutput.waterlockCommand)

            if t.to == DivePhaseV2.diving && !isDiving {
                // ── DiveStateEngine triggered dive entry ──
                // v1.2 (2026-06 P0): HK OFF 스쿠버 자동 입수 차단은 위 L4510 직후로 이동(워터락/영속 발생 전 가로채기).
                //   이 블록에 도달했다는 것은 scubaHealthKitMissing==false 임이 보장된다(여기선 정상 입수만 처리).
                // Clear Ready Mode if active
                if isReadyMode {
                    isReadyMode = false
                    readyModeStartTime = nil
                    readyModeElapsedSeconds = 0
                    readyModeDepthSustainSeconds = 0
                }
                // v1.1.x: 지연 finalize flush는 performDiveStartInitialization 최상단(단일 choke point)에서 수행.
                performDiveStartInitialization()
                addLog("🤿 DiveStateEngine → diving (from \(t.from.rawValue))")
            } else if t.to == DivePhaseV2.postDive && isDiving {
                // ── DiveStateEngine auto-end — reason을 엔진에서 읽어서 정확히 전달 ──
                let reason: DiveEndReason
                switch vm.stateEngine.lastPostDiveReason {
                case .surfaceTimeout, .surfaceOverride:
                    reason = .surfaceTimeout
                case .sensorLoss:
                    reason = .sensorLoss
                case .forceEnd:
                    reason = .forceEnd
                case .stuckShallow:
                    // v1.1.4 (2026-07, 안전 리뷰 P2): STUCK-SHALLOW 페일세이프 종료를 정상 수면 종료와
                    //   구분해 기록(사고/디버그 로그에서 '센서 고착 종료' 식별 가능).
                    reason = .stuckShallow
                case .unknown:
                    reason = .surfaceTimeout
                }
                endDive(reason: reason)
                return  // endDive handles the rest
            }

            // ── Surfacing 전환 시 안전정지 완료 배너 강제 제거 ──
            if t.to == .surfacing {
                if showSafetyStopCompleteBanner {
                    alarmEngine.clearSafetyStopCompleteBanner()
                    showSafetyStopCompleteBanner = false
                    showSafetyStopOverlay = false
                }

                // v1.1.5 (2026-07, 외부 리뷰): 감압 의무가 남은 채 수면 도달 = 감압 생략 위반 순간.
                //   AlarmEngine은 surfacing에서 배너/반복 햅틱을 전부 소거하므로(수면 스팸 억제 — 의도된
                //   설계 유지), 이 전환 엣지에서 강한 햅틱 + 위험 칩을 발화하고, 이후 tick의 10초 주기
                //   반복(surfacing+의무 지속 동안)이 안전 채널을 유지한다. 종료 확인창에도 위반 행 표시.
                if decoRequired {
                    addLog("🟥 DECO OBLIGATION REMAINING AT SURFACE — omitted deco", haptic: .failure)
                    showV5AuxAlarm("label.deco_violation".localized, kind: .danger)
                    lastSurfaceDecoAlertAt = Date()   // 반복 cadence 기준점(전환 엣지에서 방금 발화)
                }
            }
        }

        // ── Surface Dead Zone (depth < 0.3m) ──
        // 수면 상태에서 ascentRate/velocity 노이즈 완전 차단
        if depth < 0.3 && !isDiving {
            ascentRate = 0
            ascentRateRaw = 0
        }

        // ── DiveCoreEngine tick (상승속도 + AlarmEngine + StateMachine 통합) ──
        // ━━━ SENSOR 상태 평가: isDiving 상태에서만 stale/unavailable 판정 ━━━
        // 물 밖(idle/ended)에서는 센서 미수신이 정상 → .normal 고정
        // surfacing에서는 lost 경고 차단 (delayed만 허용)
        // v1.1.7 (2026-09 특성화): 판정을 DiveTickPlanner.sensorStatus로 위임(DiveTickPlannerTests가 고정).
        //   우선순위와 surfacing 완화 규칙이 바뀌면 테스트가 잡는다 — 종전에는 잡을 방법이 없었다.
        let sensorStat = DiveTickPlanner.sensorStatus(
            isDiving: isDiving,
            isUsingRealSensors: sensorManager.isUsingRealSensors,
            isUnavailable: sensorManager.isUnavailable,
            isStale: sensorManager.isStale,
            isSurfacing: vm.stateEngine.phase == .surfacing,
            // v2.0.1 (감사 P2): S3′ 완화는 **최근** 출수에만. 리셋 없는 래치를 그대로 쓰면 1차 다이브의
            //   출수가 2차 다이브의 진짜 센서 상실을 caution으로 강등시킨다(CM이 침묵하면 갱신도 없다).
            waterExitConfirmed: vm.waterContactEvidence == .confirmedExited && vm.waterContactEvidenceIsFresh())

        // 수심을 잃은 누적 시간 — 오너 결정 2026-10-09: 60 s에 닿으면 이 다이브의 NDL·TTS는 끝까지 '--'(DecoReadingsValidity).
        //   SENSOR LOST와 같은 판정(sensorStat == .unavailable)이고 멈춘 수심이 물속(> 1.2 m)일 때만 센다. 표시만 바꾼다 —
        //   엔진 입력·조직 적산·알람은 아래 그대로다.
        if isDiving {
            let countsAsLoss = DecoReadingsValidity.countsAsDepthLoss(sensorUnavailable: sensorStat == .unavailable, depthMeters: calcDepth)
            let loss = DecoReadingsValidity.advanced(.init(cumulative: vm.depthLossSecondsThisDive, episode: vm.depthLossEpisodeSecondsThisDive),
                                                     tickSeconds: tickGap, counts: countsAsLoss)
            vm.depthLossSecondsThisDive = loss.cumulative
            vm.depthLossEpisodeSecondsThisDive = loss.episode
            latchDecoReadingsIfDepthLossIsLong()
        }

        // v2.2 (lane B): 산소 노출(CNS%·OTU) 적산 구간 — 가스 적분과 같은 diveSeconds 델타(갭 보정과 자동 정합).
        //   갭 보정 틱은 조직·가스와 같은 보수 수심을 ppO₂ 하한으로 넘긴다. ppO₂ 자체는 코어 엔진이 알람과 같은 값으로 만든다.
        let o2ExposureSeconds = OxygenExposureTick.seconds(isDiving: isDiving, diveSeconds: diveSeconds,
                                                           lastIntegratedDiveSeconds: vm.lastO2ExposureDiveSeconds)
        let o2ExposureFloorDepth = OxygenExposureTick.floorDepth(didCompensateGap: didCompensateGap,
                                                                 gapLoadDepth: pendingLoadDepthMax)
        let coreInput = CoreEngineInput(
            depth: depth,
            calcDepth: calcDepth,
            elapsedSeconds: max(0.5, tickGap),  // MED: 상승속도 정규화(코얼레싱 보정)
            bypassSnapDepth: vm.bypassSnapDepth,  // v4.0.8 (S1): ceiling 알람 전용
            isDiving: isDiving,
            maxDepth: maxDepth,
            diveSeconds: diveSeconds,
            tissuesPN2: tissuesPN2,
            gfLow: gfLow,
            gfHigh: gfHigh,
            tankO2Percent: loadTankConfig().oxygenPercent,
            ppO2DiveLimit: settingsManager.settings.ppO2Dive,
            ppO2DecoLimit: settingsManager.settings.ppO2Deco,  // v4.0.8 (A3): deco 단계용
            sensorStatus: sensorStat,
            predictedNDL3min: predictedNDL3min,
            displayedNDL: displayedNDL,
            decoRequired: decoRequired,
            ceiling: ceiling,
            phase: vm.stateEngine.phase,
            ndlEarlyWarningMinutes: settingsManager.settings.decoTimeRemaining,  // v1.1.4: 죽은 설정 배선(미드다이브 불변)
            oxygenExposure: vm.oxygenExposure,              // v2.2 (lane B): 호출부 소유 — 아래에서 되돌려받는다
            oxygenExposureSeconds: o2ExposureSeconds,
            oxygenExposureFloorDepth: o2ExposureFloorDepth,
            cnsCautionAlertEnabled: settingsManager.settings.cnsCautionAlertEnabled,  // v2.2 (cns 레인): 80 % 햅틱만(미드다이브 불변)
            sparseDepthRateMps: sensorManager.sparseDepthRateMps,   // HK가 수심이면 HK 측정끼리 잰 속도, HK → CM 전환 3 s도 HK 기준 속도(CoreMotion이 수심이면 nil = 틱 차분)
            ascentRateUnknown: sensorManager.ascentRateUnknown,     // 새 측정이 한동안 오지 않아 속도를 모른다(표시 '--', 물속에서만)
            sparsePairRateMps: sensorManager.sparsePairRateMps,     // 켜진 상승 경고·치명을 다음 측정이 반증할 때까지 유지하는 데만
            depthDeliveryAge: sensorManager.timeSinceLastDepthDelivery  // SENSOR DELAY 에피소드 판정(배달 나이)
        )
        let coreOutput = coreEngine.tick(input: coreInput)

        // 코어 엔진 출력 → @State 반영
        ascentRate = coreOutput.ascentRate
        ascentRateRaw = coreOutput.ascentRateRaw
        lastDepth = coreEngine.lastDepth

        // v2.2 (lane B): 산소 노출 왕복 — 적산한 diveSeconds까지 워터마크를 옮긴다. 다이브 밖에서는 적산 0초라 값이 그대로다.
        if isDiving {
            vm.oxygenExposure = coreOutput.oxygenExposure
            vm.lastO2ExposureDiveSeconds = diveSeconds
        }

        ascentOK = true

        // AlarmEngine 출력 반영
        let prevSafetyStopCompleted = safetyStopCompleted
        do {
            alarmBanner = coreOutput.alarmBanner
            alarmEngineActiveAlarms = coreOutput.activeAlarms

            // 안전정지: AlarmEngine이 Single Source of Truth
            safetyStopRequired = coreOutput.safetyStopRequired
            safetyStopCompleted = coreOutput.safetyStopCompleted
            safetyStopSeconds = coreOutput.safetyStopSeconds
            // 정지 수심도 엔진의 것 — 감압 정지에서 이어진 정지는 5 m가 아니라 그 정지 수심을 말한다.
            if safetyStopDepth != alarmEngine.safetyStop.nominalDepth { safetyStopDepth = alarmEngine.safetyStop.nominalDepth }
            showSafetyStopOverlay = coreOutput.showSafetyStopOverlay
            showSafetyStopCompleteBanner = coreOutput.showSafetyStopCompleteBanner

            // 햅틱 이벤트 처리
            for event in coreOutput.hapticEvents {
                switch event.pattern {
                case .single:
                    playHaptic(.notification)
                case .double:
                    // v3.4: "double"은 실제로 2회 재생 — 0.2초 간격으로 쿵쿵
                    playHaptic(.notification)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        #if os(watchOS)
                        WKInterfaceDevice.current().play(.notification)
                        #endif
                    }
                case .repeated, .criticalOnce:
                    // v1.2 (2026-06 실사용 잔여): critical 반복 알람 — 두꺼운 슈트/워터락에서
                    //   3초당 단발 진동은 감쇠로 못 느낄 수 있어 0.25s 간격 3연타로 강화
                    //   (playCriticalBatteryHaptic 시퀀스 스타일, 햅틱 계층만 변경).
                    // v2.2 (lane B 리뷰): `.criticalOnce`(CNS 100 %)도 같은 버스트다 — 80 %의 `.double`과 손목에서 구분된다.
                    //   주기는 AlarmEngine이 정한다 — v2.2 cns 레인: 최초 진입 즉시 + 100 % 이상인 동안 5분마다(3초 반복 블록은
                    //   `.repeated`에만 걸린다). 재생은 여기서 같다.
                    playHaptic(.failure)
                    #if os(watchOS)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        WKInterfaceDevice.current().play(.failure)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        WKInterfaceDevice.current().play(.failure)
                    }
                    #endif
                case .strong:
                    playHaptic(.success)
                }
            }
        }

        // ── 안전정지 완료 감지: false→true 전환 시 로그 + 3초 배너 ──
        // CoreEngineOutput 동기화 후 edge detection (이전 값과 비교)
        if safetyStopCompleted && !prevSafetyStopCompleted && isDiving {
            addLog("✅ Safety Stop Complete!")
            // 3초 후 완료 배너 해제
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [self] in
                alarmEngine.clearSafetyStopCompleteBanner()
                showSafetyStopCompleteBanner = false
                showSafetyStopOverlay = false
            }
        }

        // v2.1 (2026-09-22, 전체 점검): V5에는 미완료 타일 배너를 그리지 않는다(상단 오버레이 스택 참조) — 대신 배너 플래그의
        //   **상승 엣지**에서 한 번 알람 원인 칩(aux, 주황)을 띄운다. 햅틱은 AlarmEngine이 같은 틱에 이미 냈다.
        //   칩은 isDiving 동안만 그려진다(AlarmCauseChipPolicy) — FSM이 diving → surfacing으로 넘어간 이 순간은 아직 다이브 중이다.
        let safetyStopIncompleteNow = alarmEngine.safetyStop.showIncompleteBanner
        if SafetyStopIncompleteCue.firesV5Chip(bannerNow: safetyStopIncompleteNow,
                                               bannerBefore: safetyStopIncompleteCueSeen,
                                               useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout) {
            showV5AuxAlarm(SafetyStopIncompleteCue.v5ChipCode, kind: .warn)
        }
        safetyStopIncompleteCueSeen = safetyStopIncompleteNow

        // v4.0.8 (audit fix U5): 안전정지 미완료 배너 — 5초 후 자동 해제.
        if alarmEngine.safetyStop.showIncompleteBanner {
            addLog("⚠️ Safety Stop Incomplete")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [self] in
                alarmEngine.clearSafetyStopIncompleteBanner()
            }
        }

        // v2.0: StateMachine 전이 로그는 DiveCoordinator 경유로 이관
        // (DiveStateMachine은 deprecated — DiveStateEngine이 전이 관리)

        // ── DiveDisplayData 동기 스냅샷 빌드 (매 tick, 모든 모드) ──
        // 감압 계산은 비동기 actor에서 수행되므로, 기본 데이터(수심/최대수심/심박 등)는
        // 여기서 동기적으로 빌드해야 UI가 즉시 반영됨.
        // 스쿠버 모드에서는 applyDecoResult()에서 NDL/조직 로딩 등 감압 데이터로 재갱신됨.
        displayData = DiveDisplayData(
            depth: depth,
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            ascentRate: ascentRate,
            ndl: displayedNDL,
            heartRate: liveHeartRate,
            diveSeconds: diveSeconds,
            tempDisplay: tempDisplay,
            safetyStopSeconds: safetyStopSeconds,
            safetyStopRequired: safetyStopRequired,
            safetyStopCompleted: safetyStopCompleted,
            isDiving: isDiving,
            tissueLoad: DecoEngine.maxTissueLoading(tissuesPN2),
            gfLow: gfLow,
            gfHigh: gfHigh,
            depthUnit: settingsManager.settings.depthUnit,
            temperatureUnit: settingsManager.settings.temperatureUnit
        )

        // ── v2.0 PresentationThrottle 갱신 ──
        // Phase min-hold, NDL snap, ceiling deadband, ascent rate EMA, depth format 등
        // 모든 프레젠테이션 안정화 로직을 PresentationThrottle에서 중앙 처리
        vm.coordinator.isWaterlockActive = sessionController.isWaterLockActive
        vm.presentation.update(
            displayDepth: depth,
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            ascentRate: ascentRate * 60.0,  // m/s → m/min
            ndl: displayedNDL,
            ceiling: ceiling,
            decoRequired: decoRequired,
            diveSeconds: diveSeconds,
            temperature: tempDisplay,
            heartRate: liveHeartRate,
            safetyStopSeconds: safetyStopSeconds,
            safetyStopRequired: safetyStopRequired,
            safetyStopCompleted: safetyStopCompleted,
            showSafetyStopOverlay: showSafetyStopOverlay,
            phase: vm.stateEngine.phase,
            ppo2: coreOutput.ppo2,
            sensorFreshness: sensorManager.sensorFreshness,
            alarmBanner: coreOutput.alarmBanner,
            activeAlarms: coreOutput.activeAlarms,
            isWaterlockReleaseSafe: stateOutput.isWaterlockReleaseSafe,
            isWaterlockActive: sessionController.isWaterLockActive,
            ascentRateIsMeasuredPair: coreOutput.ascentRateIsMeasuredPair,
            ascentRateUnknown: coreOutput.ascentRateUnknown
        )

        // v2.0.1 (출시 게이트 진단): 진단 CSV의 phase/safetyStopPhase/sessionState 칸을 채운다.
        //   10 Hz 라이터(DiveSensorManager)는 FSM을 모른다 — 헤더가 '기록한다'고 적어 둔 세 칸이
        //   지금까지 모든 다이브의 모든 행에서 비어 있었다. presentation.update 뒤에 두어 같은 틱의
        //   상태가 전부 확정된 값을 싣는다. 이 자리는 함수 레벨이라 hold·복구 대기·Ready 틱도 지나간다
        //   (조기 반환하는 틱은 한 틱 낡은 문맥이 남는다 — DiveDebugLogger 헤더 주석의 한계 항목).
        //   수집이 꺼져 있으면 Bool 한 번 읽고 끝난다(필드 계산도 하지 않는다).
        if DiveDebugLogger.shared.isLogging {
            DiveDebugLogger.shared.setContext(diagCsvContext())
        }

        // Decompression model update (SCUBA)
        // 탱크 설정에서 O2 비율 → N2 비율 계산 (나이트록스 지원)
        // v1.1.5 (2026-07, 외부 리뷰 확정 P1): 수면(비다이빙) 구간은 탱크가 아니라 '공기'를 호흡한다 —
        //   기존엔 수면 오프가싱에도 나이트록스 fN2(EAN32=0.68)를 적용해 공기(0.79)보다 빠르게 탈기
        //   → 반복 다이빙 시작 조직 과소평가 → 2번째 다이브 NDL 과대(비보수)였고, 앱 재실행 복구 경로
        //   (hydrateTissuesAtSurface, fN2Surface=0.7808 공기)와도 불일치했다. 다이빙 중에만 탱크 fN2,
        //   수면에서는 공기 0.79로 고정(0.79 > 0.7808이라 복구 경로보다 미세하게 더 보수 — 안전 방향).
        //   프리다이브 경로는 이미 공기 0.79(별도 tick).
        //   v2.0 (2026-09, 전체 감사): 갭 보상 경로에 대한 종전 단정("isDiving 전용(탱크 호흡)이라 불변")은
        //   틀렸다 — isDiving은 수면 surfacing 구간에서도 참이다. 갭 경로도 같은 게이트를 적용했다
        //   (gapAtSurfaceForGas, 판정 기준은 갭 구간의 보수적 최대 수심).
        let tankO2Percent = Double(loadTankConfig().oxygenPercent)
        // v1.1.7 (2026-09 감사): isDiving 단독 게이트로는 '다이빙 세션은 아직 열려 있으나 수면에 있는'
        //   구간(surfacing/종료 확인 대기)에서 탱크 나이트록스 fN2가 그대로 쓰였다. 수면에서는 레귤레이터가
        //   아니라 대기를 호흡하므로 inspired PN₂가 실제보다 낮게(EAN32면 0.637 vs 공기 0.740) 계산돼
        //   배출이 과대 평가된다 — 비보수 방향. v1.1.5가 '비다이빙' 경로에서 고친 것과 같은 결함이
        //   isDiving==true 구간에 남아 있었다. 수면(≤0.5m)이면 가스와 무관하게 공기로 계산한다.
        let atSurfaceForGas = calcDepth <= DiveThresholds.surfaceConfirmDepth
        let currentFN2 = (isDiving && !atSurfaceForGas) ? max(0.0, (100.0 - tankO2Percent) / 100.0) : 0.79

        // 다이빙 중이면 항상 모델 업데이트 (depth가 0이라도 조직은 계속 변화)
        // 수면에서도 off-gassing은 계산
        // 0.5m 양자화: 0.1m 단위 수심 떨림이 NDL 경계 진동을 유발하는 것을 방지
        // calcDepth 사용: Kalman 필터 출력 (히스테리시스 없는 정확한 수심)
        // v1.2 (2026-06 out-of-range 40m): 40m 센서 캡 구간(≥39.5m)에서는 sensorLimitLoadDepth()가
        //   고정 측정-경계 캡(실측+3m 와 한계40m+3m≈43m 중 큰 값) 적용 — 동결 수심으로 인한 조직
        //   로딩 과소평가 방지(시간-램프로 65m까지 추정하던 과거 동작은 ≤40m 인증 범위 밖이라 폐기).
        //   표시/로그는 비변경. >40m 초과는 DEPTH_LIMIT critical 알람이 '즉시 상승'을 신호.
        // v1.2 (2026-06 정밀): 로딩 수심 0.5m 양자화 round(반올림)→ceil(올림). round는 캡 구간 밖에서
        //   30.2m→30.0m로 내림 → inspiredPN2 과소 → 조직 N2 로딩 과소(한 방향 비보수). ceil은 0.5m 격자
        //   (NDL 진동 방지, 위 주석)는 유지하되 항상 실측 이상으로만 양자화(모델수심 ≥ 실측, 모든 구간).
        //   표시/maxDepth/로그는 비양자화 경로(depth/maxDepth)로 분리 — 이 변경의 영향 없음.
        let modelDepth = isDiving ? (ceil(sensorLimitLoadDepth(calcDepth) * 2.0) / 2.0) : 0.0

        // 감압 계산을 actor로 오프로드 (메인 스레드 블로킹 방지)
        // decoGeneration: gap compensation과의 레이스 컨디션 방지
        // H1: 갭 보정한 틱은 스킵 — 갭 Task가 놓친 전체 구간 로딩을 적용하고, decoStop 등 표시필드는
        //     바로 다음 정상 틱에서 갱신된다(1틱 지연, 안전 방향).
        // v1.2 (2026-06 audit V1): 수중 재부팅 복구 판정 대기 중에도 스킵 — 이때는 isDiving=false라
        //     modelDepth=0(수면)으로 off-gassing 크레딧이 매초 적용되는데 실제로는 수중일 수 있다
        //     (판정 창 ≤15s). 동결이 보수적이며, 수중 확정 시 갭 보상이 이 구간까지 수심 로딩한다.
        // v1.2 (2026-06 audit V2): 고정 dtSeconds=1 → 워터마크 기반 dt + in-flight 게이트로 교체.
        //   이전: 계산이 1초를 넘으면 다음 틱의 generation 증가가 직전 결과를 폐기하는데, 조직은
        //   '적용'될 때만 전진하므로 그 초의 N2 로딩이 영구 유실 — 지속 과부하 시 매 결과가 폐기되어
        //   조직이 동결(NDL 과대·감압 과소, 비보수적)되고 actor 큐가 무한 증가.
        //   수정: (1) in-flight 중엔 디스패치/generation 증가를 모두 건너뜀 → 결과가 반드시 적용됨,
        //   (2) dtSeconds = now - lastTissueAdvanceTime → 스킵/폐기된 초가 다음 적용에 자동 재포함,
        //   (3) 로딩 수심 = 미적용 구간 최대 모델수심(pendingLoadDepthMax) → 상승 중 과소 로딩 방지.
        //   갭 보정 틱과는 didCompensateGap + 동일 워터마크 공유로 이중 가산 없음.
        // v1.1.4 (2026-07, 델타 감사 HIGH): 센서 상실 hold 중 deco 디스패치 차단 — hold는 isDiving=false라
        //   modelDepth=0으로 계산돼, '조직 동결'이라는 hold 설계 문서와 달리 매 틱 표면 속도 off-gassing이
        //   진행됐다(다이버는 수심 추정인데 N2가 빠져나가는 것으로 계산 → 종료 시 no-fly/log 과소보고 방향).
        //   복구 대기(pendingUnderwaterRecovery)와 동일하게 스킵 → 조직은 pre-hold 값으로 실제 동결되고,
        //   센서 복귀 재개(retryRecoveryFromHold→onDiveResume)의 갭 보상이 hold 구간을 보수 수심으로 로딩한다.
        // v1.1.7 (2026-09 특성화): 게이트 판정을 DiveTickPlanner.decoGate로 위임.
        //   H1(갭 보정 틱은 스킵)·H2(복구/hold 중 조직 동결)·H3(in-flight여도 로딩 수심은 누적)를
        //   DiveTickPlannerTests가 고정한다 — 종전에는 이 조건이 바뀌어도 잡는 테스트가 없었다.
        let decoGate = DiveTickPlanner.decoGate(
            didCompensateGap: didCompensateGap,
            pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
            sensorLostHoldActive: sessionController.sensorLostHoldActive,
            decoTasksInFlight: decoTasksInFlight)
        if decoGate.accumulatesLoadDepth {
            // 스킵/폐기 구간 포함 보수적 로딩 수심 누적 (결과 적용 시 0으로 리셋)
            pendingLoadDepthMax = max(pendingLoadDepthMax, modelDepth)

            if decoGate.dispatches {
                decoGeneration += 1
                let capturedGen = decoGeneration
                let currentTissues = tissuesPN2
                let currentMaxDepth = maxDepth
                let currentGfLow = gfLow
                let currentGfHigh = gfHigh
                // v1.2 (2026-06 점검9): 시작 스냅샷 고정 pAtm(<=1.0 클램프) — 갭 보상 경로와 동일 기준
                let currentPAtm = diveSurfacePressureBar
                let currentlyDiving = isDiving
                let currentDepthDisplay = depth
                let engine = decoEngine
                // 워터마크 이후 실제 경과 초 — 하한 1s(기존 1Hz 동작 보존), 상한 24h(clock-skew 방어, 갭 경로와 동일 클램프)
                let dtTissue = min(max(Int(now.timeIntervalSince(lastTissueAdvanceTime)), 1), 86400)
                let loadDepth = pendingLoadDepthMax
                let currentGfAnchor = vm.gfAnchorDepthM
                decoTasksInFlight += 1

                Task { @MainActor in
                    let result = await engine.tick(
                        depthMeters: loadDepth,
                        dtSeconds: dtTissue,
                        tissuesPN2: currentTissues,
                        maxDepth: currentMaxDepth,
                        gfLow: currentGfLow,
                        gfHigh: currentGfHigh,
                        fN2: currentFN2,
                        pAtm: currentPAtm,
                        // v1.1.7: 래치된 GF-Low 앵커를 되돌려준다 — 넘기지 않으면 매 틱 재계산되어
                        //   자기참조 결함(GF-High 무효·계획/집행 불일치)이 그대로 재현된다.
                        gfAnchorDepthM: currentGfAnchor
                    )
                    decoTasksInFlight -= 1
                    // stale 결과 무시: 이 Task가 시작된 후 gap compensation 등으로 새 generation이 시작되었으면 적용 안 함
                    // (폐기 시 워터마크 미전진 → 이 구간 로딩은 다음 적용 결과의 dt가 재포함 — 유실 없음)
                    guard capturedGen == decoGeneration else { return }
                    // 적용 시에만 워터마크 전진 — 디스패치 때 캡처한 dt만큼 정확히 (분수 초는 이월)
                    lastTissueAdvanceTime = lastTissueAdvanceTime.addingTimeInterval(Double(dtTissue))
                    // v1.2 (2026-06 P0): in-flight 중 더 깊은 표본(하강 피크)이 누적됐으면 보존 — 디스패치한 loadDepth보다 깊으면 다음 디스패치로 이월(유실 시 과소 로딩=비보수적), 더 깊은 표본이 없을 때만 0 리셋
                    pendingLoadDepthMax = (pendingLoadDepthMax > loadDepth) ? pendingLoadDepthMax : 0.0
                    applyDecoResult(result, isDiving: currentlyDiving, depth: currentDepthDisplay, fN2: currentFN2)
                }
            }
            // decoTasksInFlight > 0: 이 틱은 디스패치 스킵 — 경과 초/수심은 워터마크·pendingLoadDepthMax로 이월
        }
    }

    /// 배터리 경고·런타임 세션/보간 타이머 건강 확인
    ///
    /// v1.1.7 (2026-09 구조 정리): tick1s()(1,131줄)에서 추출. 이 블록은 tick1s의 지역변수를
    ///   하나도 참조하지 않아(검사로 확인) 순수 이동이며, **호출 순서는 원래 위치 그대로**다.
    ///   tick1s의 갭보상↔감압 디스패치↔상태엔진↔스냅샷 구간은 실행 순서 자체가 안전 계약이라
    ///   건드리지 않았다.
    private func tickBatteryAndRuntimeHealth() {
        // 배터리 업데이트 + 주기적 런타임 세션 건강 체크
        #if os(watchOS)
        batteryLevel = max(0, WKInterfaceDevice.current().batteryLevel)

        // 다이빙 중 60초마다 런타임 세션 + 보간 타이머 건강 확인
        // v1.1.7: 프리다이브 세션도 런타임 세션·보간 타이머가 살아 있어야 한다(같은 60초 주기).
        if freediveSessionActive, Int(Date().timeIntervalSince1970) % 60 == 0 {
            ensureRuntimeSessionActive()
            sensorManager.ensureInterpolationTimerActive()
        }
        if isDiving && diveSeconds > 0 && diveSeconds % 60 == 0 {
            ensureRuntimeSessionActive()
            sensorManager.ensureInterpolationTimerActive()
        }
        // v2.0.1 (감사 P1): Ready와 센서 상실 hold에도 같은 60 s 백스톱을 준다.
        //   Ready는 워크아웃을 시작하지 않으므로 확장 런타임 세션이 **유일한** keep-alive인데,
        //   종전에는 이 60 s 백스톱에도, .inactive에도, .background에도 게이트가 없어
        //   포그라운드 복귀만이 복구 경로였다 — 손목을 내린 채 배 위에서 대기하면 그대로 죽었다.
        if (isReadyMode || sessionController.sensorLostHoldActive), Int(Date().timeIntervalSince1970) % 60 == 0 {
            ensureRuntimeSessionActive()
            sensorManager.ensureInterpolationTimerActive()
        }

        // v3.3: 배터리 위험 수준 경고 — 화면 배너 + 강화된 햅틱 패턴 (수중 워터락 대응)
        // v3.4 (option #3): 자동 dismiss 시간 단축 (6~10s → 3~5s)
        //                   레벨별 구분되는 햅틱 시퀀스 → 화면 안 봐도 심각도 인지 가능
        // 수중 터치 dismiss 불가 → 배너가 오래 가리지 않도록 짧게 + 햅틱으로 확실히 알림
        // v1.1.7 (2026-09, 출시 감사): 게이트에 프리다이브 세션을 포함한다. 종전에는 스쿠버 isDiving만
        //   보아, 수십 분~수 시간 이어지는 무호흡 세션 내내 20%/10%/5% 배터리 경고가 한 번도 뜨지
        //   않고 시계가 그냥 꺼졌다.
        if (isDiving || freediveSessionActive) && batteryLevel > 0 {
            let batteryPct = Int(batteryLevel * 100)

            if batteryLevel <= 0.05 && !batteryCriticalFired {
                // 🔴 CRITICAL 5%: .failure × 4 (1.0초 간격, 총 3초) — 절대 놓칠 수 없는 강한 패턴
                // v1.1.4 (2026-07, 안전 리뷰): critical 배너는 '지속'(자동 dismiss 없음) → 아래 dismiss 게이트가
                //   critical을 면제. dismissAt=nil로 둔다.
                batteryCriticalFired = true
                showBatteryWarning = true
                batteryWarningLevel = .critical
                batteryWarningDismissAt = nil
                lastCriticalBatteryAlertAt = Date()
                playCriticalBatteryHaptic()
                addLog("🪫 CRITICAL: Battery \(batteryPct)% — END DIVE NOW")
            } else if batteryLevel <= 0.05 && batteryCriticalFired {
                // v1.1.4: 지속 재알림 — 배너를 계속 유지하고(수중에서 크라운으로 다른 카드 넘겼어도 복귀 시 보임)
                //   30초마다 강한 햅틱을 재발화해 놓치지 않게 한다. batteryLevel>5%로 회복되면 아래에서 해제.
                showBatteryWarning = true
                batteryWarningLevel = .critical
                batteryWarningDismissAt = nil
                if let last = lastCriticalBatteryAlertAt, Date().timeIntervalSince(last) >= 30 {
                    lastCriticalBatteryAlertAt = Date()
                    playCriticalBatteryHaptic()
                }
            } else if batteryLevel <= 0.10 && !batteryLowFired {
                // 🟠 LOW 10%: .notification × 3 (0.4초 간격) — 3번 쿵쿵쿵
                batteryLowFired = true
                showBatteryWarning = true
                batteryWarningLevel = .warning
                batteryWarningDismissAt = Date().addingTimeInterval(4)
                playLowBatteryHaptic()
                addLog("🪫 Battery LOW \(batteryPct)% — consider ending dive")
            } else if batteryLevel <= 0.20 && !batteryWarningFired {
                // 🟡 CAUTION 20%: .notification × 2 (0.3초 간격) — 2번 쿵쿵
                batteryWarningFired = true
                showBatteryWarning = true
                batteryWarningLevel = .caution
                batteryWarningDismissAt = Date().addingTimeInterval(3)
                playCautionBatteryHaptic()
                addLog("🪫 Battery \(batteryPct)% — consider ending dive")
            }

            // v3.4: 심각도 업그레이드 — 낮은 레벨 배너 표시 중에 더 심각한 레벨 도달 시 즉시 교체
            // 예: 20% 배너 표시 중 10% 도달 → 즉시 10% 배너로 바꿈
            if showBatteryWarning {
                if batteryLevel <= 0.05 && batteryWarningLevel != .critical {
                    batteryWarningLevel = .critical
                    batteryWarningDismissAt = nil   // v1.1.4: critical은 지속(자동 dismiss 없음)
                    lastCriticalBatteryAlertAt = Date()
                    playCriticalBatteryHaptic()
                } else if batteryLevel <= 0.10 && batteryWarningLevel == .caution {
                    batteryWarningLevel = .warning
                    batteryWarningDismissAt = Date().addingTimeInterval(4)
                    playLowBatteryHaptic()
                }
            }

            // 자동 숨김 타이머 — v1.1.4 (2026-07): critical은 면제(수면 도달/다이브 종료/배터리 회복 전까지 지속).
            if showBatteryWarning, batteryWarningLevel != .critical,
               let dismissAt = batteryWarningDismissAt, Date() >= dismissAt {
                showBatteryWarning = false
                batteryWarningDismissAt = nil
            }
            // v1.1.4: 배터리가 5% 초과로 회복(충전 등)되면 critical 배너/래치 해제.
            if batteryWarningLevel == .critical && batteryLevel > 0.05 {
                showBatteryWarning = false
                batteryCriticalFired = false
                lastCriticalBatteryAlertAt = nil
            }
        }
        #endif

    }

    /// 목표 수심·시간·최소 수온 도달 햅틱
    ///
    /// v1.1.7 (2026-09 구조 정리): tick1s()(1,131줄)에서 추출. 이 블록은 tick1s의 지역변수를
    ///   하나도 참조하지 않아(검사로 확인) 순수 이동이며, **호출 순서는 원래 위치 그대로**다.
    ///   tick1s의 갭보상↔감압 디스패치↔상태엔진↔스냅샷 구간은 실행 순서 자체가 안전 계약이라
    ///   건드리지 않았다.
    private func tickTargetHaptics() {
        // ── 햅틱 알림: 목표 수심 도달 ──
        if isDiving && !depthAlarmFired {
            let targetDepth = settingsManager.settings.targetDepth
            if depth >= targetDepth && targetDepth > 0 {
                depthAlarmFired = true
                addLog("🔔 Target Depth \(Int(targetDepth))m!", haptic: .notification)
                showV5AuxAlarm("alarm.chip.target_depth".localized, kind: .info)
            }
        }

        // ── 햅틱 알림: 목표 다이빙 시간 도달 ──
        if isDiving && !timeAlarmFired {
            let targetTime = settingsManager.settings.targetDiveTime * 60  // 분 → 초
            if diveSeconds >= targetTime && targetTime > 0 {
                timeAlarmFired = true
                addLog("🔔 Target Time \(settingsManager.settings.targetDiveTime)min!", haptic: .notification)
                showV5AuxAlarm("alarm.chip.target_time".localized, kind: .info)
            }
        }

        // ── 햅틱 알림: 최소 수온 경고 ──
        // v5 r (2026-05-29): 실제 센서 수온일 때만 발화. 추정값(surfaceTemperature 24°C 앵커 기반)은
        //   부정확하므로 경보 근거로 부적합 — 저수온 다이브에서 오경보/누락 둘 다 방지.
        // v2.0 (2026-09, 전체 감사): 하한 가드가 `temp > 0`이었다. 두 가지가 동시에 깨져 있었다 —
        //   (1) 설정 스테퍼의 범위가 0...30 °C라 사용자가 0을 고를 수 있는데, 그러면 조건이
        //       `temp < 0 && temp > 0`이 되어 **어떤 수온에서도 참이 될 수 없다**(경보 영구 사망).
        //   (2) 해수는 −1.9 °C까지 내려간다. 0 °C 이하 물에서는 설정이 무엇이든 경보가 발화하지 않았다 —
        //       저수온 경고가 가장 필요한 구간이 정확히 그곳이다.
        //   `temp > 0`은 초기화 안 된 0 값을 거르려는 센티널이었는데, 바로 앞의
        //   `temperatureSource == "Sensor"` 가드가 이미 실측값임을 보장한다(미수신은 nil이지 0이 아니다).
        //   물리적으로 불가능한 값만 막도록 −5 °C 하한으로 바꾼다(해수 빙점 −1.9 °C에 여유).
        // v2.0.1 (감사 3라운드 F051): 경보도 추정기 EMA가 아니라 센서 원값으로 판정한다. EMA는 24 °C 앵커에서
        //   내려오는 중이라 찬물 경보가 15~40 s 늦었고, 29 °C 물에서는 앵커 쪽 첫 값이 20 °C 설정을 건드려 1회용
        //   래치를 거짓 경보로 소모할 수 있었다.
        if isDiving && !tempAlarmFired && depth > 0.5,
           let sensorTemp = sensorManager.sensorWaterTemperature, sensorManager.hasFreshSensorTemperature {
            let minTempSetting = settingsManager.settings.minTemperature
            if sensorTemp < minTempSetting && sensorTemp > -5 {
                tempAlarmFired = true
                addLog("🥶 Low Temp \(Int(sensorTemp))°C!", haptic: .failure)
                showV5AuxAlarm("alarm.chip.low_temp".localized, kind: .warn)
            }
        }

    }

    /// 수온 갱신(센서 우선, 30초 내 신규 수신일 때만)
    ///
    /// v1.1.7 (2026-09 구조 정리): tick1s()(1,131줄)에서 추출. 이 블록은 tick1s의 지역변수를
    ///   하나도 참조하지 않아(검사로 확인) 순수 이동이며, **호출 순서는 원래 위치 그대로**다.
    ///   tick1s의 갭보상↔감압 디스패치↔상태엔진↔스냅샷 구간은 실행 순서 자체가 안전 계약이라
    ///   건드리지 않았다.
    private func tickTemperature() {
        // 수온 업데이트: 실제 센서 데이터 우선 → 없으면 수심 기반 추정 폴백
        // v5 r (2026-05-29): 캐시값 매-틱 재투입 금지 — '최근 신규 수신(30초 내)'일 때만 센서값 사용.
        //   이전 버그: stale 캐시값이 매 초 재투입되어 estimator의 30s 타임아웃이 자기무력화 →
        //   센서 스트림이 끊겨도 마지막 수온이 영구히 'Sensor'로 고착. 이제 끊기면 추정 폴백으로 전환됨.
        if let sensorTemp = sensorManager.sensorWaterTemperature, sensorManager.hasFreshSensorTemperature {
            temperatureEstimator.updateWithSensorTemperature(sensorTemp)
        }
        temperatureEstimator.updateTemperature(depth: calcDepth, isSubmerged: isDiving)

        // 수온 min/max/avg 추적 (다이빙 중)
        // v1.1.7 (2026-09, 출시 감사): **센서에서 온 값만** 적립한다. 종전에는 추정값(표면 24 °C
        //   앵커 + 수심 모델)도 그대로 쌓여, 수온 센서가 없는 다이브의 로그에 그럴듯한 평균이
        //   실측처럼 남았다 — 다이버가 그 숫자를 실제 수온으로 읽는다. 추정은 화면의 살아 있는
        //   계기로만 남기고(그 자리에서 갱신되는 값이라 다이버가 맥락을 안다), 영구 기록에는
        //   넣지 않는다. 샘플이 없으면 평균은 -99 센티넬 → makeDiveLog가 nil로 저장한다.
        // v2.0.1 (감사 3라운드 F051·F058): 위 주석의 '센서에서 온 값만'이 사실이 아니었다 — 게이트는 센서 수신을
        //   확인했지만 적립한 `temp`는 24 °C 앵커에서 출발한 추정기 EMA 출력이었다. 14 °C 물에서 센서가 60 s 뒤
        //   도착하면 로그 최고 수온이 19.4 °C로 남았다(측정된 적 없는 숫자). 이제 센서 원값을 새 표본마다 한 번만 쌓는다.
        if isDiving && depth > 0.5, let sensorTemp = freshUnaccumulatedSensorTemperature() {
            let currentTemp = sensorTemp
            tempSamples.append(currentTemp)
            // v2.0 (2026-09, 전체 감사): 300개 상한을 제거했다. 이 배열은 **평균 계산에만** 쓰이고
            //   (freedive 1550, scuba 7294/7393 — 시계열로 렌더되는 곳이 없다) 1Hz 적립이라,
            //   상한이 있으면 '마지막 300초'만 남아 waterTempAvg가 다이브 전체 평균이 아니라
            //   안전정지 구간 평균이 됐다. 서모클라인이 있는 40분 다이브에서 바닥 12 °C·정지 24 °C면
            //   로그에 '최저 12 / 평균 24 / 최고 24'라는 모순된 요약이 남는다(min/max는 별도 스칼라라
            //   정확했다). 배열은 다이브마다 비우므로(tempSamples = []) 증가는 다이브 길이로 제한된다.
            minTemp = min(minTemp, currentTemp)
            maxTemp = max(maxTemp, currentTemp)
        }

    }

    /// 비행금지 잔여·감압 위반 락아웃 카운트다운
    ///
    /// v1.1.7 (2026-09 구조 정리): tick1s()(1,131줄)에서 추출. 이 블록은 tick1s의 지역변수를
    ///   하나도 참조하지 않아(검사로 확인) 순수 이동이며, **호출 순서는 원래 위치 그대로**다.
    ///   tick1s의 갭보상↔감압 디스패치↔상태엔진↔스냅샷 구간은 실행 순서 자체가 안전 계약이라
    ///   건드리지 않았다.
    private func tickCountdowns() {
        // v1.1.7 (2026-09 구조 정리): 판정은 DiveCountdownLogic(순수 함수, 테스트됨)에 위임하고
        //   여기서는 결과를 상태에 반영만 한다. 경계 규약(잔여 0 = 만료)과 만료 1회 전이는
        //   DiveCountdownLogicTests가 고정한다 — tick1s 안에 있을 때는 검증할 방법이 없었다.
        let nowEpoch = Date().timeIntervalSince1970

        // 비행금지 시간 카운트다운
        if let noFly = noFlyUntil, !isDiving {
            let r = DiveCountdownLogic.tick(deadlineEpoch: noFly.timeIntervalSince1970, now: nowEpoch)
            noFlyRemainingSeconds = r.remainingSeconds
            if r.shouldClearDeadline { noFlyUntil = nil }
        }

        // 감압 위반 락아웃 카운트다운
        if decoViolationUntilTimestamp > 0 {
            let r = DiveCountdownLogic.tick(deadlineEpoch: decoViolationUntilTimestamp, now: nowEpoch)
            decoViolationRemainingSeconds = r.remainingSeconds
            if r.shouldClearDeadline { decoViolationUntilTimestamp = 0 }
            if r.didExpire {
                addLog("✅ Deco Violation Lockout expired — Dive computer unlocked")
            }
        }
        
    }


    #if os(watchOS)
    private func startExtendedRuntimeSession() {
        // v2.1.2 (2026-09-26, 오너 실기기 보고 'Ready에서 길게 눌러 풀어도 다시 잠긴다 · 다이빙 화면에서도 바로 안 풀린다'):
        //   언더워터 런타임 세션의 **시작은 워터락을 자동으로 켠다**(Apple 'Accessing submersion data'). 종료 알림 경로와 틱의
        //   ensureRuntimeSessionActive가 모두 이 함수를 부르므로, 착용자가 수면에서 푼 잠금을 되돌리지 않는 판정은 여기 한 곳에 둔다.
        guard runtimeSessionMayStart else {
            diveLog("🔓 Runtime session start skipped — wearer released Water Lock and no underwater evidence (starting would re-lock)")
            return
        }
        // 기존 세션 상태 확인
        if let session = runtimeSession {
            switch session.state {
            case .running, .scheduled:
                // 이미 활성/예약 상태 → 재생성 불필요
                return
            default:
                // invalid/not started/expired → 기존 참조 해제 후 재생성
                runtimeSession = nil
                runtimeSessionDelegate = nil
            }
        }

        // 새 세션 생성 및 시작
        let delegate = DiveRuntimeSessionDelegate()
        let session = WKExtendedRuntimeSession()
        session.delegate = delegate
        session.start()

        // 강한 참조 유지 (delegate가 해제되면 콜백 수신 불가)
        runtimeSession = session
        runtimeSessionDelegate = delegate
        addLog("🔄 Extended Runtime Session started")
    }

    private func stopExtendedRuntimeSession() {
        guard let session = runtimeSession else { return }

        // delegate에 의도적 종료 플래그 설정 → didInvalidateWith에서 재시작 알림 억제
        runtimeSessionDelegate?.isIntentionalInvalidation = true

        // running 또는 scheduled 상태에서만 invalidate 호출
        switch session.state {
        case .running, .scheduled:
            session.invalidate()
            addLog("🛑 Extended Runtime Session stopped (intentional)")
        default:
            break  // 이미 종료/무효 상태
        }

        runtimeSession = nil
        runtimeSessionDelegate = nil
    }

    /// 런타임 세션이 활성 상태인지 확인하고, 아니면 재시작
    /// 다이빙 중 또는 Ready 모드에서만 유효 — 일반 상태에서는 세션 불필요
    /// v2.1.2: 재시작은 startExtendedRuntimeSession의 게이트(RuntimeSessionStartPolicy)를 거친다 — 착용자가 수면에서 푼
    ///   워터락을 이 매초 경로가 5초 뒤에 되돌리던 것이 '다이빙 화면에서 길게 눌러도 바로 안 풀린다'의 원인이었다.
    private func ensureRuntimeSessionActive() {
        // 다이빙/Ready/프리다이브/센서상실 hold가 아니면 런타임 세션 불필요
        // v1.1.4 (2026-07, 실사용 감사): hold도 다이빙급 keep-alive — 반복 햅틱·센서복귀 감시 유지.
        guard isDiving || isReadyMode || freediveSessionActive || sessionController.sensorLostHoldActive else { return }

        if let session = runtimeSession {
            switch session.state {
            case .running, .scheduled:
                return  // 정상
            default:
                runtimeSession = nil
                runtimeSessionDelegate = nil
            }
        }
        // v1.1.4 (2026-07, 델타 감사): 재생성에 5초 쿨다운 — hold/틱 경로가 매초 이 함수를 부르는데,
        //   시스템이 세션을 거부(.suppressedBySystem/.sessionInProgress)하면 1Hz 생성-실패 루프가 돌며
        //   배터리를 태웠다(만료 알림 핸들러의 통합 백오프를 이 직접 경로가 우회). 정상 단발 재생성은
        //   첫 시도가 쿨다운을 항상 통과하므로 지연 없음.
        let now = Date()
        if now.timeIntervalSince(vm.readyRuntimeRestartLastAttemptAt) < readyRuntimeRestartCooldown {
            return
        }
        vm.readyRuntimeRestartLastAttemptAt = now
        startExtendedRuntimeSession()
    }
    #endif

    // MARK: - ScenePhase & Background Handling

    /// scenePhase 변경 시 다이빙 상태에 따라 보호 동작 수행
    private func handleScenePhaseChange(_ newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            // 앱이 앞에 있을 때가 워크아웃 시작의 기회다 — 실패한 시리즈 뒤 기다리던 다음 시리즈의 때가 됐으면 지금 연다(워터락 게이트를
            // 거친다). 앞당기지 않으므로 손목을 몇 번 들든 예약 상한을 더 빨리 쓰지 않는다(WorkoutRetrySchedule.decideImmediate).
            sensorManager.retryWorkoutStartNow(.foreground, reason: "active")
            // Foreground 복귀
            if isInBackground {
                isInBackground = false
                let gap = backgroundEntryTime.map { Date().timeIntervalSince($0) } ?? 0

                if isDiving {
                    addLog("🔙 Foreground resumed (bg \(Int(gap))s)")

                    // 시간 보상은 tick1s() gap 감지에서 일원화 (이중 보상 방지)
                    // tick1s()에서 tickGap > 2.0 → diveSeconds += missedTicks + 조직 로딩 catchup
                    // 여기서는 lastTickTime을 갱신하지 않음 → tick1s()가 gap 전체를 보상

                    #if os(watchOS)
                    // 런타임 세션 확인 (다이빙 중이므로 재시작)
                    ensureRuntimeSessionActive()
                    // 워크아웃은 여기서 직접 재시작하지 않는다 — 실패한 시리즈 뒤의 재시도만 착용자 해제 게이트를 거쳐 연다(위 retryWorkoutStartNow).
                    #endif

                    // 센서 보간 타이머 복구 (suspend 후 정지될 수 있음)
                    sensorManager.ensureInterpolationTimerActive()
                }

                backgroundEntryTime = nil
            }

            // ━━━ 센서 준비 상태 자동 복구 ━━━
            // v1.1.7 (2026-09, 현장 버그): onAppear는 `guard !isInitialized`로 뷰 생애당 한 번만 돈다.
            //   그래서 **다이빙 중 앱 재실행**(수중 재부팅·크래시 복구·시스템 종료 후 복귀)에서 부팅 직후
            //   HealthKit이 아직 준비되지 않아 권한 요청이 실패하면, 사용자가 오버레이 버튼을 직접 누르기
            //   전까지 차단 상태가 그대로 남았다 — 물속에서는 누를 수도 없다.
            //   포그라운드 복귀는 자연스러운 재시도 지점이다. requestAuthorization은 이미 답한 권한을
            //   다시 묻지 않고 저장된 결정을 돌려주므로 시트가 반복해서 뜨지 않는다.
            if settingsManager.settings.enableHealthKit,
               sensorManager.sensorReadiness.needsPermissionOverlay,
               !isDiving, !freediveSessionActive {
                addLog("🔄 Foreground — retrying blocked sensor readiness (\(sensorManager.sensorReadiness.rawValue))")
                retrySensorPermissionsFromOverlay()
            }

            // ━━━ Ready Mode 포그라운드 복귀: 백오프로 보류된 런타임 세션 정상 재개 ━━━
            // v1.2 (2026-06 실사용 잔여): 통화/억제 중 쿨다운/캡으로 재시작이 보류된 경우
            //   포그라운드 복귀 시 카운터 리셋 후 즉시 재개 — Ready 유지력 보존
            #if os(watchOS)
            if isReadyMode && !isDiving && !freediveSessionActive {
                vm.readyRuntimeRestartLastAttemptAt = .distantPast
                vm.readyRuntimeRestartWindowStartedAt = .distantPast
                vm.readyRuntimeRestartAttemptsInWindow = 0
                ensureRuntimeSessionActive()
            }
            #endif

            // ━━━ 비다이빙 상태에서 포그라운드 복귀: 센서 상태 확실한 정리 ━━━
            // 다이빙 중이 아닌데 depth/sensor 상태가 남아있으면 false positive 유발
            // v1.1.4 (2026-06 정밀): 수중 재부팅 복구창(≤15s) 중에는 isDiving이 아직 false이면서
            //   isDiveActive=true다. 이때 포그라운드 사이클(시스템 모달·충전 접점·저전력 알림)이 들어오면
            //   하드리셋이 depthFilter를 reset(오토제로 재시작·surface-snap 재개)해 calcDepth가 수중에서
            //   0으로 읽혀 completeRecovery가 '수면 재부팅'으로 오판→다이브 조기종료(조직/디코 소실)했다.
            //   L4019/L6676의 복구 가드와 동일하게, 복구 진행 중에는 하드리셋을 건너뛴다.
            // v1.1.4 (2026-07, 안전 리뷰 WARNING-1): 센서 상실 hold 중에도 하드리셋을 건너뛴다. hold도 복구창과
            //   동일하게 isDiving=false·isDiveActive=true 상태인데, pendingUnderwaterRecovery는 이미 false라 기존
            //   가드가 보호하지 못했다. 하드리셋이 depthFilter를 reset하면 calcDepth가 수중에서 0으로 읽혀 재무장된
            //   completeRecovery가 '수면'으로 오판→다이브 조기종료(조직/디코 소실)할 수 있다.
            // v2.0 (P0 수정): 프리다이빙 세션 중에도 하드리셋을 건너뛴다 — 프리다이브는 센서를 활성화
            //   (isDiveActive=true)하지만 스쿠버 isDiving은 false라 이 가드에 걸려, 포그라운드 복귀마다
            //   depth/DepthFilter가 0으로 리셋되고 isDiveActive까지 해제됐다. 수중이었다면 calcDepth 0이
            //   surfaceSustainSec(2s) 뒤 '수면 복귀'로 오판돼 진행 중 잠수가 조기 종료·기록 절단된다.
            if !isDiving && !freediveSessionActive && sensorManager.isDiveActive
                && !sessionController.pendingUnderwaterRecovery
                && !sessionController.sensorLostHoldActive {
                sensorManager.hardResetDiveSession(reason: "Foreground resume while not diving")
            }

            // ━━━ 워터락 상태 일관성 검증 (background→foreground) ━━━
            // 다이빙 중이 아닌데 워터락이 남아있거나, 다이빙 중인데 워터락이 없는 경우 보정
            // v1.1.4 (2026-07, 안전 리뷰 WARNING-1): hold 중에는 검증을 건너뛴다 — hold는 수중 추정 상태로
            //   워터락을 의도적으로 유지하는데, phase가 postDive/idle로 드리프트한 순간 검증이 stopDiveWorkout+
            //   persist("idle")로 그 유지를 깨고 재부팅-복구 재진입을 무력화할 수 있다(hold가 워터락의 소유자).
            // v1.1.4 (2026-07, 델타 감사 MED): isDiveEnding 중에도 건너뛴다 — endDive의 finalize/save는
            //   비동기 HK 콜백(≤10s)에서 실행되는데, 그 창에서 손목 올림 포그라운드가 이 검증을 타면
            //   phase=.postDive를 보고 persistState("idle")를 저장 '전'에 박아 크래시 시 복구(로그 보존)가
            //   무력화됐다. finalize가 저장 후 finalizeSessionPersistence로 정리하는 것이 단일 권위.
            if !sessionController.sensorLostHoldActive && !isDiveEnding && !isReadyMode {
                sessionController.validateWaterLockConsistency()
            }

            // 저전력 모드 체크
            #if os(watchOS)
            let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            if isLowPower != lowPowerMode {
                lowPowerMode = isLowPower
                powerPolicy.update(isDiving: isDiving, isLuminanceReduced: isLuminanceReduced, isLowPowerMode: isLowPower, depthChangeRate: sensorManager.depthRate)
                if isLowPower && isDiving {
                    addLog("🔋 Low Power Mode — dive data continues")
                }
            }
            #endif

        case .inactive:
            // AOD 또는 일시적 비활성 (다이빙 중이면 데이터 유지)
            // v2.0.1 (감사 P1): Ready·프리다이브·센서 상실 hold도 런타임 세션이 keep-alive다.
            //   AOD 진입(손목 내림)은 Ready에서 가장 흔한 전이인데 종전에는 여기서 아무것도 하지 않았다.
            if isDiving || isReadyMode || freediveSessionActive || sessionController.sensorLostHoldActive {
                #if os(watchOS)
                ensureRuntimeSessionActive()
                #endif
            }

        case .background:
            // 백그라운드 진입
            isInBackground = true
            backgroundEntryTime = Date()

            // 조직/NoFly 상태 저장 (앱 종료 대비)
            persistDiveState()

            if isDiving {
                addLog("⚠️ App backgrounded during dive")
            }
            // v2.0.1 (감사 P1): 런타임 세션 유지는 다이브 중만의 일이 아니다 —
            //   Ready(워크아웃 없음)·프리다이브 세션·센서 상실 hold 모두 이 세션이 keep-alive다.
            if isDiving || isReadyMode || freediveSessionActive || sessionController.sensorLostHoldActive {
                #if os(watchOS)
                // 런타임 세션 반드시 활성 유지
                ensureRuntimeSessionActive()
                #endif
            }

        @unknown default:
            break
        }
    }

    // MARK: - Decompression Result Application (@MainActor)

    /// DecoEngine actor 결과를 @State에 적용
    /// NDL 안정화(NDLStabilizer), decoRequired 히스테리시스, DiveDisplayData 빌드 포함
    private func applyDecoResult(_ result: DecoResult, isDiving: Bool, depth: Double, fN2: Double) {
        tissuesPN2 = result.tissuesPN2
        ceiling = result.ceiling
        // v1.1.7 (2026-09 감사 P1): 래치된 GF-Low 앵커 보관 — 다음 틱에 그대로 되돌려준다.
        //   엔진은 의무 해소 시 0을 반환하므로 별도 해제 로직이 필요 없다.
        vm.gfAnchorDepthM = result.gfAnchorDepthM

        // ── NDL 안정화: NDLStabilizer (Single Source of Truth) ──
        let newNDL = result.ndlMinutes
        ndl = newNDL
        ndlStabilizer.update(rawNDL: newNDL, isDiving: isDiving, depth: depth)
        displayedNDL = ndlStabilizer.displayedNDL

        let wasDeco = decoRequired
        // decoRequired 히스테리시스: ceiling 0.1m 경계에서 깜빡임 방지
        // ★ 표면(depth ≤ 0.5m, 비-다이빙 상태)에서는 decoRequired를 자동으로 false로 — 잔류 N₂가 있어도 수면에 있으면 deco 표시 무의미
        // ★ P0 fix: endDive() 종료 진행 중(!isDiveEnding)에는 자동 해제 금지.
        //   endDive()는 isDiving=false를 동기로 세우지만 finalize(감압위반/노플라이/권장휴식/로그)는
        //   stopDiveWorkout 완료 콜백에서 비동기로 실행됨. 그 사이 1Hz tick이 decoRequired를 지우면
        //   finalize가 '감압 의무 없음'으로 기록 → 위반 누락·노플라이 과소·휴식 과소(안전/데이터 위험).
        if !isDiving && depth <= 0.5 && !isDiveEnding {
            decoRequired = false
        } else {
            // v1.1.4 (2026-06): 표시 배너를 엔진의 하드 감압의무(result.decoRequired = gfHigh 표면천장 > 0.1m)에
            //   '직접·대칭' 연동한다. 이전의 비대칭 히스테리시스(온셋 ceiling>0.3 / 해제 즉시)는 두 결함을 오갔다:
            //   ① 원래버그(stuck-on): 해제를 운영천장<0.05까지 지연 → result.decoRequired=false로 정지필드가 0인데
            //      배너만 true라 "DECO REQUIRED / 수면까지 0분 / 정지 6m·0'" 자기모순.
            //   ② 적대감사 발견(stuck-off): surfaceCeiling∈(0.1,0.3]인 '진짜 하드 의무'가 온셋 게이트(>0.3)를
            //      못 넘고 직전(false) 유지 → 실제 감압 의무가 배너/카드/NDL0/노플라이/로그에서 누락(비보수적).
            //   직접 연동은 둘 다 제거: 배너 true ⟺ result.decoRequired true ⟺ 정지필드≥1(일관), 의무 발생 즉시 표시
            //   (더 보수적), 의무 소멸 즉시 해제. result.decoRequired는 조직 반감기 기반이라 1Hz로 진동하지 않음.
            //   (운영천장(gfLow) 기반 '천천히 상승'은 별개 소프트 가이드로 하드 의무 아님.)
            decoRequired = result.decoRequired
            if result.decoRequired && !vm.decoWasRequiredThisDive {
                // v1.1.7 (감사 P1): 래치 영속 — 위 tick 경로와 동일(복구 finalize의 감압 과소 청구 방지).
                vm.decoWasRequiredThisDive = true
                UserDefaults.standard.set(true, forKey: "diveSession.decoWasRequired")
            }   // v1.1.6: 감압-이력 래치
        }

        // ★ NDL 0 강제: 감압 의무가 남아 있는 한 세션 내내 유지.
        // v1.1.5 (2026-07, 외부 리뷰): 기존 `depth > 0.5` 조건은 surfacing 수면 구간(≤0.5m)에서
        //   NDLStabilizer의 99(∞) 리셋을 통과시켜, 클래식 레이아웃에서 DECO 배지·감압 카드와 NDL "∞"가
        //   한 화면에 동시 표시되는 자기모순을 만들었다. 의무(result.decoRequired, 조직 기반)가 남아 있으면
        //   수면에서도 0으로 클램프 — 감압 카드와 일관. 의무가 실제 off-gassing으로 해제되면 기존 경로대로
        //   99/∞ 복귀. (센서 stuck→surface snap으로 수심 0 오독 케이스에서도 0 표시 = 보수 방향.)
        if decoRequired && isDiving {
            if ndl > 0 { ndl = 0 }
            if displayedNDL > 0 { displayedNDL = 0 }
        }

        decoStopMinutes = result.decoStopMinutes
        firstStopDepth = result.firstStopDepth
        firstStopMinutes = result.firstStopMinutes
        decoSchedule = result.decoSchedule
        predictedNDL3min = result.predictedNDL3min

        // ── Deco stop 카운트다운 관리 ──
        // 사용자가 첫 정지 수심 ±1m 범위에 있으면 정지 활성화
        if decoRequired && firstStopDepth > 0 {
            let atStop = depth >= (firstStopDepth - DiveThresholds.decoStopZoneHalfWidth) && depth <= (firstStopDepth + DiveThresholds.decoStopZoneHalfWidth)
            if atStop {
                if !decoStopActive {
                    // 정지 진입: 총 필요 시간(firstStopMinutes)을 초 단위로 초기화
                    decoStopActive = true
                    decoStopRemainingSeconds = max(firstStopMinutes, 1) * 60
                    addLog("🟥 DECO STOP START @ \(Int(firstStopDepth))m (\(firstStopMinutes) min)")
                    WKInterfaceDevice.current().play(.notification)
                } else {
                    // v1.1.4 (2026-06, 안전 리뷰): 정지 중 엔진 의무(firstStopMinutes)가 '늘어난' 순간을 감지해
                    //   카운트다운을 위로 재동기화한다(과소표시 방지). 예전엔 0 도달 시에만 재동기화돼, 정지수심
                    //   깊은 쪽에서 홀드해 on-gassing으로 엔진이 3→8분으로 늘려도 표시는 옛 값을 계속 드레인해
                    //   잔여시간을 과소표시했다. 매초 무조건 max하면 분단위 값으로 고정돼 초 표시가 얼어붙으므로
                    //   '증가 엣지'에서만 올린다(절대 단축 안 함 — max). 감소/유지 시엔 부드러운 1초 드레인 유지.
                    if firstStopMinutes > vm.previousFirstStopMinutes {
                        decoStopRemainingSeconds = max(decoStopRemainingSeconds, firstStopMinutes * 60)
                    }
                    // 정지 지속: 1초 차감 (1Hz tick)
                    // v1.2 (2026-06 정밀): 표시 카운트다운은 정지 진입 시 1회 초기화 후 매초 감소만 하므로
                    //   엔진 실시간 의무(firstStopMinutes)와 분리돼 있다. 이상 정지수심보다 깊게 홀드하면
                    //   엔진은 계속 on-gassing → firstStopMinutes>0 / decoRequired 유지인데 정적 카운트만 0 도달.
                    //   → 거짓 '완료'(.success) 햅틱이 발생하고 DECO 배너는 안 꺼져 모순 신호가 됨.
                    //   보수: (a) 의무가 남아있으면(decoRequired && firstStopMinutes>0) 절대 '완료' 처리/햅틱 금지하고
                    //         카운트다운을 엔진 reference(firstStopMinutes*60) 이상으로 재동기화(절대 단축 금지),
                    //         (b) '완료' 햅틱/로그는 엔진이 실제로 의무를 해제했을 때만(decoRequired==false 또는 firstStopMinutes==0) 발생.
                    if decoStopRemainingSeconds > 0 {
                        decoStopRemainingSeconds -= 1
                        if decoStopRemainingSeconds == 0 {
                            if decoRequired && firstStopMinutes > 0 {
                                // 엔진 의무 미해제 — 거짓 완료 금지, 엔진 기준으로 재동기화(보수: max로 단축 방지)
                                decoStopRemainingSeconds = max(decoStopRemainingSeconds, firstStopMinutes * 60)
                            } else {
                                addLog("✅ DECO STOP Complete @ \(Int(firstStopDepth))m")
                                WKInterfaceDevice.current().play(.success)
                            }
                        }
                    }
                }
            } else {
                // 정지 수심 벗어남 → 비활성화 (다시 진입 시 새 카운트)
                if decoStopActive {
                    decoStopActive = false
                    addLog("⚠️ Left deco stop zone (depth=\(String(format:"%.1f", depth))m)")
                }
            }
        } else {
            // deco 해제 또는 정지 없음 → 리셋
            if decoStopActive {
                decoStopActive = false
                decoStopRemainingSeconds = 0
            }
        }
        // v1.1.4 (2026-06): 다음 tick의 '증가 엣지' 판정을 위해 이번 tick의 엔진 정지시간을 기록.
        vm.previousFirstStopMinutes = firstStopMinutes

        if decoRequired && !wasDeco {
            // DECO 경고 햅틱은 AlarmEngine 단일 소스 사용
            addLog("🟥 DECO Required (stop @ \(Int(firstStopDepth))m for \(firstStopMinutes)min, total \(decoStopMinutesDisplayText)min)")
        }

        // ── DiveDisplayData 스냅샷 빌드 (렌더러용) ──
        displayData = DiveDisplayData(
            depth: self.depth,
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            ascentRate: ascentRate,
            ndl: displayedNDL,
            heartRate: liveHeartRate,
            diveSeconds: diveSeconds,
            tempDisplay: tempDisplay,
            safetyStopSeconds: safetyStopSeconds,
            safetyStopRequired: safetyStopRequired,
            safetyStopCompleted: safetyStopCompleted,
            isDiving: isDiving,
            tissueLoad: DecoEngine.maxTissueLoading(tissuesPN2),
            gfLow: gfLow,
            gfHigh: gfHigh,
            depthUnit: settingsManager.settings.depthUnit,
            temperatureUnit: settingsManager.settings.temperatureUnit
        )
    }

    // MARK: - Action Button / Force Dive

    private func handleTap() {
        let now = Date()

        // 디버그 패널이 열려있으면 다른 탭 액션 무시
        if showDebugPanel { return }

        // P1-1: 요약/종료 확인 중 루트 탭 차단 — 요약 중 더블탭이 Ready 진입(+워터락 재무장)으로
        //   새 세션을 오염시키던 경로 봉쇄. 확인/요약 화면의 명시 버튼만 유효.
        if showDiveSummary || showDiveEndConfirmation { return }

        // v1.2: 프리다이브 세션 중에는 스쿠버 Ready Mode/다이브종료 탭 로직을 타지 않는다.
        //   프리다이브 화면의 조작(타이머 시작/정지·세션 종료)은 FreediveMainScreen의 버튼이 전담.
        if effectiveDiveMode == .freedive { return }

        // ── 더블탭 감지 (2초 이내) ──
        // 다이빙 중: 워터락 해제 후 명시적 종료 의사 (단일 탭은 우발적 터치 가능성으로 무시)
        // 비-다이빙: Ready Mode 진입/해제 토글
        // v4.0.9: 단일 탭으로 종료 트리거하던 로직 → 더블탭으로 격상 (false positive 방지)
        if let lastPress = lastCrownPressTime,
           now.timeIntervalSince(lastPress) < 2.0 {
            lastCrownPressTime = nil

            // v4.0.9: 워터락 활성 상태 가드 추가 — 워터락이 켜진 채로 탭이 도달했다면
            // 그것은 시스템이 막아주는 정상 동작이 아닌 비정상 신호(가속도 노이즈로 인한 의도치 않은 인식 등).
            // 워터락이 풀린 경우(시스템 자동 또는 사용자 임의)에만 종료 의사로 간주.
            // Phase 4 (조건 2) → 2026-07-25 갱신: VNext에선 더블탭 종료 소환 제거.
            //   당시엔 명시적 'End Dive…' 버튼이 대체 진입점이었으나 그 버튼도 폐기됐다
            //   (다이브 중 터치 컨트롤 없음). 따라서 flag ON에서 수동 종료 진입점은 없고
            //   종료는 자동 감지(출수/surfacing/얕은수심 고착)만 담당한다.
            //   flag OFF(Release·-uirLegacy)면 기존 더블탭 경로 그대로.
            if !UIRenewal.phase4WatchRenderer,
               isDiving && hasSubmergedThisDive
                && !showDiveEndConfirmation && !diveEndConfirmed
                && !sessionController.isWaterLockActive {
                // 다이빙 중 더블탭 = 워터락 풀린 상태에서 사용자가 명시적으로 종료 의사
                triggerDiveEndConfirmation(source: .legacyDoubleTap)
                return
            }

            if !isDiving {
                if isReadyMode {
                    cancelReadyMode()
                } else {
                    enterReadyMode()
                }
            }
            return
        }

        // 첫 번째 탭 — 시간 기록만, 액션 없음
        lastCrownPressTime = now

        // v4.0.9: 다이빙 중 단일 화면 탭은 무시 (마커는 Action Button만, 종료는 더블탭만).
    }

    /// v4.0.9: 다이빙 종료 확인 팝업 트리거 — 다중 경로(탭/surfacing/STUCK-SHALLOW)에서
    /// (v2.0.1 오너 결정 2026-09-13 자동 종료: WaterSubmersionDidEnd 출처(.waterExit)는 삭제 — ScubaSurfaceEndPolicy가 대체)
    /// 일관된 진입 조건과 햅틱/로그를 보장하기 위한 단일 진입점.
    /// 이중 호출 방지를 위한 `!showDiveEndConfirmation && !diveEndConfirmed` 가드는 호출자에서 검증해야 함.
    private func triggerDiveEndConfirmation(source: DiveEndPromptSource, detail: String = "") {
        guard !showDiveEndConfirmation, !diveEndConfirmed else { return }
        showDiveEndConfirmation = true
        diveEndConfirmCountdown = 60
        // P1-1: 출처 상태 머신 — 해제/만료/종료 사유 매핑의 단일 소스.
        vm.diveEndPromptSource = source
        playHaptic(.notification)
        addLog("🛑 End dive prompt (\(source.rawValue)\(detail.isEmpty ? "" : " \(detail)"))")
    }

    // 2026-07-25 (오너 지시): `requestManualDiveEnd()` 삭제 — 다이브 중 화면은 순수 계기판이라
    //   유일한 호출부였던 VNext End 버튼이 폐기됐고, 남겨두면 "수동 종료 경로가 있다"는 잘못된
    //   가이드가 된다(DiveCoordinator.tick 데드코드 함정과 동일 유형). 결과적으로 flag ON(VNext)
    //   에서 `.manual` 프롬프트를 만드는 생산자는 존재하지 않는다 — §"수동 종료" 주석 참고.

    // MARK: - VNext 표시 헬퍼 (P1-3 — 표시 전용, 엔진 계산 불변)

    /// V5(v5ComputedTTS)와 동일한 표시용 TTS — 감압 총량 + 마지막 정지(3m)→수면 상승(9m/min).
    /// 무감압이면 현재 수심→수면 직상승 시간. DecoEngine 계산은 수정하지 않고 표시 계산만 공용화.
    private var displayTTSMinutes: Int {
        if decoStopMinutes > 0 {
            return decoStopMinutes + Int(ceil(3.0 / DecoEngine.ttsTravelRateMpm))
        }
        return Int(ceil(max(0, depth) / DecoEngine.ttsTravelRateMpm))   // v2.0.1: 엔진과 같은 이동 속도
    }

    private var vnextIsFeet: Bool { settingsManager.settings.depthUnit == .feet }

    /// §6: 실화면 높이 단계(소형 워치) — 확인/요약 화면 폰트·간격 축소(하드코딩 금지, 임계 단계).
    private var compactWatch: Bool { WatchLayoutScale.isCompact }

    /// P1-2 재검증: CEIL 표시 — 안전 방향 올림. ceiling보다 얕게 보이면 위반 유도이므로
    /// m는 0.1 단위 올림, ft는 1ft 단위 올림(표시 전용 — 계산 불변).
    private var ceilingDisplayText: String {
        let m = max(0, vm.ceiling)
        if vnextIsFeet {
            return String(Int((m * 3.28084).rounded(.up)))
        }
        return UnitConversion.decimal((m * 10).rounded(.up) / 10, fractionDigits: 1)
    }

    /// 상승률 표시값 — 사용자 단위(ft/min 변환). 색 판정은 m/min 원값(임계 불변)로 VNext 내부 유지.
    private var vnextAscentValueText: String {
        let mpm = abs(vm.presentation.ascentRateDisplay)
        return String(format: "%.0f", vnextIsFeet ? mpm * 3.28084 : mpm)
    }

    private var vnextAscentUnitLabel: String { vnextIsFeet ? "FT/MIN" : "M/MIN" }

    /// 수온 표시값 — 사용자 단위(°F 변환). tempDisplay는 °C 정수.
    private var vnextTempText: String {
        settingsManager.settings.temperatureUnit == .fahrenheit
            ? "\(Int(UnitConversion.celsiusToFahrenheit(Double(tempDisplay)).rounded()))"
            : "\(tempDisplay)"
    }

    private var vnextTempUnitLabel: String {
        settingsManager.settings.temperatureUnit == .fahrenheit ? "F" : "C"
    }

    // MARK: - Session Controller Setup

    private func setupSessionController() {
        let sc = sessionController
        sc.sessionMode = .scuba

        // 의존성 주입
        sc.sensorManager = sensorManager

        // 콜백 바인딩: 다이빙 시작 (정상 경로) — 현재 SessionController가 호출하지 않으므로
        // performDiveStartInitialization 내부에서 routeEstimator.start()를 직접 수행. 이 바인딩은 보존용.
        sc.onDiveStart = { [self] in
            guard !isDiving else { return }
            performDiveStartInitialization()
        }

        // 콜백 바인딩: 수중 재부팅 후 다이빙 재개
        // performDiveStartInitialization과 다름: 조직 리셋 없이 기존 상태 이어받기
        sc.onDiveResume = { [self] elapsedSeconds in
            guard !isDiving else { return }
            addLog("🚨 UNDERWATER REBOOT — Resuming dive (elapsed \(elapsedSeconds)s)")

            isDiving = true
            settingsManager.setDivingActive(true)
            sensorManager.setDiveActive(true)
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): 재개도 새 다이브 시작과 같다 — OS를 새로 읽어 해제 엣지 기준을
            //   시드하고(영속 플래그 금지), 스쿠버 출수 추적을 켠다(setDiveActive(true) 뒤).
            vm.scubaWasOsWaterLocked = WKInterfaceDevice.current().isWaterLockEnabled
            vm.scubaUnlockEdgePending = false
            vm.scubaUnlockArmedAt = nil
            vm.scubaReLockSuppressedDuringUnlockWindow = false
            sensorManager.setScubaSurfaceExitTracking(true)
            // v2.0.1 (출시 게이트 진단): 재개된 다이브는 지금까지 진단 CSV를 한 줄도 쓰지 않았다 —
            //   start()는 performDiveStartInitialization에만 있고 이 콜백은 그 함수를 부르지 않는다
            //   (바로 위 주석의 "performDiveStartInitialization과 다름"). 재개도 새 파일로 수집을 연다.
            //   재부팅 **전** 파일은 다이브 종료의 고아 회수가 가져간다(입수·수중에서 파일 복사를 시작하지
            //   않는다). diveStart는 dive_start 행과 같은 값이라 두 파일이 한 다이브임을 스스로 말한다.
            //   추적 켜기 뒤에 두어 배선 계약(setDiveActive → 추적 켜기 순서, 추적을 켜는 곳은 두 군데)을 유지한다.
            if isDiagnosticLoggingEnabled {
                DiveDebugLogger.shared.start()
                DiveDebugLogger.shared.event("dive_resume", [("diveStart", diagDiveStartEpochText()),
                                                             ("elapsed", "\(elapsedSeconds)")])
            }
            // v1.1.2 (2026-06 audit P2): 수중 재부팅 재개 = 이미 입수했던 다이브. hasSubmergedThisDive를
            //   세우지 않으면 stuck-shallow 자동종료 백스톱(L4474 가드)이 재개된 다이브에서 비활성 →
            //   필터가 얕게 stuck돼도 종료 프롬프트가 안 떠 워터락에 갇힐 수 있다. 입수 이력 복원.
            hasSubmergedThisDive = true

            // v1.2 (2026-06 정밀): 정상 시작(performDiveStartInitialization)은 routeEstimator.start()와
            //   런타임 세션을 켜지만 재부팅 재개 콜백은 둘 다 건너뛰어, 재개 후 경로 샘플링이 멈추고
            //   확장 런타임 세션이 끊긴 채 남았다. 조직 리셋 없이(performDiveStartInitialization 호출 금지)
            //   이 두 가지만 정상 시작과 동일하게 재개한다. (RouteEstimator.tick은 isRunning 가드가 있어
            //   start() 호출 전에는 tick1s 샘플이 무시됨 → 재개 시 명시적 start() 필수.)
            vm.routeEstimator.start()
            #if os(watchOS)
            ensureRuntimeSessionActive()  // isDiving=true이므로 내부 가드 통과 → 끊긴 세션 즉시 재수립
            #endif

            // ── v1.2 (2026-06 audit V1): 재부팅 갭 조직 로딩 — tick1s 갭 보상으로 단일화 ──
            // restorePersistedDiveState()는 수중 재부팅 후보에서 조직을 raw(off-gassing 미적용)로
            // 복원했다(수면 크레딧 금지). 여기서 lastTickTime을 갭 시작점으로 되감으면, 이 콜백을
            // 호출한 같은 tick1s()의 기존 갭 보상 블록(tickGap>2 → compensateGap)이 재부팅 갭
            // 전체를 보수적 수심 max(calcDepth, lastDepth)로 1회 로딩한다 — H1 didCompensateGap이
            // 같은 틱의 정상 deco 오프로드를 스킵하므로 이중 계산/제너레이션 레이스 없음.
            // 갭 시작점 = 조직 저장 시점(tissuesPN2SavedAt, 다이빙 중 10초 주기 영속). 저장 시점이
            // 다이브 시작 이전이면(첫 주기 저장 전 크래시) 다이브 시작으로 클램프 — 시작 전 수면
            // 구간을 수심 로딩하지는 않되, off-gassing 크레딧도 주지 않는다(보수적).
            let savedAtSec = UserDefaults.standard.double(forKey: "tissuesPN2SavedAt")
            let diveStart = sessionController.recoveredDiveStartTime
            var gapStart: Date = savedAtSec > 0
                ? Date(timeIntervalSince1970: savedAtSec)
                : (diveStart ?? Date())  // 타임스탬프 유실 → 다이브 전체를 갭으로 (과보수, 안전 방향)
            if let ds = diveStart, ds > gapStart { gapStart = ds }
            let gapSeconds = max(0, Int(Date().timeIntervalSince(gapStart)))
            // 이 구간(앱이 죽어 있던 시간 + 복구 대기 + 센서 상실 hold)은 수심을 모른 채 한 번에 적산된다 — 수심 상실 중 가장 긴 것이다.
            //   30 s 넘게 이어졌으면 누적에 더해 60 s에 닿으면 NDL·TTS를 '--'로 낸다(표시만 — 갭 보상 입력은 아래 그대로다).
            let resumedLoss = DecoReadingsValidity.afterBlindInterval(
                .init(cumulative: vm.depthLossSecondsThisDive, episode: vm.depthLossEpisodeSecondsThisDive),
                blindSeconds: Double(gapSeconds))
            vm.depthLossSecondsThisDive = resumedLoss.cumulative
            vm.depthLossEpisodeSecondsThisDive = resumedLoss.episode
            latchDecoReadingsIfDepthLossIsLong()
            lastTickTime = gapStart
            // v1.2 (2026-06 audit N1, P0): lastTickTime만 되감으면 갭 보상 블록은 "발화"하지만
            //   조직 보상 초는 V2 워터마크(gapTissueSeconds = now - lastTissueAdvanceTime)로 계산되는데,
            //   lastTissueAdvanceTime은 @State 기본값 = 앱 재시작 시각이라 재부팅 갭이 ~1초로 축소됨 →
            //   재부팅 동안의 N2 로딩이 통째로 누락(NDL 과대/감압의무 과소, 비보수). 워터마크도 갭
            //   시작점으로 함께 되감아 같은 틱의 compensateGap이 전체 갭을 보수적 수심으로 로딩하게 한다.
            //   (적용 시 워터마크는 gapTissueSeconds만큼 전진, 폐기 시 미전진 → 다음 적용이 재포함 — 유실/이중가산 없음)
            lastTissueAdvanceTime = gapStart

            // ── 경과 시간 복구 ──
            // 같은 틱의 갭 보상 블록이 diveSeconds += (갭)을 더하므로, 이중 가산을 막기 위해
            // 갭 이전 구간만 시드한다 (합계 ≈ elapsedSeconds, ±1s).
            diveSeconds = max(0, elapsedSeconds - gapSeconds)

            // v2.2 (lane B): 산소 노출 재개 — 같은 다이브의 10 s 스냅샷이 있으면 그 CNS·OTU와 적산 초를 잇고(이번 틱의 갭 보상이
            //   나머지를 보수 수심으로 적산), 없으면 장부의 잔류에서 다시 시작해 다이브 전체를 같은 보수 수심으로 적산한다.
            vm.oxygenLedger = DiveSessionStore.oxygenExposureLedger
            let o2Seed = OxygenExposureResume.seed(snapshot: DiveSessionStore.scubaLogAccumulators,
                                                   recoveredDiveStartEpoch: diveStart?.timeIntervalSince1970,
                                                   seededDiveSeconds: diveSeconds,
                                                   ledger: vm.oxygenLedger,
                                                   now: Date())
            vm.oxygenExposure = o2Seed.state
            vm.lastO2ExposureDiveSeconds = o2Seed.integratedDiveSeconds

            // ── 엔진 상태 최소 복구 (리셋 아님) ──
            coreEngine.resetAscentRate(initialDepth: calcDepth)
            // 갭 로딩 수심: 재개 수심 vs 크래시 전 영속 최대수심(diveSession.lastDepth) 중 깊은 값 (보수적)
            lastDepth = max(calcDepth, sessionController.recoveredLastDepth)
            ascentRate = 0.0
            ascentRateRaw = 0.0

            let savedSurfaceBar = UserDefaults.standard.double(forKey: "diveSession.surfacePressureBar")
            if savedSurfaceBar > 0 {
                diveSurfacePressureBar = min(savedSurfaceBar, 1.0)
            }
            // v2.0.1 (감사): '미확정' 표시도 함께 복원한다. bar만 되살리면 측정 없이 1.0으로 시작한
            //   고도 다이브가 재부팅 이후 내내 pAtm 1.0으로 굳는다 — 해발 2,000 m(수면 0.79 bar)에서
            //   천장이 (ceilBar-pAtm)*10 환산으로 2.1 m 얕게 보고되고 NDL이 길어지는 부상 방향이다.
            //   재개 직후 첫 틱의 adoptDeferredSurfacePressureIfNeeded()가 새 DiveSensorManager가 받은
            //   첫 유효 측정을 1회, 더 낮을 때만 채택한다(CM 수면 기압은 수중 측정 콜백마다 온다).
            vm.surfacePressureIsProvisional = DiveSessionStore.surfacePressureProvisional

            // maxDepth: 영속된 최대수심(recoveredLastDepth = maxDepthRaw 영속값)까지 복원 —
            // 같은 틱의 compensateGap이 읽는 GF 기준수심과 다이브 로그 모두 보수적 방향.
            maxDepth = max(maxDepth, calcDepth, sessionController.recoveredLastDepth)
            maxDepthRaw = max(maxDepthRaw, calcDepth, sessionController.recoveredLastDepth)

            // 안전정지/알람은 리셋하지 않음 (이전 상태 유지)
            showDiveEndConfirmation = false
            diveEndConfirmCountdown = 60
            diveEndConfirmed = false

            addLog("🫁 Tissues preserved from previous session — dive continues")
            playHaptic(.notification)  // 재부팅 복구 알림 햅틱
        }

        // 콜백 바인딩: 다이빙 종료 (수중 재부팅 복구 후 수면 확인 / 복구 타임아웃)
        // v5 r (2026-05-29) 회귀 수정: 복구 경로에서는 isDiving이 한 번도 true가 안 된 상태라
        //   endDive 첫 줄 `guard isDiving`이 no-op이 됨 → 다이브 로그 미저장 + NoFly/감압락아웃 누락 +
        //   상태엔진/워터락 고착. 진행 중이던 세션을 최소 복원해 endDive가 정상 finalize하도록 함.
        sc.onDiveEnd = { [self] in
            if !isDiving {
                if let start = sessionController.recoveredDiveStartTime {
                    diveSeconds = max(diveSeconds, Int(Date().timeIntervalSince(start)))
                }
                // maxDepth는 재부팅으로 유실 — 저장된 마지막 수심으로 근사
                let recoveredMax = max(maxDepth, maxDepthRaw, sessionController.recoveredLastDepth, calcDepth)
                maxDepth = recoveredMax
                maxDepthRaw = recoveredMax
                isDiving = true
                settingsManager.setDivingActive(true)
                sensorManager.setDiveActive(true)
                finalizeFromRecoveredSession = true   // v1.1.7 (감사 P2): 절단된 수심 기록 표시
                // v2.0.1 (감사 3라운드 F057/F079): 평균 수심·추정 가스도 시드한다 — 종전에는 재실행한 vm의 0이
                //   그대로 저장돼 avgDepth 0.0 / avgSAC 0.0 / 수면압 기준 endBar가 로그에 남았다.
                adoptPersistedLogAccumulatorsForRecoveredDive()
                addLog("🔧 Recovery finalize: seeding session (\(diveSeconds)s, max \(String(format: "%.1f", recoveredMax))m)")
            }
            // v1.1.7 (감사 P1): endDive→finalize 사이 틱이 얼어 있던 워터마크 구간을 수면 크레딧으로
            //   일괄 적산하지 않도록, finalize의 전진보다 앞서 여기서도 전진(중복 무해·보수 방향).
            lastTissueAdvanceTime = Date()
            pendingLoadDepthMax = 0
            endDive(reason: .recoveryCleanup)
        }

        // v1.1.4 (2026-07, 안전 리뷰 P3): sc.onForceEnd 바인딩 제거 — DiveSessionController의 타이머 기반
        //   force-end 기계가 dead code라 이 콜백은 영영 호출되지 않았다(문구-동작 불일치 위험). 실제 종료 경로는
        //   수면 자동 인식 / 다이브 화면 더블탭 / 센서 상실 hold의 Crown 해제+탭(finalizeSensorLostHold)뿐이다.

        // v1.1.4 (2026-07, 안전 리뷰): 수중 추정 상태에서 센서 상실 → 종료하지 않고 'NO SENSOR' hold 표시(로그 저장은
        //   하지 않음 — 종료 시 1회 완성본으로 저장). 워터락은 유지(해제 금지). endDive를 부르지 않아 요약/워터락해제가 없음.
        sc.onRecoverySubmergedHold = { [self] in
            // v1.1.4 (2026-07, 리뷰 수정): 여기서 로그를 저장/전송하지 않는다 — 이전엔 hold 진입 시
            //   (No-Fly/GF/deco 없는) '미완성' 로그를 새 UUID로 저장·전송하고 이후 finalize가 또 다른 UUID로
            //   완성 로그를 저장해, iPhone이 먼저 온 미완성본을 남기고 완성본(다른 ID의 근접 중복)을 버렸다.
            //   → 로그는 finalize(finalizeSensorLostHold→endDive) 한 곳에서만 완성본으로 저장·전송한다.
            //   hold 동안 조직압(tissuesPN2)은 이미 영속돼 있어 데이터 손실 위험이 낮다.
            addLog("🛑 Sensor lost while submerged — NO-SENSOR hold (water lock kept; log saved on end)")
        }

        // 콜백 바인딩: 로그
        sc.onLog = { [self] message in
            addLog(message)
        }

        // 앱 재시작 복구 — 살아 있던 다이브를 이어받으면 그 안에서 연 워크아웃 시리즈가 남은 워크아웃의 회수를 길게 기다린다.
        sensorManager.restoringPersistedSession(true) {
            sc.restoreFromPersistence(enteringFreedive: effectiveDiveMode == .freedive)
        }
    }

    /// 다이빙 시작 시 모든 상태 초기화 (auto-start / force-start 공통)
    /// SessionController.onDiveStart 콜백에서 호출
    /// 워크아웃/워터락은 SessionController가 이미 처리 — 여기서는 다이빙 로직만 초기화
    private func performDiveStartInitialization() {
        guard !isDecoViolationLockout else {
            addLog("🚫 DECO VIOLATION LOCKOUT — Dive blocked", haptic: .failure)
            return
        }

        // v2.1.2: 새 다이브 — 해제 래치를 비운다(이 다이브의 런타임 세션·잠금은 새로 시작한다).
        resetRuntimeGateLatch()

        // Phase 4 (조건 3): 새 세션 시작 = 요약 즉시 철회 + 세대 증가(이전 세션 지연 task 무효화).
        //   재잠수/복구 감지 시 라이브 다이브 화면이 즉시 우선한다.
        diveUIGeneration += 1
        showDiveSummary = false
        showWaterlockReleased = false
        // v2.0 (감사): 감압 위반 경고도 형제 플래그와 함께 내린다 — 아래 직전 다이브 finalize flush **뒤**에서
        //   (v2.1 리뷰 반영: flush가 경고를 다시 켤 수 있다). 이 분기는 위 둘보다 우선순위가 위라, 남아 있으면
        //   새 다이브의 라이브 계기 화면을 선점한다.
        // P1-5: 다이빙 시작 시 브리프 consume — 이 다이빙의 계획으로 소비됨(다음 세션에 잔존 금지).
        connectivity.clearPendingDiveBrief()

        // v1.1.x (유실 수정 · 단일 choke point): 어떤 재잠수 진입부(FSM 자동입수/Ready/수동 Action버튼/레거시)로
        //   들어오든, 세대 증가 전에 직전 다이브의 지연 finalize를 먼저 flush한다. pending이 nil이면 무해한
        //   no-op이며 1회 실행(didFinalize + pending=nil) 보장이라 멱등. 이전엔 FSM 경로(1곳)에만 flush가 있어
        //   Ready/수동/레거시 재잠수 시 세대 불일치로 직전 다이브의 로그·no-fly가 통째로 스킵될 수 있었다.
        vm.pendingScubaFinalize?()
        // v2.1 (2026-09-22, 전체 점검 리뷰): flush된 직전 다이브의 finalize가 감압 위반 경고를 **다시** 켤 수 있다
        //   (경고가 순간 decoRequired가 아니라 요약 래치를 보게 된 뒤로 더 자주). 위에서 내린 뒤 flush가 다시 올리면
        //   그 전체 화면 경고(8 s)가 새 다이브의 수심·NDL을 가린다 — flush 뒤에 한 번 더 내린다.
        showDecoViolationAlert = false
        // v1.1.5 (2026-07, 외부 리뷰 P1 개정): flush 여부와 '무관하게' 시작 시점 영속 불변식을 항상 보장.
        //   (a) flush가 방금 직전 다이브를 저장하고 finalizeSessionPersistence로 state=idle + startTime/
        //       lastDepth 제거 + clearWaterLockFlag를 수행한 경우 — 재확정 필요.
        //   (b) finalize가 '이미 완료'된 뒤 8초 화면 유지 창의 postDive→diving 재잠수 — 재진입
        //       handlePhaseTransition(from:.postDive)은 startTime을 기록하지 않아 state="diving"인데
        //       startTime=0 → 크래시 시 stale 판정으로 복구 폐기되던 갭. ensure가 누락분만 채운다
        //       (기존 유효 startTime은 보존 — 세션 최초 시각 원칙). 워터락 플래그도 여기서 재확정
        //       (persistState가 최신 플래그를 함께 영속 → '워터락 영속값 false 잔존' 문제 해소).
        if !sessionController.isWaterLockActive {
            sessionController.engageWaterLockOnly()   // 플래그+시스템 잠금 재확정(워크아웃 재시작 없음, 디버그 가드 내장)
        }
        sessionController.ensureActiveSessionPersistence()

        isDiving = true
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 해제 엣지 기준을 **OS를 새로 읽어** 시드한다 —
        //   영속된 diveSession.waterLockActive(앱 플래그)로 시드하면 재실행 직후 유령 엣지가 생긴다.
        vm.scubaWasOsWaterLocked = WKInterfaceDevice.current().isWaterLockEnabled
        vm.scubaUnlockEdgePending = false
        vm.scubaUnlockArmedAt = nil
        vm.scubaReLockSuppressedDuringUnlockWindow = false
        // v2.1 (2026-09-25): Ready 해제 감지의 래치도 여기서 내린다(Ready 자동·수동 시작이 이 경로로 온다).
        vm.readyWaterLockSeen = false
        settingsManager.setDivingActive(true)
        // v1.1.4 (델타 감사 HIGH): 세대 증가 — 직전 다이브의 지연 finalize가 남아 있으면 세대 불일치로
        //   전체 스킵되어(아래 endDive finalize 가드) 이 새 다이브의 상태/영속/스냅샷을 클로버하지 못한다.
        vm.diveSessionGeneration += 1
        vm.decoWasRequiredThisDive = false   // v1.1.6: 감압-이력 래치 리셋(다이브 시작)
        vm.decoReadingsInvalidThisDive = false           // 수심 상실로 NDL·TTS가 무효인 래치도 다이브 단위
        vm.depthLossSecondsThisDive = 0
        vm.depthLossEpisodeSecondsThisDive = 0
        DiveSessionStore.decoReadingsInvalid = false
        vm.surfacedWithDecoObligation = false            // v2.0.1: 요약 DECO 래치도 다이브 단위
        DiveSessionStore.surfacedWithDecoObligation = false
        // v2.0.1 (감사 P2): 물 접촉 증거를 다이브 단위로 되돌린다. 이전 다이브의 출수(.confirmedExited)가
        //   남아 있으면 이번 다이브의 센서 상실이 S3′로 완화돼 SENSOR LOST가 caution으로 강등된다.
        vm.waterContactEvidence = .unknown
        vm.waterContactEvidenceAt = .distantPast
        // v2.0 (2026-09, 전체 감사): 지점 표시 초기화는 **flush 뒤**여야 한다.
        //   종전에는 위 diveUIGeneration 증가 옆(flush보다 10줄 앞)에 있었다. 그런데 flush가 실행하는
        //   finalizeScubaDiveEnd → saveDiveLogLocally는 `markers: vm.diveMarkers.isEmpty ? nil : ...`을
        //   읽으므로, 직전 다이브의 액션버튼 지점이 항상 nil로 저장됐다. 마커는 메모리에만 있다가 로그
        //   저장 시 처음 영속되므로 복구 수단이 없다 — 아이폰 전송본과 SwiftData 양쪽 모두 비어 있었다.
        //   (도달 경로: HK stopDiveWorkout 콜백이 지연되는 사이 다이버가 다시 하강 → 재잠수 진입.)
        //   같은 이유로 이미 flush 뒤에 놓여 있는 다른 다이브 단위 리셋들과 자리를 맞춘다.
        vm.diveMarkers.removeAll()           // v2.0: 지점 표시는 다이브 단위 — 이전 다이브 것이 섞이지 않게
        finalizeFromRecoveredSession = false // v1.1.7: 복구-절단 표시 리셋(다이브 시작)
        UserDefaults.standard.removeObject(forKey: "diveSession.decoWasRequired")   // v1.1.7: 영속 래치도 새 다이브에서 리셋
        vm.gfAnchorDepthM = 0                                                        // v1.1.7: GF 앵커도 새 다이브에서 리셋
        UserDefaults.standard.removeObject(forKey: "diveSession.gfAnchorDepthM")
        vm.estimatedGasUsedLiters = 0        // v1.1.x: 예상 가스 소비 리셋 + SAC 베이스라인(현재 고정 기본값) 캐시
        vm.lastGasDiveSeconds = 0
        vm.gasHeartRateLatch = GasEstimator.HeartRateLatch()   // v2.0.1 (F052): 지난 다이브의 심박을 새 다이브에 넘기지 않는다
        vm.gasBaseline = PersonalBaseline.load()
        // v2.2 (lane B): 산소 노출 — 장부의 잔류 CNS를 지금까지 반감기 90분으로 배출해 이어받는다. 이 자리는 위의 직전 다이브
        //   finalize flush **뒤**라 그 다이브의 종료 CNS·OTU가 이미 장부에 들어가 있다. 메모리 사본 대신 원본을 다시 읽는다 —
        //   이 뷰가 살아 있는 동안 원격 초기화·최초 실행 퍼지가 키를 지웠을 수 있다.
        //   v2.2 (cns 레인): 장부가 없으면(업데이트 후 첫 다이브·퍼지 뒤) 먼저 최근 로그로 복원한다 — 멱등. 복원할 수 없으면 잔류는
        //   '알 수 없음'으로 시작한다(0으로 가정하지 않는다 — 오너 결정 2026-09-27 §3).
        DiveLogStore.shared.restoreOxygenLedgerIfNeeded()
        vm.oxygenLedger = DiveSessionStore.oxygenExposureLedger
        vm.oxygenExposure = vm.oxygenLedger.startingDive(at: Date())
        vm.lastO2ExposureDiveSeconds = 0
        diveSeconds = 0
        depthSampleSum = 0.0
        depthSampleCount = 0
        avgDepth = 0.0

        // ━━━ UX: 다이빙 시작 피드백 — 2초간 "DIVING" 스플래시 ━━━
        showDiveStartSplash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [self] in
            showDiveStartSplash = false
        }

        // ━━━ 입수 이력 초기화 — 새 다이빙 세션 시작 ━━━
        hasSubmergedThisDive = false

        // 센서/필터에 다이빙 활성 상태 전달 → 0m 드롭 보호 시작
        sensorManager.setDiveActive(true)
        // v1.1.5 (2026-07, 리뷰 P-1): 갭-보상 HK 이력 초기화 — 직전 다이브 샘플이 새 다이브의
        //   첫 갭 보상에 흡수돼 수면 인터벌을 과잉 로딩(과보수)하는 것을 방지.
        sensorManager.clearHKDepthHistoryForNewDive()
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 스쿠버 출수 증거·물 밖 적립·keep-alive 확장을 켠다.
        //   setDiveActive(true) **뒤**여야 한다(그쪽이 래치·onset·적립을 리셋). 켜는 곳은 여기와 onDiveResume뿐 —
        //   프리다이브·복구 무장 경로는 켜지 않는다(FreediveStateEngine이 읽는 isUnavailable 불변).
        sensorManager.setScubaSurfaceExitTracking(true)

        // ━━━ v1.2 (2026-06 정밀): 시작 시점 GF·수심밀도 1회 확정 ━━━
        // Ready(armed) 중 수신된 waterType/GF 변경은 onChange에서 deferred되고(아래 게이트),
        //   Ready→diving은 같은 DiveMainView 마운트라 onAppear가 재발화하지 않아 그 다이브에
        //   미반영됐었다(담수→해수 시 표시수심·N2 입력 ~2.4% 얕게=약한 비보수).
        //   여기서 다이브 시작 1회만 사용자 선택값으로 확정 — 조직 carry-forward(아래)·deco 틱은
        //   모두 이 확정값 기준으로 시작되므로 '진행 중 GF 점프/NDL 불연속' 원칙(CLAUDE.md)은 그대로
        //   지켜진다(onChange 게이트는 불변, 다이브 중 재적용 없음).
        // v1.1.4 (2026-07, 리뷰 P2 후속): Ready 중 iPhone에서 수신돼 큐잉된 엔진 설정(GF/수질/ppO2/목표/
        //   NDL조기경고)을 '이번 다이브' 시작에 먼저 확정 — 아래 startCL/waterType/스냅샷이 최신값을 읽는다.
        //   (예전엔 pendingSettings가 세션 종료에만 적용돼, 아래 주석의 '시작 시점 확정' 약속과 달리
        //   Ready 중 변경이 다음 다이브로 밀렸다. 모드/HK 키는 여기서 적용 안 함 — 함수 주석 참조.)
        settingsManager.applyPendingSettingsForDiveStart()
        let startCL = settingsManager.settings.conservativeLevel
        gfLow = startCL.gfLow
        gfHigh = startCL.gfHigh
        applyWaterType(settingsManager.settings.waterType)
        // v1.1.4 (2026-07, 안전 리뷰): Ready 모드 중 iPhone에서 바꾼 탱크 설정(Nitrox O₂% 등)을 이 다이브
        //   시작 시점에 1회 확정 적용 — 예전엔 드롭돼 옛 O₂%로 다이브 전체가 돌던 문제 수정. 첫 deco 틱
        //   전이라 '다이브 중 가스 변경 없음' 불변식은 유지(loadTankConfig가 이후 확정값을 읽음).
        settingsManager.applyPendingTankConfig()
        // v1.1.4 (2026-07, 리뷰 P1): 이 다이브의 탱크/GF를 스냅샷 — 로그 저장/전송(endDive에서
        //   setDivingActive(false)의 pending 적용 '이후' 실행됨)이 다음 다이브용 설정을 섞지 않도록,
        //   저장 경로는 이 스냅샷을 단일 진실로 읽는다.
        let snapshotTank = loadTankConfig()
        vm.diveTankConfigSnapshot = snapshotTank
        vm.diveGfLowSnapshot = startCL.gfLow
        vm.diveGfHighSnapshot = startCL.gfHigh
        vm.diveModeSnapshot = settingsManager.settings.diveMode
        // v1.1.4 (2026-07, 리뷰 P2 후속): 스냅샷을 UserDefaults에도 영속 — 수중 재부팅 복구 프로세스는
        //   performDiveStartInitialization을 건너뛰어(조직 리셋 회피) vm 스냅샷이 nil인데, 재실행 직후
        //   WC applicationContext replay가 isDivingActive=false 창을 타고 설정을 덮으면 nil 폴백이
        //   '이 다이브가 돈 값'이 아닌 새 설정을 로그에 기록했다. 복구 시 restorePersistedDiveState가
        //   이 영속값을 vm 스냅샷으로 재수화한다(WatchSettingsManager의 복구창 가드와 이중 방어).
        let snapDefaults = UserDefaults.standard
        if let tcData = try? JSONEncoder().encode(snapshotTank) {
            snapDefaults.set(tcData, forKey: "diveStartSnapshot.tankConfig")
        }
        snapDefaults.set(startCL.gfLow, forKey: "diveStartSnapshot.gfLow")
        snapDefaults.set(startCL.gfHigh, forKey: "diveStartSnapshot.gfHigh")
        snapDefaults.set(settingsManager.settings.diveMode.rawValue, forKey: "diveStartSnapshot.diveMode")
        // 2.2 (lane timezone, 오너 결정 §8): 다이브 시작 시의 시간대 — 로그의 '현지 다이브 시각'의 근거.
        //   영속해서 수중 재부팅 복구 finalize가 (귀국 뒤 재실행이라도) 다이브 당시 시간대를 적게 한다.
        let startZone = DiveTimeZoneStamp.capture(at: Date(), source: .recordedAtDive)
        vm.diveTimeZoneSnapshot = startZone
        DiveSessionStore.diveStartTimeZone = startZone

        // ━━━ v1.2 (2026-06 점검9): 고도 보정 — 수면 기압 1회 스냅샷 ━━━
        // sanity 윈도우 0.6...1.1 bar(티티카카 3,800m≈0.64bar 포함) 검증 후 min(측정, 1.0) 클램프 →
        //   pAtm<=1.0 보장(보수 방향만: NDL 비증가·천장 비감소, DecoEngine 배치8 주석 증명).
        // 윈도우 밖/미수신은 1.0 폴백(기존 해수면 동작) + 로그. 다이브 중 불변 — 시작 스냅샷 고정.
        // 조직 초기화/표면 off-gassing의 1.01325 고정(아래 H2 블록·hydrateTissuesAtSurface·복원 off-gas)은
        //   의도된 보수 설계(배치8: 로딩은 해수면 기준 고정) — pAtm 연결 대상 아님(변경 금지).
        if let measuredBar = sensorManager.latestSurfacePressureBar, (0.6...1.1).contains(measuredBar) {
            diveSurfacePressureBar = min(measuredBar, 1.0)
            vm.surfacePressureIsProvisional = false   // v2.0.1: 실측으로 확정 — 뒤늦은 채택 불필요
            if measuredBar < 0.95 {
                addLog("⛰️ Altitude dive — surface \(String(format: "%.3f", measuredBar)) bar → pAtm \(String(format: "%.3f", diveSurfacePressureBar))")
            }
        } else {
            if let outOfRange = sensorManager.latestSurfacePressureBar {
                addLog("⚠️ Surface pressure \(String(format: "%.3f", outOfRange)) bar outside 0.6...1.1 sanity — pAtm fallback 1.0")
            }
            diveSurfacePressureBar = 1.0
            // v2.0.1 (감사 P0): **측정 없이** 폴백했으므로 미확정으로 표시한다 — 입수 후 첫 유효
            //   측정을 tick1s의 adoptDeferredSurfacePressureIfNeeded()가 1회, 보수 방향으로만 채택한다.
            //   (범위 밖 값도 미확정으로 둔다. 센서가 이상값을 한 번 뱉었다고 해서 고도 보정을
            //   영영 포기할 이유는 없고, 채택 쪽에서 같은 sanity 윈도우를 다시 건다.)
            vm.surfacePressureIsProvisional = true
        }

        UserDefaults.standard.set(diveSurfacePressureBar, forKey: "diveSession.surfacePressureBar")
        // v2.0.1 (감사): 미확정 여부도 bar와 **함께** 영속한다. 종전에는 bar만 영속해서, 수중 재부팅
        //   재개(onDiveResume)가 값은 되살리고 '아직 실측이 아니다'라는 사실은 잃었다 — 측정 없이
        //   1.0으로 시작한 고도 다이브가 재부팅 이후 내내 pAtm 1.0으로 굳는다(비보수).
        DiveSessionStore.surfacePressureProvisional = vm.surfacePressureIsProvisional

        // CSV 진단 로그 시작 — DEBUG 빌드는 항상, Release는 히든 개발자모드 해제 시에만(정상 사용자 배터리 보호).
        //   개발자모드 플래그는 iPhone에서 applicationContext로 동기화되어 UserDefaults("developerModeUnlocked")에 저장됨.
        if isDiagnosticLoggingEnabled {
            DiveDebugLogger.shared.start()
            // v2.0.1 (출시 게이트 진단): 파일의 첫 데이터 행. 수중 재부팅으로 갈라진 두 CSV를 잇는
            //   열쇠(다이브 시작 epoch)를 여기와 dive_resume 양쪽에 같은 값으로 싣는다.
            DiveDebugLogger.shared.event("dive_start", [("diveStart", diagDiveStartEpochText())])
        }

        // AI Analytics 초기화
        sampleBuffer.reset()
        realTimeAnalyzer.reset()
        riskIndex = 0
        displayedRiskIndex = 0
        riskIndexHistory.removeAll()
        riskLevel = .low

        // CoreEngine 초기화 (AlarmEngine + StateMachine + NDLStabilizer)
        coreEngine.reset()
        alarmBanner = .idle
        alarmEngineActiveAlarms = []

        // 스쿠버: 새 다이빙 시작 시 maxDepth를 현재 수심으로 초기화 — 직전(더 깊은) 다이빙 값이
        //   반복(더 얕은) 다이빙 로그로 새는 것 방지. 직전 다이빙은 이미 finalizeScubaDiveEnd에서 저장됨.
        //   (재부팅 복구 경로 onDiveResume/restorePersistedDiveState의 max()는 의도적이므로 건드리지 않음)
        maxDepth = calcDepth
        maxDepthRaw = calcDepth

        // 안전정지: AlarmEngine.reset()이 처리, 여기서는 UI 상태만 동기화
        safetyStopRequired = false
        safetyStopCompleted = false
        safetyStopSeconds = 0
        showSafetyStopOverlay = false
        showSafetyStopCompleteBanner = false

        // 상승속도 초기화 (coreEngine 경유)
        coreEngine.resetAscentRate(initialDepth: calcDepth)
        lastDepth = calcDepth
        ascentRate = 0.0
        ascentRateRaw = 0.0

        // NDL 안정화 리셋 (coreEngine.reset()에서 처리됨, UI 동기화만)
        displayedNDL = 99
        addLog("🔍 NDL RESET (dive start) ndl=\(ndl) depth=\(String(format:"%.1f",depth))")

        // GPS 입수 위치 기록
        // v1.1.7 (2026-09, 출시 감사): 캐시 좌표를 나이 검사 없이 채용했다. diveLocationManager는
        //   잠수 확정 시 stopUpdating()되고 prepareEntry/startUpdating은 onAppear에서만 호출되므로,
        //   화면을 벗어나지 않고 시작한 두 번째 다이브에서 currentCoordinate는 **직전 다이브의
        //   입수 좌표**다 — 그것이 새 다이브의 입수 지점으로 로그와 지도에 남았다.
        //   DiveRouteLocationManager.captureEntry는 이미 같은 이유로 5분 나이 게이트를 갖고 있다.
        entryCoordinate = diveLocationManager.freshCoordinate(maxAge: entryFixMaxAgeSeconds)
        exitCoordinate = nil
        // 수온 초기화
        tempSamples = []
        minTemp = 99.0
        maxTemp = -99.0
        vm.lastAccumulatedTemperatureSampleAt = sensorManager.lastTemperatureSampleAt   // v2.0.1: 시작 전 표본은 적립하지 않는다
        temperatureEstimator.reset()  // EMA/데드존 내부 상태 리셋 (이전 다이빙 잔류 방지)

        // 햅틱 알람 리셋
        depthAlarmFired = false
        timeAlarmFired = false
        tempAlarmFired = false
        showDiveEndConfirmation = false
        diveEndConfirmCountdown = 60
        diveEndConfirmed = false  // 새 다이빙 시작 시 리셋

        // H2: 비행금지 잔여는 UI/노플라이 표시용으로만 사용하고, 조직 질소 초기화와 분리한다.
        //   no-fly 만료(~12-24h)는 완전 배출(~53h)보다 짧으므로, 만료를 조직 초기화 신호로 쓰면
        //   반복잠수에서 잔류질소를 과소평가(안전 위험)한다. 조직은 항상 직전 상태를 carry-forward하고,
        //   표면평형 리셋은 저장된 조직이 없거나 손상(count≠16)일 때만. (수면 인터벌 off-gassing은
        //   세션 중 엔진 surface tick + 앱 재시작 시 restorePersistedDiveState의 실제 exp 감쇠가 처리.)
        isRepetitiveDive = (noFlyUntil.map { $0 > Date() } ?? false)
        if tissuesPN2.count != 16 {
            // v1.2 (2026-06 점검9 재확인): 조직 초기화는 해수면 1.01325 고정 유지 — 의도된 보수 설계(배치8).
            //   고도에서 실제 표면 평형 PN₂는 이보다 낮으므로 1.01325 초기화는 잔류 N₂ 과대평가(보수) — 변경 금지.
            let pAtm = 1.01325  // bar
            let fN2Surface = 0.7808
            let inspiredPN2 = (pAtm - 0.0627) * fN2Surface  // ≈ 0.7405 bar
            tissuesPN2 = Array(repeating: inspiredPN2, count: 16)
            decoRequired = false
            ceiling = 0.0
            ndl = 99
            addLog("🫁 Tissues reset to surface equilibrium (no valid prior state)")
        } else {
            addLog("🫁 Tissues carried forward (residual N2 preserved; repetitive=\(isRepetitiveDive))")
        }

        addLog("✅ Dive Started", haptic: .start)

        // Estimated Dive Route — 모든 다이빙 시작 경로에서 동일하게 시작
        // (sc.onDiveStart는 SessionController가 호출하지 않으므로 여기서 직접)
        if let gpsEntry = DiveRouteLocationManager.shared.captureEntry() {
            entryCoordinate = gpsEntry
        }
        vm.routeEstimator.start()

        if let entry = entryCoordinate {
            addLog("📍 Entry: \(String(format: "%.4f, %.4f", entry.latitude, entry.longitude))")
        }

        #if os(watchOS)
        startExtendedRuntimeSession()
        // 워크아웃/워터락은 DiveSessionController.enterDiving()에서 이미 처리됨

        // v1.1.2 (2026-06): 레거시 diveLocationManager 연속 GPS 정지(잠수 확정 시).
        //   입수 좌표는 위에서 이미 확정됨(L5408 currentCoordinate 폴백 + L5449 DiveRouteLocationManager.captureEntry).
        //   수중에서는 kCLLocationAccuracyBest 연속 측위가 무의미 + 배터리 낭비. 출수 좌표는
        //   DiveRouteLocationManager.captureExit(수면 재시작)가 담당하고, finalizeScubaDiveEnd의
        //   currentCoordinate 폴백은 정지 후에도 마지막 캐시값을 유지(nil화 아님) → 입수/출수 캡처 비훼손.
        //   stopUpdating()은 isUpdating 가드로 멱등 — 기존 onDisappear/finalize 정지와 충돌 없음.
        diveLocationManager.stopUpdating()
        #endif
    }

    private func setupNotificationObserver() {
        // 기존 토큰이 있으면 먼저 해제 (중복 등록 방지)
        removeNotificationObservers()

        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: .ForceDiveStart,
                object: nil,
                queue: .main
            ) { note in
                // v2.0.1 (감사 3라운드 F008·F014·F021): "Arm Dive"(ForceDiveIntent)가 보내는 mode=armed_only를
                //   종전에는 버렸다 — 두 인텐트가 물리 버튼과 완전히 같은 경로를 탔다(Ready에서 수심 0 다이브 시작).
                let armedOnly = (note.userInfo?["mode"] as? String) == "armed_only"
                handleActionButtonPress(armedOnly: armedOnly)
            }
        )

        // v1.1.4 (2026-07, 리뷰 P1): .SettingsReceived / .TankConfigReceived 중복 옵저버 제거 —
        //   설정/탱크 적용은 WatchSettingsManager.handleSettingsReceived/handleTankConfigReceived가
        //   단일 소스다(세션/Ready/복구창 → merge+pending 큐잉, idle → 직접 적용). 예전 이 중복 경로는
        //   (a) 수신 원본을 레거시 'appSettings' 키에 무가드로 저장해 세션 보호를 우회했고(읽는 코드 없음
        //   — WatchSettingsManager 첫실행 purge 목록에만 존재하는 죽은 키), (b) 탱크 경로가 복구 후보
        //   창(recoveryCandidate)을 보지 않아 복구 대기 중 진행 다이브의 가스를 즉시 덮을 수 있었다.

        // 로그 동기화 요청 수신
        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: .SyncLogsRequested,
                object: nil,
                queue: .main
            ) { _ in
                // v1.1.7 (2차 감사): 빈 핸들러였다 — 아이폰이 재연결마다 보내는 재동기 요청이 아무 일도
                //   하지 않아, 전송 실패로 미동기화 상태인 로그의 '자동 복구 채널'이 사실상 없었다.
                //   syncUnsyncedToiPhone은 이미 멱등(synced 집합 필터 + 전송 중복 제거)이라 안전하다.
                diveLog("📥 iPhone requested log sync — resending unsynced logs")
                DiveLogStore.shared.syncUnsyncedToiPhone()
            }
        )

        // 수중 잠김 이벤트 수신 (워치 전용)
        #if os(watchOS)
        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: .WaterSubmersionDidBegin,
                object: nil,
                queue: .main
            ) { [self] _ in
                // v1.1.4 (2026-07): queue:.main 전달이라 이 클로저는 항상 메인스레드에서 실행된다 → MainActor로
                //   간주하고 동기 실행한다(Task 홉 제거 → 순서 재정렬 foot-gun 해소 + Swift6 nonisolated 경고 해소).
                MainActor.assumeIsolated {
                    addLog("💧 Submersion began")
                    vm.waterContactEvidence = .submerged   // v1.1.4 Ready 수몰-보류 + v1.1.5 출수증거(물속 관측)
                    vm.waterContactEvidenceAt = Date()     // v2.0.1: 관측 시각 — 낡은 증거가 완화 근거가 되지 않게
                    if effectiveDiveMode == .freedive,
                       freediveEngine.sessionActive,
                       freediveSessionDiscipline.usesDepthSensor {
                        freediveEngine.confirmSubmersion()
                    }
                    // 사용자가 Crown으로 워터락을 푼 뒤 세션을 끝내지 않고 재입수하면 재잠금이 필요하다.
                    // v1.1.5 (2026-07, 사용자 보고 "수면에서 워터락이 한번에 안 풀림"): 종료 확인(60s 카운트다운)
                    //   중에는 재잠금하지 않는다 — 그 창은 사용자가 '방금 의도적으로 Crown 해제'해 확인 버튼을
                    //   탭하려는 순간인데, 수면에서 손목이 첨벙거리며 submersion 이벤트가 재발화하면 해제하자마자
                    //   다시 잠겨 버튼을 누를 수 없었다. 재하강으로 확인 창이 닫히면(tick의 reDescentDepth 분기)
                    //   그 지점에서 재잠금해 수중 터치 차단 안전망은 유지된다.
                    // v2.0.1 (오너 결정 2026-09-13 자동 종료): 재잠금 **전에** OS 레벨을 샘플한다 — DidEnd에서 앱 플래그가
                    //   내려간 직후 이 재잠금이 다음 틱보다 먼저 오면, 다이버의 크라운 해제 엣지를 틱이 못 본다.
                    if effectiveDiveMode == .scuba {
                        noteScubaOsWaterLock(WKInterfaceDevice.current().isWaterLockEnabled)
                    }
                    if isDiving && !sessionController.isWaterLockActive && !showDiveEndConfirmation {
                        // v2.1 (2026-09-25, 리뷰 반영): 보류는 **입수 이력이 있는** 다이브에서만. 갑판 수동 시작 다이브는 이제
                        //   해제가 10 s 창을 무장할 수 있는데(물 밖 보고가 늦으면), 그 창 안에 입수하면 이 DidBegin은 물 튐이 아니라
                        //   **입수 그 자체**다 — 보류하면 하강 중에 터치가 최대 10 s 살아 있다. 곧바로 다시 잠근다(다음 틱의 OS
                        //   잠김이 R4로 무장을 취소한다).
                        if vm.scubaUnlockArmedAt != nil && hasSubmergedThisDive {
                            // v2.0.1: 해제 무장 창(≤ 10 s, 수심 ≤ 1.2 m) 동안에만 재잠금을 미룬다 — 벽을 잡은 손목의 물 튐이
                            //   방금 푼 워터락을 다시 걸면 창이 곧바로 취소된다. 창이 종료 없이 닫히면 틱이 복원한다.
                            vm.scubaReLockSuppressedDuringUnlockWindow = true
                            addLog("⏸️ Water lock re-engage deferred — unlock window armed")
                        } else {
                            // v1.1.4 (2026-07, 실사용 감사): enableWaterLock() → engageWaterLockOnly().
                            //   다이빙 중 재하강 재잠금에 enableWaterLock을 쓰면 startDiveWorkout이 동반되어 '이미 살아있는'
                            //   HK 다이브 워크아웃을 stop&restart → 깊이 스트림이 끊긴다. isDiving 중엔 워크아웃이 반드시
                            //   돌고 있으므로 워터락만 재무장한다.
                            sessionController.engageWaterLockOnly()
                            addLog("🔒 Water lock re-engaged (re-descent detected, workout kept)")
                        }
                    }
                }
            }
        )

        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: .WaterSubmersionDidEnd,
                object: nil,
                queue: .main
            ) { [self] _ in
                // v1.1.4 (2026-07): queue:.main → 항상 메인스레드 실행. MainActor로 간주하고 동기 실행.
                MainActor.assumeIsolated {
                    addLog("💧 Submersion ended — surface confirmed")
                    vm.waterContactEvidence = .confirmedExited   // v1.1.4 Ready 수몰-보류 + v1.1.5 독립적 출수 증거 확정
                    vm.waterContactEvidenceAt = Date()           // v2.0.1: 관측 시각 — S3′ 완화는 최근 출수에만
                    // `notSubmerged`는 실제 출수 신호지 Water Lock 해제 신호가 아니다.
                    // 수심 프리다이브는 필터 지연/센서 스테일과 무관하게 즉시 회복 화면으로 자동 전환한다.
                    if effectiveDiveMode == .freedive,
                       freediveEngine.sessionActive,
                       freediveSessionActive,
                       freediveSessionDiscipline.usesDepthSensor {
                        for event in freediveEngine.confirmSurface(now: Date()) {
                            handleFreediveEvent(event)
                        }
                    // v1.1.4 (2026-07, 안전 리뷰): 센서 상실 hold 중이면 다이버가 수면 도달 → 안전하게 종료(로그 보존됨).
                    } else if sessionController.sensorLostHoldActive {
                        finalizeSensorLostHold()
                    } else if isDiving && hasSubmergedThisDive {
                        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 출수 확인창(.waterExit)과 승격을 삭제했다.
                        //   종전에는 출수마다 .notification + 60초 카운트다운 창을 열었고, 손목이 다시 잠기면 닫혔다가
                        //   다음 출수에 또 열렸다 — 벽을 잡은 다이버에게 진동이 반복됐다(빌드 147 수영장 보고). 그 창은
                        //   거짓 '수심 없음' 오버레이를 가리는 유일한 수단이기도 했다. 이제 종료는 틱의
                        //   ScubaSurfaceEndPolicy가 (A) 워터락 해제 / (B) 물 밖 2분으로 판정한다. 여기서는 기록만 한다.
                        addLog("💧 Exit evidence — end decided by ScubaSurfaceEndPolicy")
                    } else if isReadyMode {
                        addLog("ℹ️ Water exit detected in Ready Mode — press Action Button to dive")
                    }
                    // 시스템 Water Lock은 사용자가 Crown으로 풀 때까지 유지된다.
                    sessionController.synchronizeWaterLockState()
                    // v2.0.1 (오너 결정 2026-09-13 자동 종료): 방금 동기화로 앱 플래그가 내려갔을 수 있다 — 다음 틱 전에
                    //   DidBegin 재잠금이 오면 틱은 해제를 못 본다. OS 레벨을 지금 샘플해 엣지를 래치한다(스쿠버만).
                    if effectiveDiveMode == .scuba {
                        noteScubaOsWaterLock(WKInterfaceDevice.current().isWaterLockEnabled)
                    }
                    freediveWaterLockActive = sessionController.isWaterLockActive
                }
            }
        )
        // v1.1.7 (감사): 런처 단계에서 CM이 먼저 시작돼(권한 프라이머) 옵저버 없는 사이에 잠김 전이가
        //   지나갔을 수 있음 — 옵저버 등록 직후 현재 잠김 상태를 재게시받아 waterContactEvidence 공백 방지.
        WaterSubmersionManager.shared.republishCurrentState()
        #endif
    }

    /// NotificationCenter 옵저버 해제
    private func removeNotificationObservers() {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
    }

    // MARK: - Action Button Ready Mode

    /// Action Button 누름 시 상태에 따른 분기 처리
    /// v2.4: diving → 마커 기록, idle → Ready 진입, ready → Ready 해제
    /// 버튼은 diving을 직접 만들지 않는다 — DiveStateEngine이 depth 기반 전이 수행
    private func handleActionButtonPress(armedOnly: Bool = false) {
        // 디바운스: 1초 이내 연속 호출 방지 (OS 중복 전달 대응)
        let now = Date()
        if let lastPress = lastActionButtonTime, now.timeIntervalSince(lastPress) < 1.0 {
            return
        }
        lastActionButtonTime = now

        // P1-1: 요약/종료 확인 중 Action Button 차단 — 요약 중 Ready/마커 진입으로 종료 흐름을
        //   중단시키지 않는다(클릭 무해 처리). 재잠수는 실제 하강(FSM)으로만 시작된다.
        if showDiveSummary || showDiveEndConfirmation {
            WKInterfaceDevice.current().play(.click)
            addLog("ℹ️ Action Button ignored (summary/end-confirmation active)")
            return
        }

        // v2.0.1 (감사 3라운드 F008·F014·F020·F021·F003): "Arm Dive" 인텐트는 **무장만** 한다 —
        //   ForceDiveIntent.swift 헤더 계약: 수심 0에서 dive phase 직접 진입 금지. 종전에는 armed_only를 읽는 코드가
        //   없어 Ready 상태에서 실행하면 forceEnterDiving + 워터락 + 다이브 초기화가 수심 0에서 돌았고, 프리다이브
        //   세션에서는 타이머 토글·종료 확인까지 트리거했다. 진행 중인 어떤 세션에도 개입하지 않고, 스쿠버 idle에서
        //   Ready로만 들어간다(실제 다이브 전환은 수심 FSM). 판정은 물리 버튼과 같은 라우팅을 쓴다 — hold·복구
        //   대기에서는 .enterReady가 나오지 않는다.
        if armedOnly {
            let route = ActionButtonScubaRoute.route(sensorLostHoldActive: sessionController.sensorLostHoldActive,
                                                     pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
                                                     isDiving: isDiving, isReadyMode: isReadyMode)
            if effectiveDiveMode == .scuba, route == .enterReady {
                enterReadyMode()
            } else {
                WKInterfaceDevice.current().play(.click)
                addLog("ℹ️ Arm Dive intent — nothing to arm (already armed or a session is active)")
            }
            return
        }

        // v1.2: 프리다이브 세션 중에는 스쿠버 Ready Mode/다이브 시작 로직을 타지 않는다.
        //   STA/DYN: Action Button으로 타이머 시작/정지(젖은 손 대응).
        //   수심: Action Button = 세션 종료 — 단, 안전 가드(F1)로 수면(phase == .surface)에서만 허용.
        //         잠수 중(phase == .diving) 오탭이 워크아웃/센서를 teardown하지 않도록 무해 배너만 안내한다.
        //         (화면의 종료 버튼도 수면에서만 노출 — 두 경로 일관. 수면 도달 시 자동 .surface 전이 + 무활동
        //          자동종료로 종료 경로는 항상 도달 가능. 단, 센서가 .diving으로 stuck되는 극한에선 surface 미전이.)
        if effectiveDiveMode == .freedive {
            guard freediveEngine.sessionActive && freediveSessionActive else {
                WKInterfaceDevice.current().play(.click)
                return
            }
            // v2.0: 종목은 세션 스냅샷(세션 중 설정 동기화 불변).
            if freediveSessionDiscipline.usesDepthSensor {
                // 수면이면 정상 종료. 잠수 중이라도 센서가 끊겨(수중/수면 전환 감지 불가) 있으면 안전 탈출구로
                //   즉시 종료 허용(P1) — 그 외 잠수 중 오탭은 무해 배너만(워크아웃/센서 teardown 방지).
                //   센서가 살아있으면 엔진이 곧 .surface로 전이하고, 끊김이 지속되면 엔진이 자동 종료(P1 안전망).
                if freediveEngine.phase == .surface || sensorManager.isUnavailable {
                    // v1.1.7 (2026-09, 2차 감사): 무확인 즉시 종료 → 확인창 경유.
                    //   수면 회복은 다이버가 세션에서 가장 오래 머무는 상태이고, 수심 종목에서
                    //   액션 버튼은 이때 다른 기능이 없다. 한 번의 오탭이 여러 번의 잠수를 담은
                    //   세션을 끝내고 런처로 빠지던 것을, 화면의 종료 버튼과 같은 계약으로 맞춘다.
                    //   확인창이 이미 떠 있으면 재탭이 곧 확인이다(젖은 손으로도 두 번이면 끝난다).
                    // v2.0.1 (감사 3라운드 — 앞선 판이 만든 회귀): **워터락 중에는 확인창을 띄우지
                    //   않는다.** 워터락은 탭을 통째로 막는다. 그 상태로 뜬 불투명 전체화면(0.94)은
                    //   '계속하기'도 '종료'도 누를 수 없고 자동 해제도 없어(무응답 종료 금지가 설계다)
                    //   계기를 가린 채 무기한 남았다 — 치우는 가장 쉬운 길이 세션 종료가 된다.
                    //   잠긴 동안에는 계기를 가리지 않는 배너 + '한 번 더 누르면 종료'로 같은 두 번
                    //   확인을 만든다. 창은 크라운을 길게 눌러 잠금을 푼 뒤(= 탭이 살아난 뒤)에만 뜬다.
                    if osWaterLockActive {
                        let window = FreediveThresholds.endConfirmWindowSec
                        let armed = freediveEndArmedAt.map { Date().timeIntervalSince($0) <= window } ?? false
                        if armed {
                            freediveEndArmedAt = nil
                            endFreediveSession()
                        } else {
                            freediveEndArmedAt = Date()
                            playHaptic(.notification)
                            showFreediveBanner("freedive.end_prompt.press_again".localized,
                                               kind: .warn, ttlOverride: window)
                            addLog("⏹️ Action Button under Water Lock — press again within \(Int(window))s to end")
                        }
                    } else if showFreediveEndPrompt {
                        endFreediveSession()
                    } else {
                        showFreediveEndPrompt = true
                        playHaptic(.notification)
                        addLog("⏹️ Action Button — freedive end confirmation shown")
                    }
                } else {
                    WKInterfaceDevice.current().play(.click)
                    showFreediveBanner("freedive.alert.end_surface".localized, kind: .info)
                }
            } else {
                // STA/DYN/DNF: 물리 버튼(Action Button)은 오탭 위험이 없어 탭-토글 유지(젖은 손 대응).
                toggleFreediveManualTimer()
            }
            return
        }

        // v2.0.1 (감사 3라운드 · 오너 결정 #2 + 완전성 비평 high): 센서 상실 hold와 수중 재부팅 복구 대기는
        //   **isDiving == false인데 다이브가 살아 있는** 두 상태다. 종전에는 아래 isDiving/isReadyMode 판정만 보고
        //   곧장 enterReadyMode()로 빠졌다 — 불투명 READY 오버레이가 '백업으로 상승' 지시를 덮고, 그 안내대로
        //   크라운으로 워터락을 풀면 Ready 자동취소가 .ExitDiveView로 다이브 뷰를 닫았으며(finalize 없음, 경고 햅틱 정지),
        //   한 번 더 누르면 performDiveStartInitialization이 복구 다이브의 감압 이력 래치를 지웠다(비행금지 과소
        //   청구 — 부상 방향). Siri DivingIntent도 같은 알림으로 여기 온다.
        //   hold에서 버튼은 **오버레이만 접고 편다** — hold·10초 햅틱·SENSOR LOST는 그대로다. 판정은 순수 함수
        //   ActionButtonScubaRoute가 가진다(SensorLostHoldActionButtonTests가 전 조합을 고정).
        switch ActionButtonScubaRoute.route(sensorLostHoldActive: sessionController.sensorLostHoldActive,
                                            pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
                                            isDiving: isDiving, isReadyMode: isReadyMode) {
        case .toggleSensorLostHoldOverlay:
            sessionController.toggleSensorLostHoldOverlay()
            WKInterfaceDevice.current().play(.click)
            return
        case .ignoreDuringUnderwaterRecovery:
            WKInterfaceDevice.current().play(.click)
            addLog("ℹ️ Action Button ignored — underwater recovery pending")
            return
        case .dropMarker, .startDiveFromReady, .enterReady:
            break
        }

        if isDiving {
            // ── diving 상태 → 지점 표시 ──
            // v2.0 (2026-09, 오너 결정): **실제로 저장한다.** 종전에는 메모리 디버그 로그(vm.log,
            //   500개 링)에 한 줄을 남길 뿐이라 다이브 기록 어디에도 들어가지 않았다 — 워터락 중
            //   유일하게 작동하는 물리 조작이 햅틱만 주고 끝났다는 뜻이다.
            //   좌표는 담지 않는다(수중 GPS 없음). 관측된 것은 시각과 수심뿐이다.
            let mark = DiveMarker(seconds: TimeInterval(diveSeconds), depth: calcDepth)
            vm.diveMarkers.append(mark)
            if vm.diveMarkers.count > 200 { vm.diveMarkers.removeFirst() }   // 폭주 방어(오탭 연타)
            addLog("📍 Marker #\(vm.diveMarkers.count) @\(diveSeconds)s depth=\(String(format: "%.1f", calcDepth))m",
                   haptic: .success)
            return
        }

        if isReadyMode {
            // ── ready 상태 → 다이빙 시작 (Action Button 2회차) ──
            // v5 r (2026-05-29) 버그 수정: 이전엔 cancelReadyMode(취소)였으나, 화면 안내("액션 버튼 → 다이빙")와
            //   enterReadyMode 로그("Press Action Button again to dive") 둘 다 '다이빙 시작'을 의미 → 모순.
            //   의도대로 수동 다이브 시작으로 교정. 취소는 화면의 명시적 '취소' 버튼이 담당.
            guard !isDecoViolationLockout else {
                showBlockToast("label.deco_violation".localized)
                return
            }
            // v1.2 (2026-06 P0): 방어 — HealthKit OFF면 수동 시작도 차단(arm 단계에서 이미 막히지만
            //   2회차 경로 명시 가드). 진행 중 다이브 아님(isReadyMode 분기, isDiving==false). 프리다이브 미해당.
            guard !scubaHealthKitMissing else {
                addLog("🚫 HealthKit OFF — manual scuba start blocked", haptic: .failure)
                showBlockToast(healthKitRequiredScubaToast)
                return
            }
            addLog("🤿 Action Button → 다이빙 시작", haptic: .start)
            isReadyMode = false
            readyModeStartTime = nil
            readyModeElapsedSeconds = 0
            readyModeDepthSustainSeconds = 0
            let manualFromPhase = vm.stateEngine.phase  // forceEnterDiving 전 현재 phase(.armed) 캡처
            vm.stateEngine.forceEnterDiving(reason: "Action Button manual start")  // armed → diving 동기화
            // v1.2 (2026-06 정밀): 수동 시작도 자동 FSM 경로(L4454)와 동일하게 persistence 영속.
            //   forceEnterDiving은 엔진 performTransition만 호출하고 handlePhaseTransition을 거치지 않아
            //   diveSession.state/startTime이 저장되지 않았음 → 수중 재부팅 시 restorePersistedDiveState의
            //   mayResumeUnderwaterDive 가드(state=="diving"&&start>0)가 false → raw 조직 유지 대신 표면
            //   off-gassing 크레딧이 적용돼 NDL 과대/감압 과소(비보수). 여기서 명시적으로 영속해 보수성 확보.
            sessionController.handlePhaseTransition(from: manualFromPhase, to: .diving)
            sessionController.enableWaterLock()      // 워크아웃 + 시스템 워터락
            performDiveStartInitialization()         // isDiving=true + 세션 초기화
        } else {
            // ── idle 상태 → Ready Mode 진입 ──
            enterReadyMode()
        }
    }

    /// Ready 모드 진입 (Action Button 1회차)
    private func enterReadyMode() {
        guard !isDiving else { return }
        // v2.0.1 (감사 3라운드): hold·복구 대기는 isDiving == false인 '살아 있는 다이브'다 — Ready로 덮지 않는다.
        //   handleActionButtonPress가 먼저 막지만, 다른 진입 경로가 생겨도 여기서 한 번 더 막는다.
        guard !sessionController.sensorLostHoldActive, !sessionController.pendingUnderwaterRecovery else {
            addLog("🚫 Ready blocked — sensor-lost hold / underwater recovery in progress")
            return
        }
        // 2.2 (오너 결정 §15): Ready는 스쿠버 전용이고, 스쿠버 다이브 컴퓨터는 Apple Watch Ultra에서만 제공한다
        //   (WatchDepthCapability). 수심계가 6 m까지인 워치에서 Ready를 무장하면 40 m 눈금의 계기와 6 m에 멈춘 수심이 남는다.
        //   런처·액션 버튼·물속 마운트가 먼저 막지만, 모든 Ready 진입(START 카드·액션 버튼·Arm Dive 인텐트·물속 마운트)이
        //   지나는 이 한 곳에서 다시 막는다. 진행 중 다이브는 위 !isDiving 가드로 불간섭.
        guard WatchDepthCapability.current.offersScuba else {
            addLog("🚫 Scuba Ready blocked — this watch does not offer scuba (\(WatchDepthCapability.current.rawValue))", haptic: .failure)
            showBlockToast("device.scuba_unavailable.hint".localized)
            return
        }
        guard !isDecoViolationLockout else {
            addLog("🚫 DECO VIOLATION LOCKOUT — Ready mode blocked", haptic: .failure)
            // v4.0.8 (audit fix M8): 차단 이유를 사용자에게 toast로 가시화
            showBlockToast("label.deco_violation".localized)
            return
        }
        // v1.2 (2026-06 P0): HealthKit OFF면 스쿠버 arm/Ready 진입 차단 — HK 워크아웃 없이는
        //   6m 초과 수심 측정 불가(deco/NDL이 frozen-shallow로 비안전). 설정에서 HK를 켜야 시작 가능.
        //   프리다이브는 scubaHealthKitMissing이 .scuba 한정이라 불간섭. !isDiving 가드(위)로 진행 중 불간섭.
        // v2.1 (2026-09-22, 전체 점검): readiness 가드보다 **먼저** 본다. HK가 꺼져 있으면 onAppear가 권한을 요청하지
        //   않아 readiness가 초기값 .permissionPending에 머물고, readiness 가드가 먼저 걸려 '권한 요청 중…'이라는
        //   거짓 토스트가 떴다. 둘 다 거절이므로 순서는 어떤 문구를 보이느냐만 바꾼다 — 행동으로 이어지는 쪽을 먼저.
        guard !scubaHealthKitMissing else {
            addLog("🚫 HealthKit OFF — scuba Ready blocked (>6m needs dive workout)", haptic: .failure)
            showBlockToast(healthKitRequiredScubaToast)
            return
        }
        // 센서 준비 상태 기반 Ready 모드 차단
        guard sensorManager.sensorReadiness.canEnterReadyMode else {
            addLog("⚠️ \(sensorManager.sensorReadiness.localizedDescription) — Ready mode blocked", haptic: .failure)
            // v4.0.8 (audit fix M8): 권한 거부 등 readiness 사유 toast
            showBlockToast(sensorManager.sensorReadiness.localizedDescription)
            return
        }

        isReadyMode = true
        readyModeStartTime = Date()
        readyModeElapsedSeconds = 0
        readyModeDepthSustainSeconds = 0
        vm.readyWaterLockSeen = false   // v1.1.5: 해제 감지 arm 플래그 — 이번 Ready에서 잠김 관측 후에만 arm (v2.1: OS 레벨)
        vm.readyArmedUnderwater = false // v2.1.1: 시작 경위는 호출자가 진입 직후 다시 적는다(물속 마운트만 true)
        resetRuntimeGateLatch()         // v2.1.2: 새 Ready — 지난 맥락의 해제가 이 Ready의 세션·잠금을 막지 않게

        // v2.0: DiveStateEngine에 armed 상태 동기화
        vm.stateEngine.armForDive()

        addLog("🟡 READY MODE — Press Action Button again to dive", haptic: .start)

        // v1.2 (2026-06 점검9): 고도 감지 안내 — 측정 수면 기압 < 0.95 bar면 이번 다이브가
        //   고도 보정(pAtm 클램프) 보수 모드로 동작함을 기존 토스트 채널로 고지(차단 아님, Ready 정상 진행).
        //   시작 스냅샷과 동일한 sanity 윈도우(0.6...1.1)로 비정상 값 필터. CM 측정 미수신(건식 Ready)이면 생략.
        if let surfaceBar = sensorManager.latestSurfacePressureBar,
           (0.6...1.1).contains(surfaceBar), surfaceBar < 0.95 {
            showBlockToast("toast.altitude_conservative".localized)
            addLog("⛰️ Altitude detected at Ready — \(String(format: "%.3f", surfaceBar)) bar")
        }

        #if os(watchOS)
        // Oceanic+ 스타일: Ready Mode 진입 시 시스템 워터락 즉시 활성화 — "다이빙 준비됨" 시각화
        // 워크아웃 세션은 시작하지 않음 (v3.0 정책 — .underwaterDiving 조기 시작은
        // HealthKit 오염/배터리/App Review 리스크라 startDiveWorkout은 실제 입수 시점에만)
        // 수면에서 사용자가 Digital Crown을 길게 눌러 해제한다. 앱은 프로그래밍 방식으로 해제할 수 없다.
        if !sensorManager.debugModeActive {
            WKInterfaceDevice.current().enableWaterLock()
            addLog("🔒 System water lock enabled (Ready Mode)")
        }
        // Extended Runtime 시작 (Ready 대기 중 앱 유지)
        // v1.2 (2026-06 실사용 잔여): Ready 재진입 시 재시작 백오프 카운터 리셋 (새 세션 예산)
        vm.readyRuntimeRestartLastAttemptAt = .distantPast
        vm.readyRuntimeRestartWindowStartedAt = .distantPast
        vm.readyRuntimeRestartAttemptsInWindow = 0
        startExtendedRuntimeSession()
        WKInterfaceDevice.current().play(.start)
        #endif
    }

    /// Ready 모드 취소 — 사용자 취소(화면 버튼, 레거시 더블탭).
    /// v2.1 (2026-09-25): 1.2 m 이내에서만 끝낸다(크라운 해제와 같은 수심 가드). 취소 버튼은 워터락이 풀렸을 때만 보인다.
    private func cancelReadyMode() {
        guard UnderwaterAutoMount.userMayEndReady(calcDepth: calcDepth) else {
            addLog("ℹ️ Ready cancel ignored at \(String(format: "%.1f", calcDepth))m — Ready stays armed", haptic: .click)
            return
        }
        // v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready는 물 접촉 중 취소로도 끝나지 않는다(버튼도 그리지 않는다).
        guard !readyHeldInWater else {
            addLog("ℹ️ Ready cancel ignored — underwater-armed Ready, still in water", haptic: .click)
            return
        }
        endReadyMode(cause: .cancelButton)
    }

    /// v2.1.1 (2026-09-25, 리뷰 반영): 물속 마운트가 켠 Ready를 지금 붙잡는가 — 판정은 UnderwaterAutoMount.holdsReadyInWater.
    ///   크라운 해제(tick1s), 취소 버튼(cancelReadyMode), 오버레이의 안내·버튼 표시가 모두 이 값을 본다.
    private var readyHeldInWater: Bool {
        UnderwaterAutoMount.holdsReadyInWater(
            armedByUnderwaterMount: vm.readyArmedUnderwater,
            calcDepth: calcDepth,
            submergedEvidence: vm.waterContactEvidence == .submerged,
            cmReportsOutOfWater: sensorManager.cmReportsOutOfWater)
    }

    /// v2.1.2: OS 워터락 관측을 착용자 해제 래치에 반영한다(잠김→풀림 = 해제, 다시 잠김 = 해제 해소).
    private func noteOSWaterLockForRuntimeGate(_ osLocked: Bool) {
        vm.waterLockReleasedByWearer = RuntimeSessionStartPolicy.wearerReleaseLatch(
            previousOSLocked: vm.lastObservedOSWaterLock,
            osLocked: osLocked,
            released: vm.waterLockReleasedByWearer)
        vm.lastObservedOSWaterLock = osLocked
    }

    /// v2.1.2: 새 맥락(Ready·다이빙·프리다이브의 시작과 끝)에서 해제 래치를 비운다 — 지난 맥락의 해제가 새 세션을 막지 않게.
    private func resetRuntimeGateLatch() {
        vm.waterLockReleasedByWearer = false
        vm.lastObservedOSWaterLock = nil
    }

    /// v2.1.2: 언더워터 런타임 세션을 (재)시작해도 되는가 — 판정은 RuntimeSessionStartPolicy.
    private var runtimeSessionMayStart: Bool {
        RuntimeSessionStartPolicy.mayStart(
            wearerReleasedLock: vm.waterLockReleasedByWearer,
            diverUnderwater: RuntimeSessionStartPolicy.diverUnderwater(
                scubaDiving: isDiving,
                readyMode: isReadyMode,
                calcDepth: calcDepth,
                readyHeldInWater: readyHeldInWater,
                freediveSubmerged: freediveSessionActive
                    && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive),
                reDescentDepth: DiveThresholds.reDescentDepth))
    }

    // 워크아웃 시도가 착용자가 푼 워터락을 되돌려도 되는가 — 센서 매니저가 시리즈를 열 때와 시도마다 묻는다.
    // 런타임 세션 재시작과 같은 규칙(같은 물속 근거)에 지금 읽은 OS 잠금을 얹어, 틱이 아직 못 본 해제도 막는다.
    // 해제 래치는 읽기만 한다 — 쓰는 곳은 틱과 런타임 세션 종료 알림뿐이다.
    private var workoutAttemptMayStart: Bool {
        WorkoutAttemptLockGate.allows(
            lastObservedOSLocked: vm.lastObservedOSWaterLock,
            osLockedNow: WKInterfaceDevice.current().isWaterLockEnabled,
            releasedLatch: vm.waterLockReleasedByWearer,
            diverUnderwater: RuntimeSessionStartPolicy.diverUnderwater(
                scubaDiving: isDiving,
                readyMode: isReadyMode,
                calcDepth: calcDepth,
                readyHeldInWater: readyHeldInWater,
                freediveSubmerged: freediveSessionActive
                    && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive),
                reDescentDepth: DiveThresholds.reDescentDepth))
    }

    /// Ready 모드 종료 — 원인(크라운 해제·취소 버튼·시간 초과)이 런처 복귀를 가른다(UnderwaterAutoMount.staysInDiveView).
    private func endReadyMode(cause: UnderwaterAutoMount.ReadyEndCause) {
        isReadyMode = false
        readyModeStartTime = nil
        readyModeElapsedSeconds = 0
        readyModeDepthSustainSeconds = 0
        vm.readyWaterLockSeen = false   // v1.1.5: 해제 감지 플래그 정리
        vm.readyArmedUnderwater = false // v2.1.1: 시작 경위 정리
        resetRuntimeGateLatch()         // v2.1.2

        // v2.0: DiveStateEngine에 armed 취소 동기화
        vm.stateEngine.cancelArmed()

        #if os(watchOS)
        // Ready 모드에서 시작한 Runtime Session 정리
        stopExtendedRuntimeSession()
        // 참고: 시스템 워터락은 프로그램으로 해제 불가 — 사용자가 Digital Crown을 **길게 눌러** 해제한다(watchOS 9+ 시스템 제스처).
        //   v1.1.5: 그 해제 자체가 Ready 자동 종료 트리거이기도 하다(tick1s의 readyUnlock — 사용자 요청).
        #endif

        addLog("⏹️ Ready Mode ended (\(cause))", haptic: .click)

        // v2.1 (2026-09-23, 오너 결정 '물속 자동실행'): **물속이면 런처로 돌아가지 않는다.** 카드 메뉴는 워터락에서
        //   탭이 먹지 않고, 그 화면에서는 수심·경보·로그가 돌지 않는다. 대기 계기 화면에 남아 FSM이 하강을 계속 본다.
        // v2.1 (2026-09-25, 오너 실기기 보고): 판정은 원인을 본다. 크라운 해제·취소 버튼은 사용자가 끝낸 것이라 OS 워터락이
        //   다시 걸려 있을 때만 남는다 — 종전엔 한 번 선 `.submerged` 증거(DidEnd 전까지 안 내려간다)가 크라운 해제를
        //   '물속'으로 뒤집어 0 m idle 계기에 가뒀다. 시간 초과만 물 접촉 증거를 본다.
        #if os(watchOS)
        let osWaterLocked = WKInterfaceDevice.current().isWaterLockEnabled
        #else
        let osWaterLocked = false
        #endif
        if UnderwaterAutoMount.staysInDiveView(
            cause: cause,
            waterLockOn: osWaterLocked,
            inWater: vm.waterContactEvidence == .submerged || calcDepth >= UnderwaterAutoMount.inWaterDepthMeters) {
            addLog("🌊 Ready ended (\(cause)) — staying on the dive screen")
            return
        }

        // v5 r (2026-05-29): 입수 없이 Ready만 취소된 경우 카드 메뉴로 복귀 (갇힘 방지)
        NotificationCenter.default.post(name: .ExitDiveView, object: nil)
    }


    // MARK: - Compass (CompassManager에서 CLLocationManager 기반 + 부드러운 보간 처리)

    // MARK: - Logging / persistence

    private enum HapticType {
        case click
        case success
        case failure
        case notification
        case start
    }

    private func playHaptic(_ type: HapticType) {
        #if os(watchOS)
        let device = WKInterfaceDevice.current()
        switch type {
        case .click:
            device.play(.click)
        case .success:
            device.play(.success)
        case .failure:
            // 2.2.2 (160): 실패 햅틱의 시각을 남긴다 — 깊은 수심원 경고의 토스트 햅틱이 같은 순간의 다른 실패 햅틱(SENSOR LOST 등)을 보고 비킨다.
            lastFailureHapticAt = Date()
            device.play(.failure)
        case .notification:
            device.play(.notification)
        case .start:
            // Choose a reasonable haptic for "start"; using `.start` if available, else fallback to `.directionUp`.
            if #available(watchOS 10.0, *) {
                device.play(.start)
            } else {
                device.play(.directionUp)
            }
        }
        #endif
    }

    // MARK: - Unified Dive End
    // P1 재검증: DiveEndReason은 DiveEndPromptLogic.swift 톱레벨로 승격(테스트 가능) — 값·의미 불변.

    /// 중복 종료 방지 플래그
    @State private var isDiveEnding = false

    /// 모든 종료 경로의 단일 진입점
    /// Estimated Dive Route — 출수 GPS 비동기 캡처 후 estimator finalize 결과를 DiveLogStore에 첨부
    /// saveDiveLogLocally가 만든 record의 id를 캡쳐하여, 30초 캡처 동안 새 다이브가 들어와도
    /// 잘못된 로그에 부착되는 것을 차단 (id 불일치 시 자동 폐기)
    ///
    /// v2.0 (2026-09, 전체 감사): recordID만으로는 **레코드 신원만** 보호되고 '샘플의 출처'는 보호되지 않았다.
    ///   vm.routeEstimator는 DiveViewModel이 소유한 단일 공유 인스턴스이고, 새 다이브가 시작되면
    ///   performDiveStartInitialization의 routeEstimator.start()가 samples.removeAll()로 이전 다이브의
    ///   샘플을 전부 지운다. 30초 캡처 중 재하강이 일어나면(요약 화면에서도 FSM 하강 감지로 시작된다)
    ///   completion의 finalize()가 읽는 것은 **새 다이브의 부분 경로**인데, recordID는 여전히 이전
    ///   다이브를 가리키므로 그 경로가 이전 다이브 로그에 setRoute로 기록되고 아이폰·CloudKit까지 간다.
    ///   저장 시점에는 routeSamples를 넘기지 않으므로(로그의 route는 nil) 이 잘못된 경로가 그 다이브의
    ///   **유일한** 1Hz 수심 프로파일이 되어 상세 화면에 그 다이브의 프로파일로 표시된다.
    ///   → 지연 finalize(L6907)와 같은 세대 가드를 건다. 새 다이브가 시작됐으면 이전 다이브의 샘플은
    ///     이미 파괴돼 복구할 수 없으므로, 경로 없이 두는 편이 남의 경로를 붙이는 것보다 옳다.
    private func captureExitAndFinalizeRouteAsync(forRecordID recordID: UUID) {
        let entry = entryCoordinate
        let capturedRouteGeneration = vm.diveSessionGeneration
        // v2.0 후속 (감사 2라운드, 누락 비평): 세대 가드만으로는 '남의 경로 부착'을 '경로 전량 소실'로
        //   바꿨을 뿐이다. 샘플을 **지금**(종료 시점) 스냅샷하면 30초 사이에 재하강이 일어나도
        //   이 다이브의 경로를 그대로 저장할 수 있다. 세대 가드는 화면 상태(exitCoordinate) 대입에만 남긴다 —
        //   그건 '지금 화면의 다이브'에 속하는 값이라 새 다이브에 덮어쓰면 안 된다.
        let capturedRouteSamples = vm.routeEstimator.samples
        DiveRouteLocationManager.shared.captureExit(timeout: 30) { [weak vm] exitCoord in
            // v1.1.7 (2026-09, 출시 감사): 출수 캡처가 끝나면 곧바로 entry prep을 다시 무장한다.
            //   prepareEntry는 화면 진입(onAppear)에서만 호출되고 잠수 확정 시 정지되므로, 화면을
            //   벗어나지 않고 시작하는 반복 다이브에는 최신 fix가 하나도 없었다(위 나이 게이트로
            //   이제 좌표가 비게 되므로, 실제로 새 fix를 잡아 주는 이 재무장이 함께 필요하다).
            //   화면을 떠나면 onDisappear의 stopEntryPrep가 다시 끄므로 배터리 비용은 수면 휴식 동안뿐이다.
            Task { @MainActor in DiveRouteLocationManager.shared.prepareEntry() }
            guard let vm = vm else { return }
            let sameDive = vm.diveSessionGeneration == capturedRouteGeneration
            if let exitCoord = exitCoord, sameDive {
                Task { @MainActor in self.exitCoordinate = exitCoord }
            }
            // v2.0.1 (감사 3라운드 F106/F115): 두 fix의 수평 정확도를 함께 넘겨, 그 오차 안에 드는 잔차를
            //   '추정 조류'로 내지 않게 한다. 좌표로 조회하므로 다른 경로(DiveLocationManager)의 입수 좌표면 nil → 수용 상한 가정.
            if let result = vm.routeEstimator.finalize(entryPoint: entry, exitPoint: exitCoord,
                                                       entryAccuracyM: DiveRouteLocationManager.shared.horizontalAccuracy(of: entry),
                                                       exitAccuracyM: DiveRouteLocationManager.shared.horizontalAccuracy(of: exitCoord),
                                                       explicitSamples: capturedRouteSamples) {
                Task { @MainActor in
                    DiveLogStore.shared.updateLatestDiveRoute(
                        expectedRecordID: recordID,
                        exit: exitCoord,
                        samples: result.samples,
                        metrics: result.metrics
                    )
                }
            }
        }
    }

    /// v4.0.9: 다이빙 프로파일 기반 권장 표층 휴식 시간 계산.
    /// PADI RDP + DAN 가이드라인 근사:
    ///   - 얕은(<18m) 짧은(<20min) 다이빙: 기본 30분
    ///   - 18~30m: 깊이 1m당 +2분
    ///   - 30m 초과: 추가 깊이 1m당 +5분 (deep dive penalty)
    ///   - 20min 초과: 분당 +1분 (최대 +30)
    ///   - 감압 의무 다이빙: +2시간 (반드시 1차 감압 후 충분한 휴식)
    ///   - clamp [30분, 4시간]
    private func computeRecommendedSurfaceInterval(
        maxDepth: Double,
        duration: TimeInterval,
        decoRequired: Bool
    ) -> Int {
        var minutes: Double = 30  // 기본 최소 30분

        // 깊이 보정
        if maxDepth > 18 {
            minutes += min(60, (maxDepth - 18) * 2)
        }
        if maxDepth > 30 {
            minutes += (maxDepth - 30) * 5
        }

        // 다이빙 지속시간 보정
        let durationMin = duration / 60.0
        if durationMin > 20 {
            minutes += min(30, durationMin - 20)
        }

        // 감압 의무
        if decoRequired {
            minutes += 120
        }

        // clamp [30분, 4시간 = 240분]
        let clamped = min(240, max(30, minutes))
        return Int(clamped * 60)
    }

    /// v1.1.4 (2026-07, 안전 리뷰): 센서 상실 hold 종료 — 다이버가 출수(수면 자동 인식) 또는 Crown 해제 후 화면 탭 시.
    ///   hold 중엔 isDiving=false라 endDive 가드를 통과 못 하므로, 세션을 seeding해 정상 finalize(워터락 해제/
    ///   요약/NoFly)가 실행되게 한다. 로그는 hold 진입 시 저장하지 않고 여기(endDive) 한 곳에서만 완성본으로
    ///   저장·전송한다 — 이전의 hold-진입 저장은 (NoFly/GF/deco 없는) 미완성본을 남기는 중복 버그였다(onRecoverySubmergedHold 참조).
    /// hold N₂ 보상 구간의 **시작점**. 재부팅 갭 경로(onDiveResume)와 같은 기준을 쓴다 —
    /// 조직 스냅샷 저장 시각(tissuesPN2SavedAt, 다이빙 중 10 s 주기)을 다이브 시작으로 클램프.
    /// persistDiveState가 hold·복구 대기 중에는 저장을 거부하므로 이 값은 크래시 직전에 멈춰 있다.
    /// fallback(워터마크)보다 뒤로는 절대 가지 않는다 — 뒤로 가면 그만큼 로딩이 사라진다(비보수).
    private func holdCompensationStart(fallback: Date) -> Date {
        let savedAtSec = UserDefaults.standard.double(forKey: "tissuesPN2SavedAt")
        var start = savedAtSec > 0 ? Date(timeIntervalSince1970: savedAtSec) : fallback
        if let ds = sessionController.recoveredDiveStartTime, ds > start { start = ds }
        return min(start, fallback)
    }

    private func finalizeSensorLostHold() {
        guard sessionController.sensorLostHoldActive else { return }
        if !isDiving {
            if let start = sessionController.recoveredDiveStartTime {
                diveSeconds = max(diveSeconds, Int(Date().timeIntervalSince(start)))
            }
            let recoveredMax = max(maxDepth, maxDepthRaw, sessionController.recoveredLastDepth, calcDepth)
            maxDepth = recoveredMax
            maxDepthRaw = recoveredMax
            isDiving = true
            settingsManager.setDivingActive(true)
            sensorManager.setDiveActive(true)
            finalizeFromRecoveredSession = true   // v1.1.7 (감사 P2): 절단된 수심 기록 표시
            // v2.0.1 (감사 3라운드 F057/F079): sc.onDiveEnd와 같은 시드 — 이 지점도 avgDepth·가스 누적을 비운 채
            //   endDive로 갔다. hold 구간의 소비는 추정하지 않는다(스냅샷 = 크래시 직전 라이브 추정).
            adoptPersistedLogAccumulatorsForRecoveredDive()
        }
        // v2.0.2 (감사 4라운드, 상해 방향): clearSensorLostHold()를 여기서 부르면 안 된다 —
        //   그 호출이 recoveredLastDepth를 0, recoveredDiveStartTime을 nil로 지우는데, 아래 보상 계산이
        //   바로 그 둘을 읽는다. hold 중에는 센서가 죽어 calcDepth·lastDepth도 0이므로 holdDepth가 0이 되고
        //   `guard holdDepth > surfaceConfirmDepth`에 걸려 compensateGap이 **한 번도** 실행되지 않았다 —
        //   P1 수정 전체가 2.0.1 (148)에서 무동작이었다. 해제는 값을 다 읽은 뒤(holdSeconds 계산 직후)로 옮겼다.
        addLog("✅ Sensor-lost hold ended by diver — finalizing")

        // v2.0.1 (감사 P1): hold 구간의 N₂ 로딩을 **버리지 않는다**.
        //
        //   [종전] 워터마크를 지금으로 전진시키고 pendingLoadDepthMax를 0으로 지웠다. 의도는
        //   "얼어 있던 구간에 수면 off-gassing 크레딧을 주지 않는다"였고 그 방향은 옳았지만,
        //   **on-gassing까지 함께 사라졌다**. hold는 '다이버가 아직 수중에 있다고 추정'하는
        //   상태다(recoveredLastDepth ≥ diveEntryDepth라서 진입한다). 30 m에서 앱이 죽고
        //   다이버가 백업 컴퓨터로 13분 더 머문 뒤 올라오면 그 13분의 조직 부하가 통째로 누락돼
        //   다음 다이브 NDL이 과대해지고(18 m·SI 30분에서 +10분), 비행금지가 24 h 대상에서
        //   12/18 h로 내려간다 — 둘 다 비보수 방향이다.
        //
        //   [지금] 그 구간을 추정 수심으로 1회 보상 적재한 뒤 finalize한다. 적재가 끝나고 나서
        //   워터마크를 전진시키므로 '수면 크레딧 금지'라는 원래 보호도 그대로다.
        //   흡기는 탱크 가스로 본다 — 수중 추정 상태이므로 레귤레이터 호흡이 맞다(수면 공기 0.79는
        //   더 빠른 탈기 = 비보수).
        //
        //   디스패치 규약(D1~D3)은 다른 세 지점과 동일하다 — DecoDispatchContractTests가 고정한다.
        let holdNow = Date()
        let holdDepth = sensorLimitLoadDepth(max(sessionController.recoveredLastDepth, calcDepth, lastDepth))
        // v2.0.1 (감사 3라운드 — 이 배치가 만든 회귀 정정): 구간의 **시작점**은 lastTissueAdvanceTime이
        //   아니다. hold는 정의상 재실행 경로(pendingUnderwaterRecovery)에서만 들어오고, 그 시점의
        //   lastTissueAdvanceTime은 vm 초기화값 = **앱 실행 시각**이다. 그래서 이 수정이 내세운
        //   시나리오(30 m에서 앱이 죽고 다이버가 13분 더 머문 뒤 상승)의 13분이 통째로 창 밖이었다 —
        //   고치려던 비보수 결함이 그대로 남아 있었다. 재부팅 갭과 같은 기준(tissuesPN2SavedAt)을 쓴다.
        let holdAnchor = holdCompensationStart(fallback: lastTissueAdvanceTime)
        // 그리고 **끝점**은 '지금'이 아니라 마지막으로 수중이라고 볼 수 있었던 시각이다(1 Hz 갱신).
        // v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): 위 한 줄은 **침묵도 수중으로 본다** — CM이 끊기면
        //   끝점이 절대 상한까지 달려, 갑판에 방치된 hold가 통째로 추정 수심 로딩이 됐다. 그래서 그 위에
        //   CM의 **능동 신호**로 다시 묶는다(SensorLostHoldWindow.boundedEnd, 순수 판정 + 표 테스트).
        //     · 출수 onset이 열려 있으면 → 그 시각.
        //     · 없고 CM이 잠김을 능동 보고했으면 → 그 마지막 보고 시각까지(긴 다이브가 15분에 잘리지 않게).
        //     · CM 증거가 하나도 없으면(거부·미탑재·침묵) → hold 시작 + sensorLostHoldNoEvidenceMaxSec.
        //   결과는 항상 위 래칫 값 이하이고, 아래에서 절대 상한으로 한 번 더 잘린다.
        let holdEnd = min(holdNow, max(vm.sensorLostHoldSubmergedUntil, holdAnchor))
        let boundedHoldEnd = SensorLostHoldWindow.boundedEnd(
            holdEnd: holdEnd,
            holdStartedAt: sessionController.sensorLostHoldStartedAt,
            holdAnchor: holdAnchor,
            exitOnsetAt: sensorManager.cmExitOnsetAt,
            lastSubmergedReportAt: sensorManager.cmLastSubmergedReportAt)
        let holdSeconds = min(max(Int(boundedHoldEnd.timeIntervalSince(holdAnchor)), 0),
                              DiveThresholds.sensorLostHoldMaxCompensationSec)
        // v2.0.2 (감사 4라운드): hold 해제는 **여기서** — 로딩 수심(recoveredLastDepth)과 시작점 클램프
        //   (recoveredDiveStartTime)를 모두 읽은 뒤다. 이 지점까지 await도 return도 없고 함수 상단 guard가
        //   재진입을 막으므로, 해제는 모든 종료 경로에서 정확히 한 번, endDive보다 먼저 일어난다.
        sessionController.clearSensorLostHold()
        // v2.2 (lane B): 같은 구간·같은 추정 수심으로 산소 노출도 적산한다(질소 보상과 같은 창). ppO₂는 알람과 같은 함수·같은 fO₂
        //   (DecoEngine.computePPO2 · DiveCoreEngine.alarmFO2)다. 스냅샷을 되살리지 못했으면(nil) 지어내지 않는다.
        if holdSeconds > 0, let exposure = vm.oxygenExposure {
            let holdPPO2 = DecoEngine.computePPO2(depth: holdDepth,
                                                  fO2: DiveCoreEngine.alarmFO2(tankO2Percent: loadTankConfig().oxygenPercent))
            vm.oxygenExposure = exposure.advanced(ppO2: holdPPO2, seconds: Double(holdSeconds))
        }
        guard holdSeconds > 0, holdDepth > DiveThresholds.surfaceConfirmDepth else {
            lastTissueAdvanceTime = holdNow
            pendingLoadDepthMax = 0
            endDive(reason: .sensorLostHold)
            return
        }
        decoGeneration += 1
        let capturedGen = decoGeneration
        decoTasksInFlight += 1
        let engine = decoEngine
        let holdTissues = tissuesPN2
        let holdMaxDepth = maxDepth
        let holdGfLow = gfLow
        let holdGfHigh = gfHigh
        // v2.0.1 (감사 4라운드): hold의 pAtm은 **이 다이브의 수면 기압**이어야 한다.
        //   hold는 정의상 수중 재부팅 복구(pendingUnderwaterRecovery)에서만 들어오고, 그 경로는
        //   performDiveStartInitialization도 onDiveResume(영속값 복원)도 거치지 않는다 —
        //   즉 diveSurfacePressureBar는 이 다이브의 값이 아니라 DiveViewModel 초기화값 1.0이다.
        //   해발 2,000 m(0.79 bar)에서는 (천장 - pAtm) 환산 기준이 0.80이 아니라 1.01이 되어,
        //   hold 구간에 실제로 생긴 감압 의무가 무감압으로 판정된다 → decoWasRequiredThisDive 래치가
        //   서지 않고 비행금지가 24 h 대신 12 h가 된다(둘 다 비보수 = 부상 방향).
        //   실제 값은 다이브 시작이 영속한 diveSession.surfacePressureBar에 남아 있다(늦은 채택도
        //   같은 키를 갱신한다). 두 값 중 낮은 쪽만 쓰므로 종전보다 덜 보수적이 되는 경로는 없다.
        let holdPAtm = SensorLostHoldSurfacePressure.resolve(
            current: diveSurfacePressureBar,
            persistedBar: UserDefaults.standard.double(forKey: DiveSessionStore.Key.surfacePressureBar.rawValue))
        let holdGfAnchor = vm.gfAnchorDepthM
        let holdFN2 = max(0.0, (100.0 - Double(loadTankConfig().oxygenPercent)) / 100.0)
        Task { @MainActor in
            let result = await engine.compensateGap(
                depthMeters: holdDepth,
                missedSeconds: holdSeconds,
                tissuesPN2: holdTissues,
                maxDepth: holdMaxDepth,
                gfLow: holdGfLow,
                gfHigh: holdGfHigh,
                fN2: holdFN2,
                pAtm: holdPAtm,
                gfAnchorDepthM: holdGfAnchor
            )
            decoTasksInFlight -= 1
            guard capturedGen == decoGeneration else {
                // 결과를 버리더라도 워터마크는 전진시킨다 — 수면 크레딧 금지(종전과 동일한 보수 처리).
                lastTissueAdvanceTime = Date()
                pendingLoadDepthMax = 0
                endDive(reason: .sensorLostHold)
                return
            }
            tissuesPN2 = result.tissuesPN2
            ceiling = result.ceiling
            vm.gfAnchorDepthM = result.gfAnchorDepthM
            ndl = result.ndlMinutes
            decoRequired = result.decoRequired
            if result.decoRequired && !vm.decoWasRequiredThisDive {
                vm.decoWasRequiredThisDive = true
                UserDefaults.standard.set(true, forKey: "diveSession.decoWasRequired")
            }
            if result.decoRequired && !vm.surfacedWithDecoObligation {
                // hold 끝에도 의무가 남아 있으면 그 상태로 수면에 도달한 것이다.
                vm.surfacedWithDecoObligation = true
                DiveSessionStore.surfacedWithDecoObligation = true
            }
            addLog("♻️ Sensor-lost hold: \(holdSeconds)s N₂ loading applied at \(String(format: "%.1f", holdDepth))m")
            lastTissueAdvanceTime = Date()
            pendingLoadDepthMax = 0
            endDive(reason: .sensorLostHold)
        }
    }

    /// confirmEndDive / onDiveEnd / finalizeSensorLostHold(.sensorLostHold) / DiveStateEngine postDive 전이 모두 여기로 합류
    private func endDive(reason: DiveEndReason) {
        guard isDiving, !isDiveEnding else { return }
        isDiveEnding = true
        resetRuntimeGateLatch()   // v2.1.2

        addLog("🏁 endDive(\(reason.rawValue))")

        // Estimated Dive Route — 즉시 estimator 종료 (출수 GPS 캡처는 saveDiveLogLocally 후에 시작)
        vm.routeEstimator.end()

        // 0. UX: 다이빙 서머리 데이터 캡처 (isDiving=false 전에 저장)
        summaryMaxDepth = maxDepth
        summaryDuration = diveSeconds
        summaryAvgDepth = avgDepth
        // v1.1.7 (2026-09, 출시 감사): 요약의 TEMP가 '종료 순간의 표시 수온'이라, 같은 다이브를
        //   요약과 로그북이 다른 온도로 말했다(로그는 tempSamples의 평균을 저장한다).
        //   변수 이름은 최저를 뜻했지만 값은 최저도 평균도 아니었다 — 로그와 같은 평균으로 통일한다.
        //   샘플이 없으면(수온 센서 없는 다이브) 셀을 그리지 않는다.
        summaryTemp = tempSamples.isEmpty ? nil : tempSamples.reduce(0, +) / Double(tempSamples.count)

        // 1. 상태 플래그 (즉시 반영 — tick1s에서 isDiving 분기 차단)
        isDiving = false
        sensorManager.setDiveActive(false)
        settingsManager.setDivingActive(false)
        // v2.1 (2026-09-25, 리뷰 반영): 입수 임계에 못 미친 다이브(갑판 수동 시작 뒤 해제 등)는 로그로 남지 않으므로
        //   수면 휴식의 기준점도 옮기지 않는다. 종전엔 SURFACE 화면이 없는 다이브의 수면 휴식을 세고, 다음 실제 다이브의
        //   R(t)가 몇 분짜리 수면 휴식으로 부풀었다.
        // v2.1.1 (2026-09-25, 최종 점검): 재실행 복원 원천(NoFlyEngine_LastDiveEnd)과 **같은 기준은 아니다** — 그쪽은
        //   NoFlyEngine의 적격 수심(noFlyMinEligibleDepth, 3.0 m) 이상만 기록한다. 1.2~3 m 다이브는 재실행 뒤 기준점이
        //   직전 적격 다이브로 돌아갈 수 있다(표시와 R(t)에만 영향 — 조직·비행금지 계산과는 무관).
        if maxDepth >= DiveThresholds.diveEntryDepth {
            lastDiveEndTime = Date()
        }
        surfaceIntervalSeconds = 0
        showDiveEndConfirmation = false
        diveEndConfirmed = true
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 해제 엣지·무장·재잠금 보류는 다이브 단위다.
        vm.scubaUnlockEdgePending = false
        vm.scubaUnlockArmedAt = nil
        vm.scubaReLockSuppressedDuringUnlockWindow = false

        // UX: 워터락 해제 → 서머리 순차 표시
        // Phase 4 (조건 3): 출수 시점 감압 위반 캡처(표시 전용) + 세대 토큰으로 이전 세션
        //   지연 task의 새 세션 UI 오염 차단. VNext는 5초 자동 소멸 없음 — 명시적 Done까지 유지.
        // v2.0.1 (감사 P1): 순간 decoRequired가 아니라 '의무를 진 채 수면에 도달했는가' 래치를 읽는다.
        //   (vm.decoWasRequiredThisDive는 '한 번이라도 의무가 있었나'라 정상 감압 다이브까지 VIOL이 된다.)
        summaryDecoViolated = vm.surfacedWithDecoObligation || decoRequired
        // P1-2 재검증: Release 공용 종료 흐름 — 렌더러 플래그와 무관하게 통일.
        //   종료 직후 'UNLOCKED' 인터스티셜 금지(OS 워터락이 걸려 있을 수 있음) + 5초 자동
        //   소멸 제거 — 요약이 OS 잠금 상태 라인(a11y.dive_ended_unlock — v2.1부터 '길게 눌러' 해제 안내)을
        //   실해제까지 표시하고, 명시적 Done(OS 해제+finalize 게이트)으로만 닫힌다.
        showWaterlockReleased = false
        showDiveSummary = true

        // 2. 상태 엔진 강제 종료 (reason-aware)
        vm.stateEngine.forceEnd(reason: "endDive — \(reason.rawValue)")

        // 3. 워크아웃 + 워터락 종료 → 완료 후 finalize + 플래그 해제
        //    비동기 stopDiveWorkout 완료까지 isDiveEnding=true 유지(중복 endDive 차단).
        //    v1.1.2 (2026-06 audit P1): HealthKit finishWorkout/endCollection 콜백이 끝내 안 오면
        //      (드문 watchOS HK 행 — 메모리 압박/OS 워크아웃 회수) 완료 클로저가 영영 실행 안 돼
        //      isDiveEnding이 영구 true → 다이브 미기록·워터락 플래그 미해제·새 다이브 불가.
        //      10초 타임아웃 폴백으로 finalize를 보장하되, didFinalize(공유 var)로 정확히 1회만 수행
        //      (실제 HK 콜백이 늦게 와도 이중 finalize 방지). 두 경로 모두 main에서 실행해 레이스 차단.
        let endReason = reason
        var didFinalize = false
        // v1.1.4 (2026-07, 델타 감사 HIGH): 세대 캡처 — finalize가 HK 콜백/10s 폴백으로 늦게 실행되는 동안
        //   재잠수(postDive→diving)로 '새' 다이브가 시작되면, 이 finalize의 저장은 이미 리셋된 @State(새
        //   다이브의 diveSeconds/maxDepth)를 읽어 쓰레기 로그를 만들고, 정리(finalizeSessionPersistence/
        //   스냅샷 소거/워터락 플래그)는 진행 중인 새 다이브의 세션을 파괴했다. 세대가 바뀌었으면 전체 스킵
        //   — 재잠수는 같은 물리 세션의 계속이며 조직은 carry-forward, 로그는 새 다이브 종료 시 저장된다.
        let finalizeGeneration = vm.diveSessionGeneration
        let finalize: () -> Void = { [self] in
            if didFinalize { return }
            didFinalize = true
            vm.pendingScubaFinalize = nil   // v1.1.6: 1회 실행 — flush/HK콜백/타임아웃 어느 경로든 이후 no-op
            guard vm.diveSessionGeneration == finalizeGeneration else {
                isDiveEnding = false
                addLog("⏭️ Deferred finalize skipped — new dive started (gen \(finalizeGeneration) → \(vm.diveSessionGeneration)); session continues")
                return
            }
            // P1-2 재검증: OS 상태 덮어쓰기 금지 — reconcile(OS 잠금 유지 시 플래그 보존).
            sessionController.reconcileWaterLockAfterSessionEnd()
            finalizeScubaDiveEnd(logMessage: "✅ \(endReason.rawValue)")
            isDiveEnding = false
        }
        // v1.1.6 (HIGH 유실 수정): 지연 finalize 클로저 저장 — HK 콜백이 늦는 사이 재잠수가 발생하면
        //   재잠수 진입부(performDiveStartInitialization 직전)에서 즉시 flush한다. 그 시점엔 세대/라이브 상태가
        //   아직 직전 다이브의 것이라 로그가 정상 저장된 뒤 새 다이브가 시작(세대 불일치 스킵 유실 방지).
        vm.pendingScubaFinalize = finalize
        sensorManager.stopDiveWorkout {
            DispatchQueue.main.async { finalize() }
        }
        // HK 콜백 미발화 안전망 — 10초 후에도 미완이면 강제 finalize(가드로 중복 방지).
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
            finalize()
        }
    }

    // MARK: - Dive End Confirmation Actions (Legacy wrapper)

    private func confirmEndDive() {
        resolveEndPrompt(.userConfirmed)
    }

    /// P1 재검증: 확인창 종결 단일 진입점 — source×resolution 매핑은 DiveEndPromptLogic(테스트됨).
    ///   자동 만료(countdownExpired)를 사용자 confirmed 사유로 기록하지 않는다.
    private func resolveEndPrompt(_ resolution: DiveEndPromptResolution) {
        let source = vm.diveEndPromptSource
        vm.diveEndPromptSource = nil
        isHoldingEndDive = false
        endDive(reason: DiveEndPromptLogic.endReason(source: source, resolution: resolution))
    }

    // MARK: - Shared Scuba Dive End Logic

    /// 스쿠버 다이빙 종료 시 공통 후처리
    /// endDive()에서 워크아웃 종료 완료 후 호출됨 — 워크아웃/워터락은 이미 처리됨
    private func finalizeScubaDiveEnd(logMessage: String) {
        // v1.1.7 (감사 P1): 조직 워터마크를 지금으로 전진 — 복구/센서상실 hold 동안 디스패치가 막혀
        //   워터마크가 얼어 있으면, 종료 직후 첫 틱이 (얼어 있던 전체 구간)을 수면(0m) off-gassing으로
        //   일괄 적산해 조직을 비보수적으로 깎았다(수중이던 시간에 수면 크레딧). 전진시키면 그 구간은
        //   '크레딧 없음'(raw 유지)이 되어 기존 복구 관례(갭 크레딧 없음 = 보수)와 일치한다.
        //   정상 종료에서는 마지막 적용 결과 후 ≤1~2s 손실뿐(보수 방향, 무시 가능).
        lastTissueAdvanceTime = Date()
        pendingLoadDepthMax = 0

        // v3.4 R2: 배터리 경고 플래그/상태 리셋 — 다음 다이빙에서 다시 발동 가능하도록
        batteryCriticalFired = false
        batteryLowFired = false
        batteryWarningFired = false
        showBatteryWarning = false
        batteryWarningDismissAt = nil

        finishDiagnosticCapture()   // 진단 CSV를 닫고 아이폰으로 보낸다(앞서 마감하지 못한 파일 포함)

        // ━━━ 센서 상태 완전 초기화 (비정상 종료 후 잔여 상태 방지) ━━━
        sensorManager.hardResetDiveSession(reason: "Dive finalized: \(logMessage)")

        // GPS 출수 위치 기록
        // v1.1.2 (2026-06) fix: legacy diveLocationManager.currentCoordinate는 수중 GPS가 없어
        //   입수 직전 마지막 '수면' fix(=실제 출수점 아님)다. 여기서 seed하면 stale 좌표가
        //   SwiftData 레코드(saveDiveLog)와 iPhone DiveLog(exitPoint)에 그대로 박혀버린다.
        //   실제 출수 GPS는 captureExitAndFinalizeRouteAsync → DiveRouteLocationManager.captureExit가
        //   수면 복귀 후 post-surface fix로 비동기 확보하며, 그 결과를 exitCoordinate에 쓰고
        //   updateLatestDiveRoute로 레코드/아이폰에 반영한다. 따라서 저장 시점엔 nil로 두어
        //   비동기 captureExit 결과를 출수 좌표의 단일 권위 소스로 만든다(잘못된 좌표 기록 방지).
        exitCoordinate = nil

        // 비행금지 시간 계산 (NoFlyEngine — DAN/UHMS 12h/18h/24h 티어)
        // v1.1.7 (2026-08): 곱셈 보정계수+조직부하 모델 제거 → DAN/PADI 가이드라인과 동일한 3티어
        //   (단일 무감압 12h · 48h 내 반복/연속일 18h · 감압 24h). 기존 noFlyUntil은 절대 짧아지지 않음.
        // v1.2 (2026-06 실사용 점검) fix: 초저수심 세션 no-fly 게이트.
        //   스노클링 덕다이브가 1.2m 자동 진입으로 '다이빙' 기록되면 NoFlyEngine이
        //   최소 12h(이력 있으면 18h)를 무조건 부과/연장해 실다이빙의
        //   비행금지가 다음날까지 늘어나는 오정보 발생. 최대수심 < 3m + 무감압이면
        //   no-fly 계산·반복 이력에서 제외(기존 noFlyUntil은 그대로 유지 — 보수성 비훼손).
        // v1.1.6: 순간 decoRequired(표면에서 자동 해제)가 아니라 '이번 다이브에 감압 의무가 있었는지' 래치 사용 —
        //   완료된 사후-감압 다이브가 무감압으로 과소 기록되어 비행금지가 24h→12/18h로 짧아지던 문제 수정.
        let decoForHistory = vm.decoWasRequiredThisDive
        // v1.1.7 (감사 P2): 복구 finalize는 수심 기록이 절단됐을 수 있어(<3m 시드) 스노클 게이트를 그대로 쓰면
        //   실다이빙이 no-fly 0으로 빠진다 → 복구 세션은 지속시간(10분+) 또는 감압 이력으로도 대상 판정.
        let recoveredEligible = finalizeFromRecoveredSession
            && DiveThresholds.isNoFlyEligibleRecoveredRecord(duration: TimeInterval(diveSeconds), decoRequired: decoForHistory)
        let noFlyEligible = DiveThresholds.isNoFlyEligible(maxDepth: maxDepth, decoRequired: decoForHistory) || recoveredEligible
        if recoveredEligible && !DiveThresholds.isNoFlyEligible(maxDepth: maxDepth, decoRequired: decoForHistory) {
            addLog("✈️ No-Fly: recovered session with truncated depth record — treated as eligible (\(diveSeconds / 60)min)")
        }
        finalizeFromRecoveredSession = false
        if noFlyEligible {
            let diveProfile = DiveProfile(
                maxDepth: maxDepth,
                duration: TimeInterval(diveSeconds),
                decoRequired: decoForHistory,
                endTime: Date()
            )
            let calculatedNoFlyEnd = NoFlyEngine.shared.calculateNoFly(
                newDive: diveProfile,
                existingNoFlyEnd: noFlyUntil
            )
            noFlyUntil = calculatedNoFlyEnd
            noFlyRemainingSeconds = Int(calculatedNoFlyEnd.timeIntervalSinceNow)
            let noFlyHours = Int(ceil(calculatedNoFlyEnd.timeIntervalSinceNow / 3600))
            if let noFly = noFlyUntil {
                addLog("✈️ No-Fly: \(noFlyHours)h until \(DiveFormatting.shortTime(noFly))")
            }
        } else {
            addLog("✈️ No-Fly unchanged — shallow (max \(String(format: "%.1f", maxDepth))m < \(String(format: "%.0f", DiveThresholds.noFlyMinEligibleDepth))m, no deco)")
        }

        // v4.0.9: 권장 표층 휴식 시간 — 다이빙 프로파일 기반 동적 계산
        // PADI RDP / DAN 가이드라인 근사: 깊이·시간 비례, 감압 의무 시 +2h
        recommendedSurfaceInterval = computeRecommendedSurfaceInterval(
            maxDepth: maxDepth,
            duration: TimeInterval(diveSeconds),
            decoRequired: decoForHistory   // v1.1.6: 감압-이력 래치(위 no-fly와 동일 기준)
        )
        addLog("⏱️ Recommended SI: \(recommendedSurfaceInterval / 60) min")

        // 감압 위반 체크 (감압 필요 상태에서 수면 도달 = Deco Violation)
        // v5 r (2026-05-29): 24h 하드 락아웃 제거 → 강력 경고로 전환 (사용자 결정).
        //   사유: 보조 다이브 컴퓨터가 다음 다이브를 24h 막으면 다이버가 백업을 잃는 또 다른 안전 위험이 되고,
        //   업계(Shearwater 등) 관행과도 어긋남. 경고 배너(자동 닫힘+햅틱) + 로그 기록은 유지하여
        //   위반 사실은 분명히 알리되, 다음 다이빙을 차단하지 않음.
        // v2.1 (2026-09-22, 전체 점검): 순간 decoRequired가 아니라 요약과 **같은 래치**(summaryDecoViolated =
        //   surfacedWithDecoObligation || decoRequired, endDive에서 캡처)를 본다. 기본 경로의 두 자동 종료 — 워터락 해제(A)와
        //   물 밖 2분(B) — 는 ScubaSurfaceEndPolicy가 decoRequired == false일 때만 끝내므로, 수면에서 탈포화로 의무가 풀린
        //   뒤에야 finalize가 돌고 이 경고는 한 번도 뜨지 않았다. 요약은 빨간 VIOL을 찍는데 경고는 없는 모순이었다.
        if summaryDecoViolated {
            showDecoViolationAlert = true
            addLog("🚨 DECO VIOLATION — 감압 정지 미완료 수면 도달 (경고, 차단 없음)", haptic: .failure)
            // v2.0 (2026-09, 전체 감사 2라운드): 자동 해제를 **세팅 지점에서** 무장한다.
            //   종전에는 8초 타이머가 decoViolationAlertView의 .onAppear 안에만 있었는데,
            //   AOD(손목 내림)에서는 body가 isLuminanceReduced 분기로 갈려 그 뷰가 **뷰 계층에
            //   들어오지도 않는다**. 다이브 종료 finalize는 HK 콜백(≤10초) 안에서 도는데 그때
            //   다이버는 대개 손목을 내리고 있다(워터락). 그래서 .onAppear가 실행되지 않아
            //   플래그가 true로 고착됐고, 이 분기는 showDiveSummary/showWaterlockReleased보다
            //   **우선순위가 위**라 다음 다이브에서 처음 손목을 올리는 순간 수심·NDL·상승속도를
            //   가리고 8초간 전체 화면을 덮었다 — 직전 다이브에서 감압 의무를 못 지킨 다이버가
            //   바로 그 다음 다이브 중에 계기를 잃는다.
            //   같은 파일의 showDiveStartSplash(2초)는 이미 이 패턴이다 — 이 하나만 달랐다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [self] in
                showDecoViolationAlert = false
            }
        }

        // 안전정지 종료 신호는 엔진의 로그 판정을 따른다 — 화면 값(요구됨 && 미완료)으로 판정하면
        // 감압 정지로 채웠거나 대체된 다이브에 '건너뜀' 진동이 난다.
        switch SafetyStopEndVerdict.from(loggableCompletion: alarmEngine.safetyStop.loggableCompletion) {
        case .skipped: addLog("⚠️ Safety Stop Skipped!", haptic: .failure)
        case .completed: addLog("✅ Safety Stop Completed", haptic: .success)
        case .notApplicable: break
        }

        addLog(logMessage, haptic: .success)

        // v5 r (2026-05-29) 순서 수정: saveDiveLogLocally가 sampleBuffer를 읽어 depthSamples/
        //   maxAscentRate/minNdl을 채우므로, 버퍼를 reset하는 transferSampleBuffer()보다 먼저 실행해야 함.
        //   이전 순서(transfer→save)에서는 save가 빈 버퍼를 읽어 로그에 프로필/최대상승률/최소NDL이 누락됐음.

        // v2.2 (lane B): 산소 노출 장부 — 종료 CNS가 다음 다이브 잔류의 출발점, 이번 OTU는 24시간 목록으로.
        //   로그 저장·전송은 바로 아래에서 vm.oxygenExposure를 그대로 읽는다(장부 기록은 그 값을 바꾸지 않는다).
        recordOxygenExposureAtDiveEnd(endTime: Date())

        // 1) SwiftData 로컬 저장 (full sampleBuffer 읽기)
        saveDiveLogLocally()

        // 2) 다이빙 로그를 아이폰으로 전송
        sendDiveLogToiPhone()

        // 3) AI Analytics: 1Hz 샘플 전송 + 베이스라인 업데이트 (마지막 — 버퍼 reset)
        transferSampleBuffer()

        // Risk Index 리셋
        realTimeAnalyzer.reset()
        riskIndex = 0
        displayedRiskIndex = 0
        riskIndexHistory.removeAll()
        riskLevel = .low
        stressDetected = false

        saveSessionSnapshot()
        persistDiveState()
        // v2.2 lane E: 비행금지 최소 대기·수면 휴식 컴플리케이션 스냅샷(App Group) — 방금 영속한 NoFlyEngine 결과로.
        //   다이브 finalize에서 1회만 부른다(persistDiveState는 다이브 중 10초마다 불리므로 거기에 두지 않는다).
        WatchSurfaceWidgetSync.scheduleRefresh()
        UserDefaults.standard.removeObject(forKey: "diveSession.surfacePressureBar")
        // v2.0.1 (감사): 미확정 표시도 함께 정리 — 잔존하면 다음 다이브의 복구 재개가 '이전 다이브'의
        //   미확정을 물려받아, 이미 실측으로 확정된 pAtm을 뒤늦게 다시 건드릴 여지가 생긴다.
        DiveSessionStore.surfacePressureProvisional = false
        // v1.2 (2026-06 P3): diveSession.lastDepth(반복 다이브 recovery용 크래시-전 최대수심)도 종료 시 제거.
        //   안 지우면 반복 다이브 첫 ~3s 내 재부팅 시 recovery finalize가 '이전 다이브'의 최대수심을 찍을 수 있음.
        UserDefaults.standard.removeObject(forKey: "diveSession.lastDepth")
        // v1.1.7 (감사 P1): 감압-이력 래치 영속 키도 종료 시 제거 — 잔존하면 다음 복구 finalize가
        //   '이전 다이브'의 감압 이력을 물려받아 과대 청구(보수 방향이지만 오정보)될 수 있음.
        UserDefaults.standard.removeObject(forKey: "diveSession.decoWasRequired")
        DiveSessionStore.decoReadingsInvalid = false   // 수심 상실 래치의 영속본도 다이브 종료에 지운다(vm 값은 다음 다이브 시작까지 둔다)
        vm.gfAnchorDepthM = 0                                                        // v1.1.7: GF 앵커 정리
        UserDefaults.standard.removeObject(forKey: "diveSession.gfAnchorDepthM")
        // v1.1.4 (2026-07, 리뷰 P2): 세션 persistence를 명시적으로 idle 처리 — 수동/hold 종료는 FSM
        //   forceEnd(엔진 내부 전이)라 handlePhaseTransition을 안 거쳐 state=diving이 잔존, 재실행 시
        //   WatchRootView가 복구 후보로 오인(+복구창 가드가 idle 설정 수신을 pending으로 밈). 저장은 위에서
        //   이미 완료됐으므로 여기가 안전한 시점(저장 전 크래시면 state=diving 유지 → 복구가 로그 보존).
        sessionController.finalizeSessionPersistence()
        // v1.1.4 (2026-07, 리뷰 P3): 시작 스냅샷 키도 함께 정리 — 세션 상태 잔존과 겹치면 '이전 다이브'의
        //   tank/GF/mode가 다음 복구 로그에 섞일 여지를 차단(정상 시작마다 재기록되지만 벨트).
        for key in ["diveStartSnapshot.tankConfig", "diveStartSnapshot.gfLow",
                    "diveStartSnapshot.gfHigh", "diveStartSnapshot.diveMode"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 2.2 (lane timezone): 다이브 단위 시간대 스냅샷도 정리 — 잔존하면 다음 복구 로그가 이전 다이브의 시간대를 물려받는다.
        DiveSessionStore.diveStartTimeZone = nil
        vm.diveTimeZoneSnapshot = nil
        // v1.1.4 (2026-07, 델타 감사 HIGH): endDive→finalize 창(state가 아직 "diving"이라 복구창 재가드가
        //   드레인을 스킵)에 도착해 큐잉된 설정/탱크를, state=idle 확정 직후 배수 — 유휴 고착 방지.
        settingsManager.drainPendingAfterSessionFinalize()

        #if os(watchOS)
        stopExtendedRuntimeSession()

        // GPS 위치 업데이트 중지 (배터리 절약)
        diveLocationManager.stopUpdating()
        // 워크아웃 종료는 endDive()에서 이미 완료 — 여기서는 후처리만
        #endif

        // v1.2 실사용 감사 fix: 다이빙 종료를 런처에 통지.
        // .DiveStateChanged는 선언/관찰(WatchRootView 8초 후 카드 메뉴 복귀, WatchSettingsManager)만 있고
        // 발송처가 0곳이라 출수 후 showDiveMainView가 영영 안 풀려 다이빙 화면에 갇혔음.
        // WatchSettingsManager 쪽은 setDivingActive(false) 재호출(멱등)이라 안전.
        NotificationCenter.default.post(
            name: .DiveStateChanged,
            object: nil,
            userInfo: ["isDiving": false]
        )
    }

    private func cancelEndDive() {
        showDiveEndConfirmation = false
        diveEndConfirmed = false  // 플래그 리셋 → 다음 수면에서 다시 확인 가능
        // P1-1: 수동 창 상태 정리 — 취소 후 기존 워터락 재무장 경로는 아래에서 그대로 수행.
        isHoldingEndDive = false
        // surfacingSeconds는 SessionController가 관리 — 재하강 시 자동 리셋됨
        // v1.1.5 (2026-07, 외부 리뷰): stuck-shallow 출처 창에서 '계속 다이빙'을 선택하면 엔진 카운터도
        //   리셋 — 기존엔 버튼을 눌러도 카운터가 계속 누적돼 수십 초 뒤 엔진 강제종료가 그대로 발화했다
        //   (사용자의 명시적 선택 무시). 리셋으로 새 관찰 창(stuckShallowTimeoutSec)이 부여된다.
        if vm.diveEndPromptSource == .stuckShallow {
            vm.stateEngine.resetStuckShallowCounter()
        }
        vm.diveEndPromptSource = nil
        addLog("🔄 Dive end cancelled — continuing", haptic: .click)
        // v1.1.5 (2026-07): 확인 창 동안 submersion 재잠금을 보류하므로(WaterSubmersionDidBegin 가드),
        //   '계속 다이빙'을 명시 선택한 이 지점에서 워터락을 재무장한다. 손목이 물에서 안 나왔으면
        //   submersion 전이 이벤트가 다시 오지 않아, 재하강 분기(tick)와 함께 여기가 유일한 재무장 기회 —
        //   빠지면 남은 다이빙 내내 수중 터치가 살아 있는(팬텀 터치) 안전망 공백이 된다.
        if isDiving && !sessionController.isWaterLockActive {
            sessionController.engageWaterLockOnly()
            addLog("🔒 Water lock re-engaged (continue diving)")
        }
    }

    /// 해수/담수 변경 시 밀도 보정 즉시 반영
    private func applyWaterType(_ newType: DiveWaterType) {
        let density = newType.density
        sensorManager.setWaterDensity(density)
        addLog("🌊 Water type: \(newType.rawValue) (density: \(density))")
    }

    // MARK: - v3.4: Battery Warning Haptic Sequences (option #3)

    /// 🟡 20% 도달: .notification × 2 — "주의" 강도
    /// 패턴: 쿵-쿵 (0.3초 간격)
    private func playCautionBatteryHaptic() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.notification)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            WKInterfaceDevice.current().play(.notification)
        }
        #endif
    }

    /// 🟠 10% 도달: .notification × 3 — "경고" 강도
    /// 패턴: 쿵-쿵-쿵 (0.4초 간격) — 2번 패턴과 확실히 구분
    private func playLowBatteryHaptic() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.notification)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            WKInterfaceDevice.current().play(.notification)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            WKInterfaceDevice.current().play(.notification)
        }
        #endif
    }

    /// 🔴 5% 도달: .failure × 4 — "치명적" 강도
    /// 패턴: 쿵!-쿵!-쿵!-쿵! (1.0초 간격, 총 3초) — 절대 놓칠 수 없는 강한 패턴
    /// .failure 햅틱은 watchOS에서 실패/오류 전용으로 매우 독특한 진동 패턴
    private func playCriticalBatteryHaptic() {
        #if os(watchOS)
        playHaptic(.failure)   // 2.2.2: 실패 햅틱 시각을 남기는 길(첫 박자만 — 뒤 박자는 같은 사건이다)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            WKInterfaceDevice.current().play(.failure)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            WKInterfaceDevice.current().play(.failure)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            WKInterfaceDevice.current().play(.failure)
        }
        #endif
    }

    // MARK: - v2.0.1 (출시 게이트 진단): CSV 이벤트 필드
    //
    //  필드 계산을 헬퍼로 뺀 이유는 두 가지다.
    //   (1) 수집 게이트를 기록 호출 **바로 위**에 붙여, 개발자 모드가 꺼진 다이브에서는 Bool 한 번만
    //       읽고 끝나게 한다(DiagnosticEventLogTests가 '기록 바로 위 4개 코드 줄 안에 게이트'를 고정한다).
    //   (2) body 안의 .onChange 두 곳에 String(format:) 배열 리터럴을 직접 넣으면 타입 체커 예산을
    //       갉아먹는다 — 이 파일은 이미 .alert 하나가 그 한계를 넘어 별도 ViewModifier로 빠졌다.
    //  모든 헬퍼는 읽기 전용이고, 게이트 안에서만 불린다.

    /// 재부팅으로 갈라진 두 CSV를 잇는 열쇠 — 물리적으로 같은 다이브의 시작 epoch.
    ///   ScubaLogAccumulators 채택이 쓰는 값과 같은 키다(diveSession.startTime). 아직 기록 전이면 0이고,
    ///   0은 '모름'이다. 재개 경로에서는 복구된 시작 시각이 폴백이다.
    private func diagDiveStartEpochText() -> String {
        let persisted = UserDefaults.standard.double(forKey: "diveSession.startTime")
        let epoch = persisted > 0 ? persisted : (sessionController.recoveredDiveStartTime?.timeIntervalSince1970 ?? 0)
        return String(format: "%.3f", epoch)
    }

    private func diagCsvContext() -> DiveDebugLogger.Context {
        // hold·복구 대기는 isDiving == false인 **라이브 다이브**다 — idle로 뭉뚱그리면 CSV에서 그 구간이 사라진다.
        let hold = sessionController.sensorLostHoldActive
        let recovery = sessionController.pendingUnderwaterRecovery
        let lifecycle = hold ? "hold"
            : (recovery ? "recovery"
            : (isDiveEnding ? "ending"
            : (isDiving ? "diving" : (isReadyMode ? "ready" : "idle"))))
        let stopPhase = !safetyStopRequired ? "inactive"
            : (safetyStopCompleted ? "completed"
            : (showSafetyStopOverlay ? "counting\(safetyStopSeconds)" : "pending"))
        return DiveDebugLogger.Context(phase: lifecycle,
                                       safetyStopPhase: stopPhase,
                                       sessionState: vm.stateEngine.phase.rawValue)
    }

    private func diagSurfaceEndFields(_ out: ScubaSurfaceEndPolicy.Output, evidence: Bool) -> [(String, String)] {
        let unlockText: String
        switch out.unlock {
        case .none: unlockText = "none"
        case .armed: unlockText = "armed"
        case .end: unlockText = "end"
        case .refused(let refusal): unlockText = "refused_\(refusal)"
        }
        let oowText: String
        switch out.outOfWater {
        case .none: oowText = "none"
        case .end: oowText = "end"
        case .deferredForDeco: oowText = "deferredForDeco"
        }
        return [("unlock", unlockText),
                ("oow", oowText),
                ("end", out.endReason?.rawValue ?? "-"),
                ("credit", String(format: "%.1f", sensorManager.scubaOutOfWaterCreditSeconds)),
                ("calcDepth", String(format: "%.2f", calcDepth)),
                ("evidence", evidence ? "1" : "0"),
                ("atSurface", vm.stateEngine.phase == .surfacing ? "1" : "0"),
                ("osLock", osWaterLockActive ? "1" : "0"),
                ("appLock", sessionController.isWaterLockActive ? "1" : "0"),
                ("armed", out.unlockArmedAt == nil ? "0" : "1"),
                ("deco", decoRequired ? "1" : "0"),
                // v2.1 (2026-09-25): 갑판 수동 시작 다이브의 해제 종료 근거 — 실기기에서 이 열로 확인한다.
                ("submerged", hasSubmergedThisDive ? "1" : "0"),
                ("preEntry", sensorManager.scubaPreEntryDryEvidence ? "1" : "0")]
    }

    private func diagWaterLockFields(isLocked: Bool, edge: Bool) -> [(String, String)] {
        [("was", vm.scubaWasOsWaterLocked ? "1" : "0"),
         ("is", isLocked ? "1" : "0"),
         ("edge", edge ? "1" : "0"),
         ("appLock", sessionController.isWaterLockActive ? "1" : "0"),
         ("calcDepth", String(format: "%.2f", calcDepth))]
    }

    private func diagDepthAvailFields(from old: DepthAvailability) -> [(String, String)] {
        let fromText: String
        switch old {
        case .available: fromText = "available"
        case .handoffPending: fromText = "handoffPending"
        case .unavailable(let reason): fromText = "unavailable_\(reason.rawValue)"
        }
        return [("from", fromText),
                ("calcDepth", String(format: "%.2f", calcDepth)),
                ("evidence", sensorManager.scubaSurfaceExitEvidence ? "1" : "0")]
    }

    private func diagDepthUnavailFields(reason: DepthUnavailableReason, wasUnavailable: Bool) -> [(String, String)] {
        let recentHaptic = lastDepthUnavailableHapticAt.map { Date().timeIntervalSince($0) < 30 } ?? false
        return [("reason", reason.rawValue),
                ("applies", depthUnavailableWarningApplies ? "1" : "0"),
                ("endConfirm", showDiveEndConfirmation ? "1" : "0"),
                ("recentHaptic", recentHaptic ? "1" : "0"),
                ("wasUnavail", wasUnavailable ? "1" : "0"),
                ("evidence", sensorManager.scubaSurfaceExitEvidence ? "1" : "0"),
                ("credit", String(format: "%.1f", sensorManager.scubaOutOfWaterCreditSeconds)),
                ("calcDepth", String(format: "%.2f", calcDepth))]
    }

    private func addLog(_ message: String, haptic: HapticType? = nil) {
        log.append(LogEntry(message))
        // 메모리 보호: 최대 500개 로그 유지
        if log.count > 500 { log.removeFirst(log.count - 500) }
        if let h = haptic {
            playHaptic(h)
        }
    }

    // MARK: - AI Analytics: Sample Transfer

    /// 다이빙 종료 시 1Hz 샘플 데이터를 iPhone으로 전송
    private func transferSampleBuffer() {
        guard sampleBuffer.count >= 30 else {
            addLog("📊 Not enough data for analysis (\(sampleBuffer.count)s)")
            sampleBuffer.reset()
            return
        }

        addLog("📊 AI Analysis: \(sampleBuffer.count) samples collected")

        // 베이스라인 업데이트
        let validHR = sampleBuffer.samples.filter { $0.heartRate > 0 }
        let first5min = Array(validHR.prefix(300))
        let baseHR = first5min.isEmpty ? 72.0 :
            Double(first5min.map(\.heartRate).reduce(0, +)) / Double(first5min.count)
        // 세션 평균 리스크 인덱스 — riskIndexHistory의 전체 평균 사용
        // 이전: 마지막 순간값 사용 → 베이스라인 왜곡 (다이빙 종료 직전 값에 편향)
        let avgRisk: Double
        if riskIndexHistory.isEmpty {
            avgRisk = 25.0
        } else {
            avgRisk = Double(riskIndexHistory.reduce(0, +)) / Double(riskIndexHistory.count)
        }

        var baseline = PersonalBaseline.load()
        baseline.update(with: DiveSessionSummary(
            maxDepth: maxDepth,
            duration: TimeInterval(diveSeconds),
            baselineHR: baseHR,
            avgRiskIndex: avgRisk,
            measuredSAC: nil  // v2.0.1 (감사 3라운드, 오너 결정 #4): 워치엔 SPG 입력이 없다 — 자기 baseline.avgSAC를 자기에게 넣던 순환 제거
        ))
        baseline.save()
        realTimeAnalyzer.updateBaseline(baseline)

        // iPhone으로 1Hz 데이터 전송 — v1.2 (2026-06 실사용 점검): 단발 transferFile → 영속 재전송 큐.
        //   이전: tmp 파일 + transferFile 1회뿐 — 세션 미활성/전송 실패(시스템 tmp 정리 등) 시
        //   이 다이빙의 실측 분석 데이터가 영구 소실되고 iPhone은 합성(예시 프로필) 리포트만 생성했음.
        //   수정: WCM.sendDiveSamples가 Documents에 영속 저장, didFinish 성공 시에만 삭제,
        //   실패/미활성 시 다음 activation/reachable 시점에 자동 재전송 (다이브 로그 오프라인 큐와 동일 패턴).
        // diveDate는 다이브 '시작'시각 + dateBasis "start" 마커 — 이전 종료시각 전송은 로그 date(시작시각)와
        //   다이브 길이만큼 어긋나 5분 이상 다이빙에서 report(for:) 300초 매칭이 항상 실패했다.
        if let data = sampleBuffer.encode() {
            let metadata: [String: Any] = [
                "type": "diveSamples",
                "sampleCount": sampleBuffer.count,
                "maxDepth": maxDepth,
                "duration": diveSeconds,
                "diveDate": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-Double(diveSeconds))),
                "dateBasis": "start"
            ]
            WatchConnectivityManager.shared.sendDiveSamples(data: data, metadata: metadata)
            addLog("📤 Queued \(sampleBuffer.count) samples for iPhone")
        }

        sampleBuffer.reset()
    }

    private func saveSessionSnapshot() {
        var session = DiveSession(
            startedAt: Date().addingTimeInterval(TimeInterval(-diveSeconds)),
            endedAt: isDiving ? nil : Date(),
            maxDepth: maxDepth,
            log: log.suffix(120)
        )

        // Mark end if not diving
        if !isDiving {
            session.endedAt = Date()
            // NOTE: sendDiveLogToiPhone()은 스쿠버 종료 블록에서 직접 호출됨
            // (프리다이빙에서 maxDepth 리셋 후 호출되면 0.0m 로그 전송되는 버그 방지)
        }

        do {
            let data = try JSONEncoder().encode(session)
            lastSessionJSON = String(data: data, encoding: .utf8) ?? ""
        } catch {
            // keep silent in UI (watch)
        }
    }
    
    /// 다이빙 로그를 아이폰으로 전송
    private func sendDiveLogToiPhone() {
        // 최소 수심 필터: 1m 이상 하강한 기록만 로그로 전송
        // 다이빙 모드만 켜고 물에 들어가지 않은 경우 빈 로그 방지
        let minLogDepth = DiveThresholds.diveEntryDepth
        guard maxDepth >= minLogDepth else {
            addLog("ℹ️ Dive log skipped — max depth \(String(format: "%.1f", maxDepth))m < \(String(format: "%.1f", minLogDepth))m")
            return
        }

        // TankConfig — 다이브 시작 스냅샷 우선 (v1.1.4 리뷰 P1: endDive의 pending 적용이 저장보다 먼저라,
        //   현재값을 읽으면 방금 끝난 다이브 로그에 다음 다이브용 가스/압력이 섞임)
        let tankConfig = vm.diveTankConfigSnapshot ?? loadTankConfig()

        // 평균 수온 계산
        let avgTemp: Double? = tempSamples.isEmpty ? nil : tempSamples.reduce(0, +) / Double(tempSamples.count)

        // 다이빙 모드 — 시작 스냅샷 우선 (v1.1.4 리뷰 P1 후속: endDive의 pending 적용이 저장보다 먼저라
        //   현재값을 읽으면 방금 끝난 다이브의 모드가 다음 다이브용으로 바뀔 수 있음)
        let currentDiveMode = vm.diveModeSnapshot ?? settingsManager.settings.diveMode

        // DiveLog 객체 생성 (GPS, 수온, 비행금지, 다이빙 모드 포함)
        // v5 r (2026-05-29): saveDiveLogLocally가 먼저 만든 SwiftData record의 id를 재사용 →
        //   나중에 도착하는 route/exit 업데이트(동일 id)가 iPhone에서 같은 로그에 병합됨.
        //   이전엔 Path A가 임의 UUID라 route 업데이트가 다른 id로 와서 근접-dedup에 drop → 3D 경로 유실.
        // 단, lastDive는 SwiftData 저장 성공 시에만 갱신되므로 저장 실패 시 '이전 다이브'일 수 있음.
        //   lastDive.date(=다이브 시작시각)가 이번 다이브 시작시각과 일치할 때만 재사용 (다이브 길이 무관).
        // v1.1.4 (2026-07, 실사용 감사): saveDiveLogLocally가 방금 전달한 canonical id를 최우선 사용 —
        //   일시 저장 실패 시에도 전송본과 SwiftData 저장본(펜딩 재시도 포함)의 UUID가 갈라지지 않아,
        //   이후 route/출수GPS 업데이트와 삭제 tombstone이 iPhone에서 같은 로그에 정확히 매칭된다.
        let thisDiveStart = Date().addingTimeInterval(-Double(diveSeconds))
        let unifiedID: UUID = {
            if let canonical = vm.lastSavedDiveRecordID {
                vm.lastSavedDiveRecordID = nil   // 교차 다이브 오염 방지 — 1회성 소비
                return canonical
            }
            if let last = DiveLogStore.shared.lastDive,
               abs(last.date.timeIntervalSince(thisDiveStart)) < 60 {
                return last.id
            }
            return UUID()
        }()
        var diveLog = DiveLog(
            id: unifiedID,
            date: Date().addingTimeInterval(TimeInterval(-diveSeconds)),
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            duration: TimeInterval(diveSeconds),
            avgSAC: calculateAverageSAC(),
            startBar: tankConfig.startBar,
            endBar: estimateEndPressure(tankConfig: tankConfig),
            tankConfig: tankConfig,
            location: nil,
            totalDives: loadTotalDives() + 1,
            entryPoint: entryCoordinate,
            exitPoint: exitCoordinate,
            waterTempMin: minTemp < 99.0 ? minTemp : nil,
            waterTempMax: maxTemp > -99.0 ? maxTemp : nil,
            waterTempAvg: avgTemp,
            noFlyUntil: noFlyUntil,
            diveMode: currentDiveMode
        )
        // v1.2: 다이브 시점의 안전 설정/감압 여부를 로그에 기록(아이폰 상세에서 정확한 과거값 표시).
        // v1.1.4 (리뷰 P1): 현재 설정이 아니라 다이브 시작 스냅샷 GF — endDive의 pendingSettings 적용이
        //   저장보다 먼저라, 현재값을 읽으면 이 다이브가 실제로 돈 GF가 아닌 다음 다이브 GF가 기록됨.
        let logGfLow = vm.diveGfLowSnapshot ?? settingsManager.settings.conservativeLevel.gfLow
        let logGfHigh = vm.diveGfHighSnapshot ?? settingsManager.settings.conservativeLevel.gfHigh
        diveLog.gfLow = Int((logGfLow * 100).rounded())
        diveLog.gfHigh = Int((logGfHigh * 100).rounded())
        diveLog.decoRequired = vm.decoWasRequiredThisDive   // v1.1.6: 이번 다이브의 감압-이력(순간값 아님)
        // v2.2 (lane B): 산소 노출 — WatchConnectivity 페이로드 전용(CloudKit 필드 아님). 아이폰은 없으면 프로파일로 계산한다.
        //   v2.2 (cns 레인): 잔류를 모르면 종료 CNS는 nil(허위 정확도 금지 — 아이폰은 '계산값'으로 이번 다이브 몫만 보인다).
        diveLog.cnsPercent = vm.oxygenExposure?.loggableEndCNSPercent
        diveLog.otu = vm.oxygenExposure?.otu
        diveLog.o2ModelRangeExceeded = vm.oxygenExposure?.exceededModelRange   // v2.2 (cns 레인)
        // 2.2 (lane timezone): 다이브 시작 시의 시간대 — saveDiveLogLocally와 같은 규칙(scubaLogTimeZone).
        diveLog.timeZoneStamp = scubaLogTimeZone(diveStart: diveLog.date)

        // WatchConnectivity로 전송
        connectivity.sendDiveLog(diveLog)
        
        // 전송 완료 로그
        addLog("📤 Log sent to iPhone")
        
        // 총 다이빙 횟수 증가
        saveTotalDives(loadTotalDives() + 1)
    }
    
    /// v2.2 (lane B): 다이브 종료를 산소 노출 장부에 기록한다(finalizeScubaDiveEnd에서 로그 저장 직전 1회).
    ///   · 추적한 다이브: 종료 CNS(잔류 포함)가 다음 잔류의 출발점, 이번 OTU는 24시간 목록.
    ///   · 추적하지 못한 다이브(스냅샷 없는 복구 finalize): 새 노출을 지어내지 않되 다이브 시작 이후에 배출 크레딧도 주지 않는다.
    private func recordOxygenExposureAtDiveEnd(endTime: Date) {
        let next: OxygenExposureLedger
        if let exposure = vm.oxygenExposure {
            next = vm.oxygenLedger.recordingDiveEnd(at: endTime, state: exposure)
            addLog("🫧 O₂ exposure: CNS \(String(format: "%.0f", exposure.cnsPercent))% · OTU \(String(format: "%.0f", exposure.otu))")
        } else {
            next = vm.oxygenLedger.recordingUnknownDive(start: endTime.addingTimeInterval(-Double(diveSeconds)), end: endTime)
            addLog("🫧 O₂ exposure unknown for this dive (recovery without snapshot) — residual CNS now 'insufficient data'")
        }
        vm.oxygenLedger = next
        DiveSessionStore.oxygenExposureLedger = next
    }

    /// SwiftData 로컬 저장
    private func saveDiveLogLocally() {
        let minLogDepth = DiveThresholds.diveEntryDepth
        guard maxDepth >= minLogDepth else { return }

        let endTime = Date()
        let startTime = endTime.addingTimeInterval(TimeInterval(-diveSeconds))
        // v1.1.4 (리뷰 P1 후속): 시작 스냅샷 우선 — sendDiveLogToiPhone과 동일 규칙
        let currentDiveMode = vm.diveModeSnapshot ?? settingsManager.settings.diveMode

        // Extract depth samples from buffer (downsample to 2s intervals for storage)
        let allSamples = sampleBuffer.samples
        let depthSamples: [DepthSampleRecord] = stride(from: 0, to: allSamples.count, by: 2).map { i in
            let s = allSamples[i]
            return DepthSampleRecord(timestamp: s.timestamp, depth: s.depth)
        }

        // Extract heart rate samples (only non-zero, downsample to 2s)
        let heartRateSamples: [HeartSampleRecord] = stride(from: 0, to: allSamples.count, by: 2).compactMap { i in
            let s = allSamples[i]
            guard s.heartRate > 0 else { return nil }
            return HeartSampleRecord(timestamp: s.timestamp, bpm: s.heartRate)
        }

        // Calculate max ascent rate from samples
        // v2.0 (2026-09, 전체 감사): abs()가 **방향을 지웠다.** 부호 규약은 명시돼 있다 —
        //   AlarmEngine.AlarmInput.ascentRate: "음수 = 상승, 양수 = 하강"(같은 규약의 m/s 샘플).
        //   다이버는 훈련상 천천히 올라오고(≤9~18 m/min) 하강은 그보다 훨씬 빠르므로, abs().max()는
        //   사실상 **최대 하강속도**를 돌려줬다. 그 값이 로그의 "최대 상승"으로 저장돼 아이폰 상세와
        //   CloudKit까지 갔다 — 다이버가 '내가 너무 빨리 올라왔나'를 확인하는 바로 그 숫자다.
        //   상승분(음수)만 양수로 뒤집어 최대를 취한다. 상승이 전혀 없었으면 0.
        let maxAscent = allSamples.map { max(0.0, -($0.ascentRate * 60)) }.max() ?? 0.0

        // Calculate min NDL from samples
        let ndlValues = allSamples.map { $0.ndl }.filter { $0 < 999 }
        let minNdl = ndlValues.min() ?? 99

        // Average temperature
        // v1.1.7 (출시 감사): 샘플이 없을 때 tempDisplay(추정 표시값)로 대체하던 폴백을 제거한다.
        //   그 값은 측정된 적이 없는데 로그에는 실측 수온과 구분되지 않는 숫자로 남았다.
        //   프리다이브 경로가 이미 쓰는 -99 센티넬로 통일 → makeDiveLog가 nil로 저장하고
        //   목록·상세·아이폰이 모두 '수온 없음'으로 그린다.
        let avgTemp: Double = tempSamples.isEmpty
            ? -99.0
            : tempSamples.reduce(0, +) / Double(tempSamples.count)

        // v1.1.4 (2026-07, 데이터손실 수정): 리치 필드도 SwiftData에 함께 영속 → 직접 전송 실패 후
        //   폴백 재전송(신규기기/재부팅/오프라인)에서도 tankConfig(Nitrox O₂%)·No-Fly·GF·deco가 무손실.
        // v1.1.4 (리뷰 P1): 다이브 시작 스냅샷 우선 — endDive의 pending 적용이 저장보다 먼저라
        //   현재값을 읽으면 다음 다이브용 가스/GF가 이 로그에 섞임(sendDiveLogToiPhone과 동일 규칙).
        let logTankConfig = vm.diveTankConfigSnapshot ?? loadTankConfig()
        let logGfLow = vm.diveGfLowSnapshot ?? settingsManager.settings.conservativeLevel.gfLow
        let logGfHigh = vm.diveGfHighSnapshot ?? settingsManager.settings.conservativeLevel.gfHigh
        let savedRecordID = DiveLogStore.shared.saveDiveLog(
            startTime: startTime,
            endTime: endTime,
            duration: TimeInterval(diveSeconds),
            diveMode: currentDiveMode.rawValue,
            // v1.1.2 (2026-06 audit): 저장 maxDepth는 표시용 반올림(nearest, 최대 0.05m 얕음) 대신
            //   monotonic raw를 0.1m 올림 → 기록이 실제 도달 수심보다 절대 얕지 않게(보수적).
            maxDepth: max(maxDepth, (maxDepthRaw * 10).rounded(.up) / 10),
            avgDepth: avgDepth,
            temperature: avgTemp,
            maxAscentRate: maxAscent,
            ndlMin: minNdl,
            entryCoordinate: entryCoordinate,
            exitCoordinate: exitCoordinate,
            depthSamples: depthSamples,
            heartRateSamples: heartRateSamples,
            // v4.0.8 (audit fix S3): 안전정지 완료/미완료 기록
            safetyStopCompleted: coreEngine.alarmEngine.safetyStop.loggableCompletion,
            // v2.0 (오너 결정): 다이빙 중 액션 버튼으로 찍은 지점들.
            markers: vm.diveMarkers.isEmpty ? nil : vm.diveMarkers,
            // v1.1.4 (2026-07): 리치 필드 영속 (sendDiveLogToiPhone과 동일 값) — 무손실 폴백 재전송
            tankConfig: logTankConfig,
            noFlyUntil: noFlyUntil,
            gfLow: Int((logGfLow * 100).rounded()),
            gfHigh: Int((logGfHigh * 100).rounded()),
            // v1.1.7 (2026-09, 감사): 순간값 decoRequired → **다이브 단위 래치**로. sendDiveLogToiPhone
            //   (L6953)은 이미 vm.decoWasRequiredThisDive를 보내는데 로컬 record만 순간값을 저장해,
            //   정지를 제대로 마치고 올라온 감압 다이빙이 폴백 재전송(수면 시 아이폰이 범위 밖) 경로에서는
            //   '무감압'으로 바뀌어 도착했다. 비행금지 티어가 24h→12/18h로 과소 청구되는 방향이다.
            decoRequired: vm.decoWasRequiredThisDive,
            avgSAC: calculateAverageSAC(),
            startBar: logTankConfig.startBar,
            endBar: estimateEndPressure(tankConfig: logTankConfig),
            // v2.2 (lane B): 종료 CNS(잔류 포함)·이번 다이브 OTU. 추적하지 않았으면 nil = 미기록(지어내지 않는다).
            cnsPercent: vm.oxygenExposure?.loggableEndCNSPercent,   // v2.2 (cns 레인): 잔류를 모르면 nil
            otu: vm.oxygenExposure?.otu,
            o2ModelRangeExceeded: vm.oxygenExposure?.exceededModelRange,
            // 2.2 (lane timezone): 다이브 시작 시의 시간대(없으면 추정 — scubaLogTimeZone)
            timeZone: scubaLogTimeZone(diveStart: startTime)
        )

        // Estimated Dive Route — 방금 저장한 record의 canonical id로 출수 GPS 비동기 부착.
        // v1.2 (2026-06 P2 fix): lastDive?.id 재조회 제거 — 저장 실패 시 '이전 다이브'로 부착돼
        //   과거 레코드를 손상시키던 것 방지. saveDiveLog가 반환한 이번 다이브의 id를 그대로 사용.
        captureExitAndFinalizeRouteAsync(forRecordID: savedRecordID)

        // v1.1.4 (2026-07, 실사용 감사): 직후의 sendDiveLogToiPhone도 같은 canonical id를 쓰도록 전달
        //   (lastDive-date 휴리스틱은 저장 실패 시 UUID가 갈라지는 폴백으로만 유지).
        vm.lastSavedDiveRecordID = savedRecordID
    }

    /// 2.2 (lane timezone, 오너 결정 §8): 스쿠버 로그의 시간대 — 다이브 시작 스냅샷(복구 시 영속값에서 재수화)이 단일 진실.
    ///   스냅샷이 없는 경우는 2.2 이전 빌드에서 시작해 이 빌드에서 finalize되는 다이브뿐이다 — 그때만 지금 이 기기의
    ///   시간대를 **추정**으로 적는다(inferredAtMigration). sendDiveLogToiPhone과 saveDiveLogLocally가 같은 값을 쓴다.
    private func scubaLogTimeZone(diveStart: Date) -> DiveTimeZoneStamp {
        vm.diveTimeZoneSnapshot ?? .capture(at: diveStart, source: .inferredAtMigration)
    }

    /// 평균 SAC 계산 (Surface Air Consumption) — 추정치(트랜스미터 없음).
    /// v2.0.1 (감사 3라운드 F056): 클램프된 endBar에서 소비량을 역산하지 않는다. 종전식
    ///   `vol × (start − estimateEndPressure)`는 30 bar 하한에 걸리는 순간 SAC이 모델 자신의 가정보다 낮아졌다
    ///   (12 L/200 bar·25 m·40분 → 14.57 L/min). 원시 누적 리터 ÷ (평균 압력 × 적분 구간)으로 계산한다.
    ///   누적값이 없으면(복구 finalize에서 스냅샷도 없음) 0 = 미기록. 탱크 설정과 무관하므로 스냅샷 조회도 불필요.
    private func calculateAverageSAC() -> Double {
        ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: vm.estimatedGasUsedLiters,
                                       avgDepth: avgDepth,
                                       integratedSeconds: vm.lastGasDiveSeconds)
    }

    /// v2.0.1 (감사 3라운드 F057/F079): 복구 finalize 시드 — 다이브 중 10 s 주기로 영속한 로그 누적값
    ///   (평균 수심 샘플·추정 가스)을 되살린다. 종전에는 재실행한 vm의 0이 그대로 로그에 들어가
    ///   avgDepth 0.0 / avgSAC 0.0 / 수면압(1 ata) 기준 endBar가 저장됐다.
    ///   같은 다이브(diveSession.startTime 일치)의 스냅샷만 채택한다. 없으면 아무것도 채우지 않는다 →
    ///   로그는 '미기록'(0)이 된다. 앱이 죽어 있던 구간의 소비는 추정하지 않는다 — 수면 finalize의 조직
    ///   처리(그 구간에 로딩도 크레딧도 없음)와 같은 규약이다.
    private func adoptPersistedLogAccumulatorsForRecoveredDive() {
        guard let snap = ScubaLogAccumulators.recoverable(
            DiveSessionStore.scubaLogAccumulators,
            recoveredDiveStartEpoch: sessionController.recoveredDiveStartTime?.timeIntervalSince1970,
            inMemoryGasUsedLiters: vm.estimatedGasUsedLiters,
            inMemoryDepthSampleCount: depthSampleCount
        ) else {
            addLog("🧾 Recovery finalize: no matching log accumulators — avgDepth/SAC/endBar stored as unknown")
            return
        }
        vm.estimatedGasUsedLiters = snap.gasUsedLiters
        vm.lastGasDiveSeconds = snap.gasIntegratedSeconds
        depthSampleSum = snap.depthSampleSum
        depthSampleCount = snap.depthSampleCount
        avgDepth = snap.avgDepth
        // v2.2 (lane B): 산소 노출 — 스냅샷이 들고 있을 때만(2.1.x 스냅샷은 nil → 로그는 '미기록', 장부는 크레딧 없이 유지).
        if vm.oxygenExposure == nil, let cns = snap.o2CNSPercent, let otu = snap.o2OTU {
            vm.oxygenExposure = snap.oxygenExposureState(cns: cns, otu: otu)
            vm.lastO2ExposureDiveSeconds = snap.o2IntegratedSeconds ?? 0
        }
        addLog("🧾 Recovery finalize: log accumulators restored (\(snap.gasIntegratedSeconds)s, avg \(String(format: "%.1f", snap.avgDepth))m)")
    }
    
    /// v2.2 (lane B): 가스·탱크 페이지의 CNS%.
    ///   다이브 중(그리고 종료 finalize가 장부에 기록하기 전의 창)에는 라이브 값(잔류 포함), 그 밖에서는 장부의 잔류를 지금까지 배출한 값.
    ///   v2.2 (lane B 리뷰): **센서 상실 hold·수중 재부팅 복구 대기에서는 nil('--')이다.** 두 상태는 isDiving == false 라
    ///   아래 비-다이브 분기로 떨어져 장부의 다이브 전 잔류를 수면 속도로 배출한 값(예: 'CNS 12')을 그렸다 — 다이버는 60 %로
    ///   수중에 있을 수 있는데, 같은 화면이 다른 수심 파생값은 전부 '--'로 거부한다(depthReadingsUnavailable).
    ///   비-다이브 분기는 **저장소의 장부**를 읽는다(vm 사본이 아니라) — 원격 초기화나 프리다이브 진입 finalize가 저장소를 바꿔도
    ///   수면 화면이 다음 다이브 시작까지 옛 잔류를 그리지 않게. 작은 JSON 한 번이다.
    private var oxygenCNSForDisplay: Double? {
        if depthReadingsUnavailable { return nil }
        if isDiving || isDiveEnding { return vm.oxygenExposure?.cnsPercent }
        return DiveSessionStore.oxygenExposureLedger.residualCNS(at: Date())
    }

    /// v2.2 (lane B): 가스·탱크 페이지의 최근 24시간 OTU — 끝난 다이브들 + 진행 중 다이브. hold·복구 대기는 CNS와 같은 이유로 nil.
    private var oxygenOTU24hForDisplay: Double? {
        if depthReadingsUnavailable { return nil }
        let now = Date()
        if isDiving || isDiveEnding {
            guard let exposure = vm.oxygenExposure else { return nil }
            return vm.oxygenLedger.dailyOTU(at: now, liveDiveOTU: exposure.otu)
        }
        return DiveSessionStore.oxygenExposureLedger.dailyOTU(at: now)
    }

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 위 CNS가 **아는 값**인가. 다이브 중에는 이어받은 잔류를 알았는가, 밖에서는 장부의
    ///   잔류를 아는가(이전 다이브의 데이터가 부족했으면 마지막 다이브 종료 24시간까지 모른다). 모르면 칸은 '—'다.
    private var oxygenCNSKnownForDisplay: Bool {
        if isDiving || isDiveEnding { return vm.oxygenExposure?.residualKnown ?? true }
        return DiveSessionStore.oxygenExposureLedger.isResidualKnown(at: Date())
    }

    /// v2.2 (cns 레인): 24시간 OTU를 아는가 — 값을 모르는 다이브가 24시간 창 안에 있으면 모른다.
    private var oxygenOTU24hKnownForDisplay: Bool {
        if isDiving || isDiveEnding { return vm.oxygenLedger.isDailyOTUKnown(at: Date()) }
        return DiveSessionStore.oxygenExposureLedger.isDailyOTUKnown(at: Date())
    }

    /// v2.2 (cns 레인): 이번 다이브에 ppO₂가 CNS 모델 범위(1.6 bar)를 넘었는가 — 다이브 중·종료 창에서만(수면 표시는 장부 잔류라 해당 없음).
    private var oxygenModelRangeExceededForDisplay: Bool {
        guard isDiving || isDiveEnding, !depthReadingsUnavailable else { return false }
        return vm.oxygenExposure?.exceededModelRange ?? false
    }

    /// 종료 압력 추정 (실제 압력계가 없으므로 SAC 기반 추정)
    /// v1.1.x: 라이브 예상 잔여 가스(GTR) — 다이빙 중 TANK 페이지 표시용. 고정 기본 SAC × 현재 수심/심박(추정치).
    private var liveGasEstimate: GasEstimator.Estimate {
        // v2.0.1 (감사 3라운드 F052): 적분과 **같은** 래치 심박 — 둘이 다르면 표시 GTR과 누적 잔압이 서로 어긋난다.
        GasEstimator.estimate(tank: loadTankConfig(),
                              usedLiters: vm.estimatedGasUsedLiters,
                              currentDepth: calcDepth,
                              heartRate: vm.gasHeartRateLatch.effectiveBPM(live: liveHeartRate),
                              baseline: vm.gasBaseline)
    }

    /// 로그 종료압 — 추정치(트랜스미터 없음).
    /// v2.0.1 (감사 3라운드 F056): 라이브 EST와 **같은 함수**(GasEstimator.estimate().remainingBar, 하한 0)를 쓴다.
    ///   종전 `max(30.0, …)`는 라이브가 '~0 bar'를 보인 다이브를 로그에 30 bar로 남겼다.
    /// v2.0.1 (감사 3라운드 F057/F079): 누적값이 없을 때의 폴백(`18 L/min × 분 × (avgDepth/10 + 1)`)을 제거한다.
    ///   그 경로는 복구 finalize에서만 닿았고, 그때 avgDepth가 0이라 **수면 압력** 소비로 계산돼 종료압이 크게
    ///   낙관적이었다. 이제 복구 finalize는 영속 스냅샷을 되살리고(adoptPersistedLogAccumulatorsForRecoveredDive),
    ///   그것도 없으면 0 = 미기록을 저장한다.
    private func estimateEndPressure(tankConfig: TankConfig) -> Double {
        ScubaLogGasEstimate.endBar(tank: tankConfig, integratedGasUsedLiters: vm.estimatedGasUsedLiters)
    }
    
    /// TankConfig 로드
    private func loadTankConfig() -> TankConfig {
        // WatchSettingsManager를 단일 소스로 사용 (키 불일치 방지)
        return settingsManager.tankConfig.validated()
    }
    
    /// 총 다이빙 횟수 로드
    private func loadTotalDives() -> Int {
        return UserDefaults.standard.integer(forKey: "totalDives")
    }
    
    /// 총 다이빙 횟수 저장
    private func saveTotalDives(_ count: Int) {
        UserDefaults.standard.set(count, forKey: "totalDives")
    }

    private func loadLastSessionIfAny() {
        guard !lastSessionJSON.isEmpty, let data = lastSessionJSON.data(using: .utf8) else { return }
        if let last = try? JSONDecoder().decode(DiveSession.self, from: data) {
            addLog("Last session loaded (max \(String(format: "%.1f", last.maxDepth))m)")
        }
    }

    // MARK: - Helpers UI

    
    // Design system 사용: DiveColors.depthColor(for:), DiveColors.ndlColor(for:)


    /// 비행금지 남은 시간 표시 (시:분 형식)
    // MARK: - Battery Helpers

    private var batteryIconName: String {
        switch batteryLevel {
        case 0.75...: return "battery.100"
        case 0.50..<0.75: return "battery.75"
        case 0.25..<0.50: return "battery.25"
        default: return "battery.0"
        }
    }

    private var batteryColor: Color {
        switch batteryLevel {
        case 0.20...: return DiveColors.labelSecondary
        case 0.10..<0.20: return DiveColors.ndlWarning
        default: return DiveColors.ndlDanger
        }
    }

    /// Risk Index 뱃지 색상 (displayedRiskIndex 기반 — UI 안정성 확보)
    /// 임계값: RiskLevel.init(index:)과 동일 (0-25 low, 26-50 moderate, 51-75 elevated, 76+ high)
    private var riskBadgeColor: Color {
        switch displayedRiskIndex {
        case 0...25:    return DiveColors.safe        // Low
        case 26...50:   return DiveColors.ndlWarning  // Moderate
        case 51...75:   return DiveColors.maxDepth    // Elevated
        default:        return DiveColors.ndlDanger   // High
        }
    }


    /// 짧은 시간 포맷 (HH:mm) — static 캐시로 매 초 DateFormatter 생성 방지

    /// v1.1.7 (2차 감사): 영속된 비행금지 종료 시각을 vm에 채택 — 현재 값보다 더 늦을 때만(단조).
    ///   restorePersistedDiveState 이후에 다른 경로(크래시 세션 stale 등록 등)가 키를 갱신했을 수 있어
    ///   onAppear 말미에 한 번 더 동기화한다.
    private func adoptPersistedNoFlyIfLater() {
        guard noFlyUntilTimestamp > 0 else { return }
        let persisted = Date(timeIntervalSince1970: noFlyUntilTimestamp)
        guard persisted > Date() else { return }
        if let current = noFlyUntil, current >= persisted { return }
        noFlyUntil = persisted
        noFlyRemainingSeconds = max(0, Int(persisted.timeIntervalSinceNow))
        addLog("✈️ No-Fly adopted from persistence: \(noFlyRemainingSeconds / 3600)h remaining")
    }

    /// 영속화된 다이빙 상태 복원 (앱 재시작 시)
    /// - decoViolation: @AppStorage로 자동 복원
    /// - noFlyUntil: @AppStorage → noFlyUntilTimestamp → vm.noFlyUntil 복원
    /// - tissuesPN2: @AppStorage → tissuesPN2JSON → vm.tissuesPN2 복원
    ///   (수면 relaunch만 off-gassing 반영; 수중 재부팅 후보는 raw 복원 후 onDiveResume이
    ///    tick1s 갭 보상으로 수심 로딩 — v1.2 2026-06 audit V1)
    private func restorePersistedDiveState() {
        // ── 1. Deco Violation 락아웃 정리 ──
        // v5 r (2026-05-29): 24h 하드 락아웃 정책 제거(경고로 전환) → 잔류 락아웃 무조건 해제.
        //   이전 버전/테스트에서 설정된 락아웃이 남아 다이빙을 막지 않도록 launch 시 클리어.
        if decoViolationUntilTimestamp > 0 {
            decoViolationUntilTimestamp = 0
            decoViolationRemainingSeconds = 0
            addLog("✅ Deco Violation lockout cleared (정책 변경: 경고 전용)")
        }

        // ── 2. NoFly 복원 ──
        if noFlyUntilTimestamp > 0 {
            let noFlyDate = Date(timeIntervalSince1970: noFlyUntilTimestamp)
            if noFlyDate > Date() {
                noFlyUntil = noFlyDate
                noFlyRemainingSeconds = max(0, Int(noFlyDate.timeIntervalSinceNow))
                addLog("✈️ No-Fly restored: \(noFlyRemainingSeconds / 3600)h remaining")
            } else {
                // 만료됨
                noFlyUntilTimestamp = 0
                noFlyUntil = nil
                noFlyRemainingSeconds = 0
            }
        }

        // ── 2b. lastDiveEndTime 복원 — v1.2 (2026-06 실사용 점검) ──
        // 재부팅/다이브뷰 재진입(@StateObject vm 재생성) 시 lastDiveEndTime이 메모리에서 사라져
        //   (a) SURFACE/NO-FLY 화면 게이트(lastDiveEndTime != nil)가 영구 불통과 — 카운트다운은
        //       noFlyUntilTimestamp로 위에서 정상 복원되는데 전용 화면만 사라짐.
        //   (b) 반복 다이빙 위험 분석 siHours가 기본값 24h로 과소평가됨(비보수적).
        // NoFlyEngine이 다이브 종료마다 저장하는 NoFlyEngine_LastDiveEnd로 재수화.
        // 표시/위험분석 전용 — 감압 계산(조직 PN₂ 복원 경로)에는 영향 없음.
        // 미래 타임스탬프(시계 변경)는 보수적으로 무시, 48h 초과는 복원 불필요(게이트 자동 숨김 범위 밖).
        if lastDiveEndTime == nil {
            let lastEndTs = UserDefaults.standard.double(forKey: "NoFlyEngine_LastDiveEnd")
            if lastEndTs > 0 {
                let lastEnd = Date(timeIntervalSince1970: lastEndTs)
                let elapsed = Date().timeIntervalSince(lastEnd)
                if elapsed >= 0 && elapsed < 48 * 3600 {
                    lastDiveEndTime = lastEnd
                    surfaceIntervalSeconds = Int(elapsed)
                    addLog("🕒 Last dive end restored (\(Int(elapsed / 60))min ago)")
                }
            }
        }

        // ── 3. 조직 PN₂ 복원 (이전 다이빙 잔류 N₂ 보존) ──
        // v1.2 (2026-06 audit V1): 수중 재부팅 가드 — 직전 세션이 diving/surfacing으로 저장돼
        //   있으면(수중 재부팅 복구 후보) 재부팅 갭을 수면 off-gassing으로 크레딧하면 안 된다.
        //   실제로는 수중에서 on-gassing 중이었을 수 있음 → 조직을 저장값 그대로(raw) 복원하고,
        //   갭 로딩은 onDiveResume → tick1s 갭 보상(compensateGap)이 단일 경로로 수행한다.
        //   판정 규칙은 DiveSessionController.restoreFromPersistence의 stale 규칙(12h)을 미러링 —
        //   만에 하나 불일치해도 방향은 "off-gassing 미적용"(보수적) 쪽으로만 어긋난다.
        //   수면 재부팅으로 판명(completeRecovery surface/timeout)돼도 raw 유지: 갭 크레딧 없음(보수적).
        // v1.1.4 (2026-07, 델타 감사): 판정을 tissue-JSON 유효성 분기 '밖'으로 호이스트 — 스냅샷 재수화가
        //   조직 영속 유효성과 무관하게 실행되도록(첫 다이브 10초 내 크래시 등 조직 미영속 케이스에서도
        //   복구 로그의 tank/GF/mode 보호 유지).
        let savedSessionState = UserDefaults.standard.string(forKey: "diveSession.state") ?? "idle"
        let savedSessionStart = UserDefaults.standard.double(forKey: "diveSession.startTime")
        let mayResumeUnderwaterDive = (savedSessionState == "diving" || savedSessionState == "surfacing")
            && savedSessionStart > 0
            && (Date().timeIntervalSince1970 - savedSessionStart) <= 12 * 3600

        if mayResumeUnderwaterDive {
            // v1.1.7 (감사 P1): 감압-이력 래치 재수화 — 다이브 중 프로세스 종료 후 복구 finalize가
            //   감압 다이브를 무감압으로 과소 청구(no-fly 24h→12/18h, log.decoRequired=false)하지 않도록,
            //   세션이 복구 후보일 때 영속 래치를 vm에 되살린다(수중 재개·수면 finalize 양쪽 공통).
            if UserDefaults.standard.bool(forKey: "diveSession.decoWasRequired") {
                vm.decoWasRequiredThisDive = true
                addLog("♻️ Deco-history latch restored (recovery candidate)")
            }
            // 수심 상실 래치도 되살린다 — 수중 재부팅 뒤에 NDL·TTS가 다시 초록 유효 값으로 그려지지 않게.
            if DiveSessionStore.decoReadingsInvalid {
                vm.decoReadingsInvalidThisDive = true
                addLog("♻️ Depth-loss latch restored (NDL/TTS stay --)")
            }
            // v2.0.1 (감사 P1): 요약 DECO 래치도 함께 되살린다. 크래시 뒤 finalize가 '의무를 진 채
            //   수면에 도달했다'는 사실을 잊으면, 감압을 생략한 다이브가 다시 초록 'OK'로 요약된다.
            if DiveSessionStore.surfacedWithDecoObligation {
                vm.surfacedWithDecoObligation = true
                addLog("♻️ Surfaced-with-deco-obligation latch restored (recovery candidate)")
            }
            // v1.1.4 (2026-07, 리뷰 P2 후속 → 델타 감사로 호이스트): 시작 스냅샷 재수화 — 복구 다이브의
            //   로그(탱크/GF/모드)가 WC replay로 덮였을 수 있는 '현재 설정'이 아니라 시작 시점 값을 쓰게.
            let snapDefaults = UserDefaults.standard
            if let tcData = snapDefaults.data(forKey: "diveStartSnapshot.tankConfig"),
               let tc = try? JSONDecoder().decode(TankConfig.self, from: tcData) {
                vm.diveTankConfigSnapshot = tc
            }
            let snapGfLow = snapDefaults.double(forKey: "diveStartSnapshot.gfLow")
            let snapGfHigh = snapDefaults.double(forKey: "diveStartSnapshot.gfHigh")
            if snapGfLow > 0 { vm.diveGfLowSnapshot = snapGfLow }
            if snapGfHigh > 0 { vm.diveGfHighSnapshot = snapGfHigh }
            if let dmRaw = snapDefaults.string(forKey: "diveStartSnapshot.diveMode"),
               let dm = DiveMode(rawValue: dmRaw) {
                vm.diveModeSnapshot = dm
            }
            // 2.2 (lane timezone): 시작 시간대도 되살린다 — 없으면(2.2 이전 빌드에서 시작한 다이브) 저장 경로가 추정으로 적는다.
            if let zone = DiveSessionStore.diveStartTimeZone {
                vm.diveTimeZoneSnapshot = zone
            }
            addLog("📸 Dive-start snapshot rehydrated for recovery log (tank/GF/mode)")
        }

        if !tissuesPN2JSON.isEmpty,
           let data = tissuesPN2JSON.data(using: .utf8),
           let savedTissues = try? JSONDecoder().decode([Double].self, from: data),
           savedTissues.count == 16 {

            // 저장 시점부터 현재까지 off-gassing 시뮬레이션
            let savedTimestamp = UserDefaults.standard.double(forKey: "tissuesPN2SavedAt")
            let elapsed = savedTimestamp > 0 ? Date().timeIntervalSince1970 - savedTimestamp : 0

            // v1.1.7 (2026-09 특성화): 분기 판정을 TissueRestorePolicy(순수, TissueRestorePolicyTests가 고정)로
            //   위임. 배출 산식과 상수(1.01325 / 0.0627 / 0.7808)는 그대로다 — '어떤 처리를 할지'만 밖으로 뺐다.
            //   이 판정이 틀리면 조용히 위험하다: 크레딧 과다 → 다음 다이빙 NDL 과대,
            //   수중 재부팅에 크레딧 → 비행금지 과소 청구. 둘 다 비보수 방향이라 테스트로 고정한다.
            switch TissueRestorePolicy.decide(mayResumeUnderwaterDive: mayResumeUnderwaterDive,
                                              elapsedSeconds: elapsed) {
            case .useSavedRaw(let reason):
                tissuesPN2 = savedTissues
                switch reason {
                case .possibleUnderwaterReboot:
                    addLog("🫁 Tissues restored RAW — possible underwater reboot (no surface off-gas credit)")
                case .untrustedElapsed:
                    addLog("🫁 Tissues restored (raw, no off-gassing)")
                }

            case .applySurfaceOffGassing(let elapsedMin):
                // 표면 off-gassing: 각 조직이 대기 PN₂ 방향으로 감쇠
                // v1.2 (2026-06 점검9 재확인): off-gassing 기준도 해수면 1.01325 고정 유지 — 의도된 보수 설계(배치8).
                //   고도(저기압)에선 실제 inspired PN₂가 더 낮아 실제 배출이 더 빠름 → 1.01325 사용은 배출
                //   크레딧을 과소평가(잔류 N₂ 과대 = 보수) — pAtm 연결 금지.
                let pAtm = 1.01325
                let fN2Surface = 0.7808
                let waterVapor = 0.0627
                let inspiredPN2 = (pAtm - waterVapor) * fN2Surface  // ≈ 0.7405
                let ln2 = 0.693147

                var restoredTissues = [Double]()
                for i in 0..<16 {
                    let halfTime = ZHL16C_N2.halfTimes[i]
                    let k = ln2 / halfTime
                    let offGassed = inspiredPN2 + (savedTissues[i] - inspiredPN2) * exp(-k * elapsedMin)
                    restoredTissues.append(offGassed)
                }
                tissuesPN2 = restoredTissues
                addLog("🫁 Tissues restored (\(String(format: "%.0f", elapsedMin))min off-gassing applied)")

            case .surfaceEquilibrium:
                hydrateTissuesAtSurface()
                addLog("🫁 Tissues: 48h+ elapsed → surface equilibrium")
            }
        } else {
            // 저장된 조직 없음 → 표면 평형
            hydrateTissuesAtSurface()
        }

        // v1.1.7 (2026-09 감사 P1): GF-Low 앵커 복원 — 수중 재부팅 후보일 때만.
        //   표면에서 재개한 경우(off-gassing 크레딧을 받은 경우)는 그 다이빙이 이미 끝났거나
        //   의무가 달라졌으므로 앵커를 이월하지 않는다(0 → 다음 감압 에피소드가 새로 래치).
        if mayResumeUnderwaterDive {
            let savedAnchor = UserDefaults.standard.double(forKey: "diveSession.gfAnchorDepthM")
            if savedAnchor > 0 {
                vm.gfAnchorDepthM = savedAnchor
                addLog("⚓️ GF anchor restored: \(String(format: "%.0f", savedAnchor))m (underwater resume)")
            }
        } else {
            vm.gfAnchorDepthM = 0
        }

        lastDepth = depth
    }

    /// 조직/NoFly 상태를 UserDefaults에 저장 (다이빙 종료/앱 백그라운드 시 호출)
    /// 진단 CSV 수집 활성 여부 — DEBUG 빌드는 항상 켜지고, Release(TestFlight/App Store)에서는 히든
    /// 개발자모드가 해제된 경우에만 켜진다. 개발자모드 플래그("developerModeUnlocked")는 iPhone에서
    /// applicationContext로 워치에 동기화된다. 정상 사용자는 수집이 꺼져 다이브 중 불필요한 10Hz I/O가 없다.
    private var isDiagnosticLoggingEnabled: Bool {
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.bool(forKey: "developerModeUnlocked")
        #endif
    }

    // 진단 CSV를 닫고 아이폰으로 보낸다 — 스쿠버 다이브 끝과 프리다이브 세션 끝이 부른다(수면에서만).
    // 앞서 마감하지 못한 파일(수중 재부팅)은 stop() 앞에서 회수한다: stop() 뒤면 방금 닫은 파일이 고아로 잡혀 두 번 보내진다.
    // 입수 시점에는 회수하지 않는다 — 파일 복사와 무선 깨우기가 물에 들어가는 그 초에 걸린다.
    // stop()은 이번에 닫은 파일만 돌려준다(수집이 꺼져 있었으면 nil이라 보내지 않는다).
    private func finishDiagnosticCapture() {
        if isDiagnosticLoggingEnabled {
            for orphanPath in DiveDebugLogger.shared.orphanedLogPaths() {
                WatchConnectivityManager.shared.sendDebugCSV(filePath: orphanPath)
            }
        }
        if let csvPath = DiveDebugLogger.shared.stop() {
            WatchConnectivityManager.shared.sendDebugCSV(filePath: csvPath)
        }
        // 수심 경로 진단 스냅샷은 개발자 모드와 무관하게 세션마다 저장하고 아이폰에 보낸다(피드백 첨부의 'Watch' 블록).
        sensorManager.publishDepthDiagnostics(reason: "session_end")
    }

    private func persistDiveState() {
        // noFlyUntil → 타임스탬프로 저장
        // v1.1.7 (2차 감사): vm.noFlyUntil이 nil인데 '아직 미래'인 영속 값이 있으면 0으로 지우지 않는다 —
        //   다른 경로(크래시 세션 stale 등록 등)가 방금 등록한 잔여 비행금지를 메모리 상태가 소거하던 문제.
        //   만료(과거) 값만 0으로 정리한다(비행금지는 절대 짧아지지 않음 = 보수).
        if let noFly = noFlyUntil {
            noFlyUntilTimestamp = noFly.timeIntervalSince1970
        } else if noFlyUntilTimestamp > 0,
                  Date(timeIntervalSince1970: noFlyUntilTimestamp) > Date() {
            // 미래 값 보존 — 다음 onAppear/adoptPersistedNoFlyIfLater가 vm에 채택한다.
        } else {
            noFlyUntilTimestamp = 0
        }

        // tissuesPN2 → JSON으로 저장
        // v1.2 (2026-06 audit V1): 수중 재부팅 복구 판정 대기 중에는 저장 금지 — 이때 조직은
        //   크래시 시점 raw 그대로(동결)인데 savedAt만 now로 갱신되면, 이후 onDiveResume의
        //   갭 시작점(tissuesPN2SavedAt)이 당겨져 재부팅 갭 로딩이 누락된다(비보수적 방향).
        // v1.1.4 (2026-07, 실사용 감사 HIGH): 센서 상실 hold 중에도 동일하게 저장 금지 — hold도 조직이
        //   동결된 상태(isDiving=false, 로딩 중단)인데, 손목 내림→백그라운드 전환이 persistDiveState를
        //   불러 savedAt만 now로 전진하면 이후 재개(retryRecoveryFromHold→onDiveResume)의 갭 N2 로딩이
        //   통째로 지워진다(no-fly/deco 과소보고). 조직은 인다이브 10초 주기 영속으로 이미 안전.
        if !sessionController.pendingUnderwaterRecovery,
           !sessionController.sensorLostHoldActive,
           let data = try? JSONEncoder().encode(tissuesPN2),
           let json = String(data: data, encoding: .utf8) {
            tissuesPN2JSON = json
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "tissuesPN2SavedAt")
            // v1.1.7 (2026-09 감사 P1): GF-Low 앵커도 조직과 함께 영속. 복구 시 앵커가 없으면
            //   현재 천장에서 다시 래치되는데, 그 값은 원래 첫 정지보다 얕아 t=depth/anchor가 커지고
            //   GF가 gfLow 쪽으로 붙어 천장이 더 깊어진다(보수 방향이라 위험하진 않으나, 복구 전후로
            //   같은 다이빙의 감압 스케줄이 달라진다). 앵커를 함께 저장해 연속성을 지킨다.
            UserDefaults.standard.set(vm.gfAnchorDepthM, forKey: "diveSession.gfAnchorDepthM")
        }

        // v2.0.1 (감사 3라운드 F057/F079): 로그 누적값(평균 수심 샘플·추정 가스) 스냅샷.
        //   다이브 중 10 s 주기로 조직과 함께 남겨, 수중 재부팅·센서 상실 hold 뒤 복구 finalize가
        //   avgDepth 0.0 / avgSAC 0.0 / 수면압 기준 endBar를 저장하지 않게 한다. 복구 대기·hold 중에는
        //   vm이 새로 만들어져 0이므로 덮어쓰지 않는다(위 조직 게이트와 같은 이유). 판정은 순수 함수로 고정.
        let accumulatorDiveStart = UserDefaults.standard.double(forKey: "diveSession.startTime")
        switch ScubaLogAccumulatorsPersistence.decide(
            isDiving: isDiving,
            pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery,
            sensorLostHoldActive: sessionController.sensorLostHoldActive,
            diveStartEpoch: accumulatorDiveStart,
            sessionStateIsIdle: (UserDefaults.standard.string(forKey: "diveSession.state") ?? "idle") == "idle"
        ) {
        case .write:
            DiveSessionStore.scubaLogAccumulators = ScubaLogAccumulators(
                diveStartEpoch: accumulatorDiveStart,
                gasUsedLiters: vm.estimatedGasUsedLiters,
                gasIntegratedSeconds: vm.lastGasDiveSeconds,
                depthSampleSum: depthSampleSum,
                depthSampleCount: depthSampleCount,
                // v2.2 (lane B): 산소 노출도 같은 스냅샷에 — 복구 finalize·수중 재개가 CNS/OTU를 지어내지 않고 잇는다.
                o2StartCNSPercent: vm.oxygenExposure?.startCNSPercent,
                o2CNSPercent: vm.oxygenExposure?.cnsPercent,
                o2OTU: vm.oxygenExposure?.otu,
                o2IntegratedSeconds: vm.oxygenExposure == nil ? nil : vm.lastO2ExposureDiveSeconds,
                o2ResidualKnown: vm.oxygenExposure?.residualKnown,             // v2.2 (cns 레인)
                o2ModelRangeExceeded: vm.oxygenExposure?.exceededModelRange
            )
        case .clear:
            DiveSessionStore.scubaLogAccumulators = nil
        case .keep:
            break
        }
    }

    private func hydrateTissuesAtSurface() {
        // 조직을 대기 평형으로 초기화 — 수면에서는 대기 중 N₂를 호흡
        // v1.2 (2026-06 점검9 재확인): 해수면 1.01325 고정 유지 — 고도에서 과대 초기화(보수). 변경 금지(배치8).
        let pAtm = 1.01325  // bar (표준 대기압)
        let waterVapor = 0.0627
        let fN2Surface = 0.7808  // 대기 N₂ 비율
        let inspiredPN2 = (pAtm - waterVapor) * fN2Surface  // ≈ 0.7405 bar
        tissuesPN2 = Array(repeating: inspiredPN2, count: 16)
        lastDepth = depth
    }

    // ln2 moved to DecoEngine actor
}

// MARK: - Shapes


// MARK: - Extended Runtime Session Delegate


extension Notification.Name {
    static let ExtendedRuntimeSessionExpiring = Notification.Name("ExtendedRuntimeSessionExpiring")
}

// MARK: - Dive Location Manager (GPS 위치 추적)

#endif // os(watchOS)
