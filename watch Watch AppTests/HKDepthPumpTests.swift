//
//  HKDepthPumpTests.swift
//  watch Watch AppTests
//
//  HealthKit 수심 펌프의 판정(HKDepthPump)을 표와 시뮬레이션으로 고정한다.
//
//  권한 한계(약 6 m) 아래의 수심은 앵커 쿼리를 다시 실행할 때 들어온다. 재실행이 10 s 워치독에만 달려 있으면
//  수심 숫자가 20 s마다 한 번 바뀐다. 펌프는 그 재실행을 2 s 간격으로 당기고, 워크아웃 상태를 보지 않는다.
//
//  시뮬레이션의 HealthKit은 가정이다: '재실행 한 번에 새 샘플 하나'(정상 기록의 모양)와 '아무것도 오지 않는다'.
//  실기기의 배달 주기·지연은 이 테스트로 증명되지 않는다 — 두 경우 모두에서 판정이 옳게 움직이는지만 본다.
//

import XCTest
@testable import watch_Watch_App

final class HKDepthPumpTests: XCTestCase {

    private typealias P = HKDepthPump

    // 기본값은 '재실행하는' 입력이다: 다이브 중, CM이 한계 대역, 배달도 재실행도 오래전.
    private func input(diving: Bool = true, hk: Bool = true, debug: Bool = false, outOfWater: Bool = false,
                       fallback: Bool = true, cmAge: TimeInterval = .infinity, cmDepth: Double? = nil,
                       sinceDelivery: TimeInterval = .infinity, sinceRequery: TimeInterval = .infinity,
                       empty: Int = 0, pending: Bool = false, wait: TimeInterval = HKDepthPump.initialResultsTimeout,
                       capture: Bool = true, ready: Bool = false) -> P.Input {
        P.Input(diveActive: diving, healthKitEnabled: hk, debugMode: debug, cmReportsOutOfWater: outOfWater,
                cmRequiresFallback: fallback, secondsSinceCMDepth: cmAge, latestCMDepth: cmDepth,
                secondsSinceLastDelivery: sinceDelivery, secondsSinceLastRequery: sinceRequery,
                consecutiveEmptyRequeries: empty, initialResultsPending: pending,
                initialResultsWait: wait, depthCaptureWanted: capture, readyArmedInWater: ready)
    }

    // MARK: - 상수

    func testIntervals() {
        XCTAssertEqual(P.requeryInterval, 2, "재실행 간격이 바뀌었다 — 권한 한계 아래 수심의 갱신 주기다")
        XCTAssertEqual(P.backoffInterval, 5)
        XCTAssertEqual(P.backoffAfterEmptyRequeries, 10)
        XCTAssertEqual(P.deliveryQuietSeconds, 2)
        XCTAssertEqual(P.cmSilenceSeconds, 2)
        XCTAssertEqual(P.warmUpDepth, 4.0, "예열 수심이 한계 대역(5.4 m)에 붙으면 6 m를 지날 때 첫 값까지 수심이 멈춘다")
        XCTAssertLessThan(P.warmUpDepth, DepthAvailabilityPolicy.limitBandStart(cmMaximumDepth: nil))
        XCTAssertLessThan(P.tickInterval, P.requeryInterval, "판정 타이머가 재실행 간격보다 길면 간격이 타이머 주기로 늘어난다")
        XCTAssertLessThan(P.tickTolerance, P.tickInterval)
        XCTAssertGreaterThan(P.initialResultsTimeout, P.backoffInterval)
        XCTAssertEqual(P.initialResultsTimeout, 10)
        XCTAssertEqual(P.maxInitialResultsTimeout, 30)
        XCTAssertLessThan(P.maxInitialResultsTimeout, DepthAvailabilityPolicy.hkPrimaryOverlayAfter,
                          "응답하지 않는 쿼리를 전체 화면보다 오래 기다린다")
        // 20 s 나이 가드 안에 여러 번 시도할 수 있어야 한다 — 재실행 사이에 측정이 나이로 버려지지 않게.
        XCTAssertLessThan(P.backoffInterval * 2, DiveThresholds.hkDepthMaxSampleAge)
    }

