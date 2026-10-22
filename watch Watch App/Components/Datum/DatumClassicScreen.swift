//
//  DatumClassicScreen.swift
//  watch Watch App
//
//  2.3 Datum (오너 결정 2026-09-27 §1.6): 클래식(미니멀) 다이브 화면의 재도안 — `DatumClassicGate`(→ `UIRenewal.datumClassic`, 2.2 Release ON) 뒤.
//
//  "Apple Watch 네이티브 앱처럼 보이되 DiveCore 계기 정보 구조만 유지." 정보 구조는 종전 클래식 그대로다:
//    머리줄(모드 · 실시간 심박 · DECO/READY 상태) → 큰 수심 + 사용자가 고른 MAX 링 → 상승 속도 | NDL →
//    크라운 4페이지(사용자 3칸 · 호흡 가스 · 나침반 · 시스템) → 페이지 점. 안전정지·감압 중에는 페이지 자리를
//    종전과 같은 bottomOverride(DiveMainView의 정지 카드)가 차지한다.
//  바뀐 것은 생김새다. 판독 문자열(수심·상승 속도·NDL·칸 값)은 ScubaMainScreenV2의 같은 접근자에서 온다.
//  **상태 신호 하나는 다르다 — NDL.** 종전 클래식은 DiveColors.ndlColor(shownNdl)(< 10 빨강, < 20 주황, 수심 한계 초과 반영
//    없음)에 NDL ≤ 5분 글자 경고(label.ndl_warning / label.ndl_critical)를 붙였다. Datum 클래식은 보드와 같은
//    v5ReferenceNdlColor(위험 우선, 수심 한계 초과면 NDL ∞·≥ 20분도 주황)와 v5NdlWarningSymbol(< 10분 삼각형)을 쓴다 —
//    보드와 같고 더 보수적인 방향이지만, 오너 비교표에 차이로 올린다(되돌리려면 호출부의 ndlColor·ndlWarningSymbol 입력만 바꾼다).
//  **깜빡임도 다르다 — NDL 깜빡임의 최저 불투명도는 0.72다(종전 0.6).** 0.6에서는 위험색 #FF5156이 검정 위 2.84:1로 3:1 아래로
//    떨어졌다(CLAUDE.md 'Alarm flashing never dims a value below readable', 보드 펄스의 최저 0.72와 같다). 플래그를 끈 종전 경로는 0.6 그대로다.
//  **수심 숫자는 경보 수준에 반응한다(2.2 최종 통합, CLAUDE.md 'Every page that prints a depth reacts to the alarm level').**
//    색은 보드 페이지와 같은 입력(alarmLevelRaw → v5DepthAlarmColor: 경고 주황 · 위험 빨강 · 평상 흰색, hold는 호출부가 2를 넘긴다)이고,
//    깜빡이는 동안(alarmFlashing) 보드와 같은 펄스 0.86 ± 0.14(최저 0.72)로 숨 쉰다 — `DatumAlarmPulse`. 종전 클래식은 무효 상태에서만
//    경보색을 썼고(평상시 사용자 색), 경보는 상단 배너만 알렸다 — 플래그를 끈 종전 경로(legacyBody·classicDepthColor)는 그대로다.
//  생김새:
//    · 채운 타일 없음 — 순수 검정 + 헤어라인(보드 규칙선 16 %) 밴드. 가스 초록 필, 시스템 칸 바탕도 없다.
//    · SF 기본체(워치 SF Compact) — `design: .rounded` 없음. 86pt rounded bold 수심 → 60pt semibold.
//    · 주황 'DIVE MODE' 없음 — 머리줄 제목은 현지화된 모드 이름(`dive_mode.scuba`)을 보드 블루로.
//    · 값은 흰색, 라벨은 보드 블루, 단위는 회색 — 상태색(주의·위험)은 NDL·상승 속도·배터리의 술어가 참일 때만.
//    · 심박 글리프는 마젠타(§1.7). 테마·액센트·수심 색은 읽지 않는다 — 테마 선택은 은퇴했다(§1.6).
//  **MAX 링은 종전 그대로다(오너 추가 결정 5, 2026-09-28 — "링 표시는 그냥 두는 게 더 좋다").** 첫 Datum 재도안은 링을
//    'MAX 18.5 m' 숫자 칸으로 바꿨고 그 오른쪽이 비었다. 이제 종전 클래식의 MaxDepthRing 컴포넌트를 **그대로** 쓴다 — 같은 68pt,
//    같은 자리(화면 오른쪽 끝에서 4pt, 종전 90pt 수심 구역의 가운데 y 43..111), 사용자 설정의 표시 항목(maxRingField)과 링 색(maxRingColor),
//    같은 진행률(최대 수심일 때만 maxDepth / 40). 링 안의 글자(8pt 라벨 · 22pt heavy rounded 값)도 종전 그대로다 — 이 화면에서
//    SF Rounded와 사용자 색이 남는 유일한 자리이고, 오너가 명시한 예외다(DatumClassicScreenTests가 두 호출의 인자를 대조한다).
//  **아래 줄은 페이지 점 바로 위까지 채운다(오너 추가 결정 5 — "하단 여백").** 첫 재도안의 페이지 밴드(64pt)는 칸 내용을 위에
//    붙여 두어 값 아래와 점 위에 빈 띠가 생겼다(종전 클래식의 하단 카드는 y 167..237, 점은 y 241..246). 이제 밴드가 y 168..237
//    (69pt)이고 점은 종전과 같은 y 241..246, 칸 내용은 밴드 세로 가운데에, 세로 헤어라인은 밴드 위아래 3pt 안쪽까지 — 종전 타일과
//    같은 자리를 채운다(DatumClassicFillTests).
//  바뀌지 않는 것: 시스템 시계 자리(x 150..193, y 8..28)에는 아무것도 없다 — 머리줄은 x 142에서 끊고, 들어가지 않으면
//    고정 문구인 제목이 자리를 내준다(ViewThatFits — 잘라 내지 않는다). idle 탈출 갈매기표(IdleDiveViewExit.legacyGlyphCenter)는
//    종전 클래식과 같은 자리(머리줄 아이콘 칸)를 덮는다. 원인 칩은 종전처럼 수심 라벨을 **덮는다**(라벨이 행 높이를 계속 정한다).
//    캔버스는 확대하지 않는다(종전 클래식과 같다).
//  세로·폭 예산은 `DatumClassicLayout` 하나에서 오고, `DatumClassicScreenTests`가 14개 로케일을 워치 런타임 글꼴로 잰다.
//

