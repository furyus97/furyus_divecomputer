import SwiftUI
import Foundation
import Combine   // v1.1.5 (2026-07): NotificationCenter.publisher + .onReceive (watchRequestedAuthRefresh)
import StoreKit   // v1.2 (2026-06 판정): activeSubscription.expirationDate(Transaction) 접근 — watch-sub-cache-expiry

// iPhone용 — watchOS에서는 전체 파일 무시
#if !os(watchOS)

@main
struct DiveComputerApp: App {
    @StateObject private var authManager = AuthManager()
    // AuthManager를 먼저 생성해 기존 Keychain 세션의 비파괴 owner 마이그레이션을 끝낸 뒤
    // ViewModel이 어떤 UserDefaults/파일도 읽을 수 있게 한다.
    @StateObject private var viewModel = iPhoneDiveViewModel()
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @Environment(\.scenePhase) private var scenePhase

    // v1.2 (2026-06 실사용 점검): 프로세스 시작 즉시 WCSession 활성화(delegate 설정).
    //   워치 게이트 '재시도'의 sendMessage가 종료된 iPhone 앱을 백그라운드로 깨울 때
    //   수신하려면 launch 시점에 세션이 준비돼 있어야 함 — 이전엔 첫 onAppear에서야 생성됐다.
    init() {
        _ = WatchConnectivityManager.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView(viewModel: viewModel)
                .environmentObject(authManager)
                .environmentObject(subscriptionManager)
                // v2.2 lane E: 홈/잠금화면 위젯의 App Group 스냅샷(최소 대기·수면 휴식)을 로그·단위와 맞춘다.
                .modifier(SurfaceWidgetSyncModifier(viewModel: viewModel))
                // v2.2 (io, 오너 결정 §9): 파일 앱·공유 시트·AirDrop으로 연 .uddf를 받는다(차가운 시작 포함 — 이 뷰는 항상 있다).
                //   받기만 한다: 가져오기는 메인 화면의 UDDFDocumentOpenModifier가 저장소가 준비된 뒤에 한다.
                .onOpenURL { url in _ = UDDFOpenInbox.shared.receive(url) }
                .onAppear {
                    // 앱 재시작 시 기존 비행금지 Live Activity 복원
                    NoFlyLiveActivityManager.shared.checkExistingActivities()
                    // 2.2 wave1 (오너 결정 §10): 다이버 카드 사진 정비 — 초판의 백업 제외 표시 정리 + 1800 px 저장본 재압축(멱등, 메인 밖).
                    DiverCardPhotoStore.scheduleMaintenance()
                    // Watch에 현재 인증/구독 상태 전송
                    sendAuthStateToWatch()
                }
                // v1.1.5 (2026-07): 워치 '재시도' 요청 → 재검증 후 강제 푸시(View에 부착 — Scene엔 onReceive 불가).
                //   자동갱신으로 만료시각만 바뀌고 status/isPro 불변이면 onChange가 안 뜨므로 stale 만료시각이
                //   재전송되던 문제 수정. sendAuthStateToWatch의 기존 가드(로딩 중 음성 억제·과거만료 nil) 그대로 경유.
                .onReceive(NotificationCenter.default.publisher(for: .watchRequestedAuthRefresh)) { _ in
                    Task { @MainActor in
                        await subscriptionManager.checkEntitlementStatus()
                        sendAuthStateToWatch()
                    }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // v4.0.7 (May 8): 구매 진행 중에는 credential 재확인 skip
                // Apple Pay 시트가 닫힐 때 .inactive→.active 전환됨 → credential 재확인 시
                // 시뮬레이터에서 비정상 응답으로 사용자 sign-out 회귀
                if !subscriptionManager.isLoading {
                    authManager.checkCredentialState()
                }
                // v1.1.5 (2026-07, 외부 리뷰): SiwA pending 토큰 폐기 재시도를 포그라운드 활성에서도 수행
                //   (함수 내부 1시간 스로틀) — 재실행 없이 앱을 계속 쓰는 사용자의 24h 삭제 약속 이행 기회 확보.
                AuthManager.retryPendingRevocationIfNeeded()
                // 비행금지 Live Activity 상태 동기화
                NoFlyLiveActivityManager.shared.refreshOnForeground()
                // 구독 상태 재확인 → 재확인이 끝난 뒤 Watch에 상태 동기화
                // v1.1.7 (2차 감사): 기존엔 재확인이 진행 중인 상태에서 곧바로 push해 '재확인 이전' 만료일이
                //   전달됐다. 자동 갱신/1일권 재구매는 status·isPro는 그대로고 만료일만 바뀌므로, 워치 캐시가
                //   옛 만료일에 머물러 유효한 구독인데도 새 다이빙이 차단될 수 있었다(watch-sub-cache-expiry).
                Task { @MainActor in
                    await subscriptionManager.checkEntitlementStatus()
                    sendAuthStateToWatch()
                }
                // v4.0.6: foreground 진입 시 CloudKit sync 재시도
                // (재설치 후 첫 sync가 iCloud 미준비로 실패한 경우 자연 복구)
                // v1.2 (2026-06 실사용 잔여): 만료 read-only 티어(.expired)도 본인 데이터 열람용 sync 유지
                // v2.2 (2026-09-27, §13): 구매 이력이 없는 기본 보관함 사용자도 — 종전 조건
                //   (hasAccess || .expired)은 .notSubscribed를 빠뜨려, 프로모가 끝난 뒤 그 사용자의 기록은
                //   포그라운드마다 동기화되지 않았다. 동기화는 기본 등급 기능이다(EntitlementFeature.cloudSync).
                if authManager.authState == .signedIn
                    && viewModel.isDataAccessAuthorized(for: authManager.userIdentifier)
                    && subscriptionManager.allows(.cloudSync) {
                    Task { await viewModel.prepareCloudSync() }
                }
            }
        }
        // 인증 상태 변경 시 Watch에 전송 + signedIn 전이 시 강제 sync
        .onChange(of: authManager.authState) { _, newState in
            sendAuthStateToWatch()
            // v4.0.6: 로그인 직후 강제 CloudKit 동기화 (재설치 후 데이터 복원 보장)
            if newState == .signedIn,
               let userID = authManager.userIdentifier,
               viewModel.activateDataAccess(for: userID) {
                Task {
                    // 작은 지연으로 subscriptionManager가 먼저 로딩되게 함
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    await viewModel.prepareCloudSync(force: true)
                }
            } else if newState == .signedOut {
                viewModel.deactivateDataAccess()
            }
        }
        .onChange(of: authManager.userIdentifier) { _, userID in
            guard authManager.authState == .signedIn, let userID else { return }
            _ = viewModel.activateDataAccess(for: userID)
        }
        // v4.0.7 (May 8): 구독 활성화 직후 상태 동기화 보장
        // 사용자 보고 "구독 후 메인화면으로 안 넘어감" — 구매 성공 후 status가 .inTrial로 바뀌었지만
        // RootView가 이를 즉시 반영 못하는 케이스 방지 (Apple Watch + 강제 재확인)
        .onChange(of: subscriptionManager.status) { oldStatus, newStatus in
            sendAuthStateToWatch()
            // notSubscribed/expired/loading → inTrial/active 전이 = 새 구독 시작
            if !oldStatus.hasAccess && newStatus.hasAccess {
                Task {
                    guard viewModel.isDataAccessAuthorized(for: authManager.userIdentifier) else { return }
                    dlog("✅ 구독 활성화 — 메인 앱으로 전이")
                    // 작은 지연으로 RootView animation 완료 대기 후 sync
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    await viewModel.prepareCloudSync(force: true)
                }
            }
        }
        // 구독 상태 변경 시 Watch에 전송
        .onChange(of: subscriptionManager.isPro) { _, _ in
            sendAuthStateToWatch()
        }
    }

    /// Watch에 현재 인증 + 구독 상태 전송
    /// v2.2 (2026-09-27, §14): 보낼 값(로딩 중 음성 억제 · legacy 미래 만료 · 새 권한 사전)은
    ///   `SubscriptionManager.watchAuthPush()` 한 곳에서 만든다 — 워치의 재확인 요청으로 폰이 백그라운드에서
    ///   깨어나는 경로(뷰 없음, WatchConnectivityManager)도 같은 값을 보내야 하기 때문이다.
    ///   워치 updateAuthState는 '키가 온 경우에만' 갱신하므로 미전송(nil) 시 기존 캐시가 그대로 남는다(standalone-safe).
    private func sendAuthStateToWatch() {
        let isSignedIn = authManager.authState == .signedIn
        guard let push = subscriptionManager.watchAuthPush() else {
            dlog("⏳ Pro 권한 로딩 중 — 워치로 isPro=false 강등 푸시 보류(기존 캐시 유지)")
            return
        }
        WatchConnectivityManager.shared.sendAuthState(isSignedIn: isSignedIn, isPro: push.isPro,
                                                      proExpiry: push.proExpiry, entitlement: push.entitlement)
    }
}