    // MARK: - 판정 표

    func testDecisionTable() {
        XCTAssertEqual(P.decide(input()), .requery)
        // 관문 — 위에서부터 차례로.
        XCTAssertEqual(P.decide(input(diving: false)), .skip(.notDiving), "다이브가 아닌데 쿼리를 다시 실행한다")
        // 다이브 전이라도 Ready가 무장돼 있고 물속 증거가 있으면 재실행한다 — 권한 한계 아래에서 연 Ready는 HealthKit 말고는 수심이 없다.
        XCTAssertEqual(P.decide(input(diving: false, ready: true)), .requery,
                       "물속 Ready에서 쿼리를 다시 실행하지 않는다 — 6.6 m 아래에서 연 Ready가 수심을 받지 못해 자동 시작하지 않는다")
        XCTAssertEqual(P.decide(input(diving: false, hk: false, ready: true)), .skip(.healthKitOff), "물속 Ready도 HealthKit 관문을 지난다")
        XCTAssertEqual(P.decide(input(diving: false, outOfWater: true, ready: true)), .skip(.outOfWater), "물속 Ready도 물 밖 관문을 지난다")
        XCTAssertEqual(P.decide(input(diving: false, capture: false, ready: true)), .skip(.noDepthCapture))
        XCTAssertEqual(P.decide(input(diving: false, fallback: false, cmAge: 0.5, cmDepth: 2.0, ready: true)), .skip(.cmCovers),
                       "CoreMotion이 수심을 주는 얕은 물의 Ready에서 펌프가 돈다")
        XCTAssertEqual(P.decide(input(capture: false)), .skip(.noDepthCapture),
                       "수심을 기록하지 않는 세션(STA·수심 센서 없는 워치)에서 쿼리를 다시 실행한다 — 받을 수심이 없다")
        XCTAssertEqual(P.decide(input(hk: false)), .skip(.healthKitOff), "HealthKit을 끈 사용자의 쿼리를 다시 연다")
        XCTAssertEqual(P.decide(input(debug: true)), .skip(.debugMode))
        XCTAssertEqual(P.decide(input(outOfWater: true)), .skip(.outOfWater),
                       "물 밖에서 펌프가 돈다 — 받을 수심이 없고, 수면의 판정 입력 주변에서 쿼리만 흔든다")
        XCTAssertEqual(P.decide(input(fallback: false, cmAge: 0.5, cmDepth: 2.0)), .skip(.cmCovers),
                       "CoreMotion이 얕은 물에서 수심을 주고 있는데 펌프가 돈다")
        // 스트림이 스스로 흐르면 건드리지 않는다.
        XCTAssertEqual(P.decide(input(sinceDelivery: 1.0)), .skip(.recentDelivery))
        XCTAssertEqual(P.decide(input(sinceDelivery: 2.0)), .skip(.recentDelivery), "경계(= 2 s)에서 쿼리를 끊는다")
        XCTAssertEqual(P.decide(input(sinceDelivery: 2.01)), .requery)
        // 재실행 간격.
        XCTAssertEqual(P.decide(input(sinceRequery: 1.0)), .skip(.tooSoon))
        XCTAssertEqual(P.decide(input(sinceRequery: 1.74)), .skip(.tooSoon))
        XCTAssertEqual(P.decide(input(sinceRequery: 1.75)), .requery, "타이머 지터(0.25 s)만큼 모자란 틱을 건너뛴다 — 2 s가 3 s가 된다")
        XCTAssertEqual(P.decide(input(sinceRequery: 2.0)), .requery)
        // 방금 실행한 쿼리가 첫 결과를 돌려주기 전에는 끊지 않는다(한도까지).
        XCTAssertEqual(P.decide(input(sinceRequery: 3, pending: true)), .skip(.awaitingResults),
                       "첫 결과가 오기 전에 쿼리를 끊는다 — 응답이 재실행 간격보다 느리면 아무 값도 받지 못한다")
        XCTAssertEqual(P.decide(input(sinceRequery: P.initialResultsTimeout - 0.01, pending: true)), .skip(.awaitingResults))
        XCTAssertEqual(P.decide(input(sinceRequery: P.initialResultsTimeout, pending: true)), .requery,
                       "응답하지 않는 쿼리를 영영 기다린다")
        // 늘린 기다림(첫 결과가 늦게 오는 동안)도 같은 관문이다.
        XCTAssertEqual(P.decide(input(sinceRequery: 25, pending: true, wait: 30)), .skip(.awaitingResults),
                       "늘린 기다림 안에서 쿼리를 끊는다 — 늦게 오는 첫 결과를 매번 버린다")
        XCTAssertEqual(P.decide(input(sinceRequery: 30, pending: true, wait: 30)), .requery)
        XCTAssertEqual(P.decide(input(sinceRequery: 25, pending: false, wait: 30)), .requery, "결과가 온 쿼리를 기다린다")
        // 관문의 우선순위.
        XCTAssertEqual(P.decide(input(diving: false, hk: false, debug: true, outOfWater: true)), .skip(.notDiving))
        XCTAssertEqual(P.decide(input(hk: false, debug: true, outOfWater: true, capture: false)), .skip(.noDepthCapture))
        XCTAssertEqual(P.decide(input(hk: false, debug: true, outOfWater: true)), .skip(.healthKitOff))
        XCTAssertEqual(P.decide(input(outOfWater: true, sinceDelivery: 0)), .skip(.outOfWater))
        // shouldRequery는 같은 판정의 참·거짓이다.
        XCTAssertTrue(P.shouldRequery(input()))
        XCTAssertFalse(P.shouldRequery(input(outOfWater: true)))
    }

