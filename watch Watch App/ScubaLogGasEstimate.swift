//
//  ScubaLogGasEstimate.swift
//  watch Watch App
//
//  v2.0.1 (감사 3라운드 F056·F057·F079): 스쿠버 로그의 endBar·avgSAC 산식과, 복구 finalize가 쓸
//  누적값 스냅샷의 **순수** 정의. DiveMainView의 calculateAverageSAC / estimateEndPressure는 여기로 위임한다.
//
//  왜 따로 뺐는가 — 세 결함이 모두 '뷰 안의 산식이 라이브 계기와 다른 규칙을 썼다'는 같은 부류였다.
//
//  F056  로그 endBar는 `max(30.0, start − used/vol)`, 라이브 EST(GasEstimator.estimate)는 하한 0이었다.
//        같은 다이브를 수중에서는 '~0 bar'로, 로그에서는 30 bar로 말했다. 더 나쁘게, avgSAC은 그
//        **클램프된** endBar에서 소비량을 역산했다: 12 L/200 bar·25 m·40분(모델 소비 2926 L)에서
//        로그 SAC = 12×(200−30)/(3.5×40) = 14.57 L/min — 모델 자신의 가정(19×1.1 = 20.9)보다 낮다.
//        가스를 가장 많이 쓴 다이브가 가장 좋은 공기 소모로 남았다.
//        → endBar는 GasEstimator.estimate().remainingBar 그 자체(항등식 보장), SAC는 원시 누적 리터에서.
//
//  F057/F079  수중 재부팅·센서 상실 hold 뒤 finalize는 vm이 새로 만들어져 누적값이 전부 0이었다.
//        그래서 avgSAC = 0.0, endBar는 폴백 `18 L/min × 분 × (0/10 + 1)` = **수면 압력** 소비로 계산됐다
//        (12 L·40분 → 140 bar; 같은 모델로 평균 15 m였다면 ≈ 53 bar). 측정도, 라이브 추정도 아닌 세 번째 상수다.
//        → 폴백을 없앤다. 누적값이 없으면 '미기록'(0 — 아이폰 병합 `endBar > 1`·`avgSAC > 0`과 공유 카드가
//          이미 쓰는 표현)을 저장하고, 있으면 다이브 중 10 s 주기로 영속한 스냅샷(ScubaLogAccumulators)을
//          복구 finalize가 되살려 **라이브 화면이 마지막으로 보여준 것과 같은 추정**을 로그에 싣는다.
//
//  ⚠️ 이것은 여전히 추정이다(트랜스미터 없음). avgSAC이 모델 SAC을 되읽는 폐루프(F055)는 여기서 바꾸지 않는다 —
//     트랜스미터 없는 워치가 avgSAC을 기록해야 하는지는 오너 결정 사항이다.
//

import Foundation

enum ScubaLogGasEstimate {

    /// '미기록' 표현. 워치→아이폰 DiveLog는 비옵셔널 Double이라 0이 미기록이다
    /// (DiveLogStore.makeDiveLog의 `?? 0`, iPhone summary 스텁의 0, 병합 게이트 `> 0` / `> 1`).
    static let unknown: Double = 0

    /// 로그 종료압(bar).
    /// - 누적 소비가 없으면(복구 finalize에서 스냅샷도 없을 때) `unknown` — 시작압을 그대로 돌려주면
    ///   '가스를 한 모금도 안 썼다'는 거짓 만탱크가 되고, 상수로 채우면 F079가 된다.
    /// - 있으면 라이브 EST와 **같은 함수**의 remainingBar(하한 0). 로그와 라이브가 다른 하한을 갖는 일이
    ///   구조적으로 불가능하게 한다.
    static func endBar(tank: TankConfig, integratedGasUsedLiters: Double) -> Double {
        guard integratedGasUsedLiters > 0 else { return unknown }
        return GasEstimator.estimate(tank: tank,
                                     usedLiters: integratedGasUsedLiters,
                                     currentDepth: 0,
                                     heartRate: 0,
                                     baseline: PersonalBaseline()).remainingBar   // remainingBar는 baseline과 무관
    }

    /// 로그 평균 SAC(L/min, 수면 환산).
    /// - 분자는 **원시** 누적 리터 — 탱크 용량 클램프를 거친 endBar에서 역산하지 않는다(F056).
    /// - 분모의 시간은 그 리터가 적분된 구간(`integratedSeconds` = vm.lastGasDiveSeconds)이다. 정상 다이브에서는
    ///   diveSeconds와 같고(갭 보정도 같은 틱에서 두 값을 함께 전진), 복구 finalize에서는 앱이 죽어 있던 구간을
    ///   분모에 넣어 SAC을 깎지 않는다.
    /// - 누적 소비·평균 수심·시간 중 하나라도 없으면 `unknown`.
    static func averageSAC(integratedGasUsedLiters: Double, avgDepth: Double, integratedSeconds: Int) -> Double {
        guard integratedGasUsedLiters > 0, avgDepth > 0, integratedSeconds > 0 else { return unknown }
        let avgPressureATA = (avgDepth / 10.0) + 1.0
        let minutes = Double(integratedSeconds) / 60.0
        return integratedGasUsedLiters / (avgPressureATA * minutes)
    }
}

