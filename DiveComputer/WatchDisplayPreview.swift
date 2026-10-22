//
//  WatchDisplayPreview.swift
//  DiveComputer
//
//  v2.0.2 (2026-09, 오너 요청): 아이폰 '다이빙 디스플레이' 설정에서 선택 결과를 **워치 모양 그대로** 보여 준다.
//
//  선택란만 있으면 무엇이 바뀌는지 보이지 않았다. 이 화면은 Ultra 49mm의 히어로 페이지(205×251pt)를
//  1:1 포인트로 다시 그린다 — 워치의 ScubaMainScreenV2와 같은 지오메트리·글꼴·색 토큰을 쓰고, 값만 예시다.
//
//  · 테크니컬(V5): 시안 고정 팔레트 — 사용자 색을 **읽지 않는다**(워치도 같다: 색 섹션은 클래식 전용).
//    2.2 (lane D): 하단 바 3칸만 사용자 선택을 따른다 — 표식·색·글꼴·폭 맞춤은 워치와 **같은 소스**
//    (TechnicalBarSlot.swift 공유 블록, WatchDisplayPreviewTests가 두 사본을 대조)에서 온다.
//  · 클래식: 액센트·수심·MAX 링 색, MAX 링 필드, 하단 카드 3슬롯을 그대로 반영한다.
//    라벨 코드('TIME'·'AVG'…)와 값 색(심박 빨강·MAX 주황·나머지 액센트)은 워치의 labelFor/colorFor 표와 같다 —
//    WatchDisplayPreviewTests가 워치 소스와 대조해 고정한다.
//

#if os(iOS)
import SwiftUI
import UIKit

// MARK: - 모델(순수)

/// 워치 히어로 페이지의 표시 결정만 모은 순수 모델 — 뷰는 이대로 그리고, 테스트는 여기서 고정한다.
struct WatchDisplayPreviewModel: Equatable {
    enum Layout: Equatable { case technical, classic }

    struct RGB: Equatable {
        let r: Double, g: Double, b: Double
        var color: Color { Color(red: r, green: g, blue: b) }
    }

    /// 클래식 카드(하단 3슬롯·MAX 링) 하나의 표시.
    struct Card: Equatable {
        let field: DiveDataField
        let label: String
        let value: String
        let unit: String?
        let color: RGB
    }

    let layout: Layout
    let accent: RGB
    let depthColor: RGB
    let ringColor: RGB
    let ring: Card
    let cards: [Card]

    // 예시 값(단위 적용 후) — 18.5 m 다이브의 한 순간
    let depthText: String
    let depthUnitSymbol: String
    let tempText: String
    let timeText: String
    let ndl: Int
    let tts: Int
    let stopAtText: String
    let ascentUnit: String
    /// 2.2 (lane D): 테크니컬 하단 바 3칸 — 워치 v5ReferenceBottomBar와 같은 표. `nil` = 비움.
    let barItems: [TechnicalBarLayout.Item?]

    static let sampleDepthMeters = 18.5
    static let sampleMaxDepthMeters = 24.3
    static let sampleAvgDepthMeters = 14.2
    static let sampleTempCelsius = 24.0
    static let sampleNDL = 32
    static let sampleTTS = 8
    static let sampleHeartRate = 96
    static let sampleTime = "12:34"
    static let sampleGF = "40/80"
    /// 2.2 (오너 결정 §2): HDG 예시 방위 — 워치 HDG 칸과 같은 표기(`TechnicalBarSlot.headingText`, '274°').
    static let sampleHeadingDegrees = 274

    /// 워치 히어로 페이지에서 예시 수심이 차지하는 레일 비율 기준(40 m 스케일).
    static let railScaleMeters = 40.0

