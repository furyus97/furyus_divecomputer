//
//  DiveRouteLocationManager.swift
//  watch Watch App
//
//  입수/출수 GPS single-fix 매니저
//  - Ready/다이빙 화면 진입 시 prepareEntry()로 사전 위치 업데이트 시작 (수면 fix 확보)
//  - onDiveStart 콜백에서 captureEntry()로 최근 fix를 entry로 확정
//  - onDiveEnd 콜백에서 captureExit(timeout:) 비동기로 출수 GPS 확보
//
//  배터리 영향:
//    - 다이빙 중에는 location updates 정지 (수중에서 무의미 + 배터리 낭비)
//    - entry/exit 시점에만 일시적으로 활성
//

#if os(watchOS)
import Foundation
import CoreLocation

/// v2.0.1 (감사 3라운드 F106/F115): 확정한 입수·출수 fix의 수평 정확도를 좌표로 조회하는 작은 장부.
///   DiveCoordinate에는 정확도 필드가 없고(로그·CloudKit에 저장되는 모델이라 필드를 늘리지 않는다),
///   route finalize는 출수 캡처 30초 뒤에 돌기 때문에 '마지막 값' 한 칸이면 그 사이의 재하강이 덮어쓴다.
///   좌표로 찾으면 다른 경로에서 온 좌표(예: DiveLocationManager 폴백)는 nil이 돼 수용 상한을 가정하게 된다.
struct FixAccuracyLedger {
    private(set) var entries: [(coordinate: DiveCoordinate, accuracyM: Double)] = []
    let capacity: Int

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    mutating func record(_ coordinate: DiveCoordinate, accuracyM: Double) {
        guard accuracyM.isFinite, accuracyM > 0 else { return }
        entries.append((coordinate, accuracyM))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    func accuracy(of coordinate: DiveCoordinate?) -> Double? {
        guard let coordinate = coordinate else { return nil }
        return entries.last(where: { $0.coordinate == coordinate })?.accuracyM
    }
}

final class DiveRouteLocationManager: NSObject {

    static let shared = DiveRouteLocationManager()

    /// 받아들이는 fix의 수평 정확도 상한(m, 미만). 경로 추정기는 정확도를 모르는 fix에 이 값을 가정한다.
    static let maxAcceptedHorizontalAccuracyM: Double = 100

    private let locationManager = CLLocationManager()
    private var latestFix: CLLocation?
    /// v2.0.1 (감사 3라운드): fix의 **측정 시각**(CLLocation.timestamp). 종전에는 수신 시각 Date()라,
    ///   startUpdatingLocation 직후 CoreLocation이 먼저 건네는 캐시 위치(수 시간 전 숙소 위치 등)도 '방금 잡힌 fix'로
    ///   entryFixMaxAge를 통과해 입수점이 됐고, 그 거리가 통째로 '추정 조류' 잔차가 됐다.
    private var latestFixTimestamp: Date?

    /// 사전 fix 유효 기간 (수면 fix를 입수 시점 entry로 쓸 때) — 5분
    private let entryFixMaxAge: TimeInterval = 300

    /// 출수 fix 타임아웃 (수면 복귀 후 GPS 잡힐 때까지 최대 대기)
    private let exitFixTimeoutDefault: TimeInterval = 60

    /// 모드: idle / awaitingEntry / awaitingExit
    private enum Mode {
        case idle
        case awaitingEntry          // 다이빙 화면 진입~onDiveStart 사이 사전 fix 수집
        case awaitingExit           // 다이빙 종료 후 출수 GPS 1회 잡기
    }
    private var mode: Mode = .idle
    private var exitCompletion: ((DiveCoordinate?) -> Void)?
    private var exitTimeoutTimer: Timer?
    /// v2.0.1 (감사 3라운드 F096 보강): 출수 캡처를 시작한 시각 — 이보다 먼저 측정된 fix는 캐시(입수 전 위치)다.
    private var exitCaptureStartedAt: Date?

    /// 확정한 입수·출수 fix의 수평 정확도 (좌표로 조회)
    private var fixAccuracies = FixAccuracyLedger()

    /// v1.2 (2026-06 실사용 점검): 권한 미확정(.notDetermined)으로 entry prep이 보류된 상태
    /// — 프롬프트 허용 직후 locationManagerDidChangeAuthorization에서 재개하기 위한 플래그
    private var pendingEntryPrep = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.distanceFilter = 5
    }

    // MARK: - Pure decisions (테스트 가능)

