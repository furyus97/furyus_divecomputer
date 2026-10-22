//
//  RuntimeSessionStartPolicy.swift
//  watch Watch App
//
//  v2.1.2 (2026-09-26, 오너 실기기 보고 — 2.1.1 판매 빌드):
//   "Ready에서 크라운을 길게 눌러 해제해도 다시 잠긴다. 다이빙 화면에서도 길게 눌러도 바로 풀리지 않는다."
//
//  원인(Apple 'Accessing submersion data', 2026-09-26 원문 확인):
//   · "Starting an extended runtime session automatically enables Water Lock on the watch."
//   · 세션은 앱이 끝내거나, **착용자가 워터락을 끄거나**, 물 밖에 10분 이상 있으면 끝난다.
//  이 앱은 Ready·다이빙·프리다이브·센서 상실 hold 중 세션이 끝나면 곧바로 다시 시작했다 — 종료 알림 경로와
//  매초 틱의 ensureRuntimeSessionActive(5초 쿨다운) 두 곳에서. 그래서 착용자의 해제 → 세션 종료 → 재시작 →
//  워터락 자동 재잠금이 1초 안에(또는 5초 뒤에) 일어나, Ready 종료·수면 다이빙 종료(A)·프리다이브 종료 확인이
//  모두 해제를 보지 못했다. 2.1.1의 판정(OS 레벨·seen 래치)은 옳았지만, 해제 자체가 되돌려지고 있었다.
//
//  규칙: 착용자가 워터락을 **풀었고** 다이버가 물속이라는 근거가 없으면 세션을 (재)시작하지 않는다.
//   · 물속(스쿠버 다이빙 중 수심 > 1.2 m, NaN은 깊은 쪽 · 물속 마운트가 켠 Ready가 물 접촉 중 · Ready 수심 > 1.2 m ·
//     프리다이브 잠수 중)이면 지금처럼 재시작한다 — 물속의 재잠금은 물이 누르는 오터치를 막는다.
//   · 센서 상실 hold와 수중 재부팅 복구 대기는 수심을 모른다 — 착용자의 의사(해제)를 따른다.
//     두 상태의 keep-alive는 HK 다이브 워크아웃이 맡는다.
//   · 래치는 OS 워터락이 다시 잠기면(착용자·앱의 재잠금, 입수 시 DidBegin 재잠금) 풀리고, Ready·다이빙·프리다이브
//     시작과 종료 때 초기화된다.
//

import Foundation

enum RuntimeSessionStartPolicy {

    /// OS 워터락 관측값으로 '착용자가 풀었다' 래치를 갱신한다.
    ///   잠김 → 풀림 엣지면 true, 다시 잠기면 false, 그 밖에는 유지한다.
    ///   `previousOSLocked`가 nil(아직 관측 전)이면 엣지가 아니다 — 한 번도 잠긴 적 없는 상태의 '풀림'은 해제가 아니다.
    static func wearerReleaseLatch(previousOSLocked: Bool?, osLocked: Bool, released: Bool) -> Bool {
        if osLocked { return false }
        if previousOSLocked == true { return true }
        return released
    }

    /// 언더워터 런타임 세션을 (재)시작해도 되는가. 시작은 워터락을 자동으로 켠다.
    static func mayStart(wearerReleasedLock: Bool, diverUnderwater: Bool) -> Bool {
        !wearerReleasedLock || diverUnderwater
    }

    /// 다이버가 물속이라는 근거가 있는가 — 세션 재시작(=재잠금)을 허용하는 유일한 조건.
    ///   - scubaDiving: 스쿠버 다이브가 살아 있다(isDiving).
    ///   - calcDepth: Kalman 출력. NaN·무한은 깊은 쪽(ScubaSurfaceEndPolicy와 같은 규약).
    ///   - readyHeldInWater: 물속 마운트가 켠 Ready가 물 접촉 중(UnderwaterAutoMount.holdsReadyInWater).
    ///   - freediveSubmerged: 프리다이브 엔진이 잠수 중(phase == .diving 또는 수동 잠수).
    ///   hold·복구 대기는 입력에 없다 — 수심을 모르므로 근거가 될 수 없다.
    static func diverUnderwater(scubaDiving: Bool, readyMode: Bool, calcDepth: Double,
                                readyHeldInWater: Bool, freediveSubmerged: Bool,
                                reDescentDepth: Double) -> Bool {
        let deep = !calcDepth.isFinite || calcDepth > reDescentDepth
        if scubaDiving { return deep }
        if readyMode { return readyHeldInWater || deep }
        return freediveSubmerged
    }
}

/// v2.1.2 (2026-09-26, 오너 실기기 보고: 다이빙 화면에 들어가면 '워크아웃 시작 실패 — 백업 컴퓨터' 알림이 잠깐 떴다 사라짐):
///   비정상 종료(크래시·강제 종료) 뒤 시스템에 남은 .underwaterDiving 워크아웃이 새 세션 시작을 막을 수 있다 —
///   이 앱은 `handleActiveWorkoutRecovery`도 `recoverActiveWorkoutSession`도 쓰지 않았다. 워터락 재잠금 때문에
///   끝나지 못한 다이브가 앱 종료로 끝나면 바로 이 상태가 된다. 워크아웃을 새로 만들기 전에 남은 세션을 회수해
///   최근 것(같은 다이브의 복구일 수 있음)은 이어 쓰고, 오래된 것은 저장하고 끝낸 뒤 새로 시작한다.
enum LingeringWorkoutPolicy {
    enum Decision: Equatable { case adopt, endThenStart }

    /// 이어 쓸 수 있는 최대 경과 — 한 다이브(수중 재부팅 복구 포함)보다 충분히 길고, 지난 다이브의 워크아웃을
    ///   다음 다이브에 이어 붙여 건강 기록이 몇 시간짜리 하나로 뭉치는 일은 막는다.
    static let maxAdoptAge: TimeInterval = 3 * 3600

    static func decide(startDate: Date?, now: Date) -> Decision {
        guard let start = startDate else { return .endThenStart }
        let age = now.timeIntervalSince(start)
        return (age >= 0 && age <= maxAdoptAge) ? .adopt : .endThenStart
    }

    /// 앱이 시스템에 의해 다시 실행돼 `handleActiveWorkoutRecovery`를 받았을 때, 여기서 바로 정리할지.
    ///   스쿠버 다이브(diving/surfacing)나 프리다이브 세션이 영속돼 있으면 DiveMainView의 복구·재개 경로가
    ///   startDiveWorkout → 회수·채택을 한다. 그 밖(다이브가 이미 끝났는데 워크아웃만 남음)은 저장하고 끝낸다.
    static func appDelegateShouldEnd(persistedDiveState: String?, freediveSessionActive: Bool) -> Bool {
        if freediveSessionActive { return false }
        return !(persistedDiveState == "diving" || persistedDiveState == "surfacing")
    }
}
