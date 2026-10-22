//
//  CompassManager.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import Foundation
import CoreLocation
import Combine

/// 나침반 위치 권한 상태
enum CompassPermissionStatus {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unavailable
}

/// 나침반 방향 관리 클래스 — 부드러운 보간(SLERP) 적용
// v1.1.2 (2026-06): @MainActor 적용 — heading/headingAccuracy/permissionStatus(@Published)
//   + 30fps 보간 Timer가 모두 메인 런루프에서 갱신/무효화되도록 타입 차원에서 보장.
//   (소유자 DiveSensorManager도 @MainActor; start/stop·뷰 관찰 모두 메인.)
//   CL 델리게이트 콜백은 nonisolated로 분리하고 main hop은 Task { @MainActor }로 통일.
@MainActor
class CompassManager: NSObject, ObservableObject {

    // MARK: - Published Properties

    @Published var heading: Double = 0.0           // 보간된 현재 방향 (0-360°)
    @Published var headingAccuracy: Double = 0.0   // 정확도
    /// 지금 표시해도 되는 방위인가.
    ///
    /// v2.0 (2026-09, 전체 감사 2라운드): 종전에는 이 개념 자체가 없었다. headingAccuracy는 @Published로
    ///   저장만 되고 **어디서도 소비되지 않았고**, 화면은 isAvailable(= CLLocationManager.headingAvailable(),
    ///   하드웨어 유무일 뿐 권한이 아니다)만 보고 heading을 그대로 그렸다. 그래서
    ///     · 위치 권한 거부 → heading이 초기값 0.0에 머물러 "000° N"이 정밀 방위처럼 표시되고,
    ///     · CoreLocation이 headingAccuracy < 0으로 **무효**라고 표시한 값도 그대로 표시됐다
    ///       (자기 간섭·보정 필요 상태 — 물속에서 방위를 잡고 헤엄치는 다이버가 그 값을 믿는다).
    ///   이 저장소는 같은 원칙을 수심에 이미 적용하고 있다(신호가 끊기면 값을 적색 '스테일'로 표시).
    ///   CoreLocation 규약: headingAccuracy < 0 이면 그 방위는 무효다.
    @Published private(set) var isHeadingValid: Bool = false
    @Published var isAvailable: Bool = false       // 나침반 사용 가능 여부
    @Published var permissionStatus: CompassPermissionStatus = .notDetermined

    // MARK: - Private Properties

    private let locationManager = CLLocationManager()

    /// 부드러운 보간을 위한 프로퍼티
    private var targetHeading: Double = 0.0        // CLLocationManager에서 받은 목표 방향
    private var displayLink: Timer?                 // 60fps 보간 타이머
    private let smoothingFactor: Double = 0.15      // 보간 속도 (0.0~1.0, 낮을수록 부드러움)

    // MARK: - Initialization

    override init() {
        super.init()

        locationManager.delegate = self

        // 나침반 사용 가능 여부 확인
        isAvailable = CLLocationManager.headingAvailable()

        if isAvailable {
            diveLog("✅ Compass available")
        } else {
            diveLog("⚠️ Compass not available on this device")
            permissionStatus = .unavailable
        }

        // 초기 권한 상태 동기화
        updatePermissionStatus(from: locationManager.authorizationStatus)
    }

    deinit {
        // v1.1.2 (2026-06): @MainActor 클래스의 (nonisolated) deinit에서 @MainActor 메서드
        //   (stopDisplayLink)를 호출하면 main-actor-isolated-deinit 백디플로이 크래시 위험.
        //   정상 해제 경로는 stopUpdating() → stopDisplayLink()(메인 런루프)이며,
        //   여기서는 방어적으로 Timer 참조만 직접 무효화한다 (DiveSensorManager deinit과 동일 패턴).
        displayLink?.invalidate()
        displayLink = nil
    }

    // MARK: - Public Methods

