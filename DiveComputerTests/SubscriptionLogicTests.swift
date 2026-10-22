//
//  SubscriptionLogicTests.swift
//  DiveComputerTests
//
//  Regression coverage for the keepStale entitlement decision
//  (SubscriptionManager.shouldKeepStaleAccess) — the "should we keep .active
//  even though the entitlement is no longer in currentEntitlements?" gate.
//
//  This is the StoreKit-independent core of the H8 / revocation-leak fix:
//  access is kept ONLY within the post-purchase race window; once that window
//  passes, a cached future expiry (e.g. a refunded sub whose expirationDate
//  stays in the future) is NOT trusted, so a missed/late revocation update
//  cannot grant indefinite in-session access.
//

import XCTest
@testable import DiveComputer

final class SubscriptionLogicTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private var recentPurchase: Date { now.addingTimeInterval(-10) }      // within 120s window
    private var oldPurchase: Date { now.addingTimeInterval(-300) }        // outside window
    private var futureExpiry: Date { now.addingTimeInterval(3600) }
    private var pastExpiry: Date { now.addingTimeInterval(-3600) }

    private func keep(_ plan: ActivePlan, day: Date? = nil, sub: Date? = nil, purchasedAt: Date?) -> Bool {
        SubscriptionManager.shouldKeepStaleAccess(plan: plan, dayPassExpiry: day, subscriptionExpiry: sub, lastPurchaseAt: purchasedAt, now: now)
    }

    // MARK: - Post-purchase race window → keep

    func testS1_recentPurchase_futureExpiry_keepsAnnual() {
        XCTAssertTrue(keep(.annual, sub: futureExpiry, purchasedAt: recentPurchase))
    }
    func testS2_recentPurchase_futureExpiry_keepsMonthly() {
        XCTAssertTrue(keep(.monthly, sub: futureExpiry, purchasedAt: recentPurchase))
    }
    func testS3_recentPurchase_futureExpiry_keepsDayPass() {
        XCTAssertTrue(keep(.dayPass, day: futureExpiry, purchasedAt: recentPurchase))
    }

    // MARK: - The leak fix: stale cache outside the window → DO NOT keep

    func testS4_oldPurchase_futureExpiry_demotesAnnual_revocationLeakFix() {
        // A refunded annual sub keeps a future expirationDate; without a recent purchase it must NOT be trusted.
        XCTAssertFalse(keep(.annual, sub: futureExpiry, purchasedAt: oldPurchase))
    }
    func testS5_oldPurchase_futureExpiry_demotesDayPass() {
        XCTAssertFalse(keep(.dayPass, day: futureExpiry, purchasedAt: oldPurchase))
    }
    func testS6_noPurchaseTimestamp_demotes() {
        XCTAssertFalse(keep(.annual, sub: futureExpiry, purchasedAt: nil))
    }

    // MARK: - Natural expiry → DO NOT keep even within window

    func testS7_recentPurchase_pastExpiry_demotesAnnual() {
        XCTAssertFalse(keep(.annual, sub: pastExpiry, purchasedAt: recentPurchase))
    }
    func testS8_recentPurchase_pastExpiry_demotesDayPass() {
        XCTAssertFalse(keep(.dayPass, day: pastExpiry, purchasedAt: recentPurchase))
    }

    // MARK: - No plan / missing expiry

    func testS9_nonePlan_demotes() {
        XCTAssertFalse(keep(.none, sub: futureExpiry, purchasedAt: recentPurchase))
    }
    func testS10_nilExpiry_demotes() {
        XCTAssertFalse(keep(.annual, sub: nil, purchasedAt: recentPurchase))
    }

    // MARK: - Offline grace (past-expiry) pure function — v1.2.1

    private func offlineGrace(_ plan: ActivePlan?, expiry: Date?) -> ActivePlan? {
        SubscriptionManager.offlineGracePlan(lastPaidExpiry: expiry, lastPaidPlanRaw: plan?.rawValue, now: now)
    }
    // 7일 윈도우 경계: offlineGraceWindow은 내부 상수(7일). 1시간 전 만료는 윈도우 안.
    func testG1_pastExpiryWithinWindow_keepsAnnual() {
        XCTAssertEqual(offlineGrace(.annual, expiry: pastExpiry), .annual)
    }
    func testG2_pastExpiryWithinWindow_keepsMonthly() {
        XCTAssertEqual(offlineGrace(.monthly, expiry: pastExpiry), .monthly)
    }
    func testG3_pastExpiryBeyond8Days_demotes() {
        XCTAssertNil(offlineGrace(.annual, expiry: now.addingTimeInterval(-8 * 24 * 3600)))
    }
    func testG4_futureExpiry_notOfflineGrace() {
        // 미래 만료는 offlineGracePlan의 도메인이 아님(대칭 함수가 처리).
        XCTAssertNil(offlineGrace(.annual, expiry: futureExpiry))
    }
    func testG5_dayPass_notEligibleForOfflineGrace() {
        XCTAssertNil(offlineGrace(.dayPass, expiry: pastExpiry))
    }

    // MARK: - Future-expiry grace pure function — v1.1.5 (P1-1 대칭 방어)

    private func futureGrace(_ plan: ActivePlan?, expiry: Date?) -> ActivePlan? {
        SubscriptionManager.futureExpiryGracePlan(lastPaidExpiry: expiry, lastPaidPlanRaw: plan?.rawValue, now: now)
    }
    func testF1_futureExpiry_keepsAnnual() {
        XCTAssertEqual(futureGrace(.annual, expiry: futureExpiry), .annual)
    }
    func testF2_futureExpiry_keepsMonthly() {
        XCTAssertEqual(futureGrace(.monthly, expiry: futureExpiry), .monthly)
    }
    func testF3_pastExpiry_notFutureGrace() {
        // 과거 만료는 미래-만료 유예 도메인이 아님(offlineGracePlan이 처리).
        XCTAssertNil(futureGrace(.annual, expiry: pastExpiry))
    }
    func testF4_dayPass_notEligible() {
        XCTAssertNil(futureGrace(.dayPass, expiry: futureExpiry))
    }
    func testF5_nilExpiry_nil() {
        XCTAssertNil(futureGrace(.annual, expiry: nil))
    }
    func testF6_nilPlan_nil() {
        XCTAssertNil(futureGrace(nil, expiry: futureExpiry))
    }
}
