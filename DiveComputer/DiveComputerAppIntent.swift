import Foundation
import AppIntents

/// Apple Watch Ultra 동작 버튼으로 다이빙 컴퓨터 앱을 실행하는 App Intent
@available(watchOS 10.0, *)
struct StartDiveComputerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Dive Computer"
    // v1.1.4 (2026-07, 리뷰 P4): Shortcut UI에 노출되는 설명도 실제 동작과 일치 — 이 iPhone 인텐트는
    //   워터락을 걸지 못한다(dead post 제거됨, perform() 참조). 앱 열기 + 워치에서 시작 안내가 전부.
    static var description: IntentDescription? = IntentDescription(
        "Opens the DiveCore app. Start the actual dive on your watch.",
        categoryName: "Diving"
    )
    
    // 동작 버튼에 표시될 때 사용
    static var openAppWhenRun: Bool = true
    
    // 앱 아이콘 또는 심볼 설정
    static var isDiscoverable: Bool = true
    
    // 동작 버튼에서 우선순위 높게 표시
    static var suggestedActionButton: Bool = true
    
    func perform() async throws -> some IntentResult {
        // v1.1.4 (2026-07, 안전 리뷰): 예전엔 .ActionButtonStartDive/.EnableWaterLock를 게시했으나 어느 타깃에도
        //   옵저버가 없어(dead) 아무 동작도 하지 않았다 → 죽은 post 제거. 다이브는 워치에서 시작하므로 정직 안내.
        UserDefaults.standard.set(Date(), forKey: "LastActionButtonLaunch")
        UserDefaults.standard.set(true, forKey: "LaunchedFromActionButton")

        dlog("🏊‍♂️ Start-dive shortcut invoked (iPhone) — dive runs on the Apple Watch")
        return .result(
            dialog: IntentDialog("Start your dive on the Apple Watch — press the Action Button or open DiveCore there.")
        )
    }
}

/// v1.1.4 (2026-07, 리뷰 P4): '긴급 종료' 인텐트가 아니라 '종료 방법 안내' 인텐트 — 이 iPhone 인텐트는
/// 워치 다이브를 끝낼 수 없다(perform() 참조). 타입명은 기존 Shortcut 참조 호환을 위해 유지하되,
/// Shortcut UI 노출 타이틀/설명을 실제 동작("워치에서 종료하는 법 안내")과 일치시킨다.
/// v2.1.1 (2026-09-25): 안내 문구 자체도 실제 종료 방법(수면에서 크라운 길게 눌러 워터락 해제)으로 교정 — perform() 참조.
@available(watchOS 10.0, *)
struct EmergencyEndDiveIntent: AppIntent {
    static var title: LocalizedStringResource = "How to End a Dive"
    static var description: IntentDescription? = IntentDescription(
        "Explains how to end a dive. Dives can only be ended on the watch — this cannot end one remotely.",
        categoryName: "Diving"
    )
    
    static var openAppWhenRun: Bool = true
    
    func perform() async throws -> some IntentResult {
        // v1.1.4 (2026-07, 안전 리뷰): 이 iPhone 인텐트가 게시하던 .EmergencyEndDive는 어느 타깃에도 옵저버가
        //   없고(dead) iPhone 프로세스엔 다이브 엔진도 없어, 실제 워치 다이브는 절대 종료되지 않았다. 그런데도
        //   "Dive ended" 성공 다이얼로그를 반환해, 긴급 종료가 된 줄 오인시키는 '거짓 성공'(안전 위험)이었다.
        //   → 성공 주장을 제거하고, 다이브 종료는 워치에서 해야 함을 정직하게 안내한다. (워치를 원격으로 강제
        //   종료해 수중에서 라이브 컴퓨터/워터락을 잃게 하는 것은 그 자체가 위험하므로 원격 종료는 배선하지 않음.)
        // v2.1.1 (2026-09-25): 종전 안내 "수면으로 올라오거나 다이브 화면을 두 번 탭"은 틀렸다 — 워터락 중에는
        //   탭이 먹지 않고, 출시 V5 다이브 화면에는 탭 종료 컨트롤이 없다. 실제 종료 경로는 수면에서 워터락 해제
        //   (Digital Crown **길게 누르기** — watchOS 9+, Apple 지원 108352; '돌리기'가 아니다)이고, 감압 의무가
        //   남아 있으면 해제해도 다이브는 계속된다(ScubaSurfaceEndPolicy). 이 리터럴은 그대로 Localizable.strings
        //   키이므로 바꾸면 14개 로케일의 키도 함께 바꿔야 한다 — WaterLockGestureStringTests가 이 소스의 리터럴과
        //   14개 로케일 문구(길게 누르기 동사 있음 · 돌리기 동사 없음)를 함께 고정한다.
        dlog("🚨 Emergency-end shortcut invoked — must be performed on the Apple Watch")
        return .result(
            dialog: IntentDialog("This can’t end an active dive. End it on your Apple Watch: at the surface, press and hold the Digital Crown to release Water Lock — that ends the dive. While a decompression obligation is still owed, the dive keeps running.")
        )
    }
}

