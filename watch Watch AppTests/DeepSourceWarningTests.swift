//
//  DeepSourceWarningTests.swift
//  watch Watch AppTests
//
//  깊은 수심원 경고(DeepSourceWarning)를 표로 고정한다. 워크아웃 시작 실패만으로는 경고하지 않는다 —
//  2.2.2(160): **CoreMotion이 마지막으로 수심을 준 시각(과 HK가 주 소스가 된 시각 중 늦은 쪽)부터 새 HK 수심이 한 번도 오지 않은 채
//  SENSOR LOST의 HK 한계(DepthAvailabilityPolicy.hkPrimaryUnavailableAfter = 30 s)가 지났을 때만**, 워크아웃이 비활성이고 수심 쿼리를
//  3번 이상 다시 실행했을 때, 다이브마다 한 번(프리다이브는 세션마다 한 번) 알린다. 살아 있는 CM 옆에서 온 HK(한계 대역 keep-alive)는 '온 것'으로 세지 않는다.
//  종전(159까지)은 HK가 주 소스가 된 지 8 s에 알렸고 — 한계 아래 첫 HK 값이 CM이 멈춘 11 s 뒤에 오는 실로그(139)에서 6 m 아래 약 4 m에 거짓으로 떴다.
//  시뮬레이션의 HK 배달·펌프 간격은 가정이다(기기에서 잰 값이 아니다).
//

import XCTest
@testable import watch_Watch_App

final class DeepSourceWarningTests: XCTestCase {

    private typealias W = DeepSourceWarning
    private let scuba = W.DiveContext(scubaDiving: true, freediveDepthDip: false)
    private let dip = W.DiveContext(scubaDiving: false, freediveDepthDip: true)

    // cmAge: CM이 마지막으로 수심을 준 뒤 흐른 시간(기본 .infinity = CM 수심이 없었다). sinceSample: CM이 멈춘 동안 새 HK 측정을 마지막으로 받은 뒤 흐른 시간.
    private func fire(context: W.DiveContext? = nil, primary: TimeInterval? = 40, cmAge: TimeInterval = .infinity,
                      sinceSample: TimeInterval = .infinity, active: Bool = false, pump: Int = 3, fired: Bool = false,
                      cmSupplying: Bool = false) -> Bool {
        W.shouldFire(.init(context: context ?? scuba, hkPrimarySeconds: primary, secondsSinceCMLiveDepth: cmAge,
                           secondsSinceHKSample: sinceSample, workoutActive: active, pumpRequeriesSincePrimary: pump,
                           alreadyFired: fired, cmSupplyingDepth: cmSupplying))
    }

    func testThresholds() {
        // 2.2.2: 8 s(minPrimarySeconds)와 일상 배달 주기 상한 25 s(routineCadenceBoundSeconds)는 지웠다 — 침묵 30 s 하나가 둘의 일을 한다
        //   (CM이 멈춘 뒤 HK가 한 번이라도 흐르면 이 알림의 일이 아니므로 '느리지만 흐르는 스트림'을 가르는 상한이 필요 없다).
        XCTAssertEqual(W.silenceSeconds, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter, "침묵 한계가 SENSOR LOST의 HK 한계와 다른 상수다")
        XCTAssertEqual(W.silenceSeconds, 30, "SENSOR LOST의 HK 한계(30 s)가 바뀌었다 — 이 알림의 기다림이 같이 움직인다(오너 확인 항목)")
        XCTAssertEqual(W.minPumpRequeries, 3)
        XCTAssertEqual(W.primaryEntrySlackSeconds, 2)
        XCTAssertGreaterThanOrEqual(W.primaryEntrySlackSeconds, HKDepthPump.tickInterval,
                                    "주 소스 시각의 갱신 주기(펌프 틱)보다 여유가 짧다 — HK를 주 소스로 만든 측정이 창 밖으로 빠진다")
        // 침묵 30 s 동안 펌프는 2 s마다 재실행하므로 3회 조건은 보통 이미 채워져 있다 — 조건은 '시도 없이 말하지 않는다'의 안전장치다.
        XCTAssertGreaterThan(Int(W.silenceSeconds / HKDepthPump.requeryInterval), W.minPumpRequeries)
    }

    func testDecisionTable() {
        XCTAssertTrue(fire(), "증거가 다 모였는데 알리지 않는다 — 6 m 아래 수심원 없이 잠수한다")
        XCTAssertTrue(fire(context: dip), "수심 종목 프리다이브 잠수에서 알리지 않는다")
        XCTAssertFalse(fire(context: W.DiveContext.notDiving), "다이브 맥락 밖(갑판·Ready·센서 상실 hold·수면 휴식)에서 알린다")
        XCTAssertFalse(fire(context: W.DiveContext(scubaDiving: false, freediveDepthDip: false)))
        // 주 소스가 된 뒤의 시간(CM 수심이 없던 다이브 — HK 주 소스 시각이 침묵의 시작).
        XCTAssertFalse(fire(primary: nil), "HealthKit이 주 소스가 아닌데 알린다(CoreMotion이 수심을 준다)")
        XCTAssertFalse(fire(primary: 8), "종전 8 s 규칙이 남아 있다 — 한계 아래 첫 HK 값은 11 s 뒤에도 온다(139)")
        XCTAssertFalse(fire(primary: 29.999), "30 s 못 미쳐 알린다")
        XCTAssertTrue(fire(primary: 30))
        XCTAssertFalse(fire(primary: .nan), "NaN 시간을 30 s 이상으로 읽는다")
        // CoreMotion의 마지막 수심 뒤 시간 — 침묵은 CM이 멈춘 시각부터 센다.
        XCTAssertFalse(fire(primary: 100, cmAge: 29.999), "CM이 멈춘 지 30 s가 안 됐는데 알린다")
        XCTAssertTrue(fire(primary: 100, cmAge: 30))
        XCTAssertFalse(fire(primary: 100, cmAge: 12), "CM이 멈춘 11~12 s 뒤(139의 첫 HK 값 시각)에 알린다")
        XCTAssertTrue(fire(primary: 100, cmAge: .nan), "CM 나이를 모르면(NaN) CM 수심이 없던 것으로 읽는다 — HK 주 소스 시각이 기준")
        XCTAssertFalse(fire(primary: 20, cmAge: .nan), "NaN CM 나이가 주 소스 30 s 규칙을 건너뛴다")
        // 시작 = CM의 마지막 수심과 HK 주 소스 시각 중 늦은 쪽.
        XCTAssertTrue(fire(primary: 35, cmAge: 50), "주 소스가 늦으면 그 시각부터 센다 — 35 s")
        XCTAssertTrue(fire(primary: 50, cmAge: 35), "CM이 늦게 멈추면 그 시각부터 센다 — 35 s")
        XCTAssertFalse(fire(primary: 50, cmAge: 29), "CM이 29 s 전에 멈췄다")
        XCTAssertFalse(fire(primary: 29, cmAge: 50), "주 소스가 된 지 29 s다")
        // CM이 멈춘 뒤 HK 측정이 왔는가 — CM의 마지막 수심보다 뒤여야 한다(같은 시각은 아니다).
        XCTAssertFalse(fire(primary: 100, cmAge: 40, sinceSample: 39.9), "CM이 멈춘 뒤 HK가 흘렀는데 '새 수심 없음'을 알린다")
        XCTAssertTrue(fire(primary: 100, cmAge: 40, sinceSample: 40), "CM의 마지막 수심과 같은 시각의 HK는 멈춘 뒤의 도착이 아니다")
        XCTAssertTrue(fire(primary: 100, cmAge: 40, sinceSample: 41), "앞 구간·앞 잠수의 HK 측정이 이번 침묵을 지운다")
        XCTAssertTrue(fire(primary: 100, cmAge: 40, sinceSample: .infinity), "HK가 한 번도 안 왔는데 알리지 않는다")
        XCTAssertTrue(fire(primary: 100, cmAge: 40, sinceSample: .nan), "측정 나이를 모르면(NaN) 받지 않은 것으로 친다 — 알리는 쪽")
        // CM 수심이 없던 다이브: HK 주 소스 시각 직전 여유(2 s)까지가 '받은 것'이다(HK를 주 소스로 만든 측정).
        XCTAssertFalse(fire(primary: 40, sinceSample: 5), "주 소스 뒤 HK가 흐르는데 알린다")
        XCTAssertFalse(fire(primary: 40, sinceSample: 42), "HK를 주 소스로 만든 측정(주 소스 시각 직전)을 빼고 셌다")
        XCTAssertTrue(fire(primary: 40, sinceSample: 42.001))
        // 워크아웃·쿼리 재실행·한 번만.
        XCTAssertFalse(fire(active: true), "워크아웃이 돌고 있는데 알린다")
        XCTAssertFalse(fire(pump: 2), "수심을 다시 읽으려는 시도 없이 수심원이 없다고 말한다")
        XCTAssertTrue(fire(pump: 3))
        XCTAssertFalse(fire(fired: true), "다이브마다 한 번이 아니다")
        // CoreMotion이 지금 수심을 주면(한계 대역 5.4~6.6 m) 수심원은 있다 — 입력이 어긋나게 들어와도 알리지 않는다.
        XCTAssertFalse(fire(cmSupplying: true), "CoreMotion이 수심을 주는데 알린다")
        // 리뷰 A2·F2: 한계 대역을 맴돌다(HK 주 소스가 된 지 600 s) CoreMotion 오류가 났다. 오류는 CM이 '지금' 수심을 주지 않는다는 것뿐이고 침묵은 CM이 마지막으로 수심을 준
        //   시각부터다 — 그 시각이 방금(1 s 전)이라 알리지 않고, HK가 오류 뒤에 흐르면(CM이 마지막 수심을 준 뒤 도착) 30 s가 지나도 알리지 않는다. 기준을 HK 주 소스 시각(600 s 전)으로
        //   되돌리면 첫 줄이 곧바로 알린다.
        XCTAssertFalse(fire(primary: 600, cmAge: 1, sinceSample: .infinity, cmSupplying: false), "오류 직후(CM의 마지막 수심 1 s 전) 곧바로 알린다")
        XCTAssertFalse(fire(primary: 600, cmAge: 29, sinceSample: .infinity), "오류 뒤 29 s다")
        XCTAssertTrue(fire(primary: 600, cmAge: 31, sinceSample: .infinity), "오류 뒤 HK가 안 오고 30 s가 지났는데 알리지 않는다")
        XCTAssertFalse(fire(primary: 600, cmAge: 31, sinceSample: 29), "오류 뒤 HK가 흐르는데(CM의 마지막 수심 뒤 도착) 알린다")
        // 반대 결함: 깊은 구간의 옛 HK 도착(나이 40 s)이 6 m 정지·오류 뒤의 진짜 침묵(CM의 마지막 수심 31 s 전)을 지워서는 안 된다.
        XCTAssertTrue(fire(primary: 600, cmAge: 31, sinceSample: 40), "옛 HK 도착이 이번 침묵을 지운다")
    }

