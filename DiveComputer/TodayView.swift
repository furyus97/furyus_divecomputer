//
//  TodayView.swift
//  DiveComputer (iPhone)
//
//  Phase 2 (Pressure Slate): 상태 기반 Today 탭 — 제안서 §C-1 / 데이터 계약 §F-1.
//  히어로 상태 머신(우선순위): ① No-Fly(활성 또는 CLEAR 24h 창) ② Watch readiness
//  ③ Sync 대기/실패 ⑤ 최근 다이빙. ④ Active Dive Brief는 승인 조건 1로 이번 리뉴얼 제외
//  (`.RealtimeDataReceived` 옵저버 미승인 — 추후 타입 기반 실시간 계약 별도 제안).
//  Dive Score는 히어로에서 제외(Analysis 소관). 기존 엔진/모델/옵저버 비접촉 — 표시 전용.
//  UIRenewal.phase2TodayIA OFF면 이 뷰는 어디서도 생성되지 않는다(레거시 ImprovedHomeView 경로).
//

#if os(iOS)

import SwiftUI
import Combine

struct TodayView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    // pendingSyncCount(전송 큐 잔량)만 관찰 — 1Hz 틱 없는 저빈도 published.
    @ObservedObject private var connectivity = WatchConnectivityManager.shared

    @State private var showCloudErrorAlert = false
    @State private var cloudErrorMessage = ""
    @State private var cloudErrorTitle = "home.status.sync_failed"
    @State private var showWatchSetupGuide = false
    /// 동기화 카드 재시도가 진행 중인가 — 스피너·비활성(v2.1 전체 점검).
    @State private var isRetryingSync = false
    // v2.1 (2026-09-22, 전체 점검): 큰 글자 크기에서 통계 카드를 세로 목록으로 바꾼다(statsCard 주석 참조).
    //   이 값을 읽는 것 자체가 글자 크기 변경 시 body를 다시 그리게 한다 — 점수 링 지름도 그때 다시 계산된다.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // MARK: - 상태 판정 (표시 전용 — F-1 소스만 읽음)

    /// v1.1.7: 단일 소스(iPhoneDiveViewModel.recentNoFlyUntil)로 위임 — 복제 제거.
    private var recentNoFlyUntil: Date? { viewModel.recentNoFlyUntil }

    /// No-Fly 히어로 노출 여부 — manager 활성(P2: 로그 미저장 순간 포함) 또는 로그 기반
    /// 활성/CLEAR 24h 창. 1Hz 카운트다운은 NoFlyTimerSection 내부에 격리(home-timer-perf) —
    /// isActive는 렌더 시점 읽기 전용(비관찰: 활성 전이는 로그 도착/렌더 갱신으로 수렴).
    // P2 재검증: manager 활성 상태를 '관찰' — isActive 전이만 구독(removeDuplicates)해
    //   1Hz remainingSeconds 재렌더 없이 활성/해제 전환에 즉시 반응한다(home-timer-perf 보존).
    @State private var noFlyManagerActive: Bool = NoFlyLiveActivityManager.shared.isActive

    private var noFlyHeroVisible: Bool {
        if noFlyManagerActive { return true }
        guard let until = recentNoFlyUntil else { return false }
        return Date() < until.addingTimeInterval(24 * 3600)
    }

    private var watchIssue: WatchIssue? {
        if !viewModel.isWatchConnected { return .unpaired }
        if !viewModel.settings.enableHealthKit { return .healthKitOff }
        return nil
    }

    private enum WatchIssue { case unpaired, healthKitOff }

    /// 2.2.2 (160): 워치가 페어링돼 있고 앱이 설치돼 있는데 워치 앱이 현재 버전을 보고하지 않았는가(표시 전용 — 옛 버전이라고 단정하지 않는다).
    private var watchAppUpdateNoticeVisible: Bool {
        PairedWatchAppVersion.showsUpdateNotice(isPaired: connectivity.isPaired,
                                                isWatchAppInstalled: connectivity.isWatchAppInstalled,
                                                state: connectivity.pairedWatchAppVersion)
    }

    // P2: pendingSyncCount는 iPhone의 '발신' 전송 큐라 "워치에서 대기" 표기와 방향이 달랐음 —
    //   오표기 소스 제거. Sync 카드는 클라우드 offline/failed(실제 사용자 조치 대상)만 표시.
    private var syncIssueVisible: Bool {
        switch viewModel.cloudSyncStatus {
        case .offline, .failed: return true
        case .idle, .syncing, .succeeded: return false
        }
    }

    private enum Hero { case noFly, watch, sync, latest }

    private var hero: Hero {
        if noFlyHeroVisible { return .noFly }
        if watchIssue != nil { return .watch }
        if syncIssueVisible { return .sync }
        return .latest
    }

    private var hasLogs: Bool { !viewModel.logs.isEmpty }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xxxl) {
                    // Datum(UIRenewal.datumNavigation, 오너 결정 2026-09-27 §1.5): 브랜드 헤더 대신 시스템 라지 타이틀 '투데이'
                    //   (TodayTitleChrome). 플래그 OFF면 지금 그대로 헤더가 본문 첫 줄이다.
                    if !UIRenewal.datumNavigation {
                        brandHeader
                    }

                    // ── HERO (우선순위 1개) ──
                    heroSlot

                    // ── 보조 카드 스택 (히어로에서 밀려난 하위 이슈, 최대 2) ──
                    secondaryStack

                    // 2.2.2 (160): 짝 워치 앱이 이 아이폰 앱보다 옛 버전이면 안내 카드 — 이슈가 아니라 안내라 위 스택의 '최대 2'에
                    //   들지 않고, 위 카드의 순서도 바꾸지 않는다. 현재 버전이 보고되면 스스로 사라진다(PairedWatchAppVersion).
                    if watchAppUpdateNoticeVisible {
                        WatchAppUpdateNoticeCard()
                    }

                    if hasLogs {
                        // 2026-07: 통계 카드를 최근 다이빙 위로 — 스크롤 없이 히어로 아래에서
                        // 누적 지표가 바로 보이게(사용자 요청).
                        statsCard
                        // 2026-07-25 (오너 지시): AI 분석은 이 앱의 차별점인데 Phase 2 IA에서
                        // 리포트 목록 진입점까지 사라져 로그 상세 Analysis에만 남았음 —
                        // Today에 재부상(최신 실측 리포트 카드 + 전체 목록 진입). 합성 리포트
                        // 제외는 DiveReportPolicy 단일 소스 준수.
                        aiAnalysisSection
                        // v2.1 (리뉴얼 parity): 점수 추세·다이빙 위치 지도는 레거시 홈에만 있었다. 제안서 C-1
                        //   와이어프레임에는 없지만 B-1 결정표에 '제거'로 적힌 적도 없다 — 뺀다는 결정 없이
                        //   빠진 기능이라, Release 전환 때 업데이트 사용자에게서 조용히 사라지지 않게 같은 뷰를
                        //   그대로 쓴다(HomeSharedSections — 표시 조건 포함 단일 소스). 추세는 AI 분석의 연장이라
                        //   aiAnalysisSection 바로 아래, 지도는 레거시와 같이 맨 아래.
                        if HomeScoreTrendSection.isVisible(viewModel.diveReports) {
                            HomeScoreTrendSection(viewModel: viewModel)
                        }
                        // v2.1 (2026-09-22, 전체 점검): 행이 없으면 섹션째 그리지 않는다 — 첫 다이빙 1개일 때 히어로가
                        //   그 다이빙을 보여 주면 아래 목록은 비는데, '최근 다이빙' 제목만 덩그러니 남았다.
                        if !recentDiveRows.isEmpty {
                            recentDivesSection
                        }
                        if HomeDiveMapSection.hasLocations(viewModel.logs) {
                            HomeDiveMapSection(viewModel: viewModel)
                        }
                    } else {
                        emptyState
                    }
                }
                // Datum(2026-09-28, Release ON 전 필수 2건 중 하나): 라지 타이틀과 같은 선 — 시스템 레이아웃 여백(17 Pro 16pt,
                //   Pro Max 20pt)을 읽어 세운다(TodayContentGutter). 플래그 OFF는 종전 24pt 거터 그대로다.
                .modifier(TodayContentGutter(followsSystemMargins: UIRenewal.datumNavigation))
                .padding(.top, DiveSpacing.lg)
                // Datum(2026-09-28, 추가 결정 5 하단 여백): 기존 커스텀 바는 이 16pt를 덮어 지도 카드가 바에 붙어 보였다.
                //   시스템 탭 바는 덮지 않아 빈 띠로 드러난다 — 그 몫만 뺀다(TabBarBottomClearance). 플래그 OFF는 16pt 그대로.
                .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .modifier(TodayTitleChrome(usesLargeTitle: UIRenewal.datumNavigation))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloudSyncStatusChip(
                        viewModel: viewModel,
                        showAlert: $showCloudErrorAlert,
                        errorTitle: $cloudErrorTitle,
                        errorMessage: $cloudErrorMessage
                    )
                }
            }
            .refreshable { await refreshFromPull() }
            // P2 재검증: No-Fly manager 활성 전이 관찰 — isActive만(1Hz 값 미구독).
            .onReceive(NoFlyLiveActivityManager.shared.$isActive.removeDuplicates()) { active in
                noFlyManagerActive = active
            }
            .alert(cloudErrorTitle.localized, isPresented: $showCloudErrorAlert) {
                Button("home.cloud_error.retry".localized) {
                    // v2.1 (2026-09-22, 전체 점검): 사용자가 누른 재시도는 30초 스로틀을 건너뛴다(refreshFromPull 주석).
                    Task { await viewModel.prepareCloudSync(force: true) }
                }
                Button("general.close".localized, role: .cancel) { }
            } message: {
                Text(cloudErrorMessage)
            }
            .sheet(isPresented: $showWatchSetupGuide) {
                // v2.0 (감사): WatchSetupGuideView는 자체 탈출구가 없다(ScrollView + navigationTitle 뿐이라
                //   NavigationStack 없이는 내비게이션 바조차 생기지 않는다). 시트로 띄우면 닫을 방법이
                //   아래로 쓸어내리기밖에 없었다. ContentView.swift:356-366이 쓰는 패턴과 동일하게 감싼다.
                NavigationStack {
                    WatchSetupGuideView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("button.done".localized) { showWatchSetupGuide = false }
                            }
                        }
                }
            }
        }
    }

    // MARK: - 당겨서 새로고침

    /// v2.1 (2026-09-22, 전체 점검): 당겨서 새로고침은 사용자가 직접 요청한 동기화다.
    ///   종전 `prepareCloudSync()`(force 없음)는 최근 30초 안에 성공한 동기화가 있으면 아무것도 하지 않았고 —
    ///   포그라운드 진입마다 동기화가 돌기 때문에 앱을 연 직후의 당김은 거의 항상 이 경우였다 —, 백업이 꺼졌거나
    ///   iCloud를 쓸 수 없으면 2초 + 5초 재시도 대기 끝에 조용히 돌아와 스피너만 7초 돌았다.
    ///   레거시 홈(ImprovedHomeView.refreshData)은 `force: true`였다. 이제 ① 워치에 아직 안 온 로그를 요청하고
    ///   (연결돼 있을 때만 보내는 멱등 요청), ② 가져올 수 없는 상태면 기다리지 않고 바로 끝내며, ③ 아니면 스로틀 없이 동기화한다.
    private func refreshFromPull() async {
        viewModel.syncWithWatch()
        await CloudKitManager.shared.refreshAccountStatus()
        guard CloudKitManager.shared.backupEnabled, CloudKitManager.shared.isICloudAvailable else { return }
        await viewModel.prepareCloudSync(force: true)
    }

    // MARK: - Header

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

    // MARK: - Hero slot

    @ViewBuilder
    private var heroSlot: some View {
        switch hero {
        case .noFly:
            // 1Hz 갱신은 섹션 내부에 격리 — 활성/CLEAR 렌더 분기도 섹션이 담당.
            NoFlyTimerSection(recentNoFlyUntil: recentNoFlyUntil)
        case .watch:
            if let issue = watchIssue { watchHeroCard(issue, compact: false) }
        case .sync:
            syncHeroCard(compact: false)
        case .latest:
            if let latest = viewModel.logs.first {
                latestDiveHero(latest)
            }
        }
    }

    /// 히어로에서 밀려난 하위 이슈를 컴팩트로 강등 표시 (§C-1: 최대 2).
    @ViewBuilder
    private var secondaryStack: some View {
        if hero != .watch, let issue = watchIssue {
            watchHeroCard(issue, compact: true)
        }
        if hero != .sync, syncIssueVisible {
            syncHeroCard(compact: true)
        }
    }

    // MARK: - Watch readiness (② — Stop Amber 주의, Critical 아님)

    private func watchHeroCard(_ issue: WatchIssue, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: issue == .unpaired ? "applewatch.slash" : "heart.slash")
                    .font(compact ? DiveTypography.Phone.body : .title3)
                    .foregroundColor(DiveColors.statAmber)
                Text("today.hero.watch_title".localized)
                    .font(compact ? DiveTypography.Phone.cardTitle : DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer(minLength: 0)
            }
            Text((issue == .unpaired ? "today.hero.watch_unpaired" : "today.hero.watch_healthkit_off").localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                // 원인별 목적지: 미연결→워치 설정 / HealthKit OFF→일반 설정(토글 위치)
                if issue == .unpaired {
                    WatchSettingsView(vm: viewModel)
                } else {
                    GeneralSettingsView(vm: viewModel)
                }
            } label: {
                Text("today.hero.watch_cta".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(.white)
                    .padding(.horizontal, DiveSpacing.xl)
                    .padding(.vertical, DiveSpacing.sm)
                    .background(Capsule().fill(DiveColors.accentProminent))
            }
            .buttonStyle(.plain)
        }
        .premiumCard(compact ? .compact : .large)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Sync (③ — 기존 친화 메시지 재사용)

    private func syncHeroCard(compact: Bool) -> some View {
        let (icon, titleKey, message): (String, String, String?) = {
            switch viewModel.cloudSyncStatus {
            case .offline(let msg): return ("icloud.slash", "home.status.offline", msg)
            case .failed(let msg):  return ("exclamationmark.icloud", "home.status.sync_failed", msg)
            default:
                // P2: 도달 불가(offline/failed에서만 노출) — 방어적 폴백만.
                return ("arrow.triangle.2.circlepath.icloud", "home.status.syncing", nil)
            }
        }()
        return VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: icon)
                    .font(compact ? DiveTypography.Phone.body : .title3)
                    .foregroundColor(DiveColors.statAmber)
                Text(titleKey.localized)
                    .font(compact ? DiveTypography.Phone.cardTitle : DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer(minLength: 0)
            }
            if let message, !message.isEmpty {
                Text(message)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // v2.1 (2026-09-22, 전체 점검): 재시도가 '아무 일도 안 하는 버튼'으로 보였다. iCloud가 준비되지 않았으면
            //   prepareCloudSync는 계정을 약 7초 확인한 뒤 조용히 돌아오는데, 그동안 버튼에 아무 변화가 없었다.
            //   진행 중에는 스피너를 보이고 비활성화한다. 그리고 원인이 **계정**(백업은 켜져 있는데 iCloud 미가용)이면
            //   재시도로는 풀리지 않으므로 iCloud 백업 설정으로 보낸다(TodaySyncRetryRoute).
            if TodaySyncRetryRoute.opensBackupSettings(backupEnabled: CloudKitManager.shared.backupEnabled,
                                                       iCloudAvailable: CloudKitManager.shared.isICloudAvailable) {
                NavigationLink {
                    CloudBackupSettingsView(vm: viewModel)
                } label: {
                    syncActionLabel(Text("cloud.nav_title".localized))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    // v2.1 (2026-09-22, 전체 점검): 사용자가 누른 재시도는 30초 스로틀을 건너뛴다(refreshFromPull 주석).
                    guard !isRetryingSync else { return }
                    isRetryingSync = true
                    Task {
                        await viewModel.prepareCloudSync(force: true)
                        isRetryingSync = false
                    }
                } label: {
                    syncActionLabel(Text("home.cloud_error.retry".localized), busy: isRetryingSync)
                }
                .buttonStyle(.plain)
                .disabled(isRetryingSync)
            }
        }
        .premiumCard(compact ? .compact : .large)
        .accessibilityElement(children: .combine)
    }

    /// 동기화 카드의 행동 버튼 모양 — 재시도·설정 이동이 같은 캡슐을 쓴다.
    private func syncActionLabel(_ title: Text, busy: Bool = false) -> some View {
        HStack(spacing: DiveSpacing.sm) {
            if busy { ProgressView().tint(.white) }
            title
        }
        .font(DiveTypography.Phone.label)
        .foregroundColor(.white)
        .padding(.horizontal, DiveSpacing.xl)
        .padding(.vertical, DiveSpacing.sm)
        .frame(minHeight: 44)   // v2.0 (감사): footnote 13pt + 8pt×2 ≈ 29pt로 44pt 미만이었다
        .background(Capsule().fill(DiveColors.accentProminent))
    }

    // MARK: - Latest dive (⑤ — 점수 없음, 탭→Dive Detail)

    private func latestDiveHero(_ log: DiveLog) -> some View {
        NavigationLink {
            DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
        } label: {
            VStack(alignment: .leading, spacing: DiveSpacing.md) {
                HStack {
                    SectionHeader(icon: "clock.arrow.circlepath", title: "today.latest_dive".localized)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                let place = log.location ?? ""
                // 2.2 (lane timezone): 다이브 현지 시각
                let when = DiveLocalTime.dateTime(log.date, date: .abbreviated, time: .shortened, in: log.displayTimeZone)
                Text(place.isEmpty ? when : place)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineLimit(1)
                if !place.isEmpty {
                    Text(when)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                // v2.1 (2026-09-22, 전체 점검): 프리다이빙 세션이면 모드·종목을 말한다 — 히어로에는 모드 표시가 전혀 없어서,
                //   수심을 쓰지 않는 STA 세션이 '0.0 m'짜리 스쿠버 다이빙처럼 읽혔다. 글자는 중립색, 모드 색은 아이콘에만.
                if let modeTag = TodayPresentation.heroModeTag(log) {
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: DiveMode.freedive.icon)
                            .foregroundColor(DiveMode.freedive.primaryColor)
                            .accessibilityHidden(true)
                        Text(modeTag)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    .font(DiveTypography.Phone.caption)
                }
                // Phase 3 (§C-1 ⑤): 최근 다이빙 히어로 출처 뱃지
                if UIRenewal.phase3Provenance {
                    ProvenanceBadge(provenance: DataProvenance.classify(log))
                }
                // v2.1 (오너 결정 2026-09-22): 평균 심박을 같이 보인다 — latestDiveMetrics 주석 참조.
                //   폭: 시간 단위가 긴 언어(zh '46 分钟' · de '46 Min.' · ru '46 мин')에서는 넉넉한 간격(xxl)으로 세 값이
                //   한 줄에 들어가지 않는다. 첫 시도에서는 `bpm`이 'bp / m' 두 줄로 접혔다(14개 언어 캡처로 확인).
                //   들어가면 넓은 간격, 아니면 좁은 간격 — 글자를 줄이거나 접지 않는다.
                // v2.1 (2026-09-22, 전체 점검): 두 후보는 모두 폭 고정(fixedSize)이라, 둘 다 안 들어가면 ViewThatFits가 마지막
                //   후보를 이상적인 폭 그대로 그려 카드 밖으로 넘치고 clipShape가 심박 끝자리를 잘랐다(큰 글자 크기, 375pt 기기에서는
                //   기본 크기의 독일어 3자리 값이 이미 경계선이다). 그래서 두 줄(수심·시간 / 심박), 마지막으로 한 줄에 하나씩 쌓는
                //   후보를 뒤에 둔다 — 마지막 후보는 폭 고정이 없어 어떤 폭에서도 넘치지 않는다.
                ViewThatFits(in: .horizontal) {
                    latestDiveMetrics(log, spacing: DiveSpacing.xxl)
                    latestDiveMetrics(log, spacing: DiveSpacing.md)
                    latestDiveMetricsTwoRows(log)
                    latestDiveMetricsStacked(log)
                }
            }
            .premiumCard(.hero)
        }
        .buttonStyle(.plain)
        .pressAnimation()
    }

    /// 최근 다이빙 히어로의 값 줄 — 최대 수심 · 시간 · (있으면) 평균 심박.
    ///
    /// v2.1 (오너 결정 2026-09-22): 레거시 홈 히어로에는 평균 심박이 있었고 리뉴얼 히어로에는 없어서, 스토어 7번 슬롯의
    /// 부제 "수심 · 시간 · 심박 · AI 다이빙 점수"가 화면과 어긋났다. 오너가 카피를 고치는 대신 화면에 심박을 되살리기로 했다.
    /// **이 다이빙의 실측 리포트**에 심박이 있을 때만 그린다 — 합성 리포트의 심박은 측정값이 아니고(원칙 4), 값이 없을 때
    /// "--"를 찍지 않는다(판정은 DiveReportPolicy 한 곳). 단위 글자(bpm)는 쓰지 않는다: 하트가 이미 무엇인지 말하고,
    /// 그 폭(≈45pt)이 긴 언어에서 줄을 접게 만들었다. 하트는 중립색이다 — 빨강은 이 앱에서 위험 상태에만 쓴다.
    private func latestDiveMetrics(_ log: DiveLog, spacing: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            latestDiveDepthMetric(log)
            latestDiveTimeMetric(log)
            latestDiveHeartRateMetric(log)
        }
        .fixedSize(horizontal: true, vertical: false)   // 이 줄은 접히지 않는다 — 안 들어가면 ViewThatFits가 다음 후보를 고른다
    }

    /// v2.1 (2026-09-22, 전체 점검): 한 줄에 안 들어갈 때 — 수심·시간 한 줄, 심박은 그 아래.
    private func latestDiveMetricsTwoRows(_ log: DiveLog) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.md) {
                latestDiveDepthMetric(log)
                latestDiveTimeMetric(log)
            }
            .fixedSize(horizontal: true, vertical: false)
            latestDiveHeartRateMetric(log)
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 마지막 후보 — 한 줄에 값 하나. 폭을 고정하지 않으므로 넘치지 않는다
    ///   (값 하나의 최대 폭은 글자 상한 39/22pt에서도 카드 안쪽 폭보다 좁다 — Audit21G3biostodayTests가 잰다).
    private func latestDiveMetricsStacked(_ log: DiveLog) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            latestDiveDepthMetric(log)
            latestDiveTimeMetric(log)
            latestDiveHeartRateMetric(log)
        }
    }

    /// 최대 수심 — v2.1 (2026-09-22, 전체 점검): 수심을 쓰지 않는 프리다이빙 종목(STA/DYN/DNF)이나 수심이 기록되지 않은
    ///   로그에서는 그리지 않는다. 종전에는 늘 찍어서 STA 세션이 화면에서 가장 큰 숫자로 '0.0 m'를 보였다(판정: TodayPresentation).
    @ViewBuilder
    private func latestDiveDepthMetric(_ log: DiveLog) -> some View {
        if TodayPresentation.heroShowsDepth(log) {
            MetricValue(
                value: UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit, fractionDigits: 1, withSymbol: false),
                unit: viewModel.settings.depthUnit.symbol
            )
        }
    }

    private func latestDiveTimeMetric(_ log: DiveLog) -> some View {
        MetricValue(
            value: "\(Int(log.duration) / 60)",
            unit: "unit.min".localized
        )
    }

    @ViewBuilder
    private func latestDiveHeartRateMetric(_ log: DiveLog) -> some View {
        if let hr = DiveReportPolicy.displayableAverageHR(viewModel.report(for: log)) {
            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.xs) {
                Image(systemName: "heart.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .accessibilityHidden(true)
                MetricValue(value: "\(hr)")
            }
            .accessibilityElement(children: .ignore)
            // VoiceOver는 문장형 키로 — report.metric.avg_hr은 영어가 "AVG HR"(대문자 눈썹 라벨)이라 철자로 읽힌다.
            .accessibilityLabel(Text("\("log.avg_hr".localized) \(hr) \("unit.bpm".localized)"))
        }
    }

    // MARK: - Recent dives (컴팩트 리스트 — 기존 카드 재사용)

    /// 최근 다이빙 행 — 히어로가 최신 다이빙일 땐 같은 로그가 바로 아래 행으로 중복 표시되던 것 제거
    /// (감사 마이너 — 히어로 강등 시엔 3개 그대로). v2.1 (2026-09-22, 전체 점검): 비면 섹션을 그리지 않는다(body).
    private var recentDiveRows: [DiveLog] {
        TodayPresentation.recentRows(viewModel.logs, heroIsLatest: hero == .latest)
    }

    private var recentDivesSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            HStack {
                SectionHeader(icon: "book.fill", title: "home.recent_dives".localized)
                Spacer()
            }
            VStack(spacing: DiveSpacing.md) {
                ForEach(recentDiveRows) { log in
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

    // MARK: - AI 분석 (오너 지시 2026-07-25 — 최신 실측 리포트 + 리포트 목록 진입점 재부상)

    /// 최신 로그부터 매칭 리포트 탐색 — 합성·빈 리포트는 정책상 제외(v2.1: 실측 0점은 표시)(스테일 점수 방지:
    /// diveReports.first가 아니라 로그 순서 기준 최신 매칭을 사용).
    private var latestDisplayableReport: DiveReport? {
        for log in viewModel.logs {
            if let r = viewModel.report(for: log), DiveReportPolicy.displayableScore(r) != nil {
                return r
            }
        }
        return nil
    }

    private var aiAnalysisSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            HStack {
                SectionHeader(icon: "chart.bar.doc.horizontal", title: "report.ai_analysis".localized)
                Spacer()
                // 리뷰 지적(2026-09-22): 프리다이빙만 있는 사용자에게는 '전체 보기'가 생성 버튼도 없는 빈 목록으로 갔다 —
                //   분석할 스쿠버 로그나 리포트가 있을 때만 보인다(TodayPresentation.showsReportListLink).
                if TodayPresentation.showsReportListLink(analyzableLogCount: viewModel.analyzableLogs.count,
                                                         reportCount: viewModel.diveReports.count) {
                    NavigationLink {
                        DiveReportListView(viewModel: viewModel)
                    } label: {
                        Text("report.view_all".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.accentProminent)
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)   // 히트 타깃
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let report = latestDisplayableReport,
               let score = DiveReportPolicy.displayableScore(report) {
                NavigationLink {
                    DiveReportDetailView(report: report, depthUnit: viewModel.settings.depthUnit,
                                         timeZone: viewModel.displayTimeZone(for: report))
                } label: {
                    HStack(spacing: DiveSpacing.xl) {
                        // 점수 링 — 통계 지표이지 안전 판정이 아님(기존 홈 히어로와 동일 시맨틱).
                        ZStack {
                            Circle()
                                .stroke(DiveColors.iphoneCardBorder, lineWidth: 5)
                            Circle()
                                .trim(from: 0, to: CGFloat(min(max(score, 0), 100)) / 100)
                                .stroke(DiveColors.scoreColor(for: score),
                                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(score)")
                                .font(DiveTypography.Phone.metricNumber)
                                .foregroundColor(DiveColors.scoreColor(for: score))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(TodayScoreRingLayout.minimumScale)   // 3자리(100) 링 내 수용
                                .padding(.horizontal, TodayScoreRingLayout.textPadding)
                        }
                        // v2.1 (2026-09-22, 전체 점검): 링 지름을 숫자와 같은 비율로 키운다. 숫자(metricNumber)는 Dynamic Type을
                        //   따라 30→39pt까지 커지는데 링은 56pt 고정이라, xxLarge부터 '100'이 0.7 축소로도 44pt에 안 들어가
                        //   '1…'로 잘렸다(측정: 37pt에서 필요 배율 0.62). 이제 어느 크기에서나 필요 배율이 기본 크기의 0.76 이상이다.
                        .frame(width: TodayScoreRingLayout.currentDiameter, height: TodayScoreRingLayout.currentDiameter)
                        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                            Text("report.ai_subtitle".localized)
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                            Text(report.localizedSummary)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    .premiumCard(.compact)
                }
                .buttonStyle(.plain)
                .pressAnimation()
                .accessibilityElement(children: .combine)
            } else if viewModel.analyzableLogs.isEmpty {
                // v2.1 (2026-09-22, 전체 점검): 로그가 전부 프리다이빙이면 분석은 영원히 오지 않는다 — 리포트 생성은
                //   스쿠버만 대상이다(analyzableLogs · generateReport · 워치 샘플 전송이 모두 프리다이빙을 뺀다).
                //   그런데 카드는 "워치로 다이빙하면 자동으로 분석됩니다"라고 약속하고, 탭하면 생성 버튼도 없는 빈 목록이었다.
                //   오너 원칙(AI 분석은 Today에 항상 보인다)에 따라 섹션은 두되, 사실을 말하고 막다른 링크는 걸지 않는다.
                HStack(spacing: DiveSpacing.md) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("report.empty.no_data".localized)
                            .font(DiveTypography.Phone.cardTitle)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("report.empty.scuba_only".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .premiumCard(.compact)
                .accessibilityElement(children: .combine)
            } else {
                // 표시 가능한 리포트 없음 — 목록(일괄 생성 버튼 보유)으로 유도.
                NavigationLink {
                    DiveReportListView(viewModel: viewModel)
                } label: {
                    HStack(spacing: DiveSpacing.md) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.accentProminent)
                        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                            Text("report.empty.no_data".localized)
                                .font(DiveTypography.Phone.cardTitle)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Text("report.empty.auto_analyze".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    .premiumCard(.compact)
                }
                .buttonStyle(.plain)
                .pressAnimation()
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - 통계 (단일 카드 — §C-1: 총 다이빙·총 시간·최대수심 + v2.1 보조 2행: 평균 수온·평균 SAC)

    private var statsCard: some View {
        // v2.1 (오너 결정 2026-09-21): 보조 지표 두 줄 복원 — 평균 수온·평균 SAC. 제안서 §C-1은 보조 행을
        //   "Logbook과 중복"이라며 뺐지만 로그북 요약에는 평균 수심만 있어, 이 두 값은 리뉴얼 어디에도 없었다.
        //   (평균 수심은 실제로 로그북과 중복이라 복원하지 않는다.) 값이 없으면 행 자체를 그리지 않는다 —
        //   '--'나 0.0은 지표가 아니다. SAC 라벨은 로그 상세와 같은 `log.avg_sac`("평균 SAC (추정)")다:
        //   트랜스미터가 없으니 추정이라는 사실을 라벨이 말한다. 계산은 DiveAggregateStats 한 곳.
        // v2.2 (io, 오너 결정 §7): 가져온 다이브도 통계에 들어간다 — 합치는 곳은 vm.logbookStatSamples 한 곳(총 다이브·총 시간도).
        let statSamples = viewModel.logbookStatSamples
        let avgTempC = DiveAggregateStats.averageWaterTempC(samples: statSamples)
        let avgSAC = DiveAggregateStats.averageSAC(samples: statSamples)
        // v2.1 (2026-09-22, 전체 점검): 스쿠버 로그가 없으면(프리다이빙만) 최대 수심 칸을 그리지 않는다 — 종전에는
        //   '스쿠버 최대 수심 0.0 m'를 측정값처럼 찍었다(maxDepthText 주석).
        let maxDepth = maxDepthText
        // v2.1 (2026-09-22, 전체 점검): 큰 글자 크기에서는 세 칸 대신 한 줄씩(아래 보조 행과 같은 모양). 375pt 기기의 세 칸은
        //   칸당 ≈98pt인데, xLarge부터 pl '스쿠버 최대 수심'이 0.85 축소 두 줄에도 여유가 1pt 안쪽이고 xxLarge부터는 세 줄이
        //   필요해 잘렸다(접근성 크기에서는 es·pt-BR의 단어 하나가 칸보다 넓다). 한 줄 행은 라벨이 줄바꿈되고 값은 줄지 않는다.
        //   경계는 TodayPresentation.statsUseVerticalList — Audit21G3biostodayTests가 14개 언어 폭을 UIFont로 잰다.
        let verticalList = TodayPresentation.statsUseVerticalList(dynamicTypeSize)

        return VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            SectionHeader(icon: "chart.bar.fill", title: "home.dive_statistics".localized)
            VStack(spacing: 0) {
                if verticalList {
                    HomeSecondaryStatRow(icon: "number",
                                         label: "home.total_dives_label".localized,
                                         value: "\(viewModel.totalDives)")
                    Divider().padding(.leading, HomeSecondaryStatRow.dividerInset)
                    HomeSecondaryStatRow(icon: "clock",
                                         label: "home.total_time_label".localized,
                                         value: "\(totalTimeNumber) \(totalTimeUnit)")
                    if let maxDepth {
                        Divider().padding(.leading, HomeSecondaryStatRow.dividerInset)
                        HomeSecondaryStatRow(icon: "arrow.down.to.line",
                                             label: "stats.scuba_max_depth".localized,
                                             value: "\(maxDepth) \(viewModel.settings.depthUnit.symbol)")
                    }
                } else {
                    // 위쪽 정렬: 라벨이 두 줄이 되는 언어에서도 세 값의 줄이 맞게(todayStat 주석 참조).
                    HStack(alignment: .top, spacing: 0) {
                        todayStat(value: "\(viewModel.totalDives)", unit: "",
                                  label: "home.total_dives_label".localized)
                        statDivider
                        todayStat(value: totalTimeNumber, unit: totalTimeUnit,
                                  label: "home.total_time_label".localized)
                        if let maxDepth {
                            statDivider
                            todayStat(value: maxDepth,
                                      unit: viewModel.settings.depthUnit.symbol,
                                      label: "stats.scuba_max_depth".localized)
                        }
                    }
                    .padding(.vertical, DiveSpacing.md)
                    .padding(.horizontal, DiveSpacing.lg)
                }

                if let avgTempC {
                    if verticalList {
                        Divider().padding(.leading, HomeSecondaryStatRow.dividerInset)
                    } else {
                        Divider()
                    }
                    HomeSecondaryStatRow(icon: "thermometer.medium",
                                         label: "home.avg_temp_label".localized,
                                         value: UnitConversion.formatTemp(avgTempC, unit: viewModel.settings.temperatureUnit,
                                                                          fractionDigits: 0))
                }
                if let avgSAC {
                    if avgTempC != nil || verticalList {
                        Divider().padding(.leading, HomeSecondaryStatRow.dividerInset)
                    } else {
                        Divider()
                    }
                    HomeSecondaryStatRow(icon: "lungs.fill",
                                         label: "log.avg_sac".localized,
                                         value: DiveLogGasDisplay.averageSACText(avgSAC))
                }
            }
            .glassCard(padding: 0)
        }
    }

    private func todayStat(value: String, unit: String, label: String) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            MetricValue(value: value, unit: unit,
                        valueFont: DiveTypography.Phone.metricNumber,
                        unitFont: DiveTypography.Phone.unitSmall)
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                // v2.1 (14개 언어 캡처 점검): 한 줄 고정 + 0.7 축소로도 안 들어가는 언어가 있어 '스쿠버 최대 수심'이
                //   es·fr·pt-BR·ru에서 'Profundidad máx. de b…'로 잘렸다(오너 원칙: 잘림 금지). 로그북 요약 셀처럼 두 줄까지
                //   허용한다 — 줄바꿈이 축소·잘림보다 낫다. 값들의 줄이 어긋나지 않게 행은 위쪽 정렬이다(아래 statsCard).
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(unit.isEmpty ? value : "\(value) \(unit)")"))
    }

    private var statDivider: some View {
        Rectangle()
            .fill(DiveColors.iphoneCardBorder)
            .frame(width: 1, height: 40)
    }

    /// 스쿠버 로그만의 최대 수심(프리다이브 왜곡 방지 — 홈/프로필과 동일 판정), 표시 문자열.
    /// v2.1 (2026-09-22, 단위 점검): **formatDepth 경유** — 피트는 정수, 미터는 소수 1자리가 이 앱의 규약이다. 종전에는
    ///   미리 피트로 바꾼 값을 decimal(항상 1자리)로 찍어, 같은 화면의 히어로("61 ft")와 어긋나는 "60.7 ft"가 나왔다.
    ///   레거시 홈은 v2.0.1에서 같은 결함을 고쳤는데(maxDepthText) 리뉴얼 Today에는 옮겨지지 않았다 — 값의 변환은 맞았다.
    /// v2.1 (2026-09-22, 전체 점검): 스쿠버 로그가 없으면 nil — 종전 `?? 0`은 프리다이빙만 있는 사용자에게 '0.0 m'를 찍었다.
    ///   계산은 DiveAggregateStats.scubaMaxDepthM 한 곳.
    private var maxDepthText: String? {
        guard let scubaMax = DiveAggregateStats.scubaMaxDepthM(samples: viewModel.logbookStatSamples) else { return nil }
        return UnitConversion.formatDepth(scubaMax, unit: viewModel.settings.depthUnit, withSymbol: false)
    }

    private var totalTimeNumber: String {
        let h = Int(viewModel.totalDiveTime) / 3600
        let m = (Int(viewModel.totalDiveTime) % 3600) / 60
        return h > 0 ? "\(h)" : "\(m)"
    }

    private var totalTimeUnit: String {
        Int(viewModel.totalDiveTime) / 3600 > 0 ? "unit.hour_short".localized : "unit.min".localized
    }

    // MARK: - Empty state (로그 0개 — 히어로 머신은 위에서 그대로 동작)

    private var emptyState: some View {
        EmptyStateView(
            icon: "water.waves",
            title: "home.empty_title".localized,
            message: "home.empty_subtitle".localized,
            actionTitle: "home.start_first_dive".localized,
            action: { showWatchSetupGuide = true }
        )
    }
}

// MARK: - Cloud sync chip (툴바 액세서리 — ImprovedHomeView cloudSyncIndicator와 동일 시맨틱)
// 레거시 뷰의 private 구현을 건드리지 않기 위한 Phase 2 사본 — Phase 7 레거시 정리 시 단일화.

struct CloudSyncStatusChip: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @Binding var showAlert: Bool
    @Binding var errorTitle: String
    @Binding var errorMessage: String

    var body: some View {
        let (color, key, errMsg): (Color, String, String?) = {
            switch viewModel.cloudSyncStatus {
            case .syncing:          return (DiveColors.statAmber, "home.status.syncing", nil)
            case .succeeded:        return (DiveColors.statEmerald, "home.status.synced", nil)
            case .idle:             return (DiveColors.iphoneLabelSecondary, "home.status.local_only", nil)
            case .offline(let msg): return (DiveColors.statAmber, "home.status.offline", msg)
            case .failed(let msg):  return (DiveColors.statRose, "home.status.sync_failed", msg)
            }
        }()
        let isIdle: Bool = { if case .idle = viewModel.cloudSyncStatus { return true }; return false }()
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
                NavigationLink {
                    CloudBackupSettingsView(vm: viewModel)
                } label: { chip }
                .buttonStyle(.plain)
                .accessibilityHint(Text("home.status.local_only.hint".localized))
            } else if let msg = errMsg {
                Button {
                    errorMessage = msg
                    errorTitle = { if case .offline = viewModel.cloudSyncStatus { return "home.status.offline" }
                                   return "home.status.sync_failed" }()
                    showAlert = true
                } label: { chip }
                .buttonStyle(.plain)
                .accessibilityHint(Text(msg))
            } else {
                chip
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(key.localized))
    }
}

// MARK: - 표시 판정 (순수 함수 — Audit21G3biostodayTests)

/// v2.1 (2026-09-22, 전체 점검): Today의 표시 판정을 뷰 밖으로 — 표로 테스트할 수 있게.
enum TodayPresentation {
    /// AI 섹션의 '전체 보기'를 보이는가 — 분석할 스쿠버 로그나 이미 있는 리포트가 있어야 목록에 볼 것이 있다(리뷰 반영 2026-09-22).
    nonisolated static func showsReportListLink(analyzableLogCount: Int, reportCount: Int) -> Bool {
        analyzableLogCount > 0 || reportCount > 0
    }

    /// 최근 다이빙 히어로가 최대 수심을 그리는가.
    ///
    /// 수심을 쓰지 않는 프리다이빙 종목(STA/DYN/DNF)은 그리지 않는다 — 워치 `DiveLogRecord.freediveUsesDepth`와 같은 판정이다.
    /// 종목 태그가 없는 옛 로그와 스쿠버는 '수심이 기록됐는가'(0.05 m 초과, 로그북 행·상세·공유 카드와 같은 경계)로 가른다.
    nonisolated static func heroShowsDepth(_ log: DiveLog) -> Bool {
        guard log.maxDepth > 0.05 else { return false }
        guard (log.diveMode ?? .scuba) == .freedive else { return true }
        return !["STA", "DYN", "DNF"].contains(log.freediveDiscipline ?? "")
    }

    /// 히어로의 모드 표시 — 프리다이빙 세션이면 "프리다이빙 · STA"(종목 태그가 없으면 모드 이름만), 스쿠버는 nil.
    /// 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF)는 AIDA/CMAS 공통 약어라 번역하지 않는다(로그 상세 헤더와 같은 표기).
    static func heroModeTag(_ log: DiveLog) -> String? {
        guard (log.diveMode ?? .scuba) == .freedive else { return nil }
        let mode = DiveMode.freedive.localizedName
        guard let tag = log.freediveDiscipline, !tag.isEmpty else { return mode }
        return "\(mode) · \(tag)"
    }

    /// 최근 다이빙 섹션의 행 — 히어로가 최신 다이빙을 보여 주면 그 로그는 빼고 다음 3개, 아니면 앞의 3개.
    /// 빈 배열이면 섹션을 그리지 않는다.
    nonisolated static func recentRows(_ logs: [DiveLog], heroIsLatest: Bool) -> [DiveLog] {
        heroIsLatest ? Array(logs.dropFirst().prefix(3)) : Array(logs.prefix(3))
    }

    /// 통계 카드를 세 칸 대신 한 줄씩 그리는가 — xLarge 이상.
    /// 경계의 근거: 375pt 기기의 세 칸(칸당 ≈98pt)에서 large까지는 14개 언어 라벨이 0.85 축소 두 줄 안에 여유 있게 들어가고,
    /// xLarge는 pl `Maks. głębokość scuba`가 1pt 안쪽으로 겨우 들어가며, xxLarge부터는 세 줄이 필요하다.
    nonisolated static func statsUseVerticalList(_ size: DynamicTypeSize) -> Bool {
        size >= .xLarge
    }
}

/// v2.1 (2026-09-22, 전체 점검): Today AI 카드의 점수 링. 링 지름은 숫자 글꼴(DiveTypography.Phone.metricNumber)과 같은
/// 비율로 커진다 — 숫자만 Dynamic Type을 따르고 링이 56pt 고정이던 탓에 큰 글자에서 '100'이 잘렸다.
enum TodayScoreRingLayout {
    /// 기본 글자 크기(large)의 링 지름.
    static let baseDiameter: CGFloat = 56
    /// metricNumber의 기준 크기와 상한 — `scaled(30, cap: 39)`. 테스트가 DiveDesignSystem 원문과 대조한다.
    static let baseFontSize: CGFloat = 30
    static let maxFontSize: CGFloat = 39
    /// 링 안쪽 좌우 여백과 숫자의 최소 축소 배율.
    static let textPadding: CGFloat = 6
    static let minimumScale: CGFloat = 0.7

    /// Dynamic Type으로 키운 기준 크기(UIFontMetrics.default.scaledValue(for: 30)) → 실제 숫자 크기(상한 적용).
    static func fontSize(scaledBase: CGFloat) -> CGFloat {
        min(scaledBase, maxFontSize)
    }

    /// 숫자 크기에 비례한 링 지름 — 기본 크기에서 56pt, 상한(39pt)에서 72.8pt. 기본보다 작은 글자에서는 56pt 그대로다
    /// (좌우 여백 6pt는 고정이라, 링까지 줄이면 작은 글자에서 오히려 여유가 줄어든다).
    static func diameter(fontSize: CGFloat) -> CGFloat {
        max(baseDiameter, baseDiameter * fontSize / baseFontSize)
    }

    /// 현재 글자 크기의 링 지름. metricNumber와 같은 UIFontMetrics.default를 읽는다.
    static var currentDiameter: CGFloat {
        diameter(fontSize: fontSize(scaledBase: UIFontMetrics.default.scaledValue(for: baseFontSize)))
    }
}

#endif

/// 투데이 동기화 카드의 행동 — 재시도로 풀리는 오류인가, 설정을 봐야 하는 오류인가. 순수 함수(TodaySyncRetryRouteTests).
/// v2.1 (2026-09-22, 전체 점검): 백업이 켜져 있는데 iCloud 계정이 없으면 재시도는 약 7초 계정 확인 후 같은 실패로 끝난다.
enum TodaySyncRetryRoute {
    static func opensBackupSettings(backupEnabled: Bool, iCloudAvailable: Bool) -> Bool {
        backupEnabled && !iCloudAvailable
    }
}
