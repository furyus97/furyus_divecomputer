//
//  Audit21G5iospaywallauthTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) G5 — 페이월 · 구독 관리 · 로그인 화면.
//
//   78  구독 관리: 자동 갱신 여부를 읽지 않아, 갱신될 사람에게 앰버 "7일 이내 만료", 해지한 사람에게 "갱신 예정"
//   79  페이월 '다시 시도'가 재로딩 직후 결제 시트를 열고, 체험 자격이 첫 실패로 false에 굳음
//   81  로그인 화면에 스크롤이 없어 iPhone SE·긴 언어·큰 글자에서 잘림 + 약관 링크가 화면 밖
//   82  요금제 카드의 체험 조건 줄 잘림(lineLimit 2) · '최고 가성비' 배지 두 줄 꺾임
//   83  만료↔구독 전환마다 메인 UI가 새로 만들어져 탭·내비게이션·열린 시트 소실
//   84  구매 화면에 이용약관(EULA) 링크 없음(App Store 3.1.2)
//   85  프로모가 UTC 자정에 끝나 미주는 12월 31일 오후에 잠김
//   86  로그인 실패가 "…AuthorizationError error 1000."으로만 표시
//   87  체험 진행이 'Day 0 of 7'에서 시작
//   88  페이월 수심 설명이 14개 언어에 "0.1 m … 40 m"를 글자로 박음
//   89  플랜명 대체값·검증 실패 문구가 하드코딩 영어
//   109 로그인 이름이 'Smith John' 순서 · "Apple Account" 대체값 미지역화(값은 여기서, 사용처는 SettingsView)
//

import XCTest
import UIKit
import AuthenticationServices
@testable import DiveComputer

final class Audit21G5iospaywallauthTests: XCTestCase {

    // MARK: - 헬퍼 (테스트 메서드는 인자를 받지 않는다 — #filePath는 여기에만 둔다)

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func fileExists(_ relativePath: String, file: StaticString = #filePath) -> Bool {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(relativePath).path)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다 — 줄바꿈/들여쓰기 변경에 흔들리지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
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

    /// Localizable.strings의 한 줄 값(따옴표 이스케이프가 없는 키 전용).
    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let prefix = "\"\(key)\" = \""
        let lines = strings.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        XCTAssertEqual(lines.count, 1, "\(locale): \(key)가 정확히 한 번 있어야 한다")
        let line = try XCTUnwrap(lines.first, "\(locale): \(key) 없음")
        return String(line.dropFirst(prefix.count).dropLast(2))
    }

    private var fixedNow: Date { Date(timeIntervalSince1970: 1_800_000_000) }
    private let day: TimeInterval = 86_400

    // MARK: - 78. 갱신/만료 표시는 자동 갱신 여부를 따른다

    private typealias Renewal = SubscriptionRenewalPresentation

    func testRenewalRowTable() {
        let in3d = fixedNow.addingTimeInterval(3 * day)
        let in20d = fixedNow.addingTimeInterval(20 * day)
        let past = fixedNow.addingTimeInterval(-day)

        func d(_ plan: ActivePlan, _ status: SubscriptionStatus, intro: Bool = false,
               renew: Bool?, _ exp: Date?) -> Renewal.Decision {
            Renewal.decide(plan: plan, status: status, isIntroductoryOffer: intro,
                           willAutoRenew: renew, expiration: exp, now: fixedNow)
        }

        // (a) 자동 갱신이 켜진 월·연 구독자의 마지막 주 — 곧 결제될 사람에게 '만료 임박'이라고 말하지 않는다.
        for plan in [ActivePlan.monthly, .annual] {
            XCTAssertEqual(d(plan, .active, renew: true, in3d), .init(label: .nextRenewal, warnsExpiringSoon: false))
        }
        // (b) 자동 갱신을 끈 사람 — '다음 갱신'이 아니라 '만료', 마지막 7일에만 경고.
        XCTAssertEqual(d(.monthly, .active, renew: false, in3d), .init(label: .expires, warnsExpiringSoon: true))
        XCTAssertEqual(d(.annual, .active, renew: false, in20d), .init(label: .expires, warnsExpiringSoon: false))
        XCTAssertEqual(d(.annual, .active, renew: false, past), .init(label: .expires, warnsExpiringSoon: false),
                       "이미 지난 만료는 '7일 이내'가 아니다")
        // 모름(nil) — 종전 라벨, 경고색 없음(확인되지 않은 만료를 경고색으로 말하지 않는다).
        XCTAssertEqual(d(.monthly, .active, renew: nil, in3d), .init(label: .nextRenewal, warnsExpiringSoon: false))
        // (c) 체험 종료일은 어떤 경우에도 앰버가 아니다 — status가 .inTrial이든, 프로모가 .active로 강제했든.
        for renew in [true, false, nil] as [Bool?] {
            XCTAssertEqual(d(.annual, .inTrial(daysRemaining: 3), renew: renew, in3d),
                           .init(label: .trialEnds, warnsExpiringSoon: false))
            XCTAssertEqual(d(.annual, .active, intro: true, renew: renew, in3d),
                           .init(label: .trialEnds, warnsExpiringSoon: false),
                           "프로모 중엔 status가 .active로 강제된다 — 소개 오퍼 트랜잭션이면 체험이다")
        }
        // 1일권(비갱신)과 만료 상태는 종전 그대로.
        XCTAssertEqual(d(.dayPass, .active, renew: nil, in3d), .init(label: .expires, warnsExpiringSoon: false))
        XCTAssertEqual(d(.none, .expired, renew: nil, past), .init(label: .expiredOn, warnsExpiringSoon: false))
        XCTAssertEqual(d(.none, .notSubscribed, renew: nil, nil), .init(label: .expires, warnsExpiringSoon: false))
    }

