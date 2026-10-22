//
//  FreediveLateMaxDepth.swift
//  watch Watch App
//
//  늦게 도착한 HealthKit 수심 측정의 최대를 프리다이브 잠수 기록에 올릴 값 — 순수 판정.
//  권한 한계(약 6 m) 아래에서는 수심이 HealthKit 배달로만 오고, 몰려온 배치의 지난 측정(반환점 같은)은
//  수심 숫자가 되지 못한다. 그 값이 기록의 최대 수심에서 빠지면 로그가 실제보다 얕은 최대를 남긴다.
//

import Foundation

nonisolated enum FreediveLateMaxDepth {

    // pending: 센서 매니저가 적립한 '지난 측정'의 최대(consumePendingHistoricalMaxDepth).
    // inDiveHKMax: 진행 중인 잠수가 시작된 뒤에 측정된 HealthKit 값의 최대(잠수 중이 아니면 nil).
    // 결과는 둘 중 작은 값이다 — 앞 잠수의 늦은 배치가 이번 잠수의 최대가 되지 않게 이번 잠수의 측정을 넘지 않는다.
    // 어느 쪽이든 없거나 유한한 양수가 아니면 nil(올리지 않는다).
    static func value(pending: Double?, inDiveHKMax: Double?) -> Double? {
        guard let pending, let inDiveHKMax,
              pending.isFinite, inDiveHKMax.isFinite,
              pending > 0, inDiveHKMax > 0 else { return nil }
        return min(pending, inDiveHKMax)
    }
}
