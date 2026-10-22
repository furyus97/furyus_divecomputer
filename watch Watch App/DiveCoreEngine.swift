//
//  DiveCoreEngine.swift
//  DiveComputer
//
//  다이빙 코어 엔진 — UI 독립적 감압/안전 계산 조율자
//  Sensor → DiveCoreEngine → Safety Layer (AlarmEngine) → UI
//
//  v2.0: DiveStateMachine 제거 → DiveStateEngine으로 이관
//  DiveCoordinator.tick()에서 호출
//  - 상승속도 EMA
//  - PPO2 계산
//  - AlarmEngine tick
//  - DecoEngine 비동기 호출
//  - NDLStabilizer 안정화
//

import Foundation

#if os(watchOS)

/// 코어 엔진 입력 — DiveCoordinator에서 매 tick마다 구성
struct CoreEngineInput {
    let depth: Double           // 표시 수심 (m, hysteresis+snap 적용 — UI/PPO2/안전정지 영역)
    let calcDepth: Double       // 계산용 수심 (m, Kalman+EMA, 다이빙 중 5초 hold 후 surface snap)
    let elapsedSeconds: Double  // 직전 tick과의 실제 경과(초) — 상승속도 정규화용(AOD/백그라운드 코얼레싱 시 false CRITICAL 방지, MED)
    /// v4.0.8 (audit fix S1): ceiling 위반 알람 전용 — surface snap 비적용 Kalman 출력.
    /// calcDepth는 다이빙 중에도 5초 stuck 후 0으로 snap 가능 → ceiling 알람 무력화 위험.
    let bypassSnapDepth: Double
    let isDiving: Bool
    let maxDepth: Double
    let diveSeconds: Int
    let tissuesPN2: [Double]
    let gfLow: Double
    let gfHigh: Double
    let tankO2Percent: Int      // 탱크 산소 비율 (21 = 공기)
    let ppO2DiveLimit: Double   // PPO2 working 한계 (bar, 예: 1.40)
    /// v4.0.8 (audit fix A3): PPO2 deco contingency 한계 (bar, 예: 1.60).
    /// `decoRequired` 시 working 대신 이 값으로 warning.
    let ppO2DecoLimit: Double
    let sensorStatus: SensorStatus
    let predictedNDL3min: Int   // 이전 tick의 예측 NDL
    let displayedNDL: Int       // 이전 tick의 안정화된 NDL
    let decoRequired: Bool      // 이전 tick의 감압 필요 여부
    let ceiling: Double         // 이전 tick의 감압 천장
    let phase: DivePhaseV2      // v2.3: 현재 상태 엔진 phase (AlarmEngine 전달용)
    /// v1.1.4 (2026-07): 사용자 NDL 조기 경고 임계(분, settings.decoTimeRemaining) — AlarmEngine CAUTION
    /// NDL 룰의 상한(max(5,·))으로 전달. var+기본값이라 기존 생성부 호환.
    var ndlEarlyWarningMinutes: Int = 10
    /// v2.2 (lane B): 산소 노출(CNS%·OTU) — 호출부(vm.oxygenExposure)가 소유하고 매 틱 되돌려받는다(GF 앵커와 같은 왕복).
    ///   nil = 이 다이브의 산소 노출을 추적하지 않는다(값을 모른다) → 적산도 CNS 알람도 없다.
    var oxygenExposure: OxygenExposureState? = nil
    /// 이번 틱에 적산할 초 — OxygenExposureTick.seconds(가스 적분과 같은 diveSeconds 델타). 다이브 밖이면 0.
    var oxygenExposureSeconds: Double = 0
    /// 갭 보정 틱의 ppO₂ 하한 수심(m) — OxygenExposureTick.floorDepth. 정상 틱은 0.
    var oxygenExposureFloorDepth: Double = 0
    /// v2.2 (cns 레인): CNS 80 % 주의 햅틱 사용자 설정(AlarmInput.cnsCautionAlertEnabled로 그대로 간다). 기본 켬.
    var cnsCautionAlertEnabled: Bool = true
    // 측정 속도(m/s, 양수 = 하강) — SparseAscentRate. HealthKit이 수심이면 HK 측정끼리 9 s 기준 간격으로 잰 값, HK → CM 전환 3 s 동안도 그 값이다.
    // 있으면 1 Hz 틱 차분 대신 이 값이 상승속도다(경보·ASC RATE·기록 최대). nil이면 틱 차분(CoreMotion이 수심 — 종전 경로).
    var sparseDepthRateMps: Double? = nil
    // 속도를 모른다 — 새 측정이 한동안 도착하지 않았거나 아직 쌍이 없다. 표시는 0이 아니라 '--'다(CoreEngineOutput.ascentRateUnknown).
    // 측정 속도가 있으면 그 값은 0이고, 없으면(틱 차분) 엔진은 정지한 수심의 차분을 읽는다 — 어느 쪽이든 표시만 '--'로 바꾼다.
    var ascentRateUnknown: Bool = false
    // 마지막으로 잰 속도(m/s, 양수 = 하강) — 켜진 상승 경고·치명을 다음 측정이 반증할 때까지 유지하는 데만 쓴다(AscentAlarmHold).
    var sparsePairRateMps: Double? = nil
    // 마지막 수락 수심이 도착한 뒤의 시간(초) — AlarmInput.depthDeliveryAge로 그대로 간다(SENSOR DELAY의 에피소드 판정).
    var depthDeliveryAge: TimeInterval = 0
}

