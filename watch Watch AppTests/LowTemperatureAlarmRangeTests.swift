//
//  LowTemperatureAlarmRangeTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 저수온 경보가 실제로 발화할 수 있는 범위인가.
//
//  발화 조건이 `temp < minTempSetting && temp > 0` 이었다. 두 가지가 동시에 깨져 있었다:
//
//  T1  설정 스테퍼 범위가 0...30 °C(워치) / 0...35 °C(아이폰)라 사용자가 **0을 고를 수 있는데**,
//      그러면 조건이 `temp < 0 && temp > 0` — 어떤 수온에서도 참이 될 수 없다. 경보가 영구히 죽는다.
//      아이스 다이빙을 하는 사람이 0을 고르는 것은 이상한 선택이 아니다.
//
//  T2  해수의 빙점은 약 −1.9 °C다. 0 °C 이하 물에서는 설정이 무엇이든 경보가 발화하지 않았다 —
//      저수온 경고가 가장 필요한 구간이 정확히 거기다.
//
//  방향은 '경보 누락'(비보수)이었고, 수정은 경보가 더 울리는 쪽이다.
//  발화 지점이 DiveMainView의 뷰 메서드라 소스 수준으로 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class LowTemperatureAlarmRangeTests: XCTestCase {

    private func mainViewSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// T1. 하한 가드가 설정 범위의 최솟값(0)보다 아래여야 조건이 만족 가능해진다.
    func testT1_guardIsBelowTheSettingsMinimumSoTheAlarmCanFire() throws {
        let src = try mainViewSource()
        // v2.0.1 (감사 3라운드 F051): 판정 변수가 추정기 EMA(`temp`)에서 센서 원값(`sensorTemp`)으로 바뀌었다.
        //   계약(하한이 설정 최솟값 0보다 아래)은 그대로 — 두 변수 이름 모두에서 0 하한으로의 퇴행을 막는다.
        for v in ["temp", "sensorTemp"] {
            XCTAssertFalse(src.contains("if \(v) < minTempSetting && \(v) > 0 {"),
                           "하한 가드가 0으로 돌아갔다 — minTemperature를 0으로 설정하면 "
                           + "`\(v) < 0 && \(v) > 0`이 되어 저수온 경보가 영구히 발화하지 않는다")
        }
        XCTAssertTrue(src.contains("if sensorTemp < minTempSetting && sensorTemp > -5 {"),
                      "저수온 경보의 하한 가드가 바뀌었다 — 해수 빙점(−1.9 °C) 아래를 "
                      + "허용하는지 다시 확인할 것")
    }

    /// T2. 설정 범위가 여전히 0을 포함하는지 — 포함한다면 T1의 가드가 반드시 0 미만이어야 한다.
    func testT2_settingsStillAllowZeroSoTheGuardMustStayBelowIt() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let watchSettings = try String(
            contentsOf: repoRoot.appendingPathComponent("watch Watch App/WatchSettingsView.swift"),
            encoding: .utf8)
        XCTAssertTrue(watchSettings.contains("in: 0...30"),
                      "minTemperature 스테퍼 범위가 바뀌었다 — 최솟값이 하한 가드(−5)보다 "
                      + "크면 T1의 전제가 달라지므로 함께 재검토할 것")
    }

    /// T3. 경보가 실측 수온에서만 발화한다는 전제는 유지되어야 한다(추정값으로 오경보 금지).
    func testT3_stillGatedOnARealSensorReading() throws {
        let src = try mainViewSource()
        // v2.0.1 (감사 3라운드 F051): 종전 게이트(`temperatureSource == "Sensor"`)는 첫 센서 표본에 열리지만 판정은
        //   24 °C 앵커에서 내려오는 EMA로 했다 — 게이트는 실측이었는데 비교값은 추정이었다. 이제 비교값 자체가 신선한
        //   센서 원값이어야 한다.
        XCTAssertTrue(src.contains("let sensorTemp = sensorManager.sensorWaterTemperature, sensorManager.hasFreshSensorTemperature {\n"
                                   + "            let minTempSetting = settingsManager.settings.minTemperature"),
                      "센서 게이트가 사라졌다 — 24 °C 앵커 기반 추정값으로 저수온 경보가 울린다")
        XCTAssertFalse(src.contains("if temp < minTempSetting"),
                       "저수온 경보가 다시 추정기 EMA(temp)로 판정한다 — 찬물 경보 지연·따뜻한 물 거짓 경보")
    }
}
