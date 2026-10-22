//
//  SparseAscentRateTests.swift
//  watch Watch AppTests
//
//  상승속도의 원천 선택 — 원천은 **수락한 수심을 준 출처** 하나가 정한다(틈새 크기가 아니다).
//   1. 판정(순수 SparseAscentRate): CoreMotion이 수심이면 종전의 틱 차분, HealthKit이 수심이면 HK 측정끼리 9 s 기준 간격 보간,
//      HK → CM 전환은 3 s 동안 HK 구간의 판독. 측정 열은 수심을 누가 주든 쌓인다. 속도를 모르는 경우(unknown)는 '--'다.
//   2. 엔진(DiveCoreEngine): 측정 속도가 있으면 그것이 상승속도다(EMA를 얹지 않는다). 없으면 종전의 1 Hz 틱 차분 + EMA.
//   3. 배선: DiveSensorManager가 새 HK 측정을 열에 쌓고, 수락한 수심의 출처를 원천으로 알린다. 물 밖 보고는 상태를 끊는다.
//  실제 139 다이브와 진짜 급상승 재생은 AscentRateReplayTests, 기준 간격은 SparseAscentBaselineTests, 인수 기준(A1~A5)은 LimitBandSourceTests다.
//

import XCTest
@testable import watch_Watch_App

