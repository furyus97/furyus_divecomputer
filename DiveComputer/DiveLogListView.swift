import SwiftUI

private enum DiveLogAlertKind: Identifiable {
    case deleteSingle(DiveLog)
    case deleteAll
    case deleteSelected

    var id: String {
        switch self {
        case .deleteSingle(let log):
            return "single-\(log.id.uuidString)"
        case .deleteAll:
            return "all"
        case .deleteSelected:
            return "selected"
        }
    }
}

struct DiveLogListView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    @State private var activeAlert: DiveLogAlertKind?
    @State private var isSelectionMode = false
    @State private var selectedLogIDs: Set<UUID> = []
    // v1.1.4 (2026-07 실기기 피드백): 기록이 늘면 찾기 어려움 → 위치/모드 검색.
    @State private var searchText = ""
    // 2.2 (lane F): 로그북 보기 — 기본은 오늘과 같은 '모든 다이브'. '여행'은 TripViews.swift.
    @State private var logbookMode: LogbookMode = .allDives
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // v1.1.5 (2026-07): 내부 NavigationStack 제거 — 이 뷰는 (a) 로그북 탭 루트, (b) 홈 "모두 보기"에서
        //   push 두 곳에서 쓰인다. 자체 스택을 가지면 홈 push 시 중첩(부모+자식) → .searchable/툴바가 내부
        //   스택에 부착돼 불안정했다. 스택은 각 사용처(ContentView 탭 래핑 / 홈 스택)가 제공. (DivePlannerView 패턴)
            content
                // v2.1 (2026-09-22, 전체 점검): 선택 모드에서는 제목이 선택 개수다(iOS 관례 — 사진·메일).
                //   툴바의 '선택 삭제 (n)'은 아이콘만 그려져 개수가 확인창에서야 처음 보였다.
                .navigationTitle(Text(isSelectionMode ? selectionTitle : "log.header_title".localized))
                .navigationBarTitleDisplayMode(.large)
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic),
                            prompt: Text("log.search_prompt".localized))
                // v2.0.1 (감사 P2): 검색어가 바뀌면 선택을 비운다.
                //   종전에는 선택이 필터를 넘어 살아남아 '삭제 (n)'이 **지금 화면에 없는** 다이브를 지웠다.
                //   확인창도 개수만 보여줘서 무엇이 지워지는지 알 수 없었다 — 되돌릴 수 없는 동작이다.
                .onChange(of: searchText) { _, _ in
                    if !selectedLogIDs.isEmpty { selectedLogIDs.removeAll() }
                }
                // 2.2 (lane F): 여행 모드에는 다중 선택이 없다 — 모드를 바꾸면 선택 모드를 닫는다.
                .onChange(of: logbookMode) { _, mode in
                    if mode == .trips { isSelectionMode = false; selectedLogIDs.removeAll() }
                }
                // 2.2 통합: 이 앱의 로그가 0개가 되면(전체 삭제·계정 정리·동기화) 보기를 '모든 다이브'로 되돌린다.
                //   모드 선택기는 로그가 있을 때만 그려지므로, '여행'에 남은 채 가져온 다이브만 남으면 사용자가 모드를
                //   되돌릴 방법이 없었다. 로그가 없는 '여행' 보기는 뜻이 없다(여행은 이 앱의 로그만 묶는다).
                .onChange(of: viewModel.logs.isEmpty, initial: true) { _, isEmpty in
                    if isEmpty && logbookMode != .allDives { logbookMode = .allDives }
                }
                .toolbar { toolbarContent }
                .alert(item: $activeAlert) { alert in
                    switch alert {
                    case .deleteSingle(let log):
                        return Alert(
                            title: Text("log.delete_title".localized),
                            message: Text("log.delete_confirm".localized),
                            primaryButton: .destructive(Text("log.delete".localized)) {
                                withAnimation {
                                    viewModel.deleteDiveLog(log)
                                }
                            },
                            secondaryButton: .cancel(Text("log.cancel".localized))
                        )
                    case .deleteAll:
                        return Alert(
                            title: Text("log.delete_all_title".localized),
                            message: Text("log.delete_all_confirm".localized),
                            primaryButton: .destructive(Text("log.delete".localized)) {
                                withAnimation {
                                    viewModel.deleteAllDiveLogs()
                                    selectedLogIDs.removeAll()
                                    isSelectionMode = false
                                }
                            },
                            secondaryButton: .cancel(Text("log.cancel".localized))
                        )
                    case .deleteSelected:
                        return Alert(
                            title: Text(deleteSelectedTitle),
                            message: Text(deleteSelectedMessage),
                            primaryButton: .destructive(Text("log.delete".localized)) {
                                let ids = selectedLogIDs
                                withAnimation {
                                    viewModel.deleteDiveLogs(ids: ids)
                                    selectedLogIDs.removeAll()
                                    isSelectionMode = false
                                }
                            },
                            secondaryButton: .cancel(Text("log.cancel".localized))
                        )
                    }
                }
    }
}

// MARK: - Content
private extension DiveLogListView {

