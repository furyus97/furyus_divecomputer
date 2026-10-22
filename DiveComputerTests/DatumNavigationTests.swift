//
//  DatumNavigationTests.swift
//  DiveComputerTests
//
//  Datum 첫 교체분(datum-nav, 오너 결정 2026-09-27 §1.4·§1.5·§1.10)을 고정한다.
//
//   · 플래그: 탭 바·투데이 플래그 UIRenewal.datumNavigation(2.2 on/final — 화면별 플래그, 오너 추가 결정 3)은 Release ON이고
//     DEBUG 기본값도 ON(검증 도구가 출시본을 그린다). -uirLegacy · -uirDatumOff navigation이 끈다.
//   · §1.4 탭 바: 플래그를 켜면 커스텀 DiveTabBar 대신 시스템 탭 바 — 앱은 글래스·머티리얼·배경을 직접 그리지 않는다.
//     플래그를 끄면 v1.1.4부터의 구성(시스템 탭 바 숨김 + DiveTabBar) 그대로다. 재탭은 두 경로 모두 TabReselect 규칙.
//   · §1.5 투데이: 플래그를 켜면 브랜드 헤더 대신 시스템 라지 타이틀(tab.today). 끄면 지금 그대로 헤더 + 제목 없는 인라인 바.
//   · 리뷰 반영(2026-09-27): 탭 바 틴트는 Datum이 재지정하는 토큰 하나로, 탭 바를 숨기는 곳은 커스텀 바 경로 두 군데로만 고정한다.
//     2.2 on/final: 플래그 검사는 화면별 플래그 datumNavigation으로 — 워치는 탭 바가 없으므로 이 플래그를 두지 않고, 두 타깃이 같은
//     DEBUG 인자 규칙(datumDebugValue · datumOffNames)을 쓰는지만 본다.
//
//  Release 분기(`#else`)는 테스트 프로세스에서 실행되지 않으므로 소스로 고정한다. 소스 비교는 주석(줄 전체·줄 끝)을
//  지운 뒤에 한다 — 주석 속 문장이 단언을 통과시키지 못하게. 폭은 iOS 런타임 UIFont로 잰다(em 근사 금지).
//

import XCTest
import UIKit
@testable import DiveComputer

