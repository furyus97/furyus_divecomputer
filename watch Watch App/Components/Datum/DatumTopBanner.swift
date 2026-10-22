//
//  DatumTopBanner.swift
//  watch Watch App
//
//  2.2 (오너 추가 결정 5, 2026-09-28 — Datum 클래식을 켜기 전 필수 항목): Datum 클래식의 상단 배너 세 개(알람 · 안전정지 미완료 ·
//  배터리). 첫 재도안은 이 셋을 손대지 않아, Datum 화면 위에 종전의 **채운 띠**가 그대로 그려졌고 스택이 안전 영역 기준 y 4에
//  있어 **시스템 시계 밑으로** 들어갔다 — 실오버레이 캡처(datum_compare classic_critical_on)에서 치명 문구 끝이 시계 '11:48'에 덮였다.
//
//  바꾼 것 — 생김새와 자리. 무엇이 언제 뜨는지(게이트·문구·레벨·점멸 여부·탭 확인)는 DiveMainView의 종전 코드가 그대로 정한다.
//    · 채운 면 없음(Datum P04). 상태색은 글자·글리프와 그 아래 **상태색 헤어라인**에만 — 보드의 밴드 규칙선과 같은 문법이다.
//      배너 뒤는 캔버스와 같은 **순수 검정**으로 가린다(가림막). 검정 위 검정이라 면으로 보이지 않고, 가려진 머리줄 글자가 배너
//      글자 사이로 비치지 않게 할 뿐이다 — 종전 채운 띠가 하던 가림을 색 없이 한다.
//    · 첫 줄은 머리줄 자리(y 17..29, x 8..142 — 머리줄과 같은 시계 앞 끝 = ClassicTopBannerLayout.clockReserve 63)에, 나머지는
//      시계 아래(y ≥ 34 — 문서 시계 y 28 · 울트라 3 캡처 실측 33.5)에 **내용 폭 전체**(x 8..197)로 놓는다. 줄 나누기는 155 수정의
//      ClassicTopBannerLayout.split을 그대로 쓴다(가장 긴 앞부분 · 한중일 글자 사이 · 행두 금지 · 글자를 버리지 않는다).
//    · 둘째 줄을 첫 줄 글자에 맞춰 들이지 않는다(글리프 아래에서 시작) — 들이면 14개 언어 × m/ft 중 24개 배치가 세 줄이 되어 60pt 수심
//      숫자(글리프 위끝 y 60.7)에 닿는다. 들이지 않으면 모든 실제 문구가 두 줄 안이다(DatumTopBannerTests가 워치 UIFont로 잰다).
//    · 한 줄 배너는 머리줄만 덮는다 — 헤어라인이 y 29.9..30.9라 수심 라벨·원인 칩 줄(칩 위끝 y 31.7)은 그대로 보인다.
//    · 확인(acknowledge)하면 **앞 글리프가 체크로 바뀐다**(같은 상태색). 종전 배너는 줄 끝에 체크를 붙여 첫 줄이 체크 자리만큼 좁아졌고
//      탭할 때 글이 다시 흘렀다 — pl·ru의 긴 치명 문구 몇은 체크를 붙이면 세 줄이 된다. 글리프 칸을 쓰면 글은 절대 다시 흐르지 않고,
//      체크가 눈이 먼저 가는 줄 머리에 온다. 위험도는 글자색(빨강/주황)과 문구가 그대로 싣는다.
//    · 점멸은 수심 숫자와 같은 DatumAlarmPulse(0.86 ± 0.14, 1.6 Hz, 최저 0.72)를 글자·글리프·헤어라인에 — 가림막은 늘 불투명이라
//      뒤가 비치지 않는다. 위험색 #FF5156은 최저점에서 검정 위 3.71:1(3:1 위)이다.
//    · 글꼴은 Datum과 같은 SF 기본체 10pt heavy(rounded 아님). 조용한 축소는 없다 — 첫 낱말이 첫 줄에 들어가지 않는 문구(오늘은
//      없다)는 첫 줄을 글리프만 두고 전부 시계 아래 줄로 보낸다(DatumTopBannerLayout.lines의 fallback).
//
//  기하는 DatumClassicScreen의 캔버스(205×251) 좌표다. 화면이 더 넓으면(울트라 3 211pt) 캔버스가 가운데 놓이므로(canvasOriginX)
//  배너도 같은 만큼 들어간다 — 배너의 왼쪽 끝이 Datum 머리줄·헤어라인의 x 8과 같다. 세로는 캔버스 위끝이 화면 위끝이다.
//  2.2 리뷰(2026-09-28): 캔버스 좌표는 **배너만** 쓴다. 스택은 위 안전 영역만 무시하고(y 17), 좌우 안전 영역은 배너가 제 몸에서
//  무시한다(`.ignoresSafeArea(edges: .horizontal)` — Datum 클래식의 스택은 좌우 여백 0이라 배너가 안전 영역 경계에 닿는다). 같은 스택의
//  토스트·HealthKit 안내는 DatumClassicToastPlacement로 종전 자리(위끝 y 20 · 좌우 여백 4)에 선다 — 첫 판은 스택 전체를 캔버스 좌표로
//  옮겨 토스트가 시계 쪽으로 3pt 올라가고 좌우로 넓어졌다.
//

