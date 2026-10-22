//
//  CnsAlarmTests.swift
//  watch Watch AppTests
//
//  v2.2 (lane B) — CNS% 산소 노출 알람(80 % 주의 · 100 % 치명)과 원인 칩 순위.
//
//  고정하는 것:
//   · 임계: 79.99 % 무음, 80 % **caution**(sustain 2 s), 100 % 치명(sustain 1 s — 최초 진입 즉시, 오너 결정 2026-09-27 §3).
//     다이브 phase가 아니면 평가하지 않는다. 80 %는 DiveCore의 보수적 사전 경고 임계다(독성 경계가 아니다).
//   · v2.2 cns 레인(오너 결정 §3): 100 %는 **다이브 끝까지 치명**이다 — 래치(cnsCriticalLatched)가 수면 게이트의 clearAll()을
//     견디고, 배너는 깜빡이지 않는 빨강이며, 칩은 전용 칸 cnsCritical('CNS 100%')이다. 햅틱은 최초 진입 즉시 + 5분마다
//     (매 샘플 아님), 같은 틱의 다른 햅틱에게는 한 틱 양보한다. 80 % 햅틱만 설정으로 끌 수 있다.
//   · 80 %가 caution인 이유(리뷰 블로커): 다이브 중 CNS는 줄지 않아 규칙이 수면까지 풀리지 않는다. warning이면 그 뒤
//     warning 이상을 보는 모든 표면 — 칩의 engineAlarm 칸(SENSOR DELAY·배터리·aux를 끝까지 가림), 수심 숫자 색,
//     안전정지 배너(hasUrgentAlarm) — 이 다이브 끝까지 CNS에 묶였다. 칩은 가장 낮은 칸 cnsCaution으로 간다.
//   · 햅틱: 80 %는 `.double`, 100 %는 `.criticalOnce`(.failure 3연타) — 둘 다 활성화 때 **한 번**, 손목에서 구분된다.
//     치명도 3초 반복(`.repeated`)이 아니다 — 반복이면 워터락 아래에서 끝까지 진동하고, 같은 틱 dedup에서 행동 가능한
//     경고의 첫 햅틱을 빼앗는다.
//   · 순위: 같은 레벨이면 CNS가 언제나 아래다 — PPO₂ 치명·천장 위반·급상승 치명·센서 상실 > CNS 치명 > 다른 원인의 경고 >
//     CNS caution. PPO₂·천장은 **활성화 순서와 무관하게** CNS 치명 위다.
//   · DiveCoreEngine은 ppO₂ 알람과 **같은 ppO₂**로 적산한다(출력 ppo2로 다시 계산한 증가량과 같다). 갭 하한만 같은 함수로 올린다.
//   · 문구 폭: 클래식 배너(10pt heavy rounded, 두 줄)와 칩 코드. 종료 확인창 알람 행은 Audit21W1이 같은 키로 잰다.
//
//  watchOS: @MainActor 엔진을 만드는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class CnsAlarmTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let url = repoRoot().appendingPathComponent("watch Watch App/\(locale).lproj/Localizable.strings")
        let strings = try String(contentsOf: url, encoding: .utf8)
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// 주석 줄을 버리고 공백을 한 칸으로 접는다(다른 계약 테스트와 같은 관용 — 주석이 인용한 코드에 속지 않게).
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

    /// 다이브 중 30 m, 다른 규칙은 조용한 입력. cns만 바꾼다.
    private func input(cns: Double, depth: Double = 30) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth; i.calcDepth = depth; i.bypassSnapDepth = depth
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 600; i.maxDepthReached = depth
        i.currentPPO2 = 1.2                 // PPO₂ 경고(1.40) 아래
        i.cnsPercent = cns
        return i
    }

    private func cnsAlarm(_ e: AlarmEngine, _ level: AlarmLevel) -> Bool {
        e.activeAlarms.contains { $0.type == .cns && $0.level == level }
    }

    // MARK: - 임계

    func testThresholdsAreEightyCautionAndHundredCritical() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<5 { e.tick(input(cns: 79.99)) }
        XCTAssertFalse(e.activeAlarms.contains { $0.type == .cns }, "80 % 미만에서 CNS 알람이 떴다")

        e.tick(input(cns: 80))
        XCTAssertFalse(cnsAlarm(e, .caution), "sustain 2 s — 첫 틱에는 아직이다")
        e.tick(input(cns: 80))
        XCTAssertTrue(cnsAlarm(e, .caution), "80 %에서 주의가 활성화되지 않았다")
        XCTAssertFalse(cnsAlarm(e, .warning), "80 %가 warning이면 다이브 끝까지 warning 표면(칩 칸·수심색·안전정지 배너)을 붙잡는다")
        XCTAssertFalse(cnsAlarm(e, .critical))
        XCTAssertEqual(e.bannerState.level, .caution)

        for _ in 0..<2 { e.tick(input(cns: 99.99)) }
        XCTAssertFalse(cnsAlarm(e, .critical), "100 % 미만에서 치명이 떴다")
        XCTAssertFalse(e.cnsCriticalLatched, "100 % 미만에서 래치가 섰다")
        e.tick(input(cns: 100))
        XCTAssertTrue(cnsAlarm(e, .critical), "100 %에서 치명이 **첫 틱에** 활성화되지 않았다 — 오너 결정은 '최초 진입 즉시'다")
        XCTAssertTrue(e.cnsCriticalLatched)
        XCTAssertEqual(e.topPriorityAlarm?.type, .cns)
        XCTAssertEqual(e.bannerState.level, .critical)
        XCTAssertEqual(e.bannerState.message, "alarm.cns_critical".localized)
        XCTAssertFalse(e.bannerState.isFlashing,
                       "CNS 100 %는 다이브 끝까지 남는다 — 끝까지 깜빡이면 화면을 계속 경보로 덮고 새 치명의 깜빡임이 구분되지 않는다")
    }

    func testNotEvaluatedOutsideTheDivePhaseOrAtTheSurface() async {
        let e = AlarmEngine(); e.reset()
        var surfacing = input(cns: 150); surfacing.phase = .surfacing
        for _ in 0..<4 { e.tick(surfacing) }
        XCTAssertTrue(e.activeAlarms.isEmpty, "surfacing에서 CNS 알람이 평가됐다")
        for _ in 0..<4 { e.tick(input(cns: 150, depth: 0.5)) }
        XCTAssertTrue(e.activeAlarms.isEmpty, "수면(1 m 미만)에서 CNS 알람이 평가됐다")
    }

    // MARK: - 햅틱: 80 %는 한 번, 100 %는 진입 즉시 + 5분마다(3초 반복 아님)

    func testHapticsAreOnceEachAndTheTwoThresholdsFeelDifferent() async {
        let e = AlarmEngine(); e.reset()
        var events: [HapticEvent] = []
        for _ in 0..<5 { e.tick(input(cns: 85)); events += e.hapticQueue.filter { $0.alarmType == .cns } }
        XCTAssertEqual(events.count, 1, "80 % 활성화 햅틱은 한 번이어야 한다: \(events)")
        XCTAssertEqual(events.first?.pattern, .double)
        XCTAssertEqual(events.first?.level, .caution)

        events.removeAll()
        for _ in 0..<30 { e.tick(input(cns: 120)); events += e.hapticQueue.filter { $0.alarmType == .cns } }
        XCTAssertEqual(events.count, 1, "치명은 진입 즉시 한 번, 다음은 5분 뒤 — 3초 반복이면 워터락 아래에서 수면까지 진동한다: \(events)")
        XCTAssertEqual(events.first?.pattern, .criticalOnce,
                       "100 %가 80 %와 같은 .double이면 손목에서 NOAA 한계 도달과 앞선 주의가 구분되지 않는다")
        XCTAssertNotEqual(events.first?.pattern, .repeated)
        XCTAssertEqual(events.first?.level, .critical)
        XCTAssertTrue(cnsAlarm(e, .critical), "알람 자체(칩·깜빡이는 수심)는 남아 있어야 한다")
    }

    /// `.criticalOnce`는 재생에서 치명 버스트(.failure 3연타)와 같고, 3초 반복 블록에는 들어가지 않는다.
    func testCriticalOncePlaysTheCriticalBurstAndIsNotRepeated() throws {
        let view = try source("watch Watch App/DiveMainView.swift")
        let playback = try XCTUnwrap(view.range(of: "case .repeated, .criticalOnce:"),
                                     "`.criticalOnce`가 치명 버스트와 같은 분기에서 재생되지 않는다")
        XCTAssertTrue(view[playback.upperBound...].prefix(900).contains("playHaptic(.failure)"))
        let engine = try source("watch Watch App/AlarmEngine.swift")
        XCTAssertTrue(engine.contains("if tracker.isActive && rule.level == .critical && rule.hapticPattern == .repeated {"),
                      "3초 반복 블록의 게이트가 바뀌었다 — `.criticalOnce`가 반복되지 않는지 다시 확인하라")
    }

    // MARK: - 순위

    func testPpo2CriticalOutranksCnsCriticalEvenWhenCnsActivatedFirst() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<3 { e.tick(input(cns: 110)) }
        XCTAssertTrue(cnsAlarm(e, .critical), "CNS 치명이 먼저 활성화되지 않았다 — 시나리오 불성립")
        var both = input(cns: 110); both.currentPPO2 = 1.70
        for _ in 0..<3 { e.tick(both) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical })
        XCTAssertEqual(e.topPriorityAlarm?.type, .ppo2,
                       "먼저 뜬 CNS 치명이 PPO₂ 치명을 가렸다 — 가장 급성인 산소 독성 원인이 칩에서 사라진다")
    }

    func testCeilingViolationChipOutranksCnsCritical() async {
        let e = AlarmEngine(); e.reset()
        var i = input(cns: 110, depth: 12)
        i.decoRequired = true; i.ceiling = 9.0; i.maxDepthReached = 36
        for _ in 0..<4 { e.tick(i) }
        i.depth = 7.5; i.calcDepth = 7.5; i.bypassSnapDepth = 7.5
        for _ in 0..<3 { e.tick(i) }
        XCTAssertTrue(cnsAlarm(e, .critical))
        let kind = AlarmCauseChipPolicy.choose(
            isDiving: true, sensorLostHoldActive: false,
            ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
            engineAlarmAtLeastWarning: e.bannerState.level >= .warning,
            sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
            batteryWarningShown: false, auxAlarmPresent: false,
            cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms))
        XCTAssertEqual(kind, .ceilingViolation, "CNS 치명이 '천장 위 — 내려가라'를 가렸다")
    }

    func testSameLevelCausesAlwaysOutrankCns() async {
        // 급상승 치명 > CNS 치명
        let a = AlarmEngine(); a.reset()
        var ascent = input(cns: 110); ascent.ascentRate = -20
        for _ in 0..<4 { a.tick(ascent) }
        XCTAssertEqual(a.topPriorityAlarm?.type, .ascentRate, "CNS 치명이 급상승 치명을 가렸다")

        // 센서 상실 치명 > CNS 치명
        let s = AlarmEngine(); s.reset()
        var lost = input(cns: 110); lost.sensorStatus = .unavailable
        for _ in 0..<7 { s.tick(lost) }
        XCTAssertEqual(s.topPriorityAlarm?.type, .sensor, "CNS 치명이 SENSOR LOST를 가렸다")

        // 급상승 경고 > CNS caution
        let w = AlarmEngine(); w.reset()
        var ascentWarn = input(cns: 85); ascentWarn.ascentRate = -13
        for _ in 0..<5 { w.tick(ascentWarn) }
        XCTAssertTrue(cnsAlarm(w, .caution))
        XCTAssertEqual(w.topPriorityAlarm?.type, .ascentRate, "CNS 80 %가 급상승 경고를 가렸다")

        // NDL 경고(우선순위 1 — 가장 낮은 행동 원인) > CNS caution
        let n = AlarmEngine(); n.reset()
        var ndl = input(cns: 85); ndl.ndl = 3
        for _ in 0..<4 { n.tick(ndl) }
        XCTAssertTrue(n.activeAlarms.contains { $0.type == .ndl && $0.level == .warning })
        XCTAssertEqual(n.topPriorityAlarm?.type, .ndl, "CNS 80 %가 NDL 경고를 가렸다")
    }

    /// 레벨 우선은 엔진 전체 규칙이다 — CNS 치명은 다른 원인의 **경고**보다 위다(의도, 문서화).
    func testCnsCriticalOutranksAnotherCausesWarning() async {
        let e = AlarmEngine(); e.reset()
        var i = input(cns: 110); i.ascentRate = -13
        for _ in 0..<5 { e.tick(i) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .ascentRate && $0.level == .warning })
        XCTAssertEqual(e.topPriorityAlarm?.type, .cns)
        XCTAssertEqual(e.topPriorityAlarm?.level, .critical)
    }

    // MARK: - 80 %는 다이브 끝까지 warning 표면을 붙잡지 않는다 (리뷰 블로커)

    /// 칩 판정을 운영 호출부(DiveMainView.v5CauseChipInfo)와 같은 식으로 — 엔진의 활성 알람에서 전부 파생한다.
    private func chipKind(_ e: AlarmEngine, isDiving: Bool = true, battery: Bool = false, aux: Bool = false,
                          latched: Bool = false) -> AlarmCauseChipPolicy.Kind {
        AlarmCauseChipPolicy.choose(
            isDiving: isDiving, sensorLostHoldActive: false,
            ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
            engineAlarmAtLeastWarning: e.bannerState.level >= .warning
                && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
            sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
            batteryWarningShown: battery, auxAlarmPresent: aux,
            cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(e.activeAlarms),
            cnsCriticalLatched: latched)
    }

    /// 세 번째 나이트록스 다이브를 잔류 82 %로 시작한 장면 — 80 %가 걸린 뒤에도 다른 원인이 칩을 얻고, 수심색·배너는 caution이다.
    func testCnsCautionYieldsTheChipToSensorDelayBatteryAndAux() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<4 { e.tick(input(cns: 82)) }
        XCTAssertTrue(cnsAlarm(e, .caution))
        XCTAssertLessThan(e.bannerState.level, .warning,
                          "배너가 warning이면 수심 숫자(alarmLevelRaw)가 다이브 끝까지 주황이고 클래식 배너가 끝까지 남는다")
        XCTAssertEqual(chipKind(e), .cnsCaution, "다른 원인이 없으면 CNS 80 %가 칩을 가진다(햅틱에 시각이 있다)")
        XCTAssertEqual(chipKind(e, isDiving: false), .none, "칩은 다이브 중에만")

        XCTAssertEqual(chipKind(e, battery: true), .battery, "CNS 80 %가 배터리 칩(치명 ≤ 5 % 포함)을 가렸다")
        XCTAssertEqual(chipKind(e, aux: true), .aux, "CNS 80 %가 aux 칩(목표 수심·저수온·수심 한계·DECO VIOLATION)을 가렸다")

        var stale = input(cns: 82); stale.sensorStatus = .stale
        for _ in 0..<4 { e.tick(stale) }
        XCTAssertTrue(AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms), "SENSOR DELAY 규칙이 활성되지 않았다 — 시나리오 불성립")
        XCTAssertTrue(cnsAlarm(e, .caution))
        XCTAssertEqual(chipKind(e), .sensorDelay, "CNS 80 %가 SENSOR DELAY(유일한 시각)를 가렸다 — 2.0.1의 '시각 없는 caution 햅틱'")

        // 뒤에 온 행동 가능한 경고는 여전히 레벨로 위 — 칩과 수심색이 바뀐다.
        var ndl = input(cns: 82); ndl.ndl = 3
        for _ in 0..<4 { e.tick(ndl) }
        XCTAssertEqual(e.bannerState.level, .warning, "뒤에 온 NDL 경고가 수심색을 바꾸지 못한다")
        XCTAssertEqual(e.topPriorityAlarm?.type, .ndl)
        XCTAssertEqual(chipKind(e), .engineAlarm)
    }

    /// v2.2 cns 레인 — **의도적으로 바꾼 고정값**(종전 `testCnsCriticalStillTakesTheEngineSlot`): CNS 치명(100 %)은 engineAlarm 칸이
    ///   아니라 전용 칸 cnsCritical('CNS 100%')이다. 종전에는 칸이 'CNS'라고만 말했고, 안전정지 배너가 배너를 가져간 동안과
    ///   수면 게이트에서는 칩이 통째로 사라졌다(오너 결정 §3: 잠깐 떴다 사라지는 경고 금지). 치명이라 모든 caution 칸 위다.
    func testCnsCriticalTakesItsOwnChipSlotAboveEveryCaution() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<4 { e.tick(input(cns: 105)) }
        XCTAssertTrue(cnsAlarm(e, .critical))
        XCTAssertEqual(e.topPriorityAlarm?.level, .critical)
        XCTAssertFalse(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
                       "CNS 치명이 engineAlarm 칸으로 가면 코드가 'CNS'가 되고 안전정지 배너 동안 칩이 사라진다")
        XCTAssertEqual(chipKind(e, battery: true, aux: true, latched: e.cnsCriticalLatched), .cnsCritical)
        var stale = input(cns: 105); stale.sensorStatus = .stale
        for _ in 0..<4 { e.tick(stale) }
        XCTAssertTrue(AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms))
        XCTAssertEqual(chipKind(e, latched: e.cnsCriticalLatched), .cnsCritical, "caution(SENSOR DELAY)이 치명을 이겼다")
    }

    /// updateBanner의 hasUrgentAlarm(warning 이상)은 안전정지 배너를 누른다. 80 %가 warning이던 때에는 그 뒤 다이브 내내
    ///   안전정지 배너(클래식에서 정지 일시중지 때 유일한 지시 'RETURN TO 5M')가 CNS 문장으로 바뀌었다.
    ///   일시중지 배너(warning)가 떠 있는 동안에도 CNS caution은 engineAlarm 칸을 열지 않는다(칩은 맨 아래 칸).
    func testCnsCautionDoesNotSuppressTheSafetyStopBanner() async {
        let e = AlarmEngine(); e.reset()
        for _ in 0..<4 { e.tick(input(cns: 85, depth: 18)) }
        XCTAssertTrue(cnsAlarm(e, .caution))
        for _ in 0..<4 { e.tick(input(cns: 85, depth: 5)) }
        guard case .counting = e.safetyStop.phase else {
            return XCTFail("안전정지 카운트다운이 시작되지 않았다 — 시나리오 불성립: \(e.safetyStop.phase)")
        }
        XCTAssertNotEqual(e.bannerState.message, "alarm.cns_warning".localized, "CNS 80 %가 안전정지 배너를 눌렀다")

        for _ in 0..<4 { e.tick(input(cns: 85, depth: 7)) }
        guard case .paused = e.safetyStop.phase else {
            return XCTFail("안전정지가 일시중지되지 않았다 — 시나리오 불성립: \(e.safetyStop.phase)")
        }
        XCTAssertEqual(e.bannerState.level, .warning, "일시중지 배너(RETURN TO …)가 떠야 한다")
        XCTAssertNotEqual(e.bannerState.message, "alarm.cns_warning".localized, "CNS 80 %가 'RETURN TO 5M'을 눌렀다")
        XCTAssertEqual(e.topPriorityAlarm?.type, .cns)
        XCTAssertFalse(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(e.topPriorityAlarm),
                       "일시중지 warning 배너와 짝지어 CNS caution이 engineAlarm 칸을 열면 SENSOR DELAY·배터리·aux를 누른다")
        XCTAssertEqual(chipKind(e, battery: true), .battery)
        XCTAssertEqual(chipKind(e), .cnsCaution)
    }

    /// 전 조합: CNS caution은 다른 원인이 아무도 칩을 원하지 않을 때(.none)만 칩을 얻고, 그 밖의 결과는 한 칸도 바꾸지 않는다.
    func testCnsCautionIsTheLowestChipSlotInEveryCombination() {
        for bits in 0..<(1 << 7) {
            let b = (0..<7).map { bits & (1 << $0) != 0 }
            let without = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6])
            let with = AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: true)
            let expected: AlarmCauseChipPolicy.Kind = (without == .none && b[0]) ? .cnsCaution : without
            XCTAssertEqual(with, expected, "조합 \(b)")
            XCTAssertEqual(AlarmCauseChipPolicy.choose(
                isDiving: b[0], sensorLostHoldActive: b[1], ceilingViolationActive: b[2], engineAlarmAtLeastWarning: b[3],
                sensorDelayActive: b[4], batteryWarningShown: b[5], auxAlarmPresent: b[6], cnsCautionActive: false), without,
                           "기본값 false와 명시 false가 다르다")
        }
    }

    /// v2.2 cns 레인 — **의도적으로 바꾼 고정값**: CNS 치명도 engineAlarm 칸 자격이 없다(전용 칸 cnsCritical로 간다).
    func testEngineSlotQualificationExcludesEveryCnsLevel() {
        func alarm(_ type: AlarmType, _ level: AlarmLevel) -> ActiveAlarm {
            ActiveAlarm(id: "\(type.rawValue)_\(level.rawValue)", type: type, level: level, message: "", activatedAt: Date())
        }
        XCTAssertFalse(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(nil))
        XCTAssertFalse(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(alarm(.cns, .caution)))
        XCTAssertFalse(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(alarm(.cns, .critical)))
        for type in AlarmType.allCases where type != .cns {
            for level in [AlarmLevel.caution, .warning, .critical] {
                XCTAssertTrue(AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(alarm(type, level)),
                              "\(type) \(level): CNS 밖의 칸 판정이 바뀌었다(종전 `v5TopAlarm != nil`과 같아야 한다)")
            }
        }
        XCTAssertTrue(AlarmCauseChipPolicy.cnsCautionActive([alarm(.cns, .caution)]))
        XCTAssertFalse(AlarmCauseChipPolicy.cnsCautionActive([alarm(.cns, .critical), alarm(.sensor, .caution)]))
    }

    /// 운영 호출부가 두 입력을 실제로 넘기고, 두 레이아웃이 CNS caution 칩을 그린다.
    func testTheChipCallSitePassesCnsAndBothLayoutsDrawIt() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {"))
        let b = try XCTUnwrap(s.range(of: "private func v5AlarmCauseDisplay(", range: a.upperBound..<s.endIndex))
        let chip = String(s[a.upperBound..<b.lowerBound])
        XCTAssertTrue(chip.contains("engineAlarmAtLeastWarning: alarmBanner.level >= .warning && AlarmCauseChipPolicy.topAlarmQualifiesForEngineSlot(v5TopAlarm),"),
                      "CNS caution이 안전정지 일시중지 배너와 짝지어 engineAlarm 칸을 연다")
        XCTAssertTrue(chip.contains("cnsCautionActive: AlarmCauseChipPolicy.cnsCautionActive(alarmEngine.activeAlarms),"),
                      "운영 호출부가 CNS caution을 넘기지 않는다 — 80 % 햅틱에 시각이 없다")
        XCTAssertTrue(chip.contains("kind != .sensorLostHold, kind != .sensorDelay, kind != .cnsCaution, kind != .actionableWarning, !(kind == .cnsCritical && !AlarmCauseChipPolicy.classicBannerCarriesCnsCritical(bannerLevel: alarmBanner.level, topAlarm: v5TopAlarm)) { return nil }"),
                      "클래식이 CNS caution 칩을 거르거나, CNS 100 %를 배너가 싣지 않는 동안(안전정지·수면)에도 칩을 거른다")
        XCTAssertTrue(chip.contains("case .cnsCaution: return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCode, DiveColors.v5AccentOrange)"))
        // v2.2 cns 레인: CNS 100 %는 엔진 래치에서 — 활성 알람이 아니라(수면 게이트가 규칙 평가를 건너뛰는 동안에도 남는다).
        // v2.2 (cns 레인 리뷰) — **의도적으로 바꾼 고정값**: 래치 뒤에 두 입력(batteryCriticalShown·auxAlarmIsDanger)이 붙어 닫는 괄호가
        //   쉼표가 됐다. 두 입력의 배선은 CnsCriticalPersistenceTests가 고정한다.
        XCTAssertTrue(chip.contains("cnsCriticalLatched: alarmEngine.cnsCriticalLatched,"),
                      "운영 호출부가 CNS 100 % 래치를 넘기지 않는다 — 칩이 수면·안전정지 동안 사라진다")
        XCTAssertTrue(chip.contains("case .cnsCritical: return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCriticalCode, DiveColors.v5AccentRed)"),
                      "CNS 100 % 칩이 고정 빨강 'CNS 100%'가 아니다")
    }

    // MARK: - DiveCoreEngine: 알람과 같은 ppO₂

    private func coreInput(depth: Double, o2: Int = 32, exposure: OxygenExposureState?,
                           seconds: Double, floor: Double = 0) -> CoreEngineInput {
        CoreEngineInput(depth: depth, calcDepth: depth, elapsedSeconds: 1, bypassSnapDepth: depth,
                        isDiving: true, maxDepth: depth, diveSeconds: 600,
                        tissuesPN2: Array(repeating: 0.7405, count: 16), gfLow: 0.4, gfHigh: 0.85,
                        tankO2Percent: o2, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6, sensorStatus: .normal,
                        predictedNDL3min: 99, displayedNDL: 99, decoRequired: false, ceiling: 0, phase: .diving,
                        ndlEarlyWarningMinutes: 10,
                        oxygenExposure: exposure, oxygenExposureSeconds: seconds, oxygenExposureFloorDepth: floor)
    }

    func testCoreEngineIntegratesWithTheAlarmsOwnPpO2() async {
        let core = DiveCoreEngine(); core.reset()
        let start = OxygenExposureState(startCNSPercent: 10)
        let out = core.tick(input: coreInput(depth: 30, exposure: start, seconds: 60))
        XCTAssertEqual(out.ppo2, 1.28, accuracy: 1e-12, "EAN32 · 30 m")
        let exposure = try? XCTUnwrap(out.oxygenExposure)
        XCTAssertEqual(exposure?.cnsPercent ?? 0, 10 + OxygenToxicity.cnsIncrement(ppO2: out.ppo2, seconds: 60), accuracy: 1e-12,
                       "적산 ppO₂가 알람 ppO₂(출력 ppo2)와 다르다 — 두 번째 ppO₂ 산식이 생겼다")
        XCTAssertEqual(exposure?.otu ?? 0, OxygenToxicity.otuIncrement(ppO2: out.ppo2, seconds: 60), accuracy: 1e-12)
        XCTAssertEqual(exposure?.startCNSPercent, 10)
    }

    func testGapTickUsesTheConservativeFloorDepthThroughTheSameFunction() async {
        let core = DiveCoreEngine(); core.reset()
        let start = OxygenExposureState(startCNSPercent: 0)
        let out = core.tick(input: coreInput(depth: 10, exposure: start, seconds: 300, floor: 30))
        XCTAssertEqual(out.ppo2, 0.64, accuracy: 1e-12, "알람 ppO₂는 현재 수심 그대로")
        let floorPPO2 = DecoEngine.computePPO2(depth: 30, fO2: DiveCoreEngine.alarmFO2(tankO2Percent: 32))
        XCTAssertEqual(out.oxygenExposure?.cnsPercent ?? 0, OxygenToxicity.cnsIncrement(ppO2: floorPPO2, seconds: 300),
                       accuracy: 1e-12, "갭 구간을 재개 수심의 ppO₂로 과소 적산했다")

        // 하한이 현재보다 얕으면 알람 ppO₂가 이긴다(하한은 올리기만 한다).
        let core2 = DiveCoreEngine(); core2.reset()
        let out2 = core2.tick(input: coreInput(depth: 30, exposure: start, seconds: 60, floor: 5))
        XCTAssertEqual(out2.oxygenExposure?.cnsPercent ?? 0, OxygenToxicity.cnsIncrement(ppO2: out2.ppo2, seconds: 60),
                       accuracy: 1e-12)
    }

    func testCoreEngineRaisesTheCnsAlarmFromTheIntegratedValueAndSkipsWhenUntracked() async {
        let core = DiveCoreEngine(); core.reset()
        var state: OxygenExposureState? = OxygenExposureState(startCNSPercent: 79.95)
        for _ in 0..<3 {
            let out = core.tick(input: coreInput(depth: 30, exposure: state, seconds: 60))
            state = out.oxygenExposure
        }
        XCTAssertGreaterThanOrEqual(state?.cnsPercent ?? 0, 80)
        XCTAssertTrue(core.alarmEngine.activeAlarms.contains { $0.type == .cns && $0.level == .caution },
                      "코어 엔진이 적산한 CNS가 알람 입력으로 가지 않았다")

        let untracked = DiveCoreEngine(); untracked.reset()
        for _ in 0..<3 {
            let out = untracked.tick(input: coreInput(depth: 40, exposure: nil, seconds: 3600))
            XCTAssertNil(out.oxygenExposure, "추적하지 않는 다이브에 값을 지어냈다")
        }
        XCTAssertFalse(untracked.alarmEngine.activeAlarms.contains { $0.type == .cns })
    }

    func testAlarmFO2IsTheSameClampTheAlarmUses() {
        XCTAssertEqual(DiveCoreEngine.alarmFO2(tankO2Percent: 32), 0.32, accuracy: 1e-12)
        XCTAssertEqual(DiveCoreEngine.alarmFO2(tankO2Percent: 10), 0.21, accuracy: 1e-12)
        XCTAssertEqual(DiveCoreEngine.alarmFO2(tankO2Percent: 99), 0.40, accuracy: 1e-12)
    }

    // MARK: - 칩 코드 · 문구 폭

    func testChipCodeIconAndFit() {
        XCTAssertEqual(AlarmCauseChipPolicy.cnsCode, "CNS")
        XCTAssertEqual(AlarmCauseChipPolicy.cnsCriticalCode, "CNS 100%", "오너 결정 §3의 1차 문구")
        for code in [AlarmCauseChipPolicy.cnsCode, AlarmCauseChipPolicy.cnsCriticalCode] {
            XCTAssertLessThanOrEqual(code.count, 12, "\(code): 13자 이상이면 칩이 아이콘을 뺀다")
            XCTAssertFalse(code.uppercased().contains("ASCEND"), "\(code): 감압 의무 중 정지를 무시하라는 뜻으로 읽힌다")
            // 워치 런타임 UIFont로 잰다(em 근사 금지) — V5AlarmCauseChip: 9pt heavy, kern 0.2.
            let w = (code as NSString)
                .size(withAttributes: [.font: UIFont.systemFont(ofSize: 9, weight: .heavy), .kern: 0.2]).width
            XCTAssertLessThanOrEqual(w, 102 - 10 - 12 - 3, "\(code) \(w)pt: 히어로 칩 텍스트 예산(아이콘 포함) — 축소·말줄임 없이")
        }
        let w = (AlarmCauseChipPolicy.cnsCode as NSString)
            .size(withAttributes: [.font: UIFont.systemFont(ofSize: 9, weight: .heavy), .kern: 0.2]).width
        XCTAssertLessThanOrEqual(w, 102 - 10 - 12 - 3, "히어로 칩 텍스트 예산")
        XCTAssertNotNil(UIImage(systemName: AlarmCauseChipPolicy.cnsIcon), "칩 아이콘이 이 OS에 없다")
        XCTAssertNotEqual(AlarmCauseChipPolicy.cnsIcon, "lungs.fill", "PPO₂ 칩과 같은 아이콘이면 두 원인이 구분되지 않는다")
    }

    /// 클래식 상단 배너: 10pt heavy rounded, 두 줄. 행 폭 = 205 − 바깥 여백 12 − 안쪽 여백 16 − 아이콘 ≈11 − 간격 4 − 인지 체크 12.
    ///   축소(0.8) 없이 두 줄에 들어가야 한다 — 축소 여유는 다른 알람 문구 몫으로 남긴다.
    func testClassicBannerMessagesFitTwoLinesWithoutShrinking() throws {
        let base = UIFont.systemFont(ofSize: 10, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 10) } ?? base
        let row: CGFloat = 205 - 12 - 16 - 11 - 4 - 12
        func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        for loc in locales {
            // v2.2 cns 레인: PPO₂ 치명 문구도 2차 문구('REDUCE PPO₂ WHEN SAFE')가 붙어 길어졌다 — 같은 기준으로 잰다.
            for key in ["alarm.cns_warning", "alarm.cns_critical", "alarm.ppo2_danger"] {
                let text = try value(key, loc)
                let tokens: [String] = cjk.contains(loc) ? text.map(String.init) : text.split(separator: " ").map(String.init)
                let joiner = cjk.contains(loc) ? "" : " "
                var lines = 1, current = ""
                for t in tokens {
                    XCTAssertLessThanOrEqual(width(t), row, "\(loc) \(key): 한 단어가 배너보다 넓다")
                    let candidate = current.isEmpty ? t : current + joiner + t
                    if width(candidate) <= row { current = candidate } else { lines += 1; current = t }
                }
                XCTAssertLessThanOrEqual(lines, 2, "\(loc) \(key) '\(text)': \(lines)줄 — 잘린다")
            }
        }
    }

    func testAlarmMessagesAreTranslatedEverywhere() throws {
        let keys = ["alarm.cns_warning", "alarm.cns_critical", "a11y.cns_exposure", "a11y.otu_24h"]
        let english = try keys.map { try value($0, "en") }
        for loc in locales where loc != "en" {
            for (i, key) in keys.enumerated() {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc) \(key) 비어 있다")
                // v2.2 cns 레인 — **의도적으로 바꾼 고정값**: 1차 문구 'CNS 80%'·'CNS 100%'(오너 결정 §3)에는 글자 %가 있다.
                //   이 문장들은 String(format:)을 거치지 않는다(AlarmDepthText.resolve는 .depthLimit만 포맷한다) — 형식 지정자만 금지한다.
                XCTAssertFalse(v.contains("%@") || v.contains("%d") || v.contains("%1$"), "\(loc) \(key): 형식 지정자가 없는 키다")
                XCTAssertNotEqual(v, english[i], "\(loc) \(key): 영어 그대로다")
            }
        }
    }
}
