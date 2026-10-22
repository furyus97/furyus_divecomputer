//
//  SafetyStopDecoClearanceTests.swift
//  watch Watch AppTests
//
//  감압 의무가 풀린 뒤의 안전정지 모양과, stuck-shallow 종료 경로가 보는 안전정지 의무 하한.
//
//  - '감압 정지에서 이어지는 정지'(표시 3 m, 구간 1.5~6.0 m, 풀린 틱에 바로 시작)는 의무가 풀린 틱에 다이버가 실제로
//    3 m 정지 구간(1.5~4.5 m)에 있고 그 구간에서 30초 이상 인정받았을 때만이다. 지나가며 풀린 정지와 6 m 정지에서 풀린 정지는
//    보통 정지(5 m, 3.0~6.0 m, 진입 2틱)이고 인정 초는 그대로 뺀다.
//  - 종료 확인창과 FSM이 보는 의무 하한은 그 정지가 지금 실제로 세는 구간의 하한이다. 3.0 m 구간에서 세는 정지가
//    1.5~3.0 m에 얼면 의무가 아니다 — 확인창이 뜨고 출수 증거가 있으면 강제 종료가 난다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SafetyStopDecoClearanceTests: XCTestCase {

    // MARK: - AlarmEngine 드라이버(1 Hz, 가짜 시계)

    @MainActor
    private final class Driver {
        let e = AlarmEngine()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var maxDepth = 0.0
        var seconds = 100
        var haptics: [HapticEvent] = []

        init() {
            e.reset()
            e.afterDecoPolicy = .creditShallowDecoTime
            e.clock = { [unowned self] in self.now }
        }

        func tick(_ depth: Double, deco: Bool = false, ceiling: Double = 0, isDiving: Bool = true) {
            now = now.addingTimeInterval(1)
            seconds += 1
            maxDepth = max(maxDepth, depth)
            var i = AlarmInput()
            i.depth = depth
            i.calcDepth = depth
            i.bypassSnapDepth = depth
            i.decoRequired = deco
            i.ceiling = ceiling
            i.ndl = deco ? 0 : 99
            i.isDiving = isDiving
            i.maxDepthReached = maxDepth
            i.diveSeconds = seconds
            i.phase = isDiving ? .diving : .postDive
            e.tick(i)
            haptics.append(contentsOf: e.hapticQueue)
        }

        func hold(_ depth: Double, deco: Bool = false, ticks: Int) {
            for _ in 0..<ticks { tick(depth, deco: deco) }
        }

        var stop: SafetyStopState { e.safetyStop }
        var shallowCautions: Int { haptics.filter { $0.alarmType == .safetyStop && $0.level == .caution }.count }
    }

    /// 30 m에서 감압 의무로 무장한 드라이버.
    private func armedWithDeco() -> Driver {
        let d = Driver()
        d.tick(30.0, deco: true)
        d.hold(12.0, deco: true, ticks: 3)
        return d
    }

    private func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    /// 12 m에서 9 m/min(틱당 0.15 m)으로 쉬지 않고 오른다. 수심이 `clearsAbove` 이하가 된 틱부터 의무가 없다.
    /// 반환: 의무가 풀린 틱의 수심(풀리지 않았으면 nan).
    @discardableResult
    private func straightAscent(_ d: Driver, from start: Double = 12.0, decoAbove clearsAbove: Double,
                                to target: Double) -> Double {
        var cleared = Double.nan
        var k = 0
        while true {
            let depth = max(target, r2(start - 0.15 * Double(k)))
            let deco = depth > clearsAbove
            if !deco && cleared.isNaN { cleared = depth }
            d.tick(depth, deco: deco)
            if depth <= target { return cleared }
            k += 1
        }
    }

    // MARK: - F15: 지나가며 얻은 몇 초는 '이어지는 정지'가 아니다

    /// 30 m / 13분, 정지 없이 9 m/min 직상승 — 의무가 5.1 m에서 풀리고 6.0~5.25 m의 6초가 인정된다.
    /// 감압 정지를 한 번도 하지 않은 다이버는 보통 정지(5 m, 3.0~6.0 m)를 받고, 인정 6초만 빠진다.
    func testAStraightAscentThatClearsAtFivePointOneGetsTheOrdinaryStopMinusItsTransitCredit() async {
        let d = armedWithDeco()
        let cleared = straightAscent(d, decoAbove: 5.1, to: 5.1)
        XCTAssertEqual(cleared, 5.1)
        XCTAssertEqual(d.stop.shallowDecoSeconds, 6, "시나리오 불성립: 지나가며 얻은 인정 초가 6이 아니다")
        XCTAssertEqual(d.stop.shallowStopBandSeconds, 0)
        XCTAssertEqual(d.stop.phase, .pending, "지나가며 얻은 몇 초로 정지가 의무가 풀린 틱에 바로 시작했다")
        XCTAssertFalse(d.stop.showOverlay)

        d.tick(4.95)
        XCTAssertEqual(d.stop.phase, .counting(174), "인정 초가 빠지지 않았거나 진입 히스테리시스가 2틱이 아니다")
        XCTAssertFalse(d.stop.continuesFromDecoStop)
        XCTAssertEqual(d.stop.zoneLowerBound, 3.0)
        XCTAssertEqual(d.stop.nominalDepth, 5.0, "감압 정지를 한 번도 하지 않은 다이버에게 3 m 정지를 말한다")

        // 그대로 올라가 2.0 m에서 4분 — 보통 정지처럼 3.0 m보다 얕은 곳에서는 줄지 않고 '너무 얕음' 주의가 난다.
        straightAscent(d, from: 4.8, decoAbove: .infinity, to: 2.0)
        let frozenAt = d.stop.remainingSeconds
        d.hold(2.0, ticks: 240)
        XCTAssertNotEqual(d.stop.phase, .completed, "1.5~3.0 m에서 정지가 끝났다 — 이어지는 정지의 구간을 받았다")
        XCTAssertEqual(d.stop.remainingSeconds, frozenAt)
        XCTAssertGreaterThan(d.shallowCautions, 0, "3.0 m보다 얕은데 '너무 얕음' 주의가 없다")
    }

    /// 의무가 6.1 m 위에서 풀리든 5.9 m 위에서 풀리든(한 틱 차이) 같은 다이버는 같은 정지를 받는다 — 인정 초만 다르다.
    func testClearingJustAboveOrJustBelowSixMetresGivesTheSameOrdinaryStop() async {
        // (의무가 남는 수심 하한, 풀린 수심, 인정 초, 시작 초)
        let rows: [(Double, Double, Int, Int)] = [(6.1, 6.0, 0, 180), (5.9, 5.85, 1, 179)]
        var traces: [[String]] = []
        for (above, clearsAt, credit, start) in rows {
            let d = armedWithDeco()
            XCTAssertEqual(straightAscent(d, decoAbove: above, to: clearsAt), clearsAt)
            XCTAssertEqual(d.stop.shallowDecoSeconds, credit, "above=\(above)")
            XCTAssertEqual(d.stop.phase, .pending, "above=\(above): 의무가 풀린 틱에 바로 시작했다")
            d.tick(r2(clearsAt - 0.15))
            XCTAssertEqual(d.stop.phase, .counting(start), "above=\(above)")
            XCTAssertFalse(d.stop.continuesFromDecoStop, "above=\(above)")
            XCTAssertEqual(d.stop.zoneLowerBound, 3.0, "above=\(above)")
            XCTAssertEqual(d.stop.nominalDepth, 5.0, "above=\(above)")
            straightAscent(d, from: r2(clearsAt - 0.3), decoAbove: .infinity, to: 2.0)
            var trace: [String] = []
            for _ in 0..<240 {
                d.tick(2.0)
                trace.append("\(d.stop.showOverlay)|\(d.stop.zoneLowerBound)|\(d.stop.nominalDepth)|\(d.e.hapticQueue.map { "\($0.alarmType.rawValue)/\($0.level)" })")
            }
            XCTAssertNotEqual(d.stop.phase, .completed, "above=\(above): 2.0 m에서 정지가 끝났다")
            traces.append(trace)
        }
        XCTAssertEqual(traces[0], traces[1], "한 틱 차이로 2.0 m에서의 정지 안내(카드·구간·표시 수심·진동)가 달라졌다")
    }

    // MARK: - 3 m 정지에서 풀린 정지만 이어지는 정지다

    /// 무장 뒤 `script`를 돌리고 `clearAt`에서 의무가 풀린다. 풀린 틱과 그다음 틱(같은 수심)의 상태를 본다.
    func testOnlyAClearanceAtTheThreeMetreStopAfterThirtySecondsThereContinuesTheDecoStop() async {
        struct Row {
            let name: String
            let script: [(Double, Int)]   // 의무 중 (수심, 틱)
            let clearAt: Double
            let continues: Bool
            let start: Int
        }
        let rows: [Row] = [
            Row(name: "3 m 30초", script: [(3.0, 30)], clearAt: 3.0, continues: true, start: 150),
            Row(name: "3 m 29초", script: [(3.0, 29)], clearAt: 3.0, continues: false, start: 151),
            Row(name: "3 m 60초 → 1.5 m에서 풀림", script: [(3.0, 60), (1.5, 1)], clearAt: 1.5, continues: true, start: 119),
            Row(name: "3 m 60초 → 4.5 m에서 풀림", script: [(3.0, 60), (4.5, 1)], clearAt: 4.5, continues: true, start: 119),
            Row(name: "3 m 60초 → 4.65 m에서 풀림", script: [(3.0, 60), (4.65, 1)], clearAt: 4.65, continues: false, start: 119),
            Row(name: "3 m 60초 → 1.4 m에서 풀림", script: [(3.0, 60), (1.4, 1)], clearAt: 1.4, continues: false, start: 120),
            Row(name: "5 m 60초 → 3 m 1초", script: [(5.0, 60), (3.0, 1)], clearAt: 3.0, continues: false, start: 119),
            Row(name: "6 m 정지 60초", script: [(6.0, 60)], clearAt: 6.0, continues: false, start: 120),
            Row(name: "3 m 60초 → 12 m 재하강 → 3 m 10초", script: [(3.0, 60), (12.0, 3), (3.0, 10)],
                clearAt: 3.0, continues: false, start: 170),
        ]
        for row in rows {
            let d = armedWithDeco()
            for (depth, ticks) in row.script { d.hold(depth, deco: true, ticks: ticks) }
            d.tick(row.clearAt)
            if row.continues {
                XCTAssertEqual(d.stop.phase, .counting(row.start), "\(row.name): 이어지는 정지가 풀린 틱에 시작하지 않았다")
                XCTAssertTrue(d.stop.showOverlay, "\(row.name)")
                XCTAssertTrue(d.stop.continuesFromDecoStop, "\(row.name)")
                XCTAssertEqual(d.stop.zoneLowerBound, 1.5, "\(row.name)")
                XCTAssertEqual(d.stop.nominalDepth, 3.0, "\(row.name)")
                d.tick(row.clearAt)
                XCTAssertEqual(d.stop.phase, .counting(row.start - 1), "\(row.name)")
            } else {
                XCTAssertEqual(d.stop.phase, .pending, "\(row.name): 보통 정지가 진입 히스테리시스 없이 시작했다")
                d.tick(row.clearAt)
                XCTAssertEqual(d.stop.phase, .counting(row.start), "\(row.name)")
                XCTAssertFalse(d.stop.continuesFromDecoStop, "\(row.name)")
                XCTAssertEqual(d.stop.zoneLowerBound, 3.0, "\(row.name)")
                XCTAssertEqual(d.stop.nominalDepth, 5.0, "\(row.name)")
            }
        }
    }

    // MARK: - 실제 DecoEngine: 바닥 시간 경계를 넘는 직상승

    @MainActor
    private final class DecoSim {
        let deco = DecoEngine()
        let d = Driver()
        var tissues: [Double] = []
        var anchor = 0.0
        var decoRequired = false
        var ceiling = 0.0
        var depth = 0.0
        var alarmSawDeco = false
        var clearance: (depth: Double, credit: Int)?

        init() async {
            d.seconds = 0
            tissues = await deco.surfaceEquilibriumTissues()
        }

        func tick(_ newDepth: Double) async {
            depth = newDepth
            // 알람은 직전 틱의 감압 의무와 천장을 받는다(DiveCoreEngine의 배선).
            d.tick(newDepth, deco: decoRequired, ceiling: ceiling)
            if alarmSawDeco && !decoRequired {
                clearance = (newDepth, d.stop.shallowDecoSeconds)
            }
            alarmSawDeco = decoRequired
            let r = await deco.tick(depthMeters: newDepth, dtSeconds: 1, tissuesPN2: tissues, maxDepth: d.maxDepth,
                                    gfLow: 0.40, gfHigh: 0.80, fN2: 0.79, pAtm: 1.0, gfAnchorDepthM: anchor)
            tissues = r.tissuesPN2
            anchor = r.gfAnchorDepthM
            decoRequired = r.decoRequired
            ceiling = r.ceiling
        }

        func travel(to target: Double, rateMpm: Double) async {
            let step = rateMpm / 60.0
            while abs(depth - target) > step { await tick(depth + (target > depth ? step : -step)) }
            await tick(target)
        }
    }

    /// 30 m, GF 40/80, 바닥 시간 12.8~13.6분, 정지 없이 9 m/min으로 2.0 m까지 오른 뒤 4분.
    /// 의무가 6 m 위에서 풀리든 그 아래 어디서 풀리든 정지는 보통 정지이고, 1.5~3.0 m에서는 끝나지 않는다.
    func testStraightAscentsAcrossTheBottomTimeBoundaryAllGetTheOrdinaryStop() async {
        var transitClearances = 0
        for bottomMin in [12.8, 12.9, 13.0, 13.3, 13.6] {
            let s = await DecoSim()
            await s.travel(to: 30.0, rateMpm: 18)
            while Double(s.d.seconds) < bottomMin * 60 { await s.tick(30.0) }
            await s.travel(to: 2.0, rateMpm: 9)
            for _ in 0..<240 { await s.tick(2.0) }
            let label = "bottom=\(bottomMin) clearance=\(String(describing: s.clearance))"
            guard let c = s.clearance else { XCTFail("\(label): 의무가 생기지 않았거나 풀리지 않았다"); continue }
            if c.credit > 0 && c.depth < DiveThresholds.safetyStopEntryDepth { transitClearances += 1 }
            XCTAssertFalse(s.d.stop.continuesFromDecoStop, label)
            XCTAssertEqual(s.d.stop.zoneLowerBound, 3.0, label)
            XCTAssertEqual(s.d.stop.nominalDepth, 5.0, label)
            XCTAssertTrue(s.d.stop.isRequired && !s.d.stop.isCompleted,
                          "\(label): 감압 정지 없이 오른 다이버의 정지가 2.0 m에서 끝났다")
        }
        XCTAssertGreaterThanOrEqual(transitClearances, 3, "시나리오 불성립: 6 m 위에서 인정 초를 얻고 풀린 프로파일이 거의 없다")
    }

    // MARK: - RC1: 의무 하한은 그 정지가 세는 구간의 하한

    /// tick1s의 순서(확인창 판정 → FSM 틱 → 알람 틱)로 실제 AlarmEngine과 실제 DiveStateEngine을 몬다.
    @MainActor
    private final class Harness {
        let alarm = AlarmEngine()
        let fsm = DiveStateEngine()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var maxDepth = 0.0
        var seconds = 0
        var promptOpenings: [Int] = []
        var forceEndedAt: Int?
        var floorMismatches: [String] = []

        init() {
            alarm.reset()
            alarm.afterDecoPolicy = .creditShallowDecoTime
            alarm.clock = { [unowned self] in self.now }
        }

        func tick(depth: Double, velocity: Double = 0, deco: Bool, evidence: WaterContactEvidence = .submerged) {
            guard forceEndedAt == nil else { return }
            now = now.addingTimeInterval(1)
            seconds += 1
            maxDepth = max(maxDepth, depth)
            let stop = alarm.safetyStop
            let stopOutstanding = stop.isRequired && !stop.isCompleted
            let floor = alarm.safetyStopObligationFloor
            // 시작한 정지의 하한은 그 정지가 세는 구간의 하한이다.
            if !stop.satisfiedByDeco, stop.phase != .pending, floor != stop.zoneLowerBound {
                floorMismatches.append("t=\(seconds) phase=\(stop.phase) floor=\(floor) zone=\(stop.zoneLowerBound)")
            }
            // DiveMainView.tick1s의 stuck-shallow 판정과 같은 식.
            let obligationPending = deco || (stopOutstanding && depth >= floor)
            if DiveStateEngine.stuckShallowPromptOpens(phaseIsDiving: fsm.phase == .diving, depth: depth,
                                                       stuckSeconds: fsm.stuckShallowDivingSecondsForUI,
                                                       obligationPending: obligationPending,
                                                       obligationPendingAtLastTick: fsm.stuckObligationPendingAtLastTick) {
                promptOpenings.append(seconds)
            }
            let out = fsm.tick(StateEngineInput(depth: depth, velocity: velocity, decoRequired: deco,
                                                safetyStopActive: stopOutstanding, isDebugMode: false,
                                                isSensorUnavailable: false, waterContactEvidence: evidence,
                                                safetyStopObligationFloor: floor))
            if out.transition?.to == .postDive { forceEndedAt = seconds }
            var i = AlarmInput()
            i.depth = depth
            i.calcDepth = depth
            i.bypassSnapDepth = depth
            i.decoRequired = deco
            i.ndl = deco ? 0 : 99
            i.isDiving = true
            i.maxDepthReached = maxDepth
            i.diveSeconds = seconds
            i.phase = fsm.phase
            alarm.tick(i)
        }

        func dive(to depth: Double) {
            for _ in 0..<DiveThresholds.diveEntrySustainSec { tick(depth: 5.0, velocity: 0.6, deco: false) }
            for _ in 0..<20 { tick(depth: depth, deco: false) }
        }
    }

    /// 5 m에서 세던 보통 정지(구간 3.0 m)가 감압 의무로 멈추고 인정 60초를 얻는다. 의무가 풀린 뒤 수면에 나왔는데
    /// 수심 필터가 2.2 m에 얼었다(출수 증거 있음). 정지는 그 수심에서 줄 수 없으므로 의무가 아니다 —
    /// 확인창이 뜨고 FSM이 강제 종료한다. 인정 초만 보고 하한을 1.5 m로 두면 둘 다 영영 나지 않는다.
    func testAnOrdinaryStopPausedByDecoThenFrozenAtTwoPointTwoLetsThePromptOpenAndTheFSMEnd() async {
        for resumesFirst in [true, false] {
            let label = resumesFirst ? "재개 뒤 고착" : "재개 전 고착"
            let h = Harness()
            h.dive(to: 20.0)
            XCTAssertEqual(h.fsm.phase, .diving, label)
            for _ in 0..<62 { h.tick(depth: 5.0, deco: false) }
            guard case .counting = h.alarm.safetyStop.phase else {
                return XCTFail("\(label): 시나리오 불성립 — 5 m 정지가 세지 않는다: \(h.alarm.safetyStop.phase)")
            }
            for _ in 0..<60 { h.tick(depth: 5.0, deco: true) }
            guard case .paused = h.alarm.safetyStop.phase else {
                return XCTFail("\(label): 시나리오 불성립 — 감압 의무가 정지를 멈추지 않았다")
            }
            XCTAssertEqual(h.alarm.safetyStop.shallowDecoSeconds, 60, label)
            if resumesFirst {
                for _ in 0..<10 { h.tick(depth: 5.0, deco: false) }
                guard case .counting = h.alarm.safetyStop.phase else {
                    return XCTFail("\(label): 시나리오 불성립 — 정지가 재개되지 않았다")
                }
            } else {
                h.tick(depth: 5.0, deco: false)
            }
            XCTAssertFalse(h.alarm.safetyStop.continuesFromDecoStop, label)
            XCTAssertEqual(h.alarm.safetyStop.zoneLowerBound, 3.0, label)
            XCTAssertEqual(h.alarm.safetyStopObligationFloor, 3.0, "\(label): 하한이 정지가 세는 구간(3.0 m)이 아니다")

            let freezeStart = h.seconds
            for _ in 0..<300 { h.tick(depth: 2.2, deco: false, evidence: .confirmedExited) }
            XCTAssertTrue(h.alarm.safetyStop.isRequired && !h.alarm.safetyStop.isCompleted,
                          "\(label): 시나리오 불성립 — 얼어 버린 정지가 끝났다")
            let firstPrompt = h.promptOpenings.first.map { $0 - freezeStart }
            XCTAssertNotNil(firstPrompt, "\(label): 2.2 m에 얼어 버린 정지가 종료 확인창을 영영 막는다")
            XCTAssertLessThanOrEqual(firstPrompt ?? .max, 61, label)
            let ended = h.forceEndedAt.map { $0 - freezeStart }
            XCTAssertNotNil(ended, "\(label): 2.2 m에 얼어 버린 정지가 FSM 강제 종료를 영영 막는다")
            XCTAssertLessThanOrEqual(ended ?? .max, DiveThresholds.stuckShallowTimeoutSec, label)
            XCTAssertTrue(h.floorMismatches.isEmpty, "\(label): 하한이 정지의 구간과 다르다: \(h.floorMismatches.prefix(3))")
        }
    }

    /// 아직 시작하지 않은 정지의 하한은 지금 의무가 풀리면 시작할 정지의 구간 하한이다.
    func testThePendingFloorIsTheZoneOfTheStopThatWouldStartIfTheObligationClearedHere() async {
        let d = armedWithDeco()
        d.hold(3.0, deco: true, ticks: 20)
        XCTAssertEqual(d.stop.phase, .pending)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0, "3 m 정지 20초에서 풀리면 보통 정지다")
        d.hold(3.0, deco: true, ticks: 10)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 1.5, "3 m 정지 30초에서 풀리면 이어지는 정지(구간 1.5 m)다")
        d.tick(5.0, deco: true)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0, "5 m에서 풀리면 보통 정지다")
        d.tick(3.0, deco: true)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 1.5)

        // 7 m에서 풀린 뒤 3 m에 도착한 첫 틱 — 정지는 아직 시작 전이고, 시작할 정지는 보통 정지다.
        d.tick(7.0, deco: true)
        d.hold(7.0, ticks: 2)
        XCTAssertEqual(d.stop.phase, .pending)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0)
        d.tick(3.0)
        XCTAssertEqual(d.stop.phase, .pending, "더 깊은 데서 풀린 뒤 3 m에 온 정지가 진입 히스테리시스 없이 시작했다")
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0, "더 깊은 데서 풀린 정지를 이어지는 정지의 하한으로 본다")
        d.tick(3.0)
        XCTAssertEqual(d.stop.phase, .counting(180 - d.stop.shallowDecoSeconds))
        XCTAssertFalse(d.stop.continuesFromDecoStop)
        XCTAssertEqual(d.e.safetyStopObligationFloor, d.stop.zoneLowerBound)
    }

    // MARK: - 대기로 돌아간 정지는 다시 시작할 모양을 말한다

    /// 이어지는 정지(표시 3 m, 1.5~6.0 m)를 마친 뒤 6 m보다 깊이 다시 내려가면(10 m는 넘지 않는다) 정지가 대기로 돌아간다.
    /// 다시 시작하는 정지는 보통 정지다 — 대기 중에도 5 m · 3.0~6.0 m를 말해야 한다. 3 m를 말해 두고 5 m 정지를 세면
    /// 예정 수심대로 2.8 m에 선 다이버가 '너무 얕음'으로 얼어붙는다.
    func testAContinuingStopThatReturnsToPendingStatesTheOrdinaryStopItWillRestartAs() async {
        let d = armedWithDeco()
        d.hold(3.0, deco: true, ticks: 60)
        d.tick(3.0)
        XCTAssertTrue(d.stop.continuesFromDecoStop, "시나리오 불성립: 이어지는 정지가 시작하지 않았다")
        XCTAssertEqual(d.stop.nominalDepth, 3.0)
        for _ in 0..<200 where d.stop.phase != .completed { d.tick(3.0) }
        XCTAssertEqual(d.stop.phase, .completed, "시나리오 불성립: 이어지는 정지가 끝나지 않았다")
        XCTAssertTrue(d.stop.continuesFromDecoStop, "완료한 정지는 자기 모양을 지킨다")

        // 완료 뒤 8 m 재하강 — 정지가 대기로 돌아간다.
        d.tick(8.0)
        XCTAssertEqual(d.stop.phase, .pending, "시나리오 불성립: 6 m를 넘는 재하강이 정지를 대기로 되돌리지 않았다")
        XCTAssertFalse(d.stop.continuesFromDecoStop, "대기로 돌아간 정지가 '이어지는 정지'로 남았다")
        XCTAssertEqual(d.stop.nominalDepth, 5.0, "대기 중인 정지가 3 m를 말한다 — 다시 시작하면 5 m 정지다")
        XCTAssertEqual(d.stop.zoneLowerBound, 3.0)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0)
        d.hold(8.0, ticks: 5)
        XCTAssertEqual(d.stop.nominalDepth, 5.0)

        // 다시 올라오면 말한 대로 보통 정지다: 진입 2틱, 인정 초는 그대로 빠지고, 2.8 m에서는 세지 않는다.
        d.tick(5.0)
        XCTAssertEqual(d.stop.phase, .pending)
        d.tick(5.0)
        XCTAssertEqual(d.stop.phase, .counting(180 - d.stop.shallowDecoSeconds))
        XCTAssertFalse(d.stop.continuesFromDecoStop)
        XCTAssertEqual(d.stop.nominalDepth, 5.0)
        d.hold(5.0, ticks: 5)
        let before = d.stop.remainingSeconds
        d.hold(2.8, ticks: 20)
        XCTAssertLessThanOrEqual(before - d.stop.remainingSeconds, 3, "2.8 m에서 보통 정지가 계속 줄었다")
    }

    /// 멈춘 정지가 유예(30 s)를 넘겨 대기로 돌아가는 자리도 같은 함수를 지난다 — 유예는 벽시계라 재생하지 않고 소스로 고정한다.
    func testEveryReturnToPendingOfAStartedStopClearsTheContinuingShape() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App/AlarmEngine.swift")
        let src = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
        XCTAssertTrue(src.contains("private func returnStartedSafetyStopToPending() { safetyStop.phase = .pending safetyStop.continuesFromDecoStop = false }"),
                      "대기로 되돌리는 함수가 이어지는 정지의 모양을 지우지 않는다")
        XCTAssertTrue(src.contains("if Date().timeIntervalSince(pausedAt) >= 30 { returnStartedSafetyStopToPending() safetyStop.gracePauseTime = nil"),
                      "유예를 넘긴 멈춘 정지가 모양을 지우지 않고 대기로 돌아간다")
        XCTAssertTrue(src.contains("if input.depth > DiveThresholds.safetyStopEntryDepth && !safetyStop.satisfiedByDeco { returnStartedSafetyStopToPending() safetyStop.showCompleteBanner = false"),
                      "완료한 정지가 모양을 지우지 않고 대기로 돌아간다")
        // 그 밖의 '.pending' 대입은 셋뿐이다: 무장(inactive → pending), 위 함수, 10 m 재하강(그 함수가 모양을 스스로 지운다).
        XCTAssertEqual(src.components(separatedBy: "safetyStop.phase = .pending").count - 1, 3)
        XCTAssertTrue(src.contains("safetyStop.continuesFromDecoStop = false safetyStop.satisfiedByDeco = false if wasSatisfiedByDeco && safetyStop.phase == .completed { safetyStop.phase = .pending"))
    }

    /// 다이브가 끝나면 두 인정 카운터가 함께 지워진다.
    func testBothCreditCountersClearWhenTheDiveEnds() async {
        let d = armedWithDeco()
        d.hold(3.0, deco: true, ticks: 40)
        XCTAssertEqual(d.stop.shallowStopBandSeconds, 40)
        d.tick(0.0, isDiving: false)
        XCTAssertEqual(d.stop.shallowDecoSeconds, 0)
        XCTAssertEqual(d.stop.shallowStopBandSeconds, 0)
        XCTAssertEqual(d.e.safetyStopObligationFloor, 3.0)
    }
}
