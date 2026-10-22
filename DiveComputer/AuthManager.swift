//
//  AuthManager.swift
//  DiveComputer
//
//  Apple ID 로그인 관리 + Keychain 저장
//

#if os(iOS)
import Foundation
import AuthenticationServices
import SwiftUI
import Combine
import CryptoKit
import CloudKit

/// v1.1.6 (릴리스 위생/프라이버시): 인증/토큰/계정삭제 로그를 릴리스 콘솔에 남기지 않도록 DEBUG 전용으로 게이트.
///   (Apple 로그인 userID·revocation 토큰·계정삭제 흐름이 기기 콘솔에 노출되던 문제 제거.)
/// v1.1.6+: nonisolated — 프로젝트 기본 격리(SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor)에서 전역 함수는
///   @MainActor로 추론돼, Task.detached(nonisolated) 안의 호출이 격리 경고(Swift 6에선 에러)를 낸다.
///   순수 로깅이라 격리 불필요 → nonisolated로 어느 컨텍스트에서도 안전히 호출.
@inline(__always) nonisolated func authLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}

// MARK: - 인증 상태

enum AuthState: Equatable {
    case loading        // Keychain 확인 중
    case signedOut      // 로그인 필요
    case signedIn       // 로그인 완료
}

// MARK: - 로컬 데이터 소유권

/// 사용자 자료를 단일 글로벌 UserDefaults/파일에 보관하는 기존 구조에서
/// 다른 Apple 계정이 이전 계정의 로그를 읽거나 자신의 iCloud로 올리는 것을 막는 소유권 게이트.
/// raw Sign in with Apple identifier는 저장하지 않고 앱 전용 SHA-256 토큰만 쓴다.
enum DataOwnerAccessDecision: Equatable {
    case allowExisting
    case claimEmptyStore
    case blockedByDifferentOwner
    case blockedUnresolvedLegacy
}

@MainActor
enum AccountDataOwnership {
    nonisolated static let localOwnerKey = "DiveCore.LocalDataOwnerToken.v1"
    nonisolated static let cloudOwnerField = "dataOwnerToken"
    nonisolated private static let tokenNamespace = "dev.furyus.DiveComputer1.data-owner.v1\0"

    /// 현재 프로세스에서 인증·소유권 검증이 끝난 계정. CloudKit codec도 이 값을 하드 게이트로 사용.
    private(set) static var activeOwnerToken: String?
    /// 같은 private DB에서 다른 owner가 찍힌 레코드를 한 건이라도 본 뒤에는 그 세션의 업로드를 차단.
    /// 특히 고정 ID(currentUserProfile)를 nil=미존재로 오판해 덮어쓰는 것을 막는다.
    private(set) static var rejectedForeignCloudRecord = false

    nonisolated static func ownerToken(for userID: String) -> String {
        let digest = SHA256.hash(data: Data((tokenNamespace + userID).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func persistedOwnerToken(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: localOwnerKey)
    }

    /// 소유자 결정은 순수 함수로 분리해 마이그레이션/계정 전환 회귀 테스트를 가능하게 한다.
    nonisolated static func accessDecision(
        persistedOwner: String?,
        signingInOwner: String,
        hasLegacyPayload: Bool
    ) -> DataOwnerAccessDecision {
        if let persistedOwner {
            return persistedOwner == signingInOwner ? .allowExisting : .blockedByDifferentOwner
        }
        return hasLegacyPayload ? .blockedUnresolvedLegacy : .claimEmptyStore
    }

    /// 앱 업데이트 시점에 기존 Keychain 세션이 있으면 그 사용자를 레거시 자료의 신뢰 가능한 소유자로 연결.
    /// 복사·이동만 하며 기존 자료를 지우거나 이름을 바꾸지 않는다.
    static func claimTrustedLegacyOwnerIfNeeded(userID: String, defaults: UserDefaults = .standard) {
        guard persistedOwnerToken(defaults: defaults) == nil else { return }
        defaults.set(ownerToken(for: userID), forKey: localOwnerKey)
    }

    /// v2.0 (2026-09, 오너 보고): **사용자가 명시적으로 "이 자료는 내 것"이라고 선언한 경우의 귀속.**
    ///
    /// `.blockedUnresolvedLegacy`는 소유자 표시가 없는 자료를 만났을 때의 상태다. 자동 귀속을 막는
    /// 것은 옳지만, 종전 화면에는 **로그아웃 버튼 하나뿐이라 빠져나올 길이 없었다** — 로그인하면
    /// 막히고, 로그아웃하면 다시 로그인해야 하고, 그 사이 아무것도 달라지지 않는다.
    /// 그런데 이 상태에 빠지는 가장 흔한 경로는 도용이 아니라 정상적인 1인 사용이다:
    /// 로그인 전에 앱을 써서 자료가 생겼거나, 재설치했거나, 소유권 표시가 없던 버전에서 올라온 경우.
    /// 안내는 "원래 계정으로 로그인하라"고 하지만 그런 계정이 애초에 없다.
    ///
    /// 그래서 자동이 아닌 **명시적 선택**으로만 귀속할 수 있게 한다. 가드의 취지("자동 소유권
    /// 탈취를 하지 않는다")는 그대로다 — 사람이 버튼을 눌러야 하고, 이미 다른 소유자가 표시된
    /// 자료(.blockedByDifferentOwner)에는 적용되지 않는다.
    @discardableResult
    static func claimUnownedLegacyStore(userID: String, defaults: UserDefaults = .standard) -> Bool {
        // 소유자 표시가 이미 있으면 이 경로로 덮어쓰지 않는다 — 그건 도용이다.
        guard persistedOwnerToken(defaults: defaults) == nil else { return false }
        let token = ownerToken(for: userID)
        defaults.set(token, forKey: localOwnerKey)
        activeOwnerToken = token
        rejectedForeignCloudRecord = false
        return true
    }

    @discardableResult
    static func authorize(userID: String, defaults: UserDefaults = .standard) -> DataOwnerAccessDecision {
        let token = ownerToken(for: userID)
        let decision = accessDecision(
            persistedOwner: persistedOwnerToken(defaults: defaults),
            signingInOwner: token,
            hasLegacyPayload: hasLegacyLocalPayload(defaults: defaults)
        )
        switch decision {
        case .allowExisting:
            activeOwnerToken = token
            rejectedForeignCloudRecord = false
        case .claimEmptyStore:
            defaults.set(token, forKey: localOwnerKey)
            activeOwnerToken = token
            rejectedForeignCloudRecord = false
        case .blockedByDifferentOwner, .blockedUnresolvedLegacy:
            activeOwnerToken = nil
            rejectedForeignCloudRecord = false
        }
        return decision
    }

    static func deactivate() {
        activeOwnerToken = nil
        rejectedForeignCloudRecord = false
    }

    static func releasePersistedOwner(ifMatches token: String?, defaults: UserDefaults = .standard) {
        guard let token, persistedOwnerToken(defaults: defaults) == token else { return }
        defaults.removeObject(forKey: localOwnerKey)
        if activeOwnerToken == token { activeOwnerToken = nil }
    }

    /// 소유권 표시가 도입되기 전의 저장소가 비어 있는지 보수적으로 판정.
    /// 자료가 하나라도 있고 신뢰할 기존 Keychain 신원이 없으면 자동 소유권 탈취를 하지 않는다.
    nonisolated static func hasLegacyLocalPayload(defaults: UserDefaults = .standard) -> Bool {
        let keys = [
            "diveLogs", "diveReports", "diveLogDeletionMarkers", "diveReportDeletionMarkers",
            "photoProjects", "videoProjects", "photoProjectsCorruptedBackup", "videoProjectsCorruptedBackup",
            "userProfile", "personalBaseline", "userBaselines", "diveSiteFavorites",
            "noFlyUntil", "noFlyUntilTimestamp", "tissuesPN2JSON", "tissuesPN2SavedAt",
            "lastSessionJSON", "NoFlyEngine_TissueLoad", "NoFlyEngine_LastDiveEnd",
            "NoFlyEngine_DiveHistory24h", "NoFlyLiveActivity_EndDate", "NoFlyLiveActivity_MaxDepth",
            "NoFlyLiveActivity_Duration", "appSettings", "tankConfig"
        ]
        // v1.1.7 (2026-09, 감사): 배달됐지만 아직 배수되지 않은 워치 수신 큐. 이 키가 빠져 있으면
        //   계정 삭제 창에 도착한 데이터가 남아 있는데도 저장소가 '비어 있음'으로 판정돼
        //   새 Apple ID가 .claimEmptyStore로 그 데이터를 승계했다.
        // v2.0 (2026-09, 전체 감사): **손으로 나열하지 않고 단일 소스에서 가져온다.**
        //   종전에는 여기와 아래 삭제 목록 둘 다 리터럴이었고, pendingInboundQueueKeys는 선언만 있고
        //   프로덕션 소비자가 0개였다 — 즉 '단일 소스'가 아무것도 강제하지 않았다. 그래서 새로 추가한
        //   설정·탱크 큐 키가 두 목록 어디에도 들어가지 않은 채, 그 목록만 읽는 테스트는 통과했다.
        //   (이 저장소가 이미 두 번 겪은 부류다 — CLAUDE.md의 tissuesPN2 / NoFly* 키 이름 사고.)
        + iPhoneDiveViewModel.pendingInboundQueueKeys
        if keys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }

        #if os(iOS)
        // 2.2 (lane F): 다이버 카드 사진(신분 문서 이미지)이 남아 있으면 '빈 저장소'가 아니다 — 새 Apple ID가
        //   .claimEmptyStore로 승계하면 이전 사용자의 자격증 사진이 그 사람의 카드에 뜬다.
        if DiverCardPhotoStore.hasAnyPhoto() { return true }
        //   여행 이름(사용자가 입력한 문자열, 이 기기 전용)도 자료다. 이 파일은 워치 타깃도 컴파일하므로 iOS 전용 소유자의
        //   키 목록은 위 리터럴 목록에 섞지 않고 여기서 본다. 빈 맵은 키를 지우므로(TripNameStore) 빈 값이 자료로 세지지 않는다.
        if TripNameStore.allKeys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }
        //   2.2 wave1: 승인한 여행(이름·소속 다이브·닫은 제안)도 사용자 자료다 — 여행 저장소의 키 목록도 본다.
        //   공유 설정(DiverCardSharePreferences)은 자료가 아니라 선호라 여기서는 세지 않는다(삭제 목록에는 있다).
        if TripStore.allKeys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }
        #endif