// MARK: - 인증 + 구독 게이팅 루트 뷰 (v3.8)
//
// 진입 플로우:
//   1. .loading       → 스플래시
//   2. .signedOut     → SignInView (Apple Sign-In)
//   3. .signedIn
//       a. 권한 확인 중(.unresolved) → 스플래시 유지
//       b. 기본 보관함(.archiveBasic — .notSubscribed·.expired)
//                                → ContentView 열람 허용 + 보관함 배너 + 실행 안내(ArchiveLaunchPrompt — 2.2 통합 w2:
//                                  구독 이력이 있으면 닫을 수 있는 페이월 시트 실행당 1회, 구매 이력이 없으면 자동 페이월
//                                  없음 — 프로모를 쓰던 기기에만 프로모 종료 뒤 정보 알림 한 번)
//       c. Pro(.inTrial/.active·프로모) → ContentView (메인 앱)
//       (v2.1 2026-09-22: b와 c는 한 분기의 같은 ContentView — 전환에도 탭·내비게이션·시트가 유지된다)
//       v2.2 (2026-09-27, 오너 결정 §13): 종전 b였던 '.notSubscribed → 강제 페이월(dismiss 불가)'을 없앴다.
//         프로모(2027-01-01 12:00 UTC)가 끝나면 구매하지 않은 모든 사용자가 그 페이월에 갇혀, 프로모 기간에 쌓은
//         자기 로그북·상세·내보내기에 닿지 못했다 — "과거 기록 접근을 위해 구독해야 하는 구조 금지".
//         이제 로그인한 모든 사용자는 기본 보관함 권한을 갖고, 유료 기능만 각 터치포인트에서 잠긴다(EntitlementGate).

