//
//  DiveDesignSystem.swift
//  DiveComputer
//
//  Garmin/Suunto-style Design System
//  Shared between Watch and iPhone targets
//

import SwiftUI

// MARK: - Color Palette

struct DiveColors {
    // === Backgrounds ===
    static let background = Color.black
    static let surfaceCard = Color(white: 0.09)               // #171717
    static let surfaceElevated = Color(white: 0.13)            // #212121
    static let divider = Color(white: 0.22)                    // #383838

    // === Depth Zone Colors ===
    static let shallowMint = Color(red: 0.0, green: 1.0, blue: 0.8)    // #00FFCC  Mint (0-6m)

    // === Primary Data Colors (each metric = ONE consistent color) ===
    // Phase 1 (Pressure Slate): cyan 계열 → Pressure Cyan #16C7D9 통일.
    //   maxDepth/temperature/heartRate/compass/shallowMint는 수중 화면 정보색 재판정이 필요해
    //   Phase 4(VNext 렌더러)에서 처리 — Phase 1은 안전 시맨틱·액센트만 재지정 (레이아웃 불가침).
    // 2.3 Datum (§1.1): Pressure Cyan 액센트 토큰(depth · surfaceInterval · ascent)은 플래그가 켜지면 보드 블루 #4BA3EC.
    //   꺼져 있으면 종전 값 그대로. 다이브 보드 페이지 0–4는 이 토큰들을 쓰지 않는다.
    static var depth: Color { DatumWatchPalette.accent(legacy: pressureCyan) }   // #16C7D9  Pressure Cyan
    static let time = Color.white
    static let maxDepth = Color(red: 1.0, green: 0.60, blue: 0.0)       // #FF9900  Orange (Phase 4 재판정)
    static let temperature = Color(red: 0.35, green: 0.75, blue: 1.0)   // #59BFFF  Light blue (Phase 4 재판정)
    static let heartRate = Color(red: 1.0, green: 0.30, blue: 0.30)     // #FF4D4D  Red (Phase 4 재판정 — 정상 HR에 위험색 금지)
    static let compass = Color(red: 1.0, green: 0.30, blue: 0.30)       // #FF4D4D  Red (North — 계기 관례 유지)
    static var surfaceInterval: Color { DatumWatchPalette.accent(legacy: pressureCyan) }  // #16C7D9


