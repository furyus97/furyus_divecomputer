//
//  SubscriptionManager.swift
//  DiveComputer
//
//  StoreKit 2 기반 구독 관리자.
//
//  v3.8 — Subscription-Gated App
//  v1.1.x — 다중 요금제: 3가지 티어 지원
//    • 연간(pro.annual)   — 자동갱신, 7일 무료 체험(Apple Introductory Offer), 구독그룹 E1A6BC2D
//    • 월간(pro.monthly)  — 자동갱신, 체험 없음, 동일 구독그룹(연↔월 업/다운그레이드)
//    • 1일권(pro.pass1day) — 비갱신 구독(Non-Renewing). 자동갱신 최소 단위가 1주라 1일은 불가 →
//                            Apple이 만료를 관리하지 않으므로 앱이 구매시각+24h로 직접 계산.
//    • status enum은 불변(.active 재사용), activePlan/dayPassExpiry 사이드 채널로 활성 상품 추적
//    • 앱 전체가 구독 gate 뒤에 위치, 만료 시 자동으로 PaywallView로 이동
//

import Foundation

/// v1.1.4 (2026-06): 무료 프로모션 게이트 — 구독(IAP)/StoreKit/페이월 코드는 '그대로' 두고
///   2026년 말까지 전 기능을 무료 개방한다(사용자 확보 우선). 이 enum은 `#if os(iOS)` '밖'에 둬서
///   워치 타깃(이 파일을 함께 컴파일)에서도 참조 가능 — SubscriptionManager 클래스는 iOS 전용이라 워치엔
///   없으므로 클래스 static으로 두면 워치가 빌드 실패함.
///   ★ 되돌리기(구독제 재개): promoFreeUntil을 과거 날짜(예: .distantPast)로 바꾸면 단 한 줄로 복구.
enum PromoConfig {
    /// 2027-01-01 12:00:00 UTC = **가장 늦은 시간대(UTC−12)의 2027-01-01 00:00**. 구독 재개 시 이 날짜를 과거로 변경.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 종전 값은 2027-01-01 00:00 UTC(1_798_761_600)였다. 문구
    ///   (`subscription.promo_free_banner`)는 "2026년 말까지 무료"라고 약속하는데, UTC 자정은 미주에선
    ///   12월 31일 오후다(PST 16:00, EST 19:00, BRT 21:00, HST 14:00) — 그 사용자들은 약속한 날의 저녁에
    ///   페이월을 보고 워치의 effectiveIsPro 프로모 게이트도 함께 닫혔다. 모든 시간대에서 현지 12월 31일
    ///   24:00까지 유지하려면 마지막 자정(UTC−12)까지 열어 둬야 한다. 동쪽 시간대(최대 UTC+14)에서는
    ///   1월 1일 낮까지 무료가 더 이어진다 — 약속보다 짧아지는 쪽이 아니라 길어지는 쪽으로 틀리는 편을 택한다.
    ///   이 enum은 워치 타깃도 같은 파일로 컴파일하므로 폰·워치가 같은 순간에 닫힌다(값 하나).
    static let promoFreeUntil = Date(timeIntervalSince1970: 1_798_804_800)
    static var isFreeActive: Bool { Date() < promoFreeUntil }
}

// MARK: - 구독 상품 ID

/// v2.2 (2026-09-27, 오너 결정 §14): `#if os(iOS)` 밖으로 옮겼다 — 워치가 StoreKit 2로 권한을 **스스로** 확인하려면
///   상품 ID가 필요하다. 워치에 ID 사본을 두면 한쪽만 바뀌는 순간 워치가 결제자를 못 알아본다(값 하나, 두 타깃).
nonisolated enum SubscriptionProduct: String, CaseIterable {
    /// DiveCore Pro 연간 자동갱신 구독 — 첫 구독 시 7일 무료 체험
    /// v3.8.1: `.pro.yearly` → `.pro.annual` (이전 ID는 Family Sharing 설정 후 삭제되어 Apple 영구 잠김)
    case yearly  = "dev.furyus.divecomputer.pro.annual"

    /// v1.1.x: 월간 자동갱신 구독 — 연간과 같은 구독그룹. 체험 없음.
    case monthly = "dev.furyus.divecomputer.pro.monthly"

    /// v1.1.x: 1일권 — 비갱신 구독(Non-Renewing). 자동갱신 불가(최소 1주) → 앱이 24h 만료 계산.
    case daily   = "dev.furyus.divecomputer.pro.pass1day"

    /// 자동갱신 구독인지 (1일권만 비갱신)
    var isRecurring: Bool { self != .daily }

    /// 페이월/관리화면에서의 표시 순서 (연 → 월 → 1일)
    var sortOrder: Int {
        switch self {
        case .yearly: return 0
        case .monthly: return 1
        case .daily: return 2
        }
    }

    /// 1일권 유효기간(구매 시각 + 24h) — 폰(SubscriptionManager.dayPassDuration)과 워치 검증기가 함께 쓴다.
    static let dayPassDuration: TimeInterval = 24 * 60 * 60
}

// MARK: - v2.2 (2026-09-27, 오너 결정 §13·§14): 명시적 권한(entitlement) 모델
//
// 종전에는 '구독 중인가'를 게이트마다 따로 물었다 — `status == .expired`(AI 생성·Studio), `status.hasAccess ||
// status == .expired`(루트), `effectiveIsPro`(워치). 그래서 **구매한 적이 없는 사용자(.notSubscribed)**는 어느 게이트에도
// 해당하지 않은 채 루트의 dismiss 불가 페이월에 갇혔다 — 프로모가 끝나는 2027-01-01 12:00 UTC부터, 프로모 기간에
// 쌓은 자기 로그북을 열 수 없었다(오너 결정 §13이 금지한 바로 그 구조).
//
// 이제 권한은 두 등급이고, 모든 게이트는 `EntitlementGate`만 읽는다.
//   • archiveBasic — 로그인한 **모든** 사용자. 로그북·기본 로그 상세·기존 리포트/프로젝트 열람·본인 데이터 내보내기
//                    (CSV/UDDF/JSON)·가져오기·iCloud 동기화·계정 관리·비행금지 표시. 구독 여부와 무관하다.
//   • pro          — 위 전부 + 유료 기능(`EntitlementFeature.requiredEntitlement == .pro`).
// 유료 기능 목록은 **현재 게이트에서 그대로** 가져왔다(새로 잠근 것 없음): AI 리포트 생성, Studio 새 프로젝트,
// 워치 새 다이빙 시작. 페이월이 광고하는 'iCloud 자동 백업'은 기존에도 만료 사용자에게 열려 있었고(본인 데이터
// 열람·기기 이전용), 잠그면 기기 변경 시 기록을 잃는다 — 데이터 무결성이 우선이라 기본 등급에 둔다(오너 확인 항목).
//
// ⚠️ 이 모델은 **기능 접근만** 다룬다. 권한에 따라 다이브 엔진의 안전 한계(수심·NDL·경보)를 바꾸는 것은
//   오너 재요청 범주(§18)이며, 여기서 그런 분기를 만들지 않는다.

/// 앱이 부여하는 권한 등급.
nonisolated enum Entitlement: String, Codable, Equatable, Sendable {
    case archiveBasic
    case pro
}

/// 이 기기에서 지금 판정한 권한. `unresolved` = 콜드 스타트의 StoreKit 확인이 아직 끝나지 않음.
nonisolated enum EntitlementAccess: Equatable, Sendable {
    case unresolved
    case archiveBasic
    case pro
}

/// 게이트가 묻는 기능. 기본 등급 목록은 '잠그지 않는다'는 약속의 명세이기도 하다 — 테스트가 이 목록을 고정한다.
nonisolated enum EntitlementFeature: String, CaseIterable, Sendable {
    // 기본 보관함(archiveBasic) — 과거 기록 접근은 어떤 구독 상태에서도 잠그지 않는다.
    case logbook
    case logDetail
    case existingReports
    case existingStudioProjects
    case dataExport
    case dataImport
    case cloudSync
    case planner
    case diverCard
    case trips
    case noFlyStatus
    case accountManagement
    // 유료(pro) — 현재 게이트가 잠그던 것만.
    case aiReportGeneration
    case studioNewProject
    case watchNewDive

    var requiredEntitlement: Entitlement {
        switch self {
        case .aiReportGeneration, .studioNewProject, .watchNewDive:
            return .pro
        case .logbook, .logDetail, .existingReports, .existingStudioProjects, .dataExport, .dataImport,
             .cloudSync, .planner, .diverCard, .trips, .noFlyStatus, .accountManagement:
            return .archiveBasic
        }
    }
}

/// 권한 판정과 기능 게이트 — 순수 함수(테스트 대상). 폰·워치가 같은 파일을 컴파일한다.
nonisolated enum EntitlementGate {
    /// - Parameters:
    ///   - promoActive: `PromoConfig.isFreeActive`
    ///   - isLoading: StoreKit 확인 전(폰 `status == .loading`)
    ///   - hasPaidAccess: 실제 구매로 접근이 있는가(체험·유료·1일권·Apple 결제 유예·앱의 오프라인 유예 포함)
    static func access(promoActive: Bool, isLoading: Bool, hasPaidAccess: Bool) -> EntitlementAccess {
        if promoActive || hasPaidAccess { return .pro }
        if isLoading { return .unresolved }
        return .archiveBasic
    }

    /// 기능 허용 여부.
    ///   기본 등급 기능은 무조건 허용한다 — 판정이 끝나지 않았어도, 구매 이력이 없어도.
    ///   유료 기능은 `.archiveBasic`으로 **확정**됐을 때만 막는다. 확인 중(`.unresolved`)에는 막지 않는다:
    ///   종전 게이트도 로딩 중엔 막지 않았고(`status != .expired`), 막으면 앱 시작 직후 결제 사용자의 자동 AI 분석이
    ///   조용히 건너뛰어진다(iPhoneDiveViewModel.generateReport 주석). 로딩 동안 루트는 스플래시라 수동 경로는 없다.
    static func allows(_ feature: EntitlementFeature, access: EntitlementAccess) -> Bool {
        switch feature.requiredEntitlement {
        case .archiveBasic: return true
        case .pro:          return access != .archiveBasic
        }
    }
}

/// 권한이 어디서 왔는가 — 워치가 오프라인 유예를 줄지 정할 때 쓴다(§14).
nonisolated enum EntitlementBasis: String, Codable, Equatable, Sendable {
    /// 권한 없음(archiveBasic)
    case none
    /// 무료 프로모션 — `PromoConfig.promoFreeUntil`까지만 의미가 있다. 구독이 아니므로 유예 없음.
    case promo
    /// 연·월 자동갱신(유료 기간) — 갱신이 오프라인에서 일어날 수 있어 유예 대상.
    case autoRenewable
    /// 자동갱신의 무료 체험 기간 중 **자동갱신이 꺼졌거나 확인하지 못한** 체험 — 유예 없음(체험 연장 방지).
    case trial
    /// v2.2 리뷰 반영 (2026-09-27, §14): 자동갱신이 **켜진** 무료 체험 — 체험이 끝나면 Apple이 서버에서 유료로 전환하므로
    ///   기기가 오프라인이면 전환을 모른다. 워치는 자동갱신(`autoRenewable`)과 같은 오프라인 유예를 준다(유효한 구독이다).
    ///   `RenewalInfo.willAutoRenew == true`를 **확인했을 때만** 이 근거가 된다 — 확인하지 못하면 `.trial`(유예 없음).
    case trialAutoRenewing
    /// 1일권(비갱신) — Apple이 갱신하지 않아 만료가 확정적이다. 유예 없음.
    case dayPass
    /// 2.2 이전 폰이 보낸 isPro+proExpiry — 종류를 알 수 없다(결제자 편으로 자동갱신처럼 다룬다).
    case legacyUnknown
}