        // v2.2 (lane A): 가져온 다이브(UDDF) 로컬 저장소도 '자료 있음'이다 — 빠지면 새 Apple ID가 빈 저장소로
        //   판정받아 이전 사용자가 가져온 다이브를 승계한다. 파일 이름은 소유자(ImportedDiveLogStore)에서 받는다.
        if ImportedDiveLogStore.hasAnyFile() { return true }

        if let support = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) {
            let normal = support.appendingPathComponent("diveLogs.json")
            let corrupt = normal.deletingPathExtension().appendingPathExtension("corrupt.json")
            if FileManager.default.fileExists(atPath: normal.path)
                || FileManager.default.fileExists(atPath: corrupt.path) { return true }
        }
        return false
    }

    /// CloudKit codec 경계. 새 레코드는 반드시 현재 owner를 기록하고,
    /// 소유자가 다른 레코드는 decoder 단계에서 제거한다. owner 필드가 없는 구버전 레코드는
    /// 로컬 소유권을 이미 검증한 계정에서만 비파괴 마이그레이션으로 허용한다.
    static func stamp(_ record: CKRecord) {
        guard let owner = activeOwnerToken else { return }
        record[cloudOwnerField] = owner as NSString
    }

    static func canDecode(_ record: CKRecord) -> Bool {
        guard let activeOwnerToken else { return false }
        guard let recordOwner = record[cloudOwnerField] as? String else {
            return persistedOwnerToken() == activeOwnerToken
        }
        guard recordOwner == activeOwnerToken else {
            rejectedForeignCloudRecord = true
            return false
        }
        return true
    }
}

// MARK: - Auth Manager

@MainActor
final class AuthManager: ObservableObject {
    @Published var authState: AuthState = .loading
    @Published var userIdentifier: String? = nil
    @Published var displayName: String? = nil
    /// v4.0.7 — 로그인 실패 시 사용자 가시 에러 메시지 (UI에서 alert 표시)
    @Published var lastSignInError: String? = nil

    // Keychain 키
    nonisolated private static let keychainService = "dev.furyus.DiveComputer.appleID"
    nonisolated private static let keychainAccountID = "userIdentifier"
    private static let keychainAccountName = "displayName"
    /// v1.2 (2026-06 audit V4): SiwA 토큰 폐기 인증용 secret — /apple/register 응답으로 수신해 보관,
    /// 계정 삭제의 /apple/revoke 요청에 동봉. 로그아웃 시엔 유지(폐기는 계정 삭제 시에만 필요,
    /// 다음 로그인의 등록이 덮어씀), 폐기 2xx 또는 계정 삭제 성공 시 제거.
    private static let keychainAccountRevocationSecret = "siwaRevocationSecret"
    /// v1.2 (2026-06 audit P1-원자성): 계정 삭제 시 토큰 폐기 실패 → 지연 재시도용 userId 마커.
    ///   UserDefaults는 deleteAccount가 wipe하므로 Keychain에 보관(재설치에도 생존).
    private static let keychainAccountPendingRevocation = "siwaPendingRevocationUserId"

    /// 로그인 직후 checkCredentialState가 덮어쓰지 않도록 보호
    private var justSignedIn = false

    /// v4.0.6 (May 6) — 신규 설치 감지 키
    /// iOS Keychain은 앱 삭제 후에도 잔류하는 시스템 동작 (Apple 기본).
    /// 사용자 보고: "재설치 했지만 로그인 화면이 안 나왔다" → Keychain 잔류로 자동 로그인됨.
    /// 해결: UserDefaults는 앱 삭제 시 정리됨 → "이전에 실행됐는지" 플래그로 fresh install 감지.
    private static let firstLaunchKey = "DiveCore.HasLaunchedBefore.v1"

