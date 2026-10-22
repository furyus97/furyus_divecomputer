//
//  DiveTickPlannerTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) tick1s 특성화 테스트 — 현재 동작을 있는 그대로 고정한다.
//
//  왜 필요한가: tick1s()는 SwiftUI View의 private 메서드라 어떤 테스트도 호출하지 못한다.
//    다른 테스트들은 "mirrors DiveMainView.tick1s"라 주석에 적고 로직을 손으로 복제하는데,
//    복제본은 원본이 바뀌어도 통과한다 — 즉 tick1s의 문장 순서나 게이트가 바뀌어도
//    188개 테스트가 전부 초록이었다. 여기서 그 구멍을 막는다.
//
//  이 테스트들은 '더 나은 동작'을 주장하지 않는다. 리팩터 전후로 동작이 같은지만 본다.
//

import XCTest
@testable import watch_Watch_App

final class DiveTickPlannerTests: XCTestCase {

    private func input(isDiving: Bool = true,
                       gap: Double = 1.0,
                       recovery: Bool = false,
                       hold: Bool = false,
                       inFlight: Int = 0) -> DiveTickPlanner.Input {
        .init(isDiving: isDiving,
              tickGapSeconds: gap,
              pendingUnderwaterRecovery: recovery,
              sensorLostHoldActive: hold,
              decoTasksInFlight: inFlight)
    }

    // MARK: - 평상시

    func testNormalTickDispatchesDecoAndAccumulates() {
        let p = DiveTickPlanner.plan(input())
        XCTAssertEqual(p.gapCompensationSeconds, 0)
        XCTAssertTrue(p.accumulatesLoadDepth)
        XCTAssertTrue(p.dispatchesNormalDeco)
        XCTAssertEqual(p.decoGenerationIncrements, 1)
    }

    func testSmallJitterIsNotAGap() {
        // 1Hz 타이머의 정상 지터(≤2.0s)는 갭이 아니다 — 갭으로 오인하면 매 틱 이중 보상이 된다.
        for gap in [1.0, 1.5, 2.0] {
            let p = DiveTickPlanner.plan(input(gap: gap))
            XCTAssertEqual(p.gapCompensationSeconds, 0, "gap \(gap)s는 정상 지터여야 한다")
            XCTAssertTrue(p.dispatchesNormalDeco)
        }
    }

    // MARK: - H1: 갭 보정과 정상 디스패치는 배타적

    func testGapCompensationSuppressesNormalDeco() {
        // 계약 H1 — 같은 틱에서 둘 다 하면 decoGeneration이 두 번 올라
        //   갭 Task의 generation guard가 실패하고 놓친 N₂ 로딩이 폐기된다(NDL 과대 = 비보수).
        let p = DiveTickPlanner.plan(input(gap: 60.0))
        XCTAssertEqual(p.gapCompensationSeconds, 59, "갭 60s → missedTicks 59")
        XCTAssertFalse(p.dispatchesNormalDeco, "갭 보정한 틱은 정상 오프로드를 건너뛰어야 한다")
        XCTAssertFalse(p.accumulatesLoadDepth, "정상 경로 자체가 닫히므로 누적도 하지 않는다")
    }

    func testDecoGenerationNeverIncrementsTwiceInOneTick() {
        // H1의 기계적 표현 — 어떤 입력 조합에서도 2가 되면 안 된다.
        for isDiving in [true, false] {
            for gap in [0.5, 1.0, 2.0, 2.1, 10.0, 3600.0, 200_000.0] {
                for recovery in [true, false] {
                    for hold in [true, false] {
                        for inFlight in [0, 1, 3] {
                            let p = DiveTickPlanner.plan(input(isDiving: isDiving, gap: gap,
                                                               recovery: recovery, hold: hold,
                                                               inFlight: inFlight))
                            XCTAssertLessThanOrEqual(
                                p.decoGenerationIncrements, 1,
                                "diving=\(isDiving) gap=\(gap) rec=\(recovery) hold=\(hold) inFlight=\(inFlight)에서 generation 이중 증가")
                        }
                    }
                }
            }
        }
    }

    // MARK: - H2: 복구 대기·센서 hold 중 조직 동결

    func testUnderwaterRecoveryFreezesTissueLoading() {
        // 복구 판정 중에는 isDiving=false라 모델 수심이 0(수면)으로 계산된다.
        //   디스패치하면 실제로는 수중인데 표면 속도로 배출된다 → no-fly 과소 보고.
        let p = DiveTickPlanner.plan(input(recovery: true))
        XCTAssertFalse(p.dispatchesNormalDeco)
        XCTAssertFalse(p.accumulatesLoadDepth)
        XCTAssertEqual(p.decoGenerationIncrements, 0)
    }

