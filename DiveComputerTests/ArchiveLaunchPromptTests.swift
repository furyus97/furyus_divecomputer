//
//  ArchiveLaunchPromptTests.swift
//  DiveComputerTests
//
//  2.2 통합 w2 — 기본 보관함 사용자의 실행 안내와 페이월 문구의 정확성.
//
//  고정하는 것:
//   · 판정 표(ArchiveLaunchPrompt.decide) 전부: 구매 이력 없는 보관함 사용자에게 자동 페이월은 없다. 정보 알림은 프로모가 끝났고
//     이 기기가 프로모 중에 무장된 경우 한 번뿐이다. 구독 이력이 있는 만료 사용자는 종전대로 페이월(실행당 1회).
//   · 무장·저장: 프로모 중 실행이 무장하고, 알림을 띄운 뒤에는 다시 무장되지 않는다. 프로모 뒤 설치한 기기는 무장되지 않는다.
//   · 배선(RootView): onAppear가 무장·판정을 부르고, 자동 페이월 경로는 판정의 .paywall뿐이다. 안전 고지가 떠 있으면 미룬다.
//   · 계정 삭제가 상태 키를 지운다.
//   · 페이월이 무료 기능(iCloud 동기화 — EntitlementFeature.cloudSync = archiveBasic)을 유료처럼 팔지 않는다(14개 언어).
//   · 알림 문구가 14개 언어에 있고, 유료 기능 목록이 EntitlementGate와 같다.
//

import XCTest
@testable import DiveComputer

final class ArchiveLaunchPromptTests: XCTestCase {

    private typealias P = ArchiveLaunchPrompt
    static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func occurrences(_ needle: String, in hay: String) -> Int {
        hay.components(separatedBy: needle).count - 1
    }

