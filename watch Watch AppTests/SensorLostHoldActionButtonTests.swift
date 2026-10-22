//
//  SensorLostHoldActionButtonTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 · 오너 결정 #1·#2 + 완전성 비평 high)
//
//  #2  센서 상실 hold 오버레이의 유일한 출구가 탭이라 워터락 중에는 계기를 볼 수 없었다(UI 막다른 길).
//      오너 조건: 비터치 출구를 두되 **경고 상태 자체는 사라지면 안 된다** — 목표는 경고 제거가 아니라
//      막다른 길 제거. 액션 버튼이 오버레이만 접고 편다.
//  high 같은 버튼 경로에 부상 방향 결함이 있었다. hold·복구 대기는 isDiving == false라 액션 버튼(또는
//      Siri DivingIntent)이 enterReadyMode()로 빠졌다 — READY 오버레이가 '백업으로 상승'을 덮고, 크라운을
//      돌리면 Ready 자동취소가 다이브 뷰를 닫았으며(finalize 없음), 두 번째 누름은 복구 다이브의 감압 이력
//      래치를 지웠다(비행금지 과소 청구).
//  #1  SENSOR DELAY(caution) 햅틱에 시각 표시가 없었다. 칩은 햅틱을 낸 **같은 활성 알람**에서 파생된다.
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async 여야 한다(CLAUDE.md).
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class SensorLostHoldActionButtonTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func count(_ needle: String, in hay: String) -> Int { hay.components(separatedBy: needle).count - 1 }

    /// `start` 로 시작하는 함수 본문(다음 `    private func ` / `    func ` 선언 전까지).
    private func body(of start: String, in src: String) throws -> Substring {
        let s = try XCTUnwrap(src.range(of: start), "\(start) 를 찾지 못했다")
        let rest = src[s.upperBound...]
        let next = [rest.range(of: "\n    private func "), rest.range(of: "\n    func ")]
            .compactMap { $0?.lowerBound }.min() ?? rest.endIndex
        return rest[..<next]
    }

    // MARK: - 라우팅: 전 조합을 독립 명세와 대조

    func testRouteMatchesTheSpecificationForEveryCombination() {
        for hold in [false, true] { for recovery in [false, true] { for diving in [false, true] { for ready in [false, true] {
            let expected: ActionButtonScubaRoute
            if hold { expected = .toggleSensorLostHoldOverlay }
            else if recovery { expected = .ignoreDuringUnderwaterRecovery }
            else if diving { expected = .dropMarker }
            else if ready { expected = .startDiveFromReady }
            else { expected = .enterReady }
            XCTAssertEqual(ActionButtonScubaRoute.route(sensorLostHoldActive: hold, pendingUnderwaterRecovery: recovery,
                                                        isDiving: diving, isReadyMode: ready), expected,
                           "hold=\(hold) recovery=\(recovery) diving=\(diving) ready=\(ready)")
        }}}}
    }

    /// 핵심 회귀(비평가 high): hold·복구 대기에서는 어떤 플래그 조합이든 Ready·다이브 시작·마커로 가지 않는다.
    func testHoldAndRecoveryNeverEnterReadyOrStartADive() {
        for hold in [false, true] { for recovery in [false, true] where hold || recovery {
            for diving in [false, true] { for ready in [false, true] {
                let r = ActionButtonScubaRoute.route(sensorLostHoldActive: hold, pendingUnderwaterRecovery: recovery,
                                                     isDiving: diving, isReadyMode: ready)
                XCTAssertFalse([.enterReady, .startDiveFromReady, .dropMarker].contains(r),
                               "hold=\(hold) recovery=\(recovery) 에서 \(r) — 살아 있는 다이브를 Ready/새 다이브로 덮는다")
            }}
        }}
    }

    // MARK: - 배선

    func testActionButtonHandlerConsultsTheRouteBeforeTheDivingBranches() throws {
        // W3(App Intents)에서 `armedOnly:` 매개변수가 붙었다 — 시그니처 접두어로 찾고, 무장 전용 분기의 route 호출이
        //   아니라 물리 버튼 경로의 `switch` 를 기준으로 삼는다(첫 등장만 보면 무장 분기가 이 검사를 대신 통과시킨다).
        let fn = try body(of: "private func handleActionButtonPress(", in: try source("watch Watch App/DiveMainView.swift"))
        let route = try XCTUnwrap(fn.range(of: "switch ActionButtonScubaRoute.route("), "핸들러가 라우팅을 보지 않는다")
        let marker = try XCTUnwrap(fn.range(of: "// ── diving 상태 → 지점 표시 ──"))
        // 주석에도 "enterReadyMode()" 가 등장한다(이 수정의 설명) — 실제 호출 줄만 찾는다.
        let ready = try XCTUnwrap(fn.range(of: "\n            enterReadyMode()\n"), "Ready 진입 호출을 찾지 못했다")
        XCTAssertLessThan(route.lowerBound, marker.lowerBound, "마커 분기가 hold 판정보다 먼저다")
        XCTAssertLessThan(route.lowerBound, ready.lowerBound, "Ready 진입이 hold 판정보다 먼저다")
        let routed = fn[route.lowerBound..<marker.lowerBound]
        XCTAssertTrue(routed.contains("sessionController.toggleSensorLostHoldOverlay()"), "hold에서 오버레이를 접지 않는다")
        XCTAssertFalse(routed.contains("finalizeSensorLostHold"), "액션 버튼이 hold를 종료한다 — 경고 제거가 아니라 막다른 길 제거가 목표다")
    }

    func testEnterReadyModeRefusesDuringHoldAndRecovery() throws {
        let fn = try body(of: "private func enterReadyMode()", in: try source("watch Watch App/DiveMainView.swift"))
        let arm = try XCTUnwrap(fn.range(of: "isReadyMode = true"))
        let guards = fn[..<arm.lowerBound]
        XCTAssertTrue(guards.contains("!sessionController.sensorLostHoldActive"), "hold 중 Ready 진입을 막지 않는다")
        XCTAssertTrue(guards.contains("!sessionController.pendingUnderwaterRecovery"), "복구 대기 중 Ready 진입을 막지 않는다")
    }

    // MARK: - 화면: 접으면 오버레이만 사라지고 경고는 남는다

    func testHoldScreensRespectCollapseAndNeverFallBackToTheSurfaceScreen() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        // 오버레이를 그리는 두 곳(손목 올림·AOD) 모두 접힘을 본다.
        XCTAssertEqual(count("if sessionController.sensorLostHoldActive && !sessionController.sensorLostHoldOverlayCollapsed {", in: src), 2)
        let overlayUses = src.split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces) == "sensorLostHoldView" }.count
        XCTAssertEqual(overlayUses, 2, "hold 오버레이를 그리는 자리가 \(overlayUses)곳이다 — 접힘 조건을 함께 확인하라")
        // hold는 isDiving == false라 SURFACE 화면 조건을 만족할 수 있다 — 반드시 제외.
        XCTAssertTrue(src.contains("} else if !sessionController.sensorLostHoldActive && !isDiving && !isReadyMode && lastDiveEndTime != nil"),
                      "접힌 hold가 SURFACE 화면으로 떨어진다 — '수면 모드'로 읽힌다")
        // 접힌 계기 화면: 멈춘 수심을 유효값처럼 쓰지 않고, 수심 자리는 적색 점멸, 파생값은 무효.
        // v2.0.1 (실제 화면 검증): 같은 계약을 수중 재부팅 복구 대기까지 넓혔다 — 그 화면은 DEPTH 0 · NDL ∞를 그렸다.
        XCTAssertEqual(count("depthFormatted: depthReadingsUnavailable ? \"--\" : vm.presentation.depthFormatted,", in: src), 2)
        XCTAssertEqual(count("depthMeters: depthReadingsUnavailable ? 0 : depth,", in: src), 2)
        XCTAssertEqual(count("depthDerivedValuesUnavailable: depthReadingsUnavailable,", in: src), 2)
        let unavailable = try XCTUnwrap(src.range(of: "private var depthReadingsUnavailable: Bool {"))
        let def = src[unavailable.upperBound...].prefix(160)
        XCTAssertTrue(def.contains("sessionController.sensorLostHoldActive ||"), "hold 중 멈춘 수심이 유효값처럼 보인다")
        XCTAssertTrue(def.contains("sessionController.pendingUnderwaterRecovery"),
                      "수중 재부팅 복구 대기 화면이 초기화된 DEPTH 0 · NDL ∞를 측정값처럼 그린다")
        // 복구 대기 항은 반드시 !isDiving 과 묶인다 — 대기 중 다이브가 다시 시작됐다면 수심 파이프라인이 살아 있고,
        //   그 수심을 '--'로 가리는 것은 부상 방향이다(시뮬레이터에서 주입 다이브가 '--'로 그려진 것으로 발견).
        XCTAssertTrue(def.contains("(sessionController.pendingUnderwaterRecovery && !isDiving)"),
                      "복구 대기 공백이 isDiving과 무관하다 — 다이브가 재개된 뒤에도 살아 있는 수심을 가릴 수 있다")
        // 3차 점검(158): 경보 수준 매핑은 scubaDepthAlarmLevelRaw 한 곳(hold는 늘 2)이고 두 호출부가 그것을 쓴다.
        XCTAssertEqual(count("alarmLevelRaw: scubaDepthAlarmLevelRaw,", in: src), 2)
        XCTAssertEqual(count("if sessionController.sensorLostHoldActive { return 2 }", in: src), 1)
        XCTAssertTrue(src.contains("alarmFlashing: (isDiving && alarmBanner.isFlashing) || sessionController.sensorLostHoldActive,"))
        // 오버레이는 비터치 출구를 스스로 알린다.
        XCTAssertTrue(src.contains("Text(\"recovery.no_sensor_action_hint\".localized)"))
    }

    func testDepthDerivedTextsAreBlankedWhenUnavailable() throws {
        let v2 = try source("watch Watch App/ScubaMainScreenV2.swift")
        // 3차 점검(158): NDL·TTS의 글자 술어는 ndlTtsTextUnavailable(= depthDerivedValuesUnavailable || 수심 상실 래치)이다.
        XCTAssertTrue(v2.contains("var ndlTtsTextUnavailable: Bool { depthDerivedValuesUnavailable || decoReadingsInvalid }"))
        let ndl = try body(of: "var v5NdlText: String {", in: v2)
        XCTAssertTrue(ndl.prefix(80).contains("if ndlTtsTextUnavailable { return \"--\" }"), "var v5NdlText: String { 가 무효 상태를 보지 않는다")
        let stop = try body(of: "var v5ReferenceStopText: String {", in: v2)
        XCTAssertTrue(stop.prefix(80).contains("if depthDerivedValuesUnavailable { return \"--\" }"), "var v5ReferenceStopText: String { 가 무효 상태를 보지 않는다")
        XCTAssertTrue(v2.contains("var v5TTSText: String { ndlTtsTextUnavailable ? \"--\" : \"\\(v5ComputedTTS)\" }"))
        // v2.1 (2026-09-22): 표시 정수는 V5AscentReadout.displayInt(999 포화)를 거친다 — 계약('무효면 --')은 그대로이고
        //   뒤쪽 포맷 식만 바뀌었다. 3자리 값에서 계기 글자가 잘리던 결함의 수정분(V5AscentReadoutTests).
        XCTAssertTrue(v2.contains("ascentReadoutUnavailable ? \"--\" : \"\\(V5AscentReadout.displayInt(v5AscentDisplayValue))\""))
        XCTAssertTrue(v2.contains("var ascentReadoutUnavailable: Bool { depthDerivedValuesUnavailable || ascentRateUnknown }"))
        XCTAssertEqual(count("\"\\(v5ComputedTTS)\"", in: v2), 1, "TTS를 v5TTSText 없이 직접 찍는 자리가 생겼다 — hold 중 멈춘 값이 보인다")
    }

    // MARK: - 컨트롤러: 접힘은 hold 안에서만, hold가 끝나면 반드시 초기화

    private let stateKey = "diveSession.state", waterLockKey = "diveSession.waterLockActive"
    private let startTimeKey = "diveSession.startTime", lastDepthKey = "diveSession.lastDepth"
    private func clearPersistence() {
        for k in [stateKey, waterLockKey, startTimeKey, lastDepthKey] { UserDefaults.standard.removeObject(forKey: k) }
    }
    override func setUp() { super.setUp(); clearPersistence() }
    override func tearDown() { clearPersistence(); super.tearDown() }

    /// 재부팅 복구 → 15 s 타임아웃 → 수중 추정 hold. 기존 DiveSessionControllerRecoveryHoldTests 와 같은 시딩.
    private func makeHold() -> DiveSessionController {
        let d = UserDefaults.standard
        d.set("diving", forKey: stateKey); d.set(true, forKey: waterLockKey)
        d.set(Date().timeIntervalSince1970 - 60, forKey: startTimeKey); d.set(18.0, forKey: lastDepthKey)
        let c = DiveSessionController()
        c.restoreFromPersistence()
        c._testForceRecoveryElapsed()
        c.checkRecoveryTimeout()
        return c
    }

    func testToggleDoesNothingOutsideAHold() async {
        let c = DiveSessionController()
        XCTAssertFalse(c.toggleSensorLostHoldOverlay())
        XCTAssertFalse(c.sensorLostHoldOverlayCollapsed)
    }

    func testToggleCollapsesAndRestoresWhileTheHoldItselfContinues() async {
        let c = makeHold()
        XCTAssertTrue(c.sensorLostHoldActive, "시딩이 hold에 들어가지 않았다")
        XCTAssertFalse(c.sensorLostHoldOverlayCollapsed, "새 hold는 펼친 채로 시작해야 한다")
        XCTAssertTrue(c.toggleSensorLostHoldOverlay())
        XCTAssertTrue(c.sensorLostHoldActive, "오버레이를 접었더니 hold가 끝났다 — 경고 제거가 아니라 막다른 길 제거가 목표다")
        XCTAssertFalse(c.toggleSensorLostHoldOverlay())
        XCTAssertTrue(c.sensorLostHoldActive)
    }

    func testSensorRecoveryClearsTheCollapse() async {
        let c = makeHold()
        c.toggleSensorLostHoldOverlay()
        XCTAssertTrue(c.retryRecoveryFromHold())
        XCTAssertFalse(c.sensorLostHoldOverlayCollapsed, "센서 복구로 hold가 풀렸는데 접힘이 남았다 — 다음 hold가 접힌 채 시작된다")
    }

    func testManualEndClearsTheCollapse() async {
        let c = makeHold()
        c.toggleSensorLostHoldOverlay()
        c.clearSensorLostHold()
        XCTAssertFalse(c.sensorLostHoldActive)
        XCTAssertFalse(c.sensorLostHoldOverlayCollapsed)
    }

    func testFreediveResidueCleanupClearsTheCollapse() async {
        let c = makeHold()
        c.toggleSensorLostHoldOverlay()
        c.clearScubaRecoveryStateForFreedive()
        XCTAssertFalse(c.sensorLostHoldOverlayCollapsed)
    }

    func testEveryHoldEntryAndExitResetsTheCollapseInSource() throws {
        let src = try source("watch Watch App/DiveSessionController.swift")
        XCTAssertTrue(src.contains("sensorLostHoldActive = true\n                sensorLostHoldOverlayCollapsed = false"),
                      "hold 진입이 접힘을 초기화하지 않는다")
        XCTAssertEqual(count("sensorLostHoldActive = false\n", in: src), count("sensorLostHoldOverlayCollapsed = false", in: src) - 1,
                       "hold를 내리는 자리마다 접힘도 내려야 한다(진입 1곳 + 해제 전부)")
    }

    // MARK: - #1 SENSOR DELAY: 실제 AlarmEngine 으로 햅틱과 칩이 함께 켜지고 함께 꺼지는가

    private func sensorInput(_ status: SensorStatus) -> AlarmInput {
        var i = AlarmInput()
        i.depth = 12; i.calcDepth = 12; i.bypassSnapDepth = 12
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 60; i.maxDepthReached = 12
        i.sensorStatus = status
        return i
    }
    private func chip(_ e: AlarmEngine) -> AlarmCauseChipPolicy.Kind {
        AlarmCauseChipPolicy.choose(isDiving: true, sensorLostHoldActive: false,
                                    ceilingViolationActive: AlarmCauseChipPolicy.ceilingViolationActive(e.activeAlarms, outOfWaterEvidence: false),
                                    engineAlarmAtLeastWarning: e.bannerState.level >= .warning,
                                    sensorDelayActive: AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms),
                                    batteryWarningShown: false, auxAlarmPresent: false)
    }

    func testSensorDelayHapticAndChipFireAndClearTogether() async {
        let e = AlarmEngine()
        e.reset()
        for n in 1...2 {
            e.tick(sensorInput(.stale))
            XCTAssertFalse(e.hapticQueue.contains { $0.alarmType == .sensor }, "sustain 전 \(n)틱에 햅틱이 났다")
            XCTAssertEqual(chip(e), .none, "sustain 전 \(n)틱에 칩이 떴다 — 햅틱보다 먼저 보이면 둘이 갈라진다")
        }
        e.tick(sensorInput(.stale))
        XCTAssertTrue(e.hapticQueue.contains { $0.alarmType == .sensor && $0.level == .caution }, "3틱째 caution 햅틱이 나지 않았다")
        XCTAssertEqual(chip(e), .sensorDelay, "햅틱이 난 틱에 SENSOR DELAY 칩이 없다 — 원인 없는 진동")
        e.tick(sensorInput(.stale))
        XCTAssertEqual(chip(e), .sensorDelay, "지연이 계속되는데 칩이 사라졌다")
        e.tick(sensorInput(.normal))
        XCTAssertEqual(chip(e), .none, "센서가 정상으로 돌아왔는데 칩이 남았다")
        XCTAssertFalse(AlarmCauseChipPolicy.sensorDelayActive(e.activeAlarms))
    }

    func testLostSensorShowsTheCriticalCauseNotTheDelayChip() async {
        let e = AlarmEngine()
        e.reset()
        for _ in 0..<3 { e.tick(sensorInput(.stale)) }           // 먼저 지연(caution 활성)
        for _ in 0..<6 { e.tick(sensorInput(.unavailable)) }     // 이어서 상실(critical)
        XCTAssertEqual(e.bannerState.level, .critical)
        XCTAssertEqual(chip(e), .engineAlarm, "센서 상실 critical 위에 caution SENSOR DELAY 칩이 올라왔다")
    }

    func testChipPriorityForEveryCombination() {
        for hold in [false, true] { for diving in [false, true] { for engine in [false, true] {
        for delay in [false, true] { for battery in [false, true] { for aux in [false, true] {
            let expected: AlarmCauseChipPolicy.Kind
            if hold { expected = .sensorLostHold }
            else if !diving { expected = .none }
            else if engine { expected = .engineAlarm }
            else if delay { expected = .sensorDelay }
            else if battery { expected = .battery }
            else if aux { expected = .aux }
            else { expected = .none }
            XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: diving, sensorLostHoldActive: hold, ceilingViolationActive: false,
                                                       engineAlarmAtLeastWarning: engine,
                                                       sensorDelayActive: delay, batteryWarningShown: battery, auxAlarmPresent: aux),
                           expected, "hold=\(hold) diving=\(diving) engine=\(engine) delay=\(delay) battery=\(battery) aux=\(aux)")
        }}}}}}
    }

    /// 칩 코드는 아이콘을 달고 히어로 칩(텍스트 80pt)에 축소 없이 들어간다 — 워치 런타임 폰트 실측.
    func testSensorChipCodesFitTheHeroChipWithTheirIcon() {
        let font = UIFont.systemFont(ofSize: 9, weight: .heavy)
        for code in [AlarmCauseChipPolicy.sensorDelayCode, AlarmCauseChipPolicy.sensorLostCode] {
            XCTAssertLessThanOrEqual(code.count, 12, "\(code) 는 아이콘을 잃는다")
            let w = (code as NSString).size(withAttributes: [.font: font, .kern: 0.2]).width
            XCTAssertLessThanOrEqual(w, 102 - 10 - 12, "\(code) \(w)pt — 히어로 칩에서 축소된다")
        }
    }

    // MARK: - 워터락 중 크라운은 페이지를 넘기지 않는다 — 모든 계기 페이지가 원인을 보여야 한다

    func testEveryInstrumentPageRendersTheCauseChip() throws {
        let v2 = try source("watch Watch App/ScubaMainScreenV2.swift")
        let cards = try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        for page in ["private var v5ReferenceDepthReadout: some View {", "var v5StopChevronPage: some View {", "var v5InfoScreenReference: some View {"] {
            let s = try XCTUnwrap(v2.range(of: page), page)
            let slice = v2[s.upperBound...].prefix(4000)
            XCTAssertTrue(slice.contains("if let code = alarmCauseCode"), "\(page) 에 원인 칩이 없다")
        }
        XCTAssertTrue(v2.contains("alarmFlashing: alarmFlashing,\n            alarmCauseCode: alarmCauseCode,"), "나침반 페이지에 원인이 전달되지 않는다")
        let compass = try XCTUnwrap(cards.range(of: "struct V5CompassDepthPage: View {"))
        XCTAssertTrue(cards[compass.upperBound...].prefix(6000).contains("V5AlarmCauseChip(code: code"), "나침반 페이지가 칩을 그리지 않는다")
        XCTAssertTrue(cards.contains("v5Flashing(v5AlarmCauseChip(code))"), "가스 페이지 칩이 사라졌다")
    }

    /// 힌트는 오버레이 안에서 11pt·최대 2줄이다. 번역이 3줄로 넘치면 minimumScaleFactor 가 글자를 줄이거나 잘린다 —
    /// 워치 런타임 폰트로 실제 줄 수를 잰다(오버레이 가용 폭 ≈ 190pt).
    func testActionHintFitsTwoLinesWithoutShrinking() throws {
        let font = UIFont.systemFont(ofSize: 11, weight: .medium)
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(s.split(separator: "\n").first { $0.hasPrefix("\"recovery.no_sensor_action_hint\"") })
            let v = String(line.split(separator: "\"", omittingEmptySubsequences: false)[3])
            let h = (v as NSString).boundingRect(with: CGSize(width: 190, height: 1000), options: [.usesLineFragmentOrigin],
                                                attributes: [.font: font], context: nil).height
            let lines = Int((h / font.lineHeight).rounded())
            XCTAssertLessThanOrEqual(lines, 2, "\(loc) '\(v)' 가 \(lines)줄 — 2줄 제한을 넘어 축소·잘림이 생긴다")
        }
    }

    func testActionHintExistsInEveryLocale() throws {
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(s.contains("\"recovery.no_sensor_action_hint\" = \""), "\(loc)에 hold 액션 버튼 힌트가 없다")
        }
    }
}
