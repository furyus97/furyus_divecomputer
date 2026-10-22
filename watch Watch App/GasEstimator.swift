//
//  GasEstimator.swift
//  watch Watch App
//
//  v1.1.x: 실시간 잔압계(트랜스미터)가 없을 때의 '예상 잔여 가스 시간(GTR)' 추정.
//
//  ⚠️ 안전 설계 원칙 (반드시 준수):
//   - 이 값은 **측정값이 아니라 추정값**이다. 고정 보수 기본 SAC(16~22 L/min, 아직 다이브별 개인화 학습
//     미적용) × 수심 압력 × 심박 보정 × 보수 마진으로 계산한다. 개인차·수온·스트레스·누출·탱크 오설정으로
//     실제와 다를 수 있다.
//   - UI는 반드시 '예상/추정'으로 명시하고, "실제 잔압계(SPG)로 확인"을 병기한다. 절대 SPG를 대체하지 않는다.
//   - 보수적으로 편향한다: 소비를 과대(잔여 시간을 과소) 추정해 경고가 늦지 않게 한다.
//     · 심박 보정은 하한 1.0(차분한 호흡을 과신하지 않음), · 전체 소비에 +10% 안전 마진.
//   - 이 파일은 순수 함수로만 구성(테스트 가능). 상태/시간 누적은 호출부(tick1s)가 관리.
//

import Foundation

enum GasEstimator {

    /// 안전 예비 압력 (bar) — GTR은 이 예비에 도달할 때까지의 시간.
    static let reserveBar: Double = 50.0
    /// 심박 보정 기준 HR (완만한 다이빙 심박 근사). 이보다 높으면 소비를 소폭 상향.
    static let hrBaselineBPM: Double = 75.0
    /// 전체 소비 보수 마진 (10% 상향 → 잔여 시간 하향).
    static let safetyMargin: Double = 1.10

    /// 수심 구간별 기본 SAC (L/min at surface). ⚠️ 현재는 PersonalBaseline의 **고정 기본값**만 사용 —
    ///   PersonalBaseline.update()가 SAC 밴드를 기록하지 않아 다이브별 개인화 학습은 아직 미적용(추후 도입).
    ///   보수화: 얕은 구간(<10m, 만탱크·체류 최다)은 mid 이상으로 클램프해 '얕을수록 소비 과소'인 낙관을 제거.
    static func sacForDepth(_ depth: Double, baseline: PersonalBaseline) -> Double {
        switch depth {
        case ..<10:  return max(baseline.sacShallow, baseline.sacMid)   // 얕은 수심 낙관 방지(mid 이상)
        case ..<20:  return baseline.sacMid
        case ..<30:  return baseline.sacDeep
        default:     return baseline.sacVeryDeep
        }
    }

    /// 심박 보정 계수 [1.0, 1.3]. HR=0(미측정)이면 1.0. 하한 1.0으로 보수적.
    /// v2.0.1 (감사 3라운드 F052): 여기서 0 → 1.0은 '한 번도 측정되지 않은 다이브'의 기준선이다. 다이브 도중
    ///   심박을 **잃은** 경우에는 이 값으로 떨어뜨리지 말고 `HeartRateLatch`로 마지막 실측을 유지해 넘길 것 —
    ///   그렇지 않으면 유실 순간 소비율이 최대 23 % 떨어져 GTR이 표식 없이 위로 튀고, 누적 소비도 과소 적분된다.
    static func hrFactor(heartRate: Int) -> Double {
        guard heartRate > 0 else { return 1.0 }
        let raw = pow(Double(heartRate) / hrBaselineBPM, 0.5)
        return min(1.3, max(1.0, raw))
    }

    /// v2.0.1 (감사 3라운드 F052): 다이브 단위 심박 래치 — 심박을 **잃은** 순간 보정이 낙관 끝(1.0)으로 떨어지지 않게 한다.
    ///
    ///   재현: 18 m·HR 110 → 소비율 16.0 × 2.8 × 1.2111 × 1.10 = 59.7 L/min. 센서가 끊겨 호출부의 liveHeartRate가
    ///   0이 되면 49.3 L/min(−17 %), 12 L·100 bar에서 GTR 10 → 12분으로 아무 표식 없이 늘어나고, 그 구간의 누적
    ///   소비(estimatedGasUsedLiters)도 과소 적분돼 심박이 돌아와도 회수되지 않는다(로그 종료압 추정까지 전파).
    ///
    ///   선택한 방향: 마지막 실측 심박을 다이브 끝까지 유지한다(감쇠·만료 없음 — 유실 구간이 길수록 모르는 것이
    ///   늘 뿐 다이버가 차분해졌다는 증거는 아니다). 한 번도 측정되지 않은 다이브는 종전 기준선(0 → 1.0)을 그대로
    ///   쓴다 — 미측정 자체를 보수 상수로 바꾸는 것은 웻슈트 위 착용 다이버의 GTR 전체를 줄이는 제품 결정이라 여기서
    ///   하지 않는다. 새 실측은 래치값보다 낮아도 항상 이긴다(실측이 추정보다 우선).
    ///
    ///   계약: 호출부가 다이브마다 새 인스턴스로 시작하고, 매 틱 `observe(live:)` 후 소비 적분과 표시 추정 모두에
    ///   `effectiveBPM(live:)`를 넘긴다. 두 경로가 다른 심박을 쓰면 표시 GTR과 누적 잔압이 서로 어긋난다.
    struct HeartRateLatch: Equatable {
        /// 이번 다이브에서 마지막으로 받은 실측 심박(bpm). 0 = 아직 없음.
        private(set) var lastMeasuredBPM: Int = 0

