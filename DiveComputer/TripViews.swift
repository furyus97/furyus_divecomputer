//
//  TripViews.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane F) → 2.2 wave1 (오너 결정 2026-09-27 §2·§11): 로그북 '여행' 모드.
//   · 여행은 **사용자가 승인한 것만** 보인다(TripStore — 이 기기 전용 UserDefaults `trips.v1`).
//   · 약 2일 · 약 100 km 규칙(TripGrouping)은 제안이다 — "이 다이브들을 하나의 여행으로 묶을까요?" 카드로 묻고,
//     묶기를 누를 때만 저장한다. 닫은 제안은 다시 띄우지 않는다(TripSuggestions).
//   · 여행 상세: 이름 바꾸기, 다이브 추가·빼기, 여기서 나누기, 앞·뒤 여행과 합치기, 여행 해제(다이브 기록은 그대로).
//   · 새 여행을 직접 만들 수 있다(다이브 고르기).
//  로그북의 기본 모드는 '모든 다이브' 그대로다.
//

#if os(iOS)

import SwiftUI

/// 로그북 보기 모드. 기본은 오늘과 같은 '모든 다이브'.
enum LogbookMode: String, CaseIterable, Identifiable {
    case allDives
    case trips
    var id: String { rawValue }
    var titleKey: String { self == .allDives ? "log.mode_all" : "log.mode_trips" }
}

/// 로그북 상단의 모드 선택 — 세그먼트.
struct LogbookModePicker: View {
    @Binding var mode: LogbookMode