    init(config: WatchDisplayConfig, depthUnit: DepthUnit, temperatureUnit: TemperatureUnit) {
        let c = config.validated()
        layout = c.useLegacyDiveLayout ? .classic : .technical
        accent = RGB(r: c.accentRed, g: c.accentGreen, b: c.accentBlue)
        depthColor = RGB(r: c.depthColorR, g: c.depthColorG, b: c.depthColorB)
        ringColor = RGB(r: c.maxRingColorR, g: c.maxRingColorG, b: c.maxRingColorB)

        depthText = UnitConversion.formatDepth(Self.sampleDepthMeters, unit: depthUnit, withSymbol: false)
        depthUnitSymbol = depthUnit.symbol
        tempText = UnitConversion.formatTemp(Self.sampleTempCelsius, unit: temperatureUnit, fractionDigits: 0)
        timeText = Self.sampleTime
        ndl = Self.sampleNDL
        tts = Self.sampleTTS
        stopAtText = depthUnit == .feet ? "15ft / 3:00" : "5m / 3:00"
        ascentUnit = "\(depthUnit.symbol)/min"
        barItems = TechnicalBarLayout.items(slots: c.technicalBarSlots, depthUnitSymbol: depthUnit.symbol) { slot in
            Self.barSampleValue(for: slot, depthUnit: depthUnit, temperatureUnit: temperatureUnit)
        }

        let accentRGB = RGB(r: c.accentRed, g: c.accentGreen, b: c.accentBlue)
        func card(_ field: DiveDataField) -> Card {
            Card(field: field,
                 label: Self.label(for: field),
                 value: Self.sampleValue(for: field, depthUnit: depthUnit, temperatureUnit: temperatureUnit),
                 unit: Self.unit(for: field, depthUnit: depthUnit, temperatureUnit: temperatureUnit),
                 color: Self.color(for: field, accent: accentRGB))
        }
        ring = card(c.maxRingField)
        cards = Array(c.bottomCardFields.prefix(3)).map(card)
    }

    /// 2.2 (lane D): 하단 바 한 칸의 예시 값 — 워치와 같은 모양(수온은 단위 기호 포함, 수심은 숫자만 — 수심 단위는 칸의
    ///   `unit`으로 따로 붙는다(오너 결정 §4), HDG는 3자리 방위 + '°'). 값만 예시이고 단위는 사용자 설정을 따른다.
    static func barSampleValue(for slot: TechnicalBarSlot, depthUnit: DepthUnit, temperatureUnit: TemperatureUnit) -> String {
        switch slot {
        case .waterTemp: return UnitConversion.formatTemp(sampleTempCelsius, unit: temperatureUnit, fractionDigits: 0)
        case .diveTime:  return sampleTime
        case .gasMix:    return "AIR"
        case .maxDepth:  return UnitConversion.formatDepth(sampleMaxDepthMeters, unit: depthUnit, withSymbol: false)
        case .avgDepth:  return UnitConversion.formatDepth(sampleAvgDepthMeters, unit: depthUnit, withSymbol: false)
        case .heartRate: return "\(sampleHeartRate)"
        case .heading:   return TechnicalBarSlot.headingText(Double(sampleHeadingDegrees), isValid: true)
        case .none:      return ""
        }
    }

    /// 워치 ScubaMainScreenV2.labelFor와 같은 표 — 클래식 카드 라벨은 비로컬라이즈 코드다.
    static func label(for field: DiveDataField) -> String {
        switch field {
        case .diveTime:   return "TIME"
        case .avgDepth:   return "AVG"
        case .waterTemp:  return "TEMP"
        case .maxDepth:   return "MAX"
        case .heartRate:  return "HR"
        case .tissueLoad: return "TISSUE"
        case .safetyStop: return "SAFETY"
        case .gf:         return "GF"
        default:          return field.rawValue.uppercased()
        }
    }

    /// 워치 unitFor와 같은 표.
    static func unit(for field: DiveDataField, depthUnit: DepthUnit, temperatureUnit: TemperatureUnit) -> String? {
        switch field {
        case .avgDepth, .maxDepth: return depthUnit.symbol
        case .waterTemp:           return temperatureUnit.symbol
        case .heartRate:           return "bpm"
        default:                   return nil
        }
    }

    /// 워치 colorFor와 같은 표 — 의미색 두 가지(심박·MAX)는 사용자 액센트로 덮이지 않는다.
    static func color(for field: DiveDataField, accent: RGB) -> RGB {
        switch field {
        case .heartRate: return PreviewPalette.figmaRed
        case .maxDepth:  return PreviewPalette.figmaOrange
        default:         return accent
        }
    }

