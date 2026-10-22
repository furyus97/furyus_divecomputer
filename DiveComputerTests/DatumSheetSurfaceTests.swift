//
//  DatumSheetSurfaceTests.swift
//  DiveComputerTests
//
//  Datum 표면이 시트 안에서도 서로 구분되는지 — 토큰끼리가 아니라 **실제로 그려서** 잰다(리뷰 2026-09-28).
//
//  무엇이 있었나: 9b6fe084가 Datum 세 단(bg.base · bg.card · bg.raised)을 base 레벨로 고정했는데, 페이월 바탕만 원시
//  `Color(.systemGroupedBackground)`였다. 시트(elevated) 안에서 원시 색은 다크 #1C1C1E로 올라가고 카드는 #1C1C1E에 머물러,
//  비선택 가격 카드와 기능 카드가 바탕과 같은 색이 되었다(7 % 헤어라인만 남음). DatumTokenTests T1·T3과 SemanticColorContrastTests C4는
//  Datum 토큰끼리를 UITraitCollection으로 푼 값만 비교해서, '원시 시스템 바탕 + Datum 카드' 조합을 볼 수 없었다.
//
//  고정하는 것:
//   R1 실제 페이지 시트를 창에 띄워 페이월의 세 표면(바탕 · 비선택 카드 = bg.card · 선택 카드 = bg.raised)을 그리고 픽셀을 잰다.
//      같은 시트에 원시 systemGroupedBackground 한 칸을 증인으로 둔다 — 다크에서 그 칸이 base 값과 달라야(= 시트가 실제로
//      elevated여야) 이 측정이 의미가 있다. 바탕 ≠ 카드, 카드 ≠ 패널은 네 모양(라이트·다크 × 보통·고대비) 모두,
//      바탕 ≠ 패널은 다크 두 모양(라이트는 시스템 그룹 팔레트에 값이 둘뿐이라 bg.raised = bg.base — 패널은 카드 안에만 선다).
//   R2 플래그 OFF: 페이월 바탕은 종전 원시 색 그대로(모든 모양 × 두 레벨).
//   R3 대상 전체(주석 뺀 소스): 원시 시스템 바탕은 DatumTokens.swift 밖에서는 `Datum.pick(`의 끈 쪽 인자로만 나온다.
//      페이월은 그 결정 하나를 거친다.
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

@MainActor
final class DatumSheetSurfaceTests: XCTestCase {

    private struct Px: Equatable, CustomStringConvertible {
        let r: Int, g: Int, b: Int
        var description: String { String(format: "#%02X%02X%02X", r, g, b) }
        func differs(from o: Px, by min: Int = 6) -> Bool { max(abs(r - o.r), abs(g - o.g), abs(b - o.b)) >= min }
    }

    private enum Look: CaseIterable, CustomStringConvertible {
        case light, dark, lightHC, darkHC
        var style: UIUserInterfaceStyle { (self == .dark || self == .darkHC) ? .dark : .light }
        var contrast: UIAccessibilityContrast { (self == .lightHC || self == .darkHC) ? .high : .normal }
        var isDark: Bool { style == .dark }
        var description: String {
            switch self { case .light: return "라이트"; case .dark: return "다크"; case .lightHC: return "라이트 고대비"; case .darkHC: return "다크 고대비" }
        }
        func traits(_ level: UIUserInterfaceLevel) -> UITraitCollection {
            UITraitCollection(traitsFrom: [.init(userInterfaceStyle: style), .init(accessibilityContrast: contrast),
                                           .init(userInterfaceLevel: level)])
        }
    }

    private func px(_ ui: UIColor) -> Px {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Px(r: Int((r * 255).rounded()), g: Int((g * 255).rounded()), b: Int((b * 255).rounded()))
    }

    // MARK: - 시트를 그려 재는 도구

    private struct SheetSample { let columns: [Px]; let level: UIUserInterfaceLevel }

    /// `columns`를 가로로 나란히 채운 SwiftUI 뷰를 창의 루트 컨트롤러 위에 **페이지 시트로** 띄우고, 각 칸 가운데 픽셀을 읽는다.
    private func renderInPageSheet(_ columns: [Color], look: Look) async throws -> SheetSample {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.overrideUserInterfaceStyle = look.style
        window.traitOverrides.accessibilityContrast = look.contrast
        let root = UIViewController()
        root.view.backgroundColor = .black
        window.rootViewController = root
        window.isHidden = false

        let content = HStack(spacing: 0) {
            ForEach(0..<columns.count, id: \.self) { i in columns[i] }
        }
        .ignoresSafeArea()
        let host = UIHostingController(rootView: content)
        host.modalPresentationStyle = .pageSheet
        host.overrideUserInterfaceStyle = look.style
        host.traitOverrides.accessibilityContrast = look.contrast
        root.present(host, animated: false)
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(nanoseconds: 900_000_000)

        let view = try XCTUnwrap(host.view)
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        let w = cg.width, h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let y = h / 2
        let samples = (0..<columns.count).map { i -> Px in
            let x = Int((Double(i) + 0.5) * Double(w) / Double(columns.count))
            let o = (y * w + x) * 4
            return Px(r: Int(data[o]), g: Int(data[o + 1]), b: Int(data[o + 2]))
        }
        return SheetSample(columns: samples, level: host.traitCollection.userInterfaceLevel)
    }

    // MARK: - R1