        init() {}

        /// 실측(live > 0)만 기록한다. 0(미수신)은 래치를 지우지 않는다.
        mutating func observe(live liveBPM: Int) {
            if liveBPM > 0 { lastMeasuredBPM = liveBPM }
        }

        /// GasEstimator에 넘길 심박 — 실측이 있으면 실측, 없으면 이번 다이브의 마지막 실측(없으면 0 = 기준선).
        func effectiveBPM(live liveBPM: Int) -> Int {
            liveBPM > 0 ? liveBPM : lastMeasuredBPM
        }
    }

    /// 현재 순간 소비율 (L/min, 표면환산 아님 — 실제 현재 수심에서의 소비량).
    ///   = SAC(고정 기본) × 주변압력(ata) × 심박보정 × 안전마진.
    static func consumptionRateLPerMin(depth: Double, heartRate: Int, baseline: PersonalBaseline) -> Double {
        let sac = sacForDepth(depth, baseline: baseline)
        let ambientATA = 1.0 + max(0.0, depth) / 10.0
        return sac * ambientATA * hrFactor(heartRate: heartRate) * safetyMargin
    }

    /// dt초 동안 소비된 가스(L). tick1s가 diveSeconds 델타를 dt로 넘겨 갭보정과 정합.
    static func gasUsedLiters(depth: Double, heartRate: Int, dtSeconds: Double, baseline: PersonalBaseline) -> Double {
        guard dtSeconds > 0 else { return 0 }
        return consumptionRateLPerMin(depth: depth, heartRate: heartRate, baseline: baseline) * (dtSeconds / 60.0)
    }

    /// 표시용 추정 결과.
    struct Estimate {
        let remainingBar: Double       // 예상 잔여 압력 (bar)
        let consumedBar: Double        // 지금까지 예상 소비 (bar)
        let gasTimeRemainingMin: Int   // 예비 도달까지 예상 분. -1 = 계산 불가(정지 등)
        let belowReserve: Bool         // 이미 예비 이하로 추정
    }

    /// 누적 소비량(L) + 현재 상태로 표시 추정치 계산.
    static func estimate(tank: TankConfig,
                         usedLiters: Double,
                         currentDepth: Double,
                         heartRate: Int,
                         baseline: PersonalBaseline) -> Estimate {
        let vol = max(1.0, tank.volumeLiters)
        let totalL = vol * tank.startBar
        let usedClamped = max(0.0, min(usedLiters, totalL))
        let remainingL = totalL - usedClamped
        let remainingBar = remainingL / vol
        let consumedBar = usedClamped / vol
        let reserveL = vol * reserveBar
        let usableL = remainingL - reserveL

        let rate = consumptionRateLPerMin(depth: currentDepth, heartRate: heartRate, baseline: baseline)
        let gtr: Int
        if usableL <= 0 {
            gtr = 0
        } else if rate > 0.1 {
            gtr = Int((usableL / rate).rounded(.down))
        } else {
            gtr = -1   // 소비율 ~0 (수면/정지) → 시간 무한대 = 표시 불가
        }
        return Estimate(remainingBar: remainingBar,
                        consumedBar: consumedBar,
                        gasTimeRemainingMin: gtr,
                        belowReserve: remainingBar <= reserveBar)
    }
}

// MARK: - GTR 표시 문자열 (표시 전용 — 산식과 무관)

/// GTR(가스 잔여 시간)의 화면 표기.
///
/// v1.1.7 (2026-09 감사): 같은 결함이 두 렌더러를 연달아 통과해 공용 함수로 승격했다.
///   V5는 3자리 GTR("~188")이 좁은 텍스트 컬럼에서 잘리는 문제를 ">99" 클램프로 고쳤는데
///   (ScubaMainScreenV2+V5SwipeCards.swift), VNext는 이 수정을 승계하지 않고 원시 Int를 찍어
///   3자리에서 계기 행이 두 줄로 접혔다. 표기를 한 곳에 두어 세 번째 재발을 막는다.
///
/// - `~` 접두는 '측정이 아니라 추정'이라는 고지를 숫자 폰트 계층에 싣는 장치다(§D-3).
/// - 표시 문자열은 항상 3자 이하 — 계기 행의 폭 예산이 값에 따라 변하지 않게 한다.
/// - 클램프는 **표시 전용**이다. VoiceOver 낭독과 로그에는 클램프되지 않은 실제 값을 쓴다.
enum GasDisplay {
    /// 폭 예산을 고정하는 표시 상한(분). 이 값 이상은 ">99"로 표기한다.
    static let clampMinutes = 100

    static func valueText(_ gtr: Int) -> String {
        if gtr < 0 { return "--" }                       // 계산 불가(정지 등)
        return gtr >= clampMinutes ? ">99" : "~\(gtr)"
    }
}
