//
//  DatumClassicGateTests.swift
//  watch Watch AppTests
//
//  2.2 (오너 결정 2026-09-28 추가 결정 5) — 워치 클래식의 Datum 스위치는 **한 곳**(DatumClassicGate)이고,
//  꺼진 롤백 경로는 2.2(154)와 같다.
//
//   · 도우미 본문은 워치 클래식 플래그 UIRenewal.datumClassic(2.2 on/final 화면별 플래그, Release ON) 한 줄이다.
//   · 클래식을 가르는 네 자리(클래식 본문 · 정지/감압 카드 타일 · 상단 배너의 시계 비킴 · v1 색 테마 팔레트)는 모두 이 도우미를
//     읽고, 클래식 파일은 클래식 플래그를 직접 읽지 않는다 — 한 자리만 다른 플래그를 읽으면 테마는 돌아왔는데
//     화면은 Datum이거나 그 반대인 조합이 생긴다.
//   · 팔레트: 꺼지면 저장된 v1 테마의 팔레트(154의 다섯 값), 켜지면 저장값과 무관하게 classicDark.
//   · 플래그 토큰(리뷰 지적 2026-09-28): 호출부만 보는 검사는 **토큰을 거친** 플래그 읽기를 못 본다 — 롤백 클래식 3페이지의 나침반이
//     DiveColors.figmaCyan → DatumWatchPalette.accent(legacy:) → (지금은 팔레트 플래그 datumFreedivePalette)로 플래그를 읽고 있었다. 플래그를 따르는
//     DiveColors 토큰을 DiveDesignSystem에서 도출하고, legacyBody에서 출발해 같은 파일의 View·Color 멤버와 구조체를 따라간 롤백 클래식
//     전체(+ 정지·감압 카드, 상단 배너 셋)에 그 토큰·DatumWatchPalette·UIRenewal이 없음을 고정한다. 클래식의 보드 밖 액센트는
//     DatumClassicGate.accent 하나다.
//   · Ready 롤백도 같은 규칙(리뷰 지적 2026-09-28): Ready 플래그(datumReady)만 끈 옛 오버레이(legacyReadyModeOverlayView)가 READY·수심·해수
//     표시를 DiveColors.figmaCyan으로 그려, 팔레트 플래그(Release ON)를 따라 보드 블루가 됐다 — '화면별 플래그 한 줄로 154로'가 Ready에서
//     픽셀 단위로 성립하지 않았다. 같은 도출 토큰으로 그 본문을 검사한다(Ready 쪽 다른 계약은 DatumReadyOverlayTests).
//   아이폰 DiveComputerTests/DatumClassicGateTests가 설정 화면·미리보기·문자열 쪽을 같은 규칙으로 고정한다.
//

import XCTest
import SwiftUI
@testable import watch_Watch_App

final class DatumClassicGateTests: XCTestCase {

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

    /// 2.2 on/final에서 의도적으로 바꾼 기대값: 도우미 본문 UIRenewal.phase8Datum → UIRenewal.datumClassic('화면별 플래그로 나뉘면 이 한 줄만
    ///   바뀐다'던 그 한 줄), DEBUG 기본값 꺼짐 → 켜짐(출시 구성 = Release ON, 추가 결정 5). 꺼진 경로는 강제로 확인한다.
    func testTheGateIsOneHelperReadingTheWatchDatumFlag() throws {
        let gate = compact(try source("watch Watch App/DatumClassicGate.swift"))
        XCTAssertTrue(gate.contains("enum DatumClassicGate { static var isOn: Bool { UIRenewal.datumClassic } }"),
                      "DatumClassicGate가 워치 클래식 플래그 한 줄이 아니다 — \(gate)")
        withDatumScreen(.classic, on: false) { XCTAssertFalse(DatumClassicGate.isOn, "클래식 플래그를 꺼도 도우미가 켜져 있다") }
        withDatumScreen(.classic, on: true) { XCTAssertTrue(DatumClassicGate.isOn, "클래식 플래그를 켜도 도우미가 꺼져 있다") }
        guard datumRunsWithShippingDefaults else { return }
        XCTAssertTrue(DatumClassicGate.isOn, "검증 도구(DEBUG)의 기본값이 출시본(ON)과 다르다")
    }

