//
//  FreediveStaticPages.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 시안의 STATIC APNEA (정지) 3페이지 — 앰버.
//
//    0  HOLD TIME 원형 링 + [HR | START HR]
//    1  LOWEST HR 판독부 + 심박 추이 그래프 + AVG HR
//    2  SESSION 진행 점 + [REST TIME | TOTAL TIME]
//
//  STA는 수심도 거리도 쓰지 않는다. 유일한 계기는 시간과 심박이다.
//

import SwiftUI

#if os(watchOS)

// MARK: - 페이지 0 — 홀드 링

struct FreediveStaticHoldPage: View {
    let elapsed: TimeInterval
    /// 값이 **직전** 홀드의 것인가 — 회복 중이면 참.
    ///   v2.0 (감사): 엔진은 홀드가 끝나는 순간 경과를 0으로 돌린다. 그래서 다이버가 숨을 쉬고
    ///   시계를 보는 바로 그 순간 이 페이지가 0:00과 빈 링을 보여줬다 — 방금 한 홀드가 사라졌다.
    ///   수심 페이지가 v2.0에서 같은 결함을 고친 것과 같은 규칙이다.
    var showsLastHold: Bool = false
    /// 링이 한 바퀴 도는 기준 시간(초). 목표가 없으면 5분.
    let targetSeconds: TimeInterval
    let heartRate: Int?
    let startHR: Int?

    private let accent = FreediveAccent.staticApnea.color

    var body: some View {
        FreediveCanvas {
            // v1.1.7 (2026-09, 출시 감사): 가운데 정렬이면 라벨이 시스템 시계와 같은 줄에 붙어
            //   "HOLD TIME 03:21"처럼 한 문장으로 읽힌다. 다른 히어로 페이지와 같은 좌측 상태줄
            //   (x 12~120 — 시계 회피)로 통일한다.
            FreediveStatusLabel(text: showsLastHold ? "freedive.compact.last_hold".localized : "freedive.compact.hold_time".localized, accent: accent)

            FreediveHoldRing(progress: min(1, elapsed / max(targetSeconds, 1)), accent: accent)
                .frame(width: 132, height: 132)
                .position(x: 102.5, y: 118)   // y 52~184

            Text(FreediveFormat.clock(elapsed, padMinutes: true))
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 110)
                .position(x: 102.5, y: 118)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("freedive.metric.hold".localized))
                .accessibilityValue(Text(FreediveFormat.clock(elapsed, padMinutes: true)))

            FreediveHLine(x: 102.5, width: 181, y: 192)
            FreediveVLine(x: 102.5, y: 216, height: 42)

            // 2.3 Datum (오너 결정 2026-09-27 §1.7): 심박은 경고가 아니다 — 플래그가 켜지면 빨강 대신 마젠타.
            FreediveCell(label: "freedive.compact.hr".localized, value: heartRate.map { "\($0)" } ?? "--",
                         accent: DatumWatchPalette.heart(legacy: DiveColors.fdHeart),
                         valueColor: DatumWatchPalette.heart(legacy: DiveColors.fdHeart), valueSize: 24, compact: true)
                .frame(width: 88, height: 42)
                .position(x: 58, y: 216)
            FreediveCell(label: "freedive.compact.start_hr".localized, value: startHR.map { "\($0)" } ?? "--",
                         accent: accent, valueSize: 24, compact: true)
                .frame(width: 88, height: 42)
                .position(x: 147, y: 216)
        }
    }
}