    /// 워치 valueFor와 같은 자리에 예시 값을 넣는다.
    static func sampleValue(for field: DiveDataField, depthUnit: DepthUnit, temperatureUnit: TemperatureUnit) -> String {
        switch field {
        case .diveTime:   return sampleTime
        case .avgDepth:   return UnitConversion.formatDepth(sampleAvgDepthMeters, unit: depthUnit, withSymbol: false)
        case .waterTemp:  return UnitConversion.formatTemp(sampleTempCelsius, unit: temperatureUnit, fractionDigits: 0)
                                  .replacingOccurrences(of: temperatureUnit.symbol, with: "")
        case .maxDepth:   return UnitConversion.formatDepth(sampleMaxDepthMeters, unit: depthUnit, withSymbol: false)
        case .heartRate:  return "\(sampleHeartRate)"
        case .gf:         return sampleGF
        // v2.1 (2026-09-22, 전체 점검): 워치 valueFor도 이 둘을 항상 "--"로 그린다(데이터 소스 없음).
        //   그래서 피커에서 빠졌고(DiveDataField.unrenderedOnWatch), init의 validated()가 저장된 선택을
        //   같은 자리의 다른 필드로 바꾸므로 미리보기에는 나오지 않는다. 표는 워치와 같게 남긴다.
        case .tissueLoad, .safetyStop: return "--"
        default:          return "--"
        }
    }
}

// MARK: - 팔레트(워치 토큰 복제)

/// 워치 DiveColors / ScubaMainScreenV2의 값을 그대로 옮긴 것 — 아이폰 타깃에는 이 토큰이 없다.
enum PreviewPalette {
    typealias RGB = WatchDisplayPreviewModel.RGB
    static let figmaRed    = RGB(r: 0xFF/255, g: 0x51/255, b: 0x56/255)   // #FF5156
    static let figmaOrange = RGB(r: 0xFF/255, g: 0xB2/255, b: 0x24/255)   // #FFB224
    static let ndlSafe     = RGB(r: 0x42/255, g: 0xD3/255, b: 0x84/255)   // #42D384
    static let brandCyan   = RGB(r: 0.20, g: 0.77, b: 0.82)

    // V5 시안 팔레트
    static let v5Blue       = Color(red: 0x4B/255, green: 0xA3/255, blue: 0xEC/255)   // #4BA3EC 라벨·레일
    static let v5BlueBright = Color(red: 0x7F/255, green: 0xC2/255, blue: 0xF5/255)   // #7FC2F5 레일 하이라이트
    static let v5BlueLight  = Color(red: 0xA8/255, green: 0xD4/255, blue: 0xF5/255)   // #A8D4F5 TTS 값
    static let v5Green      = Color(red: 0x94/255, green: 0xC8/255, blue: 0x68/255)   // #94C868 NDL
    static let v5Gas        = Color(red: 0x92/255, green: 0xBF/255, blue: 0xE0/255)   // #92BFE0
    static let v5LabelGray  = Color(red: 0.60, green: 0.63, blue: 0.65)               // #9AA0A6
    static let v5Rule       = Color.white.opacity(0.16)

    // 클래식
    static let cardBg      = Color(.sRGB, red: 0.08, green: 0.08, blue: 0.09)
    static let cardBorder  = Color(white: 0.15)
    static let label       = Color(white: 0.6)
}

// MARK: - 뷰

/// Ultra 49mm 목업 사진(오너 제공: 검정 티타늄 + 오션 밴드) 위에 히어로 페이지를 합성한다.
///
/// 사진은 화면 자리가 투명하게 뚫려 있다(에셋 `WatchUltraMock` 600×720px, 구멍 x 89 y 103 w 422 h 514 —
/// 실제 Ultra 화면 410×502px과 같은 비율). 화면 내용은 워치와 같은 205×251pt 캔버스에 그린 뒤 구멍 크기로
/// 축소해 사진 **뒤**에 놓는다: 베젤이 가장자리를 덮으므로 코너 반경이 조금 달라도 새지 않는다.
/// WatchDisplayPreviewTests가 에셋의 투명 구멍과 아래 상수를 픽셀 단위로 대조한다.
struct WatchDisplayPreview: View {
    let model: WatchDisplayPreviewModel

    static let screenSize = CGSize(width: 205, height: 251)
    /// 에셋 픽셀 좌표계.
    static let mockImageSize = CGSize(width: 600, height: 720)
    static let mockScreenHole = CGRect(x: 89, y: 103, width: 422, height: 514)
    /// 카드 안에서 사진을 그리는 폭(pt) — iPhone SE(가용 295pt)에도 들어간다.
    static let displayWidth: CGFloat = 270