    var content: some View {
        // 2.2 통합: 목록 끝의 가져온 다이브 섹션이 이 검색어로 결과를 보여 주는지 — 한 번 계산해 두 보기가 같이 쓴다.
        //   레인 A의 게이트는 '모든 다이브' 분기에만 있었고, 레인 F의 '여행' 분기는 그 섹션 바로 위에 '결과 없음'을 그렸다.
        let importedMatches = ImportedDiveLogbookSection.hasMatches(viewModel, searchText: searchText)
        // 네이티브 List (스와이프 삭제 + pull-to-refresh).
        // v1.1.4 (2026-06 구조 디톡스): 행은 카드 chrome 없는 네이티브 list row(separator 표시),
        //   상단 statsSummary도 평면 요약(글래스/cardAccent 제거) — 카드 피드가 아닌 네이티브 로그북.
        return List {
            Section {
                VStack(alignment: .leading, spacing: DiveSpacing.md) {
                    // v1.2 (2026-06 P3): 빈 상태에선 headerSubtitle을 숨긴다 — 같은 "아직 다이브 없음"
                    //   문구가 아래 EmptyStateView(title+message)와 중복 표시되던 것 제거. 통계 요약과
                    //   동일 게이트로 묶어, 로그가 있을 때만 부제+통계를 노출.
                    // v2.2 (io, 오너 결정 §7): 부제·통계 요약은 가져온 다이브만 있어도 보인다(통계에 들어가므로).
                    //   여행 보기 선택기는 여전히 이 앱의 로그가 있을 때만 — 여행은 logs로만 묶는다(lane F).
                    if viewModel.totalDives > 0 {
                        Text(headerSubtitle)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        statsSummary
                    }
                    if !viewModel.logs.isEmpty {
                        LogbookModePicker(mode: $logbookMode)   // 2.2 (lane F)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: DiveSpacing.lg, leading: DiveSpacing.xxl, bottom: DiveSpacing.md, trailing: DiveSpacing.xxl))
            }

            // v2.2 (lane A): 가져온 다이브만 있을 때 '다이빙 없음'·'결과 없음'이 그 섹션 위에 함께 뜨지 않게.
            if viewModel.logs.isEmpty && !ImportedDiveLogbookSection.hasAny(viewModel) {
                Section {
                    // v2.1 (2026-09-22, 전체 점검): 제목과 설명이 같은 문장('다이빙 없음 / 다이빙 없음')이라 렌더링 결함처럼 읽혔고
                    //   아무 안내도 없었다. 설명은 기록이 어디서 오는지 말한다(log.empty_desc).
                    EmptyStateView(
                        icon: "water.waves",
                        title: "home.no_dives".localized,
                        message: "log.empty_desc".localized
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: DiveSpacing.md, leading: DiveSpacing.xxl, bottom: DiveSpacing.md, trailing: DiveSpacing.xxl))
                }
            } else if logbookMode == .trips {
                // 2.2 (lane F): 여행 묶음 — 이 모드에서만 계산한다(기본 모드 스크롤 비용 불변).
                TripListSections(viewModel: viewModel, searchText: searchText)
                    .noResultsHidden(when: importedMatches)
            } else if filteredLogs.isEmpty && !importedMatches {
                // 검색 결과 없음
                Section {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "log.search_no_results".localized,
                        message: "log.search_no_results_desc".localized
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: DiveSpacing.md, leading: DiveSpacing.xxl, bottom: DiveSpacing.md, trailing: DiveSpacing.xxl))
                }
            } else {
                // v1.1.4 (2026-07 리뷰): 타임라인 — 월별 섹션 헤더로 스캔성↑. 균일 Compact 행(Apple Photos/Health식).
                //   장소를 주 텍스트로, 점수는 작은 pill.
                ForEach(monthGroups, id: \.key) { group in
                    Section {
                        ForEach(group.logs) { log in
                            logRow(log)
                                .listRowSeparator(.visible)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(
                                    top: DiveSpacing.xs,
                                    leading: DiveSpacing.lg,
                                    bottom: DiveSpacing.xs,
                                    trailing: DiveSpacing.lg))
                                // 선택 모드에서는 스와이프 삭제 비활성 (커스텀 다중 선택 UI 사용).
                                // 다이브 로그는 가치가 큰 기록 → 스와이프 삭제도 확인 다이얼로그 경유(즉시 삭제 방지).
                                //   full swipe도 즉시 삭제가 아니라 확인 alert를 띄움(컨텍스트/선택 삭제와 동일 안전장치).
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if !isSelectionMode {
                                        Button(role: .destructive) {
                                            activeAlert = .deleteSingle(log)
                                        } label: {
                                            Label("log.delete".localized, systemImage: "trash")
                                        }
                                        .accessibilityLabel("a11y.delete".localized)
                                    }
                                }
                        }
                    } header: {
                        monthHeader(title: group.title, count: group.logs.count)
                    }
                }
            }
            // v2.2 (lane A): 다른 컴퓨터에서 가져온 다이브 — '가져옴' 배지, 읽기 전용 상세(ImportedDiveLogViews.swift)
            ImportedDiveLogbookSection(viewModel: viewModel, searchText: searchText)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .refreshable {
            await refreshLogbook()
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 당겨서 새로고침은 사용자가 '빠진 다이브'를 찾을 때 하는 동작이다.
    ///   종전엔 `prepareCloudSync()`(force: false)를 그대로 불러 (a) 실행·포그라운드 동기화 30초 안이면 throttle로
    ///   즉시 return — 아무 일도 안 했고, (b) 백업을 끈 사용자·iCloud 미가용이면 재시도 대기 2 s + 5 s 동안 스피너만
    ///   돌다 조용히 끝났으며, (c) 로그가 비어 있으면 그 7초 동안 'iCloud와 동기화 중' 전면 오버레이까지 떴다 —
    ///   사용자가 직접 끈 설정과 모순된다. 사용자 요청이므로 throttle을 건너뛰고(force), 백업이 켜져 있고 iCloud가
    ///   가용할 때만 동기화를 연다. 실행/포그라운드 경로의 오버레이 게이트는 뷰모델 소관이다(여기서 고치지 않는다).
    func refreshLogbook() async {
        let cloud = CloudKitManager.shared
        guard cloud.backupEnabled else { return }
        await cloud.refreshAccountStatus()
        guard DiveLogRefreshPolicy.runsCloudSync(backupEnabled: cloud.backupEnabled,
                                                 iCloudAvailable: cloud.isICloudAvailable) else { return }
        await viewModel.prepareCloudSync(force: true)
    }

    // MARK: - Header
    var headerSubtitle: String {
        // v2.2 (io): 다이브 수는 로그북 통계와 같은 수(가져온 다이브 포함 — vm.totalDives).
        let count = viewModel.totalDives
        if count == 0 {
            return "log.no_dives_yet".localized
        }
        // Phase 3 (§C-2): 요약에서 평균점수 제거 — 점수는 Analysis(리포트) 소관.
        if UIRenewal.phase3Provenance {
            return String(format: "log.subtitle_count_format".localized, locale: .current, count)
        }
        let avgScore = averageScore
        if avgScore > 0 {
            return String(format: "log.subtitle_format".localized, count, avgScore)
        }
        return String(format: "log.subtitle_count_format".localized, locale: .current, count)
    }

    var averageScore: Int {
        // P1 재검증: 합성 리포트는 평균에서 제외(DiveReportPolicy).
        let reports = DiveReportPolicy.scoringReports(viewModel.logs.compactMap { viewModel.report(for: $0) })
        guard !reports.isEmpty else { return 0 }
        return reports.reduce(0) { $0 + $1.diveScore } / reports.count
    }

    // MARK: - Stats Summary (flat native list-summary row)
    // v1.1.4 (2026-06 마무리): glassCard + cardAccent 조합 제거 → 행을 네이티브 리스트로 바꿨는데 상단만
    //   '대시보드 카드'로 남던 잔존 템플릿 느낌 제거. 평면 3열 요약(헤더 톤)으로 낮춤. max-depth만 단일
    //   브랜드 액센트(statCyan), 나머지 중립. 값/단위/VoiceOver 라벨은 그대로.
    //   Datum(2026-09-28, §1.1): 그 액센트도 장식이라 걷는다 — 세 값이 같은 중립(DatumStatusInk.logbookMaxDepthValue).
    var statsSummary: some View {
        // v2.1 (2026-09-22, 전체 점검): 스쿠버 로그가 없으면(프리다이빙만 기록한 계정) 최대·평균 수심은 값이 없다.
        //   종전엔 `?? 0`/`return 0`이 formatDepth를 거쳐 '0.0 m'로 찍혀 측정값처럼 보였다 — '—'로, 단위 없이.
        let unit = viewModel.settings.depthUnit
        // v2.2 (io, 오너 결정 §7): 가져온 다이브도 로그북 통계에 들어간다 — 합치는 곳은 vm.logbookStatSamples 한 곳.
        let statSamples = viewModel.logbookStatSamples
        let maxDepth = DiveLogSummaryDepth.maxDepth(samples: statSamples)
        let avgDepth = DiveLogSummaryDepth.averageDepth(samples: statSamples)
        // v2.1 (2026-09-22, 전체 점검 — de AX5 캡처): 접근성 글자 크기에서는 3열이 라벨을 음절 단위로 끊고('Ge-samt-zeit')
        //   값까지 잘랐다('3…n.'). 그 크기에서는 라벨 왼쪽 · 값 오른쪽의 세로 목록으로 바꾼다(투데이 통계 카드와 같은 선택).
        if dynamicTypeSize.isAccessibilitySize {
            return AnyView(VStack(spacing: DiveSpacing.sm) {
                summaryListRow(label: "log.total_time_label".localized, value: formatTotalTimeValue(viewModel.totalDiveTime),
                               unit: "unit.min".localized, color: DiveColors.iphoneLabelSecondary)
                summaryListRow(label: "stats.scuba_max_depth".localized, value: DiveLogSummaryDepth.valueText(maxDepth, unit: unit),
                               unit: maxDepth == nil ? "" : unit.symbol, color: DatumStatusInk.logbookMaxDepthValue(datum: UIRenewal.datumSurfaces))
                summaryListRow(label: "stats.scuba_avg_depth".localized, value: DiveLogSummaryDepth.valueText(avgDepth, unit: unit),
                               unit: avgDepth == nil ? "" : unit.symbol, color: DiveColors.iphoneLabelSecondary)
            }
            .padding(.vertical, DiveSpacing.sm))
        }
        return AnyView(HStack(spacing: 0) {
            summaryCell(
                label: "log.total_time_label".localized,
                value: formatTotalTimeValue(viewModel.totalDiveTime),
                unit: "unit.min".localized,
                color: DiveColors.iphoneLabelSecondary
            )
            summaryDivider
            summaryCell(
                label: "stats.scuba_max_depth".localized,
                value: DiveLogSummaryDepth.valueText(maxDepth, unit: unit),
                unit: maxDepth == nil ? "" : unit.symbol,
                color: DatumStatusInk.logbookMaxDepthValue(datum: UIRenewal.datumSurfaces)
            )
            summaryDivider
            summaryCell(
                label: "stats.scuba_avg_depth".localized,
                value: DiveLogSummaryDepth.valueText(avgDepth, unit: unit),
                unit: avgDepth == nil ? "" : unit.symbol,
                color: DiveColors.iphoneLabelSecondary
            )
        }
        .padding(.vertical, DiveSpacing.sm))
    }

    /// 접근성 크기용 요약 행 — 라벨은 줄바꿈되고 값은 잘리지 않는다.
    func summaryListRow(label: String, value: String, unit: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.sm) {
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DiveSpacing.sm)
            Text(unit.isEmpty ? value : value + " " + unit)
                .font(DiveTypography.Phone.primaryValue)
                .foregroundColor(color)
                .monospacedDigit()
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    var summaryDivider: some View {
        Rectangle()
            .fill(DiveColors.iphoneDivider)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
    }

    func summaryCell(label: String, value: String, unit: String, color: Color) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            HStack(alignment: .lastTextBaseline, spacing: DiveSpacing.xxs) {
                Text(value)
                    .font(DiveTypography.Phone.primaryValue)
                    .foregroundColor(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit)
                        .font(DiveTypography.Phone.unitText)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        // v2.1 (2026-09-22, 전체 점검): 라벨·값·단위가 VoiceOver 세 정거장('총 시간', '608', '분')으로 쪼개졌다 — 한 요소로.
        .accessibilityElement(children: .combine)
    }

    func formatTotalTimeValue(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(seconds) / 60
        return "\(totalMinutes)"
    }

    /// v1.1.4 (2026-07 실기기 피드백): 전부 균일한 Compact 행으로(월 섹션 헤더 유지).
    ///   긴 로그에 스캔성·일관성 모두 향상.
    struct MonthGroup { let key: Int; let title: String; let logs: [DiveLog] }

    /// 검색 필터링된 로그 — 위치·모드로 매칭(대소문자·발음 구별 기호 무시, 로케일 인식). 빈 검색어면 전체.
    var filteredLogs: [DiveLog] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return viewModel.logs }
        return viewModel.logs.filter { log in
            DiveLogSearch.matches(location: log.location,
                                  modeName: (log.diveMode ?? .scuba).localizedName,
                                  query: q)
        }
    }

    /// 월별 그룹 — filteredLogs(날짜 내림차순)를 월 버킷으로, 순서 보존. 타임라인 섹션용.
    var monthGroups: [MonthGroup] {
        var order: [Int] = []
        var buckets: [Int: [DiveLog]] = [:]
        for log in filteredLogs {
            // 2.2 (lane timezone): 월 묶음도 다이브 현지 날짜로 — 행에 찍힌 날짜와 섹션 제목이 갈라지지 않게.
            let comps = DiveLocalTime.localDay(log.date, in: log.displayTimeZone)
            let key = (comps.year ?? 0) * 100 + (comps.month ?? 0)
            if buckets[key] == nil { order.append(key); buckets[key] = [] }
            buckets[key]?.append(log)
        }
        return order.map { key in
            let logs = buckets[key] ?? []
            let title = logs.first.map { DiveLocalTime.monthYear($0.date, in: $0.displayTimeZone) } ?? ""
            return MonthGroup(key: key, title: title, logs: logs)
        }
    }

    /// 타임라인 월 섹션 헤더 — 월 + 다이브 수, 조용한 톤.
    func monthHeader(title: String, count: Int) -> some View {
        HStack(spacing: DiveSpacing.sm) {
            Text(title)
                .font(DiveTypography.Phone.sectionHeader)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            // v2.0.2 (디자인 검토): 숫자만 있으면 '2026년 9월  8'이 날짜처럼 읽힌다 — 단위를 붙인다.
            Text(String(format: "log.month_count_format".localized, locale: .current, count))
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .monospacedDigit()
            Spacer()
        }
        .textCase(nil)
        .padding(.top, DiveSpacing.xs)
    }

    @ViewBuilder
    func logRow(_ log: DiveLog) -> some View {
        // 균일 Compact 행 — 장소 주텍스트·점수 작은 pill.
        let rowContent = DiveLogCard(log: log, report: viewModel.report(for: log), depthUnit: viewModel.settings.depthUnit)

        if isSelectionMode {
            Button {
                toggleSelection(for: log.id)
            } label: {
                HStack(spacing: DiveSpacing.md) {
                    Image(systemName: selectedLogIDs.contains(log.id) ? "checkmark.circle.fill" : "circle")
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(selectedLogIDs.contains(log.id) ? DiveColors.depthProminent : DiveColors.iphoneLabelTertiary)
                        // v2.1 (2026-09-22, 전체 점검): 라벨 없는 기호였다 — 선택 상태는 아래 .isSelected 특성이 말한다.
                        .accessibilityHidden(true)

                    DiveLogCard(log: log, report: viewModel.report(for: log), depthUnit: viewModel.settings.depthUnit, showsChevron: false)
                }
            }
            .buttonStyle(.plain)
            // v2.1 (2026-09-22, 전체 점검): 되돌릴 수 없는 삭제 직전에 어느 행이 골라졌는지 VoiceOver가 알 수 없었다.
            .accessibilityAddTraits(selectedLogIDs.contains(log.id) ? .isSelected : [])
        } else {
            rowContent
                // 네이티브 List 디스클로저(>)를 숨기고 카드 자체 chevron만 사용 (이중 화살표 방지)
                .background(
                    NavigationLink {
                        DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
                    } label: { EmptyView() }
                    .opacity(0)
                )
            .contextMenu {
                Button(role: .destructive) {
                    activeAlert = .deleteSingle(log)
                } label: {
                    Label("log.delete".localized, systemImage: "trash")
                }
                .accessibilityLabel("a11y.delete".localized)
            }
        }
    }

    func toggleSelection(for id: UUID) {
        if selectedLogIDs.contains(id) {
            selectedLogIDs.remove(id)
        } else {
            selectedLogIDs.insert(id)
        }
    }
}

