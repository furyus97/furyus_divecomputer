//
//  SubscriptionView.swift
//  DiveComputer
//
//  v3.9 — 구독 관리 / 상태 확인 화면
//  Apple App Store Guideline 3.1.2 (구독 관리 의무) 준수.
//  사용자가 구독 상태(체험 일수, 만료일), 구매 복원, 구독 관리를 한 곳에서 처리.
//

#if os(iOS)
import SwiftUI
import StoreKit

struct SubscriptionView: View {
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    @Environment(\.openURL) private var openURL

    @State private var isRestoring = false
    @State private var showRestoreErrorAlert = false
    @State private var showRestoreSuccessAlert = false
    /// v2.1 (2026-09-22, 전체 점검): 현재 자동갱신 구독의 **실제 자동 갱신 여부**(RenewalInfo.willAutoRenew).
    ///   nil = 아직 모름(조회 전·실패·1일권·유예 중 트랜잭션 없음). 종전 화면은 이 값을 한 번도 읽지 않아
    ///   해지한 사람에게 "갱신 예정", 갱신될 사람에게 앰버 "7일 이내 만료"를 보였다.
    @State private var willAutoRenew: Bool? = nil

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: DiveSpacing.xl) {
                // v1.1.4 (2026-06): 무료 프로모 배너 — 실제 구독 없이 isPro=true인 동안 안내.
                if PromoConfig.isFreeActive && !subscriptionManager.hasRealEntitlement {
                    promoFreeBanner
                }

                // 1. 상태 헤더 (가장 중요한 정보)
                statusHeaderCard

                // 2. 구독 세부 정보 (실제 구독자에게만 — 프로모 부풀린 isPro 아님)
                // v2.0.1 (감사 P2): hasRealEntitlement → hasPaidPlan. 오프라인/미래-만료 유예 중인
                //   실제 연·월 구독자는 activeSubscription·dayPassExpiry가 둘 다 nil이라 세부 정보가
                //   통째로 사라졌다. activePlan은 그 상태에서도 옳은 값을 들고 있다.
                if subscriptionManager.hasPaidPlan {
                    subscriptionDetailsCard
                }

                // 3. 액션 버튼 그룹 (Apple 필수)
                actionButtonsGroup

                // 4. 법적 고지 (Apple 필수)
                legalFooter

                // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
                Spacer(minLength: TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxl, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .padding(.horizontal, DiveSpacing.xl)
            .padding(.top, DiveSpacing.lg)
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("subscription.nav_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // 화면 진입 시 최신 상태 갱신
            await subscriptionManager.checkEntitlementStatus()
            if subscriptionManager.availableProducts.isEmpty {
                await subscriptionManager.loadProducts()
            }
        }
        // v2.1 (2026-09-22, 전체 점검): 자동 갱신 여부는 트랜잭션이 바뀔 때마다 다시 읽는다.
        .task(id: subscriptionManager.activeSubscription?.id) {
            await reloadWillAutoRenew()
        }
        .alert("paywall.restore_failed".localized, isPresented: $showRestoreErrorAlert) {
            Button("common.ok".localized, role: .cancel) {}
        } message: {
            Text(subscriptionManager.lastError ?? "paywall.restore_failed_generic".localized)
        }
        .alert("subscription.restore_success_title".localized, isPresented: $showRestoreSuccessAlert) {
            Button("common.ok".localized, role: .cancel) {}
        } message: {
            Text("subscription.restore_success_desc".localized)
        }
    }

    // MARK: - 무료 프로모 배너 (v1.1.4)

    private var promoFreeBanner: some View {
        HStack(spacing: DiveSpacing.md) {
            // Datum(2026-09-28, §1.3): 초록 선물 상자·틴트·테두리 → 액센트 글리프의 보통 카드(DatumStatusInk).
            Image(systemName: "gift.fill")
                .font(.title3)
                .foregroundColor(DatumStatusInk.promoBannerGlyph(datum: UIRenewal.datumSurfaces))
            Text("subscription.promo_free_banner".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(DiveSpacing.lg)
        .background(DatumStatusInk.promoBannerFill(datum: UIRenewal.datumSurfaces))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DatumStatusInk.promoBannerBorder(datum: UIRenewal.datumSurfaces), lineWidth: 1))
    }

    // MARK: - 1. 상태 헤더 카드

    private var statusHeaderCard: some View {
        VStack(spacing: DiveSpacing.lg) {
            // 아이콘 — v1.1.4 (2026-07 리뷰): 그라데이션+글로우 → 상태색 틴트 배지(색은 상태 의미 유지, 그라데이션/그림자 제거).
            // Datum(2026-09-28, §1.3): 체험 초록 → 액센트, 만료 빨강 → 액센트(할 일 — 상태색 아님, DatumStatusInk.subscriptionRole을
            //   마이의 구독 행과 같이 쓴다). 플래그 OFF는 종전 표 그대로.
            let statusColor = DatumStatusInk.subscriptionHeaderTint(subscriptionManager.status, datum: UIRenewal.datumSurfaces)
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.15))
                    .frame(width: 80, height: 80)

                Image(systemName: statusIconName)
                    // v1.2 (2026-07 Dynamic Type): 고정 34pt → largeTitle 스타일로 주변 타이틀과 함께 스케일.
                    .font(.system(.largeTitle, weight: .semibold))
                    .foregroundColor(statusColor)
            }

            // 상태 라벨
            VStack(spacing: DiveSpacing.sm) {
                Text(statusTitle)
                    .font(DiveTypography.Phone.screenTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)

                Text(statusSubtitle)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DiveSpacing.md)
            }

            // 체험 중일 때 진행 바
            if case .inTrial(let daysRemaining) = subscriptionManager.status {
                trialProgressBar(daysRemaining: daysRemaining)
                    .padding(.top, DiveSpacing.sm)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xl)
        .padding(.horizontal, DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DatumStatusInk.subscriptionHeaderBorder(subscriptionManager.status, datum: UIRenewal.datumSurfaces), lineWidth: 1.5)
        )
    }

    private func trialProgressBar(daysRemaining: Int) -> some View {
        let totalDays = SubscriptionRenewalPresentation.trialTotalDays
        // v2.1 (2026-09-22, 전체 점검): 종전 `max(0, totalDays - daysRemaining)`는 한 칸 밀려 있었다 —
        //   daysRemaining은 ceil(남은 초/86400)이라 체험 직후 7이므로 첫날이 'Day 0 of 7', 마지막 날이
        //   'Day 6 of 7'이었다. 몇 번째 날인지(1…7)로 센다.
        let elapsed = SubscriptionRenewalPresentation.trialDayNumber(daysRemaining: daysRemaining)
        let progress = Double(elapsed) / Double(totalDays)

        return VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DiveColors.iphoneLabelTertiary.opacity(0.15))
                        .frame(height: 8)
                    Capsule()
                        .fill(DatumStatusInk.trialProgress(datum: UIRenewal.datumSurfaces))
                        .frame(width: max(8, geo.size.width * progress), height: 8)
                }
            }
            .frame(height: 8)

            HStack {
                Text("subscription.trial_day_x_of_y"
                    .localizedFormat(elapsed, totalDays))
                    .font(DiveTypography.Phone.caption)
                    .monospacedDigit()
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                Spacer()
                Text("subscription.trial_days_left".localizedFormat(daysRemaining))
                    .font(DiveTypography.Phone.caption)
                    .monospacedDigit()
                    .foregroundColor(DatumStatusInk.trialProgress(datum: UIRenewal.datumSurfaces))
            }
        }
        .padding(.horizontal, DiveSpacing.md)
    }

    // MARK: - 2. 구독 세부 정보 카드

    private var subscriptionDetailsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("subscription.details_title".localized)

            VStack(spacing: 0) {
                detailRow(
                    label: "subscription.plan_label".localized,
                    value: planName
                )
                detailDivider
                detailRow(
                    label: "subscription.price_label".localized,
                    value: priceDisplay
                )
                detailDivider
                detailRow(
                    label: "subscription.started_label".localized,
                    value: formattedDate(startedDate)
                )
                detailDivider
                // v2.1 (2026-09-22, 전체 점검): 라벨·앰버·경고를 한 규칙(renewalDecision)에서 받는다.
                //   앰버는 '자동 갱신이 꺼져 있다고 확인된' 구독이 7일 안에 끝날 때만 — 상태 없이 칠하지 않는다.
                detailRow(
                    label: renewalLabel,
                    value: formattedDate(renewalDate),
                    valueColor: renewalDecision.warnsExpiringSoon ? DiveColors.statAmber : DiveColors.iphoneLabelPrimary
                )

                // 만료 임박 경고 — 자동 갱신이 꺼진 연·월 구독의 마지막 7일에만(체험·1일권 제외)
                if renewalDecision.warnsExpiringSoon {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(DiveColors.statAmber)
                        Text("subscription.expiring_soon".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.statAmber)
                        Spacer()
                    }
                    .padding(.horizontal, DiveSpacing.lg)
                    .padding(.bottom, DiveSpacing.md)
                }
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private func detailRow(label: String, value: String, valueColor: Color = DiveColors.iphoneLabelPrimary) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.label)
                .foregroundColor(valueColor)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
    }

    private var detailDivider: some View {
        Divider()
            .padding(.leading, DiveSpacing.lg)
    }

    // MARK: - 3. 액션 버튼 그룹

    private var actionButtonsGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("subscription.actions_title".localized)

            VStack(spacing: 0) {
                // 구독 관리 (Apple 가이드라인 필수) — v1.1.4: 실제 구독자에게만(프로모 부풀린 isPro 시 빈 관리시트 방지)
                // v2.0.1 (감사 P2): **자동갱신 플랜에만** 보인다. 1일권은 Non-Renewing이라 Apple 관리
                //   시트에 나오지 않아, 탭하면 자기 상품이 없는 시트가 열렸다(빈 관리시트 방지라는
                //   원래 의도가 1일권에는 적용되지 않고 있었다).
                if subscriptionManager.hasManageableSubscription {
                    actionRow(
                        icon: "creditcard.fill",
                        iconColor: DiveColors.iphoneLabelSecondary,
                        title: "subscription.manage_button".localized,
                        subtitle: "subscription.manage_button_desc".localized
                    ) {
                        Task {
                            await subscriptionManager.openManageSubscriptions()
                            // v2.1: 관리 시트에서 자동 갱신을 끄거나 켜도 트랜잭션 id는 그대로라 task(id:)가
                            //   다시 돌지 않는다 — 시트가 닫힌 뒤 한 번 더 읽는다.
                            await reloadWillAutoRenew()
                        }
                    }
                    actionDivider
                }

                // 구매 복원 (Apple 가이드라인 필수)
                actionRow(
                    icon: "arrow.clockwise.circle.fill",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "subscription.restore_button".localized,
                    subtitle: "subscription.restore_button_desc".localized,
                    showsProgress: isRestoring
                ) {
                    Task { await handleRestore() }
                }
                actionDivider

                // 구독 약관 / 개인정보
                actionRow(
                    icon: "doc.text.fill",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "subscription.terms_button".localized,
                    subtitle: "subscription.terms_button_desc".localized
                ) {
                    openURL(AppConfig.URLs.termsOfService)
                }
                actionDivider

                actionRow(
                    icon: "lock.shield.fill",
                    iconColor: DiveColors.iphoneLabelSecondary,
                    title: "subscription.privacy_button".localized,
                    subtitle: "subscription.privacy_button_desc".localized
                ) {
                    openURL(AppConfig.URLs.privacyPolicy)
                }
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private func actionRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        showsProgress: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: DiveSpacing.lg) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(iconColor.opacity(0.12))
                        .frame(width: 36, height: 36)
                    if showsProgress {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.8)
                            .tint(iconColor)
                    } else {
                        Image(systemName: icon)
                            .font(.body)
                            .foregroundColor(iconColor)
                    }
                }

                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(title)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text(subtitle)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.lg)
        }
        .pressAnimation()
        .disabled(showsProgress)
    }

    private var actionDivider: some View {
        Divider()
            // leading pad + icon width + icon-to-text spacing → aligns to title edge
            .padding(.leading, DiveSpacing.lg + 36 + DiveSpacing.lg)
    }

    // MARK: - 4. 법적 고지 (Apple 필수)

    private var legalFooter: some View {
        VStack(spacing: DiveSpacing.md) {
            Text("paywall.subscription_terms".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.horizontal, DiveSpacing.md)

            // App version
            Text("DiveCore \(appVersion) (\(buildNumber))")
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .padding(.top, DiveSpacing.lg)
    }

    // MARK: - Section Header

    private func sectionHeader(_ title: String) -> some View {
        // v1.2: sentence-case sectionHeader token, matching PaywallView (uppercase/tracking
        //   reserved for safety badges only).
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .padding(.leading, DiveSpacing.sm)
            .padding(.bottom, DiveSpacing.sm)
    }

    // MARK: - 상태별 표시 데이터

    private var statusIconName: String {
        switch subscriptionManager.status {
        case .loading: return "hourglass"
        case .inTrial: return "gift.fill"
        case .active: return "checkmark.seal.fill"
        case .expired: return "exclamationmark.circle.fill"
        case .notSubscribed: return "info.circle.fill"
        }
    }

    // 2.2 (Datum 정리, 2026-09-28): 상태색 표(statusGradientColors)는 DatumStatusInk.subscriptionHeaderTint로 옮겼다.
    //   화면이 읽던 것은 첫 색뿐이었고(두 번째 색은 그라데이션을 걷은 v1.1.4 뒤로 쓰이지 않았다), 플래그 OFF 값은 그대로다.

    private var statusTitle: String {
        switch subscriptionManager.status {
        case .loading:
            return "subscription.status_loading".localized
        case .inTrial:
            return "subscription.status_trial".localized
        case .active:
            return "subscription.status_active".localized
        case .expired:
            return SubscriptionManager.shared.lastEntitlementWasRevoked
                ? "subscription.status_revoked_title".localized
                : "subscription.status_expired_title".localized
        case .notSubscribed:
            return "subscription.status_none".localized
        }
    }

    private var statusSubtitle: String {
        switch subscriptionManager.status {
        case .loading:
            return "subscription.status_loading_desc".localized
        case .inTrial(let daysRemaining):
            return "subscription.status_trial_desc".localizedFormat(daysRemaining)
        case .active:
            // v1.1.x: 1일권은 activeSubscription이 nil이므로 dayPassExpiry로 폴백
            // v2.0 (2026-09, 전체 감사): 1일권은 **비갱신 상품**인데 이 화면이 "%@에 자동 갱신"이라고 적었다 —
            //   앱 자신의 약관·페이월 문구와 정면으로 모순된다(Apple이 1일을 자동갱신 주기로 인정하지 않아
            //   Non-Renewing으로 등록했고, 만료는 앱이 purchaseDate+24h로 직접 계산한다).
            //   게다가 24시간짜리 상품인데 날짜만 보여줘(timeStyle = .none) 언제 끝나는지 알 수 없었다.
            //   → 1일권은 '만료 + 자동 갱신 없음' 문구를 쓰고 시각까지 표시한다.
            // v2.0.2: 무료 프로모(구매 기록 없음)는 '구독'이 아니다. 화면 위쪽 배너가 "구독 없이 무료"라고
            //   말하는데 바로 아래 헤더 부제는 "Pro 구독이 활성화되어 있습니다"라고 적혀 있었다.
            //   게이트는 배너의 hasRealEntitlement가 아니라 **플랜**(hasPaidPlan)이다 — 오프라인·미래-만료
            //   유예 중인 실제 연·월 결제자는 트랜잭션 객체가 없어 hasRealEntitlement가 false지만
            //   activePlan은 옳은 값을 들고 있고, 같은 화면이 그들에게 세부 정보 카드와 '구독 관리' 행을
            //   그려 준다(v2.0.1 감사 P2). 그 사람에게 "구독이 없습니다"라고 쓰면 안 된다.
            if PromoConfig.isFreeActive && !subscriptionManager.hasPaidPlan {
                return "subscription.status_promo_desc".localized
            }
            if subscriptionManager.activePlan == .dayPass, let exp = subscriptionManager.dayPassExpiry {
                return "subscription.status_daypass_desc".localizedFormat(formattedDateTime(exp))
            }
            if let expDate = subscriptionManager.activeSubscription?.expirationDate ?? subscriptionManager.dayPassExpiry {
                // v2.1 (2026-09-22, 전체 점검): 자동 갱신을 끈 구독자에게 "%@에 갱신"이라고 쓰면 해지가 안 된
                //   것처럼 읽힌다. 꺼져 있다고 **확인된** 경우에만 '자동 갱신 꺼짐 · %@에 종료'로 바꾼다
                //   (모를 때는 종전 문구 — 대부분의 구독자는 켜져 있고, 경고색은 쓰지 않는다).
                if willAutoRenew == false {
                    return "subscription.status_autorenew_off_desc".localizedFormat(formattedDate(expDate))
                }
                return "subscription.status_active_desc".localizedFormat(formattedDate(expDate))
            }
            return "subscription.status_active_generic".localized
        case .expired:
            return SubscriptionManager.shared.lastEntitlementWasRevoked
                ? "subscription.status_revoked_desc".localized
                : "subscription.status_expired_desc".localized
        case .notSubscribed:
            return "subscription.status_none_desc".localized
        }
    }

    // MARK: - 데이터 포매팅

    private var planName: String {
        // v1.1.x: 활성 플랜 기준 표시 (연/월/1일권)
        // v2.1 (2026-09-22, 전체 점검): 상품 미로드 시의 대체값이 하드코딩 영어("DiveCore Pro Annual" 등)였다.
        //   이 카드는 hasPaidPlan 게이트라 오프라인·유예 중(상품 로드 실패)인 결제자에게도 그려진다 —
        //   리브어보드의 한국어 구독자가 영어 플랜명을 봤다. 페이월과 같은 지역화 티어 이름으로 대체한다.
        switch subscriptionManager.activePlan {
        case .annual:
            return subscriptionManager.annualProduct?.displayName ?? "paywall.tier.annual".localized
        case .monthly:
            return subscriptionManager.monthlyProduct?.displayName ?? "paywall.tier.monthly".localized
        case .dayPass:
            return subscriptionManager.dailyPassProduct?.displayName ?? "paywall.tier.daily".localized
        case .none:
            // v2.0.2: 플랜이 없으면 플랜 이름도 없다 — 연간 상품 이름으로 대체하면 구매한 적 없는
            //   사용자에게 '연간 구독 중'으로 읽힌다. 지금은 hasPaidPlan 게이트 때문에 도달하지 않지만,
            //   가짜 라벨의 발원지라 게이트가 다시 느슨해질 때 되살아나지 않도록 여기서 막는다.
            return "—"
        }
    }

    private var priceDisplay: String {
        // v1.1.x: 활성 플랜의 가격 + 기간 (1일권은 일회성 — 기간 접미사 없음)
        //
        // v1.1.7 (2026-09 감사): PaywallView.tierPrice가 v1.1.5에서 받은 수정이 이 화면에는 누락돼 있었다.
        //   상품 미로드 시 USD 상수($29.99 등)를 실가격처럼 노출했는데, 지역 가격은 App Store Connect의
        //   스토어프론트 오버라이드(예: 한국 KRW)라 실제 결제 금액과 통화가 모두 달랐다.
        //   더구나 이 화면은 '이미 결제한 구독자'가 보는 관리 화면이라 오표시의 신뢰 비용이 페이월보다 크다.
        //   → 폴백 상수는 스크린샷 툴링 전용(DEBUG)으로 한정하고 Release에서는 플레이스홀더를 보여준다.
        //   상품이 로드되면 자동 갱신된다.
        func fallback(_ debugValue: String) -> String {
            #if DEBUG
            return debugValue
            #else
            return "—"
            #endif
        }
        switch subscriptionManager.activePlan {
        case .annual:
            if let p = subscriptionManager.annualProduct {
                return "\(p.displayPrice) \("subscription.per_year".localized)"
            }
            return fallback(AppConfig.yearlyPriceFallback)
        case .monthly:
            if let p = subscriptionManager.monthlyProduct {
                return "\(p.displayPrice) \("subscription.per_month".localized)"
            }
            return fallback(AppConfig.monthlyPriceFallback)
        case .dayPass:
            if let p = subscriptionManager.dailyPassProduct {
                return "\(p.displayPrice) \("subscription.day_pass_suffix".localized)"
            }
            return fallback(AppConfig.dailyPassPriceFallback)
        case .none:
            // v2.0.2: 플랜이 없으면 가격도 없다. 연간 상품 가격을 대신 보여주면 결제 중인 금액처럼
            //   읽힌다 — Release에서 가격을 지어내지 않는다는 규칙과 같은 이유다.
            return "—"
        }
    }

    private var renewalLabel: String {
        // v1.1.x: 1일권(비갱신)은 '갱신'이 아니라 '만료'
        // v2.1 (2026-09-22, 전체 점검): 판정은 SubscriptionRenewalPresentation.decide 한 곳 — 자동 갱신을 끈
        //   연·월 구독도 '다음 갱신'이 아니라 '만료'이고, 체험(프로모 중 status가 .active로 강제돼도
        //   introductory 트랜잭션이면 체험)은 '체험 종료'다.
        switch renewalDecision.label {
        case .expires:     return "subscription.expires_label".localized
        case .trialEnds:   return "subscription.trial_ends_label".localized
        case .nextRenewal: return "subscription.next_renewal_label".localized
        case .expiredOn:   return "subscription.expired_on_label".localized
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 갱신/만료 행의 라벨·경고 판정(순수 함수에 현재 상태를 넘긴다).
    private var renewalDecision: SubscriptionRenewalPresentation.Decision {
        SubscriptionRenewalPresentation.decide(
            plan: subscriptionManager.activePlan,
            status: subscriptionManager.status,
            isIntroductoryOffer: subscriptionManager.activeSubscription?.offer?.type == .introductory,
            willAutoRenew: willAutoRenew,
            expiration: subscriptionManager.activeSubscription?.expirationDate,
            now: Date()
        )
    }

    /// 구독 시작일 (1일권은 만료-24h로 역산)
    private var startedDate: Date? {
        if let purchase = subscriptionManager.activeSubscription?.purchaseDate { return purchase }
        if let exp = subscriptionManager.dayPassExpiry {
            return exp.addingTimeInterval(-SubscriptionManager.dayPassDuration)
        }
        return nil
    }

    /// 갱신/만료일 (자동갱신은 expirationDate, 1일권은 앱 계산 만료)
    private var renewalDate: Date? {
        subscriptionManager.activeSubscription?.expirationDate ?? subscriptionManager.dayPassExpiry
    }

    /// v2.1 (2026-09-22, 전체 점검): 현재 자동갱신 트랜잭션의 RenewalInfo를 다시 읽는다.
    private func reloadWillAutoRenew() async {
        let value = await SubscriptionRenewalPresentation.loadWillAutoRenew(for: subscriptionManager.activeSubscription)
        guard !Task.isCancelled else { return }
        willAutoRenew = value
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    /// v2.0 (감사): 1일권 전용 — 24시간 상품이라 날짜만으로는 언제 끝나는지 알 수 없다.
    private func formattedDateTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    // MARK: - 액션

    private func handleRestore() async {
        isRestoring = true
        defer { isRestoring = false }

        await subscriptionManager.restorePurchases()

        // v1.2 (2026-06 정밀): 이미 Pro 상태에서 복원 시 wasProBefore 게이트 때문에
        // 성공/실패 알림이 둘 다 안 뜨던 무피드백 버그 수정 — 복원 후 isPro면 항상 성공,
        // 아니면 실패를 표시한다 (이전 상태 무관).
        // v1.1.4 (2026-06): 무료 프로모 중엔 isPro가 강제 true라, 한 번도 구매 안 한 사용자가 복원 시
        //   거짓 '복원 성공'이 떴다. 프로모 중엔 '진짜' 엔타이틀먼트(hasRealEntitlement)로 결과 판정.
        let restored = PromoConfig.isFreeActive ? subscriptionManager.hasRealEntitlement : subscriptionManager.isPro
        if restored {
            showRestoreSuccessAlert = true
        } else {
            showRestoreErrorAlert = true
        }
    }
}

// MARK: - 갱신/만료 표시 규칙 (v2.1)

/// v2.1 (2026-09-22, 전체 점검): 구독 관리 화면의 '다음 갱신 / 만료 / 체험 종료' 표시 규칙 — 순수 함수(테스트 가능).
///
///   종전 화면은 자동 갱신 여부를 한 번도 읽지 않고 만료일까지의 거리만 봤다:
///   ① 자동 갱신이 켜진 월 구독자가 매달 마지막 7일(연 구독자는 갱신 직전 주) 동안 앰버 "⚠ 7일 이내 만료"를
///      봤다 — 곧 결제될 사람에게 곧 끝난다고 말한 것이다.
///   ② 자동 갱신을 끈 사람은 헤더 "%@에 갱신", 행 '다음 갱신'을 봐서 해지가 실패한 것처럼 읽었다.
///   ③ 7일 체험의 종료일은 언제나 7일 미만이라 항상 앰버였다.
///   → 경고와 앰버는 '자동 갱신이 꺼져 있다고 **확인된**' 연·월 구독의 마지막 7일에만. 모르면(nil) 칠하지 않는다.
enum SubscriptionRenewalPresentation {
    enum DateLabel: Equatable {
        case nextRenewal, trialEnds, expires, expiredOn
    }

    struct Decision: Equatable {
        let label: DateLabel
        /// '7일 이내 만료' 경고 줄 + 날짜 앰버 — 둘은 언제나 같이 켜지고 같이 꺼진다.
        let warnsExpiringSoon: Bool
    }

    static let expiringSoonWindow: TimeInterval = 7 * 86_400
    /// 연간 플랜의 소개 오퍼(무료 체험) 길이.
    static let trialTotalDays = 7

    static func decide(plan: ActivePlan,
                       status: SubscriptionStatus,
                       isIntroductoryOffer: Bool,
                       willAutoRenew: Bool?,
                       expiration: Date?,
                       now: Date) -> Decision {
        // 1일권은 비갱신 — 24h 상품이라 본질적으로 임박, 경고하지 않는다(종전과 같다).
        if plan == .dayPass { return Decision(label: .expires, warnsExpiringSoon: false) }
        switch status {
        case .expired:
            return Decision(label: .expiredOn, warnsExpiringSoon: false)
        case .loading, .notSubscribed:
            return Decision(label: .expires, warnsExpiringSoon: false)
        case .inTrial, .active:
            break
        }
        // 체험: 프로모 중엔 setStatus가 status를 .active로 강제하므로 트랜잭션의 소개 오퍼로도 판별한다.
        //   체험 종료일은 경고색으로 칠하지 않는다(헤더가 이미 남은 일수를 말한다).
        if status.isInTrial || isIntroductoryOffer {
            return Decision(label: .trialEnds, warnsExpiringSoon: false)
        }
        if willAutoRenew == false {
            // 경고는 자동갱신 플랜(연·월)에만 — 플랜을 모르는 상태에서 만료 임박을 단정하지 않는다.
            let isAutoRenewPlan = plan == .annual || plan == .monthly
            let secondsLeft = expiration.map { $0.timeIntervalSince(now) } ?? 0
            return Decision(label: .expires,
                            warnsExpiringSoon: isAutoRenewPlan && secondsLeft > 0 && secondsLeft < expiringSoonWindow)
        }
        // 켜짐(true) 또는 모름(nil): '다음 갱신', 경고 없음 — 확인되지 않은 만료를 경고색으로 말하지 않는다.
        return Decision(label: .nextRenewal, warnsExpiringSoon: false)
    }

    /// 체험 며칠째인지(1…totalDays). daysRemaining = ceil(남은 초 / 86400)이라 체험 직후 7, 마지막 날 1.
    static func trialDayNumber(daysRemaining: Int, totalDays: Int = trialTotalDays) -> Int {
        min(max(totalDays - daysRemaining + 1, 1), totalDays)
    }

    /// 자동갱신 트랜잭션의 RenewalInfo.willAutoRenew. 검증 실패·조회 실패·비갱신 상품이면 nil(모름).
    static func loadWillAutoRenew(for transaction: StoreKit.Transaction?) async -> Bool? {
        guard let transaction, transaction.productType == .autoRenewable else { return nil }
        guard let status = await transaction.subscriptionStatus else { return nil }
        guard case .verified(let renewal) = status.renewalInfo else { return nil }
        return renewal.willAutoRenew
    }
}

// MARK: - String 확장 (localized format helper)

private extension String {
    /// "X of Y" 같은 포맷 — localized 문자열에 변수 삽입.
    ///
    /// v2.0 (2026-09, 전체 감사): `locale`을 넘긴다. 넘기지 않으면 `%#@…@`(stringsdict 복수 규칙)가
    ///   해석되지 않아 "1 days left"처럼 단수/복수가 어긋난다 — 14개 로케일 전부에서 그랬다.
    ///   locale이 있어야 소수점 구분자 같은 로케일 규칙도 함께 적용된다.
    func localizedFormat(_ args: CVarArg...) -> String {
        String(format: self.localized, locale: .current, arguments: args)
    }
}

#Preview {
    NavigationStack {
        SubscriptionView()
            .environmentObject(SubscriptionManager.shared)
    }
}
#endif