import SwiftUI
import UIKit

// MARK: - 기하 · 글꼴 예산

/// Datum 클래식의 고정 기하(Ultra 49mm 캔버스 205×251pt, 확대 없음). 뷰는 이 상수만 쓰고, 테스트는 이 상수를 더한다.
enum DatumClassicLayout {
    static let canvasWidth: CGFloat = 205
    static let canvasHeight: CGFloat = 251
    /// 시스템 시계가 시작하는 x — 그 오른쪽(y 8..28)에는 아무것도 그리지 않는다.
    static let clockMinX: CGFloat = 150
    static let clockMaxY: CGFloat = 28

    static let horizontalPadding: CGFloat = 8
    static let topInset: CGFloat = 16            // 머리줄은 시계와 같은 행(종전 클래식과 같다)
    static let headerHeight: CGFloat = 16        // y 16..32
    static let depthBandHeight: CGFloat = 88     // y 32..120
    static let ruleBand: CGFloat = 3             // 헤어라인 한 줄 + 여유
    static let instrumentBandHeight: CGFloat = 42
    /// 페이지 밴드 — y 168..237. 종전 클래식의 하단 카드(y 167..237)와 같은 자리까지 내려와 점(y 241..246) 위에 빈 띠를 남기지 않는다
    ///   (오너 추가 결정 5, 2026-09-28: 첫 재도안의 64pt는 점을 y 236..241에 두고 칸 내용을 위에 붙여 아래가 비었다).
    static let pageBandHeight: CGFloat = 69
    /// 페이지 밴드의 세로 헤어라인이 밴드 위아래에서 들어오는 거리 — 상승 속도 | NDL 밴드(42 − 6 → 3pt)와 같다.
    static let pageRuleInset: CGFloat = 3
    /// 안전정지·감압 카드(bottomOverride) 자리 — 종전 클래식의 77pt 그대로(카드 내부 배치가 그 높이에 맞춰져 있다).
    static let overrideBandHeight: CGFloat = 77
    static let dotsTopGap: CGFloat = 4
    static let dotSize: CGFloat = 5
    static let minBottomMargin: CGFloat = 4

    /// MAX 링 — 종전 클래식(legacyBody.depthSection)의 MaxDepthRing과 같은 크기·자리(오너 추가 결정 5). 종전 수심 구역은 y 32..122(90pt)
    ///   이고 링은 그 세로 가운데, 화면 오른쪽 끝에서 4pt(`.padding(.trailing, 4)`)다 — 205pt 캔버스에서 x 133..201, y 43..111.
    static let ringDiameter: CGFloat = 68
    static let ringTrailingInset: CGFloat = 4
    static let legacyDepthSectionHeight: CGFloat = 90

    /// 머리줄의 오른쪽 끝 — 시계(x 150) 앞 8pt 여유.
    static let headerMaxX: CGFloat = 142
    static let headerIconSlot: CGFloat = 15      // 물결 아이콘 칸(x 8..23) — idle 탈출 갈매기표가 이 칸을 덮는다
    static let headerSpacing: CGFloat = 3
    /// 계기 밴드(상승 속도 | NDL)의 세로 헤어라인 위치(콘텐츠 기준, x 8 + 120 = 128). 수심 밴드에는 세로선이 없다 — 링이 제 테두리로
    ///   자리를 나눈다(링 바깥 획이 x 131부터라 선을 두면 3pt 옆에 붙는다).
    ///   수심 열(117pt)은 60pt semibold '88.8'(워치 SF Compact ≈ 116pt)이 축소 없이 들어가는 폭이다 — 링 왼쪽(x 133)보다 8pt 앞에서 끝난다.
    static let split: CGFloat = 120
    static let columnGap: CGFloat = 3            // 수심 숫자와 세로 헤어라인 사이
    static let cellInset: CGFloat = 6            // 칸 안쪽 여백(좌우)
    static let valueUnitSpacing: CGFloat = 2

    static var contentWidth: CGFloat { canvasWidth - horizontalPadding * 2 }                 // 189
    static var headerWidth: CGFloat { headerMaxX - horizontalPadding }                        // 134
    static var depthColumnWidth: CGFloat { split - columnGap }                                // 117
    static var ascentCellWidth: CGFloat { split }                                             // 120
    static var ndlCellWidth: CGFloat { contentWidth - split }                                 // 69
    static var pageCellWidth: CGFloat { contentWidth / 3 }                                    // 63
    /// 칸 안의 글자 예산(좌우 여백 제외).
    static var ascentTextWidth: CGFloat { ascentCellWidth - cellInset * 2 }                   // 108
    static var ndlTextWidth: CGFloat { ndlCellWidth - cellInset * 2 }                         // 57
    static var pageTextWidth: CGFloat { pageCellWidth - cellInset * 2 }                       // 51
    static var fullTextWidth: CGFloat { contentWidth - cellInset * 2 }                        // 177