// MARK: - Toolbar
private extension DiveLogListView {

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        // v1.2 (2026-06 정밀): 선택 모드에서 종료(Done)/선택 삭제(n) 어포던스가 오버플로 메뉴에만 숨어 있던 문제 수정.
        //   선택 모드일 때 상단바에 직접 노출 — 좌측 Done(선택 종료), 우측 Delete Selected (n)(파괴적).
        //   비선택(일반) 모드의 오버플로 메뉴(선택/전체 삭제)는 그대로 유지한다.
        if !viewModel.logs.isEmpty {
            if isSelectionMode {
                // 선택 종료 (Done)
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSelectionMode = false
                            selectedLogIDs.removeAll()
                        }
                    } label: {
                        Text("log.done".localized)
                            .foregroundColor(DiveColors.accentProminent)
                    }
                }

                // 선택 삭제 (n) — 선택된 항목이 없으면 비활성. 삭제는 기존 확인 alert(.deleteSelected) 경유.
                // v2.1 (2026-09-22, 전체 점검): 내비게이션 바의 Label은 아이콘만 그려져 '(n)'이 한 번도 보이지 않았고,
                //   VoiceOver 라벨도 개수 없는 '삭제'로 덮여 있었다. 개수는 선택 모드의 화면 제목(selectionTitle)이 보여 주고,
                //   버튼의 VoiceOver 라벨은 개수를 포함한 문구를 읽는다.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        activeAlert = .deleteSelected
                    } label: {
                        Label(String(format: "log.delete_selected_format".localized, selectedLogIDs.count), systemImage: "trash")
                    }
                    .disabled(selectedLogIDs.isEmpty)
                    .accessibilityLabel(String(format: "log.delete_selected_format".localized, selectedLogIDs.count))
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // 선택 모드 진입 (2.2: 여행 모드에는 행 선택이 없다)
                        if logbookMode == .allDives {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isSelectionMode = true
                                }
                            } label: {
                                Label("log.select".localized, systemImage: "checkmark.circle.fill")
                            }

                            Divider()
                        }

                        // 전체 삭제
                        Button(role: .destructive) {
                            activeAlert = .deleteAll
                        } label: {
                            Label("log.delete_all".localized, systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundColor(DiveColors.accentProminent)
                    }
                    .accessibilityLabel("a11y.more_options".localized)
                }
            }
        }
    }
}

