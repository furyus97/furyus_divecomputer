//
//  DatumIntegrationContractTests.swift
//  DiveComputerTests
//
//  2.2 최종 통합 — 네 Datum 레인(foundation · nav · profile · watch)이 서로에게 맡긴 이음매를 고정한다.
//  각 레인은 자기 쪽 절반만 테스트할 수 있었다(다른 레인의 코드가 트리에 없었다). 여기서는 병합된 트리에서만 성립하는 사슬을 본다.
//
//   · I1 플래그 선언 하나: Datum 화면별 플래그(2.2 on/final — 아이폰 datumSurfaces · datumNavigation · datumProfileChart ·
//     datumClassic, 워치 datumClassic · datumReady · datumFreedivePalette)는 각각 제 타깃의 UIRenewal.swift에 정확히 한 번 선언되고,
//     다른 타깃에는 없다. 나뉘기 전 phase8Datum은 어디에도 없다 — 둘이 되면 컴파일 오류이거나(같은 타입), 다른 타입에 숨은 두 번째
//     스위치가 된다. 화면은 여섯, 선언은 일곱이다(아이폰 datumClassic은 워치 클래식의 짝 — 클래식 롤백은 두 타깃의 `#else` 두 줄).
//     리뷰 반영(2026-09-28): 문자열 파일(.strings · .stringsdict)의 주석에도 phase8Datum이 남지 않는다 — 없어진 전체 플래그를 가리키는 주석은
//     플래그 구조를 잘못 읽게 한다.
//   · I2 프로필 잉크 = 공용 토큰: `DatumProfileInk`의 세 멤버는 `Datum.Color.accent / .inkTemp / .datumLine`의 별칭이고
//     값을 따로 적지 않는다(§1.1 '액센트 하나'). 값 자체는 DatumProfileChartTests P11이 네 변형 hex로 고정한다.
//   · I3 탭 바 틴트 = Datum 액센트: 리뉴얼 탭 바의 `.tint(토큰)`(nav가 고정)이 가리키는 토큰은 foundation이 플래그 뒤에서
//     `Datum.Color.accent`로 재지정한 것이어야 한다 — 두 레인의 고정이 이어져야 Datum 탭 바가 옛 Pressure Cyan이 아니다.
//   · I4 전역 AccentColor = Datum 액센트(2.2 on/final): 에셋의 네 변형이 Datum/DatumAccent.colorset과 같다.
//   · I5 호출부는 제 화면의 플래그만 읽는다(2.2 on/final): 탭 기호·투데이 제목·거터는 datumNavigation, 탭 바 크롬·재탭 바인딩·탭 바
//     아래 여백은 보이는 시스템 탭 바 술어 UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation — 리뷰 2026-09-28), 로그 상세
//     프로필은 datumProfileChart, 워치 클래식의 짝은 DatumClassicGate 한 곳, 나머지 색·배경은 datumSurfaces. 워치는 Ready 두 곳 ·
//     팔레트 두 곳 · 클래식 도우미 한 곳.
//
//  소스 비교는 주석(줄 전체·줄 끝)을 지운 뒤에 한다. 모든 test 메서드는 인자가 없다(#filePath는 헬퍼에만).
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

final class DatumIntegrationContractTests: XCTestCase {

