//
//  SummaryFormatContractTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09-06) — 요약 문장의 포맷 지정자와 인자 타입을 고정한다.
//
//  이 테스트가 존재하는 이유는 이 세션에서 실제로 만든 회귀다.
//  `analysis.stress.hr_spike` 를 "%d<단위>" → "%@" 로 바꾸면서 호출부를 **두 곳 중 한 곳만** 고쳤다.
//  놓친 쪽(DiveReport.localizedScubaSummary)이 하필 **화면에 그려지는 경로**였다 —
//  표시부 4곳(ImprovedHomeView, DiveReportView ×2, DiveLogDetailView)이 전부
//  `report.localizedSummary` 를 읽고, 고쳤던 `report.summary`(영속본)는 어디에서도 읽지 않는다.
//  Swift의 String(format:)에 %@ 로 Int를 넘기면 포인터로 재해석돼 쓰레기 값이나 크래시가 된다.
//
//  컴파일러는 String(format:)의 가변인자를 검사하지 않으므로 소스를 텍스트로 읽어 고정한다
//  (CloudKitSchemaParityTests / SafetyDisclaimerVersionParityTests와 같은 방식).
//

import XCTest
@testable import DiveComputer

final class SummaryFormatContractTests: XCTestCase {

    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(
                atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// S1: 14개 로케일 전부에서 hr_spike 가 %@ 하나만 갖는다.
    ///     하나라도 %d 가 남으면 코드가 넘기는 String과 어긋난다.
    func testHrSpikeUsesStringSpecifierInEveryLocale() throws {
        let locales = ["de","en","es","fr","it","ja","ko","nl","pl","pt-BR","ru","tr","zh-Hans","zh-Hant"]
        for loc in locales {
            let src = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            guard let line = src.split(separator: "\n").first(where: { $0.contains("\"analysis.stress.hr_spike\"") })
            else { XCTFail("\(loc): analysis.stress.hr_spike 키가 없다"); continue }
            let value = String(line)
            XCTAssertTrue(value.contains("%@"), "\(loc): hr_spike 에 %@ 가 없다 — 코드는 String을 넘긴다: \(value)")
            XCTAssertFalse(value.contains("%d"), """
                \(loc): hr_spike 에 %d 가 남아 있다. 코드는 String(단위 포함)을 넘기므로 \
                포맷이 어긋나 쓰레기 값이나 크래시가 된다: \(value)
                """)
            // 지정자는 정확히 하나여야 한다(인자도 하나만 넘긴다)
            let specs = value.components(separatedBy: "%").count - 1
            XCTAssertEqual(specs, 1, "\(loc): hr_spike 의 포맷 지정자가 1개가 아니다(\(specs)): \(value)")
        }
    }

    /// S2: hr_spike 를 쓰는 **모든** 호출부가 String을 넘긴다.
    ///     Int 변수를 넘기는 호출부가 하나라도 있으면 실패한다 — 이번에 놓쳤던 것이 정확히 그것이다.
    func testEveryHrSpikeCallSitePassesAString() throws {
        let src = try source("DiveComputer/DiveAnalytics.swift")
        let lines = src.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var sites = 0
        for (i, line) in lines.enumerated() where line.contains("\"analysis.stress.hr_spike\".localized") {
            sites += 1
            // 호출부가 넘기는 인자 이름을 뽑는다: String(format: "…".localized, <arg>)
            guard let comma = line.range(of: ".localized,") else {
                XCTFail("DiveAnalytics.swift:\(i+1) — hr_spike 호출부의 인자를 읽지 못했다: \(line.trimmingCharacters(in: .whitespaces))")
                continue
            }
            let arg = line[comma.upperBound...]
                .trimmingCharacters(in: CharacterSet(charactersIn: " )"))
            XCTAssertTrue(arg.hasSuffix("Text"), """
                DiveAnalytics.swift:\(i+1) — hr_spike 에 '\(arg)' 를 넘긴다. \
                문자열은 %@ 이므로 인자는 단위를 포함한 **String**(…Text)이어야 한다. \
                Int를 넘기면 포인터로 재해석돼 쓰레기 값이나 크래시가 된다.
                """)
        }
        XCTAssertEqual(sites, 2, """
            hr_spike 호출부가 2개가 아니라 \(sites)개다. \
            (영속본 generateSummary + 표시본 localizedScubaSummary) \
            호출부를 추가/삭제했다면 이 테스트도 함께 갱신하라.
            """)
    }

    /// S3: 화면에 그려지는 것은 localizedSummary 다 — 영속본 summary 를 직접 그리는 뷰가 생기면 실패한다.
    ///     (영속본은 생성 시점 언어·단위로 굳어 있어 표시에 쓰면 안 된다.)
    func testViewsRenderLocalizedSummaryNotPersisted() throws {
        for file in ["DiveComputer/ImprovedHomeView.swift",
                     "DiveComputer/DiveReportView.swift",
                     "DiveComputer/DiveLogDetailView.swift"] {
            let src = try source(file)
            XCTAssertFalse(src.contains("Text(report.summary)"), """
                \(file) 이 영속본 report.summary 를 직접 그린다. \
                영속본은 리포트 생성 시점의 언어·단위로 굳어 있다 — 표시는 localizedSummary 를 써야 한다.
                """)
        }
    }
}
