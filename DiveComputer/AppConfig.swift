//
//  AppConfig.swift
//  DiveComputer
//
//  v3.8 — 앱 전역 설정 상수
//  App Store 등록 관련 URL, 제품 ID 등 외부에 노출되는 값들을 중앙 관리.
//  출시 전 반드시 실제 값으로 교체할 것.
//

#if os(iOS)
import Foundation

enum AppConfig {

    // MARK: - App Info

    static let appName = "DiveCore"
    static let bundleID = "furyus.dev.DiveComputer1"
    static let supportEmail = "support@furyus.dev"

    // MARK: - Feature Gate (프리다이브)
    //
    // v1.2 (2026-06 정밀): 워치 FreediveThresholds.freediveEnabled의 iPhone 미러(같은 값 유지 필수).
    //   FreediveThresholds는 워치 전용 파일이라 iPhone에서 참조 불가 → 여기에 상수 복제.
    //   false: Settings에서 프리다이브 칩 숨김 + 스쿠버만 노출(검증 전 프리다이브 비노출).
    //   ⚠️ 워치 FreediveThresholds.freediveEnabled와 항상 동일 값으로 유지할 것.
    // v1.1.5 (2026-07-12, 사용자 결정): false — 1.1.5는 스쿠버 전용 출시(디자인/완성도 미흡 판단).
    // v1.1.7 (2026-09, 오너 결정): **true** — 오너 시안(FREEDIVING COMPUTER)에 맞춰 계기 화면 9장을
    //   구현하고 심박 추적·평균 수심·페이스 파생을 넣은 뒤 활성화. 워치 게이트와 동시 전환.
    //   ⚠️ 실수중 검증은 아직이다(FREEDIVE_FIELD_TEST.md §1–§7). 출시 전 반드시 수행할 것.
    static let freediveEnabled = true

    // MARK: - Safety Disclaimer Version
    //
    // v1.2 (2026-06 판정): 안전고지 '동의됨' 판정을 Bool → 버전 정수로 승격.
    //   고지 텍스트(SafetyDisclaimerView / disclaimer.* 로컬라이즈 키)가 실질적으로 바뀌면
    //   이 상수만 올린다 → 전원 재동의. 저장값(acceptedSafetyDisclaimerVersion)이
    //   이 값 미만이면 미동의로 간주. 현재 배포된 고지 문구가 버전 1의 기준선이다.
    //   ⚠️ 텍스트를 바꿀 때만 올릴 것(문구 동일하면 올리지 말 것 — 불필요한 재프롬프트 방지).
    // v1.1.7 (2026-09, 출시 감사): 1 → **2**. 프리다이빙을 활성화하면서 안전고지에 프리다이브 항목을
    //   추가했다(disclaimer.point5_*). 얕은수심 블랙아웃은 이 앱이 감지할 수 없고 프리다이브 모드는
    //   감압·NDL·가스 경보를 끄므로, 이미 동의한 사용자도 이 사실을 새로 읽어야 한다 —
    //   이 상수의 주석이 말하는 '텍스트가 실질적으로 바뀐' 바로 그 경우다.
    static let currentSafetyDisclaimerVersion = 2

    // MARK: - Subscription Product IDs
    //
    // ⚠️ App Store Connect에 등록된 제품 ID와 100% 일치해야 함
    //    변경 시 SubscriptionProduct enum도 함께 업데이트

    enum Products {
        /// DiveCore Pro 연간 자동갱신 구독 (구독그룹 DiveCore Pro Subscription)
        /// v3.8.1: pro.yearly ID가 Family Sharing 설정 후 삭제로 인해 Apple 영구 잠김
        ///         → pro.annual로 교체 (동일 의미, 다른 문자열)
        static let yearlyPro = "dev.furyus.divecomputer.pro.annual"

        /// v1.1.x: 월간 자동갱신 구독 — 연간과 동일 구독그룹(업그레이드/다운그레이드 가능)
        static let monthlyPro = "dev.furyus.divecomputer.pro.monthly"

        /// v1.1.x: 1일권 — 비갱신 구독(Non-Renewing). 자동갱신 최소 단위가 1주라 1일은 비갱신만 가능.
        ///         만료(구매시각+24h)는 앱이 직접 계산 (Apple expirationDate 없음).
        static let dailyPass = "dev.furyus.divecomputer.pro.pass1day"
    }

