//
//  DiveReportView.swift
//  DiveComputer
//
//  AI 다이빙 퍼포먼스 리포트 뷰 (iPhone)
//  다이빙 종료 후 Watch에서 전송된 1Hz 데이터를 분석하여 표시
//

import SwiftUI

// MARK: - Full Report Detail View (전체 리포트 상세 화면)

struct DiveReportDetailView: View {
    let report: DiveReport
    /// v5 r (2026-05-29): 표시 단위 (피트/미터) — 부모(viewModel 보유)에서 주입
    var depthUnit: DepthUnit = .meters
    /// 2.2 (lane timezone): 다이브 시각을 적을 시간대 — 부모가 짝 로그의 현지 시간대를 주입한다
    ///   (`viewModel.displayTimeZone(for:)`). 리포트 자체는 시간대를 모른다. nil이면 이 기기.
    var timeZone: TimeZone? = nil
    @State private var showMethodology = false
    /// 점수 원 지름 — 안의 글자와 같이 Dynamic Type을 따른다(ScoreRingLayout).
    @ScaledMetric(relativeTo: .caption) private var heroRingBase: CGFloat = ScoreRingLayout.heroBaseDiameter

    /// Dive mode — scuba only (v3.0)
    private var inferredMode: DiveMode { .scuba }
    private var modeAccentColor: Color { inferredMode.primaryColor }

