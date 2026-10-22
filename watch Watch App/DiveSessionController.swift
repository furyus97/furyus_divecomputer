//
//  DiveSessionController.swift
//  DiveComputer
//
//  워터락/워크아웃 세션 실행자 (Executor)
//
//  v2.0: 상태 판단 로직 제거 → DiveStateEngine으로 이관
//  이 파일은 오직 실행만 담당:
//    - enableWaterLock() / clearWaterLockFlag()
//    - executeWaterlockCommand() — DiveStateEngine 명령 수행
//    - (v1.1.4에서 dead code였던 Action Button 3s force-end 기계 제거 — 종료는 DiveMainView가 담당)
//    - restoreFromPersistence() / completeRecovery() — 앱 재실행 복구
//    - validateWaterLockConsistency() — foreground 전환 검증
//

import Foundation
import WatchKit
import Combine

@MainActor
final class DiveSessionController: ObservableObject {
    enum SessionMode {
        case scuba
        /// v1.2: 프리다이브 세션 — 스쿠버 DiveStateEngine을 구동하지 않아 phase가 .idle로 남음.
        /// phase 기반 워터락 정리/복구 로직(validateWaterLockConsistency 등)이 이 모드를 건너뛰어야 함.
        case freedive
    }

    // MARK: - Published State

    @Published private(set) var isWaterLockActive: Bool = false
    @Published private(set) var workoutStartupFailed: Bool = false

    /// 수중 재부팅 복구 대기 중 여부
    @Published private(set) var pendingUnderwaterRecovery: Bool = false
    var sessionMode: SessionMode = .scuba

    // MARK: - Configuration

    // v4.0.9: 10s → 15s 완화. HK watchdog 재시작 간격(약 10s)에 너무 가까워 경계값 실패 가능성.
    private let recoveryTimeoutSeconds: Double = 15.0

    // MARK: - Internal State

    private var recoveryStartTime: Date? = nil
    private(set) var recoveredDiveStartTime: Date? = nil
    /// enableWaterLock() 직후 시스템 속성이 갱신되기 전 false를 읽어 잠금 플래그를 지우지 않기 위한 짧은 유예.
    private var waterLockRequestedAt: Date? = nil
    /// v5 r (2026-05-29): 재부팅 직전 저장 수심 — 복구 종료 시 다이브 로그 maxDepth 추정용.
    /// ⚠️ v1.1.6 주의: saveCurrentDepth가 '새 최대'일 때만 저장하므로 이 값은 실제로 이번 다이브의 **최대 수심**이다
    ///   ('마지막/현재 수심' 아님). 따라서 checkRecoveryTimeout의 `>= diveEntryDepth` hold 게이트는 실질적으로 항상
    ///   참(진짜 다이브는 언젠가 진입수심 도달)이라 보수적으로 항상 HOLD로 귀결된다(안전 방향, 의도된 동작).
    private(set) var recoveredLastDepth: Double = 0

    // MARK: - UserDefaults Persistence Keys

    private let stateKey = "diveSession.state"
    private let waterLockKey = "diveSession.waterLockActive"
    private let startTimeKey = "diveSession.startTime"
    private let lastDepthKey = "diveSession.lastDepth"

    // MARK: - Callbacks

    /// 다이빙 시작 시 호출 — isDiving = true + 초기화
    var onDiveStart: (() -> Void)?

    /// 수중 재부팅 후 다이빙 재개 시 호출
    var onDiveResume: ((_ elapsedSeconds: Int) -> Void)?

    /// 다이빙 종료 시 호출
    var onDiveEnd: (() -> Void)?

    /// v1.1.4 (2026-07, 안전 리뷰): 수중 재부팅 복구가 15초 내 센서를 못 받았고 '재부팅 전 수심이 깊었을 때'
    ///   (=수중 추정) 호출. 다이브를 종료·워터락 해제하지 않고 'NO SENSOR' hold 화면을 띄운다(수중에서 라이브
    ///   컴퓨터/워터락을 잃지 않게 — 사용자 결정 "수중 추정 시 종료 보류"). 로그는 여기서 저장하지 않는다 —
    ///   조직압(tissuesPN2)은 이미 10초 주기로 영속돼 있고, 완성 로그는 종료(finalizeSensorLostHold→endDive)
    ///   한 곳에서만 저장·전송한다(hold 진입 저장은 미완성·중복 로그를 유발했던 버그였음).
    var onRecoverySubmergedHold: (() -> Void)?

    /// v1.1.4: 센서 상실 hold 활성 여부 — DiveMainView가 이 플래그로 'NO SENSOR — 백업·상승' 오버레이 + 반복 햅틱 구동.
    @Published private(set) var sensorLostHoldActive: Bool = false

    /// v2.0.1 (감사 3라운드 · 오너 결정 #2): hold 오버레이를 **접었는가** — 경고 상태가 아니라 화면 상태다.
    ///   오버레이의 유일한 출구가 탭이라 워터락 중에는 나침반·시간 같은 계기를 볼 방법이 없었다(UI 막다른 길).
    ///   액션 버튼이 이 값만 뒤집는다. hold 자체·10초 햅틱·SENSOR LOST 표시는 그대로 유지된다.
    ///   hold가 **어떤 경로로든** 새로 시작되거나 끝나면 false로 돌아간다(진입·재무장·수동 종료·프리다이브 잔재
    ///   정리 네 지점) — 다음 hold가 접힌 채 시작되면 '백업으로 상승' 지시를 한 번도 못 보게 된다.
    @Published private(set) var sensorLostHoldOverlayCollapsed: Bool = false
    /// v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): 이번 hold에 **진입한 시각**. CM 증거가 하나도 없을 때
    ///   N₂ 보상 구간 상한(hold 시작 + sensorLostHoldNoEvidenceMaxSec)의 기준점이다.
    ///   **일부러 어디서도 지우지 않는다** — 읽는 곳은 hold가 살아 있을 때(finalizeSensorLostHold)뿐이고,
    ///   진입(단 한 곳)이 매번 다시 찍는다. 해제 지점에서 지우면 이 라운드가 없앤 '값을 읽기 전에 지운다'는
    ///   순서 함정을 그대로 되살린다(retryRecoveryFromHold도 hold를 내리지만 재진입이 다시 찍는다).
    ///   @Published가 아니다 — 화면에 그려지지 않는다.
    private(set) var sensorLostHoldStartedAt: Date? = nil

