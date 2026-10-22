//
//  DiveStateEngineStuckShallowTests.swift
//  watch Watch AppTests
//
//  Regression lock for the SAFETY-CRITICAL STUCK-SHALLOW obligation guard in
//  DiveStateEngine (DiveStateEngine.swift tickDiving ~L437-455 / tickSurfacing ~L494-505).
//
//  Background (the bug being locked):
//    A real ocean dive surfaced and the depth filter froze at ~2.4 m. The engine
//    could not reach surfaceConfirmDepth (0.6 m), so it stayed in .diving forever.
//    The v4.0 fix added a STUCK-SHALLOW force-end: depth<5 m + |v|<gate for
//    stuckShallowTimeoutSec (v1.1.5: 150 s) → force .postDive.
//    v4.1 then SUPPRESSED that force-end while a deco/safety-stop obligation was
//    pending, so a real obligation is not aborted.
//    v4.1.1 (the regression under test) narrowed the safety-stop suppression to
//    ONLY apply when depth >= safetyStopDepthRange.lowerBound (3.0 m). Otherwise a
//    safety stop that the AlarmEngine could never complete (frozen below 3 m) would
//    keep safetyStopActive == true permanently and re-trap the dive forever.
//
//      obligationPending = decoRequired
//                       || (safetyStopActive && depth >= safetyStopDepthRange.lowerBound)
//
//  These tests drive the public FSM (`tick(StateEngineInput) -> StateEngineOutput`)
//  deterministically: first submerge to >=10 m so hasEverSubmerged is set and the
//  phase is .diving, then hold a stuck-shallow condition (depth<5 m, |v|<0.05) for
//  exactly stuckShallowTimeoutSec ticks and assert on the transition result.
//
//  watchOS note: methods that allocate the @MainActor engine must be `async`
//  (main-actor-isolated-deinit back-deploy crash otherwise).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DiveStateEngineStuckShallowTests: XCTestCase {

    // Velocity that is unambiguously "still" for the stuck-shallow gate (|v| < 0.05).
    private let stillVelocity = 0.0
    // A clearly-descending velocity for natural dive entry (> diveEntryMinVelocity 0.15).
    private let descendVelocity = 0.6

    /// Build one tick input. decoRequired / safetyStopActive default to false; the
    /// caller overrides them to model an obligation. isDebugMode is always false so
    /// the natural sustain logic runs (debug mode shortcuts entry to 1 s).
    /// v1.1.5: 기존 테스트들은 '출수 후 필터 고착'(원 필드 버그) 시나리오를 모델링하므로
    /// evidence 기본값을 .confirmedExited로 둔다 — 강제 종료 경로가 기존대로 검증된다.
    private func input(depth: Double,
                       velocity: Double,
                       deco: Bool = false,
                       safetyStop: Bool = false,
                       sensorLost: Bool = false,
                       evidence: WaterContactEvidence = .confirmedExited) -> StateEngineInput {
        StateEngineInput(
            depth: depth,
            velocity: velocity,
            decoRequired: deco,
            safetyStopActive: safetyStop,
            isDebugMode: false,
            isSensorUnavailable: sensorLost,
            waterContactEvidence: evidence
        )
    }

    /// Drive the engine from .idle to .diving via the natural entry path, then submerge
    /// to >= safetyStopMinDiveDepth so hasEverSubmerged is set (mirrors DiveMainView.tick1s
    /// feeding depth/velocity each second). Returns with phase == .diving, depth deep.
    /// No transition asserted here beyond the final phase; entry itself is covered elsewhere.
    private func makeSubmergedDivingEngine() -> DiveStateEngine {
        let e = DiveStateEngine()

        // idle → diving: depth > diveEntryDepth (1.2) + descending for diveEntrySustainSec (3) ticks.
        for _ in 0..<(DiveThresholds.diveEntrySustainSec) {
            _ = e.tick(input(depth: 5.0, velocity: descendVelocity))
        }
        XCTAssertEqual(e.phase, .diving, "precondition: natural entry must reach .diving")

        // Submerge well past safety-stop min dive depth (>=10 m) so hasEverSubmerged is true.
        // (hasEverSubmerged is set inside tickDiving once depth > diveEntryDepth, which already
        //  happened above, but go deep to model a real dive and keep the stuck-shallow gate honest.)
        for _ in 0..<5 {
            _ = e.tick(input(depth: 15.0, velocity: stillVelocity))
        }
        XCTAssertTrue(e.hasEverSubmerged, "precondition: hasEverSubmerged must be set after >=10 m")
        XCTAssertEqual(e.phase, .diving)
        return e
    }

    /// Natural diving → surfacing 경로를 통과해 surfacing 위상을 만든다.
    private func makeSurfacingEngine(evidence: WaterContactEvidence) -> DiveStateEngine {
        let e = makeSubmergedDivingEngine()
        for _ in 0..<(DiveThresholds.emergencySurfaceSec + 2) {
            _ = e.tick(input(depth: 0.3, velocity: stillVelocity, evidence: evidence))
            if e.phase == .surfacing { break }
        }
        XCTAssertEqual(e.phase, .surfacing, "precondition: surface confirmation must reach .surfacing")
        return e
    }

    /// Hold a stuck-shallow condition for `ticks` ticks and return whether a force-end
    /// to .postDive fired during that window. Stops early on the transition.
    @discardableResult
    private func holdStuckShallow(_ e: DiveStateEngine,
                                  depth: Double,
                                  deco: Bool,
                                  safetyStop: Bool,
                                  ticks: Int) -> Bool {
        for _ in 0..<ticks {
            let out = e.tick(input(depth: depth, velocity: stillVelocity,
                                   deco: deco, safetyStop: safetyStop))
            if let t = out.transition, t.to == .postDive {
                return true
            }
        }
        return false
    }

    // MARK: - (a) No obligation → force-end fires

    func testA_noObligation_forceEndsToPostDive() async {
        let e = makeSubmergedDivingEngine()
        // depth 2.4 m, still, no deco / no safety stop → after stuckShallowTimeoutSec the
        // force-end must fire (.diving → .postDive). Give it the exact timeout budget.
        let fired = holdStuckShallow(e, depth: 2.4, deco: false, safetyStop: false,
                                     ticks: DiveThresholds.stuckShallowTimeoutSec)
        XCTAssertTrue(fired, "no obligation: stuck-shallow force-end must fire")
        XCTAssertEqual(e.phase, .postDive, "engine must be in .postDive after force-end")
        // v1.1.4 (2026-07, 안전 리뷰 P2): 전용 사유로 기록 — 정상 수면 종료(.surfaceTimeout)와 구분.
        XCTAssertEqual(e.lastPostDiveReason, .stuckShallow,
                       "stuck-shallow force-end is reported as .stuckShallow (distinct from surface auto-end)")
    }

    // MARK: - (a') v1.1.5: water-contact evidence gate (owner decision — no auto-end without exit evidence)

    func testH_waterContactSubmerged_forceEndSuppressed_untilExitConfirmed() async {
        let e = makeSubmergedDivingEngine()
        // .submerged(물속 증거) 동안에는 타임아웃의 2배를 버텨도 강제 종료가 발화하면 안 된다 —
        // 얕은 훈련/촬영/호버링의 진짜 다이버 보호(오너 결정).
        var fired = false
        for _ in 0..<(DiveThresholds.stuckShallowTimeoutSec * 2) {
            let out = e.tick(input(depth: 2.4, velocity: stillVelocity, evidence: .submerged))
            if let t = out.transition, t.to == .postDive { fired = true; break }
        }
        XCTAssertFalse(fired, "submerged evidence: stuck-shallow force-end must be suppressed")
        XCTAssertEqual(e.phase, .diving, "dive must continue while submerged evidence persists")
        // 출수 확정(.confirmedExited) 시: 카운터는 이미 누적돼 있으므로 수 tick 내 즉시 발화 —
        // 원래 필드 버그(출수 후 필터 고착 → 워터락 감금)의 페일세이프가 유지됨을 검증.
        let firedAfterExit = holdStuckShallow(e, depth: 2.4, deco: false, safetyStop: false, ticks: 5)
        XCTAssertTrue(firedAfterExit, "exit confirmed: force-end must fire promptly (counter already accrued)")
        XCTAssertEqual(e.lastPostDiveReason, .stuckShallow)
    }

    func testI_waterContactUnknown_forceEndSuppressed() async {
        let e = makeSubmergedDivingEngine()
        // v1.1.5 (외부 리뷰 P1): .unknown(권한 거부/미지원/이벤트 누락 — 증거 '부재')은 출수 증거가
        // 아니므로 강제 종료 금지 — 증거 부재를 출수로 간주하던 Bool 구현의 결함을 고정하는 회귀 테스트.
        var fired = false
        for _ in 0..<(DiveThresholds.stuckShallowTimeoutSec * 2) {
            let out = e.tick(input(depth: 2.4, velocity: stillVelocity, evidence: .unknown))
            if let t = out.transition, t.to == .postDive { fired = true; break }
        }
        XCTAssertFalse(fired, "unknown evidence: absence of evidence must not auto-end the dive")
        XCTAssertEqual(e.phase, .diving)
    }

    // MARK: - (b) Safety stop at a valid stop depth → suppressed

    func testB_safetyStopAtValidDepth_forceEndSuppressed() async {
        let e = makeSubmergedDivingEngine()
        // depth 4.0 m (inside safetyStopDepthRange 3.0...6.0), safetyStopActive → suppressed.
        // Hold for well beyond the timeout to prove it never fires.
        let fired = holdStuckShallow(e, depth: 4.0, deco: false, safetyStop: true,
                                     ticks: DiveThresholds.stuckShallowTimeoutSec * 2)
        XCTAssertFalse(fired, "valid-depth safety stop must SUPPRESS the stuck-shallow force-end")
        XCTAssertEqual(e.phase, .diving, "a real safety stop must keep the dive alive")
    }

    // MARK: - (c) Safety stop frozen BELOW the band → force-end still fires (the fix)

    func testC_safetyStopBelowBand_forceEndStillFires() async {
        let e = makeSubmergedDivingEngine()
        // depth 2.4 m (< safetyStopDepthRange.lowerBound 3.0), safetyStopActive frozen-on.
        // This is the regression: a too-shallow safety stop can never complete, so it must
        // NOT suppress the force-end, otherwise the dive is trapped forever.
        XCTAssertLessThan(2.4, DiveThresholds.safetyStopDepthRange.lowerBound,
                          "test premise: 2.4 m is below the valid safety-stop band")
        let fired = holdStuckShallow(e, depth: 2.4, deco: false, safetyStop: true,
                                     ticks: DiveThresholds.stuckShallowTimeoutSec)
        XCTAssertTrue(fired, "below-band safety stop must NOT trap the dive — force-end must still fire")
        XCTAssertEqual(e.phase, .postDive)
    }

    // MARK: - (d) Deco required → suppressed (deco self-clears via off-gassing in real use)

    func testD_decoRequired_forceEndSuppressed() async {
        let e = makeSubmergedDivingEngine()
        // depth 2.4 m, still, decoRequired = true → suppressed regardless of depth.
        // Documented: in real use deco self-clears via off-gassing, after which the next
        // stuck-shallow window force-ends normally; this test only locks that an ACTIVE
        // deco obligation blocks the immediate force-end (no premature deco abort).
        let fired = holdStuckShallow(e, depth: 2.4, deco: true, safetyStop: false,
                                     ticks: DiveThresholds.stuckShallowTimeoutSec * 2)
        XCTAssertFalse(fired, "active deco obligation must SUPPRESS the stuck-shallow force-end")
        XCTAssertEqual(e.phase, .diving, "deco obligation must keep the dive alive")
    }

    // MARK: - (e) Sanity: counter keeps accruing under obligation, so force-end fires
    //              immediately once the obligation clears (stuck recovery is not delayed).

    func testE_obligationClears_forceEndFiresPromptly() async {
        let e = makeSubmergedDivingEngine()
        // Hold stuck-shallow under a deco obligation for the full timeout — suppressed.
        let suppressed = holdStuckShallow(e, depth: 2.4, deco: true, safetyStop: false,
                                          ticks: DiveThresholds.stuckShallowTimeoutSec)
        XCTAssertFalse(suppressed)
        XCTAssertEqual(e.phase, .diving)

        // Now the obligation clears. The internal counter has been accruing the whole time
        // (per the v4.1 comment "카운터는 계속 증가"), so a single un-obligated stuck tick
        // should trip the force-end without waiting another full timeout.
        let out = e.tick(input(depth: 2.4, velocity: stillVelocity, deco: false, safetyStop: false))
        XCTAssertEqual(out.transition?.to, .postDive,
                       "once obligation clears, the already-accrued counter force-ends promptly")
        XCTAssertEqual(e.phase, .postDive)
    }

    // MARK: - (f) USER-REPORTED BUG (v1.1.4): a safety stop COMPLETING at a valid
    //              stop depth (3–6 m) must NOT immediately force-end the dive.
    //
    //  Reproduction of the field report: "at 3 m, the moment the safety stop ends,
    //  the dive-end message + waterlock unlock appear." Mechanism: during the 3-min
    //  stop the stuck-shallow counter accrues past the timeout (only the force-END
    //  is suppressed, not the increment); the instant safetyStopActive clears, the
    //  accrued counter trips an immediate .postDive at depth. The fix resets the counter
    //  on the obligation-clear edge when depth >= 3 m, so a FRESH stuck window is required
    //  — which a normal ascent (|v|>gate) never satisfies. Sub-3 m stuck recovery
    //  (testC/E) is unaffected because the reset is gated on depth >= 3 m.

    func testF_safetyStopCompletesAtValidDepth_noImmediateForceEnd() async {
        let e = makeSubmergedDivingEngine()
        // 1) Full safety stop at 4 m (valid band): force-end suppressed, counter accrues
        //    well past the timeout.
        let firedDuringStop = holdStuckShallow(e, depth: 4.0, deco: false, safetyStop: true,
                                               ticks: DiveThresholds.stuckShallowTimeoutSec * 2)
        XCTAssertFalse(firedDuringStop, "safety stop must suppress force-end while counting")
        XCTAssertEqual(e.phase, .diving)

        // 2) Stop COMPLETES (safetyStopActive → false) while the diver is still at 4 m.
        //    The accrued counter must NOT immediately force-end: the obligation-clear edge
        //    at >= 3 m resets it. Hold a sub-timeout grace window still at 4 m, motionless.
        let graceTicks = DiveThresholds.stuckShallowTimeoutSec - 10   // < timeout
        let firedAfterComplete = holdStuckShallow(e, depth: 4.0, deco: false, safetyStop: false,
                                                  ticks: graceTicks)
        XCTAssertFalse(firedAfterComplete,
                       "BUG: dive must NOT force-end the instant the safety stop completes at 4 m")
        XCTAssertEqual(e.phase, .diving, "dive stays alive at 4 m after the safety stop completes")
    }

    // MARK: - (g) After the safety stop completes, a normal ascent must end the dive via
    //              the surface-confirm path (.surfacing at depth < 0.6 m), never via a
    //              force-end at depth. Locks "end only after surface (0 m) is reached."

    func testG_safetyStopCompletesThenAscends_endsViaSurfacingNotForceEnd() async {
        let e = makeSubmergedDivingEngine()
        // Full safety stop at 4 m, then the completion edge (safetyStopActive → false).
        _ = holdStuckShallow(e, depth: 4.0, deco: false, safetyStop: true,
                             ticks: DiveThresholds.stuckShallowTimeoutSec + 5)
        _ = e.tick(input(depth: 4.0, velocity: stillVelocity, deco: false, safetyStop: false))
        XCTAssertEqual(e.phase, .diving, "no immediate force-end at completion")

        // Ascend 4 m → surface at ~0.3 m/s (negative = ascending). |v| > gate keeps the
        // stuck counter reset; the dive must never force-end at depth during ascent.
        var depth = 4.0
        while depth > 0.6 {
            depth = max(0.4, depth - 0.3)
            let out = e.tick(input(depth: depth, velocity: -0.3, deco: false, safetyStop: false))
            XCTAssertNotEqual(out.transition?.to, .postDive,
                              "ascending diver must never force-end at depth (depth=\(depth)m)")
        }

        // Hold at the surface (depth < 0.6 m, still) → surface-confirm → .surfacing.
        var reachedSurfacing = false
        for _ in 0..<(DiveThresholds.emergencySurfaceSec + 2) {
            let out = e.tick(input(depth: 0.3, velocity: stillVelocity, deco: false, safetyStop: false))
            if out.transition?.to == .surfacing { reachedSurfacing = true }
        }
        XCTAssertTrue(reachedSurfacing,
                      "normal end path: surface confirm at <0.6 m → .surfacing (not a force-end at depth)")
        XCTAssertEqual(e.phase, .surfacing)
    }

    // MARK: - (h) surfacing stuck-shallow에도 독립적 출수 증거 필수

    func testJ_surfacingStuckShallow_submergedDoesNotAutoEnd() async {
        let e = makeSurfacingEngine(evidence: .submerged)

        for _ in 0..<(DiveThresholds.stuckShallowSurfacingTimeoutSec * 2) {
            let out = e.tick(input(depth: 1.1, velocity: stillVelocity, evidence: .submerged))
            XCTAssertNotEqual(out.transition?.to, .postDive)
        }

        XCTAssertEqual(e.phase, .surfacing,
                       "surfacing stuck-shallow must not end while water-contact says submerged")
    }

    func testK_surfacingStuckShallow_unknownDoesNotAutoEnd() async {
        let e = makeSurfacingEngine(evidence: .unknown)

        for _ in 0..<(DiveThresholds.stuckShallowSurfacingTimeoutSec * 2) {
            let out = e.tick(input(depth: 1.1, velocity: stillVelocity, evidence: .unknown))
            XCTAssertNotEqual(out.transition?.to, .postDive)
        }

        XCTAssertEqual(e.phase, .surfacing,
                       "missing water-contact evidence is not proof of exit")
    }

    func testL_surfacingStuckShallow_endsAfterExitConfirmed() async {
        let e = makeSurfacingEngine(evidence: .unknown)

        // 타임아웃은 누적하되 출수 증거가 없으면 종료되지 않는다.
        for _ in 0..<DiveThresholds.stuckShallowSurfacingTimeoutSec {
            _ = e.tick(input(depth: 1.1, velocity: stillVelocity, evidence: .unknown))
        }
        XCTAssertEqual(e.phase, .surfacing)

        // 독립적 출수 이벤트가 뒤늦게 도착하면 누적된 타임아웃을 즉시 해소한다.
        let out = e.tick(input(depth: 1.1, velocity: stillVelocity, evidence: .confirmedExited))
        XCTAssertEqual(out.transition?.to, .postDive)
        XCTAssertEqual(e.lastPostDiveReason, .stuckShallow)
    }
}
