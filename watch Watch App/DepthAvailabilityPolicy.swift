//
//  DepthAvailabilityPolicy.swift
//  watch Watch App
//
//  수심을 '지금 값'으로 보여도 되는가 — 순수 판정.
//  기준은 하나다: 마지막으로 수락한 측정이 얼마나 낡았는가(통합 신선도 시계의 나이).
//  워크아웃 상태·HealthKit 배달 주기·핸드오프 유예는 입력이 아니다.
//

import Foundation

enum DepthAvailabilityPolicy {

    // MARK: - 임계 (이 파일 한 곳에만 둔다)

    // 마지막 수락 측정이 이보다 낡으면 SENSOR DELAY(주의)의 입력이다(DiveSensorManager.isStale).
    // HealthKit만 수심을 주는 구간에서는 SENSOR LOST(30 s) 전까지 수심이 멈춘 것을 알리는 유일한 신호다.
    static let staleAfter: TimeInterval = 5

    // CoreMotion이 수심을 주는 구간. CM은 초당 여러 번 측정하므로 15초 침묵은 고장이다.
    static let cmPrimaryUnavailableAfter: TimeInterval = 15
    static let cmPrimaryOverlayAfter: TimeInterval = 15
    // HealthKit만 수심을 주는 구간(권한 한계 아래). 배달이 20초 주기여도 숫자를 가리지 않는다.
    static let hkPrimaryUnavailableAfter: TimeInterval = 30
    static let hkPrimaryOverlayAfter: TimeInterval = 60
    // 이번 다이브에 수심을 한 번도 받지 못했으면 보여 줄 측정이 없다.
    static let neverReceivedAfter: TimeInterval = 15
    // 한계에 고정된 CM 값과 견줄 HK 값의 최대 측정 나이. 더 낡은 HK 값은 지금 수심이 아니다.
    static let bandHKMaxMeasuredAge: TimeInterval = 5
    // CM이 권한 최대 수심을 알려 주지 않을 때의 기본값(얕은 수심 엔타이틀먼트).
    static let defaultCMMaximumDepth: Double = 6.0

    struct Verdict: Equatable {
        // SENSOR LOST, 프리다이브 샘플 중단, 센서 유실 자동 종료의 입력.
        let unavailable: Bool
        // 전체 화면 'NO DEPTH SENSOR'와 그 실패 햅틱. 켜지면 수심 숫자가 가려진다.
        let overlay: Bool
    }

    // overlay가 참이면 unavailable도 참이어야 한다 — 숫자를 가린 채 SENSOR LOST가 꺼져 있으면 안 된다.
    // 유한하지 않은 나이는 낡은 것으로 본다(값을 모르면 측정이 살아 있다고 말하지 않는다).
    static func decide(clockAge: TimeInterval, hkIsPrimary: Bool, receivedThisDive: Bool) -> Verdict {
        guard receivedThisDive else {
            let lost = exceeds(clockAge, neverReceivedAfter)
            return Verdict(unavailable: lost, overlay: lost)
        }
        if hkIsPrimary {
            return Verdict(unavailable: exceeds(clockAge, hkPrimaryUnavailableAfter),
                           overlay: exceeds(clockAge, hkPrimaryOverlayAfter))
        }
        return Verdict(unavailable: exceeds(clockAge, cmPrimaryUnavailableAfter),
                       overlay: exceeds(clockAge, cmPrimaryOverlayAfter))
    }

    private static func exceeds(_ age: TimeInterval, _ limit: TimeInterval) -> Bool {
        !(age <= limit)
    }

    // decide의 unavailable(SENSOR LOST)이 서기까지 남은 시간(s) — decide와 같은 한계를 읽는다. 한계를 넘었으면 음수, 딱 한계면 0(다음 틱에 선다),
    // 유한하지 않은 나이는 낡은 것으로 보아 -infinity다. 깊은 수심원 경고의 햅틱이 곧 울릴 SENSOR LOST를 비껴 가려고 읽는다(DeepSourceWarningHaptic).
    static func secondsUntilUnavailable(clockAge: TimeInterval, hkIsPrimary: Bool, receivedThisDive: Bool) -> TimeInterval {
        guard clockAge.isFinite else { return -.infinity }
        let limit = receivedThisDive ? (hkIsPrimary ? hkPrimaryUnavailableAfter : cmPrimaryUnavailableAfter) : neverReceivedAfter
        return limit - clockAge
    }

    // MARK: - 어느 구간인가