/// 코어 엔진 출력
struct CoreEngineOutput {
    // 상승속도
    let ascentRate: Double      // EMA 스무딩된 상승속도 (m/s)
    let ascentRateRaw: Double   // 원시 1초 변화량 (m/s)
    /// 속도를 모른다 — 물속(> 재하강 문턱)에서 새 측정이 한동안 도착하지 않았다(CoreMotion이든 HealthKit이든). ASC RATE는 0이 아니라 '--'다.
    ///   수면 근처에서는 종전대로 읽는다(출수 직후 수심 없는 보고만 오는 것은 정상이다).
    let ascentRateUnknown: Bool
    /// 상승속도가 측정 쌍의 속도다(1 Hz 틱 차분이 아니다) — 이미 측정 간격에 걸친 평균이라 표시에 EMA를 더하지 않는다.
    let ascentRateIsMeasuredPair: Bool

    // 알람 & 안전정지
    let alarmBanner: AlarmBannerState
    let activeAlarms: [ActiveAlarm]
    let hapticEvents: [HapticEvent]
    let safetyStopRequired: Bool
    let safetyStopCompleted: Bool
    let safetyStopSeconds: Int
    let showSafetyStopOverlay: Bool
    let showSafetyStopCompleteBanner: Bool

    // PPO2
    let ppo2: Double

    /// v2.2 (lane B): 이번 틱까지 적산한 산소 노출(입력이 nil이면 nil).
    let oxygenExposure: OxygenExposureState?
}

/// 다이빙 코어 엔진 — UI 독립적 감압/안전 계산 코디네이터
/// v2.0: DiveStateMachine 제거, 상태 전이는 DiveStateEngine이 담당
@MainActor
final class DiveCoreEngine {

    // MARK: - Sub-engines
    let decoEngine = DecoEngine()
    let alarmEngine = AlarmEngine()
    let ndlStabilizer = NDLStabilizer()

    /// 알람 ppO₂가 쓰는 fO₂ — 탱크 O₂ %를 21~40으로 클램프.
    /// v2.2 (lane B): 종전 private `clampedDiveO2Percent`(같은 클램프)를 static으로 올렸다 — 센서 상실 hold의 CNS 보상
    ///   (DiveMainView.finalizeSensorLostHold)이 ppO₂를 따로 짓지 않고 tick()과 같은 fO₂를 쓰게 한다.
    nonisolated static func alarmFO2(tankO2Percent: Int) -> Double {
        Double(min(max(tankO2Percent, 21), 40)) / 100.0
    }

