//
//  DiveTickPlanner.swift
//  watch Watch App
//
//  1Hz 틱의 '무엇을 할지' 결정 — 순수 함수. 실행은 tick1s가 담당한다.
//
//  v1.1.7 (2026-09 특성화): tick1s()(약 960줄)는 SwiftUI View의 private 메서드라 단위 테스트에서
//    호출할 수 없다. 그래서 이 파일이 존재한다 — tick1s의 **안전 계약**만 순수 결정으로 뽑아
//    실제로 테스트한다. 이 계약들은 지금까지 주석으로만 존재했고, 어긋나도 어떤 테스트도 잡지 못했다.
//
//  포착한 계약(코드 주석에 명시돼 있던 것을 실행 가능한 형태로 옮긴 것):
//
//   H1. 갭 보정을 수행한 틱은 정상 감압 오프로드를 **건너뛴다**.
//       같은 틱에서 decoGeneration이 두 번 오르면 갭 보정 Task의 generation guard가 실패해
//       놓친 N₂ 로딩이 통째로 폐기된다 → NDL 과대평가(비보수 방향).
//
//   H2. 수중 재부팅 복구 대기(pendingUnderwaterRecovery)와 센서 상실 hold 중에는
//       감압 디스패치를 하지 않는다. 두 상태 모두 isDiving=false라 모델 수심이 0(수면)으로
//       계산되는데, 실제로는 수중일 수 있다. 디스패치하면 매 초 표면 속도로 off-gassing이
//       진행돼 종료 시 no-fly·감압 의무가 과소 보고된다. 동결이 보수적이다.
//
//   H3. 계산이 아직 진행 중(decoTasksInFlight > 0)이면 디스패치하지 않되,
//       그 구간의 보수적 로딩 수심(pendingLoadDepthMax)은 **계속 누적**한다.
//       누적하지 않으면 상승 중 스킵된 초의 깊은 수심이 유실돼 로딩이 과소가 된다.
//
//   H4. 갭 보정 시간은 물리적 상한(24h)으로만 클램프한다. 과거처럼 5분/1시간에서
//       잘라내면 장시간 suspend의 N₂ 로딩이 크게 과소평가된다.
//
//  ⚠️ 이 파일은 결정만 한다. 조직 로딩·감압 산식·임계는 전혀 포함하지 않는다.
//

import Foundation

#if os(watchOS)

enum DiveTickPlanner {

    /// 틱 시작 시점의 관측값 — 뷰 상태에서 읽어 그대로 넘긴다.
    struct Input: Equatable {
        /// 다이빙 진행 중인가 (센서 상실 hold·복구 대기 중에는 false)
        let isDiving: Bool
        /// 직전 틱으로부터 실제 경과 초 (타이머 suspend 시 1보다 훨씬 커진다)
        let tickGapSeconds: Double
        /// 수중 재부팅 복구 판정 대기 중인가
        let pendingUnderwaterRecovery: Bool
        /// 센서 상실 hold 활성 상태인가
        let sensorLostHoldActive: Bool
        /// 아직 결과가 돌아오지 않은 감압 계산 Task 수
        let decoTasksInFlight: Int
    }

    /// 이번 틱에 할 일.
    struct Plan: Equatable {
        /// 갭 보정으로 보상할 초 (0 = 갭 보정 없음)
        let gapCompensationSeconds: Int
        /// 보수적 로딩 수심(pendingLoadDepthMax)을 갱신하는가
        let accumulatesLoadDepth: Bool
        /// 정상 감압 계산을 액터로 디스패치하는가
        let dispatchesNormalDeco: Bool
        /// 이번 틱에 decoGeneration이 오르는 횟수 — H1상 절대 2가 될 수 없다
        let decoGenerationIncrements: Int
    }

    /// 갭으로 인정하는 하한 (초). 이 값 이하는 정상 1Hz 지터로 본다.
    static let gapThresholdSeconds: Double = 2.0
    /// 갭 보정 상한 (초, 24h) — clock skew/손상된 타임스탬프 방어. 실제 수중 suspend는 도달 불가.
    static let gapClampSeconds: Int = 86400

    // MARK: - tick1s가 호출하는 두 지점
    //
    // tick1s는 두 곳에서 결정을 내린다. 사이에 약 800줄이 있고 그 사이 decoTasksInFlight가
    // 변할 수 있으므로(갭 보정이 Task를 띄운다) 한 번에 계산해 둘 수 없다 — 그래서 둘로 나눈다.
    // plan()은 이 둘을 합성해 불변식(H1: generation 이중 증가 금지)을 테스트하기 위한 것이다.