    static var depthBandTop: CGFloat { topInset + headerHeight }                              // 32
    static var instrumentBandTop: CGFloat { depthBandTop + depthBandHeight + ruleBand }       // 123
    static var pageBandTop: CGFloat { instrumentBandTop + instrumentBandHeight + ruleBand }   // 168
    /// 페이지 밴드의 아래끝.
    static var pageBandBottom: CGFloat { pageBandTop + pageBandHeight }                       // 237
    /// 페이지 점의 위끝·아래끝 — 종전 클래식과 같은 y 241..246.
    static var dotsTop: CGFloat { pageBandBottom + dotsTopGap }                               // 241
    static var dotsBottom: CGFloat { dotsTop + dotSize }                                      // 246
    /// 정지·감압 카드의 아래끝.
    static var overrideBottom: CGFloat { pageBandTop + overrideBandHeight }                   // 245
    /// 페이지 밴드 세로 헤어라인의 높이(밴드 위아래 3pt 안쪽).
    static var pageRuleHeight: CGFloat { pageBandHeight - pageRuleInset * 2 }                 // 63
    /// MAX 링의 캔버스 자리 — 왼쪽 위 모서리. x는 **화면** 오른쪽 끝에서 4pt(종전 legacyBody는 화면 폭 전체를 쓴다): 이 캔버스는 화면이
    ///   더 넓으면 가운데 놓이므로(canvasOriginX — 울트라 3 211pt에서 3) 그만큼 더해 종전 링과 같은 화면 x에 둔다(205 → 133, 211 → 136).
    static func ringMinX(screenWidth: CGFloat) -> CGFloat {
        canvasWidth - ringTrailingInset - ringDiameter + canvasOriginX(screenWidth: screenWidth)
    }
    static var ringMinY: CGFloat { depthBandTop + (legacyDepthSectionHeight - ringDiameter) / 2 }   // 43

    /// 캔버스의 화면 x — 이 화면은 205pt 캔버스를 가운데 둔다(body의 `.frame(maxWidth: .infinity, alignment: .top)`), 울트라 3(211pt)에서 3.
    ///   상단 배너(DatumTopBanner)도 같은 값으로 캔버스 격자에 맞춘다.
    static func canvasOriginX(screenWidth: CGFloat) -> CGFloat {
        max(0, (screenWidth - canvasWidth) / 2)
    }
    static var currentScreenWidth: CGFloat { ClassicTopBannerLayout.currentScreenWidth }

    // 글꼴(SF 기본체 — rounded 금지)
    static let titleSize: CGFloat = 13
    static let labelSize: CGFloat = 11           // 보드 계기 라벨과 같은 크기
    static let unitSize: CGFloat = 9
    static let depthValueSize: CGFloat = 60
    static let depthValueSizeReduced: CGFloat = 50
    static let depthUnitSize: CGFloat = 9        // 단위는 라벨 줄(보드와 같다) — 숫자에 폭을 모두 준다
    static let instrumentValueSize: CGFloat = 22
    static let pageValueSize: CGFloat = 20
    /// 값이 칸에 들어가지 않을 때 **한 단계** 내려가는 크기(보드의 heroFit·listFit과 같은 규칙 — 조용한 minimumScaleFactor 없음).
    static let reducedValueSize: CGFloat = 16
    /// 사용자 3칸(63pt)은 더 좁아 한 단계가 14pt다 — 1시간 넘는 경과시간 '1:05:23'이 들어가는 크기.
    static let pageReducedValueSize: CGFloat = 14
    static let gasValueSize: CGFloat = 22
    static let gasDetailSize: CGFloat = 10
    /// 가스 페이지 세 줄 사이·위 여백 — 64pt 밴드 안에 배율 1로 들어가는 값(테스트가 줄 높이로 잰다).
    static let gasRowSpacing: CGFloat = 1
    static let tankValueSize: CGFloat = 15
    static let statusSize: CGFloat = 10
    static let heartGlyphSize: CGFloat = 8
    static let heartValueSize: CGFloat = 11
    static let compassValueSize: CGFloat = 18

    /// NDL 깜빡임의 최저 불투명도 — 보드 알람 펄스(0.86 ± 0.14)의 최저와 같은 0.72. 위험색 #FF5156이 검정 위 3.71:1로
    ///   3:1 위에 머문다(0.6이면 2.84:1). `DatumClassicScreenTests`가 상태색마다 최저점 대비를 잰다.
    static let blinkTroughOpacity: Double = 0.72

    /// 수심 숫자의 경보 펄스 — 보드 페이지(ScubaMainScreenV2 v5Flashing·판독부)와 같은 0.86 ± 0.14, 1.6 Hz. 최저점이
    ///   `blinkTroughOpacity`(0.72)와 같아 위험색이 3:1 위에 머문다. 뷰는 이 함수만 부르고, 테스트가 범위를 표본으로 잰다.
    static let alarmPulseMid: Double = 0.86
    static let alarmPulseAmplitude: Double = 0.14
    static let alarmPulseHz: Double = 1.6
    static func alarmPulseOpacity(at t: TimeInterval) -> Double {
        alarmPulseMid + sin(t * 2 * .pi * alarmPulseHz) * alarmPulseAmplitude
    }

