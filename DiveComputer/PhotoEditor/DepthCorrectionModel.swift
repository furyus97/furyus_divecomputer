//
//  DepthCorrectionModel.swift
//  DiveComputer
//
//  DiveCore Studio — Beer-Lambert 법칙 기반 수심별 색 보정 모델
//  Red: α=0.44/m, Green: α=0.04/m, Blue: α=0.02/m
//  DiveLog 데이터(수심, 수온, 모드)를 활용한 물리 기반 파라미터 계산
//

import Foundation

struct DepthCorrectionModel {

    // MARK: - 파장별 흡수 계수 (1/meter)

    /// Red (620nm) — 수중에서 가장 빠르게 흡수됨
    static let alphaRed: Double = 0.44
    /// Green (520nm)
    static let alphaGreen: Double = 0.04
    /// Blue (470nm) — 수중에서 가장 멀리 도달
    static let alphaBlue: Double = 0.02

    // MARK: - Beer-Lambert 투과율

    /// Beer-Lambert 법칙: T = exp(-α × depth)
    /// depth 미터에서의 빛 투과율 (0.0~1.0)
    static func transmission(alpha: Double, depth: Double) -> Double {
        exp(-alpha * depth)
    }

    /// Red 채널 투과율
    static func redTransmission(depth: Double) -> Double {
        transmission(alpha: alphaRed, depth: depth)
    }

    /// Green 채널 투과율
    static func greenTransmission(depth: Double) -> Double {
        transmission(alpha: alphaGreen, depth: depth)
    }

    /// Blue 채널 투과율
    static func blueTransmission(depth: Double) -> Double {
        transmission(alpha: alphaBlue, depth: depth)
    }

    // MARK: - 수심 기반 보정 파라미터 계산

    /// DiveLog 데이터를 기반으로 보정 파라미터 계산
    ///
    /// 보정 철학: "자연스럽고 다큐멘터리 느낌의 보정"
    /// - Red 채널 소폭 복원 위주 (물리 기반)
    /// - 대비/채도/선명도는 최소화 (피부톤/피사체 색감 보호)
    /// - EnhancementIntensity가 이 값을 추가로 스케일링함
    ///
    /// - Parameters:
    ///   - avgDepth: 평균 수심 (미터) — "사진 촬영 수심" 추정치
    ///   - waterTempAvg: 평균 수온 (°C, optional)
    ///   - waterType: 수중 환경 타입
    /// - Returns: 계산된 PhotoCorrectionParams
    static func calculate(
        avgDepth: Double,
        waterTempAvg: Double? = nil,
        waterType: WaterType = .tropical
    ) -> PhotoCorrectionParams {
        var params = PhotoCorrectionParams()
        params.correctionMode = .depthBased
        params.waterType = waterType
        params.estimatedDepth = avgDepth

        let depth = max(0, avgDepth)

        // [1] Red 채널 복원 — Beer-Lambert (소폭 적용)
        let redT = redTransmission(depth: depth)
        // 이전: /8.0 → /12.0 — 과도한 red 부스트 방지
        let redBoost = min(0.7, (1.0 / max(redT, 0.01) - 1.0) / 12.0)
        params.redChannel = redBoost

        // [2] Green 채널 — 한류 보정 (미세 조정)
        var greenAdj: Double = 0
        if let temp = waterTempAvg, temp < 18.0 {
            // 이전: *0.02 → *0.01 — 녹색 감소 소폭화
            greenAdj = -min(0.12, (18.0 - temp) * 0.01)
        }
        switch waterType {
        case .coldGreen:
            greenAdj -= 0.06      // 이전: 0.1
        case .murky:
            greenAdj -= 0.03      // 이전: 0.05
        default:
            break
        }
        params.greenChannel = max(-0.5, greenAdj)

        // [3] Blue 채널 — 깊은 수심에서 소폭 블루 감소
        if depth > 15 {
            params.blueChannel = -min(0.15, (depth - 15.0) / 80.0)  // 이전: /50, max 0.3
        }

        // [4] 색온도 — 수심별 미세 warm shift
        // 이전: /40, max 0.6 → /60, max 0.30
        params.colorTemperature = min(0.30, depth / 60.0)

        // [5] 대비 — 최대 ±10% (이전: max 0.4 → 0.10)
        params.contrast = min(0.10, depth / 120.0)

        // [6] 채도 — 최대 ±8% (이전: max 0.3 → 0.08)
        // 피부톤 보호를 위해 최소 수준
        params.saturation = min(0.08, redBoost * 0.12)

        // [7] 디헤이즈 — 미세 적용 (이전: 과도한 HDR 느낌)
        var hazeAmount: Double = min(0.15, depth / 80.0)  // 이전: /40, max 0.5
        switch waterType {
        case .murky: hazeAmount = min(0.25, hazeAmount + 0.12)    // 이전: +0.3
        case .coldGreen: hazeAmount = min(0.20, hazeAmount + 0.06) // 이전: +0.15
        case .tropical: break
        case .temperate: hazeAmount = min(0.18, hazeAmount + 0.02) // 이전: +0.05
        case .deepBlue: hazeAmount = min(0.20, hazeAmount + 0.04)  // 이전: +0.1
        }
        params.dehaze = hazeAmount

        // [8] 선명도 — 최소 적용 (이전: 0.1 base → 0.02 base)
        params.clarity = min(0.10, 0.02 + hazeAmount * 0.08)

        // [9] 밝기 — 수심에 따른 소폭 암부 보정
        let avgBrightness = estimatedBrightness(depth: depth)
        if avgBrightness < 0.30 {
            params.brightness = min(0.20, 0.30 - avgBrightness)  // 이전: max 0.4
        }

        return params
    }