    // MARK: - Internal State (상승속도 EMA)
    private(set) var lastDepth: Double = 0.0
    private(set) var ascentRate: Double = 0.0
    private(set) var ascentRateRaw: Double = 0.0
    // 지난 틱의 상승속도가 측정 쌍의 속도였는가 — 틱 차분으로 돌아오는 첫 틱을 알아본다.
    private var previousTickUsedMeasuredPair = false
    // 지난 틱이 속도를 몰랐는가(측정 쌍의 '모름') — 돌아오는 첫 틱도 읽은 속도가 없다.
    private var previousTickRateUnknown = false

    // MARK: - Public API

    /// 메인 1Hz 엔진 tick
    /// 상승속도, PPO2, AlarmEngine을 처리
    /// DiveStateMachine은 더 이상 호출하지 않음 → DiveStateEngine이 별도 처리
    func tick(input: CoreEngineInput) -> CoreEngineOutput {

        // ── 1. 상승속도 EMA ──
        // MED: 실제 경과(초)로 정규화 — 틱당 1초 가정 시 AOD/백그라운드 코얼레싱으로 여러 초 분의 수심차가
        //   1초 변화로 부풀어 false CRITICAL 상승알람을 유발했음. delta/elapsed → 진짜 m/s.
        let tickRate = (input.calcDepth - lastDepth) / max(0.5, input.elapsedSeconds)  // 양수 = 하강, 음수 = 상승
        lastDepth = input.calcDepth
        let rawRate: Double
        var heldAlarmRateMps: Double? = nil
        // 이 틱의 표시·기록 속도는 읽은 값이 없다 — 모른 틱과, 모른 틱 바로 다음의 틱 차분으로 돌아오는 첫 틱(차분을 읽지 않는다).
        var publishesNoRate = false
        var rateUnknown = input.ascentRateUnknown
        if let measuredRate = input.sparseDepthRateMps {
            // 계단 수심: 틱 차분은 배달 순간의 계단 하나를 1초 속도로 읽는다. 두 측정 사이의 평균 속도를 그대로 쓴다 —
            // 이미 측정 간격에 걸친 평균이라 EMA를 더하면 늦어지기만 한다.
            rawRate = measuredRate
            if input.ascentRateUnknown {
                // 새 측정이 한동안 오지 않아 속도를 모를 때(표시 '--'), 이미 선 상승 경고·치명은 다음 측정이 반증할 때까지 유지한다.
                let ascentActive = alarmEngine.activeAlarms.contains { $0.type == .ascentRate && $0.level >= .warning }
                heldAlarmRateMps = AscentAlarmHold.keptRateMps(pairRateMps: input.sparsePairRateMps, held: true,
                                                               deliveryAge: input.depthDeliveryAge,
                                                               ascentWarningOrCriticalActive: ascentActive)
                // 속도 EMA는 유지한 경보의 속도에서 이어 간다(경보가 없으면 0) — 모른 틱의 0에서 다시 시작하면 틱 차분이 돌아온 뒤
                // 서 있던 경보가 CM이 수심을 계속 줄 때의 따뜻한 EMA보다 먼저 내려간다. 내보내는 속도는 0이다(아래).
                ascentRate = heldAlarmRateMps ?? 0.0
                ascentRateRaw = 0.0
                publishesNoRate = true
            } else {
                ascentRateRaw = rawRate
                ascentRate = abs(rawRate) < 0.03 ? 0.0 : rawRate
            }
            previousTickUsedMeasuredPair = true
            previousTickRateUnknown = input.ascentRateUnknown
        } else {
            // 측정 쌍에서 틱 차분으로 돌아오는 첫 틱은 차분을 읽지 않는다 — 필터가 마지막 계단을 따라가는 중일 수 있다.
            //   속도 EMA는 마지막 측정 쌍의 값(모른 틱이었다면 유지한 경보의 속도)에서 이어 간다. 모른 틱 바로 다음이면 이 틱도 속도를 모른다 —
            //   읽은 속도가 없는데 0을 내보내면 화면이 그린 수심의 변화로 자기 속도를 만든다. 다음 틱부터는 틱 차분이 판정한다.
            let continuing = previousTickUsedMeasuredPair
            if continuing && previousTickRateUnknown { publishesNoRate = true; rateUnknown = true }
            rawRate = continuing ? ascentRate : tickRate
            ascentRateRaw = rawRate
            let alpha = 0.3
            ascentRate = ascentRate * (1.0 - alpha) + rawRate * alpha
            if abs(ascentRate) < 0.03 { ascentRate = 0.0 }
            previousTickUsedMeasuredPair = false
            previousTickRateUnknown = false
        }

        // v5 r (2026-05-29): 알람 판정 전용 상승속도 — 급상승 초반 latency 감소.
        //   상승 방향(음수)에서 raw(1초 차분, 계단 수심이면 측정 속도)가 EMA보다 빠른 상승을 보이면 raw 사용.
        //   AlarmEngine의 sustainSeconds=1s가 단발 센서 스파이크를 걸러주므로 안전.
        //   표시값(self.ascentRate, EMA)은 그대로 — UI 부드러움 유지.
        let alarmRateMps: Double = heldAlarmRateMps ?? ((rawRate < 0 && rawRate < ascentRate) ? rawRate : ascentRate)

        // ── 2. PPO2 계산 ──
        let currentFO2 = Self.alarmFO2(tankO2Percent: input.tankO2Percent)
        // v1.1.2 (2026-06 audit ALARM-001): PPO2(산소중독)도 ceiling 알람과 동일하게 bypassSnapDepth 사용.
        //   input.depth(표시/hysteresis)는 센서 stuck/surface-snap 시 얕게 고정될 수 있어, 그대로 쓰면
        //   실제 깊은데 PPO2가 과소계산되어 가장 급성인 산소중독 경보가 일시 무력화됨. 더 깊은 값 채택(보수적).
        let livePPO2 = DecoEngine.computePPO2(depth: max(input.depth, input.bypassSnapDepth), fO2: currentFO2)

        // ── 2b. 산소 노출(CNS%·OTU) — v2.2 (lane B) ──
        //   ppO₂ 알람과 **같은 ppO₂**(livePPO2 — 같은 함수·같은 fO₂·스냅 면역 수심)로 적산한다. 두 번째 ppO₂ 산식은 없다.
        //   갭 보정 틱만 조직·가스와 같은 보수 수심(floor)을 같은 함수에 넣어 하한으로 쓴다 — 갭 동안 더 깊었을 수 있는
        //   구간을 재개 수심의 ppO₂로 과소 적산하지 않게. 알람 판정 입력은 이번 틱까지 적산한 값이다.
        let exposurePPO2 = input.oxygenExposureFloorDepth > 0
            ? max(livePPO2, DecoEngine.computePPO2(depth: input.oxygenExposureFloorDepth, fO2: currentFO2))
            : livePPO2
        let oxygenExposure = input.oxygenExposure?.advanced(ppO2: exposurePPO2, seconds: input.oxygenExposureSeconds)

        // ── 3. AlarmEngine tick ──
        // v4.0.8: ceiling 위반 알람은 bypassSnapDepth 사용 — surface snap 비적용으로
        //   센서가 일시 stuck되어도 알람이 무력화되지 않음.
        let alarmInput = AlarmInput(
            depth: input.depth,
            calcDepth: input.calcDepth,
            bypassSnapDepth: input.bypassSnapDepth,
            ascentRate: alarmRateMps * 60.0,  // m/s → m/min (알람용 빠른 신호)
            ndl: input.displayedNDL,
            ceiling: input.ceiling,
            decoRequired: input.decoRequired,
            currentPPO2: livePPO2,
            ppO2Limit: input.ppO2DiveLimit,
            ppO2DecoLimit: input.ppO2DecoLimit,  // v4.0.8 (A3)
            sensorStatus: input.sensorStatus,
            isDiving: input.isDiving,
            maxDepthReached: input.maxDepth,
            diveSeconds: input.diveSeconds,
            predictedNDL3min: input.predictedNDL3min,
            phase: input.phase,
            ndlEarlyWarningMinutes: input.ndlEarlyWarningMinutes,  // v1.1.4: 사용자 NDL 조기 경고 임계
            cnsPercent: oxygenExposure?.cnsPercent ?? 0,           // v2.2 (lane B): 추적하지 않으면 0 = 알람 없음
            cnsCautionAlertEnabled: input.cnsCautionAlertEnabled,  // v2.2 (cns 레인): 80 % 햅틱만 끌 수 있다
            depthDeliveryAge: input.depthDeliveryAge
        )
        alarmEngine.tick(alarmInput)

        // ── 출력 조립 (DiveStateMachine 전이 제거) ──
        return CoreEngineOutput(
            ascentRate: publishesNoRate ? 0.0 : ascentRate,
            ascentRateRaw: publishesNoRate ? 0.0 : ascentRateRaw,
            ascentRateUnknown: input.isDiving && rateUnknown && !(input.calcDepth <= DiveThresholds.reDescentDepth),
            ascentRateIsMeasuredPair: input.sparseDepthRateMps != nil,
            alarmBanner: alarmEngine.bannerState,
            activeAlarms: alarmEngine.activeAlarms,
            hapticEvents: alarmEngine.hapticQueue,
            safetyStopRequired: alarmEngine.safetyStop.isRequired,
            safetyStopCompleted: alarmEngine.safetyStop.isCompleted,
            safetyStopSeconds: alarmEngine.safetyStop.remainingSeconds,
            showSafetyStopOverlay: alarmEngine.safetyStop.showOverlay,
            showSafetyStopCompleteBanner: alarmEngine.safetyStop.showCompleteBanner,
            ppo2: livePPO2,
            oxygenExposure: oxygenExposure
        )
    }

