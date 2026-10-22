//
//  FreediveDepthPages.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 시안의 DEPTH (VERTICAL) 3페이지.
//
//  시안 MODE OVERVIEW의 DEPTH 열을 그대로 옮긴다:
//    0  레일 + DEPTH 판독부 + [DIVE TIME | SURFACE] + [MAX DEPTH | TEMP.] + [HR | WATER]
//    1  원형 수심 다이얼(중앙 DEPTH) + DIVE TIME + [MAX DEPTH | AVG DEPTH]
//    2  DIVE TIME + 수심 프로파일 그래프 + [MAX DEPTH | AVG DEPTH]
//
//  ⚠️ 시안 히어로(사진)의 2×2 칸에는 둥근 테두리가 보이지만, 같은 화면의 평면 렌더
//     (MODE OVERVIEW 첫 패널)는 헤어라인만 쓴다. 오너가 스쿠버에서 채워진 타일을 명시적으로
//     거부했으므로 평면 렌더 쪽 규칙을 따른다 — 순수 검정 + 헤어라인.
//

import SwiftUI

#if os(watchOS)

// MARK: - 페이지 0 — 레일 + 판독부 + 2×2 + HR/수온

struct FreediveDepthHeroPage: View {
    let depth: Double            // m
    let maxDepth: Double         // m
    let diveElapsed: TimeInterval
    let surfaceInterval: TimeInterval
    /// v2.0 (2026-09, 사용성 감사): 권장 수면 휴식(초). 0이면 표시하지 않는다.
    ///   수면에서 다이버가 판단해야 하는 것은 '얼마나 쉬었나'가 아니라 '충분히 쉬었나'다.
    var recommendedRest: TimeInterval = 0
    /// 수면 회복 중이라 DIVE TIME·MAX DEPTH가 **직전 잠수**의 값인가 — 라벨을 그에 맞게 바꾼다.
    var showsLastDive: Bool = false
    let waterTemp: Int?          // °C (사용자 단위 변환 후)
    let heartRate: Int?
    let depthUnitSymbol: String
    /// v2.0 (감사): 레일 눈금 라벨 환산용. 기호 문자열 비교 대신 설정을 그대로 받는다.
    var isFeet: Bool = false
    let tempUnitSymbol: String
    /// 표시용 수심 문자열(단위 변환·로케일 소수점 처리는 호출부가 담당).
    let depthText: String
    let maxDepthText: String
    var maxScale: Double = 40
    /// 이번 세션에서 완료한 잠수 횟수.
    var diveCount: Int = 0
    /// 상태줄 문구(READY / N번째 잠수 / 수면 회복). 제어 페이지와 같은 소스를 쓴다.
    var statusText: String = "FREEDIVE"
    /// v1.1.7: 수심 신호가 끊기면 큰 숫자를 적색으로 — 흰색 그대로면 살아 있는 값으로 읽힌다.
    var depthValueColor: Color = .white

    private let accent = FreediveAccent.depth.color

