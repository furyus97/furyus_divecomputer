//
//  DiveCountdownLogic.swift
//  watch Watch App
//
//  비행금지·감압 위반 락아웃 카운트다운의 순수 판정 — 테스트 가능 단위.
//
//  v1.1.7 (2026-09 구조 정리): tick1s()(1,131줄) 안에는 단위 테스트로 도달할 수 있는 지점이
//    하나도 없었다(전 테스트 파일에서 tick1s 호출 0건 — 테스트들은 "mirrors DiveMainView.tick1s"라고
//    주석에 적고 로직을 손으로 복제한다). 복제된 로직은 조용히 갈라진다.
//    이 파일은 저장소에 이미 있는 DiveEndPromptLogic과 같은 패턴이다 —
//    뷰 상태에 의존하지 않는 '판정'만 순수 함수로 뽑아 실제로 테스트한다.
//    산식·임계는 그대로이며, tick1s는 이 함수의 결과를 상태에 반영하기만 한다.
//

import Foundation

#if os(watchOS)

enum DiveCountdownLogic {

    /// 카운트다운 한 틱의 결과.
    struct Tick: Equatable {
        /// 화면에 표시할 잔여 초 (0 = 만료/비활성)
        let remainingSeconds: Int
        /// 만료되어 저장된 종료 시각을 지워야 하는가
        let shouldClearDeadline: Bool
        /// 이번 틱에 '만료' 전이가 일어났는가 (로그/햅틱 1회 발화용)
        let didExpire: Bool
    }

    /// 종료 시각(Unix epoch 초) 기반 카운트다운.
    ///
    /// - `deadline <= 0`이면 비활성 — 잔여 0, 아무것도 지우지 않는다(이미 정리된 상태).
    /// - 잔여가 남았으면 내림한 정수 초를 표시한다.
    /// - 잔여가 0 이하면 만료 — 잔여 0, 저장된 종료 시각을 지우고, 만료 전이를 1회 알린다.
    ///
    /// 경계 규약: `remaining == 0`은 만료로 본다(표시가 0에 도달한 순간 해제).
    static func tick(deadlineEpoch: Double, now: Double) -> Tick {
        guard deadlineEpoch > 0 else {
            return Tick(remainingSeconds: 0, shouldClearDeadline: false, didExpire: false)
        }
        let remaining = deadlineEpoch - now
        if remaining > 0 {
            return Tick(remainingSeconds: Int(remaining), shouldClearDeadline: false, didExpire: false)
        }
        return Tick(remainingSeconds: 0, shouldClearDeadline: true, didExpire: true)
    }
}

#endif
