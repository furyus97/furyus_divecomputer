//
//  DatumClassicGateTests.swift
//  DiveComputerTests
//
//  2.2 (오너 결정 2026-09-28 추가 결정 5) — 아이폰 쪽 워치 클래식 스위치는 **한 곳**(DatumClassicGate)이고,
//  꺼진 롤백 경로는 2.2(154)와 같다(테마·테마 선택은 Datum 클래식이 꺼졌을 때만 보인다).
//
//   · 도우미 본문은 아이폰의 클래식 플래그 UIRenewal.datumClassic(워치 플래그의 짝, 2.2 on/final Release ON) 한 줄이다.
//   · '다이빙 디스플레이'의 클래식 섹션 분기 · 클래식 설명 · 미리보기 · v1 색 테마 팔레트가 모두 이 도우미를 읽고,
//     그 파일들은 클래식 플래그를 직접 읽지 않는다(같은 화면의 탭 바 아래 여백만 시스템 탭 바 술어 UIRenewal.usesSystemTabBar를 읽는다).
//   · 꺼진 경로의 테마 선택은 154와 같다: 여섯 프리셋 + 사용자 지정, 고르면 applyTheme(프리셋 색 한 번에), 색을 직접 만지면 사용자 지정.
//   · v1 팔레트: 꺼지면 저장값의 팔레트(154의 다섯 값), 켜지면 classicDark. 아이폰·워치 두 사본은 같은 파일이다.
//   · 155가 지운 테마 이름 두 키(display.theme.garmin · display.theme.mk3i)는 두 타깃 14개 언어에 154 값으로 돌아왔다.
//   워치 watch Watch AppTests/DatumClassicGateTests가 워치 화면 쪽을 같은 규칙으로 고정한다.
//

import XCTest
import SwiftUI
@testable import DiveComputer

