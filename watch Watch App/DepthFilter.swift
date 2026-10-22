//
//  DepthFilter.swift
//  DiveComputer
//
//  Professional-grade depth filtering pipeline for Apple Watch Ultra.
//
//  Architecture:
//    rawSensor → Kalman Filter → Hysteresis Gate → Surface Snap → displayDepth
//                                                              → internalDepth (for deco/NDL)
//
//  Design goals:
//    1. Eliminate jitter at shallow depths (0~2m pool testing)
//    2. Preserve fast response to genuine depth changes (safety-critical)
//    3. Separate display depth (stable UI) from internal depth (accurate calculations)
//    4. Match commercial dive computer stability (Suunto, Shearwater level)
//
//  Filter comparison (why Kalman was chosen):
//    - Moving Average: Simple but adds latency proportional to window size.
//      A 5-sample MA at 10Hz = 500ms lag. Unacceptable for rapid descent alerts.
//    - Low-pass (EMA): Single parameter (α). Cannot adapt to signal dynamics.
//      Good for steady-state, poor at tracking step changes.
//    - Kalman Filter: Optimal for our case — models depth as position+velocity,
//      adapts gain based on measurement noise vs process uncertainty.
//      Low latency for real changes, high noise rejection for jitter.
//

import Foundation

// MARK: - DepthFilter Configuration

struct DepthFilterConfig {
    // -- Kalman Filter Parameters --

    /// Process noise (Q): How much we expect depth to change between samples.
    /// Higher = more responsive to actual changes, less smoothing.
    /// v2.8: 0.01→0.03 — 반응성 향상 (Oceanic+ 수준 목표)
    /// v3.0: 0.03→0.05 — Apple Depth 앱 수준 반응성, 급격한 하강/상승 시 즉각 추적
    /// v4.0.2 (Apr 28): 0.05→0.08 — 사용자 보고 "수심 반응 늦음" — Kalman이 센서 더 신뢰 (latency -50~100ms)
    var processNoise: Double = 0.08

    /// Measurement noise (R): Expected variance of sensor readings.
    /// Apple Watch Ultra depth sensor has ~±0.1m accuracy at shallow depths.
    /// v2.8: 0.08→0.05 — 센서 신뢰도 향상, 더 빠른 추적
    var measurementNoise: Double = 0.05

    /// Adaptive noise: Increase measurement noise at shallow depths
    /// where wave action and sensor noise are proportionally larger.
    var shallowDepthThreshold: Double = 3.0   // meters
    /// v3.0: 2.0→1.5 — 얕은 수심 과도한 평활화 제거, Apple Depth 앱 수준 반응성
    /// v4.0.2 (Apr 28): 1.5→1.2 — Ultra 센서 노이즈 실측 반영, 얕은 수심 추가 응답성 (-30~50ms)
    var shallowNoiseMultiplier: Double = 1.2

    // -- Rapid Change Detection --

    /// If depth changes more than this between consecutive raw readings,
    /// trust the sensor immediately (bypass smoothing).
    /// Prevents dangerous lag during rapid descent/ascent.
    var rapidChangeThreshold: Double = 1.5    // meters

    /// Kalman gain override for rapid changes (near 1.0 = trust sensor fully)
    var rapidChangeGain: Double = 0.85

    // -- Display Hysteresis --

    /// Minimum change required to update the displayed depth value.
    /// Prevents the UI from flickering between adjacent values.
    /// v3.0: 얕은 수심 0.05m — Apple Depth 앱 수준의 미세한 변화 즉시 반영
    ///       깊은 수심 0.1m — 원거리에선 0.1m 단위로 안정
    /// Kalman + spike rejection 이미 적용 → 표시단 hysteresis는 최소화
    var displayHysteresisShallow: Double = 0.05 // meters (shallow < 5m)
    var displayHysteresisDeep: Double = 0.1     // meters (for depth >= 5m)

    // -- Water Density Correction --

    /// 해수/담수 밀도 보정 계수
    /// 해수: 1.025 (기본), 담수: 1.000
    /// v1.1.2 (2026-06 audit DEPTH-ACC-001) 결정: 보정 '유지'(제거 금지).
    ///   CMWaterSubmersionMeasurement.depth는 이미 m 단위 시스템 계산값이지만, 워치는 염도를 측정할 수
    ///   없어 고정 밀도(다이빙 표준=해수 1.025)를 가정해 압력→수심 변환한다. 따라서 담수(저밀도)에서는
    ///   같은 실제 수심에서 압력이 낮아 시스템값이 ~2.4% '과소' → ×(1.025/1.000)로 실제 수심에 맞춤.
    ///   해수 모드는 ×1.0 no-op(=애플 Depth 앱과 동일) → 해수가 정확하다는 사실이 'Apple=해수가정'을 방증.
    ///   ⚠️ 이 보정을 제거하면 담수에서 ~2.4% '과소표시'가 되어 보수 불변식 위반(절대 얕게 표시 금지) →
    ///   제거하지 말 것. (선택) 담수 풀 실측으로 계수 미세검증은 가능하나 부호/유지는 확정.
    var waterDensity: Double = 1.025

    // -- Outlier Rejection --

    /// Kalman 추정값 대비 이 값 이상 점프하면 센서 스파이크로 판단
    /// 연속 3회 이상이면 진짜 급변으로 수용
    var outlierThreshold: Double = 10.0   // meters

    // -- Surface Snap --

    /// Below this raw sensor depth, we consider the diver at surface.
    /// Combined with hysteresis to prevent toggling.
    /// v3.0: 0.2m→0.05m — Apple Depth 앱과 동일한 5cm 정밀 스냅
    /// 이전: 0.05~0.2m 사이는 0.0으로 보이지 않음 (과도 스냅)
    /// 현재: 5cm 이하만 0.0으로 스냅, 5cm+ 즉시 표시
    var surfaceSnapThreshold: Double = 0.05   // meters — raw below this → snap to 0

    /// Once snapped to surface, raw must exceed this to "unsnap".
    /// Creates a dead zone: 0.0 ~ 0.5m shows as 0.0m
    /// Diver must genuinely submerge past 0.5m to show non-zero depth.
    var surfaceUnsnapThreshold: Double = 0.5  // meters

    /// Transition zone: between snap and unsnap thresholds,
    /// depth ramps linearly from 0 to actual (prevents jump from 0→0.5).
    var surfaceTransitionEnabled: Bool = true

    // -- Surface Auto-Zero Calibration --
    // 상용 다이브컴퓨터의 "surface auto-zero" 기능:
    // 대기압 변동(고도, 기상)으로 인한 수심 센서 오프셋을 자동 보정.
    // idle 상태에서 EMA로 오프셋을 추적하고, diving 진입 시 고정.

    /// Auto-zero 보정 활성화 여부
    var autoZeroEnabled: Bool = true