    // === NDL Status Colors === (Pressure Slate: clear/caution/critical)
    static let ndlSafe = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)     // #42D384  Clearance Green
    static let ndlWarning = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)  // #FFB224  Stop Amber
    static let ndlDanger = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)   // #FF5156  Critical Coral

    // === Alert / Status === (단일 의미: red=critical, amber=caution/stop, green=clear, cyan=current)
    static let deco = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)        // #FF5156
    static let safetyStop = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)  // #FFB224
    static var ascent: Color { DatumWatchPalette.accent(legacy: pressureCyan) }      // #16C7D9
    static let ascentDanger = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0) // #FF5156
    static let safe = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)        // #42D384

    // === Tissue Loading === (clear/caution/critical 3단)
    static let tissueLoaded = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)
    static let tissueMid = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)
    static let tissueDeco = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)

    // === Labels ===
    static let labelPrimary = Color(white: 0.95)
    static let labelSecondary = Color(white: 0.55)
    static let labelTertiary = Color(white: 0.35)

    // === iPhone-specific dark dashboard ===
    static let iPhoneBackground = Color(red: 0.04, green: 0.04, blue: 0.06)  // #0A0A0F
    static let iPhoneCard = Color(red: 0.10, green: 0.10, blue: 0.13)        // #1A1A21
    static let iPhoneCardBorder = Color(white: 0.18)                           // #2E2E2E

    // === Figma Accent Colors ===
    // Phase 1 (Pressure Slate): 값만 슬레이트 팔레트로 재지정(호출부 불변).
    //   yellow/orange는 caution 단일 톤(Stop Amber)으로 통합 — amber = caution/stop 단일 의미.
    /// #16C7D9 — primary accent(보드 밖 표면: 런처 밖 설정·온보딩·가스 선택·요약·로그 등).
    /// 2.3 Datum (오너 결정 2026-09-27 §1.1): iPhone·Watch 공통 액센트는 보드 블루 #4BA3EC 하나다. 플래그가 켜지면
    ///   이 토큰이 보드 블루를 돌려준다(호출부 불변). 꺼져 있으면 종전 Pressure Cyan 그대로(§1.10). 다이브 보드 페이지 0–4는
    ///   이 토큰을 쓰지 않는다(v5Reference* 전용) — 보드 픽셀은 플래그와 무관하다.
    static var figmaCyan: Color { DatumWatchPalette.accent(legacy: pressureCyan) }
    /// 2.1까지의 액센트 원값 — Pressure Cyan #16C7D9.
    static let pressureCyan = Color(red: DatumWatchPalette.pressureCyanRGB.r,
                                    green: DatumWatchPalette.pressureCyanRGB.g,
                                    blue: DatumWatchPalette.pressureCyanRGB.b)
    static let figmaYellow = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0) // #FFB224 — safety/warning
    static let figmaGreen = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)  // #42D384 — safe/NDL
    static let figmaOrange = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0) // #FFB224 — max depth (Phase 4에서 정보색 분리 재판정)
    static let figmaRed = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)    // #FF5156 — danger/HR

    // === Card Backgrounds ===
    static let cardBackground = Color(white: 0.07)                             // gray-900 equivalent
    static let cardBorderCyan = Color(red: 0x0C/255.0, green: 0x6E/255.0, blue: 0x78/255.0)   // deep pressure cyan
    static let cardBorderOrange = Color(red: 0x8F/255.0, green: 0x64/255.0, blue: 0x14/255.0) // deep stop amber
    static let cardBorderRed = Color(red: 0x8F/255.0, green: 0x2E/255.0, blue: 0x31/255.0)    // deep critical coral
    static let cardBorderGray = Color(white: 0.30)                             // gray-700

    // === Depth Color (constant — safety signals use separate colors) ===
    static func depthColor(for depth: Double) -> Color {
        return figmaCyan
    }

    // === NDL Color ===
    // v1.1.5 (2026-07): 임계값을 DiveThresholds 단일 소스로 이관 — 클래식/V5 색 기준 통일(20/10).
    //   기존 클래식 거동 보존: 안전 ≥20, 경고 10–19, 위험 ≤9.
    static func ndlColor(for ndl: Int) -> Color {
        if ndl < DiveThresholds.ndlColorDangerMinutes { return DiveColors.ndlDanger }
        if ndl < DiveThresholds.ndlColorWarnMinutes  { return DiveColors.ndlWarning }
        return DiveColors.ndlSafe
    }

    // === Tissue Loading Color ===
    static func tissueColor(for loading: Double) -> Color {
        switch loading {
        case ..<0.6:    return DiveColors.tissueLoaded
        case 0.6..<0.85: return DiveColors.tissueMid
        default:        return DiveColors.tissueDeco
        }
    }

    // === Ascent Rate Color ===
    static func ascentColor(for rate: Double) -> Color {
        let absRate = abs(rate * 60) // m/min
        switch absRate {
        case ..<9:    return DiveColors.ascent
        case 9..<15:  return DiveColors.ndlWarning
        default:      return DiveColors.ascentDanger
        }
    }
}

// MARK: - Typography Scale

struct DiveTypography {

