//
//  CloudBackupOverlay.swift
//  DiveComputer
//
//  iCloud 백업 진행 시 반투명 오버레이 표시
//

#if os(iOS)
import SwiftUI

struct CloudBackupOverlay: View {
    @State private var isAnimating = false

    var body: some View {
        ZStack {
            // v1.1.2 (2026-06): 풀스크린 모달 dim(0.45)을 가벼운 스크림(0.12)으로 — 저장 HUD가
            //   해상 느린 업로드에 화면을 막는 모달처럼 보이지 않게(상위에서 allowsHitTesting(false)로
            //   터치도 통과). 로컬 저장은 즉시 완료되므로 차단할 이유가 없다.
            Color.black.opacity(0.12)
                .ignoresSafeArea()

            // 중앙 카드
            VStack(spacing: DiveSpacing.lg) {
                // iCloud 동기화 히어로 마크 (단일 — 펄스 애니메이션)
                //   앱 로고 + 별도 iCloud 글리프의 2중 마크를 단일 히어로로 통합.
                //   72pt 원은 EmptyStateView 히어로 원과 동일 규격.
                ZStack {
                    Circle()
                        .fill(DiveColors.statBlue.opacity(0.12))
                        .frame(width: 72, height: 72)

                    Image(systemName: "icloud.and.arrow.up.fill")
                        .font(DiveTypography.Phone.metricNumber)
                        .foregroundStyle(DiveColors.statBlue)
                        .symbolEffect(.variableColor.iterative, isActive: isAnimating)
                }

                // 텍스트
                VStack(spacing: DiveSpacing.xs) {
                    Text("backup.syncing".localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)

                    Text("backup.syncing_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, DiveSpacing.xxxl)
            .padding(.vertical, DiveSpacing.xxl)
            .background(
                // Phase 1 (Pressure Slate): material·그림자 제거 — 불투명 카드 + 헤어라인 스트로크.
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .fill(DiveColors.iphoneCard)
                    .overlay(
                        RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                            .stroke(DiveColors.statBlue.opacity(0.2), lineWidth: 1)
                    )
            )
        }
        .onAppear {
            isAnimating = true
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}

#Preview {
    ZStack {
        Color(red: 0.043, green: 0.059, blue: 0.078)
            .ignoresSafeArea()
        CloudBackupOverlay()
    }
}

#endif
