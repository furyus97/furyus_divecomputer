//
//  WatchRootView.swift
//  watch Watch App
//
//  Created by 김주성 on 2/6/26.
//

import SwiftUI
import SwiftData
#if os(watchOS)
import WatchKit
#endif

struct WatchRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var settingsManager = WatchSettingsManager.shared
    @ObservedObject private var connectivity = WatchConnectivityManager.shared
    @StateObject private var diveLogStore = DiveLogStore.shared
    @Environment(\.modelContext) private var modelContext

    @State private var selectedPage = 0
    @State private var showDiveMainView = false
    /// v2.1.1 (2026-09-25): 다이브 화면이 OS 워터락이 켜진 채 닫혔다 — 풀린 것을 볼 때까지 잠금만으로 다시 마운트하지 않는다.
    @State private var lockOnlyMountSuppressed = false
    /// v4.0.8 (audit fix U7): Action Button을 onboarding 미완료 상태에서 누른 경우 안내 토스트.
    @State private var showOnboardingHint: Bool = false
    /// v4.0.8 (audit fix U1): Pro 구독 미가입자가 새 다이빙 시작 시도 시 안내.
    @State private var showProRequiredHint: Bool = false
    /// v1.1.7 (2026-08): 최초 실행 권한 사전 허용 시트(PermissionPrimer) — 런처 첫 표시 시 1회, 비차단.
    @State private var showPermissionPrimer: Bool = false
    /// 워터락으로 자동 닫힌 경우 '응답'으로 간주하지 않아 다음 런처 표시에 다시 제안한다.
    @State private var permissionPrimerClosedByWaterLock: Bool = false
    /// 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치에서 스쿠버 START 카드를 눌렀을 때의 설명 시트.
    @State private var showScubaUnavailable: Bool = false
    /// 2.2 (오너 결정 §15): 액션 버튼·Siri·단축어·로그북 시작이 스쿠버를 열려 했을 때의 안내 배너(3초).
    @State private var showScubaUnavailableHint: Bool = false

    /// 2.2 (오너 결정 §15): 이 워치의 수심 능력 — 새 스쿠버 다이브를 여는 모든 경로가 이 값을 묻는다(WatchDepthCapability).
    private var depthCapability: WatchDepthCapability { WatchDepthCapability.current }

    /// 새 스쿠버 다이브를 열어도 되는가 — 스쿠버가 아니면 언제나 true(프리다이빙은 이 게이트와 무관).
    private var scubaStartAllowed: Bool {
        WatchDepthCapability.scubaStartAllowed(mode: effectiveDiveMode, capability: depthCapability)
    }

    /// 2.2 (오너 추가 결정 2 #2): 런처가 지금 보는 물 신호 — 권한 게이트(DiveStartEntitlementPolicy)의 입력.
    ///   물속 자동 마운트와 같은 정의다: OS 워터락(단일 권위)을 lockSignal에 거쳐, 다이브 화면이 잠긴 채 닫힌 뒤 앱이 남긴 잠금은
    ///   물 신호로 치지 않는다. **읽기 전용이다** — 억제 상태(lockOnlyMountSuppressed)는 mountDiveViewIfUnderwater만 갱신한다
    ///   (워터락 코드 동결). CM 수몰 시작은 여기서 따로 보지 않는다: 그 알림은 게이트를 통과하면 곧바로 다이브 화면을 마운트하므로,
    ///   런처에 남아 액션 버튼을 받는 경우는 인증·온보딩·기기 게이트가 막은 때뿐이고 그 게이트들은 액션 버튼도 똑같이 막는다.
    private var launcherWaterSignal: Bool {
        #if os(watchOS)
        let waterLockOn = WKInterfaceDevice.current().isWaterLockEnabled
        #else
        let waterLockOn = false
        #endif
        return UnderwaterAutoMount.lockSignal(waterLockOn: waterLockOn, suppressedSinceExit: lockOnlyMountSuppressed).counts
    }

    private var isAuthorized: Bool {
        connectivity.isSignedInOnPhone
    }

    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 루트 게이트는 '로그인'만 검사(WatchAuthGate=인증 게이트).
    ///   구독(Pro) 게이트는 '새 다이빙 시작' 지점으로 이동: startDiveCard·로그북 onStartDive·ForceDiveStart 가드.
    ///   → 만료(또는 미구독) 상태에서도 런처·로그북·No-Fly·설정 열람은 가능 (v4.0.8 U1의 루트 차단을 강등).
    /// 단, 이미 진행 중인 다이빙(`isDivingActive`)은 항상 보호됨 — 수중에서 sign-out/만료로 다이브가 끊기지 않게.
    /// 새 다이빙 시작은 ForceDiveStart 핸들러에서 별도 가드 (signin 필요, Pro는 물 밖일 때만 — 아래).
    /// 2.2 (오너 추가 결정 2 #2, 2026-09-27): 권한 게이트는 DiveStartEntitlementPolicy 한 곳이 경로별로 정한다 — 물 밖에서 사용자가
    ///   새 다이빙을 여는 경로(START 카드·물 밖 액션 버튼/인텐트·로그북 시작)만 유료이고, 물속 자동 마운트와 물속 액션 버튼은 권한을 묻지 않는다.
    /// v5 r (2026-05-29): showDiveMainView도 보호에 포함 — Ready 모드(입수 전, 아이폰 두고 옴)~다이브 종료까지
    ///   인증/구독 상태가 흔들려도(아이폰 unreachable) 인증 게이트가 다이브 세션을 덮지 않도록.
    ///   다이브 시작은 이미 인증된 상태(mainCardNavigation/Action Button 가드)에서만 진입 가능하므로 우회 아님.
    /// v1.2 (2026-06 실사용 점검): hasRecoverableDiveSession도 보호에 포함 — isDivingActive/showDiveMainView는
    ///   메모리 상태라 다이브 중 프로세스 재시작(워치독/배터리/크래시)에서 사라진다. 그 순간 캐시된 구독 상태가
    ///   false(1일권 24h 경계·만료·사인아웃)면 인증 게이트가 수중 재부팅 복구 경로를 영원히 막는 in-water lockout.
    private var effectiveAuthorized: Bool {
        isAuthorized || settingsManager.isDivingActive || showDiveMainView || hasRecoverableDiveSession
    }

    /// v1.2 (2026-06 실사용 점검): 영속 다이브 세션 존재 여부 — 프로세스 재시작 후 복구 경로 보장.
    ///   DiveSessionController가 영속한 diveSession.state가 diving/surfacing이고 startTime이 12시간 이내
    ///   (DiveSessionController.sessionStaleTimeoutSec 미러링 — 초과분은 어차피 restoreFromPersistence가 거부)면
    ///   인증 게이트를 우회해 DiveMainView를 마운트한다 → onAppear의 restoreFromPersistence() +
    ///   tick1s의 completeRecovery()가 수중/수면을 판정해 세션을 재개하거나 안전하게 finalize(로그/NoFly).
    ///   구독 우회 아님: 이 영속 상태는 이미 시작된 다이브만 만들 수 있고(물 밖 시작은 인증+Pro, 물속 마운트는 인증 — 권한 무관,
    ///   2.2 오너 추가 결정 2 #2), 복구가 끝나면 persistState("idle")로 즉시 소거되어 기존 게이트가 다시 적용된다.
    private var hasRecoverableDiveSession: Bool {
        // 스쿠버: DiveSessionController가 영속한 diveSession.state 기반(기존 경로)
        let state = UserDefaults.standard.string(forKey: "diveSession.state") ?? "idle"
        if state == "diving" || state == "surfacing" {
            let startTime = UserDefaults.standard.double(forKey: "diveSession.startTime")
            if startTime > 0, Date().timeIntervalSince1970 - startTime <= 12 * 3600 { return true }
        }
        // v2.0 (P0): 프리다이브 활성 세션(idle 창 이내) — 재실행 시 DiveMainView를 자동 마운트해
        //   beginFreediveSession의 재개 경로가 실행되게 한다. 게이트 OFF면 재개 경로가 없으므로 제외.
        if FreediveThresholds.freediveEnabled, FreediveStateEngine.loadResumableSession() != nil {
            return true
        }
        return false
    }

    var body: some View {
        Group {
            // v1.1.4 (2026-07, 안전 수정): 온보딩(WatchOnboardingView)은 더 이상 루트에서 앱 진입을 '차단'하지 않는다.
            //   [근본원인] 실기기에서 온보딩 미완료(hasCompletedOnboarding=false)로 남으면, Ultra가 물에 잠겨 앱을
            //   자동실행할 때 다이브 화면 대신 '환영합니다 DiveCore' 온보딩이 물속에서 떠 다이버가 튜토리얼에 갇혔다
            //   (환영→면책→모드→가스→PPO₂→시작법→완료 7단계를 물속에서 통과해야 다이브 진입 — 치명적).
            //   미완료로 남는 경로: 첫 실행에서 마지막 '시작하기'를 누르기 전에 앱이 종료/자동실행되면 플래그가 영영 false.
            //   [안전한 이유] 안전 면책 동의는 이미 아이폰 SafetyDisclaimerView(차단형 first-run, 동의해야 앱 사용)가
            //   커버하고, 워치는 effectiveAuthorized=isSignedInOnPhone(아이폰 셋업 선행) 없이는 진입 불가하므로
            //   워치 블로킹 온보딩은 중복. 권한 프라이밍은 v1.1.7부터 런처의 비차단 PermissionPrimer 시트(1회, 워터락 OFF일 때만)가
            //   먼저 담당하고, 다이브/Ready 시작(DiveMainView.onAppear requestPermissions + WaterSubmersionManager.start)이
            //   안전망으로 남는다. 튜토리얼은 WatchSettingsView '온보딩 다시 보기'에서 opt-in 시트로만 재생(비차단).
            //   → 어떤 상태에서도 카드 메뉴/다이브로 즉시 진입.
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "FreediveUIPreview") {
                // v2.0 (P1): 프리다이브 UI 시각 검증 — 게이트 불변, 화면만 마운트(세션/기능 로직 미사용)
                FreediveUIPreviewEntry()
            } else if UserDefaults.standard.bool(forKey: "V5DevPreview") {
                V5DevPreviewEntry()
            } else if !effectiveAuthorized {
                WatchAuthGateView(connectivity: connectivity)
            } else if showDiveMainView || settingsManager.isDivingActive || hasRecoverableDiveSession {
                // v1.2 (2026-06 실사용 점검): 영속 세션 복구는 DiveMainView 마운트가 전제 —
                //   메인 카드로 떨어지면 restoreFromPersistence/completeRecovery가 실행되지 않는다.
                DiveMainView()
                    // v1.1.7 (2026-09, 감사): 복구 경로(hasRecoverableDiveSession)로만 마운트되면
                    //   showDiveMainView가 켜지지 않는다. 그래서 복구된 다이빙이 끝나 .DiveStateChanged가
                    //   isDivingActive=false로 만드는 순간 세 조건이 동시에 false가 되며 화면이 즉시
                    //   사라졌다 — 다이브 요약도, 워터락 해제 안내도 보지 못하고 메인 카드로 튕겼다.
                    //   마운트 시점에 소유권을 넘겨 Done/.ExitDiveView가 유일한 해제 권한이 되게 한다.
                    .onAppear { if !showDiveMainView { showDiveMainView = true } }
            } else {
                mainCardNavigation
            }
            #else
            if !effectiveAuthorized {
                WatchAuthGateView(connectivity: connectivity)
            } else if showDiveMainView || settingsManager.isDivingActive || hasRecoverableDiveSession {
                // v1.2 (2026-06 실사용 점검): 영속 세션 복구는 DiveMainView 마운트가 전제 —
                //   메인 카드로 떨어지면 restoreFromPersistence/completeRecovery가 실행되지 않는다.
                DiveMainView()
                    // v1.1.7 (2026-09, 감사): 복구 경로(hasRecoverableDiveSession)로만 마운트되면
                    //   showDiveMainView가 켜지지 않는다. 그래서 복구된 다이빙이 끝나 .DiveStateChanged가
                    //   isDivingActive=false로 만드는 순간 세 조건이 동시에 false가 되며 화면이 즉시
                    //   사라졌다 — 다이브 요약도, 워터락 해제 안내도 보지 못하고 메인 카드로 튕겼다.
                    //   마운트 시점에 소유권을 넘겨 Done/.ExitDiveView가 유일한 해제 권한이 되게 한다.
                    .onAppear { if !showDiveMainView { showDiveMainView = true } }
            } else {
                mainCardNavigation
            }
            #endif
        }
        .animation(.easeInOut(duration: 0.3), value: effectiveAuthorized)
        .animation(.easeInOut(duration: 0.3), value: showDiveMainView)
        // v4.0.8 (audit fix U7): Action Button을 누른 후 안내 toast (silent ignore 방지)
        .overlay(alignment: .top) {
            if showOnboardingHint {
                hintBanner(text: "watch.action_button_onboarding_required".localized,
                           icon: "exclamationmark.triangle.fill",
                           color: .orange)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if showProRequiredHint {
                // v5 craft: 프로 안내 배너도 온보딩 안내와 동일한 경고(오렌지) 처리 —
                //   .yellow 위 흰 글자는 대비가 최악(AA 미달)이라 단일 경고 색으로 통일.
                hintBanner(text: "watch.action_button_pro_required".localized,
                           icon: "lock.fill",
                           color: .orange)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if showScubaUnavailableHint {
                // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치 — 같은 안내 배너 형식. 자세한 이유는 런처 카드의 시트.
                hintBanner(text: "device.scuba_unavailable.hint".localized,
                           icon: "applewatch.slash",
                           color: .orange)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showOnboardingHint)
        .animation(.easeInOut(duration: 0.25), value: showProRequiredHint)
        .animation(.easeInOut(duration: 0.25), value: showScubaUnavailableHint)
        // 2.2 (오너 결정 §15): 스쿠버 불가 설명 — 런처 START 카드에서 연다(NavigationStack 안의 권한 시트와 다른 뷰에 붙인다).
        .sheet(isPresented: $showScubaUnavailable) {
            ScubaUnavailableView()
        }
        .onAppear {
            diveLogStore.configure(modelContext: modelContext)
            mountDiveViewIfUnderwater(reason: "launch")
            #if DEBUG
            // 📸 Promo screenshot hook (temporary): jump straight into the dive screen.
            if ProcessInfo.processInfo.arguments.contains("-promoDepth")
                || ProcessInfo.processInfo.arguments.contains("-promoFreedive") {
                // 온보딩을 완료 처리해 신규 설치 시 온보딩 화면(위치 권한 시트 포함)이 뜨지 않게 한다.
                settingsManager.hasCompletedOnboarding = true
                showDiveMainView = true
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .ForceDiveStart)) { _ in
            // v2.0 (P0 Action Button 정리): 다이브뷰가 이미 떠 있으면(활성 스쿠버/프리다이브 세션 포함)
            //   여기서 아무것도 바꾸지 않는다 — 같은 알림을 받은 DiveMainView.handleActionButtonPress가
            //   상태 맥락에 맞게 처리한다(STA/DYN 타이머 토글·수심 종료·스쿠버 마커). 예전엔 이 경로가
            //   세션 중에도 LaunchInReadyMode를 켜서, 소비되지 않은 플래그가 다음 다이브뷰 진입 시
            //   의도치 않은 스쿠버 Ready 모드(+워터락)를 시작할 수 있었다(리뷰 지적 — 잔류 플래그 오염).
            // v2.2 (2026-09-27, §14): 이 확인을 **맨 앞**으로 옮겼다. 종전엔 Pro 가드 뒤에 있어, Ready·다이빙 중에
            //   권한이 없다고 판정되면(1일권이 다이빙 중 만료 등) 버튼을 누를 때마다 다이브 화면 위에 "Pro 구독 필요"
            //   배너가 떴다 — 다이빙은 DiveMainView가 그대로 처리하는데 화면은 잠긴 것처럼 말했다. 진행 중 다이빙과
            //   Ready는 권한 판정의 대상이 아니다.
            guard !showDiveMainView && !settingsManager.isDivingActive else { return }
            guard isAuthorized else {
                diveLog("⚡ Action Button: Auth required — ignoring")
                return
            }
            // v4.0.8 (audit fix U7): onboarding 미완료 시 silent ignore → 안내 toast + 자동 onboarding 화면 진입.
            guard settingsManager.hasCompletedOnboarding else {
                diveLog("⚡ Action Button: Onboarding not completed — showing hint")
                showOnboardingHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showOnboardingHint = false }
                return
            }
            // v4.0.8 (audit fix U1): Pro 구독 미가입 시 새 다이빙 차단 (이미 진행 중인 다이빙은 보호됨 — 위 if 분기에서 처리).
            // watch-sub-cache-expiry: 캐시된 Pro가 만료시각을 지났으면(환불/해지 push 누락) 새 다이빙 차단.
            // 2.2 (오너 추가 결정 2 #2): **물 밖일 때만.** 물 신호가 있으면 권한을 묻지 않는다 — 물속에서 누른 버튼이 켠 Ready는
            //   종전대로 '사용자가 켠 Ready'다(워터락 규칙 불변). 판정은 DiveStartEntitlementPolicy.
            guard DiveStartEntitlementPolicy.permits(.actionButtonOrIntent, waterSignal: launcherWaterSignal,
                                                     entitled: connectivity.effectiveIsPro) else {
                diveLog("⚡ Action Button: Pro subscription required (dry-land start)")
                showProRequiredHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showProRequiredHint = false }
                return
            }
            // (다이브뷰가 떠 있는 경우는 핸들러 맨 앞에서 이미 반환했다 — v2.2 §14.)
            // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치(Series 10/11 등 수심계 6 m 한계)에서는 액션 버튼·Siri·단축어가
            //   스쿠버 Ready를 무장하지 않는다. 다이브 화면도 띄우지 않는다 — 런처의 설명 카드가 남아 이유를 말한다.
            guard scubaStartAllowed else {
                diveLog("⚡ Action Button/intent: scuba not offered on this watch (\(depthCapability.rawValue)) — hint only")
                showScubaUnavailableHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showScubaUnavailableHint = false }
                return
            }
            // v4.0.9: Action Button도 Start SCUBA 카드와 동일하게 Ready Mode 자동 진입 + 시스템 워터락 활성화.
            // DiveMainView.onAppear가 LaunchInReadyMode 플래그를 감지해 enterReadyMode() 호출.
            // v2.0: 스쿠버 모드에서만 Ready 플래그를 켠다 — 프리다이브 모드는 플래그 없이 진입만
            //   (프리다이브 시작 화면이 뜨고, DiveMainView onAppear가 모드 무관 잔류 플래그를 소거·무시).
            if effectiveDiveMode == .scuba {
                UserDefaults.standard.set(true, forKey: "LaunchInReadyMode")
            }
            showDiveMainView = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .DiveStateChanged)) { notification in
            if let isDiving = notification.userInfo?["isDiving"] as? Bool, !isDiving {
                // P1-2 재검증: 8초 자동 복귀 폐지(Release 공용) — 요약의 명시적 Done이
                //   .ExitDiveView를 보내 복귀한다(요약은 읽을 때까지 유지). 여기서는 로그 갱신만.
                diveLogStore.loadLastDive()
            }
        }
        // v5 r (2026-05-29): Ready 취소/타임아웃 시 카드 메뉴로 즉시 복귀 (입수 없이 진입한 다이브뷰 갇힘 방지)
        //   v2.1 (2026-09-23): Ready가 끝날 때 물속이면 DiveMainView가 이 알림을 보내지 않는다(endReadyMode —
        //   v2.1 2026-09-25부터 원인별: 크라운 해제·취소 버튼은 OS 잠금이 다시 걸렸을 때만, 시간 초과는 잠김·물 접촉이면 남는다).
        //   idle 계기의 수동 탈출구(‹)도 물 접촉 중에는 숨는다(IdleDiveViewExit). 여기 규칙은 불변.
        .onReceive(NotificationCenter.default.publisher(for: .ExitDiveView)) { _ in
            if !settingsManager.isDivingActive {
                showDiveMainView = false
                // v2.1.1 (2026-09-25): 잠긴 채 닫혔다면 그 잠금은 앱이 남긴 것이다 — 풀린 것을 볼 때까지 잠금만으로 다시 띄우지
                //   않는다(UnderwaterAutoMount.lockSignal). 스쿠버 종료 경로(Done·‹·Ready 해제)는 모두 풀린 뒤라 여기 해당하지 않는다.
                #if os(watchOS)
                if WKInterfaceDevice.current().isWaterLockEnabled {
                    lockOnlyMountSuppressed = true
                }
                #endif
            }
        }
        // v2.1 (2026-09-23, 오너 결정 '물속 자동실행'): 물속에서 앱이 살아나면 카드 메뉴가 아니라 다이브 화면을 띄운다.
        //   판정·근거는 UnderwaterAutoMount. 다이브를 시작하지는 않는다 — idle FSM이 하강을 보고 평소대로 시작한다.
        .onChange(of: scenePhase) { _, phase in
            // v2.1.1 (리뷰 반영): 앱이 앞에서 내려가면(워치 페이스 등) 억제를 푼다 — 그동안의 해제는 앱이 볼 수 없어, 억제가 남으면
            //   다음 물속 자동 실행을 막는다. 손목을 내렸다 드는 반복(inactive ↔ active)에서는 유지된다.
            if phase == .background { lockOnlyMountSuppressed = false }
            if phase == .active { mountDiveViewIfUnderwater(reason: "foreground") }
        }
        .onReceive(NotificationCenter.default.publisher(for: .WaterSubmersionDidBegin)) { _ in
            mountDiveViewIfUnderwater(reason: "submersion", submerged: true)
        }
    }

    /// 물속 신호가 있으면 다이브 화면을 마운트한다(인증·온보딩·기기 게이트는 기존 진입점과 동일 — UnderwaterAutoMount 주석).
    ///   2.2 (오너 추가 결정 2 #2): 유료 권한은 묻지 않는다 — DiveStartEntitlementPolicy.
    private func mountDiveViewIfUnderwater(reason: String, submerged: Bool = false) {
        #if os(watchOS)
        let waterLockOn = WKInterfaceDevice.current().isWaterLockEnabled
        #else
        let waterLockOn = false
        #endif
        // v2.1.1 (2026-09-25): 다이브 화면이 잠긴 채 닫힌 뒤의 잠금은 물 신호가 아니다 — 한 번 풀릴 때까지.
        let lock = UnderwaterAutoMount.lockSignal(waterLockOn: waterLockOn, suppressedSinceExit: lockOnlyMountSuppressed)
        lockOnlyMountSuppressed = lock.stillSuppressed
        guard UnderwaterAutoMount.shouldMountDiveView(
            waterLockOn: lock.counts,
            submerged: submerged,
            authorized: isAuthorized,
            onboarded: settingsManager.hasCompletedOnboarding,
            // 2.2 (오너 추가 결정 2 #2, 2026-09-27 — 오너가 명시 승인한 동결 예외): 권한 입력만 바꾼다. 물속 마운트는 유료 권한을
            //   요구하지 않는다 — 권한이 없는 워치가 물속에서 깨어나도 런처가 아니라 계기와 경보다. 판정 함수·물 신호·잠금 억제는 그대로.
            isPro: DiveStartEntitlementPolicy.permits(.underwaterAutoMount, waterSignal: lock.counts || submerged,
                                                      entitled: connectivity.effectiveIsPro),
            diveViewShowing: showDiveMainView,
            sessionActive: settingsManager.isDivingActive,
            recoverableSession: hasRecoverableDiveSession) else { return }
        // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치에서는 물속 신호로 스쿠버 계기(40 m 눈금·Ready)를 띄우지 않는다 —
        //   6 m 아래 수심이 오지 않는 계기다. 프리다이빙 모드의 마운트는 그대로다. 게이트·잠금 억제 판정(위)은 바꾸지 않는다.
        guard scubaStartAllowed else {
            diveLog("🌊 Underwater (\(reason)) — scuba not offered on this watch (\(depthCapability.rawValue)); launcher stays")
            return
        }
        diveLog("🌊 Underwater (\(reason)) — mounting dive screen instead of the launcher")
        // v2.1.1 (2026-09-25, 최종 점검 HIGH): 스쿠버는 Ready를 무장한다 — 액션 버튼·START 카드와 같은 플래그, 같은 소비 경로
        //   (DiveMainView.onAppear → enterReadyMode). idle FSM은 하강 속도를 요구해 느린 하강·6 m 아래에서 다이브를 시작하지 못했다.
        if UnderwaterAutoMount.mountRequestsReady(isScuba: effectiveDiveMode == .scuba) {
            UserDefaults.standard.set(true, forKey: "LaunchInReadyMode")
            // 리뷰 반영: 이 Ready는 앱이 켠 것이다 — 물 접촉 중의 해제·취소가 Ready를 끝내지 않게 경위를 넘긴다.
            UnderwaterAutoMount.pendingUnderwaterReadyArm = true
        }
        showDiveMainView = true
    }

    // MARK: - Main Card Navigation (Oceanic+ Style)

    // v5 r (2026-06): 런처 카드 토큰화 — 매직넘버(22pt 라운드/110pt 높이) 제거.
    //   Start 카드는 크게 유지(다이버 시인성), 메뉴 행은 통일된 컴팩트 카드 스타일.
    /// Start-dive 주카드 높이 — 메뉴 진입점 중 가장 큰 시각 비중.
    private let primaryCardHeight: CGFloat = 110
    /// 메뉴 행(로그북/설정) 카드 라운드 — 디자인 토큰(v5CardRadius=10) 기반.
    private let menuCardRadius: CGFloat = DiveSpacing.v5CardRadius
    /// Start 주카드 라운드 — 큰 카드에 비례하는 조금 더 큰 라운드.
    private let primaryCardRadius: CGFloat = 18

    /// v4.0.8 (audit fix U7+U1): 작은 안내 toast 배너 (3초 자동 사라짐).
    private func hintBanner(text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                // v5 craft: 경고(오렌지/앰버) 채움 위에는 흰 글자가 대비 최악(AA 미달) —
                //   검은 글자가 오렌지 위에서 대비를 크게 확보(표준 경고 배너 규칙).
                .foregroundColor(.black)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.black)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    private var mainCardNavigation: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: DiveSpacing.sm) {
                    // ── App Title (Oceanic+ style) ──
                    HStack {
                        // v5 craft: 브랜드 헤더는 하위 메뉴 행(18pt) 위 계층이어야 하므로 20pt로 승격
                        //   (헤더가 종속 내비 행보다 작아 계층이 뒤집혀 있던 문제 수정).
                        // Phase 6 (D-1): VNext에선 rounded 폐기(슬레이트 타이포) — flag OFF는 기존 유지.
                        Text("DiveCore")
                            .font(UIRenewal.phase4WatchRenderer
                                  ? .system(size: 20, weight: .bold)
                                  : .system(size: 20, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .tracking(0.3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer()
                    }
                    .padding(.horizontal, DiveSpacing.sm)
                    .padding(.top, DiveSpacing.xxs)

                    // ── Cards ──
                    // 주카드(Start)는 크게, 메뉴 행(로그북/설정)은 통일된 컴팩트 카드.
                    noFlyStrip
                    startDiveCard
                    logbookCard
                    settingsCard
                }
                .padding(.horizontal, DiveSpacing.xs)
                .padding(.bottom, DiveSpacing.lg)
            }
            // Phase 6 (D-1): 런처 배경 슬레이트(Abyss) — flag OFF는 기존 순흑.
            .background(UIRenewal.phase4WatchRenderer ? SlateColors.bg : Color.black)
        }
        // v1.1.7 (2026-08): 최초 실행 권한 사전 허용 시트 — 런처가 그려진 직후(0.8s) 미결정 권한이 있고 워터락이
        //   꺼져 있으면 1회 제안. 비차단: 닫을 수 있고, 다이브 진입(카드/Action Button)은 시트와 무관하게 동작한다.
        //   Ready 모드는 진입 즉시 워터락이라 그 시점의 시스템 권한 시트는 젖은 손으로 허용하기 어려웠던 문제의 해결.
        .sheet(isPresented: $showPermissionPrimer, onDismiss: {
            // v1.1.7 (감사 P1): 시트가 '사용자 응답 없이' 철거되는 두 경로 — 워터락 자동 닫힘, 그리고
            //   Action Button/Start 카드로 다이브 화면이 마운트되며 런처(시트 부모)가 사라지는 경우 —
            //   에서는 응답으로 기록하지 않는다(1회 기회 소진 방지). 버튼 응답은 시트 내부에서 이미
            //   hasCompleted를 직접 기록하므로, 여기서는 명시적 X/스와이프 닫기('나중에' 취급)만 기록.
            if !permissionPrimerClosedByWaterLock && !showDiveMainView && !settingsManager.isDivingActive {
                PermissionPrimer.hasCompleted = true
            }
            permissionPrimerClosedByWaterLock = false
        }) {
            WatchPermissionPrimerView(enableHealthKit: settingsManager.settings.enableHealthKit) { reason in
                permissionPrimerClosedByWaterLock = (reason == .waterLock)
                showPermissionPrimer = false
            }
        }
        .onAppear {
            maybePresentPermissionPrimer()
        }
        // v1.1.7 (감사 P2): 워터락 자동 닫힘 후에는 런처가 언마운트되지 않아 onAppear가 다시 오지 않는다 —
        //   앱 재활성(손목 올림/포그라운드) 시에도 동일 가드로 재제안한다(응답 완료 후에는 shouldPresent가 false).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { maybePresentPermissionPrimer() }
        }
    }

    /// 최초 실행 권한 시트 제안 — 런처 표시·비다이빙·워터락 OFF·미결정 권한 존재·미응답일 때만(1회성 가드는 shouldPresent).
    private func maybePresentPermissionPrimer() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard !showDiveMainView, !settingsManager.isDivingActive, !showPermissionPrimer else { return }
            if PermissionPrimer.shouldPresent(enableHealthKit: settingsManager.settings.enableHealthKit) {
                diveLog("🔐 PermissionPrimer: presenting first-run permission sheet")
                showPermissionPrimer = true
            }
        }
    }

    // MARK: - Start Dive Card

    /// v2.0 (게이트 초크포인트 정합): DiveMainView.effectiveDiveMode와 동일 규칙 —
    /// 출시 게이트 OFF면 저장된 diveMode가 .freedive여도 .scuba로 강등해 라우팅한다.
    /// (WatchSettingsManager의 클램프가 1차 방어지만, 라우팅 분기도 단일 규칙을 따라야
    ///  게이트-바이패스 표면이 남지 않는다.)
    private var effectiveDiveMode: DiveMode {
        FreediveThresholds.freediveEnabled ? settingsManager.settings.diveMode : .scuba
    }

    @ViewBuilder
    private var startDiveCard: some View {
        // 2.2 (오너 결정 §15): 스쿠버 모드인데 이 워치가 스쿠버를 제공하지 않으면 START 대신 '불가' 카드 — 누르면 이유를 본다.
        if scubaStartAllowed {
            availableStartDiveCard
        } else {
            scubaUnavailableCard
        }
    }

    /// 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치의 런처 주카드. 모드 색 채움 없이 중립 카드(시작할 수 없다),
    ///   'SCUBA' + 'Apple Watch Ultra 필요' 두 줄. 탭하면 ScubaUnavailableView(이유 · 프리다이빙 전환). 폭은
    ///   LauncherLayout.unavailableCardTextWidth이고 WatchDepthCapabilityTests가 14개 로케일을 워치 런타임 UIFont로 잰다.
    private var scubaUnavailableCard: some View {
        Button {
            showScubaUnavailable = true
        } label: {
            HStack(alignment: .center, spacing: LauncherLayout.unavailableCardSpacing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SCUBA")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .tracking(0.5)
                        .lineLimit(1)
                    Text("device.scuba_unavailable.card".localized)
                        .font(.system(size: LauncherLayout.unavailableCardSubtitleSize, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(LauncherLayout.unavailableCardSubtitleLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .frame(width: LauncherLayout.unavailableCardIconWidth)
            }
            .padding(.horizontal, LauncherLayout.unavailableCardHorizontalPadding)
            .frame(maxWidth: .infinity, minHeight: primaryCardHeight, alignment: .leading)
            .background(DiveColors.v5Card)
            .clipShape(RoundedRectangle(cornerRadius: primaryCardRadius))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("device.scuba_unavailable.title".localized))
        .accessibilityHint(Text("device.scuba_unavailable.card".localized))
    }

    private var availableStartDiveCard: some View {
        // v1.2: 모드 인식형 — 아이폰/워치 설정의 diveMode에 따라 SCUBA/FREEDIVE 시작.
        let freedive = effectiveDiveMode == .freedive
        let modeText = freedive ? "FREEDIVE" : "SCUBA"
        // v5 craft: 모드 색을 하드코드 RGB가 아니라 단일 소스(DiveMode.primaryColor)에서 —
        //   런처·워터락·설정과 동일한 모드 아이덴티티(스쿠버 블루/프리다이브 오렌지)로 통일.
        let cardColor = (freedive ? DiveMode.freedive : DiveMode.scuba).primaryColor
        let cardIcon = freedive ? "wind" : "water.waves"

        return Button(action: {
            // v1.2 (2026-06 실사용 잔여): 만료 read-only — 구독 게이트는 '새 다이빙 시작'에만 적용.
            //   (루트 게이트에서 Pro 검사 제거 — effectiveAuthorized 주석 참조. 진행 중 다이빙은 영향 없음.)
            // watch-sub-cache-expiry: 만료시각 지난 stale Pro는 effectiveIsPro=false → 새 다이빙 차단.
            // 2.2 (오너 추가 결정 2 #2): START 카드는 물 밖에서 사용자가 새 다이빙을 여는 유료 경로다 — DiveStartEntitlementPolicy.
            guard DiveStartEntitlementPolicy.permits(.launcherStartCard, waterSignal: launcherWaterSignal,
                                                     entitled: connectivity.effectiveIsPro) else {
                diveLog("🔒 Start card: Pro subscription required")
                showProRequiredHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showProRequiredHint = false }
                return
            }
            // 스쿠버: Ready Mode 자동 진입(워터락 ON + "Press Action Button" 안내).
            // 프리다이브: 대기 단계 없이 수면에서 즉시 세션 시작 — DiveMainView.onAppear가 처리.
            if !freedive {
                UserDefaults.standard.set(true, forKey: "LaunchInReadyMode")
            }
            showDiveMainView = true
        }) {
            ZStack(alignment: .bottomLeading) {
                // v5 r (2026-06): 장식용 3-stop 그라데이션 → 단색(플랫) 채움.
                //   다이버 시인성을 위해 선명한 다이브 아이덴티티 색(모드 컬러)은 그대로 유지.
                RoundedRectangle(cornerRadius: primaryCardRadius)
                    .fill(cardColor)

                // Icon top-right
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: cardIcon)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundColor(.white.opacity(0.30))
                            .padding(.top, DiveSpacing.md)
                            .padding(.trailing, DiveSpacing.md)
                    }
                    Spacer()
                }

                // Text bottom-left
                VStack(alignment: .leading, spacing: 1) {
                    Spacer()
                    Text("common.start".localized)
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(modeText)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .tracking(0.5)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    // 프리다이브: 종목(Depth/STA/DYN) 표기 — "지금 어떤 종목인지"가 더 중요
                    if freedive {
                        Text(settingsManager.settings.freediveDiscipline.localizedName)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(.leading, DiveSpacing.md)
                .padding(.bottom, DiveSpacing.sm)
            }
            .frame(maxWidth: .infinity)
            .frame(height: primaryCardHeight)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("a11y.start_dive".localized))
        .accessibilityHint(Text("a11y.start_dive_hint".localized))
    }

    // MARK: - Logbook Card

    @Query(sort: \DiveLogRecord.date, order: .reverse) private var diveLogs: [DiveLogRecord]

    private var logbookCard: some View {
        // v1.2 (2026-06 실사용 잔여): 만료 read-only — 로그북 '열람'은 구독 없이 가능, 내부 '다이빙 시작' 액션만 Pro 가드.
        NavigationLink(destination: WatchLogbookView(onStartDive: {
            // watch-sub-cache-expiry: 로그북에서 다이빙 시작도 만료시각 인식(effectiveIsPro).
            // 2.2 (오너 추가 결정 2 #2): 로그북 시작도 물 밖 유료 경로다 — DiveStartEntitlementPolicy.
            guard DiveStartEntitlementPolicy.permits(.logbookStart, waterSignal: launcherWaterSignal,
                                                     entitled: connectivity.effectiveIsPro) else {
                diveLog("🔒 Logbook start: Pro subscription required")
                showProRequiredHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showProRequiredHint = false }
                return
            }
            // 2.2 (오너 결정 §15): 로그북의 다이빙 시작도 같은 수심 능력 게이트를 거친다(스쿠버 idle 계기로 들어가는 경로).
            guard scubaStartAllowed else {
                diveLog("🔒 Logbook start: scuba not offered on this watch (\(depthCapability.rawValue))")
                showScubaUnavailableHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { showScubaUnavailableHint = false }
                return
            }
            showDiveMainView = true
        })) {
            menuRow(
                icon: "book.fill",
                // v1.1.5 (2026-07): 하드코딩 영어 → 기존 로컬라이즈 키. "1 dives" 복수형 버그도 one/other로 수정.
                title: "logbook.title".localized,
                subtitle: diveLogs.isEmpty ? nil : AnyView(
                    Text(diveLogs.count == 1
                         ? "logbook.dive_count_one".localized
                         : String(format: "logbook.dive_count_other".localized, diveLogs.count))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("a11y.logbook".localized))
        .accessibilityHint(Text("a11y.logbook_hint".localized))
    }

    // MARK: - No-Fly Strip
    //
    // v2.0 (2026-09, 사용성 감사): 비행금지 잔여시간은 DiveMainView 안에만 있었다. 요약에서 Done을
    //   누르면 그 뷰가 내려가고, 런처에는 이 숫자가 없어 **다시 볼 방법이 없었다** — 다이빙이 끝난
    //   뒤에야 의미가 생기는 값인데 정작 그때 사라진다. 비행 여부를 판단하는 순간 폰은 드라이백 안이다.
    //   런처 첫 화면에 남은 시간이 있을 때만 얇은 줄로 띄운다(없으면 아무것도 그리지 않는다).
    ///   값은 분 단위로만 갱신한다 — 시간 단위 카운트다운이라 1분 주기면 충분하고,
    ///   런처에 초당 재렌더를 얹지 않는다.
    @ViewBuilder private var noFlyStrip: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            noFlyStripBody(now: context.date)
        }
    }

    @ViewBuilder private func noFlyStripBody(now: Date) -> some View {
        let remaining = DiveSessionStore.noFlyUntilTimestamp - now.timeIntervalSince1970
        if remaining > 0 {
            // v2.1 (2026-09-22, 전체 점검): 라벨과 남은 시간을 **두 줄**로 쌓는다. 한 줄 HStack은 두 글자에
            //   ~136pt만 남겨 de/es/fr/it/nl/pl/pt-BR/ru/tr 9개 로케일에서 라벨이나 **카운트다운 자체**가 '…'로 잘렸다
            //   (pl 'CZAS BEZ LOTU' + '23godz. 59min' 184pt). 요약을 닫은 뒤 비행금지 시간을 볼 수 있는 유일한 곳이다.
            //   값은 fixedSize — 절대 줄지도 잘리지도 않는다. 폭은 LauncherLayout이 정하고 테스트가 14개 로케일을 잰다.
            HStack(spacing: LauncherLayout.noFlySpacing) {
                Image(systemName: "airplane.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(DiveColors.figmaYellow)
                    .frame(width: LauncherLayout.noFlyIconWidth)
                VStack(alignment: .leading, spacing: 1) {
                    Text("label.no_fly_time".localized)
                        .font(.system(size: LauncherLayout.noFlyLabelSize, weight: .heavy))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(noFlyShortText(remaining))
                        .font(.system(size: LauncherLayout.noFlyValueSize, weight: .bold, design: .monospaced))
                        .foregroundColor(DiveColors.figmaYellow)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, LauncherLayout.noFlyHorizontalPadding)
            .padding(.vertical, DiveSpacing.sm)
            .frame(maxWidth: .infinity)
            .background(DiveColors.figmaYellow.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(DiveColors.figmaYellow.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("label.no_fly_time".localized))
            .accessibilityValue(Text(noFlyShortText(remaining)))
        }
    }

    /// 남은 비행금지 시간 — 1시간 이상은 "12시간 30분", 그 미만은 "45분"(로케일 표기).
    ///
    /// v2.0 (2026-09, 전체 감사): 종전에는 "\(h)h \(m)m"으로 **하드코딩된 영어**였다. 두 문제가 있었다 —
    ///   (1) 14개 로케일 전부가 영어 단위를 봤고,
    ///   (2) 분을 'm'으로 적었다. 이 앱에서 'm'은 미터다(CLAUDE.md: unit.minute는 SI 표기 "min"이며
    ///       절대 "m"이 아니다 — 로그 히어로 카드에서 수심과 시간이 나란히 놓이기 때문에 생긴 규칙).
    ///       런처의 비행금지 카드는 "12h 30m"처럼 읽혀 수심으로 오독될 여지가 있었다.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 분을 **내림**해, 창이 열려 있는 마지막 60초 동안 '0min'을 찍고
    ///   평소에도 다이브 화면의 SURFACE(분 올림)보다 1분 적게 보였다. 같은 값을 두 화면이 다르게 말하지 않게
    ///   V5SurfaceModeView.formatNoFlyRemaining(남은 시간이 있으면 0으로 보이지 않는 보수 방향) 하나로 통일한다.
    private func noFlyShortText(_ seconds: TimeInterval) -> String {
        LauncherLayout.noFlyText(remainingSeconds: seconds)
    }

    // MARK: - Settings Card

    private var settingsCard: some View {
        NavigationLink(destination: WatchSettingsView()) {
            menuRow(
                icon: "gearshape.fill",
                title: "settings.title".localized,   // v1.1.5 (2026-07): 하드코딩 영어 → 기존 로컬라이즈 키
                subtitle: AnyView(settingsSummaryText)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("a11y.settings".localized))
    }

    private var settingsSummaryText: some View {
        let mode = effectiveDiveMode   // v2.0: 게이트 초크포인트 경유(직접 diveMode 분기 제거)
        // v1.2 (2026-06 정밀): gfLow/gfHigh는 0..1 분수라 ×100 없이 Int 캐스트하면 항상 "GF 0/0".
        //   인디다이브 헤더·iPhone 설정과 동일한 정식 헬퍼(gfDisplayString = Int(gfLow*100)/Int(gfHigh*100)) 사용.
        let parts = LauncherLayout.settingsSummaryParts(
            mode: mode,
            discipline: settingsManager.settings.freediveDiscipline,
            tankType: settingsManager.tankConfig.tankType,
            oxygenPercent: settingsManager.tankConfig.oxygenPercent,
            gfDisplay: settingsManager.settings.conservativeLevel.gfDisplayString)

        // v2.1 (2026-09-22, 전체 점검): 한 줄 + 0.7배 축소는 보장이 아니었다 — DNF는 영어를 포함한 12개 로케일,
        //   de/fr은 스쿠버 요약('Plongée bouteille · EAN32 · GF 40/85')까지 꼬리가 '…'로 잘렸고, 잘린 꼬리가 바로
        //   다이버가 확인하려는 가스·GF·종목이었다. 0.7배는 7.7pt라 8pt 하한 아래이기도 했다.
        //   축소를 없애고 두 줄까지 감싼다(폭·줄 수는 테스트가 14개 로케일로 잰다).
        return Text(parts.filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.system(size: LauncherLayout.menuRowSubtitleSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundColor(DiveColors.v5LabelGray)
            .lineLimit(LauncherLayout.menuRowSubtitleLines)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Menu Row (unified card style for logbook / settings)

    /// v5 r (2026-06): 로그북/설정 등 보조 메뉴 행 — 통일된 네이티브 카드 스타일.
    ///   토큰 기반 라운드(v5CardRadius)·간격, 단일 chevron 어포던스, v5Card 배경.
    ///   아이콘+제목+서브타이틀을 한 줄 높이의 컴팩트 행으로 — 49mm에서 텍스트 잘림 방지.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 텍스트 열과 chevron 사이의 `Spacer(minLength: 4)`는 HStack 간격 12를
    ///   양쪽에 한 번씩 더 먹어 28pt를 쓰고 있었다 — 텍스트 열이 ~95pt뿐이라 es 'Cuaderno de buceo'와
    ///   설정 요약이 잘렸다. Spacer를 없애고 텍스트 열이 남는 폭을 전부 갖게 한다(LauncherLayout — 119pt).
    private func menuRow(icon: String, title: String, subtitle: AnyView?) -> some View {
        HStack(spacing: LauncherLayout.menuRowSpacing) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(DiveColors.labelSecondary)
                .frame(width: LauncherLayout.menuRowIconWidth)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: LauncherLayout.menuRowTitleSize, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let subtitle = subtitle {
                    subtitle
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 단일 chevron 어포던스 — 네비게이션 진입 표시.
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DiveColors.v5LabelGray)
                .frame(width: LauncherLayout.menuRowChevronWidth)
        }
        .padding(.horizontal, LauncherLayout.menuRowHorizontalPadding)
        .padding(.vertical, DiveSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DiveColors.v5Card)
        .clipShape(RoundedRectangle(cornerRadius: menuCardRadius))
    }
}

// MARK: - Launcher layout contract

/// v2.1 (2026-09-22, 전체 점검): 런처 메뉴 행·비행금지 줄의 **폭 계약**과 문구 규칙.
///
/// 폭을 뷰 안의 매직넘버로 두면 "잘리지 않는다"를 검증할 방법이 없다 — 여기 숫자를 뷰와 테스트
/// (Audit21W4watchlauncherlogbookTests)가 같이 읽고, 테스트는 워치 런타임 UIFont로 14개 로케일을 잰다.
///
/// 카드 폭 193pt = 49mm Ultra 캔버스 205pt − ScrollView 좌우 패딩 4pt×2 − 시스템 여백 2pt×2
///   (screenshots/ux-audit/watch-launcher-fd3.png에서 카드가 x 6..199pt로 측정됨).
enum LauncherLayout {
    static let cardWidth: CGFloat = 193

    // 메뉴 행(로그북/설정)
    static let menuRowHorizontalPadding: CGFloat = 10
    static let menuRowSpacing: CGFloat = 10
    static let menuRowIconWidth: CGFloat = 26
    static let menuRowChevronWidth: CGFloat = 8
    static let menuRowTitleSize: CGFloat = 18
    static let menuRowSubtitleSize: CGFloat = 11
    static let menuRowSubtitleLines = 2
    /// 제목·요약이 쓰는 텍스트 열 — Spacer 없이 아이콘·chevron과 간격만 뺀다(= 119pt).
    static var menuRowTextColumnWidth: CGFloat {
        cardWidth - 2 * menuRowHorizontalPadding - menuRowIconWidth - 2 * menuRowSpacing - menuRowChevronWidth
    }

    // 비행금지 줄 — 라벨 위, 남은 시간 아래(두 줄).
    static let noFlyHorizontalPadding: CGFloat = DiveSpacing.md
    static let noFlyIconWidth: CGFloat = 16
    static let noFlySpacing: CGFloat = 6
    static let noFlyLabelSize: CGFloat = 11
    static let noFlyValueSize: CGFloat = 15
    /// 라벨·값이 각자 한 줄로 쓰는 폭(= 147pt).
    static var noFlyTextColumnWidth: CGFloat {
        cardWidth - 2 * noFlyHorizontalPadding - noFlyIconWidth - noFlySpacing
    }

    // 2.2 (오너 결정 §15): 스쿠버 불가 카드 — 가로 패딩 12, 정보 아이콘 18, 간격 8. 부제는 두 줄까지(축소 없음).
    static let unavailableCardHorizontalPadding: CGFloat = 12
    static let unavailableCardIconWidth: CGFloat = 18
    static let unavailableCardSpacing: CGFloat = 8
    static let unavailableCardSubtitleSize: CGFloat = 12
    static let unavailableCardSubtitleLines = 2
    /// 부제가 쓰는 텍스트 열(= 143pt).
    static var unavailableCardTextWidth: CGFloat {
        cardWidth - 2 * unavailableCardHorizontalPadding - unavailableCardIconWidth - unavailableCardSpacing
    }

    /// 남은 비행금지 시간 문구 — 다이브 화면 SURFACE와 **같은 함수**(분 올림, 0으로 보이지 않음).
    static func noFlyText(remainingSeconds: TimeInterval) -> String {
        V5SurfaceModeView.formatNoFlyRemaining(Int(max(0, remainingSeconds).rounded(.up)))
    }

    /// 설정 카드 요약 — 스쿠버는 '모드 · 가스 · GF', 프리다이브는 '모드 · 종목'.
    ///
    /// 종목은 로그 태그(STA/DYN/DNF)로 적는다 — 'Dynamic No-Fins (DNF)' 같은 풀네임은 괄호 속 코드와 같은 뜻을
    ///   두 번 말하면서 요약을 두 줄 밖으로 밀었다. 수심 종목은 코드(CWT/CWTB/FIM)가 설정 하나로 정해지지 않아
    ///   로컬라이즈된 'Depth'를 그대로 쓴다. 공기는 'Air' 하드코딩 대신 gas.air(Luft/Воздух/공기…).
    static func settingsSummaryParts(mode: DiveMode,
                                     discipline: FreediveDiscipline,
                                     tankType: TankConfig.TankType,
                                     oxygenPercent: Int,
                                     gfDisplay: String) -> [String] {
        if mode == .freedive {
            let disciplineText = discipline == .depth
                ? discipline.localizedName
                : discipline.logTag(depthStyle: .cwt)
            return [mode.localizedName, disciplineText]
        }
        let gasText = tankType == .nitrox ? "EAN\(oxygenPercent)" : TankConfig.TankType.air.localizedName
        return [mode.localizedName, gasText, "GF \(gfDisplay)"]
    }
}
