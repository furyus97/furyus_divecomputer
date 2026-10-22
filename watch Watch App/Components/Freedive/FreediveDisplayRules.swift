//
//  FreediveDisplayRules.swift
//  watch Watch App
//
//  v2.1 (2026-09-22, 전체 점검 W3): 프리다이브 제어 페이지(FreediveMainScreen)와 계기 페이저
//  (FreediveReferencePager)가 쓰는 **표시 규칙**을 순수 함수로 모은다. 뷰 안의 삼항으로 두면
//  테스트가 값을 직접 확인할 수 없어, 같은 결함이 캡처로만 다시 발견된다.
//
//  폭 예산은 `Audit21W3watchfreediveTests`가 워치 런타임 UIFont로 잰다(em 근사 금지).
//

import Foundation

nonisolated enum FreediveDisplayRules {

    // MARK: - DYN 랩 입력 행 (제어 페이지, 스테퍼 옆 텍스트 열)

    /// 랩 입력 행의 라벨 키와 값.
    nonisolated struct LapRowText: Equatable {
        let labelKey: String
        let value: String
        /// 랩이 입력됐는가 — 값 색(흰색 vs 라벨 회색)을 정한다.
        let isEntered: Bool
    }

    /// v2.1 (2026-09-22, 전체 점검): 스테퍼 옆 텍스트 열은 약 50pt다(185 − 좌우 패딩 10 − 버튼 44×2 −
    ///   카운터 22 − 간격 15). 종전의 `3 x 25m = 75m`(SF Mono 11 bold 88pt)과 `Target 75 m`(75pt)은
    ///   minimumScaleFactor 0.73을 적용해도 들어가지 않아 **모든 로케일에서** `3 x 2…`로 잘렸다 — 기록될
    ///   거리를 확인하는 유일한 줄이 읽히지 않았다. 랩 수는 바로 옆 카운터가, 풀 길이는 설정이 이미
    ///   말하므로 이 열은 **결과 거리만** 적는다(`= 75m`). 랩 입력 전에는 목표 거리를 `/75m` 참고값(회색)으로
    ///   보여준다 — 라벨은 그대로 LAP(아래 리뷰 반영 주석).
    ///   잠긴 행(lockedLapRow)은 버튼이 없어 폭이 충분하므로 기존 등식을 그대로 쓴다.
    static func lapStepperText(laps: Int, poolLength: Int, targetDistance: Int, unitSymbol: String) -> LapRowText {
        if laps > 0 {
            return LapRowText(labelKey: "dyn.lap", value: "= \(laps * poolLength)\(unitSymbol)", isEntered: true)
        }
        // 리뷰 반영(2026-09-22): 라벨은 입력 전에도 LAP이다 — 라벨을 '목표'로 바꾸면 −/+ 버튼이 목표를 고치는 것처럼 읽혔고,
        //   랩을 찾아야 하는 바로 그 상태에서 이 줄이 랩 입력이라는 표시가 사라졌다. 목표 거리는 '/75m' 참고값(회색)으로.
        return LapRowText(labelKey: "dyn.lap", value: "/\(targetDistance)\(unitSymbol)", isEntered: false)
    }

    // MARK: - 수심 종목 휴식 패널 (제어 페이지, 회복 다이얼 오른쪽 열)

    /// 휴식 패널 머리글 키 — 제어 페이지 전용 축약 키(`freedive.control.*`).
    ///   v2.1 (2026-09-22, 전체 점검): 종전의 `freedive.rest.surface`('Oberflächenpause' 123pt 등)는 84pt 열에서
    ///   아이콘을 뺀 약 59pt에 들어가지 않아 14개 중 9개 로케일이 잘렸다. 일반 키는 로그 상세 화면이 계속
    ///   쓰므로 줄이지 않는다(CLAUDE.md: 일반 문구는 전체 길이 유지).
    static func restHeaderKey(isEnough: Bool) -> String {
        isEnough ? "freedive.control.rest_ok" : "freedive.control.resting"
    }

    /// 휴식 값의 라벨 키. 권장 휴식에 못 미치면 값은 **남은 시간(카운트다운)**이다.
    ///   v2.1 (2026-09-22, 전체 점검): 종전에는 남은 시간 아래 'Target/목표'를 적었다. 다이버는 그 숫자를
    ///   휴식 목표로 읽는다 — 0:50을 쉰 다이얼 옆의 'TARGET 1:10'은 70초가 아니라 20초 더 쉬면 된다는
    ///   뜻으로 읽혀, **휴식이 모자라는 쪽으로** 오독된다(같은 순간 히어로는 '0:50/2:00').
    static func restValueLabelKey(isEnough: Bool) -> String {
        isEnough ? "freedive.control.rest_time" : "freedive.control.rest_left"
    }

    /// 직전 잠수(수심 / 시간) 라벨 — `freedive.stat.last_dive`(ru 'Последнее погружение' 124pt)의 제어 페이지용 축약.
    static let lastDiveLabelKey = "freedive.control.last_dive"

    // MARK: - 제어 페이지 헤더

    /// 수심 종목이 **잠수 중**일 때 제어 페이지 헤더의 상태 문구.
    ///   v2.1 (2026-09-22, 전체 점검): 헤더는 시스템 시계를 피해 138pt에서 끊기고, 종목 코드(CWTB 32pt)·
    ///   구분선·신호 아이콘·간격을 빼면 상태 문구에 약 60pt가 남는다. `freedive.status.diving`은 ru
    ///   'Погружение 12'(85pt)·pl·it에서 0.73 축소로도 들어가지 않았다. 잠수 중에는 이 화면 전체가
    ///   수심 계기이고 상태 막대가 잠수 색이므로, 헤더는 번호만 적는다(`#12` — 로케일과 무관하게 20pt).
    ///   계기 페이지의 상태줄(108pt)은 종전 문구를 그대로 쓴다.
    static func depthDivingHeaderText(diveNumber: Int) -> String {
        "#\(diveNumber)"
    }

    // MARK: - STA 심박 페이지

    /// 이번 홀드의 최저 심박. **계열이 비어 있으면 nil**(화면은 `--`).
    ///   v2.1 (2026-09-22, 전체 점검): 종전에는 비어 있을 때 실시간 심박으로 대체해, 첫 홀드 전과 홀드 첫 1초에
    ///   지금 심박이 'LOWEST HR'로 — 측정된 통계인 것처럼 — 찍혔다. 실시간 값은 홀드 페이지의 HR 셀이 말한다.
    static func lowestHeartRate(_ series: [Double]) -> Int? {
        series.min().map { Int($0.rounded()) }
    }

    /// 이번 홀드의 평균 심박. 계열이 비어 있으면 nil.
    static func averageHeartRate(_ series: [Double]) -> Int? {
        guard !series.isEmpty else { return nil }
        return Int((series.reduce(0, +) / Double(series.count)).rounded())
    }

    // MARK: - DYN 거리 게이지

    /// DYN 히어로 거리 게이지의 상한 — **사용자 목표 그대로**(설정 범위 10~300).
    ///   v2.1 (2026-09-22, 전체 점검): 종전의 `max(target, 25)`는 10~20 m/yd 목표를 25로 올려, 목표에 도달해도
    ///   막대가 60%만 찼다 — 페이저 머리 주석('화면이 목표를 지어내면…')이 금지한 바로 그 경우다.
    ///   0 이하(손상된 설정)일 때만 기본 목표로 대신한다.
    static func dynGaugeMax(targetDisplay: Double) -> Double {
        targetDisplay > 0 ? targetDisplay : Double(FreediveSettings().dynTargetDistance)
    }

    // MARK: - 수심 신호

    // 잠수·수동 시도 중 수심 숫자의 상태. lost는 센서 유실 판정(isUnavailable, 위험색), delayed는 마지막 수락 측정이
    // DepthAvailabilityPolicy.staleAfter보다 오래됨(isStale — 숫자는 그대로 두고 주의색, 스쿠버의 SENSOR DELAY와 같은 5 s).
    // 시도 중이 아니면 언제나 live다 — 수면에서 수심이 낡는 것은 정상이다.
    enum DepthSignal: Equatable {
        case live, delayed, lost
    }

    static func depthSignal(isUnavailable: Bool, isStale: Bool, attemptActive: Bool) -> DepthSignal {
        guard attemptActive else { return .live }
        if isUnavailable { return .lost }
        return isStale ? .delayed : .live
    }

    // MARK: - 수심 프로파일 페이지

    // 프로파일 시간축 끝에 적는 초. 샘플은 1 Hz지만 센서 유실 판정 중이나 화면이 어두운 동안에는 틱이 빠질 수 있어
    // 샘플 수만으로는 잠수 시간보다 짧을 수 있다 — 그 페이지의 잠수 시간(elapsed)보다 짧게 적지 않는다.
    // 곡선이 없으면(샘플 2개 미만) 샘플 수로만 적는다.
    static func profileSpanSeconds(sampleCount: Int, elapsed: TimeInterval) -> TimeInterval {
        let bySamples = TimeInterval(max(sampleCount - 1, 0))
        guard sampleCount >= 2, elapsed.isFinite else { return bySamples }
        return max(bySamples, elapsed)
    }
}