    // MARK: - 도우미

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 문자열 리터럴 밖의 `//` 주석(줄 전체·줄 끝)을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var out = ""
            var inString = false
            var previous: Character = " "
            for c in line {
                if c == "\"" && previous != "\\" { inString.toggle() }
                if !inString && c == "/" && previous == "/" {
                    out.removeLast()
                    break
                }
                out.append(c)
                previous = c
            }
            return out
        }
        return lines.joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    /// 한 타깃 폴더의 모든 .swift(주석 제거)를 (상대 경로, 소스)로.
    private func swiftSources(in folder: String) throws -> [(String, String)] {
        let dir = repoRoot().appendingPathComponent(folder)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil), "폴더 없음: \(folder)")
        var out: [(String, String)] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let rel = String(url.path.dropFirst(repoRoot().path.count + 1))
            out.append((rel, compact(try String(contentsOf: url, encoding: .utf8))))
        }
        return out
    }

    private func hex(_ color: Color, dark: Bool, high: Bool) -> String {
        let traits = UITraitCollection { t in
            t.userInterfaceStyle = dark ? .dark : .light
            t.accessibilityContrast = high ? .high : .normal
        }
        let ui = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X@%.2f", Int((r * 255).rounded()), Int((g * 255).rounded()),
                      Int((b * 255).rounded()), Double(a))
    }

    private func variants(_ color: Color) -> [String] {
        [hex(color, dark: false, high: false), hex(color, dark: true, high: false),
         hex(color, dark: false, high: true), hex(color, dark: true, high: true)]
    }

    // MARK: - I1 플래그 선언은 타깃마다 하나

    /// 여섯 화면 플래그가 각각 제 타깃의 UIRenewal.swift에 정확히 한 번 선언되고 다른 타깃에는 없다. `static var`·`static let`·`var`·`let`
    ///   어느 모양이든 센다 — 이름만 같은 두 번째 스위치가 다른 타입에 숨어 있으면(예: 레인이 남긴 사본) 일부 화면만 다른 값을 읽는다.
    ///   나뉘기 전 phase8Datum은 두 타깃 어디에도 선언되지도, 읽히지도 않는다.
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum 선언이 타깃마다 하나' → '화면별 플래그 각각이 제 타깃에 하나, phase8Datum 0'.
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testEachTargetDeclaresPhase8DatumExactlyOnce — 없어진 플래그 이름이었다).
    ///   같은 리뷰로 문자열 파일 주석의 phase8Datum 검사를 더했다(아래 끝).
    func testEachDatumScreenFlagIsDeclaredOnceInItsOwnTarget() throws {
        let expected: [String: (folder: String, home: String)] = [
            "datumSurfaces": ("DiveComputer", "DiveComputer/UIRenewal.swift"),
            "datumNavigation": ("DiveComputer", "DiveComputer/UIRenewal.swift"),
            "datumProfileChart": ("DiveComputer", "DiveComputer/UIRenewal.swift"),
            "datumReady": ("watch Watch App", "watch Watch App/UIRenewal.swift"),
            "datumFreedivePalette": ("watch Watch App", "watch Watch App/UIRenewal.swift"),
        ]
        var sources: [String: [(String, String)]] = [:]
        for folder in ["DiveComputer", "watch Watch App"] {
            let list = try swiftSources(in: folder)
            XCTAssertGreaterThan(list.count, 50, "\(folder): 훑은 파일이 너무 적다 — 경로가 틀렸다")
            sources[folder] = list
        }
        func sites(_ name: String, in folder: String) throws -> [String] {
            let declaration = try NSRegularExpression(pattern: #"\b(?:var|let)\s+\#(name)\b"#)
            var out: [String] = []
            for (path, src) in sources[folder] ?? [] {
                out += Array(repeating: path, count: declaration.numberOfMatches(in: src, range: NSRange(src.startIndex..., in: src)))
            }
            return out
        }
        for (name, place) in expected {
            XCTAssertEqual(try sites(name, in: place.folder), [place.home], "\(name) 선언은 \(place.home) 하나여야 한다")
            let other = place.folder == "DiveComputer" ? "watch Watch App" : "DiveComputer"
            XCTAssertEqual(try sites(name, in: other), [], "\(name)은 \(other) 타깃의 화면이 아니다 — 두 번째 스위치가 생겼다")
        }
        // 클래식은 두 타깃에 짝으로 하나씩(워치가 그리는 것 · 아이폰 '다이빙 디스플레이'가 따라가는 것).
        XCTAssertEqual(try sites("datumClassic", in: "DiveComputer"), ["DiveComputer/UIRenewal.swift"])
        XCTAssertEqual(try sites("datumClassic", in: "watch Watch App"), ["watch Watch App/UIRenewal.swift"])
        for folder in ["DiveComputer", "watch Watch App"] {
            XCTAssertEqual(try sites("phase8Datum", in: folder), [], "\(folder): 나뉘기 전 전체 플래그 phase8Datum이 다시 선언됐다")
            for (path, src) in sources[folder] ?? [] {
                XCTAssertFalse(src.contains("phase8Datum"), "\(path): phase8Datum을 아직 읽는다")
            }
        }
        // 문자열 파일은 주석까지 본다(주석이 곧 문제였다 — 아이폰 14개 로케일의 display.layout_classic_desc_datum 블록 머리).
        var stringFiles = 0
        for folder in ["DiveComputer", "watch Watch App"] {
            let dir = repoRoot().appendingPathComponent(folder)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil), "폴더 없음: \(folder)")
            for case let url as URL in files where ["strings", "stringsdict"].contains(url.pathExtension) {
                stringFiles += 1
                let text = try String(contentsOf: url, encoding: .utf8)
                XCTAssertFalse(text.contains("phase8Datum"), "\(url.path.dropFirst(repoRoot().path.count + 1)): 없어진 전체 플래그 phase8Datum을 가리키는 주석이 남았다")
            }
        }
        XCTAssertGreaterThanOrEqual(stringFiles, 28, "훑은 문자열 파일이 너무 적다 — 두 타깃 × 14개 로케일")
    }

    // MARK: - I2 프로필 잉크는 공용 토큰의 별칭

    /// DatumProfileInk는 값을 갖지 않는다 — 세 멤버가 공용 토큰을 그대로 가리키고, 파일에 색 리터럴이 다시 생기지 않는다.
    ///   런타임에서도 네 변형(라이트 / 다크 / 고대비 / 다크+고대비)이 공용 토큰과 같다.
    func testDatumProfileInkIsAnAliasOfTheSharedDatumTokens() throws {
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        let ink = try slice(src, from: "enum DatumProfileInk {", to: "struct DatumProfileChart: View {")
        XCTAssertTrue(ink.hasPrefix(" static let depth = Datum.Color.accent static let temperature = Datum.Color.inkTemp static let datumLine = Datum.Color.datumLine }"),
                      "DatumProfileInk가 공용 토큰의 별칭이 아니다 — \(ink)")
        for literal in ["UIColor(red:", "Color(red:", "UIColor {", "0x", "dynamic("] {
            XCTAssertFalse(src.contains(literal), "DatumProfileChart.swift에 색 값 사본이 다시 생겼다: \(literal)")
        }
        let table: [(String, Color, Color)] = [
            ("depth → accent", DatumProfileInk.depth, Datum.Color.accent),
            ("temperature → ink.temp", DatumProfileInk.temperature, Datum.Color.inkTemp),
            ("datumLine → line.datum", DatumProfileInk.datumLine, Datum.Color.datumLine),
        ]
        for (name, ink, token) in table {
            XCTAssertEqual(variants(ink), variants(token), "\(name): 프로필 잉크가 공용 토큰과 다르다")
        }
    }

    // MARK: - I3 탭 바 틴트는 Datum 액센트

    /// 리뉴얼 탭 바의 `.tint(DiveColors.X)`가 가리키는 X는 DiveDesignSystem에서 `Datum.pick(slateX, Datum.Color.accent)`다 —
    ///   플래그를 켜면 #4BA3EC(다크)/#0B6BB8(라이트), 끄면 레거시 값. nav의 DatumNavigationTests는 '틴트는 토큰 하나'를,
    ///   foundation의 DatumTokenTests T8은 '토큰 → accent'를 따로 고정한다. 여기서는 그 둘이 **같은 토큰**인지 본다.
    func testTheDatumTabBarTintIsTheDatumAccent() throws {
        let content = compact(try source("DiveComputer/ContentView.swift"))
        let renewal = try slice(content, from: "private var renewalTabs: some View {", to: "private var renewalTabSelection: Binding<Int> {")
        let tints = renewal.components(separatedBy: ".tint(").dropFirst().map { String($0.prefix(while: { $0 != ")" })) }
        XCTAssertEqual(tints.count, 1, "리뉴얼 탭 바의 틴트는 하나여야 한다: \(tints)")
        let token = try XCTUnwrap(tints.first)
        XCTAssertTrue(token.hasPrefix("DiveColors."), "탭 바 틴트가 토큰이 아니다: \(token)")
        let name = String(token.dropFirst("DiveColors.".count))
        let slate = "slate" + name.prefix(1).uppercased() + name.dropFirst()
        let design = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        XCTAssertTrue(design.contains("static var \(name): Color { Datum.pick(\(slate), Datum.Color.accent) }"),
                      "탭 바 틴트 토큰 DiveColors.\(name)이 플래그 뒤에서 Datum 액센트로 재지정되지 않는다")
        // 켠 경로의 실제 색 — Datum.pick이 Datum 쪽을 돌려주고, 그 값이 보드 블루다.
        let on = Datum.pick(Color.red, Datum.Color.accent, on: true)
        XCTAssertEqual(hex(on, dark: true, high: false), "#4BA3EC@1.00", "Datum 탭 바 선택 색(다크)이 보드 블루가 아니다")
        XCTAssertEqual(hex(on, dark: false, high: false), "#0B6BB8@1.00", "Datum 탭 바 선택 색(라이트)이 보드 블루가 아니다")
        // 끈 경로 — 레거시 Pressure Cyan 그대로. 비교 대상은 위에서 **ContentView에서 읽어 낸 토큰**이다(비평 2026-09-28: 종전에는
        //   DiveColors.depthAdaptive를 박아 두어, 틴트가 다른 토큰으로 옮겨 가도 옛 토큰의 hex를 계속 검사하며 통과했다). 표는
        //   Datum.Color.accent로 재지정된 토큰 전부다 — 표에 없는 토큰이면 XCTUnwrap이 실패해 표와 기대값을 함께 다시 보게 한다.
        //   기대 hex(#16C7D9/#0B7C8A)는 2.2(154) 탭 바 색 그대로.
        //   2.2 on/final: 색·배경 플래그(datumSurfaces)는 Release·DEBUG 모두 ON이라 끈 경로는 그 플래그만 강제로 끄고 잰다(종전에는
        //   '-uirDatum이 없으면' 기본 실행이 끈 경로였다). 켠 기본값(출시 구성)의 탭 바 틴트가 보드 블루인지도 본다.
        func accentRepointed() -> [String: Color] {
            ["depth": DiveColors.depth, "maxDepth": DiveColors.maxDepth, "ascent": DiveColors.ascent,
             "statCyan": DiveColors.statCyan, "depthAdaptive": DiveColors.depthAdaptive]
        }
        try withDatumScreen(.surfaces, on: false) {
            let tabTint = try XCTUnwrap(accentRepointed()[name],
                                        "탭 바 틴트 토큰 DiveColors.\(name)을 표에서 찾지 못했다 — 표에 넣고 플래그 OFF 색이 출시 탭 바 색인지 확인할 것")
            XCTAssertEqual(hex(tabTint, dark: true, high: false), "#16C7D9@1.00", "플래그 OFF 탭 바 색(DiveColors.\(name), 다크)이 바뀌었다")
            XCTAssertEqual(hex(tabTint, dark: false, high: false), "#0B7C8A@1.00", "플래그 OFF 탭 바 색(DiveColors.\(name), 라이트)이 바뀌었다")
        }
        let args = ProcessInfo.processInfo.arguments
        if !args.contains("-uirLegacy") && !args.contains("-uirDatumOff") {
            let shipped = try XCTUnwrap(accentRepointed()[name])
            XCTAssertEqual(hex(shipped, dark: true, high: false), "#4BA3EC@1.00", "출시 구성(색·배경 ON)의 탭 바 색(다크)이 Datum 액센트가 아니다")
            XCTAssertEqual(hex(shipped, dark: false, high: false), "#0B6BB8@1.00", "출시 구성(색·배경 ON)의 탭 바 색(라이트)이 Datum 액센트가 아니다")
        }
    }

    // MARK: - I4 전역 AccentColor는 Datum 액센트

    /// 에셋은 플래그를 따를 수 없다(UIKit 알림·확인 대화상자·공유 시트·시스템 컨트롤의 기본 틴트). Datum Release ON(추가 결정 3)과 함께
    ///   전역 AccentColor를 Datum 액센트로 바꿨다 — 네 변형(Any · Dark · High Contrast · Dark+High Contrast)이 foundation 토큰과 같고,
    ///   앱 번들에서 푼 값도 같다(에셋 JSON만 같고 컴파일된 카탈로그가 다른 경우를 잡는다).
    func testTheGlobalAccentColorAssetIsTheDatumAccent() throws {
        func colors(_ path: String) throws -> [[String: [String]]] {
            let data = try Data(contentsOf: repoRoot().appendingPathComponent(path))
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let list = try XCTUnwrap(json["colors"] as? [[String: Any]], "\(path): colors 없음")
            return list.map { entry in
                let appearances = ((entry["appearances"] as? [[String: String]]) ?? []).map { "\($0["appearance"] ?? "")=\($0["value"] ?? "")" }.sorted()
                let components = ((entry["color"] as? [String: Any])?["components"] as? [String: String]) ?? [:]
                return ["appearances": appearances, "components": components.map { "\($0.key)=\($0.value)" }.sorted()]
            }
        }
        let accent = try colors("DiveComputer/Assets.xcassets/AccentColor.colorset/Contents.json")
        let datum = try colors("DiveComputer/Assets.xcassets/Datum/DatumAccent.colorset/Contents.json")
        XCTAssertEqual(accent.count, 4, "AccentColor에 네 변형(라이트 · 다크 · 고대비 · 다크+고대비)이 없다")
        XCTAssertEqual(accent, datum, "전역 AccentColor가 Datum 액센트 토큰과 다르다")
        let bundled = try XCTUnwrap(UIColor(named: "AccentColor", in: .main, compatibleWith: nil), "앱 번들에 AccentColor가 없다")
        XCTAssertEqual(variants(Color(uiColor: bundled)), variants(Datum.Color.accent), "번들의 AccentColor가 Datum 액센트와 다르다")
        XCTAssertEqual(hex(Color(uiColor: bundled), dark: true, high: false), "#4BA3EC@1.00")
        XCTAssertEqual(hex(Color(uiColor: bundled), dark: false, high: false), "#0B6BB8@1.00")
    }

    // MARK: - I5 호출부는 제 화면의 플래그만 읽는다

    /// 화면별 롤백이 한 줄로 성립하려면 각 호출부가 제 화면의 플래그를 읽어야 한다 — 탭 바 아래 여백이 색 플래그를 읽으면 색만 되돌려도
    ///   여백이 바뀌고, 색 판단이 탭 바 플래그를 읽으면 탭 바만 되돌려도 초록·빨강이 돌아온다. 소스(주석 제거)에서 모든 `UIRenewal.datum…`
    ///   읽기를 모아 화면별 허용 문맥과 대조한다. 아무것도 못 찾아 통과하지 않도록 화면마다 개수를 요구한다.
    func testEveryCallSiteReadsItsOwnScreenFlag() throws {
        // 리뷰 반영(2026-09-28)으로 의도적으로 바꾼 기대값: 탭 바 크롬 · 재탭 바인딩 · 탭 바 아래 여백은 더 이상 datumNavigation을 직접 읽지
        //   않는다 — 보이는 시스템 탭 바 술어 UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation)를 읽는다(아래 두 번째 스캔).
        //   그래서 datumNavigation의 허용 문맥은 탭 기호 넷과 투데이 셋이고, 개수 하한 25 → 정확히 7이다.
        let navigationContexts = ["RenewalTabSymbol.name(0, datum: UIRenewal.datumNavigation)", "RenewalTabSymbol.name(1, datum: UIRenewal.datumNavigation)",
                                  "RenewalTabSymbol.name(2, datum: UIRenewal.datumNavigation)", "RenewalTabSymbol.name(3, datum: UIRenewal.datumNavigation)",
                                  "if !UIRenewal.datumNavigation { brandHeader }", "TodayContentGutter(followsSystemMargins: UIRenewal.datumNavigation)",
                                  "TodayTitleChrome(usesLargeTitle: UIRenewal.datumNavigation)"]
        let systemTabBarContexts = ["systemTabBar: UIRenewal.usesSystemTabBar", "systemTabBar: pushedUnderTabBar && UIRenewal.usesSystemTabBar",
                                    "RenewalTabBarChrome(usesSystemTabBar: UIRenewal.usesSystemTabBar)", "guard UIRenewal.usesSystemTabBar else { return $promoTab }"]
        let navigationMarkers = ["TabBarBottomClearance", "TabBarListBottomMargin", "RenewalTabBarChrome", "RenewalTabSymbol", "TodayContentGutter",
                                 "TodayTitleChrome", "promoTab", "brandHeader"]
        let read = try NSRegularExpression(pattern: #"UIRenewal\.(datum\w+)"#)
        let systemTabBarRead = try NSRegularExpression(pattern: #"UIRenewal\.usesSystemTabBar\b"#)
        var counts: [String: Int] = [:]
        var systemTabBarReads = 0
        for (path, src) in try swiftSources(in: "DiveComputer") where path != "DiveComputer/UIRenewal.swift" {
            let ns = src as NSString
            for m in systemTabBarRead.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                systemTabBarReads += 1
                let lower = max(0, m.range.location - 60)
                let upper = min(ns.length, m.range.location + m.range.length + 40)
                let window = ns.substring(with: NSRange(location: lower, length: upper - lower))
                XCTAssertTrue(systemTabBarContexts.contains { window.contains($0) },
                              "\(path): 시스템 탭 바 술어를 탭 바 크롬·재탭 바인딩·탭 바 아래 여백이 아닌 곳에서 읽는다 — …\(window)…")
            }
            for m in read.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                let flag = ns.substring(with: m.range(at: 1))
                counts[flag, default: 0] += 1
                let lower = max(0, m.range.location - 90)
                let upper = min(ns.length, m.range.location + m.range.length + 40)
                let window = ns.substring(with: NSRange(location: lower, length: upper - lower))
                switch flag {
                case "datumNavigation":
                    XCTAssertTrue(navigationContexts.contains { window.contains($0) },
                                  "\(path): 탭 바 플래그를 탭 기호·투데이가 아닌 곳에서 읽는다(탭 바·여백이면 UIRenewal.usesSystemTabBar로) — …\(window)…")
                case "datumSurfaces":
                    XCTAssertFalse(navigationMarkers.contains { window.contains($0) },
                                   "\(path): 탭 바·투데이·여백 판단이 색·배경 플래그를 읽는다 — …\(window)…")
                case "datumProfileChart":
                    XCTAssertEqual(path, "DiveComputer/DiveLogDetailView.swift", "프로필 차트 플래그를 로그 상세 밖에서 읽는다: \(path)")
                    XCTAssertTrue(window.contains("if UIRenewal.datumProfileChart, let real = realProfilePoints"), "프로필 차트 플래그 문맥이 다르다")
                case "datumClassic":
                    XCTAssertEqual(path, "DiveComputer/DatumClassicGate.swift", "클래식 플래그를 DatumClassicGate 밖에서 읽는다: \(path)")
                default:
                    XCTFail("\(path): 아이폰에 없는 Datum 플래그 \(flag)를 읽는다")
                }
            }
        }
        XCTAssertEqual(counts["datumNavigation", default: 0], 7, "탭 바 플래그 읽기가 탭 기호 넷 + 투데이 셋이 아니다: \(counts)")
        // 여백 17(DatumBottomClearanceTests B5) + 탭 바 크롬 + 재탭 바인딩.
        XCTAssertEqual(systemTabBarReads, 19, "시스템 탭 바 술어 읽기 수가 다르다 — 스캔이 틀렸거나 호출부가 바뀌었다")
        XCTAssertGreaterThanOrEqual(counts["datumSurfaces", default: 0], 30, "색·배경 플래그 읽기가 너무 적다 — 스캔이 틀렸다: \(counts)")
        XCTAssertEqual(counts["datumProfileChart", default: 0], 1)
        XCTAssertEqual(counts["datumClassic", default: 0], 1)
        // 워치: 클래식은 DatumClassicGate 하나, Ready는 Ready 오버레이와 그 미리보기 훅, 팔레트는 DatumWatchPalette의 두 함수.
        var watch: [String: [String]] = [:]
        for (path, src) in try swiftSources(in: "watch Watch App") where path != "watch Watch App/UIRenewal.swift" {
            let ns = src as NSString
            for m in read.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                watch[ns.substring(with: m.range(at: 1)), default: []].append(path)
            }
        }
        XCTAssertEqual(watch["datumClassic"], ["watch Watch App/DatumClassicGate.swift"], "워치 클래식 플래그를 DatumClassicGate 밖에서 읽는다")
        XCTAssertEqual(watch["datumReady"]?.sorted(), ["watch Watch App/Components/V5/V5DevPreviewEntry.swift", "watch Watch App/DiveMainView.swift"],
                       "워치 Ready 플래그를 Ready 오버레이·미리보기 훅 밖에서 읽는다")
        XCTAssertEqual(watch["datumFreedivePalette"], ["watch Watch App/Components/Datum/DatumWatchPalette.swift", "watch Watch App/Components/Datum/DatumWatchPalette.swift"],
                       "워치 팔레트 플래그를 DatumWatchPalette의 두 함수 밖에서 읽는다")
        XCTAssertEqual(Set(watch.keys), ["datumClassic", "datumReady", "datumFreedivePalette"], "워치가 제 타깃에 없는 Datum 플래그를 읽는다: \(watch.keys.sorted())")
    }
}
