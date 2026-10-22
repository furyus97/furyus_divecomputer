//
//  V5CompassDial.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 Variation B — 원형 360° 컴퍼스 다이얼.
//  중앙에 DEPTH 표시. 기존 CompassHeadingView 로직은 변경 없이 시각만 새로 디자인.
//

import SwiftUI

#if os(watchOS)

struct V5CompassDial: View {
    /// 현재 방위각 (0~360°)
    let heading: Double
    /// 중앙에 표시할 텍스트 (수심 등)
    let centerLabel: String
    let centerValue: String
    let centerUnit: String
    /// 다이얼 stroke/북 색상 (Day Mode: 시안, Night Mode: 빨강)
    let accentColor: Color
    /// Heading Lock 목표 방위 (nil = 비활성). UI는 준비됨.
    var targetHeading: Double? = nil

    // v1.1.4 (2026-07): 재사용 컴포넌트(CompassView.swift)로 재구성 —
    //   3단 눈금(30/10/5) + N/E/S/W 업라이트 라벨(북=accent) + 12시 고정 러버 + Heading Lock 마커.
    //   중앙은 기존과 동일하게 DEPTH(주 지표) 유지. 작은 다이얼이라 인터카디널은 생략(무클러터).
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 1.0)
                    .frame(width: side, height: side)

                // 회전 다이얼 (눈금 GPU 회전 + 라벨 수직 유지)
                CompassDial(diameter: side, heading: heading,
                            showIntercardinal: false, northColor: accentColor)

                // Heading Lock 목표 마커 (기본 비활성)
                HeadingLockIndicator(diameter: side, heading: heading, targetHeading: targetHeading)

                // 12시 고정 러버 (현재 헤딩 기준선) — 중립 흰색으로 북(accent)과 색 분리
                HeadingIndicator(diameter: side, color: .white)

                // 중앙 컨텐츠 — DEPTH(주 지표): 라벨 → 값 → 단위
                VStack(spacing: 0) {
                    if !centerLabel.isEmpty {
                        Text(centerLabel)
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(.white.opacity(0.6))
                            .tracking(0.5)
                    }
                    Text(centerValue)
                        .font(.system(size: centerLabel.isEmpty ? 31 : 30, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(centerUnit)
                        .font(DiveTypography.Watch.unit)
                        .foregroundColor(.white.opacity(0.7))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview("332° NW @ 27.6m") {
    V5CompassDial(
        heading: 332,
        centerLabel: "DEPTH",
        centerValue: "27.6",
        centerUnit: "m",
        accentColor: DiveColors.v5AccentBlue
    )
    .frame(width: 140, height: 140)
    .padding()
    .frame(width: 198, height: 240)
    .background(Color.black)
}

#endif