    /// P1 재검증: 정책 단일 소스(DiveReportPolicy) — 무플래그 전면 적용.
    private var hideMeasuredOnlySections: Bool { DiveReportPolicy.isSynthetic(report) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: DiveSpacing.xl) {
                // P1-4: 합성 리포트(depthProfile==nil)는 랜덤/합성 기반 항목 전부 숨김 —
                //   score·breakdown·HR·risk·stress·SAC·comparison·recommendation.
                //   허용: 원본 로그의 사실 값(최대수심·시간)과 'summary-only' 안내만.
                if hideMeasuredOnlySections {
                    syntheticReportBanner
                } else {
                    // ── 점수 히어로 ──
                    scoreHero

                    // ── 점수 분해 (XAI) ──
                    if !report.scoreBreakdown.isEmpty {
                        scoreBreakdownCard
                    }

                    // ── AI 요약 ──
                    summaryCard
                }

                // ── 주요 지표 ──
                metricsCard

                // ── 수심 프로파일 + 스트레스 ──
                if !report.riskTimeline.isEmpty && !hideMeasuredOnlySections {
                    depthProfileCard
                }

                // ── Risk Timeline ──
                if !report.riskTimeline.isEmpty && !hideMeasuredOnlySections {
                    riskTimelineCard
                }

                // ── 스트레스 구간 ──
                if !report.stressZones.isEmpty && !hideMeasuredOnlySections {
                    stressZonesCard
                }

                // ── SAC 프로파일 (스쿠버) ──
                if !report.sacProfiles.isEmpty && !hideMeasuredOnlySections {   // P1-4
                    sacProfileCard
                }

                // ── 개인 평균 대비 ── (P1-4: 합성이면 숨김 — SAC/HR 유래 비교치 포함)
                if !hideMeasuredOnlySections {
                    comparisonCard
                }

                // ── 권장사항 ── (P1-4: 합성 유래 권장 숨김)
                if !report.localizedRecommendations.isEmpty && !hideMeasuredOnlySections {
                    recommendationsCard
                }

                // ── 면책 조항 ──
                disclaimerView

                // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
                Spacer(minLength: TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xl, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .padding(.horizontal, DiveSpacing.xl)
            .padding(.top, DiveSpacing.lg)
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("report.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showMethodology) {
            ScoreMethodologySheet()
        }
    }

    // MARK: - Score Hero (Figma: large circular gauge with score)
    private var scoreHero: some View {
        VStack(spacing: DiveSpacing.lg) {
            Button {
                showMethodology = true
            } label: {
                // v2.1 (2026-09-22, 전체 점검): 원은 160pt 고정인데 안의 글자에는 폭 제한이 없었다 — 기본 글자 크기에서도
                //   es `PUNTUACIÓN DE INMERSIÓN`·pt-BR·it 라벨이 테두리를 가로질렀고(App Store 6번 슬롯 캡처에 그대로 찍혀 있다),
                //   큰 글자에서는 모든 언어가 넘쳤다(de XXXL `Ausgezeichne|t`). 원 지름이 글자와 같이 커지고, 글자는 원에
                //   내접하는 폭 안에서 줄바꿈한다. 수치는 ScoreRingLayout 한 곳 — ScoreRingLayoutTests가 고정한다.
                let ring = ScoreRingLayout.heroDiameter(scaled: heroRingBase)
                ZStack {
                    Circle()
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 8)  // v3.5: gray→semantic (다크모드 시인성)
                        .frame(width: ring, height: ring)
                    Circle()
                        .trim(from: 0, to: CGFloat(report.diveScore) / 100)
                        .stroke(scoreColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .frame(width: ring, height: ring)
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: DiveSpacing.xxs) {
                        Text("\(report.diveScore)")
                            .font(DiveTypography.Phone.scoreValue)
                            .foregroundColor(scoreColor)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        Text("report.dive_score".localized)
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(ScoreRingLayout.labelMinimumScale)
                        // v2.1 (2026-09-23, 오너 지시 "점은 지우는 게 좋겠다"): 등급 기호(●▲◆✕)를 뺀다 — 원 안에서 등급
                        //   문구 옆에 떠 있는 점이 장식처럼 읽혔다. 색으로만 전달되지 않는다는 v2.0 감사의 요구는 **문구**가
                        //   그대로 충족한다(Excellent/우수 …). VoiceOver 값도 같은 문구다.
                        Text(DiveScoreLabel.label(for: report.diveScore))
                            .font(DiveTypography.Phone.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(ScoreRingLayout.labelMinimumScale)
                            .foregroundColor(scoreColor)
                            .padding(.top, DiveSpacing.xxs)
                    }
                    .frame(maxWidth: ScoreRingLayout.innerTextWidth(diameter: ring, stroke: 8))
                }
                .frame(width: ring, height: ring)
            }
            .buttonStyle(.plain)
            // P2 VoiceOver: 점수 게이지를 단일 요소로 — 점수 + 등급 음성 안내
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(String(format: "a11y.dive_score".localized, report.diveScore)))
            .accessibilityValue(Text(DiveScoreLabel.label(for: report.diveScore)))

            // v2 polish: 게이지 아래 회색 텍스트 더미 축소 — 탭 힌트 제거(분해 카드의 info 버튼이 유일한 방법론 진입점).
            //   게이지 자체는 여전히 탭 가능(중복 진입 유지, 노출만 정리).
            // v1.2 (2026-06 UX): 점수 오해 방지 보조 라벨 — 통계 지표일 뿐 안전 판정이 아님을 명시
            Text("dive_score.disclaimer".localized)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DiveSpacing.xl)

            Text(DiveLocalTime.dateTime(report.diveDate, date: .long, time: .shortened, in: timeZone ?? .current))
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xxxl)
        .glassCard(padding: 0)
        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(scoreColor.opacity(0.2), lineWidth: 1))
    }

    // MARK: - Score Breakdown Card (XAI: 점수 분해)
    private var scoreBreakdownCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "chart.bar.doc.horizontal", title: "breakdown.title".localized)

            VStack(spacing: DiveSpacing.sm) {
                ForEach(report.scoreBreakdown) { item in
                    switch item.type {
                    case .base:
                        HStack {
                            Text(NSLocalizedString(item.labelKey, comment: ""))
                                .font(DiveTypography.Phone.label)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Spacer()
                            Text("\(item.totalPoints) / 100")
                                .font(DiveTypography.Phone.label)
                                .monospacedDigit()
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                        }
                        Divider()

                    case .penalty:
                        HStack(spacing: DiveSpacing.sm) {
                            Image(systemName: "minus.circle.fill")
                                .font(.caption)
                                .foregroundColor(DiveColors.statAmber)
                            Text(breakdownDescription(item))
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                            Spacer()
                            Text("\(item.totalPoints)")
                                .font(DiveTypography.Phone.label)
                                .monospacedDigit()
                                .foregroundColor(DiveColors.statAmber)
                        }

                    case .bonus:
                        HStack(spacing: DiveSpacing.sm) {
                            Image(systemName: "plus.circle.fill")
                                .font(.caption)
                                .foregroundColor(DiveColors.statEmerald)
                            Text(breakdownDescription(item))
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                            Spacer()
                            Text("+\(item.totalPoints)")
                                .font(DiveTypography.Phone.label)
                                .monospacedDigit()
                                .foregroundColor(DiveColors.statEmerald)
                        }

                    case .total:
                        Divider()
                        HStack {
                            Text(NSLocalizedString(item.labelKey, comment: ""))
                                .font(DiveTypography.Phone.body.weight(.bold))
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Spacer()
                            Text("\(item.totalPoints)")
                                .font(DiveTypography.Phone.primaryValue)
                                .monospacedDigit()
                                .foregroundColor(scoreColor)
                        }
                    }
                }
            }

            // ℹ️ 점수 산정 기준 보기 버튼
            Button {
                showMethodology = true
            } label: {
                HStack(spacing: DiveSpacing.sm) {
                    Image(systemName: "info.circle")
                        .font(.subheadline)
                    Text("breakdown.info_button".localized)
                        .font(DiveTypography.Phone.caption)
                }
                .foregroundColor(modeAccentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.sm)
                .background(modeAccentColor.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            }
        }
        .glassCard()
    }

    /// 분해 항목 설명 텍스트 생성 — 규칙은 ScoreBreakdownText(순수 함수)에 있다.
    private func breakdownDescription(_ item: ScoreBreakdownItem) -> String {
        ScoreBreakdownText.description(for: item)
    }

    // MARK: - Summary Card (Figma: Brain icon + AI analysis text)
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "chart.bar.doc.horizontal", title: "report.ai_analysis".localized)
            Text(report.localizedSummary)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glassCard()
    }

    // MARK: - Metrics Card (Figma: 2x2 grid with large bold values)
    private var metricsCard: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: DiveSpacing.lg) {
            // v2 polish: 무지개 아이콘 색 제거 — 단일 강조는 최대 수심(statCyan)만, 나머지는 중립(secondary).
            //   avg/max HR은 동일 heart.fill 대신 bolt.heart.fill(피크)로 구분해 2x2 대칭 해소.
            metricItem(icon: "arrow.down", label: "report.metric.max_depth".localized, value: UnitConversion.formatDepth(report.maxDepth, unit: depthUnit), color: DiveColors.statCyan)
            metricItem(icon: "clock", label: "report.metric.duration".localized, value: formatDuration(report.duration), color: DiveColors.iphoneLabelSecondary)
            // Phase 3 (원칙 4): 합성 리포트에서 HR을 사실처럼 표시 금지 — 타일 자체를 숨김.
            if !hideMeasuredOnlySections {
                metricItem(icon: "heart.fill", label: "report.metric.avg_hr".localized, value: report.avgHR > 0 ? "\(Int(report.avgHR)) bpm" : "--", color: DiveColors.iphoneLabelSecondary)
                metricItem(icon: "bolt.heart.fill", label: "report.metric.max_hr".localized, value: report.maxHR > 0 ? "\(report.maxHR) bpm" : "--", color: DiveColors.iphoneLabelSecondary)
            }
        }
        .glassCard()
    }

    // MARK: - Synthetic Report Banner (P1-4 — summary-only 안내 + 사실 값만)
    private var syntheticReportBanner: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(alignment: .top, spacing: DiveSpacing.sm) {
                Image(systemName: "doc.plaintext")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Text("provenance.synthetic_report".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DiveSpacing.md)
        .background(DiveColors.iphoneElevated)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func metricItem(icon: String, label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundColor(color)
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            Text(value)
                .font(DiveTypography.Phone.primaryValue)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // P2 VoiceOver: 지표 타일을 라벨+값 단일 요소로 결합
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
    }

    // MARK: - Depth Profile Card (Figma: AreaChart with cyan gradient)
    private var depthProfileCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "chart.xyaxis.line", title: "report.depth_risk_profile".localized)

            DepthRiskProfileChart(
                riskTimeline: report.riskTimeline,
                stressZones: report.stressZones,
                maxDepth: report.maxDepth,
                duration: report.duration,
                lineColor: modeAccentColor,
                depthProfile: report.depthProfile,  // v3.4: 실제 프로필 전달
                depthUnit: depthUnit
            )
            .frame(height: 192)
            // P2 VoiceOver: Canvas 기반 수심 차트는 스크린리더에 무음 → 최대 수심/시간 요약 제공
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("a11y.depth_profile_chart".localized))
            .accessibilityValue(Text(String(format: "a11y.depth_profile_value".localized,
                UnitConversion.formatDepth(report.maxDepth, unit: depthUnit),
                formatDuration(report.duration))))

            // 시간 라벨
            HStack {
                Text("0:00")
                Spacer()
                Text(formatDuration(report.duration))
            }
            .font(DiveTypography.Phone.unitText)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .glassCard()
    }

    // MARK: - Risk Timeline Card
    // v2.1 (2026-09-22, 전체 점검): VoiceOver 요약은 RiskTimelineView 자신이 붙인다(카드 전체를 한 요소로).
    private var riskTimelineCard: some View {
        RiskTimelineView(timeline: report.riskTimeline, stressZones: report.stressZones, duration: report.duration)  // v1.1.2 (2026-06): 실제 다이빙 시간 전달
            .glassCard()
    }

    // MARK: - Stress Zones Card
    private var stressZonesCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "exclamationmark.triangle.fill", title: "report.stress_zones".localized)

            ForEach(report.stressZones) { zone in
                HStack(spacing: DiveSpacing.md) {
                    Circle()
                        .fill(triggerColor(zone.trigger))
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text(triggerLabel(zone.trigger))
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)

                        HStack(spacing: DiveSpacing.sm) {
                            // v5 r: 수심을 사용자 단위(m/ft)로 변환 표시 (모델값은 항상 m)
                            Label(UnitConversion.formatDepth(zone.avgDepth, unit: depthUnit, fractionDigits: 0), systemImage: "arrow.down")
                            Label("\(Int(zone.duration))s", systemImage: "clock")
                            if zone.peakHR > 0 {
                                Label("HR \(zone.peakHR)", systemImage: "heart.fill")
                            }
                        }
                        .font(DiveTypography.Phone.caption)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }

                    Spacer()

                    Text("R\(Int(zone.avgRiskIndex))")
                        .font(DiveTypography.Phone.label)
                        .monospacedDigit()
                        .foregroundColor(triggerColor(zone.trigger))
                        .padding(.horizontal, DiveSpacing.sm)
                        .padding(.vertical, DiveSpacing.xs)
                        .background(triggerColor(zone.trigger).opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                }
                .padding(DiveSpacing.md)
                .background(triggerColor(zone.trigger).opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                // P2 VoiceOver: 스트레스 구간 행을 단일 요소로 — 트리거 + 위험 지수
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(triggerLabel(zone.trigger)))
                .accessibilityValue(Text("\(Int(zone.avgRiskIndex))"))
            }
        }
        .glassCard()
    }

    // MARK: - SAC Profile Card (Figma: horizontal bar chart with gradient bars)
    private var sacProfileCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "wind", title: "report.air_consumption".localized)

            VStack(spacing: DiveSpacing.sm) {
                ForEach(report.sacProfiles) { profile in
                    HStack(spacing: DiveSpacing.sm) {
                        // v2.0 (감사): rawValue(영속 키, 항상 미터)가 아니라 사용자 단위 라벨.
                        Text(profile.depthBand.localizedLabel)
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                            .frame(width: 68, alignment: .leading)   // v2.0: ft 라벨("20-98 ft") 수용

                        GeometryReader { geo in
                            let ratio = min(1, profile.estimatedSAC / 30.0)
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .fill(DiveColors.chartGrid)  // v3.5: gray→semantic
                                    .frame(height: 24)
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .fill(sacBarColor(sac: profile.estimatedSAC))  // P0: 그라데이션 제거, 시멘틱 단색
                                    .frame(width: geo.size.width * ratio, height: 24)
                            }
                        }
                        .frame(height: 24)

                        // 값은 막대 밖 카드 표면 위에 표기 (컬러 채움 위 흰 글자 AA 미달 방지)
                        Text(UnitConversion.decimal(profile.estimatedSAC))
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }

            // v2 polish: SAC 추정 안내는 안전 경고가 아닌 정확도 설명 → amber 예약 해제, 중립(info.circle + muted)
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Text("report.sac.disclaimer.enhanced".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }
            .padding(DiveSpacing.sm)
            .background(DiveColors.iphoneMuted)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        }
        .glassCard()
    }

    // MARK: - Comparison Card (Figma: 4-column grid with colored values)
    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "chart.bar.fill", title: "report.vs_average".localized)

            HStack(spacing: DiveSpacing.sm) {
                // v1.1.2 (2026-06): SAC '평균 대비' 타일 제거 — 압력 트랜스미터가 없어 SAC는 추정치이고
                //   sacVsAvg는 동일 baseline.avgSAC 대비 HR 비율에서만 파생되는 순환 비교라 무의미.
                //   (analysis 요약/권장에서 이미 억제했고, 마지막 노출면인 이 타일도 제거해 일관성 확보. HR/수심/시간은 유지.)
                // v2.1 (2026-09-22, 전체 점검): 글자와 색은 ReportComparisonDisplay 한 곳에서 만든다 —
                //   (a) 심박 미측정(avgHR 0)이면 '--'·중립. 전에는 hrVsAvg −1.0이 '−100%' 초록으로 찍혔다.
                //   (b) 색은 **화면에 찍힌 반올림 값**에서 정한다. 전에는 원시 값으로 정해 '+0min' 초록, '-0ft' 황색이 떴다.
                //   (c) 단위 앞에 공백('+8 min', '+2.3 m') — 다른 화면(UnitConversion.formatDepth, 최근 리포트 카드)과 같은 표기.
                comparisonTile(label: "report.comparison.hr".localized,
                               tile: ReportComparisonDisplay.heartRate(hrVsAvg: report.comparison.hrVsAvg,
                                                                       avgHR: report.avgHR))
                // v5 r: 평균 대비 수심 차이를 사용자 단위(m/ft)로 변환 (모델값은 항상 m). ft는 정수, m은 소수1.
                // v2.0 (감사): 종전 format이 "%+.1f{심볼}" / "%+.0fmin"이라 (a) 소수 구분자가 C 로케일 고정이었고
                //   (독일어 화면에 위쪽 최대수심 '18,5 m'와 이 타일 '+2.3m'이 같이 떴다) (b) 시간 단위가 영문 하드코딩이었다.
                //   숫자는 UnitConversion.decimal로, 단위는 기존 키로 넘긴다(ReportComparisonDisplay).
                comparisonTile(label: "report.comparison.depth".localized,
                               tile: ReportComparisonDisplay.depth(deltaMeters: report.comparison.maxDepthVsAvg,
                                                                   unit: depthUnit))
                comparisonTile(label: "report.comparison.time".localized,
                               tile: ReportComparisonDisplay.duration(deltaSeconds: report.comparison.durationVsAvg))
            }
        }
        .glassCard()
    }

    private func comparisonTile(label: String, tile: ReportComparisonDisplay.Tile) -> some View {
        let displayValue = tile.text
        let color: Color
        switch tile.tone {
        case .good: color = DiveColors.statEmerald
        case .bad: color = DiveColors.statAmber
        case .neutral: color = DiveColors.iphoneLabelSecondary
        }

        return VStack(spacing: DiveSpacing.sm) {
            Text(displayValue)
                .font(DiveTypography.Phone.primaryValue)
                .foregroundColor(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .frame(maxWidth: .infinity)
        // P2 VoiceOver: 평균 대비 타일을 라벨+값 단일 요소로 결합
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(displayValue))
    }

    // MARK: - Recommendations Card (Figma: lightbulb + checkmark items)
    private var recommendationsCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "lightbulb.fill", title: "report.recommendations".localized)

            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                ForEach(Array(report.localizedRecommendations.enumerated()), id: \.offset) { _, rec in
                    HStack(alignment: .top, spacing: DiveSpacing.sm) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundColor(DiveColors.statEmerald)
                            .padding(.top, 1)
                        Text(rec)
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                            .lineSpacing(3)
                    }
                }
            }
        }
        .glassCard()
    }

    // MARK: - Disclaimer
    private var disclaimerView: some View {
        HStack(spacing: DiveSpacing.sm) {
            Image(systemName: "info.circle")
                .font(.caption)
            Text("report.disclaimer".localized)
                .font(DiveTypography.Phone.caption)
        }
        .foregroundColor(DiveColors.iphoneLabelSecondary)
        .padding(DiveSpacing.md)
        // v2 polish: 일반 면책 문구는 안전 신호가 아님 → amber 예약 해제, 중립 muted 표면
        .background(DiveColors.iphoneMuted)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
    }

    // MARK: - Helpers

    private var scoreColor: Color {
        DiveColors.scoreColor(for: report.diveScore)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d", m, s)
    }

    private func triggerLabel(_ trigger: StressTrigger) -> String {
        switch trigger {
        case .hrSpike: return "report.trigger.hr_spike".localized
        case .rapidAscent: return "report.trigger.rapid_ascent".localized
        case .coldExposure: return "report.trigger.cold_exposure".localized
        case .depthOscillation: return "report.trigger.depth_oscillation".localized
        case .ndlApproach: return "report.trigger.ndl_approach".localized
        }
    }

    private func triggerColor(_ trigger: StressTrigger) -> Color {
        switch trigger {
        case .hrSpike: return DiveColors.statRose
        case .rapidAscent: return DiveColors.statAmber
        case .coldExposure: return DiveColors.statBlue
        case .depthOscillation: return DiveColors.statViolet
        case .ndlApproach: return DiveColors.statCyan
        }
    }

    private func sacBarColor(sac: Double) -> Color {
        switch sac {
        case ..<15: return DiveColors.statEmerald
        case 15..<20: return DiveColors.statCyan
        case 20..<25: return DiveColors.statAmber
        default: return DiveColors.statRose
        }
    }
}

