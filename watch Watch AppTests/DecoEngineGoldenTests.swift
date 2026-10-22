//
//  DecoEngineGoldenTests.swift
//  watch Watch AppTests
//
//  GOLDEN / CROSS-CHECK tests for DecoEngine (Bühlmann ZHL-16C + Gradient Factors).
//
//  WHY THIS FILE EXISTS
//  --------------------
//  The sibling suite (DecoEngineTests) asserts only MONOTONIC / DIRECTIONAL properties
//  (NDL shrinks with depth, deco eventually appears, conservative is never more
//  permissive, …). Those catch sign flips but NOT a systematic off-by-one or a wrong
//  GF/M-value algebra that still happens to be monotonic. This file closes that gap
//  with an INDEPENDENT closed-form numeric reference and asserts the engine's
//  `DecoResult.ndlMinutes` agrees within a documented tolerance.
//
//  The reference is implemented from scratch in this file. It does NOT call DecoEngine.
//  It re-derives the ZHL-16C coefficients, the inspired-pN2 formula, the exponential
//  tissue-loading update, and the GF-adjusted surfacing M-value rule — all copied
//  EXACTLY from the engine source (watch Watch App/DecoEngine.swift and the
//  `ZHL16C_N2` table in ZHL16C.swift) — so the test cross-checks the engine's
//  INTEGRATION / LOOP / GF-application logic against a closed-form solution, not an
//  external table (none is bundled).
//
//  ENGINE MODEL REPRODUCED HERE (verbatim from source)
//  ---------------------------------------------------
//  * 16 half-times / a / b: the `ZHL16C_N2` table (ZHL16C.swift).
//  * Inspired pN2 (applyTissueLoading / computeNDLMinutes):
//        ambientBar  = 1.0 + depth/10.0
//        waterVapor  = 0.0627 bar
//        inspiredPN2 = max(0, (ambientBar - waterVapor) * fN2)
//  * Tissue update (constant-ambient exact exponential, k = ln2/halfTime):
//        p_i(t) = inspiredPN2 + (p0_i - inspiredPN2) * exp(-k_i * t)   (t in MINUTES)
//        ln2 = 0.6931471805599453   (the engine's literal, not Foundation's M_LN2)
//  * GF-adjusted ceiling (computeCeilingBar, gf in 0..1):
//        denom    = gf/b + (1 - gf)
//        pAllow_i = (p_i - a_i*gf) / denom
//        ceilBar  = max(1.0, max_i pAllow_i)
//        ceilMeters = max(0, (ceilBar - 1) * 10)
//  * NDL (computeNDLMinutes), the definition we cross-check:
//        - depth < 1.0           → 99 (unlimited sentinel)
//        - uses GF = gfHigh (the "can I surface directly?" question)
//        - if the CURRENT (already-loaded) state has gfHigh-ceiling > 0.3 m → NDL = 0
//        - else step minute = 1…200, load all tissues 1 min, recompute gfHigh-ceiling;
//          the FIRST minute whose ceiling > 0.3 m is returned as NDL.
//        - never breached within 200 min → 99.
//      The 0.3 m threshold (NOT 0) and the integer-minute discretization are
//      reproduced exactly below.
//
//  REFERENCE METHOD
//  ----------------
//  For a square dive held at constant depth, each tissue loads on the SAME exact
//  exponential the engine uses. The reference therefore:
//    1. Builds the same surface-equilibrium start tissues the engine/DiveMainView use.
//    2. Applies one loading step of the same dt the test will drive the engine with
//       (so both start their NDL countdown from the identical post-tick tissue state).
//    3. Reproduces computeNDLMinutes EXACTLY as an independent re-implementation:
//       integer-minute stepping of the closed-form loading, gfHigh ceiling, 0.3 m
//       threshold. This is the "fine-grained independent re-implementation of THAT
//       simulation" the brief asks for when the definition is itself a 1-min loop.
//    4. ALSO computes a fully ANALYTIC per-tissue NDL (solving p_i(t) = ceiling
//       threshold in closed form, ceil to the next whole minute, min over tissues)
//       and asserts the analytic and integer-loop references agree — guarding the
//       reference itself.
//  The engine is then driven to the identical square dive and `ndlMinutes` compared.
//
//  TOLERANCE
//  ---------
//  Because both the engine's NDL and the reference are quantised to whole minutes and
//  the gfHigh-ceiling crossing can land arbitrarily close to a minute boundary, an
//  exact-match could differ by ±1 purely from where the crossing falls relative to the
//  integer grid. The analytic NDL (ceil of the real-valued crossing time) and the
//  integer-loop NDL can also differ by 1 at a boundary. We therefore allow ±1 minute
//  for finite NDLs. This is tight enough that a real off-by-one bug of ≥2 min, a wrong
//  GF formula, or a wrong M-value would still fail. The unlimited sentinel (99) is
//  asserted exactly.
//
//  DecoEngine is an `actor`; every call is `await`-ed from an `async` test method
//  (also required so the @MainActor/actor allocation is safe on watchOS).
//

import XCTest
@testable import watch_Watch_App

final class DecoEngineGoldenTests: XCTestCase {

    // MARK: - Engine constants reproduced verbatim (source of truth: DecoEngine.swift)

    /// ln2 literal exactly as in DecoEngine (`private let ln2`). Using the same literal
    /// rather than Foundation's M_LN2 keeps the reference bit-for-bit aligned with the engine.
    private static let ln2 = 0.6931471805599453

    /// ZHL-16C N2 table — copied verbatim from `struct ZHL16C_N2` (ZHL16C.swift).
    /// v1.2 (2026-06 audit N2): 구획 5–15 a 를 출판 ZH-L16C 값으로 교체(엔진과 동기).
    private static let halfTimes: [Double] = [
        4.0, 8.0, 12.5, 18.5, 27.0, 38.3, 54.3, 77.0,
        109.0, 146.0, 187.0, 239.0, 305.0, 390.0, 498.0, 635.0
    ]
    private static let aCoef: [Double] = [
        1.1696, 1.0, 0.8618, 0.7562, 0.6200, 0.5043, 0.4410, 0.4000,
        0.3750, 0.3500, 0.3295, 0.3065, 0.2835, 0.2610, 0.2480, 0.2327
    ]
    private static let bCoef: [Double] = [
        0.5578, 0.6514, 0.7222, 0.7825, 0.8126, 0.8434, 0.8693, 0.8910,
        0.9092, 0.9222, 0.9319, 0.9403, 0.9477, 0.9544, 0.9602, 0.9653
    ]

