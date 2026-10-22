import SwiftUI

#if os(watchOS)

struct WatchOnboardingView: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared
    @State private var currentStep = 0
    // v1.1.4 (2026-07): 온보딩은 이제 WatchSettingsView '온보딩 다시 보기'에서 opt-in 시트로만 제시된다
    //   (루트 자동 표시 제거 — 물속 갇힘 버그 수정). 완료/닫기 시 시트를 닫기 위한 dismiss.
    @Environment(\.dismiss) private var dismiss
    // v1.2 (2026-06 UX): 면책 동의는 명시 버튼으로만 — 미동의 상태로는 스와이프로 면책 페이지를 통과할 수 없음
    @State private var hasAgreedToDisclaimer = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                TabView(selection: $currentStep) {
                    // 1. 환영 화면 — v1.2 (2026-06 UX): "화면을 탭하세요" 안내와 일치하도록 탭으로 다음 페이지 진행
                    WelcomeStep(onClose: { dismiss() })
                        .contentShape(Rectangle())
                        .onTapGesture { advance(to: 1) }
                        .tag(0)

                    // 2. 안전 면책 (v5 r 2026-05-29) — 주 장비인 워치에 면책 동의
                    // v1.2 (2026-06 UX): 탭 진행 없음 — 명시적 "동의하고 계속" 버튼으로만 통과 (아래 onChange 가드와 한 쌍)
                    SafetyDisclaimerStep(onAgree: agreeToDisclaimer)
                        .tag(1)

                    // 3. 다이빙 모드 선택
                    // v1.2 (2026-06 정밀): 스쿠버 전용(단일 카드) 모드에서 카드 탭이 진행되도록 advance 클로저 주입
                    // v1.2 (2026-06 P1 UX): 인터랙티브 페이지 — 페이지 전체 탭 진행 제거(인페이지 버튼 탭과 동시 발동해 조기 진행되던 문제). 카드 onAdvance 버튼 또는 verticalPage 스와이프로만 진행
                    DiveModeStep(onAdvance: { advance(to: 3) })
                        .tag(2)

                    // 4. 가스 설정
                    // v1.2 (2026-06 P1 UX): 인터랙티브 페이지 — 페이지 전체 탭 진행 제거(가스 선택 버튼 탭과 동시 발동해 조기 진행되던 문제). verticalPage 스와이프로만 진행
                    TankSetupStep()
                        .tag(3)

                    // 5. PPO₂ 한계 안내 (v4.0.8 audit fix M3)
                    // v1.2 (2026-06 P1 UX): 인터랙티브 페이지 — 페이지 전체 탭 진행 제거(PPO₂ 버튼 탭과 동시 발동해 조기 진행되던 문제). verticalPage 스와이프로만 진행
                    PPO2EducationStep()
                        .tag(4)

                    // 6. 다이빙 시작법 (v5 r 2026-05-29) — Action Button/워터락/종료
                    HowToDiveStep()
                        .contentShape(Rectangle())
                        .onTapGesture { advance(to: 6) }
                        .tag(5)

                    // 7. 완료 — v1.2 (2026-06 UX): 마지막 페이지는 탭 진행 없음, "시작하기" 버튼으로만 완료
                    CompletionStep(onComplete: completeOnboarding)
                        .tag(6)
                }
                .tabViewStyle(.verticalPage)
                // v1.2 (2026-06 UX): 면책 미동의 상태에서 스와이프로 면책(태그 1) 이후 페이지 진입 시 즉시 복귀
                .onChange(of: currentStep) { _, newStep in
                    if newStep > 1 && !hasAgreedToDisclaimer {
                        withAnimation { currentStep = 1 }
                    }
                }
            }
            .toolbar(.hidden)
        }
    }

    private func completeOnboarding() {
        settingsManager.hasCompletedOnboarding = true
        primePermissions()
        // v1.1.4 (2026-07): opt-in 시트로 제시되므로 완료 시 스스로 닫는다(루트 게이트가 더 이상 온보딩을 걷어내지 않음).
        dismiss()
    }

    // v1.2 (2026-06 UX): 탭 제스처로 다음 페이지 진행 — "화면을 탭하세요" 안내와 실제 제스처를 일치시킴
    private func advance(to step: Int) {
        withAnimation { currentStep = step }
    }

    // v1.2 (2026-06 UX): 면책 동의 — 명시적 버튼 탭으로만 기록하고 다음 페이지로 진행
    private func agreeToDisclaimer() {
        hasAgreedToDisclaimer = true
        withAnimation { currentStep = 2 }
    }

    /// v1.2 (2026-06 실사용 점검): 권한 priming — 온보딩 완료 직후(입수 전, 차분한 시점)에
    /// HealthKit·위치·동작 및 피트니스 권한을 미리 요청한다. 기존에는 첫 'Start SCUBA'/Action Button 순간
    /// (DiveMainView.onAppear)에 시스템 시트가 연달아 떠 Ready 진입이 지연되고, 젖은 손/긴장 상태에서 거부하기 쉬웠음.
    /// v1.1.7 (2026-08): 요청 로직을 PermissionPrimer.requestAll로 일원화(HK → 위치 → CM 순차, HK-off 의사 존중,
    ///   타입 목록은 DiveSensorManager.requestPermissions와 단일 소스). 온보딩에서 한 번 요청했으면 런처의
    ///   최초 실행 권한 시트(PermissionPrimer)는 다시 묻지 않는다.
    private func primePermissions() {
        PermissionPrimer.hasCompleted = true
        PermissionPrimer.requestAll(enableHealthKit: settingsManager.settings.enableHealthKit) { }
    }
}