    /// 모든 조합에서: 경고(=앰버)는 '자동 갱신 꺼짐이 확인된 연·월 유료 구독의 마지막 7일'에서만 켜지고,
    /// '다음 갱신' 라벨은 자동 갱신이 꺼졌다고 확인된 구독에는 절대 붙지 않는다.
    func testRenewalWarningIsBehindAConfirmedStateInEveryCombination() {
        let plans: [ActivePlan] = [.none, .annual, .monthly, .dayPass]
        let statuses: [SubscriptionStatus] = [.loading, .notSubscribed, .inTrial(daysRemaining: 1),
                                              .inTrial(daysRemaining: 7), .active, .expired]
        let expirations: [Date?] = [nil, fixedNow.addingTimeInterval(-60), fixedNow.addingTimeInterval(60),
                                    fixedNow.addingTimeInterval(6.9 * day), fixedNow.addingTimeInterval(7 * day),
                                    fixedNow.addingTimeInterval(30 * day)]
        var checked = 0
        for plan in plans {
            for status in statuses {
                for intro in [false, true] {
                    for renew in [true, false, nil] as [Bool?] {
                        for exp in expirations {
                            let r = Renewal.decide(plan: plan, status: status, isIntroductoryOffer: intro,
                                                   willAutoRenew: renew, expiration: exp, now: fixedNow)
                            let left = exp.map { $0.timeIntervalSince(fixedNow) } ?? 0
                            let expected = (plan == .annual || plan == .monthly)
                                && status == .active && !intro && renew == false
                                && left > 0 && left < Renewal.expiringSoonWindow
                            XCTAssertEqual(r.warnsExpiringSoon, expected,
                                           "\(plan) \(status) intro=\(intro) renew=\(String(describing: renew)) left=\(left)")
                            if renew == false && plan != .dayPass {
                                XCTAssertNotEqual(r.label, .nextRenewal, "해지한 구독에 '다음 갱신'")
                            }
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 4 * 6 * 2 * 3 * 6)
    }

    func testSubscriptionViewReadsTheRenewalStateAndUsesOneDecision() throws {
        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        XCTAssertTrue(view.contains(".task(id: subscriptionManager.activeSubscription?.id) { await reloadWillAutoRenew() }"),
                      "자동 갱신 여부를 트랜잭션이 바뀔 때 다시 읽지 않는다")
        XCTAssertTrue(view.contains("guard case .verified(let renewal) = status.renewalInfo else { return nil } return renewal.willAutoRenew"),
                      "RenewalInfo.willAutoRenew를 (검증된 값으로) 읽지 않는다")
        XCTAssertTrue(view.contains("await subscriptionManager.openManageSubscriptions() await reloadWillAutoRenew()"),
                      "관리 시트에서 돌아온 뒤 자동 갱신 여부를 다시 읽지 않는다 — 트랜잭션 id가 같아 task(id:)가 돌지 않는다")
        XCTAssertFalse(view.contains("isExpiringSoon"), "만료일 거리만 보는 옛 판정이 남아 있다")
        XCTAssertTrue(view.contains("valueColor: renewalDecision.warnsExpiringSoon ? DiveColors.statAmber : DiveColors.iphoneLabelPrimary"))
        XCTAssertTrue(view.contains("if renewalDecision.warnsExpiringSoon { HStack"), "경고 줄과 앰버가 한 판정을 공유하지 않는다")
        XCTAssertTrue(view.contains("if willAutoRenew == false { return \"subscription.status_autorenew_off_desc\".localizedFormat(formattedDate(expDate)) } return \"subscription.status_active_desc\".localizedFormat(formattedDate(expDate))"),
                      "자동 갱신을 끈 사람의 헤더가 여전히 '%@에 갱신'이다")
    }

    func testAutoRenewOffHeaderExistsInEveryLocale() throws {
        for loc in Self.locales {
            let v = try value("subscription.status_autorenew_off_desc", loc)
            XCTAssertEqual(occurrences("%@", in: v), 1, "\(loc): 날짜 자리가 정확히 하나여야 한다 — '\(v)'")
            XCTAssertNotEqual(v, try value("subscription.status_active_desc", loc), "\(loc): '갱신' 문구와 같다")
        }
    }

    // MARK: - 79. '다시 시도'는 다시 불러오기만 한다 · 체험 자격은 상품을 따라간다

    func testCTAPurchasesOnlyWhenProductsWereLoadedBeforeTheTap() {
        XCTAssertEqual(PaywallCTAPolicy.action(productsLoadedBeforeTap: false), .reloadProducts)
        XCTAssertEqual(PaywallCTAPolicy.action(productsLoadedBeforeTap: true), .purchase)
    }

    func testCTAAndRetryAlertShareThePolicyAndEligibilityFollowsProducts() throws {
        let src = compact(try source("DiveComputer/PaywallView.swift"))
        XCTAssertTrue(src.contains("Button { Task { await performPrimaryAction() } } label: {"),
                      "CTA가 규칙을 거치지 않는다")
        XCTAssertTrue(src.contains("Button(\"paywall.try_again\".localized) { Task { await performPrimaryAction() } }"),
                      "실패 얼럿의 '다시 시도'가 규칙을 거치지 않는다")
        XCTAssertFalse(src.contains("await subscriptionManager.loadProducts() } await startPurchase()"),
                       "재로딩 직후 구매로 이어지는 옛 CTA가 남아 있다")
        XCTAssertFalse(src.contains("await subscriptionManager.loadProducts() await startPurchase()"),
                       "재로딩 직후 구매로 이어지는 옛 얼럿 동작이 남아 있다")

        let action = try slice(src, from: "private func performPrimaryAction() async {",
                               to: "private func refreshTrialEligibility() async {")
        XCTAssertTrue(action.contains("PaywallCTAPolicy.action(productsLoadedBeforeTap: !subscriptionManager.availableProducts.isEmpty)"))
        XCTAssertTrue(action.contains("case .reloadProducts: await subscriptionManager.loadProducts() case .purchase: await startPurchase()"),
                      "재로딩 분기가 구매까지 이어진다")

        XCTAssertTrue(src.contains(".task(id: subscriptionManager.availableProducts.count) { await refreshTrialEligibility() }"),
                      "체험 자격이 상품 변화에 따라 다시 조회되지 않는다 — 첫 로드 실패 후 false에 굳는다")
        XCTAssertEqual(occurrences("await subscriptionManager.isEligibleForIntroOffer", in: src), 1,
                       "체험 자격 조회가 refreshTrialEligibility 밖에도 있다")
        let refresh = try slice(src, from: "private func refreshTrialEligibility() async {",
                                to: "private func closeSheetIfAccessGranted() {")
        XCTAssertTrue(refresh.contains("await subscriptionManager.isEligibleForIntroOffer"))
    }

    // MARK: - 81. 로그인 화면은 스크롤된다

    func testSignInContentScrollsAndStillCentersOnTallScreens() throws {
        let src = compact(try source("DiveComputer/SignInView.swift"))
        let body = try slice(src, from: "var body: some View {", to: "private func featureRow(")
        XCTAssertTrue(body.contains("GeometryReader { geo in ScrollView(showsIndicators: false) { VStack(spacing: 0) { Spacer()"),
                      "로그인 화면이 스크롤 안에 있지 않다 — iPhone SE·긴 언어·큰 글자에서 잘린다")
        XCTAssertTrue(body.contains(".frame(minHeight: geo.size.height) } .scrollBounceBehavior(.basedOnSize) }"),
                      "최소 높이가 화면 높이가 아니다 — 큰 화면에서 Spacer가 가운데로 모으지 못한다")
        // 약관·개인정보 링크와 로그인 버튼이 스크롤 내용 안에 있다(밀려나도 스크롤로 닿는다).
        let scroll = try slice(body, from: "ScrollView(showsIndicators: false) {", to: ".frame(minHeight: geo.size.height)")
        XCTAssertTrue(scroll.contains("SignInWithAppleButton(.signIn)"))
        XCTAssertTrue(scroll.contains("Link(\"signin.privacy_policy\".localized, destination: AppConfig.URLs.privacyPolicy)"))
        XCTAssertTrue(scroll.contains("Link(\"signin.terms_of_service\".localized, destination: AppConfig.URLs.termsOfService)"))
        XCTAssertFalse(src.contains(".lineLimit("), "로그인 화면의 글자에 줄 제한이 생겼다 — 잘림의 원인이다")
    }

    // MARK: - 82. 요금제 카드: 체험 조건 줄 · 배지

    private func captionMedium() -> UIFont {
        let size = UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: .caption1,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }

    private func title3Semibold() -> UIFont {
        let size = UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: .title3,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)   // statValue + .monospacedDigit()
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f]).width
    }

    func testTierCardNoLongerTruncatesTheTrialLineOrWrapsTheBadge() throws {
        let src = compact(try source("DiveComputer/PaywallView.swift"))
        let card = try slice(src, from: "private func tierCard(_ tier: SubscriptionProduct) -> some View {",
                             to: "private func tierTitle(_ tier: SubscriptionProduct) -> String {")
        XCTAssertFalse(card.contains(".lineLimit("), "요금제 카드에 줄 제한이 남아 있다 — 체험 조건 줄이 '…'로 잘린다")
        XCTAssertTrue(card.contains("tierTitleRow(tier)"))
        XCTAssertFalse(card.contains("Spacer(minLength:"),
                       "HStack(spacing: md) 안의 Spacer가 최소폭 + 양쪽 간격을 글자 열에서 가져간다")
        XCTAssertTrue(card.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        XCTAssertTrue(card.contains(".fixedSize(horizontal: true, vertical: false) }"), "가격 열이 줄어들 수 있다")

        let row = try slice(src, from: "private func tierTitleRow(_ tier: SubscriptionProduct) -> some View {",
                            to: "private func tierSubtext(")
        XCTAssertTrue(row.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.sm) { tierTitleText(tier) bestValueBadge } VStack(alignment: .leading, spacing: DiveSpacing.xs) { bestValueBadge tierTitleText(tier) }"),
                      "배지가 들어가지 않을 때 제 줄로 내려가지 않는다")
    }

    /// 제 줄로 내려간 배지는 가장 좁은 경우(375pt 폰, 넓은 가격)에도 글자 열 안에 한 줄로 들어간다 — 14개 언어.
    func testBestValueBadgeFitsTheNarrowestColumnOnItsOwnLine() throws {
        let caption = captionMedium()
        let priceFont = title3Semibold()
        let radioFont = UIFont.systemFont(ofSize: priceFont.pointSize)
        let radio = UIImage(systemName: "largecircle.fill.circle",
                            withConfiguration: UIImage.SymbolConfiguration(font: radioFont))?.size.width ?? radioFont.pointSize
        // 스토어프론트별 연간 가격 표기 중 넓은 쪽의 대표값(가격은 ASC가 정하므로 여유를 두고 잰다).
        let price = ["$29.99", "29,99 €", "R$ 149,90", "₩44,000", "CHF 29.00", "149,90 zł"].map { width($0, priceFont) }.max()!
        // 375pt 폰: 섹션 좌우 20 + 카드 안쪽 16 + HStack(spacing 12)의 간격 두 개.
        let column = 375 - 2 * DiveSpacing.xl - 2 * DiveSpacing.lg - radio - 2 * DiveSpacing.md - price
        XCTAssertGreaterThan(column, 120, "열 계산이 비현실적이다 — 레이아웃 상수를 다시 확인할 것")
        for loc in Self.locales {
            let badge = try value("paywall.best_value", loc)
            let w = width(badge, caption) + 2 * DiveSpacing.sm
            XCTAssertLessThanOrEqual(w, column, "\(loc) '\(badge)': 배지 \(w)pt > 열 \(column)pt — 제 줄에서도 꺾인다")
        }
    }

    // MARK: - 83. 만료↔구독 전환에서 메인 UI의 정체성이 유지된다

    func testExpiredAndSubscribedShareOneContentViewInstance() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        let gate = try slice(src, from: "private var authGatedContent: some View {",
                             to: "private func reconcileDataAccess() {")
        XCTAssertEqual(occurrences("ContentView(viewModel: viewModel)", in: gate), 1,
                       "게이트에 ContentView가 둘 이상이다 — 분기가 다르면 구조적 정체성이 달라 전환 때 탭·내비게이션·시트가 사라진다")
        // v2.2 (2026-09-27, 오너 결정 §13 — 의도적 기대값 변경): 분기 조건이 권한 모델로 바뀌었다. 종전 기대값
        //   `status.hasAccess || status == .expired`는 .notSubscribed를 강제 페이월로 보냈고, 프로모가 끝나면 구매하지
        //   않은 사용자가 자기 로그북에 갇혔다. 이제 확인 중만 스플래시이고, 확인된 모든 상태가 같은 ContentView에 들어간다.
        //   만료 전용 배너·자동 페이월도 '기본 보관함'(만료 + 구매 이력 없음) 조건으로 넓어졌다(EntitlementModelTests E3).
        XCTAssertTrue(gate.contains("} else if subscriptionManager.entitlementAccess == .unresolved { splashView } else {"))
        XCTAssertFalse(gate.contains("} else if subscriptionManager.status == .expired {"), "만료 전용 분기가 되살아났다")
        XCTAssertTrue(gate.contains(".safeAreaInset(edge: .top, spacing: 0) { if subscriptionManager.entitlementAccess == .archiveBasic { archiveBanner } }"),
                      "보관함 배너가 권한으로 갈리지 않는다")
        XCTAssertTrue(gate.contains("if subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall {"),
                      "페이월 자동 표시가 기본 보관함 상태로 제한되지 않는다")
        XCTAssertTrue(gate.contains(".onChange(of: subscriptionManager.status) { _, newStatus in if newStatus.hasAccess { showExpiredPaywall = false } }"),
                      "구독이 생겨도 만료 페이월 시트가 남는다")
        // v2.2 (§13): 강제 페이월(.notSubscribed) 분기는 없다 — 계정 삭제는 설정 탭에서 닿는다(AccountDeletionReachabilityTests A2).
        XCTAssertFalse(gate.contains("PaywallView(subscriptionManager: subscriptionManager, accountDeletionViewModel: viewModel)"))

        // 시트 모드 페이월은 구매·복원 성공 시 스스로 닫힌다(종전엔 메인 UI 재생성이 대신 닫았다).
        let paywall = compact(try source("DiveComputer/PaywallView.swift"))
        XCTAssertTrue(paywall.contains("private func closeSheetIfAccessGranted() { guard let onClose, subscriptionManager.status.hasAccess else { return } onClose() }"))
        XCTAssertTrue(paywall.contains("if success { closeSheetIfAccessGranted() }"))
        XCTAssertTrue(paywall.contains("if !subscriptionManager.isPro { showRestoreErrorAlert = true } else { closeSheetIfAccessGranted() }"))
    }

