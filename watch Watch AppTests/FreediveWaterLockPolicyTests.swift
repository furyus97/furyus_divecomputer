//
//  FreediveWaterLockPolicyTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) — 프리다이브 세션 종료 제스처 계약.
//
//  이 경로는 시뮬레이터로 재현할 수 없다: watchOS 시뮬레이터에는 시스템 워터락이 없어
//  WKInterfaceDevice.isWaterLockEnabled가 항상 false다. 그래서 판정을 순수 함수로 분리하고
//  여기서 고정한다.
//
//  핵심 계약 두 가지:
//    · 프리다이브는 **수면 복귀로 종료되지 않는다** — 종료를 제안하는 유일한 신호는 워터락 해제다.
//    · 해제는 세션을 즉시 끝내지 않는다 — 확인창을 띄우고, 무응답으로는 절대 끝나지 않는다.
//      (워터락 중 크라운은 잠금 해제에 소비되므로 '화면을 보려고 푼' 다이버와 구분할 수 없다.)
//

import XCTest
@testable import watch_Watch_App

final class FreediveWaterLockPolicyTests: XCTestCase {

    private func input(sessionActive: Bool = true,
                       engineSessionActive: Bool = true,
                       atSurface: Bool = true,
                       wasLocked: Bool,
                       isLocked: Bool,
                       promptShown: Bool = false) -> FreediveWaterLockPolicy.Input {
        .init(sessionActive: sessionActive, engineSessionActive: engineSessionActive,
              atSurface: atSurface, wasLocked: wasLocked, isLocked: isLocked, promptShown: promptShown)
    }

