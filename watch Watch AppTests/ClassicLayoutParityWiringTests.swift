//
//  ClassicLayoutParityWiringTests.swift
//  watch Watch AppTests
//
//  v2.0.2 (2026-09) — 클래식(레거시) 레이아웃 배선.
//
//  값 테스트(ClassicLayoutParityTests)는 접근자가 옳은 문자열을 돌려주는지 보고, 여기서는 **뷰가 그 접근자를
//  실제로 쓰는지**, 원인 칩이 한 판정에서 나와 클래식에 도달하는지, 그리고 정지 카드가 이 상태에서 애초에
//  도달 불가인 **이유**가 유지되는지를 고정한다. 148의 실패 모양이 정확히 '값은 맞는데 그 자리를 뷰가 안 쓴다'였다.
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async 여야 한다(CLAUDE.md). test… 메서드는 매개변수를 갖지 않고,
//  #filePath 는 private 헬퍼에만 둔다.
//

import UIKit
import XCTest
@testable import watch_Watch_App

@MainActor
final class ClassicLayoutParityWiringTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func count(_ needle: String, in hay: String) -> Int { hay.components(separatedBy: needle).count - 1 }

    /// `from` 표식 직후부터 `to` 표식 직전까지.
    private func slice(_ src: String, from: String, to: String) throws -> Substring {
        let a = try XCTUnwrap(src.range(of: from), "\(from) 를 찾지 못했다")
        let rest = src[a.upperBound...]
        let b = try XCTUnwrap(rest.range(of: to), "\(to) 를 찾지 못했다")
        return rest[..<b.lowerBound]
    }
    private func compact(_ s: Substring) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func v2() throws -> String { try source("watch Watch App/ScubaMainScreenV2.swift") }
    private func mv() throws -> String { try source("watch Watch App/DiveMainView.swift") }
    private func chipBody() throws -> Substring {
        try slice(try mv(),
                  from: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {",
                  to: "\n    private func v5AlarmCauseDisplay(")
    }

    // MARK: - 클래식 계기 카드: 판독은 접근자로, 경고 표식은 그대로

    func testClassicCardPrintsNoDepthDerivedValueDirectly() throws {
        let card = try slice(try v2(), from: "private var ascentRateCard: some View {", to: "\n    // MARK: - Page 0")
        XCTAssertTrue(card.contains("Text(classicAscentValueText)"), "상승속도 판독부가 접근자를 쓰지 않는다")
        XCTAssertTrue(card.contains("if let sym = classicAscentSymbol {"), "방향 화살표가 술어를 지나친다")
        XCTAssertTrue(card.contains("Text(classicNdlText)"), "NDL 판독부가 접근자를 쓰지 않는다")
        XCTAssertTrue(card.contains(".accessibilityValue(classicNdlA11yValue)"), "NDL VoiceOver가 접근자를 쓰지 않는다")
        XCTAssertTrue(card.contains("\\(classicAscentValueText) \\(unitSettings.depthUnit.symbol)/min"),
                      "상승속도 VoiceOver가 화면과 다른 값을 읽는다")
        XCTAssertFalse(card.contains("Text(shownNdl >= 99"),
                       "카드가 NDL 판독 문자열을 직접 만든다 — 무효 상태를 지나친다")
        XCTAssertFalse(card.contains("UnitConversion.decimal(abs(ascentInDisplayUnit("),
                       "카드가 상승속도를 직접 포맷한다 — 무효 상태를 지나친다")
        XCTAssertFalse(card.contains("ascentRateDisplay < 0 ?"), "방향 화살표가 원값을 직접 읽는다")
        XCTAssertFalse(card.contains("a11y.unlimited"), "화면은 '--'인데 VoiceOver가 '무제한'을 읽는다")

        // ── 경고 표식은 **남아 있어야 한다**. 이 공백 작업의 가장 싼 탈출구가 색맹 대비 NDL 배지를
        //    지우는 것이었다(판독을 지우는 부정 단언 하나에 배지까지 걸려 있었다). 감압 의무는 수심
        //    센서가 죽어도 사실이고, 이 배지는 평상시 NDL ≤ 5분에도 뜨는 독립 신호다.
        // 3차 점검(158) 의도적 변경: 수심 상실 래치(decoReadingsInvalid)에서만 배지·상태색·깜빡임이 빠진다 — hold·복구 대기는 종전 그대로다.
        XCTAssertTrue(card.contains("if shownNdl <= 5 && shownNdl < 99 && !decoReadingsInvalid {"),
                      "색맹 대비 NDL 경고 배지의 조건이 사라졌다 — 경고를 지우는 방향이다")
        XCTAssertTrue(card.contains("Text(shownNdl <= 1 ? \"label.ndl_critical\".localized : \"label.ndl_warning\".localized)"),
                      "label.ndl_critical / label.ndl_warning 배지가 사라졌다")
        XCTAssertTrue(card.contains("DiveColors.ndlColor(for: shownNdl)"),
                      "NDL 상태색이 사라졌다 — V5도 가려진 NDL에 상태색과 경고 삼각형을 유지한다")
        XCTAssertTrue(card.contains(".foregroundColor(classicNdlColor)"), "NDL 값 색이 classicNdlColor(수심 상실 래치의 중립 회색)를 거치지 않는다")
        XCTAssertTrue(card.contains(".opacity(ndlBlinking && !decoReadingsInvalid ? 0.6 : 1.0)"), "NDL 깜빡임이 사라졌다")
    }

    // MARK: - 술어는 하나

    func testEveryClassicAccessorConsultsTheOnePredicate() throws {
        let src = try v2()
        for decl in ["var classicAscentValueText: String {", "var classicAscentSymbol: String? {",
                     "var classicNdlText: String {"] {
            let body = try slice(src, from: decl, to: "\n    }")
            // 3차 점검(158): 상승속도는 '속도를 모름'(ascentReadoutUnavailable), NDL은 수심 상실 래치(ndlTtsTextUnavailable)까지 한 술어로 묶는다.
            //   두 술어 모두 depthDerivedValuesUnavailable를 포함한다(아래에서 고정).
            let predicate = decl.contains("Ndl") ? "if ndlTtsTextUnavailable {" : "if ascentReadoutUnavailable {"
            XCTAssertTrue(body.contains(predicate), "\(decl) 가 무효 상태를 보지 않는다")
        }
        XCTAssertTrue(src.contains("var ndlTtsTextUnavailable: Bool { depthDerivedValuesUnavailable || decoReadingsInvalid }"))
        XCTAssertTrue(src.contains("var ascentReadoutUnavailable: Bool { depthDerivedValuesUnavailable || ascentRateUnknown }"))
        XCTAssertTrue(src.contains("        ndlTtsTextUnavailable ? Text(classicNdlText) : v5NdlA11yValue\n"),
                      "VoiceOver NDL이 무효 상태에서도 v5NdlA11yValue로 새 나간다 — 화면은 '--', 음성은 '무제한'")
        XCTAssertTrue(src.contains("        (depthDerivedValuesUnavailable || depthSignalRaw > 0) ? v5DepthAlarmColor : displayConfig.depthColor\n"),
                      "클래식 수심 색이 V5와 같은 입력(alarmLevelRaw)에서 나오지 않는다")
        let classicAscent = try slice(src, from: "private func classicAscentColor(normal: Color) -> Color {", to: "\n    }")
        XCTAssertTrue(classicAscent.contains("if ascentReadoutUnavailable { return normal }"),
                      "'--'에 상승 경고색이 남는다 — 울리지 않는 알람으로 읽힌다")
        XCTAssertTrue(classicAscent.contains("guard ascentRateDisplay < -0.3 else { return normal }"),
                      "상승 한정 판정(v2.0.1)이 사라졌다")
        let v5Ascent = try slice(src, from: "private func v5AscentReadoutColor(normal: Color = .white) -> Color {", to: "\n    }")
        XCTAssertTrue(v5Ascent.contains("if ascentReadoutUnavailable { return normal }"),
                      "V5만 '--'에 상승 경고색을 칠한다 — 두 레이아웃이 같은 술어를 써야 한다")
        let chev = try slice(src, from: "var v5AscentChevronCount: Int {", to: "\n    }")
        XCTAssertTrue(chev.contains("if ascentReadoutUnavailable { return 0 }"),
                      "셰브런 기둥이 멈춘 상승속도로 계속 켜진다")
        // 술어는 하나다 — 화면이 컨트롤러 플래그를 직접 읽으면 두 번째 진실이 생긴다.
        XCTAssertEqual(count("sensorLostHoldActive", in: src), 0, "화면이 hold 플래그를 직접 읽는다")
        XCTAssertEqual(count("pendingUnderwaterRecovery", in: src), 0, "화면이 복구 대기 플래그를 직접 읽는다")
    }

    // MARK: - 클래식 원인 칩

    func testClassicDepthRowDrawsTheCauseChipInPlaceOfTheLabel() throws {
        let src = try v2()
        let depth = try slice(src, from: "private var depthSection: some View {", to: "\n    // MARK: - 3. ASCENT RATE / NDL")
        // 2.2 (fix/classic-truncation): 칩은 이상적 폭으로 고정된다 — 종전 고정값(`v5AlarmCauseChip(code) }`)은 칩이 라벨 폭을 제안받아
        //   '↑ AS…'로 잘리는 결함을 그대로 담고 있었다(ClassicCauseChipFitTests).
        XCTAssertTrue(depth.contains("if let code = alarmCauseCode { v5AlarmCauseChip(code).fixedSize() }"),
                      "클래식이 칩을 그리지 않거나(워터락 중에는 진동만 남는다), 칩이 라벨 폭에 눌려 말줄임된다")
        XCTAssertTrue(depth.contains(".overlay(alignment: .leading) {"),
                      "칩이 라벨을 덮지 않고 대체한다 — 행 높이가 바뀌어 86pt 수심 숫자가 칩과 함께 크기를 바꾼다")
        XCTAssertTrue(depth.contains(".opacity(alarmCauseCode == nil ? 1 : 0)"),
                      "칩이 떠도 DEPTH 라벨이 함께 보인다(또는 라벨이 사라져 행 높이를 잃었다)")
        XCTAssertTrue(depth.contains(".accessibilityHidden(alarmCauseCode != nil)"),
                      "보이지 않는 DEPTH 라벨을 VoiceOver가 계속 읽는다")
        XCTAssertTrue(depth.contains("Text(\"label.depth\".localized)"), "칩이 없을 때의 DEPTH 라벨이 사라졌다")
        XCTAssertTrue(depth.contains(".foregroundColor(classicDepthColor)"))
        XCTAssertFalse(depth.contains(".foregroundColor(displayConfig.depthColor)"),
                       "수심 숫자가 무효 상태에서도 평상시 판독색을 쓴다")
        // 수정이 실제로 화면에 닿는가 — 레거시 본문이 이 두 조각을 쓴다.
        let legacy = try slice(src, from: "private var legacyBody: some View {", to: "\n    // MARK: - v5 Main Hero")
        XCTAssertTrue(legacy.contains("depthSection.frame(height: 90)"), "레거시 본문이 depthSection을 쓰지 않는다")
        XCTAssertTrue(legacy.contains("ascentRateCard"), "레거시 본문이 ascentRateCard를 쓰지 않는다")
    }

    func testOneCausePolicyFeedsBothLayouts() throws {
        let src = try mv()
        let chip = try chipBody()
        XCTAssertEqual(count("AlarmCauseChipPolicy.choose(", in: src), 1, "원인 판정이 두 곳으로 갈라졌다")
        XCTAssertFalse(chip.contains("guard !settingsManager.activeDisplayConfig.useLegacyDiveLayout else { return nil }"),
                       "레이아웃 게이트가 판정 앞으로 돌아갔다 — 148의 모양(클래식은 진동만)")
        // v2.2 (lane B 리뷰): CNS 80 %(caution)도 클래식 배너 문턱(warning) 아래라 칩이 가져간다 — 세 원인만 통과.
        // v2.2 (cns 레인) — **의도적으로 바꾼 고정값**: CNS 100 %(래치 칸 cnsCritical)는 클래식 배너가 그 문장을 싣지 않는 동안
        //   (안전정지 배너·수면 소거)에만 칩으로 통과한다. 싣고 있을 때는 겹치지 않는다.
        XCTAssertTrue(compact(chip).contains("if settingsManager.activeDisplayConfig.useLegacyDiveLayout, kind != .sensorLostHold, kind != .sensorDelay, kind != .cnsCaution, kind != .actionableWarning, !(kind == .cnsCritical && !AlarmCauseChipPolicy.classicBannerCarriesCnsCritical(bannerLevel: alarmBanner.level, topAlarm: v5TopAlarm)) { return nil }"),
                      "클래식 필터가 배너가 못 내는 원인(두 센서 원인 · CNS caution · 배너가 싣지 않는 CNS 100 %)만 통과시키지 않는다(전부 막거나 전부 여는 변형)")
        let choose = try XCTUnwrap(chip.range(of: "AlarmCauseChipPolicy.choose("))
        let filter = try XCTUnwrap(chip.range(of: "kind != .sensorLostHold"))
        XCTAssertLessThan(choose.lowerBound, filter.lowerBound, "필터가 판정보다 앞이다 — 한 판정을 공유하지 않는다")
        XCTAssertEqual(count("alarmCauseCode: v5CauseChipInfo?.code,", in: src), 2,
                       "손목 올림·AOD 두 렌더 호출 모두 원인을 넘겨야 한다")
    }

    /// 칩 코드는 상수에서 나온다 — 리터럴로 바뀌면 폭 실측과 실제 표시가 조용히 갈라진다.
    func testTheChipCodesComeFromThePolicyConstants() throws {
        let chip = try chipBody()
        let lost = try XCTUnwrap(chip.range(of: "case .sensorLostHold:"))
        XCTAssertTrue(chip[lost.upperBound...].prefix(200).contains("AlarmCauseChipPolicy.sensorLostCode"),
                      "SENSOR LOST 코드가 상수에서 오지 않는다")
        let delay = try XCTUnwrap(chip.range(of: "case .sensorDelay:"))
        XCTAssertTrue(chip[delay.upperBound...].prefix(200).contains("AlarmCauseChipPolicy.sensorDelayCode"),
                      "SENSOR DELAY 코드가 상수에서 오지 않는다")
    }

    // MARK: - 칩이 덮는 범위 = 클래식 배너가 **구조적으로** 못 내는 것

    private func sensorInput(_ status: SensorStatus) -> AlarmInput {
        var i = AlarmInput()
        i.depth = 12; i.calcDepth = 12; i.bypassSnapDepth = 12
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 60; i.maxDepthReached = 12
        i.sensorStatus = status
        return i
    }

    func testClassicChipCoversExactlyWhatTheClassicBannerCannot() async throws {
        let src = try mv()
        XCTAssertTrue(src.contains("""
                if isDiving && alarmBanner.level >= .warning && !alarmBanner.message.isEmpty\n                   && settingsManager.activeDisplayConfig.useLegacyDiveLayout {
"""),
                      "클래식 알람 배너 조건이 바뀌었다 — 칩이 무엇을 덮어야 하는지 다시 판단하라")
        XCTAssertTrue(src.contains("if isDiving && showBatteryWarning && settingsManager.activeDisplayConfig.useLegacyDiveLayout {"),
                      "클래식 배터리 배너가 사라졌다 — 배터리를 칩으로 열지 안 열지 다시 판단하라")
        // SENSOR DELAY 는 caution 이라 배너 문턱(warning) 아래다 — 진짜 엔진으로 확인한다.
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<3 { e.tick(sensorInput(.stale)) }
        XCTAssertTrue(e.activeAlarms.contains { $0.type == .sensor && $0.level == .caution },
                      "SENSOR DELAY 규칙이 caution으로 활성되지 않았다")
        XCTAssertFalse(e.bannerState.level >= .warning,
                       "SENSOR DELAY가 warning 이상이 됐다 — 클래식 배너가 이미 보여 주므로 칩 범위를 다시 판단하라")
        XCTAssertTrue(AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms))
        XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                                                   engineAlarmAtLeastWarning: false,
                                                   sensorDelayActive: true, batteryWarningShown: false, auxAlarmPresent: false),
                       .sensorDelay)
        XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: false, sensorLostHoldActive: true, ceilingViolationActive: false,
                                                   engineAlarmAtLeastWarning: false,
                                                   sensorDelayActive: false, batteryWarningShown: false, auxAlarmPresent: false),
                       .sensorLostHold,
                       "hold는 isDiving == false다 — 클래식 배너 조건에 구조적으로 못 든다")
    }

    // MARK: - 정지 카드는 이 상태에서 **애초에 도달 불가**다 — 그 이유를 고정한다

    /// 클래식 bottomOverride(안전정지 카운트다운·decoBottomCard)도 V5 v5SafetyStopInlineCard도
    /// 이 상태에서는 뜨지 않는다. 게이트를 다는 대신 그렇게 만드는 세 가지 사실을 고정한다 —
    /// 하나라도 깨지면 죽은 센서로 돌아가는 카운트다운과 'HOLD AT 5m' 지시가 돌아온다.
    func testNoStopSurfaceIsReachableWhileDepthIsUnavailable() throws {
        let src = try mv()
        // (1) 술어의 두 상태는 모두 isDiving == false 다(복구 항은 명시, hold는 복구 대기에서만 들어온다).
        XCTAssertTrue(src.contains("sessionController.sensorLostHoldActive || (sessionController.pendingUnderwaterRecovery && !isDiving)"),
                      "depthReadingsUnavailable의 정의가 바뀌었다")
        // (2) AlarmEngine 은 isDiving == false 인 틱마다 안전정지 오버레이를 끈다.
        let ss = compact(try slice(try source("watch Watch App/AlarmEngine.swift"),
                                   from: "private func updateSafetyStop(_ input: AlarmInput) {",
                                   to: "\n    private func "))
        XCTAssertTrue(ss.contains("guard input.isDiving else { safetyStop.phase = .inactive safetyStop.showOverlay = false"),
                      "다이빙이 아닌 틱에서 안전정지 오버레이가 살아남는다 — hold/복구 대기에 정지 카드가 뜬다")
        // (3) 두 정지 표면의 입력은 showSafetyStopOverlay 또는 (decoRequired && isDiving) 뿐이다.
        XCTAssertEqual(count("bottomOverride: showSafetyStopOverlay ? AnyView(safetyStopFooter) :", in: src), 2)
        XCTAssertEqual(count("decoRequired && isDiving ? AnyView(decoBottomCard) : nil,", in: src), 2,
                       "클래식 정지 카드가 isDiving 없이도 뜬다 — 그러면 술어 게이트가 필요해진다")
        XCTAssertEqual(count("isSafetyStopActive: showSafetyStopOverlay || decoStopActive,", in: src), 2)
        // (4) decoStopActive 는 쓰는 곳이 하나고, 재시작 복원이 되살리지 않는다(되살리면 멈춘 카운트다운이 뜬다).
        XCTAssertEqual(count("decoStopActive = true", in: src), 1, "decoStopActive를 켜는 자리가 늘었다")
        let restore = try slice(src, from: "private func restorePersistedDiveState() {", to: "\n    private func ")
        XCTAssertFalse(restore.contains("decoStopActive"), "재시작 복원이 감압 정지 상태를 되살린다")
        XCTAssertFalse(restore.contains("showSafetyStopOverlay"), "재시작 복원이 안전정지 오버레이를 되살린다")
    }

    // MARK: - 폭: 칩이 클래식 수심 라벨 열을 넘지 않는가(오버레이는 클리핑되지 않는다)

    func testTheSensorCodesFitTheClassicDepthLabelRow() throws {
        let depth = try slice(try v2(), from: "private var depthSection: some View {", to: "\n    // MARK: - 3. ASCENT RATE / NDL")
        XCTAssertTrue(depth.contains(".padding(.leading, 8)"), "클래식 수심 열의 좌측 여백이 8pt가 아니다 — 예산을 다시 계산하라")
        XCTAssertTrue(depth.contains(".padding(.trailing, 72)"), "MAX 링 여백이 72pt가 아니다 — 예산을 다시 계산하라")
        // 칩은 라벨 위 오버레이이고 .fixedSize()로 제 폭을 쓴다(오버레이는 잘리지는 않지만 바탕 크기를 **제안받는다** — 고정하지
        //   않으면 라벨 폭으로 눌려 말줄임된다). 그래서 열 밖으로 삐져나오면 MAX 링을 침범한다. 전 범위는 ClassicCauseChipFitTests가 잰다.
        let budget = 205.0 - 8.0 - 72.0   // 울트라 49mm 캔버스 205pt(legacyBody는 스케일되지 않는다) = 125pt
        let font = UIFont.systemFont(ofSize: 9, weight: .heavy)
        for code in [AlarmCauseChipPolicy.sensorDelayCode, AlarmCauseChipPolicy.sensorLostCode] {
            let text = (code as NSString).size(withAttributes: [.font: font, .kern: 0.2]).width
            let chip = text + 10 + (code.count <= 12 ? 12 : 0)   // 좌우 여백 5+5 + (아이콘 9 + 간격 3)
            XCTAssertLessThanOrEqual(chip, budget,
                                     "\(code) 칩 \(chip)pt — 클래식 수심 라벨 열 \(budget)pt를 넘어 MAX 링을 침범한다")
        }
    }
}