    // === Watch Fonts (Apple Watch Ultra 49mm — Figma v2 410×502px-aligned) ===
    struct Watch {
        /// Main depth display: 64pt black monospaced (Figma v2 110px hero)
        static let heroValue: Font = .system(size: 64, weight: .black, design: .monospaced)
        /// Safety stop / surface timer: 48pt black monospaced (Figma v2 90px)
        static let megaValue: Font = .system(size: 48, weight: .black, design: .monospaced)
        /// Footer values (NDL, MAX, TEMP): 24pt black monospaced (Figma v2 text-3xl)
        static let primaryValue: Font = .system(size: 24, weight: .black, design: .monospaced)
        /// Grid card values: 18pt black monospaced (Figma v2 text-4xl stat cards)
        static let secondaryValue: Font = .system(size: 18, weight: .black, design: .monospaced)
        /// Units next to values ("M", "°C"): 12pt bold
        static let unit: Font = .system(size: 12, weight: .bold)
        /// Labels ("NDL", "MAX DEPTH"): 10pt bold, tracking widest
        static let label: Font = .system(size: 10, weight: .bold)
        /// Status bar (time, heart rate): 10pt bold monospaced (Figma v2 text-sm)
        static let statusBar: Font = .system(size: 10, weight: .bold, design: .monospaced)
        /// Captions: 10pt semibold
        static let caption: Font = .system(size: 10, weight: .semibold)
        /// Smallest readable: 9pt medium
        static let micro: Font = .system(size: 9, weight: .medium)
        /// Section title: 14pt black (Figma v2 text-base)
        static let sectionTitle: Font = .system(size: 14, weight: .black)
        /// Button text: 14pt black
        static let buttonText: Font = .system(size: 14, weight: .black)
        /// Compass bearing: 48pt black monospaced (Figma v2 120px)
        static let compassBearing: Font = .system(size: 48, weight: .black, design: .monospaced)
        /// Compass cardinal: 22pt black (Figma v2 text-5xl)
        static let compassCardinal: Font = .system(size: 22, weight: .black)
    }

    // === iPhone Fonts ===
    struct Phone {
        /// Hero numbers: 48pt bold monospaced
        static let heroValue: Font = .system(size: 48, weight: .bold, design: .monospaced)
        /// Primary stat values: 32pt bold monospaced
        static let primaryValue: Font = .system(size: 32, weight: .bold, design: .monospaced)
        /// Secondary values: 24pt bold monospaced
        static let secondaryValue: Font = .system(size: 24, weight: .bold, design: .monospaced)
        /// Section titles: 18pt bold
        static let sectionTitle: Font = .system(size: 18, weight: .bold)
        /// Card titles: 16pt semibold
        static let cardTitle: Font = .system(size: 16, weight: .semibold)
        /// Body text: 15pt regular
        static let body: Font = .system(size: 15, weight: .regular)
        /// Labels: 13pt semibold
        static let label: Font = .system(size: 13, weight: .semibold)
        /// Captions: 12pt medium
        static let caption: Font = .system(size: 12, weight: .medium)
    }
}

// MARK: - Spacing Scale

struct DiveSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

// MARK: - Reusable Components

/// NDL Progress Bar (horizontal, color-coded)
struct NDLProgressBar: View {
    let ndl: Int
    let maxNDL: Int

    var body: some View {
        GeometryReader { geo in
            // NDL이 ∞(99 이상)이면 바를 비움 (배경만 표시)
            // 유한값이면 남은 비율로 표시 (NDL 40/99 → 40% 채움)
            let fraction: Double = {
                if ndl >= 99 || maxNDL <= 0 { return 0.0 }
                return min(Double(ndl) / Double(maxNDL), 1.0)
            }()
            let barColor = DiveColors.ndlColor(for: ndl)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(DiveColors.surfaceElevated)

                if fraction > 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColor)
                        .frame(width: max(0, geo.size.width * CGFloat(fraction)))
                }
            }
        }
        .frame(height: 4)
        .clipped()
    }
}

/// Tissue Loading Bar Chart (16 compartments)
struct TissueBarChart: View {
    let tissuesPN2: [Double]
    let ambient: Double    // ambient pressure in bar
    let coefficientsA: [Double]
    let coefficientsB: [Double]

