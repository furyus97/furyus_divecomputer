//
//  DeepSourceWarning.swift
//  watch Watch App
//
//  권한 한계(약 6 m) 아래에서 새 수심이 한참 오지 않을 때만 다이버에게 알린다 — 순수 판정.
//  워크아웃 시작 실패 자체는 알리지 않는다: 시작 실패는 수심이 없다는 뜻이 아니고, 갑판에서는 증명되지 않은 주장이다.
//  말하는 내용은 '새 수심 측정이 오지 않는다'뿐이다(수심이 안 보인다·워크아웃이 실패했다는 단정이 아니다).
//
//  2.2.2 (160, 오너 승인 — 중국 프리다이버의 제보 '10 m 근처에서 수심을 얻을 수 없다는 알림이 떴고 몇 초 뒤 수심이 왔으며 로그는 11.3 m까지 갔다'):
//    종전(159까지)은 HealthKit이 주 소스가 된 지 8 s에 알렸다. 그런데 HK 주 소스는 5.4 m(CM 최대 6.0 × 0.9)에서 시작하고 CoreMotion은 6.6 m까지
//    아직 살아 있으며, 139의 실로그에서 한계 아래 첫 HK 값은 CM이 멈춘 11 s 뒤에 왔다 — 0.5 m/s 하강이면 6 m 아래 약 4 m에서 알림이 떴고
//    대부분 거짓이었다. 프리다이브는 잠수마다 첫 값이 '받은 적 없음'으로 읽혔다(앞 잠수의 샘플이 몇 분 묵었다).
//    지금: **CoreMotion이 마지막으로 수심을 준 시각(과 HK가 주 소스가 된 시각 중 늦은 쪽)부터 새 HK 수심이 한 번도 오지 않은 채
//    SENSOR LOST의 HK 한계(DepthAvailabilityPolicy.hkPrimaryUnavailableAfter = 30 s)가 지났을 때** 알린다. 한계 대역의 keep-alive처럼
//    CoreMotion이 살아 있는 동안 온 HK 측정은 '온 것'으로 세지 않는다 — 세면 대역에서 머물다 CM이 멈춘 다이브는 영영 알리지 못한다.
//    CM 멈춘 뒤 HK가 한 번이라도 흐르면 이 알림의 일이 아니다(느려진 배달은 SENSOR DELAY·SENSOR LOST·전체 화면이 맡는다).
//    CoreMotion 수심이 아예 없던 다이브(Motion & Fitness 거부 등)는 HK 주 소스 시각이 기준이다. CoreMotion 오류는 기준을 지우지 않는다(Input 주석).
//    알려 두는 한계: CM이 한계 상태 보고(.pastMaxDepth, 6.0~6.6 m)로 준 값은 화면 수심이 되는데 '증거'는 아니라서(cmMeasurementSuppliesDepth),
//    그 구간을 맴돌며 새 HK 수심이 없으면 수심이 움직이는 동안에도 30 s 뒤 이 알림이 설 수 있다(CM의 실제 한계 대역 동작은 기기에서 재지 못했다 — 기기 확인 항목 9).
//  증거 = 수심 다이브 중 HealthKit이 수심의 주 소스인데, 위 기준 시각 뒤 30 s 동안 새 HK 수심이 하나도 오지 않았고,
//  CoreMotion도 지금 수심을 주지 않으며, 워크아웃이 수집하지 않고, 쿼리를 여러 번 다시 실행해도 소용없었다. 다이브마다 한 번이다
//  (프리다이브는 세션마다 한 번).
//

import Foundation

