//
//  AscentAlarmHoldTests.swift
//  watch Watch AppTests
//
//  3차 점검(158)의 표시·경보 수정 (오너 결정 2026-10-09 (3)).
//   [1] 새 측정이 한동안 도착하지 않아 속도를 모를 때: ASC RATE는 0이 아니라 '--'(엔진 출력 ascentRateUnknown → 프레젠테이션 → 화면).
//       촘촘한(CoreMotion) 구간도 같다 — 물속에서 수락 측정이 5 s 넘게 오지 않으면 틱 차분이 0으로 잦아드는 것을 속도 0으로 읽지 않는다.
//       이미 선 상승 경고·치명은 다음 측정이 반증할 때까지 유지한다(새 경보를 만들지는 않는다, 상한 25 s).
//   [2] 측정 쌍에서 틱 차분으로 돌아오는 첫 틱은 차분을 읽지 않는다(필터가 마지막 계단을 따라가는 중).
//   [3] SENSOR DELAY 규칙은 쿨다운이 없다 — 배달이 주의를 풀 때마다 칩이 배달 뒤 5~8 s에 다시 선다(진동은 60 s 제한 그대로).
//   [4] 밀려난 치명 반복 햅틱(SENSOR LOST)은 더 높은 치명 반복(천장 위반)과 박자가 같아도 영영 삼켜지지 않는다.
//   [5] 깊은 수심원 경고는 일상 배달 주기(25 s) 안의 HK 측정을 '수심원이 없다'의 증거로 세지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class AscentAlarmHoldTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - [1] 경보 유지 (순수)

    func testTheHoldDecisionTable() {
        // (이름, 쌍의 속도 m/s, 속도를 모름, 배달 나이, 경고·치명이 서 있음, 기대)
        let rows: [(String, Double?, Bool, TimeInterval, Bool, Double?)] = [
            ("서 있는 치명은 쌍의 속도로 유지한다", -0.3, true, 8, true, -0.3),
            ("20 s 배달의 중간(19 s)에도 유지한다", -0.3, true, 19, true, -0.3),
            ("경보가 서 있지 않으면 새 경보를 만들지 않는다", -0.3, true, 8, false, nil),
            ("속도를 모르는 상태가 아니면 이 규칙이 아니다(새 쌍이 직접 판정한다)", -0.3, false, 2, true, nil),
            ("25 s를 넘기면 놓는다 — 배달이 끊긴 채 멈춘 다이버에게 남지 않는다", -0.3, true, 25.5, true, nil),
            ("정확히 25 s는 유지", -0.3, true, 25, true, -0.3),
            ("하강 쌍의 속도는 상승 경보를 유지하지 않는다", 0.3, true, 8, true, nil),
            ("쌍이 없으면 유지할 속도가 없다", nil, true, 8, true, nil),
            ("배달 나이가 NaN이면 놓는다", -0.3, true, .nan, true, nil),
        ]
        for (name, rate, held, age, active, expected) in rows {
            let got = AscentAlarmHold.keptRateMps(pairRateMps: rate, held: held, deliveryAge: age, ascentWarningOrCriticalActive: active)
            XCTAssertEqual(got, expected, name)
        }
        XCTAssertEqual(AscentAlarmHold.maxDeliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge,
                       "유지 상한이 SENSOR DELAY 에피소드 판정의 일상 주기 상한과 같아야 한다")
    }

    // MARK: - [1] 엔진

    private func input(calcDepth: Double, sparse: Double?, held: Bool = false, pair: Double? = nil, age: Double = 0, seconds: Int,
                       diving: Bool = true) -> CoreEngineInput {
        var i = CoreEngineInput(depth: calcDepth, calcDepth: calcDepth, elapsedSeconds: 1, bypassSnapDepth: calcDepth,
                                isDiving: diving, maxDepth: 30, diveSeconds: seconds,
                                tissuesPN2: Array(repeating: 0.79, count: 16), gfLow: 0.4, gfHigh: 0.85,
                                tankO2Percent: 21, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6, sensorStatus: .normal,
                                predictedNDL3min: 99, displayedNDL: 99, decoRequired: false, ceiling: 0, phase: .diving)
        i.sparseDepthRateMps = sparse
        i.ascentRateUnknown = held
        i.sparsePairRateMps = pair
        i.depthDeliveryAge = age
        return i
    }

    private func engine() -> (DiveCoreEngine, (Double) -> Void) {
        let e = DiveCoreEngine()
        e.reset()
        e.resetAscentRate(initialDepth: 30)
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        e.alarmEngine.clock = { now }
        return (e, { now = start.addingTimeInterval($0) })
    }

    private func ascentLevels(_ out: CoreEngineOutput) -> Set<AlarmLevel> {
        Set(out.activeAlarms.filter { $0.type == .ascentRate }.map(\.level))
    }

    // 18 m/min 쌍(-0.3 m/s)이 치명을 세우고, 5 s가 지나 속도를 모르는 동안(표시 '--')에도 치명이 유지되며,
    // 다음 쌍이 6 m/min(-0.1)이면 그 틱에 내려간다.
    func testAnActiveCriticalSurvivesTheHeldSecondsUntilTheNextPairDisprovesIt() async {
        let (e, setTime) = engine()
        var t = 0
        var levels: [Int: Set<AlarmLevel>] = [:]
        var unknown: [Int: Bool] = [:]
        func tick(_ i: CoreEngineInput) {
            t += 1
            setTime(Double(t))
            let out = e.tick(input: i)
            levels[t] = ascentLevels(out)
            unknown[t] = out.ascentRateUnknown
        }
        // 1~3초: 신선한 쌍 -0.3 m/s → 치명(유지 2틱).
        for _ in 0..<3 { tick(input(calcDepth: 30, sparse: -0.3, pair: -0.3, age: 1, seconds: 100 + t)) }
        XCTAssertTrue(levels[3]?.contains(.critical) ?? false, "시나리오 불성립: 신선한 18 m/min 쌍이 치명을 세우지 않았다")
        XCTAssertEqual(unknown[3], false)
        // 4~19초: 새 측정이 오지 않는다(속도를 모름: sparse 0, held, 쌍의 속도 -0.3, 배달 나이 6~19 s).
        for age in 6...19 {
            tick(input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: Double(age), seconds: 100 + t))
            XCTAssertTrue(levels[t]?.contains(.critical) ?? false, "배달 나이 \(age) s: 붙잡힌 치명이 새 쌍이 오기도 전에 내려갔다")
            XCTAssertEqual(unknown[t], true, "배달 나이 \(age) s: 속도를 모르는데 알리지 않는다(ASC RATE가 0으로 읽힌다)")
        }
        // 20초: 다음 쌍이 6 m/min — 반증, 치명이 내려간다.
        tick(input(calcDepth: 30, sparse: -0.1, pair: -0.1, age: 1, seconds: 100 + t))
        XCTAssertFalse(levels[t]?.contains(.critical) ?? true, "다음 쌍이 6 m/min인데 치명이 남았다")
        XCTAssertEqual(unknown[t], false)
    }

    func testTheHoldNeverRaisesANewAlarm() async {
        let (e, setTime) = engine()
        for t in 1...12 {
            setTime(Double(t))
            let out = e.tick(input: input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: Double(6 + t), seconds: 100 + t))
            XCTAssertTrue(ascentLevels(out).isEmpty, "경보가 서 있지 않은데 붙잡힌 쌍의 속도가 새 상승 경보를 세웠다(t=\(t))")
            XCTAssertTrue(out.ascentRateUnknown)
            XCTAssertEqual(out.ascentRate, 0, "속도를 모를 때 표시용 속도가 0이 아니다")
        }
    }

    func testTheHoldEndsPastTheRoutineCadenceBound() async {
        let (e, setTime) = engine()
        var t = 0
        for _ in 0..<3 { t += 1; setTime(Double(t)); _ = e.tick(input: input(calcDepth: 30, sparse: -0.3, pair: -0.3, age: 1, seconds: 100 + t)) }
        var cleared = false
        for age in 6...40 {
            t += 1; setTime(Double(t))
            let out = e.tick(input: input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: Double(age), seconds: 100 + t))
            if age <= 25 { XCTAssertTrue(ascentLevels(out).contains(.critical), "배달 나이 \(age) s: 상한 안인데 치명이 내려갔다") }
            if age > 26, !ascentLevels(out).contains(.critical) { cleared = true }
        }
        XCTAssertTrue(cleared, "배달이 25 s 넘게 끊겼는데 치명이 끝까지 남았다 — 멈춘 다이버에게 경보가 남는다")
    }

    // MARK: - [2] 틱 차분으로 돌아오는 첫 틱

    func testTheFirstTickBackOnTheTickDifferenceDoesNotReadAStep() async {
        let (e, setTime) = engine()
        // 측정 쌍 -9 m/min(-0.15)이 틱마다 먹는다 — 수심은 16.0 m에 붙어 있다.
        for t in 1...3 {
            setTime(Double(t))
            _ = e.tick(input: input(calcDepth: 16, sparse: -0.15, pair: -0.15, age: 1, seconds: 100 + t))
        }
        // 틱 차분으로 돌아오는 틱: 필터가 마지막 계단을 따라가며 수심이 16.0 → 6.0 m로 한 틱에 뛴다(-600 m/min으로 읽힐 값).
        setTime(4)
        let first = e.tick(input: input(calcDepth: 6, sparse: nil, seconds: 104))
        XCTAssertEqual(first.ascentRateRaw, -0.15, accuracy: 1e-12, "돌아오는 첫 틱이 수심 계단을 속도로 읽었다")
        XCTAssertEqual(first.ascentRate, -0.15, accuracy: 1e-12)
        XCTAssertTrue(ascentLevels(first).isEmpty || !ascentLevels(first).contains(.critical), "첫 틱에 치명이 섰다")
        XCTAssertFalse(first.ascentRateUnknown)
        // 다음 틱부터는 틱 차분(수심이 멈췄으니 0)으로 EMA가 잦아든다.
        setTime(5)
        let second = e.tick(input: input(calcDepth: 6, sparse: nil, seconds: 105))
        XCTAssertEqual(second.ascentRateRaw, 0, accuracy: 1e-12)
        XCTAssertEqual(second.ascentRate, -0.15 * 0.7, accuracy: 1e-12)
    }

    // 속도를 모른 채 경보를 유지하던 틱들 다음, 틱 차분으로 돌아오는 틱들 — 속도 EMA는 유지한 경보의 속도에서 이어 간다.
    // 모른 틱의 0에서 EMA가 다시 시작하면 돌아온 뒤 측정 하나가 빠진 틱(차분 0) 하나에 서 있던 치명이 내려가 쿨다운(5 s) 동안 다시 서지 못한다 —
    // 같은 틱 차분 경로의 대조(EMA가 따뜻하다)는 한 틱의 0에서 치명이 12.6 m/min(≥ 해제 문턱 12.5)으로 남는다.
    func testTheTickDifferenceContinuesTheHeldAlarmRateLikeAWarmEMA() async {
        func warmedEngine() -> (DiveCoreEngine, (Double) -> Void, () -> Int) {
            let (e, setTime) = engine()
            var t = 0
            // 신선한 18 m/min 쌍 → 치명이 선다. 그 뒤 3틱은 속도를 모른다(HK가 5 s 넘게 낡았다 — 전환 구간).
            for _ in 0..<3 { t += 1; setTime(Double(t)); _ = e.tick(input: input(calcDepth: 30, sparse: -0.3, pair: -0.3, age: 1, seconds: 100 + t)) }
            for age in 6...8 {
                t += 1; setTime(Double(t))
                let out = e.tick(input: input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: Double(age), seconds: 100 + t))
                XCTAssertTrue(ascentLevels(out).contains(.critical), "시나리오 불성립: 모른 틱에 치명이 유지되지 않았다")
            }
            return (e, setTime, { t += 1; setTime(Double(t)); return 100 + t })
        }
        // (a) 돌아오는 첫 틱: 차분을 읽지 않으니 속도를 모른다 — 표시·기록은 0 · '--', 경보는 이어진다.
        let (a, _, nextA) = warmedEngine()
        let first = a.tick(input: input(calcDepth: 30, sparse: nil, age: 1, seconds: nextA()))
        XCTAssertTrue(ascentLevels(first).contains(.critical), "돌아오는 첫 틱이 서 있던 치명을 내렸다")
        XCTAssertTrue(first.ascentRateUnknown, "모른 틱 바로 다음 틱이 읽은 속도가 없는데 알리지 않는다 — 화면이 자기 속도를 만든다")
        XCTAssertEqual(first.ascentRate, 0, accuracy: 1e-12, "표시·기록 속도에 이어 간 속도가 섞였다")
        XCTAssertEqual(first.ascentRateRaw, 0, accuracy: 1e-12)
        // (b) 다음 틱의 틱 차분이 0(CM 측정이 빠졌다) — EMA가 12.6 m/min이라 치명이 남고, 이제 읽은 속도다(EMA 값).
        let second = a.tick(input: input(calcDepth: 30, sparse: nil, age: 1, seconds: nextA()))
        XCTAssertTrue(ascentLevels(second).contains(.critical), "측정 하나가 빠진 틱 하나에 서 있던 치명이 내려갔다 — EMA가 모른 틱의 0에서 다시 시작했다")
        XCTAssertFalse(second.ascentRateUnknown)
        XCTAssertEqual(second.ascentRate, -0.3 * 0.7, accuracy: 1e-12)
        XCTAssertEqual(second.ascentRateRaw, 0, accuracy: 1e-12)
        // (c) 틱 차분이 둘 연속 0이면 정지한 다이버다 — 대조와 같게 EMA가 8.8 m/min으로 내려가 치명이 풀린다(영구히 남지 않는다).
        let third = a.tick(input: input(calcDepth: 30, sparse: nil, age: 1, seconds: nextA()))
        XCTAssertFalse(ascentLevels(third).contains(.critical), "정지한 다이버의 치명이 이어진 EMA로 영구히 남았다")
        // (d) 계속 올라가는 다이버: 돌아온 뒤 틱 차분(-18 m/min)이 치명을 잇는다.
        let (g, _, nextG) = warmedEngine()
        var depth = 12.0
        _ = g.tick(input: input(calcDepth: depth, sparse: nil, age: 1, seconds: nextG()))
        var tail: [Bool] = []
        for _ in 0..<5 {
            depth -= 0.3
            tail.append(ascentLevels(g.tick(input: input(calcDepth: depth, sparse: nil, age: 1, seconds: nextG()))).contains(.critical))
        }
        XCTAssertEqual(tail, [true, true, true, true, true], "계속 올라가는 다이버의 치명이 전환 직후 한 틱이라도 비었다")
        // (e) 모른 틱 바로 다음이 아닌 돌아오는 틱(앞 틱이 신선한 측정 속도였다)은 속도를 읽은 것으로 친다.
        let (h, setH) = engine()
        for t in 1...3 { setH(Double(t)); _ = h.tick(input: input(calcDepth: 16, sparse: -0.15, pair: -0.15, age: 1, seconds: 100 + t)) }
        setH(4)
        let back = h.tick(input: input(calcDepth: 6, sparse: nil, seconds: 104))
        XCTAssertFalse(back.ascentRateUnknown, "앞 틱이 신선한 측정 속도였는데 돌아오는 틱이 '모름'이다")
        XCTAssertEqual(back.ascentRate, -0.15, accuracy: 1e-12)
    }

    // 이어 가는 것은 이미 선 경보의 속도뿐이다 — 새 경보를 만들지 않고, 반증된 경보와 초기화한 엔진은 이어 가지 않는다.
    func testTheContinuationNeverRaisesAnAlarmAndNothingOutlivesAResetOrADisproof() async {
        // 경보가 서 있지 않은 채 모른 틱을 지난 뒤: 경보가 없다(이어 갈 속도가 0이다).
        let (e, setTime) = engine()
        var t = 0
        func tick(_ i: CoreEngineInput) -> CoreEngineOutput { t += 1; setTime(Double(t)); return e.tick(input: i) }
        for age in 6...8 { _ = tick(input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: Double(age), seconds: 100 + t)) }
        for _ in 0..<3 {
            let out = tick(input(calcDepth: 30, sparse: nil, age: 1, seconds: 100 + t))
            XCTAssertTrue(ascentLevels(out).isEmpty, "서 있는 경보가 없었는데 이어 간 속도가 새 상승 경보를 세웠다")
        }
        // 치명이 선 뒤 새 쌍(6 m/min)이 반증하면 내려가고, 그 뒤 틱 차분으로 돌아와도 되살아나지 않는다(이어 갈 속도가 새 쌍의 값이다).
        let (f, setF) = engine()
        var u = 0
        func tickF(_ i: CoreEngineInput) -> CoreEngineOutput { u += 1; setF(Double(u)); return f.tick(input: i) }
        for _ in 0..<3 { _ = tickF(input(calcDepth: 30, sparse: -0.3, pair: -0.3, age: 1, seconds: 100 + u)) }
        _ = tickF(input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: 7, seconds: 100 + u))
        let disproved = tickF(input(calcDepth: 30, sparse: -0.1, pair: -0.1, age: 1, seconds: 100 + u))
        XCTAssertFalse(ascentLevels(disproved).contains(.critical), "시나리오 불성립: 새 쌍이 치명을 내리지 않았다")
        let back = tickF(input(calcDepth: 30, sparse: nil, age: 1, seconds: 100 + u))
        XCTAssertFalse(ascentLevels(back).contains(.critical), "반증된 치명이 돌아오는 틱에 되살아났다")
        // 다이브 초기화는 이어 갈 속도와 '모른 틱' 표식을 버린다.
        let (g, setG) = engine()
        var v = 0
        func tickG(_ i: CoreEngineInput) -> CoreEngineOutput { v += 1; setG(Double(v)); return g.tick(input: i) }
        for _ in 0..<3 { _ = tickG(input(calcDepth: 30, sparse: -0.3, pair: -0.3, age: 1, seconds: 100 + v)) }
        _ = tickG(input(calcDepth: 30, sparse: 0, held: true, pair: -0.3, age: 7, seconds: 100 + v))
        g.reset()
        g.resetAscentRate(initialDepth: 30)
        let afterReset = tickG(input(calcDepth: 30, sparse: nil, age: 1, seconds: 100 + v))
        XCTAssertTrue(ascentLevels(afterReset).isEmpty, "초기화가 이어 갈 속도를 남겼다")
        XCTAssertFalse(afterReset.ascentRateUnknown, "초기화가 '모른 틱' 표식을 남겼다")
    }

    // 촘촘한(CoreMotion) 구간에서 측정이 끊겨도 ASC RATE는 0이 아니라 '--'다 — 물속에서만. 수면 근처·다이브 밖은 종전대로 읽는다.
    func testADenseStreamThatStopsUnderWaterReadsAsUnknownButNotAtTheSurface() async {
        func out(depth: Double, diving: Bool = true, unknown: Bool = true) -> CoreEngineOutput {
            let (e, setTime) = engine()
            setTime(1)
            return e.tick(input: input(calcDepth: depth, sparse: nil, held: unknown, seconds: 101, diving: diving))
        }
        let deep = out(depth: 6.5)
        XCTAssertTrue(deep.ascentRateUnknown, "물속에서 측정이 끊겼는데 ASC RATE가 0으로 읽힌다 — 정지한 수심의 차분이 속도 0이 된다")
        XCTAssertFalse(deep.ascentRateIsMeasuredPair, "촘촘한 구간의 틱 차분을 측정 쌍으로 표시한다")
        XCTAssertFalse(out(depth: 1.2).ascentRateUnknown, "수면 근처(≤ 재하강 문턱)에서 '--'로 읽힌다 — 출수 직후의 수심 없는 보고는 정상이다")
        XCTAssertFalse(out(depth: 0.3).ascentRateUnknown)
        XCTAssertFalse(out(depth: 6.5, diving: false).ascentRateUnknown, "다이브 밖에서 '--'로 읽힌다")
        XCTAssertFalse(out(depth: 6.5, unknown: false).ascentRateUnknown)
        XCTAssertTrue(out(depth: .nan).ascentRateUnknown, "깊이를 모르는 값은 깊다고 본다(DecoReadingsValidity와 같은 규칙)")
    }

    func testTheMeasuredPairFlagsAndUnknownFlagsOfTheOutput() async {
        let (e, setTime) = engine()
        setTime(1)
        let tick = e.tick(input: input(calcDepth: 30, sparse: nil, seconds: 101))
        XCTAssertFalse(tick.ascentRateIsMeasuredPair)
        XCTAssertFalse(tick.ascentRateUnknown)
        setTime(2)
        let pair = e.tick(input: input(calcDepth: 30, sparse: -0.1, pair: -0.1, seconds: 102))
        XCTAssertTrue(pair.ascentRateIsMeasuredPair)
        XCTAssertFalse(pair.ascentRateUnknown)
        setTime(3)
        let held = e.tick(input: input(calcDepth: 30, sparse: 0, held: true, pair: -0.1, age: 7, seconds: 103))
        XCTAssertTrue(held.ascentRateIsMeasuredPair)
        XCTAssertTrue(held.ascentRateUnknown)
    }

    // MARK: - [1] 프레젠테이션

    private func present(_ p: PresentationThrottle, mpm: Double, pair: Bool = false, unknown: Bool = false) {
        p.update(displayDepth: 20, maxDepth: 30, avgDepth: 18, ascentRate: mpm, ndl: 99, ceiling: 0, decoRequired: false,
                 diveSeconds: 600, temperature: 20, heartRate: 80, safetyStopSeconds: 0, safetyStopRequired: false,
                 safetyStopCompleted: false, showSafetyStopOverlay: false, phase: .diving, ppo2: 0.7, sensorFreshness: .live,
                 alarmBanner: .idle, activeAlarms: [], ascentRateIsMeasuredPair: pair, ascentRateUnknown: unknown)
    }

    func testThePresentationPublishesAMeasuredPairDirectlyAndZeroesWhenUnknown() async {
        // 종전: EMA — 18 m/min 쌍이 5.4 · 9.7 · 12.8…로 올라가며 실제보다 낮게 읽힌다.
        let ema = PresentationThrottle()
        present(ema, mpm: -18)
        XCTAssertEqual(ema.ascentRateDisplay, -18 * DiveThresholds.ascentRateDisplayEMA, accuracy: 1e-9, "시나리오 불성립: EMA 경로가 바뀌었다")
        // 측정 쌍은 그대로 표시한다.
        let direct = PresentationThrottle()
        present(direct, mpm: -18, pair: true)
        XCTAssertEqual(direct.ascentRateDisplay, -18, accuracy: 1e-9)
        XCTAssertFalse(direct.ascentRateUnknown)
        // 속도를 모르면 꼬리 없이 0이고 알린다.
        present(direct, mpm: 0, pair: true, unknown: true)
        XCTAssertEqual(direct.ascentRateDisplay, 0, accuracy: 1e-12, "속도를 모를 때 지난 값의 꼬리가 남았다")
        XCTAssertTrue(direct.ascentRateUnknown)
        // 다음 쌍은 그 값에서 시작한다(옛 꼬리가 섞이지 않는다).
        present(direct, mpm: -6, pair: true)
        XCTAssertEqual(direct.ascentRateDisplay, -6, accuracy: 1e-9)
        XCTAssertFalse(direct.ascentRateUnknown)
        direct.reset()
        XCTAssertFalse(direct.ascentRateUnknown)
    }

    // MARK: - [3] SENSOR DELAY 쿨다운 없음

    private func alarmInput(status: SensorStatus, t: Int, age: Double = 0) -> AlarmInput {
        var input = AlarmInput()
        input.depth = 18; input.calcDepth = 18; input.bypassSnapDepth = 18
        input.isDiving = true; input.phase = .diving
        input.diveSeconds = 100 + t; input.maxDepthReached = 18
        input.sensorStatus = status
        input.depthDeliveryAge = age
        return input
    }

    // 20 s 배달: 배달 뒤 6 s부터 낡음 — 칩(SENSOR DELAY 규칙)이 **모든** 주기에서 배달 뒤 8 s 안에 선다(종전: 두 번째 주기부터 13 s).
    func testTheDelayChipRisesWithinEightSecondsOfEveryDelivery() async {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var riseAges: [Int] = []
        var wasActive = false
        for t in 1...200 {
            now = start.addingTimeInterval(Double(t))
            let age = t % 20
            engine.tick(alarmInput(status: age >= 6 ? .stale : .normal, t: t, age: Double(age)))
            let active = engine.activeAlarms.contains { $0.type == .sensor && $0.level == .caution }
            if active, !wasActive { riseAges.append(age) }
            wasActive = active
        }
        XCTAssertGreaterThanOrEqual(riseAges.count, 8, "시나리오 불성립: 칩이 주기마다 서지 않았다 \(riseAges)")
        for age in riseAges { XCTAssertLessThanOrEqual(age, 8, "칩이 배달 뒤 \(age) s에 섰다 — 쿨다운이 다음 주기를 막는다(\(riseAges))") }
    }

    func testTheContinuationWiringInTheEngine() throws {
        let core = SourceContractText.compact(try source("watch Watch App/DiveCoreEngine.swift"))
        XCTAssertTrue(core.contains("ascentRate = heldAlarmRateMps ?? 0.0 ascentRateRaw = 0.0 publishesNoRate = true"),
                      "모른 틱이 속도 EMA를 유지한 경보의 속도에서 이어 가지 않거나, 표시·기록 속도를 0으로 내보내지 않는다")
        XCTAssertTrue(core.contains("previousTickUsedMeasuredPair = true previousTickRateUnknown = input.ascentRateUnknown } else {"),
                      "측정 속도 틱이 '모른 틱이었다'를 다음 틱에 남기지 않는다")
        XCTAssertTrue(core.contains("let continuing = previousTickUsedMeasuredPair if continuing && previousTickRateUnknown { publishesNoRate = true; rateUnknown = true } rawRate = continuing ? ascentRate : tickRate"),
                      "모른 틱 바로 다음의 틱 차분 틱이 모른다고 알리지 않거나, 이어 가는 속도에서 시작하지 않는다")
        XCTAssertTrue(core.contains("ascentRate: publishesNoRate ? 0.0 : ascentRate, ascentRateRaw: publishesNoRate ? 0.0 : ascentRateRaw,"),
                      "모른 틱의 표시·기록 속도가 0이 아니다")
        XCTAssertTrue(core.contains("ascentRateUnknown: input.isDiving && rateUnknown && !(input.calcDepth <= DiveThresholds.reDescentDepth)"))
        XCTAssertEqual(core.components(separatedBy: "previousTickRateUnknown = false").count - 1, 4, "'모른 틱' 표식이 선언·돌아오는 틱·reset·resetAscentRate 넷에서 비워지지 않는다")
        XCTAssertFalse(core.contains("previousHeldAlarmRateMps"), "한 틱짜리 경보 이어 가기가 남아 있다 — EMA가 이어 간다")
    }

    func testTheDelayRuleHasNoCooldownAndKeepsItsHapticLimit() throws {
        let src = SourceContractText.compact(try source("watch Watch App/AlarmEngine.swift"))
        XCTAssertTrue(src.contains("sustainSeconds: 3, hysteresisMargin: 0.0, cooldownSeconds: 0, message: \"alarm.sensor_delay\".localized, hapticPattern: .single"),
                      "SENSOR DELAY 규칙에 쿨다운이 남아 있다")
        XCTAssertTrue(src.contains("sustainSeconds: Self.sensorLostSustainTicks, hysteresisMargin: 0.0, cooldownSeconds: 15, message: \"alarm.sensor_lost\".localized"),
                      "SENSOR LOST 규칙이 바뀌었다")
        XCTAssertEqual(AlarmEngine.sensorDelayHapticMinInterval, 60)
    }

    // MARK: - [4] 밀려난 치명 반복 햅틱

    // 천장 위반(치명 반복)과 센서 상실(치명 반복)이 같은 박자로 돌아도 센서 상실의 진동은 영영 삼켜지지 않는다.
    // 종전: 센서 상실의 반복 기준 시각이 큐에 넣을 때 찍혀, 같은 3 s 박자의 천장 위반이 매번 이겼다(진동 0회).
    func testASensorLostRepeatIsNotSwallowedByAPhaseLockedCeilingRepeat() async {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var lostHaptics: [Int] = []
        var ceilingHaptics: [Int] = []
        for t in 1...90 {
            now = start.addingTimeInterval(Double(t))
            // 천장 위반이 먼저(t=1) 서고 센서 상실이 t=2에 서서 두 규칙이 같은 틱(t=2)에 켜진다 — 이후 반복이 같은 박자로 겹친다.
            var input = alarmInput(status: t >= 2 ? .unavailable : .normal, t: t, age: 40)
            input.decoRequired = true
            input.ceiling = 6          // 수심 3 m는 천장 위 — 천장 위반(치명 반복)
            input.depth = 3; input.calcDepth = 3; input.bypassSnapDepth = 3
            engine.tick(input)
            for h in engine.hapticQueue {
                if h.alarmType == .sensor && h.level == .critical { lostHaptics.append(t) }
                if h.alarmType == .deco && h.level == .critical { ceilingHaptics.append(t) }
            }
        }
        XCTAssertGreaterThanOrEqual(ceilingHaptics.count, 20, "시나리오 불성립: 천장 위반 반복 진동이 돌지 않았다")
        XCTAssertGreaterThanOrEqual(lostHaptics.count, 10, "SENSOR LOST 진동이 \(lostHaptics.count)회뿐이다 — 같은 박자의 천장 위반 반복이 삼킨다(\(lostHaptics))")
    }

    // MARK: - [5] 깊은 수심원 경고

    // 2.2.2(160)로 의도적으로 바꾼 기대값: 종전에는 '일상 배달 주기 상한'(routineCadenceBoundSeconds = 25 s)을 SENSOR DELAY 두 번째 햅틱의 상한
    //   (AlarmEngine.sensorDelayEpisodeEscalationAge)과 묶어, 20 s 주기로 흐르는 HK 스트림을 '수심원 없음'으로 알리지 않았다. 지금은 CoreMotion이 멈춘 뒤
    //   HK가 한 번이라도 오면 이 알림의 일이 아니고(느려진 배달은 SENSOR DELAY·LOST가 맡는다), 기다림은 SENSOR LOST의 HK 한계 하나다 —
    //   그래서 그 상수와 두 상한의 묶음은 지웠다. 20 s 주기 스트림을 알리지 않는다는 성질 자체는 아래에서 그대로 확인한다.
    func testASlowButFlowingHealthKitStreamIsNotAnnouncedAsNoDepth() {
        func fire(primary: TimeInterval, cmAge: TimeInterval, sinceSample: TimeInterval, pumps: Int = 4) -> Bool {
            DeepSourceWarning.shouldFire(.init(context: .init(scubaDiving: true, freediveDepthDip: false), hkPrimarySeconds: primary,
                                               secondsSinceCMLiveDepth: cmAge, secondsSinceHKSample: sinceSample, workoutActive: false,
                                               pumpRequeriesSincePrimary: pumps, alreadyFired: false, cmSupplyingDepth: false))
        }
        // 20 s 주기로 흐르는 스트림: CM이 멈춘 지 40~100 s 어디서 보아도 마지막 샘플은 20 s 안이다 — 알리지 않는다.
        for cmAge in stride(from: 12.0, through: 300, by: 4) {
            let sinceSample = cmAge.truncatingRemainder(dividingBy: 20)   // 첫 값이 CM이 멈춘 직후에 오고 그 뒤 20 s마다
            XCTAssertFalse(fire(primary: cmAge + 8, cmAge: cmAge, sinceSample: sinceSample),
                           "20 s 주기로 흐르는 HK 스트림에 알렸다(CM 정지 \(cmAge) s 뒤)")
        }
        // 25 s를 넘겨 드문 스트림도(24~28 s 주기), CM이 멈춘 뒤 한 번이라도 왔다면 이 알림의 일이 아니다.
        XCTAssertFalse(fire(primary: 200, cmAge: 120, sinceSample: 27))
        XCTAssertFalse(fire(primary: 200, cmAge: 120, sinceSample: 119))
        // 이번 침묵 동안 HK가 한 번도 오지 않았다(아주 큰 값 · 앞 구간의 낡은 값)면 30 s에 알린다 — 진짜 '새 수심 없음'은 늦어지지 않는다.
        XCTAssertTrue(fire(primary: 200, cmAge: 30, sinceSample: 1_000_000))
        XCTAssertTrue(fire(primary: 200, cmAge: 30, sinceSample: .nan), "NaN 나이는 받지 않은 것으로 본다")
        XCTAssertTrue(fire(primary: 200, cmAge: 31, sinceSample: 200), "앞 구간(CM이 멈추기 전)의 HK 도착이 이번 침묵을 지운다")
        // 다른 조건은 그대로.
        XCTAssertFalse(fire(primary: 200, cmAge: 29.9, sinceSample: 1_000_000))
        XCTAssertFalse(fire(primary: 200, cmAge: 30, sinceSample: 1_000_000, pumps: 2))
        // 상한이 지워졌음을 고정한다: 일상 주기 상한과 8 s 대기를 되살리는 상수가 없다.
        XCTAssertEqual(DeepSourceWarning.silenceSeconds, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter)
    }
}
