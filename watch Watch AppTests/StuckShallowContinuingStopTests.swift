//
//  StuckShallowContinuingStopTests.swift
//  watch Watch AppTests
//
//  감압 정지에서 이어지는 안전정지(유효 구간 1.5~6.0 m, 표시 3 m)를 하는 다이버 위로 stuck-shallow 종료 확인창이 뜨지 않는다.
//  확인창은 전체 화면이고 Water Lock 아래에서는 탭으로 닫을 수 없다 — 3 m 정지에 조용히 떠 있는 다이버의 남은 정지를 가린다.
//  실제 AlarmEngine과 실제 DiveStateEngine을 DiveMainView.tick1s의 순서(확인창 판정 → FSM 틱 → 알람 틱)로 1 Hz에 몬다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class StuckShallowContinuingStopTests: XCTestCase {

    // tick1s의 순서를 옮긴 하네스. 확인창 판정은 직전 틱의 알람 상태와 FSM의 직전 의무를 읽는다.
    @MainActor
    private final class Harness {
        let alarm = AlarmEngine()
        let fsm = DiveStateEngine()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var maxDepth = 0.0
        var seconds = 0
        var promptOpenings: [Int] = []

        init() {
            alarm.reset()
            alarm.clock = { [unowned self] in self.now }
        }

        // 한 틱. 반환값: 이 틱에 확인창이 열렸는가.
        @discardableResult
        func tick(depth: Double, velocity: Double = 0, deco: Bool) -> Bool {
            now = now.addingTimeInterval(1)
            seconds += 1
            maxDepth = max(maxDepth, depth)
            let stop = alarm.safetyStop
            let stopOutstanding = stop.isRequired && !stop.isCompleted
            // DiveMainView.tick1s의 stuck-shallow 판정과 같은 식.
            let obligationPending = deco || (stopOutstanding && depth >= alarm.safetyStopObligationFloor)
            let opens = DiveStateEngine.stuckShallowPromptOpens(
                phaseIsDiving: fsm.phase == .diving, depth: depth,
                stuckSeconds: fsm.stuckShallowDivingSecondsForUI,
                obligationPending: obligationPending,
                obligationPendingAtLastTick: fsm.stuckObligationPendingAtLastTick)
            if opens { promptOpenings.append(seconds) }
            _ = fsm.tick(StateEngineInput(depth: depth, velocity: velocity, decoRequired: deco,
                                          safetyStopActive: stopOutstanding, isDebugMode: false,
                                          isSensorUnavailable: false, waterContactEvidence: .submerged,
                                          safetyStopObligationFloor: alarm.safetyStopObligationFloor))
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
            return opens
        }

        func dive(to depth: Double, decoAtDepth: Bool) {
            for _ in 0..<DiveThresholds.diveEntrySustainSec { tick(depth: 5.0, velocity: 0.6, deco: false) }
            for _ in 0..<20 { tick(depth: depth, velocity: 0.0, deco: decoAtDepth) }
        }
    }

    // 1분짜리 3 m 감압 뒤 이어지는 정지(약 2분)를 2.6~3.0 m에서 조용히 한다. 정지 중에도, 끝나는 틱에도 확인창이 없다.
    func testTheStuckShallowPromptNeverCoversAContinuingStopNorItsCompletion() async {
        let h = Harness()
        h.dive(to: 30.0, decoAtDepth: true)
        XCTAssertEqual(h.fsm.phase, .diving)
        // 3 m 감압 정지 90초 — 조용히 떠 있어 FSM의 stuck 카운터가 60을 넘는다(의무가 막는다).
        for _ in 0..<90 { h.tick(depth: 3.0, deco: true) }
        XCTAssertGreaterThanOrEqual(h.fsm.stuckShallowDivingSecondsForUI, 60, "시나리오 불성립: 카운터가 쌓이지 않았다")
        XCTAssertEqual(h.alarm.safetyStop.shallowDecoSeconds, 90)
        XCTAssertTrue(h.promptOpenings.isEmpty)
        // 의무가 2.8 m에서 풀린다 — 남은 정지 90초가 이어진다. 2.6~3.0 m로 흔들리며(정지 속도) 센다.
        var t = 0
        while h.alarm.safetyStop.phase != .completed && t < 300 {
            let depth = 2.8 + 0.2 * sin(Double(t) * 2 * .pi / 60)
            h.tick(depth: depth, deco: false)
            t += 1
        }
        XCTAssertEqual(h.alarm.safetyStop.phase, .completed, "이어지는 정지가 끝나지 않았다")
        XCTAssertTrue(h.alarm.safetyStop.continuesFromDecoStop)
        XCTAssertTrue(h.promptOpenings.isEmpty,
                      "이어지는 정지(1.5~6.0 m)를 세는 다이버 위로 종료 확인창이 떴다: t=\(h.promptOpenings)")
        // 정지가 끝난 틱과 그 뒤 몇 틱 — 쌓인 카운터로 확인창이 뜨지 않는다(FSM이 의무 해제 엣지에 카운터를 지웠다).
        for _ in 0..<10 { h.tick(depth: 2.7, deco: false) }
        XCTAssertTrue(h.promptOpenings.isEmpty, "정지를 마친 틱에 쌓인 카운터로 확인창이 떴다: t=\(h.promptOpenings)")
        XCTAssertLessThan(h.fsm.stuckShallowDivingSecondsForUI, 60)
        // 정지를 마친 뒤에도 60초 넘게 움직임이 없으면 확인창은 뜬다 — 고착 대비는 그대로다.
        for _ in 0..<70 { h.tick(depth: 2.7, deco: false) }
        XCTAssertFalse(h.promptOpenings.isEmpty, "정지를 마친 뒤의 고착에서 확인창이 영영 뜨지 않는다")
    }

    // 감압 정지가 3분을 다 채운 경우: 의무가 2.8 m에서 풀리는 틱에도 쌓인 카운터로 확인창이 뜨지 않는다.
    func testAStopFilledByTheDecoStopsOpensNoPromptWhenTheObligationClearsBelowThreeMetres() async {
        let h = Harness()
        h.dive(to: 30.0, decoAtDepth: true)
        for _ in 0..<200 { h.tick(depth: 3.0, deco: true) }
        XCTAssertTrue(h.alarm.safetyStop.satisfiedByDeco)
        XCTAssertGreaterThanOrEqual(h.fsm.stuckShallowDivingSecondsForUI, 60)
        for _ in 0..<30 { h.tick(depth: 2.8, deco: false) }
        XCTAssertTrue(h.promptOpenings.isEmpty, "감압이 끝나는 틱에 종료 확인창이 떴다: t=\(h.promptOpenings)")
    }

    // 감압이 없는 보통 정지는 종전 그대로다: 3.0 m보다 얕게 고착된(진행하지 못하는) 정지는 확인창을 막지 않는다.
    func testAnOrdinaryStopFrozenBelowThreeMetresStillLetsThePromptOpen() async {
        let h = Harness()
        h.dive(to: 20.0, decoAtDepth: false)
        for _ in 0..<130 { h.tick(depth: 2.4, deco: false) }
        XCTAssertTrue(h.alarm.safetyStop.isRequired && !h.alarm.safetyStop.isCompleted, "시나리오 불성립")
        XCTAssertEqual(h.alarm.safetyStopObligationFloor, DiveThresholds.safetyStopDepthRange.lowerBound)
        XCTAssertFalse(h.promptOpenings.isEmpty, "얼어 버린 보통 정지가 종료 확인창을 영영 막는다")
    }

    func testPromptGateTable() {
        // (다이빙, 수심, 카운터, 의무, 직전 의무, 기대)
        let rows: [(Bool, Double, Int, Bool, Bool, Bool)] = [
            (true, 2.7, 60, false, false, true), (true, 4.99, 120, false, false, true),
            (true, 5.0, 120, false, false, false), (false, 2.7, 120, false, false, false),
            (true, 2.7, 59, false, false, false), (true, 2.7, 120, true, false, false),
            (true, 2.7, 120, false, true, false), (true, 2.7, 120, true, true, false),
        ]
        for (diving, depth, counter, pending, pendingBefore, expected) in rows {
            XCTAssertEqual(DiveStateEngine.stuckShallowPromptOpens(phaseIsDiving: diving, depth: depth, stuckSeconds: counter,
                                                                   obligationPending: pending,
                                                                   obligationPendingAtLastTick: pendingBefore),
                           expected, "diving=\(diving) depth=\(depth) counter=\(counter) pending=\(pending) before=\(pendingBefore)")
        }
    }

    // 배선: 화면의 판정과 FSM 입력이 엔진의 하한과 같은 게이트를 쓴다.
    func testTheViewUsesTheEngineFloorAndTheGate() throws {
        let view = SourceContractText.compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(view.contains("let obligationPending = decoRequired || (safetyStopRequired && !safetyStopCompleted && calcDepth >= alarmEngine.safetyStopObligationFloor)"),
                      "종료 확인창이 안전정지 의무를 엔진의 하한으로 판정하지 않는다")
        XCTAssertTrue(view.contains("let stuckShallowDiving = DiveStateEngine.stuckShallowPromptOpens( phaseIsDiving: vm.stateEngine.phase == .diving, depth: calcDepth, stuckSeconds: vm.stateEngine.stuckShallowDivingSecondsForUI, obligationPending: obligationPending, obligationPendingAtLastTick: vm.stateEngine.stuckObligationPendingAtLastTick)"),
                      "종료 확인창이 '의무가 방금 풀린 틱' 게이트를 거치지 않는다")
        XCTAssertTrue(view.contains("waterContactEvidence: vm.waterContactEvidence, safetyStopObligationFloor: alarmEngine.safetyStopObligationFloor )"),
                      "FSM이 엔진의 하한을 받지 않는다")
        XCTAssertFalse(view.contains("calcDepth >= DiveThresholds.safetyStopDepthRange.lowerBound"),
                       "종료 확인창이 고정 3.0 m 하한으로 돌아갔다")
        let fsm = SourceContractText.compact(try source("watch Watch App/DiveStateEngine.swift"))
        XCTAssertTrue(fsm.contains("let obligationPending = input.decoRequired || (input.safetyStopActive && input.depth >= input.safetyStopObligationFloor)"))
        XCTAssertTrue(fsm.contains("if wasStuckObligationPending && !obligationPending && input.depth >= input.safetyStopObligationFloor { stuckShallowDivingCounter = 0 }"))
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
}
