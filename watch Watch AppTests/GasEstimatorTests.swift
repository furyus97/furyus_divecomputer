//
//  GasEstimatorTests.swift
//  watch Watch AppTests
//
//  예상 잔여 가스(GTR) 모델 회귀 잠금. 안전 방향(보수적) 성질을 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class GasEstimatorTests: XCTestCase {

    private func base() -> PersonalBaseline { PersonalBaseline() }   // 기본 SAC 14/16/19/22

    // 깊을수록 소비율이 커야 한다(주변압력 ↑).
    func testConsumptionScalesWithDepth() {
        let b = base()
        let shallow = GasEstimator.consumptionRateLPerMin(depth: 5, heartRate: 0, baseline: b)
        let deep = GasEstimator.consumptionRateLPerMin(depth: 25, heartRate: 0, baseline: b)
        XCTAssertGreaterThan(deep, shallow, "deeper must consume faster")
    }

    // 심박 보정은 보수적: 하한 1.0(차분한 호흡을 과신 안 함), 상한 1.3, HR 미측정=1.0.
    func testHRFactorIsConservative() {
        XCTAssertEqual(GasEstimator.hrFactor(heartRate: 0), 1.0, accuracy: 0.001)
        XCTAssertEqual(GasEstimator.hrFactor(heartRate: 40), 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(GasEstimator.hrFactor(heartRate: 130), 1.0)
        XCTAssertLessThanOrEqual(GasEstimator.hrFactor(heartRate: 220), 1.3)
    }

    // dt초 소비량 = rate × dt/60. 15m/무심박/60s → 16×2.5×1.1 L.
    func testGasUsedOverTime() {
        let used = GasEstimator.gasUsedLiters(depth: 15, heartRate: 0, dtSeconds: 60, baseline: base())
        XCTAssertEqual(used, 16.0 * 2.5 * 1.1, accuracy: 0.5)
        XCTAssertEqual(GasEstimator.gasUsedLiters(depth: 15, heartRate: 0, dtSeconds: 0, baseline: base()), 0, accuracy: 0.0001)
    }

    // 잔여/소비/예비 계산 + GTR 양수.
    func testEstimateRemainingAndGTR() {
        var tank = TankConfig(); tank.volumeLiters = 12; tank.startBar = 200
        // 720 L 소비 → 60 bar 소비 → 140 bar 잔여.
        let est = GasEstimator.estimate(tank: tank, usedLiters: 720, currentDepth: 15, heartRate: 0, baseline: base())
        XCTAssertEqual(est.remainingBar, 140, accuracy: 1.0)
        XCTAssertEqual(est.consumedBar, 60, accuracy: 1.0)
        XCTAssertFalse(est.belowReserve)
        XCTAssertGreaterThan(est.gasTimeRemainingMin, 0)
    }

    // 예비(50 bar) 이하로 소비되면 belowReserve + GTR 0.
    func testBelowReserve() {
        var tank = TankConfig(); tank.volumeLiters = 12; tank.startBar = 200
        let est = GasEstimator.estimate(tank: tank, usedLiters: 1900, currentDepth: 10, heartRate: 0, baseline: base())  // >1800 L
        XCTAssertTrue(est.belowReserve)
        XCTAssertEqual(est.gasTimeRemainingMin, 0)
    }

    // 심박 상승 시 소비가 늘어(보수) 같은 상태에서 GTR이 줄거나 같아야 한다.
    func testHigherHRShortensGTR() {
        var tank = TankConfig(); tank.volumeLiters = 12; tank.startBar = 200
        let calm = GasEstimator.estimate(tank: tank, usedLiters: 600, currentDepth: 20, heartRate: 70, baseline: base())
        let hard = GasEstimator.estimate(tank: tank, usedLiters: 600, currentDepth: 20, heartRate: 140, baseline: base())
        XCTAssertLessThanOrEqual(hard.gasTimeRemainingMin, calm.gasTimeRemainingMin)
    }
}

