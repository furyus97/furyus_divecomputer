//
//  DiveAnalyticsTests.swift
//  DiveComputerTests
//
//  Regression coverage for the iPhone-side dive analytics:
//    • PersonalBaseline.update input-validity guards (SAC / risk-index).
//    • The NDL-approach penalty sub-minute rounding fix — exercised through the
//      *public* DiveAnalysisEngine.analyze(...) → scoreBreakdown path (the private
//      computeScoreBreakdown is not directly callable, but its result is observable
//      in the returned report's ndl_approach breakdown item).
//

import XCTest
@testable import DiveComputer

final class DiveAnalyticsTests: XCTestCase {

    // MARK: - PersonalBaseline guards (iOS copy)

    /// v2.0.1 (오너 결정 #4): 인자는 이제 **실측** SAC(옵셔널)로 전달된다 — 라벨은 기존 호출부 호환을 위해 유지.
    private func validSession(avgSAC: Double? = 15, avgRiskIndex: Double = 25,
                              maxDepth: Double = 18, duration: TimeInterval = 2400,
                              baselineHR: Double = 70) -> DiveSessionSummary {
        DiveSessionSummary(maxDepth: maxDepth, duration: duration,
                           baselineHR: baselineHR, avgRiskIndex: avgRiskIndex, measuredSAC: avgSAC)
    }

    func test10_negativeSAC_leavesBaselineUnchanged() {
        var b = PersonalBaseline()
        let before = b
        b.update(with: validSession(avgSAC: -1))
        XCTAssertEqual(b.diveCount, before.diveCount, "negative SAC must abort update before diveCount++")
        XCTAssertEqual(b.avgMaxDepth, before.avgMaxDepth, accuracy: 0)
        XCTAssertEqual(b.avgRiskIndex, before.avgRiskIndex, accuracy: 0)
    }

    func test11_outOfRangeRiskIndex_skipsRiskBlendButUpdatesRest() {
        var b = PersonalBaseline()
        let riskBefore = b.avgRiskIndex
        let depthBefore = b.avgMaxDepth
        b.update(with: validSession(avgRiskIndex: 150, maxDepth: 30))
        XCTAssertEqual(b.avgRiskIndex, riskBefore, accuracy: 0.0001,
                       "out-of-range risk index must NOT be blended")
        XCTAssertNotEqual(b.avgMaxDepth, depthBefore,
                          "other fields must still update when risk is rejected")
        XCTAssertEqual(b.diveCount, 1)
    }

    // MARK: - 12. NDL-approach penalty sub-minute rounding

    /// Build a synthetic 1Hz dive whose NDL sits in the (0, 5) "approach" band for
    /// `lowSeconds` seconds out of `total`. The rest of the dive is benign.
    private func diveSamples(total: Int, lowSeconds: Int) -> [DiveSample] {
        var out: [DiveSample] = []
        out.reserveCapacity(total)
        for i in 0..<total {
            let inLowBand = i < lowSeconds
            out.append(DiveSample(
                timestamp: TimeInterval(i),
                depth: 25,
                heartRate: 80,
                temperature: 24,
                heading: 0,
                ascentRate: 0,
                ndl: inLowBand ? 3 : 20,   // 3 < 5 → NDL-approach band; 20 → safe
                ceiling: 0,
                tissueLoad: 0.5
            ))
        }
        return out
    }

    private func ndlBreakdownCount(_ report: DiveReport) -> Int? {
        report.scoreBreakdown.first { $0.labelKey == "breakdown.ndl_approach" }?.count
    }

