//
//  AscentRateReplayTests.swift
//  watch Watch AppTests
//
//  띄엄띄엄 들어오는 수심(HealthKit 계단)에서 상승속도 — 실제 DepthFilter · DiveCoreEngine · AlarmEngine으로 다시 돌린다.
//
//  고정하는 것:
//    [1] 빌드 139의 31.1 m 다이브(NormalLogReplayTests의 기록 — HK 값이 20초마다 106번)에서 상승 경고(WARNING)·치명(CRITICAL)이
//        한 번도 서지 않고, HK 구간의 기록 최대 상승속도가 실제 계단 쌍의 최대(7.41 m/min)다. 대조로 같은 입력을 1 Hz 틱 차분으로
//        읽으면 치명이 여러 번 서고 기록 최대가 수십 m/min이 된다(종전 동작).
//    [2] 진짜 급상승(18 m/min)은 20 s 계단에서도, 2 s 계단에서도 치명을 낸다. 측정이 늦게 도착해도(지연 6~19 s) 그 속도대의
//        경보가 선다 — 붙잡은 속도는 도착 기준으로 산다. 통합 시계 나이로 내리던 규칙의 대조는 지연 10 s부터 한 번도 서지 않는다.
//    [3] 한계 대역(5.4–6.6 m) 상승: 화면 수심은 가장 새 측정에서 CM 한 주기(1 s)만큼만 벗어나고, 대역을 빠져나갈 때 상승 경보가 없다.
//  측정 쌍의 속도는 DepthReplayModel이 출시 코드의 SparseAscentRate로 만든다(DiveSensorManager.recordAcceptedDepthSample과 같은 자리).
//  재생 파이프라인의 한계는 DepthSourceReplaySupport.EngineAscentReplay 머리말에 적었다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class AscentRateReplayTests: XCTestCase {

    // MARK: - [1] 139 다이브

    private typealias Log = NormalLogReplayTests

    private func deliver139(lag: Double, mapping: ReplayCMStateMapping) -> (inout DepthReplayModel, Double) -> Void {
        let hkByTime = Dictionary(uniqueKeysWithValues: Log.hkDeliveries.map { ($0.t, $0.depth) })
        let descent = Log.cmDescent
        let ascent = Log.cmAscent
        let ascentStart = Log.cmAscentStart
        let ascentEnd = ascentStart + ascent.count - 1
        return { model, t in
            guard abs(t - t.rounded()) < 1e-9 else { return }
            let second = Int(t.rounded())
            if (1...descent.count).contains(second) {
                let depth = descent[second - 1]
                model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
            } else if second > descent.count, second < ascentStart {
                model.cm(depth: nil, state: .sensorDepthError, at: t)
            } else if (ascentStart...ascentEnd).contains(second) {
                let depth = ascent[second - ascentStart]
                model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
            } else if second > ascentEnd {
                model.cm(depth: nil, state: .notSubmerged, at: t)
            }
            if let depth = hkByTime[second] { model.hk(depth: depth, measuredAt: t - lag, at: t) }
        }
    }

    private let hkZone = 42...2150
    private let diveSeconds = 2545

    // 기록의 HK 계단 쌍 가운데 가장 빠른 상승(m/min) — 20초마다 온 값 둘의 차이 / 20 s.
    private var trueMaxStaircaseAscentMpm: Double {
        zip(Log.hkDeliveries, Log.hkDeliveries.dropFirst()).map { (a, b) in
            (a.depth - b.depth) / Double(b.t - a.t) * 60
        }.max() ?? 0
    }

    func testTheOwners139DiveRaisesNoFalseAscentAlarmThroughTheRealEngine() async {
        XCTAssertEqual(trueMaxStaircaseAscentMpm, 7.41, accuracy: 0.01, "기록의 실제 상승은 7.4 m/min을 넘지 않았다")
        for lag in [0.0, 2.0, 5.0, 9.0, 14.0] {
            for mapping in ReplayCMStateMapping.allCases {
                let r = EngineAscentReplay.run(seconds: diveSeconds, measuredRate: true, deliver: deliver139(lag: lag, mapping: mapping))
                let label = "lag=\(lag) \(mapping)"
                XCTAssertEqual(r.count(.critical), 0, "\(label): 정상 상승에서 상승 치명이 \(r.activations[.critical] ?? []) 초에 섰다")
                XCTAssertEqual(r.count(.warning), 0, "\(label): 정상 상승에서 상승 경고가 \(r.activations[.warning] ?? []) 초에 섰다")
                XCTAssertEqual(r.count(.caution, in: hkZone), 0,
                               "\(label): HK 구간(실제 상승 ≤ 7.4 m/min)에서 상승 주의가 \(r.activations[.caution] ?? []) 초에 섰다")
                // ASC RATE와 기록 최대: HK 구간은 측정 쌍의 속도 그대로다.
                XCTAssertEqual(r.loggedMaxAscentMpm(in: hkZone), trueMaxStaircaseAscentMpm, accuracy: 0.05,
                               "\(label): HK 구간의 기록 최대 상승속도가 실제 계단의 최대가 아니다")
                XCTAssertLessThan(r.loggedMaxAscentMpm(), 20, "\(label): 다이브 전체의 기록 최대 상승속도가 실제보다 크게 부풀었다")
            }
        }
    }

    // 대조: 같은 입력을 1 Hz 틱 차분으로 읽던 종전 경로 — 계단마다 치명이 서고 기록 최대가 수십 m/min이다.
    // 이 재생이 결함을 실제로 재현한다는 증거다(위 테스트가 우연히 조용한 것이 아니다).
    func testTheTickDifferenceControlReproducesTheFalseCriticals() async {
        let r = EngineAscentReplay.run(seconds: diveSeconds, measuredRate: false,
                                       deliver: deliver139(lag: 0, mapping: .limitStates))
        XCTAssertGreaterThanOrEqual(r.count(.critical, in: hkZone), 5,
                                    "대조 경로가 거짓 치명을 재현하지 못했다(\(r.activations[.critical] ?? [])) — 재생이 결함을 보지 못한다")
        XCTAssertGreaterThan(r.loggedMaxAscentMpm(in: hkZone), 25, "대조 경로의 기록 최대가 부풀지 않았다")
    }

    // MARK: - [2] 진짜 급상승은 여전히 경보한다

    // 6.6 m 아래(HK만 수심을 주는 구간)에서 30 m부터 일정 속도로 상승. HK는 `cadence`초마다 `lag`초 묵은 실제 수심을 준다.
    // `phase`는 배달이 1 Hz 틱 격자에서 벗어난 정도다(기기에서는 배달이 틱과 맞지 않는다 — 격자 위의 배달은 한 틱을 더 준다).
    private func hkOnlyAscent(rateMpm: Double, cadence: Double, lag: Double, phase: Double = 0, from top: Double = 30)
        -> (inout DepthReplayModel, Double) -> Void {
        let startAscentAt = 20.0
        func truth(_ t: Double) -> Double { max(8, top - max(0, t - startAscentAt) * rateMpm / 60) }
        return { model, t in
            if abs(t - t.rounded()) < 1e-9 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
            let k = ((t - phase) / cadence).rounded()
            if t >= phase - 1e-9, abs(t - phase - k * cadence) < 1e-9 {
                model.hk(depth: truth(t - lag), measuredAt: t - lag, at: t)
            }
        }
    }

    func testARealEighteenMetrePerMinuteAscentStillRaisesTheCritical() async {
        for (cadence, lag) in [(20.0, 0.0), (20.0, 2.0), (2.0, 0.0), (3.0, 1.0)] {
            let r = EngineAscentReplay.run(seconds: 100, measuredRate: true,
                                           deliver: hkOnlyAscent(rateMpm: 18, cadence: cadence, lag: lag))
            XCTAssertGreaterThanOrEqual(r.count(.critical), 1,
                                        "배달 \(cadence) s · 지연 \(lag) s: 18 m/min 상승에 치명이 서지 않았다 — 측정 속도가 진짜 급상승을 놓친다")
            XCTAssertEqual(r.loggedMaxAscentMpm(), 18, accuracy: 0.5, "배달 \(cadence) s: 기록 최대가 실제 18 m/min이 아니다")
        }
    }

    // 늦게 도착하는 HK 수심(지연 6~19 s — 20 s까지 수심으로 받는다)에서도 상승 경보가 산다. 붙잡은 속도는 그 쌍의 둘째 측정이
    // **도착한** 뒤 5 s 동안 엔진에 간다. 통합 시계 나이로 내리면(대조) 지연 10 s 이상에서 측정이 도착하자마자 낡아
    // 속도가 한 틱도 살지 못한다 — 18 m/min 상승에 아무 경보도 없고 ASC RATE와 기록 최대가 0이다.
    func testALateStreamStillRaisesTheAlarmOfItsRate() async {
        // (실제 상승 m/min, 서야 하는 최고 레벨, 서면 안 되는 레벨)
        let bands: [(Double, AlarmLevel, [AlarmLevel])] = [
            (10.5, .caution, [.warning, .critical]),
            (13.5, .warning, [.critical]),
            (18.0, .critical, []),
        ]
        var controlSilent = 0
        var controlRuns = 0
        for (rate, expected, forbidden) in bands {
            let seconds = 20 + Int((30 - 8) / rate * 60) + 30
            for cadence in [20.0, 5.0, 3.0, 2.0] {
                for lag in [6.0, 8.0, 9.0, 10.0, 12.0, 14.0, 19.0] {
                    for phase in [0.0, 0.3, 0.7] {
                        let label = "상승 \(rate) m/min · 배달 \(cadence) s · 지연 \(lag) s · 위상 \(phase)"
                        let deliver = hkOnlyAscent(rateMpm: rate, cadence: cadence, lag: lag, phase: phase)
                        let r = EngineAscentReplay.run(seconds: seconds, feed: .measured, deliver: deliver)
                        XCTAssertGreaterThanOrEqual(r.count(expected), 1,
                                                    "\(label): \(expected) 상승 경보가 서지 않았다 — 늦게 도착한 측정의 속도가 엔진에 닿지 않는다")
                        for level in forbidden {
                            XCTAssertEqual(r.count(level), 0, "\(label): 실제보다 높은 \(level) 경보가 섰다")
                        }
                        XCTAssertEqual(r.loggedMaxAscentMpm(), rate, accuracy: 0.5, "\(label): 기록 최대 상승속도가 실제와 다르다")
                        if cadence <= DepthAvailabilityPolicy.staleAfter {
                            // 배달이 5 s 안에 이어지면 속도가 끊기지 않는다 — 경보는 한 번 서서 유지된다(배달마다 다시 서지 않는다).
                            XCTAssertEqual(r.count(expected), 1, "\(label): \(expected) 경보가 \(r.count(expected))번 다시 섰다")
                        }
                        // 대조: 통합 시계 나이로 속도를 내리던 규칙.
                        let control = EngineAscentReplay.run(seconds: seconds, feed: .measuredExpiringByClockAge, deliver: deliver)
                        controlRuns += 1
                        // 격자 위의 배달(위상 0)은 지연이 정확히 10 s일 때 시계 나이 5.0 s로 도착해 한 틱을 산다 — 그 경우는 뺀다.
                        if lag > 10 || (lag == 10 && phase > 0) {
                            XCTAssertTrue(control.activations.values.allSatisfy { $0.isEmpty },
                                          "\(label): 대조가 결함을 재현하지 못했다(\(control.activations)) — 이 재생이 규칙의 차이를 보지 못한다")
                            XCTAssertEqual(control.loggedMaxAscentMpm(), 0, accuracy: 1e-9, "\(label): 대조의 기록 최대가 0이 아니다")
                            controlSilent += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(controlRuns, 252)
        XCTAssertEqual(controlSilent, 132, "지연 10 s 이상의 대조가 모두 침묵해야 한다")
    }

    // 계단 위의 보통 상승(7.5 m/min, 20 s마다 2.5 m)은 아무 상승 경보도 내지 않는다. 대조(틱 차분)는 치명을 낸다.
    func testAnOrdinaryAscentOnASparseStaircaseRaisesNothing() async {
        for lag in [0.0, 3.0, 9.0, 14.0] {
            let fixed = EngineAscentReplay.run(seconds: 140, measuredRate: true,
                                               deliver: hkOnlyAscent(rateMpm: 7.5, cadence: 20, lag: lag))
            XCTAssertTrue(fixed.activations.values.allSatisfy { $0.isEmpty },
                          "지연 \(lag) s: 7.5 m/min 계단 상승이 상승 경보를 냈다 — \(fixed.activations)")
            XCTAssertEqual(fixed.loggedMaxAscentMpm(), 7.5, accuracy: 0.3)
            let control = EngineAscentReplay.run(seconds: 140, measuredRate: false,
                                                 deliver: hkOnlyAscent(rateMpm: 7.5, cadence: 20, lag: lag))
            XCTAssertGreaterThanOrEqual(control.count(.critical), 1, "대조: 틱 차분이 계단을 급상승으로 읽지 않았다")
        }
    }

    // MARK: - [3] 한계 대역을 지나는 상승 (F06)

    // 12 m에서 30 s 머문 뒤 `rateMpm`으로 5 m까지 올라가 머문다. CM은 6.6 m 안에서 매초 실제 수심을, 그 밖에서는 수심 없이
    // `.sensorDepthError`를 준다. HK는 `cadence`초마다 `lag`초 묵은 실제 수심을 준다(펌프가 일하는 경우).
    private struct BandAscent {
        let rateMpm: Double
        let cadence: Double
        let lag: Double
        let phase: Double
        let mapping: ReplayCMStateMapping

        func truth(_ t: Double) -> Double {
            let ascentStart = 30.0
            return max(5.0, 12.0 - max(0, t - ascentStart) * rateMpm / 60)
        }
    }

    func testBandAscentShowsTheNewestMeasurementAndRaisesNoAscentAlarmAtTheExit() async {
        var checkedTenths = 0
        for rate in [7.5, 9.0] {
            for cadence in [2.0, 3.0] {
                for lag in [0.0, 1.0, 2.0] {
                    for phase in [0.0, 0.4, 0.7] {
                        for mapping in ReplayCMStateMapping.allCases {
                            let s = BandAscent(rateMpm: rate, cadence: cadence, lag: lag, phase: phase, mapping: mapping)
                            let label = "rate=\(rate) cadence=\(cadence) lag=\(lag) phase=\(phase) \(mapping)"
                            // 이 테스트가 따로 기억하는 '가장 새 측정' — 모델의 규칙과 무관하게 측정 시각만으로 정한다.
                            var latestCM: (at: Double, depth: Double)?
                            var latestHK: (at: Double, depth: Double)?
                            var worst = 0.0
                            let r = EngineAscentReplay.run(seconds: 180, measuredRate: true) { model, t in
                                if abs(t - t.rounded()) < 1e-9 {
                                    let d = s.truth(t)
                                    if d <= 6.6 {
                                        model.cm(depth: d, state: mapping.state(forDepth: d), at: t)
                                        latestCM = (t, d)
                                    } else {
                                        model.cm(depth: nil, state: .sensorDepthError, at: t)
                                        latestCM = nil
                                    }
                                }
                                let k = ((t - phase) / cadence).rounded()
                                if t >= phase, abs(t - phase - k * cadence) < 1e-9 {
                                    let measured = t - lag
                                    model.hk(depth: s.truth(measured), measuredAt: measured, at: t)
                                    if latestHK.map({ measured >= $0.at }) ?? true { latestHK = (measured, s.truth(measured)) }
                                }
                                // 대역 안(CM이 1 s 안에 값을 줬고 그 값이 5.4 m 이상): 화면 수심과 가장 새 측정의 차이.
                                guard let cm = latestCM, t - cm.at < 1.0, cm.depth >= 5.4 else { return }
                                let newest = (latestHK.map { $0.at > cm.at } ?? false) ? latestHK!.depth : cm.depth
                                worst = max(worst, abs(model.rawDepth - newest))
                                checkedTenths += 1
                            }
                            XCTAssertLessThanOrEqual(worst, rate / 60 * 1.0 + 1e-6,
                                                     "\(label): 대역의 화면 수심이 가장 새 측정에서 \(worst) m 벗어났다 — 낡은 HK 계단을 붙잡는다")
                            XCTAssertEqual(r.count(.critical), 0, "\(label): 대역을 지나는 상승에서 치명이 \(r.activations[.critical] ?? []) 초에 섰다")
                            XCTAssertEqual(r.count(.warning), 0, "\(label): 대역을 지나는 상승에서 경고가 \(r.activations[.warning] ?? []) 초에 섰다")
                            if rate < DiveThresholds.ascentAlarmCautionMpm {
                                XCTAssertEqual(r.count(.caution), 0,
                                               "\(label): 주의 문턱보다 느린 상승에서 주의가 \(r.activations[.caution] ?? []) 초에 섰다")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checkedTenths, 1000, "시나리오 불성립: 대역 안의 순간을 거의 보지 않았다")
    }

    // MARK: - [4] 한계에 고정된 CoreMotion 값

    // 전제(기기에서 확인되지 않았고 Apple 헤더와 139 기록은 반대를 말한다): 한계를 넘은 CoreMotion이 수심 없는 보고 대신
    // 한계에 고정된 값(6.0 또는 6.6 m)을 매초 보낸다. 다이버는 20 m에 있고 펌프가 HK 수심을 2~3 s마다, 몇 초 늦게 준다.
    // 고정된 값은 지금 수심이 아니다 — 측정 5 s 안의 더 깊은 HK가 보여야 한다. '움직이는 CM' 규칙(HK가 CM보다 1 s 넘게
    // 낡으면 CM)만 있으면 지연 2 s부터 화면이 6 m에 머문다.
    func testACoreMotionValuePeggedAtTheLimitDoesNotHideTheHealthKitDepth() async {
        var checked = 0
        for pegged in [6.0, 6.6] {
            for (cadence, lag) in [(2.0, 0.0), (2.0, 1.0), (2.0, 2.0), (2.0, 2.5), (3.0, 0.0), (3.0, 1.0), (3.0, 1.5)] {
                for phase in [0.0, 0.4] {
                    let label = "고정 \(pegged) m · HK \(cadence) s · 지연 \(lag) s · 위상 \(phase)"
                    // 고정 판정이 선 뒤(같은 값 셋 = 2 s)와 그 뒤 첫 HK 배달까지는 본다고 하지 않는다.
                    let settled = 2 + lag + cadence + phase + 1
                    var worstShallow = 0.0
                    let r = EngineAscentReplay.run(seconds: 90, feed: .measured) { model, t in
                        if abs(t - t.rounded()) < 1e-9 { model.cm(depth: pegged, state: .pastMaxDepth, at: t) }
                        let k = ((t - phase) / cadence).rounded()
                        if t >= phase + lag, abs(t - phase - k * cadence) < 1e-9 {
                            model.hk(depth: 20, measuredAt: t - lag, at: t)
                        }
                        guard t >= settled else { return }
                        worstShallow = max(worstShallow, 20 - model.rawDepth)
                        checked += 1
                    }
                    XCTAssertEqual(worstShallow, 0, accuracy: 1e-9,
                                   "\(label): 고정된 CM 값이 화면 수심이 됐다(실제 20 m보다 \(worstShallow) m 얕게)")
                    XCTAssertTrue(r.activations.values.allSatisfy { $0.isEmpty }, "\(label): 수심이 일정한데 상승 경보가 섰다 — \(r.activations)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 10_000, "시나리오 불성립")
    }

    // 6 m 감압 정지에서 가만히 머무는 다이버: CM 값이 그대로 되풀이돼도(값이 양자화돼 있으면 그럴 수 있다) 화면은 그 수심
    // 근처에 있고 상승 경보가 없다. 고정 판정이 서면 몇 초 전의 조금 더 깊은 HK 값이 보일 수 있다 — 그 차이는 다이버가
    // 그 몇 초 동안 움직인 만큼(여기서는 5 cm 안)이다.
    func testAHoverAtTheSixMetreStopWithARepeatingCoreMotionValueShowsNoStepAndNoAlarm() async {
        for (cadence, lag) in [(2.0, 1.0), (3.0, 2.0), (3.0, 4.0)] {
            var worst = 0.0
            let r = EngineAscentReplay.run(seconds: 240, feed: .measured) { model, t in
                if abs(t - t.rounded()) < 1e-9 { model.cm(depth: 6.2, state: .approachingMaxDepth, at: t) }
                let k = (t / cadence).rounded()
                if t >= lag, abs(t - k * cadence) < 1e-9 {
                    // HK는 같은 다이버의 수심이다 — 손목이 ±4 cm 흔들린다.
                    model.hk(depth: 6.2 + 0.04 * sin((t - lag) / 7), measuredAt: t - lag, at: t)
                }
                guard t >= 5 else { return }
                worst = max(worst, abs(model.rawDepth - 6.2))
            }
            XCTAssertLessThanOrEqual(worst, 0.05, "HK \(cadence) s · 지연 \(lag) s: 머무는 다이버의 화면 수심이 \(worst) m 움직였다")
            XCTAssertTrue(r.activations.values.allSatisfy { $0.isEmpty }, "머무는 다이버에게 상승 경보가 섰다 — \(r.activations)")
        }
    }
}
