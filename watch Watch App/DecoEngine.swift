//
//  DecoEngine.swift
//  DiveComputer
//
//  Bühlmann ZHL-16C 감압 모델 계산 엔진 (Swift Actor)
//  메인 스레드에서 분리하여 16조직 × 200스텝 시뮬레이션의 UI 블로킹 방지
//

import Foundation

/// 감압 계산 결과 (Sendable — actor → @MainActor 경계 전달용)
/// 각 감압 정지 단계 정보
struct DecoStopInfo: Sendable, Equatable {
    let depth: Double    // 정지 수심 (m, 3m 단위)
    let minutes: Int     // 해당 정지에서 대기 시간 (분)
}

struct DecoResult: Sendable {
    let tissuesPN2: [Double]     // 16개 조직 N2 분압 (bar)
    let ceiling: Double          // 감압 천장 (meters)
    let ndlMinutes: Int          // No-Deco Limit (minutes, 99 = unlimited)
    let decoRequired: Bool       // 감압 필요 여부
    let decoStopMinutes: Int     // 총 감압 정지 소요 시간 (minutes, 모든 정지 합산)
    let firstStopDepth: Double   // 첫(가장 깊은) 감압 정지 수심 (meters, 3m 간격)
    let firstStopMinutes: Int    // 첫 감압 정지에서 대기해야 하는 시간 (minutes)
    let decoSchedule: [DecoStopInfo]  // 전체 감압 스케줄 (가장 깊은 → 3m)
    let tissueLoad: Double       // 최대 조직 포화율 (0.0~1.0+, M-value 대비)
    let predictedNDL3min: Int    // 3분 후 예측 NDL (Phase 3에서 구현, 현재 -1)
    /// v1.1.7 (2026-09 감사 P1): 이 틱 이후의 래치된 GF-Low 앵커(m, 0 = 미래치).
    ///   호출부는 이 값을 보관했다가 다음 tick/compensateGap에 그대로 되돌려줘야 한다.
    ///   되돌려주지 않으면 매 틱 앵커가 재계산되어 자기참조 결함이 그대로 재현된다.
    let gfAnchorDepthM: Double
}

// MARK: - DecoEngine Static Utilities

/// actor 외부에서 동기적으로 호출 가능한 유틸리티 함수
/// 조직 로딩/PPO2 등 반복 사용되는 계산을 단일 소스로 통합
extension DecoEngine {

    /// 16 조직 중 최대 포화율 계산 (0.0~1.0+)
    /// 표준 Bühlmann M-value at surface 대비 현재 N2 분압 비율
    /// M0_i = a_i + (1 / b_i) * P_ambient  (P_ambient = 1.0 bar at surface)
    /// 값이 1.0 이상이면 수면 감압 한계 초과
    /// DiveMainView에서 3회 중복 사용되던 로직을 단일 함수로 통합
    static func maxTissueLoading(_ tissuesPN2: [Double]) -> Double {
        var ml = 0.0
        for i in 0..<min(tissuesPN2.count, 16) {
            // 표준 M-value at surface: M0 = a + Pamb / b  (Pamb = 1.0 bar)
            let bVal = ZHL16C_N2.b[i]
            guard bVal > 0 else { continue }
            let m0 = ZHL16C_N2.a[i] + 1.0 / bVal
            if m0 > 0 { ml = max(ml, tissuesPN2[i] / m0) }
        }
        return ml
    }

    /// PPO2 (산소 분압) 계산
    /// - Parameters:
    ///   - depth: 현재 수심 (meters)
    ///   - fO2: 호흡 가스 O2 비율 (0.0~1.0)
    /// - Returns: PPO2 (bar), 1.4 이상 경고, 1.6 이상 위험
    static func computePPO2(depth: Double, fO2: Double) -> Double {
        let ambientPressure = 1.0 + depth / 10.0
        return ambientPressure * fO2
    }
}