    /// fix를 받아들일 수 있는가.
    /// - notBefore: 이 시각보다 먼저 측정된 fix는 거절한다(출수 캡처 — 캐시된 입수 전 위치 차단). nil이면 시각 조건 없음.
    /// v2.0.1 (감사 3라운드 F096 보강): 종전 .awaitingExit는 시각을 보지 않고 정확도만 통과하면 첫 위치로 즉시 완료했다.
    ///   다이브 중 새 fix가 없던 워치에 캐시된 입수 직전 위치가 먼저 오면 출수점 ≈ 입수점이 되고, 보정이 경로 전체를
    ///   입수점으로 끌어당겼다. 캐시를 거절하면 최악의 경우 출수 fix 없음(보정·조류 없음)으로 끝난다 — 오해가 없는 쪽이다.
    static func isUsableFix(horizontalAccuracy: Double, measuredAt: Date, notBefore: Date?) -> Bool {
        guard horizontalAccuracy > 0, horizontalAccuracy < maxAcceptedHorizontalAccuracyM else { return false }
        if let notBefore = notBefore, measuredAt < notBefore { return false }
        return true
    }

    /// 사전 fix를 입수 좌표로 쓸 수 있을 만큼 최근에 **측정**됐는가.
    static func isEntryFixFresh(measuredAt: Date, now: Date, maxAge: TimeInterval) -> Bool {
        now.timeIntervalSince(measuredAt) <= maxAge
    }

    // MARK: - Permission

    func requestAuthorizationIfNeeded() {
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            if !PromoCapture.isActive { locationManager.requestWhenInUseAuthorization() }
        }
    }

    var isAuthorized: Bool {
        let status = locationManager.authorizationStatus
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }

    /// 확정한 입수·출수 좌표의 수평 정확도(m). 이 매니저가 확정한 좌표가 아니면 nil.
    func horizontalAccuracy(of coordinate: DiveCoordinate?) -> Double? {
        fixAccuracies.accuracy(of: coordinate)
    }

    // MARK: - Entry (다이빙 시작 전)

    /// 다이빙 화면(Ready 모드) 진입 시 호출 — 수면에서 GPS fix 미리 수집
    func prepareEntry() {
        requestAuthorizationIfNeeded()
        guard isAuthorized else {
            // v1.2 (2026-06 실사용 점검): 최초 실행에서는 프롬프트 허용 직후 재개하도록 보류 표시
            // (이미 거부 확정된 상태면 보류하지 않음 — 거부 사용자는 iPhone 로그 상세 배너로 안내)
            pendingEntryPrep = (locationManager.authorizationStatus == .notDetermined)
            diveLog("⚠️ DiveRouteLocation: not authorized for entry prep")
            return
        }
        pendingEntryPrep = false
        guard mode != .awaitingExit else { return }  // 출수 대기 중에는 건드리지 않음
        // v1.1.2 (2026-06): 콜드 스타트(.idle)에서만 캐시 초기화.
        // 이미 .awaitingEntry면(Ready 화면 재진입 등) 확보해둔 수면 fix를 버리지 않고 유지하고
        // 업데이트만 (재)시작한다 — 재진입 시 좋은 entry GPS를 폐기하던 버그 수정.
        // (freshness는 captureEntry()의 entryFixMaxAge로 확정 시점에 검증되므로 안전)
        let coldStart = (mode == .idle)
        mode = .awaitingEntry
        if coldStart {
            latestFix = nil
            latestFixTimestamp = nil
        }
        if !PromoCapture.isActive { locationManager.startUpdatingLocation() }
        diveLog(coldStart ? "📍 DiveRouteLocation: entry prep started" : "📍 DiveRouteLocation: entry prep re-armed (fix kept)")
    }

    /// 다이빙 화면 떠날 때 / 다이빙 시작 직후 호출 — entry 단계 정지
    func stopEntryPrep() {
        pendingEntryPrep = false  // v1.2: 권한 허용 대기 중이던 재개 예약도 함께 취소 (다이빙 중 무의미한 GPS 방지)
        guard mode == .awaitingEntry else { return }
        mode = .idle
        locationManager.stopUpdatingLocation()
    }

    /// 다이빙 시작 시점에 entry 좌표 확정
    /// - 사전 fix가 있고 5분 이내에 측정됐으면 그 좌표 반환
    /// - 없으면 nil (사용자가 수중 진입이 너무 빨랐거나 GPS 안 잡힌 케이스)
    func captureEntry() -> DiveCoordinate? {
        defer { stopEntryPrep() }
        guard let fix = latestFix,
              let ts = latestFixTimestamp,
              DiveRouteLocationManager.isEntryFixFresh(measuredAt: ts, now: Date(), maxAge: entryFixMaxAge) else {
            diveLog("⚠️ DiveRouteLocation: no valid entry fix")
            return nil
        }
        let coord = DiveCoordinate(latitude: fix.coordinate.latitude,
                                    longitude: fix.coordinate.longitude)
        fixAccuracies.record(coord, accuracyM: fix.horizontalAccuracy)
        diveLog("📍 DiveRouteLocation: entry captured \(coord.latitude),\(coord.longitude)")
        return coord
    }

    // MARK: - Exit (출수 직후)

    /// 다이빙 종료 시점에 출수 좌표 확보 — 비동기, timeout 안에 첫 fix 또는 nil
    func captureExit(timeout: TimeInterval? = nil,
                     completion: @escaping (DiveCoordinate?) -> Void) {
        guard isAuthorized else {
            completion(nil)
            return
        }
        // 이전 captureExit가 진행 중이면 nil 결과로 종료시키고 새 caller 시작
        // (두 다이브 연속 종료 시 첫 completion 영구 유실 방지)
        if mode == .awaitingExit, let prev = exitCompletion {
            exitTimeoutTimer?.invalidate()
            exitTimeoutTimer = nil
            exitCompletion = nil
            prev(nil)
        }
        mode = .awaitingExit
        exitCompletion = completion
        exitCaptureStartedAt = Date()
        latestFix = nil  // 출수 fix는 새로 받기 (오래된 entry fix 사용 방지)
        if !PromoCapture.isActive { locationManager.startUpdatingLocation() }

        let t = timeout ?? exitFixTimeoutDefault
        exitTimeoutTimer?.invalidate()
        exitTimeoutTimer = Timer.scheduledTimer(withTimeInterval: t, repeats: false) { [weak self] _ in
            self?.completeExit(coordinate: nil, accuracyM: nil)
        }
        diveLog("📍 DiveRouteLocation: exit capture started (timeout \(Int(t))s)")
    }

    private func completeExit(coordinate: DiveCoordinate?, accuracyM: Double?) {
        exitTimeoutTimer?.invalidate()
        exitTimeoutTimer = nil
        locationManager.stopUpdatingLocation()
        mode = .idle
        exitCaptureStartedAt = nil
        let completion = exitCompletion
        exitCompletion = nil
        if let c = coordinate {
            // completion(route finalize)이 정확도를 조회하므로 호출 **전에** 기록한다.
            if let accuracyM = accuracyM { fixAccuracies.record(c, accuracyM: accuracyM) }
            diveLog("📍 DiveRouteLocation: exit captured \(c.latitude),\(c.longitude)")
        } else {
            diveLog("⚠️ DiveRouteLocation: exit timeout (no fix)")
        }
        completion?(coordinate)
    }
}