    // 재실행은 모든 관문의 논리곱이다.
    func testRequeryIsExactlyTheConjunctionOfItsConditions() {
        for diving in [false, true] {
          for ready in [false, true] {
            for capture in [false, true] {
                for hk in [false, true] {
                    for debug in [false, true] {
                        for out in [false, true] {
                            for needed in [false, true] {
                                for sinceDelivery in [0.0, 2.0, 2.5, 100] {
                                    for sinceRequery in [0.0, 1.0, 1.75, 2.0, 4.0, 4.75, 5.0, 12, 25, 30] {
                                        for empty in [0, 9, 10, 50] {
                                            for pending in [false, true] {
                                                for wait in [10.0, 30.0] {
                                                    let i = input(diving: diving, hk: hk, debug: debug, outOfWater: out,
                                                                  fallback: needed, cmAge: 0.2, cmDepth: 1.0,
                                                                  sinceDelivery: sinceDelivery, sinceRequery: sinceRequery,
                                                                  empty: empty, pending: pending, wait: wait, capture: capture,
                                                                  ready: ready)
                                                    let spacing = empty >= 10 ? 5.0 : 2.0
                                                    let expected = (diving || ready) && capture && hk && !debug && !out && needed
                                                        && sinceDelivery > 2.0 && sinceRequery >= spacing - 0.25
                                                        && !(pending && sinceRequery < wait)
                                                    XCTAssertEqual(P.shouldRequery(i), expected, "\(i) → \(P.decide(i).diagText)")
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
          }
        }
    }

    // MARK: - HealthKit이 필요한가

    func testNeedsHKTable() {
        func needs(_ fallback: Bool, _ cmAge: TimeInterval, _ depth: Double?) -> Bool {
            P.needsHK(cmRequiresFallback: fallback, secondsSinceCMDepth: cmAge, latestCMDepth: depth)
        }
        XCTAssertTrue(needs(true, 0.1, 5.5), "한계 대역인데 필요 없다고 한다")
        XCTAssertTrue(needs(false, 2.01, 2.0), "CoreMotion이 2 s 넘게 조용한데 필요 없다고 한다")
        XCTAssertFalse(needs(false, 2.0, 2.0), "경계(= 2 s)")
        XCTAssertTrue(needs(false, .infinity, nil), "CoreMotion 수심을 받은 적이 없다(동작·피트니스 거부) — HealthKit이 유일한 수심원이다")
        XCTAssertTrue(needs(false, .nan, 2.0), "나이를 모르면 조용한 것으로 본다")
        XCTAssertFalse(needs(false, 0.5, 3.99))
        XCTAssertTrue(needs(false, 0.5, 4.0), "예열 수심에서 돌지 않는다 — 6 m를 지난 뒤에야 첫 재실행을 한다")
        XCTAssertTrue(needs(false, 0.5, 5.3))
        XCTAssertFalse(needs(false, 0.5, nil))
        XCTAssertFalse(needs(false, 0.5, .nan), "유한하지 않은 수심을 예열 근거로 쓴다")
    }

    // MARK: - 물러서기

    func testBackoffAfterTenEmptyRequeriesAndRecoveryOnDelivery() {
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: 0), 2)
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: 9), 2)
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: 10), 5)
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: 500), 5, "빈 재실행이 쌓여도 간격은 5 s에서 멈춘다 — 펌프는 서지 않는다")

        var ledger = P.Ledger()
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertNil(ledger.lastRequeryAt)
        ledger.noteRequery(at: t0)
        XCTAssertEqual(ledger.consecutiveEmpty, 0, "첫 재실행은 아직 비었는지 알 수 없다")
        for n in 1...10 {
            ledger.noteRequery(at: t0.addingTimeInterval(Double(n) * 2))
            XCTAssertEqual(ledger.consecutiveEmpty, n)
        }
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: ledger.consecutiveEmpty), 5)
        ledger.noteDelivery()
        XCTAssertEqual(ledger.consecutiveEmpty, 0, "배달이 왔는데 물러선 간격이 그대로다")
        XCTAssertEqual(P.interval(consecutiveEmptyRequeries: ledger.consecutiveEmpty), 2)
        // 배달 뒤의 첫 재실행은 비어 있던 것이 아니다.
        ledger.noteRequery(at: t0.addingTimeInterval(30))
        XCTAssertEqual(ledger.consecutiveEmpty, 0)
        ledger.noteRequery(at: t0.addingTimeInterval(32))
        XCTAssertEqual(ledger.consecutiveEmpty, 1)
        XCTAssertEqual(ledger.totalRequeries, 13)
        XCTAssertEqual(ledger.totalDeliveries, 1)
    }

