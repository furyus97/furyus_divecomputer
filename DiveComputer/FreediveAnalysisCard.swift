//
//  FreediveAnalysisCard.swift
//  DiveComputer
//
//  2.2 (2026-09) 프리다이빙 로그 상세의 '잠수 분석' 카드 — 세션 표 아래에 붙는다.
//
//  종목별로 보여 주는 것이 다르다(계산은 FreediveDiveAnalysis):
//   · 수심(CWT/CWTB/FIM): 잠수별 턴 수심 · 하강 속도 · 상승 속도 · 바닥 시간 + 세션 최고/평균.
//   · STA: 정지 시간만 — 최장 · 평균(잠수별 정지 시간은 위 세션 표에 이미 있다).
//   · DYN/DNF: 잠수별 거리 · 시간 · 페이스(풀 단위 50당) + 최장/평균 거리, 최고/평균 페이스.
//     거리는 기록 당시 풀 단위(야드 풀이면 yd)로 — 다이버가 센 숫자다.
//  새로 저장하는 것은 없다(새 모델·CloudKit 필드 없음). 디자인 토큰만 쓴다(리디자인이 토큰으로 따라온다).
//
//  잠수별 표의 **단위는 열 머리에** 둔다(값 칸은 숫자만). 2.2 첫 판은 칸마다 '≈3.6 ft/s'처럼 단위를 붙여, 375pt 화면의
//  네 열(칸당 약 65pt)에서 기본 글자 크기에서도 축소됐고 xLarge 이상에서는 잘릴 수 있었다(리뷰, CLAUDE.md: 축소 배율은
//  잘림 방지 보장이 아니다). 폭은 FreediveAnalysisCardLayoutTests가 가장 큰 비접근성 글자 크기(xxxLarge)로 잰다.
//  접근성 글자 크기에서는 '라벨 · 값 단위' 세로 목록으로 바꾸고, VoiceOver는 두 배치 모두 행마다 '열 이름 값 단위'로 읽는다.
//

import SwiftUI

// MARK: - 표시 규칙(순수)

enum FreediveAnalysisFormat {
    enum Kind: Equatable { case depth, staticApnea, dynamic }

    /// 종목 판정 — 로그 태그가 1순위(LogHeadline·FreediveSessionTable과 같은 원칙), 태그 없는 구 로그는 데이터로.
    static func kind(for log: DiveLog) -> Kind {
        let tag = log.freediveDiscipline ?? ""
        switch tag {
        case "STA": return .staticApnea
        case "DYN", "DNF": return .dynamic
        case "CWT", "CWTB", "FIM": return .depth
        default:
            let subs = log.freediveSubDives ?? []
            if subs.contains(where: { ($0.lapCount ?? 0) > 0 }) { return .dynamic }
            if LogHeadline.usesDepth(log) { return .depth }
            return .staticApnea
        }
    }

    /// 속도 — 사용자 수심 단위/초, 소수 1자리(로케일 구분자). 값이 없으면 '—'.
    static func speedText(_ metersPerSecond: Double?, unit: DepthUnit) -> String {
        withUnit(speedValue(metersPerSecond, unit: unit), speedUnit(unit))
    }

    /// 표 칸용 속도 숫자(단위는 열 머리 — `speedUnit`).
    static func speedValue(_ metersPerSecond: Double?, unit: DepthUnit) -> String {
        guard let v = metersPerSecond, v.isFinite else { return "—" }
        let value = unit == .feet ? v * UnitConversion.metersPerSecToFeetPerSec : v
        return UnitConversion.decimal(value, fractionDigits: 1)
    }

    static func speedUnit(_ unit: DepthUnit) -> String { "\(unit.symbol)/s" }

    static func depthText(_ meters: Double?, unit: DepthUnit) -> String {
        guard let m = meters, m > 0 else { return "—" }
        return UnitConversion.formatDepth(m, unit: unit)
    }