import SwiftUI
import UIKit
#if os(watchOS)
import WatchKit
#endif

enum DatumTopBannerLayout {
    private typealias C = DatumClassicLayout

    // MARK: 캔버스 좌표

    /// 첫 줄의 위끝 — 머리줄(y 16..32) 안. 오버레이 스택의 위 여백이 이 값이다(위 안전 영역 무시와 짝, DiveMainView).
    static let headTop: CGFloat = 17
    /// 같은 스택의 토스트·HealthKit 안내를 내리는 거리 — 스택 위끝(headTop 17)에서 종전 토스트 위끝(ClassicTopBannerLayout.stackTop 20 —
    ///   Datum OFF 클래식과 같고, 울트라 3에서는 155 Datum의 안전 영역 16 + 4와도 같다)까지. 토스트가 배너 아래에 올 때는 스택 간격 4에
    ///   이 3이 더해질 뿐이다.
    static var toastTopCompensation: CGFloat { ClassicTopBannerLayout.stackTop - headTop }
    /// 둘째 줄의 위끝 — 시스템 시계 아래(문서 y 28, 울트라 3 캡처 실측 33.5를 올림). 둘째 줄은 내용 폭 전체를 쓴다.
    static let restTop: CGFloat = 34
    /// 마지막 줄과 상태색 헤어라인 사이.
    static let ruleGap: CGFloat = 1
    static let ruleThickness: CGFloat = 1
    /// 가림막이 첫 줄 위로 더 덮는 높이(머리줄 위끝 y 16보다 위까지 — 머리줄 글자의 안티앨리어싱까지 가린다).
    static let backingBleedTop: CGFloat = 2
    /// 가림막이 헤어라인 아래로 더 덮는 높이 — 한 줄 배너에서 머리줄 제목의 내림 획(fr 'Plongée'의 g, 아래끝 ≈ y 31.2)까지 가리되
    ///   원인 칩(위끝 y 31.69)에는 닿지 않는다(헤어라인 아래끝 30.93 + 0.5 = 31.43).
    static let backingBleedBottom: CGFloat = 0.5
    /// 가림막이 왼쪽으로 더 덮는 폭(머리줄 물결 글리프의 왼쪽 끝 안티앨리어싱까지). 오른쪽으로는 번지지 않는다 — 첫 줄 상자의 오른쪽 끝
    ///   (x 142)이 곧 시계 앞 8pt 선이다.
    static let backingBleedSide: CGFloat = 1

    /// 배너의 왼쪽 끝 = Datum 머리줄·헤어라인의 왼쪽 끝(x 8).
    static var leftX: CGFloat { C.horizontalPadding }
    /// 첫 줄 상자의 오른쪽 끝 = Datum 머리줄의 오른쪽 끝(x 142 = 205 − ClassicTopBannerLayout.clockReserve).
    static var headRightX: CGFloat { C.headerMaxX }
    /// 둘째 줄 상자의 오른쪽 끝(x 197 = 캔버스 − 8).
    static var rightX: CGFloat { C.canvasWidth - C.horizontalPadding }
    static var headBoxWidth: CGFloat { headRightX - leftX }   // 134
    static var fullBoxWidth: CGFloat { rightX - leftX }       // 189

    // MARK: 글자·글리프