    /// 액션 버튼: hold 중이면 오버레이를 접거나 편다. hold가 아니면 아무것도 하지 않는다.
    /// - Returns: 호출 뒤의 접힘 상태.
    @discardableResult
    func toggleSensorLostHoldOverlay() -> Bool {
        guard sensorLostHoldActive else { return false }
        sensorLostHoldOverlayCollapsed.toggle()
        log(sensorLostHoldOverlayCollapsed ? "🔽 Sensor-lost overlay collapsed (hold continues)"
                                           : "🔼 Sensor-lost overlay restored")
        return sensorLostHoldOverlayCollapsed
    }

    /// 로그 콜백
    var onLog: ((_ message: String) -> Void)?

    // MARK: - Dependencies

    weak var sensorManager: DiveSensorManager?
    weak var stateEngine: DiveStateEngine?

    // MARK: - Init

    init() {}

    // MARK: - Waterlock Command Execution

    /// DiveStateEngine의 WaterlockCommand를 실행
    func executeWaterlockCommand(_ command: WaterlockCommand) {
        switch command {
        case .none:
            break
        case .enable:
            enableWaterLock()
        case .disable:
            clearWaterLockFlag()
        }
    }

    // MARK: - Water Lock / Workout Control

    func enableWaterLock() {
        guard let sensor = sensorManager else {
            log("❌ sensorManager nil — cannot enable water lock")
            return
        }

        if sensor.debugModeActive {
            // 디버그: 실제 워크아웃/워터락 없이 플래그만 설정
            log("🏊 Debug mode — waterlock simulated (no workout)")
        } else {
            workoutStartupFailed = false
            sensor.startDiveWorkout { [weak self] success in
                guard let self else { return }
                self.workoutStartupFailed = !success
                self.log(success
                    ? "✅ Dive workout collection active"
                    : "🚨 Dive workout unavailable after retries — deep-depth fallback not ready")
            }
            WKInterfaceDevice.current().enableWaterLock()
            waterLockRequestedAt = Date()
            log("🏊 Dive Workout requested + 🔒 Water Lock")
        }

        isWaterLockActive = true
    }

    /// v1.2: 프리다이브 — 워크아웃만 시작(HR/수심 데이터·앱 유지), 시스템 워터락(터치 차단)은 걸지 않음.
    ///   수면 대기 중 화면 탭(세션 종료)이 가능해야 하므로 워터락은 실제 입수 시 engageWaterLockOnly로 무장.
    func startFreediveWorkout() {
        guard let sensor = sensorManager else {
            log("❌ sensorManager nil — cannot start freedive workout")
            return
        }
        guard !sensor.debugModeActive else {
            log("🏊 Debug mode — freedive workout simulated (no workout)")
            return
        }
        workoutStartupFailed = false
        sensor.startDiveWorkout { [weak self] success in
            guard let self else { return }
            self.workoutStartupFailed = !success
            self.log(success
                ? "✅ Freedive workout collection active"
                : "🚨 Freedive workout unavailable after retries")
        }
        // DepthFilter 다이빙 모드 ON — surface-snap 억제 + 0m 보호. 짧고 빠른 프리다이브 수심 기록 신뢰도 확보.
        sensor.setDiveActive(true)
        log("🏊 Freedive workout requested (no water lock)")
    }

    /// v1.2: 시스템 워터락만 재무장(워크아웃 재시작 없음) — 수심 프리다이브의 매-잠수 재무장용.
    ///   enableWaterLock()은 startDiveWorkout을 동반해 잠수마다 워크아웃이 중복 생성되므로 분리.
    /// v2.0 (리뷰 — Water Lock 조건 불확실): 플래그를 낙관적으로 켜지 않는다. Apple 문서상
    ///   enableWaterLock()은 활성 workout/location 세션이 없으면(예: HealthKit을 끈 STA/DYN)
    ///   시스템이 무시할 수 있다 — 그때 UI가 '잠금'을 주장하면 터치 STOP 버튼이 숨고 실제 터치는
    ///   살아있는 모순이 생긴다. 요청만 기록하고, 매초 synchronizeWaterLockState가 시스템 상태
    ///   (isWaterLockEnabled — 단일 권위)를 확인해 승인된 경우에만(≤1s 지연) 플래그를 켠다.
    ///   거절되면 플래그가 false로 남아 터치 정지 버튼이 그대로 노출된다(정직한 폴백).
    func engageWaterLockOnly() {
        guard let sensor = sensorManager else { return }
        guard !sensor.debugModeActive else {
            isWaterLockActive = true   // 디버그: 플래그만
            return
        }
        WKInterfaceDevice.current().enableWaterLock()
        waterLockRequestedAt = Date()
        #if targetEnvironment(simulator)
        isWaterLockActive = true   // 시뮬레이터: 시스템 Water Lock 부재 — UI 검증용 가상 플래그 유지
        #endif
        log("🔒 Water Lock requested (freedive dive) — awaiting system confirmation")
    }

