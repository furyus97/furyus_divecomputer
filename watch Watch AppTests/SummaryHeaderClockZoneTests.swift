//
//  SummaryHeaderClockZoneTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 워치 디자인 점검) — 다이브 요약 화면의 제목이 시스템 시계 밑으로 들어가지 않는다.
//
//  결함: 제목이 가운데 정렬이라 영어 'DIVE COMPLETE'의 마지막 글자가 시계(x 150..193, y 8..28)에 덮였다. 시계는 앱이
//  그 위에 그릴 수 없는 영역이다. 한국어 '다이브 완료'는 짧아서 드러나지 않았고, 실제 다이브를 영어로 돌린 캡처에서 나왔다.
//  폭은 FreediveCompactLabelTests와 같은 방식으로 **실측**한다(em 근사 금지): 워치 런타임의 UIFont + 자간.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class SummaryHeaderClockZoneTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func width(_ s: String, scale: CGFloat = 1) -> CGFloat {
        let font = UIFont.systemFont(ofSize: DiveSummaryHeader.fontSize * scale, weight: .black)
        return (s as NSString).size(withAttributes: [.font: font, .kern: DiveSummaryHeader.tracking * scale]).width
    }

    func testTheTitleBoxEndsLeftOfTheClock() {
        XCTAssertLessThanOrEqual(DiveSummaryHeader.leadingInset + DiveSummaryHeader.titleWidth, 150, "제목 상자가 시계 영역(x 150~)으로 들어간다")
        XCTAssertGreaterThanOrEqual(DiveSummaryHeader.fontSize * DiveSummaryHeader.minimumScale, 8, "축소 바닥이 8pt 아래다")
    }

    /// 14개 언어: 두 줄 안에 **잘림 없이** 들어간다 — 가장 긴 단어가 한 줄 폭에 들어가고(축소 바닥에서), 단어들을 두 줄로
    /// 나눴을 때 긴 쪽 줄이 폭에 들어간다.
    func testEveryLocaleFitsInTwoLinesWithoutTruncation() throws {
        let budget = DiveSummaryHeader.titleWidth
        let floor = DiveSummaryHeader.minimumScale
        for loc in Self.locales {
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"label.dive_complete\" = \"") }, "\(loc)")
            let title = String(line.dropFirst("\"label.dive_complete\" = \"".count).dropLast(2))
            if width(title) <= budget { continue }                       // 한 줄
            let words = title.split(separator: " ").map(String.init)
            XCTAssertGreaterThan(words.count, 1, "\(loc): '\(title)'는 한 단어인데 한 줄에 안 들어간다(\(width(title))pt > \(budget)pt)")
            // 가능한 모든 두 줄 나눔 중 가장 좋은 것
            let best = (1..<max(words.count, 2)).map { i -> CGFloat in
                max(width(words[..<i].joined(separator: " "), scale: floor), width(words[i...].joined(separator: " "), scale: floor))
            }.min() ?? .infinity
            XCTAssertLessThanOrEqual(best, budget, "\(loc): '\(title)' — 두 줄로 나눠도 \(best)pt > \(budget)pt(축소 바닥 \(floor))")
        }
    }

    func testTheViewUsesTheSharedBudgetAndIsLeftAligned() throws {
        let s = try source("watch Watch App/DiveMainView.swift")
            .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        XCTAssertTrue(s.contains("Text(\"label.dive_complete\".localized) .font(.system(size: DiveSummaryHeader.fontSize, weight: .black))"))
        XCTAssertTrue(s.contains(".lineLimit(2) .minimumScaleFactor(DiveSummaryHeader.minimumScale) .multilineTextAlignment(.leading)"))
        XCTAssertTrue(s.contains(".frame(width: DiveSummaryHeader.titleWidth, alignment: .leading) .frame(maxWidth: .infinity, alignment: .leading) .padding(.leading, DiveSummaryHeader.leadingInset)"),
                      "요약 제목이 시계 왼쪽 폭에 묶여 있지 않다")
    }
}
