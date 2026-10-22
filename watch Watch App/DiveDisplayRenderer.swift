//
//  DiveDisplayRenderer.swift
//  watch Watch App
//
//  다이빙 데이터 스냅샷 + 필드별 렌더링 로직
//  DiveMainView의 tick1s()에서 매초 DiveDisplayData 스냅샷을 빌드하고,
//  DiveDisplayRenderer가 필드별 (label, value, unit, color)를 반환
//

import SwiftUI

// MARK: - Dive Display Data (1Hz Snapshot)

/// 매 1Hz tick마다 빌드하는 경량 데이터 스냅샷
/// DiveMainView @State → DiveDisplayData로 복사, 렌더러에 전달
struct DiveDisplayData {
    var depth: Double = 0.0
    var maxDepth: Double = 0.0
    var avgDepth: Double = 0.0
    var ascentRate: Double = 0.0     // m/s (음수 = 상승)
    var ndl: Int = 99
    var heartRate: Int = 0
    var diveSeconds: Int = 0
    var tempDisplay: Int = 0
    var safetyStopSeconds: Int = 0
    var safetyStopRequired: Bool = false
    var safetyStopCompleted: Bool = false
    var isDiving: Bool = false

    // 고급 데이터 (없으면 nil → "--" 표시)
    var tissueLoad: Double? = nil       // 최대 조직 포화율 (0.0~1.0+)
    var gfLow: Double? = nil            // Gradient Factor Low
    var gfHigh: Double? = nil           // Gradient Factor High

    // 프리다이빙 전용 데이터
    var diveCount: Int? = nil           // 다이빙 횟수 (스쿠버/프리다이빙 공용)
    var surfaceIntervalStart: Date? = nil  // 수면 휴식 시작 시각

    // 수심 단위
    var depthUnit: DepthUnit = .meters
    var temperatureUnit: TemperatureUnit = .celsius
}

// MARK: - Rendered Field Output

/// 단일 필드의 렌더링 결과
struct RenderedField {
    let label: String       // "NDL", "MAX", "TEMP" 등
    let value: String       // "99", "28.5", "--"
    let unit: String        // "M", "°C", "BPM" 등
    let valueColor: Color   // 값 색상
    let borderColor: Color  // 카드 보더 색상 (statsView용)
}

// MARK: - Dive Display Renderer

struct DiveDisplayRenderer {
    let config: WatchDisplayConfig
    let theme: DiveColorTheme
    let data: DiveDisplayData

