//
//  MeView.swift
//  DiveComputer (iPhone)
//
//  Phase 2 (Pressure Slate): Me 탭 — 제안서 §C-4. ProfileTabView 개편본(레거시는 flag OFF 경로로 보존).
//  변경점: ① 3대 스탯 제거(Today/Logbook 중복 해소 — 아이덴티티만) ② Studio를 '프로젝트
//  라이브러리'로 강등 수용(구 Studio 탭 본체 진입, 데이터·기능 불변) ③ 나머지 설정 그룹·안전
//  배너·계정 삭제 위치(ProfileSettingsView Danger Zone)는 현행 유지.
//  아이덴티티/행 빌더는 ProfileTabView 사본 — Phase 7 레거시 정리 시 단일화.
//

#if os(iOS)

import SwiftUI

struct MeView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @EnvironmentObject var subscriptionManager: SubscriptionManager

    @State private var profilePhoto: UIImage? = nil
    // 2.2 (lane F 리뷰): 아이덴티티 카드의 이름·자격. body에서 UserProfile.load()를 바로 읽으면 다른 화면(다이버 카드·프로필)에서
    //   이름을 바꾸고 돌아와도 이 뷰가 다시 그려질 이유가 없어 옛 이름이 남았다 — onAppear에서 다시 읽어 상태로 둔다.
    @State private var identityProfile = UserProfile.load()

    var body: some View {
        NavigationStack {
            List {
                // 아이덴티티 — 아바타·이름·자격·Pro (스탯 없음)
                Section {
                    identityCard
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }

                // 2.2 (lane F): 다이버 카드 — 자격·다이브 이력을 다이브숍에서 보여 주는 화면(DiverCardView.swift)
                Section {
                    settingsRow(ProfileMenuItem(icon: "person.text.rectangle", label: "diver_card.title".localized, subtitle: "me.diver_card_desc".localized, iconColor: DiveColors.statCyan, destination: AnyView(DiverCardView(viewModel: viewModel))))
                }

                // 프로젝트 라이브러리 (구 Studio 탭 본체 — §C-4)
                Section {
                    NavigationLink {
                        StudioTabView(viewModel: viewModel, embedsNavigationStack: false)
                    } label: {
                        HStack(spacing: DiveSpacing.lg) {
                            Image(systemName: "photo.stack.fill")
                                .font(.body)
                                .foregroundColor(DiveColors.statCyan)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                                Text("me.studio_library".localized)
                                    .font(DiveTypography.Phone.body)
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                Text("me.studio_library_desc".localized)
                                    .font(DiveTypography.Phone.caption)
                                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                            }
                        }
                        .padding(.vertical, DiveSpacing.xs)
                    }
                    .listRowBackground(DiveColors.iphoneCard)
                }

                // Subscription group (Apple guideline 3.1.2 compliance — 현행 유지)
                Section(header: sectionHeaderText("settings.group_subscription".localized)) {
                    settingsRow(ProfileMenuItem(
                        icon: subscriptionMenuIcon,
                        label: "settings.subscription".localized,
                        subtitle: subscriptionMenuSubtitle,
                        iconColor: subscriptionMenuColor,
                        destination: AnyView(SubscriptionView())
                    ))
                }

                // Diving group
                Section(header: sectionHeaderText("settings.group_diving".localized)) {
                    settingsRow(ProfileMenuItem(icon: "water.waves", label: "settings.dive_settings".localized, subtitle: "settings.dive_settings_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(DiveModeSettingsView(vm: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "square.grid.2x2.fill", label: "settings.dive_display_entry".localized, subtitle: "settings.dive_display_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(WatchDisplayConfigView(vm: viewModel))))
                }

                // v2.2 (lane A): 데이터 내보내기·가져오기 — 무료(구독 상태를 읽지 않는다)
                Section(header: sectionHeaderText("settings.group_data".localized)) {
                    settingsRow(ProfileMenuItem(icon: "square.and.arrow.up.on.square", label: "export.entry".localized, subtitle: "export.entry_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(DataExportView(viewModel: viewModel))))
                }

                // Device group
                Section(header: sectionHeaderText("settings.group_device".localized)) {
                    settingsRow(ProfileMenuItem(icon: "applewatch", label: "settings.watch".localized, subtitle: "settings.watch_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(WatchSettingsView(vm: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "gearshape.fill", label: "settings.general".localized, subtitle: "settings.general_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(GeneralSettingsView(vm: viewModel))))
                }

                // Personal group
                Section(header: sectionHeaderText("settings.group_other".localized)) {
                    settingsRow(ProfileMenuItem(icon: "person.fill", label: "settings.profile".localized, subtitle: "settings.profile_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(ProfileSettingsView(vm: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "shield.fill", label: "settings.safety".localized, subtitle: "settings.safety_setting_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(SafetySettingsView(vm: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "envelope.fill", label: "settings.feedback".localized, subtitle: "settings.feedback_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(FeedbackView(viewModel: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "info.circle.fill", label: "settings.app_info".localized, subtitle: "settings.app_info_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(AppInfoView(vm: viewModel))))
                }

                // 안전 고지 재열람 배너 (현행 유지)
                Section {
                    safetyWarningBanner
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            // Datum(2026-09-28, 추가 결정 5 하단 여백): 목록 기본 아래 여백 중 기존 커스텀 탭 바가 덮던 몫은 시스템 탭 바에서
            //   빈 띠로 드러난다 — 시스템 탭 바일 때만 아래 내용 여백을 줄인다(TabBarBottomClearance). 끄면 덧대지 않는다.
            .modifier(TabBarListBottomMargin(systemTabBar: UIRenewal.usesSystemTabBar))
            .scrollContentBackground(.hidden)
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("tab.me".localized))
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                // v2.1 (2026-09-22, 전체 점검): 사진이 없으면 nil을 **대입**한다. 종전에는 else가 없어
                //   프로필에서 사진을 지우고 돌아와도 @State에 남은 옛 이미지가 앱 재시작 전까지 계속 그려졌다
                //   — 사용자에게는 삭제가 실패한 것으로 읽힌다.
                profilePhoto = UserProfile.loadProfilePhoto().flatMap(UIImage.init(data:))
                identityProfile = UserProfile.load()
            }
        }
    }

    // MARK: - Identity (스탯 없는 아이덴티티 카드 — §C-4)

    private var identityCard: some View {
        let profile = identityProfile
        return HStack(spacing: DiveSpacing.lg) {
            avatarView(profile)
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Text(profile.diverName.isEmpty ? "profile.header".localized : profile.diverName)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // v2.1 (2026-09-22, 전체 점검): 한 줄에 다 들어가지 않으면 배지를 두 줄로 쌓는다.
                //   구독 게이트 앱이라 Pro 배지는 사실상 항상 떠 있고, 그 옆에서 lineLimit(1)이
                //   가장 흔한 자격인 'PADI · Advanced Open Water'를 'PADI · Advanced Op…'로 잘랐다(402pt 기준
                //   글자에 남는 폭 약 135pt, 문자열 167pt). 둘 다 안 맞으면 마지막 VStack이 폭을 받아 줄바꿈한다.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DiveSpacing.xs) {
                        certBadge(profile)
                        proBadge
                    }
                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        certBadge(profile)
                        proBadge
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .premiumCard(.large)
        .padding(.top, DiveSpacing.sm)
    }

    private func avatarView(_ profile: UserProfile) -> some View {
        ZStack {
            if let photo = profilePhoto {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
            } else {
                Circle()
                    .fill(DiveColors.statCyan.opacity(0.16))
                    .frame(width: 64, height: 64)
                if profile.diverName.isEmpty {
                    Image(systemName: "person.fill")
                        .font(DiveTypography.Phone.primaryValue)
                        .foregroundColor(DiveColors.statCyan)
                } else {
                    Text(initials(profile.diverName))
                        .font(DiveTypography.Phone.primaryValue)
                        .foregroundColor(DiveColors.statCyan)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// v2.1 (2026-09-22, 전체 점검): 배지 문구 — 등급은 저장값(영문 tag)이 아니라 피커와 같은 번역 이름으로.
    static func certBadgeText(agency: String, storedLevel: String) -> String? {
        let level = storedLevel.isEmpty ? "" : UserProfile.certLevelDisplayName(forStoredTag: storedLevel)
        let parts = [agency, level].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func certBadge(_ profile: UserProfile) -> some View {
        if let text = Self.certBadgeText(agency: profile.certAgency, storedLevel: profile.certLevel) {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(DiveColors.statCyan)
                // v2.1 (전체 점검): lineLimit(1) 제거 — 폭이 모자라면 잘리지 않고 줄바꿈한다(위 ViewThatFits).
                Text(text)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DiveTypography.Phone.caption)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(Capsule().fill(DiveColors.statCyan.opacity(0.12)))
        }
    }

    @ViewBuilder
    private var proBadge: some View {
        switch subscriptionManager.status {
        case .active, .inTrial:
            HStack(spacing: DiveSpacing.xs) {
                // Datum(2026-09-28, §1.3): 초록 왕관·알약 → 중립 칩(DatumStatusInk). 플래그 OFF는 종전 초록 그대로.
                Image(systemName: "crown.fill")
                    .foregroundColor(DatumStatusInk.proBadgeGlyph(datum: UIRenewal.datumSurfaces))
                Text("Pro")
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .font(DiveTypography.Phone.caption)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(Capsule().fill(DatumStatusInk.proBadgeFill(datum: UIRenewal.datumSurfaces)))
        default:
            EmptyView()
        }
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init)
        return letters.joined().uppercased()
    }

    // MARK: - Rows / banner (ProfileTabView 사본)

    private func sectionHeaderText(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .textCase(nil)
    }

    private func settingsRow(_ item: ProfileMenuItem) -> some View {
        NavigationLink(destination: item.destination) {
            HStack(spacing: DiveSpacing.lg) {
                Image(systemName: item.icon)
                    .font(.body)
                    .foregroundColor(item.iconColor)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(item.label)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    if !item.subtitle.isEmpty {
                        // v2.1 (2026-09-22, 전체 점검): lineLimit(2) 제거 — 구독 행의 프로모 문구
                        //   (subscription.status_promo_desc)가 긴 로케일·큰 글자 크기에서 잘리지 않고 줄바꿈하게.
                        Text(item.subtitle)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, DiveSpacing.xs)
        }
        .listRowBackground(DiveColors.iphoneCard)
    }

    private var safetyWarningBanner: some View {
        HStack(alignment: .top, spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(DiveColors.statRose.opacity(0.1))
                    .frame(width: 32, height: 32)
                Image(systemName: "shield.fill")
                    .font(.caption)
                    .foregroundColor(DiveColors.statRose)
            }
            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text("settings.safety_title".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.statRose)
                Text("settings.safety_desc".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineSpacing(DiveSpacing.xxs)
            }
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.statRose.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DiveColors.statRose.opacity(0.1), lineWidth: 1)
        )
        .padding(.top, DiveSpacing.lg)
    }

    // MARK: - Subscription menu display (ProfileTabView 사본)

    /// v2.1 (2026-09-22, 전체 점검): 무료 프로모 중 구매 기록이 없는 사용자.
    ///   setStatus가 프로모 동안 모두를 .active로 강제하므로 status만 보면 '구독 중'과 구별되지 않는다.
    ///   이 행은 모두에게 '활성 · 구독 관리'라고 말했는데, 탭하면 열리는 SubscriptionView는 v2.0.2부터
    ///   "무료 프로모션 — 구독이 없습니다"라고 말하고 관리 행을 숨긴다 — 같은 게이트(hasPaidPlan)로 맞춘다.
    ///   (실제 연·월 결제자는 오프라인 유예 중에도 activePlan을 들고 있어 hasPaidPlan이 참이다.)
    static func isPromoWithoutPlan(status: SubscriptionStatus, promoActive: Bool, hasPaidPlan: Bool) -> Bool {
        status == .active && promoActive && !hasPaidPlan
    }

    static func subscriptionMenuIcon(status: SubscriptionStatus, promoActive: Bool, hasPaidPlan: Bool) -> String {
        if isPromoWithoutPlan(status: status, promoActive: promoActive, hasPaidPlan: hasPaidPlan) { return "gift.fill" }
        switch status {
        case .inTrial: return "gift.fill"
        case .active: return "checkmark.seal.fill"
        case .expired: return "exclamationmark.circle.fill"
        case .notSubscribed, .loading: return "crown.fill"
        }
    }

    static func subscriptionMenuSubtitleKey(status: SubscriptionStatus, promoActive: Bool, hasPaidPlan: Bool) -> String {
        if isPromoWithoutPlan(status: status, promoActive: promoActive, hasPaidPlan: hasPaidPlan) {
            return "subscription.status_promo_desc"   // SubscriptionView 헤더와 같은 문구
        }
        switch status {
        case .loading: return "settings.subscription_loading"
        case .inTrial: return "settings.subscription_trial_subtitle"
        case .active: return "settings.subscription_active_subtitle"
        case .expired: return "settings.subscription_expired_subtitle"
        case .notSubscribed: return "settings.subscription_none_subtitle"
        }
    }

    private var subscriptionMenuIcon: String {
        Self.subscriptionMenuIcon(status: subscriptionManager.status,
                                  promoActive: PromoConfig.isFreeActive,
                                  hasPaidPlan: subscriptionManager.hasPaidPlan)
    }

    /// Datum(2026-09-28, §1.3): 초록 선물 상자·인증 아이콘 → 중립, 만료 빨강 → 액센트(할 일 — 상태색 아님), 로딩·미구독 → 중립.
    ///   표는 DatumStatusInk.subscriptionRole 한 곳이고 구독 화면 헤더와 같이 쓴다(플래그 OFF는 종전 값).
    private var subscriptionMenuColor: Color {
        DatumStatusInk.subscriptionRowIcon(subscriptionManager.status, datum: UIRenewal.datumSurfaces)
    }

    private var subscriptionMenuSubtitle: String {
        let key = Self.subscriptionMenuSubtitleKey(status: subscriptionManager.status,
                                                   promoActive: PromoConfig.isFreeActive,
                                                   hasPaidPlan: subscriptionManager.hasPaidPlan)
        if case .inTrial(let daysRemaining) = subscriptionManager.status {
            return String(format: key.localized, locale: .current, daysRemaining)   // v2.1: 복수형(.stringsdict)은 locale이 있어야 풀린다
        }
        return key.localized
    }
}

#endif