    var body: some View {
        Picker("log.mode_picker".localized, selection: $mode) {
            ForEach(LogbookMode.allCases) { m in
                Text(m.titleKey.localized).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(Text("log.mode_picker".localized))
    }
}

// MARK: - Store binding

extension TripStore {
    /// 화면의 쓰기 — @AppStorage 바인딩으로 쓴다. 같은 키를 보는 목록·상세가 곧바로 다시 그린다.
    /// 빈 라이브러리는 키를 지운다(빈 값이 남으면 '빈 저장소' 판정이 자료로 센다). 읽지 못한 저장본은 덮어쓰기 전에 백업한다.
    static func commit(_ library: TripLibrary, to data: Binding<Data>, defaults: UserDefaults = .standard) {
        backUpUndecodableData(defaults: defaults)
        if library.isEmpty {
            data.wrappedValue = Data()
            defaults.removeObject(forKey: key)
        } else {
            data.wrappedValue = encode(library)
        }
    }
}

// MARK: - Presentation (pure)

enum TripPresentation {
    /// 행·상세 제목 — 사용자 이름 > 가장 많이 나온 장소 > '여행 · 2026년 9월'.
    static func title(for trip: DiveTrip, customName: String?) -> String {
        if let customName, !customName.isEmpty { return customName }
        if let auto = trip.autoTitle { return auto }
        return String(format: "trip.untitled_format".localized,
                      DiveLocalTime.monthYear(trip.startDate, in: startZone(trip)))
    }

    /// 승인한 여행들의 제목(여행 id → 제목). 다이브 고르기 화면의 '… 여행에 있음' 표시와 제안 문구가 쓴다.
    static func titles(_ summaries: [DiveTrip], library: TripLibrary) -> [UUID: String] {
        var out: [UUID: String] = [:]
        for summary in summaries {
            out[summary.id] = title(for: summary, customName: library.trip(withID: summary.id)?.name)
        }
        return out
    }

    /// 제안 카드의 질문 키 — 새 여행이면 "하나의 여행으로 묶을까요?", 이어진 다이브면 "‘여행’에 추가할까요?".
    /// 다이브 **하나**짜리 제안은 단수 문구를 쓴다(리뷰 2026-09-27): 여행에 이어진 다이브 하나(가장 흔한 경우)에
    /// "이 다이빙들을"이라고 묻지 않고, 2.2 초판에서 이름 붙인 다이브 하나짜리 여행은 '여행으로 저장'을 묻는다.
    /// 숫자를 찍지 않으므로 복수형은 하나/그 밖 둘로 충분하다(ru·pl의 2–4/5+ 구분은 수사 뒤 명사에만 생긴다).
    static func questionKey(for suggestion: TripSuggestion) -> String {
        let single = suggestion.diveIDs.count == 1
        switch suggestion.kind {
        case .newTrip: return single ? "trip.suggestion.question_one" : "trip.suggestion.question"
        case .extend: return single ? "trip.suggestion.extend_one_format" : "trip.suggestion.extend_format"
        }
    }

    static func question(for suggestion: TripSuggestion, tripTitles: [UUID: String]) -> String {
        switch suggestion.kind {
        case .newTrip:
            return questionKey(for: suggestion).localized
        case .extend(let tripID):
            return String(format: questionKey(for: suggestion).localized, tripTitles[tripID] ?? "log.mode_trips".localized)
        }
    }

    /// 승인 버튼 키 — 제안 행과 미리보기 화면이 같이 쓴다. 다이브 하나를 '묶기'라고 하지 않는다(저장).
    static func acceptKey(for suggestion: TripSuggestion) -> String {
        switch suggestion.kind {
        case .extend: return "trip.suggestion.accept_extend"
        case .newTrip: return suggestion.diveIDs.count == 1 ? "button.save" : "trip.suggestion.accept"
        }
    }

    /// 날짜 범위 — 로케일의 구간 표기('9월 3일~7일, 2026' 등). 같은 날이면 날짜 하나.
    /// 끝은 마지막 다이브의 **시작** 날짜다 — 종료 시각(endDate)을 쓰면 자정을 넘긴 야간 다이브 하나가 이틀짜리 범위로
    /// 찍혔다(로그북 행의 날짜도 시작 시각이다). endDate는 묶음 간격 계산에만 쓴다.
    /// 2.2 (lane timezone): 각 끝은 그 다이브의 현지 날짜다. 두 끝의 시간대가 같으면(보통) 로케일 구간 표기, 다르면
    ///   (여행 중 시간대를 건넜다) 두 날짜를 각자의 현지로 적어 잇는다 — 한 시계로 적으면 한쪽 날짜가 하루 밀릴 수 있다.
    static func dateRange(_ trip: DiveTrip, locale: Locale = .current) -> String {
        let startZone = startZone(trip)
        let lastLog = trip.logs.last.flatMap { $0.date >= trip.startDate ? $0 : nil }
        let lastStart = lastLog?.date ?? trip.startDate
        let lastZone = lastLog?.displayTimeZone ?? startZone
        let single = { (d: Date, z: TimeZone) in DiveLocalTime.dateTime(d, date: .abbreviated, time: .omitted, in: z, locale: locale) }
        if DiveLocalTime.isSameLocalDay(trip.startDate, in: startZone, lastStart, in: lastZone) {
            return single(trip.startDate, startZone)
        }
        guard startZone.secondsFromGMT(for: trip.startDate) == lastZone.secondsFromGMT(for: lastStart) else {
            return single(trip.startDate, startZone) + " – " + single(lastStart, lastZone)
        }
        var style = Date.IntervalFormatStyle(date: .abbreviated, time: .omitted)
        style.locale = locale
        style.timeZone = startZone
        return (trip.startDate..<lastStart).formatted(style)
    }

    /// 여행 첫 다이브의 현지 시간대(여행의 연·월 제목·연도 섹션 기준).
    static func startZone(_ trip: DiveTrip) -> TimeZone {
        trip.logs.first(where: { $0.date == trip.startDate })?.displayTimeZone
            ?? trip.logs.first?.displayTimeZone ?? .current
    }

    static func diveCount(_ count: Int) -> String {
        String(format: "trip.dive_count_format".localized, locale: .current, count)
    }

    static func maxDepth(_ trip: DiveTrip, unit: DepthUnit) -> String? {
        trip.maxDepthM.map { UnitConversion.formatDepth($0, unit: unit) }
    }

    /// 한 줄 요약 — '다이빙 4회 · 3시간 · 28 m'.
    static func metrics(_ trip: DiveTrip, unit: DepthUnit) -> [String] {
        var parts = [diveCount(trip.diveCount), DiverCardText.bottomTime(trip.totalBottomTime)]
        if let depth = maxDepth(trip, unit: unit) { parts.append(depth) }
        return parts
    }

    /// 연도별 섹션(최신 연도 먼저). 여행의 연도는 시작일 기준.
    static func yearSections(_ trips: [DiveTrip]) -> [TripYearSection] {
        let cal = Calendar.current
        var order: [Int] = []
        var buckets: [Int: [DiveTrip]] = [:]
        for trip in trips {
            let y = DiveLocalTime.localDay(trip.startDate, in: startZone(trip)).year ?? cal.component(.year, from: trip.startDate)
            if buckets[y] == nil { order.append(y); buckets[y] = [] }
            buckets[y]?.append(trip)
        }
        return order.map { TripYearSection(year: $0, trips: buckets[$0] ?? []) }
    }
}

struct TripYearSection: Identifiable {
    let year: Int
    let trips: [DiveTrip]
    var id: Int { year }
}

// MARK: - List content (inside the logbook List)

/// 로그북 List 안에 들어가는 여행 섹션들 — 새 여행 버튼, 제안, 승인한 여행(연도별). 계산은 이 모드에서만 한다
/// (기본 모드의 스크롤 비용 0).
struct TripListSections: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    let searchText: String
    /// 같은 List의 다른 섹션(로그북 끝에 붙는 섹션)이 이 검색어로 결과를 보여 주는지.
    /// 2.2 통합: 그 섹션은 두 보기 모두의 끝에 붙는데, '모든 다이브' 분기만 이 값을 보고 '결과 없음'을 숨겼다 —
    ///   여행 보기에서는 돋보기 '결과 없음' 바로 아래에 결과가 뜨는 모순이 남았다. 기본값 false = 레인 F 동작 그대로.
    var otherSectionHasResults = false
    @AppStorage(TripStore.key) private var libraryData: Data = Data()
    /// 2.2 초판의 여행 이름(읽기 전용 — 제안의 이름 힌트로만 쓴다. 다시 쓰지 않고, 저절로 여행으로 옮기지도 않는다).
    @AppStorage(TripNameStore.key) private var legacyNamesData: Data = Data()
    @State private var showNewTrip = false

    /// 로그북이 이 여행 섹션에 붙여 쓰는 수식어 — 호출부(`TripListSections(viewModel:searchText:)`)는 그대로 둔다.
    func noResultsHidden(when otherSectionHasResults: Bool) -> Self {
        var copy = self
        copy.otherSectionHasResults = otherSectionHasResults
        return copy
    }

    /// '결과 없음'을 그릴지 — 맞는 여행(제안 포함)이 없고, 같은 목록의 다른 섹션도 결과를 보여 주지 않을 때만(순수, 표로 검사).
    static func showsNoResults(visibleTripCount: Int, otherSectionHasResults: Bool) -> Bool {
        visibleTripCount == 0 && !otherSectionHasResults
    }

    /// 검색어가 없고 여행도 제안도 없을 때 — 빈 상태(무엇을 하는 화면인지와 새 여행 버튼). 검색 중이면 '결과 없음'이 맡는다.
    static func showsEmptyState(query: String, tripCount: Int, suggestionCount: Int) -> Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty && tripCount == 0 && suggestionCount == 0
    }

