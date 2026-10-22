//
//  DatumTokenTests.swift
//  DiveComputerTests
//
//  Datum 디자인 언어 토큰 층 (오너 결정 2026-09-27 §1.1–§1.3, 색·배경 플래그 UIRenewal.datumSurfaces — 2.2 on/final 화면별 플래그).
//
//  고정하는 것:
//   T0 플래그: datumSurfaces는 Release ON(오너 추가 결정 3), DEBUG는 datumDebugValue(.surfaces) — -uirLegacy·-uirDatumOff surfaces가 끈다.
//      (2.2 on/final에서 의도적으로 바꿨다: 종전 phase8Datum은 Release OFF · DEBUG -uirDatum opt-in이었다.)
//   T1 에셋: 17개 컬러셋이 모두 번들에서 풀리고, Any / Dark / High Contrast 네 변형이 토큰 표의 값과 같다.
//      바탕·카드·패널은 에셋이 아니라 시스템 그룹 배경 세 단이고, 인터페이스 레벨만 base로 고정해 푼다(시트 안에서도 페이지와 같은
//      세 단 — 2026-09-28, 시트 안 카드 위 state.critical AA).
//   T2 상태색: Datum의 clear·caution·critical은 감사를 거친 SlateColors 값 그대로다(고대비 포함).
//   T3 대비: 글자·액센트·상태·잉크가 시스템 바탕·카드 위에서 본문 4.5:1을 넘는다 — 라이트·다크·고대비 × **base·elevated
//      두 레벨**(첫 판은 base만 봐서 시트 안 카드 위 4.32:1을 통과시켰다, 리뷰 2026-09-28 — 표면을 base 레벨로 고정한 지금도
//      두 레벨을 모두 잰다: 누가 표면을 다시 올리면 여기서 걸린다). 알고도 남긴 미달은 오너 결정 목록과 정확히 같아야 한다(늘어도 줄어도 실패 — 지금은 비어 있다). raised는 카드와 구분되고
//      그 위의 primary·secondary가 4.5:1. 고대비 7:1은 글자 세 단이 두 레벨 모두에서. CTA 채움 위 흰 글자도.
//   T4 색상각 가드: 잉크·액센트는 상태색에서 20° 이상 떨어진다(심박이 경보로, 질소가 critical로 읽히지 않게).
//   T5 플래그 OFF 패리티: 색·배경 플래그만 끈 채(UIRenewal.datumTestOverride — Release·DEBUG 기본값은 ON이다) 재지정된 모든 토큰이
//      **이전 hex 그대로**다. (2.2 on/final 전에는 기본 실행이 끈 경로였다 — 지금은 강제로 끄고 잰다.)
//      기대값은 이번 변경 전 소스의 리터럴이다(리팩터가 값을 바꾸지 않았다는 증명 — 레거시 사본과 비교하지 않는다).
//   T6 Datum 경로: 순수 함수(`datum:` 인자)로 켠 경로를 실제로 실행한다 — 점수·출처 뱃지·비행 금지 종료·3D 경로.
//   T7 수심 램프: 앵커 값, 범위 밖 처리, 0–60 m 어디서도 빨강 색상각에 들어가지 않는다.
//   T8 재지정 표: 공개 토큰이 어느 Datum 토큰으로 가는지를 소스로 고정(켠 경로의 배선).
//   T9 레거시 카드 모디파이어: GlassCard·PremiumCard·CardAccentLine·DiveCardLevel의 플래그 OFF 분기가 변경 전 소스와
//      글자 단위로 같다 — T5는 토큰 hex만 보므로 테두리 한 줄이 빠져도 통과했다(리뷰 뮤턴트 생존, 2026-09-28).
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

final class DatumTokenTests: XCTestCase {

    // MARK: - helpers

