//
//  DepthSourceReplaySupport.swift
//  watch Watch AppTests
//
//  실제 로그의 수심 시퀀스를 다시 돌리는 두 모델.
//   · DepthReplayModel — 지금 규칙. 판정·대역 수심·신선도 시각·HK 수락 값·측정 쌍의 속도는 전부 출시 코드의 순수 함수를 부른다
//     (DepthAvailabilityPolicy, DepthSourceArbitration, HKDepthAcceptance, SparseAscentRate). 이 모델이 옮긴 것은 '어느 함수를 언제 부르는가'뿐이다.
//     그 배선은 소스 계약이 고정한다 — keep-alive·가드·신선도 줄은 SensorWarningScopeTests·HKFreshnessReceiptTimeTests,
//     HK 수락 값(rawDepth = HKDepthAcceptance의 답)은 HKDepthAcceptanceTests, 낡음 임계는 SensorWarningScopeTests.
//     출시 코드의 앵커(handoffAnchorDepth)는 필터 출력까지 보므로 이 모델의 앵커(rawDepth)와 다를 수 있다 —
//     앵커는 0 근처 거부에만 쓰이고, 그 판정은 호출부의 구분(CM 5초 안·한계 대역)이 같을 때 같은 답이다.
//     2.2.2(160): 깊은 수심원 경고의 입력(CM의 마지막 수심 증거·CM이 멈춘 동안의 HK 도착·HK 주 소스 시각·펌프 재실행 횟수)도 같은 모델이 쌓고,
//     판정은 출시 코드의 순수 함수(DeepSourceWarning.shouldFire·cmMeasurementSuppliesDepth·countsAsDeliveryAfterCoreMotionStopped)가 한다.
//     펌프는 'HK 주 소스인 동안 requeryInterval마다 다시 실행한다'로 가정한다(HKDepthPump.shouldRequery 전체를 돌리지 않는다 — 가정이다).
//   · LegacyHandoffModel — 지워진 규칙(HK 배달 5초 + 유예 3초, 한계 대역의 CM 폐기·깊은 쪽만 수락)의 대조 모델.
//     지금 규칙이 무엇을 고쳤는지 같은 입력으로 수치를 남기려고 둔다. 출시 코드에는 없다.
//

import Foundation
@testable import watch_Watch_App

// 재생에 쓰는 CM 상태 매핑 — 한계 대역에서 CM이 어떤 상태를 보고하는지는 실기기에서 재지 못했다.
// 두 매핑 모두에서 단언이 성립해야 한다.
enum ReplayCMStateMapping: CaseIterable {
    // 수심이 있는 동안에는 한계 상태를 보고하지 않는다(대역은 최대 수심의 90 % 비율로만 정해진다).
    case ratioOnly
    // 5.4 m부터 approaching, 6.0 m부터 past를 보고한다.
    case limitStates

    func state(forDepth depth: Double) -> CMDepthLimitState {
        switch self {
        case .ratioOnly:
            return depth >= 1.0 ? .submergedDeep : .submergedShallow
        case .limitStates:
            if depth >= 6.0 { return .pastMaxDepth }
            if depth >= 5.4 { return .approachingMaxDepth }
            return depth >= 1.0 ? .submergedDeep : .submergedShallow
        }
    }
}

// 지금 규칙 — DiveSensorManager의 수락 흐름을 초 단위 가짜 시각으로 옮긴 것.
struct DepthReplayModel {
    static let cmMaximumDepth = 6.0
    static let hkLiveSampleMaxAge = 5.0          // DiveSensorManager.hkLiveSampleMaxAge
    static let staleAfter = DepthAvailabilityPolicy.staleAfter   // DiveSensorManager.isStale와 같은 상수

    private(set) var rawDepth = 0.0
    // 수심이 HK 값인가(진단용 — HK 주 구간의 판정은 이 값을 보지 않는다).
    private(set) var lastAcceptedFromHK = false
    // 수심을 준 출처별 측정 속도(DiveSensorManager.recordAcceptedDepthSample·HK keep-alive가 먹이는 것과 같은 상태).
    private(set) var sparseRate = SparseAscentRate()
    // 수락한 측정의 기록(측정 시각, 수심) — '화면 수심 = 가장 새 측정'을 재생이 확인한다.
    private(set) var acceptedMeasurements: [(measuredAt: Double, depth: Double)] = []
    private(set) var cmState: CMDepthLimitState = .unknown
    private(set) var receivedThisDive = false
    private(set) var clockStampedAt: Double
    // 마지막 수락 측정이 도착한 시각(DiveSensorManager.lastAcceptedDepthReceivedMonotonic과 같은 자리).
    private(set) var lastAcceptedReceivedAt = -Double.infinity
    private var lastCMDepthTime = -Double.infinity
    private var latestCMDepth: Double?
    // 한계에 고정된 CM 값의 판정 상태(DiveSensorManager.cmPinnedValue와 같은 자리 — CM 측정마다 먹인다).
    private(set) var cmPinned = DepthAvailabilityPolicy.CMPinnedValue()
    private var latestHK: (depth: Double, measuredAt: Double)?
    private var latestAcceptedMeasuredAt = -Double.infinity
    // 깊은 수심원 경고(2.2.2)의 시계들 — DiveSensorManager의 cmLiveDepthEndedAt(+ 같은 줄에서 찍는 lastLiveCMDepthAt) · lastHKDepthDeliveryWhileCMSilentAt · hkNeededSince와 같은 자리.
    // 이 모델은 CoreMotion 오류 알림(handleCMSensorError)을 흉내 내지 않는다 — 오류는 lastLiveCMDepthAt만 지우고 침묵 시작 시계는 그대로다(DeepSourceWarningTests 사례 E·F).
    private(set) var lastLiveCMDepthAt = -Double.infinity
    private(set) var lastHKDeliveryWhileCMSilentAt = -Double.infinity
    private(set) var hkNeededSince: Double?
    private var pumpRequeryTimes: [Double] = []
    private(set) var deepSourceWarningFiredAt: [Double] = []
    // 다이브 시작(setDiveActive(true))은 신선도 시계를 지금으로 찍는다.
    init(diveStartedAt t: Double) { clockStampedAt = t }

