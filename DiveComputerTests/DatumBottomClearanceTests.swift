//
//  DatumBottomClearanceTests.swift
//  DiveComputerTests
//
//  Datum 하단 여백(오너 결정 2026-09-28 '추가 결정 5'). 2.2 on/final 화면별 플래그: 시스템 탭 바가 실제로 보일 때만 —
//  UIRenewal.usesSystemTabBar(= phase2TodayIA && datumNavigation, 탭 바 크롬이 읽는 것과 같은 술어) 뒤.
//
//  고정하는 것:
//   B1 TabBarBottomClearance: 시스템 탭 바면 기존 커스텀 바가 덮던 16pt만 뺀다(0 아래로는 내려가지 않는다), 끄면 기존 값 그대로.
//   B2 배선(주석 뺀 소스): 투데이 · 플랜 · 로그 상세는 아래 여백을 이 함수로, 마이 목록은 TabBarListBottomMargin으로 받고,
//      그 조건은 시스템 탭 바를 켜는 조건(RenewalTabBarChrome)과 같은 술어다. 숫자 아래 여백이 남아 있지 않다. 로그 상세는 그 값을
//      body 밖의 계산 속성(scrollBottomPadding)에서 읽는다 — body는 플래그로 갈리지 않는다(DatumProfileChartTests P7).
//   B3 목록 아래 여백을 실제로 그려 잰다: 켜면 마지막 행 아래가 한 간격 단계(xs)로 줄고 그 감소가 기존 바가 덮던 몫 이상,
//      끄면 모디파이어가 없는 목록과 같다(플래그 OFF 화면 불변). contentMargins가 목록 기본값을 '바꾸는지' '더하는지'가
//      이 수치를 가른다 — 더하는 구현이면 여백이 오히려 늘어난다.
//   B4 탭 바가 보이는 푸시 화면(리뷰 2026-09-28, '다른 Datum 화면도 같은 빈 여백이 있으면 함께'): 스크롤 루트가 ScrollView인
//      푸시 화면 — AI 리포트 목록 · 리포트 상세 · 가져온 다이브 상세 · 구독 · 다이브 화면 설정 · 피드백 · 개인정보 처리방침 ·
//      안전 고지 · 스튜디오(마이 안) · 영상 편집기 · 일괄 처리 · 계정 삭제 · 워치 설정 안내 — 도 같은 함수로 아래 여백을 받는다. 시트로도 뜨는 워치 설정 안내는
//      푸시될 때만(pushedUnderTabBar) 뺀다 — 시트에는 탭 바가 없다. 목록(Form/List)인 설정 화면은 시스템 목록 여백을 그대로 둔다.
//   B5 (리뷰 2026-09-28) 여백은 탭 바 플래그 하나가 아니라 **보이는 시스템 탭 바**를 따른다: 술어 본문이 두 플래그의 곱이고,
//      타깃 전체의 모든 여백 호출부가 그 술어를 읽으며 datumNavigation을 직접 읽지 않는다. datumNavigation만 읽으면 Release에서
//      phase2TodayIA 한 줄만 되돌렸을 때 레거시 5탭의 불투명 커스텀 바(98pt) 아래에서 푸시 화면의 마지막 16pt가 가려진다.
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