    // 경고는 모든 조건의 논리곱이다. 기대값은 절대 시각으로 따로 계산한다(구현의 나이 산식을 베끼지 않는다).
    func testFireIsExactlyTheConjunctionOfItsConditions() {
        let contexts = [W.DiveContext.notDiving, scuba, dip, W.DiveContext(scubaDiving: true, freediveDepthDip: true)]
        let now = 1_000.0
        for context in contexts {
            for primary in [nil, 0, 7.9, 29.9, 30, 31, 60, 200] as [TimeInterval?] {
                for cmAge in [0, 1.5, 12, 29.9, 30, 45, 150, .infinity] as [TimeInterval] {
                    for since in [0, 5, 29, 30, 39.9, 40, 42, 43, 62, 150, 300, .infinity] as [TimeInterval] {
                        for active in [false, true] {
                            for pump in [0, 2, 3, 9] {
                                for fired in [false, true] {
                                    for cm in [false, true] {
                                        let expected: Bool
                                        if let p = primary {
                                            let startTs = now - p, cmTs = now - cmAge, sampleTs = now - since
                                            let originTs = max(startTs, cmTs)
                                            let silent = now - originTs >= 30
                                            // CM의 마지막 수심 뒤(같은 시각 제외)이고, HK 주 소스 시각 2 s 직전부터 뒤.
                                            let delivered = sampleTs > cmTs && sampleTs >= startTs - 2
                                            expected = (context.scubaDiving || context.freediveDepthDip) && silent && !delivered
                                                && !active && pump >= 3 && !fired && !cm
                                        } else {
                                            expected = false
                                        }
                                        XCTAssertEqual(fire(context: context, primary: primary, cmAge: cmAge, sinceSample: since,
                                                            active: active, pump: pump, fired: fired, cmSupplying: cm), expected,
                                                       "ctx=\(context) primary=\(String(describing: primary)) cmAge=\(cmAge) since=\(since) active=\(active) pump=\(pump) fired=\(fired) cm=\(cm)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 'CM이 멈춘 동안의 도착'만 센다 — 새 측정 · 0 근처 잡음 아님 · 받는 순간 CM이 수심을 주고 있지 않음.
    func testOnlyANewNonNoiseSampleReceivedWhileCoreMotionIsSilentCounts() {
        for isNew in [false, true] {
            for noise in [false, true] {
                for cm in [false, true] {
                    XCTAssertEqual(W.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: isNew, nearZeroNoise: noise, cmSupplyingDepth: cm),
                                   isNew && !noise && !cm, "new=\(isNew) noise=\(noise) cm=\(cm)")
                }
            }
        }
    }

    // MARK: - 시나리오(가정한 배달·펌프 간격)

    // 초 단위 시뮬레이션. 입력 시계는 실제 센서 매니저와 같은 자리에서 쌓는다(countsAsDeliveryAfterCoreMotionStopped · cmSilenceSeconds).
    //  - hkPrimaryAt: HK가 주 소스가 되는 시각(5.4 m). 펌프는 그 1 s 뒤부터 2 s마다 다시 실행한다고 가정한다(HKDepthPump.requeryInterval).
    //  - cmLiveUntil: CoreMotion이 수심을 준 마지막 시각(nil = CM 수심이 없다). 그 뒤는 침묵.
    //  - hkReceipts: HK 측정이 도착하는 시각들(정수 초). CM이 수심을 주는 동안의 도착은 keep-alive로 세지 않는다.
    // 반환: 경고가 선 시각들.
    private func simulate(workoutActive: Bool = false, hkPrimaryAt: TimeInterval = 20, cmLiveUntil: TimeInterval? = nil,
                          hkReceipts: [TimeInterval] = [], context: W.DiveContext? = nil, until: TimeInterval = 600) -> [TimeInterval] {
        var fired = false
        var firings: [TimeInterval] = []
        var lastCounted = -TimeInterval.infinity
        var requeries: [TimeInterval] = []
        var nextRequery = hkPrimaryAt + 1
        let receipts = Set(hkReceipts)
        for t in stride(from: 0.0, through: until, by: 1.0) {
            let cmLast = cmLiveUntil.map { min(t, $0) } ?? -TimeInterval.infinity
            let cmSupplying = t - cmLast <= HKDepthPump.cmSilenceSeconds
            if receipts.contains(t),
               W.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: true, nearZeroNoise: false, cmSupplyingDepth: cmSupplying) {
                lastCounted = t
            }
            if t >= hkPrimaryAt, t >= nextRequery { requeries.append(t); nextRequery = t + HKDepthPump.requeryInterval }
            let primary: TimeInterval? = t >= hkPrimaryAt ? t - hkPrimaryAt : nil
            let input = W.Input(context: context ?? scuba, hkPrimarySeconds: primary, secondsSinceCMLiveDepth: t - cmLast,
                                secondsSinceHKSample: t - lastCounted, workoutActive: workoutActive,
                                pumpRequeriesSincePrimary: requeries.filter { $0 > hkPrimaryAt }.count, alreadyFired: fired,
                                cmSupplyingDepth: cmSupplying)
            if W.shouldFire(input) { fired = true; firings.append(t) }
        }
        return firings
    }

    // 수락 시나리오 1: 한계 대역 5.4 m에서 HK가 주 소스(t=20), CM은 t=24(6.6 m)에서 멈춘다. 첫 HK 값이 CM이 멈춘 3·11·20·29 s 뒤에 오면(그 뒤 8 s 간격) 알리지 않는다.
    func testAFirstHealthKitValueWithinThirtySecondsOfTheCoreMotionStopNeverWarns() {
        for delay in [3.0, 8.0, 11.0, 20.0, 29.0] {
            for cadence in [7.0, 8.0, 20.0] {
                let receipts = stride(from: 24 + delay, through: 590, by: cadence).map { $0 }
                XCTAssertTrue(simulate(cmLiveUntil: 24, hkReceipts: receipts).isEmpty,
                              "첫 값 \(delay) s · 간격 \(cadence) s: CM이 멈춘 뒤 HK가 흐르는데 알렸다")
            }
        }
    }

    // 수락 시나리오 2: 30 s 안에 HK가 하나도 안 오면 CM이 멈춘 30 s 뒤에 정확히 한 번(1 Hz 펌프 틱 — 30~31 s).
    func testNoValueWithinThirtySecondsWarnsExactlyOnceAtThirtySeconds() {
        let firings = simulate(cmLiveUntil: 24)
        XCTAssertEqual(firings.count, 1, "다이브마다 한 번이 아니다")
        XCTAssertEqual(firings.first ?? -1, 24 + W.silenceSeconds, accuracy: 1.0, "CM이 멈춘 30 s 뒤에 알리지 않는다")
        XCTAssertGreaterThanOrEqual(firings.first ?? 0, 24 + W.silenceSeconds)
        // 30 s 뒤에 첫 값이 와도 이미 난 알림을 다시 내지 않는다(그 값은 '복구'다).
        XCTAssertEqual(simulate(cmLiveUntil: 24, hkReceipts: [60, 80, 100]).count, 1, "늦게 온 HK가 알림을 다시 내거나 지운다")
    }

    // 수락 시나리오 3: 한계 대역 hover 동안 HK keep-alive가 2 s마다 오고(CM이 수심을 준다) CM이 멈춘 뒤 침묵하면 알린다 — keep-alive는 온 것이 아니다.
    func testBandKeepAliveHealthKitThenSilenceAfterCoreMotionStopsWarnsAtThirtySeconds() {
        let keepAlive = stride(from: 21.0, through: 200.0, by: 2.0).map { $0 }
        let firings = simulate(hkPrimaryAt: 20, cmLiveUntil: 200, hkReceipts: keepAlive)
        XCTAssertEqual(firings.count, 1, "hover하다 CM이 멈춘 다이브가 영영 알리지 못한다(keep-alive를 '온 것'으로 센다)")
        XCTAssertEqual(firings.first ?? -1, 200 + W.silenceSeconds, accuracy: 1.0)
        // CM이 멈추기 직전·직후(살아 있는 2 s 창 안)에 온 keep-alive도 세지 않는다.
        let nearStop = simulate(hkPrimaryAt: 20, cmLiveUntil: 200, hkReceipts: [199, 200, 201, 202])
        XCTAssertEqual(nearStop.count, 1)
        XCTAssertEqual(nearStop.first ?? -1, 200 + W.silenceSeconds, accuracy: 1.0)
        // 창 밖(CM이 멈춘 3 s 뒤)의 첫 도착은 센다.
        XCTAssertTrue(simulate(hkPrimaryAt: 20, cmLiveUntil: 200, hkReceipts: [203]).isEmpty)
    }

    // 수락 시나리오 4: CM 수심이 아예 없다(Motion & Fitness 거부) — HK 주 소스가 된 30 s 뒤에 알린다.
    func testWithoutAnyCoreMotionDepthTheWarningFollowsThirtySecondsAfterTheHealthKitSourceBecamePrimary() {
        let firings = simulate(hkPrimaryAt: 20, cmLiveUntil: nil)
        XCTAssertEqual(firings.count, 1)
        XCTAssertEqual(firings.first ?? -1, 20 + W.silenceSeconds, accuracy: 0.001)
        // HK를 주 소스로 만든 측정(주 소스 시각 1 s 전)은 '받은 것'이다 — 그 뒤 25 s 주기로 흐르면 알리지 않는다.
        XCTAssertTrue(simulate(hkPrimaryAt: 20, cmLiveUntil: nil, hkReceipts: stride(from: 19.0, through: 590, by: 25).map { $0 }).isEmpty,
                      "HK를 주 소스로 만든 측정을 '받지 않은 것'으로 셌다")
        // 주 소스 뒤 첫 값이 29 s에 오면 알리지 않는다.
        XCTAssertTrue(simulate(hkPrimaryAt: 20, cmLiveUntil: nil, hkReceipts: [49, 74]).isEmpty)
    }

    // 수락 시나리오 5: 워크아웃이 돌면 절대 알리지 않는다.
    func testARunningWorkoutNeverWarns() {
        XCTAssertTrue(simulate(workoutActive: true, cmLiveUntil: 24).isEmpty, "워크아웃이 돌고 있는데 알린다")
        XCTAssertTrue(simulate(workoutActive: true, cmLiveUntil: nil).isEmpty)
    }

    func testOutsideADepthDiveNeverWarns() {
        XCTAssertTrue(simulate(context: W.DiveContext.notDiving).isEmpty)
        XCTAssertEqual(simulate(context: dip).count, 1)
    }

    // CoreMotion이 살아 있는 동안은 알리지 않는다 — 5.5 m에 3분 머문 얕은 다이브, 6 m 행, 대역에 걸친 안전정지. 워크아웃이 없고 HK 수심도 안 와도 CoreMotion이 수심원이다.
    // 단, 이 시뮬레이션의 'CM이 살아 있다'는 증거(cmMeasurementSuppliesDepth)가 선 구간이다 — 한계 상태 보고(.pastMaxDepth, 6.0~6.6 m)의 값은 증거가 아니므로(아래
    //   testAHoverOnPastMaxDepthReports…) ratioOnly 매핑(대역에서도 한계 상태를 보고하지 않는다)에서만 이 성질이 성립한다. limitStates에서는 6.0 m 위쪽 hover가 증거 밖이다.
    func testHoveringInTheLimitBandWithCoreMotionAliveNeverWarns() {
        XCTAssertTrue(simulate(cmLiveUntil: 400, until: 400).isEmpty,
                      "CoreMotion이 1 Hz로 수심을 주는 한계 대역에서 알렸다")
    }

    // CM이 멈췄다 돌아왔다 다시 멈추면 침묵은 마지막으로 멈춘 시각부터 센다 — CM의 마지막 수심 나이가 작아졌다가 다시 자란다.
    // 앞 침묵 중의 HK 도착(나이가 CM 나이보다 크다 = CM의 마지막 수심보다 앞)은 두 번째 침묵을 지우지 않는다.
    func testTheSilenceRestartsWhenCoreMotionComesBackAndStopsAgain() {
        XCTAssertFalse(fire(primary: 100, cmAge: 0), "CM이 막 수심을 줬는데 알린다")
        XCTAssertFalse(fire(primary: 100, cmAge: 25), "복귀 뒤 다시 멈춘 지 25 s다")
        XCTAssertTrue(fire(primary: 100, cmAge: 30, sinceSample: 55), "앞 침묵 중의 HK 도착이 두 번째 침묵을 지운다")
        XCTAssertFalse(fire(primary: 100, cmAge: 30, sinceSample: 10), "두 번째 침묵 중 10 s 전에 HK가 왔는데 알린다")
    }

    // 한 번만(프리다이브는 세션마다 한 번) — 두 번째 잠수에서 다시 서지 않는다는 시험은 센서 매니저의 latch가 하고, 여기는 판정의 alreadyFired를 본다.
    func testAlreadyFiredNeverFiresAgain() {
        XCTAssertFalse(fire(primary: 500, cmAge: 400, fired: true))
    }

    // MARK: - 햅틱: 같은 순간의 다른 실패 햅틱·곧 설 SENSOR LOST·이미 나간 '복구'에 비킨다 (2.2.2)

    private typealias H = DeepSourceWarningHaptic
    private let hapticToastAt = Date(timeIntervalSinceReferenceDate: 900_000_000)

    // otherSecondsBeforeToast: 다른 실패 햅틱이 토스트보다 몇 초 앞에 울렸는가(음수 = 토스트 뒤). dueIn: SENSOR LOST가 서기까지 남은 시간.
    // recheckAfterFirst: nil이면 첫 판정(토스트 뒤 settleSeconds), 있으면 첫 판정 뒤 그만큼 지난 다시 보기.
    private func verdict(otherSecondsBeforeToast: TimeInterval? = nil, dueIn: TimeInterval = 60, resumed: Bool = false,
                         recheckAfterFirst: TimeInterval? = nil) -> H.Verdict {
        let now = hapticToastAt.addingTimeInterval(H.settleSeconds + (recheckAfterFirst ?? 0))
        return H.decide(toastAt: hapticToastAt, now: now,
                        otherFailureHapticAt: otherSecondsBeforeToast.map { hapticToastAt.addingTimeInterval(-$0) },
                        sensorLostDueIn: dueIn, depthResumedSinceToast: resumed, isRecheck: recheckAfterFirst != nil)
    }

    func testTheHapticConstantsKeepTheOwnerWindowAndAFiniteWait() {
        XCTAssertEqual(H.yieldWindowSeconds, 3, "오너 지시: 3 s 안의 다른 실패 햅틱에 비킨다")
        // 토스트를 판정하는 펌프 타이머와 SENSOR LOST를 판정하는 tick1s는 독립한 1 Hz 타이머다 — 어긋남은 최대 1 s. 그보다 짧게 기다리면 이미 선 SENSOR LOST를 못 본다.
        XCTAssertGreaterThan(H.settleSeconds, 1.0)
        XCTAssertGreaterThanOrEqual(H.settleSeconds, H.yieldWindowSeconds, "앞뒤 3 s라는 말이 성립하지 않는다 — 기다림이 창보다 짧다")
        XCTAssertEqual(H.sensorLostMarginSeconds, 1, "SENSOR LOST를 기다리는 여유가 1 Hz 틱 한 주기가 아니다")
        XCTAssertGreaterThanOrEqual(H.recheckSlackSeconds, 1.0, "다시 보기가 SENSOR LOST의 첫 박자(틱 한 주기 안)를 지나치지 못한다")
        XCTAssertEqual(H.maxWaitSeconds, 8.5, accuracy: 1e-9, "토스트 뒤 햅틱이 늦어질 수 있는 한도가 바뀌었다 — 문서(CLAUDE.md·심사 노트)와 함께 고칠 것")
    }

    func testTheToastHapticYieldsToAnyFailureHapticWithinThreeSecondsOfTheToast() {
        XCTAssertEqual(verdict(), .play, "다른 실패 햅틱이 없고 SENSOR LOST도 멀었는데 비킨다")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: 600), .play, "앞 다이브의 실패 햅틱에 비킨다")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: 3.001), .play, "3 s 밖의 실패 햅틱에 비킨다")
        for other in [3.0, 1.0, 0.0, -1.0, -H.settleSeconds] {
            XCTAssertEqual(verdict(otherSecondsBeforeToast: other), .yieldToFailureHaptic, "토스트 앞뒤 3 s 안(\(other) s 전)의 실패 햅틱이 있는데 두 번 울린다")
        }
        // 이미 울린 햅틱이 있으면 SENSOR LOST가 곧 서더라도 미루지 않고 비킨다(다시 볼 필요가 없다).
        XCTAssertEqual(verdict(otherSecondsBeforeToast: 0, dueIn: 1), .yieldToFailureHaptic)
    }

    // 리뷰 A1: 첫 판정 시각까지 울린 햅틱만 보면 그 뒤에 서는 SENSOR LOST를 못 본다. 곧 서는 SENSOR LOST(남은 시간 ≤ 3 + 1 s)는 지금 울리지 않고 한 번 다시 본다.
    func testASensorLostThatIsStillToComeDefersTheHapticAndRechecksOnce() {
        // 남은 시간 → 기대(다시 보기까지 = 남은 시간 + 1.5 s). 경계: 4 s까지 미루고 4 s를 넘으면 지금 울린다.
        let rows: [(dueIn: TimeInterval, expected: H.Verdict)] = [
            (0.5, .recheck(after: 2.0)),
            (2, .recheck(after: 3.5)),
            (3, .recheck(after: 4.5)),
            (4, .recheck(after: 5.5)),
            (4.001, .play),
            (6, .play),
            (30, .play),
            (.infinity, .play),
            // 이미 섰다(0 이하)·섰는지 모른다(NaN·-inf): 첫 박자가 아직 안 울렸을 수 있다(틱 한 주기 안) — 지금 울리지 않고 다시 본다.
            (0, .recheck(after: 1.5)),
            (-3, .recheck(after: 1.5)),
            (-.infinity, .recheck(after: 1.5)),
            (.nan, .recheck(after: 1.5)),
        ]
        for (dueIn, expected) in rows {
            XCTAssertEqual(verdict(dueIn: dueIn), expected, "SENSOR LOST까지 \(dueIn) s")
        }
        // 미룬 판정은 하드캡 안에서 끝난다: settle + 다시 보기 ≤ maxWaitSeconds.
        for tenth in -100...400 {
            if case .recheck(let after) = verdict(dueIn: Double(tenth) / 10) {
                XCTAssertLessThanOrEqual(H.settleSeconds + after, H.maxWaitSeconds + 1e-9, "남은 시간 \(Double(tenth) / 10) s: 햅틱이 \(H.settleSeconds + after) s까지 밀린다")
            }
        }
    }

    // 다시 보기: SENSOR LOST가 첫 박자를 울렸으면(방금 3 s 안) 비키고, 울리지 않았으면(출수 완화·AOD 틱 중단·늦은 HK) 울린다. 두 번째 미룸은 만들지 않는다.
    func testTheRecheckYieldsOnlyToAFailureHapticThatJustPlayedAndNeverDefersAgain() {
        // 다시 볼 때 now = 토스트 + 3 + 3.5 = 6.5 s. 다른 실패 햅틱의 위치는 토스트 기준이다.
        XCTAssertEqual(verdict(dueIn: 2, recheckAfterFirst: 3.5), .play, "SENSOR LOST가 서지 않았는데 토스트가 햅틱 없이 끝난다")
        XCTAssertEqual(verdict(dueIn: 0, recheckAfterFirst: 3.5), .play)
        XCTAssertEqual(verdict(dueIn: .nan, recheckAfterFirst: 3.5), .play, "다시 보기가 또 미룬다")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: -3.6, dueIn: 2, recheckAfterFirst: 3.5), .yieldToFailureHaptic, "방금(2.9 s 전) 울린 SENSOR LOST 첫 박자와 겹친다")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: -3.5, dueIn: 2, recheckAfterFirst: 3.5), .yieldToFailureHaptic, "경계: 정확히 3 s 전")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: -3.49, dueIn: 2, recheckAfterFirst: 3.5), .play, "3 s보다 오래된 박자(3.01 s 전)에 비킨다 — 앞뒤 3 s 밖이다")
        XCTAssertEqual(verdict(otherSecondsBeforeToast: -6.4, dueIn: 2, recheckAfterFirst: 3.5), .yieldToFailureHaptic, "SENSOR LOST의 3 s 반복 박자가 창 안에 있는데 울린다")
        for tenth in -100...400 {
            for other in [nil, -6.0, -3.0, 0.0] as [TimeInterval?] {
                for resumed in [false, true] {
                    if case .recheck = verdict(otherSecondsBeforeToast: other, dueIn: Double(tenth) / 10, resumed: resumed, recheckAfterFirst: 3.5) {
                        XCTFail("다시 보기가 또 다시 보기를 만든다 — 햅틱이 끝없이 밀린다")
                    }
                }
            }
        }
    }

    // 리뷰 F1: 'Depth readings resumed'가 이미 토스트를 거두었으면 실패 햅틱도 거둔다 — 성공 햅틱 뒤에 실패 햅틱이 오지 않는다.
    func testTheToastHapticIsWithdrawnOnceTheDepthReadingsResumed() {
        for other in [nil, 600, 3.001, 1.0, -1.0] as [TimeInterval?] {
            for dueIn in [60, 6, 2, 0, -5, .nan] as [TimeInterval] {
                XCTAssertEqual(verdict(otherSecondsBeforeToast: other, dueIn: dueIn, resumed: true), .withdrawnDepthResumed,
                               "복구 뒤에도 토스트 햅틱이 남는다 — other=\(String(describing: other)) dueIn=\(dueIn)")
                XCTAssertEqual(verdict(otherSecondsBeforeToast: other, dueIn: dueIn, resumed: true, recheckAfterFirst: 3.5), .withdrawnDepthResumed)
            }
        }
        XCTAssertEqual(verdict(resumed: false), .play, "복구가 없는데 거둔다")
    }

    // 닫는 성질: SENSOR LOST가 서는 모든 시각 격자(첫 판정 시점의 남은 시간 −6~12 s, 틱 위상 0~1 s)에서, 이 규칙이 고른 토스트 햅틱 시각은 SENSOR LOST의 모든 햅틱
    //   (첫 박자 + 3 s 반복)과 3 s보다 멀다. 기대값은 규칙이 아니라 절대 시각으로 따로 계산한다 — 규칙에서 SENSOR LOST 조건을 지우면 남은 시간 ≤ 3 s 구간에서 깨진다.
    //   시각은 토스트 기준 초다. 첫 판정 D = settleSeconds. SENSOR LOST의 첫 박자 S = D + 남은 시간 + 틱 위상(서는 순간 뒤 첫 틱) — 남은 시간이 0 이하면 이미 서 있다.
    func testNoToastHapticFallsWithinThreeSecondsOfAnySensorLostHapticAcrossTheTimingGrid() {
        var violations: [String] = []
        var plays = 0, rechecks = 0, yields = 0
        let phases = (0..<10).map { Double($0) / 10 } + [0.999]
        for dueTenths in -60...120 {
            let dueIn = Double(dueTenths) / 10
            for phase in phases {
                let decisionAt = H.settleSeconds
                let beats = (0...20).map { decisionAt + dueIn + phase + 3 * Double($0) }
                func lastBeat(atOrBefore t: Double) -> Date? {
                    beats.filter { $0 <= t + 1e-9 }.max().map { hapticToastAt.addingTimeInterval($0) }
                }
                let v1 = H.decide(toastAt: hapticToastAt, now: hapticToastAt.addingTimeInterval(decisionAt),
                                  otherFailureHapticAt: lastBeat(atOrBefore: decisionAt), sensorLostDueIn: dueIn,
                                  depthResumedSinceToast: false, isRecheck: false)
                var playedAt: Double?
                switch v1 {
                case .play:
                    playedAt = decisionAt
                    plays += 1
                case .yieldToFailureHaptic, .withdrawnDepthResumed:
                    yields += 1
                case .recheck(let after):
                    rechecks += 1
                    let again = decisionAt + after
                    let v2 = H.decide(toastAt: hapticToastAt, now: hapticToastAt.addingTimeInterval(again),
                                      otherFailureHapticAt: lastBeat(atOrBefore: again), sensorLostDueIn: dueIn - after,
                                      depthResumedSinceToast: false, isRecheck: true)
                    if v2 == .play { playedAt = again; plays += 1 } else { yields += 1 }
                }
                guard let at = playedAt else { continue }
                if let clash = beats.first(where: { abs($0 - at) <= H.yieldWindowSeconds + 1e-9 }) {
                    violations.append("남은 시간 \(dueIn) s 위상 \(phase): 토스트 햅틱 \(at) s ↔ SENSOR LOST 박자 \(clash) s")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "토스트 햅틱이 SENSOR LOST와 3 s 안에서 겹친다 — \(violations.count)건, 예: \(violations.prefix(3))")
        // 격자가 세 길을 모두 지난다(그러지 않으면 시험이 비어 있다).
        XCTAssertGreaterThan(plays, 0)
        XCTAssertGreaterThan(rechecks, 0)
        XCTAssertGreaterThan(yields, 0)
    }

    // MARK: - DepthAvailabilityPolicy.secondsUntilUnavailable: decide와 같은 한계

    func testSecondsUntilUnavailableReadsTheSameLimitAsTheVerdict() {
        for hkPrimary in [false, true] {
            for received in [false, true] {
                for tenths in -50...800 {
                    let age = Double(tenths) / 10
                    let until = DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: age, hkIsPrimary: hkPrimary, receivedThisDive: received)
                    let verdict = DepthAvailabilityPolicy.decide(clockAge: age, hkIsPrimary: hkPrimary, receivedThisDive: received)
                    XCTAssertEqual(until < 0, verdict.unavailable, "age=\(age) hkPrimary=\(hkPrimary) received=\(received): 남은 시간 \(until)이 SENSOR LOST 판정과 다르다")
                }
            }
        }
        XCTAssertEqual(DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: 12, hkIsPrimary: true, receivedThisDive: true), 18, accuracy: 1e-9)
        XCTAssertEqual(DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: 12, hkIsPrimary: false, receivedThisDive: true), 3, accuracy: 1e-9)
        XCTAssertEqual(DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: 12, hkIsPrimary: true, receivedThisDive: false), 3, accuracy: 1e-9)
        XCTAssertEqual(DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: .nan, hkIsPrimary: true, receivedThisDive: true), -.infinity)
        XCTAssertEqual(DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: .infinity, hkIsPrimary: false, receivedThisDive: true), -.infinity)
    }

    // MARK: - CoreMotion이 '지금 수심'을 주는가 (cmSupplyingDepth의 원천)

    // 한계 초과·센서 오류 보고의 수심, 그리고 권한 최대 수심 이상에서 앞 측정과 똑같이 반복된 값(한계에 고정된 값)은 공급이 아니다.
    // 그런 값을 공급으로 세면 20 m에서 6 m 근처에 멈춘 수심이 보이는 동안 마지막 남은 경고(이 경고)까지 침묵한다.
    func testWhichCoreMotionMeasurementsSupplyDepth() {
        // (상태, 수심, 앞 수심, 권한 최대 수심) → 공급인가
        let rows: [(CMDepthLimitState, Double?, Double?, Double?, Bool)] = [
            (.submergedDeep, 3.0, nil, 6, true),
            (.submergedDeep, 3.0, 3.0, 6, true),           // 권한 최대 아래의 같은 값 — 머무는 다이버
            (.submergedShallow, 0.8, 0.7, 6, true),
            (.approachingMaxDepth, 5.8, 5.7, 6, true),       // 한계 대역의 실측
            (.approachingMaxDepth, 5.99, 5.99, 6, true),
            (.approachingMaxDepth, 6.0, nil, 6, true),       // 첫 측정 — 고정인지 아직 모른다
            (.approachingMaxDepth, 6.2, 6.1, 6, true),       // 최대 이상이어도 움직이면 실측
            (.approachingMaxDepth, 6.0, 6.0, 6, false),      // 최대에 고정
            (.approachingMaxDepth, 6.6, 6.6, 6, false),
            (.submergedDeep, 6.3, 6.3, 6, false),
            (.unknown, 6.0, 6.0, nil, false),                // 최대를 모르면 기본 6 m
            (.unknown, 6.0, 6.0, 0, false),
            (.unknown, 6.0, 6.0, -1, false),
            (.unknown, 6.0, 6.0, .nan, false),
            (.unknown, 5.0, 5.0, 40, true),                  // 깊은 엔타이틀먼트의 최대 아래
            (.unknown, 2.0, nil, 6, true),
            (.pastMaxDepth, 6.6, 6.5, 6, false),             // 한계 초과 보고의 값
            (.pastMaxDepth, 7.0, nil, 6, false),
            (.sensorDepthError, 3.0, 2.9, 6, false),         // 센서 오류 보고의 값
            (.sensorDepthError, 6.0, nil, 6, false),
            (.submergedDeep, nil, 3.0, 6, false),
            (.submergedDeep, .nan, 3.0, 6, false),
            (.submergedDeep, .infinity, 3.0, 6, false),
        ]
        for (state, depth, previous, maximum, expected) in rows {
            XCTAssertEqual(W.cmMeasurementSuppliesDepth(state: state, depth: depth, previousDepth: previous, maximumDepth: maximum),
                           expected, "\(state) depth=\(String(describing: depth)) prev=\(String(describing: previous)) max=\(String(describing: maximum))")
        }
    }

    // 실제 DiveSensorManager: 공급의 증거가 된 마지막 CM 측정이 2 s 안일 때만 cmSupplyingDepth다.
    @MainActor
    func testTheRealSensorManagerCountsOnlyLiveCoreMotionDepth() async throws {
        let suiteName = "DeepSourceWarningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func manager() -> DiveSensorManager {
            let sm = DiveSensorManager()
            sm.depthDiagnosticsDefaults = defaults
            sm.setDiveActive(true)
            return sm
        }
        func measure(_ sm: DiveSensorManager, _ depth: Double?, _ state: CMDepthLimitState, at t: Date) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state, maximumDepthMeters: 6,
                                                                  measuredAt: t))
        }
        let base = Date().addingTimeInterval(-10)

        // 한계 대역의 실측 → 공급. 그 뒤 한계 초과 보고가 값을 실어 와도 공급이 아니다 — 2 s 뒤 '공급 안 함'.
        let past = manager()
        measure(past, 6.1, .approachingMaxDepth, at: base)
        XCTAssertTrue(past.cmSuppliesLiveDepth(at: base.addingTimeInterval(1)))
        for i in 1...5 { measure(past, 6.6, .pastMaxDepth, at: base.addingTimeInterval(Double(i))) }
        XCTAssertFalse(past.cmSuppliesLiveDepth(at: base.addingTimeInterval(5.5)),
                       "값을 실은 한계 초과 보고를 공급으로 셌다 — 6 m에 멈춘 수심 위에서 깊은 수심원 경고가 침묵한다")
        past.stopDiveWorkout()
        past.setDiveActive(false)

        // 최대에 고정된 값의 반복 → 첫 측정만 공급.
        let pegged = manager()
        for i in 0...4 { measure(pegged, 6.0, .approachingMaxDepth, at: base.addingTimeInterval(Double(i))) }
        XCTAssertFalse(pegged.cmSuppliesLiveDepth(at: base.addingTimeInterval(4.5)), "최대에 고정된 CM 값을 공급으로 셌다")
        pegged.stopDiveWorkout()
        pegged.setDiveActive(false)

        // 센서 오류 보고의 값 → 공급 아님.
        let faulty = manager()
        measure(faulty, 3.0, .sensorDepthError, at: base)
        XCTAssertFalse(faulty.cmSuppliesLiveDepth(at: base.addingTimeInterval(0.5)), "센서 오류 보고의 값을 공급으로 셌다")
        faulty.stopDiveWorkout()
        faulty.setDiveActive(false)

        // 대조: 대역에서 움직이는 실측은 계속 공급이다(F08 — 그동안 '6 m 아래 수심 없음'은 거짓이다).
        let live = manager()
        for (i, depth) in [5.9, 6.0, 6.1, 6.15, 6.2].enumerated() {
            measure(live, depth, .approachingMaxDepth, at: base.addingTimeInterval(Double(i)))
        }
        XCTAssertTrue(live.cmSuppliesLiveDepth(at: base.addingTimeInterval(4.5)))
        live.stopDiveWorkout()
        live.setDiveActive(false)
    }

    func testTheSensorManagerStampsLiveCoreMotionDepthOnlyThroughTheRule() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App/DiveSensorManager.swift")
        let src = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
        XCTAssertTrue(src.contains("let previousCMDepth = latestCMDepth latestCMDepth = cmDepth lastCMDepthTime = update.measuredAt if DeepSourceWarning.cmMeasurementSuppliesDepth(state: update.state, depth: cmDepth, previousDepth: previousCMDepth, maximumDepth: update.maximumDepthMeters) { lastLiveCMDepthAt = update.measuredAt cmLiveDepthEndedAt = update.measuredAt }"),
                      "공급의 증거를 찍는 자리가 판정(cmMeasurementSuppliesDepth)을 거치지 않거나 오류가 지우지 않는 시계(cmLiveDepthEndedAt)를 같이 찍지 않는다")
        XCTAssertEqual(src.components(separatedBy: "lastLiveCMDepthAt = update.measuredAt").count - 1, 1)
        XCTAssertEqual(src.components(separatedBy: "cmLiveDepthEndedAt = update.measuredAt").count - 1, 1, "침묵 시작 시계를 찍는 자리가 늘었다")
        // 리셋은 다이브 완전 초기화뿐이다. CoreMotion 오류 처리(handleCMSensorError)는 cmSuppliesLiveDepth만 내리고 침묵 시작 시계는 건드리지 않는다(리뷰 A2·F2).
        XCTAssertEqual(src.components(separatedBy: "cmLiveDepthEndedAt = .distantPast").count - 1, 1, "침묵 시작 시계를 지우는 자리가 완전 초기화 하나가 아니다")
        let handler = try XCTUnwrap(src.range(of: "private func handleCMSensorError(_ error: Error) {"))
        let handlerBody = String(src[handler.upperBound...].prefix(900))
        let handlerEnd = try XCTUnwrap(handlerBody.range(of: "diveError(\"CM sensor error:"))
        let errorPath = String(handlerBody[..<handlerEnd.lowerBound])
        XCTAssertTrue(errorPath.contains("lastLiveCMDepthAt = .distantPast"), "오류가 CM이 지금 수심을 준다는 증거를 지우지 않는다")
        XCTAssertFalse(errorPath.contains("cmLiveDepthEndedAt"), "CoreMotion 오류가 침묵 시작 시계를 건드린다 — 한계 대역을 맴돌다 오류가 난 다이브가 곧바로 알린다")
        XCTAssertTrue(src.contains("func cmSuppliesLiveDepth(at now: Date) -> Bool { now.timeIntervalSince(lastLiveCMDepthAt) <= HKDepthPump.cmSilenceSeconds }"))
        XCTAssertFalse(src.contains("cmSupplyingDepth: now.timeIntervalSince(lastCMDepthTime)"),
                       "경고가 다시 '아무 CM 수심이든'을 공급으로 센다")
    }

    // MARK: - 실제 DiveSensorManager 배선 (2.2.2)

    @MainActor
    private func ingestHK(_ sm: DiveSensorManager, _ depth: Double, measuredAt: Date) {
        let reading = HKDepthReading.builderReading(mostRecentMeters: depth, intervalEnd: measuredAt)!
        sm.ingestHKDepth([reading], via: .builder)
    }

    @MainActor
    private func cmUpdate(_ sm: DiveSensorManager, _ depth: Double?, _ state: CMDepthLimitState, at t: Date) {
        sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state, maximumDepthMeters: 6, measuredAt: t))
    }

    // 판정의 나머지 입력(주 소스 시각 · 재실행 횟수 · 맥락)은 시험이 정하고, CM의 마지막 수심과 'CM이 멈춘 동안의 HK 도착' 두 시계는 실제 센서 매니저가 쌓은 값이다.
    @MainActor
    private func decision(_ sm: DiveSensorManager, secondsLater: TimeInterval, primary: TimeInterval = 90) -> (fires: Bool, input: W.Input) {
        var input = sm.deepSourceWarningInput(at: Date().addingTimeInterval(secondsLater))
        input.context = scuba
        input.hkPrimarySeconds = primary
        input.pumpRequeriesSincePrimary = 8
        return (W.shouldFire(input), input)
    }

    @MainActor
    func testTheRealSensorManagerCountsOnlyHealthKitDepthThatArrivesWhileCoreMotionIsSilent() async throws {
        let suiteName = "DeepSourceWarningTests.arrival.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func manager() -> DiveSensorManager {
            let sm = DiveSensorManager()
            sm.depthDiagnosticsDefaults = defaults
            sm.setDiveActive(true)
            return sm
        }

        // A. 한계 대역 hover: CM이 방금 수심을 줬고 그 옆에 HK keep-alive가 온다 — 온 것으로 세지 않는다. CM이 멈추고 30 s가 지나면 알린다.
        let hover = manager()
        cmUpdate(hover, 5.9, .approachingMaxDepth, at: Date())
        ingestHK(hover, 6.3, measuredAt: Date())
        XCTAssertGreaterThan(hover.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1_000_000,
                             "살아 있는 CM 옆의 keep-alive HK를 '온 것'으로 셌다 — hover하다 CM이 멈춘 다이브가 영영 알리지 못한다")
        XCTAssertFalse(decision(hover, secondsLater: 25).fires, "CM이 멈춘 지 25 s다")
        XCTAssertTrue(decision(hover, secondsLater: 31).fires, "keep-alive 뒤 CM이 멈추고 30 s가 지났는데 알리지 않는다")
        XCTAssertEqual(decision(hover, secondsLater: 31).input.secondsSinceCMLiveDepth, 31, accuracy: 0.5)
        hover.stopDiveWorkout()
        hover.setDiveActive(false)

        // B. CM이 멈춘 3 s 뒤(살아 있는 2 s 창 밖)에 온 첫 HK — 온 것이다. 그 뒤로는 알리지 않는다.
        let later = manager()
        cmUpdate(later, 5.9, .approachingMaxDepth, at: Date().addingTimeInterval(-3))
        ingestHK(later, 7.0, measuredAt: Date())
        XCTAssertLessThan(later.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1, "CM이 멈춘 뒤에 온 HK를 '온 것'으로 세지 않았다")
        for t in [20.0, 28.0, 31.0, 90.0] {
            XCTAssertFalse(decision(later, secondsLater: t).fires, "CM이 멈춘 3 s 뒤에 HK가 왔는데 \(t) s 뒤에 알린다")
        }
        later.stopDiveWorkout()
        later.setDiveActive(false)

        // C. 0 근처로 버릴 값(수락 판정이 버린다)은 CM이 멈춘 뒤에 와도 온 것이 아니다.
        let noise = manager()
        let base = Date().addingTimeInterval(-12)
        for (i, depth) in [3.0, 4.2, 5.4, 6.5].enumerated() {
            cmUpdate(noise, depth, .submergedDeep, at: base.addingTimeInterval(Double(i)))
        }
        cmUpdate(noise, nil, .sensorDepthError, at: base.addingTimeInterval(4))
        ingestHK(noise, 0.1, measuredAt: Date().addingTimeInterval(-0.005))
        XCTAssertEqual(noise.rawDepth, 6.5, accuracy: 1e-9, "시나리오 불성립: 0 근처 값이 수심이 됐다")
        XCTAssertGreaterThan(noise.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1_000_000, "버린 0 근처 값을 '온 것'으로 셌다")
        XCTAssertTrue(decision(noise, secondsLater: 31).fires, "수심이 멈춘 채 버린 값이 알림을 가린다")
        noise.stopDiveWorkout()
        noise.setDiveActive(false)

        // D. CM 수심이 아예 없는 다이브(권한 거부): HK가 흐르면(CM이 수심을 준 적 없다) 온 것이다 — 기준은 HK 주 소스 시각이다.
        let noCM = manager()
        ingestHK(noCM, 8.0, measuredAt: Date())
        XCTAssertLessThan(noCM.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1)
        XCTAssertGreaterThan(noCM.deepSourceWarningInput(at: Date()).secondsSinceCMLiveDepth, 1_000_000, "CM 수심이 없었는데 CM 시계가 찍혀 있다")
        XCTAssertFalse(decision(noCM, secondsLater: 31, primary: 31).fires, "HK 주 소스가 된 뒤 HK가 온 다이브에 알린다")
        noCM.stopDiveWorkout()
        noCM.setDiveActive(false)

        // E. 한계 대역을 맴돌다(60 s) CoreMotion 오류가 난다(리뷰 A2·F2). 침묵의 시작은 CM이 마지막으로 수심을 준 시각 그대로다 — 오류가 지우지 않는다.
        //    (오류가 그 시계를 지우면 시작이 HK 주 소스 시각(맴돈 시간만큼 옛날)으로 되돌아가 HK가 흐르는데도 다음 펌프 틱에 알린다. 159까지는 keep-alive HK가 '온 것'이라 조용했다.)
        let errored = manager()
        let hoverBase = Date().addingTimeInterval(-60)
        for i in 0..<60 {
            cmUpdate(errored, 5.6 + Double(i % 7) * 0.05, .approachingMaxDepth, at: hoverBase.addingTimeInterval(Double(i)))
        }
        ingestHK(errored, 6.3, measuredAt: Date())
        XCTAssertGreaterThan(errored.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1_000_000, "시나리오 불성립: 살아 있는 CM 옆의 keep-alive HK를 '온 것'으로 셌다")
        XCTAssertTrue(errored.cmSuppliesLiveDepth(at: Date()), "시나리오 불성립: 오류 전에 CM이 수심을 주고 있지 않다")
        try await postCMSensorError(to: errored)
        XCTAssertFalse(errored.cmSuppliesLiveDepth(at: Date()), "오류 뒤에도 CM이 지금 수심을 준다고 읽는다")
        let afterError = errored.deepSourceWarningInput(at: Date())
        XCTAssertFalse(afterError.cmSupplyingDepth)
        XCTAssertEqual(afterError.secondsSinceCMLiveDepth, 1, accuracy: 0.6, "오류가 침묵의 시작을 지웠다 — CM이 마지막으로 수심을 준 1 s 전이어야 한다")
        XCTAssertFalse(decision(errored, secondsLater: 1, primary: 61).fires, "한계 대역을 맴돌다 CoreMotion 오류가 난 다이브가 곧바로 알린다")
        XCTAssertFalse(decision(errored, secondsLater: 27, primary: 87).fires, "CM의 마지막 수심 28 s 뒤다")
        XCTAssertTrue(decision(errored, secondsLater: 31, primary: 91).fires, "오류 뒤 HK가 안 오고 CM의 마지막 수심 32 s가 지났는데 알리지 않는다")
        errored.stopDiveWorkout()
        errored.setDiveActive(false)

        // E 대조: 오류 1 s 뒤 HK가 한 번 오면(CM이 멈춘 뒤의 도착) 그 뒤로는 알리지 않는다.
        let erroredThenHK = manager()
        for i in 0..<60 {
            cmUpdate(erroredThenHK, 5.6 + Double(i % 7) * 0.05, .approachingMaxDepth, at: hoverBase.addingTimeInterval(Double(i)))
        }
        try await postCMSensorError(to: erroredThenHK)
        ingestHK(erroredThenHK, 6.4, measuredAt: Date())
        XCTAssertLessThan(erroredThenHK.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1, "오류 뒤에 온 HK를 '온 것'으로 세지 않았다")
        for t in [1.0, 27.0, 31.0, 90.0] {
            XCTAssertFalse(decision(erroredThenHK, secondsLater: t, primary: 60 + t).fires, "오류 뒤 HK가 왔는데 \(t) s 뒤에 알린다")
        }
        erroredThenHK.stopDiveWorkout()
        erroredThenHK.setDiveActive(false)

        // F. 반대 결함: 깊은 구간에서 CM이 멈춘 동안 HK가 왔고(옛 도착), 그 뒤 6 m 정지에서 CM이 다시 살아났다가 오류가 나고 진짜 침묵이 이어진다.
        //    옛 도착이 이번 침묵을 지워서는 안 된다 — 오류가 시계를 지우면 옛 도착이 '시작 이후'로 읽혀 영영 알리지 못한다.
        let deepThenStop = manager()
        ingestHK(deepThenStop, 12.0, measuredAt: Date())
        XCTAssertLessThan(deepThenStop.deepSourceWarningInput(at: Date()).secondsSinceHKSample, 1, "시나리오 불성립: 깊은 구간의 HK 도착이 찍히지 않았다")
        try await Task.sleep(nanoseconds: 30_000_000)
        for depth in [5.7, 5.8, 5.9] { cmUpdate(deepThenStop, depth, .approachingMaxDepth, at: Date()) }
        try await postCMSensorError(to: deepThenStop)
        XCTAssertFalse(decision(deepThenStop, secondsLater: 20, primary: 600).fires, "CM의 마지막 수심 20 s 뒤다")
        XCTAssertTrue(decision(deepThenStop, secondsLater: 31, primary: 631).fires, "옛 HK 도착이 6 m 정지·오류 뒤의 진짜 침묵을 지웠다")
        deepThenStop.stopDiveWorkout()
        deepThenStop.setDiveActive(false)
    }

    @MainActor
    private func postCMSensorError(to sm: DiveSensorManager) async throws {
        NotificationCenter.default.post(name: .CMSensorError, object: NSError(domain: "DeepSourceWarningTests", code: 1))
        for _ in 0..<100 where sm.lastCMSensorErrorAt == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(sm.lastCMSensorErrorAt, "시나리오 불성립: CoreMotion 오류가 센서 매니저에 닿지 않았다")
    }

    // 알려 둔 한계(리뷰 F3, 기기 확인 항목 9 전까지 그대로): CM이 6.0~6.6 m에서 한계 상태 보고(.pastMaxDepth)로 준 값은 화면 수심이 되지만 '지금 수심의 증거'는 아니다
    //   (cmMeasurementSuppliesDepth). 그 구간을 움직이는 값으로 맴돌고 새 HK 수심이 없으면 CM이 마지막으로 증거를 준 시각(5.9 m)부터 30 s 뒤 수심이 움직이는 동안에도 알림이 선다.
    //   CM의 실제 한계 대역 동작은 재지 못했다 — 기기에서 .pastMaxDepth 값이 움직이면 규칙의 .pastMaxDepth를 증거 쪽으로 옮기고(F3 2부) 이 시험을 뒤집는다.
    @MainActor
    func testAHoverOnPastMaxDepthReportsIsNotLiveEvidenceByDesignUntilTheDeviceCheck() async throws {
        let suiteName = "DeepSourceWarningTests.pastmax.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        let base = Date().addingTimeInterval(-41)
        cmUpdate(sm, 5.9, .approachingMaxDepth, at: base)
        var last = 5.9
        for i in 0..<40 {
            last = 6.1 + 0.05 * Double(i % 5)
            cmUpdate(sm, last, .pastMaxDepth, at: base.addingTimeInterval(Double(i + 1)))
        }
        XCTAssertEqual(sm.rawDepth, last, accuracy: 1e-9, "시나리오 불성립: 한계 초과 보고의 값이 화면 수심이 아니다")
        let input = sm.deepSourceWarningInput(at: Date())
        XCTAssertFalse(input.cmSupplyingDepth, "한계 초과 보고의 값을 증거로 센다 — 규칙을 바꿨다면 이 시험과 문서(심사 노트·CLAUDE.md)를 함께 뒤집을 것")
        XCTAssertEqual(input.secondsSinceCMLiveDepth, 41, accuracy: 1.0, "침묵의 시작이 마지막 증거(5.9 m)가 아니다")
        XCTAssertTrue(decision(sm, secondsLater: 0, primary: 41).fires, "알려 둔 한계가 사라졌다 — 문서(심사 노트 A·CLAUDE.md)를 고칠 것")
        sm.stopDiveWorkout()
        sm.setDiveActive(false)
    }

    // 소스 배선: 입력은 deepSourceWarningInput 한 곳에서 만들고, CM이 멈춘 동안의 도착은 순수 규칙(countsAsDeliveryAfterCoreMotionStopped)을 거쳐서만 찍는다.
    func testTheSensorManagerBuildsTheInputInOnePlaceAndStampsArrivalsOnlyThroughTheRule() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App/DiveSensorManager.swift")
        let src = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
        XCTAssertTrue(src.contains("func deepSourceWarningInput(at now: Date) -> DeepSourceWarning.Input { DeepSourceWarning.Input( context: deepSourceWarningContext(), hkPrimarySeconds: hkNeededSince.map { now.timeIntervalSince($0) }, secondsSinceCMLiveDepth: now.timeIntervalSince(cmLiveDepthEndedAt), secondsSinceHKSample: now.timeIntervalSince(lastHKDepthDeliveryWhileCMSilentAt), workoutActive: isWorkoutActive && !workoutCollectionDegraded, pumpRequeriesSincePrimary: hkNeededSince.map { hkPump.requeries(since: $0) } ?? 0, alreadyFired: deepSourceWarningFiredThisDive, cmSupplyingDepth: cmSuppliesLiveDepth(at: now)) }"),
                      "경고 입력의 배선이 바뀌었다 — 오류가 지우지 않는 CM의 마지막 수심 시계(cmLiveDepthEndedAt)와 CM이 멈춘 동안의 HK 도착 시계가 둘 다 들어가야 한다")
        XCTAssertTrue(src.contains("private func checkDeepSourceWarning() { let now = Date() let input = deepSourceWarningInput(at: now) guard DeepSourceWarning.shouldFire(input) else { return }"))
        XCTAssertTrue(src.contains("if DeepSourceWarning.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: isNewMeasurement, nearZeroNoise: nearZeroNoise, cmSupplyingDepth: cmSuppliesLiveDepth(at: now)) { lastHKDepthDeliveryWhileCMSilentAt = now }"),
                      "CM이 멈춘 동안의 도착을 순수 규칙 없이 찍는다")
        XCTAssertEqual(src.components(separatedBy: "lastHKDepthDeliveryWhileCMSilentAt = now").count - 1, 1, "도착 시계를 찍는 자리가 늘었다")
        XCTAssertEqual(src.components(separatedBy: "lastHKDepthDeliveryWhileCMSilentAt = .distantPast").count - 1, 1, "세션 완전 초기화가 도착 시계를 지우지 않는다")
        XCTAssertFalse(src.contains("lastFreshHKDepthSampleAt"), "종전의 '주 소스 이후 아무 HK나 왔다' 시계가 남아 있다")
    }

    // 다이브 화면: 토스트 문장은 즉시, 햅틱은 settleSeconds 뒤에 순수 규칙(DeepSourceWarningHaptic.decide)이 정한다 — 이미 울린 다른 실패 햅틱, 곧 설 SENSOR LOST,
    // 이미 나간 '복구'를 본다. 실패 햅틱이 한 길(playHaptic)로만 시각을 남긴다.
    func testTheViewYieldsTheToastHapticToOtherFailureHaptics() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App/DiveMainView.swift")
        let src = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
        let present = try XCTUnwrap(src.range(of: "private func presentDeepSourceWarning() {"))
        let decideStart = try XCTUnwrap(src.range(of: "private func decideDeepSourceHaptic(toastAt: Date, restoredCountAtToast: Int, isRecheck: Bool) {"))
        let contextStart = try XCTUnwrap(src.range(of: "private var deepSourceWarningDiveContext:"))
        let presentBody = String(src[present.upperBound..<decideStart.lowerBound])
        let decideBody = String(src[decideStart.upperBound..<contextStart.lowerBound])
        XCTAssertFalse(presentBody.hasPrefix(" addLog(\"🚨 No new depth reading below the CoreMotion limit for \\(Int(DeepSourceWarning.silenceSeconds)) s\", haptic:"),
                       "토스트 햅틱이 즉시 울린다 — 같은 순간의 SENSOR LOST와 겹친다")
        // 토스트 문장은 즉시, 복구 토큰은 토스트 시점의 센서 매니저 카운터(한 번만 잡는다), 판정은 settleSeconds 뒤.
        XCTAssertEqual(presentBody.trimmingCharacters(in: .whitespaces), "addLog(\"🚨 No new depth reading below the CoreMotion limit for \\(Int(DeepSourceWarning.silenceSeconds)) s\") showBlockToast(workoutFailureToastText) sensorManager.noteWorkoutFailureToastShown() let toastAt = Date() let restoredCountAtToast = sensorManager.workoutRestoredNoticeCount DispatchQueue.main.asyncAfter(deadline: .now() + DeepSourceWarningHaptic.settleSeconds) { decideDeepSourceHaptic(toastAt: toastAt, restoredCountAtToast: restoredCountAtToast, isRecheck: false) } }",
                       "토스트가 문장은 즉시, 햅틱은 기다린 뒤 규칙으로 정하지 않는다")
        XCTAssertEqual(src.components(separatedBy: "restoredCountAtToast = sensorManager.workoutRestoredNoticeCount").count - 1, 1, "복구 토큰을 잡는 자리가 하나가 아니다")
        // 판정: 세션 술어 → 규칙(세 입력: 다른 실패 햅틱·SENSOR LOST까지 남은 시간·복구 토큰) → 울림은 .play 한 곳, 다시 보기는 규칙이 시킬 때만 한 번.
        XCTAssertTrue(decideBody.hasPrefix(" guard workoutDepthSessionActive else { return } switch DeepSourceWarningHaptic.decide(toastAt: toastAt, now: Date(), otherFailureHapticAt: lastFailureHapticAt, sensorLostDueIn: sensorManager.secondsUntilSensorLost, depthResumedSinceToast: sensorManager.workoutRestoredNoticeCount != restoredCountAtToast, isRecheck: isRecheck) { case .play: playHaptic(.failure) case .yieldToFailureHaptic:"),
                      "판정이 세 입력(다른 실패 햅틱 · SENSOR LOST까지 남은 시간 · 복구 토큰)을 규칙에 넘기지 않는다")
        XCTAssertTrue(decideBody.contains("case .recheck(let after): addLog(\"ℹ️ No-new-depth haptic deferred — SENSOR LOST is due\") DispatchQueue.main.asyncAfter(deadline: .now() + after) { decideDeepSourceHaptic(toastAt: toastAt, restoredCountAtToast: restoredCountAtToast, isRecheck: true) }"),
                      "다시 보기가 규칙이 정한 시간 뒤 isRecheck: true로 한 번 부르는 모양이 아니다")
        XCTAssertEqual(src.components(separatedBy: "isRecheck: true").count - 1, 1)
        XCTAssertEqual(decideBody.components(separatedBy: "playHaptic(.failure)").count - 1, 1, "토스트 햅틱을 울리는 곳이 .play 하나가 아니다")
        XCTAssertEqual(src.components(separatedBy: "DeepSourceWarningHaptic.decide(").count - 1, 1, "토스트 햅틱의 판정이 한 곳이 아니다")
        // 복구 토큰은 센서 매니저의 카운터다 — 토스트 문장(blockReasonToast)으로 '아직 떠 있는가'를 읽지 않는다: 토스트는 문장 길이로 3 s(짧은 ko·ja·zh 문장)에 걷히므로
        // 그 판정은 같은 3 s의 햅틱을 매번 지우고 다른 차단 토스트가 덮어도 지운다(리뷰 F1이 경고한 함정).
        XCTAssertFalse(presentBody.contains("blockReasonToast"), "토스트 문장으로 햅틱을 거른다 — 짧은 문장의 로케일에서 햅틱이 매번 사라진다")
        XCTAssertFalse(decideBody.contains("blockReasonToast"), "토스트 문장으로 햅틱을 거른다 — 짧은 문장의 로케일에서 햅틱이 매번 사라진다")
        // 실패 햅틱의 시각은 playHaptic(.failure)가 남긴다.
        let play = try XCTUnwrap(src.range(of: "private func playHaptic(_ type: HapticType) {"))
        let playBody = String(src[play.upperBound...].prefix(700))
        XCTAssertTrue(playBody.contains("case .failure: lastFailureHapticAt = Date() device.play(.failure)"), "playHaptic(.failure)가 실패 햅틱 시각을 남기지 않는다")
        // 같은 순간에 울리는 두 실패 햅틱의 첫 박자가 playHaptic을 거친다: AlarmEngine critical 3연타(SENSOR LOST), 프리다이브 sensorLost, 치명 배터리.
        XCTAssertTrue(src.contains("case .repeated, .criticalOnce: "), "AlarmEngine critical 햅틱 분기가 사라졌다")
        let burst = try XCTUnwrap(src.range(of: "case .repeated, .criticalOnce: "))
        XCTAssertTrue(String(src[burst.upperBound...].prefix(200)).hasPrefix("playHaptic(.failure) "), "AlarmEngine critical 3연타의 첫 박자가 playHaptic을 거치지 않는다")
        XCTAssertTrue(src.contains("case .sensorLost: playHaptic(.failure) showFreediveBanner(\"freedive.alert.sensor_lost\".localized, kind: .danger)"),
                      "프리다이브 sensorLost의 실패 햅틱이 playHaptic을 거치지 않는다")
        XCTAssertTrue(src.contains("private func playCriticalBatteryHaptic() { #if os(watchOS) playHaptic(.failure) "), "치명 배터리 햅틱의 첫 박자가 playHaptic을 거치지 않는다")
        // 직접 울리는 .failure는 위 세 곳의 뒤 박자와 playHaptic 자신뿐이다 — 새 직접 호출이 생기면 같은 순간에 겹쳐도 비키지 못한다.
        XCTAssertEqual(src.components(separatedBy: "play(.failure)").count - 1, 6,
                       "DiveMainView의 직접 play(.failure)가 늘거나 줄었다 — playHaptic(.failure)를 거치지 않는 실패 햅틱은 토스트 햅틱이 보지 못한다(허용: playHaptic 자신 1 + critical 3연타 뒤 박자 2 + 치명 배터리 뒤 박자 3)")
        // SENSOR LOST까지 남은 시간은 판정과 같은 한계를 읽는다(복사하지 않는다).
        let manager = SourceContractText.compact(try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("DiveSensorManager.swift"), encoding: .utf8))
        XCTAssertTrue(manager.contains("var secondsUntilSensorLost: TimeInterval { DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: timeSinceLastSensorUpdate, hkIsPrimary: hkIsPrimaryDepthSource, receivedThisDive: depthSampleReceivedThisDive) }"),
                      "SENSOR LOST까지 남은 시간이 SENSOR LOST 판정(depthVerdict)과 같은 입력이 아니다")
        XCTAssertTrue(manager.contains("DepthAvailabilityPolicy.decide(clockAge: timeSinceLastSensorUpdate, hkIsPrimary: hkIsPrimaryDepthSource, receivedThisDive: depthSampleReceivedThisDive)"))
    }

    // 문구: 키는 그대로이고 값이 '새 수심 없음'을 말하며, 워크아웃 실패·수심 표시 불가를 단정하지 않는다(14개 언어 모두 %@ 하나).
    func testTheToastSaysOnlyThatNoNewDepthArrivedInEveryLocale() throws {
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
        let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
        // 종전 문구의 단정 — 시작 실패 / 워크아웃 / 수심이 표시되지 않음을 말하는 낱말(언어별).
        let retiredClaims: [String: [String]] = [
            "en": ["workout", "failed"], "ko": ["워크아웃", "시작 실패", "표시되지"], "de": ["Training nicht gestartet"],
            "es": ["Entreno no iniciado"], "fr": ["Séance non lancée"], "it": ["Allenamento non avviato"],
            "ja": ["ワークアウト", "表示されません"], "nl": ["Training niet gestart"], "pl": ["Trening nie wystartował"],
            "pt-BR": ["Treino não iniciado"], "ru": ["Тренировка не запущена"], "tr": ["Antrenman başlamadı"],
            "zh-Hans": ["体能训练", "不显示"], "zh-Hant": ["體能訓練", "不顯示"],
        ]
        func value(_ key: String, _ loc: String) throws -> String {
            let strings = try String(contentsOf: root.appendingPathComponent("watch Watch App/\(loc).lproj/Localizable.strings"), encoding: .utf8)
            for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
                guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
                return String(line[eq.upperBound..<end.lowerBound])
            }
            XCTFail("\(loc): \(key) 없음")
            return ""
        }
        XCTAssertEqual(try value("toast.workout_unavailable_depth_fmt", "en"), "No new depth below %@ — use your backup computer.")
        XCTAssertEqual(try value("toast.dive_session_restored", "en"), "Depth readings resumed")
        XCTAssertEqual(try value("toast.workout_unavailable_depth_fmt", "ko"), "%@ 아래 새 수심이 들어오지 않습니다 — 백업 컴퓨터를 사용하세요.")
        XCTAssertEqual(try value("toast.dive_session_restored", "ko"), "수심 측정 재개")
        var seen = Set<String>()
        for loc in locales {
            let toast = try value("toast.workout_unavailable_depth_fmt", loc)
            XCTAssertEqual(toast.components(separatedBy: "%@").count - 1, 1, "\(loc): %@가 하나가 아니다 — '\(toast)'")
            for claim in retiredClaims[loc] ?? [] {
                XCTAssertFalse(toast.localizedCaseInsensitiveContains(claim), "\(loc): 종전의 단정 '\(claim)'이 남았다 — '\(toast)'")
            }
            let restored = try value("toast.dive_session_restored", loc)
            XCTAssertFalse(restored.isEmpty, loc)
            XCTAssertFalse(restored.localizedCaseInsensitiveContains("session") || restored.contains("세션") || restored.contains("セッション"),
                           "\(loc): 복구 문구가 아직 '세션'을 말한다 — '\(restored)'")
            seen.insert(toast)
            if loc != "en" { XCTAssertNotEqual(toast, try value("toast.workout_unavailable_depth_fmt", "en"), "\(loc): 영어를 그대로 복사했다") }
        }
        XCTAssertEqual(seen.count, locales.count, "서로 같은 문구가 있다")
        // 리뷰 S4: 중국어에서 'N米以下'는 흔히 'N m 이하'(숫자 이하)로 읽혀 깊이에 쓰면 6 m보다 얕다는 뜻이 될 수 있다 — '이 깊이보다 깊은 곳'은 '以深'(일본어는 より深い)이다.
        for loc in ["zh-Hans", "zh-Hant"] {
            let toast = try value("toast.workout_unavailable_depth_fmt", loc)
            XCTAssertFalse(toast.contains("以下"), "\(loc): '以下'는 '6 m 이하(더 얕은)'로 읽힌다 — '以深'을 쓴다: \(toast)")
            XCTAssertTrue(toast.contains("%@以深"), "\(loc): 깊이 뒤에 '以深'이 없다: \(toast)")
        }
        XCTAssertTrue(try value("toast.workout_unavailable_depth_fmt", "ja").contains("より深い"))
    }
}