    var body: some View {
        FreediveCanvas {
            FreediveStatusLabel(text: statusText, accent: accent)

            // v2.0 (감사): 눈금 라벨을 사용자 단위로 — 종전에는 판독부만 피트로 바뀌고 레일은 m였다.
            FreediveVerticalGauge(value: depth, maxValue: maxScale, accent: accent, zeroAtTop: false,
                                  isFeet: isFeet)
                .frame(width: 36, height: 176)
                .position(x: 20, y: 128)   // x 2~38, y 40~216

            // ── 판독부 ──
            VStack(alignment: .leading, spacing: -4) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("freedive.compact.depth".localized)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(accent)
                    Text(depthUnitSymbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Spacer(minLength: 0)
                }
                .frame(width: 100, alignment: .leading)   // 시계(x≥150) 회피
                Text(depthText)
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundColor(depthValueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.leading, 6)
            .frame(width: 160, height: 70, alignment: .topLeading)
            .position(x: 120, y: 64)   // x 40~200, y 29~99
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("a11y.current_depth".localized))
            .accessibilityValue(Text("\(depthText) \(depthUnitSymbol)"))

            FreediveHLine(x: 120, width: 160, y: 100)
            FreediveHLine(x: 120, width: 160, y: 152)
            FreediveHLine(x: 120, width: 160, y: 200)
            FreediveVLine(x: 120, y: 126, height: 52)
            FreediveVLine(x: 120, y: 176, height: 48)

            // ── 밴드 1: DIVE TIME | SURFACE (시안은 값도 종목색) ──
            // 회복 중에는 '방금 그 잠수'를 말한다 — 라벨까지 바꿔야 어느 잠수인지 오해가 없다.
            FreediveCell(label: showsLastDive ? "freedive.compact.last_dive".localized : "freedive.compact.dive_time".localized,
                         value: FreediveFormat.clock(diveElapsed),
                         accent: accent, valueColor: accent, valueSize: 26)
                .frame(width: 78, height: 50)
                .position(x: 80, y: 126)
            // SURFACE는 권장 휴식이 있으면 '경과 / 권장'으로 — 충분히 쉬었는지가 판단의 대상이다.
            //   색은 상태 술어 뒤에서만 쓴다(CLAUDE.md): 권장 미만이면 주의색, 넘으면 종목색.
            FreediveCell(label: "freedive.compact.surface".localized,
                         value: recommendedRest > 0
                             ? "\(FreediveFormat.clock(surfaceInterval))/\(FreediveFormat.clock(recommendedRest))"
                             : FreediveFormat.clock(surfaceInterval),
                         accent: accent,
                         valueColor: (recommendedRest > 0 && surfaceInterval < recommendedRest)
                             ? DiveColors.fdStatic : accent,
                         valueSize: recommendedRest > 0 ? 19 : 26)
                .frame(width: 78, height: 50)
                .position(x: 160, y: 126)

            // ── 밴드 2: MAX DEPTH | TEMP. ──
            FreediveCell(label: showsLastDive ? "freedive.compact.last_max".localized : "freedive.compact.max_depth".localized,
                         value: maxDepthText, unit: depthUnitSymbol,
                         accent: accent, valueSize: 24)
                .frame(width: 78, height: 46)
                .position(x: 80, y: 176)
            FreediveCell(label: "label.temp".localized, value: waterTemp.map { "\($0)" } ?? "--",
                         unit: tempUnitSymbol, accent: accent, valueSize: 24)
                .frame(width: 78, height: 46)
                .position(x: 160, y: 176)

            // ── 하단: HR | WATER ──
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    // 2.3 Datum (오너 결정 2026-09-27 §1.7): 심박은 경고가 아니다 — 플래그가 켜지면 빨강 대신
                    //   마젠타(DatumWatchPalette.heart). 신호 상실 글리프·스테일 수심(fdHeart, 경고)은 그대로 빨강이다.
                    Text("freedive.compact.hr".localized)
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(DatumWatchPalette.heart(legacy: DiveColors.fdHeart))
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(DatumWatchPalette.heart(legacy: DiveColors.fdHeart))
                        Text(heartRate.map { "\($0)" } ?? "--")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(DatumWatchPalette.heart(legacy: DiveColors.fdHeart))
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("a11y.heart_rate".localized))
                .accessibilityValue(Text(heartRate.map { "\($0)" } ?? "--"))

                // v1.1.7 (2026-09, 출시 감사): 이 자리는 시안에서 WATER(수온)였지만, 바로 위 밴드의
                //   TEMP.와 같은 값을 그려 화면에 같은 숫자가 두 번 있었다. 프리다이버가 세션 중 실제로
                //   찾는 값 — 지금까지 한 잠수 횟수 — 로 대체한다(다른 페이지에도 없던 값이다).
                VStack(alignment: .leading, spacing: 0) {
                    Text("freedive.compact.dives".localized)
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(accent)
                    Text("\(diveCount)")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("freedive.metric.session".localized))
                .accessibilityValue(Text("\(diveCount)"))
            }
            .padding(.leading, 6)
            .frame(width: 160, height: 32)
            .position(x: 120, y: 220)
        }
    }
}

