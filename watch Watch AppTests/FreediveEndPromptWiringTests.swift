//
//  FreediveEndPromptWiringTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09) — 프리다이브 세션 종료 확인의 **배선** 계약.
//
//  FreediveWaterLockPolicy는 순수 함수라 FreediveWaterLockPolicyTests가 판정을 전수로 고정한다.
//  하지만 판정이 옳아도 **뷰의 배선이 틀리면** 결함은 그대로 남는다 — 그래서 배선을 따로 고정한다.
//
//  ⚠️ 이 파일의 첫 판은 정반대를 고정하고 있었다. 액션 버튼으로 연 확인창을 재잠금 규칙에서
//     면제하려고 `promptFromActionButton` 출처 플래그를 배선했고, 그 배선을 계약으로 박아 뒀다.
//     그런데 그 면제가 만든 상태가 **다이버가 답할 수 없는 창**이었다:
//       · 워터락은 탭을 통째로 막는다(크라운은 잠금 해제에 소비된다).
//       · 확인창은 불투명 0.94 전체화면이라 계기를 전부 가린다.
//       · 무응답 자동 종료는 설계상 없다(있으면 '화면 보려고 푼' 다이버의 세션이 끝난다).
//     세 개가 겹쳐, 액션 버튼 오탭 한 번이 계기를 무기한 가리고 그걸 치우는 가장 쉬운 방법이
//     **세션 종료**가 됐다. 안전 방향의 정반대다.
//
//  지금 배선은 이렇다:
//    1. 워터락이 켜져 있으면 확인창을 **띄우지 않는다**. 대신 계기를 가리지 않는 배너 +
//       '한 번 더 누르면 종료'(endConfirmWindowSec) — 두 번 확인은 그대로 유지된다.
//    2. 워터락이 풀려 있으면(= 탭이 산다) 기존대로 확인창을 띄우고, 재탭이 곧 확인이다.
//    3. 정책 호출은 출처를 넘기지 않는다 — 잠긴 창은 출처와 무관하게 닫히기 때문이다.
//

import XCTest
@testable import watch_Watch_App

final class FreediveEndPromptWiringTests: XCTestCase {

    private func diveMainViewSource(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 1. 잠긴 동안에는 확인창 대신 '한 번 더' 창을 무장한다.
    func testLockedActionButtonArmsAConfirmWindowInsteadOfAPrompt() throws {
        let src = compact(try diveMainViewSource())
        XCTAssertTrue(src.contains("if osWaterLockActive { let window = FreediveThresholds.endConfirmWindowSec let armed = freediveEndArmedAt.map { Date().timeIntervalSince($0) <= window } ?? false"),
                      """
                      액션 버튼 종료가 워터락 상태로 분기하지 않는다 — 잠긴 채로 확인창이 뜨면 \
                      탭이 막혀 '계속하기'도 '종료'도 누를 수 없고, 자동 해제도 없어 계기를 무기한 가린다.
                      """)
        XCTAssertTrue(src.contains("if armed { freediveEndArmedAt = nil endFreediveSession() }"),
                      "창 안의 재누름이 종료로 이어지지 않는다 — 잠긴 동안 세션을 끝낼 방법이 사라진다")
        XCTAssertTrue(src.contains("freediveEndArmedAt = Date() playHaptic(.notification)"),
                      "첫 누름이 창을 무장하지 않는다")
    }

    /// 2. 잠긴 경로는 확인창을 절대 세우지 않는다 — 이것이 이 배치의 핵심 계약이다.
    func testLockedPathNeverRaisesThePrompt() throws {
        let src = try diveMainViewSource()
        guard let a = src.range(of: "let window = FreediveThresholds.endConfirmWindowSec"),
              let e = src.range(of: "} else if showFreediveEndPrompt {", range: a.upperBound..<src.endIndex) else {
            return XCTFail("액션 버튼 워터락 분기를 찾지 못했다 — 구조가 바뀌었다면 이 계약을 옮겨라")
        }
        let lockedBranch = String(src[a.upperBound..<e.lowerBound])
        XCTAssertFalse(lockedBranch.contains("showFreediveEndPrompt = true"),
                       "워터락 분기가 확인창을 세운다 — 다이버가 답할 수 없는 창이 다시 생긴다")
    }

    /// 3. 풀린 경로는 기존 계약 그대로 — 확인창을 띄우고, 재탭이 확인이다.
    func testUnlockedActionButtonStillUsesThePrompt() throws {
        let src = compact(try diveMainViewSource())
        XCTAssertTrue(src.contains("} else if showFreediveEndPrompt { endFreediveSession() } else { showFreediveEndPrompt = true playHaptic(.notification)"),
                      """
                      워터락이 풀린 상태의 액션 버튼이 확인창 계약을 따르지 않는다 — 무확인 즉시 종료로 \
                      돌아가면 수면 회복 중 오탭 한 번에 여러 잠수를 담은 세션이 끝난다.
                      """)
    }

    /// 4. 출처 플래그는 존재하지 않는다. 그 플래그의 유일한 용도가 '잠긴 창을 살려 두는 것'이었고,
    ///    그것이 결함 자체였다.
    func testThePromptOriginFlagIsGone() throws {
        let src = try diveMainViewSource()
        XCTAssertFalse(src.contains("freediveEndPromptFromActionButton"),
                       """
                       확인창 출처 플래그가 돌아왔다. 이 플래그는 잠긴 확인창을 재잠금 규칙에서 면제하기 \
                       위한 것이었고, 그 면제가 '다이버가 답할 수 없는 창'을 만들었다.
                       """)
        XCTAssertTrue(compact(src).contains("promptShown: showFreediveEndPrompt)) {"),
                      "정책 호출부가 새 Input 형태와 어긋난다")
    }

    /// 5. 확인 창 길이는 상수에서 오고, 무응답이면 조용히 만료된다 — 무응답이 세션을 끝내지 않는다.
    func testConfirmWindowIsAConstantAndExpiresSilently() throws {
        XCTAssertGreaterThanOrEqual(FreediveThresholds.endConfirmWindowSec, 5.0,
                                    "재누름 창이 너무 짧다 — 젖은 손으로 두 번 누를 시간이 없다")
        XCTAssertLessThanOrEqual(FreediveThresholds.endConfirmWindowSec, 15.0,
                                 "재누름 창이 너무 길다 — 한참 뒤의 무관한 누름이 세션을 끝낸다")
        let src = compact(try diveMainViewSource())
        XCTAssertTrue(src.contains("ttlOverride: window)"),
                      "배너 표시 시간이 확인 창과 묶이지 않는다 — 안내가 사라진 뒤에도 재누름이 종료가 된다")
    }
}