    // HK 주 구간: CM이 한계 접근·초과를 보고했거나, 마지막 수락 수심이 한계 대역 이상이다.
    // 마지막 수락이 HK라는 것만으로는 아니다 — 얕은 물에서 CM이 죽은 뒤 HK 샘플 하나가 오면 수영장 게이트(15 s)가 60 s로 밀린다.
    // CM의 침묵이나 `.sensorDepthError`만으로도 아니다 — 얕은 물에서 센서가 죽으면 15초에 알려야 한다.
    static func hkIsPrimary(cmState: CMDepthLimitState,
                            lastAcceptedDepth: Double,
                            cmMaximumDepth: Double?) -> Bool {
        if cmState == .approachingMaxDepth || cmState == .pastMaxDepth { return true }
        return !(lastAcceptedDepth < limitBandStart(cmMaximumDepth: cmMaximumDepth))
    }

    static func limitBandStart(cmMaximumDepth: Double?) -> Double {
        cmMaximum(cmMaximumDepth) * DepthSourceArbitration.nearAuthorizedLimitRatio
    }

    // CM이 알려 준 권한 최대 수심. 없거나 쓸 수 없는 값이면 기본값이다.
    static func cmMaximum(_ reported: Double?) -> Double {
        if let reported, reported.isFinite, reported > 0 { return reported }
        return defaultCMMaximumDepth
    }

    // MARK: - 한계에 고정된 CoreMotion 값

    // 권한 최대 수심 이상에서 같은 값이 이만큼 연달아 반복되면(같은 값 셋) 한계에 고정된 값이다.
    // 한 번의 반복은 고정으로 보지 않는다 — 그 수심에 가만히 머무는 다이버의 실측일 수 있다.
    static let cmPinnedRepeats = 2

    // CoreMotion 측정의 이어진 반복을 센다 — 순수 상태. 권한 최대 수심보다 얕은 값, 다른 값, 수심 없는 보고는 반복을 끊는다.
    // 같은 값이 이어진 구간의 **첫 측정 시각**(pinnedSince)을 함께 든다 — 고정 판정이 선 뒤에도 그 값은 그 시각부터 같은 값이었다.
    struct CMPinnedValue: Equatable {
        private(set) var lastDepth: Double? = nil
        private(set) var repeats = 0
        // 지금 값이 처음 나온 측정 시각(measuredAt을 넘기지 않은 호출이면 nil).
        private(set) var runStartedAt: Date? = nil

        var isPinned: Bool { repeats >= DepthAvailabilityPolicy.cmPinnedRepeats }
        // 고정된 값의 첫 측정 시각 — 고정이 아니면 nil.
        var pinnedSince: Date? { isPinned ? runStartedAt : nil }

        mutating func note(depth: Double?, maximumDepth: Double?, measuredAt: Date? = nil) {
            guard let depth, depth.isFinite else {
                self = CMPinnedValue()
                return
            }
            if !(depth < DepthAvailabilityPolicy.cmMaximum(maximumDepth)), lastDepth == depth {
                repeats += 1
            } else {
                repeats = 0
                runStartedAt = measuredAt
            }
            lastDepth = depth
        }
    }

    // MARK: - 한계 대역의 수심

    // CM이 수심을 주는 동안(수심이 있고 한계에 고정되지 않았다)에는 CM 값이 곧 수심이다 — HK는 이기지 않는다.
    // 한계에 고정된 CM 값(cmPinned)은 지금 수심이 아니다: 측정이 bandHKMaxMeasuredAge 안이고 더 깊은 HK가 그 값을 이긴다.
    // 단 그 HK 측정이 고정된 값의 **첫 측정 이후**에 잰 것이어야 한다(cmPinnedSince): 그 전의 HK는 다이버가 그 수심에 도착하기 전의 값이라,
    // 6 m 정지에 머무는 다이버에게 0.2~0.45 m 재하강으로 보인다.
    static func limitBandDepth(cm: Double, cmPinned: Bool, cmPinnedSince: Date? = nil,
                               hk: Double?, hkMeasuredAt: Date?, now: Date) -> Double {
        guard cmPinned, let hk, hk.isFinite, let hkMeasuredAt,
              now.timeIntervalSince(hkMeasuredAt) <= bandHKMaxMeasuredAge else { return cm }
        if let cmPinnedSince, hkMeasuredAt < cmPinnedSince { return cm }
        return max(cm, hk)
    }

    // MARK: - HK 샘플의 신선도 시각

    // 측정 나이가 liveMaxAge 이하면 수신 시각, 더 낡았으면 '측정 시각 + liveMaxAge'를 찍는다.
    // 늦게 온 측정을 수신 시각으로 찍으면 지연을 알리는 표시가 사라지고,
    // 측정 시각 그대로 찍으면 정상 배달에서도 SENSOR DELAY가 깜빡인다.
    static func hkFreshnessStamp(receivedAt now: Date, measuredAt: Date, liveMaxAge: TimeInterval) -> Date {
        let age = now.timeIntervalSince(measuredAt)
        if age <= liveMaxAge { return now }
        return min(now, measuredAt.addingTimeInterval(liveMaxAge))
    }
}
