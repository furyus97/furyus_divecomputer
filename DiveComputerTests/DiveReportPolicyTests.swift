//
//  DiveReportPolicyTests.swift
//  DiveComputerTests
//
//  P1 재검증: synthetic 리포트 표시·집계 정책 단일 소스 검증.
//

import XCTest
@testable import DiveComputer

final class DiveReportPolicyTests: XCTestCase {

    private func makeReport(score: Int, profile: [DepthProfilePoint]?, avgHR: Double = 0) -> DiveReport {
        DiveReport(
            diveDate: Date(timeIntervalSince1970: 1_780_000_000),
            diveScore: score,
            summary: "t",
            stressZones: [],
            sacProfiles: [],
            riskTimeline: [],
            recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 18.5, duration: 2400, avgHR: avgHR, maxHR: 0,
            depthProfile: profile
        )
    }

    private var measured: DiveReport { makeReport(score: 92, profile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)]) }
    private var synthetic: DiveReport { makeReport(score: 88, profile: nil) }

    func testSyntheticDetection() {
        XCTAssertTrue(DiveReportPolicy.isSynthetic(synthetic))
        XCTAssertFalse(DiveReportPolicy.isSynthetic(measured))
    }

    /// 합성은 점수 자체를 표시하지 않는다 — 홈/목록/상세 공통 계약.
    func testDisplayableScoreHiddenForSynthetic() {
        XCTAssertNil(DiveReportPolicy.displayableScore(synthetic))
        XCTAssertEqual(DiveReportPolicy.displayableScore(measured), 92)
        XCTAssertNil(DiveReportPolicy.displayableScore(nil))
        // v2.1 (2026-09-22, 전체 점검): 실측 리포트의 0점은 점수다(감점이 100을 넘긴 다이브) — 숨기면 투데이가 그 전
        //   다이브의 좋은 점수를 최신처럼 보여준다. 이 줄의 기대값은 전에 nil이었고, 그것이 결함이었다(Audit21G2iosreportTests).
        XCTAssertEqual(DiveReportPolicy.displayableScore(makeReport(score: 0, profile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)])), 0,
                       "실측 0점이 숨겨진다")
    }

    // MARK: - v2.1 투데이 히어로의 평균 심박 (오너 결정 2026-09-22)

    /// 실측 리포트의 심박만 보인다. 합성 리포트의 심박은 측정값이 아니다(원칙 4) — 값이 있어도 숨긴다.
    func testAverageHRIsShownOnlyForMeasuredReports() {
        let profile = [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)]
        XCTAssertEqual(DiveReportPolicy.displayableAverageHR(makeReport(score: 92, profile: profile, avgHR: 78)), 78)
        XCTAssertNil(DiveReportPolicy.displayableAverageHR(makeReport(score: 88, profile: nil, avgHR: 78)),
                     "합성 리포트의 심박이 투데이에 측정값처럼 찍힌다")
        XCTAssertNil(DiveReportPolicy.displayableAverageHR(nil))
    }

    /// 0 이하는 '측정 안 됨'이다 — "0 bpm"을 값처럼 찍지 않는다. 표시는 반올림 정수.
    func testUnmeasuredHeartRateIsNotAValue() {
        let profile = [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)]
        XCTAssertNil(DiveReportPolicy.displayableAverageHR(makeReport(score: 92, profile: profile, avgHR: 0)))
        XCTAssertNil(DiveReportPolicy.displayableAverageHR(makeReport(score: 92, profile: profile, avgHR: -1)))
        XCTAssertEqual(DiveReportPolicy.displayableAverageHR(makeReport(score: 92, profile: profile, avgHR: 77.5)), 78)
        XCTAssertEqual(DiveReportPolicy.displayableAverageHR(makeReport(score: 92, profile: profile, avgHR: 77.4)), 77)
        // 점수가 0(미채점)이어도 심박은 측정값이다 — 점수 표시 조건과 묶이지 않는다.
        XCTAssertEqual(DiveReportPolicy.displayableAverageHR(makeReport(score: 0, profile: profile, avgHR: 80)), 80)
    }

    /// 합성은 평균·트렌드·기저 집계 입력에서 완전히 제외된다.
    func testScoringReportsExcludesSynthetic() {
        let filtered = DiveReportPolicy.scoringReports([measured, synthetic, measured, synthetic])
        XCTAssertEqual(filtered.count, 2)
        XCTAssertTrue(filtered.allSatisfy { !DiveReportPolicy.isSynthetic($0) })
    }

    /// 집계 시나리오: 합성 혼입 시 평균이 실측만으로 계산되는지.
    func testAverageAggregationUsesOnlyMeasured() {
        let reports = [makeReport(score: 90, profile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)]),
                       makeReport(score: 70, profile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)]),
                       makeReport(score: 10, profile: nil)]   // 합성 — 평균 오염 금지
        let scoring = DiveReportPolicy.scoringReports(reports)
        let avg = scoring.reduce(0) { $0 + $1.diveScore } / scoring.count
        XCTAssertEqual(avg, 80)
    }
}