    private var cmRequiresFallback: Bool {
        DepthSourceArbitration.cmRequiresFallback(state: cmState, depthMeters: latestCMDepth,
                                                  maximumDepthMeters: Self.cmMaximumDepth)
    }

    // DiveSensorManager.cmSuppliesLiveDepth와 같은 식.
    func cmSuppliesLiveDepth(at t: Double) -> Bool { t - lastLiveCMDepthAt <= HKDepthPump.cmSilenceSeconds }

    // 펌프 틱 하나(1 Hz) — refreshHKNeededSince + 재실행 계수 + checkDeepSourceWarning을 한 번에 옮긴 것. 발화하면 시각을 남긴다(한 번만).
    mutating func pumpTick(at t: Double, context: DeepSourceWarning.DiveContext, workoutActive: Bool = false) {
        if hkIsPrimary() {
            if hkNeededSince == nil { hkNeededSince = t }
        } else {
            hkNeededSince = nil
        }
        if hkNeededSince != nil, t - (pumpRequeryTimes.last ?? -.infinity) >= HKDepthPump.requeryInterval {
            pumpRequeryTimes.append(t)
        }
        let input = deepSourceWarningInput(at: t, context: context, workoutActive: workoutActive)
        if DeepSourceWarning.shouldFire(input) { deepSourceWarningFiredAt.append(t) }
    }

    // DiveSensorManager.deepSourceWarningInput(at:)과 같은 필드 배선.
    func deepSourceWarningInput(at t: Double, context: DeepSourceWarning.DiveContext, workoutActive: Bool = false) -> DeepSourceWarning.Input {
        DeepSourceWarning.Input(
            context: context,
            hkPrimarySeconds: hkNeededSince.map { t - $0 },
            secondsSinceCMLiveDepth: t - lastLiveCMDepthAt,
            secondsSinceHKSample: t - lastHKDeliveryWhileCMSilentAt,
            workoutActive: workoutActive,
            pumpRequeriesSincePrimary: hkNeededSince.map { start in pumpRequeryTimes.filter { $0 > start }.count } ?? 0,
            alreadyFired: !deepSourceWarningFiredAt.isEmpty,
            cmSupplyingDepth: cmSuppliesLiveDepth(at: t))
    }

    // CM 측정 하나. depth == nil은 한계 밖(.sensorDepthError)이나 물 밖(.notSubmerged) 보고다.
    mutating func cm(depth: Double?, state: CMDepthLimitState, at t: Double) {
        cmState = state
        cmPinned.note(depth: depth, maximumDepth: Self.cmMaximumDepth, measuredAt: Date(timeIntervalSinceReferenceDate: t))
        guard let depth else {
            if state.requiresAlternateSource {
                lastCMDepthTime = -.infinity
                adoptNewestHK(at: t)
            } else if state == .notSubmerged, !receivedThisDive || rawDepth < DiveThresholds.surfaceConfirmDepth {
                clockStampedAt = t          // 물 밖 능동 보고 keep-alive(수면대 한정)
                sparseRate.reset()          // 물 밖 — 측정 쌍을 끊는다(출시 코드의 같은 분기)
            }
            return
        }
        let cmDepth = max(0, depth)
        let previousCMDepth = latestCMDepth
        latestCMDepth = cmDepth
        lastCMDepthTime = t
        // 출시 코드와 같은 규칙으로 'CM이 지금 수심을 줬다'를 찍는다(깊은 수심원 경고의 시작 시각).
        if DeepSourceWarning.cmMeasurementSuppliesDepth(state: state, depth: cmDepth, previousDepth: previousCMDepth,
                                                       maximumDepth: Self.cmMaximumDepth) {
            lastLiveCMDepthAt = t
        }
        if DepthSourceArbitration.cmRequiresFallback(state: state, depthMeters: cmDepth,
                                                     maximumDepthMeters: Self.cmMaximumDepth) {
            let banded = bandDepth(cm: cmDepth, now: t)
            rawDepth = banded
            lastAcceptedFromHK = banded > cmDepth
        } else {
            rawDepth = cmDepth
            lastAcceptedFromHK = false
        }
        accept(measuredAt: t, freshnessAt: t, receivedAt: t)
        // 출시 코드(recordAcceptedDepthSample): 수락한 수심을 준 출처가 속도의 원천이다.
        if lastAcceptedFromHK {
            sparseRate.noteHKOwnsDepth()
        } else {
            sparseRate.noteCMOwnsDepth(depth: rawDepth, measuredAt: Date(timeIntervalSinceReferenceDate: t), arrivedAt: t)
        }
    }