/// 폰 → 워치 권한 전송 형식(WatchConnectivity applicationContext/sendMessage, 프로퍼티 리스트 타입만).
///   `authState["entitlement"]` 사전으로 실린다. 기존 `isPro`/`proExpiry` 키는 2.2 이전 워치 빌드를 위해 그대로 함께 보낸다.
///   `verifiedAt`은 **보낸 시각이 아니라 폰이 판정한 시각**이다 — 캐시 재전송(resendCachedAuthState)이 새 스탬프로 나가도
///   워치가 더 새 검증(워치 자체 StoreKit)을 옛 판정으로 덮지 않게 한다.
nonisolated struct EntitlementWire: Equatable, Sendable {
    static let payloadKey = "entitlement"

    var tier: Entitlement
    var basis: EntitlementBasis
    /// 알려진 만료(서버 시각). 과거일 수 있다 — 결제 유예·앱 유예 중인 결제자의 마지막 만료.
    var expiresAt: Date?
    /// 폰이 이 판정을 내린 시각.
    var verifiedAt: Date
    /// 폰이 StoreKit으로 확인한 것이 아니라 **자체 유예**(오프라인·미래-만료·프로모 중 표시 플랜)로 유지하는 Pro.
    ///   참이면 워치는 `verifiedAt`을 유효 시점으로 쓰지 않는다 — 폰 유예 위에 워치 유예가 겹쳐 늘어나지 않게.
    var graceAssumed: Bool
    /// v2.2 리뷰 반영 (2026-09-27, §14): `archiveBasic` 판정의 근거 — StoreKit 서버가 권한 종료를 **확정**했거나
    ///   (`storeKitConfirmsNoEntitlement`) 환불·취소(revocation)를 관측했을 때만 참이다. 폰 자신의 7일 유예가 끝났을
    ///   뿐이거나 StoreKit에 닿지 못한 채 내린 '권한 없음'은 거짓 — 워치는 그런 판정으로 자기 14일 유예를 끊지 않는다.
    ///   Pro 판정에서는 의미가 없다(항상 false).
    var noneConfirmed: Bool

    init(tier: Entitlement, basis: EntitlementBasis, expiresAt: Date?, verifiedAt: Date, graceAssumed: Bool,
         noneConfirmed: Bool = false) {
        self.tier = tier
        self.basis = basis
        self.expiresAt = expiresAt
        self.verifiedAt = verifiedAt
        self.graceAssumed = graceAssumed
        self.noneConfirmed = noneConfirmed
    }

    var dictionary: [String: Any] {
        var d: [String: Any] = [
            "tier": tier.rawValue,
            "basis": basis.rawValue,
            "verifiedAt": verifiedAt.timeIntervalSince1970,
            "graceAssumed": graceAssumed,
            "noneConfirmed": noneConfirmed
        ]
        if let expiresAt { d["expiresAt"] = expiresAt.timeIntervalSince1970 }
        return d
    }

    /// 모르는 등급·근거 값(다음 버전)이거나 필수 키가 없으면 nil — 수신 측은 기존 isPro 키로 되돌아간다.
    init?(dictionary d: [String: Any]) {
        guard let tierRaw = d["tier"] as? String, let tier = Entitlement(rawValue: tierRaw),
              let basisRaw = d["basis"] as? String, let basis = EntitlementBasis(rawValue: basisRaw),
              let verified = d["verifiedAt"] as? TimeInterval, verified.isFinite, verified > 0 else { return nil }
        self.tier = tier
        self.basis = basis
        self.verifiedAt = Date(timeIntervalSince1970: verified)
        if let exp = d["expiresAt"] as? TimeInterval, exp.isFinite, exp > 0 {
            self.expiresAt = Date(timeIntervalSince1970: exp)
        } else {
            self.expiresAt = nil
        }
        self.graceAssumed = (d["graceAssumed"] as? Bool) ?? false
        // 키가 없으면 확정되지 않은 것으로 본다 — 불확실한 '권한 없음'이 결제자의 유예를 끊지 않게.
        self.noneConfirmed = (d["noneConfirmed"] as? Bool) ?? false
    }
}

#if os(iOS)
import StoreKit
import Combine
#if os(iOS)
import UIKit   // v1.2 (2026-06): purchase(confirmIn:) 씬 지정용
#endif
import Network   // v1.2 (2026-06 실사용 점검): 오프라인 갱신 유예 — 네트워크 도달성 1회 확인용
import os        // v1.2 (2026-06 실사용 점검): OSAllocatedUnfairLock — 네트워크 콜백 1회 resume 보장

/// 현재 접근 권한을 부여하는 플랜 (라벨/만료 표시용 사이드 채널)
/// status enum은 그대로 두고(.active 재사용) 어떤 상품이 활성인지만 별도 추적 → 기존 switch 무영향
enum ActivePlan: String {
    case none
    case annual
    case monthly
    case dayPass
}

// MARK: - Subscription Status

/// 사용자의 구독 상태
enum SubscriptionStatus: Equatable {
    /// 로딩 중 — 아직 확인 안 됨 (앱 시작 직후)
    case loading

    /// 구독 없음 — 무료 체험도 안 받음 → PaywallView
    case notSubscribed

    /// 7일 무료 체험 중 (StoreKit introductory offer)
    /// daysRemaining: 남은 일수 (0~7)
    case inTrial(daysRemaining: Int)

    /// 정식 구독 중 (유료 기간)
    case active

    /// 구독 만료(구독 이력 있음) — v1.2 (2026-06 실사용 잔여): read-only 티어.
    ///   iPhone: 메인 UI 열람 허용 + 만료 배너 + 닫을 수 있는 페이월 시트(RootView .expired 분기 참조).
    ///   새 AI 리포트 생성 등 Pro 액션만 각 터치포인트에서 차단. 워치: 새 다이빙 시작만 Pro 가드(WatchRootView).
    case expired

    /// Pro 기능 접근 가능한지
    var hasAccess: Bool {
        switch self {
        case .inTrial, .active:
            return true
        case .loading, .notSubscribed, .expired:
            return false
        }
    }

    /// 체험 중인지
    var isInTrial: Bool {
        if case .inTrial = self { return true }
        return false
    }
}

// MARK: - Subscription Manager

@MainActor
final class SubscriptionManager: ObservableObject {
    static let shared = SubscriptionManager()

    /// 현재 구독 상태
    /// v1.1.4: 무료 프로모 기간엔 첫 프레임 깜빡임(페이월/로딩) 방지 위해 .active로 시드.
    @Published var status: SubscriptionStatus = PromoConfig.isFreeActive ? .active : .loading

    /// Pro 구독 활성화 여부 (하위 호환 — status.hasAccess의 derived)
    @Published var isPro: Bool = PromoConfig.isFreeActive

    /// 현재 유효한 구독 트랜잭션 (자동갱신 구독일 때만 — 1일권은 nil, dayPassExpiry 사용)
    @Published var activeSubscription: Transaction? = nil

    /// v1.1.x: 현재 접근 권한을 부여하는 플랜 (연/월/1일권/없음) — 라벨/만료 표시용
    @Published var activePlan: ActivePlan = .none

    /// v1.1.x: 1일권(비갱신)의 앱 계산 만료 시각 (구매시각 + 24h). 자동갱신 구독이면 nil.
    @Published var dayPassExpiry: Date? = nil

    /// 사용 가능한 상품 목록 (연/월/1일권)
    @Published var availableProducts: [Product] = []

    /// 1일권 유효기간 (24시간) — v2.2: 워치 검증기와 같은 값 하나(SubscriptionProduct.dayPassDuration).
    static let dayPassDuration: TimeInterval = SubscriptionProduct.dayPassDuration

    /// v2.2 (2026-09-27, §14): 마지막 권한 판정 시각 — 상태가 정해질 때(setStatus)와 StoreKit scan이 끝날 때 찍는다.
    ///   워치로 보내는 권한의 `verifiedAt`이다 — 전송 시각이 아니다. 메모리 전용(영속 키 없음): 재실행 직후엔
    ///   첫 판정까지 nil이고, 그동안 보내는 판정은 '지금'으로 찍힌다(로딩 중 음성 푸시는 이미 막혀 있다).
    private(set) var lastEntitlementResolvedAt: Date?
    /// v2.2 리뷰 반영 (2026-09-27, §14): 마지막 scan의 '권한 없음'이 **확정**됐는가 — StoreKit 서버가 종료를 양성 확정했거나
    ///   (`storeKitConfirmsNoEntitlement`) 환불·취소를 관측했을 때만 참. 워치로 보내는 archiveBasic 판정의 `noneConfirmed`다.
    ///   폰 자신의 7일 유예가 끝났을 뿐이면 거짓 — 워치는 그런 판정으로 자기 14일 유예를 끊지 않는다. 메모리 전용.
    private(set) var lastNoEntitlementConfirmed = false
    /// v2.2 리뷰 반영 (2026-09-27, §14): 현재 체험의 자동갱신이 켜져 있다고 **확인**됐는가(RenewalInfo.willAutoRenew).
    ///   참이면 워치에 `.trialAutoRenewing`(오프라인 유예 대상)을 보낸다. 확인하지 못하면 거짓(`.trial`, 유예 없음).
    ///   폰 자신의 유예 정책(체험은 앵커 없음)은 바꾸지 않는다. 메모리 전용.
    private(set) var trialWillAutoRenew = false

    /// v1.2: 1일권 만료 시각에 1회 재검증을 발화하는 타이머 (앱 포그라운드 유지 중 만료 미반영 방지)
    private var dayPassExpiryTimer: Timer?

    /// 마지막 성공 구매 시각 — keepStale("직후 구매 race")을 이 윈도우 내로 한정하기 위함.
    /// 이게 없으면 캐시된 미래 만료일을 영구 신뢰해, revocation 업데이트를 놓치면 세션 내내 접근이 유지됨.
    private var lastSuccessfulPurchaseAt: Date?

    /// 직후 구매 race 허용 윈도우 (s) — currentEntitlements 반영 지연 보정용. 이 시간 지나면 더 이상 신뢰 안 함.
    /// v1.2 (2026-06 audit P3): nonisolated — @MainActor 클래스의 static let을 nonisolated 함수
    ///   (shouldKeepStaleAccess)가 참조하면 Swift 6 모드에서 actor 격리 오류가 된다(현재는 경고).
    ///   불변 Sendable(TimeInterval) 상수라 격리 해제가 안전.
    nonisolated static let purchaseRaceWindow: TimeInterval = 120