    // MARK: 폭 맞춤 — 워치 런타임 글꼴(UIFont, SF Compact)로 잰다. 테스트도 같은 함수를 부른다.

    static func measuredWidth(_ text: String, size: CGFloat, weight: UIFont.Weight, monospacedDigits: Bool) -> CGFloat {
        let font = monospacedDigits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                                    : UIFont.systemFont(ofSize: size, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 방향 화살표는 값에서 크기를 얻는다(보드와 같은 규칙 — 값 높이의 약 0.85배).
    static func arrowSize(forValueSize size: CGFloat) -> CGFloat { (size * 0.6).rounded() }
    /// 화살표 자리(심볼 폭 + 간격) — SF Symbol은 UIFont로 잴 수 없어 보수적으로 글자 크기 전체를 잡는다.
    static func arrowSlot(forValueSize size: CGFloat) -> CGFloat { arrowSize(forValueSize: size) + valueUnitSpacing }

    /// 값의 글자 크기 — 기본 크기로 (앞 기호 + 값 + 단위)가 예산에 들어가면 기본, 아니면 `reducedValueSize`.
    static func valueSize(_ value: String, unit: String?, base: CGFloat, reduced: CGFloat = reducedValueSize,
                          weight: UIFont.Weight, textWidth: CGFloat,
                          leading: (CGFloat) -> CGFloat = { _ in 0 }) -> CGFloat {
        let unitWidth = unit.map { measuredWidth($0, size: unitSize, weight: .semibold, monospacedDigits: false) + valueUnitSpacing } ?? 0
        let needed = leading(base) + measuredWidth(value, size: base, weight: weight, monospacedDigits: true) + unitWidth
        return needed <= textWidth ? base : reduced
    }

    /// (앞 기호 + 값 + 단위)의 폭 — 테스트가 고른 크기에서도 예산 안인지 확인한다.
    static func valueRowWidth(_ value: String, unit: String?, size: CGFloat, weight: UIFont.Weight,
                              leading: (CGFloat) -> CGFloat = { _ in 0 }) -> CGFloat {
        let unitWidth = unit.map { measuredWidth($0, size: unitSize, weight: .semibold, monospacedDigits: false) + valueUnitSpacing } ?? 0
        return leading(size) + measuredWidth(value, size: size, weight: weight, monospacedDigits: true) + unitWidth
    }

    static func depthValueSize(for text: String) -> CGFloat {
        measuredWidth(text, size: depthValueSize, weight: .semibold, monospacedDigits: true) <= depthColumnWidth
            ? depthValueSize : depthValueSizeReduced
    }
}

// MARK: - 정지·감압 카드의 타일

/// 클래식의 안전정지·감압 카드(DiveMainView.safetyStopFooter · decoBottomCard)는 둥근 타일(바탕 + 색 테두리) 위에 그려진다.
///   Datum 클래식에서는 그 타일만 뺀다 — 안내 문구·카운트다운·스케줄·색(상태 술어)은 그대로다(기능 불변, 시각만).
///   이 카드들은 클래식 경로에서만 보인다(V5는 bottomOverride를 쓰지 않는다). 플래그가 꺼져 있으면 1 — 종전 그대로.
enum DatumClassicOverride {
    static var tileOpacity: Double { DatumClassicGate.isOn ? 0 : 1 }   // 2.2 (추가 결정 5): 클래식 판정은 DatumClassicGate 한 곳
}

// MARK: - 표시 모델

/// 한 칸(라벨 · 값 · 단위). 판정과 문자열은 호출부(ScubaMainScreenV2)의 기존 접근자에서 온다.
struct DatumClassicCell: Equatable {
    let label: String
    let value: String
    let unit: String?
    var labelColor: Color = DatumWatchPalette.label
    var valueColor: Color = .white
    let a11yLabel: String
    let a11yValue: String
}

/// 수심 옆 MAX 링(오너 추가 결정 5) — 종전 클래식 MaxDepthRing에 넘기는 네 값과 VoiceOver 두 값. 호출부(ScubaMainScreenV2.datumClassicBody)가
///   종전 링(legacyBody.depthSection)과 **같은 식**으로 만든다: 표시 항목은 displayConfig.maxRingField, 색은 displayConfig.maxRingColor,
///   진행률은 최대 수심일 때만 maxDepth / 40(그 밖의 항목은 0 — 빈 링).
struct DatumClassicRing: Equatable {
    let label: String
    let value: String
    let progress: Double
    let color: Color
    let a11yLabel: String
    let a11yValue: String
}

// MARK: - 화면

struct DatumClassicScreen: View {
    // 머리줄
    let title: String
    let heartRate: Int
    let showsDecoStatus: Bool
    let showsReadyStatus: Bool
    let isDebugMode: Bool
    let onDebugTap: (() -> Void)?

    // 수심 밴드
    let depthText: String
    let depthUnit: String
    let depthColor: Color
    /// 경보가 깜빡이는 중인지(호출부의 alarmFlashing — AOD는 false). 참이면 수심 숫자가 보드와 같은 펄스로 숨 쉰다.
    let depthFlashing: Bool
    let alarmCauseCode: String?
    let alarmCauseIcon: String?
    let alarmCauseColor: Color
    /// 수심 옆 MAX 링 — 종전 클래식과 같은 컴포넌트·크기·자리·사용자 설정(오너 추가 결정 5).
    let ring: DatumClassicRing

    // 상승 속도 | NDL
    let ascentText: String
    let ascentUnit: String
    let ascentSymbol: String?
    let ascentValueColor: Color
    let ascentArrowColor: Color
    let ndlText: String
    let ndlColor: Color
    let ndlWarningSymbol: String?
    let ndlBlinking: Bool
    let ndlA11yValue: Text

    // 크라운 페이지
    let pageIndex: Int
    let pageCount: Int
    let cards: [DatumClassicCell]
    let gasCode: String
    let oxygenPercent: Int
    let tankStartBar: Int
    let compassManager: CompassManager
    let fallbackHeading: Double
    let batteryPercent: Int
    let batteryIconName: String
    let batteryValueColor: Color
    let gfText: String

    /// 안전정지·감압 카드 — 있으면 페이지 밴드와 점 대신 그린다(종전 클래식과 같은 분기).
    let bottomOverride: AnyView?
    /// 화면 폭 — MAX 링을 종전과 같은 화면 x에 두는 데만 쓴다(ringMinX).
    var screenWidth: CGFloat = DatumClassicLayout.currentScreenWidth

    private typealias L = DatumClassicLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            header
                .frame(width: L.headerWidth, height: L.headerHeight, alignment: .leading)
                .offset(x: L.horizontalPadding, y: L.topInset)
            depthBand
                .frame(width: L.contentWidth, height: L.depthBandHeight, alignment: .topLeading)
                .offset(x: L.horizontalPadding, y: L.depthBandTop)
            maxRing
                .frame(width: L.ringDiameter, height: L.ringDiameter)
                .offset(x: L.ringMinX(screenWidth: screenWidth), y: L.ringMinY)
            hairline(y: L.instrumentBandTop - L.ruleBand / 2)
            instrumentBand
                .frame(width: L.contentWidth, height: L.instrumentBandHeight, alignment: .topLeading)
                .offset(x: L.horizontalPadding, y: L.instrumentBandTop)
            hairline(y: L.pageBandTop - L.ruleBand / 2)
            if let bottomOverride {
                bottomOverride
                    .frame(width: L.contentWidth, height: L.overrideBandHeight)
                    .offset(x: L.horizontalPadding, y: L.pageBandTop)
            } else {
                // 칸 내용은 밴드의 세로 가운데 — 밴드가 점 바로 위(y 237)까지 오므로 값 아래에 빈 띠가 남지 않는다(종전 타일과 같은 자리).
                pageBand
                    .frame(width: L.contentWidth, height: L.pageBandHeight, alignment: .leading)
                    .offset(x: L.horizontalPadding, y: L.pageBandTop)
                pageDots
                    .frame(width: L.canvasWidth, height: L.dotSize)
                    .offset(y: L.dotsTop)
            }
        }
        .frame(width: L.canvasWidth, height: L.canvasHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: 머리줄

    /// 상태(DECO/READY)가 붙거나 제목이 시계 앞(x 142)까지 들어가지 않으면 **고정 문구인 제목이 자리를 내준다** —
    ///   실시간 값인 심박과 상태는 남는다(종전 클래식 규칙의 연장). ViewThatFits는 잘라 내지 않고 다음 후보를 고른다.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(showsTitle: !(showsDecoStatus || showsReadyStatus))
            headerRow(showsTitle: false)
        }
    }