// MARK: - CLLocationManagerDelegate

extension DiveRouteLocationManager: CLLocationManagerDelegate {

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        // horizontalAccuracy가 너무 크면(부정확) 무시. 출수 대기 중에는 캡처 시작 전에 측정된 캐시 위치도 무시.
        guard DiveRouteLocationManager.isUsableFix(
            horizontalAccuracy: loc.horizontalAccuracy,
            measuredAt: loc.timestamp,
            notBefore: mode == .awaitingExit ? exitCaptureStartedAt : nil
        ) else { return }

        switch mode {
        case .awaitingEntry:
            // 가장 최근 fix 캐싱 (계속 갱신, 최신 정확한 fix로 누적)
            latestFix = loc
            latestFixTimestamp = loc.timestamp

        case .awaitingExit:
            // 첫 정확한 fix가 오면 즉시 종료
            let coord = DiveCoordinate(latitude: loc.coordinate.latitude,
                                        longitude: loc.coordinate.longitude)
            completeExit(coordinate: coord, accuracyM: loc.horizontalAccuracy)

        case .idle:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 단발 실패는 무시 (다음 update 기대)
        diveLog("⚠️ DiveRouteLocation: failed \(error.localizedDescription)")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // v1.2 (2026-06 실사용 점검): 기존 주석("startUpdatingLocation 이미 호출됨")은 거짓 —
        // prepareEntry()는 권한 미확정 시 startUpdatingLocation 전에 조기 리턴한다.
        // 최초 실행에서 프롬프트 허용 직후 보류된 entry prep을 여기서 재개한다.
        if pendingEntryPrep {
            if isAuthorized {
                pendingEntryPrep = false
                prepareEntry()
                diveLog("📍 DiveRouteLocation: entry prep resumed after authorization")
            } else if manager.authorizationStatus != .notDetermined {
                pendingEntryPrep = false  // 거부 확정 — 보류 해제
            }
        }
    }
}

#endif
