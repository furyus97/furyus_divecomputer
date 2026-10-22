//
//  HKDepthAcceptance.swift
//  watch Watch App
//
//  HealthKit 수심 측정 하나를 수락할 때 화면·엔진의 원시 수심(rawDepth)이 될 값 — 순수 판정.
//  측정 나이 가드(20 s), CoreMotion 우선 keep-alive(cmLiveSeconds), '더 새로운가' 가드를 지난 측정에만 부른다(DiveSensorManager.ingestHKDepth).
//  CoreMotion이 cmLiveSeconds 안에 수심을 줬으면 호출부가 이 판정에 오지 않는다 — 답은 0 근처 거부이거나 HK 측정 그 자체다.
//  지난 값과의 최대·최소를 취하지 않는다 — 그렇게 하면 6 m 아래의 수심이 마지막 CoreMotion 값에 묶인다.
//

import Foundation

enum HKDepthAcceptance {

    enum Outcome: Equatable {
        // CoreMotion에서 넘어오는 순간의 0 근처 값 — 센서 갭 노이즈로 보고 버린다(수심도 신선도 시계도 갱신하지 않는다).
        case discardNearZero
        case accept(depth: Double, source: DepthSource)
    }

    // CoreMotion이 이 시간 넘게 값을 주지 않으면 HK가 수심이다. 그보다 짧은 침묵은 CM이 아직 수심의 출처다(keep-alive 한도).
    static let cmLiveSeconds: TimeInterval = 3.0

    // 0 근처로 보는 상한. 얕은 앵커는 0.3 m, 깊은 앵커는 앵커의 10 %(0.5~0.8 m).
    static func nearZeroThreshold(forAnchor anchorDepth: Double) -> Double {
        guard anchorDepth > 0.0 else { return 0.3 }
        if anchorDepth <= 2.0 { return 0.3 }
        return min(0.8, max(0.5, anchorDepth * 0.10))
    }

    // CoreMotion에서 넘어오는 순간의 0 근처 값인가. 수심으로 쓰지 않고, 'CM이 멈춘 뒤 HK 수심이 왔다'로도 세지 않는다(깊은 수심원 경고).
    static func isNearZeroNoise(latest: Double, anchor: Double, cmAge: TimeInterval, cmRequiresFallback: Bool) -> Bool {
        (cmAge < 5.0 || cmRequiresFallback) && anchor > 1.0 && latest <= nearZeroThreshold(forAnchor: anchor)
    }

    // latest: 수락할 HK 측정(m). anchor: 직전까지의 수심(원시·필터 출력 중 가장 깊은 값). cmAge: 마지막 CoreMotion 수심 뒤 흐른 시간.
    //  - CM 5초 안(또는 한계 대역)이고 앵커가 1 m보다 깊으면 0 근처 HK는 버린다.
    //  - 그 밖에는 HK 측정이 수심이다(한계 대역·CM 침묵·CM이 3초 넘게 수심을 주지 않는 모든 경우 — 섞지 않는다).
    static func decide(latest: Double, anchor: Double, cmAge: TimeInterval, cmRequiresFallback: Bool) -> Outcome {
        if isNearZeroNoise(latest: latest, anchor: anchor, cmAge: cmAge, cmRequiresFallback: cmRequiresFallback) {
            return .discardNearZero
        }
        return .accept(depth: latest, source: .hk)
    }
}
