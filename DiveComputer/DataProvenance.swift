//
//  DataProvenance.swift
//  DiveComputer (iPhone)
//
//  Phase 3 (Pressure Slate): 데이터 출처 3분류 판정식 — 제안서 §F-3, 승인 조건 4.
//  모델·SwiftData·CloudKit·WC 변경 없음 — 기존 DiveLog 필드를 읽기만 한다.
//
//  분류(2분류 — modifiedDate 기반 '요약 스텁' 3번째 분류는 P2 검증 리뷰에서 제거됐다. 아래 classify 주석):
//   • partiallyMeasured    — 결손 존재. 무엇이 빠졌는지는 `missingItems`가 말한다(v2.1).
//   • fullRecord           — 결손 없음 (조건 4: 표기명 "Full record" — 'Measured' 금지)
//
//  결손 판정은 모드 인지: 스쿠버 = routeSamples·entryPoint·waterTempAvg·gfLow 중 결손,
//  프리다이브 = entryPoint·waterTempAvg 중 결손(경로·GF는 해당 없음 — 항상 nil이므로
//  스쿠버 기준을 적용하면 전 프리다이브가 '부분'으로 오분류된다).
//
//  상시 추정 필드(분류와 무관): avgSAC·endBar·GTR — 개별 "추정" 태그.
//  수온: 소스 미영속 → 사후 단정 금지, "출처 미기록 · 센서 또는 추정" 병기(조건 4).
//  추정값은 표시 전용 — 안전 경보 판단에 사용하지 않는다.
//

#if os(iOS)

import SwiftUI

enum DataProvenance {
    case fullRecord
    case partiallyMeasured

    /// §F-3 판정식 — DiveLog 읽기 전용.
    /// P2 (2026-07 검증 리뷰): modifiedDate 기반 '요약 스텁' 분류 제거 — modifiedDate는 편집
    /// 시각 오버로드라 출처 마커로 신뢰 불가. 요약 스텁은 결손 판정으로 자연히 '부분 측정'이 된다.
    /// 전용 3분류 복원에는 영속 마커 필드 추가가 필요 — 별도 범위 승인 요청 항목(모델 변경).
    static func classify(_ log: DiveLog) -> DataProvenance {
        missingItems(log).isEmpty ? .fullRecord : .partiallyMeasured
    }

    /// 이 다이빙에 없는 기록 — '부분 측정'의 **이유**. 분류(`classify`)는 이 목록이 비었는지로만 정해지므로
    /// 뱃지와 설명이 어긋날 수 없다(v2.1, 오너 결정 2026-09-21: 뱃지가 무엇이 빠졌는지 말해야 한다).
    /// 순서는 화면에 나오는 순서다.
    enum MissingItem: String, CaseIterable, Identifiable {
        case route, entryGPS, waterTemp, gradientFactors
        var id: String { rawValue }

        var titleKey: String {
            switch self {
            case .route:           return "provenance.missing.route"
            case .entryGPS:        return "provenance.missing.entry_gps"
            case .waterTemp:       return "provenance.missing.water_temp"
            case .gradientFactors: return "provenance.missing.gf"
            }
        }
        var hintKey: String { titleKey + ".hint" }

        var iconName: String {
            switch self {
            case .route:           return "point.topleft.down.to.point.bottomright.curvepath"
            case .entryGPS:        return "location.slash"
            case .waterTemp:       return "thermometer.medium.slash"
            case .gradientFactors: return "slider.horizontal.3"
            }
        }
    }

    static func missingItems(_ log: DiveLog) -> [MissingItem] {
        let isFreedive = (log.diveMode ?? .scuba) == .freedive
        var items: [MissingItem] = []
        // 경로·GF는 스쿠버에만 있는 기록이다 — 프리다이브에 적용하면 전 세션이 '부분'이 된다.
        if !isFreedive, log.routeSamples == nil { items.append(.route) }
        if log.entryPoint == nil { items.append(.entryGPS) }
        if log.waterTempAvg == nil { items.append(.waterTemp) }
        if !isFreedive, log.gfLow == nil { items.append(.gradientFactors) }
        return items
    }

    /// 전체 라벨 (상세 화면용)
    var labelKey: String {
        switch self {
        case .fullRecord:        return "provenance.full_record"
        case .partiallyMeasured: return "provenance.partial"
        }
    }

    var iconName: String {
        switch self {
        case .fullRecord:        return "checkmark.seal.fill"
        case .partiallyMeasured: return "seal"
        }
    }

    /// 중립 정보 톤 — 출처는 안전 상태가 아님(신호색 금지, full만 clear 계열 허용)
    /// Datum(datumSurfaces, 오너 §1.3 "전체 기록 초록 뱃지 → 중립/액센트"): full도 중립이다. 초록은 안전 또는 명확한 완료
    ///   상태에만 남긴다 — '전체 기록'은 데이터가 빠짐없이 왔다는 뜻이지 다이빙이 안전했다는 판정이 아니다.
    ///   두 상태는 글리프(checkmark.seal.fill / seal)와 문구로 구분된다.
    var tint: Color { tint(datum: UIRenewal.datumSurfaces) }