    /// ① 틱 상단 — 타이머 suspend 갭을 몇 초 보상할지. 0이면 갭 보정 없음.
    static func gapCompensationSeconds(isDiving: Bool, tickGapSeconds: Double) -> Int {
        guard isDiving && tickGapSeconds > gapThresholdSeconds else { return 0 }
        let missedTicks = Int(tickGapSeconds) - 1
        guard missedTicks > 0 else { return 0 }
        return min(missedTicks, gapClampSeconds)   // H4
    }

    /// ② 감압 디스패치 지점 — 정상 경로를 열지, 실제로 디스패치할지.
    static func decoGate(didCompensateGap: Bool,
                         pendingUnderwaterRecovery: Bool,
                         sensorLostHoldActive: Bool,
                         decoTasksInFlight: Int) -> (accumulatesLoadDepth: Bool, dispatches: Bool) {
        // H1: 갭 보정한 틱은 스킵. H2: 복구 대기·센서 hold 중에는 조직 동결.
        let open = !didCompensateGap && !pendingUnderwaterRecovery && !sensorLostHoldActive
        // H3: 게이트가 열려 있으면 in-flight 여부와 무관하게 로딩 수심은 누적한다.
        return (accumulatesLoadDepth: open, dispatches: open && decoTasksInFlight == 0)
    }

    /// ③ 센서 상태 판정 — AlarmEngine의 SENSOR LOST/STALE 경보 입력.
    ///
    /// 계약:
    ///  S1. 물 밖(idle/postDive)에서는 센서 미수신이 정상이다 → 항상 .normal.
    ///      이 게이트가 없으면 다이빙이 아닌 내내 센서 상실 경보가 울린다(cry-wolf).
    ///  S2. 디버그/시뮬 센서 사용 중에는 판정하지 않는다 → .normal.
    ///  S3. surfacing(출수 중)에서는 unavailable을 stale로 **완화**한다.
    ///      수면에 가까워지면 CM 수심 스트림이 정상적으로 끊기므로, 여기서 critical을
    ///      울리면 매 다이빙 종료마다 오경보가 난다. 단 delayed(stale) 표시는 남긴다.
    ///  S4. 위 예외가 아니면 unavailable > stale > normal 우선순위.
    static func sensorStatus(isDiving: Bool,
                             isUsingRealSensors: Bool,
                             isUnavailable: Bool,
                             isStale: Bool,
                             isSurfacing: Bool,
                             waterExitConfirmed: Bool = false) -> SensorStatus {
        guard isDiving else { return .normal }              // S1
        guard isUsingRealSensors else { return .normal }    // S2
        if isUnavailable {
            if isSurfacing { return .stale }               // S3
            // S3′ (v2.0.1, 감사): **출수가 확정됐으면** surfacing으로 넘어가지 않았어도 완화한다.
            //   사다리·보트로 나올 때 손목이 0.6 m 위에 머물지 못하면(수심이 1.0 m 이상에서 멈춘 채 물 밖으로)
            //   phase가 .diving에 남아 S3가 적용되지 않았고, 갑판 위에서 SENSOR LOST critical이 반복됐다.
            //   waterContactEvidence == .confirmedExited(WaterSubmersionDidEnd 관측)는 오너가 자동 종료의
            //   유일한 근거로 쓰는 독립 출수 증거다. 재입수(DidBegin)하면 곧바로 풀린다.
            if waterExitConfirmed { return .stale }
            return .unavailable
        }
        if isStale { return .stale }                        // S4
        return .normal
    }

    /// 위 둘의 합성 — 불변식 테스트 전용(실행 경로는 위 두 함수를 직접 쓴다).
    static func plan(_ i: Input) -> Plan {
        let gapSeconds = gapCompensationSeconds(isDiving: i.isDiving, tickGapSeconds: i.tickGapSeconds)
        let didCompensateGap = gapSeconds > 0
        let gate = decoGate(didCompensateGap: didCompensateGap,
                            pendingUnderwaterRecovery: i.pendingUnderwaterRecovery,
                            sensorLostHoldActive: i.sensorLostHoldActive,
                            decoTasksInFlight: i.decoTasksInFlight)
        // decoGeneration은 갭 보정 시 1회, 정상 디스패치 시 1회 — 둘은 배타적이므로 최대 1.
        let increments = (didCompensateGap ? 1 : 0) + (gate.dispatches ? 1 : 0)
        return Plan(
            gapCompensationSeconds: gapSeconds,
            accumulatesLoadDepth: gate.accumulatesLoadDepth,
            dispatchesNormalDeco: gate.dispatches,
            decoGenerationIncrements: increments
        )
    }
}

#endif