    static let fontSize: CGFloat = 10
    static let iconSize: CGFloat = 9
    /// 글리프를 배너 왼쪽 끝(x 8)에서 들이는 거리. 첫 줄은 디스플레이의 **왼쪽 위 둥근 모서리** 옆(화면 y 17..29)이라, x 8에 붙은 9pt 원형
    ///   글리프(경고 exclamationmark.circle.fill)와 배터리 글리프는 위 왼쪽 호가 모서리 밖이었다 — 울트라 3(캔버스 원점 3, 글리프 화면 x 11)
    ///   캡처마다 마스크 밖 13 px. 첫 수정의 2pt는 울트라 3 마스크로만 맞췄다. 울트라 1·2(205pt, 원점 0이라 글리프가 x 10)는 모서리가 약
    ///   1.5pt 더 조이는 대신 글리프가 3pt 더 왼쪽이라, 2pt에서도 원형·배터리 글리프가 약 0.5pt 밖이었다(2.2 리뷰 — Xcode의 기기 화면 마스크
    ///   PDF로 잰 곡선). 3pt면 두 화면 모두 곡선 안이다(205: 최소 여유 0.50pt, 211: 2.13pt — DatumTopBannerTests가 ImageRenderer로 잰다).
    ///   글자 자리는 그대로다 — 들인 만큼 글리프와 글자 사이(iconSpacing)를 4 → 1로 줄여 첫 줄 글자의 x와 폭(headTextWidth)이 종전과 같다
    ///   (줄 나누기가 바뀌지 않는다). 글리프 칸에는 글리프보다 넓은 여유가 조금 있어(경고 11 − 10.5) 눈에 보이는 틈은 1pt보다 크다.
    static let glyphInset: CGFloat = 3
    static let iconSpacing: CGFloat = 1
    /// 확인하면 앞 글리프 자리에 그리는 체크.
    static let acknowledgedIcon = "checkmark"
    /// 둘째 줄 이후의 줄 수 상한 — 실제 문구는 한 줄(테스트가 고정한다). 두 줄은 방어선이다: 아래끝 34 + 2 × 11.93 + 1 + 1 + 0.5 ≈ 60.4로
    ///   수심 숫자 글리프 위끝(y 60.7)보다 위다.
    static let restLineLimit = 2

    /// 뷰와 측정이 같은 글꼴 — SwiftUI `.system(size: 10, weight: .heavy)`(워치 SF Compact, rounded 아님).
    static let measuringFont: UIFont = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
    static var lineHeight: CGFloat { measuringFont.lineHeight }
    static func measure(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: measuringFont]).width
    }
    /// 첫 줄과 둘째 줄 사이 — 둘째 줄이 restTop에서 시작하게.
    static var restGap: CGFloat { restTop - headTop - lineHeight }

    // MARK: 폭

    /// 첫 줄 글자 폭 = 첫 줄 상자 − 글리프 들임 − 글리프 칸 − 간격.
    static func headTextWidth(iconWidth: CGFloat) -> CGFloat { headBoxWidth - glyphInset - iconWidth - iconSpacing }
    /// 둘째 줄 글자 폭 = 내용 폭 전체(글리프 아래에서 시작한다).
    static var restTextWidth: CGFloat { fullBoxWidth }

    /// 캔버스의 화면 x — DatumClassicScreen과 같은 값(205pt 캔버스를 가운데 둔다, 울트라 3 211pt에서 3).
    static func canvasOriginX(screenWidth: CGFloat) -> CGFloat { C.canvasOriginX(screenWidth: screenWidth) }
    static var currentScreenWidth: CGFloat { C.currentScreenWidth }

    // MARK: 줄 나누기

    struct Lines: Equatable {
        /// 시계 왼쪽 첫 줄(글리프 뒤). fallback이면 빈 문자열 — 첫 줄은 글리프만.
        let head: String
        /// 시계 아래 줄(내용 폭 전체). 없으면 빈 문자열.
        let rest: String
        /// 첫 낱말조차 첫 줄에 들어가지 않아 전부 둘째 줄로 보냈다(실제 문구에서는 도달하지 않는다 — 테스트가 확인).
        let fallback: Bool
    }

    /// 1pt 여유: 측정과 렌더의 반올림 차이로 줄이 넘치지 않게(ClassicTopBannerLayout.lines와 같다). 확인 여부는 줄 나누기에 들어가지
    ///   않는다 — 체크가 글리프 칸을 쓰므로 탭해도 글이 다시 흐르지 않는다.
    static func lines(for text: String, iconWidth: CGFloat,
                      measure: (String) -> CGFloat = DatumTopBannerLayout.measure) -> Lines {
        let l = ClassicTopBannerLayout.split(text, headWidth: headTextWidth(iconWidth: iconWidth) - 1, measure: measure)
        if l.headScaled || l.characterBreak {
            return Lines(head: "", rest: text, fallback: true)
        }
        return Lines(head: l.head, rest: l.rest, fallback: false)
    }

    /// 상태색 헤어라인(과 둘째 줄 가림막)의 폭 — 한 줄이면 첫 줄 상자, 여러 줄이면 첫 줄 상자와 둘째 줄 글자 중 넓은 쪽(내용 폭 전체가
    ///   상한). 짧은 둘째 줄은 링 쪽으로 뻗지 않는다.
    static func ruleWidth(_ lines: Lines, measure: (String) -> CGFloat = DatumTopBannerLayout.measure) -> CGFloat {
        guard !lines.rest.isEmpty else { return headBoxWidth }
        return min(fullBoxWidth, max(headBoxWidth, ceil(measure(lines.rest))))
    }

    /// 배너(스택 한 칸)의 높이 — 첫 줄 + (둘째 줄) + 헤어라인. 가림막의 위아래 번짐은 포함하지 않는다(배경은 프레임 밖으로 그린다).
    static func height(restLines: Int) -> CGFloat {
        lineHeight + (restLines > 0 ? restGap + CGFloat(restLines) * lineHeight : 0) + ruleGap + ruleThickness
    }
}

