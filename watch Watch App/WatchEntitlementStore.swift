//
//  WatchEntitlementStore.swift
//  watch Watch App
//
//  v2.2 (2026-09-27, 오너 결정 §14) — 워치 권한 기록의 영속과 2.2 이전 형식 이관.
//
//  2.1까지 워치는 폰이 보낸 `WatchAuthState_isPro`/`WatchAuthState_proExpiry`(+ 적용 시각
//  `WatchAuthState_lastAppliedAt`)만 들고 있었다. 새 기록(`WatchEntitlement.record.v1`)이 없으면 이 세 값에서 **한 번**
//  옮긴다 — 기존 키는 지우지 않는다(2.2 이전 폰과의 호환을 위해 WatchConnectivityManager가 계속 갱신한다).
//  2.2 이전 폰이 보내는 isPro 키도 같은 규칙(`legacyRecord`)으로 기록이 된다.
//

import Foundation

extension WatchEntitlementPolicy {
    /// 2.2 이전 형식(isPro + 미래 만료만) → 기록. 폰 push와 첫 실행 이관이 함께 쓴다.
    ///   • isPro=false → 권한 없음.
    ///   • isPro=true + 만료 → 근거를 모르는 구매(`legacyUnknown`, 결제자 편으로 유예 대상).
    ///   • isPro=true + 만료 없음 → **프로모**로 본다. 2.1까지의 폰은 프로모 중 구매하지 않은 모든 사용자에게 이렇게
    ///     보냈다(구매자는 미래 만료가 함께 왔다). 프로모가 끝나면 이 근거는 유예 없이 끝나고, 결제자는 워치 StoreKit이나
    ///     폰의 새 push가 다시 확인한다.
    ///     ⚠️ 알려진 한계(리뷰 반영, 2026-09-27): 2.1 폰은 Apple 결제 유예·앱 오프라인 유예 중인 **실제 결제자**에게도 과거
    ///     만료를 빼고 보냈다(watch-expiry-clear). 그 결제자의 마지막 2.1 push가 유예 중이었다면 여기서 프로모로 분류된다.
    ///     `.legacyUnknown`으로 두지 않는 이유: 흔한 경우(프로모 중 미구매자 전원)를 프로모 종료 순간 '구독 만료'로 안내하게
    ///     된다. 대신 프로모 근거 기록은 프로모 종료 24시간 전부터(종료 뒤에도) 6시간 간격으로 폰 재확인을 요청하고
    ///     (shouldRequestPhoneRefresh), 폰의 구매 판정은 판정 시각과 무관하게 프로모 기록을 대체한다(merge) — 종료 전에
    ///     폰이 닿으면 잠기지 않고, 못 닿았으면 폰이 닿는 첫 포그라운드에서 풀린다.
    ///     2.2 폰이 한 번이라도 실행되면 새 권한 사전이 그 전에 덮는다. 테스트가 이 경로를 고정한다.
    ///   • isPro=false → 확정되지 않은 '권한 없음'(2.1 폰도 자기 유예가 끝나면 이렇게 보냈다) — 유효한 기록을 끊지 못한다.
    static func legacyRecord(isPro: Bool, proExpiry: Date?, appliedAt: Date,
                             source: WatchEntitlementRecord.Source, now: Date) -> WatchEntitlementRecord {
        let r: WatchEntitlementRecord
        if !isPro {
            r = WatchEntitlementRecord(tier: .archiveBasic, basis: .none, expiresAt: nil,
                                       verifiedAt: appliedAt, source: source, noneConfirmed: false)
        } else if let proExpiry {
            r = WatchEntitlementRecord(tier: .pro, basis: .legacyUnknown, expiresAt: proExpiry,
                                       verifiedAt: appliedAt, source: source)
        } else {
            r = WatchEntitlementRecord(tier: .pro, basis: .promo, expiresAt: nil,
                                       verifiedAt: appliedAt, source: source)
        }
        return clampedToNow(r, now: now)
    }
}

// MARK: - 영속