    init() {
        // 신규 설치(또는 재설치) 감지 → Keychain 자격 정보 정리
        cleanKeychainOnFreshInstall()
        // 비파괴 업그레이드: 이 버전 이전부터 유지된 검증 Keychain 사용자를
        // 전역 로컬 저장소의 최초 소유자로 기록한다. 데이터 삭제/이동은 없다.
        if let storedUserID = Self.loadFromKeychain(account: Self.keychainAccountID) {
            AccountDataOwnership.claimTrustedLegacyOwnerIfNeeded(userID: storedUserID)
        }
        checkCredentialState()
        // v1.2 (2026-06 audit P1-원자성): 직전 계정 삭제에서 폐기 실패한 SiwA 토큰의 지연 재시도.
        Self.retryPendingRevocationIfNeeded()
    }

    /// WatchConnectivity·Cloud owner 표시 공용. raw Apple identifier를 wire/로컬에 노출하지 않는다.
    nonisolated static func ownerToken(for userID: String) -> String {
        AccountDataOwnership.ownerToken(for: userID)
    }

    /// 현재 Keychain의 Sign in with Apple 계정 토큰. 로그아웃 후엔 nil.
    nonisolated static func currentOwnerToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccountID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let userID = String(data: data, encoding: .utf8) else { return nil }
        return ownerToken(for: userID)
    }

    /// 재설치 후 첫 실행 시 Keychain의 이전 사용자 자격 정보를 정리.
    /// UserDefaults 플래그로 판별 (UserDefaults는 앱 삭제 시 함께 제거됨).
    /// 이미 실행된 적 있으면 아무것도 하지 않음 (정상 사용자 자동 로그인 보장).
    private func cleanKeychainOnFreshInstall() {
        if !UserDefaults.standard.bool(forKey: Self.firstLaunchKey) {
            // 신규 설치 또는 재설치 — Keychain 잔류 자격 정보 정리
            Self.deleteFromKeychain(account: Self.keychainAccountID)
            Self.deleteFromKeychain(account: Self.keychainAccountName)
            UserDefaults.standard.set(true, forKey: Self.firstLaunchKey)
            authLog("🆕 신규 설치 감지 — Keychain 자격 정보 정리됨 (로그인 화면 노출)")
        }
    }

    // MARK: - 자격 상태 확인 (앱 시작 / foreground 복귀 시)

    func checkCredentialState() {
        // 방금 로그인 성공한 직후면 API 재확인 건너뛰기
        if justSignedIn {
            justSignedIn = false
            return
        }

        guard let storedUserID = Self.loadFromKeychain(account: Self.keychainAccountID) else {
            AccountDataOwnership.deactivate()
            authState = .signedOut
            return
        }

        // v4.0.7 (May 8): 시뮬레이터에서 Apple Pay 시트 닫힘 후 getCredentialState가
        // 비정상 응답(.revoked/.transferred) 반환 → 사용자가 자동 sign-out되는 회귀 차단.
        // 시뮬레이터는 Apple ID provider가 신뢰할 수 없으므로 Keychain만 신뢰.
        #if targetEnvironment(simulator)
        // 시뮬레이터: Keychain에 userID만 있으면 .signedIn 유지 (Apple ID provider 무시)
        self.userIdentifier = storedUserID
        self.displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
        self.authState = .signedIn
        return
        #else

        let provider = ASAuthorizationAppleIDProvider()
        provider.getCredentialState(forUserID: storedUserID) { [weak self] state, error in
            let weakSelf = self
            Task { @MainActor in
                guard let self = weakSelf else { return }
                switch state {
                case .authorized:
                    self.userIdentifier = storedUserID
                    self.displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
                    self.authState = .signedIn
                    authLog("✅ Apple ID 자격 유효: \(storedUserID.prefix(8))...")
                case .revoked:
                    // 명확한 취소 — Keychain 정리 후 로그아웃
                    Self.deleteFromKeychain(account: Self.keychainAccountID)
                    Self.deleteFromKeychain(account: Self.keychainAccountName)
                    self.userIdentifier = nil
                    self.displayName = nil
                    AccountDataOwnership.deactivate()
                    self.authState = .signedOut
                    authLog("⚠️ Apple ID 자격 취소됨")
                case .notFound:
                    // 시뮬레이터에서 .notFound가 반환될 수 있음
                    // Keychain에 저장된 값이 있으면 로그인 유지 (실기기에서는 정상 동작)
                    if Self.loadFromKeychain(account: Self.keychainAccountID) != nil {
                        self.userIdentifier = storedUserID
                        self.displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
                        self.authState = .signedIn
                        authLog("ℹ️ Apple ID credential notFound but Keychain valid — keeping signed in")
                    } else {
                        self.authState = .signedOut
                    }
                case .transferred:
                    // 앱 전환 시나리오 (드뭄) — Keychain 보존, 사용자 재로그인 안내만
                    // v4.0.7: Apple Pay 시트 후 spurious .transferred 응답 방지 — Keychain 신뢰
                    if Self.loadFromKeychain(account: Self.keychainAccountID) != nil {
                        self.userIdentifier = storedUserID
                        self.displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
                        self.authState = .signedIn
                        authLog("ℹ️ Apple ID transferred but Keychain valid — keeping signed in")
                    } else {
                        self.authState = .signedOut
                    }
                @unknown default:
                    // 알 수 없는 상태 — Keychain이 있으면 유지
                    if Self.loadFromKeychain(account: Self.keychainAccountID) != nil {
                        self.userIdentifier = storedUserID
                        self.displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
                        self.authState = .signedIn
                    } else {
                        self.authState = .signedOut
                    }
                }
            }
        }
        #endif
    }

    // MARK: - 로그인 완료 처리

    func handleSignInResult(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                authLog("❌ Apple ID credential 타입 불일치")
                return
            }

            let userID = credential.user

            // Keychain에 userIdentifier 저장
            Self.saveToKeychain(value: userID, account: Self.keychainAccountID)

            // 이름은 최초 로그인 시 1회만 제공됨 — 받았을 때 저장
            // v2.1 (2026-09-22, 전체 점검): `[family, given].joined(" ")`는 서구 이름을 'Smith John'으로
            //   만들었다. 이름 순서는 문자·로케일 규칙이므로 시스템 포매터에 맡긴다(formattedDisplayName).
            if let fullName = credential.fullName {
                if let name = Self.formattedDisplayName(from: fullName) {
                    Self.saveToKeychain(value: name, account: Self.keychainAccountName)
                    displayName = name
                }
            }

            // 이름이 이번에 안 왔으면 Keychain에서 로드
            if displayName == nil {
                displayName = Self.loadFromKeychain(account: Self.keychainAccountName)
            }

            // F3 (2026-06 audit): 계정 삭제 시 토큰 폐기를 위해 authorizationCode를 백엔드에 등록.
            //   code는 ~5분 단발성 → 지금(로그인 시점) 서버가 refresh_token으로 교환·저장해야 한다.
            //   best-effort: 실패해도 로그인은 정상 진행(다음 로그인에 재등록 기회). 백엔드 미설정 시 no-op.
            if let codeData = credential.authorizationCode,
               let code = String(data: codeData, encoding: .utf8), !code.isEmpty {
                Self.registerAuthCodeForRevocation(userId: userID, authorizationCode: code)
            }

            userIdentifier = userID
            justSignedIn = true  // checkCredentialState가 즉시 덮어쓰지 않도록 보호
            authState = .signedIn
            authLog("✅ Apple 로그인 성공: \(userID.prefix(8))...")

        case .failure(let error):
            // 사용자 취소는 에러 처리하지 않음
            if (error as? ASAuthorizationError)?.code == .canceled {
                authLog("ℹ️ Apple 로그인 취소됨")
            } else {
                authLog("❌ Apple 로그인 실패: \(error.localizedDescription)")
                // v4.0.7: UI에 명시적 에러 노출 (네트워크 실패 등)
                // v2.1 (2026-09-22, 전체 점검): localizedDescription을 그대로 띄우면 ASAuthorizationError
                //   .unknown/.failed/.notInteractive(스크린 타임·MDM 제한, Apple 서버 장애)는 "작업을 완료할 수 없습니다.
                //   (com.apple.AuthenticationServices.AuthorizationError 오류 1000.)"만 보였다 — 필수 첫 화면에서
                //   안내 없는 코드 한 줄. 14개 언어로 번역된 signin.error_generic은 대체값 자리에만 있어 한 번도
                //   표시되지 않았다. 기술 설명은 위 로그에만 남긴다.
                if let key = Self.signInErrorMessageKey(for: error) {
                    lastSignInError = key.localized
                }
            }
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 로그인 실패를 사용자 문구 키로 — 취소는 nil(아무것도 띄우지 않음).
    ///   ASAuthorizationError의 시스템 설명은 사용자용이 아니므로 모든 실패를 지역화된 안내 하나로 모은다.
    nonisolated static func signInErrorMessageKey(for error: Error) -> String? {
        if let authError = error as? ASAuthorizationError, authError.code == .canceled { return nil }
        return "signin.error_generic"
    }

    /// v2.1 (2026-09-22, 전체 점검): Apple이 최초 1회 주는 이름을 로케일 규칙대로 한 줄로. 비어 있으면 nil.
    ///   (en/de: "John Smith", 한·중·일 문자 이름: "김철수" — 순서와 띄어쓰기를 시스템이 정한다.)
    nonisolated static func formattedDisplayName(from components: PersonNameComponents,
                                                 locale: Locale = .autoupdatingCurrent) -> String? {
        let name = PersonNameComponents.FormatStyle(style: .medium, locale: locale)
            .format(components)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// v2.1 (2026-09-22, 전체 점검): '로그인됨' 상태 줄에 보일 계정 이름 — Apple이 이름을 다시 주지 않는
    ///   재로그인·재설치·새 기기에서는 displayName이 nil이다. 그 자리의 대체값을 지역화한다
    ///   (SettingsView의 하드코딩 영어 "Apple Account"를 대체할 값).
    var signedInAccountLabel: String {
        displayName ?? "cloud.signed_in_apple_account".localized
    }

    // MARK: - 로그아웃

    func signOut() {
        Self.deleteFromKeychain(account: Self.keychainAccountID)
        Self.deleteFromKeychain(account: Self.keychainAccountName)
        // v1.2 (2026-06 audit V4): revocationSecret은 의도적으로 유지 — 토큰 폐기는 "계정 삭제"
        // 시에만 필요하고, 재로그인하면 register가 동일(또는 새) secret으로 덮어쓴다. 여기서 지우면
        // "로그아웃 → 재로그인 등록 네트워크 실패 → 이후 계정 삭제 시 폐기 불가" 경로가 생긴다.

        // 로그아웃은 인증 상태만 해제하고 로컬 로그는 유지한다.
        // 앱 재설치/재로그인 복원 시점까지 사용자가 기록을 잃지 않도록 한다.
        UserDefaults.standard.removeObject(forKey: "cloudKitMigrationComplete")

        // P1-5: 로그아웃 시 다이브 브리프 전송 큐·ack 상태 정리(개인정보 — 계획 데이터 포함 가능).
        //   (워치 타깃 컴파일 파일 — 워치 WCM에는 iPhone 전용 메서드가 없어 가드)
        #if !os(watchOS)
        WatchConnectivityManager.shared.cancelPendingDiveBriefTransfers()
        #endif

        userIdentifier = nil
        displayName = nil
        AccountDataOwnership.deactivate()
        authState = .signedOut
        authLog("ℹ️ 로그아웃 완료")
    }

    // MARK: - v4.0.5 (May 6) — 계정 삭제 (Apple Guideline 5.1.1(v))
    //
    // 사용자가 직접 계정과 모든 데이터를 영구 삭제할 수 있는 기능.
    // Apple 정책: 계정 생성을 지원하는 앱은 반드시 계정 삭제 옵션 제공.
    //
    // 작업 순서 (실패해도 다음 단계 계속 — 최대한 정리):
    //   1. CloudKit private database 모든 레코드 삭제
    //   2. 로컬 UserDefaults 사용자 데이터 모든 키 제거
    //   3. 로컬 파일 (사진/영상/CSV) 삭제
    //   4. Keychain 자격 정보 삭제
    //   5. 인증 상태 → signedOut (UI는 자동으로 SignInView 표시)
    //
    // 구독 관련 안내:
    //   - 활성 구독이 있어도 자동 취소되지 않음 (Apple StoreKit 한계)
    //   - 사용자에게 별도 취소 안내 (UI에서 미리 표시)
    /// v2.0.1 (감사 P2): 계정 삭제의 결과. 종전 `Bool`은 **어느 저장소가 지워졌는지**를 구분하지 못했다.
    ///
    ///   삭제 순서는 ① CloudKit 영구 삭제 → ② 로컬 파일 정리다. ②가 던질 때도 `false`를 돌려줬고,
    ///   호출자는 그걸 보고 "iCloud 데이터를 삭제하지 못했습니다. 로컬 데이터는 그대로 보존되었습니다"를
    ///   띄웠다 — **사실과 정반대**다(클라우드는 이미 지워졌고 로컬만 남았다). 게다가 그 경로가
    ///   `resumeDataAccessAfterFailedAccountDeletion()`으로 업로드를 다시 열어, 남은 로컬 데이터가
    ///   방금 지운 클라우드 데이터를 되살렸다(삭제 요청 후 자기 데이터를 재업로드 — GDPR/5.1.1(v)).
    enum AccountDeletionOutcome {
        /// 전부 성공 — 클라우드·로컬·자격 정보 모두 제거됨.
        case success
        /// CloudKit 삭제 실패 — **아무것도 지워지지 않았다.** 로컬 보존, 재시도 가능(기존 `false`의 의미).
        case cloudDeleteFailed
        /// 클라우드는 지워졌고 **기기 파일 정리만** 실패. 재업로드를 막아야 하므로 데이터 접근을 열지 않는다.
        case localCleanupFailed
    }

    /// 계정 삭제 — CloudKit 영구 삭제 성공 시에만 로컬 wipe 진행.
    ///
    /// v4.0.8 (audit fix): 원자성 보강.
    ///   기존: CloudKit 삭제가 silent fail 해도 keychain/UserDefaults/파일은 무조건 wipe →
    ///         같은 Apple ID 재로그인 시 클라우드의 잔존 데이터가 부분 복원되어 GDPR 위반 소지.
    ///   수정: CloudKit 삭제 실패 시 로컬 데이터/Keychain 보존하고 `.cloudDeleteFailed` 반환 →
    ///         AccountDeletionView 가 사용자에게 에러 표시, 재시도 가능.
    ///
    /// - Returns: `.success` 전부 완료 / `.cloudDeleteFailed` 아무것도 지워지지 않음(로컬 보존, 재시도) /
    ///   `.localCleanupFailed` 클라우드는 지워졌고 기기 파일 정리만 실패 — 호출자는 이 경우
    ///   **데이터 접근을 다시 열면 안 된다**(남은 로컬 로그가 삭제된 클라우드 데이터를 되살린다).
    @discardableResult
    func deleteAccount() async -> AccountDeletionOutcome {
        let userID = userIdentifier ?? ""
        let deletingOwnerToken = userID.isEmpty ? nil : Self.ownerToken(for: userID)
        authLog("🗑 계정 삭제 시작: \(userID.prefix(8))...")

        // 1. CloudKit 사용자 데이터 모두 삭제 — 실패 시 즉시 abort.
        let cloudOK = await CloudKitManager.shared.deleteAllUserRecords()
        guard cloudOK else {
            authLog("❌ CloudKit 삭제 실패 — 로컬 데이터 보존, 사용자에게 재시도 요청")
            return .cloudDeleteFailed
        }

        // 1-a. 실제 저장 파일과 손상 격리본을 UserDefaults wipe 전에 먼저 삭제.
        // 삭제 실패를 try?로 숨기면 호출자가 '성공'으로 알려주고 diveLogs.corrupt.json이
        // 백업 대상 Application Support에 계속 남는다. 실패 시 인증을 유지해 재시도할 수 있게 한다.
        if let diveLogsFile = iPhoneDiveViewModel.diveLogsFileURL() {
            do {
                try Self.deleteDiveLogFiles(primaryURL: diveLogsFile)
            } catch {
                // v2.0.1 (감사 P2): 여기까지 왔다면 CloudKit은 **이미 영구 삭제됐다.** 호출자가 이걸
                //   'iCloud 삭제 실패 + 로컬 보존'으로 안내하고 데이터 접근을 다시 열면, 남은 로컬
                //   데이터가 다음 동기화에서 지운 클라우드 데이터를 통째로 되살린다.
                authLog("❌ 로컬 다이브 로그 파일 삭제 실패 (CloudKit은 이미 삭제됨) — 재시도 필요: \(error.localizedDescription)")
                return .localCleanupFailed
            }
        }

        #if os(iOS)
        // 1-a'. 2.2 (lane F): 다이버 카드 사진(자격증 앞/뒤 — 얼굴·이름·자격 번호가 담긴 신분 문서 이미지).
        //   iCloud에도 기기 백업에도 올라가지 않지만 이 기기에는 남는다 — 다이브 로그 파일과 같은 취급으로,
        //   지우지 못하면 로컬 정리 실패로 알려 재시도하게 한다(성공으로 알리면 사진이 조용히 남는다).
        do {
            try DiverCardPhotoStore.deleteAll()
        } catch {
            authLog("❌ 다이버 카드 사진 삭제 실패 (CloudKit은 이미 삭제됨) — 재시도 필요: \(error.localizedDescription)")
            return .localCleanupFailed
        }
        #endif

        // 1-a'. v2.2 (lane A): 다른 컴퓨터에서 가져온 다이브(로컬 저장본 — iCloud 사본은 2.2 cloudon부터 ImportedDive 레코드로,
        //   위 CloudKit 삭제가 이미 지웠다). 1-a와 같은 이유로
        //   실패를 숨기지 않는다: 여기까지 왔다면 CloudKit은 이미 지워졌으니 .localCleanupFailed로 알린다.
        //   순번(revision)으로 삭제 이전에 만들어진 저장이 뒤늦게 도착해 파일을 되살리는 것도 막는다.
        do {
            try await ImportedDiveLogStore.shared.deleteAll(revision: ImportedDiveLogRevision.next())
        } catch {
            authLog("❌ 가져온 다이브 파일 삭제 실패 (CloudKit은 이미 삭제됨) — 재시도 필요: \(error.localizedDescription)")
            return .localCleanupFailed
        }

        // 1-b. F3: Sign in with Apple 토큰 폐기 (Apple 계정삭제 요구사항).
        //    v1.2 (2026-06 audit P1-원자성): CloudKit 하드게이트 '이후'로 이동 —
        //    이전엔 폐기 → CloudKit 순서라, CloudKit 실패로 삭제가 중단돼도 토큰은 이미
        //    폐기돼 자격 상태가 .revoked로 전환(의도치 않은 강제 로그아웃) 위험이 있었다.
        //    폐기 실패 시: secret을 지우지 않고 pending 마커를 Keychain에 남겨(UserDefaults는
        //    아래에서 wipe되므로 부적합) 다음 앱 시작에서 자동 재시도한다 — 삭제 자체는 계속
        //    (Apple 요구는 폐기 수행이며, 일시 장애 시 eventual 재시도가 합리적 best-effort).
        var tokenRevoked = true
        if !userID.isEmpty {
            tokenRevoked = await Self.requestTokenRevocation(userId: userID)
            if !tokenRevoked {
                Self.saveToKeychain(value: userID, account: Self.keychainAccountPendingRevocation)
                authLog("⚠️ SiwA 토큰 폐기 실패 — pending 마커 저장, 다음 실행 시 자동 재시도")
            }
        }

        // 2. 로컬 UserDefaults 데이터 키 모두 제거
        // 실제 영속 키와 일치시킴(유령 키 제거 + 누락 사용자 데이터 추가).
        let keysToRemove = [
            // 다이브 데이터/리포트/프로젝트
            "diveLogs",                   // v1.2: 레거시 키 — 파일 마이그레이션(diveLogs.json) 미실행 잔존분, 파일 삭제는 아래 2-a
            "diveLogDeletionMarkers",
            "diveReportDeletionMarkers",
            "photoProjects",
            "videoProjects",
            // v1.2 (2026-06 점검): 손상 디코드 시 보존해 둔 백업 블롭 — 파일명·연결 다이브 UUID·날짜 포함(개인정보)
            "photoProjectsCorruptedBackup",
            "videoProjectsCorruptedBackup",
            "diveReports",
            "userBaselines",
            "diveSiteFavorites",
            "totalDives",
            "noFlyUntil",
            // No-Fly / 조직압력 / 세션 잔류(실제 영속 키) — 새 계정이 이전 사용자의
            // no-fly 시계·기저데이터를 상속하는 개인정보·안전 버그 방지.
            // (AuthManager는 watch 타겟에서도 컴파일됨 — watch 전용 키 포함, iPhone에선 no-op)
            "personalBaseline",          // PersonalBaseline (개인 기저 — HR/SAC/심도)
            "noFlyUntilTimestamp",        // watch @AppStorage no-fly 만료
            "tissuesPN2JSON",             // watch @AppStorage 16조직 N2 압력
            "tissuesPN2SavedAt",          // watch 조직압력 저장 시각
            "lastSessionJSON",            // watch @AppStorage 마지막 세션 스냅샷
            "decoViolationUntilTimestamp",// watch @AppStorage 감압위반 락아웃
            "NoFlyEngine_TissueLoad",     // NoFlyEngine 누적 조직 부하
            "NoFlyEngine_LastDiveEnd",    // NoFlyEngine 마지막 다이브 종료
            "NoFlyEngine_DiveHistory24h", // NoFlyEngine 24h 다이브 이력
            "diveSession.state",          // DiveSessionController 영속 상태
            "diveSession.waterLockActive",
            "diveSession.startTime",
            "diveSession.lastDepth",
            // 동기화/마이그레이션 상태(실제 키)
            "cloudKitMigrationComplete",
            "LastLogSyncTimestamp",
            "lastCloudKitSyncDate",
            "iCloudDiveLogBackupEnabled",
            "DiveLogStore.pendingBackupLogs.v1",
            "DiveLogStore.syncedToiPhoneIDs.v1",
            // 사용자 설정/구성(클린 슬레이트)
            "appSettings",
            "tankConfig",
            "useManualTemperature",
            "manualTemperature",
            // No-Fly Live Activity 영속 데이터(잠금화면에 실제 다이브 깊이/시간 잔존 방지 — 개인정보·GDPR)
            "NoFlyLiveActivity_EndDate",
            "NoFlyLiveActivity_MaxDepth",
            "NoFlyLiveActivity_Duration",
            "NoFlyLiveActivity_Hours",
            "NoFlyLiveActivity_TotalSeconds",
            // 민감 프로필 — 긴급연락처·보험번호·혈액형·의료메모
            "userProfile"
        ]
        // v2.0 (2026-09, 출시 전 감사): 안전 고지 동의 기록. 종전에는 저장소 어디에서도 지워지지 않아,
        //   계정을 삭제하고 다른 Apple ID로 로그인한 사람이 안전·면책 문서를 한 번도 보지 않은 채
        //   앱 전체에 들어갔다. 키 목록은 손으로 적지 않고 소유자(SafetyAcknowledgementStore)에서 받는다.
        + SafetyAcknowledgementStore.allKeys
        // v1.1.7 (2026-09, 감사): 계정 삭제 창에서 WCSession이 배달했지만 아직 배수되지 않은 워치 수신 큐.
        //   남아 있으면 다음 Apple ID로 로그인할 때 배수 경로가 그대로 재생해
        //   **삭제된 사용자의 데이터가 새 사용자의 로그북·설정·iCloud에 들어간다.**
        // v2.0 (2026-09, 전체 감사): 위 hasLegacyLocalPayload와 같은 단일 소스를 소비한다 —
        //   두 목록이 각자 리터럴이면 새 큐를 추가할 때 한쪽만 갱신되는 사고가 반복된다.
        + iPhoneDiveViewModel.pendingInboundQueueKeys
        for key in keysToRemove {
            UserDefaults.standard.removeObject(forKey: key)
        }
        #if os(iOS)
        // 2.2 (lane F): 여행 이름(이 기기 전용 — 사용자가 입력한 장소·여행 이름). AuthManager는 워치 타겟도 컴파일하므로
        //   iOS 전용 소유자(TripNameStore)의 키 목록은 여기서 따로 지운다. 자격증 번호·취득일은 'userProfile' 안에 있어 위 목록이 지운다.
        for key in TripNameStore.allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 2.2 wave1: 승인한 여행 저장소(trips.v1 + 읽지 못한 저장본의 백업)와 다이버 카드 공유 설정(자격증 번호 포함 여부).
        //   둘 다 iOS 전용 소유자가 키 목록을 가진다 — 손으로 적지 않는다.
        for key in TripStore.allKeys + DiverCardSharePreferences.allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 2.2 통합 w2: 프로모 종료 안내 상태(기기 UX 상태 — 다음 사용자는 자기 기준으로 다시 판정한다). 소유자가 키 목록을 가진다.
        for key in ArchiveLaunchPrompt.allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 2.2 cloudon: 다이버 카드 사진의 'iCloud 삭제 대기' 표시(클라우드 사본은 위 CloudKit 삭제가 이미 지웠다). 다음 사용자의 복원을
        //   막거나 그 사람의 iCloud 사본을 지우지 않게 함께 지운다. 소유자가 키 목록을 가진다.
        //   2.2 cloudon 리뷰: '올린 사진의 지문'도 — 남으면 다음 사용자의 같은 사진을 '이미 올렸다'고 보고 올리지 않는다.
        for key in DiverCardCloudDeletionLedger.allKeys + DiverCardCloudUploadLedger.allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 워치가 보낸 수심 경로 진단 스냅샷(피드백 첨부의 'Watch' 블록). 삭제 시각 전에 찍힌 사본은 다시 받지 않는다(deletionEpoch).
        for key in PairedWatchDepthDiagnostics.allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        #endif

        // 2-a'. v1.1.5 (2026-07, 외부 리뷰): 계정 삭제 epoch 영속 — 워치 wipe가 outstanding 전송을
        //   취소해도 '이미 배달 중'이던 로그는 막을 수 없다(수 초급 레이스). 수신 게이트(WCM 진입점 +
        //   addDiveLog)가 이 epoch보다 이른 시각의 다이브 데이터를 폐기해 부활을 차단한다.
        //   삭제 사용자 ID를 함께 기록해 다른 Apple 계정에는 게이트가 적용되지 않게 한다(범위 한정).
        //   wipe 키 목록 '뒤'에 기록해 함께 지워지지 않는다. 정리 불필요(이전 데이터는 영구 삭제 대상).
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.accountDeletionEpochKey)
        if let deletingOwnerToken {
            UserDefaults.standard.set(deletingOwnerToken, forKey: Self.accountDeletionEpochUserKey)
        }

        // 2-b. 실행 중인 No-Fly Live Activity 종료(잠금화면/Dynamic Island 잔존 제거) — iOS 전용
        #if os(iOS)
        NoFlyLiveActivityManager.shared.clearAllForAccountDeletion()
        #endif

        // 3. Documents 디렉토리의 사용자 데이터 폴더 삭제 (사진/영상/CSV)
        deleteUserDataDirectories()
        // 3-a. v2.2 (lane A): 내보내기 임시 파일(tmp/DiveCoreExport) — 로그 전체 사본(CSV·UDDF·JSON)이
        //   공유가 끝난 뒤에도 다음 내보내기 전까지 남는다. 삭제한 계정의 기록이 기기에 남지 않게 함께 지운다.
        try? FileManager.default.removeItem(at: DiveLogExportFile.exportDirectory())

        // 3-b. 워치 로컬 데이터(SwiftData 다이브로그·백업·세션 키)도 제거 명령 전송 (개인정보·GDPR)
        #if os(iOS)
        WatchConnectivityManager.shared.sendWipeCommand()
        #endif

        // 클라우드·로컬 wipe가 끝난 뒤에만 소유권을 놓는다. 중간 실패에서 새 계정이
        // 빈 저장소로 오판하고 잔여 자료를 가져가는 것을 막는다.
        AccountDataOwnership.releasePersistedOwner(ifMatches: deletingOwnerToken)

        // 4. Keychain 자격 정보 삭제
        Self.deleteFromKeychain(account: Self.keychainAccountID)
        Self.deleteFromKeychain(account: Self.keychainAccountName)
        // v1.2 (2026-06 audit P1-원자성): 폐기 '성공' 시에만 secret 제거 — 실패했는데 여기서
        //   지우면 pending 재시도가 서버 403(secret 불일치)으로 영구 불가가 된다.
        //   (성공 시엔 requestTokenRevocation이 이미 지웠음 — 중복 삭제는 무해한 no-op)
        if tokenRevoked {
            Self.deleteFromKeychain(account: Self.keychainAccountRevocationSecret)
            Self.deleteFromKeychain(account: Self.keychainAccountPendingRevocation)
        }

        // 5. 인증 상태 리셋
        userIdentifier = nil
        displayName = nil
        authState = .signedOut
        authLog("✅ 계정 삭제 완료 — 모든 데이터 영구 제거됨")
        return .success
    }

    /// Application Support 다이브 로그의 정상본과 decode 실패 격리본을 함께 제거.
    /// 테스트에서 임시 디렉토리 URL로 같은 계약을 검증할 수 있도록 internal static으로 둔다.
    static func deleteDiveLogFiles(primaryURL: URL, fileManager: FileManager = .default) throws {
        let corruptURL = primaryURL.deletingPathExtension().appendingPathExtension("corrupt.json")
        for url in [corruptURL, primaryURL] where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    private func deleteUserDataDirectories() {
        guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let directoriesToDelete = [
            "DivePhotos",     // PhotoStorageManager (baseDir = "DivePhotos")
            "DiveVideos",     // VideoStorageManager (baseDir = "DiveVideos")
            "DebugLogs",      // DebugLogManager
            "Thumbnails"      // (혹시 있을 수 있는 추가 폴더)
        ]
        for dir in directoriesToDelete {
            let url = docsDir.appendingPathComponent(dir, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
                authLog("🗑 삭제: \(dir)/")
            }
        }

        // 프로필 사진 (Documents 루트의 단일 파일 — 폴더 아님). 의료/개인 사진일 수 있어 함께 삭제.
        let profilePhoto = docsDir.appendingPathComponent("profile_photo.jpg")
        if FileManager.default.fileExists(atPath: profilePhoto.path) {
            try? FileManager.default.removeItem(at: profilePhoto)
            authLog("🗑 삭제: profile_photo.jpg")
        }
    }

    // MARK: - Keychain 헬퍼 (Security framework 직접 사용)

    private static func saveToKeychain(value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }

        // 기존 항목 삭제 후 새로 저장
        deleteFromKeychain(account: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            authLog("❌ Keychain 저장 실패 (\(account)): \(status)")
        }
    }

    private static func loadFromKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    private static func deleteFromKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: - F3 (2026-06 audit): Sign in with Apple 토큰 폐기 백엔드 연동
    //
    // Apple은 계정 생성을 지원하는 앱이 "계정 삭제 시 사용자 토큰을 폐기"하도록 요구한다
    // (REST /auth/revoke). 이 호출은 .p8 비밀키로 서명한 client_secret이 필요하므로 반드시
    // 서버에서 수행해야 한다(앱 번들에 .p8 내장 금지). authorizationCode는 ~5분 단발성이라
    // "삭제 시점"엔 못 쓴다 → 로그인 시점에 서버가 refresh_token으로 교환·저장하고, 삭제 시엔
    // userId + revocationSecret으로 그 토큰을 폐기한다. 서버 사양: docs/AppleAuthBackend.md.
    //
    // v1.2 (2026-06 audit V4) 보안 강화:
    //   - 서버는 client userId를 신뢰하지 않음 — Apple /auth/token 응답의 id_token sub로 사용자 확정
    //     (userId가 sub와 불일치하면 403). 유효한 단발성 authorizationCode 소지가 본인 증명.
    //   - register 응답의 revocationSecret을 Keychain("siwaRevocationSecret")에 보관, revoke 시
    //     동봉(서버 constant-time 비교, 불일치 403) → userId 유출만으로는 제3자 폐기 불가.
    //
    // 백엔드(AppConfig.URLs.appleAuthBackendBase)가 nil이면 모두 안전한 no-op.

    /// 로그인 시: authorizationCode를 백엔드에 등록(서버가 refresh_token으로 교환·저장).
    /// best-effort, 비차단(fire-and-forget). 실패해도 로그인/앱 사용엔 영향 없음.
    /// v1.2 (2026-06 audit V4): 응답 JSON의 revocationSecret을 Keychain에 보관 — 계정 삭제 시
    ///   폐기 요청 인증에 사용. 서버는 userId를 신뢰하지 않고 id_token sub로 사용자를 확정한다.
    /// v1.2 (2026-06 audit P1-원자성): 단발 실패 시 재시도 없음 문제 → authorizationCode가
    ///   유효한 ~5분 내에서 3회 시도(0s/5s/15s 백오프). 그래도 실패하면 다음 로그인이 재등록.
    static func registerAuthCodeForRevocation(userId: String, authorizationCode: String) {
        guard let base = AppConfig.URLs.appleAuthBackendBase else { return }
        let url = base.appendingPathComponent("apple/register")
        let body: [String: String] = ["userId": userId, "authorizationCode": authorizationCode]
        Task.detached {
            let backoffsSec: [UInt64] = [0, 5, 15]
            for (attempt, delay) in backoffsSec.enumerated() {
                if delay > 0 { try? await Task.sleep(nanoseconds: delay * 1_000_000_000) }
                if let data = await Self.postJSON(url: url, body: body, label: "SiwA 토큰 등록(\(attempt + 1)/\(backoffsSec.count))") {
                    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let secret = json["revocationSecret"] as? String, !secret.isEmpty else {
                        authLog("⚠️ SiwA 토큰 등록 응답에 revocationSecret 없음 — Keychain 저장 건너뜀")
                        return
                    }
                    await Self.saveToKeychain(value: secret, account: Self.keychainAccountRevocationSecret)
                    authLog("✅ SiwA revocationSecret Keychain 저장 완료")
                    // v1.2 (2026-06 실사용 점검): 직전 계정 삭제의 pending 폐기 마커가 같은 userId면
                    //   즉시 정리 — 방금 register가 서버 KV의 refresh_token을 새 세션 것으로 교체해
                    //   옛 토큰은 더는 폐기할 수 없고, 마커를 남기면 다음 실행의 재시도가 '새 세션'
                    //   토큰을 폐기해 돌발 로그아웃을 일으킨다(secret이 사용자별 고정이라 항상 일치).
                    if let pendingId = await Self.loadFromKeychain(account: Self.keychainAccountPendingRevocation),
                       pendingId == userId {
                        await Self.deleteFromKeychain(account: Self.keychainAccountPendingRevocation)
                        authLog("ℹ️ 동일 사용자 재등록 — pending 토큰 폐기 마커 정리(새 세션 토큰 보호)")
                    }
                    return
                }
            }
            authLog("⚠️ SiwA 토큰 등록 3회 실패 — 다음 로그인 시 재등록됨")
        }
    }

    /// 계정 삭제 시: 저장된 토큰 폐기 요청. best-effort, 결과로 삭제를 막지 않는다(awaitable).
    /// v1.2 (2026-06 audit V4): Keychain의 revocationSecret을 동봉 — userId만 아는 제3자의
    ///   임의 폐기(DoS) 차단(서버가 secret 검증, 불일치 403). 2xx 성공 시 secret 삭제.
    /// v1.2 (2026-06 audit P1-원자성): 성공 여부 반환 — 호출자가 pending 마커/secret 보존을 결정.
    @discardableResult
    static func requestTokenRevocation(userId: String) async -> Bool {
        guard let base = AppConfig.URLs.appleAuthBackendBase else {
            authLog("ℹ️ SiwA 토큰 폐기 건너뜀 — 백엔드 미설정(appleAuthBackendBase=nil)")
            return true  // 백엔드 자체가 없으면 폐기 의무 경로도 없음 — pending 마커 불필요
        }
        let url = base.appendingPathComponent("apple/revoke")
        var body: [String: String] = ["userId": userId]
        if let secret = Self.loadFromKeychain(account: Self.keychainAccountRevocationSecret), !secret.isEmpty {
            body["revocationSecret"] = secret
        } else {
            // secret 미보유(등록 실패 등) — best-effort로 시도하되 서버가 400으로 거부할 수 있음
            authLog("ℹ️ SiwA revocationSecret 미보유 — 폐기 요청은 시도(서버 거부 가능)")
        }
        if await Self.postJSON(url: url, body: body, label: "SiwA 토큰 폐기") != nil {
            Self.deleteFromKeychain(account: Self.keychainAccountRevocationSecret)
            Self.deleteFromKeychain(account: Self.keychainAccountPendingRevocation)
            return true
        }
        return false
    }

    /// v1.1.5 (2026-07, 외부 리뷰): 계정 삭제 epoch 키 — deleteAccount가 기록, 수신 게이트가 소비
    ///   (삭제 전 시각의 지연 배달 다이브 데이터 폐기). wipe 목록에 넣지 말 것.
    static let accountDeletionEpochKey = "accountDeletionEpoch.v1"
    /// v1.1.5 (2026-07, 외부 리뷰 P0/P1 후속): epoch가 '어느 사용자'의 삭제였는지 — 기기 전역 epoch가
    ///   다음 사용자(다른 Apple 계정)의 정상적인 과거 로그까지 폐기하던 결함의 범위 한정 키.
    /// v1.2: 신규 값은 raw Apple identifier가 아닌 앱 전용 owner token. 기존 raw 값도 비교 호환한다.
    static let accountDeletionEpochUserKey = "accountDeletionEpochUser.v1"

    /// v1.1.5: 삭제 epoch가 현재 상황에 적용되는지 판정 — 적용 시 epoch(초) 반환, 아니면 nil.
    ///   적용 조건: 로그아웃 상태(삭제 직후 창) 또는 '삭제했던 그 사용자'가 재로그인한 경우.
    ///   다른 Apple 계정이 로그인해 있으면 비활성 — 기기 양도/공유 시 새 사용자의 (epoch보다 오래된)
    ///   정상 과거 로그를 오폐기하지 않는다. 구버전 epoch(user 키 없음)는 보수적으로 적용 유지.
    static func deletionEpochApplies() -> Double? {
        guard let epoch = UserDefaults.standard.object(forKey: accountDeletionEpochKey) as? Double else { return nil }
        let deletedOwnerOrLegacyUser = UserDefaults.standard.string(forKey: accountDeletionEpochUserKey)
        let currentUser = Self.loadFromKeychain(account: Self.keychainAccountID)
        guard let currentUser else { return epoch }
        guard let deletedOwnerOrLegacyUser else { return epoch }
        if deletedOwnerOrLegacyUser == currentUser
            || deletedOwnerOrLegacyUser == ownerToken(for: currentUser) { return epoch }
        return nil
    }

    /// v1.1.5 (2026-07, 외부 리뷰): 포그라운드 재시도 도입에 따른 스로틀 — 마커가 있는 동안
    ///   scenePhase .active마다 네트워크 재시도가 반복되지 않도록 1시간 간격 제한.
    private static var lastPendingRevocationRetryAt: Date = .distantPast

    /// v1.2 (2026-06 audit P1-원자성): 계정 삭제 당시 폐기에 실패한 토큰의 지연 재시도.
    ///   deleteAccount가 Keychain에 남긴 pending 마커(+보존된 secret)를 읽어 재시도 — 성공 시
    ///   마커/secret 정리. Keychain이라 재설치 후에도 이행된다.
    /// v1.1.5 (2026-07, 외부 리뷰): 호출 시점을 앱 시작 1회 → 시작 + 포그라운드 활성(1시간 스로틀)으로
    ///   확대 — 재실행 없이 앱을 계속 쓰는 사용자에서도 개인정보처리방침의 24시간 삭제 약속 이행 기회 확보.
    ///   (앱을 아예 열지 않는 사용자는 클라이언트에서 이행 불가 — 문서화된 한계.)
    static func retryPendingRevocationIfNeeded() {
        guard let pendingUserId = Self.loadFromKeychain(account: Self.keychainAccountPendingRevocation),
              !pendingUserId.isEmpty else { return }
        guard Date().timeIntervalSince(Self.lastPendingRevocationRetryAt) > 3600 else { return }
        Self.lastPendingRevocationRetryAt = Date()
        // v1.2 (2026-06 실사용 점검): 같은 Apple ID로 재가입된 상태면 재시도 금지 — SiwA sub는
        //   동일 Apple ID에서 불변이라 pendingUserId == 현재 userId가 되고, 재로그인 register가
        //   서버 KV의 refresh_token을 '새 세션' 토큰으로 교체(secret은 사용자별 고정)했으므로
        //   여기서 폐기하면 새 세션이 .revoked → 돌발 강제 로그아웃 + 워치 신규 다이브 차단.
        //   재등록이 옛 토큰을 이미 대체해 폐기 의무도 이행 불가 — 마커만 정리하고 종료.
        if let currentUserId = Self.loadFromKeychain(account: Self.keychainAccountID),
           currentUserId == pendingUserId {
            Self.deleteFromKeychain(account: Self.keychainAccountPendingRevocation)
            authLog("ℹ️ pending 폐기 대상 사용자가 재가입됨 — 재시도 취소, 마커 정리(새 세션 보호)")
            return
        }
        Task.detached {
            authLog("🔁 SiwA pending 토큰 폐기 재시도: \(pendingUserId.prefix(8))...")
            _ = await Self.requestTokenRevocation(userId: pendingUserId)
        }
    }

    /// 공통 JSON POST 헬퍼 — 짧은 타임아웃, 2xx만 성공으로 로깅. 예외는 삼키고 로그만.
    /// v1.2 (2026-06 audit V4): 2xx 성공 시 응답 body 반환(register의 revocationSecret 파싱용),
    ///   실패 시 nil. 결과를 안 쓰는 호출부 호환을 위해 @discardableResult.
    @discardableResult
    private static func postJSON(url: URL, body: [String: String], label: String) async -> Data? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 12
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = payload
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            if (200..<300).contains(code) {
                authLog("✅ \(label) 성공 (\(code))")
                return data
            } else {
                authLog("⚠️ \(label) 비정상 응답 (\(code)) — 무시하고 진행")
                return nil
            }
        } catch {
            authLog("⚠️ \(label) 네트워크 실패 — 무시하고 진행: \(error.localizedDescription)")
            return nil
        }
    }
}
#endif