    /// 앱 시작 후 안정화 대기 샘플 수 (10Hz 기준 30 = 3초)
    /// 센서 웜업 노이즈를 무시하기 위해 최초 이 수만큼의 샘플은 보정에 사용하지 않음
    /// v3.2: 30 → 10 — Apple Watch Ultra 바로미터는 1초면 충분히 안정됨 (warm conditions)
    /// v4.0.8 (audit fix Se1): 10 → 30 — cold-water thermal lag(10–15s) 일부 흡수.
    ///   ±0.3m offset drift 위험 vs. 3초 표시 지연 trade-off 에서 안전 선택.
    ///   완전한 cold-water 보호는 setWaterTemperature 신호와 결합돼야 하나, 단순 3초 마진으로
    ///   실측 case의 대부분(thermal lag 5–8s)을 흡수.
    var autoZeroStabilizationSamples: Int = 30

    /// EMA(지수이동평균) 스무딩 계수 — 오프셋이 급변하지 않도록 느린 적응
    /// α = 0.02 → 시정수 약 50샘플(5초), 안정적인 수면 상태에서만 유의미하게 변화
    var autoZeroEmaAlpha: Double = 0.02

    /// 최대 보정량 (m) — 이 값을 초과하는 rawDepth는 오프셋으로 채택하지 않음
    /// Apple Watch Ultra는 고도/기압/실내외 변화로 **최대 5~8m** 오프셋 발생 가능
    /// v3.2: 3.5m → 10m — 육상에서 "3.5m 거짓 표시" 버그 해결
    ///       사용자 경험 실측: 육상에서 3.5m 오프셋 발생 → 이전 값(3.5)이 경계에 걸려 calibration 실패
    ///       10m 초과 = 실제 수중 진입 또는 센서 이상으로 판단
    var autoZeroMaxOffset: Double = 10.0

    /// 이 보정된 수심 이상이면 오프셋 고정 (다이빙 진입으로 간주)
    var autoZeroFreezeDepth: Double = 1.0

    /// 이 보정된 수심 이하로 복귀하면 재보정 시작 (수면 복귀로 간주)
    var autoZeroResumeDepth: Double = 0.5

    // -- Surface Re-Zero (수면 기준압 재보정) --
    /// 수면 판정 수심 — 이 값 미만이면 수면으로 간주
    var surfaceReZeroDepth: Double = 0.3
    /// 수면 유지 시간 (초) — 이 시간 이상 surfaceReZeroDepth 미만 유지 시 기준압 리셋
    var surfaceReZeroHoldSeconds: Double = 5.0
    /// UI 수면 강제 0m 처리 임계값 — 이 값 미만이면 display=0
    var uiZeroThreshold: Double = 0.5
}

// MARK: - Kalman State

/// 1D Kalman filter state for depth estimation.
/// Models depth as a scalar with velocity implicitly handled
/// through process noise covariance.
private struct KalmanState {
    var estimate: Double = 0.0      // Current depth estimate (meters)
    var errorCovariance: Double = 1.0  // Estimation uncertainty (P)
    var velocity: Double = 0.0      // Estimated depth rate (m/s) — for adaptive gain
}

// MARK: - DepthFilter

/// Professional depth filtering pipeline.
///
/// Usage:
/// ```
/// let filter = DepthFilter()
/// // Called at 10Hz from DiveSensorManager's interpolation timer
/// let result = filter.update(rawDepth: sensorValue, dt: 0.1)
/// uiLabel.text = String(format: "%.1f", result.displayDepth)
/// decoEngine.update(depth: result.internalDepth)
/// ```
final class DepthFilter {

    // MARK: - Output

    /// Filtered depth for UI display (stable, hysteresis-applied)
    private(set) var displayDepth: Double = 0.0

    /// Filtered depth for internal calculations (Kalman output, no hysteresis)
    /// Use this for deco algorithms, NDL, ascent rate, max depth tracking.
    /// **NOTE**: surface snap이 적용됨 — 다이빙 중 센서가 5초 이상 0.5m 미만 stuck 시 0으로 snap.
    /// ceiling 위반 같은 critical 안전 비교는 `bypassSnapDepth` 사용 권장.
    private(set) var internalDepth: Double = 0.0

    /// v4.0.8 (audit fix S1): surface snap 비적용 Kalman 출력.
    /// `internalDepth`는 다이빙 중에도 5초 hold 후 0으로 snap될 수 있어 ceiling 알람을
    /// 무력화할 수 있음. 이 필드는 AutoZero+Kalman 결과 그대로 노출 — ceiling 위반 비교 전용.
    private(set) var bypassSnapDepth: Double = 0.0

    /// Estimated descent/ascent rate in m/s (positive = descending)
    private(set) var depthRate: Double = 0.0

    // MARK: - Configuration

    private var config: DepthFilterConfig

    // MARK: - Internal State

    private var kalman = KalmanState()
    private var previousRawDepth: Double = 0.0
    private var isSnappedToSurface: Bool = true
    private var lastDisplayDepth: Double = 0.0
    private var isInitialized: Bool = false

    // Rate calculation (moving window for stability)
    // 가변 주기(1/2/4/5/10Hz)에서 샘플 개수×현재 dt를 시간으로 쓰면
    // 주기 전환 직후 속도가 최대 2.5배 왜곡된다. 누적 경과시간을 각 값과 함께 보관한다.
    private struct RatePoint {
        let depth: Double
        let elapsed: Double
    }
    private var rateHistory: [RatePoint] = []
    private var rateElapsed: Double = 0
    private let rateWindowSeconds: Double = 1.0

    // Outlier rejection (센서 스파이크 방어)
    private var outlierCount: Int = 0

    // Surface Auto-Zero Calibration State
    private var surfaceOffset: Double = 0.0     // 현재 보정 오프셋 (m)
    private var initialSurfaceOffset: Double = 0.0  // v3.1: 초기 안정화 시점 offset (drift guard 기준)
    private var isCalibrating: Bool = true       // 수면 보정 활성 (diving 시 고정)
    private var calibrationSamples: Int = 0      // 실제 센서 샘플 수(보간 틱 제외)
    private var calibrationElapsed: Double = 0   // 실제 샘플 간 누적 경과시간
    private var isAutoZeroReady: Bool = false     // 최초 안정화 완료 여부(실제 샘플 ≥2개 & ≥3초)
    /// v1.1.7 (2026-09, 실기기 전 감사 P1): '다이브 중이라 offset 학습을 멈춘다'와 '파이프라인이
    ///   안정화됐다'는 **다른 사실**인데 한 플래그가 둘 다 나타내고 있었다. setDiveMode(true)가
    ///   isAutoZeroReady를 강제로 켜면 isAutoZeroStabilized도 함께 참이 돼, 수중 재부팅 복구가
    ///   기다리도록 만들어진 게이트(DiveMainView tick1s)가 **첫 틱에 통과**한다 — 그 시점의
    ///   calcDepth는 아직 0.0이라 '수면 재부팅'으로 판정돼 25 m에서 다이브가 종료됐다.
    ///   offset 동결은 이 플래그가 담당하고, 안정화 여부는 isAutoZeroReady만 말한다.
    private var autoZeroFrozenForActiveDive: Bool = false
    /// v3.3: CMWaterSubmersion 상태 캐시 — 중복 이벤트 방어용
    /// true: 하드웨어가 수중을 확정한 상태, false: 수면 또는 미확정
    private var isSubmergedConfirmed: Bool = false

