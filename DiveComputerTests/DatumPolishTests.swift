//
//  DatumPolishTests.swift
//  DiveComputerTests
//
//  Datum 'Release ON 전 필수' 정리분(2026-09-28). 2.2 on/final 화면별 플래그: 투데이 정렬·여백은 탭 바·투데이 플래그 datumNavigation,
//  색 정리는 색·배경 플래그 datumSurfaces 뒤(둘 다 Release ON). 끈 쪽 값 검사는 그 플래그만 강제로 끄고 잰다.
//
//  고정하는 것:
//   G  투데이 정렬: 본문(카드·섹션 제목)이 라지 타이틀 '투데이'와 같은 선에 선다. 숫자가 아니라 시스템 레이아웃 여백을 읽는다 —
//      UIKit의 여백은 창 폭으로 정해진다(계측: ≤ 402pt 16, 440pt 20). 실제 NavigationStack을 창에 띄워 라지 타이틀 UILabel의
//      위치와 본문 위치를 잰다(320·375·402·430·440pt, 기본·AX5 글자 크기). 플래그 OFF는 종전 24pt 거터 그대로.
//   S  색 정리(DatumStatusInk): 켠 쪽에 안전 의미가 아닌 초록·빨강이 없다(Pro 배지, 구독 행·구독 화면의 선물 상자·체험,
//      로그 상세 모드 알약, AI 카드 테두리, 로그북 최대 수심). 끈 쪽은 변경 전 호출부의 값 그대로. 호출부 배선(주석 뺀 소스).
//      새 중립 칩(text.secondary on fill.track)이 카드 위에서 시트 안팎 모두 4.5:1(S5 — 글자·글리프를 제 바탕 위에 합성해 잰다).
//      리뷰 2026-09-28 반영: 구독 상태는 한 역할 표(subscriptionRole)에서 행과 헤더가 함께 색을 받고 상태색(caution 포함)을 쓰지
//      않는다(S2 의도적 갱신, S6). 로그북 모드 배지·투데이 최근 다이브 카드(배지·수심 값)·상세 헤더의 장소/날짜 글리프·
//      'AI 리포트 생성' 테두리도 상세 모드 칩과 같은 판단.
//   M  DiveMode.primaryColor: Datum에서 스쿠버는 액센트 한 색, 프리다이빙 주황은 그대로, 끈 쪽은 이전 hex.
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

@MainActor
final class DatumPolishTests: XCTestCase {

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