// MARK: - Depth + Risk Profile Chart (Canvas 기반 수심/위험 복합 차트)

struct DepthRiskProfileChart: View {
    let riskTimeline: [Int]
    let stressZones: [StressZone]
    let maxDepth: Double
    let duration: TimeInterval
    var lineColor: Color = DiveColors.depthAdaptive
    /// v3.4: 실제 수심 프로필 (있으면 사용, 없으면 simulateDepth fallback)
    var depthProfile: [DepthProfilePoint]? = nil
    /// v5 r (2026-05-29): 표시 단위 (피트/미터)
    var depthUnit: DepthUnit = .meters

    /// 실제 프로필 데이터 사용 가능 여부 — false면 합성(예시) 곡선
    private var usingRealProfile: Bool {
        if let p = depthProfile, !p.isEmpty, duration > 0 { return true }
        return false
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = max(riskTimeline.count, 1)
            let synthetic = !usingRealProfile

            Canvas { ctx, size in
                // v1.1.7 (출시 감사): 곡선과 눈금이 서로 다른 축에 있었다 — 눈금은 h 전체를
                //   maxDepth에 매핑하는데 곡선만 0.9배로 그려, 최대수심 점이 '90% 눈금'에 닿았다.
                //   차트에서 값을 읽으면 실제보다 10% 얕게 나온다. 이제 둘 다 plotH를 쓴다.
                //   plotH는 하단 risk 히트맵 바(4pt)를 뺀 높이 — 0.9배의 원래 목적(바닥에
                //   붙지 않게)을 축을 왜곡하지 않는 방식으로 대신한다.
                let barHeight: CGFloat = 4
                let plotH = max(h - barHeight, 1)

                // 1. 배경 그리드
                let gridLines = 4
                for i in 0...gridLines {
                    let y = plotH * CGFloat(i) / CGFloat(gridLines)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(path, with: .color(DiveColors.chartGrid), lineWidth: 0.5)  // v3.5

                    // 수심 라벨 (v5 r: 단위 변환)
                    let depthValue = maxDepth * Double(i) / Double(gridLines)
                    let text = Text(UnitConversion.formatDepth(depthValue, unit: depthUnit, fractionDigits: 0))
                        .font(DiveTypography.Phone.unitText)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    ctx.draw(ctx.resolve(text), at: CGPoint(x: DiveSpacing.xl, y: y - 1), anchor: .leading)
                }

                // 2. 스트레스 구간 하이라이트
                // v1.1.2 (2026-06): zone start/end는 '초' 단위(다이빙 시작 후)인데
                // 기존엔 다운샘플 sample 개수(count)로 나눠 10분 초과 다이브에서 밴드가
                // 시간축 밖으로 밀렸다. 수심 라인과 동일하게 duration 기준으로 x를 매핑한다.
                for zone in stressZones {
                    let x1: CGFloat
                    let x2: CGFloat
                    if duration > 0 {
                        x1 = w * CGFloat(zone.startTime / duration)
                        x2 = w * CGFloat(zone.endTime / duration)
                    } else {
                        // duration 없으면(합성/0초) 기존 인덱스 폴백 — 0 나눗셈 방지
                        x1 = w * CGFloat(zone.startTime) / CGFloat(count)
                        x2 = w * CGFloat(zone.endTime) / CGFloat(count)
                    }
                    let rect = CGRect(x: x1, y: 0, width: max(2, x2 - x1), height: h)
                    ctx.fill(Path(rect), with: .color(DiveColors.statRose.opacity(0.12)))
                }

                // 3. Risk 히트맵 바 (하단)
                let step = w / CGFloat(count)
                for (i, risk) in riskTimeline.enumerated() {
                    let x = CGFloat(i) * step
                    let color: Color = risk < 25 ? DiveColors.statEmerald : risk < 50 ? DiveColors.statAmber : risk < 75 ? DiveColors.statRose : DiveColors.ndlDanger
                    let rect = CGRect(x: x, y: h - barHeight, width: max(1, step), height: barHeight)
                    ctx.fill(Path(rect), with: .color(color.opacity(0.6)))
                }

                // 4. 수심 프로파일 라인
                // v3.4: 실제 depthProfile 있으면 사용, 없으면 simulateDepth fallback
                var depthPath = Path()
                let maxD = max(maxDepth, 1)

                if let profile = depthProfile, !profile.isEmpty, duration > 0 {
                    // 실제 프로필 데이터 사용 — duration 기반 x 좌표 매핑
                    for (i, pt) in profile.enumerated() {
                        let progress = Double(pt.t) / duration
                        let x = w * CGFloat(progress)
                        let y = plotH * CGFloat(pt.depth / maxD)   // 눈금과 같은 축
                        if i == 0 {
                            depthPath.move(to: CGPoint(x: x, y: y))
                        } else {
                            depthPath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                } else {
                    // Fallback: simulateDepth 합성
                    for (i, _) in riskTimeline.enumerated() {
                        let progress = Double(i) / Double(max(count - 1, 1))
                        let depth = simulateDepth(at: progress)
                        let x = CGFloat(i) * step
                        let y = plotH * CGFloat(depth / maxD)
                        if i == 0 {
                            depthPath.move(to: CGPoint(x: x, y: y))
                        } else {
                            depthPath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                // v5 r (2026-05-29): 합성(예시) 곡선은 점선+반투명으로 실제 데이터와 명확히 구분
                if synthetic {
                    ctx.stroke(depthPath, with: .color(lineColor.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                } else {
                    ctx.stroke(depthPath, with: .color(lineColor), lineWidth: 2)
                }

                // 5. 수심 영역 채우기 (실제 데이터일 때만 — 합성은 채우지 않아 오인 방지)
                if !synthetic {
                    var areaPath = depthPath
                    areaPath.addLine(to: CGPoint(x: w, y: 0))
                    areaPath.addLine(to: CGPoint(x: 0, y: 0))
                    areaPath.closeSubpath()
                    ctx.fill(areaPath, with: .linearGradient(
                        Gradient(colors: [lineColor.opacity(0.3), lineColor.opacity(0.03)]),
                        startPoint: CGPoint(x: w/2, y: h),
                        endPoint: CGPoint(x: w/2, y: 0)
                    ))
                }

                // 6. 합성 데이터 안내 배지 (상단 중앙)
                if synthetic {
                    let note = Text("log.chart.simulated_note".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    ctx.draw(ctx.resolve(note), at: CGPoint(x: w / 2, y: 10), anchor: .center)
                }
            }
        }
    }

    /// 간단한 수심 프로파일 시뮬레이션 (하강→바텀→상승)
    private func simulateDepth(at progress: Double) -> Double {
        if progress < 0.15 {
            return maxDepth * (progress / 0.15)
        } else if progress < 0.75 {
            // 바텀 구간: 약간의 변동
            let phase = (progress - 0.15) / 0.6
            return maxDepth * (0.85 + sin(phase * .pi * 4) * 0.15)
        } else {
            // 상승 구간
            let phase = (progress - 0.75) / 0.25
            return maxDepth * (1.0 - phase) * 0.85
        }
    }
}

// MARK: - Dive Report Card View (compact card for lists)

struct DiveReportCardView: View {
    let report: DiveReport
    var depthUnit: DepthUnit = .meters
    /// 2.2 (lane timezone): 짝 로그의 현지 시간대(부모 주입). nil이면 이 기기.
    var timeZone: TimeZone? = nil

    /// v1.1.7 (출시 감사): 합성 리포트 판정 — 상세 화면의 `hideMeasuredOnlySections`와 같은 단일 소스.
    ///   목록 카드만 `DiveReportPolicy`를 참조하지 않아, 실측 프로파일이 없는 리포트의
    ///   점수·심박·위험도·스트레스 구간을 실측처럼 그렸다. 그 값들의 출처는 `synthesizeSamples()`의
    ///   sin() 곡선과 `Int.random(in:)`이다 — 홈 히어로·상세·목록 점수는 이미 정책을 지키고 있었으므로
    ///   이 카드 하나만 합성값을 측정값처럼 보여주고 있었다.
    private var isSynthetic: Bool { DiveReportPolicy.isSynthetic(report) }
    /// 점수 원 지름 — 안의 숫자(.title3)와 같이 Dynamic Type을 따른다(ReportCardScoreRing).
    @ScaledMetric(relativeTo: .title3) private var ringBase: CGFloat = ReportCardScoreRing.baseDiameter

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            // ── 헤더: 날짜 + 점수 ──
            HStack {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("report.card_title".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text(DiveLocalTime.dateTime(report.diveDate, date: .long, time: .omitted, in: timeZone ?? .current))
                        .font(DiveTypography.Phone.body.weight(.semibold))
                }
                Spacer()
                if isSynthetic {
                    // 합성: 점수를 만들어 보여주는 대신 출처만 밝힌다(상세 화면의 배너와 같은 취지).
                    HStack(spacing: DiveSpacing.xxs) {
                        Image(systemName: "doc.plaintext")
                        Text("provenance.short.summary".localized)
                    }
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                } else {
                    // 점수 원형 게이지
                    // v2.1 (2026-09-22, 전체 점검): 'SCORE' 라벨을 원 **아래**로 옮겼다. 56pt 원(안쪽 48pt) 안에 있던 라벨은
                    //   es `PUNTUACIÓN` 68pt, pt-BR `PONTUAÇÃO`·it `PUNTEGGIO` 61pt로 원 바깥 지름보다 넓어 점수 호와 테두리를
                    //   가로질렀다 — 한 단어라 원 안에서는 줄을 바꿀 수도 없다. 원 밖에서는 잘리지도 줄지도 않는다(fixedSize).
                    //   숫자는 원에 내접하는 폭 안에서만 그리고, 원 지름은 숫자와 같이 Dynamic Type을 따른다
                    //   (히어로의 ScoreRingLayout과 같은 방식 — 전에는 폭 제한이 없어 큰 글자에서 숫자가 원을 넘었다).
                    let ring = ReportCardScoreRing.diameter(scaled: ringBase)
                    VStack(spacing: DiveSpacing.xxs) {
                        ZStack {
                            Circle()
                                .stroke(DiveColors.iphoneCardBorder, lineWidth: ReportCardScoreRing.stroke)  // v3.5: gray→semantic
                                .frame(width: ring, height: ring)
                            Circle()
                                .trim(from: 0, to: CGFloat(report.diveScore) / 100)
                                .stroke(scoreColor, style: StrokeStyle(lineWidth: ReportCardScoreRing.stroke, lineCap: .round))
                                .frame(width: ring, height: ring)
                                .rotationEffect(.degrees(-90))
                            Text("\(report.diveScore)")
                                .font(DiveTypography.Phone.statValue)
                                .monospacedDigit()
                                .foregroundColor(scoreColor)
                                .minimumScaleFactor(ReportCardScoreRing.numberMinimumScale)
                                .lineLimit(1)
                                .frame(maxWidth: ReportCardScoreRing.numberMaxWidth(diameter: ring))
                        }
                        .frame(width: ring, height: ring)
                        // 리뷰 지적(2026-09-22): fixedSize는 접근성 글자 크기에서 라벨이 헤더의 날짜 칸을 밀어냈다(AX5 es 약 240pt).
                        //   원 지름의 1.7배까지만 쓰고 넘으면 줄인다 — 기본 크기에서는 가장 긴 es(68pt)도 95pt 안이라 줄지 않는다.
                        Text("report.score".localized)
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: ring * 1.7)
                    }
                }
            }

            // ── 요약 ── (합성이면 생성 문구 대신 출처 안내)
            Text(isSynthetic ? "provenance.synthetic_report".localized : report.localizedSummary)
                .font(DiveTypography.Phone.label)
                .foregroundColor(isSynthetic ? DiveColors.iphoneLabelSecondary : DiveColors.iphoneLabelPrimary)
                .lineLimit(3)

            Divider()

            // ── 주요 지표 ──
            HStack(spacing: 0) {
                metricView(label: "label.max".localized, value: UnitConversion.formatDepth(report.maxDepth, unit: depthUnit), color: DiveColors.statCyan)
                Spacer()
                metricView(label: "label.time".localized, value: formatDuration(report.duration), color: DiveColors.statBlue)
                // 합성 리포트에 허용되는 것은 원본 로그의 사실 값(최대수심·시간)뿐이다.
                //   심박은 실측 프로파일에서만 나오고, RISK는 합성 riskTimeline의 평균이다.
                if !isSynthetic {
                    Spacer()
                    // Datum(datumSurfaces, 오너 §1.3): 일반 심박은 경보가 아니다 — 빨강(critical)을 걷는다. 이 칸은 값만 칠하므로
                    //   중립(text.primary)이다: 제안서 ink.heart 행 "심박 값은 칠하지 않음"(잉크는 글리프·계열 전용).
                    metricView(label: "label.hr".localized, value: report.avgHR > 0 ? "\(Int(report.avgHR))" : "--",
                               color: UIRenewal.datumSurfaces ? DiveColors.iphoneLabelPrimary : DiveColors.statRose)
                    Spacer()
                    metricView(label: "RISK", value: avgRiskLabel, color: avgRiskColor)
                }
            }

            // ── 스트레스 요약 ──
            if !report.stressZones.isEmpty && !isSynthetic {
                HStack(spacing: DiveSpacing.sm) {
                    ForEach(Array(Set(report.stressZones.map(\.trigger))).sorted(by: { $0.rawValue < $1.rawValue }), id: \.rawValue) { trigger in
                        HStack(spacing: DiveSpacing.xxs) {
                            Circle().fill(triggerColor(trigger)).frame(width: 6, height: 6)
                            Text(triggerLabelShort(trigger))
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                    }
                    Spacer()
                    Text("\(report.stressZones.count) \("report.zones_count".localized)")
                        .font(DiveTypography.Phone.microLabel)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
            }
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
        // P2 VoiceOver: 리포트 카드 전체를 단일 요소로 — 점수 + 등급
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(isSynthetic
            ? "provenance.short.summary".localized
            : String(format: "a11y.dive_score".localized, report.diveScore)))
        .accessibilityValue(Text(isSynthetic
            ? "provenance.synthetic_report".localized
            : DiveScoreLabel.label(for: report.diveScore)))
    }

    // MARK: - Helpers

    private var scoreColor: Color {
        DiveColors.scoreColor(for: report.diveScore)
    }

    private var avgRiskLabel: String {
        guard !report.riskTimeline.isEmpty else { return "--" }
        let avg = report.riskTimeline.reduce(0, +) / report.riskTimeline.count
        return "R\(avg)"
    }

    private var avgRiskColor: Color {
        guard !report.riskTimeline.isEmpty else { return DiveColors.iphoneLabelSecondary }
        let avg = report.riskTimeline.reduce(0, +) / report.riskTimeline.count
        switch avg {
        case 0...25: return DiveColors.statEmerald
        case 26...50: return DiveColors.statAmber
        case 51...75: return DiveColors.statRose
        default: return DiveColors.ndlDanger
        }
    }

    private func metricView(label: String, value: String, color: Color) -> some View {
        VStack(spacing: DiveSpacing.xxs) {
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text(value)
                .font(DiveTypography.Phone.body.weight(.bold))
                .monospacedDigit()
                .foregroundColor(color)
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d", m, s)
    }

    private func triggerColor(_ trigger: StressTrigger) -> Color {
        switch trigger {
        case .hrSpike: return DiveColors.statRose
        case .rapidAscent: return DiveColors.statAmber
        case .coldExposure: return DiveColors.statBlue
        case .depthOscillation: return DiveColors.statViolet
        case .ndlApproach: return DiveColors.statCyan
        }
    }

    private func triggerLabelShort(_ trigger: StressTrigger) -> String {
        switch trigger {
        case .hrSpike: return "HR"
        case .rapidAscent: return "ASC"
        case .coldExposure: return "COLD"
        case .depthOscillation: return "YOYO"
        case .ndlApproach: return "NDL"
        }
    }
}

// MARK: - Risk Timeline Chart (Figma: AreaChart with smooth gradient fill)

struct RiskTimelineView: View {
    let timeline: [Int]
    let stressZones: [StressZone]
    // v1.1.2 (2026-06): 실제 다이빙 시간(초)을 받아 X축 시간 라벨을 샘플 개수가 아닌 실시간 기준으로 표기 (10분 초과 다이빙 라벨 오류 수정)
    let duration: TimeInterval

    /// Down-sample the timeline for smooth rendering (group by chunks)
    private var smoothedData: [CGFloat] {
        guard !timeline.isEmpty else { return [] }
        let targetPoints = min(timeline.count, 60) // max 60 points for smoothness
        let chunkSize = max(1, timeline.count / targetPoints)
        var result: [CGFloat] = []
        for i in stride(from: 0, to: timeline.count, by: chunkSize) {
            let end = min(i + chunkSize, timeline.count)
            let avg = timeline[i..<end].reduce(0, +) / max(1, end - i)
            result.append(CGFloat(avg))
        }
        return result
    }

    /// Dominant risk color based on average risk
    private var dominantColor: Color {
        guard !timeline.isEmpty else { return DiveColors.statEmerald }
        let avg = timeline.reduce(0, +) / timeline.count
        switch avg {
        case 0..<25: return DiveColors.statEmerald
        case 25..<50: return DiveColors.statAmber
        case 50..<75: return DiveColors.statRose
        default: return DiveColors.ndlDanger
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Text("report.risk_timeline".localized)
                .font(DiveTypography.Phone.sectionHeader)
                .foregroundColor(DiveColors.iphoneLabelSecondary)

            // Chart area
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let data = smoothedData

                ZStack(alignment: .bottom) {
                    // Background grid (subtle)
                    Canvas { ctx, _ in
                        for yVal in stride(from: 0, through: 100, by: 25) {
                            let yPos = h * (1 - CGFloat(yVal) / 100)
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: yPos))
                            path.addLine(to: CGPoint(x: w, y: yPos))
                            ctx.stroke(path, with: .color(DiveColors.chartGrid), lineWidth: 0.5)  // v3.5
                        }
                    }

                    // Gradient fill area
                    if !data.isEmpty {
                        areaFillShape(data: data, width: w, height: h)
                            .fill(
                                LinearGradient(
                                    colors: [dominantColor.opacity(0.5), dominantColor.opacity(0.05)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        // Stroke line
                        smoothLinePath(data: data, width: w, height: h)
                            .stroke(dominantColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }

                    // Y-axis labels (left side)
                    VStack {
                        Spacer()
                        HStack {
                            VStack(alignment: .leading) {
                                Text("100")
                                Spacer()
                                Text("50")
                                Spacer()
                                Text("0")
                            }
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            Spacer()
                        }
                    }
                }
            }
            .frame(height: 128)

            // X-axis time labels
            // v1.1.2 (2026-06): 라벨을 timeline.count(샘플 수)가 아닌 report.duration(실제 초)에서 산출 — 10분 초과 다이빙에서 시간이 잘못 표기되던 문제 수정
            HStack {
                Text("0:00")
                Spacer()
                if duration > 0 {
                    Text(formatTimeLabel(Int(duration / 2)))
                }
                Spacer()
                Text(formatTimeLabel(Int(duration)))
            }
            .font(DiveTypography.Phone.unitText)
            .foregroundColor(DiveColors.iphoneLabelTertiary)

            // Legend (Figma: SAFE, MODERATE, ELEVATED, HIGH)
            // v2.1 (2026-09-22, 전체 점검): 한 줄 HStack에 네 라벨을 눌러 담아, 폭이 모자라면 SwiftUI가 라벨을 줄였다 —
            //   pl `PODWYŻSZONE`·ru `ПОВЫШЕННЫЙ`는 모든 iPhone에서, tr/es/nl/pt-BR은 6.1–6.3인치에서, en/de는 375pt에서
            //   단어 중간이 끊기거나 잘렸다(pl 네 라벨 합 ≈ 316pt, 카드 안 폭은 화면 − 80pt). 이제 들어가는 첫 배치를 고른다:
            //   한 줄 → 2×2 → 세로 한 열. 앞의 두 배치는 라벨을 fixedSize로 재므로 들어갈 때만 선택되고, 마지막 열은
            //   접근성 글자 크기용(라벨 하나가 카드 폭보다 넓을 때만 줄어든다 — RiskLegendLayout.columnMinimumScale).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RiskLegendLayout.itemSpacing) {
                    ForEach(RiskLegendLayout.entries, id: \.key) { entry in
                        legendItem(color: entry.color, label: entry.key.localized, fitted: true)
                    }
                }
                Grid(alignment: .leading,
                     horizontalSpacing: RiskLegendLayout.itemSpacing,
                     verticalSpacing: RiskLegendLayout.rowSpacing) {
                    GridRow {
                        legendItem(color: RiskLegendLayout.entries[0].color, label: RiskLegendLayout.entries[0].key.localized, fitted: true)
                        legendItem(color: RiskLegendLayout.entries[1].color, label: RiskLegendLayout.entries[1].key.localized, fitted: true)
                    }
                    GridRow {
                        legendItem(color: RiskLegendLayout.entries[2].color, label: RiskLegendLayout.entries[2].key.localized, fitted: true)
                        legendItem(color: RiskLegendLayout.entries[3].color, label: RiskLegendLayout.entries[3].key.localized, fitted: true)
                    }
                }
                VStack(alignment: .leading, spacing: RiskLegendLayout.rowSpacing) {
                    ForEach(RiskLegendLayout.entries, id: \.key) { entry in
                        legendItem(color: entry.color, label: entry.key.localized, fitted: false)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // v2.1 (2026-09-22, 전체 점검): 차트가 Canvas와 도형이라 VoiceOver는 축 글자('100, 50, 0, 0:00, 22:30…')와
        //   범례 단어만 읽었다 — 이 다이브의 위험도가 어땠는지는 전달되지 않았다. 바로 위 수심 차트처럼 카드 전체를
        //   한 요소로 묶고 평균·최고 위험도와 그 시점을 읽어 준다(RiskTimelineSummary).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("a11y.risk_timeline_chart".localized))
        .accessibilityValue(Text(RiskTimelineSummary.make(timeline: timeline, duration: duration)?.spokenText ?? ""))
    }

    // MARK: - Catmull-Rom Smooth Line

    private func smoothLinePath(data: [CGFloat], width: CGFloat, height: CGFloat) -> Path {
        guard data.count >= 2 else { return Path() }
        let count = data.count - 1
        var path = Path()
        let points = data.enumerated().map { (i, val) in
            CGPoint(
                x: width * CGFloat(i) / CGFloat(count),
                y: height * (1 - val / 100)
            )
        }

        path.move(to: points[0])

        if points.count == 2 {
            path.addLine(to: points[1])
        } else {
            for i in 0..<points.count - 1 {
                let p0 = i > 0 ? points[i - 1] : points[i]
                let p1 = points[i]
                let p2 = points[i + 1]
                let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]

                let cp1 = CGPoint(
                    x: p1.x + (p2.x - p0.x) / 6,
                    y: p1.y + (p2.y - p0.y) / 6
                )
                let cp2 = CGPoint(
                    x: p2.x - (p3.x - p1.x) / 6,
                    y: p2.y - (p3.y - p1.y) / 6
                )
                path.addCurve(to: p2, control1: cp1, control2: cp2)
            }
        }

        return path
    }

    // MARK: - Area Fill Shape (closed path for gradient)

    private func areaFillShape(data: [CGFloat], width: CGFloat, height: CGFloat) -> Path {
        guard data.count >= 2 else { return Path() }
        var path = smoothLinePath(data: data, width: width, height: height)
        _ = data.count - 1
        // Close the path along the bottom
        path.addLine(to: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: 0, y: height))
        path.closeSubpath()
        return path
    }

    // MARK: - Helpers

    private func formatTimeLabel(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }

    /// `fitted`: 라벨을 제 폭 그대로 잰다(ViewThatFits가 '들어가는가'를 판단할 수 있게) — 한 줄·2×2 배치용.
    ///   세로 열(마지막 후보)만 fitted = false로, 라벨 하나가 카드 폭을 넘는 접근성 크기에서 줄어든다(잘리지 않는다).
    @ViewBuilder
    private func legendItem(color: Color, label: String, fitted: Bool) -> some View {
        HStack(spacing: RiskLegendLayout.dotSpacing) {
            Circle().fill(color).frame(width: RiskLegendLayout.dotSize, height: RiskLegendLayout.dotSize)
            if fitted {
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(RiskLegendLayout.columnMinimumScale)
            }
        }
    }
}

// MARK: - AI Analytics Dashboard (트렌드 대시보드 - Home에 표시)

struct AIAnalyticsDashboard: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // 섹션 헤더
            HStack {
                Image(systemName: "chart.bar.doc.horizontal")
                    .foregroundColor(DiveColors.depthAdaptive)
                Text("report.ai_performance".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
                if !viewModel.diveReports.isEmpty {
                    NavigationLink {
                        DiveReportListView(viewModel: viewModel)
                    } label: {
                        HStack(spacing: DiveSpacing.xxs) {
                            Text("report.view_all".localized)
                                .font(DiveTypography.Phone.caption)
                            Image(systemName: "chevron.right")
                                .font(DiveTypography.Phone.microLabel)
                        }
                        .foregroundColor(DiveColors.depthAdaptive)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
            }

            if viewModel.diveReports.isEmpty {
                // v2 polish: 공용 EmptyStateView + 분석 리포트 아이콘으로 통일 (AI 탭 빈 상태와 동일)
                EmptyStateView(
                    icon: "chart.bar.doc.horizontal",
                    title: "report.empty.no_data".localized,
                    message: "report.empty.auto_analyze".localized
                )
                .frame(maxWidth: .infinity)
                .glassCard()
            } else {
                // 트렌드 요약 카드
                trendSummaryCard

                // 최근 리포트 미니 카드
                if let latest = viewModel.latestReport {
                    NavigationLink {
                        DiveReportDetailView(report: latest, depthUnit: viewModel.settings.depthUnit,
                                             timeZone: viewModel.displayTimeZone(for: latest))
                    } label: {
                        latestReportMini(latest)
                    }
                    // P2 Motion: 탭 시 press 피드백 (scale + opacity + 햅틱)
                    .pressAnimation()
                }
            }
        }
    }

    // MARK: - Trend Summary Card

    private var trendSummaryCard: some View {
        let avgScore = viewModel.averageScore()
        let trend = viewModel.scoreTrend()
        let avgRisk = viewModel.averageRiskIndex()
        let topTrigger = viewModel.topStressTrigger()

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                trendMetric(
                    label: "report.trend.avg_score".localized,
                    value: String(format: "%.0f", avgScore),
                    color: DiveColors.scoreColor(for: Int(avgScore))
                )
                Divider().frame(height: 36)
                trendMetric(
                    label: "report.trend.trend".localized,
                    value: String(format: "%+.0f", trend),
                    // Datum: 점수 추세는 통계라 초록·빨강을 쓰지 않는다(부호가 방향을 말한다).
                    color: UIRenewal.datumSurfaces ? DiveColors.iphoneLabelPrimary
                        : (trend > 2 ? DiveColors.statEmerald : trend < -2 ? DiveColors.ndlDanger : DiveColors.iphoneLabelSecondary)
                )
                Divider().frame(height: 36)
                trendMetric(
                    label: "report.trend.avg_risk".localized,
                    value: String(format: "%.0f", avgRisk),
                    color: avgRisk < 30 ? DiveColors.statEmerald : avgRisk < 50 ? DiveColors.statAmber : DiveColors.statRose
                )
                Divider().frame(height: 36)
                VStack(spacing: DiveSpacing.xxs) {
                    if let trigger = topTrigger {
                        Circle()
                            .fill(triggerColorForDashboard(trigger))
                            .frame(width: 8, height: 8)
                        Text(triggerShortName(trigger))
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .foregroundColor(triggerColorForDashboard(trigger))
                    } else {
                        Text("--")
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    Text("report.trend.top_trigger".localized)
                        .font(DiveTypography.Phone.unitText)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                .frame(maxWidth: .infinity)
                // v2 polish: 다른 세 컬럼(trendMetric)과 동일한 md 세로 패딩 — 36pt 디바이더 기준 광학 중심 정렬
                .padding(.vertical, DiveSpacing.md)
            }
        }
        .glassCard(padding: 0)
    }

    private func trendMetric(label: String, value: String, color: Color) -> some View {
        VStack(spacing: DiveSpacing.xxs) {
            Text(value)
                .font(DiveTypography.Phone.statValue)
                .monospacedDigit()
                .foregroundColor(color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(label)
                .font(DiveTypography.Phone.unitText)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.md)
        // P2 VoiceOver: 트렌드 지표를 라벨+값 단일 요소로 결합
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
    }

    // MARK: - Latest Report Mini Card

    private func latestReportMini(_ report: DiveReport) -> some View {
        HStack(spacing: DiveSpacing.md) {
            // 점수 원
            ZStack {
                Circle()
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 3)  // v3.5: gray→semantic
                    .frame(width: 44, height: 44)
                Circle()
                    .trim(from: 0, to: CGFloat(report.diveScore) / 100)
                    .stroke(miniScoreColor(report.diveScore), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 44, height: 44)
                    .rotationEffect(.degrees(-90))
                Text("\(report.diveScore)")
                    .font(DiveTypography.Phone.body.weight(.bold))
                    .monospacedDigit()
                    .foregroundColor(miniScoreColor(report.diveScore))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text("report.latest".localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Text(DiveLocalTime.dateTime(report.diveDate, date: .long, time: .omitted,
                                            in: viewModel.displayTimeZone(for: report)))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                HStack(spacing: DiveSpacing.sm) {
                    Label(UnitConversion.formatDepth(report.maxDepth, unit: viewModel.settings.depthUnit, fractionDigits: 0), systemImage: "arrow.down")
                    Label(formatMiniDuration(report.duration), systemImage: "clock")
                }
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.subheadline)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .glassCard()
        // P2 VoiceOver: 최근 리포트 미니 카드를 단일 요소로 — 점수 + 등급
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(format: "a11y.dive_score".localized, report.diveScore)))
        .accessibilityValue(Text(DiveScoreLabel.label(for: report.diveScore)))
    }

    private func miniScoreColor(_ score: Int) -> Color {
        DiveColors.scoreColor(for: score)
    }

    private func formatMiniDuration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        // v2 polish: 숫자에 붙던 'min' → 공백 + 지역화 단위("unit.min")
        return "\(m) \("unit.min".localized)"
    }

    private func triggerColorForDashboard(_ trigger: StressTrigger) -> Color {
        switch trigger {
        case .hrSpike: return DiveColors.statRose
        case .rapidAscent: return DiveColors.statAmber
        case .coldExposure: return DiveColors.statBlue
        case .depthOscillation: return DiveColors.statViolet
        case .ndlApproach: return DiveColors.statCyan
        }
    }

    private func triggerShortName(_ trigger: StressTrigger) -> String {
        switch trigger {
        case .hrSpike: return "HR"
        case .rapidAscent: return "ASC"
        case .coldExposure: return "COLD"
        case .depthOscillation: return "YOYO"
        case .ndlApproach: return "NDL"
        }
    }
}

// MARK: - Dive Report List View (전체 리포트 목록)

struct DiveReportListView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 만료 상태에서 '일괄 분석' 탭 시 페이월 시트로 라우팅.
    @State private var showExpiredPaywall = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: DiveSpacing.md) {
                if viewModel.diveReports.isEmpty {
                    reportEmptyState
                } else {
                    // 일괄 생성 버튼 (리포트 없는 로그가 있을 때)
                    if hasLogsWithoutReports {
                        generateAllButton
                    }

                    // v2.1 (2026-09-22, 전체 점검): 배열 순서가 아니라 다이브 날짜 순으로 그린다 — 배열은 삽입 순서가 섞일 수 있다
                    //   (옛 로그의 'AI 리포트 생성', 늦게 온 샘플 파일, 2.1 이전 저장본). DiveReportPolicy.byDiveDateDescending.
                    ForEach(DiveReportPolicy.byDiveDateDescending(viewModel.diveReports)) { report in
                        NavigationLink {
                            DiveReportDetailView(report: report, depthUnit: viewModel.settings.depthUnit,
                                                 timeZone: viewModel.displayTimeZone(for: report))
                        } label: {
                            DiveReportCardView(report: report, depthUnit: viewModel.settings.depthUnit,
                                               timeZone: viewModel.displayTimeZone(for: report))
                        }
                        // P2 Motion: 탭 시 press 피드백 (scale + opacity + 햅틱)
                        .pressAnimation()
                    }
                }
            }
            .padding(.horizontal, DiveSpacing.xl)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("report.list_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        // v1.2 (2026-06 실사용 잔여): 만료 시 닫을 수 있는 페이월 시트 (onClose 주입 = 시트 모드)
        .sheet(isPresented: $showExpiredPaywall) {
            PaywallView(subscriptionManager: SubscriptionManager.shared,
                        onClose: { showExpiredPaywall = false })
        }
    }

    private var hasLogsWithoutReports: Bool {
        // v1.1.2 (2026-06 audit P2): 버튼 노출을 생성/카운트가 실제로 다루는 윈도우(reportEligibleLogs,
        //   최신 50개 = logsNeedingReportCount)와 일치시킨다. 기존엔 전체 logs를 스캔해, 50개 초과
        //   사용자가 최신 50개는 모두 리포트 보유·캡 밖 로그만 미보유일 때 버튼이 "0개 분석"으로 떠
        //   눌러도 no-op이었다. 프리다이브 제외는 reportEligibleLogs(analyzableLogs)에 이미 반영됨.
        viewModel.logsNeedingReportCount > 0
    }

    // MARK: - Empty State

    private var reportEmptyState: some View {
        VStack(spacing: DiveSpacing.xl) {
            Spacer().frame(height: DiveSpacing.xxxl)

            ZStack {
                Circle()
                    .fill(DiveColors.depthAdaptive.opacity(0.1))
                    .frame(width: 100, height: 100)
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.largeTitle)
                    .foregroundColor(DiveColors.depthAdaptive.opacity(0.6))
            }

            VStack(spacing: DiveSpacing.sm) {
                Text("report.list.empty.title".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)

                Text("report.list.empty.desc".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }

            if viewModel.logsNeedingReportCount > 0 {
                Button {
                    // v1.2 (2026-06 실사용 잔여): .expired는 생성 대신 페이월 라우팅 (뷰모델에도 동일 가드).
                    // v2.2 (§13): 권한 게이트 — 구매 이력 없는 기본 보관함 사용자 포함.
                    if !SubscriptionManager.shared.allows(.aiReportGeneration) {
                        showExpiredPaywall = true
                    } else {
                        viewModel.generateMissingReports()
                    }
                } label: {
                    HStack(spacing: DiveSpacing.sm) {
                        if viewModel.isGeneratingReport {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "doc.text.magnifyingglass")
                        }
                        Text(viewModel.isGeneratingReport ? "report.analyzing".localized : "report.analyze_all".localized)
                            .font(DiveTypography.Phone.body.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, DiveSpacing.xxl)
                    .padding(.vertical, DiveSpacing.md)
                    .background(DiveColors.accentProminent)
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                }
                .disabled(viewModel.isGeneratingReport)
                .padding(.top, DiveSpacing.sm)

                Text(String(format: "report.analyze_count".localized, viewModel.logsNeedingReportCount))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Generate All Button

    private var generateAllButton: some View {
        let missingCount = viewModel.logsNeedingReportCount

        return Button {
            // v1.2 (2026-06 실사용 잔여): .expired는 생성 대신 페이월 라우팅 (뷰모델에도 동일 가드).
            // v2.2 (§13): 권한 게이트 — 구매 이력 없는 기본 보관함 사용자 포함.
            if !SubscriptionManager.shared.allows(.aiReportGeneration) {
                showExpiredPaywall = true
            } else {
                viewModel.generateMissingReports()
            }
        } label: {
            HStack(spacing: DiveSpacing.sm) {
                if viewModel.isGeneratingReport {
                    ProgressView()
                        .tint(DiveColors.depthAdaptive)
                } else {
                    Image(systemName: "doc.text.magnifyingglass")
                        .foregroundColor(DiveColors.depthAdaptive)
                }
                Text(viewModel.isGeneratingReport ? "report.analyzing".localized : String(format: "report.analyze_missing".localized, missingCount))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.depthAdaptive)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DiveSpacing.md)
            .background(DiveColors.depthAdaptive.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .stroke(DiveColors.depthAdaptive.opacity(0.3), lineWidth: 1)
            )
        }
        .disabled(viewModel.isGeneratingReport)
    }
}

// MARK: - Score Methodology Sheet (XAI: 점수 산정 기준 설명)

struct ScoreMethodologySheet: View {
    @Environment(\.dismiss) private var dismiss

    private let riskWeights: [(key: String, weight: Int)] = [
        ("methodology.weight.hr", 30),
        ("methodology.weight.ascent", 25),
        ("methodology.weight.depth", 20),
        ("methodology.weight.repetitive", 15),
        ("methodology.weight.thermal", 10),
    ]

    private let penaltyRules: [String] = [
        "methodology.penalty.rapid_ascent",
        "methodology.penalty.ndl",
        // v1.1.7 (출시 감사): 감압 의무 감점(DiveAnalytics의 `breakdown.deco_obligation`,
        //   1분당 -5점)이 방법론 시트에만 빠져 있었다 — 가장 무거운 감점 항목인데
        //   "이 점수는 어떻게 나왔나"를 설명하는 화면이 그 항목을 언급하지 않았다.
        "methodology.penalty.deco",
        "methodology.penalty.yoyo",
        "methodology.penalty.hr_spike",
        "methodology.penalty.high_risk",
    ]

    /// v2.1 (2026-09-22, 단위 점검): 키가 아니라 **완성된 문장**이다. '적정 상승속도' 안내는 구간을 %@로 받는다 —
    ///   종전에는 "7-11m/min"이 14개 언어에 글자로 박혀 있어 피트 사용자도 미터 기준을 읽었다. 구간 값은 채점 규칙과
    ///   같은 상수(DiveReport.goodAscentRangeMpm)에서 온다.
    private var bonusRules: [String] {
        let range = DiveReport.goodAscentRangeMpm
        return [
            "methodology.bonus.stable_hr".localized,
            String(format: "methodology.bonus.good_ascent".localized,
                   UnitConversion.formatAscentRateRange(range.lowerBound, range.upperBound,
                                                        unit: AppSettings.persistedDepthUnit)),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DiveSpacing.xxl) {
                    // Risk Index 가중치
                    VStack(alignment: .leading, spacing: DiveSpacing.md) {
                        Text("methodology.risk_weights".localized)
                            .font(DiveTypography.Phone.sectionHeader)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)

                        ForEach(riskWeights, id: \.key) { item in
                            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                                HStack {
                                    Text(NSLocalizedString(item.key, comment: ""))
                                        .font(DiveTypography.Phone.label)
                                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    Spacer()
                                    Text("\(item.weight)%")
                                        .font(DiveTypography.Phone.label)
                                        .monospacedDigit()
                                        .foregroundColor(DiveColors.depthAdaptive)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro)
                                            .fill(DiveColors.chartGrid)  // v3.5: gray→semantic
                                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro)
                                            .fill(DiveColors.depthAdaptive)
                                            .frame(width: geo.size.width * CGFloat(item.weight) / 100.0)
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }

                    Divider()

                    // 감점 기준
                    VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                        Text("methodology.penalty_title".localized)
                            .font(DiveTypography.Phone.sectionHeader)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)

                        ForEach(penaltyRules, id: \.self) { key in
                            HStack(alignment: .top, spacing: DiveSpacing.sm) {
                                Image(systemName: "minus.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(DiveColors.statAmber)
                                    .padding(.top, DiveSpacing.xxs)
                                Text(NSLocalizedString(key, comment: ""))
                                    .font(DiveTypography.Phone.label)
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    .lineSpacing(2)
                            }
                        }
                    }

                    Divider()

                    // 가산 기준
                    VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                        Text("methodology.bonus_title".localized)
                            .font(DiveTypography.Phone.sectionHeader)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)

                        ForEach(bonusRules, id: \.self) { text in
                            HStack(alignment: .top, spacing: DiveSpacing.sm) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(DiveColors.statEmerald)
                                    .padding(.top, DiveSpacing.xxs)
                                Text(text)
                                    .font(DiveTypography.Phone.label)
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    .lineSpacing(2)
                            }
                        }
                    }

                    Divider()

                    // 면책 조항
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundColor(DiveColors.statAmber)
                        Text("methodology.disclaimer".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .lineSpacing(2)
                    }
                    .padding(DiveSpacing.md)
                    .background(DiveColors.statAmber.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                }
                .padding(.horizontal, DiveSpacing.xl)
                .padding(.vertical, DiveSpacing.lg)
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle("methodology.title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("button.done".localized) {
                        dismiss()
                    }
                    .foregroundColor(DiveColors.depthAdaptive)
                }
            }
        }
    }
}

