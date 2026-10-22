//
//  HKDepthReadingTests.swift
//  watch Watch AppTests
//
//  HealthKit 수심 샘플 하나에서 무엇을 '지금 수심'으로 읽는가(HKDepthReading).
//
//  값이 여럿 묶인 샘플의 quantity는 평균이다. 평균을 수심으로 쓰면 하강 중에는 실제보다 얕게 읽힌다.
//  그런 샘플은 가장 최근 값과 그 구간의 끝을 (수심, 측정 시각)으로, 구간 최대를 갭 보상 이력으로 쓴다.
//  값이 하나인 샘플은 quantity와 endDate 그대로다.
//
//  실기기의 샘플이 값 하나짜리인지 여럿인지는 확인되지 않았다(hk_sample CSV의 count 칸으로 읽는다).
//

import XCTest
import HealthKit
@testable import watch_Watch_App

final class HKDepthReadingTests: XCTestCase {

    private typealias R = HKDepthReading
    private let end = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func raw(_ quantity: Double, count: Int = 1, recent: Double? = nil, recentEnd: TimeInterval? = nil,
                     maximum: Double? = nil, source: String? = "com.apple.health") -> R.Raw {
        R.Raw(quantityMeters: quantity, endDate: end, count: count, mostRecentMeters: recent,
              mostRecentEnd: recentEnd.map { end.addingTimeInterval($0) }, maximumMeters: maximum, source: source)
    }

    // MARK: - 값이 하나인 샘플