    // 출시 코드(adoptNewestHKDepthAfterCoreMotionStops): CM이 수심 없는 보고를 하면, 마지막 수락 측정 뒤에 잰 HK 측정이 이미 와 있을 때 그 값이 수심이다.
    private mutating func adoptNewestHK(at t: Double) {
        guard let hk = latestHK, hk.measuredAt > latestAcceptedMeasuredAt, t - hk.measuredAt <= DiveThresholds.hkDepthMaxSampleAge else { return }
        guard case .accept(let acceptedDepth, let source) = HKDepthAcceptance.decide(latest: hk.depth, anchor: rawDepth, cmAge: t - lastCMDepthTime,
                                                                                    cmRequiresFallback: cmRequiresFallback) else { return }
        rawDepth = acceptedDepth
        lastAcceptedFromHK = source == .hk
        let stamp = DepthAvailabilityPolicy.hkFreshnessStamp(
            receivedAt: Date(timeIntervalSinceReferenceDate: t),
            measuredAt: Date(timeIntervalSinceReferenceDate: hk.measuredAt),
            liveMaxAge: Self.hkLiveSampleMaxAge)
        accept(measuredAt: hk.measuredAt, freshnessAt: stamp.timeIntervalSinceReferenceDate, receivedAt: t)
        if source == .hk { sparseRate.noteHKOwnsDepth() }
    }

    // HK 샘플 하나(측정 시각 measuredAt, 수신 시각 t).
    mutating func hk(depth: Double, measuredAt: Double, at t: Double) {
        let sampleAge = max(0, t - measuredAt)
        // 출시 코드의 isNewMeasurement — 앞의 가장 최근 HK 측정보다 새로운가(갱신 전에 읽는다).
        let isNewMeasurement = latestHK.map { measuredAt > $0.measuredAt } ?? true
        // '가장 최근 HK 측정'은 뒤로 돌아가지 않는다(출시 코드와 같다) — 대역 수심이 이 값과 그 측정 시각을 읽는다.
        if latestHK.map({ measuredAt >= $0.measuredAt }) ?? true { latestHK = (depth, measuredAt) }
        guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }
        // 출시 코드(ingestHKDepth): 새 HK 측정은 수심을 누가 주든 측정 열에 쌓인다(0 근처로 버릴 값은 제외).
        let nearZeroNoise = HKDepthAcceptance.isNearZeroNoise(latest: depth, anchor: rawDepth, cmAge: t - lastCMDepthTime, cmRequiresFallback: cmRequiresFallback)
        // 깊은 수심원 경고(2.2.2): CM이 수심을 주고 있지 않은 동안 도착한 새 측정만 '도착'이다 — 한계 대역 keep-alive는 세지 않는다.
        if DeepSourceWarning.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: isNewMeasurement, nearZeroNoise: nearZeroNoise,
                                                                     cmSupplyingDepth: cmSuppliesLiveDepth(at: t)) {
            lastHKDeliveryWhileCMSilentAt = t
        }
        if !nearZeroNoise {
            sparseRate.noteHKMeasurement(depth: depth, measuredAt: Date(timeIntervalSinceReferenceDate: measuredAt), arrivedAt: t)
        }
        if t - lastCMDepthTime < HKDepthAcceptance.cmLiveSeconds {
            // 살아 있는 CM 옆의 HK는 생존 기록뿐이다. CM 값이 한계에 고정됐을 때만 대역 수심을 다시 정한다.
            if cmRequiresFallback, cmPinned.isPinned, let cmDepth = latestCMDepth {
                let banded = bandDepth(cm: cmDepth, now: t)
                rawDepth = banded
                lastAcceptedFromHK = banded > cmDepth
                if banded > cmDepth { sparseRate.noteHKOwnsDepth() }
            }
            return
        }
        guard measuredAt > latestAcceptedMeasuredAt else { return }
        let cmAge = t - lastCMDepthTime
        // 수락 값은 출시 코드와 같은 순수 판정이 정한다(0 근처 거부 포함 — 버린 값은 수심도 시계도 갱신하지 않는다).
        let outcome = HKDepthAcceptance.decide(latest: depth, anchor: rawDepth, cmAge: cmAge,
                                               cmRequiresFallback: cmRequiresFallback)
        guard case .accept(let acceptedDepth, let source) = outcome else { return }
        rawDepth = acceptedDepth
        lastAcceptedFromHK = source == .hk
        let stamp = DepthAvailabilityPolicy.hkFreshnessStamp(
            receivedAt: Date(timeIntervalSinceReferenceDate: t),
            measuredAt: Date(timeIntervalSinceReferenceDate: measuredAt),
            liveMaxAge: Self.hkLiveSampleMaxAge)
        accept(measuredAt: measuredAt, freshnessAt: stamp.timeIntervalSinceReferenceDate, receivedAt: t)
        // HK가 수심이면 속도의 원천이 HK다.
        if source == .hk { sparseRate.noteHKOwnsDepth() }
    }

    private mutating func accept(measuredAt: Double, freshnessAt: Double, receivedAt: Double) {
        clockStampedAt = freshnessAt
        lastAcceptedReceivedAt = receivedAt
        latestAcceptedMeasuredAt = measuredAt
        receivedThisDive = true
        acceptedMeasurements.append((measuredAt, rawDepth))
    }

    // 한계 대역의 수심 — 출시 코드와 같은 순수 판정(CM 수신 때와 HK keep-alive 때 같은 규칙).
    private func bandDepth(cm: Double, now: Double) -> Double {
        DepthAvailabilityPolicy.limitBandDepth(
            cm: cm,
            cmPinned: cmPinned.isPinned,
            cmPinnedSince: cmPinned.pinnedSince,
            hk: latestHK?.depth,
            hkMeasuredAt: latestHK.map { Date(timeIntervalSinceReferenceDate: $0.measuredAt) },
            now: Date(timeIntervalSinceReferenceDate: now))
    }

    // 이번 틱에 엔진이 받을 측정 속도(DiveSensorManager.measuredRateReading과 같은 식 — 도착 기준).
    func rateReading(at t: Double) -> SparseAscentRate.Reading {
        sparseRate.reading(now: t, depthHeld: isDepthHeld(at: t))
    }
    func sparseDepthRateMps(at t: Double) -> Double? { rateReading(at: t).rateMps }
    // DiveSensorManager.ascentRateUnknown / sparsePairRateMps와 같은 식.
    func ascentRateUnknown(at t: Double) -> Bool { rateReading(at: t).unknown }
    func sparsePairRateMps(at t: Double) -> Double? { rateReading(at: t).pairRateMps }

    // 종전 식(통합 시계가 낡으면 0) — 늦게 도착하는 측정에서 상승 경보가 죽던 규칙의 대조.
    func sparseDepthRateMpsByClockAge(at t: Double) -> Double? {
        let reading = rateReading(at: t)
        guard let rate = reading.rateMps else { return nil }
        return isStale(at: t) ? 0 : rate
    }

    func clockAge(at t: Double) -> Double { max(0, t - clockStampedAt) }
    // DiveSensorManager.timeSinceLastAcceptedDepthArrival과 같은 식 — 마지막 수락 측정이 도착한 뒤의 시간.
    func arrivalAge(at t: Double) -> Double { max(0, t - lastAcceptedReceivedAt) }
    // DiveSensorManager.isDepthHeld와 같은 식.
    func isDepthHeld(at t: Double) -> Bool { arrivalAge(at: t) > Self.staleAfter }
    // DiveSensorManager.timeSinceLastDepthDelivery와 같은 식 — 도착 뒤 시간과 시계 나이 가운데 작은 쪽.
    func deliveryAge(at t: Double) -> Double { min(clockAge(at: t), arrivalAge(at: t)) }
    func isStale(at t: Double) -> Bool { clockAge(at: t) > Self.staleAfter }

    func hkIsPrimary() -> Bool {
        DepthAvailabilityPolicy.hkIsPrimary(cmState: cmState, lastAcceptedDepth: rawDepth, cmMaximumDepth: Self.cmMaximumDepth)
    }

    func verdict(at t: Double) -> DepthAvailabilityPolicy.Verdict {
        DepthAvailabilityPolicy.decide(clockAge: clockAge(at: t), hkIsPrimary: hkIsPrimary(),
                                       receivedThisDive: receivedThisDive)
    }
}

