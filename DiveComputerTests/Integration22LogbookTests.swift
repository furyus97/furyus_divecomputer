//
//  Integration22LogbookTests.swift
//  DiveComputerTests
//
//  2.2 통합(레인 A × 레인 F): 로그북 한 화면에 두 레인이 섹션을 붙였다 — 레인 F의 '여행' 보기와 레인 A의 가져온 다이브 섹션.
//  각 레인의 테스트는 자기 조합만 봤고, 합쳐진 뒤 두 결함이 남았다.
//  (1) 여행 보기에서 가져온 다이브에만 맞는 검색어를 치면 돋보기 '결과 없음' 바로 아래에 그 결과가 떴다
//      (레인 A의 '결과 없음' 게이트는 '모든 다이브' 분기에만 있었다).
//  (2) 여행 보기에서 로그를 모두 지우고 가져온 다이브만 남으면, 모드 선택기(로그가 있을 때만 그려진다)가 사라진 채
//      '여행'에 갇혔다.
//

import XCTest
@testable import DiveComputer

final class Integration22LogbookTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 — 주석이 인용한 코드가 계약 검사를 속이지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - (1) '결과 없음'과 다른 섹션의 결과는 동시에 뜨지 않는다

    func testTripsNoResultsStateYieldsToResultsShownElsewhere() {
        // 맞는 여행 수 × 다른 섹션의 결과 — '결과 없음'은 둘 다 없을 때만.
        XCTAssertTrue(TripListSections.showsNoResults(visibleTripCount: 0, otherSectionHasResults: false))
        XCTAssertFalse(TripListSections.showsNoResults(visibleTripCount: 0, otherSectionHasResults: true),
                       "가져온 다이브가 검색어와 맞으면 그 섹션 위에 '결과 없음'을 그리지 않는다")
        XCTAssertFalse(TripListSections.showsNoResults(visibleTripCount: 1, otherSectionHasResults: false))
        XCTAssertFalse(TripListSections.showsNoResults(visibleTripCount: 3, otherSectionHasResults: true))
    }

    func testBothLogbookModesUseTheSameImportedMatchGate() throws {
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        // 한 번 계산한 값을 두 분기가 같이 쓴다 — 분기마다 따로 계산하면 한쪽만 고쳐지는 일이 다시 생긴다.
        XCTAssertEqual(list.components(separatedBy: "ImportedDiveLogbookSection.hasMatches(").count - 1, 1,
                       "가져온 다이브의 검색 일치 판정은 로그북에서 한 번만")
        XCTAssertTrue(list.contains("let importedMatches = ImportedDiveLogbookSection.hasMatches(viewModel, searchText: searchText)"))
        XCTAssertTrue(list.contains("TripListSections(viewModel: viewModel, searchText: searchText) .noResultsHidden(when: importedMatches)"),
                      "여행 보기도 가져온 다이브의 결과를 보고 '결과 없음'을 숨긴다")
        XCTAssertTrue(list.contains("} else if filteredLogs.isEmpty && !importedMatches {"),
                      "'모든 다이브' 보기의 게이트(레인 A)는 그대로")
        // 가져온 다이브 섹션은 두 보기 모두의 끝에 조건 없이 붙는다 — 그래서 게이트가 두 보기 모두에 필요하다.
        let sectionAt = try XCTUnwrap(list.range(of: "ImportedDiveLogbookSection(viewModel: viewModel, searchText: searchText)"))
        let tripsAt = try XCTUnwrap(list.range(of: "TripListSections(viewModel: viewModel, searchText: searchText)"))
        XCTAssertLessThan(tripsAt.lowerBound, sectionAt.lowerBound)

        let trips = compact(try source("DiveComputer/TripViews.swift"))
        XCTAssertTrue(trips.contains("if Self.showsNoResults(visibleTripCount: visible.count, otherSectionHasResults: otherSectionHasResults) {"),
                      "여행 섹션의 '결과 없음'은 순수 판정 하나를 거친다")
        XCTAssertFalse(trips.contains("if visible.isEmpty {"), "다른 섹션을 보지 않는 옛 판정이 남아 있다")
        XCTAssertTrue(trips.contains("copy.otherSectionHasResults = otherSectionHasResults"),
                      "수식어가 실제로 값을 넘긴다")
    }

    // MARK: - (2) 로그가 없으면 '여행' 보기에 남지 않는다

    func testLogbookLeavesTripsModeWhenItsOwnLogsAreGone() throws {
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(list.contains(".onChange(of: viewModel.logs.isEmpty, initial: true) { _, isEmpty in if isEmpty && logbookMode != .allDives { logbookMode = .allDives } }"),
                      "로그가 0개가 되면(전체 삭제·계정 정리) '모든 다이브'로 돌아간다 — 모드 선택기가 사라지기 때문")
        // 전제: 선택기는 로그가 있을 때만 그려진다. 이 전제가 바뀌면 위의 되돌림도 다시 봐야 한다.
        // v2.2 (io — 의도적 갱신, 오너 결정 §7): 부제·통계 요약은 가져온 다이브만 있어도 보이게 선택기와 떨어졌다.
        //   전제(선택기 = 이 앱의 로그가 있을 때만)는 그대로다 — 그 조건을 직접 고정한다.
        XCTAssertTrue(list.contains("if !viewModel.logs.isEmpty { LogbookModePicker(mode: $logbookMode)"))
        XCTAssertTrue(list.contains("if viewModel.totalDives > 0 { Text(headerSubtitle)"))
    }
}