/// 상태색 — 술어(레벨) 뒤에서만(CLAUDE.md 'semantic colors are state-only'). 수심 숫자의 경보색(v5DepthAlarmColor)과 같은 대응:
///   critical 위험색, warning 주의색. 배너는 warning 이상에서만 뜨지만(게이트는 DiveMainView), 표는 모든 레벨을 덮는다.
enum DatumTopBannerTone {
    static func alarm(_ level: AlarmLevel) -> Color {
        switch level {
        case .critical: return DatumWatchPalette.critical
        case .warning, .caution: return DatumWatchPalette.caution
        case .info: return DatumWatchPalette.accent
        }
    }
    /// 배터리 — ≤ 5 % critical 위험색, 그 위(≤ 10 · ≤ 20 %)는 주의색(Ready 점검표 ReadyPreDiveSeverity.color와 같은 두 색).
    static func battery(_ level: AlarmLevel) -> Color {
        level == .critical ? DatumWatchPalette.critical : DatumWatchPalette.caution
    }
    /// 안전정지 미완료 — 주의(AlarmEngine의 CAUTION 이중 햅틱과 같은 등급).
    static var safetyStopIncomplete: Color { DatumWatchPalette.caution }
}

/// 가림막 — 첫 줄 상자(머리줄 자리)와 둘째 줄 상자의 합집합, 순수 검정. 위로 bleedTop, 아래로 bleedBottom, 왼쪽으로 bleedSide만큼 번진다.
///   둘째 줄이 없으면 첫 줄 상자가 헤어라인까지 내려온다(글자와 헤어라인 사이로 머리줄 글자가 비치지 않게). 둘째 줄이 있으면 첫 줄
///   상자는 둘째 줄 위끝(y 34)까지, 둘째 줄 상자는 그 아래부터다 — 첫 줄 상자 밖(x > 142)은 y 34 위를 칠하지 않는다(시계 자리에는
///   검정도 그리지 않는다).
struct DatumTopBannerBackingShape: Shape {
    /// 첫 줄 상자 폭(번짐 제외)과, 둘째 줄이 있을 때 첫 줄 상자의 높이(= restTop − headTop).
    var headWidth: CGFloat
    var headHeight: CGFloat
    /// 둘째 줄 상자 폭(번짐 제외) — 0이면 둘째 줄 없음.
    var restWidth: CGFloat
    var bleedTop: CGFloat
    var bleedBottom: CGFloat
    var bleedSide: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let headBottom = restWidth > 0 ? rect.minY + headHeight : rect.maxY + bleedBottom
        p.addRect(CGRect(x: rect.minX - bleedSide, y: rect.minY - bleedTop,
                         width: headWidth + bleedSide, height: headBottom - (rect.minY - bleedTop)))
        if restWidth > 0 {
            p.addRect(CGRect(x: rect.minX - bleedSide, y: rect.minY + headHeight,
                             width: restWidth + bleedSide, height: max(0, rect.maxY + bleedBottom - (rect.minY + headHeight))))
        }
        return p
    }
}