    // MARK: - Helpers

    /// 수심에 따른 추정 밝기 (0.0~1.0)
    /// 대략적 모델: 수심 증가 → 밝기 감소
    static func estimatedBrightness(depth: Double) -> Double {
        // 수면=0.8, 10m=0.55, 20m=0.35, 30m=0.22, 40m+=0.15
        max(0.1, 0.8 * exp(-0.035 * depth))
    }

    /// 수심별 지배 색상 설명 (UI 표시용)
    static func dominantColorDescription(depth: Double) -> String {
        switch depth {
        case ..<5: return "photo.depth.shallow".localized
        case 5..<10: return "photo.depth.red_loss".localized
        case 10..<20: return "photo.depth.orange_loss".localized
        case 20..<30: return "photo.depth.yellow_loss".localized
        default: return "photo.depth.deep_blue".localized
        }
    }

    /// Red 채널 투과율을 퍼센트로 (UI 표시용)
    static func redLossPercentage(depth: Double) -> Int {
        let loss = 1.0 - redTransmission(depth: depth)
        return Int(loss * 100)
    }

    /// v2.1 (2026-09-22, 전체 점검): 연결 카드의 'Red 45% absorbed'는 "Red"가 영어 리터럴이었고 퍼센트도
    ///   로케일을 무시했다(fr "45 %", tr "%45"). 퍼센트는 NumberFormatter로, 문장은 photo.depth.red_absorbed_fmt로.
    static func redLossText(depth: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        formatter.locale = locale
        let fraction = Double(redLossPercentage(depth: depth)) / 100.0
        let percent = formatter.string(from: NSNumber(value: fraction)) ?? "\(redLossPercentage(depth: depth))%"
        return String(format: "photo.depth.red_absorbed_fmt".localized, percent)
    }

    // MARK: - 로그 → 보정 수심

    /// 다이브 로그에서 '사진을 찍은 수심' 추정치(미터).
    ///
    /// v2.1 (2026-09-22, 전체 점검): 수심 보정은 `avgDepth`를 썼는데, 프리다이빙 세션 로그는 설계상
    ///   `avgDepth`를 **항상 0**으로 저장한다(워치 DiveMainView의 두 저장 지점, CLAUDE.md). 그래서 32 m CWT 세션을
    ///   골라도 0 m로 계산돼 보정이 사실상 없고, 카드·배지는 '0 m · 흡수 0% · 색 손실 거의 없음'이라고 말했다
    ///   — 방금 '32 m'로 표시된 목록에서 고른 직후에. 프리다이빙이거나 평균 수심이 기록되지 않은(≤ 0.1 m) 로그는
    ///   최대 수심을 쓴다. 스쿠버 로그는 종전대로 평균 수심이다.
    static func correctionDepth(avgDepth: Double, maxDepth: Double, isFreedive: Bool) -> Double {
        if isFreedive || !(avgDepth > 0.1) {
            return maxDepth.isFinite ? max(0, maxDepth) : 0
        }
        return avgDepth
    }

    static func correctionDepth(for log: DiveLog) -> Double {
        correctionDepth(avgDepth: log.avgDepth, maxDepth: log.maxDepth, isFreedive: log.diveMode == .freedive)
    }
}