    /// 실제 watchOS 워터락 상태를 내부 플래그와 동기화한다.
    /// Water Lock은 앱이 해제할 수 없고 사용자가 Digital Crown으로 해제할 때까지 유지되므로,
    /// `notSubmerged` 이벤트를 잠금 해제로 간주하면 안 된다. 실기기에서는 시스템 속성이 단일 권위다.
    func synchronizeWaterLockState(now: Date = Date()) {
        guard sensorManager?.debugModeActive != true else { return }
        #if targetEnvironment(simulator)
        // 시뮬레이터는 시스템 Water Lock을 제공하지 않는다. 디버그 플래그를 그대로 유지해 UI 검증에 사용한다.
        return
        #else
        let systemActive = WKInterfaceDevice.current().isWaterLockEnabled
        if systemActive {
            waterLockRequestedAt = nil
            if !isWaterLockActive {
                isWaterLockActive = true
                log("🔒 System Water Lock detected")
            }
            return
        }

        if let requestedAt = waterLockRequestedAt,
           now.timeIntervalSince(requestedAt) < 3.0 {
            return
        }

        waterLockRequestedAt = nil
        if isWaterLockActive {
            isWaterLockActive = false
            log("🔓 System Water Lock released by user")
        }
        #endif
    }

    /// 세션 종료 후에도 실기기의 시스템 Water Lock은 Crown 해제 전까지 남는다.
    /// 시뮬레이터의 가상 플래그만 정리하고, 실기기는 실제 시스템 상태를 보존한다.
    func reconcileWaterLockAfterSessionEnd() {
        waterLockRequestedAt = nil
        #if targetEnvironment(simulator)
        isWaterLockActive = false
        #else
        isWaterLockActive = WKInterfaceDevice.current().isWaterLockEnabled
        #endif
    }

    /// v1.1.7 (2026-09, 실기기 전 점검): 프리다이브 세션 안에 남은 **스쿠버 복구 잔재**를 정리한다.
    ///   프리다이브에서는 복구 해소 코드가 돌지 않으므로(모드 게이트), 이 플래그들이 켜진 채 남으면
    ///   호출부의 조직 적산이 세션 내내 동결된다. 스쿠버 세션이 아니라 이 상태 자체가 무의미하므로
    ///   플래그만 내린다 — 워크아웃/워터락은 프리다이브 세션이 소유하므로 건드리지 않는다.
    func clearScubaRecoveryStateForFreedive() {
        pendingUnderwaterRecovery = false
        sensorLostHoldActive = false
        sensorLostHoldOverlayCollapsed = false
        recoveryStartTime = nil
    }

    /// 워터락 플래그 해제 (워크아웃 종료는 포함하지 않음)
    /// 호출 시점:
    ///   - endDive() completion에서 stopDiveWorkout 완료 후
    ///   - executeWaterlockCommand(.disable) 경로
    /// 실제 워크아웃 종료는 DiveMainView.endDive()에서 sensorManager.stopDiveWorkout() 직접 호출
    func clearWaterLockFlag() {
        isWaterLockActive = false
        waterLockRequestedAt = nil
    }

    // MARK: - Manual Dive End (실제 종료 경로)
    //
    // v1.1.4 (2026-07, 안전 리뷰 P3): 예전엔 여기에 Action Button 3초 장누르기용 타이머 기반
    //   force-end 기계(beginForceEnd/cancelForceEnd/updateForceEndProgress/executeForceEnd +
    //   forceEndProgress/onForceEnd)가 있었으나 '호출자가 전무한 dead code'였다. 실제 다이브 종료는
    //   전부 DiveMainView가 담당한다:
    //     1) 수면 인식(WaterSubmersionDidEnd / 얕은 수심 지속) → 자동 endDive
    //     2) 다이브 화면 더블탭 → confirmEndDive → endDive
    //     3) 센서 상실 NO-SENSOR hold → Crown으로 워터락 해제 후 화면 탭 → finalizeSensorLostHold → endDive
    //   미배선 기계와 "Action Button 3초" 주석이 남아 있으면 미래 회귀/문구-동작 불일치를 부르므로 삭제했다.
    //   (Action Button은 앱 실행/Arm 용도로만 쓰이며, 종료 배선은 없다 — ForceDiveIntent.swift 참조.)

    // MARK: - App Relaunch Recovery (2단계)

    /// 세션 스테일 타임아웃 — 이보다 오래된 저장 상태는 무효로 간주
    /// v3.0: 앱 재설치/재부팅 시 이전 세션 상태가 남아있어 "furyus 시작합니다" 같은
    /// 이전 복구 화면이 나타나는 문제 방지
    /// 스쿠버 다이빙 최대 세션 길이(8시간) + 감압 여유(4시간) = 12시간
    private let sessionStaleTimeoutSec: TimeInterval = 12 * 3600

