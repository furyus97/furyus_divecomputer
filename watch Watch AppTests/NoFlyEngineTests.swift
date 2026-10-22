//
//  NoFlyEngineTests.swift
//  watch Watch AppTests
//
//  Regression lock for the SAFETY-relevant no-fly time engine (NoFlyEngine.swift).
//
//  v1.1.7 (2026-08): the engine now implements the DAN/UHMS "Flying After Diving" tiers exactly
//  (the same numbers PADI teaches and most dive computers display):
//    · single no-decompression dive ............ 12 h
//    · repetitive (multiple dives in 48 h window,
//      i.e. same day or consecutive days) ...... 18 h
//    · decompression dive ...................... 24 h
//  plus two documented conservative rules that were kept from earlier versions:
//    · a single dive of >= 120 min is billed at 18 h
//    · an existing (longer) no-fly end is never shortened
//    · a corrupted history store falls back to the 18 h repetitive tier (never silently 12 h)
//
//  The previous multiplicative model (depth/duration/count factors + tissue penalty, 48 h cap) is
//  gone — it produced ~28 h for an ordinary two-tank day and ~39 h for three dives, 1.5–2× the
//  guideline, which is what users perceived as "the no-fly time is wrong". These tests pin the
//  exact tier hours so a future "conservative" factor cannot creep back in unnoticed, and pin
//  the safety invariants (never shorter than existing, corrupted store → 18 h).
//
//  We drive only the public API `calculateNoFly(newDive:existingNoFlyEnd:)`, which
//  returns the no-fly END date. Each test measures hours = end.timeIntervalSince(endTime).
//
//  NoFlyEngine is a @MainActor singleton over UserDefaults; reset() clears its keys.
//  We reset in setUp/tearDown. watchOS note: @MainActor-allocating methods must be async.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class NoFlyEngineTests: XCTestCase {

    private let diveHistoryKey = "NoFlyEngine_DiveHistory24h"
    // Fixed reference end time — avoids any dependence on wall-clock during the test.
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() {
        super.setUp()
        NoFlyEngine.shared.reset()
    }
    override func tearDown() {
        NoFlyEngine.shared.reset()
        super.tearDown()
    }

    /// Hours between a dive's endTime and the returned no-fly end.
    private func noFlyHours(_ dive: DiveProfile, existing: Date? = nil) -> Double {
        let end = NoFlyEngine.shared.calculateNoFly(newDive: dive, existingNoFlyEnd: existing)
        return end.timeIntervalSince(dive.endTime) / 3600.0
    }

    // MARK: - Pure tier function

    func testTierFunction_matchesDANGuideline() async {
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: false, isRepetitive: false, duration: 45 * 60), 12.0)
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: false, isRepetitive: true,  duration: 45 * 60), 18.0)
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: true,  isRepetitive: false, duration: 45 * 60), 24.0)
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: true,  isRepetitive: true,  duration: 45 * 60), 24.0,
                       "deco tier dominates repetitive")
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: false, isRepetitive: false, duration: 120 * 60), 18.0,
                       "documented conservative extension: >= 120 min single dive → 18 h")
        XCTAssertEqual(NoFlyEngine.noFlyHours(decoRequired: false, isRepetitive: false, duration: 119 * 60), 12.0)
    }

    // MARK: - Single no-deco → exactly 12 h (no depth/duration/tissue escalation)

    func testSingleNoDecoShallow_exactlyTwelveHours() async {
        let dive = DiveProfile(maxDepth: 12, duration: 20 * 60, decoRequired: false, endTime: base)
        XCTAssertEqual(noFlyHours(dive), 12.0, accuracy: 0.001,
                       "single no-deco must be the DAN 12 h tier — no hidden penalties")
    }

    func testSingleNoDeco_typicalRecreational_twelveHours() async {
        // 25 m / 45 min — the most common recreational profile. Old engine gave ~14.8 h here.
        let dive = DiveProfile(maxDepth: 25, duration: 45 * 60, decoRequired: false, endTime: base)
        XCTAssertEqual(noFlyHours(dive), 12.0, accuracy: 0.001)
    }

    /// DAN makes no depth distinction for no-deco dives: 30 m and 40 m singles are still 12 h.
    /// (The old ">30 m → 24 h" rule had no guideline basis and is removed.)
    func testDeepNoDecoSingle_stillTwelveHours() async {
        let d30 = DiveProfile(maxDepth: 30, duration: 20 * 60, decoRequired: false, endTime: base)
        XCTAssertEqual(noFlyHours(d30), 12.0, accuracy: 0.001)
        NoFlyEngine.shared.reset()
        let d40 = DiveProfile(maxDepth: 40, duration: 9 * 60, decoRequired: false, endTime: base)
        XCTAssertEqual(noFlyHours(d40), 12.0, accuracy: 0.001)
    }

    func testLongSingleDive_eighteenHours() async {
        let dive = DiveProfile(maxDepth: 10, duration: 130 * 60, decoRequired: false, endTime: base)
        XCTAssertEqual(noFlyHours(dive), 18.0, accuracy: 0.001)
    }

    // MARK: - Deco → exactly 24 h

    func testDecoDive_twentyFourHours() async {
        let dive = DiveProfile(maxDepth: 20, duration: 30 * 60, decoRequired: true, endTime: base)
        XCTAssertEqual(noFlyHours(dive), 24.0, accuracy: 0.001, "any deco dive must be 24 h")
    }

    func testExtremeDecoDive_stillTwentyFourHours_noCapInflation() async {
        // 100 m / 120 min deco — old engine hit the 48 h cap; DAN tier is 24 h.
        let dive = DiveProfile(maxDepth: 100, duration: 120 * 60, decoRequired: true, endTime: base)
        XCTAssertEqual(noFlyHours(dive), 24.0, accuracy: 0.001)
    }

    // MARK: - Repetitive → exactly 18 h

    func testRepetitiveSecondDive_eighteenHours() async {
        let dive1 = DiveProfile(maxDepth: 25, duration: 45 * 60, decoRequired: false, endTime: base)
        let end1 = NoFlyEngine.shared.calculateNoFly(newDive: dive1, existingNoFlyEnd: nil)
        XCTAssertEqual(end1.timeIntervalSince(base) / 3600, 12.0, accuracy: 0.001)

        // Second dive 2 h later (typical two-tank day). Old engine: ~28 h. DAN: 18 h.
        let end2Start = base.addingTimeInterval(2 * 3600)
        let dive2 = DiveProfile(maxDepth: 18, duration: 50 * 60, decoRequired: false, endTime: end2Start)
        let end2 = NoFlyEngine.shared.calculateNoFly(newDive: dive2, existingNoFlyEnd: end1)
        XCTAssertEqual(end2.timeIntervalSince(end2Start) / 3600, 18.0, accuracy: 0.001,
                       "a repetitive dive must be the 18 h tier — no count/duration multipliers")
    }

    func testThreeDiveDay_staysEighteenHours() async {
        // Liveaboard-style 3 dives — old engine: ~39 h. Must stay at the 18 h tier from the last dive.
        let t0 = base
        let d1 = DiveProfile(maxDepth: 28, duration: 45 * 60, decoRequired: false, endTime: t0)
        let e1 = NoFlyEngine.shared.calculateNoFly(newDive: d1, existingNoFlyEnd: nil)
        let t1 = t0.addingTimeInterval(1.5 * 3600)
        let d2 = DiveProfile(maxDepth: 20, duration: 50 * 60, decoRequired: false, endTime: t1)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: e1)
        let t2 = t1.addingTimeInterval(1.5 * 3600)
        let d3 = DiveProfile(maxDepth: 15, duration: 50 * 60, decoRequired: false, endTime: t2)
        let e3 = NoFlyEngine.shared.calculateNoFly(newDive: d3, existingNoFlyEnd: e2)
        XCTAssertEqual(e3.timeIntervalSince(t2) / 3600, 18.0, accuracy: 0.001)
    }

    /// "Multiple days of diving": a dive 30 h after yesterday's dive is still repetitive (48 h window).
    func testConsecutiveDay_isRepetitiveEighteenHours() async {
        let d1 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: base)
        _ = NoFlyEngine.shared.calculateNoFly(newDive: d1, existingNoFlyEnd: nil)
        let t2 = base.addingTimeInterval(30 * 3600)
        let d2 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: nil)
        XCTAssertEqual(e2.timeIntervalSince(t2) / 3600, 18.0, accuracy: 0.001,
                       "dives on consecutive days are 'multiple days of diving' → 18 h")
    }

    /// Beyond the 48 h window the history is pruned — a fresh single dive is 12 h again.
    func testAfterWindow_singleAgainTwelveHours() async {
        let d1 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: base)
        _ = NoFlyEngine.shared.calculateNoFly(newDive: d1, existingNoFlyEnd: nil)
        let t2 = base.addingTimeInterval(49 * 3600)
        let d2 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: nil)
        XCTAssertEqual(e2.timeIntervalSince(t2) / 3600, 12.0, accuracy: 0.001)
    }

    // MARK: - existingNoFlyEnd is never shortened

    func testExistingLongerNoFly_isPreserved() async {
        let dive = DiveProfile(maxDepth: 10, duration: 15 * 60, decoRequired: false, endTime: base)
        // A pre-existing no-fly far in the future must win over a shorter fresh calc.
        let farFuture = base.addingTimeInterval(40 * 3600)
        let end = NoFlyEngine.shared.calculateNoFly(newDive: dive, existingNoFlyEnd: farFuture)
        XCTAssertEqual(end.timeIntervalSince1970, farFuture.timeIntervalSince1970, accuracy: 1,
            "engine must keep the longer existing no-fly, never shorten it")
    }

    /// Deco dive followed by a short no-deco repetitive dive: the earlier 24 h end outlives the
    /// later 18 h end (24 h from dive 1 > 1 h + 18 h from dive 2) and must be kept.
    func testDecoThenShortRepetitive_keepsDecoEnd() async {
        let d1 = DiveProfile(maxDepth: 35, duration: 30 * 60, decoRequired: true, endTime: base)
        let e1 = NoFlyEngine.shared.calculateNoFly(newDive: d1, existingNoFlyEnd: nil)
        let t2 = base.addingTimeInterval(1 * 3600)
        let d2 = DiveProfile(maxDepth: 12, duration: 30 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: e1)
        XCTAssertEqual(e2.timeIntervalSince1970, e1.timeIntervalSince1970, accuracy: 1)
    }

    // MARK: - Corrupted history → conservative repetitive tier (never a fresh 12 h single)

    func testCorruptedHistory_billsRepetitiveTier() async {
        let dive = DiveProfile(maxDepth: 12, duration: 20 * 60, decoRequired: false, endTime: base)
        NoFlyEngine.shared.reset()
        let hFresh = noFlyHours(dive)
        XCTAssertEqual(hFresh, 12.0, accuracy: 0.001, "sanity: empty-history baseline is the 12 h tier")

        // Poison the history key with undecodable bytes and recompute the SAME dive.
        NoFlyEngine.shared.reset()
        UserDefaults.standard.set(Data([0x00, 0x01, 0x02, 0xFF, 0xFE]), forKey: diveHistoryKey)
        let hCorrupt = noFlyHours(dive)
        XCTAssertEqual(hCorrupt, 18.0, accuracy: 0.001,
            "corrupted history must bill at the 18 h repetitive tier, not silently degrade to 12 h")
        XCTAssertGreaterThan(hCorrupt, hFresh)
    }

    // MARK: - Stale crashed-session registration (v1.1.7 감사 P2)

    /// A >12h-stale crashed session must still enter the 48h history (so the next dive bills the
    /// 18h repetitive tier) and must never shorten an existing no-fly timestamp.
    func testRegisterUnfinalizedDive_feedsRepetitiveHistory() async {
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
        let crashStart = base
        // 실제 다이빙 수심(>= 3m)이 남아 있는 크래시 세션만 등록된다(아래 shallow 테스트 참조).
        NoFlyEngine.shared.registerUnfinalizedDive(startTime: crashStart, approxMaxDepth: 25, decoRequired: false)
        // Next real dive 20h after the crashed dive's estimated end → repetitive 18h tier.
        let t2 = base.addingTimeInterval(21 * 3600)
        let d2 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: nil)
        XCTAssertEqual(e2.timeIntervalSince(t2) / 3600, 18.0, accuracy: 0.001,
            "a discarded crashed session must still make the next dive repetitive (18 h)")
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
    }

    /// v1.1.7 (2차 감사 P1): 얕은(<3m, 무감압) stale 세션은 등록하지 않는다 —
    /// 1.2m 자동 진입으로 기록된 스노클 세션이 12h 비행금지를 부과하고 48h 반복 이력을 오염시키던 문제.
    func testRegisterUnfinalizedDive_skipsShallowNoDecoSession() async {
        // v2.0: 이 테스트는 UserDefaults.standard를 공유한다 — 시뮬레이터에 남은 값이 있으면
        //   removeObject가 cfprefsd에 반영되기 전에 읽혀 오탐이 난다(실제로 한 번 겪었다).
        //   앞뒤로 저장·복원하고, 지운 뒤 동기화를 강제한다.
        let d = UserDefaults.standard
        let saved = d.object(forKey: "noFlyUntilTimestamp")
        defer {
            saved == nil ? d.removeObject(forKey: "noFlyUntilTimestamp")
                         : d.set(saved, forKey: "noFlyUntilTimestamp")
        }
        d.removeObject(forKey: "noFlyUntilTimestamp")
        d.synchronize()
        NoFlyEngine.shared.registerUnfinalizedDive(startTime: base, approxMaxDepth: 1.2, decoRequired: false)
        // 이력이 비어 있어야 하므로 다음 다이빙은 '첫 다이빙'(12h)
        let t2 = base.addingTimeInterval(21 * 3600)
        let d2 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: nil)
        XCTAssertEqual(e2.timeIntervalSince(t2) / 3600, 12.0, accuracy: 0.001,
            "얕은 무감압 stale 세션은 반복 이력에 들어가면 안 된다")
        XCTAssertEqual(UserDefaults.standard.double(forKey: "noFlyUntilTimestamp"), 0,
            "얕은 세션은 비행금지 타임스탬프도 남기지 않는다")
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
    }

    /// 감압 이력이 있으면 수심이 절단(<3m)돼도 반드시 등록한다(보수).
    func testRegisterUnfinalizedDive_decoOverridesShallow() async {
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
        NoFlyEngine.shared.registerUnfinalizedDive(startTime: base, approxMaxDepth: 1.2, decoRequired: true)
        let t2 = base.addingTimeInterval(21 * 3600)
        let d2 = DiveProfile(maxDepth: 18, duration: 40 * 60, decoRequired: false, endTime: t2)
        let e2 = NoFlyEngine.shared.calculateNoFly(newDive: d2, existingNoFlyEnd: nil)
        XCTAssertEqual(e2.timeIntervalSince(t2) / 3600, 18.0, accuracy: 0.001,
            "감압 이력이 있는 stale 세션은 얕아도 등록되어 다음 다이빙이 반복 티어가 된다")
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
    }

    func testRegisterUnfinalizedDive_decoResidualIsMonotonic() async {
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
        // Existing later no-fly must never be shortened by the stale registration.
        let farFuture = Date().addingTimeInterval(40 * 3600)
        UserDefaults.standard.set(farFuture.timeIntervalSince1970, forKey: "noFlyUntilTimestamp")
        NoFlyEngine.shared.registerUnfinalizedDive(startTime: Date().addingTimeInterval(-13 * 3600),
                                                   approxMaxDepth: 30, decoRequired: true)
        let ts = UserDefaults.standard.double(forKey: "noFlyUntilTimestamp")
        XCTAssertEqual(ts, farFuture.timeIntervalSince1970, accuracy: 1,
            "stale registration must keep the longer existing no-fly timestamp")
        UserDefaults.standard.removeObject(forKey: "noFlyUntilTimestamp")
    }

    // MARK: - Recovered-record eligibility (v1.1.7 감사 P2)

    func testEligibilityGate_recoveredRecord() async {
        XCTAssertTrue(DiveThresholds.isNoFlyEligibleRecoveredRecord(duration: 40 * 60, decoRequired: false),
            "a 40-min recovered session with truncated depth must be eligible")
        XCTAssertTrue(DiveThresholds.isNoFlyEligibleRecoveredRecord(duration: 2 * 60, decoRequired: true),
            "deco always eligible")
        XCTAssertFalse(DiveThresholds.isNoFlyEligibleRecoveredRecord(duration: 5 * 60, decoRequired: false),
            "a very short no-deco recovered session stays excluded")
    }

    // MARK: - Shallow-session no-fly eligibility gate (endDive pipeline condition)
    //
    // The endDive pipeline only feeds NoFlyEngine when DiveThresholds.isNoFlyEligible(...) is true,
    // so that a < 3 m no-deco snorkel/duck-dive (auto-logged at the 1.2 m entry threshold) does not
    // impose/extend a spurious 12–18 h no-fly on top of a real dive. deco always overrides the gate.

    func testEligibilityGate_deepEnoughIsEligible() async {
        XCTAssertTrue(DiveThresholds.isNoFlyEligible(maxDepth: 3.0, decoRequired: false),
            "exactly 3 m (>= threshold) is eligible")
        XCTAssertTrue(DiveThresholds.isNoFlyEligible(maxDepth: 10.0, decoRequired: false),
            "a normal dive is eligible")
    }

    func testEligibilityGate_shallowNoDecoExcluded() async {
        XCTAssertFalse(DiveThresholds.isNoFlyEligible(maxDepth: 2.9, decoRequired: false),
            "just under 3 m with no deco must be excluded from no-fly")
        XCTAssertFalse(DiveThresholds.isNoFlyEligible(maxDepth: 1.2, decoRequired: false),
            "a 1.2 m duck-dive with no deco must be excluded from no-fly")
    }

    func testEligibilityGate_decoOverridesShallow() async {
        XCTAssertTrue(DiveThresholds.isNoFlyEligible(maxDepth: 2.0, decoRequired: true),
            "SAFETY: any deco obligation makes even a shallow session eligible (never excluded)")
    }
}
