//
//  SensorDelayEscalationTests.swift
//  watch Watch AppTests
//
//  진짜 끊김의 첫 진동. 권한 한계 아래에서 HK가 20 s 주기로 오면 SENSOR DELAY(주의)는 주기마다 풀렸다 다시 서고, 그 진동은
//  60 s에 한 번으로 묶인다(AlarmEngine.sensorDelayHapticMinInterval). 끊김이 앞 진동 뒤 60 s 안에 시작되면 그 에피소드의 주의는
//  조용하다 — 한 번 더 내는 진동이 없으면 첫 진동은 SENSOR LOST다.
//  지금 규칙:
//    · 한 에피소드에서 배달이 일상 주기를 넘겨 끊기면(마지막 수락 측정이 도착한 뒤 > 25 s, 아직 SENSOR LOST 전) 그 에피소드에
//      SENSOR DELAY 진동을 한 번 낸다 — 60 s 최소 간격과 무관하게.
//    · 임계(25 s)는 일상 주기(20 s)에 여유를 둔 값이다. 임계가 주기와 같으면 20 s를 조금 넘는 배달 간격이 주기마다 한 번씩
//      더 울린다 — 21~25 s 주기, 또는 2 s 격자로 다시 묻는 펌프가 20 s 주기의 저장소를 19·21 s 간격으로 받는 경우.
//    · 그 나이는 통합 시계가 아니라 배달 나이로 잰다. 측정이 5 s 넘게 늦게 오면 시계는 측정 시각 쪽으로 되감겨 일상 주기에서도
//      임계를 넘는다 — 시계로 재면 주기마다 진동한다(아래 대조).
//    · SENSOR LOST는 정책 임계를 넘긴 첫 틱에 선다(유지 1틱) — HK 구간 시계 30 s, CM 구간 15 s.
//  실제 AlarmEngine을 가짜 시계(틱마다 1 s)로 몬다. 시계·배달 나이와 상태는 출시 규칙을 옮긴 DepthReplayModel로 만든다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SensorDelayEscalationTests: XCTestCase {

    private struct Run {
        var delayHaptics: [(t: Int, clockAge: Double, deliveryAge: Double)] = []
        var lostHaptics: [(t: Int, clockAge: Double)] = []
        var lostActivatedAt: (t: Int, clockAge: Double)?
    }

    // deliveries: 수락 측정이 도착한 초(그 초의 판정은 도착 **전**에 읽는다 — 가장 낡은 순간). lag: 측정이 도착보다 몇 초 앞서는가.
    // depth 25 m는 HK 주 구간, 3 m는 CM 구간이다. ageFeed: 엔진에 넘길 나이(출시 = 배달 나이, 대조 = 통합 시계 나이).
    private enum AgeFeed { case delivery, clockControl }

    private func run(seconds: Int, deliveries: Set<Int>, lag: Double = 0, depth: Double = 25,
                     ageFeed: AgeFeed = .delivery) -> Run {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var model = DepthReplayModel(diveStartedAt: 0)
        var out = Run()
        for t in 1...seconds {
            now = start.addingTimeInterval(Double(t))
            let time = Double(t)
            let clockAge = model.clockAge(at: time)
            let deliveryAge = model.deliveryAge(at: time)
            let verdict = model.verdict(at: time)
            var input = AlarmInput()
            input.depth = depth
            input.calcDepth = depth
            input.bypassSnapDepth = depth
            input.isDiving = true
            input.phase = .diving
            input.diveSeconds = 100 + t
            input.maxDepthReached = depth
            input.depthDeliveryAge = ageFeed == .delivery ? deliveryAge : clockAge
            input.sensorStatus = DiveTickPlanner.sensorStatus(isDiving: true, isUsingRealSensors: true,
                                                              isUnavailable: verdict.unavailable,
                                                              isStale: model.isStale(at: time),
                                                              isSurfacing: false)
            engine.tick(input)
            for h in engine.hapticQueue where h.alarmType == .sensor {
                if h.level == .caution {
                    out.delayHaptics.append((t, clockAge, deliveryAge))
                } else if h.level == .critical {
                    out.lostHaptics.append((t, clockAge))
                }
            }
            if out.lostActivatedAt == nil,
               engine.activeAlarms.contains(where: { $0.type == .sensor && $0.level == .critical }) {
                out.lostActivatedAt = (t, clockAge)
            }
            // t = 1의 첫 배달은 '이번 다이브에 수심을 받았다'를 세운다(못 받았으면 15 s 규칙이라 시나리오가 달라진다).
            if t == 1 || deliveries.contains(t) { model.hk(depth: depth, measuredAt: time - lag, at: time) }
        }
        return out
    }

    // 일상 배달 주기(권한 한계 아래 HK 20 s — 139 기록)와 임계 사이의 여유.
    private let routineCadence: Double = 20

    func testConstants() {
        XCTAssertEqual(AlarmEngine.sensorDelayEpisodeEscalationAge, 25, "일상 배달 주기(권한 한계 아래 HK 20 s)에 여유를 둔 끊김의 임계다")
        XCTAssertGreaterThanOrEqual(AlarmEngine.sensorDelayEpisodeEscalationAge - routineCadence, 5,
                                    "임계가 일상 주기에 붙어 있다 — 주기가 조금만 길어도 주기마다 한 번 더 울린다")
        XCTAssertEqual(AlarmEngine.sensorLostSustainTicks, 1, "SENSOR LOST 위에 유지 틱을 얹으면 첫 진동이 그만큼 밀린다")
        XCTAssertGreaterThan(AlarmEngine.sensorDelayEpisodeEscalationAge, DepthAvailabilityPolicy.staleAfter)
        XCTAssertLessThan(AlarmEngine.sensorDelayEpisodeEscalationAge, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter,
                          "한 번 더 낸 주의가 SENSOR LOST보다 늦으면 뜻이 없다")
    }

    // 20 s 주기 배달이 이어지다 끊긴다. 끊김은 앞 주기의 SENSOR DELAY 진동 뒤 60 s 안에서 시작한다 — 그 에피소드의 주의(약 12 s)는
    // 60 s 간격에 묶여 조용하다. 그래도 배달 나이 26 s에 주의 진동이 한 번, 시계 31 s에 SENSOR LOST가 선다.
    func testAnOutageRightAfterARoutineCycleBuzzesBeforeSensorLost() async throws {
        let routine = Set(stride(from: 20, through: 300, by: 20))
        // 진동이 난 주기를 찾아 그 주기의 배달 직후에 끊는다.
        let probe = run(seconds: 300, deliveries: routine)
        let lastRoutineHaptic = try XCTUnwrap(probe.delayHaptics.last, "시나리오 불성립: 일상 주기의 SENSOR DELAY 진동이 없다")
        let stop = try XCTUnwrap(routine.filter { $0 > lastRoutineHaptic.t }.min(), "끊을 배달을 찾지 못했다")
        XCTAssertLessThan(stop + 12 - lastRoutineHaptic.t, 60, "시나리오 불성립: 끊김의 주의가 60 s 간격 밖이다")

        let r = run(seconds: stop + 60, deliveries: routine.filter { $0 <= stop })
        let outageDelay = r.delayHaptics.filter { $0.t > stop }
        XCTAssertEqual(outageDelay.count, 1, "끊김 에피소드의 주의 진동이 한 번이 아니다: \(outageDelay)")
        let escalation = try XCTUnwrap(outageDelay.first)
        XCTAssertGreaterThan(escalation.deliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge)
        XCTAssertLessThanOrEqual(escalation.deliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge + 1,
                                 "배달 주기를 넘긴 끊김의 주의 진동이 \(escalation.deliveryAge) s에 났다")
        XCTAssertLessThan(Double(escalation.t - lastRoutineHaptic.t), AlarmEngine.sensorDelayHapticMinInterval,
                          "이 진동은 60 s 간격을 지나야 한다 — 그렇지 않으면 무엇을 고쳤는지 보이지 않는다")
        let lost = try XCTUnwrap(r.lostActivatedAt, "SENSOR LOST가 서지 않았다")
        XCTAssertEqual(lost.clockAge, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter + 1, accuracy: 1e-9,
                       "SENSOR LOST가 시계 30 s를 넘긴 첫 틱이 아니다(유지 틱이 얹혔다)")
        XCTAssertEqual(r.lostHaptics.first?.clockAge, lost.clockAge, "SENSOR LOST의 첫 진동이 활성 틱에 나지 않았다")
        // 일상 주기(배달 나이 ≤ 임계)에서는 한 번 더 내는 진동이 없다 — 주기마다의 주의 진동은 그대로 60 s에 한 번.
        let routineDelay = r.delayHaptics.filter { $0.t <= stop }
        for (a, b) in zip(routineDelay, routineDelay.dropFirst()) {
            XCTAssertGreaterThanOrEqual(Double(b.t - a.t), AlarmEngine.sensorDelayHapticMinInterval,
                                        "일상 주기의 SENSOR DELAY 진동이 \(b.t - a.t) s 만에 다시 울렸다")
        }
        XCTAssertTrue(routineDelay.allSatisfy { $0.deliveryAge <= AlarmEngine.sensorDelayEpisodeEscalationAge })
    }

    // 측정이 늦게 오는 일상 주기(지연 6 · 9 · 14 s): 통합 시계는 주기 끝에서 '주기 + 지연 − 5 s'까지 가지만 배달은 주기마다 온다 —
    // 한 번 더 내는 진동이 없고, 주의 진동은 60 s에 한 번이다.
    // 대조: 같은 입력에서 시계 나이로 재면, 시계가 임계를 넘는 조합(주기 22·24 s · 지연 9 s)은 주기마다 한 번 더 울린다
    // (다이브 내내 주기마다 진동 — 다이버가 경고를 무시하게 된다).
    func testALateRoutineCycleDoesNotBuzzEveryCycle() async {
        var controlsChecked = 0
        for (cadence, lag) in [(20, 6.0), (20, 9.0), (20, 14.0), (22, 6.0), (22, 9.0), (24, 6.0), (24, 9.0)] {
            let label = "주기 \(cadence) s · 지연 \(lag) s"
            let routine = Set(stride(from: cadence, through: 720, by: cadence))
            let r = run(seconds: 720, deliveries: routine, lag: lag)
            XCTAssertTrue(r.delayHaptics.allSatisfy { $0.deliveryAge <= AlarmEngine.sensorDelayEpisodeEscalationAge },
                          "\(label): 일상 주기에서 한 번 더 내는 진동이 났다")
            for (a, b) in zip(r.delayHaptics, r.delayHaptics.dropFirst()) {
                XCTAssertGreaterThanOrEqual(Double(b.t - a.t), AlarmEngine.sensorDelayHapticMinInterval,
                                            "\(label): SENSOR DELAY 진동이 \(b.t - a.t) s 만에 다시 울렸다")
            }
            XCTAssertNil(r.lostActivatedAt, "\(label): 시계가 30 s에 닿지 않는데 SENSOR LOST가 섰다")
            // 지연 10 s 이상이면 배달 직후에도 시계가 5 s를 넘어 주의가 다이브 내내 한 에피소드다 — 대조는 주기마다 풀리는 지연만 본다.
            // 시계가 주기 끝에서 임계를 넘는 조합만 대조가 된다.
            guard lag < 10, Double(cadence) + lag - 5 > AlarmEngine.sensorDelayEpisodeEscalationAge else { continue }
            let control = run(seconds: 720, deliveries: routine, lag: lag, ageFeed: .clockControl)
            XCTAssertGreaterThanOrEqual(control.delayHaptics.count, 720 / cadence - 5,
                                        "대조(시계 나이): \(label)에서 주기마다 울리지 않았다(\(control.delayHaptics.count)회) — 대조가 결함을 보지 못한다")
            controlsChecked += 1
        }
        XCTAssertEqual(controlsChecked, 2)
    }

    // MARK: - 일상 주기와 임계 사이의 여유

    private struct FineRun {
        var delayHapticTimes: [Int] = []
        var lostActivated = false
        var deliveryTimes: [Double] = []
    }

    // 0.1 s 격자: 엔진 틱은 정수 초, 배달은 격자 위의 어느 시각이든. deliveries(t)가 그 시각에 도착할 측정의 측정 시각을 준다.
    private func runFine(seconds: Int, depth: Double = 25, deliveries: (Double) -> Double?) -> FineRun {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var model = DepthReplayModel(diveStartedAt: 0)
        model.hk(depth: depth, measuredAt: 0, at: 0)
        var out = FineRun()
        for tenth in 1...(seconds * 10) {
            let time = Double(tenth) / 10
            if let measuredAt = deliveries(time) {
                model.hk(depth: depth, measuredAt: measuredAt, at: time)
                out.deliveryTimes.append(time)
            }
            guard tenth % 10 == 0 else { continue }
            now = start.addingTimeInterval(time)
            let verdict = model.verdict(at: time)
            var input = AlarmInput()
            input.depth = depth
            input.calcDepth = depth
            input.bypassSnapDepth = depth
            input.isDiving = true
            input.phase = .diving
            input.diveSeconds = 100 + tenth / 10
            input.maxDepthReached = depth
            input.depthDeliveryAge = model.deliveryAge(at: time)
            input.sensorStatus = DiveTickPlanner.sensorStatus(isDiving: true, isUsingRealSensors: true,
                                                              isUnavailable: verdict.unavailable,
                                                              isStale: model.isStale(at: time), isSurfacing: false)
            engine.tick(input)
            if engine.hapticQueue.contains(where: { $0.alarmType == .sensor && $0.level == .caution }) {
                out.delayHapticTimes.append(tenth / 10)
            }
            if engine.activeAlarms.contains(where: { $0.type == .sensor && $0.level == .critical }) { out.lostActivated = true }
        }
        return out
    }

    private func assertRoutine(_ r: FineRun, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(r.delayHapticTimes.count, 5, "\(label): 시나리오 불성립 — 일상 주기의 SENSOR DELAY 진동이 거의 없다", file: file, line: line)
        for (a, b) in zip(r.delayHapticTimes, r.delayHapticTimes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(Double(b - a), AlarmEngine.sensorDelayHapticMinInterval,
                                        "\(label): SENSOR DELAY 진동이 \(b - a) s 만에 다시 울렸다 — 일상 주기마다 한 번 더 울린다",
                                        file: file, line: line)
        }
        XCTAssertFalse(r.lostActivated, "\(label): 일상 주기에서 SENSOR LOST가 섰다", file: file, line: line)
    }

    // 일상 주기가 20 s보다 조금 길어도(20.2~25 s — 실제 주기는 기기에서 잰 적이 없다), 배달이 틱 격자에서 벗어나 있어도,
    // 주기마다 한 번 더 울리지 않는다: SENSOR DELAY 진동은 60 s에 한 번이다.
    func testARoutineCadenceSlightlyOverTwentySecondsDoesNotBuzzEveryCycle() async {
        for cadenceTenths in [200, 202, 205, 210, 220, 230, 240, 250] {
            for phaseTenths in [0, 3, 7] {
                let r = runFine(seconds: 900) { time in
                    let tenth = Int((time * 10).rounded())
                    return tenth >= cadenceTenths + phaseTenths && (tenth - phaseTenths) % cadenceTenths == 0 ? time : nil
                }
                assertRoutine(r, "주기 \(Double(cadenceTenths) / 10) s · 위상 \(Double(phaseTenths) / 10)")
            }
        }
    }

    // 저장소에 20 s마다 새 측정이 생기고, 앱은 펌프의 재질의(HKDepthPump.decide — 배달 뒤 3 s, 그 뒤 2 s마다)로만 그것을 받는다.
    // 재질의가 2 s 격자라 앱이 받는 간격은 19·21 s로 번갈아 나온다 — 21 s 주기마다 한 번 더 울리면 안 된다.
    func testThePumpQuantizedTwentySecondStoreDoesNotBuzzEveryOtherCycle() async {
        for storeCadenceTenths in [190, 195, 200, 205, 210, 220, 230] {
            for pumpPhaseTenths in [0, 3, 7] {
                var ledger = HKDepthPump.Ledger()
                var lastRequeryAt = -Double.infinity
                // 첫 펌프 틱이 저장소의 첫 측정(시각 0)을 가져오며 주기를 시작한다.
                var lastDeliveryAt = -Double.infinity
                var nextStoreSample = 0
                var widest = 0.0
                let r = runFine(seconds: 900) { time in
                    let tenth = Int((time * 10).rounded())
                    guard (tenth - pumpPhaseTenths) % 10 == 0, tenth >= pumpPhaseTenths else { return nil }
                    let decision = HKDepthPump.decide(.init(
                        diveActive: true, healthKitEnabled: true, debugMode: false, cmReportsOutOfWater: false,
                        cmRequiresFallback: true, secondsSinceCMDepth: .infinity, latestCMDepth: nil,
                        secondsSinceLastDelivery: time - lastDeliveryAt, secondsSinceLastRequery: time - lastRequeryAt,
                        consecutiveEmptyRequeries: ledger.consecutiveEmpty, initialResultsPending: false))
                    guard decision == .requery else { return nil }
                    ledger.noteRequery(at: Date(timeIntervalSinceReferenceDate: time))
                    lastRequeryAt = time
                    // 저장소의 가장 새 측정이 아직 받지 않은 것이면 이 재질의가 가져온다.
                    let storeTime = Double(nextStoreSample * storeCadenceTenths) / 10
                    guard storeTime <= time else { return nil }
                    while Double((nextStoreSample + 1) * storeCadenceTenths) / 10 <= time { nextStoreSample += 1 }
                    let measuredAt = Double(nextStoreSample * storeCadenceTenths) / 10
                    nextStoreSample += 1
                    ledger.noteDelivery()
                    if lastDeliveryAt.isFinite { widest = max(widest, time - lastDeliveryAt) }
                    lastDeliveryAt = time
                    return measuredAt
                }
                let label = "저장소 주기 \(Double(storeCadenceTenths) / 10) s · 펌프 위상 \(Double(pumpPhaseTenths) / 10)"
                assertRoutine(r, label)
                XCTAssertLessThanOrEqual(widest, AlarmEngine.sensorDelayEpisodeEscalationAge,
                                         "\(label): 시나리오 불성립 — 펌프가 받는 간격이 임계를 넘는다(이 주기는 일상 주기가 아니다)")
                if storeCadenceTenths == 200 {
                    XCTAssertGreaterThan(widest, routineCadence, "\(label): 시나리오 불성립 — 펌프가 받는 간격이 20 s를 넘지 않는다")
                }
            }
        }
    }

    // 늦게 오던 스트림(지연 9 s)이 끊긴다 — 배달 나이 26 s(시계 30 s)에 주의 진동이 한 번, 시계 31 s에 SENSOR LOST.
    func testAnOutageAfterALateStreamStillBuzzesBeforeSensorLost() async throws {
        let routine = Set(stride(from: 20, through: 200, by: 20))
        let r = run(seconds: 260, deliveries: routine, lag: 9)
        let escalation = try XCTUnwrap(r.delayHaptics.first(where: { $0.t > 200 && $0.deliveryAge > AlarmEngine.sensorDelayEpisodeEscalationAge }),
                                       "늦게 오던 스트림이 끊겼는데 한 번 더 내는 진동이 없다")
        XCTAssertEqual(escalation.deliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge + 1, accuracy: 1e-9)
        XCTAssertEqual(escalation.clockAge, AlarmEngine.sensorDelayEpisodeEscalationAge + 1 + (9 - 5), accuracy: 1e-9)
        let lost = try XCTUnwrap(r.lostActivatedAt)
        XCTAssertGreaterThan(lost.t, escalation.t, "SENSOR LOST가 한 번 더 내는 진동보다 먼저다")
        XCTAssertEqual(lost.clockAge, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter + 1, accuracy: 1e-9)
    }

    // 펌프가 3 s마다 배달하던 중 지터 10 s가 SENSOR DELAY를 한 번 울렸고, 그 뒤 60 s 안에 진짜 끊김이 왔다.
    // 끊김의 주의(약 8 s)는 간격에 묶여 조용하지만 26 s에 한 번 울리고, 31 s에 SENSOR LOST다.
    func testAJitterBuzzDoesNotSilenceTheNextOutageUntilSensorLost() async throws {
        var deliveries = Set(stride(from: 3, through: 60, by: 3))
        deliveries.formUnion(stride(from: 70, through: 90, by: 3))       // 60 → 70: 10 s 지터
        let r = run(seconds: 160, deliveries: deliveries)
        let jitter = try XCTUnwrap(r.delayHaptics.first(where: { (61...70).contains($0.t) }), "시나리오 불성립: 지터가 주의를 울리지 않았다")
        let stop = deliveries.max()!
        let first = try XCTUnwrap(r.delayHaptics.first(where: { $0.t > stop }), "끊김에 주의 진동이 한 번도 없다")
        XCTAssertLessThan(Double(first.t - jitter.t), AlarmEngine.sensorDelayHapticMinInterval)
        XCTAssertGreaterThan(first.deliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge)
        XCTAssertLessThanOrEqual(first.deliveryAge, AlarmEngine.sensorDelayEpisodeEscalationAge + 1)
        XCTAssertEqual(r.lostActivatedAt?.clockAge, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter + 1)
    }

    // 에피소드마다 한 번 — 끊김이 길어도 주의 진동은 하나, 측정이 돌아와 주의가 풀리면 다음 끊김은 다시 한 번(60 s 안이어도).
    func testOncePerEpisodeAndAgainForTheNextEpisode() async {
        let deliveries: Set<Int> = [20, 40, 100]          // 40 → 100: 첫 끊김(60 s), 100 → 끝: 두 번째 끊김
        let r = run(seconds: 135, deliveries: deliveries)
        let first = r.delayHaptics.filter { (41...100).contains($0.t) && $0.deliveryAge > AlarmEngine.sensorDelayEpisodeEscalationAge }
        let second = r.delayHaptics.filter { $0.t > 100 && $0.deliveryAge > AlarmEngine.sensorDelayEpisodeEscalationAge }
        XCTAssertEqual(first.count, 1, "한 에피소드에 한 번 더 내는 진동이 \(first.count)회다")
        XCTAssertEqual(second.count, 1, "다음 에피소드에서 한 번 더 내는 진동이 없다 — 래치가 풀리지 않았다")
    }

    // CoreMotion 구간(3 m)은 15 s에 SENSOR LOST다 — 그 뒤(배달 나이가 임계를 넘어도) 주의를 한 번 더 내지 않는다(치명 반복 위에 주의가 끼지 않게).
    func testTheCoreMotionZoneGoesStraightToSensorLostAtFifteenSeconds() async {
        let r = run(seconds: 60, deliveries: [10], depth: 3)
        XCTAssertTrue(r.delayHaptics.allSatisfy { $0.deliveryAge <= AlarmEngine.sensorDelayEpisodeEscalationAge },
                      "CM 구간에서 SENSOR LOST 뒤에 주의 진동이 끼었다: \(r.delayHaptics)")
        XCTAssertEqual(r.lostActivatedAt?.clockAge, DepthAvailabilityPolicy.cmPrimaryUnavailableAfter + 1,
                       "CM 구간의 SENSOR LOST가 시계 15 s를 넘긴 첫 틱이 아니다")
    }

    // 배선: 배달 나이는 DiveMainView → CoreEngineInput.depthDeliveryAge → AlarmInput.depthDeliveryAge로 간다. 실제 DiveCoreEngine으로 확인.
    func testTheDeliveryAgeReachesTheAlarmEngineThroughTheCoreEngine() async {
        let engine = DiveCoreEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.alarmEngine.clock = { now }
        var escalated = false
        for t in 1...29 {
            now = start.addingTimeInterval(Double(t))
            let age = Double(t)
            var input = CoreEngineInput(depth: 25, calcDepth: 25, elapsedSeconds: 1, bypassSnapDepth: 25, isDiving: true,
                                        maxDepth: 25, diveSeconds: 100 + t, tissuesPN2: Array(repeating: 0.79, count: 16),
                                        gfLow: 0.4, gfHigh: 0.85, tankO2Percent: 21, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6,
                                        sensorStatus: age > 5 ? .stale : .normal, predictedNDL3min: 99, displayedNDL: 99,
                                        decoRequired: false, ceiling: 0, phase: .diving)
            input.depthDeliveryAge = age
            let output = engine.tick(input: input)
            if age > AlarmEngine.sensorDelayEpisodeEscalationAge,
               output.hapticEvents.contains(where: { $0.alarmType == .sensor && $0.level == .caution }) { escalated = true }
        }
        XCTAssertTrue(escalated, "코어 엔진이 배달 나이를 알람 엔진에 넘기지 않는다 — 배달 주기를 넘긴 끊김이 조용하다")
    }

    // 출시 코드의 배달 나이: 마지막 수락 측정이 도착한 뒤의 시간이고, 통합 시계 나이보다 크지 않다(다이브 시작·리셋이 시계를 지금으로 찍는다).
    func testTheSensorManagerMeasuresDeliveryAgeFromArrival() throws {
        let raw = try String(contentsOf: URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App/DiveSensorManager.swift"), encoding: .utf8)
        let src = SourceContractText.compact(raw)
        XCTAssertTrue(src.contains("var timeSinceLastDepthDelivery: TimeInterval { min(timeSinceLastSensorUpdate, timeSinceLastAcceptedDepthArrival) }"),
                      "배달 나이가 '도착 뒤 시간과 통합 시계 나이 중 작은 쪽'이 아니다")
        XCTAssertTrue(src.contains("var timeSinceLastAcceptedDepthArrival: TimeInterval { max(0.0, ProcessInfo.processInfo.systemUptime - lastAcceptedDepthReceivedMonotonic) }"),
                      "도착 뒤 시간이 마지막 수락 측정의 도착 시각으로 재지 않는다")
        XCTAssertEqual(src.components(separatedBy: "lastAcceptedDepthReceivedMonotonic = ").count - 1, 1,
                       "도착 시각을 찍는 곳이 수락 경로 하나가 아니다")
        XCTAssertTrue(src.contains("latestAcceptedDepthSampleTime = boundedDate lastAcceptedDepthReceivedMonotonic = ProcessInfo.processInfo.systemUptime"),
                      "도착 시각을 recordAcceptedDepthSample이 찍지 않는다")
        let main = SourceContractText.compact(try String(contentsOf: URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("watch Watch App/DiveMainView.swift"), encoding: .utf8))
        XCTAssertTrue(main.contains("depthDeliveryAge: sensorManager.timeSinceLastDepthDelivery )"),
                      "틱이 배달 나이를 코어 엔진에 넘기지 않는다(통합 시계 나이로 재면 늦은 일상 주기가 주기마다 진동한다)")
    }
}