    /// 표 칸용 수심 숫자(미터 소수 1자리 · 피트 정수 — formatDepth와 같은 규칙, 단위는 열 머리).
    static func depthValue(_ meters: Double?, unit: DepthUnit) -> String {
        guard let m = meters, m > 0 else { return "—" }
        return UnitConversion.formatDepth(m, unit: unit, withSymbol: false)
    }

    /// 값 + 단위 — 값이 없으면('—') 단위를 붙이지 않는다. 접근성 배치와 VoiceOver 문장에 쓴다.
    static func withUnit(_ value: String, _ unit: String?) -> String {
        guard let unit, value != "—" else { return value }
        return "\(value) \(unit)"
    }

    /// m:ss. 값이 없으면 '—'.
    static func clock(_ seconds: TimeInterval?) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "—" }
        let whole = Int(s.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// 추정 표시 — 시간축을 펼친 잠수의 값 앞에 ≈. 값이 없으면('—') 붙이지 않는다.
    static func estimated(_ text: String, _ isEstimated: Bool) -> String {
        (isEstimated && text != "—") ? "≈\(text)" : text
    }

    static func poolUnitSymbol(isYards: Bool) -> String { isYards ? "yd" : "m" }

    /// 풀 단위 거리 — 정수(랩 × 풀 길이는 정수다).
    static func distanceText(_ distance: Double?, isYards: Bool) -> String {
        withUnit(distanceValue(distance), poolUnitSymbol(isYards: isYards))
    }

    static func distanceValue(_ distance: Double?) -> String {
        guard let d = distance, d > 0 else { return "—" }
        return "\(Int(d.rounded()))"
    }

    /// 페이스 — 풀 단위 50당 시간. 예: "0:57 /50 yd".
    static func paceText(_ secondsPer50: TimeInterval?, isYards: Bool) -> String {
        withUnit(paceValue(secondsPer50), paceUnit(isYards: isYards))
    }

    static func paceValue(_ secondsPer50: TimeInterval?) -> String {
        guard let p = secondsPer50, p.isFinite, p > 0 else { return "—" }
        return clock(p)
    }

    static func paceUnit(isYards: Bool) -> String {
        "/\(Int(FreediveDiveAnalysis.paceReferenceDistance)) \(poolUnitSymbol(isYards: isYards))"
    }
}

// MARK: - 표 기하(테스트가 이 상수로 폭을 잰다)

enum FreediveAnalysisCardLayout {
    /// 지원하는 가장 좁은 iPhone(iOS 18 — SE 2·3세대) 폭.
    static let narrowestScreenWidth: CGFloat = 375
    /// 로그 상세 ScrollView의 좌우 여백(DiveLogDetailView `.padding(DiveSpacing.lg)`).
    static let screenInset: CGFloat = DiveSpacing.lg
    static let tableInset: CGFloat = DiveSpacing.md
    /// # 열의 기준 폭(Large) — 뷰는 @ScaledMetric(relativeTo: .subheadline)으로 글자 크기에 맞춰 키운다. 두 자리 번호 + ⚠︎가
    ///   고정 28pt에 들어가지 않았다(Large에서도 37pt 필요 — 끊긴 잠수의 번호가 줄거나 잘렸다). 표시는 작은 배율로 그리고
    ///   폭 테스트가 Large~xxxLarge에서 잰다. 이 열을 더 넓히면 값 열·머리 라벨 예산이 준다(같은 테스트가 잰다).
    static let indexColumnBaseWidth: CGFloat = 36
    static let columnSpacing: CGFloat = DiveSpacing.sm
    /// 머리 라벨의 최소 배율 — 값 칸은 폭 테스트가 배율 없이 들어감을 보장한다(배율은 안전망일 뿐).
    static let headerMinimumScale: CGFloat = 0.7

    /// 값 열 하나의 폭 — # 열(글자 크기에 맞춰 키운 폭)과 열 사이 간격을 뺀 나머지를 똑같이 나눈다.
    static func columnWidth(columns: Int, indexWidth: CGFloat, screenWidth: CGFloat = narrowestScreenWidth) -> CGFloat {
        let n = CGFloat(max(1, columns))
        let inner = screenWidth - 2 * screenInset - 2 * tableInset - indexWidth - n * columnSpacing
        return inner / n
    }
}