    var body: some View {
        let logs = viewModel.logs
        let library = TripStore.decode(libraryData)
        let summaries = TripResolver.summaries(library: library, logs: logs)
        let titles = TripPresentation.titles(summaries, library: library)
        let suggestions = TripSuggestions.compute(logs: logs, library: library,
                                                  legacyNames: TripNameStore.decode(legacyNamesData))
            .compactMap { s in TripResolver.summary(for: s, logs: logs).map { TripSuggestionItem(suggestion: s, summary: $0) } }
        let visibleTrips = summaries.filter {
            TripGrouping.matches($0, title: titles[$0.id] ?? "", query: searchText)
        }
        let visibleSuggestions = suggestions.filter {
            TripGrouping.matches($0.summary, title: $0.title, query: searchText)
        }
        let visible = visibleTrips + visibleSuggestions.map(\.summary)

        Section {
            Button {
                showNewTrip = true
            } label: {
                Label("trip.new".localized, systemImage: "plus.circle")
                    .font(DiveTypography.Phone.body.weight(.semibold))
                    .foregroundColor(DiveColors.accentProminent)
            }
            .buttonStyle(.borderless)
            .listRowBackground(Color.clear)
            .sheet(isPresented: $showNewTrip) {
                TripDivePickerSheet(purpose: .newTrip, logs: logs, library: library, tripTitles: titles,
                                    depthUnit: viewModel.settings.depthUnit,
                                    report: { viewModel.report(for: $0) }) { name, ids in
                    var updated = TripStore.decode(libraryData)
                    updated.createTrip(name: name, diveIDs: ids, origin: .manual, now: Date())
                    TripStore.commit(updated, to: $libraryData)
                }
            }
        }

        if Self.showsEmptyState(query: searchText, tripCount: summaries.count, suggestionCount: suggestions.count) {
            Section {
                EmptyStateView(icon: "map",
                               title: "trip.empty_title".localized,
                               message: "trip.empty_message".localized)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        } else if Self.showsNoResults(visibleTripCount: visible.count, otherSectionHasResults: otherSectionHasResults) {
            Section {
                EmptyStateView(icon: "magnifyingglass",
                               title: "log.search_no_results".localized,
                               message: "log.search_no_results_desc".localized)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        } else {
            if !visibleSuggestions.isEmpty {
                Section {
                    ForEach(visibleSuggestions) { item in
                        TripSuggestionRow(item: item,
                                          question: TripPresentation.question(for: item.suggestion, tripTitles: titles),
                                          depthUnit: viewModel.settings.depthUnit,
                                          onAccept: { accept(item.suggestion) },
                                          onDismiss: { dismiss(item.suggestion) })
                            .background(
                                NavigationLink {
                                    TripSuggestionPreview(viewModel: viewModel, suggestion: item.suggestion)
                                } label: { EmptyView() }
                                .opacity(0)
                            )
                            .listRowSeparator(.visible)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: DiveSpacing.xs, leading: DiveSpacing.lg,
                                                      bottom: DiveSpacing.xs, trailing: DiveSpacing.lg))
                    }
                } header: {
                    Text("trip.suggestions_section".localized)
                        .font(DiveTypography.Phone.sectionHeader)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .textCase(nil)
                } footer: {
                    Text("trip.suggestion.note".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            ForEach(TripPresentation.yearSections(visibleTrips)) { section in
                Section {
                    ForEach(section.trips) { trip in
                        TripRow(trip: trip,
                                title: titles[trip.id] ?? TripPresentation.title(for: trip, customName: nil),
                                depthUnit: viewModel.settings.depthUnit)
                            .background(
                                NavigationLink {
                                    TripDetailView(viewModel: viewModel, tripID: trip.id)
                                } label: { EmptyView() }
                                .opacity(0)
                            )
                            .listRowSeparator(.visible)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: DiveSpacing.xs, leading: DiveSpacing.lg,
                                                      bottom: DiveSpacing.xs, trailing: DiveSpacing.lg))
                    }
                } header: {
                    HStack(spacing: DiveSpacing.sm) {
                        Text(String(section.year))
                            .font(DiveTypography.Phone.sectionHeader)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                        Text(String(format: "trip.count_format".localized, locale: .current, section.trips.count))
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .monospacedDigit()
                        Spacer()
                    }
                    .textCase(nil)
                    .padding(.top, DiveSpacing.xs)
                }
            }
        }
    }

    private func accept(_ suggestion: TripSuggestion) {
        var updated = TripStore.decode(libraryData)
        guard updated.accept(suggestion, now: Date()) != nil else { return }
        withAnimation { TripStore.commit(updated, to: $libraryData) }
    }

    private func dismiss(_ suggestion: TripSuggestion) {
        var updated = TripStore.decode(libraryData)
        updated.dismiss(suggestion, now: Date())
        withAnimation { TripStore.commit(updated, to: $libraryData) }
    }
}

/// 제안 한 줄의 데이터 — 제안 + 화면 요약.
struct TripSuggestionItem: Identifiable {
    let suggestion: TripSuggestion
    let summary: DiveTrip
    var id: String { suggestion.id }
    /// 옛 이름 힌트 > 자동 이름.
    var title: String { TripPresentation.title(for: summary, customName: suggestion.hintName) }
}

// MARK: - Rows

/// 여행 배지 — 로그북 행과 같은 크기. 제안은 테두리만(아직 여행이 아니다).
private struct TripBadge: View {
    let suggested: Bool
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = DiveSpacing.xxxl + DiveSpacing.sm