    var body: some View {
        let s = Self.displayWidth / Self.mockImageSize.width           // pt / px
        let hole = CGRect(x: Self.mockScreenHole.minX * s, y: Self.mockScreenHole.minY * s,
                          width: Self.mockScreenHole.width * s, height: Self.mockScreenHole.height * s)
        let k = min(hole.width / Self.screenSize.width, hole.height / Self.screenSize.height)
        let imageHeight = Self.mockImageSize.height * s
        ZStack(alignment: .topLeading) {
            screen
                .scaleEffect(k)
                .position(x: hole.midX, y: hole.midY)
            Image("WatchUltraMock")
                .resizable()
                .interpolation(.high)
                .frame(width: Self.displayWidth, height: imageHeight)
        }
        .frame(width: Self.displayWidth, height: imageHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("display.preview".localized))
    }

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            switch model.layout {
            case .technical: TechnicalHeroPreview(model: model)
            case .classic:
                // 2.3 Datum (오너 결정 2026-09-27 §1.6): 플래그가 켜지면 워치 클래식은 Datum 재도안이다 — 미리보기도 같게.
                //   2.2 (추가 결정 5): 판정은 DatumClassicGate 한 곳(설정 화면의 테마 선택과 같은 스위치).
                if DatumClassicGate.isOn { DatumClassicHeroPreview(model: model) } else { ClassicHeroPreview(model: model) }
            }
            systemClock
        }
        .frame(width: Self.screenSize.width, height: Self.screenSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        // 구멍 가장자리의 안티에일리어싱 여유 — 베젤 아래로 3pt 더 검게 깐다(clipShape 뒤라 잘리지 않는다).
        .background(RoundedRectangle(cornerRadius: 46, style: .continuous).fill(Color.black).padding(-3))
    }

    /// watchOS가 그리는 시스템 시계 자리(x 150~193, y 8~28) — 앱은 이 아래에 아무것도 그리지 않는다.
    ///   목업 사진의 화면 모서리 반경(≈53pt)이 시뮬레이터 마스크보다 커서 x 193까지 쓰면 오른쪽 위가 잘린다 —
    ///   미리보기에서는 오른쪽 끝을 184로 당긴다(같은 자리, 같은 크기 관계).
    private var systemClock: some View {
        Text("10:09")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .frame(width: 56, height: 20, alignment: .trailing)   // 오른쪽 끝 x 184
            .position(x: 156, y: 19)
    }
}

// MARK: - 테크니컬(V5 시안) 히어로 — 워치 v5ReferenceMainContent와 같은 좌표

private struct TechnicalHeroPreview: View {
    let model: WatchDisplayPreviewModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            PreviewDepthRail(currentDepthMeters: WatchDisplayPreviewModel.sampleDepthMeters,
                             maxScaleMeters: WatchDisplayPreviewModel.railScaleMeters,
                             isFeet: model.depthUnitSymbol == "ft")
                .frame(width: 36, height: 181)
                .position(x: 20, y: 122)

            depthReadout
                .padding(.leading, 6)
                .frame(width: 160, height: 83, alignment: .topLeading)
                .position(x: 120, y: 59.5)

            // 밴드 경계(101·215) + 격자(165, 세로 120)
            hLine(y: 101); hLine(y: 215); hLine(y: 165)
            Rectangle().fill(PreviewPalette.v5Rule)
                .frame(width: 0.7, height: 114)
                .position(x: 120, y: 158)

            metric(label: "NDL", unit: "min", value: "\(model.ndl)",
                   labelColor: PreviewPalette.v5Green, valueColor: PreviewPalette.v5Green, valueSize: 42)
                .frame(width: 80, height: 64)
                .position(x: 80, y: 133)
            metric(label: "TTS", unit: "min", value: "\(model.tts)",
                   labelColor: PreviewPalette.v5Blue, valueColor: PreviewPalette.v5BlueLight, valueSize: 38,
                   leadingSymbol: "arrowtriangle.up.fill")
                .frame(width: 80, height: 64)
                .position(x: 160, y: 133)

            stopAt
                .frame(width: 80, height: 46)
                .position(x: 80, y: 190)
            ascentRate
                .frame(width: 80, height: 46)
                .position(x: 160, y: 190)

            // 왼쪽 여백은 바가 폭 맞춤 단계로 정한다(워치와 같다 — 2.2 §4).
            bottomBar
                .frame(width: 160, height: 18)
                .position(x: 120, y: 227)

