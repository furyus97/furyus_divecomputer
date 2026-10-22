//
//  RenewalHomeParityTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09 리뉴얼 parity) — 레거시 홈(ImprovedHomeView)과 리뉴얼 Today(TodayView)가 '점수 추세'와
//  '다이빙 위치 지도'를 같은 뷰·같은 표시 조건으로 쓴다는 것을 고정한다.
//
//  왜: Release에서 UIRenewal.phase2TodayIA를 켜면 홈이 Today로 바뀐다. Today에는 두 섹션이 없었고,
//  제안서 어디에도 '뺀다'는 결정이 없었다 — 업데이트한 사용자에게서 기능이 조용히 사라지는 경로였다.
//  두 화면이 각자 사본을 갖기 시작하면 한쪽만 고쳐지는 일이 반드시 생긴다(로그 상세/목록의
//  freediveUsesDepth가 실제로 그랬다). 그래서 뷰와 표시 조건은 HomeSharedSections 한 곳에만 둔다.
//

import XCTest
@testable import DiveComputer

final class RenewalHomeParityTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다 — 주석 속 문장이 단언을 통과시키지 못하게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func report(score: Int, measured: Bool) -> DiveReport {
        DiveReport(
            diveDate: Date(timeIntervalSince1970: 1_780_000_000),
            diveScore: score,
            summary: "t",
            stressZones: [],
            sacProfiles: [],
            riskTimeline: [],
            recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 18.5, duration: 2400, avgHR: 0, maxHR: 0,
            depthProfile: measured ? [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)] : nil
        )
    }

    private func log(entry: DiveCoordinate?, depth: Double = 18, temp: Double? = 24,
                     date: Date = Date(timeIntervalSince1970: 1_780_000_000)) -> DiveLog {
        DiveLog(date: date, maxDepth: depth, avgDepth: 12, duration: 2_400, avgSAC: 17,
                startBar: 200, endBar: 70, tankConfig: TankConfig(),
                entryPoint: entry, waterTempAvg: temp, diveMode: .scuba)
    }

    // MARK: - 표시 조건 (동작)

    /// 추세는 실측 리포트 3건부터 — 2건이면 선 하나라 추세가 아니다. 경계를 양쪽에서 고정한다.
    func testTrendIsVisibleFromThreeMeasuredReports() {
        XCTAssertFalse(HomeScoreTrendSection.isVisible([]))
        XCTAssertFalse(HomeScoreTrendSection.isVisible([report(score: 90, measured: true), report(score: 80, measured: true)]))
        XCTAssertTrue(HomeScoreTrendSection.isVisible([report(score: 90, measured: true), report(score: 80, measured: true),
                                                       report(score: 70, measured: true)]))
    }

    /// 합성 리포트(실측 프로파일 없음)는 세지 않는다 — 합성 3건으로 추세 차트가 열리면 지어낸 점수의 그래프가 된다.
    func testSyntheticReportsDoNotOpenTheTrend() {
        let synthetic = (0..<5).map { _ in report(score: 88, measured: false) }
        XCTAssertFalse(HomeScoreTrendSection.isVisible(synthetic))
        XCTAssertFalse(HomeScoreTrendSection.isVisible(synthetic + [report(score: 90, measured: true), report(score: 80, measured: true)]))
        XCTAssertTrue(HomeScoreTrendSection.isVisible(synthetic + [report(score: 90, measured: true), report(score: 80, measured: true),
                                                                   report(score: 70, measured: true)]))
    }

    /// 지도 핀은 입수 좌표가 있는 로그만, 값은 그 로그의 것 그대로.
    func testMapLocationsKeepOnlyLogsWithAnEntryPoint() throws {
        let jeju = DiveCoordinate(latitude: 33.24, longitude: 126.56)
        let withPoint = log(entry: jeju, depth: 27.5, temp: 19)
        let logs = [log(entry: nil), withPoint, log(entry: nil)]
        let items = HomeDiveMapSection.locations(from: logs)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.id, withPoint.id)
        XCTAssertEqual(item.coordinate.latitude, 33.24, accuracy: 1e-9)
        XCTAssertEqual(item.coordinate.longitude, 126.56, accuracy: 1e-9)
        XCTAssertEqual(item.depth, 27.5)
        XCTAssertEqual(item.temp, 19)
        XCTAssertEqual(item.date, withPoint.date)
    }

    /// 표시 조건(hasLocations)과 핀 목록(locations)이 어긋나면 빈 지도가 뜨거나 핀이 있는데 지도가 없다.
    func testMapVisibilityAgreesWithThePinList() {
        let point = DiveCoordinate(latitude: 1, longitude: 2)
        let cases: [[DiveLog]] = [[], [log(entry: nil)], [log(entry: point)], [log(entry: nil), log(entry: point)],
                                  [log(entry: nil), log(entry: nil)]]
        for logs in cases {
            XCTAssertEqual(HomeDiveMapSection.hasLocations(logs), !HomeDiveMapSection.locations(from: logs).isEmpty,
                           "logs=\(logs.map { $0.entryPoint != nil })")
        }
    }

    // MARK: - 두 홈 화면의 배선 (소스)

    /// 두 화면 모두 공용 뷰를 공용 조건으로 부른다 — 조건을 호출부에 다시 풀어 쓰면 한쪽만 바뀐다.
    func testBothHomesRenderTheSharedSectionsBehindTheSharedConditions() throws {
        for path in ["DiveComputer/ImprovedHomeView.swift", "DiveComputer/TodayView.swift"] {
            let s = compact(try source(path))
            XCTAssertTrue(s.contains("if HomeScoreTrendSection.isVisible(viewModel.diveReports) { HomeScoreTrendSection(viewModel: viewModel) }"),
                          "\(path): 추세 섹션이 공용 조건 뒤에 없다")
            XCTAssertTrue(s.contains("if HomeDiveMapSection.hasLocations(viewModel.logs) { HomeDiveMapSection(viewModel: viewModel) }"),
                          "\(path): 지도 섹션이 공용 조건 뒤에 없다")
        }
    }

    /// 어느 쪽도 자기 사본을 다시 갖지 않는다(차트·지도를 직접 그리거나 조건을 직접 계산하지 않는다).
    func testNeitherHomeKeepsAPrivateCopy() throws {
        for path in ["DiveComputer/ImprovedHomeView.swift", "DiveComputer/TodayView.swift"] {
            let s = compact(try source(path))
            for forbidden in ["var trendSection", "func trendChart", "var mapSection", "var diveMapLocations",
                              "Chart {", "Map(initialPosition", "struct DiveMapLocationItem",
                              "scoringReports(viewModel.diveReports).count >= 3"] {
                XCTAssertFalse(s.contains(forbidden), "\(path): '\(forbidden)' — 사본이 돌아왔다. HomeSharedSections를 쓸 것")
            }
        }
    }

    /// 공용 파일이 실제로 그 뷰들을 정의하고, 표시 조건이 정책 단일 소스(DiveReportPolicy)를 거친다.
    func testTheSharedFileOwnsTheViewsAndUsesTheReportPolicy() throws {
        let s = compact(try source("DiveComputer/HomeSharedSections.swift"))
        XCTAssertTrue(s.contains("struct HomeScoreTrendSection: View"))
        XCTAssertTrue(s.contains("struct HomeDiveMapSection: View"))
        XCTAssertTrue(s.contains("struct DiveMapLocationItem: Identifiable"))
        XCTAssertTrue(s.contains("static func isVisible(_ reports: [DiveReport]) -> Bool { DiveReportPolicy.scoringReports(reports).count >= 3 }"))
        // 차트 입력도 합성 제외 — 조건만 거르고 그래프에는 합성이 섞이면 의미가 없다.
        XCTAssertTrue(s.contains("DiveReportPolicy.scoringReports(Array(DiveReportPolicy.byDiveDateDescending(viewModel.diveReports).prefix(20)))"))   // v2.1: 날짜순 정렬 후
        // 단위는 저장값(미터/섭씨)을 표시 단위로 — 직접 포맷 금지(CLAUDE.md 단위 규칙).
        XCTAssertTrue(s.contains("UnitConversion.formatDepth(location.depth, unit: viewModel.settings.depthUnit, fractionDigits: 0)"))
        XCTAssertFalse(s.contains("String(format: \"%.1fm\""))
    }
}