nonisolated enum WatchEntitlementStore {
    /// 영속 키 — 원격 계정 삭제 목록(WatchConnectivityManager.performRemoteWipe)에 들어 있다.
    static let recordKey = "WatchEntitlement.record.v1"
    /// 2.2 이전 워치 캐시 키(읽기 전용 이관 원본 — 기존 키는 그대로 두고 계속 갱신한다)
    static let legacyIsProKey = "WatchAuthState_isPro"
    static let legacyProExpiryKey = "WatchAuthState_proExpiry"
    static let legacyAppliedAtKey = "WatchAuthState_lastAppliedAt"
    /// v2.2 리뷰 반영 (2026-09-27): 워치 StoreKit이 이 기기에서 **한 번이라도** 유효한 권한을 직접 봤는가(단방향 래치).
    ///   아이폰에서 산 구독이 동반 워치 앱의 StoreKit에 보이는지는 실기기 미확인이다. 보이지 않는 기기에서 워치 StoreKit의
    ///   '권한 없음 확정'은 "이 상점은 그 구매를 모른다"일 뿐이라, 래치가 선 뒤에만 기록을 바꿀 권위를 갖는다.
    ///   원격 계정 삭제 목록에 들어 있다(권한 기록과 같은 수명).
    ///
    ///   ⚠️ 권한 기록(`recordKey`)과 이 래치는 **첫 실행 퍼지 목록(WatchSettingsManager.purgeLegacySessionKeys)에 일부러
    ///   넣지 않는다.** ① 대체 대상인 2.1 캐시(`WatchAuthState_*`)도 그 목록에 없다 — 기록만 지우면 `load()`가 남은 옛
    ///   캐시에서 (더 부정확한) 기록을 다시 옮긴다. ② 백업 복원은 같은 사용자의 워치다 — 지우면 복원된 결제자가 재검증
    ///   전까지 잠긴다. ③ 안전 상태(조직·비행금지·세션)가 아니다. 계정 삭제는 원격 소거 목록이 지운다.
    ///   WatchEntitlementPolicyTests가 이 선택을 고정한다(퍼지 목록 추가는 옛 캐시 키와 함께여야 한다).
    static let storeKitSawEntitlementKey = "WatchEntitlement.storeKitSawEntitlement.v1"

    static func storeKitHasSeenEntitlement(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: storeKitSawEntitlementKey)
    }

    static func markStoreKitSawEntitlement(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: storeKitSawEntitlementKey)
    }

    static func decode(_ data: Data) -> WatchEntitlementRecord? {
        try? JSONDecoder().decode(WatchEntitlementRecord.self, from: data)
    }

    static func encode(_ record: WatchEntitlementRecord) -> Data? {
        try? JSONEncoder().encode(record)
    }

    /// 저장된 기록을 읽는다. 없으면 2.2 이전 캐시에서 한 번 옮긴다(옮긴 값은 바로 저장).
    static func load(defaults: UserDefaults = .standard, now: Date = Date()) -> WatchEntitlementRecord? {
        if let data = defaults.data(forKey: recordKey), let record = decode(data) { return record }
        guard defaults.object(forKey: legacyIsProKey) != nil else { return nil }
        let isPro = defaults.bool(forKey: legacyIsProKey)
        var expiry: Date?
        if defaults.object(forKey: legacyProExpiryKey) != nil {
            let exp = defaults.double(forKey: legacyProExpiryKey)
            expiry = exp > 0 ? Date(timeIntervalSince1970: exp) : nil
        }
        let applied = defaults.double(forKey: legacyAppliedAtKey)
        let appliedAt = applied > 0 ? Date(timeIntervalSince1970: applied) : .distantPast
        let migrated = WatchEntitlementPolicy.legacyRecord(isPro: isPro, proExpiry: expiry, appliedAt: appliedAt,
                                                           source: .legacyPhoneCache, now: now)
        save(migrated, defaults: defaults)
        return migrated
    }

    static func save(_ record: WatchEntitlementRecord?, defaults: UserDefaults = .standard) {
        if let record, let data = encode(record) {
            defaults.set(data, forKey: recordKey)
        } else {
            defaults.removeObject(forKey: recordKey)
        }
    }
}
