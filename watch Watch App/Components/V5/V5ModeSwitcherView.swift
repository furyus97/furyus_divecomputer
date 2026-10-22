//
//  V5ModeSwitcherView.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): Phase 5 — 다이빙 모드 선택 화면.
//  SCUBA / GAUGE / FREEDIVE / SETTINGS 4 아이콘 그리드.
//  현재 SCUBA만 active. GAUGE/FREEDIVE는 lock placeholder (v5.1 예정).
//

import SwiftUI

#if os(watchOS)

enum V5DiveModeType: String, Identifiable, CaseIterable {
    case scuba, gauge, freedive, settings
    var id: String { rawValue }

    var label: String {
        switch self {
        case .scuba:    return "SCUBA"
        case .gauge:    return "GAUGE"
        case .freedive: return "FREEDIVE"
        case .settings: return "SETTINGS"
        }
    }

    var iconName: String {
        switch self {
        case .scuba:    return "water.waves"
        case .gauge:    return "gauge.medium"
        case .freedive: return "wind"
        case .settings: return "gearshape.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .scuba:    return DiveColors.v5AccentBlue
        // GAUGE has no brand identity — kept neutral so it never borrows the reserved safety green.
        case .gauge:    return Color(white: 0.85)
        case .freedive: return DiveColors.v5AccentOrange
        case .settings: return Color(white: 0.85)
        }
    }

    /// v5.0: 활성 모드 — SCUBA + SETTINGS만 사용 가능. GAUGE/FREEDIVE는 v5.1 예정.
    var isAvailable: Bool {
        true
    }
}

struct V5ModeSwitcherView: View {
    /// 현재 활성 모드 (체크 표시용)
    let currentMode: V5DiveModeType
    /// 모드 선택 콜백
    let onSelect: (V5DiveModeType) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 30)  // 시스템 status bar

            HStack {
                Text("MODE & STATUS")
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(.horizontal, DiveSpacing.md)
            .padding(.bottom, 14)

            HStack(alignment: .top, spacing: 6) {
                modeCell(.scuba)
                modeCell(.gauge)
                modeCell(.freedive)
                modeCell(.settings)
            }
            .padding(.horizontal, DiveSpacing.sm)

            Spacer(minLength: 0)
        }
        .background(Color.black.ignoresSafeArea())
    }

    @ViewBuilder
    private func modeCell(_ mode: V5DiveModeType) -> some View {
        let active = mode == currentMode
        Button(action: { if mode.isAvailable { onSelect(mode) } }) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: 1)
                        .frame(width: 40, height: 40)
                    Circle()
                        .stroke(mode.accentColor, lineWidth: active ? 2.4 : 1.7)
                        .frame(width: 31, height: 31)
                    Image(systemName: mode.iconName)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(mode.accentColor)
                }
                Text(mode.label)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(mode.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(mode.subtitle)
                    .font(DiveTypography.Watch.micro)
                    .foregroundColor(Color.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(active ? 1.0 : 0.86)
    }
}

private extension V5DiveModeType {
    var subtitle: String {
        switch self {
        case .scuba:    return "스쿠버 모드"
        case .gauge:    return "게이지 모드"
        case .freedive: return "프리다이빙"
        case .settings: return "설정"
        }
    }
}

#Preview("Mode Switcher") {
    V5ModeSwitcherView(
        currentMode: .scuba,
        onSelect: { print("selected: \($0)") }
    )
    .frame(width: 198, height: 240)
}

#endif
