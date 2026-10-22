//
//  UnderwaterAutoMount.swift
//  watch Watch App
//
//  v2.1 (2026-09-23, 오너 결정 "물속 자동실행 구현") — **물속에서 앱이 살아 있으면 화면은 다이브 계기판이다.**
//
//  전체 점검에서 나온 결함: 워치가 물속에서 앱을 자동 실행하거나(수중 자동 실행 설정), 사용자가 물속에서 앱을 열거나,
//  Ready가 시간 초과되면 런처의 카드 메뉴가 떴다. 그 화면은
//    · 워터락 때문에 탭이 먹지 않아 다이버가 빠져나올 수 없고,
//    · 수심·NDL·상승·천장 경보가 하나도 돌지 않으며,
//    · 로그도, 조직 부하도, 비행금지 시간도 기록되지 않는다 — 다음 다이브의 NDL이 비보수적이 된다.
//  DiveMainView가 마운트돼 있어야 tick1s·FSM·AlarmEngine이 돈다. 그래서 물속 신호가 있으면 런처 대신 다이브 화면을 띄운다.
//  다이브를 **시작**하지는 않는다. v2.1.1부터 스쿠버는 Ready를 무장한다(mountRequestsReady) — idle FSM의 하강 판정은
//  속도(9 m/min)를 요구해 느린 하강·6 m 아래(워크아웃 없는 CM 상한)에서 다이브가 시작되지 않았다.
//
//  v2.1 (2026-09-25, 오너 실기기 보고): Ready 종료는 원인을 본다(ReadyEndCause). 크라운 해제·취소 버튼은 사용자가
//  끝낸 것이라 OS 워터락이 다시 걸려 있을 때만 계기에 남고, 시간 초과만 물 접촉 증거를 본다. Ready의 해제 감지는
//  OS 레벨 값으로 한다(readyUnlock) — 앱 플래그가 아니다. idle 계기의 해제는 아무것도 닫지 않는다.
//
//  물속 신호는 두 가지다:
//   · OS 워터락(`WKInterfaceDevice.isWaterLockEnabled`) — Ultra는 수중 자동 실행·수영 워크아웃에서 시스템이 건다.
//     앱이 건 워터락도 같은 값이다 — 스쿠버 종료 경로(Done·‹·Ready 해제)는 모두 풀린 뒤에 닫히지만, 프리다이브 세션은
//     잠긴 채 끝날 수 있다. 그 잠금은 lockSignal이 걸러 낸다(v2.1.1).
//   · CM 수몰 시작(`.WaterSubmersionDidBegin`) — 런처 단계에서도 PermissionPrimer가 CM을 시작해 둘 수 있다.
//
//  게이트는 기존 진입점(Action Button·START 카드)과 같은 인증·온보딩, 그리고 권한 입력(`isPro`)이다. 게이트를 통과하지 못하면
//  런처가 그대로 남는다 — 물속이라고 인증·온보딩을 우회하지 않는다.
//  2.2 (오너 추가 결정 2 #2, 2026-09-27 — 오너가 명시 승인한 동결 예외): 권한 입력은 호출부(WatchRootView)가
//  `DiveStartEntitlementPolicy.permits(.underwaterAutoMount, …)`로 채우고, 물속 마운트에는 유료 권한을 요구하지 않는다 —
//  프로모 종료 뒤 권한이 없는 워치도 물속에서는 계기와 경보다. 이 파일의 판정 코드는 한 글자도 바뀌지 않았다(주석만).
//

import Foundation

enum UnderwaterAutoMount {