    /// Water-vapor pressure constant used by the engine (applyTissueLoading / computeNDLMinutes).
    private static let waterVaporBar = 0.0627

    /// The unlimited-NDL sentinel returned by the engine (99).
    private static let ndlUnlimited = 99

    /// The engine's NDL deco-entry threshold: a gfHigh ceiling > 0.3 m means "deco".
    private static let ndlCeilThresholdMeters = 0.3

    /// Air N2 fraction used to drive the running model (matches DecoEngineTests / the app).
    private static let breathingFN2 = 0.79

    /// ±1 minute tolerance for finite NDL comparisons (see header for justification).
    private static let ndlToleranceMinutes = 1

    // MARK: - Surface-equilibrium start tissues (built like DiveMainView)

    /// Surface-equilibrium tissues exactly as DiveMainView builds them:
    /// pAtm 1.01325 bar, water vapor 0.0627 bar, fN2 0.7808 → ≈ 0.7405 bar, ×16.
    private func freshSurfaceTissues() -> [Double] {
        let pAtm = 1.01325
        let waterVapor = 0.0627
        let inspiredPN2 = (pAtm - waterVapor) * 0.7808   // ≈ 0.7405 bar
        return Array(repeating: inspiredPN2, count: 16)
    }

    // MARK: - Independent reference: inspired pN2 (engine formula)

    private func inspiredPN2(depth: Double, fN2: Double) -> Double {
        let ambientBar = 1.0 + depth / 10.0
        return max(0.0, (ambientBar - Self.waterVaporBar) * fN2)
    }

    // MARK: - Independent reference: one exact exponential loading step (minutes)

    private func loadOnce(_ tissues: [Double], depth: Double, dtMinutes: Double, fN2: Double) -> [Double] {
        guard dtMinutes > 0 else { return tissues }
        let insp = inspiredPN2(depth: depth, fN2: fN2)
        var out = tissues
        for i in 0..<16 {
            let k = Self.ln2 / Self.halfTimes[i]
            out[i] = insp + (out[i] - insp) * exp(-k * dtMinutes)
        }
        return out
    }

    // MARK: - Independent reference: GF-adjusted ceiling in meters (computeCeilingBar)

    private func ceilingMeters(_ tissues: [Double], gf: Double) -> Double {
        var requiredAmbient = 1.0
        for i in 0..<16 {
            let pt = tissues[i]
            let a = Self.aCoef[i]
            let b = Self.bCoef[i]
            let denom = (gf / b) + (1.0 - gf)
            if denom <= 0 { continue }
            let pAllow = (pt - a * gf) / denom
            requiredAmbient = max(requiredAmbient, pAllow)
        }
        let bar = requiredAmbient.isFinite ? requiredAmbient : 1.0
        return max(0.0, (bar - 1.0) * 10.0)
    }

    // MARK: - Independent reference NDL #1: integer-minute re-implementation

    /// Re-implements computeNDLMinutes EXACTLY, independently. Input `tissues` is the
    /// state AFTER the current tick's loading (same as the engine's input to its own NDL).
    private func referenceNDL_integerLoop(postTickTissues tissues: [Double],
                                          depth: Double,
                                          gfHigh: Double,
                                          fN2: Double) -> Int {
        if depth < 1.0 { return Self.ndlUnlimited }

        // Already in deco at the current (post-tick) state?
        if ceilingMeters(tissues, gf: gfHigh) > Self.ndlCeilThresholdMeters { return 0 }

        var sim = tissues
        for minute in 1...200 {
            sim = loadOnce(sim, depth: depth, dtMinutes: 1.0, fN2: fN2)
            if ceilingMeters(sim, gf: gfHigh) > Self.ndlCeilThresholdMeters {
                return minute
            }
        }
        return Self.ndlUnlimited
    }

    // MARK: - Independent reference NDL #2: fully analytic per-tissue closed form

    /// Solves, per tissue, the real-valued time t (minutes) at which the gfHigh ceiling
    /// first exceeds the 0.3 m threshold, then takes the per-tissue MINIMUM and ceils to
    /// the next whole minute (matching the engine's "first minute that breaches" rule).
    ///
    /// Ceiling > 0.3 m  ⇔  ceilBar > 1.03 bar  ⇔  some tissue's pAllow > 1.03.
    /// pAllow_i(t) = (p_i(t) - a_i*gf) / (gf/b_i + (1-gf)) > 1.03
    ///   ⇔ p_i(t) > a_i*gf + 1.03 * (gf/b_i + (1-gf))   =: Pcrit_i
    /// With p_i(t) = insp + (p0_i - insp)*exp(-k_i t), and insp > Pcrit_i required for a
    /// finite crossing (on-gassing toward insp): solve for t.
    /// Returns Double.infinity for a tissue that never breaches (insp <= Pcrit_i).
    private func referenceNDL_analytic(postTickTissues tissues: [Double],
                                       depth: Double,
                                       gfHigh: Double,
                                       fN2: Double) -> Int {
        if depth < 1.0 { return Self.ndlUnlimited }

        // Already in deco?
        if ceilingMeters(tissues, gf: gfHigh) > Self.ndlCeilThresholdMeters { return 0 }

        let insp = inspiredPN2(depth: depth, fN2: fN2)
        let ceilBarThreshold = 1.0 + Self.ndlCeilThresholdMeters / 10.0   // 1.03 bar

        var minMinutes = Double.infinity
        for i in 0..<16 {
            let a = Self.aCoef[i]
            let b = Self.bCoef[i]
            let denom = (gfHigh / b) + (1.0 - gfHigh)
            guard denom > 0 else { continue }
            // p_i needed for pAllow_i == threshold:
            let pCrit = ceilBarThreshold * denom + a * gfHigh
            // p_i(t) rises toward insp; a finite crossing exists only if insp > pCrit.
            // Guard against tissues already at/over threshold (shouldn't happen — handled above).
            let p0 = tissues[i]
            if p0 >= pCrit {
                // Already over for this tissue (defensive; would have been caught above) → 0.
                return 0
            }
            guard insp > pCrit else { continue }   // never breaches → infinity
            // insp + (p0 - insp)*exp(-k t) = pCrit
            // exp(-k t) = (pCrit - insp) / (p0 - insp)   (both numerator & denom negative → positive ratio < 1)
            let ratio = (pCrit - insp) / (p0 - insp)
            guard ratio > 0, ratio < 1 else { continue }
            let k = Self.ln2 / Self.halfTimes[i]
            let t = -log(ratio) / k
            if t < minMinutes { minMinutes = t }
        }

        if !minMinutes.isFinite { return Self.ndlUnlimited }
        // Engine reports the FIRST whole minute at which the ceiling EXCEEDS threshold.
        // The real crossing time t means at minute = ceil(t) the loop sees breach.
        let m = Int(ceil(minMinutes))
        if m <= 0 { return 0 }
        if m > 200 { return Self.ndlUnlimited }
        return m
    }