// 깊은 수심원 경고의 토스트 햅틱 재생(2.2.2 리뷰 A1) — 출시 코드의 순수 규칙(DeepSourceWarningHaptic.decide · DepthAvailabilityPolicy.secondsUntilUnavailable)을
// 가짜 시각으로 부른다. 이 구조체가 옮긴 것은 '언제 부르는가'뿐이다: 토스트(펌프 틱이 경고를 세운 시각) → settleSeconds 뒤 첫 판정 → (recheck면) after초 뒤 한 번 더.
// SENSOR LOST의 햅틱은 tick1s(1 Hz)가 SENSOR LOST를 처음 참으로 읽는 틱의 첫 박자와 그 뒤 3 s 반복(AlarmEngine critical의 반복)으로 본다 — 입력은 모델의
// 판정(DepthAvailabilityPolicy.decide)이다. 모델의 수락 측정이 토스트 뒤에 더 오지 않는다는 전제는 호출하는 시험이 세운다(HK 없음).
struct ToastHapticReplay {
    private(set) var toastAt: Double?
    private(set) var hapticAt: Double?
    private(set) var verdicts: [(t: Double, verdict: DeepSourceWarningHaptic.Verdict)] = []
    // SENSOR LOST의 햅틱 시각(첫 박자 + 3 s 반복).
    private(set) var sensorLostHaptics: [Double] = []
    private var pending: (due: Double, isRecheck: Bool)?
    private var decided = false