    /// 페이월이 시트 안에서 그리는 세 표면이 서로 구분된다(Datum). 원시 색 증인 칸이 시트가 실제로 elevated임을 보인다.
    func testR1_paywallSurfacesStayDistinctInsideARealPageSheet() async throws {
        var failures: [String] = []
        for look in Look.allCases {
            let s = try await renderInPageSheet([Color(.systemGroupedBackground),          // 증인: 원시 시스템 바탕
                                                 PaywallView.backgroundColor(on: true),    // 페이월 바탕
                                                 Datum.Color.bgCard,                       // 비선택 티어 · 기능 카드(iphoneCard)
                                                 Datum.Color.bgRaised],                    // 선택 티어(iphoneElevated)
                                                look: look)
            XCTAssertEqual(s.level, .elevated, "[\(look)] 페이지 시트가 elevated가 아니다 — 이 측정은 시트 안을 재지 못한다")
            let witness = s.columns[0], bg = s.columns[1], card = s.columns[2], raised = s.columns[3]
            if look.isDark {
                // 시트가 원시 색을 실제로 한 단 올렸는지 — 아니면 아래 비교는 base 레벨만 본 셈이다.
                let baseValue = px(UIColor.systemGroupedBackground.resolvedColor(with: look.traits(.base)))
                XCTAssertTrue(witness.differs(from: baseValue, by: 3),
                              "[\(look)] 원시 systemGroupedBackground가 시트 안에서 base 값(\(baseValue)) 그대로 \(witness) — 시트 레벨을 확인하지 못했다")
            }
            if !bg.differs(from: card) { failures.append("[\(look)] 바탕 \(bg) = 카드 \(card)") }
            if !card.differs(from: raised) { failures.append("[\(look)] 카드 \(card) = 선택 카드 \(raised)") }
            if look.isDark && !bg.differs(from: raised) { failures.append("[\(look)] 바탕 \(bg) = 선택 카드 \(raised)") }
            print("DatumSheetSurfaceTests R1 [\(look)] witness \(witness) bg \(bg) card \(card) raised \(raised)")
        }
        XCTAssertTrue(failures.isEmpty, "시트 안의 페이월 표면이 서로 구분되지 않는다: \(failures)")
    }

    // MARK: - R2

    /// 플래그 OFF: 페이월 바탕은 종전 원시 systemGroupedBackground 그대로 — 시트 안(elevated)도 포함.
    func testR2_flagOffPaywallBackgroundIsTheRawSystemColorAtBothLevels() {
        for look in Look.allCases {
            for level in [UIUserInterfaceLevel.base, .elevated] {
                let got = px(UIColor(PaywallView.backgroundColor(on: false)).resolvedColor(with: look.traits(level)))
                let want = px(UIColor.systemGroupedBackground.resolvedColor(with: look.traits(level)))
                XCTAssertEqual(got, want, "플래그 OFF 페이월 바탕이 바뀌었다 [\(look) level=\(level.rawValue)]")
            }
        }
    }

    // MARK: - R3

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    /// 주석(줄 전체·줄 끝 `//`)을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let r = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<r.lowerBound])
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 원시 시스템 바탕 — SwiftUI `Color(.x)` · `Color(uiColor: .x)` · `UIColor.x`, 그리고 SwiftUI의 `.background` 스타일.
    private static let rawSystemBackground = try! NSRegularExpression(pattern:
        #"(?:Color\(\s*(?:uiColor:\s*)?\.|UIColor\.)(?:system|secondarySystem|tertiarySystem)(?:Grouped)?Background\b|\.(?:background|fill)\(\s*\.background\b|Color\.background\b"#)

    func testR3_rawSystemBackgroundsAppearOnlyAsTheLegacyArmOfAPick() throws {
        let root = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "대상 소스를 찾지 못했다")
        var offenders: [String] = []
        var legacyArms = 0
        for url in files where url.lastPathComponent != "DatumTokens.swift" {
            let src = compact(try String(contentsOf: url, encoding: .utf8))
            let ns = src as NSString
            for m in Self.rawSystemBackground.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                let before = ns.substring(to: m.range.location)
                if before.hasSuffix("Datum.pick(") || before.hasSuffix("Datum.pick( ") {
                    legacyArms += 1
                    continue
                }
                let from = max(0, m.range.location - 60)
                offenders.append("\(url.lastPathComponent): …\(ns.substring(with: NSRange(location: from, length: min(ns.length - from, 120))))…")
            }
        }
        XCTAssertTrue(offenders.isEmpty, """
            원시 시스템 바탕이 Datum 결정 밖에 있다 — 시트 안에서 한 단 올라가 base 레벨로 풀린 Datum 카드와 같은 색이 된다.
            바탕은 Datum.Color.bgBase(또는 DiveColors.iphoneBg)로 칠하고, 원시 색은 Datum.pick의 끈 쪽에만 둔다: \(offenders)
            """)
        XCTAssertGreaterThanOrEqual(legacyArms, 1, "페이월의 끈 쪽 원시 색을 찾지 못했다 — 검사가 아무것도 보지 않았다")

        let paywall = compact(try String(contentsOf: root.appendingPathComponent("PaywallView.swift"), encoding: .utf8))
        XCTAssertTrue(paywall.contains("private var paywallBackground: some View { Self.backgroundColor() }"),
                      "페이월 바탕이 backgroundColor 결정을 거치지 않는다")
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 기본 인자 UIRenewal.phase8Datum → 색·배경 플래그 UIRenewal.datumSurfaces.
        XCTAssertTrue(paywall.contains("static func backgroundColor(on: Bool = UIRenewal.datumSurfaces) -> Color { Datum.pick(Color(.systemGroupedBackground), Datum.Color.bgBase, on: on) }"),
                      "페이월 바탕 결정의 두 갈래가 바뀌었다")
        XCTAssertEqual(paywall.components(separatedBy: "paywallBackground .ignoresSafeArea()").count - 1, 1, "페이월 본문이 바탕을 한 번 깐다")
    }
}