    func testSensorLostHoldFreezesTissueLoading() {
        let p = DiveTickPlanner.plan(input(hold: true))
        XCTAssertFalse(p.dispatchesNormalDeco)
        XCTAssertFalse(p.accumulatesLoadDepth)
        XCTAssertEqual(p.decoGenerationIncrements, 0)
    }

    func testHoldSuppressesEvenWhenGapDetected() {
        // 갭과 hold가 동시에 성립해도 정상 경로는 닫힌 채여야 한다.
        let p = DiveTickPlanner.plan(input(gap: 120.0, hold: true))
        XCTAssertFalse(p.dispatchesNormalDeco)
        XCTAssertEqual(p.decoGenerationIncrements, 1, "갭 보정 1회만")
    }

    // MARK: - H3: in-flight면 디스패치는 멈추되 로딩 수심은 계속 누적

    func testInFlightSkipsDispatchButKeepsAccumulating() {
        // 누적하지 않으면 상승 중 스킵된 초의 깊은 수심이 유실돼 로딩이 과소가 된다(비보수).
        let p = DiveTickPlanner.plan(input(inFlight: 1))
        XCTAssertFalse(p.dispatchesNormalDeco, "계산 중에는 새로 디스패치하지 않는다")
        XCTAssertTrue(p.accumulatesLoadDepth, "그래도 보수적 로딩 수심은 계속 누적해야 한다")
        XCTAssertEqual(p.decoGenerationIncrements, 0)
    }

    // MARK: - H4: 갭 클램프

    func testGapIsClampedAtTwentyFourHoursOnly() {
        // 과거엔 5분/1시간에서 잘라 장시간 suspend의 N₂ 로딩이 과소평가됐다.
        let p = DiveTickPlanner.plan(input(gap: 200_000))
        XCTAssertEqual(p.gapCompensationSeconds, DiveTickPlanner.gapClampSeconds)
    }

    func testLongGapBelowClampIsNotTruncated() {
        // 2시간 suspend — 절단되면 안 된다.
        let p = DiveTickPlanner.plan(input(gap: 7200))
        XCTAssertEqual(p.gapCompensationSeconds, 7199)
    }

    // MARK: - 비다이빙

    func testNotDivingNeverCompensatesGap() {
        // 수면에서는 갭 보정 대상이 아니다(조직은 정상 경로에서 표면 배출로 처리).
        let p = DiveTickPlanner.plan(input(isDiving: false, gap: 3600))
        XCTAssertEqual(p.gapCompensationSeconds, 0)
        XCTAssertTrue(p.dispatchesNormalDeco, "수면 off-gassing은 계속 계산되어야 한다")
    }
}

// MARK: - 배선 등가성: 플래너가 종전 인라인 조건과 모든 입력에서 동일한가
//
// tick1s에 있던 원래 조건을 여기 그대로 재현해, 플래너와 전수 비교한다.
// 리팩터가 조건을 바꿨다면 이 테스트가 잡는다 — 실기기 없이 검증할 수 있는 유일한 지점이다.
extension DiveTickPlannerTests {

    /// 리팩터 이전 tick1s에 있던 원문 조건(주석 제거, 로직 그대로).
    private func legacyDecision(isDiving: Bool, tickGap: Double,
                                recovery: Bool, hold: Bool, inFlight: Int)
        -> (gap: Int, accumulates: Bool, dispatches: Bool) {
        // 원문: var didCompensateGap = false
        //       if isDiving && tickGap > 2.0 { let missedTicks = Int(tickGap) - 1
        //         if missedTicks > 0 { let gapCompSeconds = min(missedTicks, 86400); didCompensateGap = true ... } }
        var didCompensateGap = false
        var gapCompSeconds = 0
        if isDiving && tickGap > 2.0 {
            let missedTicks = Int(tickGap) - 1
            if missedTicks > 0 {
                gapCompSeconds = min(missedTicks, 86400)
                didCompensateGap = true
            }
        }
        // 원문: if !didCompensateGap && !pendingUnderwaterRecovery && !sensorLostHoldActive {
        //         pendingLoadDepthMax = max(...)          // 누적
        //         if decoTasksInFlight == 0 { ... }        // 디스패치
        //       }
        let open = !didCompensateGap && !recovery && !hold
        return (gap: gapCompSeconds, accumulates: open, dispatches: open && inFlight == 0)
    }