    // MARK: - Drive the engine to a square dive (same start state as the reference)

    /// Holds `depth` for `minutes` whole minutes via repeated `tick(dt=60s)`, mirroring
    /// the way the app aggregates a minute of loading. Exponential loading is exact for
    /// any step size, so 60 s steps reach the same state as 1 s steps. Returns the final
    /// DecoResult and the post-tick tissues.
    @discardableResult
    private func driveEngineSquare(_ engine: DecoEngine,
                                   depth: Double,
                                   minutes: Int,
                                   start: [Double],
                                   gfLow: Double,
                                   gfHigh: Double) async -> DecoResult {
        var tissues = start
        var last: DecoResult!
        let steps = max(1, minutes)
        for _ in 0..<steps {
            last = await engine.tick(
                depthMeters: depth,
                dtSeconds: 60,
                tissuesPN2: tissues,
                maxDepth: depth,
                gfLow: gfLow,
                gfHigh: gfHigh,
                fN2: Self.breathingFN2
            )
            tissues = last.tissuesPN2
        }
        return last
    }

    // MARK: - Core golden assertion for a single (depth, gf) point, fresh tissues

    /// Drives the engine for ONE tick at `depth` from fresh surface tissues, computes the
    /// two independent references from the identical post-tick state, and asserts agreement.
    /// `minutes` lets callers add bottom time before the NDL snapshot.
    private func assertGoldenNDL(depth: Double,
                                 gfLow: Double,
                                 gfHigh: Double,
                                 minutes: Int = 1,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) async {
        let engine = DecoEngine()
        let start = freshSurfaceTissues()

        // Engine: drive the square dive, read its NDL.
        let r = await driveEngineSquare(engine, depth: depth, minutes: minutes,
                                        start: start, gfLow: gfLow, gfHigh: gfHigh)

        // Reference: reproduce the post-tick tissue state independently (apply the same
        // total loading the engine applied: `minutes` whole minutes at `depth`).
        var refTissues = start
        for _ in 0..<max(1, minutes) {
            refTissues = loadOnce(refTissues, depth: depth, dtMinutes: 1.0, fN2: Self.breathingFN2)
        }
        let refLoop = referenceNDL_integerLoop(postTickTissues: refTissues, depth: depth,
                                               gfHigh: gfHigh, fN2: Self.breathingFN2)
        let refAnalytic = referenceNDL_analytic(postTickTissues: refTissues, depth: depth,
                                                gfHigh: gfHigh, fN2: Self.breathingFN2)

        // Guard the reference against itself: the two independent derivations must agree (±1).
        if refLoop != Self.ndlUnlimited || refAnalytic != Self.ndlUnlimited {
            XCTAssertLessThanOrEqual(abs(refLoop - refAnalytic), Self.ndlToleranceMinutes,
                "reference self-check failed at \(Int(depth)) m gfHigh=\(gfHigh): integer-loop NDL \(refLoop) vs analytic NDL \(refAnalytic)",
                file: file, line: line)
        } else {
            XCTAssertEqual(refLoop, refAnalytic,
                "reference self-check: both references should be unlimited at \(Int(depth)) m",
                file: file, line: line)
        }

        // GOLDEN: engine NDL must match the independent reference.
        if refLoop == Self.ndlUnlimited {
            XCTAssertEqual(r.ndlMinutes, Self.ndlUnlimited,
                "engine NDL at \(Int(depth)) m (gf \(gfLow)/\(gfHigh)) should be unlimited (99) like the reference, got \(r.ndlMinutes)",
                file: file, line: line)
        } else {
            XCTAssertLessThanOrEqual(abs(r.ndlMinutes - refLoop), Self.ndlToleranceMinutes,
                "GOLDEN MISMATCH at \(Int(depth)) m (gf \(gfLow)/\(gfHigh)): engine NDL \(r.ndlMinutes) vs independent reference \(refLoop) (analytic \(refAnalytic)); tolerance ±\(Self.ndlToleranceMinutes) min",
                file: file, line: line)
        }
    }

    // MARK: - 1. GOLDEN NDL cross-check on air at moderate GF (70/85, liberal)

    func testGolden01_ndlAir_liberalGF_70_85() async {
        // Liberal GF as in the brief.
        for depth in [18.0, 24.0, 30.0, 40.0] {
            await assertGoldenNDL(depth: depth, gfLow: 0.70, gfHigh: 0.85)
        }
    }

    // MARK: - 2. GOLDEN NDL cross-check on air at conservative GF (30/70)

    func testGolden02_ndlAir_conservativeGF_30_70() async {
        for depth in [18.0, 24.0, 30.0, 40.0] {
            await assertGoldenNDL(depth: depth, gfLow: 0.30, gfHigh: 0.70)
        }
    }

    // MARK: - 3. GOLDEN NDL cross-check at the default app GF (40/80)

