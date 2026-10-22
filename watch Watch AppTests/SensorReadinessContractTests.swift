//
//  SensorReadinessContractTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 현장 버그 회귀 고정 — "다이빙 중에 갑자기 '수심 센서 미지원 기기'가 뜨고 사용 불가".
//
//  재현 경로:
//    1. 울트라에서 정상 다이빙 중 .onAppear가 재발화한다(손목 내림/AOD 복귀, 시트 닫힘, 시스템 재실행).
//    2. onAppear가 sensorManager.requestPermissions를 부른다.
//    3. 그 안의 `guard HKHealthStore.isHealthDataAvailable()`가 일시적으로 false면
//       **하드웨어 유무와 무관하게** sensorReadiness = .unsupported 로 내려갔다.
//    4. .unsupported는 PermissionDeniedOverlay에서 재시도 버튼이 없는 종착 상태였고,
//       하드웨어 재검사(checkDeviceCapabilities)는 init에서만 돌아 앱 재실행 전까지 복구가 불가능했다.
//    5. isDiving이 잠시 false가 되는 순간(센서 로스트 홀드·수면 복귀)에 오버레이가 화면을 덮었다.
//
//  이 테스트는 뷰/HealthKit을 띄우지 않고, 그 전이 규칙 자체를 순수 함수로 고정한다.
//  DiveSensorManager는 @MainActor + HealthKit 의존이라 단위 테스트에서 인스턴스화하지 않는다 —
//  대신 소스에 규칙이 남아 있는지 확인하는 계약 검사를 함께 둔다(TickOrderContractTests와 같은 방식).
//

import XCTest

final class SensorReadinessContractTests: XCTestCase {

    // MARK: - 전이 규칙(순수)

    /// HealthKit 불가 시의 readiness 판정. 프로덕션 규칙과 1:1.
    private func readinessWhenHealthKitUnavailable(hardwarePresent: Bool,
                                                  current: String) -> String {
        if current == "debugOnly" { return current }
        return hardwarePresent ? "permissionDenied" : "unsupported"
    }

    func testHealthKitUnavailableOnUltraIsRecoverableNotUnsupported() {
        // 하드웨어가 있으면 '하드웨어 미지원'으로 내려가면 안 된다 — 복구 가능한 권한 상태여야 한다.
        XCTAssertEqual(readinessWhenHealthKitUnavailable(hardwarePresent: true, current: "ready"),
                       "permissionDenied",
                       "울트라에서 HealthKit 일시 불가가 하드웨어 미지원으로 오분류되면 사용자가 빠져나올 수 없다")
    }

    func testHealthKitUnavailableWithoutHardwareStaysUnsupported() {
        XCTAssertEqual(readinessWhenHealthKitUnavailable(hardwarePresent: false, current: "ready"),
                       "unsupported")
    }

    func testDebugOnlyIsNeverDowngraded() {
        for hw in [true, false] {
            XCTAssertEqual(readinessWhenHealthKitUnavailable(hardwarePresent: hw, current: "debugOnly"),
                           "debugOnly")
        }
    }

    // MARK: - 소스 계약

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("watch Watch App").appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("소스를 열 수 없다: \(url.path)")
            return ""
        }
        return text
    }

    /// HealthKit 불가 분기가 하드웨어 유무를 본다.
    func testUnavailableBranchChecksHardware() throws {
        let s = try source("DiveSensorManager.swift")
        guard let r = s.range(of: "guard HKHealthStore.isHealthDataAvailable() else {") else {
            return XCTFail("HealthKit 가용성 가드를 찾지 못했다 — 이름이 바뀌었다면 이 테스트도 갱신할 것")
        }
        // 창을 넉넉히 — 이 분기에는 왜 이렇게 고쳤는지 설명하는 긴 주석이 함께 산다.
        let branch = String(s[r.lowerBound..<(s.index(r.lowerBound, offsetBy: 2000, limitedBy: s.endIndex) ?? s.endIndex)])
        XCTAssertTrue(branch.contains("isUsingRealSensors ? .permissionDenied : .unsupported"),
                      "HealthKit 일시 불가를 하드웨어 미지원으로 내리고 있다 — 복구 불가 상태로 고착된다")
    }

    /// 다이빙 중에는 readiness를 내리지 않는다.
    func testActiveDivePreservesReadiness() throws {
        let s = try source("DiveSensorManager.swift")
        XCTAssertTrue(s.contains("if isDiveActive && sensorReadiness == .ready"),
                      "다이빙 중 권한 재요청이 실패하면 진행 중인 세션이 차단 상태로 뒤집힌다 — 보존 가드가 사라졌다")
    }

    /// 하드웨어 재검사 경로가 존재한다(오분류 복구).
    func testHardwareRecheckIsReachable() throws {
        let s = try source("DiveSensorManager.swift")
        XCTAssertTrue(s.contains("func recheckDeviceCapabilities()"),
                      "하드웨어 재검사가 init 전용으로 돌아가면 오분류가 앱 재실행 전까지 고착된다")
        let view = try source("DiveMainView.swift")
        XCTAssertTrue(view.contains("sensorManager.recheckDeviceCapabilities()"),
                      "오버레이 재시도가 하드웨어를 다시 보지 않는다")
    }

    /// 포그라운드 복귀에 자동 재시도가 있다 — 물속에서는 버튼을 누를 수 없다.
    func testForegroundAutoRetryExists() throws {
        let view = try source("DiveMainView.swift")
        XCTAssertTrue(view.contains("sensorReadiness.needsPermissionOverlay,"),
                      "포그라운드 복귀 자동 재시도가 사라졌다 — onAppear는 뷰 생애당 한 번만 돌므로, "
                      + "다이빙 중 앱 재실행에서 권한 요청이 실패하면 수동 조작 말고 복구 경로가 없다")
    }

    /// .unsupported에도 복구 액션이 열려 있다.
    func testUnsupportedOffersRetry() throws {
        let s = try source("PermissionDeniedOverlay.swift")
        XCTAssertTrue(s.contains("readiness == .permissionDenied || readiness == .unsupported"),
                      ".unsupported에 재시도가 없으면 오분류 시 앱 재실행 말고 길이 없다")
    }
}
