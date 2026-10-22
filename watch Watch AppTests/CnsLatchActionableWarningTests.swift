//
//  CnsLatchActionableWarningTests.swift
//  watch Watch AppTests
//
//  2.2 통합 w1 — CNS 100 % 래치 중의 칩 중재. cns 레인이 오너에게 올린 질문('래치 뒤에 새로 뜬 경고가 칩을 잠시 가져가야 하나')에
//  오케스트레이터가 낸 답을 구현해 게이트(`AlarmCauseChipPolicy.latchWarningPreemptionEnabled`) 뒤에 꺼 두었다가,
//  **오너 추가 결정 2 #1(2026-09-27, "전부 권장대로")로 켰다.** 래치 뒤에 새로 뜬 행동 가능한 경고(급상승·NDL·ppO₂ 1.4 경고,
//  STOP MISSED)가 활성인 동안 칩을 가져가고, 해제되면 'CNS 100%' 칩으로 돌아온다. 수심 한계 경고는 칩을 가져가지 않는다.
//  래치의 나머지(빨간 CNS 값·지표, 배너 레벨, 5분 재알림)는 그대로다.
//
//  왜(게이트가 다루던 질문): 칩 정책이 레벨 우선만이면, 래치가 서 있는 동안 새로 뜬 **경고** 레벨의 원인 — 급상승 경고(12 m/min),
//  NDL 경고, ppO₂ 1.4 경고, 안전정지 미완료 'STOP MISSED' — 은 칩을 가져가지 못한다. V5는 상단 배너를 끄므로 칩이 유일한 원인
//  표시이고, 클래식 배너는 최상위(CNS 치명) 문장에 묶여 있다. 너무 빨리 올라가는 다이버는 햅틱만 느낀다.
//
//  고정하는 것:
//   · **출하 동작(게이트 켜짐 — 기본 인자)**: 래치 **뒤에** 활성화된(activatedAt ≥ cnsCriticalLatchedAt) 행동 가능한 엔진 경고
//     (ppO₂ 1.4 · 급상승 · NDL)가 활성인 동안 칩을 가져간다(주황, 그 원인의 코드). 해제되면 'CNS 100%'가 돌아온다. 래치 전부터 켜져
//     있던 경고, caution(9–12 m/min 등), 목록 밖 경고(감압 필요 WARNING·안전정지 일시중지·**수심 한계 경고** — 오너 추가 결정 2 #1)는
//     가져가지 못한다. STOP MISSED aux는 가져가고, 다른 warn aux(저수온)·info aux는 가져가지 못한다.
//     순위: 배터리 치명 > danger aux > 새 엔진 경고 > STOP MISSED > CNS 100 %. (실제 엔진 시나리오와 2¹³ 전 조합 × 기본 인자·켬·끔.)
//     게이트 값·기본 인자·호출부가 인자를 넘기지 않는다는 것은 소스로 고정한다.
//   · **게이트를 끈 경로(되돌리는 안 — 오너 결정이 필요하다)**: 새 입력 두 개가 무엇이든 칩이 cns 레인의 레벨 우선 결과 그대로다.
//   · 래치의 나머지는 게이트와 무관하게 그대로: 래치 시각은 한 번만 찍히고 reset()에서만 지워진다(래치·배너 레벨은 그대로 치명).
//   · 운영 호출부: 엔진의 활성 알람과 래치 시각에서 판정하고, 게이트가 켜졌을 때 오는 칩은 그 경고의 코드를 주황으로 그리며,
//     클래식도 그린다.
//
//  watchOS: @MainActor 엔진을 만드는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class CnsLatchActionableWarningTests: XCTestCase {

    private func input(cns: Double, depth: Double = 25, ascentRate: Double = 0, ppO2: Double = 1.2) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth; i.calcDepth = depth; i.bypassSnapDepth = depth
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 900; i.maxDepthReached = max(depth, 25)
        i.currentPPO2 = ppO2
        i.ascentRate = ascentRate
        i.cnsPercent = cns
        return i
    }

    /// 운영 호출부(DiveMainView.v5CauseChipInfo)와 같은 입력으로 칩을 고른다. `gate == nil`이면 운영 호출부처럼 게이트 인자를 넘기지
    ///   않는다(기본 인자 = latchWarningPreemptionEnabled = true — 출하 동작). true/false는 게이트를 명시한 경로다.
    private func chip(_ e: AlarmEngine, stopMissedAux: Bool = false, gate: Bool? = nil) -> (AlarmCauseChipPolicy.Kind, ActiveAlarm?) {
        let warning = e.cnsCriticalLatched
            ? AlarmCauseChipPolicy.actionableWarningNewerThanCnsLatch(e.activeAlarms, latchedAt: e.cnsCriticalLatchedAt)
            : nil
        let engineSlot = e.bannerState.level >= .warning && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm)
        let stopMissed = stopMissedAux && AlarmCauseChipPolicy.auxIsActionableWarning(text: SafetyStopIncompleteCue.v5ChipCode)
        let kind: AlarmCauseChipPolicy.Kind
        if let gate {
            kind = AlarmCauseChipPolicy.choose(
                isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                engineAlarmAtLeastWarning: engineSlot,
                sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
                batteryWarningShown: false, auxAlarmPresent: stopMissedAux,
                cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
                cnsCriticalLatched: e.cnsCriticalLatched,
                actionableWarningNewerThanCnsLatch: warning != nil,
                auxAlarmIsActionableWarning: stopMissed,
                latchWarningPreemption: gate)
        } else {
            kind = AlarmCauseChipPolicy.choose(
                isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                engineAlarmAtLeastWarning: engineSlot,
                sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
                batteryWarningShown: false, auxAlarmPresent: stopMissedAux,
                cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
                cnsCriticalLatched: e.cnsCriticalLatched,
                actionableWarningNewerThanCnsLatch: warning != nil,
                auxAlarmIsActionableWarning: stopMissed)
        }
        return (kind, warning)
    }

    private func alarm(_ type: AlarmType, _ level: AlarmLevel, at t: TimeInterval) -> ActiveAlarm {
        ActiveAlarm(id: "\(type.rawValue)_\(level.rawValue)", type: type, level: level, message: "",
                    activatedAt: Date(timeIntervalSince1970: t))
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    /// 주석 줄·줄끝 주석을 지우고 공백을 한 칸으로 — 소스 계약은 주석이 인용한 문자열에 속지 않는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 실제 엔진

    /// 출하 동작(게이트 켜짐, 운영 호출부처럼 기본 인자): 래치 뒤의 급상승 경고(12–15 m/min)가 활성인 동안 칩은 그 경고이고, STOP MISSED
    ///   aux만 있으면 STOP MISSED다. 해제되면 'CNS 100%'가 돌아온다. 게이트를 끈 경로는 종전(레벨 우선)대로 'CNS 100%'다.
    ///   **의도적으로 바꾼 기대값(오너 추가 결정 2 #1, 2026-09-27)**: 이 테스트는 게이트가 꺼져 있던 동안
    ///   `testShippingBehaviourKeepsCnsOnTheChipWhileANewerWarningIsActive`라는 이름으로 기본 인자 경로의 결과를 `.cnsCritical`로
    ///   고정했다(게이트와 함께 뒤집도록 쓰였다). 기본 인자 경로의 기대값을 `.actionableWarning`(새 경고)·`.aux`(STOP MISSED)로 바꿨고,
    ///   종전 기대값 `.cnsCritical`은 게이트를 명시적으로 끈 경로에 그대로 남겼다.
    func testShippingBehaviourLetsANewerWarningTakeTheChipWhileActiveAndCnsReturns() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 104)) }
        XCTAssertTrue(e.cnsCriticalLatched)
        XCTAssertEqual(chip(e).0, .cnsCritical)
        XCTAssertEqual(chip(e, stopMissedAux: true).0, .aux, "래치 중 STOP MISSED(warn aux)가 칩을 가져가지 못한다 — 게이트 기본값이 꺼졌다")

        for _ in 0..<5 { e.tick(input(cns: 104, depth: 24, ascentRate: -13)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .warning }, "시나리오 불성립 — 급상승 경고가 없다")
        let (kind, warning) = chip(e)
        XCTAssertEqual(warning?.type, .ascentRate, "시나리오 불성립 — 판정이 새 경고를 찾지 못했다")
        XCTAssertEqual(kind, .actionableWarning,
                       "래치 뒤의 급상승 경고가 칩을 가져가지 못한다 — latchWarningPreemptionEnabled 기본값이 꺼졌거나 게이트가 빠졌다(오너 추가 결정 2 #1)")
        XCTAssertEqual(chip(e, stopMissedAux: true).0, .actionableWarning, "새 엔진 경고가 STOP MISSED보다 위여야 한다")
        XCTAssertEqual(chip(e, gate: false).0, .cnsCritical, "게이트를 끈 경로는 레벨 우선(종전 출하 동작)이어야 한다")
        XCTAssertEqual(chip(e, stopMissedAux: true, gate: false).0, .cnsCritical)
        XCTAssertTrue(e.cnsCriticalLatched, "경고가 칩을 가져간 동안 래치가 풀렸다")
        XCTAssertEqual(e.bannerState.level, .critical, "경고가 칩을 가져간 동안 CNS 치명(수심 숫자 빨강)이 내려갔다")

        for _ in 0..<12 { e.tick(input(cns: 104, depth: 24, ascentRate: 0)) }
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate }, "시나리오 불성립 — 급상승 경고가 해제되지 않았다")
        XCTAssertEqual(chip(e).0, .cnsCritical, "경고가 해제된 뒤 'CNS 100%' 칩이 돌아오지 않는다")
    }

    /// 출하 동작: 래치 뒤에 새로 뜬 **수심 한계 경고**(38 m)는 칩을 가져가지 않는다 — 오너 추가 결정 2 #1이 목록 밖으로 확정했다.
    func testShippingBehaviourNeverLetsTheDepthLimitWarningTakeTheLatchChip() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 104)) }
        XCTAssertTrue(e.cnsCriticalLatched)
        for _ in 0..<5 { e.tick(input(cns: 104, depth: 38.5)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .depthLimit && $0.level == .warning }, "시나리오 불성립 — 수심 한계 경고가 없다")
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .depthLimit && $0.level == .critical }, "시나리오 불성립 — 39.5 m 치명까지 갔다")
        let (kind, warning) = chip(e)
        XCTAssertNil(warning, "수심 한계 경고가 래치 뒤의 '행동 가능한 경고'로 골라졌다")
        XCTAssertEqual(kind, .cnsCritical, "수심 한계 경고가 CNS 100 % 칩을 가져갔다 — 오너 추가 결정 2 #1 위반")
    }

    /// 게이트를 켠 경로: 래치 뒤의 급상승 경고(12–15 m/min)가 활성인 동안 칩은 'ASCENT'(주황 경고)이고, 해제되면 'CNS 100%'가 돌아온다.
    func testWithTheGateOnANewerAscentWarningTakesTheChipWhileActiveAndCnsReturns() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 104)) }
        XCTAssertTrue(e.cnsCriticalLatched)
        XCTAssertEqual(chip(e, gate: true).0, .cnsCritical)

        for _ in 0..<5 { e.tick(input(cns: 104, depth: 24, ascentRate: -13)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .warning }, "시나리오 불성립 — 급상승 경고가 없다")
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .critical })
        let (kind, warning) = chip(e, gate: true)
        XCTAssertEqual(kind, .actionableWarning, "게이트를 켰는데 급상승 경고가 칩을 못 가져갔다")
        XCTAssertEqual(warning?.type, .ascentRate)
        XCTAssertTrue(e.cnsCriticalLatched, "경고가 칩을 가져간 동안 래치가 풀렸다")
        XCTAssertEqual(e.bannerState.level, .critical, "경고가 칩을 가져간 동안 CNS 치명(수심 숫자 빨강)이 내려갔다")

        for _ in 0..<12 { e.tick(input(cns: 104, depth: 24, ascentRate: 0)) }
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate }, "시나리오 불성립 — 급상승 경고가 해제되지 않았다")
        XCTAssertEqual(chip(e, gate: true).0, .cnsCritical, "경고가 해제된 뒤 'CNS 100%' 칩이 돌아오지 않는다")
    }

    /// 게이트를 켜도 caution(9–12 m/min)은 래치 칩을 가져가지 못한다 — 경고 레벨만.
    func testWithTheGateOnACautionAscentDoesNotTakeTheChip() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 104)) }
        for _ in 0..<5 { e.tick(input(cns: 104, depth: 24, ascentRate: -10.5)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .caution }, "시나리오 불성립")
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .warning })
        XCTAssertEqual(chip(e, gate: true).0, .cnsCritical)
    }

    /// 게이트를 켜도 래치 **전부터** 켜져 있던 경고(ppO₂ 1.4 경고로 CNS가 쌓여 100 %에 닿았다)는 칩을 가져가지 못한다.
    func testWithTheGateOnAWarningOlderThanTheLatchDoesNotTakeTheChip() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<4 { e.tick(input(cns: 95, ppO2: 1.45)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ppo2 && $0.level == .warning }, "시나리오 불성립 — ppO₂ 경고가 없다")
        XCTAssertFalse(e.cnsCriticalLatched)
        for _ in 0..<3 { e.tick(input(cns: 101, ppO2: 1.45)) }
        XCTAssertTrue(e.cnsCriticalLatched)
        XCTAssertEqual(chip(e, gate: true).0, .cnsCritical, "래치 전의 ppO₂ 경고가 'CNS 100%'를 가렸다 — 더 새로운 원인만 가져가야 한다")
    }

    /// 래치 시각은 래치가 설 때 한 번만 찍히고 reset()(다음 다이브)에서만 지워진다.
    func testTheLatchTimeIsStampedOnceAndClearedOnlyByReset() async {
        let e = AlarmEngine(); e.reset()
        XCTAssertNil(e.cnsCriticalLatchedAt)
        e.tick(input(cns: 60))
        XCTAssertNil(e.cnsCriticalLatchedAt, "래치 전에 시각이 찍혔다")
        e.tick(input(cns: 100))
        let first = try? XCTUnwrap(e.cnsCriticalLatchedAt)
        XCTAssertNotNil(first)
        for _ in 0..<3 { e.tick(input(cns: 106)) }
        e.tick(input(cns: 106, depth: 0.5))   // 수면 게이트
        XCTAssertEqual(e.cnsCriticalLatchedAt, first, "래치가 서 있는 동안 시각이 다시 찍혔다 — 래치 전 경고가 '새 경고'가 된다")
        e.reset()
        XCTAssertNil(e.cnsCriticalLatchedAt, "다음 다이브가 앞 다이브의 래치 시각을 물려받았다")
        XCTAssertFalse(e.cnsCriticalLatched)
    }

    // MARK: - 판정(순수)

    /// 경고 레벨·목록 안 원인·래치 뒤 활성화 셋이 모두 필요하고, 여럿이면 ppO₂ > 급상승 > NDL, 같으면 더 새것.
    ///   2.2 통합 w1 비평 반영 — **의도적으로 바꾼 기대값**: 수심 한계 경고는 목록에서 빠졌다(당시 칩 코드가 alarm.depth_limit_fmt
    ///   '%@ ASCEND↑'라, CNS 치명 중 유일한 원인 표시가 상승 동사가 되지 않게). 종전 기대값(수심 한계 선택, NDL보다 위)을
    ///   '고르지 않는다'로 바꿨다. 오너 추가 결정 2 #1(2026-09-27)이 '수심 한계 경고는 칩을 가져가지 않는다'로 확정했다.
    func testTheActionableWarningSelection() {
        let latch = Date(timeIntervalSince1970: 1_000)
        func pick(_ a: [ActiveAlarm], latchedAt: Date? = latch) -> ActiveAlarm? {
            AlarmCauseChipPolicy.actionableWarningNewerThanCnsLatch(a, latchedAt: latchedAt)
        }
        XCTAssertNil(pick([alarm(.ascentRate, .warning, at: 1_010)], latchedAt: nil), "래치가 없는데 골랐다")
        XCTAssertEqual(pick([alarm(.ascentRate, .warning, at: 1_000)])?.type, .ascentRate, "래치와 같은 틱의 경고는 새 경고다")
        XCTAssertNil(pick([alarm(.ascentRate, .warning, at: 999)]), "래치 전의 경고를 골랐다")
        XCTAssertNil(pick([alarm(.ascentRate, .caution, at: 1_010)]), "caution을 골랐다")
        XCTAssertNil(pick([alarm(.ascentRate, .critical, at: 1_010)]), "치명은 이 경로가 아니다(엔진 칸이 맡는다)")
        for type in [AlarmType.ascentRate, .ndl, .ppo2] {
            XCTAssertEqual(pick([alarm(type, .warning, at: 1_010)])?.type, type, "\(type) 경고를 고르지 않았다")
        }
        for type in AlarmType.allCases where ![.ascentRate, .ndl, .ppo2].contains(type) {
            XCTAssertNil(pick([alarm(type, .warning, at: 1_010)]), "목록 밖 \(type) 경고를 골랐다")
        }
        XCTAssertNil(pick([alarm(.depthLimit, .warning, at: 1_010)]),
                     "수심 한계 경고를 골랐다 — 오너 추가 결정 2 #1: 수심 한계 경고는 CNS 100 % 칩을 가져가지 않는다")
        let many = [alarm(.ndl, .warning, at: 1_020), alarm(.depthLimit, .warning, at: 1_030),
                    alarm(.ascentRate, .warning, at: 1_010), alarm(.ppo2, .warning, at: 1_005)]
        XCTAssertEqual(pick(many)?.type, .ppo2)
        XCTAssertEqual(pick(Array(many.dropLast()))?.type, .ascentRate)
        XCTAssertEqual(pick([alarm(.ndl, .warning, at: 1_020), alarm(.depthLimit, .warning, at: 1_030)])?.type, .ndl,
                       "더 새로운 수심 한계 경고가 NDL 경고를 가렸다 — 수심 한계는 목록 밖이다")
        XCTAssertEqual(pick([alarm(.ndl, .warning, at: 1_020), alarm(.ndl, .warning, at: 1_040)])?.activatedAt,
                       Date(timeIntervalSince1970: 1_040), "같은 원인이면 더 새것")
    }

    /// aux 중에서는 'STOP MISSED'만 — 저수온(warn)·목표(info)·수심 한계·감압 위반(danger, 따로 위)은 이 입력이 아니다.
    func testOnlyStopMissedIsAnActionableAux() {
        XCTAssertTrue(AlarmCauseChipPolicy.auxIsActionableWarning(text: SafetyStopIncompleteCue.v5ChipCode))
        for other in ["alarm.chip.low_temp".localized, "alarm.chip.target_depth".localized, "alarm.chip.target_time".localized,
                      "alarm.chip.depth_limit".localized, "label.deco_violation".localized] {
            XCTAssertFalse(AlarmCauseChipPolicy.auxIsActionableWarning(text: other), "\(other)")
        }
    }

    /// 전 조합(2¹³ × 게이트 세 경로 — 기본 인자·끔·켬): 기본 인자(출하 동작)는 게이트를 켠 경로와 모든 조합에서 같다.
    ///   게이트를 끄면 두 새 입력은 어떤 조합에서도 결과를 바꾸지 않는다. 게이트를 켜도 래치가 없으면 바꾸지 않는다. 게이트를 켜고 래치
    ///   중이면 배터리 치명 > danger aux > 새 엔진 경고 > STOP MISSED > CNS 100 %. hold·천장·엔진 칸(최상위가 CNS가 아닌 경고 이상)은
    ///   여전히 그 위다.
    ///   **의도적으로 바꾼 기대값(오너 추가 결정 2 #1)**: 종전에는 기본 인자 경로를 `base`(레벨 우선, 새 입력 무시)와 같다고 고정했다.
    ///   이제 기본 인자 경로는 게이트를 켠 경로의 기대값(`expected`)과 같아야 한다. 끈 경로 == base, 켠 경로 표는 그대로다.
    func testTheLatchArbitrationInEveryCombination() {
        for bits in 0..<(1 << 13) {
            let b = (0..<13).map { bits & (1 << $0) != 0 }
            func pick(latched: Bool, newer: Bool, stopMissed: Bool, gate: Bool) -> AlarmCauseChipPolicy.Kind {
                AlarmCauseChipPolicy.choose(
                    isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                    sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7],
                    cnsCriticalLatched: latched,
                    actionableWarningNewerThanCnsLatch: newer, auxAlarmIsActionableWarning: stopMissed,
                    latchWarningPreemption: gate,
                    batteryCriticalShown: b[9], auxAlarmIsDanger: b[10])
            }
            let latched = b[8], newer = b[11], stopMissed = b[12]
            let base = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7],
                cnsCriticalLatched: latched, batteryCriticalShown: b[9], auxAlarmIsDanger: b[10])
            // 운영 호출부처럼 게이트 인자를 넘기지 않은 호출 — 기본 인자가 출하 값이다.
            let shipping = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7],
                cnsCriticalLatched: latched,
                actionableWarningNewerThanCnsLatch: newer, auxAlarmIsActionableWarning: stopMissed,
                batteryCriticalShown: b[9], auxAlarmIsDanger: b[10])
            XCTAssertEqual(pick(latched: latched, newer: newer, stopMissed: stopMissed, gate: false), base,
                           "조합 \(b): 게이트를 끈 경로에서 새 입력이 칩을 바꿨다")
            let got = pick(latched: latched, newer: newer, stopMissed: stopMissed, gate: true)
            XCTAssertEqual(shipping, got,
                           "조합 \(b): 출하 동작(게이트 기본값)이 게이트를 켠 경로와 다르다 — 오너 추가 결정 2 #1(켬)이 출하되지 않는다")
            guard latched else {
                XCTAssertEqual(got, base, "조합 \(b): 래치가 없는데 새 입력이 칩을 바꿨다")
                continue
            }
            let expected: AlarmCauseChipPolicy.Kind
            switch base {
            case .sensorLostHold, .ceilingViolation, .engineAlarm, .battery, .none: expected = base
            case .aux where b[10]: expected = .aux                         // danger aux는 그대로 위
            default:
                if newer { expected = .actionableWarning }
                else if b[6] && stopMissed { expected = .aux }
                else { expected = base }                                    // .cnsCritical
            }
            XCTAssertEqual(got, expected, "조합 \(b)")
        }
    }

    // MARK: - 배선

    /// 게이트는 켜져 있고(오너 추가 결정 2 #1), choose의 기본 인자가 그 값이며, 게이트 분기가 두 새 입력을 모두 감싼다. 운영 코드 어디에서도
    ///   게이트 인자를 넘기지 않는다(선언의 `latchWarningPreemption: Bool =` 한 곳뿐).
    ///   **의도적으로 바꾼 기대값**: 종전 이름 `testTheLatchPreemptionGateIsOffAndNoCallSiteOverridesIt`, 기대 소스 `= false`.
    func testTheLatchPreemptionGateIsOnAndNoCallSiteOverridesIt() throws {
        let policy = compact(try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/SensorLostHoldPolicy.swift"), encoding: .utf8))
        XCTAssertTrue(policy.contains("static let latchWarningPreemptionEnabled = true"),
                      "래치 중 경고 우선 게이트가 꺼졌다 — 오너 추가 결정 2 #1(2026-09-27)은 켬이다. 끄려면 오너 결정이 필요하다")
        XCTAssertEqual(policy.components(separatedBy: "latchWarningPreemptionEnabled").count - 1, 2,
                       "게이트 값은 선언과 choose의 기본 인자 두 곳에서만 쓰인다")
        XCTAssertTrue(policy.contains("latchWarningPreemption: Bool = AlarmCauseChipPolicy.latchWarningPreemptionEnabled,"),
                      "choose의 기본 인자가 게이트 값이 아니다 — 운영 호출부가 게이트를 우회한다")
        XCTAssertTrue(policy.contains("if latchWarningPreemption { if actionableWarningNewerThanCnsLatch { return .actionableWarning } if auxAlarmPresent && auxAlarmIsActionableWarning { return .aux } } return .cnsCritical"),
                      "게이트 분기가 새 엔진 경고와 STOP MISSED를 모두 감싸지 않는다")
        XCTAssertTrue(policy.contains("static let latchPreemptingWarningTypes: [AlarmType] = [.ppo2, .ascentRate, .ndl]"),
                      "래치 중 칩을 가져가는 경고 목록이 바뀌었다 — 오너 추가 결정 2 #1은 급상승·NDL·ppO₂ 1.4이고 수심 한계는 제외다")

        let appDir = repoRoot().appendingPathComponent("watch Watch App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: appDir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "워치 소스를 찾지 못했다 — 검사가 빈 목록으로 통과하면 안 된다")
        var overrides: [String] = []
        for url in files {
            let src = compact(try String(contentsOf: url, encoding: .utf8))
            let parts = src.components(separatedBy: "latchWarningPreemption:")
            for tail in parts.dropFirst() where !tail.hasPrefix(" Bool =") {
                overrides.append("\(url.lastPathComponent): …latchWarningPreemption:\(tail.prefix(40))")
            }
        }
        XCTAssertEqual(overrides, [], "운영 코드가 게이트 인자를 넘긴다 — 출하 동작이 게이트 값과 달라진다")
    }

    func testTheChipCallSiteDerivesTheWarningFromTheEngineAndDrawsItsOwnCode() throws {
        let s = compact(try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveMainView.swift"), encoding: .utf8))
        let a = try XCTUnwrap(s.range(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {"))
        let b = try XCTUnwrap(s.range(of: "private func v5AlarmCauseDisplay(", range: a.upperBound..<s.endIndex))
        let chip = String(s[a.upperBound..<b.lowerBound])
        XCTAssertTrue(chip.contains("let latchPreemptingWarning = alarmEngine.cnsCriticalLatched ? AlarmCauseChipPolicy.actionableWarningNewerThanCnsLatch(alarmEngine.activeAlarms, latchedAt: alarmEngine.cnsCriticalLatchedAt) : nil"),
                      "래치 중 새 경고를 엔진의 활성 알람·래치 시각에서 판정하지 않는다")
        XCTAssertTrue(chip.contains("actionableWarningNewerThanCnsLatch: latchPreemptingWarning != nil,"))
        XCTAssertTrue(chip.contains("auxAlarmIsActionableWarning: !settingsManager.activeDisplayConfig.useLegacyDiveLayout && (v5AuxAlarm.map { AlarmCauseChipPolicy.auxIsActionableWarning(text: $0.text) } ?? false),"),
                      "STOP MISSED가 래치 중 칩을 가져가지 못한다(V5에서만 — 클래식은 aux를 칩으로 그리지 않는다)")
        XCTAssertTrue(chip.contains("case .actionableWarning: guard let warning = latchPreemptingWarning else { return nil } let d = v5AlarmCauseDisplay(warning.type) return (d.icon, d.code, DiveColors.v5AccentOrange)"),
                      "칩이 그 경고의 코드(ASCENT·NDL·PPO₂·수심 한계)를 주황(경고)으로 그리지 않는다")
        XCTAssertTrue(chip.contains("kind != .sensorLostHold, kind != .sensorDelay, kind != .cnsCaution, kind != .actionableWarning,"),
                      "클래식이 이 칩을 그리지 않는다 — 클래식 배너는 최상위(CNS 치명) 문장에 묶여 있다")

        let engine = compact(try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/AlarmEngine.swift"), encoding: .utf8))
        XCTAssertEqual(engine.components(separatedBy: "cnsCriticalLatchedAt = ").count - 1, 2,
                       "래치 시각의 쓰기는 래치가 서는 곳과 reset() 두 곳뿐이어야 한다")
        XCTAssertTrue(engine.contains("if !cnsCriticalLatched { cnsCriticalLatchedAt = Date() } cnsCriticalLatched = true"),
                      "래치 시각이 래치가 설 때 한 번만 찍히지 않는다(activatedAt과 같은 시계)")
        XCTAssertTrue(engine.contains("cnsCriticalLatched = false cnsCriticalLatchedAt = nil"), "reset()이 래치 시각을 지우지 않는다")
    }
}