    func testGolden03_ndlAir_defaultGF_40_80() async {
        for depth in [18.0, 24.0, 30.0, 40.0] {
            await assertGoldenNDL(depth: depth, gfLow: 0.40, gfHigh: 0.80)
        }
    }

    // MARK: - 4. Conservative NDL <= liberal NDL AND each matches its own reference

    func testGolden04_conservativeNDL_leLiberal_andEachMatchesReference() async {
        let depths = [18.0, 24.0, 30.0, 40.0]
        for depth in depths {
            // Liberal engine NDL.
            let liberalEngine = DecoEngine()
            let liberal = await driveEngineSquare(liberalEngine, depth: depth, minutes: 1,
                                                  start: freshSurfaceTissues(),
                                                  gfLow: 0.70, gfHigh: 0.85)
            // Conservative engine NDL.
            let consEngine = DecoEngine()
            let conservative = await driveEngineSquare(consEngine, depth: depth, minutes: 1,
                                                       start: freshSurfaceTissues(),
                                                       gfLow: 0.30, gfHigh: 0.70)

            // Safety direction.
            XCTAssertLessThanOrEqual(conservative.ndlMinutes, liberal.ndlMinutes,
                "conservative GF (30/70) NDL must be <= liberal GF (70/85) NDL at \(Int(depth)) m")

            // And each must independently match its own closed-form reference.
            await assertGoldenNDL(depth: depth, gfLow: 0.70, gfHigh: 0.85)
            await assertGoldenNDL(depth: depth, gfLow: 0.30, gfHigh: 0.70)
        }
    }

    // MARK: - 5. GOLDEN: shallow depth — engine ≡ reference; 6 m unlimited (10 m GF별 정확화)

    func testGolden05_shallowDepthIsUnlimited() async {
        // v1.2 (2026-06 audit N2): ZH-L16C 교체(보수화)로 "10 m는 무조건 무제한"이라는 A-시절
        //   전제가 깨졌다 — 10 m GF30/70은 유한 NDL(~175분, 느린 구획의 낮아진 C M-value).
        //   더 보수적인(짧은) NDL은 안전 방향이므로 의도된 변화. 본 테스트의 골든 속성:
        //   (1) 모든 조합에서 엔진 ≡ 독립 기준, (2) 6 m는 전 출하 GF에서 여전히 무제한,
        //   (3) 10 m GF40/80·70/85 무제한 유지, 10 m GF30/70은 유한·합리 구간(120–200분).
        for depth in [6.0, 10.0] {
            for (gfLow, gfHigh) in [(0.40, 0.80), (0.30, 0.70), (0.70, 0.85)] {
                let engine = DecoEngine()
                let r = await driveEngineSquare(engine, depth: depth, minutes: 1,
                                                start: freshSurfaceTissues(),
                                                gfLow: gfLow, gfHigh: gfHigh)
                var refTissues = freshSurfaceTissues()
                refTissues = loadOnce(refTissues, depth: depth, dtMinutes: 1.0, fN2: Self.breathingFN2)
                let refLoop = referenceNDL_integerLoop(postTickTissues: refTissues, depth: depth,
                                                       gfHigh: gfHigh, fN2: Self.breathingFN2)

                XCTAssertEqual(r.ndlMinutes, refLoop,
                    "engine (\(r.ndlMinutes)) vs reference (\(refLoop)) mismatch at \(Int(depth)) m gf \(gfLow)/\(gfHigh)")

                let isFiniteCase = depth >= 10.0 && gfLow == 0.30 && gfHigh == 0.70
                if isFiniteCase {
                    // 10 m GF30/70 (ZH-L16C): 유한 NDL — 해석해 ≈175분. 합리 구간으로 고정해
                    //   A 회귀(무제한 복귀)와 비정상 붕괴(과소)를 모두 탐지.
                    XCTAssertGreaterThan(refLoop, 120,
                        "10 m GF30/70 NDL collapsed to \(refLoop) min — coefficient/algebra regression")
                    XCTAssertLessThanOrEqual(refLoop, 200,
                        "10 m GF30/70 NDL should be finite (<=200, ~175 expected); unlimited means ZH-L16A regression")
                } else {
                    XCTAssertEqual(refLoop, Self.ndlUnlimited,
                        "at \(Int(depth)) m (gf \(gfLow)/\(gfHigh)) NDL should be unlimited, got \(refLoop)")
                }
            }
        }
    }

    // MARK: - 6. GOLDEN direction: deep+long profile → deco required AND reference ceiling > 0

    func testGolden06_decoRequired_directionAgreement() async {
        // A long bottom time at 40 m on air must drive a deco obligation in BOTH the
        // engine (decoRequired == true) and the independent reference (gfHigh ceiling > 0).
        let depth = 40.0
        let minutes = 30
        let gfLow = 0.40, gfHigh = 0.80

        let engine = DecoEngine()
        let r = await driveEngineSquare(engine, depth: depth, minutes: minutes,
                                        start: freshSurfaceTissues(),
                                        gfLow: gfLow, gfHigh: gfHigh)

        // Reference: replicate the same loading and check the gfHigh surfacing ceiling.
        var refTissues = freshSurfaceTissues()
        for _ in 0..<minutes {
            refTissues = loadOnce(refTissues, depth: depth, dtMinutes: 1.0, fN2: Self.breathingFN2)
        }
        let refCeil = ceilingMeters(refTissues, gf: gfHigh)

        XCTAssertTrue(r.decoRequired,
            "engine: \(minutes) min at \(Int(depth)) m must set decoRequired == true")
        XCTAssertGreaterThan(refCeil, 0.0,
            "reference: \(minutes) min at \(Int(depth)) m must produce a gfHigh ceiling > 0 m (deco obligation)")
        // Direction agreement: both say "cannot surface directly".
        XCTAssertEqual(r.decoRequired, refCeil > 0.1,
            "engine.decoRequired (\(r.decoRequired)) must agree with reference ceiling>0.1 (\(refCeil) m)")
        // Engine NDL must be 0 once in mandatory deco; reference agrees.
        XCTAssertEqual(r.ndlMinutes, 0,
            "engine: once in mandatory deco NDL must be 0")
    }

    // MARK: - 7. GOLDEN: engine ceiling (gfHigh) matches reference ceiling numerically

