//
//  SparseAscentBaselineTests.swift
//  watch Watch AppTests
//
//  상승 경보의 원천 선택 — 실제 DepthFilter · processDepthTick의 EMA·스파이크 단계 · DiveCoreEngine · AlarmEngine 재생.
//   [1] HealthKit이 수심이면 속도는 HK 측정끼리 **정확히 9 s** 앞(두 측정 사이 선형 보간)과 잰다: 손목 한 번이 경고를 세우지 않고, 진짜 18 m/min 상승은
//       배달 주기와 무관하게 약 9 s + 2틱 안에 치명을 낸다(주기가 길어질수록 느려지되 단조롭다).
//   [2] CoreMotion이 수심이면 종전(157)의 틱 차분이다 — 측정이 한두 번 빠지거나 한참 늦어도 원천이 바뀌지 않아, 6.6 m 안의 급상승 경보는 157과 같다.
//   [3] HK → CM 전환(6.6 m 통과): 3 s 동안 HK 구간의 판독, 그 뒤 틱 차분. HK가 CM보다 0.3 m 깊어도 정상 상승이 경고·치명을 내지 않는다.
//   [4] 한계 대역: 고정된 CM 값을 이기는 HK는 고정의 첫 측정 이후에 잰 것이어야 한다. 스파이크 거부는 시간으로도 끝나고, 디버그 수심은 반복이 아니다.
//   한계 대역의 수심·상승속도 인수 기준(A1~A5)은 LimitBandSourceTests가 센다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SparseAscentBaselineTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func hkRate(_ samples: [(Double, Double)]) -> Double? {
        var r = SparseAscentRate()
        for (t, d) in samples { r.noteHKMeasurement(depth: d, measuredAt: t0.addingTimeInterval(t), arrivedAt: t) }
        r.noteHKOwnsDepth()
        return r.reading(now: samples.last?.0 ?? 0, depthHeld: false).rateMps
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - [1] HealthKit이 수심: 정확히 9 s 앞과 잰다

    func testTheBaselineIsAtLeastTheStaleThreshold() {
        XCTAssertGreaterThanOrEqual(SparseAscentRate.baselineSeconds, DepthAvailabilityPolicy.staleAfter,
                                    "오너 결정: 기준 간격은 최소 staleAfter(5 s)다")
        // 7.5 m/min 상승 + 손목 0.6 m 한 번이 경고 문턱(12 m/min) 아래에 머무는 최소 간격(위 산식) — 상수가 그보다 짧으면 경고가 선다.
        let worstCaseMpm = 7.5 + 0.6 * 60 / SparseAscentRate.baselineSeconds
        XCTAssertLessThan(worstCaseMpm, DiveThresholds.ascentAlarmWarningMpm,
                          "기준 간격이 짧아 7.5 m/min 상승 + 손목 0.6 m가 경고로 읽힌다(\(worstCaseMpm) m/min)")
        XCTAssertEqual(SparseAscentRate.handoffSeconds, 3)
    }

    func testTheRateIsMeasuredOverExactlyTheBaselineByInterpolation() {
        // (이름, 측정 열 [(초, 수심)], 기대 속도 m/s)
        let rows: [(String, [(Double, Double)], Double)] = [
            ("3 s 계단에서 손목 0.6 m — 정확히 9 s 앞과 잰다", [(0, 15), (3, 15), (6, 15), (9, 15), (12, 14.4)], -0.6 / 9),
            ("2 s 계단 — 종전(10 s 앞 측정)과 달리 정확히 9 s 앞(보간)", [(0, 15), (2, 15), (4, 15), (6, 15), (8, 15), (10, 15), (12, 14.4)], -0.6 / 9),
            ("20 s 배달은 바로 앞 측정과의 평균 — 종전과 같다", [(0, 30), (20, 27.5), (40, 25)], -2.5 / 20),
            ("기준 간격만큼 앞선 측정이 없으면 가장 오래된 측정", [(0, 15), (3, 14.5)], -0.5 / 3),
            ("진짜 18 m/min 상승은 쌍이 길어져도 18 m/min이다", [(0, 30), (3, 29.1), (6, 28.2), (9, 27.3), (12, 26.4)], -0.3),
            ("8.9 s 배달의 진짜 18 m/min 상승 — 두 배달 전(17.8 s)이 아니라 정확히 9 s 앞과 잰다",
             [(0, 30), (8.9, 28.664), (17.8, 26.992)], (26.992 - (30 + (28.664 - 30) * (8.8 / 8.9))) / 9),
        ]
        for (name, samples, expected) in rows {
            XCTAssertEqual(hkRate(samples) ?? .nan, expected, accuracy: 1e-9, name)
        }
    }

    // 손목을 든 쌍 하나(종전 식: 바로 앞 측정과의 Δ)는 2~3 s 간격에서 15 m/min을 넘는다 — 시나리오가 결함을 실제로 만든다는 대조.
    func testTheControlSinglePairRuleWouldHaveReadItAsACritical() {
        let samples: [(Double, Double)] = [(0, 15), (2, 15), (4, 15), (6, 15), (8, 14.4)]
        let last = samples[samples.count - 1], prev = samples[samples.count - 2]
        let singlePairMpm = -(last.1 - prev.1) / (last.0 - prev.0) * 60
        XCTAssertGreaterThanOrEqual(singlePairMpm, DiveThresholds.ascentAlarmCriticalMpm, "시나리오 불성립")
        let baselineMpm = -(hkRate(samples) ?? 0) * 60
        XCTAssertLessThan(baselineMpm, DiveThresholds.ascentAlarmCautionMpm + 4, "기준 간격이 손목 한 번을 막지 못했다")
        XCTAssertLessThan(baselineMpm, DiveThresholds.ascentAlarmWarningMpm)
    }

    // 시나리오: 25 m에서 가만히 있거나 `rate`로 오르는 다이버. 20 s마다 손목을 `peak` m 들었다 내린다(위로 1 s, 아래로 1 s).
    // HK는 펌프 주기(2·3 s)로 `lag` 묵은 값을 준다. 6.6 m 아래라 CoreMotion은 수심 없는 보고만 한다.
    private func wristScenario(rateMpm: Double, peak: Double, cadence: Double, lag: Double, phase: Double, pulseOffset: Double)
        -> (inout DepthReplayModel, Double) -> Void {
        let top = 25.0
        func bump(_ t: Double) -> Double {
            var total = 0.0
            for k in 0..<5 {
                let apex = 31 + 20 * Double(k) + pulseOffset
                total += peak * max(0, 1 - abs(t - apex))
            }
            return total
        }
        func reading(_ t: Double) -> Double { top - max(0, t) * rateMpm / 60 - bump(t) }
        return { model, t in
            if abs(t - t.rounded()) < 1e-9 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
            let k = ((t - phase) / cadence).rounded()
            if t >= phase + lag - 1e-9, abs(t - phase - k * cadence) < 1e-9 {
                model.hk(depth: reading(t - lag), measuredAt: t - lag, at: t)
            }
        }
    }

    func testAWristRaiseAtThePumpCadenceRaisesNoAscentWarningOrCritical() async {
        var worstOldPairMpm = 0.0
        var runs = 0
        for rate in [0.0, 6.0, 7.5] {
            for peak in [0.3, 0.6] {
                for cadence in [2.0, 3.0] {
                    for lag in [0.0, 1.0] {
                        for phase in [0.0, cadence / 2] {
                            for pulseOffset in [0.0, 1.0, 2.0] {
                                let label = "상승 \(rate) m/min · 손목 \(peak) m · 배달 \(cadence) s · 지연 \(lag) s · 위상 \(phase) · 펄스 \(pulseOffset)"
                                let deliver = wristScenario(rateMpm: rate, peak: peak, cadence: cadence, lag: lag,
                                                            phase: phase, pulseOffset: pulseOffset)
                                // 종전 식의 대조 — 수락한 측정 쌍마다 바로 앞 측정과의 속도.
                                var pairsRate = 0.0
                                let r = EngineAscentReplay.run(seconds: 130, measuredRate: true) { model, t in
                                    let before = model.acceptedMeasurements.count
                                    deliver(&model, t)
                                    if model.acceptedMeasurements.count > before, before > 0 {
                                        let a = model.acceptedMeasurements[before - 1], b = model.acceptedMeasurements[before]
                                        if b.measuredAt - a.measuredAt > 1.5 {
                                            pairsRate = max(pairsRate, -(b.depth - a.depth) / (b.measuredAt - a.measuredAt) * 60)
                                        }
                                    }
                                }
                                worstOldPairMpm = max(worstOldPairMpm, pairsRate)
                                runs += 1
                                XCTAssertEqual(r.count(.critical), 0, "\(label): 손목 한 번에 상승 치명이 \(r.activations[.critical] ?? []) 초에 섰다")
                                XCTAssertEqual(r.count(.warning), 0, "\(label): 손목 한 번에 상승 경고가 \(r.activations[.warning] ?? []) 초에 섰다")
                                if rate == 0 {
                                    XCTAssertEqual(r.count(.caution), 0, "\(label): 가만히 있는데 상승 주의가 \(r.activations[.caution] ?? []) 초에 섰다")
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(runs, 144)
        XCTAssertGreaterThanOrEqual(worstOldPairMpm, DiveThresholds.ascentAlarmCriticalMpm,
                                    "시나리오 불성립: 종전 식(바로 앞 측정과의 쌍)도 손목 한 번을 치명으로 읽지 않았다 — \(worstOldPairMpm) m/min")
    }

    // 진짜 18 m/min 상승은 배달 주기와 무관하게 약 9 s + 2틱 안에 치명을 낸다. 한도: 기준 시각이 상승 시작을 지나야(7.5 s) 쌍이 15 m/min에 닿고
    // 그 값은 다음 배달까지 간다 — 시작 + 7.5 s 뒤의 첫 배달(최대 주기 하나 뒤) + 2틱 + 지연. 주기 9 s 이상은 바로 앞 측정과의 평균이라 상승이 주기의
    // 5/6를 채워야 한다(20 s는 종전과 같다). 단조롭다: 8.9 s가 10 s보다 늦지 않다(종전: 두 배달 전과 재서 8.9 s가 10 s보다 6 s 늦었다).
    func testARealEighteenMetrePerMinuteAscentRaisesTheCriticalWithinTheBaseline() async {
        let startAscentAt = 20.0
        var worstByCadence: [Double: Double] = [:]
        for cadence in [2.0, 3.0, 5.0, 8.0, 8.9, 10.0, 20.0] {
            // 한도(초): 쌍이 15 m/min에 닿는 상승 시간 + 첫 배달까지 최대 한 주기 + 2틱 + 지연.
            let reach = cadence >= SparseAscentRate.baselineSeconds ? 15.0 / 18.0 * cadence : 15.0 / 18.0 * SparseAscentRate.baselineSeconds
            for lag in [0.0, 2.0] {
                for phase in [0.0, 0.3, 0.7] {
                    let deliver: (inout DepthReplayModel, Double) -> Void = { model, t in
                        func truth(_ x: Double) -> Double { max(8, 30 - max(0, x - startAscentAt) * 18 / 60) }
                        if abs(t - t.rounded()) < 1e-9 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
                        let k = ((t - phase) / cadence).rounded()
                        if t >= phase + lag - 1e-9, abs(t - phase - k * cadence) < 1e-9 { model.hk(depth: truth(t - lag), measuredAt: t - lag, at: t) }
                    }
                    let r = EngineAscentReplay.run(seconds: 110, measuredRate: true, deliver: deliver)
                    let first = (r.activations[.critical] ?? []).first.map { Double($0) - startAscentAt }
                    let label = "배달 \(cadence) s · 지연 \(lag) s · 위상 \(phase)"
                    XCTAssertNotNil(first, "\(label): 18 m/min 상승에 치명이 서지 않았다")
                    let limit = reach + cadence + 2.0 + lag + 0.5
                    XCTAssertLessThanOrEqual(first ?? 999, limit, "\(label): 치명이 상승 시작 \(first ?? 999) s 뒤에 섰다(한도 \(limit) s)")
                    XCTAssertEqual(r.loggedMaxAscentMpm(), 18, accuracy: 0.5, "\(label): 기록 최대가 실제 18 m/min이 아니다")
                    worstByCadence[cadence] = max(worstByCadence[cadence] ?? 0, first ?? 999)
                }
            }
        }
        // 단조: 주기가 길수록 늦어지되 한 주기 안에서만. 8.9 s가 10 s보다 6 s나 늦던 비단조성이 없다.
        XCTAssertLessThanOrEqual(worstByCadence[8.9] ?? 999, (worstByCadence[10.0] ?? 0) + 0.5,
                                 "8.9 s 배달의 최악이 10 s 배달보다 늦다(기준이 두 배달 전으로 밀렸다) — \(worstByCadence)")
        XCTAssertLessThanOrEqual(worstByCadence[2.0] ?? 999, 13.0)
        XCTAssertLessThanOrEqual(worstByCadence[5.0] ?? 999, 17.0)
    }

    // 상승 경보가 서 있는 동안의 기록 최대는 쌍의 속도다 — 쌍을 길게 재도 평균이 아니라 측정 쌍의 값이다.
    func testALongBaselineKeepsTheLoggedMaximumAtTheTrueRate() async {
        let r = EngineAscentReplay.run(seconds: 100, measuredRate: true) { model, t in
            func truth(_ x: Double) -> Double { max(8, 30 - max(0, x - 20) * 12 / 60) }
            if abs(t - t.rounded()) < 1e-9 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
            let k = (t / 3).rounded()
            if abs(t - k * 3) < 1e-9 { model.hk(depth: truth(t), measuredAt: t, at: t) }
        }
        XCTAssertEqual(r.loggedMaxAscentMpm(), 12, accuracy: 0.5)
        XCTAssertEqual(r.count(.critical), 0)
        XCTAssertGreaterThanOrEqual(r.count(.warning), 1)
    }

    // MARK: - [2] CoreMotion이 수심: 종전(157)의 틱 차분 — 측정이 빠져도 모드가 바뀌지 않는다

    // 5 m에서 가만히 있다가 `rateMpm`으로 오르는 CoreMotion 전용 물. 측정이 `dropAt`에서 `dropSeconds`동안 빠진다(수심 없는 보고도 오지 않는다).
    private func cmOnlyScenario(rateMpm: Double, startAt: Double, cmPeriod: Double, dropAt: Double?, dropSeconds: Double)
        -> (inout DepthReplayModel, Double) -> Void {
        func truth(_ t: Double) -> Double { max(0.6, 5.0 - max(0, t - startAt) * rateMpm / 60) }
        return { model, t in
            let k = (t / cmPeriod).rounded()
            guard abs(t - k * cmPeriod) < 1e-9 else { return }
            if let dropAt, t > dropAt + 1e-9, t < dropAt + dropSeconds - 1e-9 { return }
            model.cm(depth: truth(t), state: .submergedDeep, at: t)
        }
    }

    // 한 번의 CM 누락(1 Hz에서 2 s 틈, 3.3 Hz에서 1.8 s 틈)이 급상승의 첫 1~2 s에 겹쳐도 경보는 종전과 같다 — 모드가 틈새 크기로 바뀌어
    // 9 s 기준(대부분 정지 구간)에 묶이고 5 s 동안 붙잡히는 일이 없다. 측정 속도 경로(.measured)와 틱 차분 경로가 **같다**.
    func testAMissingCoreMotionSampleDoesNotDelayARunawayAscent() async {
        var runs = 0
        for rate in [18.0, 30.0] {
            for cmPeriod in [1.0, 0.3] {
                for (dropSeconds, offsets) in [(cmPeriod == 1.0 ? 2.0 : 1.8, Array(stride(from: -3.0, through: 3.0, by: 1.0))), (4.0, [-2.0, 0.0, 1.0])] {
                    for offset in offsets {
                        let start = 20.0
                        let deliver = cmOnlyScenario(rateMpm: rate, startAt: start, cmPeriod: cmPeriod, dropAt: start + offset, dropSeconds: dropSeconds)
                        let measured = EngineAscentReplay.run(seconds: 50, measuredRate: true, deliver: deliver)
                        let control = EngineAscentReplay.run(seconds: 50, measuredRate: false, deliver: deliver)
                        runs += 1
                        let label = "상승 \(rate) m/min · CM \(cmPeriod) s · 누락 \(dropSeconds) s @ 시작 \(offset >= 0 ? "+" : "")\(offset) s"
                        XCTAssertEqual(measured.activations, control.activations, "\(label): CoreMotion 구간의 경보가 종전(틱 차분)과 다르다 — 모드가 틈새를 따른다")
                        let first = (measured.activations[.critical] ?? []).first.map { Double($0) - start }
                        XCTAssertNotNil(first, "\(label): 급상승에 치명이 서지 않았다")
                        // 한도는 짧은 누락(≤ 2 s)에만 건다 — 4 s의 완전한 공백이 시작과 겹치면 누구도 더 일찍 알 수 없다(위에서 종전과 같음을 이미 확인했다).
                        if dropSeconds <= 2.0 {
                            XCTAssertLessThanOrEqual(first ?? 999, rate >= 30 ? 6.0 : 8.0, "\(label): 치명이 시작 \(first ?? 999) s 뒤에 섰다")
                        }
                        XCTAssertEqual(measured.ascentRateMpmBySecond, control.ascentRateMpmBySecond, "\(label): ASC RATE가 종전 경로와 다르다")
                    }
                }
            }
        }
        XCTAssertEqual(runs, 4 * (7 + 3))
    }

    // MARK: - [3] 한계 대역과 HK → CM 전환

    // 12 m에서 30 s 머문 뒤 `rateMpm`으로 5 m까지 올라가 머문다. CM은 6.6 m 안에서 `cmPeriod`마다 실제 수심을 준다. HK는 3 s마다 `lag` 묵은 값을 준다 —
    // 마지막 HK 측정이 첫 CM 측정 직전에 잰 것일 때(위상·지연의 모든 조합)가 전환의 위험 구간이다. `hkOffset`은 두 출처의 편차(HK가 더 깊다)다.
    private func handoffScenario(rateMpm: Double, lag: Double, phase: Double, hkOffset: Double, mapping: ReplayCMStateMapping,
                                 cmPeriod: Double = 1.0, boltAtDepth: Double? = nil, boltRateMpm: Double = 0)
        -> (inout DepthReplayModel, Double) -> Void {
        // boltAtDepth: 이 수심에 닿은 뒤에는 boltRateMpm으로 오른다(급상승).
        let boltTime: Double? = boltAtDepth.map { 30 + (12.0 - $0) / (rateMpm / 60) }
        func truth(_ t: Double) -> Double {
            if let boltTime, t > boltTime {
                let atBolt = 12.0 - (boltTime - 30) * rateMpm / 60
                return max(0.6, atBolt - (t - boltTime) * boltRateMpm / 60)
            }
            return max(5.0, 12.0 - max(0, t - 30) * rateMpm / 60)
        }
        return { model, t in
            let k = (t / cmPeriod).rounded()
            if abs(t - k * cmPeriod) < 1e-9 {
                let d = truth(t)
                if d <= 6.6 { model.cm(depth: d, state: mapping.state(forDepth: d), at: t) }
                else if abs(t - t.rounded()) < 1e-9 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
            }
            let hk = ((t - phase) / 3).rounded()
            if t >= phase + lag - 1e-9, abs(t - phase - hk * 3) < 1e-9 {
                model.hk(depth: truth(t - lag) + hkOffset, measuredAt: t - lag, at: t)
            }
        }
    }

    // HK가 CM보다 최대 0.3 m 깊어도(HK 위상 · 지연 · CM 상태 매핑 · CM 주기 · 보간 10 Hz/4 Hz의 모든 조합) 8.5~9.5 m/min 정상 상승이 6.6 m 전환에서
    // 경고·치명을 내지 않는다 — 전환의 HK 계단과 CM 값의 교대, 필터가 마지막 계단을 따라가는 동안의 틱 차분이 속도로 읽히지 않는다.
    func testTheBandExitHandoffRaisesNoAscentWarningOrCriticalEvenWhenHealthKitReadsDeeper() async {
        var runs = 0
        for rate in [8.5, 9.5] {
            for mapping in ReplayCMStateMapping.allCases {
                for lag in [0.0, 0.5, 1.0, 1.5] {
                    for step in 0..<6 {
                        let phase = Double(step) / 6 * 3
                        for hkOffset in [0.0, 0.1, 0.3] {
                            for (cmPeriod, hz) in [(1.0, 10.0), (0.3, 4.0)] {
                                let r = EngineAscentReplay.run(seconds: 110, measuredRate: true, interpolationHz: hz,
                                                               deliver: handoffScenario(rateMpm: rate, lag: lag, phase: phase, hkOffset: hkOffset,
                                                                                        mapping: mapping, cmPeriod: cmPeriod))
                                runs += 1
                                let label = "상승 \(rate) · \(mapping) · 지연 \(lag) · HK 위상 \(phase) · HK 편차 \(hkOffset) · CM \(cmPeriod) s · 보간 \(hz) Hz"
                                XCTAssertEqual(r.count(.critical), 0, "\(label): 6.6 m 전환에서 치명이 \(r.activations[.critical] ?? []) 초에 섰다")
                                XCTAssertEqual(r.count(.warning), 0, "\(label): 6.6 m 전환에서 경고가 \(r.activations[.warning] ?? []) 초에 섰다")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(runs, 2 * 2 * 4 * 6 * 3 * 2)
    }

    // 6 m 정지에서 CM 값이 그대로 되풀이되고 HK가 조금 더 깊게 읽혀도(값이 양자화되고 출처 편차가 있다) 속도는 HK 측정이 계속 갱신한다 —
    // 마지막 쌍의 속도가 살아 있는 값으로 얼어붙어 정지 중에 상승 경고가 끝까지 서 있지 않는다.
    func testAHoverWithAPinnedCoreMotionValueAndADeeperHealthKitValueRaisesNoLasting() async {
        for pegged in [6.0, 6.2] {
            for (cadence, lag) in [(2.0, 0.2), (3.0, 0.2), (2.5, 1.0)] {
                for arrivalRate in [13.0, 16.0] {
                    // 12 m에서 arrivalRate로 올라 6.2 m 정지(CM은 maximumDepth 이상이면 값이 고정된다 — 6.0 m는 한계, 6.2 m는 양자화).
                    func truth(_ t: Double) -> Double { max(6.2, 12.0 - max(0, t - 10) * arrivalRate / 60) }
                    let r = EngineAscentReplay.run(seconds: 160, measuredRate: true) { model, t in
                        if abs(t - t.rounded()) < 1e-9 {
                            let d = truth(t)
                            if d <= 6.6 { model.cm(depth: d <= 6.2 ? pegged : d, state: .pastMaxDepth, at: t) }
                            else { model.cm(depth: nil, state: .sensorDepthError, at: t) }
                        }
                        let k = (t / cadence).rounded()
                        if t >= lag, abs(t - k * cadence) < 1e-9 { model.hk(depth: truth(t - lag) + 0.04, measuredAt: t - lag, at: t) }
                    }
                    let stopAt = 10 + (12.0 - 6.2) / (arrivalRate / 60)
                    let lateWarnings = (r.activations[.warning] ?? []) + (r.activations[.critical] ?? [])
                    let label = "고정 \(pegged) m · HK \(cadence) s · 지연 \(lag) · 도착 속도 \(arrivalRate)"
                    XCTAssertTrue(lateWarnings.allSatisfy { Double($0) < stopAt + 14 },
                                  "\(label): 정지 \(Int(stopAt)) s 뒤에도 상승 경고·치명이 \(lateWarnings.filter { Double($0) >= stopAt + 14 }) 초에 섰다")
                    // 정지의 마지막 30 s는 ASC RATE가 0 근처다(얼어붙은 -13 m/min이 아니다).
                    for second in Int(stopAt + 30)..<150 {
                        XCTAssertGreaterThan(r.ascentRateMpmBySecond[second] ?? -99, -3, "\(label): \(second) s의 ASC RATE가 \(r.ascentRateMpmBySecond[second] ?? 0) m/min으로 얼어붙었다")
                    }
                }
            }
        }
    }

    // 고정된 CM 값을 이기는 HK는 고정된 값의 첫 측정 이후에 잰 것이어야 한다.
    func testAPinnedCoreMotionValueYieldsOnlyToAHealthKitSampleMeasuredAfterItsFirstSample() {
        let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var pinned = DepthAvailabilityPolicy.CMPinnedValue()
        for i in 0..<3 { pinned.note(depth: 6.0, maximumDepth: 6.0, measuredAt: base.addingTimeInterval(Double(i))) }
        XCTAssertTrue(pinned.isPinned)
        XCTAssertEqual(pinned.pinnedSince, base, "고정 구간의 첫 측정 시각이 아니다")
        let now = base.addingTimeInterval(3)
        func band(hkAt: Double, hk: Double = 6.45) -> Double {
            DepthAvailabilityPolicy.limitBandDepth(cm: 6.0, cmPinned: pinned.isPinned,
                                                   cmPinnedSince: pinned.pinnedSince, hk: hk,
                                                   hkMeasuredAt: base.addingTimeInterval(hkAt), now: now)
        }
        XCTAssertEqual(band(hkAt: -1.5), 6.0, "고정 이전에 잰 HK가 고정된 값을 이겼다 — 6 m 정지의 다이버에게 0.45 m 재하강으로 보인다")
        XCTAssertEqual(band(hkAt: -0.01), 6.0)
        XCTAssertEqual(band(hkAt: 0), 6.45, "고정의 첫 측정 시각에 잰 HK는 고정된 값을 이겨야 한다(가림 방지 보호 유지)")
        XCTAssertEqual(band(hkAt: 1.4), 6.45)
        XCTAssertEqual(band(hkAt: 1.4, hk: 5.9), 6.0, "더 얕은 HK가 이겼다")
        // 새 값이 나오면 구간이 다시 시작한다.
        pinned.note(depth: 6.3, maximumDepth: 6.0, measuredAt: base.addingTimeInterval(3))
        XCTAssertFalse(pinned.isPinned)
        XCTAssertNil(pinned.pinnedSince)
        // 측정 시각을 넘기지 않은 호출(구 호출부)은 시각 조건 없이 종전 규칙이다.
        XCTAssertEqual(DepthAvailabilityPolicy.limitBandDepth(cm: 6.0, cmPinned: true,
                                                              hk: 6.45, hkMeasuredAt: base.addingTimeInterval(-1), now: now), 6.45)
    }

    // MARK: - [4] 스파이크 거부와 디버그 수심

    func testTheSpikeHoldEndsByTimeAtAnyInterpolationRate() {
        XCTAssertEqual(DepthSpikeHold.maxRejectedTicks, 10)
        XCTAssertEqual(DepthSpikeHold.maxHoldSeconds, 1.0)
        for (rate, period) in [(10.0, 0.1), (5.0, 0.2), (4.0, 0.25), (2.0, 0.5), (1.0, 1.0)] {
            var rejected = 0
            var held = 0.0
            var forcedAt: Double? = nil
            while forcedAt == nil, rejected < 100 {
                rejected += 1
                if DepthSpikeHold.forcesAccept(rejectedTicks: rejected, heldSeconds: held) { forcedAt = held }
                else { held += period }
            }
            XCTAssertLessThanOrEqual(forcedAt ?? 999, 1.0 + 1e-9, "\(rate) Hz: 스파이크 거부가 \(forcedAt ?? 999) s 붙잡았다")
        }
        XCTAssertFalse(DepthSpikeHold.forcesAccept(rejectedTicks: 9, heldSeconds: 0.9))
        XCTAssertTrue(DepthSpikeHold.forcesAccept(rejectedTicks: 10, heldSeconds: 0.9), "틱 수 상한이 사라졌다")
        XCTAssertTrue(DepthSpikeHold.forcesAccept(rejectedTicks: 5, heldSeconds: 1.0), "4 Hz에서 1 s 시간 상한이 사라졌다")
    }

    func testTheSensorManagerUsesTheTimeBasedSpikeHold() throws {
        let src = SourceContractText.compact(try source("watch Watch App/DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("if self.consecutiveSpikeRejectCount == 0 { self.spikeRejectStartedAt = tickAt }"),
                      "거부 구간의 첫 틱 시각을 기록하지 않는다")
        XCTAssertTrue(src.contains("if DepthSpikeHold.forcesAccept(rejectedTicks: self.consecutiveSpikeRejectCount, heldSeconds: tickAt - self.spikeRejectStartedAt) {"),
                      "스파이크 거부가 시간으로 끝나지 않는다 — 4 Hz(AOD·저전력)에서 낡은 수심이 2.5 s 남는다")
        XCTAssertFalse(src.contains("if self.consecutiveSpikeRejectCount >= self.maxConsecutiveSpikeRejects {"), "틱 수만 세는 종전 판정이 남았다")
    }

    // 재생 모델의 EMA·스파이크 단계가 출시 코드와 같은 식·상수다(변이로 재생이 출시와 어긋나지 않게).
    func testTheReplayStageMirrorsProcessDepthTick() throws {
        let src = SourceContractText.compact(try source("watch Watch App/DiveSensorManager.swift"))
        for token in ["let spikeThreshold = max(2.0, self.lastStableDepth * 0.50)",
                      "emaAlpha = 0.75", "emaAlpha = 0.90", "emaAlpha = 0.92",
                      "self.emaSmoothedDepth = emaAlpha * correctedDepth + (1.0 - emaAlpha) * self.emaSmoothedDepth",
                      "isHighVariance = currentStddev > 0.8",
                      "private let stddevBufferSize: Int = 30"] {
            XCTAssertTrue(src.contains(token), "processDepthTick이 바뀌었다 — 재생 모델(ReplayDepthStage)도 맞춰야 한다: \(token)")
        }
        let replay = SourceContractText.compact(try source("watch Watch AppTests/DepthSourceReplaySupport.swift"))
        for token in ["let spikeThreshold = max(2.0, lastStableDepth * 0.50)", "alpha = 0.75", "alpha = 0.90", "alpha = 0.92",
                      "emaSmoothedDepth = alpha * corrected + (1.0 - alpha) * emaSmoothedDepth", "isHighVariance = variance.squareRoot() > 0.8",
                      "private let stddevBufferSize = 30", "DepthSpikeHold.forcesAccept("] {
            XCTAssertTrue(replay.contains(token), "재생 모델에 \(token)이 없다")
        }
    }

    func testDebugDepthIsNeverHeld() async throws {
        let suiteName = "SparseAscentBaselineTests.debug.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        XCTAssertTrue(sm.isDepthHeld, "시나리오 불성립: 수락 측정이 없는 센서가 '반복'이 아니다")
        sm.setDebugMode(true)
        XCTAssertFalse(sm.isDepthHeld, "디버그 수심(매 틱 새 값)이 반복으로 표시된다 — 프리다이브 프로파일이 전부 반복이 된다")
        XCTAssertFalse(sm.ascentRateUnknown, "디버그 수심에서 ASC RATE가 '--'다")
        sm.setDebugMode(false)
        sm.stopDiveWorkout()
        sm.setDiveActive(false)
        let src = SourceContractText.compact(try source("watch Watch App/DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("var isDepthHeld: Bool { if debugModeActive { return false } return timeSinceLastAcceptedDepthArrival > DepthAvailabilityPolicy.staleAfter }"))
    }

    // MARK: - 배선

}