struct RootView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 닫을 수 있는 페이월 시트 상태.
    ///   .expired(구독 이력 있음)는 전면 강제 대신 시트로 강등, 앱 실행당 1회 자동 표시.
    @State private var showExpiredPaywall = false
    @State private var didAutoShowExpiredPaywall = false
    /// 2.2 통합 w2: 구매 이력 없이 프로모를 쓰던 사용자에게 프로모 종료 뒤 한 번만 띄우는 정보 알림(ArchiveLaunchPrompt).
    @State private var showPromoEndedNotice = false
    // v1.2 (2026-06 P0): 안전고지를 인증/페이월보다 먼저(첫 게이트) 노출하도록 RootView로 승격.
    // v2.0 (2026-09, 출시 전 감사): 저장은 정수 하나가 아니라 (사용자, 버전, 시각) 기록이다 —
    //   SafetyAcknowledgementStore 참조. 기기가 주인을 바꾸면(계정 삭제·다른 Apple ID) 동의는 사라진다.
    //   @AppStorage를 쓰지 않는 이유: 판정이 '저장 버전'만이 아니라 '현재 로그인한 사용자'에도 달려 있어
    //   단일 키 바인딩으로 표현되지 않는다. 대신 게이트 평가 결과를 @State로 들고, 값이 바뀔 수 있는
    //   세 시점(onAppear / authState 변화 / userIdentifier 변화)에 다시 평가한다.
    @State private var showDisclaimer = false
    /// 현재 사용자 기준으로 동의가 끝났는지 — 워치 설정 안내 시트의 선행 조건에도 쓰인다.
    @State private var safetyAcknowledged = false
    // v1.1.5 (2026-07, 사용자 요청 #5): 최초 실행 워치 설정 안내 — 설치 후 워치 권한/앱 설치 없이 바로
    //   다이빙해 '작동 안 함'으로 오인하는 것 방지. 메인 진입 + 안전고지 동의 후 1회 시트로 노출.
    @AppStorage("hasSeenWatchSetupGuide") private var hasSeenWatchSetupGuide = false
    @State private var showWatchSetupFirstRun = false

    var body: some View {
        Group {
            #if DEBUG
            // 📸 스크린샷 훅(임시): `-promoPaywall` → 인증/구독 상태와 무관하게 구독 선택 화면 강제 표시.
            //    DEBUG 전용 + 동작 중립 → Release 빌드 무영향.
            if ProcessInfo.processInfo.arguments.contains("-promoPaywall") {
                PaywallView(subscriptionManager: subscriptionManager)
            } else {
                gateContent
            }
            #else
            gateContent
            #endif
        }
        .animation(.easeInOut(duration: 0.3), value: authManager.authState)
        .animation(.easeInOut(duration: 0.3), value: subscriptionManager.status)
        // v1.2 (2026-06 P0): 안전고지를 사인인/페이월보다 앞선 첫 게이트로 — 미동의 사용자는
        //   인증·구독 상태와 무관하게 전체 플로우 진입 전 동의해야 한다.
        .onAppear {
            // 구 형식(정수 키 / 레거시 Bool) → 새 기록 1회 승격. 기존 동의자는 다시 묻지 않는다.
            SafetyAcknowledgementStore.migrateLegacyIfNeeded()
            reconcileDataAccess()
            evaluateSafetyGate()
        }
        .onChange(of: authManager.authState) { _, _ in
            reconcileDataAccess()
            evaluateSafetyGate()
        }
        .onChange(of: authManager.userIdentifier) { _, _ in
            reconcileDataAccess()
            evaluateSafetyGate()
        }
        .fullScreenCover(isPresented: $showDisclaimer) {
            SafetyDisclaimerView {
                // 현재 고지 버전 + 현재 사용자로 기록. 로그인 전이면 사용자는 nil이고,
                //   첫 로그인에서 reconcileDataAccess가 그 사용자에게 귀속한다.
                SafetyAcknowledgementStore.record(userID: authManager.userIdentifier,
                                                  version: AppConfig.currentSafetyDisclaimerVersion)
                safetyAcknowledged = true
                showDisclaimer = false
            }
        }
    }

    @ViewBuilder
    private var gateContent: some View {
        #if DEBUG
        // 📸 프로모 스크린샷 캡처 전용: `-promoDestination <name>` 인자면 인증·구독 게이트를 우회해 기능 화면을
        //   바로 렌더한다(승인 조건 5 — 이름 기반 계약, 미지값·레거시 인자는 즉시 크래시).
        //   Release는 이 분기를 아예 컴파일하지 않는다(도달불가 경고 제거 + 우회로 부재 보장).
        if ContentView.promoDestination != nil {
            ContentView(viewModel: viewModel)
        } else {
            authGatedContent
        }
        #else
        authGatedContent
        #endif
    }

    @ViewBuilder
    private var authGatedContent: some View {
        switch authManager.authState {
        case .loading:
            splashView

        case .signedOut:
            SignInView()

        case .signedIn:
            if viewModel.dataAccessState == .blockedByDifferentOwner
                || viewModel.dataAccessState == .blockedUnresolvedLegacy {
                AccountDataBlockedView(
                    state: viewModel.dataAccessState,
                    signOut: { authManager.signOut() },
                    claimStore: {
                        // 사용자가 명시적으로 '내 자료'라고 선언 → 소유자 표시 후 정상 진입.
                        guard let uid = authManager.userIdentifier, !uid.isEmpty else { return }
                        if AccountDataOwnership.claimUnownedLegacyStore(userID: uid) {
                            viewModel.activateDataAccess(for: uid)
                        }
                    }
                )
            } else if viewModel.dataAccessState != .ready && viewModel.dataAccessState != .deleting {
                // v1.1.7 (2차 감사): .deleting은 스플래시로 교체하지 않는다 — 교체하면 AccountDeletionView가
                //   속한 뷰 트리가 통째로 사라져 삭제 진행/실패 결과(CloudKit 실패 시 로컬 보존 안내)를
                //   사용자가 볼 수 없다. 삭제 화면이 자신의 진행·결과 UI를 계속 소유하게 둔다.
                splashView
            // v3.8: Pro 구독 gate → v2.2 (§13): 권한 게이트 — 확인 중만 기다리고, 그 뒤엔 누구나 들어간다.
            } else if subscriptionManager.entitlementAccess == .unresolved {
                // 구독 상태 확인 중 — 스플래시 유지
                splashView
            } else {
                // v2.2 (2026-09-27, 오너 결정 §13): Pro와 기본 보관함(구매 이력 없음 포함)이 같은 메인 앱에 들어간다.
                //   종전 else 분기(.notSubscribed → dismiss 불가 강제 페이월)는 프로모가 끝나면 구매하지 않은 사용자를
                //   자기 로그북 밖에 가뒀다. 계정 삭제는 설정 탭(AccountDeletionView)에서 모든 사용자에게 닿는다.
                // 체험 중 또는 정식 구독 중 — 메인 앱 진입.
                // v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 구독 이력이 있는 .expired도
                //   메인 UI 진입 허용(로그북·사진·리포트 열람 자유). 페이월은 닫을 수 있는 시트로
                //   강등해 실행당 1회 자동 표시, 상단 만료 배너 탭으로 재표시.
                //   새 AI 리포트 생성 등 Pro 액션은 각 터치포인트에서 페이월로 라우팅
                //   (iPhoneDiveViewModel.generateReport/generateMissingReports 가드 참조).
                // v2.1 (2026-09-22, 전체 점검): 구독 중과 만료가 **한 분기의 같은 ContentView**다. 종전엔 if/else의
                //   서로 다른 두 분기라 구조적 정체성이 달랐고, 만료↔구독 전환마다 메인 UI가 통째로 새로 만들어져
                //   @State(선택 탭)·모든 NavigationStack 경로·열린 시트가 사라졌다 — 로그 상세의 페이월 시트에서
                //   구매하면 Today로 떨어져 방금 산 동작을 다시 찾아야 했고, 1일권이 쓰는 도중 만료되면 편집 중인
                //   시트가 경고 없이 버려진 뒤 페이월이 떴다. 이제 차이는 배너와 시트뿐이고 둘 다 상태로만 갈린다.
                //   구매 성공 시 페이월 시트는 스스로 닫히고(PaywallView.closeSheetIfAccessGranted), 아래 onChange가
                //   한 번 더 보장한다. 세션 도중 만료로 바뀌면 배너만 나타난다 — 편집 중인 시트 위로 페이월을 자동으로
                //   띄우지 않는다(자동 표시는 만료 상태로 처음 나타날 때 한 번).
                ContentView(viewModel: viewModel)
                    .task {
                        // 로그인 후 로컬/CloudKit 로그 안전 병합 — 만료 후에도 본인 데이터 열람을 위해 유지
                        if viewModel.isDataAccessAuthorized(for: authManager.userIdentifier) {
                            await viewModel.prepareCloudSync()
                        }
                    }
                    // v4.0.6: 디바이스 마이그레이션 진행 오버레이 (다른 폰에서 로그인 시 데이터 복원 진행 중)
                    .overlay {
                        if viewModel.isRestoringFromiCloud {
                            restoreOverlay
                        }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if subscriptionManager.entitlementAccess == .archiveBasic {
                            archiveBanner
                        }
                    }
                    // v1.1.5 (#5): 최초 실행 워치 설정 안내 — 안전고지 동의 후 메인 진입 시 1회.
                    .sheet(isPresented: $showWatchSetupFirstRun) { watchSetupFirstRunSheet }
                    .sheet(isPresented: $showExpiredPaywall) {
                        PaywallView(subscriptionManager: subscriptionManager,
                                    onClose: { showExpiredPaywall = false })
                    }
                    // 2.2 통합 w2 (오케스트레이터 결정, §13의 연장): 실행 때 자동으로 띄우는 것은 ArchiveLaunchPrompt가 정한다.
                    //   구매 이력 없는 보관함 사용자에게는 자동 페이월이 없다 — 페이월은 유료 기능을 누르거나 배너의 'Pro 받기'를
                    //   눌렀을 때만 뜬다. 프로모 중에 이 기기에서 앱을 쓴 사람에게만, 프로모가 끝난 뒤 한 번 정보 알림을 띄운다.
                    //   구독 이력이 있는 만료 사용자는 종전대로 실행당 1회 닫을 수 있는 페이월이다.
                    .alert("entitlement.promo_ended.title".localized, isPresented: $showPromoEndedNotice) {
                        Button("entitlement.archive_banner_cta".localized) {
                            // 알림이 닫힌 뒤에 시트를 올린다(같은 틱에 올리면 표시가 겹쳐 무시될 수 있다).
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showExpiredPaywall = true }
                        }
                        Button("common.ok".localized, role: .cancel) {}
                    } message: {
                        Text("entitlement.promo_ended.message".localized)
                    }
                    .onAppear {
                        maybeShowWatchSetupGuide()
                        ArchiveLaunchPrompt.notePromo(active: PromoConfig.isFreeActive)
                        if subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall {
                            presentArchiveLaunchPrompt()
                        }
                    }
                    .onChange(of: showDisclaimer) { _, isShowing in
                        // 안전고지 시트가 닫힌 직후(첫 게이트 통과)에 안내 노출 — 두 시트 겹침 방지.
                        if !isShowing { maybeShowWatchSetupGuide() }
                        // 2.2 통합 w2: 안전 고지가 떠 있어 미뤘던 실행 안내를 닫힌 뒤에 한 번.
                        if !isShowing, subscriptionManager.entitlementAccess == .archiveBasic, !didAutoShowExpiredPaywall {
                            presentArchiveLaunchPrompt()
                        }
                    }
                    .onChange(of: subscriptionManager.status) { _, newStatus in
                        if newStatus.hasAccess { showExpiredPaywall = false }
                    }
            }
        }
    }

    private func reconcileDataAccess() {
        if authManager.authState == .signedIn, let userID = authManager.userIdentifier {
            // v2.0: 신원 변화 지점. 주인 없는 동의는 이 사용자에게 귀속하고,
            //   **다른 사용자의 동의였으면 지운다** — 그 순간부터 미동의라 아래 평가가 다시 고지를 띄운다.
            SafetyAcknowledgementStore.reconcile(withUserID: userID)
            _ = viewModel.activateDataAccess(for: userID)
        } else if authManager.authState == .signedOut {
            viewModel.deactivateDataAccess()
        }
    }

    /// 안전 고지 게이트 재평가 — 동의는 (사용자, 고지 버전) 두 축에 걸려 있어 한 번 계산하고 끝낼 수 없다.
    private func evaluateSafetyGate() {
        safetyAcknowledged = SafetyAcknowledgementStore.isAccepted(
            userID: authManager.userIdentifier,
            currentVersion: AppConfig.currentSafetyDisclaimerVersion)
        if !safetyAcknowledged { showDisclaimer = true }
    }

    // MARK: - First-run Watch Setup Guide (#5)

    /// 최초 실행 1회 노출 조건: 메인 접근 권한 + 안전고지 동의 완료 + 미열람 + 안전고지 시트 미표시.
    ///   여러 트리거(onAppear/안전고지 dismiss)에서 호출해도 조건·플래그로 중복 표시를 막는다.
    private func maybeShowWatchSetupGuide() {
        guard !hasSeenWatchSetupGuide,
              !showWatchSetupFirstRun,
              !showDisclaimer,
              authManager.authState == .signedIn,
              subscriptionManager.status.hasAccess,
              safetyAcknowledged
        else { return }
        showWatchSetupFirstRun = true
    }

    /// 2.2 통합 w2: 기본 보관함 사용자의 실행 안내 — 실행당 한 번. 안전 고지가 떠 있으면 미룬다(닫힌 뒤 onChange가 다시 부른다):
    ///   그 위에 올린 알림·시트는 표시되지 않은 채 '보였다'로 기록될 수 있다.
    private func presentArchiveLaunchPrompt() {
        guard !showDisclaimer else { return }
        didAutoShowExpiredPaywall = true
        switch ArchiveLaunchPrompt.decide(access: subscriptionManager.entitlementAccess,
                                          hadSubscription: subscriptionManager.archiveUserHadSubscription,
                                          promoActive: PromoConfig.isFreeActive,
                                          noticeState: ArchiveLaunchPrompt.load()) {
        case .paywall:
            showExpiredPaywall = true
        case .promoEndedNotice:
            ArchiveLaunchPrompt.save(.shown)
            showPromoEndedNotice = true
        case .none:
            break
        }
    }

    /// 최초 실행 워치 설정 안내 시트 — 기존 WatchSetupGuideView 재사용 + '완료' 버튼.
    private var watchSetupFirstRunSheet: some View {
        NavigationStack {
            WatchSetupGuideView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("common.done".localized) {
                            hasSeenWatchSetupGuide = true
                            showWatchSetupFirstRun = false
                        }
                    }
                }
        }
        // 스와이프로 닫아도 재노출되지 않도록 열람 처리.
        .onDisappear { hasSeenWatchSetupGuide = true }
    }

    /// v4.0.6: 디바이스 마이그레이션 복원 오버레이
    /// 다른 폰에서 같은 Apple ID로 로그인 시 iCloud 데이터 복원 중임을 시각화.
    /// isRestoringFromiCloud=true 동안만 표시.
    private var restoreOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            VStack(spacing: DiveSpacing.lg) {
                // v1.1.4 (2026-07 리뷰): 그라데이션+글로우 → 브랜드 틴트 배지(그라데이션/그림자 제거).
                ZStack {
                    Circle()
                        .fill(DiveColors.statCyan.opacity(0.15))
                        .frame(width: 72, height: 72)   // 브랜드/상태 배지: 통일 지름 72
                    Image(systemName: "icloud.and.arrow.down.fill")
                        .font(.title2)
                        .foregroundColor(DiveColors.statCyan)
                }

                VStack(spacing: DiveSpacing.xs) {
                    Text("restore.cloud_syncing_title".localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(.white)
                    Text(viewModel.restoreProgressMessage)
                        .font(DiveTypography.Phone.body)
                        // 다크 스크림 위 모달 — 흰 글자 유지, 대비 위해 불투명도 상향(0.75→0.85).
                        .foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                }

                ProgressView()
                    .tint(.white)
            }
            .padding(DiveSpacing.xxl)
            // Phase 1 (Pressure Slate): material/blur 금지 — 불투명 슬레이트 카드 패널.
            .background(DiveColors.iphoneCard, in: RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
            // 라이트 모드에서도 다크 패널로 렌더 → 흰 글자 대비 보장(다크 HUD 의도 유지).
            .environment(\.colorScheme, .dark)
            .padding(DiveSpacing.xl)
        }
        .transition(.opacity)
    }

    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 배너 — "Pro 만료, 기록 열람은 계속 가능" 안내.
    ///   탭하면 페이월 시트 재표시. .expired 분기에서만 메인 UI 상단(safeAreaInset)에 부착.
    /// v2.2 (2026-09-27, §13): 기본 보관함 배너 — 만료(구매 이력 있음)와 구매 이력 없음은 문구만 다르다.
    ///   구매한 적 없는 사람에게 "Pro가 만료되었습니다 / 갱신"은 사실이 아니다.
    private var archiveBanner: some View {
        let hadSubscription = subscriptionManager.archiveUserHadSubscription
        return Button {
            showExpiredPaywall = true
        } label: {
            HStack(spacing: DiveSpacing.sm) {
                // 앰버(안전 경고 색)는 잠금 아이콘·CTA 캡슐에만 — 본문은 라벨 토큰으로 AA 확보.
                Image(systemName: "lock.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.statAmber)
                // v2.1 (2026-09-22, 전체 점검): lineLimit(2)는 큰 글자에서 ru(약 60자)를 잘랐다 — 줄 수 제한 없이 세로로 늘린다.
                Text((hadSubscription ? "paywall.expired_banner" : "entitlement.archive_banner").localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: DiveSpacing.sm)
                Text((hadSubscription ? "paywall.expired_banner_cta" : "entitlement.archive_banner_cta").localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.statAmber)
                    .padding(.horizontal, DiveSpacing.sm)
                    .padding(.vertical, DiveSpacing.xs)
                    .background(Capsule().fill(DiveColors.statAmber.opacity(0.18)))
            }
            .padding(.horizontal, DiveSpacing.lg)
            .padding(.vertical, DiveSpacing.sm)
            .frame(maxWidth: .infinity)
            .background(DiveColors.iphoneCard) // Phase 1: material → 불투명 표면 (blur 금지)
        }
        .buttonStyle(.plain)
    }

    /// 스플래시 / 로딩 화면
    private var splashView: some View {
        ZStack {
            DiveColors.iphoneBg.ignoresSafeArea()
            VStack(spacing: DiveSpacing.xl) {
                // v1.1.4 (2026-07 리뷰): 제네릭 웨이브 → 실제 브랜드 로고(스플래시는 브랜드 각인).
                Image("DiveCoreLogo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
                    .accessibilityHidden(true)
                ProgressView()
                    .tint(DiveColors.depthAdaptive)
            }
        }
    }
}

/// 전역 레거시 저장소를 다른 Apple 계정에 자동 귀속하지 않는 보수적 격리 화면.
/// 자료는 삭제/변경하지 않으며 원래 계정으로 다시 로그인할 수 있게 현재 세션만 종료한다.
private struct AccountDataBlockedView: View {
    let state: iPhoneDiveViewModel.DataAccessState
    let signOut: () -> Void
    /// v2.0 (2026-09, 오너 보고): 소유자 표시가 없는 자료를 이 계정 것으로 선언한다.
    ///   `.blockedUnresolvedLegacy`에서만 제공 — 다른 소유자가 표시된 자료에는 나타나지 않는다.
    var claimStore: (() -> Void)? = nil

    @State private var showClaimConfirm = false

    var body: some View {
        ZStack {
            DiveColors.iphoneBg.ignoresSafeArea()
            VStack(spacing: DiveSpacing.lg) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundColor(DiveColors.statAmber)
                // v1.1.7 (2026-09 감사): 이 화면은 다른 Apple 계정 소유 데이터를 만났을 때 나오는 막다른 화면인데
                //   제목·본문·버튼이 전부 하드코딩 영어였다. 한국어 우선 14개 로케일 앱에서 가장 도움이 필요한
                //   순간에만 영어가 나오는 상태라 지역화한다.
                Text("account.locked.title".localized)
                    .font(DiveTypography.Phone.screenTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(message)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.center)
                // v2.0 (2026-09, 오너 보고): 이 화면에는 **로그아웃 버튼 하나뿐이라 빠져나올 길이
                //   없었다.** 로그인하면 막히고, 로그아웃하면 다시 로그인해야 하고, 그 사이 아무것도
                //   달라지지 않는다 — 실제로 오너가 여기서 갇혔다.
                //   이 상태에 빠지는 가장 흔한 경로는 도용이 아니라 정상적인 1인 사용이다(로그인 전
                //   사용, 재설치, 소유권 표시가 없던 버전에서의 업그레이드). 안내는 "원래 계정으로
                //   로그인하라"고 하지만 그런 계정이 애초에 없다.
                //   자동 귀속은 여전히 금지하고, **사람이 누르는** 선택지를 준다.
                VStack(spacing: DiveSpacing.md) {
                    if state == .blockedUnresolvedLegacy, let claimStore {
                        Button("account.locked.claim".localized) { showClaimConfirm = true }
                            .buttonStyle(.borderedProminent)
                            .tint(DiveColors.depthAdaptive)
                            .confirmationDialog("account.locked.claim_confirm_title".localized,
                                                isPresented: $showClaimConfirm,
                                                titleVisibility: .visible) {
                                Button("account.locked.claim".localized) { claimStore() }
                                Button("common.cancel".localized, role: .cancel) { }
                            } message: {
                                Text("account.locked.claim_confirm_body".localized)
                            }
                        Button("account.locked.sign_out".localized, action: signOut)
                            .buttonStyle(.bordered)
                            .tint(DiveColors.iphoneLabelSecondary)
                    } else {
                        Button("account.locked.sign_out".localized, action: signOut)
                            .buttonStyle(.borderedProminent)
                            .tint(DiveColors.depthAdaptive)
                    }
                }
            }
            .padding(DiveSpacing.xl)
        }
    }

    private var message: String {
        switch state {
        case .blockedByDifferentOwner:
            return "account.locked.other_owner".localized
        case .blockedUnresolvedLegacy:
            return "account.locked.unresolved_legacy".localized
        default:
            return "account.locked.generic".localized
        }
    }
}

