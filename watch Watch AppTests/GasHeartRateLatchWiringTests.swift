//
//  GasHeartRateLatchWiringTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (감사 3라운드 F052) — 심박을 잃어도 가스 추정이 낙관 쪽으로 튀지 않는다.
//  레인 커밋 16d4bea는 래치 타입만 넣고 호출부가 없어 제품 동작이 그대로였다(적대 리뷰 2건 반려). 이 테스트는
//  숫자(유실 뒤 소비율이 유실 전과 같고 미측정 기준선보다 **엄격히** 크다)와 배선(가스 입력 2곳만 래치)을 함께 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class GasHeartRateLatchWiringTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func dmv() throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveMainView.swift"), encoding: .utf8)
    }

    // MARK: - 숫자

    func testLostHeartRateKeepsTheLastMeasuredConsumption() async {
        let baseline = PersonalBaseline()
        var latch = GasEstimator.HeartRateLatch()
        latch.observe(live: 110)
        latch.observe(live: 0)   // 유실
        let held = GasEstimator.consumptionRateLPerMin(depth: 18, heartRate: latch.effectiveBPM(live: 0), baseline: baseline)
        let measured = GasEstimator.consumptionRateLPerMin(depth: 18, heartRate: 110, baseline: baseline)
        let unlatched = GasEstimator.consumptionRateLPerMin(depth: 18, heartRate: 0, baseline: baseline)
        XCTAssertEqual(held, measured, accuracy: 1e-9, "유실 뒤 소비율이 유실 직전 실측과 달라졌다")
        XCTAssertGreaterThan(held, unlatched + 1.0, "유실 뒤 소비율이 미측정 기준선으로 떨어졌다 — GTR이 낙관 쪽으로 튄다")
    }

    func testANewMeasurementAlwaysWinsEvenWhenLower() {
        var latch = GasEstimator.HeartRateLatch()
        latch.observe(live: 130)
        latch.observe(live: 80)
        XCTAssertEqual(latch.effectiveBPM(live: 80), 80, "실측이 래치값보다 우선해야 한다")
        XCTAssertEqual(latch.effectiveBPM(live: 0), 80, "유실 시에는 **마지막** 실측을 쓴다")
    }

    func testNeverMeasuredDiveKeepsTheDocumentedBaseline() {
        let latch = GasEstimator.HeartRateLatch()
        XCTAssertEqual(latch.effectiveBPM(live: 0), 0, "미측정 다이브를 보수 상수로 바꾸는 것은 오너 결정이다 — 래치는 건드리지 않는다")
    }

    // MARK: - 배선

    func testBothGasInputsUseTheLatchAndNothingElseDoes() throws {
        let src = try dmv()
        let latched = "heartRate: vm.gasHeartRateLatch.effectiveBPM(live: liveHeartRate)"
        XCTAssertEqual(src.components(separatedBy: latched).count - 1, 2, "가스 추정 입력(적분·라이브 추정) 두 곳 모두 래치를 거쳐야 한다")
        // GasEstimator 호출 뒤 250자 안에 실측 심박을 그대로 넘기는 자리가 남으면 안 된다.
        var rest = src[...]
        while let r = rest.range(of: "GasEstimator.") {
            let window = rest[r.upperBound...].prefix(250)
            let call = window.prefix { $0 != ")" }
            XCTAssertFalse(call.contains("heartRate: liveHeartRate"), "GasEstimator 호출이 래치 없이 실측 심박을 받는다: \(call.prefix(80))")
            rest = rest[r.upperBound...]
        }
        let live = try XCTUnwrap(src.range(of: "private var liveGasEstimate: GasEstimator.Estimate {"))
        XCTAssertTrue(src[live.upperBound...].prefix(600).contains(latched), "표시 GTR이 적분과 다른 심박을 쓴다")
    }

    func testObserveRunsBeforeTheIntegralAndResetsPerDive() throws {
        let src = try dmv()
        let observe = try XCTUnwrap(src.range(of: "vm.gasHeartRateLatch.observe(live: liveHeartRate)"), "틱이 실측을 래치에 기록하지 않는다")
        let integral = try XCTUnwrap(src.range(of: "vm.estimatedGasUsedLiters += GasEstimator.gasUsedLiters("))
        XCTAssertLessThan(observe.lowerBound, integral.lowerBound, "적분이 같은 틱의 실측보다 먼저 래치를 읽는다")
        let reset = try XCTUnwrap(src.range(of: "vm.estimatedGasUsedLiters = 0 "), "다이브 시작 가스 리셋을 찾지 못했다")
        XCTAssertTrue(src[reset.upperBound...].prefix(300).contains("vm.gasHeartRateLatch = GasEstimator.HeartRateLatch()"),
                      "지난 다이브의 심박이 새 다이브의 가스 추정으로 넘어간다")
        let vmSrc = try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveViewModel.swift"), encoding: .utf8)
        XCTAssertTrue(vmSrc.contains("    var gasHeartRateLatch = GasEstimator.HeartRateLatch()\n"))
        XCTAssertFalse(vmSrc.contains("@Published var gasHeartRateLatch"), "틱이 쓰는 상태를 @Published로 두면 1 Hz로 뷰 전체가 무효화된다")
    }

    func testDisplayAndRecordPathsStillSeeTheRealHeartRate() throws {
        let src = try dmv()
        // HR 셀·1 Hz 샘플은 '실측이 없다'를 그대로 보여야 한다 — 래치값을 그리면 멈춘 심박이 실측처럼 보인다.
        let sample = try XCTUnwrap(src.range(of: "DiveSample("), "샘플 기록 자리를 찾지 못했다")
        XCTAssertTrue(src[sample.upperBound...].prefix(400).contains("heartRate: liveHeartRate"))
        XCTAssertFalse(src.contains("heartRate: vm.gasHeartRateLatch.effectiveBPM(live: liveHeartRate)),\n            ascentRate"),
                       "표시 스냅샷이 래치 심박을 쓴다")
    }
}