// MARK: - Step 1: 환영 (Figma v2 Welcome.tsx)

struct WelcomeStep: View {
    // v1.1.4 (2026-07): 온보딩이 설정에서 opt-in 재생되므로, 좌상단 버튼은 '설정 열기'가 아니라 '닫기(X)'.
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {
                Spacer()

                // Wave icon
                Image(systemName: "water.waves")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundColor(DiveColors.figmaCyan)
                    .padding(.bottom, 8)

                // Welcome heading
                Text("onboarding.welcome".localized)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                // App title — Figma v2: cyan color
                Text("DiveCore")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(DiveColors.figmaCyan)
                    .padding(.bottom, 16)

                Spacer()

                // Figma v2: down arrow hint + "TAP TO START"
                VStack(spacing: 6) {
                    Image(systemName: "chevron.compact.down")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(DiveColors.figmaCyan.opacity(0.7))

                    Text("onboarding.tap_to_start".localized)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(DiveColors.figmaCyan)

                    Text("onboarding.tap_screen".localized)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(DiveColors.v5LabelGray)
                }
                .padding(.bottom, 6)
            }
            .padding(.horizontal, 12)

            // Close (X) — top left. v1.1.4: 온보딩은 opt-in 튜토리얼이므로 즉시 닫을 수 있어야 한다.
            VStack {
                HStack {
                    Button(action: onClose) {
                        // v5 craft: 젖은/장갑 낀 손가락용 44pt 히트 영역 — 글리프는 광학적 중앙 유지.
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(DiveColors.figmaCyan)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("common.close".localized))
                    Spacer()
                }
                Spacer()
            }
            .padding(.top, 2)
            .padding(.leading, 6)
        }
    }
}

// MARK: - Step 2: 다이빙 모드 선택 (Figma v2 ModeSelection.tsx)