nonisolated enum DeepSourceWarning {

    // 새 수심이 이만큼 오지 않아야 알린다 — SENSOR LOST의 HK 한계와 같은 상수를 읽는다(복사하지 않는다). 한계 대역에 막 들어선 순간이나
    // 한계 아래 첫 값이 오기 전의 조용함(139 실로그 11 s)은 증거가 아니다. 이 시간이 지나면 SENSOR LOST가 같은 틱 근처에서 서므로
    // 두 알림은 같은 사실을 말한다 — 햅틱은 겹치지 않게 DiveMainView가 비킨다(DeepSourceWarningHaptic).
    static var silenceSeconds: TimeInterval { DepthAvailabilityPolicy.hkPrimaryUnavailableAfter }

    // 그 사이 수심 쿼리를 이만큼은 다시 실행했어야 한다 — 읽으려는 시도 없이 수심원이 없다고 말하지 않는다.
    static let minPumpRequeries = 3

    // HK를 주 소스로 만든 측정도 '받은 것'으로 센다. 그 측정이 HK를 주 소스로 만든 경우가 있다
    // (주 소스 시각은 1 Hz로 갱신된다) — 빼면 CoreMotion 없이 HK만 흐르는 다이브에서 수심이 흐르는데도 알린다.
    static let primaryEntrySlackSeconds: TimeInterval = 2

    // 경고할 수 있는 다이브 맥락 — 다이브 화면이 계산한다.
    struct DiveContext: Equatable {
        var scubaDiving: Bool
        var freediveDepthDip: Bool

        static let notDiving = DiveContext(scubaDiving: false, freediveDepthDip: false)
    }

    struct Input: Equatable {
        var context: DiveContext
        // HealthKit이 수심의 주 소스가 된 뒤 흐른 시간. 주 소스가 아니면 nil.
        var hkPrimarySeconds: TimeInterval?
        // CoreMotion이 마지막으로 '지금 수심'의 증거를 준 뒤 흐른 시간(cmMeasurementSuppliesDepth — DiveSensorManager.cmLiveDepthEndedAt).
        // CM 수심이 없었으면(Motion & Fitness 거부 · 이번 다이브에 한 번도 못 받음) 아주 큰 값 — HK 주 소스 시각이 기준이 된다. NaN도 같다.
        // CoreMotion 오류(.CMSensorError)는 이 기준을 지우지 않는다 — 오류는 cmSupplyingDepth만 내리고(CM이 지금 수심을 주지 않는다),
        // 침묵의 시작은 CM이 실제로 마지막으로 수심을 준 시각 그대로다(지우면 한계 대역을 맴돌다 오류가 난 다이브에서 침묵이 HK 주 소스 시각으로 되돌아가 곧바로 알린다).
        var secondsSinceCMLiveDepth: TimeInterval
        // **CoreMotion이 수심을 주고 있지 않은 동안** 새 HK 수심 측정(측정 나이 가드 20 s 안, 0 근처 잡음 제외)을 마지막으로 받은 뒤 흐른 시간
        // (받은 적 없으면 아주 큰 값). 살아 있는 CM 옆에서 온 HK(한계 대역 keep-alive)는 이 시계를 갱신하지 않는다
        // (countsAsDeliveryAfterCoreMotionStopped). 이 시계는 앞 잠수·앞 구간의 값을 그대로 두므로 기준 시각과 견줘 읽는다(hkDeliveredSinceOrigin).
        var secondsSinceHKSample: TimeInterval
        // 워크아웃이 돌며 수집하고 있다. 수집 없이 유지한 세션은 돌고 있지 않은 것으로 본다(수심을 쓸 근거가 없다).
        var workoutActive: Bool
        // 주 소스가 된 뒤 수심 쿼리를 다시 실행한 횟수.
        var pumpRequeriesSincePrimary: Int
        var alreadyFired: Bool
        // CoreMotion이 지금 수심을 주고 있다(마지막으로 수심의 증거가 된 CM 측정이 HKDepthPump.cmSilenceSeconds 안 —
        // cmMeasurementSuppliesDepth). HealthKit이 주 소스인 한계 대역(5.4~6.6 m)에서도 CM이 살아 있으면 '수심원이 없다'는
        // 말이 거짓이다 — 그 동안은 알리지 않는다. 30 s 침묵 규칙이 이미 포함하지만(침묵 ≥ 30 s이면 CM은 2 s 안일 수 없다) 입력을 따로 둔다 —
        // 두 입력이 어긋나게 들어와도 CM이 수심을 주는 동안은 알리지 않는다.
        var cmSupplyingDepth: Bool
    }

    // CoreMotion 측정 하나가 '지금 수심'의 증거인가 — cmSupplyingDepth는 이 증거가 cmSilenceSeconds 안에 있었는가다.
    // 한계 초과·센서 오류 보고의 수심, 그리고 권한 최대 수심 이상에서 앞 측정과 똑같이 반복된 값(한계에 고정된 값)은 아니다 —
    // 그런 값을 공급으로 세면 수심이 6 m 근처에 멈춘 채 마지막 남은 경고까지 침묵한다.
    static func cmMeasurementSuppliesDepth(state: CMDepthLimitState, depth: Double?, previousDepth: Double?,
                                           maximumDepth: Double?) -> Bool {
        guard let depth, depth.isFinite else { return false }
        switch state {
        case .pastMaxDepth, .sensorDepthError:
            return false
        case .unknown, .notSubmerged, .submergedShallow, .submergedDeep, .approachingMaxDepth:
            break
        }
        let maximum: Double
        if let reported = maximumDepth, reported.isFinite, reported > 0 {
            maximum = reported
        } else {
            maximum = DepthAvailabilityPolicy.defaultCMMaximumDepth
        }
        if !(depth < maximum), let previousDepth, previousDepth == depth { return false }
        return true
    }

    // HK 측정 하나를 이 알림이 보는 '도착'으로 셀 것인가 — 새 측정이고, 0 근처 잡음(HKDepthAcceptance.isNearZeroNoise — 수락 판정이 버릴 값)이 아니고,
    // **받는 순간 CoreMotion이 수심을 주고 있지 않을 때만**. 살아 있는 CM 옆의 HK(한계 대역 hover의 keep-alive)는 수심이 되지 못하고 CM이 멈춘 뒤의
    // 침묵을 지우지 못한다 — 종전 '주 소스 이후' 판정은 그것을 세어 hover하다 CM이 멈춘 다이브가 영영 알리지 못했다.
    static func countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: Bool, nearZeroNoise: Bool,
                                                       cmSupplyingDepth: Bool) -> Bool {
        isNewMeasurement && !nearZeroNoise && !cmSupplyingDepth
    }

    // 침묵이 시작된 시각의 나이 — 시작 = CoreMotion이 마지막으로 수심을 준 시각과 HK가 주 소스가 된 시각 중 **늦은 쪽**(= 나이가 작은 쪽).
    // CM 나이가 NaN이면 CM 수심이 없었던 것으로 본다(HK 주 소스 시각이 기준).
    static func silenceAge(hkPrimarySeconds: TimeInterval, secondsSinceCMLiveDepth: TimeInterval) -> TimeInterval {
        let cm = secondsSinceCMLiveDepth.isNaN ? TimeInterval.infinity : secondsSinceCMLiveDepth
        return min(hkPrimarySeconds, cm)
    }

    // 침묵이 시작된 뒤(CM의 마지막 수심 뒤이고, HK 주 소스 시각 직전 여유 포함 그 뒤)에 새 HK 측정을 받았는가.
    // 받은 적 없음(아주 큰 값)·NaN은 받지 않은 것으로 본다(알리는 쪽).
    static func hkDeliveredSinceOrigin(hkPrimarySeconds: TimeInterval, secondsSinceCMLiveDepth: TimeInterval,
                                       secondsSinceHKSample: TimeInterval) -> Bool {
        let cm = secondsSinceCMLiveDepth.isNaN ? TimeInterval.infinity : secondsSinceCMLiveDepth
        return secondsSinceHKSample < cm && secondsSinceHKSample <= hkPrimarySeconds + primaryEntrySlackSeconds
    }

    static func shouldFire(_ i: Input) -> Bool {
        guard i.context.scubaDiving || i.context.freediveDepthDip else { return false }
        guard !i.alreadyFired, !i.workoutActive, !i.cmSupplyingDepth else { return false }
        guard let primary = i.hkPrimarySeconds, !primary.isNaN else { return false }
        guard silenceAge(hkPrimarySeconds: primary, secondsSinceCMLiveDepth: i.secondsSinceCMLiveDepth) >= silenceSeconds else { return false }
        guard !hkDeliveredSinceOrigin(hkPrimarySeconds: primary, secondsSinceCMLiveDepth: i.secondsSinceCMLiveDepth,
                                      secondsSinceHKSample: i.secondsSinceHKSample) else { return false }
        return i.pumpRequeriesSincePrimary >= minPumpRequeries
    }
}