// MARK: - 카드

struct FreediveAnalysisCard: View {
    let log: DiveLog
    let depthUnit: DepthUnit
    let accent: Color

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var indexColumnWidth: CGFloat = FreediveAnalysisCardLayout.indexColumnBaseWidth

    private var subs: [FreediveSubDive] { (log.freediveSubDives ?? []).sorted { $0.index < $1.index } }
    private var kind: FreediveAnalysisFormat.Kind { FreediveAnalysisFormat.kind(for: log) }
    private var hasIncomplete: Bool { subs.contains { $0.incomplete == true } }

    var body: some View {
        switch kind {
        case .depth:
            let session = FreediveDiveAnalysis.depthSession(subs)
            if !subs.isEmpty, session.rows.contains(where: { $0.metrics != nil }) || subs.count >= 2 {
                card { depthContent(session) }
            }
        case .staticApnea:
            let hold = FreediveDiveAnalysis.holdSummary(subs)
            if hold.longest != nil {
                card {
                    summaryGrid([
                        ("freedive.stat.longest_static".localized, FreediveAnalysisFormat.clock(hold.longest)),
                        ("freedive.analysis.avg_hold".localized, FreediveAnalysisFormat.clock(hold.average)),
                    ])
                    if hasIncomplete { note("freedive.analysis.note_incomplete".localized) }
                }
            }
        case .dynamic:
            let session = FreediveDiveAnalysis.dynamicSession(subs)
            if session.longestDistance != nil {
                card { dynamicContent(session) }
            }
        }
    }