// MARK: - 메인 탭 뷰 (5-tab: Home, Log, Studio, Planner, Settings — DiveCore Design)

struct ContentView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    // v1.2 (2026-06 P0): 안전고지 게이트는 RootView로 이전 — 사인인/페이월보다 먼저 노출.
    //   ContentView 진입 시점엔 이미 동의가 끝나 있으므로 여기서는 더 이상 다루지 않는다.
    // 📸 Promo capture hook: `-promoDestination today|logbook|plan|me|studio|report|route|detail|display`
    //   (Phase 2 승인 조건 5 — 숫자 `-promoTab`/`-promoScreen` 폐기. 이름 기반 단일 인자,
    //    알 수 없는 값·레거시 인자는 fatalError로 캡처 실패를 표면화 — Today 폴백 금지.)
    /// 탭 재탭 시 루트를 다시 세우는 토큰(탭 번호 → 세대). v2.1 전체 점검.
    @State private var tabRootTokens: [Int: Int] = [:]
    @State private var promoTab: Int = {
        #if DEBUG
        if let d = ContentView.promoDestination, let tab = ContentView.promoTabIndex(for: d) { return tab }
        #endif
        return 0
    }()

    init(viewModel: iPhoneDiveViewModel) {
        self.viewModel = viewModel
        // v1.1.4: 시스템 탭 바는 .toolbar(.hidden)로 숨기고 커스텀 DiveTabBar로 대체하므로
        //   UITabBarAppearance 설정은 렌더되지 않는 데드 코드 → 제거. 선택 스타일은 DiveTabBar가 단일 소스.
        //   Datum(UIRenewal.datumNavigation): 시스템 탭 바를 다시 보이지만 UITabBarAppearance는 여전히 두지 않는다 —
        //   iOS 26 Liquid Glass·iOS 18 기본 바를 시스템 구현 그대로 받는 것이 목적이다(오너 결정 2026-09-27 §1.4).
    }

    private var mainApp: some View {
        // Phase 2 (Pressure Slate §C, UIRenewal.phase2TodayIA): 4탭 IA(Today/Logbook/Plan/Me).
        //   v2.1: Release ON(오너 parity 승인 2026-09-21). flag OFF(DEBUG의 -uirLegacy, 또는 롤백) = 기존 5탭 그대로.
        Group {
            if UIRenewal.phase2TodayIA {
                renewalTabs
            } else {
                legacyTabs
            }
        }
        .overlay {
            if viewModel.isCloudSyncing {
                CloudBackupOverlay()
                    // v1.1.2 (2026-06): 저장 HUD는 비차단 — 터치 통과로 백업 중에도 앱을 계속 쓸 수 있게.
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.3), value: viewModel.isCloudSyncing)
            }
        }
        // v2.2 (io): 파일 열기로 받은 .uddf를 여기서 가져온다 — Me → 데이터의 가져오기와 같은 조건(로그북을 열 수 있는 화면).
        .modifier(UDDFDocumentOpenModifier(viewModel: viewModel))
    }

    /// Phase 2: Today/Logbook/Plan/Me — Studio는 Me '프로젝트 라이브러리'로 강등(데이터·딥링크 보존).
    ///   Datum(UIRenewal.datumNavigation, 오너 결정 2026-09-27 §1.4): 커스텀 DiveTabBar 대신 시스템 탭 바를 보인다 —
    ///   탭 내용·순서·루트 토큰·위젯 딥링크는 두 경로가 이 한 곳을 공유한다(RenewalTabBarChrome, DatumNavigation.swift).
    private var renewalTabs: some View {
        TabView(selection: renewalTabSelection) {
            TodayView(viewModel: viewModel)
                .id(tabRootTokens[0, default: 0])
                .tabItem { Label("tab.today".localized, systemImage: RenewalTabSymbol.name(0, datum: UIRenewal.datumNavigation)) }
                .tag(0)

            NavigationStack {
                DiveLogListView(viewModel: viewModel)
            }
            .id(tabRootTokens[1, default: 0])
            .tabItem { Label("tab.logbook".localized, systemImage: RenewalTabSymbol.name(1, datum: UIRenewal.datumNavigation)) }
            .tag(1)

            NavigationStack {
                DivePlannerView(viewModel: viewModel)
            }
            .tabItem { Label("tab.plan".localized, systemImage: RenewalTabSymbol.name(2, datum: UIRenewal.datumNavigation)) }
            .tag(2)

            MeView(viewModel: viewModel)
                .id(tabRootTokens[3, default: 0])
                .tabItem { Label("tab.me".localized, systemImage: RenewalTabSymbol.name(3, datum: UIRenewal.datumNavigation)) }
                .tag(3)
        }
        // Datum 액센트(§1.1 #4BA3EC/#0B6BB8)는 이 토큰으로 온다 — datum/foundation이 DiveColors.depthAdaptive를
        //   플래그 뒤에서 Datum.Color.accent로 재지정한다. 탭 바에 따로 색을 적지 말 것(DatumNavigationTests가 이 한 줄을 고정).
        .tint(DiveColors.depthAdaptive)
        // v2.2 lane E: 비행금지·수면 휴식 위젯을 누르면 비행금지 카드가 있는 Today 탭으로 연다.
        .onOpenURL { url in
            if SurfaceWidgetDeepLink.isWidgetLink(url) { promoTab = 0 }
        }
        .modifier(RenewalTabBarChrome(usesSystemTabBar: UIRenewal.usesSystemTabBar) {
            // v2.1 (2026-09-22, 전체 점검): 선택된 탭을 다시 누르면 그 탭을 첫 화면으로 되돌린다(시스템 탭 바의 동작).
            //   탭 루트에 토큰 .id를 걸어 다시 세운다 — 들어가 있던 상세·설정 화면이 닫히고 스크롤이 맨 위로 간다.
            //   플랜(2)은 제외: 입력해 둔 계획(수심·시간·가스)이 루트 뷰의 상태라 다시 세우면 사라진다.
            DiveTabBar(selection: $promoTab, items: DiveTabBar.Item.renewal,
                       onReselect: { i in if TabReselect.resetsRoot(tab: i) { tabRootTokens[i, default: 0] += 1 } })
        })
    }

    /// 리뉴얼 TabView의 선택 바인딩. 커스텀 바(플래그 OFF)는 재탭을 DiveTabBar.onReselect로 받으므로 `$promoTab` 그대로다.
    ///   시스템 탭 바(Datum)는 재탭을 같은 값의 setter 호출로 알린다 — SystemTabSelection이 가르고, 재탭이면 선택은 두고
    ///   커스텀 바와 같은 규칙(TabReselect, 플랜 제외)으로 탭 루트를 다시 세운다.
    private var renewalTabSelection: Binding<Int> {
        guard UIRenewal.usesSystemTabBar else { return $promoTab }
        return Binding(
            get: { promoTab },
            set: { requested in
                switch SystemTabSelection.route(current: promoTab, requested: requested) {
                case .select(let tab):
                    promoTab = tab
                case .reselect(let tab):
                    if TabReselect.resetsRoot(tab: tab) { tabRootTokens[tab, default: 0] += 1 }
                }
            }
        )
    }

    /// 레거시 5탭 (flag OFF 경로 — v2.1부터 출시 빌드에서는 그려지지 않는다. 롤백·대조용으로 Phase 7 정리 전까지 보존)
    private var legacyTabs: some View {
        TabView(selection: $promoTab) {
            ImprovedHomeView(viewModel: viewModel)
                .tabItem {
                    Label("tab.home".localized, systemImage: "house.fill")
                }
                .tag(0)

            // v1.1.5 (2026-07): DiveLogListView 내부 NavigationStack 제거에 맞춰 탭 루트에서 스택 제공(DivePlannerView와 동일 패턴).
            NavigationStack {
                DiveLogListView(viewModel: viewModel)
            }
            .tabItem {
                Label("tab.logbook".localized, systemImage: "book.fill")
            }
            .tag(1)

            StudioTabView(viewModel: viewModel)
                .tabItem {
                    Label("tab.studio".localized, systemImage: "photo.stack.fill")
                }
                .tag(2)

            NavigationStack {
                DivePlannerView(viewModel: viewModel)
            }
            .tabItem {
                Label("tab.planner".localized, systemImage: "map.fill")
            }
            .tag(3)

            ProfileTabView(viewModel: viewModel)
                .tabItem {
                    // v4.0.8 (audit fix LOW): "tab.settings" → "tab.profile" (ProfileTabView를 가리킴)
                    Label("tab.profile".localized, systemImage: "person.crop.circle.fill")
                }
                .tag(4)
        }
        .tint(DiveColors.depthAdaptive)
        // v1.1.4 (2026-07 프리미엄 리디자인): 시스템 탭 바(iOS 26 리퀴드 글래스 선택 pill) 숨김 →
        //   커스텀 DiveTabBar로 교체(tint+굵기+미세 스케일만). safeAreaInset이 페이지 콘텐츠 하단 여백을 확보.
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiveTabBar(selection: $promoTab)
        }
    }

    var body: some View {
        #if DEBUG
        // 📸 Promo capture: `-promoDestination` — 탭 목적지는 mainApp(+초기 promoTab), 화면 목적지는 직접 렌더.
        if let dest = ContentView.promoDestination { promoDestinationView(dest) } else { mainApp }
        #else
        mainApp
        #endif
    }

    #if DEBUG
    /// 승인 조건 5의 이름 기반 캡처 계약. 표준 9종 + UX 검증용 3종(스토어 자산 파이프라인 비포함).
    enum PromoDestination: String, CaseIterable {
        case today, logbook, plan, me, studio, report, route, detail, display
        case freedivedetail, appinfo, divesettings   // UX 검증용 추가 목적지(문서화됨)
        case dataexport, imported, exportsheet       // v2.2 (lane A) UX 검증용: 내보내기·가져오기 화면, 가져온 다이브 상세, 한 다이브 내보내기 시트
        case routedetail                             // 2.2 (§17-3) UX 검증용: 3D 경로가 있는 로그 상세(세로 스크롤 검증) — 시드에 routeSamples가 없다
    }

    /// 단일 파서 — 레거시 인자·미지값은 즉시 크래시(캡처 파이프라인에서 시끄럽게 실패, Today 폴백 금지).
    static var promoDestination: PromoDestination? {
        let a = ProcessInfo.processInfo.arguments
        if a.contains("-promoTab") || a.contains("-promoScreen") {
            fatalError("📸 -promoTab/-promoScreen 은 폐기되었습니다(Phase 2 승인 조건 5) — -promoDestination <today|logbook|plan|me|studio|report|route|detail|display> 를 사용하세요.")
        }
        guard let i = a.firstIndex(of: "-promoDestination") else { return nil }
        // P2: 값 누락도 시끄러운 실패 — 인자만 있고 값이 없으면 잘못된 캡처가 조용히 통과된다.
        guard a.indices.contains(i + 1) else {
            fatalError("📸 -promoDestination 값 누락 — <today|logbook|plan|me|studio|report|route|detail|display> 를 지정하세요.")
        }
        let raw = a[i + 1]
        guard let d = PromoDestination(rawValue: raw) else {
            fatalError("📸 알 수 없는 -promoDestination '\(raw)' — Today 폴백 금지(승인 조건 5). 허용: \(PromoDestination.allCases.map(\.rawValue).joined(separator: "|"))")
        }
        return d
    }

    /// 탭 목적지 → 활성 IA의 탭 인덱스(리뉴얼 4탭 / -uirLegacy 5탭). 화면 목적지는 nil.
    static func promoTabIndex(for d: PromoDestination) -> Int? {
        let renewal = UIRenewal.phase2TodayIA
        switch d {
        case .today:   return 0
        case .logbook: return 1
        case .plan:    return renewal ? 2 : 3
        case .me:      return renewal ? 3 : 4
        case .studio:  return renewal ? nil : 2   // 리뉴얼 IA: 탭이 아니라 직접 화면
        default:       return nil
        }
    }

    @ViewBuilder private func promoDestinationView(_ dest: PromoDestination) -> some View {
        switch dest {
        case .today, .logbook, .plan, .me:
            mainApp   // 초기 promoTab이 목적지를 선택
        case .studio:
            if UIRenewal.phase2TodayIA {
                // Studio 직접 진입 목적지 유지(승인 조건 5) — 자체 스택 스탠드얼론
                StudioTabView(viewModel: viewModel)
            } else {
                mainApp   // 레거시 IA: Studio 탭(promoTabIndex가 2 지정)
            }
        case .report:
            NavigationStack {
                // 📸 캡처 결정성(v2.1): 최신 **다이브**의 리포트를 직접 고른다. `latestReport`는 '가장 최근에 생성·수신된'
                //   리포트라, 앱이 실행 중에 나머지 로그의 합성 리포트를 자동 생성하면 그쪽으로 바뀐다 — 2.1 세트를 찍을 때
                //   6번 슬롯(AI 리포트)이 시드한 실측 100점 리포트가 아니라 '요약 기반 합성 리포트'로 찍혔다(캡처 순서에 따라 달라짐).
                if let rep = viewModel.logs.first.flatMap({ viewModel.report(for: $0) })
                    ?? viewModel.latestReport ?? viewModel.diveReports.first {
                    DiveReportDetailView(report: rep)
                } else { Color.black }
            }
        case .route:
            NavigationStack { Underwater3DRouteView(samples: ContentView.promoRouteSamples) }
        case .detail:
            NavigationStack {
                if let log = viewModel.logs.first {
                    DiveLogDetailView(log: log, report: viewModel.report(for: log), viewModel: viewModel)
                } else { Color.black }
            }
        case .freedivedetail:
            // 📸 UX 검증용: 수심 프로파일 포함 합성 프리다이브 로그 상세
            NavigationStack {
                DiveLogDetailView(log: ContentView.promoFreediveLog, report: nil, viewModel: viewModel)
            }
        case .routedetail:
            // 📸 2.2 (§17-3) 검증용: 3D 경로(promoRouteSamples)가 있는 스쿠버 로그 상세 — 씬 위에서 시작한 세로 스와이프가
            //   페이지를 스크롤하는지 본다. 캡처 시드에는 routeSamples가 없어 기존 목적지로는 3D 섹션이 그려지지 않는다.
            NavigationStack {
                DiveLogDetailView(log: ContentView.promoRouteLog, report: nil, viewModel: viewModel)
            }
        case .display:
            NavigationStack { WatchDisplayConfigView(vm: viewModel) }
        case .dataexport:
            NavigationStack { DataExportView(viewModel: viewModel) }
        case .imported:
            NavigationStack {
                if let dive = viewModel.importedLogs.first {
                    ImportedDiveDetailView(diveID: dive.id, viewModel: viewModel)
                } else { Color.black }
            }
        case .exportsheet:
            if let log = viewModel.logs.first {
                SingleDiveExportSheet(selection: DiveLogExportSelection(logs: [log], imported: []), scope: .single(log.id))
            } else { Color.black }
        case .appinfo:
            // 📸 UX 검증용: 앱 정보 화면 직접 표시
            NavigationStack { AppInfoView(vm: viewModel) }
        case .divesettings:
            // 📸 UX 검증용: 다이빙 설정 화면 직접 표시
            NavigationStack { DiveModeSettingsView(vm: viewModel) }
                .onAppear {
                    // `-promoFreedive` 동반 시 프리다이브 모드로 강제(목표·알람 섹션 검증용)
                    if ProcessInfo.processInfo.arguments.contains("-promoFreedive") {
                        viewModel.settings.diveMode = .freedive
                    }
                }
        }
    }
    /// 📸 3D 경로 슬롯용 합성 경로.
    ///
    /// v2.0 (2026-09): 수평으로 넓고(43×30 m) 얕게 퍼지는 모양이라 세로 화면에서 좌우로 잘리고
    ///   위아래는 비었다 — v1.1.4 세트에서 이 슬롯이 빠진 이유가 그것이었다.
    ///   수평 이동을 절반으로 줄이고 수심을 키운 **벽 다이빙** 형태로 바꾼다. 실제로 흔한 프로파일이고,
    ///   세로 프레임에 훨씬 잘 담긴다(카메라 프레이밍 자체도 Underwater3DRouteView에서 함께 고쳤다).
    static var promoRouteSamples: [DiveRouteSample] {
        var s: [DiveRouteSample] = []
        let n = 60
        for i in 0...n {
            let f = Double(i) / Double(n)
            // 하강 → 벽을 따라 사행 → 피너클을 한 바퀴 → 되돌아 상승.
            //   매끈한 호 하나는 3D에서 그냥 '빨간 선'으로 읽힌다 — 경로임을 알아볼 구조가 필요하다.
            let depth = 31.0 * sin(Double.pi * f) + 2.0 * sin(f * 9.0)
            let inLoop = f > 0.42 && f < 0.68
            let lu = inLoop ? (f - 0.42) / 0.26 : 0.0                 // 루프 구간 0…1
            let loopX = inLoop ? 6.5 * sin(lu * 2 * Double.pi) : 0.0
            let loopY = inLoop ? 6.5 * (1 - cos(lu * 2 * Double.pi)) : 0.0
            let dx = 21.0 * f + 6.5 * sin(f * 3.4 * Double.pi) + loopX
            let dy = 9.0 * f + 5.0 * cos(f * 2.6 * Double.pi) + loopY
            var heading = 90.0 + 120.0 * sin(f * 5.0)
            heading = heading.truncatingRemainder(dividingBy: 360.0)
            if heading < 0 { heading += 360.0 }
            s.append(DiveRouteSample(t: Int(f * 2400.0), heading: heading, depth: max(0.0, depth), dx: dx, dy: dy, activity: 0.5 + 0.3 * sin(f * 7.0)))
        }
        return s
    }

    /// 📸 2.2 (§17-3) 검증용 합성 스쿠버 로그 — 3D 경로(promoRouteSamples)와 비행 제한이 있는 로그(섹션이 길어 스크롤이 생긴다).
    static var promoRouteLog: DiveLog {
        let samples = promoRouteSamples
        let duration = TimeInterval(samples.last?.t ?? 2400)
        var log = DiveLog(
            id: UUID(), date: Date().addingTimeInterval(-duration - 3600), maxDepth: samples.map(\.depth).max() ?? 31,
            avgDepth: 18, duration: duration, avgSAC: 0,
            startBar: 0, endBar: 0, tankConfig: TankConfig(), location: "Promo Wall",
            totalDives: 12, waterTempMin: 21, waterTempMax: 24, waterTempAvg: 22.5,
            diveMode: .scuba
        )
        log.routeSamples = samples
        log.noFlyUntil = Date().addingTimeInterval(10 * 3600)
        return log
    }

    /// 📸 검증용 합성 프리다이브 로그 — 수심 프로파일 포함 서브잠수 3회.
    static var promoFreediveLog: DiveLog {
        func profile(toDepth d: Double, seconds: Int) -> [Double] {
            (0...seconds).map { i in
                let f = Double(i) / Double(seconds)
                return max(0, d * sin(Double.pi * f))   // 하강→바닥→상승 (반파)
            }
        }
        var subs: [FreediveSubDive] = []
        let plan: [(depth: Double, dur: Int, si: Double)] = [(14.0, 62, 0), (18.5, 78, 165), (16.2, 70, 150)]
        for (idx, p) in plan.enumerated() {
            var sub = FreediveSubDive(index: idx + 1, maxDepth: p.depth,
                                      duration: TimeInterval(p.dur), surfaceIntervalBefore: p.si)
            sub.depthSamples = profile(toDepth: p.depth, seconds: p.dur)
            subs.append(sub)
        }
        var log = DiveLog(
            id: UUID(), date: Date(), maxDepth: 18.5, avgDepth: 0,
            duration: TimeInterval(plan.reduce(0) { $0 + $1.dur }), avgSAC: 0,
            startBar: 0, endBar: 0, tankConfig: TankConfig(), location: "양양",
            totalDives: 12, waterTempMin: 18.5, waterTempMax: 21.0, waterTempAvg: 19.8,
            diveMode: .freedive
        )
        log.freediveSubDives = subs
        return log
    }
    #endif
}