    // W1 — 해제 에지에서만 확인창이 뜬다.
    func testW1_releaseEdgeShowsPrompt() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(input(wasLocked: true, isLocked: false)),
                       .showPrompt)
    }

    // W2 — 잠긴 채 유지되면 아무 일도 없다(수면 복귀·서브잠수 종료로는 절대 종료 제안 없음).
    func testW2_stayingLockedDoesNothing() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(input(wasLocked: true, isLocked: true)),
                       .none)
    }

    // W3 — 풀린 채 유지되면(에지 아님) 다시 뜨지 않는다.
    //      '계속하기'를 누른 다이버에게 매 tick 확인창이 다시 뜨면 세션을 쓸 수 없다.
    func testW3_stayingUnlockedDoesNotReshow() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(input(wasLocked: false, isLocked: false)),
                       .none)
    }

    // W4 — 이미 떠 있으면 중복 제안하지 않는다.
    func testW4_promptAlreadyShownIsNotReissued() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(wasLocked: true, isLocked: false, promptShown: true)), .none)
    }

    // W5 — 재잠금(다음 하강)은 확인창을 닫는다: 다이버가 계속 잠수한다는 가장 확실한 증거다.
    func testW5_reLockDismissesPrompt() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(wasLocked: false, isLocked: true, promptShown: true)), .dismissPrompt)
    }

    // W6 — 세션이 없으면(런처/시작 화면) 워터락 해제는 아무 의미가 없다.
    func testW6_noSessionNeverPrompts() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(sessionActive: false, wasLocked: true, isLocked: false)), .none)
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(engineSessionActive: false, wasLocked: true, isLocked: false)), .none)
    }

    // W6b — 잠수/홀드 중 해제는 종료를 제안하지 않는다. 물속에서 종료 UI가 뜨면 오탭 한 번에
    //       세션이 끝나고, 그 잠수의 기록도 그대로 마감된다(액션 버튼 종료 가드와 같은 조건).
    func testW6b_midDiveReleaseDoesNotPrompt() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(atSurface: false, wasLocked: true, isLocked: false)), .none)
    }

    // W6c — 떠 있는 확인창은 재하강(수면 아님)만으로도 닫힌다 — 재잠금 전에 이미 잠수가 시작될 수 있다.
    func testW6c_descentDismissesPromptEvenBeforeReLock() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(atSurface: false, wasLocked: false, isLocked: false, promptShown: true)),
            .dismissPrompt)
    }

    // W8 — v2.0.1 (감사 3라운드, 앞선 판의 반전): **확인창은 잠긴 동안 절대 유지되지 않는다.**
    //      앞선 판은 '액션 버튼으로 연 창'을 재잠금 규칙에서 면제했다. 그 결과 워터락이 켜진 채
    //      불투명 전체화면(0.94)이 떠서, 탭이 막혀 '계속하기'도 '종료'도 누를 수 없고 자동 해제도
    //      없는 창이 계기를 가린 채 무기한 남았다 — 치우는 가장 쉬운 방법이 세션 종료가 된다.
    //      잠긴 동안 액션 버튼 종료는 창이 아니라 배너 + '한 번 더 누르면 종료'로 처리한다.
    func testW8_noPromptSurvivesWhileLockedRegardlessOfOrigin() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(wasLocked: true, isLocked: true, promptShown: true)),
            .dismissPrompt,
            "잠긴 채로 확인창이 유지된다 — 다이버가 답할 수 없는 창이 계기를 가린 채 남는다")
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(wasLocked: false, isLocked: true, promptShown: true)),
            .dismissPrompt,
            "재잠금인데 확인창이 남는다")
    }

    // W9 — 재하강해도 닫힌다(잠금 여부와 무관하게 '아직 안 끝났다'는 증거다).
    func testW9_promptIsStillDismissedByANewDescent() {
        XCTAssertEqual(FreediveWaterLockPolicy.decide(
            input(atSurface: false, wasLocked: true, isLocked: true, promptShown: true)),
            .dismissPrompt,
            "재하강했는데 확인창이 남는다 — 물속에서 오탭 한 번에 세션이 끝난다")
    }

    // W10 — 전수: 확인창이 떠 있는데 잠긴 조합은 **하나도 남김없이** 닫혀야 한다.
    //       이것이 '답할 수 없는 창'을 구조적으로 불가능하게 만드는 계약이다.
    func testW10_lockedAndShownAlwaysDismisses() {
        for surf in [false, true] {
            for was in [false, true] {
                XCTAssertEqual(FreediveWaterLockPolicy.decide(
                    input(atSurface: surf, wasLocked: was, isLocked: true, promptShown: true)),
                    .dismissPrompt,
                    "surf=\(surf) was=\(was)에서 잠긴 확인창이 남는다")
            }
        }
    }

    // W7 — 전수 검사: 어떤 입력 조합에서도 이 정책은 '세션 종료'를 직접 결정하지 않는다.
    //      결정은 오직 다이버의 탭이다. 여기서 나올 수 있는 값은 none/show/dismiss 뿐이며,
    //      그 자체로 세션을 끝내는 값은 존재하지 않는다(타입 수준 보증 + 조합 전수 확인).
    func testW7_exhaustive_neverEndsSessionByItself() {
        var seen = Set<String>()
        for sa in [false, true] {
            for ea in [false, true] {
                for surf in [false, true] {
                    for was in [false, true] {
                        for now in [false, true] {
                            for shown in [false, true] {
                                let d = FreediveWaterLockPolicy.decide(
                                    input(sessionActive: sa, engineSessionActive: ea, atSurface: surf,
                                          wasLocked: was, isLocked: now, promptShown: shown))
                                seen.insert("\(d)")
                                // 세션이 없으면 언제나 .none
                                if !sa || !ea { XCTAssertEqual(d, .none) }
                                // showPrompt는 반드시 수면에서의 '잠김 → 풀림' 에지이며 아직 안 떠 있을 때만
                                if d == .showPrompt {
                                    XCTAssertTrue(surf && was && !now && !shown)
                                }
                                // v2.0.1 (3라운드): dismissPrompt는 확인창이 떠 있고, **재하강**이거나
                                //   **잠김**일 때. 잠긴 창은 출처와 무관하게 닫힌다(답할 수 없으므로).
                                if d == .dismissPrompt {
                                    XCTAssertTrue(shown && (!surf || now),
                                                  "잘못된 닫힘: surf=\(surf) now=\(now) shown=\(shown)")
                                }
                                // 역방향: 떠 있는데 잠겼으면 반드시 닫아야 한다(누락 금지).
                                if sa && ea && shown && now { XCTAssertEqual(d, .dismissPrompt) }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seen, ["none", "showPrompt", "dismissPrompt"],
                       "정책이 낼 수 있는 값은 세 가지뿐이어야 한다 — 세션 종료는 다이버의 탭에서만 온다")
    }
}