// MARK: - ═══════════════════════════════════════════
// MARK:   v2.1 (2026-09-22, 전체 점검) — 리포트 화면의 순수 표시 규칙
// MARK:   뷰는 아래 값만 그린다. Audit21G2iosreportTests가 표로 고정한다.
// MARK: ═══════════════════════════════════════════

/// '평균 대비' 타일의 글자와 색.
///   · 심박이 측정되지 않은 리포트(avgHR ≤ 0)는 '--'·중립 — 저장된 hrVsAvg가 −1.0이어도(2.1 이전 리포트) 비교하지 않는다.
///   · 색은 **화면에 찍힌 반올림 값**에서 정한다. 원시 값으로 정하면 +20초가 '+0 min' 초록, +0.1 m가 피트 설정에서 '+0 ft' 초록이 된다.
///     반올림해 0이면 부호 없이 '0'·중립. 심박은 ±5 %까지 중립(기존 임계값을 화면 정수에 적용).
///   · 단위 앞에 공백 — UnitConversion.formatDepth와 최근 리포트 카드의 '8 min' 표기와 같다.
enum ReportComparisonDisplay {
    enum Tone: Equatable { case good, bad, neutral }

    struct Tile: Equatable {
        let text: String
        let tone: Tone
    }

    /// 심박이 평균과 이만큼(%) 이내로 다르면 색을 입히지 않는다.
    static let heartRateNeutralPercent: Double = 5

