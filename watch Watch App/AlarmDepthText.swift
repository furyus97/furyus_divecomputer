//
//  AlarmDepthText.swift
//  watch Watch App
//
//  v2.1 (2026-09-22, 단위 점검 — 오너 요청 "m와 ft가 실제로도 변환되는지") — 알람·안내 문구 안의 수심 값.
//
//  계산된 수치(수심·정지 수심·상승 속도·수온)는 전부 표시 직전에 변환되고 있었다. 빠진 것은 **번역 문자열에 글자로
//  박힌 미터 값**이다 — 코드 검색으로는 안 보이고(숫자가 .strings 안에 있다), 미터 화면만 보면 멀쩡하다:
//   · `alarm.safety_stop_return_fmt`  "RETURN TO 5M 2:10"   — 피트 사용자는 수심이 "23 ft"인데 배너는 5M를 말한다.
//     미니멀 레이아웃에서는 정지가 일시중지된 동안 하단 카드(16ft로 변환됨)가 사라져, 이 배너가 **유일한 지시**다.
//   · `alarm.depth_sensor_limit(_near)` "NEAR 40M GAUGE LIMIT" — 테크니컬 칩은 v1.1.7에서 "131FT ASCEND↑"(2.2 통합 w2부터 "131FT SHALLOWER")로 고쳐졌는데
//     미니멀 상단 배너는 같은 수정에서 빠졌다.
//   · `toast.healthkit_required_scuba` "…beyond 6 m", `onboarding.howto.start_desc` "…past 1.2 m" — 같은 한계를 말하는
//     이웃 토스트(`toast.workout_unavailable_depth_fmt`)는 이미 %@였다.
//  이제 다섯 문자열 모두 %@를 받고, 값은 아래 함수가 사용자 단위로 만든다. 임계 자체는 미터 상수 그대로다(비교·알람 불변).
//
//  엔진 규칙(`AlarmRule.message`)은 앱이 뜰 때 한 번 만들어지는 상수라, 거기서 단위를 굳히면 설정을 바꾼 뒤에도 옛 단위가
//  남는다. 그래서 수심 한계 문구는 **알람이 활성화되는 순간**에 채운다(`resolve`).
//

import Foundation

enum AlarmDepthText {

    /// 배너·칩용 대문자 코드 — "5M" / "16FT". 정수(피트·미터 모두): 계기 코드에 소수는 쓰지 않는다.
    static func token(meters: Double, unit: DepthUnit) -> String {
        let value = unit == .feet ? UnitConversion.depthInFeet(fromMeters: meters) : meters
        return "\(Int(value.rounded()))\(unit.symbol.uppercased())"
    }

    /// 문장용 — "6 m" / "20 ft", "1.2 m" / "4 ft"(로케일 구분자, 피트는 정수). UnitConversion.formatDepth 그대로.
    static func phrase(meters: Double, unit: DepthUnit, metricFractionDigits: Int = 0) -> String {
        UnitConversion.formatDepth(meters, unit: unit, fractionDigits: metricFractionDigits)
    }

    /// 활성화 시점에 규칙 문구의 %@를 채운다. 수심 한계 알람만 값을 받는다 — 다른 문구에 String(format:)을 돌리면
    /// 문구 속의 `%`(예: 배터리 20%)가 지정자로 읽힌다.
    static func resolve(_ template: String, type: AlarmType, unit: DepthUnit) -> String {
        guard type == .depthLimit, template.contains("%@") else { return template }
        return String(format: template, token(meters: DiveThresholds.sensorMaxDepthNominal, unit: unit))
    }
}
