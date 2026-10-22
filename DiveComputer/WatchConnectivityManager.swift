//
//  WatchConnectivityManager.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import Foundation
import WatchConnectivity
import Combine

extension Notification.Name {
    /// v1.1.5 (2026-07): 워치가 '인증 상태 재시도'를 요청했을 때 — iPhone이 entitlement를 재검증하고
    ///   최신 만료시각을 강제로 워치에 다시 푸시하도록 관찰자(ContentView)에 알린다.
    static let watchRequestedAuthRefresh = Notification.Name("watchRequestedAuthRefresh")
}

/// Apple Watch와 iPhone 간 데이터 동기화 관리
final class WatchConnectivityManager: NSObject, ObservableObject {
    
    static let shared = WatchConnectivityManager()
    
    // MARK: - Published Properties
    
    @Published var isReachable: Bool = false
    @Published var isPaired: Bool = false
    @Published var isWatchAppInstalled: Bool = false
    /// 2.2 (오너 결정 §15): 페어링된 워치가 보고한 수심 능력(없으면 nil = 모름). 모드 선택이 스쿠버 안내에 쓴다.
    ///   출처는 WCSession이 보관하는 receivedApplicationContext — 새 영속 키 없음(PairedWatchDepthCapability.swift).
    @Published var pairedWatchDepthCapability: PairedWatchDepthCapability?
    /// 2.2.2 (160): 페어링된 워치 앱이 보고한 버전. 워치 앱이 아이폰 앱보다 옛 버전이면 Today가 안내한다(PairedWatchAppVersion.swift).
    ///   수심 능력과 같은 수명 · 영속하지 않는다(WCSession이 받은 context를 보관한다).
    @Published var pairedWatchAppVersion: PairedWatchAppVersion = .unknown

    // 동기화된 데이터
    @Published var receivedDiveLog: DiveLog?
    @Published var receivedSettings: AppSettings?
    @Published var receivedTankConfig: TankConfig?
    // 자동 동기화 상태
    @Published var lastSyncDate: Date?
    @Published var pendingSyncCount: Int = 0
    @Published var isSyncing: Bool = false
    
    // MARK: - Private Properties
    
    private var session: WCSession?

    /// 활성화 실패 시 재시도 (최대 3회)
    private var activationRetryCount = 0
    private let maxActivationRetries = 3

    // v1.1.4 (2026-07, 리뷰 P3): 활성화 전/일시 실패로 context에 못 실은 최신 설정/탱크 보류 —
    //   활성화 완료/설치/도달성 변화 시 재푸시. 재푸시는 새 스탬프라 수신 게이트상 멱등,
    //   최신 값만 유지(연속 편집은 마지막이 승리).
    // v1.1.4 (2026-07, 후속 P3): RAM → UserDefaults 영속(didSet) + init 재수화 — 드레인 전에 앱이
    //   종료되면 보류분이 사라지고, reconnect sync(syncWithWatch)는 설정/탱크를 재푸시하지 않아
    //   워치가 옛 설정에 머물던 엣지(미설치/페어링/비활성 세션 중 편집) 봉합.
    // v1.1.4 (2026-07, 후속 P2): payload와 '원래 편집 시각(sentAt)'을 함께 보존 — 재전송이 새 스탬프를
    //   민팅하면 실패했던 옛 로컬 편집이 '방금 만든 최신'으로 둔갑해, 그 사이 상대 기기의 더 새 편집
    //   (가스/O₂/GF 포함)을 게이트에서 이겨버렸다. 드레인은 원 스탬프로 재전송 → 상대가 더 새로 편집했다면
    //   수신 게이트가 정당하게 거부한다.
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

    private func persistPendingActivation<T: Encodable>(_ value: T?, key: String) {
        if let value = value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private override init() {
        super.init()

        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
            session?.activate()
        }

        // v1.1.4 (2026-07, 후속 P3): 이전 프로세스에서 드레인 전 종료로 남은 보류분 재수화 —
        //   활성화 완료 콜백의 drainPendingActivationPayloads가 재푸시한다. (init 내 대입은 didSet
        //   미발화 — 영속값 그대로 유지.)
        if let data = UserDefaults.standard.data(forKey: Self.pendingActivationSettingsKey),
           let decoded = try? JSONDecoder().decode(PendingPayload<AppSettings>.self, from: data) {
            self.pendingActivationSettings = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.pendingActivationTankKey),
           let decoded = try? JSONDecoder().decode(PendingPayload<TankConfig>.self, from: data) {
            self.pendingActivationTankConfig = decoded
        }
    }

    // MARK: - Auth/Subscription State (iPhone → Watch)

    /// iPhone → Watch: 인증 및 구독 상태 전송
    /// v2.2 (2026-09-27, §14): `entitlement`(근거·만료·판정 시각)를 함께 싣는다 — 2.2 워치는 이것으로 자기 권한 기록을
    ///   갱신하고, 기존 isPro/proExpiry 키는 2.2 이전 워치 빌드를 위해 그대로 보낸다.
    func sendAuthState(isSignedIn: Bool, isPro: Bool, proExpiry: Date? = nil, entitlement: EntitlementWire? = nil) {
        // v1.2 (2026-06 실사용 점검): 마지막 상태를 캐시 — 워치 앱이 '구독 이후'에 설치되거나
        //   워치 게이트의 재시도 요청이 올 때 UI 트리거 없이 재전송하기 위함.
        //   (워치 미설치 상태에서는 updateApplicationContext가 실패해 컨텍스트가 큐잉되지 않음)
        // watch-sub-cache-expiry: 만료시각(epoch초)도 캐시 — 재전송 경로(resendCachedAuthState)에서도 유지.
        let issuedAt = Date().timeIntervalSince1970
        let ownerToken = isSignedIn ? AuthManager.currentOwnerToken() : nil
        var cache: [String: Any] = ["isSignedIn": isSignedIn, "isPro": isPro]
        if let proExpiry { cache["proExpiry"] = proExpiry.timeIntervalSince1970 }
        if let ownerToken { cache["ownerToken"] = ownerToken }
        // v2.2 (§14): 판정 시각(verifiedAt)째로 캐시 — 재전송이 새 timestamp로 나가도 판정 시각은 원래 값이라,
        //   워치가 더 새로 확인한 권한(워치 자체 StoreKit)을 옛 판정으로 덮지 않는다.
        if let entitlement { cache[EntitlementWire.payloadKey] = entitlement.dictionary }
        UserDefaults.standard.set(cache, forKey: "PhoneLastSentAuthState")
        guard let session = session else { return }

        // watch-sub-cache-expiry: 만료시각이 있을 때만 키를 실어 보낸다 — 워치는 키가 명시적으로
        //   올 때만 갱신(standalone-safe). nil(만료 없음)이면 워치는 기존 push isPro만 따른다.
        var authStatePayload: [String: Any] = [
            "isSignedIn": isSignedIn,
            "isPro": isPro,
            "timestamp": issuedAt
        ]
        if let proExpiry { authStatePayload["proExpiry"] = proExpiry.timeIntervalSince1970 }
        if let entitlement { authStatePayload[EntitlementWire.payloadKey] = entitlement.dictionary }
        // raw Sign in with Apple ID는 절대 WatchConnectivity로 전송하지 않는다.
        // ownerToken은 app-salted SHA-256이며, 지연 wipe가 새 계정을 지우지 못하게 범위를 한정한다.
        if let ownerToken { authStatePayload["ownerToken"] = ownerToken }
        let authInfo: [String: Any] = ["authState": authStatePayload]

        // Application Context로 전송 (Watch가 꺼져 있어도 다음 실행 시 수신)
        do {
            // 기존 context와 병합
            var context = session.applicationContext
            context["authState"] = authInfo["authState"]
            try session.updateApplicationContext(context)
            dlog("✅ Auth state sent to Watch: signedIn=\(isSignedIn), pro=\(isPro)")
        } catch {
            dlog("❌ Failed to send auth state: \(error.localizedDescription)")
        }

        // 실시간 전송도 시도 (Watch가 켜져 있으면 즉시 반영)
        if session.isReachable {
            session.sendMessage(authInfo, replyHandler: nil, errorHandler: { error in
                dlog("❌ Failed to send auth state message: \(error.localizedDescription)")
            })
        }
    }

