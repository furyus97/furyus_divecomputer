//
//  LogInsertionOrderTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — 새 로그는 다이브 날짜 순서대로 들어간다.
//
//  결함: addDiveLog가 날짜와 무관하게 `logs.insert(log, at: 0)` 했다. 워치가 밀린 다이브를 재전송하거나 오래된
//  로그가 늦게 도착하면 그 로그가 맨 위에 서서, 투데이 '마지막 다이빙' 히어로가 옛 다이빙을 보이고 로그북 순서가
//  어긋났다(정렬은 동기화 머지에서만 일어났다).
//

import XCTest
@testable import DiveComputer

final class LogInsertionOrderTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private func d(_ hoursAgo: Double) -> Date { t0.addingTimeInterval(-hoursAgo * 3600) }

    func testANewestDiveGoesFirst() {
        XCTAssertEqual(iPhoneDiveViewModel.insertionIndex(for: d(0), in: [d(1), d(5), d(9)]), 0)
    }

    /// 재현: 백로그로 늦게 온 **어제** 다이브는 오늘 다이브들 뒤, 더 오래된 것 앞에 선다.
    func testALateArrivingOlderDiveKeepsDateOrder() {
        let existing = [d(1), d(3), d(30), d(50)]
        XCTAssertEqual(iPhoneDiveViewModel.insertionIndex(for: d(24), in: existing), 2)
        XCTAssertEqual(iPhoneDiveViewModel.insertionIndex(for: d(100), in: existing), 4, "가장 오래된 것은 맨 뒤")
        XCTAssertEqual(iPhoneDiveViewModel.insertionIndex(for: d(1), in: existing), 0, "같은 날짜는 기존 것 앞")
        XCTAssertEqual(iPhoneDiveViewModel.insertionIndex(for: d(0), in: []), 0)
    }

    func testAddDiveLogUsesTheOrderedInsert() throws {
        let vm = try source("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertFalse(vm.contains("logs.insert(log, at: 0)"), "날짜와 무관한 맨 앞 삽입이 돌아왔다")
        XCTAssertTrue(vm.contains("logs.insert(log, at: Self.insertionIndex(for: log.date, in: logs.map(\\.date)))"))
    }
}