    /// 나침반 시작
    func startUpdating() {
        guard isAvailable else {
            diveLog("⚠️ Cannot start compass - not available")
            permissionStatus = .unavailable
            return
        }

        // 위치 권한 요청 (나침반 heading에 필요)
        // 권한이 없으면 magneticHeading만 사용 가능하나, trueHeading을 위해 요청
        if PromoCapture.isActive { return }  // 📸 캡처: 위치 권한 시트 회피
        let status = locationManager.authorizationStatus
        updatePermissionStatus(from: status)

        switch status {
        case .notDetermined:
            diveLog("🧭 Compass permission: notDetermined — requesting")
            locationManager.requestWhenInUseAuthorization()
        case .denied:
            diveLog("⛔️ Compass permission: denied — trueHeading unavailable, using magneticHeading fallback")
        case .restricted:
            diveLog("⛔️ Compass permission: restricted — trueHeading unavailable, using magneticHeading fallback")
        case .authorizedWhenInUse, .authorizedAlways:
            diveLog("✅ Compass permission: authorized")
        @unknown default:
            diveLog("⚠️ Compass permission: unknown status")
        }

        // 헤딩 필터: 1도 이상 변화 시에만 업데이트 (노이즈 감소)
        locationManager.headingFilter = 1.0
        locationManager.startUpdatingHeading()
        startDisplayLink()
        diveLog("🧭 Compass started (smooth interpolation)")
    }

    // MARK: - Permission Helpers

    /// 권한 상태가 바뀐 직후의 방위 유효성 — 순수 함수.
    ///
    /// v2.0.1 (감사 3라운드 비평 · 나침반 레인): 종전에는 `.denied` 전이만 유효성을 즉시 내렸고
    ///   `.restricted` / `.notDetermined` / 하드웨어 미가용 전이는 **마지막 유효성을 그대로 남겼다**.
    ///   그런데 유효 판정(didUpdateHeading)은 `permissionStatus == .authorized`를 요구한다 — 즉
    ///   "유효 ⇒ 권한 있음" 불변식이 콜백 경로에서는 지켜지고 전이 경로에서만 깨졌다.
    ///   재현: authorized에서 정확도 5°짜리 콜백 → isHeadingValid = true → 권한이 restricted(스크린 타임·MDM)로
    ///   전이 → permissionStatus만 바뀌고 isHeadingValid는 true → 나침반 페이지가 마지막 방위를 흰 3자리
    ///   정밀 방위로 계속 그린다. headingFilter = 1.0이라 방향을 유지하는 다이버에게는 그 값을 바로잡을
    ///   '다음 콜백'이 오지 않을 수 있다.
    ///   규칙: 권한 전이는 유효성을 **올리지 않는다**(올리는 것은 실제 방위 콜백뿐). authorized가 아니면 내린다.
    nonisolated static func headingValidityAfterPermissionChange(wasValid: Bool,
                                                                  permission: CompassPermissionStatus) -> Bool {
        wasValid && permission == .authorized
    }

    private func updatePermissionStatus(from status: CLAuthorizationStatus) {
        // v2.0.1 (감사 3라운드 비평 · 나침반 레인): 어느 분기로 나가든(하드웨어 미가용 조기 리턴 포함)
        //   유효성을 새 권한에 맞춘다. 아래 `.denied` 분기의 v2.0 줄은 원래 계약의 앵커로 남겨 둔다 —
        //   이 defer가 그 계약을 restricted/notDetermined/unavailable 전이까지 넓힌 것이다.
        defer {
            let next = CompassManager.headingValidityAfterPermissionChange(wasValid: isHeadingValid,
                                                                           permission: permissionStatus)
            if next != isHeadingValid { isHeadingValid = next }
        }
        guard isAvailable else {
            permissionStatus = .unavailable
            return
        }
        switch status {
        case .notDetermined:
            permissionStatus = .notDetermined
        case .denied:
            permissionStatus = .denied
            isHeadingValid = false   // v2.0 (감사): 권한 상실 즉시 무효 — 마지막 방위가 살아 있는 값처럼 남지 않게
        case .restricted:
            permissionStatus = .restricted
        case .authorizedWhenInUse, .authorizedAlways:
            permissionStatus = .authorized
        @unknown default:
            permissionStatus = .notDetermined
        }
    }

    /// 나침반 중지
    func stopUpdating() {
        locationManager.stopUpdatingHeading()
        stopDisplayLink()
        diveLog("🧭 Compass stopped")
    }

    /// 방향을 문자열로 반환 (N, NE, E, SE, S, SW, W, NW)
    func headingString() -> String {
        let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let index = Int((heading + 22.5) / 45.0) % 8
        return directions[index]
    }

    /// 방향을 한글로 반환
    func headingKoreanString() -> String {
        let directions = ["북", "북동", "동", "남동", "남", "남서", "서", "북서"]
        let index = Int((heading + 22.5) / 45.0) % 8
        return directions[index]
    }

    // MARK: - Smooth Interpolation

