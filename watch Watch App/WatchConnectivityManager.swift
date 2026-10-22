//
//  WatchConnectivityManager.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import Foundation
import WatchConnectivity
import Combine

// MARK: - Remote wipe wire contract

/// iPhone 계정 삭제 명령. raw Sign in with Apple ID 대신 app-salted SHA-256 owner token만 전송한다.
nonisolated struct RemoteWipeCommand: Equatable {
    let commandID: UUID
    let ownerToken: String
    let issuedAt: TimeInterval

    init?(message: [String: Any]) {
        guard (message["type"] as? String) == "wipeAllData",
              let idString = message["commandID"] as? String,
              let commandID = UUID(uuidString: idString),
              let ownerToken = message["ownerToken"] as? String,
              ownerToken.count == 64,
              ownerToken.allSatisfy({ "0123456789abcdef".contains($0) }),
              let issuedAt = message["issuedAt"] as? TimeInterval,
              issuedAt.isFinite, issuedAt > 0 else { return nil }
        self.commandID = commandID
        self.ownerToken = ownerToken
        self.issuedAt = issuedAt
    }

    /// v2.0.1: 보류용 영속 형태 — `init?(message:)` 가 그대로 되살린다(프로퍼티 리스트 타입만).
    var persistedMessage: [String: Any] {
        ["type": "wipeAllData", "commandID": commandID.uuidString, "ownerToken": ownerToken, "issuedAt": issuedAt]
    }
}

nonisolated enum RemoteWipeDecision: Equatable {
    case accept
    case duplicate
    case stale
    case ownerMismatch
    case predatesOwnerActivation
    case futureDated
}

/// sendMessage + transferUserInfo 이중 도착과 새 계정 로그인 후의 지연 복제를 차단하는 순수 판정기.
nonisolated enum RemoteWipeAcceptance {
    static let maximumFutureSkew: TimeInterval = 5 * 60

    static func evaluate(command: RemoteWipeCommand,
                         currentOwnerToken: String?,
                         ownerActivatedAt: TimeInterval,
                         lastProcessedAt: TimeInterval,
                         processedCommandIDs: Set<UUID>,
                         now: TimeInterval = Date().timeIntervalSince1970) -> RemoteWipeDecision {
        if processedCommandIDs.contains(command.commandID) { return .duplicate }
        if command.issuedAt <= lastProcessedAt { return .stale }
        if command.issuedAt > now + maximumFutureSkew { return .futureDated }
        if let currentOwnerToken, currentOwnerToken != command.ownerToken { return .ownerMismatch }
        if currentOwnerToken != nil && command.issuedAt < ownerActivatedAt { return .predatesOwnerActivation }
        return .accept
    }
}

/// Apple Watch와 iPhone 간 데이터 동기화 관리
final class WatchConnectivityManager: NSObject, ObservableObject {
    
    static let shared = WatchConnectivityManager()
    
    // MARK: - Published Properties
    
    @Published var isReachable: Bool = false
    @Published var isPaired: Bool = false
    @Published var isWatchAppInstalled: Bool = false
    
    // 인증/구독 상태 (iPhone에서 수신)
    @Published var isSignedInOnPhone: Bool = false
    @Published var isProOnPhone: Bool = false

    // watch-sub-cache-expiry: iPhone이 push한 구독 만료시각(연/월 expirationDate 또는 1일권 dayPassExpiry).
    //   nil = 만료시각 미수신(만료 없음으로 보지 않음 — 보수적으로 push된 isProOnPhone만 따른다).
    @Published var proExpiryOnPhone: Date? = nil

    /// v2.2 (2026-09-27, 오너 결정 §14): 워치가 스스로 보존하는 마지막 검증 권한(등급·근거·만료·검증 시각·출처).
    ///   출처는 워치 자체 StoreKit, 폰 push, 2.2 이전 캐시 이관 — 병합 규칙은 WatchEntitlementPolicy.merge.
    @Published private(set) var entitlementRecord: WatchEntitlementRecord? = nil
    /// 폰에 마지막으로 재확인을 요청한 시각(메모리 전용 — 재실행 후 한 번 더 요청해도 무해하다).
    private var lastPhoneEntitlementRequestAt: Date?
    /// v2.2 리뷰 반영: 워치 StoreKit이 '권한 없음'을 확정했지만 권위가 없어(이 기기에서 권한을 직접 본 적 없음) Pro 기록을
    ///   바꾸지 않았다 — 두 출처가 엇갈리므로 폰 재확인을 만료와 무관하게 요청한다. 메모리 전용(다음 확인이 다시 정한다).
    private var watchStoreKitDisagreesWithRecord = false

    /// 새 다이빙 시작 판정 — 순수 정책(WatchEntitlementPolicy.newDiveAccess)에 현재 기록과 시각을 넣은 값.
    var newDiveAccess: WatchEntitlementPolicy.Access {
        WatchEntitlementPolicy.newDiveAccess(record: entitlementRecord,
                                             promoActive: PromoConfig.isFreeActive,
                                             promoEnd: PromoConfig.promoFreeUntil,
                                             now: Date())
    }

    /// watch-sub-cache-expiry: 새 다이빙 게이트용 유효 Pro 판정.
    ///   ⚠️ 진행 중 다이빙엔 영향 없음 — WatchRootView 게이트는 '새 다이빙 시작' 지점에만 이 값을 본다.
    /// v1.1.4 (2026-06): 무료 프로모 기간엔 워치가 '스탠드얼론'(폰 미연결/미동기화)이어도 전 기능 개방 — PromoConfig
    ///   (이 파일과 함께 컴파일되는 SubscriptionManager.swift의 #if 밖 enum)로 판정한다(newDiveAccess 첫 줄).
    /// v2.2 (2026-09-27, 오너 결정 §14): 폰이 보낸 isPro·만료만 보던 판정을 워치 자체 권한 기록으로 바꿨다.
    ///   종전엔 자동갱신 구독이 갱신된 뒤에도 폰 앱이 다시 실행될 때까지 옛 만료가 남아 새 다이빙이 잠겼다. 이제는
    ///   워치 StoreKit이 갱신을 직접 보고, 검증할 수 없는 동안에는 유효했던 자동갱신 구독에 14일 유예를 준다.
    var effectiveIsPro: Bool {
        newDiveAccess.permitsNewDive
    }

    /// 판정 하나를 기록에 합치고 영속한다(병합·시계 보정은 순수 정책).
    func applyEntitlement(_ incoming: WatchEntitlementRecord, now: Date = Date()) {
        let clamped = WatchEntitlementPolicy.clampedToNow(incoming, now: now)
        let merged = WatchEntitlementPolicy.merge(current: entitlementRecord, incoming: clamped,
                                                  promoEnd: PromoConfig.promoFreeUntil, now: now)
        guard merged != entitlementRecord else { return }
        entitlementRecord = merged
        WatchEntitlementStore.save(merged)
        diveLog("🔐 [entitlement] \(merged.source.rawValue): tier=\(merged.tier.rawValue) basis=\(merged.basis.rawValue) expires=\(merged.expiresAt?.description ?? "nil")")
    }

    /// 워치 StoreKit 확인 결과 적용 — 확인 불가(indeterminate)는 기록을 바꾸지 않는다(유예가 여기서 나온다).
    /// v2.2 리뷰 반영 (2026-09-27): '권한 없음 확정'은 워치 StoreKit이 이 기기에서 유효한 권한을 한 번이라도 직접 봤을 때만
    ///   기록을 바꾼다(WatchEntitlementStore 래치). 아이폰 구매가 워치 StoreKit에 보이지 않는 기기에서는 그 확정이 폰이
    ///   검증한 결제자를 잠그고 폰 재확인까지 멈췄다 — 이제는 기록을 두고 폰에 다시 묻는다.
    func applyStoreKitVerification(_ verification: WatchStoreKitVerification, reason: String) {
        if case .entitled = verification {
            WatchEntitlementStore.markStoreKitSawEntitlement()
            watchStoreKitDisagreesWithRecord = false
        }
        let authoritative = WatchEntitlementStore.storeKitHasSeenEntitlement()
        guard let record = WatchStoreKitReducer.record(from: verification, now: Date(),
                                                       noneIsAuthoritative: authoritative) else {
            if verification == .confirmedNone {
                watchStoreKitDisagreesWithRecord = entitlementRecord?.tier == .pro
                diveLog("🔐 [entitlement] StoreKit reports none but has never seen this user's entitlement on this watch (\(reason)) — keeping record, asking iPhone")
            } else {
                diveLog("🔐 [entitlement] StoreKit indeterminate (\(reason)) — keeping last verified record")
            }
            requestEntitlementRefreshFromPhoneIfNeeded()
            return
        }
        if verification == .confirmedNone { watchStoreKitDisagreesWithRecord = false }
        applyEntitlement(record)
    }

    /// 기록이 만료를 지났거나 24시간 안에 끝나면(프로모 중엔 프로모 근거 기록만) 폰에 재확인을 요청한다 — 폰 앱은 백그라운드에서 깨어나
    ///   StoreKit을 다시 확인하고 새 판정을 보낸다(DiveComputer/WatchConnectivityManager.refreshEntitlementForWatchInBackground).
    ///   사용자가 폰 앱을 열 필요가 없다. 6시간 간격, 폰이 닿을 때만, 다이빙·Ready·복구 창에서는 보내지 않는다.
    func requestEntitlementRefreshFromPhoneIfNeeded(now: Date = Date()) {
        guard WatchEntitlementPolicy.shouldRequestPhoneRefresh(record: entitlementRecord,
                                                               promoActive: PromoConfig.isFreeActive,
                                                               promoEnd: PromoConfig.promoFreeUntil,
                                                               now: now,
                                                               lastRequestAt: lastPhoneEntitlementRequestAt,
                                                               storeKitDisagrees: watchStoreKitDisagreesWithRecord),
              !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive,
              let session, session.activationState == .activated, session.isReachable else { return }
        lastPhoneEntitlementRequestAt = now
        session.sendMessage(["request": "authState"], replyHandler: nil, errorHandler: { error in
            diveLog("⚠️ entitlement refresh request to iPhone failed: \(error.localizedDescription)")
        })
        diveLog("🔐 [entitlement] asked iPhone to re-verify (record past/near expiry or watch StoreKit disagrees)")
    }

    // 동기화된 데이터
    // Phase 5: Plan→Watch 다이브 브리프 — 표시 전용 v1(Ready 브리핑 카드). 설정 자동 적용 없음.
    @Published var pendingDiveBrief: DiveBrief? = nil
    static let pendingDiveBriefKey = "PendingDiveBriefData"
    // P1 재검증: 정리 epoch + 소비 tombstone — 지연 transferUserInfo 복제/wipe·로그아웃 후 재등장 방지.
    static let briefClearedAtKey = "DiveBriefClearedAt"
    static let consumedBriefIDsKey = "DiveBriefConsumedIDs"
    private(set) var briefClearedAt: Date? = nil
    private(set) var consumedBriefIDs: Set<UUID> = []

