//
//  DiveLocationManager.swift
//  watch Watch App
//
//  입·출수 GPS 좌표 수집 (CLLocationManagerDelegate).
//
//  v1.1.7 (2026-09 구조 정리): DiveMainView.swift에서 분리. 위치 델리게이트는 화면이 아니라
//    독립 서비스이며, 뷰 파일에 있으면 생명주기(뷰 재생성 vs 매니저 수명)가 뒤섞여 보인다.
//    파일 이동일 뿐 동작은 불변.
//

import Foundation
import CoreLocation
import Combine

#if os(watchOS)

/// 다이빙 입수/출수 지점의 GPS 좌표를 기록하는 위치 매니저
class DiveLocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    private var isUpdating = false

    @Published var currentCoordinate: DiveCoordinate? = nil
    /// 마지막 fix가 실제로 측정된 시각. 좌표만으로는 '언제 잡힌 값인가'를 알 수 없다.
    ///
    /// v1.1.7 (2026-09, 출시 감사): stopUpdating() 뒤에도 currentCoordinate는 캐시로 남는데
    ///   나이를 알 수 없어, 화면을 벗어나지 않고 시작한 **두 번째 다이브가 직전 다이브의 입수
    ///   좌표를 자기 입수 좌표로 기록**했다. DiveRouteLocationManager는 같은 이유로 이미
    ///   fix 시각을 들고 entryFixMaxAge로 검사한다 — 이쪽도 같은 도구를 갖춘다.
    @Published private(set) var currentCoordinateTimestamp: Date? = nil
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined

    /// 지정한 최대 나이 안에 잡힌 fix만 돌려준다. 오래됐으면 nil — 옛 좌표를 지금 좌표로 쓰지 않는다.
    func freshCoordinate(maxAge: TimeInterval) -> DiveCoordinate? {
        guard let coordinate = currentCoordinate,
              let stamp = currentCoordinateTimestamp,
              Date().timeIntervalSince(stamp) <= maxAge else { return nil }
        return coordinate
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        if !PromoCapture.isActive { locationManager.requestWhenInUseAuthorization() }
    }

    /// GPS 위치 업데이트 시작 (다이빙 시작 시 호출)
    func startUpdating() {
        guard !isUpdating else { return }
        isUpdating = true
        if !PromoCapture.isActive { locationManager.startUpdatingLocation() }
        diveLog("📍 GPS location updates started")
    }

    /// GPS 위치 업데이트 중지 (다이빙 종료 후 호출 — 배터리 절약)
    func stopUpdating() {
        guard isUpdating else { return }
        isUpdating = false
        locationManager.stopUpdatingLocation()
        diveLog("📍 GPS location updates stopped")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        // v1.1.2 (2026-06): 정확도 게이트 추가 — 저정확도(부정확) fix가 입수/출수 좌표로 저장되는 것 방지.
        //   DiveRouteLocationManager.didUpdateLocations와 동일 기준(horizontalAccuracy>0 && <100). 입수(L5408)·출수(L5987) 양쪽 보호.
        guard location.horizontalAccuracy > 0, location.horizontalAccuracy < 100 else { return }
        currentCoordinate = DiveCoordinate(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        )
        currentCoordinateTimestamp = location.timestamp   // fix 자체의 시각(수신 시각이 아니라)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            // 권한 취득 시 자동 시작하지 않음 — startUpdating()으로 명시적 시작
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        diveLog("📍 Location error: \(error.localizedDescription)")
    }
}

#endif