    /// 90 seconds in the NDL band must round to 2 minutes (90+30)/60, NOT truncate to 1.
    /// This is the regression: the old `.count / 60` integer-truncated sub-minute exposure.
    func test12_ndlPenalty_90sRoundsToTwoMinutes() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())
        let report = engine.analyze(samples: diveSamples(total: 300, lowSeconds: 90),
                                    diveDate: Date(), surfaceIntervalHours: 24)
        let count = ndlBreakdownCount(report)
        XCTAssertNotNil(count, "an NDL-approach breakdown item should be present for a 90s exposure")
        XCTAssertEqual(count, 2, "90s NDL exposure must round to 2 minutes, not truncate to 1")
    }

    /// A short 20-second exposure (< 30s) still rounds down to 0 → no penalty item.
    func test12b_ndlPenalty_under30sRoundsToZero_noItem() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())
        let report = engine.analyze(samples: diveSamples(total: 300, lowSeconds: 20),
                                    diveDate: Date(), surfaceIntervalHours: 24)
        XCTAssertNil(ndlBreakdownCount(report),
                     "a sub-30s NDL exposure rounds to 0 minutes → no NDL penalty item")
    }

    /// A 150-second exposure rounds to 3 minutes (150+30)/60.
    func test12c_ndlPenalty_150sRoundsToThreeMinutes() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())
        let report = engine.analyze(samples: diveSamples(total: 400, lowSeconds: 150),
                                    diveDate: Date(), surfaceIntervalHours: 24)
        XCTAssertEqual(ndlBreakdownCount(report), 3, "150s NDL exposure must round to 3 minutes")
    }

    // MARK: - 13. v2.0.1 (감사 3라운드, F062/F084) — SAC 추정은 표면 환산을 한 번만 한다

    /// 두 수심 구간(5 m, 25 m)을 같은 심박으로 10분씩.
    private func twoBandSamples(shallowHR: Int = 80, deepHR: Int = 80) -> [DiveSample] {
        (0..<1200).map { i in
            let deep = i >= 600
            return DiveSample(timestamp: TimeInterval(i), depth: deep ? 25 : 5,
                              heartRate: deep ? deepHR : shallowHR, temperature: 24, heading: 0,
                              ascentRate: 0, ndl: 30, ceiling: 0, tissueLoad: 0.3)
        }
    }

    /// baseline.avgSAC는 이미 '표면 환산 L/min'이다. 심박이 기저와 같으면 구간 추정도 그 값이어야 한다 —
    /// 종전에는 (1 + 수심/10)으로 한 번 더 나눠 5 m는 10.0, 25 m는 4.3→클램프 5.0이 됐다.
    func test13_sacEstimateIsNotDividedByAmbientPressureAgain() throws {
        let base = PersonalBaseline()
        let report = DiveAnalysisEngine(baseline: base)
            .analyze(samples: twoBandSamples(), diveDate: Date(), surfaceIntervalHours: 24)
        let shallow = try XCTUnwrap(report.sacProfiles.first { $0.depthBand == .shallow })
        let deep = try XCTUnwrap(report.sacProfiles.first { $0.depthBand == .deep })

        XCTAssertEqual(shallow.estimatedSAC, base.avgSAC, accuracy: 1e-9,
                       "같은 심박이면 5 m 구간 추정 = 기저 표면 SAC (÷1.5 이중 환산 금지)")
        XCTAssertEqual(deep.estimatedSAC, base.avgSAC, accuracy: 1e-9,
                       "같은 심박이면 25 m 구간 추정 = 기저 표면 SAC (÷3.5 이중 환산 금지)")
        XCTAssertNotEqual(deep.estimatedSAC, 5.0, "깊은 구간이 하한 클램프에 붙으면 이중 환산이 돌아온 것이다")
    }

    /// 심박 비율 항은 그대로 살아 있어야 한다 — 수심 인자만 뺐다.
    func test13b_heartRateRatioStillScalesTheEstimate() throws {
        let base = PersonalBaseline()
        let report = DiveAnalysisEngine(baseline: base)
            .analyze(samples: twoBandSamples(shallowHR: 80, deepHR: 100), diveDate: Date(),
                     surfaceIntervalHours: 24)
        let deep = try XCTUnwrap(report.sacProfiles.first { $0.depthBand == .deep })
        // 기저 HR = 처음 300초(전부 80 bpm).
        XCTAssertEqual(deep.estimatedSAC, base.avgSAC * pow(100.0 / 80.0, 0.8), accuracy: 1e-9)
    }

    // MARK: - 14. v2.0.1 (감사 3라운드, 오너 결정 #4) — PersonalBaseline SAC 순환 절단
    //
    //   종전 흐름: baseline.avgSAC → computeSACProfiles 추정 → report.sacProfiles → 요약 SAC → update(with:).
    //   이제 요약은 iPhoneDiveViewModel의 순수 함수 두 개(baselineSessionSummary, measuredSACForBaseline)가
    //   만들고 handleNewReport는 그 둘만 호출한다(14f가 고정). 아래 루프는 그 production 경로를 그대로 돈다.

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    /// 초반 5분 5 m·HR 70, 이후 25분 25 m·HR 110. 깊은 구간 추정이 기준의 약 1.44배가 되므로
    /// 추정이 학습으로 새어 들어가면 매 다이브 위로 표류한다.
    private func stressedDiveSamples() -> [DiveSample] {
        (0..<1800).map { i in
            let deep = i >= 300
            return DiveSample(timestamp: TimeInterval(i), depth: deep ? 25 : 5,
                              heartRate: deep ? 110 : 70, temperature: 22, heading: 0,
                              ascentRate: 0, ndl: 30, ceiling: 0, tissueLoad: 0.3)
        }
    }

    /// 리포트와 매칭되는 스쿠버 로그. measuredSAC가 있으면 그 SAC가 나오게 SPG 압력을 역산해 '사용자 입력'으로 둔다.
    /// 없으면 앱 추정 압력(200→60 bar)만 가진 평범한 로그다.
    private func matchingLog(for report: DiveReport, measuredSAC: Double?) -> DiveLog {
        var tank = TankConfig()
        tank.volumeLiters = 12
        var log = DiveLog(date: report.diveDate, maxDepth: report.maxDepth, avgDepth: 20,
                          duration: report.duration, avgSAC: 17, startBar: 200, endBar: 60, tankConfig: tank)
        if let sac = measuredSAC {
            let usedBar = sac * (1 + 20.0 / 10) * (report.duration / 60) / tank.volumeLiters
            log.startBar = 220
            log.endBar = 220 - usedBar
            log.pressureUserEntered = true
        }
        return log
    }

    /// production 경로 한 바퀴: 현재 baseline으로 실제 엔진이 리포트 → VM 헬퍼가 요약 → update.
    private func runDive(_ b: inout PersonalBaseline, index i: Int, measuredSAC: Double?) -> DiveReport {
        let date = t0.addingTimeInterval(Double(i) * 86_400)
        let report = DiveAnalysisEngine(baseline: b)
            .analyze(samples: stressedDiveSamples(), diveDate: date, surfaceIntervalHours: 24)
        let logs = [matchingLog(for: report, measuredSAC: measuredSAC)]
        let summary = iPhoneDiveViewModel.baselineSessionSummary(
            for: report,
            measuredSAC: iPhoneDiveViewModel.measuredSACForBaseline(matching: report, logs: logs),
            fallbackRestingHR: b.restingHR)
        b.update(with: summary)
        return report
    }

    /// (a) SPG 입력 없는 50회 — 리포트 추정이 기준과 달라도 avgSAC는 비트 단위로 그대로, 표본 수 0.
    func test14a_estimatedSACNeverReentersBaseline_50Dives() {
        var b = PersonalBaseline()
        let start = b.avgSAC
        var last: DiveReport?
        for i in 0..<50 { last = runDive(&b, index: i, measuredSAC: nil) }
        let deep = last?.sacProfiles.first { $0.depthBand == .deep }?.estimatedSAC ?? 0
        XCTAssertGreaterThan(deep, start + 3, "픽스처 점검: 추정이 기준과 달라야 새는지 볼 수 있다")
        XCTAssertEqual(b.avgSAC.bitPattern, start.bitPattern, "SPG 입력 없이 avgSAC가 움직였다 — 자기 출력 표류")
        XCTAssertEqual(b.sacSampleCount, 0)
        XCTAssertFalse(b.hasPersonalSAC)
        XCTAssertEqual(b.diveCount, 50, "다른 기저 학습은 계속된다 — 루프가 실제로 update를 탄다")
    }

    /// (b) 독립 실측 표본(평균 20 L/min)만 들어오면, 리포트 추정(≈기준×1.44)과 무관하게 20 근처로 수렴한다.
    func test14b_independentMeasuredSamplesConverge_regardlessOfEstimate() {
        var b = PersonalBaseline()
        let pattern: [Double] = [17, 23, 19, 21, 20]
        var last: DiveReport?
        for i in 0..<50 { last = runDive(&b, index: i, measuredSAC: pattern[i % pattern.count]) }
        XCTAssertEqual(b.sacSampleCount, 50)
        XCTAssertTrue(b.hasPersonalSAC)
        XCTAssertEqual(b.avgSAC, 20, accuracy: 1.5)
        let deep = last?.sacProfiles.first { $0.depthBand == .deep }?.estimatedSAC ?? 0
        XCTAssertGreaterThan(deep, 25, "리포트 추정은 기준과 달라도 학습은 실측만 따른다")
    }

    private func manualReport(maxDepth: Double = 25, duration: TimeInterval = 1800) -> DiveReport {
        DiveReport(diveDate: t0, diveScore: 80, summary: "", stressZones: [], sacProfiles: [],
                   riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: maxDepth, duration: duration, avgHR: 80, maxHR: 90, depthProfile: [])
    }

    private func spgLog(maxDepth: Double = 25, avgDepth: Double = 15, duration: TimeInterval = 1800,
                        start: Double = 200, end: Double = 80, user: Bool? = true,
                        mode: DiveMode? = .scuba) -> DiveLog {
        var tank = TankConfig()
        tank.volumeLiters = 12
        var log = DiveLog(date: t0, maxDepth: maxDepth, avgDepth: avgDepth, duration: duration, avgSAC: 99,
                          startBar: start, endBar: end, tankConfig: tank, diveMode: mode)
        log.pressureUserEntered = user
        return log
    }

    /// (c-1) 표본 제외 기준 — measuredSACForBaseline 선언부 주석의 1~6번.
    func test14c_measuredSampleExclusionCriteria() throws {
        typealias VM = iPhoneDiveViewModel
        let r = manualReport()
        // 120 bar × 12 L = 1440 L ÷ 2.5 ata ÷ 30 min = 19.2 — 저장된 avgSAC(99)가 아니라 압력에서 다시 계산한다.
        let ok = try XCTUnwrap(VM.measuredSACForBaseline(matching: r, logs: [spgLog()]))
        XCTAssertEqual(ok, 19.2, accuracy: 1e-9)

        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(user: nil)]), "앱 추정 압력")
        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(user: false)]))
        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(mode: .freedive)]), "프리다이브")
        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(start: 3000, end: 700)]),
                     "판정 이전에 저장된 psi 입력")
        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(avgDepth: 0)]), "평균 수심 결손")
        XCTAssertNil(VM.measuredSACForBaseline(matching: r, logs: [spgLog(), spgLog()]), "매칭이 모호하다")
        XCTAssertNil(VM.measuredSACForBaseline(matching: manualReport(duration: 1200), logs: [spgLog()]),
                     "샘플이 로그보다 일찍 끊긴(잘린·복구된) 업로드")

        // 최소 15분 · 최대수심 5 m — 경계 포함
        XCTAssertNil(VM.measuredSACForBaseline(matching: manualReport(duration: 899), logs: [spgLog(duration: 899)]))
        XCTAssertNotNil(VM.measuredSACForBaseline(matching: manualReport(duration: 900), logs: [spgLog(duration: 900)]))
        XCTAssertNil(VM.measuredSACForBaseline(matching: manualReport(maxDepth: 4.9), logs: [spgLog(maxDepth: 4.9)]))
        XCTAssertNotNil(VM.measuredSACForBaseline(matching: manualReport(maxDepth: 5), logs: [spgLog(maxDepth: 5)]))
    }

    /// (c-2) 이상치: 5 미만·40 초과는 학습하지 않고(세션은 센다), 음수는 세션 전체를 버린다. 경계 포함.
    func test14c2_outlierMeasuredSACsAreNotLearned() {
        var b = PersonalBaseline()
        b.update(with: validSession(avgSAC: 4.9))
        b.update(with: validSession(avgSAC: 40.1))
        XCTAssertEqual(b.avgSAC, PersonalBaseline.populationDefaultSAC, accuracy: 0, "범위 밖 SAC가 학습됐다")
        XCTAssertEqual(b.sacSampleCount, 0)
        XCTAssertEqual(b.diveCount, 2, "범위 밖 SAC여도 다른 기저 학습은 한다")

        b.update(with: validSession(avgSAC: -1))
        XCTAssertEqual(b.diveCount, 2, "음수 SAC는 세션 전체를 버린다")

        b.update(with: validSession(avgSAC: 5))
        b.update(with: validSession(avgSAC: 40))
        XCTAssertEqual(b.sacSampleCount, 2, "경계값 5·40은 표본이다")
    }

    /// (d) 구 저장본(sacSampleCount 키 없음)도 디코드된다 — 실패하면 load()가 학습된 기저를 통째로 초기화한다.
    func test14d_oldPersistedJSONWithoutSampleCountStillDecodes() throws {
        let old = #"{"restingHR":68,"avgSAC":15,"avgMaxDepth":22,"avgDuration":2700,"avgRiskIndex":30,"diveCount":12,"sacShallow":14,"sacMid":16,"sacDeep":19,"sacVeryDeep":22}"#
        let b = try JSONDecoder().decode(PersonalBaseline.self, from: Data(old.utf8))
        XCTAssertEqual(b.diveCount, 12)
        XCTAssertEqual(b.restingHR, 68, accuracy: 0)
        XCTAssertEqual(b.sacSampleCount, 0)
        XCTAssertFalse(b.hasPersonalSAC)

        var n = b
        n.update(with: validSession(avgSAC: 21))
        let back = try JSONDecoder().decode(PersonalBaseline.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back.sacSampleCount, 1, "새 키가 왕복에서 살아남아야 한다")
    }

    /// (e) 실측 표본이 기준 수에 못 미치면 리포트는 모집단 기본값을 쓰고 '평균 대비' SAC 비교를 만들지 않는다.
    func test14e_reportUsesPopulationDefaultUntilEnoughMeasuredSamples() throws {
        // v2.0.1 (감사 3라운드 뮤테이션 C1): 종전에는 표본 수를 `minimumMeasuredSACSamples - 1` / `minimumMeasuredSACSamples`로
        //   **상수에서 파생**해, 게이트를 3 → 1로 낮춰도 두 경우가 함께 움직여 통과했다. 오너 결정 #4의 조건은 '충분한 표본'이고
        //   그 수는 선언부 근거(누적 평균에서 표본당 가중 1/3)가 정한 3이다 — 입력을 리터럴로 고정한다. 기대값은 그대로.
        XCTAssertEqual(PersonalBaseline.minimumMeasuredSACSamples, 3,
                       "개인 SAC 확정 표본 수가 바뀌었다 — 1~2개로 '당신의 평균'을 부르면 한두 번의 다이브가 기준이 된다")
        var b = PersonalBaseline()
        b.avgSAC = 25
        let samples = twoBandSamples(shallowHR: 80, deepHR: 100)

        for count in [1, 2] {
            b.sacSampleCount = count
            let early = DiveAnalysisEngine(baseline: b).analyze(samples: samples, diveDate: t0, surfaceIntervalHours: 24)
            let earlyShallow = try XCTUnwrap(early.sacProfiles.first { $0.depthBand == .shallow })
            XCTAssertEqual(earlyShallow.estimatedSAC, PersonalBaseline.populationDefaultSAC, accuracy: 1e-9,
                           "표본 \(count)개로 '개인 기준'을 쓰면 안 된다")
            XCTAssertEqual(early.comparison.sacVsAvg, 0, accuracy: 0, "표본 \(count)개 — 기준 확정 전 '평균 대비' SAC 비교 금지")
        }

        b.sacSampleCount = 3
        let later = DiveAnalysisEngine(baseline: b).analyze(samples: samples, diveDate: t0, surfaceIntervalHours: 24)
        let laterShallow = try XCTUnwrap(later.sacProfiles.first { $0.depthBand == .shallow })
        XCTAssertEqual(laterShallow.estimatedSAC, 25, accuracy: 1e-9)
        XCTAssertNotEqual(later.comparison.sacVsAvg, 0, "확정 뒤에는 비교가 만들어진다 — 게이트가 영구 차단이 아니다")
    }

    /// (f) handleNewReport는 추출된 두 헬퍼만 쓴다 — 요약을 직접 만들면 위 루프가 production 경로를 못 탄다.
    func test14f_handleNewReportUsesTheExtractedHelpersOnly() throws {
        let src = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/iPhoneDiveViewModel.swift"),
                             encoding: .utf8)
        let start = try XCTUnwrap(src.range(of: "private func handleNewReport("))
        let end = try XCTUnwrap(src.range(of: "nonisolated static func baselineSessionSummary(",
                                          range: start.upperBound..<src.endIndex))
        let body = String(src[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(body.contains("Self.baselineSessionSummary("))
        XCTAssertTrue(body.contains("measuredSAC: Self.measuredSACForBaseline(matching: report, logs: logs)"))
        XCTAssertFalse(body.contains("estimatedSAC"), "handleNewReport가 리포트 추정 SAC를 다시 읽는다 — 순환 입구")
        XCTAssertFalse(body.contains("DiveSessionSummary("), "요약을 헬퍼 밖에서 직접 만든다")
    }

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
}