    /// Phase 1: 앱 시작 시 UserDefaults에서 이전 세션 상태 읽기
    /// v3.0: 세션 타임스탬프가 stale이면 무조건 클린 리셋
    ///
    /// - Parameter enteringFreedive: 이번 실행이 **프리다이브 모드로 진입**하는가.
    ///   true면 남아 있는 스쿠버 diving/surfacing 상태로 '수중 재부팅 복구'를 무장하지 않는다.
    ///   v1.1.7 (2026-09, 출시 감사 P1): 종전에는 모드와 무관하게 무장돼, 오전에 크래시한 스쿠버
    ///   세션 잔재가 오후의 프리다이브 세션 안에서 해소되면서 completeRecovery가
    ///   stopDiveWorkout()을 호출했다 — 방금 시작한 프리다이브 워크아웃이 죽어 수심이 CoreMotion
    ///   6 m 캡에 갇히고 HR·센서 수온이 수집되지 않으며, 가짜 스쿠버 로그가 저장되고
    ///   setDivingActive(false)로 프리다이브 tick까지 멈췄다.
    ///   스쿠버 세션 잔재가 있는데 지금 모드가 프리다이브라는 것은 사용자가 그 사이 모드를 바꿨다는
    ///   뜻이다(모드 변경은 다이브 중 차단된다) → 그 스쿠버 다이브는 이미 끝났다. 따라서 stale 분기와
    ///   같은 처리를 한다: 비행금지 이력에 보수적으로 등록한 뒤 정리한다(의무는 남기고 화면은 건드리지 않음).
    func restoreFromPersistence(enteringFreedive: Bool = false) {
        let savedState = UserDefaults.standard.string(forKey: stateKey) ?? "idle"
        let savedWaterLock = UserDefaults.standard.bool(forKey: waterLockKey)
        let savedStartTime = UserDefaults.standard.double(forKey: startTimeKey)
        let savedLastDepth = UserDefaults.standard.double(forKey: lastDepthKey)

        log("🔄 Restore Phase 1: state=\(savedState), waterLock=\(savedWaterLock), lastDepth=\(String(format: "%.1f", savedLastDepth))m")

        // v3.0: 스테일 상태 검사 — 12시간 초과된 저장 상태는 무효화
        // 이전 다이빙 크래시/재부팅 시나리오에서 영구 잔류하는 상태 정리
        let isStale: Bool = {
            guard savedStartTime > 0 else {
                // startTime 없는데 diving/surfacing 상태 저장됨 → 비정상 → stale 처리
                return (savedState == "diving" || savedState == "surfacing")
            }
            let age = Date().timeIntervalSince1970 - savedStartTime
            return age > sessionStaleTimeoutSec
        }()

        if isStale {
            log("🧹 Stale session state detected (startTime age > 12h) — full cleanup")
            // v1.1.7 (감사 P2): 크래시 세션을 조용히 소거하면 (a) 48h 내 다음 다이빙이 12h 단일 티어로
            //   과소 청구되고 (b) 감압 다이브의 잔여 24h no-fly가 사라진다 → 로그는 못 만들어도
            //   no-fly 이력·잔여 표시는 보수적으로 등록한 뒤 정리한다.
            if savedStartTime > 0 {
                NoFlyEngine.shared.registerUnfinalizedDive(
                    startTime: Date(timeIntervalSince1970: savedStartTime),
                    approxMaxDepth: savedLastDepth,
                    decoRequired: UserDefaults.standard.bool(forKey: "diveSession.decoWasRequired")
                )
            }
            cleanSessionPersistence()
            isWaterLockActive = false
            if savedWaterLock {
                sensorManager?.stopDiveWorkout()
            }
            return
        }

        if enteringFreedive, savedState == "diving" || savedState == "surfacing" {
            log("🌊 Freedive entry — scuba session residue finalized instead of recovered")
            if savedStartTime > 0 {
                NoFlyEngine.shared.registerUnfinalizedDive(
                    startTime: Date(timeIntervalSince1970: savedStartTime),
                    approxMaxDepth: savedLastDepth,
                    decoRequired: UserDefaults.standard.bool(forKey: "diveSession.decoWasRequired")
                )
            }
            // v2.2 (lane B 리뷰): 산소 장부도 이 다이브를 기록한다 — 스냅샷이 같은 다이브면 그 CNS·OTU, 아니면 '값 모르는 다이브'
            //   (잔류를 다이브 시작 값으로 붙잡는다). 세션 정리보다 먼저다(OxygenExposureUnfinalizedDive 주석).
            DiveSessionStore.oxygenExposureLedger = OxygenExposureUnfinalizedDive.ledger(
                DiveSessionStore.oxygenExposureLedger,
                snapshot: DiveSessionStore.scubaLogAccumulators,
                savedDiveStartEpoch: savedStartTime,
                now: Date())
            cleanSessionPersistence()
            isWaterLockActive = false
            if savedWaterLock { sensorManager?.stopDiveWorkout() }
            return
        }

        switch savedState {
        case "diving", "surfacing":
            // 이전에 다이빙 중이었음 — 수중 재부팅 가능성
            pendingUnderwaterRecovery = true
            recoveryStartTime = Date()
            recoveredDiveStartTime = savedStartTime > 0 ? Date(timeIntervalSince1970: savedStartTime) : nil
            recoveredLastDepth = savedLastDepth  // v5 r: 복구 종료 시 로그 maxDepth 추정용

            isWaterLockActive = savedWaterLock

            // v1.1.2 (2026-06 audit LIVE-002): 수중 재부팅 복구 시 HK 다이빙 워크아웃을 '먼저' 시작.
            //   6m 초과 수심은 HK underwaterDepth 샘플(=워크아웃 중에만 생성)에서만 온다. 기존엔 워크아웃이
            //   completeRecovery→enableWaterLock에서야 시작돼, 게이트(isDepthStabilized)가 깊은 수심 데이터를
            //   영영 못 받는 chicken-and-egg로 15s 타임아웃 후 수중에서 다이브가 강제 종료됐다(조기 종료=불변식 위반).
            //   복구 시작 시 워크아웃을 켜 수심이 흐르게 한다. HK 비활성이면 startDiveWorkout이 자체 가드로
            //   미시작(그 경우 6m 초과 자체가 불가). 수면 오탐이면 completeRecovery/타임아웃이 stopDiveWorkout으로 정리.
            sensorManager?.startDiveWorkout()
            sensorManager?.setDiveActive(true)

            // v4.0.1 (Apr 28): state engine phase도 직접 복원 → 카운트다운 끊김 방지
            // 이전: 항상 .idle로 시작 → 이전 surfacing 진행 상황 손실
            // 수정: .diving/.surfacing 복원, hasEverSubmerged=true (저장된 상태 자체가 입수 증명)
            let restoredPhase: DivePhaseV2 = (savedState == "diving") ? .diving : .surfacing
            stateEngine?.restorePhase(restoredPhase, hasEverSubmerged: true, surfacingSeconds: 0)

            log("⏳ Underwater recovery pending — waiting for depth sensor data (phase=\(savedState))")

        case "armed":
            isWaterLockActive = false
            sensorManager?.stopDiveWorkout()
            persistState("idle")

        default:
            isWaterLockActive = false
            if savedWaterLock {
                log("🔓 Stale waterLock found — cleaning up")
                sensorManager?.stopDiveWorkout()
            }
            persistState("idle")
        }
    }