            pageDots
                .position(x: 102.5, y: 244)
        }
    }

    private func hLine(y: CGFloat) -> some View {
        Rectangle().fill(PreviewPalette.v5Rule)
            .frame(width: 160, height: 0.7)
            .position(x: 120, y: y)
    }

    private var depthReadout: some View {
        VStack(alignment: .leading, spacing: -5) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("DEPTH")
                    .font(.system(size: 11.5, weight: .heavy))
                    .foregroundColor(PreviewPalette.v5Blue)
                Text(model.depthUnitSymbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(PreviewPalette.v5LabelGray)
                Spacer(minLength: 0)
            }
            .frame(width: 102, alignment: .leading)
            Text(model.depthText)
                .font(.system(size: 62, weight: .semibold))
                .foregroundColor(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private func metric(label: String, unit: String, value: String,
                        labelColor: Color, valueColor: Color, valueSize: CGFloat,
                        leadingSymbol: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(label).font(.system(size: 11, weight: .bold)).foregroundColor(labelColor)
                Spacer(minLength: 0)
                Text(unit).font(.system(size: 10, weight: .medium)).foregroundColor(PreviewPalette.v5LabelGray)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let leadingSymbol {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(valueColor)
                }
                Text(value)
                    .font(.system(size: valueSize, weight: .semibold))
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var stopAt: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("STOP AT")
                .font(.system(size: 9, weight: .heavy))
                .foregroundColor(.white)
                .kerning(0.3)
            Text(model.stopAtText)   // 예정 안전정지 — 워치는 회색(v5ReferenceStopIsPlanned)
                .font(.system(size: 17, weight: .regular))
                .foregroundColor(PreviewPalette.v5LabelGray)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .padding(.leading, 6).padding(.trailing, 8).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var ascentRate: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ASC RATE")
                .font(.system(size: 9, weight: .heavy))
                .foregroundColor(PreviewPalette.v5Blue)
                .kerning(0.3)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("0")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundColor(.white)
                    .monospacedDigit()
                Text(model.ascentUnit)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(PreviewPalette.v5LabelGray)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.leading, 6).padding(.trailing, 8).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 2.2 (lane D): 워치 v5ReferenceBottomBar와 같은 구조 — 사용자가 고른 3칸, 같은 폭 맞춤(TechnicalBarLayout).
    ///   경과시간은 워치와 같이 항상 한 칸에 있다(`normalized`). 폭은 아이폰 시스템 글꼴(SF Pro)로 잰다 — 워치의
    ///   SF Compact보다 넓어, 워치에서 배율 1인 조합이 미리보기에서만 조금 줄어들 수 있다(미리보기 전용, 보수 방향).
    ///   2.2 (오너 결정 §4): MAX/AVG 단위와 세 단계 폭 맞춤(TechnicalBarLayout.fit)도 워치와 같다.
    private var bottomBar: some View {
        let fit = TechnicalBarLayout.fit(model.barItems, measure: .uiKit)
        let items = TechnicalBarLayout.renderedItems(model.barItems, fit: fit)
        let scale = fit.scale
        return HStack(spacing: fit.barSpacing) {
            if let first = items[0] { PreviewBarSlot(item: first, scale: scale) }
            Spacer(minLength: 0)
            if let middle = items[1] { PreviewBarSlot(item: middle, scale: scale) }
            Spacer(minLength: 0)
            if let last = items[2] {
                PreviewBarSlot(item: last, scale: scale)
                    .padding(.trailing, TechnicalBarLayout.trailingInset)
            }
        }
        .padding(.trailing, items[2] == nil ? TechnicalBarLayout.trailingInset : 0)
        .padding(.leading, fit.leadingInset)
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(i == 0 ? Color.white : Color.white.opacity(0.35))
                    .frame(width: i == 0 ? 10 : 5, height: 5)
            }
        }
    }
}

/// 2.2 (lane D): 테크니컬 하단 바 한 칸 — 워치 `v5BarSlot`과 같은 표식·글꼴·색(TechnicalBarSlot 공유 표).
private struct PreviewBarSlot: View {
    let item: TechnicalBarLayout.Item
    let scale: CGFloat