// MARK: - Safety Disclaimer Point Row (모달·상세 공용 — 중복 제거)

/// 안전고지 한 항목: 아이콘 배지 + 제목 + 설명.
/// SafetyDisclaimerView / SafetyDisclaimerDetailView가 공유해 spacing·type이 두 곳에서 어긋나지 않게 한다.
private struct DisclaimerPointRow: View {
    let icon: String
    let color: Color
    let title: String
    let desc: String

    var body: some View {
        HStack(alignment: .top, spacing: DiveSpacing.md) {
            IconBadge(icon: icon, color: color, size: 40)
            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(desc)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Safety Disclaimer Modal (첫 실행 시 full-screen 표시 — 동의해야 앱 사용 가능)

struct SafetyDisclaimerView: View {
    let onAccept: () -> Void
    @State private var scrolledToBottom = false

    var body: some View {
        ZStack {
            DiveColors.iphoneBg.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                VStack(spacing: DiveSpacing.md) {
                    ZStack {
                        Circle()
                            .fill(DiveColors.statRose.opacity(0.15))
                            .frame(width: 72, height: 72)   // 브랜드/상태 배지: 통일 지름 72
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.title2)
                            .foregroundColor(DiveColors.statRose)
                    }

                    Text("disclaimer.title".localized)
                        .font(DiveTypography.Phone.screenTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)

                    Text("disclaimer.heading".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                .padding(.top, DiveSpacing.xxxl + DiveSpacing.lg)
                .padding(.bottom, DiveSpacing.xl)

                // Scrollable content
                // v1.2 (2026-06 P0): 끝까지 읽어야 동의 가능 — 초기 렌더에서 곧장 true가 되던
                //   onAppear 센티넬을 실제 스크롤 위치 판정(iOS 18 onScrollGeometryChange)으로 교체.
                //   contentOffset.y + 컨테이너 높이 >= 콘텐츠 높이 - 24pt(여유) 이면 하단 도달.
                //   콘텐츠가 화면보다 짧아 스크롤 불가한 경우 첫 레이아웃에서 즉시 true(스크롤 불필요).
                GeometryReader { disclaimerViewport in
                ScrollView {
                    VStack(spacing: DiveSpacing.lg) {
                        // 색은 심각도만 인코딩: 로즈=금지, 앰버=의학적 주의, 나머지 안내 항목은 중립 라벨색.
                        DisclaimerPointRow(
                            icon: "xmark.octagon.fill",
                            color: DiveColors.statRose,
                            title: "disclaimer.point1_title".localized,
                            desc: "disclaimer.point1_desc".localized
                        )

                        DisclaimerPointRow(
                            icon: "stethoscope",
                            color: DiveColors.statAmber,
                            title: "disclaimer.point2_title".localized,
                            desc: "disclaimer.point2_desc".localized
                        )

                        DisclaimerPointRow(
                            icon: "person.fill.questionmark",
                            color: DiveColors.iphoneLabelSecondary,
                            title: "disclaimer.point3_title".localized,
                            desc: "disclaimer.point3_desc".localized
                        )

                        DisclaimerPointRow(
                            icon: "sensor.fill",
                            color: DiveColors.iphoneLabelSecondary,
                            title: "disclaimer.point4_title".localized,
                            desc: "disclaimer.point4_desc".localized
                        )

                        // v1.1.7 (2026-09): 프리다이빙 출시와 함께 추가. 얕은수심 블랙아웃은 이 앱이
                        //   감지할 수 없는 치명적 위험이고, 프리다이브 모드는 감압·NDL·가스 경보를 끈다.
                        //   기존 사용자도 다시 동의하도록 AppConfig.currentSafetyDisclaimerVersion을 2로 올렸다.
                        DisclaimerPointRow(
                            icon: "lungs.fill",
                            color: DiveColors.iphoneLabelSecondary,
                            title: "disclaimer.point5_title".localized,
                            desc: "disclaimer.point5_desc".localized
                        )

                        // Footer text
                        Text("disclaimer.footer".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, DiveSpacing.md)
                    }
                    .padding(.horizontal, DiveSpacing.xxl)
                    .padding(.bottom, DiveSpacing.xl)
                    // v1.2 (2026-06 P1 regression fix): 콘텐츠가 뷰포트보다 짧아 스크롤이 불필요하면
                    //   onScrollGeometryChange action이 (초기 변화 없음으로) 안 불릴 수 있어 동의 버튼이
                    //   영영 비활성 → 첫 관문이라 앱 전체 락아웃. onAppear는 항상 발화하므로 콘텐츠 높이가
                    //   뷰포트 이하이면 즉시 동의 활성화(스크롤 가능 케이스는 아래 onScrollGeometryChange가 담당).
                    .background(
                        GeometryReader { contentGeo in
                            Color.clear
                                .onAppear {
                                    if contentGeo.size.height <= disclaimerViewport.size.height + 1 {
                                        scrolledToBottom = true
                                    }
                                }
                                .onChange(of: contentGeo.size.height) { _, h in
                                    if h <= disclaimerViewport.size.height + 1 { scrolledToBottom = true }
                                }
                        }
                    )
                }
                // v1.2 (2026-06 P0): 실제 스크롤 지오메트리로 하단 도달 판정 — 끝까지 읽어야 동의 활성.
                //   (스크롤 가능한 경우 전용. 스크롤 불필요 케이스는 위 GeometryReader가 즉시 활성화.)
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y + geo.containerSize.height
                        >= geo.contentSize.height - 24
                } action: { _, atBottom in
                    if atBottom { scrolledToBottom = true }
                }
                }

                // Accept button — 표준 CTA: accentProminent 채움 + cardRadiusSm + pressAnimation.
                Button(action: onAccept) {
                    // v2.0 (2026-09, 사용성 감사): 비활성 상태에서 **왜** 못 누르는지 말한다.
                    //   종전에는 활성/비활성 모두 "이해하고 동의합니다"라고만 적혀 있어서, 아직 다 읽지
                    //   않은 사용자는 버튼을 눌러도 아무 일이 없는 이유를 알 수 없었다(첫 실행의 마지막
                    //   관문이라 여기서 막히면 앱을 못 쓴다). 프리다이브 항목이 추가되며 스크롤 분량이
                    //   늘어 이 상황에 걸릴 확률도 함께 올라갔다.
                    Text((scrolledToBottom ? "disclaimer.accept" : "disclaimer.scroll_hint").localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        // 활성: 흰 글자(accentProminent 위 AA) / 비활성: 3차 라벨색(muted 표면 위 가독).
                        .foregroundColor(scrolledToBottom ? .white : DiveColors.iphoneLabelTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DiveSpacing.lg)
                        .background(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                                // 활성: accentProminent(흰 글자 AA 보장) / 비활성: muted 표면으로 강등(형태 유지).
                                .fill(scrolledToBottom ? DiveColors.accentProminent : DiveColors.iphoneMuted)
                        )
                }
                .disabled(!scrolledToBottom)
                .pressAnimation()
                .padding(.horizontal, DiveSpacing.xxl)
                .padding(.bottom, DiveSpacing.xxxl)
            }
        }
        .interactiveDismissDisabled()
    }
}

// MARK: - Safety Disclaimer Detail View (Settings → App Info에서 열람용)

struct SafetyDisclaimerDetailView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: DiveSpacing.lg) {
                // Header
                VStack(spacing: DiveSpacing.md) {
                    ZStack {
                        Circle()
                            .fill(DiveColors.statRose.opacity(0.15))
                            .frame(width: 72, height: 72)   // 브랜드/상태 배지: 통일 지름 72
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.title2)
                            .foregroundColor(DiveColors.statRose)
                    }

                    Text("disclaimer.heading".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.md)

                // Points — 색은 심각도만: 로즈=금지, 앰버=의학적 주의, 나머지는 중립 라벨색.
                DisclaimerPointRow(
                    icon: "xmark.octagon.fill",
                    color: DiveColors.statRose,
                    title: "disclaimer.point1_title".localized,
                    desc: "disclaimer.point1_desc".localized
                )
                DisclaimerPointRow(
                    icon: "stethoscope",
                    color: DiveColors.statAmber,
                    title: "disclaimer.point2_title".localized,
                    desc: "disclaimer.point2_desc".localized
                )
                DisclaimerPointRow(
                    icon: "person.fill.questionmark",
                    color: DiveColors.iphoneLabelSecondary,
                    title: "disclaimer.point3_title".localized,
                    desc: "disclaimer.point3_desc".localized
                )
                DisclaimerPointRow(
                    icon: "sensor.fill",
                    color: DiveColors.iphoneLabelSecondary,
                    title: "disclaimer.point4_title".localized,
                    desc: "disclaimer.point4_desc".localized
                )
                // v1.1.7 (2026-09, 실기기 전 점검): 동의 화면에만 넣고 이 '다시 읽기' 화면을 빠뜨렸었다.
                //   버전을 2로 올린 이유가 바로 이 항목인데, 나중에 확인하러 온 다이버에게는
                //   스쿠버 4개 항목만 보이고 프리다이빙 경고가 없었다 — 두 화면은 같은 문서여야 한다.
                DisclaimerPointRow(
                    icon: "lungs.fill",
                    color: DiveColors.iphoneLabelSecondary,
                    title: "disclaimer.point5_title".localized,
                    desc: "disclaimer.point5_desc".localized
                )

                // Footer
                Text("disclaimer.footer".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, DiveSpacing.md)
            }
            .padding(.horizontal, DiveSpacing.xxl)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.app_terms".localized))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Privacy Policy View (Settings → App Info에서 접근)

struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DiveSpacing.xl) {
                // Header
                VStack(spacing: DiveSpacing.sm) {
                    // v1.1.5 (2026-07 리뷰): bare largeTitle 글리프 → 통일 72pt 틴트 배지(disclaimer/restore와 동일 헤더 언어).
                    ZStack {
                        Circle()
                            .fill(DiveColors.depthAdaptive.opacity(0.15))
                            .frame(width: 72, height: 72)
                        Image(systemName: "lock.shield.fill")
                            .font(.title2)
                            .foregroundColor(DiveColors.depthAdaptive)
                    }
                    Text("privacy.title".localized)
                        .font(DiveTypography.Phone.screenTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.md)

                privacySection(title: "privacy.section_data".localized, desc: "privacy.data_desc".localized, icon: "externaldrive.fill")
                privacySection(title: "privacy.section_health".localized, desc: "privacy.health_desc".localized, icon: "heart.fill")
                privacySection(title: "privacy.section_location".localized, desc: "privacy.location_desc".localized, icon: "location.fill")
                privacySection(title: "privacy.section_cloud".localized, desc: "privacy.cloud_desc".localized, icon: "icloud.fill")
                privacySection(title: "privacy.section_sharing".localized, desc: "privacy.sharing_desc".localized, icon: "arrow.triangle.branch")
                privacySection(title: "privacy.section_delete".localized, desc: "privacy.delete_desc".localized, icon: "trash.fill")

                // Contact
                Text("privacy.contact".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, DiveSpacing.md)
            }
            .padding(.horizontal, DiveSpacing.xxl)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("privacy.title".localized))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func privacySection(title: String, desc: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: icon)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.depthAdaptive)
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            Text(desc)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#endif
