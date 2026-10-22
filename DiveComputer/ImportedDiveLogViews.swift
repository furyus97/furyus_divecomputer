//
//  ImportedDiveLogViews.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): 로그북의 '가져온 다이브' 섹션 · 행 · 읽기 전용 상세.
//
//  가져온 다이브는 이 앱이 측정한 기록이 아니다. 행과 상세 모두 '가져옴' 배지를 달고, 상세는 편집할 수 없으며
//  (다른 컴퓨터의 기록을 여기서 고치면 원본과 어긋난다), 이 다이브가 비행금지·NDL·AI 분석에 쓰이지 않고
//  iCloud·워치로 가지 않는다는 것을 말한다.
//

#if os(iOS)
import SwiftUI
import Charts

// MARK: - Logbook section

/// 로그북 목록 끝에 붙는 섹션 — DiveLogListView에는 이 한 줄만 더한다(목록 파일을 다른 작업과 나눠 쓴다).
struct ImportedDiveLogbookSection: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    let searchText: String

    private var filtered: [ImportedDiveLog] { Self.matching(viewModel.importedLogs, searchText: searchText) }

    private static func matching(_ dives: [ImportedDiveLog], searchText: String) -> [ImportedDiveLog] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        let all = dives.sorted { $0.date > $1.date }
        guard !q.isEmpty else { return all }
        return all.filter { dive in
            DiveLogSearch.matches(location: dive.siteName, modeName: "imported.badge".localized, query: q)
        }
    }

    /// 로그북의 빈 상태('다이빙 없음')를 가릴지 — 이 앱의 로그가 0개여도 가져온 다이브가 있으면 목록은 비어 있지 않다.
    static func hasAny(_ viewModel: iPhoneDiveViewModel) -> Bool { !viewModel.importedLogs.isEmpty }

    /// 검색 '결과 없음'을 가릴지 — 가져온 다이브 중에 검색어와 맞는 것이 있으면 결과가 있다.
    static func hasMatches(_ viewModel: iPhoneDiveViewModel, searchText: String) -> Bool {
        !matching(viewModel.importedLogs, searchText: searchText).isEmpty
    }

    var body: some View {
        if !filtered.isEmpty {
            Section {
                ForEach(filtered) { dive in
                    ImportedDiveRow(dive: dive, depthUnit: viewModel.settings.depthUnit)
                        .background(
                            NavigationLink {
                                ImportedDiveDetailView(diveID: dive.id, viewModel: viewModel)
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
                    Text("imported.section_title".localized)
                        .font(DiveTypography.Phone.sectionHeader)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text(String(format: "log.month_count_format".localized, locale: .current, filtered.count))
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

// MARK: - Badge

/// '가져옴' 배지 — 중립 색(상태 색이 아니다: 경고도 성공도 아닌 출처 표시).
struct ImportedBadge: View {
    /// 행에서는 왼쪽 출처 타일이 이미 아이콘을 그리므로 글자만 쓴다.
    var showsIcon = true

    var body: some View {
        HStack(spacing: DiveSpacing.xxs) {
            if showsIcon {
                Image(systemName: "square.and.arrow.down")
                    .accessibilityHidden(true)
            }
            Text("imported.badge".localized)
                .lineLimit(1)
        }
        .font(DiveTypography.Phone.microLabel)
        .foregroundColor(DiveColors.iphoneLabelSecondary)
        .padding(.horizontal, DiveSpacing.sm)
        .padding(.vertical, DiveSpacing.xxs)
        .background(Capsule().fill(DiveColors.iphoneMuted))
        .fixedSize()
    }
}

// MARK: - Row

struct ImportedDiveRow: View {
    let dive: ImportedDiveLog
    var depthUnit: DepthUnit = .meters

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = DiveSpacing.xxxl + DiveSpacing.sm

    private var title: String {
        if let site = dive.siteName, !site.trimmingCharacters(in: .whitespaces).isEmpty { return site }
        return DiveLogRowFormat.titleDateTime(dive.date, timeZone: dive.displayTimeZone)
    }

    /// 이 앱의 행(DiveLogCard)과 같은 표기 — 숫자에 단위를 붙여 쓴다('18.1m · 46분').
    private var metrics: String {
        let depth = UnitConversion.formatDepth(dive.maxDepth, unit: depthUnit, withSymbol: false) + depthUnit.symbol
        let minutes = "\(Int(dive.duration) / 60)\("unit.min".localized)"
        return "\(depth) · \(minutes)"
    }

    /// 이 앱의 행과 같은 열에 맞춘다 — 리뉴얼 IA는 행 왼쪽에 4pt 수심 레일이 있다(DiveLogCard.railSlot).
    @ViewBuilder
    private var railSlot: some View {
        if UIRenewal.phase3Provenance {
            MiniDepthRail(maxDepth: dive.maxDepth)
                .frame(height: badgeSize)
        }
    }

    private var sourceBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                .fill(DiveColors.iphoneMuted)
            Image(systemName: "tray.and.arrow.down")
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .frame(width: badgeSize, height: badgeSize)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            Text(title)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
            Text(metrics)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
            if dive.hasLocation {
                Text(DiveLogRowFormat.compactDateTime(dive.date, timeZone: dive.displayTimeZone))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    HStack(spacing: DiveSpacing.md) {
                        railSlot
                        sourceBadge
                        Spacer(minLength: 0)
                        ImportedBadge(showsIcon: false)
                        chevron
                    }
                    info
                }
            } else {
                HStack(spacing: DiveSpacing.md) {
                    railSlot
                    sourceBadge
                    info
                    ImportedBadge(showsIcon: false)
                    chevron
                }
            }
        }
        .padding(.vertical, DiveSpacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(ImportedDiveAccessibility.label(dive: dive, depthUnit: depthUnit)))
        .accessibilityAddTraits(.isButton)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .fixedSize()
    }
}

enum ImportedDiveAccessibility {
    static func label(dive: ImportedDiveLog, depthUnit: DepthUnit, locale: Locale = .current) -> String {
        let when = DiveLocalTime.dateTime(dive.date, date: .long, time: .shortened, in: dive.displayTimeZone, locale: locale)
        let minutes = "\(Int(dive.duration) / 60)\("unit.min".localized)"
        var text = String(format: "a11y.dive_row".localized, when,
                          UnitConversion.formatDepth(dive.maxDepth, unit: depthUnit), minutes)
        if let site = dive.siteName, !site.isEmpty { text = site + ", " + text }
        return "imported.badge".localized + ", " + text
    }
}

// MARK: - Detail (read-only)

struct ImportedDiveDetailView: View {
    let diveID: UUID
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var showExport = false

    private var dive: ImportedDiveLog? { viewModel.importedLogs.first { $0.id == diveID } }
    private var depthUnit: DepthUnit { viewModel.settings.depthUnit }
    private var tempUnit: TemperatureUnit { viewModel.settings.temperatureUnit }

    var body: some View {
        Group {
            if let dive {
                content(dive)
            } else {
                // 다이브가 사라지면(여기서 삭제, '모두 삭제', 로그아웃으로 메모리 비움) 목록으로 돌아간다 — 돌아가는 곳은
                //   여기 한 곳뿐이다. 삭제 버튼에서도 dismiss()를 부르면 두 번 불린다(2.2 리뷰).
                Color.clear.onAppear { dismiss() }
            }
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("imported.detail_title".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ dive: ImportedDiveLog) -> some View {
        ScrollView {
            VStack(spacing: DiveSpacing.xl) {
                header(dive)
                noticeCard
                if dive.samples.count >= 2 { profile(dive) }
                details(dive)
                if !dive.buddy.isEmpty || !dive.notes.isEmpty { notes(dive) }
                sourceCard(dive)
            }
            .padding(.horizontal, DiveSpacing.lg)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showExport = true } label: {
                    Image(systemName: "arrow.up.doc")
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .accessibilityLabel(Text("export.single_title".localized))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { confirmDelete = true } label: {
                    Image(systemName: "trash")
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .accessibilityLabel(Text("log.delete".localized))
            }
        }
        .sheet(isPresented: $showExport) {
            SingleDiveExportSheet(selection: DiveLogExportSelection(logs: [], imported: [dive]),
                                  scope: .single(dive.id))
        }
        .confirmationDialog("imported.delete_title".localized, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("log.delete".localized, role: .destructive) {
                // 삭제되면 dive가 nil이 되어 body가 목록으로 돌아간다. 삭제가 거절되면(파일을 아직 못 읽음) 화면도 그대로다.
                viewModel.deleteImportedDive(id: dive.id)
            }
            Button("log.cancel".localized, role: .cancel) {}
        } message: {
            Text(ImportedDiveSyncCopy.deleteMessageKey(backupEnabled: CloudKitManager.shared.backupEnabled).localized)
        }
    }

    private func header(_ dive: ImportedDiveLog) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            ImportedBadge()
            Text(dive.hasLocation ? (dive.siteName ?? "") : DiveLogRowFormat.titleDate(dive.date, timeZone: dive.displayTimeZone))
                .font(DiveTypography.Phone.screenTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .fixedSize(horizontal: false, vertical: true)
            // 2.2 (lane timezone): 원본 오프셋이 있으면 그 현지 시각, 없으면 파일에 적힌 벽시계 그대로(리뷰 #2 — 아래 줄이
            //   '시간대 정보 없음 · 가져온 시각 그대로'라고 말한다).
            Text(DiveLocalTime.dateTime(dive.date, date: .long, time: .shortened, in: dive.displayTimeZone))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            if let zoneCaption = DiveTimeZoneCaption.text(stamp: dive.timeZoneStamp, date: dive.date,
                                                          keepsImportedWallClock: dive.wallClockZone != nil) {
                Text(zoneCaption)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: DiveSpacing.xl) {
                stat("log.max_depth".localized,
                     value: UnitConversion.formatDepth(dive.maxDepth, unit: depthUnit, withSymbol: false),
                     unit: depthUnit.symbol)
                stat("log.dive_time".localized, value: "\(Int(dive.duration) / 60)", unit: "unit.min".localized)
            }
        }
        .premiumCard(.large)
    }

    private func stat(_ label: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            MetricValue(value: value, unit: unit)
        }
        .accessibilityElement(children: .combine)
    }

    private var noticeCard: some View {
        HStack(alignment: .top, spacing: DiveSpacing.md) {
            Image(systemName: "info.circle")
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .accessibilityHidden(true)
            Text(ImportedDiveSyncCopy.noticeKey().localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .premiumCard(.compact)
    }

    /// 그래프에 그리는 점 상한 — 1 Hz 장시간 다이브는 샘플이 2만 개까지 들어온다(UDDFImporter.maxSamplesPerDive).
    ///   화면 폭에 그 점을 다 그릴 필요는 없다. 저장본은 그대로 두고 표시용으로만 솎는다(최대 수심 샘플은 남는다).
    static let chartPointLimit = 1_500

    private func profile(_ dive: ImportedDiveLog) -> some View {
        let maxD = max(dive.samples.map(\.depth).max() ?? 1, 1)
        let points = UDDFImporter.thin(dive.samples, to: Self.chartPointLimit)
        return VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Text("log.dive_profile".localized)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            // 샘플은 간격이 고르지 않을 수 있다 — x는 각 샘플의 t(분)다, 인덱스가 아니다.
            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { _, s in
                    LineMark(
                        x: .value("log.time".localized, s.t / 60),
                        y: .value("field.depth".localized, -UnitConversion.depthValue(s.depth, unit: depthUnit))
                    )
                    .foregroundStyle(DiveColors.depthProminent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartYScale(domain: -UnitConversion.depthValue(maxD, unit: depthUnit) * 1.1...0)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisValueLabel {
                        if let neg = value.as(Double.self) {
                            Text("\(Int(abs(neg).rounded())) \(depthUnit.symbol)")
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                    }
                    AxisGridLine().foregroundStyle(DiveColors.iphoneDivider)
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let m = value.as(Double.self) {
                            Text("\(Int(m.rounded()))\("unit.min".localized)")
                                .font(DiveTypography.Phone.microLabel)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityLabel(Text("log.dive_profile".localized))
        }
        .premiumCard(.large)
    }

    private func details(_ dive: ImportedDiveLog) -> some View {
        VStack(spacing: 0) {
            if let avg = dive.avgDepth {
                row("log.avg_depth".localized, UnitConversion.formatDepth(avg, unit: depthUnit))
            }
            if let t = dive.waterTempMin { row("log.water_temp_min".localized, UnitConversion.formatTemp(t, unit: tempUnit)) }
            if let t = dive.waterTempAvg { row("log.water_temp_avg".localized, UnitConversion.formatTemp(t, unit: tempUnit)) }
            if let t = dive.waterTempMax { row("log.water_temp_max".localized, UnitConversion.formatTemp(t, unit: tempUnit)) }
            if let gas = dive.gasLabel { row("log.gas".localized, gas) }
            if let v = dive.tankVolumeLiters { row("log.tank_volume".localized, "\(UnitConversion.decimal(v)) L") }
            if let b = dive.startBar { row("log.start_pressure".localized, "\(Int(b.rounded())) bar") }
            if let b = dive.endBar { row("log.end_pressure".localized, "\(Int(b.rounded())) bar") }
            if let n = dive.diveNumber { row("log.dive_number".localized, "\(n)") }
            if let lat = dive.latitude, let lon = dive.longitude {
                row("log.location".localized, "\(UnitConversion.decimal(lat, fractionDigits: 5)), \(UnitConversion.decimal(lon, fractionDigits: 5))")
            }
        }
        .premiumCard(.medium)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.md) {
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DiveSpacing.sm)
            Text(value)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, DiveSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    private func notes(_ dive: ImportedDiveLog) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            if !dive.buddy.isEmpty {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("log.buddy".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Text(dive.buddy)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
            }
            if !dive.notes.isEmpty {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("log.notes".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Text(dive.notes)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .premiumCard(.medium)
    }

    private func sourceCard(_ dive: ImportedDiveLog) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            Text("imported.source_title".localized)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            let origin = [dive.sourceName, dive.sourceComputer ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            if !origin.isEmpty {
                Text(origin)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            Text(String(format: "imported.source_file_fmt".localized, dive.sourceFileName,
                        dive.importedAt.formatted(date: .abbreviated, time: .omitted)))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .premiumCard(.compact)
    }
}
#endif
