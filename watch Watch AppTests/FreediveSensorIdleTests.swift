//
//  FreediveSensorIdleTests.swift
//  watch Watch AppTests
//
//  Regression lock for the just-fixed "surface idle while sensor unavailable" path in
//  FreediveStateEngine.tick (FreediveStateEngine.swift ~L126-141, the
//  `if input.isSensorUnavailable` / `else if phase == .surface` branch).
//
//  The bug: when the depth sensor was unavailable, the engine returned early from the
//  surface branch WITHOUT evaluating the wall-clock idle timer. A freedive session left
//  at the surface with a dead sensor would then never emit .sessionIdleEnd, so the
//  workout / Extended Runtime stayed alive forever (battery drain + lost session save).
//
//  The fix: even while sensor-unavailable, a session at .surface still evaluates idle
//  against `lastSurfaceAt ?? sessionStartedAt` and appends .sessionIdleEnd once
//  `now - idleRef >= sessionIdleEndSec`.
//
//  Mirrors FreediveStateEngineTests style: `now` is injected into every tick so the
//  wall-clock logic is deterministic, and the threshold is read from FreediveThresholds.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveSensorIdleTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    @discardableResult
    private func tick(_ e: FreediveStateEngine, depth: Double, velocity: Double = 0,
                      at offset: Double, sensorLost: Bool = false) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: velocity, now: t(offset), isSensorUnavailable: sensorLost))
    }

    // MARK: - (a) Brand-new session, sensor lost at surface → idle-end via sessionStartedAt fallback

    func testA_newSession_sensorLostAtSurface_idleEndsViaSessionStartFallback() async {
        // startSession sets sessionStartedAt = Date() (real now). Capture a tight window
        // around it (as FreediveStateEngineTests test06 does) so the threshold tick is
        // guaranteed to be on the correct side of `now - sessionStartedAt`.
        let e = FreediveStateEngine()
        let before = Date()
        e.startSession()
        let after = Date()
        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        // Just under threshold (relative to the latest possible start), sensor lost → no idle-end.
        let underNow = before.addingTimeInterval(idle - 2)
        var events = e.tick(.init(depth: 0.1, velocity: 0, now: underNow, isSensorUnavailable: true))
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "sensor-lost pre-dive session must not idle-end before threshold")
        XCTAssertEqual(e.phase, .surface)

        // Comfortably past threshold (relative to the latest start), sensor lost → idle-end.
        let overNow = after.addingTimeInterval(idle + 2)
        events = e.tick(.init(depth: 0.1, velocity: 0, now: overNow, isSensorUnavailable: true))
        XCTAssertTrue(events.contains(.sessionIdleEnd),
                      "sensor-lost pre-dive session must idle-end via sessionStartedAt fallback")
        XCTAssertEqual(e.diveCount, 0)
    }

    // MARK: - (b) After a completed dive, sensor lost at surface → idle-end via lastSurfaceAt

    func testB_afterDive_sensorLostAtSurface_idleEnds() async {
        // Drive a full real dive on the synthetic clock so lastSurfaceAt is set deterministically.
        let e = FreediveStateEngine()
        e.startSession()

        // Enter diving (deep, sustained) then record a valid dive and surface.
        tick(e, depth: 6.0, at: 0)
        tick(e, depth: 6.0, at: Double(FreediveThresholds.diveStartSustainSec))
        tick(e, depth: 6.0, at: 5)
        tick(e, depth: 0.1, at: 7)                                   // pendingSurfaceSince = t(7)
        tick(e, depth: 0.1, at: 7 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1, "precondition: one valid dive recorded → lastSurfaceAt set")
        let surfacedAt = 7.0    // lastSurfaceAt = t(7)

        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        // (c) Before the threshold, sensor lost at surface → no idle-end.
        var events = tick(e, depth: 0.1, at: surfacedAt + idle - 1, sensorLost: true)
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "sensor-lost surface idle must not fire before threshold")
        XCTAssertEqual(e.phase, .surface)

        // (b) At/after the threshold, sensor lost at surface → idle-end via lastSurfaceAt.
        events = tick(e, depth: 0.1, at: surfacedAt + idle, sensorLost: true)
        XCTAssertTrue(events.contains(.sessionIdleEnd),
                      "sensor-lost surface idle must fire at threshold via lastSurfaceAt")
    }

    // MARK: - (c, explicit) Before threshold with sensor lost → no idle-end (own fixture)

    func testC_beforeThreshold_sensorLost_noIdleEnd() async {
        let e = FreediveStateEngine()
        e.startSession()

        // Record a dive to set lastSurfaceAt deterministically on the synthetic clock.
        tick(e, depth: 6.0, at: 0)
        tick(e, depth: 6.0, at: Double(FreediveThresholds.diveStartSustainSec))
        tick(e, depth: 6.0, at: 5)
        tick(e, depth: 0.1, at: 7)
        tick(e, depth: 0.1, at: 7 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.diveCount, 1)
        let surfacedAt = 7.0
        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        // Several sensor-lost surface ticks all comfortably under threshold → never idle-end.
        for frac in [0.25, 0.5, 0.75, 0.99] {
            let events = tick(e, depth: 0.1, at: surfacedAt + idle * frac, sensorLost: true)
            XCTAssertFalse(events.contains(.sessionIdleEnd),
                           "no idle-end at \(Int(frac * 100))% of the idle threshold")
        }
        XCTAssertEqual(e.phase, .surface)
    }
}
