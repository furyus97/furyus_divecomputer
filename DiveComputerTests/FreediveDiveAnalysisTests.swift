//
//  FreediveDiveAnalysisTests.swift
//  DiveComputerTests
//
//  2.2 (2026-09) 프리다이빙 로그 상세의 잠수별 분석 — 계산을 손으로 푼 픽스처로 고정한다.
//  핵심은 **시각으로 잰다**는 것: 샘플 간격이 고르지 않은 픽스처에서 인덱스를 초로 읽는 순진한 계산과
//  다른 답이 나와야 한다. 경계 시각은 두 샘플 사이 선형 보간이다(FreediveDiveAnalysis 머리 주석).
//

import XCTest
@testable import DiveComputer

@MainActor
final class FreediveDiveAnalysisTests: XCTestCase {

    private typealias A = FreediveDiveAnalysis
    private typealias Pt = FreediveDiveAnalysis.Point

    private func pts(_ pairs: [(Double, Double)]) -> [Pt] { pairs.map { Pt(t: $0.0, depth: $0.1) } }

    private func sub(_ index: Int, samples: [Double]?, duration: TimeInterval, maxDepth: Double? = nil,
                     incomplete: Bool = false) -> FreediveSubDive {
        var s = FreediveSubDive(index: index, maxDepth: maxDepth ?? (samples?.max() ?? 0), duration: duration,
                                surfaceIntervalBefore: 0)
        s.depthSamples = samples
        s.incomplete = incomplete ? true : nil
        return s
    }

