//
//  WatchEntitlement.swift
//  watch Watch App
//
//  v2.2 (2026-09-27, 오너 결정 §14) — 워치는 아이폰 앱이 열렸는지와 무관하게 자기 권한을 판단한다.
//
//  종전: 워치의 '새 다이빙' 게이트(`effectiveIsPro`)는 폰이 보낸 isPro와 **그 시점의 구독 만료**만 알았다.
//  연·월 자동갱신은 만료일에 Apple이 서버에서 갱신하지만, 워치는 폰 앱이 다시 실행돼 새 만료를 보내 줄 때까지 옛
//  만료를 들고 있었다 — 그래서 프로모가 끝난 뒤(2027-01-01 12:00 UTC) 정상 결제자의 워치가 매 갱신일마다
//  "아이폰 앱을 한 번 열 때까지" 새 다이빙을 잠갔다. 거꾸로 프로모 중 폰은 모든 사용자에게 isPro=true·만료 없음을
//  보냈으므로, 프로모가 끝나도 폰을 열지 않은 미구매자의 워치는 계속 열려 있었다(근거를 몰랐다).
//
//  이제 워치는 **마지막 검증 권한**을 스스로 보존한다(WatchEntitlementRecord: 등급·근거·만료·검증 시각·출처).
//    • 출처 ① 워치 자체 StoreKit 2(Transaction.currentEntitlements — watchOS 8+, 이 타깃 최소 10.0)
//    • 출처 ② 폰의 WatchConnectivity push(authState["entitlement"]) — 추가 소스로 유지
//    • 출처 ③ 2.2 이전 캐시(WatchAuthState_isPro/proExpiry) — 첫 실행에 한 번 옮긴다
//  판정(`WatchEntitlementPolicy.newDiveAccess`)은 순수 함수이고, 게이트는 **새 다이빙을 시작하는 지점**에서만 읽는다.
//  진행 중 다이빙·Ready·수중 재부팅 복구는 이 판정과 무관하다(WatchRootView.effectiveAuthorized는 구독을 보지 않는다).
//
//  ⚠️ 기능 접근만 다룬다. 권한에 따라 다이브 엔진의 안전 한계를 바꾸는 것은 오너 재요청 범주(§18)다.
//

import Foundation

// MARK: - 영속 기록