    func testLedgerCountsRequeriesInsideAWindowAndStaysBounded() {
        var ledger = P.Ledger()
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for n in 0..<100 { ledger.noteRequery(at: t0.addingTimeInterval(Double(n) * 2)) }
        XCTAssertEqual(ledger.requeryTimes.count, P.Ledger.keptRequeries, "재실행 시각을 끝없이 쌓는다")
        XCTAssertGreaterThanOrEqual(P.Ledger.keptRequeries, WorkoutWriterWatchdog.minRequeriesBeforeReArm * 2,
                                    "보관하는 재실행 시각이 워치독이 세는 횟수보다 모자란다")
        XCTAssertEqual(ledger.lastRequeryAt, t0.addingTimeInterval(198))
        XCTAssertEqual(ledger.requeries(since: t0.addingTimeInterval(189)), 5)
        XCTAssertEqual(ledger.requeries(since: t0.addingTimeInterval(198)), 0, "기준 시각의 재실행까지 센다(초과만 센다)")
        XCTAssertEqual(ledger.requeries(since: .distantPast), P.Ledger.keptRequeries)
        ledger.reset()
        XCTAssertEqual(ledger, P.Ledger())
    }

    // MARK: - 시뮬레이션

    // 가짜 HealthKit: 재실행 뒤 responseDelay에 '그 시점의 수심' 샘플 하나를 돌려주거나(oneSamplePerRequery),
    // 아무것도 돌려주지 않는다(nothing). 스스로 흐르는 갱신(updateHandler)은 없다 — 정상 기록의 모양이다.
    private enum FakeHealthKit { case oneSamplePerRequery, nothing }