// MARK: - Alerts
private extension DiveLogListView {

    /// v2.1 (2026-09-22, 전체 점검): 선택 모드 제목 — 선택 개수. 번역은 수에 따라 형태가 바뀌지 않는 꼴
    ///   ('Выбрано: n', 'n ausgewählt', '%d개 선택됨')이라 1개에서도 문법이 맞다(복수형 처리는 따로 한다).
    var selectionTitle: String {
        String(format: "log.selected_count_format".localized, selectedLogIDs.count)
    }

    var deleteSelectedMessage: String {
        let count = selectedLogIDs.count
        if count == 1 {
            return "log.delete_selected_message".localized
        }
        return String(format: "log.delete_selected_message_multi".localized, count)
    }

    /// v5 (2026-05-28): 일괄 삭제 시 count를 title에 직접 표시 (실수 방지).
    var deleteSelectedTitle: String {
        let count = selectedLogIDs.count
        if count <= 1 {
            return "log.delete_selected_title".localized
        }
        return String(format: "log.delete_selected_title_multi".localized, locale: .current, count)
    }
}

// MARK: - Dive Log Compact Row (오래된 다이브 — 장소 주텍스트, 점수 작은 pill)
// v1.1.4 (2026-07 프리미엄 리디자인): 좌측 56pt 점수 링 → 모드 squircle 배지(작게), 날짜 제목 →
//   장소 제목(장소 강조), 큰 점수 → 우측 작은 pill(점수 강등). 홈 FigmaRecentDiveCard와 톤 통일.
//   타입명은 호환 위해 DiveLogCard 유지(Compact 행 콘텐츠).
struct DiveLogCard: View {
    let log: DiveLog
    let report: DiveReport?
    var depthUnit: DepthUnit = .meters  // v5 r (2026-05-29): 단위 일관성
    /// 선택 모드에서는 좌측 체크마크가 어포던스이므로 후행 chevron 숨김.
    var showsChevron: Bool = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 40pt 모드 배지 — Dynamic Type에 맞춰 아이콘과 함께 커지도록 스케일.
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = DiveSpacing.xxxl + DiveSpacing.sm