    /// v1.2 (2026-06 실사용 점검): 캐시된 인증/구독 상태 재전송.
    ///   호출 시점: ① 워치 앱 설치 감지(sessionWatchStateDidChange) ② 워치 게이트 재시도 요청 수신
    ///   ③ 워치 reachable 전환. 캐시가 없으면 아무것도 보내지 않음
    ///   (워치의 기존 캐시를 false로 덮어 잠그지 않게 — 보수적).
    func resendCachedAuthState(reason: String) {
        guard let cached = UserDefaults.standard.dictionary(forKey: "PhoneLastSentAuthState"),
              let isSignedIn = cached["isSignedIn"] as? Bool,
              let isPro = cached["isPro"] as? Bool else {
            dlog("ℹ️ No cached auth state to resend (\(reason))")
            return
        }
        // watch-sub-cache-expiry: 캐시된 만료시각(epoch초)도 함께 재전송 — 누락 시 워치 만료판정 손실 방지.
        let proExpiry = (cached["proExpiry"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
        // v2.2 (§14): 캐시된 권한도 원래 판정 시각 그대로 재전송(없으면 2.2 이전 캐시 — legacy 키만).
        let entitlement = (cached[EntitlementWire.payloadKey] as? [String: Any]).flatMap(EntitlementWire.init(dictionary:))
        dlog("🔁 Re-sending cached auth state (\(reason)): signedIn=\(isSignedIn), pro=\(isPro)")
        sendAuthState(isSignedIn: isSignedIn, isPro: isPro, proExpiry: proExpiry, entitlement: entitlement)
    }

    /// v2.2 (2026-09-27, 오너 결정 §14): 워치의 재확인 요청으로 폰 앱이 **백그라운드에서** 깨어났을 때도 StoreKit을 다시
    ///   확인하고 새 판정을 보낸다. 종전엔 캐시 재전송 뒤 `.watchRequestedAuthRefresh`를 게시했는데, 그 관찰자는 뷰
    ///   (DiveComputerApp의 WindowGroup)에 붙어 있어 사용자가 앱을 열지 않은 백그라운드 실행에서는 아무도 받지 않았다 —
    ///   자동 갱신으로 만료만 바뀐 결제자의 워치는 "아이폰 앱을 한 번 열 때까지" 옛 만료에 머물렀다.
    ///   로그인 여부는 마지막으로 보낸 값을 쓴다(백그라운드에서 인증 상태는 바뀌지 않는다). 보낸 적이 없으면 보내지 않는다.
    func refreshEntitlementForWatchInBackground(reason: String) {
        Task { @MainActor in
            await SubscriptionManager.shared.checkEntitlementStatus()
            guard let cached = UserDefaults.standard.dictionary(forKey: "PhoneLastSentAuthState"),
                  let isSignedIn = cached["isSignedIn"] as? Bool else {
                dlog("ℹ️ Entitlement refresh skipped (\(reason)) — no auth state sent yet")
                return
            }
            guard let push = SubscriptionManager.shared.watchAuthPush() else {
                dlog("⏳ Entitlement refresh (\(reason)) — 권한 로딩 중, 음성 푸시 보류")
                return
            }
            dlog("🔁 Entitlement refreshed for watch (\(reason)): pro=\(push.isPro), basis=\(push.entitlement.basis.rawValue)")
            self.sendAuthState(isSignedIn: isSignedIn, isPro: push.isPro, proExpiry: push.proExpiry,
                               entitlement: push.entitlement)
        }
    }

    /// iPhone → Watch: 계정 삭제 시 워치 로컬 데이터 제거 명령(개인정보·GDPR).
    ///   sendMessage(즉시) + transferUserInfo(보장 전달, 워치 꺼져 있어도 다음 실행 시 처리).
    func sendWipeCommand() {
        // P1-5: 계정 삭제 → 대기 중 브리프 전송·ack 상태도 제거(개인정보).
        cancelPendingDiveBriefTransfers()
        guard let ownerToken = AuthManager.currentOwnerToken() else {
            dlog("⚠️ Wipe command not queued — current account owner token unavailable")
            return
        }
        let persistedEpoch = UserDefaults.standard.double(forKey: AuthManager.accountDeletionEpochKey)
        let issuedAt = persistedEpoch > 0 ? persistedEpoch : Date().timeIntervalSince1970
        let commandID = UUID()
        let msg: [String: Any] = [
            "type": "wipeAllData",
            "commandID": commandID.uuidString,
            "ownerToken": ownerToken,
            "issuedAt": issuedAt
        ]

        // 계정에 속한 iPhone 쪽 보류 설정/탱크도 함께 폐기. 안 그러면 계정 삭제 후
        // reachability 콜백이 pending payload를 재전송해 Watch의 기본값을 이전 계정 설정으로 롤백한다.
        pendingActivationSettings = nil
        pendingActivationTankConfig = nil
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.pendingActivationSettingsKey)
        defaults.removeObject(forKey: Self.pendingActivationTankKey)
        defaults.removeObject(forKey: "PhoneLastSentAuthState")
        pendingSyncCount = 0
        isSyncing = false

        guard let session = session else { return }
        session.outstandingFileTransfers.forEach { $0.cancel() }
        // 이전 버전/이전 시도의 wipe가 큐에 남아 새 계정 활성 후 도착하는 창을 축소.
        session.outstandingUserInfoTransfers
            .forEach { $0.cancel() }

        // applicationContext는 취소 API가 없으므로 민감 payload를 제거한 최신 context로 교체.
        // authState는 signed-out으로 명시해 wipe 전/후 어느 순서로 도착해도 이전 인증이 부활하지 않게 한다.
        do {
            var context = session.applicationContext
            for key in ["settings", "settingsSentAt", "tankConfig", "tankConfigSentAt", "developerMode"] {
                context.removeValue(forKey: key)
            }
            context["authState"] = [
                "isSignedIn": false,
                "isPro": false,
                "timestamp": issuedAt
            ]
            try session.updateApplicationContext(context)
        } catch {
            dlog("⚠️ Failed to replace account-scoped Watch context during wipe: \(error.localizedDescription)")
        }

        if session.isReachable {
            session.sendMessage(msg, replyHandler: nil, errorHandler: { error in
                dlog("⚠️ wipe sendMessage failed: \(error.localizedDescription)")
            })
        }
        session.transferUserInfo(msg)   // 보장 전달
        dlog("🗑 Wipe command queued to Watch (\(commandID.uuidString.prefix(8)))")
    }

    // MARK: - Dive Brief (Phase 5 — 신규 메시지 타입만, 기존 타입 불변)

    /// 마지막 워치 수신확인(ack)된 briefID — Plan UI의 '워치 수신 확인됨' 표시용.
    @Published var lastDiveBriefAckID: UUID? = nil

    /// P1-5: 전송 결과 — pairing/미설치/세션 미활성은 failed(큐 표시 금지), 그 외 큐/즉시.
    enum DiveBriefSendResult { case sentLive, queued, failed }

    /// iPhone → Watch: 다이브 브리프 전송 — sendMessage(즉시) + transferUserInfo(보장 전달).
    ///   중복 도착은 워치가 briefID dedup으로 처리. 진행 중 다이빙 반영 없음(표시 전용 v1).
    @discardableResult
    func sendDiveBrief(_ brief: DiveBrief) -> DiveBriefSendResult {
        guard let session = session,
              session.activationState == .activated,
              session.isPaired,
              session.isWatchAppInstalled,
              let data = brief.encoded() else {
            dlog("❌ DiveBrief send failed — 세션 미활성/미페어링/워치 앱 미설치")
            return .failed
        }
        let msg: [String: Any] = ["type": "diveBrief",
                                  "data": data,
                                  "sentAt": Date().timeIntervalSince1970]
        if session.isReachable {
            session.sendMessage(msg, replyHandler: nil, errorHandler: { error in
                dlog("⚠️ diveBrief sendMessage failed: \(error.localizedDescription) — userInfo 큐가 보장 전달")
            })
        }
        session.transferUserInfo(msg)   // offline 큐 — 워치 미착용/미실행이어도 다음 세션에 전달
        dlog("📋 DiveBrief queued to Watch (\(brief.briefID.uuidString.prefix(8)))")
        return session.isReachable ? .sentLive : .queued
    }

    /// P1-5: 로그아웃/계정 삭제 시 브리프 전송 큐·ack 상태 정리 (개인정보 — 계획 데이터 포함 가능).
    func cancelPendingDiveBriefTransfers() {
        lastDiveBriefAckID = nil
        session?.outstandingUserInfoTransfers
            .filter { ($0.userInfo["type"] as? String) == "diveBrief" }
            .forEach { $0.cancel() }
    }

    // MARK: - Send Data Methods

    /// iPhone → Watch: 설정 전송
    /// - Parameter sentAt: 신선도 스탬프. 기본=지금(신규 편집). 보류 재전송(drain)은 '원래 편집 시각'을
    ///   넘겨 stale 편집이 새 스탬프로 둔갑하지 않게 한다(후속 P2).
    func sendSettings(_ settings: AppSettings, sentAt: Double = Date().timeIntervalSince1970) {
        // v1.1.4 (2026-07, 리뷰 P2): reachable이어도 context를 '함께' 갱신 — sendMessage는 일회성.
        //   ⚠️ 델타 감사 HIGH 정정: 'relaunch replay가 RAM 큐 유실을 커버한다'던 이전 주장은 성립하지
        //   않았다 — 스탬프가 큐잉 시점에 기록되어 replay가 자기 스탬프에 stale-skip됐다. 실제 생존
        //   보장은 워치 쪽 pending 큐의 UserDefaults 영속(WatchSettingsManager)이 담당하고, 이 context
        //   상시 갱신은 '미수신'(전송 자체 실패) 케이스의 백스톱이다. 게이트가 중복/역행을 걸러 멱등.
        // v1.1.4 (리뷰 P3): sentAt을 한 번만 생성해 context/message에 공용 — 스탬프 이원화로 남던
        //   echo/stale 판정 경계 제거. (후속 P2: 파라미터로 승격 — drain이 원 스탬프를 전달)
        sendSettingsViaContext(settings, sentAt: sentAt)

        guard let session = session, session.isReachable else { return }

        do {
            let data = try JSONEncoder().encode(settings)
            let message: [String: Any] = ["settings": data, "settingsSentAt": sentAt]

            session.sendMessage(message, replyHandler: { reply in
                dlog("✅ Settings sent to Watch")
            }, errorHandler: { error in
                dlog("❌ Failed to send settings: \(error.localizedDescription)")
            })
        } catch {
            dlog("❌ Failed to encode settings: \(error)")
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

            // v1.1.4 (2026-07, 리뷰 P2): sendSettings와 동일 패턴 — reachable이어도 context를 '항상' 갱신.
            //   워치는 다이빙/Ready 중 받은 탱크 설정을 RAM pending 큐에만 보관하므로, sendMessage 일회성
            //   전송만으로는 워치 앱 종료/메시지 실패 시 Nitrox O₂% 변경이 유실됐다. context가 최신
            //   payload+스탬프를 들고 있으면 relaunch replay가 커버(게이트가 중복 적용을 멱등 처리).
            var context = session.applicationContext
            context["tankConfig"] = data
            context["tankConfigSentAt"] = sentAt
            do {
                try session.updateApplicationContext(context)
                pendingActivationTankConfig = nil   // v1.1.4 P3: 성공 — 보류분 소거
            } catch {
                // v1.1.4 (리뷰 P3): 활성화 전 실패는 보류 → 활성화 완료 시 재푸시(메시지는 계속 시도)
                pendingActivationTankConfig = PendingPayload(payload: tankConfig, sentAt: sentAt)
                dlog("⚠️ Tank config context update failed (queued for re-push on activation; message still attempted): \(error.localizedDescription)")
            }

            if session.isReachable {
                let message: [String: Any] = ["tankConfig": data, "tankConfigSentAt": sentAt]
                session.sendMessage(message, replyHandler: nil, errorHandler: { error in
                    dlog("❌ Failed to send tank config: \(error.localizedDescription)")
                })
            }
        } catch {
            dlog("❌ Failed to encode tank config: \(error)")
        }
    }
    
    /// Watch → iPhone: 다이빙 로그 전송 (자동 백그라운드 전송)
    func sendDiveLog(_ log: DiveLog) {
        guard let session = session else { return }
        
        do {
            let data = try JSONEncoder().encode(log)
            
            // 파일로 전송 (대용량 데이터)
            let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("diveLog_\(log.id.uuidString).json")
            try data.write(to: fileURL)
            
            session.transferFile(fileURL, metadata: ["type": "diveLog", "date": log.date.timeIntervalSince1970, "fileURL": fileURL.absoluteString])
            dlog("✅ Dive log queued for transfer: \(log.date)")

            // 임시 파일은 didFinish 콜백에서 삭제 (전송 완료 보장)

            // 전송 카운트 증가
            DispatchQueue.main.async {
                self.pendingSyncCount += 1
            }
        } catch {
            dlog("❌ Failed to send dive log: \(error)")
        }
    }
    
    /// Watch → iPhone: 여러 다이빙 로그 일괄 전송
    func sendMultipleDiveLogs(_ logs: [DiveLog]) {
        guard !logs.isEmpty else { return }
        
        DispatchQueue.main.async {
            self.isSyncing = true
        }
        
        for log in logs {
            sendDiveLog(log)
        }
        
        dlog("✅ Queued \(logs.count) dive logs for sync")
    }
    
    /// 미동기화된 로그 확인 및 자동 전송
    func syncPendingLogs(from logs: [DiveLog]) {
        #if os(watchOS)
        // Watch에서만 실행
        let lastSyncTime = UserDefaults.standard.double(forKey: "LastLogSyncTimestamp")
        let pendingLogs = logs.filter { $0.date.timeIntervalSince1970 > lastSyncTime }
        
        if !pendingLogs.isEmpty {
            dlog("📤 Syncing \(pendingLogs.count) pending dive logs")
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
        
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }
    
    // MARK: - Private Methods
    
    private func sendSettingsViaContext(_ settings: AppSettings, sentAt: Double = Date().timeIntervalSince1970) {
        guard let session = session else {
            // v1.1.4 P3(+후속 P2): 세션 준비 전 — 원 스탬프와 함께 보류, 활성화 완료 시 재푸시
            pendingActivationSettings = PendingPayload(payload: settings, sentAt: sentAt)
            return
        }

        do {
            let data = try JSONEncoder().encode(settings)
            // v1.1.4 (2026-07, 리뷰 P2): 로컬 변경도 신선도 기준선을 전진(워치 복사본과 대칭) —
            //   이 스탬프보다 오래된 peer payload가 방금의 로컬 편집을 롤백하지 못하게 한다.
            //   (리뷰 P3: sentAt은 호출자(sendSettings)가 만든 값을 message와 공용.)
            advanceLocalBaseline(kind: "settings", sentAt: sentAt)
            // 기존 context와 병합 (다른 키 보존)
            var context = session.applicationContext
            context["settings"] = data
            context["settingsSentAt"] = sentAt   // v1.1.4: 신선도 스탬프
            // v1.1.4 (2026-06): 히든 개발자모드 플래그도 동기화 — 워치가 Release 빌드에서도 진단 CSV 수집
            //   여부를 결정하는 데 사용(정상 사용자는 꺼져 있어 수집 안 함).
            context["developerMode"] = UserDefaults.standard.bool(forKey: "developerModeUnlocked")
            try session.updateApplicationContext(context)
            pendingActivationSettings = nil   // v1.1.4 P3: 성공 — 보류분 소거
            dlog("✅ Settings context updated")
        } catch {
            // v1.1.4 (2026-07, 리뷰 P3): 활성화 전(NotActivated 등) 실패는 드롭하지 않고 보류 —
            //   활성화 완료 콜백이 재푸시한다(후속 P2: 원 스탬프 보존).
            pendingActivationSettings = PendingPayload(payload: settings, sentAt: sentAt)
            dlog("❌ Failed to update settings context (queued for re-push on activation): \(error)")
        }
    }

    /// v1.1.4 (2026-07, 리뷰 P2): 로컬 편집 전송 시 수신 게이트 기준선(peerPayloadAppliedAt_*)을 함께 전진.
    private func advanceLocalBaseline(kind: String, sentAt: Double) {
        let key = "peerPayloadAppliedAt_" + kind
        if sentAt > UserDefaults.standard.double(forKey: key) {
            UserDefaults.standard.set(sentAt, forKey: key)
        }
    }

    // v1.1.4 (2026-07, 실사용 감사 HIGH): 상대 기기 설정/탱크 payload 신선도 게이트 — 워치 복사본과 대칭.
    //   applicationContext 병합 재배달로 stale settings/tankConfig가 재적용되는 것을 차단한다.
    //   스탬프 없는 레거시 payload는 최초 1회만 시딩 적용(신규 설치 시딩 유지).
    func shouldApplyPeerPayload(kind: String, sentAt: Double?) -> Bool {
        // v1.1.4 (리뷰 P3 후속): 순수 '검사'만 — 스탬프 기록은 decode+핸드오프 성공 후
        //   markPeerPayloadApplied가 수행(손상 payload decode 실패 시 재배달이 스킵되던 것 방지).
        let appliedKey = "peerPayloadAppliedAt_" + kind
        let applied = UserDefaults.standard.double(forKey: appliedKey)
        if let sentAt = sentAt {
            if sentAt <= applied {
                dlog("⏭️ Stale \(kind) payload skipped (sentAt=\(sentAt) <= applied=\(applied))")
                return false
            }
            return true
        }
        if applied != 0 {
            dlog("⏭️ Legacy unstamped \(kind) payload skipped (already seeded)")
            return false
        }
        return true
    }

    /// v1.1.4 (2026-07, 리뷰 P3 후속): decode+핸드오프 성공 후에만 적용 스탬프 기록(워치 복사본과 대칭).
    func markPeerPayloadApplied(kind: String, sentAt: Double?) {
        advanceLocalBaseline(kind: kind, sentAt: sentAt ?? 1)
        // v1.1.4 (후속 P2): 더 새로운(>=) peer payload를 적용했으면 같은 kind의 stale 보류 재전송분은
        //   폐기 — 원 스탬프 재전송이라 상대 게이트가 어차피 거부하지만, 무의미한 재전송 자체를 없앤다.
        let peerSentAt = sentAt ?? 1
        if kind == "settings", let pending = pendingActivationSettings, pending.sentAt <= peerSentAt {
            pendingActivationSettings = nil
        }
        if kind == "tankConfig", let pending = pendingActivationTankConfig, pending.sentAt <= peerSentAt {
            pendingActivationTankConfig = nil
        }
    }

    /// v1.1.4 (2026-06): 히든 개발자모드 on/off를 워치에 즉시 동기화(applicationContext 병합).
    /// SettingsView에서 개발자모드 해제 시 호출 → 워치가 다음 다이브부터 진단 CSV 수집을 켠다.
    func syncDeveloperMode() {
        guard let session = session, session.activationState == .activated else { return }
        do {
            var context = session.applicationContext
            context["developerMode"] = UserDefaults.standard.bool(forKey: "developerModeUnlocked")
            try session.updateApplicationContext(context)
            dlog("✅ Developer-mode flag synced to Watch")
        } catch {
            dlog("❌ Failed to sync developer-mode flag: \(error)")
        }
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
            // 2.2.2 리뷰 B3: 페어링이 없거나 워치 앱이 설치돼 있지 않으면 보관된 context는 지금 그 워치의 것이 아니다(워치 앱을 지운 뒤에도 WCSession이 그 context를
            //   남기는지는 문서에 없다) — sessionWatchStateDidChange와 같은 규칙으로 활성화에서도 읽지 않는다. 빈 context는 아래 세 곳 모두 '모름'(없음)으로 읽힌다.
            //   그러지 않으면 새로 시작한 앱이 지워진 워치 앱의 옛 버전·수심 능력·진단을 설정·피드백에 그린다(Today의 카드만 페어링·설치로 가려져 있었다).
            let received: [String: Any] = (self.isPaired && self.isWatchAppInstalled) ? session.receivedApplicationContext : [:]
            // 2.2 (§15): 지금 활성 워치가 마지막으로 보낸 context의 수심 능력(재실행해도 WCSession이 보관한다).
            //   2.2 리뷰: 덮어쓴다 — 키가 없으면 모름. 워치를 바꿨을 때 이전 워치의 판정을 들고 있지 않게.
            self.setPairedWatchDepthCapability(
                PairedWatchDepthCapability.afterActivation(receivedContext: received))
            // 2.2.2 (160): 워치 앱 버전도 같은 수명 — 활성 워치의 보관 context로 덮어쓴다(버전 키가 없고 context가 비어 있지 않으면 '버전 보고 없음').
            self.setPairedWatchAppVersion(PairedWatchAppVersion.afterActivation(receivedContext: received))
            // 수심 경로 진단 스냅샷도 같은 수명 — 지금 활성 워치의 보관 context로 덮어쓴다(키가 없으면 지운다).
            self.setPairedWatchDepthDiagnostics(
                PairedWatchDepthDiagnostics.afterActivation(receivedContext: received,
                                                            deletionEpoch: PairedWatchDepthDiagnostics.deletionEpoch()))

            if let error = error {
                dlog("❌ WCSession activation failed: \(error.localizedDescription)")
                // 재시도 (최대 3회)
                if self.activationRetryCount < self.maxActivationRetries {
                    self.activationRetryCount += 1
                    dlog("🔄 Retrying activation (\(self.activationRetryCount)/\(self.maxActivationRetries))...")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        self.session?.activate()
                    }
                }
            } else {
                self.activationRetryCount = 0
                dlog("✅ WCSession activated: \(activationState.rawValue)")
                // v1.1.4 (2026-06): 활성화 시 현재 개발자모드 플래그를 워치에 동기화(재설치/재시작 복원).
                self.syncDeveloperMode()
                // v1.1.4 (2026-07, 리뷰 P3): 활성화 전 실패로 보류된 설정/탱크 재푸시 — 앱 시작 직후
                //   바꾼 gas/GF가 상대 기기에 유실되지 않게(재푸시는 새 스탬프라 게이트상 멱등).
                self.drainPendingActivationPayloads(reason: "activation completed")
                // v1.1.6 (P2): 활성화 완료 시 캐시된 인증 상태도 재전송 — 초기 updateApplicationContext 실패로
                //   첫 실행에서 워치 인증 게이트(isSignedInOnPhone)가 남는 경우를 복구(설정/탱크 drain과 대칭).
                self.resendCachedAuthState(reason: "activation completed")
            }
        }
    }

