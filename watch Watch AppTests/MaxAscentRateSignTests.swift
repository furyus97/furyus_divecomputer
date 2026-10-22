//
//  MaxAscentRateSignTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사 2라운드) — 로그의 "최대 상승"이 실제로 상승이어야 한다.
//
//  저장 경로가 `abs($0.ascentRate * 60).max()`로 최대치를 뽑았다. 그런데 부호 규약은 명시돼 있다 —
//  AlarmEngine.AlarmInput.ascentRate 선언 주석: "음수 = 상승, 양수 = 하강".
//  다이버는 훈련상 천천히 올라오고(≤9~18 m/min) 하강은 그보다 훨씬 빠르므로, abs().max()는
//  사실상 **최대 하강속도**를 돌려줬다. 그 값이 로그의 "최대 상승"으로 저장돼 아이폰 상세와
//  CloudKit까지 갔다 — 다이버가 '내가 너무 빨리 올라왔나'를 확인하는 바로 그 숫자다.
//

import XCTest
@testable import watch_Watch_App

final class MaxAscentRateSignTests: XCTestCase {

    /// 저장 경로와 같은 식(수정 후).
    private func maxAscent(fromMps rates: [Double]) -> Double {
        rates.map { max(0.0, -($0 * 60)) }.max() ?? 0.0
    }
    /// 수정 전 식 — 대조용.
    private func legacyMaxAscent(fromMps rates: [Double]) -> Double {
        rates.map { abs($0 * 60) }.max() ?? 0.0
    }

    /// M1. 하강이 상승보다 빠른 전형적 프로파일에서 두 식이 갈린다(결함의 실체).
    func testM1_fastDescentNoLongerReportedAsAscent() {
        // 하강 0.5 m/s(=30 m/min), 상승 0.15 m/s(=9 m/min) — 부호 규약대로 하강은 양수.
        let profile = [0.5, 0.42, 0.0, -0.15, -0.12, -0.05]
        XCTAssertEqual(maxAscent(fromMps: profile), 9.0, accuracy: 0.01,
                       "최대 상승이 실제 상승분(9 m/min)이어야 한다")
        XCTAssertEqual(legacyMaxAscent(fromMps: profile), 30.0, accuracy: 0.01,
                       "수정 전 식이 하강 30 m/min을 돌려준다는 전제가 바뀌었다면 재검토할 것")
    }

    /// M2. 상승이 전혀 없는 프로파일은 0이어야 한다(하강값이 새어 들어오면 안 된다).
    func testM2_descentOnlyProfileReportsZero() {
        XCTAssertEqual(maxAscent(fromMps: [0.3, 0.6, 0.2]), 0.0, accuracy: 0.001,
                       "하강만 있는 구간에서 '최대 상승'이 0이 아니다")
    }

    /// M3. 빈 배열은 0.
    func testM3_emptyIsZero() {
        XCTAssertEqual(maxAscent(fromMps: []), 0.0, accuracy: 0.001)
    }

    /// M4. 저장 경로가 실제로 이 식을 쓰는지, 그리고 부호 규약이 유지되는지 소스로 고정.
    func testM4_saveSiteUsesTheDirectionalFormulaAndTheConventionHolds() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let main = try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                              encoding: .utf8)
        XCTAssertTrue(main.contains("let maxAscent = allSamples.map { max(0.0, -($0.ascentRate * 60)) }.max() ?? 0.0"),
                      "저장 경로가 방향을 살린 식을 쓰지 않는다")
        XCTAssertFalse(main.contains("allSamples.map { abs($0.ascentRate * 60) }"),
                       "abs()로 방향을 지우는 옛 식이 남아 있다")
        let alarm = try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/AlarmEngine.swift"),
                               encoding: .utf8)
        XCTAssertTrue(alarm.contains("음수 = 상승, 양수 = 하강"),
                      "부호 규약 선언이 바뀌었다 — M1의 전제를 재검토할 것")
    }
}
