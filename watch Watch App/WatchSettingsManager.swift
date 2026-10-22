import Foundation
import Combine
#if os(watchOS)
import WatchConnectivity
#endif

// MARK: - Watch 앱 전용 설정 관리자

class WatchSettingsManager: ObservableObject {
    static let shared = WatchSettingsManager()
    
    @Published var settings: AppSettings {
        didSet {
            saveSettings()
            syncToiPhone()
        }
    }
    
    @Published var tankConfig: TankConfig {
        didSet {
            saveTankConfig()
            syncTankToiPhone()
        }
    }
    
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedOnboarding, forKey: onboardingKey)
        }
    }

    /// 디버그(시뮬레이션) 모드 — 설정에서 ON/OFF
    @Published var debugModeEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(debugModeEnabled, forKey: debugModeKey)
        }
    }

    // MARK: - Watch Display Config (다이빙 화면 커스터마이제이션)

    /// 현재 활성 디스플레이 설정 (렌더링에 사용)
    @Published var activeDisplayConfig: WatchDisplayConfig = .default

    /// 다이빙 중 수신된 설정 변경 큐 (다이빙 종료 시 적용)
    @Published var pendingDisplayConfig: WatchDisplayConfig? = nil

    /// v1.1.4 (2026-07, 안전 리뷰): 다이빙/Ready 중 iPhone에서 온 탱크 설정 대기열. 예전엔 그냥 드롭돼
    ///   ("세션 후 반영" 주석과 달리) Ready 중 바꾼 Nitrox O₂%가 다음 다이브에 반영되지 않았다(오해→위험).
    ///   디스플레이 설정 pending 패턴을 미러 — 다이브 시작(performDiveStartInitialization) 또는 세션/Ready
    ///   종료 시 적용. 절대 다이브 '중간'에 가스를 바꾸지 않는다(보수: 중간 변경 없음 불변식 유지).
    // v1.1.4 (2026-07, 델타 감사 HIGH): pending 큐를 UserDefaults에 영속 — 신선도 스탬프는 '큐잉 시점'에
    //   기록되므로(WCM markPeerPayloadApplied), 큐가 RAM뿐이면 세션 중 수신분이 앱 사망으로 사라진 뒤
    //   relaunch context replay가 '자기 자신의 스탬프'에 stale-skip되어 그 변경(GF/가스 등)이 영구 유실됐다
    //   (폰은 성공 표시 — Nitrox→Air 변경 유실 시 과소경고 방향). didSet이 영속/소거를 자동 처리하고
    //   init이 재수화 → 앱 사망을 넘어 세션 종료/다음 다이브 시작에 정상 적용된다.
    @Published private(set) var pendingTankConfig: TankConfig? = nil {
        didSet { persistPendingQueue(pendingTankConfig, key: Self.pendingTankQueueKey) }
    }

    /// v1.1.4 (2026-07, 리뷰 P2): 다이빙/Ready 중 iPhone에서 온 '전체 설정' 대기열(pendingTankConfig 미러).
    ///   세션 중 수신 설정은 엔진 키(GF/ppO2/목표/수질/NDL조기경고 등)를 보존한 '부분 적용'만 되는데,
    ///   iPhone의 reachable 경로는 sendMessage 일회성(context 미갱신)이라 relaunch replay로 전체 적용받을
    ///   기회가 없어 보존 키가 세션 후에도 영영 반영되지 않을 수 있었다. 전체 payload를 큐잉해 세션/Ready
    ///   종료 시 적용한다(다이브 '중간' 적용은 절대 없음 — mid-dive-immutability 불변).
    @Published private(set) var pendingSettings: AppSettings? = nil {
        didSet { persistPendingQueue(pendingSettings, key: Self.pendingSettingsQueueKey) }
    }

    private static let pendingSettingsQueueKey = "WatchPendingPeerSettings"
    private static let pendingTankQueueKey = "WatchPendingPeerTankConfig"

    private func persistPendingQueue<T: Encodable>(_ value: T?, key: String) {
        if let value = value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// 다이빙 진행 중 여부 — 다이빙 중 레이아웃 변경 방지 + 온보딩 리셋/인증 전환 차단
    @Published private(set) var isDivingActive: Bool = false

    /// v1.2 (2026-06 정밀): SCUBA Ready/armed 진행 중 여부 — isDivingActive를 미러.
    ///   armed 상태에서 아이폰 설정 push(재접속 재전송 포함)가 diveMode/GF/탱크를 덮어쓰면
    ///   엔진 무장 스냅샷과 desync → mid-dive-immutability 위반. setReadyActive(_:)로만 갱신.
    @Published private(set) var isReadyActive: Bool = false

    private let settingsKey = "WatchAppSettings"
    private let tankKey = "WatchTankConfig"
    private let onboardingKey = "HasCompletedOnboarding"
    private let debugModeKey = "DebugModeEnabled"
    private let displayConfigKey = "WatchDisplayConfig"

    /// 피어(iPhone)로부터 수신 중인지 추적 — sync-back 무한 루프 방지
    private var isReceivingFromPeer: Bool = false
    
    /// 최초 실행 여부 (한 번이라도 설정이 저장되면 false)
    private static let hasLaunchedBeforeKey = "HasLaunchedBefore"

    init() {
        let hasLaunchedBefore = UserDefaults.standard.bool(forKey: Self.hasLaunchedBeforeKey)

        // v3.0: 스테일 플래그 정리 — 재부팅/재설치 후 이전 플래그가 영구 잔류하는 문제 방지
        // Action Button "LaunchInReadyMode"는 즉시 사용되지 않으면 의미 없음 → 앱 시작 시 항상 클리어
        // (원래 DiveMainView가 소비하지만, 온보딩 중이거나 앱 시작 직후 사라지지 않을 때 이전 값이 남음)
        UserDefaults.standard.removeObject(forKey: "LaunchInReadyMode")

        // v4.0.5 (May 6): 온보딩 정책 변경 — 메인 카드(DIVE CORE)가 충분히 단순한 진입점이 됨.
        //   이전: 4단계 온보딩 강제 (Welcome → Mode → Tank → Done) — 사용자가 재설치 시 "옛 UI가 뜬다"는 보고
        //   수정: 모든 사용자(신규/기존)에 대해 온보딩을 기본 true로 마이그레이션 (1회성)
        //         → 메인 카드로 바로 진입. 모드/탱크는 Settings에서 조정 가능.
        //         → 온보딩 코드는 유지 (Settings에서 reset 시 재진입 가능)
        let migratedKey = "OnboardingMigrationV4_0_5"
        let alreadyMigrated = UserDefaults.standard.bool(forKey: migratedKey)
        if !alreadyMigrated {
            UserDefaults.standard.set(true, forKey: onboardingKey)
            UserDefaults.standard.set(true, forKey: migratedKey)
        }

        // 온보딩 상태 복원
        // v1.1.4 (2026-07, 안전 수정): 온보딩은 더 이상 앱 진입을 '차단'하지 않으므로(WatchRootView 루트 게이트에서
        //   온보딩 분기 제거 — 물속 자동실행 시 다이버가 '환영합니다' 튜토리얼에 갇히던 버그) 항상 완료(true)로 둔다.
        //   → 첫 실행/재설치/미완료 잔여 상태 어디에서도 카드 메뉴/다이브로 즉시 진입. Action Button(.ForceDiveStart)
        //     게이트도 이 플래그가 true라 정상 발화. 안전 면책은 아이폰 SafetyDisclaimerView(차단형)가 커버,
        //     권한은 런처 PermissionPrimer 시트(v1.1.7, 1회 비차단)가 먼저 제안하고 다이브/Ready 시작(DiveMainView.onAppear)이
        //     안전망으로 요청, 튜토리얼은 설정에서 opt-in 재생.
        //   (v5 r의 '최초 실행 온보딩 표시' 정책 철회 — 근거는 WatchRootView 주석 참조.)
        self.hasCompletedOnboarding = true
        UserDefaults.standard.set(true, forKey: onboardingKey)
        #if !targetEnvironment(simulator)
        if !hasLaunchedBefore {
            // 최초 실행: iCloud 복원/개발 빌드 잔류 세션·조직압력 키 제거(온보딩 표시 여부와 무관하게 유지되던 정리).
            Self.purgeLegacySessionKeys()
        }
        #endif

        // 디버그 모드는 앱 재시작 시 항상 OFF (안전 — 실수로 켠 채 다이빙 방지)
        self.debugModeEnabled = false
        UserDefaults.standard.set(false, forKey: "DebugModeEnabled")

        // 설정 불러오기 — 최초 실행이면 기본값(Scuba + Air), 이후에는 저장된 설정 복원
        if hasLaunchedBefore,
           let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()  // 기본: Scuba 모드
        }

        // 탱크 설정 불러오기 — 최초 실행이면 기본값(Air 21%), 이후에는 저장된 설정 복원
        if hasLaunchedBefore,
           let data = UserDefaults.standard.data(forKey: tankKey),
           let decoded = try? JSONDecoder().decode(TankConfig.self, from: data) {
            self.tankConfig = decoded.validated()
        } else {
            self.tankConfig = TankConfig()  // 기본: Air, 21%, 12L, 200bar
        }

        // 최초 실행 플래그 저장
        if !hasLaunchedBefore {
            UserDefaults.standard.set(true, forKey: Self.hasLaunchedBeforeKey)
        }
        
        // 디스플레이 설정 불러오기
        if let data = UserDefaults.standard.data(forKey: displayConfigKey),
           let decoded = try? JSONDecoder().decode(WatchDisplayConfig.self, from: data) {
            self.activeDisplayConfig = decoded.validated()
        } else {
            self.activeDisplayConfig = WatchDisplayConfig.default.validated()
        }

        // v1.2 (2026-06 판정, 사용자 결정): 프리다이브 게이트 OFF면 기존 베타에서 프리다이브로
        //   저장돼 있던 사용자도 스쿠버로 강제 복귀(실수중 검증 전 노출 차단). 모든 stored 프로퍼티
        //   초기화 이후에 둬야 함(init 규칙) — settings.didSet이 저장까지 처리.
        if !FreediveThresholds.freediveEnabled && settings.diveMode == .freedive {
            settings.diveMode = .scuba
        }

        // v1.1.4 (2026-07, 델타 감사 HIGH): 영속된 pending 큐 재수화 — 세션 중 수신분이 앱 사망을
        //   넘어 살아남아, relaunch replay의 stale-skip과 무관하게 세션 종료/다음 다이브 시작에 적용된다.
        //   (init 내 대입은 didSet 미발화 — 영속값 그대로 유지, 이중 기록 없음.)
        if let data = UserDefaults.standard.data(forKey: Self.pendingSettingsQueueKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.pendingSettings = decoded
            diveLog("⚙️ Pending peer settings rehydrated from persistence (survived app death)")
        }
        if let data = UserDefaults.standard.data(forKey: Self.pendingTankQueueKey),
           let decoded = try? JSONDecoder().decode(TankConfig.self, from: data) {
            self.pendingTankConfig = decoded.validated()
            diveLog("⛽ Pending peer tank config rehydrated from persistence (survived app death)")
        }
        // 재수화 직후 즉시 드레인 예약 — 세션/Ready/복구 창이 아니면(재가드) 다음 틱에 적용되어,
        // 세션 전이가 다시 일어나지 않는 유휴 재실행에서도 큐가 갇히지 않는다.
        if pendingSettings != nil || pendingTankConfig != nil {
            schedulePendingFullApply()
        }

        // iPhone으로부터 설정 수신 리스너 등록
        setupNotificationObservers()

        // 다이빙 상태 변경 감지 (DiveMainView에서 발행)
        setupDiveStateObserver()
    }
    
    private func saveSettings() {
        if let encoded = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(encoded, forKey: settingsKey)
            diveLog("⚙️ Watch 설정 저장됨")
        }
    }
    
    private func saveTankConfig() {
        if let encoded = try? JSONEncoder().encode(tankConfig) {
            UserDefaults.standard.set(encoded, forKey: tankKey)
            diveLog("🫧 탱크 설정 저장됨")
        }
    }
    
    // iPhone으로 설정 전송 (피어로부터 수신 중이면 skip → 무한 루프 방지)
    private func syncToiPhone() {
        guard !isReceivingFromPeer else { return }
        #if os(watchOS)
        WatchConnectivityManager.shared.sendSettings(settings)
        diveLog("📤 설정을 iPhone으로 전송")
        #endif
    }

    // iPhone으로 탱크 설정 전송 (피어로부터 수신 중이면 skip → 무한 루프 방지)
    private func syncTankToiPhone() {
        guard !isReceivingFromPeer else { return }
        #if os(watchOS)
        WatchConnectivityManager.shared.sendTankConfig(tankConfig)
        diveLog("📤 탱크 설정을 iPhone으로 전송")
        #endif
    }
    
    // iPhone으로부터 설정 수신 처리
    private func setupNotificationObservers() {
        #if os(watchOS)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsReceived(_:)),
            name: .SettingsReceived,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTankConfigReceived(_:)),
            name: .TankConfigReceived,
            object: nil
        )
        #endif
    }
    
    #if os(watchOS)
    /// v1.1.4 (2026-07, 리뷰 P3): 수중 재부팅 복구 후보 창 판정 — WatchRootView.hasRecoverableDiveSession/
    ///   DiveSessionController stale 규칙(12h)을 미러. state 문자열만 보면 오래된 잔존 state(실제 복구 불가,
    ///   restoreFromPersistence가 어차피 거부)에도 설정/탱크 수신이 pending으로 밀려 idle 적용이 지연된다.
    private var isRecoveryCandidateWindow: Bool {
        let d = UserDefaults.standard
        let state = d.string(forKey: "diveSession.state") ?? "idle"
        guard state == "diving" || state == "surfacing" else { return false }
        let start = d.double(forKey: "diveSession.startTime")
        guard start > 0 else { return false }
        return Date().timeIntervalSince1970 - start <= 12 * 3600
    }

    /// v2.0 (리뷰 — 복구 직전 설정 경쟁): 프리다이브 '재개 후보' 창 판정.
    /// 기존 창(isRecoveryCandidateWindow)은 스쿠버 영속 상태만 봐서, 프리다이브 세션 재실행 직후
    /// 아직 재개가 마운트되기 전에 도착한 iPhone 설정 replay가 diveMode를 스쿠버로 되돌려
    /// 복구 세션을 무산시킬 수 있었다. 재개 판정의 단일 소스(loadResumableSession — idle 창 포함)를
    /// 그대로 사용해, 창 안에서는 엔진 입력(diveMode/종목/freedive 설정)을 보존하고 전체 payload는
    /// pendingSettings로 큐잉한다(세션 종료 후 적용 — 스쿠버 복구 창과 동일 계약).
    private var isFreediveResumeCandidateWindow: Bool {
        guard FreediveThresholds.freediveEnabled else { return false }
        return FreediveStateEngine.loadResumableSession() != nil
    }

    /// v2.0.1 (감사 3라운드): 라이브 다이브 계산이 설정·영속 상태를 **지금 쓰고 있는가** — 다이브(프리다이브 세션 포함)·
    ///   Ready·스쿠버 복구 후보·프리다이브 재개 후보 창. 원격 소거처럼 그 입력을 지우는 작업은 이 창에서 수행하지 않는다.
    var isSessionOrRecoveryWindowActive: Bool {
        isDivingActive || isReadyActive || isRecoveryCandidateWindow || isFreediveResumeCandidateWindow
    }

    /// v1.1.4 (델타 감사): main이면 즉시 동기 실행, 아니면 main으로 dispatch — WCM의 main-큐 post 경로에서
    ///   불필요한 추가 hop을 없애 '게이트/스탬프 → 적용' 사이의 인터리브 창을 제거한다.
    private func runOnMainSync(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    @objc private func handleSettingsReceived(_ notification: Notification) {
        if let receivedSettings = notification.object as? AppSettings {
            // v1.1.4 (2026-07, 델타 감사): 내부 재-dispatch 제거 — WCM은 항상 main 큐 블록에서 post하므로
            //   이 핸들러는 이미 main에서 동기 실행된다. 예전의 추가 async hop은 '게이트 통과+스탬프 기록'과
            //   '실제 적용' 사이에 한 틱 창을 만들어, 그 사이 로컬 편집/새 payload가 끼면 옛 값이 나중에
            //   적용되는 TOCTOU·역전 창이었다(감사 C1/L1). 비-main 게시 방어만 유지.
            runOnMainSync { [weak self] in
                guard let self = self else { return }
                // isReceivingFromPeer 플래그로 sync-back 무한 루프 방지
                self.isReceivingFromPeer = true
                // v1.2: 세션 진행 중에는 diveMode/freediveDiscipline을 아이폰 설정으로 덮어쓰지 않는다.
                //   mid-session에 모드/종목이 바뀌면 화면이 전환되고 진행 중 프리다이브 세션 데이터가 유실됨.
                // v1.2 (2026-06 정밀): SCUBA Ready/armed 중에도 동일하게 가드한다(ready-mode-settings-guard).
                //   armed 상태에서 아이폰 push(재접속 재전송 포함)가 diveMode/GF(conservativeLevel)를
                //   덮어쓰면 무장 엔진 스냅샷과 desync → NDL/감압이 불연속 점프(비보수). diving과 동일
                //   불변식 적용: 엔진 입력(diveMode/GF/freedive 종목·설정)을 보존하고 나머지(단위/표시 등)만 반영.
                //   GF는 mid-dive-immutability(CLAUDE.md: conservativeLevel은 !isDiving && !isReadyMode일 때만 적용)
                //   대상이므로 diving 케이스에서도 함께 보존(기존 누락 보강 — 다음 다이브 .onAppear에서 적용).
                // v1.1.4 (2026-07, 리뷰 P2 후속): 수중 재부팅 복구 후보 창에도 세션과 동일 가드 —
                //   재실행 직후 WC replay는 isDivingActive가 아직 false인 창을 타므로, 영속 세션 상태로
                //   복구 후보를 판정해 진행 중(복구 대기) 다이브의 GF/가스/모드가 즉시 덮이지 않게 한다
                //   (전체 payload는 pendingSettings로 큐잉 → 세션 종료 적용). 판정은 isRecoveryCandidateWindow
                //   (state + startTime + 12h stale — WatchRootView/DiveSessionController 규칙 미러).
                if self.isDivingActive || self.isReadyActive || self.isRecoveryCandidateWindow
                    || self.isFreediveResumeCandidateWindow {
                    var merged = receivedSettings
                    merged.diveMode = self.settings.diveMode
                    merged.freediveDiscipline = self.settings.freediveDiscipline
                    // 진행 중 세션의 엔진 스냅샷과 desync 방지 — 목표/알람 임계값도 보존.
                    merged.freediveSettings = self.settings.freediveSettings
                    // GF(보수도) 보존 — 조직 부하가 옛 GF로 누적된 상태에서 GF 교체 시 NDL/감압 불연속.
                    merged.conservativeLevel = self.settings.conservativeLevel
                    // v1.2 (2026-06 P0 regression fix): enableHealthKit도 mid-dive-immutable로 보존.
                    //   다이빙/Ready 중 아이폰이 enableHealthKit=false를 push하면(토글 OFF·stale full context)
                    //   onChange가 HK 깊이 쿼리를 진행 중 종료 → 수심이 CM ~6m 캡에 동결돼 deco/NDL이
                    //   과소보수(비안전)되던 P0 회귀. 6m 초과 깊이는 HK 워크아웃에서만 오므로 진행 중 토글
                    //   변경을 무시하고 세션 종료 후 다음 다이브에 반영(diveMode/GF와 동일 불변식).
                    merged.enableHealthKit = self.settings.enableHealthKit
                    // v1.1.4 (2026-07, 실사용 감사 MED): 엔진/알람 임계 입력을 전부 mid-dive-immutable로 확장.
                    //   기존 보존 목록에 ppO2/목표/최저수온/담수염수 키가 빠져 있어, 미드다이브에 도착한 stale
                    //   아이폰 push(재접속 context 재전송 포함)가 진행 중 다이브의 PPO2 경고 임계(ppO2Dive
                    //   1.4→1.6 등)·목표 알람·수온 알람·물 종류를 조용히 교체할 수 있었다(비보수 방향 가능).
                    //   전부 세션 종료 후 다음 다이브부터 반영(diveMode/GF와 동일 불변식).
                    merged.ppO2Dive = self.settings.ppO2Dive
                    merged.ppO2Deco = self.settings.ppO2Deco
                    merged.targetDepth = self.settings.targetDepth
                    merged.targetDiveTime = self.settings.targetDiveTime
                    merged.minTemperature = self.settings.minTemperature
                    merged.waterType = self.settings.waterType
                    // v1.1.4: NDL 조기 경고 임계도 엔진 공급(AlarmEngine CAUTION NDL 상한) — 함께 보존.
                    merged.decoTimeRemaining = self.settings.decoTimeRemaining
                    // v2.2 (cns 레인): CNS 80 % 햅틱 설정도 알람 입력 — 진행 중 다이브에는 바꾸지 않는다(다음 다이브부터).
                    merged.cnsCautionAlertEnabled = self.settings.cnsCautionAlertEnabled
                    self.settings = merged
                    // v1.1.4 (2026-07, 리뷰 P2): 보존으로 유실되는 엔진 키가 세션 후 반영되도록 전체 payload를
                    //   큐잉(applyPendingSettings가 세션/Ready 종료 시 적용). 여러 push 도착 시 최신이 승리.
                    self.pendingSettings = receivedSettings
                } else {
                    self.settings = receivedSettings
                    // v1.1.4 (델타 감사 후속): 더 새로운 idle 전체 적용이 이전 세션의 잔존 큐(영속 재수화분
                    //   포함)를 supersede — 남겨두면 이후 세션 종료 드레인이 '옛' payload로 되돌린다.
                    self.pendingSettings = nil
                }
                // v1.2 (2026-06 정밀): 프리다이브 게이트 OFF면 수신값을 .scuba로 clamp(영속 일관성).
                //   init 클램프(L137)는 앱 시작 1회뿐 — 런타임 iPhone push가 게이트를 뚫는 경로를 막는다.
                //   isReceivingFromPeer를 끄기 전에 수정해 sync-back 무한 루프를 일으키지 않게 한다.
                if !FreediveThresholds.freediveEnabled && self.settings.diveMode == .freedive {
                    self.settings.diveMode = .scuba
                }
                self.isReceivingFromPeer = false

                // 디스플레이 설정 적용 (다이빙 중이면 큐잉)
                self.applyDisplayConfig(receivedSettings.watchDisplayConfig)
                diveLog("✅ iPhone으로부터 설정 수신 및 적용")
            }
        }
    }

    @objc private func handleTankConfigReceived(_ notification: Notification) {
        if let receivedTankConfig = notification.object as? TankConfig {
            // v1.1.4 (델타 감사): 설정 핸들러와 동일 — 내부 async hop 제거(TOCTOU 창 폐쇄), 비-main 방어만.
            runOnMainSync { [weak self] in
                guard let self = self else { return }
                // v1.2 (2026-06 정밀): 다이빙/SCUBA Ready·armed 중에는 탱크 설정을 아이폰 push로
                //   덮어쓰지 않는다(ready-mode-settings-guard). 가스 혼합(O₂%)이 바뀌면 MOD/감압
                //   계산 입력이 무장 스냅샷과 desync → 비보수.
                // v1.1.4 (2026-07, 안전 리뷰): 예전엔 여기서 그냥 드롭해 Ready 중 바꾼 Nitrox O₂%가
                //   다음 다이브에 반영되지 않았다(사용자 오해→PPO₂/MOD/감압 오판 위험). 이제 pendingTankConfig에
                //   큐잉 → 다이브 시작 또는 세션/Ready 종료 시 적용(중간 변경은 여전히 없음).
                // v1.1.4 (2026-07, 리뷰 P2 후속): 수중 재부팅 복구 후보 창도 가드(설정 수신과 동일 판정) —
                //   복구 대기 중 WC replay가 진행 중 다이브의 가스를 덮지 않게 큐잉.
                if self.isDivingActive || self.isReadyActive || self.isRecoveryCandidateWindow {
                    self.pendingTankConfig = receivedTankConfig.validated()
                    diveLog("⏳ 탱크 설정 수신 — 다이빙/Ready/복구 중이라 대기열에 저장(다음 다이브/세션종료 시 적용)")
                    return
                }
                // isReceivingFromPeer 플래그로 sync-back 무한 루프 방지
                self.isReceivingFromPeer = true
                self.tankConfig = receivedTankConfig.validated()
                self.isReceivingFromPeer = false
                // v1.1.4 (델타 감사 후속): 더 새로운 idle 적용이 잔존 큐를 supersede(설정과 동일 규칙)
                self.pendingTankConfig = nil
                diveLog("✅ iPhone으로부터 탱크 설정 수신 및 적용")
            }
        }
    }
    #endif
    
    // 기본값으로 재설정
    func resetToDefaults() {
        settings = AppSettings()
        tankConfig = TankConfig()
        activeDisplayConfig = WatchDisplayConfig.default.validated()
        pendingDisplayConfig = nil
        // v1.1.4 (2026-07, 리뷰 P3): 세션 중 큐잉된 iPhone payload도 함께 소거 — 남겨두면 이후 세션
        //   종료 시 오래된 payload가 재적용되어 방금 한 리셋을 조용히 되돌린다.
        pendingSettings = nil
        pendingTankConfig = nil
        saveDisplayConfig()
        diveLog("🔄 기본 설정으로 재설정됨 (pending payload 포함 소거)")
    }

    /// iPhone 계정 삭제 명령용 전용 reset.
    /// 기본값을 메모리에 즉시 반영하되 peer로 sync-back하지 않고, 설정·탱크·표시·대기 페이로드의
    /// 영속 키를 모두 제거한다. 일반 `resetToDefaults()`는 사용자 설정 기능이므로 영속한 기본값을 저장한다.
    func resetForRemoteWipe() {
        isReceivingFromPeer = true
        settings = AppSettings()
        tankConfig = TankConfig()
        isReceivingFromPeer = false

        activeDisplayConfig = WatchDisplayConfig.default.validated()
        pendingDisplayConfig = nil
        pendingSettings = nil
        pendingTankConfig = nil
        debugModeEnabled = false

        let defaults = UserDefaults.standard
        for key in [settingsKey, tankKey, displayConfigKey,
                    Self.pendingSettingsQueueKey, Self.pendingTankQueueKey,
                    debugModeKey] {
            defaults.removeObject(forKey: key)
        }
        diveLog("🗑 Watch 계정 설정·탱크·표시·pending 키 원격 소거 완료")
    }

    // v1.1.4 (2026-07): [Deprecated] 온보딩은 더 이상 루트에서 자동 표시되지 않으며(물속 갇힘 버그 수정),
    //   hasCompletedOnboarding을 false로 되돌리면 Action Button(.ForceDiveStart) 게이트가 다이브를 거부하는
    //   잠재 회귀가 된다. 튜토리얼 재생은 WatchSettingsView의 opt-in 시트(fullScreenCover)로만 수행한다.
    //   호출처는 없지만(dead), 실수 호출에도 플래그를 깨지 않도록 no-op으로 남겨 둔다.
    func resetOnboarding() {
        diveLog("ℹ️ resetOnboarding() is deprecated — 온보딩은 설정의 '온보딩 다시 보기' 시트로만 재생됩니다")
    }

    /// v3.0: 최초 실행 감지 시 이전 세션/조직 압력 잔류물 완전 제거
    /// iCloud 백업 복원 또는 개발 빌드에서 UserDefaults가 남는 케이스 방어
    private static func purgeLegacySessionKeys() {
        let legacyKeys = [
            // DiveSessionController
            "diveSession.state",
            "diveSession.waterLockActive",
            "diveSession.startTime",
            "diveSession.lastDepth",
            // Quick launch
            "LaunchInReadyMode",
            // Tissue persistence (Bühlmann)
            // v1.1.7 (2026-09 감사): 실제 저장 키는 "tissuesPN2JSON"(DiveMainView @AppStorage)인데
            //   목록엔 존재하지 않는 "tissuesPN2"만 있어, 조직 데이터는 남고 타임스탬프만 지워졌다.
            //   그 상태로 복원되면 elapsed<=0 분기를 타 표면 off-gassing 크레딧이 전혀 적용되지 않는다
            //   (보수 방향이지만, 남의 기기 잔재 조직을 안고 시작하는 것은 의도가 아니다).
            "tissuesPN2",        // legacy(구 키) — 잔재 정리용으로 유지
            // NoFly
            // v1.1.7 (2026-09 구조 정리): 아래 3개는 **실존하지 않는 키 이름**이었다.
            //   NoFlyEngine이 실제로 쓰는 키는 NoFlyEngine_ 접두를 갖는다(NoFlyEngine.swift:55-58).
            //   그래서 최초 실행 퍼지가 아무것도 지우지 못했고, iCloud/개발 복원으로 넘어온 남의 기기
            //   비행금지 이력이 그대로 살아남아 다음 다이빙의 '반복 다이빙' 판정(48h 윈도우)을 오염시켰다.
            //   조직 스냅샷(tissuesPN2JSON)과 같은 부류의 키 이름 불일치다.
            "NoFlyDiveHistory",        // legacy(구 키) — 잔재 정리용으로 유지
            "NoFlyTissueLoad",         // legacy
            "NoFlyLastDiveEnd",        // legacy
            "NoFlyEngine_DiveHistory24h",   // 실제 이력 키
            "NoFlyEngine_TissueLoad",       // 실제 v1.2 잔재 키
            "NoFlyEngine_LastDiveEnd",      // 실제 마지막 다이브 종료 시각
            // Legacy settings key
            "appSettings",
            // v2.0 (2026-09, 출시 전 감사): 프리다이브 안전 고지 동의. iCloud 복원으로 넘어온
            //   **다른 기기의 동의 기록**이 남으면, 이 기기의 사용자는 고지를 한 번도 보지 않고
            //   프리다이브에 들어간다. 새 설치에서는 어차피 없는 키라 무해하다.
            FreediveSafetyNotice.persistenceKey,
            // 수심 경로 진단 스냅샷 — 복원으로 넘어온 다른 기기의 진단이 이 워치의 것으로 아이폰에 가지 않게.
            WatchDepthDiagnostics.storageKey
        ] + DiveSessionStore.allKeyStrings           // v1.1.7: 세션 영속 키는 단일 소스에서
          + FreediveStateEngine.allPersistenceKeys   // v1.1.7: 프리다이브 세션 영속 키도 동일 원칙

        for key in legacyKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // v2.2 lane E: App Group의 컴플리케이션 스냅샷(최소 대기·마지막 다이브)도 같은 부류의 잔재다 — 표준 도메인이
        //   아니라 그룹 도메인에 있으므로 목록 대신 스토어의 clear로 지운다. 첫 refresh가 이 기기의 값으로 다시 쓴다.
        SurfaceWidgetStore.clear()
        diveLog("🧹 First launch detected — purged \(legacyKeys.count) legacy keys from iCloud/dev-restore residue")
    }

    // MARK: - Display Config Management

    /// 디스플레이 설정 저장 (UserDefaults)
    private func saveDisplayConfig() {
        if let encoded = try? JSONEncoder().encode(activeDisplayConfig) {
            UserDefaults.standard.set(encoded, forKey: displayConfigKey)
            diveLog("🎨 디스플레이 설정 저장됨")
        }
    }

    /// iPhone에서 수신한 설정의 displayConfig 적용
    /// - 다이빙 중이면 pendingDisplayConfig에 큐잉
    /// - 수면에서는 즉시 적용
    func applyDisplayConfig(_ config: WatchDisplayConfig) {
        let validated = config.validated()

        // v1.1.4 (2026-07, 리뷰 P3): 큐잉 조건을 Ready/복구 창까지 확장 — 가스/설정/탱크와 동일 판정.
        //   예전엔 isDivingActive만 봐서 SCUBA Ready(무장) 화면이나 복구 대기 중에 레이아웃이 즉시 바뀌었다.
        //   큐잉분은 세션 종료(setDivingActive(false)의 동기 적용 또는 schedulePendingFullApply)에서 적용.
        if isDivingActive || isReadyActive || isRecoveryCandidateWindow {
            pendingDisplayConfig = validated
            diveLog("⏳ 다이빙/Ready/복구 중 — 디스플레이 설정 대기열에 추가됨")
        } else {
            activeDisplayConfig = validated
            pendingDisplayConfig = nil
            saveDisplayConfig()
            diveLog("🎨 디스플레이 설정 즉시 적용됨")
        }
    }

    /// 다이빙 종료 후 대기 중인 설정 적용
    func applyPendingDisplayConfig() {
        guard let pending = pendingDisplayConfig else { return }
        activeDisplayConfig = pending
        pendingDisplayConfig = nil
        saveDisplayConfig()
        diveLog("🎨 대기 중이던 디스플레이 설정 적용됨")
    }

    /// v1.1.4 (2026-07): 대기 중이던 탱크 설정 적용 — 다이브 시작(performDiveStartInitialization) 또는
    ///   세션/Ready 종료 시 호출. 다이브 '중간'에는 절대 호출하지 않는다(가스 불변식). 다이브 시작 시 적용은
    ///   Ready 중 바꾼 O₂%가 그 다이브부터 반영되게 한다(첫 deco tick 전이라 안전).
    func applyPendingTankConfig() {
        guard let pending = pendingTankConfig else { return }
        isReceivingFromPeer = true
        tankConfig = pending          // 이미 validated()된 값
        isReceivingFromPeer = false
        pendingTankConfig = nil
        diveLog("⛽ 대기 중이던 탱크 설정 적용됨 (O₂ \(pending.oxygenPercent)%)")
    }

    /// v1.1.4 (2026-07, 리뷰 P2 후속): 다이브 '시작' 시점 한정 — pending 중 엔진/알람 임계 키만 이번
    ///   다이브에 확정 적용(applyPendingTankConfig와 동일 원리: 첫 deco 틱 전이라 안전, 이후 다이브 중
    ///   변경 없음 불변식 유지). Ready 중 iPhone에서 바꾼 GF/수질/ppO2/목표/NDL조기경고가 예전엔
    ///   '다음 다이브'에나 반영됐다(performDiveStartInitialization 주석의 '시작 시점 확정' 약속과 불일치).
    ///   diveMode/freedive*/enableHealthKit은 제외 — 진입 흐름 중 화면 전환(모드)·HK 쿼리 중단(P0 회귀)
    ///   위험이라 세션 종료 전체 적용(applyPendingSettings)에 위임. pendingSettings는 유지해 세션 종료 시
    ///   전체 payload(모드 포함)가 마저 적용되게 한다(같은 값 재적용은 멱등).
    func applyPendingSettingsForDiveStart() {
        guard let pending = pendingSettings else { return }
        isReceivingFromPeer = true
        settings.conservativeLevel = pending.conservativeLevel
        settings.waterType = pending.waterType
        settings.ppO2Dive = pending.ppO2Dive
        settings.ppO2Deco = pending.ppO2Deco
        settings.targetDepth = pending.targetDepth
        settings.targetDiveTime = pending.targetDiveTime
        settings.minTemperature = pending.minTemperature
        settings.decoTimeRemaining = pending.decoTimeRemaining
        settings.cnsCautionAlertEnabled = pending.cnsCautionAlertEnabled   // v2.2 (cns 레인)
        isReceivingFromPeer = false
        diveLog("⚙️ Ready 중 수신된 엔진 설정을 다이브 시작에 확정 적용 (GF \(pending.conservativeLevel.rawValue), 수질 \(pending.waterType.rawValue))")
    }

    /// v1.1.4 (2026-07, 리뷰 P2): 세션 중 부분 적용됐던 iPhone 설정의 '전체 적용' — 세션/Ready 종료 시에만
    ///   호출(다이브 시작 시엔 엔진 키 한정 applyPendingSettingsForDiveStart가 담당 — diveMode 등이 진입
    ///   흐름 중간에 바뀌면 화면 전환/세션 오염 위험).
    ///   비-세션 수신 경로(handleSettingsReceived else 분기)와 동일하게 프리다이브 게이트 클램프 적용.
    ///   디스플레이 설정은 자체 pending 메커니즘(applyPendingDisplayConfig)이 이미 처리하므로 재적용 안 함.
    func applyPendingSettings() {
        guard let pending = pendingSettings else { return }
        isReceivingFromPeer = true
        settings = pending
        if !FreediveThresholds.freediveEnabled && settings.diveMode == .freedive {
            settings.diveMode = .scuba
        }
        isReceivingFromPeer = false
        pendingSettings = nil
        diveLog("⚙️ 대기 중이던 iPhone 설정 전체 적용됨 (세션 종료 후)")
    }

    /// 다이빙 상태 업데이트 (DiveMainView에서 호출)
    func setDivingActive(_ active: Bool) {
        let wasActive = isDivingActive
        isDivingActive = active

        // 다이빙 종료 시 대기 설정 적용
        if wasActive && !active {
            applyPendingDisplayConfig()
            // v1.1.4: Ready/다이브 둘 다 끝났으면 대기 탱크/전체 설정도 적용(다음 다이브 준비)
            if !isReadyActive {
                schedulePendingFullApply()
            }
        }
    }

    /// v1.1.4 (2026-07, 리뷰 P1 후속): 세션-종료 전체 적용을 '다음 런루프 틱'으로 미루고 발화 시점에
    ///   재가드 — 핵심 목적은 Ready→다이브 전환 레이스 차단:
    ///   (1) Ready→다이브 전환: 여러 시작 경로가 isReadyMode=false를 performDiveStartInitialization보다
    ///       먼저 호출 → didSet→setReadyActive(false)가 그 순간(isDivingActive 아직 false) 동기 전체 적용을
    ///       타면 diveMode/enableHealthKit 같은 '제외하려던 키'가 시작 직전에 적용됐다(HK 차단 가드 통과 후
    ///       HK가 꺼지는 P0 계열). 지연 발화 시점엔 performDiveStartInitialization이 이미 동기 실행돼
    ///       isDivingActive=true → 재가드가 스킵(엔진 키는 applyPendingSettingsForDiveStart가 담당).
    ///   (2) endDive: ⚠️ 로그 저장(finalize)은 setDivingActive(false)와 같은 턴이 '아니라' 비동기
    ///       stopDiveWorkout 완료 콜백(또는 10s 타임아웃 폴백)에서 실행되므로, 이 지연 발화가 저장보다
    ///       먼저일 수 있다 — 저장 대비 순서는 보장하지 '않는다'. 로그 무결성(가스/GF/모드)은 이 순서가
    ///       아니라 다이브 시작 스냅샷(vm.diveTankConfigSnapshot/diveGf*Snapshot/diveModeSnapshot,
    ///       저장 경로가 스냅샷 우선 독취)이 보장한다. 여기에 저장-후 순서를 다시 의존시키지 말 것.
    ///   (3) 디스플레이 설정도 함께 — Ready/복구 창에서 큐잉된 레이아웃 변경을 세션이 정말 끝났을 때 적용.
    /// v1.1.4 (2026-07, 델타 감사 HIGH): endDive의 지연 finalize 직후 호출용 — setDivingActive(false)의
    ///   드레인이 이미 지나간 뒤 finalize(≤10s 비동기)까지의 창에 도착한 payload는 그 시점의
    ///   diveSession.state="diving"(복구창 재가드) 때문에 스킵돼 유휴에서 갇혔다. finalize가
    ///   finalizeSessionPersistence로 state=idle을 확정한 직후 이걸 불러 잔여 큐를 배수한다.
    func drainPendingAfterSessionFinalize() {
        guard !isDivingActive, !isReadyActive else { return }
        schedulePendingFullApply()
    }

    private func schedulePendingFullApply() {
        DispatchQueue.main.async { [weak self] in
            // v1.1.4 (델타 감사 HIGH 후속): 복구 후보 창도 재가드 — 재수화 직후 init 드레인이 수중 재부팅
            //   복구 판정 전에 엔진 키를 덮지 않게(복구 해소 후 세션 전이가 정상 드레인).
            // v1.1.7 (2026-09, 출시 감사): 프리다이브 재개 창도 재가드. 이 창을 빠뜨리면 재실행 직후
            //   init 드레인이 재개 마운트보다 먼저 발화해 diveMode를 스쿠버로 되돌리고, 그 결과
            //   진행 중이던 프리다이브 세션이 재개되지 못한 채 유실됐다(handleSettingsReceived는
            //   이미 이 창을 보고 큐잉하는데 드레인만 보지 않던 비대칭). 창은 idle 임계로 자동 만료된다.
            guard let self = self,
                  !self.isDivingActive, !self.isReadyActive, !self.isRecoveryCandidateWindow,
                  !self.isFreediveResumeCandidateWindow else { return }
            // v2.0.1 (감사 3라운드): 다이브 중 보류된 원격 소거가 있으면 **먼저** 수행한다 — 삭제된 계정의 대기 설정을
            //   적용한 뒤에 지우면 한 틱 동안 그 설정이 라이브가 되고 아이폰으로 되동기화될 수 있다.
            NotificationCenter.default.post(name: .WatchBecameIdleForDeferredWork, object: nil)
            self.applyPendingSettings()   // 전체 설정 먼저(엔진 키 포함) — 탱크는 자체 pending이 최신 승리
            self.applyPendingTankConfig()
            self.applyPendingDisplayConfig()
        }
    }

    /// v1.2 (2026-06 정밀): SCUBA Ready/armed 상태 업데이트 (DiveViewModel.isReadyMode didSet에서 호출).
    ///   handleSettingsReceived/handleTankConfigReceived가 이 플래그로 armed 중 설정 덮어쓰기를 가드.
    func setReadyActive(_ active: Bool) {
        let wasActive = isReadyActive
        isReadyActive = active
        // v1.1.4 (2026-07): Ready 취소(다이브로 이어지지 않고 수면 복귀) 시 대기 탱크/전체 설정 적용.
        //   Ready→다이브 전환에서는 지연 발화 시점에 isDivingActive=true라 재가드가 스킵
        //   (schedulePendingFullApply 주석 참조 — 동기 적용 시 diveMode/HK가 시작 직전에 새던 P1 수정).
        if wasActive && !active && !isDivingActive {
            schedulePendingFullApply()
        }
    }

    // MARK: - Dive State Observer

    private func setupDiveStateObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDiveStateChanged(_:)),
            name: .DiveStateChanged,
            object: nil
        )
    }

    @objc private func handleDiveStateChanged(_ notification: Notification) {
        if let isDiving = notification.userInfo?["isDiving"] as? Bool {
            DispatchQueue.main.async { [weak self] in
                self?.setDivingActive(isDiving)
            }
        }
    }
}