    /// v3.0: 세션 persistence 완전 삭제 (stale 감지 시)
    private func cleanSessionPersistence() {
        UserDefaults.standard.removeObject(forKey: stateKey)
        UserDefaults.standard.removeObject(forKey: waterLockKey)
        UserDefaults.standard.removeObject(forKey: startTimeKey)
        UserDefaults.standard.removeObject(forKey: lastDepthKey)
        UserDefaults.standard.removeObject(forKey: "diveSession.decoWasRequired")   // v1.1.7 (감사): 래치 잔존 방지
        log("🧹 Session persistence cleared: \(stateKey), \(waterLockKey), \(startTimeKey), \(lastDepthKey)")
    }

    /// Phase 2: 센서 데이터 도착 후 수심 기반 최종 분기
    /// v5 r (2026-05-29): DiveMainView.tick1s()에서 pendingUnderwaterRecovery == true일 때 호출
    ///   (이전 주석은 dead-code인 DiveCoordinator.tick을 가리켰음 — 실제 미호출이었던 버그 수정).
    func completeRecovery(calcDepth: Double) {
        guard pendingUnderwaterRecovery else { return }
        pendingUnderwaterRecovery = false
        recoveryStartTime = nil

        let recoveryDepth = DiveThresholds.diveEntryDepth
        // v1.1.4 (2026-07, 안전 리뷰 P3): checkRecoveryTimeout의 hold 게이트(recoveredLastDepth >= diveEntryDepth)와
        //   경계 부등호를 통일한다. 예전 `>`는 정확히 1.2m에서 timeout=수중(hold)·recovery=수면(종료)로 판단이
        //   갈렸다. `>=`로 맞춰, 임계 정확값도 '수중 재개'(보수: 수중 다이브를 조기종료하지 않음)로 처리.
        if calcDepth >= recoveryDepth {
            // 수중 재부팅 확인 — 다이빙 세션 재개
            log("🚨 UNDERWATER REBOOT DETECTED (depth=\(String(format: "%.1f", calcDepth))m) — resuming dive")

            // v1.1.2 (2026-06 audit LIVE-002): 워크아웃은 복구 시작(restoreState)에서 이미 켜졌으므로
            //   enableWaterLock()(startDiveWorkout 동반 → 기존 세션 stop&restart로 수심 흐름이 끊김) 대신
            //   워터락만 무장한다. 워크아웃 중복 시작/재시작 방지.
            engageWaterLockOnly()
            persistState("diving")

            let elapsedSeconds: Int
            if let startTime = recoveredDiveStartTime {
                elapsedSeconds = max(0, Int(Date().timeIntervalSince(startTime)))
                log("🕐 Dive time recovered: \(elapsedSeconds)s since \(startTime)")
            } else {
                elapsedSeconds = 0
                log("⚠️ No saved start time — starting from 0")
            }

            onDiveResume?(elapsedSeconds)
        } else {
            // 수면 재부팅 — 정상 정리
            log("✅ Surface reboot confirmed (depth=\(String(format: "%.1f", calcDepth))m) — cleaning up")

            isWaterLockActive = false
            sensorManager?.stopDiveWorkout()
            // v1.1.4 (2026-07, 델타 감사): 조기 persistState("idle") 제거 — 로그 저장 '전'에 idle을 박으면
            //   onDiveEnd→endDive의 비동기 finalize(저장) 전 크래시 시 복구 후보가 사라져 로그가 유실된다.
            //   idle 영속은 저장 후 finalizeSessionPersistence(save-before-idle 불변식)가 단일 권위.

            onDiveEnd?()
        }

        recoveredDiveStartTime = nil
        recoveredLastDepth = 0
    }