/// v2.0.1 (감사 3라운드 F057/F079): 스쿠버 로그 누적값의 영속 스냅샷.
///
/// 평균 수심(depthSampleSum/Count)과 추정 가스(estimatedGasUsedLiters/lastGasDiveSeconds)는 다이브 중
/// 메모리에만 있었다. 앱이 수중에서 죽으면 재실행한 vm은 0에서 시작하고, 복구 finalize는 그 0을 로그에 썼다.
/// 조직(tissuesPN2JSON)과 같은 10 s 주기로 DiveSessionStore에 남겨 두고, 복구 finalize 시드 블록이 되살린다.
///
/// `diveStartEpoch`는 이 스냅샷이 **어느 다이브의 것인지**다(`diveSession.startTime`과 같은 값).
/// 다른 다이브의 누적값을 채택하면 그것이 곧 새로 지어낸 값이므로, 일치하지 않으면 버린다.
struct ScubaLogAccumulators: Codable, Equatable {
    var diveStartEpoch: Double
    var gasUsedLiters: Double
    var gasIntegratedSeconds: Int
    var depthSampleSum: Double
    var depthSampleCount: Int
    /// v2.2 (lane B): 산소 노출 스냅샷 — 복구 finalize·수중 재개가 CNS/OTU를 지어내지 않고 잇게 한다.
    ///   2.1.x가 쓴 스냅샷에는 이 키들이 없다 → 아래 decodeIfPresent가 nil로 읽고, 그때 로그는 '미기록'이다.
    ///   nil = 이 다이브의 산소 노출을 추적하지 않았다(값을 모른다). OxygenExposureTrackingTests가 구 JSON을 고정한다.
    var o2StartCNSPercent: Double? = nil
    var o2CNSPercent: Double? = nil
    var o2OTU: Double? = nil
    /// 위 CNS/OTU가 적산된 diveSeconds(vm.lastO2ExposureDiveSeconds). 수중 재개는 여기부터의 델타를 보수 수심으로 적산한다.
    var o2IntegratedSeconds: Int? = nil
    /// v2.2 (cns 레인): 이어받은 잔류를 알았는가(OxygenExposureState.residualKnown). 2.2(154) 스냅샷에는 없다 → 앎.
    var o2ResidualKnown: Bool? = nil
    /// v2.2 (cns 레인): 이번 다이브에 ppO₂가 CNS 모델 범위(1.6 bar)를 넘은 적이 있는가. 없으면 거짓.
    var o2ModelRangeExceeded: Bool? = nil

    /// 스냅샷의 산소 값으로 만든 상태 — 수중 재개·복구 finalize·프리다이브 진입 finalize가 **같은** 규칙으로 읽는다.
    func oxygenExposureState(cns: Double, otu: Double) -> OxygenExposureState {
        OxygenExposureState(startCNSPercent: o2StartCNSPercent ?? 0, cnsPercent: cns, otu: otu,
                            residualKnown: o2ResidualKnown ?? true,
                            exceededModelRange: o2ModelRangeExceeded ?? false)
    }

    /// tick1s의 누적식과 같은 평균(샘플이 없으면 0).
    var avgDepth: Double {
        depthSampleCount > 0 ? depthSampleSum / Double(depthSampleCount) : 0
    }

    /// 같은 다이브로 볼 시작 시각 허용 오차(초). 저장·복원 모두 같은 UserDefaults Double이라 사실상 0이지만,
    /// 부동소수 표기 왕복에 기대지 않는다. 서로 다른 다이브가 0.5 s 안에 시작할 수는 없다.
    static let diveStartMatchTolerance: TimeInterval = 0.5

    /// 복구 finalize가 이 스냅샷을 채택해도 되는가.
    /// - 스냅샷이 있고, 복구 대상 다이브의 시작 시각이 알려져 있고(> 0), 두 시각이 일치할 때만.
    /// - 메모리에 이미 이 다이브의 누적값이 있으면(수중 재개 뒤 계속 적분된 경우) 그쪽이 더 최신이므로 채택하지 않는다.
    static func recoverable(_ snapshot: ScubaLogAccumulators?,
                            recoveredDiveStartEpoch: Double?,
                            inMemoryGasUsedLiters: Double,
                            inMemoryDepthSampleCount: Int) -> ScubaLogAccumulators? {
        guard let snapshot,
              let start = recoveredDiveStartEpoch, start > 0,
              snapshot.diveStartEpoch > 0,
              abs(snapshot.diveStartEpoch - start) <= diveStartMatchTolerance else { return nil }
        guard inMemoryGasUsedLiters <= 0, inMemoryDepthSampleCount == 0 else { return nil }
        return snapshot
    }
}