    /// v4.0: Stuck-shallow 자동 복구 카운터
    /// CM 이벤트 누락 시 (HK fallback / CM glitched) 백업 안전망.
    /// "얕은 수심에서 속도 ~0이 prolonged" 조건에서 강제 baseline 재학습.
    private var stuckShallowSeconds: Double = 0

    // internalDepth 일관성 체크 (고주파 노이즈 방지)
    private var previousKalmanOutput: Double = 0.0
    private var samplesSinceReset: Int = 0

    // 다이빙 모드 인식 — 수면 스냅 억제
    // 다이빙 중 센서 갭으로 인한 거짓 수면 스냅 방지
    var isDiveMode: Bool = false

    // Surface Re-Zero: 수면 기준압 자동 재보정
    private var surfaceReZeroSeconds: Double = 0  // 연속 수면 유지 시간 (초)
    private var surfaceReZeroTriggered: Bool = false  // 이번 수면 구간에서 이미 리셋했는지

    // Surface Lock: 비다이빙 모드에서 수면 고정 (0m 오표시 방지)
    // 0.15m 미만이 3초 연속 유지 → 강제 0.0 고정
    // 0.3m 초과 시 해제 → 실제 잠수 반응 허용
    private var surfaceLockActive: Bool = false
    private var surfaceLockSeconds: Double = 0

    // MARK: - Init

    init(config: DepthFilterConfig = DepthFilterConfig()) {
        self.config = config
    }

    // MARK: - Public API

    /// Process a new raw depth reading from the sensor.
    ///
    /// - Parameters:
    ///   - rawDepth: Raw sensor depth in meters (≥ 0)
    ///   - dt: Time since last update in seconds (typically 0.1 for 10Hz)
    /// - Returns: Tuple of (displayDepth, internalDepth) for convenience
    @discardableResult
    func update(
        rawDepth: Double,
        dt: Double,
        rawHint: Double? = nil,
        isNewSensorSample: Bool = true,
        sensorSampleDt: Double? = nil
    ) -> (display: Double, internal_: Double) {

        // Kalman/EMA 보간은 타이머 dt로 계속 구동하되, auto-zero·수면 복구
        // 카운터는 실제 센서 샘플이 도착한 틱에서만 시간을 누적한다.
        // 그렇지 않으면 1Hz CM 값을 10Hz로 반복 소비해 10배 빠른 재영점을 한다.
        let stateDt = isNewSensorSample ? max(0, sensorSampleDt ?? dt) : 0

        // ━━━ Surface Auto-Zero Calibration ━━━
        // 대기압 오프셋 제거: rawDepth에서 surfaceOffset을 빼서 0점 보정
        // 밀도 보정/Kalman 이전에 적용하여 전체 파이프라인이 보정된 수심을 사용
        let zeroedRaw: Double
        if config.autoZeroEnabled {
            if isNewSensorSample {
                calibrationSamples += 1
                calibrationElapsed += stateDt
            }
            zeroedRaw = applyAutoZeroCalibration(
                rawDepth: rawDepth,
                stateDt: stateDt,
                isNewSensorSample: isNewSensorSample
            )
        } else {
            zeroedRaw = rawDepth
        }

        // 담수/해수 밀도 보정(DEPTH-ACC-001 유지 결정 — config.waterDensity 주석 참조):
        //   시스템 depth는 해수 밀도 가정값이라 담수에선 ~2.4% 과소 → ×(1.025/담수)로 실제 수심 복원.
        //   해수는 ×1.0 no-op. 제거 시 담수 과소표시(불변식 위반)이므로 부호/유지 고정.
        let densityCorrected = zeroedRaw * (1.025 / config.waterDensity)
        let clampedRaw = max(0.0, densityCorrected)

        samplesSinceReset += 1

        // First reading: initialize Kalman state directly
        if !isInitialized {
            kalman.estimate = clampedRaw
            kalman.errorCovariance = config.measurementNoise
            previousRawDepth = clampedRaw
            previousKalmanOutput = clampedRaw
            isInitialized = true
            applyPostFiltering(kalmanOutput: clampedRaw, rawDepth: clampedRaw, stateDt: stateDt)
            return (displayDepth, internalDepth)
        }

        // Step 0: Outlier rejection (센서 스파이크 방어)
        // Kalman 추정값 대비 outlierThreshold(10m) 이상 점프 → 스파이크로 판단
        // 연속 3회 이상이면 진짜 급변(free fall 등)으로 수용
        let deltaFromEstimate = abs(clampedRaw - kalman.estimate)
        if deltaFromEstimate > config.outlierThreshold {
            outlierCount += 1
            if outlierCount < 3 {
                // 스파이크: 이번 샘플 무시, 이전 추정값 유지
                previousRawDepth = clampedRaw
                return (displayDepth, internalDepth)
            }
            // 연속 3회 → 진짜 급변, 아래로 진행 (outlierCount는 normal path에서 리셋)
        }
        outlierCount = 0

        // Step 1: Rapid change detection
        // rawHint: EMA 스무딩 전 원본 수심으로 급변 감지 → 하강/상승 반응성 유지
        // EMA가 스파이크를 완화하므로 clampedRaw(스무딩 후)만 쓰면 rapid change를 놓칠 수 있음
        let hintRaw = rawHint ?? clampedRaw
        let rawDelta = abs(hintRaw - previousRawDepth)
        let isRapidChange = rawDelta > config.rapidChangeThreshold

        // Step 2: Adaptive measurement noise
        let effectiveR = adaptiveMeasurementNoise(for: clampedRaw)

        // Step 3: Kalman filter update
        let kalmanOutput: Double
        if isRapidChange {
            // Bypass normal Kalman — trust sensor for safety
            kalmanOutput = config.rapidChangeGain * clampedRaw +
                          (1.0 - config.rapidChangeGain) * kalman.estimate
            kalman.estimate = kalmanOutput
            // Reset covariance to reflect high confidence in new position
            kalman.errorCovariance = effectiveR
        } else {
            kalmanOutput = kalmanUpdate(measurement: clampedRaw, dt: dt, R: effectiveR)
        }

        // Step 4: Compute depth rate
        // v1.1.7 (2026-09 감사): 이동창 누적에 명목 타이머 간격(dt = interpolationInterval)을 쓰면,
        //   watchOS가 타이머를 지연·코얼레싱했을 때 실제로는 1초가 지났는데 0.1초로 계산돼
        //   그 사이의 수심 변화가 최대 10배 빠른 속도로 잡힌다. depthRate는 FSM의 수면 확인
        //   (|velocity| < 0.08)과 진입 판정에 쓰이므로, 부풀려진 속도는 수면 판정을 지연시킨다.
        //   실제 센서 샘플이 도착한 틱에서는 측정 간격(sensorSampleDt)을 쓴다 — stateDt와 같은 기준.
        // v1.1.7 (2026-09, 감사 P1): 이동창을 **센서 샘플이 도착한 틱에서만** 전진시킨다.
        //   종전 `isNewSensorSample ? max(dt, sensorSampleDt) : dt`는 보간 틱마다 명목 dt를 더하고,
        //   샘플이 오는 틱에서 그 샘플 구간 전체를 **다시** 더했다. 센서 1 Hz / 보간 10 Hz인 실제
        //   구성에서 분모가 실시간 1초당 약 1.9초씩 늘어나 depthRate가 참값의 ~55%로 읽혔다
        //   (측정: 참 +0.500 m/s → 평균 0.274, 참 −0.300 → −0.162; 센서와 보간이 같은 주기일 때만 1.00).
        //   depthRate는 DiveStateEngine의 속도 입력이라, 0.15 m/s 진입 게이트가 0.25 m/s 하강에서도
        //   거의 통과하지 못해 다이빙 전이 자체가 실패할 수 있었다.
        //   바로 위 stateDt가 이미 같은 규칙(비-샘플 틱은 0 기여)을 쓴다.
        if isNewSensorSample {
            updateDepthRate(currentDepth: kalmanOutput, dt: max(dt, sensorSampleDt ?? dt))
        }

        // Step 5: Post-filtering (surface snap, hysteresis)
        applyPostFiltering(kalmanOutput: max(0.0, kalmanOutput), rawDepth: clampedRaw, stateDt: stateDt)

        // Step 6: Surface Lock (비다이빙 모드 전용)
        // 수면에서 0.1~0.2m 미세 노이즈가 0m으로 안 내려가는 경우 방어
        if isNewSensorSample && !isDiveMode && clampedRaw < 0.15 {
            surfaceLockSeconds += stateDt
            if surfaceLockSeconds >= 3.0 {  // 3초
                surfaceLockActive = true
            }
        } else if isNewSensorSample && clampedRaw > 0.3 {
            surfaceLockActive = false
            surfaceLockSeconds = 0
        }

        if surfaceLockActive {
            displayDepth = 0.0
            internalDepth = 0.0
        }

        // previousRawDepth: rapid change detection용으로 rawHint(원본) 기반 갱신
        previousRawDepth = rawHint ?? clampedRaw
        return (displayDepth, internalDepth)
    }

