//
//  WatchEntitlementPolicyTests.swift
//  watch Watch AppTests
//
//  v2.2 (2026-09-27, 오너 결정 §14) — 워치는 아이폰 앱을 열었는지와 무관하게 자기 권한을 판단한다.
//
//  종전 게이트(`effectiveIsPro`)는 폰이 보낸 isPro와 그 시점의 만료만 알았다. 자동갱신 구독이 서버에서 갱신돼도
//  폰 앱이 다시 실행될 때까지 옛 만료가 남아, 프로모가 끝난 뒤 정상 결제자의 새 다이빙이 갱신일마다 잠겼다.
//  여기서는 순수 정책(유예·시계 차이·병합·StoreKit 축약·이관·폰 재확인 시점)과 배선을 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class WatchEntitlementPolicyTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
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
        let a = try XCTUnwrap(s.range(of: start), "시작 앵커 없음: \(start)")
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(end)")
        return String(s[a.lowerBound..<b.lowerBound])
    }

    // 고정 시각 — 프로모 종료(2027-01-01 12:00 UTC) 이후.
    private let promoEnd = Date(timeIntervalSince1970: 1_798_804_800)
    private let t0 = Date(timeIntervalSince1970: 1_810_000_000)
    private let day: TimeInterval = 86_400

    private func rec(_ tier: Entitlement = .pro, _ basis: EntitlementBasis, expires: Date?, verified: Date,
                     source: WatchEntitlementRecord.Source = .phone, assumed: Bool = false,
                     confirmed: Bool = false) -> WatchEntitlementRecord {
        WatchEntitlementRecord(tier: tier, basis: basis, expiresAt: expires, verifiedAt: verified,
                               source: source, graceAssumed: assumed, noneConfirmed: confirmed)
    }

    private func access(_ r: WatchEntitlementRecord?, now: Date, promo: Bool = false) -> WatchEntitlementPolicy.Access {
        WatchEntitlementPolicy.newDiveAccess(record: r, promoActive: promo, promoEnd: promoEnd, now: now)
    }

    // MARK: - P1. 프로모·미확인·권한 없음

    func testPromoAllowsEveryoneAndNothingElseDoesWithoutAVerifiedEntitlement() {
        XCTAssertEqual(access(nil, now: t0, promo: true), .allowed(.promo))
        XCTAssertEqual(access(rec(.archiveBasic, .none, expires: nil, verified: t0), now: t0, promo: true), .allowed(.promo))
        XCTAssertEqual(access(nil, now: t0), .locked(.neverVerified))
        XCTAssertEqual(access(rec(.archiveBasic, .none, expires: nil, verified: t0), now: t0), .locked(.notEntitled))
    }

    func testAPromoDerivedRecordEndsWithThePromoAndGetsNoGrace() {
        let r = rec(.pro, .promo, expires: nil, verified: promoEnd.addingTimeInterval(-30 * day))
        XCTAssertEqual(access(r, now: promoEnd.addingTimeInterval(-60), promo: true), .allowed(.promo))
        XCTAssertEqual(access(r, now: promoEnd.addingTimeInterval(1)), .locked(.promoEnded),
                       "프로모에서 온 권한은 구독이 아니다 — 유예 없이 끝난다")
    }

    // MARK: - P2. 오프라인 유예(14일) — 폰 앱이 실행되지 않았다는 이유만으로 잠기지 않는다

    func testGraceWindowIsFourteenDays() {
        XCTAssertEqual(WatchEntitlementPolicy.offlineGraceWindow, 14 * day)
    }

    func testARenewingSubscriberWhosePhoneNeverRanKeepsDivingThroughTheGrace() {
        let expiry = t0
        let r = rec(.pro, .autoRenewable, expires: expiry, verified: expiry.addingTimeInterval(-20 * day))
        XCTAssertEqual(access(r, now: expiry.addingTimeInterval(-1)), .allowed(.verified))
        XCTAssertEqual(access(r, now: expiry.addingTimeInterval(3 * day)),
                       .allowed(.offlineGrace(until: expiry.addingTimeInterval(14 * day))),
                       "갱신일이 지났는데 폰 앱이 열리지 않았다 — 종전엔 여기서 새 다이빙이 잠겼다")
        XCTAssertTrue(access(r, now: expiry.addingTimeInterval(14 * day - 1)).permitsNewDive)
        XCTAssertEqual(access(r, now: expiry.addingTimeInterval(14 * day)), .locked(.expired), "유예는 상한이 있다")
        // 2.2 이전 폰이 보낸 isPro + 미래 만료(근거 모름)도 결제자 편으로 같은 유예.
        let legacy = rec(.pro, .legacyUnknown, expires: expiry, verified: expiry.addingTimeInterval(-5 * day))
        XCTAssertTrue(access(legacy, now: expiry.addingTimeInterval(10 * day)).permitsNewDive)
    }

    func testNoGraceForDayPassesOrTrials() {
        let exp = t0
        XCTAssertEqual(access(rec(.pro, .dayPass, expires: exp, verified: exp.addingTimeInterval(-3600)),
                              now: exp.addingTimeInterval(60)), .locked(.expired),
                       "1일권은 Apple이 갱신하지 않는다 — 끝이 확정이다")
        XCTAssertEqual(access(rec(.pro, .trial, expires: exp, verified: exp.addingTimeInterval(-86_400)),
                              now: exp.addingTimeInterval(60)), .locked(.expired),
                       "체험에는 폰과 같이 유예를 주지 않는다(체험 연장 방지)")
        XCTAssertEqual(access(rec(.pro, .dayPass, expires: exp, verified: exp.addingTimeInterval(-3600)),
                              now: exp.addingTimeInterval(-60)), .allowed(.verified))
    }

    /// StoreKit이 확인한 자동갱신은 판정 시각까지 유효했다는 것이 사실이다(Billing Grace Period 중엔 만료가 과거다).
    /// 폰이 자체 유예로 **추정**한 Pro는 만료까지만 — 폰 유예 위에 워치 유예가 겹쳐 늘어나지 않게.
    func testVerificationTimeExtendsOnlyARealVerification() {
        let exp = t0
        let verifiedLater = exp.addingTimeInterval(5 * day)
        let real = rec(.pro, .autoRenewable, expires: exp, verified: verifiedLater, source: .watchStoreKit)
        XCTAssertEqual(WatchEntitlementPolicy.knownValidUntil(real, promoEnd: promoEnd), verifiedLater)
        XCTAssertEqual(access(real, now: verifiedLater.addingTimeInterval(13 * day)),
                       .allowed(.offlineGrace(until: verifiedLater.addingTimeInterval(14 * day))))
        let assumed = rec(.pro, .autoRenewable, expires: exp, verified: verifiedLater, assumed: true)
        XCTAssertEqual(WatchEntitlementPolicy.knownValidUntil(assumed, promoEnd: promoEnd), exp)
        XCTAssertEqual(access(assumed, now: exp.addingTimeInterval(15 * day)), .locked(.expired))
        let dayPassVerifiedLate = rec(.pro, .dayPass, expires: exp, verified: verifiedLater)
        XCTAssertEqual(WatchEntitlementPolicy.knownValidUntil(dayPassVerifiedLate, promoEnd: promoEnd), exp)
    }

    // MARK: - P3. 시계 차이

    func testWatchClockBehindTheVerificationStillAllows() {
        let r = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(30 * day), verified: t0)
        XCTAssertEqual(access(r, now: t0.addingTimeInterval(-2 * 3600)), .allowed(.verified))
    }

    func testWatchClockAheadIsAbsorbedByTheGraceAndThenLocks() {
        let exp = t0
        let r = rec(.pro, .autoRenewable, expires: exp, verified: exp.addingTimeInterval(-10 * day))
        XCTAssertTrue(access(r, now: exp.addingTimeInterval(10 * day)).permitsNewDive, "10일 앞선 시계 — 유예 안")
        XCTAssertEqual(access(r, now: exp.addingTimeInterval(15 * day)), .locked(.expired))
    }

    func testFutureDatedVerificationsAreClampedSoTheyCannotWinForever() {
        let now = t0
        // 시계가 3일 앞선 폰이 '권한 없음'을 보냈다 — 그대로 두면 워치가 이후 1분 뒤 확인한 Pro를 영원히 이긴다.
        let skewedNegative = rec(.archiveBasic, .none, expires: nil, verified: now.addingTimeInterval(3 * day))
        let clamped = WatchEntitlementPolicy.clampedToNow(skewedNegative, now: now)
        XCTAssertEqual(clamped.verifiedAt, now.addingTimeInterval(WatchEntitlementPolicy.clockSkewTolerance))
        let watchVerified = rec(.pro, .autoRenewable, expires: now.addingTimeInterval(30 * day),
                                verified: now.addingTimeInterval(10 * 60), source: .watchStoreKit)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: clamped, incoming: watchVerified, promoEnd: promoEnd, now: now),
                       watchVerified)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: skewedNegative, incoming: watchVerified, promoEnd: promoEnd, now: now),
                       skewedNegative, "자르지 않으면 미래 판정이 이긴다 — 그래서 수신 시 자른다")
        // 허용치 안의 차이는 건드리지 않는다.
        let small = rec(.pro, .autoRenewable, expires: nil, verified: now.addingTimeInterval(60))
        XCTAssertEqual(WatchEntitlementPolicy.clampedToNow(small, now: now), small)
        // 폰 사전 수신 경로도 자른다.
        let wire = EntitlementWire(tier: .pro, basis: .autoRenewable, expiresAt: nil,
                                   verifiedAt: now.addingTimeInterval(day), graceAssumed: false)
        XCTAssertEqual(WatchEntitlementPolicy.record(fromPhone: wire, now: now).verifiedAt,
                       now.addingTimeInterval(WatchEntitlementPolicy.clockSkewTolerance))
    }

    // MARK: - P4. 병합

    func testMergeKeepsTheLongestKnownValidityBetweenTwoProRecords() {
        let watchRenewal = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(30 * day), verified: t0,
                               source: .watchStoreKit)
        let offlinePhoneAnchor = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(-2 * day),
                                     verified: t0.addingTimeInterval(day), assumed: true)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: watchRenewal, incoming: offlinePhoneAnchor, promoEnd: promoEnd, now: t0),
                       watchRenewal, "오프라인 폰의 옛 앵커가 워치가 받아 온 갱신을 되돌린다")
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: offlinePhoneAnchor, incoming: watchRenewal, promoEnd: promoEnd, now: t0),
                       watchRenewal)
    }

    /// 프로모 중 오프라인으로 앱을 켠 체험 사용자의 폰은 플랜을 잃고 `.promo`를 보낸다. 프로모 종료가 체험 만료보다
    ///   늦으므로 '더 오래 유효' 규칙만으로는 프로모 기록이 이긴다 — 그러면 프로모가 끝나는 순간 결제자가 잠긴다.
    func testAPromoRecordNeverReplacesAPurchaseRecord() {
        let duringPromo = promoEnd.addingTimeInterval(-40 * day)
        let purchase = rec(.pro, .trial, expires: duringPromo.addingTimeInterval(5 * day), verified: duringPromo)
        let promo = rec(.pro, .promo, expires: nil, verified: duringPromo.addingTimeInterval(day))
        XCTAssertGreaterThan(WatchEntitlementPolicy.knownValidUntil(promo, promoEnd: promoEnd)!,
                             WatchEntitlementPolicy.knownValidUntil(purchase, promoEnd: promoEnd)!,
                             "전제: 프로모 기록이 더 오래 유효하다고 나온다")
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: purchase, incoming: promo, promoEnd: promoEnd, now: duringPromo), purchase)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: promo, incoming: purchase, promoEnd: promoEnd, now: duringPromo), purchase)
        // 프로모가 끝난 뒤의 구매 기록은 자기 규칙(체험 → 유예 없음)대로 판정된다.
        let renewed = rec(.pro, .autoRenewable, expires: promoEnd.addingTimeInterval(30 * day), verified: duringPromo)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: promo, incoming: renewed, promoEnd: promoEnd, now: duringPromo), renewed)
        XCTAssertEqual(access(renewed, now: promoEnd.addingTimeInterval(day)), .allowed(.verified))
    }

    /// v2.2 리뷰 반영 (의도적 입력 변경): 환불은 **확정된** '권한 없음'이다 — `refunded`에 `confirmed: true`를 준다.
    ///   확정되지 않은 '권한 없음'이 유효한 Pro를 끊지 못하는 규칙은 P9가 따로 고정한다.
    func testRefundOrExpiryConfirmedLaterWinsAndAStaleProDoesNotResurrect() {
        let now = t0.addingTimeInterval(day)
        let pro = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(300 * day), verified: t0)
        let refunded = rec(.archiveBasic, .none, expires: nil, verified: t0.addingTimeInterval(day), source: .watchStoreKit,
                           confirmed: true)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: pro, incoming: refunded, promoEnd: promoEnd, now: now), refunded)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: refunded, incoming: pro, promoEnd: promoEnd, now: now), refunded,
                       "늦게 도착한 옛 Pro(applicationContext 재적용)가 환불을 되살린다")
        let sameTime = rec(.archiveBasic, .none, expires: nil, verified: t0)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: sameTime, incoming: pro, promoEnd: promoEnd, now: now), pro,
                       "같은 시각이면 결제 사용자 편")
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: nil, incoming: refunded, promoEnd: promoEnd, now: now), refunded)
    }

    // MARK: - P5. 워치 StoreKit 축약

    private func fact(_ id: SubscriptionProduct, _ kind: WatchStoreKitTransactionFact.Kind, purchase: Date,
                      expires: Date?, revoked: Bool = false, intro: Bool = false,
                      grace: Bool = false) -> WatchStoreKitTransactionFact {
        WatchStoreKitTransactionFact(productID: id.rawValue, kind: kind, purchaseDate: purchase,
                                     expirationDate: expires, revoked: revoked, isIntroductoryOffer: intro,
                                     inBillingGracePeriod: grace)
    }

    func testStoreKitReducerMirrorsThePhoneRules() {
        let now = t0
        let active = fact(.yearly, .autoRenewable, purchase: now.addingTimeInterval(-10 * day),
                          expires: now.addingTimeInterval(20 * day))
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [active], now: now)?.basis, .autoRenewable)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [active], now: now)?.expiresAt,
                       now.addingTimeInterval(20 * day))
        let lapsed = fact(.monthly, .autoRenewable, purchase: now.addingTimeInterval(-40 * day),
                          expires: now.addingTimeInterval(-day))
        XCTAssertNil(WatchStoreKitReducer.bestEntitlement(from: [lapsed], now: now))
        var inGrace = lapsed; inGrace.inBillingGracePeriod = true
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [inGrace], now: now)?.basis, .autoRenewable,
                       "Apple Billing Grace Period는 권한이다")
        var refunded = active; refunded.revoked = true
        XCTAssertNil(WatchStoreKitReducer.bestEntitlement(from: [refunded], now: now))
        let trial = fact(.yearly, .autoRenewable, purchase: now, expires: now.addingTimeInterval(7 * day), intro: true)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [trial], now: now)?.basis, .trial)
        let pass = fact(.daily, .nonRenewable, purchase: now.addingTimeInterval(-3600), expires: nil)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [pass], now: now)?.basis, .dayPass)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [pass], now: now)?.expiresAt,
                       now.addingTimeInterval(-3600 + 24 * 3600))
        let oldPass = fact(.daily, .nonRenewable, purchase: now.addingTimeInterval(-25 * 3600), expires: nil)
        XCTAssertNil(WatchStoreKitReducer.bestEntitlement(from: [oldPass], now: now))
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [pass, active], now: now)?.basis, .autoRenewable,
                       "자동갱신이 1일권보다 우선(폰과 같은 순서)")
        let other = WatchStoreKitTransactionFact(productID: "some.other.product", kind: .nonRenewable, purchaseDate: now,
                                                 expirationDate: nil, revoked: false, isIntroductoryOffer: false,
                                                 inBillingGracePeriod: false)
        XCTAssertNil(WatchStoreKitReducer.bestEntitlement(from: [other], now: now))
    }

    /// v2.2 리뷰 반영 (의도적 기대값 변경): 워치 StoreKit의 '권한 없음 확정'은 이 기기에서 권한을 직접 본 적이 있을 때만
    ///   기록이 되고(그때는 확정된 '권한 없음'), 없으면 nil(기록 불변)이다 — 종전 기대값은 무조건 기록이었다.
    func testIndeterminateVerificationNeverTouchesTheRecord() {
        for authoritative in [false, true] {
            XCTAssertNil(WatchStoreKitReducer.record(from: .indeterminate, now: t0, noneIsAuthoritative: authoritative),
                         "확인할 수 없음을 '권한 없음'으로 적으면 오프라인 결제자가 즉시 잠긴다")
            XCTAssertEqual(WatchStoreKitReducer.record(from: .entitled(basis: .autoRenewable, expiresAt: t0), now: t0,
                                                       noneIsAuthoritative: authoritative),
                           rec(.pro, .autoRenewable, expires: t0, verified: t0, source: .watchStoreKit))
        }
        XCTAssertEqual(WatchStoreKitReducer.record(from: .confirmedNone, now: t0, noneIsAuthoritative: true),
                       rec(.archiveBasic, .none, expires: nil, verified: t0, source: .watchStoreKit, confirmed: true))
        XCTAssertNil(WatchStoreKitReducer.record(from: .confirmedNone, now: t0, noneIsAuthoritative: false),
                     "이 기기에서 권한을 본 적 없는 워치 StoreKit의 '확정'이 폰이 검증한 결제자를 잠근다")
    }

    // MARK: - P6. 영속 형식(legacy JSON)과 2.1 캐시 이관

    func testRecordDecodesOlderAndNewerShapes() throws {
        // 필드가 빠진 기록(다음 버전이 필드를 더하기 전의 모양) — graceAssumed/source 없음.
        let minimal = #"{"tier":"pro","basis":"autoRenewable","verifiedAt":800000000,"expiresAt":800086400}"#
        let r = try XCTUnwrap(WatchEntitlementStore.decode(Data(minimal.utf8)))
        XCTAssertEqual(r.tier, .pro)
        XCTAssertEqual(r.basis, .autoRenewable)
        XCTAssertEqual(r.graceAssumed, false)
        XCTAssertEqual(r.source, .legacyPhoneCache)
        XCTAssertEqual(r.expiresAt, Date(timeIntervalSinceReferenceDate: 800_086_400))
        // 다음 버전이 모르는 근거·출처를 써도 기록 전체가 사라지지 않는다.
        let future = #"{"tier":"pro","basis":"familyShareV3","verifiedAt":800000000,"source":"cloudRelay","graceAssumed":true,"newField":1}"#
        let f = try XCTUnwrap(WatchEntitlementStore.decode(Data(future.utf8)))
        XCTAssertEqual(f.basis, .legacyUnknown)
        XCTAssertEqual(f.source, .legacyPhoneCache)
        XCTAssertTrue(f.graceAssumed)
        // 왕복.
        let full = rec(.pro, .dayPass, expires: t0, verified: t0.addingTimeInterval(-60), source: .watchStoreKit, assumed: false)
        XCTAssertEqual(WatchEntitlementStore.decode(try XCTUnwrap(WatchEntitlementStore.encode(full))), full)
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "WatchEntitlementPolicyTests.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        return d
    }

    func testTwoPointOneCacheIsMigratedOnceAndPersisted() throws {
        let now = t0
        let d1 = try freshDefaults()
        XCTAssertNil(WatchEntitlementStore.load(defaults: d1, now: now), "아무것도 없으면 기록도 없다")

        let d2 = try freshDefaults()
        d2.set(true, forKey: "WatchAuthState_isPro")
        d2.set(now.addingTimeInterval(9 * day).timeIntervalSince1970, forKey: "WatchAuthState_proExpiry")
        d2.set(now.addingTimeInterval(-day).timeIntervalSince1970, forKey: "WatchAuthState_lastAppliedAt")
        let purchase = try XCTUnwrap(WatchEntitlementStore.load(defaults: d2, now: now))
        XCTAssertEqual(purchase, rec(.pro, .legacyUnknown, expires: now.addingTimeInterval(9 * day),
                                     verified: now.addingTimeInterval(-day), source: .legacyPhoneCache))
        XCTAssertNotNil(d2.data(forKey: WatchEntitlementStore.recordKey), "이관한 값은 바로 저장한다")
        d2.set(false, forKey: "WatchAuthState_isPro")
        XCTAssertEqual(WatchEntitlementStore.load(defaults: d2, now: now), purchase, "저장된 기록이 이관보다 우선")

        let d3 = try freshDefaults()
        d3.set(true, forKey: "WatchAuthState_isPro")
        XCTAssertEqual(WatchEntitlementStore.load(defaults: d3, now: now)?.basis, .promo,
                       "2.1 폰은 프로모 중 미구매자에게 isPro=true·만료 없음을 보냈다 — 프로모가 끝나면 이 근거로 열려 있으면 안 된다")
        XCTAssertEqual(access(WatchEntitlementStore.load(defaults: d3, now: now), now: now), .locked(.promoEnded))

        let d4 = try freshDefaults()
        d4.set(false, forKey: "WatchAuthState_isPro")
        XCTAssertEqual(WatchEntitlementStore.load(defaults: d4, now: now)?.tier, .archiveBasic)
    }

    // MARK: - P7. 폰 재확인 요청 시점

    func testPhoneRefreshIsRequestedOnlyNearOrPastExpiryAndThrottled() {
        let exp = t0
        let r = rec(.pro, .autoRenewable, expires: exp, verified: exp.addingTimeInterval(-20 * day))
        func ask(_ now: Date, last: Date? = nil, promo: Bool = false, record: WatchEntitlementRecord? = nil) -> Bool {
            WatchEntitlementPolicy.shouldRequestPhoneRefresh(record: record ?? r, promoActive: promo, promoEnd: promoEnd,
                                                             now: now, lastRequestAt: last, storeKitDisagrees: false)
        }
        XCTAssertFalse(ask(exp.addingTimeInterval(-3 * day)), "유효 기간이 넉넉하면 묻지 않는다")
        XCTAssertTrue(ask(exp.addingTimeInterval(-3600)), "24시간 안에 끝난다")
        XCTAssertTrue(ask(exp.addingTimeInterval(2 * day)), "만료를 지났다(유예 중)")
        XCTAssertFalse(ask(exp.addingTimeInterval(2 * day), last: exp.addingTimeInterval(2 * day - 3600)), "6시간 간격")
        XCTAssertTrue(ask(exp.addingTimeInterval(2 * day), last: exp.addingTimeInterval(2 * day - 7 * 3600)))
        XCTAssertTrue(ask(exp.addingTimeInterval(2 * day), last: exp.addingTimeInterval(3 * day)),
                      "마지막 요청 시각이 미래(시계가 뒤로 감)면 간격 제한에 걸리지 않는다")
        XCTAssertFalse(ask(exp.addingTimeInterval(2 * day), promo: true), "프로모 중엔 필요 없다")
        XCTAssertFalse(ask(exp, record: rec(.archiveBasic, .none, expires: nil, verified: exp)),
                       "권한 없음 확정 사용자에게 매번 폰을 깨우지 않는다")
    }

    // MARK: - P8. 배선: 새 다이빙 진입점에서만 읽고, 진행 중 다이빙·Ready에는 닿지 않는다

    func testTheGateIsReadOnlyAtNewDiveEntryPoints() throws {
        let root = compact(try source("watch Watch App/WatchRootView.swift"))
        XCTAssertEqual(occurrences("connectivity.effectiveIsPro", in: root), 4,
                       "Start 카드·Action Button·로그북 시작·수중 자동 마운트 — 새 다이빙 진입점 네 곳뿐")
        let authorized = try slice(root, from: "private var effectiveAuthorized: Bool {", to: "private var hasRecoverableDiveSession")
        XCTAssertFalse(authorized.contains("effectiveIsPro"), "진행 중 다이빙 보호 게이트가 구독을 본다")
        XCTAssertFalse(authorized.contains("newDiveAccess"))
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        for token in ["effectiveIsPro", "newDiveAccess", "entitlementRecord", "WatchEntitlementPolicy"] {
            XCTAssertFalse(main.contains(token), "DiveMainView(진행 중 다이빙·Ready)가 권한(\(token))을 읽는다")
        }
    }

    func testActionButtonInsideTheDiveViewNeverShowsTheLockBanner() throws {
        let root = compact(try source("watch Watch App/WatchRootView.swift"))
        let handler = try slice(root, from: ".onReceive(NotificationCenter.default.publisher(for: .ForceDiveStart)) { _ in",
                                to: ".onReceive(NotificationCenter.default.publisher(for: .DiveStateChanged))")
        XCTAssertTrue(handler.hasPrefix(".onReceive(NotificationCenter.default.publisher(for: .ForceDiveStart)) { _ in guard !showDiveMainView && !settingsManager.isDivingActive else { return }"),
                      "다이브뷰가 떠 있을 때의 반환이 핸들러 맨 앞이 아니다")
        let viewGuard = try XCTUnwrap(handler.range(of: "guard !showDiveMainView && !settingsManager.isDivingActive else { return }"))
        // 2.2 (오너 추가 결정 2 #2) — 의도적으로 바꾼 기대 문자열: 권한 가드가 경로·물 신호를 보는 판정을 거친다
        //   (종전 "guard connectivity.effectiveIsPro else {"). 계약(다이브 화면 가드가 권한 가드보다 먼저)은 그대로다.
        //   경로별 판정·배선은 DiveStartEntitlementPolicyTests가 고정한다.
        let proGuard = try XCTUnwrap(handler.range(of: "guard DiveStartEntitlementPolicy.permits(.actionButtonOrIntent, waterSignal: launcherWaterSignal, entitled: connectivity.effectiveIsPro) else {"))
        XCTAssertLessThan(viewGuard.lowerBound, proGuard.lowerBound,
                          "Ready·다이빙 중 버튼을 누를 때 'Pro 구독 필요' 배너가 다이브 화면을 덮는다")
    }

    func testConnectivityManagerUsesTheWatchRecordAndNoLongerLocksOnAStalePhoneExpiry() throws {
        let wcm = compact(try source("watch Watch App/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("var effectiveIsPro: Bool { newDiveAccess.permitsNewDive }"))
        XCTAssertFalse(wcm.contains("if let expiry = proExpiryOnPhone { return Date() < expiry }"),
                       "폰이 보낸 옛 만료만으로 새 다이빙을 잠그는 경로가 남았다 — 폰 앱을 열어야 풀리던 그 경로")
        XCTAssertTrue(wcm.contains("entitlementRecord = WatchEntitlementStore.load()"), "재실행 뒤 기록을 복원하지 않는다")
        XCTAssertTrue(wcm.contains("if let wireDict = authState[EntitlementWire.payloadKey] as? [String: Any], let wire = EntitlementWire(dictionary: wireDict) { applyEntitlement(WatchEntitlementPolicy.record(fromPhone: wire, now: Date()))"))
        XCTAssertTrue(wcm.contains("} else if let pro = authState[\"isPro\"] as? Bool {"), "2.2 이전 폰의 push가 기록에 들어가지 않는다")
        // 계정 삭제: 영속 키와 메모리 둘 다.
        let wipe = try slice(wcm, from: "let keysToRemove = [", to: "recordProcessedWipe(command)")
        XCTAssertTrue(wipe.contains("WatchEntitlementStore.recordKey,"))
        XCTAssertTrue(wipe.contains("entitlementRecord = nil"))
        XCTAssertEqual(WatchEntitlementStore.recordKey, "WatchEntitlement.record.v1")
        // 확인 불가는 기록을 건드리지 않고, 폰 재확인은 세션 중에 보내지 않는다.
        let apply = try slice(wcm, from: "func applyStoreKitVerification(", to: "func requestEntitlementRefreshFromPhoneIfNeeded(")
        // v2.2 리뷰 반영 (의도적 앵커 변경): 권위(래치) 인자가 붙었다 — 확인 불가는 여전히 기록을 건드리지 않는다.
        XCTAssertTrue(apply.contains("guard let record = WatchStoreKitReducer.record(from: verification, now: Date(), noneIsAuthoritative: authoritative) else {"))
        let request = try slice(wcm, from: "func requestEntitlementRefreshFromPhoneIfNeeded(", to: "var receivedDiveLog")
        XCTAssertTrue(request.contains("!WatchSettingsManager.shared.isSessionOrRecoveryWindowActive"))
        XCTAssertTrue(request.contains("session.sendMessage([\"request\": \"authState\"]"))
    }

    func testStoreKitVerificationRunsOutsideDivesAndIsAttachedToTheScene() throws {
        let verifier = compact(try source("watch Watch App/WatchStoreKitEntitlementVerifier.swift"))
        let refresh = try slice(verifier, from: "func refresh(reason: String, force: Bool = false) {",
                                to: "private static func verify(now: Date)")
        XCTAssertTrue(refresh.hasPrefix("func refresh(reason: String, force: Bool = false) { guard !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else {"),
                      "다이빙·Ready·복구 창에서도 StoreKit을 돈다")
        XCTAssertTrue(verifier.contains("for await result in Transaction.currentEntitlements {"))
        XCTAssertTrue(verifier.contains("return await storeKitConfirmsNoEntitlement() ? .confirmedNone : .indeterminate"),
                      "권한 없음은 StoreKit 서버가 확정할 때만")
        let app = compact(try source("watch Watch App/watchApp.swift"))
        XCTAssertTrue(app.contains(".modifier(WatchEntitlementRefreshModifier())"))
    }

    // MARK: - P9. 리뷰 반영(2026-09-27): 확정되지 않은 '권한 없음'은 워치 유예를 끊지 못한다

    private func phoneWire(_ tier: Entitlement, _ basis: EntitlementBasis, expires: Date?, verified: Date,
                           assumed: Bool = false, confirmed: Bool = false) -> EntitlementWire {
        EntitlementWire(tier: tier, basis: basis, expiresAt: expires, verifiedAt: verified, graceAssumed: assumed,
                        noneConfirmed: confirmed)
    }

    private func applyPhone(_ current: WatchEntitlementRecord?, _ wire: EntitlementWire, now: Date) -> WatchEntitlementRecord {
        WatchEntitlementPolicy.merge(current: current, incoming: WatchEntitlementPolicy.record(fromPhone: wire, now: now),
                                     promoEnd: promoEnd, now: now)
    }

    /// 리뷰 시나리오: 월 구독자가 12일 리브어보드에 탄다. 갱신일은 트립 2일째, 폰은 블루투스로만 붙어 있다(인터넷 없음).
    ///   폰은 자기 7일 유예가 끝나면 StoreKit 확정 없이 '권한 없음'을 새 판정 시각으로 보낸다(워치의 6시간 재확인 요청이
    ///   바로 그 push를 만든다). 종전 병합은 더 새 판정으로 받아 9일째에 잠갔다 — 워치의 실제 유예가 7일이었다.
    func testAPhoneGraceEndPushCannotCutTheWatchGrace() {
        let exp = t0
        let onlineVerified = rec(.pro, .autoRenewable, expires: exp, verified: exp.addingTimeInterval(-20 * day))
        let day3 = exp.addingTimeInterval(3 * day)
        var record = applyPhone(onlineVerified, phoneWire(.pro, .autoRenewable, expires: exp, verified: day3, assumed: true),
                                now: day3)
        XCTAssertTrue(record.graceAssumed, "전제: 폰 유예 중의 추정 Pro가 기록이 된다")

        let day9 = exp.addingTimeInterval(7 * day + 3600)
        record = applyPhone(record, phoneWire(.archiveBasic, .none, expires: nil, verified: day9), now: day9)
        XCTAssertEqual(record.tier, .pro, "폰 유예가 끝났을 뿐인 '권한 없음'이 워치 유예를 끊었다")
        XCTAssertEqual(access(record, now: day9), .allowed(.offlineGrace(until: exp.addingTimeInterval(14 * day))))
        let day13 = exp.addingTimeInterval(13 * day)
        record = applyPhone(record, phoneWire(.archiveBasic, .none, expires: nil, verified: day13), now: day13)
        XCTAssertTrue(access(record, now: day13).permitsNewDive, "트립 끝(13일째)까지 새 다이빙")

        // 유예가 끝나면 확정되지 않은 '권한 없음'도 이긴다(잠김 사유가 '권한 없음'으로 바뀔 뿐 접근은 같다).
        let day15 = exp.addingTimeInterval(14 * day + 3600)
        XCTAssertEqual(access(record, now: day15), .locked(.expired))
        let after = applyPhone(record, phoneWire(.archiveBasic, .none, expires: nil, verified: day15), now: day15)
        XCTAssertEqual(after.tier, .archiveBasic)
        XCTAssertEqual(access(after, now: day15), .locked(.notEntitled))

        // StoreKit 서버가 종료를 확정했거나 환불을 관측한 '권한 없음'은 유예 중에도 즉시 끝낸다.
        let ended = applyPhone(record, phoneWire(.archiveBasic, .none, expires: nil, verified: day9, confirmed: true), now: day9)
        XCTAssertEqual(ended.tier, .archiveBasic)
        XCTAssertTrue(ended.noneConfirmed)
        XCTAssertEqual(access(ended, now: day9), .locked(.notEntitled))
    }

    func testAnUnconfirmedNoneDoesNotCutAProStillInsideItsValidity() {
        let pass = rec(.pro, .dayPass, expires: t0.addingTimeInterval(10 * 3600), verified: t0)
        let at1h = t0.addingTimeInterval(3600)
        XCTAssertEqual(applyPhone(pass, phoneWire(.archiveBasic, .none, expires: nil, verified: at1h), now: at1h), pass,
                       "StoreKit에 닿지 못한 폰의 '권한 없음'이 유효한 1일권을 끊는다")
        let at11h = t0.addingTimeInterval(11 * 3600)
        XCTAssertEqual(applyPhone(pass, phoneWire(.archiveBasic, .none, expires: nil, verified: at11h), now: at11h).tier,
                       .archiveBasic, "1일권은 유예가 없다 — 끝난 뒤에는 새 판정이 이긴다")
        // 2.1 형식 isPro=false도 확정되지 않은 것이다.
        let legacyNone = WatchEntitlementPolicy.legacyRecord(isPro: false, proExpiry: nil, appliedAt: at1h,
                                                             source: .phone, now: at1h)
        XCTAssertFalse(legacyNone.noneConfirmed)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: pass, incoming: legacyNone, promoEnd: promoEnd, now: at1h), pass)
        // '확정'은 archiveBasic 판정에만 실린다.
        XCTAssertFalse(WatchEntitlementPolicy.record(fromPhone: phoneWire(.pro, .autoRenewable, expires: t0, verified: t0,
                                                                          confirmed: true), now: t0).noneConfirmed)
        XCTAssertTrue(WatchEntitlementPolicy.record(fromPhone: phoneWire(.archiveBasic, .none, expires: nil, verified: t0,
                                                                         confirmed: true), now: t0).noneConfirmed)
    }

    func testRecordWithoutTheConfirmationFieldDecodesAsUnconfirmed() throws {
        // 첫 2.2 기록 모양(noneConfirmed 없음) — 확정되지 않은 것으로 읽는다.
        let firstShape = #"{"tier":"archiveBasic","basis":"none","verifiedAt":800000000,"source":"phone","graceAssumed":false}"#
        let r = try XCTUnwrap(WatchEntitlementStore.decode(Data(firstShape.utf8)))
        XCTAssertEqual(r.tier, .archiveBasic)
        XCTAssertFalse(r.noneConfirmed)
        let confirmed = rec(.archiveBasic, .none, expires: nil, verified: t0, source: .watchStoreKit, confirmed: true)
        XCTAssertEqual(WatchEntitlementStore.decode(try XCTUnwrap(WatchEntitlementStore.encode(confirmed))), confirmed)
    }

    // MARK: - P10. 리뷰 반영: 워치 StoreKit의 '권한 없음 확정'은 이 기기에서 권한을 본 뒤에만 권위가 있다

    /// 리뷰 시나리오: 워치 StoreKit이 아이폰에서 산 구독을 보지 못한다(상품은 로드, 구독그룹 상태는 빈 배열 → '확정').
    ///   종전엔 그 확정이 verifiedAt=지금으로 적혀 폰이 검증한 Pro를 이겼고, 캐시 재전송(옛 판정 시각)은 병합에서 졌으며,
    ///   기록이 Pro가 아니라 폰 재확인 요청도 멈췄다.
    func testWatchStoreKitNoneWithoutTheLatchKeepsThePhoneVerifiedPro() {
        let phoneAnnual = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(300 * day), verified: t0.addingTimeInterval(-day))
        XCTAssertNil(WatchStoreKitReducer.record(from: .confirmedNone, now: t0, noneIsAuthoritative: false))
        XCTAssertEqual(access(phoneAnnual, now: t0), .allowed(.verified), "기록 불변 — 결제자는 계속 다이빙한다")
        // 기록이 Pro로 남으므로 캐시 재전송(옛 판정 시각)도 문제없이 같은 값이다.
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: phoneAnnual, incoming: phoneAnnual, promoEnd: promoEnd, now: t0),
                       phoneAnnual)
        // 이 기기에서 권한을 직접 본 적이 있으면(래치) 확정이 권위를 갖고 즉시 끝낸다(환불·해지 만료).
        let authoritative = WatchStoreKitReducer.record(from: .confirmedNone, now: t0, noneIsAuthoritative: true)
        XCTAssertEqual(authoritative?.noneConfirmed, true)
        if let authoritative {
            let merged = WatchEntitlementPolicy.merge(current: phoneAnnual, incoming: authoritative, promoEnd: promoEnd, now: t0)
            XCTAssertEqual(access(merged, now: t0), .locked(.notEntitled))
        }
    }

    func testDisagreementAsksThePhoneEvenFarFromExpiry() {
        let phoneAnnual = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(300 * day), verified: t0)
        func ask(_ now: Date, last: Date? = nil, promo: Bool = false, disagrees: Bool,
                 record: WatchEntitlementRecord? = nil) -> Bool {
            WatchEntitlementPolicy.shouldRequestPhoneRefresh(record: record ?? phoneAnnual, promoActive: promo,
                                                             promoEnd: promoEnd, now: now, lastRequestAt: last,
                                                             storeKitDisagrees: disagrees)
        }
        XCTAssertFalse(ask(t0, disagrees: false), "전제: 만료가 멀면 묻지 않는다")
        XCTAssertTrue(ask(t0, disagrees: true), "두 출처가 엇갈리면 만료가 멀어도 폰에 묻는다")
        XCTAssertFalse(ask(t0, last: t0.addingTimeInterval(-3600), disagrees: true), "같은 6시간 간격")
        XCTAssertTrue(ask(t0, last: t0.addingTimeInterval(-7 * 3600), disagrees: true))
        XCTAssertFalse(ask(t0, disagrees: true, record: rec(.archiveBasic, .none, expires: nil, verified: t0)))
    }

    func testTheLatchIsPersistedWipedWithTheAccountAndDeliberatelyNotPurged() throws {
        let d = try freshDefaults()
        XCTAssertFalse(WatchEntitlementStore.storeKitHasSeenEntitlement(defaults: d))
        WatchEntitlementStore.markStoreKitSawEntitlement(defaults: d)
        XCTAssertTrue(WatchEntitlementStore.storeKitHasSeenEntitlement(defaults: d))
        XCTAssertEqual(WatchEntitlementStore.storeKitSawEntitlementKey, "WatchEntitlement.storeKitSawEntitlement.v1")

        let wcm = compact(try source("watch Watch App/WatchConnectivityManager.swift"))
        let apply = try slice(wcm, from: "func applyStoreKitVerification(", to: "func requestEntitlementRefreshFromPhoneIfNeeded(")
        XCTAssertTrue(apply.contains("if case .entitled = verification { WatchEntitlementStore.markStoreKitSawEntitlement()"),
                      "워치 StoreKit이 권한을 봐도 래치가 서지 않는다 — 환불·해지 확정이 영원히 권위를 갖지 못한다")
        XCTAssertTrue(apply.contains("let authoritative = WatchEntitlementStore.storeKitHasSeenEntitlement()"))
        XCTAssertTrue(apply.contains("watchStoreKitDisagreesWithRecord = entitlementRecord?.tier == .pro"))
        XCTAssertTrue(apply.contains("requestEntitlementRefreshFromPhoneIfNeeded() return }"),
                      "권위 없는 확정 뒤에 폰에 묻지 않는다")
        let request = try slice(wcm, from: "func requestEntitlementRefreshFromPhoneIfNeeded(", to: "var receivedDiveLog")
        XCTAssertTrue(request.contains("storeKitDisagrees: watchStoreKitDisagreesWithRecord)"))
        let wipe = try slice(wcm, from: "let keysToRemove = [", to: "recordProcessedWipe(command)")
        XCTAssertTrue(wipe.contains("WatchEntitlementStore.storeKitSawEntitlementKey,"),
                      "계정 삭제 뒤 다음 계정의 '권한 없음 확정'이 이전 계정의 래치로 권위를 얻는다")
        XCTAssertTrue(wipe.contains("watchStoreKitDisagreesWithRecord = false"))

        // 첫 실행 퍼지: 권한 기록·래치는 일부러 넣지 않는다(WatchEntitlementStore 주석). 대체 대상인 2.1 캐시도 그 목록에
        //   없다 — 기록만 지우면 load()가 옛 캐시에서 더 부정확한 기록을 다시 옮긴다. 넣으려면 옛 캐시 키와 함께 결정할 것.
        let settings = compact(try source("watch Watch App/WatchSettingsManager.swift"))
        let purge = try slice(settings, from: "private static func purgeLegacySessionKeys() {", to: "SurfaceWidgetStore.clear()")
        for key in ["WatchEntitlementStore.recordKey", "WatchEntitlementStore.storeKitSawEntitlementKey",
                    "WatchEntitlement.record.v1", "WatchEntitlement.storeKitSawEntitlement.v1", "WatchAuthState_isPro"] {
            XCTAssertFalse(purge.contains(key), "\(key)가 첫 실행 퍼지 목록에 들어갔다 — 기록·래치·옛 캐시를 함께 결정해야 한다")
        }
        XCTAssertTrue(purge.contains("DiveSessionStore.allKeyStrings"), "퍼지 목록 앵커를 못 찾으면 검사가 빈 문자열을 본다")
    }

    // MARK: - P11. 리뷰 반영: 자동갱신이 켜진 체험은 유효한 구독 — 오프라인 유료 전환에 유예

    func testAnAutoRenewingTrialGetsTheSubscriptionGrace() {
        let exp = t0
        let renewing = rec(.pro, .trialAutoRenewing, expires: exp, verified: exp.addingTimeInterval(-2 * day))
        XCTAssertEqual(access(renewing, now: exp.addingTimeInterval(60)),
                       .allowed(.offlineGrace(until: exp.addingTimeInterval(14 * day))),
                       "체험이 끝나는 날 오프라인이면 Apple의 유료 전환을 모른다 — 결제가 진행된 다이버가 트립 중간에 잠긴다")
        XCTAssertEqual(access(renewing, now: exp.addingTimeInterval(14 * day)), .locked(.expired))
        XCTAssertTrue(WatchEntitlementPolicy.isGraceEligible(.trialAutoRenewing))
        XCTAssertFalse(WatchEntitlementPolicy.isGraceEligible(.trial), "자동갱신이 꺼졌거나 확인 못 한 체험은 여전히 유예 없음")
        // 자동갱신을 끈 뒤 들어온 더 새 판정(같은 만료의 `.trial`)이 유예를 거둔다.
        let turnedOff = rec(.pro, .trial, expires: exp, verified: exp.addingTimeInterval(-day))
        let merged = WatchEntitlementPolicy.merge(current: renewing, incoming: turnedOff, promoEnd: promoEnd,
                                                  now: exp.addingTimeInterval(-day))
        XCTAssertEqual(merged, turnedOff)
        XCTAssertEqual(access(merged, now: exp.addingTimeInterval(60)), .locked(.expired))
    }

    func testStoreKitReducerMarksATrialRenewingOnlyWhenConfirmed() throws {
        let now = t0
        func trial(_ renews: Bool?) -> WatchStoreKitTransactionFact {
            var f = fact(.yearly, .autoRenewable, purchase: now, expires: now.addingTimeInterval(7 * day), intro: true)
            f.willAutoRenew = renews
            return f
        }
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [trial(true)], now: now)?.basis, .trialAutoRenewing)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [trial(false)], now: now)?.basis, .trial)
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [trial(nil)], now: now)?.basis, .trial,
                       "확인하지 못한 자동갱신은 유예 근거가 아니다")
        var paid = fact(.yearly, .autoRenewable, purchase: now, expires: now.addingTimeInterval(300 * day))
        paid.willAutoRenew = false
        XCTAssertEqual(WatchStoreKitReducer.bestEntitlement(from: [paid], now: now)?.basis, .autoRenewable,
                       "유료 기간은 자동갱신 여부와 무관하게 종전 근거")
        let verifier = compact(try source("watch Watch App/WatchStoreKitEntitlementVerifier.swift"))
        XCTAssertTrue(verifier.contains("if kind == .autoRenewable, isIntro { renews = await willAutoRenew(groupID: t.subscriptionGroupID) }"),
                      "워치 StoreKit이 체험의 자동갱신 여부를 묻지 않는다")
    }

    // MARK: - P12. 리뷰 반영: 워치 새 다이빙 게이트는 기능 명세(EntitlementFeature.watchNewDive)를 거친다

    func testTheWatchGateReadsTheFeatureTable() throws {
        XCTAssertEqual(EntitlementFeature.watchNewDive.requiredEntitlement, .pro)
        let allowed: [WatchEntitlementPolicy.Access] = [.allowed(.promo), .allowed(.verified), .allowed(.offlineGrace(until: t0))]
        let locked: [WatchEntitlementPolicy.Access] = [.locked(.neverVerified), .locked(.notEntitled), .locked(.expired),
                                                       .locked(.promoEnded)]
        for a in allowed {
            XCTAssertEqual(a.entitlementAccess, .pro)
            XCTAssertTrue(a.permitsNewDive, "\(a)")
        }
        for a in locked {
            XCTAssertEqual(a.entitlementAccess, .archiveBasic)
            XCTAssertFalse(a.permitsNewDive, "\(a) — 잠긴 판정이 새 다이빙을 허용한다(명세의 등급이 바뀌었나?)")
        }
        let policy = compact(try source("watch Watch App/WatchEntitlement.swift"))
        XCTAssertTrue(policy.contains("var permitsNewDive: Bool { EntitlementGate.allows(.watchNewDive, access: entitlementAccess) }"),
                      "워치 게이트가 기능 명세를 거치지 않는다 — 명세의 등급을 바꿔도 워치에 효과가 없다")
    }

    // MARK: - P13. 리뷰 반영: 2.1 캐시에서 프로모로 옮겨진 결제자는 프로모가 끝나기 전에 폰에 다시 묻는다

    func testAMigratedPromoRecordIsRecheckedWithThePhoneAroundPromoEnd() {
        let migratedAt = promoEnd.addingTimeInterval(-60 * day)
        let promoRecord = WatchEntitlementPolicy.legacyRecord(isPro: true, proExpiry: nil, appliedAt: migratedAt,
                                                              source: .legacyPhoneCache, now: migratedAt)
        XCTAssertEqual(promoRecord.basis, .promo)
        func ask(_ now: Date, promo: Bool, last: Date? = nil, disagrees: Bool = false,
                 record: WatchEntitlementRecord? = nil) -> Bool {
            WatchEntitlementPolicy.shouldRequestPhoneRefresh(record: record ?? promoRecord, promoActive: promo,
                                                             promoEnd: promoEnd, now: now, lastRequestAt: last,
                                                             storeKitDisagrees: disagrees)
        }
        XCTAssertFalse(ask(promoEnd.addingTimeInterval(-25 * 3600), promo: true), "프로모 중 — 끝나기 24시간 전까지는 묻지 않는다")
        XCTAssertTrue(ask(promoEnd.addingTimeInterval(-23 * 3600), promo: true),
                      "프로모 근거 기록은 종료 24시간 전부터 묻는다 — 결제자가 잠기기 전에 구매 판정을 받는다")
        XCTAssertFalse(ask(promoEnd.addingTimeInterval(-23 * 3600), promo: true, last: promoEnd.addingTimeInterval(-24 * 3600)),
                       "같은 6시간 간격")
        XCTAssertTrue(ask(promoEnd.addingTimeInterval(3600), promo: false), "종료 뒤에도 폰이 닿을 때까지 묻는다")
        XCTAssertFalse(ask(promoEnd.addingTimeInterval(-10 * day), promo: true, disagrees: true),
                       "프로모 중의 엇갈림으로는 묻지 않는다 — 미구매자 전원이 6시간마다 폰을 깨운다")
        let renewalNear = rec(.pro, .autoRenewable, expires: promoEnd.addingTimeInterval(-3600), verified: migratedAt)
        XCTAssertFalse(ask(promoEnd.addingTimeInterval(-2 * 3600), promo: true, record: renewalNear),
                       "프로모 중엔 구매 기록의 만료가 가까워도 묻지 않는다(모두 허용된다)")
        // 폰의 구매 판정은 판정 시각이 더 오래돼도 프로모 기록을 대체한다.
        let purchase = rec(.pro, .autoRenewable, expires: promoEnd.addingTimeInterval(200 * day),
                           verified: migratedAt.addingTimeInterval(-30 * day))
        let merged = WatchEntitlementPolicy.merge(current: promoRecord, incoming: purchase, promoEnd: promoEnd,
                                                  now: promoEnd.addingTimeInterval(-23 * 3600))
        XCTAssertEqual(merged, purchase)
        XCTAssertEqual(access(merged, now: promoEnd.addingTimeInterval(day)), .allowed(.verified))
    }

    /// 알려진 한계(리뷰 minor, 문서화): Pro↔Pro 병합은 판정 시각을 보지 않는다 — 연간 환불 직후 1일권을 사면, 1일권이
    ///   끝나고 폰이 확정된 '권한 없음'을 보낼 때까지 연간 기록이 남는다(구매 방향, 안전 영향 없음). 동작을 바꾸면 이 테스트와
    ///   merge 주석을 함께 고칠 것.
    func testKnownLimitRefundedLongProductIsHeldUntilAConfirmedNone() {
        let annual = rec(.pro, .autoRenewable, expires: t0.addingTimeInterval(300 * day), verified: t0.addingTimeInterval(-day))
        let pass = rec(.pro, .dayPass, expires: t0.addingTimeInterval(day), verified: t0)
        XCTAssertEqual(WatchEntitlementPolicy.merge(current: annual, incoming: pass, promoEnd: promoEnd, now: t0), annual)
        let afterPass = t0.addingTimeInterval(day + 3600)
        XCTAssertEqual(applyPhone(annual, phoneWire(.archiveBasic, .none, expires: nil, verified: afterPass), now: afterPass),
                       annual, "확정되지 않은 '권한 없음'은 연간 기록을 끊지 못한다")
        let confirmed = applyPhone(annual, phoneWire(.archiveBasic, .none, expires: nil, verified: afterPass, confirmed: true),
                                   now: afterPass)
        XCTAssertEqual(access(confirmed, now: afterPass), .locked(.notEntitled), "온라인 폰의 확정된 '권한 없음'이 해소한다")
    }
}