    private struct Run {
        var requeryTimes: [Double] = []
        var deliveryTimes: [Double] = []
        var displayedDepthChanges: [Double] = []
        var maxClockAge = 0.0
        var staleTenths = 0
        var unavailableTenths = 0
        var overlayTenths = 0
        var lastDisplayed = 0.0
    }

    // 30 m로 하강(1 m당 2 s)해 머문다. CoreMotion은 6.6 m까지 1 Hz로 수심을 주고 그 아래에서는 주지 않는다.
    // 펌프의 입력은 출시 코드와 같은 값들로 만든다(배선은 HKDepthPumpWiringContractTests가 고정한다).
    // adaptiveWait: 출시 코드처럼 장부의 기다림(resultsWait)을 쓴다. false면 고정 10 s(대조 — 늘리기 전의 규칙).
    private func simulate(_ hk: FakeHealthKit, seconds: Double, responseDelay: Double = 0.3,
                          measurementAge: Double = 0.5, adaptiveWait: Bool = true) -> Run {
        var run = Run()
        var model = DepthReplayModel(diveStartedAt: 0)
        var ledger = P.Ledger()
        var lastNewMeasurementAt = -Double.infinity
        var lastCMDepthAt = -Double.infinity
        var latestCMDepth: Double?
        var cmFallback = false
        // 시각은 0.1 s 정수 눈금으로 센다 — 부동소수 오차로 배달이 한 눈금 밀리지 않게.
        let responseDelayTenths = Int((responseDelay * 10).rounded())
        var pendingResponseTenth: Int?
        var initialResultsPending = false
        func trueDepth(_ t: Double) -> Double { min(30, t / 2) }
        func date(_ t: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + t) }

