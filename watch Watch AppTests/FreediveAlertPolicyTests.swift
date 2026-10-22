//
//  FreediveAlertPolicyTests.swift
//  watch Watch AppTests
//
//  2.2 (2026-09) 프리다이빙 정보 알림 — 순수 판정표(FreediveAlertPolicy).
//  언제 울리는가 · 중복 제거 · 잠수별 리셋 · 손상된 설정값을 표로 고정한다. 엔진 배선은 FreediveAlertEngineTests.
//

import XCTest
@testable import watch_Watch_App

final class FreediveAlertPolicyTests: XCTestCase {

    private typealias P = FreediveAlertPolicy

    private func depthConfig(interval: Double = 5, target: Double? = nil, time: Int? = nil,
                             reserved: [Int] = []) -> P.Config {
        P.Config(depthIntervalMeters: interval, timeIntervalSec: time, targetDepthMeters: target,
                 reservedSeconds: reserved)
    }

    // MARK: - 표지 번호

    func testDepthMarkIndexTable() {
        let cases: [(depth: Double, interval: Double, expected: Int)] = [
            (0, 5, 0), (4.99, 5, 0), (5.0, 5, 1), (9.9999999, 10, 1),   // 부동소수 여유 — 9.9999999는 10 m 표지
            (14.9, 5, 2), (15.0, 5, 3), (31, 10, 3),
            (6.096, 6.096, 1), (12.19, 6.096, 1), (12.192, 6.096, 2),  // 20 ft 간격
            (-1, 5, 0), (.nan, 5, 0), (.infinity, 5, 0), (10, 0, 0),
        ]
        for c in cases {
            XCTAssertEqual(P.depthMarkIndex(depth: c.depth, interval: c.interval), c.expected,
                           "depth \(c.depth) / interval \(c.interval)")
        }
    }

    func testTimeMarkIndexTable() {
        let cases: [(elapsed: Double, interval: Int, expected: Int)] = [
            (0, 30, 0), (29.9, 30, 0), (30, 30, 1), (59.99, 30, 1), (60, 30, 2), (95, 30, 3),
            (-3, 30, 0), (.nan, 30, 0), (100, 0, 0),
        ]
        for c in cases {
            XCTAssertEqual(P.timeMarkIndex(elapsed: c.elapsed, interval: c.interval), c.expected,
                           "elapsed \(c.elapsed) / interval \(c.interval)")
        }
    }

    // MARK: - 수심 표지