    // MARK: - 84. 구매 화면의 이용약관 링크

    func testPaywallLinksTheTermsOfUseAndPrivacyPolicy() throws {
        let src = compact(try source("DiveComputer/PaywallView.swift"))
        XCTAssertTrue(src.contains("Link(\"paywall.terms_of_use_link\".localized, destination: AppConfig.URLs.termsOfService)"),
                      "구매 화면에 이용약관(EULA) 링크가 없다 — App Store 3.1.2")
        XCTAssertTrue(src.contains("Link(\"paywall.privacy_link\".localized, destination: AppConfig.URLs.privacyPolicy)"))
        let footer = try slice(src, from: "private var footerSection: some View {", to: "private var termsOfUseLink: some View {")
        XCTAssertTrue(footer.contains("termsOfUseLink"), "이용약관 링크가 푸터에 놓이지 않는다")
        XCTAssertTrue(footer.contains("privacyPolicyLink"))
        XCTAssertTrue(footer.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.xl) { termsOfUseLink"),
                      "두 링크가 한 줄에 안 들어갈 때 세로로 내려가지 않는다")
        // 구독 요약 시트는 여전히 닿는다 — 이름은 시트 제목과 같다.
        XCTAssertTrue(footer.contains("showTermsSheet = true } label: { Text(\"paywall.terms_title\".localized)"))
        XCTAssertTrue(src.contains(".sheet(isPresented: $showTermsSheet) { subscriptionTermsSheet }"))

        XCTAssertEqual(AppConfig.URLs.termsOfService.absoluteString, "https://furyus.dev/terms.html")
        XCTAssertTrue(fileExists("website/terms.html"), "링크 대상 페이지가 사이트 소스에 없다")
    }

