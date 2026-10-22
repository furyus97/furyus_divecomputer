//
//  EmergencyNumbers.swift
//  DiveComputer
//
//  v2.0.1 (2026-09, 전체 감사 P2 — 오너 결정으로 지역 기준 전환)
//
//  [결함] 안전 설정의 '지역 긴급 전화'는 `settings.safety_local_emergency_number`를 읽었다.
//    그런데 `.localized`는 NSLocalizedString 순수 래퍼라 **앱 언어**로만 해석된다 — 위치와 무관하다.
//    코드베이스 어디에도 지역 기반 분기가 없었다(Locale.current.region 사용처 0건).
//    그래서 한국어로 쓰는 다이버가 이집트에서 이 행을 탭하면 119를 걸었고, 라벨은 '지역/Local/현지'라고
//    주장했다. 게다가 사용자가 직접 입력한 `profile.emergencyNumber`에는 통화 경로가 아예 없었다.
//
//  [설계] 번호는 `Locale.current.region`에서 유도한다. **모르는 지역이면 번호를 지어내지 않는다** —
//    nil을 돌려주고 화면이 '지역' 주장을 접는다. 안전 인접 표시에서 틀린 확신보다 침묵이 낫다.
//
//  [출처와 한계] 아래 표는 다이빙 목적지 위주로 정리한 것이고 완전하지 않다. 국가별 번호는 바뀔 수
//    있으며, 이 앱은 응급 서비스가 아니다 — 이 값은 '참고 표시 + 다이얼러 프리필'까지이고
//    최종 확인은 사용자 몫이다. 표에 없는 지역은 nil이다(112로 뭉뚱그리지 않는다).
//    ※ 112는 GSM 규격상 많은 지역에서 응급으로 라우팅되지만, 그 사실이 '이 나라의 번호가 112'와
//      같은 말은 아니다. 표시는 사실만 한다.
//

import Foundation

enum EmergencyNumbers {

    /// EU/EEA 및 112를 공식 단일 응급번호로 쓰는 지역.
    private static let oneOneTwo: Set<String> = [
        "AT", "BE", "BG", "CH", "CY", "CZ", "DE", "DK", "EE", "ES", "FI", "FR", "GR", "HR",
        "HU", "IE", "IS", "IT", "LI", "LT", "LU", "LV", "MT", "NL", "NO", "PL", "PT", "RO",
        "SE", "SI", "SK", "TR", "RU", "UA", "IN", "ID", "ZA",
    ]

    /// 지역별 응급번호 — 다이빙 목적지 위주. 없는 지역은 nil(지어내지 않는다).
    private static let byRegion: [String: String] = [
        "KR": "119", "JP": "119", "TW": "119",
        "CN": "120", "HK": "999", "MO": "999",
        "US": "911", "CA": "911", "MX": "911", "PA": "911", "CR": "911", "DO": "911",
        "BR": "192", "AR": "911", "CL": "131", "CO": "123", "EC": "911", "PE": "116",
        "AU": "000", "NZ": "111",
        "GB": "999", "IE": "112",
        "PH": "911", "TH": "191", "MY": "999", "SG": "995", "VN": "115", "KH": "119",
        "MV": "102", "LK": "1990", "BD": "999",
        "AE": "998", "SA": "997", "OM": "9999", "QA": "999", "KW": "112", "BH": "999",
        "EG": "123", "IL": "101", "JO": "911", "MA": "150", "TN": "190",
        "KE": "999", "TZ": "115", "MZ": "119", "SC": "999", "MU": "114",
        "FJ": "911", "PG": "111", "PW": "911", "GU": "911",
    ]

    /// 주어진 지역 코드의 응급번호. 모르면 nil.
    static func number(for regionCode: String?) -> String? {
        guard let raw = regionCode?.uppercased(), !raw.isEmpty else { return nil }
        if let n = byRegion[raw] { return n }
        if oneOneTwo.contains(raw) { return "112" }
        return nil
    }

    /// 현재 기기 지역의 응급번호. 지역을 모르거나 표에 없으면 nil.
    ///
    /// `Locale.current.region`은 사용자가 설정에서 고른 '지역'이다 — 여행 중 자동으로 바뀌지 않는다.
    /// 그래서 이것도 완벽한 '현지' 신호는 아니며, 화면 문구가 그 한계를 넘어서 주장하지 않아야 한다.
    static var current: String? {
        number(for: Locale.current.region?.identifier)
    }

    /// 화면에 함께 보여줄 지역 코드(예: "KR"). 모르면 nil.
    static var currentRegionCode: String? {
        guard let r = Locale.current.region?.identifier, !r.isEmpty else { return nil }
        return r.uppercased()
    }

    /// `tel:` URL에 넣을 다이얼 문자열. 숫자만 남기되 **맨 앞의 `+` 하나는 살린다**.
    ///
    /// v2.0.2 (2026-09 감사): 종전 `number.filter { $0.isNumber }`는 국제 표기의 `+`까지 버렸다.
    ///   이 칸의 대표값인 DAN 24시간 응급선 `+1 (919) 684-9111`이 `19196849111`이 되어,
    ///   한국에서 탭하면 +1로 나가지 않는다. 행 라벨(`emergencyCallLabel`)은 사용자가 쓴 원문을
    ///   그대로 보여주므로 **화면에 보이는 번호와 걸리는 번호가 달랐다**. 표에서 오는 지역 번호는
    ///   전부 `+` 없는 단축번호라 값이 하나도 바뀌지 않는다.
    ///
    /// `*`, `#`, `,`, `;`는 **계속 버린다**(148과 동일, 의도된 범위):
    ///   · `#`은 RFC 3986의 프래그먼트 구분자다. 그대로 실으면 `#` 뒤가 fragment로 잘려
    ///     조용히 다른 번호를 건다 — 제대로 실으려면 `%23` 인코딩이 필요한 별개 변경이다.
    ///   · `;`는 RFC 3966의 파라미터 구분자(`;ext=`)라 '대기'로 해석되지 않는다.
    ///   · `,`(2초 폴즈)와 `;`(대기)는 내선 DTMF 페이로드다. 내선을 어떻게 다룰지는 오너 결정이고,
    ///     지금은 148과 똑같이 숫자가 이어 붙는다(`02-790-0119 ext. 5` → `0279001195`).
    ///     그 값은 EmergencyDialStringTests가 고정해 둔다 — 다음 변경이 의도적이도록.
    ///
    /// 숫자가 하나도 없으면 빈 문자열. 호출부의 `!digits.isEmpty` 가드가 `tel:+`를 막는 유일한 방어선이다.
    static func dialDigits(_ number: String) -> String {
        let digits = number.filter { $0.isNumber }
        guard !digits.isEmpty else { return "" }
        let hasLeadingPlus = number.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("+")
        return hasLeadingPlus ? "+" + digits : digits
    }
}