    static func heartRate(hrVsAvg: Double, avgHR: Double) -> Tile {
        guard avgHR > 0, avgHR.isFinite else { return Tile(text: "--", tone: .neutral) }
        return tile(value: hrVsAvg * 100, fractionDigits: 0, unitSuffix: "%",
                    neutralBand: heartRateNeutralPercent, goodIsNegative: true)
    }

    /// 최대 수심 차이 — 모델 값은 m, 표시는 사용자 단위(m 소수 1자리 · ft 정수).
    static func depth(deltaMeters: Double, unit: DepthUnit) -> Tile {
        let value = unit == .feet ? UnitConversion.depthInFeet(fromMeters: deltaMeters) : deltaMeters
        return tile(value: value, fractionDigits: unit == .feet ? 0 : 1, unitSuffix: " " + unit.symbol,
                    neutralBand: 0, goodIsNegative: false)
    }

    /// 다이브 시간 차이 — 모델 값은 초, 표시는 정수 분.
    static func duration(deltaSeconds: Double) -> Tile {
        tile(value: deltaSeconds / 60, fractionDigits: 0, unitSuffix: " " + "unit.min".localized,
             neutralBand: 0, goodIsNegative: false)
    }

    static func tile(value: Double, fractionDigits: Int, unitSuffix: String,
                     neutralBand: Double, goodIsNegative: Bool) -> Tile {
        guard value.isFinite else { return Tile(text: "--", tone: .neutral) }
        let scale = pow(10, Double(fractionDigits))
        let shown = (value * scale).rounded() / scale          // 화면에 찍히는 값
        let magnitude = UnitConversion.decimal(abs(shown), fractionDigits: fractionDigits)
        guard shown != 0 else { return Tile(text: magnitude + unitSuffix, tone: .neutral) }
        let text = (shown > 0 ? "+" : "-") + magnitude + unitSuffix
        guard abs(shown) > neutralBand else { return Tile(text: text, tone: .neutral) }
        return Tile(text: text, tone: (shown < 0) == goodIsNegative ? .good : .bad)
    }
}