    private func headerRow(showsTitle: Bool) -> some View {
        HStack(spacing: L.headerSpacing) {
            HStack(spacing: L.headerSpacing) {
                Image(systemName: "water.waves")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isDebugMode ? DatumWatchPalette.caution : DatumWatchPalette.accent)
                    .frame(width: L.headerIconSlot, alignment: .leading)
                if showsTitle {
                    Text(title)
                        .font(.system(size: L.titleSize, weight: .semibold))
                        .foregroundColor(isDebugMode ? DatumWatchPalette.caution : DatumWatchPalette.accent)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if isDebugMode { onDebugTap?() } }

            if heartRate > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: L.heartGlyphSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.heart)
                    Text("\(heartRate)")
                        .font(.system(size: L.heartValueSize, weight: .semibold))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.leading, 2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("a11y.heart_rate".localized))
                .accessibilityValue(Text("\(heartRate)"))
            }
            // 상태는 바탕 없는 글자다(워치 원인 칩처럼) — DECO는 위험색(상태 술어), READY는 액센트(상태가 아니라 모드).
            if showsDecoStatus {
                statusText("DECO", color: DatumWatchPalette.critical, icon: "exclamationmark.octagon.fill")
            }
            if showsReadyStatus {
                statusText("READY", color: DatumWatchPalette.accent, icon: nil)
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusText(_ code: String, color: Color, icon: String?) -> some View {
        HStack(spacing: 2) {
            if let icon {
                Image(systemName: icon).font(.system(size: L.statusSize - 1, weight: .bold))
            }
            Text(code)
                .font(.system(size: L.statusSize, weight: .heavy))
                .kerning(0.3)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundColor(color)
        .padding(.leading, 2)
    }

    // MARK: 수심 밴드

    private var depthBand: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // 라벨 줄 — 원인 칩이 있으면 **덮는다**(opacity 0): 라벨이 계속 행 높이를 정해 60pt 숫자가 칩과 함께 흔들리지 않는다.
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("label.depth".localized)
                        .font(.system(size: L.labelSize, weight: .heavy))
                        .foregroundColor(DatumWatchPalette.label)
                        .lineLimit(1)
                        .fixedSize()
                    Text(depthUnit)
                        .font(.system(size: L.depthUnitSize, weight: .bold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
                .opacity(alarmCauseCode == nil ? 1 : 0)
                .accessibilityHidden(alarmCauseCode != nil)
                .overlay(alignment: .leading) {
                    if let code = alarmCauseCode {
                        V5AlarmCauseChip(code: code, icon: alarmCauseIcon, color: alarmCauseColor)
                            .fixedSize()
                    }
                }

                Text(depthText)
                    .font(.system(size: L.depthValueSize(for: depthText), weight: .semibold))
                    .foregroundColor(depthColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .animation(.none, value: depthText)
                    .modifier(DatumAlarmPulse(active: depthFlashing))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("a11y.current_depth".localized))
                    .accessibilityValue(Text("\(depthText) \(depthUnit)"))
            }
            .frame(width: L.depthColumnWidth, alignment: .topLeading)
        }
    }

    /// 종전 클래식의 MAX 링 컴포넌트를 **그대로** 쓴다(오너 추가 결정 5) — 다시 그리지 않는다. VoiceOver도 종전 링과 같다
    ///   (항목에서 온 라벨·값 — v1.1.7 감사: 링을 수온·심박으로 바꾼 사용자에게 '최대 수심'으로 읽히던 결함).
    private var maxRing: some View {
        MaxDepthRing(label: ring.label, value: ring.value, progress: ring.progress, ringColor: ring.color)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(ring.a11yLabel))
            .accessibilityValue(Text(ring.a11yValue))
    }

    // MARK: 상승 속도 | NDL

    private var instrumentBand: some View {
        let ascentSize = L.valueSize(ascentText, unit: ascentUnit, base: L.instrumentValueSize, weight: .semibold,
                                     textWidth: L.ascentTextWidth,
                                     leading: { ascentSymbol == nil ? 0 : L.arrowSlot(forValueSize: $0) })
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("label.ascent_rate".localized)
                    .font(.system(size: L.labelSize, weight: .heavy))
                    .foregroundColor(DatumWatchPalette.label)
                    .lineLimit(1)
                    .fixedSize()
                HStack(alignment: .firstTextBaseline, spacing: L.valueUnitSpacing) {
                    if let sym = ascentSymbol {
                        Image(systemName: sym)
                            .font(.system(size: L.arrowSize(forValueSize: ascentSize), weight: .bold))
                            .foregroundColor(ascentArrowColor)
                    }
                    Text(ascentText)
                        .font(.system(size: ascentSize, weight: .semibold))
                        .foregroundColor(ascentValueColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .animation(.none, value: ascentText)
                    Text(ascentUnit)
                        .font(.system(size: L.unitSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("a11y.ascent_rate".localized))
                .accessibilityValue(Text("\(ascentText) \(ascentUnit)"))
            }
            .padding(.horizontal, L.cellInset)
            .frame(width: L.ascentCellWidth, alignment: .topLeading)

            verticalRule(height: L.instrumentBandHeight - 6, top: 3)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("label.ndl".localized)
                        .font(.system(size: L.labelSize, weight: .heavy))
                        .foregroundColor(DatumWatchPalette.label)
                        .lineLimit(1)
                        .fixedSize()
                    // 색맹 대비 중복 신호 — 보드와 같은 삼각형(위험 임계, v5NdlWarningSymbol).
                    if let warn = ndlWarningSymbol {
                        Image(systemName: warn)
                            .font(.system(size: L.labelSize - 1, weight: .bold))
                            .foregroundColor(ndlColor)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: L.valueUnitSpacing) {
                    Text(ndlText)
                        .font(.system(size: L.instrumentValueSize, weight: .semibold))
                        .foregroundColor(ndlColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(ndlBlinking ? L.blinkTroughOpacity : 1.0)
                        .animation(.none, value: ndlText)
                    Text("min")
                        .font(.system(size: L.unitSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, L.cellInset)
            .frame(width: L.ndlCellWidth - 0.7, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("a11y.ndl".localized))
            .accessibilityValue(ndlA11yValue)
        }
    }

    // MARK: 크라운 페이지

    @ViewBuilder
    private var pageBand: some View {
        switch pageIndex {
        case 1: gasPage
        case 2: compassPage
        case 3: systemPage
        default: cardsPage
        }
    }

    /// 0: 사용자 3칸 — 세로 헤어라인으로만 나눈다(박스·바탕 없음). 헤어라인은 밴드 위아래 3pt 안쪽까지, 칸 내용은 그 사이 세로 가운데
    ///   (종전 클래식 타일의 내용 자리와 같다 — 오너 추가 결정 5 '하단 여백').
    private var cardsPage: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(cards.prefix(3).enumerated()), id: \.offset) { index, card in
                if index > 0 { pageRule }
                cellView(card,
                         valueSize: L.valueSize(card.value, unit: card.unit, base: L.pageValueSize, reduced: L.pageReducedValueSize,
                                                weight: .regular, textWidth: L.pageTextWidth))
                    .frame(width: L.pageCellWidth - (index > 0 ? 0.7 : 0), alignment: .leading)
            }
        }
    }

    /// 페이지 밴드의 세로 헤어라인 — 밴드 높이에서 위아래 3pt씩 뺀 길이(가운데 정렬 스택 안에서 밴드 위아래 3pt 안쪽에 놓인다).
    private var pageRule: some View {
        Rectangle()
            .fill(DatumWatchPalette.rule)
            .frame(width: 0.7, height: L.pageRuleHeight)
    }

    /// 1: 호흡 가스 — 두 줄(열을 나누면 pl 'BAR POCZĄTKOWY'가 들어가지 않는다 — 구조로 맞춘다, P09).
    ///   혼합 코드는 가스 잉크, 시작 압력은 **설정 상수**라 회색(실시간 잔압처럼 읽히지 않게 — 종전 v2.1 결정 그대로).
    private var gasPage: some View {
        VStack(alignment: .leading, spacing: L.gasRowSpacing) {
            Text("label.gas".localized)
                .font(.system(size: L.labelSize, weight: .heavy))
                .foregroundColor(DatumWatchPalette.label)
                .lineLimit(1)
                .fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(gasCode)
                    .font(.system(size: L.gasValueSize, weight: .semibold))
                    .foregroundColor(DatumWatchPalette.gas)
                    .lineLimit(1)
                    .fixedSize()
                Text(Self.gasDetailText(oxygenPercent: oxygenPercent))
                    .font(.system(size: L.gasDetailSize, weight: .medium))
                    .foregroundColor(DatumWatchPalette.unit)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("label.tank_start".localized)
                    .font(.system(size: L.labelSize, weight: .heavy))
                    .foregroundColor(DatumWatchPalette.label)
                    .lineLimit(1)
                    .fixedSize()
                HStack(alignment: .firstTextBaseline, spacing: L.valueUnitSpacing) {
                    Text("\(tankStartBar)")
                        .font(.system(size: L.tankValueSize, weight: .regular))
                        .foregroundColor(DatumWatchPalette.unit)   // 설정 상수 — 의미색·흰색 금지(측정값이 아니다)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Text("bar")
                        .font(.system(size: L.unitSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, L.cellInset)
        .padding(.top, L.gasRowSpacing)
    }

    /// 'O₂ 32% · N₂ 68%' — 테스트가 같은 문자열을 잰다.
    static func gasDetailText(oxygenPercent: Int) -> String {
        "O₂ \(oxygenPercent)% · N₂ \(100 - oxygenPercent)%"
    }

    /// 2: 나침반 — 유효성 게이트는 DatumCompassCard 안(V5 페이지·종전 카드와 같은 술어).
    private var compassPage: some View {
        DatumCompassCard(compassManager: compassManager, fallbackHeading: fallbackHeading)
            .padding(.horizontal, L.cellInset)
    }

    /// 3: 시스템 — 배터리 · 가스 · GF. 배터리 값은 20 % 미만일 때만 상태색(호출부 batteryColor 술어).
    private var systemPage: some View {
        let batteryText = "\(batteryPercent)%"
        let gas = DatumClassicCell(label: "label.gas".localized, value: gasCode, unit: nil,
                                   valueColor: DatumWatchPalette.gas,
                                   a11yLabel: "label.gas".localized, a11yValue: gasCode)
        let gf = DatumClassicCell(label: "GF", value: gfText, unit: nil, a11yLabel: "GF", a11yValue: gfText)
        return HStack(alignment: .center, spacing: 0) {
            // 보이는 라벨은 배터리 글리프다(새 문자열 없음). VoiceOver는 기존 'BATTERY %d%%' 키를 읽는다.
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: batteryIconName)
                    .font(.system(size: L.labelSize, weight: .semibold))
                    .foregroundColor(DatumWatchPalette.label)
                    .frame(height: 13, alignment: .leading)
                Text(batteryText)
                    .font(.system(size: L.valueSize(batteryText, unit: nil, base: L.pageValueSize, reduced: L.pageReducedValueSize,
                                                    weight: .regular, textWidth: L.pageTextWidth),
                                  weight: .regular))
                    .foregroundColor(batteryValueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, L.cellInset)
            .frame(width: L.pageCellWidth, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: "battery.caution_warning".localized, batteryPercent)))
            pageRule
            cellView(gas, valueSize: L.valueSize(gas.value, unit: nil, base: L.pageValueSize, reduced: L.pageReducedValueSize,
                                                 weight: .regular, textWidth: L.pageTextWidth))
                .frame(width: L.pageCellWidth - 0.7, alignment: .leading)
            pageRule
            cellView(gf, valueSize: L.valueSize(gf.value, unit: nil, base: L.pageValueSize, reduced: L.pageReducedValueSize,
                                                weight: .regular, textWidth: L.pageTextWidth))
                .frame(width: L.pageCellWidth - 0.7, alignment: .leading)
        }
    }

    /// 페이지 점 — 보드와 같이 활성 흰색·비활성 회색(액센트 색 점 없음).
    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(0..<pageCount, id: \.self) { i in
                Circle()
                    .fill(i == pageIndex ? Color.white : Color.white.opacity(0.25))
                    .frame(width: i == pageIndex ? L.dotSize : L.dotSize - 1,
                           height: i == pageIndex ? L.dotSize : L.dotSize - 1)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: 공통 조각

    /// 한 칸 — 라벨 왼쪽 위, 값 그 아래, 단위는 값 옆 회색(보드 셀과 같은 구조, P07).
    private func cellView(_ cell: DatumClassicCell, valueSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(cell.label)
                .font(.system(size: L.labelSize, weight: .heavy))
                .foregroundColor(cell.labelColor)
                .lineLimit(1)
                .fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: L.valueUnitSpacing) {
                Text(cell.value)
                    .font(.system(size: valueSize, weight: .regular))
                    .foregroundColor(cell.valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                if let unit = cell.unit {
                    Text(unit)
                        .font(.system(size: L.unitSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .padding(.leading, L.cellInset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(cell.a11yLabel))
        .accessibilityValue(Text(cell.a11yValue))
    }

    private func verticalRule(height: CGFloat, top: CGFloat) -> some View {
        Rectangle()
            .fill(DatumWatchPalette.rule)
            .frame(width: 0.7, height: height)
            .padding(.top, top)
    }

    private func hairline(y: CGFloat) -> some View {
        Rectangle()
            .fill(DatumWatchPalette.rule)
            .frame(width: L.contentWidth, height: 0.7)
            .offset(x: L.horizontalPadding, y: y)
    }
}

// MARK: - 나침반 카드(Datum)

/// Datum 클래식 나침반 페이지 — **여기서만** CompassManager를 관찰한다(30 Hz가 화면 전체를 다시 그리지 않게).
///   판독 규칙은 종전 클래식 카드(V5CompassCardContent)의 순수 함수를 그대로 쓴다: 무효 방위는 '--°'(흐린 회색),
///   방위 문자 없음, 테이프 0.28 — CompassValidityTests V9가 이 선언의 isHeadingValid 게이트를 확인한다.
struct DatumCompassCard: View {
    @ObservedObject var compassManager: CompassManager
    let fallbackHeading: Double

    private var liveHeading: Double {
        compassManager.isAvailable ? compassManager.heading : fallbackHeading
    }
    private var normalizedHeading: Int {
        Int((liveHeading.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360))
    }
    private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("label.compass".localized)
                    .font(.system(size: DatumClassicLayout.labelSize, weight: .heavy))
                    .foregroundColor(DatumWatchPalette.label)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 4)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(V5CompassCardContent.readoutDigits(normalizedHeading, isValid: headingIsValid))
                        .font(.system(size: DatumClassicLayout.compassValueSize, weight: .semibold))
                        .foregroundColor(headingIsValid ? .white : DatumWatchPalette.unit)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Text("°")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                }
                Text(V5CompassCardContent.readoutCardinal(liveHeading, isValid: headingIsValid))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DatumWatchPalette.accent)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("label.compass".localized))
            .accessibilityValue(headingIsValid
                                ? Text("\(normalizedHeading)°, \(V5CompassCardContent.cardinal(liveHeading))")
                                : Text("compass.unavailable".localized))

            DatumCompassTape(heading: liveHeading)
                .opacity(V5CompassCardContent.tapeOpacity(isValid: headingIsValid))
                .accessibilityHidden(true)
        }
    }
}