/// 워치가 보존하는 마지막 검증 권한. UserDefaults(`WatchEntitlementStore.recordKey`)에 JSON으로 저장한다.
///   모든 필드는 `decodeIfPresent ?? 기본값`으로 읽는다 — 다음 버전이 필드를 더해도, 모르는 열거 값을 써도
///   기록 전체를 버리지 않는다(버리면 결제자의 워치가 잠긴다).
nonisolated struct WatchEntitlementRecord: Codable, Equatable, Sendable {
    enum Source: String, Codable, Equatable, Sendable {
        /// 워치 자체 StoreKit 2 확인
        case watchStoreKit
        /// 폰 push(2.2 권한 사전 또는 2.2 이전 isPro 키)
        case phone
        /// 2.2 이전 워치 캐시에서 옮긴 값
        case legacyPhoneCache
    }

    var tier: Entitlement
    var basis: EntitlementBasis
    /// 알려진 만료(서버 시각). 과거일 수 있다.
    var expiresAt: Date?
    /// 이 권한이 판정된 시각(워치 StoreKit = 확인 시각, 폰 = 폰의 판정 시각).
    var verifiedAt: Date
    var source: Source
    /// 폰이 StoreKit 확인 없이 **자체 유예**로 유지하던 Pro — verifiedAt을 유효 시점으로 쓰지 않는다.
    var graceAssumed: Bool
    /// v2.2 리뷰 반영 (2026-09-27): `archiveBasic` 기록이 **확정된** '권한 없음'인가 — 이 사용자의 구매를 볼 수 있는
    ///   상점이 종료를 확정했을 때만 참이다(폰 StoreKit 서버 확정·환불 관측, 또는 이 사용자의 권한을 한 번이라도 직접 본
    ///   워치 StoreKit의 확정). 확정되지 않은 '권한 없음'은 기록 자신이 아직 허용하는 Pro를 대체하지 못한다(merge).
    ///   Pro 기록에서는 의미가 없다(항상 false).
    var noneConfirmed: Bool

    init(tier: Entitlement, basis: EntitlementBasis, expiresAt: Date?, verifiedAt: Date,
         source: Source, graceAssumed: Bool = false, noneConfirmed: Bool = false) {
        self.tier = tier
        self.basis = basis
        self.expiresAt = expiresAt
        self.verifiedAt = verifiedAt
        self.source = source
        self.graceAssumed = graceAssumed
        self.noneConfirmed = noneConfirmed
    }

    private enum CodingKeys: String, CodingKey {
        case tier, basis, expiresAt, verifiedAt, source, graceAssumed, noneConfirmed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 열거 값은 문자열로 읽고 모르면 기본값 — 다음 버전이 새 근거를 써도 기록 전체가 사라지지 않게.
        let tierRaw = try c.decodeIfPresent(String.self, forKey: .tier)
        tier = tierRaw.flatMap(Entitlement.init(rawValue:)) ?? .archiveBasic
        let basisRaw = try c.decodeIfPresent(String.self, forKey: .basis)
        basis = basisRaw.flatMap(EntitlementBasis.init(rawValue:)) ?? .legacyUnknown
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        verifiedAt = try c.decodeIfPresent(Date.self, forKey: .verifiedAt) ?? .distantPast
        let sourceRaw = try c.decodeIfPresent(String.self, forKey: .source)
        source = sourceRaw.flatMap(Source.init(rawValue:)) ?? .legacyPhoneCache
        graceAssumed = try c.decodeIfPresent(Bool.self, forKey: .graceAssumed) ?? false
        // v2.2 리뷰 반영: 이 필드가 없던 기록(첫 2.2 빌드)은 확정되지 않은 것으로 읽는다.
        noneConfirmed = try c.decodeIfPresent(Bool.self, forKey: .noneConfirmed) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tier.rawValue, forKey: .tier)
        try c.encode(basis.rawValue, forKey: .basis)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encode(verifiedAt, forKey: .verifiedAt)
        try c.encode(source.rawValue, forKey: .source)
        try c.encode(graceAssumed, forKey: .graceAssumed)
        try c.encode(noneConfirmed, forKey: .noneConfirmed)
    }
}

// MARK: - 판정