    var body: some View {
        let style = item.slot.valueStyle
        HStack(spacing: TechnicalBarLayout.spacing) {
            // 2.2 (lane watchui 리뷰): 워치와 같이 칸의 표식(`item.marker`) — 폭 맞춤 3b단계에서 경과시간 글리프를 뗀다.
            switch item.marker {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: TechnicalBarLayout.markerSize, weight: .bold))
                    .foregroundColor(Self.color(item.slot.markerTone))
            case .code(let code):
                Text(code)
                    .font(.system(size: TechnicalBarLayout.markerSize, weight: .heavy))
                    .foregroundColor(Self.color(item.slot.markerTone))
                    .lineLimit(1)
                    .fixedSize()
            case .none:
                EmptyView()
            }
            HStack(alignment: .firstTextBaseline, spacing: TechnicalBarLayout.unitSpacing) {
                Text(item.value)
                    .font(Self.valueFont(style, scale: scale))
                    .foregroundColor(Self.color(item.slot.valueTone))
                    .lineLimit(1)
                    .fixedSize()
                // 2.2 (오너 결정 §4): MAX/AVG 단위 — 워치 v5BarSlot과 같은 작은 회색 9pt.
                if let unit = item.unit {
                    Text(unit)
                        .font(.system(size: TechnicalBarLayout.unitSize, weight: .semibold))
                        .foregroundColor(Self.color(.gray))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    static func color(_ tone: TechnicalBarTone) -> Color {
        switch tone {
        case .blueLight: return PreviewPalette.v5BlueLight
        case .gray:      return PreviewPalette.v5LabelGray
        case .blue:      return PreviewPalette.v5Blue
        case .white:     return .white
        case .gas:       return PreviewPalette.v5Gas
        }
    }

    static func valueFont(_ style: TechnicalBarValueStyle, scale: CGFloat) -> Font {
        let weight: Font.Weight
        switch style.weight {
        case .regular:  weight = .regular
        case .semibold: weight = .semibold
        case .bold:     weight = .bold
        case .heavy:    weight = .heavy
        }
        let base = Font.system(size: style.size * scale, weight: weight)
        return style.monospacedDigits ? base.monospacedDigit() : base
    }
}

/// 워치 V5ReferenceDepthGauge와 같은 레일 — 0이 아래, 채움은 현재 수심까지, 윗 끝에 밝은 캡.
private struct PreviewDepthRail: View {
    let currentDepthMeters: Double
    let maxScaleMeters: Double
    let isFeet: Bool

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let clamped = min(max(currentDepthMeters, 0), maxScaleMeters)
            let fillTopY = y(for: clamped, height: height)
            let fillHeight = max(0, height - fillTopY)
            let cap: CGFloat = 7
            ZStack(alignment: .topLeading) {
                Rectangle().fill(PreviewPalette.v5Rule)
                    .frame(width: 0.8, height: height)
                    .position(x: 25.5, y: height / 2)
                if fillHeight > 0.5 {
                    Rectangle().fill(PreviewPalette.v5Blue)
                        .frame(width: 15, height: fillHeight)
                        .position(x: 25.5, y: fillTopY + fillHeight / 2)
                    Rectangle().fill(PreviewPalette.v5BlueBright)
                        .frame(width: 15, height: min(cap, fillHeight))
                        .position(x: 25.5, y: fillTopY + min(cap, fillHeight) / 2)
                }
                ForEach(0...Int(maxScaleMeters.rounded()), id: \.self) { mark in
                    if mark % 2 == 0 {
                        let major = mark % 10 == 0
                        Rectangle()
                            .fill(Double(mark) <= clamped ? Color.black.opacity(0.48) : Color.white.opacity(0.42))
                            .frame(width: major ? 8 : 5, height: 0.7)
                            .position(x: major ? 24 : 25.5, y: y(for: Double(mark), height: height))
                    }
                }
                ForEach(Array(stride(from: 0, through: Int(maxScaleMeters.rounded()), by: 10)), id: \.self) { mark in
                    let label = isFeet ? Int((Double(mark) * 3.28084).rounded()) : mark
                    Text("\(label)")
                        .font(.system(size: 9, weight: .regular, design: .monospaced))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 18, alignment: .trailing)
                        .position(x: 9, y: min(max(y(for: Double(mark), height: height), 4), height - 4))
                }
            }
        }
    }

    private func y(for mark: Double, height: CGFloat) -> CGFloat {
        height * CGFloat(1.0 - mark / maxScaleMeters)
    }
}