    /// P1-5/P1 재검증: 브리프 소거 — 다이빙 시작 consume·wipe·로그아웃 공용.
    /// clearedAt epoch 기록 + 현재 briefID tombstone(최대 20개 유지) + ack 전송 큐 취소 —
    /// 이후 도착하는 '정리 이전 createdAt' 또는 tombstone ID payload는 수락되지 않는다.
    func clearPendingDiveBrief() {
        let now = Date()
        briefClearedAt = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.briefClearedAtKey)
        if let current = pendingDiveBrief {
            consumedBriefIDs.insert(current.briefID)
            let capped = Array(consumedBriefIDs).suffix(20).map { $0.uuidString }
            consumedBriefIDs = Set(capped.compactMap { UUID(uuidString: $0) })
            UserDefaults.standard.set(capped, forKey: Self.consumedBriefIDsKey)
        }
        pendingDiveBrief = nil
        UserDefaults.standard.removeObject(forKey: Self.pendingDiveBriefKey)
        session?.outstandingUserInfoTransfers
            .filter { ($0.userInfo["type"] as? String) == "diveBriefAck" }
            .forEach { $0.cancel() }
    }

    @Published var receivedDiveLog: DiveLog?
    @Published var receivedSettings: AppSettings?
    @Published var receivedTankConfig: TankConfig?
    // 자동 동기화 상태
    @Published var lastSyncDate: Date?
    @Published var pendingSyncCount: Int = 0
    @Published var isSyncing: Bool = false
    /// wipe가 진행 중인 전송을 취소한 뒤, 이전 큐에 남은 지연 increment가 카운터를 다시
    /// 살리지 못하게 하는 세대 값.
    private var syncCounterGeneration: UInt = 0
    
    // MARK: - Private Properties

    private var session: WCSession?

    /// 오프라인 전송 큐 키 (UserDefaults)
    private let pendingQueueKey = "PendingDiveLogTransferQueue"

    /// AI 1Hz 샘플 재전송 레지스트리 키 (UserDefaults) — v1.2 (2026-06 실사용 점검)
    private let pendingSamplesKey = "PendingDiveSampleTransfers"

    /// 활성화 재시도 횟수
    private var activationRetryCount = 0
    private let maxActivationRetries = 3

    // v1.1.4 (2026-07, 리뷰 P3): 활성화 전/일시 실패로 context에 못 실은 최신 설정/탱크 보류 —
    //   활성화 완료/도달성 변화 시 재푸시(iPhone 복사본과 대칭). 재푸시는 새 스탬프라 수신 게이트상 멱등.
    // v1.1.4 (후속 P3): RAM → UserDefaults 영속 + init 재수화 — 드레인 전 앱 종료 시 유실 봉합.
    // v1.1.4 (후속 P2): payload+원 편집 시각 보존 — 재전송의 새 스탬프 민팅이 stale 편집을 '최신'으로
    //   둔갑시켜 상대의 더 새 편집을 이기던 것 방지(iPhone 복사본과 대칭).
    private struct PendingPayload<T: Codable>: Codable {
        let payload: T
        let sentAt: Double
    }

    private var pendingActivationSettings: PendingPayload<AppSettings>? = nil {
        didSet { persistPendingActivation(pendingActivationSettings, key: Self.pendingActivationSettingsKey) }
    }
    private var pendingActivationTankConfig: PendingPayload<TankConfig>? = nil {
        didSet { persistPendingActivation(pendingActivationTankConfig, key: Self.pendingActivationTankKey) }
    }

    private static let pendingActivationSettingsKey = "WCMPendingActivationSettings"
    private static let pendingActivationTankKey = "WCMPendingActivationTankConfig"

    // 원격 wipe 멱등성·계정 범위 가드. processed ID는 재실행을 넘어 이중 채널 복제를 차단한다.
    private static let ownerTokenKey = "WatchAuthState_ownerToken"
    private static let ownerActivatedAtKey = "WatchAuthState_ownerActivatedAt"
    private static let authStateAppliedAtKey = "WatchAuthState_lastAppliedAt"
    private static let lastProcessedWipeAtKey = "WatchRemoteWipe_lastProcessedAt"
    private static let processedWipeIDsKey = "WatchRemoteWipe_processedCommandIDs"
    private var currentOwnerToken: String?
    private var ownerActivatedAt: TimeInterval = 0
    private var lastAuthStateAppliedAt: TimeInterval = 0
    private var lastProcessedWipeAt: TimeInterval = 0
    private var processedWipeCommandIDs: Set<UUID> = []

    private func persistPendingActivation<T: Encodable>(_ value: T?, key: String) {
        if let value = value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private override init() {
        super.init()

        // 저장된 인증 상태 로드
        isSignedInOnPhone = UserDefaults.standard.bool(forKey: "WatchAuthState_isSignedIn")
        isProOnPhone = UserDefaults.standard.bool(forKey: "WatchAuthState_isPro")

        // Phase 5: 콜드 런치 브리프 복원 — TTL은 표시 측(isFresh)에서 판정, 스테일은 자연 미표시.
        if let data = UserDefaults.standard.data(forKey: Self.pendingDiveBriefKey),
           let brief = DiveBrief.decoded(from: data) {
            pendingDiveBrief = brief
        }
        // P1 재검증: 정리 epoch·tombstone 복원 — 재실행 후에도 지연 복제 재수락 방지.
        let clearedTS = UserDefaults.standard.double(forKey: Self.briefClearedAtKey)
        briefClearedAt = clearedTS > 0 ? Date(timeIntervalSince1970: clearedTS) : nil
        if let ids = UserDefaults.standard.stringArray(forKey: Self.consumedBriefIDsKey) {
            consumedBriefIDs = Set(ids.compactMap { UUID(uuidString: $0) })
        }
        // watch-sub-cache-expiry: 저장된 만료시각 복원(앱 콜드스타트 후에도 만료판정 유지).
        if UserDefaults.standard.object(forKey: "WatchAuthState_proExpiry") != nil {
            let exp = UserDefaults.standard.double(forKey: "WatchAuthState_proExpiry")
            proExpiryOnPhone = exp > 0 ? Date(timeIntervalSince1970: exp) : nil
        }
        // v2.2 (§14): 권한 기록 복원 — 없으면 위 2.2 이전 캐시에서 한 번 옮긴다(WatchEntitlementStore.load).
        entitlementRecord = WatchEntitlementStore.load()
        currentOwnerToken = UserDefaults.standard.string(forKey: Self.ownerTokenKey)
        ownerActivatedAt = UserDefaults.standard.double(forKey: Self.ownerActivatedAtKey)
        lastAuthStateAppliedAt = UserDefaults.standard.double(forKey: Self.authStateAppliedAtKey)
        lastProcessedWipeAt = UserDefaults.standard.double(forKey: Self.lastProcessedWipeAtKey)
        if let ids = UserDefaults.standard.stringArray(forKey: Self.processedWipeIDsKey) {
            processedWipeCommandIDs = Set(ids.compactMap { UUID(uuidString: $0) })
        }
        // v2.0.1 (감사 3라운드): 다이브 중 보류된 원격 소거 — 유휴 알림으로 수행하고, 앱 시작 시에도 한 번 확인한다
        //   (WatchSettingsManager의 시작 드레인이 이 관찰자 등록보다 먼저 게시했을 수 있다).
        NotificationCenter.default.addObserver(forName: .WatchBecameIdleForDeferredWork, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.performDeferredWipeIfIdle() }
        }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.performDeferredWipeIfIdle() }
        }

        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
            session?.activate()
        }

        // v1.1.4 (후속 P3): 드레인 전 종료로 남은 보류분 재수화 — 활성화 콜백의
        //   drainPendingActivationPayloads가 재푸시(iPhone 복사본과 대칭).
        if let data = UserDefaults.standard.data(forKey: Self.pendingActivationSettingsKey),
           let decoded = try? JSONDecoder().decode(PendingPayload<AppSettings>.self, from: data) {
            self.pendingActivationSettings = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.pendingActivationTankKey),
           let decoded = try? JSONDecoder().decode(PendingPayload<TankConfig>.self, from: data) {
            self.pendingActivationTankConfig = decoded
        }
    }

    // MARK: - Public Retry (v3.4)

    /// AuthGate 재시도 버튼에서 호출 — 세션 재활성화 + iPhone에서 최신 context 재로드
    func requestAuthStateFromPhone() {
        guard let session = session else {
            diveLog("⚠️ Retry requested but WCSession unavailable")
            return
        }
        // Re-activate session
        if session.activationState != .activated {
            session.activate()
            diveLog("🔄 User-triggered: re-activating WCSession")
        } else {
            // Already activated — re-read application context
            #if os(watchOS)
            let context = session.receivedApplicationContext
            if let authState = context["authState"] as? [String: Any] {
                updateAuthState(from: authState)
                diveLog("🔄 User-triggered: re-applied authState from context")
            } else {
                diveLog("⚠️ User-triggered retry: no auth state in context yet")
            }
            #endif
            // v1.2 (2026-06 실사용 점검): iPhone에 인증/구독 상태 재전송 요청.
            //   워치 앱을 구독 '이후'에 설치한 경우 receivedApplicationContext가 비어 있어
            //   로컬 재독만으로는 복구 불가 — sendMessage는 백그라운드의 iPhone 앱을 깨워
            //   캐시된 상태를 재전송하게 한다(iPhone이 범위 밖이면 무해하게 실패).
            if session.isReachable {
                session.sendMessage(["request": "authState"], replyHandler: nil, errorHandler: { error in
                    diveLog("⚠️ authState request to iPhone failed: \(error.localizedDescription)")
                })
            }
        }
    }

    // MARK: - Send Data Methods

    /// iPhone → Watch: 설정 전송
    /// - Parameter sentAt: 신선도 스탬프. 기본=지금(신규 편집). 보류 재전송(drain)은 원 스탬프 전달(후속 P2).
    func sendSettings(_ settings: AppSettings, sentAt: Double = Date().timeIntervalSince1970) {
        // v1.1.4 (2026-07, 리뷰 P2): reachable이어도 context를 '항상' 갱신(iPhone 복사본과 대칭) —
        //   sendMessage 일회성 실패/상대 앱 종료 타이밍에 워치에서 바꾼 GF/설정이 유실되지 않도록,
        //   context가 최신 payload+스탬프를 들고 있어 상대의 relaunch replay가 커버한다(게이트 멱등).
        // v1.1.4 (리뷰 P3): sentAt을 한 번만 생성해 context/message에 공용 — 두 스탬프가 다르면
        //   (message가 근소하게 나중) echo/stale 판정 경계가 남는다.
        sendSettingsViaContext(settings, sentAt: sentAt)

        guard let session = session, session.isReachable else { return }

        do {
            let data = try JSONEncoder().encode(settings)
            let message: [String: Any] = ["settings": data, "settingsSentAt": sentAt]

            session.sendMessage(message, replyHandler: { reply in
                diveLog("✅ Settings sent to Watch")
            }, errorHandler: { error in
                diveError("Failed to send settings: \(error.localizedDescription)")
            })
        } catch {
            diveError("Failed to encode settings: \(error)")
        }
    }
    
    /// iPhone → Watch: 탱크 설정 전송
    /// - Parameter sentAt: 신선도 스탬프. 기본=지금(신규 편집). 보류 재전송(drain)은 원 스탬프 전달(후속 P2).
    func sendTankConfig(_ tankConfig: TankConfig, sentAt: Double = Date().timeIntervalSince1970) {
        guard let session = session else {
            // v1.1.4 P3(+후속 P2): 세션 준비 전 — 원 스탬프와 함께 보류
            pendingActivationTankConfig = PendingPayload(payload: tankConfig, sentAt: sentAt)
            return
        }

        do {
            let data = try JSONEncoder().encode(tankConfig)
            // v1.1.4 (리뷰 P2): 로컬 편집이 기준선 전진 — 옛 peer payload의 롤백 차단
            advanceLocalBaseline(kind: "tankConfig", sentAt: sentAt)

            // v1.1.4 (2026-07, 리뷰 P2): reachable이어도 context를 '항상' 갱신(iPhone 복사본과 대칭) —
            //   메시지 실패/상대 앱 종료 타이밍에 워치에서 바꾼 탱크 설정이 유실되지 않게 relaunch replay가 커버.
            var context = session.applicationContext
            context["tankConfig"] = data
            context["tankConfigSentAt"] = sentAt
            WatchAppVersionReport.stamp(&context)   // 2.2.2 (160): 버전 키를 모든 context 쓰기가 들고 간다
            do {
                try session.updateApplicationContext(context)
                pendingActivationTankConfig = nil   // v1.1.4 P3: 성공 — 보류분 소거
            } catch {
                // v1.1.4 (리뷰 P3): 활성화 전 실패는 보류 → 활성화 완료 시 재푸시(후속 P2: 원 스탬프 보존)
                pendingActivationTankConfig = PendingPayload(payload: tankConfig, sentAt: sentAt)
                diveError("Tank config context update failed (queued for re-push on activation; message still attempted): \(error.localizedDescription)")
            }

            if session.isReachable {
                let message: [String: Any] = ["tankConfig": data, "tankConfigSentAt": sentAt]
                session.sendMessage(message, replyHandler: nil, errorHandler: { error in
                    diveError("Failed to send tank config: \(error.localizedDescription)")
                })
            }
        } catch {
            diveError("Failed to encode tank config: \(error)")
        }
    }
    
    /// Watch → iPhone: 다이빙 로그 전송 (자동 백그라운드 전송)
    /// transferFile(대용량) + transferUserInfo(요약 보장 전달) 이중 전송
    func sendDiveLog(_ log: DiveLog) {
        guard let session = session else {
            enqueuePendingTransfer(log)
            return
        }
        guard session.activationState == .activated else {
            diveLog("⚠️ WCSession not activated — queuing dive log")
            enqueuePendingTransfer(log)
            return
        }

        do {
            let data = try JSONEncoder().encode(log)

            // v5 r (2026-05-29): isReachable 시 sendMessage로 즉시 전송 (시뮬레이터/foreground 모두)
            //   transferFile은 시뮬레이터에서 unreliable + 시스템 우선순위 낮음 → 즉시 전송 보장 안 됨.
            //   sendMessage는 message data 한도 65KB지만 일반 dive log JSON은 수 KB라 OK.
            //   실패해도 아래 transferFile/transferUserInfo가 안전망 역할.
            if session.isReachable && data.count < 60_000 {
                session.sendMessage(["type": "diveLog", "data": data, "logId": log.id.uuidString],
                                    replyHandler: nil,
                                    errorHandler: { error in
                    diveError("sendMessage diveLog failed (will rely on file transfer): \(error.localizedDescription)")
                })
                diveLog("📤 Dive log sent via sendMessage (immediate, \(data.count) bytes)")
            }

            // 1. 파일로 전송 (대용량 데이터 — 전체 로그)
            let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("diveLog_\(log.id.uuidString).json")
            try data.write(to: fileURL)

            // v1.2 (2026-06 실사용 점검): 같은 logId의 transferFile이 이미 큐에 있으면 중복 큐잉 금지.
            //   콜드런치마다 syncUnsyncedToiPhone이 미동기 로그를 재전송해 오프라인 트립 중 큐가 날마다 불어났음.
            //   파일은 바로 위에서 같은 경로에 항상 재기록되므로 기존 outstanding 전송이 그대로 유효해진다
            //   (시스템 tmp 정리로 소스가 사라졌던 전송도 이 재기록으로 되살아남).
            let fileAlreadyQueued = session.outstandingFileTransfers.contains {
                ($0.file.metadata?["logId"] as? String) == log.id.uuidString
            }
            var queuedTrackedFile = false
            if fileAlreadyQueued {
                diveLog("ℹ️ transferFile already outstanding for \(log.id.uuidString) — source refreshed, skip re-queue")
            } else {
                // v4.0.3: logId 추가 → didFinish callback에서 markSynced 호출 가능
                session.transferFile(fileURL, metadata: [
                    "type": "diveLog",
                    "date": log.date.timeIntervalSince1970,
                    "logId": log.id.uuidString,
                    // v1.1.7 (2차 감사): 이 페이로드가 '경로(1Hz 수심 포함)를 실제로 담고 있는지' 표시.
                    //   보존 정리는 route가 iPhone에 도달했다는 증거가 있을 때만 워치 사본을 지운다.
                    "hasRoute": !(log.routeSamples?.isEmpty ?? true)
                ])
                queuedTrackedFile = true
                diveLog("✅ Dive log file queued for transfer: \(log.date)")
            }

            // 2. transferUserInfo로 보장 전달 (file 실패/지연 대비)
            //    v5 r (2026-05-29): full data 포함 — 이전엔 summary만 있어 iPhone이 완전한 log 못 만들었음
            //    iPhone didReceiveUserInfo가 디코드 후 DiveLog 생성. 같은 logId 도착하면 dedup.
            //    v1.2 (2026-06 실사용 점검): 같은 logId가 이미 userInfo 큐에 있으면 중복 큐잉 금지
            //    (콜드런치마다 재큐잉되어 오프라인 트립 중 보장전달 큐가 폭증하던 문제).
            let userInfoAlreadyQueued = session.outstandingUserInfoTransfers.contains {
                ($0.userInfo["logId"] as? String) == log.id.uuidString
            }
            if userInfoAlreadyQueued {
                diveLog("ℹ️ transferUserInfo already outstanding for \(log.id.uuidString) — skip re-queue")
            } else if data.count < 60_000 {
                session.transferUserInfo([
                    "type": "diveLog",
                    "data": data,
                    "logId": log.id.uuidString,
                    "date": log.date.timeIntervalSince1970
                ])
                diveLog("✅ Dive log queued via transferUserInfo (full data, guaranteed delivery)")
            } else {
                // 큰 로그는 transferFile에만 의존 (transferUserInfo 65KB 한도)
                // v1.2 (2026-06 실사용 점검): avgDepth/waterTempAvg 동봉 — 스텁 품질(드레인 경로와 동일 필드).
                //   waterTempAvg는 옵셔널이라 nil이면 키 자체를 생략(NSNull은 plist 비허용 타입).
                var summary: [String: Any] = [
                    "type": "diveSummary",
                    "logId": log.id.uuidString,
                    "date": log.date.timeIntervalSince1970,
                    "maxDepth": log.maxDepth,
                    "duration": log.duration,
                    "avgDepth": log.avgDepth,
                    "diveMode": (log.diveMode ?? .scuba).rawValue,   // 프리다이브가 스쿠버로 굳지 않게
                    "totalDives": log.totalDives   // v2.0 (P1): 요약 스텁의 다이브 번호가 1로 굳지 않게
                ]
                if let temp = log.waterTempAvg {
                    summary["waterTempAvg"] = temp
                }
                // v1.1.4 (2026-06 정밀): summary 안전망에도 noFlyUntil 포함 → iPhone이 full 로그 도착 전에도
                //   No-Fly 카운트다운/위젯/알림을 띄울 수 있다(스쿠버만 noFlyUntil 존재, 프리다이브는 nil→생략).
                if let noFly = log.noFlyUntil {
                    summary["noFlyUntil"] = noFly.timeIntervalSince1970
                }
                // 2.2 (lane timezone): 다이브 당시 시간대 — 스텁도 현지 시각으로 찍히게(모르는 키는 생략, plist 타입만).
                summary.merge(log.summaryTimeZoneFields) { current, _ in current }
                session.transferUserInfo(summary)
                diveLog("✅ Dive summary queued via transferUserInfo (data too large for full transfer)")
            }

            // 임시 파일 정리: outstandingFileTransfers 확인 후 삭제
            // WCSession이 파일을 내부 큐로 복사 완료할 때까지 대기 (최대 120초)
            scheduleFileCleanup(fileURL: fileURL, logId: log.id.uuidString)

            // v1.1.6: didFinish가 오는 실제 신규 transferFile만 집계한다.
            //   중복 logId가 이미 outstanding이면 파일을 추가 큐잉하지 않으므로 완료 콜백도
            //   추가로 오지 않는다. 이 경우 카운트를 올리면 isSyncing이 영구 고착된다.
            if queuedTrackedFile {
                trackQueuedDiveLogFile()
            }
        } catch {
            diveError("Failed to send dive log: \(error)")
            enqueuePendingTransfer(log)
        }
    }
    
    /// v1.1.2 (2026-06): Watch → iPhone 단건 삭제 신호. iPhone이 DiveLogDeletionMarker(툼스톤)를
    ///   기록해 로컬/CloudKit 사본을 지우고, 이후 어떤 재전송으로도 부활하지 않게 한다.
    ///   즉시 전달(sendMessage, reachable 시) + 보장 전달(transferUserInfo) 이중 경로 — 다이브 로그와 동일 패턴.
    ///   또한 오프라인 전송 큐에 남아있던 같은 id 로그를 제거해 연결 복원 시 drain으로 부활하는 것을 막는다.
    func sendDiveLogDeletion(id: UUID) {
        let idStr = id.uuidString
        // 오프라인 큐에서 같은 id 제거 (drainPendingQueue 부활 차단)
        if var queue = UserDefaults.standard.array(forKey: pendingQueueKey) as? [Data] {
            let before = queue.count
            queue.removeAll { entry in
                (try? JSONDecoder().decode(DiveLog.self, from: entry))?.id == id
            }
            if queue.count != before {
                UserDefaults.standard.set(queue, forKey: pendingQueueKey)
                diveLog("🗑 Removed \(before - queue.count) queued transfer(s) for deleted dive \(idStr)")
            }
        }
        guard let session = session, session.activationState == .activated else {
            diveLog("⚠️ WCSession not activated — deletion will be delivered via transferUserInfo retry")
            // 세션 비활성이어도 transferUserInfo는 큐잉되어 다음 활성화 시 전달됨.
            session?.transferUserInfo(["type": "diveLogDeletion", "logId": idStr])
            return
        }
        if session.isReachable {
            session.sendMessage(["type": "diveLogDeletion", "logId": idStr],
                                replyHandler: nil,
                                errorHandler: { error in
                diveError("sendMessage diveLogDeletion failed (relying on transferUserInfo): \(error.localizedDescription)")
            })
        }
        // 보장 전달 — iPhone unreachable이어도 다음 기회에 도착.
        session.transferUserInfo(["type": "diveLogDeletion", "logId": idStr])
        diveLog("📤 Dive log deletion → iPhone: \(idStr)")
    }

    /// Watch → iPhone: 여러 다이빙 로그 일괄 전송
    func sendMultipleDiveLogs(_ logs: [DiveLog]) {
        guard !logs.isEmpty else { return }
        
        for log in logs {
            sendDiveLog(log)
        }
        
        diveLog("✅ Queued \(logs.count) dive logs for sync")
    }
    
    /// 미동기화된 로그 확인 및 자동 전송
    func syncPendingLogs(from logs: [DiveLog]) {
        #if os(watchOS)
        // Watch에서만 실행
        let lastSyncTime = UserDefaults.standard.double(forKey: "LastLogSyncTimestamp")
        let pendingLogs = logs.filter { $0.date.timeIntervalSince1970 > lastSyncTime }
        
        if !pendingLogs.isEmpty {
            diveLog("📤 Syncing \(pendingLogs.count) pending dive logs")
            sendMultipleDiveLogs(pendingLogs)
            
            // 마지막 동기화 시간 업데이트
            if let latestLog = pendingLogs.max(by: { $0.date < $1.date }) {
                UserDefaults.standard.set(latestLog.date.timeIntervalSince1970, forKey: "LastLogSyncTimestamp")
            }
        }
        #endif
    }
    
    /// Watch → iPhone: 실시간 다이빙 데이터 전송
    func sendRealtimeDiveData(depth: Double, temperature: Double, heartRate: Int, duration: TimeInterval) {
        guard let session = session, session.isReachable else { return }
        
        let message: [String: Any] = [
            "realtimeData": [
                "depth": depth,
                "temperature": temperature,
                "heartRate": heartRate,
                "duration": duration,
                "timestamp": Date().timeIntervalSince1970
            ]
        ]
        
        session.sendMessage(message, replyHandler: nil, errorHandler: { error in
            // 실시간 데이터 전송 실패는 무시 (비필수 — 다음 tick에서 재전송)
            diveLog("⚠️ Realtime data send failed: \(error.localizedDescription)")
        })
    }
    
    // MARK: - Debug CSV Transfer

    /// Watch → iPhone: 디버그 CSV 로그 파일 전송
    /// 다이빙 종료 시 자동 호출 — CSV 파일을 iPhone으로 전송하여 Share Sheet으로 추출 가능
    private let pendingDebugCSVKey = "PendingDebugCSVTransfers"

    func sendDebugCSV(filePath: String) {
        guard FileManager.default.fileExists(atPath: filePath) else {
            diveError("CSV file not found: \(filePath)")
            return
        }
        guard let session = session, session.activationState == .activated else {
            // v1.1.4 (2026-06): 세션 미활성 시 조용히 드롭하던 문제 수정 — 경로를 영속 큐에 저장해
            //   activation/reachable 시점에 재전송한다(diveLog/diveSamples 재전송 큐와 동일 패턴).
            //   CSV 파일은 Documents에 남아 있으므로 경로만 보관하면 재전송 가능.
            enqueuePendingDebugCSV(filePath)
            diveLog("⏳ WCSession not activated — Debug CSV queued for retry: \((filePath as NSString).lastPathComponent)")
            return
        }
        transferDebugCSVFile(filePath, session: session)
    }

    private func transferDebugCSVFile(_ filePath: String, session: WCSession) {
        let fileURL = URL(fileURLWithPath: filePath)
        // v2.0.1 (출시 게이트 진단): 이미 WCSession 큐에 떠 있는 파일은 다시 넘기지 않는다.
        //   다이브 종료의 고아 파일 회수와 drainPendingDebugCSV가 같은 경로를 겹쳐 부를 수 있고,
        //   폰이 닿지 않는 배 위에서는 전송이 큐에 남아 있으므로 회수가 종료마다 같은 파일을
        //   다시 복사하게 된다(최대 15개).
        guard !session.outstandingFileTransfers.contains(where: { $0.file.fileURL.path == filePath }) else {
            diveLog("⏭️ Debug CSV already queued — skipping duplicate transfer: \(fileURL.lastPathComponent)")
            return
        }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? Int) ?? 0
        let metadata: [String: Any] = [
            "type": "debugCSV",
            "filename": fileURL.lastPathComponent,
            "fileSize": fileSize,
            "timestamp": Date().timeIntervalSince1970
        ]
        session.transferFile(fileURL, metadata: metadata)
        diveLog("📤 Debug CSV queued for transfer: \(fileURL.lastPathComponent) (\(fileSize / 1024)KB)")
    }

    private func enqueuePendingDebugCSV(_ path: String) {
        var q = UserDefaults.standard.stringArray(forKey: pendingDebugCSVKey) ?? []
        if !q.contains(path) { q.append(path) }
        UserDefaults.standard.set(q, forKey: pendingDebugCSVKey)
    }

    /// activation/reachable 시 미전송 Debug CSV 재전송. 이미 프루닝된 파일은 드롭. transferFile은 큐잉되면
    /// WCSession이 재도달까지 재시도하므로, 전송 시도 후 목록을 비운다.
    private func drainPendingDebugCSV() {
        guard let session = session, session.activationState == .activated else { return }
        let q = UserDefaults.standard.stringArray(forKey: pendingDebugCSVKey) ?? []
        guard !q.isEmpty else { return }
        for path in q where FileManager.default.fileExists(atPath: path) {
            transferDebugCSVFile(path, session: session)
        }
        UserDefaults.standard.removeObject(forKey: pendingDebugCSVKey)
    }

    // MARK: - Pending Transfer Queue (오프라인 전송 큐)

    /// 전송 실패 시 UserDefaults에 저장 — 다음 reachable 시 재시도
    private func enqueuePendingTransfer(_ log: DiveLog) {
        do {
            let data = try JSONEncoder().encode(log)
            var queue = UserDefaults.standard.array(forKey: pendingQueueKey) as? [Data] ?? []
            // 중복 방지: 같은 ID의 로그가 이미 큐에 있으면 건너뜀
            let logIdString = log.id.uuidString
            let alreadyQueued = queue.contains { entry in
                if let existing = try? JSONDecoder().decode(DiveLog.self, from: entry) {
                    return existing.id.uuidString == logIdString
                }
                return false
            }
            guard !alreadyQueued else {
                diveLog("ℹ️ Dive log already in pending queue: \(logIdString)")
                return
            }
            queue.append(data)
            UserDefaults.standard.set(queue, forKey: pendingQueueKey)
            diveLog("📥 Dive log queued for later transfer (offline): \(log.date)")
        } catch {
            diveError("Failed to enqueue dive log: \(error)")
        }
    }

    /// reachable 상태가 되었을 때 큐에 쌓인 로그를 전송
    private func drainPendingQueue() {
        guard let session = session, session.activationState == .activated else { return }

        let queue = UserDefaults.standard.array(forKey: pendingQueueKey) as? [Data] ?? []
        guard !queue.isEmpty else { return }

        diveLog("📤 Draining pending transfer queue: \(queue.count) items")

        // 큐를 먼저 비움 (재진입 방지)
        UserDefaults.standard.removeObject(forKey: pendingQueueKey)

        var failedItems: [Data] = []

        for data in queue {
            do {
                let log = try JSONDecoder().decode(DiveLog.self, from: data)
                // sendDiveLog 내부에서 실패 시 다시 enqueuePendingTransfer 호출됨
                // 재귀 방지를 위해 직접 전송 로직 수행
                let logData = try JSONEncoder().encode(log)
                let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("diveLog_\(log.id.uuidString).json")
                try logData.write(to: fileURL)

                session.transferFile(fileURL, metadata: [
                    "type": "diveLog",
                    "date": log.date.timeIntervalSince1970,
                    "logId": log.id.uuidString,
                    // v1.1.7 (2차 감사): 이 페이로드가 '경로(1Hz 수심 포함)를 실제로 담고 있는지' 표시.
                    //   보존 정리는 route가 iPhone에 도달했다는 증거가 있을 때만 워치 사본을 지운다.
                    "hasRoute": !(log.routeSamples?.isEmpty ?? true)
                ])
                trackQueuedDiveLogFile()

                // v1.1.2 (2026-06): waterTempAvg가 nil이면 "as Any"가 NSNull로 박싱되어 transferUserInfo가
                //   uncaught NSInvalidArgumentException을 던짐(NSNull은 plist 비허용) → 크래시 + 이미 비운 큐의
                //   오프라인 다이브 로그 전체 소실. 메인 경로와 동일하게 nil이면 키 자체를 생략하도록 수정.
                var summary: [String: Any] = [
                    "type": "diveSummary",
                    "logId": log.id.uuidString,
                    "date": log.date.timeIntervalSince1970,
                    "maxDepth": log.maxDepth,
                    "duration": log.duration,
                    "avgDepth": log.avgDepth,
                    "diveMode": (log.diveMode ?? .scuba).rawValue,   // 프리다이브가 스쿠버로 굳지 않게(오프라인 재전송 경로)
                    "totalDives": log.totalDives   // v2.0 (리뷰): 메인 경로와 동일 — full 로그 지연 시 번호 1 고정 방지
                ]
                if let temp = log.waterTempAvg {
                    summary["waterTempAvg"] = temp
                }
                // v1.1.4 (2026-07, 실사용 감사): 메인 경로(sendDiveLog)와 동일하게 noFlyUntil을 요약에 포함 —
                //   오프라인 드레인 경로만 빠져 있어, full 로그(transferFile)가 지연/실패하면 iPhone 안전망
                //   스텁에 노플라이가 없어 카운트다운/위젯이 뜨지 않았다(비행 계획 오정보 방향).
                if let noFly = log.noFlyUntil {
                    summary["noFlyUntil"] = noFly.timeIntervalSince1970
                }
                // 2.2 (lane timezone): 메인 경로와 같은 시간대 키(오프라인 드레인 경로만 빠지지 않게 — 위 noFlyUntil 사건과 같은 부류).
                summary.merge(log.summaryTimeZoneFields) { current, _ in current }
                session.transferUserInfo(summary)

                scheduleFileCleanup(fileURL: fileURL, logId: log.id.uuidString)

                diveLog("✅ Pending dive log transferred: \(log.date)")
            } catch {
                diveError("Failed to drain pending log: \(error)")
                failedItems.append(data)
            }
        }

        // 실패한 항목은 다시 큐에 넣음
        if !failedItems.isEmpty {
            UserDefaults.standard.set(failedItems, forKey: pendingQueueKey)
            diveLog("⚠️ \(failedItems.count) items re-queued after drain failure")
        }
    }

    /// UI 동기화 카운터는 Watch → iPhone 다이브 로그 file transfer와 1:1로만 맞춘다.
    /// transferUserInfo/sendMessage는 별도 완료 콜백이 없으므로 이 카운터에 포함하지 않는다.
    private func trackQueuedDiveLogFile() {
        let generation = syncCounterGeneration
        DispatchQueue.main.async {
            guard generation == self.syncCounterGeneration else { return }
            self.pendingSyncCount += 1
            self.isSyncing = true
        }
    }

    // MARK: - Pending Sample Transfers (v1.2 (2026-06 실사용 점검) — AI 1Hz 샘플 영속 재전송)
    //
    // 이전엔 다이빙 종료 시 tmp 파일 + transferFile 1회뿐 — 세션 미활성/전송 실패 시 그 다이빙의
    // 실측 분석 데이터(1Hz HR·리스크·NDL)가 영구 소실되고 iPhone은 합성(예시 프로필) 리포트만 생성했음.
    // 다이브 로그(3중 전송+오프라인 큐)와 달리 보호 경로가 전혀 없었음.
    // 수정: Documents에 영속 저장 + UserDefaults 레지스트리(메타데이터 보존),
    // didFinish 성공 시에만 삭제, activation/reachable 시점에 자동 재전송.

    /// 샘플 파일 영속 저장 디렉터리 (Documents — tmp와 달리 시스템이 임의 정리하지 않음)
    private var sampleStorageDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Watch → iPhone: AI 분석용 1Hz 샘플 전송 (영속 저장 + 실패 시 자동 재전송)
    func sendDiveSamples(data: Data, metadata: [String: Any]) {
        let fileName = "dive_samples_\(Int(Date().timeIntervalSince1970)).json"
        let fileURL = sampleStorageDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: fileURL)
        } catch {
            diveError("Failed to persist dive samples: \(error)")
            return
        }
        // 메타데이터 보존(plist 호환 값만: String/Int/Double) — 재전송 시 그대로 사용
        var registry = UserDefaults.standard.dictionary(forKey: pendingSamplesKey) ?? [:]
        registry[fileName] = metadata
        // 보존 상한 30개: 가장 오래된 항목부터 정리 (파일명 타임스탬프 고정폭 → 사전순=시간순)
        if registry.count > 30 {
            for key in registry.keys.sorted().prefix(registry.count - 30) {
                registry.removeValue(forKey: key)
                try? FileManager.default.removeItem(at: sampleStorageDirectory.appendingPathComponent(key))
            }
        }
        UserDefaults.standard.set(registry, forKey: pendingSamplesKey)

        guard let session = session, session.activationState == .activated else {
            diveLog("⚠️ WCSession not activated — dive samples saved for retry")
            return
        }
        session.transferFile(fileURL, metadata: metadata)
        diveLog("📤 Dive samples queued for transfer: \(fileName)")
    }

    /// activation/reachable 시점에 미전송 샘플 파일 재전송 (drainPendingQueue와 동일 트리거)
    private func drainPendingSampleTransfers() {
        guard let session = session, session.activationState == .activated else { return }
        guard let registry = UserDefaults.standard.dictionary(forKey: pendingSamplesKey),
              !registry.isEmpty else { return }

        // 이미 전송 큐에 있는 파일은 중복 enqueue 방지 (scheduleFileCleanup의 outstanding 체크와 동일 패턴)
        let outstanding = Set(session.outstandingFileTransfers.map { $0.file.fileURL.lastPathComponent })
        var cleaned = registry
        for (fileName, meta) in registry {
            let fileURL = sampleStorageDirectory.appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                // 파일 없음(이미 전송 성공 후 삭제됨) → 레지스트리 정리
                cleaned.removeValue(forKey: fileName)
                continue
            }
            guard !outstanding.contains(fileName) else { continue }
            guard let metadata = meta as? [String: Any] else {
                cleaned.removeValue(forKey: fileName)
                try? FileManager.default.removeItem(at: fileURL)
                continue
            }
            session.transferFile(fileURL, metadata: metadata)
            diveLog("🔄 Retrying dive samples transfer: \(fileName)")
        }
        if cleaned.count != registry.count {
            UserDefaults.standard.set(cleaned, forKey: pendingSamplesKey)
        }
    }

    // MARK: - File Cleanup

    /// 임시 파일을 안전하게 삭제 — outstandingFileTransfers에서 사라진 뒤에만 삭제
    /// v1.2 (2026-06 실사용 점검): 전송이 큐에 남아있는 한 삭제하지 않음(WCSession didFinish 계약 준수).
    private func scheduleFileCleanup(fileURL: URL, logId: String, attempt: Int = 0) {
        let maxAttempts = 6  // 20초 × 6 = 120초 최대 대기
        let delay: TimeInterval = 20.0

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }

            // 아직 전송 큐에 남아있는지 확인
            let outstanding = self.session?.outstandingFileTransfers ?? []
            let stillPending = outstanding.contains { transfer in
                transfer.file.fileURL.lastPathComponent.contains(logId)
            }

            if stillPending {
                if attempt < maxAttempts {
                    // 아직 전송 중 — 재시도
                    self.scheduleFileCleanup(fileURL: fileURL, logId: logId, attempt: attempt + 1)
                } else {
                    // v1.2 (2026-06 실사용 점검): 최대 대기를 넘겨도 전송이 큐에 남아있는 동안엔 삭제 금지.
                    //   WCSession 계약상 원본 파일은 didFinish 콜백까지 보존해야 한다 — 이전엔 ~140초 후
                    //   강제 삭제되어 아이폰이 며칠간 unreachable(보트 트립)이면 재회 시 큐 전체가
                    //   소스 부재로 실패했음. 성공 시 didFinish에서 삭제, 실패분은 다음 재전송이 같은 경로에 재기록.
                    diveLog("⏳ Transfer still pending — keeping source file until didFinish: \(logId)")
                }
            } else {
                // 전송 완료(큐에서 제거됨) — 삭제
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    // MARK: - Private Methods

    /// 2.2.2 (160): 이 워치 앱의 버전(CFBundleShortVersionString·CFBundleVersion)을 applicationContext에 싣는다.
    ///   아이폰이 '워치 앱이 아이폰 앱보다 옛 버전'을 알아채 업데이트를 안내하는 유일한 근거다(WatchAppVersionReport.swift).
    ///   기존 context를 병합해 다른 키(settings·tankConfig·수심 능력·진단)를 보존하고, 버전이 바뀌었을 때만 갱신한다
    ///   (설치·업데이트 뒤 첫 활성화 한 번). 활성화 직후 설정/탱크 보류분 재푸시보다 먼저 부른다 — 그 쓰기들도 키를 싣지만,
    ///   이 쓰기가 먼저 있으면 키 없는 context가 아이폰에 나가는 틈이 아예 없다. 워터락·런타임 세션 경로와 무관하다.
    func publishAppVersionContext() {
        guard let session = session, session.activationState == .activated else { return }
        var context = session.applicationContext
        guard WatchAppVersionReport.stamp(&context) else { return }
        do {
            try session.updateApplicationContext(context)
            diveLog("⌚️ App version published to iPhone: \(context[WatchAppVersionReport.versionKey] as? String ?? "?") (\(context[WatchAppVersionReport.buildKey] as? String ?? "?"))")
        } catch {
            diveError("App version context update failed (next activation retries): \(error.localizedDescription)")
        }
    }

    /// 2.2 (오너 결정 §15): 수심 능력(WatchDepthCapability.current)을 applicationContext에 싣는다.
    ///   기존 context를 병합해 다른 키(settings·tankConfig와 그 신선도 스탬프)를 보존하고, 값이 바뀌었을 때만 갱신한다
    ///   (설치·업데이트 뒤 첫 활성화 한 번). 아이폰은 이 키를 설정 payload와 따로 읽으므로 신선도 게이트와 얽히지 않는다.
    func publishDepthCapabilityContext() {
        guard let session = session, session.activationState == .activated else { return }
        let raw = WatchDepthCapability.current.rawValue
        var context = session.applicationContext
        guard (context[WatchDepthCapability.contextKey] as? String) != raw else { return }
        context[WatchDepthCapability.contextKey] = raw
        WatchAppVersionReport.stamp(&context)   // 2.2.2 (160): 버전 키를 모든 context 쓰기가 들고 간다
        do {
            try session.updateApplicationContext(context)
            diveLog("⌚️ Depth capability published to iPhone: \(raw)")
        } catch {
            diveError("Depth capability context update failed (next activation retries): \(error.localizedDescription)")
        }
    }

    // 수심 경로 진단 스냅샷(WatchDepthDiagnostics)을 applicationContext에 싣는다. nil이면 그 키만 뺀다(원격 계정 삭제).
    // 수심 능력과 같은 규칙: 기존 context를 병합해 다른 키를 보존하고, 바이트가 바뀌었을 때만 갱신한다.
    // clearedAt: 원격 계정 삭제가 진단을 지운 시각 — 아이폰이 그보다 먼저 찍힌 사본을 지운다.
    func publishDepthDiagnosticsContext(_ data: Data?, clearedAt: Double? = nil) {
        guard let session = session, session.activationState == .activated else { return }
        var context = session.applicationContext
        guard clearedAt != nil || (context[WatchDepthDiagnostics.contextKey] as? Data) != data else { return }
        if let data {
            context[WatchDepthDiagnostics.contextKey] = data
        } else {
            context.removeValue(forKey: WatchDepthDiagnostics.contextKey)
        }
        if let clearedAt { context[WatchDepthDiagnostics.clearedAtContextKey] = clearedAt }
        WatchAppVersionReport.stamp(&context)   // 2.2.2 (160): 버전 키를 모든 context 쓰기가 들고 간다
        do {
            try session.updateApplicationContext(context)
            diveLog("⌚️ Depth diagnostics published to iPhone (\(data?.count ?? 0) bytes)")
        } catch {
            diveError("Depth diagnostics context update failed (next activation retries): \(error.localizedDescription)")
        }
    }

    private func sendSettingsViaContext(_ settings: AppSettings, sentAt: Double = Date().timeIntervalSince1970) {
        guard let session = session else {
            // v1.1.4 P3(+후속 P2): 세션 준비 전 — 원 스탬프와 함께 보류, 활성화 완료 시 재푸시
            pendingActivationSettings = PendingPayload(payload: settings, sentAt: sentAt)
            return
        }

        do {
            let data = try JSONEncoder().encode(settings)
            // v1.1.4 (2026-07, 리뷰 P2): 로컬 변경도 신선도 기준선을 전진 — 이 전송은 로컬 편집에서만
            //   발화하므로(수신 적용은 isReceivingFromPeer가 sync-back 차단), 이 스탬프보다 오래된 peer
            //   payload(늦게 도착한 옛 context 등)가 방금의 로컬 변경(예: 오프라인에서 Air 21%)을
            //   롤백하지 못한다. (리뷰 P3: sentAt은 호출자(sendSettings)가 만든 값을 message와 공용.)
            advanceLocalBaseline(kind: "settings", sentAt: sentAt)
            // 기존 context를 병합하여 다른 키(tankConfig, authState 등)를 보존
            var context = session.applicationContext
            context["settings"] = data
            context["settingsSentAt"] = sentAt   // v1.1.4: 신선도 스탬프
            WatchAppVersionReport.stamp(&context)   // 2.2.2 (160): 버전 키를 모든 context 쓰기가 들고 간다
            try session.updateApplicationContext(context)
            pendingActivationSettings = nil   // v1.1.4 P3: 성공 — 보류분 소거
            diveLog("✅ Settings context updated")
        } catch {
            // v1.1.4 (2026-07, 리뷰 P3): 활성화 전(NotActivated 등) 실패는 드롭하지 않고 보류 —
            //   활성화 완료 콜백이 재푸시한다(후속 P2: 원 스탬프 보존).
            pendingActivationSettings = PendingPayload(payload: settings, sentAt: sentAt)
            diveError("Failed to update settings context (queued for re-push on activation): \(error)")
        }
    }

    /// v1.1.4 (2026-07, 리뷰 P3 후속): 보류된 설정/탱크 재푸시 — 활성화 완료 + 도달성 변화에서 drain
    ///   (updateApplicationContext는 활성화 이후에도 실패 가능; 실패 시 send 경로가 도로 보류하므로 멱등).
    private func drainPendingActivationPayloads(reason: String) {
        if pendingActivationSettings == nil && pendingActivationTankConfig == nil { return }
        diveLog("📤 Draining pending settings/tank payloads (\(reason))")
        // v1.1.4 (후속 P2): 원 편집 시각으로 재전송 — 상대의 더 새 편집을 게이트가 정당하게 이기게 한다.
        if let pending = pendingActivationSettings {
            pendingActivationSettings = nil
            sendSettings(pending.payload, sentAt: pending.sentAt)
        }
        if let pending = pendingActivationTankConfig {
            pendingActivationTankConfig = nil
            sendTankConfig(pending.payload, sentAt: pending.sentAt)
        }
    }

    /// v1.1.4 (2026-07, 리뷰 P2): 로컬 편집 전송 시 수신 게이트 기준선(peerPayloadAppliedAt_*)을 함께 전진.
    private func advanceLocalBaseline(kind: String, sentAt: Double) {
        let key = "peerPayloadAppliedAt_" + kind
        if sentAt > UserDefaults.standard.double(forKey: key) {
            UserDefaults.standard.set(sentAt, forKey: key)
        }
    }

    // v1.1.4 (2026-07, 실사용 감사 HIGH): 상대 기기 설정/탱크 payload 신선도 게이트.
    //   applicationContext는 '마지막으로 쓴 값'이 세션 활성화마다 재배달되고(receivedApplicationContext
    //   replay), 다른 키(developerMode 등) 병합 갱신 때도 옛 settings 블롭이 함께 재배달된다. 스탬프 없이
    //   그대로 적용하면 이 기기에서 더 최근에 바꾼 가스/GF/ppO2가 재실행 시 조용히 과거로 롤백된다
    //   (예: 폰 없이 보트에서 워치로 Air 21%로 바꿨는데, 며칠 전 폰이 보낸 Nitrox 32% context가 재적용).
    //   송신 측이 settingsSentAt/tankConfigSentAt(epoch)을 함께 실어 보내고, 수신 측은 마지막 적용
    //   스탬프보다 새 payload만 적용한다. 스탬프 없는 레거시 payload(앱 업데이트 전 잔존 context)는
    //   최초 1회만 시딩 적용(신규 설치 시딩 유지, 이후 무한 재적용 차단).
    func shouldApplyPeerPayload(kind: String, sentAt: Double?) -> Bool {
        let appliedKey = "peerPayloadAppliedAt_" + kind
        // v1.1.4 (2026-07, 리뷰 P2): 세션 중 기록-보류(deferRecording) 우회 제거 — settings도 이제
        //   tankConfig처럼 세션 중 전량 큐잉·소비된다(WatchSettingsManager.pendingSettings → 세션/Ready
        //   종료 시 applyPendingSettings 전체 적용).
        // v1.1.4 (리뷰 P3 후속): 순수 '검사'만 — 스탬프 기록은 decode+핸드오프 성공 후
        //   markPeerPayloadApplied가 수행한다. 예전엔 여기서 선기록해, 손상/버전 불일치 payload가
        //   decode에 실패해도 스탬프가 전진 → 같은 context 재배달이 stale로 스킵돼 영영 유실됐다.
        let applied = UserDefaults.standard.double(forKey: appliedKey)
        if let sentAt = sentAt {
            if sentAt <= applied {
                diveLog("⏭️ Stale \(kind) payload skipped (sentAt=\(sentAt) <= applied=\(applied))")
                return false
            }
            return true
        }
        if applied != 0 {
            diveLog("⏭️ Legacy unstamped \(kind) payload skipped (already seeded)")
            return false
        }
        return true
    }

    /// v1.1.4 (2026-07, 리뷰 P3 후속): decode+Notification 핸드오프 성공 후에만 적용 스탬프 기록
    ///   (레거시 무스탬프 payload는 sentinel 1로 시딩 마킹). shouldApplyPeerPayload와 짝.
    func markPeerPayloadApplied(kind: String, sentAt: Double?) {
        advanceLocalBaseline(kind: kind, sentAt: sentAt ?? 1)
        // v1.1.4 (후속 P2): 더 새로운(>=) peer payload를 적용했으면 같은 kind의 stale 보류 재전송분 폐기.
        let peerSentAt = sentAt ?? 1
        if kind == "settings", let pending = pendingActivationSettings, pending.sentAt <= peerSentAt {
            pendingActivationSettings = nil
        }
        if kind == "tankConfig", let pending = pendingActivationTankConfig, pending.sentAt <= peerSentAt {
            pendingActivationTankConfig = nil
        }
    }

    /// 검증이 끝난 계정 삭제 명령을 메인 큐에서 멱등 적용한다.
    private func performRemoteWipe(_ command: RemoteWipeCommand) {
        let defaults = UserDefaults.standard
        let debugPaths = defaults.stringArray(forKey: pendingDebugCSVKey) ?? []

        #if os(watchOS)
        DiveLogStore.shared.deleteAllLogs()
        WatchSettingsManager.shared.resetForRemoteWipe()
        FreediveStateEngine.clearOrphanState()
        // v2.2 lane E: 컴플리케이션 스냅샷(App Group — 최소 대기·마지막 다이브 요약)도 지운다.
        WatchSurfaceWidgetSync.clearForRemoteWipe()
        // 진행 중인 진단 CSV가 있으면 먼저 닫는다 — 열린 파일 핸들이 삭제 직후 다시 쓰지 않도록.
        DiveDebugLogger.shared.stop()
        #endif

        // 브리프는 clearedAt/tombstone을 남겨 이미 전송 중이던 예전 payload의 부활을 막는다.
        clearPendingDiveBrief()
        pendingActivationSettings = nil
        pendingActivationTankConfig = nil

        // 진행 중이거나 보장 전송 대기 중인 사용자 데이터를 먼저 취소한다.
        session?.outstandingFileTransfers.forEach { $0.cancel() }
        session?.outstandingUserInfoTransfers.forEach { $0.cancel() }

        for path in debugPaths {
            try? FileManager.default.removeItem(atPath: path)
        }
        if let files = try? FileManager.default.contentsOfDirectory(
            at: sampleStorageDirectory, includingPropertiesForKeys: nil
        ) {
            for file in files where file.lastPathComponent.hasPrefix("dive_samples_") {
                try? FileManager.default.removeItem(at: file)
            }
        }
        // v1.1.7 (2026-09, 출시 감사): 개발자 모드의 10 Hz 진단 CSV(Documents/dive_debug_*.csv)가
        //   계정 삭제 후에도 워치에 남았다. 위 debugPaths는 **전송 대기 중인** 경로만 담으므로,
        //   이미 전송에 성공한 파일은 목록에서 빠져 회전 캡(30일/15개)이 지울 때까지 그대로 있었다.
        //   그 파일 한 줄 한 줄이 다이브 프로파일이다 — 계정 데이터가 사라졌다고 말한 뒤 남길 수 없다.
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let files = try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix("dive_debug_") {
                try? FileManager.default.removeItem(at: file)
            }
        }

        // 실제 영속 키 전량: 다이브/감압/개인 기저/동기 큐/인증 캐시.
        let keysToRemove = [
            "totalDives", "noFlyUntil", "lastSyncDate", "LastLogSyncTimestamp",
            "diveSession.state", "diveSession.waterLockActive", "diveSession.startTime",
            "diveSession.lastDepth", "LaunchInReadyMode",
            "tissuesPN2",   // legacy(구 키) — 잔재 정리용
            "NoFlyEngine_TissueLoad", "NoFlyEngine_LastDiveEnd", "NoFlyEngine_DiveHistory24h",
            "personalBaseline", "developerModeUnlocked",
            // v1.1.7 (2026-09 구조 정리): 다이브 세션 영속 키는 DiveSessionStore가 단일 소스다.
            //   여기에 손으로 나열하면 키를 추가할 때 빠뜨린다 — 이번 세션에만 그 부류의 버그가 둘 나왔다.

            pendingQueueKey, pendingSamplesKey, pendingDebugCSVKey,
            Self.pendingActivationSettingsKey, Self.pendingActivationTankKey,
            "WatchAuthState_isSignedIn", "WatchAuthState_isPro", "WatchAuthState_proExpiry",
            // v2.2 (§14): 워치 자체 권한 기록 — 계정 삭제 후 남으면 다음 사용자가 이전 사용자의 권한으로 다이빙을 시작한다.
            WatchEntitlementStore.recordKey,
            // v2.2 리뷰 반영: 워치 StoreKit 권한 관측 래치도 같은 수명 — 다음 계정의 '권한 없음 확정'에 권위를 주지 않게.
            WatchEntitlementStore.storeKitSawEntitlementKey,
            Self.ownerTokenKey, Self.ownerActivatedAtKey,
            // v2.0 (2026-09, 출시 전 감사): 프리다이브 안전 고지 동의. 종전에는 어느 목록에도 없어
            //   계정을 지운 뒤에도 남았고, 다음 사용자가 고지를 보지 않은 채 프리다이브에 들어갔다.
            FreediveSafetyNotice.persistenceKey,
            // 수심 경로 진단 스냅샷 — 계정 데이터는 아니지만 다이브 기록의 흔적(실패 시각·통계)이라 함께 지운다.
            WatchDepthDiagnostics.storageKey
        ] + DiveSessionStore.allKeyStrings   // v1.1.7: 세션 영속 키는 단일 소스에서
        keysToRemove.forEach { defaults.removeObject(forKey: $0) }
        // 아이폰에 보낸 사본도 context에서 빼고 지운 시각을 싣는다 — 남기면 아이폰이 다음 활성화에서 다시 읽고,
        // 시각이 없으면 이미 받은 사본(삭제가 다이브 뒤로 미뤄진 동안 받은 것)을 그대로 둔다.
        publishDepthDiagnosticsContext(nil, clearedAt: Date().timeIntervalSince1970)

        // applicationContext에 남은 wipe 이전 설정/인증 payload도 재적용되지 않게 epoch를 전진.
        defaults.set(command.issuedAt, forKey: "peerPayloadAppliedAt_settings")
        defaults.set(command.issuedAt, forKey: "peerPayloadAppliedAt_tankConfig")
        lastAuthStateAppliedAt = max(lastAuthStateAppliedAt, command.issuedAt)
        defaults.set(lastAuthStateAppliedAt, forKey: Self.authStateAppliedAtKey)

        receivedDiveLog = nil
        receivedSettings = nil
        receivedTankConfig = nil
        lastSyncDate = nil
        pendingSyncCount = 0
        isSyncing = false
        syncCounterGeneration &+= 1
        isSignedInOnPhone = false
        isProOnPhone = false
        proExpiryOnPhone = nil
        entitlementRecord = nil
        watchStoreKitDisagreesWithRecord = false
        currentOwnerToken = nil
        ownerActivatedAt = 0

        // 소거 작업 후에 command tombstone을 기록 — 작업 중 프로세스가 종료되면
        // transferUserInfo 복제가 다음 실행에서 다시 적용해 나머지 소거를 완료할 수 있다.
        recordProcessedWipe(command)
        diveLog("🗑 Watch 원격 계정 삭제 완료 command=\(command.commandID.uuidString.prefix(8))")
    }

    // MARK: - v2.0.1 원격 소거 보류

    private static let deferredWipeKey = "WatchRemoteWipe_deferred.v1"

    private func persistDeferredWipe(_ command: RemoteWipeCommand) {
        UserDefaults.standard.set(command.persistedMessage, forKey: Self.deferredWipeKey)
        diveLog("⏳ remote wipe 보류 — 다이브/Ready/복구 중. 유휴 복귀 뒤 재판정·수행 command=\(command.commandID.uuidString.prefix(8))")
    }

    /// 유휴가 되면(또는 앱 시작 시) 보류된 소거를 **다시 판정해** 수행한다. 보류하는 동안 소유자가 바뀌었거나
    /// 같은 명령이 이미 처리됐으면 수락 판정이 거부한다.
    private func performDeferredWipeIfIdle() {
        #if os(watchOS)
        let defaults = UserDefaults.standard
        guard let stored = defaults.dictionary(forKey: Self.deferredWipeKey) else { return }
        guard !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else { return }
        defaults.removeObject(forKey: Self.deferredWipeKey)
        guard let command = RemoteWipeCommand(message: stored) else { return }
        let decision = RemoteWipeAcceptance.evaluate(
            command: command,
            currentOwnerToken: currentOwnerToken,
            ownerActivatedAt: ownerActivatedAt,
            lastProcessedAt: lastProcessedWipeAt,
            processedCommandIDs: processedWipeCommandIDs
        )
        guard decision == .accept else {
            diveLog("⚠️ 보류된 remote wipe 거부(\(String(describing: decision))) command=\(command.commandID.uuidString.prefix(8))")
            return
        }
        performRemoteWipe(command)
        #endif
    }

    private func recordProcessedWipe(_ command: RemoteWipeCommand) {
        let defaults = UserDefaults.standard
        var ordered = defaults.stringArray(forKey: Self.processedWipeIDsKey) ?? []
        ordered.removeAll { $0 == command.commandID.uuidString }
        ordered.append(command.commandID.uuidString)
        ordered = Array(ordered.suffix(32))
        processedWipeCommandIDs = Set(ordered.compactMap { UUID(uuidString: $0) })
        lastProcessedWipeAt = max(lastProcessedWipeAt, command.issuedAt)
        defaults.set(ordered, forKey: Self.processedWipeIDsKey)
        defaults.set(lastProcessedWipeAt, forKey: Self.lastProcessedWipeAtKey)
    }
}

