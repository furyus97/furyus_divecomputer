import Foundation
import CoreMotion

#if os(watchOS)
import WatchKit

/// Core Motion 수심 한계 상태를 앱 내부에 안정적으로 전달하는 플랫폼-독립 표현.
/// `approachingMaxDepth` 이상은 40m 제품 경보가 아니라, 현재 서명된
/// 클라이언트의 `maximumDepth` 소스가 더 이상 신뢰되지 않음을 나타낸다.
enum CMDepthLimitState: String, Equatable, Sendable {
    case unknown
    case notSubmerged
    case submergedShallow
    case submergedDeep
    case approachingMaxDepth
    case pastMaxDepth
    case sensorDepthError

    var requiresAlternateSource: Bool {
        switch self {
        case .approachingMaxDepth, .pastMaxDepth, .sensorDepthError:
            return true
        default:
            return false
        }
    }
}

/// 수심값과 해당 값의 측정 시각/권한 한계를 한 번에 전달한다.
/// 값이 `nil`이어도 `.sensorDepthError` 상태는 손실되지 않는다.
struct CMDepthMeasurementUpdate: Equatable, Sendable {
    let depthMeters: Double?
    let state: CMDepthLimitState
    let maximumDepthMeters: Double?
    let measuredAt: Date
    // 측정 압력(kPa) — 진단 기록 전용(cm_meas·진단 스냅샷). 수심 계산은 이 값을 읽지 않는다.
    let pressureKPa: Double?

    init(depthMeters: Double?, state: CMDepthLimitState, maximumDepthMeters: Double?, measuredAt: Date,
         pressureKPa: Double? = nil) {
        self.depthMeters = depthMeters
        self.state = state
        self.maximumDepthMeters = maximumDepthMeters
        self.measuredAt = measuredAt
        self.pressureKPa = pressureKPa
    }
}

// MARK: - Notification Name Constants (오타 방지 — 전역 상수)

public extension Notification.Name {
    // ── CM Water Submersion ──
    static let WaterSubmersionDidBegin = Notification.Name("WaterSubmersionDidBegin")
    static let WaterSubmersionDidEnd = Notification.Name("WaterSubmersionDidEnd")
    /// CM 수심 데이터 업데이트 (object: CMDepthMeasurementUpdate)
    static let CMDepthUpdate = Notification.Name("DiveCore.CMDepthUpdate")
    /// CM 수온 데이터 업데이트 (object: Double — °C)
    static let CMTemperatureUpdate = Notification.Name("DiveCore.CMTemperatureUpdate")
    /// v1.2 (2026-06 점검9): CM 수면 기압 업데이트 (object: Double — bar) — 고도 보정 pAtm 스냅샷 소스
    static let CMSurfacePressureUpdate = Notification.Name("DiveCore.CMSurfacePressureUpdate")
    /// CM 센서 에러 발생 (object: Error)
    static let CMSensorError = Notification.Name("DiveCore.CMSensorError")

    // ── Dive Control (Action Button / AppIntent) ──
    static let ForceDiveStart = Notification.Name("ForceDiveStart")
    // v1.1.4: .PauseDive/.ResumeDive 삭제 — Pause/ResumeDiveIntent가 죽은 채 거짓 성공을 반환하던
    //   문제로 인텐트를 제거하면서 옵저버 없는 이 이름들도 함께 삭제(ForceDiveIntent.swift 참조).

