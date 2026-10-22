//
//  CeilingViolationChipTests.swift
//  watch Watch AppTests
//
//  2.0.1 / 라이브 148 결함: 천장 위반(CRITICAL)과 감압 필요(WARNING)는 둘 다 AlarmType.deco 라,
//  V5 원인 칩이 두 상태에 똑같은 "DECO" + 위를 가리키는 화살표를 그렸다 — 주황이 빨강으로 바뀌는 것이
//  유일한 차이였다. V5 경로는 상단 배너를 끄므로(alarm.ceiling_violation "CEILING — DO NOT ASCEND"
//  문장은 레거시 배너 전용) '천장 위에 있다'를 말하는 표면이 다섯 크라운 페이지 어디에도 없었다.
//
//  오너 결정(2026-09-18): 전용 코드 "CEILING ↓"(빨강), 일반 DECO 칩보다 위,
//  센서 상실 hold 아래(그 화면은 수심을 '--'로 그린다), SENSOR DELAY 는 이 지시를 누르지 못한다.
//  **물 밖 증거가 있으면 지시를 내지 않는다** — 필터가 1.0~1.2 m 에 고착되면 천장 critical 이 물 밖에서도
//  활성이라(빌드 147 수영장 필드 상태), 수면에 올라온 감압 생략 다이버에게 재하강을 지시하게 된다.
//  그때는 종전대로 빨간 'DECO' 가 남는다 — 경고를 지우는 게 아니라 틀린 지시를 안 찍는 것이다.
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async 여야 한다(CLAUDE.md).
//  테스트 메서드는 인자를 받지 않는다 — #filePath 는 private 헬퍼에만 둔다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class CeilingViolationChipTests: XCTestCase {

    // MARK: - 소스 판독 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    /// 주석 줄을 버리고 공백을 하나로 접는다(InstrumentAuditFixesTests 와 같은 관용).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// 선언부터 4칸 들여쓰기 닫는 중괄호까지(= 함수 본문).
    private func body(of signature: String, in src: String) throws -> String {
        let a = try XCTUnwrap(src.range(of: signature), "\(signature) 를 찾지 못했다")
        let e = try XCTUnwrap(src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex), "본문 끝을 찾지 못했다")
        return String(src[a.lowerBound..<e.upperBound])
    }

    // MARK: - 입력 헬퍼

    /// 감압 의무가 있는 다이버. 천장 9 m 고정, 수심만 바꾼다.
    ///   7.5 m 는 안전정지 진입 수심(6 m) 밖이고 38 m 미만이라 DEPTH LIMIT 룰도 끼어들지 않는다.
    ///   ndl 기본 99 라 NDL 룰도, currentPPO2 기본 0.21 이라 PPO₂ 룰도 조용하다.
    private func decoInput(depth: Double) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth; i.calcDepth = depth; i.bypassSnapDepth = depth
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 600; i.maxDepthReached = 36
        i.decoRequired = true; i.ceiling = 9.0
        return i
    }

    /// DiveMainView.v5CauseChipInfo 와 같은 배선으로 판정한다.
    private func chip(_ e: AlarmEngine, outOfWater: Bool = false) -> AlarmCauseChipPolicy.Kind {
        AlarmCauseChipPolicy.choose(
            isDiving: true,
            sensorLostHoldActive: false,
            ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms,
                                                                               outOfWaterEvidence: outOfWater),
            engineAlarmAtLeastWarning: e.bannerState.level >= .warning,
            sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
            batteryWarningShown: false, auxAlarmPresent: false)
    }

    // MARK: - 실제 AlarmEngine: 천장 아래 = DECO, 천장 위 = CEILING, 복귀하면 다시 DECO

    func testCeilingViolationGetsItsOwnChipWhileDecoObligationKeepsDeco() async {
        let e = AlarmEngine()
        e.reset()

        // 1) 천장 9 m 아래 12 m — 감압 의무만 있다(WARNING sustain 3 s).
        for _ in 0..<4 { e.tick(decoInput(depth: 12.0)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .deco && $0.level == .warning },
                      "감압 필요(warning)가 활성화되지 않았다 — 입력이 시나리오를 만들지 못했다")
        XCTAssertFalse(e.activeAlarms.contains { $0.level == .critical },
                       "이 구간에 critical 이 있으면 안 된다 — 아래 단언들이 무엇을 재는지 흐려진다")
        XCTAssertFalse(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
                       "천장보다 깊은데 위반으로 읽었다 — 규정대로 상승 중인 다이버에게 '내려가라'가 뜬다")
        XCTAssertEqual(chip(e), .engineAlarm, "감압 필요(경고)가 CEILING 칩을 가져갔다")

        // 2) 7.5 m — 천장보다 1.5 m 위. CRITICAL sustain 2 s.
        for _ in 0..<3 { e.tick(decoInput(depth: 7.5)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .deco && $0.level == .critical },
                      "천장 위반 critical 이 활성화되지 않았다")
        XCTAssertTrue(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false))
        XCTAssertEqual(chip(e), .ceilingViolation,
                       "천장 위반인데 일반 DECO 칩 그대로다 — 위를 가리키는 화살표만 남고 '천장 위'가 화면에 없다")

        // 3) 천장+0.5 m 아래로 복귀 → critical clear. 의무는 남는다.
        for _ in 0..<3 { e.tick(decoInput(depth: 12.0)) }
        XCTAssertFalse(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
                       "천장 아래로 돌아왔는데 위반이 남았다")
        XCTAssertEqual(chip(e), .engineAlarm, "복귀 후에도 CEILING 칩이 남았다")
    }

    /// 술어에서 `$0.type == .deco` 를 빼는 뮤테이션을 잡는다.
    ///   그 뮤턴트는 급상승·PPO₂·센서 상실 같은 아무 critical 에도 빨간 '내려가라'를 그린다 —
    ///   천장이 어디에도 없는데 하강을 지시하는 것이라 부상 방향이다.
    func testANonDecoCriticalIsNeverReadAsACeilingViolation() async {
        let e = AlarmEngine()
        e.reset()
        var i = AlarmInput()
        i.depth = 30; i.calcDepth = 30; i.bypassSnapDepth = 30
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 600; i.maxDepthReached = 30
        i.decoRequired = false; i.ceiling = 0.0
        i.currentPPO2 = 1.70                      // 절대 한계(ppO2DecoLimit 1.60) 초과 — CRITICAL, sustain 1 s
        for _ in 0..<3 { e.tick(i) }

        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical },
                      "PPO₂ critical 이 활성화되지 않았다 — 시나리오가 성립하지 않는다")
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .deco },
                       "감압 알람이 없어야 하는 입력인데 활성이다")
        XCTAssertFalse(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
                       "천장이 없는데 위반으로 읽었다 — 술어가 레벨만 보고 타입을 잃었다")
        XCTAssertEqual(chip(e), .engineAlarm,
                       "PPO₂ critical 에 'CEILING ↓'가 떴다 — 없는 천장으로 하강을 지시한다")
    }

    /// 의도된 행동 변화를 고정한다: PPO₂ critical 이 **먼저** 활성이어도 칩은 CEILING 이다.
    ///   종전에는 topPriorityAlarm 이 같은 critical 을 활성화 순서로 갈라(alarmPriority 에서
    ///   deco·ppo2 가 둘 다 4, max(by:) 는 동률에서 앞선 것을 남긴다) 먼저 뜬 PPO₂ 가 이겼다.
    ///   실사용 동시 발생은 사실상 불가능하다(위반은 수심 < 천장 ≤ ~12 m 이므로 그 수심의 ppO₂ 는
    ///   천장에서보다 더 낮다) — AlarmInput 은 평범한 구조체라 정책 테스트로만 만들 수 있는 상태다.
    func testCeilingOutranksAPpo2CriticalThatActivatedFirst() async {
        let e = AlarmEngine()
        e.reset()

        var deep = decoInput(depth: 12.0)         // 아직 위반 아님
        deep.currentPPO2 = 1.70                   // PPO₂ critical 먼저(sustain 1 s)
        for _ in 0..<4 { e.tick(deep) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical },
                      "PPO₂ critical 이 먼저 활성화되지 않았다 — 동률 시나리오가 성립하지 않는다")

        var shallow = decoInput(depth: 7.5)       // 이제 천장 위반 추가
        shallow.currentPPO2 = 1.70
        for _ in 0..<3 { e.tick(shallow) }

        XCTAssertTrue(e.activeAlarms.contains { $0.type == .deco && $0.level == .critical })
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical })
        XCTAssertEqual(e.topPriorityAlarm?.type, .ppo2,
                       "엔진의 동률이 해소됐다면 이 단언은 지워도 된다 — 아래 칩 단언이 본체다")
        XCTAssertEqual(chip(e), .ceilingViolation,
                       "PPO₂ critical 이 먼저 떴다는 이유로 '천장 위'가 사라졌다")
    }

    /// 오너 결정(2026-09-18): SENSOR DELAY 는 천장 지시를 누르지 못한다. 센서 상실 hold 는 누른다.
    ///   hold 화면은 수심과 수심 파생값을 전부 '--'로 그린다 — 화면이 거부하는 수심으로 지시를 낼 수 없다.
    ///   지연(caution)은 다르다: 천장 룰은 일부러 bypassSnapDepth 로 판정하고(v4.0.8 S1),
    ///   그 화면은 여전히 수심 숫자를 찍으며, 낡은 수심이 만드는 오차는 '이미 지나간 위반'뿐이다.
    func testSensorDelayDoesNotSuppressTheCeilingDirectiveButTheHoldDoes() async {
        let e = AlarmEngine()
        e.reset()
        var i = decoInput(depth: 7.5)
        i.sensorStatus = .stale                   // SENSOR DELAY caution
        for _ in 0..<4 { e.tick(i) }

        XCTAssertTrue(AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
                      "SENSOR DELAY caution 이 활성화되지 않았다 — 시나리오가 성립하지 않는다")
        XCTAssertTrue(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false))
        XCTAssertEqual(chip(e), .ceilingViolation,
                       "센서 지연이 '천장 위'를 지웠다 — 이 알람은 일부러 snap 면역 수심으로 판정한다")

        // 같은 위반, 센서 상실 hold 중 — hold 가 이긴다.
        XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: true, sensorLostHoldActive: true,
                                                   ceilingViolationActive: true,
                                                   engineAlarmAtLeastWarning: true,
                                                   sensorDelayActive: false,
                                                   batteryWarningShown: false, auxAlarmPresent: false),
                       .sensorLostHold,
                       "수심을 '--'로 그리는 화면에서 그 수심으로 만든 지시를 냈다")
    }

    // MARK: - 수면: 물 밖에서는 재하강을 지시하지 않는다(그러나 경고는 남는다)

    /// 빌드 147 수영장 필드 상태: 출수했는데 필터가 1.0~1.2 m 에 고착돼 FSM 이 .diving 에 머문다.
    ///   AlarmEngine 의 게이트는 max(depth, bypassSnapDepth) >= 1.0 이라 천장 critical 이 **물 밖에서도**
    ///   활성이다. 이때 'CEILING ↓' 는 감압을 생략하고 올라온 다이버에게 재하강을 지시하는 셈이다
    ///   (생략감압 표준 절차: 수면 지원·산소 없이 재하강 금지).
    ///   중요한 것은 **무음으로 만들지 않는다**는 점이다 — 칩은 빨간 DECO(engineAlarm)로 남는다.
    func testASurfacedDiverIsNeverToldToDescendAndKeepsTheRedDecoChip() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<4 { e.tick(decoInput(depth: 12.0)) }   // 의무 성립
        for _ in 0..<3 { e.tick(decoInput(depth: 1.1)) }    // 고착 수심, 알람 게이트(1.0 m) 바로 위

        XCTAssertTrue(e.activeAlarms.contains { $0.type == .deco && $0.level == .critical },
                      "고착 수심에서 천장 critical 이 꺼졌다 — 이 테스트가 재는 상태가 아니다")
        XCTAssertTrue(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
                       "물속이라면 위반이 맞다")
        XCTAssertFalse(AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: true),
                       "물 밖 증거가 있는데 재하강 지시를 낸다")
        XCTAssertEqual(chip(e, outOfWater: true), .engineAlarm,
                       "물 밖에서 칩이 사라졌다 — 지시를 지우는 것이지 경고를 지우는 게 아니다(빨간 DECO 가 남아야 한다)")
        XCTAssertNotEqual(chip(e, outOfWater: true), .none,
                          "수면 감압 의무 상태에서 알람 시각이 통째로 사라졌다")
        XCTAssertEqual(chip(e, outOfWater: false), .ceilingViolation,
                       "물 밖 항이 물속 판정까지 먹었다")
    }

    // MARK: - 순위표 전 조합(2^7 = 128)을 독립 명세와 대조

    func testChipPriorityForEveryCombinationIncludingTheCeilingAxis() {
        for hold in [false, true] { for diving in [false, true] { for ceiling in [false, true] {
        for engine in [false, true] { for delay in [false, true] { for battery in [false, true] { for aux in [false, true] {
            let expected: AlarmCauseChipPolicy.Kind
            if hold { expected = .sensorLostHold }
            else if !diving { expected = .none }
            else if ceiling { expected = .ceilingViolation }
            else if engine { expected = .engineAlarm }
            else if delay { expected = .sensorDelay }
            else if battery { expected = .battery }
            else if aux { expected = .aux }
            else { expected = .none }
            XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: diving, sensorLostHoldActive: hold,
                                                       ceilingViolationActive: ceiling,
                                                       engineAlarmAtLeastWarning: engine,
                                                       sensorDelayActive: delay,
                                                       batteryWarningShown: battery, auxAlarmPresent: aux),
                           expected,
                           "hold=\(hold) diving=\(diving) ceiling=\(ceiling) engine=\(engine) delay=\(delay) battery=\(battery) aux=\(aux)")
        }}}}}}}
    }

    // MARK: - 코드 문자열과 칩 예산 — 워치 런타임 폰트 실측(em 근사 금지)

    /// 칩 프레임 102pt − 좌우 여백 10 − 아이콘 12 − HStack 간격 3 = 텍스트 77pt.
    ///   형제 테스트(testSensorChipCodesFitTheHeroChipWithTheirIcon)는 간격 3을 빼지 않은 80을 쓴다 —
    ///   여기서는 더 엄격한 쪽으로 잰다. 계기 텍스트는 축소도 잘림도 허용되지 않는다(오너 상시 규칙).
    func testCeilingCodeIsTheAgreedStringAndFitsTheChipWithItsIcon() {
        XCTAssertEqual(AlarmCauseChipPolicy.ceilingViolationCode, "CEILING ↓",
                       "오너가 정한 코드가 아니다")
        XCTAssertNotEqual(AlarmCauseChipPolicy.ceilingViolationCode, "DECO",
                          "천장 위반이 다시 일반 DECO 코드를 쓴다 — 두 상태가 같은 글자로 돌아갔다")
        XCTAssertLessThanOrEqual(AlarmCauseChipPolicy.ceilingViolationCode.count, 12,
                                 "13자 이상이면 V5AlarmCauseChip 이 아이콘을 뺀다(showIcon = code.count <= 12)")
        let font = UIFont.systemFont(ofSize: 9, weight: .heavy)
        let w = (AlarmCauseChipPolicy.ceilingViolationCode as NSString)
            .size(withAttributes: [.font: font, .kern: 0.2]).width
        XCTAssertLessThanOrEqual(w, 102 - 10 - 12 - 3,
                                 "\(w)pt — 히어로 칩에서 축소된다")
        XCTAssertEqual(AlarmCauseChipPolicy.ceilingViolationIcon, "arrow.down.to.line",
                       "위반 아이콘이 하강을 가리키지 않는다")
        XCTAssertNotEqual(AlarmCauseChipPolicy.ceilingViolationIcon, "arrow.up.to.line",
                          "감압 필요와 같은 상승 화살표다 — 정확히 원래 결함이다")
    }

    // MARK: - 뷰의 칩 케이스(순수 정책에서는 볼 수 없는 값이라 소스로 고정)

    /// v5CauseChipInfo 는 8,100줄짜리 SwiftUI 뷰 안의 private 계산 프로퍼티라 테스트가 인스턴스화할 수 없다.
    ///   그래서 **정확 일치**로 고정한다 — contains 로는 케이스 안에 가드를 끼워 넣는 뮤턴트가 살아남고,
    ///   그 뮤턴트는 (PPO₂ critical 이 먼저 뜬 상태에서) nil 을 돌려 다섯 페이지의 알람 시각을 통째로 지운다.
    ///   한계: 이건 텍스트 검사다. 이 함수 **밖에서** 일어나는 변경은 잡지 못한다.
    func testTheCeilingCaseDrawsTheChipUnconditionallyAndReadsTheSurfaceEvidence() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        let fn = try body(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {", in: src)

        let a = try XCTUnwrap(fn.range(of: "case .ceilingViolation:"), "원인 칩이 천장 위반 종류를 그리지 않는다")
        let b = try XCTUnwrap(fn.range(of: "case .engineAlarm:", range: a.upperBound..<fn.endIndex),
                              "천장 케이스 뒤에 엔진 알람 케이스가 없다 — 슬라이스 기준이 사라졌다")
        XCTAssertEqual(compact(String(fn[a.lowerBound..<b.lowerBound])),
                       "case .ceilingViolation: return (AlarmCauseChipPolicy.ceilingViolationIcon, AlarmCauseChipPolicy.ceilingViolationCode, DiveColors.v5AccentRed)",
                       "천장 케이스에 문장이 추가됐거나 색·아이콘·코드가 바뀌었다 — 이 케이스는 조건 없이 칩을 그려야 한다")

        XCTAssertTrue(compact(fn).contains("ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(alarmEngine.activeAlarms, outOfWaterEvidence: sensorManager.scubaSurfaceExitEvidence),"),
                      "천장 위반 배선이 활성 알람 + 물 밖 증거 단일 소스를 쓰지 않는다")
        XCTAssertFalse(compact(fn).contains("outOfWaterEvidence: false"),
                       "물 밖 항이 리터럴 false 로 고정됐다 — 수면에 올라온 다이버에게 재하강을 지시하게 된다")
    }

    /// 그 주석은 '칩이 있으면 빨간 DECO 배지를 숨긴다'의 안전 근거다.
    ///   칩 코드가 항상 "DECO"라는 전제가 깨졌으므로 근거 문장도 함께 바뀌어야 한다(CLAUDE.md 규약).
    func testTheChipAndBadgeExclusivityCommentNoLongerClaimsTheCodeIsAlwaysDeco() throws {
        let v2 = try source("watch Watch App/ScubaMainScreenV2.swift")
        XCTAssertFalse(v2.contains("감압 중 뜨는 칩의 코드가 곧 \"DECO\"이고"),
                       "낡은 근거 주석이 남아 있다 — 천장 위반 중 칩 코드는 \"CEILING ↓\"다")
        XCTAssertTrue(v2.contains("CEILING ↓"),
                      "배지 억제 근거 주석이 천장 위반 코드를 언급하지 않는다")
        XCTAssertTrue(v2.contains("물 밖 증거가 있으면 다시"),
                      "근거 주석이 수면 상태(재하강 지시 금지)를 설명하지 않는다")
        let md = try source("CLAUDE.md")
        XCTAssertFalse(md.contains("the chip's own code says `DECO` when deco is the cause"),
                       "CLAUDE.md 가 같은 낡은 주장을 반복한다 — 다음 독자는 문서를 믿는다")
        XCTAssertTrue(md.contains("scubaSurfaceExitEvidence") && md.contains("CEILING ↓"),
                      "CLAUDE.md 가 새 규칙(물 밖이면 DECO 로 되돌림)을 적지 않았다")
    }
}