    /// 하강 프로파일 한 번 — 표지마다 정확히 한 번, 경계 흔들림·상승·재하강에서 다시 울리지 않는다.
    func testDepthMarksFireOncePerMarkAndNeverOnAscentOrJitter() {
        let config = depthConfig(interval: 5)
        var marks = P.DiveMarks()
        let profile: [Double] = [1, 3, 4.9, 5.0, 4.95, 5.05, 7, 10.2, 12, 9.8, 10.1, 15.3, 14, 8, 4, 1]
        var fired: [Double] = []
        for d in profile {
            let r = P.evaluate(depth: d, elapsed: 0, submerged: true, config: config, marks: marks,
                               targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
            marks = r.marks
            if case .depthMark(let m)? = r.alert { fired.append(m) }
        }
        XCTAssertEqual(fired, [5, 10, 15], "각 표지는 이번 잠수에서 처음 지날 때 한 번")
        XCTAssertEqual(marks.depthMark, 3)
    }

    /// 센서 따라잡기로 여러 표지를 한 번에 건너뛰면 가장 깊은 것 하나만 — 연타 금지.
    func testSkippedMarksAnnounceOnlyTheDeepest() {
        let r = P.evaluate(depth: 21, elapsed: 0, submerged: true, config: depthConfig(interval: 5),
                           marks: P.DiveMarks(depthMark: 1, timeMark: 0),
                           targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(r.alert, .depthMark(meters: 20))
        XCTAssertEqual(r.marks.depthMark, 4)
    }

    /// 목표 수심 알림이 울린 tick의 표지는 소진한다 — 같은 통과를 두 번 알리지 않는다.
    func testTargetOnTheSameTickConsumesTheMark() {
        let r = P.evaluate(depth: 30, elapsed: 0, submerged: true, config: depthConfig(interval: 10, target: 30),
                           marks: P.DiveMarks(depthMark: 2, timeMark: 0),
                           targetFiredThisTick: true, targetAnnounced: true, warningThisTick: false)
        XCTAssertNil(r.alert)
        XCTAssertEqual(r.marks.depthMark, 3, "소진 — 다음 tick에 다시 울리지 않는다")
    }

    /// 피트 간격 표지가 미터 목표 바로 옆에 오면(100 ft = 30.48 m vs 목표 30 m), **목표 알림이 이미 울린 뒤라면** 흡수된다.
    func testMarkWithinTheTargetWindowIsAbsorbedOnceTheTargetHasFired() {
        let tenFeet = 3.048
        let r = P.evaluate(depth: 30.6, elapsed: 0, submerged: true,
                           config: depthConfig(interval: tenFeet, target: 30),
                           marks: P.DiveMarks(depthMark: 9, timeMark: 0),     // 90 ft까지 지남
                           targetFiredThisTick: false, targetAnnounced: true, warningThisTick: false)
        XCTAssertNil(r.alert, "목표 30 m와 0.48 m 떨어진 100 ft 표지 — 목표 알림이 이미 알렸다")
        XCTAssertEqual(r.marks.depthMark, 10)
        // 목표 알림이 꺼져 있으면 흡수하지 않는다.
        let noTarget = P.evaluate(depth: 30.6, elapsed: 0, submerged: true,
                                  config: depthConfig(interval: tenFeet, target: nil),
                                  marks: P.DiveMarks(depthMark: 9, timeMark: 0),
                                  targetFiredThisTick: false, targetAnnounced: true, warningThisTick: false)
        XCTAssertEqual(noTarget.alert, .depthMark(meters: 10 * tenFeet))
    }

    /// (2.2 리뷰) 아직 울리지 않은 목표는 통과를 알리지 않았다 — 목표 100 ft(30.48 m)·간격 10 m에서 30.2 m에 턴하면
    ///   목표는 영영 울리지 않는다. 그때 30 m 표지까지 흡수하면 그 통과를 아무것도 알리지 않는다.
    ///
    /// 2.2 (오너 결정 2026-09-27 §5 — 의도한 기대값 변경): 종전 이 테스트는 30.2 m **하강 중에** 30 m 표지가 울린다고
    ///   고정했다. 그것이 곧 '목표 창 안의 얕은 표지가 목표보다 먼저 울린다'는, 오너가 불승인한 단위 의존 순서였다
    ///   (미터·미터 30 m / 10 m면 목표만 울린다). 이제 창 안의 얕은 표지는 **보류**했다가 — 목표가 울리면 소진, 목표에
    ///   닿지 않고 돌아서면(표지 수심에서 창만큼 올라오면) 그때 울린다. 30 m 통과가 아무 말 없이 지나가지 않는다는 2.2 리뷰의
    ///   요구는 그대로 지킨다.
    func testMarkNearAnUnfiredTargetIsHeldUntilTheTargetOrTheTurn() {
        let target = 100 * 0.3048
        let config = depthConfig(interval: 10, target: target)
        let held = P.evaluate(depth: 30.2, elapsed: 0, submerged: true, config: config,
                              marks: P.DiveMarks(depthMark: 2, timeMark: 0),
                              targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(held.alert, "목표 창 안의 얕은 표지가 목표보다 먼저 울렸다 — 표시 단위 격자가 순서를 바꾼다")
        XCTAssertEqual(held.marks.depthMark, 2, "보류한 표지를 소진했다 — 턴하면 아무것도 알리지 않는다")
        XCTAssertEqual(held.marks.heldDepthMark, 3)

        // 턴: 표지 수심에서 창(1 m)만큼 올라오기 전에는 조용하고, 올라오면 지나간 30 m를 한 번 알린다.
        let turning = P.evaluate(depth: 29.3, elapsed: 0, submerged: true, config: config, marks: held.marks,
                                 targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(turning.alert, "표지 근처의 흔들림에서 보류한 표지가 풀렸다")
        let turned = P.evaluate(depth: 28.9, elapsed: 0, submerged: true, config: config, marks: turning.marks,
                                targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(turned.alert, .depthMark(meters: 30), "목표 앞에서 턴했는데 30 m 통과를 알리지 않는다")
        XCTAssertEqual(turned.marks.depthMark, 3)
        XCTAssertEqual(turned.marks.heldDepthMark, 0)
        let again = P.evaluate(depth: 25, elapsed: 0, submerged: true, config: config, marks: turned.marks,
                               targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(again.alert, "보류했던 표지가 두 번 울렸다")

        // 턴하지 않고 목표에 닿으면 목표가 그 깊이를 알린다 — 보류분은 소진, 따로 울리지 않는다.
        let reached = P.evaluate(depth: 30.6, elapsed: 0, submerged: true, config: config, marks: held.marks,
                                 targetFiredThisTick: true, targetAnnounced: true, warningThisTick: false)
        XCTAssertNil(reached.alert)
        XCTAssertEqual(reached.marks.depthMark, 3)
        XCTAssertEqual(reached.marks.heldDepthMark, 0)
        // 같은 tick에 목표가 울리면 여전히 흡수(한 tick에 하나, 같은 통과를 두 번 알리지 않는다).
        let sameTick = P.evaluate(depth: 30.6, elapsed: 0, submerged: true, config: config,
                                  marks: P.DiveMarks(depthMark: 2, timeMark: 0),
                                  targetFiredThisTick: true, targetAnnounced: true, warningThisTick: false)
        XCTAssertNil(sameTick.alert)
        XCTAssertEqual(sameTick.marks.depthMark, 3)
        // 목표 알림이 꺼져 있으면 보류하지 않는다(종전대로 지나는 순간).
        let noTarget = P.evaluate(depth: 30.2, elapsed: 0, submerged: true, config: depthConfig(interval: 10, target: nil),
                                  marks: P.DiveMarks(depthMark: 2, timeMark: 0),
                                  targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(noTarget.alert, .depthMark(meters: 30))
    }

    /// 경고가 난 tick에는 미루고(소진하지 않음), 다음 tick에 울린다.
    func testWarningDefersTheMarkToTheNextTick() {
        let config = depthConfig(interval: 5)
        let deferred = P.evaluate(depth: 5.2, elapsed: 3, submerged: true, config: config, marks: P.DiveMarks(),
                                  targetFiredThisTick: false, targetAnnounced: false, warningThisTick: true)
        XCTAssertNil(deferred.alert)
        XCTAssertEqual(deferred.marks.depthMark, 0, "경고에 밀린 표지는 소진되지 않는다")
        let next = P.evaluate(depth: 6.0, elapsed: 4, submerged: true, config: config, marks: deferred.marks,
                              targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(next.alert, .depthMark(meters: 5))
    }

    // MARK: - 시간 표지

    func testTimeMarksFireOnEachIntervalWhileSubmerged() {
        let config = P.Config(timeIntervalSec: 30)
        var marks = P.DiveMarks()
        var fired: [Int] = []
        for t in stride(from: 0.0, through: 95.0, by: 1.0) {
            let r = P.evaluate(depth: nil, elapsed: t, submerged: true, config: config, marks: marks,
                               targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
            marks = r.marks
            if case .timeMark(let s)? = r.alert { fired.append(s) }
        }
        XCTAssertEqual(fired, [30, 60, 90])
    }

    /// 틱이 건너뛰어져도(AOD) 한 번만 — 가장 최근 표지.
    func testTimeMarksDoNotBurstAfterASkippedTickGap() {
        let r = P.evaluate(depth: nil, elapsed: 125, submerged: true, config: P.Config(timeIntervalSec: 30),
                           marks: P.DiveMarks(depthMark: 0, timeMark: 1), targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(r.alert, .timeMark(seconds: 120))
        XCTAssertEqual(r.marks.timeMark, 4)
    }

    /// 수면 확정 중(수심 경로의 수면 수심 위)에는 미룬다 — 재하강하면 그때 울린다.
    func testTimeMarkIsDeferredWhileNotSubmerged() {
        let config = P.Config(timeIntervalSec: 30)
        let atSurface = P.evaluate(depth: 0.3, elapsed: 30, submerged: false, config: config, marks: P.DiveMarks(),
                                   targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(atSurface.alert)
        XCTAssertEqual(atSurface.marks.timeMark, 0)
        let backDown = P.evaluate(depth: 1.2, elapsed: 31, submerged: true, config: config, marks: atSurface.marks,
                                  targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(backDown.alert, .timeMark(seconds: 30))
    }

    /// 한 tick에 하나 — 수심 표지가 울린 tick의 시간 표지는 다음 tick으로 미룬다.
    func testTimeMarkYieldsToADepthMarkOnTheSameTick() {
        let config = depthConfig(interval: 10, time: 20)
        let first = P.evaluate(depth: 10.1, elapsed: 20, submerged: true, config: config, marks: P.DiveMarks(),
                               targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(first.alert, .depthMark(meters: 10))
        XCTAssertEqual(first.marks.timeMark, 0, "밀린 시간 표지는 소진되지 않는다")
        let second = P.evaluate(depth: 11, elapsed: 21, submerged: true, config: config, marks: first.marks,
                                targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(second.alert, .timeMark(seconds: 20))
    }

    /// 다른 시간 알림(잠수 시간 한계 · STA 목표)과 2초 이내면 소진 — 그 알림이 이 순간을 알린다.
    func testTimeMarkCoincidingWithAReservedAlertIsConsumed() {
        let config = P.Config(timeIntervalSec: 30, reservedSeconds: [180])
        let r = P.evaluate(depth: nil, elapsed: 180, submerged: true, config: config,
                           marks: P.DiveMarks(depthMark: 0, timeMark: 5), targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(r.alert)
        XCTAssertEqual(r.marks.timeMark, 6)
        let near = P.evaluate(depth: nil, elapsed: 182, submerged: true, config: P.Config(timeIntervalSec: 182, reservedSeconds: [180]),
                              marks: P.DiveMarks(), targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(near.alert, "2초 이내")
        let far = P.evaluate(depth: nil, elapsed: 183, submerged: true, config: P.Config(timeIntervalSec: 183, reservedSeconds: [180]),
                             marks: P.DiveMarks(), targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertEqual(far.alert, .timeMark(seconds: 183))
    }

    // MARK: - 꺼짐 · 손상된 설정

    func testDisabledConfigNeverFires() {
        let r = P.evaluate(depth: 40, elapsed: 300, submerged: true, config: P.Config(), marks: P.DiveMarks(),
                           targetFiredThisTick: false, targetAnnounced: false, warningThisTick: false)
        XCTAssertNil(r.alert)
        XCTAssertEqual(r.marks, P.DiveMarks())
    }

    func testSanitizedIntervals() {
        XCTAssertNil(P.sanitizedDepthInterval(0))
        XCTAssertNil(P.sanitizedDepthInterval(-5))
        XCTAssertNil(P.sanitizedDepthInterval(.nan))
        XCTAssertEqual(P.sanitizedDepthInterval(0.2), P.minDepthIntervalMeters, "0.2 m 간격은 하한으로 — 폭주 방지")
        XCTAssertEqual(P.sanitizedDepthInterval(10), 10)
        XCTAssertNil(P.sanitizedTimeInterval(0))
        XCTAssertEqual(P.sanitizedTimeInterval(1), P.minTimeIntervalSec)
        XCTAssertEqual(P.sanitizedTimeInterval(30), 30)
    }

    // MARK: - 설정 → 경로별 스냅샷

    func testDefaultSettingsAreAllOff() {
        let s = FreediveSettings()
        XCTAssertFalse(s.enableDepthIntervalAlert)
        XCTAssertFalse(s.enableDiveTimeAlert)
        XCTAssertFalse(s.enableRestTimeAlert)
        let depth = P.Config(settings: s, depthPath: true, staticTarget: false)
        XCTAssertNil(depth.depthIntervalMeters)
        XCTAssertNil(depth.timeIntervalSec)
        XCTAssertNil(depth.restAlertSec)
        XCTAssertEqual(depth.targetDepthMeters, s.targetDepth, "목표 알림은 기존 설정(기본 ON) 그대로 — 흡수 판정에만 쓴다")
        XCTAssertEqual(depth.reservedSeconds, [s.maxDiveTime])
    }

    func testConfigGatesByPath() {
        var s = FreediveSettings()
        s.enableDepthIntervalAlert = true
        s.depthIntervalMeters = 5
        s.enableDiveTimeAlert = true
        s.diveTimeIntervalSec = 15
        s.enableRestTimeAlert = true
        s.restTimeAlertSec = 90
        s.staTargetTime = 150

        let depth = P.Config(settings: s, depthPath: true, staticTarget: false)
        XCTAssertEqual(depth.depthIntervalMeters, 5)
        XCTAssertEqual(depth.timeIntervalSec, 15)
        XCTAssertEqual(depth.restAlertSec, 90)

        let sta = P.Config(settings: s, depthPath: false, staticTarget: true)
        XCTAssertNil(sta.depthIntervalMeters, "수심 표지는 수심 종목 전용")
        XCTAssertNil(sta.targetDepthMeters)
        XCTAssertEqual(sta.reservedSeconds, [150], "STA 목표 시간 알림이 켜져 있으면 예약")
        XCTAssertEqual(sta.timeIntervalSec, 15)

        s.enableTargetAlarm = false
        XCTAssertEqual(P.Config(settings: s, depthPath: false, staticTarget: true).reservedSeconds, [])
        XCTAssertNil(P.Config(settings: s, depthPath: true, staticTarget: false).targetDepthMeters)

        let dyn = P.Config(settings: s, depthPath: false, staticTarget: false)
        XCTAssertEqual(dyn.reservedSeconds, [])
        XCTAssertNil(dyn.depthIntervalMeters)
    }

    // MARK: - 휴식 · 재개

    func testRestAlertDueTable() {
        let cases: [(elapsed: Double, target: Int?, hasTimer: Bool, fired: Bool, expected: Bool)] = [
            (119, 120, true, false, false),
            (120, 120, true, false, true),
            (500, 120, true, false, true),
            (500, 120, true, true, false),     // 휴식마다 한 번
            (500, 120, false, false, false),   // 첫 잠수 전 — 휴식 타이머 없음
            (500, nil, true, false, false),    // 꺼짐
            (500, 0, true, false, false),
            (.nan, 120, true, false, false),
        ]
        for c in cases {
            XCTAssertEqual(P.restAlertDue(restElapsed: c.elapsed, restAlertSec: c.target, hasRestTimer: c.hasTimer,
                                          alreadyFired: c.fired), c.expected, "\(c)")
        }
    }

    /// (2.2 리뷰) 휴식 부족 경고가 켜져 있으면 휴식 알림은 권장 휴식보다 먼저 울리지 않는다 — 알림을 믿고 내려간 다이버가
    ///   곧바로 앱의 휴식 부족 경고를 받지 않게. 경고가 꺼져 있으면(nil) 사용자 타이머 그대로.
    func testEffectiveRestAlertNeverPrecedesTheRecommendedRest() {
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 120, recommendedRest: 180), 180, "90초 잠수 ×2 = 3:00")
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 120, recommendedRest: 180.4), 181, "올림 — 배너 값이 권장보다 이르지 않게")
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 240, recommendedRest: 180), 240, "타이머가 더 길면 타이머")
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 120, recommendedRest: 120), 120)
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 60, recommendedRest: nil), 60, "경고 꺼짐 — CO₂ 테이블 등 자기 타이머")
        XCTAssertNil(P.effectiveRestAlertSec(restAlertSec: nil, recommendedRest: 180), "알림 꺼짐")
        XCTAssertNil(P.effectiveRestAlertSec(restAlertSec: 0, recommendedRest: 180))
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 120, recommendedRest: .nan), 120)
        XCTAssertEqual(P.effectiveRestAlertSec(restAlertSec: 120, recommendedRest: .infinity), 120)
    }

    func testRestLatchOnResume() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(P.restAlreadyPassedAtResume(restAlertSec: 120, lastSurfaceAt: now.addingTimeInterval(-200), now: now))
        XCTAssertFalse(P.restAlreadyPassedAtResume(restAlertSec: 120, lastSurfaceAt: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(P.restAlreadyPassedAtResume(restAlertSec: nil, lastSurfaceAt: now.addingTimeInterval(-600), now: now))
        XCTAssertFalse(P.restAlreadyPassedAtResume(restAlertSec: 120, lastSurfaceAt: nil, now: now))
    }

    func testResumedMarksSkipWhatWasAlreadyPassed() {
        let config = P.Config(depthIntervalMeters: 5, timeIntervalSec: 30)
        let m = P.DiveMarks.resumed(maxDepth: 17, elapsed: 65, config: config)
        XCTAssertEqual(m, P.DiveMarks(depthMark: 3, timeMark: 2))
        XCTAssertEqual(P.DiveMarks.resumed(maxDepth: 17, elapsed: 65, config: P.Config()), P.DiveMarks())
    }
}
