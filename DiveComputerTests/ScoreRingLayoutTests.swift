//
//  ScoreRingLayoutTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — AI 리포트 점수 원 안의 글자가 원을 넘지 않는다.
//
//  결함: 원은 160pt 고정, 안의 글자는 폭 제한 없음. 기본 크기에서 es/pt-BR/it 라벨이 테두리를 가로질렀고
//  (App Store 6번 슬롯 캡처), XXXL에서는 모든 언어가 넘쳤다(de `Ausgezeichne|t`).
//  폭은 iOS 런타임의 UIFont(.caption1 = 기본 12pt)로 잰다 — 근사하지 않는다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class ScoreRingLayoutTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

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

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") }, "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    /// 기본 글자 크기의 .caption1 medium(DiveTypography.Phone.microLabel/caption과 같은 스타일).
    private var captionMedium: UIFont {
        let size = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .caption1,
                                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f]).width
    }

    /// 탐욕 줄바꿈 줄 수. 한 단어가 폭보다 넓으면 nil.
    private func lines(_ text: String, _ f: UIFont, _ limit: CGFloat, _ locale: String) -> Int? {
        let tokens: [String] = cjk.contains(locale) ? text.map(String.init) : text.split(separator: " ").map(String.init)
        let joiner = cjk.contains(locale) ? "" : " "
        var n = 1, current = ""
        for t in tokens {
            if width(t, f) > limit { return nil }
            let c = current.isEmpty ? t : current + joiner + t
            if width(c, f) <= limit { current = c } else { n += 1; current = t }
        }
        return n
    }

    func testDiameterFollowsTextSizeWithinBounds() {
        XCTAssertEqual(ScoreRingLayout.heroDiameter(scaled: 160), 160)
        XCTAssertEqual(ScoreRingLayout.heroDiameter(scaled: 120), 160, "작은 글자에서도 원안보다 작아지지 않는다")
        XCTAssertEqual(ScoreRingLayout.heroDiameter(scaled: 240), 240, "XXXL(.caption ×1.5)에서 같이 커진다")
        XCTAssertEqual(ScoreRingLayout.heroDiameter(scaled: 520), ScoreRingLayout.heroMaxDiameter)
    }

    /// 글자 묶음의 위·아래 끝(중심 ±45pt)에서도 폭이 원 안쪽 현보다 좁다 — 모서리가 테두리에 닿지 않는다.
    func testTheTextColumnIsInscribedAtTheBaseSize() {
        let d = ScoreRingLayout.heroBaseDiameter
        let w = ScoreRingLayout.innerTextWidth(diameter: d, stroke: 8)
        XCTAssertLessThanOrEqual(w, ScoreRingLayout.chord(diameter: d, stroke: 8, offset: 45) + 0.5)
        XCTAssertGreaterThan(w, 100, "너무 좁으면 모든 언어가 두 줄이 된다")
    }

    /// 기본 크기: 14개 언어의 라벨이 두 줄 안, 등급 문구는 한 줄 안(아이콘 + 간격 포함)에 들어간다.
    func testEveryLocaleFitsInsideTheRingAtTheDefaultSize() throws {
        let w = ScoreRingLayout.innerTextWidth(diameter: ScoreRingLayout.heroBaseDiameter, stroke: 8)
        let f = captionMedium
        for loc in Self.locales {
            let label = try value("report.dive_score", loc)
            let n = try XCTUnwrap(lines(label, f, w, loc), "\(loc) '\(label)': 한 단어가 원 안 폭(\(w)pt)보다 넓다")
            XCTAssertLessThanOrEqual(n, 2, "\(loc) '\(label)': \(n)줄")
            for key in ["dive_score.label.excellent", "dive_score.label.good", "dive_score.label.caution", "dive_score.label.warning"] {
                let grade = try value(key, loc)
                // 아이콘(caption 심볼 ≈ 글자 높이) + 간격 4pt. 한 줄 고정 + 축소라 잘리지는 않는다 — 기본 크기에서 필요한
                //   축소가 0.85배 이내인지만 본다(ru 'Предупреждение'가 약 0.92배로 가장 크다).
                let row = width(grade, f) + f.pointSize + 4
                XCTAssertGreaterThanOrEqual(w / row, 0.85, "\(loc) \(key) '\(grade)': \(row)pt — 기본 크기에서 너무 많이 줄어든다")
                XCTAssertGreaterThanOrEqual(w / row, ScoreRingLayout.labelMinimumScale, "\(loc) \(key): 축소 하한으로도 안 들어간다 — 잘린다")
            }
        }
    }

    func testTheHeroUsesTheLayout() throws {
        let s = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(s.contains("@ScaledMetric(relativeTo: .caption) private var heroRingBase: CGFloat = ScoreRingLayout.heroBaseDiameter"))
        XCTAssertTrue(s.contains("let ring = ScoreRingLayout.heroDiameter(scaled: heroRingBase)"))
        XCTAssertTrue(s.contains(".frame(maxWidth: ScoreRingLayout.innerTextWidth(diameter: ring, stroke: 8))"), "글자 묶음에 폭 제한이 없다")
        XCTAssertFalse(s.contains(".stroke(DiveColors.iphoneCardBorder, lineWidth: 8) // v3.5: gray→semantic (다크모드 시인성) .frame(width: 160, height: 160)"),
                       "히어로 원이 다시 160pt 고정이다")
        let hero = try XCTUnwrap(s.range(of: "private var scoreHero: some View {"))
        let body = String(s[hero.upperBound...].prefix(2600))
        XCTAssertTrue(body.contains("Text(\"report.dive_score\".localized) .font(DiveTypography.Phone.microLabel) .foregroundColor(DiveColors.iphoneLabelSecondary) .multilineTextAlignment(.center) .lineLimit(2)"))
    }
}
