//
//  V5AscentReadout.swift
//  watch Watch App
//
//  v2.1 (2026-09-22, 워치 디자인 점검에서 발견한 계기 결함 2건) — 상승 속도 판독값의 순수 결정 로직.
//
//  1. **멈춘 다이버에게 0이 아닌 상승 속도가 계속 표시됐다.**
//     화면은 엔진 값이 ~0일 때 '화면에 그려진 수심의 변화'로 직접 계산한 값으로 폴백한다(디버그 모드에서 화살표를
//     살리려고 넣은 경로). 그 값은 수심이 **변할 때만** 갱신되므로, 수심이 멈추면 마지막 값에 영원히 고정된다.
//     수면에 올라와 0.0 m로 고정되는 순간이 정확히 그 경우다 — 엔진은 0을 주는데(수면 데드존) 화면은 마지막 상승의
//     속도·위쪽 화살표·경고색을 다이브가 끝날 때까지 들고 있었다. 시뮬레이터에서 재현: 수면 0 m에서 2분 넘게
//     `340 m/min ↑` 빨강. 폴백은 **최근에 갱신됐을 때만** 쓴다.
//
//  2. **3자리 값에서 계기 글자가 잘렸다.**
//     피트 사용자는 100 ft/min(= 30.5 m/min)부터 3자리다 — 빠른 하강에서도 흔하고, 급상승 알람 구간에서는 거의 항상이다.
//     히어로는 단위가 `ft/m…`로, 정보 리스트는 **값 자체가 `1…`로** 잘렸다(시뮬레이터 재현). 두 행의 폭 예산이
//     2자리 값만 가정하고 있었다. `lineLimit(1)` + `minimumScaleFactor`는 잘림을 막아 주지 않는다 — 어느 글자를 줄일지는
//     SwiftUI가 정하고, 실제로 값을 버리고 단위를 남겼다. 그래서 자릿수로 글자 크기 단계를 **직접** 정하고, 값은
//     fixedSize로 고정한다(줄어들 수 있는 것은 단위뿐). 표시값은 999에서 포화한다 — GTR과 같은 이유(폭 예산이 값에
//     따라 변하지 않게). 1000 ft/min(305 m/min)은 사람이 낼 수 없는 속도다.
//
//  색·알람 임계는 m/min 원시값 그대로다 — 여기서는 '무엇을 그리는가'만 정한다.
//

import Foundation
import CoreGraphics

enum V5AscentReadout {

    // MARK: - 1. 출처

    /// 화면 자체 계산값(폴백)이 '살아 있다'고 보는 최대 나이. 수심이 움직이는 동안 그 값은 10 Hz 보간으로 계속
    /// 갱신되므로 2초 동안 갱신이 없었다면 다이버는 멈춰 있다.
    static let localFallbackMaxAgeSec: TimeInterval = 2.0

    /// 표시에 쓸 상승 속도(m/s, 양수 = 하강). 엔진 값이 우선이고, 엔진이 ~0일 때만 **신선한** 폴백을 쓴다.
    /// localAllowed가 거짓이면(계단 수심 — 엔진이 측정 쌍의 속도를 쓰는 구간) 폴백을 쓰지 않는다.
    static func effectiveRateMps(engineMps: Double, localMps: Double, localAgeSec: TimeInterval,
                                 localAllowed: Bool = true) -> Double {
        if abs(engineMps) > 0.01 { return engineMps }
        guard localAllowed else { return 0 }
        // 나이가 음수(시계 되감김)이거나 NaN이면 신선하다고 볼 근거가 없다.
        guard localAgeSec >= 0, localAgeSec <= localFallbackMaxAgeSec else { return 0 }
        return localMps
    }

    // MARK: - 1b. 화면이 그린 수심에서 만드는 자체 속도(폴백의 입력)

    // 화면이 그린 수심이 바뀔 때마다 갱신하는 자체 속도(m/s, 양수 = 하강, EMA 0.5). 낡은 속도를 남기지 않는다.
    //   · 그릴 수 있는 때(allowed)만 배운다 — 엔진이 속도를 모른다고 하거나('--') 측정 속도로 읽는 동안 그린 수심의 변화(HK → CM 전환의
    //     계단을 필터가 따라가는 틱들)는 엔진이 일부러 읽지 않은 것이다. 배워 두면 창이 끝난 첫 틱들에 엔진 ~0 위로 그 꼬리가 상승 화살표·
    //     경고색으로 그려진다(4 Hz에서 3~5 s). 못 그리는 틱은 기준만 다시 잡고 속도를 0으로 둔다.
    //   · 5 s 넘게 멈췄다 움직이면 그 사이의 변화는 속도가 아니다 — 기준을 다시 잡으면서 속도도 버린다(기준 시각만 다시 찍으면
    //     낡은 값이 신선해 보인다).
    struct LocalRate: Equatable {
        private(set) var previousDepth: Double = -1
        private(set) var previousAt: Date
        private(set) var rateMps: Double = 0

        init(at: Date = Date()) { previousAt = at }

        mutating func note(depth: Double, at now: Date, allowed: Bool = true) {
            let dt = now.timeIntervalSince(previousAt)
            if !allowed || previousDepth < 0 || dt <= 0 || dt > 5 {
                previousDepth = depth
                previousAt = now
                rateMps = 0
                return
            }
            // 너무 짧은 간격(< 0.1 s)은 노이즈다.
            guard dt >= 0.1 else { return }
            rateMps = rateMps * 0.5 + (depth - previousDepth) / dt * 0.5
            previousDepth = depth
            previousAt = now
        }

        func age(at now: Date) -> TimeInterval { now.timeIntervalSince(previousAt) }
    }

    // MARK: - 2. 표시값과 글자 크기 단계

    static let maxDisplayValue = 999

    /// 표시 정수 — 사용자 단위로 변환된 값을 받아 절댓값 반올림, 999 포화.
    static func displayInt(_ displayValue: Double) -> Int {
        guard displayValue.isFinite else { return 0 }
        return min(maxDisplayValue, Int(abs(displayValue).rounded()))
    }

    struct Fit: Equatable {
        let value: CGFloat
        let unit: CGFloat
        let arrow: CGFloat
    }

    /// 히어로 ASC RATE 칸. 2자리까지는 시안 크기 그대로, 3자리에서 한 단계 내린다.
    /// 기준은 **시안의 2자리 배치**다: 캡처 실측에서 `36 m/min ↑`은 칸의 콘텐츠 상자를 정확히 채운다(오른쪽 끝 x 190.5,
    /// 헤어라인 끝 198.7). 3자리 단계는 그 배치보다 넓지 않게 잡는다 — 그러면 같은 칸에 들어간다(테스트가 같은 자로 잰다).
    static func heroFit(valueText: String) -> Fit {
        valueText.count >= 3 ? Fit(value: 15, unit: 8, arrow: 11) : Fit(value: 17, unit: 9, arrow: 15)
    }

    /// 정보 리스트 값 열. 단위 8pt는 이 앱의 하한이다 — 3자리일 때만 내려간다. 기준은 히어로와 같다(시안의 2자리 배치).
    static func listFit(valueText: String) -> Fit {
        valueText.count >= 3 ? Fit(value: 18, unit: 8, arrow: 11) : Fit(value: 22, unit: 9, arrow: 14)
    }
}
