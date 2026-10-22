//
//  ImprovedHomeView.swift
//  DiveComputer
//
//  DiveCore Design — Home Tab
//  Logo header + No-Fly Timer + Hero Dive Score + Trend + Core Stats + Recent Dives + Map
//

import SwiftUI

// v1.2 (2026-06 UX): 차트 X축 같은 날 복수 다이빙 구분 헬퍼 — 홈 추세 차트 + AI 점수 히스토리 공용 (iOS 타깃 전용)
enum ChartDayDisambiguator {
    /// 2.2 (lane timezone): '같은 날'의 열쇠 — 다이브 현지 달력의 연·월·일(yyyymmdd). 이 기기 달력의 자정으로 자르면
    ///   발리 23시 다이브와 다음 날 아침 다이브가 귀국 후 같은 날로 묶였다. 시간(HH:mm) 병기는 DiveLocalTime.clock24.
    static func dayKey(_ date: Date, in zone: TimeZone) -> Int {
        let d = DiveLocalTime.localDay(date, in: zone)
        return (d.year ?? 0) * 10_000 + (d.month ?? 0) * 100 + (d.day ?? 0)
    }

    /// 같은 날(다이브 현지 자정 기준) 2회 이상 다이빙한 날짜 집합 — X축 라벨 시간 병기 판단용
    static func duplicateDays(in reports: [DiveReport], zone: (DiveReport) -> TimeZone) -> Set<Int> {
        var counts: [Int: Int] = [:]
        for report in reports {
            counts[dayKey(report.diveDate, in: zone(report)), default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }
}

// v2 polish (2026-07): 홈 화면 구조 지오메트리 상수 — 게이지/디바이더/아이콘 박스/배지 크기를
//   raw 리터럴 대신 한 곳에서 관리(디자인 시스템 토큰과 동일한 원칙). 파일 내 여러 뷰가 공유.
private enum HomeLayout {
    /// Hero 점수 게이지 지름 / 스트로크
    static let gaugeDiameter: CGFloat = 120
    static let gaugeStroke: CGFloat = 8
    /// tap-to-analyze placeholder 문구 폭
    static let heroTapLabelWidth: CGFloat = 100
    /// 미니 스탯/보조 행 아이콘 박스
    static let iconBox: CGFloat = 24
    /// 통계 카드 상단 3-키 구분선 높이
    static let statDividerHeight: CGFloat = 32
    /// 보조 지표 행 디바이더 인셋 — 라벨 리딩 엣지(카드패딩 + 아이콘 + 간격)에 정렬
    static let secondaryDividerInset: CGFloat = DiveSpacing.lg + iconBox + DiveSpacing.md
    /// IconBadge 스케일 세트 — hero/row(큰), 보조(작은)
    static let badgeLarge: CGFloat = 46
    static let badgeSmall: CGFloat = 40
}

struct ImprovedHomeView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    // v1.2 (2026-06 판정) home-timer-perf: No-Fly 1Hz 카운트다운 관찰을 NoFlyTimerSection 서브뷰로 격리.
    // 부모 body가 remainingSeconds를 더는 읽지 않으므로 차트/지도/통계/리스트가 매초 재평가되지 않음.

    @State private var isRefreshing = false
    @State private var showFirstDiveInstruction = false
    @State private var showCloudErrorAlert = false
    @State private var cloudErrorMessage = ""
    @State private var cloudErrorTitle = "home.status.sync_failed"  // v1.1.2: .offline일 땐 차분한 제목으로 전환
    @Environment(\.colorScheme) private var colorScheme

    /// 로그가 1개 이상 있는지 — 모든 데이터 섹션의 게이트
    private var hasLogs: Bool { !viewModel.logs.isEmpty }

    /// v1.1.2 (2026-06) nofly-recheck-after-expiry: 가장 최근(날짜순) 스쿠버 다이브의 비행가능 시각.
    ///   NoFlyEngine 이 이미 계산해 DiveLog.noFlyUntil 에 저장한 값을 그대로 읽는다(감압/노플라이 계산 불변).
    ///   타이머 종료 후 'CLEAR(해제됨)' 표시 여부 판단의 단일 데이터원 — 표시/가시성 전용.
    /// v1.1.4 (2026-07, 실사용 감사): '가장 최근 로그'가 아니라 '가장 최근의 noFlyUntil 보유 로그'를 읽는다 —
    ///   스쿠버 후 noFlyUntil=nil 로그(예: 프리다이브 세션, <3m 제외 세션)가 최신이 되면 카드가 통째로
    ///   사라져 진행 중이던 스쿠버 노플라이 정보가 홈에서 실종됐다(표시 전용, 계산 불변).
    /// v1.1.7: 단일 소스(iPhoneDiveViewModel.recentNoFlyUntil)로 위임 — 복제 제거.
    private var recentNoFlyUntil: Date? { viewModel.recentNoFlyUntil }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xxxl) {   // v1.1.4 (2026-07): 섹션 간격 32pt — 여백 확대, 답답함 제거
                    // v1.1.4 (2026-07, 사용자 피드백): 홈 브랜드 로고 복원 — 디톡스 때 네이티브 large title만 남기며
                    //   로고가 사라졌다는 실기기 피드백 → 로고+워드마크 커스텀 헤더로 복원('DiveCore' 왼쪽에 로고).
                    brandHeader

                    // No-Fly Timer — 로그 유무와 무관하게 항상 표시 (안전 관련)
                    // v1.2 (2026-06 판정) home-timer-perf: 1Hz 갱신을 이 서브뷰 안으로 격리(부모 body 비의존).
                    // 활성 시 동일 카드 렌더, 비활성 시 EmptyView — 기존 if 블록과 레이아웃/간격 동일.
                    // v1.1.2 (2026-06) nofly-recheck-after-expiry: 타이머 종료 후에도 가장 최근 다이브의
                    //   noFlyUntil 이 ~24h 이내로 지났으면 동일 슬롯에 'CLEAR(해제됨)' 상태를 유지한다
                    //   (manager는 만료 시 noFlyEndDate/persist 데이터를 비우므로 로그를 데이터원으로 사용).
                    NoFlyTimerSection(recentNoFlyUntil: recentNoFlyUntil)

                    if hasLogs {
                        // ── Dashboard (데이터가 있을 때만) ──
                        // v1.1.4 (2026-07 프리미엄 리디자인): 정보 우선순위 재배치 (Apple Fitness/Health 참고).
                        //   Hero Score → 최근 다이빙 → 통계 → Performance → 지도.
                        //   최근 다이빙을 통계/차트보다 먼저 — 사용자가 가장 궁금한 '방금 한 다이빙'을 상단에.
                        heroDiveScoreCard
                        recentDivesSection
                        coreStatsGrid
                        // v2.1 (리뉴얼 parity): 추세·지도는 HomeSharedSections로 이동 — Today와 같은 뷰·같은 표시 조건.
                        if HomeScoreTrendSection.isVisible(viewModel.diveReports) {
                            HomeScoreTrendSection(viewModel: viewModel)
                        }
                        if HomeDiveMapSection.hasLocations(viewModel.logs) {
                            HomeDiveMapSection(viewModel: viewModel)
                        }
                    } else {
                        // ── Empty State (데이터 없음) ──
                        fullEmptyStateView
                    }
                }
                .padding(.horizontal, DiveSpacing.xxl)
                .padding(.vertical, DiveSpacing.lg)
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            // v1.1.4 (2026-07): 홈은 로고 포함 커스텀 brandHeader 사용 → 네이티브 타이틀 숨김(inline).
            //   동기화 상태는 toolbar accessory(조용) 유지.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    cloudSyncIndicator
                }
            }
            .refreshable {
                await refreshData()
            }
        }
    }

    // MARK: - Brand Header (로고 + 워드마크)
    // v1.1.4 (2026-07, 사용자 피드백): 디톡스 때 사라진 홈 로고 복원. 로고 칩을 'DiveCore' 워드마크 왼쪽에 배치,
    //   네이티브 large title과 동일한 크기/색으로 맞춘다.
    private var brandHeader: some View {
        HStack(spacing: DiveSpacing.sm) {
            Image("DiveCoreLogo")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
                .accessibilityHidden(true)
            Text("app.name".localized)
                .font(.largeTitle.weight(.bold))
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DiveSpacing.xs)
    }

    // MARK: - Cloud sync status (toolbar accessory)

    @ViewBuilder
    private var cloudSyncIndicator: some View {
        // v1.2 (2026-06 정밀) home-sync-indicator: .idle(아직 sync 안 함)를 .succeeded와
        //   분리. 기존엔 둘 다 초록 "동기화 완료"로 표시돼, iCloud 미사용/최초 미동기화 상태에서도
        //   백업된 것처럼 오인됐다. .idle은 중립(secondary) 점 + "기기에만 저장됨"으로 표시하고,
        //   초록 "동기화 완료"는 실제 성공(.succeeded)일 때만 사용한다.
        let (color, key, errMsg): (Color, String, String?) = {
            switch viewModel.cloudSyncStatus {
            case .syncing:        return (DiveColors.statAmber, "home.status.syncing", nil)
            case .succeeded:      return (DiveColors.statEmerald, "home.status.synced", nil)
            case .idle:           return (DiveColors.iphoneLabelSecondary, "home.status.local_only", nil)
            // v1.1.2 (2026-06): 일시적(네트워크) 실패는 차분한 amber 'OFFLINE'(빨강 '동기화 실패' 아님).
            //   탭하면 친화 메시지("온라인 시 자동 백업") — 원시 CKError 노출 안 함. 자동 재시도됨.
            case .offline(let msg): return (DiveColors.statAmber, "home.status.offline", msg)
            case .failed(let msg):  return (DiveColors.statRose, "home.status.sync_failed", msg)
            }
        }()
        // v1.1.2 (2026-06) localonly-chip-actionable: .idle("LOCAL ONLY")는 iCloud 백업을
        //   켤 수 있는 경로가 없어 막다른 길이었다 → 칩 자체를 CloudBackupSettingsView로 가는
        //   NavigationLink로 만들어(현재 홈 NavigationStack 내에서 push) 백업 설정으로 안내한다.
        //   .succeeded/.syncing/.failed 동작은 기존 그대로(실패만 오류 alert).
        let isIdle: Bool = { if case .idle = viewModel.cloudSyncStatus { return true }; return false }()
        // v1.1.4 (2026-06 마무리): 툴바 compact accessory — 현지화된 긴 상태 문구(독/러/이에서 내비바
        //   답답·잘림)를 표시하지 않고, 상태를 색+iCloud 심볼로만 전달한다. 전체 문구는 아래
        //   accessibilityLabel(상태) + accessibilityHint(상세/안내)로 유지(VoiceOver·탭 후 화면에서 노출).
        //   44x44 탭 타깃 + contentShape. idle 셰브런/실패 info 아이콘은 심볼 자체로 대체.
        let statusIcon: String = {
            switch viewModel.cloudSyncStatus {
            case .syncing:   return "arrow.clockwise.icloud"
            case .succeeded: return "checkmark.icloud"
            case .idle:      return "icloud"
            case .offline:   return "icloud.slash"
            case .failed:    return "exclamationmark.icloud"
            }
        }()
        let chip = Image(systemName: statusIcon)
            .font(.body)
            .foregroundColor(color)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        Group {
            if isIdle {
                // 막다른 길 제거: 탭 시 iCloud 백업 설정으로 이동(백업 활성화 경로 제공).
                NavigationLink {
                    CloudBackupSettingsView(vm: viewModel)
                } label: {
                    chip
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("home.status.local_only.hint".localized))
            } else if let msg = errMsg {
                // failed/offline — 상호작용(상세 alert + 재시도). errMsg가 있을 때만 Button.
                Button {
                    cloudErrorMessage = msg
                    // v1.1.2: 일시적(.offline)은 '동기화 실패'가 아니라 차분한 'OFFLINE' 제목으로.
                    if case .offline = viewModel.cloudSyncStatus {
                        cloudErrorTitle = "home.status.offline"
                    } else {
                        cloudErrorTitle = "home.status.sync_failed"
                    }
                    showCloudErrorAlert = true
                } label: {
                    chip
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(msg))
            } else {
                // v1.1.4 (2026-06): succeeded/syncing 같은 비상호작용 상태는 plain Image로 분기.
                //   이전엔 .disabled(errMsg == nil) Button이라 iOS가 아이콘을 ~30% 불투명도로 흐리게
                //   렌더해(QA 확인) 상태 색이 잘 안 보였다. 탭 동작이 없으므로 Image가 정답(전체 불투명도 유지).
                chip
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(key.localized))
        .alert(cloudErrorTitle.localized, isPresented: $showCloudErrorAlert) {
            Button("home.cloud_error.retry".localized) {
                Task { await viewModel.prepareCloudSync() }
            }
            Button("general.close".localized, role: .cancel) { }
        } message: {
            Text(cloudErrorMessage)
        }
    }

    // MARK: - No-Fly Timer Card (NoFlyTimerSection 서브뷰로 이동 — home-timer-perf 격리)

    // v1.2 (2026-06 판정) home-timer-perf: 본문은 NoFlyTimerSection 으로 분리됨(이 파일 하단).
    // 시각/레이아웃 불변 — 1Hz @Published 관찰 범위만 작은 서브뷰로 축소.

    // MARK: - Hero Dive Score Card

    private var heroDiveScoreCard: some View {
        let latestLog = viewModel.logs.first
        // 프리다이브가 최신 로그면 전용 히어로(AI 점수 없음) — 옛 스쿠버 점수 잔존 방지.
        if let log = latestLog, (log.diveMode ?? .scuba) == .freedive {
            return AnyView(freediveHeroCard(log))
        }
        // 점수는 '최신 로그에 매칭된 리포트'만 사용 — diveReports.first(과거 리포트)로 인한 스테일 점수 방지.
        // P1 재검증: 합성 리포트는 히어로 점수에서 제외(DiveReportPolicy — 리포트 없음과 동일 취급).
        let latestReport = latestLog.flatMap { viewModel.report(for: $0) }
            .flatMap { DiveReportPolicy.isSynthetic($0) ? nil : $0 }
        let score = latestReport?.diveScore ?? 0
        let hasReport = latestReport != nil
        return AnyView(heroDiveScoreCardBody(latestReport: latestReport, latestLog: latestLog, score: score, hasReport: hasReport))
    }

    /// 프리다이브 최신 로그용 히어로 — 점수 대신 세션 요약(잠수 수·최대 수심·총 시간).
    private func freediveHeroCard(_ log: DiveLog) -> some View {
        let subs = log.freediveSubDives ?? []
        let maxD = subs.map(\.maxDepth).max() ?? log.maxDepth
        let isApnea = !subs.isEmpty && subs.allSatisfy { $0.maxDepth <= 0.01 }
        let fdColor = DiveMode.freedive.primaryColor
        return NavigationLink {
            DiveLogDetailView(log: log, report: nil, viewModel: viewModel)
        } label: {
            VStack(spacing: DiveSpacing.lg) {
                HStack(spacing: DiveSpacing.md) {
                    IconBadge(icon: "wind", color: fdColor, size: HomeLayout.badgeLarge)
                    VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                        Text("freedive.session.title".localized)
                            .font(DiveTypography.Phone.cardTitle)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text(DiveLocalTime.format(log.date, .dateTime.month().day().hour().minute(), in: log.displayTimeZone))
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote).foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                HStack(spacing: DiveSpacing.xl) {
                    heroMiniStat(icon: "wind", label: "freedive.stat.dives".localized,
                                 value: "\(subs.count)", unit: "", color: DiveColors.iphoneLabelSecondary)
                    if !isApnea {
                        heroMiniStat(icon: "arrow.down.to.line", label: "home.max_depth_label".localized,
                                     value: UnitConversion.formatDepth(maxD, unit: viewModel.settings.depthUnit, withSymbol: false),
                                     unit: viewModel.settings.depthUnit.symbol, color: DiveColors.iphoneLabelSecondary)
                    }
                    // v2.0 (UX): 60초 미만 세션이 "0 min"으로 표시되던 문제 — 1분 미만은 m:ss로 표기.
                    heroMiniStat(icon: "timer", label: "log.dive_time".localized,
                                 value: log.duration >= 60
                                     ? "\(Int(log.duration / 60))"
                                     : String(format: "0:%02d", Int(log.duration)),
                                 unit: log.duration >= 60 ? "unit.min".localized : "",   // v1.1.5: 하드코딩 "min" → 로컬라이즈
                                 color: DiveColors.iphoneLabelSecondary)
                    Spacer(minLength: 0)
                }
            }
            // v2 polish: 프리다이브 히어로도 스쿠버 히어로와 동일한 hero surface(불변 상단 위계).
            //   프리다이브 아이덴티티는 cardAccent(fdColor)로 유지.
            .premiumCard(.hero)
            .cardAccent(fdColor)
        }
        .pressAnimation()
    }

    @ViewBuilder
    private func heroDiveScoreCardBody(latestReport: DiveReport?, latestLog: DiveLog?, score: Int, hasReport: Bool) -> some View {
        let content = heroDiveScoreCardContent(latestReport: latestReport, latestLog: latestLog, score: score, hasReport: hasReport)
            .premiumCard(.hero)   // v1.1.4 (2026-07): Hero surface(밝은 레이어) + 큰 라운드 — 최상위 주목도
            .accessibilityElement(children: .combine)
            .accessibilityLabel(hasReport
                ? String(format: "a11y.dive_score".localized, score) + ", " + DiveScoreLabel.label(for: score)
                : "home.hero.tap_to_analyze".localized)

        if !hasReport, let log = latestLog {
            NavigationLink {
                DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
            } label: {
                content
            }
            // P2 Motion: 히어로 카드 탭 시 press 피드백 (scale + opacity + 햅틱)
            .pressAnimation()
        } else {
            content
        }
    }

    @ViewBuilder
    private func heroDiveScoreCardContent(latestReport: DiveReport?, latestLog: DiveLog? = nil, score: Int, hasReport: Bool) -> some View {
        // v1.1.5 (2026-07): 분석 전(latestReport == nil)에는 리포트 대신 로그 값으로 폴백,
        //   그래도 없으면 "--" — 방금 20m 다이빙 후 "0.0m/0min"을 보여주던 문제 수정.
        //   HR은 로그에 없어 리포트 유효값(>0)일 때만 표시.
        let heroDepth: String = {
            guard let d = latestReport?.maxDepth ?? latestLog?.maxDepth else { return "--" }
            return UnitConversion.formatDepth(d, unit: viewModel.settings.depthUnit, withSymbol: false)
        }()
        let heroDurationSec: TimeInterval? = latestReport?.duration ?? latestLog?.duration
        let heroDuration: String = heroDurationSec.map { "\(Int($0 / 60))" } ?? "--"
        let heroHR: String = {
            guard let hr = latestReport?.avgHR, hr > 0 else { return "--" }
            return "\(Int(hr))"
        }()
        VStack(alignment: .leading, spacing: DiveSpacing.xl) {
            // ── Score gauge + mini stats — 카드 좌측 스파인에 정렬(요약/디스클레이머/링크와 동일 좌변) ──
            HStack(alignment: .center, spacing: DiveSpacing.xl) {
                // Circular gauge — optical frame
                ZStack {
                    // Track
                    Circle()
                        .stroke(DiveColors.iphoneMuted, lineWidth: HomeLayout.gaugeStroke)
                        .frame(width: HomeLayout.gaugeDiameter, height: HomeLayout.gaugeDiameter)

                    if hasReport {
                        // Score arc
                        Circle()
                            .trim(from: 0, to: CGFloat(score) / 100)
                            .stroke(
                                DiveColors.scoreColor(for: score),
                                style: StrokeStyle(lineWidth: HomeLayout.gaugeStroke, lineCap: .round)
                            )
                            .frame(width: HomeLayout.gaugeDiameter, height: HomeLayout.gaugeDiameter)
                            .rotationEffect(.degrees(-90))

                        // Score number — v1.1.4 (2026-07): 게이지 중앙 점수 (Dynamic Type scoreValue).
                        //   안전 우선순위상 활성 No-Fly 타이머(heroValue)가 지배하도록 점수는 한 단계 아래
                        //   scoreValue(title)로 — placeholder '—' 분기와 동일 토큰. 게이지 링/색/호가 시각 위계를 보강.
                        VStack(spacing: DiveSpacing.xxs) {
                            Text("\(score)")
                                .font(DiveTypography.Phone.scoreValue)
                                .foregroundColor(DiveColors.scoreColor(for: score))
                                .monospacedDigit()
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                            // 등급 문구(색각 대비 — v2.1에서 기호는 뺐다, DiveScoreLabel 주석)
                            Text(DiveScoreLabel.label(for: score))
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.scoreColor(for: score))
                        }
                    } else if viewModel.isGeneratingReport {
                        VStack(spacing: DiveSpacing.xs) {
                            ProgressView()
                                .tint(DiveColors.statCyan)
                                .scaleEffect(1.2)
                            Text("report.analyzing".localized)
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.statCyan)
                        }
                    } else {
                        VStack(spacing: DiveSpacing.xs) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.title)
                                .foregroundColor(DiveColors.statCyan.opacity(0.8))
                            Text("—")
                                .font(DiveTypography.Phone.scoreValue)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                            Text("home.hero.tap_to_analyze".localized)
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.statCyan)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .frame(maxWidth: HomeLayout.heroTapLabelWidth)
                        }
                    }
                }

                // 3 mini stats — 게이지와 시각적 균형
                VStack(alignment: .leading, spacing: DiveSpacing.lg) {
                    heroMiniStat(
                        icon: "arrow.down.to.line",
                        label: "home.max_depth_label".localized,
                        value: heroDepth,
                        unit: viewModel.settings.depthUnit.symbol,
                        color: DiveColors.iphoneLabelSecondary
                    )
                    heroMiniStat(
                        icon: "timer",
                        label: "log.dive_time".localized,
                        value: heroDuration,
                        unit: "unit.min".localized,   // v1.1.5: 하드코딩 "min" → 로컬라이즈(로그북과 표기 통일)
                        color: DiveColors.iphoneLabelSecondary
                    )
                    heroMiniStat(
                        icon: "heart.fill",
                        label: "report.metric.avg_hr".localized,
                        value: heroHR,
                        unit: "unit.bpm".localized,   // v1.1.5: 하드코딩 "bpm" → 로컬라이즈
                        color: DiveColors.iphoneLabelSecondary
                    )
                }

                Spacer(minLength: 0)
            }

            // AI interpretation text
            if let report = latestReport {
                HStack(alignment: .top, spacing: DiveSpacing.sm) {
                    Rectangle()
                        .fill(DiveColors.statCyan)
                        .frame(width: DiveSpacing.xxs, height: DiveSpacing.xxxl)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))

                    Text(report.localizedSummary)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineLimit(2...4)
                        .truncationMode(.tail)
                }

                // v1.2 (2026-06 UX): 점수 오해 방지 보조 라벨 — 통계 지표일 뿐 안전 판정이 아님을 명시
                Text("dive_score.disclaimer".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // View all link
                NavigationLink {
                    DiveReportListView(viewModel: viewModel)
                } label: {
                    HStack(spacing: DiveSpacing.xs) {
                        Text("home.view_reports".localized)
                            .font(DiveTypography.Phone.label)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                    }
                    .foregroundColor(DiveColors.statCyan)
                    // v5 r (2026-05-29): 인라인 텍스트 링크 히트영역 44pt 확보 (provable minHeight)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func heroMiniStat(icon: String, label: String, value: String, unit: String, color: Color) -> some View {
        HStack(spacing: DiveSpacing.sm) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(color)
                .frame(width: HomeLayout.iconBox, height: HomeLayout.iconBox)

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                HStack(alignment: .lastTextBaseline, spacing: DiveSpacing.xxs) {
                    Text(value)
                        .font(DiveTypography.Phone.secondaryValue)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .monospacedDigit()
                    Text(unit)
                        .font(DiveTypography.Phone.unitText)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
        }
    }

    // MARK: - Dive statistics (single grouped summary card — Apple Health style)

    private var coreStatsGrid: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            SectionHeader(icon: "chart.bar.fill", title: "home.dive_statistics".localized)

            // v1.1.4 (2026-06 구조 디톡스): 6개 글래스 타일 그리드 → 단일 grouped 통계 카드.
            //   상단 3 핵심 지표(다이브/시간/최대수심) 인라인 요약 + 보조 지표 compact row. 카드 1개로
            //   '대시보드 타일 더미' 느낌 제거(장식색/cardAccent 없음, Apple Health 요약 톤).
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    keyStat(value: "\(viewModel.totalDives)", unit: "",
                            label: "home.total_dives_label".localized)
                    statDivider
                    keyStat(value: formatTotalTime(viewModel.totalDiveTime),
                            unit: formatTotalTimeUnit(viewModel.totalDiveTime),
                            label: "home.total_time_label".localized)
                    statDivider
                    // v1.1.5 (2026-07): raw String(format:"%.1f")는 항상 마침표라 콤마 로케일(de/fr/es/it/nl/pt-BR/ru/pl)에서
                    //   '18.5'로 나와 로그북·리포트의 '18,5'(formatDepth 경유)와 같은 화면에서도 어긋났다 → 로케일 인지 포맷터로 통일.
                    keyStat(value: maxDepthText,
                            unit: depthUnitLabel,
                            label: "stats.scuba_max_depth".localized)
                }
                .padding(.vertical, DiveSpacing.md)
                .padding(.horizontal, DiveSpacing.lg)

                Divider()

                secondaryStatRow(icon: "square.3.layers.3d",
                                 label: "stats.scuba_avg_depth".localized,
                                 value: "\(averageDepthText) \(depthUnitLabel)")   // v2.0.1: formatDepth 경유(피트 정수)
                Divider().padding(.leading, HomeLayout.secondaryDividerInset)
                secondaryStatRow(icon: "thermometer.medium",
                                 label: "home.avg_temp_label".localized,
                                 value: "\(displayAverageTemp) \(tempUnitLabel)")
                Divider().padding(.leading, HomeLayout.secondaryDividerInset)
                secondaryStatRow(icon: "lungs.fill",
                                 label: "home.avg_sac_label".localized,
                                 value: "\(UnitConversion.decimal(averageSAC)) L/min")   // v1.1.5: 로케일 소수 구분자
            }
            .glassCard(padding: 0)
        }
    }

    /// 통계 카드 상단 3 핵심 지표 셀 (인라인 요약)
    /// v1.1.4 (2026-07 프리미엄 리디자인): 플래그십 큰 숫자(metricNumber 30pt) + 작은 단위(unitSmall) —
    ///   Apple Fitness/Health 계열 "20.3 m" 표현. 기존 statValue(title3 ~20pt) 대비 시각 위계 강화.
    private func keyStat(value: String, unit: String, label: String) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            MetricValue(value: value, unit: unit,
                        valueFont: DiveTypography.Phone.metricNumber,
                        unitFont: DiveTypography.Phone.unitSmall)
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(unit.isEmpty ? value : "\(value) \(unit)")"))
    }

    private var statDivider: some View {
        Rectangle()
            .fill(DiveColors.iphoneCardBorder)
            .frame(width: 1, height: HomeLayout.statDividerHeight)
    }

    /// 통계 카드 보조 지표 compact row (label … value)
    private func secondaryStatRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(width: HomeLayout.iconBox)
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }

    // MARK: - Recent Dives Section

    private var recentDivesSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            HStack {
                SectionHeader(icon: "clock.arrow.circlepath", title: "home.recent_dives".localized)
                Spacer()
                NavigationLink {
                    DiveLogListView(viewModel: viewModel)
                } label: {
                    Text("home.view_all_data".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.statCyan)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }

            if viewModel.logs.isEmpty {
                emptyStateView
            } else {
                VStack(spacing: DiveSpacing.md) {
                    ForEach(viewModel.logs.prefix(3)) { log in
                        NavigationLink {
                            DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
                        } label: {
                            FigmaRecentDiveCard(log: log, report: viewModel.report(for: log), depthUnit: viewModel.settings.depthUnit)
                        }
                        .pressAnimation()
                    }
                }
            }
        }
    }

    // MARK: - Empty State (전체 화면용 — 로그 0개)

    private var fullEmptyStateView: some View {
        VStack(spacing: DiveSpacing.xxxl) {
            Spacer()
                .frame(height: DiveSpacing.xxxl)

            // 아이콘 + 메시지
            VStack(spacing: DiveSpacing.xl) {
                ZStack {
                    Circle()
                        .fill(DiveColors.statCyan.opacity(0.12))
                        .frame(width: 100, height: 100)
                    Image(systemName: "water.waves")
                        .font(.largeTitle)
                        .foregroundColor(DiveColors.statCyan.opacity(0.5))
                }

                VStack(spacing: DiveSpacing.sm) {
                    Text("home.empty_title".localized)
                        .font(DiveTypography.Phone.primaryValue)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text("home.empty_subtitle".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }

                // ── 첫 다이빙 CTA 버튼 ──
                Button {
                    showFirstDiveInstruction = true
                } label: {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: "applewatch.radiowaves.left.and.right")
                            .font(.body)
                        Text("home.start_first_dive".localized)
                            .font(DiveTypography.Phone.body)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, DiveSpacing.xl)
                    .padding(.vertical, DiveSpacing.md)
                    // v1.2 (2026-06 UX): 흰 글자 대비 — 라이트 statCyan 3.68:1 → accentProminent 6.06:1 (다크 불변)
                    .background(DiveColors.accentProminent)
                    .clipShape(Capsule())
                }
                .pressAnimation()
                .alert("home.start_first_dive".localized, isPresented: $showFirstDiveInstruction) {
                    Button("button.ok".localized, role: .cancel) { }
                } message: {
                    Text("home.first_dive_instruction".localized)
                }
            }

            // 액션 카드들 — 위계 차등: Plan은 시안 CTA(주), Watch 설정은 차분한 보조 행.
            //   공용 premiumCard(.compact)로 통일 — 손수 만든 background+overlay+cornerRadius 제거.
            VStack(spacing: DiveSpacing.md) {
                // 다이빙 플래너로 이동 (주 액션 — 시안 강조)
                NavigationLink {
                    DivePlannerView(viewModel: viewModel)
                } label: {
                    HStack(spacing: DiveSpacing.lg) {
                        IconBadge(icon: "map.fill", color: DiveColors.statCyan, size: HomeLayout.badgeLarge)
                        VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                            Text("home.empty_plan_title".localized)
                                .font(DiveTypography.Phone.cardTitle)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Text("home.empty_plan_desc".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(DiveColors.statCyan)
                    }
                    .premiumCard(.compact)
                }
                .pressAnimation()

                // Watch 연결 안내 (보조 액션 — 차분하게)
                NavigationLink {
                    WatchSettingsView(vm: viewModel)
                } label: {
                    HStack(spacing: DiveSpacing.lg) {
                        IconBadge(icon: "applewatch", color: DiveColors.iphoneLabelSecondary, size: HomeLayout.badgeSmall)
                        VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                            Text("home.empty_watch_title".localized)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                            Text("home.empty_watch_desc".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    .premiumCard(.compact)
                }
                .pressAnimation()
            }

            Spacer()
                .frame(height: DiveSpacing.xl)
        }
    }

    /// recentDivesSection 내부 빈 상태 (더 이상 사용되지 않지만 안전하게 보존)
    private var emptyStateView: some View {
        VStack(spacing: DiveSpacing.lg) {
            ZStack {
                Circle()
                    .fill(DiveColors.iphoneMuted)
                    .frame(width: 80, height: 80)
                Image(systemName: "figure.pool.swim")
                    .font(.largeTitle)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            Text("home.no_dives".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text("home.start_diving".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xxxl + DiveSpacing.lg)
        .glassCard(padding: DiveSpacing.xxl)
    }

    // MARK: - Helpers

    // MARK: Unit-Aware Display Properties

    private var isFeetMode: Bool {
        viewModel.settings.depthUnit == .feet
    }

    private var isFahrenheit: Bool {
        viewModel.settings.temperatureUnit == .fahrenheit
    }

    private var depthUnitLabel: String {
        isFeetMode ? "ft" : "m"
    }

    private var tempUnitLabel: String {
        isFahrenheit ? "°F" : "°C"
    }

    private func metersToFeet(_ m: Double) -> Double {
        UnitConversion.depthInFeet(fromMeters: m)
    }

    private func celsiusToFahrenheit(_ c: Double) -> Double {
        UnitConversion.celsiusToFahrenheit(c)
    }

    /// 깊이 통계는 스쿠버 로그만 — 로그북/프로필과 일관(프리다이브 깊이 종목 혼입 방지).
    private var maxDepthMeters: Double {
        viewModel.logs.filter { ($0.diveMode ?? .scuba) != .freedive }
            .max(by: { $0.maxDepth < $1.maxDepth })?.maxDepth ?? 0
    }

    /// v2.0.1 (감사 P2): 수심 표시는 **반드시 UnitConversion.formatDepth 경유**다 — 피트는 정수,
    ///   미터는 소수 1자리가 이 앱의 규약이다. 종전에는 미리 피트로 변환한 값을 decimal(기본 1자리)로
    ///   찍어, **같은 화면**의 최근 다이브 카드(formatDepth → 피트 정수)와 어긋났다: "60.7 ft" vs "61 ft".
    ///   (v1.1.5가 로케일 소수 구분자를 고치면서 decimal로 옮겼는데, 그때 피트 자릿수 규약을 잃었다.)
    private var maxDepthText: String {
        UnitConversion.formatDepth(maxDepthMeters, unit: viewModel.settings.depthUnit, withSymbol: false)
    }

    private var averageDepthText: String {
        UnitConversion.formatDepth(averageDepth, unit: viewModel.settings.depthUnit, withSymbol: false)
    }

    private var displayAverageTemp: String {
        let temps = viewModel.logs.compactMap(\.waterTempAvg)
        guard !temps.isEmpty else { return "--" }
        let avgC = temps.reduce(0.0, +) / Double(temps.count)
        let value = isFahrenheit ? celsiusToFahrenheit(avgC) : avgC
        return String(format: "%.0f", value)
    }

    private var averageDepth: Double {
        // 깊이 통계는 스쿠버 로그만 — 프리다이브(STA/DYN 수심 0)가 평균을 왜곡하지 않게(로그북과 일관).
        let logs = viewModel.logs.filter { ($0.diveMode ?? .scuba) != .freedive }
        guard !logs.isEmpty else { return 0 }
        return logs.reduce(0.0) { $0 + $1.avgDepth } / Double(logs.count)
    }


    private var averageSAC: Double {
        let reports = viewModel.diveReports
        guard !reports.isEmpty else { return 0 }
        let sacs = reports.flatMap(\.sacProfiles).map(\.estimatedSAC)
        guard !sacs.isEmpty else { return 0 }
        return sacs.reduce(0.0, +) / Double(sacs.count)
    }

    private func refreshData() async {
        // v5 r (2026-05-29): 가짜 sleep → 실제 CloudKit 동기화. 당겨서 새로고침이 실동작.
        isRefreshing = true
        await viewModel.prepareCloudSync(force: true)
        isRefreshing = false
    }

    private func formatTotalTime(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        if hours > 0 { return "\(hours)" }
        return "\(minutes)"
    }

    private func formatTotalTimeUnit(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        // v1.1.5 (2026-07): 하드코딩 "h"/"min" → 로컬라이즈(컴팩트 폼으로 스탯 레이아웃 보호).
        return hours > 0 ? "unit.hour_short".localized : "unit.min".localized
    }
}

// MARK: - No-Fly Timer Section (home-timer-perf 격리 서브뷰)
//
// v1.2 (2026-06 판정) home-timer-perf: NoFlyLiveActivityManager.remainingSeconds 는 displayTimer 로
// 매초 갱신되는 @Published 값이다. 이 1Hz 관찰을 ImprovedHomeView 전체 body 가 아니라 이 작은
// 서브뷰에만 두어, 매초 무효화 대상을 카드 한 장으로 한정한다(차트/지도/통계/리스트는 비의존).
// 시각/레이아웃/색상은 기존 noFlyTimerCard 와 완전히 동일 — 렌더 빈도만 분리한다.
struct NoFlyTimerSection: View {
    @ObservedObject private var noFlyManager = NoFlyLiveActivityManager.shared

    // v1.1.2 (2026-06) nofly-recheck-after-expiry: 가장 최근 다이브의 비행가능 시각(없으면 nil).
    //   타이머가 비활성일 때 'CLEAR(해제됨)' 카드 표시 판단에만 사용 — 매초 갱신과 무관(1Hz 격리 유지).
    let recentNoFlyUntil: Date?

    /// CLEAR 카드를 유지할 만료 후 유예 시간 (~24h). 이후엔 슬롯에서 완전히 사라진다(기존 동작).
    private let clearGrace: TimeInterval = 24 * 60 * 60

    var body: some View {
        // 기존 부모 게이트(if noFlyManager.isActive, noFlyManager.remainingSeconds > 0) 를 여기로 이동.
        if noFlyManager.isActive, noFlyManager.remainingSeconds > 0 {
            noFlyTimerCard
        } else if let clearedAt = recentNoFlyUntil,
                  clearedAt <= Date(),
                  Date().timeIntervalSince(clearedAt) <= clearGrace {
            // v1.1.2 (2026-06) nofly-recheck-after-expiry: 노플라이 창이 막 끝났을 때(만료~24h 이내)
            //   슬롯을 비우지 않고 'CLEAR(해제됨, <시각>)' 컴팩트 상태를 유지 → 사용자가 다시 확인 가능.
            noFlyClearCard(clearedAt: clearedAt)
        }
    }

    /// 만료 후 ~24h 동안 같은 슬롯에 표시되는 컴팩트 'CLEAR' 카드 (표시/가시성 전용, 감압 계산 무관).
    @ViewBuilder
    private func noFlyClearCard(clearedAt: Date) -> some View {
        if UIRenewal.datumSurfaces {
            noFlyEndedCardDatum(clearedAt: clearedAt)
        } else {
            noFlyClearCardLegacy(clearedAt: clearedAt)
        }
    }

    /// Datum(datumSurfaces, 오너 §1.3·§6): 최소 대기가 끝난 상태는 **중립**으로 그린다 — 위젯(SurfaceWidgetLogic의 종료 =
    ///   중립, 체크마크 없음)과 같은 판단이다. 초록 비행기·인증 씰은 '비행해도 된다'는 판정으로 읽혔고(v1.1.4 안전 리뷰가
    ///   캡션으로만 누그러뜨렸다), 최소 대기 종료는 판정이 아니라 지침 시간이 지났다는 사실이다. 문구·캡션·시각은 그대로.
    private func noFlyEndedCardDatum(clearedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "airplane")
                    .font(.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .accessibilityHidden(true)
                Text("nofly.title".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
            }
            HStack(spacing: DiveSpacing.xs) {
                Text("nofly.clear".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(String(format: "nofly.cleared_label".localized,
                            clearedAt.formatted(date: .abbreviated, time: .shortened)))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
            }
            Text("log.no_fly.dan_standard".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .glassCard()
    }

    private func noFlyClearCardLegacy(clearedAt: Date) -> some View {
        let accentColor = DiveColors.statEmerald   // vivid green — 비행 가능(데이터 신선도 유지)
        return VStack(spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "airplane")
                    .font(.caption)
                    .foregroundColor(accentColor)
                Text("nofly.title".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(accentColor)
                Spacer()
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundColor(accentColor)
            }
            HStack(spacing: DiveSpacing.xs) {
                Text("nofly.clear".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(accentColor)
                Text(String(format: "nofly.cleared_label".localized,
                            clearedAt.formatted(date: .abbreviated, time: .shortened)))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
            }

            // v1.1.4 (2026-07, 안전 리뷰 P2): CLEAR 카드가 녹색 비행기/check로 '비행 가능'처럼 강하게
            //   읽히지 않도록, 활성 카드/로그 상세와 동일한 DAN/UHMS 기준 캡션(최소 12h · 비행 전 24h 권장)을
            //   여기에도 노출. 엔진값(단일 무감압 12h)은 유지하되 톤을 '최소 대기 종료 · 24h 권장'으로 통일.
            Text("log.no_fly.dan_standard".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .glassCard()
        .cardAccent(accentColor)
    }

    /// noFlyManager.remainingSeconds를 직접 사용 — 1초마다 자동 갱신됨 (이 서브뷰에만 무효화 전파)
    private var noFlyTimerCard: some View {
        let remaining = noFlyManager.remainingSeconds
        let hours = remaining / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60

        // Progress bar: 실제 총 비행금지 시간 기반 계산
        let total = max(1, noFlyManager.totalNoFlySeconds)
        let progress = max(0, min(1, 1.0 - Double(remaining) / Double(total)))

        // UX: 시간대별 색상 단계
        let isUrgent = remaining <= 600       // 10분 이하
        let isWarning = remaining <= 3600     // 1시간 이하

        let accentColor: Color = isUrgent ? DiveColors.statRose
            : isWarning ? DiveColors.statAmber
            : DiveColors.iphoneLabelSecondary

        let timerColor: Color = isUrgent ? DiveColors.statRose
            : isWarning ? DiveColors.statAmber
            : DiveColors.iphoneLabelPrimary

        return VStack(spacing: DiveSpacing.lg) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "airplane")
                    .font(.caption)
                    .foregroundColor(accentColor)
                Text("nofly.title".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(accentColor)
                Spacer()
                // 긴급도별 아이콘
                Image(systemName: isUrgent ? "exclamationmark.octagon.fill"
                      : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(accentColor.opacity(isUrgent ? 1.0 : 0.7))
                    .symbolEffect(.pulse, options: .repeating, isActive: isUrgent)
            }

            // Timer digits — endDate 기반 매초 자동 갱신
            Text(String(format: "%02d:%02d:%02d", hours, minutes, seconds))
                .font(DiveTypography.Phone.heroValue)
                .foregroundColor(timerColor)
                .monospacedDigit()
                // Phase 1 (Pressure Slate): 라이브 수치 암시적 애니메이션 금지(E-4) —
                //   numericText 전환·진행바 linear(1.0s) 모두 제거. 자릿수는 즉시 스왑.

            // Progress bar — 실제 총 시간 대비 경과율
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro)
                        .fill(DiveColors.iphoneMuted)
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro)
                        .fill(accentColor)
                        .frame(width: geo.size.width * CGFloat(progress))
                }
            }
            .frame(height: 4)

            // 1시간 이하일 때 경고 메시지
            if isWarning {
                HStack(spacing: DiveSpacing.xs) {
                    // 장식 글리프만 opacity로 톤 다운 — 안전 문구 자체는 full-opacity(AA 대비 유지).
                    Image(systemName: "info.circle.fill")
                        .font(.caption2)
                        .foregroundColor(accentColor.opacity(0.8))
                    Text(isUrgent
                         ? "nofly.almost_clear".localized
                         : "nofly.do_not_fly".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(accentColor)
                }
            }

            // v1.1.4 (2026-06, 안전 리뷰): 표시값이 'DAN/UHMS 권고 기준 계산치'임을 명시 — 임의값이 아니라
            //   가이드라인 기반 추정치임을 사용자에게 분명히(레크리에이션 단일 다이브는 DAN 최소 12h 기준,
            //   깊이·시간·반복에 따라 가산). 로그 상세에 이미 있던 동일 문구를 홈 카드에도 노출.
            Text("log.no_fly.dan_standard".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .glassCard()
        .cardAccent(accentColor)
    }
}

// MARK: - Recent Dive Card (DiveCore style)

struct FigmaRecentDiveCard: View {
    let log: DiveLog
    let report: DiveReport?
    var depthUnit: DepthUnit = .meters

    private var mode: DiveMode { log.diveMode ?? .scuba }
    /// 수심 표기 여부 — 프리다이브 STA/DYN(수심 0)은 깊이가 무의미하므로 숨김.
    private var showsDepth: Bool { log.maxDepth > 0.05 }
    private var score: Int { report?.diveScore ?? 0 }
    /// P1 재검증: 점수 표시 여부는 DiveReportPolicy 단일 소스(합성 숨김, 무플래그).
    private var hasScore: Bool { DiveReportPolicy.displayableScore(report) != nil }

    /// v1.1.4 (2026-07 프리미엄 리디자인): 장소를 주 텍스트로, 점수는 작은 배지.
    ///   기존엔 날짜가 제목·점수가 큰 원이라 "100 100 100" 반복 느낌 → 장소/수심/시간/가스를 먼저,
    ///   점수는 우측 상단 pill 배지로 강등(맥락 정보 우선, Apple Health 로그 톤).
    private var title: String {
        if let loc = log.location, !loc.isEmpty { return loc }
        return DiveLocalTime.yearMonthDay(log.date, in: log.displayTimeZone)
    }
    private var dot: some View {
        Text("·").font(.caption2).foregroundColor(DiveColors.iphoneLabelTertiary)
    }

    var body: some View {
        HStack(spacing: DiveSpacing.lg) {
            // Mode icon badge (리딩) — 공용 IconBadge(squircle, mode 색)
            // Datum(2026-09-28 리뷰): 로그북 행의 모드 배지와 같은 중립(DatumStatusInk). 플래그 OFF는 종전 모드 색.
            IconBadge(icon: mode.icon, color: DatumStatusInk.recentCardBadge(mode, datum: UIRenewal.datumSurfaces), size: HomeLayout.badgeLarge)

            // Info — 장소(주) + 지표(수심·시간·가스·날짜)
            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineLimit(1)

                HStack(spacing: DiveSpacing.xs) {
                    if showsDepth {
                        Text(UnitConversion.formatDepth(log.maxDepth, unit: depthUnit))
                            .foregroundColor(DatumStatusInk.recentCardDepthValue(mode, datum: UIRenewal.datumSurfaces))
                        dot
                    }
                    // v1.1.7 (2026-09 감사): "min"이 하드코딩돼 한국어 UI에서 "45 min"으로 섞여 나왔다.
                    Text("\(Int(log.duration / 60)) \("unit.min".localized)")
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    dot
                    Text(mode.localizedName)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .layoutPriority(-1)
                    Spacer(minLength: 0)
                }
                .font(DiveTypography.Phone.caption)
                .monospacedDigit()
                .lineLimit(1)
            }

            Spacer(minLength: DiveSpacing.sm)

            // Score badge (작은 pill)
            if hasScore {
                Text("\(score)")
                    .font(DiveTypography.Phone.secondaryValue)
                    .monospacedDigit()
                    .foregroundColor(DiveColors.scoreColor(for: score))
                    .padding(.horizontal, DiveSpacing.md)
                    .padding(.vertical, DiveSpacing.xs)
                    .background(Capsule().fill(DiveColors.scoreColor(for: score).opacity(0.15)))
            }
        }
        .premiumCard(.medium)
        // P2 VoiceOver: 최근 다이브 카드를 단일 요소로 — 날짜/최대 수심/시간
        .accessibilityElement(children: .combine)
        // v2.0 (감사): DiveLogListView와 같은 결함 — 덮어쓴 라벨에 점수 배지가 빠져 있었다.
        .accessibilityLabel(Text(String(
            format: "a11y.dive_row".localized,
            DiveLocalTime.dateTime(log.date, date: .abbreviated, time: .omitted, in: log.displayTimeZone),
            showsDepth ? UnitConversion.formatDepth(log.maxDepth, unit: depthUnit) : "—",
            "\(Int(log.duration / 60))\("unit.min".localized)"
        ) + (hasScore ? ", " + String(format: "a11y.dive_score".localized, score)
                        + ", " + DiveScoreLabel.label(for: score) : "")))
    }
}

#Preview {
    ImprovedHomeView(viewModel: iPhoneDiveViewModel())
}