    func testEveryClassicSiteReadsTheGateAndNotTheFlag() throws {
        let screen = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(screen.contains("if useLegacyLayout { if DatumClassicGate.isOn { datumClassicBody } else { legacyBody } } else {"),
                      "클래식 본문이 DatumClassicGate로 갈리지 않는다")
        let datum = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertTrue(datum.contains("static var tileOpacity: Double { DatumClassicGate.isOn ? 0 : 1 }"),
                      "정지·감압 카드 타일이 DatumClassicGate를 읽지 않는다")
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(main.contains("private var classicClockNotchBanners: Bool { ClassicTopBannerLayout.appliesClockNotch(useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout, datum: DatumClassicGate.isOn) }"),
                      "상단 배너의 시계 비킴이 DatumClassicGate를 읽지 않는다")
        let theme = compact(try source("watch Watch App/DiveColorTheme.swift"))
        XCTAssertTrue(theme.contains("static func theme(for style: DisplayColorTheme, datumClassic: Bool = DatumClassicGate.isOn) -> DiveColorTheme { if datumClassic { return classicDark } switch style {"),
                      "v1 테마 팔레트가 DatumClassicGate로 갈리지 않는다(켜져 있으면 저장값과 무관하게 classicDark여야 한다)")
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum을 읽지 않는다' → '어떤 UIRenewal Datum 플래그도 직접 읽지 않는다'
        //   (나뉜 뒤에는 클래식 판정을 우회하는 길이 클래식 플래그뿐 아니라 다른 화면의 플래그이기도 하다).
        for file in ["watch Watch App/ScubaMainScreenV2.swift", "watch Watch App/Components/Datum/DatumClassicScreen.swift",
                     "watch Watch App/DiveColorTheme.swift", "watch Watch App/ClassicTopBanner.swift"] {
            let src = compact(try source(file))
            XCTAssertFalse(src.contains("phase8Datum"), "\(file)이 나뉘기 전 전체 플래그를 읽는다")
            XCTAssertFalse(src.contains("UIRenewal.datum"),
                           "\(file)이 Datum 플래그를 직접 읽는다 — 클래식 판정은 DatumClassicGate 한 곳이어야 한다")
        }
        // DiveMainView의 Datum 플래그 직접 읽기는 Ready 오버레이의 Ready 플래그 하나뿐이다(Ready는 클래식이 아니다 — 제 플래그 datumReady).
        //   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum 읽기 수 = Ready 분기 수' → 'UIRenewal.datum 읽기는 datumReady 한 번(Ready 분기)'.
        XCTAssertEqual(main.components(separatedBy: "UIRenewal.datum").count - 1, 1, "DiveMainView가 Ready 밖에서 Datum 플래그를 직접 읽는다 — 클래식이면 DatumClassicGate로")
        XCTAssertEqual(main.components(separatedBy: "if UIRenewal.datumReady { DatumReadyOverlay(").count - 1, 1, "Ready 오버레이가 Ready 플래그로 갈리지 않는다")
    }

    // MARK: - 팔레트

    /// 꺼지면 저장된 v1 테마의 팔레트(154의 다섯 값), 켜지면 저장값과 무관하게 classicDark.
    func testThePaletteFollowsTheStoredThemeOnlyWhileDatumClassicIsOff() throws {
        XCTAssertEqual(Set(depth154.keys), Set(DisplayColorTheme.allCases))
        for theme in DisplayColorTheme.allCases {
            let expected = try XCTUnwrap(depth154[theme])
            assertRGB(DiveColorTheme.theme(for: theme, datumClassic: false).depthColor, expected, "\(theme), Datum 클래식 꺼짐")
            assertRGB(DiveColorTheme.theme(for: theme, datumClassic: true).depthColor, depth154[.classicDark]!, "\(theme), Datum 클래식 켜짐")
        }
        // 다섯 팔레트는 서로 다르다(155처럼 하나로 뭉개지지 않았다).
        let distinct = Set(DisplayColorTheme.allCases.map { rgb(DiveColorTheme.theme(for: $0, datumClassic: false).depthColor).map { Int(($0 * 100).rounded()) } })
        XCTAssertEqual(distinct.count, 5, "꺼진 경로의 v1 팔레트가 다섯이 아니다")
        // 배경까지 테마를 따르는 유일한 팔레트(Ocean Blue) — 수심 색만이 아니라 팔레트 전체가 돌아왔다.
        assertRGB(DiveColorTheme.theme(for: .oceanBlue, datumClassic: false).background, [0.02, 0.05, 0.15], "oceanBlue 배경, 꺼짐")
        assertRGB(DiveColorTheme.theme(for: .oceanBlue, datumClassic: true).background, [0, 0, 0], "oceanBlue 배경, 켜짐")
        // 기본 인자는 도우미다 — 클래식을 끈 롤백 구성에서는 154와 같고, 출시 구성(켜짐)에서는 classicDark다.
        //   2.2 on/final: 종전에는 기본 실행이 꺼진 구성이었다 — 지금은 클래식 플래그만 강제로 끄고 잰다.
        withDatumScreen(.classic, on: false) {
            assertRGB(DiveColorTheme.theme(for: .garminStyle).depthColor, depth154[.garminStyle]!, "기본 인자(DatumClassicGate 꺼짐)")
        }
        withDatumScreen(.classic, on: true) {
            assertRGB(DiveColorTheme.theme(for: .garminStyle).depthColor, depth154[.classicDark]!, "기본 인자(DatumClassicGate 켜짐)")
        }
    }

