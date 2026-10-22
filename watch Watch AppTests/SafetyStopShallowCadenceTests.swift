//
//  SafetyStopShallowCadenceTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 안전정지 '너무 얕음' 경고가 30초 간격을 지키는가.
//
//  두 곳이 함께 깨져 있었다:
//
//  C1  `clearAll()`이 `lastHapticFireTimes.removeAll()`을 했다. clearAll은 조기반환 4경로
//      (phase != .diving / !isDiving / 수면 근처 / 센서 안정화)에서 **매 틱** 호출되므로,
//      그때마다 발화 기억이 사라져 30초 cadence도 3초 debounce도 성립할 수 없었다.
//      다이브 단위 초기화는 reset()이 이미 하고 있어 clearAll의 삭제는 중복이기도 했다.
//
//  C2  그 조기반환 경로들이 `applyHapticDeduplication()`을 건너뛰었다. 발화 시각을 기록하는
//      유일한 곳이 그 함수라, 설령 C1을 고쳐도 기록이 남지 않아 cadence가 성립하지 않는다.
//      두 가지를 함께 고쳐야 한다.
//
//  증상: 안전정지를 진행하다 수면(FSM .surfacing)으로 올라온 뒤 표시 수심이 1.0~1.2 m에
//  머물면, 30초에 한 번이어야 할 경고가 **매초** 진동했다. v2.2의 '수면 0~1 m 진동 0회'
//  설계와 정면으로 어긋난다.
//
//  이 테스트는 벽시계를 쓰는 cadence를 그대로 이용한다 — 틱 40회가 수 ms 안에 끝나므로
//  정상 동작이라면 발화는 1회뿐이어야 한다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SafetyStopShallowCadenceTests: XCTestCase {

    private func input(depth: Double, phase: DivePhaseV2, isDiving: Bool = true) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth
        i.calcDepth = depth
        i.bypassSnapDepth = depth
        i.decoRequired = false
        i.isDiving = isDiving
        i.maxDepthReached = 20.0
        i.phase = phase
        i.ndl = 99
        i.diveSeconds = 120       // 센서 안정화 가드 통과
        return i
    }

    private func cautionCount(_ e: AlarmEngine) -> Int {
        e.hapticQueue.filter { $0.alarmType == .safetyStop && $0.level == .caution }.count
    }

    /// 안전정지를 .counting(일부 진행) 상태로 만든다.
    private func armCountingSafetyStop() -> AlarmEngine {
        let e = AlarmEngine()
        e.reset()
        e.tick(input(depth: 20.0, phase: .diving))       // 무장(maxDepthReached >= 10)
        for _ in 0..<8 { e.tick(input(depth: 4.0, phase: .diving)) }   // 진입 + 카운트다운 일부
        return e
    }

    // MARK: - C1+C2. surfacing 조기반환 경로에서 경고가 매초 울리면 안 된다

    func testC1_shallowCautionDoesNotFireEveryTickInSurfacing() async {
        let e = armCountingSafetyStop()
        guard case .counting(let rem) = e.safetyStop.phase, rem > 0, rem < e.safetyStop.totalSeconds else {
            return XCTFail("전제 실패 — 안전정지가 진행 중인 .counting이 아니다: \(e.safetyStop.phase)")
        }

        // 수면 복귀 후 표시 수심이 1.0~1.2 m에 머무는 구간. phase는 .surfacing이지만 isDiving은 참이라
        // tick()의 첫 조기반환(phase != .diving)을 타고 updateSafetyStop만 실행된다.
        var fires = 0
        for _ in 0..<40 {
            e.tick(input(depth: 1.1, phase: .surfacing))
            fires += cautionCount(e)
        }

        XCTAssertLessThanOrEqual(fires, 1,
            "수 ms 안에 끝난 틱 40회에서 '너무 얕음' 경고가 \(fires)회 발화했다 — "
            + "30초 cadence가 무너져 수면에서 매초 진동한다. "
            + "clearAll()이 lastHapticFireTimes를 지우거나, 조기반환 경로가 "
            + "applyHapticDeduplication()을 건너뛰면 이 값이 틱 수만큼 커진다.")
    }

    /// C2. !isDiving 조기반환 경로도 같은 계약이어야 한다.
    func testC2_sameContractOnTheNotDivingEarlyReturn() async {
        let e = armCountingSafetyStop()
        var fires = 0
        for _ in 0..<40 {
            e.tick(input(depth: 1.1, phase: .diving, isDiving: false))
            fires += cautionCount(e)
        }
        XCTAssertLessThanOrEqual(fires, 1,
            "!isDiving 조기반환 경로에서 경고가 \(fires)회 발화했다 — 같은 결함이 남아 있다")
    }

    /// C3. 그래도 한 번은 울려야 한다 — 경고를 통째로 죽이는 방향의 '수정'을 막는다.
    func testC3_theWarningStillFiresOnce() async {
        let e = armCountingSafetyStop()
        var fires = 0
        for _ in 0..<40 {
            e.tick(input(depth: 1.1, phase: .surfacing))
            fires += cautionCount(e)
        }
        XCTAssertEqual(fires, 1,
            "'너무 얕음' 경고가 한 번도 울리지 않는다 — cadence를 고치면서 경고 자체를 죽였다")
    }

    /// C4. clearAll()이 발화 기록을 지우지 않는지 소스로도 고정(다이브 단위 초기화는 reset()의 몫).
    func testC4_clearAllDoesNotWipeTheFireTimes() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/AlarmEngine.swift"),
                             encoding: .utf8)
        guard let r = src.range(of: "private func clearAll() {") else {
            return XCTFail("clearAll()을 찾지 못했다")
        }
        let body = String(src[r.upperBound...].prefix(1200))
        XCTAssertFalse(body.contains("lastHapticFireTimes.removeAll()"),
                       "clearAll()이 다시 발화 기록을 지운다 — 매 틱 호출되므로 cadence가 무너진다")
        XCTAssertTrue(src.contains("func reset()"), "reset()이 사라졌다 — 다이브 단위 초기화 주체")
    }
}
