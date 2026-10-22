//
//  DecoEngineTests.swift
//  watch Watch AppTests
//
//  Safety-critical invariant / property coverage for DecoEngine (Bühlmann ZHL-16C,
//  16 tissues, Gradient Factors). There is NO validated reference deco table to assert
//  exact minutes against, so these tests assert ROBUST DIRECTIONAL / MONOTONIC
//  properties — the kind that catch a regression that would make the engine UNSAFE
//  (e.g. NDL not shrinking with depth, deco obligation never appearing, a conservative
//  GF becoming more permissive than a liberal one, residual nitrogen being ignored).
//
//  The engine is driven exactly like the real app: repeatedly `await tick()` at a fixed
//  depth to simulate time underwater. Initial tissues are surface equilibrium built the
//  same way DiveMainView builds them (fN2 = 0.7808, inspired ≈ 0.7405 bar).
//
//  DecoEngine is an `actor`, so every call is `await`-ed from an `async` test method.
//

import XCTest
@testable import watch_Watch_App

final class DecoEngineTests: XCTestCase {

    // MARK: - Fixtures mirroring real app usage

    /// Surface-equilibrium tissues, built exactly as DiveMainView does
    /// (pAtm 1.01325 bar, water vapor 0.0627 bar, fN2 0.7808 → ≈ 0.7405 bar).
    private static let surfaceFN2 = 0.7808
    private static let breathingFN2 = 0.79   // air N2 fraction used for the running model

    private func freshSurfaceTissues() -> [Double] {
        let pAtm = 1.01325
        let waterVapor = 0.0627
        let inspiredPN2 = (pAtm - waterVapor) * Self.surfaceFN2   // ≈ 0.7405 bar
        return Array(repeating: inspiredPN2, count: 16)
    }

    // Default "moderate" gradient factors (ConservativeLevel.normal = 40/80).
    private let gfLowDefault = 0.40
    private let gfHighDefault = 0.80

    /// The unlimited-NDL sentinel returned by the engine (99 = "no deco limit reached").
    private let ndlUnlimited = 99

    /// Simulate a dive at a constant depth for `minutes` whole minutes by repeatedly
    /// awaiting `tick` with dt = 60 s (mirrors the 1 Hz coordinator aggregating to a
    /// minute of loading; exponential loading is exact for any step size). Returns the
    /// final DecoResult and the evolved tissues.
    @discardableResult
    private func simulate(engine: DecoEngine,
                          depth: Double,
                          minutes: Int,
                          tissues startTissues: [Double],
                          gfLow: Double,
                          gfHigh: Double,
                          maxDepth: Double? = nil) async -> DecoResult {
        var tissues = startTissues
        let maxD = maxDepth ?? depth
        var last: DecoResult!
        // At least one tick so a zero-minute call still returns a result.
        let steps = max(1, minutes)
        for _ in 0..<steps {
            last = await engine.tick(
                depthMeters: depth,
                dtSeconds: 60,
                tissuesPN2: tissues,
                maxDepth: maxD,
                gfLow: gfLow,
                gfHigh: gfHigh,
                fN2: Self.breathingFN2
            )
            tissues = last.tissuesPN2
        }
        return last
    }

    // MARK: - 1. Surface clean: no deco, large NDL

    func test01_surfaceClean_noDecoAndLargeNDL() async {
        let engine = DecoEngine()
        // One tick at the surface (depth 0) from surface-equilibrium tissues.
        let r = await engine.tick(
            depthMeters: 0.0,
            dtSeconds: 60,
            tissuesPN2: freshSurfaceTissues(),
            maxDepth: 0.0,
            gfLow: gfLowDefault,
            gfHigh: gfHighDefault,
            fN2: Self.breathingFN2
        )
        XCTAssertFalse(r.decoRequired, "surface-equilibrium diver at depth 0 must not require deco")
        XCTAssertEqual(r.ndlMinutes, ndlUnlimited,
                       "at the surface from clean tissues NDL must be the unlimited sentinel (99)")
        XCTAssertEqual(r.ceiling, 0.0, accuracy: 0.0001,
                       "clean tissues at the surface must have a zero (surface) ceiling")
        XCTAssertEqual(r.tissuesPN2.count, 16, "engine must preserve the 16-tissue array shape")
    }

    // MARK: - 2. NDL decreases with depth (deeper → smaller, monotonic)

