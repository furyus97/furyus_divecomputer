//
//  OxygenToxicityTests.swift
//  watch Watch AppTests
//
//  v2.2 (lane B) — 산소 노출 순수 모델(OxygenToxicity)의 표와 식을 **정확값**으로 고정한다.
//
//  출처는 모델 머리말에 있다: NOAA Diving Manual의 1회 노출 한계 표(0.60~1.60 bar), 점 사이 선형 보간,
//  CNS 수면 배출 반감기 90분(모델링 가정), OTU = t × ((ppO₂ − 0.5)/0.5)^0.83. 표 값을 '조정'하면 여기서 실패한다.
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 경계는 오너가 정한 구간이다 — < 0.5 둘 다 0, 0.5~0.6 OTU만, 0.6~1.6 표, > 1.6 CNS는
//  1.6 bar 줄의 속도로만(외삽 금지) + 모델 범위 초과 표시. 종전의 '0.5~0.6은 720분'·'1.6 위는 −760분/bar 외삽'은 의도적으로 바꿨다.
//  골든 값은 OxygenToxicityGoldenTests(두 타깃)에 있다.
//

import XCTest
@testable import watch_Watch_App

final class OxygenToxicityTests: XCTestCase {

    // MARK: - NOAA 1회 노출 표

    func testNoaaSingleExposureTableIsTranscribedExactly() {
        let expected: [(Double, Double)] = [
            (0.60, 720), (0.70, 570), (0.80, 450), (0.90, 360), (1.00, 300),
            (1.10, 240), (1.20, 210), (1.25, 195), (1.30, 180), (1.35, 165),
            (1.40, 150), (1.45, 135), (1.50, 120), (1.55, 83), (1.60, 45),
        ]
        let table = OxygenToxicity.noaaSingleExposureLimits
        XCTAssertEqual(table.count, expected.count, "NOAA 표는 15개 점이다")
        for (i, (p, m)) in expected.enumerated() {
            XCTAssertEqual(table[i].ppO2, p, accuracy: 1e-12, "점 \(i)의 ppO₂")
            XCTAssertEqual(table[i].minutes, m, accuracy: 1e-12, "ppO₂ \(p)의 1회 노출 한계")
            XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: p) ?? -1, m, accuracy: 1e-9,
                           "표의 점에서는 보간 없이 표 값이어야 한다 (\(p) bar)")
        }
        for i in 1..<table.count {
            XCTAssertGreaterThan(table[i].ppO2, table[i - 1].ppO2, "ppO₂가 증가 순이 아니다")
            XCTAssertLessThan(table[i].minutes, table[i - 1].minutes, "한계가 ppO₂에 대해 감소하지 않는다")
        }
    }

    func testLinearInterpolationBetweenTablePoints() {
        let cases: [(Double, Double)] = [
            (1.22, 204),    // 210 → 195 사이 2/5
            (1.05, 270),    // 300 → 240 사이 절반
            (0.65, 645),    // 720 → 570 사이 절반
            (1.575, 64),    // 83 → 45 사이 절반
            (1.28, 186),    // EAN32 · 30 m
            (0.84, 414),    // 공기 · 30 m
        ]
        for (p, m) in cases {
            XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: p) ?? -1, m, accuracy: 1e-9, "\(p) bar 보간")
        }
    }

    func testAtOrBelowPointFiveNothingAccumulates() {
        for p in [0.0, 0.21, 0.4, 0.5] {
            XCTAssertNil(OxygenToxicity.cnsLimitMinutes(ppO2: p), "\(p) bar에 한계가 있다 — 0.5 이하는 누적하지 않는다")
            XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: p, seconds: 3600), 0, "\(p) bar에서 CNS가 쌓였다")
            XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: p, seconds: 3600), 0, "\(p) bar에서 OTU가 쌓였다")
        }
        XCTAssertNil(OxygenToxicity.cnsLimitMinutes(ppO2: .nan))
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: .infinity, seconds: 60), 0)
        XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: .nan, seconds: 60), 0)
    }

    /// v2.2 (cns 레인) — **의도적으로 바꾼 고정값**(종전: 0.5 초과 0.6 미만은 0.6의 720분). 오너 결정 2026-09-27 §3: NOAA 표는 0.6에서
    ///   시작하고 그 아래는 CNS 0이다(표 밖의 값을 지어내지 않는다). OTU는 식대로 센다(0.5에서 정확히 0).
    func testBetweenPointFiveAndPointSixCountsOtuButNoCns() {
        for p in [0.5, 0.5000001, 0.55, 0.599, 0.5999999] {
            XCTAssertNil(OxygenToxicity.cnsLimitMinutes(ppO2: p), "\(p) bar에 CNS 한계가 있다 — 0.6 미만은 CNS 0이다")
            XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: p, seconds: 3600), 0, "\(p) bar에서 CNS가 쌓였다")
        }
        XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: 0.55, seconds: 3600), 60 * pow(0.1, 0.83), accuracy: 1e-9,
                       "0.5~0.6 bar에서 OTU를 세지 않는다")
        XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: 0.5, seconds: 3600), 0, "0.5 bar에서 OTU 식은 정확히 0")
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 0.6) ?? -1, 720, accuracy: 1e-12, "0.6 bar부터 표")
    }

    /// v2.2 (cns 레인) — **의도적으로 바꾼 고정값**(종전: 마지막 구간을 −760분/bar로 외삽하고 1분 하한). 오너 결정 §3: 임의 외삽 금지 —
    ///   1.6 bar 위는 1.6 bar 줄의 45분(누적 속도 고정)이고, 초과 사실은 isOutsideCNSModel이 따로 말한다(다이브에 기록·화면 표시).
    func testAboveOnePointSixHoldsTheOnePointSixRowWithoutExtrapolation() {
        for p in [1.6000001, 1.62, 1.65, 1.66, 2.5] {
            XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: p) ?? -1, 45, accuracy: 1e-12, "\(p) bar를 외삽했다")
            XCTAssertTrue(OxygenToxicity.isOutsideCNSModel(ppO2: p), "\(p) bar가 모델 범위 초과로 표시되지 않는다")
        }
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 1.6) ?? -1, 45, accuracy: 1e-12)
        XCTAssertFalse(OxygenToxicity.isOutsideCNSModel(ppO2: 1.6), "1.6 bar는 표의 끝 — 아직 범위 안")
        XCTAssertEqual(OxygenToxicity.cnsPercentPerMinute(ppO2: 1.5999999), OxygenToxicity.cnsPercentPerMinute(ppO2: 1.6000001),
                       accuracy: 1e-4, "1.6 bar에서 누적 속도가 튄다")
    }

    // MARK: - CNS 적산

    func testCnsAccumulatesPerSecondAgainstTheLimit() {
        XCTAssertEqual(OxygenToxicity.cnsPercentPerMinute(ppO2: 1.4), 100.0 / 150.0, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.4, seconds: 60), 100.0 / 150.0, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.4, seconds: 150 * 60), 100, accuracy: 1e-9,
                       "한계 시간을 채우면 정확히 100 %")
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.6, seconds: 45 * 60), 100, accuracy: 1e-9)
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.28, seconds: 40 * 60), 40.0 / 186.0 * 100, accuracy: 1e-9,
                       "EAN32 · 30 m · 40분")

        // 1초씩 60번 = 60초 한 번 (틱 적산이 선형이다 — AOD 갭을 한 번에 보상해도 같다).
        var sum = 0.0
        for _ in 0..<60 { sum += OxygenToxicity.cnsIncrement(ppO2: 1.33, seconds: 1) }
        XCTAssertEqual(sum, OxygenToxicity.cnsIncrement(ppO2: 1.33, seconds: 60), accuracy: 1e-12)

        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.4, seconds: 0), 0)
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.4, seconds: -30), 0, "음수 구간은 CNS를 빼지 않는다")
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.4, seconds: .nan), 0)
    }

    // MARK: - OTU

    func testOtuFormulaExactValues() {
        XCTAssertEqual(OxygenToxicity.otuExponent, 0.83, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.0), 1.0, accuracy: 1e-12, "1.0 bar 1분 = 1 OTU (정의)")
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.4), 1.6288315737709744, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.5), 1.7776853623331403, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.6), 1.9240255063654548, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 0.7), 0.46742269255061436, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: 1.28, seconds: 40 * 60), 57.85666656230803, accuracy: 1e-9,
                       "EAN32 · 30 m · 40분")
        XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: 0.84, seconds: 40 * 60), 29.043061124947982, accuracy: 1e-9,
                       "공기 · 30 m · 40분")
    }

    // MARK: - 수면 배출 · 24시간 규칙

    func testSurfaceEliminationHasANinetyMinuteHalfLife() {
        XCTAssertEqual(OxygenToxicity.cnsHalfLifeMinutes, 90, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: 90 * 60), 25, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: 180 * 60), 12.5, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: 45 * 60), 35.35533905932738, accuracy: 1e-9)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: 0), 50, "경과 0 — 크레딧 없음")
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: -600), 50, "시계 역행에 배출 크레딧을 주지 않는다")
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: .nan), 50)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(-3, seconds: 60), 0)
    }

    func testResidualCnsResetsAfterTwentyFourHours() {
        XCTAssertEqual(OxygenToxicity.cnsResetAfterSeconds, 24 * 3600)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(120, seconds: 24 * 3600), 0)
        XCTAssertGreaterThan(OxygenToxicity.cnsAfterSurfaceInterval(120, seconds: 24 * 3600 - 60), 0,
                             "24시간 직전까지는 반감기 배출값이다")
    }

    func testDailyOtuSumsDivesThatEndedInTheLastTwentyFourHours() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let entries = [
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(-3600), otu: 30),
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(-23 * 3600), otu: 20),
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(-25 * 3600), otu: 40),       // 창 밖
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(-24 * 3600), otu: 5),        // 정확히 24 h — 창 밖
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(3600), otu: 10),             // 시계 역행 — 더한다
            OxygenToxicity.OTUEntry(endedAt: now.addingTimeInterval(-60), otu: .nan),            // 손상 — 무시
        ]
        XCTAssertEqual(OxygenToxicity.dailyOTU(entries: entries, now: now), 60, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.dailyOTU(entries: [], now: now), 0)
    }

    // MARK: - 프로파일 적산 (아이폰 폴백과 같은 코드)

    func testProfileExposureUsesTheHigherPpO2OfEachInterval() {
        let flat = (0...10).map { OxygenToxicity.ProfilePoint(seconds: Double($0 * 60), ppO2: 1.4) }
        let e = OxygenToxicity.exposure(profile: flat)
        XCTAssertEqual(e.cnsPercent, 100.0 * 600 / (150 * 60), accuracy: 1e-9)
        XCTAssertEqual(e.otu, 10 * 1.6288315737709744, accuracy: 1e-9)

        let step = [OxygenToxicity.ProfilePoint(seconds: 0, ppO2: 1.0),
                    OxygenToxicity.ProfilePoint(seconds: 60, ppO2: 1.4)]
        XCTAssertEqual(OxygenToxicity.exposure(profile: step).cnsPercent, 100.0 / 150.0, accuracy: 1e-12,
                       "구간은 두 끝 중 큰 ppO₂로 센다(보수)")

        let messy = [OxygenToxicity.ProfilePoint(seconds: 60, ppO2: 1.4),
                     OxygenToxicity.ProfilePoint(seconds: 60, ppO2: 1.4),     // 같은 시각 — 건너뛴다
                     OxygenToxicity.ProfilePoint(seconds: 30, ppO2: 1.4),     // 역행 — 건너뛴다
                     OxygenToxicity.ProfilePoint(seconds: 90, ppO2: 1.4)]
        XCTAssertEqual(OxygenToxicity.exposure(profile: messy).cnsPercent, 100.0 / 150.0, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.exposure(profile: [flat[0]]), OxygenToxicity.Exposure(cnsPercent: 0, otu: 0))
    }

    func testAlarmThresholds() {
        XCTAssertEqual(OxygenToxicity.cnsCautionPercent, 80, "80 %는 caution(DiveCore의 보수적 사전 경고) — 이름도 warning이 아니다")
        XCTAssertEqual(OxygenToxicity.cnsCriticalPercent, 100)
    }
}