    /// 복구 타임아웃 체크
    /// - Parameter outOfWaterEvidence: v2.0.1 — CM이 복구 창 안에서 '물 밖'을 능동 보고했는가
    ///   (DiveSensorManager.cmReportsOutOfWater). 참이면 수중 추정 hold 대신 수면 종료로 간다.
    func checkRecoveryTimeout(outOfWaterEvidence: Bool = false) {
        guard pendingUnderwaterRecovery,
              let startTime = recoveryStartTime else { return }

        let elapsed = Date().timeIntervalSince(startTime)
        if elapsed >= recoveryTimeoutSeconds {
            log("⚠️ Recovery timeout (\(String(format: "%.0f", elapsed))s) — sensor data unavailable")

            // v1.1.4 (2026-07, 안전 리뷰 + 사용자 결정 "수중 추정 시 종료 보류"): 재부팅 전 마지막 수심이
            //   입수 임계(1.2m) 이상이면 '수중 추정'이다(수면 출수였다면 저장 상태가 diving/surfacing이 아니라
            //   idle이었을 것 → 여기까지 안 옴). 이 경우 다이브 종료·워터락 해제를 '하지 않고', 로그만 백그라운드
            //   보존한 뒤 'NO SENSOR — 백업·상승' hold 화면을 띄운다. 워터락을 수중에서 자동 해제해 라이브
            //   컴퓨터를 잃는 비보수 경로를 막는다. 다이버는 출수(수면 자동 인식) 또는 Crown으로 워터락 해제 후
            //   화면 탭으로 수동 종료한다(DiveMainView.finalizeSensorLostHold — 'Action Button 3초'는 미배선이라 폐기).
            // v2.0.1 (감사 P1): **물 밖 증거가 있으면 수중 추정이 아니다.** 종전에는 영속된 마지막 수심만 봐서,
            //   다이브 중 앱이 죽고 다이버가 백업 컴퓨터로 다이브를 마친 뒤 배 위에서 앱을 다시 켜면 — 가장
            //   흔한 재실행 — 항상 'NO DEPTH SENSOR — 백업으로 상승' hold로 끝났다(물 밖에서는 수심 샘플이
            //   오지 않으니 복구 게이트가 영영 열리지 않는다). CM이 '물 밖'을 능동 보고할 때만 증거로 쓴다 —
            //   침묵(증거 없음)이면 오너 결정 '수중 추정 시 종료 보류'가 그대로 적용된다.
            let presumedSubmerged = recoveredLastDepth >= DiveThresholds.diveEntryDepth && !outOfWaterEvidence
            if outOfWaterEvidence && recoveredLastDepth >= DiveThresholds.diveEntryDepth {
                log("🌤 Recovery: CM reports out of water (last \(String(format: "%.1f", recoveredLastDepth))m) — finalizing instead of HOLD")
            }
            if presumedSubmerged && !sensorLostHoldActive {
                sensorLostHoldActive = true
                sensorLostHoldOverlayCollapsed = false   // v2.0.1: 새 hold는 항상 펼친 채로 시작
                sensorLostHoldStartedAt = Date()   // v2.0.2: 증거 없는 hold의 N₂ 보상 상한 기준점
                pendingUnderwaterRecovery = false   // 타임아웃 루프 중단(hold 플래그가 화면 구동)
                recoveryStartTime = nil
                // 워크아웃은 유지(수온/심박이라도) — 여기선 종료하지 않는다. 워터락도 유지(해제 금지).
                log("🛑 Recovery: sensor lost while presumed submerged (last \(String(format: "%.1f", recoveredLastDepth))m) — HOLD (no auto-end / no water-lock release)")
                onRecoverySubmergedHold?()   // hold 오버레이만 (로그 저장 없음 — 종료 시 1회 완성본; endDive 아님)
                // recoveredLastDepth는 hold 표시/후속 수동 종료 seeding에 필요하므로 여기서 지우지 않는다.
                return
            }

            // INFO-3 방어(안전 리뷰): hold가 활성인 채로 이 near-surface 종료 분기에 도달하면 절대 안 된다.
            //   현재는 hold 진입 시 pendingUnderwaterRecovery=false라 함수 상단 guard에서 조기반환되어 도달 불가하나,
            //   두 플래그의 상호배타성이 미래 편집으로 깨져도 '수중 추정' 다이브를 자동종료하지 않도록 명시 방어한다.
            guard !sensorLostHoldActive else {
                log("⚠️ checkRecoveryTimeout reached near-surface finalize while hold active — refusing to auto-end (defensive)")
                return
            }

            // 수면 근처 추정(<1.2m) — 기존대로 종료.
            pendingUnderwaterRecovery = false
            recoveryStartTime = nil
            // v1.1.4 (델타 감사): 조기 persistState("idle") 제거 — completeRecovery 수면 분기와 동일 사유
            //   (save-before-idle: idle 영속은 저장 후 finalizeSessionPersistence가 단일 권위).

            // v1.1.2 (2026-06 audit LIVE-002): 복구 시작 시 부트스트랩한 워크아웃을 확실히 종료한다.
            sensorManager?.stopDiveWorkout()

            // v5 r (2026-05-29): onDiveEnd가 진행 중이던 세션을 finalize(로그/NoFly/락아웃/워터락해제)하도록
            //   recovered* 값을 onDiveEnd 호출 이후에 정리.
            log("⏱️ Recovery gave up (near-surface) — finalizing interrupted dive")
            onDiveEnd?()
            recoveredDiveStartTime = nil
            recoveredLastDepth = 0
        }
    }

    /// v1.1.4 (2026-07, 안전 리뷰 WARNING-2): 센서 상실 hold 중 센서가 되살아나면 복구를 재무장한다.
    ///   hold 진입 시 pendingUnderwaterRecovery=false로 껐기 때문에, 유효 센서가 돌아와도 completeRecovery가
    ///   호출되지 않아 조직(N2) 로딩이 hold 내내 동결 → 최종 no-fly/deco가 과소보고될 위험이 있었다
    ///   (수중 재부팅 + 15초 센서 갭 후 센서 복귀 + 계속 잠수하는 엣지). 여기서 hold를 풀고 복구를 재무장하면,
    ///   같은 틱의 복구 게이트가 completeRecovery를 수행한다: 여전히 수중이면 onDiveResume(갭 조직로딩 포함)로
    ///   라이브 컴퓨터를 재개(보수), 수면이면 정상 종료. recoveredDiveStartTime/recoveredLastDepth는 hold 동안
    ///   보존돼 있으므로 재개 seeding에 그대로 쓰인다.
    /// - Returns: 재무장 수행 여부(호출측 로깅/테스트용).
    @discardableResult
    func retryRecoveryFromHold() -> Bool {
        guard sensorLostHoldActive else { return false }
        sensorLostHoldActive = false
        sensorLostHoldOverlayCollapsed = false
        pendingUnderwaterRecovery = true
        recoveryStartTime = Date()
        // v1.1.4 (2026-07, 안전 리뷰 재검증): hold 동안 DiveStateEngine.tick은 계속 돌아 내부 phase가
        //   idle/postDive로 드리프트한다(뷰 게이트는 반응만 억제, 엔진 phase는 내부 전이로 변함). 재무장 후
        //   같은 틱의 completeRecovery(수중)는 isDiving만 세우고 엔진 phase는 복원하지 않아, 몇 초 뒤 FSM이
        //   유기적으로 idle→diving 재진입→executeWaterlockCommand(.enable)→startDiveWorkout()로 라이브 HK
        //   워크아웃을 stop/restart(깊이흐름 끊김)했다. 정상 복구 경로가 restoreFromPersistence에서 하는 것과
        //   동일하게, 재개 시점(calcDepth>=1.2m=수중)에 맞춰 엔진 phase를 .diving으로 미리 복원해 재진입 전이를
        //   없앤다(스푸리어스 종료 없음: 이미 .diving이면 깊은 수심에서 surface 전이 미발생). stateEngine nil이면 no-op.
        stateEngine?.restorePhase(.diving, hasEverSubmerged: true, surfacingSeconds: 0)
        log("🔁 Sensor returned during NO-SENSOR hold — re-arming recovery (engine phase→diving; completeRecovery will resume or finalize)")
        return true
    }

