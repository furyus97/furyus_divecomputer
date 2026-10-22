//
//  EntitlementModelTests.swift
//  DiveComputerTests
//
//  v2.2 (2026-09-27, 오너 결정 §13·§14) — 명시적 권한 모델.
//
//  §13: 프로모(2027-01-01 12:00 UTC)가 끝나도 구매하지 않은 사용자는 '기본 보관함' 권한으로 로그북·기본 로그 상세·
//  본인 데이터 내보내기를 쓴다. 유료 기능만 잠긴다. 종전 루트는 구매 이력 없는 사용자(.notSubscribed)를 dismiss 불가
//  페이월에 가뒀다. §14: 폰이 워치에 보내는 권한은 근거·만료·판정 시각을 담는다(워치 쪽 판정은 워치 테스트).
//

import XCTest
@testable import DiveComputer

final class EntitlementModelTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 — 주석이 인용한 옛 코드가 계약을 통과시키지 않게.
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
        let a = try XCTUnwrap(s.range(of: start), "시작 앵커 없음: \(start)")
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(end)")
        return String(s[a.lowerBound..<b.lowerBound])
    }

    // MARK: - E1. 권한 판정 표: 프로모 × 구매 상태

    /// 구매 상태를 SubscriptionManager가 실제로 만드는 status로 표현한다(1일권 활성 = .active, 1일권 만료 = .expired).
    private let purchaseStates: [(name: String, status: SubscriptionStatus)] = [
        ("연간 구독 중", .active),
        ("월간 구독 중", .active),
        ("무료 체험 중", .inTrial(daysRemaining: 3)),
        ("1일권 유효", .active),
        ("1일권 만료", .expired),
        ("자동갱신 만료·해지", .expired),
        ("구매한 적 없음", .notSubscribed),
        ("StoreKit 확인 중", .loading),
    ]

    private func access(promo: Bool, _ status: SubscriptionStatus) -> EntitlementAccess {
        EntitlementGate.access(promoActive: promo, isLoading: status == .loading, hasPaidAccess: status.hasAccess)
    }

    func testAccessTableAcrossPromoAndPurchaseStates() {
        for state in purchaseStates {
            XCTAssertEqual(access(promo: true, state.status), .pro,
                           "프로모 중 — \(state.name)도 전 기능(프로모는 구매와 무관)")
        }
        let ended: [String: EntitlementAccess] = [
            "연간 구독 중": .pro, "월간 구독 중": .pro, "무료 체험 중": .pro, "1일권 유효": .pro,
            "1일권 만료": .archiveBasic, "자동갱신 만료·해지": .archiveBasic,
            "구매한 적 없음": .archiveBasic, "StoreKit 확인 중": .unresolved,
        ]
        for state in purchaseStates {
            XCTAssertEqual(access(promo: false, state.status), ended[state.name],
                           "프로모 종료 — \(state.name)")
        }
    }

    func testSubscriptionManagerReadsTheSameResolver() throws {
        let sm = compact(try source("DiveComputer/SubscriptionManager.swift"))
        XCTAssertTrue(sm.contains("var entitlementAccess: EntitlementAccess { EntitlementGate.access(promoActive: PromoConfig.isFreeActive, isLoading: status == .loading, hasPaidAccess: status.hasAccess) }"),
                      "폰의 권한 판정이 단일 해석기(EntitlementGate.access)를 거치지 않는다")
        XCTAssertTrue(sm.contains("func allows(_ feature: EntitlementFeature) -> Bool { EntitlementGate.allows(feature, access: entitlementAccess) }"))
    }

    // MARK: - E2. 기본 등급은 어떤 상태에서도 잠기지 않는다

    func testBasicFeaturesAreNeverLockedAndPaidOnesLockOnlyWhenArchiveIsConfirmed() {
        let basic = EntitlementFeature.allCases.filter { $0.requiredEntitlement == .archiveBasic }
        let paid = EntitlementFeature.allCases.filter { $0.requiredEntitlement == .pro }
        for access in [EntitlementAccess.pro, .archiveBasic, .unresolved] {
            for f in basic {
                XCTAssertTrue(EntitlementGate.allows(f, access: access), "\(f) — 기본 보관함 기능이 \(access)에서 잠겼다")
            }
        }
        for f in paid {
            XCTAssertTrue(EntitlementGate.allows(f, access: .pro), "\(f)")
            XCTAssertFalse(EntitlementGate.allows(f, access: .archiveBasic), "\(f) — 유료 기능이 기본 보관함에 열렸다")
            XCTAssertTrue(EntitlementGate.allows(f, access: .unresolved),
                          "\(f) — 확인 중에는 막지 않는다(종전 동작: 로딩 중 자동 AI 분석이 결제자에게 막히지 않게)")
        }
    }

    /// 유료 목록은 **현재 게이트가 잠그던 것만** — 새로 잠근 기능이 없다는 약속. 늘리려면 오너 결정이 필요하다.
    func testPaidFeatureSetIsExactlyTheExistingGates() {
        let paid = Set(EntitlementFeature.allCases.filter { $0.requiredEntitlement == .pro })
        XCTAssertEqual(paid, [.aiReportGeneration, .studioNewProject, .watchNewDive])
        for f in [EntitlementFeature.logbook, .logDetail, .existingReports, .dataExport, .dataImport,
                  .cloudSync, .planner, .accountManagement, .noFlyStatus] {
            XCTAssertEqual(f.requiredEntitlement, .archiveBasic, "\(f) — 과거 기록·본인 데이터·안전 표시는 구독 뒤에 두지 않는다")
        }
    }

    // MARK: - E3. 루트: 구매 이력 없는 사용자도 메인 앱(로그북)에 들어간다

    func testRootGateHasNoForcedPaywallAndEveryResolvedStateReachesTheApp() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        let gate = try slice(src, from: "private var authGatedContent: some View {",
                             to: "private func reconcileDataAccess() {")
        XCTAssertTrue(gate.contains("} else if subscriptionManager.entitlementAccess == .unresolved { splashView } else {"),
                      "확인이 끝난 뒤에도 누군가는 메인 앱 밖에 남는다")
        XCTAssertEqual(occurrences("ContentView(viewModel: viewModel)", in: gate), 1)
        XCTAssertFalse(gate.contains("PaywallView(subscriptionManager: subscriptionManager, accountDeletionViewModel: viewModel)"),
                       "dismiss 불가 강제 페이월이 되살아났다 — 프로모 종료 뒤 미구매자가 자기 로그북에 갇힌다(§13)")
        XCTAssertFalse(gate.contains("status.hasAccess || subscriptionManager.status == .expired"),
                       "옛 분기 조건(.notSubscribed 제외)이 남아 있다")
        XCTAssertTrue(gate.contains(".safeAreaInset(edge: .top, spacing: 0) { if subscriptionManager.entitlementAccess == .archiveBasic { archiveBanner } }"))
        XCTAssertTrue(gate.contains("if subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall {"))
        // 닫을 수 있는 시트뿐 — onClose가 있어야 시트 모드다.
        XCTAssertTrue(gate.contains("PaywallView(subscriptionManager: subscriptionManager, onClose: { showExpiredPaywall = false })"))
        XCTAssertEqual(occurrences("PaywallView(", in: gate), 1)
    }

    func testArchiveBannerSaysTheTruthForNeverSubscribedUsers() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        let banner = try slice(src, from: "private var archiveBanner: some View {", to: "private var splashView")
        XCTAssertTrue(banner.contains("(hadSubscription ? \"paywall.expired_banner\" : \"entitlement.archive_banner\").localized"),
                      "구매한 적 없는 사람에게 'Pro가 만료되었습니다'라고 말한다")
        XCTAssertTrue(banner.contains("(hadSubscription ? \"paywall.expired_banner_cta\" : \"entitlement.archive_banner_cta\").localized"))
        let sm = compact(try source("DiveComputer/SubscriptionManager.swift"))
        XCTAssertTrue(sm.contains("var archiveUserHadSubscription: Bool { entitlementAccess == .archiveBasic && status == .expired }"))
    }

    func testForegroundSyncIncludesArchiveUsers() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(src.contains("&& viewModel.isDataAccessAuthorized(for: authManager.userIdentifier) && subscriptionManager.allows(.cloudSync) { Task { await viewModel.prepareCloudSync() } }"),
                      "포그라운드 동기화가 구매 이력 없는 보관함 사용자를 빠뜨린다")
    }

    // MARK: - E4. 유료 터치포인트는 모두 단일 게이트를 읽는다

    func testPaidTouchpointsReadTheEntitlementGate() throws {
        let expected: [(String, String, Int)] = [
            ("DiveComputer/DiveLogDetailView.swift", "!SubscriptionManager.shared.allows(.aiReportGeneration)", 1),
            ("DiveComputer/AIAnalyticsTabView.swift", "!SubscriptionManager.shared.allows(.aiReportGeneration)", 1),
            ("DiveComputer/DiveReportView.swift", "!SubscriptionManager.shared.allows(.aiReportGeneration)", 2),
            ("DiveComputer/PhotoEditor/StudioTabView.swift", "!SubscriptionManager.shared.allows(.studioNewProject)", 2),
            ("DiveComputer/iPhoneDiveViewModel.swift", "guard SubscriptionManager.shared.allows(.aiReportGeneration) else {", 2),
        ]
        for (file, needle, count) in expected {
            XCTAssertEqual(occurrences(needle, in: compact(try source(file))), count, "\(file): \(needle)")
        }
    }

    /// `.expired`만 보는 개별 비교가 게이트로 다시 쓰이면 구매 이력 없는 사용자가 유료 기능을 공짜로 쓰거나(이제 루트가
    ///   가려 주지 않는다) 반대로 잠긴다. 비교는 SubscriptionManager 안(배너 문구 구분) 한 곳뿐이다.
    func testNoTouchpointComparesTheRawExpiredStatus() throws {
        let dir = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "소스 폴더를 못 찾으면 검사가 아무것도 안 하고 통과한다")
        var offenders: [String] = []
        for url in files where url.lastPathComponent != "SubscriptionManager.swift" {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            if text.contains("status == .expired") || text.contains("status != .expired") {
                offenders.append(url.lastPathComponent)
            }
        }
        XCTAssertEqual(offenders, [], "게이트가 권한 모델 대신 status를 직접 비교한다")
    }

    /// 과거 기록 화면은 구독을 읽지 않는다 — 로그북은 전혀, 상세는 'AI 생성' 게이트와 그 페이월 시트뿐.
    func testLogbookAndDetailDoNotDependOnASubscription() throws {
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        for gate in ["SubscriptionManager", "subscriptionManager", "isPro", "hasAccess", "PaywallView"] {
            XCTAssertFalse(list.contains(gate), "로그북이 구독 상태(\(gate))를 읽는다")
        }
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertEqual(occurrences("SubscriptionManager.shared", in: detail), 2,
                       "로그 상세의 구독 참조는 AI 생성 게이트 + 그 페이월 시트 두 곳뿐이어야 한다")
        XCTAssertFalse(detail.contains("isPro"))
        XCTAssertFalse(detail.contains("hasAccess"))
    }

    // MARK: - E5. 폰 → 워치 권한 전송 값(§14)

    private let t0 = Date(timeIntervalSince1970: 1_810_000_000)   // 2027-05 — 프로모 이후

    private func wire(promo: Bool = false, pro: Bool = true, plan: ActivePlan, trial: Bool = false,
                      renews: Bool = false, sub: Date? = nil, day: Date? = nil, anchor: Date? = nil,
                      confirmed: Bool = false) -> EntitlementWire {
        SubscriptionManager.entitlementWire(promoActive: promo, isPro: pro, activePlan: plan, isTrial: trial,
                                            trialWillAutoRenew: renews,
                                            subscriptionExpiry: sub, dayPassExpiry: day, anchorExpiry: anchor,
                                            noneConfirmed: confirmed,
                                            verifiedAt: t0)
    }

    func testWatchWireCarriesTheBasisOfEachEntitlement() {
        let exp = t0.addingTimeInterval(20 * 86400)
        XCTAssertEqual(wire(promo: true, plan: .none),
                       EntitlementWire(tier: .pro, basis: .promo, expiresAt: nil, verifiedAt: t0, graceAssumed: false),
                       "구매 없는 프로모 Pro — 워치는 프로모가 끝나는 순간 이 근거를 버린다")
        XCTAssertEqual(wire(plan: .annual, sub: exp),
                       EntitlementWire(tier: .pro, basis: .autoRenewable, expiresAt: exp, verifiedAt: t0, graceAssumed: false))
        XCTAssertEqual(wire(plan: .monthly, trial: true, sub: exp).basis, .trial)
        XCTAssertEqual(wire(plan: .annual, anchor: exp),
                       EntitlementWire(tier: .pro, basis: .autoRenewable, expiresAt: exp, verifiedAt: t0, graceAssumed: true),
                       "트랜잭션 없이 폰 유예로 유지 중인 Pro는 '추정'으로 보내야 워치 유예가 겹치지 않는다")
        XCTAssertEqual(wire(plan: .dayPass, day: exp),
                       EntitlementWire(tier: .pro, basis: .dayPass, expiresAt: exp, verifiedAt: t0, graceAssumed: false))
        XCTAssertEqual(wire(pro: false, plan: .none),
                       EntitlementWire(tier: .archiveBasic, basis: .none, expiresAt: nil, verifiedAt: t0, graceAssumed: false))
        XCTAssertEqual(wire(pro: false, plan: .annual, sub: exp).tier, .archiveBasic, "isPro=false가 이긴다")
        XCTAssertEqual(wire(plan: .none).basis, .legacyUnknown)
        XCTAssertTrue(wire(plan: .none).graceAssumed)
        // 프로모 중 실제 결제자는 구매 근거를 보낸다 — 프로모가 끝나도 워치가 결제자를 알아본다.
        XCTAssertEqual(wire(promo: true, plan: .annual, sub: exp).basis, .autoRenewable)
    }

    func testWireRoundTripsThroughPropertyListTypesAndRejectsUnknownValues() throws {
        let exp = t0.addingTimeInterval(86400)
        let w = EntitlementWire(tier: .pro, basis: .autoRenewable, expiresAt: exp, verifiedAt: t0, graceAssumed: true)
        let dict = w.dictionary
        // WatchConnectivity applicationContext는 프로퍼티 리스트 타입만 받는다.
        XCTAssertNoThrow(try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0))
        XCTAssertEqual(EntitlementWire(dictionary: dict), w)
        var noExpiry = dict; noExpiry.removeValue(forKey: "expiresAt"); noExpiry.removeValue(forKey: "graceAssumed")
        XCTAssertEqual(EntitlementWire(dictionary: noExpiry)?.expiresAt, nil)
        XCTAssertEqual(EntitlementWire(dictionary: noExpiry)?.graceAssumed, false)
        var future = dict; future["basis"] = "familyShareV3"
        XCTAssertNil(EntitlementWire(dictionary: future), "모르는 근거 → nil(수신 측은 기존 isPro 키로 돌아간다)")
        var noVerified = dict; noVerified.removeValue(forKey: "verifiedAt")
        XCTAssertNil(EntitlementWire(dictionary: noVerified))
    }

    func testPhoneSendsTheWireAndReverifiesInTheBackgroundOnAWatchRequest() throws {
        let wcm = compact(try source("DiveComputer/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("if let entitlement { authStatePayload[EntitlementWire.payloadKey] = entitlement.dictionary }"))
        XCTAssertTrue(wcm.contains("if let entitlement { cache[EntitlementWire.payloadKey] = entitlement.dictionary }"),
                      "캐시 재전송이 판정 시각을 잃는다")
        XCTAssertTrue(wcm.contains("sendAuthState(isSignedIn: isSignedIn, isPro: isPro, proExpiry: proExpiry, entitlement: entitlement)"))
        let handler = try slice(wcm, from: "if let request = message[\"request\"] as? String, request == \"authState\" {",
                                to: "return }")
        XCTAssertTrue(handler.contains("refreshEntitlementForWatchInBackground(reason: \"watch request\")"),
                      "워치 요청이 뷰 관찰자에게만 가서, 폰 앱을 열지 않으면 재검증이 일어나지 않는다")
        let refresh = try slice(wcm, from: "func refreshEntitlementForWatchInBackground(reason: String) {",
                                to: "func sendWipeCommand() {")
        let check = try XCTUnwrap(refresh.range(of: "await SubscriptionManager.shared.checkEntitlementStatus()"))
        let push = try XCTUnwrap(refresh.range(of: "SubscriptionManager.shared.watchAuthPush()"))
        XCTAssertLessThan(check.lowerBound, push.lowerBound, "재검증 전에 보낸다")
        let content = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(content.contains("guard let push = subscriptionManager.watchAuthPush() else {"),
                      "뷰 경로와 백그라운드 경로가 다른 값을 만든다")
    }

    // MARK: - E6. 리뷰 반영(2026-09-27): '권한 없음' 확정 여부와 자동갱신 체험 근거(§14)

    /// 폰 자신의 7일 유예가 끝났을 뿐인 '권한 없음'은 확정이 아니다 — 워치는 그 판정으로 자기 14일 유예를 끊지 않는다.
    func testTheWireSaysWhetherANoneWasConfirmed() throws {
        XCTAssertEqual(wire(pro: false, plan: .none, confirmed: true),
                       EntitlementWire(tier: .archiveBasic, basis: .none, expiresAt: nil, verifiedAt: t0, graceAssumed: false,
                                       noneConfirmed: true))
        XCTAssertFalse(wire(pro: false, plan: .none, confirmed: false).noneConfirmed)
        XCTAssertFalse(wire(plan: .annual, sub: t0.addingTimeInterval(86400), confirmed: true).noneConfirmed,
                       "Pro 판정은 '권한 없음 확정'을 싣지 않는다")
        let confirmed = EntitlementWire(tier: .archiveBasic, basis: .none, expiresAt: nil, verifiedAt: t0, graceAssumed: false,
                                        noneConfirmed: true)
        XCTAssertNoThrow(try PropertyListSerialization.data(fromPropertyList: confirmed.dictionary, format: .binary, options: 0))
        XCTAssertEqual(EntitlementWire(dictionary: confirmed.dictionary), confirmed)
        var withoutKey = confirmed.dictionary; withoutKey.removeValue(forKey: "noneConfirmed")
        XCTAssertEqual(EntitlementWire(dictionary: withoutKey)?.noneConfirmed, false,
                       "키가 없으면 확정되지 않은 것 — 불확실한 '권한 없음'이 결제자의 유예를 끊지 않게")
    }

    func testATrialIsSentAsRenewingOnlyWhenAutoRenewIsConfirmed() {
        let exp = t0.addingTimeInterval(5 * 86400)
        XCTAssertEqual(wire(plan: .annual, trial: true, renews: true, sub: exp).basis, .trialAutoRenewing)
        XCTAssertEqual(wire(plan: .annual, trial: true, renews: false, sub: exp).basis, .trial)
        XCTAssertEqual(wire(plan: .annual, trial: false, renews: true, sub: exp).basis, .autoRenewable)
    }

    func testTheScanReportsWhetherItsNoneWasConfirmedBeforeThePushFires() throws {
        let sm = compact(try source("DiveComputer/SubscriptionManager.swift"))
        let scan = try slice(sm, from: "private func performEntitlementStatusCheck() async {",
                             to: "private static func isInBillingGracePeriod(")
        XCTAssertTrue(scan.contains("var storeKitConfirmedNone = false"))
        XCTAssertEqual(occurrences("storeKitConfirmedNone = true", in: scan), 2,
                       "오프라인 유예·미래-만료 분기의 StoreKit 확정이 워치 판정에 실리지 않는다")
        let ask = try XCTUnwrap(scan.range(of: "if !storeKitConfirmedNone && !lastEntitlementWasRevoked && !PromoConfig.isFreeActive {"))
        let past = try XCTUnwrap(scan.range(of: "let hadSubscription = await hasAnyPastSubscription()"))
        let flag = try XCTUnwrap(scan.range(of: "lastNoEntitlementConfirmed = storeKitConfirmedNone || lastEntitlementWasRevoked"))
        let final = try XCTUnwrap(scan.range(of: "setStatus(hadSubscription ? .expired : .notSubscribed)"))
        XCTAssertLessThan(ask.lowerBound, past.lowerBound, "확정 조회가 race 재확인 뒤에 있다")
        XCTAssertLessThan(past.lowerBound, flag.lowerBound)
        XCTAssertLessThan(flag.lowerBound, final.lowerBound, "status 변경(→ 워치 push)이 확정 여부보다 먼저다")
        XCTAssertTrue(scan.contains("lastNoEntitlementConfirmed = lastEntitlementWasRevoked setStatus(.expired)"),
                      "환불 강등의 즉시 push가 확정을 싣지 않는다 — 워치가 환불된 연간 기록을 유예 끝까지 쥔다")
        XCTAssertTrue(scan.contains("trialWillAutoRenew = bestRecurringIsTrial && bestRecurringTrialRenews"))
        let push = try slice(sm, from: "func watchAuthPush(now: Date = Date()) -> WatchAuthPush? {",
                             to: "nonisolated static func entitlementWire(")
        XCTAssertTrue(push.contains("trialWillAutoRenew: trialWillAutoRenew,"))
        XCTAssertTrue(push.contains("noneConfirmed: lastNoEntitlementConfirmed,"))
    }
}