// MARK: - GTR 표시 문자열 회귀 잠금 (v1.1.7, 3차 감사)
//
// 배경: 3자리 GTR(다이브 시작 직후 얕은 수심·만탱크에서의 정상 케이스)이 좁은 계기 행을
//   넘쳐 잘리거나 접히는 결함이 V5에서 한 번 수정된 뒤 VNext에서 그대로 재발했다.
//   두 렌더러가 각자 표기 로직을 갖고 있던 것이 원인이라 GasDisplay로 승격하고 여기서 고정한다.
//   핵심 불변식: 표시 문자열은 어떤 입력에도 3자를 넘지 않는다(폭 예산이 값에 무관해야 함).
final class GasDisplayTests: XCTestCase {

    func testValueTextNeverExceedsThreeCharacters() {
        for gtr in stride(from: -5, through: 400, by: 1) {
            let s = GasDisplay.valueText(gtr)
            XCTAssertLessThanOrEqual(s.count, 3,
                                     "GTR \(gtr) → \"\(s)\" — 표시 문자열이 3자를 넘으면 계기 행 폭 예산이 깨진다")
        }
    }

    func testTwoDigitAndBelowKeepsApproximationMarker() {
        // '~' 접두가 '추정' 고지를 숫자 폰트 계층에 싣는 장치라 사라지면 안 된다(§D-3).
        XCTAssertEqual(GasDisplay.valueText(0), "~0")
        XCTAssertEqual(GasDisplay.valueText(7), "~7")
        XCTAssertEqual(GasDisplay.valueText(42), "~42")
        XCTAssertEqual(GasDisplay.valueText(99), "~99")
    }

    func testThreeDigitClampsToGreaterThan99() {
        XCTAssertEqual(GasDisplay.valueText(100), ">99")
        XCTAssertEqual(GasDisplay.valueText(188), ">99")   // V5에서 실제로 보고된 값
        XCTAssertEqual(GasDisplay.valueText(255), ">99")   // 탱크 상한(18L/300bar) 근처
    }

    func testNegativeMeansNotComputable() {
        // GasEstimator는 계산 불가(정지 등)를 -1로 돌려준다.
        XCTAssertEqual(GasDisplay.valueText(-1), "--")
    }
}

// MARK: - 예비압 상태의 '추정 표식' 불변식 (v1.1.7)
//
// VNext GTR 캡션은 예비압일 때 "RESERVE · VERIFY SPG"로 바뀌어 낱말 "EST"가 빠진다
// (3토큰은 40mm에서 13pt 부족). 그 상태에서 '추정' 명제는 값의 "~" 접두가 단독으로 진다.
// 그 논거는 belowReserve ⟹ gtr == 0 이라는 엔진 성질에 의존하므로 여기서 고정한다.
final class GasReserveEstimateMarkerTests: XCTestCase {

    func testBelowReserveImpliesZeroGTR() {
        // remainingBar <= reserveBar이면 usable gas가 0 이하라 gtr은 0이어야 한다.
        // (이 성질이 깨지면 VNext 예비압 캡션에서 '추정' 고지가 두 채널 모두에서 사라진다.)
        var tank = TankConfig()
        tank.volumeLiters = 12.0
        tank.startBar = 200.0
        let baseline = PersonalBaseline()
        // 예비압(50bar) 아래(40bar)로 내려가도록 충분히 소비시킨다.
        let usedLiters = (200.0 - 40.0) * 12.0
        let est = GasEstimator.estimate(tank: tank,
                                        usedLiters: usedLiters,
                                        currentDepth: 10.0,
                                        heartRate: 70,
                                        baseline: baseline)
        XCTAssertTrue(est.belowReserve, "예비압 이하 상태를 만들지 못했다 — 테스트 전제 확인 필요")
        XCTAssertEqual(est.gasTimeRemainingMin, 0,
                       "belowReserve인데 gtr이 0이 아니다 — VNext 예비압 캡션의 '~' 표식 논거가 깨진다")
    }

    func testZeroGTRKeepsApproximationMarker() {
        XCTAssertTrue(GasDisplay.valueText(0).hasPrefix("~"),
                      "gtr=0 표기에서 '~'가 사라지면 예비압 상태에 추정 고지가 전혀 남지 않는다")
    }
}