// MARK: - 햅틱 (2.2.2 / 160)

// 이 알림의 실패 햅틱은 같은 사실을 말하는 다른 실패 햅틱과 겹치지 않으려 한다. 침묵이 30 s에 닿으면 스쿠버는 AlarmEngine의 SENSOR LOST
// (critical, 0.5 s 3연타 + 3 s 반복), 프리다이브는 엔진의 `.sensorLost`(.failure + 배너)가 울린다. 두 독립한 1 Hz 타이머(펌프·tick1s)가 판정하고
// SENSOR LOST의 시계(마지막 **수락** 측정)는 이 알림의 기준(CM의 마지막 **수심 증거**)보다 늦을 수 있다 — CM이 6.0~6.6 m에서 한계 초과 보고(.pastMaxDepth)로
// 준 값은 수락되지만 증거가 아니라서, 그 구간이 길수록(0.15 m/s 하강에서 약 4 s) SENSOR LOST는 토스트보다 그만큼 늦게 선다. 판정 시각(토스트 뒤 settleSeconds)
// 까지 울린 햅틱만 보면 그 뒤에 서는 SENSOR LOST를 못 본다(리뷰: 9 m/min 하강 재생에서 거의 매번 토스트 햅틱 직후 SENSOR LOST 3연타).
// 토스트 문장은 즉시 보이고 **햅틱만** 늦춰 정한다 — 세 가지를 본다:
//   (1) 이미 울린 다른 실패 햅틱 — 토스트 전 yieldWindowSeconds부터 판정 시각까지.
//   (2) 곧 울릴 SENSOR LOST — 서기까지 남은 시간(DepthAvailabilityPolicy.secondsUntilUnavailable)이 yieldWindowSeconds + 한 틱(1 s) 안이면 지금 울리지 않고,
//       SENSOR LOST의 첫 박자가 지난 뒤(남은 시간 + recheckSlackSeconds)에 **한 번만** 다시 본다. 그때 다른 실패 햅틱이 방금(yieldWindowSeconds 안) 울렸으면 비키고,
//       없으면(출수 완화·AOD 틱 중단·늦은 HK로 SENSOR LOST가 서지 않았으면) 울린다 — 토스트가 햅틱 없이 끝나지 않는다. 하드캡: 토스트 뒤 settle + (3 + 1) + 1.5 = 8.5 s.
//   (3) 'Depth readings resumed'가 이미 토스트를 거두었으면 햅틱도 거둔다 — 실패 햅틱이 성공 햅틱 뒤에 오지 않는다(예전엔 햅틱이 즉시라 순서가 정해져 있었다).
// 비키는 쪽은 이 알림이다 — SENSOR LOST는 안전 알림이므로 지우지 않는다. **보장하는 것**: 이 규칙이 아는 한(판정 시각의 입력 안에서) 토스트 햅틱은 SENSOR LOST 햅틱의
// 앞뒤 yieldWindowSeconds 안에 울리지 않는다. **보장하지 않는 것**: 판정 뒤에야 생기는 SENSOR LOST(틱이 멈췄다 한꺼번에 도는 AOD, 늦은 HK로 시계가 되감김)와의 겹침.
nonisolated enum DeepSourceWarningHaptic {
    // 토스트 뒤 첫 판정까지 기다리는 시간 — 두 1 Hz 타이머의 어긋남(최대 1 s)보다 길다.
    static let settleSeconds: TimeInterval = 3
    // 다른 실패 햅틱과 이만큼(앞뒤) 가깝게 울리지 않는다.
    static let yieldWindowSeconds: TimeInterval = 3
    // SENSOR LOST가 이 안에 서면(= yieldWindowSeconds + 1 Hz 틱 한 주기) 지금 울리지 않고 뒤로 미룬다.
    static let sensorLostMarginSeconds: TimeInterval = 1
    // 다시 볼 때, SENSOR LOST가 선다고 본 시각 뒤 이만큼 더 기다려 그 첫 박자를 지나친다(틱 한 주기 + 햅틱 큐 여유).
    static let recheckSlackSeconds: TimeInterval = 1.5
    // 토스트 뒤 햅틱이 늦어질 수 있는 최대 시간(첫 판정 + 다시 보기).
    static var maxWaitSeconds: TimeInterval { settleSeconds + yieldWindowSeconds + sensorLostMarginSeconds + recheckSlackSeconds }

    enum Verdict: Equatable {
        case play
        // 다른 실패 햅틱(SENSOR LOST 포함)이 가까이 울렸다.
        case yieldToFailureHaptic
        // 토스트 뒤 새 수심이 와서 'Depth readings resumed'가 토스트를 거두었다.
        case withdrawnDepthResumed
        // 곧 SENSOR LOST가 선다 — after초 뒤 isRecheck: true로 한 번 더 판정한다.
        case recheck(after: TimeInterval)
    }

    // toastAt: 토스트가 뜬 시각. now: 이 판정의 시각. otherFailureHapticAt: 다이브 화면이 마지막으로 낸 실패 햅틱의 시각(없으면 nil).
    // sensorLostDueIn: SENSOR LOST가 서기까지 남은 시간(DepthAvailabilityPolicy.secondsUntilUnavailable, 이미 섰거나 모르면 0 이하·-inf·NaN).
    // depthResumedSinceToast: 토스트 뒤 'Depth readings resumed'가 나갔다. isRecheck: 이 판정이 다시 보기다(두 번째 recheck는 만들지 않는다).
    static func decide(toastAt: Date, now: Date, otherFailureHapticAt: Date?, sensorLostDueIn: TimeInterval,
                       depthResumedSinceToast: Bool, isRecheck: Bool) -> Verdict {
        if depthResumedSinceToast { return .withdrawnDepthResumed }
        if let other = otherFailureHapticAt {
            // 첫 판정은 토스트 앞뒤를, 다시 보기는 햅틱이 실제로 울릴 지금의 앞을 본다(SENSOR LOST의 3 s 반복 박자가 창 안에 있으면 비킨다).
            let windowStart = (isRecheck ? now : toastAt).addingTimeInterval(-yieldWindowSeconds)
            if other >= windowStart { return .yieldToFailureHaptic }
        }
        if !isRecheck, !(sensorLostDueIn > yieldWindowSeconds + sensorLostMarginSeconds) {
            // NaN·이미 선 SENSOR LOST(0 이하)는 '곧'이다 — 아직 박자가 안 울렸을 수 있다(틱 한 주기 안).
            let due = sensorLostDueIn.isFinite ? max(0, sensorLostDueIn) : 0
            return .recheck(after: due + recheckSlackSeconds)
        }
        return .play
    }
}
