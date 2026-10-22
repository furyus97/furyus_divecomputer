//
//  WatchStoreKitEntitlementVerifier.swift
//  watch Watch App
//
//  v2.2 (2026-09-27, 오너 결정 §14) — 워치가 StoreKit 2로 권한을 **직접** 확인한다.
//
//  가용성: `Transaction.currentEntitlements` / `Transaction.updates` / `Product.SubscriptionInfo.status(for:)`는
//  watchOS 8.0+ API이고 이 타깃의 최소 버전은 watchOS 10.0이다(SDK 인터페이스로 확인). `Transaction.offer`만 10.2+라
//  그 아래에서는 `offerType`으로 체험을 판별한다. IAP는 별도 entitlement가 필요 없다.
//  ⚠️ 아이폰 앱에서 산 구독이 동반 워치 앱의 StoreKit에 보이는지는 **실기기(TestFlight 샌드박스)에서 확인해야 한다** —
//  시뮬레이터에는 .storekit 구성이 워치 스킴에 없다. v2.2 리뷰 반영 (2026-09-27): 보이지 않는 기기에서 이 검증기는
//  '권한 없음 확정'을 돌려주지만(구독그룹 상태가 빈 배열), 그 확정은 **이 기기에서 유효한 권한을 한 번이라도 직접 본 뒤에만**
//  기록을 바꾼다(WatchEntitlementStore.storeKitSawEntitlementKey 래치). 그 전에는 기록을 두고 폰 재확인을 요청하므로,
//  보이지 않아도 폰 push(백그라운드 재확인 포함)와 14일 유예가 그대로 남는다. 종전 첫 버전은 확정을 무조건 적어,
//  폰이 검증한 결제자를 잠그고(더 새 판정) 기록이 Pro가 아니게 되어 폰 재확인 요청까지 멈췄다.
//
//  규칙은 폰(SubscriptionManager)과 같다: 긍정 결과만 기록을 늘리고, '권한 없음'은 StoreKit 서버가 응답했고 접근을 주는
//  구독 상태가 하나도 없을 때만 확정한다. 확인할 수 없으면 기록을 건드리지 않는다 — 오프라인 유예는 거기서 나온다.
//  다이빙·Ready·복구 창에서는 확인하지 않는다(네트워크·배터리를 쓰지 않고, 결과가 진행 중 다이빙에 영향을 줄 일도 없다).
//

import Foundation
import StoreKit
import SwiftUI

/// 앱 시작·포그라운드 복귀에 권한을 다시 확인한다(워치 StoreKit, 필요하면 폰 재확인 요청).
///   WatchRootView의 본문·수중 자동 마운트 배선을 건드리지 않도록 앱 장면에 따로 붙인다(watchApp.swift).
struct WatchEntitlementRefreshModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear {
                WatchStoreKitEntitlementVerifier.shared.startListeningIfNeeded()
                WatchStoreKitEntitlementVerifier.shared.refresh(reason: "launch")
                WatchConnectivityManager.shared.requestEntitlementRefreshFromPhoneIfNeeded()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                WatchStoreKitEntitlementVerifier.shared.refresh(reason: "foreground")
                WatchConnectivityManager.shared.requestEntitlementRefreshFromPhoneIfNeeded()
            }
    }
}

@MainActor
final class WatchStoreKitEntitlementVerifier {
    static let shared = WatchStoreKitEntitlementVerifier()

    /// 같은 이유로 연달아 확인하지 않는 최소 간격(손목을 올릴 때마다 scenePhase .active가 온다).
    static let minimumRefreshInterval: TimeInterval = 15 * 60

    private var updatesTask: Task<Void, Never>?
    private var inFlight: Task<Void, Never>?
    private var lastRefreshAt: Date?

    private init() {}