final class DatumClassicGateTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝)을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[line.startIndex..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
    private func rgb(_ color: Color) -> [Float] {
        let r = color.resolve(in: EnvironmentValues())
        return [r.red, r.green, r.blue]
    }
    private func assertRGB(_ color: Color, _ expected: [Float], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let got = rgb(color)
        for (g, e) in zip(got, expected) {
            XCTAssertEqual(g, e, accuracy: 0.01, "\(message): \(got) ≠ \(expected)", file: file, line: line)
        }
    }

    /// 154 팔레트의 수심 색(각 테마를 구별하는 값) — DiveColorTheme.swift의 리터럴 그대로.
    private let depth154: [DisplayColorTheme: [Float]] = [
        .classicDark: [0.0, 0.90, 1.0], .oceanBlue: [0.30, 0.80, 1.0], .garminStyle: [1.0, 0.85, 0.0],
        .mk3iStyle: [0.0, 1.0, 0.0], .highContrast: [1.0, 1.0, 1.0],
    ]

    // MARK: - 한 곳

    /// 2.2 on/final에서 의도적으로 바꾼 기대값: 도우미 본문 UIRenewal.phase8Datum → UIRenewal.datumClassic(화면별 플래그가 생기면
    ///   '이 한 줄만 바뀐다'던 그 한 줄), DEBUG 기본값 꺼짐 → 켜짐(출시 구성 = Release ON, 추가 결정 5). 꺼진 경로는 강제로 확인한다.
    func testTheGateIsOneHelperReadingThePhoneDatumFlag() throws {
        let gate = compact(try source("DiveComputer/DatumClassicGate.swift"))
        XCTAssertTrue(gate.contains("enum DatumClassicGate { static var isOn: Bool { UIRenewal.datumClassic } }"),
                      "DatumClassicGate가 아이폰 클래식 플래그 한 줄이 아니다 — \(gate)")
        withDatumScreen(.classic, on: false) { XCTAssertFalse(DatumClassicGate.isOn, "클래식 플래그를 꺼도 도우미가 켜져 있다") }
        withDatumScreen(.classic, on: true) { XCTAssertTrue(DatumClassicGate.isOn, "클래식 플래그를 켜도 도우미가 꺼져 있다") }
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDatumOff") else { return }
        XCTAssertTrue(DatumClassicGate.isOn, "검증 도구(DEBUG)의 기본값이 출시본(ON)과 다르다")
    }

    func testEveryClassicSettingPreviewAndPaletteSiteReadsTheGate() throws {
        let config = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        XCTAssertTrue(config.contains("if DatumClassicGate.isOn && vm.settings.watchDisplayConfig.useLegacyDiveLayout { datumClassicFieldsSection } else if vm.settings.watchDisplayConfig.useLegacyDiveLayout { themePresetSection accentColorSection individualColorsSection scubaSettingsSection } else { technicalBarSection }"),
                      "'다이빙 디스플레이'의 클래식 테마·색 섹션이 DatumClassicGate로 갈리지 않는다(또는 꺼진 경로가 154와 다르다)")
        XCTAssertTrue(config.contains("subtitle: (DatumClassicGate.isOn ? \"display.layout_classic_desc_datum\" : \"display.layout_classic_desc\").localized"),
                      "클래식 설명이 DatumClassicGate로 갈리지 않는다 — 꺼진 경로는 154의 '색상 커스텀 가능' 문구여야 한다")
        let preview = compact(try source("DiveComputer/WatchDisplayPreview.swift"))
        XCTAssertTrue(preview.contains("case .classic: if DatumClassicGate.isOn { DatumClassicHeroPreview(model: model) } else { ClassicHeroPreview(model: model) }"),
                      "클래식 미리보기가 DatumClassicGate로 갈리지 않는다")
        for file in ["DiveComputer/DiveColorTheme.swift", "watch Watch App/DiveColorTheme.swift"] {
            XCTAssertTrue(compact(try source(file)).contains("static func theme(for style: DisplayColorTheme, datumClassic: Bool = DatumClassicGate.isOn) -> DiveColorTheme { if datumClassic { return classicDark } switch style {"),
                          "\(file): v1 테마 팔레트가 DatumClassicGate로 갈리지 않는다")
        }
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum을 읽지 않는다' → '클래식 플래그(datumClassic)를 직접 읽지 않고, 읽는
        //   UIRenewal 플래그는 탭 바 아래 여백의 datumNavigation 하나뿐'. 병합 상태에서 이 검사가 실패한 이유가 바로 그 여백(iphonepolish)이
        //   전체 플래그 phase8Datum을 읽어 클래식 판정과 구분되지 않던 것이다.
        //   리뷰 반영(2026-09-28)으로 다시 의도적으로 바꾼 기대값: 그 여백은 datumNavigation이 아니라 보이는 시스템 탭 바 술어
        //   UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation)를 읽는다(DatumBottomClearanceTests B5).
        for file in ["DiveComputer/WatchDisplayConfigView.swift", "DiveComputer/WatchDisplayPreview.swift",
                     "DiveComputer/WatchDisplayPreviewDatum.swift", "DiveComputer/DiveColorTheme.swift"] {
            let src = compact(try source(file))
            XCTAssertFalse(src.contains("phase8Datum"), "\(file)이 나뉘기 전 전체 플래그를 읽는다")
            XCTAssertFalse(src.contains("UIRenewal.datumClassic"),
                           "\(file)이 클래식 플래그를 직접 읽는다 — 클래식 판정은 DatumClassicGate 한 곳이어야 한다")
            let reads = src.components(separatedBy: "UIRenewal.").dropFirst().map { String($0.prefix(while: { $0.isLetter || $0.isNumber })) }
            let allowed = file == "DiveComputer/WatchDisplayConfigView.swift" ? ["usesSystemTabBar"] : []
            XCTAssertEqual(reads, allowed, "\(file)이 읽는 UIRenewal 플래그가 다르다 — \(reads)")
        }
        XCTAssertTrue(config.contains(".padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))"),
                      "'다이빙 디스플레이'의 탭 바 아래 여백이 보이는 시스템 탭 바 술어를 읽지 않는다")
    }

    // MARK: - 꺼진 경로 = 154

    /// 꺼진 경로의 테마 선택은 154와 같다 — 여섯 프리셋 + 사용자 지정, 고르면 applyTheme, 색을 만지면 사용자 지정으로.
    func testTheFlagOffThemePickerIsThe154One() throws {
        XCTAssertEqual(WatchDisplayTheme.allCases, [.classicDark, .ocean, .sunset, .nightDive, .tech, .highContrast, .custom])
        let config = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        let picker = try slice(config, from: "private var themePresetSection: some View {", to: "private var datumClassicFieldsSection: some View {")
        for required in ["sectionHeader(\"display.section.theme\".localized)", "Text(\"display.theme_desc\".localized)",
                         "ForEach(WatchDisplayTheme.allCases) { theme in", "vm.settings.watchDisplayConfig.applyTheme(theme)"] {
            XCTAssertTrue(picker.contains(required), "꺼진 경로의 테마 선택이 154와 다르다 — \(required) 없음")
        }
        // 프리셋을 고르면 세 색이 한 번에 바뀐다(154와 같은 모델 동작).
        var c = WatchDisplayConfig.default
        c.applyTheme(.sunset)
        XCTAssertEqual(c.theme, .sunset)
        XCTAssertEqual([c.accentRed, c.accentGreen, c.accentBlue], [1.00, 0.55, 0.20])
        XCTAssertEqual([c.maxRingColorR, c.maxRingColorG, c.maxRingColorB], [1.00, 0.75, 0.30])
        c.markCustomIfNeeded()
        XCTAssertEqual(c.theme, .custom)
    }

    /// 꺼지면 저장된 v1 테마의 팔레트(154의 다섯 값), 켜지면 저장값과 무관하게 classicDark.
    func testThePaletteFollowsTheStoredThemeOnlyWhileDatumClassicIsOff() throws {
        XCTAssertEqual(Set(depth154.keys), Set(DisplayColorTheme.allCases))
        for theme in DisplayColorTheme.allCases {
            let expected = try XCTUnwrap(depth154[theme])
            assertRGB(DiveColorTheme.theme(for: theme, datumClassic: false).depthColor, expected, "\(theme), Datum 클래식 꺼짐")
            assertRGB(DiveColorTheme.theme(for: theme, datumClassic: true).depthColor, depth154[.classicDark]!, "\(theme), Datum 클래식 켜짐")
        }
        let distinct = Set(DisplayColorTheme.allCases.map { rgb(DiveColorTheme.theme(for: $0, datumClassic: false).depthColor).map { Int(($0 * 100).rounded()) } })
        XCTAssertEqual(distinct.count, 5, "꺼진 경로의 v1 팔레트가 다섯이 아니다")
        assertRGB(DiveColorTheme.theme(for: .oceanBlue, datumClassic: false).background, [0.02, 0.05, 0.15], "oceanBlue 배경, 꺼짐")
        assertRGB(DiveColorTheme.theme(for: .oceanBlue, datumClassic: true).background, [0, 0, 0], "oceanBlue 배경, 켜짐")
        // 기본 인자는 도우미다 — 클래식을 끈 롤백 구성에서는 154와 같고, 출시 구성(켜짐)에서는 classicDark다.
        //   2.2 on/final: 종전에는 기본 실행이 꺼진 구성이었다 — 지금은 클래식 플래그만 강제로 끄고 잰다.
        withDatumScreen(.classic, on: false) {
            assertRGB(DiveColorTheme.theme(for: .mk3iStyle).depthColor, depth154[.mk3iStyle]!, "기본 인자(DatumClassicGate 꺼짐)")
        }
        withDatumScreen(.classic, on: true) {
            assertRGB(DiveColorTheme.theme(for: .mk3iStyle).depthColor, depth154[.classicDark]!, "기본 인자(DatumClassicGate 켜짐)")
        }
    }

    /// 두 사본은 한 파일이다 — 한쪽만 되돌리면 아이폰 미리보기와 워치가 다른 팔레트를 말한다.
    func testBothDiveColorThemeCopiesAreTheSameFile() throws {
        XCTAssertEqual(try source("DiveComputer/DiveColorTheme.swift"), try source("watch Watch App/DiveColorTheme.swift"))
        let theme = compact(try source("DiveComputer/DiveColorTheme.swift"))
        for palette in ["classicDark", "oceanBlue", "garminStyle", "mk3iStyle", "highContrast"] {
            XCTAssertEqual(theme.components(separatedBy: "static let \(palette) = DiveColorTheme(").count - 1, 1, "\(palette) 팔레트가 없다")
            XCTAssertTrue(theme.contains("case .\(palette): return \(palette)"), "theme(for:)에 \(palette) 분기가 없다")
        }
    }

    // MARK: - 문자열

    /// 155가 지운 두 키가 두 타깃 14개 언어에 154 값으로 돌아왔다(한 번씩).
    func testThe154ThemeNamesAreBackInEveryLocaleOnBothTargets() throws {
        let expected154: [String: [String: String]] = [
            "en": ["display.theme.garmin": "Garmin", "display.theme.mk3i": "Shearwater"],
            "ko": ["display.theme.garmin": "가민", "display.theme.mk3i": "쉐어워터"],
        ]
        for target in ["DiveComputer", "watch Watch App"] {
            for loc in Self.locales {
                let file = try source("\(target)/\(loc).lproj/Localizable.strings")
                for key in ["display.theme.garmin", "display.theme.mk3i"] {
                    let lines = file.split(separator: "\n").filter { $0.hasPrefix("\"\(key)\" = \"") }
                    XCTAssertEqual(lines.count, 1, "\(target)/\(loc): \(key)가 \(lines.count)번 있다(없거나 중복)")
                    let value = expected154[loc]?[key] ?? (key == "display.theme.garmin" ? "Garmin" : "Shearwater")
                    XCTAssertEqual(lines.first.map(String.init), "\"\(key)\" = \"\(value)\";", "\(target)/\(loc): \(key)가 154 값이 아니다")
                }
            }
        }
    }
}