    private func startDisplayLink() {
        stopDisplayLink()
        // 30fps 보간 타이머 (watchOS에서 부드러운 움직임)
        // v1.1.2 (2026-06): @MainActor 보장으로 scheduledTimer는 메인 런루프에 등록됨
        //   → invalidate()도 stopDisplayLink()(메인)에서 같은 런루프로 안전하게 수행.
        displayLink = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            // v1.1.2 (2026-06): 타이머는 @MainActor startDisplayLink가 메인 런루프에 등록 → 클로저도 메인에서 발화.
            //   클로저 타입 자체는 nonisolated이므로 @MainActor interpolateHeading 동기 호출엔 assumeIsolated로
            //   메인 격리를 단언(이미 메인이라 안전, Task hop 없이 30fps 동기 유지 + 컴파일 경고 제거).
            MainActor.assumeIsolated {
                self?.interpolateHeading()
            }
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// 현재 heading을 targetHeading으로 부드럽게 보간
    /// 각도가 원형이므로 최단 경로로 보간 (예: 350° → 10° = +20° 방향)
    private func interpolateHeading() {
        var delta = targetHeading - heading

        // 최단 경로 보간 (원형 각도)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }

        // 매우 작은 차이는 무시 (지터 방지)
        if abs(delta) < 0.3 {
            if heading != targetHeading {
                heading = targetHeading
            }
            return
        }

        // 부드러운 보간 적용
        var newHeading = heading + delta * smoothingFactor

        // 0-360 범위로 정규화
        if newHeading < 0 { newHeading += 360 }
        if newHeading >= 360 { newHeading -= 360 }

        heading = newHeading
    }
}

// MARK: - CLLocationManagerDelegate

extension CompassManager: CLLocationManagerDelegate {

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let trueHeading = newHeading.trueHeading
        let magneticHeading = newHeading.magneticHeading
        let accuracy = newHeading.headingAccuracy

        // v1.1.2 (2026-06): CL 콜백은 nonisolated → @MainActor 상태 갱신은 Task로 hop
        //   (DiveSensorManager의 Task { @MainActor [weak self] } 규약과 동일).
        Task { @MainActor [weak self] in
            guard let self else { return }
            if trueHeading >= 0 {
                self.targetHeading = trueHeading
            } else {
                self.targetHeading = magneticHeading
            }

            self.headingAccuracy = accuracy
            // CoreLocation: 음수 정확도 = 무효 방위. 권한도 함께 본다.
            // v2.0.1 (감사 3라운드 비평): 종전 주석은 "권한이 없으면 애초에 콜백이 오지 않는다"고 했지만
            //   startUpdating()은 denied/restricted에서도 startUpdatingHeading()을 부르고 magneticHeading
            //   폴백을 로그로 남긴다 — 권한 없이 콜백이 오는지는 실기기에서만 확정된다. 어느 쪽이든 이 판정은
            //   authorized를 요구하고, 권한 전이 쪽은 headingValidityAfterPermissionChange가 같은 계약을 지킨다.
            // ⚠️ 정확도는 **부호만** 본다(0 이상이면 45°든 유효). 임계값 도입은 오너 결정 사항이다 — 감사 보고 참조.
            self.isHeadingValid = accuracy >= 0 && self.permissionStatus == .authorized
        }
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        // v1.1.2 (2026-06): 다이브/Ready(armed) 진행 중에는 보정 HUD(figure-8) 표시 거부 —
        //   watchOS가 보정 오버레이를 띄우면 불가침 수중 화면을 가릴 수 있어, 단일 소스인
        //   WatchSettingsManager(isDivingActive/isReadyActive)로 게이트. 수면/나침반 사용 시에만 허용.
        //   .shared 싱글톤 직접 읽기 → 주입/클로저 없음(리테인 사이클 없음).
        if WatchSettingsManager.shared.isDivingActive || WatchSettingsManager.shared.isReadyActive {
            return false
        }
        return true
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        // v1.1.2 (2026-06): nonisolated 콜백 → @MainActor 상태 갱신은 Task로 hop
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updatePermissionStatus(from: status)
            switch self.permissionStatus {
            case .authorized:
                diveLog("✅ Compass authorization changed: authorized (trueHeading available)")
            case .denied:
                diveLog("⛔️ Compass authorization changed: denied — falling back to magneticHeading")
            case .restricted:
                diveLog("⛔️ Compass authorization changed: restricted — falling back to magneticHeading")
            case .notDetermined:
                diveLog("🧭 Compass authorization changed: notDetermined")
            case .unavailable:
                diveLog("⚠️ Compass authorization changed: unavailable")
            }
        }  // Task { @MainActor }
    }
}
