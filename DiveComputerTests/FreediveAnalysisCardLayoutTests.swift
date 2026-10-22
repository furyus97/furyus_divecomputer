//
//  FreediveAnalysisCardLayoutTests.swift
//  DiveComputerTests
//
//  2.2 (2026-09) 프리다이빙 '잠수 분석' 표의 폭 — 리뷰 후속.
//  첫 판은 칸마다 단위를 붙이고('≈3.6 ft/s') lineLimit(1) + minimumScaleFactor(0.7)에 기댔다. 375pt 화면의 네 열은
//  칸당 약 65pt라 기본 글자 크기에서도 축소됐고, xLarge 이상에서는 잘릴 수 있었다(CLAUDE.md: 축소 배율은 잘림 방지
//  보장이 아니다). 지금은 단위를 열 머리로 올렸고, 이 테스트가 **가장 큰 비접근성 글자 크기까지** 실제 UIFont로 잰다:
//   · 값 칸의 가장 긴 값이 배율 없이 들어간다.
//   · # 열(@ScaledMetric)에 두 자리 번호 + ⚠︎가 들어간다.
//   · 열 머리 라벨은 14개 로케일에서 머리 최소 배율(0.7) 안에, 단위 줄은 배율 없이 들어간다.
//  접근성 글자 크기는 표가 세로 목록으로 바뀌므로(카드의 isAccessibilitySize 분기) 여기서 재지 않는다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class FreediveAnalysisCardLayoutTests: XCTestCase {

    private let locales = ["en", "ko", "ja", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let categories: [UIContentSizeCategory] = [.large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let url = repoRoot().appendingPathComponent("DiveComputer/\(locale).lproj/Localizable.strings")
        let strings = try String(contentsOf: url, encoding: .utf8)
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func traits(_ c: UIContentSizeCategory) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: c)
    }

    /// DiveTypography.Phone.body = .subheadline, 표는 .monospacedDigit().
    private func bodyFont(_ c: UIContentSizeCategory) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits(c)).pointSize
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    /// DiveTypography.Phone.caption = .caption(weight: .medium).
    private func captionFont(_ c: UIContentSizeCategory) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits(c)).pointSize
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }

    private func width(_ s: String, _ font: UIFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }

    private func indexWidth(_ c: UIContentSizeCategory) -> CGFloat {
        UIFontMetrics(forTextStyle: .subheadline)
            .scaledValue(for: FreediveAnalysisCardLayout.indexColumnBaseWidth, compatibleWith: traits(c))
    }

    // MARK: - 값 칸

    /// 세계 기록보다 깊은 턴(120.5 m / 427 ft), 비현실적으로 빠른 속도(3.5 m/s = 11.5 ft/s), 10분에 가까운 바닥 시간,
    ///   수동 상한(20:00) — 전부 ≈가 붙은 경우까지 배율 없이 들어간다.
    func testWidestCellValuesFitWithoutScalingUpToExtraExtraExtraLarge() {
        typealias F = FreediveAnalysisFormat
        let depthColumns = [
            [F.depthValue(120.5, unit: .meters), F.depthValue(130, unit: .feet)],
            [F.estimated(F.speedValue(3.5, unit: .feet), true), F.estimated(F.speedValue(3.5, unit: .meters), true)],
            [F.estimated(F.speedValue(3.5, unit: .feet), true)],
            [F.estimated(F.clock(599), true)],
        ]
        let dynamicColumns = [
            [F.distanceValue(300)],
            [F.clock(1200)],
            [F.paceValue(1199)],
        ]
        for c in categories {
            let font = bodyFont(c)
            let index = indexWidth(c)
            for (columns, values) in [(4, depthColumns), (3, dynamicColumns)] {
                let budget = FreediveAnalysisCardLayout.columnWidth(columns: columns, indexWidth: index)
                for v in values.flatMap({ $0 }) {
                    XCTAssertLessThanOrEqual(width(v, font), budget,
                                             "\(c.rawValue) '\(v)': \(width(v, font))pt > \(budget)pt (\(columns)열)")
                }
            }
        }
    }

    /// # 열: 두 자리 번호(88)와 끊긴 잠수 표시(⚠︎, caption · 작은 배율) — @ScaledMetric 폭 안에 든다.
    func testIndexColumnHoldsTwoDigitsAndTheIncompleteMark() throws {
        for c in categories {
            let symbol = try XCTUnwrap(UIImage(systemName: "exclamationmark.triangle.fill",
                                               withConfiguration: UIImage.SymbolConfiguration(font: captionFont(c), scale: .small)))
            let needed = width("88", bodyFont(c)) + DiveSpacing.xxs + ceil(symbol.size.width)
            XCTAssertLessThanOrEqual(needed, indexWidth(c), "\(c.rawValue): # 열 \(needed)pt > \(indexWidth(c))pt")
        }
    }

    // MARK: - 열 머리

    func testColumnHeadersFitInEveryLocale() throws {
        let depthKeys = ["freedive.analysis.col_turn", "freedive.analysis.col_descent",
                         "freedive.analysis.col_ascent", "freedive.analysis.col_bottom"]
        let dynamicKeys = ["freedive.col.distance", "freedive.col.time", "freedive.analysis.col_pace"]
        let units = ["m", "ft", "m/s", "ft/s", "yd",
                     FreediveAnalysisFormat.paceUnit(isYards: true), FreediveAnalysisFormat.paceUnit(isYards: false)]
        var worst: (CGFloat, String) = (0, "")
        for c in categories {
            let font = captionFont(c)
            let index = indexWidth(c)
            for (columns, keys) in [(4, depthKeys), (3, dynamicKeys)] {
                let budget = FreediveAnalysisCardLayout.columnWidth(columns: columns, indexWidth: index)
                for unit in units {
                    XCTAssertLessThanOrEqual(width(unit, font), budget, "\(c.rawValue) 단위 '\(unit)'")
                }
                for loc in locales {
                    for key in keys {
                        let title = try value(key, loc)
                        let scaled = width(title, font) * FreediveAnalysisCardLayout.headerMinimumScale
                        if scaled / budget > worst.0 { worst = (scaled / budget, "\(c.rawValue) \(loc) \(key) '\(title)'") }
                        XCTAssertLessThanOrEqual(scaled, budget,
                                                 "\(c.rawValue) \(loc) \(key) '\(title)': 0.7배로도 \(scaled)pt > \(budget)pt")
                    }
                }
            }
        }
        XCTAssertGreaterThan(worst.0, 0, "측정이 아무것도 재지 않았다")
    }
}