    /// keepStale 판정 — 순수 함수(StoreKit 비의존)라 단위 테스트 가능.
    /// 유효한 권한은 currentEntitlements 경로(checkEntitlementStatus 상단)에서 이미 처리되므로, 이 판정에
    /// 도달했다는 것 자체가 "권한이 currentEntitlements에 없음"을 뜻한다(만료/환불/취소/직후구매 미반영).
    /// 따라서 만료일이 미래여도(환불은 원래 기간 끝까지 미래로 남음) **최근 구매 윈도우 내일 때만** 유지하고,
    /// 그 외에는 유지하지 않는다 → revocation 트랜잭션 업데이트를 놓치거나 지연돼도 무한 접근을 막는다.
    nonisolated static func shouldKeepStaleAccess(plan: ActivePlan, dayPassExpiry: Date?, subscriptionExpiry: Date?, lastPurchaseAt: Date?, now: Date) -> Bool {
        guard let purchasedAt = lastPurchaseAt, now.timeIntervalSince(purchasedAt) < purchaseRaceWindow else { return false }
        switch plan {
        case .dayPass:           return (dayPassExpiry.map { $0 > now } ?? false)
        case .annual, .monthly:  return (subscriptionExpiry.map { $0 > now } ?? false)
        case .none:              return false
        }
    }

    // MARK: - v1.2.1 오프라인 유예 (offline grace)

    /// v1.2.1 (2026-06 오프라인 유예): 유예 윈도우(7일) — 직전 검증에서 "유료" 자동갱신(연/월)이 유효했는데
    ///   기기 캐시상 만료시각만 지난 경우(리브어보드 등 장기 오프라인에서 Apple이 서버측 갱신을 청구했어도
    ///   기기가 갱신 트랜잭션을 못 받아온 상태) 접근을 유지하는 상한. Apple Billing Grace Period(16일)보다
    ///   짧게 보수적으로 운영. 1일권(비갱신)·체험(introductory)에는 적용하지 않는다.
    nonisolated static let offlineGraceWindow: TimeInterval = 7 * 24 * 60 * 60

    /// v1.2.1: 마지막으로 검증된 "유료" 자동갱신 권한의 만료시각/플랜 영속 키 (UserDefaults)
    nonisolated static let graceExpiryKey = "SubGrace_lastPaidExpiry"
    nonisolated static let gracePlanKey   = "SubGrace_lastPaidPlan"

    /// v1.2.1: 오프라인 유예 판정 — 순수 함수(StoreKit 비의존)라 단위 테스트 가능.
    /// 모두 충족할 때만 유예:
    ///   1) 직전 검증에서 "유료"(체험 아님) 연/월 자동갱신이 유효했고(anchor 존재),
    ///   2) 그 만료시각이 **이미 지났으며**(만료가 미래인데 권한이 사라졌다면 환불/취소 시그니처 —
    ///      유예 금지, shouldKeepStaleAccess와 동일한 보수 설계),
    ///   3) 만료 후 offlineGraceWindow(7일) 이내일 것.
    /// 환불(revocation) 트랜잭션 수신 시 handleVerified가 anchor를 지워 유예가 즉시 끊긴다.
    nonisolated static func offlineGracePlan(lastPaidExpiry: Date?, lastPaidPlanRaw: String?, now: Date) -> ActivePlan? {
        guard let exp = lastPaidExpiry,
              let raw = lastPaidPlanRaw,
              let plan = ActivePlan(rawValue: raw),
              plan == .annual || plan == .monthly,
              exp <= now,
              now < exp.addingTimeInterval(offlineGraceWindow) else { return nil }
        return plan
    }

    /// v1.1.5 (2026-07): 미래-만료 유예 판정 — 순수 함수(테스트 가능). offlineGracePlan(과거-만료)과 대칭.
    /// 직전 검증에서 확정한 유료 연/월 구독의 만료시각이 **아직 미래**인데 currentEntitlements가 비어버린 경우.
    /// 유효 기간 내에 권한이 사라지는 정상 사유는 환불/취소뿐이고, 그것은 handleVerified가 anchor를 즉시
    /// 지워 이 판정에 도달하지 않는다 → 만료 전 currentEntitlements 공백은 StoreKit 일시 장애로 간주.
    /// 호출부는 StoreKit이 종료를 **양성 확정**하지 않는 한 접근을 유지한다(과거-만료 유예와 동일한 보수 설계).
    /// 이 케이스엔 7일 윈도우를 적용하지 않는다 — 만료 자체가 미래라 아직 정상 유효 기간이기 때문.
    nonisolated static func futureExpiryGracePlan(lastPaidExpiry: Date?, lastPaidPlanRaw: String?, now: Date) -> ActivePlan? {
        guard let exp = lastPaidExpiry,
              let raw = lastPaidPlanRaw,
              let plan = ActivePlan(rawValue: raw),
              plan == .annual || plan == .monthly,
              exp > now else { return nil }
        return plan
    }

    /// v2.0.2: **프로모 기간의 '표시용 플랜' 복원** — 지어내지 않고, 실제 구매 기록에서만 되살린다.
    ///   프로모 중엔 setStatus가 status를 항상 .active로 강제하므로, checkEntitlementStatus의 유예 분기
    ///   두 곳(오프라인/미래-만료)은 바로 앞의 `if status.hasAccess { return }`에서 먼저 빠져나가
    ///   activePlan을 세팅할 기회가 없다. (그 분기의 "유예 진입 시점엔 hasAccess일 수 없다"는 주석은
    ///   프로모가 켜져 있는 동안에는 성립하지 않는다 — status 시드가 .active다.)
    ///   그래서 실제 연·월 결제자가 오프라인에서 앱을 새로 켜 currentEntitlements가 비면 플랜이 .none이
    ///   되고, '구독 관리' 행과 계정 삭제의 "구독은 자동으로 취소되지 않습니다" 경고가 통째로 사라진다
    ///   — v2.0.1 감사 P2가 막으려던 바로 그 인구다(결제가 계속되는 방향이라 더 해롭다).
    ///   anchor(graceExpiryKey/gracePlanKey)는 StoreKit이 "유료" 자동갱신 권한을 확정했을 때만 기록되므로
    ///   여기서 돌려주는 플랜은 라벨 조작이 아니라 **구매 기록**이다. 구매한 적 없는 프로모 사용자는
    ///   anchor가 없어 nil → activePlan은 .none으로 남는다.
    ///   접근 권한과는 무관하다(프로모가 이미 부여한다) — 표시 게이트 전용.
    nonisolated static func promoDisplayPlan(lastPaidExpiry: Date?, lastPaidPlanRaw: String?, now: Date) -> ActivePlan? {
        futureExpiryGracePlan(lastPaidExpiry: lastPaidExpiry, lastPaidPlanRaw: lastPaidPlanRaw, now: now)
            ?? offlineGracePlan(lastPaidExpiry: lastPaidExpiry, lastPaidPlanRaw: lastPaidPlanRaw, now: now)
    }

