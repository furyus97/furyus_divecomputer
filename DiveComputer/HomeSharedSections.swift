//
//  HomeSharedSections.swift
//  DiveComputer
//
//  v2.1 (2026-09, 리뉴얼 parity): 레거시 홈(ImprovedHomeView)에만 있던 '점수 추세'와 '다이빙 위치 지도'를
//  독립 뷰로 옮겼다 — 리뉴얼 Today(TodayView)가 같은 섹션을 그대로 쓴다.
//
//  Release에서 리뉴얼 IA(UIRenewal.phase2TodayIA)를 켜면 홈이 Today로 바뀌는데, Today에는 이 두 섹션이
//  없어서 업데이트한 사용자에게서 기능이 조용히 사라질 뻔했다. 제안서 C-1 와이어프레임에는 두 섹션이
//  없지만, B-1 결정표(유지/이동/제거)에 '제거'로 적힌 적도 없다 — 뺀다는 결정 없이 빠진 것이다.
//  Today에 계속 둘지, 다른 화면으로 옮길지는 오너 결정이고, 그 전까지는 잃는 기능이 없는 쪽을 기본으로 한다.
//  코드는 ImprovedHomeView의 것을 그대로 옮긴 것이다(표시 조건·포맷·접근성 라벨 불변) — 두 화면이
//  서로 다른 사본을 갖지 않게 여기 한 곳에만 둔다.
//

#if os(iOS)
import SwiftUI
import MapKit
import Charts

// MARK: - 점수 추세

