//
//  DiveLogShareCard.swift
//  DiveComputer
//
//  다이브 로그 공유용 인포그래픽 카드
//  - 풀폭 수심 프로파일 차트 (중앙)
//  - 4컬럼 메인 통계 (시간 / 최대 / 평균 / 수온)
//  - 부가 정보 (가스 / SAC / 압력 / 알고리즘 / 비행금지)
//

#if os(iOS)
import SwiftUI

/// 공유 카드 표시 옵션 — 사용자가 토글로 어떤 정보 넣을지 선택
/// 고정 표시 (옵션 없음): 로고, 수심 그래프(그릴 프로파일이 있을 때), 수온, 대표값(최대 수심 또는 종목별 대체값)
///   — v2.1: 로그마다 다르므로 미리보기 시트가 ShareCardContent.alwaysShownKeys로 문구를 만든다.
struct ShareCardOptions: Equatable {
    // 메타
    var showMode: Bool = true
    var showDate: Bool = true
    var showLocation: Bool = true
    // 메인 stat (시간/평균만 옵션 — 수온/최대는 고정)
    var showDuration: Bool = true
    var showAvgDepth: Bool = true
    // 부가 정보
    var showGas: Bool = true
    var showSAC: Bool = true
    var showPressure: Bool = true
    var showAlgorithm: Bool = true
    var showDiveNumber: Bool = true
    var showNoFly: Bool = true
    // v5 r (2026-05-29): 사용자 단위 (피트/화씨 다이버 대응 — 기본은 미터/섭씨)
    var depthUnit: DepthUnit = .meters
    var temperatureUnit: TemperatureUnit = .celsius

    nonisolated static let `default` = ShareCardOptions()

    /// v1.1.7 (출시 감사): 사진에 구워지는 워터마크 카드가 `.default`(미터/섭씨)로 렌더돼,
    ///   피트·화씨 사용자의 공유물에만 앱의 나머지 화면과 다른 단위가 새겨졌다.
    ///   사진에 합성되고 나면 되돌릴 수 없다. 워터마크는 뷰모델 밖(내보내기 파이프라인·배치
    ///   처리)에서도 만들어져 설정 주입 경로가 없으므로, `WatermarkDiveInfo.from`과 같은
    ///   방식으로 저장된 설정("appSettings")을 직접 읽는다. 실패 시 기존 기본값(미터/섭씨).
    nonisolated static var persistedUnits: ShareCardOptions {
        var options = ShareCardOptions()
        if let data = UserDefaults.standard.data(forKey: "appSettings"),
           let settings = try? JSONDecoder().decode(AppSettings.self, from: data) {
            options.depthUnit = settings.depthUnit
            options.temperatureUnit = settings.temperatureUnit
        }
        return options
    }
}

struct DiveLogShareCard: View {
    let log: DiveLog

    /// 카드 크기 — 기본 1080×1350 (Instagram 4:5 친화)
    var size: CGSize = CGSize(width: 1080, height: 1350)

    /// 배경 사진을 깔 때 true — 카드 자체 배경 투명
    var hasBackgroundImage: Bool = false

    /// 표시 옵션
    var options: ShareCardOptions = .default

    /// 비례 폰트/패딩 기준
    private var sideLength: CGFloat { min(size.width, size.height) }

    // MARK: - Brand palette (single source — ImageRenderer 고정 포스터라 어댑티브 토큰 대신 고정 sRGB)
    /// 브랜드 시안 — DiveColors.statCyan(다크) 계열
    private static let brandCyan = Color(red: 0.20, green: 0.85, blue: 0.95)
    /// 브랜드 시안 딥 톤 (그라디언트 하단)
    private static let brandCyanDeep = Color(red: 0.10, green: 0.70, blue: 0.75)
    /// 수온용 콜드 블루 — DiveColors.statBlue(다크) sRGB와 일치 (안전-앰버 오용 제거)
    private static let coldBlue = Color(red: 0.376, green: 0.647, blue: 0.980)
    /// 헤어라인 2단계 스케일
    private static let ruleStrong = Color.white.opacity(0.15)
    private static let ruleFaint = Color.white.opacity(0.08)

    var body: some View {
        ZStack {
            backgroundLayer

            if hasBackgroundImage {
                LinearGradient(
                    colors: [.black.opacity(0.55), .black.opacity(0.15), .black.opacity(0.65)],
                    startPoint: .top, endPoint: .bottom
                )
            }

            adaptiveLayout
                .padding(sideLength * 0.055)
        }
        .frame(width: size.width, height: size.height)
        .foregroundColor(.white)
    }

    // MARK: - Adaptive Layout — 항목 수에 따라 row 높이/폰트 자동 조절