    static func date(_ t: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + t) }

    // 펌프 틱이 깊은 수심원 경고를 세웠다 — 토스트가 뜬다.
    mutating func noteToast(at t: Double) {
        guard toastAt == nil else { return }
        toastAt = t
        pending = (t + DeepSourceWarningHaptic.settleSeconds, false)
    }

    // tick1s의 한 번. SENSOR LOST가 서 있으면 첫 박자 + 3 s 반복.
    mutating func tick1s(at t: Double, sensorLostActive: Bool) {
        guard sensorLostActive else { return }
        if let last = sensorLostHaptics.last, t - last < 3 - 1e-9 { return }
        sensorLostHaptics.append(t)
    }

    // 시각이 t가 됐다 — 기한이 된 판정을 한다. 같은 시각의 tick1s·펌프 틱 뒤에 부른다.
    mutating func advance(to t: Double, model: DepthReplayModel) {
        guard let p = pending, t >= p.due - 1e-9, !decided, let toastAt else { return }
        pending = nil
        let dueIn = DepthAvailabilityPolicy.secondsUntilUnavailable(clockAge: model.clockAge(at: t), hkIsPrimary: model.hkIsPrimary(),
                                                                    receivedThisDive: model.receivedThisDive)
        let other = sensorLostHaptics.last.map(Self.date)
        let verdict = DeepSourceWarningHaptic.decide(toastAt: Self.date(toastAt), now: Self.date(t), otherFailureHapticAt: other,
                                                     sensorLostDueIn: dueIn, depthResumedSinceToast: false, isRecheck: p.isRecheck)
        verdicts.append((t, verdict))
        switch verdict {
        case .play: hapticAt = t; decided = true
        case .yieldToFailureHaptic, .withdrawnDepthResumed: decided = true
        case .recheck(let after): pending = (((t + after) * 10).rounded(.up) / 10, true)   // 시뮬레이션 격자(0.1 s)로 올림
        }
    }

    // 이 재생에서 토스트 햅틱이 SENSOR LOST 햅틱의 앞뒤 yieldWindowSeconds 안에 울렸는가(경계 포함). 햅틱이 안 울렸으면 false.
    var stackedWithSensorLost: Bool {
        guard let hapticAt else { return false }
        return sensorLostHaptics.contains { abs($0 - hapticAt) <= DeepSourceWarningHaptic.yieldWindowSeconds + 1e-9 }
    }
}

// 지워진 규칙의 대조 모델 — 한계 구간에서는 'HK 배달이 5초 안'이어야 수심이 유효했고, 아니면 3초 유예 뒤 전체 화면이었다.
// 한계 대역의 CM 값은 HK가 신선하면 버렸고, 아니면 지금 값보다 깊을 때만 받았다.
struct LegacyHandoffModel {
    static let cmMaximumDepth = 6.0
    static let hkLive = 5.0
    static let hkUsableGap = 15.0
    static let grace = 3.0

    enum Availability: Equatable { case available, handoffPending, unavailable }

    private(set) var rawDepth = 0.0
    private(set) var availability: Availability = .available
    private var cmState: CMDepthLimitState = .unknown
    private var clockStampedAt: Double
    private var lastCMDepthTime = -Double.infinity
    private var latestCMDepth: Double?
    private var lastHKTime = -Double.infinity
    private var lastUsableHKAt = -Double.infinity
    private var hasHKDepth = false
    private var latestAcceptedMeasuredAt = -Double.infinity
    private var graceStartedAt: Double?

    init(diveStartedAt t: Double) { clockStampedAt = t }

    private var cmRequiresFallback: Bool {
        DepthSourceArbitration.cmRequiresFallback(state: cmState, depthMeters: latestCMDepth,
                                                  maximumDepthMeters: Self.cmMaximumDepth)
    }
    private func hasFreshHK(_ t: Double) -> Bool {
        hasHKDepth && t - lastHKTime <= Self.hkLive && t - lastUsableHKAt <= Self.hkUsableGap
    }
    private func ratioBandCMStillValid(_ t: Double) -> Bool {
        guard !cmState.requiresAlternateSource, let cm = latestCMDepth, cm < Self.cmMaximumDepth else { return false }
        return t - lastCMDepthTime <= 2.0
    }
    private mutating func beginHandoff(_ t: Double) {
        if graceStartedAt == nil { graceStartedAt = t }
        if !hasFreshHK(t) && !ratioBandCMStillValid(t) {
            availability = (t - graceStartedAt!) >= Self.grace ? .unavailable : .handoffPending
        }
    }

    mutating func cm(depth: Double?, state: CMDepthLimitState, at t: Double) {
        cmState = state
        guard let depth else {
            if state.requiresAlternateSource { lastCMDepthTime = -.infinity; beginHandoff(t) }
            return
        }
        let cmDepth = max(0, depth)
        latestCMDepth = cmDepth
        lastCMDepthTime = t
        if DepthSourceArbitration.cmRequiresFallback(state: state, depthMeters: cmDepth,
                                                     maximumDepthMeters: Self.cmMaximumDepth) {
            beginHandoff(t)
            if hasFreshHK(t) { availability = .available; return }
            if cmDepth >= rawDepth { rawDepth = cmDepth; clockStampedAt = t; latestAcceptedMeasuredAt = t }
            if ratioBandCMStillValid(t) { availability = .available }
            return
        }
        graceStartedAt = nil
        rawDepth = cmDepth
        clockStampedAt = t
        latestAcceptedMeasuredAt = t
        availability = .available
    }

    mutating func hk(depth: Double, measuredAt: Double, at t: Double) {
        let sampleAge = max(0, t - measuredAt)
        hasHKDepth = true
        guard sampleAge <= 20 else { return }
        let usable = sampleAge <= Self.hkUsableGap
        if t - lastCMDepthTime < 1.0 && !cmRequiresFallback {
            lastHKTime = t
            if usable { lastUsableHKAt = t }
            return
        }
        guard measuredAt > latestAcceptedMeasuredAt else { lastHKTime = t; return }
        rawDepth = depth
        lastHKTime = t
        if usable { lastUsableHKAt = t }
        clockStampedAt = sampleAge <= Self.hkLive ? t : min(t, measuredAt + Self.hkLive)
        latestAcceptedMeasuredAt = measuredAt
        if usable { availability = .available }
    }

