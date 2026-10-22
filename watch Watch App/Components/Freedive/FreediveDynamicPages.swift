//
//  FreediveDynamicPages.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 시안의 DYNAMIC APNEA (수평) 3페이지 — 라임.
//
//    0  좌측 거리 바 + REP DIST 판독부 + [DIVE TIME | AVG PACE] + [HR | LAPS]
//    1  PACE /50m 판독부 + 랩별 페이스 막대 + AVG PACE
//    2  DIVE TIME + [SESSION] + [BEST REP | TOTAL LAPS]
//
//  v2.0: 0페이지의 거리·랩·시간은 '어느 시도의 값인가'가 상태마다 다르다 —
//    거리와 랩은 랩 입력 뒤에만 존재하므로 시도 진행 중에는 **직전** 시도의 값이고,
//    시간은 회복 중에만 직전 시도의 값이다. 라벨이 그 둘을 구분한다(LAST …).
//
//  DYN은 수심을 쓰지 않는다. 거리는 사용자가 입력한 랩 × 풀 길이의 실측이고,
//  페이스는 그 거리와 시간에서 파생한다 — 추정이 아니라 계산이다.
//

import SwiftUI

#if os(watchOS)

// MARK: - 페이지 0

struct FreediveDynamicHeroPage: View {
    let distance: Double          // m
    let distanceText: String
    let diveElapsed: TimeInterval
    let avgPaceText: String
    let heartRate: Int?
    let laps: Int
    /// 거리·랩이 **직전** 시도의 값인가 — 시도가 진행 중이면 참.
    ///   v2.0 (감사): 거리는 랩 입력 뒤에만 존재하므로 시도 중에는 언제나 직전 시도의 값인데,
    ///   상태줄은 "3번째 랩"처럼 **진행 중인** 시도를 가리킨다. 라벨로 구분하지 않으면
    ///   다이버가 방금 헤엄친 거리로 읽는다.
    var showsLastRep: Bool = false
    /// 시간 셀이 직전 시도의 값인가 — 회복 중이면 참(엔진이 수면 복귀 즉시 경과를 0으로 돌린다).
    var showsLastTime: Bool = false
    /// 거리 바의 상한 — 사용자가 설정한 목표 거리(표시 단위).
    let targetDistance: Double
    /// 상태줄 문구(READY / N번째 랩 / 회복). 제어 페이지와 같은 소스를 쓴다.
    var statusText: String = "FREEDIVE"
    /// 표시 단위 기호 — 미터 풀은 "m", 야드 풀은 "yd".
    var distanceUnit: String = "m"
    var paceUnitLabel: String = "/50m"

    private let accent = FreediveAccent.dynamic.color

    var body: some View {
        FreediveCanvas {
            FreediveStatusLabel(text: statusText, accent: accent)

            FreediveVerticalGauge(value: distance, maxValue: targetDistance,
                                  accent: accent, zeroAtTop: false,
                                  majorStep: max(10, (targetDistance / 4 / 5).rounded() * 5))
                .frame(width: 36, height: 176)
                .position(x: 20, y: 128)

            VStack(alignment: .leading, spacing: -4) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    // v2.0 (감사): 이 값과 게이지는 **1회 시도** 기준이다 — 상한으로 쓰는
                    //   dynTargetDistance가 1회 목표이기 때문(제어 페이지가 '직전 잠수 거리'와
                    //   나란히 두고, 랩 입력 행도 한 시도의 랩 수로 쓴다). 종전에는 세션 누적을
                    //   1회 목표와 비교해 두 번째 랩부터 게이지가 항상 꽉 찼다.
                    //   세션 누적은 요약 페이지(SESSION)가 맡는다.
                    Text(showsLastRep ? "freedive.compact.last_rep".localized : "freedive.compact.rep_dist".localized)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(distanceUnit)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Spacer(minLength: 0)
                }
                .frame(width: 100, alignment: .leading)
                Text(distanceText)
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.leading, 6)
            .frame(width: 160, height: 70, alignment: .topLeading)
            .position(x: 120, y: 64)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("freedive.metric.distance".localized))
            .accessibilityValue(Text("\(distanceText) \(distanceUnit)"))

            FreediveHLine(x: 120, width: 160, y: 100)
            FreediveHLine(x: 120, width: 160, y: 158)
            FreediveVLine(x: 120, y: 129, height: 58)
            FreediveVLine(x: 120, y: 190, height: 58)

            FreediveCell(label: showsLastTime ? "freedive.compact.last_time".localized : "freedive.compact.dive_time".localized,
                         value: FreediveFormat.clock(diveElapsed),
                         accent: accent, valueColor: DiveColors.fdDepth, valueSize: 26)
                .frame(width: 78, height: 56)
                .position(x: 80, y: 129)
            FreediveCell(label: "freedive.compact.avg_pace".localized, value: avgPaceText, unit: paceUnitLabel,
                         accent: accent, valueSize: 26)
                .frame(width: 78, height: 56)
                .position(x: 160, y: 129)

            // 2.3 Datum (오너 결정 2026-09-27 §1.7): 심박은 경고가 아니다 — 플래그가 켜지면 빨강 대신 마젠타.
            FreediveCell(label: "freedive.compact.hr".localized, value: heartRate.map { "\($0)" } ?? "--",
                         accent: DatumWatchPalette.heart(legacy: DiveColors.fdHeart),
                         valueColor: DatumWatchPalette.heart(legacy: DiveColors.fdHeart), valueSize: 26)
                .frame(width: 78, height: 54)
                .position(x: 80, y: 190)
            FreediveCell(label: showsLastRep ? "freedive.compact.last_laps".localized : "freedive.compact.laps".localized,
                         value: "\(laps)", accent: accent, valueSize: 26)
                .frame(width: 78, height: 54)
                .position(x: 160, y: 190)
        }
    }
}