/// 빠른 다이빙 시작 Intent (프리셋 기반)
@available(watchOS 10.0, *)
struct QuickStartDiveIntent: AppIntent {
    static var title: LocalizedStringResource = "Quick Start Dive"
    // v1.1.4 (2026-07, 리뷰 P4): 설명 정직화 — 이 인텐트는 다이브를 시작하지 못한다(앱 열기+안내 전용).
    static var description: IntentDescription? = IntentDescription(
        "Opens the app. Start the actual dive on your watch.",
        categoryName: "Diving"
    )
    
    @Parameter(title: "Dive Mode")
    var diveMode: AppIntentDiveMode?
    
    static var openAppWhenRun: Bool = true
    
    func perform() async throws -> some IntentResult {
        let mode = diveMode ?? .scuba
        _ = mode   // 현재 종목은 .scuba 하나뿐 — 아래 문구가 종목에 의존하지 않는다(v2.0 참조)
        // v1.1.4 (2026-07, 안전 리뷰): .QuickStartDive/.EnableWaterLock는 dead(옵저버 없음)라 아무것도 안 했다
        //   → 죽은 post 제거. 다이브는 워치에서 시작하므로 정직하게 안내.
        // v2.0 (2026-09, 전체 감사): 종전에는 `\(mode.toDiveMode().rawValue)`를 문장에 끼워 넣었다.
        //   rawValue는 번역되지 않는 내부 토큰("scuba")이라, 어떤 로케일에서도 영어 단어가 문장 한가운데
        //   섞여 나왔다. AppIntentDiveMode는 .scuba 하나뿐이므로 보간 자체를 없애고 온전한 문장을 쓴다.
        dlog("⚡️ Quick-start shortcut invoked (iPhone) — dive runs on the Apple Watch")
        return .result(
            dialog: IntentDialog("Start your dive on the Apple Watch (Action Button or the app).")
        )
    }
}

/// App Shortcuts Provider - 동작 버튼에서 선택 가능하도록 설정
@available(watchOS 10.0, *)
struct DiveComputerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] = [
        // 메인 다이빙 시작 바로가기
        AppShortcut(
            intent: StartDiveComputerIntent(),
            // v2.0 (2026-09, 전체 감사): 한국어 구문이 **기본 배열에 직접** 섞여 있었다. AppShortcut의
            //   phrases는 로케일별 AppShortcuts.strings로 번역하는 것이 Apple의 방식이고, 기본 배열에
            //   특정 언어를 섞으면 그 언어를 쓰지 않는 사용자에게도 노출되며 나머지 12개 로케일은
            //   여전히 영어만 남는다. 기본은 영어로 두고 번역은 각 .lproj/AppShortcuts.strings가 맡는다.
            //   (모든 구문에 ${applicationName} 토큰이 반드시 포함돼야 한다 — Apple 요구사항.)
            phrases: [
                "Start diving with \(.applicationName)",
                "Begin dive with \(.applicationName)",
                "Open \(.applicationName) dive computer"
            ],
            shortTitle: "Start Dive",
            systemImageName: "figure.pool.swim"
        )
        // v1.1.4 (2026-07, 안전 리뷰): EmergencyEndDiveIntent 바로가기 제거 — 이 iPhone 인텐트는 실제 워치
        //   다이브를 끝내지 못하는데(위 참조) Siri가 '긴급 종료'로 노출하면 다이버에게 거짓 안심을 준다.
        //   긴급 종료는 워치에서만 가능하므로 Siri 노출을 제거한다.
    ]
    
    static var shortcutTileColor: ShortcutTileColor {
        .blue
    }
}
// MARK: - Supporting Types

@available(watchOS 10.0, *)
enum AppIntentDiveMode: String, CaseIterable, AppEnum {
    case scuba = "scuba"

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Dive Mode")
    }

    static var caseDisplayRepresentations: [AppIntentDiveMode : DisplayRepresentation] {
        [
            .scuba: DisplayRepresentation(
                title: "Scuba Diving",
                image: .init(systemName: "figure.pool.swim")
            )
        ]
    }

    // Convert to the main DiveMode model
    func toDiveMode() -> DiveMode {
        switch self {
        case .scuba:
            return .scuba
        }
    }
}