// MARK: - WCSessionDelegate

extension WatchConnectivityManager: WCSessionDelegate {
    
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            #if os(iOS)
            self.isPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
            #endif
            self.isReachable = session.isReachable

            if let error = error {
                diveError("WCSession activation failed: \(error.localizedDescription)")
                // 재시도 (최대 3회)
                if self.activationRetryCount < self.maxActivationRetries {
                    self.activationRetryCount += 1
                    let delay = Double(self.activationRetryCount) * 2.0  // 2, 4, 6초
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        diveLog("🔄 Retrying WCSession activation (attempt \(self.activationRetryCount))")
                        self.session?.activate()
                    }
                }
            } else {
                diveLog("✅ WCSession activated: \(activationState.rawValue)")
                self.activationRetryCount = 0
                // 2.2.2 (160): 이 워치 앱의 버전을 아이폰에 알린다 — 아래 어떤 context 쓰기보다 먼저.
                self.publishAppVersionContext()
                // 활성화 성공 시 오프라인 큐 드레인
                self.drainPendingQueue()
                // v1.2 (2026-06 실사용 점검): 미전송 AI 샘플 파일도 재전송
                self.drainPendingSampleTransfers()
                // v1.1.4 (2026-06): 미전송 Debug CSV도 재전송
                self.drainPendingDebugCSV()
                // v1.1.4 (2026-07, 리뷰 P3): 활성화 전 실패로 보류된 설정/탱크 재푸시(iPhone 복사본과 대칭).
                self.drainPendingActivationPayloads(reason: "activation completed")
                // 2.2 (오너 결정 §15): 이 워치의 수심 능력을 아이폰에 알린다 — 아이폰 모드 선택이 스쿠버를 막을지 정한다.
                self.publishDepthCapabilityContext()
                // 저장된 수심 경로 진단 스냅샷도 — 다이브 중 앱이 끝나 세션 끝에서 보내지 못한 실패 기록이 여기서 간다.
                self.publishDepthDiagnosticsContext(WatchDepthDiagnostics.storedData())
            }

            // Watch: activation 완료 시 Application Context에서 모든 상태 로드
            // (Watch 앱이 재시작되거나 처음 실행될 때 iPhone이 보낸 최신 context 적용)
            #if os(watchOS)
            let receivedContext = session.receivedApplicationContext

            // 인증 상태 로드
            if let authState = receivedContext["authState"] as? [String: Any] {
                self.updateAuthState(from: authState)
            }

            // 설정 로드 (conservativeLevel, diveMode, ppO2 등)
            // v1.1.4 (2026-07, 실사용 감사 HIGH): 신선도 게이트 — 이 replay는 '마지막으로 보낸' context를
            //   앱 실행마다 재배달하므로, 게이트 없이는 워치에서 더 최근에 바꾼 가스/GF/ppO2가 며칠 묵은
            //   폰 설정으로 조용히 롤백됐다(shouldApplyPeerPayload 주석 참조).
            if let settingsData = receivedContext["settings"] as? Data,
               self.shouldApplyPeerPayload(kind: "settings", sentAt: receivedContext["settingsSentAt"] as? Double) {
                do {
                    let settings = try JSONDecoder().decode(AppSettings.self, from: settingsData)
                    self.receivedSettings = settings
                    diveLog("✅ Watch startup: loaded settings from applicationContext")

                    NotificationCenter.default.post(
                        name: .SettingsReceived,
                        object: settings
                    )
                    self.markPeerPayloadApplied(kind: "settings", sentAt: receivedContext["settingsSentAt"] as? Double)
                } catch {
                    diveError("Watch startup: failed to decode settings: \(error)")
                }
            }

            // 탱크 설정 로드 (가스 종류, O₂%, 탱크 용량 등)
            if let tankData = receivedContext["tankConfig"] as? Data,
               self.shouldApplyPeerPayload(kind: "tankConfig", sentAt: receivedContext["tankConfigSentAt"] as? Double) {
                do {
                    let tankConfig = try JSONDecoder().decode(TankConfig.self, from: tankData)
                    self.receivedTankConfig = tankConfig
                    diveLog("✅ Watch startup: loaded tankConfig from applicationContext")

                    NotificationCenter.default.post(
                        name: .TankConfigReceived,
                        object: tankConfig
                    )
                    self.markPeerPayloadApplied(kind: "tankConfig", sentAt: receivedContext["tankConfigSentAt"] as? Double)
                } catch {
                    diveError("Watch startup: failed to decode tankConfig: \(error)")
                }
            }

            // v1.1.4 (2026-06): 히든 개발자모드 플래그 로드 — Release 빌드에서 진단 CSV 수집 여부 결정.
            self.applyDeveloperModeFlag(from: receivedContext)
            #endif
        }
    }

    #if os(watchOS)
    /// v1.1.4 (2026-06): iPhone이 보낸 applicationContext에서 개발자모드 플래그를 읽어 워치 UserDefaults에 반영.
    /// DiveMainView.isDiagnosticLoggingEnabled가 이 값을 읽어 Release에서도 진단 CSV 수집을 켠다.
    private func applyDeveloperModeFlag(from context: [String: Any]) {
        guard let enabled = context["developerMode"] as? Bool else { return }
        UserDefaults.standard.set(enabled, forKey: "developerModeUnlocked")
        diveLog("🔧 Watch developer-mode flag synced from iPhone: \(enabled)")
    }
    #endif
    
    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {
        diveLog("⚠️ WCSession became inactive")
    }
    
    func sessionDidDeactivate(_ session: WCSession) {
        diveLog("⚠️ WCSession deactivated")
        session.activate()
    }
    #endif
    
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
            diveLog("📡 Watch reachability changed: \(session.isReachable)")

            // 연결 가능해지면 오프라인 큐 드레인
            if session.isReachable {
                self.drainPendingQueue()
                // v1.2 (2026-06 실사용 점검): 미전송 AI 샘플 파일도 재전송
                self.drainPendingSampleTransfers()
                // v1.1.4 (2026-06): 미전송 Debug CSV도 재전송
                self.drainPendingDebugCSV()
                // v1.1.4 (리뷰 P3 후속): 활성화 이후 실패로 보류된 설정/탱크도 drain(iPhone 복사본과 대칭)
                self.drainPendingActivationPayloads(reason: "peer became reachable")
            }
        }
    }

    // MARK: - File Transfer Completion (v4.0.3)
    //
    // Watch → iPhone 파일 전송 완료/실패 콜백.
    // 이전: DiveLogStore.markSynced를 transferFile 직후 호출 → 실패 시에도 synced 마킹됨 (데이터 손실 위험)
    // 수정: didFinish가 success 콜백이 들어왔을 때만 markSynced → 실패 시 다음 syncUnsyncedToiPhone에서 자동 재시도
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        DispatchQueue.main.async {
            let metadata = fileTransfer.file.metadata
            let isDiveLog = (metadata?["type"] as? String) == "diveLog"

            if let error = error {
                diveError("WCSession file transfer failed: \(error.localizedDescription)")
                if isDiveLog, let logIdString = metadata?["logId"] as? String {
                    // 실패 → markSynced 호출 안 함 → 다음 startup syncUnsyncedToiPhone에서 재전송
                    diveLog("⚠️ Dive log transfer failed (id=\(logIdString)) — will retry on next launch")
                    // v1.1.2 (2026-06): 송신측(watch) didFinish는 카운터를 줄이지 않아 isSyncing이 영구히 true로 남았음.
                    //   실패해도 전송 자체는 '완료(finished)'이므로 카운터를 줄여 스피너 고착을 막는다(재전송은 다음 실행에서).
                    self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                    if self.pendingSyncCount <= 0 {
                        self.isSyncing = false
                    }
                }
                if (metadata?["type"] as? String) == "diveSamples" {
                    // v1.2 (2026-06 실사용 점검): 샘플 파일은 Documents에 영속 보관 — 삭제하지 않음.
                    // 다음 activation/reachable 시 drainPendingSampleTransfers가 자동 재전송.
                    diveLog("⚠️ Dive samples transfer failed — kept on disk for retry")
                }
                if (metadata?["type"] as? String) == "debugCSV" {
                    // v2.0.1 (출시 게이트 진단): 진단 CSV 전송 실패는 어떤 재시도 큐에도 들어가지 않아
                    //   그 다이브의 진단이 영영 사라졌다 — enqueuePendingDebugCSV는 세션 미활성 경로에만
                    //   있고, 성공 분기만 파일을 지우므로 파일 자체는 Documents에 남아 있다.
                    //   경로만 되돌려 놓으면 다음 도달 시 drainPendingDebugCSV가 재전송한다.
                    self.enqueuePendingDebugCSV(fileTransfer.file.fileURL.path)
                    diveLog("⚠️ Debug CSV transfer failed — re-queued for retry")
                }
            } else {
                if isDiveLog, let logIdString = metadata?["logId"] as? String,
                   let logId = UUID(uuidString: logIdString) {
                    #if os(watchOS)
                    DiveLogStore.shared.confirmSyncedToiPhone(logId)
                    // v1.1.7 (2차 감사): 경로를 담은 전송이 성공했을 때만 route-synced로 별도 표시 —
                    //   기존엔 route 부착 '이전'의 첫 전송이 찍은 synced 플래그를 근거로 보존 정리가
                    //   워치의 1Hz 수심 사본을 지울 수 있었다(경로 재전송이 실패했어도).
                    if (metadata?["hasRoute"] as? Bool) == true {
                        DiveLogStore.shared.confirmRouteSyncedToiPhone(logId)
                    }
                    diveLog("✅ Dive log delivered to iPhone (id=\(logIdString)) — marked synced")
                    #endif
                    // v1.1.2 (2026-06): 송신측(watch) 성공 시 카운터를 줄이고 0이 되면 isSyncing 해제.
                    //   기존 decrement는 didReceive file:(iPhone 수신 경로)에만 있어 watch 자체 전송엔 절대 안 불렸음 → 스피너/카운터 누적 버그.
                    self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                    if self.pendingSyncCount <= 0 {
                        self.isSyncing = false
                    }
                }
                if (metadata?["type"] as? String) == "diveSamples" {
                    // v1.2 (2026-06 실사용 점검): 전송 성공 → 재전송 레지스트리에서 제거 (파일은 아래에서 삭제)
                    var registry = UserDefaults.standard.dictionary(forKey: self.pendingSamplesKey) ?? [:]
                    registry.removeValue(forKey: fileTransfer.file.fileURL.lastPathComponent)
                    UserDefaults.standard.set(registry, forKey: self.pendingSamplesKey)
                }
                // 임시 파일 정리
                let fileURL = fileTransfer.file.fileURL
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    // MARK: - Receive Messages
    
    func session(_ session: WCSession, didReceiveMessage message: [String : Any]) {
        DispatchQueue.main.async {
            self.handleReceivedMessage(message)
        }
    }
    
    func session(_ session: WCSession, didReceiveMessage message: [String : Any], replyHandler: @escaping ([String : Any]) -> Void) {
        DispatchQueue.main.async {
            self.handleReceivedMessage(message)
            replyHandler(["status": "received"])
        }
    }
    
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        DispatchQueue.main.async {
            self.handleReceivedMessage(applicationContext)
            // v1.1.4 (2026-06): 앱 실행 중 개발자모드 on/off 갱신도 즉시 반영(진단 CSV 수집 게이트).
            self.applyDeveloperModeFlag(from: applicationContext)
        }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            let data = try Data(contentsOf: file.fileURL)
            
            if let metadata = file.metadata, metadata["type"] as? String == "diveLog" {
                let log = try JSONDecoder().decode(DiveLog.self, from: data)
                DispatchQueue.main.async {
                    self.receivedDiveLog = log
                    self.lastSyncDate = Date()
                    self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                    // 모든 파일 전송 완료 시에만 isSyncing 해제
                    if self.pendingSyncCount <= 0 {
                        self.isSyncing = false
                    }
                    diveLog("✅ Received dive log from Watch: \(log.date)")

                    // 수신 완료 알림 전송
                    NotificationCenter.default.post(
                        name: .DiveLogReceived,
                        object: log
                    )
                }
            }
        } catch {
            diveError("Failed to receive file: \(error)")
            DispatchQueue.main.async {
                self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                if self.pendingSyncCount <= 0 {
                    self.isSyncing = false
                }
            }
        }
    }
    
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String : Any] = [:]) {
        DispatchQueue.main.async {
            if let type = userInfo["type"] as? String, type == "diveSummary" {
                // 다이빙 요약 데이터 수신 (transferUserInfo — 보장 전달)
                let logId = userInfo["logId"] as? String ?? "unknown"
                let maxDepth = userInfo["maxDepth"] as? Double ?? 0
                let duration = userInfo["duration"] as? TimeInterval ?? 0
                diveLog("✅ Received dive summary via userInfo: id=\(logId), maxDepth=\(String(format: "%.1f", maxDepth))m, duration=\(Int(duration))s")

                NotificationCenter.default.post(
                    name: .DiveSummaryReceived,
                    object: userInfo
                )
            } else {
                // 기타 userInfo 처리
                self.handleReceivedMessage(userInfo)
            }
        }
    }

    private func handleReceivedMessage(_ message: [String: Any]) {
        // Phase 5: 다이브 브리프 수신 — 표시 전용 v1(설정 자동 적용 없음).
        // P1-5: version==1 + 값 검증(decoded 내), briefID dedup(재전송 ack만), createdAt
        //   out-of-order 차단(더 오래된 payload는 저장·ack 모두 안 함 — 수락 신호 금지).
        if let type = message["type"] as? String, type == "diveBrief",
           let data = message["data"] as? Data {
            DispatchQueue.main.async {
                guard let brief = DiveBrief.decoded(from: data) else {
                    diveLog("⚠️ DiveBrief 거부 — 버전 불일치/값 범위 밖(보수 원칙, ack 없음)")
                    return
                }
                // P1 재검증: 수락 판정은 DiveBriefAcceptance 순수 함수 단일 소스(테스트됨) —
                //   tombstone·clearedAt epoch·시간 창·dedup·out-of-order 일괄 처리.
                switch DiveBriefAcceptance.evaluate(brief: brief,
                                                    existing: self.pendingDiveBrief,
                                                    clearedAt: self.briefClearedAt,
                                                    consumedIDs: self.consumedBriefIDs) {
                case .accept:
                    self.pendingDiveBrief = brief
                    UserDefaults.standard.set(data, forKey: Self.pendingDiveBriefKey)   // 콜드 런치 표시용
                    self.session?.transferUserInfo(["type": "diveBriefAck",
                                                    "briefID": brief.briefID.uuidString])
                    diveLog("📋 DiveBrief received (\(brief.briefID.uuidString.prefix(8))) — target \(brief.targetDepth)m/\(brief.bottomTimeMin)min \(brief.gasLabel)")
                case .duplicateAck:
                    self.session?.transferUserInfo(["type": "diveBriefAck",
                                                    "briefID": brief.briefID.uuidString])
                case .reject(let why):
                    diveLog("⚠️ DiveBrief 거부(\(why)) — ack 없음")
                }
            }
            return
        }
        // 계정 삭제 — iPhone에서 wipe 명령 수신 시 워치 로컬 데이터 제거(개인정보·GDPR).
        if let type = message["type"] as? String, type == "wipeAllData" {
            guard let command = RemoteWipeCommand(message: message) else {
                diveLog("⚠️ 형식이 불완전한 remote wipe 거부 — commandID/ownerToken/issuedAt 필수")
                return
            }
            let decision = RemoteWipeAcceptance.evaluate(
                command: command,
                currentOwnerToken: currentOwnerToken,
                ownerActivatedAt: ownerActivatedAt,
                lastProcessedAt: lastProcessedWipeAt,
                processedCommandIDs: processedWipeCommandIDs
            )
            guard decision == .accept else {
                diveLog("⚠️ remote wipe 거부(\(String(describing: decision))) command=\(command.commandID.uuidString.prefix(8))")
                return
            }
            // v2.0.1 (감사 3라운드 완전성 비평 + 추가 확인): 이 소거에는 다이브 가드가 없었다. 설정·탱크를 기본값으로
            //   덮고(라이브 ppO₂ 경고가 EAN32 34 m에서 꺼진다) 조직 부하·비행금지 이력·크래시 복구 키까지 지운다 —
            //   다이브 중 도착하면 전부 상해 방향이다. 삭제 요청 자체는 수행해야 하므로, 창 안에서는 영속해 두고
            //   유휴가 되면(WatchBecameIdleForDeferredWork) 다시 판정해 수행한다.
            #if os(watchOS)
            if WatchSettingsManager.shared.isSessionOrRecoveryWindowActive {
                persistDeferredWipe(command)
                return
            }
            #endif
            performRemoteWipe(command)
            return
        }
        // 설정 수신
        // v1.1.4 (2026-07, 실사용 감사 HIGH): 신선도 게이트 — didReceiveApplicationContext는 다른 키
        //   (developerMode 등) 병합 갱신 때도 옛 settings 블롭을 함께 재배달하므로, 게이트 없이는 라이브
        //   경로로도 stale 설정이 재적용됐다(shouldApplyPeerPayload 주석 참조).
        if let settingsData = message["settings"] as? Data,
           self.shouldApplyPeerPayload(kind: "settings", sentAt: message["settingsSentAt"] as? Double) {
            do {
                let settings = try JSONDecoder().decode(AppSettings.self, from: settingsData)
                self.receivedSettings = settings
                self.lastSyncDate = Date()
                diveLog("✅ Received settings")

                NotificationCenter.default.post(
                    name: .SettingsReceived,
                    object: settings
                )
                self.markPeerPayloadApplied(kind: "settings", sentAt: message["settingsSentAt"] as? Double)
            } catch {
                diveError("Failed to decode settings: \(error)")
            }
        }

        // 탱크 설정 수신
        if let tankData = message["tankConfig"] as? Data,
           self.shouldApplyPeerPayload(kind: "tankConfig", sentAt: message["tankConfigSentAt"] as? Double) {
            do {
                let tankConfig = try JSONDecoder().decode(TankConfig.self, from: tankData)
                self.receivedTankConfig = tankConfig
                self.lastSyncDate = Date()
                diveLog("✅ Received tank config")

                NotificationCenter.default.post(
                    name: .TankConfigReceived,
                    object: tankConfig
                )
                self.markPeerPayloadApplied(kind: "tankConfig", sentAt: message["tankConfigSentAt"] as? Double)
            } catch {
                diveError("Failed to decode tank config: \(error)")
            }
        }
        
        // 실시간 데이터 수신
        if let realtimeData = message["realtimeData"] as? [String: Any] {
            diveLog("📊 Received realtime data: \(realtimeData)")
            
            NotificationCenter.default.post(
                name: .RealtimeDataReceived,
                object: realtimeData
            )
        }
        
        // 동기화 요청 수신
        if let syncRequest = message["syncRequest"] as? String, syncRequest == "logs" {
            diveLog("📥 Received sync request from iPhone")

            NotificationCenter.default.post(
                name: .SyncLogsRequested,
                object: nil
            )
        }

        // v1.2 (2026-06 실사용 점검): iPhone 설정 "모든 데이터 동기화" — 전체 재전송 요청.
        // iPhone 교체/앱 재설치 후 syncedToiPhoneIDs 마킹 때문에 클라우드에 없던 로그가
        // 새 iPhone에 영원히 도달 못 하던 문제의 복구 경로. 마킹 초기화 후 모든 로그 재전송.
        // (자동 동기화 경로는 기존 "logs"를 유지 — 재연결마다 전체 재전송되는 폭주 방지)
        if let syncRequest = message["syncRequest"] as? String, syncRequest == "allLogs" {
            diveLog("📥 Received FULL resync request from iPhone — resending all logs")
            #if os(watchOS)
            DispatchQueue.main.async {
                DiveLogStore.shared.resendAllLogsToiPhone()
            }
            #endif
        }

        // 인증/구독 상태 수신 (iPhone → Watch)
        if let authState = message["authState"] as? [String: Any] {
            updateAuthState(from: authState)
        }
    }

    // MARK: - Auth State Update (Watch)

    /// iPhone에서 받은 인증 상태를 업데이트하고 UserDefaults에 저장
    /// v5 r (2026-05-29) 단독작동 안정성: 키가 실제로 존재할 때만 갱신.
    ///   이전엔 `?? false`로 디폴트 처리 → isPro/isSignedIn 키가 없는 부분/빈 applicationContext가
    ///   수신되면 캐시된 인증·구독 상태가 false로 덮어써졌음. 다이빙 중 아이폰 unreachable 상태에서
    ///   빈 context가 처리되면 워치 단독 인증이 풀려 다이브 화면이 인증 게이트로 바뀌는 치명적 문제.
    ///   → 키가 명시적으로 올 때만 갱신하고, 없으면 기존(캐시) 값 유지.
    private func updateAuthState(from authState: [String: Any]) {
        let sentAt = authState["timestamp"] as? TimeInterval
        // wipe 전 applicationContext/sendMessage가 뒤늦게 도착해 삭제된 owner/인증을
        // 복원하지 못하게 스탬프를 순서 게이트로 사용한다. 기준선 후의 unstamped legacy도 거부.
        if lastAuthStateAppliedAt > 0 {
            guard let sentAt, sentAt > lastAuthStateAppliedAt else {
                diveLog("⏭️ Stale/unstamped authState skipped after auth epoch")
                return
            }
        }

        var changed = false
        if let signedIn = authState["isSignedIn"] as? Bool {
            isSignedInOnPhone = signedIn
            UserDefaults.standard.set(signedIn, forKey: "WatchAuthState_isSignedIn")
            changed = true
            // P1-5: 로그아웃 전파 시 워치 측 브리프 잔존 제거 (개인정보 — 계획 데이터 포함 가능).
            if !signedIn {
                clearPendingDiveBrief()
                currentOwnerToken = nil
                ownerActivatedAt = 0
                UserDefaults.standard.removeObject(forKey: Self.ownerTokenKey)
                UserDefaults.standard.removeObject(forKey: Self.ownerActivatedAtKey)
            } else if let token = authState["ownerToken"] as? String,
                      !token.isEmpty, let sentAt {
                // 같은 계정이 삭제 후 재가입한 경우도 새 auth push 시각을 활성 경계로 삼아
                // 이전 계정 삭제 wipe 복제가 재가입 데이터를 지우지 못하게 한다.
                currentOwnerToken = token
                ownerActivatedAt = sentAt
                UserDefaults.standard.set(token, forKey: Self.ownerTokenKey)
                UserDefaults.standard.set(sentAt, forKey: Self.ownerActivatedAtKey)
            }
        }
        // watch-expiry-clear (v1.2, 2026-06 P0): isPro 키 존재 = 아이폰의 '완전한 인증 push'
        //   (isPro 키가 없는 부분/빈 context와 구별됨). 이 경우에만 만료시각 동기화 규칙을 강화한다.
        let hasFullAuthPush = (authState["isPro"] != nil)
        if let pro = authState["isPro"] as? Bool {
            isProOnPhone = pro
            UserDefaults.standard.set(pro, forKey: "WatchAuthState_isPro")
            changed = true
        }
        // watch-sub-cache-expiry: 만료시각은 '키가 명시적으로 올 때만' 갱신(standalone-safe — 기존 isPro 규칙과 동일).
        //   만료시각 키가 없는 push(빈/부분 context)는 캐시된 만료시각을 유지한다.
        if let exp = authState["proExpiry"] as? TimeInterval {
            proExpiryOnPhone = Date(timeIntervalSince1970: exp)
            UserDefaults.standard.set(exp, forKey: "WatchAuthState_proExpiry")
            changed = true
        } else if hasFullAuthPush {
            // watch-expiry-clear (v1.2, 2026-06 P0): 완전한 인증 push인데 proExpiry 키가 빠졌다면
            //   = 아이폰이 만료시각을 의도적으로 생략(유예/과거만료 정리 후 isPro=true 상태).
            //   stale한 과거 만료시각이 남아 있으면 effectiveIsPro가 false로 떨어져 새 다이빙이
            //   막히므로 캐시를 비운다. (부분/빈 context엔 isPro 키가 없어 이 분기에 들어오지 않음 → standalone-safe)
            if proExpiryOnPhone != nil || UserDefaults.standard.object(forKey: "WatchAuthState_proExpiry") != nil {
                proExpiryOnPhone = nil
                UserDefaults.standard.removeObject(forKey: "WatchAuthState_proExpiry")
                changed = true
            }
        }
        // v2.2 (2026-09-27, §14): 권한 기록 갱신. 2.2 폰은 근거·만료·판정 시각을 담은 사전을 보내고, 그 이전 폰은
        //   isPro(+미래 만료)만 보낸다 — 두 형식 모두 같은 병합 규칙으로 들어간다(WatchEntitlementPolicy.merge).
        //   isPro 키가 없는 부분/빈 context는 어느 쪽에도 해당하지 않아 기록을 건드리지 않는다(standalone-safe).
        if let wireDict = authState[EntitlementWire.payloadKey] as? [String: Any],
           let wire = EntitlementWire(dictionary: wireDict) {
            applyEntitlement(WatchEntitlementPolicy.record(fromPhone: wire, now: Date()))
            changed = true
        } else if let pro = authState["isPro"] as? Bool {
            let legacyExpiry = (authState["proExpiry"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
            applyEntitlement(WatchEntitlementPolicy.legacyRecord(
                isPro: pro, proExpiry: legacyExpiry,
                appliedAt: sentAt.map { Date(timeIntervalSince1970: $0) } ?? Date(),
                source: .phone, now: Date()))
        }
        if changed {
            if let sentAt, sentAt > lastAuthStateAppliedAt {
                lastAuthStateAppliedAt = sentAt
                UserDefaults.standard.set(sentAt, forKey: Self.authStateAppliedAtKey)
            }
            diveLog("🔐 Watch auth state updated: signedIn=\(isSignedInOnPhone), pro=\(isProOnPhone), proExpiry=\(proExpiryOnPhone?.description ?? "nil")")
        } else {
            diveLog("🔐 authState received with no recognized keys — keeping cached state (standalone safe)")
        }
    }
}
