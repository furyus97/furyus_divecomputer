//
//  DiveStartEntitlementPolicy.swift
//  watch Watch App
//
//  2.2 (오너 추가 결정 2 #2, 2026-09-27 — "전부 권장대로") — **다이브 화면을 여는 어느 경로가 유료 권한을 요구하는가.**
//
//  프로모가 끝난 뒤(2027-01-01) 권한이 없는 워치(미구매·만료·오프라인 유예 종료)라도 물에 들어가면 계기와 경보를 띄운다:
//  물속 자동 마운트, 그 마운트가 무장하는 Ready, Ready의 깊이 유지 자동 시작(1.2 m · 10 s), 다이브 경보, 로그 기록은 권한으로
//  막지 않는다. 유료로 잠그는 것은 **물 밖에서 사용자가 새 다이빙을 시작하는 경로**뿐이다 — 런처 START 카드, 물 밖의 액션 버튼·
//  Siri·단축어(.ForceDiveStart), 로그북의 다이빙 시작.
//
//  종전(2.1 ~ 2.2 통합 w2): 물속 자동 마운트도 Pro를 요구했다(WatchRootView가 UnderwaterAutoMount.shouldMountDiveView에
//  `isPro: connectivity.effectiveIsPro`를 넘겼다). 권한이 없는 워치가 물속에서 깨어나면 런처가 떴다 — 워터락 때문에 빠져나올 수
//  없는 화면에서 수심·NDL·상승·천장 경보가 하나도 돌지 않았고, 로그·조직 부하·비행 금지도 기록되지 않아 다음 다이브의 NDL이
//  비보수적이 됐다. 2.1이 '물속이면 계기판'(UnderwaterAutoMount)으로 막은 결함이 권한 만료로 되살아나는 길이었다.
//
//  이 판정이 바꾸는 것은 **권한 입력 하나**뿐이다(오너가 명시 승인한 예외 — 워터락 코드 동결은 그대로).
//   · 물 신호의 정의(OS 워터락 또는 CM 수몰 시작, 앱이 남긴 잠금 제외 — UnderwaterAutoMount.lockSignal)는 그대로다.
//   · 인증·온보딩·기기(스쿠버 제공 여부, WatchDepthCapability) 게이트와 기존 소유권 세 경로는 그대로다 — 호출부가 따로 본다.
//   · Ready의 해제·취소·시간 초과 규칙은 그대로다. 물속 마운트가 켠 Ready는 종전대로 '앱이 켠 Ready'(물 접촉 중 해제·취소로 끝나지
//     않음)이고, 물속에서 누른 액션 버튼이 켠 Ready는 종전대로 '사용자가 켠 Ready'다.
//
//  다이브 화면(DiveMainView)과 그 아래 엔진은 권한을 읽지 않는다 — 한 번 마운트되면 Ready 자동 시작·idle FSM·경보·로그가 권한과
//  무관하게 돈다(DiveStartEntitlementPolicyTests가 워치 소스 전체에서 권한 읽기가 허용 목록 파일에만 있는지 고정한다).
//
//  알려진 한계 — 의도적으로 남기고 오너에게 보고했다(2.2 통합 w2 비평 반영, 2026-09-28): 물 신호의 단일 권위가 OS 워터락이므로
//  '물 밖 시작은 유료'는 탭 경로(START 카드·로그북)와 잠금이 풀린 액션 버튼에서만 성립한다. 권한이 없는 사용자가 갑판에서 제어 센터로
//  워터락을 켜고 앱을 열거나 앞으로 가져오면, 물속 자동 마운트가 계기와 '앱이 켠 Ready'를 띄우고 입수하면 깊이 유지로 다이브가
//  시작된다. 워터락을 켠 채 누른 액션 버튼도 물속으로 판정된다. 결과는 안전 방향(계기를 더 띄움)이다. 권한 판정에만 CM 수몰이나
//  수심 증거를 더 요구하면 막히는 것처럼 보이지만, 런처에서는 CM이 돌지 않으므로(PermissionPrimer·DiveMainView만 시작한다)
//  '워터락만 있는 물속 깨어남'이 다시 런처가 된다 — 이 판정이 없앤 결함이 돌아온다. 이 틈을 닫으려면 오너 결정이 필요하다
//  (DiveStartEntitlementPolicyTests가 현행 — 물 신호는 lockSignal 하나이고 다른 증거를 더 묻지 않는다 — 을 고정한다).
//

import Foundation

enum DiveStartEntitlementPolicy {

    /// 런처(WatchRootView)에서 다이브 화면을 여는 경로. 다이브 화면이 이미 떠 있으면 그 안의 입력은 DiveMainView가 처리하고,
    ///   이 판정을 거치지 않는다(액션 버튼 핸들러 맨 앞의 반환 — WatchEntitlementPolicyTests).
    enum StartPath: CaseIterable, Equatable {
        /// 물 신호가 연 계기(WatchRootView.mountDiveViewIfUnderwater) — 스쿠버는 Ready를 무장한다(UnderwaterAutoMount.mountRequestsReady).
        case underwaterAutoMount
        /// 런처가 받은 .ForceDiveStart — 액션 버튼·Siri DivingIntent·단축어 ForceDiveIntent.
        case actionButtonOrIntent
        /// 런처 START 카드 — 탭이라 워터락 중에는 누를 수 없다(물 밖 경로).
        case launcherStartCard
        /// 로그북의 다이빙 시작 — 탭이라 물 밖 경로.
        case logbookStart
    }

    /// 이 경로가 다이브 화면을 여는 데 유료 권한(`EntitlementFeature.watchNewDive`)이 필요한가.
    /// - Parameter waterSignal: 런처가 지금 보는 물 신호 — 물속 자동 마운트와 같은 정의(lockSignal을 거친 OS 워터락, 또는 CM 수몰 시작).
    ///   · 물속 자동 마운트: 언제나 아니다. 이 경로는 정의상 물 신호가 연다 — 물 신호가 없으면 shouldMountDiveView가 먼저 거절하므로,
    ///     여기서 물 신호를 다시 묻지 않는다(잘못된 waterSignal 인자 하나로 물속 계기가 다시 잠기지 않게).
    ///   · 액션 버튼·인텐트: 물 밖일 때만 필요하다.
    ///   · START 카드·로그북 시작: 언제나 필요하다(오너 결정이 이름으로 든 유료 경로 — 탭이라 워터락 중에는 어차피 누를 수 없다).
    static func requiresEntitlement(_ path: StartPath, waterSignal: Bool) -> Bool {
        switch path {
        case .underwaterAutoMount: return false
        case .actionButtonOrIntent: return !waterSignal
        case .launcherStartCard, .logbookStart: return true
        }
    }

    /// 권한 게이트만 본다 — 인증·온보딩·기기 게이트는 호출부가 따로 본다.
    ///   `entitled`는 워치 권한 판정(`WatchConnectivityManager.effectiveIsPro` = newDiveAccess.permitsNewDive)이다.
    static func permits(_ path: StartPath, waterSignal: Bool, entitled: Bool) -> Bool {
        entitled || !requiresEntitlement(path, waterSignal: waterSignal)
    }
}