@MainActor
final class DatumBottomClearanceTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝 `//`)을 지우고 공백을 하나로 접는다. 이 테스트가 보는 구간의 문자열 리터럴에는 `//`가 없다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let r = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<r.lowerBound])
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
    private func occurrences(_ needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    // MARK: - B1 값

    func testB1_systemTabBarRemovesOnlyTheLegacyOverlapAndFlagOffKeepsEveryValue() {
        XCTAssertEqual(TabBarBottomClearance.legacyBarOverlap, DiveSpacing.lg, "기존 바가 덮던 몫(계측 15.3pt)은 한 간격 단계 16pt")
        XCTAssertEqual(TabBarBottomClearance.systemTabBarListBottomMargin, DiveSpacing.xs)

        // 플래그 OFF: 호출부가 넘기는 기존 값 그대로(투데이·로그 상세 16, 플랜 24).
        for legacy in [0, DiveSpacing.xs, DiveSpacing.lg, DiveSpacing.xl, DiveSpacing.xxl] {
            XCTAssertEqual(TabBarBottomClearance.bottomPadding(legacy: legacy, systemTabBar: false), legacy,
                           "플래그 OFF 아래 여백 \(legacy)이 바뀌었다")
        }
        // 시스템 탭 바: 16pt만 뺀다.
        XCTAssertEqual(TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: true), 0, "투데이·로그 상세")
        XCTAssertEqual(TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxl, systemTabBar: true), DiveSpacing.sm, "플랜")
        // 0 아래로는 내려가지 않는다 — 음수 여백은 내용을 안전 영역 밖(캡슐 밑)으로 민다.
        XCTAssertEqual(TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xs, systemTabBar: true), 0)
        XCTAssertEqual(TabBarBottomClearance.bottomPadding(legacy: 0, systemTabBar: true), 0)
    }

    // MARK: - B2 배선

    func testB2_callSitesTakeTheClearanceFromTheSystemTabBarPredicate() throws {
        // 2.2 on/final에서 의도적으로 바꾼 기대값(이 파일 네 곳): 플래그 UIRenewal.phase8Datum → 탭 바 플래그 UIRenewal.datumNavigation.
        // 리뷰 반영(2026-09-28)으로 다시 의도적으로 바꾼 기대값(같은 네 곳 + 테스트 이름): UIRenewal.datumNavigation →
        //   UIRenewal.usesSystemTabBar(phase2TodayIA && datumNavigation — B5). 여백과 시스템 탭 바가 **같은 조건**이어야 한다는 계약은 그대로다.
        let clearance = "systemTabBar: UIRenewal.usesSystemTabBar"

        let today = compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertEqual(occurrences(".padding(.top, DiveSpacing.lg) .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, \(clearance)))",
                                   in: today), 1, "투데이 본문 스택의 아래 여백이 TabBarBottomClearance가 아니다")
        let todaySite = try slice(today, from: "emptyState } }", to: ".background(DiveColors.iphoneBg.ignoresSafeArea())")
        XCTAssertFalse(todaySite.contains(".padding(.vertical,"), "투데이 본문 스택에 수직 숫자 여백이 남았다: \(todaySite)")

        let planner = compact(try source("DiveComputer/DivePlannerView.swift"))
        XCTAssertEqual(occurrences(".padding() .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxl, \(clearance)))",
                                   in: planner), 1, "플랜 아래 여백이 TabBarBottomClearance가 아니다")
        XCTAssertFalse(planner.contains(".padding(.bottom, DiveSpacing.xxl)"), "플랜에 숫자 아래 여백이 남았다")

        // 로그 상세는 플래그를 body 밖의 계산 속성에서 읽는다 — body는 플래그로 갈리지 않는다(DatumProfileChartTests P7).
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let detailBody = try slice(detail, from: "var body: some View { ScrollView {", to: ".background(DiveColors.iphoneBg.ignoresSafeArea())")
        XCTAssertTrue(detailBody.hasSuffix(".padding(.horizontal, DiveSpacing.lg) .padding(.top, DiveSpacing.lg) .padding(.bottom, scrollBottomPadding) } "),
                      "로그 상세 스크롤 내용의 여백 배선이 바뀌었다: …\(detailBody.suffix(220))")
        XCTAssertEqual(occurrences("private var scrollBottomPadding: CGFloat { TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, \(clearance)) }",
                                   in: detail), 1, "로그 상세 아래 여백이 TabBarBottomClearance가 아니다")

        let me = compact(try source("DiveComputer/MeView.swift"))
        XCTAssertEqual(occurrences(".listStyle(.insetGrouped) .modifier(TabBarListBottomMargin(\(clearance)))", in: me), 1,
                       "마이 목록의 아래 여백이 TabBarListBottomMargin이 아니다")

        // 같은 조건: 시스템 탭 바를 켜는 곳도 UIRenewal.usesSystemTabBar다(다른 조건이면 커스텀 바 위에서 여백만 줄어든다).
        let content = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertEqual(occurrences(".modifier(RenewalTabBarChrome(usesSystemTabBar: UIRenewal.usesSystemTabBar)", in: content), 1)

        // 모디파이어: 켜면 내용 여백만(스크롤 막대 아님), 끄면 아무것도 덧대지 않는다.
        let file = compact(try source("DiveComputer/Design/TabBarBottomClearance.swift"))
        let modifier = try slice(file, from: "struct TabBarListBottomMargin: ViewModifier {", to: "#endif")
        XCTAssertTrue(modifier.contains("if systemTabBar { content.contentMargins(.bottom, TabBarBottomClearance.systemTabBarListBottomMargin, for: .scrollContent) } else { content }"),
                      "TabBarListBottomMargin의 두 갈래가 바뀌었다: \(modifier)")
    }

    // MARK: - B4 탭 바가 보이는 푸시 화면

    func testB4_pushedScrollScreensUnderTheTabBarTakeTheSameClearance() throws {
        func clearance(_ legacy: String, _ flag: String = "UIRenewal.usesSystemTabBar") -> String {
            "TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.\(legacy), systemTabBar: \(flag))"
        }
        // (화면, 주석 뺀 구간, 그 구간에 한 번 있어야 하는 배선, 그 구간에 남아 있으면 안 되는 옛 식)
        let report = compact(try source("DiveComputer/DiveReportView.swift"))
        let contact = compact(try source("DiveComputer/ContentView.swift"))
        let sites: [(String, String, String, String)] = [
            ("AI 리포트 목록", try slice(report, from: "struct DiveReportListView: View {", to: "struct ScoreMethodologySheet: View {"),
             ".padding(.horizontal, DiveSpacing.xl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.horizontal, DiveSpacing.xl) .padding(.vertical, DiveSpacing.lg) } .background("),
            ("리포트 상세", try slice(report, from: "struct DiveReportDetailView: View {", to: "private var scoreHero: some View {"),
             "disclaimerView Spacer(minLength: \(clearance("xl"))) } .padding(.horizontal, DiveSpacing.xl) .padding(.top, DiveSpacing.lg) }",
             "Spacer(minLength: DiveSpacing.xl)"),
            ("구독", try slice(compact(try source("DiveComputer/SubscriptionView.swift")), from: "var body: some View {", to: "private var promoFreeBanner"),
             "Spacer(minLength: \(clearance("xxl"))) } .padding(.horizontal, DiveSpacing.xl) .padding(.top, DiveSpacing.lg) }",
             "Spacer(minLength: DiveSpacing.xxl)"),
            ("다이브 화면 설정", try slice(compact(try source("DiveComputer/WatchDisplayConfigView.swift")), from: "var body: some View {", to: "private var previewSection"),
             "resetSection } .padding(.horizontal, DiveSpacing.xxl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg"))) }",
             ".padding(.vertical, DiveSpacing.lg) }"),
            ("가져온 다이브 상세", try slice(compact(try source("DiveComputer/ImportedDiveLogViews.swift")), from: "private func content(_ dive: ImportedDiveLog) -> some View {", to: ".toolbar {"),
             "sourceCard(dive) } .padding(.horizontal, DiveSpacing.lg) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg"))) }",
             "sourceCard(dive) } .padding(DiveSpacing.lg)"),
            ("피드백", try slice(compact(try source("DiveComputer/FeedbackView.swift")), from: "var body: some View {", to: ".background(DiveColors.iphoneBg.ignoresSafeArea())"),
             ".padding(.horizontal, DiveSpacing.xl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("xxxl"))) }",
             ".padding(.bottom, DiveSpacing.xxxl)"),
            ("안전 고지", try slice(contact, from: "struct SafetyDisclaimerDetailView: View {", to: "struct PrivacyPolicyView: View {"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.vertical, DiveSpacing.lg) }"),
            ("개인정보 처리방침", try slice(contact, from: "struct PrivacyPolicyView: View {", to: "#endif"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.vertical, DiveSpacing.lg) }"),
            ("스튜디오", try slice(compact(try source("DiveComputer/PhotoEditor/StudioTabView.swift")), from: "private var studioContent: some View {", to: ".navigationTitle(Text(\"studio.title\".localized))"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.bottom, \(clearance("xxxl"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.bottom, DiveSpacing.xxxl)"),
            ("영상 편집기", try slice(compact(try source("DiveComputer/PhotoEditor/VideoEditorView.swift")), from: "var body: some View {", to: ".navigationTitle(\"video.title\".localized)"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.bottom, \(clearance("xxxl"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.bottom, DiveSpacing.xxxl)"),
            ("일괄 처리", try slice(compact(try source("DiveComputer/PhotoEditor/BatchProcessingView.swift")), from: "var body: some View {", to: ".navigationTitle(\"batch.title\".localized)"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.bottom, \(clearance("xxxl"))) } .background(DiveColors.iphoneBg.ignoresSafeArea())",
             ".padding(.bottom, DiveSpacing.xxxl)"),
            ("계정 삭제", try slice(compact(try source("DiveComputer/AccountDeletionView.swift")), from: "var body: some View {", to: ".navigationTitle(\"delete_account.nav_title\".localized)"),
             ".padding(.horizontal, DiveSpacing.xl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("xxxl"))) }",
             ".padding(.bottom, DiveSpacing.xxxl)"),
            ("워치 설정 안내", try slice(compact(try source("DiveComputer/WatchSetupGuideView.swift")), from: "struct WatchSetupGuideView: View {", to: ".background(DiveColors.iphoneBg.ignoresSafeArea())"),
             ".padding(.horizontal, DiveSpacing.xxl) .padding(.top, DiveSpacing.lg) .padding(.bottom, \(clearance("lg", "pushedUnderTabBar && UIRenewal.usesSystemTabBar"))) }",
             ".padding(.vertical, DiveSpacing.lg)"),
        ]
        for (name, segment, wiring, stale) in sites {
            XCTAssertEqual(occurrences(wiring, in: segment), 1, "\(name): 아래 여백이 TabBarBottomClearance가 아니다 — …\(segment.suffix(260))")
            XCTAssertFalse(segment.contains(stale), "\(name): 숫자 아래 여백(\(stale))이 남았다")
        }

        // 워치 설정 안내: 기본값은 시트 쪽(false), 탭 바 아래로 푸시하는 곳만 true를 넘긴다.
        let guide = compact(try source("DiveComputer/WatchSetupGuideView.swift"))
        XCTAssertEqual(occurrences("var pushedUnderTabBar = false", in: guide), 1)
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertEqual(occurrences("NavigationLink(destination: WatchSetupGuideView(pushedUnderTabBar: true))", in: settings), 1,
                       "워치 설정(마이 안)의 푸시가 pushedUnderTabBar를 넘기지 않는다")
        for sheetFile in ["DiveComputer/TodayView.swift", "DiveComputer/ContentView.swift"] {
            let src = compact(try source(sheetFile))
            XCTAssertEqual(occurrences("WatchSetupGuideView()", in: src), 1, "\(sheetFile): 시트의 워치 설정 안내가 기본값(시트 쪽)이 아니다")
            XCTAssertFalse(src.contains("pushedUnderTabBar: true"), "\(sheetFile): 시트가 탭 바 여백을 뺀다")
        }
    }

    // MARK: - B5 보이는 시스템 탭 바를 따른다 (리뷰 2026-09-28)

    /// 한 타깃 폴더의 모든 .swift(주석 제거·공백 접기)를 (상대 경로, 소스)로.
    private func swiftSources(in folder: String) throws -> [(String, String)] {
        let dir = repoRoot().appendingPathComponent(folder)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil), "폴더 없음: \(folder)")
        var out: [(String, String)] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            out.append((String(url.path.dropFirst(repoRoot().path.count + 1)), compact(try String(contentsOf: url, encoding: .utf8))))
        }
        return out
    }

    /// 여백은 탭 바 플래그 하나가 아니라 두 플래그의 곱(시스템 탭 바가 실제로 보이는가)을 따른다. 레거시 5탭(phase2TodayIA만 되돌린
    ///   Release 롤백)의 커스텀 바는 불투명하고 98pt라, datumNavigation만 읽는 여백은 그 바 아래에서 푸시 화면의 마지막 16pt를 숨긴다.
    ///   술어 본문 · 타깃 전체의 모든 호출부(TabBarBottomClearance.bottomPadding · TabBarListBottomMargin)가 그 술어를 읽는지 ·
    ///   탭 바 플래그를 끄면 술어도 꺼지는지를 본다.
    func testB5_clearanceFollowsTheVisibleSystemTabBarNotTheNavigationFlagAlone() throws {
        let renewal = compact(try source("DiveComputer/UIRenewal.swift"))
        XCTAssertEqual(occurrences("static var usesSystemTabBar: Bool { phase2TodayIA && datumNavigation }", in: renewal), 1,
                       "시스템 탭 바 술어가 '리뉴얼 4탭 && 탭 바 플래그'가 아니다")
        let paddingCall = try NSRegularExpression(pattern: #"TabBarBottomClearance\.bottomPadding\(legacy: [^,]+, systemTabBar: ([^)]+)\)"#)
        let listCall = try NSRegularExpression(pattern: #"TabBarListBottomMargin\(systemTabBar: ([^)]+)\)"#)
        var sites = 0
        for (path, src) in try swiftSources(in: "DiveComputer") where path != "DiveComputer/Design/TabBarBottomClearance.swift" {
            let ns = src as NSString
            for re in [paddingCall, listCall] {
                for m in re.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                    sites += 1
                    let argument = ns.substring(with: m.range(at: 1))
                    XCTAssertTrue(["UIRenewal.usesSystemTabBar", "pushedUnderTabBar && UIRenewal.usesSystemTabBar"].contains(argument),
                                  "\(path): 탭 바 아래 여백이 보이는 시스템 탭 바가 아닌 조건을 읽는다 — \(argument)")
                }
            }
            // 모양이 달라 위 식에 걸리지 않는 호출(인자 이름을 바꾼 호출 등)도 탭 바 플래그를 직접 읽지 않는다.
            for anchor in ["TabBarBottomClearance.bottomPadding(", "TabBarListBottomMargin("] {
                var rest = Substring(src)
                while let r = rest.range(of: anchor) {
                    let call = rest[r.upperBound...].prefix(120)
                    XCTAssertFalse(call.contains("UIRenewal.datumNavigation"), "\(path): 탭 바 아래 여백이 datumNavigation을 직접 읽는다 — \(call)")
                    rest = rest[r.upperBound...]
                }
            }
        }
        // 투데이 · 플랜 · 로그 상세 · 마이 목록 + 탭 바 아래 푸시 화면 13곳(B4) = 17 — 아무것도 못 찾아 통과하지 않는다.
        XCTAssertEqual(sites, 17, "탭 바 아래 여백 호출부 수가 다르다 — 스캔이 틀렸거나 호출부가 늘었다(새 호출부도 이 술어를 읽어야 한다)")
        // 크롬과 재탭 바인딩도 같은 술어다.
        let content = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertEqual(occurrences("guard UIRenewal.usesSystemTabBar else { return $promoTab }", in: content), 1)
        XCTAssertFalse(content.contains("RenewalTabBarChrome(usesSystemTabBar: UIRenewal.datumNavigation)"))
        // 런타임: 탭 바 플래그를 끄면 술어도 꺼지고, 켜면 리뉴얼 4탭 여부를 그대로 따른다(phase2TodayIA는 테스트에서 강제할 수 없다).
        withDatumScreen(.navigation, on: false) { XCTAssertFalse(UIRenewal.usesSystemTabBar, "탭 바 플래그를 꺼도 시스템 탭 바 술어가 켜져 있다") }
        withDatumScreen(.navigation, on: true) { XCTAssertEqual(UIRenewal.usesSystemTabBar, UIRenewal.phase2TodayIA) }
    }

    // MARK: - B3 목록을 그려 잰다

    private final class Probe { var maxY: CGFloat = -1 }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.bounds.height > 200 { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    private enum ListVariant { case modifier(Bool), plain }

    /// 마이와 같은 목록(insetGrouped, 마지막 행 = 여백 없는 행)을 창에 띄워 끝까지 스크롤하고,
    ///   마지막 행 아래에서 스크롤 영역의 아래 경계(창 높이 − 안전 영역)까지의 거리를 잰다.
    private func bottomGap(_ variant: ListVariant) async throws -> CGFloat {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let probe = Probe()
        let list = List {
            ForEach(0..<40, id: \.self) { i in
                Section { Text("row \(i)") }
            }
            Section {
                Color.clear
                    .frame(height: 60)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { probe.maxY = $0 }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        let root: AnyView
        switch variant {
        case .modifier(let on): root = AnyView(list.modifier(TabBarListBottomMargin(systemTabBar: on)))
        case .plain: root = AnyView(list)
        }
        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(nanoseconds: 800_000_000)
        let scroll = try XCTUnwrap(firstScrollView(in: host.view), "목록의 스크롤 뷰를 찾지 못했다")
        for _ in 0..<3 {
            scroll.layoutIfNeeded()
            let maxOffset = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top, maxOffset)), animated: false)
            try await Task.sleep(nanoseconds: 400_000_000)
        }
        XCTAssertGreaterThan(probe.maxY, 0, "마지막 행이 그려지지 않았다")
        let boundary = window.bounds.height - host.view.safeAreaInsets.bottom
        return boundary - probe.maxY
    }

    func testB3_listBottomMarginShrinksByAtLeastTheLegacyOverlapOnlyWithTheSystemTabBar() async throws {
        let plain = try await bottomGap(.plain)
        let off = try await bottomGap(.modifier(false))
        let on = try await bottomGap(.modifier(true))
        XCTAssertEqual(off, plain, accuracy: 0.5, "플래그 OFF 목록의 아래 여백이 바뀌었다(\(off) ≠ 모디파이어 없는 \(plain))")
        XCTAssertEqual(on, TabBarBottomClearance.systemTabBarListBottomMargin, accuracy: 0.5,
                       "시스템 탭 바 목록의 마지막 행 아래가 \(on)pt — 한 간격 단계(\(TabBarBottomClearance.systemTabBarListBottomMargin))가 아니다")
        XCTAssertGreaterThanOrEqual(plain - on, TabBarBottomClearance.legacyBarOverlap - 0.5,
                                    "줄어든 몫 \(plain - on)pt가 기존 바가 덮던 \(TabBarBottomClearance.legacyBarOverlap)pt보다 작다 — 빈 띠가 남는다")
    }
}
