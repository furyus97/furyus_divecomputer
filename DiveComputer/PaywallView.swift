//
//  PaywallView.swift
//  DiveComputer
//
//  v3.8 — 구독 강제 게이트 화면
//  signedIn 되었으나 Pro 구독이 없을 때 강제로 표시.
//  사용자는 반드시 "7일 무료 체험 시작" 또는 "구매 복원"을 통해 진입해야 함.
//  v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — .expired(구독 이력 있음)에는 onClose가 주입된
//  '닫을 수 있는 시트'로도 표시된다(X = 그냥 닫기). .notSubscribed(이력 없음)는 기존 전면 강제 유지.
//  v2.2 (2026-09-27, 오너 결정 §13): RootView는 더 이상 전면 강제 모드로 띄우지 않는다 — 구매 이력이 없어도
//  기본 보관함 권한으로 메인 앱에 들어가고, 이 화면은 유료 기능 터치포인트·보관함 배너의 **시트**로만 열린다.
//  전면 모드(onClose == nil)는 DEBUG 캡처 훅(-promoPaywall)만 그린다. 그 모드의 로그아웃·계정 삭제·내보내기 진입점은
//  테스트가 고정하는 방어선으로 남겨 둔다(다시 전면 모드로 띄우는 경로가 생겨도 사용자가 갇히지 않게).
//

#if os(iOS)
import SwiftUI
import StoreKit

