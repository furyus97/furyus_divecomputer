//
//  ScubaDepthSignal.swift
//  watch Watch App
//
//  스쿠버 수심 숫자가 '지금 값'인가 — 순수 판정. 센서 상태(DiveTickPlanner.sensorStatus — SENSOR DELAY·SENSOR LOST와 같은 판정)에서
//  나오고, 원인 칩과 독립이다. 칩은 더 높은 경보(감압·NDL·ppO₂)에 자리를 내주므로(AlarmCauseChipPolicy) 칩만으로는 낡은 수심이
//  가려진다. 숫자는 낡으면 주의색(주황), 끊기면 위험색(빨강)이다 — 프리다이브 페이지가 같은 판정(FreediveDisplayRules.depthSignal)으로
//  이미 그렇게 그린다. 더 높은 경보색은 덮지 않는다(치명의 빨강은 그대로 빨강).
//

import Foundation

nonisolated enum ScubaDepthSignal: Int, Equatable {
    case live = 0
    case delayed = 1
    case lost = 2

    static func from(_ status: SensorStatus) -> ScubaDepthSignal {
        switch status {
        case .normal: return .live
        case .stale: return .delayed
        case .unavailable: return .lost
        }
    }

    /// 수심 숫자 색의 경보 수준(0 평상 · 1 주황 · 2 빨강) — 기본 경보 수준보다 낮추지 않는다.
    func alarmLevelRaw(base: Int) -> Int {
        max(base, rawValue)
    }
}