final class DatumNavigationTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - 도우미 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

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
            var iterator = line.makeIterator()
            while let c = iterator.next() {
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

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") }, "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    /// `static var <flag>: Bool { … #endif }` 본문(`#endif` 앞까지, 양끝 공백 제거).
    private func datumFlagBody(_ compacted: String, flag: String) throws -> String {
        try slice(compacted, from: "static var \(flag): Bool {", to: "#endif }").trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 플래그 (§1.10)

    /// Release ON(오너 추가 결정 3 — 탭 바·투데이), DEBUG는 한 규칙(datumDebugValue: -uirLegacy가 리뉴얼 전체를 끄므로 Datum도 같이
    ///   꺼지고, -uirDatumOff navigation이 이 화면만 끈다). 규칙 본문 자체는 UIRenewalFlagContractTests가 고정한다.
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum: Release false · DEBUG -uirDatum opt-in · -uirLegacy 우선' →
    ///   'datumNavigation: Release true · DEBUG datumDebugValue(.navigation)'.
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testDatumFlagIsOffInReleaseAndOptInEvenInDebug — 단언과 반대였다).
    func testNavigationFlagShipsOnInReleaseAndFollowsTheDebugRule() throws {
        let src = compact(try source("DiveComputer/UIRenewal.swift"))
        let body = try datumFlagBody(src, flag: "datumNavigation")
        XCTAssertEqual(body, "#if DEBUG return datumDebugValue(.navigation) #else return true",
                       "datumNavigation: Release 값이 true가 아니거나 DEBUG가 datumDebugValue(.navigation)를 거치지 않는다 — \(body)")
        XCTAssertTrue(src.contains("if legacyOverride { return false }"), "-uirLegacy가 Datum 탭 바를 끄지 못한다")
    }

    /// 탭 바는 아이폰 화면이다 — 워치는 datumNavigation을 두지 않는다. 대신 두 타깃이 같은 DEBUG 인자 규칙을 써야
    ///   `-uirLegacy` · `-uirDatumOff` 한 벌로 아이폰과 워치 캡처가 함께 움직인다(종전 검사가 지키던 '한 인자로 양쪽이 함께').
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: '워치 phase8Datum이 같은 -uirDatum 인자·Release OFF' → '워치에 탭 바 플래그 없음 +
    ///   두 타깃의 datumDebugValue·datumOffNames 본문이 같다'.
    func testWatchDatumFlagMatchesThePhoneOnceMerged() throws {
        let phone = compact(try source("DiveComputer/UIRenewal.swift"))
        let watch = compact(try source("watch Watch App/UIRenewal.swift"))
        XCTAssertFalse(watch.contains("datumNavigation"), "워치에 탭 바 플래그가 생겼다 — 워치에는 탭 바가 없다")
        for (from, to) in [("static func datumDebugValue(_ screen: DatumScreen) -> Bool {", "} #endif"),
                           ("static func datumOffNames(in arguments: [String]) -> Set<String> {", "private static let datumOffArgument")] {
            XCTAssertEqual(try slice(phone, from: from, to: to), try slice(watch, from: from, to: to),
                           "아이폰과 워치의 DEBUG 인자 규칙이 다르다: \(from)")
        }
    }

    /// 테스트 프로세스에는 -uirLegacy · -uirDatumOff가 없다 — DEBUG 기본값이 출시 구성(ON)과 같다.
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 출시 구성이 OFF → ON(추가 결정 3).
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testDatumIsOffUnlessOptedIn).
    func testNavigationFlagDefaultsToTheShippingValueInDebug() {
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDatumOff") else { return }
        XCTAssertTrue(UIRenewal.datumNavigation, "DEBUG 기본값이 출시본과 다르다 — CLAUDE.md 'Debug builds must render what ships'")
    }

    // MARK: - §1.4 시스템 탭 바

    /// 재탭 판정 — 같은 탭이면 재탭(선택 불변), 다른 탭이면 선택. 4탭 전 조합.
    func testSystemTabSelectionSplitsSelectAndReselect() {
        for current in 0...3 {
            for requested in 0...3 {
                let outcome = SystemTabSelection.route(current: current, requested: requested)
                if current == requested {
                    XCTAssertEqual(outcome, .reselect(requested), "\(current)→\(requested)")
                } else {
                    XCTAssertEqual(outcome, .select(requested), "\(current)→\(requested)")
                }
            }
        }
    }

    /// 플래그 OFF 경로는 지금 그대로: 시스템 탭 바를 숨기고 DiveTabBar(리뉴얼 4탭)를 하단 안전 영역에 붙인다.
    ///   ON 경로는 content만 — 시스템 탭 바가 보이고, 앱이 덧대는 것이 없다.
    func testFlagOffKeepsTheCustomBarAndFlagOnShowsTheSystemBar() throws {
        let nav = compact(try source("DiveComputer/DatumNavigation.swift"))
        let chrome = try slice(nav, from: "struct RenewalTabBarChrome<CustomBar: View>: ViewModifier {", to: "struct TodayTitleChrome")
        let systemBranch = try slice(chrome, from: "if usesSystemTabBar {", to: "} else {")
        XCTAssertEqual(systemBranch.trimmingCharacters(in: .whitespaces), "content",
                       "시스템 탭 바 경로에 무언가 덧대졌다 — 탭 바·안전 영역·키보드는 시스템 몫이다: \(systemBranch)")
        let customBranch = try slice(chrome, from: "} else {", to: "customBar() }")
        XCTAssertTrue(customBranch.contains("content .toolbar(.hidden, for: .tabBar) .safeAreaInset(edge: .bottom, spacing: 0) {"),
                      "플래그 OFF 경로가 v1.1.4 구성(시스템 탭 바 숨김 + 하단 안전 영역의 커스텀 바)과 다르다: \(customBranch)")

        let content = compact(try source("DiveComputer/ContentView.swift"))
        let renewal = try slice(content, from: "private var renewalTabs: some View {", to: "private var renewalTabSelection: Binding<Int> {")
        // 리뷰 반영(2026-09-28)으로 의도적으로 바꾼 기대값: 크롬은 탭 바 플래그 하나가 아니라 보이는 시스템 탭 바 술어
        //   UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation)를 읽는다 — 탭 바 아래 여백과 같은 조건(DatumBottomClearanceTests B5).
        //   renewalTabs 안에서는 phase2TodayIA가 늘 참이라 화면은 같다.
        XCTAssertTrue(renewal.contains(".modifier(RenewalTabBarChrome(usesSystemTabBar: UIRenewal.usesSystemTabBar) {"),
                      "리뉴얼 탭의 하단 크롬이 시스템 탭 바 술어로 갈리지 않는다")
        XCTAssertTrue(renewal.contains("DiveTabBar(selection: $promoTab, items: DiveTabBar.Item.renewal,"),
                      "플래그 OFF 경로의 DiveTabBar(리뉴얼 4탭)가 사라졌다")
        // 크롬 밖에서 시스템 탭 바를 숨기면 플래그를 켜도 시스템 탭 바가 나오지 않는다.
        XCTAssertFalse(renewal.contains(".toolbar(.hidden, for: .tabBar)"),
                       "renewalTabs가 크롬 밖에서 시스템 탭 바를 숨긴다 — Datum에서도 커스텀 바 없이 탭 바가 사라진다")
        XCTAssertTrue(renewal.contains("TabView(selection: renewalTabSelection)"))
    }

    /// 시스템 탭 바는 흉내 내지 않는다 — 글래스·머티리얼·배경·외형 설정을 앱이 그리지 않는다(§1.4, 제안서 '재질').
    func testTheSystemTabBarIsNotImitated() throws {
        let nav = compact(try source("DiveComputer/DatumNavigation.swift"))
        for forbidden in ["glassEffect", "Material", ".background(", "UITabBarAppearance", "toolbarBackground", "Capsule(", "RoundedRectangle("] {
            XCTAssertFalse(nav.contains(forbidden), "DatumNavigation이 '\(forbidden)'를 쓴다 — 시스템 탭 바를 흉내 내지 않는다")
        }
        let content = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertFalse(content.contains("UITabBarAppearance"), "탭 바 외형은 시스템 구현 그대로 받는다")
    }

    /// 탭 바의 선택 색은 토큰 한 곳에서만 온다 — `.tint(DiveColors.depthAdaptive)`. Datum 액센트(§1.1 #4BA3EC/#0B6BB8)는
    ///   datum/foundation이 이 토큰을 플래그 뒤에서 Datum.Color.accent로 재지정해서 들어온다(그 재지정은 DatumTokenTests가 고정).
    ///   두 고정이 이어져야 Datum 탭 바가 액센트로 칠해진다 — 탭 바에 색을 따로 적거나 크롬이 자기 틴트를 가지면 사슬이 끊긴다.
    func testTabBarTintComesFromTheTokenDatumRepoints() throws {
        let content = compact(try source("DiveComputer/ContentView.swift"))
        let renewal = try slice(content, from: "private var renewalTabs: some View {", to: "private var renewalTabSelection: Binding<Int> {")
        let tints = renewal.components(separatedBy: ".tint(").dropFirst().map { $0.prefix(while: { $0 != ")" }) }
        XCTAssertEqual(tints, ["DiveColors.depthAdaptive"], "리뉴얼 탭 바의 틴트가 Datum이 재지정하는 토큰 하나가 아니다: \(tints)")
        let chrome = try slice(compact(try source("DiveComputer/DatumNavigation.swift")),
                               from: "struct RenewalTabBarChrome<CustomBar: View>: ViewModifier {", to: "struct TodayTitleChrome")
        for forbidden in [".accentColor(", ".foregroundStyle(", ".foregroundColor(", ".tint("] {
            XCTAssertFalse(chrome.contains(forbidden), "탭 바 크롬이 자기 색('\(forbidden)')을 가진다 — 틴트는 renewalTabs의 토큰 하나")
        }
    }

    /// 탭 바를 숨기는 곳은 두 군데뿐이다 — RenewalTabBarChrome의 플래그 OFF 분기와 레거시 5탭. 탭 루트(투데이·로그·플랜·마이)나
    ///   그 밖의 화면이 시스템 탭 바를 숨기면, 플래그 OFF에서는 원래 숨겨진 바라 아무 차이가 없어 보이지만 Datum에서는 커스텀 바도
    ///   시스템 바도 없는 탭이 생겨 다른 탭으로 갈 길이 사라진다. 대상 전체(주석을 지운 소스)를 훑는다.
    ///   푸시된 상세에서 숨기는 것은 시스템 패턴이다 — 필요해지면 그 파일을 아래 허용 목록에 이유와 함께 더한다.
    func testOnlyTheCustomBarPathsHideTheSystemTabBar() throws {
        let appDir = repoRoot().appendingPathComponent("DiveComputer")
        let hide = try NSRegularExpression(pattern: #"\.toolbar(?:Visibility)?\( ?\.hidden ?, ?for: [^)]*\.tabBar|hidesBottomBarWhenPushed|UITabBar\.appearance\(\)|tabBar\.isHidden"#)
        var found: [String: Int] = [:]
        let files = try XCTUnwrap(FileManager.default.enumerator(at: appDir, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            scanned += 1
            let n = hide.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            if n > 0 { found[url.lastPathComponent, default: 0] += n }
        }
        XCTAssertGreaterThan(scanned, 50, "iPhone 대상 소스를 찾지 못했다 — 아무것도 훑지 않고 통과하면 안 된다")
        XCTAssertEqual(found, ["DatumNavigation.swift": 1, "ContentView.swift": 1],
                       "탭 바를 숨기는 곳이 커스텀 바 경로 두 군데가 아니다: \(found)")
        // 허용된 두 곳이 정확히 그 자리인지 — 크롬의 OFF 분기, 레거시 5탭.
        let chrome = try slice(compact(try source("DiveComputer/DatumNavigation.swift")),
                               from: "struct RenewalTabBarChrome<CustomBar: View>: ViewModifier {", to: "struct TodayTitleChrome")
        XCTAssertTrue(try slice(chrome, from: "} else {", to: "customBar() }").contains(".toolbar(.hidden, for: .tabBar)"),
                      "DatumNavigation의 허용된 한 곳이 RenewalTabBarChrome의 플래그 OFF 분기가 아니다")
        let legacy = try slice(compact(try source("DiveComputer/ContentView.swift")), from: "private var legacyTabs: some View {", to: "var body: some View {")
        XCTAssertTrue(legacy.contains(".toolbar(.hidden, for: .tabBar)"), "ContentView의 허용된 한 곳이 레거시 5탭이 아니다")
        for tabRoot in ["TodayView.swift", "DiveLogListView.swift", "DivePlannerView.swift", "MeView.swift"] {
            XCTAssertNil(found[tabRoot], "탭 루트 \(tabRoot)가 시스템 탭 바를 숨긴다 — Datum에서 탭 바가 사라진다")
        }
    }

    /// 시스템 탭 바의 재탭은 커스텀 바와 같은 규칙으로 탭 루트를 다시 세운다(플랜 제외). 플래그 OFF면 `$promoTab` 그대로.
    func testSystemBarReselectUsesTheSameRootRule() throws {
        let content = compact(try source("DiveComputer/ContentView.swift"))
        let binding = try slice(content, from: "private var renewalTabSelection: Binding<Int> {", to: "private var legacyTabs: some View {")
        // 리뷰 반영(2026-09-28)으로 의도적으로 바꾼 기대값: 가드의 조건 UIRenewal.datumNavigation → 보이는 시스템 탭 바 술어
        //   UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation — 크롬·탭 바 아래 여백과 같은 조건, DatumBottomClearanceTests B5).
        //   renewalTabs 안에서는 phase2TodayIA가 늘 참이라 동작은 같다.
        XCTAssertTrue(binding.hasPrefix(" guard UIRenewal.usesSystemTabBar else { return $promoTab }"),
                      "플래그 OFF 경로의 선택 바인딩이 바뀌었다: \(binding.prefix(80))")
        XCTAssertTrue(binding.contains("switch SystemTabSelection.route(current: promoTab, requested: requested)"))
        XCTAssertTrue(binding.contains("case .select(let tab): promoTab = tab"), "다른 탭 선택이 선택을 바꾸지 않는다")
        XCTAssertTrue(binding.contains("case .reselect(let tab): if TabReselect.resetsRoot(tab: tab) { tabRootTokens[tab, default: 0] += 1 }"),
                      "시스템 탭 바의 재탭이 TabReselect 규칙(플랜 제외)으로 루트를 다시 세우지 않는다")
        XCTAssertFalse(try slice(binding, from: "case .reselect", to: "}").contains("promoTab ="),
                       "재탭이 선택을 바꾼다")
    }

    /// 탭 아이콘: 플래그 OFF면 기존 아이콘(DiveTabBar.Item.renewal과 같은 값 — 숨겨진 시스템 바에만 쓰인다),
    ///   ON이면 제안서의 네 심볼. iOS 18에서도 있는 심볼이어야 한다(book.pages = iOS 17, 나머지 iOS 16).
    func testTabSymbolsKeepTheOldIconsWhenOffAndExistWhenOn() {
        let legacy = ["sun.max.fill", "book.fill", "map.fill", "person.crop.circle.fill"]
        for i in 0..<4 {
            XCTAssertEqual(RenewalTabSymbol.name(i, datum: false), legacy[i], "플래그 OFF 탭 \(i)의 아이콘이 바뀌었다")
            XCTAssertEqual(RenewalTabSymbol.name(i, datum: false), DiveTabBar.Item.renewal[i].icon)
        }
        XCTAssertEqual((0..<4).map { RenewalTabSymbol.name($0, datum: true) },
                       ["water.waves", "book.pages", "chart.line.downtrend.xyaxis", "person.crop.circle"])
        for name in RenewalTabSymbol.datum {
            XCTAssertNotNil(UIImage(systemName: name), "SF Symbol '\(name)'이 없다")
        }
        XCTAssertEqual(DiveTabBar.Item.renewal.map(\.labelKey), ["tab.today", "tab.logbook", "tab.plan", "tab.me"],
                       "리뉴얼 4탭의 구성·순서가 바뀌었다")
    }

    // MARK: - §1.5 투데이 라지 타이틀

    /// 플래그 ON: 브랜드 헤더 없음 + 시스템 라지 타이틀(tab.today). OFF: 헤더 + 제목 없는 인라인 바(지금 그대로).
    func testTodayUsesTheSystemLargeTitleOnlyUnderDatum() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let stack = try slice(today, from: "VStack(spacing: DiveSpacing.xxxl) {", to: "heroSlot")
        XCTAssertEqual(stack.trimmingCharacters(in: .whitespaces), "if !UIRenewal.datumNavigation { brandHeader }",
                       "투데이 첫 줄이 플래그로 갈리지 않는다: \(stack)")
        XCTAssertTrue(today.contains(".modifier(TodayTitleChrome(usesLargeTitle: UIRenewal.datumNavigation))"))
        // 제목 모드는 크롬 한 곳에서만 — TodayView에 직접 두면 라지 타이틀을 덮어쓴다.
        XCTAssertFalse(today.contains(".navigationBarTitleDisplayMode("), "TodayView가 제목 표시 모드를 직접 정한다")
        XCTAssertFalse(today.contains(".navigationTitle("), "TodayView가 제목을 직접 정한다")

        let nav = compact(try source("DiveComputer/DatumNavigation.swift"))
        let chrome = try slice(nav, from: "struct TodayTitleChrome: ViewModifier {", to: "static let titleKey")
        let large = try slice(chrome, from: "if usesLargeTitle {", to: "} else {")
        XCTAssertEqual(large.trimmingCharacters(in: .whitespaces),
                       "content .navigationTitle(Text(TodayTitleChrome.titleKey.localized)) .navigationBarTitleDisplayMode(.large)")
        let legacy = try slice(chrome, from: "} else {", to: "} }")
        XCTAssertEqual(legacy.trimmingCharacters(in: .whitespaces), "content .navigationBarTitleDisplayMode(.inline)",
                       "플래그 OFF 경로의 투데이 내비게이션 바가 바뀌었다")
    }

    /// 화면 제목은 탭 이름과 같은 키 — 탭 바의 '투데이'와 제목이 한 문자열이다.
    func testTodayTitleIsTheTabLabel() throws {
        XCTAssertEqual(TodayTitleChrome.titleKey, "tab.today")
        let content = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(content.contains("TodayView(viewModel: viewModel) .id(tabRootTokens[0, default: 0]) .tabItem { Label(\"tab.today\".localized"))
        XCTAssertEqual(try value("tab.today", "ko"), "투데이", "오너 결정 §1.5의 제목 '투데이'")
    }

    /// 14개 언어 모두 제목이 있고, 가장 좁은 iPhone(375pt, 좌우 16pt 여백)에서 모든 글자 크기(AX5 포함)로 한 줄에 들어간다.
    ///   시스템 라지 타이틀은 SF Pro Bold의 .largeTitle 텍스트 스타일이다. fr 'Aujourd'hui' AX5 캡처 실측 ≈ 315pt.
    func testTodayTitleFitsEveryLocaleAtEveryTextSize() throws {
        let budget: CGFloat = 375 - 2 * 16
        let categories: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
            .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
        ]
        var widest: (String, CGFloat) = ("", 0)
        for locale in Self.locales {
            let title = try value("tab.today", locale)
            XCTAssertFalse(title.isEmpty, "\(locale): 제목이 비었다")
            XCTAssertNotEqual(title, "tab.today", "\(locale): 키가 그대로 보인다")
            for category in categories {
                let base = UIFont.preferredFont(forTextStyle: .largeTitle,
                                                compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
                let font = UIFont.systemFont(ofSize: base.pointSize, weight: .bold)
                let w = (title as NSString).size(withAttributes: [.font: font]).width
                if w > widest.1 { widest = ("\(locale) \(category.rawValue)", w) }
                XCTAssertLessThanOrEqual(w, budget, "\(locale) \(category.rawValue): '\(title)' \(w)pt > \(budget)pt — 라지 타이틀이 잘린다")
            }
        }
        print("DatumNavigationTests widest large title: \(widest.0) \(widest.1)pt / \(budget)pt")
    }
}
