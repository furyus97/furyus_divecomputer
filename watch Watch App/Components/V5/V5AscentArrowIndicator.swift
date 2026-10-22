//
//  V5AscentArrowIndicator.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 Variation C — 우측 큰 상승 화살표.
//  ascentRate 크기에 비례해 chevron 개수/색상 변화.
//

import SwiftUI

#if os(watchOS)

struct V5AscentArrowIndicator: View {
    /// 상승률 (m/s, 양수=상승)
    let ascentRateMps: Double
    /// 안전 상승률 임계 (m/s) — 초과 시 경고색
    var safeThreshold: Double = 0.16  // 9 m/min = 0.15 m/s 근사
    /// accent 색상 (Day Mode: 시안, Night Mode: 빨강)
    let accentColor: Color
    /// 위험 색상 (상승률 초과 시) — 항상 빨강
    var dangerColor: Color = DiveColors.v5AccentRed

    var body: some View {
        let speed = abs(ascentRateMps)
        let isAscending = ascentRateMps > 0.02
        let isDanger = speed > safeThreshold
        let color = isDanger ? dangerColor : accentColor

        // 속도 비례 chevron 개수: 0.05 m/s 당 1개, 최대 6개
        let count = max(1, min(6, Int(speed / 0.05)))

        VStack(spacing: 2) {
            ForEach(0..<6, id: \.self) { i in
                let active = i < count
                let opacity: Double = isAscending && active ? 1.0 : 0.15
                Image(systemName: "chevron.up")
                    .font(.system(size: 14, weight: .black))
                    .foregroundColor(color)
                    .opacity(opacity)
            }
        }
        .accessibilityLabel(String(format: "a11y.ascent_rate_mps_fmt".localized, String(format: "%.2f", ascentRateMps))) // v1.2 (2026-06 P1): KO 현지화 (VoiceOver 상승 속도, 초당), 레이아웃/색상 불변
    }
}

#Preview("Various speeds") {
    HStack(spacing: 18) {
        VStack(spacing: 4) {
            V5AscentArrowIndicator(ascentRateMps: 0.05, accentColor: DiveColors.v5AccentBlue)
            Text("0.05").font(.caption2).foregroundColor(.gray)
        }
        VStack(spacing: 4) {
            V5AscentArrowIndicator(ascentRateMps: 0.18, accentColor: DiveColors.v5AccentBlue)
            Text("0.18").font(.caption2).foregroundColor(.gray)
        }
        VStack(spacing: 4) {
            V5AscentArrowIndicator(ascentRateMps: 0.30, accentColor: DiveColors.v5AccentBlue)
            Text("0.30").font(.caption2).foregroundColor(.gray)
        }
    }
    .padding(8)
    .frame(width: 198, height: 240)
    .background(Color.black)
}

#endif
