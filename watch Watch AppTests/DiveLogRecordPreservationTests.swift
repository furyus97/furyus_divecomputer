//
//  DiveLogRecordPreservationTests.swift
//  watch Watch AppTests
//
//  Regression lock for the v1.1.4 P1 data-loss fix: the Watch SwiftData DiveLogRecord
//  must persist the RICH dive fields (tankConfig gas+O2%, noFlyUntil, gfLow/gfHigh,
//  decoRequired, avgSAC/startBar/endBar). Before the fix these were dropped, so the
//  fallback re-send (DiveLogStore.makeDiveLog) reconstructed them as defaults —
//  degrading a Nitrox dive to Air 21% and silently losing the no-fly time — whenever
//  the rich direct-send never reached an iPhone (offline / reboot / new device / reinstall).
//
//  We assert on the @Model's init + accessors directly (no ModelContainer — creating a
//  SwiftData container in the watchOS test host crashes the runner; the fields under test
//  are plain optional stored props + the tankConfig JSON round-trip, which the accessor
//  exercises fully).
//
//  watchOS note: @MainActor test (DiveLogRecord is @MainActor via the model container).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DiveLogRecordPreservationTests: XCTestCase {

    func testNitroxAndNoFlyAndGF_persistedOnRecord() {
        let nitrox = TankConfig(tankType: .nitrox, volumeLiters: 12.0, startBar: 200.0, oxygenPercent: 32)
        let noFly = Date(timeIntervalSince1970: 1_900_000_000)   // fixed, non-nil

        let rec = DiveLogRecord(
            date: Date(timeIntervalSince1970: 1_800_000_000),
            startTime: Date(timeIntervalSince1970: 1_800_000_000),
            endTime: Date(timeIntervalSince1970: 1_800_001_800),
            duration: 1800,
            diveMode: "scuba",
            maxDepth: 30.0,
            avgDepth: 18.0,
            temperature: 24.0,
            maxAscentRate: 9.0,
            ndlMin: 5,
            tankConfig: nitrox,
            noFlyUntil: noFly,
            gfLow: 30,
            gfHigh: 70,
            decoRequired: true,
            avgSAC: 15.5,
            startBar: 200.0,
            endBar: 60.0
        )

        // The exact fields that used to degrade to defaults on fallback re-send.
        // tankConfig is stored as JSON (tankConfigData) and read back via the accessor —
        // this round-trips the encode/decode, the real risk for the gas mix.
        XCTAssertEqual(rec.tankConfig?.oxygenPercent, 32,
                       "Nitrox O2% must survive — regression: this degraded to Air 21%")
        XCTAssertEqual(rec.tankConfig?.tankType, .nitrox,
                       "gas type must survive — regression: degraded to Air")
        XCTAssertEqual(rec.noFlyUntil, noFly,
                       "no-fly time must survive — regression: became nil")
        XCTAssertEqual(rec.gfLow, 30)
        XCTAssertEqual(rec.gfHigh, 70)
        XCTAssertEqual(rec.decoRequired, true)
        XCTAssertEqual(rec.avgSAC, 15.5)
        XCTAssertEqual(rec.startBar, 200.0)
        XCTAssertEqual(rec.endBar, 60.0)
    }

    /// Legacy records (created before the fix, no rich fields) decode as nil and do not
    /// crash — the accessors/fallbacks stay safe (makeDiveLog then uses safe defaults).
    func testLegacyRecordWithoutRichFields_yieldsNil() {
        let rec = DiveLogRecord(
            date: Date(), startTime: Date(), endTime: Date(), duration: 600,
            diveMode: "scuba", maxDepth: 12, avgDepth: 8, temperature: 22,
            maxAscentRate: 6, ndlMin: 99
            // no rich fields → all default nil
        )
        XCTAssertNil(rec.tankConfig, "no persisted tank → nil (caller falls back to default)")
        XCTAssertNil(rec.noFlyUntil)
        XCTAssertNil(rec.gfLow)
        XCTAssertNil(rec.decoRequired)
    }
}