    // 10 Hz 보간 틱의 갱신.
    mutating func refresh(at t: Double) {
        if cmRequiresFallback {
            if hasFreshHK(t) || ratioBandCMStillValid(t) {
                graceStartedAt = nil
                availability = .available
            } else {
                beginHandoff(t)
            }
        } else if t - clockStampedAt > 15 {
            availability = .unavailable
        } else if availability == .unavailable {
            availability = .available
        }
    }

    // 종전의 isUnavailable(전체 화면과 SENSOR LOST가 같은 값을 읽었다).
    func isUnavailable(at t: Double) -> Bool {
        availability == .unavailable || t - clockStampedAt > 15
    }
}

// 권한 한계 아래(HK만 수심을 주는 구간)의 배달 패턴을 지금 규칙에 돌린 결과.
struct HKZoneOutcome {
    // 전체 화면이 새로 뜬 횟수(거짓 → 참 전이).
    var overlayFlashes = 0
    var overlayTenths = 0
    var unavailableTenths = 0
    var staleTenths = 0
    var totalTenths = 0
    var maxClockAge = 0.0
    // 관측 시작 시각 이후 처음으로 낡음·유실·전체 화면이 된 시각.
    var firstStaleAfter: Double?
    var firstUnavailableAfter: Double?
    var firstOverlayAfter: Double?
    // 수심을 실제로 갱신한 마지막 배달 시각.
    var lastAcceptedDelivery = -Double.infinity
}

enum HKZoneReplay {
    // CM으로 6.3 m까지 내려간 뒤 CM이 멈추고(한계 밖), HK가 `cadence`초마다 `lag(j)`초 묵은 측정을 배달한다.
    // `duplicate(j)`가 참이면 그 배달은 앞 배달과 같은 측정이다(더 새롭지 않다).
    // 시각 0은 HK 구간에 들어선 순간이고 첫 배달도 그때다.
    static func run(cadence: Double,
                    lag: (Int) -> Double,
                    duplicate: (Int) -> Bool = { _ in false },
                    stopDeliveriesAt stop: Double? = nil,
                    observeFrom: Double = 0,
                    duration: Double = 600) -> HKZoneOutcome {
        var model = DepthReplayModel(diveStartedAt: -20)
        for (i, depth) in [1.5, 2.5, 3.5, 4.5, 5.5, 6.3].enumerated() {
            model.cm(depth: depth, state: ReplayCMStateMapping.limitStates.state(forDepth: depth), at: -6 + Double(i))
        }
        model.cm(depth: nil, state: .sensorDepthError, at: 0)

        var out = HKZoneOutcome()
        var j = 0
        var next = 0.0
        var lastMeasuredAt = -Double.infinity
        var overlayWasUp = false
        let steps = Int((duration * 10).rounded())
        for tenth in 0...steps {
            let t = Double(tenth) / 10
            while next <= t + 1e-9 {
                if let stop, next >= stop { next = .infinity; break }
                let measuredAt = duplicate(j) ? lastMeasuredAt : next - lag(j)
                let before = model.clockStampedAt
                model.hk(depth: 20.0 + Double(j % 7) * 0.1, measuredAt: measuredAt, at: next)
                if model.clockStampedAt != before { out.lastAcceptedDelivery = next }
                lastMeasuredAt = max(lastMeasuredAt, measuredAt)
                j += 1
                next = Double(j) * cadence
            }
            let verdict = model.verdict(at: t)
            let stale = model.isStale(at: t)
            out.totalTenths += 1
            if verdict.overlay { out.overlayTenths += 1 }
            if verdict.unavailable { out.unavailableTenths += 1 }
            if stale { out.staleTenths += 1 }
            out.maxClockAge = max(out.maxClockAge, model.clockAge(at: t))
            if verdict.overlay && !overlayWasUp { out.overlayFlashes += 1 }
            overlayWasUp = verdict.overlay
            if t >= observeFrom {
                if stale, out.firstStaleAfter == nil { out.firstStaleAfter = t }
                if verdict.unavailable, out.firstUnavailableAfter == nil { out.firstUnavailableAfter = t }
                if verdict.overlay, out.firstOverlayAfter == nil { out.firstOverlayAfter = t }
            }
        }
        return out
    }
}

// processDepthTick의 필터 뒤 단계(스파이크 거부 · 3 s 표준편차 · 동적 α의 EMA)를 옮긴 것 — 출시 코드와 같은 식·같은 상수다
// (DepthSpikeHold를 그대로 부른다). 시각은 가짜 시계(초)다. 상승 중 α는 0.92라 거의 그대로 통과하지만, 방향이 바뀌는 곳과
// 큰 계단(HK→CM 전환의 깊은 쪽 점프)에서는 필터 출력과 다른 값을 낸다 — 이 단계를 빼면 전환 재생이 틱 차분을 실제보다 깨끗하게 본다.
struct ReplayDepthStage {
    private var emaInitialized = false
    private var lastStableDepth = 0.0
    private var emaSmoothedDepth = 0.0
    private var consecutiveSpikeRejectCount = 0
    private var spikeRejectStartedAt = 0.0
    private var recentDepthBuffer: [Double] = []
    private let stddevBufferSize = 30      // DiveSensorManager.stddevBufferSize: 3 s at 10 Hz