// MARK: - 페이지 1 — 페이스 차트

struct FreediveDynamicPacePage: View {
    let paceText: String
    /// 랩별 페이스(초/50 구간). 시간이 짧을수록 좋은 값이라 막대는 아래에서 위로 자란다.
    let lapPaces: [Double]
    let avgPaceText: String
    var paceUnitLabel: String = "/50m"

    private let accent = FreediveAccent.dynamic.color

    var body: some View {
        FreediveCanvas {
            VStack(alignment: .leading, spacing: -4) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("freedive.compact.pace".localized)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(paceUnitLabel)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Spacer(minLength: 0)
                }
                .frame(width: 110, alignment: .leading)
                Text(paceText)
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.leading, 6)
            .frame(width: 181, height: 62, alignment: .topLeading)
            .position(x: 102.5, y: 54)   // y 23~85
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("freedive.metric.pace".localized))
            .accessibilityValue(Text(paceText))

            FreediveLapPaceChart(paces: lapPaces, accent: accent)
                .frame(width: 181, height: 96)
                .position(x: 102.5, y: 140)   // y 92~188

            FreediveHLine(x: 102.5, width: 181, y: 194)

            FreediveCell(label: "freedive.compact.avg_pace".localized, value: avgPaceText, unit: paceUnitLabel,
                         accent: accent, valueSize: 24, compact: true)
                .frame(width: 181, height: 42)
                .position(x: 102.5, y: 218)
        }
    }
}

/// 랩별 페이스 막대 — 시안처럼 좌측에 0:30/1:00/1:30/2:00 축.
struct FreediveLapPaceChart: View {
    let paces: [Double]      // 초/50m
    let accent: Color

    private let ticks: [Double] = [30, 60, 90, 120]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let axisW: CGFloat = 30
            let pw = w - axisW - 4, ph = h - 8
            let maxP = max(paces.max() ?? 120, 120)

            ZStack(alignment: .topLeading) {
                // v1.1.7 (2026-09, 출시 감사): 축이 막대와 반대로 놓여 있었다. 막대는 값이 클수록
                //   위로 자라는데 눈금은 값이 클수록 아래에 찍혀, 1:00 막대의 꼭대기가 0:30 눈금에
                //   닿는 식으로 읽혔다. 눈금도 아래(0)에서 위로 증가시켜 막대와 같은 축에 놓는다.
                ForEach(ticks, id: \.self) { t in
                    let y = 4 + ph * CGFloat(1 - t / maxP)
                    Text(FreediveFormat.clock(t))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .frame(width: axisW - 4, alignment: .trailing)
                        .position(x: (axisW - 4) / 2, y: y)
                }

                if paces.isEmpty {
                    Text("freedive.profile.pending".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: pw, alignment: .center)
                        .position(x: axisW + pw / 2, y: 4 + ph / 2)
                } else {
                    let n = paces.count
                    let slot = pw / CGFloat(max(n, 1))
                    let barW = min(12, max(4, slot * 0.62))
                    ForEach(Array(paces.enumerated()), id: \.offset) { i, p in
                        let frac = CGFloat(min(max(p / maxP, 0.05), 1))
                        let barH = ph * frac
                        Rectangle()
                            .fill(accent)
                            .frame(width: barW, height: barH)
                            .position(x: axisW + slot * (CGFloat(i) + 0.5), y: 4 + ph - barH / 2)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 페이지 2 — 요약

struct FreediveDynamicSummaryPage: View {
    let diveElapsed: TimeInterval
    /// 시간 셀이 직전 시도의 값인가(히어로와 같은 규칙).
    var showsLastTime: Bool = false
    let distanceText: String
    let bestLapText: String
    let laps: Int
    var distanceUnit: String = "m"

    private let accent = FreediveAccent.dynamic.color

    var body: some View {
        FreediveCanvas {
            FreediveCell(label: showsLastTime ? "freedive.compact.last_time".localized : "freedive.compact.dive_time".localized,
                         value: FreediveFormat.clock(diveElapsed),
                         accent: accent, valueColor: DiveColors.fdDepth, valueSize: 32, compact: true)
                .frame(width: 181, height: 52)
                .position(x: 102.5, y: 50)

            FreediveHLine(x: 102.5, width: 181, y: 78)

            FreediveCell(label: "freedive.compact.session".localized, value: distanceText, unit: distanceUnit,
                         accent: accent, valueSize: 32, compact: true)
                .frame(width: 181, height: 52)
                .position(x: 102.5, y: 106)

            FreediveHLine(x: 102.5, width: 181, y: 134)
            FreediveVLine(x: 102.5, y: 180, height: 76)

            // v2.0 (감사): 값은 잠수(시도)별 거리의 최댓값이라 '랩'이 아니라 '시도'다.
            FreediveCell(label: "freedive.compact.best_rep".localized, value: bestLapText, unit: distanceUnit,
                         accent: accent, valueSize: 28)
                .frame(width: 88, height: 74)
                .position(x: 58, y: 178)
            // v2.0 (감사): 히어로의 LAPS는 '한 시도'의 랩, 이 셀은 '세션 누적'이라
            //   같은 라벨이 페이지마다 다른 값을 가리켰다. 이쪽을 TOTAL LAPS로 구분한다.
            FreediveCell(label: "freedive.compact.total_laps".localized, value: "\(laps)", accent: accent, valueSize: 28)
                .frame(width: 88, height: 74)
                .position(x: 147, y: 178)
        }
    }
}

#endif
