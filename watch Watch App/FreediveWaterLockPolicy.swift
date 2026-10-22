//
//  FreediveWaterLockPolicy.swift
//  watch Watch App
//
//  v1.1.7 (2026-09, 오너 결정) — 프리다이브 세션 종료 제스처의 순수 판정.
//
//  **프리다이빙은 수면 복귀로 끝나지 않는다.** 한 세션은 여러 번의 무호흡 잠수와 그 사이의 수면
//  휴식으로 이루어지고, 수면 복귀는 서브잠수 하나가 끝났다는 뜻일 뿐이다(스쿠버는 반대로 수면
//  복귀가 다이브의 끝이다). 세션의 끝을 선언하는 것은 다이버뿐이고, 물에서 나온 다이버가 실제로
//  하는 동작은 크라운을 길게 눌러 워터락을 푸는 것이다.
//  (v2.1, 2026-09-25: watchOS 9 이상의 해제 제스처는 Digital Crown **길게 누르기**다 — Apple 지원
//  문서 108352. '돌리기'는 watchOS 8 이하의 동작이고, 최소 지원이 watchOS 10인 이 앱에서 돌리기를
//  안내하면 다이버가 잠금을 풀 수 없다. 워터락이 꺼져 있을 때의 길게 누르기(Siri)와 혼동하지 말 것.)
//
//  그런데 워터락이 켜진 동안 크라운은 '잠금 해제'에 소비된다 — 페이지를 넘기려는 다이버도 먼저
//  풀어야 하므로, 기기는 '보려고 해제'와 '끝내려고 해제'를 구분할 수 없다. 그래서 해제는 세션을
//  즉시 끝내지 않고 **확인창**을 띄우며, 무응답 자동 종료도 두지 않는다(수면 휴식은 10~20분이
//  예사이므로, 무응답이 세션을 끝내면 이후 잠수가 통째로 기록되지 않는다).
//
//  판정을 여기 순수 함수로 둔 이유: 시뮬레이터에는 시스템 워터락이 없어(WKInterfaceDevice의
//  isWaterLockEnabled가 항상 false) 이 경로를 화면으로 재현할 수 없다. 계약은 테스트로 고정한다.
//

import Foundation

enum FreediveWaterLockPolicy {

    struct Input: Equatable {
        /// 뷰가 보는 세션 활성(설정/화면 상태).
        let sessionActive: Bool
        /// 엔진이 보는 세션 활성 — 둘 다 참일 때만 종료를 제안한다.
        let engineSessionActive: Bool
        /// 지금 수면인가(잠수/홀드 진행 중이 아닌가). 잠수 중 해제는 세션의 끝이 아니며,
        /// 그 순간 종료 UI를 띄우면 물속 오탭으로 세션이 끝날 수 있다 —
        /// 액션 버튼 종료 가드(수면에서만 허용)와 같은 조건이다.
        let atSurface: Bool
        /// 직전 tick의 OS 워터락 상태.
        let wasLocked: Bool
        /// 이번 tick의 OS 워터락 상태(WKInterfaceDevice.isWaterLockEnabled — 단일 권위).
        let isLocked: Bool
        /// 종료 확인창이 이미 떠 있는가.
        let promptShown: Bool
    }

    enum Decision: Equatable {
        case none
        /// 잠김 → 풀림 에지 = 다이버가 세션을 끝내려는 신호일 수 있다 → 확인창.
        case showPrompt
        /// 재잠금(다음 하강) = 아직 안 끝났다 → 확인창을 닫는다.
        case dismissPrompt
    }

    static func decide(_ i: Input) -> Decision {
        guard i.sessionActive, i.engineSessionActive else { return .none }
        if i.promptShown {
            // 재하강은 출처와 무관하게 확인창을 닫는다 — '아직 안 끝났다'는 가장 확실한 증거다.
            if !i.atSurface { return .dismissPrompt }
            // v2.0.1 (감사 3라운드 — 앞선 판의 예외를 되돌린다): 잠긴 동안에는 **출처와 무관하게**
            //   확인창을 닫는다. 워터락은 탭을 통째로 막으므로 잠긴 채 떠 있는 불투명 전체화면은
            //   다이버가 **답할 수 없는 창**이다 — 계기를 가린 채 무기한 남고, 치우는 가장 쉬운
            //   방법이 세션을 끝내는 것이 된다. 액션 버튼 경로는 잠긴 동안 창 대신 배너 +
            //   '한 번 더 누르면 종료'를 쓴다(DiveMainView) — 두 번 확인은 그대로다.
            if i.isLocked { return .dismissPrompt }
            return .none
        }
        guard i.atSurface else { return .none }
        if i.wasLocked, !i.isLocked { return .showPrompt }
        return .none
    }
}