struct PaywallView: View {
    @ObservedObject var subscriptionManager: SubscriptionManager
    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 시트로 표시될 때의 닫기 핸들러.
    ///   nil(기본) = 기존 전면 강제 페이월(X = 로그아웃 확인 다이얼로그). non-nil = 시트 모드(X = 닫기).
    var onClose: (() -> Void)? = nil
    /// v2.0 (2026-09, 전체 감사): 강제 페이월(onClose == nil)에서 계정 삭제로 나가기 위한 뷰모델.
    ///
    ///   Apple 5.1.1(v)는 계정 생성 기능이 있으면 **앱 안에서** 계정 삭제가 쉽게 발견 가능해야 한다고
    ///   요구한다. 그런데 AccountDeletionView의 진입점은 SettingsView 한 곳뿐이고 그 화면은 ContentView
    ///   탭 구조 안에 있는데, `.notSubscribed`(구독 이력 없는 신규)는 dismiss 불가 페이월에 갇혀
    ///   ContentView에 도달하지 못한다. 페이월의 유일한 탈출구는 로그아웃인데, 로그아웃은 삭제가 아니다 —
    ///   Keychain의 userIdentifier만 지워질 뿐 CloudKit 레코드·UserProfile·인증 서버의 refresh_token은 남는다.
    ///
    ///   ⚠️ 지금 당장은 도달 불가 분기다: PromoConfig.promoFreeUntil(2027-01-01 12:00 UTC — v2.1에서 UTC−12의
    ///   자정으로 옮김)까지 무료 프로모라
    ///   status가 .active로 강제돼 이 페이월이 뜨지 않는다. 즉 **날짜만으로 활성화되는 시한폭탄**이고,
    ///   PromoConfig 주석이 안내하는 '한 줄 되돌리기'를 수행하는 순간 함께 열린다. 그래서 지금 막는다.
    ///   v2.2 (2026-09-27, §13): 그 시한폭탄 자체를 없앴다 — RootView에 강제 페이월 분기가 없고(기본 보관함), 이 인자를
    ///   넘기는 호출부도 없다. 진입점은 방어선으로 남는다(파일 머리 주석).
    var accountDeletionViewModel: iPhoneDiveViewModel? = nil
    @EnvironmentObject var authManager: AuthManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var isPurchasing = false
    /// v2.0 (감사): 강제 페이월에서 여는 계정 삭제 시트.
    @State private var showAccountDeletion = false
    /// v2.2 (lane A): 강제 페이월에서 여는 데이터 내보내기 시트.
    @State private var showDataExport = false
    /// v1.2 (2026-06 정밀): 트라이-스테이트 — nil = 아직 모름(체험 자격 조회 미완료), true/false = 확정.
    ///   기본 true였을 때 비동기 isEligibleForIntroOffer가 풀리기 전까지 "7일 무료 체험"을 약속해
    ///   체험 부적격 복귀 사용자에게 과대 약속이 노출됐음 → 미확정(nil)에는 비-체험 CTA/문구를 렌더.
    @State private var isEligibleForTrial: Bool? = nil
    /// v1.1.x: 선택된 요금제 (연/월/1일권) — 기본 연간
    /// 📸 DEBUG: `-promoTier monthly|daily|annual`로 초기 선택 티어 지정 (심사 스크린샷용).
    @State private var selectedTier: SubscriptionProduct = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-promoTier"), a.indices.contains(i + 1) {
            switch a[i + 1] {
            case "monthly": return .monthly
            case "daily":   return .daily
            default:        return .yearly
            }
        }
        #endif
        return .yearly
    }()

    /// 📸 DEBUG 스크린샷 훅: `-promoPaywall`일 때 StoreKit 미로드(시뮬 헤드리스)라도
    ///    폴백 가격으로 화면을 온전히 렌더 (CTA/설명이 "로드 중…"에 갇히지 않게). Release=false.
    #if DEBUG
    private static let isPromoPaywall = ProcessInfo.processInfo.arguments.contains("-promoPaywall")
    #else
    private static let isPromoPaywall = false
    #endif
    @State private var showRestoreErrorAlert = false
    @State private var showTermsSheet = false
    @State private var showPurchaseErrorAlert = false
    @State private var purchaseErrorMessage = ""
    // v1.1.5 (2026-07): Ask to Buy(가족 승인 대기) 안내 — '구매 실패'와 분리된 정보 얼럿.
    @State private var showPendingApprovalAlert = false
    /// v4.0.7 (May 8) — Apple Guideline 5.6 준수
    /// 사용자가 PaywallView에서 명시적으로 빠져나갈 수 있어야 함 (강제 결제 금지)
    @State private var showExitConfirmation = false

    var body: some View {
        ZStack {
            // 배경 그라데이션 (라이트 모드 강조)
            paywallBackground
                .ignoresSafeArea()

            ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: DiveSpacing.xxxl)

                    // Hero
                    heroSection

                    Spacer(minLength: DiveSpacing.xxl)

                    // Features
                    featuresSection
                        .padding(.horizontal, DiveSpacing.xl)

                    Spacer(minLength: DiveSpacing.xxxl)

                    // Pricing + CTA
                    pricingSection
                        .padding(.horizontal, DiveSpacing.xl)

                    Spacer(minLength: DiveSpacing.lg)

                    // Restore + Terms
                    footerSection
                        .padding(.horizontal, DiveSpacing.xl)
                        .id("dc_promo_bottom")

                    Spacer(minLength: DiveSpacing.xl)
                }
            }
            // 📸 promo: 가격 카드+CTA가 한 화면에 들어오도록 하단으로 스크롤 (심사 스크린샷용). Release=무동작.
            .onAppear {
                if Self.isPromoPaywall {
                    DispatchQueue.main.async {
                        proxy.scrollTo("dc_promo_bottom", anchor: .bottom)
                    }
                }
            }
            }

            // v4.0.7: Apple Guideline 5.6 — 닫기 버튼 (좌상단)
            // 사용자가 구독 페이지에서 빠져나갈 수 있어야 함
            // 탭 → 확인 다이얼로그 → 로그아웃 (SignInView로 복귀)
            // v4.0.7+: 구매 진행 중에는 비활성화 (트랜잭션 중단 방지)
            VStack {
                HStack {
                    Button {
                        // v1.2 (2026-06 실사용 잔여): 시트 모드(onClose != nil)면 그냥 닫기 —
                        //   전면 강제 모드에서만 로그아웃 확인 다이얼로그 (Guideline 5.6 탈출 경로 유지).
                        if let onClose {
                            onClose()
                        } else {
                            showExitConfirmation = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .frame(width: 36, height: 36)
                            .background(
                                Circle()
                                    .fill(DiveColors.iphoneElevated) // Phase 1: material → 불투명 표면
                            )
                            // v2.0.2 (디자인 검토): 기능 목록의 아이콘 타일과 같은 회색이라 스크롤하면 원이
                            //   타일 위에 묻혀 X와 아이콘이 겹쳐 보였다. 헤어라인 + 옅은 그림자로 분리한다.
                            .overlay(Circle().stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 2)
                            .opacity((isPurchasing || subscriptionManager.isLoading) ? 0.4 : 1.0)
                            // Guideline 5.6 escape hatch — keep 36pt circle, expand tap area to ≥44pt
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // v1.2 (2026-06 정밀): xmark 아이콘 버튼에 접근성 레이블 추가 (VoiceOver "닫기").
                    .accessibilityLabel(Text("general.close".localized))
                    .disabled(isPurchasing || subscriptionManager.isLoading)
                    .padding(.leading, DiveSpacing.lg)
                    .padding(.top, DiveSpacing.md)
                    Spacer()
                }
                Spacer()
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .task {
            // 상품이 비어있으면 한 번 더 로드 시도 (앱 시작 시 네트워크 지연 대비)
            if subscriptionManager.availableProducts.isEmpty {
                await subscriptionManager.loadProducts()
            }
        }
        // v2.1 (2026-09-22, 전체 점검): 체험 자격은 **상품이 바뀔 때마다** 다시 조회한다.
        //   종전엔 위 .task에서 한 번만 물었는데, isEligibleForIntroOffer는 연간 상품이 nil이면 false를
        //   돌려준다 — 첫 로드가 실패한 페이월은 그 뒤 '다시 시도'로 상품을 받아도 false로 굳어,
        //   체험 대상 신규 사용자에게 '지금 구독' / '연간 자동 갱신'을 보여 주면서 실제 Apple 시트는
        //   7일 무료 체험을 적용했다(화면의 조건과 시트의 조건이 다름). task(id:)는 첫 표시와 상품 수
        //   변화마다 돌고, 이전 조회는 취소된다.
        .task(id: subscriptionManager.availableProducts.count) {
            await refreshTrialEligibility()
        }
        .alert("paywall.restore_failed".localized, isPresented: $showRestoreErrorAlert) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text(subscriptionManager.lastError ?? "paywall.restore_failed_generic".localized)
        }
        .alert("paywall.purchase_failed".localized, isPresented: $showPurchaseErrorAlert) {
            // v2.1 (2026-09-22, 전체 점검): CTA와 같은 규칙 — 상품이 없으면 다시 불러오기만 하고,
            //   이미 가격을 본(상품이 로드된) 상태에서만 구매를 다시 시도한다(PaywallCTAPolicy).
            Button("paywall.try_again".localized) {
                Task { await performPrimaryAction() }
            }
            Button("paywall.cancel".localized, role: .cancel) { }
        } message: {
            Text(purchaseErrorMessage)
        }
        // v1.1.5 (2026-07): Ask to Buy 승인 대기 — 실패가 아니므로 '다시 시도' 없이 확인만. 승인되면 자동 반영.
        .alert("paywall.purchase_pending_title".localized, isPresented: $showPendingApprovalAlert) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text(subscriptionManager.pendingApprovalMessage ?? "paywall.purchase_pending".localized)
        }
        .sheet(isPresented: $showTermsSheet) {
            subscriptionTermsSheet
        }
        // v4.0.7: Apple Guideline 5.6 — 종료 확인 다이얼로그
        .alert("paywall.exit_title".localized, isPresented: $showExitConfirmation) {
            Button("paywall.exit_confirm".localized, role: .destructive) {
                // 로그아웃 → RootView가 자동으로 SignInView 표시
                authManager.signOut()
            }
            Button("paywall.exit_cancel".localized, role: .cancel) {}
        } message: {
            Text("paywall.exit_message".localized)
        }
    }

    // MARK: - Background

    private var paywallBackground: some View {
        // v1.2 비주얼 디톡스: 시안 틴트 그라데이션 → 플랫 그룹 배경 (라이트/다크 동일)
        Self.backgroundColor()
    }

    /// 페이월 바탕. 플래그 OFF는 종전 그대로 원시 시스템 색이다.
    ///   Datum(2026-09-28 리뷰): 페이월은 다섯 곳에서 시트로 뜨는데, 원시 `systemGroupedBackground`는 시트(elevated) 안에서
    ///   다크 #1C1C1E로 올라가고 Datum 카드(bg.card)는 base 레벨로 풀려 #1C1C1E에 머문다 — 비선택 가격 카드와 기능 카드가
    ///   바탕과 같은 색이 되어 7 % 헤어라인만 남았다. Datum에서는 카드와 같은 층의 bg.base(#000000, 시트 안에서도)를 쓴다.
    ///   `on`은 테스트가 켠 쪽을 부르려고 여는 인자다(DatumSheetSurfaceTests).
    static func backgroundColor(on: Bool = UIRenewal.datumSurfaces) -> Color {
        Datum.pick(Color(.systemGroupedBackground), Datum.Color.bgBase, on: on)
    }

    // MARK: - Hero

    private var heroSection: some View {
        VStack(spacing: DiveSpacing.lg) {
            // v1.1.4 (2026-07 리뷰): 제네릭 웨이브 글리프 → 실제 브랜드 로고(홈/사인인/앱정보와 일관).
            Image("DiveCoreLogo")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
                )
                .accessibilityHidden(true)

            VStack(spacing: DiveSpacing.sm) {
                Text("paywall.title".localized)
                    .font(DiveTypography.Phone.screenTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .multilineTextAlignment(.center)

                Text("paywall.subtitle".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DiveSpacing.xl)
            }
        }
    }

    // MARK: - Features

    private var featuresSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Text("paywall.features_title".localized)
                .font(DiveTypography.Phone.sectionHeader)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .padding(.leading, DiveSpacing.sm)

            VStack(spacing: 0) {
                featureRow(
                    icon: "water.waves",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "paywall.feature.depth.title".localized,
                    // v2.1 (2026-09-22, 전체 점검): "0.1 m … (최대 40 m)"가 14개 언어에 글자로 박혀 있어 피트
                    //   사용자의 구매 화면이 미터 수치와, 워치가 보여 주지도 않는 0.1 해상도를 광고했다.
                    //   두 수치를 사용자 수심 단위로 채운다(PaywallDepthCopy).
                    subtitle: PaywallDepthCopy.description(unit: AppSettings.persistedDepthUnit)
                )
                Divider().padding(.leading, DiveSpacing.lg + 36 + DiveSpacing.md)
                featureRow(
                    icon: "shield.lefthalf.filled",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "paywall.feature.deco.title".localized,
                    subtitle: "paywall.feature.deco.desc".localized
                )
                Divider().padding(.leading, DiveSpacing.lg + 36 + DiveSpacing.md)
                featureRow(
                    icon: "sparkles",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "paywall.feature.ai.title".localized,
                    subtitle: "paywall.feature.ai.desc".localized
                )
                Divider().padding(.leading, DiveSpacing.lg + 36 + DiveSpacing.md)
                featureRow(
                    icon: "icloud.fill",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "paywall.feature.cloud.title".localized,
                    subtitle: "paywall.feature.cloud.desc".localized
                )
                Divider().padding(.leading, DiveSpacing.lg + 36 + DiveSpacing.md)
                featureRow(
                    icon: "camera.fill",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "paywall.feature.studio.title".localized,
                    subtitle: "paywall.feature.studio.desc".localized
                )
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private func featureRow(icon: String, iconColor: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            // v1.2 (2026-07 일관성): 맨 아이콘 → 틴트 칩 (SubscriptionView.actionRow와 동일한 컴포넌트 언어)
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(iconColor.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.body)
                    .foregroundColor(iconColor)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(title)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                // v2.1 (2026-09-22, 전체 점검): lineLimit(2) 제거 — 스크롤 안이라 세로는 자유다. 수심 설명이
                //   단위 인자를 받으면서 길어졌고(pt-BR·fr는 2줄 경계), 두 줄 고정은 잘림만 만든다.
                Text(subtitle)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
    }

    // MARK: - Pricing + CTA

    private var pricingSection: some View {
        VStack(spacing: DiveSpacing.md) {
            // v1.1.x: 3개 요금제 카드 (연 → 월 → 1일권), 탭해서 선택
            VStack(spacing: DiveSpacing.sm) {
                tierCard(.yearly)
                tierCard(.monthly)
                tierCard(.daily)
            }

            // CTA
            // v4.0.7 (May 8): 사용자 보고 "구독 화면에서 멈춤" — products 로딩 상태 명시적 표시
            // products 비어있을 때: 버튼 disabled + "Loading subscription..." 메시지
            // products 로드 실패 시: 사용자가 "재시도" 가능
            // v2.1 (2026-09-22, 전체 점검): '다시 시도'는 **다시 불러오기만** 한다. 종전엔 상품이 비어 있으면
            //   재로딩 직후 곧바로 startPurchase()로 이어져, 재시도라고 적힌 버튼이 가격도 요금제 선택도
            //   보기 전에 연간 플랜의 Apple 결제 시트를 열었다. 구매는 탭 '이전'에 상품이 로드돼 있었을
            //   때만 시작한다(PaywallCTAPolicy).
            Button {
                Task { await performPrimaryAction() }
            } label: {
                HStack {
                    if isPurchasing || subscriptionManager.isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                    } else if subscriptionManager.availableProducts.isEmpty && !Self.isPromoPaywall {
                        // v1.1.1: 로드가 끝났는데 상품이 비어있고 에러가 기록됨 = 로드 실패 → "다시 시도"
                        //         (이전엔 실패 시에도 "로드 중…"이 무한 표시되어 앱이 고장난 것처럼 보임)
                        Text(subscriptionManager.lastError != nil
                             ? "paywall.try_again".localized
                             : "paywall.loading_products".localized)
                            .font(DiveTypography.Phone.sectionTitle)
                    } else {
                        Text(ctaTitle)
                            .font(DiveTypography.Phone.sectionTitle)
                    }
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                // v1.2 (2026-06 UX): 흰 글자 대비 — 라이트 statCyan 3.68:1 → accentProminent 6.06:1 (다크는 기존 statCyan 값 그대로)
                .background(DiveColors.accentProminent)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
            }
            .pressAnimation()
            .disabled(isPurchasing || subscriptionManager.isLoading)
            // v1.2 (2026-06 정밀): 로딩 중엔 스피너만 떠 VoiceOver가 아무것도 읽지 못함 →
            //   안정적 라벨(구매 액션)은 ctaTitle로 고정, 상태(로딩/재시도/요금 설명)는 value로 분리 고지.
            .accessibilityLabel(ctaTitle)
            .accessibilityValue(ctaAccessibilityValue)

            // 선택한 요금제 안내 (자동 갱신 / 1일권 일회성) — Apple 필수 고지를 버튼 근처에 배치
            if !subscriptionManager.availableProducts.isEmpty || Self.isPromoPaywall {
                Text(selectedTierExplainer)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, DiveSpacing.xxs)
            }

            // v1.1.1: 상품 로드 실패 시 수동 에러 안내 (왜 안 되는지 + 위 버튼으로 재시도 유도).
            //         이전엔 안내가 없어 "구독 정보 로드 중…"만 무한히 보였음 (네트워크 장애 = 고장처럼 보임).
            if subscriptionManager.availableProducts.isEmpty
                && !subscriptionManager.isLoading
                && subscriptionManager.lastError != nil {
                Text(subscriptionManager.lastError ?? "paywall.products_unavailable".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, DiveSpacing.xxs)
            }
        }
    }

    // MARK: - 요금제 카드 (티어 선택)

    private func tierCard(_ tier: SubscriptionProduct) -> some View {
        let isSelected = selectedTier == tier
        return Button {
            selectedTier = tier
        } label: {
            HStack(spacing: DiveSpacing.md) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? DiveColors.depthProminent : DiveColors.iphoneLabelTertiary)

                // v2.1 (2026-09-22, 전체 점검): 체험 조건 줄과 '최고 가성비' 배지가 잘리던 결함.
                //   ① 부제의 lineLimit(2) 제거 — de/es/fr/pt-BR/tr의 "7일 무료 체험 후 자동 갱신"은 € 가격 옆
                //      약 165pt 열에서 세 줄이 필요해 '…'로 잘렸다(구매 화면의 체험 조건 고지).
                //   ② Spacer(minLength: sm)를 없애고 열이 남은 폭을 차지한다 — HStack(spacing: md) 안의 Spacer는
                //      최소폭 8 + 양쪽 간격 12×2 = 32pt를 글자에 쓰기 전에 가져갔다(CLAUDE.md 로그북 행과 같은 함정).
                //      가격 열은 fixedSize라 줄어들지 않는다.
                //   ③ 배지는 제목 옆에 들어갈 때만 옆에 두고, 아니면 제목 위 제 줄로 내린다(tierTitleRow).
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    tierTitleRow(tier)
                    if let sub = tierSubtext(tier) {
                        Text(sub)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 0) {
                    Text(tierPrice(tier))
                        .font(DiveTypography.Phone.statValue)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text(tierPeriod(tier))
                        .font(DiveTypography.Phone.caption)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(DiveSpacing.lg)
            // v1.2 (2026-07 계층): 선택된(=권장 연간) 카드는 상승 표면으로 도미넌트하게 — 배지만으로 구분하지 않음.
            .background(isSelected ? DiveColors.iphoneElevated : DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                    .stroke(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCardBorder,
                            lineWidth: isSelected ? 2 : 1)
            )
        }
        .pressAnimation()
        // v1.2 (2026-06 정밀): 라디오 동그라미(원 채움)는 VoiceOver에 선택 상태를 노출하지 못했음 →
        //   카드 내용을 하나의 요소로 합치고, 선택된 티어엔 .isSelected 트레잇을 부여해 "선택됨"을 고지.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tierTitle(_ tier: SubscriptionProduct) -> String {
        switch tier {
        case .yearly:  return "paywall.tier.annual".localized
        case .monthly: return "paywall.tier.monthly".localized
        case .daily:   return "paywall.tier.daily".localized
        }
    }

    private func tierTitleText(_ tier: SubscriptionProduct) -> some View {
        Text(tierTitle(tier))
            .font(DiveTypography.Phone.sectionTitle)
            .foregroundColor(DiveColors.iphoneLabelPrimary)
    }

    private var bestValueBadge: some View {
        Text("paywall.best_value".localized)
            .font(DiveTypography.Phone.microLabel)
            .foregroundColor(.white)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xxs)
            // v1.1.4 (2026-06 디톡스 보정): 흰 글자 배지는 AA 대비 토큰만 사용.
            //   statCyan(light #0891B2)은 흰 글자 3.68:1로 AA 미달이라 회귀였음 → accentProminent
            //   (light #0E6B85 6.06:1 / dark #0E7490 ~4.7:1, 같은 시안 계열 깊은 틸)로 교체.
            .background(Capsule().fill(DiveColors.accentProminent))
    }

    /// v2.1 (2026-09-22, 전체 점검): 제목 + '최고 가성비' 배지. 한 줄에 둘 다 들어갈 때만 옆에 둔다.
    ///   pt-BR 'Anual' + 'Melhor Custo-Benefício'(≈206pt), ru·pl(≈187pt)은 375–393pt 폰의 열(≈160pt)을 넘어
    ///   캡슐 글자가 두 줄로 꺾였다. ViewThatFits는 이상적 크기가 맞는 첫 후보를 고른다:
    ///   ① 옆에 나란히 ② 배지를 제목 위 제 줄로 ③ (접근성 큰 글자처럼 배지 한 줄도 안 들어가는 극단) 줄바꿈 허용 —
    ///   마지막 후보는 잘림·겹침 대신 줄바꿈으로 끝나게 하는 안전판이다.
    @ViewBuilder
    private func tierTitleRow(_ tier: SubscriptionProduct) -> some View {
        if tier == .yearly {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DiveSpacing.sm) {
                    tierTitleText(tier)
                    bestValueBadge
                }
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    bestValueBadge
                    tierTitleText(tier)
                }
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    bestValueBadge
                        .fixedSize(horizontal: false, vertical: true)
                    tierTitleText(tier)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            tierTitleText(tier)
        }
    }

    private func tierSubtext(_ tier: SubscriptionProduct) -> String? {
        switch tier {
        case .yearly:  return showsTrial ? "paywall.tier.annual_sub_trial".localized
                                         : "paywall.tier.annual_sub".localized
        case .monthly: return "paywall.tier.monthly_sub".localized
        case .daily:   return "paywall.tier.daily_sub".localized
        }
    }

    private func tierPrice(_ tier: SubscriptionProduct) -> String {
        #if DEBUG
        // 📸 promo 모드 + `-promoKRW`: 한국(KRW) 가격을 일관되게 표시 (라이브 연간이 US $로 섞이는 것 방지).
        //    `-promoKRW` 없으면 아래 USD 폴백 사용 (영어 심사 스크린샷용).
        if Self.isPromoPaywall && ProcessInfo.processInfo.arguments.contains("-promoKRW") {
            switch tier {
            case .yearly:  return "₩44,000"
            case .monthly: return "₩7,700"
            case .daily:   return "₩3,300"
            }
        }
        #endif
        if let p = subscriptionManager.product(for: tier) { return p.displayPrice }
        // v1.1.5 (2026-07): 실제 상품 미로드 시 가짜 가격(USD 폴백)을 실가격처럼 노출하던 문제 수정.
        //   폴백 상수는 스크린샷 툴링 전용이므로 DEBUG로 한정하고, Release에서는 플레이스홀더("—")를 보여준다.
        //   상품이 로드되면 자동 갱신되고, 로드 실패 시 CTA가 재시도를 안내한다(과거 KRW 사용자에게 $29.99 오표시 방지).
        #if DEBUG
        switch tier {
        case .yearly:  return AppConfig.yearlyPriceFallback
        case .monthly: return AppConfig.monthlyPriceFallback
        case .daily:   return AppConfig.dailyPassPriceFallback
        }
        #else
        return "—"
        #endif
    }

    private func tierPeriod(_ tier: SubscriptionProduct) -> String {
        switch tier {
        case .yearly:  return "paywall.per_year".localized
        case .monthly: return "paywall.per_month".localized
        case .daily:   return "paywall.per_day".localized
        }
    }

    /// v1.2 (2026-06 정밀): 체험 자격이 '확정 true'일 때만 체험 문구/CTA를 노출.
    ///   nil(미확정) 및 false는 모두 비-체험 경로로 떨어뜨려 과대 약속을 방지(보수적).
    private var showsTrial: Bool { isEligibleForTrial == true }

    private var ctaTitle: String {
        if selectedTier == .daily { return "paywall.buy_pass_button".localized }
        if selectedTier == .yearly && showsTrial { return "paywall.start_trial_button".localized }
        return "paywall.subscribe_button".localized
    }

    // v1.2 (2026-06 정밀): CTA 버튼의 상태 고지 값 — 버튼 라벨(HStack)의 분기와 동일한 조건으로
    //   로딩 중 / 로드 실패(재시도) / 정상(선택 요금 설명)을 VoiceOver value로 읽어준다. 기존 키 재사용.
    private var ctaAccessibilityValue: String {
        if isPurchasing || subscriptionManager.isLoading {
            return "paywall.loading_products".localized
        }
        if subscriptionManager.availableProducts.isEmpty && !Self.isPromoPaywall {
            return subscriptionManager.lastError != nil
                ? "paywall.try_again".localized
                : "paywall.loading_products".localized
        }
        return selectedTierExplainer
    }

    private var selectedTierExplainer: String {
        switch selectedTier {
        case .yearly:  return showsTrial ? "paywall.trial_explainer".localized
                                         : "paywall.non_trial_explainer".localized
        case .monthly: return "paywall.monthly_explainer".localized
        case .daily:   return "paywall.daily_explainer".localized
        }
    }

    // MARK: - Footer (Restore + Terms)

    private var footerSection: some View {
        VStack(spacing: DiveSpacing.md) {
            Button {
                Task { await restorePurchases() }
            } label: {
                Text("paywall.restore_button".localized)
                    .font(DiveTypography.Phone.label)
                    // v1.2 (2026-07 대비): 라이트 statCyan 3.68:1 → accentProminent 6.06:1 (CTA/배지와 동일 AA 토큰)
                    .foregroundColor(DiveColors.accentProminent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(subscriptionManager.isLoading)

            // v2.0 (2026-09, 전체 감사): 강제 페이월에서도 계정 삭제에 도달할 수 있어야 한다(Apple 5.1.1(v)).
            //   시트 모드(onClose != nil)는 뒤에 ContentView가 있어 설정 경로가 살아 있으므로 표시하지 않는다.
            if onClose == nil, let deletionVM = accountDeletionViewModel {
                Button {
                    showAccountDeletion = true
                } label: {
                    Text("settings.delete_account".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.ndlDanger)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .sheet(isPresented: $showAccountDeletion) {
                    NavigationStack {
                        AccountDeletionView(viewModel: deletionVM)
                    }
                }
            }

            // v2.2 (lane A): 강제 페이월에서도 자기 다이브 기록은 꺼내 갈 수 있다 — 내보내기는 무료다.
            if onClose == nil, let exportVM = accountDeletionViewModel,
               !(exportVM.logs.isEmpty && exportVM.importedLogs.isEmpty) {
                Button {
                    showDataExport = true
                } label: {
                    Text("export.paywall_entry".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.accentProminent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .sheet(isPresented: $showDataExport) {
                    NavigationStack {
                        // 가져오기는 숨긴다 — 구독 없이는 로그북을 열 수 없으니 가져온 다이브를 볼 곳도 없다.
                        DataExportView(viewModel: exportVM, showsImport: false)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("common.done".localized) { showDataExport = false }
                                }
                            }
                    }
                }
            }

            // v2.1 (2026-09-22, 전체 점검): 구매 화면에 **이용약관(EULA) 링크**가 없었다(App Store 3.1.2).
            //   'Terms'는 앱 안의 구독 요약 시트만 열었고(끝이 "Standard Apple subscription terms apply."일 뿐
            //   링크 없음), AppConfig.URLs.termsOfService는 로그인·구독 관리 화면에만 연결돼 있었다.
            //   → 이용약관·개인정보 처리방침은 실제 링크로, 요약 시트는 그 아래 별도 버튼으로 남긴다.
            //   요약 버튼의 이름은 시트 제목과 같은 paywall.terms_title — 'Terms' 옆에 'Terms of Use'가 나란히
            //   서면 어느 쪽이 약관인지 알 수 없다. 두 링크는 한 줄에 들어갈 때만 나란히, 아니면 세로로.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DiveSpacing.xl) {
                    termsOfUseLink
                    Text("·")
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    privacyPolicyLink
                }
                VStack(spacing: 0) {
                    termsOfUseLink
                    privacyPolicyLink
                }
            }

            Button {
                showTermsSheet = true
            } label: {
                Text("paywall.terms_title".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .underline()
                    .multilineTextAlignment(.center)
                    .padding(.vertical, DiveSpacing.sm)
                    // v2.0 (감사): 캡션 13pt + 8pt×2 ≈ 29pt로 44pt 미만이었다.
                    //   같은 스택 바로 위 복원 버튼(:564)은 이미 minHeight 44를 걸고 있어 기준이 갈렸다.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }

            // Apple 필수 문구 — 자동 갱신 / 취소 방법
            Text("paywall.subscription_terms".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DiveSpacing.md)
                .padding(.top, DiveSpacing.xs)

            #if DEBUG
            // v3.8.2: 개발 빌드 전용 진단 정보
            // 상품 로드 상태 + 구독 상태 디버그 표시 → 문제 진단 용이
            // 📸 promo(심사 스크린샷) 모드에선 숨김 (리뷰어 혼란 방지)
            if !Self.isPromoPaywall {
                VStack(spacing: 4) {
                    Divider()
                        .padding(.top, DiveSpacing.md)

                    Text("🛠 DEBUG")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.orange)

                    Text(debugStatusText)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, DiveSpacing.md)
                }
                .padding(.top, DiveSpacing.md)
            }
            #endif
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 이용약관(EULA) — 구매 화면에서 바로 여는 실제 링크(App Store 3.1.2).
    private var termsOfUseLink: some View {
        Link("paywall.terms_of_use_link".localized, destination: AppConfig.URLs.termsOfService)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .underline()
            .multilineTextAlignment(.center)
            .padding(.vertical, DiveSpacing.sm)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private var privacyPolicyLink: some View {
        Link("paywall.privacy_link".localized, destination: AppConfig.URLs.privacyPolicy)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .underline()
            .multilineTextAlignment(.center)
            .padding(.vertical, DiveSpacing.sm)
            .frame(minHeight: 44)   // v2.0 (감사): 44pt 탭 영역
            .contentShape(Rectangle())
    }

    #if DEBUG
    /// 개발 빌드에서만 표시 — 현재 구독/상품 상태 진단용
    private var debugStatusText: String {
        let productCount = subscriptionManager.availableProducts.count
        let statusStr: String = {
            switch subscriptionManager.status {
            case .loading: return "loading"
            case .notSubscribed: return "notSubscribed"
            case .inTrial(let days): return "trial(\(days)d)"
            case .active: return "active"
            case .expired: return "expired"
            }
        }()
        // v1.2 (2026-06 정밀): nil(미확정)도 구분 표시 — Y(확정 자격) / N(확정 부적격) / ?(조회 전)
        let eligible: String = { switch isEligibleForTrial { case .some(true): return "Y"; case .some(false): return "N"; case .none: return "?" } }()
        let errorStr = subscriptionManager.lastError.map { "err: \($0)" } ?? ""
        return """
        Products: \(productCount) · Status: \(statusStr) · Plan: \(subscriptionManager.activePlan.rawValue) · Trial: \(eligible)
        \(errorStr)
        """
    }
    #endif

    // MARK: - Terms Sheet

    private var subscriptionTermsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DiveSpacing.lg) {
                    Text("paywall.terms_title".localized)
                        .font(DiveTypography.Phone.screenTitle)
                        .padding(.top, DiveSpacing.md)

                    Text("paywall.terms_body".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineSpacing(4)
                }
                .padding(DiveSpacing.xl)
            }
            .navigationTitle("paywall.terms_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("common.done".localized) {
                        showTermsSheet = false
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    /// v2.1 (2026-09-22, 전체 점검): CTA와 실패 얼럿의 '다시 시도'가 공유하는 한 가지 규칙.
    ///   상품이 탭 **이전에** 로드돼 있었을 때만 구매, 아니면 다시 불러오기만(PaywallCTAPolicy).
    private func performPrimaryAction() async {
        switch PaywallCTAPolicy.action(productsLoadedBeforeTap: !subscriptionManager.availableProducts.isEmpty) {
        case .reloadProducts:
            await subscriptionManager.loadProducts()
        case .purchase:
            await startPurchase()
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 체험 자격 조회 — 상품이 바뀔 때마다 다시 부른다(.task(id:)).
    private func refreshTrialEligibility() async {
        // 📸 promo 모드: StoreKit 미로드 환경이라 eligibility 조회가 false가 됨 →
        //    신규 사용자(체험 대상) 화면을 보여주기 위해 명시적으로 true 설정.
        // v1.2 (2026-06 정밀): 기본값이 nil(미확정)로 바뀌었으므로 promo에서는 true를 직접 주입해야
        //   심사 스크린샷이 체험 UI를 유지함. 실사용 경로는 조회 결과(true/false)로 확정.
        if Self.isPromoPaywall {
            isEligibleForTrial = true
            return
        }
        let eligible = await subscriptionManager.isEligibleForIntroOffer
        guard !Task.isCancelled else { return }   // 더 최신 상품 목록으로 다시 도는 조회가 있다
        isEligibleForTrial = eligible
    }

    /// v2.1 (2026-09-22, 전체 점검): 시트 모드(onClose != nil)에서 접근이 생기면 스스로 닫는다.
    ///   만료 티어의 페이월 시트(RootView·로그 상세·리포트·Studio)는 구매 성공 시 RootView가 메인 UI를
    ///   통째로 다시 만들면서 함께 사라졌다 — 그 재생성이 결함이었다(탭·내비게이션·열린 시트 소실).
    ///   RootView가 만료↔구독 전환에서 같은 ContentView를 유지하게 되면서, 닫기는 여기서 한다.
    private func closeSheetIfAccessGranted() {
        guard let onClose, subscriptionManager.status.hasAccess else { return }
        onClose()
    }

    private func startPurchase() async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }

        // 상품 로딩 상태 확인
        if subscriptionManager.availableProducts.isEmpty {
            dlog("🔍 [Purchase] availableProducts is empty — loading products...")
            await subscriptionManager.loadProducts()
            dlog("🔍 [Purchase] After loadProducts: count=\(subscriptionManager.availableProducts.count)")
            if subscriptionManager.availableProducts.isEmpty {
                // 사용자/심사관에게 보일 친화적 메시지 (localized)
                purchaseErrorMessage = "paywall.products_unavailable".localized
                showPurchaseErrorAlert = true
                return
            }
        }

        dlog("🔍 [Purchase] Calling purchase(tier: \(selectedTier.rawValue))...")
        let success = await subscriptionManager.purchase(tier: selectedTier)
        dlog("🔍 [Purchase] Result: success=\(success), isPro=\(subscriptionManager.isPro), status=\(subscriptionManager.status)")

        if !success && !subscriptionManager.isPro {
            // v1.1.5 (2026-07): Ask to Buy(승인 대기)는 실패가 아니므로 정보 얼럿으로 먼저 분기.
            if let pending = subscriptionManager.pendingApprovalMessage, !pending.isEmpty {
                showPendingApprovalAlert = true
            } else if let error = subscriptionManager.lastError, !error.isEmpty {
                // 구매 실패 — lastError가 있을 때만 안내 (없으면 사용자 취소 — 조용히 무시)
                // StoreKit 에러는 이미 시스템 언어로 localized 되어 있음
                purchaseErrorMessage = error
                showPurchaseErrorAlert = true
            }
        }
        // purchase 성공 시 SubscriptionManager가 status를 .active / .inTrial로 업데이트 →
        // 강제 페이월은 RootView gate가 자동으로 해제, 시트 모드는 아래에서 스스로 닫는다(v2.1).
        if success { closeSheetIfAccessGranted() }
    }

    private func restorePurchases() async {
        await subscriptionManager.restorePurchases()
        if !subscriptionManager.isPro {
            showRestoreErrorAlert = true
        } else {
            closeSheetIfAccessGranted()
        }
    }
}

/// v2.1 (2026-09-22, 전체 점검): 페이월 CTA가 무엇을 할지 — 순수 규칙(테스트 가능).
enum PaywallCTAAction: Equatable {
    case reloadProducts
    case purchase
}

enum PaywallCTAPolicy {
    /// 상품이 탭 **이전에** 로드돼 있었을 때만 구매한다. 로드 실패 뒤의 '다시 시도'가 재로딩에 성공하자마자
    /// 연간 플랜 결제 시트를 여는 일은 없어야 한다 — 사용자는 아직 가격도, 요금제도, 체험 여부도 보지 못했다.
    static func action(productsLoadedBeforeTap: Bool) -> PaywallCTAAction {
        productsLoadedBeforeTap ? .purchase : .reloadProducts
    }
}

/// v2.1 (2026-09-22, 전체 점검): 페이월 '실시간 수심' 설명의 두 수치(표시 해상도·센서 한계) — 사용자 수심 단위.
///   미터는 워치처럼 0.1 m, 피트는 워치가 정수로만 그리므로 1 ft. 한계는 40 m = 131 ft(UnitConversion 반올림 규칙).
enum PaywallDepthCopy {
    static let sensorLimitMeters: Double = 40

    static func arguments(unit: DepthUnit) -> (resolution: String, maxDepth: String) {
        let resolution: String
        switch unit {
        case .meters: resolution = UnitConversion.formatDepth(0.1, unit: .meters)
        case .feet:   resolution = "\(UnitConversion.decimal(1, fractionDigits: 0)) \(DepthUnit.feet.symbol)"
        }
        let maxDepth = UnitConversion.formatDepth(sensorLimitMeters, unit: unit, fractionDigits: 0)
        return (resolution, maxDepth)
    }

    static func description(unit: DepthUnit) -> String {
        let args = arguments(unit: unit)
        return String(format: "paywall.feature.depth.desc".localized, args.resolution, args.maxDepth)
    }
}

#Preview {
    PaywallView(subscriptionManager: SubscriptionManager.shared)
}
#endif