    func test02_ndlMonotonicallyShrinksWithDepth() async {
        let engine = DecoEngine()
        // Fresh tissues, identical short exposure (1 tick) at each depth.
        let ndl10 = await simulate(engine: engine, depth: 10, minutes: 1,
                                   tissues: freshSurfaceTissues(),
                                   gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes
        let ndl15 = await simulate(engine: engine, depth: 15, minutes: 1,
                                   tissues: freshSurfaceTissues(),
                                   gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes
        let ndl30 = await simulate(engine: engine, depth: 30, minutes: 1,
                                   tissues: freshSurfaceTissues(),
                                   gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes

        XCTAssertGreaterThan(ndl10, ndl15, "NDL at 10 m must exceed NDL at 15 m")
        XCTAssertGreaterThan(ndl15, ndl30, "NDL at 15 m must exceed NDL at 30 m")
        // 30 m must produce a meaningfully bounded NDL, not the unlimited sentinel.
        XCTAssertLessThan(ndl30, ndlUnlimited, "30 m must yield a finite (limited) NDL, not 99")
    }

    // MARK: - 3. Loading reduces NDL (on-gassing shortens the limit)

    func test03_loadingReducesNDL() async {
        let depth = 30.0
        let engine = DecoEngine()
        // NDL after just 1 minute at depth.
        let ndlEarly = await simulate(engine: engine, depth: depth, minutes: 1,
                                      tissues: freshSurfaceTissues(),
                                      gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes
        // NDL after 10 minutes of continuous on-gassing at the same depth.
        let ndlLate = await simulate(engine: engine, depth: depth, minutes: 10,
                                     tissues: freshSurfaceTissues(),
                                     gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes

        XCTAssertLessThan(ndlLate, ndlEarly,
                          "after 10 min of on-gassing at \(Int(depth)) m the remaining NDL must be strictly smaller than after 1 min")
    }

    // MARK: - 4. Deco obligation appears on a long, deep profile

    func test04_decoObligationAppearsAndCeilingPositive() async {
        let depth = 40.0
        let engine = DecoEngine()
        // A long bottom time at 40 m must drive the diver into mandatory deco.
        let r = await simulate(engine: engine, depth: depth, minutes: 30,
                               tissues: freshSurfaceTissues(),
                               gfLow: gfLowDefault, gfHigh: gfHighDefault)

        XCTAssertTrue(r.decoRequired,
                      "30 min at \(Int(depth)) m on air must set decoRequired == true")
        XCTAssertGreaterThan(r.ceiling, 0.0,
                             "a deco obligation must have a ceiling above the surface (> 0 m)")
        XCTAssertEqual(r.ndlMinutes, 0,
                       "once in mandatory deco the remaining NDL must be 0")
        XCTAssertFalse(r.decoSchedule.isEmpty,
                       "a deco obligation must produce at least one stop in the schedule")
        XCTAssertGreaterThan(r.firstStopDepth, 0.0,
                             "the first (deepest) stop must be deeper than the surface")
    }

    // MARK: - 5. GF direction: conservative is never MORE permissive than liberal

    func test05_conservativeGFNeverMorePermissive() async {
        let depth = 30.0
        let minutes = 18
        let engine = DecoEngine()

        // Liberal GF (ConservativeLevel.low = 70/85).
        let liberal = await simulate(engine: engine, depth: depth, minutes: minutes,
                                     tissues: freshSurfaceTissues(),
                                     gfLow: 0.70, gfHigh: 0.85)
        // Conservative GF (ConservativeLevel.high = 30/70).
        let conservative = await simulate(engine: engine, depth: depth, minutes: minutes,
                                          tissues: freshSurfaceTissues(),
                                          gfLow: 0.30, gfHigh: 0.70)

        // Safety direction: the conservative profile must never grant a LONGER NDL.
        XCTAssertLessThanOrEqual(conservative.ndlMinutes, liberal.ndlMinutes,
                                 "conservative GF (30/70) must never give a larger NDL than liberal GF (70/85)")

        // And it must reach deco no later: if the liberal setting already requires deco,
        // the conservative one must too (it can never be the only one that's still clear).
        if liberal.decoRequired {
            XCTAssertTrue(conservative.decoRequired,
                          "if liberal GF already requires deco, the more conservative GF must require it too")
        }

        // Fresh-tissue NDL sanity at the same depth: conservative <= liberal.
        let liberalNDL = await simulate(engine: engine, depth: depth, minutes: 1,
                                        tissues: freshSurfaceTissues(),
                                        gfLow: 0.70, gfHigh: 0.85).ndlMinutes
        let conservativeNDL = await simulate(engine: engine, depth: depth, minutes: 1,
                                             tissues: freshSurfaceTissues(),
                                             gfLow: 0.30, gfHigh: 0.70).ndlMinutes
        XCTAssertLessThanOrEqual(conservativeNDL, liberalNDL,
                                 "fresh-tissue NDL under conservative GF must be <= NDL under liberal GF at \(Int(depth)) m")
    }

    // MARK: - 6. Repetitive dive: residual nitrogen shortens NDL

    func test06_repetitiveDiveShortensNDL() async {
        let depth = 20.0
        let engine = DecoEngine()

        // Fresh-tissue NDL at the target depth (the "first dive").
        let freshNDL = await simulate(engine: engine, depth: depth, minutes: 1,
                                      tissues: freshSurfaceTissues(),
                                      gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes

        // Pre-load tissues with a prior dive: 20 min at 25 m, then carry the residual
        // nitrogen straight into the new dive (no full off-gassing) — a repetitive dive.
        let preloaded = await simulate(engine: engine, depth: 25, minutes: 20,
                                       tissues: freshSurfaceTissues(),
                                       gfLow: gfLowDefault, gfHigh: gfHighDefault).tissuesPN2

        let repetNDL = await simulate(engine: engine, depth: depth, minutes: 1,
                                      tissues: preloaded,
                                      gfLow: gfLowDefault, gfHigh: gfHighDefault).ndlMinutes

        XCTAssertLessThanOrEqual(repetNDL, freshNDL,
                                 "starting a dive with residual nitrogen must not yield a LONGER NDL than starting fresh at the same depth")
        // The preload here is heavy enough that it should be strictly shorter, not merely equal.
        XCTAssertLessThan(repetNDL, freshNDL,
                          "a substantial residual-nitrogen load must strictly shorten the NDL at \(Int(depth)) m")
    }

    // MARK: - 7. Gap compensation does NOT under-count loading

    func test07_compensateGapDoesNotUnderCount() async {
        let depth = 30.0
        let missedSeconds = 120   // 2 minutes of missed sensor time
        let start = freshSurfaceTissues()

        // Path A: a single compensateGap call covering the whole missed window.
        let gapEngine = DecoEngine()
        let gapResult = await gapEngine.compensateGap(
            depthMeters: depth,
            missedSeconds: missedSeconds,
            tissuesPN2: start,
            maxDepth: depth,
            gfLow: gfLowDefault,
            gfHigh: gfHighDefault,
            fN2: Self.breathingFN2
        )

        // Path B: the same window applied as individual 1-second ticks.
        let tickEngine = DecoEngine()
        var tissues = start
        var perSecond: DecoResult!
        for _ in 0..<missedSeconds {
            perSecond = await tickEngine.tick(
                depthMeters: depth,
                dtSeconds: 1,
                tissuesPN2: tissues,
                maxDepth: depth,
                gfLow: gfLowDefault,
                gfHigh: gfHighDefault,
                fN2: Self.breathingFN2
            )
            tissues = perSecond.tissuesPN2
        }

        // Safety direction: gap compensation must load each tissue AT LEAST as much as the
        // per-second integration (it must never under-count nitrogen). Exponential loading
        // is exact regardless of step size, so they should match to within float tolerance;
        // the strict inequality below is the safety guard against silent under-counting.
        let tol = 1e-9
        for i in 0..<16 {
            XCTAssertGreaterThanOrEqual(gapResult.tissuesPN2[i] + tol, perSecond.tissuesPN2[i],
                                        "tissue \(i): gap compensation under-counted loading vs per-second ticks")
            // And it must not WILDLY over-count either (within a small tolerance) — sanity.
            XCTAssertEqual(gapResult.tissuesPN2[i], perSecond.tissuesPN2[i], accuracy: 1e-4,
                           "tissue \(i): gap compensation should match per-second integration within tolerance")
        }
        // Overall loading metric must also be at least as high (safety direction).
        XCTAssertGreaterThanOrEqual(gapResult.tissueLoad + tol, perSecond.tissueLoad,
                                    "gap-compensated max tissue loading must be >= per-second loading")
    }

    // MARK: - 8. Continued bottom time only loads tissues further (off-gassing guard)

    func test08_bottomTimeIsMonotonicallyOnGassing() async {
        let depth = 25.0
        let engine = DecoEngine()
        var tissues = freshSurfaceTissues()
        var prevLoad = DecoEngine.maxTissueLoading(tissues)

        // Each minute at constant depth must not REDUCE the max tissue loading
        // (you can only on-gas while staying deep). Catches a sign/direction flip.
        for minute in 1...12 {
            let r = await engine.tick(
                depthMeters: depth,
                dtSeconds: 60,
                tissuesPN2: tissues,
                maxDepth: depth,
                gfLow: gfLowDefault,
                gfHigh: gfHighDefault,
                fN2: Self.breathingFN2
            )
            tissues = r.tissuesPN2
            let load = r.tissueLoad
            XCTAssertGreaterThanOrEqual(load + 1e-9, prevLoad,
                                        "minute \(minute): max tissue loading must not decrease while staying at \(Int(depth)) m")
            prevLoad = load
        }
    }

    // MARK: - 9. Operative-ceiling GF is anchored on the FIRST STOP, not max depth
    //   (v1.1.4 precision-audit fix). gfLow at the first-stop depth, gfHigh at the surface,
    //   gfLow (clamped) below the first stop — and never MORE permissive than the old
    //   max-depth anchor at the same ascent depth.

    func test09_currentGF_firstStopAnchorSemantics() {
        let gfLow = 0.40, gfHigh = 0.85
        let firstStop = 9.0

        // At the surface → gfHigh.
        XCTAssertEqual(DecoEngine.currentGF(depth: 0, firstStopDepth: firstStop, gfLow: gfLow, gfHigh: gfHigh),
                       gfHigh, accuracy: 1e-9, "GF at the surface must equal gfHigh")
        // At the first stop → gfLow.
        XCTAssertEqual(DecoEngine.currentGF(depth: firstStop, firstStopDepth: firstStop, gfLow: gfLow, gfHigh: gfHigh),
                       gfLow, accuracy: 1e-9, "GF at the first-stop depth must equal gfLow")
        // Below the first stop (deeper) → clamped to gfLow (most conservative).
        XCTAssertEqual(DecoEngine.currentGF(depth: 30, firstStopDepth: firstStop, gfLow: gfLow, gfHigh: gfHigh),
                       gfLow, accuracy: 1e-9, "below the first stop GF must clamp to gfLow")
        // Midway → halfway between gfLow and gfHigh.
        XCTAssertEqual(DecoEngine.currentGF(depth: firstStop / 2, firstStopDepth: firstStop, gfLow: gfLow, gfHigh: gfHigh),
                       (gfLow + gfHigh) / 2, accuracy: 1e-9, "GF at half the first-stop depth must be the midpoint")
        // No first stop (≤ 1 m → not in deco) → surface GF.
        XCTAssertEqual(DecoEngine.currentGF(depth: 5, firstStopDepth: 0, gfLow: gfLow, gfHigh: gfHigh),
                       gfHigh, accuracy: 1e-9, "with no first stop the operative GF must be gfHigh")

        // Conservative direction vs the OLD max-depth anchor: at any ascent depth shallower
        // than maxDepth, the first-stop anchor must give a GF <= the max-depth anchor
        // (lower GF = deeper ceiling = stricter), since firstStop < maxDepth.
        let maxDepth = 40.0
        for d in stride(from: 0.0, through: firstStop, by: 1.0) {
            let firstStopGF = DecoEngine.currentGF(depth: d, firstStopDepth: firstStop, gfLow: gfLow, gfHigh: gfHigh)
            let oldMaxDepthGF = gfHigh - (gfHigh - gfLow) * (d / maxDepth)   // the pre-fix formula
            XCTAssertLessThanOrEqual(firstStopGF, oldMaxDepthGF + 1e-9,
                "at \(d) m the first-stop-anchored GF must not be more permissive (higher) than the old max-depth anchor")
        }
    }

    // MARK: - 10. Operative ceiling no longer depends on max depth (the anchor moved off maxDepth)

    func test10_operativeCeilingIndependentOfMaxDepth() async {
        let engine = DecoEngine()
        // Drive a real deco obligation, then carry those tissues into two shallow-ascent
        // ticks that differ ONLY in the maxDepth argument.
        let decoTissues = await simulate(engine: engine, depth: 40, minutes: 30,
                                         tissues: freshSurfaceTissues(),
                                         gfLow: gfLowDefault, gfHigh: gfHighDefault).tissuesPN2

        let ascentDepth = 9.0
        let shallowMax = await engine.tick(depthMeters: ascentDepth, dtSeconds: 1,
                                           tissuesPN2: decoTissues, maxDepth: 40,
                                           gfLow: gfLowDefault, gfHigh: gfHighDefault, fN2: Self.breathingFN2)
        let deeperMax = await engine.tick(depthMeters: ascentDepth, dtSeconds: 1,
                                          tissuesPN2: decoTissues, maxDepth: 60,
                                          gfLow: gfLowDefault, gfHigh: gfHighDefault, fN2: Self.breathingFN2)

        XCTAssertEqual(shallowMax.ceiling, deeperMax.ceiling, accuracy: 1e-6,
            "operative ceiling must be anchored on the first stop, not max depth: identical tissues/depth/GF must give the same ceiling regardless of maxDepth")
        XCTAssertGreaterThan(shallowMax.ceiling, 0.0,
            "this scenario must still be a real deco obligation (ceiling above the surface)")
    }
}
