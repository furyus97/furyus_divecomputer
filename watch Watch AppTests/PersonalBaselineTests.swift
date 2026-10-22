//
//  PersonalBaselineTests.swift
//  watch Watch AppTests
//
//  Regression coverage for PersonalBaseline.update input-validity guards
//  (DiveAnalytics — same logic ships in the iPhone copy). These guards exist to
//  stop a single bad session from poisoning the exponential-moving-average baseline.
//
//  v2.0.1 (감사 3라운드, 오너 결정 #4): SAC는 독립 실측 표본만 학습한다(measuredSAC).
//  워치 생성부는 SPG 입력 수단이 없어 nil을 넘긴다 — 종전에는 baseline.avgSAC(자기 값)를 넣었다.
//

import XCTest
@testable import watch_Watch_App

final class PersonalBaselineTests: XCTestCase {

    /// A session that passes the maxDepth/duration guards (so we isolate the SAC/risk guards).
    /// v2.0.1: 인자는 이제 **실측** SAC(옵셔널)로 전달된다 — 라벨은 기존 호출부 호환을 위해 유지.
    private func validSession(avgSAC: Double? = 15, avgRiskIndex: Double = 25,
                              maxDepth: Double = 18, duration: TimeInterval = 2400,
                              baselineHR: Double = 70) -> DiveSessionSummary {
        DiveSessionSummary(maxDepth: maxDepth, duration: duration,
                           baselineHR: baselineHR, avgRiskIndex: avgRiskIndex, measuredSAC: avgSAC)
    }

    // MARK: - 10. Negative avgSAC → early return (baseline unchanged)

    func test10_negativeSAC_leavesBaselineUnchanged() {
        var b = PersonalBaseline()
        let before = b
        b.update(with: validSession(avgSAC: -1))
        XCTAssertEqual(b.diveCount, before.diveCount, "negative SAC must abort update before diveCount++")
        XCTAssertEqual(b.avgMaxDepth, before.avgMaxDepth, accuracy: 0)
        XCTAssertEqual(b.avgDuration, before.avgDuration, accuracy: 0)
        XCTAssertEqual(b.avgRiskIndex, before.avgRiskIndex, accuracy: 0)
        XCTAssertEqual(b.restingHR, before.restingHR, accuracy: 0)
    }

    func test10b_zeroSAC_isAccepted() {
        var b = PersonalBaseline()
        b.update(with: validSession(avgSAC: 0))   // 0 is the boundary (>= 0) → accepted
        XCTAssertEqual(b.diveCount, 1)
    }

    // MARK: - 11. Out-of-range avgRiskIndex → risk NOT blended, other fields still update

    func test11_outOfRangeRiskIndex_skipsRiskBlendButUpdatesRest() {
        var b = PersonalBaseline()
        let riskBefore = b.avgRiskIndex
        let depthBefore = b.avgMaxDepth
        // 150 is outside 0...100 → must be excluded from the EMA.
        b.update(with: validSession(avgRiskIndex: 150, maxDepth: 30))

        XCTAssertEqual(b.avgRiskIndex, riskBefore, accuracy: 0.0001,
                       "out-of-range risk index must NOT be blended into baseline")
        XCTAssertNotEqual(b.avgMaxDepth, depthBefore,
                          "other fields must still update even when risk is rejected")
        XCTAssertEqual(b.diveCount, 1, "the session still counts (only the risk blend is skipped)")
    }

    func test11b_negativeRiskIndex_alsoSkippedButRestUpdates() {
        var b = PersonalBaseline()
        let riskBefore = b.avgRiskIndex
        b.update(with: validSession(avgRiskIndex: -5))
        XCTAssertEqual(b.avgRiskIndex, riskBefore, accuracy: 0.0001)
        XCTAssertEqual(b.diveCount, 1)
    }

    func test11c_inRangeRiskIndex_isBlended() {
        var b = PersonalBaseline()
        let riskBefore = b.avgRiskIndex   // 25
        b.update(with: validSession(avgRiskIndex: 80))
        XCTAssertGreaterThan(b.avgRiskIndex, riskBefore,
                             "in-range risk index must move the baseline toward it")
    }

    // MARK: - 12. v2.0.1 (오너 결정 #4) — SAC 순환 절단