nonisolated enum WatchEntitlementPolicy {
    /// **오프라인 유예 14일** — 유효했던 자동갱신 구독의 검증이 일시적으로 불가능할 때 새 다이빙을 계속 허용하는 상한.
    ///   근거: ① 워치에는 자기 네트워크가 없다 — 리브어보드·원격지 트립에서는 폰도 오프라인이라 StoreKit이 갱신
    ///   트랜잭션을 받아오지 못한다. 일반적인 리브어보드는 7–14일이라, 갱신일이 트립 첫날이어도 끝까지 덮으려면 14일이
    ///   필요하다. ② Apple의 Billing Grace Period 최대치(16일)보다 짧아 Apple 자신의 갱신 허용 범위 안에 있다.
    ///   ③ 폰의 7일(`SubscriptionManager.offlineGraceWindow`)보다 긴 이유: 폰에서 잠기는 것은 AI 리포트 같은 비안전
    ///   기능이지만, 워치가 트립 중간에 잠기면 다이버는 백업 컴퓨터로 옮겨 가고 워치의 반복 다이빙 조직·비행금지
    ///   이력이 끊긴다 — 거짓 잠금의 비용이 훨씬 크다. ④ 상한이 있다: 온라인이 되는 순간 StoreKit이 종료를 확정하면
    ///   (환불·해지 만료) 즉시 끝나고, 1일권·자동갱신이 꺼진(또는 확인하지 못한) 체험·프로모에는 적용하지 않는다.
    ///   v2.2 리뷰 반영 (2026-09-27): 폰이 **확정하지 못한** '권한 없음'(폰 자신의 7일 유예가 끝났을 뿐인 push)은 이 유예를
    ///   끊지 못한다(`merge`) — 끊을 수 있게 두면 워치의 실제 유예는 폰과 같은 7일이 되고, 위 ①의 근거가 무너진다.
    ///   자동갱신이 켜진 체험(`.trialAutoRenewing`)은 유효한 구독이라 같은 유예를 받는다.
    static let offlineGraceWindow: TimeInterval = 14 * 24 * 60 * 60

    /// 폰·워치 시계 차이 허용치 — 이보다 미래로 찍힌 판정 시각은 수신 시 '지금 + 허용치'로 자른다
    ///   (RemoteWipeAcceptance.maximumFutureSkew와 같은 값). 미래 판정이 병합에서 영원히 이기지 못하게 한다.
    static let clockSkewTolerance: TimeInterval = 5 * 60

    /// 폰에 재확인을 요청하는 간격(워치가 만료를 지났거나 24시간 안에 다가올 때만, 폰이 닿을 때만).
    static let phoneRefreshRequestInterval: TimeInterval = 6 * 60 * 60
    /// 만료 이만큼 전부터 폰 재확인을 요청한다.
    static let phoneRefreshLeadTime: TimeInterval = 24 * 60 * 60

    enum Allowance: Equatable, Sendable {
        /// 무료 프로모션 기간
        case promo
        /// 알려진 유효 기간 안
        case verified
        /// 유효했던 자동갱신의 검증이 불가능한 동안의 유예 — `until`까지
        case offlineGrace(until: Date)
    }

    enum LockReason: Equatable, Sendable {
        /// 한 번도 권한을 확인한 적 없음(폰 push도, 워치 StoreKit 확인도 없음)
        case neverVerified
        /// 기록이 권한 없음이다(폰 판정·워치 StoreKit의 권위 있는 확정·2.1 캐시의 isPro=false)
        case notEntitled
        /// 유효 기간과 (해당하면) 유예가 모두 지남
        case expired
        /// 프로모에서 온 권한인데 프로모가 끝남 — 구독이 아니므로 유예 없음
        case promoEnded
    }

    enum Access: Equatable, Sendable {
        case allowed(Allowance)
        case locked(LockReason)

        /// 권한 모델 위에서의 등급 — 허용 = Pro, 잠김 = 기본 보관함.
        var entitlementAccess: EntitlementAccess {
            if case .allowed = self { return .pro }
            return .archiveBasic
        }

        /// v2.2 리뷰 반영 (2026-09-27): 새 다이빙은 기능 명세(`EntitlementFeature.watchNewDive`)의 등급을 거쳐 판정한다 —
        ///   종전엔 이 명세를 읽는 곳이 없어, 명세에서 등급을 바꿔도 워치 게이트에는 아무 효과가 없었다.
        var permitsNewDive: Bool {
            EntitlementGate.allows(.watchNewDive, access: entitlementAccess)
        }
    }

    /// 오프라인 유예를 받을 수 있는 근거 — 갱신이 서버에서 일어나 기기가 모를 수 있는 것만.
    static func isGraceEligible(_ basis: EntitlementBasis) -> Bool {
        switch basis {
        case .autoRenewable, .trialAutoRenewing, .legacyUnknown: return true
        case .none, .promo, .trial, .dayPass: return false
        }
    }

    /// 이 기록이 유효하다고 **알려진** 마지막 시각.
    ///   • 자동갱신(StoreKit 확인): 만료와 판정 시각 중 늦은 쪽 — 판정 시점에 Pro였다는 것 자체가 사실이다
    ///     (Apple Billing Grace Period 중인 구독은 만료가 과거인데도 currentEntitlements에 남는다).
    ///   • 폰의 추정(graceAssumed)·1일권·체험(자동갱신 꺼짐/미확인): 만료까지만 — 판정 시각으로 늘리지 않는다(유예 위에
    ///     유예가 겹치지 않게, 1일권의 끝은 확정이라).
    ///   • 자동갱신이 켜진 체험: 자동갱신과 같다(판정 시점에 유효했다는 사실).
    ///   • 프로모: 프로모 종료 시각.
    static func knownValidUntil(_ record: WatchEntitlementRecord, promoEnd: Date) -> Date? {
        guard record.tier == .pro else { return nil }
        switch record.basis {
        case .none:
            return nil
        case .promo:
            return promoEnd
        case .dayPass, .trial:
            return record.expiresAt ?? record.verifiedAt
        case .autoRenewable, .trialAutoRenewing, .legacyUnknown:
            let expiry = record.expiresAt ?? record.verifiedAt
            return record.graceAssumed ? expiry : max(expiry, record.verifiedAt)
        }
    }

    /// 새 다이빙을 시작해도 되는가. **진행 중 다이빙·Ready·복구에는 쓰지 않는다** — 호출부는 새 다이빙 진입점뿐이다.
    static func newDiveAccess(record: WatchEntitlementRecord?, promoActive: Bool,
                              promoEnd: Date, now: Date) -> Access {
        if promoActive { return .allowed(.promo) }
        guard let record else { return .locked(.neverVerified) }
        guard record.tier == .pro, let validUntil = knownValidUntil(record, promoEnd: promoEnd) else {
            return .locked(.notEntitled)
        }
        if now < validUntil { return .allowed(.verified) }
        if record.basis == .promo { return .locked(.promoEnded) }
        if isGraceEligible(record.basis) {
            let graceEnd = validUntil.addingTimeInterval(offlineGraceWindow)
            if now < graceEnd { return .allowed(.offlineGrace(until: graceEnd)) }
        }
        return .locked(.expired)
    }

    /// 두 판정을 합친다.
    ///   • 둘 다 Pro: 더 늦게까지 유효하다고 알려진 쪽(같으면 더 새 판정). 서로 다른 출처가 각자 아는 서명된 만료 중
    ///     긴 것이 사실이다 — 오프라인 폰의 옛 앵커가 워치 StoreKit이 받아 온 갱신을 되돌리지 못한다.
    ///     단, 프로모 근거는 구매 근거를 대신하지 않는다 — 프로모 중에는 `promoActive`가 이미 허용하므로 프로모 기록이
    ///     더할 정보가 없고, 프로모가 끝나면 무의미해진다. 오프라인으로 앱을 켠 체험 사용자의 폰이 `.promo`를 보내도
    ///     워치가 들고 있던 구매 기록이 남는다.
    ///     ⚠️ 알려진 한계(구매 방향 누수, 안전 영향 없음): 이 규칙은 판정 시각을 보지 않으므로, 긴 상품(연간)이 환불된 직후
    ///     짧은 Pro(1일권)를 사면 워치는 1일권이 끝나고 폰이 **확정된** '권한 없음'을 보낼 때까지 연간 기록을 유지한다.
    ///     환불을 Pro 판정에 싣는 형식이 없어서다(폰은 유효 권한을 확인하는 순간 환불 표시를 지운다).
    ///   • 확정되지 않은 '권한 없음'(v2.2 리뷰 반영): 현재 기록이 **그 자체로 아직 새 다이빙을 허용하면**(유효 기간 안, 또는
    ///     유예 대상의 14일 유예 안) 대체하지 못한다. 폰은 자기 7일 유예가 끝나면 StoreKit 확정 없이 '권한 없음'을 새 판정
    ///     시각으로 보내고, 워치의 폰 재확인 요청이 바로 그 push를 만든다 — 그대로 이기게 두면 워치 유예가 7일로 줄어든다.
    ///     확정된 '권한 없음'(StoreKit 서버 확정·환불)은 아래 규칙대로 새 판정이 이긴다.
    ///   • 그 밖(Pro ↔ 권한 없음, 권한 없음끼리): 더 새 판정. 환불·해지는 '권한 없음'의 새 판정으로 들어와 이긴다.
    ///     같은 시각이면 Pro(결제 사용자 편).
    static func merge(current: WatchEntitlementRecord?, incoming: WatchEntitlementRecord,
                      promoEnd: Date, now: Date) -> WatchEntitlementRecord {
        guard let current else { return incoming }
        if current.tier == .pro && incoming.tier == .pro {
            if (current.basis == .promo) != (incoming.basis == .promo) {
                return current.basis == .promo ? incoming : current
            }
            let a = knownValidUntil(current, promoEnd: promoEnd) ?? .distantPast
            let b = knownValidUntil(incoming, promoEnd: promoEnd) ?? .distantPast
            if b != a { return b > a ? incoming : current }
            return incoming.verifiedAt >= current.verifiedAt ? incoming : current
        }
        if current.tier == .pro, incoming.tier != .pro, !incoming.noneConfirmed,
           newDiveAccess(record: current, promoActive: false, promoEnd: promoEnd, now: now).permitsNewDive {
            return current
        }
        if incoming.verifiedAt != current.verifiedAt {
            return incoming.verifiedAt > current.verifiedAt ? incoming : current
        }
        return incoming.tier == .pro ? incoming : current
    }

    /// 수신한 판정의 시각을 정리한다 — 미래로 찍힌 판정(시계가 앞선 폰)은 '지금 + 허용치'로 자른다.
    static func clampedToNow(_ record: WatchEntitlementRecord, now: Date) -> WatchEntitlementRecord {
        var r = record
        let limit = now.addingTimeInterval(clockSkewTolerance)
        if r.verifiedAt > limit { r.verifiedAt = limit }
        return r
    }

    /// 폰의 2.2 권한 사전 → 기록. '권한 없음 확정'은 archiveBasic 판정에만 싣는다.
    static func record(fromPhone wire: EntitlementWire, now: Date) -> WatchEntitlementRecord {
        clampedToNow(WatchEntitlementRecord(tier: wire.tier, basis: wire.basis, expiresAt: wire.expiresAt,
                                            verifiedAt: wire.verifiedAt, source: .phone,
                                            graceAssumed: wire.graceAssumed,
                                            noneConfirmed: wire.tier == .archiveBasic && wire.noneConfirmed),
                     now: now)
    }

    /// 폰에 재확인을 요청할 때인가 — 프로모가 아니고, 기록이 Pro인데 유효 기간이 지났거나 24시간 안에 끝나며,
    ///   마지막 요청 뒤 6시간이 지났을 때. (폰이 닿는지는 호출부가 본다.) 폰은 백그라운드에서 깨어나 StoreKit을 다시
    ///   확인하고 새 판정을 보낸다 — 사용자가 폰 앱을 열 필요가 없다.
    ///   v2.2 리뷰 반영: 워치 StoreKit이 '권한 없음'을 확정했는데 권위가 없어 Pro 기록을 바꾸지 않은 경우
    ///   (`storeKitDisagrees`)에는 만료가 멀어도 묻는다 — 두 출처가 엇갈리면 폰이 다시 판정한다(같은 6시간 간격).
    ///   v2.2 리뷰 반영: 프로모 중에는 모두 허용되므로 묻지 않되, **프로모 근거 기록**만은 프로모가 끝나기 24시간 전부터
    ///   묻는다 — 2.1 캐시에서 프로모로 옮겨진 실제 결제자(결제 유예 중 만료 없이 받은 push)가 잠기기 전에 구매 판정을 받아
    ///   두게. 프로모 중의 엇갈림(`storeKitDisagrees`)은 쓰지 않는다 — 미구매자 전원이 6시간마다 폰을 깨우게 된다.
    static func shouldRequestPhoneRefresh(record: WatchEntitlementRecord?, promoActive: Bool, promoEnd: Date,
                                          now: Date, lastRequestAt: Date?,
                                          storeKitDisagrees: Bool) -> Bool {
        guard let record, record.tier == .pro,
              let validUntil = knownValidUntil(record, promoEnd: promoEnd) else { return false }
        let nearEnd = now >= validUntil.addingTimeInterval(-phoneRefreshLeadTime)
        if promoActive {
            guard record.basis == .promo, nearEnd else { return false }
        } else {
            guard storeKitDisagrees || nearEnd else { return false }
        }
        if let last = lastRequestAt, now >= last, now.timeIntervalSince(last) < phoneRefreshRequestInterval {
            return false
        }
        return true
    }
}