    // ── Watch ↔ iPhone Connectivity ──
    static let SettingsReceived = Notification.Name("SettingsReceived")
    static let TankConfigReceived = Notification.Name("TankConfigReceived")
    static let SyncLogsRequested = Notification.Name("SyncLogsRequested")
    static let DiveLogReceived = Notification.Name("DiveLogReceived")
    static let DiveSummaryReceived = Notification.Name("DiveSummaryReceived")
    /// v1.1.2 (2026-06): iPhone이 워치발 단건 삭제 신호를 수신했을 때 게시(워치에선 미사용, 상수 일치용)
    static let DiveLogDeletionReceived = Notification.Name("DiveLogDeletionReceived")
    static let RealtimeDataReceived = Notification.Name("RealtimeDataReceived")
    static let DiveStateChanged = Notification.Name("DiveStateChanged")
    static let DiveReportGenerated = Notification.Name("DiveReportGenerated")
    /// v5 r (2026-05-29): 다이브 화면(Ready 포함)에서 카드 메뉴로 복귀 요청 — Ready 취소/타임아웃 시 갇힘 방지
    static let ExitDiveView = Notification.Name("ExitDiveView")
    /// v2.0.1: 다이브·Ready·복구 창이 끝나 보류 작업(원격 소거)을 수행해도 되는 시점 — WatchSettingsManager가 유휴 드레인에서 게시.
    static let WatchBecameIdleForDeferredWork = Notification.Name("WatchBecameIdleForDeferredWork")
}

/// Manager that listens for water submersion events and broadcasts them via NotificationCenter.
/// On watchOS 10+, it uses Core Motion's CMWaterSubmersionManager (Apple Watch Ultra only).
/// On other devices, DiveMainView's depth-based auto-start logic handles dive detection.
final class WaterSubmersionManager {
    static let shared = WaterSubmersionManager()

    private var isStarted = false
    private var submersionManager: AnyObject? = nil
    private var submersionDelegate: AnyObject? = nil
    private var lastRestartAttemptAt: Date = .distantPast
    private var restartWindowStartedAt: Date = .distantPast
    private var restartAttemptsInWindow: Int = 0
    private let restartCooldown: TimeInterval = 8.0
    private let restartWindow: TimeInterval = 60.0
    private let maxRestartAttemptsPerWindow = 3

    private init() {}

    /// CM 모니터링 시작 (중복 호출 방지)
    /// v4.0.7 (May 11): isStarted를 실제 성공 후에만 true로 설정 — 회복성 강화
    /// 이전: isStarted = true 선행 → 시작 실패 시에도 true로 남아 재시도 차단
    /// 수정: startWaterSubmersionMonitoring()이 성공 여부 반환 → 성공 시에만 isStarted = true
    func start() {
        guard !isStarted else {
            diveLog("⚠️ WaterSubmersionManager: already started — skipping")
            return
        }

        if #available(watchOS 10.0, *) {
            let success = startWaterSubmersionMonitoring()
            isStarted = success
            if !success {
                diveLog("⚠️ WaterSubmersionManager: start failed — retry will be allowed")
            }
        } else {
            // watchOS 10 미만은 미지원 — isStarted는 false로 유지
            diveLog("⚠️ WaterSubmersionManager: requires watchOS 10+")
        }
    }

    /// v1.1.7 (감사): 현재 잠김 상태 재게시 — 런처 단계(PermissionPrimer)에서 CM이 먼저 시작되면
    ///   첫 .WaterSubmersionDidBegin이 옵저버 없는 시점에 소실될 수 있다(다이브뷰 마운트 시 start()는
    ///   isStarted 가드로 no-op → 재통지 없음). 다이브뷰가 옵저버 등록 직후 호출해, 이미 잠수 중이면
    ///   Begin을 1회 재게시한다(비잠수·미시작이면 no-op — 기존 dry-start 동작 불변).
    func republishCurrentState() {
        guard isStarted else { return }
        if #available(watchOS 10.0, *) {
            (submersionDelegate as? SubmersionDelegate)?.republishCurrentStateIfSubmerged()
        }
    }

    /// CM 모니터링 완전 중지 + 리소스 해제
    func stop() {
        guard isStarted else { return }
        isStarted = false
        submersionManager = nil
        submersionDelegate = nil
        diveLog("🛑 WaterSubmersionManager stopped")
    }

    /// 강제 재시작 (포그라운드 복귀, 세션 재설정 시)
    func restart() {
        stop()
        start()
    }

    @discardableResult
    func restartAfterSensorError(reason: String) -> Bool {
        guard isStarted else {
            diveLog("⚠️ WaterSubmersionManager restart skipped — manager not started")
            return false
        }

        // v1.2 (2026-06 실사용 점검): 동작 및 피트니스 권한 거부는 재시작으로 해결 불가 —
        //   무의미한 매니저 재생성 루프(60s 윈도우 리셋으로 3회/분 영구 반복) 차단.
        //   권한이 다시 허용되면 다음 앱 실행/포그라운드 restart() 경로에서 정상 복구됨.
        if #available(watchOS 10.0, *) {
            let authStatus = CMWaterSubmersionManager.authorizationStatus
            if authStatus == .denied || authStatus == .restricted {
                diveError("WaterSubmersionManager restart skipped — Motion & Fitness permission denied (\(reason))")
                return false
            }
        }

        let now = Date()
        if now.timeIntervalSince(restartWindowStartedAt) > restartWindow {
            restartWindowStartedAt = now
            restartAttemptsInWindow = 0
        }

        guard now.timeIntervalSince(lastRestartAttemptAt) >= restartCooldown else {
            diveLog("⚠️ WaterSubmersionManager restart throttled (\(reason))")
            return false
        }

        guard restartAttemptsInWindow < maxRestartAttemptsPerWindow else {
            diveError("WaterSubmersionManager restart suppressed — too many attempts (\(reason))")
            return false
        }

        lastRestartAttemptAt = now
        restartAttemptsInWindow += 1
        diveLog("🔄 WaterSubmersionManager restart after CM error [\(restartAttemptsInWindow)/\(maxRestartAttemptsPerWindow)]")
        restart()
        return true
    }
}