final class SparseAscentRateTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private enum Event {
        case cm(Double, Double)                       // (초, 수심) — 수락한 수심이 CoreMotion 측정
        case hk(Double, Double)                       // (초, 수심) — HK 측정이 열에 쌓인다(측정 시각 = 도착 시각)
        case hkOwns(Double, Double)                   // 열에 쌓고, 수락한 수심이 그 HK 측정이다
    }

    private func feed(_ events: [Event]) -> SparseAscentRate {
        var r = SparseAscentRate()
        for event in events {
            switch event {
            case .cm(let t, let d): r.noteCMOwnsDepth(depth: d, measuredAt: t0.addingTimeInterval(t), arrivedAt: t)
            case .hk(let t, let d): r.noteHKMeasurement(depth: d, measuredAt: t0.addingTimeInterval(t), arrivedAt: t)
            case .hkOwns(let t, let d):
                r.noteHKMeasurement(depth: d, measuredAt: t0.addingTimeInterval(t), arrivedAt: t)
                r.noteHKOwnsDepth()
            }
        }
        return r
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - 1. 판정

    func testConstants() {
        XCTAssertEqual(SparseAscentRate.baselineSeconds, 9)
        XCTAssertEqual(SparseAscentRate.handoffSeconds, 3)
        XCTAssertEqual(SparseAscentRate.handoffMinSeconds, 1)
        XCTAssertEqual(SparseAscentRate.staleHandoffSeconds, 1)
        XCTAssertEqual(SparseAscentRate.seedWindowSeconds, 12)
        XCTAssertEqual(SparseAscentRate.seedMinSeconds, 1)
        XCTAssertEqual(SparseAscentRate.unknownAfterSeconds, DepthAvailabilityPolicy.staleAfter)
    }

    // 원천은 수심을 준 출처가 정한다 — CoreMotion 측정이 한두 번 빠지거나 한참 늦어도(틈새 2 s, 5 s, 11 s) 틱 차분(nil)이다.
    func testTheCoreMotionSourceNeverDependsOnTheGapBetweenMeasurements() {
        let gaps: [(String, [Event])] = [
            ("1 Hz", [.cm(0, 5.0), .cm(1, 5.0), .cm(2, 5.0), .cm(3, 5.0)]),
            ("측정 하나가 빠졌다(2 s)", [.cm(0, 5.0), .cm(1, 5.0), .cm(3, 4.9), .cm(4, 4.8)]),
            ("3 s", [.cm(0, 5.0), .cm(3, 4.5), .cm(4, 4.4)]),
            ("11 s의 침묵 뒤", [.cm(0, 5.0), .cm(11, 4.0), .cm(12, 3.9)]),
            ("3 Hz", (0..<9).map { .cm(Double($0) / 3, 5.0 - Double($0) * 0.01) }),
        ]
        for (name, events) in gaps {
            let state = feed(events)
            let reading = state.reading(now: 20, depthHeld: false)
            XCTAssertNil(reading.rateMps, "\(name): CoreMotion이 수심인데 측정 속도가 틱 차분을 대신했다")
            XCTAssertFalse(reading.unknown, name)
            XCTAssertEqual(state.source, .coreMotion, name)
        }
    }

    func testCoreMotionReadsUnknownOnlyWhenNoAcceptedMeasurementArrives() {
        let r = feed([.cm(0, 5.0), .cm(1, 5.1)])
        XCTAssertEqual(r.reading(now: 2, depthHeld: true), SparseAscentRate.Reading(rateMps: nil, unknown: true, pairRateMps: nil))
        XCTAssertEqual(r.reading(now: 2, depthHeld: false), SparseAscentRate.Reading(rateMps: nil, unknown: false, pairRateMps: nil))
    }

    func testTheHealthKitRateIsMeasuredOverAnInterpolatedNineSecondBaseline() {
        // (이름, HK 측정 열 [(초, 수심)], 기대 속도 m/s)
        let rows: [(String, [(Double, Double)], Double)] = [
            ("3 s 계단에서 손목 0.6 m — 정확히 9 s 앞(= 3 s의 측정)과 잰다",
             [(0, 15), (3, 15), (6, 15), (9, 15), (12, 14.4)], -0.6 / 9),
            ("2 s 계단 — 9 s 앞은 두 측정 사이이고 둘 다 15 m라 보간해도 15 m",
             [(0, 15), (2, 15), (4, 15), (6, 15), (8, 15), (10, 15), (12, 14.4)], -0.6 / 9),
            ("20 s 배달 — 바로 앞 측정과의 평균 속도", [(0, 30), (20, 27.5), (40, 25)], -2.5 / 20),
            ("기준 간격만큼 앞선 측정이 없으면 가장 오래된 측정", [(0, 15), (3, 14.5)], -0.5 / 3),
            ("정확히 9 s 앞은 기준이다", [(0, 10), (4, 10), (9, 9.1)], -0.9 / 9),
            ("두 측정 사이를 보간한다 — 8.9 s 배달: 8.8 s 앞은 처음 두 측정(둘 다 30 m) 사이",
             [(0, 30), (8.9, 30), (17.8, 28.218)], (28.218 - 30) / 9),
            ("기준 시각(8 s 앞)이 10 s 간격의 80 %에 있다 — 보간한 19.2 m와 잰다",
             [(0, 20), (10, 19), (17, 17.9)], (17.9 - 19.2) / 9),
            ("진짜 18 m/min 상승은 쌍이 길어져도 18 m/min이다", [(0, 30), (3, 29.1), (6, 28.2), (9, 27.3), (12, 26.4)], -0.3),
        ]
        for (name, samples, expected) in rows {
            var r = feed(samples.map { .hk($0.0, $0.1) })
            r.noteHKOwnsDepth()
            XCTAssertEqual(r.reading(now: samples.last!.0, depthHeld: false).rateMps ?? .nan, expected, accuracy: 1e-9, name)
            XCTAssertEqual(r.source, .healthKit, name)
        }
    }

    // 기준 간격이 일정하다 — 배달 주기가 어떻든 같은 7.5 m/min 상승 + 손목 0.6 m가 같은 값으로 읽힌다(주기 의존이 없다).
    func testTheWristRaiseReadingDoesNotDependOnTheDeliveryCadence() {
        for cadence in [2.0, 2.5, 3.0, 4.0, 5.0, 7.0, 8.9, 9.0] {
            var events: [Event] = []
            var t = 0.0
            var last = 0.0
            while t <= 60 {
                events.append(.hk(t, 25 - t * 7.5 / 60))      // 7.5 m/min 상승
                last = t
                t += cadence
            }
            events.append(.hk(last + cadence, 25 - (last + cadence) * 7.5 / 60 - 0.6))    // 마지막 측정에서만 손목이 0.6 m 든다
            var state = feed(events)
            state.noteHKOwnsDepth()
            let rate = -(state.reading(now: last + cadence, depthHeld: false).rateMps ?? 0) * 60
            XCTAssertLessThan(rate, DiveThresholds.ascentAlarmWarningMpm,
                              "배달 \(cadence) s: 7.5 m/min 상승 + 손목 0.6 m가 경고 문턱 이상으로 읽혔다(\(rate) m/min)")
        }
    }

    // 측정 열은 수심을 누가 주든 쌓인다 — CM이 수심인 동안에도 열은 따뜻하다. 그동안 속도는 틱 차분(nil)이다.
    func testTheHealthKitHistoryIsFedWhoeverOwnsTheDepth() {
        let r = feed([.cm(0, 5.0), .hk(0.5, 5.2), .cm(1, 5.0), .hk(3, 5.2), .cm(4, 5.0)])
        XCTAssertEqual(r.source, .coreMotion)
        XCTAssertEqual(r.hkHistory.count, 2, "CM이 수심인 동안 HK 측정이 열에 쌓이지 않았다")
        XCTAssertNil(r.reading(now: 4, depthHeld: false).rateMps)
        // CM → HK: 열이 따뜻하면 HK 기준 속도가 곧바로 적용된다(둘째 HK를 기다리지 않는다).
        var owned = r
        owned.noteHKOwnsDepth()
        XCTAssertEqual(owned.source, .healthKit)
        XCTAssertEqual(owned.reading(now: 4, depthHeld: false).rateMps ?? .nan, 0, accuracy: 1e-9)
        XCTAssertFalse(owned.reading(now: 4, depthHeld: false).unknown, "따뜻한 열인데 속도를 모른다고 했다")
        // 열을 CM이 수심일 때만 쌓았다면(대조) CM → HK에서 쌍이 없어 모른다.
        var cold = feed([.cm(0, 5.0), .cm(1, 5.0)])
        cold.noteHKMeasurement(depth: 5.2, measuredAt: t0.addingTimeInterval(3), arrivedAt: 3)
        XCTAssertEqual(cold.hkHistory.count, 1)
    }

    // CM → HK에서 열에 12 s 안의 측정이 둘 미만일 때만 직전 CM 측정이 쌍을 연다 — 하강이고 1 s 넘게 떨어진 측정과만.
    func testTheLastCoreMotionMeasurementSeedsOnePairOnlyWhenTheHistoryIsCold() {
        let cm: [Event] = [.cm(0, 5.8), .cm(1, 6.2), .cm(2, 6.5)]
        // 열에 새 HK 하나뿐 → 직전 CM(6.5 @2 s)이 쌍을 연다: 4 s에 +1.2 m.
        var cold = feed(cm + [.hk(6, 7.7)])
        cold.noteHKOwnsDepth()
        XCTAssertEqual(cold.reading(now: 6, depthHeld: false).rateMps ?? .nan, (7.7 - 6.5) / 4, accuracy: 1e-9,
                       "한계를 지나 내려가는 첫 HK 측정이 직전 CM 측정과 쌍을 이루지 않았다 — 한 배달 주기 내내 '모름'이다")
        XCTAssertFalse(cold.reading(now: 6, depthHeld: false).unknown)
        // 열이 따뜻하면(12 s 안에 둘) 쌍을 열지 않는다.
        var warm = feed(cm + [.hk(-4, 7.0), .hk(1.5, 7.2), .hk(6, 7.7)])
        warm.noteHKOwnsDepth()
        XCTAssertFalse(warm.hkHistory.contains { $0.depth == 6.5 }, "따뜻한 열에 CM 측정이 쌍으로 들어갔다")
        // 얕은 쪽 HK(편차나 상승)는 쌍을 이루지 않는다 — 두 출처의 편차가 상승으로 읽히면 안 된다.
        var shallower = feed(cm + [.hk(6, 6.2)])
        shallower.noteHKOwnsDepth()
        XCTAssertEqual(shallower.reading(now: 6, depthHeld: false), SparseAscentRate.Reading(rateMps: 0, unknown: true, pairRateMps: nil),
                       "CM보다 얕은 HK가 CM과 쌍을 이뤄 속도가 됐다")
        // 1 s 안의 HK는 쌍을 이루지 않는다(몇 십 ms 간격의 쌍이 큰 속도로 읽히지 않게).
        var tooClose = feed(cm + [.hk(2.4, 6.9)])
        tooClose.noteHKOwnsDepth()
        XCTAssertNil(tooClose.reading(now: 2.4, depthHeld: false).pairRateMps)
        // 두 번째 HK부터는 HK끼리만 잰다(history가 9 s보다 짧으면 가장 오래된 측정 = 쌍의 CM과).
        var second = feed(cm + [.hk(6, 7.7)])
        second.noteHKOwnsDepth()
        second.noteHKMeasurement(depth: 8.3, measuredAt: t0.addingTimeInterval(9), arrivedAt: 9)
        XCTAssertEqual(second.reading(now: 9, depthHeld: false).rateMps ?? .nan, (8.3 - 6.5) / 7, accuracy: 1e-9)
        // CM 측정이 없으면(Ready 아래에서 연 다이브) 열 하나로는 모른다.
        var none = feed([.hk(6, 7.7)])
        none.noteHKOwnsDepth()
        XCTAssertEqual(none.reading(now: 6, depthHeld: false), SparseAscentRate.Reading(rateMps: 0, unknown: true, pairRateMps: nil))
    }

    func testTheHealthKitRateIsUnknownFiveSecondsAfterTheLastMeasurementAndNeverFrozen() {
        let r = feed([.hk(0, 30), .hkOwns(20, 27.5)])
        XCTAssertEqual(r.reading(now: 20, depthHeld: false), SparseAscentRate.Reading(rateMps: -0.125, unknown: false, pairRateMps: -0.125))
        XCTAssertEqual(r.reading(now: 25, depthHeld: false).rateMps, -0.125, "정확히 5 s는 아직 안다")
        let late = r.reading(now: 25.01, depthHeld: false)
        XCTAssertEqual(late.rateMps, 0, "새 측정이 5 s 넘게 안 왔는데 지난 속도가 남았다")
        XCTAssertTrue(late.unknown)
        XCTAssertEqual(late.pairRateMps, -0.125, "경보 유지(AscentAlarmHold)가 쓸 마지막 속도가 사라졌다")
        // 다른 출처의 도착(depthHeld)은 HK의 '모름'을 바꾸지 않는다 — HK 측정이 속도의 유일한 원천이다.
        XCTAssertEqual(r.reading(now: 30, depthHeld: false).unknown, true)
        XCTAssertEqual(r.reading(now: 21, depthHeld: true).unknown, false)
    }

    // HK → CM: 첫 CM 측정부터 3 s 동안 HK 구간의 판독이 이어진다(열에서 다시 잰다 — 붙잡은 값이 아니다). 그 뒤 틱 차분.
    func testTheHandoffKeepsTheHealthKitReadingForThreeSecondsThenReturnsToTheTickDifference() {
        let hk: [Event] = [.hk(0, 7.5), .hk(2.5, 7.3), .hkOwns(5, 7.1)]       // −0.08 m/s
        let hkRate = (7.1 - 7.5) / 5
        var r = feed(hk + [.cm(6, 6.9)])
        XCTAssertEqual(r.source, .coreMotion, "CM이 수심이 됐는데 원천이 HK에 남았다")
        XCTAssertEqual(r.reading(now: 6, depthHeld: false).rateMps ?? .nan, hkRate, accuracy: 1e-9, "전환 직후가 HK 기준 속도가 아니다")
        XCTAssertFalse(r.reading(now: 6, depthHeld: false).unknown)
        // 창 안에서 새 HK 측정이 도착하면 열에서 다시 잰다.
        r.noteHKMeasurement(depth: 6.7, measuredAt: t0.addingTimeInterval(7.5), arrivedAt: 7.5)
        let renewed = r.reading(now: 8, depthHeld: false).rateMps ?? .nan
        XCTAssertEqual(renewed, SparseAscentRate.baselineRate(r.hkHistory) ?? .nan, accuracy: 1e-9, "전환 구간의 속도가 열의 새 측정을 따르지 않는다(붙잡은 값)")
        XCTAssertNotEqual(renewed, hkRate, accuracy: 1e-6)
        // 3 s가 지나면 틱 차분.
        XCTAssertNotNil(r.reading(now: 8.99, depthHeld: false).rateMps, "3 s 안인데 틱 차분으로 돌아갔다")
        XCTAssertNil(r.reading(now: 9.0, depthHeld: false).rateMps, "3 s가 지났는데 틱 차분으로 돌아가지 않았다")
        XCTAssertNil(r.reading(now: 30, depthHeld: false).rateMps)
        // 전환 구간에서 새 HK 측정이 5 s 넘게 안 오면 HK 구간처럼 모른다 — 필터가 마지막 HK 계단에서 CM 값으로 옮겨 가는 틱 차분을 읽지 않는다.
        let stale = feed(hk + [.cm(11, 6.0)]).reading(now: 11.5, depthHeld: false)
        XCTAssertEqual(stale, SparseAscentRate.Reading(rateMps: 0, unknown: true, pairRateMps: hkRate))
        // 전환 중 수락 측정이 끊기면(depthHeld) CM 쪽 '모름'이다.
        let cut = feed(hk + [.cm(6, 6.9)]).reading(now: 8, depthHeld: true)
        XCTAssertEqual(cut, SparseAscentRate.Reading(rateMps: nil, unknown: true, pairRateMps: nil))
        // HK가 다시 수심이 되면 전환은 취소된다.
        var back = feed(hk + [.cm(6, 6.9)])
        back.noteHKMeasurement(depth: 6.9, measuredAt: t0.addingTimeInterval(7), arrivedAt: 7)
        back.noteHKOwnsDepth()
        XCTAssertEqual(back.source, .healthKit)
        XCTAssertNil(back.handoffStartedAt)
        // 전환은 HK가 수심이었을 때만 열린다 — CM이 계속 수심이면 창이 없다.
        XCTAssertNil(feed([.cm(0, 5), .hk(1, 5.1), .cm(2, 5)]).handoffStartedAt)
    }

    // 낡은 HK(5 s 넘게 도착 없음)로 전환하면 속도를 모르는 시간은 staleHandoffSeconds(1 s)까지다 — CM이 매초 수심을 주는데 3 s를 '--'로 비우지 않는다.
    // 그 뒤는 틱 차분이고 '모름'이 아니다. 신선한 HK로 전환하면 창은 그대로 길다(열에서 다시 잰다).
    func testAStaleHealthKitHandoffIsUnknownForOneSecondThenTheTickDifference() {
        let stale = feed([.hk(0, 8.0), .hk(2.5, 7.8), .hkOwns(5, 7.6), .cm(11, 6.5)])
        let hkRate = (7.6 - 8.0) / 5
        for now in [11.0, 11.5, 11.99] {
            XCTAssertEqual(stale.reading(now: now, depthHeld: false), SparseAscentRate.Reading(rateMps: 0, unknown: true, pairRateMps: hkRate), "now=\(now)")
        }
        for now in [12.0, 12.5, 13.9, 14.0, 20] {
            XCTAssertEqual(stale.reading(now: now, depthHeld: false), SparseAscentRate.Reading(rateMps: nil, unknown: false, pairRateMps: nil),
                           "now=\(now): 낡은 HK로 넘어온 전환이 1 s 뒤에도 '모름'이다 — CM이 매초 수심을 주는데 ASC RATE가 '--'로 남는다")
        }
        // 신선한 HK(마지막 도착이 5 s 안): 창은 3 s다.
        let fresh = feed([.hk(0, 8.0), .hk(5, 7.6), .hkOwns(10, 7.2), .cm(11, 6.9)])
        XCTAssertFalse(fresh.reading(now: 13.9, depthHeld: false).unknown)
        XCTAssertNotNil(fresh.reading(now: 13.9, depthHeld: false).rateMps, "신선한 HK 전환의 창이 3 s보다 짧다")
        XCTAssertNil(fresh.reading(now: 14.0, depthHeld: false).rateMps)
        // 열이 없는 HK(쌍이 아직 없다)도 '모름'이므로 같은 1 s다.
        let cold = feed([.hkOwns(5, 7.6), .cm(6, 7.4)])
        XCTAssertEqual(cold.reading(now: 6.5, depthHeld: false), SparseAscentRate.Reading(rateMps: 0, unknown: true, pairRateMps: nil))
        XCTAssertNil(cold.reading(now: 7.0, depthHeld: false).rateMps)
    }

    // 전환 창은 HK가 수심이던 시간만큼이다(앞 CM 측정 뒤 흐른 시간, 1~3 s) — 수심 없는 보고 한 번에 스친 HK 수락은 오프셋 계단뿐이라 짧게 끝난다.
    // 앞 CM 측정이 없으면(HK로 시작한 다이브) 3 s다.
    func testTheHandoffWindowIsAsLongAsHealthKitOwnedTheDepthClampedToOneToThreeSeconds() {
        func window(previousCM: Double?, hkOwnsAt: Double, cmReturnsAt: Double) -> TimeInterval {
            // 열에는 12 s 안의 HK 측정이 둘 있어 CM → HK 시드가 끼지 않는다. 마지막 HK 도착이 전환 직전이라 '신선한' 전환이다.
            var events: [Event] = []
            if let previousCM { events.append(.cm(previousCM, 6.4)) }
            events += [.hk(previousCM ?? 0, 6.9), .hkOwns(hkOwnsAt, 6.9)]
            events.append(.cm(cmReturnsAt, 6.5))
            return feed(events).handoffLength
        }
        XCTAssertEqual(window(previousCM: 10, hkOwnsAt: 11, cmReturnsAt: 12), 2, accuracy: 1e-9, "HK가 수심이던 시간(2 s)만큼이어야 한다")
        XCTAssertEqual(window(previousCM: 10, hkOwnsAt: 10.3, cmReturnsAt: 10.4), 1, accuracy: 1e-9, "하한 1 s")
        XCTAssertEqual(window(previousCM: 10, hkOwnsAt: 12, cmReturnsAt: 15), 3, accuracy: 1e-9, "3 s 넘게 HK가 수심이었으면 상한 3 s")
        XCTAssertEqual(window(previousCM: 0, hkOwnsAt: 50, cmReturnsAt: 60), 3, accuracy: 1e-9)
        XCTAssertEqual(window(previousCM: nil, hkOwnsAt: 10, cmReturnsAt: 11), 3, accuracy: 1e-9, "앞 CM 측정이 없으면 전체 창")
        // 짧은 창의 판독: 2 s 창은 2 s에 끝난다(신선한 HK).
        var r = feed([.cm(10, 6.4), .hk(10.2, 6.9), .hkOwns(11, 7.0), .hk(11.8, 7.0), .cm(12, 6.5)])
        XCTAssertEqual(r.handoffLength, 2, accuracy: 1e-9)
        XCTAssertNotNil(r.reading(now: 13.9, depthHeld: false).rateMps)
        XCTAssertNil(r.reading(now: 14.0, depthHeld: false).rateMps, "HK가 2 s만 수심이었는데 창이 3 s다")
        // 다음 전환은 자기 길이를 다시 정한다.
        r.noteHKOwnsDepth()
        r.noteCMOwnsDepth(depth: 6.4, measuredAt: t0.addingTimeInterval(30), arrivedAt: 30)
        XCTAssertEqual(r.handoffLength, 3, accuracy: 1e-9)
    }

    func testResetReturnsToTheInitialStateInEveryState() {
        for events in [[Event.cm(0, 5)], [.hk(0, 30), .hkOwns(20, 27.5)], [.hk(0, 7), .hkOwns(2, 6.9), .cm(3, 6.8)]] {
            var r = feed(events)
            r.reset()
            XCTAssertEqual(r, SparseAscentRate())
            XCTAssertEqual(r.reading(now: 100, depthHeld: false), SparseAscentRate.Reading(rateMps: nil, unknown: false, pairRateMps: nil))
        }
    }

    func testRepeatedAndEarlierMeasurementsAndNonFiniteDepthsMakeNoPair() {
        var r = feed([.hk(0, 30), .hkOwns(20, 27.5), .hk(20, 10), .hk(19, 10)])
        XCTAssertEqual(r.reading(now: 20, depthHeld: false).rateMps ?? .nan, -0.125, accuracy: 1e-9)
        r = feed([.hk(0, 30), .hk(20, .nan), .hkOwns(40, 25)])
        XCTAssertEqual(r.reading(now: 40, depthHeld: false).rateMps ?? .nan, -5.0 / 40, accuracy: 1e-9, "NaN 수심이 쌍에 들어갔다")
        var cm = feed([.cm(0, 5), .cm(1, 5.1)])
        cm.noteCMOwnsDepth(depth: 9, measuredAt: t0.addingTimeInterval(1), arrivedAt: 1)     // 같은 시각
        cm.noteCMOwnsDepth(depth: 9, measuredAt: t0.addingTimeInterval(0.5), arrivedAt: 1)   // 거꾸로
        XCTAssertEqual(cm.lastCM?.depth, 5.1)
    }

    // 6 m를 20 s에 올라가면(18 m/min) 계단 하나가 정확히 18 m/min이다 — 진짜 급상승은 측정 속도로도 급상승이다.
    func testARealFastAscentReadsAsItsTrueRate() {
        XCTAssertEqual((feed([.hk(0, 24), .hkOwns(20, 18)]).reading(now: 20, depthHeld: false).rateMps ?? 0) * 60, -18, accuracy: 1e-9)
    }

    // MARK: - 2. 엔진

    private func engineInput(calcDepth: Double, sparse: Double?, seconds: Int) -> CoreEngineInput {
        var input = CoreEngineInput(depth: calcDepth, calcDepth: calcDepth, elapsedSeconds: 1, bypassSnapDepth: calcDepth,
                                    isDiving: true, maxDepth: 30, diveSeconds: seconds,
                                    tissuesPN2: Array(repeating: 0.79, count: 16), gfLow: 0.4, gfHigh: 0.85,
                                    tankO2Percent: 21, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6, sensorStatus: .normal,
                                    predictedNDL3min: 99, displayedNDL: 99, decoRequired: false, ceiling: 0, phase: .diving)
        input.sparseDepthRateMps = sparse
        return input
    }

    // 측정 속도가 있으면 그 값이 상승속도(표시·기록)이고 알람 입력이다 — 계단 하나가 필터를 지나는 동안의 틱 차분이
    // 급상승으로 읽히지 않는다. 대조 엔진(측정 속도 없음)이 실제로 치명을 낸다.
    @MainActor
    func testTheEngineUsesTheMeasuredRateWhenTheDepthIsSparse() async {
        let staircase = [28.5, 27.8, 27.5, 27.5, 27.5]
        func run(sparse: Double?) -> (outputs: [CoreEngineOutput], ascentAlarmTicks: Int) {
            let engine = DiveCoreEngine()
            engine.reset()
            engine.resetAscentRate(initialDepth: 30)
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
            var now = start
            engine.alarmEngine.clock = { now }
            var outputs: [CoreEngineOutput] = []
            var alarmTicks = 0
            for (i, depth) in staircase.enumerated() {
                now = start.addingTimeInterval(Double(i + 1))
                let out = engine.tick(input: engineInput(calcDepth: depth, sparse: sparse, seconds: 101 + i))
                if out.activeAlarms.contains(where: { $0.type == .ascentRate }) { alarmTicks += 1 }
                outputs.append(out)
            }
            return (outputs, alarmTicks)
        }
        let measured = run(sparse: -0.125)
        for out in measured.outputs {
            XCTAssertEqual(out.ascentRate, -0.125, accuracy: 1e-12, "측정 속도 위에 틱 차분이나 EMA를 얹었다")
            XCTAssertEqual(out.ascentRateRaw, -0.125, accuracy: 1e-12)
        }
        XCTAssertEqual(measured.ascentAlarmTicks, 0, "7.5 m/min 계단이 상승 경보를 냈다 — 알람이 틱 차분을 읽는다")
        let control = run(sparse: nil)
        XCTAssertEqual(control.outputs[0].ascentRateRaw, -1.5, accuracy: 1e-12)
        XCTAssertEqual(control.outputs[0].ascentRate, -1.5 * 0.3, accuracy: 1e-12)
        XCTAssertGreaterThan(control.ascentAlarmTicks, 0, "대조: 틱 차분이 계단을 급상승으로 읽지 않았다 — 위 단언이 실패할 수 없는 단언이다")
    }

    // 낡은 측정의 속도 0은 0으로 읽힌다(0.03 m/s 미만의 잔여 EMA도 없다).
    @MainActor
    func testAStaleSparseRateReadsAsZero() async {
        let engine = DiveCoreEngine()
        engine.reset()
        engine.resetAscentRate(initialDepth: 30)
        let moving = engine.tick(input: engineInput(calcDepth: 30, sparse: -0.3, seconds: 100))
        XCTAssertEqual(moving.ascentRate, -0.3, accuracy: 1e-12)
        let out = engine.tick(input: engineInput(calcDepth: 30, sparse: 0, seconds: 101))
        XCTAssertEqual(out.ascentRate, 0, "낡은 계단에 마지막 측정 속도가 남았다")
    }

    // MARK: - 3. 배선

    private func makeManager(_ suffix: String) throws -> (DiveSensorManager, cleanup: () -> Void) {
        let suiteName = "SparseAscentRateTests.\(suffix).\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        return (sm, { sm.stopDiveWorkout(); sm.setDiveActive(false); defaults.removePersistentDomain(forName: suiteName) })
    }

    private func cm(_ sm: DiveSensorManager, _ depth: Double?, _ state: CMDepthLimitState, at t: Date, maximum: Double = 6) {
        sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state, maximumDepthMeters: maximum, measuredAt: t))
    }

    private func hk(_ sm: DiveSensorManager, _ depth: Double, measuredAt: Date) {
        sm.ingestHKDepth([HKDepthReading.builderReading(mostRecentMeters: depth, intervalEnd: measuredAt)!], via: .builder)
    }

    // 실제 DiveSensorManager: HK 계단 둘(18 s 간격)이면 그 쌍의 속도(엔진 수심 단위), CoreMotion은 틈새가 있어도 nil.
    @MainActor
    func testTheRealSensorManagerFeedsAcceptedMeasurementsBySource() async throws {
        let (sm, cleanup) = try makeManager("source")
        defer { cleanup() }
        XCTAssertNil(sm.sparseDepthRateMps)
        let now = Date()
        hk(sm, 20.0, measuredAt: now.addingTimeInterval(-19))
        XCTAssertEqual(sm.sparseDepthRateMps, 0, "측정 하나로 속도를 만들었다")
        XCTAssertTrue(sm.ascentRateUnknown, "쌍이 아직 없는데 속도를 안다고 했다 — ASC RATE가 0으로 읽힌다")
        hk(sm, 18.0, measuredAt: now.addingTimeInterval(-1))
        let expected = (sm.correctedDepth(fromRawHK: 18.0) - sm.correctedDepth(fromRawHK: 20.0)) / 18.0
        XCTAssertEqual(try XCTUnwrap(sm.sparseDepthRateMps, "HK 계단의 측정 속도가 없다 — 엔진이 계단을 틱 차분으로 읽는다"), expected, accuracy: 1e-9)
        XCTAssertFalse(sm.ascentRateUnknown)
        XCTAssertEqual(sm.sparsePairRateMps ?? .nan, expected, accuracy: 1e-9)
        XCTAssertEqual(sm.sparseRateState.source, .healthKit)

        // CoreMotion은 수심을 주는 한 1 Hz든 틈새가 있든 nil이다(틱 차분).
        let (cmManager, cleanupCM) = try makeManager("cm")
        defer { cleanupCM() }
        let base = Date()
        for (i, (offset, depth)) in [(-9.0, 3.0), (-8.0, 3.1), (-6.0, 3.2), (-5.0, 3.3), (-1.0, 3.4)].enumerated() {
            cm(cmManager, depth, .submergedDeep, at: base.addingTimeInterval(offset))
            XCTAssertNil(cmManager.sparseDepthRateMps, "측정 \(i): CoreMotion 틈새(2 s·4 s)가 측정 속도를 만들었다 — 원천이 틈새 크기를 따른다")
        }
        XCTAssertEqual(cmManager.sparseRateState.source, .coreMotion)
    }

    // 한계 대역에서 살아 있는 CM 값이 곧 수심이다 — 같은 순간의 더 깊은 HK는 열에만 쌓이고 수심도 속도의 원천도 바꾸지 않는다.
    @MainActor
    func testAHealthKitSampleBesideALiveCoreMotionValueFeedsTheHistoryButNeverTheDepthOrTheSource() async throws {
        let (sm, cleanup) = try makeManager("beside-live")
        defer { cleanup() }
        let now = Date()
        for age in [4.0, 3.0, 2.0, 1.0] {
            cm(sm, 6.0 + (4.0 - age) * 0.1, .pastMaxDepth, at: now.addingTimeInterval(-age))
        }
        let before = sm.rawDepth
        XCTAssertEqual(before, 6.3, accuracy: 1e-9)
        hk(sm, 6.9, measuredAt: now.addingTimeInterval(-0.4))        // 더 깊고 0.4 s 전에 쟀다
        hk(sm, 6.8, measuredAt: now.addingTimeInterval(-0.2))
        XCTAssertEqual(sm.rawDepth, before, accuracy: 1e-9, "살아 있는 CM 값이 HK에 밀렸다")
        XCTAssertEqual(sm.currentDepthSource, .cm)
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion, "HK 측정이 속도의 원천을 바꿨다")
        XCTAssertEqual(sm.sparseRateState.hkHistory.count, 2, "CM 옆의 새 HK 측정이 열에 쌓이지 않았다")
        XCTAssertNil(sm.sparseDepthRateMps)
    }

    // 한계 대역에서 CM 측정이 한두 번 빠져도(cmLiveSeconds 안) CM이 수심이다 — 그 틈의 HK는 수심도 원천도 바꾸지 못한다.
    // 수심 없는 보고나 그보다 긴 침묵에서야 HK가 수심이 되고 원천이 HK다.
    @MainActor
    func testAHealthKitSampleInAShortCoreMotionHoleInTheBandDoesNotTakeTheDepthButALongOneDoes() async throws {
        let (sm, cleanup) = try makeManager("hole")
        defer { cleanup() }
        let now = Date()
        cm(sm, 6.2, .pastMaxDepth, at: now.addingTimeInterval(-2.6))
        cm(sm, 6.3, .pastMaxDepth, at: now.addingTimeInterval(-2.4))
        // 마지막 CM이 2.4 s 전(1 s 넘고 3 s 안) — 틈. 더 깊은 HK가 와도 CM 값이 수심이다.
        hk(sm, 7.0, measuredAt: now.addingTimeInterval(-0.3))
        XCTAssertEqual(sm.rawDepth, 6.3, accuracy: 1e-9, "3 s 안의 틈에서 HK가 수심이 됐다 — 한두 번 빠진 CM이 원천을 바꾼다")
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion)
        XCTAssertNil(sm.sparseDepthRateMps)

        let (long, cleanupLong) = try makeManager("hole-long")
        defer { cleanupLong() }
        cm(long, 6.2, .pastMaxDepth, at: now.addingTimeInterval(-4.2))
        cm(long, 6.3, .pastMaxDepth, at: now.addingTimeInterval(-4.0))
        hk(long, 7.0, measuredAt: now.addingTimeInterval(-0.3))
        XCTAssertEqual(long.rawDepth, 7.0, accuracy: 1e-9, "CM이 3 s 넘게 침묵했는데 HK가 수심이 되지 않았다")
        XCTAssertEqual(long.currentDepthSource, .hk)
        XCTAssertEqual(long.sparseRateState.source, .healthKit)

        let (nilDepth, cleanupNil) = try makeManager("hole-nil")
        defer { cleanupNil() }
        cm(nilDepth, 6.3, .pastMaxDepth, at: now.addingTimeInterval(-1.2))
        cm(nilDepth, nil, .sensorDepthError, at: now.addingTimeInterval(-0.9))
        hk(nilDepth, 6.9, measuredAt: now.addingTimeInterval(-0.3))
        XCTAssertEqual(nilDepth.rawDepth, 6.9, accuracy: 1e-9, "수심 없는 보고 뒤의 HK가 수심이 되지 않았다")
        XCTAssertEqual(nilDepth.sparseRateState.source, .healthKit)
    }

    // 어느 수심에서나 CM이 수심을 주던 중 한두 번 빠진 틈(마지막 CM 측정 1~3 s 뒤)에는 HK 측정이 수심도 속도의 원천도 바꾸지 못한다 —
    // 새 HK 측정은 열에만 쌓인다. 그 계단이 수심이 되면 다음 CM 값에서 되돌아가 상승으로 읽힌다(5 m 정지의 거짓 치명).
    // 원천은 CM이 수심을 주지 않을 때(3 s 넘는 침묵·수심 없는 보고·고정)만 HK다.
    @MainActor
    func testAHealthKitSampleInAShortCoreMotionHoleOutsideTheBandNeverTakesTheDepthOrTheSource() async throws {
        let (sm, cleanup) = try makeManager("hole-outside")
        defer { cleanup() }
        let now = Date()
        for (i, depth) in [4.6, 4.7, 4.8].enumerated() {
            cm(sm, depth, .submergedDeep, at: now.addingTimeInterval(Double(i) - 4.2))
        }
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion)
        // 마지막 CM 측정은 2.2 s 전(틈) — 더 깊은 HK가 와도 CM 값이 수심이다.
        hk(sm, 5.0, measuredAt: now.addingTimeInterval(-0.4))
        XCTAssertEqual(sm.rawDepth, 4.8, accuracy: 1e-9, "틈의 HK 측정이 수심이 됐다 — 다음 CM 값에서 그 계단이 상승으로 읽힌다")
        XCTAssertEqual(sm.currentDepthSource, .cm)
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion, "CM 틈의 HK 측정이 속도의 출처를 HK로 바꿨다")
        XCTAssertNil(sm.sparseDepthRateMps)
        XCTAssertEqual(sm.sparseRateState.hkHistory.count, 1, "그래도 새 HK 측정은 열에 쌓인다")
        // 1.1 s 틈도 같다(예전의 1 s 한도).
        let (short, cleanupShort) = try makeManager("hole-short")
        defer { cleanupShort() }
        for (i, depth) in [5.0, 5.1, 5.2].enumerated() {
            short.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: .submergedDeep, maximumDepthMeters: 6,
                                                                     measuredAt: now.addingTimeInterval(Double(i) - 3.1)))
        }
        hk(short, 5.5, measuredAt: now.addingTimeInterval(-0.2))
        XCTAssertEqual(short.rawDepth, 5.2, accuracy: 1e-9, "1.1 s 틈의 HK 측정이 수심이 됐다")
        XCTAssertEqual(short.sparseRateState.source, .coreMotion)
        // 3 s 넘는 침묵 뒤의 HK는 수심이고 출처를 넘겨받는다.
        let (silent, cleanupSilent) = try makeManager("silent-outside")
        defer { cleanupSilent() }
        for (i, depth) in [4.6, 4.7, 4.8].enumerated() {
            cm(silent, depth, .submergedDeep, at: now.addingTimeInterval(Double(i) - 5.2))
        }
        hk(silent, 5.0, measuredAt: now.addingTimeInterval(-0.4))
        XCTAssertEqual(silent.rawDepth, 5.0, accuracy: 1e-9, "CM이 3 s 넘게 침묵했는데 HK가 수심이 되지 않았다")
        XCTAssertEqual(silent.currentDepthSource, .hk)
        XCTAssertEqual(silent.sparseRateState.source, .healthKit, "CM이 3 s 넘게 침묵했는데 출처가 HK로 넘어가지 않았다")
        // 수심 없는 보고 뒤의 HK도 수심이다.
        let (nilDepth, cleanupNil) = try makeManager("nil-outside")
        defer { cleanupNil() }
        cm(nilDepth, 4.8, .submergedDeep, at: now.addingTimeInterval(-1.2))
        cm(nilDepth, nil, .sensorDepthError, at: now.addingTimeInterval(-0.9))
        hk(nilDepth, 5.1, measuredAt: now.addingTimeInterval(-0.3))
        XCTAssertEqual(nilDepth.rawDepth, 5.1, accuracy: 1e-9)
        XCTAssertEqual(nilDepth.sparseRateState.source, .healthKit)
    }

    // 늦게 도착한 쌍(둘째 측정이 11 s 묵은 채 도착): 통합 시계는 도착하자마자 낡았지만(SENSOR DELAY) 그 쌍의 속도는
    // 엔진에 간다 — 통합 시계로 재면 상승 경보의 입력이 한 틱도 살지 못한다.
    @MainActor
    func testALatePairStillFeedsItsRateWhileTheClockIsStale() async throws {
        let (sm, cleanup) = try makeManager("late")
        defer { cleanup() }
        let now = Date()
        hk(sm, 20.0, measuredAt: now.addingTimeInterval(-16))
        hk(sm, 18.5, measuredAt: now.addingTimeInterval(-11))
        XCTAssertTrue(sm.isStale, "시나리오 불성립: 11 s 묵은 측정이 통합 시계에서 낡지 않았다")
        XCTAssertFalse(sm.isDepthHeld, "방금 도착한 측정을 '도착이 끊긴 것'으로 봤다")
        XCTAssertFalse(sm.ascentRateUnknown, "방금 도착한 쌍을 모른다고 했다")
        let expected = (sm.correctedDepth(fromRawHK: 18.5) - sm.correctedDepth(fromRawHK: 20.0)) / 5.0
        XCTAssertEqual(expected * 60, -18, accuracy: 0.5, "시나리오 불성립: 이 쌍은 18 m/min 상승이다")
        XCTAssertEqual(try XCTUnwrap(sm.sparseDepthRateMps), expected, accuracy: 1e-9,
                       "늦게 도착한 쌍의 속도가 0이다 — 18 m/min 상승이 엔진에 0으로 가고 상승 경보가 서지 않는다")
    }

    // 속도는 마지막 HK 측정이 도착한 뒤 5 s(DepthAvailabilityPolicy.staleAfter)를 넘기면 0이고 모른다 — 멈춘 수심의 속도는 모른다.
    @MainActor
    func testTheHealthKitRateEndsFiveSecondsAfterTheLastArrival() async throws {
        let (sm, cleanup) = try makeManager("expiry")
        defer { cleanup() }
        let now = Date()
        hk(sm, 20.0, measuredAt: now.addingTimeInterval(-6))
        hk(sm, 18.5, measuredAt: now.addingTimeInterval(-1))
        XCTAssertLessThan(try XCTUnwrap(sm.sparseDepthRateMps), -0.2)
        XCTAssertFalse(sm.ascentRateUnknown)
        XCTAssertLessThan(sm.timeSinceLastAcceptedDepthArrival, 1)
        try await Task.sleep(nanoseconds: UInt64((DepthAvailabilityPolicy.staleAfter + 0.4) * 1_000_000_000))
        XCTAssertTrue(sm.isDepthHeld)
        XCTAssertEqual(sm.sparseDepthRateMps, 0, "도착이 끊긴 뒤에도 마지막 쌍의 속도가 남았다")
        XCTAssertTrue(sm.ascentRateUnknown, "속도를 모르는데 알리지 않는다 — ASC RATE가 0으로 읽힌다")
        XCTAssertLessThan(try XCTUnwrap(sm.sparsePairRateMps), -0.2, "경보 유지가 쓸 마지막 속도가 사라졌다")
        // 다이브 시작은 통합 시계를 지금으로 찍는다. 측정이 도착한 것이 아니므로 끝난 속도가 되살아나지 않는다.
        sm.setDiveActive(true)
        XCTAssertFalse(sm.isStale, "시나리오 불성립: 다이브 시작이 통합 시계를 찍지 않았다")
        XCTAssertTrue(sm.isDepthHeld, "측정이 아닌 것(다이브 시작)이 '도착'으로 세였다")
        XCTAssertEqual(sm.sparseDepthRateMps, 0, "다이브 시작이 끝난 속도를 되살렸다")
    }

    // 촘촘한(CoreMotion) 구간에서 수락 측정이 끊기면 모른다 — 속도는 틱 차분(nil)인 채 ASC RATE만 '--'다.
    @MainActor
    func testADenseStreamThatStopsReadsAsUnknown() async throws {
        let (sm, cleanup) = try makeManager("dense-stop")
        defer { cleanup() }
        cm(sm, 3.0, .submergedDeep, at: Date())
        XCTAssertFalse(sm.ascentRateUnknown)
        try await Task.sleep(nanoseconds: UInt64((DepthAvailabilityPolicy.staleAfter + 0.4) * 1_000_000_000))
        XCTAssertNil(sm.sparseDepthRateMps)
        XCTAssertTrue(sm.ascentRateUnknown, "CoreMotion이 끊겼는데 ASC RATE가 0으로 잦아든다 — 정지한 수심의 차분을 속도 0으로 읽는다")
    }

    // HK → CM: 한계 아래에서 HK가 수심이던 중 CM이 수심을 주면(6.6 m를 지나 상승) 전환 구간이 열린다 — 속도는 HK 기준, 3 s 뒤 틱 차분.
    @MainActor
    func testTheFirstCoreMotionMeasurementAfterHealthKitOpensTheHandoff() async throws {
        let (sm, cleanup) = try makeManager("handoff")
        defer { cleanup() }
        let now = Date()
        for (age, depth) in [(8.0, 7.6), (5.0, 7.3), (2.0, 7.0)] { hk(sm, depth, measuredAt: now.addingTimeInterval(-age)) }
        XCTAssertEqual(sm.sparseRateState.source, .healthKit)
        let hkRate = try XCTUnwrap(sm.sparseDepthRateMps)
        XCTAssertLessThan(hkRate, 0)
        // CM이 6.55 m(수심 있음) — 살아 있는 CM이 수심이다. 원천이 CM이 되고 전환 구간이 열린다.
        cm(sm, 6.55, .approachingMaxDepth, at: now.addingTimeInterval(-0.1))
        XCTAssertEqual(sm.currentDepthSource, .cm)
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion)
        XCTAssertNotNil(sm.sparseRateState.handoffStartedAt)
        XCTAssertEqual(try XCTUnwrap(sm.sparseDepthRateMps), hkRate, accuracy: 1e-9, "전환 직후가 HK 기준 속도가 아니다")
        XCTAssertEqual(sm.sparseRateState.lastCM?.depth ?? .nan, sm.correctedDepth(fromRawHK: 6.55), accuracy: 1e-9)
    }

    // CM 값이 한계에 고정되면(같은 값 셋) 측정 5 s 안의 더 깊은 HK가 수심이고 원천이 HK다. 고정이 풀리면 전환이 열린다.
    @MainActor
    func testAPinnedCoreMotionValueHandsTheDepthAndTheSourceToHealthKit() async throws {
        let (sm, cleanup) = try makeManager("pinned-yield")
        defer { cleanup() }
        let now = Date()
        func pegged(_ offset: Double) { cm(sm, 6.0, .pastMaxDepth, at: now.addingTimeInterval(offset), maximum: 6.0) }
        pegged(-1.5)                                                // 고정된 값의 첫 측정
        pegged(-0.2)                                                // 같은 값 둘 — 아직 고정이 아니다
        hk(sm, 6.5, measuredAt: now.addingTimeInterval(-1.4))
        XCTAssertEqual(sm.currentDepthSource, .cm, "시나리오 불성립: 고정 전에 HK가 이겼다")
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion)
        pegged(0.8)                                                 // 같은 값 셋 → 고정. 첫 측정(-1.5) 이후에 잰 HK(-1.4)가 6.0을 이긴다.
        XCTAssertEqual(sm.currentDepthSource, .hk, "시나리오 불성립: 고정된 CM 값이 더 깊은 HK에 양보하지 않았다")
        XCTAssertEqual(sm.sparseRateState.source, .healthKit, "HK가 수심인데 속도의 원천이 CM이다")
        // 다음 HK 수신(CM 옆, 고정된 채): 대역 수심을 다시 정하고 원천은 HK다.
        hk(sm, 6.8, measuredAt: now.addingTimeInterval(0.9))
        XCTAssertEqual(sm.rawDepth, 6.8, accuracy: 1e-9)
        XCTAssertEqual(sm.sparseRateState.source, .healthKit)
        // CM이 움직이면 고정이 풀리고 CM이 수심이다 — 전환이 열린다.
        cm(sm, 5.9, .approachingMaxDepth, at: now.addingTimeInterval(1.2))
        XCTAssertEqual(sm.currentDepthSource, .cm)
        XCTAssertEqual(sm.sparseRateState.source, .coreMotion)
        XCTAssertNotNil(sm.sparseRateState.handoffStartedAt)
    }

    // 다이브 끝의 수면: 마지막 수중 측정 둘이 HK 계단이면(CoreMotion이 침묵하는 얕은 물) 그 쌍의 속도가 붙잡힌다. 그 뒤 물 밖 보고(수심 없는
    // .notSubmerged)가 통합 시계를 살려 두는 동안에도 그 속도는 남지 않는다 — 남으면 수면에서 ASC RATE가 멈춘 값을 보이고,
    // 마지막 수심이 1.0~1.2 m면 상승 치명이 다이브 끝까지 되풀이된다.
    @MainActor
    func testAnOutOfWaterReportDropsTheMeasuredRate() async throws {
        let suiteName = "SparseAscentRateTests.surface.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func manager() -> DiveSensorManager {
            let sm = DiveSensorManager()
            sm.depthDiagnosticsDefaults = defaults
            sm.setDiveActive(true)
            sm.setScubaSurfaceExitTracking(true)
            return sm
        }
        func hkAgo(_ sm: DiveSensorManager, _ depth: Double, ago: Double) {
            sm.ingestHKDepth([HKDepthReading.builderReading(mostRecentMeters: depth, intervalEnd: Date().addingTimeInterval(-ago))!], via: .builder)
        }
        func notSubmerged(_ sm: DiveSensorManager) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: nil, state: .notSubmerged, maximumDepthMeters: 6, measuredAt: Date()))
        }
        func waitFor(_ condition: @autoclosure () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        // [1] 마지막 수중 측정이 수면대(0.4 m): 물 밖 보고가 오면 곧바로 끊는다.
        let shallow = manager()
        hkAgo(shallow, 2.8, ago: 8)
        hkAgo(shallow, 0.4, ago: 2)                                  // 6 s에 −2.4 m = −24 m/min
        XCTAssertEqual(try XCTUnwrap(shallow.sparseDepthRateMps, "시나리오 불성립: HK 쌍이 속도를 만들지 않았다") * 60, -24, accuracy: 2)
        notSubmerged(shallow)
        XCTAssertFalse(shallow.isStale, "시나리오 불성립: 물 밖 keep-alive가 시계를 찍지 않았다")
        XCTAssertNil(shallow.sparseDepthRateMps, "물 밖 보고 뒤에도 수중 마지막 쌍의 속도가 남았다 — 수면에서 ASC RATE가 멈춘다")
        XCTAssertEqual(shallow.sparseRateState, SparseAscentRate())
        // 다시 잠긴 첫 측정은 물 밖 시간을 건너 쌍을 만들지 않는다.
        hkAgo(shallow, 0.2, ago: 0)
        XCTAssertEqual(shallow.sparseDepthRateMps, 0, "물 밖 시간을 건넌 쌍이 속도를 만들었다")
        XCTAssertTrue(shallow.ascentRateUnknown)
        shallow.stopDiveWorkout()
        shallow.setDiveActive(false)

        // [2] 마지막 수중 측정이 1.1 m(필터가 0.6~1.2 m에 붙는 경우 — FSM이 .diving에 남고 알람이 평가된다).
        let stuck = manager()
        hkAgo(stuck, 2.8, ago: 8)
        hkAgo(stuck, 1.1, ago: 2)                                    // 6 s에 −1.7 m = −17 m/min
        let held = try XCTUnwrap(stuck.sparseDepthRateMps, "시나리오 불성립: HK 쌍이 속도를 만들지 않았다")
        XCTAssertLessThan(held * 60, -DiveThresholds.ascentAlarmCriticalMpm, "시나리오 불성립: 치명 대역의 속도가 아니다")
        NotificationCenter.default.post(name: .WaterSubmersionDidEnd, object: nil)
        notSubmerged(stuck)
        try await waitFor(stuck.scubaSurfaceExitEvidence)
        XCTAssertTrue(stuck.scubaSurfaceExitEvidence, "시나리오 불성립: 출수 증거가 서지 않았다")
        notSubmerged(stuck)
        XCTAssertFalse(stuck.isStale)
        XCTAssertNil(stuck.sparseDepthRateMps, "출수 뒤에도 17 m/min이 남았다 — 1.1 m에 붙은 수심 위에서 상승 치명이 되풀이된다")
        // 실제 코어 엔진: 붙잡힌 속도가 한 틱 엔진에 갔다가 끊긴다. 엔진은 틱 차분(수심이 멈췄으니 0)으로 돌아가
        // 몇 틱 안에 0으로 잦아들고, 상승 경보가 남지 않는다. 대조(붙잡힌 속도가 남는 경우)는 치명이 끝까지 서 있다.
        @MainActor func alarmedTicks(feed: (Int) -> Double?) -> (critical: [Int], lastRate: Double, anyAtEnd: Bool) {
            let engine = DiveCoreEngine()
            engine.reset()
            engine.resetAscentRate(initialDepth: 2.0)
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
            var now = start
            engine.alarmEngine.clock = { now }
            var critical: [Int] = []
            var last = CoreEngineOutput?.none
            for i in 1...20 {
                now = start.addingTimeInterval(Double(i))
                let out = engine.tick(input: engineInput(calcDepth: 1.1, sparse: feed(i), seconds: 600 + i))
                if out.activeAlarms.contains(where: { $0.type == .ascentRate && $0.level == .critical }) { critical.append(i) }
                last = out
            }
            return (critical, last?.ascentRate ?? .nan, last?.activeAlarms.contains { $0.type == .ascentRate } ?? true)
        }
        let after = stuck.sparseDepthRateMps
        let shipped = alarmedTicks { $0 == 1 ? held : after }
        XCTAssertEqual(shipped.lastRate, 0, accuracy: 1e-9, "수면에서 ASC RATE가 0으로 돌아오지 않는다")
        XCTAssertFalse(shipped.anyAtEnd, "수면에서 상승 경보가 남았다")
        XCTAssertLessThanOrEqual(shipped.critical.count, 4, "출수 뒤 상승 치명이 되풀이된다 — \(shipped.critical)")
        let control = alarmedTicks { _ in held }
        XCTAssertGreaterThanOrEqual(control.critical.count, 15, "대조: 붙잡힌 속도가 남아도 치명이 이어지지 않았다 — 이 단언이 결함을 보지 못한다")
        stuck.stopDiveWorkout()
        stuck.setDiveActive(false)
    }

    func testTheSensorManagerWiring() throws {
        let src = SourceContractText.compact(try source("watch Watch App/DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("private var measuredRateReading: SparseAscentRate.Reading { sparseAscentRate.reading(now: ProcessInfo.processInfo.systemUptime, depthHeld: isDepthHeld) }"),
                      "엔진에 넘기는 측정 속도가 '도착이 끊기면 모른다'를 거치지 않는다 — 멈춘 수심에 마지막 속도가 남는다")
        XCTAssertTrue(src.contains("var sparseDepthRateMps: Double? { measuredRateReading.rateMps }"))
        XCTAssertTrue(src.contains("var ascentRateUnknown: Bool { measuredRateReading.unknown }"))
        XCTAssertTrue(src.contains("var sparsePairRateMps: Double? { measuredRateReading.pairRateMps }"))
        XCTAssertTrue(src.contains("var isDepthHeld: Bool { if debugModeActive { return false } return timeSinceLastAcceptedDepthArrival > DepthAvailabilityPolicy.staleAfter }"),
                      "'도착이 끊겼다'가 마지막 수락 측정의 도착 시각으로 재지 않는다")
        XCTAssertTrue(src.contains("var timeSinceLastAcceptedDepthArrival: TimeInterval { max(0.0, ProcessInfo.processInfo.systemUptime - lastAcceptedDepthReceivedMonotonic) }"),
                      "도착 뒤 시간이 통합 시계와 섞였다 — 늦은 측정이 되감거나 물 밖 keep-alive가 줄인다")
        XCTAssertFalse(src.contains("isStale, held"), "측정 속도를 통합 시계 나이로 내린다")
        // 물 밖 keep-alive(수심 없는 .notSubmerged가 통합 시계를 찍는 자리)는 측정 상태를 끊는다.
        XCTAssertTrue(src.contains("lastDepthUpdateTime = Date() lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime sparseAscentRate.reset() } return }"),
                      "물 밖 keep-alive가 측정 상태를 끊지 않는다 — 수면에서 붙잡은 속도가 다이브 끝까지 남는다")
        // 비우는 곳: 세션 완전 초기화, 디버그 수심, 물 밖 keep-alive. 다이브 시작에는 비우지 않는다(Ready에서 이어지는 첫 계단이 틱 차분으로 읽힌다).
        XCTAssertEqual(src.components(separatedBy: "sparseAscentRate.reset()").count - 1, 3)
        let setActive = try XCTUnwrap(src.range(of: "func setDiveActive(_ active: Bool) {"))
        let afterSetActive = String(src[setActive.upperBound...])
        let setActiveEnd = try XCTUnwrap(afterSetActive.range(of: "func resetSensorState() {"))
        XCTAssertFalse(afterSetActive[..<setActiveEnd.lowerBound].contains("sparseAscentRate"), "다이브 시작이 측정 상태를 비운다")
        // 먹이는 곳: 새 HK 측정은 수신 경로의 헬퍼 하나가 열에 쌓고(수심을 누가 주든, 살아 있는 CM 옆의 keep-alive보다 앞), 원천은 수락 경로와
        // 고정된 CM의 keep-alive 재계산만 정한다. 원천을 틈새 크기로 가르는 호출은 없다.
        XCTAssertEqual(src.components(separatedBy: "sparseAscentRate.noteHKMeasurement(").count - 1, 1, "HK 측정을 열에 쌓는 곳이 헬퍼 하나가 아니다")
        XCTAssertEqual(src.components(separatedBy: "sparseAscentRate.noteCMOwnsDepth(").count - 1, 1, "CM 측정을 먹이는 곳이 수락 경로 하나가 아니다")
        XCTAssertEqual(src.components(separatedBy: "sparseAscentRate.noteHKOwnsDepth()").count - 1, 2, "HK를 원천으로 알리는 곳이 수락 경로와 고정된 CM의 keep-alive 둘이 아니다")
        XCTAssertTrue(src.contains("switch currentDepthSource { case .cm: sparseAscentRate.noteCMOwnsDepth(depth: depthFilter.correctedDepth(fromRaw: rawDepth), measuredAt: boundedDate, arrivedAt: ProcessInfo.processInfo.systemUptime) case .hk: sparseAscentRate.noteHKOwnsDepth() case .blend, .debug, .none: break }"),
                      "수락한 수심의 출처가 속도의 원천을 정하지 않는다")
        XCTAssertFalse(src.contains("cmGivesDepth"), "HK가 수심이 되는 길은 CM이 수심을 주지 않을 때뿐이다 — 수락 경로의 별도 판정이 돌아왔다")
        let ingestStart = try XCTUnwrap(src.range(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {"))
        let ingest = String(src[ingestStart.upperBound...])
        let feed = try XCTUnwrap(ingest.range(of: "noteHKMeasurementsForRate(readings, now: now)"))
        let keepAlive = try XCTUnwrap(ingest.range(of: "if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {"))
        XCTAssertLessThan(feed.lowerBound, keepAlive.lowerBound, "측정 열이 살아 있는 CM 옆의 keep-alive 뒤에서 쌓인다 — 그 구간의 HK 측정이 열에 들어가지 않는다")
        XCTAssertTrue(src.contains("private func noteHKMeasurementsForRate(_ readings: [HKDepthReading.Reading], now: Date) {"))
        // 엔진: 측정 속도가 있으면 그것이 상승속도다. 모름은 물속 다이브에서만 알린다.
        let core = SourceContractText.compact(try source("watch Watch App/DiveCoreEngine.swift"))
        XCTAssertTrue(core.contains("if let measuredRate = input.sparseDepthRateMps {") && core.contains("rawRate = measuredRate if input.ascentRateUnknown {")
                      && core.contains("} else { ascentRateRaw = rawRate ascentRate = abs(rawRate) < 0.03 ? 0.0 : rawRate }"),
                      "코어 엔진이 측정 속도를 상승속도로 쓰지 않는다")
        XCTAssertTrue(core.contains("ascentRateUnknown: input.isDiving && rateUnknown && !(input.calcDepth <= DiveThresholds.reDescentDepth),"),
                      "'모름' 표시가 물속(재하강 문턱 위)·다이브 중으로 한정되지 않는다 — 수면에서 '--'가 뜬다")
        // 속도를 모르는 동안 서 있는 경고·치명은 붙잡힌 마지막 속도로 유지된다(AscentAlarmHold) — 그 밖에는 종전 식 그대로다.
        XCTAssertTrue(core.contains("let alarmRateMps: Double = heldAlarmRateMps ?? ((rawRate < 0 && rawRate < ascentRate) ? rawRate : ascentRate)"))
        XCTAssertTrue(core.contains("ascentRate: alarmRateMps * 60.0,"), "알람이 이 속도를 받지 않는다")
        // 측정 속도에서 틱 차분으로 돌아오는 첫 틱은 차분을 읽지 않는다(필터가 마지막 계단을 따라가는 중).
        XCTAssertTrue(core.contains("rawRate = continuing ? ascentRate : tickRate"),
                      "측정 속도에서 돌아오는 첫 틱이 필터의 마지막 계단을 틱 차분으로 읽는다")
    }
}
