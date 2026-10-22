//
//  LimitBandSourceTests.swift
//  watch Watch AppTests
//
//  한계 대역(5.4~6.6 m)의 수심과 상승속도 — 인수 기준 A1~A5의 재생 스윕.
//   · 실제 DepthFilter + processDepthTick의 EMA·스파이크 단계(ReplayDepthStage) + 실제 DiveCoreEngine·AlarmEngine을 지난다.
//   · 대조(control) = 같은 다이브에서 HK를 아예 빼고 CoreMotion만 준 경로(HK가 없는 157 경로의 상승속도).
//   · 규칙: 대역에서 살아 있는(수심이 있고 고정되지 않은) CM 값이 곧 수심이다. 상승속도의 원천은 수락한 수심을 준 출처가 정한다.
//  표의 수는 이 파일이 센 값이다 — 단언은 그 수를 고정한다(명시한 횟수).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class LimitBandSourceTests: XCTestCase {

    // MARK: - 시나리오 도구

    // (CM 위상, HK 위상 비율, 엔진 위상) — 기기에서 배달은 1 Hz 틱 격자와 맞지 않는다.
    static let phases: [(Double, Double, Double)] = [(0, 0, 0), (0.3, 0.37, 0.55), (0.6, 0.71, 0.2), (0.85, 0.13, 0.8)]

    struct HKStream {
        var cadence: Double
        var lag: Double
        var offset: Double
        var phase: Double          // 비율(0..<1)
    }

    struct Stream {
        var cmPhase = 0.0
        var enginePhase = 0.0
        var hk: HKStream? = nil
        // 빠진 CM 측정(정수 초 인덱스, CM 위상 기준) — 보고 자체가 없다.
        var drops: Set<Int> = []
        // 수심 없는 보고(.sensorDepthError)로 바뀌는 CM 초.
        var nilSeconds: Set<Int> = []
        // 값을 이 간격으로 반올림해 같은 값이 반복되게 한다(0이면 반올림 없음 — 한계에 고정된 CM 재현).
        var cmQuantum = 0.0
        var cmLimit = 6.6
        var mapping: ReplayCMStateMapping = .limitStates
        var hz = 10.0
        // HK 배달이 이 시각 뒤로 끊긴다(nil이면 끊기지 않는다) — HK가 한참 침묵한 뒤 CoreMotion이 돌아오는 시나리오.
        var hkStopsAt: Double? = nil
    }

    struct Stats {
        var activations: [AlarmLevel: [Int]] = [:]
        var ascentLevelBySecond: [Int: AlarmLevel] = [:]
        var ascentRateMpmBySecond: [Int: Double] = [:]
        var unknownSeconds = 0
        var ascentUnknownSeconds: Set<Int> = []
        var calcDepthBySecond: [Int: Double] = [:]
        var readingBySecond: [Int: SparseAscentRate.Reading] = [:]
        func count(_ level: AlarmLevel, in range: ClosedRange<Int>? = nil) -> Int {
            (activations[level] ?? []).filter { range?.contains($0) ?? true }.count
        }
        func first(_ level: AlarmLevel) -> Int? { activations[level]?.min() }
        func maxAbsRate(in range: ClosedRange<Int>) -> Double {
            ascentRateMpmBySecond.filter { range.contains($0.key) }.map { abs($0.value) }.max() ?? 0
        }
    }

    struct Rng {
        var seed: UInt64
        mutating func unit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0xFFFF) / 65535.0 - 0.5
        }
    }

    // 한 번의 재생. truth(t): 실제 수심(m).
    static func simulate(seconds: Int, stream s: Stream, truth: @escaping (Double) -> Double) -> Stats {
        var rng = Rng(seed: 12345)
        let cmStep = Int((s.cmPhase * 20).rounded())
        let hkStep = s.hk.map { Int(($0.phase * $0.cadence * 20).rounded()) } ?? 0
        let hkEvery = s.hk.map { Int(($0.cadence * 20).rounded()) } ?? 1
        let r = EngineAscentReplay.run(seconds: seconds, feed: .measured, interpolationHz: s.hz, enginePhase: s.enginePhase) { model, t in
            let step = Int((t * 20).rounded())
            if step >= cmStep, (step - cmStep) % 20 == 0 {
                let sec = (step - cmStep) / 20
                if !s.drops.contains(sec) {
                    let d = truth(t)
                    if d <= 0 {
                        model.cm(depth: nil, state: .notSubmerged, at: t)
                    } else if s.nilSeconds.contains(sec) || d > s.cmLimit {
                        model.cm(depth: nil, state: .sensorDepthError, at: t)
                    } else {
                        var v = max(0.05, d + rng.unit() * 0.02)
                        if s.cmQuantum > 0 { v = (v / s.cmQuantum).rounded() * s.cmQuantum }
                        model.cm(depth: v, state: s.mapping.state(forDepth: v), at: t)
                    }
                }
            }
            if let hk = s.hk, step >= hkStep, (step - hkStep) % hkEvery == 0, s.hkStopsAt.map({ t <= $0 }) ?? true {
                let m = t - hk.lag
                let d = m >= 0 ? truth(m) : 0
                if d >= 4.0 { model.hk(depth: d + hk.offset, measuredAt: m, at: t) }
            }
        }
        var out = Stats()
        out.activations = r.activations
        out.ascentLevelBySecond = r.ascentLevelBySecond
        out.ascentRateMpmBySecond = r.ascentRateMpmBySecond
        out.unknownSeconds = r.ascentUnknownBySecond.values.filter { $0 }.count
        out.ascentUnknownSeconds = Set(r.ascentUnknownBySecond.filter { $0.value }.map(\.key))
        out.calcDepthBySecond = r.calcDepthBySecond
        out.readingBySecond = r.readingBySecond
        return out
    }

    // 수면에서 내려와(0.7 m/s) 깊이에 머물다 rate(m/min)로 올라오는 다이브. 반환: 진실 함수, 상승이 시작되는 시각, 끝나는 시각.
    static func runaway(from depth: Double, hold: Double, rate: Double) -> (truth: (Double) -> Double, boltAt: Double, endAt: Double) {
        let tb = depth / 0.7
        let bolt = tb + hold
        let end = bolt + depth / (rate / 60)
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            if t <= bolt { return depth }
            return max(0, depth - (t - bolt) * rate / 60)
        }
        return (truth, bolt, end)
    }

    // 진실이 처음 depth 이하로 올라온 시각(상승 구간에서).
    static func timeAscending(through depth: Double, truth: (Double) -> Double, after: Double, until: Double) -> Double? {
        var t = after
        while t <= until {
            if truth(t) <= depth { return t }
            t += 0.05
        }
        return nil
    }

    // MARK: - A2: 급상승 — 6.6 m보다 얕은 동안 첫 치명이 대조보다 3 s 넘게 늦지 않고, 서 있는 치명이 대조보다 자주 내려가지 않는다

    struct RunawayResult {
        var firstCritical: Int?
        var criticalDrops = 0      // 경보가 선 뒤 내려간(그 레벨 이상 → 미만) 횟수
        var criticalGapTicks = 0   // 첫 경보 뒤 상승이 이어지는 동안 그 레벨에 못 미친 틱 수
        var depthAtFirstCritical: Double?
    }

    // level: 세는 경보 레벨(그 레벨 이상이면 선 것) — 치명 급상승은 .critical, 13.5 m/min 같은 경고 대역은 .warning.
    static func evaluateRunaway(_ st: Stats, truth: (Double) -> Double, boltTick: Int, enginePhase: Double, endAt: Double,
                                level target: AlarmLevel = .critical) -> RunawayResult {
        var res = RunawayResult()
        let lastTick = Int(endAt - 1)
        var seen = false
        var wasUp = false
        for tick in max(1, boltTick - 1)...lastTick {
            let clock = Double(tick) + enginePhase
            let up = (st.ascentLevelBySecond[tick] ?? .info) >= target
            if up, res.firstCritical == nil, tick >= boltTick {
                res.firstCritical = tick
                res.depthAtFirstCritical = truth(clock)
            }
            if up { seen = true }
            guard seen, truth(clock) > 1.5 else { wasUp = up; continue }
            if !up { res.criticalGapTicks += 1; if wasUp { res.criticalDrops += 1 } }
            wasUp = up
        }
        return res
    }

    struct A2Row {
        var label: String
        var newFirst: Int?
        var controlFirst: Int?
        var shallowControl: Bool
        var newDrops: Int
        var controlDrops: Int
        var newGap: Int
        var controlGap: Int
        var idealFirst: Int?
        var dropCount: Int
        // 이상(CM이 모든 수심에서 수심을 주는 가상 센서)의 내려감·빈 틱 — 서 있는 경보가 먼저 선 경로는 같은 결손에서 대조보다 더 노출되므로 이쪽과 견준다.
        var idealDrops = 0
        var idealGap = 0
    }

    // hkPhaseFractions: 주면 HK 위상을 그 비율들로 훑는다(없으면 phases의 HK 위상 하나). level: 세는 경보 레벨.
    static func a2(starts: [Double], rates: [Double], dropCounts: [Int], dropOffsets: [Int], hkCadences: [Double], lags: [Double],
                   offsets: [Double], phaseIndices: [Int], hkPhaseFractions: [Double]? = nil, level: AlarmLevel = .critical,
                   cmQuantum: Double = 0, hz: Double = 10) -> [A2Row] {
        var rows: [A2Row] = []
        for start in starts { for rate in rates {
            let dive = runaway(from: start, hold: 25, rate: rate)
            let seconds = Int(dive.endAt) + 2
            for phaseIndex in phaseIndices {
                let phase = phases[phaseIndex]
                // 첫 얕은 CM 초: 상승 중 진실이 처음 6.6 m 이하(시작이 6.6 이하면 상승 시작) 이후의 CM 초 인덱스.
                let enterShallow = timeAscending(through: 6.6, truth: dive.truth, after: dive.boltAt, until: dive.endAt) ?? dive.boltAt
                let firstShallowIndex = Int(((enterShallow - phase.0)).rounded(.up))
                for dropCount in dropCounts {
                    for offset in (dropCount == 0 ? [0] : dropOffsets) {
                        let drops = Set((0..<dropCount).map { firstShallowIndex + offset + $0 })
                        var base = Stream()
                        base.cmPhase = phase.0
                        base.enginePhase = phase.2
                        base.drops = drops
                        base.cmQuantum = cmQuantum
                        base.hz = hz
                        let boltTick = Int((dive.boltAt - phase.2).rounded(.up))
                        let control = simulate(seconds: seconds, stream: base, truth: dive.truth)
                        let c = evaluateRunaway(control, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt, level: level)
                        // 이상(ideal): CM이 모든 수심에서 수심을 주는 가상의 센서 — 6.6 m 아래의 급상승도 CM으로 본다.
                        var idealStream = base
                        idealStream.cmLimit = 99
                        let idealStats = simulate(seconds: seconds, stream: idealStream, truth: dive.truth)
                        let ideal = evaluateRunaway(idealStats, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt, level: level)
                        for cadence in hkCadences { for hkFraction in (hkPhaseFractions ?? [phase.1]) { for lag in lags { for off in offsets {
                            var s = base
                            s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: hkFraction)
                            let st = simulate(seconds: seconds, stream: s, truth: dive.truth)
                            let n = evaluateRunaway(st, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt, level: level)
                            let label = "시작 \(start) m · \(rate) m/min · 빠짐 \(dropCount)@+\(offset) · HK \(cadence) s 위상 \(hkFraction) 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)"
                            rows.append(A2Row(label: label, newFirst: n.firstCritical, controlFirst: c.firstCritical,
                                              shallowControl: (c.depthAtFirstCritical ?? 99) < 6.6,
                                              newDrops: n.criticalDrops, controlDrops: c.criticalDrops,
                                              newGap: n.criticalGapTicks, controlGap: c.criticalGapTicks,
                                              idealFirst: ideal.firstCritical, dropCount: dropCount,
                                              idealDrops: ideal.criticalDrops, idealGap: ideal.criticalGapTicks))
                        } } } }
                    }
                }
            }
        } }
        return rows
    }

    struct A2Summary {
        var runs = 0, compared = 0, late = 0, dropsWorse = 0, gapWorse = 0, noNew = 0, worstLate = Int.min, worstLateVsIdeal = Int.min, lateVsIdeal = 0
        var dropsWorseThanIdeal = 0, gapWorseThanIdeal = 0, noNewWhereControlRaised = 0
        var idealRows: [String] = [], lateWorstRows: [(Int, String)] = []
        var lateRows: [String] = [], dropRows: [String] = [], noNewRows: [String] = []
    }

    static func summarize(_ rows: [A2Row]) -> A2Summary {
        var out = A2Summary()
        out.runs = rows.count
        for row in rows {
            guard let n = row.newFirst else {
                out.noNew += 1; out.noNewRows.append(row.label)
                if row.controlFirst != nil { out.noNewWhereControlRaised += 1 }
                continue
            }
            if let i = row.idealFirst {
                out.worstLateVsIdeal = max(out.worstLateVsIdeal, n - i)
                if n - i > 3 { out.lateVsIdeal += 1 }
            }
            if let c = row.controlFirst, row.shallowControl {
                out.compared += 1
                out.worstLate = max(out.worstLate, n - c)
                if n - c > 3 { out.late += 1; out.lateRows.append("\(row.label): \(n - c)") }
                out.lateWorstRows.append((n - c, row.label))
            }
            if row.newDrops > row.controlDrops { out.dropsWorse += 1; out.dropRows.append("\(row.label): \(row.newDrops) > \(row.controlDrops)") }
            if row.newGap > row.controlGap { out.gapWorse += 1 }
            if row.newDrops > row.idealDrops { out.dropsWorseThanIdeal += 1; out.idealRows.append("\(row.label): \(row.newDrops) > \(row.idealDrops)") }
            if row.newGap > row.idealGap { out.gapWorseThanIdeal += 1 }
        }
        return out
    }

    static let a2Starts: [Double] = [30, 12, 8, 7, 6.6, 6.3, 6.0, 5.4, 5.0, 4.5, 4]

    // CM이 끊김 없이 흐르는 급상승(수면에서 0.7 m/s로 내려가 25 s 머문 뒤): 6.6 m보다 얕은 동안 첫 치명은 대조보다 3 s 넘게 늦지 않고, 서 있던 치명은 내려가지 않는다.
    // 한계에서 천천히 다가가 머문 뒤의 급상승(A2d)과 같은 값이 되풀이되는 CM(A2e)은 이 격자 밖이고 알려진 꼬리가 따로 고정돼 있다.
    func testA2RunawaysFromADescentWithoutDroppedCoreMotionSamplesAreNeverMoreThanThreeSecondsLaterThanTheControl() async {
        let rows = Self.a2(starts: Self.a2Starts, rates: [18, 24, 30], dropCounts: [0], dropOffsets: [0],
                           hkCadences: [2, 5], lags: [0, 2], offsets: [0, 0.3], phaseIndices: [0, 1])
        let sum = Self.summarize(rows)
        print("SWEEP A2a runs=\(sum.runs) compared=\(sum.compared) worstLate=\(sum.worstLate) late>3=\(sum.late) dropsWorse=\(sum.dropsWorse) noNew=\(sum.noNew) worstLateVsIdeal=\(sum.worstLateVsIdeal) lateVsIdeal>3=\(sum.lateVsIdeal)")
        XCTAssertEqual(sum.runs, 11 * 3 * 2 * 2 * 2 * 2)
        XCTAssertEqual(sum.late, 0, "대조보다 3 s 넘게 늦은 치명: \(sum.lateRows.prefix(3))")
        XCTAssertEqual(sum.dropsWorse, 0, "대조보다 자주 내려간 치명: \(sum.dropRows.prefix(3))")
        XCTAssertEqual(sum.noNew, 0)
        XCTAssertEqual(sum.compared, 528)
        XCTAssertLessThanOrEqual(sum.worstLate, 3)
    }

    // CM 측정이 1~2개 빠진 급상승(빠짐이 6.6 m 통과 직후에 겹치는 4가지 위치). 남은 꼬리를 명시한 횟수로 고정한다.
    func testA2RunawaysWithDroppedCoreMotionSamplesKeepTheirKnownTail() async {
        let rows = Self.a2(starts: Self.a2Starts, rates: [18, 24, 30], dropCounts: [1, 2], dropOffsets: [0, 1, 2, 3],
                           hkCadences: [2, 5], lags: [0, 2], offsets: [0, 0.3], phaseIndices: [0, 1])
        let sum = Self.summarize(rows)
        for l in sum.noNewRows.prefix(3) { print("SWEEP A2b noNew \(l)") }
        for l in sum.dropRows.prefix(3) { print("SWEEP A2b dropRow \(l)") }
        print("SWEEP A2b runs=\(sum.runs) compared=\(sum.compared) worstLate=\(sum.worstLate) late>3=\(sum.late) dropsWorse=\(sum.dropsWorse) noNew=\(sum.noNew) worstLateVsIdeal=\(sum.worstLateVsIdeal) lateVsIdeal>3=\(sum.lateVsIdeal)")
        XCTAssertEqual(sum.runs, 11 * 3 * 8 * 2 * 2 * 2 * 2)
        XCTAssertEqual(sum.compared, 4224)
        XCTAssertEqual(sum.late, 136, "3 s 넘게 늦은 첫 치명의 수가 바뀌었다 — 꼬리가 줄었거나 늘었다")
        XCTAssertEqual(sum.dropsWorse, 2, "대조보다 자주 내려간 치명의 수가 바뀌었다")
        XCTAssertEqual(sum.noNew, 0, "치명이 서지 않은 급상승이 생겼다")
        XCTAssertEqual(sum.worstLate, 4, "가장 늦은 첫 치명의 지연(대조 대비)이 바뀌었다")
    }

    // 서 있는 경고·치명은 HK 배달 주기가 길어도 6.6 m 전환에서 내려가지 않는다. 전환 구간의 마지막 틱까지 새 HK 측정이 5 s 넘게 안 오면
    // 속도는 '모름'이고, 틱 차분으로 돌아오는 첫 틱이 그 0을 경보에 넘기면 서 있는 경보가 내려가 쿨다운(경고·주의 8 s, 치명 5 s)이 끝나기 전에
    // 다시 서지 못한다 — 대조(CM만)는 6.6 m 아래부터 끊김 없이 선다. HK 주기 6~20 s(기기에서 본 유일한 주기는 20 s)와 HK 위상 6개를 훑는다.
    func testA2StandingAlarmsAreNotWithdrawnAtTheHandoffAtLongHealthKitCadences() async {
        let fractions = [0.0, 1.0 / 6, 2.0 / 6, 3.0 / 6, 4.0 / 6, 5.0 / 6]
        let critical = Self.summarize(Self.a2(starts: [30, 12], rates: [18, 30], dropCounts: [0], dropOffsets: [0],
                                              hkCadences: [6, 8, 12, 20], lags: [0, 1, 2], offsets: [0], phaseIndices: [0, 1, 2, 3],
                                              hkPhaseFractions: fractions, level: .critical))
        let warning = Self.summarize(Self.a2(starts: [30, 12], rates: [13.5], dropCounts: [0], dropOffsets: [0],
                                             hkCadences: [6, 8, 12, 20], lags: [0, 1, 2], offsets: [0], phaseIndices: [0, 1, 2, 3],
                                             hkPhaseFractions: fractions, level: .warning))
        print("SWEEP A2c critical runs=\(critical.runs) dropsWorse=\(critical.dropsWorse) gapWorse=\(critical.gapWorse) noNew=\(critical.noNew) late>3=\(critical.late) worstLate=\(critical.worstLate)")
        print("SWEEP A2c warning runs=\(warning.runs) dropsWorse=\(warning.dropsWorse) gapWorse=\(warning.gapWorse) noNew=\(warning.noNew) late>3=\(warning.late) worstLate=\(warning.worstLate)")
        for l in critical.dropRows.prefix(3) { print("SWEEP A2c critical dropRow \(l)") }
        for l in warning.dropRows.prefix(3) { print("SWEEP A2c warning dropRow \(l)") }
        XCTAssertEqual(critical.runs, 2 * 2 * 4 * 4 * 6 * 3)
        XCTAssertEqual(warning.runs, 2 * 1 * 4 * 4 * 6 * 3)
        XCTAssertEqual(critical.dropsWorse, 0, "서 있던 치명이 대조보다 자주 내려갔다 — \(critical.dropRows.prefix(3))")
        XCTAssertEqual(critical.gapWorse, 0, "치명이 서 있다가 비는 틱이 대조보다 많다")
        XCTAssertEqual(warning.dropsWorse, 0, "서 있던 경고가 대조보다 자주 내려갔다 — \(warning.dropRows.prefix(3))")
        XCTAssertEqual(warning.gapWorse, 0, "경고가 서 있다가 비는 틱이 대조보다 많다")
        XCTAssertEqual(critical.noNew, 0)
        XCTAssertEqual(warning.noNew, 0)
    }

    // MARK: - A2d: 한계에서 머물다 뛰어오르는 급상승 (알려진 꼬리)

    // 6 m까지 0.7 m/s로 내려가 approachRate로 hover까지 천천히 다가가 hold초 머문 뒤 rate(m/min)로 올라오는 다이브.
    static func runawayFromAHover(approachRate: Double, hover: Double, hold: Double, rate: Double) -> (truth: (Double) -> Double, boltAt: Double, endAt: Double) {
        let tb = 6.0 / 0.7
        let tc = tb + (hover - 6.0) / approachRate
        let bolt = tc + hold
        let end = bolt + hover / (rate / 60)
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            if t <= tc { return 6.0 + (t - tb) * approachRate }
            if t <= bolt { return hover }
            return max(0, hover - (t - bolt) * rate / 60)
        }
        return (truth, bolt, end)
    }

    // alternate = true: 정지 동안 CM이 홀수 초마다 수심 없는 보고를 하고, 뛰어오른 뒤 nilEnds초까지 이어진다(A4의 전제).
    // alternate = false: hover가 6.6 m보다 깊어 CM이 수심을 주지 않는다(HK가 수심) — 다가갈 때의 CM 값은 6.6 m까지만 있다.
    // 대조 = 같은 CM 스트림(같은 수심 없는 보고)에 HK만 없는 경로. 6.6 m 위의 첫 치명이 대조보다 얼마나 늦는가를 센다.
    static func a2d(hovers: [Double], rates: [Double], alternate: Bool, nilEnds: [Int], hkCadences: [Double], lags: [Double],
                    offsets: [Double], phaseIndices: [Int], approachRate: Double = 0.1) -> [A2Row] {
        var rows: [A2Row] = []
        for hover in hovers { for rate in rates {
            let dive = runawayFromAHover(approachRate: approachRate, hover: hover, hold: 40, rate: rate)
            let seconds = Int(dive.endAt) + 2
            for phaseIndex in phaseIndices {
                let phase = phases[phaseIndex]
                let boltTick = Int((dive.boltAt - phase.2).rounded(.up))
                for nilEnd in (alternate ? nilEnds : [0]) {
                    var base = Stream()
                    base.cmPhase = phase.0; base.enginePhase = phase.2
                    if alternate {
                        let first = Int(6.0 / 0.7) + 2
                        let last = Int(dive.boltAt - phase.0) + nilEnd
                        base.nilSeconds = Set((first...last).filter { $0 % 2 == 1 })
                    }
                    let control = simulate(seconds: seconds, stream: base, truth: dive.truth)
                    let c = evaluateRunaway(control, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt)
                    for cadence in hkCadences { for lag in lags { for off in offsets {
                        var s = base
                        s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: phase.1)
                        let st = simulate(seconds: seconds, stream: s, truth: dive.truth)
                        let n = evaluateRunaway(st, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt)
                        let label = "정지 \(hover) m · \(rate) m/min · 수심 없음 종료 +\(nilEnd) · HK \(cadence) s 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)"
                        rows.append(A2Row(label: label, newFirst: n.firstCritical, controlFirst: c.firstCritical, shallowControl: true,
                                          newDrops: n.criticalDrops, controlDrops: c.criticalDrops,
                                          newGap: n.criticalGapTicks, controlGap: c.criticalGapTicks, idealFirst: nil, dropCount: 0))
                    } } }
                }
            }
        } }
        return rows
    }

    // 한계에서 머물다(또는 다가가다) 뛰어오르는 급상승의 첫 치명 — 대조(같은 CM 스트림, HK 없음)보다 3 s 넘게 늦은 런의 수.
    // 수심 없는 보고가 값과 번갈아 오는 정지(A4의 전제)에서는 전환 창이 HK가 수심이던 시간만큼만 열려 늦지 않는다.
    // 6.6 m보다 깊은 정지는 HK가 수심을 계속 쥐고 있다가 CM이 돌아오는 순간부터 전환 3 s + 첫 틱 reseed + 지속 2틱이 직렬이라 4 s 늦는 꼬리가 남는다 —
    // 설계가 정한 창(3 s)의 값이고, 줄이면(2 s) CM 결손 2개 위에서 서 있던 치명이 내려가는 런이 늘어 고정한다(알려진 꼬리).
    func testA2dRunawaysFromAHoverAtTheCoreMotionLimit() async {
        let alternating2 = Self.summarize(Self.a2d(hovers: [6.5], rates: [18, 24, 30], alternate: true, nilEnds: [0, 1, 2], hkCadences: [2],
                                                    lags: [0, 1, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3]))
        let alternating5 = Self.summarize(Self.a2d(hovers: [6.5], rates: [18, 24, 30], alternate: true, nilEnds: [0, 1, 2], hkCadences: [5],
                                                    lags: [0, 1, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3]))
        let beyond = Self.summarize(Self.a2d(hovers: [6.7, 7.0, 8.0], rates: [18, 24, 30], alternate: false, nilEnds: [0], hkCadences: [2, 5],
                                              lags: [0, 1, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3]))
        print("SWEEP A2d alternating2 runs=\(alternating2.runs) late>3=\(alternating2.late) worstLate=\(alternating2.worstLate) dropsWorse=\(alternating2.dropsWorse) noNew=\(alternating2.noNew)")
        print("SWEEP A2d alternating5 runs=\(alternating5.runs) late>3=\(alternating5.late) worstLate=\(alternating5.worstLate) dropsWorse=\(alternating5.dropsWorse) noNew=\(alternating5.noNew)")
        print("SWEEP A2d beyond runs=\(beyond.runs) late>3=\(beyond.late) worstLate=\(beyond.worstLate) dropsWorse=\(beyond.dropsWorse) noNew=\(beyond.noNew)")
        XCTAssertEqual(alternating2.runs, 3 * 4 * 3 * 3 * 2)
        XCTAssertEqual(alternating5.runs, 3 * 4 * 3 * 3 * 2)
        XCTAssertEqual(beyond.runs, 3 * 3 * 4 * 2 * 3 * 2)
        for (name, sum) in [("alternating2", alternating2), ("alternating5", alternating5), ("beyond", beyond)] {
            XCTAssertEqual(sum.noNew, 0, "\(name): 치명이 서지 않은 급상승이 있다")
            XCTAssertEqual(sum.dropsWorse, 0, "\(name): 서 있던 치명이 대조보다 자주 내려갔다")
            XCTAssertEqual(sum.compared, sum.runs, name)
        }
        XCTAssertEqual(alternating2.late, 0, "수심 없는 보고와 번갈아 오는 정지에서 3 s 넘게 늦은 첫 치명이 있다 — 전환 창이 HK가 수심이던 시간을 따르지 않는다")
        XCTAssertEqual(alternating5.late, 0)
        XCTAssertLessThanOrEqual(alternating2.worstLate, 3)
        XCTAssertLessThanOrEqual(alternating5.worstLate, 3)
        XCTAssertEqual(beyond.late, 36, "6.6 m보다 깊은 정지에서 4 s 늦는 첫 치명의 수가 바뀌었다 — 알려진 꼬리(전환 3 s + reseed + 지속 2틱)")
        XCTAssertEqual(beyond.worstLate, 4)
    }

    // 같은 값이 되풀이되는 CM(분해능이 거칠거나 값이 한계에 고정된 경우 — 기기에서 확인되지 않은 전제) 위의 6.0·6.3·6.5 m 정지에서 뛰어오르는 급상승.
    // 고정 판정이 서면 측정 5 s 안의 더 깊은 HK가 수심이고 속도의 원천이다(A5의 헤지). 급상승으로 CM 값이 바뀌면 고정이 풀려 전환 창이 열리고
    // 그 창 + 첫 틱 reseed + 지속 2틱이 직렬이라 첫 치명이 대조(CM만)보다 늦는다 — 값이 되풀이되지 않는 CM에서는 0이다. 알려진 꼬리를 고정한다.
    func testA2ePinnedStopsKeepTheirKnownTail() async {
        let pinned = Self.summarize(Self.a2(starts: [6.0, 6.3, 6.5], rates: [18, 24, 30], dropCounts: [0], dropOffsets: [0], hkCadences: [2, 5],
                                            lags: [0, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3], hkPhaseFractions: [0, 0.5],
                                            level: .critical, cmQuantum: 0.1))
        let unpinned = Self.summarize(Self.a2(starts: [6.0, 6.3, 6.5], rates: [18, 24, 30], dropCounts: [0], dropOffsets: [0], hkCadences: [2, 5],
                                              lags: [0, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3], hkPhaseFractions: [0, 0.5],
                                              level: .critical, cmQuantum: 0))
        print("SWEEP A2e pinned runs=\(pinned.runs) late>3=\(pinned.late) worstLate=\(pinned.worstLate) dropsWorse=\(pinned.dropsWorse) noNew=\(pinned.noNew)")
        print("SWEEP A2e unpinned runs=\(unpinned.runs) late>3=\(unpinned.late) worstLate=\(unpinned.worstLate) dropsWorse=\(unpinned.dropsWorse) noNew=\(unpinned.noNew)")
        XCTAssertEqual(pinned.runs, 3 * 3 * 4 * 2 * 2 * 2 * 2)
        XCTAssertEqual(unpinned.runs, pinned.runs)
        XCTAssertEqual(unpinned.late, 0, "값이 되풀이되지 않는 CM에서 정지 뒤 급상승의 첫 치명이 3 s 넘게 늦었다")
        XCTAssertEqual(unpinned.dropsWorse, 0)
        XCTAssertEqual(pinned.noNew, 0, "되풀이되는 CM 위의 급상승에 치명이 서지 않았다")
        XCTAssertEqual(pinned.late, 76, "고정된 CM 위의 급상승에서 3 s 넘게 늦은 첫 치명의 수가 바뀌었다 — 알려진 꼬리(오너 항목: 기기 확인 9 뒤 헤지를 정한다)")
        XCTAssertEqual(pinned.worstLate, 4)
        XCTAssertEqual(pinned.dropsWorse, 3)
    }

    // MARK: - A3: 정상 상승(6 / 7.5 / 9 m/min, 30 m에서 5 m의 3분 정지까지)은 대조가 내지 않는 경고·치명을 내지 않고, 6.6 m 전환에서 아무것도 내지 않는다

    // 수면에서 30 m까지 내려가 머물다 rate로 5 m까지 올라와 3분 정지하고 9 m/min으로 수면까지.
    static func correctAscent(rate: Double) -> (truth: (Double) -> Double, ascentStart: Double, stopStart: Double, stopEnd: Double, end: Double) {
        let tb = 30 / 0.7, bolt = tb + 20
        let stopStart = bolt + 25 / (rate / 60), stopEnd = stopStart + 180
        let end = stopEnd + 5 / (9.0 / 60)
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            if t <= bolt { return 30 }
            if t <= stopStart { return 30 - (t - bolt) * rate / 60 }
            if t <= stopEnd { return 5 }
            return max(0, 5 - (t - stopEnd) * 9 / 60)
        }
        return (truth, bolt, stopStart, stopEnd, end)
    }

    struct A3Row {
        var label: String
        var new: Stats
        var control: Stats
        var handoffRange: ClosedRange<Int>
    }

    static func a3(rates: [Double], cadences: [Double], lags: [Double], offsets: [Double], phaseIndices: [Int],
                   hkPhaseFractions: [Double]? = nil) -> [A3Row] {
        var rows: [A3Row] = []
        for rate in rates {
            let dive = correctAscent(rate: rate)
            let seconds = Int(dive.end) + 2
            for phaseIndex in phaseIndices {
                let phase = phases[phaseIndex]
                var base = Stream()
                base.cmPhase = phase.0; base.enginePhase = phase.2
                let handoffAt = timeAscending(through: 6.6, truth: dive.truth, after: dive.ascentStart, until: dive.stopStart) ?? dive.ascentStart
                let handoffTick = Int(handoffAt - phase.2)
                let control = simulate(seconds: seconds, stream: base, truth: dive.truth)
                for cadence in cadences { for hkFraction in (hkPhaseFractions ?? [phase.1]) { for lag in lags { for off in offsets {
                    var s = base
                    s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: hkFraction)
                    let st = simulate(seconds: seconds, stream: s, truth: dive.truth)
                    rows.append(A3Row(label: "\(rate) m/min · HK \(cadence) s 위상 \(hkFraction) 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)", new: st, control: control,
                                      handoffRange: (handoffTick - 2)...(handoffTick + 10)))
                } } } }
            }
        }
        return rows
    }

    func testA3CorrectAscentsRaiseNothingTheControlDoesNotAndNothingAtTheHandoff() async {
        let rows = Self.a3(rates: [6, 7.5, 9], cadences: [2, 3, 5, 8, 20], lags: [0, 2], offsets: [0, 0.3, -0.3], phaseIndices: [0, 1, 2, 3])
        var worse: [String] = [], atHandoff: [String] = []
        var newCaution = 0, controlCaution = 0, newWarn = 0, newCrit = 0
        for row in rows {
            for level in [AlarmLevel.warning, .critical] where row.new.count(level) > row.control.count(level) {
                worse.append("\(row.label): \(level) \(row.new.count(level)) > \(row.control.count(level))")
            }
            let n = row.new.count(.warning, in: row.handoffRange) + row.new.count(.critical, in: row.handoffRange)
            if n > 0 { atHandoff.append("\(row.label): 전환 \(row.handoffRange)에서 \(n)회") }
            newCaution += row.new.count(.caution); controlCaution += row.control.count(.caution)
            newWarn += row.new.count(.warning); newCrit += row.new.count(.critical)
        }
        print("SWEEP A3 runs=\(rows.count) worseThanControl=\(worse.count) alarmAtHandoff=\(atHandoff.count) newWarning=\(newWarn) newCritical=\(newCrit) cautionNew=\(newCaution) cautionControl=\(controlCaution)")
        for l in worse.prefix(4) { print("SWEEP A3 worse \(l)") }
        for l in atHandoff.prefix(4) { print("SWEEP A3 handoff \(l)") }
        XCTAssertEqual(rows.count, 360)
        XCTAssertEqual(worse.count, 0, "정상 상승이 대조에 없는 경고·치명을 냈다 — \(worse.prefix(3))")
        XCTAssertEqual(atHandoff.count, 0, "6.6 m 전환에서 경고·치명이 섰다 — \(atHandoff.prefix(3))")
    }

    // 정상 상승이 HK 주기 8~20 s에서 6.6 m 전환에 거짓 경고를 내지 않고, 전환에서 '--'가 길게 남지 않는다.
    // 낡은 HK로 넘어온 전환은 속도를 1 s만 모르고(staleHandoffSeconds) 틱 차분이 이어받는다 — 곧바로 읽으면(0 s) 이 격자에서 1728런 중 53런이
    // 대조에 없는 경고·치명을 낸다(필터가 마지막 HK 계단을 따라가는 동안의 차분). '--'는 전환 틱부터 10틱 안에서 센다(전환 전 HK 구간의 '--' 제외).
    func testA3CorrectAscentsAtLongHealthKitCadencesRaiseNothingAndTheDashDoesNotLinger() async {
        let rows = Self.a3(rates: [6, 7.5, 9], cadences: [8, 12, 20], lags: [0, 2], offsets: [0, 0.3, -0.3], phaseIndices: [0, 1, 2, 3],
                           hkPhaseFractions: (0..<8).map { Double($0) / 8 })
        var worse: [String] = [], atHandoff: [String] = []
        var dashRuns = 0, dashSeconds = 0, worstDash = 0
        for row in rows {
            for level in [AlarmLevel.warning, .critical] where row.new.count(level) > row.control.count(level) {
                worse.append("\(row.label): \(level) \(row.new.count(level)) > \(row.control.count(level))")
            }
            if row.new.count(.warning, in: row.handoffRange) + row.new.count(.critical, in: row.handoffRange) > 0 { atHandoff.append(row.label) }
            let handoffTick = row.handoffRange.lowerBound + 2
            let dash = row.new.ascentUnknownSeconds.filter { (handoffTick...(handoffTick + 10)).contains($0) }.count
            if dash > 0 { dashRuns += 1; dashSeconds += dash }
            worstDash = max(worstDash, dash)
        }
        print("SWEEP A3f runs=\(rows.count) worseThanControl=\(worse.count) alarmAtHandoff=\(atHandoff.count) dashRuns=\(dashRuns) dashSeconds=\(dashSeconds) worstDash=\(worstDash)")
        for l in worse.prefix(3) { print("SWEEP A3f worse \(l)") }
        XCTAssertEqual(rows.count, 3 * 3 * 2 * 3 * 4 * 8)
        XCTAssertEqual(worse.count, 0, "정상 상승이 대조에 없는 경고·치명을 냈다 — \(worse.prefix(3))")
        XCTAssertEqual(atHandoff.count, 0, "6.6 m 전환에서 경고·치명이 섰다 — \(atHandoff.prefix(3))")
        // 2406 → 3222(+816 s): 낡은 HK 전환의 모른 틱 바로 다음 틱도 '--'다(그 틱은 차분을 읽지 않는다 — 0을 내보내면 화면이 그린 수심의 변화로 자기 속도를 만든다).
        //   창 1 s + reseed 틱 1이라 최악은 4다(종전 3).
        XCTAssertEqual(dashSeconds, 3222, "전환 뒤 '--' 초의 수가 바뀌었다 — 낡은 HK 전환이 속도를 모르는 시간(창 1 s + reseed 틱)이 달라졌다")
        XCTAssertLessThanOrEqual(worstDash, 4)
    }

    // 6.6 m보다 깊은 곳에서 시작하는 급상승(시작 30·12·8 m)의 첫 치명이 대조(CM만)보다 3틱 이상 늦은 런의 수 — HK 주기 8·12·20 s.
    // 낡은 HK 전환이 3 s를 '--'로 비우면 이 수가 크다(590/1944). 1 s로 줄인 지금은 그 1/3이다.
    func testA2LatenessOfARunawayAtLongHealthKitCadences() async {
        let rows = Self.a2(starts: [30, 12, 8], rates: [18, 24, 30], dropCounts: [0], dropOffsets: [0], hkCadences: [8, 12, 20], lags: [0, 1, 2],
                           offsets: [0], phaseIndices: [0, 1, 2, 3], hkPhaseFractions: (0..<6).map { Double($0) / 6 }, level: .critical)
        var compared = 0, ge3 = 0, worst = Int.min, noNew = 0
        for row in rows {
            guard let n = row.newFirst else { noNew += 1; continue }
            if let c = row.controlFirst, row.shallowControl { compared += 1; worst = max(worst, n - c); if n - c >= 3 { ge3 += 1 } }
        }
        print("SWEEP A2f runs=\(rows.count) compared=\(compared) ge3=\(ge3) worst=\(worst) noNew=\(noNew)")
        XCTAssertEqual(rows.count, 3 * 3 * 4 * 3 * 3 * 6)
        XCTAssertEqual(noNew, 0)
        XCTAssertEqual(compared, rows.count)
        XCTAssertEqual(ge3, 185, "대조보다 3틱 이상 늦은 첫 치명의 수가 바뀌었다")
        XCTAssertLessThanOrEqual(worst, 3)
    }

    // MARK: - A1: 한계 대역 정지 — HK가 흘러도 대조(CM만)보다 상승 경보·ASC RATE 튐이 늘지 않는다

    enum Motion: CaseIterable { case still, wrist03, wrist06, surge }

    static func stop(at hover: Double, motion: Motion) -> (truth: (Double) -> Double, end: Double) {
        let tb = hover / 0.7
        let end = tb + 200
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            var d = hover
            switch motion {
            case .still: break
            case .wrist03, .wrist06:
                let r = motion == .wrist03 ? 0.3 : 0.6
                for start in [tb + 40, tb + 90, tb + 140] {
                    let u = t - start
                    if u >= 0 && u <= 2.0 { d -= r * (u < 0.5 ? u / 0.5 : (u < 1.5 ? 1.0 : (2.0 - u) / 0.5)) }
                }
            case .surge:
                d += 0.2 * sin(2 * Double.pi * (t - tb) / 5)
            }
            return d
        }
        return (truth, end)
    }

    // hover에서 정지하는 동안 period초마다 손목이 raise m 들렸다 내려온다(0.5 s 올림 · 0.5 s 유지 · 0.5 s 내림). 정지 30 s 뒤부터.
    // 주기를 CM 누락 주기(4·7 s)와 서로소로 두어, 한 다이브 안에서 손목이 누락·HK 배달의 모든 위치에 한 번씩 겹친다.
    static func stopWithRepeatedRaises(at hover: Double, raise: Double, period: Double = 9) -> (truth: (Double) -> Double, end: Double) {
        let tb = hover / 0.7
        let end = tb + 200
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            let u = t - tb - 30
            guard u >= 0 else { return hover }
            let phase = u.truncatingRemainder(dividingBy: period)
            let lift = phase < 0.5 ? phase / 0.5 : (phase < 1.0 ? 1.0 : (phase < 1.5 ? (1.5 - phase) / 0.5 : 0.0))
            return hover - raise * lift
        }
        return (truth, end)
    }

    func testA1StopsInsideTheBandWithHealthKitFlowingAddNoAscentAlarmAndNoRateExcursion() async {
        var runs = 0
        var worseAlarm: [String] = [], worseRate: [String] = []
        var newTotal = [AlarmLevel: Int](), controlTotal = [AlarmLevel: Int]()
        var maxNewRate = 0.0, maxControlRate = 0.0
        for hover in [5.5, 6.0, 6.5] { for motion in Motion.allCases { for quantum in [0.0, 0.1] {
            let dive = Self.stop(at: hover, motion: motion)
            let seconds = Int(dive.end)
            let from = Int(hover / 0.7) + 30
            for phaseIndex in [0, 1, 2] {
                let phase = Self.phases[phaseIndex]
                var base = Stream()
                base.cmPhase = phase.0; base.enginePhase = phase.2; base.cmQuantum = quantum
                let control = Self.simulate(seconds: seconds, stream: base, truth: dive.truth)
                for cadence in [2.0, 3.0, 5.0] { for lag in [0.0, 1.0, 2.0] { for off in [0.0, 0.3, -0.3] {
                    var s = base
                    s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: phase.1)
                    let st = Self.simulate(seconds: seconds, stream: s, truth: dive.truth)
                    runs += 1
                    let label = "정지 \(hover) m · \(motion) · 양자화 \(quantum) · HK \(cadence) s 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)"
                    for level in [AlarmLevel.caution, .warning, .critical] {
                        newTotal[level, default: 0] += st.count(level, in: from...seconds)
                        controlTotal[level, default: 0] += control.count(level, in: from...seconds)
                        if st.count(level, in: from...seconds) > control.count(level, in: from...seconds) {
                            worseAlarm.append("\(label): \(level) \(st.count(level, in: from...seconds)) > \(control.count(level, in: from...seconds))")
                        }
                    }
                    let nr = st.maxAbsRate(in: from...seconds), cr = control.maxAbsRate(in: from...seconds)
                    maxNewRate = max(maxNewRate, nr); maxControlRate = max(maxControlRate, cr)
                    if nr > cr + 0.5 { worseRate.append("\(label): ASC RATE \(nr) > \(cr)") }
                } } }
            }
        } } }
        print("SWEEP A1 runs=\(runs) worseAlarm=\(worseAlarm.count) worseRate=\(worseRate.count) newCaution=\(newTotal[.caution] ?? 0) newWarning=\(newTotal[.warning] ?? 0) newCritical=\(newTotal[.critical] ?? 0) controlCaution=\(controlTotal[.caution] ?? 0) controlWarning=\(controlTotal[.warning] ?? 0) controlCritical=\(controlTotal[.critical] ?? 0) maxRateNew=\(maxNewRate) maxRateControl=\(maxControlRate)")
        for l in worseAlarm.prefix(4) { print("SWEEP A1 alarm \(l)") }
        for l in worseRate.prefix(4) { print("SWEEP A1 rate \(l)") }
        XCTAssertEqual(runs, 1944)
        XCTAssertEqual(worseAlarm.count, 0, "HK가 흐르는 한계 대역 정지가 대조에 없는 상승 경보를 냈다")
        XCTAssertEqual(worseRate.count, 0, "HK가 흐르는 한계 대역 정지의 ASC RATE가 대조보다 튀었다")
        XCTAssertEqual(newTotal.values.reduce(0, +), 0, "정지한 다이버에게 상승 경보가 섰다")
    }

    // 5 m 안전정지 등 대역 아래(4.2~5.3 m)의 정지: CM 보고가 1~3 s 빠진 틈에 도착한 HK(CM보다 몇 십 cm 깊은 편차)가 수심이 되면
    // 다음 CM 값에서 그 계단이 되돌아가 상승으로 읽힌다(손목 한 번이 겹치면 치명). 살아 있는 CM(3 s 안)은 어느 수심에서나 수심이다.
    // 9 s마다 손목이 들리는 정지에서 CM 누락(4·7 s마다)·HK 배달·손목의 모든 겹침을 훑는다.
    func testA1bStopsBelowTheBandWithMissingCoreMotionReportsAddNoAscentAlarm() async {
        var runs = 0
        var worse: [String] = []
        var newTotal = [AlarmLevel: Int](), controlTotal = [AlarmLevel: Int]()
        var maxNewRate = 0.0, maxControlRate = 0.0
        for hover in [4.2, 5.0, 5.3] { for raise in [0.3, 0.45] { for dropEvery in [7, 4] {
            let dive = Self.stopWithRepeatedRaises(at: hover, raise: raise)
            let seconds = Int(dive.end)
            let from = Int(hover / 0.7) + 30
            let drops = Set(((from - 10)...seconds).filter { ($0 - from) % dropEvery == 0 })
            for phaseIndex in [0, 1, 2] {
                let phase = Self.phases[phaseIndex]
                var base = Stream()
                base.cmPhase = phase.0; base.enginePhase = phase.2; base.drops = drops
                let control = Self.simulate(seconds: seconds, stream: base, truth: dive.truth)
                for cadence in [2.0, 3.0] { for lag in [0.0, 0.5, 1.0] { for off in [0.0, 0.2, 0.3] {
                    var s = base
                    s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: phase.1)
                    let st = Self.simulate(seconds: seconds, stream: s, truth: dive.truth)
                    runs += 1
                    let label = "정지 \(hover) m · 손목 \(raise) m · CM \(dropEvery) s마다 빠짐 · HK \(cadence) s 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)"
                    for level in [AlarmLevel.caution, .warning, .critical] {
                        let n = st.count(level, in: from...seconds), c = control.count(level, in: from...seconds)
                        newTotal[level, default: 0] += n; controlTotal[level, default: 0] += c
                        if n > c { worse.append("\(label): \(level) \(n) > \(c)") }
                    }
                    maxNewRate = max(maxNewRate, st.maxAbsRate(in: from...seconds))
                    maxControlRate = max(maxControlRate, control.maxAbsRate(in: from...seconds))
                } } }
            }
        } } }
        print("SWEEP A1b runs=\(runs) worse=\(worse.count) newCaution=\(newTotal[.caution] ?? 0) newWarning=\(newTotal[.warning] ?? 0) newCritical=\(newTotal[.critical] ?? 0) controlCaution=\(controlTotal[.caution] ?? 0) controlWarning=\(controlTotal[.warning] ?? 0) controlCritical=\(controlTotal[.critical] ?? 0) maxRateNew=\(maxNewRate) maxRateControl=\(maxControlRate)")
        for l in worse.prefix(4) { print("SWEEP A1b worse \(l)") }
        XCTAssertEqual(runs, 3 * 2 * 2 * 3 * 2 * 3 * 3)
        XCTAssertEqual(worse.count, 0, "HK가 흐르는 대역 아래 정지가 CM 보고 누락 + 손목 한 번에 대조에 없는 상승 경보를 냈다 — \(worse.prefix(3))")
        for level in [AlarmLevel.caution, .warning, .critical] {
            XCTAssertLessThanOrEqual(newTotal[level] ?? 0, controlTotal[level] ?? 0, "\(level) 총합이 대조보다 많다")
        }
        XCTAssertLessThanOrEqual(maxNewRate, maxControlRate + 0.5, "ASC RATE 최대가 대조보다 튀었다")
    }

    // 5 m 정지에서 CM 보고 하나(#20, 20.0 s)가 빠지고 그 틈(마지막 CM 19.0 s, 다음 21.0 s)에 HK 샘플 하나가 도착한다. 손목이 틈 앞뒤 어디서 들려도
    // 상승 경보가 대조(CM만)보다 늘지 않는다 — 틈의 HK가 수심이 되면 그 계단(편차 0.2~0.3 m)이 다음 CM 값에서 되돌아가 상승으로 읽히고,
    // 곧 이어 손목이 들리면 두 틱 연속 15 m/min이 넘어 치명이 선다. 살아 있는 CM(3 s 안) 옆의 HK는 수심이 되지 못한다.
    func testA1cOneHealthKitSampleInAMissingCoreMotionSecondAtAFiveMeterStopAddsNoAscentAlarm() async {
        var runs = 0
        var worse: [String] = []
        var extra = [AlarmLevel: Int](), baseline = [AlarmLevel: Int]()
        let hover = 5.0
        let holeArrivals = (0..<9).map { 20.1 + 0.2 * Double($0) }      // 틈(19.0 s 뒤 ~ 21.0 s 앞)에 HK가 도착하는 시각 9곳
        let raiseStarts = (0..<17).map { 19.0 + 0.25 * Double($0) }     // 손목이 들리기 시작하는 시각 17곳(틈이 시작하는 19.0 s ~ 틈이 끝난 21.0 s의 2 s 뒤)
        for enginePhase in [0.0, 0.25, 0.5, 0.75] { for raise in [0.3, 0.45] { for offset in [0.2, 0.3] { for lag in [0.0, 0.3] {
            for h in holeArrivals { for r in raiseStarts {
                let truth: (Double) -> Double = { t in
                    let u = t - r
                    let lift = u < 0 ? 0 : (u < 0.5 ? u / 0.5 : (u < 1.0 ? 1.0 : (u < 1.5 ? (1.5 - u) / 0.5 : 0)))
                    return hover - raise * lift
                }
                func run(withHealthKit: Bool) -> EngineAscentReplay.Outcome {
                    EngineAscentReplay.run(seconds: 40, feed: .measured, enginePhase: enginePhase) { model, t in
                        if abs(t - t.rounded()) < 1e-9, t >= 1, abs(t - 20) > 1e-9 { model.cm(depth: truth(t), state: .submergedDeep, at: t) }
                        if withHealthKit, abs(t - h) < 1e-9 { model.hk(depth: truth(t - lag) + offset, measuredAt: t - lag, at: t) }
                    }
                }
                let control = run(withHealthKit: false), withHK = run(withHealthKit: true)
                runs += 1
                for level in [AlarmLevel.caution, .warning, .critical] {
                    let n = withHK.count(level, in: 15...40), c = control.count(level, in: 15...40)
                    extra[level, default: 0] += max(0, n - c); baseline[level, default: 0] += c
                    if n > c { worse.append("위상 \(enginePhase) 손목 \(raise) 편차 \(offset) 지연 \(lag) HK \(h) 손목 시작 \(r): \(level) \(n) > \(c)") }
                }
            } }
        } } } }
        print("SWEEP A1c runs=\(runs) worse=\(worse.count) extraCaution=\(extra[.caution] ?? 0) extraWarning=\(extra[.warning] ?? 0) extraCritical=\(extra[.critical] ?? 0) controlCaution=\(baseline[.caution] ?? 0) controlWarning=\(baseline[.warning] ?? 0) controlCritical=\(baseline[.critical] ?? 0)")
        for l in worse.prefix(3) { print("SWEEP A1c worse \(l)") }
        XCTAssertEqual(runs, 4 * 2 * 2 * 2 * 9 * 17)
        XCTAssertEqual(worse.count, 0, "틈에 도착한 HK 샘플 하나가 5 m 정지에 대조에 없는 상승 경보를 냈다 — \(worse.prefix(3))")
    }

    // MARK: - A4: 6.5 ± 0.2 m 정지에서 CM이 값과 수심 없음을 오간다

    enum NilPattern: CaseIterable { case alternate, random, bursts }

    // 대조 = 같은 정지에서 CM이 끊김 없이 값을 주고 HK는 없는 경로. 정지의 ±0.2 m 출렁임(주기 12 s)은 실제 움직임이라 대조에도 ASC RATE가 보인다.
    func testA4AStopWhereCoreMotionAlternatesBetweenAValueAndNilRaisesNothingAndShowsNoFrozenRate() async {
        var runs = 0
        var alarmRows: [String] = [], rateRows: [String] = [], stepRows: [String] = [], unknownRows: [String] = []
        var maxRate = 0.0, maxControlRate = 0.0, maxStep = 0.0, totalUnknown = 0
        for pattern in NilPattern.allCases {
            let tb = 6.5 / 0.7
            let truth: (Double) -> Double = { t in t <= tb ? 0.7 * t : 6.5 + 0.2 * sin(2 * Double.pi * (t - tb) / 12) }
            let seconds = Int(tb) + 180
            let from = Int(tb) + 30
            var rng = Rng(seed: 99)
            var nilSeconds = Set<Int>()
            for sec in Int(tb)...seconds {
                switch pattern {
                case .alternate: if sec % 2 == 1 { nilSeconds.insert(sec) }
                case .random: if rng.unit() > 0 { nilSeconds.insert(sec) }
                case .bursts: if sec % 4 != 0 { nilSeconds.insert(sec) }
                }
            }
            for phaseIndex in [0, 1] {
                let phase = Self.phases[phaseIndex]
                var plain = Stream()
                plain.cmPhase = phase.0; plain.enginePhase = phase.2
                let control = Self.simulate(seconds: seconds, stream: plain, truth: truth)
                let controlRate = control.maxAbsRate(in: from...seconds)
                maxControlRate = max(maxControlRate, controlRate)
                for cadence in [2.0, 3.0, 5.0] { for lag in [0.0, 1.0, 2.0] { for off in [0.0, 0.3, -0.3] {
                    var s = plain
                    s.nilSeconds = nilSeconds
                    s.hk = HKStream(cadence: cadence, lag: lag, offset: off, phase: phase.1)
                    let st = Self.simulate(seconds: seconds, stream: s, truth: truth)
                    runs += 1
                    let label = "\(pattern) · HK \(cadence) s 지연 \(lag) 편차 \(off) · 위상 \(phaseIndex)"
                    if !st.activations.isEmpty { alarmRows.append("\(label): \(st.activations)") }
                    let rate = st.maxAbsRate(in: from...seconds)
                    maxRate = max(maxRate, rate)
                    if rate > controlRate + 3 { rateRows.append("\(label): ASC RATE \(rate) > 대조 \(controlRate) m/min") }
                    var step = 0.0
                    for tick in from...(seconds - 1) {
                        if let a = st.calcDepthBySecond[tick], let b = st.calcDepthBySecond[tick + 1] { step = max(step, abs(b - a)) }
                    }
                    maxStep = max(maxStep, step)
                    if step > abs(off) + 0.4 { stepRows.append("\(label): 수심 계단 \(step)") }
                    let unknown = (from...seconds).filter { st.ascentUnknownSeconds.contains($0) }.count
                    totalUnknown += unknown
                    if unknown > 0 { unknownRows.append("\(label): '--' \(unknown)초") }
                } } }
            }
        }
        print("SWEEP A4 runs=\(runs) alarmRuns=\(alarmRows.count) rateOverControl=\(rateRows.count) stepTooBig=\(stepRows.count) unknownRuns=\(unknownRows.count) unknownSeconds=\(totalUnknown) maxRate=\(maxRate) maxControlRate=\(maxControlRate) maxStep=\(maxStep)")
        for l in alarmRows.prefix(3) { print("SWEEP A4 alarm \(l)") }
        for l in rateRows.prefix(3) { print("SWEEP A4 rate \(l)") }
        for l in stepRows.prefix(3) { print("SWEEP A4 step \(l)") }
        for l in unknownRows.prefix(3) { print("SWEEP A4 unknown \(l)") }
        XCTAssertEqual(runs, 162)
        XCTAssertEqual(alarmRows.count, 0, "CM이 값과 수심 없음을 오가는 정지에서 상승 경보가 섰다 — \(alarmRows.prefix(3))")
        XCTAssertEqual(rateRows.count, 0, "ASC RATE가 대조보다 3 m/min 넘게 튀었다 — \(rateRows.prefix(3))")
        XCTAssertEqual(stepRows.count, 0, "수심 계단이 편차 + 출렁임을 넘었다 — \(stepRows.prefix(3))")
    }

    // MARK: - A5: 한계에 고정된 CM 값 — 더 깊은 최근 HK 값이 여전히 수심이다

    // 전제(기기에서 확인되지 않았다): 한계를 넘은 CoreMotion이 수심 없는 보고 대신 한계에 고정된 값(6.0 또는 6.6 m)을 매초 보낸다.
    // 다이버는 20 m에 있고 펌프가 HK 수심을 2~3 s마다, 몇 초 늦게 준다. 고정 판정(같은 값 셋)이 선 뒤에는 화면이 6 m에 머물지 않는다.
    func testA5APeggedCoreMotionValueNeverHidesTheRecentHealthKitDepth() async {
        var runs = 0, checkedTicks = 0, shallowTicks = 0, alarmRuns = 0
        for pegged in [6.0, 6.6] { for (cadence, lag) in [(2.0, 0.0), (2.0, 2.0), (3.0, 1.0), (3.0, 1.5)] { for phase in [0.0, 0.4] {
            let settled = 2 + lag + cadence + phase + 1
            var worstShallow = 0.0
            let r = EngineAscentReplay.run(seconds: 90, feed: .measured) { model, t in
                if abs(t - t.rounded()) < 1e-9 { model.cm(depth: pegged, state: .pastMaxDepth, at: t) }
                let k = ((t - phase) / cadence).rounded()
                if t >= phase + lag, abs(t - phase - k * cadence) < 1e-9 { model.hk(depth: 20, measuredAt: t - lag, at: t) }
                guard t >= settled else { return }
                worstShallow = max(worstShallow, 20 - model.rawDepth)
                checkedTicks += 1
                if 20 - model.rawDepth > 1e-9 { shallowTicks += 1 }
            }
            runs += 1
            if !r.activations.values.allSatisfy({ $0.isEmpty }) { alarmRuns += 1 }
        } } }
        print("SWEEP A5 runs=\(runs) checkedTicks=\(checkedTicks) shallowTicks=\(shallowTicks) alarmRuns=\(alarmRuns)")
        XCTAssertEqual(runs, 16)
        XCTAssertGreaterThan(checkedTicks, 20_000, "시나리오 불성립")
        XCTAssertEqual(shallowTicks, 0, "고정된 CM 값이 화면 수심이 됐다")
        XCTAssertEqual(alarmRuns, 0, "수심이 일정한데 상승 경보가 섰다")
    }
}