    var body: some View {
        GeometryReader { geo in
            let count = min(tissuesPN2.count, coefficientsA.count, coefficientsB.count, 16)
            let barSpacing: CGFloat = 2
            let barWidth = count > 0 ? (geo.size.width - barSpacing * CGFloat(count - 1)) / CGFloat(count) : 0

            HStack(alignment: .bottom, spacing: barSpacing) {
                ForEach(0..<count, id: \.self) { i in
                    // v1.1.6: 표면 M-value = a + 1/b (Bühlmann, P_amb=1bar). 기존 Pt*b+a는 비물리량으로 로딩 과대표시.
                    //   (표시 전용 — 알람/NDL/천장에는 미사용. DecoEngine.maxTissueLoading과 동일 정의로 정합.)
                    let mValue = coefficientsA[i] + 1.0 / coefficientsB[i]
                    let loading = mValue > 0 ? min(tissuesPN2[i] / mValue, 1.2) : 0
                    let barHeight = max(geo.size.height * CGFloat(loading), 2)

                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(DiveColors.tissueColor(for: loading))
                        .frame(width: barWidth, height: barHeight)
                }
            }
        }
    }
}

// MARK: - Figma-Style Components

/// Compact stat card for Watch — fits 2×3 grid without clipping
struct FigmaStatCardCompact: View {
    let label: String
    let value: String
    let unit: String
    let valueColor: Color
    let borderColor: Color

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(DiveColors.labelSecondary)
                    .tracking(0.5)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 18, weight: .black, design: .monospaced))
                        .foregroundColor(valueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(valueColor.opacity(0.6))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DiveColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(borderColor, lineWidth: 1.5)
        )
    }
}

/// Figma v2 Info Badge (Ready screen: AIR / GF 30/85 / SCUBA)
struct FigmaInfoBadge: View {
    let text: String
    let textColor: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(textColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(white: 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(white: 0.2), lineWidth: 1)
            )
    }
}

/// Figma-style 3-column bottom stats bar
struct FigmaBottomStats: View {
    let items: [(label: String, value: String, unit: String, color: Color)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(DiveColors.divider)
                        .frame(width: 1, height: 40)
                }

                VStack(spacing: 2) {
                    Text(item.label)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.labelTertiary)
                        .tracking(1)

                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(item.value)
                            .font(DiveTypography.Watch.secondaryValue)
                            .foregroundColor(item.color)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }

                    if !item.unit.isEmpty {
                        Text(item.unit)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(DiveColors.labelTertiary)
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(nil, value: item.value)
            }
        }
    }
}

// MARK: - DiveMode Visual Identity

extension DiveMode {