    /// 꺼진 경로의 나머지 두 자리도 154(및 155의 클래식 잘림 수정)와 같다.
    ///   2.2 on/final: 종전에는 기본 실행이 꺼진 구성일 때만 확인했다 — 지금은 클래식 플래그만 강제로 끄고 확인하고, 켠 쪽(출시 구성)도 본다.
    func testTheFlagOffClassicKeepsItsTilesAndTheClockNotch() {
        withDatumScreen(.classic, on: false) {
            XCTAssertEqual(DatumClassicOverride.tileOpacity, 1, "꺼진 클래식에서 정지·감압 카드의 타일이 사라졌다")
            XCTAssertTrue(ClassicTopBannerLayout.appliesClockNotch(useLegacyLayout: true, datum: DatumClassicGate.isOn),
                          "꺼진 클래식에서 155의 시계 비킴 수정이 빠졌다")
        }
        withDatumScreen(.classic, on: true) {
            XCTAssertEqual(DatumClassicOverride.tileOpacity, 0, "켠 클래식에서 정지·감압 카드의 타일이 남았다")
            XCTAssertFalse(ClassicTopBannerLayout.appliesClockNotch(useLegacyLayout: true, datum: DatumClassicGate.isOn),
                           "켠 클래식이 Datum 배너 대신 시계 비킴 배너를 그린다")
        }
    }

    // MARK: - 플래그를 따르는 색 토큰 (리뷰 지적 2026-09-28)