    func testGolden07_engineCeilingMatchesReferenceCeiling() async {
        // Cross-check the ceiling algebra itself (the GF/M-value formula), not just NDL.
        // Drive a profile into deco, then compare the engine's reported ceiling against
        // the reference ceiling computed from the engine's OWN returned tissues at gfHigh.
        // (The engine's `ceiling` uses depth-interpolated GF; at the surface-question it
        // uses gfHigh, which is what `decoRequired` keys off — we reproduce that.)
        let depth = 45.0
        let minutes = 25
        let gfLow = 0.40, gfHigh = 0.80

        let engine = DecoEngine()
        let r = await driveEngineSquare(engine, depth: depth, minutes: minutes,
                                        start: freshSurfaceTissues(),
                                        gfLow: gfLow, gfHigh: gfHigh)

        // The engine's reported `ceiling` is computed at the depth-interpolated GF.
        // currentGF(depth, maxDepth=depth) → t = 1 - depth/maxDepth = 0 → gfLow at the
        // bottom. Reproduce that exactly and compare to the engine's reported ceiling.
        let interpGF = gfLow   // at depth == maxDepth, the interpolation yields gfLow.
        let refCeilAtInterp = ceilingMeters(r.tissuesPN2, gf: interpGF)
        XCTAssertEqual(r.ceiling, refCeilAtInterp, accuracy: 0.05,
            "engine ceiling (\(r.ceiling) m) must match reference ceiling at the interpolated GF (\(refCeilAtInterp) m)")

        // And the gfHigh surfacing ceiling (the decoRequired driver) must be > 0 here.
        let refSurfaceCeil = ceilingMeters(r.tissuesPN2, gf: gfHigh)
        XCTAssertTrue(r.decoRequired == (refSurfaceCeil > 0.1),
            "decoRequired (\(r.decoRequired)) must agree with reference gfHigh ceiling>0.1 (\(refSurfaceCeil) m)")
    }

    // MARK: - 8. GOLDEN: NDL after accumulated bottom time still matches reference

    func testGolden08_ndlAfterBottomTimeMatchesReference() async {
        // Snapshot the NDL partway through a dive (residual loading present) and confirm
        // the engine still agrees with the independent reference from the same state.
        // 30 m, NDL read after 8 minutes of on-gassing.
        await assertGoldenNDL(depth: 30.0, gfLow: 0.40, gfHigh: 0.80, minutes: 8)
        await assertGoldenNDL(depth: 24.0, gfLow: 0.70, gfHigh: 0.85, minutes: 8)
        await assertGoldenNDL(depth: 18.0, gfLow: 0.30, gfHigh: 0.70, minutes: 12)
    }

    // MARK: - 9. EXTERNAL CITED TABLE — engine DEFAULT GF is conservative vs US Navy NDLs
    //
    // WHY THIS IS DIFFERENT FROM TESTS 1-8: every assertion above cross-checks the engine
    // against a re-implementation of the engine's OWN coefficients/formula, so it cannot
    // catch a wrong-model / wrong-constant error shared by both. This test asserts against
    // INDEPENDENT, EXTERNALLY-PUBLISHED numbers a reviewer can trace to a citation, NOT
    // recomputed from the engine.
    //
    // EXTERNAL REFERENCE (hardcoded, cited):
    //   U.S. Navy Diving Manual, Revision 6 (2008) / Rev 7 (2016), Chapter 9, Table 9-7
    //   "No-Decompression Limits ... for No-Decompression Air Dives" (air, sea level).
    //   Depth (fsw → m) : NDL (min)
    //     40 fsw  (12.2 m) : 163   ← v1.2 (2026-06 audit N2)에서 추가 (09b, 기준구현 경유)
    //     50 fsw  (15.2 m) : 92    ← v1.2 (2026-06 audit N2)에서 추가
    //     60 fsw  (18.3 m) : 56
    //     70 fsw  (21.3 m) : 48
    //     80 fsw  (24.4 m) : 39
    //    100 fsw  (30.5 m) : 20
    //    130 fsw  (39.6 m) : 10
    //   Source: https://www.divetable.info/workshop/USN_Rev6.pdf (Table 9-7).
    //
    // SAFETY DIRECTION (the only assertion that is conservative-correct):
    //   The app ships Gradient Factors 40/80 by default (ConservativeLevel.normal).
    //   A Bühlmann GF 40/80 schedule is, by construction, MORE conservative than the
    //   liberal US Navy air NDLs. We therefore assert the engine's DEFAULT-GF NDL is
    //   <= the published US Navy NDL at each depth (engine never lets the diver stay
    //   longer than a real published recreational table). A regression that loosened the
    //   engine past a real table would FAIL here. We do NOT assert the reverse bound
    //   tightly (only a sane lower floor), so legitimate extra conservatism never flakes.
    //
    // v1.2 (2026-06 audit N2): a[] 가 출판 ZH-L16C 로 교체되어 얕은 수심(느린 구획 지배)
    //   에서도 보수성이 확보됐다. 12 m 는 엔진 표시 NDL 이 99 에서 캡되어 in-engine 으로는
    //   163 초과를 관측할 수 없으므로, 테스트 1–8 이 엔진과의 일치(±1분)를 보증하는
    //   독립 기준 구현(referenceNDL_analytic, 200분까지 관측)으로 09b 에서 검사한다 —
    //   A 테이블로 회귀하면 12 m GF40/80 이 167분(>163)이 되어 09b 가 실패한다.
    //   15 m(≈56분, 캡 미만)는 엔진 직접 검사에 포함.
    //
    // NOT ASSERTED AGAINST US NAVY: the engine driven at GF 100/100 (gfLow=gfHigh=1.0,
    //   the maximally-liberal pure-Bühlmann setting, which the app does NOT ship) is
    //   MORE permissive than these tables at shallow depths (18 m: ~63 vs 56 min) due to
    //   the +0.3 m ceiling hysteresis (computeNDLMinutes, 0.3 m, not 0).
    //   That is expected and documented — so GF100/100 is sanity-banded below, NOT bounded
    //   by the US Navy numbers.
    func testGolden09_defaultGF_isConservative_vsExternalUSNavyTable() async {
        // (depthMeters, US Navy Rev6 Table 9-7 air NDL minutes) — EXTERNAL CITED CONSTANTS.
        let usNavyAirNDL: [(depth: Double, ndl: Int)] = [
            (15.0, 92),
            (18.0, 56),
            (21.0, 48),
            (24.0, 39),
            (30.0, 20),
            (40.0, 10),
        ]

        for ref in usNavyAirNDL {
            let engine = DecoEngine()
            // App default GF (ConservativeLevel.normal = 40/80), 1 tick at depth.
            let r = await driveEngineSquare(engine, depth: ref.depth, minutes: 1,
                                            start: freshSurfaceTissues(),
                                            gfLow: 0.40, gfHigh: 0.80)
            let ndl = r.ndlMinutes

            // SAFETY: default-GF NDL must NOT exceed the published US Navy air NDL.
            XCTAssertLessThanOrEqual(ndl, ref.ndl,
                "UNSAFE: engine default-GF (40/80) NDL \(ndl) min at \(Int(ref.depth)) m EXCEEDS the published US Navy Rev6 Table 9-7 air NDL of \(ref.ndl) min — the engine is more permissive than an external recreational table.")

            // SANITY FLOOR: it must also be a positive finite NDL well above deco (catches a
            // bug that zeroed NDL outright). Loose on purpose — extra conservatism is fine.
            XCTAssertGreaterThan(ndl, 0,
                "engine default-GF NDL at \(Int(ref.depth)) m should be a positive no-deco limit, got \(ndl)")
            XCTAssertLessThan(ndl, Self.ndlUnlimited,
                "engine default-GF NDL at \(Int(ref.depth)) m (>=15 m on air) should be finite, got \(ndl)")
        }
    }