    var body: some View {
        ZStack {
            if suggested {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .strokeBorder(DiveColors.iphoneCardBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(DiveColors.statCyan.opacity(0.14))
            }
            Image(systemName: suggested ? "map" : "map.fill")
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(suggested ? DiveColors.iphoneLabelSecondary : DiveColors.statCyan)
        }
        .frame(width: badgeSize, height: badgeSize)
        .accessibilityHidden(true)
    }
}

/// 제목 · 날짜 범위 · 요약 — 여행 행과 제안 행이 같이 쓴다.
private struct TripInfoColumn: View {
    let trip: DiveTrip
    let title: String
    let depthUnit: DepthUnit
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let metrics = TripPresentation.metrics(trip, unit: depthUnit)
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            Text(title)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
            Text(TripPresentation.dateRange(trip))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
            // 한 줄에 다 들어가면 한 줄, 아니면 항목마다 줄을 나눈다 — 잘리지 않는다(로그 행의 ViewThatFits와 같은 선택).
            ViewThatFits(in: .horizontal) {
                Text(metrics.joined(separator: " · "))
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    ForEach(metrics, id: \.self) { Text($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 여행 행 — 로그북 행(DiveLogCard)과 같은 문법: 배지 · 정보 열(최대 폭) · 셰브론.
/// 접근성 글자 크기에서는 배지·셰브론을 한 줄에 두고 정보 열을 그 아래 전체 폭으로 둔다(로그 행과 같은 재배치).
struct TripRow: View {
    let trip: DiveTrip
    let title: String
    let depthUnit: DepthUnit

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    HStack(spacing: DiveSpacing.md) {
                        TripBadge(suggested: false)
                        Spacer(minLength: 0)
                        chevron
                    }
                    TripInfoColumn(trip: trip, title: title, depthUnit: depthUnit)
                }
            } else {
                HStack(spacing: DiveSpacing.md) {
                    TripBadge(suggested: false)
                    TripInfoColumn(trip: trip, title: title, depthUnit: depthUnit)
                    chevron
                }
            }
        }
        .padding(.vertical, DiveSpacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("trip.a11y_hint".localized))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var accessibilityText: String {
        ([title, TripPresentation.dateRange(trip)] + TripPresentation.metrics(trip, unit: depthUnit)).joined(separator: ", ")
    }
}

/// 제안 행 — 여행 행과 같은 정보 열 + 질문 + 묶기/닫기. 행을 누르면 제안된 다이브를 본다.
struct TripSuggestionRow: View {
    let item: TripSuggestionItem
    let question: String
    let depthUnit: DepthUnit
    let onAccept: () -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var acceptKey: String { TripPresentation.acceptKey(for: item.suggestion) }

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                        TripBadge(suggested: true)
                        TripInfoColumn(trip: item.summary, title: item.title, depthUnit: depthUnit)
                    }
                } else {
                    HStack(spacing: DiveSpacing.md) {
                        TripBadge(suggested: true)
                        TripInfoColumn(trip: item.summary, title: item.title, depthUnit: depthUnit)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(([item.title, TripPresentation.dateRange(item.summary)]
                                      + TripPresentation.metrics(item.summary, unit: depthUnit)).joined(separator: ", ")))
            .accessibilityHint(Text("trip.suggestion.a11y_hint".localized))
            .accessibilityAddTraits(.isButton)

            Text(question)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)

