import Foundation

/// 다이빙 관련 단위 변환 — 모든 변환은 이 파일을 통해 수행
/// 정확한 상수값을 보장하고 반올림 오차 누적 방지
enum UnitConversion {
    // MARK: - Locale-aware decimal (cached for the 10Hz in-dive path)
    /// 인다이브 화면(10Hz)에서 쓰는 로케일 인지 소수 포맷. String(format:"%.1f")는 항상 마침표라 콤마 로케일
    ///   (de/fr/es/it/nl/pt-BR/ru/pl/tr)에서 사용자 관례("23,3")와 어긋났다. 구분자만 현재 로케일을 따르게 하고
    ///   자릿수·폭·로직·레이아웃은 불변(불가침 인다이브 화면 — 텍스트/로직 변경만). 포매터는 1회 생성·캐시 →
    ///   매 프레임 할당 0. v1.1.4 (2026-06 언어 정밀).
    private static let decimalFormatters: [NumberFormatter] = (0...3).map { digits in
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.locale = .current
        return f
    }
    static func decimal(_ value: Double, fractionDigits: Int = 1) -> String {
        let d = max(0, min(3, fractionDigits))
        return decimalFormatters[d].string(from: NSNumber(value: value)) ?? String(format: "%.\(d)f", value)
    }

    // MARK: - Depth
    static let metersToFeet: Double = 3.28084
    static let feetToMeters: Double = 0.3048

    static func depthInFeet(fromMeters m: Double) -> Double { m * metersToFeet }
    static func depthInMeters(fromFeet ft: Double) -> Double { ft * feetToMeters }

    /// 사용자 단위 수심 포맷 (저장은 항상 m). 예: "23.3 m" / "76 ft"
    ///
    /// v2.0 (2026-09, 전체 감사): 워치 타깃에는 이 함수가 **아예 없어서** CLAUDE.md의 단위 계약
    ///   ("depth/temperature는 UnitConversion.formatDepth/formatTemp로 렌더한다")을 워치에서는
    ///   강제할 수 없었다 — 그래서 워치 곳곳이 String(format:)으로 직접 찍고 있었다.
    ///   아이폰 사본과 같은 시그니처·같은 동작으로 추가한다(피트는 정수, 미터는 소수 1자리 관례).
    static func formatDepth(_ meters: Double?, unit: DepthUnit, fractionDigits: Int = 1, withSymbol: Bool = true) -> String {
        guard let m = meters else { return "--" }
        let value = unit == .feet ? depthInFeet(fromMeters: m) : m
        let digits = unit == .feet ? 0 : fractionDigits
        let num = decimal(value, fractionDigits: digits)
        return withSymbol ? "\(num) \(unit.symbol)" : num
    }

    /// 수심 수치만 (라벨 분리 표시용)
    static func depthValue(_ meters: Double, unit: DepthUnit) -> Double {
        unit == .feet ? depthInFeet(fromMeters: meters) : meters
    }

    // MARK: - Temperature
    static func celsiusToFahrenheit(_ c: Double) -> Double { c * 9.0 / 5.0 + 32.0 }
    static func fahrenheitToCelsius(_ f: Double) -> Double { (f - 32.0) * 5.0 / 9.0 }

    /// 사용자 단위 온도 포맷 (저장은 항상 °C)
    /// v2.0 (감사): 위와 같은 이유로 워치에도 추가 — 아이폰 사본과 동일.
    static func formatTemp(_ celsius: Double?, unit: TemperatureUnit, fractionDigits: Int = 1) -> String {
        guard let c = celsius else { return "--" }
        let value = unit == .fahrenheit ? celsiusToFahrenheit(c) : c
        return "\(decimal(value, fractionDigits: fractionDigits))\(unit.symbol)"
    }

    // MARK: - Pressure
    static let barToPSI: Double = 14.5038
    static let psiToBar: Double = 0.0689476

    static func pressureInPSI(fromBar bar: Double) -> Double { bar * barToPSI }
    static func pressureInBar(fromPSI psi: Double) -> Double { psi * psiToBar }

    // MARK: - Canonical unit (계산의 단일 기준) · 변환은 표시 단계에서만

