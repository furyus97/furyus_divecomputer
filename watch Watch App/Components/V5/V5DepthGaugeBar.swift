//
//  V5DepthGaugeBar.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 — 세로 0~40m 눈금 게이지.
//  좌측 가장자리에 표시되며 현재 수심 위치에 accent 색상 막대가 채워짐.
//

import SwiftUI

#if os(watchOS)

struct V5DepthGaugeBar: View {
    /// 현재 수심 (m)
    let currentDepth: Double
    /// 게이지 최대 수심 (m) — 보통 40m
    let maxScale: Double
    /// accent 색상 (Day Mode: 파랑, Night Mode: 빨강)
    let accentColor: Color
    /// 피트 단위 표시 여부 (눈금 위치는 m 기반, 라벨만 변환)
    var isFeet: Bool = false

    /// 표시할 눈금 위치 (m) — 0, 10, 20, 30, 40
    private let tickMarks: [Double] = [0, 10, 20, 30, 40]

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let progress = min(max(currentDepth / maxScale, 0.0), 1.0)

            ZStack(alignment: .top) {
                // 배경 트랙
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 4)

                // 채워진 막대 (현재 수심까지)
                Rectangle()
                    .fill(accentColor)
                    .frame(width: 4, height: h * progress)

                // 눈금 + 라벨
                ForEach(tickMarks, id: \.self) { mark in
                    let y = h * (mark / maxScale)
                    let labelVal = isFeet ? Int((mark * 3.28084).rounded()) : Int(mark)
                    HStack(spacing: 3) {
                        Text("\(labelVal)")
                            .font(DiveTypography.Watch.micro)
                            .foregroundColor(DiveColors.v5LabelGray)
                            .monospacedDigit()
                            .frame(width: 14, alignment: .trailing)
                        Rectangle()
                            .fill(DiveColors.v5LabelGray.opacity(0.4))
                            .frame(width: 4, height: 1)
                    }
                    .offset(x: -18, y: y - 4)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

#Preview("Depth 27.6m") {
    HStack {
        V5DepthGaugeBar(currentDepth: 27.6, maxScale: 40, accentColor: DiveColors.v5AccentBlue)
            .frame(width: 30, height: 140)
            .padding(.leading, 20)
        Spacer()
    }
    .frame(width: 198, height: 240)
    .background(Color.black)
}

#Preview("Night Mode 18m") {
    HStack {
        V5DepthGaugeBar(currentDepth: 18, maxScale: 40, accentColor: DiveColors.v5AccentRed)
            .frame(width: 30, height: 140)
            .padding(.leading, 20)
        Spacer()
    }
    .frame(width: 198, height: 240)
    .background(Color.black)
}

#endif
