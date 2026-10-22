//
//  SparseAscentRate.swift
//  watch Watch App
//
//  상승속도의 원천 선택 — 순수 상태. 원천은 **수락한 수심을 준 출처** 하나가 정한다(틈새 크기가 아니다).
//   · CoreMotion이 수심: 엔진은 1 Hz 틱 차분 + EMA를 쓴다. CM 측정이 빠지거나 늦어도 원천은 그대로다.
//   · HealthKit이 수심(CM이 수심을 주지 않는 구간 — 권한 한계 아래, 또는 한계 대역에서 CM이 수심 없음·한계 고정):
//     HK 측정끼리만 재는 속도. 최신 측정의 baselineSeconds(9 s) 앞 수심을 두 측정 사이의 선형 보간으로 구해 그것과 잰다 —
//     배달 주기가 어떻든 간격은 정확히 9 s라서 손목 한 번(0.6 m)이 7.5 m/min 상승 위에서 경고 문턱(12 m/min)을 넘지 못한다.
//     측정 열이 9 s보다 짧으면 가장 오래된 측정과 잰다.
//   · HK → CM(CM이 다시 수심을 주는 첫 측정): 최대 handoffSeconds(3 s) 동안은 HK 구간의 판독이 이어진다. 창은 앞 CM 측정 뒤 흐른 시간이다(1~3 s) —
//     수심 없는 보고 한 번에 스친 HK 수락 뒤의 전환은 오프셋 계단뿐이라 짧게 끝난다. CM 침묵이 길었다면 HK가 수심이던 시간보다 길다. 그 속도는 붙잡은 값이 아니다 —
//     새 HK 측정이 도착하는 동안 열에서 다시 재고, 5 s 넘게 도착하지 않았으면 모른다('--'). 모르는 동안은 필터가 마지막 HK 계단에서
//     CM 값으로 옮겨 가는 틱 차분을 읽지 않되 staleHandoffSeconds(1 s)까지만이다(CM이 매초 수심을 주는데 3 s를 비우지 않는다).
//     창이 끝나면 틱 차분이 이어받는다.
//   · CM → HK: HK 기준 속도가 곧바로 적용된다. 측정 열(수심을 누가 주든 새 HK 측정마다 쌓인다 — 펌프가 4 m부터 돌아 한계에
//     닿기 전에 따뜻하다)에 12 s 안의 측정이 둘 미만일 때만 직전 CM 측정이 쌍 하나를 연다.
//  속도를 모르는 경우(unknown): HK가 수심이면 새 HK 측정이 unknownAfterSeconds(5 s) 넘게 도착하지 않았거나 쌍이 아직 없을 때,
//  CM이 수심이면 수락 측정이 5 s 넘게 도착하지 않았을 때(호출부의 depthHeld). 표시는 '--', 경보는 AscentAlarmHold가
//  이미 선 경고·치명만 25 s까지 유지한다.
//

import Foundation

