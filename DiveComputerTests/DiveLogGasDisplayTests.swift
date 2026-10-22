//
//  DiveLogGasDisplayTests.swift
//  DiveComputerTests
//
//  v2.0.1 (감사 3라운드, F079 후속) — 로그 상세가 '모름'(0)을 측정값처럼 찍지 않는다.
//

import XCTest
@testable import DiveComputer

final class DiveLogGasDisplayTests: XCTestCase {

    func testUnknownEstimateIsNotPrintedAsAnEmptyTank() {
        // 워치가 추정 근거 없이 저장한 로그(복구 직후 크래시·요약 스텁): endBar 0, avgSAC 0.
        XCTAssertEqual(DiveLogGasDisplay.endPressureText(endBar: 0, userEntered: false), "—")
        XCTAssertEqual(DiveLogGasDisplay.gasUsedText(startBar: 200, endBar: 0, userEntered: false), "—",
                       "모름이 '200 bar를 다 썼다'로 읽힌다")
        XCTAssertEqual(DiveLogGasDisplay.averageSACText(0), "—")
    }

    func testTheSentinelMatchesTheRestOfThePhone() {
        // 공유 카드·병합·편집 프리필은 endBar > 1을 값으로 본다 — 경계가 같아야 화면마다 말이 다르지 않다.
        XCTAssertEqual(DiveLogGasDisplay.endPressureText(endBar: 1.0, userEntered: false), "—")
        XCTAssertEqual(DiveLogGasDisplay.endPressureText(endBar: 1.4, userEntered: false), "1 bar")
        XCTAssertEqual(DiveLogGasDisplay.endPressureText(endBar: 76.8, userEntered: false), "77 bar")
        XCTAssertEqual(DiveLogGasDisplay.gasUsedText(startBar: 200, endBar: 76.8, userEntered: false), "123 bar")
    }

    func testAUserEnteredZeroIsAReadingNotUnknown() {
        // SPGPressureInput은 종료 0 bar를 허용한다 — 다이버가 적은 0은 판독값이다.
        XCTAssertEqual(DiveLogGasDisplay.endPressureText(endBar: 0, userEntered: true), "0 bar")
        XCTAssertEqual(DiveLogGasDisplay.gasUsedText(startBar: 200, endBar: 0, userEntered: true), "200 bar")
    }

    func testMissingStartPressureDoesNotInventConsumption() {
        XCTAssertEqual(DiveLogGasDisplay.gasUsedText(startBar: 0, endBar: 0, userEntered: true), "—")
    }

    func testKnownSACStillShows() {
        XCTAssertEqual(DiveLogGasDisplay.averageSACText(20.9), "\(UnitConversion.decimal(20.9)) L/min")
    }

    func testDetailRowsUseTheSharedRule() throws {
        let src = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/DiveLogDetailView.swift"), encoding: .utf8)
        for call in ["value: DiveLogGasDisplay.endPressureText(log),", "value: DiveLogGasDisplay.gasUsedText(log),",
                     "value: DiveLogGasDisplay.averageSACText(log))"] {
            XCTAssertTrue(src.contains(call), "상세 화면이 공통 규칙을 거치지 않는다: \(call)")
        }
        XCTAssertFalse(src.contains("String(format: \"%.0f bar\", log.endBar)"), "종료압을 센티넬 판정 없이 직접 찍는 자리가 남았다")
        XCTAssertFalse(src.contains("max(0, log.startBar - log.endBar)"), "소모량을 센티넬 판정 없이 직접 계산하는 자리가 남았다")
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
}