    private enum Look: CaseIterable {
        case light, dark, lightHC, darkHC
        var traits: UITraitCollection {
            switch self {
            case .light: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .normal)])
            case .dark: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .normal)])
            case .lightHC: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .high)])
            case .darkHC: return UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .high)])
            }
        }
    }

    private static let levels: [(String, UIUserInterfaceLevel)] = [("base", .base), ("elevated", .elevated)]

    private func rgba(_ color: Color, _ look: Look, level: UIUserInterfaceLevel = .base) -> RGBA {
        let traits = UITraitCollection(traitsFrom: [look.traits, UITraitCollection(userInterfaceLevel: level)])
        let c = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBA(r: r, g: g, b: b, a: a)
    }
    private func hex(_ v: UInt32, _ a: CGFloat = 1) -> RGBA {
        RGBA(r: CGFloat((v >> 16) & 0xFF) / 255, g: CGFloat((v >> 8) & 0xFF) / 255, b: CGFloat(v & 0xFF) / 255, a: a)
    }
    private func over(_ fg: RGBA, _ bg: RGBA) -> RGBA {
        RGBA(r: fg.r * fg.a + bg.r * (1 - fg.a), g: fg.g * fg.a + bg.g * (1 - fg.a), b: fg.b * fg.a + bg.b * (1 - fg.a), a: 1)
    }
    private func contrast(_ a: RGBA, _ b: RGBA) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGBA) -> CGFloat { 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b) }
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝 `//`)을 지우고 공백을 하나로 접는다. 문자열 리터럴 안의 `//`는 이 테스트가 보는 구간에 없다.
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

    // MARK: - G 투데이 정렬 (실제 창에 띄워 잰다)

    private final class Probe { var minX: CGFloat = -1; var maxX: CGFloat = -1 }

    private func findLabel(_ view: UIView, text: String) -> UILabel? {
        if let label = view as? UILabel, label.text == text, label.window != nil, !label.isHidden, label.alpha > 0.01 {
            return label
        }
        for sub in view.subviews { if let found = findLabel(sub, text: text) { return found } }
        return nil
    }

    private struct Measured { let titleMinX: CGFloat?; let contentMinX: CGFloat; let contentMaxX: CGFloat; let width: CGFloat }

    /// 투데이와 같은 크롬(TodayTitleChrome · TodayContentGutter)을 NavigationStack에 올려 창 폭 `width`에서 잰다.
    private func measure(width: CGFloat, datum: Bool, accessibilityText: Bool) async throws -> Measured {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let probe = Probe()
        let root = NavigationStack {
            ScrollView {
                VStack(spacing: DiveSpacing.xxxl) {
                    Color.clear
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                            probe.minX = frame.minX
                            probe.maxX = frame.maxX
                        }
                }
                .modifier(TodayContentGutter(followsSystemMargins: datum))
            }
            .modifier(TodayTitleChrome(usesLargeTitle: datum))
        }
        .environment(\.dynamicTypeSize, accessibilityText ? .accessibility5 : .large)
        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        if accessibilityText { window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge }
        window.rootViewController = host
        // 키 윈도로 만들지 않는다: 거터의 첫 값(SystemLayoutMargins.initial)은 키 윈도(테스트 호스트 앱의 402pt 창)에서 읽히므로,
        //   430·440pt에서 제목 선에 닿으려면 리더(SystemLayoutMarginReader)가 이 창의 컨트롤러에서 읽은 값을 알려야 한다.
        //   makeKeyAndVisible이면 첫 값이 이미 이 창의 20pt라 리더가 멈춰도 통과했다(뮤턴트 생존, 2026-09-28).
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        // 리더의 보고는 다음 런루프에서 들어온다 — 첫 값(키 윈도의 여백)과 다른 폭에서 갱신까지 기다린다.
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let title = findLabel(window, text: TodayTitleChrome.titleKey.localized)
        return Measured(titleMinX: title.map { $0.convert($0.bounds, to: window).minX },
                        contentMinX: probe.minX, contentMaxX: probe.maxX, width: width)
    }

    /// Datum: 본문의 왼쪽 선 = 라지 타이틀의 왼쪽 선, 오른쪽 여백도 같은 값(시스템 여백은 좌우 대칭).
    ///   430·440pt(Plus/Max 폭)에서는 시스템 여백이 20이라 16을 숫자로 적은 구현은 여기서 걸린다.
    func testG1_datumTodayContentStartsOnTheLargeTitleLineAtEveryPhoneWidth() async throws {
        var seen: Set<CGFloat> = []
        for width: CGFloat in [320, 375, 402, 430, 440] {
            for ax in [false, true] {
                let m = try await measure(width: width, datum: true, accessibilityText: ax)
                let title = try XCTUnwrap(m.titleMinX, "\(width)pt ax=\(ax): 라지 타이틀 '\(TodayTitleChrome.titleKey.localized)'이 창에 없다")
                XCTAssertEqual(m.contentMinX, title, accuracy: 0.5,
                               "\(width)pt ax=\(ax): 본문이 \(m.contentMinX)pt에서 시작하고 제목은 \(title)pt — 어긋난다")
                XCTAssertEqual(m.width - m.contentMaxX, title, accuracy: 0.5,
                               "\(width)pt ax=\(ax): 오른쪽 여백 \(m.width - m.contentMaxX)pt ≠ 왼쪽 \(title)pt")
                seen.insert(title.rounded())
            }
        }
        // 폭에 따라 여백이 실제로 달라지는 조건을 거쳤는지 — 한 값만 봤다면 숫자 고정 구현도 통과한다.
        XCTAssertGreaterThan(seen.count, 1, "측정한 모든 폭에서 시스템 여백이 같았다(\(seen)) — 폭 의존성을 확인하지 못했다")
    }

    /// 플래그 OFF: 종전 24pt 거터 그대로(플래그 OFF 화면 불변).
    func testG2_flagOffKeepsTheTwentyFourPointGutter() async throws {
        for width: CGFloat in [375, 440] {
            let m = try await measure(width: width, datum: false, accessibilityText: false)
            XCTAssertEqual(m.contentMinX, DiveSpacing.xxl, accuracy: 0.5, "\(width)pt: 플래그 OFF 거터가 바뀌었다")
            XCTAssertEqual(m.width - m.contentMaxX, DiveSpacing.xxl, accuracy: 0.5, "\(width)pt: 플래그 OFF 오른쪽 거터가 바뀌었다")
        }
    }

    /// 배선: TodayView의 본문 스택은 거터 모디파이어 하나로 좌우 여백을 받고, 숫자 거터를 직접 두지 않는다.
    ///   모디파이어의 끈 쪽은 종전 식(`.padding(.horizontal, DiveSpacing.xxl)`) 그대로, 켠 쪽은 리더가 알린 값만 쓴다.
    func testG3_todayWiresTheGutterOnceAndTheModifierReadsTheSystemMargin() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 플래그 이름 UIRenewal.phase8Datum → 탭 바·투데이 플래그 UIRenewal.datumNavigation(두 곳).
        XCTAssertEqual(occurrences(".modifier(TodayContentGutter(followsSystemMargins: UIRenewal.datumNavigation))", in: today), 1)
        XCTAssertFalse(today.contains(".padding(.horizontal, DiveSpacing.xxl) .padding(.vertical, DiveSpacing.lg)"),
                       "TodayView에 숫자 거터가 남았다")
        let gutterSite = try slice(today, from: "emptyState } }", to: ".background(DiveColors.iphoneBg.ignoresSafeArea())")
        // 2026-09-28 의도적 갱신(추가 결정 5 하단 여백): 수직 16pt가 위 16pt + 아래 TabBarBottomClearance로 나뉘었다(플래그 OFF는
        //   아래도 16pt라 종전과 같다 — DatumBottomClearanceTests). 좌우 거터 배선은 그대로다.
        //   리뷰 반영(2026-09-28)으로 의도적으로 바꾼 기대값: 아래 여백의 조건 UIRenewal.datumNavigation → 보이는 시스템 탭 바 술어
        //   UIRenewal.usesSystemTabBar(DatumBottomClearanceTests B5). 좌우 거터는 여전히 탭 바·투데이 플래그 datumNavigation이다.
        XCTAssertEqual(gutterSite.trimmingCharacters(in: .whitespaces),
                       ".modifier(TodayContentGutter(followsSystemMargins: UIRenewal.datumNavigation)) .padding(.top, DiveSpacing.lg) "
                       + ".padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar)) }",
                       "투데이 본문 스택의 여백 배선이 바뀌었다: \(gutterSite)")

        let margins = compact(try source("DiveComputer/SystemLayoutMargins.swift"))
        let body = try slice(margins, from: "struct TodayContentGutter: ViewModifier {", to: "struct SystemLayoutMargins: Equatable {")
        let on = try slice(body, from: "if followsSystemMargins {", to: "} else {")
        XCTAssertEqual(on.trimmingCharacters(in: .whitespaces),
                       "content .padding(.leading, margins.leading) .padding(.trailing, margins.trailing) .background(SystemLayoutMarginReader { margins = $0 })")
        let off = try slice(body, from: "} else {", to: "} } }")
        XCTAssertEqual(off.trimmingCharacters(in: .whitespaces), "content .padding(.horizontal, DiveSpacing.xxl)",
                       "플래그 OFF 거터의 식이 바뀌었다")
        XCTAssertTrue(margins.contains("let margins = SystemLayoutMargins(controller.systemMinimumLayoutMargins)"),
                      "리더가 시스템 최소 여백이 아닌 값을 알린다")
    }

    // MARK: - S 색 정리 (DatumStatusInk)

    private static let statuses: [SubscriptionStatus] = [.loading, .notSubscribed, .inTrial(daysRemaining: 3), .active, .expired]

    /// 켠 쪽의 모든 출력 — 이름과 색. 초록(clear)·빨강(critical)은 이 중 어디에도 없어야 한다.
    private var datumOutputs: [(String, Color)] {
        var out: [(String, Color)] = [
            ("proBadgeGlyph", DatumStatusInk.proBadgeGlyph(datum: true)),
            ("proBadgeFill", DatumStatusInk.proBadgeFill(datum: true)),
            ("promoBannerGlyph", DatumStatusInk.promoBannerGlyph(datum: true)),
            ("promoBannerFill", DatumStatusInk.promoBannerFill(datum: true)),
            ("promoBannerBorder", DatumStatusInk.promoBannerBorder(datum: true)),
            ("trialProgress", DatumStatusInk.trialProgress(datum: true)),
            ("modeChipForeground", DatumStatusInk.modeChipForeground(datum: true)),
            ("logbookMaxDepthValue", DatumStatusInk.logbookMaxDepthValue(datum: true)),
        ]
        for mode in DiveMode.allCases {
            out.append(("modeChipFill.\(mode)", DatumStatusInk.modeChipFill(mode, datum: true)))
            out.append(("logbookModeBadgeFill.\(mode)", DatumStatusInk.logbookModeBadgeFill(mode, datum: true)))
            out.append(("logbookModeBadgeGlyph.\(mode)", DatumStatusInk.logbookModeBadgeGlyph(mode, datum: true)))
            out.append(("detailMetaGlyph.\(mode)", DatumStatusInk.detailMetaGlyph(mode, datum: true)))
            out.append(("generateReportBorder.\(mode)", DatumStatusInk.generateReportBorder(mode, datum: true)))
            out.append(("recentCardBadge.\(mode)", DatumStatusInk.recentCardBadge(mode, datum: true)))
            out.append(("recentCardDepthValue.\(mode)", DatumStatusInk.recentCardDepthValue(mode, datum: true)))
        }
        for status in Self.statuses {
            out.append(("subscriptionRowIcon.\(status)", DatumStatusInk.subscriptionRowIcon(status, datum: true)))
            out.append(("subscriptionHeaderTint.\(status)", DatumStatusInk.subscriptionHeaderTint(status, datum: true)))
            out.append(("subscriptionHeaderBorder.\(status)", DatumStatusInk.subscriptionHeaderBorder(status, datum: true)))
        }
        for (hide, score) in [(false, 95), (false, 40), (true, 0)] {
            out.append(("aiCardBorder.\(hide).\(score)", DatumStatusInk.aiCardBorder(hideScore: hide, score: score, datum: true)))
        }
        return out
    }

    func testS1_datumCarriesNoNonSafetyGreenOrRed() {
        var failures: [String] = []
        for look in [Look.light, .dark, .lightHC, .darkHC] {
            let clear = rgba(Datum.Color.stateClear, look), critical = rgba(Datum.Color.stateCritical, look)
            for (name, color) in datumOutputs {
                let c = rgba(color, look)
                guard c.a > 0.001 else { continue }
                if c.near(clear, tol: 6 / 255) { failures.append("\(name) [\(look)] = 초록(state.clear)") }
                if c.near(critical, tol: 6 / 255) { failures.append("\(name) [\(look)] = 빨강(state.critical)") }
                // 채도 높은 초록 계열 전반(안전 초록과 hex가 달라도) — g가 r·b보다 뚜렷이 큰 색.
                if c.g - max(c.r, c.b) >= 0.15 { failures.append("\(name) [\(look)] 초록 우세 \(c)") }
            }
        }
        XCTAssertTrue(failures.isEmpty, "Datum 정리분에 안전 의미가 아닌 초록·빨강이 남았다: \(failures)")
    }

    func testS2_datumBranchValues() {
        for look in [Look.light, .dark] {
            func eq(_ a: Color, _ b: Color, _ what: String) {
                XCTAssertTrue(rgba(a, look).near(rgba(b, look)), "\(what) [\(look)] \(rgba(a, look)) ≠ \(rgba(b, look))")
            }
            // Pro 배지·모드 알약 = '전체 기록'과 같은 중립 칩
            eq(DatumStatusInk.proBadgeGlyph(datum: true), DataProvenance.fullRecord.tint(datum: true), "Pro 글리프")
            eq(DatumStatusInk.proBadgeFill(datum: true), DataProvenance.fullRecord.badgeFill(datum: true), "Pro 바탕")
            for mode in DiveMode.allCases {
                eq(DatumStatusInk.modeChipFill(mode, datum: true), Datum.Color.fillTrack, "모드 알약 바탕 \(mode)")
            }
            eq(DatumStatusInk.modeChipForeground(datum: true), Datum.Color.textSecondary, "모드 알약 글자")
            // 2026-09-28 의도적 갱신(리뷰): 구독 상태는 안전 판정이 아니라 상태색을 쓰지 않는다. 첫 정리판은 만료·미구독·로딩을
            //   caution으로 칠했고(같은 로딩이 헤더에서는 중립이었다), 이제 행과 헤더가 한 역할 표(subscriptionRole)를 쓴다.
            // 구독 행: 로딩·미구독·체험·구독 중 = 옆 행들과 같은 중립, 만료(할 일) = 액센트
            for status in Self.statuses {
                let got = DatumStatusInk.subscriptionRowIcon(status, datum: true)
                switch status {
                case .inTrial, .active, .notSubscribed, .loading: eq(got, Datum.Color.textSecondary, "구독 행 \(status)")
                case .expired: eq(got, Datum.Color.accent, "구독 행 \(status)")
                }
            }
            // 구독 화면: 체험 = 구독 중 = 액센트, 만료 = 액센트(할 일 — 글리프·제목이 무엇인지 말한다), 테두리 없음
            eq(DatumStatusInk.subscriptionHeaderTint(.inTrial(daysRemaining: 2), datum: true), Datum.Color.accent, "헤더 체험")
            eq(DatumStatusInk.subscriptionHeaderTint(.active, datum: true), Datum.Color.accent, "헤더 구독 중")
            eq(DatumStatusInk.subscriptionHeaderTint(.expired, datum: true), Datum.Color.accent, "헤더 만료")
            eq(DatumStatusInk.subscriptionHeaderTint(.loading, datum: true), Datum.Color.textTertiary, "헤더 로딩")
            eq(DatumStatusInk.subscriptionHeaderTint(.notSubscribed, datum: true), Datum.Color.textTertiary, "헤더 미구독")
            eq(DatumStatusInk.promoBannerGlyph(datum: true), Datum.Color.accent, "프로모 선물 상자")
            eq(DatumStatusInk.promoBannerFill(datum: true), Datum.Color.bgCard, "프로모 바탕")
            eq(DatumStatusInk.trialProgress(datum: true), Datum.Color.accent, "체험 진행")
            eq(DatumStatusInk.logbookMaxDepthValue(datum: true), Datum.Color.textSecondary, "로그북 최대 수심")
            // 모드 식별 표시: 로그북 배지 = 상세 칩과 같은 짝, 헤더의 장소·날짜 글리프 = 중립
            for mode in DiveMode.allCases {
                eq(DatumStatusInk.logbookModeBadgeFill(mode, datum: true), DatumStatusInk.modeChipFill(mode, datum: true), "로그북 모드 배지 바탕 \(mode)")
                eq(DatumStatusInk.logbookModeBadgeGlyph(mode, datum: true), DatumStatusInk.modeChipForeground(datum: true), "로그북 모드 배지 글리프 \(mode)")
                eq(DatumStatusInk.detailMetaGlyph(mode, datum: true), Datum.Color.textSecondary, "상세 장소·날짜 글리프 \(mode)")
                // 투데이 최근 다이브 카드: 배지 = 로그북 배지 글리프 색, 수심 값 = 옆 시간 값과 같은 text.secondary
                eq(DatumStatusInk.recentCardBadge(mode, datum: true), DatumStatusInk.logbookModeBadgeGlyph(mode, datum: true), "최근 카드 모드 배지 \(mode)")
                eq(DatumStatusInk.recentCardDepthValue(mode, datum: true), Datum.Color.textSecondary, "최근 카드 수심 값 \(mode)")
                XCTAssertEqual(rgba(DatumStatusInk.generateReportBorder(mode, datum: true), look).a, 0, accuracy: 0.001,
                               "'AI 리포트 생성' 테두리가 남았다 \(mode)")
            }
            // 테두리는 그리지 않는다(투명)
            XCTAssertEqual(rgba(DatumStatusInk.promoBannerBorder(datum: true), look).a, 0, accuracy: 0.001)
            for status in Self.statuses {
                XCTAssertEqual(rgba(DatumStatusInk.subscriptionHeaderBorder(status, datum: true), look).a, 0, accuracy: 0.001)
            }
            for (hide, score) in [(false, 95), (false, 40), (true, 0)] {
                XCTAssertEqual(rgba(DatumStatusInk.aiCardBorder(hideScore: hide, score: score, datum: true), look).a, 0, accuracy: 0.001,
                               "AI 카드 테두리가 남았다 hide=\(hide) score=\(score)")
            }
        }
    }

    /// 끈 쪽 = 변경 전 호출부의 값. 기대값은 변경 전 소스의 리터럴(초록 #42D384/#187A4B, 빨강 #FF5156/#B21E27 …)이다.
    ///   2.2 on/final: 색·배경 플래그가 Release·DEBUG 기본 ON이라 이 테스트는 기본 실행에서 건너뛰어졌다(XCTSkipIf) — 끈 쪽 토큰
    ///   (DiveColors.depth 등)이 그 플래그를 다시 읽기 때문이다. 이제 그 플래그만 강제로 끄고 돈다(건너뛰기 없음).
    func testS3_legacyBranchValuesAreThePreChangeLiterals() throws {
        UIRenewal.datumTestOverride[.surfaces] = false
        defer { UIRenewal.datumTestOverride[.surfaces] = nil }
        let emerald = (hex(0x187A4B), hex(0x42D384)), rose = (hex(0xB21E27), hex(0xFF5156)), amber = (hex(0x8A5B00), hex(0xFFB224))
        func check(_ color: Color, _ want: (RGBA, RGBA), alpha: CGFloat = 1, _ what: String) {
            let l = rgba(color, .light), d = rgba(color, .dark)
            let wl = RGBA(r: want.0.r, g: want.0.g, b: want.0.b, a: alpha), wd = RGBA(r: want.1.r, g: want.1.g, b: want.1.b, a: alpha)
            XCTAssertTrue(l.near(wl), "\(what) 라이트 \(l) ≠ \(wl)")
            XCTAssertTrue(d.near(wd), "\(what) 다크 \(d) ≠ \(wd)")
        }
        check(DatumStatusInk.proBadgeGlyph(datum: false), emerald, "Pro 글리프")
        check(DatumStatusInk.proBadgeFill(datum: false), emerald, alpha: 0.14, "Pro 바탕")
        check(DatumStatusInk.subscriptionRowIcon(.inTrial(daysRemaining: 1), datum: false), emerald, "구독 행 체험")
        check(DatumStatusInk.subscriptionRowIcon(.active, datum: false), emerald, "구독 행 구독 중")
        check(DatumStatusInk.subscriptionRowIcon(.expired, datum: false), rose, "구독 행 만료")
        check(DatumStatusInk.subscriptionRowIcon(.notSubscribed, datum: false), amber, "구독 행 미구독")
        check(DatumStatusInk.subscriptionRowIcon(.loading, datum: false), amber, "구독 행 로딩")
        check(DatumStatusInk.promoBannerGlyph(datum: false), emerald, "프로모 선물 상자")
        check(DatumStatusInk.promoBannerFill(datum: false), emerald, alpha: 0.12, "프로모 바탕")
        check(DatumStatusInk.promoBannerBorder(datum: false), emerald, alpha: 0.3, "프로모 테두리")
        check(DatumStatusInk.trialProgress(datum: false), emerald, "체험 진행")
        check(DatumStatusInk.subscriptionHeaderTint(.inTrial(daysRemaining: 1), datum: false), emerald, "헤더 체험")
        check(DatumStatusInk.subscriptionHeaderTint(.active, datum: false), (hex(0x16C7D9), hex(0x16C7D9)), "헤더 구독 중(DiveColors.depth)")
        check(DatumStatusInk.subscriptionHeaderTint(.expired, datum: false), rose, "헤더 만료")
        check(DatumStatusInk.subscriptionHeaderTint(.loading, datum: false), (hex(0x5B6B7A), hex(0x7E8B97)), "헤더 로딩")
        check(DatumStatusInk.subscriptionHeaderTint(.notSubscribed, datum: false), (hex(0x5B6B7A), hex(0x7E8B97)), "헤더 미구독")
        check(DatumStatusInk.subscriptionHeaderBorder(.inTrial(daysRemaining: 1), datum: false), emerald, alpha: 0.25, "헤더 테두리 체험")
        check(DatumStatusInk.subscriptionHeaderBorder(.expired, datum: false), rose, alpha: 0.25, "헤더 테두리 만료")
        check(DatumStatusInk.modeChipFill(.scuba, datum: false), (hex(0x2563EB), hex(0x2563EB)), "모드 알약 스쿠버")
        check(DatumStatusInk.modeChipFill(.freedive, datum: false), (hex(0xB45309), hex(0xB45309)), "모드 알약 프리다이빙")
        check(DatumStatusInk.modeChipForeground(datum: false), (hex(0xFFFFFF), hex(0xFFFFFF)), "모드 알약 글자")
        check(DatumStatusInk.aiCardBorder(hideScore: false, score: 95, datum: false), emerald, alpha: 0.3, "AI 테두리 95점")
        check(DatumStatusInk.aiCardBorder(hideScore: false, score: 30, datum: false), rose, alpha: 0.3, "AI 테두리 30점")
        XCTAssertTrue(rgba(DatumStatusInk.aiCardBorder(hideScore: true, score: 0, datum: false), .dark)
            .near(rgba(DiveColors.iphoneCardBorder, .dark)), "합성 리포트 테두리")
        check(DatumStatusInk.logbookMaxDepthValue(datum: false), (hex(0x0B7C8A), hex(0x16C7D9)), "로그북 최대 수심(statCyan)")
        // 모드 색(DiveMode.primaryColor 끈 쪽) — 스쿠버 라이트는 소스 리터럴(0.145, 0.388, 0.918), 다크 #3B82F6. 프리다이빙 #D46F11 / #FF8C2B.
        let scuba = (RGBA(r: 0.145, g: 0.388, b: 0.918, a: 1), hex(0x3B82F6)), freedive = (hex(0xD46F11), hex(0xFF8C2B))
        check(DatumStatusInk.logbookModeBadgeFill(.scuba, datum: false), scuba, alpha: 0.14, "로그북 모드 배지 바탕 스쿠버")
        check(DatumStatusInk.logbookModeBadgeFill(.freedive, datum: false), freedive, alpha: 0.14, "로그북 모드 배지 바탕 프리다이빙")
        check(DatumStatusInk.logbookModeBadgeGlyph(.scuba, datum: false), scuba, "로그북 모드 배지 글리프 스쿠버")
        check(DatumStatusInk.logbookModeBadgeGlyph(.freedive, datum: false), freedive, "로그북 모드 배지 글리프 프리다이빙")
        check(DatumStatusInk.detailMetaGlyph(.scuba, datum: false), scuba, "상세 장소·날짜 글리프 스쿠버")
        check(DatumStatusInk.detailMetaGlyph(.freedive, datum: false), freedive, "상세 장소·날짜 글리프 프리다이빙")
        check(DatumStatusInk.generateReportBorder(.scuba, datum: false), scuba, alpha: 0.3, "'AI 리포트 생성' 테두리 스쿠버")
        check(DatumStatusInk.generateReportBorder(.freedive, datum: false), freedive, alpha: 0.3, "'AI 리포트 생성' 테두리 프리다이빙")
        check(DatumStatusInk.recentCardBadge(.scuba, datum: false), scuba, "최근 카드 모드 배지 스쿠버")
        check(DatumStatusInk.recentCardBadge(.freedive, datum: false), freedive, "최근 카드 모드 배지 프리다이빙")
        check(DatumStatusInk.recentCardDepthValue(.scuba, datum: false), scuba, "최근 카드 수심 값 스쿠버")
        check(DatumStatusInk.recentCardDepthValue(.freedive, datum: false), freedive, "최근 카드 수심 값 프리다이빙")
    }

    /// 호출부가 순수 함수를 전역 플래그와 함께 부른다 — 한 곳이라도 옛 토큰을 직접 칠하면 Datum에서 초록이 돌아온다.
    func testS4_callSitesPassTheFlagToTheDecision() throws {
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 호출부가 넘기는 플래그 UIRenewal.phase8Datum → 색·배경 플래그 UIRenewal.datumSurfaces.
        let flag = "datum: UIRenewal.datumSurfaces"
        let me = compact(try source("DiveComputer/MeView.swift"))
        XCTAssertEqual(occurrences("DatumStatusInk.proBadgeGlyph(\(flag))", in: me), 1)
        XCTAssertEqual(occurrences("DatumStatusInk.proBadgeFill(\(flag))", in: me), 1)
        XCTAssertEqual(occurrences("DatumStatusInk.subscriptionRowIcon(subscriptionManager.status, \(flag))", in: me), 1)
        XCTAssertFalse(me.contains("statEmerald"), "마이에 초록(statEmerald)이 남았다 — Pro 배지·구독 행은 DatumStatusInk를 거친다")

        let sub = compact(try source("DiveComputer/SubscriptionView.swift"))
        for call in ["DatumStatusInk.promoBannerGlyph(\(flag))", "DatumStatusInk.promoBannerFill(\(flag))",
                     "DatumStatusInk.promoBannerBorder(\(flag))",
                     "DatumStatusInk.subscriptionHeaderTint(subscriptionManager.status, \(flag))",
                     "DatumStatusInk.subscriptionHeaderBorder(subscriptionManager.status, \(flag))"] {
            XCTAssertEqual(occurrences(call, in: sub), 1, call)
        }
        XCTAssertEqual(occurrences("DatumStatusInk.trialProgress(\(flag))", in: sub), 2, "체험 진행 바와 남은 일수")
        XCTAssertFalse(sub.contains("statEmerald"), "구독 화면에 초록(statEmerald)이 남았다")
        XCTAssertFalse(sub.contains("statusGradientColors"), "옛 상태색 표가 돌아왔다 — 표는 DatumStatusInk 한 곳")

        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertEqual(occurrences("DatumStatusInk.modeChipForeground(\(flag))", in: detail), 1)
        XCTAssertEqual(occurrences("DatumStatusInk.modeChipFill(mode, \(flag))", in: detail), 1)
        XCTAssertFalse(detail.contains(".background(DetailFillTokens.modeBadge(mode))"), "모드 알약이 채움 토큰을 직접 칠한다")
        XCTAssertEqual(occurrences("DatumStatusInk.aiCardBorder(hideScore: hideScore, score: report.diveScore, \(flag))", in: detail), 1)
        XCTAssertFalse(detail.contains("DiveColors.scoreColor(for: report.diveScore).opacity(0.3)"), "AI 카드가 점수색 테두리를 직접 칠한다")
        XCTAssertEqual(occurrences("Image(systemName: \"mappin.circle.fill\") .foregroundColor(DatumStatusInk.detailMetaGlyph(mode, \(flag)))", in: detail), 1)
        XCTAssertEqual(occurrences("Image(systemName: \"calendar\") .foregroundColor(DatumStatusInk.detailMetaGlyph(mode, \(flag)))", in: detail), 1)
        XCTAssertEqual(occurrences(".stroke(DatumStatusInk.generateReportBorder(mode, \(flag)), lineWidth: 1)", in: detail), 1)
        XCTAssertFalse(detail.contains(".stroke(modeColor.opacity(0.3), lineWidth: 1)"), "'AI 리포트 생성'이 모드 색 테두리를 직접 칠한다")

        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        let badge = try slice(list, from: "private var modeBadge: some View {", to: "private var infoColumn: some View {")
        XCTAssertEqual(occurrences(".fill(DatumStatusInk.logbookModeBadgeFill(mode, \(flag)))", in: badge), 1, "로그북 모드 배지 바탕")
        XCTAssertEqual(occurrences(".foregroundColor(DatumStatusInk.logbookModeBadgeGlyph(mode, \(flag)))", in: badge), 1, "로그북 모드 배지 글리프")
        XCTAssertFalse(badge.contains("modeColor"), "로그북 모드 배지가 모드 색을 직접 칠한다: \(badge)")

        // 투데이 '최근 다이빙' 카드(FigmaRecentDiveCard — 레거시 홈과 공용): 배지와 수심 값이 같은 판단을 거친다.
        let home = compact(try source("DiveComputer/ImprovedHomeView.swift"))
        let recent = try slice(home, from: "struct FigmaRecentDiveCard: View {", to: "#Preview {")
        XCTAssertEqual(occurrences("IconBadge(icon: mode.icon, color: DatumStatusInk.recentCardBadge(mode, \(flag)), size: HomeLayout.badgeLarge)", in: recent), 1)
        XCTAssertEqual(occurrences(".foregroundColor(DatumStatusInk.recentCardDepthValue(mode, \(flag)))", in: recent), 1)
        XCTAssertFalse(recent.contains("modeColor"), "최근 다이브 카드가 모드 색을 직접 칠한다")
        let summary = try slice(list, from: "var statsSummary: some View {", to: "func summaryListRow(")
        XCTAssertEqual(occurrences("DatumStatusInk.logbookMaxDepthValue(\(flag))", in: summary), 2, "요약 세 칸·접근성 목록 두 배치")
        XCTAssertFalse(summary.contains("statCyan"), "로그북 요약에 장식 액센트(statCyan)가 남았다")
    }

    /// 새 중립 칩(Pro 배지 · 모드 알약 = text.secondary on fill.track)이 카드 위에서, 시트 안팎(두 레벨) 모두 본문 4.5:1.
    ///   프로모 배너의 액센트 글리프는 그래픽 3:1(카드 위). 투데이 최근 다이브 카드의 모드 배지 글리프(IconBadge — 같은 색 8 %
    ///   바탕)는 그래픽 3:1, 수심 값은 본문 4.5:1(카드 위).
    ///   글자·글리프도 제 바탕 위에 합성한 뒤 잰다 — contrast()는 알파를 보지 않아서, 반투명 글리프(예: tertiary 35 %)가
    ///   불투명 값으로 재어져 통과했다(뮤턴트 Q10, 2026-09-28). 지금 토큰은 모두 불투명이라 값은 그대로다.
    func testS5_neutralChipsAndPromoGlyphMeetContrastOnCardsAtBothLevels() {
        var failures: [String] = []
        for look in Look.allCases {
            for (ln, level) in Self.levels {
                let card = rgba(Datum.Color.bgCard, look, level: level)
                let chip = over(rgba(DatumStatusInk.proBadgeFill(datum: true), look, level: level), card)
                let text = over(rgba(DatumStatusInk.proBadgeGlyph(datum: true), look, level: level), chip)
                let chipRatio = contrast(text, chip)
                if chipRatio < 4.5 { failures.append(String(format: "칩 [%@ %@] %.2f:1", "\(look)", ln, Double(chipRatio))) }
                let promoFill = over(rgba(DatumStatusInk.promoBannerFill(datum: true), look, level: level), card)
                let glyph = contrast(over(rgba(DatumStatusInk.promoBannerGlyph(datum: true), look, level: level), promoFill), promoFill)
                if glyph < 3 { failures.append(String(format: "프로모 글리프 [%@ %@] %.2f:1", "\(look)", ln, Double(glyph))) }
                // 로그북 행은 카드가 아니라 페이지 바탕 위에 선다 — 모드 배지 글리프(그래픽 3:1)를 바탕 위 칩에서 잰다.
                let page = rgba(Datum.Color.bgBase, look, level: level)
                let badgeFill = over(rgba(DatumStatusInk.logbookModeBadgeFill(.scuba, datum: true), look, level: level), page)
                let badgeGlyph = over(rgba(DatumStatusInk.logbookModeBadgeGlyph(.scuba, datum: true), look, level: level), badgeFill)
                let badgeRatio = contrast(badgeGlyph, badgeFill)
                if badgeRatio < 3 { failures.append(String(format: "로그북 모드 배지 [%@ %@] %.2f:1", "\(look)", ln, Double(badgeRatio))) }
                // 투데이 최근 다이브 카드(premiumCard = bg.card 위): IconBadge는 글리프 색의 8 %를 바탕으로 깐다.
                for mode in [DiveMode.scuba, .freedive] {
                    let ink = rgba(DatumStatusInk.recentCardBadge(mode, datum: true), look, level: level)
                    let recentFill = over(RGBA(r: ink.r, g: ink.g, b: ink.b, a: ink.a * 0.08), card)
                    let recentRatio = contrast(over(ink, recentFill), recentFill)
                    if recentRatio < 3 { failures.append(String(format: "최근 카드 모드 배지 %@ [%@ %@] %.2f:1", "\(mode)", "\(look)", ln, Double(recentRatio))) }
                    let depth = over(rgba(DatumStatusInk.recentCardDepthValue(mode, datum: true), look, level: level), card)
                    let depthRatio = contrast(depth, card)
                    if depthRatio < 4.5 { failures.append(String(format: "최근 카드 수심 값 %@ [%@ %@] %.2f:1", "\(mode)", "\(look)", ln, Double(depthRatio))) }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "Datum 정리분의 칩·글리프 대비 미달: \(failures)")
    }

    /// 구독 상태는 안전 판정이 아니다 — 행·헤더의 어떤 상태도 Datum 상태색(clear · caution · critical)을 쓰지 않고,
    ///   두 자리는 한 역할 표를 쓴다(같은 역할 = 같은 판단: 로딩과 미구독이 한쪽에서만 경고색이던 첫 정리판의 불일치).
    func testS6_subscriptionInkNeverUsesStateColoursAndRowAndHeaderShareOneRoleTable() {
        XCTAssertEqual(DatumStatusInk.subscriptionRole(.loading), .quiet)
        XCTAssertEqual(DatumStatusInk.subscriptionRole(.notSubscribed), .quiet)
        XCTAssertEqual(DatumStatusInk.subscriptionRole(.inTrial(daysRemaining: 5)), .entitled)
        XCTAssertEqual(DatumStatusInk.subscriptionRole(.active), .entitled)
        XCTAssertEqual(DatumStatusInk.subscriptionRole(.expired), .actionNeeded)
        var failures: [String] = []
        for look in Look.allCases {
            let states = [("clear", rgba(Datum.Color.stateClear, look)), ("caution", rgba(Datum.Color.stateCaution, look)),
                          ("critical", rgba(Datum.Color.stateCritical, look))]
            for status in Self.statuses {
                for (where_, color) in [("행", DatumStatusInk.subscriptionRowIcon(status, datum: true)),
                                        ("헤더", DatumStatusInk.subscriptionHeaderTint(status, datum: true))] {
                    let c = rgba(color, look)
                    for (name, st) in states where c.near(st, tol: 6 / 255) {
                        failures.append("\(where_) \(status) [\(look)] = state.\(name)")
                    }
                }
            }
            // 같은 역할이면 같은 색 — 행에서도 헤더에서도.
            for (a, b) in [(SubscriptionStatus.loading, SubscriptionStatus.notSubscribed),
                           (.inTrial(daysRemaining: 1), .active)] {
                XCTAssertTrue(rgba(DatumStatusInk.subscriptionRowIcon(a, datum: true), look)
                    .near(rgba(DatumStatusInk.subscriptionRowIcon(b, datum: true), look)), "행: \(a) ≠ \(b) [\(look)]")
                XCTAssertTrue(rgba(DatumStatusInk.subscriptionHeaderTint(a, datum: true), look)
                    .near(rgba(DatumStatusInk.subscriptionHeaderTint(b, datum: true), look)), "헤더: \(a) ≠ \(b) [\(look)]")
            }
        }
        XCTAssertTrue(failures.isEmpty, "구독 상태가 안전 의미색을 쓴다: \(failures)")
    }

    // MARK: - M DiveMode.primaryColor

    func testM1_scubaModeColourIsTheAccentUnderDatumAndFreediveIsUnchanged() throws {
        for look in [Look.light, .dark, .lightHC, .darkHC] {
            XCTAssertTrue(rgba(DiveMode.scuba.primaryColor(datum: true), look).near(rgba(Datum.Color.accent, look)),
                          "Datum 스쿠버 모드 색이 액센트가 아니다 [\(look)] — 두 번째 파랑이 남았다")
            XCTAssertTrue(rgba(DiveMode.freedive.primaryColor(datum: true), look).near(rgba(DiveMode.freedive.primaryColor(datum: false), look)),
                          "프리다이빙 주황이 바뀌었다 [\(look)]")
        }
        XCTAssertTrue(rgba(DiveMode.scuba.primaryColor(datum: false), .dark).near(hex(0x3B82F6)))
        // 소스 리터럴 그대로(0.145, 0.388, 0.918) — 주석의 '#2563EB'는 반올림한 이름이고 파랑 성분은 234/255다.
        XCTAssertTrue(rgba(DiveMode.scuba.primaryColor(datum: false), .light).near(RGBA(r: 0.145, g: 0.388, b: 0.918, a: 1)))
        XCTAssertTrue(rgba(DiveMode.freedive.primaryColor(datum: false), .dark).near(hex(0xFF8C2B)))
        XCTAssertTrue(rgba(DiveMode.freedive.primaryColor(datum: false), .light).near(hex(0xD46F11)))
        // 2.2 on/final: 종전에는 기본 실행(플래그 OFF)에서만 확인하고 켜져 있으면 건너뛰었다 — 이제 색·배경 플래그만 끄고 확인하고,
        //   출시 구성(켜짐)의 기본 인자는 Datum 액센트다.
        withDatumScreen(.surfaces, on: false) {
            XCTAssertTrue(rgba(DiveMode.scuba.primaryColor, .dark).near(hex(0x3B82F6)), "플래그 OFF인데 스쿠버 모드 색이 바뀌었다")
        }
        withDatumScreen(.surfaces, on: true) {
            XCTAssertTrue(rgba(DiveMode.scuba.primaryColor, .dark).near(rgba(Datum.Color.accent, .dark)), "플래그 ON인데 스쿠버 모드 색이 액센트가 아니다")
        }
    }
}