    /// 메타가 모두 꺼지면 헤더 압축, 부가 정보가 많으면 row 작게 / 적으면 row 크게
    private var adaptiveLayout: some View {
        GeometryReader { geo in
            let H = geo.size.height
            let W = geo.size.width

            // 영역 비율 — 카드 짧은 변 기준
            let headerH = sideLength * 0.085
            let metaVisible = options.showMode || options.showDate ||
                              (options.showLocation && (log.location?.isEmpty == false))
            let metaH: CGFloat = metaVisible ? sideLength * 0.085 : 0
            // v2.1 (2026-09-22, 전체 점검): 그릴 프로파일이 없으면(STA/DYN, 수심 샘플 없는 프리다이브, 짧은 로그)
            //   차트 높이(짧은 변의 34%)를 예약하지 않는다 — 종전에는 포스터 한가운데가 빈 띠로 남았다.
            let profile = ShareCardProfileSource.resolve(log)
            let profileVisible = profile != .none
            let chartH: CGFloat = profileVisible ? sideLength * 0.34 : 0
            let mainStatH = sideLength * 0.13
            let dividerH: CGFloat = 1
            let extraCount = extraItems.count
            let extraVisible = extraCount > 0
            let gaps: CGFloat = sideLength * 0.018  // VStack spacing
            let gapCount: CGFloat = 3 + (profileVisible ? 1 : 0) + (metaVisible ? 1 : 0) + (extraVisible ? 1 : 0)
            let fixedTotal = headerH + metaH + chartH + mainStatH + dividerH + gaps * gapCount
            let extraAreaH = max(0, H - fixedTotal)

            VStack(spacing: gaps) {
                topBrand
                    .frame(height: headerH)
                if metaVisible {
                    metaRow.frame(height: metaH)
                }
                if profileVisible {
                    depthProfile(profile)
                        .frame(height: chartH)
                }
                mainStats
                    .frame(height: mainStatH)
                Rectangle()
                    .fill(Self.ruleStrong)
                    .frame(height: dividerH)
                    .padding(.horizontal, sideLength * 0.02)
                if extraVisible {
                    extraInfoAdaptive(availableHeight: extraAreaH, width: W)
                        .frame(height: extraAreaH, alignment: .top)
                }
            }
        }
    }

    // MARK: - Background