/// 점수 분해 항목의 설명 문구.
///   NDL 접근·감압 의무는 엔진이 **1분당** 감점한다(DiveAnalytics computeScoreBreakdown — count가 분 수). 전에는 모든 항목에
///   `breakdown.count_format`('12 × 5pts', ko '12회 × 5점')을 써서 감압 12분이 '12회'로 읽혔고, 방법론 시트의 '1분당 −5점'과
///   맞지 않았다. 분 항목은 `breakdown.minutes_format`('12 min × 5pts/min')을 쓴다 — 키는 14개 언어에 있었지만 호출부가 없었다.
enum ScoreBreakdownText {
    /// count가 분 수인 감점 항목.
    static let perMinuteKeys: Set<String> = ["breakdown.ndl_approach", "breakdown.deco_obligation"]

    static func description(for item: ScoreBreakdownItem) -> String {
        let label = NSLocalizedString(item.labelKey, comment: "")
        if item.labelKey == "breakdown.high_avg_risk" {
            return String(format: "breakdown.avg_risk_format".localized, item.count)
        }
        if item.pointsPer != 0 && item.count > 0 {
            let format = perMinuteKeys.contains(item.labelKey) ? "breakdown.minutes_format" : "breakdown.count_format"
            return String(format: format.localized, item.count, abs(item.pointsPer)) + " " + label
        }
        return label
    }
}