        var tenth = 0
        while Double(tenth) / 10 <= seconds {
            let t = Double(tenth) / 10
            // CoreMotion: 1 Hz, 6.6 m까지.
            if tenth % 10 == 0 {
                let d = trueDepth(t)
                if d <= 6.6 {
                    model.cm(depth: d, state: d >= 1 ? .submergedDeep : .submergedShallow, at: t)
                    lastCMDepthAt = t
                    latestCMDepth = d
                    cmFallback = DepthSourceArbitration.cmRequiresFallback(state: .submergedDeep, depthMeters: d,
                                                                           maximumDepthMeters: 6.0)
                } else {
                    model.cm(depth: nil, state: .sensorDepthError, at: t)
                    lastCMDepthAt = -.infinity
                    cmFallback = true
                }
            }
            // 쿼리의 첫 결과.
            if let due = pendingResponseTenth, tenth >= due {
                pendingResponseTenth = nil
                initialResultsPending = false
                ledger.noteInitialResults(latency: Double(responseDelayTenths) / 10)
                if hk == .oneSamplePerRequery {
                    let measuredAt = t - measurementAge
                    model.hk(depth: trueDepth(measuredAt), measuredAt: measuredAt, at: t)
                    lastNewMeasurementAt = t
                    ledger.noteDelivery()
                    run.deliveryTimes.append(t)
                }
            }
            // 펌프 틱(1 Hz).
            if tenth % 10 == 0 {
                let decision = P.decide(.init(
                    diveActive: true, healthKitEnabled: true, debugMode: false, cmReportsOutOfWater: false,
                    cmRequiresFallback: cmFallback, secondsSinceCMDepth: t - lastCMDepthAt, latestCMDepth: latestCMDepth,
                    secondsSinceLastDelivery: t - lastNewMeasurementAt,
                    secondsSinceLastRequery: ledger.lastRequeryAt.map { date(t).timeIntervalSince($0) } ?? .infinity,
                    consecutiveEmptyRequeries: ledger.consecutiveEmpty,
                    initialResultsPending: initialResultsPending,
                    initialResultsWait: adaptiveWait ? ledger.resultsWait : P.initialResultsTimeout))
                if decision == .requery {
                    ledger.noteRequery(at: date(t), replacingPendingQuery: initialResultsPending)
                    run.requeryTimes.append(t)
                    // 앞 쿼리의 결과가 아직 오지 않았으면 그 결과는 버려진다(멈춘 쿼리의 콜백).
                    pendingResponseTenth = tenth + responseDelayTenths
                    initialResultsPending = true
                }
            }
            // 화면이 보는 것.
            if model.rawDepth != run.lastDisplayed {
                run.lastDisplayed = model.rawDepth
                run.displayedDepthChanges.append(t)
            }
            run.maxClockAge = max(run.maxClockAge, model.clockAge(at: t))
            if model.isStale(at: t) { run.staleTenths += 1 }
            let verdict = model.verdict(at: t)
            if verdict.unavailable { run.unavailableTenths += 1 }
            if verdict.overlay { run.overlayTenths += 1 }
            tenth += 1
        }
        return run
    }

    private func gaps(_ times: [Double]) -> [Double] {
        zip(times.dropFirst(), times).map { (($0 - $1) * 10).rounded() / 10 }
    }

    // '재실행 한 번에 새 샘플 하나'면 권한 한계 아래에서 수심이 2–3 s마다 바뀌고, 낡음 표시가 한 번도 서지 않는다.
    func testOneSamplePerRequeryUpdatesTheDepthEveryTwoToThreeSeconds() {
        let run = simulate(.oneSamplePerRequery, seconds: 300)
        // 6.6 m를 지난 뒤(t > 14 s)의 배달 간격.
        let deep = run.deliveryTimes.filter { $0 > 14 }
        XCTAssertGreaterThan(deep.count, 80)
        let deepGaps = gaps(deep)
        XCTAssertLessThanOrEqual(deepGaps.max() ?? .infinity, 3.0, "배달 간격이 3 s를 넘는다: \(deepGaps.max() ?? -1)")
        XCTAssertGreaterThanOrEqual(deepGaps.min() ?? 0, 2.0, "2 s보다 자주 쿼리를 끊는다")
        // 하강 중(60 s까지)에는 화면 수심이 배달마다 바뀐다.
        let descending = run.displayedDepthChanges.filter { $0 > 14 && $0 < 60 }
        XCTAssertLessThanOrEqual(gaps(descending).max() ?? .infinity, 3.0, "하강 중 화면 수심이 3 s 넘게 멈췄다")
        XCTAssertEqual(run.lastDisplayed, 30, accuracy: 0.01, "바닥 수심에 닿지 않았다")
        // 낡음 표시(5 s)·SENSOR LOST 입력·전체 화면이 한 번도 서지 않는다.
        XCTAssertEqual(run.staleTenths, 0, "배달이 3 s마다 오는데 SENSOR DELAY 입력이 섰다")
        XCTAssertEqual(run.unavailableTenths, 0)
        XCTAssertEqual(run.overlayTenths, 0)
        XCTAssertLessThan(run.maxClockAge, 5.0)
        // 예열: 4 m(t = 8 s)부터 재실행이 시작돼, CoreMotion이 멈추는 6.6 m(t ≈ 13 s) 전에 HealthKit이 이미 돈다.
        XCTAssertEqual(run.requeryTimes.first ?? -1, 8, accuracy: 0.01, "예열 수심에서 첫 재실행을 하지 않는다")
        XCTAssertTrue(run.deliveryTimes.contains { $0 < 13 }, "6.6 m 전에 HealthKit 배달이 한 번도 없었다")
    }

    // 쿼리의 첫 결과가 재실행 간격보다 늦게(2.5 s) 와도, 결과를 받기 전에 그 쿼리를 끊지 않는다.
    func testSlowResponsesAreNotCancelledByTheNextRequery() {
        let run = simulate(.oneSamplePerRequery, seconds: 120, responseDelay: 2.5)
        XCTAssertEqual(run.deliveryTimes.count, run.requeryTimes.filter { $0 + 2.5 <= 120 }.count,
                       "재실행마다 결과가 하나씩 와야 한다 — 결과가 오기 전에 끊긴 쿼리가 있다")
        XCTAssertGreaterThan(run.deliveryTimes.count, 15)
        XCTAssertLessThanOrEqual(gaps(run.deliveryTimes.filter { $0 > 16 }).max() ?? .infinity, 5.0)
        XCTAssertEqual(run.unavailableTenths, 0)
        XCTAssertEqual(run.overlayTenths, 0)
    }

    // 첫 결과가 기본 한도(10 s)보다 늦게 오면(15 s·25 s): 한도에 걸린 쿼리가 이어질 때 기다림을 늘리고 응답 시간에 맞춰, 결과가 온다.
    // 고정 10 s였다면 모든 쿼리가 결과 전에 끊기고(멈춘 쿼리의 결과는 버려진다) 6 m 아래 수심이 한 번도 오지 않는다.
    func testFirstResultsSlowerThanTheBaseWaitStillArrive() {
        for (delay, minDeliveries) in [(15.0, 12), (25.0, 8)] {
            let run = simulate(.oneSamplePerRequery, seconds: 300, responseDelay: delay)
            XCTAssertGreaterThanOrEqual(run.deliveryTimes.count, minDeliveries,
                                        "첫 결과가 \(delay) s 걸리면 결과가 거의 오지 않는다(\(run.deliveryTimes.count)회)")
            XCTAssertLessThanOrEqual(gaps(run.deliveryTimes).max() ?? .infinity, delay + P.requeryInterval + 1,
                                     "응답 시간에 맞춘 뒤에도 결과 사이가 벌어진다")
            let fixed = simulate(.oneSamplePerRequery, seconds: 300, responseDelay: delay, adaptiveWait: false)
            XCTAssertTrue(fixed.deliveryTimes.isEmpty, "대조 불성립: 고정 10 s에서도 결과가 왔다")
        }
    }

    func testResultsWaitTable() {
        // (한도에 걸린 연속 횟수, 마지막 응답 시간, 기대)
        let rows: [(Int, TimeInterval?, TimeInterval)] = [
            (0, nil, 10), (1, nil, 20), (2, nil, 30), (3, nil, 30), (50, nil, 30), (-1, nil, 10),
            (0, 0.3, 10), (0, 4.9, 10), (0, 6, 12), (0, 15, 30), (0, 25, 30), (1, 4, 20),
            (0, .nan, 10), (0, .infinity, 10), (0, -3, 10),
        ]
        for (timeouts, latency, expected) in rows {
            XCTAssertEqual(P.resultsWait(timeoutsInARow: timeouts, lastResultLatency: latency), expected,
                           "timeouts=\(timeouts) latency=\(String(describing: latency))")
        }
    }

    func testTheLedgerCountsQueriesCutBeforeTheirFirstResultAndLearnsTheLatency() {
        var ledger = P.Ledger()
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertEqual(ledger.resultsWait, 10)
        ledger.noteRequery(at: t0)
        ledger.noteRequery(at: t0.addingTimeInterval(10), replacingPendingQuery: true)
        XCTAssertEqual(ledger.resultTimeoutsInARow, 1)
        XCTAssertEqual(ledger.resultsWait, 20)
        ledger.noteRequery(at: t0.addingTimeInterval(30), replacingPendingQuery: true)
        XCTAssertEqual(ledger.resultsWait, 30)
        ledger.noteInitialResults(latency: 14)
        XCTAssertEqual(ledger.resultTimeoutsInARow, 0)
        XCTAssertEqual(ledger.resultsWait, 28, "응답 시간의 두 배를 기다리지 않는다")
        ledger.noteInitialResults(latency: 0.4)
        XCTAssertEqual(ledger.resultsWait, 10, "응답이 빨라졌는데 기다림이 돌아오지 않는다")
        ledger.reset()
        XCTAssertEqual(ledger, P.Ledger())
    }

    // HealthKit이 아무것도 주지 않으면: 펌프는 2 s 간격으로 열 번 더 시도한 뒤 5 s 간격으로 물러서고, 멈추지 않는다.
    // 화면은 마지막 CoreMotion 측정을 보이고, 낡음은 정책의 단계(5 s → 30 s → 60 s)대로만 알린다.
    func testNoSamplesBreaksNothingAndThePumpNeverStops() {
        let run = simulate(.nothing, seconds: 600)
        XCTAssertTrue(run.deliveryTimes.isEmpty)
        let g = gaps(run.requeryTimes)
        XCTAssertEqual(Array(g.prefix(10)), Array(repeating: 2.0, count: 10), "처음 열 번의 간격이 2 s가 아니다: \(g.prefix(12))")
        XCTAssertTrue(g.dropFirst(10).allSatisfy { $0 == 5.0 }, "물러선 뒤의 간격이 5 s가 아니다: \(Set(g.dropFirst(10)))")
        XCTAssertGreaterThan(run.requeryTimes.last ?? 0, 594, "펌프가 멈췄다 — 값이 다시 오기 시작해도 가져올 재실행이 없다")
        XCTAssertGreaterThan(run.requeryTimes.count, 100)
        // 화면: 마지막 CoreMotion 값(6.5 m)이 남는다. 추정으로 바꾸지 않는다.
        XCTAssertEqual(run.lastDisplayed, 6.5, accuracy: 0.01)
        // CoreMotion은 t = 13 s(6.5 m)에 마지막 값을 줬다. 30 s 뒤부터 SENSOR LOST 입력, 60 s 뒤부터 전체 화면.
        XCTAssertEqual(Double(run.unavailableTenths) / 10, 600 - 13 - 30, accuracy: 0.2)
        XCTAssertEqual(Double(run.overlayTenths) / 10, 600 - 13 - 60, accuracy: 0.2)
    }

    // 물러선 뒤에 값이 오기 시작하면 다음 재실행이 가져오고 간격이 2 s로 돌아온다.
    func testDeliveryAfterBackoffRestoresTheShortInterval() {
        var ledger = P.Ledger()
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = 0.0
        var times: [Double] = []
        var lastNew = -Double.infinity
        var deliverFrom = Double.infinity
        func step() {
            let d = P.decide(.init(diveActive: true, healthKitEnabled: true, debugMode: false, cmReportsOutOfWater: false,
                                   cmRequiresFallback: true, secondsSinceCMDepth: .infinity, latestCMDepth: nil,
                                   secondsSinceLastDelivery: now - lastNew,
                                   secondsSinceLastRequery: ledger.lastRequeryAt.map { t0.addingTimeInterval(now).timeIntervalSince($0) } ?? .infinity,
                                   consecutiveEmptyRequeries: ledger.consecutiveEmpty, initialResultsPending: false))
            if d == .requery {
                ledger.noteRequery(at: t0.addingTimeInterval(now))
                times.append(now)
                if now >= deliverFrom { lastNew = now + 0.3; ledger.noteDelivery() }
            }
            now += 1
        }
        for _ in 0..<60 { step() }
        XCTAssertEqual(gaps(times).last, 5, "60 s 동안 아무것도 오지 않았는데 물러서지 않았다")
        deliverFrom = now
        let resumedAt = times.count
        for _ in 0..<30 { step() }
        let after = gaps(Array(times[resumedAt...]))
        XCTAssertFalse(after.isEmpty)
        XCTAssertTrue(after.allSatisfy { $0 == 3.0 }, "배달이 돌아온 뒤 재실행 간격이 2–3 s가 아니다: \(after)")
    }
}
