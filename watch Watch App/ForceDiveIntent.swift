//
//  ForceDiveIntent.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import AppIntents
import Foundation

#if os(watchOS)
import WatchKit

// MARK: - Start Dive Intent (동작 버튼 → "다이빙" 카테고리에 등록)

/// Apple Watch Ultra 동작 버튼에서 "다이빙" 액션으로 인식되는 Intent
/// StartDiveIntent를 구현하면 동작 버튼 설정 → "다이빙" 카테고리에 이 앱이 표시됨
@available(watchOS 10.0, *)
struct DivingIntent: StartDiveIntent {
    static var title: LocalizedStringResource = "Start Dive"
    static var description = IntentDescription(
        "Start a dive session with water lock",
        categoryName: "Diving"
    )

    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        // 다이빙 시작 알림 → DiveMainView에서 handleActionButtonPress() 호출
        await MainActor.run {
            NotificationCenter.default.post(
                name: .ForceDiveStart,
                object: nil,
                userInfo: ["source": "actionButton"]
            )
            diveLog("🤿 Action Button pressed (StartDiveIntent)")
        }

        return .result()
    }
}

// MARK: - Pause/Resume Workout Intents (의도적으로 미구현)
//
// v1.1.4 (2026-07, 안전 리뷰): 예전엔 PauseDiveIntent/ResumeDiveIntent(PauseWorkoutIntent/
//   ResumeWorkoutIntent 준수)가 존재해 .PauseDive/.ResumeDive를 게시하고 .result()로 "성공"을
//   반환했으나, 어느 타깃에도 옵저버가 없어(dead) 실제로는 아무 일도 일어나지 않았다. 다이버에게
//   "일시정지됨"이라는 거짓 안심을 줄 수 있었다(안전 위험).
//   → 두 인텐트를 제거했다. 다이브는 본질적으로 일시정지가 불가능하다(감압/조직 질소 시계는 수중에
//   있는 한 계속 흘러야 한다). 시스템 워크아웃 일시정지 컨트롤을 이 앱이 광고하지 않는 것이 정직하고
//   안전하다. 관련 죽은 Notification.Name(.PauseDive/.ResumeDive)도 WaterSubmersionManager에서 삭제.

// MARK: - App Shortcuts Provider (Siri + Action Button "바로가기"에 등록)

@available(watchOS 10.0, *)
struct DiveComputerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] = [
        AppShortcut(
            intent: DivingIntent(),
            phrases: [
                "Start diving with \(.applicationName)",
                "Start \(.applicationName)",
                "\(.applicationName) 다이빙 시작",
                "\(.applicationName) 시작",
                "\(.applicationName) 스쿠버 시작"
            ],
            shortTitle: "Start Dive",
            systemImageName: "figure.pool.swim"
        )
    ]

    static var shortcutTileColor: ShortcutTileColor {
        .blue
    }
}

// MARK: - Legacy ForceDiveIntent (기존 호환성 유지)

/// ★ v1.1: ForceDiveIntent는 armed 상태만 허용
/// 실제 Dive 전환은 depth > 1.2m, 3초 이상 유지 시에만 발생
/// depth 0 상태에서 dive phase 직접 진입은 절대 금지
/// v1.1.4 (2026-07, 안전 리뷰 P3): 타입명은 호환성 위해 유지하되, 사용자 노출 이름을 "Force Start Dive"→
///   "Arm Dive"로 완화한다. 실제 동작은 수심 0에서 다이브를 강제 시작하지 않고 armed/ready로만 무장하므로
///   (v2.0.1 감사: 이 문장은 사실이 아니었다 — mode=armed_only를 읽는 코드가 없었다. 이제 DiveMainView.handleActionButtonPress
///   의 armedOnly 분기가 계약을 이행한다.)
///   "Force Start"는 과장·오해 소지가 있었다(제출 시 depth>1.2m·3s 지속에서만 실제 다이브 전환).
struct ForceDiveIntent: AppIntent {
    static var title: LocalizedStringResource = "Arm Dive"
    static var description = IntentDescription("Arm for a dive session (the dive itself starts automatically when you submerge)")
    static var isDiscoverable: Bool = true
    /// v2.0.1 (감사 3라운드 F020): DivingIntent와 같게 앱을 전면으로 올린다. 없으면 단축어는 성공을 보고하지만
    ///   앱이 떠 있지 않을 때 알림을 받을 뷰가 없어 무장이 일어나지 않았다(형제 인텐트와 비대칭).
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(
                name: .ForceDiveStart,
                object: nil,
                userInfo: ["mode": "armed_only"]
            )
        }
        return .result()
    }
}
#endif