    // corrected: DepthFilter 출력(auto-zero·밀도·칼만 뒤), depthRate: 필터 속도(m/s), t: 이 보간 틱의 시각.
    mutating func apply(corrected: Double, depthRate: Double, at t: Double) -> Double {
        var spikeRejected = false
        if emaInitialized && lastStableDepth > 0.3 {
            let spikeThreshold = max(2.0, lastStableDepth * 0.50)
            let jump = corrected - lastStableDepth
            if jump > spikeThreshold {
                consecutiveSpikeRejectCount = 0
                emaSmoothedDepth = corrected
                lastStableDepth = corrected
            } else if -jump > spikeThreshold {
                if consecutiveSpikeRejectCount == 0 { spikeRejectStartedAt = t }
                consecutiveSpikeRejectCount += 1
                if DepthSpikeHold.forcesAccept(rejectedTicks: consecutiveSpikeRejectCount, heldSeconds: t - spikeRejectStartedAt) {
                    consecutiveSpikeRejectCount = 0
                    emaSmoothedDepth = corrected
                    lastStableDepth = corrected
                } else {
                    spikeRejected = true
                }
            } else {
                consecutiveSpikeRejectCount = 0
            }
        } else {
            consecutiveSpikeRejectCount = 0
        }
        recentDepthBuffer.append(corrected)
        if recentDepthBuffer.count > stddevBufferSize { recentDepthBuffer.removeFirst() }
        var isHighVariance = false
        if recentDepthBuffer.count >= 10 {
            let mean = recentDepthBuffer.reduce(0, +) / Double(recentDepthBuffer.count)
            let variance = recentDepthBuffer.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(recentDepthBuffer.count)
            isHighVariance = variance.squareRoot() > 0.8
        }
        let alpha: Double
        if isHighVariance { alpha = 0.75 }
        else if corrected < 3.0 { alpha = 0.90 }
        else if depthRate < 0 { alpha = 0.92 }
        else if depthRate > 0.5 { alpha = 0.92 }
        else { alpha = 0.90 }
        if !emaInitialized {
            emaSmoothedDepth = corrected
            lastStableDepth = corrected
            emaInitialized = true
        } else if !spikeRejected {
            emaSmoothedDepth = alpha * corrected + (1.0 - alpha) * emaSmoothedDepth
            lastStableDepth = corrected
        }
        return max(0.0, emaSmoothedDepth)
    }
}

// 수락 측정 → 실제 DepthFilter(+ processDepthTick의 EMA·스파이크 단계, 10 Hz 또는 4 Hz) → 실제 DiveCoreEngine·AlarmEngine(1 Hz).
// 엔진의 상승속도 입력은 출시 코드와 같다: 수심을 준 출처별 측정 속도(DepthReplayModel.sparseDepthRateMps — DiveSensorManager.sparseDepthRateMps와
// 같은 식) 또는 nil(1 Hz 틱 차분). `measuredRate: false`는 그 입력을 빼서 계단 수심을 틱 차분으로 읽던 종전 경로를 대조로 돌린다.
// 옮기지 않은 것: 0 m 보호(수심에서는 닿지 않는다), CoreMotion의 서브초 시각(측정 시각은 호출자가 정한다), auto-zero 안정화 전의 EMA 우회
// (재생은 안정화된 상태로 시작한다). 엔진 수심(calcDepth)은 EMA 단계의 출력이다.
// 기반 격자는 0.05 s다 — 10 Hz(0.1 s)와 4 Hz(0.25 s) 보간 틱이 모두 격자 위에 있다. deliver는 매 격자점에서 불린다(호출자는 0.1 s 격자 위의 사건만 만든다).
@MainActor
enum EngineAscentReplay {
    struct Outcome {
        // 상승 경보가 새로 선 초(레벨별).
        var activations: [AlarmLevel: [Int]] = [:]
        // 초마다 엔진의 상승속도(m/min, 음수 = 상승) — DiveMainView가 1 Hz 샘플·ASC RATE·기록 최대에 쓰는 값.
        var ascentRateMpmBySecond: [Int: Double] = [:]
        var calcDepthBySecond: [Int: Double] = [:]
        // 초마다 '속도를 모른다'(ASC RATE '--')였는가.
        var ascentUnknownBySecond: [Int: Bool] = [:]
        // 틱마다 서 있는 상승 경보의 가장 높은 레벨(없으면 키가 없다).
        var ascentLevelBySecond: [Int: AlarmLevel] = [:]
        // 틱마다 엔진이 받은 측정 속도 읽기(.measured 급식일 때만).
        var readingBySecond: [Int: SparseAscentRate.Reading] = [:]

        func count(_ level: AlarmLevel, in range: ClosedRange<Int>? = nil) -> Int {
            (activations[level] ?? []).filter { range?.contains($0) ?? true }.count
        }

        // DiveMainView가 다이브 로그에 남기는 최대 상승속도와 같은 식(max(0, −ascentRate·60)).
        func loggedMaxAscentMpm(in range: ClosedRange<Int>? = nil) -> Double {
            ascentRateMpmBySecond.filter { range?.contains($0.key) ?? true }.map { max(0, -$0.value) }.max() ?? 0
        }
    }

    // 엔진에 넘기는 상승속도 입력.
    enum RateFeed {
        // 출시 규칙: 수심을 준 출처별 측정 속도.
        case measured
        // 대조: 1 Hz 틱 차분만(측정 속도 없음) — 계단 수심을 급상승으로 읽던 경로.
        case tickDifference
        // 대조: 측정 속도를 통합 시계 나이로 0으로 내리던 규칙 — 늦게 도착하는 측정에서 경보가 죽는다.
        case measuredExpiringByClockAge
    }