    /// Reset filter state (e.g., when dive ends)
    ///
    /// **Intentionally preserved across filter reset: `isSubmergedConfirmed`.**
    /// Clearing this state can regress the v1.1.4 submerged-state P1.
    ///
    /// v2.0 (2026-09, 출시 전 감사) — 왜 여기서 지우지 않는가:
    ///   이 플래그는 필터의 내부 상태가 아니라 **CM 하드웨어 래치의 거울**이다
    ///   (WaterSubmersionManager의 `.submerged`/`.notSubmerged` 델리게이트가 유일한 정당한 기록자이며,
    ///   handleSubmersionBegin/End 두 곳에서만 바뀐다). 그 이벤트는 **에지 트리거**라,
    ///   여기서 false로 지우면 다음 상태 변화가 올 때까지 되돌릴 방법이 없다.
    ///   그런데 reset()은 같은 자리에서 형제 가드 두 개(`isAutoZeroReady`,
    ///   `autoZeroFrozenForActiveDive`)를 지운다. 그래서 이 플래그까지 지우면 안정화 분기
    ///   (`applySurfaceAutoZero`의 초기 오프셋 채택)에 남는 가드가 하나도 없어지고,
    ///   수중에서 리셋이 일어난 세션은 실수심(~6 m)을 surface offset으로 흡수해 corrected≈0 m가 된다 →
    ///   `completeRecovery`가 '수면 재부팅'으로 오판 → 다이버가 물속에 있는데 다이브가 종료된다.
    ///   그것이 v1.1.4의 P1이고, 이 플래그는 그 결함을 막으려고 도입됐다.
    ///
    ///   장기적으로는 `resetFilterState()`(칼만/EMA/보정 등 필터 내부)와
    ///   `resetDiveSession()`(세션 종료가 확정된 경우에만 세션 상태까지)로 나누는 것이 옳다.
    ///   이번 릴리스에서는 P1 동작 범위를 건드리지 않기 위해 구조 개편 없이 의도만 명시하고
    ///   `DepthFilterSubmergedResetTests`로 고정한다. 나눌 때는 이 플래그를 지우는 쪽을
    ///   **CM 델리게이트가 실제로 해체된 경로**(WaterSubmersionManager.stop/restart)에만 두어,
    ///   다음 실제 이벤트가 거울을 다시 세우게 해야 한다.
    func reset() {
        kalman = KalmanState()
        previousRawDepth = 0.0
        isSnappedToSurface = true
        lastDisplayDepth = 0.0
        displayDepth = 0.0
        internalDepth = 0.0
        depthRate = 0.0
        isInitialized = false
        rateHistory.removeAll()
        rateElapsed = 0
        outlierCount = 0
        previousKalmanOutput = 0.0
        samplesSinceReset = 0
        surfaceSnapHoldSeconds = 0
        isDiveMode = false

        // Auto-zero 상태 리셋 — 다이빙 종료 후 재보정 시작
        surfaceOffset = 0.0
        initialSurfaceOffset = 0.0
        isCalibrating = true
        calibrationSamples = 0
        calibrationElapsed = 0
        isAutoZeroReady = false
        autoZeroFrozenForActiveDive = false
        surfaceReZeroSeconds = 0
        surfaceReZeroTriggered = false

        // Surface Lock 리셋
        surfaceLockActive = false
        surfaceLockSeconds = 0
    }

    /// Update configuration (e.g., user preferences)
    func updateConfig(_ newConfig: DepthFilterConfig) {
        self.config = newConfig
    }

    /// 해수/담수 밀도만 업데이트 (설정 변경 시 호출)
    func setWaterDensity(_ density: Double) {
        config.waterDensity = density
    }

    // 원시 수심 하나를 이 필터의 출력 단위로 옮긴다 — update()가 칼만 앞에서 하는 두 보정(수면 오프셋, 밀도)만.
    // 필터를 지나지 않은 값(늦게 온 HK 최대)을 필터 출력과 견줄 때 쓴다. 필터 상태는 바꾸지 않는다.
    func correctedDepth(fromRaw rawDepth: Double) -> Double {
        let zeroed = config.autoZeroEnabled ? max(0.0, rawDepth - surfaceOffset) : rawDepth
        return max(0.0, zeroed * (1.025 / config.waterDensity))
    }

    /// 다이브 활성 중에는 수면 offset을 새로 학습하지 않는다.
    /// 수중 콜드런치에서 CM begin 이벤트가 누락돼도 실수심을 offset으로 흡수하지 않게 한다.
    func setDiveMode(_ active: Bool) {
        isDiveMode = active
        guard active else { return }

        isCalibrating = false
        surfaceReZeroSeconds = 0
        surfaceReZeroTriggered = false
        stuckShallowSeconds = 0
        if !isAutoZeroReady && !autoZeroFrozenForActiveDive {
            // v1.1.7: 안정화 플래그는 건드리지 않는다 — offset만 동결한다(위 선언 주석 참조).
            autoZeroFrozenForActiveDive = true
            surfaceOffset = 0
            initialSurfaceOffset = 0
            diveLog("🔒 Auto-zero frozen for active dive before stabilization — offset forced to 0m")
        }
    }