/// 감압 모델 계산 Actor — 메인 스레드 분리
/// ZHL-16C (N2 only) + Gradient Factors
actor DecoEngine {
    /// TTS 이동 속도(m/min) — 엔진 스케줄과 모든 표시식의 단일 원천. 9.0은 상승 CAUTION 임계라 낙관적이어서
    ///   8.0을 쓴다. 표시식(ScubaMainScreenV2.v5ComputedTTS, DiveMainView.displayTTSMinutes)도 이 값을 쓴다.
    static let ttsTravelRateMpm: Double = 8.0


    private let ln2: Double = 0.6931471805599453
    private let decoStopMaxMinutes: Int = 600   // 시뮬레이션 상한 (과거 240은 극단 딥다이브 총감압을 절단)

    // MARK: - Public API

    /// 1-tick 감압 모델 업데이트 + NDL + 감압 정지 시간 계산
    /// - Parameters:
    ///   - depthMeters: 현재 수심 (0.5m 양자화 권장)
    ///   - dtSeconds: 경과 시간 (초)
    ///   - tissuesPN2: 현재 조직 N2 분압 배열 (16개)
    ///   - maxDepth: 이번 다이빙 최대 수심
    ///   - gfLow: Gradient Factor Low
    ///   - gfHigh: Gradient Factor High
    ///   - fN2: 호흡 가스 N2 비율 (기본 0.79)
    /// - Returns: `DecoResult` (tissues, ceiling, ndl, decoRequired, decoStopMinutes)
    func tick(
        depthMeters: Double,
        dtSeconds: Int,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double = 0.79,
        // v1.2 (2026-06 altitude): 측정 수면 기압(bar). 기본 1.0 = 현재(해수면) 동작 그대로(회귀 0).
        //   천장/표면 기준 환산에만 사용 — 조직 로딩(on-gassing)은 해수면(1.0+d/10) 고정(보수: 부하 과소 차단).
        //   호출부는 min(측정, 1.0)로 클램프 전달 → pAtm<=1.0 ⇒ 임계값(ceilBar>pAtm+0.03) 단조 하강 ⇒ NDL 비증가.
        pAtm: Double = 1.0,
        // v1.1.7 (2026-09 감사 P1): 래치된 GF-Low 앵커(첫 정지 수심, m). 0 = 아직 래치 안 됨.
        //   정석 Baker GF는 '이번 상승의 첫 정지 수심'에 gfLow를 고정하고 상승 내내 유지한다.
        //   이전 구현은 앵커로 '매 틱 새로 계산한 gfLow 천장' 자체를 넣어, ceiling(d) 곡선이 y=d와
        //   정확히 gfLow 천장에서 만나는 자기참조 고정점을 만들었다. 그 결과
        //     (a) GF-High가 운용 천장에 전혀 반영되지 않고(40/70과 40/95의 상승 한계가 동일),
        //     (b) 앱이 표시한 감압 계획을 따르면 앱 자신의 CRITICAL 천장 위반 알람이 울렸으며,
        //     (c) TTS가 실제 의무보다 22~34% 짧게 표시됐다.
        //   호출부가 이 값을 소유·영속한다(조직 분압과 동일한 패턴 — 엔진은 무상태 유지).
        gfAnchorDepthM: Double = 0
    ) -> DecoResult {

        let state = updateDecoModel(
            depthMeters: depthMeters,
            dtSeconds: dtSeconds,
            tissuesPN2: tissuesPN2,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2,
            pAtm: pAtm,
            gfAnchorDepthM: gfAnchorDepthM
        )

        // 감압 정지 시간 계산 (GF Low→High 보간 적용)
        let decoStop: Int
        let firstStopD: Double
        let firstStopMin: Int
        let schedule: [DecoStopInfo]
        if state.decoRequired {
            let sched = computeDecoSchedule(
                gfAnchorDepthM: state.gfAnchorDepthM,
                currentDepthMeters: depthMeters,
                ceilingMeters: state.ceiling,
                tissuesPN2: state.tissuesPN2,
                gfLow: gfLow,
                gfHigh: gfHigh,
                fN2: fN2,
                pAtm: pAtm
            )
            schedule = sched.stops
            decoStop = sched.totalMinutes
            firstStopD = sched.stops.first?.depth ?? max(3.0, ceil(state.ceiling / 3.0) * 3.0)
            firstStopMin = sched.stops.first?.minutes ?? 0
        } else {
            decoStop = 0
            firstStopD = 0.0
            firstStopMin = 0
            schedule = []
        }

        // 조직 로딩: 단일 소스 계산 (DiveMainView 3회 중복 제거)
        let tLoad = DecoEngine.maxTissueLoading(state.tissuesPN2)

        // 예측 NDL: 현재 수심을 3분 더 유지했을 때의 NDL
        let predicted = computePredictedNDL3min(
            depthMeters: depthMeters,
            tissuesPN2: state.tissuesPN2,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2,
            pAtm: pAtm
        )

        return DecoResult(
            tissuesPN2: state.tissuesPN2,
            ceiling: state.ceiling,
            ndlMinutes: state.ndlMinutes,
            decoRequired: state.decoRequired,
            decoStopMinutes: decoStop,
            firstStopDepth: firstStopD,
            firstStopMinutes: firstStopMin,
            decoSchedule: schedule,
            tissueLoad: tLoad,
            predictedNDL3min: predicted,
            gfAnchorDepthM: state.gfAnchorDepthM
        )
    }

    /// 전체 감압 스케줄 시뮬 — (가장 깊은 정지 → 3m) 순서로 각 정지 수심과 대기 시간 반환
    ///
    /// v1.1.7 (2026-09 감사 P1): 이 스케줄은 이제 운용 천장과 **같은 GF 곡선**을 쓴다.
    ///   이전에는 정지 인덱스 기준(최심정지 gfLow → 3m gfHigh)이라 updateDecoModel의
    ///   currentGF(첫정지 gfLow → 수면 gfHigh)와 다른 곡선이었고, 그 결과 표시된 계획이
    ///   앱 스스로 집행할 의무보다 22~34% 짧았다(40m 25분: 표시 48분 / 실제 64분).
    ///   또 이탈 판정을 '현재 정지의 GF'로 하던 것을 '다음 정지에서 적용될 GF'로 바꾼다 —
    ///   다이버가 실제로 그 수심에 도착했을 때 천장이 허용해야 이동할 수 있기 때문이다.
    ///   이 둘을 맞추면 계획을 그대로 따라도 천장 위반 알람이 울리지 않는다.
    private func computeDecoSchedule(
        gfAnchorDepthM: Double,
        currentDepthMeters: Double,
        ceilingMeters: Double,
        tissuesPN2: [Double],
        gfLow: Double,
        gfHigh: Double,
        fN2: Double,
        pAtm: Double           // v1.2 (2026-06 altitude): 천장 환산 표면 기압
    ) -> (stops: [DecoStopInfo], totalMinutes: Int) {
        guard ceilingMeters > 0.1 else { return ([], 0) }

        var simTissues = tissuesPN2
        var totalMinutes = 0
        var currentDepth = max(0.0, currentDepthMeters)
        // v1.1.7 (2026-09 감사): 이 이동 속도 가정(9.0 m/min)은 AlarmEngine의 CAUTION 상승속도
        //   발동 임계(DiveThresholds.ascentColorWarnMpm = 9.0)와 정확히 같다. 즉 TTS는 다이버가
        //   '경고가 울리기 시작하는 속도'로 계속 상승한다고 가정한다. 실제로 그 속도를 유지하면
        //   CAUTION이 울리므로, 다이버는 더 느리게 올라가고 TTS는 그만큼 낙관적이 된다.
        //   보수 방향으로 8.0으로 낮춘다 — 이동 구간이 길어져 TTS가 소폭 증가하고(과소표시 방지),
        //   경고 임계와 겹치지 않는다. 조직 로딩은 simulateTravelLoading이 더 깊은 끝점을 쓰므로 불변.
        let travelRateMetersPerMinute = DecoEngine.ttsTravelRateMpm
        var isCapped = false
        var stops: [DecoStopInfo] = []

        let deepestStop = max(3.0, ceil(ceilingMeters / 3.0) * 3.0)
        var currentStop = deepestStop

        while currentStop >= 3.0 {
            if totalMinutes >= decoStopMaxMinutes {
                isCapped = true
                break
            }

            // 이동 시간 (tissue loading은 포함하되 per-stop 시간에는 미포함)
            let travelDelta = abs(currentDepth - currentStop)
            if travelDelta > 0.01 {
                let travelMinutes = travelDelta / travelRateMetersPerMinute
                simulateTravelLoading(
                    tissues: &simTissues,
                    fromDepth: currentDepth,
                    toDepth: currentStop,
                    travelMinutes: travelMinutes,
                    fN2: fN2
                )
                totalMinutes += Int(ceil(travelMinutes))
                if totalMinutes >= decoStopMaxMinutes { isCapped = true; break }
            }
            currentDepth = currentStop

            // 운용 천장과 동일한 곡선(currentGF, 래치 앵커 기준).
            let nextStopDepth = currentStop - 3.0
            // 이탈 판정용 GF = '다음 정지 수심에서 적용될 GF' (수면이면 gfHigh).
            let exitGF = DecoEngine.currentGF(depth: max(0.0, nextStopDepth),
                                              firstStopDepth: gfAnchorDepthM,
                                              gfLow: gfLow, gfHigh: gfHigh)

            // 이 정지에서 ceiling이 다음 정지 아래로 내려갈 때까지 대기
            // v5 r (2026-05-29) 안전 수정: per-stop 60분 하드캡 제거 → 장시간 감압(예: 60m/30min air)에서
            //   3m 정지가 60분에 절단되어 총 감압시간/TTS가 과소표시되던 위험 제거. 총 cap(decoStopMaxMinutes=600)이
            //   무한루프를 막으므로 안전. TTS는 이제 실제 감압 의무를 정확히(또는 보수적으로) 반영.
            var minutesAtStop = 0
            while minutesAtStop < decoStopMaxMinutes {
                if totalMinutes >= decoStopMaxMinutes { isCapped = true; break }

                applyTissueLoading(tissues: &simTissues, depthMeters: currentStop, dtMinutes: 1.0, fN2: fN2)
                minutesAtStop += 1
                totalMinutes += 1

                let ceilBar = computeCeilingBar(tissuesPN2: simTissues, gf: exitGF, pAtm: pAtm)
                let ceilM = max(0.0, (ceilBar - pAtm) * 10.0)
                if ceilM < max(0.0, nextStopDepth) + 0.1 {
                    break
                }
            }

            if minutesAtStop > 0 {
                stops.append(DecoStopInfo(depth: currentStop, minutes: minutesAtStop))
            }
            if isCapped { break }
            currentStop -= 3.0
        }

        // v1.1.7 (2026-09 감사): 시뮬 상한(decoStopMaxMinutes)에 걸리면 총합이 정확히 600으로 포화하고
        //   남은 얕은 정지들이 스케줄에서 통째로 빠진다. 표시상으로는 '600분이면 끝'처럼 보이지만
        //   실제 의무는 그보다 크다(과소표시). 600분 감압은 이 앱의 인증 범위(≤40m 레크리에이션) 밖이라
        //   실사용 도달은 사실상 불가하지만, 도달 시 과소표시가 되지 않도록 캡을 초과하는 값으로
        //   반환해 상위 표시가 '600+'를 구분할 수 있게 한다.
        let total = isCapped ? decoStopMaxMinutes + 1 : totalMinutes
        return (stops, total)
    }

    /// Gap 보상용 — 놓친 시간 동안의 조직 로딩 catchup
    func compensateGap(
        depthMeters: Double,
        missedSeconds: Int,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double = 0.79,
        pAtm: Double = 1.0,    // v1.2 (2026-06 altitude): tick과 동일 — 측정 수면 기압(min(측정,1.0) 클램프)
        gfAnchorDepthM: Double = 0   // v1.1.7: tick과 동일 — 래치된 GF-Low 앵커
    ) -> DecoResult {
        // tick과 동일한 로직 사용
        return tick(
            depthMeters: depthMeters,
            dtSeconds: missedSeconds,
            tissuesPN2: tissuesPN2,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2,
            pAtm: pAtm,
            gfAnchorDepthM: gfAnchorDepthM
        )
    }

    /// 표면 평형 조직 상태 생성
    func surfaceEquilibriumTissues(fN2: Double = 0.79) -> [Double] {
        let ambient = 1.0
        let waterVapor = 0.0627
        let inspired = max(0.0, (ambient - waterVapor) * fN2)
        return Array(repeating: inspired, count: 16)
    }

    // MARK: - Private Computation

    private func updateDecoModel(
        depthMeters: Double,
        dtSeconds: Int,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double,
        pAtm: Double,          // v1.2 (2026-06 altitude): 천장/표면 환산 표면 기압(기본 1.0)
        gfAnchorDepthM: Double // v1.1.7: 래치된 GF-Low 앵커(0 = 미래치)
    ) -> DecompressionState {

        var newTissues = tissuesPN2
        let dtMin = Double(dtSeconds) / 60.0
        applyTissueLoading(tissues: &newTissues, depthMeters: depthMeters, dtMinutes: dtMin, fN2: fN2)

        // Compute ceiling for deco stop depth (GF 보간: 현재 수심에서의 감압 정지 위치)
        // v1.1.4 (2026-06 정밀): GF 앵커를 maxDepth → '첫(가장 깊은) 정지 수심'으로 변경(정석 Baker GF).
        //   첫 정지 = gfLow 천장(gf=gfLow로 계산). maxDepth 앵커는 상승 시 deep-stop 천장/위반알람을
        //   과소집행했다. 첫-정지 앵커는 같은 상승 수심에서 천장이 더 깊어(보수적) GF-Low deep stop을 제대로
        //   집행한다. 의무 판정(decoRequired)은 그대로 gfHigh 기준(아래) — 의무 자체는 변화 없음.
        // v1.1.7 (2026-09 감사 P1): 앵커를 '래치된 첫 정지 수심'으로 고정한다(정석 Baker).
        //   이번 틱이 요구하는 첫 정지 = gfLow 천장을 3m 격자로 올림.
        //   래치 규칙: 더 깊어지면 갱신(재하강으로 의무가 커진 경우), 얕아져도 유지 —
        //   상승 중 앵커가 천장을 따라 내려오면 t=depth/anchor가 항상 1에 붙어 GF가 gfLow에
        //   고정되는 자기참조가 되살아난다. 감압 의무가 완전히 해소되면 호출부가 0으로 리셋해
        //   다음 감압 에피소드가 자기 앵커를 새로 잡는다.
        let firstStopCeilBar = computeCeilingBar(tissuesPN2: newTissues, gf: gfLow, pAtm: pAtm)
        let rawFirstStopM = max(0.0, (firstStopCeilBar - pAtm) * 10.0)
        let candidateAnchorM = rawFirstStopM > 0.0 ? ceil(rawFirstStopM / 3.0) * 3.0 : 0.0
        let latchedAnchorM = max(max(0.0, gfAnchorDepthM), candidateAnchorM)
        let gf = DecoEngine.currentGF(depth: depthMeters, firstStopDepth: latchedAnchorM, gfLow: gfLow, gfHigh: gfHigh)
        let ceilingBar = computeCeilingBar(tissuesPN2: newTissues, gf: gf, pAtm: pAtm)
        let ceilingMeters = max(0.0, (ceilingBar - pAtm) * 10.0)

        // Deco required = "수면으로 직접 상승 불가" → gfHigh 기준 ceiling 사용
        //
        // NDL / Deco depth epsilon asymmetry is intentional for the current validated model.
        // Do not normalize without model-level validation and golden-test review.
        //
        // v2.0 (2026-09, 출시 전 감사): 이 0.1과 computeNDLMinutes의 0.3은 **같은 숫자**를 비교한다
        //   (둘 다 gfHigh 기준 surface ceiling, 미터). 값이 다른 것은 대칭성 결여가 아니라 의도다 —
        //   0.1은 감압 의무 진입(보수적으로 이르게), 0.3은 NDL 카운트다운 진입(히스테리시스)이고,
        //   DecoEngineGoldenTests가 US Navy Rev6 표와 GF100/100 밴드를 **0.3 기준으로** 고정하고 있다
        //   (testGolden10의 상한 밴드는 이 +0.3 m 히스테리시스 때문에 넓혀 둔 것이다).
        //   두 값을 맞추면 골든 테스트의 기대값이 함께 움직이므로, 모델 수준 검증과 골든 테스트 재검토
        //   없이 통일하지 말 것. 경계 동작은 DecoEngineThresholdBoundaryTests가 고정한다.
        let surfaceCeilingBar = computeCeilingBar(tissuesPN2: newTissues, gf: gfHigh, pAtm: pAtm)
        let surfaceCeilingMeters = max(0.0, (surfaceCeilingBar - pAtm) * 10.0)
        let deco = surfaceCeilingMeters > 0.1

        // NDL: simulate forward at constant depth until deco required
        let ndlMin = computeNDLMinutes(
            depthMeters: depthMeters,
            tissuesPN2: newTissues,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2,
            pAtm: pAtm
        )

        return DecompressionState(
            tissuesPN2: newTissues,
            ceiling: ceilingMeters,
            ndlMinutes: ndlMin,
            decoRequired: deco,
            // 의무가 해소되면 앵커를 놓아준다 — 다음 감압 에피소드가 새 첫 정지를 래치하도록.
            gfAnchorDepthM: deco ? latchedAnchorM : 0.0
        )
    }

    private func computeNDLMinutes(
        depthMeters: Double,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double,
        pAtm: Double           // v1.2 (2026-06 altitude): 천장 임계 환산 표면 기압(기본 1.0). 로딩은 해수면 고정.
    ) -> Int {

        // 1.0m 미만이면 무제한
        if depthMeters < 1.0 { return 99 }

        // Simulate in 1-minute steps up to 200 min
        var simTissues = tissuesPN2
        let ambientBar = 1.0 + depthMeters / 10.0
        let waterVaporBar = 0.0627
        let inspiredPN2 = max(0.0, (ambientBar - waterVaporBar) * fN2)

        // NDL = "수면까지 직접 상승 가능한 시간" → gfHigh 사용
        let ndlGF = gfHigh

        // ★ 먼저 현재 상태에서 이미 감압 필요한지 체크 (off-by-one 방지)
        // 이전 코드: 1분 로딩 후에야 ceiling 체크 → 이미 deco인 상태에서 NDL=0 대신 NDL=1 가능
        let currentCeilBar = computeCeilingBar(tissuesPN2: simTissues, gf: ndlGF, pAtm: pAtm)
        let currentCeilM = max(0.0, (currentCeilBar - pAtm) * 10.0)
        // NDL / Deco depth epsilon asymmetry is intentional for the current validated model.
        // Do not normalize without model-level validation and golden-test review.
        //   (짝이 되는 0.1은 updateDecoModel의 `deco` 판정 — 같은 숫자를 다른 임계로 본다. 위 주석 참조.)
        if currentCeilM > 0.3 {
            return 0  // 이미 감압 한계 초과 → NDL = 0
        }

        for minute in 1...200 {
            for i in 0..<16 {
                let half = ZHL16C_N2.halfTimes[i]
                let k = ln2 / half
                simTissues[i] = inspiredPN2 + (simTissues[i] - inspiredPN2) * exp(-k * 1.0)
                guard simTissues[i].isFinite else { return 0 }   // v1.1.6: 비유한값은 보수적으로 NDL 0(기존 99='무한'은 낙관적)
            }

            let ceilBar = computeCeilingBar(tissuesPN2: simTissues, gf: ndlGF, pAtm: pAtm)
            let ceilM = max(0.0, (ceilBar - pAtm) * 10.0)
            // 위와 같은 0.3 — 전방 시뮬레이션의 루프 탈출 조건. 두 곳은 항상 함께 움직여야 한다.
            if ceilM > 0.3 {
                return minute  // minute분 후에 deco 진입 → NDL = minute분
            }
        }
        return 99
    }

    private func applyTissueLoading(
        tissues: inout [Double],
        depthMeters: Double,
        dtMinutes: Double,
        fN2: Double
    ) {
        guard dtMinutes > 0 else { return }
        let ambientBar = 1.0 + depthMeters / 10.0
        let waterVaporBar = 0.0627
        let inspiredPN2 = max(0.0, (ambientBar - waterVaporBar) * fN2)

        for i in 0..<16 {
            let half = ZHL16C_N2.halfTimes[i]
            let k = ln2 / half
            tissues[i] = inspiredPN2 + (tissues[i] - inspiredPN2) * exp(-k * dtMinutes)
        }
    }

    private func simulateTravelLoading(
        tissues: inout [Double],
        fromDepth: Double,
        toDepth: Double,
        travelMinutes: Double,
        fN2: Double
    ) {
        guard travelMinutes > 0 else { return }

        // 보수적 수정: 이동 구간 전체에 두 끝점 중 '더 깊은' 수심을 적용.
        //   기존 버그: 각 step의 끝(=상승 시 더 얕은) 수심을 그 step 전체에 적용 → 상승 구간에서
        //   실제보다 얕은 수심으로 off-gassing이 과대 계산되어 tissue 부하 과소 → ceiling 하락 → 감압 단축(위험).
        //   더 깊은 끝점을 쓰면 상승은 fromDepth, 하강은 toDepth를 사용 → 부하가 항상 실제 이상으로 보수적이며
        //   기존 하강 동작보다 작아지지 않음(NDL 연장·off-gassing 가속·감압 단축이 발생하지 않음).
        let conservativeDepth = max(fromDepth, toDepth)

        var elapsed = 0.0
        while elapsed < travelMinutes {
            let step = min(1.0, travelMinutes - elapsed)
            applyTissueLoading(tissues: &tissues, depthMeters: conservativeDepth, dtMinutes: step, fN2: fN2)
            elapsed += step
        }
    }

    private func computeCeilingBar(tissuesPN2: [Double], gf: Double, pAtm: Double = 1.0) -> Double {
        // v1.2 (2026-06 altitude): 천장 floor = 표면 기압. 기본 1.0 = 현재 동작(회귀 0).
        //   pAtm<1.0(고도)면 floor가 낮아져 빈 조직 허위 천장을 제거하면서도 환산 (ceilBar-pAtm)*10 과 일관.
        var requiredAmbient = pAtm

        for i in 0..<16 {
            let pt = tissuesPN2[i]
            let a = ZHL16C_N2.a[i]
            let b = ZHL16C_N2.b[i]

            let denom = (gf / b) + (1.0 - gf)
            if denom <= 0 { continue }

            let pAllow = (pt - a * gf) / denom
            requiredAmbient = max(requiredAmbient, pAllow)
        }

        return requiredAmbient.isFinite ? requiredAmbient : 1.0
    }

    /// 예측 NDL: 현재 수심을 3분 더 유지했을 때의 NDL
    /// NDL Collapse Warning — 급격한 NDL 감소를 사전 경고
    /// - Returns: 3분 후 예상 NDL (0~99)
    private func computePredictedNDL3min(
        depthMeters: Double,
        tissuesPN2: [Double],
        maxDepth: Double,
        gfLow: Double,
        gfHigh: Double,
        fN2: Double,
        pAtm: Double           // v1.2 (2026-06 altitude): computeNDLMinutes 로 전달할 표면 기압(기본 1.0)
    ) -> Int {
        // 얕은 수심에서는 예측 불필요
        if depthMeters < 1.0 { return 99 }

        // 1. 현재 수심에서 3분(180초) 추가 로딩 시뮬레이션
        var futureT = tissuesPN2
        let ambientBar = 1.0 + depthMeters / 10.0
        let waterVaporBar = 0.0627
        let inspiredPN2 = max(0.0, (ambientBar - waterVaporBar) * fN2)

        for i in 0..<16 {
            let k = ln2 / ZHL16C_N2.halfTimes[i]
            // 3분 = 3.0분 단위 로딩
            futureT[i] = inspiredPN2 + (futureT[i] - inspiredPN2) * exp(-k * 3.0)
        }

        // 2. 그 시점에서의 NDL 계산
        return computeNDLMinutes(
            depthMeters: depthMeters,
            tissuesPN2: futureT,
            maxDepth: maxDepth,
            gfLow: gfLow,
            gfHigh: gfHigh,
            fN2: fN2,
            pAtm: pAtm
        )
    }

    /// 운용 천장용 GF 보간 — gfLow at 첫(가장 깊은) 정지 수심, gfHigh at 표면(0m), 깊을수록 gfLow.
    /// v1.1.4 (2026-06 정밀): maxDepth 앵커 → 첫-정지 앵커(정석 Baker GF; computeDecoStopMinutes의
    ///   deepestStop 앵커와 일치). 첫 정지 = gfLow 천장. maxDepth 앵커는 상승 시 GF가 gfHigh로 너무 빨리
    ///   풀려 deep-stop 천장/위반알람을 과소집행했다(같은 상승 수심에서 GF가 더 높음=천장 더 얕음). 첫-정지
    ///   앵커는 firstStopDepth < maxDepth라 같은 수심에서 GF가 더 낮아(천장이 더 깊어) 항상 같거나 더 보수적.
    ///   firstStopDepth ≤ 1m(감압 불필요)면 표면 GF(gfHigh) → 천장≈0. depth ≥ firstStopDepth면 gfLow(최보수).
    /// 순수 함수 — actor 외부(회귀 테스트)에서 동기 호출 가능하도록 static.
    static func currentGF(depth: Double, firstStopDepth: Double, gfLow: Double, gfHigh: Double) -> Double {
        let safeLow = max(0.1, min(1.0, gfLow))
        let safeHigh = max(0.1, min(1.0, gfHigh))
        guard firstStopDepth > 1.0 && firstStopDepth.isFinite else { return safeHigh }
        let t = max(0.0, min(1.0, depth / firstStopDepth))
        return safeHigh + (safeLow - safeHigh) * t
    }
}