    /// Primary mode color — card accents, chart lines, badges, depth values
    #if os(iOS)
    var primaryColor: Color {
        switch self {
        case .scuba:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1)
                    : UIColor(red: 0.145, green: 0.388, blue: 0.918, alpha: 1)
            })
        case .freedive:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1.0, green: 0.549, blue: 0.169, alpha: 1)
                    : UIColor(red: 0.831, green: 0.435, blue: 0.067, alpha: 1)
            })
        }
    }
    var accentColor: Color {
        switch self {
        case .scuba:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1)
                    : UIColor(red: 0.114, green: 0.306, blue: 0.831, alpha: 1)
            })
        case .freedive:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1.0, green: 0.667, blue: 0.337, alpha: 1)
                    : UIColor(red: 0.722, green: 0.357, blue: 0.043, alpha: 1)
            })
        }
    }
    #else
    var primaryColor: Color {
        switch self {
        case .scuba:      return Color(red: 0.231, green: 0.510, blue: 0.965)
        case .freedive:   return Color(red: 1.0, green: 0.549, blue: 0.169)
        }
    }
    var accentColor: Color {
        switch self {
        case .scuba:      return Color(red: 0.376, green: 0.647, blue: 0.980)
        case .freedive:   return Color(red: 1.0, green: 0.667, blue: 0.337)
        }
    }
    #endif

    /// SF Symbol icon
    // v1.1.7 (2026-09 감사): 스쿠버 모드 글리프가 두 갈래였다 — 런처·인증게이트·로그북·모드 스위처는
    //   water.waves, 설정·온보딩·로그 상세는 bubbles.and.sparkles.fill. 같은 모드가 화면마다 다른 아이콘으로
    //   보였고, 후자는 이름 그대로 sparkles가 들어간 글리프라 다이브 계기에 어울리지 않았다.
    //   → 이미 다수를 차지하던 water.waves로 통일(프리다이브는 figure.water.fitness로 구분 유지).
    var icon: String {
        switch self {
        case .scuba:      return "water.waves"
        case .freedive:   return "wind"
        }
    }

    var badgeLabel: String {
        switch self {
        case .scuba:      return "SCUBA"
        case .freedive:   return "FREEDIVE"
        }
    }

    var chartGradient: LinearGradient {
        LinearGradient(
            colors: [primaryColor.opacity(0.3), primaryColor.opacity(0.05)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - V5 Design Tokens (v5.0 2026-05-28: 리디자인용)
// 기존 figmaCyan/figmaGreen/figmaYellow/figmaOrange/figmaRed 등은 그대로 유지.
// V5는 새 시안 전용 별도 그룹 — 기존 호출부 영향 없음.

extension DiveColors {
    // Phase 1 (Pressure Slate): V5 액센트도 슬레이트 팔레트로 값 재지정(호출부 불변).
    /// V5 Accent Blue — Pressure Cyan #16C7D9. 보드 페이지 0–4는 쓰지 않는다(수면 화면·온보딩 CTA가 쓴다).
    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC — figmaCyan과 같은 교체.
    static var v5AccentBlue: Color { DatumWatchPalette.accent(legacy: pressureCyan) }
    /// V5 Accent Green — Clearance Green
    static let v5AccentGreen = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)  // #42D384
    /// V5 Accent Orange — Stop Amber (Freedive 모드 식별색은 Phase 4에서 재판정)
    static let v5AccentOrange = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0) // #FFB224
    /// V5 Accent Red — Critical Coral
    static let v5AccentRed = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)    // #FF5156
    /// V5 Card Background
    static let v5Card = Color(red: 0.11, green: 0.11, blue: 0.12)         // #1C1C1E
    /// V5 Label Gray
    /// v5 r (2026-05-29): 휘도 상향(#6B7075→#9AA0A6) — 검은 배경 대비 4.2:1→~6:1(WCAG AA 통과),
    ///   물속/저조도 + AOD(0.6배)에서도 보조 라벨이 사라지지 않도록.
    static let v5LabelGray = Color(red: 0.60, green: 0.63, blue: 0.65)    // #9AA0A6

    // MARK: - v1.1.7 (2026-09) 레퍼런스 보드 팔레트 — 다이브 4페이지(히어로/다이얼/정지/리스트) 전용
    //   오너가 제시한 최종 시안의 색을 그대로 옮긴 것. Pressure Slate 시안(#16C7D9)은 앱 나머지에 유지되고,
    //   이 토큰들은 ScubaMainScreenV2의 계기 페이지에서만 쓴다. 시안에 타일 바탕은 없다(격자 = v5ReferenceRule 헤어라인). 경고/위험색(v5AccentOrange/Red)은 불변 —
    //   상태 색은 여전히 상태 술어 뒤에서만 나타난다(CLAUDE.md "semantic colors are state-only").
    /// v1.1.7 (2026-09): 시안 실측 라벨 파랑은 색상각 ≈205°(#6193B6~#83A4C3, JPEG 크로마 서브샘플링으로
    /// 채도만 깎인 값)이다. 종전 #3F8CFF는 217°로 남색 쪽이라 시안보다 차갑게 보였다 — 색상각을 맞추고
    /// 채도·명도는 수중 가독을 위해 높게 유지한다(검정 대비 7.7:1).
    static let v5ReferenceBlue = Color(red: 0x4B/255.0, green: 0xA3/255.0, blue: 0xEC/255.0)        // #4BA3EC 라벨·레일
    static let v5ReferenceBlueBright = Color(red: 0x7F/255.0, green: 0xC2/255.0, blue: 0xF5/255.0)  // #7FC2F5 레일 현재수심 하이라이트(같은 205° 계열)
    /// v1.1.7 (2026-09, 2차 대조): #92D653 → #94C868. 시안의 큰 NDL 숫자(JPEG 크로마 손실이 적은 영역)는
    /// #95BB6D~#A5BA84로 채도 33~42%의 세이지 계열인데, 종전 토큰은 채도 61%라 나란히 두면 라임/네온으로
    /// 읽혔다. 검정 대비는 여전히 ≈9.6:1.
    static let v5ReferenceGreen = Color(red: 0x94/255.0, green: 0xC8/255.0, blue: 0x68/255.0)       // #94C868 NDL(안전)
    /// 시안의 TTS 값·GAS는 라벨 파랑보다 **밝고 옅은** 하늘색이다(실측 #AFD6F3 / #92BFE0).
    /// 라벨 파랑(#3F8CFF)을 값에 그대로 쓰면 시안보다 어둡고 채도가 높아 보인다.
    static let v5ReferenceBlueLight = Color(red: 0xA8/255.0, green: 0xD4/255.0, blue: 0xF5/255.0)   // #A8D4F5 TTS 값
    /// 가스 라벨(AIR/EAN32) 전용. 시안에서 AIR는 TTS 값보다 **눈에 띄게 어둡다**(실측 #92BFE0, 휘도 167 대
    /// TTS 201). 종전에는 둘이 같은 토큰이라 하단 밴드의 값↔라벨 위계가 평평해졌다.
    static let v5ReferenceGas = Color(red: 0x92/255.0, green: 0xBF/255.0, blue: 0xE0/255.0)         // #92BFE0
    /// 히어로 격자 헤어라인. 시안은 **채워진 타일이 아니라** 검정 위 얇은 선으로 칸을 나눈다
    /// (실측 휘도 ≈ 13/255 = 5%; 시안이 1/1.9 축소 렌더라 실제 의도는 그보다 진하다 → 0.16).
    static let v5ReferenceRule = Color.white.opacity(0.16)
    /// 꺼진 눈금·셰브런 등 '아직/이미 아닌' 표시. v1.1.7 (2026-09, 일관성 점검): 나침반 링은 0.13,
    /// 셰브런은 0.14로 각자 리터럴을 쓰고 있었다 — 같은 의미는 한 토큰으로.
    static let v5ReferenceUnlit = Color.white.opacity(0.14)

    // MARK: - 프리다이빙 시안 팔레트 (v1.1.7, 2026-09)
    //
    // 오너의 FREEDIVING COMPUTER 시안은 **종목마다 고유색**을 쓴다 — 스쿠버가 파랑 하나로 가는 것과 다르다.
    // 실측(JPEG 크로마 손실 보정): DEPTH #4AB7D2 → 시안, DYNAMIC #B6DD79 → 라임, STATIC #D09937 → 앰버.
    // 이 색은 라벨·값·게이지·링에 모두 쓰이며, 그 페이지가 어느 종목인지를 한눈에 알리는 유일한 신호다.
    /// DEPTH(수직) — 시안
    static let fdDepth = Color(red: 0x2C/255.0, green: 0xC3/255.0, blue: 0xE0/255.0)      // #2CC3E0
    /// DYNAMIC(수평) — 라임
    static let fdDynamic = Color(red: 0x93/255.0, green: 0xD8/255.0, blue: 0x4F/255.0)    // #93D84F
    /// STATIC(정지) — 앰버
    static let fdStatic = Color(red: 0xDC/255.0, green: 0xA3/255.0, blue: 0x3A/255.0)     // #DCA33A
    /// 심박은 종목과 무관하게 빨강(시안의 HR ♥).
    static let fdHeart = Color(red: 0xFF/255.0, green: 0x4D/255.0, blue: 0x4D/255.0)      // #FF4D4D
}

extension DiveSpacing {
    /// V5 카드 모서리 반경
    static let v5CardRadius: CGFloat = 10
    /// V5 카드 내부 패딩
    static let v5CardPadding: CGFloat = 6
    /// V5 화면 좌우 여백
    static let v5ScreenPadding: CGFloat = 8
}

// MARK: - Shapes
// v1.1.7 (2026-09 구조 정리): DiveMainView.swift에서 이동(순수 도형, 화면 로직 아님).
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
