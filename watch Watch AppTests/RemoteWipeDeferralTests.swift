//
//  RemoteWipeDeferralTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 완전성 비평 + 추가 확인)
//
//  아이폰에서 계정을 삭제하면 워치가 받는 원격 소거 명령은 **다이브 가드가 없었다.** 한 번에:
//    - 설정·탱크를 기본값(AIR · 12 L · 200 bar · ppO₂ 1.40/1.60)으로 덮는다 — 라이브 ppO₂ 알람·흡기 fN₂·GTR이
//      매 틱 이 값을 읽으므로 EAN32로 34 m에 있을 때 ppO₂가 1.41 → 0.93으로 계산돼 경고가 꺼진다.
//    - 조직 부하·비행금지 이력(NoFlyEngine_*)과 크래시 복구 세션 키(DiveSessionStore)를 지운다.
//  발생 확률은 낮지만 방향이 상해 쪽이다. 소거 자체는 사용자의 명시적 요청이므로 없애지 않는다 —
//  다이브·Ready·복구·프리다이브 재개 창에서는 **명령을 영속해 두고 유휴가 되면 다시 판정해 수행한다.**
//

import XCTest
@testable import watch_Watch_App

final class RemoteWipeDeferralTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/\(rel)"), encoding: .utf8)
    }
    private func body(of start: String, in src: String) throws -> Substring {
        let s = try XCTUnwrap(src.range(of: start), "\(start) 를 찾지 못했다")
        let rest = src[s.upperBound...]
        let next = [rest.range(of: "\n    private func "), rest.range(of: "\n    func "), rest.range(of: "\n    @objc ")]
            .compactMap { $0?.lowerBound }.min() ?? rest.endIndex
        return rest[..<next]
    }

    /// 보류한 명령은 재실행을 넘어 복원돼야 한다 — 영속 형태(프로퍼티 리스트 타입만)로 왕복 가능한가.
    func testDeferredCommandSurvivesThePropertyListRoundTrip() throws {
        let original = try XCTUnwrap(RemoteWipeCommand(message: [
            "type": "wipeAllData",
            "commandID": UUID().uuidString,
            "ownerToken": String(repeating: "a1", count: 32),
            "issuedAt": Date().timeIntervalSince1970,
        ]))
        let stored = original.persistedMessage
        XCTAssertTrue(PropertyListSerialization.propertyList(stored, isValidFor: .binary), "UserDefaults에 넣을 수 없는 형태다")
        let data = try PropertyListSerialization.data(fromPropertyList: stored, format: .binary, options: 0)
        let decoded = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(RemoteWipeCommand(message: decoded), original, "영속한 명령을 되살리지 못한다 — 수면에서 소거가 영영 수행되지 않는다")
    }

    func testWipeIsDeferredBeforeItCanRunDuringADive() throws {
        let src = try source("WatchConnectivityManager.swift")
        let branch = try XCTUnwrap(src.range(of: "if let type = message[\"type\"] as? String, type == \"wipeAllData\" {"))
        let rest = src[branch.upperBound...]
        let deferIdx = try XCTUnwrap(rest.range(of: "WatchSettingsManager.shared.isSessionOrRecoveryWindowActive"), "수신 분기가 다이브 창을 보지 않는다")
        let performIdx = try XCTUnwrap(rest.range(of: "performRemoteWipe(command)"))
        XCTAssertLessThan(deferIdx.lowerBound, performIdx.lowerBound, "다이브 창 판정보다 소거 수행이 먼저다")
        XCTAssertTrue(rest[deferIdx.lowerBound..<performIdx.lowerBound].contains("persistDeferredWipe(command)"), "보류하지 않고 버린다 — 계정 삭제가 수행되지 않는다")
    }

    func testDeferredWipeIsReEvaluatedAndRunOnlyWhenIdle() throws {
        let src = try source("WatchConnectivityManager.swift")
        let fn = try body(of: "private func performDeferredWipeIfIdle() {", in: src)
        let idle = try XCTUnwrap(fn.range(of: "!WatchSettingsManager.shared.isSessionOrRecoveryWindowActive"), "유휴 재확인이 없다")
        let eval = try XCTUnwrap(fn.range(of: "RemoteWipeAcceptance.evaluate("), "보류 뒤 소유자 변경·중복을 다시 판정하지 않는다")
        let run = try XCTUnwrap(fn.range(of: "performRemoteWipe(command)"))
        XCTAssertLessThan(idle.lowerBound, run.lowerBound)
        XCTAssertLessThan(eval.lowerBound, run.lowerBound)
        XCTAssertTrue(src.contains("forName: .WatchBecameIdleForDeferredWork"), "유휴 알림을 관찰하지 않는다")
    }

    func testIdleNotificationPrecedesPendingPayloadApplyAndCoversEveryWindow() throws {
        let wsm = try source("WatchSettingsManager.swift")
        let apply = try body(of: "private func schedulePendingFullApply() {", in: wsm)
        let post = try XCTUnwrap(apply.range(of: "NotificationCenter.default.post(name: .WatchBecameIdleForDeferredWork"))
        let settings = try XCTUnwrap(apply.range(of: "self.applyPendingSettings()"))
        XCTAssertLessThan(post.lowerBound, settings.lowerBound, "소거보다 삭제된 계정의 대기 설정이 먼저 적용된다")
        let pred = try XCTUnwrap(wsm.range(of: "var isSessionOrRecoveryWindowActive: Bool {"))
        let predBody = wsm[pred.upperBound...].prefix(260)
        for w in ["isDivingActive", "isReadyActive", "isRecoveryCandidateWindow", "isFreediveResumeCandidateWindow"] {
            XCTAssertTrue(predBody.contains(w), "\(w) 창에서 소거가 보류되지 않는다")
        }
    }
}