    /// 런처 대신 다이브 화면을 띄울 것인가.
    /// - Parameters:
    ///   - waterLockOn: OS 워터락(단일 권위 — 앱 플래그가 아니라 `WKInterfaceDevice.current().isWaterLockEnabled`).
    ///   - submerged: CM이 방금 수몰 시작을 알렸는가.
    ///   - isPro: 권한 입력 — 2.2부터 DiveStartEntitlementPolicy가 채운다(물속 마운트는 권한 무관, 오너 추가 결정 2 #2).
    ///   - diveViewShowing / sessionActive / recoverable: 이미 다이브 화면이 뜰 조건이면 여기서 다시 켜지 않는다.
    static func shouldMountDiveView(waterLockOn: Bool,
                                    submerged: Bool,
                                    authorized: Bool,
                                    onboarded: Bool,
                                    isPro: Bool,
                                    diveViewShowing: Bool,
                                    sessionActive: Bool,
                                    recoverableSession: Bool) -> Bool {
        guard waterLockOn || submerged else { return false }
        guard !diveViewShowing, !sessionActive, !recoverableSession else { return false }
        return authorized && onboarded && isPro
    }

    /// '물속'으로 볼 수심 — Ready 타임아웃 보류(tick1s)·idle 탈출구와 같은 값.
    static let inWaterDepthMeters: Double = 0.3

    // MARK: - Ready 종료

    /// v2.1 (2026-09-25, 오너 실기기 보고 "Ready에서 워터락을 풀어도 종료가 안 된다"): Ready가 끝난 **원인**이
    ///   런처 복귀를 가른다. 사용자가 끝낸 Ready(크라운 해제·취소 버튼)는 물 접촉 증거를 묻지 않는다 — 사용자가
    ///   끝낸 것이다(오너 결정 2026-09-23). 종전 판정(`waterLockOn || inWater`)은 원인을 몰라, 한 번 선 뒤 DidEnd
    ///   전까지 내려가지 않는 `.submerged` 증거(수면·젖은 워치)가 크라운 해제를 '물속'으로 뒤집었고, 시간 초과에서는
    ///   앱이 직접 건 Ready 워터락을 물 신호로 읽어 물기 없는 수면에서도 잠긴 idle 계기에 가뒀다.
    enum ReadyEndCause: Equatable {
        case crownUnlock
        case cancelButton
        case timeout
    }

    /// Ready가 끝났을 때 다이브 화면에 남을 것인가.
    ///   · 크라운 해제·취소 버튼: OS 워터락이 **이미 다시 걸려 있을 때만** 남는다(물 접촉으로 시스템이 재잠금 —
    ///     물속이면 계기판이라는 결정). 물 접촉 증거만으로는 남지 않는다.
    ///   · 시간 초과: 종전 규칙(잠김 또는 물 접촉이면 남는다). 물기 없는 갑판에서도 앱이 건 Ready 워터락 때문에 계기에
    ///     남는데, 이것이 런처로 나간 뒤 다음 손목 들기(scenePhase .active)에 shouldMountDiveView가 남은 잠금을 물 신호로
    ///     읽어 계기를 다시 띄우는 왕복보다 낫다. 해제하면 수동 탈출구(‹)가 나타난다.
    static func staysInDiveView(cause: ReadyEndCause, waterLockOn: Bool, inWater: Bool) -> Bool {
        switch cause {
        case .crownUnlock, .cancelButton: return waterLockOn
        case .timeout: return waterLockOn || inWater
        }
    }

    /// 사용자가 Ready를 끝내도 되는 수심 — ScubaSurfaceEndPolicy와 같은 1.2 m. NaN·∞는 깊은 것으로 본다.
    ///   Ready에서 1.2 m를 10 s 넘기면 다이브가 자동 시작되므로 깊은 Ready는 곧 다이브다 — 그때 해제로 Ready를
    ///   끝내면 자동 시작 기계가 사라져 하강이 기록되지 않는다.
    static func userMayEndReady(calcDepth: Double) -> Bool {
        calcDepth.isFinite && calcDepth <= DiveThresholds.reDescentDepth
    }

    // MARK: - Ready의 워터락 해제

    enum ReadyUnlockAction: Equatable {
        case none
        /// Ready를 끝낸다(수면).
        case endReady
        /// 깊은 Ready의 해제 — 거부하고 Ready(자동 시작)를 유지한다.
        case refusedUnderwater
        /// v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready의 물속 해제 — Ready를 유지한다(페이지를 보려던 해제다).
        case keptArmedInWater
    }

