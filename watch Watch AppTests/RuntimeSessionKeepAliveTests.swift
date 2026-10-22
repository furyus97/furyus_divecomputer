//
//  RuntimeSessionKeepAliveTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 전체 감사 P1) — 확장 런타임 세션 keep-alive의 소스 계약.
//
//  이 경로는 시뮬레이터로 재현할 수 없다: WKExtendedRuntimeSession의 만료·무효화는 실기기에서
//  OS가 몇 시간 뒤에 일으키는 사건이고, 시뮬레이터에는 그 스케줄러가 없다. 그래서 계약을 소스로 고정한다.
//
//  [결함 1] willExpire가 재시작을 요청했다 — **그 시점에 세션은 아직 running이다.**
//    앱당 확장 런타임 세션은 하나뿐이므로 수신자가 곧바로 start()하면 새 세션이
//    .sessionInProgress로 즉시 무효화되고, 그 델리게이트가 다시 알림을 올린다. 두 번째 알림은
//    5 s 쿨다운·분당 3회 캡에 걸려 억제되고, 그 상태로 **진짜 만료**가 오면 재시작이 이미
//    억제돼 있어 keep-alive가 사라진다. 재시작은 슬롯이 비는 didInvalidate에서만 해야 한다.
//
//  [결함 2] keep-alive 게이트가 isDiving만 봤다. Ready 모드는 워크아웃을 시작하지 않으므로
//    (v3.0 정책 — .underwaterDiving 조기 시작은 HealthKit 오염·App Review 리스크) 확장 런타임
//    세션이 **유일한** keep-alive인데, 60 s 헬스 백스톱·.inactive(AOD 진입)·.background 어디에도
//    Ready 게이트가 없었다. 배 위에서 손목을 내린 채 대기하면 세션이 죽고 복구 경로는
//    포그라운드 복귀뿐이었다 — 즉 다이버가 화면을 켜야만 살아났다.
//

import XCTest

final class RuntimeSessionKeepAliveTests: XCTestCase {

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    /// 주석을 걷어내고 공백을 한 칸으로 — 이 파일의 주석이 옛 동작을 서술하므로 코드만 본다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in src: String) -> String? {
        guard let a = src.range(of: signature),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else { return nil }
        return String(src[a.lowerBound..<e.upperBound])
    }

    // MARK: - 결함 1 — willExpire는 재시작을 요청하지 않는다

    func testWillExpireDoesNotRequestARestart() throws {
        let src = try source("DiveRuntimeSession.swift")
        let fn = compact(try XCTUnwrap(body(of: "func extendedRuntimeSessionWillExpire(", in: src)))
        XCTAssertFalse(fn.contains("NotificationCenter.default.post"),
                       """
                       willExpire가 재시작 알림을 올린다. 그 시점에 세션은 아직 running이라 새 세션은 \
                       .sessionInProgress로 즉시 무효화되고, 재시작 쿨다운·분당 캡만 소진한 채 \
                       진짜 만료 때는 억제된다 — Ready에서는 이것이 유일한 keep-alive다.
                       """)
        XCTAssertFalse(fn.contains("hasPostedRestart = true"),
                       "willExpire가 중복방지 플래그를 세우면 didInvalidate의 정상 재시작까지 삼킨다")
    }

    func testInvalidateSkipsReasonsWhereRestartCannotSucceed() throws {
        let src = try source("DiveRuntimeSession.swift")
        let fn = compact(try XCTUnwrap(body(of: "func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession, didInvalidateWith", in: src)))
        XCTAssertTrue(fn.contains("case .sessionInProgress, .resignedFrontmost:"),
                      """
                      무효화 사유를 구분하지 않는다. .sessionInProgress는 슬롯이 이미 차 있어 재시작이 \
                      다시 무효화를 부르고, .resignedFrontmost는 포그라운드 복귀 경로가 재수립한다.
                      """)
        // 재시작 알림 자체는 남아 있어야 한다 — 이 테스트가 '경고를 끄는' 방향으로 오독되지 않도록.
        XCTAssertTrue(fn.contains("NotificationCenter.default.post(name: .ExtendedRuntimeSessionExpiring"),
                      "didInvalidate가 재시작 알림을 올리지 않는다 — 진짜 만료에서 keep-alive가 사라진다")
    }

    // MARK: - 결함 2 — keep-alive 게이트는 Ready·프리다이브·hold를 포함한다

    /// Ready는 워크아웃이 없어 런타임 세션이 유일한 keep-alive다. 세 게이트 모두에 있어야 한다.
    func testKeepAliveGatesCoverReadyAndHoldNotJustDiving() throws {
        let src = compact(try source("DiveMainView.swift"))
        let gate = "isDiving || isReadyMode || freediveSessionActive || sessionController.sensorLostHoldActive"
        let n = src.components(separatedBy: gate).count - 1
        XCTAssertGreaterThanOrEqual(n, 2,
                                    """
                                    .inactive(AOD 진입)와 .background의 keep-alive 게이트가 isDiving만 본다. \
                                    Ready에서 손목을 내리면 런타임 세션이 죽고, 복구 경로는 포그라운드 복귀뿐이다 \
                                    (현재 \(n)곳).
                                    """)
        XCTAssertTrue(src.contains("if (isReadyMode || sessionController.sensorLostHoldActive), Int(Date().timeIntervalSince1970) % 60 == 0 {"),
                      "60 s 런타임 헬스 백스톱에 Ready·센서 상실 hold가 없다 — 두 상태 모두 워크아웃이 없다")
    }

    /// ensureRuntimeSessionActive 자체의 가드는 네 상태를 모두 허용해야 한다(호출부를 늘려도 내부에서 막히면 무의미).
    func testEnsureHelperItselfAllowsAllKeepAliveStates() throws {
        let src = try source("DiveMainView.swift")
        let fn = compact(try XCTUnwrap(body(of: "private func ensureRuntimeSessionActive() {", in: src)))
        for state in ["isDiving", "isReadyMode", "freediveSessionActive", "sessionController.sensorLostHoldActive"] {
            XCTAssertTrue(fn.contains(state), "ensureRuntimeSessionActive의 가드에 \(state)가 없다")
        }
    }
}
