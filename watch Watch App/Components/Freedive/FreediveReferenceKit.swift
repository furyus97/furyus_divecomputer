//
//  FreediveReferenceKit.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 오너의 FREEDIVING COMPUTER 시안 — 공용 요소.
//
//  스쿠버 시안과 같은 규칙을 그대로 쓴다: 205×251pt 고정 캔버스를 균일 스케일, 순수 검정 배경,
//  밴드 사이 헤어라인, 좌측 정렬 계기(라벨 위·값 아래), SF Pro(rounded 금지), 8pt 미만 금지,
//  시스템 시계 영역(x 150~193, y 8~28) 침범 금지.
//
//  다른 점은 **종목별 색**이다. 시안은 DEPTH=시안, DYNAMIC=라임, STATIC=앰버로 페이지 정체성을
//  색 하나로 전달한다. 그래서 이 파일의 모든 요소는 accent를 인자로 받는다.
//

import SwiftUI

#if os(watchOS)

/// 프리다이브 종목별 색·표기 묶음.
enum FreediveAccent {
    case depth, dynamic, staticApnea

    var color: Color {
        switch self {
        case .depth:       return DiveColors.fdDepth
        case .dynamic:     return DiveColors.fdDynamic
        case .staticApnea: return DiveColors.fdStatic
        }
    }

    /// 상단 상태줄에 쓰는 종목 코드. 계기어라 비로컬라이즈(시안과 동일).
    var code: String {
        switch self {
        case .depth:       return "DEPTH"
        case .dynamic:     return "DYNAMIC"
        case .staticApnea: return "STATIC"
        }
    }

    init(_ discipline: FreediveDiscipline) {
        switch discipline {
        case .depth:                         self = .depth
        case .staticApnea:                   self = .staticApnea
        case .dynamicApnea, .dynamicNoFins:  self = .dynamic
        }
    }
}

// MARK: - 캔버스

/// 205×251pt 고정 캔버스에 그리고 화면에 맞춰 균일 스케일. 스쿠버 시안 페이지와 동일한 골격.
struct FreediveCanvas<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale
            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
                    Color.black
                    content()
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(x: (geo.size.width - fittedW) / 2, y: (geo.size.height - fittedH) / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // v1.1.7: 뷰가 직접 세이프에어리어를 무시한다. 호스트 전파에 기대면 205×251 캔버스가
        //   더 작은 세이프 영역에 맞춰 축소돼 화면 가운데 레터박스로 뜬다(CLAUDE.md 오너 원칙).
        .ignoresSafeArea()
    }
}

// MARK: - 격자

/// 밴드 구분 헤어라인. 스쿠버와 같은 토큰·굵기.
struct FreediveHLine: View {
    var x: CGFloat = 108
    var width: CGFloat = 181
    let y: CGFloat
    var body: some View {
        Rectangle()
            .fill(DiveColors.v5ReferenceRule)
            .frame(width: width, height: 0.7)
            .position(x: x, y: y)
    }
}

/// 밴드를 둘로 가르는 세로 헤어라인.
struct FreediveVLine: View {
    let x: CGFloat
    let y: CGFloat
    let height: CGFloat
    var body: some View {
        Rectangle()
            .fill(DiveColors.v5ReferenceRule)
            .frame(width: 0.7, height: height)
            .position(x: x, y: y)
    }
}

// MARK: - 계기 셀

/// 시안의 기본 셀: 라벨(종목색) 위, 값(흰색) 아래, 좌측 정렬. 단위는 값 뒤 작은 회색.
struct FreediveCell: View {
    let label: String
    let value: String
    var unit: String? = nil
    var accent: Color
    var valueColor: Color = .white
    var valueSize: CGFloat = 30
    var labelSize: CGFloat = 10
    /// 밴드 높이가 빠듯한 곳(다이얼 페이지 하단 두 줄)에서 위 여백과 자간을 줄인다.
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? -1 : 1) {
            Text(label)
                .font(.system(size: labelSize, weight: .heavy))
                .foregroundColor(accent)
                .kerning(0.3)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: valueSize, weight: .semibold))
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .padding(.top, compact ? 2 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(unit.map { "\(value) \($0)" } ?? value))
    }
}

/// 상단 상태줄 — 시안의 "FREEDIVE 💧10:09" 자리. 시계는 시스템이 그리므로 왼쪽만 쓴다.
struct FreediveStatusLabel: View {
    let text: String
    let accent: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .heavy))
            .foregroundColor(accent)
            .kerning(0.4)
            .lineLimit(1)
            // 11pt × 0.75 = 8.25pt — 마스크 너머 가독 하한(8pt) 위. 더 줄이면 물속에서 읽히지 않는다.
            .minimumScaleFactor(0.75)
            // v2.0 (오너 보고 · AIR 잘림과 같은 결함): 종전 x 12~120은 **좌상단 곡면 컷**에 걸려
            //   "잠수 1"의 첫 글자가 잘렸다. 울트라 디스플레이 모서리 반경은 목업 실측 120px/422 =
            //   화면폭의 0.284 → 205pt 캔버스에서 58.3pt다. y=18pt 높이에서 안전한 최소 x는
            //   58.3 - √(58.3² - (58.3-18)²) = 16.2pt이므로 22pt로 옮긴다.
            //   오른쪽 끝은 130pt로 시스템 시계(x≥150)와 여전히 20pt 여유.
            //   ⚠️ 오른쪽 끝은 130이 아니라 108이다. 같은 y=18 줄에 신호상실 글리프(x 118)와
            //   워터락 자물쇠(x 132)가 있다 — 배지를 곡면 때문에 오른쪽으로 옮기면서 폭을 그대로 두면
            //   가장 긴 로케일(pl "Nurkowanie 1" / ru "Погружение 1" ≈ 80pt)에서 두 글리프와 겹친다.
            .frame(width: 86, alignment: .leading)   // x 22~108 (신호 글리프 112 앞에서 끝)
            .position(x: 65, y: 18)
    }
}