/// v2.2 (lane B): 첫 새 필드(산소 노출)와 함께 디코더를 명시한다 — CLAUDE.md가 예고한 대로다.
///   기존 다섯 키는 종전과 같이 **필수**다(손상된 스냅샷은 nil → 복구 finalize가 값을 지어내지 않는다).
///   새 키는 decodeIfPresent — 2.1.x가 다이브 중 남긴 스냅샷도 그대로 읽힌다(memberwise init은 extension이라 유지된다).
extension ScubaLogAccumulators {
    private enum CodingKeys: String, CodingKey {
        case diveStartEpoch, gasUsedLiters, gasIntegratedSeconds, depthSampleSum, depthSampleCount
        case o2StartCNSPercent, o2CNSPercent, o2OTU, o2IntegratedSeconds
        case o2ResidualKnown, o2ModelRangeExceeded   // v2.2 (cns 레인)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diveStartEpoch = try c.decode(Double.self, forKey: .diveStartEpoch)
        gasUsedLiters = try c.decode(Double.self, forKey: .gasUsedLiters)
        gasIntegratedSeconds = try c.decode(Int.self, forKey: .gasIntegratedSeconds)
        depthSampleSum = try c.decode(Double.self, forKey: .depthSampleSum)
        depthSampleCount = try c.decode(Int.self, forKey: .depthSampleCount)
        o2StartCNSPercent = try c.decodeIfPresent(Double.self, forKey: .o2StartCNSPercent)
        o2CNSPercent = try c.decodeIfPresent(Double.self, forKey: .o2CNSPercent)
        o2OTU = try c.decodeIfPresent(Double.self, forKey: .o2OTU)
        o2IntegratedSeconds = try c.decodeIfPresent(Int.self, forKey: .o2IntegratedSeconds)
        o2ResidualKnown = try c.decodeIfPresent(Bool.self, forKey: .o2ResidualKnown)
        o2ModelRangeExceeded = try c.decodeIfPresent(Bool.self, forKey: .o2ModelRangeExceeded)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(diveStartEpoch, forKey: .diveStartEpoch)
        try c.encode(gasUsedLiters, forKey: .gasUsedLiters)
        try c.encode(gasIntegratedSeconds, forKey: .gasIntegratedSeconds)
        try c.encode(depthSampleSum, forKey: .depthSampleSum)
        try c.encode(depthSampleCount, forKey: .depthSampleCount)
        try c.encodeIfPresent(o2StartCNSPercent, forKey: .o2StartCNSPercent)
        try c.encodeIfPresent(o2CNSPercent, forKey: .o2CNSPercent)
        try c.encodeIfPresent(o2OTU, forKey: .o2OTU)
        try c.encodeIfPresent(o2IntegratedSeconds, forKey: .o2IntegratedSeconds)
        try c.encodeIfPresent(o2ResidualKnown, forKey: .o2ResidualKnown)
        try c.encodeIfPresent(o2ModelRangeExceeded, forKey: .o2ModelRangeExceeded)
    }
}

/// v2.0.1 (감사 3라운드 F057/F079): persistDiveState가 스냅샷을 쓸지·둘지·지울지.
///
/// persistDiveState는 다이브 중 10 s 주기 외에도 백그라운드 전환·프리다이브 서브잠수·finalize에서 불린다.
/// - 복구 대기·센서 상실 hold: 재실행한 vm의 누적값은 0이다. 이때 쓰면 크래시 직전 스냅샷을 0으로 덮어
///   복구 finalize가 되살릴 것이 사라진다 → 그대로 둔다(조직 JSON의 같은 게이트와 같은 이유).
/// - 다이브 중: 쓴다. 단 시작 시각을 모르면 나중에 어느 다이브의 것인지 판정할 수 없으므로 쓰지 않는다.
/// - 다이브 밖: 세션이 idle로 마감됐을 때만 지운다. endDive → finalize 사이(state가 아직 diving)에
///   지우면, 로그 저장 전에 크래시했을 때 복구가 쓸 값이 없어진다.
enum ScubaLogAccumulatorsPersistence {
    enum Action: Equatable { case write, keep, clear }

    static func decide(isDiving: Bool,
                       pendingUnderwaterRecovery: Bool,
                       sensorLostHoldActive: Bool,
                       diveStartEpoch: Double,
                       sessionStateIsIdle: Bool) -> Action {
        if pendingUnderwaterRecovery || sensorLostHoldActive { return .keep }
        if isDiving { return diveStartEpoch > 0 ? .write : .keep }
        return sessionStateIsIdle ? .clear : .keep
    }
}
