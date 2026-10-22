//
//  IntentAndFreediveGateTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 — 미탐색 레인 'App Intents')
//
//  A  "Arm Dive"(ForceDiveIntent)는 헤더에 '수심 0에서 dive phase 직접 진입 금지'라고 적고 mode=armed_only를
//     보냈지만, 그 값을 읽는 코드가 레포 어디에도 없었다(F008·F014·F021·F003). 그래서 물리 버튼과 완전히 같은 경로를
//     탔다 — Ready에서 실행하면 수심 0에서 다이브가 시작되고, 프리다이브 세션에서는 타이머 토글·종료 확인까지.
//     openAppWhenRun도 없어 앱이 떠 있지 않으면 무장 자체가 일어나지 않았다(F020).
//  F  프리다이브 안전 고지가 워치의 모드 선택 UI에만 걸려 있어, 아이폰이 diveMode를 푸시하면 고지 없이 세션이
//     시작됐다(F015). 게이트를 신규 세션 시작 상류로 옮겼다 — 재개는 막지 않는다.
//

import XCTest
@testable import watch_Watch_App

final class IntentAndFreediveGateTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/\(rel)"), encoding: .utf8)
    }
    private func body(of start: String, in src: String) throws -> Substring {
        let s = try XCTUnwrap(src.range(of: start), "\(start) 를 찾지 못했다")
        let rest = src[s.upperBound...]
        let next = [rest.range(of: "\n    private func "), rest.range(of: "\n    func ")]
            .compactMap { $0?.lowerBound }.min() ?? rest.endIndex
        return rest[..<next]
    }

    // MARK: - A. Arm Dive 는 무장만 한다

    func testObserverPassesTheArmedOnlyModeInsteadOfDroppingThePayload() throws {
        let src = try source("DiveMainView.swift")
        XCTAssertTrue(src.contains("let armedOnly = (note.userInfo?[\"mode\"] as? String) == \"armed_only\""),
                      "관찰자가 인텐트 페이로드를 버린다 — Arm Dive가 물리 버튼과 같은 경로를 탄다")
        XCTAssertTrue(src.contains("handleActionButtonPress(armedOnly: armedOnly)"))
        XCTAssertTrue(src.contains("private func handleActionButtonPress(armedOnly: Bool = false) {"))
    }

    func testArmedOnlyBranchRunsBeforeAnySessionActionAndOnlyArms() throws {
        let fn = try body(of: "private func handleActionButtonPress(armedOnly: Bool = false) {",
                          in: try source("DiveMainView.swift"))
        let armed = try XCTUnwrap(fn.range(of: "        if armedOnly {\n"), "armedOnly 분기가 없다")
        let freedive = try XCTUnwrap(fn.range(of: "if effectiveDiveMode == .freedive {"))
        let scubaRoute = try XCTUnwrap(fn.range(of: "switch ActionButtonScubaRoute.route("))
        XCTAssertLessThan(armed.lowerBound, freedive.lowerBound, "프리다이브 타이머 토글·종료 확인이 무장 판정보다 먼저다")
        XCTAssertLessThan(armed.lowerBound, scubaRoute.lowerBound)
        // 분기 본문: 첫 `return` 까지
        let tail = fn[armed.upperBound...]
        let end = try XCTUnwrap(tail.range(of: "            return\n        }\n"))
        let branch = tail[..<end.upperBound]
        XCTAssertTrue(branch.contains("if effectiveDiveMode == .scuba, route == .enterReady {"), "스쿠버 idle에서만 무장해야 한다")
        XCTAssertTrue(branch.contains("enterReadyMode()"))
        for forbidden in ["forceEnterDiving", "performDiveStartInitialization", "toggleFreediveManualTimer",
                          "endFreediveSession", "DiveMarker(", "toggleSensorLostHoldOverlay"] {
            XCTAssertFalse(branch.contains(forbidden), "Arm Dive가 \(forbidden) 를 할 수 있다 — 무장 이상의 상태 변경")
        }
    }

    func testArmDiveIntentOpensTheAppLikeItsSibling() throws {
        let src = try source("ForceDiveIntent.swift")
        let s = try XCTUnwrap(src.range(of: "struct ForceDiveIntent: AppIntent {"))
        XCTAssertTrue(src[s.upperBound...].contains("static var openAppWhenRun: Bool = true"),
                      "앱이 떠 있지 않으면 알림을 받을 뷰가 없어 무장이 일어나지 않는다")
        XCTAssertTrue(src[s.upperBound...].contains("userInfo: [\"mode\": \"armed_only\"]"), "계약 페이로드가 사라졌다")
    }

    // MARK: - F. 프리다이브 안전 고지는 신규 세션 시작 상류에서

    func testNewFreediveSessionRequiresTheSafetyNoticeButResumeDoesNot() throws {
        let fn = try body(of: "private func beginFreediveSession(startWorkout: Bool) {", in: try source("DiveMainView.swift"))
        let newBranch = try XCTUnwrap(fn.range(of: "            // ── 신규 세션 ──\n"), "신규 세션 분기를 찾지 못했다")
        let gate = try XCTUnwrap(fn.range(of: "guard FreediveSafetyNotice.acceptedVersion >= FreediveSafetyNotice.currentVersion else {"),
                                 "세션 시작이 고지 동의를 보지 않는다 — 아이폰 푸시로 고지 없이 프리다이브가 시작된다")
        let start = try XCTUnwrap(fn.range(of: "freediveEngine.startSession("))
        XCTAssertLessThan(newBranch.lowerBound, gate.lowerBound, "게이트가 재개 분기에 걸려 수면 휴식 중인 세션을 끊는다")
        XCTAssertLessThan(gate.lowerBound, start.lowerBound, "게이트보다 세션 시작이 먼저다")
        XCTAssertFalse(fn[..<newBranch.lowerBound].contains("FreediveSafetyNotice"), "재개 경로가 고지로 막힌다")
    }

    func testGateUsesTheSameDisclaimerDocumentAndRecordsConsent() throws {
        let gate = try source("FreediveSafetyNoticeGate.swift")
        for key in ["disclaimer.point5_title", "disclaimer.point5_desc", "disclaimer.accept"] {
            XCTAssertTrue(gate.contains("\"\(key)\".localized"), "게이트 고지에 \(key)가 없다 — 설정·온보딩과 다른 문서에 동의를 받는다")
        }
        XCTAssertTrue(gate.contains("post(name: .ExitDiveView"), "취소해도 세션 화면에 갇힌다")
        let src = try source("DiveMainView.swift")
        let use = try XCTUnwrap(src.range(of: ".modifier(FreediveSafetyNoticeGate(isPresented: $showFreediveSafetyNoticeGate) {"),
                                "세션 시작 게이트의 고지가 화면에 붙어 있지 않다")
        let block = src[use.upperBound...].prefix(260)
        XCTAssertTrue(block.contains("FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)"), "동의를 기록하지 않는다")
        XCTAssertTrue(block.contains("beginFreediveSession(startWorkout: freediveSafetyGateStartWorkout)"), "동의 뒤 세션을 시작하지 않는다")
    }
}
