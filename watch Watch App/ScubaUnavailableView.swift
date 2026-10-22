//
//  ScubaUnavailableView.swift
//  watch Watch App
//
//  2.2 (오너 결정 §15, 2026-09-27): 스쿠버를 제공하지 않는 워치(WatchDepthCapability)에서 스쿠버 모드였던 사용자가
//  보는 설명 화면. 런처의 START 카드(스쿠버 불가 표시)를 누르면 뜬다. 크래시도 무반응도 아닌 **이유**를 보인다.
//
//  - 문구는 '이 워치는 스쿠버 수심을 잴 수 없다 · Apple Watch Ultra가 필요하다 · 이 워치가 지원하는 프리다이빙은 그대로'.
//    40 m라는 숫자는 쓰지 않는다(오너 결정 §15 — 전체 엔타이틀먼트 전에는 40 m 지원을 말하지 않는다).
//  - '프리다이빙 사용'은 설정·온보딩과 **같은 안전 고지 게이트**를 거친다(FreediveSafetyNotice · disclaimer.point5_*).
//    동의 전에는 모드를 바꾸지 않는다 — 세 진입점이 서로 다른 문서에 동의를 받으면 안 된다.
//  - 기존 설정은 지우지 않는다. 사용자가 고르기 전까지 저장된 모드(스쿠버)는 그대로이고, 아이폰과의 동기화도 그대로다.
//

import SwiftUI

#if os(watchOS)

struct ScubaUnavailableView: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pendingFreediveSafetyNotice = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Image(systemName: "applewatch.slash")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .accessibilityHidden(true)
                Text("device.scuba_unavailable.title".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("device.scuba_unavailable.body".localized)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)

                if FreediveThresholds.freediveEnabled {
                    Button {
                        if FreediveSafetyNotice.acceptedVersion < FreediveSafetyNotice.currentVersion {
                            pendingFreediveSafetyNotice = true
                        } else {
                            settingsManager.settings.diveMode = .freedive
                            dismiss()
                        }
                    } label: {
                        Text("device.scuba_unavailable.use_freedive".localized)
                            .font(.system(size: 14, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .padding(.top, DiveSpacing.xs)
                }

                Button {
                    dismiss()
                } label: {
                    Text("common.ok".localized)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(.horizontal, DiveSpacing.sm)
        }
        .background(Color.black)
        // 설정·온보딩과 같은 고지·동의(FreediveSafetyGateTests가 세 진입점의 키를 대조한다).
        .alert("disclaimer.point5_title".localized, isPresented: $pendingFreediveSafetyNotice) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("disclaimer.accept".localized) {
                FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)
                settingsManager.settings.diveMode = .freedive
                dismiss()
            }
        } message: {
            Text("disclaimer.point5_desc".localized)
        }
    }
}

#endif