    /// v4.0.1 (Apr 28): 수온 업데이트 — 차가운 물에서 적응형 필터링
    /// Apple Watch Ultra 수심 센서는 <5°C에서 정확도 ±0.5m로 저하 (Apple 공식 사양).
    /// 정상 수온(0.05) 대비 측정 노이즈를 동적으로 증가 → Kalman이 더 보수적으로 평활화.
    /// DiveSensorManager에서 sensorWaterTemperature 변경 시 호출.
    func setWaterTemperature(_ celsius: Double?) {
        guard let temp = celsius else { return }
        // 5°C 이하: noise 2.5x (0.05→0.125), 10°C 이하: 1.5x (0.05→0.075), 정상: 1.0x
        let multiplier: Double
        if temp < 5.0 {
            multiplier = 2.5
        } else if temp < 10.0 {
            multiplier = 1.5
        } else {
            multiplier = 1.0
        }
        let baseNoise = 0.05  // DepthFilterConfig 기본값
        config.measurementNoise = baseNoise * multiplier
    }

    // MARK: - Kalman Filter Core

    /// Standard 1D Kalman filter step.
    ///
    /// Predict:
    ///   x̂⁻ = x̂ₖ₋₁   (assume depth doesn't change — motion is noise)
    ///   P⁻  = Pₖ₋₁ + Q
    ///
    /// Update:
    ///   K  = P⁻ / (P⁻ + R)
    ///   x̂  = x̂⁻ + K(z - x̂⁻)
    ///   P  = (1 - K)P⁻
    ///
    private func kalmanUpdate(measurement z: Double, dt: Double, R: Double) -> Double {
        let Q = config.processNoise * dt  // Scale process noise by time step

        // Predict
        let predictedEstimate = kalman.estimate
        let predictedP = kalman.errorCovariance + Q

        // Update
        let innovation = z - predictedEstimate
        let S = predictedP + R  // Innovation covariance
        let K = predictedP / S  // Kalman gain

        kalman.estimate = predictedEstimate + K * innovation
        kalman.errorCovariance = (1.0 - K) * predictedP

        // Clamp covariance to prevent numerical drift
        // 최소값 0.01: 너무 낮으면 필터가 새 측정값을 무시하게 됨 (deaf filter)
        kalman.errorCovariance = max(0.01, min(kalman.errorCovariance, 10.0))

        return kalman.estimate
    }

    // MARK: - Adaptive Noise

    /// Increase measurement noise at shallow depths to suppress wave/splash jitter.
    private func adaptiveMeasurementNoise(for depth: Double) -> Double {
        if depth < config.shallowDepthThreshold {
            // Linear interpolation: max noise at 0m, normal noise at threshold
            let factor = 1.0 + (config.shallowNoiseMultiplier - 1.0) *
                         (1.0 - depth / config.shallowDepthThreshold)
            return config.measurementNoise * factor
        }
        return config.measurementNoise
    }

    // MARK: - Depth Rate

    /// Compute stable depth rate using a short moving window.
    private func updateDepthRate(currentDepth: Double, dt: Double) {
        guard dt > 0 else { return }

        let instantRate = rateHistory.last.map { (currentDepth - $0.depth) / dt } ?? 0

        rateElapsed += dt
        rateHistory.append(RatePoint(depth: currentDepth, elapsed: rateElapsed))

        // 최근 약 1초 창. cutoff 직전 point 하나는 남겨 경계 근처 기울기를 안정화한다.
        let cutoff = rateElapsed - rateWindowSeconds
        while rateHistory.count > 2, rateHistory[1].elapsed <= cutoff {
            rateHistory.removeFirst()
        }

        if rateHistory.count >= 2,
           let oldest = rateHistory.first,
           let newest = rateHistory.last {
            let windowDt = newest.elapsed - oldest.elapsed
            depthRate = windowDt > 0 ? (newest.depth - oldest.depth) / windowDt : 0.0
        } else {
            depthRate = instantRate
        }
    }

    // MARK: - Post-Filtering Pipeline

    /// Apply surface snap and display hysteresis after Kalman filtering.
    private func applyPostFiltering(kalmanOutput: Double, rawDepth: Double, stateDt: Double) {

        // === Internal Depth ===
        // For calculations (deco, NDL): use Kalman output directly,
        // but still apply surface snap (0.5m raw → 0 internal)
        // to prevent false dive starts from surface noise.
        let snappedInternal = applySurfaceLogic(kalmanOutput: kalmanOutput, rawDepth: rawDepth, stateDt: stateDt)

        // v4.0.8: ceiling 알람 전용 — surface snap 미적용 Kalman 결과를 별도 노출.
        // internalDepth와 달리 다이빙 중 5초 hold 없이 즉시 Kalman 값을 그대로 반영.
        bypassSnapDepth = max(0.0, kalmanOutput)

        // internalDepth는 항상 Kalman 출력을 반영 (급속 하강/상승 시 stale 방지)
        // 이전 jump guard(>1.2m 변동 시 갱신 보류)는 안전 위험:
        //   급속 하강 시 deco/NDL 엔진이 실제보다 얕은 수심을 받음
        //   → NDL 과대/상승속도 경고 누락 → 안전 위반
        // Kalman 필터 자체가 이미 노이즈를 평활화하므로 추가 suppression 불필요
        internalDepth = snappedInternal
        previousKalmanOutput = snappedInternal

        // === Display Depth ===
        // 1m 이하 노이즈 플로어 강화: 잠수 상태가 아닌 한(surface snap 상태),
        // 1m 이하 변동은 표면(0.0)으로 처리 (파도/스플래시 억제)
        let effectiveDisplay: Double
        if snappedInternal < 1.0 && isSnappedToSurface {
            effectiveDisplay = 0.0
        } else {
            effectiveDisplay = snappedInternal
        }

        // Apply hysteresis on top for stable UI.
        displayDepth = applyDisplayHysteresis(filteredDepth: effectiveDisplay)
        lastDisplayDepth = displayDepth
    }

    /// Surface snap with hysteresis to prevent 0↔0.x toggling.
    ///
    /// State diagram:
    /// ```
    ///   [Snapped to 0]  ── raw > unsnapThreshold (0.8m) ──→  [Tracking]
    ///        ↑                                                     │
    ///        └──── raw < snapThreshold (0.5m) ────────────────────┘
    /// ```
    ///
    /// Transition zone (0.5m ~ 0.8m):
    ///   When transitioning from snapped→tracking, depth ramps linearly
    ///   from 0 to avoid a visual jump from 0.0→0.8.
    ///
    /// 다이빙 모드 보호:
    ///   isDiveMode=true 일 때 surface snap 전환을 억제하여
    ///   센서 갭으로 인한 거짓 0m 표시를 방지.
    private var surfaceSnapHoldSeconds: Double = 0  // 5초 — 다이빙 중 surface snap 전환에 필요한 연속 수면 유지 시간