    private func slice(_ s: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: start), "시작 표지 없음: \(start)")
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), "끝 표지 없음: \(end)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func strings(_ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(loc) 파싱 실패")
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "ArchiveLaunchPromptTests-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    // MARK: - 1. 판정 표

    func testTheDecisionTableNeverAutoShowsThePaywallToANeverPurchasedArchiveUser() {
        let accesses: [EntitlementAccess] = [.pro, .archiveBasic, .unresolved]
        let states: [P.NoticeState?] = [nil, .armed, .shown]
        var notices = 0, paywalls = 0
        for access in accesses { for had in [false, true] { for promo in [false, true] { for state in states {
            let got = P.decide(access: access, hadSubscription: had, promoActive: promo, noticeState: state)
            let expected: P.Decision
            if access != .archiveBasic { expected = .none }
            else if had { expected = .paywall }
            else if !promo && state == .armed { expected = .promoEndedNotice }
            else { expected = .none }
            XCTAssertEqual(got, expected, "access=\(access) had=\(had) promo=\(promo) state=\(String(describing: state))")
            if got == .promoEndedNotice { notices += 1 }
            if got == .paywall {
                paywalls += 1
                XCTAssertTrue(had, "구매 이력 없는 사용자에게 자동 페이월")
            }
        }}}}
        XCTAssertEqual(notices, 1, "정보 알림은 정확히 한 조합 — 보관함 · 구매 이력 없음 · 프로모 끝남 · 무장됨")
        XCTAssertEqual(paywalls, 6, "자동 페이월은 구독 이력이 있는 보관함 사용자뿐(프로모 2 × 상태 3)")
    }

    // MARK: - 2. 무장·저장

    func testArmingHappensOnlyDuringThePromoAndTheNoticeIsShownOnce() throws {
        let d = try freshDefaults()
        XCTAssertNil(P.load(d))
        P.notePromo(active: false, defaults: d)
        XCTAssertNil(P.load(d), "프로모가 끝난 뒤 설치한 기기가 무장됐다 — '무료 기간이 끝났다'는 그 사람에게 사실이 아니다")
        P.notePromo(active: true, defaults: d)
        XCTAssertEqual(P.load(d), .armed)
        P.notePromo(active: false, defaults: d)
        XCTAssertEqual(P.load(d), .armed, "프로모가 끝났다고 무장이 풀리면 알림이 영영 뜨지 않는다")
        P.save(.shown, d)
        P.notePromo(active: true, defaults: d)
        XCTAssertEqual(P.load(d), .shown, "한 번 띄운 뒤 다시 무장됐다")
        d.set("garbage", forKey: P.noticeStateKey)
        XCTAssertNil(P.load(d), "모르는 값은 '없음'으로 읽는다")
        P.save(nil, d)
        XCTAssertNil(d.object(forKey: P.noticeStateKey))
        XCTAssertEqual(P.allKeys, [P.noticeStateKey])
        XCTAssertEqual(P.noticeStateKey, "entitlement.promoEndNotice.v1")
    }

    /// 실행 순서 시나리오: 프로모 중 사용 → 프로모 종료 → 첫 실행 알림 → 다음 실행부터 아무것도 없음.
    func testTheLaunchSequenceShowsOneNoticeAndNoPaywallForAPromoUser() throws {
        let d = try freshDefaults()
        func launch(access: EntitlementAccess, had: Bool, promo: Bool) -> P.Decision {
            P.notePromo(active: promo, defaults: d)
            let decision = P.decide(access: access, hadSubscription: had, promoActive: promo, noticeState: P.load(d))
            if decision == .promoEndedNotice { P.save(.shown, d) }
            return decision
        }
        XCTAssertEqual(launch(access: .pro, had: false, promo: true), .none)
        XCTAssertEqual(launch(access: .pro, had: false, promo: true), .none)
        XCTAssertEqual(launch(access: .archiveBasic, had: false, promo: false), .promoEndedNotice)
        for _ in 0..<5 {
            XCTAssertEqual(launch(access: .archiveBasic, had: false, promo: false), .none, "매 실행 안내·페이월이 뜬다")
        }
        // 나중에 구독했다 만료되면 종전 규칙(구독 이력 있음 → 페이월).
        XCTAssertEqual(launch(access: .archiveBasic, had: true, promo: false), .paywall)

        let late = try freshDefaults()
        P.notePromo(active: false, defaults: late)
        for _ in 0..<3 {
            XCTAssertEqual(P.decide(access: .archiveBasic, hadSubscription: false, promoActive: false, noticeState: P.load(late)), .none)
        }
    }

    // MARK: - 3. 배선

    func testRootViewShowsThePaywallAutomaticallyOnlyThroughTheDecision() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        let gate = try slice(src, from: "private var authGatedContent: some View {", to: "private func reconcileDataAccess() {")
        let appear = try slice(gate, from: ".onAppear { maybeShowWatchSetupGuide()", to: ".onChange(of: showDisclaimer)")
        XCTAssertTrue(appear.contains("ArchiveLaunchPrompt.notePromo(active: PromoConfig.isFreeActive)"), "프로모 중 실행이 무장되지 않는다")
        XCTAssertTrue(appear.contains("if subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall { presentArchiveLaunchPrompt() }"))
        XCTAssertFalse(appear.contains("showExpiredPaywall = true"), "실행 때 판정을 거치지 않고 페이월을 띄운다")
        let disclaimer = try slice(gate, from: ".onChange(of: showDisclaimer) { _, isShowing in", to: ".onChange(of: subscriptionManager.status)")
        XCTAssertTrue(disclaimer.contains("if !isShowing, subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall { presentArchiveLaunchPrompt() }"),
                      "안전 고지 때문에 미룬 안내가 다시 불리지 않는다")
        XCTAssertTrue(gate.contains(".alert(\"entitlement.promo_ended.title\".localized, isPresented: $showPromoEndedNotice) {"))
        XCTAssertTrue(gate.contains("Text(\"entitlement.promo_ended.message\".localized)"))
        XCTAssertEqual(occurrences("PaywallView(", in: gate), 1, "페이월은 닫을 수 있는 시트 하나뿐")

        let present = try slice(src, from: "private func presentArchiveLaunchPrompt() {", to: "private var watchSetupFirstRunSheet")
        XCTAssertTrue(present.hasPrefix(" guard !showDisclaimer else { return } didAutoShowExpiredPaywall = true"),
                      "안전 고지 위에 올린 안내는 보이지 않은 채 '보였다'로 기록된다")
        XCTAssertTrue(present.contains("switch ArchiveLaunchPrompt.decide(access: subscriptionManager.entitlementAccess, hadSubscription: subscriptionManager.archiveUserHadSubscription, promoActive: PromoConfig.isFreeActive, noticeState: ArchiveLaunchPrompt.load()) {"))
        XCTAssertTrue(present.contains("case .paywall: showExpiredPaywall = true case .promoEndedNotice: ArchiveLaunchPrompt.save(.shown) showPromoEndedNotice = true case .none: break }"))

        // 파일 전체에서 페이월을 올리는 곳: 배너 탭 · 판정의 .paywall · 알림의 'Pro 받기' — 셋뿐.
        XCTAssertEqual(occurrences("showExpiredPaywall = true", in: src), 3)
        let banner = try slice(src, from: "private var archiveBanner: some View {", to: "private var splashView")
        XCTAssertEqual(occurrences("showExpiredPaywall = true", in: banner), 1, "배너 탭이 페이월을 열지 않는다")
    }

    func testAccountDeletionRemovesTheNoticeState() throws {
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        let iosBlock = try slice(auth, from: "for key in TripNameStore.allKeys {", to: "#endif")
        XCTAssertTrue(iosBlock.contains("for key in ArchiveLaunchPrompt.allKeys { UserDefaults.standard.removeObject(forKey: key) }"),
                      "계정 삭제가 프로모 종료 안내 상태를 지우지 않는다")
    }

    // MARK: - 4. 문구

    /// 동기화는 기본 등급이다 — 페이월 '포함된 기능'이 그것을 유료처럼 광고하지 않는다.
    func testThePaywallDoesNotSellTheFreeICloudBackupAsPaid() throws {
        XCTAssertEqual(EntitlementFeature.cloudSync.requiredEntitlement, .archiveBasic, "전제: iCloud 동기화는 무료")
        let oldTitles: [String: String] = [
            "en": "iCloud Auto Backup", "ko": "iCloud 자동 백업", "ja": "iCloud自動バックアップ", "zh-Hans": "iCloud 自动备份",
            "zh-Hant": "iCloud 自動備份", "de": "iCloud-Auto-Backup", "fr": "Sauvegarde iCloud automatique",
            "es": "Copia de seguridad automática en iCloud", "pt-BR": "Backup Automático no iCloud", "it": "Backup automatico su iCloud",
            "nl": "Automatische iCloud-back-up", "pl": "Automatyczna kopia iCloud", "ru": "Автоматическое резервное копирование в iCloud",
            "tr": "iCloud Otomatik Yedekleme",
        ]
        // 로케일별 '무료'. 제목은 무료라고 말하고, 설명은 Pro와 무관하게 포함된다고 말한다.
        let free: [String: String] = [
            "en": "Free", "ko": "무료", "ja": "無料", "zh-Hans": "免费", "zh-Hant": "免費", "de": "kostenlos", "fr": "gratuite",
            "es": "gratis", "pt-BR": "grátis", "it": "gratuito", "nl": "gratis", "pl": "bezpłatna", "ru": "бесплатно", "tr": "ücretsiz",
        ]
        for loc in Self.locales {
            let t = try strings(loc)
            let title = try XCTUnwrap(t["paywall.feature.cloud.title"]), desc = try XCTUnwrap(t["paywall.feature.cloud.desc"])
            XCTAssertNotEqual(title, oldTitles[loc], "\(loc): 옛 제목('자동 백업'을 Pro 기능처럼)이 남았다")
            XCTAssertTrue(title.contains(free[loc]!), "\(loc) '\(title)': 무료라는 사실을 말하지 않는다")
            XCTAssertTrue(desc.contains("Pro"), "\(loc) '\(desc)': Pro 없이도 포함된다는 말이 없다")
            XCTAssertTrue(title.contains("iCloud") && desc.contains("iCloud"))
        }
        let en = try strings("en")
        XCTAssertEqual(en["paywall.feature.cloud.title"], "iCloud Backup — Free for Everyone")
        XCTAssertEqual(en["paywall.feature.cloud.desc"], "Included with or without Pro: your dive logs sync to your iCloud.")
        // 페이월의 다른 행은 유료 기능이다(행 목록은 그대로 — 문구만 고쳤다).
        let paywall = compact(try source("DiveComputer/PaywallView.swift"))
        for key in ["paywall.feature.deco.title", "paywall.feature.ai.title", "paywall.feature.cloud.title", "paywall.feature.studio.title"] {
            XCTAssertEqual(occurrences("\"\(key)\".localized", in: paywall), 1, "\(key) 행")
        }
    }

    /// 알림은 14개 언어에 있고, 무료로 남는 것과 Pro가 필요한 것을 모두 말한다 — 유료 목록은 EntitlementGate의 세 기능이다.
    func testThePromoEndedNoticeNamesWhatStaysFreeAndExactlyThePaidFeatures() throws {
        // AI를 로컬 약어로 쓰는 언어 — 페이월의 AI 행(paywall.feature.ai.title)과 같은 약어.
        let localAI = ["de": "KI", "fr": "IA", "it": "IA", "es": "IA", "pt-BR": "IA", "ru": "ИИ"]
        let paid = Set(EntitlementFeature.allCases.filter { $0.requiredEntitlement == .pro })
        XCTAssertEqual(paid, [.aiReportGeneration, .studioNewProject, .watchNewDive], "유료 목록이 바뀌면 이 문구도 바꿔라")
        for loc in Self.locales {
            let t = try strings(loc)
            let title = try XCTUnwrap(t["entitlement.promo_ended.title"], "\(loc): 제목 없음")
            let msg = try XCTUnwrap(t["entitlement.promo_ended.message"], "\(loc): 본문 없음")
            XCTAssertFalse(title.isEmpty)
            let aiWord = localAI[loc] ?? "AI"
            for needle in ["iCloud", "Studio", "Apple Watch", "DiveCore Pro", aiWord] {
                XCTAssertTrue(msg.contains(needle), "\(loc) '\(msg)': '\(needle)'가 없다")
            }
            XCTAssertFalse(msg.contains("%"), "\(loc): 형식 지정자 없는 문장이다")
            if loc != "en" { XCTAssertNotEqual(msg, try strings("en")["entitlement.promo_ended.message"], "\(loc): 영어 그대로") }
        }
        XCTAssertEqual(try strings("en")["entitlement.promo_ended.title"], "The Free Period Has Ended")
    }
}