    private var mode: DiveMode { log.diveMode ?? .scuba }
    private var modeColor: Color { mode.primaryColor }
    /// 수심 표기 여부 — 프리다이브 STA/DYN(수심 0)은 깊이 무의미 → 숨김(홈 최근 카드와 일관)
    private var showsDepth: Bool { log.maxDepth > 0.05 }
    private var hasLocation: Bool { (log.location?.isEmpty == false) }
    /// 장소 우선 제목 — 없으면 날짜(+시:분으로 같은 날 복수 다이빙 구분).
    private var title: String {
        if let loc = log.location, !loc.isEmpty { return loc }
        return DiveLogRowFormat.titleDateTime(log.date, timeZone: log.displayTimeZone)
    }

    private var score: Int { report?.diveScore ?? 0 }
    /// 표시할 점수가 있을 때만 pill 노출 — 합성·빈 리포트는 숨긴다.
    /// v2.1 (2026-09-22, 전체 점검): 실측 리포트의 0점은 실제 점수라 이제 표시한다(빨간 0). 종전 "(>0)만" 규칙은
    ///   0점 다이브를 숨겨 투데이가 옛 다이브의 점수를 보이게 했다 — DiveReportPolicy.displayableScore 주석.
    /// P1 재검증: 점수 표시 여부는 DiveReportPolicy 단일 소스(합성 숨김, 무플래그).
    private var hasScore: Bool { DiveReportPolicy.displayableScore(report) != nil }

    private var dot: some View {
        // 상위 HStack의 DiveTypography.Phone.caption을 상속받아 주변 지표와 동일 크기 유지.
        Text("·").foregroundColor(DiveColors.iphoneLabelTertiary)
    }

    /// 지표 줄의 앞부분(수심 · 시간) — 한 줄 배치와 두 줄 배치가 같이 쓴다(v2.1, 2026-09-22 전체 점검).
    @ViewBuilder
    private var depthAndDuration: some View {
        if showsDepth {
            Text(UnitConversion.formatDepth(log.maxDepth, unit: depthUnit, withSymbol: false) + depthUnit.symbol)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            dot
        }
        Text(formatDuration(log.duration))
            .foregroundColor(DiveColors.iphoneLabelSecondary)
    }

