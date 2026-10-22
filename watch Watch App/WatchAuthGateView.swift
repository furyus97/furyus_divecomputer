//
//  WatchAuthGateView.swift
//  watch Watch App
//
//  iPhone 로그인 안내 화면 (+ Pro 구독 상태 표시)
//  v1.2 (2026-06 실사용 잔여): 만료 read-only — 이 게이트는 '로그인'만 차단한다(로그인되면 메인 진입).
//  Pro 구독은 '새 다이빙 시작' 지점에서 가드(WatchRootView 참조) — 여기 Pro row는 상태 안내용.
//  v4.0.8 (audit fix U6): Pro 구독 상태 row 추가 — Watch 단에서도 미가입 사용자에게 명확히 안내
//

import SwiftUI

struct WatchAuthGateView: View {
    @ObservedObject var connectivity: WatchConnectivityManager

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 앱 아이콘
                ZStack {
                    // v5 craft: 장식용 그라데이션 헤일로 → 저투명 단색 채움(런처 Start·모드 카드와 동일한 플랫 전략).
                    Circle()
                        .fill(DiveColors.depth.opacity(0.15))
                        .frame(width: 60, height: 60)

                    Image(systemName: "water.waves")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(DiveColors.depth)
                }
                .padding(.top, 8)

                // 제목
                Text("watch.auth_gate.title".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(DiveColors.labelPrimary)
                    .multilineTextAlignment(.center)

                // 상태 카드
                VStack(spacing: 12) {
                    // 로그인 상태
                    authStatusRow(
                        icon: "person.crop.circle.fill",
                        title: "watch.auth_gate.signin".localized,
                        isComplete: connectivity.isSignedInOnPhone,
                        completeText: "watch.auth_gate.done".localized,
                        pendingText: "watch.auth_gate.required".localized
                    )
                    // v4.0.8 (audit fix U6): Pro 구독 상태 row.
                    //   미가입자는 새 다이빙 시작 차단 (WatchRootView Action Button 핸들러 참조).
                    //   이미 진행 중인 다이빙은 보호됨 (effectiveAuthorized = ... || isDivingActive).
                    // v1.2 (2026-06 정밀): isProOnPhone(raw 캐시 플래그) 대신 effectiveIsPro 사용.
                    //   1일권 만료 등으로 알려진 만료시각이 지난 stale Pro는 effectiveIsPro=false →
                    //   '활성화됨'이 아니라 만료 안내(pro_expired)를 표시. 다이빙 시작 게이트와 동일 값.
                    authStatusRow(
                        icon: "crown.fill",
                        title: "watch.auth_gate.pro_subscription".localized,
                        isComplete: connectivity.effectiveIsPro,
                        completeText: "watch.auth_gate.pro_active".localized,
                        // v2.2 (§14): '만료'는 워치 권한 기록이 유효 기간과 유예를 모두 지났을 때만 — 구매한 적 없거나
                        //   프로모에서 온 권한은 '필요'로 안내한다(판정은 새 다이빙 게이트와 같은 값, newDiveAccess).
                        pendingText: (connectivity.newDiveAccess == .locked(.expired)
                                      ? "watch.auth_gate.pro_expired"
                                      : "watch.auth_gate.pro_required").localized
                    )
                }
                .padding(12)
                .background(DiveColors.surfaceCard)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("a11y.signin_required".localized))

                // 안내 메시지
                Text("watch.auth_gate.signin_instruction".localized)
                    .font(.system(size: 12))
                    .foregroundColor(DiveColors.labelSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)

                // iPhone 연결 상태
                HStack(spacing: 4) {
                    Circle()
                        .fill(connectivity.isReachable ? DiveColors.safe : DiveColors.labelTertiary)
                        .frame(width: 6, height: 6)

                    Text(connectivity.isReachable
                         ? "watch.auth_gate.phone_connected".localized
                         : "watch.auth_gate.phone_disconnected".localized)
                        .font(.system(size: 11))
                        .foregroundColor(DiveColors.labelTertiary)
                }
                .padding(.top, 4)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(connectivity.isReachable
                                         ? "a11y.phone_connected".localized
                                         : "a11y.phone_disconnected".localized))

                // v3.4: 재시도 버튼 (연결 문제 시 사용자가 수동으로 트리거)
                Button(action: {
                    connectivity.requestAuthStateFromPhone()
                    #if os(watchOS)
                    WKInterfaceDevice.current().play(.click)
                    #endif
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                        Text("authgate.retry_button".localized)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(DiveColors.depth)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(DiveColors.depth.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    // v5 craft: 젖은/장갑 낀 손가락용 ~44pt 히트 영역 — 필 시각 크기는 유지하고 탭 영역만 확장.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .accessibilityLabel(Text("authgate.retry_button".localized))
            }
            .padding(.horizontal, 8)
        }
    }

    // MARK: - Status Row

    private func authStatusRow(
        icon: String,
        title: String,
        isComplete: Bool,
        completeText: String,
        pendingText: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundColor(isComplete ? DiveColors.safe : DiveColors.labelTertiary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DiveColors.labelPrimary)

                Text(isComplete ? completeText : pendingText)
                    .font(.system(size: 11))
                    .foregroundColor(isComplete ? DiveColors.safe : DiveColors.labelSecondary)
            }

            Spacer()

            Image(systemName: isComplete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 16))
                .foregroundColor(isComplete ? DiveColors.safe : DiveColors.labelSecondary)
        }
    }
}
