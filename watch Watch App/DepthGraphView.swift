import SwiftUI

#if os(watchOS)

// MARK: - Depth Graph View (Compact Line Chart)

struct DepthGraphView: View {
    let samples: [DepthSampleRecord]
    let maxDepth: Double
    /// v2.1 (2026-09-22, 전체 점검): 샘플이 없을 때의 문구 — 보존 정리된 로그는 'iPhone에 보관'을 말한다
    ///   ('수심 데이터 없음'은 정리가 로그를 지웠다고 읽혔다. 정리 대상은 경로가 iPhone에 도달한 로그뿐이다).
    var emptyText: String = "log.no_depth_data".localized

    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC, 꺼지면 종전 브랜드 시안.
    private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }
    private let cardBg = DiveColors.v5Card
    private let labelColor = DiveColors.v5LabelGray

    /// 최대 수심 라벨 — 사용자 단위 반영(피트/미터).
    private var maxDepthLabel: String {
        let s = WatchSettingsManager.shared.settings
        return Self.maxDepthLabel(maxDepthMeters: maxDepth, unit: s.depthUnit)
    }

    /// 헤더 제목과 대표 수치 사이 간격 — 제목이 쓰는 폭 = 카드 내부 폭 − 수치 − 이 간격(폭 테스트는 없다 — 값은 fixedSize이고 제목만 줄어든다).
    static let headerSpacing: CGFloat = 8

    /// v2.1 (2026-09-22, 전체 점검): 접두어가 영어 리터럴 "Max "였다 — es/ja/pl/pt-BR/ru/tr/zh에서 이 페이지의
    ///   대표 수치 앞에 영어가 붙었다. 이미 14개 로케일에 있는 label.max(MÁX/最大/MAKS./МАКС…)를 쓴다.
    static func maxDepthLabel(maxDepthMeters: Double, unit: DepthUnit) -> String {
        let v = unit == .feet ? UnitConversion.depthInFeet(fromMeters: maxDepthMeters) : maxDepthMeters
        // v1.1.7: 로케일 소수 구분자 통일(위 로그 상세와 동일 이유).
        let digits = unit == .feet ? 0 : 1
        return "label.max".localized + " " + UnitConversion.decimal(v, fractionDigits: digits) + unit.symbol
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.v5CardPadding) {
            // Header
            // v2.1: 대표 수치는 fixedSize — 긴 제목(pt-BR 'PERFIL DE PROFUNDIDADE')이 있어도 수치가 줄바꿈되거나
            //   잘리지 않고, 제목이 두 줄로 양보한다.
            HStack(alignment: .firstTextBaseline, spacing: Self.headerSpacing) {
                Text("label.depth_profile".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(labelColor)
                    .tracking(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(maxDepthLabel)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(brandCyan)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }

            // Graph
            if samples.count >= 2 {
                GeometryReader { geo in
                    depthChart(in: geo.size)
                }
                .frame(height: 80)
            } else {
                Text(emptyText)
                    .font(DiveTypography.Watch.caption)
                    .foregroundColor(labelColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }

            // Time axis labels — 그래프가 있을 때만(샘플 1개면 '0:00 … 0:00'만 남았다).
            if samples.count >= 2, let first = samples.first, let last = samples.last {
                HStack {
                    Text(formatTime(first.timestamp))
                        .font(DiveTypography.Watch.micro)
                        .foregroundColor(labelColor)
                        .monospacedDigit()
                    Spacer()
                    Text(formatTime(last.timestamp))
                        .font(DiveTypography.Watch.micro)
                        .foregroundColor(labelColor)
                        .monospacedDigit()
                }
            }
        }
        .padding(DiveSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DiveSpacing.v5CardRadius)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: DiveSpacing.v5CardRadius)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }

    // MARK: - Chart Drawing

    private func depthChart(in size: CGSize) -> some View {
        let maxD = max(maxDepth, 1.0)
        let totalTime = (samples.last?.timestamp ?? 1) - (samples.first?.timestamp ?? 0)
        guard totalTime > 0 else { return AnyView(EmptyView()) }

        let startTime = samples.first?.timestamp ?? 0

        return AnyView(
            ZStack {
                // Depth grid lines
                ForEach([0.25, 0.5, 0.75], id: \.self) { fraction in
                    Path { path in
                        let y = size.height * fraction
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    .stroke(Color(white: 0.15), lineWidth: 0.5)
                }

                // Filled area
                Path { path in
                    for (i, sample) in samples.enumerated() {
                        let x = CGFloat(sample.timestamp - startTime) / CGFloat(totalTime) * size.width
                        let y = CGFloat(sample.depth / maxD) * size.height
                        if i == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    // Close the area
                    if let last = samples.last {
                        let lastX = CGFloat(last.timestamp - startTime) / CGFloat(totalTime) * size.width
                        path.addLine(to: CGPoint(x: lastX, y: 0))
                    }
                    if let first = samples.first {
                        let firstX = CGFloat(first.timestamp - startTime) / CGFloat(totalTime) * size.width
                        path.addLine(to: CGPoint(x: firstX, y: 0))
                    }
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [brandCyan.opacity(0.3), brandCyan.opacity(0.05)]),
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )

                // Depth line
                Path { path in
                    for (i, sample) in samples.enumerated() {
                        let x = CGFloat(sample.timestamp - startTime) / CGFloat(totalTime) * size.width
                        let y = CGFloat(sample.depth / maxD) * size.height
                        if i == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(brandCyan, lineWidth: 1.5)

                // Max depth marker
                if let maxSample = samples.max(by: { $0.depth < $1.depth }) {
                    let mx = CGFloat(maxSample.timestamp - startTime) / CGFloat(totalTime) * size.width
                    let my = CGFloat(maxSample.depth / maxD) * size.height
                    Circle()
                        .fill(DiveColors.maxDepth)
                        .frame(width: 5, height: 5)
                        .position(x: mx, y: my)
                }
            }
        )
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return "\(m):\(String(format: "%02d", s))"
    }
}

#endif