    #if DEBUG
    /// 테스트 전용 seam: 복구 시작 시각을 타임아웃 경과 이후로 밀어, 15초를 실제로 기다리지 않고
    ///   checkRecoveryTimeout()의 분기(수중 추정 hold vs 근수면 종료)를 즉시 검증한다. 프로덕션 경로 불변.
    func _testForceRecoveryElapsed() {
        recoveryStartTime = Date(timeIntervalSinceNow: -(recoveryTimeoutSeconds + 1))
    }
    #endif

    /// v1.1.4 (2026-07): 센서 상실 hold 해제 — 수동 종료(Crown 해제 후 화면 탭) 또는 센서 복구 시 호출.
    func clearSensorLostHold() {
        guard sensorLostHoldActive else { return }
        sensorLostHoldActive = false
        sensorLostHoldOverlayCollapsed = false
        recoveredDiveStartTime = nil
        recoveredLastDepth = 0
        log("✅ Sensor-lost hold cleared")
    }

    // MARK: - Background→Foreground 일관성 검증

    /// v2.4: 수면에서 해제 후 자동 재잠금 금지
    /// auto-enable 제거 — 워터락은 DiveStateEngine 전이 순간에만 enable
    func validateWaterLockConsistency() {
        guard !pendingUnderwaterRecovery else { return }
        // v1.2: 프리다이브 세션은 스쿠버 DiveStateEngine을 구동하지 않아 phase가 .idle로 남는다.
        //   phase 기반 강제 정리를 적용하면 진행 중인 프리다이브 워크아웃/워터락을 잘못 종료한다.
        guard sessionMode == .scuba else { return }
        guard let engine = stateEngine else { return }

        let enginePhase = engine.phase

        // 워터락 ON인데 diving/surfacing 아님 → 강제 정리
        // v2.0.1 (감사 P1, 실기기 전용): Ready(.armed)는 **정상 잠김 상태**다. enterReadyMode가 시스템 워터락을 켜고
        //   매초 synchronizeWaterLockState가 이 플래그를 세우므로, 종전에는 Ready 중 손목을 올릴 때마다(포그라운드)
        //   여기서 '불일치'로 보고 stopDiveWorkout()을 불러 수심 파이프라인을 리셋했다 — Ready 자동 시작의
        //   수심 지속 카운트가 다시 0부터 시작했다. 호출부도 isReadyMode를 건너뛴다(방어 2선).
        if isWaterLockActive && enginePhase != .diving && enginePhase != .surfacing && enginePhase != .armed {
            log("⚠️ WaterLock inconsistency: active=true but phase=\(enginePhase.rawValue) — forcing cleanup")
            isWaterLockActive = false
            sensorManager?.stopDiveWorkout()
            persistState("idle")
        }

        // v2.4: auto-enable 제거 — 수면에서 해제한 워터락을 자동 재잠금하지 않음
        // 워터락은 오직 DiveStateEngine의 diving 전이 순간에만 활성화됨
        // (이전: !isWaterLockActive && diving/surfacing → re-enable → 수면 재잠금 문제 발생)
    }

    // MARK: - State Change Notification (DiveCoordinator에서 호출)

