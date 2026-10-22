//
//  SignInView.swift
//  DiveComputer
//
//  Apple ID 로그인 화면
//

#if os(iOS)
import SwiftUI
import AuthenticationServices

struct SignInView: View {
    @EnvironmentObject var authManager: AuthManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            // 배경
            DiveColors.iphoneBg.ignoresSafeArea()

            // v2.1 (2026-09-22, 전체 점검): 스크롤이 없어 넘치던 첫 화면. 모든 글자가 Dynamic Type이고 로고 88·
            //   버튼 54·링크 44·아이콘 타일 44pt는 줄어들지 않는데, iPhone SE(가용 647pt)에서 pt-BR은 Spacer를
            //   0으로 눌러도 ≈682pt가 필요했다(ru/fr/es/it/pl/de/nl도 경계 이상, 큰 글자에서는 모든 iPhone).
            //   SwiftUI는 줄 제한 없는 텍스트를 '…'로 잘라 맞췄고, 접근성 크기에선 개인정보·약관 링크가 화면 밖으로
            //   밀려났다. → 스크롤 안에 두되 최소 높이를 화면 높이로 잡아, 들어갈 때는 Spacer가 종전처럼 가운데로 모은다.
            GeometryReader { geo in
            ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Spacer()

                // 앱 로고 — v1.1.4 (2026-07 리뷰): 그라데이션 원+글로우+제네릭 글리프 제거 →
                //   홈과 동일한 실제 브랜드 아이콘(DiveCoreLogo). 그림자는 라이트에서만 미세(HIG 다크=무).
                VStack(spacing: DiveSpacing.xl) {
                    Image("DiveCoreLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                                .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
                        )
                        // Phase 1 (Pressure Slate): 장식 그림자 제거 — 플랫 + 헤어라인 보더.
                        .accessibilityHidden(true)

                    VStack(spacing: DiveSpacing.sm) {
                        Text("app.name".localized)
                            .font(DiveTypography.Phone.screenTitle)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)

                        Text("signin.subtitle".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .multilineTextAlignment(.center)
                    }
                }

                Spacer()

                // 기능 소개 — v1.1.4 (2026-07 리뷰): 4색 무지개 아이콘 → 단일 브랜드 색(statCyan)으로 통일.
                //   "색은 의미를 전달" 원칙 — 단순 기능 나열에 랜덤 색은 템플릿 느낌만 줌(Apple iCloud+ 온보딩 톤).
                VStack(spacing: DiveSpacing.lg) {
                    featureRow(
                        icon: "icloud.fill",
                        title: "signin.feature_sync".localized,
                        subtitle: "signin.feature_sync_desc".localized
                    )

                    featureRow(
                        icon: "applewatch",
                        title: "signin.feature_watch".localized,
                        subtitle: "signin.feature_watch_desc".localized
                    )

                    featureRow(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "signin.feature_ai".localized,
                        subtitle: "signin.feature_ai_desc".localized
                    )

                    featureRow(
                        icon: "camera.filters",
                        title: "signin.feature_studio".localized,
                        subtitle: "signin.feature_studio_desc".localized
                    )
                }
                .padding(.horizontal, DiveSpacing.xxl)

                Spacer()

                // Sign in with Apple 버튼
                VStack(spacing: DiveSpacing.lg) {
                    SignInWithAppleButton(.signIn) { request in
                        // v1.1.2 (2026-06 privacy): .email 스코프 제거 — 앱은 credential.email을
                        //   읽거나 저장/전송하지 않음(AuthManager는 user/fullName만 사용). 미사용 스코프를
                        //   요청하지 않아 ASC '이메일 미수집'을 의도상 명확히 하고 사용자 공유 항목 최소화.
                        request.requestedScopes = [.fullName]
                    } onCompletion: { result in
                        authManager.handleSignInResult(result)
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))

                    Text("signin.privacy_note".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .multilineTextAlignment(.center)

                    // v5 r (2026-05-29): 계정 생성 시점 법적 고지 링크 (Apple 5.1.1(i) 베스트프랙티스)
                    #if !os(watchOS)
                    HStack(spacing: DiveSpacing.md) {
                        Link("signin.privacy_policy".localized, destination: AppConfig.URLs.privacyPolicy)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        Text("·").foregroundColor(DiveColors.iphoneLabelTertiary)
                        Link("signin.terms_of_service".localized, destination: AppConfig.URLs.termsOfService)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .font(DiveTypography.Phone.caption)
                    .tint(DiveColors.statCyan)
                    #endif
                }
                .padding(.horizontal, DiveSpacing.xxl)
                .padding(.bottom, DiveSpacing.xxxl)
            }
            .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            }
        }
        // v4.0.7: 로그인 실패 시 사용자 가시 에러 alert
        .alert(
            "signin.error_title".localized,
            isPresented: Binding(
                get: { authManager.lastSignInError != nil },
                set: { if !$0 { authManager.lastSignInError = nil } }
            )
        ) {
            Button("common.ok".localized, role: .cancel) {
                authManager.lastSignInError = nil
            }
        } message: {
            Text(authManager.lastSignInError ?? "signin.error_generic".localized)
        }
    }

    // MARK: - 기능 소개 행

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: DiveSpacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(DiveColors.statCyan.opacity(0.14))
                    .frame(width: 44, height: 44)

                Image(systemName: icon)
                    .font(.system(.title3, weight: .medium))
                    .foregroundColor(DiveColors.statCyan)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)

                Text(subtitle)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }

            Spacer()
        }
    }
}
#endif