// MARK: - CMWaterSubmersionManager Integration (watchOS 10+, Apple Watch Ultra)

@available(watchOS 10.0, *)
private class SubmersionDelegate: NSObject, CMWaterSubmersionManagerDelegate {

    private var wasSubmerged = false

    /// v1.1.7 (감사): 옵저버 부재 시점에 소실된 Begin 재게시용 — 잠수 상태 래치가 참일 때만 1회 게시.
    func republishCurrentStateIfSubmerged() {
        guard wasSubmerged else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .WaterSubmersionDidBegin, object: nil)
            diveLog("💧 CMWaterSubmersionManager: current submerged state republished (late observer)")
        }
    }

    func manager(_ manager: CMWaterSubmersionManager, didUpdate event: CMWaterSubmersionEvent) {
        switch event.state {
        case .submerged:
            if !wasSubmerged {
                wasSubmerged = true
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .WaterSubmersionDidBegin, object: nil)
                    diveLog("💧 CMWaterSubmersionManager: Submerged")
                }
            }
        case .notSubmerged:
            if wasSubmerged {
                wasSubmerged = false
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .WaterSubmersionDidEnd, object: nil)
                    diveLog("💧 CMWaterSubmersionManager: Not submerged")
                }
            }
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    func manager(_ manager: CMWaterSubmersionManager, didUpdate measurement: CMWaterSubmersionMeasurement) {
        // v1.2 (2026-06 점검9): 수면 기압(bar) 퍼블리시 — 고도 다이빙 pAtm 스냅샷 소스.
        //   surfacePressure는 비옵셔널 Measurement<UnitPressure> → .converted(to: .bars)로 단위 안전 변환
        //   (이전 보류 사유였던 단위 불확실성 해소). sanity/클램프는 소비측(DiveMainView 시작 스냅샷) 담당.
        //   depth 블록보다 앞에 배치 — depth 비유한 guard return에 휩쓸리지 않도록 독립 게시.
        let surfacePressureBar = measurement.surfacePressure.converted(to: .bars).value
        if surfacePressureBar.isFinite {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .CMSurfacePressureUpdate, object: surfacePressureBar)
            }
        }
        let depthMeters: Double? = {
            guard let depth = measurement.depth else { return nil }
            let value = depth.converted(to: .meters).value
            return value.isFinite ? value : nil
        }()
        let maximumDepthMeters: Double? = {
            guard let maximumDepth = manager.maximumDepth else { return nil }
            let value = maximumDepth.converted(to: .meters).value
            return value.isFinite && value > 0 ? value : nil
        }()
        // 권한 한계 근처에서 수심과 압력이 함께 비는지를 기록하려고 싣는다. 수심 계산에는 쓰지 않는다.
        let pressureKPa: Double? = {
            guard let pressure = measurement.pressure else { return nil }
            let value = pressure.converted(to: .kilopascals).value
            return value.isFinite ? value : nil
        }()
        let depthState: CMDepthLimitState
        switch measurement.submersionState {
        case .notSubmerged:       depthState = .notSubmerged
        case .submergedShallow:   depthState = .submergedShallow
        case .submergedDeep:      depthState = .submergedDeep
        case .approachingMaxDepth: depthState = .approachingMaxDepth
        case .pastMaxDepth:       depthState = .pastMaxDepth
        case .sensorDepthError:   depthState = .sensorDepthError
        case .unknown:            depthState = .unknown
        @unknown default:         depthState = .unknown
        }

        let update = CMDepthMeasurementUpdate(
            depthMeters: depthMeters,
            state: depthState,
            maximumDepthMeters: maximumDepthMeters,
            measuredAt: measurement.date,
            pressureKPa: pressureKPa
        )
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .CMDepthUpdate, object: update)
        }
    }

    func manager(_ manager: CMWaterSubmersionManager, didUpdate temperature: CMWaterTemperature) {
        let tempCelsius = temperature.temperature.converted(to: .celsius).value
        guard tempCelsius.isFinite else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .CMTemperatureUpdate, object: tempCelsius)
        }
    }

    func manager(_ manager: CMWaterSubmersionManager, errorOccurred error: Error) {
        diveError("CMWaterSubmersionManager error: \(error.localizedDescription)")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .CMSensorError, object: error)
        }
    }
}

