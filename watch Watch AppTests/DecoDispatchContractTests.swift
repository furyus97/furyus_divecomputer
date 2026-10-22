//
//  DecoDispatchContractTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 감압 계산 오프로드의 **동시성 규약** 잠금.
//
//  왜 소스 검사인가: 이 규약은 세 디스패치 지점에 **복제**돼 있고(정상 틱 / 갭 보상 /
//  프리다이브 조직 회계), 셋 다 SwiftUI View의 private 메서드 안이라 테스트가 호출할 수 없다.
//  복제된 규약은 한 곳만 고쳐지고 나머지가 남는 방식으로 깨진다 — 그 실패가 조용하다는 것이
//  문제다(조직 이중가산 또는 로딩 유실 → NDL/비행금지가 틀리는데 화면은 정상으로 보인다).
//
//  규약(코드 주석에 흩어져 있던 것을 실행 가능한 형태로):
//   D1. `decoGeneration += 1` 직후에 그 시점 값을 캡처한다(`let capturedGen = decoGeneration`).
//       캡처가 빠지면 stale 판정 자체가 불가능해진다.
//   D2. 엔진 결과를 적용하는 모든 비동기 클로저는 `guard capturedGen == decoGeneration`을 갖는다.
//       이것이 갭 보상과 정상 틱이 경합할 때 늦은 결과가 이른 결과를 덮어쓰지 못하게 하는 유일한 장치다.
//   D3. `decoTasksInFlight -= 1`은 그 가드보다 **먼저** 실행된다.
//       가드에서 return하면서 카운터를 안 되돌리면 in-flight가 영구히 0이 아니게 되어
//       이후 모든 정상 디스패치가 막힌다(조직 동결 = 감압 과소 = 비보수).
//   D4. 이 규약이 쓰는 네 상태(decoGeneration / decoTasksInFlight / lastTissueAdvanceTime /
//       pendingLoadDepthMax)는 **DiveViewModel이 소유**한다. 세 지점이 공유하므로
//       어느 한쪽(예: 코디네이터)이 자기 사본을 가지면 규약이 즉시 깨진다.
//

import XCTest

final class DecoDispatchContractTests: XCTestCase {

    private func diveMainViewSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    // MARK: - D1: 증가 직후 캡처

    func testEveryGenerationBumpIsImmediatelyCaptured() throws {
        let lines = try diveMainViewSource().components(separatedBy: "\n")
        var bumps = 0
        for (i, line) in lines.enumerated() where line.contains("decoGeneration += 1") {
            bumps += 1
            let next = (i + 1 < lines.count) ? lines[i + 1] : ""
            XCTAssertTrue(next.contains("let capturedGen = decoGeneration"),
                          "L\(i + 1): decoGeneration을 올린 직후 캡처하지 않는다 — "
                          + "stale 판정이 불가능해진다. 다음 줄: \(next.trimmingCharacters(in: .whitespaces))")
        }
        XCTAssertEqual(bumps, 4,
                       "감압 디스패치 지점은 넷이어야 한다(정상 틱·갭 보상·프리다이브·센서 상실 hold 종료). "
                       + "늘었다면 새 지점도 이 규약을 따르는지 확인하고 이 숫자를 갱신할 것. 현재 \(bumps)개")
    }

    // MARK: - D2 / D3: 가드 존재와 카운터 되돌림 순서

    func testEveryDispatchGuardsOnGenerationAndRestoresCounterFirst() throws {
        let src = try diveMainViewSource()
        let guards = src.components(separatedBy: "guard capturedGen == decoGeneration").count - 1
        XCTAssertEqual(guards, 4,
                       "generation 가드가 디스패치 지점 수(4)와 다르다 — 한 곳이 빠지면 "
                       + "늦게 도착한 결과가 갭 보상 결과를 덮어써 N₂ 로딩이 폐기된다. 현재 \(guards)개")

        // 각 가드 바로 앞에 카운터 되돌림이 있는지 (D3)
        let lines = src.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() where line.contains("guard capturedGen == decoGeneration") {
            let window = lines[max(0, i - 3)..<i].joined(separator: "\n")
            XCTAssertTrue(window.contains("decoTasksInFlight -= 1"),
                          "L\(i + 1): generation 가드보다 먼저 decoTasksInFlight를 되돌리지 않는다. "
                          + "가드에서 return하면 카운터가 영구히 0이 아니게 되어 이후 모든 감압 "
                          + "디스패치가 막힌다(조직 동결 = 감압 과소 = 비보수 방향).")
        }
    }

    // MARK: - D4: 공유 상태의 소유권

    func testSharedDispatchStateIsOwnedByTheViewModel() throws {
        let view = try diveMainViewSource()
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let vm = try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveViewModel.swift"),
                            encoding: .utf8)

        for name in ["decoGeneration", "decoTasksInFlight", "lastTissueAdvanceTime", "pendingLoadDepthMax"] {
            XCTAssertTrue(vm.contains("var \(name)"),
                          "\(name)이 DiveViewModel에 없다 — 세 디스패치 지점이 공유하는 상태이므로 "
                          + "단일 소유자가 필요하다")
            XCTAssertFalse(view.contains("@State private var \(name)"),
                           "\(name)이 뷰 로컬 @State로 되돌아갔다 — 코디네이터 추출 시 사본이 갈라져 "
                           + "generation 가드가 조용히 무력화된다")
            XCTAssertTrue(view.contains("private var \(name)") && view.contains("vm.\(name)"),
                          "뷰의 \(name) 접근자가 vm으로 위임하지 않는다")
        }
    }
}