/// 시안의 굵은 원형 링 — 12시에서 시계방향, 남은 구간은 어둡게.
struct FreediveHoldRing: View {
    let progress: Double
    let accent: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.22), lineWidth: 7)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(accent, style: StrokeStyle(lineWidth: 7, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 페이지 1 — 심박 추이

struct FreediveStaticHeartPage: View {
    let lowestHR: Int?
    /// 1Hz 심박 추이(bpm).
    let series: [Double]
    let avgHR: Int?
    let elapsed: TimeInterval

    private let accent = FreediveAccent.staticApnea.color

    var body: some View {
        FreediveCanvas {
            VStack(spacing: -3) {
                Text("freedive.compact.lowest_hr".localized)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(accent)
                    .kerning(0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(lowestHR.map { "\($0)" } ?? "--")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 160, height: 62)
            .position(x: 102.5, y: 50)   // y 19~81
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("freedive.metric.lowest_hr".localized))
            .accessibilityValue(Text(lowestHR.map { "\($0)" } ?? "--"))

            FreediveHeartTrendGraph(series: series, elapsed: elapsed, accent: accent)
                .frame(width: 181, height: 96)
                .position(x: 102.5, y: 138)   // y 90~186

            FreediveHLine(x: 102.5, width: 181, y: 194)

            FreediveCell(label: "freedive.compact.avg_hr".localized, value: avgHR.map { "\($0)" } ?? "--", unit: "bpm",
                         accent: accent, valueSize: 24, compact: true)
                .frame(width: 181, height: 42)
                .position(x: 102.5, y: 218)
        }
    }
}

/// 심박 추이 — 시안처럼 좌측 100/70/40 축과 하단 0:00 ~ 경과시간.
struct FreediveHeartTrendGraph: View {
    let series: [Double]
    let elapsed: TimeInterval
    let accent: Color

    // v2.0 (2026-09, 전체 감사): 눈금도 축과 함께 움직인다.
    //   종전에는 [100, 70, 40] 고정이었는데, 축을 계열에서 잡으면 이 라벨이 실제 위치와 어긋난다.

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let axisW: CGFloat = 26, bottomH: CGFloat = 14
            let pw = w - axisW - 4, ph = h - bottomH - 6
            // v2.0 (2026-09, 전체 감사): 축을 **실제 계열**에서 잡는다.
            //   종전에는 40~110 bpm 고정 클램프라, 이 페이지의 존재 이유인 무호흡 서맥(다이빙 리플렉스)
            //   구간이 정확히 축 바닥에 붙어 평평한 선이 됐다. 엔진은 20 초과 260 미만의 모든 bpm을
            //   기록하고, 같은 페이지의 LOWEST HR 대형 판독부는 클램프 없이 실제 최솟값을 찍으므로
            //   그래프와 숫자가 어긋났다(예: 34 bpm인데 선은 40에 붙어 있다).
            //   여유 5 bpm을 두되 최소 폭 30 bpm은 확보해 잡음이 과장되지 않게 한다.
            let sMin = series.min() ?? 40.0
            let sMax = series.max() ?? 110.0
            let rawLo = min(sMin - 5, sMax - 30)
            let lo = max(20.0, rawLo)
            let hi = max(sMax + 5, lo + 30)

            // ViewBuilder 안에서는 함수 선언이 불가하므로 클로저로 둔다.
            let y: (Double) -> CGFloat = { bpm in
                6 + ph * CGFloat(1 - (min(max(bpm, lo), hi) - lo) / (hi - lo))
            }

            ZStack(alignment: .topLeading) {
                // 세 눈금: 하한 / 중간 / 상한 — 5 bpm 단위로 정돈해 읽기 쉽게.
                let ticks: [Double] = {
                    let round5: (Double) -> Double = { (($0 / 5).rounded()) * 5 }
                    return [round5(hi), round5((lo + hi) / 2), round5(lo)]
                }()
                ForEach(ticks, id: \.self) { v in
                    Text("\(Int(v))")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .frame(width: axisW - 4, alignment: .trailing)
                        .position(x: (axisW - 4) / 2, y: y(v))
                }

                Path { p in
                    p.move(to: CGPoint(x: axisW, y: 6))
                    p.addLine(to: CGPoint(x: axisW, y: 6 + ph))
                    p.addLine(to: CGPoint(x: axisW + pw, y: 6 + ph))
                }
                .stroke(DiveColors.v5ReferenceRule, lineWidth: 0.7)

                if series.count >= 2 {
                    Path { p in
                        for (i, bpm) in series.enumerated() {
                            let x = axisW + pw * CGFloat(i) / CGFloat(max(series.count - 1, 1))
                            let pt = CGPoint(x: x, y: y(bpm))
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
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
                        .position(x: axisW + pw / 2, y: 6 + ph / 2)
                }

                HStack {
                    Text("0:00")
                    Spacer(minLength: 0)
                    Text(FreediveFormat.clock(elapsed, padMinutes: true))
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(DiveColors.v5LabelGray)
                .frame(width: pw)
                .position(x: axisW + pw / 2, y: h - 6)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 페이지 2 — 세션

struct FreediveStaticSessionPage: View {
    let completed: Int
    let restTime: TimeInterval
    let totalTime: TimeInterval

    private let accent = FreediveAccent.staticApnea.color
    /// 점으로 표시할 최대 홀드 수 — 그 이상은 숫자만 늘어난다(줄바꿈 금지).
    private let dotCap = 10

    var body: some View {
        FreediveCanvas {
            VStack(spacing: 2) {
                Text("freedive.compact.holds".localized)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(accent)
                    .kerning(0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("\(completed)")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                HStack(spacing: 6) {
                    // 완료 0회에는 점을 그리지 않는다 — 빈 점 하나는 '있었는데 안 됨'처럼 읽힌다.
                    ForEach(0..<min(completed, dotCap), id: \.self) { i in
                        Circle()
                            .fill(i < completed ? accent : Color.white.opacity(0.22))
                            .frame(width: 9, height: 9)
                    }
                    if completed > dotCap {
                        Text("+\(completed - dotCap)")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(accent)
                    }
                }
                .padding(.top, 2)
            }
            .frame(width: 181, height: 96)
            .position(x: 102.5, y: 72)   // y 24~120
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("freedive.metric.session".localized))
            .accessibilityValue(Text("\(completed)"))

            FreediveHLine(x: 102.5, width: 181, y: 126)
            FreediveHLine(x: 102.5, width: 181, y: 182)

            FreediveCell(label: "freedive.compact.rest_time".localized, value: FreediveFormat.clock(restTime, padMinutes: true),
                         accent: accent, valueSize: 30)
                .frame(width: 181, height: 54)
                .position(x: 102.5, y: 154)
            FreediveCell(label: "freedive.compact.total_time".localized, value: FreediveFormat.clock(totalTime, padMinutes: true),
                         accent: accent, valueSize: 30)
                .frame(width: 181, height: 54)
                .position(x: 102.5, y: 210)
        }
    }
}

#endif
