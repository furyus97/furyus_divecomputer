//
//  V5StatusBadge.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 — 둥근 사각 1pt 보더 뱃지.
//  AIR/EAN32 같은 가스 타입, 또는 모드 표시 등에 사용.
//  (OC 뱃지는 사용자 결정으로 제거됨 — 본 컴포넌트는 일반 보더 뱃지로 유지)
//

import SwiftUI

#if os(watchOS)

struct V5StatusBadge: View {
    let text: String
    let color: Color
    /// 폰트 사이즈 (기본 10pt)
    var fontSize: CGFloat = 10
    /// 가로 패딩
    var hPadding: CGFloat = 6
    /// 세로 패딩
    var vPadding: CGFloat = 2

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(color)
            .kerning(0.5)
            .padding(.horizontal, hPadding)
            .padding(.vertical, vPadding)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(color, lineWidth: 1)
            )
    }
}

#Preview("Various badges") {
    VStack(spacing: 6) {
        HStack(spacing: 6) {
            V5StatusBadge(text: "AIR", color: DiveColors.v5AccentBlue)
            V5StatusBadge(text: "EAN32", color: DiveColors.v5AccentGreen)
            V5StatusBadge(text: "DECO", color: DiveColors.v5AccentRed)
        }
        HStack(spacing: 6) {
            V5StatusBadge(text: "SCUBA", color: DiveColors.v5AccentBlue)
            V5StatusBadge(text: "READY", color: DiveColors.v5AccentOrange)
        }
    }
    .padding(8)
    .frame(width: 198)
    .background(Color.black)
}

#endif