    /// Ready에서 OS 워터락이 풀렸을 때 할 일 — 이번 Ready에서 잠김을 **본 뒤**(seen) 풀리면 한 번만 처리한다.
    ///   입력은 OS 레벨(`vm.osWaterLockActive`)이어야 한다. 앱 플래그(`sessionController.isWaterLockActive`)에는
    ///   사용자 동작 없이 true→false로 바뀌는 쓰기 경로가 여럿 있다(3 s 요청 유예 만료·reconcile·불일치 정리 …).
    ///   seen 래치는 시뮬레이터·디버그처럼 시스템 워터락이 없는 환경에서 '처음부터 풀림'을 해제로 읽지 않게 한다.
    ///   v2.1 (2026-09-25, 리뷰 반영): **Ready에서만** 해제를 종료로 읽는다. 첫 판은 idle 계기의 해제도 런처로 내보냈는데,
    ///   물속 자동 마운트된 idle 계기에서 페이지를 보려고 푼 해제(워터락 중 크라운은 페이지를 넘기지 않는다)가
    ///   계기를 닫아 이어지는 하강이 기록되지 않았다 — '물속이면 계기판' 결정과 정면으로 어긋난다. idle 계기는 해제 뒤
    ///   나타나는 수동 탈출구(‹, IdleDiveViewExit)로만 닫힌다.
    ///   v2.1.1 (2026-09-25, 리뷰 반영 — 새 결함): `keepArmedInWater`는 **물속 마운트가 켠 Ready가 물 접촉 중**인가.
    ///   그 Ready의 해제는 끝내지 않는다. 다이버가 Ready를 켠 게 아니라 앱이 켰고, 물속 해제는 대개 페이지를 보려는 것이다 —
    ///   끝내면 계기가 런처로 닫히고 CM이 멈춰 이어지는 하강이 기록되지 않는다(2.1이 막은 결함이 되살아난다).
    ///   물 밖에서는 종전대로 끝난다. 사용자가 켠 Ready(액션 버튼·START 카드)는 이 입력이 거짓이라 종전 규칙 그대로다.
    static func readyUnlock(seen: Bool, osLocked: Bool, calcDepth: Double,
                            keepArmedInWater: Bool) -> (seen: Bool, action: ReadyUnlockAction) {
        if osLocked { return (true, .none) }
        guard seen else { return (false, .none) }
        if keepArmedInWater { return (false, .keptArmedInWater) }
        return (false, userMayEndReady(calcDepth: calcDepth) ? .endReady : .refusedUnderwater)
    }

    /// v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready를 물 접촉 중에 붙잡는가 — 크라운 해제·취소 버튼 모두 이 판정을 본다.
    ///   물 접촉 = 수심 ≥ 0.3 m(NaN은 깊은 쪽), 또는 `.submerged` 증거가 있고 CM이 **지금 물 밖이라고 능동 보고하지 않는다**.
    ///   `.submerged`만 보면 안 된다: DidEnd 전까지 내려가지 않는 끈적한 값이라, 보트에 올라온 다이버가 해제로도 취소로도
    ///   Ready를 끝내지 못하고 30분 하드캡까지 갇힌다. 물 밖 판정은 능동 보고(cmReportsOutOfWater)만 증거다 — 침묵은 아니다.
    static func holdsReadyInWater(armedByUnderwaterMount: Bool, calcDepth: Double,
                                  submergedEvidence: Bool, cmReportsOutOfWater: Bool) -> Bool {
        guard armedByUnderwaterMount else { return false }
        if !calcDepth.isFinite || calcDepth >= inWaterDepthMeters { return true }
        return submergedEvidence && !cmReportsOutOfWater
    }

    // MARK: - 물속 마운트는 Ready를 무장한다 (v2.1.1)