    /// 필드 타입에 대한 렌더링 결과 반환
    func render(field: DiveDataField) -> RenderedField {
        switch field {
        case .depth:
            return RenderedField(
                label: "DEPTH",
                value: formatDepth(data.depth),
                unit: depthUnitString,
                valueColor: theme.depthColor,
                borderColor: theme.cardBorderPrimary
            )

        case .maxDepth:
            return RenderedField(
                label: "MAX",
                value: formatDepth(data.maxDepth),
                unit: depthUnitString,
                valueColor: theme.maxDepthColor,
                borderColor: theme.cardBorderSecondary
            )

        case .avgDepth:
            return RenderedField(
                label: "AVG",
                value: formatDepth(data.avgDepth),
                unit: depthUnitString,
                valueColor: theme.accentPrimary,
                borderColor: theme.cardBorderPrimary
            )

        case .ndl:
            let ndlColor = theme.ndlColor(for: data.ndl)
            return RenderedField(
                label: "NDL",
                value: data.ndl >= 99 ? "∞" : "\(data.ndl)",
                unit: "min",
                valueColor: ndlColor,
                borderColor: ndlColor.opacity(0.5)
            )

        case .diveTime:
            let mins = data.diveSeconds / 60
            let secs = data.diveSeconds % 60
            return RenderedField(
                label: "TIME",
                value: "\(mins):\(String(format: "%02d", secs))",
                unit: "",
                valueColor: theme.timeColor,
                borderColor: theme.cardBorderPrimary
            )

        case .waterTemp:
            // v3.0: 센서 오류 범위 클램프 (-2~50°C / 28~122°F)
            let clampedC = max(-2, min(50, data.tempDisplay))
            let tempValue: Int
            if data.temperatureUnit == .fahrenheit {
                tempValue = Int(UnitConversion.celsiusToFahrenheit(Double(clampedC)))
            } else {
                tempValue = clampedC
            }
            return RenderedField(
                label: "TEMP",
                value: "\(tempValue)°",
                unit: data.temperatureUnit == .celsius ? "C" : "F",
                valueColor: theme.tempColor,
                borderColor: theme.cardBorderPrimary
            )

        case .ascentRate:
            let ratePerMin = abs(data.ascentRate * 60)   // m/min — 색/임계 판정용(물리 9 m/min)
            let displayRate = data.depthUnit == .feet ? ratePerMin * 3.28084 : ratePerMin
            return RenderedField(
                label: "RATE",
                value: UnitConversion.decimal(displayRate, fractionDigits: 1),   // v1.1.4: 로케일 소수점 구분자
                unit: data.depthUnit == .feet ? "ft/min" : "m/min",
                valueColor: ratePerMin > 9.0 ? theme.ndlDangerColor : theme.ascentColor,
                borderColor: ratePerMin > 9.0 ? theme.cardBorderDanger : theme.cardBorderPrimary
            )

        case .heartRate:
            return RenderedField(
                label: "HR",
                value: data.heartRate > 0 ? "\(data.heartRate)" : "--",
                unit: "bpm",
                valueColor: theme.heartRateColor,
                borderColor: theme.cardBorderDanger
            )

        case .tissueLoad:
            let value: String
            let color: Color
            if let load = data.tissueLoad {
                let percent = min(100, max(0, Int(load * 100)))
                value = "\(percent)"
                if load < 0.5 {
                    color = theme.ndlSafeColor
                } else if load < 0.8 {
                    color = theme.accentWarning
                } else {
                    color = theme.ndlDangerColor
                }
            } else {
                value = "--"
                color = theme.accentPrimary
            }
            return RenderedField(
                label: "TISSUE",
                value: value,
                unit: "%",
                valueColor: color,
                borderColor: theme.cardBorderPrimary
            )

        case .safetyStop:
            let value: String
            let color: Color
            if data.safetyStopCompleted {
                value = "OK"
                color = theme.ndlSafeColor
            } else if data.safetyStopRequired {
                let mins = data.safetyStopSeconds / 60
                let secs = data.safetyStopSeconds % 60
                value = "\(mins):\(String(format: "%02d", secs))"
                color = theme.safetyStopColor
            } else {
                value = "---"
                color = theme.labelTertiary
            }
            return RenderedField(
                label: "SAFETY",
                value: value,
                unit: "",
                valueColor: color,
                borderColor: data.safetyStopRequired ? theme.safetyStopColor.opacity(0.5) : theme.cardBorderGray
            )

        case .gf:
            let value: String
            if let low = data.gfLow, let high = data.gfHigh {
                value = "\(Int(low * 100))/\(Int(high * 100))"
            } else {
                value = "--"
            }
            return RenderedField(
                label: "GF",
                value: value,
                unit: "",
                valueColor: theme.accentPrimary,
                borderColor: theme.cardBorderPrimary
            )

        }
    }

    // MARK: - Helpers

    private var depthUnitString: String {
        data.depthUnit == .meters ? "M" : "FT"
    }

    /// 수심 포맷 정책:
    /// v3.0: 애플 기본 수심앱 수준 0.1m 정밀도
    /// - depth < 0.05m → "0"
    /// - meters: "X.X" (소수점 1자리)
    /// - feet: 정수 표시
    private func formatDepth(_ depth: Double) -> String {
        if data.depthUnit == .feet {
            let feet = UnitConversion.depthInFeet(fromMeters: depth)
            if feet < 0.2 { return "0" }  // ~0.05m in feet
            return String(format: "%.0f", feet)
        }
        if depth < DiveThresholds.uiZeroSnapDepth { return "0" }
        return UnitConversion.decimal(depth, fractionDigits: 1)   // v1.1.4: 로케일 소수점 구분자
    }
}