    /// v2.1 (2026-09-22, 전체 점검 — 영어 AX2 캡처로 확인): 접근성 글자 크기에서는 배지·점수·셰브론을 한 줄에 두고,
    ///   정보 열(장소·수심·시간·날짜)을 그 아래 **전체 폭**으로 둔다. 한 줄 배치에서는 점수 pill이 폭을 가져가 정보 열이
    ///   100pt 안팎으로 좁아졌고, 제목이 'Seogwi…', 지표가 '18.… · 4…'로 잘렸다(375pt 실측 수정은 기본 크기만 봤다).
    @ViewBuilder
    private var rowLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                HStack(spacing: DiveSpacing.md) {
                    railSlot
                    modeBadge
                    Spacer(minLength: 0)
                    scorePill
                    chevron
                }
                infoColumn
            }
        } else {
            HStack(spacing: DiveSpacing.md) {
                railSlot
                modeBadge
                infoColumn
                scorePill
                chevron
            }
        }
    }

    @ViewBuilder
    private var railSlot: some View {
        // Phase 3 (§C-2): 행 좌측 4pt 미니 Depth Rail(최대수심 비례) — Depth Rail 시그니처 일관.
        // v2.1 (2026-09-22, 전체 점검): 수심이 없는 행(프리다이빙 STA/DYN)도 레일 자리는 비워 둔다. 종전엔 레일과
        //   그 뒤 간격(4 + 12pt)이 통째로 빠져, 그 행만 배지·제목이 16pt 왼쪽으로 붙어 목록 열이 지그재그가 됐다.
        //   빈 트랙(muted)을 그리면 '수심 0'으로 읽히므로 투명한 자리만 둔다. 폭은 MiniDepthRail의 4pt와 같다.
        if UIRenewal.phase3Provenance {
            if showsDepth {
                MiniDepthRail(maxDepth: log.maxDepth)
                    .frame(height: badgeSize)
            } else {
                Color.clear
                    .frame(width: DiveSpacing.xs, height: badgeSize)
            }
        }
    }

    private var modeBadge: some View {
        // Mode squircle badge (작게)
        ZStack {
            // Datum(2026-09-28 리뷰): 상세 헤더의 모드 칩과 같은 중립 — 모드는 식별 라벨이다(DatumStatusInk). 플래그 OFF는 종전 모드 색.
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                .fill(DatumStatusInk.logbookModeBadgeFill(mode, datum: UIRenewal.datumSurfaces))
            Image(systemName: mode.icon)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DatumStatusInk.logbookModeBadgeGlyph(mode, datum: UIRenewal.datumSurfaces))
        }
        .frame(width: badgeSize, height: badgeSize)
    }

    private var infoColumn: some View {
        // Info — 장소(주) + 지표(수심·시간·모드·날짜)
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            HStack(spacing: DiveSpacing.xs) {
                if hasLocation {
                    // 접근성 크기에서는 긴 장소명이 전체 폭에서도 넘칠 수 있다 — 세 줄까지 줄바꿈한다.
                    Text(title)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                } else {
                    // v2.1 (2026-09-22, 전체 점검): 장소 없는 행의 제목은 이 행의 날짜다. 375pt 기기(SE 2/3, 12/13 mini)에서
                    //   3자리 점수 행이면 ko·pt-BR·zh-Hant(선택 모드는 en·ru까지) 제목이 '2026년 10월 28일 오…'로 잘렸다.
                    //   한 줄에 다 들어가면 그대로, 아니면 날짜 / 시각 두 줄로 나눈다 — 잘리지 않는다.
                    ViewThatFits(in: .horizontal) {
                        Text(title)
                            .lineLimit(1)
                        // 두 줄 후보에는 줄 수 제한을 두지 않는다 — 글자 크기를 키워도 잘리지 않고 줄바꿈된다.
                        VStack(alignment: .leading, spacing: 0) {
                            Text(DiveLogRowFormat.titleDate(log.date, timeZone: log.displayTimeZone))
                            Text(DiveLogRowFormat.titleTime(log.date, timeZone: log.displayTimeZone))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // v2.1 (오너 결정 2026-09-21): 행의 '부분' 출처 태그는 없앴다. 설명할 자리가 없는 목록에서는 결함 표시로
                //   읽히고, 위치 권한을 끈 사용자는 모든 행에 영구히 붙는다. 출처는 상세 헤더의 뱃지가 말하고,
                //   그 뱃지를 탭하면 무엇이 빠졌는지 나온다(ProvenanceDisclosure).
            }
            .font(DiveTypography.Phone.body.weight(.semibold))
            .foregroundColor(DiveColors.iphoneLabelPrimary)

            // v2.1 (2026-09-22, 전체 점검): 375pt 기기에서 지표 한 줄(수심 · 시간 · 날짜)이 3자리 점수 행의 폭을 넘었다 —
            //   pt-BR '28 de mar., 2…', ru·de·fr·en도 잘렸다. 아래 v2.1 parity 실측은 402pt(iPhone 17 Pro)에서만 한 것이었다.
            //   iOS 18은 375pt 기기를 지원한다. 한 줄에 다 들어가면 그대로 두고, 아니면 날짜를 둘째 줄로 내린다.
            //   ViewThatFits는 각 후보의 이상적 폭(잘리기 전 폭)으로 고르므로 '잘린 한 줄'이 선택되는 일은 없다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DiveSpacing.xs) {
                    depthAndDuration
                    // v2.0.2 (디자인 검토): 모드 텍스트를 뺀다 — 왼쪽 배지(글리프 + 모드 색)가 이미 모드를
                    //   말하고 있어 중복이었고, 그 폭 때문에 날짜가 모든 행에서 '9월 5일 오…'로 잘렸다.
                    //   VoiceOver 라벨(a11y.dive_row)에는 원래 모드가 없으므로 접근성 손실은 없다.
                    if hasLocation {
                        dot
                        // v1.1.5 (2026-07): 시:분 추가 — 같은 날 같은 장소 복수 다이빙을 리스트에서 구분(차트는 이미 처리).
                        // v2.0.2: 24시간 표기로 압축('오전 12:53' → '00:53'). 상세 화면은 로케일 그대로다.
                        Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone))
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .layoutPriority(-1)
                    }
                    // (열 자체가 maxWidth·leading이라 여기 있던 Spacer(minLength: 0)는 필요 없다 — 간격 4pt만 먹고 있었다.)
                }
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    HStack(spacing: DiveSpacing.xs) {
                        depthAndDuration
                    }
                    if hasLocation {
                        // 제 줄을 가진 날짜는 글자 크기를 키운 사용자에게도 잘리지 않고 줄바꿈된다.
                        Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone))
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(DiveTypography.Phone.caption)
            .monospacedDigit()
            .lineLimit(1)
        }
        // v2.1 (리뉴얼 parity, 14개 언어 실측): 정보 열이 남는 폭을 전부 쓴다. 전에는 이 뒤에 `Spacer(minLength: sm)`가
        //   따로 있었고, HStack(spacing: md) 안에서 그것은 간격 12 + 최소폭 8 + 간격 12 = 32pt를 고정으로 먹었다 —
        //   캡처에서 '빈 공간이 남는데도 잘린다'로 보이던 폭이 바로 이것이다. 레거시는 그 낭비를 안고도 우연히 들어갔고,
        //   리뉴얼이 왼쪽에 수심 레일(4pt + 간격 12pt)을 넣자 3자리 점수(100) 행의 날짜가 14개 언어 중 7개
        //   (en·zh-Hans·zh-Hant·de·fr·pt-BR·ru)에서 'Sep 5 at 00:…'로 잘렸다 — 오너 원칙 '잘림 금지' 위반이고
        //   리뉴얼에서만 생기는 결함이라 전환 전에 막는다. 열을 maxWidth로 늘리면 pill과의 간격은 12pt 하나만 남아
        //   20pt를 회수한다(레일이 쓴 16pt보다 크다). layoutPriority만 올리는 수정은 효과가 없었다 — 폭 자체가 없었다.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var scorePill: some View {
        // Score badge (작은 pill)
        if hasScore {
            // v2.0 (감사): 등급이 색으로만 전달되면 색각 이상 사용자는 90점과 40점을 구분할 수 없다.
            // v2.1 (2026-09-23, 오너 지시): 등급 기호(●▲◆✕)를 뺀다 — 점수 **숫자**가 이미 등급의 근거이고(등급은 숫자에서
            //   나온다), VoiceOver는 등급 문구까지 읽는다(DiveLogRowAccessibility). 색은 보조 신호로만 남는다.
            Text("\(score)")
                .font(DiveTypography.Phone.body.weight(.bold))
                .monospacedDigit()
                .foregroundColor(DiveColors.scoreColor(for: score))
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(Capsule().fill(DiveColors.scoreColor(for: score).opacity(0.15)))
            .fixedSize()
        }
    }

    @ViewBuilder
    private var chevron: some View {
        // 탭 → 상세 이동 어포던스 (네이티브 리스트 디스클로저 대체).
        if showsChevron {
            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize()
        }
    }

    var body: some View {
        rowLayout
        .padding(.vertical, DiveSpacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // v2.0 (감사): .combine으로 합쳐진 라벨을 accessibilityLabel이 덮어쓰므로 점수 배지가
        //   발화에서 통째로 빠졌다(포맷 문자열에도 점수 자리가 없다). 점수는 라벨 뒤에 이어 붙인다 — 점수가 없으면 생략.
        // v2.1 (2026-09-22, 전체 점검): 라벨 조립은 DiveLogRowAccessibility로 옮겼다 — 장소가 있으면 날짜·시각이
        //   통째로 빠져 같은 장소의 다이브들이 똑같이 들렸고, 점수 문구(a11y.dive_score)의 '탭하면 상세 리포트'는
        //   실제 이동처(로그 상세)와 달랐다.
        .accessibilityLabel(Text(DiveLogRowAccessibility.label(
            location: hasLocation ? log.location : nil,
            date: log.date,
            timeZone: log.displayTimeZone,
            depthText: showsDepth ? UnitConversion.formatDepth(log.maxDepth, unit: depthUnit) : "—",
            durationText: formatDuration(log.duration),
            score: hasScore ? score : nil
        )))
        // 탭하면 상세로 가는 행(셰브론이 그 어포던스다)만 버튼으로 알린다. 선택 모드는 바깥 Button이 버튼이고
        //   .isSelected를 싣는다(DiveLogListView.logRow).
        .accessibilityAddTraits(showsChevron ? .isButton : [])
        .accessibilityHint(showsChevron ? Text("a11y.dive_row_hint".localized) : Text(""))
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        return "\(minutes)\("unit.min".localized)"
    }
}