    private func freediveLog(tag: String?, maxDepth: Double, subs: [FreediveSubDive]) -> DiveLog {
        var log = DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: maxDepth, avgDepth: 0,
                          duration: subs.reduce(0) { $0 + $1.duration }, avgSAC: 0, startBar: 0, endBar: 0,
                          tankConfig: TankConfig(), diveMode: .freedive)
        log.freediveDiscipline = tag
        log.freediveSubDives = subs
        return log
    }

    // MARK: - 고르지 않은 간격

    /// 최대 20 m → 바닥 구간 18 m 이상. 손으로 푼 값:
    ///   진입 = 6 + (18−12)/(19−12)·4 = 9.428571 s, 이탈 = 13 + (19.5−18)/(19.5−17)·4 = 15.4 s,
    ///   수면(0.5 m) = 24 + (2−0.5)/(2−0.2)·1 = 24.833333 s.
    ///   하강 = (18−1)/9.428571 = 1.803030 m/s, 상승 = (18−0.5)/(24.833333−15.4) = 1.855124 m/s, 바닥 = 5.971429 s.
    func testUnevenSpacingUsesSampleTimesNotIndices() throws {
        let fixture: [(Double, Double)] = [(0, 1.0), (2, 4.0), (3, 6.0), (6, 12.0), (10, 19.0), (12, 20.0),
                                           (13, 19.5), (17, 17.0), (20, 10.0), (24, 2.0), (25, 0.2)]
        let m = try XCTUnwrap(A.depthMetrics(points: pts(fixture)))
        XCTAssertEqual(m.turnDepth, 20, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.descentSpeed), 17.0 / (6 + 24.0 / 7), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.ascentSpeed), 17.5 / (24 + 1.5 / 1.8 - 15.4), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.bottomTime), 15.4 - (6 + 24.0 / 7), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.descentSpeed), 1.803030, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(m.ascentSpeed), 1.855124, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(m.bottomTime), 5.971429, accuracy: 1e-5)

        // 같은 수심을 인덱스(=1초 간격)로 읽으면 전혀 다른 답이 나온다 — 이 픽스처가 간격을 실제로 시험한다는 증거.
        let byIndex = try XCTUnwrap(A.depthMetrics(points: fixture.enumerated().map { Pt(t: Double($0.offset), depth: $0.element.1) }))
        XCTAssertGreaterThan(abs(try XCTUnwrap(byIndex.descentSpeed) - (try XCTUnwrap(m.descentSpeed))), 1.0)
    }

    func testInputOrderDoesNotMatter() throws {
        let fixture: [(Double, Double)] = [(0, 1.0), (2, 4.0), (3, 6.0), (6, 12.0), (10, 19.0), (12, 20.0),
                                           (13, 19.5), (17, 17.0), (20, 10.0), (24, 2.0), (25, 0.2)]
        XCTAssertEqual(A.depthMetrics(points: pts(fixture.reversed())), A.depthMetrics(points: pts(fixture)))
    }

    // MARK: - 모르는 것은 지어내지 않는다

    /// 바닥 구간에서 끝난 기록(센서 상실) — 상승·바닥 시간은 nil, 하강은 계산.
    func testProfileEndingAtDepthHasNoAscentOrBottomTime() throws {
        let m = try XCTUnwrap(A.depthMetrics(points: pts([(0, 1), (1, 5), (2, 10), (3, 15), (4, 20), (5, 19.5)])))
        XCTAssertNil(m.ascentSpeed)
        XCTAssertNil(m.bottomTime)
        XCTAssertEqual(try XCTUnwrap(m.descentSpeed), 17.0 / 3.6, accuracy: 1e-9)   // 진입 = 3 + (18−15)/5 = 3.6 s
    }

    /// 바닥 구간에서 시작한 기록(재개된 잠수) — 하강·바닥 시간은 nil, 상승은 계산.
    func testProfileStartingAtDepthHasNoDescentOrBottomTime() throws {
        let m = try XCTUnwrap(A.depthMetrics(points: pts([(0, 19), (1, 20), (2, 17), (4, 9), (6, 1), (7, 0.1)])))
        XCTAssertNil(m.descentSpeed)
        XCTAssertNil(m.bottomTime)
        // 이탈 = 1 + (20−18)/(20−17)·1 = 1.666667, 수면 = 6 + (1−0.5)/(1−0.1)·1 = 6.555556
        XCTAssertEqual(try XCTUnwrap(m.ascentSpeed), 17.5 / (6 + 0.5 / 0.9 - (1 + 2.0 / 3.0)), accuracy: 1e-9)
    }

    func testTooShallowOrTooFewSamplesGiveNoAnalysis() {
        XCTAssertNil(A.depthMetrics(points: pts([(0, 0.5), (1, 1.2), (2, 0.4)])), "최대 1.5 m 미만")
        XCTAssertNil(A.depthMetrics(points: pts([(0, 10)])), "샘플 하나")
        XCTAssertNil(A.depthMetrics(points: []))
        XCTAssertNil(A.depthMetrics(points: pts([(0, .nan), (1, .nan)])))
    }

    /// 1초 미만 구간은 속도로 보지 않는다(보간 잡음을 속도로 부풀리지 않게).
    func testSubSecondLegsAreNotSpeeds() throws {
        let m = try XCTUnwrap(A.depthMetrics(points: pts([(0, 2.0), (0.4, 10), (0.8, 10.2), (1.2, 0.3)])))
        XCTAssertNil(m.descentSpeed)
        XCTAssertNil(m.ascentSpeed)
    }

    func testCrossingTimeInterpolates() {
        XCTAssertEqual(A.crossingTime(Pt(t: 10, depth: 4), Pt(t: 14, depth: 12), level: 6), 11, accuracy: 1e-9)
        XCTAssertEqual(A.crossingTime(Pt(t: 10, depth: 12), Pt(t: 14, depth: 4), level: 6), 13, accuracy: 1e-9)
        XCTAssertEqual(A.crossingTime(Pt(t: 10, depth: 5), Pt(t: 14, depth: 5), level: 5), 14, "같은 수심 — 뒤 샘플 시각")
    }

    // MARK: - 시간축(빠진 틱)

    func testTimelineKeepsOneHertzForANormalDive() {
        // 정상 잠수: 샘플은 잠수 시간 + 1~2개(시작 sustain·수면 sustain).
        for duration in [30.0, 29.0, 28.0] {
            let tl = A.timeline(samples: Array(repeating: 5, count: 31), duration: duration)
            XCTAssertFalse(tl.resampled, "duration \(duration)")
            XCTAssertEqual(tl.points.last?.t, 30)
        }
    }

    func testTimelineSpreadsSamplesWhenTicksWereMissed() {
        let tl = A.timeline(samples: Array(repeating: 5, count: 31), duration: 60)
        XCTAssertTrue(tl.resampled)
        XCTAssertEqual(tl.points[1].t, 2, accuracy: 1e-9)
        XCTAssertEqual(tl.points.last?.t ?? 0, 60, accuracy: 1e-9)
    }

    func testTimelineNeverStretchesATruncatedBuffer() {
        let tl = A.timeline(samples: Array(repeating: 5, count: A.watchSampleCapacity), duration: 1500)
        XCTAssertFalse(tl.resampled, "1,200 상한에 닿은 버퍼는 앞부분이 잘린 것 — 펼치면 틀린다")
        XCTAssertEqual(tl.points.last?.t, Double(A.watchSampleCapacity - 1))
        XCTAssertFalse(A.timeline(samples: [5], duration: 10).resampled)
    }

    // MARK: - 세션

    /// #1 완료(프로파일) · #2 끊김(더 깊음) · #3 완료(프로파일 없음). **평균**은 완료된 잠수만, **최고 턴**은 전부 —
    ///   같은 화면의 히어로·세션 요약이 끊긴 잠수를 포함한 최댓값을 쓴다(2.2 리뷰: 같은 라벨에 다른 값이 찍혔다).
    ///   #1: 진입 4.0 s(샘플이 정확히 9.0), 이탈 7.0 s, 수면 9 + 2.5/2.7 s → 하강 2.0, 상승 8.5/2.925926, 바닥 3.0.
    func testDepthSessionAveragesCompleteDivesButTakesTheDeepestOfAll() throws {
        let s1 = sub(1, samples: [1, 3, 5, 7, 9, 10, 10, 9, 6, 3, 0.3], duration: 10)
        let s2 = sub(2, samples: [2, 8, 16, 22], duration: 3, incomplete: true)
        let s3 = sub(3, samples: nil, duration: 50, maxDepth: 15)
        let session = A.depthSession([s3, s1, s2])
        XCTAssertEqual(session.rows.map(\.index), [1, 2, 3], "행은 번호 순서, 끊긴 잠수도 보인다")
        XCTAssertEqual(session.rows[1].incomplete, true)
        XCTAssertNil(session.rows[2].metrics, "프로파일 없는 잠수는 속도 없음")
        XCTAssertEqual(session.deepestTurn, 22, "끊긴 #2의 관측 최대 수심 — 히어로의 최대 수심과 같은 값")
        XCTAssertEqual(session.deepestTurn, [s1, s2, s3].map(\.maxDepth).max(), "세션 요약(모든 서브잠수의 최댓값)과 같다")
        XCTAssertEqual(try XCTUnwrap(session.averageTurn), 12.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageDuration), 30, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageDescent), 2.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageAscent), 8.5 / (9 + 2.5 / 2.7 - 7), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageBottom), 3.0, accuracy: 1e-9)
        XCTAssertFalse(session.anyResampled)
    }

    func testDepthSessionFlagsResampledDives() {
        let samples = (0...20).map { i -> Double in i <= 10 ? Double(i) * 2 : Double(20 - i) * 2 + 0.1 }
        let session = A.depthSession([sub(1, samples: samples, duration: 40)])
        XCTAssertTrue(session.anyResampled)
        XCTAssertEqual(session.rows.first?.resampled, true)
    }

    // MARK: - STA

    /// 최장은 모든 홀드(히어로 'Longest hold'와 같은 값 — 폭주한 타이머의 20:00도 거기 찍힌다), 평균은 완료된 홀드만.
    func testHoldSummaryAveragesCompleteHoldsButTakesTheLongestOfAll() throws {
        let subs = [sub(1, samples: nil, duration: 120), sub(2, samples: nil, duration: 150),
                    sub(3, samples: nil, duration: 1200, incomplete: true)]
        let h = A.holdSummary(subs)
        XCTAssertEqual(h.longest, 1200)
        XCTAssertEqual(h.longest, subs.map(\.duration).max(), "로그 상세 세션 요약(subs.map(\\.duration).max())과 같은 값")
        XCTAssertEqual(try XCTUnwrap(h.average), 135, accuracy: 1e-9, "평균은 끊긴 홀드를 뺀다(각주 note_incomplete)")
        XCTAssertNil(A.holdSummary([]).longest)
    }

    // MARK: - DYN

    private func dyn(_ index: Int, laps: Int?, poolMeters: Double?, yards: Bool, duration: TimeInterval,
                     distance: Double? = nil) -> FreediveSubDive {
        var s = FreediveSubDive(index: index, maxDepth: 1.2, duration: duration, surfaceIntervalBefore: 0)
        s.lapCount = laps
        s.poolLength = poolMeters
        s.poolIsYards = yards ? true : nil
        s.distance = distance ?? laps.flatMap { l in poolMeters.map { Double(l) * $0 } }
        return s
    }

    /// 25 yd 풀(22.86 m 저장): 3랩 = 75 yd / 90 s → 페이스 60 s/50 yd, 4랩 = 100 yd / 110 s → 55 s.
    ///   평균 페이스는 거리 가중: 200 s / (175/50) = 57.142857 s. 랩 없는 잠수·구버전 목표값은 제외.
    func testDynamicSessionRespectsYardPoolsAndWeighsPaceByDistance() throws {
        let yard = 25 * 0.9144
        let session = A.dynamicSession([
            dyn(1, laps: 3, poolMeters: yard, yards: true, duration: 90),
            dyn(2, laps: 4, poolMeters: yard, yards: true, duration: 110),
            dyn(3, laps: nil, poolMeters: nil, yards: true, duration: 80),
            dyn(4, laps: nil, poolMeters: nil, yards: false, duration: 95, distance: 75),   // 구버전 '목표값'
        ])
        XCTAssertTrue(session.unitIsYards)
        XCTAssertEqual(try XCTUnwrap(session.rows[0].distance), 75, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.rows[0].pacePer50), 60, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.rows[1].pacePer50), 55, accuracy: 1e-9)
        XCTAssertNil(session.rows[2].distance)
        XCTAssertNil(session.rows[3].distance, "랩 없는 distance는 실측이 아니다")
        XCTAssertEqual(try XCTUnwrap(session.longestDistance), 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageDistance), 87.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.bestPacePer50), 55, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averagePacePer50), 200 / 3.5, accuracy: 1e-9)
    }

    /// 최장 거리는 모든 잠수(히어로·세션 요약과 같은 값), 평균·최고 페이스는 완료된 잠수만 — 끊긴 잠수는 시간이 잘려
    ///   페이스가 실제보다 빠를 수 있다(거짓 '최고'). DYN 각주 note_incomplete_pace가 그렇게 말한다.
    func testDynamicSessionTakesTheLongestOfAllButPaceFromCompleteDives() throws {
        var cut = dyn(2, laps: 6, poolMeters: 25, yards: false, duration: 60)   // 150 m / 60 s — 잘린 시간이면 거짓 최고
        cut.incomplete = true
        let session = A.dynamicSession([dyn(1, laps: 4, poolMeters: 25, yards: false, duration: 100), cut])
        XCTAssertEqual(try XCTUnwrap(session.longestDistance), 150, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageDistance), 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.bestPacePer50), 50, accuracy: 1e-9, "끊긴 잠수의 20 s/50 m는 최고가 아니다")
        XCTAssertEqual(try XCTUnwrap(session.averagePacePer50), 50, accuracy: 1e-9)
    }

    func testDynamicSessionInMetres() throws {
        let session = A.dynamicSession([dyn(1, laps: 2, poolMeters: 25, yards: false, duration: 50)])
        XCTAssertFalse(session.unitIsYards)
        XCTAssertEqual(try XCTUnwrap(session.rows[0].distance), 50, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.rows[0].pacePer50), 50, accuracy: 1e-9)
        XCTAssertNil(A.dynamicSession([]).longestDistance)
    }

    // MARK: - 표시

    func testFormattingFollowsUnits() {
        XCTAssertEqual(FreediveAnalysisFormat.speedText(1.0, unit: .meters), "\(UnitConversion.decimal(1.0, fractionDigits: 1)) m/s")
        XCTAssertEqual(FreediveAnalysisFormat.speedText(1.0, unit: .feet), "\(UnitConversion.decimal(3.28084, fractionDigits: 1)) ft/s")
        XCTAssertEqual(FreediveAnalysisFormat.speedText(nil, unit: .meters), "—")
        XCTAssertEqual(FreediveAnalysisFormat.paceText(60, isYards: true), "1:00 /50 yd")
        XCTAssertEqual(FreediveAnalysisFormat.paceText(57.142857, isYards: false), "0:57 /50 m")
        XCTAssertEqual(FreediveAnalysisFormat.paceText(nil, isYards: false), "—")
        XCTAssertEqual(FreediveAnalysisFormat.distanceText(75.0000001, isYards: true), "75 yd")
        XCTAssertEqual(FreediveAnalysisFormat.clock(5.97), "0:06")
        XCTAssertEqual(FreediveAnalysisFormat.clock(nil), "—")
        XCTAssertEqual(FreediveAnalysisFormat.depthText(20, unit: .feet), UnitConversion.formatDepth(20, unit: .feet))
        // 시간축을 펼친 잠수의 값은 ≈로 표시 — 값이 없는 칸('—')에는 붙이지 않는다.
        XCTAssertEqual(FreediveAnalysisFormat.estimated("0.6 m/s", true), "≈0.6 m/s")
        XCTAssertEqual(FreediveAnalysisFormat.estimated("0.6 m/s", false), "0.6 m/s")
        XCTAssertEqual(FreediveAnalysisFormat.estimated("—", true), "—")
        // 표 칸은 숫자만, 단위는 열 머리(리뷰 — 칸마다 단위를 붙이면 네 열에서 잘린다).
        XCTAssertEqual(FreediveAnalysisFormat.speedValue(1.0, unit: .feet), UnitConversion.decimal(3.28084, fractionDigits: 1))
        XCTAssertEqual(FreediveAnalysisFormat.speedUnit(.feet), "ft/s")
        XCTAssertEqual(FreediveAnalysisFormat.depthValue(32.44, unit: .meters), UnitConversion.decimal(32.44, fractionDigits: 1))
        XCTAssertEqual(FreediveAnalysisFormat.depthValue(30, unit: .feet), "98")
        XCTAssertEqual(FreediveAnalysisFormat.depthValue(0, unit: .meters), "—")
        XCTAssertEqual(FreediveAnalysisFormat.distanceValue(75.0000001), "75")
        XCTAssertEqual(FreediveAnalysisFormat.paceValue(57.142857), "0:57")
        XCTAssertEqual(FreediveAnalysisFormat.paceUnit(isYards: true), "/50 yd")
        XCTAssertEqual(FreediveAnalysisFormat.withUnit("0:57", "/50 yd"), "0:57 /50 yd")
        XCTAssertEqual(FreediveAnalysisFormat.withUnit("—", "m/s"), "—", "값이 없으면 단위도 없다")
        XCTAssertEqual(FreediveAnalysisFormat.withUnit("0:12", nil), "0:12")
    }

    func testKindFollowsTheLogTagFirst() {
        let depthSub = sub(1, samples: [1, 10, 1], duration: 20)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: "CWT", maxDepth: 10, subs: [depthSub])), .depth)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: "FIM", maxDepth: 10, subs: [depthSub])), .depth)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: "STA", maxDepth: 0, subs: [])), .staticApnea)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: "DNF", maxDepth: 1.8, subs: [depthSub])), .dynamic,
                       "Ultra가 잡은 풀 수심 1.8 m가 DNF를 수심 종목으로 만들지 않는다")
        // 태그 없는 구 로그 — 데이터로.
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: nil, maxDepth: 10, subs: [depthSub])), .depth)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(tag: nil, maxDepth: 0, subs: [])), .staticApnea)
        XCTAssertEqual(FreediveAnalysisFormat.kind(for: freediveLog(
            tag: nil, maxDepth: 1, subs: [dyn(1, laps: 2, poolMeters: 25, yards: false, duration: 50)])), .dynamic)
    }
}