/// 최근 실측 리포트 10건의 점수 추이. 합성 리포트는 DiveReportPolicy가 걸러낸다.
struct HomeScoreTrendSection: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    /// 표시 조건 — 실측(점수 산정 대상) 리포트가 3건 이상일 때만. 두 홈 화면이 같은 조건을 쓴다.
    static func isVisible(_ reports: [DiveReport]) -> Bool {
        DiveReportPolicy.scoringReports(reports).count >= 3
    }

    var body: some View {
        // P1 재검증: 트렌드는 실측 리포트만(합성 제외 — DiveReportPolicy).
        // 리뷰 반영(2026-09-22): 저장 순서가 아니라 다이브 날짜순으로 — 배열은 이제 삽입·로드·머지에서 날짜순이지만, 차트는 마지막
        //   원소를 '최신'으로 읽으므로 자기 입력을 직접 정렬해 둔다(DiveReportPolicy.byDiveDateDescending).
        let recentReports = Array(DiveReportPolicy.scoringReports(Array(DiveReportPolicy.byDiveDateDescending(viewModel.diveReports).prefix(20))).prefix(10).reversed())
        let avgScore = viewModel.averageScore(last: 10)
        let trend = viewModel.scoreTrend(last: 10)
        // v1.1.7 (2026-09, 출시 감사): "%+.1f"는 항상 마침표를 찍는다. 소수 구분자가 쉼표인
        //   로케일(de/fr/ru 등)에서 "+2.3"은 오표기다. 부호는 직접 붙이고 숫자만 로케일 포맷터에 맡긴다.
        let trendSignedText = "\(trend < 0 ? "-" : "+")\(UnitConversion.decimal(abs(trend), fractionDigits: 1))"

        return VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            // Header
            HStack {
                SectionHeader(icon: "chart.line.uptrend.xyaxis", title: "home.trend_header".localized)
                Spacer()
                HStack(spacing: DiveSpacing.sm) {
                    Text(String(format: "%.0f", avgScore))
                        .font(DiveTypography.Phone.label)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    HStack(spacing: DiveSpacing.xxs) {
                        Image(systemName: trend >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.caption2)
                        Text(trendSignedText)
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                    }
                    // Datum(datumSurfaces, 오너 §1.3): 점수 추세는 안전 판정이 아니다 — 화살표 글리프와 부호가 방향을 말하고 색은 중립.
                    .foregroundColor(UIRenewal.datumSurfaces ? DiveColors.iphoneLabelSecondary
                                     : (trend >= 0 ? DiveColors.statEmerald : DiveColors.statRose))
                }
                // P2 VoiceOver: 평균 점수 + 추세를 단일 요소로 결합
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("report.trend.avg_score".localized))
                .accessibilityValue(Text(String(format: "%.0f", avgScore) + ", " + "report.trend.trend".localized + " " + trendSignedText))
            }

            // Mini chart area
            trendChart(reports: recentReports)
        }
        .glassCard()
        // v1.1.4 (2026-06 디톡스 보정): 섹션 장식 accent line 제거 — cardAccent는 hero/no-fly 같은
        //   핵심 상태 카드에만. 추세 숫자의 emerald/rose(상승/하락)는 상태 의미라 유지.
    }

    // v1.1.4 (2026-07 프리미엄 리디자인): 막대차트 → Apple Health 스타일 area/gradient 라인차트.
    //   점수 추이를 부드러운 곡선 + 그라데이션 면적으로 — 최근 다이브는 강조 포인트. 같은 날 복수 다이빙은
    //   인덱스 기반 균등 배치(Apple Health "최근 N개" 톤)로 x-충돌 없이 표현하고, 접근성은 데이터포인트별 유지.
    private func trendChart(reports: [DiveReport]) -> some View {
        let chartAvgScore = reports.isEmpty
            ? 0
            : Int((Double(reports.map(\.diveScore).reduce(0, +)) / Double(reports.count)).rounded())
        // reports는 호출부에서 시간 오름차순(reversed)으로 전달 → 마지막 요소가 최신 다이빙
        let latestScore = reports.last?.diveScore ?? 0
        let points = Array(reports.enumerated())   // (index, report) — 균등 x 배치
        let latestColor = DiveColors.scoreColor(for: latestScore)
        let areaGradient = LinearGradient(
            colors: [DiveColors.statCyan.opacity(0.28), DiveColors.statCyan.opacity(0.02)],
            startPoint: .top, endPoint: .bottom
        )

        return VStack(spacing: DiveSpacing.sm) {
            Chart {
                ForEach(points, id: \.element.id) { idx, report in
                    AreaMark(
                        x: .value("index", idx),
                        y: .value("score", report.diveScore)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(areaGradient)

                    LineMark(
                        x: .value("index", idx),
                        y: .value("score", report.diveScore)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(DiveColors.statCyan)
                }
                // 최근 다이브 강조 포인트 (점수 색)
                if let last = points.last {
                    PointMark(
                        x: .value("index", last.offset),
                        y: .value("score", last.element.diveScore)
                    )
                    .symbolSize(70)
                    .foregroundStyle(latestColor)
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: -0.3...(Double(max(points.count - 1, 1)) + 0.3))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { _ in
                    AxisGridLine().foregroundStyle(DiveColors.chartGrid)
                }
            }
            .frame(height: 120)

            // 기간 라벨 — 처음/마지막 날짜(Apple Health 미니차트 톤)
            if let first = reports.first, let last = reports.last {
                HStack {
                    // 2.2 (lane timezone): 짝 로그의 현지 날짜
                    Text(DiveLocalTime.monthDay(first.diveDate, in: viewModel.displayTimeZone(for: first)))
                    Spacer()
                    Text(DiveLocalTime.monthDay(last.diveDate, in: viewModel.displayTimeZone(for: last)))
                }
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
        }
        // 차트 요약 + 데이터포인트별 VoiceOver 유지
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("a11y.trend_chart".localized))
        .accessibilityValue(Text(String(format: "a11y.trend_chart_value".localized, reports.count, chartAvgScore, latestScore)))
    }
}

// MARK: - 통계 카드 보조 행

/// 통계 카드 아래쪽의 한 줄 지표(아이콘 · 라벨 · 값) — 레거시 홈 `secondaryStatRow`와 같은 모양.
/// 값은 호출부가 이미 단위·로케일 포맷을 끝낸 문자열로 넘긴다.
struct HomeSecondaryStatRow: View {
    let icon: String
    let label: String
    let value: String

    /// 아이콘 박스 폭 — 행들의 라벨 시작선을 맞춘다(레거시 HomeLayout.iconBox와 같은 값).
    static let iconBox: CGFloat = 24
    /// 행 사이 구분선의 리딩 인셋 — 라벨 시작선(카드 패딩 + 아이콘 + 간격)에 정렬.
    static let dividerInset: CGFloat = DiveSpacing.lg + iconBox + DiveSpacing.md

    var body: some View {
        HStack(spacing: DiveSpacing.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(width: Self.iconBox)
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer(minLength: DiveSpacing.sm)
            Text(value)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
                .fixedSize()              // 값은 줄지 않는다 — 폭이 모자라면 라벨이 두 줄이 된다(잘림 금지)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }
}

// MARK: - 다이빙 위치 지도

/// Map location item
struct DiveMapLocationItem: Identifiable {
    let id: UUID
    let coordinate: CLLocationCoordinate2D
    let depth: Double
    let temp: Double?
    let date: Date
}

/// 입수 좌표가 기록된 다이빙을 지도에 찍는다.
struct HomeDiveMapSection: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    /// 입수 좌표(entryPoint)가 있는 로그만. 표시 조건(`hasLocations`)과 핀이 같은 목록을 쓴다.
    static func locations(from logs: [DiveLog]) -> [DiveMapLocationItem] {
        logs.compactMap { log in
            if let entry = log.entryPoint {
                return DiveMapLocationItem(
                    id: log.id,
                    coordinate: CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude),
                    depth: log.maxDepth,
                    temp: log.waterTempAvg,
                    date: log.date
                )
            }
            return nil
        }
    }

    static func hasLocations(_ logs: [DiveLog]) -> Bool {
        logs.contains { $0.entryPoint != nil }
    }

    private var diveMapLocations: [DiveMapLocationItem] { Self.locations(from: viewModel.logs) }

    private var isFahrenheit: Bool { viewModel.settings.temperatureUnit == .fahrenheit }
    private var tempUnitLabel: String { isFahrenheit ? "°F" : "°C" }

    private var mapRegion: MKCoordinateRegion {
        // 가장 최근 다이브 위치를 중심으로 (여러 다이브의 바운딩박스 중심이 아니라 — 실제 다이브 지점을 보여줌)
        if let latest = Self.latestLocation(in: diveMapLocations) {
            return MKCoordinateRegion(center: latest.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08))
        }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 33.5, longitude: 126.5), span: MKCoordinateSpan(latitudeDelta: 5, longitudeDelta: 5))
    }

    /// 지도 중심이 되는 '가장 최근 다이브 위치'.
    static func latestLocation(in locations: [DiveMapLocationItem]) -> DiveMapLocationItem? {
        locations.max(by: { $0.date < $1.date })
    }

    /// v2.1 (2026-09-22, 전체 점검): 지도의 정체성 — 가장 최근 위치(로그 id + 좌표)가 바뀌면 값이 바뀐다.
    ///   `Map(initialPosition:)`은 지도가 처음 생길 때 한 번만 읽힌다. Today 탭은 계속 살아 있으므로, 앱이 켜진 채 새 사이트의
    ///   다이빙이 워치에서 도착해도 지도는 이전 사이트를 계속 보여 줬고 새 핀은 화면 밖에 있었다. 이 값을 `.id`로 걸어
    ///   최근 위치가 바뀔 때만 지도를 새로 만든다 — 탭 전환이나 다른 로그 도착으로는 사용자가 옮겨 둔 화면이 초기화되지 않는다.
    static func recenterKey(for locations: [DiveMapLocationItem]) -> String {
        guard let latest = latestLocation(in: locations) else { return "none" }
        return "\(latest.id.uuidString)|\(latest.coordinate.latitude)|\(latest.coordinate.longitude)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "map.fill", title: "home.dive_locations".localized)

            Map(initialPosition: .region(mapRegion)) {
                ForEach(diveMapLocations) { location in
                    Annotation("", coordinate: location.coordinate) {
                        VStack(spacing: DiveSpacing.xxs) {
                            if let temp = location.temp {
                                // v2.1 (2026-09-22, 전체 점검): 흰 글자 + statAmber 바탕을 버리고 아래 수심 칩과 같은 중립 불투명 칩으로.
                                //   statAmber는 이 화면에서 무비행 경고·워치 미준비·동기화 오프라인을 뜻하는 주의색이다 — 상태가 아닌
                                //   고정 데이터 라벨이 그 색을 입으면 경고의 의미가 흐려진다(의미색은 상태 조건 뒤에서만). 게다가 다크 모드의
                                //   #FFB224 위 흰 글자는 대비 ≈1.8:1로 읽히지 않았다. iphoneCard + iphoneLabelPrimary는 양 모드 ≈17:1.
                                Text("\(Int((isFahrenheit ? UnitConversion.celsiusToFahrenheit(temp) : temp).rounded()))\(tempUnitLabel)")
                                    .font(DiveTypography.Phone.microLabel)
                                    .monospacedDigit()
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                    .padding(.horizontal, DiveSpacing.xs)
                                    .padding(.vertical, DiveSpacing.xxs)
                                    .background(DiveColors.iphoneCard, in: RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))
                            }
                            ZStack {
                                Circle()
                                    .fill(DiveColors.statCyan)
                                    .frame(width: 30, height: 30)
                                Image(systemName: "figure.pool.swim")
                                    .font(.caption)
                                    .foregroundColor(.white)
                            }
                            // Phase 1 (Pressure Slate): material → 불투명 카드 칩. 지도 타일 위 스크림을
                            //   유지해야 하므로 반투명 elevated가 아닌 양 모드 불투명 iphoneCard 사용
                            //   (라이트=흰 칩, 다크=#0B1B26) — 밝은 해안 타일 위 워시아웃 방지.
                            Text(UnitConversion.formatDepth(location.depth, unit: viewModel.settings.depthUnit, fractionDigits: 0))
                                .font(DiveTypography.Phone.microLabel)
                                .monospacedDigit()
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                                .padding(.horizontal, DiveSpacing.xs)
                                .padding(.vertical, DiveSpacing.xxs)
                                .background(DiveColors.iphoneCard, in: RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))
                        }
                    }
                }
            }
            .id(Self.recenterKey(for: diveMapLocations))   // 최근 위치가 바뀌면 그 위치로 다시 맞춘다(recenterKey 주석)
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
            // v1.1.4 (2026-07 실기기 피드백): 지도 위 '총 다이빙·사이트·최근 위치' 오버레이가 핀(수온·수심)과 겹쳐
            //   지저분 → 제거하고 지도만 표시(핀이 실제 위치·데이터를 이미 전달). 오버레이 헬퍼도 함께 삭제.
        }
    }
}
#endif