    /// 캔버스처럼 접힌 소스에서, `open` 위치의 여는 중괄호와 짝이 맞는 닫는 중괄호 사이(본문)를 잘라 낸다.
    private func braceBody(_ s: String, openingAt open: String.Index) -> String {
        var depth = 0
        var i = open
        while i < s.endIndex {
            if s[i] == "{" { depth += 1 }
            if s[i] == "}" {
                depth -= 1
                if depth == 0 { return String(s[s.index(after: open)..<i]) }
            }
            i = s.index(after: i)
        }
        return String(s[open...])
    }
    /// `pattern`(첫 캡처 = 이름, 여는 중괄호로 끝난다)에 맞는 모든 선언 — 이름 → 본문들(같은 이름이 여러 타입에 있을 수 있다).
    ///   `withSignature`면 선언부(매개변수 기본값 포함)도 붙인다 — 기본 인자로 들어오는 색도 그 선언이 그리는 색이다.
    private func declarations(_ s: String, _ pattern: String, withSignature: Bool = false) throws -> [String: [String]] {
        let re = try NSRegularExpression(pattern: pattern)
        var out: [String: [String]] = [:]
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let name = Range(m.range(at: 1), in: s), let whole = Range(m.range, in: s) else { continue }
            let body = braceBody(s, openingAt: s.index(before: whole.upperBound))
            out[String(s[name]), default: []].append(withSignature ? String(s[whole]) + body : body)
        }
        return out
    }
    private func words(_ s: String) -> Set<String> {
        Set(s.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted).filter { !$0.isEmpty })
    }

    /// 워치 Datum 플래그를 따르는 DiveColors 색 토큰 — 손으로 쓴 목록이 아니라 DiveDesignSystem에서 **도출한다**:
    ///   본문이 DatumWatchPalette나 UIRenewal을 읽는 static var/func, 그리고 그런 토큰을 부르는 static var/func(고정점까지).
    ///   토큰 하나가 새로 플래그를 따르게 되면 아래 롤백 클래식 검사에 저절로 들어온다.
    private func flagDependentDiveColorTokens() throws -> Set<String> {
        let ds = compact(try source("watch Watch App/DiveDesignSystem.swift"))
        var decls = try declarations(ds, #"static var (\w+): Color \{"#)
        for (name, bodies) in try declarations(ds, #"static func (\w+)\b[^{]*?-> Color \{"#) { decls[name, default: []] += bodies }
        var dependent = Set(decls.filter { $0.value.contains { $0.contains("DatumWatchPalette") || $0.contains("UIRenewal.") } }.keys)
        var changed = true
        while changed {
            changed = false
            for (name, bodies) in decls where !dependent.contains(name)
                && bodies.contains(where: { !words($0).isDisjoint(with: dependent) }) {
                dependent.insert(name)
                changed = true
            }
        }
        return dependent
    }

    /// 롤백 클래식(DatumClassicGate가 꺼졌을 때 그려지는 것) 전부 — 이름 → 본문.
    ///   ScubaMainScreenV2: legacyBody에서 출발해 본문이 부르는 같은 파일의 View·Color 멤버(var/func)와 View 구조체를 끝까지 따라간다
    ///   (헤더·수심·MAX 링·상승 속도·하단 카드 네 장·나침반 카드와 테이프·시스템 정보 칸·원인 칩 …). 파일 상단의 공용 색 상수
    ///   (카드 바탕·라벨 회색·페이지 점 brandCyan)도 넣는다.
    ///   DiveMainView: 클래식만 쓰는 bottomOverride 카드 둘(안전정지 · 감압)과 클래식 상단 배너 셋. ClassicTopBanner.swift는 파일 전체.
    private func rollbackClassicSurfaces() throws -> [String: [String]] {
        let screen = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let screenStart = try XCTUnwrap(screen.range(of: "struct ScubaMainScreenV2: View {"))
        var members = try declarations(screen, #"(?:private |fileprivate )?var (\w+): (?:some View|Color) \{"#, withSignature: true)
        for (name, bodies) in try declarations(screen, #"(?:private |fileprivate )?func (\w+)\b[^{]*?-> (?:some View|Color) \{"#,
                                               withSignature: true) {
            members[name, default: []] += bodies
        }
        members["body"] = nil                        // 구조체마다 있다 — 구조체 본문 전체로 대신 따라간다
        var structs = try declarations(screen, #"struct (\w+): View \{"#, withSignature: true)
        structs["ScubaMainScreenV2"] = nil           // 화면 전체 — 따라가면 V5 보드까지 들어온다
        var out: [String: [String]] = ["(file preamble)": [String(screen[screen.startIndex..<screenStart.lowerBound])]]
        var visited: Set<String> = ["legacyBody"]
        var queue = ["legacyBody"]
        while let name = queue.popLast() {
            for b in (members[name] ?? []) + (structs[name] ?? []) {
                out[name, default: []].append(b)
                for w in words(b) where !visited.contains(w) && (members[w] != nil || structs[w] != nil) {
                    visited.insert(w)
                    queue.append(w)
                }
            }
        }
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        // on/final 병합(2026-09-28): datumclassic이 Datum 쪽 종전 띠(safetyStopIncompleteStrip)를 지우고 DatumTopBanner로 바꿨다 — 그
        //   이름은 이제 없다. 세 배너 본문의 롤백 가지(ClassicTopBanner)는 아래 세 이름에 그대로 들어 있다.
        for name in ["safetyStopFooter", "decoBottomCard", "alarmBannerTappable", "safetyStopIncompleteBanner",
                     "batteryWarningBanner"] {
            let anchor = try XCTUnwrap(main.range(of: "private var \(name): some View {"), "DiveMainView.\(name)를 찾지 못했다")
            out["DiveMainView.\(name)"] = [braceBody(main, openingAt: main.index(before: anchor.upperBound))]
        }
        out["ClassicTopBanner.swift"] = [compact(try source("watch Watch App/ClassicTopBanner.swift"))]
        return out
    }

    /// 도출이 실제로 동작한다 — 오늘 플래그를 따르는 일곱 토큰(ascentColor(for:)는 ascent를 돌려준다)이 모두 잡히고, 154의 원값(pressureCyan)과 상태 상수는 잡히지 않는다.
    func testFlagDependentColorTokensAreDerivedFromTheDesignSystem() throws {
        let tokens = try flagDependentDiveColorTokens()
        for known in ["figmaCyan", "v5AccentBlue", "depth", "surfaceInterval", "ascent", "depthColor", "ascentColor"] {
            XCTAssertTrue(tokens.contains(known), "플래그를 따르는 토큰 \(known)을 도출하지 못했다 — 도출된 것: \(tokens.sorted())")
        }
        for constant in ["pressureCyan", "figmaGreen", "figmaRed", "figmaYellow", "figmaOrange", "ndlColor", "v5ReferenceBlue"] {
            XCTAssertFalse(tokens.contains(constant), "\(constant)는 플래그와 무관한 상수인데 플래그 토큰으로 도출됐다")
        }
    }

    /// 롤백 클래식은 플래그를 따르는 색을 하나도 그리지 않는다 — 클래식 판정은 DatumClassicGate 한 곳이고, 토큰을 거쳐도 마찬가지다.
    ///   이것이 깨지면 화면별 플래그로 나눈 뒤 클래식만 꺼도(롤백) 그 자리에 보드 블루가 남아 154와 달라진다.
    func testTheRollbackClassicDrawsNoFlagDependentColor() throws {
        let tokens = try flagDependentDiveColorTokens()
        let surfaces = try rollbackClassicSurfaces()
        // 따라가기가 실제로 동작한다 — 찾을 것을 못 찾아 통과하지 않는다.
        for required in ["legacyBody", "headerSection", "depthSection", "ascentRateCard", "bottomCardContent", "tripleCardsPage",
                         "gasCard", "compassCard", "batteryInfoCard", "classicDepthColor", "classicAscentColor",
                         "V5CompassCardContent", "CompassTapeBar", "MaxDepthRing", "CompactMetricCard", "StatusBadge", "SysInfoCell"] {
            XCTAssertNotNil(surfaces[required], "롤백 클래식 따라가기가 \(required)에 닿지 않았다 — 찾은 것: \(surfaces.keys.sorted())")
        }
        let forbidden = try tokens.map { try NSRegularExpression(pattern: #"DiveColors\.\#($0)\b"#) }
        for (name, bodies) in surfaces {
            for b in bodies {
                let range = NSRange(b.startIndex..., in: b)
                for re in forbidden where re.firstMatch(in: b, range: range) != nil {
                    XCTFail("롤백 클래식 \(name)이 플래그를 따르는 색 \(re.pattern)을 그린다 — DatumClassicGate.accent(보드 밖 액센트) 또는 154의 상수로")
                }
                XCTAssertFalse(b.contains("DatumWatchPalette"), "롤백 클래식 \(name)이 DatumWatchPalette(워치 Datum 플래그)를 읽는다")
                XCTAssertFalse(b.contains("UIRenewal."), "롤백 클래식 \(name)이 UIRenewal 플래그를 직접 읽는다 — 클래식 판정은 DatumClassicGate로")
            }
        }
    }

    /// Ready만 되돌린 롤백(UIRenewal.datumReady의 `#else` = false)도 154와 같다 — 옛 오버레이 본문은 플래그를 따르는 색 토큰·DatumWatchPalette·
    ///   UIRenewal을 쓰지 않고, 액센트는 154의 상수 DiveColors.pressureCyan(#16C7D9)이다. 팔레트 플래그가 켜져 있어도(출시 구성) 그 색은 그대로다.
    func testTheRollbackReadyOverlayDrawsNoFlagDependentColor() throws {
        let tokens = try flagDependentDiveColorTokens()
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        let anchor = try XCTUnwrap(main.range(of: "private var legacyReadyModeOverlayView: some View {"), "옛 Ready 오버레이를 찾지 못했다")
        let body = braceBody(main, openingAt: main.index(before: anchor.upperBound))
        // 찾을 것을 찾았다 — 빈 본문으로 통과하지 않는다.
        XCTAssertTrue(body.contains("Text(\"READY\")") && body.contains("ready.auto_cancel") && body.contains("cancelReadyMode"),
                      "옛 Ready 오버레이 본문을 잘못 잘랐다: \(body.prefix(200))")
        for token in tokens {
            let re = try NSRegularExpression(pattern: #"DiveColors\.\#(token)\b"#)
            XCTAssertNil(re.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                         "옛 Ready 오버레이가 플래그를 따르는 색 DiveColors.\(token)을 그린다 — Ready만 되돌려도 154와 달라진다(154의 상수로)")
        }
        XCTAssertFalse(body.contains("DatumWatchPalette"), "옛 Ready 오버레이가 워치 Datum 팔레트를 읽는다")
        XCTAssertFalse(body.contains("UIRenewal."), "옛 Ready 오버레이가 UIRenewal 플래그를 직접 읽는다 — Ready 분기는 readyModeOverlayView 한 곳")
        // 154의 액센트 세 자리(READY 글자 · 물속 수심 · 해수 표시).
        XCTAssertEqual(body.components(separatedBy: "DiveColors.pressureCyan").count - 1, 3, "옛 Ready 오버레이의 액센트 세 자리가 154의 Pressure Cyan이 아니다")
        withDatumScreen(.freedivePalette, on: true) {
            assertRGB(DiveColors.pressureCyan, [0x16 / 255.0, 0xC7 / 255.0, 0xD9 / 255.0], "팔레트가 켜진 출시 구성에서도 154의 Pressure Cyan")
        }
    }

    /// 클래식의 보드 밖 액센트는 DatumClassicGate를 따른다 — 꺼지면 154의 Pressure Cyan, 켜지면 보드 블루.
    ///   오늘은 한 플래그라 종전 figmaCyan과 같은 값이다(픽셀 변화 없음). 나침반 카드와 테이프의 네 자리가 이 토큰을 쓴다.
    func testTheClassicAccentFollowsTheGate() throws {
        let gate = compact(try source("watch Watch App/DatumClassicGate.swift"))
        XCTAssertTrue(gate.contains("extension DatumClassicGate { static var accent: Color { isOn ? DatumWatchPalette.accent : DiveColors.pressureCyan } }"),
                      "클래식 액센트가 DatumClassicGate를 따르지 않는다 — \(gate)")
        let screen = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let card = try slice(screen, from: "struct V5CompassCardContent: View {", to: "struct V5ReferenceDepthGauge: View {")
        let tape = try slice(screen, from: "struct CompassTapeBar: View {", to: "struct SysInfoCell: View {")
        XCTAssertEqual(card.components(separatedBy: "DatumClassicGate.accent").count - 1, 1, "나침반 카드의 방위 문자가 클래식 액센트가 아니다")
        XCTAssertEqual(tape.components(separatedBy: "DatumClassicGate.accent").count - 1, 3, "테이프의 방위 라벨·북쪽 빛·중앙 표지가 클래식 액센트가 아니다")
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 종전 마지막 단언 '오늘(한 플래그)의 클래식 액센트 = figmaCyan'은 플래그가 하나일 때만
        //   참이었다. 이제 두 플래그가 따로 움직이므로 **독립성**을 본다 — 클래식만 끄면 팔레트가 켜져 있어도 154의 Pressure Cyan이고,
        //   클래식을 켜면 팔레트가 꺼져 있어도 보드 블루다(이 토큰이 존재하는 이유, 리뷰 2026-09-28).
        let pressureCyan: [Float] = [0x16 / 255.0, 0xC7 / 255.0, 0xD9 / 255.0], boardBlue: [Float] = [0x4B / 255.0, 0xA3 / 255.0, 0xEC / 255.0]
        withDatumScreen(.freedivePalette, on: true) {
            withDatumScreen(.classic, on: false) {
                assertRGB(DatumClassicGate.accent, pressureCyan, "꺼진 클래식의 액센트(154 Pressure Cyan) — 팔레트 켜짐")
                assertRGB(DiveColors.figmaCyan, boardBlue, "팔레트가 켜졌는데 보드 밖 토큰이 보드 블루가 아니다")
            }
        }
        withDatumScreen(.freedivePalette, on: false) {
            withDatumScreen(.classic, on: true) {
                assertRGB(DatumClassicGate.accent, boardBlue, "켠 클래식의 액센트(보드 블루) — 팔레트 꺼짐")
                assertRGB(DiveColors.figmaCyan, pressureCyan, "팔레트가 꺼졌는데 보드 밖 토큰이 Pressure Cyan이 아니다")
            }
        }
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
}