    func tint(datum: Bool) -> Color {
        if datum { return Datum.Color.textSecondary }   // 두 상태 모두 중립 — 글리프와 문구가 구분한다
        switch self {
        case .fullRecord:        return DiveColors.statEmerald
        case .partiallyMeasured: return DiveColors.iphoneLabelSecondary
        }
    }

    /// 뱃지 바탕. 레거시 = 틴트 12 %, Datum = 중립 트랙(fill.track) — 두 상태 모두 같은 면.
    var badgeFill: Color { badgeFill(datum: UIRenewal.datumSurfaces) }

    func badgeFill(datum: Bool) -> Color {
        datum ? Datum.Color.fillTrack : tint(datum: false).opacity(0.12)
    }
}

// MARK: - Badge views (표시 전용 프리미티브)

/// 출처 뱃지 — 아이콘+전체 라벨. `disclosureExpanded`를 주면 펼침 셰브론이 붙는다(탭 가능하다는 표시).
struct ProvenanceBadge: View {
    let provenance: DataProvenance
    var disclosureExpanded: Bool? = nil

    var body: some View {
        HStack(spacing: DiveSpacing.xs) {
            Image(systemName: provenance.iconName)
            Text(provenance.labelKey.localized)
            if let expanded = disclosureExpanded {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
        }
        .font(DiveTypography.Phone.caption)
        .foregroundColor(provenance.tint)
        .padding(.horizontal, DiveSpacing.sm)
        .padding(.vertical, DiveSpacing.xs)
        .background(Capsule().fill(provenance.badgeFill))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(provenance.labelKey.localized))
    }
}

/// 상세 화면의 출처 뱃지 + '무엇이 빠졌는지'.
///
/// v2.1 (오너 결정 2026-09-21): '부분 측정'은 이유를 말하지 않으면 결함 표시로 읽힌다. 위치 권한을 끈 사용자는
/// 모든 로그가 영구히 '부분'인데, 무엇 때문인지도 무엇을 하면 되는지도 알 수 없었다. 그래서 ① 로그북 행의 '부분'
/// 태그는 없앴고(설명할 자리가 없는 곳에 경고처럼 보이는 표식만 남는다), ② 이 뱃지를 탭하면 빠진 항목과 한 줄
/// 이유가 펼쳐진다. 'Full record'는 설명할 것이 없으므로 그냥 뱃지다.
/// 시트/팝오버가 아니라 제자리 펼침인 이유: 헤더 카드 안에서 기록과 같이 읽혀야 하고, 닫는 조작이 따로 필요 없다.
struct ProvenanceDisclosure: View {
    let log: DiveLog
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let provenance = DataProvenance.classify(log)
        let missing = DataProvenance.missingItems(log)

        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            if missing.isEmpty {
                ProvenanceBadge(provenance: provenance)
            } else {
                Button {
                    if reduceMotion { expanded.toggle() }
                    else { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
                } label: {
                    ProvenanceBadge(provenance: provenance, disclosureExpanded: expanded)
                        .frame(minHeight: 44, alignment: .leading)     // 히트 타깃(뱃지 자체는 28pt 남짓)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("provenance.detail.a11y_hint".localized))
                .accessibilityAddTraits(expanded ? [.isSelected] : [])

                if expanded {
                    VStack(alignment: .leading, spacing: DiveSpacing.md) {
                        Text("provenance.detail.title".localized)
                            .font(DiveTypography.Phone.caption.weight(.semibold))
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                        ForEach(missing) { item in
                            HStack(alignment: .top, spacing: DiveSpacing.sm) {
                                Image(systemName: item.iconName)
                                    .font(DiveTypography.Phone.caption)
                                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                                    .frame(width: 20)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                                    Text(item.titleKey.localized)
                                        .font(DiveTypography.Phone.label)
                                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    Text(item.hintKey.localized)
                                        .font(DiveTypography.Phone.caption)
                                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Text("provenance.detail.footer".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DiveSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                        .fill(DiveColors.iphoneMuted))
                }
            }
        }
    }
}

/// 로그북 행 좌측 미니 Depth Rail — 최대수심 비례(40m 캡), 시그니처 일관(§C-2). 표시 전용.
struct MiniDepthRail: View {
    let maxDepth: Double
    var cap: Double = 40

    var body: some View {
        GeometryReader { geo in
            let fraction = maxDepth > 0 ? min(maxDepth / cap, 1.0) : 0
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(DiveColors.depth)
                    .frame(height: max(3, geo.size.height * CGFloat(fraction)))
                Spacer(minLength: 0)
            }
        }
        .frame(width: 4)
        .background(RoundedRectangle(cornerRadius: 1).fill(DiveColors.iphoneMuted))
        .accessibilityHidden(true)   // 수치는 행 텍스트가 전달 — 장식 시각화
    }
}

#endif