    // MARK: - Legal URLs
    //
    // ⚠️ App Store 심사 필수 — 반드시 접근 가능한 실제 URL이어야 함
    //    GitHub Pages, Notion 공개 페이지, 자체 도메인 모두 가능
    //    출시 전 실제 URL로 교체 필수

    enum URLs {
        /// 개인정보 처리방침 (Privacy Policy)
        /// Apple 심사 필수 — 구독 앱은 반드시 요구됨
        /// v5 r (2026-05-29): /divecore/ 접두어는 배포 사이트에 없음(404). 실제 파일 경로로 교정.
        static let privacyPolicy = URL(string: "https://furyus.dev/privacy.html")!

        /// 이용 약관 (Terms of Service)
        /// 구독 자동 갱신 조건, 환불 정책 등 포함 필수
        static let termsOfService = URL(string: "https://furyus.dev/terms.html")!

        /// 고객 지원
        static let support = URL(string: "mailto:support@furyus.dev")!

        /// App Store 리뷰 작성 페이지 (앱 평가하기)
        /// action=write-review 쿼리로 App Store 앱의 리뷰 작성 화면을 바로 연다.
        static let appStoreReview = URL(string: "https://apps.apple.com/app/id6758817797?action=write-review")!

        /// App Store 구독 관리 (iOS 시스템 URL)
        static let manageSubscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!

        /// 마케팅 홈페이지 (선택)
        static let marketingSite = URL(string: "https://divecore.pages.dev")!

        /// Sign in with Apple 토큰 폐기용 서버리스 백엔드 (Apple Guideline — 계정 삭제 시 /auth/revoke 필수).
        /// authorizationCode는 5분 단발성이라 "삭제 시점"엔 못 쓴다 → 로그인 시 서버가 refresh_token으로
        ///   교환·저장하고, 삭제 시 그 토큰을 폐기한다. 서버 사양: docs/AppleAuthBackend.md.
        /// v1.2 (2026-06 audit V4) 계약 강화: 서버는 client userId를 신뢰하지 않고 Apple id_token의
        ///   sub 클레임으로 사용자를 확정하며, 등록 응답으로 revocationSecret을 발급(앱이 Keychain 보관).
        ///   폐기는 secret 일치 시에만 수행(불일치 403) — userId 유출만으로는 제3자 폐기 불가.
        ///   - POST {base}/apple/register  { userId, authorizationCode } → 200 {"revocationSecret": "..."}
        ///   - POST {base}/apple/revoke    { userId, revocationSecret }  → 2xx (토큰 없으면 ok, 멱등)
        /// .p8 비밀키는 서버 환경변수에만 둔다(앱 번들에 절대 내장 금지).
        /// v1.2 (2026-06): Cloudflare Worker 배포 완료(소스: apple-auth-worker/, KV TOKENS,
        ///   TEAM_ID·CLIENT_ID 시크릿 주입됨). Apple SiwA 키(KEY_ID·P8) 주입 전까지 서버는
        ///   503 "backend not provisioned"를 반환하고 앱은 best-effort로 무시(안전).
        ///   키 주입: apple-auth-worker/finish-setup.sh ~/Downloads/AuthKey_XXXX.p8
        static let appleAuthBackendBase: URL? = URL(string: "https://divecore-auth.YOUR-ACCOUNT.workers.dev")
    }

    // MARK: - Subscription Display

    /// 가격 Fallback 문자열 (StoreKit 네트워크 로드 실패 시에만 잠깐 표시)
    /// ⚠️ 실제 가격은 항상 Product.displayPrice 사용 (지역/통화 자동, 예: 한국=₩).
    ///    아래는 USD 폴백일 뿐 권위 있는 값이 아님 — 가급적 노출 최소화.
    static let yearlyPriceFallback = "$29.99"
    static let monthlyPriceFallback = "$4.99"
    static let dailyPassPriceFallback = "$2.99"

    /// 무료 체험 기간 (일) — 연간 구독에만 적용 (월간·1일권은 체험 없음)
    /// StoreKit introductory offer(1주)와 일치해야 함
    static let trialDurationDays = 7
}
#endif