/// 리포트 목록 카드의 점수 원 — 숫자는 원에 내접하는 폭 안에서만 그리고, 원은 숫자(.title3)와 같이 커진다.
///   'SCORE' 라벨은 원 아래(원 밖)에 둔다 — 56pt 원 안에는 es `PUNTUACIÓN` 한 단어도 들어가지 않는다.
enum ReportCardScoreRing {
    static let baseDiameter: CGFloat = 56
    /// 접근성 최대 크기에서도 카드 헤더(날짜 열 옆)에 남는 상한.
    static let maxDiameter: CGFloat = 104
    static let stroke: CGFloat = 4
    static let numberMinimumScale: CGFloat = 0.7

    static func diameter(scaled: CGFloat) -> CGFloat {
        min(max(scaled, baseDiameter), maxDiameter)
    }

    /// 숫자 줄(높이 ≤ 안쪽 반지름)의 위·아래 끝이 테두리 안에 머무는 폭 — 중심에서 안쪽 반지름의 절반 높이의 현.
    static func numberMaxWidth(diameter: CGFloat) -> CGFloat {
        let innerRadius = diameter / 2 - stroke
        return ScoreRingLayout.chord(diameter: diameter, stroke: stroke, offset: innerRadius / 2)
    }
}

/// 위험도 타임라인 범례의 기하와 항목 — 뷰(ViewThatFits: 한 줄 → 2×2 → 세로 열)와 테스트가 같은 값을 쓴다.
enum RiskLegendLayout {
    struct Entry {
        let key: String
        let color: Color
    }

