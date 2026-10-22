//
//  WaterTemperatureTruthTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 F051·F058·F050·F064·F083·F059·F060·F080)
//
//  같은 결함 부류: **측정되지 않은 수온이 측정값처럼 남는다.**
//  - 로그 적립: 게이트는 '센서 수신'을 확인했지만 쌓은 값은 24 °C 앵커에서 출발한 추정기 EMA였다
//    (14 °C 물에서 로그 최고 수온 19.4 °C). 스쿠버·프리다이브 수심 경로에 같은 코드가 복제돼 있었다.
//  - 신선도 창(90 s) 동안 같은 표본을 매 틱 다시 쌓아, 끊긴 스트림의 마지막 값이 계속 적립됐다.
//  - 폴백 재전송이 평균 하나로 '최저 = 최고 = 평균'을 지어냈다.
//  - 센서가 없을 때 계기가 상수 24 °C를 실측처럼 그렸다.
//

import XCTest
@testable import watch_Watch_App

final class WaterTemperatureTruthTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/\(rel)"), encoding: .utf8)
    }
    private func count(_ needle: String, in hay: String) -> Int { hay.components(separatedBy: needle).count - 1 }
    private func body(of start: String, in src: String) throws -> Substring {
        let s = try XCTUnwrap(src.range(of: start), "\(start) 를 찾지 못했다")
        let rest = src[s.upperBound...]
        let next = [rest.range(of: "\n    private func "), rest.range(of: "\n    func "), rest.range(of: "\n    private var ")]
            .compactMap { $0?.lowerBound }.min() ?? rest.endIndex
        return rest[..<next]
    }

    // MARK: - 로그 적립은 센서 원값, 표본마다 한 번

    func testLogAccumulationUsesRawSensorSamplesNotTheEstimator() throws {
        let src = try source("DiveMainView.swift")
        XCTAssertFalse(src.contains("temperatureEstimator.hasSensorTemperature {\n            let currentTemp = temp\n"),
                       "로그 수온이 다시 추정기 EMA(temp)를 적립한다 — 24 °C 앵커가 로그 최고·최저 수온에 섞인다")
        XCTAssertEqual(count("let sensorTemp = freshUnaccumulatedSensorTemperature() {\n            let currentTemp = sensorTemp\n", in: src), 2,
                       "스쿠버·프리다이브 수심 두 적립 경로가 모두 새 센서 표본만 쌓아야 한다")
        let manual = try body(of: "private func updateFreediveTemperatureManual()", in: src)
        let gate = try XCTUnwrap(manual.range(of: "guard freshUnaccumulatedSensorTemperature() != nil else { return }"),
                                 "STA/DYN 경로가 같은 표본을 매 틱 쌓는다")
        let append = try XCTUnwrap(manual.range(of: "tempSamples.append(sensorTemp)"))
        XCTAssertLessThan(gate.lowerBound, append.lowerBound)
    }

    func testEachSensorSampleIsAccumulatedOnlyOnce() throws {
        let src = try source("DiveMainView.swift")
        let helper = try body(of: "private func freshUnaccumulatedSensorTemperature() -> Double? {", in: src)
        XCTAssertTrue(helper.contains("sensorManager.hasFreshSensorTemperature"), "신선하지 않은 표본을 쌓는다")
        XCTAssertTrue(helper.contains("guard sampledAt > vm.lastAccumulatedTemperatureSampleAt else { return nil }"),
                      "이미 쌓은 표본을 다시 쌓는다 — 끊긴 스트림의 마지막 값이 90 s 동안 적립된다")
        XCTAssertTrue(helper.contains("vm.lastAccumulatedTemperatureSampleAt = sampledAt"), "적립 시각을 전진시키지 않는다")
        // 다이브·세션 시작에서 기준 시각을 '지금 가진 표본'으로 맞춘다 — 시작 전 표본을 이번 다이브에 넣지 않는다.
        XCTAssertEqual(count("vm.lastAccumulatedTemperatureSampleAt = sensorManager.lastTemperatureSampleAt", in: src), 2)
        let dsm = try source("DiveSensorManager.swift")
        XCTAssertTrue(dsm.contains("var lastTemperatureSampleAt: Date { lastTemperatureUpdate }"))
    }

    func testLowTemperatureAlarmJudgesTheRawSensorValue() throws {
        let src = try source("DiveMainView.swift")
        XCTAssertFalse(src.contains("if temp < minTempSetting && temp > -5 {"),
                       "저수온 경보가 추정기 EMA로 판정한다 — 찬물 경보 지연, 따뜻한 물 거짓 경보")
        XCTAssertTrue(src.contains("if sensorTemp < minTempSetting && sensorTemp > -5 {"))
    }

    // MARK: - 폴백 재전송은 범위를 지어내지 않는다

    func testFallbackResendDoesNotFabricateMinAndMaxFromTheAverage() throws {
        let src = try source("DiveLogStore.swift")
        let make = try body(of: "private func makeDiveLog(from record: DiveLogRecord) -> DiveLog {", in: src)
        XCTAssertFalse(make.contains("waterTempMin: tempAvg"), "평균을 최저 수온으로 보낸다")
        XCTAssertFalse(make.contains("waterTempMax: tempAvg"), "평균을 최고 수온으로 보낸다")
        XCTAssertTrue(make.contains("waterTempMin: nil,") && make.contains("waterTempMax: nil,"))
        XCTAssertTrue(make.contains("waterTempAvg: tempAvg,"), "평균은 실제로 영속된 값이라 보내야 한다")
    }

    // MARK: - 계기는 센서 수온이 없으면 '--'

    func testInstrumentsShowDashesInsteadOfTheAnchorWhenNoSensorTemperature() throws {
        let v2 = try source("ScubaMainScreenV2.swift")
        XCTAssertTrue(v2.contains("var v5TempText: String { tempIsMeasured ? \"\\(v5TempValue)\" : \"--\" }"))
        XCTAssertEqual(count("\"\\(v5TempValue)\"", in: v2), 1, "수온을 v5TempText 없이 직접 찍는 자리가 있다 — 24 °C 앵커가 보인다")
        // 2.2 (lane D): 히어로 하단 바가 사용자 선택 3칸이 되면서 수온 칸은 v5BarValue(.waterTemp)가 만든다 — 같은 '--' 규칙.
        XCTAssertTrue(v2.contains("case .waterTemp: return tempIsMeasured ? \"\\(v5TempValue)\\(unitSettings.temperatureUnit.symbol)\" : \"--\""))
        let dmv = try source("DiveMainView.swift")
        XCTAssertEqual(count("tempIsMeasured: sensorManager.hasFreshSensorTemperature,", in: dmv), 2,
                       "스쿠버 두 호출부(손목 올림·AOD)가 수온 출처를 넘기지 않는다")
        let fd = try body(of: "private var freediveDisplayWaterTemp: Int? {", in: dmv)
        XCTAssertFalse(fd.contains("temp > -50"), "프리다이브 수심 종목이 추정기 값을 수온으로 표시한다 — nil 계약에 도달할 수 없다")
        XCTAssertTrue(fd.contains("sensorManager.hasFreshSensorTemperature"))
    }
}