// MARK: - 워치 StoreKit 확인 결과(순수 축약)

/// StoreKit 트랜잭션에서 판정에 필요한 사실만 뽑은 값 — 축약 로직을 StoreKit 없이 테스트하기 위해서다.
nonisolated struct WatchStoreKitTransactionFact: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case autoRenewable, nonRenewable, other }
    var productID: String
    var kind: Kind
    var purchaseDate: Date
    var expirationDate: Date?
    var revoked: Bool
    var isIntroductoryOffer: Bool
    /// 만료가 지난 자동갱신에 대해서만 의미가 있다 — 구독그룹이 Billing Grace Period 중인가.
    var inBillingGracePeriod: Bool
    /// v2.2 리뷰 반영 (2026-09-27): 자동갱신의 `RenewalInfo.willAutoRenew`(서명 확인된 값). nil = 확인하지 못함.
    ///   체험이 자동갱신 중인지 가르는 데만 쓴다(`.trialAutoRenewing`).
    var willAutoRenew: Bool? = nil
}

nonisolated enum WatchStoreKitVerification: Equatable, Sendable {
    /// 유효한 권한을 확인했다
    case entitled(basis: EntitlementBasis, expiresAt: Date?)
    /// StoreKit 서버가 권한 없음을 **확정**했다(응답 가용 + 접근을 주는 구독 상태 없음)
    case confirmedNone
    /// 확인할 수 없다(오프라인·StoreKit 장애·상품 미로드) — 기록을 바꾸지 않는다
    case indeterminate
}