// MARK: - 클래식 히어로 — 워치 legacyBody와 같은 구조

private struct ClassicHeroPreview: View {
    let model: WatchDisplayPreviewModel
    private let hPad: CGFloat = 8

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Color.clear.frame(height: 18)
                header.frame(height: 16)
                depthSection.frame(height: 90)
                Spacer().frame(height: 4)
                ascentCard
                    .padding(.horizontal, hPad)
                    .frame(height: 38)
                Spacer().frame(height: 8)
                HStack(spacing: 4) {
                    ForEach(Array(model.cards.enumerated()), id: \.offset) { _, card in
                        PreviewMetricCard(card: card)
                    }
                }
                .padding(.horizontal, hPad)
                .frame(height: 77)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // 페이지 점 — 워치 legacyBody는 카드 아래에 두지만 251pt 캔버스에서는 화면 밖(y 255~)이라
            //   미리보기에서는 V5와 같은 바닥 자리(y 244)에 겹쳐 그린다.
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(i == 0 ? PreviewPalette.brandCyan.color : Color(white: 0.35))
                        .frame(width: i == 0 ? 10 : 5, height: 5)
                }
            }
            .position(x: 102.5, y: 244)
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Image(systemName: "water.waves")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(model.accent.color)
            Text("DIVE MODE")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundColor(model.accent.color)
                .tracking(0.3)
            Spacer(minLength: 55)   // 시계 + 워터락 아이콘 자리
        }
        .padding(.horizontal, hPad)
    }

    private var depthSection: some View {
        ZStack(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 0) {
                Text("display.preview.depth".localized)   // 워치 label.depth와 같은 값(아이폰 공용 label.depth는 es/it가 축약형)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
                    .tracking(1.2)
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    Text(model.depthText)
                        .font(.system(size: 86, weight: .bold, design: .rounded))
                        .foregroundColor(model.depthColor.color)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(model.depthUnitSymbol)
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundColor(PreviewPalette.label)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 8)
            .padding(.trailing, 72)

            ClassicRingPreview(model: model)
                .frame(width: 68, height: 68)
                .padding(.trailing, 4)
        }
    }

    private var ascentCard: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
                    .frame(width: 14)
                Text("display.preview.ascent_rate".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
                    .tracking(0.5)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("display.preview.ndl".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
                    .tracking(0.5)
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(UnitConversion.decimal(0, fractionDigits: 1))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                Text(" \(model.ascentUnit)")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
                Spacer(minLength: 4)
                Text("\(model.ndl)")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundColor(PreviewPalette.ndlSafe.color)
                    .monospacedDigit()
                Text(" min")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(PreviewPalette.label)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(PreviewPalette.cardBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PreviewPalette.cardBorder, lineWidth: 1))
    }
}

/// 클래식의 MAX 링 — 워치 MaxDepthRing과 같은 그림(4pt 획, 링 색 15 % 바탕 + 진행 호, 8pt 라벨 · 22pt heavy rounded 값).
///   종전 클래식 미리보기와 Datum 클래식 미리보기(DatumClassicHeroPreview)가 **같은 링**을 쓴다 — 2.2 오너 추가 결정 5(2026-09-28):
///   Datum 클래식도 링은 종전 그대로(모양 · 크기 · 표시 항목 · 링 색 설정). 링 색은 사용자 설정(model.ringColor)이다.
struct ClassicRingPreview: View {
    let model: WatchDisplayPreviewModel

    var body: some View {
        let progress = model.ring.field == .maxDepth
            ? WatchDisplayPreviewModel.sampleMaxDepthMeters / WatchDisplayPreviewModel.railScaleMeters : 0
        return ZStack {
            Circle().stroke(model.ringColor.color.opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(model.ringColor.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(model.ring.label)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(PreviewPalette.label)
                    .tracking(0.5)
                Text(model.ring.value)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
        }
    }
}

/// 워치 CompactMetricCard와 같은 카드.
private struct PreviewMetricCard: View {
    let card: WatchDisplayPreviewModel.Card

    var body: some View {
        VStack(spacing: 1) {
            Text(card.label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(PreviewPalette.label)
                .tracking(0.5)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(card.value)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundColor(card.color.color)
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                if let unit = card.unit {
                    Text(unit)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(PreviewPalette.label)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PreviewPalette.cardBg))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(PreviewPalette.cardBorder, lineWidth: 1))
    }
}
#endif