/// v2.1 (2026-09-22, 전체 점검): 로그 행의 VoiceOver 라벨.
///
/// `a11y.dive_row`의 첫 자리는 **날짜** 자리다 — 번역이 그렇게 쓰여 있다(de 'Tauchgang am %@', es 'Inmersión el %@',
/// tr '%@ tarihli dalış'). 종전 코드는 장소가 있으면 그 자리에 장소를 넣어 화면의 날짜·시각이 발화에서 통째로 빠졌고
/// (같은 장소의 2~3회 다이빙이 똑같이 들렸다), 장소가 없으면 날만 읽어 같은 날의 다이빙을 구분하지 못했다.
/// 그래서 날짜 자리에는 늘 날짜+시각을 넣고, 장소는 앞에 따로 붙인다. 점수 문구는 이동처가 맞는 a11y.dive_row_score다
/// (a11y.dive_score의 '탭하면 상세 리포트'는 리포트 화면용 — 이 행은 로그 상세를 연다).
enum DiveLogRowAccessibility {
    static func label(location: String?, date: Date, timeZone: TimeZone = .current, depthText: String, durationText: String,
                      score: Int?, locale: Locale = .current) -> String {
        // 2.2 (lane timezone): 화면과 같은 다이브 현지 시각을 읽는다.
        let when = DiveLocalTime.dateTime(date, date: .long, time: .shortened, in: timeZone, locale: locale)
        var text = String(format: "a11y.dive_row".localized, when, depthText, durationText)
        if let location, !location.isEmpty {
            text = location + ", " + text
        }
        if let score {
            text += ", " + String(format: "a11y.dive_row_score".localized, score) + ", " + DiveScoreLabel.label(for: score)
        }
        return text
    }
}

