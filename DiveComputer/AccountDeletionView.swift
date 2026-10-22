//
//  AccountDeletionView.swift
//  DiveComputer
//
//  v4.0.5 (May 6) — Apple Guideline 5.1.1(v) 준수
//  계정 + 모든 사용자 데이터 영구 삭제 UI.
//
//  Apple 정책: 계정 생성을 지원하는 앱(SIWA 사용)은 반드시 계정 삭제 옵션 제공.
//  앱 내에서 직접 처리 (이메일/전화 안내로 대체 불가).
//

#if os(iOS)
import SwiftUI

struct AccountDeletionView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showFinalConfirmation: Bool = false
    @State private var isDeleting: Bool = false
    /// v4.0.8 (audit fix): CloudKit 삭제 실패 시 사용자 안내 — 로컬 데이터 보존됨, 재시도 가능.
    ///   v2.0.1 (감사 P2): 이제 **CloudKit 삭제 실패 전용**이다(아무것도 지워지지 않은 상태).
    @State private var deletionFailed: Bool = false

    /// v2.0.1 (감사 P2): **클라우드는 지워졌고 기기 파일 정리만 실패**한 상태.
    ///   위 deletionFailed와 안내 문구가 정반대여야 한다(로컬 보존 ✗ / 클라우드 삭제됨 ✓).
    ///   그리고 이 상태에서는 데이터 접근을 다시 열지 않는다 — 남은 로컬 로그가 다음 동기화에서
    ///   방금 지운 클라우드 데이터를 되살리기 때문이다.
    @State private var deletionLocalCleanupFailed: Bool = false

    var body: some View {
        // v1.1.5 (2026-07): 내부 NavigationStack 제거 — SettingsView가 NavigationLink로 push하므로
        //   중첩 스택(부모+자식)이 됐고, 이는 iOS "네비게이션 스택 중첩 금지" 경고 대상이었다.
        //   모디파이어(타이틀/툴바/얼럿)는 부모 스택에 부착된다.
            ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xl) {
                    // 경고 헤더
                    warningHeader

                    // 어떤 데이터가 삭제되는지 안내
                    dataListCard

                    // 활성 구독 경고 — v1.1.4: 실제 구독자에게만(프로모 부풀린 isPro로 거짓 '구독 해지' 경고 방지)
                    // v2.0.1 (감사 P2): **자동갱신 플랜에만**. 이 경고는 "삭제해도 구독은 자동 취소되지
                    //   않습니다"인데, 1일권은 애초에 갱신되지 않으므로 틀린 안내였고 함께 뜨는
                    //   '구독 관리' 버튼도 빈 시트로 이어졌다. 반대로 유예 중인 연·월 구독자에게는
                    //   이 경고가 사라져 있었다 — 정작 취소를 안내해야 하는 사람이다.
                    if subscriptionManager.hasManageableSubscription {
                        activeSubscriptionWarning
                    }

                    // v1.2 (2026-06 실사용 점검): 활성 no-fly/잔류질소 안전 경고 (해당 시)
                    // — deleteAccount()가 워치의 tissuesPN2JSON·noFlyUntilTimestamp·NoFlyEngine_* 키를
                    //   wipe하므로(GDPR 정당), 활성 상태에서 삭제하면 당일 다음 다이빙이 '첫 다이빙'으로
                    //   계산돼 NDL이 낙관적으로 표시된다. 삭제 차단이 아닌 고지 — GDPR 충돌 없음.
                    if let noFlyUntil = activeNoFlyUntil {
                        noFlyWarning(until: noFlyUntil)
                    }

                    // 삭제 버튼
                    deleteButton

                    // 취소 버튼 — v1.1.5: 삭제 진행 중에는 비활성(툴바 Cancel 제거 후 유일한 인앱 취소 경로).
                    Button {
                        dismiss()
                    } label: {
                        Text("common.cancel".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    .pressAnimation()
                    .disabled(isDeleting)
                    .padding(.top, DiveSpacing.sm)
                }
                .padding(.horizontal, DiveSpacing.xl)
                .padding(.top, DiveSpacing.lg)
                // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 출시 경로는 프로필 설정(마이) 안의 푸시뿐이라 탭 바 아래다 —
                //   기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance). 페이월 전면 모드의 시트는 DEBUG 캡처 훅(-promoPaywall)만 그린다.
                .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxxl, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle("delete_account.nav_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            // v1.1.5 (2026-07): 내부 NavigationStack 제거로 이 화면은 push된다 → 시스템 뒤로가기 셰브런이
            //   자동으로 붙는데, leading에 커스텀 'Cancel'을 두면 SwiftUI가 이를 '대체'하지 않고 나란히
            //   표시해 동일 기능 컨트롤이 중복됐다(하단 인콘텐츠 취소까지 3중). → leading Cancel 제거.
            //   삭제 진행 중 이탈 차단은 시트 전용이라 push에서 no-op이던 interactiveDismissDisabled 대신
            //   navigationBarBackButtonHidden(isDeleting)으로 — 되돌릴 수 없는 삭제 중 뒤로가기(및 스와이프)를 막는다.
            .navigationBarBackButtonHidden(isDeleting)
            .alert("delete_account.final_confirm_title".localized, isPresented: $showFinalConfirmation) {
                Button("delete_account.final_confirm_button".localized, role: .destructive) {
                    Task { await performDeletion() }
                }
                Button("common.cancel".localized, role: .cancel) {}
            } message: {
                Text("delete_account.final_confirm_message".localized)
            }
            .overlay {
                if isDeleting {
                    deletingOverlay
                }
            }
            .alert("delete_account.failed_title".localized, isPresented: $deletionFailed) {
                // v4.0.8 (audit fix M5): Retry 버튼 추가 — alert 닫고 바로 재시도 가능.
                Button("delete_account.failed_retry".localized) {
                    Task { await performDeletion() }
                }
                Button("common.cancel".localized, role: .cancel) {}
            } message: {
                Text("delete_account.failed_message".localized)
            }
            // v2.0.1 (감사 P2): 클라우드는 지워졌고 기기 파일 정리만 실패한 경우 — 위와 문구가 정반대다.
            //   재시도는 같은 경로를 다시 돌린다(이미 빈 CloudKit 삭제는 멱등, 파일 삭제도 존재할 때만 지운다).
            .alert("delete_account.failed_local_title".localized, isPresented: $deletionLocalCleanupFailed) {
                Button("delete_account.failed_retry".localized) {
                    Task { await performDeletion() }
                }
                Button("common.cancel".localized, role: .cancel) {}
            } message: {
                Text("delete_account.failed_local_message".localized)
            }
            // v1.1.5 (2026-07): interactiveDismissDisabled는 시트 전용이라 push된 이 화면에선 no-op(죽은 코드)이었다.
            //   삭제 중 이탈 차단은 위 navigationBarBackButtonHidden(isDeleting)이 담당 → 제거.
    }

    // MARK: - Sections

    private var warningHeader: some View {
        VStack(spacing: DiveSpacing.md) {
            ZStack {
                // P2 (v1.2 UX): 그라데이션+글로우 → 플랫 solid statRose (위험 색은 SEMANTIC, 유지)
                Circle()
                    .fill(DiveColors.statRose)
                    .frame(width: 72, height: 72)

                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(.title, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text("delete_account.title".localized)
                .font(DiveTypography.Phone.screenTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Text("delete_account.subtitle".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DiveSpacing.md)
        }
        .padding(.vertical, DiveSpacing.lg)
    }

    private var dataListCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("delete_account.data_list_title".localized)

            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                // v1.2 UX: 6색 무지개 → 단색(iphoneLabelSecondary). 모든 항목이 동일하게 '삭제됨'이라
                //   색으로 구분할 의미가 없음. statRose는 이 화면의 위험 시맨틱 색으로만 예약.
                dataRow(icon: "book.fill", color: DiveColors.iphoneLabelSecondary, text: String(format: "delete_account.item_logs".localized, viewModel.logs.count))
                dataRow(icon: "photo.fill", color: DiveColors.iphoneLabelSecondary, text: String(format: "delete_account.item_photos".localized, viewModel.photoProjects.count))
                dataRow(icon: "video.fill", color: DiveColors.iphoneLabelSecondary, text: String(format: "delete_account.item_videos".localized, viewModel.videoProjects.count))
                dataRow(icon: "icloud.fill", color: DiveColors.iphoneLabelSecondary, text: "delete_account.item_cloudkit".localized)
                dataRow(icon: "person.fill", color: DiveColors.iphoneLabelSecondary, text: "delete_account.item_account".localized)
                dataRow(icon: "gearshape.fill", color: DiveColors.iphoneLabelSecondary, text: "delete_account.item_settings".localized)
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.statRose.opacity(0.3), lineWidth: 1)
            )
        }
    }

    private func dataRow(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(color.opacity(0.15))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(color)
            }
            Text(text)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
        }
    }

    private var activeSubscriptionWarning: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "info.circle.fill")
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.statAmber)
                Text("delete_account.subscription_warning_title".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }
            Text("delete_account.subscription_warning_message".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .lineSpacing(2)

            Button {
                Task { await subscriptionManager.openManageSubscriptions() }
            } label: {
                Text("delete_account.manage_subscription_button".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.depthAdaptive)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .pressAnimation()
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.statAmber.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DiveColors.statAmber.opacity(0.4), lineWidth: 1)
        )
    }

    // MARK: - No-Fly / 잔류질소 안전 경고 — v1.2 (2026-06 실사용 점검)

    /// 활성 no-fly(잔류질소) 감지 — 로그별 noFlyUntil 최댓값과 No-Fly Live Activity 종료 시각
    /// (NoFlyLiveActivity_EndDate, timeIntervalSince1970 Double로 영속 — NoFlyLiveActivityManager 참조)
    /// 중 더 미래 값. 둘 다 과거면 nil → 경고 미표시.
    private var activeNoFlyUntil: Date? {
        var candidates = viewModel.logs.compactMap { $0.noFlyUntil }
        let liveEnd = UserDefaults.standard.double(forKey: "NoFlyLiveActivity_EndDate")
        if liveEnd > 0 {
            candidates.append(Date(timeIntervalSince1970: liveEnd))
        }
        let now = Date()
        return candidates.filter { $0 > now }.max()
    }

    private func noFlyWarning(until noFlyUntil: Date) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "airplane.circle.fill")
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.statRose)
                Text("delete_account.nofly_warning_title".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }
            Text(String(format: "delete_account.nofly_warning_message".localized,
                        noFlyUntil.formatted(date: .abbreviated, time: .shortened)))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .lineSpacing(2)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.statRose.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DiveColors.statRose.opacity(0.4), lineWidth: 1)
        )
    }

    private var deleteButton: some View {
        Button {
            showFinalConfirmation = true
        } label: {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "trash.fill")
                    .font(DiveTypography.Phone.cardTitle)
                Text("delete_account.delete_button".localized)
                    .font(DiveTypography.Phone.cardTitle)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            // P2 (v1.2 UX): 그라데이션+글로우 → 플랫 solid statRose (위험 색은 SEMANTIC, 유지)
            .background(DiveColors.statRose)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        }
        .pressAnimation()
        .disabled(isDeleting)
        .padding(.top, DiveSpacing.md)
    }

    private var deletingOverlay: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: DiveSpacing.lg) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                    .tint(.white)
                Text("delete_account.deleting".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(.white)
            }
            .padding(DiveSpacing.xxl)
            .background(DiveColors.iphoneElevated)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        // v1.2 UX: 대문자+tracking(2.0) 제거 — 안전 배지(NDL/DECO)가 아닌 일반 콘텐츠 헤더는
        //   sentence-case 하우스 스타일. tertiary.opacity(0.7)는 AA 미달 → secondary 전체 불투명.
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .padding(.leading, DiveSpacing.xs)
    }

    // MARK: - Logic

    private func performDeletion() async {
        isDeleting = true

        // v4.0.8 (audit fix): in-memory 데이터를 *먼저* 비우면 CloudKit 삭제 실패 시 복구가 어려움.
        //   AuthManager.deleteAccount() 가 CloudKit 성공을 보장한 후에만 로컬 데이터를 지우도록
        //   순서 변경. 실패 시 사용자에게 알려 재시도 가능.
        // v1.1.5 P0 후속(리뷰 C4): 삭제 '시작 전'에도 선행 무효화 — deleteAllUserRecords가 서버를 지우는
        //   await 동안 MainActor에 재개되는 디바운스 업로드/saveReports Task가 곧 지워질 레코드를 서버에
        //   되살리는 wire 레이스 창을 좁힌다. 삭제가 실패해도 부작용은 '진행 중이던 동기화 1사이클 중단 +
        //   다음 포그라운드 전체 재베이스라인'뿐(로컬 데이터 불변) — 보수 방향.
        viewModel.invalidateInFlightCloudWorkAfterAccountDeletion()
        let outcome = await authManager.deleteAccount()

        // v2.0.1 (감사 P2): 두 실패를 구분한다. 삭제 순서가 ① CloudKit → ② 로컬 파일이라
        //   ②에서 실패하면 **클라우드는 이미 영구 삭제된 뒤**다. 종전에는 둘 다 `false`로 합쳐져
        //   "iCloud 삭제 실패 · 로컬 보존"이라는 정반대 안내가 나갔고, 그 경로가 데이터 접근을
        //   다시 열어 남은 로컬 로그가 지운 클라우드 데이터를 되살렸다.
        switch outcome {
        case .success:
            // CloudKit + 정상/손상격리 파일 + 로컬 wipe 완료 — owner context와 메모리를 함께 해제.
            await MainActor.run {
                viewModel.completeAccountDeletion()
            }
            // 약간의 지연 후 dismiss → 사용자가 진행 상태 확인 가능
            try? await Task.sleep(nanoseconds: 800_000_000)

            await MainActor.run {
                isDeleting = false
                dismiss()
                // authState 가 .signedOut 으로 바뀌었으므로 ContentView 가 자동으로 SignInView 표시
            }

        case .cloudDeleteFailed:
            // 아무것도 지워지지 않았다 — 인증/로컬 저장소는 보존되며 같은 owner로 재시도 가능.
            //   여기서는 데이터 접근을 다시 여는 것이 맞다(사용자 데이터가 그대로 있으므로).
            await MainActor.run {
                viewModel.resumeDataAccessAfterFailedAccountDeletion()
                isDeleting = false
                deletionFailed = true
            }

        case .localCleanupFailed:
            // 클라우드는 삭제됐고 기기 파일 정리만 실패했다.
            //   **데이터 접근을 열지 않는다** — resumeDataAccess…()가 dataAccessState를 .ready로 되돌리면
            //   남은 로컬 로그가 다음 동기화에서 방금 지운 클라우드 데이터를 통째로 되살린다
            //   (사용자가 삭제를 요청한 뒤 앱이 스스로 재업로드 — GDPR/5.1.1(v)).
            await MainActor.run {
                isDeleting = false
                deletionLocalCleanupFailed = true
            }
        }
    }
}

#Preview {
    AccountDeletionView(viewModel: iPhoneDiveViewModel())
        .environmentObject(AuthManager())
        .environmentObject(SubscriptionManager.shared)
}
#endif