// MARK: - 좌측 세로 게이지 (DEPTH 레일 / DYNAMIC 거리 바)

/// 시안 좌측의 세로 눈금 + 채움. 스쿠버 레일과 같은 언어지만 종목색을 쓰고,
/// 0이 위(수심)인지 아래(거리)인지를 `zeroAtTop`으로 정한다.
///
/// ⚠️ **수심 레일은 0이 아래다** — 시안은 0을 위에 그렸지만 오너가 스쿠버 레일에서 바로 이 질문에
/// 답을 냈다("0이 아래로 가게, 지금과 반대로 배치되는게 맞는거같아 그래야 수심게이지가 정확하게
/// 잘 보일거같아"). 같은 앱 안에 방향이 반대인 수심 게이지가 둘 있으면 계기를 잘못 읽는다.
/// 거리 게이지(DYN)는 원래부터 0이 아래이므로 영향 없다.
struct FreediveVerticalGauge: View {
    let value: Double
    let maxValue: Double
    let accent: Color
    /// true면 0이 위(수심 — 아래로 갈수록 깊다), false면 0이 아래(거리 — 위로 차오른다).
    var zeroAtTop: Bool = true
    var majorStep: Double = 10
    /// v2.0 (2026-09, 전체 감사): 눈금 **라벨만** 피트로 환산한다(위치·채움은 계속 m 기준이라
    ///   판독부·프로파일과 어긋나지 않는다). 스쿠버 레일 V5ReferenceDepthGauge가 이미 같은 규칙을
    ///   쓰는데 프리다이브 레일에는 이 인자 자체가 없어, 피트 사용자에게 판독부는 "98",
    ///   바로 옆 눈금은 "0/10/20/30/40"(m)이 함께 찍혔다 — 3.28배 어긋난 두 숫자다.
    ///   거리(DYN) 게이지는 이미 풀 단위로 넘어오므로 기본값 false 그대로 둔다.
    var isFeet: Bool = false

    private func y(_ v: Double, _ h: CGFloat) -> CGFloat {
        let t = CGFloat(max(0, min(1, v / max(maxValue, 0.001))))
        return zeroAtTop ? h * t : h * (1 - t)
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let clamped = min(max(value, 0), maxValue)
            let vy = y(clamped, h)
            let zeroY: CGFloat = zeroAtTop ? 0 : h
            let fillTop = min(vy, zeroY)
            let fillH = max(0, abs(vy - zeroY))
            let steps = max(1, Int((maxValue / 2).rounded()))
            let majors = max(1, Int((maxValue / majorStep).rounded()))

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(DiveColors.v5ReferenceRule)
                    .frame(width: 0.8, height: h)
                    .position(x: 25.5, y: h / 2)

                if fillH > 0.5 {
                    Rectangle()
                        .fill(accent)
                        .frame(width: 13, height: fillH)
                        .position(x: 25.5, y: fillTop + fillH / 2)
                }

                // 눈금 — 2단위마다, majorStep마다 길게. 채움 위에서는 어둡게(스쿠버 레일과 동일 규칙).
                ForEach(0...steps, id: \.self) { i in
                    let v = Double(i) * 2
                    if v <= maxValue {
                        let isMajor = v.truncatingRemainder(dividingBy: majorStep) == 0
                        let onFill = fillH > 0.5 && (zeroAtTop ? v <= clamped : v <= clamped)
                        Rectangle()
                            .fill(onFill ? Color.black.opacity(0.45) : Color.white.opacity(0.40))
                            .frame(width: isMajor ? 8 : 5, height: 0.7)
                            .position(x: isMajor ? 24 : 25.5, y: y(v, h))
                    }
                }

                ForEach(0...majors, id: \.self) { i in
                    let v = Double(i) * majorStep
                    if v <= maxValue {
                        Text("\(isFeet ? Int((v * 3.28084).rounded()) : Int(v))")
                            .font(.system(size: 9, weight: .regular, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(width: 18, alignment: .trailing)
                            .position(x: 9, y: min(max(y(v, h), 4), h - 4))
                    }
                }
            }
        }
        .accessibilityHidden(true)   // 값은 판독부가 말한다
    }
}

// MARK: - 포맷

enum FreediveFormat {
    /// m:ss (시안: 1:24 / 03:42). `padMinutes`면 두 자리(정지 종목의 03:42).
    static func clock(_ seconds: TimeInterval, padMinutes: Bool = false) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60, s = total % 60
        return padMinutes ? String(format: "%02d:%02d", m, s) : String(format: "%d:%02d", m, s)
    }

    /// 페이스(50 단위 구간당 시간) — 시안의 "1:02 /50m". 야드 풀이면 호출부가 야드 거리를 넘기고
    /// 라벨도 /50yd가 된다(같은 계산, 단위만 다르다).
    static func pacePer50(distance: Double, seconds: TimeInterval) -> String? {
        guard distance > 0.5, seconds > 0 else { return nil }
        return clock(seconds / distance * 50.0)
    }
}

#endif
