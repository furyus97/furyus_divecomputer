//
//  CnsCriticalPersistenceTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — CNS 100 %의 표시·햅틱 계약.
//
//  고정하는 것:
//   · 100 %는 **다이브 끝까지 치명**이다. 수면 게이트(1 m 미만·surfacing·다이브 전 3초)의 clearAll()이 CNS 치명 알람을
//     지우지 않고, 래치(cnsCriticalLatched)는 reset()(다음 다이브)에서만 내린다. 잠깐 떴다 사라지는 경고가 아니다.
//   · 화면 전체를 경보로 덮지 않는다: 배너는 **깜빡이지 않는** 빨강이고, 새로 뜬 다른 치명(PPO₂ 등)은 여전히 깜빡이며 칩을 가져간다.
//   · 햅틱은 최초 진입 **즉시**, 그 뒤 100 % 이상인 동안 **5분마다** — 매 샘플이 아니다. 같은 틱에 다른 알람의 햅틱이 있으면
//     한 틱 양보한다(dedup이 한 틱에 하나만 남기므로 새 경고의 첫 햅틱을 빼앗지 않게).
//   · 80 % 주의의 햅틱만 설정으로 끌 수 있다(시각은 남는다). 100 %의 햅틱·시각을 끄는 입력은 없다.
//   · 안전정지 배너는 CNS 100 %에 눌리지 않고, 정지가 끝난 뒤의 '완료' 배너는 CNS 100 %에게 자리를 내준다.
//   · 칩: CNS 100 %는 전용 칸 cnsCritical — engineAlarm·천장·hold 아래, 모든 caution 칸 위(전 조합).
//   · 칩(리뷰): 래치 중에도 배터리 치명(≤ 5 %)과 danger aux(수면 'DECO VIOLATION'·수심 한계)는 칩을 가져간다 — 래치가 수면에서도
//     서 있어, 그 위였을 때는 수면 감압 위반의 10초 `.failure`가 'CNS 100%' 칩 아래에서 울렸다. 래치가 없으면 두 입력은 아무것도
//     바꾸지 않는다(2.2 이전 순서 그대로). 운영 호출부는 V5에서만 두 입력을 넘긴다(클래식은 두 원인을 칩으로 그리지 않는다).
//
//  watchOS: @MainActor 엔진을 만드는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class CnsCriticalPersistenceTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)

    private func input(cns: Double, depth: Double = 30, phase: DivePhaseV2 = .diving) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth; i.calcDepth = depth; i.bypassSnapDepth = depth
        i.isDiving = true; i.phase = phase
        i.diveSeconds = 600; i.maxDepthReached = depth
        i.currentPPO2 = 1.2
        i.cnsPercent = cns
        return i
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

    private func cnsCritical(_ e: AlarmEngine) -> Bool {
        e.activeAlarms.contains { $0.type == .cns && $0.level == .critical }
    }

    /// 가짜 시계를 단 엔진 — 5분 재알림을 실시간으로 기다리지 않는다(dedup·재알림이 같은 시계를 본다).
    private func engine(at start: Date) -> (AlarmEngine, (TimeInterval) -> Void) {
        let e = AlarmEngine(); e.reset()
        var now = start
        e.clock = { now }
        return (e, { now = now.addingTimeInterval($0) })
    }

    // MARK: - 다이브 끝까지

    func testCriticalSurvivesEverySurfaceGateUntilTheNextDive() async {
        // 10 m 미만 다이브 — 안전정지 권고(최대 수심 ≥ 10 m)가 배너에 끼지 않는 장면에서 게이트만 본다(정지는 아래 별도 테스트).
        let e = AlarmEngine(); e.reset()
        e.tick(input(cns: 104, depth: 9))
        XCTAssertTrue(cnsCritical(e))

        for gate in [input(cns: 104, depth: 0.5),                       // 1 m 미만 게이트
                     input(cns: 104, depth: 8, phase: .surfacing),      // surfacing phase 게이트
                     { var i = input(cns: 104, depth: 9); i.diveSeconds = 1; return i }()] {   // 다이브 전 3초 게이트
            for _ in 0..<5 { e.tick(gate) }
            XCTAssertTrue(cnsCritical(e), "수면 게이트의 clearAll()이 CNS 100 %를 지웠다 — 잠깐 떴다 사라지는 경고가 된다")
            XCTAssertTrue(e.cnsCriticalLatched)
            XCTAssertEqual(e.bannerState.level, .critical, "게이트 동안 수심 숫자(배너 레벨)가 빨강에서 풀렸다")
            XCTAssertFalse(e.bannerState.isFlashing)
        }
        // 다른 알람의 수면 소거는 그대로다(진동 0회 설계).
        var ascent = input(cns: 104, depth: 9); ascent.ascentRate = -20
        for _ in 0..<4 { e.tick(ascent) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate })
        for _ in 0..<2 { e.tick(input(cns: 104, depth: 0.5)) }
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .ascentRate }, "래치가 다른 알람의 수면 소거까지 막았다")
        XCTAssertEqual(e.activeAlarms.map(\.type), [.cns])

        e.reset()
        XCTAssertFalse(e.cnsCriticalLatched, "다음 다이브가 앞 다이브의 치명을 물려받았다")
        XCTAssertTrue(e.activeAlarms.isEmpty)
    }

    /// 규칙이 아직 한 번도 평가되지 않은 상태(수면에서 이미 100 % — 잔류가 큰 반복 다이브)에서도 래치가 선다 — 칩이 곧바로 뜬다.
    func testLatchRisesFromTheDivingInputEvenBeforeTheRuleIsEvaluated() async {
        let e = AlarmEngine(); e.reset()
        e.tick(input(cns: 101, depth: 0.4))
        XCTAssertTrue(e.cnsCriticalLatched, "수면 게이트 앞에서 래치를 보지 않는다")
        XCTAssertFalse(cnsCritical(e), "규칙 자체는 수면에서 평가되지 않는다")

        let ready = AlarmEngine(); ready.reset()
        var notDiving = input(cns: 150); notDiving.isDiving = false
        ready.tick(notDiving)
        XCTAssertFalse(ready.cnsCriticalLatched, "다이브가 아닌 상태(Ready·hold·복구 대기)에서 래치했다")
    }

    // MARK: - 깜빡임

    func testCnsBannerIsSteadyAndANewerCriticalStillFlashesAndTakesTheChip() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 110)) }
        XCTAssertEqual(e.topPriorityAlarm?.type, .cns)
        XCTAssertFalse(e.bannerState.isFlashing, "CNS 100 % 배너가 깜빡인다")

        var ppo2 = input(cns: 110); ppo2.currentPPO2 = 1.70
        for _ in 0..<2 { e.tick(ppo2) }
        XCTAssertEqual(e.topPriorityAlarm?.type, .ppo2)
        XCTAssertTrue(e.bannerState.isFlashing, "새로 뜬 PPO₂ 치명이 깜빡이지 않는다 — CNS와 구분되지 않는다")
        let kind = AlarmCauseChipPolicy.choose(
            isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
            engineAlarmAtLeastWarning: e.bannerState.level >= .warning
                && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
            sensorDelayActive: false, batteryWarningShown: false, auxAlarmPresent: false,
            cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
            cnsCriticalLatched: e.cnsCriticalLatched)
        XCTAssertEqual(kind, .engineAlarm, "더 높은 위험(PPO₂ 치명)이 칩을 즉시 가져가지 못했다")

        XCTAssertTrue(AlarmEngine.isSteadyCritical(ActiveAlarm(id: "CNS_3", type: .cns, level: .critical, message: "", activatedAt: t0)))
        for type in AlarmType.allCases where type != .cns {
            XCTAssertFalse(AlarmEngine.isSteadyCritical(ActiveAlarm(id: "x", type: type, level: .critical, message: "", activatedAt: t0)),
                           "\(type) 치명이 깜빡임을 잃었다")
        }
    }

    // MARK: - 햅틱 주기

    func testCriticalHapticIsImmediateThenEveryFiveMinutesNotPerSample() async {
        let (e, advance) = engine(at: t0)
        var times: [TimeInterval] = []
        var elapsed: TimeInterval = 0
        // 12분 동안 1초 틱 — 진입(0 s)·300 s·600 s에서만.
        for _ in 0..<(12 * 60) {
            e.tick(input(cns: 120))
            if e.hapticQueue.contains(where: { $0.alarmType == .cns && $0.level == .critical }) { times.append(elapsed) }
            advance(1); elapsed += 1
        }
        XCTAssertEqual(times, [0, 300, 600], "CNS 100 % 햅틱은 최초 진입 즉시 + 5분마다여야 한다: \(times)")
        XCTAssertEqual(AlarmEngine.cnsCriticalReAlertSeconds, 300, "오너 결정 '기본 5분'")
        let patterns = Set(e.hapticQueue.map(\.pattern))
        XCTAssertFalse(patterns.contains(.repeated), "3초 반복 패턴으로 바뀌었다")
    }

    func testReAlertYieldsOneTickToAnotherAlarmsFirstHaptic() async {
        let (e, advance) = engine(at: t0)
        e.tick(input(cns: 120))                                         // 진입 햅틱 (t0)
        XCTAssertTrue(e.hapticQueue.contains { $0.alarmType == .cns })
        advance(299)
        var ndl = input(cns: 120); ndl.ndl = 3                           // NDL 경고 sustain 2 s
        e.tick(ndl)                                                     // t0+299: sustain 1/2
        advance(1)
        e.tick(ndl)                                                     // t0+300: NDL 경고 활성화 + CNS 재알림 기한
        XCTAssertEqual(e.hapticQueue.map(\.alarmType), [.ndl],
                       "CNS 재알림이 같은 틱에 새로 뜬 NDL 경고의 첫 햅틱을 dedup에서 빼앗았다: \(e.hapticQueue)")
        advance(1)
        e.tick(ndl)                                                     // t0+301: 빈 틱 — CNS가 울린다
        XCTAssertEqual(e.hapticQueue.map(\.alarmType), [.cns], "미룬 재알림이 다음 빈 틱에 울리지 않았다")
        XCTAssertEqual(e.hapticQueue.first?.pattern, .criticalOnce)

        // 최대 유예(5 s)를 넘으면 함께 넣고 dedup(레벨 우선)에 맡긴다 — 무한히 굶지 않는다.
        XCTAssertEqual(AlarmEngine.reAlertMaxDeferSeconds, 5)
    }

    func testReAlertCadenceIsDiveScopedAcrossASurfaceGate() async {
        let (e, advance) = engine(at: t0)
        e.tick(input(cns: 120))                                         // 진입 (t0)
        advance(100)
        for _ in 0..<150 { e.tick(input(cns: 120, depth: 0.5)); advance(1) }   // 수면 150 s — 평가 경로가 아니다
        var fired = 0
        for _ in 0..<40 {                                               // t0+250 … t0+290: 재하강, 아직 5분 전
            e.tick(input(cns: 120))
            fired += e.hapticQueue.filter { $0.alarmType == .cns && $0.level == .critical }.count
            advance(1)
        }
        XCTAssertEqual(fired, 0, "수면을 다녀오자 주기가 처음부터 다시 시작해 곧바로 다시 울렸다(매 재하강마다 진동)")
        for _ in 0..<20 {
            e.tick(input(cns: 120))
            fired += e.hapticQueue.filter { $0.alarmType == .cns && $0.level == .critical }.count
            advance(1)
        }
        XCTAssertEqual(fired, 1, "진입 후 5분이 지나 물속에서 재알림이 한 번 울려야 한다")
    }

    // MARK: - 설정

    func testCautionHapticCanBeSwitchedOffButTheVisualAndTheCriticalCannot() async {
        let e = AlarmEngine(); e.reset()
        var off = input(cns: 85); off.cnsCautionAlertEnabled = false
        var events: [HapticEvent] = []
        for _ in 0..<5 { e.tick(off); events += e.hapticQueue.filter { $0.alarmType == .cns } }
        XCTAssertTrue(events.isEmpty, "80 % 햅틱을 끄는 설정이 듣지 않는다: \(events)")
        XCTAssertTrue(AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms), "햅틱만 끄는 설정이 시각(칩)까지 껐다")

        var critOff = input(cns: 120); critOff.cnsCautionAlertEnabled = false
        for _ in 0..<3 { e.tick(critOff); events += e.hapticQueue.filter { $0.alarmType == .cns } }
        XCTAssertEqual(events.map(\.level), [.critical], "80 % 설정이 100 % 치명 햅틱까지 껐다 — 치명 햅틱은 숨길 수 없다")

        XCTAssertFalse(AlarmEngine.activationHapticAllowed(type: .cns, level: .caution, input: off))
        for type in AlarmType.allCases {
            for level in AlarmLevel.allCases where !(type == .cns && level == .caution) {
                XCTAssertTrue(AlarmEngine.activationHapticAllowed(type: type, level: level, input: off),
                              "\(type) \(level): CNS 80 % 설정이 다른 알람의 햅틱을 막는다")
            }
        }
    }

    // MARK: - 안전정지 배너

    func testSafetyStopBannerIsNotSuppressedAndTheCompletedBannerYields() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<4 { e.tick(input(cns: 105, depth: 18)) }
        XCTAssertTrue(cnsCritical(e))
        for _ in 0..<4 { e.tick(input(cns: 105, depth: 5)) }
        guard case .counting = e.safetyStop.phase else {
            return XCTFail("안전정지 카운트다운이 시작되지 않았다 — 시나리오 불성립: \(e.safetyStop.phase)")
        }
        XCTAssertNotEqual(e.bannerState.message, "alarm.cns_critical".localized,
                          "CNS 100 %가 안전정지 배너(클래식의 정지 지시)를 다이브 끝까지 누른다")
        let chip = AlarmCauseChipPolicy.choose(
            isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
            engineAlarmAtLeastWarning: e.bannerState.level >= .warning
                && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
            sensorDelayActive: false, batteryWarningShown: false, auxAlarmPresent: false,
            cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
            cnsCriticalLatched: e.cnsCriticalLatched)
        XCTAssertEqual(chip, .cnsCritical, "정지 배너가 배너를 가져간 동안 CNS 100 % 칩이 사라졌다")
        XCTAssertFalse(AlarmCauseChipPolicy.classicBannerCarriesCnsCritical(bannerLevel: e.bannerState.level, topAlarm: e.topPriorityAlarm),
                       "정지 배너 동안 클래식이 CNS 칩을 거른다 — 클래식에 CNS 100 %가 사라진다")

        for _ in 0..<200 { e.tick(input(cns: 105, depth: 4.5)) }
        XCTAssertTrue(e.safetyStop.isCompleted, "안전정지가 끝나지 않았다 — 시나리오 불성립: \(e.safetyStop.phase)")
        XCTAssertEqual(e.bannerState.message, "alarm.cns_critical".localized,
                       "'완료' 배너(재하강 전까지 다이브 끝까지 남는다)가 CNS 100 %를 끝까지 가렸다")
        XCTAssertEqual(e.bannerState.level, .critical)
        XCTAssertTrue(AlarmCauseChipPolicy.classicBannerCarriesCnsCritical(bannerLevel: e.bannerState.level, topAlarm: e.topPriorityAlarm))
    }

    // MARK: - 칩 순위 (전 조합)

    func testCnsCriticalChipSlotInEveryCombination() {
        for bits in 0..<(1 << 8) {
            let b = (0..<8).map { bits & (1 << $0) != 0 }
            let without = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7])
            let with = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7],
                cnsCriticalLatched: true)
            let expected: AlarmCauseChipPolicy.Kind
            switch without {
            case .sensorLostHold, .ceilingViolation, .engineAlarm: expected = without   // 행동 가능한 칸·hold는 그대로 위
            case .none where !b[0]: expected = .none                                     // 칩은 다이브 중에만
            default: expected = .cnsCritical                                             // 모든 caution 칸 위(치명 > caution)
            }
            XCTAssertEqual(with, expected, "조합 \(b)")
        }
    }

    // MARK: - 래치 위로 올라가는 두 치명 신호 (리뷰 2026-09-27)

    /// 전 조합(2¹⁰): 래치가 없으면 두 새 입력은 결과를 바꾸지 않고, 래치 중에는 배터리 치명 > danger aux > CNS 100 % 순으로 칩을 가져간다.
    ///   행동 가능한 칸(hold·천장·엔진)은 여전히 그 위, 경고 레벨(치명 아닌 배터리·danger 아닌 aux)은 래치 아래다.
    func testCriticalBatteryAndDangerAuxOutrankTheLatchAndChangeNothingWithoutIt() {
        for bits in 0..<(1 << 10) {
            let b = (0..<10).map { bits & (1 << $0) != 0 }
            func pick(latched: Bool, batteryCritical: Bool, danger: Bool) -> AlarmCauseChipPolicy.Kind {
                AlarmCauseChipPolicy.choose(
                    isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                    sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: b[7],
                    cnsCriticalLatched: latched, batteryCriticalShown: batteryCritical, auxAlarmIsDanger: danger)
            }
            let batteryCritical = b[8], danger = b[9]
            let base = pick(latched: false, batteryCritical: false, danger: false)
            XCTAssertEqual(pick(latched: false, batteryCritical: batteryCritical, danger: danger), base,
                           "조합 \(b): 래치가 없는데 새 입력이 칩을 바꿨다 — 2.2 이전 순서가 바뀌었다")

            let expected: AlarmCauseChipPolicy.Kind
            switch base {
            case .sensorLostHold, .ceilingViolation, .engineAlarm: expected = base
            case .none where !b[0]: expected = .none
            default:
                if b[5] && batteryCritical { expected = .battery }
                else if b[6] && danger { expected = .aux }
                else { expected = .cnsCritical }
            }
            XCTAssertEqual(pick(latched: true, batteryCritical: batteryCritical, danger: danger), expected, "조합 \(b)")
        }
    }

    /// 실제 엔진: CNS 100 % 뒤 감압 의무를 남기고 surfacing에 들어간 장면. 수면 게이트가 CNS 치명만 남기므로 engineAlarm 칸은
    ///   닫히고, 뷰가 10초마다 띄우는 danger aux('DECO VIOLATION')가 칩을 가져가야 한다. aux가 내려가면 다시 'CNS 100%'다.
    func testSurfaceDecoViolationChipIsVisibleWhileTheCnsLatchHolds() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 104, depth: 21)) }
        XCTAssertTrue(e.cnsCriticalLatched)
        e.tick(input(cns: 104, depth: 3, phase: .surfacing))
        XCTAssertTrue(cnsCritical(e), "수면 게이트가 CNS 치명을 지웠다 — 시나리오 불성립")
        func chip(auxDanger: Bool?) -> AlarmCauseChipPolicy.Kind {
            AlarmCauseChipPolicy.choose(
                isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                engineAlarmAtLeastWarning: e.bannerState.level >= .warning
                    && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
                sensorDelayActive: false, batteryWarningShown: false, auxAlarmPresent: auxDanger != nil,
                cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
                cnsCriticalLatched: e.cnsCriticalLatched,
                batteryCriticalShown: false, auxAlarmIsDanger: auxDanger == true)
        }
        XCTAssertEqual(chip(auxDanger: true), .aux, "수면 감압 위반의 `.failure`가 'CNS 100%' 칩 아래에서 울린다 — 원인 표시가 틀렸다")
        XCTAssertEqual(chip(auxDanger: nil), .cnsCritical, "aux가 내려간 뒤 CNS 100 % 칩이 돌아오지 않는다")
        // 2.2 통합 w1 비평 반영: 메시지를 cns 레인 원문으로 되돌렸다(기대값은 처음부터 그대로).
        //   오너 추가 결정 2 #1(2026-09-27)로 래치 중 STOP MISSED는 칩을 가져간다(AlarmCauseChipPolicy.latchWarningPreemptionEnabled = true,
        //   CnsLatchActionableWarningTests가 고정). 여기 호출은 auxAlarmIsActionableWarning을 넘기지 않으므로(기본 false) 이 aux는 STOP MISSED가
        //   아닌 warn aux(저수온 등)다 — 그것은 여전히 래치 아래다. 기대값은 그대로다.
        XCTAssertEqual(chip(auxDanger: false), .cnsCritical, "STOP MISSED가 아닌 warn aux(저수온 등)가 CNS 100 % 치명을 밀어냈다 — 레벨 우선 위반")
    }

    /// 운영 호출부: 두 입력을 V5에서만, 실제 상태에서 넘긴다.
    func testTheChipCallSitePassesTheTwoOutrankingInputsOnV5Only() throws {
        let s = compact(try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveMainView.swift"), encoding: .utf8))
        let a = try XCTUnwrap(s.range(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {"))
        let b = try XCTUnwrap(s.range(of: "private func v5AlarmCauseDisplay(", range: a.upperBound..<s.endIndex))
        let chip = String(s[a.upperBound..<b.lowerBound])
        XCTAssertTrue(chip.contains("batteryCriticalShown: !settingsManager.activeDisplayConfig.useLegacyDiveLayout && showBatteryWarning && batteryWarningLevel == .critical,"),
                      "배터리 치명이 래치 중 칩을 가져가지 못한다 — 30초 `.failure` × 4가 'CNS 100%' 아래에서 울린다")
        XCTAssertTrue(chip.contains("auxAlarmIsDanger: !settingsManager.activeDisplayConfig.useLegacyDiveLayout && v5AuxAlarm?.kind == .danger)"),
                      "danger aux(수면 DECO VIOLATION)가 래치 중 칩을 가져가지 못한다")
    }
}