extension WaterSubmersionManager {
    /// v4.0.7: 시작 성공 여부 반환 (false 시 caller가 isStarted=false 유지하여 retry 가능)
    @available(watchOS 10.0, *)
    fileprivate func startWaterSubmersionMonitoring() -> Bool {
        guard CMWaterSubmersionManager.waterSubmersionAvailable else {
            diveLog("⚠️ Water submersion not available on this device (non-Ultra)")
            return false
        }

        let delegate = SubmersionDelegate()
        let manager = CMWaterSubmersionManager()
        manager.delegate = delegate

        self.submersionDelegate = delegate
        self.submersionManager = manager

        // v1.2 (2026-08 실사용 수심 경로): `maximumDepth`와 depthState는 배포 서명에
        //   실제로 허용된 CM 범위를 나타낸다. 40m 하드웨어 경보로 오인하지 않고,
        //   DiveSensorManager가 이 경계에서 CM 우선권을 내려놓고 HK로 핸드오프하는 신호로 사용한다.
        if let authorizedMaxDepth = manager.maximumDepth {
            let meters = authorizedMaxDepth.converted(to: .meters).value
            diveLog("ℹ️ CM authorized maximumDepth: \(String(format: "%.1f", meters))m (shallow entitlement)")
            // 2.2 (오너 결정 §15): 기기 능력 판정의 입력으로 보관만 한다. 표에 없는 모델에서 이 값을 40 m 증거로 쓰는 경로는
            //   실기기 확인 전까지 꺼져 있다(WatchDepthCapability.cmMaximumDepthEvidenceEnabled, 2.2 리뷰).
            if meters.isFinite, meters > 0 { WatchDepthCapability.observedCMMaximumDepthMeters = meters }
        }

        diveLog("✅ CMWaterSubmersionManager started (Apple Watch Ultra)")
        return true
    }
}
#endif