    // MARK: - 9b. EXTERNAL CITED TABLE (shallow) — reference implementation vs US Navy 40 fsw
    //
    // v1.2 (2026-06 audit N2): 12 m 는 모델 NDL(GF40/80, ZH-L16C ≈123분)이 엔진 표시 캡
    //   (99 = ∞ 표시)을 넘겨 in-engine 으로 관측 불가. 테스트 1–8 이 엔진과 ±1분 일치를
    //   보증하는 독립 폐형식 기준(referenceNDL_analytic, 200분까지 관측)으로 검사한다.
    //   ZH-L16A 로 회귀하면 12 m GF40/80 NDL 이 167분이 되어 US Navy 40 fsw 163분을
    //   초과 → 본 테스트가 실패한다(보수성 회귀 가드).
    func testGolden09b_shallowDefaultGF_referenceConservative_vsUSNavy40fsw() {
        // US Navy Rev6 Table 9-7: 40 fsw (12.19 m) → 163 min. 12.0 m 로 검사하면 같은 행
        //   대비 약간 얕아 모델 NDL 이 더 길어지므로, 통과 기준이 더 엄격해진다(안전 방향).
        let postTick = loadOnce(freshSurfaceTissues(), depth: 12.0, dtMinutes: 1.0, fN2: 0.79)
        let refNDL = referenceNDL_analytic(postTickTissues: postTick,
                                           depth: 12.0, gfHigh: 0.80, fN2: 0.79)
        XCTAssertLessThanOrEqual(refNDL, 163,
            "UNSAFE: ZH-L16C GF40/80 NDL \(refNDL) min at 12 m EXCEEDS US Navy Rev6 Table 9-7 40 fsw NDL 163 min — coefficient table regressed toward ZH-L16A (12 m analytic: A 167 vs C 123).")
        // 합리 구간: 폐형식 C 해석해 ≈123분 — 0 이나 200+(무한)로 무너지는 회귀도 차단.
        XCTAssertGreaterThan(refNDL, 60,
            "reference NDL at 12 m GF40/80 collapsed to \(refNDL) min — reference/coefficient regression")
        XCTAssertLessThan(refNDL, 200,
            "reference NDL at 12 m GF40/80 should be finite (<200), got \(refNDL)")
    }