    private func applySurfaceLogic(kalmanOutput: Double, rawDepth: Double, stateDt: Double) -> Double {
        if isSnappedToSurface {
            // Currently showing 0.0 — wait for genuine submersion
            if rawDepth > config.surfaceUnsnapThreshold {
                isSnappedToSurface = false
                surfaceSnapHoldSeconds = 0
                return kalmanOutput
            }
            // In transition zone: optionally ramp
            if config.surfaceTransitionEnabled &&
               rawDepth > config.surfaceSnapThreshold &&
               rawDepth <= config.surfaceUnsnapThreshold {
                let range = config.surfaceUnsnapThreshold - config.surfaceSnapThreshold
                let progress = (rawDepth - config.surfaceSnapThreshold) / range
                return kalmanOutput * progress
            }
            return 0.0
        } else {
            // Currently tracking real depth — check if returning to surface
            if rawDepth < config.surfaceSnapThreshold {
                if isDiveMode {
                    // 다이빙 중: 연속 5초 이상 snap threshold 미만일 때만 surface snap
                    // 센서 갭이나 일시적 0m 드롭에서 깜빡임 방지
                    surfaceSnapHoldSeconds += stateDt
                    if surfaceSnapHoldSeconds >= 5.0 {
                        isSnappedToSurface = true
                        surfaceSnapHoldSeconds = 0
                        return 0.0
                    }
                    // 아직 확인 중 → Kalman 출력 유지 (0으로 스냅하지 않음)
                    return kalmanOutput
                } else {
                    // 비다이빙: 즉시 surface snap (기존 동작)
                    isSnappedToSurface = true
                    surfaceSnapHoldSeconds = 0
                    return 0.0
                }
            } else {
                // snap threshold 이상 → 카운터 리셋
                surfaceSnapHoldSeconds = 0
            }
            return kalmanOutput
        }
    }

    /// Display hysteresis: suppress small fluctuations in the shown value.
    ///
    /// 0.1m 히스테리시스 전체 수심 (Oceanic+ 수준 정밀도).
    /// Always allow update toward 0.0 (surfacing is always shown).
    private func applyDisplayHysteresis(filteredDepth: Double) -> Double {
        // Surface: always show 0.0
        if filteredDepth <= 0.0 {
            return 0.0
        }

        let threshold: Double
        if filteredDepth < 5.0 {
            threshold = config.displayHysteresisShallow
        } else {
            threshold = config.displayHysteresisDeep
        }

        let delta = abs(filteredDepth - lastDisplayDepth)

        if delta >= threshold {
            // Round to 0.1m for clean display
            return (filteredDepth * 10).rounded() / 10
        }

        // Approaching surface: always update downward to not miss surfacing
        if filteredDepth < lastDisplayDepth && filteredDepth < 1.0 {
            return (filteredDepth * 10).rounded() / 10
        }

        return lastDisplayDepth
    }

    // MARK: - Surface Auto-Zero Calibration

    /// 현재 surface offset 값 (m) — 디버그/로그용 읽기 전용
    var currentSurfaceOffset: Double { surfaceOffset }

    /// 최초 안정화 완료 여부 — DiveSensorManager에서 로그 출력용
    var isAutoZeroStabilized: Bool { isAutoZeroReady }

    /// v3.2: 수중에서 앱을 켠 경우 대응
    /// CMWaterSubmersionManager (Apple Watch Ultra 하드웨어)가 수중 감지 시 호출
    /// auto-zero calibration이 잘못된 offset을 채택한 것을 즉시 취소
    ///
    /// 시나리오 A — 육상 시작: submerged 이벤트 안 옴 → 정상 calibration 진행 → offset=3.5m 채택 → 0m 표시
    /// 시나리오 B — 수중 시작: 초기 offset=5m 잘못 채택 → CM이 곧 submerged 이벤트 → **offset 강제 리셋** → 실제 수심 표시
    ///
    /// v3.3: 중복 호출 방어 (idempotent)
    /// 센서 에러 복구 시 delegate 재생성 → wasSubmerged 리셋 → 이벤트 재발행 가능
    /// 이미 수중 상태면 safe early-return으로 다이빙 중 오동작 방지
    func handleSubmersionBegin() {
        // v3.3: 이미 수중 상태면 중복 호출 무시 (다이빙 중 재호출 방지)
        if isSubmergedConfirmed {
            diveLog("💧 CM submerged (duplicate) — already in underwater state, ignoring")
            return
        }

        // 수중 확정 → auto-zero 잘못 채택한 offset 즉시 취소
        // offset을 0으로 리셋하여 rawDepth(= 대기압 오프셋 + 실제 수심)를 모두 통과시킴
        // 대기압 오프셋은 나중에 수면 복귀 시 재calibration
        if surfaceOffset > 0 {
            let oldOffset = surfaceOffset
            surfaceOffset = 0.0
            initialSurfaceOffset = 0.0
            diveLog("💧 CM submerged → auto-zero CANCELED: offset \(String(format: "%.2f", oldOffset))m → 0.00m (수중 시작 감지)")
        } else {
            diveLog("💧 CM submerged (offset already 0)")
        }
        // 수중에서는 calibration 진행 중단 (offset 변경 방지)
        isCalibrating = false
        isSubmergedConfirmed = true
    }

    /// 수면 복귀 감지 (CMWaterSubmersionManager .notSubmerged)
    /// 재calibration 활성화 — 다음 안정 구간에서 새 offset 학습
    /// v3.3: 중복 호출 방어 — 이미 수면 상태면 early-return
    /// v4.0 (Apr 27): CRITICAL FIX — CM이 수면 확정하면 offset 강제 리셋.
    ///                실제 해양 다이빙에서 2.4m stuck 버그 발생: 다이빙 중 offset drift로
    ///                수면 복귀 후에도 corrected=2.4m 표시. Phase 4의 freeze (>1.0m) 때문에
    ///                resume 조건 (<0.4m) 도달 못 함 → 무한 락. CM 하드웨어가 수면 확정한 시점에
    ///                강제로 baseline 재설정 (rawDepth 흡수) → corrected≈0m으로 복원.
    func handleSubmersionEnd() {
        if !isSubmergedConfirmed {
            diveLog("🌊 CM surfaced (duplicate) — already in surface state, ignoring")
            return
        }

        // CRITICAL: CM 하드웨어가 수면 확정 → offset 강제 동기화
        // previousRawDepth (가장 최근 raw 값)를 새 baseline으로 흡수.
        // 80/20 블렌딩으로 false-positive에 의한 급변 완충 (CM 신뢰도 높음).
        let oldOffset = surfaceOffset
        let oldCorrected = max(0.0, previousRawDepth - surfaceOffset)

        if previousRawDepth >= 0 && previousRawDepth <= config.autoZeroMaxOffset {
            // 80% 새 baseline + 20% 기존 = 빠른 복원, 약간의 안정성
            // v1.2 (2026-06 정밀): 상향(offset↑) 변화만 +0.5m로 캡. corrected = max(0, raw - offset)이라
            //   offset이 한 번에 크게 오르면(잔류 수중 raw 1~2m에서 CM이 notSubmerged 확정 시 ~1.6m)
            //   이후 재하강 초기 수심이 그만큼 얕게(under-report) 표시 → 비보수. 상향만 캡하고
            //   하향(stuck-high offset clear, 예: 2.4m→0.48m)은 자유롭게 둬 v4.0 강제 클리어 목적은 유지.
            //   결과 offset ≤ 기존 블렌드라 보고 수심은 항상 같거나 더 깊음(절대 얕지 않음).
            let blendedOffset = surfaceOffset * 0.2 + previousRawDepth * 0.8
            var candidate = min(blendedOffset, oldOffset + 0.5)
            // v1.1.7 (2026-09 감사): 이 경로는 auto-zero 계열에서 유일하게 isDiveMode 가드가 없었다.
            //   CM이 다이빙 중 notSubmerged를 오탐하면(0~10m 구간에서 가능 — 그 위는 maxOffset 가드가 막음)
            //   offset이 최대 +0.5m 올라 이후 수심이 그만큼 얕게 보고된다. 안전정지 밴드(3~6m) 판정과
            //   천장 위반 비교에 0.5m는 작지 않다.
            //   → 다이빙 중에는 '상향'만 차단한다. 하향(고착된 높은 offset 해제)은 v4.0의 본래 목적이므로
            //     그대로 허용해 2.4m 고착 버그의 수정은 유지된다.
            if isDiveMode && candidate > oldOffset {
                candidate = oldOffset
                diveLog("🌊 CM surfaced during dive → offset 상향 차단(유지 \(String(format: "%.3f", oldOffset))m)")
            }
            surfaceOffset = candidate
            initialSurfaceOffset = surfaceOffset
            diveLog("🌊 CM surfaced → offset RESET \(String(format: "%.3f", oldOffset))→\(String(format: "%.3f", surfaceOffset))m (target \(String(format: "%.3f", blendedOffset))m, +0.5m up-cap, cleared \(String(format: "%.2f", oldCorrected))m residue)")
        } else {
            diveLog("🌊 CM surfaced → offset reset SKIPPED (rawDepth \(previousRawDepth)m out of range)")
        }

        // 재calibration 활성화 (Surface Re-Zero 로직이 5초 후 미세 조정)
        isCalibrating = true
        surfaceReZeroSeconds = 0
        surfaceReZeroTriggered = false
        isSubmergedConfirmed = false
    }