/// 나침반 테이프 — 종전 CompassTapeBar와 같은 눈금 기하(0.5°/pt, 5° 눈금, 30° 라벨)를 SF 기본체·흰 눈금·보드 블루 지표로.
///   그림자와 시안 방위 문자는 없다(N은 크기로만 강조).
struct DatumCompassTape: View {
    let heading: Double

    static func label(_ deg: Int) -> String? {
        switch deg {
        case 0: return "N"
        case 90: return "E"
        case 180: return "S"
        case 270: return "W"
        default: return deg % 30 == 0 ? "\(deg)" : nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let centerY = geo.size.height / 2
            let degreesPerPoint = 0.5
            let halfRange = width * degreesPerPoint / 2
            let h = (heading.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            ZStack {
                ForEach(Array(stride(from: -180.0, through: 180.0, by: 5.0)), id: \.self) { tick in
                    if abs(tick) < halfRange + 10 {
                        let absolute = (tick + h + 360).truncatingRemainder(dividingBy: 360)
                        let x = width / 2 + CGFloat(tick / degreesPerPoint)
                        let cardinal = absolute.truncatingRemainder(dividingBy: 90) < 2.5
                        let major = absolute.truncatingRemainder(dividingBy: 30) < 2.5
                        Rectangle()
                            .fill(Color.white.opacity(cardinal ? 1.0 : (major ? 0.8 : 0.3)))
                            .frame(width: cardinal ? 1.5 : (major ? 1 : 0.7), height: cardinal ? 12 : (major ? 9 : 4))
                            .position(x: x, y: centerY + (cardinal || major ? 2 : 5))
                    }
                }
                ForEach(-2...2, id: \.self) { idx in
                    let base = (Int(h) / 30) * 30 + idx * 30
                    let normal = ((base % 360) + 360) % 360
                    let offset = Double(base) - h
                    if let text = Self.label(normal), abs(offset) < halfRange + 10 {
                        let isCardinal = normal % 90 == 0
                        Text(text)
                            .font(.system(size: normal == 0 ? 12 : (isCardinal ? 11 : 9),
                                          weight: isCardinal ? .bold : .medium))
                            .foregroundColor(isCardinal ? .white : DatumWatchPalette.unit)
                            .position(x: width / 2 + offset / degreesPerPoint, y: centerY - 10)
                    }
                }
                Path { p in
                    p.move(to: CGPoint(x: 4, y: 6))
                    p.addLine(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: 8, y: 0))
                    p.closeSubpath()
                }
                .fill(DatumWatchPalette.accent)
                .frame(width: 8, height: 6)
                .position(x: width / 2, y: centerY + 13)
            }
        }
        .frame(height: 36)
        .clipped()
    }
}

// MARK: - 경보 펄스

/// 수심 숫자의 경보 펄스(보드와 같은 규칙) — 깜빡이는 동안에만 TimelineView를 쓴다(평상시 정적, 배터리). 값은 최저 0.72로
///   언제나 읽힌다(CLAUDE.md 'Alarm flashing never dims a value below readable').
struct DatumAlarmPulse: ViewModifier {
    let active: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in
                content.opacity(DatumClassicLayout.alarmPulseOpacity(at: context.date.timeIntervalSinceReferenceDate))
            }
        } else {
            content
        }
    }
}
