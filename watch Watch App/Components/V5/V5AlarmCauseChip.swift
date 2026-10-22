//
//  V5AlarmCauseChip.swift
//  watch Watch App
//
//  v2.0.1 (2026-09, 감사 3라운드): ScubaMainScreenV2.v5AlarmCauseChip 의 본체를 옮겼다.
//  나침반 페이지(V5CompassDepthPage)는 별도 구조체라 화면의 메서드를 쓸 수 없는데, 워터락 중 크라운은
//  페이지를 넘기지 않으므로 그 페이지에도 같은 칩이 필요하다.
//

import SwiftUI

/// 알람 원인 칩. 칩 = 좌우 여백 10 + (아이콘 9 + 간격 3) → 짧은 코드는 텍스트에 80pt, 긴 코드는 아이콘을 빼 92pt
/// (히어로 라벨 줄 102pt 기준). 13자 이상이면 아이콘을 뺀다 — 아이콘은 색맹 대비 중복 신호이고 원인을 말하는 건 글자다.
struct V5AlarmCauseChip: View {
    let code: String
    let icon: String?
    let color: Color

    var body: some View {
        let showIcon = code.count <= 12
        return HStack(spacing: 3) {
            if showIcon, let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .bold))
            }
            Text(code)
                .font(.system(size: 9, weight: .heavy))
                .kerning(0.2)
                .lineLimit(1)
                .minimumScaleFactor(0.9)   // 바닥 8.1pt — 마스크 너머 가독 하한(8pt) 위
        }
        .foregroundColor(.black)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(color)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(code))
    }
}