    private struct RGBA: Equatable, CustomStringConvertible {
        let r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
        var description: String {
            String(format: "#%02X%02X%02X@%.3f", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()), Double(a))
        }
        func near(_ o: RGBA, tol: CGFloat = 0.6 / 255) -> Bool {
            abs(r - o.r) <= tol && abs(g - o.g) <= tol && abs(b - o.b) <= tol && abs(a - o.a) <= 0.002
        }
    }

    private enum Look: CaseIterable { case light, dark, lightHC, darkHC
        var traits: UITraitCollection {
            switch self {
            case .light: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .normal)])
            case .dark: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .normal)])
            case .lightHC: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .high)])
            case .darkHC: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .high)])
            }
        }
        var isDark: Bool { self == .dark || self == .darkHC }
    }

    private func rgba(_ ui: UIColor, _ look: Look, level: UIUserInterfaceLevel = .unspecified) -> RGBA {
        let traits = level == .unspecified ? look.traits
            : UITraitCollection(traitsFrom: [look.traits, UITraitCollection(userInterfaceLevel: level)])
        let c = ui.resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBA(r: r, g: g, b: b, a: a)
    }
    private func rgba(_ color: Color, _ look: Look, level: UIUserInterfaceLevel = .unspecified) -> RGBA {
        rgba(UIColor(color), look, level: level)
    }
    private static let levels: [(String, UIUserInterfaceLevel)] = [("base", .base), ("elevated", .elevated)]

    private func hex(_ v: UInt32, _ a: CGFloat = 1) -> RGBA {
        RGBA(r: CGFloat((v >> 16) & 0xFF) / 255, g: CGFloat((v >> 8) & 0xFF) / 255, b: CGFloat(v & 0xFF) / 255, a: a)
    }
    private func white(_ w: CGFloat, _ a: CGFloat) -> RGBA { RGBA(r: w, g: w, b: w, a: a) }

    /// 알파가 있는 전경을 불투명 배경에 합성.
    private func over(_ fg: RGBA, _ bg: RGBA) -> RGBA {
        RGBA(r: fg.r * fg.a + bg.r * (1 - fg.a), g: fg.g * fg.a + bg.g * (1 - fg.a), b: fg.b * fg.a + bg.b * (1 - fg.a), a: 1)
    }
    private func luminance(_ c: RGBA) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
    }
    private func contrast(_ a: RGBA, _ b: RGBA) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
    private func hue(_ c: RGBA) -> CGFloat {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return h * 360
    }
    private func hueDistance(_ a: CGFloat, _ b: CGFloat) -> CGFloat { min(abs(a - b), 360 - abs(a - b)) }

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝 `//`)을 지우고 공백을 하나로 접는다 — 문자열 리터럴 안의 `//`는 이 파일들에 없다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let r = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<r.lowerBound])
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - T0 플래그 (소스 — Release 분기는 테스트 프로세스에서 실행되지 않는다)

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    /// `static var datumSurfaces: Bool { … #endif }` 본문(양끝 공백 제거).
    private func datumFlagBody(_ compacted: String) throws -> String {
        try slice(compacted, from: "static var datumSurfaces: Bool {", to: "#endif }").trimmingCharacters(in: .whitespaces)
    }

    /// Release ON, DEBUG는 한 규칙(datumDebugValue — -uirLegacy 우선, -uirDatumOff surfaces). DEBUG 기본값(ON)은 T5 도입부가 실행해서 확인한다.
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum: Release false · DEBUG -uirDatum opt-in' → 'datumSurfaces: Release true ·
    ///   DEBUG datumDebugValue(.surfaces)'.
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testT0_flagShipsOffAndIsOptInEvenInDebug — 단언과 반대였다).
    func testT0_surfacesFlagShipsOnInReleaseAndFollowsTheDebugRule() throws {
        let body = try datumFlagBody(compact(try source("DiveComputer/UIRenewal.swift")))
        XCTAssertEqual(body, "#if DEBUG return datumDebugValue(.surfaces) #else return true",
                       "datumSurfaces: Release 값이 true가 아니거나 DEBUG가 datumDebugValue(.surfaces)를 거치지 않는다 — \(body)")
    }

    // MARK: - T1 에셋

    /// 제안서 토큰 표(2026-09-26) + 고대비 변형. (Any, Dark, HC Any, HC Dark)
    ///   text.tertiary의 다크(#8A9096 → #8E9499)·고대비 다크(#B3B8BD → #C2C6CA)는 제안서보다 밝다 — 시트 안 카드 위 대비(T3).
    private var assetTable: [(DatumColorAsset, RGBA, RGBA, RGBA, RGBA)] {
        [
            (.hairline, hex(0x0B1219, 0.12), hex(0xFFFFFF, 0.14), hex(0x0B1219, 0.24), hex(0xFFFFFF, 0.28)),
            (.datumLine, hex(0x0B1219, 0.45), hex(0xFFFFFF, 0.45), hex(0x0B1219, 0.70), hex(0xFFFFFF, 0.70)),
            (.grid, hex(0x0B1219, 0.06), hex(0xFFFFFF, 0.08), hex(0x0B1219, 0.12), hex(0xFFFFFF, 0.16)),
            (.fillTrack, hex(0x787880, 0.16), hex(0x787880, 0.32), hex(0x787880, 0.28), hex(0x787880, 0.48)),
            (.textPrimary, hex(0x0B1219), hex(0xF5F7F8), hex(0x000000), hex(0xFFFFFF)),
            (.textSecondary, hex(0x4A5560), hex(0xAEB4BA), hex(0x353E47), hex(0xC7CCD1)),
            (.textTertiary, hex(0x5F6A74), hex(0x8E9499), hex(0x454F59), hex(0xC2C6CA)),
            (.accent, hex(0x0B6BB8), hex(0x4BA3EC), hex(0x084F8C), hex(0x7FC2F5)),
            (.accentFill, hex(0x0B6BB8), hex(0x0B6BB8), hex(0x084F8C), hex(0x084F8C)),
            (.stateClear, hex(0x187A4B), hex(0x42D384), hex(0x187A4B), hex(0x42D384)),
            (.stateCaution, hex(0x8A5B00), hex(0xFFB224), hex(0x8A5B00), hex(0xFFB224)),
            (.stateCritical, hex(0xB21E27), hex(0xFF5156), hex(0xB21E27), hex(0xFF5156)),
            (.inkGas, hex(0x3C6E91), hex(0x92BFE0), hex(0x2A4F6A), hex(0xB0D3EC)),
            (.inkNitrogen, hex(0x4A4FD0), hex(0x8A8FFF), hex(0x3237C0), hex(0xA6AAFF)),
            (.inkOxygen, hex(0x7B3FC4), hex(0xC08CFF), hex(0x62309F), hex(0xCFA6FF)),
            (.inkHeart, hex(0xA8327A), hex(0xF07FC0), hex(0x85265F), hex(0xF59BCF)),
            (.inkTemp, hex(0x0F7A6D), hex(0x5EC8B8), hex(0x0A5750), hex(0x86DACD)),
        ]
    }

    func testT1_everyDatumAssetResolvesFromTheAppBundle() {
        XCTAssertEqual(DatumColorAsset.allCases.count, 17)
        for asset in DatumColorAsset.allCases {
            XCTAssertNotNil(asset.resolvedUIColor, "\(asset.rawValue) 컬러셋이 번들에 없다 — 화면에 마젠타 대체색이 칠해진다")
        }
        XCTAssertEqual(Set(assetTable.map(\.0)), Set(DatumColorAsset.allCases), "표에 없는 토큰 또는 표에만 있는 토큰")
    }

    func testT1_assetVariantsMatchTheTokenTable() throws {
        var failures: [String] = []
        for (asset, any, dark, hcAny, hcDark) in assetTable {
            let ui = try XCTUnwrap(asset.resolvedUIColor, asset.rawValue)
            for (look, want) in [(Look.light, any), (.dark, dark), (.lightHC, hcAny), (.darkHC, hcDark)] {
                let got = rgba(ui, look)
                if !got.near(want) { failures.append("\(asset.rawValue) [\(look)] \(got) ≠ \(want)") }
            }
        }
        XCTAssertTrue(failures.isEmpty, "에셋 값이 토큰 표와 다르다: \(failures)")
    }

    /// 표면 세 단은 시스템 색이고, 인터페이스 레벨만 base로 고정해 푼다 — 시트(elevated) 안에서도 페이지와 같은 세 단이다.
    ///   2026-09-28 의도적 갱신: 이전 판은 '시트 안에서 세 단이 함께 한 단씩 올라간다'(카드 #2C2C2E · 패널 #3A3A3C)를 고정했다.
    ///   올라간 카드 위에서 state.critical(감사 값 동결)이 4.36:1 · 고대비 3.77:1로 AA에 못 미쳐, 상태색 대신 표면을 멈췄다.
    ///   세 단은 어느 모드·레벨에서도 서로 구분돼야 한다 — 패널을 고정 에셋(#2C2C2E)으로 두었던 첫 판은 시트 안에서 카드와 같은
    ///   색이 되어 카드 속 패널·페이월의 선택 티어가 사라졌다.
    func testT1_surfacesAreSystemColorsResolvedAtTheBaseLevelEvenInSheets() {
        let pairs: [(String, Color, UIColor)] = [("bgBase", Datum.Color.bgBase, .systemGroupedBackground),
                                                 ("bgCard", Datum.Color.bgCard, .secondarySystemGroupedBackground),
                                                 ("bgRaised", Datum.Color.bgRaised, .tertiarySystemGroupedBackground)]
        for look in Look.allCases {
            for (ln, level) in Self.levels {
                for (name, token, system) in pairs {
                    XCTAssertEqual(rgba(token, look, level: level), rgba(system, look, level: .base), "\(name) [\(look) \(ln)]")
                }
                let base = rgba(Datum.Color.bgBase, look, level: level)
                let card = rgba(Datum.Color.bgCard, look, level: level)
                let raised = rgba(Datum.Color.bgRaised, look, level: level)
                XCTAssertGreaterThan(contrast(base, card), 1.1, "바탕≈카드 [\(look) \(ln)] — 카드가 사라진다")
                XCTAssertGreaterThan(contrast(card, raised), 1.1, "카드≈패널 [\(look) \(ln)] — 카드 속 패널이 사라진다")
            }
        }
        // 다크 시트 안의 세 단 = 페이지의 세 단
        XCTAssertTrue(rgba(Datum.Color.bgBase, .dark, level: .elevated).near(hex(0x000000)))
        XCTAssertTrue(rgba(Datum.Color.bgCard, .dark, level: .elevated).near(hex(0x1C1C1E)))
        XCTAssertTrue(rgba(Datum.Color.bgRaised, .dark, level: .elevated).near(hex(0x2C2C2E)))
    }

    /// 어두운 미디어·3D 위 액센트는 모드와 관계없이 accent의 다크 값(고대비면 고대비 다크 값)이다.
    func testT1_accentOnDarkIsTheDarkAccentInEveryMode() {
        for look in [Look.light, .dark] {
            XCTAssertTrue(rgba(Datum.Color.accentOnDark, look).near(hex(0x4BA3EC)), "accentOnDark [\(look)]")
        }
        for look in [Look.lightHC, .darkHC] {
            XCTAssertTrue(rgba(Datum.Color.accentOnDark, look).near(hex(0x7FC2F5)), "accentOnDark [\(look)]")
        }
    }

    // MARK: - T2 상태색

    func testT2_stateColorsAreTheAuditedSlateValues() {
        let pairs: [(String, Color, Color, Color)] = [
            ("clear", Datum.Color.stateClear, SlateColors.clear, DiveColors.statEmerald),
            ("caution", Datum.Color.stateCaution, SlateColors.caution, DiveColors.statAmber),
            ("critical", Datum.Color.stateCritical, SlateColors.critical, DiveColors.statRose),
        ]
        for (name, datum, slate, stat) in pairs {
            for look in Look.allCases {
                let d = rgba(datum, look)
                XCTAssertTrue(d.near(rgba(slate, look)), "\(name) [\(look)] Datum \(d) ≠ SlateColors \(rgba(slate, look))")
                XCTAssertTrue(d.near(rgba(stat, look)), "\(name) [\(look)] Datum \(d) ≠ DiveColors \(rgba(stat, look))")
            }
        }
    }

    // MARK: - T3 대비

    private var textTokens: [(String, Color)] {
        [
            ("textPrimary", Datum.Color.textPrimary), ("textSecondary", Datum.Color.textSecondary),
            ("textTertiary", Datum.Color.textTertiary), ("accent", Datum.Color.accent),
            ("stateClear", Datum.Color.stateClear), ("stateCaution", Datum.Color.stateCaution),
            ("stateCritical", Datum.Color.stateCritical), ("inkGas", Datum.Color.inkGas),
            ("inkNitrogen", Datum.Color.inkNitrogen), ("inkOxygen", Datum.Color.inkOxygen),
            ("inkHeart", Datum.Color.inkHeart), ("inkTemp", Datum.Color.inkTemp),
        ]
    }

    /// 알고 남긴 AA 미달 — 없다. 2026-09-28 의도적 갱신: 이 목록에는 시트 안 카드 위의 state.critical 두 항목(다크 4.36:1 ·
    ///   고대비 다크 3.77:1, 시트 안에서 카드가 #2C2C2E · #363638로 올라가서)이 있었다. 상태색은 감사 값 그대로 두고 표면을 base
    ///   레벨로 고정해 풀었다(DatumTokens.Color.atBaseLevel) — 시트 안 카드도 #1C1C1E · #242426이라 5.32:1 · 4.85:1이다.
    ///   새 미달이 생기면 고치고, 부득이하면 오너 결정 항목으로 여기에 적는다.
    private static let knownOwnerShortfalls: Set<String> = []

    func testT3_textAndAccentMeetAAOnSystemSurfacesAtBothLevels() {
        let bgs: [(String, Color)] = [("bgBase", Datum.Color.bgBase), ("bgCard", Datum.Color.bgCard)]
        var failures: Set<String> = []
        var detail: [String] = []
        for look in Look.allCases {
            for (ln, level) in Self.levels {
                for (bn, bg) in bgs {
                    let b = rgba(bg, look, level: level)
                    XCTAssertEqual(b.a, 1, accuracy: 0.001, "\(bn) [\(look) \(ln)] 바탕이 불투명하지 않다")
                    for (fn, fg) in textTokens {
                        let ratio = contrast(over(rgba(fg, look, level: level), b), b)
                        if ratio < 4.5 {
                            failures.insert("\(fn) on \(bn) [\(look) \(ln)]")
                            detail.append(String(format: "%@ on %@ [%@ %@] %.2f:1", fn, bn, "\(look)", ln, Double(ratio)))
                        }
                    }
                }
            }
        }
        XCTAssertEqual(failures, Self.knownOwnerShortfalls,
                       "Datum 글자색의 AA(4.5:1) 미달이 알고 남긴 목록과 다르다 — 새 미달이면 고치고, 목록 항목이 통과하게 됐으면 목록에서 지운다: \(detail.sorted())")
        // 목록에서 빠진 두 항목을 이름으로 다시 확인한다 — 시트 안 카드 위의 critical이 AA(4.5:1)다.
        for look in [Look.dark, .darkHC] {
            let card = rgba(Datum.Color.bgCard, look, level: .elevated)
            let ratio = contrast(rgba(Datum.Color.stateCritical, look, level: .elevated), card)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "시트 안 카드 위 critical [\(look)] \(ratio)")
        }
    }

    /// bg.raised는 카드 안의 패널이다 — 어느 레벨에서도 카드와 구분돼야 하고, 그 위의 primary·secondary는 4.5:1.
    ///   3차 글자는 다크 raised 위에서 secondary로 대체하는 규칙이라(제안서 text.tertiary 행) 여기서 요구하지 않는다.
    func testT3_raisedPanelStaysDistinctFromTheCardAndCarriesPrimaryAndSecondary() {
        var failures: [String] = []
        for look in Look.allCases {
            for (ln, level) in Self.levels {
                let card = rgba(Datum.Color.bgCard, look, level: level)
                let raised = rgba(Datum.Color.bgRaised, look, level: level)
                let separation = contrast(raised, card)
                if separation < 1.1 { failures.append(String(format: "raised≈card [%@ %@] %.3f:1", "\(look)", ln, Double(separation))) }
                for (fn, fg) in [("textPrimary", Datum.Color.textPrimary), ("textSecondary", Datum.Color.textSecondary)] {
                    let ratio = contrast(rgba(fg, look, level: level), raised)
                    if ratio < 4.5 { failures.append(String(format: "%@ on bgRaised [%@ %@] %.2f:1", fn, "\(look)", ln, Double(ratio))) }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "카드 속 패널이 카드와 겹치거나 그 위 글자가 AA 미달: \(failures)")
    }

    /// 고대비: 글자 세 단과 액센트가 바탕·카드 위에서 두 레벨 모두 7:1(AAA).
    ///   2026-09-28 의도적 강화: 액센트는 시트 안 카드 위에서 AA만 요구했다 — 고대비 다크 #7FC2F5가 올라간 카드 #363638 위
    ///   6.28:1이었다. 표면을 base 레벨로 고정해 시트 안 카드도 #242426(≈8.1:1)이 됐으므로 두 레벨 모두 7:1을 요구한다.
    func testT3_highContrastRaisesTextToSevenAtBothLevels() {
        var failures: [String] = []
        for look in [Look.lightHC, .darkHC] {
            for (ln, level) in Self.levels {
                for (bn, bg) in [("bgBase", Datum.Color.bgBase), ("bgCard", Datum.Color.bgCard)] {
                    let b = rgba(bg, look, level: level)
                    for (fn, fg) in [("textPrimary", Datum.Color.textPrimary), ("textSecondary", Datum.Color.textSecondary),
                                     ("textTertiary", Datum.Color.textTertiary)] {
                        let ratio = contrast(rgba(fg, look, level: level), b)
                        if ratio < 7 { failures.append(String(format: "%@ on %@ [%@ %@] %.2f", fn, bn, "\(look)", ln, Double(ratio))) }
                    }
                    let accent = contrast(rgba(Datum.Color.accent, look, level: level), b)
                    if accent < 7 {
                        failures.append(String(format: "accent on %@ [%@ %@] %.2f", bn, "\(look)", ln, Double(accent)))
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "고대비 변형이 목표 대비에 못 미친다: \(failures)")
    }

    func testT3_whiteTextOnTheCtaFillMeetsAA() {
        for look in Look.allCases {
            let ratio = contrast(white(1, 1), rgba(Datum.Color.accentFill, look))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "CTA 채움 위 흰 글자 [\(look)] \(ratio)")
        }
    }

    /// 선·트랙은 그래픽 요소다 — 경계로 읽혀야 하지만 글자 대비를 요구하지는 않는다. 트랙이 카드 위에서 사라지지 않는지만.
    func testT3_fillTrackIsVisibleOnTheCard() {
        for look in Look.allCases {
            let card = rgba(Datum.Color.bgCard, look)
            let track = over(rgba(Datum.Color.fillTrack, look), card)
            XCTAssertGreaterThan(contrast(track, card), 1.15, "fill.track이 카드 위에서 보이지 않는다 [\(look)]")
        }
    }

    // MARK: - T4 색상각

    func testT4_inksAndAccentStayTwentyDegreesFromStateHues() {
        let inks: [(String, Color)] = [("accent", Datum.Color.accent), ("inkGas", Datum.Color.inkGas),
                                       ("inkNitrogen", Datum.Color.inkNitrogen), ("inkOxygen", Datum.Color.inkOxygen),
                                       ("inkHeart", Datum.Color.inkHeart), ("inkTemp", Datum.Color.inkTemp)]
        let states: [(String, Color)] = [("clear", Datum.Color.stateClear), ("caution", Datum.Color.stateCaution),
                                         ("critical", Datum.Color.stateCritical)]
        var failures: [String] = []
        for look in [Look.light, .dark] {
            for (i, ink) in inks {
                for (s, state) in states {
                    let d = hueDistance(hue(rgba(ink, look)), hue(rgba(state, look)))
                    if d < 20 { failures.append("\(i)–\(s) [\(look)] \(Int(d))°") }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "잉크가 상태색과 20° 안에 있다 — 상태로 오독된다: \(failures)")
        // 오너 §1.3: 일반 심박은 경보처럼 보이지 않아야 한다 — critical과의 거리를 따로 확인(제안서 33°).
        XCTAssertGreaterThanOrEqual(hueDistance(hue(rgba(Datum.Color.inkHeart, .dark)), hue(rgba(Datum.Color.stateCritical, .dark))), 30)
    }

    // MARK: - T5 플래그 OFF 패리티

    /// (이름, 토큰, 라이트 기대값, 다크 기대값) — 기대값은 이번 변경 **전** 소스의 리터럴이다.
    private var legacyTable: [(String, Color, RGBA, RGBA)] {
        let label = rgba(UIColor.label, .dark), secondary = rgba(UIColor.secondaryLabel, .dark)
        return [
            ("depth", DiveColors.depth, hex(0x16C7D9), hex(0x16C7D9)),
            ("maxDepth", DiveColors.maxDepth, RGBA(r: 1, g: 0.6, b: 0, a: 1), RGBA(r: 1, g: 0.6, b: 0, a: 1)),
            ("temperature", DiveColors.temperature, hex(0x0D6B9E), RGBA(r: 0.35, g: 0.75, b: 1, a: 1)),
            ("temperatureNonSeries", DiveColors.temperatureNonSeries, hex(0x0D6B9E), RGBA(r: 0.35, g: 0.75, b: 1, a: 1)),
            ("surfaceInterval", DiveColors.surfaceInterval, hex(0x16C7D9), hex(0x16C7D9)),
            ("ascent", DiveColors.ascent, hex(0x16C7D9), hex(0x16C7D9)),
            ("heartRate", DiveColors.heartRate, RGBA(r: 1, g: 0.3, b: 0.3, a: 1), RGBA(r: 1, g: 0.3, b: 0.3, a: 1)),
            ("ndlWarning", DiveColors.ndlWarning, hex(0xA16B09), hex(0xFFB224)),
            ("ndlDanger", DiveColors.ndlDanger, hex(0xDB373B), hex(0xFF5156)),
            ("safe", DiveColors.safe, hex(0x2A8654), hex(0x42D384)),
            ("iphoneBg", DiveColors.iphoneBg, hex(0xF3F7F6), hex(0x061018)),
            ("iphoneBgSecondary", DiveColors.iphoneBgSecondary, hex(0xFFFFFF), hex(0x061018)),
            ("iphoneCard", DiveColors.iphoneCard, hex(0xFFFFFF), hex(0x0B1B26)),
            ("iphoneHeroSurface", DiveColors.iphoneHeroSurface, hex(0xFFFFFF), hex(0x102532)),
            ("iphoneDivider", DiveColors.iphoneDivider, white(0, 0.06), white(1, 0.09)),
            ("iphoneLabelPrimary", DiveColors.iphoneLabelPrimary, hex(0x0B1B26), label),
            ("iphoneLabelSecondary", DiveColors.iphoneLabelSecondary, hex(0x3D4C57), secondary),
            ("iphoneLabelTertiary", DiveColors.iphoneLabelTertiary, hex(0x5B6B7A), hex(0x7E8B97)),
            ("iphoneElevated", DiveColors.iphoneElevated, white(0, 0.035), hex(0x122837)),
            ("iphoneMuted", DiveColors.iphoneMuted, white(0, 0.04), white(1, 0.06)),
            ("chartGrid", DiveColors.chartGrid, white(0, 0.06), white(1, 0.07)),
            ("chartAxis", DiveColors.chartAxis, white(0, 0.12), white(1, 0.14)),
            ("statCyan", DiveColors.statCyan, hex(0x0B7C8A), hex(0x16C7D9)),
            ("accentProminent", DiveColors.accentProminent, hex(0x0B7C8A), hex(0x0B7C8A)),
            ("depthProminent", DiveColors.depthProminent, hex(0x0B7C8A), hex(0x0B7C8A)),
            ("depthAdaptive", DiveColors.depthAdaptive, hex(0x0B7C8A), hex(0x16C7D9)),
            ("SlateColors.bg", SlateColors.bg, hex(0xF3F7F6), hex(0x061018)),
            ("SlateColors.surface", SlateColors.surface, hex(0xFFFFFF), hex(0x0B1B26)),
            ("SlateColors.text", SlateColors.text, hex(0x0B1B26), hex(0xF3F7F6)),
            ("SlateColors.textDim", SlateColors.textDim, hex(0x3D4C57), hex(0xF3F7F6, 0.60)),
            ("SlateColors.current", SlateColors.current, hex(0x0B7C8A), hex(0x16C7D9)),
            ("SlateColors.ctaFill", SlateColors.ctaFill, hex(0x0B7C8A), hex(0x0B7C8A)),
            ("SlateColors.overlayAccent", SlateColors.overlayAccent, hex(0x16C7D9), hex(0x16C7D9)),
        ]
    }

    /// 2.2 on/final: 기본 실행은 이제 켠 경로다(Release ON과 같다) — 색·배경 플래그 하나만 강제로 끄고 이전 hex를 잰다.
    ///   도입부에서 DEBUG 기본값이 출시 구성(ON)과 같은지도 본다(의도적으로 바꾼 기대값: 종전 'DEBUG 기본값 OFF').
    func testT5_flagIsOffAndEveryRepointedTokenKeepsItsPreviousValue() throws {
        let args = ProcessInfo.processInfo.arguments
        if !args.contains("-uirLegacy") && !args.contains("-uirDatumOff") {
            XCTAssertTrue(UIRenewal.datumSurfaces, "DEBUG 기본값이 꺼져 있다 — 검증 도구가 출시본과 다른 화면을 그린다")
        }
        let failures: [String] = withDatumScreen(.surfaces, on: false) {
            XCTAssertFalse(UIRenewal.datumSurfaces, "강제가 먹지 않았다")
            var failures: [String] = []
            for (name, color, light, dark) in legacyTable {
                let l = rgba(color, .light), d = rgba(color, .dark)
                if !l.near(light) { failures.append("\(name) 라이트 \(l) ≠ \(light)") }
                if !d.near(dark) { failures.append("\(name) 다크 \(d) ≠ \(dark)") }
            }
            return failures
        }
        XCTAssertTrue(failures.isEmpty, "플래그가 꺼져 있는데 토큰 값이 바뀌었다(기존 화면이 달라진다): \(failures)")
    }

    /// 2.2 on/final: 색·배경 플래그만 끈 채 잰다(종전에는 기본 실행이 끈 경로였다).
    func testT5_callSiteDecisionsKeepTheirLegacyValuesWhenOff() throws {
        UIRenewal.datumTestOverride[.surfaces] = false
        defer { UIRenewal.datumTestOverride[.surfaces] = nil }
        // 점수: 등급별 4색
        for (score, want) in [(95, DiveColors.statEmerald), (75, DiveColors.statCyan), (55, DiveColors.statAmber), (20, DiveColors.statRose)] {
            XCTAssertTrue(rgba(DiveColors.scoreColor(for: score), .dark).near(rgba(want, .dark)), "scoreColor(\(score))")
        }
        // 출처 뱃지: full = 초록 + 12 % 바탕
        XCTAssertTrue(rgba(DataProvenance.fullRecord.tint, .dark).near(rgba(DiveColors.statEmerald, .dark)))
        XCTAssertEqual(rgba(DataProvenance.fullRecord.badgeFill, .dark).a, 0.12, accuracy: 0.002)
        // 비행 금지 섹션: 머리 글리프 빨강, 종료 초록 체크
        XCTAssertTrue(rgba(NoFlySectionStyle.headerGlyphColor(datum: UIRenewal.datumSurfaces), .light).near(hex(0xDB373B)))
        XCTAssertTrue(rgba(NoFlySectionStyle.endedColor(datum: UIRenewal.datumSurfaces), .light).near(hex(0x2A8654)))
        XCTAssertEqual(NoFlySectionStyle.endedGlyph(datum: UIRenewal.datumSurfaces), "checkmark.circle.fill")
        // 3D 경로: 빨간 튜브·빨간 공
        XCTAssertEqual(RoutePathPalette.progressSegment(datum: false, meanDepth: 18),
                       RoutePathPalette.Style(color: UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0),
                                              emission: UIColor(red: 1.0, green: 0.10, blue: 0.10, alpha: 0.55)))
        XCTAssertEqual(RoutePathPalette.diverMarker(datum: false), UIColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 1))
    }

    func testT5_pickReturnsLegacyWithoutEvaluatingDatumWhenOff() {
        var evaluated = false
        func datumValue() -> Color { evaluated = true; return .blue }
        _ = Datum.pick(.red, datumValue(), on: false)
        XCTAssertFalse(evaluated, "꺼진 경로가 Datum 값을 평가했다")
        XCTAssertTrue(rgba(Datum.pick(.red, .blue, on: false), .light).near(rgba(Color.red, .light)))
        XCTAssertTrue(rgba(Datum.pick(.red, .blue, on: true), .light).near(rgba(Color.blue, .light)))
    }

    // MARK: - T6 Datum 경로(켠 쪽)

    func testT6_scoreIsOneAccentColourForEveryGrade() {
        for score in [0, 20, 49, 50, 69, 70, 89, 90, 100] {
            for look in [Look.light, .dark] {
                XCTAssertTrue(rgba(DiveColors.scoreColor(for: score, datum: true), look).near(rgba(Datum.Color.accent, look)),
                              "점수 \(score)가 액센트가 아니다 [\(look)] — 등급색(초록·빨강)이 남았다")
            }
        }
    }

    func testT6_fullRecordBadgeIsNeutralNotGreen() {
        for look in [Look.light, .dark] {
            let full = rgba(DataProvenance.fullRecord.tint(datum: true), look)
            let partial = rgba(DataProvenance.partiallyMeasured.tint(datum: true), look)
            XCTAssertEqual(full, partial, "Datum에서 '전체 기록'과 '부분 측정'의 색이 다르다 — 색이 판정을 말한다")
            XCTAssertFalse(full.near(rgba(DiveColors.statEmerald, look)), "'전체 기록'이 여전히 초록이다")
            XCTAssertTrue(full.near(rgba(Datum.Color.textSecondary, look)), "'전체 기록'이 중립(text.secondary)이 아니다")
            XCTAssertTrue(rgba(DataProvenance.fullRecord.badgeFill(datum: true), look).near(rgba(Datum.Color.fillTrack, look)))
            XCTAssertEqual(rgba(DataProvenance.fullRecord.badgeFill(datum: true), look),
                           rgba(DataProvenance.partiallyMeasured.badgeFill(datum: true), look))
        }
    }

    func testT6_noFlyEndedIsNeutralAndHasNoCheckmark() {
        let glyph = NoFlySectionStyle.endedGlyph(datum: true)
        XCTAssertFalse(glyph.contains("checkmark"), "최소 대기 종료에 체크마크 — '비행해도 된다'는 판정으로 읽힌다")
        for look in [Look.light, .dark] {
            let ended = rgba(NoFlySectionStyle.endedColor(datum: true), look)
            XCTAssertTrue(ended.near(rgba(Datum.Color.textSecondary, look)), "종료 색이 중립(text.secondary)이 아니다 [\(look)]")
            for state in [Datum.Color.stateClear, Datum.Color.stateCritical] {
                XCTAssertFalse(ended.near(rgba(state, look)))
            }
            let header = rgba(NoFlySectionStyle.headerGlyphColor(datum: true), look)
            XCTAssertFalse(header.near(rgba(Datum.Color.stateCritical, look)), "해제 뒤에도 머리 글리프가 빨강이다")
            XCTAssertTrue(header.near(rgba(Datum.Color.inkNitrogen, look)), "비행 금지 머리 글리프가 질소 잉크가 아니다")
        }
    }

    func testT6_routeIsNeverRedUnderDatum() {
        func hueOf(_ ui: UIColor) -> (h: CGFloat, s: CGFloat) {
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            ui.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            return (h * 360, s)
        }
        for depth in stride(from: 0.0, through: 60.0, by: 0.5) {
            let st = RoutePathPalette.progressSegment(datum: true, meanDepth: depth)
            let (h, _) = hueOf(st.color)
            XCTAssertTrue((190...265).contains(h), "\(depth) m 경로 색상각 \(Int(h))° — 파랑~바이올렛 밖(빨강 계열 금지)")
        }
        let base = RoutePathPalette.baseLine(datum: true)
        XCTAssertLessThan(hueOf(base.color).s, 0.01, "진행 전 경로가 무채색이 아니다")
        XCTAssertEqual(RoutePathPalette.diverMarker(datum: true), .white)
        XCTAssertEqual(RoutePathPalette.segmentDepths([0, 10, 20]), [5, 15])
        XCTAssertEqual(RoutePathPalette.segmentDepths([7]), [])
    }

    // MARK: - T7 수심 램프

    func testT7_depthRampHitsItsAnchorsAndClamps() {
        for (stops, dark) in [(Datum.Ramp.depthDark, true), (Datum.Ramp.depthLight, false)] {
            XCTAssertEqual(stops.map(\.meters), [0, 6, 18, 30, 40])
            for stop in stops {
                let c = Datum.Ramp.depthRGB(meters: stop.meters, dark: dark)
                let want = Datum.Ramp.rgb(stop.hex)
                XCTAssertEqual(c.r, want.r, accuracy: 1.0 / 255); XCTAssertEqual(c.g, want.g, accuracy: 1.0 / 255)
                XCTAssertEqual(c.b, want.b, accuracy: 1.0 / 255)
            }
            let first = Datum.Ramp.rgb(stops[0].hex), last = Datum.Ramp.rgb(stops[4].hex)
            for m in [-5.0, .nan, -.infinity] {
                let c = Datum.Ramp.depthRGB(meters: m, dark: dark)
                XCTAssertEqual(c.r, first.r, accuracy: 1e-6, "\(m) m는 0 m 앵커여야 한다")
            }
            for m in [40.0, 55.0, .infinity] {
                let c = Datum.Ramp.depthRGB(meters: m, dark: dark)
                XCTAssertEqual(c.b, last.b, accuracy: 1e-6, "\(m) m는 마지막 앵커여야 한다")
            }
        }
    }

    func testT7_okLabMidpointLiesBetweenItsEndsInLightness() {
        let a = Datum.Ramp.rgb(0x8CC8F4), b = Datum.Ramp.rgb(0x4BA3EC)
        let mid = Datum.OKLab.mix(a, b, 0.5)
        let la = Datum.OKLab.lab(a).0, lb = Datum.OKLab.lab(b).0, lm = Datum.OKLab.lab(mid).0
        XCTAssertEqual(lm, (la + lb) / 2, accuracy: 1e-6, "OKLab 보간의 명도가 선형이 아니다")
    }

    // MARK: - T8 재지정 표 (소스)

    func testT8_publicTokensRouteToTheirDatumCounterparts() throws {
        let design = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        let map: [(String, String)] = [
            ("depth", "accent"), ("maxDepth", "accent"), ("temperature", "inkTemp"), ("heartRate", "inkHeart"),
            ("ndlWarning", "stateCaution"), ("ndlDanger", "stateCritical"), ("safe", "stateClear"),
            ("iphoneBg", "bgBase"), ("iphoneBgSecondary", "bgBase"), ("iphoneCard", "bgCard"), ("iphoneHeroSurface", "bgCard"),
            ("iphoneDivider", "separator"), ("iphoneLabelPrimary", "textPrimary"), ("iphoneLabelSecondary", "textSecondary"),
            ("iphoneLabelTertiary", "textTertiary"), ("iphoneElevated", "bgRaised"), ("iphoneMuted", "fillTrack"),
            ("chartGrid", "grid"), ("chartAxis", "hairline"), ("statCyan", "accent"),
            ("accentProminent", "accentFill"), ("depthProminent", "accentFill"), ("depthAdaptive", "accent"),
            ("surfaceInterval", "inkNitrogen"), ("ascent", "accent"),
        ]
        for (name, token) in map {
            let slate = "slate" + name.prefix(1).uppercased() + name.dropFirst()
            XCTAssertTrue(design.contains("static var \(name): Color { Datum.pick(\(slate), Datum.Color.\(token)) }"),
                          "DiveColors.\(name) → Datum.Color.\(token) 배선이 없다")
            XCTAssertTrue(design.contains("fileprivate static let \(slate) = "), "\(slate) 레거시 값이 없다")
        }
        // 수온 글리프·값: 플래그 OFF면 `temperature`와 같은 레거시 값, Datum이면 중립(ink.temp는 차트 선에만).
        XCTAssertTrue(design.contains("static var temperatureNonSeries: Color { Datum.pick(slateTemperature, Datum.Color.textSecondary) }"))
        // 안전 의미색 원본(state)과 테두리는 재지정하지 않는다 — 값이 이미 감사 값이거나 중립이다.
        for untouched in ["statEmerald", "statAmber", "statRose", "iphoneCardBorder", "successProminent"] {
            XCTAssertFalse(design.contains("static var \(untouched): Color { Datum.pick("), "\(untouched)는 재지정 대상이 아니다")
        }
        let slate = compact(try source("DiveComputer/SlateTokens.swift"))
        for (name, token) in [("bg", "bgBase"), ("surface", "bgCard"), ("text", "textPrimary"), ("textDim", "textSecondary"),
                              ("current", "accent"), ("ctaFill", "accentFill"), ("overlayAccent", "accentOnDark")] {
            let legacy = "slate" + name.prefix(1).uppercased() + name.dropFirst()
            XCTAssertTrue(slate.contains("static var \(name): Color { Datum.pick(\(legacy), Datum.Color.\(token)) }"),
                          "SlateColors.\(name) → Datum.Color.\(token) 배선이 없다")
        }
    }

    /// 재지정만으로는 닿지 않는 네 화면의 켠 경로 배선 — 각 호출부가 순수 함수에 플래그를 넘긴다.
    func testT8_callSitesPassTheFlagToTheirDatumDecision() throws {
        let design = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        XCTAssertTrue(design.contains("static func scoreColor(for score: Int, datum: Bool = UIRenewal.datumSurfaces) -> Color { if datum { return Datum.Color.accent }"))
        let prov = compact(try source("DiveComputer/DataProvenance.swift"))
        XCTAssertTrue(prov.contains("var tint: Color { tint(datum: UIRenewal.datumSurfaces) }"))
        XCTAssertTrue(prov.contains(".background(Capsule().fill(provenance.badgeFill))"))
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("NoFlySectionStyle.endedColor(datum: UIRenewal.datumSurfaces)"))
        XCTAssertTrue(detail.contains(".foregroundColor(isActive ? DiveColors.ndlDanger : noFlyEndedColor)"))
        XCTAssertTrue(detail.contains("Image(systemName: isActive ? \"airplane.circle.fill\" : noFlyEndedGlyph)"))
        XCTAssertFalse(detail.contains(": DiveColors.safe)"), "비행 금지 섹션이 초록을 직접 칠한다(스위치 우회)")
        let route = compact(try source("DiveComputer/Underwater3DRouteView.swift"))
        XCTAssertTrue(route.contains("let datum = UIRenewal.datumSurfaces"))
        XCTAssertTrue(route.contains("RoutePathPalette.progressSegment(datum: datum, meanDepth: segmentDepths[safe: i] ?? 0)"))
        XCTAssertTrue(route.contains("color: RoutePathPalette.diverMarker(datum: datum)"))
        // 리포트 카드의 평균 심박과 점수 추세: Datum에서 빨강·초록을 쓰지 않는다. 심박 칸은 값만 칠하므로 중립 —
        //   제안서 ink.heart "심박 값은 칠하지 않음"(첫 판은 값을 마젠타 잉크로 칠했다, 리뷰 2026-09-28).
        let report = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(report.contains("color: UIRenewal.datumSurfaces ? DiveColors.iphoneLabelPrimary : DiveColors.statRose)"))
        XCTAssertFalse(report.contains("UIRenewal.datumSurfaces ? DiveColors.heartRate"), "Datum에서 심박 값에 잉크를 칠한다")
        XCTAssertTrue(report.contains("color: UIRenewal.datumSurfaces ? DiveColors.iphoneLabelPrimary : (trend > 2 ? DiveColors.statEmerald"))
        let shared = compact(try source("DiveComputer/HomeSharedSections.swift"))
        XCTAssertTrue(shared.contains(".foregroundColor(UIRenewal.datumSurfaces ? DiveColors.iphoneLabelSecondary : (trend >= 0 ? DiveColors.statEmerald : DiveColors.statRose))"))
        // Today의 최소 대기 종료 카드(Datum): 초록·체크·카드 윗선 장식이 없다.
        let home = compact(try source("DiveComputer/ImprovedHomeView.swift"))
        XCTAssertTrue(home.contains("if UIRenewal.datumSurfaces { noFlyEndedCardDatum(clearedAt: clearedAt) } else { noFlyClearCardLegacy(clearedAt: clearedAt) }"))
        let start = try XCTUnwrap(home.range(of: "private func noFlyEndedCardDatum(clearedAt: Date) -> some View {"))
        let end = try XCTUnwrap(home.range(of: "private func noFlyClearCardLegacy", range: start.upperBound..<home.endIndex))
        let card = String(home[start.upperBound..<end.lowerBound])
        for forbidden in ["statEmerald", "checkmark", "DiveColors.safe", "cardAccent", "statRose", "ndlDanger"] {
            XCTAssertFalse(card.contains(forbidden), "Datum 최소 대기 종료 카드에 \(forbidden)")
        }
    }
    /// 수온 잉크는 차트 계열(로그 상세 프로필의 수온 선과 그 범례 점)에만 간다. 글리프·값 자리는 temperatureNonSeries —
    ///   제안서 ink.temp "수온을 선(추세 차트)으로 그릴 때만". 새 호출부가 생기면 어느 쪽인지 정하고 이 표를 고친다.
    func testT8_temperatureInkReachesOnlyChartSeries() throws {
        let fm = FileManager.default
        let dir = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(fm.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "DiveDesignSystem.swift" })
        var uses: [String: Int] = [:]
        let token = try NSRegularExpression(pattern: #"DiveColors\.temperature\b(?!NonSeries)"#)
        for file in files {
            let text = compact(try String(contentsOf: file, encoding: .utf8)) as NSString
            let n = token.numberOfMatches(in: text as String, range: NSRange(location: 0, length: text.length))
            if n > 0 { uses[file.lastPathComponent] = n }
        }
        XCTAssertEqual(uses, ["DiveLogDetailView.swift": 2], "DiveColors.temperature(수온 잉크)가 차트 계열 밖에서 쓰인다: \(uses)")
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("Circle() .fill(DiveColors.temperature) .frame(width: 8, height: 8)"), "범례 점")
        XCTAssertTrue(detail.contains(".foregroundStyle(DiveColors.temperature) .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))"), "수온 선")
        XCTAssertTrue(detail.contains("Image(systemName: \"thermometer.medium\") .foregroundColor(DiveColors.temperatureNonSeries)"))
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains("label: \"alarm.min_temperature\".localized, color: DiveColors.temperatureNonSeries,"))
        let photo = compact(try source("DiveComputer/PhotoEditor/PhotoEditorView.swift"))
        XCTAssertTrue(photo.contains(".foregroundColor(DiveColors.temperatureNonSeries)"))
    }

    // MARK: - T9 레거시 카드 모디파이어 (플래그 OFF 분기 = 변경 전 소스)

    /// 기대값은 171952b7(이 레인 이전)의 본문을 같은 compact 규칙으로 접은 것이다. Datum 분기만 새로 생겼고, else 분기는
    ///   한 글자도 바뀌지 않아야 한다 — 플래그를 끈 화면이 오늘과 같다는 약속(§1.10)의 소스 쪽 증거.
    func testT9_legacyCardModifierBranchesAreThePreChangeSource() throws {
        let design = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        func body(_ from: String, _ to: String) throws -> String { try slice(design, from: from, to: to) }

        let glass = try body("struct GlassCardModifier: ViewModifier {", "extension View { func glassCard(")
        XCTAssertTrue(glass.contains("if UIRenewal.datumSurfaces {"), "GlassCardModifier가 플래그로 갈리지 않는다")
        XCTAssertTrue(glass.hasSuffix("} else { content .padding(padding) .background(DiveColors.iphoneCard) .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius)) .overlay( RoundedRectangle(cornerRadius: DiveColors.cardRadius) .stroke(DiveColors.iphoneCardBorder, lineWidth: 1) ) } } } "),
                      "GlassCardModifier 레거시 분기가 변경 전과 다르다 — \(glass)")

        let premium = try body("struct PremiumCardModifier: ViewModifier {", "extension View { func premiumCard(")
        XCTAssertTrue(premium.contains("if UIRenewal.datumSurfaces {"), "PremiumCardModifier가 플래그로 갈리지 않는다")
        XCTAssertTrue(premium.hasSuffix("} else { content .padding(level.padding) .frame(maxWidth: .infinity, alignment: .leading) .background(level.surface) .clipShape(RoundedRectangle(cornerRadius: level.radius, style: .continuous)) .overlay( RoundedRectangle(cornerRadius: level.radius, style: .continuous) .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5) ) } } } "),
                      "PremiumCardModifier 레거시 분기가 변경 전과 다르다 — \(premium)")

        let accent = try body("struct CardAccentLine: ViewModifier {", "extension View { func cardAccent(")
        XCTAssertTrue(accent.contains("if UIRenewal.datumSurfaces { content } else { legacy(content) }"))
        XCTAssertTrue(accent.contains("private func legacy(_ content: Content) -> some View { content .overlay(alignment: .top) { Rectangle() .fill(color.opacity(0.25)) .frame(height: 1) .clipShape( UnevenRoundedRectangle( topLeadingRadius: DiveColors.cardRadius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: DiveColors.cardRadius ) ) } } }"),
                      "CardAccentLine 레거시 윗선이 변경 전과 다르다 — \(accent)")

        // 레거시 분기가 읽는 여백·반경·표면(DiveCardLevel)도 이 레인에서 바뀌지 않았다.
        let level = try body("enum DiveCardLevel {", "struct PremiumCardModifier")
        XCTAssertEqual(level, " case hero, large, medium, compact var padding: CGFloat { switch self { case .hero: return DiveSpacing.xxl case .large: return DiveSpacing.xl case .medium: return DiveSpacing.lg case .compact: return DiveSpacing.md + 2 } } var radius: CGFloat { switch self { case .hero, .large, .medium: return DiveColors.cardRadius case .compact: return DiveColors.cardRadiusSm } } var surface: Color { self == .hero ? DiveColors.iphoneHeroSurface : DiveColors.iphoneCard } } ")
    }
}
