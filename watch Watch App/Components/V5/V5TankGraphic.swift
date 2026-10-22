//
//  V5TankGraphic.swift
//
//  ⚠️ v1.1.7 (2026-09): 현재 **어느 화면에서도 쓰지 않는다**(#Preview 제외). 가스·탱크 페이지를
//     시안 언어로 다시 그리며 뺐다 — 채워지는 탱크 그림은 트랜스미터가 없는 이 앱의 **추정치**를
//     측정값처럼 보이게 한다(v5 r 주석이 경계한 바로 그 오해). 페이지는 숫자 + "SPG로 확인" 유보로
//     같은 정보를 정직하게 전달한다. 되살릴 거라면 그 오해를 어떻게 막을지 먼저 정할 것.
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 — 세로 탱크 SVG-like shape + BAR 수치.
//  Swipe Card "TANK" 전용.
//

import SwiftUI

#if os(watchOS)

struct V5TankGraphic: View {
    /// 현재 탱크 압력 (bar) — 사용자 결정 (a): startBar 또는 SAC 추정 잔량
    let currentBar: Int
    /// 남은 비율 0.0~1.0 (UI fill 게이지용)
    let remainingFraction: Double
    /// 가스 라벨 (예: "AIR", "EAN32")
    let gasLabel: String
    /// accent 색상 (잔량 색)
    let accentColor: Color

    var body: some View {
        VStack(spacing: 4) {
            // 탱크 모양
            ZStack(alignment: .bottom) {
                tankShape
                    .fill(Color.white.opacity(0.08))

                // 잔량 fill
                tankShape
                    .fill(accentColor.opacity(0.85))
                    .mask(
                        VStack {
                            Spacer()
                            Rectangle()
                                .frame(height: CGFloat(min(max(remainingFraction, 0), 1)) * tankHeight)
                        }
                        .frame(width: tankWidth, height: tankHeight)
                    )

                // 탱크 외곽선
                tankShape
                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
            }
            .frame(width: tankWidth, height: tankHeight)
        }
    }

    // 탱크 모양 — 상단 좁은 밸브 + 본체
    private let tankWidth: CGFloat = 28
    private let tankHeight: CGFloat = 56

    private var tankShape: some Shape {
        TankShape()
    }
}

private struct TankShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let neckW = rect.width * 0.35
        let neckH = rect.height * 0.10
        let bodyTop = neckH
        let radius: CGFloat = 4

        // 밸브 (상단 사각형)
        p.addRect(CGRect(
            x: (rect.width - neckW) / 2,
            y: 0,
            width: neckW,
            height: neckH
        ))

        // 본체 (둥근 사각형)
        p.addRoundedRect(in: CGRect(
            x: 0,
            y: bodyTop,
            width: rect.width,
            height: rect.height - bodyTop
        ), cornerSize: CGSize(width: radius, height: radius))

        return p
    }
}

#Preview("BAR 165, 56% 잔량") {
    HStack(spacing: 14) {
        V5TankGraphic(
            currentBar: 165,
            remainingFraction: 0.56,
            gasLabel: "AIR",
            accentColor: DiveColors.v5AccentGreen
        )
        VStack(alignment: .leading, spacing: 2) {
            Text("BAR")
                .font(DiveTypography.Watch.label)
                .foregroundColor(DiveColors.v5AccentGreen)
                .kerning(0.5)
            Text("165")
                .font(DiveTypography.Watch.primaryValue)
                .foregroundColor(.white)
                .monospacedDigit()
            Text("AIR")
                .font(DiveTypography.Watch.label)
                .foregroundColor(DiveColors.v5LabelGray)
                .padding(.top, 4)
            Text("56%")
                .font(DiveTypography.Watch.secondaryValue)
                .foregroundColor(DiveColors.v5AccentGreen)
        }
    }
    .padding(8)
    .frame(width: 198, height: 240)
    .background(Color.black)
}

#endif
