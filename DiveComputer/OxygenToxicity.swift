//
//  OxygenToxicity.swift
//  DiveComputer
//
//  v2.2 (lane B): 산소 노출(CNS%·OTU) 순수 모델 — 아이폰 사본.
//  워치 사본(watch Watch App/OxygenToxicity.swift)과 아래 MIRROR-BEGIN 줄 이후가 글자 하나까지 같아야 한다
//  (DiveComputerTests/OxygenToxicityParityTests). NoFlyEngine과 같은 '유지되는 미러'다 — 한쪽만 고치지 말 것.
//
//  아이폰은 워치가 기록한 종료 CNS/OTU가 없는 로그(구 빌드·iCloud 복원 — 두 값은 CloudKit 필드가 아니다)에서
//  routeSamples(1 Hz 수심)와 탱크 O₂ 비율로 값을 다시 계산한다(LogOxygenExposure). 표시에는 '계산값'이라고 밝힌다.
//

import Foundation

// MIRROR-BEGIN — 이 줄부터 파일 끝까지 두 타깃 사본이 동일해야 한다.

/// 산소 노출 순수 모델 — CNS%(중추신경계 산소 독성 누적 지표)와 OTU(폐 산소 독성 단위).
///
/// 출처 (표와 식은 워치 OxygenToxicityTests와 두 타깃의 골든 테스트가 정확값으로 고정한다):
///   · CNS 한계 — NOAA Diving Manual (4th ed., 2001)의 'NOAA Oxygen Exposure Limits' 표, **1회 노출(single exposure)** 열.
///     ppO₂ 0.60~1.60 bar의 15개 점이다. 점 사이는 선형 보간한다(Erik C. Baker, "Oxygen Toxicity Calculations", 1998과 같은 방식).
///     CNS%는 각 구간의 (노출 시간 ÷ 그 ppO₂의 한계 시간)을 초 단위로 더한 값 × 100이다.
///   · CNS 수면 배출 — 반감기 90분. **모델링 가정이다**(오너 결정 2026-09-27 §3): NOAA 표는 수면에서 CNS가 어떻게 줄어드는지를
///     정하지 않는다. Baker(1998)와 NOAA 표를 쓰는 다이브 컴퓨터의 통상 관례인 90분 반감기를 쓴다. **다이브 중에는 배출하지 않는다** —
///     ppO₂가 표 아래로 내려가도 증가만 멈춘다(보수 방향). 배출은 다이브와 다이브 사이에만 적용한다.
///   · OTU — Lambertsen·Clark의 UPTD를 Hamilton이 REPEX로 정리한 식(NOAA Diving Manual 수록):
///       OTU = t[분] × ((ppO₂ − 0.5) / 0.5)^0.83
///     지수는 **0.83**이다 — 5/6(0.8333…)으로 바꾸지 않는다(오너 결정 §3; 골든 테스트가 두 값을 구분한다).
///     24시간 합계는 최근 24시간 안에 끝난 다이브들의 OTU 합이다(REPEX의 일일 한도 개념 — 이 앱은 표시만 하고 한도 알람은 없다).
///
/// ppO₂ 구간 (오너 결정 2026-09-27 §3 — 이 경계가 계약이다):
///   · ppO₂ < 0.5 bar         — OTU 0, CNS 0.
///   · 0.5 ≤ ppO₂ < 0.6 bar   — OTU는 식대로(0.5 bar에서 정확히 0), CNS 0 — NOAA 표는 0.6에서 시작한다. 표 밖의 값을 지어내지 않는다.
///   · 0.6 ≤ ppO₂ ≤ 1.6 bar   — NOAA 표 + 선형 보간.
///   · ppO₂ > 1.6 bar         — 정상 계산 범위 밖이다. **임의 외삽 금지**: CNS는 1.6 bar 줄의 속도(45분 — 분당 100/45 %)로만 누적하고,
///                              '모델 범위 초과'(isOutsideCNSModel)를 다이브에 따로 기록한다 — 그 구간의 CNS는 **하한**이다. 같은 순간
///                              워치의 PPO₂ 치명 알람(AlarmEngine — ppO₂ 1.6 bar를 넘으면 설정과 무관하게 항상)이 따로 울린다.
///                              OTU는 식대로 계속 센다(표가 아니라 식이다 — 1.6에서 끊으면 과소 계산이다).
///   · ppO₂·시간이 유한하지 않거나 시간이 0 이하면 아무것도 더하지 않는다(ppO₂ 알람이 NaN을 다루는 방식과 같다 — 비교가 전부 거짓).
///
/// 이 모델은 계산 참고값이다. 산소 독성이 생길지 여부를 판정하거나 예측하지 않는다.
nonisolated enum OxygenToxicity {

    // MARK: - NOAA 1회 노출 한계

    struct LimitPoint: Equatable {
        let ppO2: Double      // bar
        let minutes: Double   // 1회 노출 최대 시간(분)
    }

    /// NOAA Diving Manual 'NOAA Oxygen Exposure Limits' — single exposure 열. 값을 '조정'하지 말 것(테스트가 고정한다).
    static let noaaSingleExposureLimits: [LimitPoint] = [
        LimitPoint(ppO2: 0.60, minutes: 720),
        LimitPoint(ppO2: 0.70, minutes: 570),
        LimitPoint(ppO2: 0.80, minutes: 450),
        LimitPoint(ppO2: 0.90, minutes: 360),
        LimitPoint(ppO2: 1.00, minutes: 300),
        LimitPoint(ppO2: 1.10, minutes: 240),
        LimitPoint(ppO2: 1.20, minutes: 210),
        LimitPoint(ppO2: 1.25, minutes: 195),
        LimitPoint(ppO2: 1.30, minutes: 180),
        LimitPoint(ppO2: 1.35, minutes: 165),
        LimitPoint(ppO2: 1.40, minutes: 150),
        LimitPoint(ppO2: 1.45, minutes: 135),
        LimitPoint(ppO2: 1.50, minutes: 120),
        LimitPoint(ppO2: 1.55, minutes: 83),
        LimitPoint(ppO2: 1.60, minutes: 45),
    ]

    /// OTU 문턱(bar) — 이 값 미만은 OTU를 더하지 않는다(식이 0.5에서 정확히 0이다).
    static let otuThresholdBar: Double = 0.5

    /// CNS 표의 범위(bar). 아래는 CNS 0, 위는 1.6 bar 줄에서 멈춘다(외삽하지 않는다) — 머리말 참조.
    static let cnsTableLowerBoundBar: Double = 0.6
    static let cnsTableUpperBoundBar: Double = 1.6

    /// CNS 수면 배출 반감기(분) — 다이브 사이에만 적용한다. **모델링 가정**(머리말).
    static let cnsHalfLifeMinutes: Double = 90

    /// OTU 식의 지수(REPEX / NOAA Diving Manual). 0.83 — 5/6이 아니다(오너 결정 2026-09-27 §3).
    static let otuExponent: Double = 0.83

    /// 마지막 다이브 종료 후 이만큼 지나면 잔류 CNS를 0으로 본다(반감기 16회 — 이미 0.002 % 미만이다).
    static let cnsResetAfterSeconds: TimeInterval = 24 * 3600

    /// 일일 OTU 합계 창.
    static let dailyOTUWindowSeconds: TimeInterval = 24 * 3600

    /// 알람 임계(%): 주의(caution)와 치명(critical).
    ///   · 80 % — **DiveCore의 보수적 사전 경고 임계**다(오너 결정 2026-09-27 §3). 산소 독성이 생기는 생리학적 경계가 아니다 —
    ///     NOAA 표에는 80 %라는 선이 없다. 100 %에 닿기 전에 여유를 두려고 이 앱이 정한 값이다.
    ///   · 100 % — NOAA 1회 노출 한계에 닿은 점. 워치는 이 점부터 다이브 끝까지 치명으로 표시한다.
    static let cnsCautionPercent: Double = 80
    static let cnsCriticalPercent: Double = 100

    /// ppO₂가 CNS 모델 범위 밖(1.6 bar 초과)인가 — 이 구간의 CNS는 1.6 bar 줄의 속도로만 누적한 하한이다.
    static func isOutsideCNSModel(ppO2: Double) -> Bool {
        ppO2.isFinite && ppO2 > cnsTableUpperBoundBar
    }

    /// CNS 누적에 쓰는 한계(분). ppO₂ < 0.6 bar(또는 유한하지 않음)면 nil — CNS를 더하지 않는다.
    ///   1.6 bar 초과는 1.6 bar 줄의 45분이다(외삽하지 않는다 — 초과 사실은 isOutsideCNSModel이 따로 말한다).
    static func cnsLimitMinutes(ppO2: Double) -> Double? {
        guard ppO2.isFinite, ppO2 >= cnsTableLowerBoundBar else { return nil }
        let table = noaaSingleExposureLimits
        guard let last = table.last else { return nil }
        if ppO2 >= last.ppO2 { return last.minutes }
        for i in 1..<table.count where ppO2 <= table[i].ppO2 {
            let lo = table[i - 1], hi = table[i]
            let t = (ppO2 - lo.ppO2) / (hi.ppO2 - lo.ppO2)
            return lo.minutes + t * (hi.minutes - lo.minutes)
        }
        return last.minutes
    }

    /// 분당 CNS 증가(%/분). ppO₂ < 0.6 bar면 0.
    static func cnsPercentPerMinute(ppO2: Double) -> Double {
        guard let limit = cnsLimitMinutes(ppO2: ppO2) else { return 0 }
        return 100 / limit
    }

    /// `seconds` 동안 `ppO2`에 노출됐을 때의 CNS 증가(%). 초 단위로 적산한다.
    static func cnsIncrement(ppO2: Double, seconds: Double) -> Double {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return cnsPercentPerMinute(ppO2: ppO2) * seconds / 60
    }

    /// 분당 OTU. ppO₂ < 0.5 bar(또는 유한하지 않음)면 0, 0.5 bar에서 정확히 0.
    static func otuPerMinute(ppO2: Double) -> Double {
        guard ppO2.isFinite, ppO2 >= otuThresholdBar else { return 0 }
        return pow((ppO2 - otuThresholdBar) / otuThresholdBar, otuExponent)
    }

    /// `seconds` 동안의 OTU 증가.
    static func otuIncrement(ppO2: Double, seconds: Double) -> Double {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return otuPerMinute(ppO2: ppO2) * seconds / 60
    }

    /// 수면 휴식 `seconds` 뒤의 잔류 CNS(%) — 반감기 90분(모델링 가정).
    ///   · 경과가 0 이하이거나 유한하지 않으면(시계 역행) 배출 크레딧을 주지 않는다.
    ///   · 24시간 이상이면 0(초기화 규칙).
    static func cnsAfterSurfaceInterval(_ cnsPercent: Double, seconds: TimeInterval) -> Double {
        guard cnsPercent.isFinite, cnsPercent > 0 else { return 0 }
        guard seconds.isFinite, seconds > 0 else { return cnsPercent }
        if seconds >= cnsResetAfterSeconds { return 0 }
        return cnsPercent * pow(0.5, seconds / (cnsHalfLifeMinutes * 60))
    }

    // MARK: - 24시간 OTU

    /// 끝난 다이브 하나의 OTU 기록.
    struct OTUEntry: Codable, Equatable {
        var endedAt: Date
        var otu: Double
    }

    /// `now` 기준 최근 24시간 안에 끝난 다이브들의 OTU 합.
    ///   종료 시각이 `now`보다 미래인 기록(시계 역행)도 더한다 — 빠뜨리는 쪽이 비보수다.
    static func dailyOTU(entries: [OTUEntry], now: Date) -> Double {
        entries.reduce(0) { sum, e in
            guard e.otu.isFinite, e.otu > 0 else { return sum }
            return now.timeIntervalSince(e.endedAt) < dailyOTUWindowSeconds ? sum + e.otu : sum
        }
    }

    // MARK: - 프로파일 적산 (아이폰 폴백 계산 · 워치 업데이트 복원)

    struct ProfilePoint: Equatable {
        var seconds: Double   // 다이브 시작 후 경과(초)
        var ppO2: Double      // bar
    }

    struct Exposure: Equatable {
        var cnsPercent: Double
        var otu: Double
        /// 한 구간이라도 ppO₂가 CNS 모델 범위(1.6 bar)를 넘었는가 — 그러면 cnsPercent는 하한이다.
        var exceededModelRange: Bool = false
    }

    /// 시간순 프로파일의 CNS·OTU 적산. 이웃한 두 점 사이 구간은 **두 ppO₂ 중 큰 값**으로 센다(보수 방향).
    ///   시간이 거꾸로 가거나 같은 점은 건너뛴다. 잔류 CNS(이전 다이브 몫)는 포함하지 않는다.
    static func exposure(profile: [ProfilePoint]) -> Exposure {
        var result = Exposure(cnsPercent: 0, otu: 0)
        guard profile.count >= 2 else { return result }
        for i in 1..<profile.count {
            let dt = profile[i].seconds - profile[i - 1].seconds
            guard dt.isFinite, dt > 0 else { continue }
            let p = max(profile[i - 1].ppO2, profile[i].ppO2)
            result.cnsPercent += cnsIncrement(ppO2: p, seconds: dt)
            result.otu += otuIncrement(ppO2: p, seconds: dt)
            if isOutsideCNSModel(ppO2: p) { result.exceededModelRange = true }
        }
        return result
    }
}