    static func run(seconds: Int, measuredRate: Bool, interpolationHz: Double = 10, enginePhase: Double = 0,
                    deliver: (inout DepthReplayModel, Double) -> Void) -> Outcome {
        run(seconds: seconds, feed: measuredRate ? .measured : .tickDifference, interpolationHz: interpolationHz,
            enginePhase: enginePhase, deliver: deliver)
    }

    // deliver(model, t): 시각 t(0.05 s 격자)에 도착하는 측정을 모델에 넣는다.
    // enginePhase: 1 Hz 엔진 틱이 정각에서 어긋난 초(0.05 s 격자의 배수, 0 ≤ phase < 1) — 실제 틱은 CM 수신과 위상을 맞추지 않는다.
    //   Outcome의 '초'는 틱 번호다(위상이 0이 아니면 시계 시각 = 틱 번호 + enginePhase).
    static func run(seconds: Int, feed: RateFeed, interpolationHz: Double = 10, enginePhase: Double = 0,
                    deliver: (inout DepthReplayModel, Double) -> Void) -> Outcome {
        var model = DepthReplayModel(diveStartedAt: 0)
        let filter = DepthFilter()
        filter.setDiveMode(true)
        var stage = ReplayDepthStage()
        let engine = DiveCoreEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.alarmEngine.clock = { now }
        var out = Outcome()
        var processed = 0
        var lastProcessedMeasuredAt: Double?
        var calc = 0.0
        var maxCalc = 0.0
        var activeBefore = Set<AlarmLevel>()
        let stepsPerSecond = 20
        let stepsPerTick = Int((Double(stepsPerSecond) / interpolationHz).rounded())
        let tickPeriod = Double(stepsPerTick) / Double(stepsPerSecond)
        let phaseSteps = Int((enginePhase * Double(stepsPerSecond)).rounded())
        for step in 0...(seconds * stepsPerSecond + phaseSteps) {
            let t = Double(step) / Double(stepsPerSecond)    // 나눗셈은 가장 가까운 수로 반올림된다(0.1 s 격자의 값이 종전과 같다)
            now = start.addingTimeInterval(t)
            deliver(&model, t)
            if step % stepsPerTick == 0 {
                // 보간 틱: 새 수락 측정이면 그 측정 간격(측정 시각)을 필터 dt로, 아니면 보간만.
                let accepted = model.acceptedMeasurements.count
                let isNew = accepted != processed
                var sampleDt: Double? = nil
                if isNew {
                    let measuredAt = model.acceptedMeasurements[accepted - 1].measuredAt
                    sampleDt = lastProcessedMeasuredAt.map { max(tickPeriod, measuredAt - $0) } ?? tickPeriod
                    lastProcessedMeasuredAt = measuredAt
                    processed = accepted
                }
                let filtered = filter.update(rawDepth: model.rawDepth, dt: tickPeriod, rawHint: model.rawDepth,
                                             isNewSensorSample: isNew, sensorSampleDt: sampleDt).internal_
                calc = stage.apply(corrected: filtered, depthRate: filter.depthRate, at: t)
                maxCalc = max(maxCalc, calc)
            }
            guard step >= phaseSteps, (step - phaseSteps) % stepsPerSecond == 0, step > phaseSteps else { continue }
            let second = (step - phaseSteps) / stepsPerSecond
            let verdict = model.verdict(at: t)
            let status = DiveTickPlanner.sensorStatus(isDiving: true, isUsingRealSensors: true,
                                                      isUnavailable: verdict.unavailable, isStale: model.isStale(at: t),
                                                      isSurfacing: false)
            var input = CoreEngineInput(depth: calc, calcDepth: calc, elapsedSeconds: 1, bypassSnapDepth: calc,
                                        isDiving: true, maxDepth: maxCalc, diveSeconds: second,
                                        tissuesPN2: Array(repeating: 0.79, count: 16), gfLow: 0.4, gfHigh: 0.85,
                                        tankO2Percent: 21, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6, sensorStatus: status,
                                        predictedNDL3min: 99, displayedNDL: 99, decoRequired: false, ceiling: 0, phase: .diving)
            switch feed {
            case .measured:
                input.sparseDepthRateMps = model.sparseDepthRateMps(at: t)
                input.ascentRateUnknown = model.ascentRateUnknown(at: t)
                input.sparsePairRateMps = model.sparsePairRateMps(at: t)
                out.readingBySecond[second] = model.rateReading(at: t)
            case .tickDifference: input.sparseDepthRateMps = nil
            case .measuredExpiringByClockAge: input.sparseDepthRateMps = model.sparseDepthRateMpsByClockAge(at: t)
            }
            input.depthDeliveryAge = model.deliveryAge(at: t)
            let output = engine.tick(input: input)
            out.ascentRateMpmBySecond[second] = output.ascentRate * 60
            out.calcDepthBySecond[second] = calc
            out.ascentUnknownBySecond[second] = output.ascentRateUnknown
            let active = Set(output.activeAlarms.filter { $0.type == .ascentRate }.map(\.level))
            if let top = active.max() { out.ascentLevelBySecond[second] = top }
            for level in active.subtracting(activeBefore) { out.activations[level, default: []].append(second) }
            activeBefore = active
        }
        return out
    }
}