// MARK: - 페이지 1 — 원형 수심 다이얼

struct FreediveDepthDialPage: View {
    let depth: Double
    let depthText: String
    let maxDepthText: String
    let avgDepthText: String
    let diveElapsed: TimeInterval
    let depthUnitSymbol: String
    var maxScale: Double = 40
    /// v1.1.7: 신호 상실 시 중앙 수심 숫자 색(히어로와 동일 규칙).
    var depthValueColor: Color = .white
    /// v2.0: 수면 회복 중이면 이 페이지의 시간/수심은 '방금 그 잠수'를 말한다 — 히어로와 동일 규칙.
    ///   라벨을 바꾸지 않으면 회복 중 다이버가 '현재 잠수'로 오해한다(히어로만 고쳐져 있던 결함).
    var showsLastDive: Bool = false

    private let accent = FreediveAccent.depth.color

    // v1.1.7 (2026-09, 오너 결정): 시안 두 번째 패널은 링 아래 한 줄(DIVE TIME)뿐이지만, 오너가
    //   MAX/AVG까지 있는 쪽을 선호했다. 세 요소를 한 화면에 넣으려면 링을 130pt로 줄여야 한다 —
    //   처음 시도(링 158 + 두 줄)는 하단 셀이 페이지 점(y 240~)을 539px 침범했다.
    //   밴드 예산: 링 21~151 / DIVE TIME 156~194 / MAX·AVG 194~234 / 점 240~.
    var body: some View {
        FreediveCanvas {
            FreediveDepthArc(value: depth, maxValue: maxScale, accent: accent)
                .frame(width: 130, height: 130)
                .position(x: 102.5, y: 86)   // y 21~151

            VStack(spacing: -3) {
                Text("freedive.compact.depth".localized)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(accent)
                    .kerning(0.3)
                Text(depthUnitSymbol)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                Text(depthText)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(depthValueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
            .frame(width: 84, height: 70)
            .position(x: 102.5, y: 90)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("a11y.current_depth".localized))
            .accessibilityValue(Text("\(depthText) \(depthUnitSymbol)"))

            FreediveHLine(x: 102.5, width: 181, y: 156)
            FreediveHLine(x: 102.5, width: 181, y: 194)
            FreediveVLine(x: 102.5, y: 214, height: 40)

            FreediveCell(label: showsLastDive ? "freedive.compact.last_dive".localized : "freedive.compact.dive_time".localized, value: FreediveFormat.clock(diveElapsed),
                         accent: accent, valueColor: accent, valueSize: 20, compact: true)
                .frame(width: 181, height: 38)
                .position(x: 102.5, y: 175)   // y 156~194

            FreediveCell(label: showsLastDive ? "freedive.compact.last_max".localized : "freedive.compact.max_depth".localized, value: maxDepthText, unit: depthUnitSymbol,
                         accent: accent, valueSize: 20, compact: true)
                .frame(width: 88, height: 40)
                .position(x: 58, y: 214)      // y 194~234
            FreediveCell(label: showsLastDive ? "freedive.compact.last_avg".localized : "freedive.compact.avg_depth".localized, value: avgDepthText, unit: depthUnitSymbol,
                         accent: accent, valueSize: 20, compact: true)
                .frame(width: 88, height: 40)
                .position(x: 147, y: 214)
        }
    }
}

/// 시안의 원형 수심 게이지 — 상단에서 시계방향으로 채우는 굵은 호 + 바깥 눈금.
struct FreediveDepthArc: View {
    let value: Double
    let maxValue: Double
    let accent: Color

    /// 시안은 위(12시)에서 시작해 약 300°를 쓴다.
    private let sweep: Double = 300
    private let startDeg: Double = -150   // 12시 기준 좌측 150°에서 시작

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let r = size / 2 - 10
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let frac = max(0, min(1, value / max(maxValue, 0.001)))

