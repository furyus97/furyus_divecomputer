//
//  DepthSpikeHold.swift
//  watch Watch App
//
//  얕은 방향의 급변(한 틱에 >2 m 상승)을 스파이크 후보로 붙잡는 시간 — 순수 판정.
//  틱 수만 세면 보간 주기에 따라 붙잡는 시간이 달라진다: 10 Hz에서 1 s인 10틱이 손목을 내린 4 Hz(AOD·저전력)에서는 2.5 s라,
//  CoreMotion이 돌아온 뒤에도 낡은(더 깊은) 수심이 그만큼 '지금 값'으로 보이다가 한 번에 뛴다.
//

import Foundation

nonisolated enum DepthSpikeHold {
    // 연속 거부 틱 상한(10 Hz에서 약 1 s).
    static let maxRejectedTicks = 10
    // 거부 구간의 첫 틱부터 이 시간이 지나면 보간 주기와 무관하게 받아들인다.
    static let maxHoldSeconds: TimeInterval = 1.0

    // rejectedTicks: 이번 틱을 포함한 연속 거부 틱 수. heldSeconds: 첫 거부 틱부터 이번 틱까지 흐른 시간.
    static func forcesAccept(rejectedTicks: Int, heldSeconds: TimeInterval) -> Bool {
        rejectedTicks >= maxRejectedTicks || heldSeconds >= maxHoldSeconds
    }
}