    /// DiveStateEngine 전이 시 persistence 업데이트
    func handlePhaseTransition(from: DivePhaseV2, to: DivePhaseV2) {
        // v2.0 (2026-09, 전체 감사): **.postDive는 영속하지 않는다.**
        //
        // finalizeSessionPersistence의 계약(아래 주석)이 "반드시 로그 저장/전송 후에 호출 —
        // 저장 '전' 크래시면 state=diving 유지가 옳다"인데, 이 함수가 그걸 깨고 있었다:
        // FSM이 (surfacing → postDive)를 내면 여기서 즉시 "postDive"를 쓰는 반면, 실제 로그 저장
        // (saveDiveLogLocally / sendDiveLogToiPhone)과 비행금지 계산(NoFlyEngine.calculateNoFly)은
        // endDive 안의 **비동기** finalize(HK stopDiveWorkout 콜백 또는 10초 폴백)에서야 실행된다.
        //
        // 그런데 "postDive"는 저장소 어디에서도 **읽지 않는** 상태다:
        //   · restoreFromPersistence의 switch는 "diving"/"surfacing"만 복구 후보로 잡고
        //     "postDive"는 default로 떨어져 persistState("idle")만 한다 — registerUnfinalizedDive도 없다.
        //   · WatchRootView.hasRecoverableDiveSession도 "diving"/"surfacing"만 인정하므로
        //     DiveMainView가 마운트조차 되지 않는다.
        // 즉 그 창에서 프로세스가 죽으면(다이브 종료 시점은 배터리 5% CRITICAL이 이미 떠 있기 쉽다)
        // 그 다이브의 로그·아이폰 전송본·감압 다이브의 24h 비행금지가 **어떤 경로로도 복원되지 않는다**.
        // 창은 짧지 않다 — 코드 자신이 HK 콜백을 못 믿어 10초 폴백을 둔 구간이고,
        // surfacing 센서유실 fast-path는 출수 ~30초 뒤, 종료 확인창이 아직 열려 있을 때 발화한다.
        // (v2.0.1 오너 결정 2026-09-13 자동 종료: 당시의 .waterExit 출수 확인창은 삭제됐다 — 출수는 이제
        //  ScubaSurfaceEndPolicy의 (A) 워터락 해제 / (B) 물 밖 2분이 끝내며, 그 종료도 같은 endDive → 비동기
        //  finalize를 거치므로 이 가드의 이유는 그대로다.)
        //
        // 이전 상태("surfacing"/"diving")를 그대로 두면 재실행이 복구 경로를 타 로그를 보존한다.
        // 저장이 끝나면 finalizeSessionPersistence()가 "idle"로 마감하므로 잔존하지 않는다.
        // (같은 위험을 센서유실 hold 경우에 한해 DiveMainView가 이미 막고 있었다 — 그 가드의 일반화다.)
        if to != .postDive {
            persistState(to.rawValue)
        }

        // v1.2 (2026-06 판정): 시작시각은 '진짜 첫 입수 시작'(idle/armed → diving)에서만 1회 기록.
        // tick() 출력으로 handlePhaseTransition을 거치는 .diving 재진입 두 경로 —
        //   (1) surfacing→diving 재하강(엔진 L479), (2) postDive→diving 반복다이브(엔진 L591/614) —
        // 에서는 덮어쓰지 않아 더 이른(=세션 최초) 시작시각이 남는다 → 크래시 복구 시 다이빙을
        // 더 길게 계산(보수: 절대 짧게/과소보고 안 됨). 조직/감압 갭 로딩은 startTimeKey가 아니라
        // tissuesPN2SavedAt으로 별도 경계되므로 deco 계산에는 영향 없음.
        // v1.2 (2026-06 정밀): forceEnterDiving 수동 시작(Action Button)도 이제 호출 직후 DiveMainView가
        //   handlePhaseTransition(from:.armed, to:.diving)을 명시 호출 → 이 경로로 state/startTime 영속.
        //   (.armed→.diving이므로 아래 startTime 1회 기록 분기 정상 통과. debug 패널 fast-entry는 제외.)
        if to == .diving && (from == .idle || from == .armed) {
            // 수심 저장용 타임스탬프 시작
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: startTimeKey)
            // v1.1.5 (2026-07, 외부 리뷰): 진입 직후 ~3-4초(센서 안정화 전, saveCurrentDepth 미호출 창)에
            //   크래시하면 lastDepthKey=0이라 15s 복구 타임아웃이 '근수면'으로 오판해 수중 자동 종료+워터락
            //   해제할 수 있었다. idle/armed→diving 진입은 diveEntryDepth(1.2m) 초과를 전제하므로 그 하한을
            //   시드로 즉시 영속 — 크래시 창에서도 presumedSubmerged 게이트(>=1.2m)를 통과해 보수적 HOLD로
            //   귀결된다. 이후 실측 최대수심이 정상적으로 덮어쓴다(saveCurrentDepth).
            UserDefaults.standard.set(DiveThresholds.diveEntryDepth, forKey: lastDepthKey)
        }
    }

    /// v1.1.5 (2026-07, 외부 리뷰 P1): 다이브 시작 시 세션 영속 불변식 보장 —
    ///   state="diving" + startTime>0 + lastDepth 시드 + waterLock 플래그 최신값.
    ///   커버하는 두 케이스: (a) pending finalize flush가 직전에 state=idle로 덮고 키를 지운 경우(재확정),
    ///   (b) finalize가 '이미 완료'된 뒤 8초 화면 유지 창에서 postDive→diving 재잠수 —
    ///       handlePhaseTransition의 startTime 기록 분기(from==.idle||.armed)가 스킵돼 state="diving"인데
    ///       startTime=0이 되고, 이후 크래시 시 restoreFromPersistence의 stale 판정(startTime 없음 → 무효)이
    ///       복구 후보를 통째로 폐기하던 갭.
    ///   기존 유효 startTime(더 이른 시작)은 보존(보수 — '세션 최초 시작시각' 원칙과 정합).
    ///   호출 시점: performDiveStartInitialization의 flush 직후(워터락 플래그 확정 이후) — 단일 초크포인트.
    func ensureActiveSessionPersistence() {
        persistState("diving")
        if UserDefaults.standard.double(forKey: startTimeKey) <= 0 {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: startTimeKey)
            UserDefaults.standard.set(DiveThresholds.diveEntryDepth, forKey: lastDepthKey)
            log("🛟 Session persistence re-asserted (missing startTime — post-finalize re-dive)")
        }
    }

    /// 현재 수심 저장 (앱 크래시 시 복구용)
    func saveCurrentDepth(_ depth: Double) {
        if let engine = stateEngine,
           engine.phase == .diving || engine.phase == .surfacing {
            UserDefaults.standard.set(depth, forKey: lastDepthKey)
        }
    }

    // MARK: - Persistence

    private func persistState(_ stateValue: String) {
        UserDefaults.standard.set(stateValue, forKey: stateKey)
        UserDefaults.standard.set(isWaterLockActive, forKey: waterLockKey)
    }

    /// v1.1.4 (2026-07, 리뷰 P2): 다이브 finalize(로그 저장 '이후') 시 세션 persistence를 명시적으로 idle로.
    ///   수동 종료(더블탭 확인)·sensor-lost hold 종료는 엔진 내부 forceEnd 전이라 handlePhaseTransition
    ///   (영속 갱신)을 거치지 않아 diveSession.state가 diving으로 잔존 → 재실행 시 WatchRootView가
    ///   '복구 가능한 다이브'로 오인해 DiveMainView를 재마운트하고, 복구창 가드가 idle 설정 수신을
    ///   pending으로 밀었다. 반드시 로그 저장/전송 후에 호출 — 저장 '전' 크래시면 state=diving 유지가
    ///   옳다(복구 경로가 다이브를 finalize해 로그를 보존).
    func finalizeSessionPersistence() {
        persistState("idle")
        UserDefaults.standard.removeObject(forKey: startTimeKey)
        UserDefaults.standard.removeObject(forKey: lastDepthKey)
        log("🧹 Session persistence finalized to idle (post-save)")
    }


    // MARK: - Logging

    private func log(_ message: String) {
        onLog?(message)
        diveLog("[SessionCtrl] \(message)")
    }
}
