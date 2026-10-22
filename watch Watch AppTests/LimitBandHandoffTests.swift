//
//  LimitBandHandoffTests.swift
//  watch Watch AppTests
//
//  HK → CM 전환(6.6 m 통과)의 재생 스윕 — 159 고정자 2차(점검 R2-1 ~ R2-6).
//   · LimitBandSourceTests와 같은 도구(실제 DepthFilter + ReplayDepthStage + DiveCoreEngine + AlarmEngine)를 쓴다.
//     대조(control) = HK를 뺀 같은 다이브(6.6 m 위에서는 CM이 수심을 못 줘 상승이 6.6 m에서야 보인다), 이상(ideal) = CM이 모든 수심에서 수심을 주는 가상 센서.
//   · 고친 것(R2-1 · R2-4)은 단언이 0이나 이상과의 비교를 요구하고, 설계 안에서 닫히지 않아 남긴 꼬리(R2-2 · R2-3 · R2-5 · R2-6)는
//     명시한 횟수로 고정한다 — 꼬리의 수가 바뀌면(줄었든 늘었든) 테스트가 알린다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class LimitBandHandoffTests: XCTestCase {

    typealias L = LimitBandSourceTests

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - R2-4: 서 있는 경보는 전환 끝에서 이상(CM이 모든 수심을 보는 센서)보다 자주 내려가지 않는다 — 긴 HK 주기 + CM 측정 결손

    // 낡은 HK로 넘어온 전환(HK 주기 8·20 s)은 속도를 모르는 틱을 지난다. 그 틱들의 0에서 속도 EMA가 다시 시작하면 틱 차분이 돌아온 뒤
    // 측정 하나가 빠진 틱(차분 0) 하나에 서 있던 치명·경고가 이상(EMA가 따뜻하다)보다 먼저 내려가 쿨다운 동안 다시 서지 못한다.
    // 대조(CM만)와 견주지 않는다: 대조는 6.6 m에서 EMA가 차갑게 시작해 결손이 닿는 시점에 아직 경보가 서 있지 않다. 결손 둘이 연달아 오면
    // 어떤 EMA 설계도(이상 포함) 치명이 내려간다 — 이상과의 차이만 센다. 남은 8·1런은 필터의 계단 따라가기가 결손 전에 EMA를 이상보다 낮춘 경우다.
    func testStandingAlarmsAreNotWithdrawnAtTheHandoffWhenCoreMotionMissesASampleAtLongCadences() async {
        let fractions = [0.0, 1.0 / 3, 2.0 / 3]
        let critical = L.summarize(L.a2(starts: [30, 12], rates: [18], dropCounts: [1, 2], dropOffsets: [0, 1, 2, 3, 4],
                                        hkCadences: [8, 20], lags: [0, 2], offsets: [0], phaseIndices: [0, 1],
                                        hkPhaseFractions: fractions, level: .critical))
        let warning = L.summarize(L.a2(starts: [30, 12], rates: [13.5], dropCounts: [1, 2], dropOffsets: [0, 1, 2, 3, 4],
                                       hkCadences: [8, 20], lags: [0, 2], offsets: [0], phaseIndices: [0, 1],
                                       hkPhaseFractions: fractions, level: .warning))
        print("SWEEP H1 critical runs=\(critical.runs) dropsWorse=\(critical.dropsWorse) gapWorse=\(critical.gapWorse) dropsWorseThanIdeal=\(critical.dropsWorseThanIdeal) gapWorseThanIdeal=\(critical.gapWorseThanIdeal) noNew=\(critical.noNew) late>3=\(critical.late) worstLate=\(critical.worstLate)")
        print("SWEEP H1 warning runs=\(warning.runs) dropsWorse=\(warning.dropsWorse) gapWorse=\(warning.gapWorse) dropsWorseThanIdeal=\(warning.dropsWorseThanIdeal) gapWorseThanIdeal=\(warning.gapWorseThanIdeal) noNew=\(warning.noNew) late>3=\(warning.late) worstLate=\(warning.worstLate)")
        for l in critical.idealRows.prefix(10) { print("SWEEP H1 critical vsIdeal \(l)") }
        for l in warning.idealRows.prefix(4) { print("SWEEP H1 warning vsIdeal \(l)") }
        XCTAssertEqual(critical.runs, 2 * 1 * 2 * 10 * 2 * 3 * 2)
        XCTAssertEqual(warning.runs, critical.runs)
        // 고치기 전(HEAD e79ad31c)은 치명 42·42, 경고 49·98이었다 — 속도 EMA가 모른 틱의 0에서 다시 시작했다.
        XCTAssertEqual(critical.dropsWorseThanIdeal, 8, "서 있던 치명이 이상보다 자주 내려간 런의 수가 바뀌었다 — \(critical.idealRows.prefix(3))")
        XCTAssertEqual(critical.gapWorseThanIdeal, 8, "치명이 서 있다가 비는 틱이 이상보다 많은 런의 수가 바뀌었다")
        XCTAssertEqual(warning.dropsWorseThanIdeal, 1, "서 있던 경고가 이상보다 자주 내려간 런의 수가 바뀌었다")
        XCTAssertEqual(warning.gapWorseThanIdeal, 2, "경고가 서 있다가 비는 틱이 이상보다 많은 런의 수가 바뀌었다")
        XCTAssertEqual(critical.noNew, 0)
        XCTAssertEqual(warning.noNew, 0)
    }

    // MARK: - R2-2: CM이 3 s 넘게 침묵한 틈에 HK가 수심이 된다 (알려진 꼬리)

    // CM 보고 셋이 연달아 빠지면(4 s 틈) 3 s 침묵 뒤에 도착한 HK가 수심과 속도의 원천이 된다. CM이 0.5 s 뒤 돌아오는데 창은 앞 CM 측정 뒤 흐른
    // 시간(4 s → 상한 3 s)이라 HK 9 s 기준(정지를 품어 희석된 값)이 3 s + reseed 틱 동안 경보 입력이고, 얕은 급상승의 치명이 늦거나 서지 않는다.
    // 닫는 길은 창을 'HK가 수심이 된 순간부터'로 재는 것이다 — 이 격자에서 344 → 116런 · 치명 없음 20 → 8로 줄지만(출시하지 않았다) 고정 CM 재현(A1: 6.5 m 정지,
    // 같은 값이 되풀이되는 CM + HK 편차 0.3 m + 손목)에서 ASC RATE가 대조를 +0.65·+1.3 m/min 넘는 런이 4개 생긴다 — 고정 판정이 선 뒤 풀리는
    // 짧은 주기마다 창이 짧아져 필터가 오프셋 계단을 따라가는 틱 차분이 읽힌다. 경보는 아니지만 A1은 0을 요구하고, 침묵 때문에 HK가 된 경우만 그렇게 재려면
    // 수심을 준 원인(침묵 · 수심 없는 보고 · 고정)을 속도 상태에 알려야 한다 — 새 특수 경우다. 그래서 두고 수를 고정한다.
    func testAThreeSampleCoreMotionHoleKeepsItsKnownTail() async {
        let sum = L.summarize(L.a2(starts: L.a2Starts, rates: [18, 24, 30], dropCounts: [3], dropOffsets: [0, 1, 2, 3],
                                   hkCadences: [2, 5], lags: [0, 2], offsets: [0, 0.3], phaseIndices: [0, 1]))
        print("SWEEP H2 runs=\(sum.runs) compared=\(sum.compared) late>3=\(sum.late) worstLate=\(sum.worstLate) dropsWorse=\(sum.dropsWorse) noNew=\(sum.noNew) noNewWhereControlRaised=\(sum.noNewWhereControlRaised) lateVsIdeal>3=\(sum.lateVsIdeal) worstLateVsIdeal=\(sum.worstLateVsIdeal)")
        for l in sum.noNewRows.prefix(12) { print("SWEEP H2 noNew \(l)") }
        for l in sum.lateWorstRows.sorted(by: { $0.0 > $1.0 }).prefix(8) { print("SWEEP H2 worst \(l.0) \(l.1)") }
        XCTAssertEqual(sum.runs, 11 * 3 * 4 * 2 * 2 * 2 * 2)
        XCTAssertEqual(sum.compared, 2092)
        XCTAssertEqual(sum.late, 344, "4 s 틈 뒤 얕은 급상승의 첫 치명이 대조보다 3 s 넘게 늦은 런의 수가 바뀌었다")
        XCTAssertEqual(sum.worstLate, 9)
        XCTAssertEqual(sum.noNew, 20, "치명이 서지 않은 런의 수가 바뀌었다")
        XCTAssertEqual(sum.noNewWhereControlRaised, 12, "대조는 치명을 세우는데 서지 않은 런의 수가 바뀌었다")
        XCTAssertEqual(sum.dropsWorse, 30)
    }

    // MARK: - R2-3: 6.6 m 아래로 내려갔다 돌아오는 급상승 (설계 안에서 닫히지 않는 꼬리)

    // 5.5 m 정지에서 peak까지 0.7 m/s로 내려갔다가 rate(m/min)로 5.5 m까지 돌아와 머문다.
    static func yoyo(stop: Double, peak: Double, rate: Double) -> (truth: (Double) -> Double, returnAt: Double, endAt: Double) {
        let tb = stop / 0.7
        let down = tb + 40
        let bottom = down + (peak - stop) / 0.7
        let back = bottom + (peak - stop) / (rate / 60)
        let end = back + 30
        let truth: (Double) -> Double = { t in
            if t <= tb { return 0.7 * t }
            if t <= down { return stop }
            if t <= bottom { return stop + (t - down) * 0.7 }
            if t <= back { return peak - (t - bottom) * rate / 60 }
            return stop
        }
        return (truth, bottom, end)
    }

    struct YoYoCounts {
        var runs = 0, controlRaised = 0, newMissed = 0, newExtra = 0, worstLate = Int.min
    }

    static func yoyoSweep(stops: [Double], peaks: [Double], rates: [Double], cadences: [Double], lags: [Double], offsets: [Double],
                          phaseIndices: [Int], hz: Double = 10) -> YoYoCounts {
        var out = YoYoCounts()
        for stop in stops { for peak in peaks { for rate in rates {
            let dive = yoyo(stop: stop, peak: peak, rate: rate)
            let seconds = Int(dive.endAt) + 1
            for phaseIndex in phaseIndices {
                let phase = L.phases[phaseIndex]
                var base = L.Stream()
                base.cmPhase = phase.0; base.enginePhase = phase.2; base.hz = hz
                let boltTick = Int((dive.returnAt - phase.2).rounded(.up))
                let control = L.simulate(seconds: seconds, stream: base, truth: dive.truth)
                let c = L.evaluateRunaway(control, truth: dive.truth, boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt)
                for cadence in cadences { for lag in lags { for off in offsets {
                    var s = base
                    s.hk = L.HKStream(cadence: cadence, lag: lag, offset: off, phase: phase.1)
                    let n = L.evaluateRunaway(L.simulate(seconds: seconds, stream: s, truth: dive.truth), truth: dive.truth,
                                              boltTick: boltTick, enginePhase: phase.2, endAt: dive.endAt)
                    out.runs += 1
                    if c.firstCritical != nil {
                        out.controlRaised += 1
                        if n.firstCritical == nil { out.newMissed += 1 }
                        else if let a = n.firstCritical, let b = c.firstCritical { out.worstLate = max(out.worstLate, a - b) }
                    } else if n.firstCritical != nil { out.newExtra += 1 }
                } } }
            }
        } } }
        return out
    }

    // 알려진 꼬리(설계가 정한 9 s 기준 + 3 s 창 + reseed 틱 + 2틱 지속의 직렬): 5/5.5 m 정지에서 6.8/7.5/9 m로 내려갔다(HK가 수심) 18~30 m/min으로 돌아오면
    // HK 9 s 기준이 내려간 시간을 품은 채 CM이 6.6 m에서 돌아오고, 그 뒤 3 s 창 + reseed 틱이 지난 다음에야 틱 차분이 판정한다.
    // 대조(CM만, 차가운 EMA)가 치명을 세우는 184런 중 서지 않는 런은 반환 거리 1.3 / 2.0 / 3.5 m에서 42 / 134 / 128이다(HEAD 42 / 134 / 128 — 이번 라운드의 EMA
    // 이어 가기는 이 격자의 수를 바꾸지 않는다). 대조의 치명도 반환의 거의 끝(5.6 m)에 서는 것이라 짧은 반환일수록 의미가 작지만 이상은 3~4 s 먼저 낸다.
    // 닫는 길은 창 안의 CM 쌍(지운 158의 전환 CM 쌍 모드)이나 더 짧은 창(`handoffSeconds` 2 — CLAUDE.md의 측정값)이다.
    func testAYoYoBelowTheCoreMotionLimitKeepsItsKnownTail() async {
        var perPeak: [(peak: Double, counts: YoYoCounts)] = []
        for peak in [6.8, 7.5, 9.0] {
            perPeak.append((peak, Self.yoyoSweep(stops: [5.0, 5.5], peaks: [peak], rates: [18, 24, 30], cadences: [2, 5], lags: [0, 2],
                                                 offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3])))
        }
        for p in perPeak {
            print("SWEEP H3 yoyo peak \(p.peak) runs=\(p.counts.runs) controlRaised=\(p.counts.controlRaised) newMissed=\(p.counts.newMissed) newExtra=\(p.counts.newExtra) worstLate=\(p.counts.worstLate)")
        }
        XCTAssertEqual(perPeak.map(\.counts.runs), [192, 192, 192])
        XCTAssertEqual(perPeak.map(\.counts.controlRaised), [184, 184, 184])
        XCTAssertEqual(perPeak.map(\.counts.newMissed), [42, 134, 128], "내려갔다 돌아오는 급상승에서 대조의 치명을 놓치는 런의 수가 바뀌었다 — 알려진 꼬리")
        XCTAssertEqual(perPeak.map(\.counts.newExtra), [0, 0, 0], "대조에 없는 치명이 생겼다")
    }

    // MARK: - R2-5: HK가 한참 침묵한 뒤 CoreMotion이 돌아온다 (큰 계단)

    // 상승 중 진실이 hkDeathDepth를 지나는 순간 HK 배달이 끊기고(수심이 그 값에 얼어 있다) 6.6 m에서 CM이 돌아온다. 정상 상승(6 / 8.5 m/min)이다.
    // 대조 = HK 없는 같은 다이브(6.6 m 아래에서는 CM이 수심을 못 줘 계단이 없다 — 경보 없음).
    struct HKDeathCounts {
        var runs = 0, falseWarning = 0, falseCritical = 0, maxAscentMpm = 0.0
    }

    static func hkDeathSweep(deaths: [Double], rates: [Double], hz: Double) -> HKDeathCounts {
        var out = HKDeathCounts()
        for death in deaths { for rate in rates {
            let dive = L.correctAscent(rate: rate)
            let seconds = Int(dive.stopStart) + 60
            let deathAt = L.timeAscending(through: death, truth: dive.truth, after: dive.ascentStart, until: dive.stopStart) ?? dive.ascentStart
            let handoffAt = L.timeAscending(through: 6.6, truth: dive.truth, after: dive.ascentStart, until: dive.stopStart) ?? dive.ascentStart
            for phaseIndex in [0, 1, 2, 3] { for hkPhase in [0.0, 0.5] {
                let phase = L.phases[phaseIndex]
                var s = L.Stream()
                s.cmPhase = phase.0; s.enginePhase = phase.2; s.hz = hz
                s.hk = L.HKStream(cadence: 3, lag: 1, offset: 0, phase: hkPhase)
                s.hkStopsAt = deathAt
                let st = L.simulate(seconds: seconds, stream: s, truth: dive.truth)
                let tick = Int(handoffAt - phase.2)
                let range = (tick - 1)...(tick + 20)
                out.runs += 1
                if st.count(.warning, in: range) > 0 { out.falseWarning += 1 }
                if st.count(.critical, in: range) > 0 { out.falseCritical += 1 }
                out.maxAscentMpm = max(out.maxAscentMpm, st.maxAbsRate(in: range))
            } }
        } }
        return out
    }

    // 알려진 꼬리: 낡은 HK로 넘어온 전환은 속도를 staleHandoffSeconds(1 s)만 모르고 틱 차분이 이어받는데, 필터가 큰 계단(HK가 얼어 있던 깊은 수심 → 6.6 m)을
    // 따라가는 데는 4 Hz(손목을 내린 AOD 보간 — 흔한 상태)에서 3~5 s가 걸린다. 그 사이의 틱 차분이 거짓 치명을 낸다 — 대조(CoreMotion만)는 이 계단을
    // 보지 못해 경보가 없고 157은 모든 런에서 낸다. 속도를 모르는 1 s 안에서 끝나는 14 m 이하의 계단은 없다(0). HK 침묵이 이만큼 길면 SENSOR LOST와
    // 전체 화면이 이미 떠 있다. 창을 3 s로 하면 닫히지만 R1-2('--'가 8~20 s 주기의 모든 6.6 m 통과에 3 s)가 되살아난다(오너 조정: staleHandoffSeconds).
    func testHealthKitSilentDeepThenCoreMotionReturnsKnownTail() async {
        let deaths = [14.0, 16, 18, 20, 25, 29]
        let hz4 = Self.hkDeathSweep(deaths: deaths, rates: [6, 8.5], hz: 4)
        let hz10 = Self.hkDeathSweep(deaths: deaths, rates: [6, 8.5], hz: 10)
        let shallow = Self.hkDeathSweep(deaths: [14], rates: [6, 8.5], hz: 4)
        print("SWEEP H4 hz4 runs=\(hz4.runs) falseWarning=\(hz4.falseWarning) falseCritical=\(hz4.falseCritical) maxAscentMpm=\(hz4.maxAscentMpm) · hz10 runs=\(hz10.runs) falseWarning=\(hz10.falseWarning) falseCritical=\(hz10.falseCritical) maxAscentMpm=\(hz10.maxAscentMpm) · death14@4Hz falseCritical=\(shallow.falseCritical)")
        XCTAssertEqual(hz4.runs, 6 * 2 * 4 * 2)
        XCTAssertEqual(hz10.runs, hz4.runs)
        XCTAssertEqual(hz4.falseCritical, 56, "4 Hz에서 HK가 깊이 침묵한 뒤 6.6 m 전환의 거짓 치명 수가 바뀌었다 — 알려진 꼬리")
        XCTAssertEqual(hz4.falseWarning, 56)
        XCTAssertEqual(hz10.falseCritical, 12)
        XCTAssertEqual(hz10.falseWarning, 12)
        XCTAssertEqual(shallow.falseCritical, 0, "14 m의 계단은 낡은 HK 창 안에서 끝나야 한다")
    }

    // MARK: - R2-6: 12.5~14 m/min 상승은 6.6 m 전환에서 치명이 아니라 경고다

    // 알려진 꼬리: 같은 필터 따라가기(a) — 4 Hz에서 낡은 HK 창(1 s) 뒤의 틱 차분이 12.5~14 m/min 상승에 두 틱 연속 15 m/min을 넘겨 경고 대신 치명이 선다
    // (대조·이상 둘 다 치명이 없는 런만 센다). 10 Hz에서는 0이다. HEAD는 8이었다 — 이번 라운드의 EMA 이어 가기가 틱 차분을 서 있던 경고의 속도(13.5)에서 시작시켜
    // 2가 늘었다(같은 이어 가기가 R2-4의 서 있는 경보를 지킨다). 결손이 이 틱 차분과 겹치는 경우(b)는 157 틱 차분 + EMA 자체의 성질이다
    // (이상이 결손 62 %에서 같은 치명을 낸다) — 일반 수정(CM 간격으로 틱 차분을 정규화)이 필요하고 전환의 문제가 아니다.
    func testBandExitAtTwelveToFourteenMetersPerMinuteKeepsItsKnownTail() async {
        var out: [(hz: Double, runs: Int, extra: Int)] = []
        for hz in [4.0, 10.0] {
            let rows = L.a2(starts: [30], rates: [12.5, 13, 13.5, 14], dropCounts: [0], dropOffsets: [0], hkCadences: [8, 12, 20],
                            lags: [0, 1, 2], offsets: [0, 0.3], phaseIndices: [0, 1, 2, 3], hkPhaseFractions: (0..<8).map { Double($0) / 8 },
                            level: .critical, hz: hz)
            let extra = rows.filter { $0.newFirst != nil && $0.controlFirst == nil && $0.idealFirst == nil }.count
            out.append((hz, rows.count, extra))
        }
        print("SWEEP H5 \(out.map { "hz \($0.hz) runs \($0.runs) extraCritical \($0.extra)" }.joined(separator: " · "))")
        XCTAssertEqual(out.map(\.runs), [2304, 2304])
        XCTAssertEqual(out.map(\.extra), [10, 0], "12.5~14 m/min 상승이 전환에서 경고 대신 치명을 낸 런의 수가 바뀌었다(4 Hz, 10 Hz) — 알려진 꼬리")
    }

    // MARK: - R2-1: 화면이 모른 틱 다음에 자기 속도를 만들지 않는다

    // 엔진 출력 → PresentationThrottle → 화면의 자체 폴백(V5AscentReadout.LocalRate) → effectiveRateMps를 틱마다 그대로 지나, 히어로가 그리는 값을 센다.
    // 1 Hz 본문 갱신(화면은 그린 수심이 바뀔 때만 갱신한다 — 2 Hz면 더 나쁘다). 값은 m/min, 음수 = 상승 화살표.
    struct ScreenCounts {
        var runs = 0, fallbackSeconds = 0, fallbackOverRead = 0, fallbackDescent = 0, engineOverRead = 0, engineDescent = 0
        var dashSeconds = 0, worstFallbackMpm = 0.0
        var failing: [String] = []
    }

    static func screenSweep(rates: [Double], cadences: [Double], lags: [Double], hzs: [Double]) -> ScreenCounts {
        var out = ScreenCounts()
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for rate in rates { for hz in hzs {
            let dive = L.correctAscent(rate: rate)
            let seconds = Int(dive.stopStart) + 30
            let handoffAt = L.timeAscending(through: 6.6, truth: dive.truth, after: dive.ascentStart, until: dive.stopStart) ?? dive.ascentStart
            for phaseIndex in [0, 1, 2, 3] { for cadence in cadences { for lag in lags { for k in 0..<8 {
                let phase = L.phases[phaseIndex]
                var s = L.Stream()
                s.cmPhase = phase.0; s.enginePhase = phase.2; s.hz = hz
                s.hk = L.HKStream(cadence: cadence, lag: lag, offset: 0, phase: Double(k) / 8)
                let st = L.simulate(seconds: seconds, stream: s, truth: dive.truth)
                let handoffTick = Int(handoffAt - phase.2)
                let throttle = PresentationThrottle()
                var local = V5AscentReadout.LocalRate(at: t0)
                for tick in 1...(seconds - 1) {
                    guard let reading = st.readingBySecond[tick], let engineMpm = st.ascentRateMpmBySecond[tick],
                          let depth = st.calcDepthBySecond[tick] else { continue }
                    let unknown = st.ascentUnknownSeconds.contains(tick)
                    let now = t0.addingTimeInterval(Double(tick))
                    throttle.update(displayDepth: depth, maxDepth: 30, avgDepth: 18, ascentRate: engineMpm, ndl: 99, ceiling: 0, decoRequired: false,
                                    diveSeconds: tick, temperature: 20, heartRate: 80, safetyStopSeconds: 0, safetyStopRequired: false,
                                    safetyStopCompleted: false, showSafetyStopOverlay: false, phase: .diving, ppo2: 0.7, sensorFreshness: .live,
                                    alarmBanner: .idle, activeAlarms: [], ascentRateIsMeasuredPair: reading.rateMps != nil, ascentRateUnknown: unknown)
                    local.note(depth: depth, at: now, allowed: reading.rateMps == nil && !unknown)
                    guard (handoffTick - 1)...(handoffTick + 12) ~= tick else { continue }
                    if unknown { out.dashSeconds += 1; continue }
                    let engineMps = throttle.ascentRateDisplay / 60
                    let allowed = reading.rateMps == nil
                    let shown = V5AscentReadout.effectiveRateMps(engineMps: engineMps, localMps: local.rateMps, localAgeSec: local.age(at: now),
                                                                 localAllowed: allowed) * 60
                    if abs(engineMps) > 0.01 {
                        // 엔진 값이 그려진다(폴백이 아니다).
                        if -shown > rate + 3 { out.engineOverRead += 1 }
                        if shown > 0.3 { out.engineDescent += 1 }
                    } else if allowed, shown != 0 {
                        out.fallbackSeconds += 1
                        if -shown > rate + 3 {
                            out.fallbackOverRead += 1; out.worstFallbackMpm = max(out.worstFallbackMpm, -shown)
                            if out.failing.count < 40 {
                                out.failing.append("rate \(rate) hz \(hz) phase \(phaseIndex) cadence \(cadence) lag \(lag) k \(k) tick+\(tick - handoffTick) engine \(engineMps * 60) local \(local.rateMps * 60) shown \(shown) reading \(reading)")
                            }
                        }
                        if shown > 0.3 { out.fallbackDescent += 1 }
                    }
                } 
                out.runs += 1
            } } } }
        } }
        return out
    }

    // 엔진이 모른 틱 다음 틱도 모른다고 알리고(reseed 틱), 화면의 자체 속도가 속도를 그릴 수 없는 동안(계단 수심의 측정 속도 · '--')은 배우지 않아서
    // 창이 끝난 뒤 엔진 ~0 위에 필터가 계단을 따라가는 틱 차분의 꼬리가 상승 화살표·경고색으로 그려지지 않는다(4 Hz에서 3~5 s, 최대 21 m/min · 빨강).
    // 엔진 값이 그려지는 초는 정상 상승(6~9 m/min)보다 3 m/min 넘게 높지 않고, 하강 화살표는 한 번도 없다.
    func testTheHeroNeverPrintsTheScreensOwnDepthStepAfterAnUnknownTick() async {
        let c = Self.screenSweep(rates: [6, 7.5, 9], cadences: [8, 12, 20], lags: [0, 2], hzs: [4, 10])
        print("SWEEP H6 runs=\(c.runs) fallbackSeconds=\(c.fallbackSeconds) fallbackOverRead=\(c.fallbackOverRead) fallbackDescent=\(c.fallbackDescent) engineOverRead=\(c.engineOverRead) engineDescent=\(c.engineDescent) dashSeconds=\(c.dashSeconds) worstFallbackMpm=\(c.worstFallbackMpm)")
        for l in c.failing.prefix(12) { print("SWEEP H6 fail \(l)") }
        XCTAssertEqual(c.runs, 3 * 2 * 4 * 3 * 2 * 8)
        XCTAssertEqual(c.fallbackOverRead, 0, "화면의 자체 속도가 정상 상승보다 3 m/min 넘게 높은 값을 그렸다 — \(c.failing.prefix(2))")
        XCTAssertEqual(c.fallbackDescent, 0, "화면의 자체 속도가 상승 중 하강 화살표를 그렸다")
        XCTAssertEqual(c.engineOverRead, 0)
        XCTAssertEqual(c.engineDescent, 0)
        XCTAssertEqual(c.fallbackSeconds, 165, "자체 속도가 그려진 초의 수가 바뀌었다")
        XCTAssertEqual(c.dashSeconds, 2784, "'--' 초의 수가 바뀌었다")
    }
}