    // MARK: - 10. EXTERNAL APPLES-TO-APPLES — GF100/100 ZH-L16C air NDL sanity band
    //
    // The brief's apples-to-apples external check: published raw ZH-L16C NDLs assume
    // GF 100/100. Driving the engine at gfLow=gfHigh=1.0 yields the pure-Bühlmann
    // surfacing M-value, so the NDL should land in the published ZH-L16C GF100/100 air
    // band. Because the engine adds a +0.3 m ceiling hysteresis (computeNDLMinutes uses
    // >0.3 m, not >0 m), engine GF100/100 NDLs run a few minutes LONGER than the bare
    // textbook crossing — so we assert a BAND around the published values rather than an
    // exact match, and we keep the upper edge of the band so a true blow-out (NDL far too
    // long → unsafe) still fails.
    //
    // v1.2 (2026-06 audit N2): a[] 가 출판 ZH-L16C 로 교체됨 — 밴드를 C 기준으로 재산정.
    // [출판 기준값] GF100/100(순수 Bühlmann ZH-L16C) 공기 NDL ≈ 18m 59–60 / 21m 40 /
    //  24m 29 / 30m 18 / 40m 8 분. 출처:
    //   * A.A. Bühlmann, «Tauchmedizin», 4. Auflage (Springer, 1995) — ZH-L16 계수와
    //     무감압한계 표의 원전.
    //   * Erik C. Baker, "Understanding M-values" (Immersed, Vol.3 No.3, 1998) —
    //     본 테스트가 쓰는 surfacing M-value 식 (p − a·gf)/(gf/b + 1 − gf)의 근거.
    //   * Subsurface deco 문서/구현(deco.c 의 buehlmann_N2_a/b, ZH-L16C) — 위 NDL이
    //     재현되는 공개 레퍼런스 구현. 엔진 a[] 와 동일 테이블.
    // [밴드 가장자리(lo/hi)의 의미 — 출판값과의 정확 일치를 주장하지 않음] lo/hi 는
    // 출판값 주위에 엔진-현재-구현(as-built) 편차를 문서화한 허용 구간이다.
    // 잔여 편차 원인은 한 가지: +0.3 m ceiling hysteresis(computeNDLMinutes 가 >0.3 m
    // 사용) — 전 수심에서 NDL 을 수 분 연장(해석해: 18 m 약 +3~+4분 → C+hys ≈63분,
    // 30 m 약 +1~2분). 과거 두 번째 편차였던 구획 5–15 의 ZH-L16A a[] 는 본 감사에서
    // C 로 교체되어 해소됨(18 m: A+hys 71분 → C+hys ≈63분). hi 가장자리는 A 회귀를
    // 탐지하도록 A+hys 값(18 m 71)을 배제한다.
    // 출하 기본 GF 40/80 이 외부 출판표보다 절대 관대하지 않음은 testGolden09(15–40 m,
    // 엔진 직접)·09b(12 m, 기준구현)가 US Navy Rev6 Table 9-7 상한으로 별도 보증한다.
    // We bound the engine within this documented window to catch a wrong-M-value /
    // wrong-half-time error that tests 1-8 cannot.
    func testGolden10_gf100_zhl16c_airNDL_externalBand() async {
        // (depth, lowerInclusive, upperInclusive) — band brackets the published GF100/100
        // ZH-L16C air NDL, widened upward by the engine's remaining as-built deviation
        // (+0.3 m hysteresis). An NDL outside this band signals a coefficient/algebra error.
        // 18 m hi=68 은 ZH-L16A 회귀(엔진 71분)를 명시적으로 배제한다.
        let band: [(depth: Double, lo: Int, hi: Int)] = [
            (18.0, 55, 68),   // published C ~59-60; engine C+hys ~63 (A+hys 71 → FAIL)
            (21.0, 38, 50),   // published ~40; engine ~43 (지배 구획 4, A/C 동일)
            (24.0, 26, 35),   // published ~29; engine ~30
            (30.0, 14, 22),   // published ~18; engine ~17
            (40.0,  6, 12),   // published ~8;  engine ~7
        ]
        for ref in band {
            let engine = DecoEngine()
            let r = await driveEngineSquare(engine, depth: ref.depth, minutes: 1,
                                            start: freshSurfaceTissues(),
                                            gfLow: 1.0, gfHigh: 1.0)
            XCTAssertGreaterThanOrEqual(r.ndlMinutes, ref.lo,
                "engine GF100/100 NDL \(r.ndlMinutes) min at \(Int(ref.depth)) m below published ZH-L16C band lower bound \(ref.lo) — possible wrong M-value (too aggressive).")
            XCTAssertLessThanOrEqual(r.ndlMinutes, ref.hi,
                "engine GF100/100 NDL \(r.ndlMinutes) min at \(Int(ref.depth)) m above published ZH-L16C band upper bound \(ref.hi) — possible wrong M-value (too liberal/unsafe).")
        }
    }

    // MARK: - 11. COMPARTMENT-1 HYBRID — 표준 두 변형(1·1b) 대비 보수성 증명
    //
    // v1.2 (2026-06 audit P1-구획1): 엔진 구획 1은 표준 ZH-L16C의 어느 변형도 아닌 하이브리드다:
    //   half-time 4.0분(변형 1) + a/b 1.1696/0.5578(변형 1b의 계수). 표준 출판값:
    //     변형 1  : t½ 4.0,  a 1.2599, b 0.5050
    //     변형 1b : t½ 5.0,  a 1.1696, b 0.5578
    //   (Bühlmann «Tauchmedizin» 4. Aufl.; Subsurface deco.c는 1b 채택)
    // 이 테스트는 "하이브리드가 두 표준 변형 각각보다 같거나 보수적(NDL이 길지 않음)"임을
    //   해석해로 증명해, 자체 계수 복제 테스트(1–8)가 못 잡는 구획-1 비표준성을 명시적
    //   불변식으로 고정한다. 직관: 변형 1 대비 같은 속도·낮은 M(허용 과포화 작음) → 더 일찍
    //   한계 도달; 변형 1b 대비 같은 M·빠른 on-gassing(4.0<5.0) → 더 일찍 한계 도달.
    // 구획 1이 NDL을 지배하는 영역(깊고 짧은 다이브)에서 전체-테이블 NDL로 비교한다 —
    //   다른 구획(2–16)은 세 구성 모두 동일하므로 차이는 전적으로 구획 1에서 온다.
    func testGolden11_compartment1Hybrid_conservativeVsBothStandardVariants() {
        // 변형별 구획-1 파라미터 (halfTime, a, b)
        let hybrid   = (ht: 4.0, a: 1.1696, b: 0.5578)   // 엔진 현재 구성
        let variant1 = (ht: 4.0, a: 1.2599, b: 0.5050)   // 표준 ZH-L16 변형 1
        let variant1b = (ht: 5.0, a: 1.1696, b: 0.5578)  // 표준 ZH-L16 변형 1b

        // 전체-테이블 NDL 계산 (구획 1만 교체) — referenceNDL_analytic과 동일 수식의 일반화
        func ndlWithCompartment1(_ c1: (ht: Double, a: Double, b: Double),
                                 depth: Double, gfHigh: Double) -> Double {
            let fN2 = 0.79
            let insp = inspiredPN2(depth: depth, fN2: fN2)
            let surfTissue = (1.01325 - Self.waterVaporBar) * 0.7808
            let ceilBarThreshold = 1.0 + Self.ndlCeilThresholdMeters / 10.0
            var minMinutes = Double.infinity
            for i in 0..<16 {
                let ht = i == 0 ? c1.ht : Self.halfTimes[i]
                let a  = i == 0 ? c1.a  : Self.aCoef[i]
                let b  = i == 0 ? c1.b  : Self.bCoef[i]
                let denom = (gfHigh / b) + (1.0 - gfHigh)
                guard denom > 0 else { continue }
                let pCrit = ceilBarThreshold * denom + a * gfHigh
                guard insp > pCrit, surfTissue < pCrit else { continue }
                let ratio = (pCrit - insp) / (surfTissue - insp)
                guard ratio > 0, ratio < 1 else { continue }
                let t = -log(ratio) / (Self.ln2 / ht)
                if t < minMinutes { minMinutes = t }
            }
            return minMinutes
        }

        // 깊은 수심(구획 1 지배 영역) + 중간 수심, GF100/100과 출하 기본 GF80 모두.
        for depth in [30.0, 40.0, 45.0, 50.0] {
            for gfHigh in [1.0, 0.80] {
                let tHybrid = ndlWithCompartment1(hybrid, depth: depth, gfHigh: gfHigh)
                let tV1     = ndlWithCompartment1(variant1, depth: depth, gfHigh: gfHigh)
                let tV1b    = ndlWithCompartment1(variant1b, depth: depth, gfHigh: gfHigh)
                XCTAssertLessThanOrEqual(tHybrid, tV1 + 1e-9,
                    "UNSAFE: hybrid compartment-1 NDL (\(tHybrid)) exceeds standard variant-1 (\(tV1)) at \(Int(depth)) m gfHigh \(gfHigh) — deviation is no longer conservative.")
                XCTAssertLessThanOrEqual(tHybrid, tV1b + 1e-9,
                    "UNSAFE: hybrid compartment-1 NDL (\(tHybrid)) exceeds standard variant-1b (\(tV1b)) at \(Int(depth)) m gfHigh \(gfHigh) — deviation is no longer conservative.")
            }
        }
    }