struct DiveModeStep: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared
    // v1.2 (2026-06 정밀): 부모(WatchOnboardingView)의 페이지 진행을 재사용 — 스쿠버 전용 단일 카드 탭의 다음 페이지 이동용
    var onAdvance: () -> Void = {}
    /// v2.0 (감사): 프리다이브 안전 고지 alert 상태. WatchSettingsView.selectDiveMode와 같은 계약 —
    ///   동의를 받기 전에는 settings.diveMode를 바꾸지 않는다.
    @State private var pendingFreediveSafetyNotice = false
    /// 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치 — 스쿠버 카드는 고를 수 없고, 누르면 이유를 보인다.
    @State private var showScubaUnavailableAlert = false
    private var scubaOffered: Bool { WatchDepthCapability.current.offersScuba }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            Text("onboarding.dive_mode".localized)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .tracking(1)
                .padding(.bottom, 6)

            // Scuba — Figma v2: horizontal card with icon + text + arrow
            // v1.2 (2026-06 정밀): 프리다이브 비활성(단일 카드) 모드에선 스쿠버가 이미 선택돼 탭이 무동작(데드엔드)이었음 → 모드 확정 후 다음 페이지로 진행
            Button(action: {
                // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치(수심계 6 m 한계·수심계 없음)에서는 모드를 바꾸지 않고 이유를 보인다.
                guard scubaOffered else {
                    showScubaUnavailableAlert = true
                    return
                }
                settingsManager.settings.diveMode = .scuba
                if !FreediveThresholds.freediveEnabled { onAdvance() }
            }) {
                HStack(spacing: OnboardingModeCardLayout.spacing) {
                    // Icon circle
                    // v5 craft: 스쿠버 모드 아이덴티티를 하드코드 시안이 아니라 단일 소스(DiveMode.scuba.primaryColor)에서 —
                    //   루트 Start 카드·프리다이브 카드와 동일한 모드 컬러 소스로 통일.
                    Image(systemName: "water.waves")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(DiveMode.scuba.primaryColor)
                        .frame(width: OnboardingModeCardLayout.iconSize, height: OnboardingModeCardLayout.iconSize)
                        .background(
                            Circle()
                                .stroke(DiveMode.scuba.primaryColor.opacity(0.4), lineWidth: 2)
                        )

                    // Text
                    // v2.1 (2026-09-22, 전체 점검): 제목이 영어 리터럴 "Scuba"였다 — 설정은 같은 모드를
                    //   'スキューバ'/'Gerätetauchen'으로 부르는데 첫 화면만 영어였다. 모드 이름은 DiveMode.localizedName 하나.
                    //   번역이 길어져(fr 'Plongée bouteille', de 'Gerätetauchen') 열 폭을 OnboardingModeCardLayout이 정하고
                    //   테스트가 잰다: 제목은 한 줄 + 측정된 축소(0.7배 이상 = 11.2pt 이상, 잘림·단어 중간 끊김 없음).
                    //   두 줄을 허용하지 않는 이유 — 이 페이지는 스크롤이 없는 verticalPage 한 장이라, 제목이 두 줄이 되면
                    //   (fr) 카드가 19pt 커져 아래 안내 문구가 화면 밖으로 밀린다.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DiveMode.scuba.localizedName)
                            .font(.system(size: OnboardingModeCardLayout.titleSize, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(OnboardingModeCardLayout.titleMinimumScale)
                        // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치에서는 기능 설명 대신 'Apple Watch Ultra 필요'(두 줄 이내 — 테스트가 잰다).
                        Text(scubaOffered ? "onboarding.scuba_desc".localized : "device.scuba_unavailable.card".localized)
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(scubaOffered ? DiveMode.scuba.primaryColor.opacity(0.85) : DiveColors.v5LabelGray)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Checkmark or arrow
                    Group {
                        if !scubaOffered {
                            // 2.2 (§15): 고를 수 없는 카드 — 체크·화살표 대신 정보 표시(누르면 이유).
                            Image(systemName: "info.circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(DiveColors.v5LabelGray)
                        } else if settingsManager.settings.diveMode == .scuba {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(DiveMode.scuba.primaryColor)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(DiveMode.scuba.primaryColor)
                        }
                    }
                    .frame(width: OnboardingModeCardLayout.trailingWidth)
                }
                .padding(.horizontal, OnboardingModeCardLayout.cardHorizontalPadding)
                .padding(.vertical, OnboardingModeCardLayout.cardVerticalPadding)
                // v5 craft: 장식용 2-stop 그라데이션 → 모드 컬러 플랫 채움(루트 Start 카드와 동일 전략).
                .background(DiveMode.scuba.primaryColor.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            settingsManager.settings.diveMode == .scuba ? DiveMode.scuba.primaryColor : DiveMode.scuba.primaryColor.opacity(0.3),
                            lineWidth: settingsManager.settings.diveMode == .scuba ? 2 : 1
                        )
                )
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)

            // Freedive — 프리다이빙 카드 (오렌지/wind)
            // v1.2 (2026-06 판정, 사용자 결정): 프리다이브 게이트 OFF면 온보딩에서도 숨김(스쿠버 전용 출시).
            if FreediveThresholds.freediveEnabled {
            // v2.0 (2026-09, 전체 감사): 설정의 selectDiveMode와 **같은 안전 고지 게이트**를 거친다.
            //   종전에는 여기서 settings.diveMode를 직접 .freedive로 써, 설정에 있는 얕은수심 블랙아웃
            //   고지(disclaimer.point5_*)를 통째로 우회했다. FreediveSafetyNotice는 워치 로컬 값이고
            //   아이폰 동의가 채워주지 않으므로(그 파일 주석에 의도로 명시), 아이폰 앱을 한 번도 열지
            //   않은 사용자가 '온보딩 다시 보기 → Freediving'만으로 "혼자 잠수하지 말 것 /
            //   이 앱은 블랙아웃을 감지하지 못함"을 한 번도 못 본 채 프리다이빙에 들어갈 수 있었다.
            //   고지 버전을 2로 올린 이유가 정확히 그 항목이다.
            Button(action: {
                if FreediveSafetyNotice.acceptedVersion < FreediveSafetyNotice.currentVersion {
                    pendingFreediveSafetyNotice = true
                } else {
                    settingsManager.settings.diveMode = .freedive
                }
            }) {
                HStack(spacing: OnboardingModeCardLayout.spacing) {
                    Image(systemName: "wind")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(DiveMode.freedive.primaryColor)
                        .frame(width: OnboardingModeCardLayout.iconSize, height: OnboardingModeCardLayout.iconSize)
                        .background(Circle().stroke(DiveMode.freedive.primaryColor.opacity(0.4), lineWidth: 2))

                    // v2.1 (2026-09-22, 전체 점검): 제목 "Freediving" 리터럴 → DiveMode.localizedName(스쿠버 카드와 같은 규칙).
                    //   설명은 한 줄 + 0.7배 축소라 pt-BR 'Profundidade · STA · DYN'이 7pt까지 줄었다(8pt 하한 아래) —
                    //   스쿠버 설명처럼 감싼다(두 줄 이내, 테스트가 잰다).
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DiveMode.freedive.localizedName)
                            .font(.system(size: OnboardingModeCardLayout.titleSize, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(OnboardingModeCardLayout.titleMinimumScale)
                        Text("onboarding.freedive_desc".localized)
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(DiveMode.freedive.primaryColor.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Group {
                        if settingsManager.settings.diveMode == .freedive {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(DiveMode.freedive.primaryColor)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(DiveMode.freedive.primaryColor)
                        }
                    }
                    .frame(width: OnboardingModeCardLayout.trailingWidth)
                }
                .padding(.horizontal, OnboardingModeCardLayout.cardHorizontalPadding)
                .padding(.vertical, OnboardingModeCardLayout.cardVerticalPadding)
                // v5 craft: 장식용 2-stop 그라데이션 → 모드 컬러 플랫 채움(스쿠버 카드·루트 Start 카드와 동일 전략).
                .background(DiveMode.freedive.primaryColor.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            settingsManager.settings.diveMode == .freedive ? DiveMode.freedive.primaryColor : DiveMode.freedive.primaryColor.opacity(0.3),
                            lineWidth: settingsManager.settings.diveMode == .freedive ? 2 : 1
                        )
                )
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)
            }  // v1.2 (2026-06 판정): FreediveThresholds.freediveEnabled 게이트 종료

            // Figma v2: divider + instruction + arrow
            Rectangle()
                .fill(Color(white: 0.12))
                .frame(height: 1)
                .padding(.bottom, 6)

            Text("onboarding.select_mode".localized)
                .font(DiveTypography.Watch.label)
                .foregroundColor(DiveColors.v5LabelGray)
                .padding(.bottom, 2)

            Image(systemName: "chevron.compact.down")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(DiveColors.figmaCyan.opacity(0.7))
                .padding(.bottom, 1)

            Text("onboarding.select_or_swipe".localized)
                .font(DiveTypography.Watch.label)
                .foregroundColor(DiveColors.figmaCyan)
        }
        .padding(.horizontal, 10)
        // v2.0 (2026-09, 전체 감사): 설정 화면(WatchSettingsView.selectDiveMode)과 동일한 고지·동의.
        //   문구 키도 같다 — 두 진입점이 서로 다른 문서에 동의를 받으면 안 된다.
        .alert("disclaimer.point5_title".localized, isPresented: $pendingFreediveSafetyNotice) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("disclaimer.accept".localized) {
                FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)
                settingsManager.settings.diveMode = .freedive
            }
        } message: {
            Text("disclaimer.point5_desc".localized)
        }
        // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치 — 런처 설명 시트·설정과 같은 문구.
        .alert("device.scuba_unavailable.title".localized, isPresented: $showScubaUnavailableAlert) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text("device.scuba_unavailable.body".localized)
        }
    }
}