    func testASingleValueSampleIsItsQuantityAndEndDate() throws {
        let r = try XCTUnwrap(R.resolve(raw(18.4)))
        XCTAssertEqual(r.depth, 18.4)
        XCTAssertEqual(r.measuredAt, end)
        XCTAssertEqual(r.maxDepth, 18.4)
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r.source, "com.apple.health")
        // 값이 하나면 '최신 값' 칸이 있어도 쓰지 않는다 — quantity가 곧 그 측정이다.
        let withRecent = try XCTUnwrap(R.resolve(raw(18.4, count: 1, recent: 25.0, recentEnd: -3, maximum: 30)))
        XCTAssertEqual(withRecent.depth, 18.4, "값이 하나인 샘플의 읽기가 바뀌었다")
        XCTAssertEqual(withRecent.measuredAt, end)
        XCTAssertEqual(withRecent.maxDepth, 18.4)
        XCTAssertEqual(withRecent.mostRecent, 25.0, "진단용 원값은 그대로 실어야 한다")
    }

    func testNegativeAndNonFiniteValues() throws {
        XCTAssertEqual(try XCTUnwrap(R.resolve(raw(-0.2))).depth, 0, "음수 수심을 그대로 쓴다")
        XCTAssertNil(R.resolve(raw(.nan)), "NaN을 수심으로 읽는다")
        XCTAssertNil(R.resolve(raw(.infinity)))
        XCTAssertNil(R.resolve(raw(.nan, count: 3, recent: .nan, maximum: 9)), "읽을 값이 없는데 최대값만으로 수심을 만든다")
    }

    // MARK: - 값이 여럿인 샘플

    func testASeriesSampleReadsItsMostRecentValueAndKeepsItsMaximumForHistory() throws {
        // 10 s 동안 12 → 18 m로 하강한 샘플: 평균 15, 최신 18(구간 끝은 endDate 1 s 전), 최대 18.
        let descending = try XCTUnwrap(R.resolve(raw(15.0, count: 10, recent: 18.0, recentEnd: -1, maximum: 18.0)))
        XCTAssertEqual(descending.depth, 18.0, "하강 중인 샘플을 평균(15 m)으로 읽는다 — 실제보다 3 m 얕다")
        XCTAssertEqual(descending.measuredAt, end.addingTimeInterval(-1), "측정 시각이 최신 값 구간의 끝이 아니다")
        XCTAssertEqual(descending.maxDepth, 18.0)
        XCTAssertEqual(descending.average, 15.0)
        // 18 → 12 m로 상승한 샘플: 화면은 최신 12, 이력에는 최대 18(지나온 깊이의 로딩을 잃지 않는다).
        let ascending = try XCTUnwrap(R.resolve(raw(15.0, count: 10, recent: 12.0, recentEnd: 0, maximum: 18.0)))
        XCTAssertEqual(ascending.depth, 12.0)
        XCTAssertEqual(ascending.maxDepth, 18.0, "구간 최대를 버린다 — 갭 보상이 더 얕은 수심으로 로딩한다")
        XCTAssertGreaterThanOrEqual(ascending.maxDepth, ascending.depth)
    }

    func testSeriesFallbacks() throws {
        // 최신 값을 읽을 수 없으면 평균과 endDate로 물러선다.
        let noRecent = try XCTUnwrap(R.resolve(raw(15.0, count: 4, recent: nil, maximum: 17.0)))
        XCTAssertEqual(noRecent.depth, 15.0)
        XCTAssertEqual(noRecent.measuredAt, end)
        XCTAssertEqual(noRecent.maxDepth, 17.0)
        let nanRecent = try XCTUnwrap(R.resolve(raw(15.0, count: 4, recent: .nan, recentEnd: -2, maximum: .nan)))
        XCTAssertEqual(nanRecent.depth, 15.0)
        XCTAssertEqual(nanRecent.measuredAt, end, "읽지 못한 최신 값의 구간 끝을 측정 시각으로 쓴다")
        XCTAssertEqual(nanRecent.maxDepth, 15.0)
        // 최신 값은 있는데 그 구간이 없으면 endDate.
        let noInterval = try XCTUnwrap(R.resolve(raw(15.0, count: 4, recent: 16.0, recentEnd: nil, maximum: 17.0)))
        XCTAssertEqual(noInterval.depth, 16.0)
        XCTAssertEqual(noInterval.measuredAt, end)
        // 평균은 못 읽어도 최신 값이 있으면 읽는다.
        let nanAverage = try XCTUnwrap(R.resolve(raw(.nan, count: 4, recent: 9.0, recentEnd: -1, maximum: 9.5)))
        XCTAssertEqual(nanAverage.depth, 9.0)
        XCTAssertEqual(nanAverage.maxDepth, 9.5)
        // 최대는 화면 수심보다 얕을 수 없다.
        let lowMax = try XCTUnwrap(R.resolve(raw(15.0, count: 4, recent: 20.0, recentEnd: 0, maximum: 3.0)))
        XCTAssertEqual(lowMax.maxDepth, 20.0)
        XCTAssertEqual(try XCTUnwrap(R.resolve(raw(5.0, count: 3, recent: -1.0, recentEnd: 0))).depth, 0)
    }

    // 모든 읽기에서: 수심은 음수가 아니고 유한하며, 이력 최대는 수심 이상이다.
    func testInvariantsOverAGrid() {
        let values: [Double?] = [nil, -1, 0, 5.5, 31.2, .nan, .infinity]
        for quantity in values.compactMap({ $0 }) {
            for count in [0, 1, 2, 60] {
                for recent in values {
                    for maximum in values {
                        guard let r = R.resolve(raw(quantity, count: count, recent: recent, recentEnd: -2, maximum: maximum)) else {
                            continue
                        }
                        XCTAssertTrue(r.depth.isFinite && r.depth >= 0, "수심 \(r.depth)")
                        XCTAssertTrue(r.maxDepth.isFinite && r.maxDepth >= r.depth, "최대 \(r.maxDepth) < 수심 \(r.depth)")
                        if count <= 1 {
                            XCTAssertEqual(r.depth, max(0, quantity))
                            XCTAssertEqual(r.measuredAt, end)
                            XCTAssertEqual(r.maxDepth, r.depth)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 실제 HKQuantitySample

    func testReadingARealSingleValueSample() throws {
        let type = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .underwaterDepth))
        let start = end.addingTimeInterval(-1)
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: 23.13),
                                      start: start, end: end)
        let raw = R.raw(from: sample)
        XCTAssertEqual(raw.count, 1)
        XCTAssertEqual(raw.quantityMeters, 23.13, accuracy: 1e-9)
        XCTAssertEqual(raw.endDate, end)
        let reading = try XCTUnwrap(R.read(sample))
        XCTAssertEqual(reading.depth, 23.13, accuracy: 1e-9)
        XCTAssertEqual(reading.measuredAt, end)
        XCTAssertEqual(reading.maxDepth, reading.depth)
        // 피트 단위로 저장된 값도 미터로 읽는다.
        let feet = HKQuantitySample(type: type, quantity: HKQuantity(unit: .foot(), doubleValue: 100), start: start, end: end)
        XCTAssertEqual(try XCTUnwrap(R.read(feet)).depth, 30.48, accuracy: 1e-6)
    }

    // MARK: - 빌더 통계

    func testBuilderReadingNeedsBothAValueAndAMeasurementTime() throws {
        let r = try XCTUnwrap(R.builderReading(mostRecentMeters: 12.3, intervalEnd: end))
        XCTAssertEqual(r.depth, 12.3)
        XCTAssertEqual(r.measuredAt, end)
        XCTAssertEqual(r.maxDepth, 12.3)
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r.source, "builder")
        XCTAssertNil(R.builderReading(mostRecentMeters: 12.3, intervalEnd: nil),
                     "측정 시각이 없는 값을 수심으로 읽는다 — 얼마나 낡았는지 모르는 값이 '지금'으로 표시된다")
        XCTAssertNil(R.builderReading(mostRecentMeters: nil, intervalEnd: end))
        XCTAssertNil(R.builderReading(mostRecentMeters: .nan, intervalEnd: end))
        XCTAssertEqual(try XCTUnwrap(R.builderReading(mostRecentMeters: -0.4, intervalEnd: end)).depth, 0)
    }

    func testViaNames() {
        XCTAssertEqual(R.Via.initial.rawValue, "initial")
        XCTAssertEqual(R.Via.update.rawValue, "update")
        XCTAssertEqual(R.Via.builder.rawValue, "builder")
    }
}