/// v2.0.2 (디자인 검토): 로그 행의 날짜·시각 압축 표기.
///
/// 리스트 행은 한 줄이라 '9월 5일 오전 12:53'(로케일 기본 12시간제)이 매 행 잘렸다. 시각을 24시간으로
/// 강제해 '9월 5일 00:53'으로 줄인다 — 다이빙 기록의 시각 표기로는 관례적이고, 같은 날 여러 다이빙을
/// 구분한다는 원래 목적(v1.1.5)은 그대로다. `hour(.twoDigits(amPM: .omitted))`만으로는 부족하다:
/// 12시간제 로케일(ko·en)은 표식만 떨어지고 '12:53'(00:53인지 12:53인지 모름)이 남는다. 그래서
/// 로케일의 hourCycle을 0~23으로 바꿔 넣는다. 날짜 부분은 로케일 그대로다('9월 5일' / 'Sep 5').
///
/// 2.2 (lane timezone, 오너 결정 §8): 네 표기 모두 **다이브 현지 시간대**(`log.displayTimeZone`)로 적는다. 서식 규칙은
/// 공유 도우미 `DiveLocalTime` 하나에 있다 — 이 타입은 행이 쓰는 이름만 남긴 얇은 입구다. 기본값 `.current`는 구 테스트의
/// 로케일 표 검사용이다. 화면 호출부는 반드시 `timeZone:`을 넘긴다(DiveLocalTimeDisplayTests가 호출부를 검사한다).
enum DiveLogRowFormat {
    nonisolated static func compactDateTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        // v2.1 (2026-09-22, 전체 점검 — pt-BR 캡처 '4 de set., 10:5'): hourCycle을 덮어쓴 스타일에서 `.minute()`의 기본
        //   자릿수는 9개 로케일(zh-Hans·de·fr·it·nl·pl·pt-BR·ru·tr)에서 한 자리였다 — 분이 10 미만인 모든 다이브가 '10:5'로 찍혔다.
        //   그 규칙(.minute(.twoDigits))은 DiveLocalTime.compactDateTime이 지킨다.
        DiveLocalTime.compactDateTime(date, in: timeZone, locale: locale)
    }

    /// 장소 없는 행의 제목 — 로케일 그대로의 연·월·일·시각(`.dateTime.year().month().day().hour().minute()`와 같다).
    nonisolated static func titleDateTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        DiveLocalTime.yearMonthDayTime(date, in: timeZone, locale: locale)
    }

    /// v2.1 (2026-09-22, 전체 점검): 위 제목이 375pt 행에 한 줄로 안 들어갈 때의 두 줄 — 첫 줄 날짜.
    nonisolated static func titleDate(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        DiveLocalTime.yearMonthDay(date, in: timeZone, locale: locale)
    }

    /// 두 줄 제목의 둘째 줄 — 로케일 그대로의 시각.
    nonisolated static func titleTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        DiveLocalTime.time(date, in: timeZone, locale: locale)
    }
}

/// v2.0.2 (디자인 검토): 상세 헤더의 세션 시간 표기 — 분 단위(1분 미만만 초).
enum DiveLogDurationFormat {
    nonisolated static func session(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 60 {
            return "\(total)\("unit.second".localized)"
        }
        return "\(total / 60)\("unit.minute".localized)"
    }
}

/// v2.1 (2026-09-22, 전체 점검): 로그북 당겨서 새로고침이 iCloud 동기화를 여는 조건.
///   백업을 끈 사용자나 iCloud 미가용 기기에서 `prepareCloudSync`를 부르면 재시도 대기(2 s + 5 s) 동안 스피너만 돌고,
///   로그가 비어 있으면 그동안 'iCloud와 동기화 중' 전면 오버레이까지 뜬다 — 이때는 부르지 않는다.
enum DiveLogRefreshPolicy {
    nonisolated static func runsCloudSync(backupEnabled: Bool, iCloudAvailable: Bool) -> Bool {
        backupEnabled && iCloudAvailable
    }
}

/// v2.1 (2026-09-22, 전체 점검): 로그북 검색 매칭.
///   종전 `lowercased().contains`는 로케일을 모르고 발음 구별 기호를 구분했다 — 'izmir'가 'İzmir'를('İ'.lowercased()는
///   i + U+0307), 'kas'가 'Kaş'를, 'sao paulo'가 'São Paulo'를 찾지 못했다. 장소 이름은 앱 언어의 역지오코딩이라
///   기호가 붙어 온다(tr·pt-BR·fr·pl…). `localizedStandardContains`는 대소문자·기호를 무시하고 로케일을 따른다(Finder 검색과 같다).
enum DiveLogSearch {
    nonisolated static func matches(location: String?, modeName: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if let location, location.localizedStandardContains(q) { return true }
        return modeName.localizedStandardContains(q)
    }
}

/// v2.1 (2026-09-22, 전체 점검): 로그북 상단 요약의 스쿠버 최대·평균 수심. 스쿠버 로그가 하나도 없으면 nil —
///   프리다이빙만 기록한 계정에서 '스쿠버 최대 수심 0.0 m'가 측정값처럼 찍혔다. 깊이 통계는 스쿠버 로그만 본다
///   (프리다이브 STA/DYN은 수심 0이라 평균·최대를 왜곡한다).
enum DiveLogSummaryDepth {
    nonisolated static func scubaLogs(_ logs: [DiveLog]) -> [DiveLog] {
        logs.filter { ($0.diveMode ?? .scuba) != .freedive }
    }

    nonisolated static func maxDepth(_ logs: [DiveLog]) -> Double? {
        maxDepth(samples: logs.map(\.logbookStatSample))
    }

    nonisolated static func averageDepth(_ logs: [DiveLog]) -> Double? {
        averageDepth(samples: logs.map(\.logbookStatSample))
    }

    /// v2.2 (io, 오너 결정 §7): 이 앱의 로그 + 가져온 다이브(스쿠버 증거가 있는 것). 이 앱의 로그는 종전 규칙 그대로
    ///   (평균 수심 0인 구 로그도 분모에 든다), 가져온 다이브는 평균 수심을 모르면(nil) 평균에서 빠진다 — 0으로 세지 않는다.
    nonisolated static func maxDepth(samples: [LogbookStatSample]) -> Double? {
        samples.filter(\.countsAsScuba).map(\.maxDepth).max()
    }

    nonisolated static func averageDepth(samples: [LogbookStatSample]) -> Double? {
        let depths = samples.filter(\.countsAsScuba).compactMap(\.avgDepth)
        guard !depths.isEmpty else { return nil }
        return depths.reduce(0.0, +) / Double(depths.count)
    }

    /// 값이 없으면 '—'(단위도 붙이지 않는다), 있으면 사용자 단위로 변환한 숫자.
    static func valueText(_ meters: Double?, unit: DepthUnit) -> String {
        guard let meters else { return "—" }
        return UnitConversion.formatDepth(meters, unit: unit, withSymbol: false)
    }
}

#Preview {
    DiveLogListView(viewModel: iPhoneDiveViewModel())
}