nonisolated enum WatchStoreKitReducer {
    /// 폰 SubscriptionManager.performEntitlementStatusCheck와 같은 규칙: 자동갱신은 만료가 미래이거나 Billing Grace
    ///   Period 중일 때, 1일권은 구매 + 24h가 미래일 때 유효. 환불·취소된 트랜잭션은 무시. 자동갱신이 1일권보다 우선하고,
    ///   같은 종류끼리는 늦게 끝나는 쪽. 체험은 자동갱신이 켜졌다고 **확인됐을 때만** `.trialAutoRenewing`(유예 대상).
    static func bestEntitlement(from facts: [WatchStoreKitTransactionFact],
                                now: Date) -> (basis: EntitlementBasis, expiresAt: Date?)? {
        var bestRecurring: (exp: Date, trial: Bool, renews: Bool)?
        var bestDayPass: Date?
        for f in facts where !f.revoked {
            switch f.kind {
            case .autoRenewable:
                let exp = f.expirationDate ?? .distantFuture
                guard exp > now || f.inBillingGracePeriod else { continue }
                if bestRecurring == nil || exp > bestRecurring!.exp {
                    bestRecurring = (exp, f.isIntroductoryOffer, f.willAutoRenew == true)
                }
            case .nonRenewable where f.productID == SubscriptionProduct.daily.rawValue:
                let hard = f.purchaseDate.addingTimeInterval(SubscriptionProduct.dayPassDuration)
                if hard > now, hard > (bestDayPass ?? .distantPast) { bestDayPass = hard }
            default:
                continue
            }
        }
        if let r = bestRecurring {
            let basis: EntitlementBasis = r.trial ? (r.renews ? .trialAutoRenewing : .trial) : .autoRenewable
            return (basis, r.exp == .distantFuture ? nil : r.exp)
        }
        if let d = bestDayPass { return (.dayPass, d) }
        return nil
    }

    /// 확인 결과 → 적용할 기록. `indeterminate`는 nil(기록 불변 — 유예가 여기서 나온다).
    ///   v2.2 리뷰 반영 (2026-09-27): `confirmedNone`은 **권위가 있을 때만** 기록이 된다 — 워치 StoreKit이 이 기기에서
    ///   유효한 권한을 한 번이라도 직접 봤을 때(`noneIsAuthoritative`, WatchEntitlementStore 래치). 아이폰에서 산 구독이
    ///   동반 워치 앱의 StoreKit에 보이지 않는 기기라면, 그 '확정'은 "이 상점은 그 구매를 모른다"일 뿐이다 — 그대로 적으면
    ///   폰이 검증한 결제자가 잠기고(더 새 판정이 이긴다), 기록이 Pro가 아니게 되어 폰 재확인 요청도 멈춘다.
    ///   권위 없는 확정은 nil(기록 불변)이고, 호출부가 폰 재확인을 요청한다.
    static func record(from verification: WatchStoreKitVerification, now: Date,
                       noneIsAuthoritative: Bool) -> WatchEntitlementRecord? {
        switch verification {
        case .entitled(let basis, let expiresAt):
            return WatchEntitlementRecord(tier: .pro, basis: basis, expiresAt: expiresAt,
                                          verifiedAt: now, source: .watchStoreKit)
        case .confirmedNone:
            guard noneIsAuthoritative else { return nil }
            return WatchEntitlementRecord(tier: .archiveBasic, basis: .none, expiresAt: nil,
                                          verifiedAt: now, source: .watchStoreKit, noneConfirmed: true)
        case .indeterminate:
            return nil
        }
    }
}
