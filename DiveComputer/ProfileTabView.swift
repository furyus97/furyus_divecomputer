//
//  ProfileTabView.swift
//  DiveComputer
//
//  Settings tab — DiveCore Design
//  Profile header + settings navigation groups
//

import SwiftUI

struct ProfileTabView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @EnvironmentObject var subscriptionManager: SubscriptionManager

    @State private var profilePhoto: UIImage? = nil

    var body: some View {
        NavigationStack {
            // P1: 커스텀 VStack 행 → 네이티브 insetGrouped List 섹션 (iOS Settings 패턴).
            // 헤더(아바타+이름+3색 스탯 카드)와 안전 배너는 listRowBackground(.clear)+listRowInsets(EdgeInsets())로
            // 기존 비주얼을 그대로 보존한 채 List 안의 Section으로 포함.
            List {
                // Profile Header — 비주얼 보존용 투명 행
                Section {
                    profileHeaderView
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }

                // Subscription group (Apple guideline 3.1.2 compliance)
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
                    // v1.1.4 (2026-06): 워치 다이브 화면 커스텀을 Profile 허브에서 '직접' 진입.
                    //   기존엔 설정→워치→화면구성 카드(3단계 깊이)라 사용자가 이 핵심 기능을 못 찾았음.
                    //   다이빙 그룹에 눈에 띄는 행으로 노출(같은 WatchDisplayConfigView). 발견성 개선.
                    settingsRow(ProfileMenuItem(icon: "square.grid.2x2.fill", label: "settings.dive_display_entry".localized, subtitle: "settings.dive_display_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(WatchDisplayConfigView(vm: viewModel))))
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
                    // v4.0.4: 피드백 메뉴 — 사용자가 직접 버그/요청 보낼 수 있음
                    settingsRow(ProfileMenuItem(icon: "envelope.fill", label: "settings.feedback".localized, subtitle: "settings.feedback_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(FeedbackView(viewModel: viewModel))))
                    settingsRow(ProfileMenuItem(icon: "info.circle.fill", label: "settings.app_info".localized, subtitle: "settings.app_info_desc".localized, iconColor: DiveColors.iphoneLabelSecondary, destination: AnyView(AppInfoView(vm: viewModel))))
                }

                // v4.0.5 (May 6): 계정 삭제는 ProfileSettingsView 안으로 이동 (사용자 피드백)
                // Safety warning — 비주얼 보존용 투명 행
                Section {
                    safetyWarningBanner
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("profile.header".localized))
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                if let data = UserProfile.loadProfilePhoto(), let img = UIImage(data: data) {
                    profilePhoto = img
                }
            }
        }
    }

    /// 섹션 헤더 — sentence case 토큰 타이포 (List Section header 용)
    private func sectionHeaderText(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
    }

    // MARK: - Profile Header

    private var profileHeaderView: some View {
        // v1.1.4 (2026-07 프리미엄 리디자인): 다이버 Identity 히어로 카드 — 아바타 + 이름 + 자격(PADI/등급)·Pro 배지
        //   + 큰 숫자 3-스탯(총 다이빙·시간·최대수심). Apple Fitness "You"/Health 프로필 톤.
        let profile = UserProfile.load()
        return VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            // Identity row — 아바타 + 이름 + 배지
            HStack(spacing: DiveSpacing.lg) {
                avatarView(profile)

                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    Text(profile.diverName.isEmpty ? "profile.header".localized : profile.diverName)
                        .font(DiveTypography.Phone.sectionTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    // 자격·Pro 배지 (실제 UserProfile.certAgency/certLevel + 구독 상태)
                    HStack(spacing: DiveSpacing.xs) {
                        certBadge(profile)
                        proBadge
                    }
                }
                Spacer(minLength: 0)
            }

            Divider()
                .overlay(DiveColors.iphoneCardBorder)

            // Core stats — 큰 숫자 3-스탯 (총 다이빙·시간·최대수심)
            HStack(spacing: 0) {
                profileStat(
                    number: "\(viewModel.totalDives)",
                    unit: nil,
                    label: "home.total_dives_label".localized
                )
                statDividerV()
                profileStat(
                    number: formatTotalTimeNumber(),
                    unit: formatTotalTimeUnit(),
                    label: "home.total_time_label".localized
                )
                statDividerV()
                profileStat(
                    number: formatMaxDepthNumber(),
                    unit: viewModel.settings.depthUnit.symbol,
                    label: "stats.scuba_max_depth".localized
                )
            }
            // P2: 3색 스탯 트리오를 하나의 접근성 요소로 묶고 음성 라벨 부여
            .accessibilityElement(children: .combine)
            .accessibilityLabel(statsAccessibilityLabel)

            // v1.1.4 (2026-07 리뷰): 유용 통계 서피싱 — 평균 점수 / SAC / 수온 (빈 공간 축소, Apple Fitness 톤).
            //   2차 지표라 크기를 낮춰(secondaryValue) 상단 3스탯(주 지표)과 위계 구분.
            if !viewModel.logs.isEmpty {
                HStack(spacing: 0) {
                    profileSubStat(number: avgScoreText, unit: "", label: "report.trend.avg_score".localized)
                    statDividerV(height: DiveSpacing.xxxl)
                    profileSubStat(number: avgSACText, unit: "L/\("unit.min".localized)", label: "home.avg_sac_label".localized)
                    statDividerV(height: DiveSpacing.xxxl)
                    profileSubStat(number: avgTempText, unit: tempUnitSymbol, label: "home.avg_temp_label".localized)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(subStatsAccessibilityLabel)
            }
        }
        .premiumCard(.large)
        // v1.1.5 (2026-07, 실기기 피드백): EdgeInsets() 행은 grouped 섹션 콘텐츠 폭을 이미 꽉 채운다.
        //   여기에 .horizontal 패딩(xl)을 더 주면 설정 행(listRowBackground 폭)보다 좌우로 20pt씩 더 들어가
        //   히어로 카드만 좁아 보였음 → 수평 패딩 제거로 아래 행들과 폭 일치.
        .padding(.top, DiveSpacing.sm)
    }

    /// 아바타 — 사진 있으면 사진, 없으면 이니셜(Apple Contacts 톤), 이름도 없으면 person 글리프.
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

    /// 자격 배지 — 사용자가 실제 입력한 자격(UserProfile.certAgency/certLevel)만 표시.
    ///   둘 다 비어 있으면 배지를 숨긴다(placeholder 자격 조작 금지).
    @ViewBuilder
    private func certBadge(_ profile: UserProfile) -> some View {
        let agency = profile.certAgency
        let level = profile.certLevel
        if !agency.isEmpty || !level.isEmpty {
            let text = [agency, level].filter { !$0.isEmpty }.joined(separator: " · ")
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(DiveColors.statCyan)
                Text(text)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineLimit(1)
            }
            .font(DiveTypography.Phone.caption)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(Capsule().fill(DiveColors.statCyan.opacity(0.12)))
        }
    }

    /// Pro 배지 — 실제 구독(활성/체험) 상태에서만 노출. good-state 그린(statEmerald).
    @ViewBuilder
    private var proBadge: some View {
        switch subscriptionManager.status {
        case .active, .inTrial:
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "crown.fill")
                    .foregroundColor(DiveColors.statEmerald)
                Text("Pro")
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .font(DiveTypography.Phone.caption)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(Capsule().fill(DiveColors.statEmerald.opacity(0.14)))
        default:
            EmptyView()
        }
    }

    /// 아바타 이니셜 (최대 2자)
    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init)
        return letters.joined().uppercased()
    }

    /// 세로 구분선 — 각 스탯 행 높이에 맞춰 광학적으로 인셋되도록 높이를 매개변수화.
    ///   주 지표(metricNumber) 행은 기본 40, 작은 서브스탯(secondaryValue) 행은 더 짧게.
    private func statDividerV(height: CGFloat = 40) -> some View {
        Rectangle()
            .fill(DiveColors.iphoneCardBorder)
            .frame(width: 1, height: height)
    }

    /// 2차 통계 셀 — 주 지표(profileStat)보다 작게(secondaryValue) 위계 구분.
    private func profileSubStat(number: String, unit: String, label: String) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.xxs) {
                Text(number)
                    .font(DiveTypography.Phone.secondaryValue)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(DiveTypography.Phone.unitSmall)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Average stats (서피싱)

    private var tempUnitSymbol: String { viewModel.settings.temperatureUnit == .fahrenheit ? "°F" : "°C" }

    private var avgScoreText: String {
        // P1 재검증: 합성 리포트 평균 제외(DiveReportPolicy).
        let reports = DiveReportPolicy.scoringReports(viewModel.logs.compactMap { viewModel.report(for: $0) })
        guard !reports.isEmpty else { return "—" }
        return "\(reports.reduce(0) { $0 + $1.diveScore } / reports.count)"
    }

    private var avgSACText: String {
        let sacs = viewModel.diveReports.flatMap(\.sacProfiles).map(\.estimatedSAC)
        guard !sacs.isEmpty else { return "—" }
        // v1.1.5 (2026-07): 로케일 인지 소수 구분자 — 같은 프로필의 최대수심(formatDepth)과 표기 통일.
        return UnitConversion.decimal(sacs.reduce(0, +) / Double(sacs.count))
    }

    private var avgTempText: String {
        let temps = viewModel.logs.compactMap(\.waterTempAvg)
        guard !temps.isEmpty else { return "—" }
        let avgC = temps.reduce(0, +) / Double(temps.count)
        let value = viewModel.settings.temperatureUnit == .fahrenheit
            ? UnitConversion.celsiusToFahrenheit(avgC) : avgC
        return String(format: "%.0f", value)
    }

    private var subStatsAccessibilityLabel: Text {
        Text("\("report.trend.avg_score".localized) \(avgScoreText), \("home.avg_sac_label".localized) \(avgSACText), \("home.avg_temp_label".localized) \(avgTempText)\(tempUnitSymbol)")
    }

    /// P2: 3-stat 트리오 VoiceOver 라벨 (기존 로컬라이즈 키 재사용)
    private var statsAccessibilityLabel: String {
        let dives = "\("home.total_dives_label".localized): \(viewModel.totalDives)"
        let depth = "\("stats.scuba_max_depth".localized): \(formatMaxDepthNumber())\(viewModel.settings.depthUnit.symbol)"
        let time = "\("home.total_time_label".localized): \(formatTotalTimeNumber())\(formatTotalTimeUnit())"
        return "\(dives), \(depth), \(time)"
    }

    /// 숫자 + 단위 분리형 프로필 스탯 셀
    /// v1.1.4 (2026-07 프리미엄 리디자인): 큰 숫자(metricNumber) + 작은 단위(unitSmall), 색상 절제
    ///   (statCyan → labelPrimary — 큰 숫자는 흰/검, 색은 상태에만). Apple Health 프로필 톤.
    private func profileStat(number: String, unit: String?, label: String) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            MetricValue(value: number, unit: unit ?? "",
                        valueFont: DiveTypography.Phone.metricNumber,
                        unitFont: DiveTypography.Phone.unitSmall,
                        valueColor: DiveColors.iphoneLabelPrimary)
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Settings Row

    /// P1: 네이티브 insetGrouped List 행. 카드 배경/테두리/쉐브론은 List가 제공하므로 제거.
    /// 비주얼 디톡스: 컬러 아이콘 박스 제거 → 평면 글리프. 일반 행 아이콘은 중립색(iphoneLabelSecondary),
    /// 구독 행만 상태색(subscriptionMenuColor)을 유지해 유일한 의미 있는 컬러 글리프로 남김.
    private func settingsRow(_ item: ProfileMenuItem) -> some View {
        NavigationLink(destination: item.destination) {
            HStack(spacing: DiveSpacing.lg) {
                // 아이콘 — 박스 제거, 평면 글리프 (컬러는 item.iconColor로 유지: 일반 행은 중립, 구독 행은 상태색)
                Image(systemName: item.icon)
                    .font(.body)
                    .foregroundColor(item.iconColor)
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(item.label)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, DiveSpacing.xs)
        }
        .listRowBackground(DiveColors.iphoneCard)
    }

    // MARK: - Safety Warning Banner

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
                // v5 r (2026-05-29): 안전 고지는 흐리게 처리 금지 — 알파 제거 + 명확한 본문색/굵기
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
        // v1.1.5 (2026-07): 히어로 카드와 동일 — EdgeInsets() 행은 섹션 콘텐츠 폭을 이미 채우므로
        //   추가 수평 패딩 제거로 아래 설정 행들과 폭 일치.
        .padding(.top, DiveSpacing.lg)
    }

    // MARK: - Subscription Menu Dynamic Display

    private var subscriptionMenuIcon: String {
        switch subscriptionManager.status {
        case .inTrial: return "gift.fill"
        case .active: return "checkmark.seal.fill"
        case .expired: return "exclamationmark.circle.fill"
        case .notSubscribed, .loading: return "crown.fill"
        }
    }

    private var subscriptionMenuColor: Color {
        switch subscriptionManager.status {
        case .inTrial: return DiveColors.statEmerald
        case .active: return DiveColors.statEmerald
        case .expired: return DiveColors.statRose
        case .notSubscribed, .loading: return DiveColors.statAmber
        }
    }

    private var subscriptionMenuSubtitle: String {
        switch subscriptionManager.status {
        case .loading:
            return "settings.subscription_loading".localized
        case .inTrial(let daysRemaining):
            return String(format: "settings.subscription_trial_subtitle".localized, locale: .current, daysRemaining)
        case .active:
            return "settings.subscription_active_subtitle".localized
        case .expired:
            return "settings.subscription_expired_subtitle".localized
        case .notSubscribed:
            return "settings.subscription_none_subtitle".localized
        }
    }

    // MARK: - Helpers

    /// 깊이 통계는 스쿠버 로그만 — 프리다이브가 최대 수심을 왜곡하지 않게(홈/로그북과 일관).
    private var scubaLogsForDepth: [DiveLog] {
        viewModel.logs.filter { ($0.diveMode ?? .scuba) != .freedive }
    }


    /// 숫자만 (단위 분리용)
    private func formatMaxDepthNumber() -> String {
        let max = scubaLogsForDepth.max(by: { $0.maxDepth < $1.maxDepth })?.maxDepth ?? 0
        // v5 r (2026-05-29): 피트 단위 반영
        return UnitConversion.formatDepth(max, unit: viewModel.settings.depthUnit, fractionDigits: 0, withSymbol: false)
    }


    /// 시간 숫자만 (단위 분리용)
    private func formatTotalTimeNumber() -> String {
        let seconds = viewModel.totalDiveTime
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        if hours > 0 { return "\(hours)" }
        return "\(minutes)"
    }

    /// 시간 단위만 (단위 분리용)
    /// v2.0: "h"/"m" 하드코딩 제거. 이 값은 최대 수심과 **같은 행·같은 서체**로 나란히 렌더되므로
    ///   분을 "m"으로 쓰면 1시간 미만 사용자에게 "45 m"(=45분)과 "18.5 m"(=18.5미터)가 구분선
    ///   하나를 사이에 두고 같이 뜬다 — CLAUDE.md가 못박은 `unit.minute`는 "min"이지 "m"이 아니다.
    ///   영문 하드코딩이라 한국어/일본어 UI에서도 'h'/'m'만 영어로 튀던 문제도 함께 해소된다.
    private func formatTotalTimeUnit() -> String {
        let seconds = viewModel.totalDiveTime
        let hours = Int(seconds) / 3600
        if hours > 0 { return "unit.hour_short".localized }
        return "unit.minute".localized
    }
}

// MARK: - Profile Menu Item Model

struct ProfileMenuItem: Identifiable {
    let id = UUID()
    let icon: String
    let label: String
    let subtitle: String
    let iconColor: Color
    let destination: AnyView
}


#Preview {
    ProfileTabView(viewModel: iPhoneDiveViewModel())
}
