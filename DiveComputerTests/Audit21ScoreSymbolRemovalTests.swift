//
//  Audit21ScoreSymbolRemovalTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-23, 오너 지시 "점수 아래 점들은 디자인적으로 이상하다 — 지우는 게 좋겠다").
//
//  등급 기호(●▲◆✕ — `DiveScoreLabel.symbolName`)를 점수 원·목록 pill·상세 링에서 전부 뺐고 헬퍼도 삭제했다.
//  v2.0 감사가 요구한 것은 '등급이 **색으로만** 전달되지 않을 것'이다 — 그 요구는 남은 두 채널이 충족한다:
//   · 화면: 히어로·홈은 등급 **문구**(Excellent/우수 …), 목록 pill·상세 링은 점수 **숫자**(등급은 숫자에서 나온다).
//   · VoiceOver: 세 곳 모두 라벨에 등급 문구가 들어간다.
//  이 테스트는 기호가 돌아오지 않는 것과, 두 채널이 남아 있는 것을 같이 고정한다.
//

import XCTest
@testable import DiveComputer

final class Audit21ScoreSymbolRemovalTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let scoreSurfaces = [
        "DiveComputer/DiveReportView.swift",        // 리포트 히어로 · 목록 카드
        "DiveComputer/DiveLogListView.swift",       // 로그북 행 pill
        "DiveComputer/DiveLogDetailView.swift",     // 상세 AI 카드 링
        "DiveComputer/TodayView.swift",             // 투데이 AI 카드
        "DiveComputer/ImprovedHomeView.swift",      // 레거시 홈(-uirLegacy)
        "DiveComputer/AIAnalyticsTabView.swift",    // 미리보기 전용 대시보드
        "DiveComputer/DiveDesignSystem.swift",      // 헬퍼 정의부
    ]

    func testTheGradeSymbolIsGoneEverywhere() throws {
        for path in Self.scoreSurfaces {
            let s = compact(try source(path))
            XCTAssertFalse(s.contains("DiveScoreLabel.symbolName"), "\(path): 등급 기호가 돌아왔다")
            XCTAssertFalse(s.contains("symbolName(for:"), "\(path): 헬퍼가 되살아났다")
        }
    }

    /// 헬퍼 이름만 막으면 `Image(systemName: "circle.fill")`로 같은 점이 돌아온다 — 점수 칸 자체에 기호를 금지한다.
    func testNoSymbolGlyphSitsInsideTheScoreSurfaces() throws {
        let blocks: [(String, String, String)] = [
            ("DiveComputer/DiveLogListView.swift", "private var scorePill: some View {", ".fixedSize() }"),
            ("DiveComputer/DiveReportView.swift", "private var scoreHero: some View {", "Text(\"dive_score.disclaimer\".localized)"),
            ("DiveComputer/DiveLogDetailView.swift", "Circle() .trim(from: 0, to: CGFloat(report.diveScore) / 100)", ".accessibilityElement(children: .ignore)"),
        ]
        for (path, from, to) in blocks {
            let s = compact(try source(path))
            let a = try XCTUnwrap(s.range(of: from), "\(path): 시작 앵커 없음")
            let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "\(path): 끝 앵커 없음")
            let block = String(s[a.upperBound..<b.lowerBound])
            XCTAssertFalse(block.contains("Image(systemName:"), "\(path): 점수 칸에 기호 글리프가 다시 들어왔다 — \(block.prefix(200))")
        }
    }

    /// 색 말고 다른 채널이 남아 있다 — 화면의 문구 또는 숫자, 그리고 VoiceOver의 등급 문구.
    func testEveryScoreSurfaceStillSaysTheGradeWithoutColour() throws {
        let report = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(report.contains("Text(DiveScoreLabel.label(for: report.diveScore)) .font(DiveTypography.Phone.caption)"),
                      "히어로에서 등급 문구까지 사라지면 등급이 색으로만 남는다")
        XCTAssertTrue(report.contains(".accessibilityValue(Text(DiveScoreLabel.label(for: report.diveScore)))"))

        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(list.contains("Text(\"\\(score)\") .font(DiveTypography.Phone.body.weight(.bold)) .monospacedDigit() .foregroundColor(DiveColors.scoreColor(for: score))"),
                      "pill에 점수 숫자가 없으면 등급이 색으로만 남는다")
        XCTAssertTrue(list.contains("score: hasScore ? score : nil"), "행 VoiceOver가 점수·등급을 읽지 않는다")

        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("+ \", \" + DiveScoreLabel.label(for: report.diveScore)"),
                      "상세 링의 VoiceOver 라벨에서 등급 문구가 빠졌다")
    }

    /// 로그 행 VoiceOver는 등급 문구를 그대로 읽는다(기호가 없어도 소리로는 등급이 남는다).
    func testTheRowAccessibilityLabelStillCarriesTheGrade() {
        let label = DiveLogRowAccessibility.label(location: "Jeju", date: Date(timeIntervalSince1970: 1_780_000_000),
                                                  depthText: "18.1 m", durationText: "46min", score: 88)
        XCTAssertTrue(label.hasSuffix(DiveScoreLabel.label(for: 88)), "등급 문구가 빠졌다 — 색만 남는다")
    }
}