    /// v1.2 (2026-06 P0/P1): 진짜 "Apple 도달성" 1회 프로브 — 오프라인 유예 게이트용.
    /// 온라인 상태에서 currentEntitlements가 만료를 확정한 사용자에게까지 유예가 적용돼
    /// 최대 7일 Pro가 유지되던 누수를 막는다(checkEntitlementStatus의 유예 분기에서 호출).
    /// 종전 구현(NWPathMonitor path==.satisfied)의 결함: 캡티브 포털 로그인 페이지·DNS 장애·
    /// App Store 일시 장애에서도 "경로는 satisfied"라 reachable=true가 나와 유예가 미적용되고
    /// 결제 사용자가 잘못 만료되는 P0가 있었다. → 단순 네트워크 경로가 아니라 Apple과의 실제
    /// 왕복을 확인하도록 변경.
    /// 구현: Apple 캡티브포털 엔드포인트 https://captive.apple.com/hotspot-detect.html 로
    /// ≤3초 타임아웃 HTTPS 프로브. HTTP 200 + 본문에 "Success"가 포함될 때만 reachable=true.
    /// 그 외 모든 경우(오프라인·throw·타임아웃·캡티브포털이 로그인 HTML 반환·DNS/장애·비200)는
    /// false(unreachable) → 기존 7일 유예 유지(보수적: 결제 사용자 조기 만료 방지).
    /// 캐시된 "Success"에 속지 않도록 .reloadIgnoringLocalAndRemoteCacheData + ephemeral 세션 사용.
    /// withCheckedContinuation 미사용(URLSession async)으로 이중 resume/크래시 원천 차단.
    /// 참고: 본 파일 전체가 `#if os(iOS)`로 감싸여 워치 타깃에선 빈 파일이고 URLSession은 양 OS 모두
    /// 가용 — 별도 OS 가드 불필요.
    nonisolated static func isNetworkReachable() async -> Bool {
        let probeURL = URL(string: "https://captive.apple.com/hotspot-detect.html")!
        var request = URLRequest(url: probeURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 3   // ≤3초 — 콜백 미도착 시 기존 폴백과 동일하게 실패 처리
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 3
        config.waitsForConnectivity = false   // 연결 대기 금지 — 오프라인이면 즉시 throw → false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            // HTTP 200 + 본문 "Success" 둘 다 충족해야 진짜 Apple 도달로 인정.
            // 캡티브 포털은 자체 로그인 HTML(200/3xx)을 돌려줘 "Success"가 없으므로 false가 된다.
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return false
            }
            let body = String(decoding: data, as: UTF8.self)
            return body.contains("Success")
        } catch {
            // 오프라인·타임아웃·DNS/장애 등 모든 실패 → unreachable(기존 유예 유지, 회귀 없음).
            return false
        }
    }

    /// 1일권 만료 시각에 만료를 직접 적용하도록 예약.
    /// 주의: checkEntitlementStatus만 호출하면 line 265 `if status.hasAccess` 조기반환에 막혀
    ///   .active가 유지된다(만료 미반영). 따라서 콜백에서 만료를 직접 적용한 뒤 정식 재검증한다.
    private func scheduleDayPassExpiryCheck(at expiry: Date) {
        dayPassExpiryTimer?.invalidate()
        let interval = expiry.timeIntervalSinceNow
        guard interval > 0 else { return }
        let timer = Timer(timeInterval: interval + 1, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // 만료 시각 도달: 여전히 1일권으로 접근 중이고 만료됐으면 즉시 접근 차단.
                if self.activePlan == .dayPass, let exp = self.dayPassExpiry, exp <= Date() {
                    self.activeSubscription = nil
                    self.dayPassExpiry = nil
                    self.activePlan = .none
                    self.setStatus(.expired)   // v1.1.4: chokepoint(프로모 중엔 .active로 오버라이드, isPro도 소유)
                    dlog("⏳ 1일권 만료 — 접근 차단(status=.expired)")
                }
                // 자동갱신 전환 등 다른 변화도 반영하도록 정식 재검증.
                await self.checkEntitlementStatus()
            }
        }
        // 스크롤 등 UI 트래킹 중에도 발화하도록 .common 모드 등록.
        RunLoop.main.add(timer, forMode: .common)
        dayPassExpiryTimer = timer
    }

    /// 연간 구독 상품 (편의 접근자)
    var annualProduct: Product? {
        availableProducts.first { $0.id == SubscriptionProduct.yearly.rawValue }
    }
    /// 하위 호환 별칭
    var yearlyProduct: Product? { annualProduct }
    /// 월간 구독 상품
    var monthlyProduct: Product? {
        availableProducts.first { $0.id == SubscriptionProduct.monthly.rawValue }
    }
    /// 1일권 상품
    var dailyPassProduct: Product? {
        availableProducts.first { $0.id == SubscriptionProduct.daily.rawValue }
    }
    /// 티어로 상품 조회
    func product(for tier: SubscriptionProduct) -> Product? {
        availableProducts.first { $0.id == tier.rawValue }
    }

    /// 로딩 상태
    @Published var isLoading: Bool = false

    /// 마지막 구매/복원 에러 (UI 표시용)
    @Published var lastError: String? = nil
    /// v1.1.5 (2026-07): Ask to Buy(가족 승인 대기) 등 '보류'는 실패가 아니므로 lastError와 분리한다.
    ///   PaywallView가 '구매 실패 + 다시 시도' 얼럿이 아니라 승인 대기 정보 안내로 표시하도록.
    @Published var pendingApprovalMessage: String? = nil
    /// v1.2 (2026-06 실사용 잔여): 직전 권한 상실이 환불/취소(revocation)였는지 — 만료 문구 구분 표시용.
    @Published var lastEntitlementWasRevoked: Bool = false

    private var updateListenerTask: Task<Void, Error>? = nil

    /// v1.2 (2026-08 concurrency): StoreKit 확인은 여러 scene/구매/transaction listener에서 동시에
    /// 들어온다. @MainActor 메서드라도 `await`마다 재진입하므로 두 검증이 서로의
    /// activePlan/dayPassExpiry를 덮을 수 있다. 한 번의 검증을 공유해 commit 순서를 직렬화한다.
    private var entitlementCheckTask: Task<Void, Never>?
    /// 진행 중 scan 사이에 들어온 만료/환불/구매 재검증 요청까지 한 번 더 drain하기 위한 세대값.
    private var entitlementCheckRequestedGeneration: UInt64 = 0
    private var entitlementCheckCompletedGeneration: UInt64 = 0
    private var entitlementCheckWorkerID: UInt64 = 0

    init() {
        // 트랜잭션 업데이트 리스너 시작
        updateListenerTask = listenForTransactions()
        // 상품 로드 → 구독 상태 확인 순서.
        // v1.2 (2026-06 P2 fix): 과거엔 checkEntitlementStatus가 loadProducts보다 먼저라
        //   콜드런치 시 구독 그룹/상품이 아직 nil → 오프라인-유예 게이트가 온라인 '만료' 사용자에게
        //   Pro를 잘못 부여(세션 내내 유지)했다. 상품을 먼저 로드해 유예 판정이 그룹 정보를 갖게 한다.
        //   유효 권한(currentEntitlements) 경로는 상품 불필요해 정상 사용자엔 영향 미미(스플래시 중 처리),
        //   오프라인이면 loadProducts 실패해도 currentEntitlements 비어→유예 분기→도달성 unreachable→유예 유지(정상).
        Task {
            await loadProducts()
            await checkEntitlementStatus()
        }
    }

    deinit {
        updateListenerTask?.cancel()
        entitlementCheckTask?.cancel()
    }

    // MARK: - 트랜잭션 리스너

    /// 앱 실행 중 구매/갱신/취소 등 트랜잭션 변경 감지
    private func listenForTransactions() -> Task<Void, Error> {
        Task.detached {
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await self.handleVerified(transaction)
                    await transaction.finish()
                }
            }
        }
    }

    // MARK: - 구독 상태 확인

    /// 현재 유효한 구독/1일권이 있는지 확인하고 status 업데이트
    ///
    /// v1.1.x 다중상품: 자동갱신(연/월)은 currentEntitlements에서 "가장 늦게 만료"되는 것을 선택하고,
    /// 1일권(비갱신)은 Apple이 만료를 관리하지 않으므로 productID로 찾아 구매시각+24h를 앱이 직접 계산한다.
    /// v1.1.4 (2026-06): 모든 status 결정이 거쳐야 하는 단일 chokepoint.
    ///   무료 프로모 기간엔 실제 엔타이틀먼트와 무관하게 .active/isPro=true로 강제(IAP/StoreKit 코드는 유지).
    ///   isPro도 여기서 소유 — 이 파일이 isPro를 여러 분기에서 직접 쓰던 걸 일원화해, isPro=false가 워치로
    ///   새어나가는 걸 막는다. 프로모 종료(promoFreeUntil 과거로) 시 실제 라우팅 자동 복구.
    private func setStatus(_ newStatus: SubscriptionStatus) {
        // v2.2 (§14): 판정 시각 — 구매 직후·1일권 만료 타이머처럼 scan 밖에서 상태가 정해져도 워치 권한의 verifiedAt이
        //   그 판정을 가리키게 한다. (scan 끝의 defer도 같은 값을 쓴다.) 이게 없으면 구매 직후 push가 옛 판정 시각을 달고
        //   나가, 워치가 더 최근에 적은 '권한 없음'을 이기지 못한다.
        lastEntitlementResolvedAt = Date()
        if PromoConfig.isFreeActive {
            status = .active
            isPro = true
            // v2.0.2: 프로모 중 `if activePlan == .none { activePlan = .annual }`로 플랜 라벨을 지어내던
            //   줄을 제거한다. 구매한 적 없는 무료 프로모 사용자에게 '연간 플랜 + 실제 연간 가격' 세부
            //   정보 카드, '구독 관리' 행(자기 상품이 없는 Apple 시트가 열린다), 계정 삭제 화면의
            //   "구독은 자동으로 취소되지 않습니다" 경고가 한꺼번에 떴다 — 셋 다 거짓이고, 같은 화면
            //   위쪽의 프로모 배너("구독 없이 무료")와 정면으로 모순됐다. Release에서 가격을 지어내지
            //   않는다는 규칙(PaywallView.tierPrice / SubscriptionView.priceDisplay)과 같은 이유다.
            //   (이 대입이 발화하는 지점은 fresh 설치의 마지막 블록이 아니라 stale 강등 setStatus(.expired)다 —
            //    프로모 중엔 status가 항상 hasAccess라 그 아래 경로가 모두 조기 반환된다.)
            //   ⚠️ 다만 '아무것도 넣지 않기'는 반대 방향으로 틀린다: 같은 이유로 유예 분기도 도달 불가라
            //   실제 연·월 결제자가 오프라인에서 앱을 켜면 플랜을 잃고 관리 행·삭제 경고가 사라진다.
            //   그래서 **실제 구매 기록(유예 anchor)이 있을 때만** 복원한다(promoDisplayPlan 주석 참조).
            if activePlan == .none, let anchored = Self.promoDisplayPlan(
                lastPaidExpiry: UserDefaults.standard.object(forKey: Self.graceExpiryKey) as? Date,
                lastPaidPlanRaw: UserDefaults.standard.string(forKey: Self.gracePlanKey),
                now: Date()
            ) {
                activePlan = anchored
            }
        } else {
            status = newStatus
            isPro = newStatus.hasAccess
        }
    }

    /// v1.1.4: '진짜' 유료 엔타이틀먼트 보유 여부 — 무료 프로모로 부풀려진 isPro와 구분.
    ///   프로모 중 fake '구독 활성/관리/해지' UI가 뜨지 않도록 이 신호로 게이트.
    var hasRealEntitlement: Bool { activeSubscription != nil || dayPassExpiry != nil }

    /// v2.0.1 (감사 P2): **Apple 관리 시트로 실제 관리할 수 있는 플랜인가** — 표시 게이트 전용.
    ///
    ///   hasRealEntitlement(트랜잭션/만료 객체 보유)를 표시 게이트로 쓰면 두 방향으로 틀린다:
    ///   ① 1일권은 Non-Renewing Subscription이라 `AppStore.showManageSubscriptions`에 **나오지 않는다.**
    ///      그런데 dayPassExpiry != nil이라 '구독 관리' 행이 떴고, 탭하면 자기 상품이 없는 시트가 열렸다.
    ///      계정 삭제 화면의 "구독은 자동으로 취소되지 않습니다" 경고도 1일권에는 애초에 틀린 안내다
    ///      (갱신되지 않으므로 취소할 것이 없다).
    ///   ② 오프라인·미래-만료 유예 중인 **실제 연/월 구독자**는 activeSubscription·dayPassExpiry가 둘 다
    ///      nil이 되어(유예 분기가 그렇게 세팅한다) 관리 행과 삭제 경고가 통째로 사라졌다 — 정작 취소를
    ///      안내해야 하는 사람이다.
    ///   두 경우 모두 activePlan은 옳은 값을 들고 있으므로 플랜으로 판정한다.
    var hasManageableSubscription: Bool { activePlan == .annual || activePlan == .monthly }

    /// 접근 권한을 부여하는 유료 플랜을 들고 있는가(유예 포함) — 구독 세부 정보 표시용.
    ///   hasRealEntitlement와 달리 유예 중인 결제자도 포함한다.
    var hasPaidPlan: Bool { activePlan != .none }

    // MARK: - v2.2 (2026-09-27, 오너 결정 §13): 권한 판정 — 모든 게이트는 이것만 읽는다

    /// 이 기기의 권한. 프로모 중이면 .pro, 실제 구매 접근(체험·유료·1일권·유예)이면 .pro, 확인 중이면 .unresolved,
    ///   그 밖의 모든 로그인 사용자는 .archiveBasic — 로그북·상세·내보내기는 여기서도 열린다(EntitlementGate).
    var entitlementAccess: EntitlementAccess {
        EntitlementGate.access(promoActive: PromoConfig.isFreeActive,
                               isLoading: status == .loading,
                               hasPaidAccess: status.hasAccess)
    }

    /// 기능 게이트. 유료 기능의 터치포인트는 `status == .expired` 같은 개별 비교 대신 이것을 묻는다 —
    ///   종전 비교는 구매 이력 없는 사용자(.notSubscribed)를 빠뜨렸다(루트 페이월이 가려 주던 동안엔 드러나지 않았다).
    func allows(_ feature: EntitlementFeature) -> Bool {
        EntitlementGate.allows(feature, access: entitlementAccess)
    }

    /// 기본 보관함 사용자 중 **구매 이력이 있는**(만료) 사람인가 — 배너 문구 구분 전용(권한 판정에는 쓰지 않는다).
    var archiveUserHadSubscription: Bool { entitlementAccess == .archiveBasic && status == .expired }

    // MARK: - v2.2 (2026-09-27, 오너 결정 §14): 워치로 보내는 권한

    /// 워치 인증 push 한 건 — `nil`이면 보내지 않는다.
    struct WatchAuthPush: Equatable {
        /// 2.2 이전 워치 빌드가 읽는 값(프로모 중엔 항상 true).
        let isPro: Bool
        /// 2.2 이전 워치 빌드가 읽는 만료 — **미래 값만**(과거 만료를 보내면 옛 워치가 결제 유예 중인 결제자를 잠갔다).
        let proExpiry: Date?
        /// 2.2 워치가 읽는 권한 — 근거·만료(과거 포함)·판정 시각.
        let entitlement: EntitlementWire
    }

    /// v1.2 (2026-06 정밀) ispro-loading-push: StoreKit 권한 로딩 윈도우(.loading) 중에는 isPro=false를 워치로
    ///   푸시하지 않는다(워치 캐시가 일시적으로 강등돼 '새 다이빙 시작'이 잠기는 것을 막는다). Pro는 막지 않고
    ///   음성(false)만 억제한다. 로딩이 끝나면 .onChange(of: status)가 확정값을 다시 보낸다.
    ///   v2.2: ContentView.sendAuthStateToWatch에 있던 계산을 옮겼다 — 폰이 백그라운드로 깨어난 경로
    ///   (워치의 재확인 요청, 뷰가 없다)에서도 같은 값을 만들기 위해서다.
    func watchAuthPush(now: Date = Date()) -> WatchAuthPush? {
        if status == .loading && !isPro { return nil }
        // watch-sub-cache-expiry: 자동갱신(연/월)=activeSubscription?.expirationDate, 1일권=dayPassExpiry.
        //   이미 지난 만료는 legacy 키로 보내지 않는다 — Billing Grace Period 중인 자동갱신 구독은 isPro=true이면서
        //   expirationDate가 과거라, 그대로 보내면 옛 워치가 정상 결제자의 새 다이빙을 최대 ~28일 잠갔다.
        let rawExpiry: Date?
        switch activePlan {
        case .annual, .monthly: rawExpiry = activeSubscription?.expirationDate
        case .dayPass:          rawExpiry = dayPassExpiry
        case .none:             rawExpiry = nil
        }
        let legacyExpiry: Date? = rawExpiry.flatMap { $0 > now ? $0 : nil }
        let isTrial = activeSubscription?.offer?.type == .introductory
        let wire = Self.entitlementWire(
            promoActive: PromoConfig.isFreeActive,
            isPro: isPro,
            activePlan: activePlan,
            isTrial: isTrial,
            trialWillAutoRenew: trialWillAutoRenew,
            subscriptionExpiry: activeSubscription?.expirationDate,
            dayPassExpiry: dayPassExpiry,
            anchorExpiry: UserDefaults.standard.object(forKey: Self.graceExpiryKey) as? Date,
            noneConfirmed: lastNoEntitlementConfirmed,
            verifiedAt: lastEntitlementResolvedAt ?? now)
        return WatchAuthPush(isPro: isPro, proExpiry: legacyExpiry, entitlement: wire)
    }

    /// 워치 권한 전송 값 — 순수 함수(테스트 대상).
    ///   • 결제한 적 없어도 프로모 중이면 `.promo` — 워치는 프로모가 끝나는 순간 이 근거를 버린다(유예 없음).
    ///   • 연·월: 트랜잭션이 살아 있으면 StoreKit이 확인한 것(graceAssumed=false), 없으면(오프라인·미래-만료 유예,
    ///     프로모 중 표시 플랜) 폰의 **추정**이다(graceAssumed=true, 만료는 유예 앵커).
    ///   • 1일권: 만료 확정. • 권한 없음: `.archiveBasic`/`.none`.
    ///   v2.2 리뷰 반영 (2026-09-27): • 체험은 자동갱신이 켜졌다고 확인됐을 때만 `.trialAutoRenewing`(워치 유예 대상).
    ///   • 권한 없음은 `noneConfirmed`(StoreKit 서버 확정·환불 관측)를 싣는다 — 확정되지 않은 '권한 없음'은 워치 유예를
    ///     끊지 못한다. Pro 판정에는 싣지 않는다(항상 false).
    nonisolated static func entitlementWire(promoActive: Bool, isPro: Bool, activePlan: ActivePlan, isTrial: Bool,
                                            trialWillAutoRenew: Bool,
                                            subscriptionExpiry: Date?, dayPassExpiry: Date?, anchorExpiry: Date?,
                                            noneConfirmed: Bool,
                                            verifiedAt: Date) -> EntitlementWire {
        guard isPro else {
            return EntitlementWire(tier: .archiveBasic, basis: .none, expiresAt: nil,
                                   verifiedAt: verifiedAt, graceAssumed: false, noneConfirmed: noneConfirmed)
        }
        switch activePlan {
        case .annual, .monthly:
            let live = subscriptionExpiry != nil
            let basis: EntitlementBasis = isTrial ? (trialWillAutoRenew ? .trialAutoRenewing : .trial) : .autoRenewable
            return EntitlementWire(tier: .pro, basis: basis,
                                   expiresAt: subscriptionExpiry ?? anchorExpiry,
                                   verifiedAt: verifiedAt, graceAssumed: !live)
        case .dayPass:
            return EntitlementWire(tier: .pro, basis: .dayPass, expiresAt: dayPassExpiry,
                                   verifiedAt: verifiedAt, graceAssumed: false)
        case .none:
            // 플랜 없이 Pro인 것은 프로모뿐이다. 프로모 밖에서 여기 오면(도달 불가 예상) 근거를 모른다고 적고
            //   폰의 추정으로 표시한다 — 워치는 판정 시각만큼만 믿는다.
            return EntitlementWire(tier: .pro, basis: promoActive ? .promo : .legacyUnknown, expiresAt: nil,
                                   verifiedAt: verifiedAt, graceAssumed: !promoActive)
        }
    }

    /// 우선순위: 유효한 자동갱신 구독 > 유효한 1일권.
    func checkEntitlementStatus() async {
        entitlementCheckRequestedGeneration &+= 1
        let requestedGeneration = entitlementCheckRequestedGeneration

        // 이 호출이 요청한 세대까지 실제 StoreKit scan이 끝날 때까지 기다린다. 단순히 기존
        // in-flight를 join하고 반환하면, scan 도중 들어온 환불/1일권 만료 요청이 유실될 수 있다.
        while entitlementCheckCompletedGeneration < requestedGeneration {
            if entitlementCheckTask == nil {
                entitlementCheckWorkerID &+= 1
                let workerID = entitlementCheckWorkerID
                entitlementCheckTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.drainEntitlementStatusChecks()
                }
                dlog("🔄 [checkEntitlement] worker started id=\(workerID)")
            }

            guard let inFlight = entitlementCheckTask else { continue }
            let joinedWorkerID = entitlementCheckWorkerID
            await inFlight.value

            // 완료된 handle은 어느 waiter가 먼저 재개하든 한 번만 치운다. 그 직후 더 최신 요청이
            // 남아 있으면 while이 새 worker를 시작한다.
            if entitlementCheckWorkerID == joinedWorkerID {
                entitlementCheckTask = nil
            }
        }
    }

    private func drainEntitlementStatusChecks() async {
        while !Task.isCancelled {
            let generation = entitlementCheckRequestedGeneration
            await performEntitlementStatusCheck()
            entitlementCheckCompletedGeneration = max(entitlementCheckCompletedGeneration, generation)
            if entitlementCheckRequestedGeneration == generation { return }
            dlog("🔁 [checkEntitlement] newer request arrived during scan — rerunning")
        }
    }

    /// 실제 StoreKit scan/commit. 반드시 checkEntitlementStatus()의 single-flight를 통해 호출한다.
    private func performEntitlementStatusCheck() async {
        // v2.2 (§14): 어느 경로로 끝나든(조기 반환 포함) 이번 scan의 판정 시각을 남긴다 — 워치 권한의 verifiedAt.
        defer { lastEntitlementResolvedAt = Date() }
        dlog("🔎 [checkEntitlement] iterating Transaction.currentEntitlements...")

        // v1.2: 직전 예약된 1일권 만료 재검증 타이머 해제 — 아래에서 day-pass 활성 시에만 재예약.
        dayPassExpiryTimer?.invalidate()
        dayPassExpiryTimer = nil

        var bestRecurring: Transaction? = nil        // 가장 늦게 만료되는 유효 자동갱신
        var bestRecurringExp: Date = .distantPast
        var bestRecurringIsTrial = false
        var dayPassExp: Date? = nil                  // 유효한 1일권의 앱 계산 만료(없으면 nil)

        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            switch t.productType {
            case .autoRenewable:
                let exp = t.expirationDate ?? .distantFuture
                dlog("🔎 [checkEntitlement] auto-renew — \(t.productID), expires=\(exp)")
                // v1.2 (2026-06 실사용 점검): Billing Grace Period — currentEntitlements는 갱신 결제 실패 후
                //   유예기간(inGracePeriod) 중인 구독도 계속 내보내며, 이때 expirationDate는 과거다.
                //   기존 `exp > Date()` 단독 필터는 Apple이 유지해 준 권한을 즉시 .expired로 강등시켰다
                //   (트립 중 카드 만료 → 하드 페이월 잠금). 만료일이 과거인 트랜잭션은 구독그룹 상태가
                //   .inGracePeriod일 때만 유지 — Apple이 보증·관리하는 기간(최대 28일)에 한정되므로
                //   무한 무료 접근 위험 없음. (유예 종료/갱신 성공 시 Apple이 상태를 바꿔 자동 해소)
                var grantsAccess = exp > Date()
                if !grantsAccess {
                    grantsAccess = await Self.isInBillingGracePeriod(t)
                    if grantsAccess { dlog("⏳ [checkEntitlement] billing grace period — 권한 유지: \(t.productID)") }
                }
                if grantsAccess, exp > bestRecurringExp {
                    bestRecurring = t
                    bestRecurringExp = exp
                    bestRecurringIsTrial = (t.offer?.type == .introductory)
                }
            case .nonRenewable where t.productID == SubscriptionProduct.daily.rawValue:
                // 비갱신 1일권: Apple expirationDate 없음 → 구매시각 + 24h
                let hardExpiry = t.purchaseDate.addingTimeInterval(Self.dayPassDuration)
                dlog("🔎 [checkEntitlement] day-pass — purchased=\(t.purchaseDate), hardExpiry=\(hardExpiry)")
                if hardExpiry > Date(), hardExpiry > (dayPassExp ?? .distantPast) {
                    dayPassExp = hardExpiry
                }
            default:
                break
            }
        }

        // v2.2 리뷰 반영 (2026-09-27, §14): 이번 scan에서 StoreKit 서버가 권한 종료를 양성 확정했는가(워치 noneConfirmed).
        var storeKitConfirmedNone = false
        // v2.2 리뷰 반영: 체험이면 자동갱신 여부(워치 오프라인 유예 근거) — 확인하지 못하면 false(유예 없음).
        var bestRecurringTrialRenews = false
        if let t = bestRecurring, bestRecurringIsTrial {
            bestRecurringTrialRenews = await Self.willAutoRenew(t) ?? false
        }

        // 1) 유효한 자동갱신 구독 우선
        if let t = bestRecurring {
            lastEntitlementWasRevoked = false  // 유효 권한 확인 — 환불 표시 해제(재구독 케이스)
            lastNoEntitlementConfirmed = false
            trialWillAutoRenew = bestRecurringIsTrial && bestRecurringTrialRenews
            activeSubscription = t
            dayPassExpiry = nil
            activePlan = (t.productID == SubscriptionProduct.monthly.rawValue) ? .monthly : .annual
            // v1.2.1 (오프라인 유예): "유료" 기간만 anchor 영속 — 체험은 유예 대상 아님(체험 연장 악용 방지).
            if bestRecurringIsTrial {
                UserDefaults.standard.removeObject(forKey: Self.graceExpiryKey)
                UserDefaults.standard.removeObject(forKey: Self.gracePlanKey)
            } else {
                UserDefaults.standard.set(bestRecurringExp, forKey: Self.graceExpiryKey)
                UserDefaults.standard.set(activePlan.rawValue, forKey: Self.gracePlanKey)
            }
            if bestRecurringIsTrial {
                let daysLeft = calculateDaysRemaining(until: t.expirationDate)
                setStatus(.inTrial(daysRemaining: daysLeft))
                dlog("🎁 체험 중 — \(daysLeft)일 남음, plan=\(activePlan), status=\(status)")
            } else {
                setStatus(.active)
                dlog("✅ Pro 구독 활성 (\(activePlan), 만료: \(t.expirationDate?.formatted() ?? "N/A"))")
            }
            return
        }

        // 2) 유효한 1일권
        if let exp = dayPassExp {
            lastEntitlementWasRevoked = false  // 유효 권한 확인 — 환불 표시 해제
            lastNoEntitlementConfirmed = false
            trialWillAutoRenew = false
            activeSubscription = nil
            dayPassExpiry = exp
            activePlan = .dayPass
            setStatus(.active)
            dlog("✅ 1일권 활성 — 만료: \(exp.formatted())")
            // v1.2: 만료 시각에 1회 재검증 예약 → 앱을 계속 켜둬도 만료 즉시 .expired로 전환(접근 차단).
            scheduleDayPassExpiryCheck(at: exp)

            // v1.1.5 (2026-07): 남아 있는 연/월 오프라인-유예 anchor 정리. 정리하지 않으면 1일권이 24h 뒤
            //   만료될 때 offlineGracePlan이 stale anchor(만료 후 7일 이내)를 보고 연간 유예를 되살려,
            //   1일권만 산 사용자에게 며칠 더 접근이 부여됐다(부여 방향이라 안전 위험은 없으나 자격 누수).
            //   ⚠️ 단, 이 파일의 불변식("anchor 삭제는 StoreKit 양성 확정 시에만 — 불확실하면 결제 사용자 편",
            //   L533/L563 참조)을 지켜 **게이트**한다. 여기 도달했다는 건 '자동갱신 없음'이 아니라
            //   '유효한 자동갱신을 확인하지 못함'일 수 있다(오프라인/StoreKit 장애 시 currentEntitlements 공백).
            //   무게이트로 지우면 갱신 경계에 1일권을 동시 보유한 결제자의 정상 anchor까지 지워져 이후
            //   오프라인에서 하드 강등(페이월 + 워치 새 다이빙 차단)될 수 있다 — 유예 누수보다 훨씬 해로운 방향.
            //   anchor가 있을 때만 조회해 불필요한 StoreKit 왕복을 피한다.
            if UserDefaults.standard.object(forKey: Self.graceExpiryKey) != nil {
                let paidGroupID = annualProduct?.subscription?.subscriptionGroupID
                    ?? monthlyProduct?.subscription?.subscriptionGroupID
                if await Self.storeKitConfirmsNoEntitlement(groupID: paidGroupID) {
                    UserDefaults.standard.removeObject(forKey: Self.graceExpiryKey)
                    UserDefaults.standard.removeObject(forKey: Self.gracePlanKey)
                    dlog("🧹 1일권 활성 + StoreKit이 연/월 권한 종료 확정 — stale 유예 anchor 정리")
                } else {
                    dlog("🕓 1일권 활성이나 StoreKit 미확정 — 연/월 유예 anchor 보존(결제 사용자 편)")
                }
            }
            return
        }

        // v4.0.7: 직전 purchase()가 status를 .inTrial/.active로 설정했는데 currentEntitlements가
        //         아직 비어있으면 → 그대로 유지 (덮어쓰지 않음)
        if status.hasAccess {
            // v1.2: 직전 purchase()가 막 .active/.inTrial을 세팅했는데 currentEntitlements가 아직
            //   비어있는 "직후 구매 race"만 유지하고, 만료/환불된 권한은 강등한다.
            //   - 유효한 자동갱신/1일권은 위(250/267)에서 이미 return됐으므로, 여기 도달한 plan은
            //     currentEntitlements에서 사라진 것(만료/환불/취소).
            //   - audit4: 만료된 1일권이 영구 .active 유지되던 버그.
            //   - H8: 만료/환불된 자동갱신(연/월)도 프로세스 수명 동안 .active 유지되던 버그.
            //   판정: 저장된 권한의 만료시각이 미래이면서 **최근 구매 윈도우 내**일 때만 keep(=직후 구매 race).
            //   (환불/취소는 handleVerified가 revocationDate 감지 시 캐시를 먼저 비워 강등 — 만료일이 미래여도.
            //    그 업데이트를 놓치거나 지연돼도 최근 구매 윈도우가 지나면 더는 신뢰하지 않아 무한 접근을 막음.)
            let keepStale = Self.shouldKeepStaleAccess(
                plan: activePlan,
                dayPassExpiry: dayPassExpiry,
                subscriptionExpiry: activeSubscription?.expirationDate,
                lastPurchaseAt: lastSuccessfulPurchaseAt,
                now: Date()
            )
            if keepStale {
                // 1일권이면 만료 타이머 재예약 — 시작부에서 invalidate됐는데 조기반환으로 누락되던 것 방지.
                if activePlan == .dayPass, let exp = dayPassExpiry, exp > Date() {
                    scheduleDayPassExpiryCheck(at: exp)
                }
                dlog("🔎 [checkEntitlement] status set by recent purchase, keeping: \(status)")
                return
            }
            // 만료/환불된 권한 — 즉시 .expired로 강등해 아래 race 재확인(298)이 .active로 오인하지 않게 한다.
            // 최종 status는 302에서 hadSubscription 기준으로 확정된다.
            dlog("⚠️ [checkEntitlement] stale \(activePlan) access expired — demoting from \(status)")
            // v2.2 리뷰 반영: 이 강등이 곧바로 워치 push(onChange)를 낳는다 — 환불(handleVerified)로 온 강등이면 그 push가
            //   확정된 '권한 없음'을 싣게 한다. 아래 최종 분기는 status가 이미 .expired라 다시 push를 낳지 않을 수 있다.
            lastNoEntitlementConfirmed = lastEntitlementWasRevoked
            setStatus(.expired)
        }

        // v1.2.1 (2026-06 오프라인 유예): 직전 검증에서 유효했던 "유료" 연/월 구독이 캐시상 만료만 지난 경우
        //   만료 후 7일까지 접근 유지 — 리브어보드/원격지에서 갱신 트랜잭션을 못 받아왔다는 이유로
        //   Paywall 강제 + 워치 isPro=false 전파(새 다이빙 차단)가 일어나는 것을 방지.
        //   환불은 anchor 삭제(handleVerified)·만료가 미래인 권한 소실은 유예 제외로 차단된다(offlineGracePlan).
        //   v1.2 (2026-06 점검9): 유예는 "오프라인이라 갱신 트랜잭션을 못 받아온" 상황 전용 — 네트워크
        //   reachable이면 미적용(아래 게이트). 온라인의 정상 만료 사용자가 7일 Pro를 유지하던 누수 차단.
        if let gracePlan = Self.offlineGracePlan(
            lastPaidExpiry: UserDefaults.standard.object(forKey: Self.graceExpiryKey) as? Date,
            lastPaidPlanRaw: UserDefaults.standard.string(forKey: Self.gracePlanKey),
            now: Date()
        ) {
            // v1.2 (2026-06 storekit-grace): 유예 미적용/anchor 삭제는 "일반 도달성"이 아니라
            //   StoreKit 서버가 권한 종료를 **확정**할 때만. captive.apple.com 도달 ≠ App Store/StoreKit 가용 —
            //   StoreKit 장애 중 currentEntitlements가 일시적으로 비면 결제 사용자가 잘못 하드 만료되고 anchor까지
            //   삭제돼 유예 윈도우를 영구 상실하던 P0. 보수적 정책: StoreKit이 종료를 양성 확정(아래 storeKitConfirmsNoEntitlement)
            //   할 때만 만료 처리, 확정 못 하면(장애/오프라인/유예·재시도 상태) 기존 7일 유예 유지 — 불확실하면 결제 사용자 편.
            //   (네트워크 도달성 프로브 isNetworkReachable는 더 이상 이 게이트에 쓰지 않음.)
            // v1.2 (2026-06 점검9): v4.0.8 패턴 재확인 — 프로브 await 중 purchase()/동시 재검증이 권한을
            //   막 세팅한 race면 그 상태를 그대로 유지하고 종료. 이 재확인이 없으면 reachable fall-through가
            //   아래 '유효한 권한 없음' 블록에서 isPro/activePlan/activeSubscription을 덮어써
            //   status=.active·isPro=false 불일치(워치로 새 다이빙 차단 오전파)가 생길 수 있다 —
            //   말미의 기존 hasAccess 재확인은 status만 보존하고 사이드채널 클로버는 못 막는다.
            //   유예 분기 진입 시점엔 status가 hasAccess일 수 없으므로(직전 stale 강등) race에서만 발화.
            if status.hasAccess {
                dlog("🔎 [checkEntitlement] purchase set status during net probe — keeping: \(status)")
                return
            }
            // v1.2 (2026-06 storekit-grace): StoreKit 서버가 권한 종료를 양성 확정했을 때만 만료/anchor 삭제.
            //   구독그룹 ID는 로드된 유료 상품(연/월 동일 그룹)에서 해석 — 상품 미로드 시 nil → 확정 불가로 유예 유지.
            let paidGroupID = annualProduct?.subscription?.subscriptionGroupID
                ?? monthlyProduct?.subscription?.subscriptionGroupID
            let storeKitConfirmsExpired = await Self.storeKitConfirmsNoEntitlement(groupID: paidGroupID)
            if storeKitConfirmsExpired {
                storeKitConfirmedNone = true
                UserDefaults.standard.removeObject(forKey: Self.graceExpiryKey)
                UserDefaults.standard.removeObject(forKey: Self.gracePlanKey)
                dlog("🕓 [checkEntitlement] StoreKit이 권한 종료 확정 — 오프라인 유예 미적용(anchor 제거)")
            } else {
                // StoreKit 미확정(장애/오프라인/그룹 미해석/유예·재시도 상태) — 보수적으로 7일 유예 유지.
                activeSubscription = nil
                dayPassExpiry = nil
                activePlan = gracePlan
                lastNoEntitlementConfirmed = false
                trialWillAutoRenew = false
                setStatus(.active)
                dlog("🕓 [checkEntitlement] offline grace — \(gracePlan), StoreKit 미확정 → 만료 후 7일 이내 접근 유지")
                return
            }
        }

        // v1.1.5 (2026-07): 과거-만료 유예와 대칭인 '미래-만료' 방어. currentEntitlements가 비었지만
        //   직전 확정한 유료 만료시각이 아직 미래라면 StoreKit 일시 장애로 보고, StoreKit이 종료를
        //   양성 확정하지 않는 한 결제 사용자 접근을 유지한다. 이 방어가 없으면 StoreKit 서버 일시 장애 +
        //   Transaction.all까지 비는 드문 순간에 결제 사용자가 .notSubscribed(전면 페이월 + 워치 새 다이빙
        //   차단)로 하드 강등됐다. (환불/취소는 handleVerified가 anchor를 지우므로 여기 도달 안 함.)
        if let futurePlan = Self.futureExpiryGracePlan(
            lastPaidExpiry: UserDefaults.standard.object(forKey: Self.graceExpiryKey) as? Date,
            lastPaidPlanRaw: UserDefaults.standard.string(forKey: Self.gracePlanKey),
            now: Date()
        ) {
            if status.hasAccess { return }   // await 중 purchase()가 막 세팅한 race 보존
            let paidGroupID = annualProduct?.subscription?.subscriptionGroupID
                ?? monthlyProduct?.subscription?.subscriptionGroupID
            let storeKitConfirmsExpired = await Self.storeKitConfirmsNoEntitlement(groupID: paidGroupID)
            if storeKitConfirmsExpired {
                // StoreKit이 종료 확정(환불/조기취소 반영 등) — anchor 제거하고 정상 강등 진행.
                storeKitConfirmedNone = true
                UserDefaults.standard.removeObject(forKey: Self.graceExpiryKey)
                UserDefaults.standard.removeObject(forKey: Self.gracePlanKey)
                dlog("🕓 [checkEntitlement] 미래-만료 anchor지만 StoreKit이 종료 확정 — 강등 진행")
            } else {
                activeSubscription = nil
                dayPassExpiry = nil
                activePlan = futurePlan
                lastNoEntitlementConfirmed = false
                trialWillAutoRenew = false
                setStatus(.active)
                dlog("🕓 [checkEntitlement] 미래-만료 유예 — \(futurePlan), currentEntitlements 일시 공백(StoreKit 미확정) → 접근 유지")
                return
            }
        }

        // 유효한 권한 없음 — 만료됐거나 구매한 적 없음.
        // v2.2 리뷰 반영 (2026-09-27, §14): 이 '권한 없음'이 확정인지 워치에 알린다. 위 유예 분기가 이미 확정했거나 환불을
        //   관측했으면 그대로, 아니면(앵커 없음 — 폰 유예가 끝난 뒤·체험 만료·구매 이력 없음) 여기서 한 번 StoreKit에 묻는다.
        //   상태·앵커는 바꾸지 않는다 — 워치로 보내는 판정의 근거 표시일 뿐이다. 프로모 중엔 워치에 Pro가 가므로 묻지 않는다.
        //   (아래 hasAnyPastSubscription 뒤의 race 재확인이 이 await도 덮는다.)
        if !storeKitConfirmedNone && !lastEntitlementWasRevoked && !PromoConfig.isFreeActive {
            let paidGroupID = annualProduct?.subscription?.subscriptionGroupID
                ?? monthlyProduct?.subscription?.subscriptionGroupID
            storeKitConfirmedNone = await Self.storeKitConfirmsNoEntitlement(groupID: paidGroupID)
        }
        // `hasAnyPastSubscription()` await 전에 사이드채널을 비우면 그 사이 완료된 purchase가
        // status=.active를 세운 뒤에도 plan/expiry만 nil로 남는다. 최종 재확인 뒤 원자적으로 비운다.
        let hadSubscription = await hasAnyPastSubscription()
        // v4.0.8 (audit fix): await 일시정지 중 purchase()가 status를 막 설정한 race 재확인
        if status.hasAccess {
            dlog("🔎 [checkEntitlement] purchase set status during await — keeping: \(status)")
            return
        }
        activeSubscription = nil
        dayPassExpiry = nil
        activePlan = .none
        // status 변경(onChange → 워치 push)보다 먼저 — push가 이번 판정의 확정 여부를 싣게.
        lastNoEntitlementConfirmed = storeKitConfirmedNone || lastEntitlementWasRevoked
        trialWillAutoRenew = false
        setStatus(hadSubscription ? .expired : .notSubscribed)

        if hadSubscription {
            dlog("⚠️ 구독/1일권 만료, status=\(status)")
        } else {
            dlog("ℹ️ 구독 이력 없음, status=\(status)")
        }
    }

    /// v1.2 (2026-06 실사용 점검): 해당 트랜잭션의 구독그룹이 Billing Grace Period(결제 재시도 유예) 중인지.
    /// currentEntitlements가 만료일이 과거인 자동갱신 트랜잭션을 내보내는 것은 Apple이 유예기간 중
    /// 권한 유지를 보증하는 경우뿐이지만, 구독그룹 상태(.inGracePeriod)로 한 번 더 확인해 보수적으로 판정한다.
    /// 주의: ASC에서 Billing Grace Period 옵션을 켜야 실제 발생 — 출시 전 수동 체크리스트 항목.
    private static func isInBillingGracePeriod(_ t: Transaction) async -> Bool {
        guard let groupID = t.subscriptionGroupID else { return false }
        guard let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return false }
        return statuses.contains { $0.state == .inGracePeriod }
    }

    /// v1.2 (2026-06 storekit-grace): StoreKit 서버가 해당 구독그룹의 권한 종료를 **양성 확정**하는지.
    /// 오프라인 유예 게이트 전용 — captive.apple.com 도달성(isNetworkReachable)이 App Store/StoreKit 가용을
    /// 보장하지 못해, StoreKit 장애 중 currentEntitlements가 일시적으로 비면 결제 사용자가 잘못 하드 만료되던 P0의 수정.
    /// 보수적 계약: "종료 확정"은 다음을 **모두** 충족할 때만 true →
    ///   1) groupID가 nil이 아니고(상품 로드됨), 2) Product.SubscriptionInfo.status(for:)가 throw 없이 반환됐으며
    ///   (= StoreKit 서버 응답 가용), 3) 그 그룹의 어떤 status도 접근 부여 상태(.subscribed/.inGracePeriod/
    ///   .inBillingRetryPeriod)가 아닐 것. 위 조건을 하나라도 못 갖추면(그룹 미해석·throw·nil·접근 상태 잔존)
    ///   false를 돌려 호출부가 7일 유예를 유지하게 한다 — 불확실하면 결제 사용자 편(false-expire 방지).
    /// 주의: 환불/취소 즉시 강등은 handleVerified(revocationDate)가 별도로 처리 — 본 함수는 reachability 게이트만 대체.
    private static func storeKitConfirmsNoEntitlement(groupID: String?) async -> Bool {
        guard let groupID else { return false }                       // 상품 미로드 → 확정 불가(유예 유지)
        guard let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else {
            return false                                              // throw/nil = StoreKit 장애·오프라인 → 확정 불가
        }
        // 접근을 부여하는 갱신 상태가 하나라도 있으면 종료가 아니다(아직 유효/유예/재시도 중).
        let grantsAccess = statuses.contains {
            $0.state == .subscribed || $0.state == .inGracePeriod || $0.state == .inBillingRetryPeriod
        }
        return !grantsAccess                                          // 응답 가용 + 접근 상태 전무 → 종료 양성 확정
    }

    /// v2.2 리뷰 반영 (2026-09-27, §14): 이 트랜잭션 구독그룹의 서명 확인된 갱신 정보 중 하나라도 자동갱신이 켜져 있으면
    ///   true, 확인된 정보가 모두 꺼져 있으면 false, 상태를 받지 못했거나 서명 확인된 정보가 없으면 nil(확인하지 못함).
    ///   워치로 보내는 체험 근거(`.trialAutoRenewing`) 전용 — 폰의 접근 판정에는 쓰지 않는다.
    private static func willAutoRenew(_ t: Transaction) async -> Bool? {
        guard let groupID = t.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return nil }
        var sawVerified = false
        for status in statuses {
            guard case .verified(let info) = status.renewalInfo else { continue }
            sawVerified = true
            if info.willAutoRenew { return true }
        }
        return sawVerified ? false : nil
    }

    /// 과거 구독/1일권 이력 존재 여부 (만료 상태 판별용)
    private func hasAnyPastSubscription() async -> Bool {
        for await result in Transaction.all {
            if case .verified(let transaction) = result {
                // 자동갱신 구독 또는 1일권(비갱신) 구매 이력
                if transaction.productType == .autoRenewable { return true }
                if transaction.productType == .nonRenewable,
                   transaction.productID == SubscriptionProduct.daily.rawValue { return true }
            }
        }
        return false
    }

    /// 만료 시점까지 남은 일수 계산
    private func calculateDaysRemaining(until expiration: Date?) -> Int {
        guard let expiration else { return 0 }
        let seconds = expiration.timeIntervalSinceNow
        return max(0, Int(ceil(seconds / 86400)))
    }

    // MARK: - 상품 로드

    /// App Store Connect에서 상품 정보 로드
    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let productIDs = Set(SubscriptionProduct.allCases.map(\.rawValue))
            let products = try await Product.products(for: productIDs)
            // 가격순(스토어프론트마다 통화·자릿수 달라 불안정) 대신 기간순 고정 정렬: 연 → 월 → 1일
            availableProducts = products.sorted {
                let a = SubscriptionProduct(rawValue: $0.id)?.sortOrder ?? 99
                let b = SubscriptionProduct(rawValue: $1.id)?.sortOrder ?? 99
                return a < b
            }
            dlog("💰 구독 상품 \(availableProducts.count)개 로드됨")
            // v4.0.7 진단: 시뮬레이터에서 .storekit 로드 여부 검증
            // .storekit 로드 시 → introOffer 정보 정확히 포함 (paymentMode=free, period=P1W)
            // sandbox 폴백 시 → introOffer가 nil이거나 다를 수 있음
            for product in availableProducts {
                if let intro = product.subscription?.introductoryOffer {
                    dlog("📦 [product] \(product.id): intro=\(intro.paymentMode), period=\(intro.period.value)\(intro.period.unit)")
                } else {
                    dlog("📦 [product] \(product.id): no intro offer (storekit may not be loaded)")
                }
            }

            if availableProducts.isEmpty {
                lastError = "paywall.products_unavailable".localized
            }
        } catch {
            dlog("❌ 상품 로드 실패: \(error.localizedDescription)")
            lastError = error.localizedDescription
        }
    }

    // MARK: - 구매

    /// 연간 구독 구매 (자동으로 7일 체험 적용 — Apple이 처리)
    ///
    /// - Returns: 구매 성공 시 true, 취소/실패 시 false
    @discardableResult
    func purchaseYearly() async -> Bool {
        await purchase(tier: .yearly)
    }

    /// v1.1.x: 선택한 티어(연/월/1일권) 구매
    /// - Returns: 구매 성공 시 true, 취소/실패 시 false
    @discardableResult
    func purchase(tier: SubscriptionProduct) async -> Bool {
        guard let product = product(for: tier) else {
            lastError = "paywall.products_unavailable".localized
            return false
        }
        do {
            let transaction = try await purchase(product)
            return transaction != nil
        } catch {
            lastError = error.localizedDescription
            dlog("❌ 구매 실패: \(error.localizedDescription)")
            return false
        }
    }

    /// 상품 구매 실행
    func purchase(_ product: Product) async throws -> Transaction? {
        isLoading = true
        // 직전 구매/복원 에러 초기화 (restorePurchases와 동일) — 사용자 취소 시
        // 이전 에러가 남아 "구매 실패" 알림이 잘못 뜨던 문제 방지.
        lastError = nil
        // v1.1.5 (2026-07): pending도 동일하게 초기화 — 초기화 누락 시, 직전 Ask to Buy 대기값이 남아
        //   이후 취소/실제 에러에서도 '승인 대기' 얼럿이 잘못 뜨고 실제 에러 얼럿을 가리는 회귀가 있었다.
        pendingApprovalMessage = nil
        defer { isLoading = false }

        dlog("🛒 [purchase] product=\(product.id), price=\(product.displayPrice)")
        // v1.2 (2026-06): iOS 18+에서 베어 purchase()는 deprecated — 표시 씬 미지정 시 시스템이
        //   결제 시트의 표시 컨텍스트를 추정하는데, 체험 오퍼(연간)처럼 콘텐츠가 큰 시트가
        //   비정상 크기(상단 거대 공백·풀스크린)로 렌더되던 원인. 활성 윈도우 씬을 명시 지정해
        //   시트가 올바른 detent로 표시되게 한다. (월간/1일권은 시트가 작아 증상이 안 보였을 뿐)
        let result: Product.PurchaseResult
        #if os(iOS)
        if #available(iOS 18.2, *),
           let scene = UIApplication.shared.connectedScenes
               .first(where: { $0.activationState == .foregroundActive && $0 is UIWindowScene }) {
            result = try await product.purchase(confirmIn: scene)
        } else {
            result = try await product.purchase()
        }
        #else
        result = try await product.purchase()
        #endif

        switch result {
        case .success(let verification):
            dlog("✅ [purchase] StoreKit success — verifying...")
            if case .verified(let transaction) = verification {
                dlog("✅ [purchase] verified — productID=\(transaction.productID), expirationDate=\(transaction.expirationDate?.description ?? "nil")")

                // v4.0.7 (May 8): 사용자 보고 "구매 후 화면 안 넘어감"
                // 이전: handleVerified → checkEntitlementStatus → currentEntitlements iteration
                //       시뮬레이터에서 currentEntitlements가 transaction을 즉시 반영 못해
                //       status가 .notSubscribed로 머무는 케이스 발생
                // 수정: 검증된 transaction에서 직접 status 설정 (iteration 불필요)
                // v1.1.4: isPro는 setStatus(chokepoint)가 소유 — 여기서 직접 세팅 제거(프로모 일원화).
                self.lastSuccessfulPurchaseAt = Date()   // keepStale race 윈도우 기준점
                if transaction.productID == SubscriptionProduct.daily.rawValue {
                    // v1.1.x: 1일권(비갱신) — 체험 분기 우회, 앱이 만료 계산
                    self.activeSubscription = nil
                    self.dayPassExpiry = transaction.purchaseDate.addingTimeInterval(Self.dayPassDuration)
                    self.activePlan = .dayPass
                    self.setStatus(.active)
                    // 만료 타이머 즉시 예약 — checkEntitlementStatus가 entitlement 반영 전 조기반환 시 누락되던 것 방지.
                    if let exp = self.dayPassExpiry { self.scheduleDayPassExpiryCheck(at: exp) }
                    dlog("✅ [purchase] Day pass activated — expires \(self.dayPassExpiry?.formatted() ?? "?")")
                } else if transaction.offer?.type == .introductory {
                    self.activeSubscription = transaction
                    self.dayPassExpiry = nil
                    self.activePlan = (transaction.productID == SubscriptionProduct.monthly.rawValue) ? .monthly : .annual
                    let daysLeft = self.calculateDaysRemaining(until: transaction.expirationDate)
                    self.setStatus(.inTrial(daysRemaining: daysLeft))
                    dlog("🎁 [purchase] Trial activated — \(daysLeft) days left, status=\(self.status)")
                } else {
                    self.activeSubscription = transaction
                    self.dayPassExpiry = nil
                    self.activePlan = (transaction.productID == SubscriptionProduct.monthly.rawValue) ? .monthly : .annual
                    self.setStatus(.active)
                    dlog("✅ [purchase] Subscription activated (\(self.activePlan)), status=\(self.status)")
                }

                await transaction.finish()
                // 추가 검증: 트랜잭션 finish 후 entitlements 한번 더 확인 (백그라운드 동기화)
                await checkEntitlementStatus()
                return transaction
            }
            // unverified case 명시적 처리 (시뮬레이터 .storekit 미로드 시 발생 가능)
            if case .unverified(_, let error) = verification {
                dlog("❌ [purchase] unverified: \(error.localizedDescription)")
                // v2.1 (2026-09-22, 전체 점검): 종전 "Verification failed: <시스템 설명>"은 하드코딩 영어
                //   접두어라, 지역화된 '구매 실패' 얼럿(PaywallView) 안에 영어 기술 문구가 섞여 나왔다.
                //   기술 설명은 로그에만 남기고, 사용자에게는 할 수 있는 일(구매 복원·재시도)을 지역화해 안내한다.
                lastError = "paywall.verification_failed".localized
            }
            return nil

        case .pending:
            // 보류 중 (부모 승인 필요 등) — Apple이 알림 후 처리. v1.1.5: 실패가 아니므로 lastError 대신
            //   pendingApprovalMessage로 — PaywallView가 '구매 실패/재시도'가 아닌 승인 대기 안내로 표시.
            //   승인 완료 시 Transaction.updates 리스너가 자동 반영한다.
            dlog("⏳ [purchase] pending (Ask to Buy / 지불 대기)")
            pendingApprovalMessage = "paywall.purchase_pending".localized
            return nil

        case .userCancelled:
            dlog("ℹ️ [purchase] user cancelled")
            return nil

        @unknown default:
            dlog("⚠️ [purchase] unknown result")
            return nil
        }
    }

    // MARK: - 구매 복원

    /// 이전 구매 복원 (기기 변경/재설치 후 복구)
    func restorePurchases() async {
        isLoading = true
        defer { isLoading = false }

        lastError = nil
        pendingApprovalMessage = nil   // v1.1.5: 복원 시에도 직전 Ask to Buy 대기값 초기화(교차 플로우 stale 방지)

        // v1.1.7 (2차 감사): AppStore.sync()가 던져도 로컬 엔타이틀먼트 재확인은 반드시 수행한다.
        //   sync는 App Store 암호 프롬프트 취소·일시적 네트워크 오류로도 throw하는데, 기존엔 catch에서
        //   곧바로 실패 처리해 currentEntitlements를 다시 읽지 않았다 → 이미 유효한 구독자가 '복원 실패'로
        //   막히는 경로(다이브 트립 중 네트워크 불안정에서 특히 치명적).
        var syncError: Error?
        do {
            try await AppStore.sync()
        } catch {
            dlog("⚠️ AppStore.sync 실패 — 로컬 엔타이틀먼트로 재확인 계속: \(error.localizedDescription)")
            syncError = error
        }

        await checkEntitlementStatus()

        // v1.1.4 (2026-06): 무료 프로모 중엔 isPro가 강제 true라 미구매자도 '복원 성공'으로 보였다.
        //   프로모 중엔 '진짜' 엔타이틀먼트(hasRealEntitlement)로 판정 → 없으면 정상적으로 실패 안내.
        let restored = PromoConfig.isFreeActive ? hasRealEntitlement : isPro
        if restored {
            // sync가 실패했더라도 로컬 엔타이틀먼트로 접근이 회복됐으면 성공(사용자 관점의 결과가 기준).
            dlog(syncError == nil ? "✅ 구독 복원 성공" : "✅ 구독 복원 성공 (sync 실패했으나 로컬 엔타이틀먼트 유효)")
        } else if let syncError {
            dlog("❌ 구매 복원 실패: \(syncError.localizedDescription)")
            lastError = syncError.localizedDescription
        } else {
            dlog("ℹ️ 복원할 구독 없음")
            lastError = "paywall.restore_failed_generic".localized
        }
    }

    // MARK: - 트랜잭션 처리

    private func handleVerified(_ transaction: Transaction) async {
        // 환불/취소(revocation): currentEntitlements에서 빠지지만 만료일(expirationDate)은 원래 기간 끝으로
        //   미래에 남는다 → checkEntitlementStatus의 keepStale(.annual/.monthly, exp>now)이 .active를 유지해
        //   실행 중 세션 동안 Pro 접근이 안 끊긴다. 재검증 전에 캐시된 사이드채널을 비워 강등되게 한다.
        if transaction.revocationDate != nil {
            // v1.2 (2026-06 실사용 잔여): 환불/취소를 일반 '만료'와 구분해 UI가 원인을 설명할 수 있게 플래그.
            //   ("결제했는데 왜 잠겼지?" vs "환불받아서 종료됐구나" 구분 — 메시징 전용, 로직 영향 없음)
            lastEntitlementWasRevoked = true
            activeSubscription = nil
            dayPassExpiry = nil
            // v1.2.1 (오프라인 유예): 환불/취소는 유예 anchor도 삭제 — 환불 후 오프라인 유예로 접근이 유지되지 않게.
            UserDefaults.standard.removeObject(forKey: Self.graceExpiryKey)
            UserDefaults.standard.removeObject(forKey: Self.gracePlanKey)
        }
        await checkEntitlementStatus()
    }

    // MARK: - 무료 체험 가능 여부

    /// 이 사용자가 무료 체험(introductory offer)을 받을 수 있는지
    /// (이미 한 번 사용했으면 재사용 불가 — Apple이 자동 판별)
    var isEligibleForIntroOffer: Bool {
        get async {
            guard let product = yearlyProduct else { return false }
            return await product.subscription?.isEligibleForIntroOffer ?? false
        }
    }

    // MARK: - 구독 관리 화면 (앱 내에서 취소/관리)

    /// iOS Settings의 구독 관리 화면 열기
    @MainActor
    func openManageSubscriptions() async {
        guard let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else {
            return
        }
        do {
            try await AppStore.showManageSubscriptions(in: scene)
        } catch {
            dlog("❌ 구독 관리 화면 열기 실패: \(error.localizedDescription)")
        }
    }
}
#endif