    /// 이 앱의 **계산은 전부 하나의 canonical unit** 위에서 돈다. 변환은 화면에 찍기 직전에만 한다.
    ///   · 수심 m · 온도 °C · 압력 bar · 탱크 용량 L · 공기 소모율 L/min(표면 환산) · 시간 s
    /// 저장·WatchConnectivity 동기화·CloudKit 필드도 모두 같은 단위다. 엔진(감압·가스·NoFly)은
    /// 사용자 단위 설정을 **읽지 않는다** — 읽는 순간 같은 다이브가 기기 설정에 따라 다르게 계산된다.
    ///
    /// v2.0.1 (감사 3라운드): 수심·온도에는 formatDepth/formatTemp 가 있었지만 압력·용량·SAC 에는
    ///   상수만 있고 포맷터가 없었다. 그래서 호출부 9곳이 "bar"/"L/min" 을 직접 찍었고,
    ///   저장·동기화되는 pressureUnit/volumeUnit 설정은 어디서도 읽히지 않았다.
    ///   사용자 단위 피커는 이번 범위 밖이다(현재 제거돼 있어 사용자가 바꿀 수 없다).
    ///   표시 계층을 먼저 세워 두면, 나중에 피커를 붙일 때 계산 로직을 건드릴 필요가 없다.

    static func pressureValue(_ bar: Double, unit: PressureUnit) -> Double {
        unit == .psi ? pressureInPSI(fromBar: bar) : bar
    }

    /// 압력 표기. 저장은 항상 bar. 예: "200 bar" / "2901 psi"
    static func formatPressure(_ bar: Double?, unit: PressureUnit, withSymbol: Bool = true) -> String {
        guard let bar else { return "--" }
        let text = decimal(pressureValue(bar, unit: unit), fractionDigits: 0)
        return withSymbol ? "\(text) \(unit.rawValue)" : text
    }

    static func volumeValue(_ liters: Double, unit: VolumeUnit) -> Double {
        unit == .cubicFeet ? liters * litersToCubicFeet : liters
    }

    /// 용량·소모율의 **표시 기호**. VolumeUnit.rawValue 를 쓰지 않는 이유가 있다 —
    /// 그 값은 Codable 영속 값이고 cubicFeet 의 rawValue 는 한국어 문자열("제곱 피트")이다.
    /// 영속 포맷을 화면에 그대로 흘리면 로케일과 무관하게 한국어가 뜬다.
    static func volumeSymbol(_ unit: VolumeUnit) -> String {
        unit == .cubicFeet ? "cuft" : "L"
    }

    /// 탱크 용량 표기. 저장은 항상 L. 예: "12 L" / "0.4 cuft"
    static func formatVolume(_ liters: Double?, unit: VolumeUnit, withSymbol: Bool = true) -> String {
        guard let liters else { return "--" }
        let text = decimal(volumeValue(liters, unit: unit), fractionDigits: unit == .cubicFeet ? 1 : 0)
        return withSymbol ? "\(text) \(volumeSymbol(unit))" : text
    }

    /// 표면 환산 공기 소모율. canonical 은 L/min. 예: "17.6 L/min" / "0.62 cuft/min"
    static func formatSAC(_ litersPerMinute: Double?, unit: VolumeUnit) -> String {
        guard let litersPerMinute else { return "--" }
        let text = decimal(volumeValue(litersPerMinute, unit: unit),
                           fractionDigits: unit == .cubicFeet ? 2 : 1)
        return "\(text) \(volumeSymbol(unit))/min"
    }

    // MARK: - Volume
    static let litersToCubicFeet: Double = 0.0353147
    static let cubicFeetToLiters: Double = 28.3168

    // MARK: - Velocity
    static let metersPerSecToFeetPerSec: Double = 3.28084
    static let metersPerMinToFeetPerMin: Double = 3.28084
}

// MARK: - Gas Physics (단일 소스)

/// 호흡 가스 물리 — 최대 운용 수심(MOD) 등.
///
/// v1.1.7 (2026-09 구조 정리): MOD 산식 `(ppO2Max / fO2 - 1) * 10`이 저장소에 4곳
///   (워치 GasSelectionView·WatchOnboardingView, iPhone SettingsView·DivePlannerView) 복제돼 있었고,
///   그중 일부에만 fO2 > 0 가드가 있었다. 산식은 안전 한계를 계산하므로 한 곳에 둔다.
enum GasPhysics {
    /// 최대 운용 수심 (m). fO2가 0 이하면 0을 돌려준다(0으로 나누기 → inf 방지).
    /// - Parameters:
    ///   - fO2: 산소 분율 (0.0~1.0)
    ///   - ppO2Max: 허용 최대 산소 분압 (bar)
    static func maxOperatingDepth(fO2: Double, ppO2Max: Double) -> Double {
        guard fO2 > 0 else { return 0 }
        return (ppO2Max / fO2 - 1.0) * 10.0
    }
}