    static let entries: [Entry] = [
        Entry(key: "report.risk.safe", color: DiveColors.statEmerald),
        Entry(key: "report.risk.moderate", color: DiveColors.statAmber),
        Entry(key: "report.risk.elevated", color: DiveColors.statRose),
        Entry(key: "report.risk.high", color: DiveColors.ndlDanger),
    ]

    static let dotSize: CGFloat = 8
    static let dotSpacing: CGFloat = DiveSpacing.xs
    static let itemSpacing: CGFloat = DiveSpacing.lg
    static let rowSpacing: CGFloat = DiveSpacing.sm
    /// 세로 열에서 라벨 하나가 카드 폭보다 넓을 때(접근성 글자 크기)만 적용되는 축소 하한.
    static let columnMinimumScale: CGFloat = 0.5
    /// 화면 폭 → 범례가 쓸 수 있는 폭: 상세 화면 좌우 여백(xl) + glassCard 안쪽 여백(xl).
    static let horizontalInsets: CGFloat = 2 * DiveSpacing.xl + 2 * DiveSpacing.xl

    static func itemWidth(label: CGFloat) -> CGFloat { dotSize + dotSpacing + label }

    static func rowWidth(labels: [CGFloat]) -> CGFloat {
        labels.reduce(0) { $0 + itemWidth(label: $1) } + itemSpacing * CGFloat(max(labels.count - 1, 0))
    }

    /// 2×2(1행: 0·1, 2행: 2·3) — 열 폭은 그 열에서 가장 넓은 항목.
    static func gridWidth(labels: [CGFloat]) -> CGFloat {
        guard labels.count == 4 else { return .infinity }
        return max(itemWidth(label: labels[0]), itemWidth(label: labels[2])) + itemSpacing
            + max(itemWidth(label: labels[1]), itemWidth(label: labels[3]))
    }

    static func columnWidth(labels: [CGFloat]) -> CGFloat {
        itemWidth(label: labels.max() ?? 0)
    }
}

/// 위험도 타임라인의 VoiceOver 요약 — 평균·최고 위험도(0–100)와 최고치에 처음 닿은 시점.
///   시점은 차트와 같은 축(인덱스 i → i / (n − 1) × 다이브 시간)으로 계산한다. 저장된 타임라인은 다운샘플돼 있을 수 있다.
enum RiskTimelineSummary {
    struct Summary: Equatable {
        let average: Int
        let peak: Int
        let peakSeconds: Int

        var spokenText: String {
            String(format: "a11y.risk_timeline_value".localized, average, peak,
                   Duration.seconds(peakSeconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
        }
    }

    static func make(timeline: [Int], duration: TimeInterval) -> Summary? {
        guard !timeline.isEmpty else { return nil }
        // 평균은 목록 카드의 'R…'·차트 색(dominantColor)과 같은 정수 나눗셈.
        let average = timeline.reduce(0, +) / timeline.count
        var peakIndex = 0
        for i in timeline.indices where timeline[i] > timeline[peakIndex] { peakIndex = i }
        let span = duration.isFinite && duration > 0 ? duration : 0
        let peakSeconds = timeline.count > 1
            ? Int((Double(peakIndex) / Double(timeline.count - 1) * span).rounded())
            : 0
        return Summary(average: average, peak: timeline[peakIndex], peakSeconds: peakSeconds)
    }
}