    /// v1.1.4 (2026-07, 리뷰 P3 후속): 보류된 설정/탱크 재푸시 — 활성화 완료뿐 아니라 워치 설치/도달성
    ///   변화에서도 drain. updateApplicationContext는 활성화 '이후'에도 미페어링/미설치로 실패할 수 있는데,
    ///   기존엔 그 경우 보류값을 다시 밀어줄 트리거가 없었다. 실패 시 send 경로가 도로 보류하므로 멱등.
    private func drainPendingActivationPayloads(reason: String) {
        if pendingActivationSettings == nil && pendingActivationTankConfig == nil { return }
        dlog("📤 Draining pending settings/tank payloads (\(reason))")
        // v1.1.4 (후속 P2): 원 편집 시각(sentAt)으로 재전송 — 새 스탬프 민팅 시 stale 편집이 그 사이의
        //   더 새 peer 편집을 게이트에서 이겨버렸다. 원 스탬프면 상대 게이트가 정당하게 승부를 가린다.
        if let pending = pendingActivationSettings {
            pendingActivationSettings = nil
            sendSettings(pending.payload, sentAt: pending.sentAt)
        }
        if let pending = pendingActivationTankConfig {
            pendingActivationTankConfig = nil
            sendTankConfig(pending.payload, sentAt: pending.sentAt)
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {
        dlog("⚠️ WCSession became inactive")
    }
    
    func sessionDidDeactivate(_ session: WCSession) {
        dlog("⚠️ WCSession deactivated")
        // 2.2 리뷰: 활성 워치가 바뀌었다 — 이전 워치의 수심 능력을 지운다(재활성화 뒤 새 워치의 context에서 다시 읽는다).
        DispatchQueue.main.async {
            self.setPairedWatchDepthCapability(PairedWatchDepthCapability.afterWatchChange())
            self.setPairedWatchDepthDiagnostics(PairedWatchDepthDiagnostics.afterWatchChange())
            self.setPairedWatchAppVersion(PairedWatchAppVersion.afterWatchChange())
        }
        session.activate()
    }

    // v1.2 (2026-06 실사용 점검): 워치 앱이 '구독 이후'에 설치된 경우 첫 전파 구멍 봉합.
    //   이전: 로그인+구독 시점의 sendAuthState는 워치 미설치로 실패했고, 이후 재전송 트리거가
    //   iPhone 앱 포그라운드뿐이라 새로 설치된 워치 앱이 인증 게이트에 잠겼음.
    //   설치 감지(sessionWatchStateDidChange) 시 캐시된 상태를 즉시 재전송한다.
    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
            dlog("📡 Watch state changed: paired=\(session.isPaired), installed=\(session.isWatchAppInstalled)")
            // 2.2 리뷰: 페어링이 풀렸거나 워치 앱이 지워졌으면 그 워치의 수심 능력은 더 이상 지금의 것이 아니다.
            if !session.isPaired || !session.isWatchAppInstalled {
                self.setPairedWatchDepthCapability(PairedWatchDepthCapability.afterWatchChange())
            }
            // 2.2.2 (160): 워치 앱 버전도 그 워치의 것이다.
            if !session.isPaired || !session.isWatchAppInstalled {
                self.setPairedWatchAppVersion(PairedWatchAppVersion.afterWatchChange())
            }
            // 수심 경로 진단 스냅샷도 그 워치의 것이다 — 함께 지운다.
            if !session.isPaired || !session.isWatchAppInstalled {
                self.setPairedWatchDepthDiagnostics(PairedWatchDepthDiagnostics.afterWatchChange())
            }
            if session.isWatchAppInstalled {
                self.resendCachedAuthState(reason: "watch app installed")
                // v1.1.4 (리뷰 P3 후속): 미설치로 실패해 보류된 설정/탱크도 함께 drain
                self.drainPendingActivationPayloads(reason: "watch app installed")
            }
        }
    }
    #endif

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
            dlog("📡 Watch reachability changed: \(session.isReachable)")
            // v1.2 (2026-06 실사용 점검): 워치 앱이 포그라운드로 올라와 reachable해지면
            //   캐시된 인증/구독 상태를 재전파(멱등) — 구독 이후 설치된 워치의 게이트 자동 해제.
            if session.isReachable {
                self.resendCachedAuthState(reason: "watch became reachable")
                // v1.1.4 (리뷰 P3 후속): 보류된 설정/탱크도 함께 drain
                self.drainPendingActivationPayloads(reason: "watch became reachable")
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
            // 2.2 (§15): 수심 능력은 설정 payload와 독립적인 키 — 신선도 게이트와 무관하게 최신 보고를 쓴다.
            self.setPairedWatchDepthCapability(
                PairedWatchDepthCapability.afterContext(applicationContext, current: self.pairedWatchDepthCapability))
            self.handleReceivedMessage(applicationContext)
            // 2.2.2 (160): 워치 앱 버전 — 버전 키가 있으면 바꾸고, 보고된 값은 키 없는 context가 지우지 않는다.
            self.setPairedWatchAppVersion(
                PairedWatchAppVersion.afterContext(applicationContext, current: self.pairedWatchAppVersion))
            // 수심 경로 진단 스냅샷 — 키가 있을 때만 바꾼다(설정만 담은 context가 지우지 않게).
            self.setPairedWatchDepthDiagnostics(
                PairedWatchDepthDiagnostics.afterContext(applicationContext, current: PairedWatchDepthDiagnostics.load(),
                                                         deletionEpoch: PairedWatchDepthDiagnostics.deletionEpoch()))
        }
    }

    /// 2.2 (오너 결정 §15): 수심 능력을 바꾼다(같으면 발행하지 않는다). 무엇으로 바꿀지는 PairedWatchDepthCapability의
    ///   수명 규칙이 정한다 — 활성화는 덮어쓰기, 같은 워치의 새 context는 키가 있을 때만, 워치 전환·해제는 모름.
    private func setPairedWatchDepthCapability(_ capability: PairedWatchDepthCapability?) {
        guard pairedWatchDepthCapability != capability else { return }
        pairedWatchDepthCapability = capability
        dlog("⌚️ Paired watch depth capability: \(capability?.rawValue ?? "unknown")")
    }

    /// 2.2.2 (160): 워치 앱 버전을 바꾼다(같으면 발행하지 않는다). 무엇으로 바꿀지는 PairedWatchAppVersion의 수명 규칙이 정한다.
    ///   이 setter가 `pairedWatchAppVersion`에 쓰는 유일한 곳이다.
    private func setPairedWatchAppVersion(_ version: PairedWatchAppVersion) {
        guard pairedWatchAppVersion != version else { return }
        pairedWatchAppVersion = version
        dlog("⌚️ Paired watch app version: \(PairedWatchAppVersion.attachmentLine(version))")
    }

    // 수심 경로 진단 스냅샷을 보관 키에 쓴다(같으면 쓰지 않는다). 무엇으로 바꿀지는 PairedWatchDepthDiagnostics의 수명 규칙이 정한다.
    private func setPairedWatchDepthDiagnostics(_ data: Data?) {
        guard PairedWatchDepthDiagnostics.load() != data else { return }
        PairedWatchDepthDiagnostics.save(data)
        dlog("⌚️ Paired watch depth diagnostics: \(data.map { "\($0.count) bytes" } ?? "cleared")")
    }

    // v5 r (2026-05-29): transferUserInfo 보장 전달 핸들러 (이전 누락 — Watch가 보내지만 무시됐었음).
    // 다이브 로그 full data가 들어 있으면 즉시 디코드 → DiveLog 생성. dedup은 logId로.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String : Any] = [:]) {
        DispatchQueue.main.async {
            self.handleReceivedMessage(userInfo)
        }
    }


    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        DispatchQueue.main.async {
            if let error = error {
                dlog("❌ File transfer failed: \(error.localizedDescription)")
                // 실패 시 재전송 시도 (파일이 아직 존재하면)
                let fileURL = fileTransfer.file.fileURL
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    dlog("🔄 Retrying file transfer...")
                    session.transferFile(fileURL, metadata: fileTransfer.file.metadata)
                }
            } else {
                // 전송 완료 후 임시 파일 정리
                let fileURL = fileTransfer.file.fileURL
                try? FileManager.default.removeItem(at: fileURL)

                self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                if self.pendingSyncCount == 0 {
                    self.isSyncing = false
                }
                dlog("✅ File transfer completed")
            }
        }
    }

    /// v1.1.5 (2026-07, 외부 리뷰 P0/P1): 삭제-epoch 수신 게이트 — 로그 '저장'(addDiveLog)만 막으면
    ///   그 이전에 이 파일의 수신 핸들러들이 Live Activity·No-Fly 알림·CSV 저장·샘플 분석/AI 리포트를
    ///   삭제된 다이브 데이터로 재생성했다. 다이브 시각이 있는 payload는 진입점에서 선차단한다.
    ///   AuthManager.deletionEpochApplies()가 사용자 범위를 한정(다른 Apple 계정 로그인 시 비활성).
    private func isPreDeletionDiveData(date: Date) -> Bool {
        guard let epoch = AuthManager.deletionEpochApplies() else { return false }
        return date.timeIntervalSince1970 < epoch
    }

    /// v1.1.5: 다이브 시각이 없는 진단성 payload(디버그 CSV 등)용 게이트 — 삭제 후 24시간 창에서만
    ///   폐기한다(부활 레이스는 수 초~수 분급이라 충분하고, 같은 사용자가 재가입해 오래 쓴 뒤의 새
    ///   진단까지 영구 폐기하지 않기 위한 상한).
    private func isWithinPostDeletionWindow() -> Bool {
        guard let epoch = AuthManager.deletionEpochApplies() else { return false }
        return Date().timeIntervalSince1970 - epoch < 86400
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            let data = try Data(contentsOf: file.fileURL)
            
            if let metadata = file.metadata, metadata["type"] as? String == "diveLog" {
                let log = try JSONDecoder().decode(DiveLog.self, from: data)
                DispatchQueue.main.async {
                    // v1.1.5: 삭제-epoch 게이트 — LA/알림/저장 어떤 것도 발화하기 전에 선차단.
                    guard !self.isPreDeletionDiveData(date: log.date) else {
                        self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                        dlog("🗑 Pre-deletion dive log dropped at receive gate (file): \(log.date)")
                        return
                    }
                    self.receivedDiveLog = log
                    self.lastSyncDate = Date()
                    self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                    dlog("✅ Received dive log from Watch: \(log.date)")

                    // 수신 완료 알림 전송
                    NotificationCenter.default.post(
                        name: .DiveLogReceived,
                        object: log
                    )

                    // 비행금지 시간 Live Activity 시작 (Dynamic Island)
                    if let noFlyDate = log.noFlyUntil, noFlyDate > Date() {
                        NoFlyLiveActivityManager.shared.startNoFlyActivity(
                            maxDepth: log.maxDepth,
                            diveDuration: Int(log.duration),
                            noFlyUntil: noFlyDate
                        )
                        dlog("✈️ No-fly Live Activity started until \(noFlyDate)")
                    }
                }
            }

            // 디버그 CSV 로그 수신
            if let metadata = file.metadata, metadata["type"] as? String == "debugCSV" {
                // v1.1.5: 삭제 후 24h 창에서는 지연 배달된 진단 CSV도 저장하지 않는다(다이브 시각 메타데이터
                //   부재 → 시각 게이트 불가, 창 게이트로 대체 — 부활 레이스는 수 초~분급이라 충분).
                if isWithinPostDeletionWindow() {
                    dlog("🗑 Debug CSV dropped (post-deletion window)")
                } else {
                    let filename = metadata["filename"] as? String ?? "dive_debug_unknown.csv"
                    DebugLogManager.shared.saveReceivedCSV(data: data, filename: filename)
                    dlog("📥 Debug CSV received from Watch: \(filename) (\(data.count / 1024)KB)")
                }
            }

            // AI Analytics: 1Hz 다이빙 샘플 수신 → 자동 분석
            if let metadata = file.metadata, metadata["type"] as? String == "diveSamples" {
                if let samples = DiveSampleBuffer.decode(from: data) {
                    let sampleCount = metadata["sampleCount"] as? Int ?? samples.count
                    let dateStr = metadata["diveDate"] as? String
                    let rawDiveDate: Date = {
                        if let str = dateStr {
                            return ISO8601DateFormatter().date(from: str) ?? Date()
                        }
                        return Date()
                    }()
                    // v1.2 (2026-06 실사용 점검): 구버전 Watch는 diveDate를 다이브 '종료'시각으로
                    // 보냈다(dateBasis 마커 없음). 로그 date는 시작시각이라 5분 이상 다이빙에서
                    // report(for:)의 300초 매칭이 항상 실패 → 실측 리포트가 고아 정리로 삭제되고
                    // 합성(예시 프로필) 리포트로 대체되던 문제. 마커가 없으면 함께 전송된 duration만큼
                    // 빼서 시작시각으로 보정하고, 신버전("start")은 그대로 사용한다.
                    let diveDate: Date = {
                        if (metadata["dateBasis"] as? String) == "start" {
                            return rawDiveDate
                        }
                        let durationSec = (metadata["duration"] as? Double)
                            ?? (metadata["duration"] as? Int).map(Double.init)
                            ?? samples.last?.timestamp ?? 0
                        return rawDiveDate.addingTimeInterval(-durationSec)
                    }()

                    // v1.1.5: 삭제-epoch 게이트 — 삭제된 다이브의 샘플로 AI 리포트가 재생성되는 것 차단.
                    //   (return 금지 — 함수 말미의 isSyncing=false 공통 정리를 건너뛰지 않도록 분기로 처리)
                    if isPreDeletionDiveData(date: diveDate) {
                        dlog("🗑 Pre-deletion dive samples dropped at receive gate: \(diveDate)")
                    } else {

                    dlog("📊 Received \(sampleCount) dive samples from Watch")

                    // 백그라운드에서 분석 실행
                    // v2.0 (감사): 요약 문장의 수심을 표시 단위로 찍기 위해 단위를 캡처해 넘긴다.
                    //   summary는 생성 시점에 영속·동기화되므로 나중에 단위를 바꿔도 갱신되지 않는다.
                    //   여기는 워치 다이브 수신 시 **자동 생성** 경로라 대부분의 리포트가 이 길로 만들어진다.
                    DispatchQueue.global(qos: .userInitiated).async {
                        let engine = DiveAnalysisEngine()
                        // v2.0.1 (감사 3라운드): 실제 표층 휴식을 넘긴다. 생략하면 기본값 24가 들어가고
                        //   computeRepetitiveFactor가 항상 0을 돌려줘, 방법론 시트가 'Risk Index의 15 %'로
                        //   광고하는 반복 다이빙 인자가 통째로 빠진다. 이 경로가 자동 생성이라 사용자가
                        //   보는 리포트의 대부분이 여기서 만들어진다.
                        let si = DiveAnalysisEngine.surfaceIntervalHours(
                            before: diveDate, logs: iPhoneDiveViewModel.persistedLogsForSurfaceInterval())
                        let report = engine.analyze(samples: samples, diveDate: diveDate,
                                                    surfaceIntervalHours: si)

                        DispatchQueue.main.async {
                            dlog("📊 AI Report generated: score=\(report.diveScore), zones=\(report.stressZones.count)")
                            NotificationCenter.default.post(
                                name: .DiveReportGenerated,
                                object: report
                            )
                        }
                    }
                    }   // v1.1.5: 삭제-epoch 게이트 else 닫기
                }
            }
        } catch {
            dlog("❌ Failed to receive file: \(error)")
        }
        
        DispatchQueue.main.async {
            self.isSyncing = false
        }
    }
    
    private func handleReceivedMessage(_ message: [String: Any]) {
        // Phase 5: 워치의 다이브 브리프 수신확인(ack) — Plan UI '워치 수신 확인됨' 갱신.
        if let type = message["type"] as? String, type == "diveBriefAck",
           let idString = message["briefID"] as? String, let id = UUID(uuidString: idString) {
            lastDiveBriefAckID = id
            dlog("📋 DiveBrief ack from Watch (\(idString.prefix(8)))")
            return
        }
        // v1.2 (2026-06 실사용 점검): 워치 게이트 '재시도' → 인증 상태 재전송 요청.
        //   워치 앱을 구독 이후 설치한 경우 워치의 applicationContext가 비어 있어 단독 복구 불가 —
        //   워치의 sendMessage가 iPhone 앱을 깨우고, 캐시된 인증/구독 상태를 즉시 재전송한다.
        if let request = message["request"] as? String, request == "authState" {
            // 즉시 응답: 캐시된 상태를 바로 재전송(워치가 무응답으로 방치되지 않게).
            resendCachedAuthState(reason: "watch retry request")
            // v1.1.5 (2026-07): 하지만 캐시는 자동갱신 후 stale일 수 있다(갱신으로 만료시각만 바뀌고
            //   status는 .active 유지 → ContentView.onChange 미발화 → 새 만료시각 미전파). 그래서 신선한
            //   재검증 + 강제 푸시를 유도한다. 관찰자(ContentView)가 checkEntitlementStatus 후
            //   sendAuthStateToWatch를 강제 호출 → 재시도 버튼이 실제로 최신 만료시각을 워치에 반영.
            NotificationCenter.default.post(name: .watchRequestedAuthRefresh, object: nil)
            // v2.2 (§14): 뷰가 없는 백그라운드 실행에서도 재검증 + 새 판정 전송(위 관찰자는 뷰가 있을 때만 받는다).
            refreshEntitlementForWatchInBackground(reason: "watch request")
            return
        }
        // v5 r (2026-05-29): 다이브 로그 즉시 수신 (sendMessage 경로 — transferFile 안전망보다 빠름)
        if let type = message["type"] as? String, type == "diveLog", let data = message["data"] as? Data {
            do {
                let log = try JSONDecoder().decode(DiveLog.self, from: data)
                DispatchQueue.main.async {
                    // v1.1.5: 삭제-epoch 게이트 — LA/알림/저장 어떤 것도 발화하기 전에 선차단.
                    guard !self.isPreDeletionDiveData(date: log.date) else {
                        self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                        dlog("🗑 Pre-deletion dive log dropped at receive gate (sendMessage): \(log.date)")
                        return
                    }
                    self.receivedDiveLog = log
                    self.lastSyncDate = Date()
                    self.pendingSyncCount = max(0, self.pendingSyncCount - 1)
                    dlog("✅ Dive log received via sendMessage: \(log.date)")
                    NotificationCenter.default.post(name: .DiveLogReceived, object: log)
                    if let noFlyDate = log.noFlyUntil, noFlyDate > Date() {
                        NoFlyLiveActivityManager.shared.startNoFlyActivity(
                            maxDepth: log.maxDepth,
                            diveDuration: Int(log.duration),
                            noFlyUntil: noFlyDate
                        )
                    }
                }
            } catch {
                dlog("❌ Failed to decode dive log from sendMessage: \(error)")
            }
            return
        }

        // v1.2: 큰 로그 transferUserInfo 안전망 — full transferFile이 실패/지연돼도 기본 로그 확보.
        //   같은 logId의 full 로그가 도착하면 addDiveLog가 id로 머지(풍부한 데이터로 보정).
        if let type = message["type"] as? String, type == "diveSummary",
           let idStr = message["logId"] as? String, let id = UUID(uuidString: idStr),
           let dateTS = message["date"] as? Double,
           let maxDepth = message["maxDepth"] as? Double,
           let duration = message["duration"] as? Double {
            // v1.2 (2026-06 실사용 점검): 워치 summary가 보내는 avgDepth/waterTempAvg 반영(이전엔 무시하고 0 고정)
            var summaryLog = DiveLog(
                id: id, date: Date(timeIntervalSince1970: dateTS),
                maxDepth: maxDepth, avgDepth: message["avgDepth"] as? Double ?? 0, duration: duration,
                avgSAC: 0, startBar: 0, endBar: 0, tankConfig: TankConfig(),
                totalDives: message["totalDives"] as? Int ?? 1   // v2.0 (P1): 스텁 다이브 번호 보존
            )
            if let temp = message["waterTempAvg"] as? Double {
                summaryLog.waterTempAvg = temp
            }
            // 다이브 모드 보존 — 프리다이브 summary가 스쿠버로 굳지 않게(스쿠버 UI/AI 대상 제외).
            if let modeStr = message["diveMode"] as? String {
                summaryLog.diveMode = DiveMode(rawValue: modeStr)
            }
            // v1.1.4 (2026-06 정밀): summary 안전망 경로도 noFlyUntil을 반영해 No-Fly 카운트다운/위젯/알림을 띄운다.
            //   기존엔 noFlyUntil 누락 → full 로그(transferFile)가 도착할 때까지 비행금지 안내가 전혀 없었다.
            if let noFlyTS = message["noFlyUntil"] as? Double {
                summaryLog.noFlyUntil = Date(timeIntervalSince1970: noFlyTS)
            }
            // 2.2 (lane timezone): 다이브 당시 시간대 — 구 워치 빌드는 키가 없다(모름 → 아이폰 규칙이 처리).
            summaryLog.timeZoneStamp = DiveLog.summaryTimeZone(message)
            // 안전망 로그는 항상 full 로그에 자리를 양보해야 함 — modifiedDate를 과거로 고정해
            // addDiveLog 머지 게이트(incoming.modifiedDate >= existing)를 full 로그가 늘 통과하게.
            // (이전: 기본값 Date()=수신시각 → summary가 먼저 도착하면 뒤이은 full 로그가 게이트에 막혀 폐기·데이터유실)
            summaryLog.modifiedDate = .distantPast
            let summaryLogFinal = summaryLog
            DispatchQueue.main.async {
                // v1.1.5: 삭제-epoch 게이트 — summary 안전망 경로도 LA/알림 발화 전에 선차단.
                guard !self.isPreDeletionDiveData(date: summaryLogFinal.date) else {
                    dlog("🗑 Pre-deletion dive summary dropped at receive gate: \(summaryLogFinal.date)")
                    return
                }
                self.receivedDiveLog = summaryLogFinal
                self.lastSyncDate = Date()
                dlog("✅ Dive summary received (safety net): \(summaryLogFinal.date)")
                NotificationCenter.default.post(name: .DiveLogReceived, object: summaryLogFinal)
                // No-Fly Live Activity/위젯/백업 알림 시작 — full 로그가 나중에 같은 noFlyUntil로 도착해도
                //   startNoFlyActivity는 멱등(±2s)이라 중복 시작 없음.
                if let noFlyDate = summaryLogFinal.noFlyUntil, noFlyDate > Date() {
                    NoFlyLiveActivityManager.shared.startNoFlyActivity(
                        maxDepth: summaryLogFinal.maxDepth,
                        diveDuration: Int(summaryLogFinal.duration),
                        noFlyUntil: noFlyDate
                    )
                    dlog("✈️ No-fly Live Activity started (summary safety-net path) until \(noFlyDate)")
                }
            }
            return
        }

        // 설정 수신
        // v1.1.4 (2026-07, 실사용 감사 HIGH): 신선도 게이트 — applicationContext 병합 재배달로 stale
        //   settings가 재적용되는 것을 차단(워치 복사본 shouldApplyPeerPayload 주석 참조, 대칭 구현).
        if let settingsData = message["settings"] as? Data,
           self.shouldApplyPeerPayload(kind: "settings", sentAt: message["settingsSentAt"] as? Double) {
            do {
                let settings = try JSONDecoder().decode(AppSettings.self, from: settingsData)
                self.receivedSettings = settings
                self.lastSyncDate = Date()
                dlog("✅ Received settings")

                NotificationCenter.default.post(
                    name: .SettingsReceived,
                    object: settings
                )
                self.markPeerPayloadApplied(kind: "settings", sentAt: message["settingsSentAt"] as? Double)
            } catch {
                dlog("❌ Failed to decode settings: \(error)")
            }
        }

        // 탱크 설정 수신
        if let tankData = message["tankConfig"] as? Data,
           self.shouldApplyPeerPayload(kind: "tankConfig", sentAt: message["tankConfigSentAt"] as? Double) {
            do {
                let tankConfig = try JSONDecoder().decode(TankConfig.self, from: tankData)
                self.receivedTankConfig = tankConfig
                self.lastSyncDate = Date()
                dlog("✅ Received tank config")

                NotificationCenter.default.post(
                    name: .TankConfigReceived,
                    object: tankConfig
                )
                self.markPeerPayloadApplied(kind: "tankConfig", sentAt: message["tankConfigSentAt"] as? Double)
            } catch {
                dlog("❌ Failed to decode tank config: \(error)")
            }
        }
        
        // 실시간 데이터 수신
        if let realtimeData = message["realtimeData"] as? [String: Any] {
            dlog("📊 Received realtime data: \(realtimeData)")
            
            NotificationCenter.default.post(
                name: .RealtimeDataReceived,
                object: realtimeData
            )
        }
        
        // 동기화 요청 수신
        if let syncRequest = message["syncRequest"] as? String, syncRequest == "logs" {
            dlog("📥 Received sync request from iPhone")

            NotificationCenter.default.post(
                name: .SyncLogsRequested,
                object: nil
            )
        }

        // v1.1.2 (2026-06): 워치발 단건 삭제 신호 수신 (sendMessage·transferUserInfo 모두 이 핸들러로 들어옴).
        //   iPhone이 DiveLogDeletionMarker 툼스톤을 기록 + 로컬/CloudKit 삭제 → 이후 재전송돼도 addDiveLog가 무시.
        if let type = message["type"] as? String, type == "diveLogDeletion",
           let idStr = message["logId"] as? String, let id = UUID(uuidString: idStr) {
            dlog("🗑 Received dive log deletion from Watch: \(idStr)")
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .DiveLogDeletionReceived, object: id)
            }
            return
        }

        // 인증 상태 수신 (iOS에서는 무시 — Watch 전용)
        if let _ = message["authState"] as? [String: Any] {
            // Watch에서만 처리됨
        }
    }
}