    /// v2.1.1 (2026-09-25, 최종 점검 HIGH — 2.1부터 출시 중): 물속 신호로 마운트한 다이브 화면이 Ready를 요청하는가.
    ///   2.1은 계기만 띄우고 idle FSM이 하강을 잡기를 기다렸다. 그런데 idle 진입은 **하강 속도**(> 0.15 m/s = 9 m/min)를
    ///   요구해, 라인을 따라 천천히 내려가거나 이미 수심에서 앱을 열면 다이브가 시작되지 않았다. 게다가 idle에는 HK 워크아웃이
    ///   없어 CM 수심이 ~6 m에서 멈추므로, 6 m 아래에서는 속도가 0에 가까워 사실상 영영 시작되지 않는다. 화면에는 수심이 보이는데
    ///   NDL·상승·천장 경보가 돌지 않고 조직은 수면 오프가싱으로 계산된다(비보수 방향).
    ///   Ready는 이미 '1.2 m 이상 10 s 유지 → 속도와 무관하게 시작'하는 검증된 경로이고(액션 버튼·START 카드와 같은
    ///   LaunchInReadyMode 플래그 → DiveMainView.onAppear → enterReadyMode), 그 자체로는 다이브를 시작하지 않는다 —
    ///   '물속이면 계기판, 다이브 시작은 하강 판정이'라는 결정과 같다. 스쿠버만: 프리다이브는 자기 세션이 수몰을 판정한다.
    static func mountRequestsReady(isScuba: Bool) -> Bool { isScuba }

    /// v2.1.1 (리뷰 반영): 물속 마운트가 Ready를 요청했다는 **한 번짜리** 신호 — WatchRootView가 켜고 DiveMainView.onAppear가
    ///   LaunchInReadyMode와 같은 자리에서 읽고 지운다(같은 프로세스). 메모리에만 둔다 — 재실행을 넘어 살아남으면 안 되고,
    ///   영속 키를 늘리면 purge 목록 규칙이 따라온다. Ready의 '시작 경위'를 기억해 물속 해제가 Ready를 끝내지 않게 한다.
    static var pendingUnderwaterReadyArm = false

    /// 읽고 지운다 — 소비되지 않은 신호가 다음 마운트(START 카드 등)로 새지 않게 두 onAppear 분기가 무조건 부른다.
    static func consumePendingUnderwaterReadyArm() -> Bool {
        let pending = pendingUnderwaterReadyArm
        pendingUnderwaterReadyArm = false
        return pending
    }

    // MARK: - 앱이 남긴 잠금은 물 신호가 아니다 (v2.1.1)

    /// v2.1.1 (2026-09-25, 최종 점검 — 2.1부터 출시 중): 다이브 화면이 OS 워터락이 켜진 채 닫혔다면(프리다이브 세션을 잠긴
    ///   상태에서 끝냄 — 액션 버튼 두 번, 30분 idle 종료) 그 잠금은 앱이 남긴 것이지 물 신호가 아니다. 종전엔 다음 손목 들기
    ///   (scenePhase .active)에 shouldMountDiveView가 그 잠금을 물 신호로 읽어 다이브 화면을 다시 띄우고, 프리다이브 모드는
    ///   onAppear에서 새 세션(워크아웃·Extended Runtime)을 시작했다 — 30분마다 반복.
    ///   잠금이 **한 번 풀린 것을 볼 때까지** 잠금만으로는 마운트하지 않는다. CM 수몰 시작(submerged)은 계속 마운트한다.
    ///   억제 상태는 비영속(@State)이다 — 재실행은 드물고, 영속 키를 늘리면 purge 목록 규칙이 따라온다.
    static func lockSignal(waterLockOn: Bool, suppressedSinceExit: Bool) -> (counts: Bool, stillSuppressed: Bool) {
        guard waterLockOn else { return (false, false) }   // 풀림을 보면 억제를 푼다
        return (!suppressedSinceExit, suppressedSinceExit)
    }
}