    /// 감압 결과 적용 — NDL 안정화 포함
    func applyDecoResult(_ result: DecoResult, isDiving: Bool, depth: Double) -> Int {
        ndlStabilizer.update(rawNDL: result.ndlMinutes, isDiving: isDiving, depth: depth)
        return ndlStabilizer.displayedNDL
    }

    /// 다이빙 시작 시 리셋
    func reset() {
        alarmEngine.reset()
        ndlStabilizer.reset()
        lastDepth = 0.0
        ascentRate = 0.0
        ascentRateRaw = 0.0
        previousTickUsedMeasuredPair = false
        previousTickRateUnknown = false
    }

    /// 상승속도 초기화 (다이빙 시작 시 이전 잔여값 제거)
    func resetAscentRate(initialDepth: Double) {
        lastDepth = initialDepth
        ascentRate = 0.0
        ascentRateRaw = 0.0
        previousTickUsedMeasuredPair = false
        previousTickRateUnknown = false
    }

    /// Gap 보상용 — 놓친 시간 동안의 조직 로딩
    func compensateGap(
        depthMeters: Double,
        missedSeconds: Int,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double = 0.79
    ) async -> DecoResult {
        return await decoEngine.compensateGap(
            depthMeters: depthMeters,
            missedSeconds: missedSeconds,
            tissuesPN2: tissuesPN2,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2
        )
    }

    /// 표면 평형 조직 생성
    func surfaceEquilibriumTissues(fN2: Double = 0.79) async -> [Double] {
        return await decoEngine.surfaceEquilibriumTissues(fN2: fN2)
    }
}

#endif