            // 두 버튼은 각자 눌린다(테두리 스타일 — List 행 전체가 한 버튼이 되지 않게).
            // 한 줄에 들어가면 가로, 아니면(긴 로케일 × 큰 글자, 접근성 크기) 전체 폭 세로 — 버튼 글자가 잘리지 않는다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DiveSpacing.sm) {
                    acceptButton(fill: false)
                    dismissButton(fill: false)
                }
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    acceptButton(fill: true)
                    dismissButton(fill: true)
                }
            }
        }
        .padding(.vertical, DiveSpacing.sm)
        .contentShape(Rectangle())
    }

    /// `fill`: 세로 배치 — 전체 폭, 글자는 줄바꿈(잘리지 않는다). 가로 배치에서는 자연 폭 한 줄(ViewThatFits가 맞을 때만 고른다).
    private func acceptButton(fill: Bool) -> some View {
        Button(action: onAccept) {
            Text(acceptKey.localized)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .fixedSize(horizontal: !fill, vertical: fill)
                .frame(maxWidth: fill ? .infinity : nil)
        }
        .buttonStyle(.borderedProminent)
        .tint(DiveColors.accentProminent)
    }

    private func dismissButton(fill: Bool) -> some View {
        Button(action: onDismiss) {
            Text("trip.suggestion.dismiss".localized)
                .font(DiveTypography.Phone.body)
                .fixedSize(horizontal: !fill, vertical: fill)
                .frame(maxWidth: fill ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .tint(DiveColors.iphoneLabelSecondary)
    }
}

// MARK: - Suggestion preview

/// 제안된 다이브를 보여 주고 묶기/닫기를 받는다. 로그가 바뀌어 제안이 사라지면(승인·닫기·삭제) 빈 상태로.
struct TripSuggestionPreview: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    let suggestion: TripSuggestion

    @AppStorage(TripStore.key) private var libraryData: Data = Data()
    @Environment(\.dismiss) private var dismissView

    var body: some View {
        let library = TripStore.decode(libraryData)
        // 열어 둔 사이 로그가 바뀌면(다이브 동기화) 같은 제안(같은 첫 다이브)의 **최신 모양**을 쓴다 — 승인이 그사이 이어진
        // 다이브를 빠뜨리지 않게. 승인·닫기·삭제로 제안이 사라졌으면 빈 상태.
        let current = TripSuggestions.compute(logs: viewModel.logs, library: library,
                                              legacyNames: TripNameStore.load())
            .first { $0.id == suggestion.id }
        let summary = current.flatMap { TripResolver.summary(for: $0, logs: viewModel.logs) }
        Group {
            if let current, let summary {
                List {
                    Section {
                        ForEach(summary.logsNewestFirst) { log in
                            DiveLogCard(log: log, report: viewModel.report(for: log), depthUnit: viewModel.settings.depthUnit)
                                .background(
                                    NavigationLink {
                                        DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
                                    } label: { EmptyView() }
                                    .opacity(0)
                                )
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: DiveSpacing.xs, leading: DiveSpacing.lg,
                                                          bottom: DiveSpacing.xs, trailing: DiveSpacing.lg))
                        }
                    } header: {
                        Text(TripPresentation.dateRange(summary))
                            .font(DiveTypography.Phone.sectionHeader)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .textCase(nil)
                    } footer: {
                        Text("trip.suggestion.note".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }
                .listStyle(.plain)
                .safeAreaInset(edge: .bottom) {
                    // 한 줄에 들어가면 가로, 아니면 세로 — 버튼 글자가 잘리지 않는다(제안 행과 같은 규칙).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: DiveSpacing.md) {
                            dismissButton(current)
                            acceptButton(current)
                        }
                        VStack(spacing: DiveSpacing.sm) {
                            acceptButton(current)
                            dismissButton(current)
                        }
                    }
                    .font(DiveTypography.Phone.body)
                    .padding(DiveSpacing.lg)
                    .background(.bar)
                }
            } else {
                EmptyStateView(icon: "map", title: "trip.gone".localized)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("trip.suggestion.preview_title".localized))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dismissButton(_ current: TripSuggestion) -> some View {
        Button {
            var updated = TripStore.decode(libraryData)
            updated.dismiss(current, now: Date())
            TripStore.commit(updated, to: $libraryData)
            dismissView()
        } label: {
            Text("trip.suggestion.dismiss".localized)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(DiveColors.iphoneLabelSecondary)
    }

    private func acceptButton(_ current: TripSuggestion) -> some View {
        Button {
            var updated = TripStore.decode(libraryData)
            guard updated.accept(current, now: Date()) != nil else { return }
            TripStore.commit(updated, to: $libraryData)
            dismissView()
        } label: {
            Text(TripPresentation.acceptKey(for: current).localized)
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(DiveColors.accentProminent)
    }
}

// MARK: - Detail

struct TripDetailView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    /// 승인한 여행의 id — 로그가 바뀌어도 같은 여행이다(저장된 소속 다이브).
    let tripID: UUID

    @AppStorage(TripStore.key) private var libraryData: Data = Data()
    @State private var showRename = false
    @State private var draftName = ""
    @State private var showAddDives = false
    @State private var confirmUngroup = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismissView

    var body: some View {
        let library = TripStore.decode(libraryData)
        let summaries = TripResolver.summaries(library: library, logs: viewModel.logs)
        Group {
            if let trip = library.trip(withID: tripID), let summary = summaries.first(where: { $0.id == tripID }) {
                content(trip: trip, summary: summary, library: library, summaries: summaries)
            } else {
                EmptyStateView(icon: "map", title: "trip.gone".localized)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DiveColors.iphoneBg.ignoresSafeArea())
            }
        }
    }

    private func update(_ change: (inout TripLibrary) -> Void) {
        var updated = TripStore.decode(libraryData)
        change(&updated)
        withAnimation { TripStore.commit(updated, to: $libraryData) }
    }

    private func content(trip: Trip, summary: DiveTrip, library: TripLibrary, summaries: [DiveTrip]) -> some View {
        let title = TripPresentation.title(for: summary, customName: trip.name)
        let neighbors = TripResolver.neighbors(of: tripID, in: summaries)
        let isLastVisibleDive = summary.diveCount <= 1
        return List {
            Section {
                header(trip: summary, title: title)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: DiveSpacing.sm, leading: 0, bottom: DiveSpacing.sm, trailing: 0))
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(summary.logsNewestFirst) { log in
                    DiveLogCard(log: log, report: viewModel.report(for: log), depthUnit: viewModel.settings.depthUnit)
                        .background(
                            NavigationLink {
                                DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
                            } label: { EmptyView() }
                            .opacity(0)
                        )
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: DiveSpacing.xs, leading: DiveSpacing.lg,
                                                  bottom: DiveSpacing.xs, trailing: DiveSpacing.lg))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                removeDive(log.id, isLast: isLastVisibleDive)
                            } label: {
                                Label("trip.remove_dive".localized, systemImage: "minus.circle")
                            }
                            .tint(DiveColors.iphoneLabelSecondary)
                        }
                        .contextMenu {
                            Button {
                                removeDive(log.id, isLast: isLastVisibleDive)
                            } label: {
                                Label("trip.remove_dive".localized, systemImage: "minus.circle")
                            }
                            // 첫(가장 이른) 다이브에서는 나눌 수 없다 — 앞쪽이 비어 버린다(TripLibrary.split).
                            if log.id != summary.logs.first?.id {
                                Button {
                                    update { $0.split(tripID, at: log.id, diveDates: TripResolver.diveDates(viewModel.logs), now: Date()) }
                                } label: {
                                    Label("trip.split_here".localized, systemImage: "scissors")
                                }
                            }
                        }
                }
            } header: {
                Text("trip.dives_section".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text(title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        draftName = trip.name
                        showRename = true
                    } label: {
                        Label("trip.rename".localized, systemImage: "pencil")
                    }
                    Button {
                        showAddDives = true
                    } label: {
                        Label("trip.add_dives".localized, systemImage: "plus")
                    }
                    if let previous = neighbors.previous {
                        Button {
                            update { $0.merge(previous, into: tripID) }
                        } label: {
                            Label("trip.merge_previous".localized, systemImage: "arrow.up.to.line")
                        }
                    }
                    if let next = neighbors.next {
                        Button {
                            update { $0.merge(next, into: tripID) }
                        } label: {
                            Label("trip.merge_next".localized, systemImage: "arrow.down.to.line")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        confirmUngroup = true
                    } label: {
                        Label("trip.ungroup".localized, systemImage: "rectangle.stack.badge.minus")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(DiveColors.accentProminent)
                }
                .accessibilityLabel(Text("trip.more_actions".localized))
            }
        }
        .alert("trip.rename".localized, isPresented: $showRename) {
            TextField(summary.autoTitle ?? "trip.rename_placeholder".localized, text: $draftName)
            Button("button.save".localized) { update { $0.rename(tripID, to: draftName) } }
            if !trip.name.isEmpty {
                Button("trip.rename_reset".localized, role: .destructive) { update { $0.rename(tripID, to: nil) } }
            }
            Button("common.cancel".localized, role: .cancel) {}
        } message: {
            Text("trip.rename_message".localized)
        }
        .confirmationDialog("trip.ungroup_confirm_title".localized, isPresented: $confirmUngroup, titleVisibility: .visible) {
            Button("trip.ungroup".localized, role: .destructive) {
                update { $0.deleteTrip(tripID, now: Date()) }
                dismissView()
            }
            Button("common.cancel".localized, role: .cancel) {}
        } message: {
            Text("trip.ungroup_confirm_message".localized)
        }
        .sheet(isPresented: $showAddDives) {
            TripDivePickerSheet(purpose: .addTo(tripID: tripID), logs: viewModel.logs, library: library,
                                tripTitles: TripPresentation.titles(summaries, library: library),
                                depthUnit: viewModel.settings.depthUnit,
                                report: { viewModel.report(for: $0) }) { _, ids in
                update { $0.addDives(ids, to: tripID) }
            }
        }
    }

    /// 다이브 빼기. 보이는 마지막 다이브면 여행 해제와 같으므로 해제 확인을 거친다.
    private func removeDive(_ diveID: UUID, isLast: Bool) {
        if isLast {
            confirmUngroup = true
        } else {
            update { $0.removeDives([diveID], from: tripID, now: Date()) }
        }
    }

    private func header(trip: DiveTrip, title: String) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(title)
                    .font(DiveTypography.Phone.screenTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(TripPresentation.dateRange(trip))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }
            let unit = viewModel.settings.depthUnit
            let cells: [(String, String)] = [
                ("trip.stat.dives".localized, "\(trip.diveCount)"),
                ("trip.stat.bottom_time".localized, DiverCardText.bottomTime(trip.totalBottomTime)),
                ("log.max_depth".localized, TripPresentation.maxDepth(trip, unit: unit) ?? "—"),
            ]
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        HStack(alignment: .firstTextBaseline) {
                            Text(cell.0)
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: DiveSpacing.sm)
                            Text(cell.1)
                                .font(DiveTypography.Phone.secondaryValue)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                                .fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                        if index > 0 {
                            Rectangle()
                                .fill(DiveColors.iphoneDivider)
                                .frame(width: 1)
                                .frame(maxHeight: .infinity)
                        }
                        VStack(spacing: DiveSpacing.xs) {
                            Text(cell.0)
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(cell.1)
                                .font(DiveTypography.Phone.secondaryValue)
                                .foregroundColor(index == 2 ? DiveColors.statCyan : DiveColors.iphoneLabelPrimary)
                                // de '1 Std., 28 Min.'이 한 줄 0.7 축소로 칸 경계에 닿았다(캡처) — 두 줄까지 줄바꿈해 잘리지 않게.
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .premiumCard(.large)
        .padding(.horizontal, DiveSpacing.lg)
    }
}