    /// 트랜잭션 업데이트(갱신·환불·Ask to Buy 승인)를 앱이 살아 있는 동안 받는다 — 한 번만 시작.
    func startListeningIfNeeded() {
        guard updatesTask == nil else { return }
        updatesTask = Task.detached(priority: .utility) {
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                await MainActor.run {
                    WatchStoreKitEntitlementVerifier.shared.refresh(reason: "transaction update", force: true)
                }
            }
        }
    }

    /// 권한을 다시 확인한다. `force`가 아니면 15분 간격으로 제한하고, 다이빙·Ready·복구 창에서는 건너뛴다.
    func refresh(reason: String, force: Bool = false) {
        guard !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else {
            diveLog("🔐 [entitlement] StoreKit refresh skipped during session (\(reason))")
            return
        }
        let now = Date()
        if !force, let last = lastRefreshAt, now >= last, now.timeIntervalSince(last) < Self.minimumRefreshInterval {
            return
        }
        guard inFlight == nil else { return }
        lastRefreshAt = now
        inFlight = Task { @MainActor in
            let verification = await Self.verify(now: Date())
            WatchConnectivityManager.shared.applyStoreKitVerification(verification, reason: reason)
            self.inFlight = nil
        }
    }

    /// StoreKit 2 확인. 순수 규칙은 WatchStoreKitReducer에 있다.
    private static func verify(now: Date) async -> WatchStoreKitVerification {
        var facts: [WatchStoreKitTransactionFact] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result else { continue }
            let kind: WatchStoreKitTransactionFact.Kind
            switch t.productType {
            case .autoRenewable: kind = .autoRenewable
            case .nonRenewable:  kind = .nonRenewable
            default:             kind = .other
            }
            let isIntro: Bool
            if #available(watchOS 10.2, *) {
                isIntro = t.offer?.type == .introductory
            } else {
                isIntro = t.offerType == .introductory
            }
            var inGrace = false
            if kind == .autoRenewable, let exp = t.expirationDate, exp <= now {
                inGrace = await isInBillingGracePeriod(groupID: t.subscriptionGroupID)
            }
            // v2.2 리뷰 반영: 체험만 자동갱신 여부를 묻는다(자동갱신이 켜진 체험은 유효한 구독 — 오프라인 유예 대상).
            var renews: Bool? = nil
            if kind == .autoRenewable, isIntro {
                renews = await willAutoRenew(groupID: t.subscriptionGroupID)
            }
            facts.append(WatchStoreKitTransactionFact(
                productID: t.productID, kind: kind, purchaseDate: t.purchaseDate,
                expirationDate: t.expirationDate, revoked: t.revocationDate != nil,
                isIntroductoryOffer: isIntro, inBillingGracePeriod: inGrace, willAutoRenew: renews))
        }
        if let best = WatchStoreKitReducer.bestEntitlement(from: facts, now: now) {
            return .entitled(basis: best.basis, expiresAt: best.expiresAt)
        }
        return await storeKitConfirmsNoEntitlement() ? .confirmedNone : .indeterminate
    }

    /// 구독그룹의 서명 확인된 갱신 정보 중 하나라도 자동갱신이 켜져 있으면 true, 확인된 정보가 모두 꺼져 있으면 false,
    ///   상태를 받지 못했거나 서명 확인된 정보가 없으면 nil(= 확인하지 못함 → 체험은 유예 없음).
    private static func willAutoRenew(groupID: String?) async -> Bool? {
        guard let groupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return nil }
        var sawVerified = false
        for status in statuses {
            guard case .verified(let info) = status.renewalInfo else { continue }
            sawVerified = true
            if info.willAutoRenew { return true }
        }
        return sawVerified ? false : nil
    }

    private static func isInBillingGracePeriod(groupID: String?) async -> Bool {
        guard let groupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return false }
        return statuses.contains { $0.state == .inGracePeriod }
    }

    /// 폰 SubscriptionManager.storeKitConfirmsNoEntitlement와 같은 계약: 상품이 로드돼 구독그룹을 알고, 상태 조회가
    ///   throw 없이 돌아왔으며, 접근을 주는 상태(.subscribed/.inGracePeriod/.inBillingRetryPeriod)가 하나도 없을 때만 true.
    ///   하나라도 못 갖추면 false — 불확실하면 결제 사용자 편(기록 불변 → 유예).
    private static func storeKitConfirmsNoEntitlement() async -> Bool {
        let ids = [SubscriptionProduct.yearly.rawValue, SubscriptionProduct.monthly.rawValue]
        guard let products = try? await Product.products(for: ids),
              let groupID = products.compactMap({ $0.subscription?.subscriptionGroupID }).first,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return false }
        let grantsAccess = statuses.contains {
            $0.state == .subscribed || $0.state == .inGracePeriod || $0.state == .inBillingRetryPeriod
        }
        return !grantsAccess
    }
}