    func testPlannerMatchesLegacyInlineConditionsExhaustively() {
        var cases = 0
        for isDiving in [true, false] {
            for gap in [0.0, 0.9, 1.0, 2.0, 2.0001, 2.5, 3.0, 10.0, 299.0, 3600.0, 86_400.0, 200_000.0] {
                for recovery in [true, false] {
                    for hold in [true, false] {
                        for inFlight in [0, 1, 2, 7] {
                            let legacy = legacyDecision(isDiving: isDiving, tickGap: gap,
                                                        recovery: recovery, hold: hold, inFlight: inFlight)
                            let p = DiveTickPlanner.plan(.init(
                                isDiving: isDiving, tickGapSeconds: gap,
                                pendingUnderwaterRecovery: recovery,
                                sensorLostHoldActive: hold,
                                decoTasksInFlight: inFlight))
                            let ctx = "diving=\(isDiving) gap=\(gap) rec=\(recovery) hold=\(hold) inFlight=\(inFlight)"
                            XCTAssertEqual(p.gapCompensationSeconds, legacy.gap, "갭 초 불일치 — \(ctx)")
                            XCTAssertEqual(p.accumulatesLoadDepth, legacy.accumulates, "누적 판정 불일치 — \(ctx)")
                            XCTAssertEqual(p.dispatchesNormalDeco, legacy.dispatches, "디스패치 판정 불일치 — \(ctx)")
                            cases += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(cases, 2 * 12 * 2 * 2 * 4, "전수 조합이 모두 실행되어야 한다")
    }
}

// MARK: - 센서 상태 판정 (S1~S4) — AlarmEngine의 SENSOR LOST/STALE 경보 입력
final class DiveTickPlannerSensorTests: XCTestCase {

    private func status(diving: Bool = true, real: Bool = true,
                        unavailable: Bool = false, stale: Bool = false,
                        surfacing: Bool = false) -> SensorStatus {
        DiveTickPlanner.sensorStatus(isDiving: diving, isUsingRealSensors: real,
                                     isUnavailable: unavailable, isStale: stale,
                                     isSurfacing: surfacing)
    }

    func testNotDivingIsAlwaysNormal() {
        // S1 — 물 밖에서 센서 미수신은 정상이다. 아니면 다이빙이 아닌 내내 경보가 울린다.
        XCTAssertEqual(status(diving: false, unavailable: true, stale: true), .normal)
    }

    func testDebugSensorsNeverRaiseSensorAlarms() {
        // S2 — 시뮬/디버그 주입 중에는 판정하지 않는다.
        XCTAssertEqual(status(real: false, unavailable: true), .normal)
    }

    func testSurfacingDowngradesUnavailableToStale() {
        // S3 — 출수 중 CM 스트림이 끊기는 것은 정상이므로 critical로 올리지 않는다.
        //   이 완화가 사라지면 매 다이빙 종료마다 SENSOR LOST 오경보가 난다.
        XCTAssertEqual(status(unavailable: true, surfacing: true), .stale)
        XCTAssertEqual(status(unavailable: true, surfacing: false), .unavailable,
                       "출수 중이 아니면 완화하지 않는다")
    }

    func testUnavailableOutranksStale() {
        // S4 — 둘 다 참이면 더 심각한 쪽.
        XCTAssertEqual(status(unavailable: true, stale: true), .unavailable)
    }

    func testStaleWhenOnlyStale() {
        XCTAssertEqual(status(stale: true), .stale)
    }

    func testHealthyIsNormal() {
        XCTAssertEqual(status(), .normal)
    }

    /// 리팩터 전 tick1s에 있던 원문 클로저와 전수 비교.
    func testMatchesLegacyInlineClosureExhaustively() {
        func legacy(_ diving: Bool, _ real: Bool, _ unavail: Bool,
                    _ stale: Bool, _ surfacing: Bool) -> SensorStatus {
            guard diving else { return .normal }
            guard real else { return .normal }
            if unavail {
                if surfacing { return .stale }
                return .unavailable
            }
            if stale { return .stale }
            return .normal
        }
        for d in [true, false] { for r in [true, false] {
            for u in [true, false] { for s in [true, false] { for f in [true, false] {
                XCTAssertEqual(status(diving: d, real: r, unavailable: u, stale: s, surfacing: f),
                               legacy(d, r, u, s, f),
                               "diving=\(d) real=\(r) unavail=\(u) stale=\(s) surfacing=\(f)")
            }}}}
        }
    }

    func testConfirmedWaterExitDowngradesUnavailableToStale() {
        // S3′ (v2.0.1) — 사다리·보트 출수로 phase가 .diving에 남아도, 출수가 확정됐으면 갑판 위 SENSOR LOST를 막는다.
        XCTAssertEqual(DiveTickPlanner.sensorStatus(isDiving: true, isUsingRealSensors: true,
                                                    isUnavailable: true, isStale: false,
                                                    isSurfacing: false, waterExitConfirmed: true), .stale)
        XCTAssertEqual(DiveTickPlanner.sensorStatus(isDiving: true, isUsingRealSensors: true,
                                                    isUnavailable: true, isStale: false,
                                                    isSurfacing: false, waterExitConfirmed: false), .unavailable,
                       "출수 증거가 없으면 완화하지 않는다")
        XCTAssertEqual(DiveTickPlanner.sensorStatus(isDiving: false, isUsingRealSensors: true,
                                                    isUnavailable: true, isStale: true,
                                                    isSurfacing: false, waterExitConfirmed: true), .normal,
                       "S1이 여전히 먼저다")
    }
}