// MARK: - Dive picker (new trip / add dives)

struct TripDivePickerSheet: View {
    enum Purpose: Equatable {
        case newTrip
        case addTo(tripID: UUID)
    }

    let purpose: Purpose
    let logs: [DiveLog]
    let library: TripLibrary
    /// 승인한 여행 id → 제목 — 다른 여행에 있는 다이브에 '… 여행에 있음'을 붙인다.
    let tripTitles: [UUID: String]
    let depthUnit: DepthUnit
    let report: (DiveLog) -> DiveReport?
    let onSave: (_ name: String, _ diveIDs: [UUID]) -> Void

    @State private var selection: Set<UUID> = []
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    /// 고를 수 있는 다이브(최신 먼저) — 새 여행이면 전부, 추가면 이 여행에 없는 것.
    static func candidates(purpose: Purpose, logs: [DiveLog], library: TripLibrary) -> [DiveLog] {
        let owner = library.tripIDByDive
        let filtered: [DiveLog]
        switch purpose {
        case .newTrip: filtered = logs
        case .addTo(let tripID): filtered = logs.filter { owner[$0.id] != tripID }
        }
        return filtered.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id.uuidString > $1.id.uuidString }
    }

    var body: some View {
        let candidates = Self.candidates(purpose: purpose, logs: logs, library: library)
        let owner = library.tripIDByDive
        NavigationStack {
            List {
                if purpose == .newTrip {
                    Section {
                        TextField("trip.rename_placeholder".localized, text: $name)
                            .font(DiveTypography.Phone.body)
                    } header: {
                        Text("trip.rename_placeholder".localized)
                    }
                }
                Section {
                    if candidates.isEmpty {
                        Text("trip.picker.none_available".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    ForEach(candidates) { log in
                        let selected = selection.contains(log.id)
                        Button {
                            if selected { selection.remove(log.id) } else { selection.insert(log.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                                HStack(spacing: DiveSpacing.md) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(DiveTypography.Phone.cardTitle)
                                        .foregroundColor(selected ? DiveColors.accentProminent : DiveColors.iphoneLabelTertiary)
                                        .accessibilityHidden(true)
                                    DiveLogCard(log: log, report: report(log), depthUnit: depthUnit, showsChevron: false)
                                }
                                if let other = owner[log.id], let title = tripTitles[other] {
                                    Text(String(format: "trip.picker.in_trip_format".localized, title))
                                        .font(DiveTypography.Phone.caption)
                                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                } header: {
                    Text("trip.picker.select_dives".localized)
                } footer: {
                    Text("trip.picker.move_note".localized)
                }
            }
            .navigationTitle(Text((purpose == .newTrip ? "trip.new" : "trip.add_dives").localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("button.save".localized) {
                        // 고른 순서가 아니라 시각 순으로 — 여행의 소속 순서가 화면과 같다.
                        let ids = TripResolver.chronological(candidates.filter { selection.contains($0.id) }).map(\.id)
                        onSave(name, ids)
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
    }
}

#endif