// MARK: - Step 3: 가스 설정 (Figma v2 GasSettings.tsx)

struct TankSetupStep: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared

    var body: some View {
        VStack(spacing: 0) {
            // Title — Figma v2: compact centered
            Text("onboarding.gas_settings".localized)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .tracking(1)
                .padding(.bottom, 8)

            if settingsManager.settings.diveMode == .scuba {
                // Gas type label
                Text("onboarding.gas_type".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(DiveColors.v5LabelGray)
                    .tracking(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)

                // Gas selection button — Figma v2: horizontal layout
                NavigationLink(destination: GasSelectionView()) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // v2.1 (2026-09-22, 전체 점검): 'Air' 영어 리터럴 → gas.air(Luft/Воздух/공기…).
                            Text(settingsManager.tankConfig.tankType == .air
                                 ? TankConfig.TankType.air.localizedName
                                 : "EAN\(settingsManager.tankConfig.oxygenPercent)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                            Text("O\u{2082} \(settingsManager.tankConfig.oxygenPercent)% / N\u{2082} \(100 - settingsManager.tankConfig.oxygenPercent)%")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(DiveColors.v5LabelGray)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(DiveColors.figmaGreen)
                                .frame(width: 8, height: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(DiveColors.v5LabelGray)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(Color(white: 0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color(white: 0.25), lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)

                // Figma v2: Info card
                // v2.1 (2026-09-22, 전체 점검): 이 카드는 가스와 무관하게 '일반 공기 — 표준 공기 혼합물'을 그렸다.
                //   Nitrox를 고르면 바로 위 버튼은 EAN32, 아래에는 나이트록스 전용 MOD 행이 뜨는데 그 사이에서
                //   '표준 공기'라고 말해, 가스 설정을 가르치는 유일한 화면이 스스로 모순됐다. 선택한 가스를 따른다.
                //   나이트록스 설명은 언어마다 공기 설명보다 길지 않게 맞췄다 — MOD 행이 더해져도 페이지가 전보다
                //   길어지지 않게(테스트가 줄 수를 잰다).
                let isNitrox = settingsManager.tankConfig.tankType == .nitrox
                HStack(alignment: .top, spacing: OnboardingModeCardLayout.gasCardSpacing) {
                    Image(systemName: "aqi.medium")
                        .font(.system(size: 16))
                        .foregroundColor(DiveColors.figmaCyan)
                        .frame(width: OnboardingModeCardLayout.gasCardIconWidth)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(isNitrox ? "gas.nitrox".localized : "onboarding.normal_air".localized)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                        Text(isNitrox ? "onboarding.nitrox_desc".localized : "onboarding.air_desc".localized)
                            .font(DiveTypography.Watch.caption)
                            .foregroundColor(DiveColors.v5LabelGray)
                            .lineSpacing(2)
                    }
                }
                .padding(OnboardingModeCardLayout.gasCardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(white: 0.2), lineWidth: 1)
                )
                .padding(.bottom, 6)

                // MOD for nitrox
                if settingsManager.tankConfig.tankType == .nitrox {
                    let mod = calculateMOD(o2Percent: settingsManager.tankConfig.oxygenPercent)
                    HStack {
                        Text("MOD (PPO₂ \(UnitConversion.decimal(settingsManager.settings.ppO2Dive, fractionDigits: 2)))")
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(DiveColors.v5LabelGray)
                        Spacer()
                        // v2.0 (감사): 항상 미터로 찍혀, 같은 탱크를 가스 선택 화면은 "MOD 111ft"로,
                        //   온보딩은 "MOD 34m"으로 보여줬다(GasSelectionView.displayMOD 대조).
                        //   MOD는 산소 독성 한계다 — 앱을 처음 세팅하는 순간 잘못 기억하면 그대로 초과 잠수로 이어진다.
                        // v2.0 (감사 2라운드): 가스 선택 화면과 **같은 규칙** — 상한이므로 내림, 같은 포맷 경로.
                        Text(UnitConversion.formatDepth(
                            settingsManager.settings.depthUnit == .feet
                                ? UnitConversion.depthInMeters(
                                    fromFeet: UnitConversion.depthInFeet(fromMeters: mod).rounded(.down))
                                : (mod * 10).rounded(.down) / 10,
                            unit: settingsManager.settings.depthUnit))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(DiveColors.figmaOrange)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }

                // Figma v2: divider + instruction
                Rectangle()
                    .fill(Color(white: 0.12))
                    .frame(height: 1)
                    .padding(.bottom, 4)

                Text("onboarding.confirm_settings".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(DiveColors.v5LabelGray)
                    .padding(.bottom, 1)

                Image(systemName: "chevron.compact.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(DiveColors.figmaCyan.opacity(0.7))

                Text("onboarding.tap_or_swipe".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(DiveColors.figmaCyan)
            } else {
                // 프리다이브: 가스 대신 종목(Depth/STA/DYN) 선택
                Text("freedive.discipline.title".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(DiveColors.v5LabelGray)
                    .tracking(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)

                ForEach(FreediveDiscipline.allCases, id: \.self) { d in
                    Button(action: { settingsManager.settings.freediveDiscipline = d }) {
                        HStack {
                            Text(d.localizedName)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Spacer()
                            Image(systemName: settingsManager.settings.freediveDiscipline == d ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14))
                                .foregroundColor(DiveMode.freedive.primaryColor)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.1)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(settingsManager.settings.freediveDiscipline == d ? DiveMode.freedive.primaryColor : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 4)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
    }

    private func calculateMOD(o2Percent: Int) -> Double {
        let ppO2 = settingsManager.settings.ppO2Dive
        let fO2 = Double(o2Percent) / 100.0
        return GasPhysics.maxOperatingDepth(fO2: fO2, ppO2Max: ppO2)
    }
}

// MARK: - Step 4: PPO₂ 한계 안내 (v4.0.8 audit fix M3)
//
// 다이빙 산소 부분압(PPO₂) 한계 교육 + 설정 단계.
// 사용자가 의도하지 않게 위험한 PPO₂ 한계로 다이빙하지 않도록 onboarding에서 명시.
// NOAA 권장: working 1.40 bar / contingency 1.60 bar.

struct PPO2EducationStep: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared

    var body: some View {
        // v1.2 (2026-06 UX): .verticalPage TabView 안의 내부 세로 ScrollView가 페이지 스와이프를 가로채
        // 다음 페이지로 못 넘어가던 문제 — .basedOnSize로 콘텐츠가 화면에 맞거나 스크롤 끝에 닿으면
        // 세로 드래그를 부모 페이지 TabView에 양보해 스와이프-투-넥스트가 복원됨(레이아웃 불변).
        ScrollView {
            VStack(spacing: 8) {
                // 헤더
                Image(systemName: "wind")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(DiveColors.figmaCyan)
                    .padding(.top, 4)

                Text("onboarding.ppo2.title".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)

                // v2.1 (2026-09-22, 전체 점검): lineLimit(3)이 de/es/fr/it/pl/pt-BR/ru에서(4줄 필요) NOAA 권장
                //   '1.40 … / 1.60 …'의 뒤쪽 절반을 '…'로 잘랐다. 이 페이지는 ScrollView라 줄 제한이 필요 없다 —
                //   안전 문구는 전부 보인다(아래 세 문구도 같은 규칙).
                Text("onboarding.ppo2.desc".localized)
                    .font(DiveTypography.Watch.caption)
                    .foregroundColor(DiveColors.labelSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                // Working PPO₂ (다이빙 단계 — 추천 1.40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("label.ppo2_dive".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(DiveColors.v5LabelGray)
                    HStack(spacing: 4) {
                        ForEach([1.30, 1.40, 1.50], id: \.self) { value in
                            ppo2Chip(value: value,
                                     isSelected: settingsManager.settings.ppO2Dive == value,
                                     warning: value >= 1.50) {
                                settingsManager.settings.ppO2Dive = value
                            }
                        }
                    }
                    Text(settingsManager.settings.ppO2Dive >= 1.50
                         ? "settings.ppo2.dive_warning".localized
                         : "onboarding.ppo2.working_default".localized)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(settingsManager.settings.ppO2Dive >= 1.50 ? DiveColors.ndlWarning : DiveColors.v5LabelGray)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)

                // Deco PPO₂ (감압 단계 — NOAA contingency 1.60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("label.ppo2_deco".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(DiveColors.v5LabelGray)
                    HStack(spacing: 4) {
                        ForEach([1.50, 1.60], id: \.self) { value in
                            ppo2Chip(value: value,
                                     isSelected: settingsManager.settings.ppO2Deco == value,
                                     warning: value >= 1.60) {
                                settingsManager.settings.ppO2Deco = value
                            }
                        }
                    }
                    Text("onboarding.ppo2.deco_default".localized)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(DiveColors.v5LabelGray)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        // v1.2 (2026-06 UX): 콘텐츠가 화면에 맞으면 바운스/스크롤 제스처 비소비 → .verticalPage 스와이프가 통과
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func ppo2Chip(value: Double, isSelected: Bool, warning: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(UnitConversion.decimal(value, fractionDigits: 2))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(isSelected ? .black : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected
                              ? (warning ? DiveColors.ndlWarning : DiveColors.figmaCyan)
                              : Color(white: 0.15))
                )
                // v5 craft: 젖은/장갑 낀 손가락용 ~44pt 히트 영역 — 필 시각 크기는 유지하고 탭 영역만 확장.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Safety Disclaimer (v5 r 2026-05-29) — 주 장비 면책 동의

struct SafetyDisclaimerStep: View {
    // v1.2 (2026-06 UX): 스와이프 암묵 동의 제거 — 명시적 동의 버튼 콜백
    let onAgree: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.orange)
                    .padding(.top, 6)

                Text("onboarding.disclaimer.title".localized)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)

                Text("onboarding.disclaimer.body".localized)
                    .font(.system(size: 10))
                    .foregroundColor(Color(white: 0.7))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 6)

                // v1.2 (2026-06 UX): 스와이프 암묵 동의 → 명시적 "동의하고 계속" 버튼. 버튼 탭으로만 다음 진행(스와이프는 onChange 가드로 복귀).
                VStack(spacing: 5) {
                    Text("onboarding.disclaimer.agree_hint".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)

                    Button(action: onAgree) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text("onboarding.disclaimer.agree_button".localized)
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        // v5 craft: 확정 CTA는 경고 오렌지가 아니라 액션 액센트(v5AccentBlue) —
                        //   경고(오렌지)는 위 경고 삼각형/힌트에만 예약. 검은 글자로 AA 대비 확보.
                        .background(DiveColors.v5AccentBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - How To Dive (v5 r 2026-05-29) — 다이빙 시작/종료 조작 안내

struct HowToDiveStep: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("onboarding.howto.title".localized)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)

                howtoRow(icon: "button.programmable", color: DiveColors.figmaCyan,
                         title: "onboarding.howto.start_title".localized,
                         // v2.1 (단위 점검): 자동 시작 수심(DiveThresholds.diveEntryDepth)을 사용자 단위로 — "1.2 m" / "4 ft".
                         desc: String(format: "onboarding.howto.start_desc".localized,
                                      AlarmDepthText.phrase(meters: DiveThresholds.diveEntryDepth,
                                                            unit: WatchSettingsManager.shared.settings.depthUnit,
                                                            metricFractionDigits: 1)))
                howtoRow(icon: "drop.fill", color: DiveColors.figmaCyan,
                         title: "onboarding.howto.waterlock_title".localized,
                         desc: "onboarding.howto.waterlock_desc".localized)
                howtoRow(icon: "arrow.up.circle.fill", color: DiveColors.figmaGreen,
                         title: "onboarding.howto.end_title".localized,
                         desc: "onboarding.howto.end_desc".localized)

                // Phase 6 (§조건 2 온보딩 반영): VNext 물리 조작 체계 — 다이빙 중 조작 + 수동 종료.
                if UIRenewal.phase4WatchRenderer {
                    howtoRow(icon: "button.horizontal.top.press", color: DiveColors.figmaCyan,
                             title: "onboarding.howto.controls_title".localized,
                             desc: "onboarding.howto.controls_desc".localized)
                    howtoRow(icon: "hand.point.up.left.fill", color: DiveColors.figmaYellow,
                             title: "onboarding.howto.manual_end_title".localized,
                             desc: "onboarding.howto.manual_end_desc".localized)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func howtoRow(icon: String, color: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(color)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                Text(desc)
                    .font(DiveTypography.Watch.caption)
                    .foregroundColor(DiveColors.labelSecondary)
                    .lineSpacing(1.5)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Step 5: 완료 (Figma v2 Ready.tsx)

struct CompletionStep: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            // Figma v2: w-24 pulsing green circle + checkmark
            ZStack {
                Circle()
                    .fill(DiveColors.figmaGreen)
                    .frame(width: 52, height: 52)

                Image(systemName: "checkmark")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.black)
            }

            // Ready heading — Figma v2: text-3xl font-black
            Text("onboarding.ready".localized)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)

            // Description — Figma v2: text-sm bilingual
            Text("onboarding.ready_desc".localized)
                .font(.system(size: 10))
                .foregroundColor(DiveColors.v5LabelGray)
                .multilineTextAlignment(.center)

            // Start button — Figma v2: rounded-2xl, bg-cyan-500, with arrow
            Button(action: onComplete) {
                HStack(spacing: 6) {
                    Text("onboarding.start".localized)
                        .font(.system(size: 14, weight: .bold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                // v5 craft: 완료 CTA를 하드코드 RGB가 아니라 SafetyDisclaimer 확정 버튼과 동일한
                //   액션 액센트(v5AccentBlue)로 통일 — 한 온보딩 플로우에 CTA 색이 둘이던 seam 제거.
                .background(DiveColors.v5AccentBlue)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)

            // Info badges row — 모드별: 스쿠버=AIR/GF/SCUBA, 프리다이브=FREEDIVE/종목
            HStack(spacing: 6) {
                // v5 craft: '무지개 칩'(시안 가스 / 초록 GF / 노랑 모드) 제거 —
                //   모드 이름 배지만 모드 아이덴티티 색, 데이터 배지(가스·GF·종목)는 중립 그레이로 통일.
                if settingsManager.settings.diveMode == .freedive {
                    FigmaInfoBadge(
                        text: "FREEDIVE",
                        textColor: DiveMode.freedive.primaryColor
                    )
                    FigmaInfoBadge(
                        text: settingsManager.settings.freediveDiscipline.localizedName,
                        textColor: DiveColors.v5LabelGray
                    )
                } else {
                    FigmaInfoBadge(
                        text: settingsManager.tankConfig.tankType == .air ? "AIR" : "EAN\(settingsManager.tankConfig.oxygenPercent)",
                        textColor: DiveColors.v5LabelGray
                    )
                    FigmaInfoBadge(
                        text: "GF \(Int(settingsManager.settings.conservativeLevel.gfLow * 100))/\(Int(settingsManager.settings.conservativeLevel.gfHigh * 100))",
                        textColor: DiveColors.v5LabelGray
                    )
                    FigmaInfoBadge(
                        text: "SCUBA",
                        textColor: DiveMode.scuba.primaryColor
                    )
                }
            }
            .padding(.bottom, 4)
        }
        .padding(.horizontal, 10)
    }
}

// MARK: - Mode card layout contract

/// v2.1 (2026-09-22, 전체 점검): 온보딩 모드 카드의 폭 계약. 제목이 로컬라이즈되면서(fr 'Plongée bouteille',
/// de 'Gerätetauchen', pt-BR 'Mergulho Livre') 열 폭을 뷰의 매직넘버로 둘 수 없게 됐다 — 뷰와 테스트가 같은 숫자를 읽는다.
///
/// 페이지 폭 201pt = 205pt 캔버스 − 시스템 여백 2pt×2(런처와 같은 보수 가정), 페이지 좌우 패딩 10pt.
/// 텍스트 열은 Spacer 없이 아이콘·간격·체크 표시만 뺀다(= 97pt).
enum OnboardingModeCardLayout {
    static let pageWidth: CGFloat = 201
    static let pageHorizontalPadding: CGFloat = 10
    static let cardHorizontalPadding: CGFloat = 10
    static let iconSize: CGFloat = 30
    static let spacing: CGFloat = 8
    static let trailingWidth: CGFloat = 18
    static let titleSize: CGFloat = 16
    static let titleMinimumScale: CGFloat = 0.7
    /// 카드 세로 패딩 — 10 → 8. 설명이 두 줄이 되는 로케일(es/fr/it/pl/pt-BR/ru의 프리다이브 설명은 종전
    ///   한 줄 0.7배 = 7pt로 8pt 하한 아래였다)에서도 페이지 전체 높이가 종전 영어 페이지를 넘지 않게 한다(탭 영역 ≥ 44pt 유지).
    static let cardVerticalPadding: CGFloat = 8
    static let descriptionSize: CGFloat = 10
    static var textColumnWidth: CGFloat {
        pageWidth - 2 * pageHorizontalPadding - 2 * cardHorizontalPadding - iconSize - 2 * spacing - trailingWidth
    }

    // 가스 페이지 정보 카드(공기/나이트록스 설명) — 페이지 패딩 10 + 카드 패딩 10, 아이콘 18, 간격 8(= 135pt).
    static let gasCardPadding: CGFloat = 10
    static let gasCardIconWidth: CGFloat = 18
    static let gasCardSpacing: CGFloat = 8
    static var gasCardTextWidth: CGFloat {
        pageWidth - 2 * pageHorizontalPadding - 2 * gasCardPadding - gasCardIconWidth - gasCardSpacing
    }
}

#Preview {
    WatchOnboardingView()
}

#endif