nonisolated struct SparseAscentRate: Equatable {

    // HK 측정끼리 속도를 재는 고정 간격. 7.5 m/min 상승에 손목이 r만큼 뜬 한 번의 쌍은 a + r·60/B m/min으로 읽힌다 —
    //   경고 문턱(12 m/min) 아래에 두려면 0.6 m는 B > 8 s가 필요하다(5 s → 14.7, 6 s → 13.5, 9 s → 11.5). 오너 조정 항목.
    static let baselineSeconds: TimeInterval = 9
    // HK → CM 전환 뒤 HK 기준 속도를 쓰는 시간의 상한. 이 안에서 필터는 HK와 CM의 수심 차(오프셋·지연)를 따라간다.
    static let handoffSeconds: TimeInterval = 3
    // 전환 창의 하한 — HK가 수심이던 시간이 이보다 짧아도 필터가 계단을 따라갈 한 틱은 준다.
    static let handoffMinSeconds: TimeInterval = 1
    // 새 HK 측정이 5 s 넘게 오지 않은 채 전환할 때 속도를 모르는 시간. 그 뒤는 틱 차분이다 —
    //   곧바로 읽으면 마지막 HK 계단(낡을수록 크다)을 따라가는 필터 출력이 정상 상승 6.6 m 전환에서 거짓 경고를 낸다(HK 주기 8~20 s 재생 3 %).
    static let staleHandoffSeconds: TimeInterval = 1
    // CM → HK에서 직전 CM 측정이 쌍을 열 수 있는 조건: 새 HK 측정 앞 이 시간 안의 HK 측정이 둘 미만이다.
    static let seedWindowSeconds: TimeInterval = 12
    // 쌍을 여는 CM 측정은 새 HK 측정보다 이만큼 이상 앞서야 한다(몇 십 ms 간격의 쌍이 큰 속도로 읽히지 않게).
    static let seedMinSeconds: TimeInterval = 1
    // 새 HK 측정이 이만큼 도착하지 않으면 속도를 모른다(DepthAvailabilityPolicy.staleAfter와 같은 5 s).
    static let unknownAfterSeconds: TimeInterval = DepthAvailabilityPolicy.staleAfter
    // 기준 후보로 남기는 HK 측정의 나이(초)와 개수. 창 밖의 가장 가까운 측정 하나는 남긴다(배달 주기가 길어도 쌍이 있게).
    private static let historySeconds: TimeInterval = 30
    private static let historyLimit = 40

    enum Source: Equatable {
        case coreMotion
        case healthKit
    }

    struct Point: Equatable {
        let depth: Double
        let at: Date
    }

    // 이번 틱에 엔진이 쓸 속도.
    struct Reading: Equatable {
        // m/s, 양수 = 하강. nil이면 틱 차분(CoreMotion이 수심). 속도를 모르면 0이다.
        let rateMps: Double?
        // 속도를 모른다 — ASC RATE는 0이 아니라 '--'다.
        let unknown: Bool
        // 마지막으로 잰 속도(m/s) — 켜진 상승 경고·치명을 다음 측정이 반증할 때까지 유지하는 데만 쓴다(AscentAlarmHold).
        let pairRateMps: Double?
    }

    private(set) var source: Source = .coreMotion
    private(set) var hkHistory: [Point] = []
    private(set) var hkRateMps: Double? = nil
    // 마지막 새 HK 측정이 도착한 시각(systemUptime).
    private(set) var lastHKArrival: TimeInterval? = nil
    // 수심이었던 마지막 CM 측정(엔진 수심 단위).
    private(set) var lastCM: Point? = nil
    // HK → CM 전환 구간이 시작된 시각(systemUptime)과 길이(초). 전환 중이 아니면 nil.
    private(set) var handoffStartedAt: TimeInterval? = nil
    private(set) var handoffLength: TimeInterval = SparseAscentRate.handoffSeconds

    // 새 HealthKit 측정 하나(엔진 수심 단위, 측정 시각, arrivedAt = 지금의 systemUptime) — 수심을 누가 주든 쌓는다.
    // 앞 측정보다 새롭지 않거나 수심이 유한하지 않으면 무시한다.
    mutating func noteHKMeasurement(depth: Double, measuredAt: Date, arrivedAt: TimeInterval) {
        guard depth.isFinite, measuredAt > (hkHistory.last?.at ?? .distantPast) else { return }
        hkHistory.append(Point(depth: depth, at: measuredAt))
        if let first = hkHistory.firstIndex(where: { measuredAt.timeIntervalSince($0.at) <= Self.historySeconds }), first > 1 {
            hkHistory.removeFirst(first - 1)
        }
        if hkHistory.count > Self.historyLimit { hkHistory.removeFirst(hkHistory.count - Self.historyLimit) }
        hkRateMps = Self.baselineRate(hkHistory)
        lastHKArrival = arrivedAt
    }

    // 수락한 수심이 CoreMotion 측정이다(엔진 수심 단위, 측정 시각). 앞 CM 측정보다 새롭지 않으면 무시한다.
    // HK가 수심이던 중이면 이 측정이 전환 구간을 연다 — 길이는 앞 CM 측정 뒤 흐른 시간이고 1~3 s다(CM 침묵이 길었다면 HK가 수심이던 시간보다 길다). 앞 CM 측정이 없으면 3 s.
    mutating func noteCMOwnsDepth(depth: Double, measuredAt: Date, arrivedAt: TimeInterval) {
        let previous = lastCM
        guard depth.isFinite, measuredAt > (previous?.at ?? .distantPast) else { return }
        lastCM = Point(depth: depth, at: measuredAt)
        if source == .healthKit {
            source = .coreMotion
            handoffStartedAt = arrivedAt
            handoffLength = previous.map { min(Self.handoffSeconds, max(Self.handoffMinSeconds, measuredAt.timeIntervalSince($0.at))) } ?? Self.handoffSeconds
        }
    }

    // 수락한 수심이 HealthKit 측정이다(그 측정은 noteHKMeasurement로 이미 열에 들어 있다). CM이 수심이던 중이면 속도가 곧바로 HK 기준이 된다.
    mutating func noteHKOwnsDepth() {
        if source == .coreMotion { seedFromLastCM() }
        source = .healthKit
        handoffStartedAt = nil
    }

    // CM → HK에서 열에 12 s 안의 측정이 둘 미만이면 직전 CM 측정을 쌍으로 연다. 하강(HK가 CM보다 깊다)이고 1 s 넘게 떨어진 측정과만 —
    // 두 출처의 편차(HK가 얕은 쪽)가 상승으로 읽히지 않게.
    private mutating func seedFromLastCM() {
        guard let newest = hkHistory.last, let cm = lastCM,
              hkHistory.filter({ newest.at.timeIntervalSince($0.at) <= Self.seedWindowSeconds }).count < 2 else { return }
        let gap = newest.at.timeIntervalSince(cm.at)
        guard newest.depth >= cm.depth, gap >= Self.seedMinSeconds, gap <= Self.historySeconds,
              !hkHistory.contains(where: { $0.at == cm.at }) else { return }
        hkHistory.append(cm)
        hkHistory.sort { $0.at < $1.at }
        hkRateMps = Self.baselineRate(hkHistory)
    }

    // 최신 측정 대 baselineSeconds 앞 수심(두 측정 사이 선형 보간). 그만큼 앞선 측정이 없으면 가장 오래된 측정.
    static func baselineRate(_ history: [Point]) -> Double? {
        guard history.count >= 2, let newest = history.last else { return nil }
        let target = newest.at.addingTimeInterval(-baselineSeconds)
        if let i = history.lastIndex(where: { $0.at <= target }), i + 1 < history.count {
            let a = history[i], b = history[i + 1]
            let span = b.at.timeIntervalSince(a.at)
            guard span > 0 else { return nil }
            let fraction = target.timeIntervalSince(a.at) / span
            let reference = a.depth + (b.depth - a.depth) * fraction
            return (newest.depth - reference) / baselineSeconds
        }
        let oldest = history[0]
        let span = newest.at.timeIntervalSince(oldest.at)
        guard span > 0 else { return nil }
        return (newest.depth - oldest.depth) / span
    }

    // now: 지금의 systemUptime. depthHeld: 수락 측정이 staleAfter 넘게 도착하지 않았다(DiveSensorManager.isDepthHeld) — CoreMotion 쪽의 '모름'.
    func reading(now: TimeInterval, depthHeld: Bool) -> Reading {
        switch source {
        case .coreMotion:
            if !depthHeld, let started = handoffStartedAt {
                let healthKit = healthKitReading(now: now)
                if now - started < (healthKit.unknown ? min(handoffLength, Self.staleHandoffSeconds) : handoffLength) { return healthKit }
            }
            return Reading(rateMps: nil, unknown: depthHeld, pairRateMps: nil)
        case .healthKit:
            return healthKitReading(now: now)
        }
    }

    // HK 기준 속도 — 새 HK 측정이 unknownAfterSeconds 안에 도착했을 때만 안다. 아니면 0 · '모름'이다(전환 창 안에서는 staleHandoffSeconds까지만 —
    // 필터가 마지막 HK 계단에서 CM 값으로 옮겨 가는 동안의 틱 차분을 읽지 않는다).
    private func healthKitReading(now: TimeInterval) -> Reading {
        guard let rate = hkRateMps else { return Reading(rateMps: 0, unknown: true, pairRateMps: nil) }
        let arrived = lastHKArrival.map { now - $0 <= Self.unknownAfterSeconds } ?? false
        return Reading(rateMps: arrived ? rate : 0, unknown: !arrived, pairRateMps: rate)
    }

    mutating func reset() {
        self = SparseAscentRate()
    }
}

// 마지막 측정 속도로 켜진 상승 경보를 다음 측정이 반증할 때까지 유지할지(순수).
// 새 측정이 staleAfter 넘게 도착하지 않으면 속도는 모른다(0). 그 5 s가 지났다는 이유만으로 선 경고·치명을 내리면
// 20 s 배달에서 진짜 급상승의 경보가 배달마다 5 s만 산다. 경보가 이미 서 있을 때만 유지한다(새 경보를 만들지 않는다) —
// 상한은 일상 배달 주기(SENSOR DELAY 에피소드 판정과 같은 25 s)라, 배달이 끊긴 채 멈춘 다이버에게 경보가 남지 않는다.
nonisolated enum AscentAlarmHold {
    static let maxDeliveryAge: TimeInterval = 25

    static func keptRateMps(pairRateMps: Double?, held: Bool, deliveryAge: TimeInterval, ascentWarningOrCriticalActive: Bool) -> Double? {
        guard held, ascentWarningOrCriticalActive, let pairRateMps, pairRateMps < 0,
              deliveryAge.isFinite, deliveryAge <= maxDeliveryAge else { return nil }
        return pairRateMps
    }
}