    /// (a) 워치 생성부가 넘기는 값(nil)으로 50회 — avgSAC는 비트 단위로 그대로, 표본 수 0.
    ///   다른 기저(심박·수심·시간·위험)는 매번 달라지는 세션으로 계속 움직여야 한다(루프가 실제로 돈다).
    func test12a_noMeasuredSAC_avgSACNeverMoves_over50Dives() {
        var b = PersonalBaseline()
        let start = b.avgSAC
        for i in 0..<50 {
            b.update(with: validSession(avgSAC: nil, avgRiskIndex: Double(20 + i % 30),
                                        maxDepth: Double(12 + i % 20), duration: TimeInterval(1800 + i * 30),
                                        baselineHR: Double(65 + i % 25)))
        }
        XCTAssertEqual(b.avgSAC.bitPattern, start.bitPattern, "실측 없이 avgSAC가 움직였다 — 자기 출력 표류")
        XCTAssertEqual(b.sacSampleCount, 0)
        XCTAssertEqual(b.diveCount, 50)
        XCTAssertNotEqual(b.avgMaxDepth, PersonalBaseline().avgMaxDepth, "루프가 다른 기저를 움직이지 않았다")
    }

    /// (b) 독립 실측 표본(평균 20 L/min)만 들어오면 기본값(15)과 무관하게 20 근처로 수렴한다.
    func test12b_measuredSamplesConvergeToTheirOwnMean() {
        var b = PersonalBaseline()
        let pattern: [Double] = [17, 23, 19, 21, 20]
        for i in 0..<50 { b.update(with: validSession(avgSAC: pattern[i % pattern.count])) }
        XCTAssertEqual(b.avgSAC, 20, accuracy: 1.5)
        XCTAssertEqual(b.sacSampleCount, 50)
    }

    /// 첫 실측 표본은 기본값을 대체한다 — 모집단 기본값이 개인 기준에 섞이지 않는다.
    func test12b2_firstMeasuredSampleSeedsTheBaseline() {
        var b = PersonalBaseline()
        b.update(with: validSession(avgSAC: 22))
        XCTAssertEqual(b.avgSAC, 22, accuracy: 1e-12)
        XCTAssertEqual(b.sacSampleCount, 1)
    }

    /// (c) 이상치 제외: 5 미만·40 초과는 학습하지 않고(세션은 센다), 음수는 세션 전체를 버린다. 경계 포함.
    func test12c_outliersAreExcluded() {
        var b = PersonalBaseline()
        b.update(with: validSession(avgSAC: 4.9))
        b.update(with: validSession(avgSAC: 40.1))
        XCTAssertEqual(b.avgSAC, 15, accuracy: 0, "범위 밖 SAC가 학습됐다")
        XCTAssertEqual(b.sacSampleCount, 0)
        XCTAssertEqual(b.diveCount, 2, "범위 밖 SAC여도 다른 기저 학습은 한다")

        b.update(with: validSession(avgSAC: -3))
        XCTAssertEqual(b.diveCount, 2, "음수 SAC는 세션 전체를 버린다")

        b.update(with: validSession(avgSAC: 5))
        b.update(with: validSession(avgSAC: 40))
        XCTAssertEqual(b.sacSampleCount, 2, "경계값 5·40은 표본이다")
    }

    /// (d) 구 저장본(sacSampleCount 키 없음)도 디코드된다 — 실패하면 load()가 학습된 기저를 초기화한다.
    func test12d_oldPersistedJSONWithoutSampleCountStillDecodes() throws {
        let old = #"{"restingHR":68,"avgSAC":15,"avgMaxDepth":22,"avgDuration":2700,"avgRiskIndex":30,"diveCount":12,"sacShallow":14,"sacMid":16,"sacDeep":19,"sacVeryDeep":22}"#
        let b = try JSONDecoder().decode(PersonalBaseline.self, from: Data(old.utf8))
        XCTAssertEqual(b.diveCount, 12)
        XCTAssertEqual(b.restingHR, 68, accuracy: 0)
        XCTAssertEqual(b.sacSampleCount, 0)

        var n = b
        n.update(with: validSession(avgSAC: 21))
        let back = try JSONDecoder().decode(PersonalBaseline.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back.sacSampleCount, 1, "새 키가 왕복에서 살아남아야 한다")
    }

    /// 워치 생성부는 자기 baseline.avgSAC를 다시 넣지 않는다(nil). 소스 계약.
    func test12e_watchCallSitePassesNoMeasuredSAC() throws {
        let src = try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveMainView.swift"),
                             encoding: .utf8)
        XCTAssertFalse(src.contains("avgSAC: baseline.avgSAC"), "워치가 자기 SAC를 자기에게 되먹인다")
        XCTAssertTrue(src.contains("measuredSAC: nil"), "워치 생성부는 실측 SAC가 없다(nil)")
    }

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
}