            ZStack {
                Circle()
                    .trim(from: 0, to: sweep / 360)
                    .stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 9, lineCap: .butt))
                    .rotationEffect(.degrees(startDeg - 90))
                    .frame(width: r * 2, height: r * 2)
                    .position(c)

                Circle()
                    .trim(from: 0, to: sweep / 360 * frac)
                    .stroke(accent, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
                    .rotationEffect(.degrees(startDeg - 90))
                    .frame(width: r * 2, height: r * 2)
                    .position(c)

                // 바깥 촘촘 눈금 — 시안의 가는 방사선
                Canvas { ctx, _ in
                    let ticks = 60
                    for i in 0...ticks {
                        let t = Double(i) / Double(ticks)
                        let deg = startDeg + sweep * t
                        let rad = (deg - 90) * .pi / 180
                        let lit = t <= frac
                        let outer = r + 7.5
                        let len: CGFloat = (i % 5 == 0) ? 6 : 3.5
                        var p = Path()
                        p.move(to: CGPoint(x: c.x + cos(rad) * outer, y: c.y + sin(rad) * outer))
                        p.addLine(to: CGPoint(x: c.x + cos(rad) * (outer - len), y: c.y + sin(rad) * (outer - len)))
                        ctx.stroke(p, with: .color(lit ? accent.opacity(0.85) : Color.white.opacity(0.25)),
                                   style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 페이지 2 — 수심 프로파일

struct FreediveDepthProfilePage: View {
    let diveElapsed: TimeInterval
    /// 1 Hz 수심 샘플(m). 비어 있으면 안내만 표시.
    let samples: [Double]
    let maxDepthText: String
    let avgDepthText: String
    let depthUnitSymbol: String
    var maxScale: Double = 40
    /// 축 하단 눈금 문자열(호출부가 표시 단위로 변환).
    var scaleBottomText: String? = nil
    /// v2.0: 수면 회복 중 라벨 전환 — FreediveDepthDialPage와 동일 규칙.
    var showsLastDive: Bool = false

    private let accent = FreediveAccent.depth.color

    var body: some View {
        FreediveCanvas {
            FreediveCell(label: showsLastDive ? "freedive.compact.last_dive".localized : "freedive.compact.dive_time".localized, value: FreediveFormat.clock(diveElapsed),
                         accent: accent, valueColor: accent, valueSize: 25, compact: true)
                .frame(width: 160, height: 44)
                .position(x: 102.5, y: 44)   // y 22~66

            FreediveHLine(x: 102.5, width: 181, y: 68)

            FreediveDepthProfileGraph(samples: samples, maxScale: maxScale, accent: accent,
                                      scaleBottomText: scaleBottomText, elapsed: diveElapsed)
                .frame(width: 181, height: 116)
                .position(x: 102.5, y: 128)   // y 70~186

            FreediveHLine(x: 102.5, width: 181, y: 190)
            FreediveVLine(x: 102.5, y: 215, height: 42)

            FreediveCell(label: showsLastDive ? "freedive.compact.last_max".localized : "freedive.compact.max_depth".localized, value: maxDepthText, unit: depthUnitSymbol,
                         accent: accent, valueSize: 22, compact: true)
                .frame(width: 88, height: 42)
                .position(x: 58, y: 215)
            FreediveCell(label: showsLastDive ? "freedive.compact.last_avg".localized : "freedive.compact.avg_depth".localized, value: avgDepthText, unit: depthUnitSymbol,
                         accent: accent, valueSize: 22, compact: true)
                .frame(width: 88, height: 42)
                .position(x: 147, y: 215)
        }
    }
}

/// 시안의 수심 프로파일 — 0m 위, 최대 아래. 축 라벨은 좌측(0m)과 하단(시간).
struct FreediveDepthProfileGraph: View {
    let samples: [Double]
    let maxScale: Double
    let accent: Color
    /// 축 하단에 적을 최대 눈금 문자열(단위 변환·로케일 소수점은 호출부가 처리).
    var scaleBottomText: String? = nil
    // 이 프로파일의 잠수 시간(초). 낡은 동안의 초는 샘플이 없어 샘플 수보다 길 수 있다 — 시간축 끝 라벨은 이것보다 짧지 않다.
    var elapsed: TimeInterval = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let plotLeft: CGFloat = 22, plotBottom: CGFloat = 14
            let pw = w - plotLeft - 4, ph = h - plotBottom - 6
            // v2.0 (2026-09, 전체 감사): 축 상한이 **하단에 적은 눈금 값과 같아야** 한다.
            //   종전에는 `samples.max() * 1.1`이 maxScale을 넘을 수 있어(세션 최대가 36.4~40 m 구간),
            //   실제 축 하단이 라벨보다 최대 10% 깊어졌다 — 라벨이 가리키는 위치에 그 수심이 없다.
            //   호출부의 scaleBottomText는 maxScale만으로 만들어지므로 축도 maxScale을 쓴다.
            //   maxScale(depthScale)은 이미 세션 최대에서 10 m 단위로 올림되므로 샘플이 넘칠 일이 없고,
            //   만약 넘으면 그때는 라벨까지 함께 커져야 하므로 여기서 조용히 늘리지 않는다.
            let peak = max(maxScale, 1)

            ZStack(alignment: .topLeading) {
                // 축
                Path { p in
                    p.move(to: CGPoint(x: plotLeft, y: 6))
                    p.addLine(to: CGPoint(x: plotLeft, y: 6 + ph))
                    p.addLine(to: CGPoint(x: plotLeft + pw, y: 6 + ph))
                }
                .stroke(DiveColors.v5ReferenceRule, lineWidth: 0.7)

                Text("0")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .position(x: plotLeft - 10, y: 8)

                // v1.1.7 (2026-09, 출시 감사): 축 하단 눈금. 0만 적혀 있으면 곡선의 세로 위치가
                //   어느 수심을 뜻하는지 읽을 수 없어 프로파일이 장식이 된다.
                if let scaleBottomText, samples.count >= 2 {
                    Text(scaleBottomText)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 20, alignment: .trailing)
                        .position(x: plotLeft - 12, y: 6 + ph)
                }

                if samples.count >= 2 {
                    // v1.1.7: 시안은 곡선 아래를 옅게 채운다 — 선만 있으면 프로파일이 '깊이'로 읽히지 않는다.
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: 6))
                        for (i, d) in samples.enumerated() {
                            let x = plotLeft + pw * CGFloat(i) / CGFloat(max(samples.count - 1, 1))
                            let y = 6 + ph * CGFloat(min(max(d, 0), peak) / peak)
                            p.addLine(to: CGPoint(x: x, y: y))
                        }
                        p.addLine(to: CGPoint(x: plotLeft + pw, y: 6))
                        p.closeSubpath()
                    }
                    .fill(accent.opacity(0.16))

                    Path { p in
                        for (i, d) in samples.enumerated() {
                            let x = plotLeft + pw * CGFloat(i) / CGFloat(max(samples.count - 1, 1))
                            let y = 6 + ph * CGFloat(min(max(d, 0), peak) / peak)
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(accent, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                } else {
                    Text("freedive.profile.pending".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: pw, alignment: .center)
                        .position(x: plotLeft + pw / 2, y: 6 + ph / 2)
                }

                HStack {
                    Text("0:00")
                    Spacer(minLength: 0)
                    Text(FreediveFormat.clock(FreediveDisplayRules.profileSpanSeconds(sampleCount: samples.count,
                                                                                       elapsed: elapsed)))
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(DiveColors.v5LabelGray)
                .frame(width: pw)
                .position(x: plotLeft + pw / 2, y: h - 6)
            }
        }
        .accessibilityHidden(true)
    }
}

#endif
