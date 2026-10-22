//
//  DiveSessionControllerRecoveryHoldTests.swift
//  watch Watch AppTests
//
//  Regression lock for the SAFETY-CRITICAL underwater-reboot recovery depth-gate in
//  DiveSessionController.checkRecoveryTimeout() (DiveSessionController.swift ~L359-399).
//
//  Background (the invariant being locked — user decision "수중 추정 시 종료 보류"):
//    On an underwater reboot, restoreFromPersistence() re-enters recovery
//    (pendingUnderwaterRecovery = true) and waits up to recoveryTimeoutSeconds (15 s)
//    for depth-sensor data. If the sensor never returns, checkRecoveryTimeout() must
//    branch on the LAST SAVED DEPTH:
//      • last depth >= diveEntryDepth (1.2 m)  → PRESUMED STILL SUBMERGED:
//          do NOT auto-end, do NOT release water lock; raise a 'NO SENSOR' HOLD
//          (sensorLostHoldActive = true, onRecoverySubmergedHold fired, onDiveEnd NOT fired).
//          Ending a live dive / releasing water lock while underwater is a
//          non-conservative invariant violation.
//      • last depth <  diveEntryDepth          → PRESUMED NEAR-SURFACE:
//          finalize the interrupted dive normally (onDiveEnd fired, no hold).
//
//  These tests seed the persistence keys, run restoreFromPersistence(), force the
//  recovery clock past the timeout via the DEBUG seam (_testForceRecoveryElapsed),
//  then call checkRecoveryTimeout() and assert the branch. sensorManager/stateEngine
//  are left nil (optional-chained no-ops), so no HK/UI is exercised.
//
//  watchOS note: methods that allocate the @MainActor controller must be `async`
//  (main-actor-isolated-deinit back-deploy crash otherwise).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DiveSessionControllerRecoveryHoldTests: XCTestCase {

    // Persistence keys DiveSessionController reads in restoreFromPersistence().
    private let stateKey = "diveSession.state"
    private let waterLockKey = "diveSession.waterLockActive"
    private let startTimeKey = "diveSession.startTime"
    private let lastDepthKey = "diveSession.lastDepth"

    /// Seed a "diving"-state persisted session with a fresh (non-stale) start time
    /// and a given last depth, so restoreFromPersistence() enters pending recovery.
    private func seedDivingSession(lastDepth: Double) {
        let d = UserDefaults.standard
        d.set("diving", forKey: stateKey)
        d.set(true, forKey: waterLockKey)
        // 60 s ago — well under the 12 h stale cutoff, so recovery is NOT discarded.
        d.set(Date().timeIntervalSince1970 - 60, forKey: startTimeKey)
        d.set(lastDepth, forKey: lastDepthKey)
    }

    private func clearPersistence() {
        let d = UserDefaults.standard
        d.removeObject(forKey: stateKey)
        d.removeObject(forKey: waterLockKey)
        d.removeObject(forKey: startTimeKey)
        d.removeObject(forKey: lastDepthKey)
    }

    override func setUp() {
        super.setUp()
        clearPersistence()
    }

    override func tearDown() {
        clearPersistence()
        super.tearDown()
    }

    /// Build a controller in pending-recovery with the two callbacks instrumented.
    /// Returns (controller, holdBox, endBox) where the boxes are 1-element mutable flags.
    private func makeRecovering(lastDepth: Double) -> (DiveSessionController, HoldFlags) {
        seedDivingSession(lastDepth: lastDepth)
        let controller = DiveSessionController()
        let flags = HoldFlags()
        controller.onRecoverySubmergedHold = { flags.holdCalled = true }
        controller.onDiveEnd = { flags.endCalled = true }
        controller.onDiveResume = { _ in flags.resumeCalled = true }
        controller.restoreFromPersistence()
        return (controller, flags)
    }

    final class HoldFlags {
        var holdCalled = false
        var endCalled = false
        var resumeCalled = false
    }

    // MARK: - Deep / submerged → HOLD, never auto-end

    func testTimeoutWhilePresumedSubmerged_holdsAndDoesNotEnd() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        XCTAssertTrue(controller.pendingUnderwaterRecovery,
                      "restore should enter pending recovery for a saved diving session")

        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()

        XCTAssertTrue(controller.sensorLostHoldActive,
                      "deep last depth must raise the NO-SENSOR hold")
        XCTAssertTrue(flags.holdCalled, "onRecoverySubmergedHold must fire")
        XCTAssertFalse(flags.endCalled,
                       "SAFETY: a presumed-submerged dive must NOT auto-end")
        XCTAssertFalse(controller.pendingUnderwaterRecovery,
                       "recovery loop must stop once the hold is engaged")
    }

    /// Exactly at the entry threshold (1.2 m) is treated as submerged (>=), so it holds.
    func testTimeoutAtEntryDepthBoundary_holds() async {
        let (controller, flags) = makeRecovering(lastDepth: 1.2)

        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()

        XCTAssertTrue(controller.sensorLostHoldActive,
                      "depth == diveEntryDepth (1.2 m) counts as submerged → hold")
        XCTAssertFalse(flags.endCalled, "boundary must not auto-end")
    }

    // MARK: - completeRecovery boundary must AGREE with the hold gate (both >= 1.2 m)

    /// When the sensor returns at exactly 1.2 m, completeRecovery must RESUME (submerged),
    /// matching checkRecoveryTimeout's `>=` hold gate — not end the dive. (P3 boundary consistency.)
    func testCompleteRecoveryAtEntryDepthBoundary_resumes() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        XCTAssertTrue(controller.pendingUnderwaterRecovery)

        controller.completeRecovery(calcDepth: 1.2)

        XCTAssertTrue(flags.resumeCalled,
                      "calcDepth == 1.2 m must resume the dive (>=), consistent with the hold gate")
        XCTAssertFalse(flags.endCalled, "boundary must not finalize/end at exactly 1.2 m")
        XCTAssertFalse(controller.pendingUnderwaterRecovery, "recovery consumed")
    }

    /// Just below the threshold → genuine surface reboot → finalize (sibling branch, previously untested).
    func testCompleteRecoveryBelowThreshold_finalizes() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)

        controller.completeRecovery(calcDepth: 1.1)

        XCTAssertTrue(flags.endCalled, "calcDepth < 1.2 m is a surface reboot → finalize")
        XCTAssertFalse(flags.resumeCalled, "must not resume below the entry threshold")
    }

    // MARK: - Near-surface → finalize normally, no hold

    func testTimeoutWhileNearSurface_finalizesAndNoHold() async {
        let (controller, flags) = makeRecovering(lastDepth: 0.3)

        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()

        XCTAssertFalse(controller.sensorLostHoldActive,
                       "near-surface last depth must NOT raise a hold")
        XCTAssertTrue(flags.endCalled,
                      "near-surface recovery must finalize the interrupted dive")
        XCTAssertFalse(flags.holdCalled, "no submerged-hold callback near surface")
        XCTAssertFalse(controller.pendingUnderwaterRecovery,
                       "recovery must be cleared after finalize")
    }

    // MARK: - Not-yet-timed-out → no decision made

    func testBeforeTimeout_noBranchTaken() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)

        // Do NOT force elapsed — recoveryStartTime is ~now, so 15 s has not passed.
        controller.checkRecoveryTimeout()

        XCTAssertFalse(controller.sensorLostHoldActive, "must wait full timeout before holding")
        XCTAssertFalse(flags.endCalled, "must wait full timeout before ending")
        XCTAssertTrue(controller.pendingUnderwaterRecovery, "still waiting for sensor data")
    }

    // MARK: - Hold can be cleared (manual end / sensor recovery)

    func testClearSensorLostHold_resetsFlag() async {
        let (controller, _) = makeRecovering(lastDepth: 18.0)
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()
        XCTAssertTrue(controller.sensorLostHoldActive)

        controller.clearSensorLostHold()
        XCTAssertFalse(controller.sensorLostHoldActive, "clearSensorLostHold must reset the flag")
    }

    // MARK: - WARNING-2: sensor returns during hold → re-arm recovery (resume live computer)

    func testRetryRecoveryFromHold_reArmsWhenHeld() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()
        XCTAssertTrue(controller.sensorLostHoldActive, "precondition: in hold")

        let did = controller.retryRecoveryFromHold()

        XCTAssertTrue(did, "retry must report it re-armed")
        XCTAssertFalse(controller.sensorLostHoldActive, "hold must be cleared so the recovery gate can run")
        XCTAssertTrue(controller.pendingUnderwaterRecovery,
                      "recovery must be re-armed so completeRecovery resumes (deep) or finalizes (surface)")
        XCTAssertFalse(flags.endCalled, "re-arming must not itself end the dive")
    }

    /// The hold lets the FSM phase drift (engine keeps ticking → postDive/idle). On resume,
    /// retry must resync the engine phase to .diving so no organic re-entry fires
    /// executeWaterlockCommand(.enable) → startDiveWorkout() (which would stop/restart the live workout).
    func testRetryRecoveryFromHold_resyncsEnginePhaseToDiving() async {
        let engine = DiveStateEngine()
        let (controller, _) = makeRecovering(lastDepth: 18.0)
        controller.stateEngine = engine

        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()
        XCTAssertTrue(controller.sensorLostHoldActive, "precondition: in hold")

        // Simulate the FSM phase drifting to postDive while the hold sat there.
        engine.restorePhase(.postDive, hasEverSubmerged: true)
        XCTAssertEqual(engine.phase, .postDive)

        _ = controller.retryRecoveryFromHold()

        XCTAssertEqual(engine.phase, .diving,
                       "resume must resync engine phase to .diving (no re-entry → no workout stop/restart)")
    }

    func testRetryRecoveryFromHold_noopWhenNotHeld() async {
        // Fresh pending-recovery (not yet in hold).
        let (controller, _) = makeRecovering(lastDepth: 18.0)
        XCTAssertFalse(controller.sensorLostHoldActive)

        let did = controller.retryRecoveryFromHold()

        XCTAssertFalse(did, "retry is a no-op when not in a hold")
        XCTAssertTrue(controller.pendingUnderwaterRecovery, "unchanged — still the original pending recovery")
    }

    // MARK: - finalizeSessionPersistence: manual/hold end must not leave a "recoverable dive" behind

    /// Manual (double-tap) and hold ends bypass handlePhaseTransition, so endDive calls this explicitly.
    /// It must flip the persisted state to idle and drop startTime/lastDepth — otherwise a relaunch
    /// right after a finished dive re-enters DiveMainView as a phantom recovery candidate.
    func testFinalizeSessionPersistence_clearsRecoverableState() async {
        seedDivingSession(lastDepth: 18.0)
        let controller = DiveSessionController()

        controller.finalizeSessionPersistence()

        let d = UserDefaults.standard
        XCTAssertEqual(d.string(forKey: stateKey), "idle",
                       "state must be idle after finalize (no phantom recovery candidate)")
        XCTAssertNil(d.object(forKey: startTimeKey), "startTime must be cleared")
        XCTAssertNil(d.object(forKey: lastDepthKey), "lastDepth must be cleared")

        // A fresh controller restoring from this state must NOT enter recovery.
        let fresh = DiveSessionController()
        fresh.restoreFromPersistence()
        XCTAssertFalse(fresh.pendingUnderwaterRecovery,
                       "finalized session must not re-enter underwater recovery on relaunch")
    }

    // MARK: - Held dive is stable against repeated timeout ticks (INFO-3 spirit)

    func testRepeatedTimeoutAfterHold_neverEndsHeldDive() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()
        XCTAssertTrue(controller.sensorLostHoldActive)

        // Another timeout tick must NOT end the held (presumed-submerged) dive.
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()

        XCTAssertTrue(controller.sensorLostHoldActive, "hold must remain")
        XCTAssertFalse(flags.endCalled, "SAFETY: a held submerged dive must never be auto-ended by a later tick")
    }

    // MARK: - v2.0.1 물 밖 증거 (감사 P1)
    //   다이브 중 앱이 죽고 백업 컴퓨터로 다이브를 마친 뒤 배 위에서 재실행 — 가장 흔한 재실행이다.
    //   물 밖에서는 수심 샘플이 오지 않아 복구 게이트가 영영 열리지 않으므로, 종전에는 항상
    //   'NO DEPTH SENSOR — 백업으로 상승' hold로 끝났다.

    func testDeepLastDepthWithOutOfWaterEvidence_finalizesInsteadOfHold() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout(outOfWaterEvidence: true)
        XCTAssertFalse(flags.holdCalled, "CM이 물 밖을 능동 보고하는데 수중 추정 hold로 갔다")
        XCTAssertTrue(flags.endCalled, "물 밖 증거가 있으면 수면 종료(onDiveEnd)로 로그를 마감해야 한다")
        XCTAssertFalse(controller.sensorLostHoldActive)
    }

    /// 증거가 없으면(CM 침묵) 오너 결정 '수중 추정 시 종료 보류'가 그대로다.
    func testDeepLastDepthWithoutEvidence_stillHolds() async {
        let (controller, flags) = makeRecovering(lastDepth: 18.0)
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout(outOfWaterEvidence: false)
        XCTAssertTrue(flags.holdCalled, "증거 없이 수중 추정 다이브를 자동 종료하면 안 된다")
        XCTAssertFalse(flags.endCalled)
        XCTAssertTrue(controller.sensorLostHoldActive)
    }
}