    func testTermsOfUseLabelExistsAndDiffersFromTheSummaryButton() throws {
        for loc in Self.locales {
            let link = try value("paywall.terms_of_use_link", loc)
            XCTAssertFalse(link.isEmpty, loc)
            XCTAssertNotEqual(link, try value("paywall.terms_title", loc),
                              "\(loc): 이용약관 링크와 구독 요약 버튼이 같은 이름이다 — 어느 쪽이 약관인지 알 수 없다")
        }
    }

    // MARK: - 85. 프로모는 모든 시간대에서 현지 12월 31일 끝까지

    func testPromoRunsThroughDecember31InEveryTimeZone() {
        let end = PromoConfig.promoFreeUntil
        var calendar = Calendar(identifier: .gregorian)
        var latestMidnight = Date.distantPast
        var zones = 0
        for id in TimeZone.knownTimeZoneIdentifiers + ["Etc/GMT+12", "Etc/GMT-14", "Pacific/Honolulu", "America/Los_Angeles"] {
            guard let tz = TimeZone(identifier: id) else { continue }
            calendar.timeZone = tz
            guard let midnight = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)) else { continue }
            XCTAssertLessThanOrEqual(midnight, end, "\(id): 현지 12월 31일이 끝나기 전에 프로모가 닫힌다")
            latestMidnight = max(latestMidnight, midnight)
            zones += 1
        }
        XCTAssertGreaterThan(zones, 300)
        XCTAssertEqual(end, latestMidnight, "마지막 자정(UTC−12)보다 늦게까지 열어 둘 이유는 없다")
        XCTAssertEqual(end.timeIntervalSince1970, 1_798_804_800)
    }

    func testPromoDateHasOneDefinitionSharedWithTheWatch() throws {
        let sm = compact(try source("DiveComputer/SubscriptionManager.swift"))   // 주석(옛 값 설명)은 제외
        XCTAssertEqual(occurrences("static let promoFreeUntil = Date(timeIntervalSince1970: 1_798_804_800)", in: sm), 1)
        XCTAssertFalse(sm.contains("1_798_761_600"), "옛 UTC 자정 값이 코드에 남아 있다")
        // 워치는 같은 파일의 PromoConfig를 컴파일해 쓴다 — 별도 날짜가 없다.
        // v2.2 (2026-09-27, §14 — 의도적 기대값 변경): 워치의 프로모 판정은 `effectiveIsPro` 첫 줄의 조기 반환에서
        //   권한 정책(`WatchEntitlementPolicy.newDiveAccess`)의 입력으로 옮겼다. 값은 여전히 PromoConfig 하나다.
        let watch = try source("watch Watch App/WatchConnectivityManager.swift")
        XCTAssertTrue(watch.contains("promoActive: PromoConfig.isFreeActive,"))
        XCTAssertTrue(watch.contains("promoEnd: PromoConfig.promoFreeUntil,"))
        let policy = try source("watch Watch App/WatchEntitlement.swift")
        XCTAssertTrue(policy.contains("if promoActive { return .allowed(.promo) }"))
        XCTAssertFalse(watch.contains("timeIntervalSince1970: 1_798"), "워치에 프로모 날짜 사본이 생겼다")
        XCTAssertFalse(policy.contains("timeIntervalSince1970: 1_798"), "워치에 프로모 날짜 사본이 생겼다")
    }

    // MARK: - 86. 로그인 실패는 지역화된 안내로

    func testSignInFailuresMapToTheLocalizedMessageAndCancelShowsNothing() throws {
        XCTAssertNil(AuthManager.signInErrorMessageKey(for: ASAuthorizationError(.canceled)))
        let codes: [ASAuthorizationError.Code] = [.unknown, .invalidResponse, .notHandled, .failed, .notInteractive]
        for code in codes {
            XCTAssertEqual(AuthManager.signInErrorMessageKey(for: ASAuthorizationError(code)), "signin.error_generic",
                           "ASAuthorizationError \(code.rawValue)")
        }
        XCTAssertEqual(AuthManager.signInErrorMessageKey(for: URLError(.notConnectedToInternet)), "signin.error_generic")

        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        XCTAssertFalse(auth.contains("lastSignInError = error.localizedDescription"),
                       "시스템 오류 설명(… error 1000.)이 그대로 화면에 나간다")
        XCTAssertTrue(auth.contains("if let key = Self.signInErrorMessageKey(for: error) { lastSignInError = key.localized }"))
        for loc in Self.locales {
            XCTAssertFalse(try value("signin.error_generic", loc).isEmpty, loc)
        }
    }

    // MARK: - 87. 체험은 1일째부터 센다

    func testTrialDayNumberCountsFromOneToSeven() throws {
        XCTAssertEqual(Renewal.trialDayNumber(daysRemaining: 7), 1, "체험 직후(ceil = 7)는 첫째 날")
        XCTAssertEqual(Renewal.trialDayNumber(daysRemaining: 1), 7, "마지막 날은 7일째")
        XCTAssertEqual(Renewal.trialDayNumber(daysRemaining: 4), 4)
        XCTAssertEqual(Renewal.trialDayNumber(daysRemaining: 0), 7, "0일 남음은 7일째로 묶는다")
        XCTAssertEqual(Renewal.trialDayNumber(daysRemaining: 12), 1, "범위 밖도 1…7 안")
        XCTAssertEqual(Set((1...7).map { Renewal.trialDayNumber(daysRemaining: $0) }), Set(1...7))

        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        XCTAssertFalse(view.contains("max(0, totalDays - daysRemaining)"), "한 칸 밀린 옛 계산이 남아 있다")
        XCTAssertTrue(view.contains("let elapsed = SubscriptionRenewalPresentation.trialDayNumber(daysRemaining: daysRemaining)"))
    }

    // MARK: - 88. 페이월 수심 설명은 사용자 단위를 따른다

    func testPaywallDepthCopyFollowsTheDepthUnit() {
        let metric = PaywallDepthCopy.arguments(unit: .meters)
        XCTAssertEqual(metric.resolution, "\(UnitConversion.decimal(0.1)) m")
        XCTAssertEqual(metric.maxDepth, "40 m")
        let imperial = PaywallDepthCopy.arguments(unit: .feet)
        XCTAssertEqual(imperial.resolution, "1 ft", "워치는 피트를 정수로만 그린다 — 0.1 해상도를 광고하지 않는다")
        XCTAssertEqual(imperial.maxDepth, "131 ft")
    }

    func testDepthDescriptionTakesBothValuesInEveryLocale() throws {
        let metricLiteral = try NSRegularExpression(pattern: "[0-9]\\s*(m|м|米)(?![a-zà-ÿ])", options: [.caseInsensitive])
        for loc in Self.locales {
            let v = try value("paywall.feature.depth.desc", loc)
            XCTAssertEqual(occurrences("%@", in: v), 2, "\(loc): 해상도·한계 두 자리가 필요하다 — '\(v)'")
            XCTAssertFalse(v.contains("40"), "\(loc): 한계 깊이가 글자로 남아 있다 — '\(v)'")
            XCTAssertFalse(v.contains("0.1") || v.contains("0,1"), "\(loc): 해상도가 글자로 남아 있다 — '\(v)'")
            XCTAssertNil(metricLiteral.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)),
                         "\(loc): 미터 수치가 글자로 남아 있다 — '\(v)'")
            // 채워 넣으면 자리표시자가 남지 않는다(인자 순서: 해상도, 한계).
            let filled = String(format: v, "1 ft", "131 ft")
            XCTAssertFalse(filled.contains("%@"))
            XCTAssertTrue(filled.contains("1 ft") && filled.contains("131 ft"), "\(loc): '\(filled)'")
        }
        let src = compact(try source("DiveComputer/PaywallView.swift"))
        XCTAssertTrue(src.contains("subtitle: PaywallDepthCopy.description(unit: AppSettings.persistedDepthUnit)"),
                      "페이월이 단위 인자 없이 수심 설명을 쓴다")
        XCTAssertFalse(src.contains("subtitle: \"paywall.feature.depth.desc\".localized"))
    }

    // MARK: - 89. 구독 화면의 영어 대체값

    func testPlanNameFallbackAndVerificationMessageAreLocalized() throws {
        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        for english in ["\"DiveCore Pro Annual\"", "\"DiveCore Pro Monthly\"", "\"DiveCore Pro 1-Day\""] {
            XCTAssertFalse(view.contains(english), "하드코딩 영어 플랜명 \(english)이 남아 있다")
        }
        XCTAssertTrue(view.contains("subscriptionManager.annualProduct?.displayName ?? \"paywall.tier.annual\".localized"))
        XCTAssertTrue(view.contains("subscriptionManager.monthlyProduct?.displayName ?? \"paywall.tier.monthly\".localized"))
        XCTAssertTrue(view.contains("subscriptionManager.dailyPassProduct?.displayName ?? \"paywall.tier.daily\".localized"))

        let sm = compact(try source("DiveComputer/SubscriptionManager.swift"))
        XCTAssertFalse(sm.contains("\"Verification failed:"), "영어 기술 접두어가 구매 실패 얼럿에 나간다")
        XCTAssertTrue(sm.contains("lastError = \"paywall.verification_failed\".localized"))
        for loc in Self.locales {
            let v = try value("paywall.verification_failed", loc)
            XCTAssertFalse(v.isEmpty, loc)
            XCTAssertFalse(v.contains("%"), "\(loc): 인자를 받지 않는 문구다")
            if loc != "en" {
                XCTAssertNotEqual(v, try value("paywall.verification_failed", "en"), "\(loc): 번역되지 않았다")
            }
        }
    }

    // MARK: - 109. 로그인 이름 순서 · 대체값

    func testSignedInNameFollowsTheLocaleNameOrder() throws {
        var western = PersonNameComponents()
        western.givenName = "John"
        western.familyName = "Smith"
        XCTAssertEqual(AuthManager.formattedDisplayName(from: western, locale: Locale(identifier: "en_US")), "John Smith")
        XCTAssertEqual(AuthManager.formattedDisplayName(from: western, locale: Locale(identifier: "de_DE")), "John Smith")

        var korean = PersonNameComponents()
        korean.givenName = "철수"
        korean.familyName = "김"
        XCTAssertEqual(AuthManager.formattedDisplayName(from: korean, locale: Locale(identifier: "ko_KR")), "김철수")

        var japanese = PersonNameComponents()
        japanese.givenName = "太郎"
        japanese.familyName = "山田"
        XCTAssertEqual(AuthManager.formattedDisplayName(from: japanese, locale: Locale(identifier: "ja_JP")), "山田太郎")

        var givenOnly = PersonNameComponents()
        givenOnly.givenName = "John"
        XCTAssertEqual(AuthManager.formattedDisplayName(from: givenOnly, locale: Locale(identifier: "en_US")), "John")
        XCTAssertNil(AuthManager.formattedDisplayName(from: PersonNameComponents(), locale: Locale(identifier: "en_US")))

        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        XCTAssertFalse(auth.contains("[fullName.familyName, fullName.givenName]"), "성-이름을 공백으로 잇는 옛 조합이 남아 있다")
        XCTAssertTrue(auth.contains("if let name = Self.formattedDisplayName(from: fullName) {"))
        XCTAssertTrue(auth.contains("var signedInAccountLabel: String { displayName ?? \"cloud.signed_in_apple_account\".localized }"))
    }

    func testAppleAccountFallbackIsLocalized() throws {
        for loc in Self.locales {
            let v = try value("cloud.signed_in_apple_account", loc)
            XCTAssertTrue(v.contains("Apple"), "\(loc): '\(v)'")
        }
        XCTAssertEqual(try value("cloud.signed_in_apple_account", "ko"), "Apple 계정")
    }
}
