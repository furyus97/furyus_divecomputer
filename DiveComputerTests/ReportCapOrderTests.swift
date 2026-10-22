//
//  ReportCapOrderTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검 — 데이터 손실) — 리포트 50개 캡은 **다이브 날짜**로 축출한다.
//
//  결함: handleNewReport가 새 리포트를 날짜와 무관하게 `insert(at: 0)` 하고 **배열 끝**을 잘랐다(`dropFirst(50)`).
//  배열은 동기화 머지(날짜순 정렬)와 이 삽입이 섞여 순서가 보장되지 않는다. 리포트 50개인 사용자가 51번째 이전
//  다이브의 상세에서 'AI 리포트 생성'을 누르면 그 새 리포트가 맨 앞에 들어가고, 끝에 있던 **다른 다이브의 리포트**
//  (워치 샘플로 만든 실측이어도)가 툼스톤과 함께 로컬·iCloud에서 지워졌다. 다음 머지가 날짜순으로 다시 세우면 방금
//  만든 오래된 리포트가 끝으로 가서 다음 삽입 때 사라지고, 지워진 다이브는 generateMissingReports가 **합성**으로 다시
//  채운다 — 실측이 합성으로 바뀐다.
//

import XCTest
@testable import DiveComputer

final class ReportCapOrderTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func code(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private let day: TimeInterval = 86_400
    private let base = Date(timeIntervalSince1970: 1_780_000_000)

    private func report(daysAgo: Double, measured: Bool) -> DiveReport {
        DiveReport(diveDate: base.addingTimeInterval(-daysAgo * day), diveScore: 80, summary: "t",
                   stressZones: [], sacProfiles: [], riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: 18, duration: 2400, avgHR: 0, maxHR: 0,
                   depthProfile: measured ? [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)] : nil)
    }

    func testTheCapKeepsTheMostRecentDivesAndSortsByDiveDate() {
        let reports = [report(daysAgo: 3, measured: true), report(daysAgo: 1, measured: false), report(daysAgo: 2, measured: true)]
        let r = iPhoneDiveViewModel.cappedReports(reports, cap: 2)
        XCTAssertEqual(r.kept.map(\.diveDate), [base.addingTimeInterval(-1 * day), base.addingTimeInterval(-2 * day)])
        XCTAssertEqual(r.evicted.map(\.id), [reports[0].id], "가장 오래된 다이브가 축출된다")
        XCTAssertTrue(iPhoneDiveViewModel.cappedReports(reports, cap: 3).evicted.isEmpty)
    }

    /// 재현: 캡이 찬 상태에서 날짜순이 아닌 배열(최근 다이브의 실측 리포트가 끝에 있다) + 오래된 다이브의 새 리포트.
    func testGeneratingForAnOldDiveNeverEvictsAnotherDivesMeasuredReport() {
        let cap = iPhoneDiveViewModel.reportCap
        // 1…49일 전 합성 49개 + 끝에 '어제'의 실측 1개 — insert(at: 0)과 머지 정렬이 섞이면 생기는 순서.
        var existing = (2...cap).map { report(daysAgo: Double($0), measured: false) }
        let recentMeasured = report(daysAgo: 1, measured: true)
        existing.append(recentMeasured)
        XCTAssertEqual(existing.count, cap)
        let oldDive = report(daysAgo: 400, measured: false)

        // 옛 규칙이 무엇을 지웠는지 — 이 테스트의 전제(결함이 실제로 있었다)를 고정한다.
        var legacy = existing
        legacy.insert(oldDive, at: 0)
        XCTAssertEqual(Array(legacy.dropFirst(cap)).map(\.id), [recentMeasured.id],
                       "전제: 옛 규칙은 어제 다이브의 실측 리포트를 지웠다")

        let r = iPhoneDiveViewModel.cappedReports(existing + [oldDive], cap: cap)
        XCTAssertEqual(r.evicted.map(\.id), [oldDive.id], "축출은 가장 오래된 다이브 — 방금 만든 오래된 리포트 자신")
        XCTAssertTrue(r.kept.contains { $0.id == recentMeasured.id }, "최근 실측 리포트가 살아남아야 한다")
        XCTAssertEqual(r.kept.first?.id, recentMeasured.id, "날짜 내림차순 — 맨 앞은 가장 최근 다이브")
    }

    func testSameDateKeepsTheIncomingOrder() {
        let a = report(daysAgo: 1, measured: true), b = report(daysAgo: 1, measured: false)
        XCTAssertEqual(iPhoneDiveViewModel.cappedReports([a, b], cap: 5).kept.map(\.id), [a.id, b.id])
        XCTAssertEqual(iPhoneDiveViewModel.cappedReports([b, a], cap: 5).kept.map(\.id), [b.id, a.id])
    }

    /// 배선: 삽입과 세 동기화 경로가 모두 같은 규칙을 쓴다. 위치 기반 자르기는 남아 있지 않다.
    func testEveryCapSiteUsesTheDateOrderedRule() throws {
        let vm = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertFalse(vm.contains("diveReports.insert(report, at: 0)"), "날짜와 무관한 맨 앞 삽입이 돌아왔다")
        XCTAssertFalse(vm.contains("diveReports.dropFirst(50)"), "위치 기반 축출이 남아 있다")
        XCTAssertFalse(vm.contains("diveReports = Array(diveReports.prefix(50))"))
        XCTAssertTrue(vm.contains("let capped = Self.cappedReports(diveReports + [report], cap: Self.reportCap)"))
        XCTAssertEqual(vm.components(separatedBy: "let capped = Self.cappedReports(diveReports, cap: Self.reportCap)").count - 1, 3,
                       "prepareCloudSync·복구 머지·재동기화 세 경로")
        XCTAssertEqual(vm.components(separatedBy: "for evicted in capped.evicted { recordReportDeletionTombstone(for: evicted.id) }").count - 1, 4,
                       "축출분은 툼스톤을 남긴다 — 안 그러면 다음 머지에서 부활한다")
    }

    /// 윈도우 밖 로그는 생성하지 않고, 상세 화면은 버튼 대신 이유를 보인다.
    func testOldLogsGetANoteInsteadOfAGenerateButton() throws {
        let vm = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(vm.contains("guard isReportEligible(log) else {"), "generateReport(from:)가 윈도우를 확인하지 않는다")
        let detail = code(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("} else if viewModel.isReportEligible(log) {"))
        XCTAssertTrue(detail.contains("Text(String(format: \"log.ai.outside_window\".localized, iPhoneDiveViewModel.reportCap))"))
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"log.ai.outside_window\" = \"") }, loc)
            XCTAssertEqual(line.components(separatedBy: "%d").count - 1, 1, "\(loc): %d 하나")
            XCTAssertEqual(line.filter { $0 == "%" }.count, 1, loc)
        }
    }
}
