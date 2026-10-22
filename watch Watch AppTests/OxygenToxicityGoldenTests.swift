//
//  OxygenToxicityGoldenTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — 산소 노출 모델의 **골든 값**(고정 ppO₂·시간 → 정확한 CNS %·OTU).
//  아이폰 타깃에 같은 표가 있다(DiveComputerTests/OxygenToxicityGoldenTests) — 두 사본이 같은 숫자를 내야 한다.
//
//  고정하는 것:
//   · ppO₂ 구간: < 0.5 → OTU 0·CNS 0 / 0.5 ≤ p < 0.6 → OTU 식대로·CNS 0 / 0.6~1.6 → NOAA 표·보간 / > 1.6 → CNS는 1.6 bar 줄의
//     속도(45분)로만, '모델 범위 초과' 표시. 임의 외삽 없음.
//   · OTU 지수는 0.83 — 5/6(0.8333…)이면 여기 값이 1e-9 안에서 어긋난다.
//   · 수면 배출 반감기 90분(모델링 가정).
//

import XCTest
@testable import watch_Watch_App

final class OxygenToxicityGoldenTests: XCTestCase {

    /// (ppO₂ bar, 분, 기대 CNS %, 기대 OTU, 모델 범위 초과)
    private let golden: [(Double, Double, Double, Double, Bool)] = [
        (0.21, 60, 0, 0, false),                                   // 공기 · 수면
        (0.45, 600, 0, 0, false),                                  // < 0.5: 둘 다 0
        (0.50, 600, 0, 0, false),                                  // 0.5: OTU 식의 0
        (0.55, 60, 0, 8.874650329009246, false),                   // 0.5~0.6: OTU만
        (0.60, 72, 10, 18.931603182845663, false),                 // 표의 첫 점(720분)
        (0.84, 40, 9.66183574879227, 29.043061124947982, false),   // 공기 · 30 m
        (1.00, 1, 100.0 / 300.0, 1, false),                        // OTU 정의(1 bar · 1분 = 1)
        (1.28, 40, 21.50537634408602, 57.85666656230803, false),   // EAN32 · 30 m
        (1.40, 60, 40, 97.72989442625847, false),                  // 1.4 bar · 150분 한계
        (1.40, 150, 100, 244.32473606564616, false),
        (1.60, 45, 100, 86.58114778644547, false),                 // 표의 끝 — 아직 범위 안
        (1.70, 9, 20, 18.613062689131816, true),                   // > 1.6: 1.6 줄의 속도(9/45) · 초과 표시
        (2.00, 9, 20, 22.40026472632681, true),                    // 더 높아도 CNS 속도는 1.6 줄 그대로(외삽 없음)
    ]

    func testGoldenValues() {
        for (p, minutes, cns, otu, outside) in golden {
            let seconds = minutes * 60
            XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: p, seconds: seconds), cns, accuracy: 1e-9, "CNS @ \(p) bar · \(minutes)분")
            XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: p, seconds: seconds), otu, accuracy: 1e-9, "OTU @ \(p) bar · \(minutes)분")
            XCTAssertEqual(OxygenToxicity.isOutsideCNSModel(ppO2: p), outside, "모델 범위 판정 @ \(p) bar")
            // 같은 값이 다이브 상태의 적산(워치 라이브 경로)에서도 나온다.
            let s = OxygenExposureState(startCNSPercent: 0).advanced(ppO2: p, seconds: seconds)
            XCTAssertEqual(s.cnsPercent, cns, accuracy: 1e-9)
            XCTAssertEqual(s.otu, otu, accuracy: 1e-9)
            XCTAssertEqual(s.exceededModelRange, outside, "다이브 상태가 모델 범위 초과를 기록하지 않는다 @ \(p) bar")
        }
    }

    func testOtuExponentIsPointEightThreeNotFiveSixths() {
        XCTAssertEqual(OxygenToxicity.otuExponent, 0.83, "오너 결정: 0.83 유지(5/6으로 바꾸지 않는다)")
        let at14 = OxygenToxicity.otuPerMinute(ppO2: 1.4)
        XCTAssertEqual(at14, 1.6288315737709744, accuracy: 1e-12)
        XCTAssertNotEqual(at14, pow(1.8, 5.0 / 6.0), accuracy: 1e-6, "지수가 5/6이다 — 1.4 bar에서 1.63203이 나온다")
    }

    func testBandEdgesAreExactlyWhereTheOwnerPutThem() {
        XCTAssertEqual(OxygenToxicity.otuThresholdBar, 0.5)
        XCTAssertEqual(OxygenToxicity.cnsTableLowerBoundBar, 0.6)
        XCTAssertEqual(OxygenToxicity.cnsTableUpperBoundBar, 1.6)
        XCTAssertEqual(OxygenToxicity.cnsPercentPerMinute(ppO2: 0.5999999), 0, "0.6 미만에서 CNS가 쌓였다")
        XCTAssertEqual(OxygenToxicity.cnsPercentPerMinute(ppO2: 0.6), 100.0 / 720.0, accuracy: 1e-12)
        XCTAssertGreaterThan(OxygenToxicity.otuPerMinute(ppO2: 0.5000001), 0, "0.5 초과에서 OTU가 쌓이지 않는다")
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 0.4999999), 0)
        XCTAssertFalse(OxygenToxicity.isOutsideCNSModel(ppO2: 1.6), "1.6 bar는 표의 끝 — 아직 범위 안이다")
        XCTAssertTrue(OxygenToxicity.isOutsideCNSModel(ppO2: 1.6000001))
        XCTAssertFalse(OxygenToxicity.isOutsideCNSModel(ppO2: .nan))
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 1.6000001), 45, "1.6 bar 위를 외삽했다")
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 3.0), 45)
    }

    func testSurfaceHalfLifeIsTheNinetyMinuteModellingAssumption() {
        XCTAssertEqual(OxygenToxicity.cnsHalfLifeMinutes, 90)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(100, seconds: 90 * 60), 50, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(100, seconds: 270 * 60), 12.5, accuracy: 1e-12)
    }

    func testProfileExposureFlagsTheOutOfModelSegment() {
        let points = [OxygenToxicity.ProfilePoint(seconds: 0, ppO2: 1.4),
                      OxygenToxicity.ProfilePoint(seconds: 60, ppO2: 1.7),   // 구간은 큰 값(1.7)으로 센다
                      OxygenToxicity.ProfilePoint(seconds: 120, ppO2: 1.3)]
        let e = OxygenToxicity.exposure(profile: points)
        XCTAssertTrue(e.exceededModelRange)
        XCTAssertEqual(e.cnsPercent, 100.0 / 45.0 * 2, accuracy: 1e-9, "두 구간 모두 1.7 → 1.6 줄의 속도")
        let inside = OxygenToxicity.exposure(profile: [OxygenToxicity.ProfilePoint(seconds: 0, ppO2: 1.6),
                                                       OxygenToxicity.ProfilePoint(seconds: 60, ppO2: 1.6)])
        XCTAssertFalse(inside.exceededModelRange)
    }
}