/// Datum 클래식 상단 배너 하나 — 첫 줄은 머리줄 자리(시계 왼쪽), 나머지는 시계 아래 내용 폭 전체. 상태색 글자·글리프·헤어라인, 검정 가림막.
struct DatumTopBanner: View {
    let text: String
    let icon: String
    let iconWidth: CGFloat
    /// 상태색 — 호출부가 DatumTopBannerTone에서 넘긴다.
    let color: Color
    /// 점멸 중인가(호출부의 alarmBanner.isFlashing — 확인하면 멈춘다).
    var flashing: Bool = false
    /// 확인했는가 — 앞 글리프가 체크로 바뀐다(줄 나누기는 그대로).
    var acknowledged: Bool = false
    var screenWidth: CGFloat = DatumTopBannerLayout.currentScreenWidth

    private typealias L = DatumTopBannerLayout

    var body: some View {
        let lines = L.lines(for: text, iconWidth: iconWidth)
        let rule = L.ruleWidth(lines)
        let font = Font.system(size: L.fontSize, weight: .heavy)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: L.iconSpacing) {
                Image(systemName: acknowledged ? L.acknowledgedIcon : icon)
                    .font(.system(size: L.iconSize, weight: .bold))
                    .frame(width: iconWidth, alignment: .leading)
                    .padding(.leading, L.glyphInset)
                if !lines.head.isEmpty {
                    Text(lines.head)
                        .font(font)
                        .lineLimit(1)
                }
            }
            .frame(width: L.headBoxWidth, height: L.lineHeight, alignment: .leading)
            if !lines.rest.isEmpty {
                Text(lines.rest)
                    .font(font)
                    .lineLimit(L.restLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: L.fullBoxWidth, alignment: .leading)
                    .padding(.top, L.restGap)
            }
            Rectangle()
                .fill(color)
                .frame(width: rule, height: L.ruleThickness)
                .padding(.top, L.ruleGap)
        }
        .foregroundColor(color)
        // 점멸은 글자·글리프·헤어라인만 — 수심 숫자와 같은 펄스(같은 시각 함수라 둘이 한 박자로 숨 쉰다). 가림막은 아래 background라 불투명 그대로.
        .modifier(DatumAlarmPulse(active: flashing))
        .background(alignment: .topLeading) {
            DatumTopBannerBackingShape(headWidth: L.headBoxWidth, headHeight: L.restTop - L.headTop,
                                       restWidth: lines.rest.isEmpty ? 0 : rule,
                                       bleedTop: L.backingBleedTop, bleedBottom: L.backingBleedBottom,
                                       bleedSide: L.backingBleedSide)
                .fill(Color.black)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 왼쪽 끝은 화면 x 0에서 잰다 — 바로 아래의 좌우 안전 영역 무시로 이 뷰의 틀이 화면 가장자리까지 넓어진다(Datum 클래식의 스택은 좌우
        //   여백 0이라 이 뷰가 안전 영역 경계에 닿는다 — DiveMainView.classicTopBannerStackHorizontalPadding).
        .padding(.leading, L.canvasOriginX(screenWidth: screenWidth) + L.leftX)
        .ignoresSafeArea(edges: .horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

/// Datum 클래식의 상단 스택에서 토스트(차단 사유)와 HealthKit 사전 안내를 종전 자리에 두는 수식어(2.2 리뷰, 2026-09-28).
///   스택의 위끝 y 17과 좌우 여백 0은 Datum 배너를 위한 값이다(DiveMainView.classicTopBannerStackTop · classicTopBannerStackHorizontalPadding).
///   첫 판은 그 값이 스택 전체에 걸려 두 타일이 3pt 더 시계 영역으로 올라가고 좌우로 넓어졌다. 이 수식어가 위 3pt(toastTopCompensation)와
///   좌우 4pt(ClassicTopBannerLayout.stackHorizontalPadding — 종전 스택 여백)를 제 자리에서 되돌린다. Datum 클래식이 아니면 아무것도 하지 않는다.
///   두 타일은 여전히 채운 타일이고 시계 행(y 8..33.5)에 걸린다 — 155·Datum OFF와 같은 종전 결함이며, Datum 문법으로 다시 그리는 것은 후속 일이다.
struct DatumClassicToastPlacement: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, active ? ClassicTopBannerLayout.stackHorizontalPadding : 0)
            .padding(.top, active ? DatumTopBannerLayout.toastTopCompensation : 0)
    }
}
