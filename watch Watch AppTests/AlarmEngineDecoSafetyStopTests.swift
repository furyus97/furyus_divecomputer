//
//  AlarmEngineDecoSafetyStopTests.swift
//  watch Watch AppTests
//
//  A dive that incurred a decompression obligation at any point must NOT raise a
//  "safety stop incomplete" caution haptic/banner on dive-end — that would be a false
//  alarm for a diver who correctly cleared deco. A non-deco dive that skips the
//  recommended safety stop must STILL warn.
//  Whether a safety stop is still asked for after deco (and for how long) is a separate
//  rule — AlarmEngine.safetyStopAfterDecoPolicy, pinned by SafetyStopAfterDecoTests.
//
//  These drive the public AlarmEngine.tick(AlarmInput) the same way DiveMainView.tick1s
//  feeds it each second: dive deep enough to arm the safety stop (maxDepthReached >= 10),
//  bring it into .counting at a valid stop depth, then transition the phase out of
//  .diving and assert on the incomplete signal.
//
//  watchOS note: methods that allocate the @MainActor engine must be `async`.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class AlarmEngineDecoSafetyStopTests: XCTestCase {

    private func input(depth: Double,
                       deco: Bool,
                       phase: DivePhaseV2,
                       isDiving: Bool = true,
                       maxDepth: Double = 15.0) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth
        i.calcDepth = depth
        i.bypassSnapDepth = depth
        i.decoRequired = deco
        i.isDiving = isDiving
        i.maxDepthReached = maxDepth
        i.phase = phase
        i.ndl = deco ? 0 : 99
        // Past the sensor-stabilization guard (diveSeconds >= sensorStabilizationSec, 3s)
        // so evaluateRules actually runs — otherwise alarms are blocked and NDL tests
        // would pass trivially.
        i.diveSeconds = 60
        return i
    }

    private func hasSafetyStopCaution(_ e: AlarmEngine) -> Bool {
        e.hapticQueue.contains { $0.alarmType == .safetyStop && $0.level == .caution }
    }

    /// Arm + bring the safety stop to `.counting` at 4 m, optionally under a deco
    /// obligation that then clears, then push one tick out of `.diving`.
    private func runToSurfacing(deco: Bool) -> AlarmEngine {
        let e = AlarmEngine()
        e.reset()

        // Deep tick → maxDepthReached >= 10 arms the safety stop (.pending).
        e.tick(input(depth: 15.0, deco: deco, phase: .diving))

        // If this was a deco dive, model the obligation persisting then clearing:
        // a couple of deco ticks (stop stays .pending — deco blocks counting),
        // after which deco is gone for the rest.
        if deco {
            e.tick(input(depth: 6.0, deco: true, phase: .diving))
            e.tick(input(depth: 6.0, deco: true, phase: .diving))
        }

        // At a valid stop depth (4 m) with no deco → .pending → .counting (entry
        // hysteresis is 2 ticks). A few ticks to be safely in .counting.
        for _ in 0..<4 {
            e.tick(input(depth: 4.0, deco: false, phase: .diving))
        }

        // Transition out of .diving (surface) WITHOUT having held the stop to
        // completion. previousPhase is now .diving, so the incomplete check fires.
        e.tick(input(depth: 0.5, deco: false, phase: .surfacing, isDiving: false))
        return e
    }

    // MARK: - deco dive → NO false incomplete caution

    func testDecoDive_safetyStopNotFlaggedIncomplete() async {
        let e = runToSurfacing(deco: true)
        XCTAssertFalse(e.safetyStop.showIncompleteBanner,
                       "deco dive: safety stop must NOT be flagged incomplete (deco subsumes it)")
        XCTAssertFalse(e.safetyStop.wasIncomplete,
                       "deco dive: wasIncomplete must stay false → loggableCompletion = nil (not required)")
        XCTAssertFalse(hasSafetyStopCaution(e),
                       "deco dive: no 'safety stop incomplete' caution haptic for a completed deco dive")
    }

    // MARK: - non-deco dive → incomplete caution STILL fires (control / no regression)

    func testNonDecoDive_safetyStopStillFlaggedIncomplete() async {
        let e = runToSurfacing(deco: false)
        XCTAssertTrue(e.safetyStop.showIncompleteBanner,
                      "non-deco dive: skipping the recommended safety stop must still warn")
        XCTAssertTrue(e.safetyStop.wasIncomplete,
                      "non-deco dive: wasIncomplete must be true → loggableCompletion = false (recommended, missed)")
        XCTAssertTrue(hasSafetyStopCaution(e),
                      "non-deco dive: the incomplete caution haptic must still fire")
    }

    // MARK: - NDL alarm suppressed DURING the safety-stop countdown (user report)

    /// A diver who exceeded NDL, then ascended to a 3–6 m safety stop, kept getting
    /// NDL alarm chip + repeated haptics during the stop — not actionable, confusing.
    /// NDL alarms must be suppressed while the safety stop is actively counting.

    func testSafetyStopCounting_ndlAlarmSuppressed() async {
        let e = AlarmEngine()
        e.reset()

        // Arm the stop (deep) then bring it to .counting at 4 m, with NDL pinned at 0
        // (would otherwise fire the NDL-critical alarm every tick).
        var deep = input(depth: 15.0, deco: false, phase: .diving)
        deep.ndl = 0
        e.tick(deep)
        for _ in 0..<6 {
            var t = input(depth: 4.0, deco: false, phase: .diving)
            t.ndl = 0
            e.tick(t)
        }

        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ndl },
                       "NDL alarm must be suppressed while the safety stop is counting")
        XCTAssertFalse(e.hapticQueue.contains { $0.alarmType == .ndl },
                       "no NDL haptic during safety-stop counting")
    }

    /// Control: the same NDL=0 at depth WITHOUT an active safety-stop countdown must
    /// still raise the NDL alarm (suppression is specific to the counting phase, not
    /// a blanket NDL kill).

    func testDeepNoSafetyStopCounting_ndlAlarmStillFires() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<3 {
            var t = input(depth: 30.0, deco: false, phase: .diving, maxDepth: 30.0)
            t.ndl = 0
            e.tick(t)
        }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ndl },
                      "NDL alarm must still fire at depth when not in a safety-stop countdown")
    }

    // MARK: - v1.1.4 (2026-07 실사용 감사 HIGH): 안전정지 배너가 warning+ 알람을 가리지 않는다
    //
    // .completed는 재하강(>6m) 전까지 다이브 끝까지 유지되고, 예전 updateBanner는 이 분기가
    // topPriorityAlarm보다 먼저 return해 최종 상승의 급상승 CRITICAL이 모든 시각 채널(배너 레벨 →
    // 원인칩/수심색/AOD)에서 사라졌다(햅틱만 동작). counting 중에도 deco만 예외라 동일 마스킹.

    /// Drive a full stop to .completed at 5 m (tick-decrement path), then a runaway ascent:
    /// the banner must escalate to CRITICAL, not stay on the info "SAFETY STOP COMPLETE".
    func testCompletedSafetyStop_doesNotMaskAscentCritical() async {
        let e = AlarmEngine()
        e.reset()
        // Arm (deep) → counting at 5 m → complete (200 ticks > totalSeconds, tick-decrement path).
        e.tick(input(depth: 15.0, deco: false, phase: .diving))
        for _ in 0..<200 { e.tick(input(depth: 5.0, deco: false, phase: .diving)) }
        XCTAssertTrue(e.safetyStop.isCompleted, "precondition: stop completed after full countdown at 5 m")

        // Runaway buoyant ascent: 15 m/min (ascentRate is negative-up), several ticks past sustain.
        for d in [4.0, 3.0, 2.0, 1.5] {
            var i = input(depth: d, deco: false, phase: .diving)
            i.ascentRate = -15.0
            e.tick(i)
        }

        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .critical },
                      "precondition: ascent-rate CRITICAL genuinely active")
        XCTAssertEqual(e.bannerState.level, .critical,
                       "SAFETY: the completed-stop info banner must not mask an ascent-rate CRITICAL")
    }

    /// Same masking check while the stop is still .counting (panic ascent from the stop).
    func testCountingSafetyStop_doesNotMaskAscentCritical() async {
        let e = AlarmEngine()
        e.reset()
        e.tick(input(depth: 15.0, deco: false, phase: .diving))
        // Enter counting at 5 m (entry hysteresis).
        for _ in 0..<5 { e.tick(input(depth: 5.0, deco: false, phase: .diving)) }
        XCTAssertTrue(e.safetyStop.isActive, "precondition: stop is counting")

        for d in [4.0, 3.0, 2.0, 1.5] {
            var i = input(depth: d, deco: false, phase: .diving)
            i.ascentRate = -15.0
            e.tick(i)
        }

        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .critical },
                      "precondition: ascent-rate CRITICAL genuinely active")
        XCTAssertEqual(e.bannerState.level, .critical,
                       "SAFETY: the counting banner must not mask an ascent-rate CRITICAL")
    }

    /// Control: with no urgent alarm, the completed-stop info banner still shows (behavior kept).
    func testCompletedSafetyStop_bannerShownWhenNoAlarm() async {
        let e = AlarmEngine()
        e.reset()
        e.tick(input(depth: 15.0, deco: false, phase: .diving))
        for _ in 0..<200 { e.tick(input(depth: 5.0, deco: false, phase: .diving)) }
        XCTAssertTrue(e.safetyStop.isCompleted)
        e.tick(input(depth: 4.5, deco: false, phase: .diving))
        XCTAssertEqual(e.bannerState.level, .info,
                       "completion banner remains when nothing urgent is active")
    }

    // MARK: - v1.1.4 (2026-07 실사용 감사): 사용자 NDL 조기 경고 임계 배선 (죽은 설정 → CAUTION 상한)

    /// decoTimeRemaining=15 → NDL 12에서 caution이 이미 활성(기존엔 5분에야 첫 경고).
    func testUserNdlEarlyThreshold_cautionFiresAboveFive() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<5 {
            var t = input(depth: 25.0, deco: false, phase: .diving, maxDepth: 25.0)
            t.ndl = 12
            t.ndlEarlyWarningMinutes = 15
            e.tick(t)
        }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ndl && $0.level == .caution },
                      "user threshold 15 must raise the NDL caution already at NDL 12")
    }

    /// 하한 보장: 임계를 1로 설정해도 NDL 5에서는 여전히 caution(max(5,·) 플로어 — 오늘보다 덜 경고 금지).
    func testUserNdlEarlyThreshold_floorAtFive() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<5 {
            var t = input(depth: 25.0, deco: false, phase: .diving, maxDepth: 25.0)
            t.ndl = 5
            t.ndlEarlyWarningMinutes = 1
            e.tick(t)
        }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ndl && $0.level == .caution },
                      "threshold below 5 must not weaken the hardcoded 5-min caution floor")
    }

    // MARK: - v1.1.4 (2026-07 안전 리뷰 P1): alarmMinDepth 게이트가 bypassSnapDepth 알람을 죽이지 않는다
    //
    // 표시 수심이 센서 stuck 후 surface snap으로 <1m에 고정돼도, 스냅 면역 bypassSnapDepth가 위험
    // 수심을 들고 있으면(천장 위반 등) 알람 평가가 계속되어야 한다. 예전 게이트는 표시 수심만 봐서
    // clearAll()로 활성 CRITICAL까지 지웠다(v4.0.8 S1 / ALARM-001 설계 무력화).

    /// 표시 0.4m(snap 고착) + bypass 4.0m + ceiling 6m(위반) → deco CRITICAL이 살아 있어야 한다.
    func testSnappedDisplayDepth_bypassCeilingViolationStillAlarms() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<5 {
            var t = input(depth: 0.4, deco: true, phase: .diving, maxDepth: 25.0)
            t.bypassSnapDepth = 4.0   // 실제(스냅 면역) 수심 — ceiling 6m보다 얕음 = 위반
            t.ceiling = 6.0
            e.tick(t)
        }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .deco && $0.level == .critical },
                      "SAFETY: snapped display depth must not gate off the bypass-based ceiling-violation CRITICAL")
    }

    /// 컨트롤: 진짜 수면(둘 다 <1m)은 기존대로 완전 차단(0~1m 진동 0회 목표 불변).
    func testGenuineSurface_bothDepthsShallow_alarmsStillBlocked() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<5 {
            var t = input(depth: 0.4, deco: true, phase: .diving, maxDepth: 25.0)
            t.bypassSnapDepth = 0.4
            t.ceiling = 6.0
            e.tick(t)
        }
        XCTAssertTrue(e.activeAlarms.isEmpty,
                      "genuine surface (both depths < 1 m) must keep the zero-alarm guarantee")
    }

    // MARK: - Ascent-rate false-negative regression (v1.1.6)

    /// One 1 Hz tick at a mid-depth ascent of `rate` m/min (ascending = negative ascentRate).
    private func ascentInput(rate: Double) -> AlarmInput {
        var i = input(depth: 10.0, deco: false, phase: .diving, maxDepth: 25.0)
        i.ascentRate = -rate     // negative = ascending; rule uses -ascentRate
        return i
    }

    /// A genuinely dangerous, sustained ~15 m/min ascent whose 1 Hz reading oscillates
    /// across the 15 m/min band boundary must STILL raise at least a WARNING.
    /// Before v1.1.6 the disjoint bands (12≤r<15 vs r≥15) reset each other's sustain
    /// counter every tick, so neither reached threshold → complete silence (false negative).
    func testAscent_boundaryStraddle_stillAlarms() async {
        let e = AlarmEngine()
        e.reset()
        // 8 s of 14.5 ↔ 15.5 m/min — never 3 consecutive in the old CRITICAL or WARNING band alone.
        let seq = [14.5, 15.5, 14.5, 15.5, 14.5, 15.5, 14.5, 15.5]
        for r in seq { e.tick(ascentInput(rate: r)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level >= .warning },
                      "SAFETY: a sustained ~15 m/min ascent straddling the band boundary must raise at least WARNING")
    }

    /// Control: a clean, steady 16 m/min ascent raises CRITICAL (unchanged behavior).
    func testAscent_steadyFast_raisesCritical() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<4 { e.tick(ascentInput(rate: 16.0)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .critical },
                      "steady 16 m/min ascent must raise CRITICAL")
    }

    /// Control: a benign slow ascent (5 m/min) raises no ascent alarm (no over-alarming).
    func testAscent_slow_noAlarm() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<6 { e.tick(ascentInput(rate: 5.0)) }
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate },
                       "slow 5 m/min ascent must not raise any ascent alarm")
    }
}