    @ViewBuilder private var backgroundLayer: some View {
        if !hasBackgroundImage {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.07, blue: 0.16),
                        Color(red: 0.03, green: 0.13, blue: 0.24),
                        Color(red: 0.05, green: 0.20, blue: 0.32)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Self.brandCyan.opacity(0.18), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: sideLength * 0.8
                )
                RadialGradient(
                    colors: [Self.brandCyanDeep.opacity(0.12), .clear],
                    center: .bottomLeading,
                    startRadius: 8,
                    endRadius: sideLength * 0.7
                )
            }
        }
    }

    // MARK: - Top Brand

    private var topBrand: some View {
        HStack(spacing: sideLength * 0.010) {
            Image(systemName: "water.waves")
                .font(.system(size: sideLength * 0.032, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Self.brandCyan, Self.brandCyanDeep],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            Text("DIVECORE")
                .font(.system(size: sideLength * 0.036, weight: .black, design: .rounded))
                .tracking(sideLength * 0.006)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Meta Row (모드 / 날짜 / 위치)

    @ViewBuilder private var metaRow: some View {
        VStack(spacing: sideLength * 0.008) {
            if options.showMode || options.showDate {
                HStack(spacing: sideLength * 0.012) {
                    if options.showMode {
                        HStack(spacing: sideLength * 0.006) {
                            Image(systemName: log.diveMode?.icon ?? "water.waves")
                                .font(.system(size: sideLength * 0.018, weight: .semibold))
                            // v2.1 (2026-09-22, 전체 점검): 로케일 없는 uppercased()는 튀르키예어 i를 I로 바꾸고,
                            //   모드가 없는 구 로그에는 영어 "Scuba"를 박았다(상세 헤더는 현지화 이름을 쓴다).
                            Text(ShareCardText.uppercased(log.diveMode?.localizedName ?? DiveMode.scuba.localizedName))
                                .font(.system(size: sideLength * 0.020, weight: .heavy, design: .rounded))
                                .tracking(sideLength * 0.003)
                        }
                        .foregroundColor(.white.opacity(0.85))
                    }

                    if options.showMode && options.showDate {
                        Text("·")
                            .font(.system(size: sideLength * 0.018, weight: .semibold))
                            .foregroundColor(.white.opacity(0.35))
                    }

                    if options.showDate {
                        Text(formatDate(log.date, in: log.displayTimeZone))
                            .font(.system(size: sideLength * 0.018, weight: .medium, design: .rounded))
                            .tracking(sideLength * 0.002)
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
            }

            if options.showLocation, let loc = log.location, !loc.isEmpty {
                HStack(spacing: sideLength * 0.005) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: sideLength * 0.016))
                    Text(loc)
                        .font(.system(size: sideLength * 0.018, weight: .semibold))
                }
                .foregroundColor(Self.brandCyan)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Big Depth Profile (풀폭 중앙)

    /// v2.1 (2026-09-22, 전체 점검): 출처는 ShareCardProfileSource 한 곳 — 스쿠버는 routeSamples(없으면 V 합성 +
    ///   추정 태그), 프리다이브는 **가장 깊은 잠수 1회의 실측 depthSamples**. 종전에는 프리다이브에도 스쿠버 V 합성을
    ///   써서 32 m CWT가 '32 m → 2 m 평탄 → 5 m 안전정지'처럼 없던 다이빙으로 그려졌다(작은 '추정' 글자 하나로만 헤지).
    ///   `.none`이면 호출부가 차트 영역 자체를 접는다.
    @ViewBuilder private func depthProfile(_ profile: ShareCardProfileSource) -> some View {
        switch profile {
        case .scuba(let points, let estimated):
            scubaDepthProfile(points: points, estimated: estimated)
        case .freediveDive(let index, let maxDepth, let span, let points):
            freediveDepthProfile(index: index, maxDepth: maxDepth, span: span, points: points)
        case .none:
            EmptyView()
        }
    }

    private func scubaDepthProfile(points: [ShareCardDepthProfile.Point], estimated: Bool) -> some View {
        VStack(spacing: sideLength * 0.006) {
            HStack {
                Text("0 \(options.depthUnit.symbol)")
                    .font(.system(size: sideLength * 0.013, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.50))
                Spacer()
                // P2 재검증: 합성(V자)·희소(1~4샘플 유사 실측) 프로파일 모두 추정 표기 —
                //   5샘플 미만은 곡선이 사실상 보간이라 실측처럼 보이면 안 된다. 무플래그.
                if estimated {
                    Text("provenance.estimated_tag".localized)
                        .font(.system(size: sideLength * 0.013, weight: .bold))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer()
                }
                Text(UnitConversion.formatDepth(log.maxDepth, unit: options.depthUnit))
                    .font(.system(size: sideLength * 0.013, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.50))
            }

            profilePlot(points: points)

            HStack {
                Text("0:00")
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text(formatMidTime(log.duration / 2, total: log.duration))
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text(formatMidTime(log.duration, total: log.duration))
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
    }

    /// 프리다이브 — 가장 깊은 잠수 1회의 실측 곡선. 시간축은 **그 잠수의 길이**(세션 총 잠수시간이 아니다),
    ///   가운데 제목이 어느 잠수인지(#N) 밝힌다. 실측이라 추정 태그는 없다.
    private func freediveDepthProfile(index: Int, maxDepth: Double, span: TimeInterval,
                                      points: [ShareCardDepthProfile.Point]) -> some View {
        VStack(spacing: sideLength * 0.006) {
            HStack {
                Text("0 \(options.depthUnit.symbol)")
                    .font(.system(size: sideLength * 0.013, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.50))
                Spacer()
                Text("\("freedive.profile.title".localized) #\(index)")
                    .font(.system(size: sideLength * 0.013, weight: .bold))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                Spacer()
                Text(UnitConversion.formatDepth(maxDepth, unit: options.depthUnit))
                    .font(.system(size: sideLength * 0.013, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.50))
            }

            profilePlot(points: points)

            HStack {
                Text("0:00")
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text(formatMidTime(span / 2, total: span))
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text(formatMidTime(span, total: span))
                    .font(.system(size: sideLength * 0.012, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
    }

    /// grid·라인·area를 한 분모(샘플 최대 수심)로 구동 — 그리드 선이 곡선 최저점과 일치
    private func profilePlot(points: [ShareCardDepthProfile.Point]) -> some View {
        let chartMaxDepth = max(0.5, points.map(\.depth).max() ?? log.maxDepth)
        return ZStack(alignment: .topLeading) {
            // 가로 grid 라인
            DepthGrid(maxDepth: chartMaxDepth)
                .stroke(Self.ruleFaint,
                        style: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))

            // 채우기 area
            DepthProfileArea(points: points)
                .fill(
                    LinearGradient(
                        colors: [Self.brandCyan.opacity(0.45),
                                 Self.brandCyan.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom
                    )
                )

            // 라인
            DepthProfileLine(points: points)
                .stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.95), Self.brandCyan],
                        startPoint: .top, endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: sideLength * 0.0035,
                                        lineCap: .round, lineJoin: .round)
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Main Stats — 4컬럼 (가변, 최대/수온 고정)

    private struct MainStat {
        let label: String
        let value: String
        let unit: String
        let valueColor: Color
        var isHero: Bool = false
    }

    private var mainStats: some View {
        let cells = buildMainStatCells()
        return VStack(spacing: sideLength * 0.008) {
            HStack(spacing: 0) {
                ForEach(cells.indices, id: \.self) { i in
                    if i > 0 { statDivider }
                    statCell(label: cells[i].label,
                             value: cells[i].value,
                             unit: cells[i].unit,
                             valueColor: cells[i].valueColor,
                             isHero: cells[i].isHero)
                }
            }
            // v2.1 (2026-09-22, 전체 점검): 수온 출처 헤지를 칸 라벨 뒤에 붙이던 것을 행 아래 한 줄로 옮긴다.
            //   칸 폭(4칸 ≈ 240px)에 'WATER TEMPERATURE · SOURCE NOT RECORDED · SENSOR OR ESTIMATE'가 들어가지 않아
            //   14개 중 10개 로케일에서 헤지 문구 자체('…SENSOR OR ESTIMATE')가 잘려 나갔다. 풀폭이면 최장(fr)도 한 줄에 든다.
            Text(ShareCardText.uppercased(ShareCardContent.temperatureFootnote))
                .font(.system(size: sideLength * 0.011, weight: .bold, design: .rounded))
                .tracking(sideLength * 0.0014)
                .foregroundColor(.white.opacity(0.40))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }

    private func buildMainStatCells() -> [MainStat] {
        var cells: [MainStat] = []
        if options.showDuration {
            cells.append(MainStat(
                label: "log.time".localized,
                value: formatDuration(log.duration),
                unit: "",
                valueColor: .white
            ))
        }
        // 대표값 — 카드의 히어로 (한 다이브의 핵심 숫자)
        //
        // v1.1.7 (2026-09, 출시 감사 P2): 수심이 없는 기록에는 수심을 그리지 않는다 — 3분짜리 STA 세션을
        //   공유하면 포스터에서 가장 큰 숫자가 "0.0 m"였다.
        // v2.1 (2026-09-22, 전체 점검): 판정을 상세 헤더와 같은 LogHeadline으로. 종전 조건은 `maxDepth > 0.05`뿐이라
        //   Ultra가 풀에서 잰 DYN/DNF 부수 수심(1–2 m)이 히어로가 됐고, 포스터 어디에도 거리가 없었다.
        //   DYN/DNF = 최장 실측 거리(풀 단위), STA = 최장 정지, 없으면 잠수 횟수.
        // 평균 수심은 프리다이브에서 워치가 계산하지 않으므로(항상 0) 아예 넣지 않는다(ShareCardContent.canRender).
        let headline = LogHeadline.resolve(log)
        let heroLabel = headline.titleKey?.localized ?? ""
        switch headline {
        case .maxDepth(let meters):
            cells.append(MainStat(
                label: heroLabel,
                value: UnitConversion.formatDepth(meters, unit: options.depthUnit, withSymbol: false),
                unit: options.depthUnit.symbol,
                valueColor: Self.brandCyan,
                isHero: true
            ))
        case .distance(let value, let unitSymbol):
            cells.append(MainStat(label: heroLabel, value: "\(value)", unit: unitSymbol,
                                  valueColor: Self.brandCyan, isHero: true))
        case .longestHold(let seconds):
            cells.append(MainStat(label: heroLabel, value: formatDuration(seconds), unit: "",
                                  valueColor: Self.brandCyan, isHero: true))
        case .diveCount(let count):
            cells.append(MainStat(label: heroLabel, value: "\(max(count, 1))", unit: "",
                                  valueColor: Self.brandCyan, isHero: true))
        case .none:
            break
        }
        if options.showAvgDepth, ShareCardContent.canRender(.avgDepth, for: log) {
            cells.append(MainStat(
                label: "log.avg_depth".localized,
                value: UnitConversion.formatDepth(log.avgDepth, unit: options.depthUnit, withSymbol: false),
                unit: options.depthUnit.symbol,
                valueColor: .white
            ))
        }
        // 수온 — 고정 (콜드 블루 — 안전-앰버 오용 제거)
        // P2 재검증: 공유 자산에도 수온 출처 병기(조건 4) — 소스 미영속이라 사후 단정 금지.
        //   v2.1: 출처 문구는 행 아래 풀폭 각주(mainStats)로 — 칸 라벨에 붙이면 잘렸다.
        cells.append(MainStat(
            label: "log.water_temp".localized,
            value: tempValue,
            unit: tempUnit,
            valueColor: Self.coldBlue
        ))
        return cells
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Self.ruleStrong)
            .frame(width: 1, height: sideLength * 0.055)
    }

    private func statCell(label: String, value: String, unit: String,
                           valueColor: Color = .white,
                           isHero: Bool = false) -> some View {
        // 히어로(최대 수심)만 지배적으로 — 나머지 세 지표는 가볍게 (플랫한 4열 방지)
        let valueSize = isHero ? sideLength * 0.050 : sideLength * 0.032
        let valueWeight: Font.Weight = isHero ? .heavy : .semibold
        return VStack(alignment: .center, spacing: sideLength * 0.003) {
            HStack(alignment: .firstTextBaseline, spacing: sideLength * 0.004) {
                Text(value)
                    .font(.system(size: valueSize, weight: valueWeight, design: .rounded))
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: sideLength * 0.016, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.70))
                }
            }
            Text(ShareCardText.uppercased(label))
                .font(.system(size: sideLength * 0.011, weight: .bold, design: .rounded))
                .tracking(sideLength * 0.0014)
                .foregroundColor(.white.opacity(0.50))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Extra Info — 옵션 따라 가변, 2-column 일반 grid (ImageRenderer 호환)

    private struct ExtraItem {
        let label: String
        let value: String
        let icon: String
    }

    /// 항목 수에 따라 row 높이/폰트 자동 조절되는 적응형 grid
    /// - 1~2개: 큰 row (가용 높이의 ~50% 씩)
    /// - 3~4개: 중간 row
    /// - 5~6개: 작은 row 그러나 여전히 가독성 충분
    private func extraInfoAdaptive(availableHeight: CGFloat, width: CGFloat) -> some View {
        let items = extraItems
        let rowCount = (items.count + 1) / 2
        // 행 높이 동적 — 가용 높이를 균등 분배, 최소/최대 클램프
        let rawRowH = rowCount > 0 ? availableHeight / CGFloat(rowCount) : 0
        let rowH = max(sideLength * 0.07, min(sideLength * 0.14, rawRowH))
        let valueFont = rowH * 0.32
        let labelFont = rowH * 0.18

        return VStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: sideLength * 0.020) {
                    extraCell(items[row * 2],
                              labelFont: labelFont, valueFont: valueFont, rowH: rowH)
                    // 홀수 마지막 항목: Color.clear 짝 대신 셀을 풀폭으로 확장 (좌측 정렬 유지)
                    if row * 2 + 1 < items.count {
                        extraCell(items[row * 2 + 1],
                                  labelFont: labelFont, valueFont: valueFont, rowH: rowH)
                    }
                }
                .frame(height: rowH)
            }
            Spacer(minLength: 0)
        }
    }

    private var extraItems: [ExtraItem] {
        var items: [ExtraItem] = []
        // v2.0: 프리다이빙 로그에는 스쿠버 개념(가스/SAC/압력/감압 알고리즘/No-Fly)을 표기하지 않는다
        //   — 이전엔 기본 탱크 폴백("AIR · 21%")과 "Bühlmann ZHL-16C"가 프리다이브 공유 카드에 누출됐다.
        // v2.1 (2026-09-22, 전체 점검): 각 항목을 그릴 수 있는지는 ShareCardContent.canRender 한 곳에서 판정한다 —
        //   미리보기 시트의 토글 목록도 같은 판정으로 만든다(아무것도 바꾸지 않는 토글이 남지 않게).
        let isFreedive = ShareCardContent.isFreedive(log)

        if options.showGas, ShareCardContent.canRender(.gas, for: log) {
            let o2 = log.tankConfig.oxygenPercent
            let gasLabel = o2 == 21 ? "AIR" : "NITROX"
            items.append(ExtraItem(label: "share.gas".localized,
                                    value: "\(gasLabel) · \(o2)%",
                                    icon: "flame.fill"))
        }
        // P2 재검증: 공유 자산 출처 계약은 무플래그 — SAC·종료압은 상시 추정 필드.
        // v2.1 (2026-09-22, 전체 점검): 헤지는 **라벨**이 맡는다. SAC 라벨 `share.sac`는 14개 로케일 전부 "(est.)"류라
        //   값에 '· 추정'을 또 붙이면 'SAC (EST.) 18.6 L/min · Estimated'로 두 번 찍혔다(상세 화면이 피하는 이중 태그).
        //   압력은 다이버가 SPG 값을 직접 입력했으면(pressureUserEntered) 추정이 아니다 — 상세 화면과 같은 오너 결정.
        //   추정일 때만 `share.pressure_est`("압력 (추정)")로 헤지한다. 값 뒤 접미사는 긴 로케일에서 값을 잘랐다.
        if options.showSAC, ShareCardContent.canRender(.sac, for: log) {
            items.append(ExtraItem(label: "share.sac".localized,
                                    value: "\(UnitConversion.decimal(log.avgSAC)) L/min",
                                    icon: "lungs.fill"))
        }
        if options.showPressure, ShareCardContent.canRender(.pressure, for: log) {
            items.append(ExtraItem(label: ShareCardContent.pressureLabelKey(for: log).localized,
                                    value: "\(Int(log.startBar)) → \(Int(log.endBar)) bar",
                                    icon: "gauge.with.dots.needle.bottom.50percent"))
        }
        if options.showAlgorithm, ShareCardContent.canRender(.algorithm, for: log) {
            items.append(ExtraItem(label: "share.algorithm".localized,
                                    value: "Bühlmann ZHL-16C",
                                    icon: "function"))
        }
        // v2.0: 프리다이빙은 종목 태그(CWT/…/DNF)를 대신 표기
        if isFreedive, let tag = log.freediveDiscipline, !tag.isEmpty {
            items.append(ExtraItem(label: "share.freedive_discipline".localized,
                                    value: tag,
                                    icon: "wind"))
        }
        if options.showDiveNumber {
            items.append(ExtraItem(label: "share.dive_no".localized,
                                    value: "#\(log.totalDives)",
                                    icon: "number.circle.fill"))
        }
        if options.showNoFly, ShareCardContent.canRender(.noFly, for: log), let noFly = log.noFlyUntil {
            // v1.1.7 (2차 감사): 비행금지는 '다이브 종료' 기준 티어(12/18/24h)인데 log.date는 시작 시각이라
            //   다이브 소요시간만큼 부풀어 DAN 값과 다른 숫자(예: 13h)가 공유 카드에 찍혔다 → 종료 기준으로 계산.
            let diveEnd = log.date.addingTimeInterval(log.duration)
            let hours = max(0, Int((noFly.timeIntervalSince(diveEnd) / 3600).rounded()))
            items.append(ExtraItem(label: "share.no_fly".localized,
                                    value: "\(hours)h",
                                    icon: "airplane"))
        }
        return items
    }

    private func extraCell(_ item: ExtraItem,
                            labelFont: CGFloat,
                            valueFont: CGFloat,
                            rowH: CGFloat) -> some View {
        // 카드-인-카드 제거: 배지 카드와 셀 카드를 걷어내고 아이콘+라벨+값 리스트로 숨쉬게
        HStack(spacing: rowH * 0.18) {
            Image(systemName: item.icon)
                .font(.system(size: valueFont * 0.85, weight: .semibold))
                .foregroundColor(Self.brandCyan)
                .frame(width: rowH * 0.75, alignment: .center)

            VStack(alignment: .leading, spacing: rowH * 0.04) {
                Text(ShareCardText.uppercased(item.label))
                    .font(.system(size: labelFont, weight: .bold, design: .rounded))
                    .tracking(labelFont * 0.10)
                    .foregroundColor(.white.opacity(0.50))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(item.value)
                    .font(.system(size: valueFont, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, rowH * 0.12)
        .padding(.vertical, rowH * 0.08)
    }

    // MARK: - Helpers

    private var tempValue: String {
        if let t = log.waterTempAvg ?? log.waterTempMin ?? log.waterTempMax {
            let v = options.temperatureUnit == .fahrenheit ? UnitConversion.celsiusToFahrenheit(t) : t
            return String(format: "%.0f", v)
        }
        return "—"
    }

    private var tempUnit: String {
        (log.waterTempAvg ?? log.waterTempMin ?? log.waterTempMax) != nil ? options.temperatureUnit.symbol : ""
    }

    /// 2.2 (lane timezone): 다이브 현지 시각 — 공유한 이미지는 되돌릴 수 없으니, 귀국 후 공유해도 현지 시각이어야 한다.
    private func formatDate(_ d: Date, in zone: TimeZone) -> String {
        // v2.0 (감사): locale은 current인데 dateFormat이 고정 패턴이라 로케일이 하는 일이 없었다.
        //   en-US 사용자가 SNS에 공유하면 '2026. 09. 05 · 17:42'가 이미지에 박힌다 —
        //   미국 관례(9/5/2026, 5:42 PM)와 어긋나고 24시간제를 강제한다. 공유 카드는 내보낸 뒤
        //   되돌릴 수 없는 산출물이라 잘못된 표기가 그대로 남는다.
        DiveLocalTime.dateTime(d, date: .abbreviated, time: .shortened, in: zone)
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let total = Int(t)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d'%02d\"", h, m, s) }
        return String(format: "%d'%02d\"", m, s)
    }

    /// v2.0.1 (감사 P2): 시간축 두 라벨의 포맷을 **다이브 전체 길이 하나로** 결정한다.
    ///
    ///   종전에는 각 라벨이 자기 값만 보고 h 유무로 포맷을 골랐다. 그래서 60~119분 다이브에서
    ///   중간 라벨(예: 45분)은 m:ss로 "45:00", 끝 라벨(90분)은 h:mm으로 "1:30"이 되어
    ///   **마지막이 중간보다 이른 시각처럼** 읽혔다 — 같은 축 위의 두 눈금이 다른 단위였다.
    private func formatMidTime(_ t: TimeInterval, total: TimeInterval) -> String {
        let secs = max(0, Int(t))
        if total >= 3600 {
            return String(format: "%d:%02d", secs / 3600, (secs % 3600) / 60)
        }
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }
}

// MARK: - Depth Profile (순수 계산 — 테스트 대상)

/// 공유 카드 수심 프로파일의 점 좌표 — routeSamples 우선, 없으면 V 모양 합성.
///
/// v2.0.1 (감사 3라운드 F101): 종전에는 샘플의 `depth`만 뽑고 `t`는 버린 뒤 `x = i × stepX`로
///   **인덱스를 균등 배치**했다. 워치 `RouteEstimator`는 샘플이 3600개를 넘으면 전체를 2개 중 1개로 솎고
///   다시 1 Hz로 쌓으므로, 90분 다이브는 앞 60분이 샘플의 절반, 뒤 30분이 나머지 절반을 차지한다.
///   곡선의 가로 중앙은 실제로 60분 지점인데 그 아래 라벨은 `log.duration / 2`(0:45)라 라벨과 곡선이
///   서로 다른 시각을 가리켰다. AOD로 1 Hz 타이머가 멈춘 구간도 가로로 압축됐다.
///   이제 x는 샘플 시각 ÷ 다이브 길이다 — `DiveReportView` 수심 곡선의 `pt.t / duration`과 같은 매핑이고,
///   세 시간 라벨(0 · duration/2 · duration)과 같은 축이다. 저장된 샘플마다 `t`가 남아 있어 과거 로그도
///   렌더링만으로 바로잡힌다. `RouteTimeAxisTests`가 워치 솎음을 재현한 샘플로 고정한다.
enum ShareCardDepthProfile {
    /// `x`는 차트 가로 폭 대비 0…1 위치, `depth`는 m.
    nonisolated struct Point: Equatable {
        let x: Double
        let depth: Double
    }

    /// 카드에 그리는 실측 샘플 상한(인덱스 균등 추출 — 추출한 점도 자기 `t`로 놓인다).
    static let maxRouteSamples = 200

    static func points(routeSamples: [DiveRouteSample]?,
                       duration: TimeInterval,
                       maxDepth: Double,
                       avgDepth: Double) -> [Point] {
        if let samples = routeSamples, samples.count > 4 {
            let step = max(1, samples.count / maxRouteSamples)
            var picked: [DiveRouteSample] = []
            picked.reserveCapacity(samples.count / step + 2)
            for i in stride(from: 0, to: samples.count, by: step) {
                picked.append(samples[i])
            }
            // 마지막 샘플은 반드시 포함 — 빠지면 곡선이 다이브 끝 시각에 닿지 못한다.
            if (samples.count - 1) % step != 0, let last = samples.last {
                picked.append(last)
            }
            // 축 길이는 시간 라벨과 같은 `duration`. 기록이 비정상(0 이하)일 때만 마지막 샘플 시각으로 대신한다.
            let span = duration > 0 ? duration : Double(samples.last?.t ?? 0)
            guard span > 0 else { return uniform(picked.map(\.depth)) }
            return picked.map { s in
                Point(x: min(1, max(0, Double(s.t) / span)), depth: s.depth)
            }
        }
        // 샘플이 없으면 V 모양 합성 — 시각 정보가 없으므로 균등 배치(카드에 추정 태그가 붙는다).
        guard duration > 60, maxDepth > 1 else { return [] }
        let bottomDepth = maxDepth
        let avg = max(2.0, min(avgDepth, bottomDepth - 0.5))
        return uniform([0, bottomDepth * 0.5, bottomDepth,
                        avg, avg, avg, avg,
                        bottomDepth * 0.4, 5, 5, 0])
    }

    /// v2.1 (2026-09-22, 전체 점검): 프리다이브 잠수 1회의 1 Hz 수심 샘플(인덱스 = 잠수 시작 후 초)을 그 잠수의
    ///   길이(`span`) 위에 놓는다. 스쿠버 V 합성은 프리다이브에 절대 쓰지 않는다 — 이것이 없으면 `.none`이다.
    static func freedivePoints(depthSamples: [Double], span: TimeInterval) -> [Point] {
        guard depthSamples.count > 1 else { return depthSamples.map { Point(x: 0, depth: $0) } }
        let step = max(1, depthSamples.count / maxRouteSamples)
        var indices = Array(stride(from: 0, to: depthSamples.count, by: step))
        if indices.last != depthSamples.count - 1 { indices.append(depthSamples.count - 1) }
        guard span > 0 else { return uniform(indices.map { depthSamples[$0] }) }
        return indices.map { i in
            Point(x: min(1, max(0, Double(i) / span)), depth: depthSamples[i])
        }
    }

    /// 시각이 없는 깊이 열을 0…1에 균등 배치.
    static func uniform(_ depths: [Double]) -> [Point] {
        guard depths.count > 1 else { return depths.map { Point(x: 0, depth: $0) } }
        let last = Double(depths.count - 1)
        return depths.enumerated().map { Point(x: Double($0.offset) / last, depth: $0.element) }
    }

    /// 사각형 안의 화면 좌표. 위(y 0)가 수면, 아래가 곡선의 최대 수심. Shape.path(in:)에서 부른다.
    nonisolated static func cgPoints(_ points: [Point], in rect: CGRect) -> [CGPoint] {
        let maxD = max(0.5, points.map(\.depth).max() ?? 1)
        return points.map { p in
            CGPoint(x: rect.width * CGFloat(p.x), y: rect.height * CGFloat(p.depth / maxD))
        }
    }
}

// MARK: - v2.1 (2026-09-22, 전체 점검) — 카드 내용 판정 (순수 · 테스트 대상)

/// 카드의 수심 그래프 출처. `.none`이면 카드가 차트 영역을 접는다.
enum ShareCardProfileSource: Equatable {
    /// 스쿠버 — routeSamples(5샘플 이상) 또는 V 합성. `estimated`는 합성·희소 샘플일 때 참(카드에 '추정' 태그).
    case scuba(points: [ShareCardDepthProfile.Point], estimated: Bool)
    /// 프리다이브 — 가장 깊은 잠수 1회의 실측 곡선(`index`는 세션 내 잠수 번호, `span`은 그 잠수의 길이 초).
    case freediveDive(index: Int, maxDepth: Double, span: TimeInterval, points: [ShareCardDepthProfile.Point])
    case none

    static func resolve(_ log: DiveLog) -> ShareCardProfileSource {
        if ShareCardContent.isFreedive(log) {
            // DYN/DNF/STA는 수심이 종목의 값이 아니다(풀 바닥 수심을 그래프로 세우지 않는다) — LogHeadline과 같은 판정.
            guard LogHeadline.usesDepth(log) else { return .none }
            // 상세 화면 freediveProfileHero와 같은 선택: 프로파일이 있는 잠수 중 가장 깊은 것.
            let withProfile = (log.freediveSubDives ?? []).filter { ($0.depthSamples?.count ?? 0) > 1 }
            guard let deepest = withProfile.max(by: { $0.maxDepth < $1.maxDepth }),
                  let samples = deepest.depthSamples else { return .none }
            let span = deepest.duration > 0 ? deepest.duration : Double(samples.count - 1)
            let points = ShareCardDepthProfile.freedivePoints(depthSamples: samples, span: span)
            guard points.count > 2 else { return .none }
            return .freediveDive(index: deepest.index, maxDepth: max(deepest.maxDepth, samples.max() ?? 0),
                                 span: span, points: points)
        }
        let points = ShareCardDepthProfile.points(routeSamples: log.routeSamples,
                                                  duration: log.duration,
                                                  maxDepth: log.maxDepth,
                                                  avgDepth: log.avgDepth)
        guard points.count > 2 else { return .none }
        // P2 재검증: 합성(V자)·희소(1~4샘플 유사 실측) 프로파일 모두 추정 표기.
        return .scuba(points: points, estimated: (log.routeSamples?.count ?? 0) < 5)
    }
}

/// 카드 글자 규칙.
enum ShareCardText {
    /// 앱이 실제로 쓰고 있는 언어(번들 현지화) — 기기 언어가 앱이 지원하지 않는 언어면 영어로 떨어진 문자열에
    ///   그 기기 언어의 대문자 규칙을 적용하지 않게 Locale.current 대신 이것을 쓴다.
    static var appLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en") }

    /// 로케일을 따르는 대문자화 — 로케일 없는 `uppercased()`는 튀르키예어 i를 I로 바꿔
    ///   'MAKS. DERINLIK' / 'KAYDEDILMEDI'처럼 철자가 틀린 포스터를 만들었다(İ가 맞다).
    static func uppercased(_ text: String, locale: Locale = appLocale) -> String {
        text.uppercased(with: locale)
    }
}

/// 미리보기 시트의 토글 — 카드 옵션 하나에 대응한다.
enum ShareCardToggle: CaseIterable, Hashable {
    case mode, date, location, duration, avgDepth, gas, sac, pressure, algorithm, diveNumber, noFly

    var titleKey: String {
        switch self {
        case .mode: return "share.option.mode"
        case .date: return "share.option.date"
        case .location: return "share.option.location"
        case .duration: return "share.option.duration"
        case .avgDepth: return "share.option.avg_depth"
        case .gas: return "share.gas"
        case .sac: return "share.sac"
        case .pressure: return "share.pressure"
        case .algorithm: return "share.algorithm"
        case .diveNumber: return "share.dive_no"
        case .noFly: return "share.no_fly"
        }
    }

    var icon: String {
        switch self {
        case .mode: return "circle.grid.cross.fill"
        case .date: return "calendar"
        case .location: return "mappin.circle.fill"
        case .duration: return "timer"
        case .avgDepth: return "arrow.up.and.down"
        case .gas: return "flame.fill"
        case .sac: return "lungs.fill"
        case .pressure: return "gauge.with.dots.needle.bottom.50percent"
        case .algorithm: return "function"
        case .diveNumber: return "number.circle.fill"
        case .noFly: return "airplane"
        }
    }

    var optionKeyPath: WritableKeyPath<ShareCardOptions, Bool> {
        switch self {
        case .mode: return \.showMode
        case .date: return \.showDate
        case .location: return \.showLocation
        case .duration: return \.showDuration
        case .avgDepth: return \.showAvgDepth
        case .gas: return \.showGas
        case .sac: return \.showSAC
        case .pressure: return \.showPressure
        case .algorithm: return \.showAlgorithm
        case .diveNumber: return \.showDiveNumber
        case .noFly: return \.showNoFly
        }
    }
}

/// 카드가 이 로그에 **실제로 그릴 수 있는 것** — 카드 본문과 미리보기 토글이 같은 판정을 쓴다.
///   종전에는 시트가 11개 토글을 항상 보였고, 프리다이브에서는 그중 6개가, 스쿠버에서도 데이터가 없으면
///   SAC·압력·비행금지·위치 토글이 아무것도 바꾸지 않았다(스위치는 움직이는데 미리보기는 그대로).
enum ShareCardContent {
    static func isFreedive(_ log: DiveLog) -> Bool { (log.diveMode ?? .scuba) == .freedive }

    static func canRender(_ toggle: ShareCardToggle, for log: DiveLog) -> Bool {
        let freedive = isFreedive(log)
        switch toggle {
        case .mode, .date, .duration, .diveNumber:
            return true
        case .location:
            return log.location?.isEmpty == false
        case .avgDepth:
            return !freedive && log.avgDepth > 0.05
        case .gas, .algorithm:
            return !freedive
        case .sac:
            return !freedive && log.avgSAC > DiveLogGasDisplay.unknownSACCeiling
        case .pressure:
            // '모름'(센티넬 ≤ 1 bar)은 그리지 않는다 — 다이버가 적은 0 bar는 판독값이다(DiveLogGasDisplay와 같은 경계).
            return !freedive && log.startBar > 1
                && DiveLogGasDisplay.endBarIsKnown(endBar: log.endBar, userEntered: log.pressureUserEntered == true)
        case .noFly:
            guard !freedive, let noFly = log.noFlyUntil else { return false }
            return noFly > log.date
        }
    }

    /// 시트에 보일 토글 — 메타 / 메인 / 부가 세 묶음, 빈 묶음은 뺀다.
    static func toggleGroups(for log: DiveLog) -> [[ShareCardToggle]] {
        let groups: [[ShareCardToggle]] = [[.mode, .date, .location],
                                           [.duration, .avgDepth],
                                           [.gas, .sac, .pressure, .algorithm, .diveNumber, .noFly]]
        return groups.map { $0.filter { canRender($0, for: log) } }.filter { !$0.isEmpty }
    }

    /// 다이버가 SPG 값을 입력하지 않은 압력은 추정치다 — 라벨이 헤지를 맡는다.
    static func pressureIsEstimated(_ log: DiveLog) -> Bool { log.pressureUserEntered != true }
    static func pressureLabelKey(for log: DiveLog) -> String {
        pressureIsEstimated(log) ? "share.pressure_est" : "share.pressure"
    }

    /// 수온 칸 아래 풀폭 각주 — 출처 미영속 헤지(조건 4).
    static var temperatureFootnote: String {
        "log.water_temp".localized + " · " + "provenance.temp_source_note".localized
    }

    /// 토글 없이 항상 그려지는 것(카드 본문과 같은 판정): 그래프(있을 때) · 대표값 · 수온 · 프리다이브 종목 태그.
    static func alwaysShownKeys(for log: DiveLog) -> [String] {
        var keys: [String] = []
        switch ShareCardProfileSource.resolve(log) {
        case .scuba: keys.append("log.dive_profile")
        case .freediveDive: keys.append("freedive.profile.title")
        case .none: break
        }
        if let hero = LogHeadline.resolve(log).titleKey { keys.append(hero) }
        keys.append("log.water_temp")
        if isFreedive(log), let tag = log.freediveDiscipline, !tag.isEmpty {
            keys.append("share.freedive_discipline")
        }
        return keys
    }

    /// '항상 표시' 문구 — 목록은 앱 언어의 ListFormatter로 잇는다("A, B 및 C").
    static func alwaysShownText(for log: DiveLog, locale: Locale = ShareCardText.appLocale) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        let items = alwaysShownKeys(for: log).map(\.localized)
        let list = formatter.string(from: items) ?? items.joined(separator: ", ")
        return String(format: "share.preview.always_shown_fmt".localized, list)
    }
}

// MARK: - Depth Profile Shapes

private struct DepthProfileLine: Shape {
    let points: [ShareCardDepthProfile.Point]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let pts = ShareCardDepthProfile.cgPoints(points, in: rect)
        guard let first = pts.first, pts.count > 1 else { return path }
        path.move(to: first)
        for p in pts.dropFirst() {
            path.addLine(to: p)
        }
        return path
    }
}

private struct DepthProfileArea: Shape {
    let points: [ShareCardDepthProfile.Point]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let pts = ShareCardDepthProfile.cgPoints(points, in: rect)
        guard let first = pts.first, let last = pts.last, pts.count > 1 else { return path }
        // 수면에서 첫 점의 시각으로 내려가 곡선을 따라간 뒤, 마지막 점의 시각에서 수면으로 닫는다.
        // v2.0.1: 종전에는 x 0 / rect.width에서 닫았다 — 곡선이 오른쪽 끝에 닿지 않으면 없는 상승이 사선으로 그려진다.
        path.move(to: CGPoint(x: first.x, y: 0))
        for p in pts {
            path.addLine(to: p)
        }
        path.addLine(to: CGPoint(x: last.x, y: 0))
        path.closeSubpath()
        return path
    }
}

/// 5m 간격 수평 grid
private struct DepthGrid: Shape {
    let maxDepth: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let interval: Double = maxDepth > 30 ? 10 : 5
        var d: Double = interval
        while d < maxDepth {
            let y = rect.height * CGFloat(d / maxDepth)
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
            d += interval
        }
        return path
    }
}

// MARK: - Image Rendering Helper

extension DiveLogShareCard {
    /// 1080×1350 UIImage로 렌더링 (Instagram 4:5 친화)
    /// autoreleasepool로 ImageRenderer 큰 비트맵(2160×2700 ≈ 23MB) 메모리 누적 방지
    @MainActor
    static func renderImage(for log: DiveLog, options: ShareCardOptions = .default) -> UIImage? {
        autoreleasepool {
            let card = DiveLogShareCard(log: log,
                                         size: CGSize(width: 1080, height: 1350),
                                         hasBackgroundImage: false,
                                         options: options)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2  // 2160×2700 (Retina)
            return renderer.uiImage
        }
    }

    /// 사진 워터마크 합성용 — 사진과 동일 크기/비율의 투명 오버레이
    @MainActor
    static func renderOverlay(for log: DiveLog, size: CGSize, scale: CGFloat,
                              options: ShareCardOptions = .persistedUnits) -> UIImage? {
        autoreleasepool {
            let card = DiveLogShareCard(log: log, size: size, hasBackgroundImage: true, options: options)
            let renderer = ImageRenderer(content: card)
            renderer.scale = scale
            renderer.isOpaque = false
            return renderer.uiImage
        }
    }
}

#endif