    // MARK: - 12. ALTITUDE pAtm — 보수 방향 + 혼합모델 해석해 일치 (v1.2 2026-06 altitude)
    //
    // ITEM altitude (b): DecoEngine 에 pAtm(표면 기압) 파라미터 추가. *혼합 모델* 설계 —
    //   조직 로딩(on-gassing)은 해수면 기준(ambient = 1.0 + d/10)으로 고정(보수: 부하 과소평가 차단),
    //   천장/표면 기준만 pAtm 으로 환산( (ceilBar - pAtm)*10, floor = pAtm ). 두 결합으로 pAtm 을 낮추면
    //   임계값(ceilBar > pAtm + 0.03)이 단조 하강 ⇒ NDL 단조 비증가(보수). 본 테스트:
    //   (1) 방향 고정: pAtm 0.80(≈산정호수) NDL <= 기본(미지정=1.0=해수면) NDL,
    //   (2) 정합: 엔진 pAtm-NDL == 동일 혼합모델 독립 해석해(±1분).
    //   기본 경로(pAtm 미지정=1.0)의 회귀 0 은 테스트 1–11 이 보증한다(pAtm 안 넘기면 기존 수식과 동일).
    private func referenceNDL_mixedAltitude(postTickTissues tissues: [Double],
                                            depth: Double, gfHigh: Double,
                                            fN2: Double, pAtm: Double) -> Int {
        if depth < 1.0 { return Self.ndlUnlimited }
        func ceilMeters(_ t: [Double]) -> Double {
            var req = pAtm   // floor = pAtm (엔진 computeCeilingBar 와 동일)
            for i in 0..<16 {
                let denom = (gfHigh / Self.bCoef[i]) + (1.0 - gfHigh)
                if denom <= 0 { continue }
                let pAllow = (t[i] - Self.aCoef[i] * gfHigh) / denom
                req = max(req, pAllow)
            }
            return max(0.0, (req - pAtm) * 10.0)
        }
        if ceilMeters(tissues) > Self.ndlCeilThresholdMeters { return 0 }
        var sim = tissues
        for minute in 1...200 {
            sim = loadOnce(sim, depth: depth, dtMinutes: 1.0, fN2: fN2)  // 로딩은 해수면 기준(엔진과 동일)
            if ceilMeters(sim) > Self.ndlCeilThresholdMeters { return minute }
        }
        return Self.ndlUnlimited
    }

    func testGolden12_altitudePAtm_conservativeDirection_andMixedModelReference() async {
        let gfLow = 0.40, gfHigh = 0.80
        let altPAtm = 0.80
        for depth in [18.0, 24.0, 30.0, 40.0] {
            // 해수면 기본 경로(pAtm 미지정 = 1.0).
            let seaEngine = DecoEngine()
            let sea = await driveEngineSquare(seaEngine, depth: depth, minutes: 1,
                                              start: freshSurfaceTissues(),
                                              gfLow: gfLow, gfHigh: gfHigh)
            // 고도 경로 pAtm = 0.80 bar (한 틱 = 1분, 기준의 loadOnce 와 동일 상태).
            let altEngine = DecoEngine()
            let alt = await altEngine.tick(depthMeters: depth, dtSeconds: 60,
                                           tissuesPN2: freshSurfaceTissues(), maxDepth: depth,
                                           gfLow: gfLow, gfHigh: gfHigh,
                                           fN2: Self.breathingFN2, pAtm: altPAtm)

            // (1) 보수 방향: 고도 NDL <= 해수면 NDL.
            XCTAssertLessThanOrEqual(alt.ndlMinutes, sea.ndlMinutes,
                "altitude pAtm=\(altPAtm) NDL (\(alt.ndlMinutes)) must be <= sea-level NDL (\(sea.ndlMinutes)) at \(Int(depth)) m — altitude must never lengthen NDL")

            // (2) 혼합모델 독립 해석해 일치.
            var ref = freshSurfaceTissues()
            ref = loadOnce(ref, depth: depth, dtMinutes: 1.0, fN2: Self.breathingFN2)
            let refAlt = referenceNDL_mixedAltitude(postTickTissues: ref, depth: depth,
                                                    gfHigh: gfHigh, fN2: Self.breathingFN2, pAtm: altPAtm)
            if refAlt == Self.ndlUnlimited {
                XCTAssertEqual(alt.ndlMinutes, Self.ndlUnlimited,
                    "engine altitude NDL should be unlimited like reference at \(Int(depth)) m")
            } else {
                XCTAssertLessThanOrEqual(abs(alt.ndlMinutes - refAlt), Self.ndlToleranceMinutes,
                    "engine altitude NDL (\(alt.ndlMinutes)) vs mixed-model reference (\(refAlt)) at \(Int(depth)) m pAtm=\(altPAtm), tol ±\(Self.ndlToleranceMinutes)")
            }
        }
    }
}
