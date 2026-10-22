//
//  AIAnalyticsTabView.swift
//  DiveComputer
//
//  AI Analytics view — DiveCore Design
//  Accessible via navigation from Home hero score card
//

import SwiftUI

struct AIAnalyticsTabView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 만료 상태에서 '모든 로그 분석' 탭 시 페이월 시트로 라우팅.
    @State private var showExpiredPaywall = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xxl) {
                    subtitleView
                    AIAnalyticsDashboard(viewModel: viewModel)
                    if !viewModel.diveReports.isEmpty {
                        scoreHistorySection
                    }
                    allReportsSection
                }
                .padding(.horizontal, DiveSpacing.xxl)
                .padding(.vertical, DiveSpacing.lg)
            }
            .refreshable {
                // v1.2 P2: 당겨서 새로고침 — 기존 클라우드 동기화 경로 재사용
                await viewModel.prepareCloudSync()
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("report.ai_performance".localized))
            .navigationBarTitleDisplayMode(.large)
            // v1.2 (2026-06 실사용 잔여): 만료 시 닫을 수 있는 페이월 시트 (onClose 주입 = 시트 모드)
            .sheet(isPresented: $showExpiredPaywall) {
                PaywallView(subscriptionManager: SubscriptionManager.shared,
                            onClose: { showExpiredPaywall = false })
            }
        }
    }

    // MARK: - Subtitle

    private var subtitleView: some View {
        Text("report.ai_subtitle".localized)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Score History

    private var scoreHistorySection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            SectionHeader(icon: "chart.bar.fill", title: "report.score_history".localized)
                .padding(.horizontal, DiveSpacing.xxs)

            scoreTrendChart
        }
    }

    private var scoreTrendChart: some View {
        let recentReports = Array(viewModel.diveReports.prefix(10).reversed())
        // v1.2 (2026-06 UX): 같은 날 2회 이상 다이빙한 날짜 집합 — X축 라벨에 시간(HH:mm) 병기 판단
        // 2.2 (lane timezone): 리포트마다 짝 로그의 현지 시간대 — 같은 날 판정도 막대 라벨도 그 시계로.
        let zones = Dictionary(recentReports.map { ($0.id, viewModel.displayTimeZone(for: $0)) }, uniquingKeysWith: { a, _ in a })
        let duplicateDays = ChartDayDisambiguator.duplicateDays(in: recentReports, zone: { zones[$0.id] ?? .current })

        return VStack(spacing: DiveSpacing.sm) {
            HStack(alignment: .bottom, spacing: DiveSpacing.xs + DiveSpacing.xxs) {
                ForEach(recentReports) { report in
                    // v2 polish: 막대별 다색 숫자 제거 — 점수는 이미 색으로 인코딩되고 VoiceOver 라벨에 노출됨.
                    //   트렌드는 높이/색으로 한눈에 읽히게 하고 숫자 나열 소음을 제거.
                    VStack(spacing: DiveSpacing.xs) {
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro)
                            .fill(DiveColors.scoreColor(for: report.diveScore))
                            .frame(height: max(CGFloat(report.diveScore) * 0.8, 8))

                        // v1.2 (2026-06 UX): 같은 날 복수 다이빙이면 시간(HH:mm) 병기 — 동일 날짜 막대 구분
                        let zone = zones[report.id] ?? .current
                        Text(duplicateDays.contains(ChartDayDisambiguator.dayKey(report.diveDate, in: zone))
                             ? DiveLocalTime.monthDay(report.diveDate, in: zone) + " " + DiveLocalTime.clock24(report.diveDate, in: zone)
                             : DiveLocalTime.monthDay(report.diveDate, in: zone))
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(maxWidth: .infinity)
                    // v1.2 (2026-06 UX): 데이터 포인트별 VoiceOver — 날짜·시각, 점수, 최대수심, 다이빙 시간
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(String(format: "a11y.chart_point".localized,
                                                    DiveLocalTime.format(report.diveDate, .dateTime.month().day().hour().minute(),
                                                                         in: zones[report.id] ?? .current),
                                                    report.diveScore,
                                                    UnitConversion.formatDepth(report.maxDepth, unit: viewModel.settings.depthUnit),
                                                    Int(report.duration / 60))))
                }
            }
            .frame(height: 120)
            // v1.2 (2026-06 UX): 이전엔 VoiceOver 완전 무음 — 차트 요약 라벨 + 막대별 데이터 포인트 탐색 허용
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("a11y.trend_chart".localized))
            .glassCard(padding: DiveSpacing.lg)
            .cardAccent(DiveColors.statCyan)
        }
    }

    // MARK: - All Reports

    private var allReportsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            HStack {
                SectionHeader(icon: "doc.text.fill", title: "report.all_reports".localized)
                Spacer()
                NavigationLink {
                    DiveReportListView(viewModel: viewModel)
                } label: {
                    HStack(spacing: DiveSpacing.xxs) {
                        Text("home.view_all_data".localized)
                            .font(DiveTypography.Phone.caption)
                        Image(systemName: "chevron.right")
                            .font(DiveTypography.Phone.microLabel)
                    }
                    .foregroundColor(DiveColors.statCyan)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, DiveSpacing.xxs)

            if viewModel.diveReports.isEmpty {
                Group {
                    if viewModel.isGeneratingReport {
                        // v1.2 P2: 분석 진행 중 — 공용 로딩 상태 뷰 채택
                        LoadingStateView(message: "report.analyzing".localized)
                    } else {
                        // v1.2 P2: 공용 빈 상태 뷰 채택 — 로그가 있으면 "모든 로그 분석하기" 액션 노출
                        EmptyStateView(
                            icon: "chart.bar.doc.horizontal",
                            title: "report.empty.no_data".localized,
                            message: "report.empty.auto_analyze".localized,
                            actionTitle: viewModel.logsNeedingReportCount == 0 ? nil : "report.analyze_all".localized,
                            // v1.2 (2026-06 실사용 잔여): .expired는 생성 대신 페이월 라우팅 (뷰모델에도 동일 가드).
                            // v2.2 (§13): 권한 게이트 — 구매 이력 없는 기본 보관함 사용자 포함.
                            action: viewModel.logsNeedingReportCount == 0 ? nil : {
                                if !SubscriptionManager.shared.allows(.aiReportGeneration) {
                                    showExpiredPaywall = true
                                } else {
                                    viewModel.generateMissingReports()
                                }
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity)
                .glassCard(padding: DiveSpacing.xxl)
            } else {
                VStack(spacing: DiveSpacing.md) {
                    ForEach(viewModel.diveReports.prefix(3)) { report in
                        NavigationLink {
                            DiveReportDetailView(report: report, depthUnit: viewModel.settings.depthUnit,
                                                 timeZone: viewModel.displayTimeZone(for: report))
                        } label: {
                            reportMiniCard(report)
                        }
                        .pressAnimation()
                    }
                }
            }
        }
    }

    private func reportMiniCard(_ report: DiveReport) -> some View {
        HStack(spacing: DiveSpacing.lg) {
            ZStack {
                Circle()
                    .stroke(DiveColors.scoreColor(for: report.diveScore), lineWidth: 4)
                    .frame(width: 50, height: 50)
                Text("\(report.diveScore)")
                    .font(DiveTypography.Phone.statValue.monospacedDigit())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .foregroundColor(DiveColors.scoreColor(for: report.diveScore))
            }
            // v2.0 (감사): 등급이 색으로만 전달되던 링 — VoiceOver 등급 라벨을 붙인다.
            // v2.1 (2026-09-23, 오너 지시): 등급 기호(●▲◆✕)는 앱 전체에서 뺐다(DiveScoreLabel 주석).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: "a11y.dive_score".localized, report.diveScore)
                                     + ", " + DiveScoreLabel.label(for: report.diveScore)))

            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(DiveLocalTime.yearMonthDay(report.diveDate, in: viewModel.displayTimeZone(for: report)))
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)

                HStack(spacing: DiveSpacing.sm) {
                    Text(UnitConversion.formatDepth(report.maxDepth, unit: viewModel.settings.depthUnit))
                        .font(DiveTypography.Phone.caption.monospacedDigit())
                        .foregroundColor(DiveColors.statCyan)
                    Text("·")
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Text("\(Int(report.duration / 60)) \("unit.min".localized)")
                        .font(DiveTypography.Phone.caption.monospacedDigit())
                        .foregroundColor(DiveColors.statBlue)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .glassCard()
    }
}

#Preview {
    AIAnalyticsTabView(viewModel: iPhoneDiveViewModel())
}