    // MARK: - 골격

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "chart.bar.xaxis").foregroundColor(accent)
                Text("freedive.analysis.title".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }
            .padding(.horizontal, DiveSpacing.xs)
            content()
        }
    }

    // MARK: - 수심 종목

    @ViewBuilder
    private func depthContent(_ session: FreediveDiveAnalysis.DepthSession) -> some View {
        let hasSpeedTable = session.rows.contains(where: { $0.metrics != nil })
        if hasSpeedTable {
            let speedUnit = FreediveAnalysisFormat.speedUnit(depthUnit)
            table(columns: [
                      Column(title: "freedive.analysis.col_turn".localized, unit: depthUnit.symbol),
                      Column(title: "freedive.analysis.col_descent".localized, unit: speedUnit),
                      Column(title: "freedive.analysis.col_ascent".localized, unit: speedUnit),
                      Column(title: "freedive.analysis.col_bottom".localized, unit: nil),
                  ],
                  rows: session.rows.map { row in
                      // 틱이 빠져 시간축을 펼친 잠수는 시간에서 나온 값에 ≈를 붙인다(각주 note_resampled가 설명).
                      let est = { (s: String) in FreediveAnalysisFormat.estimated(s, row.resampled) }
                      return TableRow(id: row.id, index: row.index, incomplete: row.incomplete, cells: [
                          FreediveAnalysisFormat.depthValue(row.turnDepth, unit: depthUnit),
                          est(FreediveAnalysisFormat.speedValue(row.metrics?.descentSpeed, unit: depthUnit)),
                          est(FreediveAnalysisFormat.speedValue(row.metrics?.ascentSpeed, unit: depthUnit)),
                          est(FreediveAnalysisFormat.clock(row.metrics?.bottomTime)),
                      ])
                  })
        }
        summaryGrid([
            ("freedive.analysis.deepest".localized, session.deepestTurn.map { FreediveAnalysisFormat.depthText($0, unit: depthUnit) }),
            ("freedive.analysis.avg_turn".localized, session.averageTurn.map { FreediveAnalysisFormat.depthText($0, unit: depthUnit) }),
            ("freedive.analysis.avg_time".localized, session.averageDuration.map { FreediveAnalysisFormat.clock($0) }),
            ("freedive.analysis.avg_bottom".localized, session.averageBottom.map { FreediveAnalysisFormat.clock($0) }),
            ("freedive.analysis.avg_descent".localized, session.averageDescent.map { FreediveAnalysisFormat.speedText($0, unit: depthUnit) }),
            ("freedive.analysis.avg_ascent".localized, session.averageAscent.map { FreediveAnalysisFormat.speedText($0, unit: depthUnit) }),
        ].compactMap { item in item.1.map { (item.0, $0) } })
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            // (리뷰) 턴·바닥·하강/상승 속도의 정의 — 속도 표가 없으면(프로파일 없는 잠수만) 설명할 것이 없다.
            if hasSpeedTable { note("freedive.analysis.note_depth".localized) }
            if session.anyResampled { note("freedive.analysis.note_resampled".localized) }
            if hasIncomplete { note("freedive.analysis.note_incomplete".localized) }
        }
    }

    // MARK: - DYN / DNF

    @ViewBuilder
    private func dynamicContent(_ session: FreediveDiveAnalysis.DynamicSession) -> some View {
        let yd = session.unitIsYards
        table(columns: [
                  Column(title: "freedive.col.distance".localized, unit: FreediveAnalysisFormat.poolUnitSymbol(isYards: yd)),
                  Column(title: "freedive.col.time".localized, unit: nil),
                  Column(title: "freedive.analysis.col_pace".localized, unit: FreediveAnalysisFormat.paceUnit(isYards: yd)),
              ],
              rows: session.rows.map { row in
                  TableRow(id: row.id, index: row.index, incomplete: row.incomplete, cells: [
                      FreediveAnalysisFormat.distanceValue(row.distance),
                      FreediveAnalysisFormat.clock(row.duration),
                      FreediveAnalysisFormat.paceValue(row.pacePer50),
                  ])
              })
        summaryGrid([
            ("freedive.stat.longest_distance".localized, session.longestDistance.map { FreediveAnalysisFormat.distanceText($0, isYards: yd) }),
            ("freedive.analysis.avg_distance".localized, session.averageDistance.map { FreediveAnalysisFormat.distanceText($0, isYards: yd) }),
            ("freedive.analysis.best_pace".localized, session.bestPacePer50.map { FreediveAnalysisFormat.paceText($0, isYards: yd) }),
            ("freedive.analysis.avg_pace".localized, session.averagePacePer50.map { FreediveAnalysisFormat.paceText($0, isYards: yd) }),
        ].compactMap { item in item.1.map { (item.0, $0) } })
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            note(String(format: "freedive.analysis.note_pace_fmt".localized,
                        "\(Int(FreediveDiveAnalysis.paceReferenceDistance)) \(FreediveAnalysisFormat.poolUnitSymbol(isYards: yd))"))
            // (리뷰) DYN은 평균과 **최고 페이스**가 끊긴 잠수를 뺀다 — 잘린 시간이 거짓 '최고'를 만들 수 있어서다. 각주도 그렇게 말한다.
            if hasIncomplete { note("freedive.analysis.note_incomplete_pace".localized) }
        }
    }

    // MARK: - 표

    private struct Column {
        let title: String
        /// 열 머리 둘째 줄의 단위(없으면 m:ss 같은 자기 설명 값).
        let unit: String?
    }

    private struct TableRow: Identifiable {
        let id: UUID
        let index: Int
        let incomplete: Bool
        /// 값만 — 단위는 Column.unit.
        let cells: [String]
    }

    /// VoiceOver 한 행: '#1, 턴 32.4 m, 하강 1.1 m/s, …' — 격자 배치에서는 값 칸에 단위가 없으므로 열 이름·단위를 붙여 읽는다.
    private func accessibilityText(_ row: TableRow, _ columns: [Column]) -> String {
        var parts = ["#\(row.index)"]
        if row.incomplete { parts.append("freedive.incomplete.note".localized) }
        for i in columns.indices where i < row.cells.count {
            parts.append("\(columns[i].title) \(FreediveAnalysisFormat.withUnit(row.cells[i], columns[i].unit))")
        }
        return parts.joined(separator: ", ")
    }

    /// 잠수별 표. 첫 열(#)은 고정, 나머지는 같은 폭, 단위는 열 머리 둘째 줄. 접근성 글자 크기에서는 행을 '라벨 · 값 단위'
    ///   세로 목록으로 바꾼다 — 네 열을 한 줄에 두면 AX 크기에서 값이 잘린다(CLAUDE.md: 더 작은 글자가 아니라 다른 배치).
    private func table(columns: [Column], rows: [TableRow]) -> some View {
        VStack(spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .bottom, spacing: FreediveAnalysisCardLayout.columnSpacing) {
                    Text(verbatim: "#").frame(width: indexColumnWidth, alignment: .leading)
                    ForEach(columns.indices, id: \.self) { i in
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(columns[i].title)
                                .lineLimit(1)
                                .minimumScaleFactor(FreediveAnalysisCardLayout.headerMinimumScale)
                            if let unit = columns[i].unit {
                                Text(verbatim: unit).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .padding(.horizontal, FreediveAnalysisCardLayout.tableInset)
                .padding(.vertical, DiveSpacing.sm)
                .accessibilityHidden(true)   // 행마다 열 이름을 읽으므로 머리를 따로 읽지 않는다
                Rectangle().fill(DiveColors.iphoneDivider).frame(height: 0.5)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                            indexLabel(row)
                            ForEach(columns.indices, id: \.self) { i in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(columns[i].title).foregroundColor(DiveColors.iphoneLabelSecondary)
                                    Spacer(minLength: DiveSpacing.sm)
                                    Text(FreediveAnalysisFormat.withUnit(row.cells[i], columns[i].unit))
                                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                                        .multilineTextAlignment(.trailing)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: FreediveAnalysisCardLayout.columnSpacing) {
                            indexLabel(row).frame(width: indexColumnWidth, alignment: .leading)
                            ForEach(row.cells.indices, id: \.self) { i in
                                Text(row.cells[i])
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)   // 안전망 — 폭은 FreediveAnalysisCardLayoutTests가 배율 없이 보장한다
                    }
                }
                .font(DiveTypography.Phone.body)
                .monospacedDigit()
                .padding(.horizontal, FreediveAnalysisCardLayout.tableInset)
                .padding(.vertical, DiveSpacing.md)
                .frame(minHeight: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(accessibilityText(row, columns)))
                if idx < rows.count - 1 {
                    Rectangle().fill(DiveColors.iphoneDivider).frame(height: 0.5)
                        .padding(.leading, FreediveAnalysisCardLayout.tableInset)
                }
            }
        }
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
            .stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
    }

    private func indexLabel(_ row: TableRow) -> some View {
        HStack(spacing: DiveSpacing.xxs) {
            Text(verbatim: "\(row.index)").foregroundColor(accent)
            // 센서 상실·재개로 끊긴 잠수 — 세션 표와 같은 표시(상태 술어 뒤의 의미 색).
            //   작은 배율: 두 자리 번호 + 표시가 # 열에 들어가야 한다(FreediveAnalysisCardLayoutTests가 같은 배율로 잰다).
            if row.incomplete {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DiveTypography.Phone.caption)
                    .imageScale(.small)
                    .foregroundColor(DiveColors.statAmber)
                    .accessibilityLabel(Text("freedive.incomplete.note".localized))
            }
        }
    }

    // MARK: - 요약 · 각주

    @ViewBuilder
    private func summaryGrid(_ items: [(String, String)]) -> some View {
        if !items.isEmpty {
            let columns = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible(), alignment: .leading)]
                : [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: DiveSpacing.md) {
                ForEach(items.indices, id: \.self) { i in
                    StatItem(title: items[i].0, value: items[i].1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .premiumCard(.medium)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DiveSpacing.xs)
    }
}