    /// Surface auto-zero 보정 적용
    ///
    /// 동작 단계:
    /// 1. 최초 안정화 (3초): 센서 웜업 노이즈 무시, 안정화 완료 시 초기 오프셋 설정
    /// 2. 수면 보정 (EMA): 안정화 후 수면 상태에서 rawDepth를 EMA로 추적 → surfaceOffset 갱신
    /// 3. 다이빙 중 고정: 보정된 수심 > freezeDepth(1.0m) → 오프셋 고정
    /// 4. 수면 복귀 재보정: 보정된 수심 < resumeDepth(0.5m) → 재보정 시작
    private func applyAutoZeroCalibration(
        rawDepth: Double,
        stateDt: Double,
        isNewSensorSample: Bool
    ) -> Double {

        // 보간 타이머가 같은 rawDepth를 반복한 틱은 offset 학습·복구 상태를
        // 전진시키지 않는다. 표시 필터에는 현재 offset만 적용해 연속성을 유지한다.
        guard isNewSensorSample else {
            return max(0.0, rawDepth - surfaceOffset)
        }

        // Phase 1: 최초 안정화 대기(실제 샘플 간 경과시간 기준).
        // 기존 `30 samples @10Hz`의 의미를 3초로 보존하되, 최소 2개의 독립 샘플을 요구한다.
        // v1.1.7: 다이브 중 동결됐으면 offset을 새로 학습하지 않는다(설정된 0을 유지).
        //   안정화 판정 자체는 아래에서 실제 샘플로 계속 진행된다 — 두 사실을 분리한 이유다.
        if autoZeroFrozenForActiveDive && !isAutoZeroReady {
            // calibrationSamples/Elapsed는 호출부가 실제 샘플마다 이미 전진시킨다(중복 증가 금지).
            let stabilizationSeconds = Double(config.autoZeroStabilizationSamples) * 0.1
            if calibrationSamples >= 2 && calibrationElapsed >= stabilizationSeconds {
                isAutoZeroReady = true
                diveLog("✅ Auto-zero stabilized during active dive (offset kept at 0m)")
            }
            return max(0.0, rawDepth - surfaceOffset)
        }

        if !isAutoZeroReady {
            let stabilizationSeconds = Double(config.autoZeroStabilizationSamples) * 0.1
            if calibrationSamples < 2 || calibrationElapsed < stabilizationSeconds {
                // 안정화 전: 현재 rawDepth 기반 임시 보정 (갑자기 0 표시 방지)
                // surfaceOffset이 아직 0이므로 rawDepth 그대로 통과
                return max(0.0, rawDepth - surfaceOffset)
            }

            // 안정화 완료: 현재 rawDepth를 초기 오프셋으로 채택
            // v3.1: 안정화 시점에 이미 수중이면 오프셋을 0으로 설정
            // (앱이 수중에서 시작된 경우 실제 수심을 offset으로 흡수하는 것을 방지)
            // v3.2: 경계 포함 (<=) + 오프셋이 maxOffset 초과해도 maxOffset에 클램프하여 무조건 보정
            //       이전: rawDepth=3.5이고 maxOffset=3.5이면 `<` 비교 실패 → offset=0 유지 → 3.5m 거짓 표시
            //       수정: rawDepth 그대로 (maxOffset 이내) 또는 maxOffset(초과 시)로 offset 설정 → 0m 정상 표시
            isAutoZeroReady = true
            // v1.1.4 (2026-06 정밀): CM 하드웨어가 수중 확정(isSubmergedConfirmed)한 상태면 실제 수심을
            //   surface offset으로 흡수하지 않는다(offset=0 → 실제 수심 그대로 통과). v3.1의 '수중이면 offset 0'
            //   의도를 복원 — v3.2가 육상 maxOffset 클램프 버그를 고치며 수중 여부 무관 무조건 채택으로 바꾸어,
            //   수중 재부팅/수중 콜드런치 시 ~6m raw를 offset으로 채택→corrected≈0m→completeRecovery가
            //   '수면 재부팅' 오판→수중에서 다이브 조기종료(조직/디코 소실)하던 P1을 차단.
            //   비수중(육상 시작)에서는 기존 v3.2 클램프 채택 그대로 유지(0m 정상 표시).
            if isSubmergedConfirmed {
                surfaceOffset = 0.0
                initialSurfaceOffset = 0.0
                diveLog("🎯 Surface auto-zero: underwater-confirmed → offset = 0.000m (실제 수심 통과, raw \(String(format: "%.2f", rawDepth))m)")
            } else if rawDepth >= 0 {
                let adoptedOffset = min(rawDepth, config.autoZeroMaxOffset)
                surfaceOffset = adoptedOffset
                initialSurfaceOffset = adoptedOffset
                let clamped = rawDepth > config.autoZeroMaxOffset
                diveLog("🎯 Surface auto-zero: initial offset = \(String(format: "%.3f", surfaceOffset))m\(clamped ? " (clamped from \(String(format: "%.2f", rawDepth))m — possible underwater start)" : "")")
            }
        }

        // Phase 2: 수면 보정 (isCalibrating == true 일 때만 오프셋 갱신)
        //
        // v3.1 핵심 수정: 대기압 드리프트만 추적, 실제 수심 변화는 추적하지 않음
        //
        // 이전 문제: EMA가 rawDepth를 무조건 추적하여 수영장에서 천천히 하강 시
        //   offset이 rawDepth를 따라가서 correctedRaw가 항상 ~0 유지 → 수심 0 표시
        //
        // 수정: rawDepth가 현재 offset + driftGuardBand(0.5m) 이내일 때만 EMA 갱신
        //   대기압 드리프트: 최대 ~0.3m/분 (기상 급변) → 0.5m 밴드로 충분히 커버
        //   실제 하강: 0.5m 초과 시 즉시 calibration freeze → 수심 정상 표시
        if isCalibrating && !isDiveMode {
            let driftGuardBand: Double = 0.5  // 대기압 드리프트 허용 범위 (m)
            // v3.2: 초기 안정화 오프셋 기준으로 가드 (EMA 크리핑 방지)
            // surfaceOffset은 EMA로 천천히 변하므로, initialSurfaceOffset 기준으로 판단
            let referenceOffset = isAutoZeroReady ? initialSurfaceOffset : surfaceOffset
            let maxAcceptableRaw = referenceOffset + driftGuardBand

            if rawDepth >= 0 && rawDepth <= config.autoZeroMaxOffset && rawDepth <= maxAcceptableRaw {
                // 대기압 드리프트 범위 내 → 정상 EMA 갱신
                surfaceOffset = surfaceOffset * (1.0 - config.autoZeroEmaAlpha)
                              + rawDepth * config.autoZeroEmaAlpha
            } else if rawDepth > maxAcceptableRaw {
                // rawDepth가 offset + 0.5m 초과 → 실제 수중 진입, 즉시 calibration 중지
                isCalibrating = false
                surfaceReZeroSeconds = 0
                surfaceReZeroTriggered = false
                diveLog("🔒 Auto-zero FREEZE (drift guard): raw=\(String(format: "%.2f", rawDepth))m > offset+guard=\(String(format: "%.2f", maxAcceptableRaw))m, offset fixed=\(String(format: "%.3f", surfaceOffset))m")
            }
            // rawDepth < 0 또는 > maxOffset: 센서 이상 → EMA 갱신 거부
        }

        // 오프셋 안전 클램프: 음수 오프셋 방지 (센서 이상 또는 EMA 수렴 오류)
        surfaceOffset = max(0.0, surfaceOffset)

        // Phase 3: 보정된 수심 계산
        let correctedRaw = max(0.0, rawDepth - surfaceOffset)

        // Phase 4: 다이빙 진입/수면 복귀 판단 (보정된 수심 기준)
        // 히스테리시스 구간(resumeDepth~freezeDepth)에서 토글 방지
        if correctedRaw > config.autoZeroFreezeDepth && isCalibrating {
            // 다이빙 진입: 오프셋 고정 (수중에서 오프셋 변경 방지)
            isCalibrating = false
            surfaceReZeroSeconds = 0
            surfaceReZeroTriggered = false
            stuckShallowSeconds = 0
            diveLog("🔒 Auto-zero FREEZE (depth threshold): corrected=\(String(format: "%.2f", correctedRaw))m > \(String(format: "%.1f", config.autoZeroFreezeDepth))m, offset=\(String(format: "%.3f", surfaceOffset))m")
        } else if correctedRaw < config.autoZeroResumeDepth * 0.8 && !isCalibrating && !isDiveMode {
            // 수면 복귀: 재보정 시작 — resumeDepth의 80%로 히스테리시스 강화
            // 경계값(0.5m) 근처에서 노이즈로 인한 토글 방지
            isCalibrating = true
            stuckShallowSeconds = 0
            diveLog("🔓 Auto-zero RESUME: corrected=\(String(format: "%.2f", correctedRaw))m < \(String(format: "%.2f", config.autoZeroResumeDepth * 0.8))m")
        }

        // Phase 4b (v4.0): STUCK-SHALLOW 자동 복구 — CM 이벤트 누락 백업 안전망
        // freeze 상태에서 (얕은 수심 & 속도≈0)이 prolonged → CM이 못 잡았거나 HK-only 모드.
        // 강제로 isCalibrating=true 전환 → Phase 2 EMA가 새 baseline 학습 → 잔여 offset 제거.
        // v4.0.8 (audit fix Se2): 60s → 30s. multi-level 다이빙에서 surface interval 짧아도
        //   stuck offset이 빨리 회복되도록 단축. 정상 다이빙 중 false-trigger는 nearZeroVelocity
        //   조건으로 보호됨 (다이빙 중 |v|<0.05 30초 sustain은 거의 불가).
        let stuckShallowThresholdSeconds = 30.0  // 30s
        if !isDiveMode && !isCalibrating
            && correctedRaw > config.autoZeroResumeDepth * 0.8 && correctedRaw < 3.0 {
            // v1.1.2 (2026-06 audit): kalman.velocity는 어디서도 대입되지 않아 항상 0.0 → 가드가 무력
            //   (nearZeroVelocity 항상 true)이라 정상 다이빙 중에도 stuck-shallow 강제 RESUME가 오발될 수 있었음.
            //   실제 계산되는 depthRate(이동창 m/s)로 교체 — 위 주석의 의도(다이빙 중 |v|<0.05 보호)를 복원.
            let nearZeroVelocity = abs(depthRate) < 0.05
            if nearZeroVelocity {
                stuckShallowSeconds += stateDt
                if stuckShallowSeconds >= stuckShallowThresholdSeconds {
                    isCalibrating = true
                    stuckShallowSeconds = 0
                    diveLog("🚨 STUCK-SHALLOW recovery: corrected=\(String(format: "%.2f", correctedRaw))m, |v|<0.05 for 30s → force RESUME (CM 이벤트 누락 보정)")
                }
            } else {
                stuckShallowSeconds = 0
            }
        } else {
            stuckShallowSeconds = 0
        }

        // Phase 5: Surface Re-Zero — 수면 유지 5초 시 기준압 강제 리셋
        // depth drift 로 인한 수면에서 0.5~1m 잔여 문제 해결
        if !isDiveMode && correctedRaw < config.surfaceReZeroDepth {
            surfaceReZeroSeconds += stateDt
            if surfaceReZeroSeconds >= config.surfaceReZeroHoldSeconds && !surfaceReZeroTriggered {
                // 5초 이상 수면 유지 → 기준압 리셋
                surfaceReZeroTriggered = true
                // 현재 rawDepth를 새 기준점으로 채택
                // v3.2: `<` → `<=` 경계 포함
                if rawDepth >= 0 && rawDepth <= config.autoZeroMaxOffset {
                    let oldOffset = surfaceOffset
                    surfaceOffset = surfaceOffset * 0.5 + rawDepth * 0.5  // 급변 방지 블렌딩
                    initialSurfaceOffset = surfaceOffset
                    diveLog("🔄 Surface re-zero: offset \(String(format: "%.3f", oldOffset)) → \(String(format: "%.3f", surfaceOffset))m")
                }
            }
        } else {
            surfaceReZeroSeconds = 0
            surfaceReZeroTriggered = false
        }

        return correctedRaw
    }
}
