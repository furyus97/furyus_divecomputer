//
//  UnderwaterAnalyzer.swift
//  DiveComputer
//
//  DiveCore Studio — AI 자동 수중 사진 분석
//  CoreImage를 사용한 히스토그램 분석 + 색 캐스트 감지 + 수중 환경 판별
//  결과를 PhotoCorrectionParams로 변환하여 자동 보정에 사용
//

#if os(iOS)

import CoreImage
import UIKit

/// 분석 결과 요약
nonisolated struct UnderwaterAnalysisResult {
    var avgR: Double = 0
    var avgG: Double = 0
    var avgB: Double = 0
    var avgBrightness: Double = 0
    var redDeficit: Double = 0
    var greenExcess: Double = 0
    var blueExcess: Double = 0
    var histogramSpread: Double = 0
    var haziness: Double = 0
    var detectedWaterType: WaterType = .tropical
    var isUnderwaterPhoto: Bool = false
}

nonisolated final class UnderwaterAnalyzer {
    nonisolated(unsafe) static let shared = UnderwaterAnalyzer()

    private let ciContext: CIContext

    private init() {
        ciContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
    }

    // MARK: - Main Analysis

    /// 이미지를 분석하고 자동 보정 파라미터를 생성
    func analyze(image: UIImage) -> PhotoCorrectionParams {
        let result = analyzeImage(image)
        return generateAutoParams(from: result)
    }

    /// 이미지 분석 (상세 결과)
    func analyzeDetailed(image: UIImage) -> UnderwaterAnalysisResult {
        return analyzeImage(image)
    }

    // MARK: - Image Analysis Pipeline

    private func analyzeImage(_ image: UIImage) -> UnderwaterAnalysisResult {
        var result = UnderwaterAnalysisResult()

        // 256×256으로 다운샘플 (분석용)
        guard let smallImage = downsample(image, to: 256),
              let ciImage = CIImage(image: smallImage) else {
            return result
        }

        // [1] 조도(illuminant) 추정 — v1.1.2 (2026-06): 전역 1점 평균 대신 3×3 지역 평균의
        //   채널별 median으로 robust 추정. 화면 대부분을 차지하는 큰 피사체/스트로보 핫스팟이
        //   전역 평균을 왜곡해 자동 화이트밸런스를 망치던 문제를 완화(Shades-of-Gray 근사).
        let avgColor = estimateIlluminantRegional(from: ciImage)
        result.avgR = avgColor.r
        result.avgG = avgColor.g
        result.avgB = avgColor.b
        result.avgBrightness = (avgColor.r + avgColor.g + avgColor.b) / 3.0

        // [2] 채널 불균형 계산
        result.redDeficit = max(0, (result.avgG + result.avgB) / 2.0 - result.avgR)
        result.greenExcess = max(0, result.avgG - (result.avgR + result.avgB) / 2.0)
        result.blueExcess = max(0, result.avgB - (result.avgR + result.avgG) / 2.0)

        // [3] 히스토그램 분포 분석
        result.histogramSpread = analyzeHistogramSpread(ciImage: ciImage)

        // [4] 헤이즈 추정 (낮은 대비 + 높은 밝기 = 탁함)
        result.haziness = estimateHaziness(brightness: result.avgBrightness, spread: result.histogramSpread)

        // [5] 수중 환경 분류
        result.detectedWaterType = classifyWaterType(result: result)

        // [6] 수중 사진 판별
        result.isUnderwaterPhoto = detectUnderwater(result: result)

        return result
    }

    // MARK: - Average Color Extraction

    private struct RGBColor {
        var r: Double
        var g: Double
        var b: Double
    }

    /// 지역 조도 추정 — 3×3 그리드 각 영역의 평균색을 구해 채널별 median으로 결합.
    /// 단일 전역 평균보다 큰 단색 피사체/핫스팟에 강건(robust gray-world).
    private func estimateIlluminantRegional(from ciImage: CIImage) -> RGBColor {
        let extent = ciImage.extent
        guard extent.width >= 6, extent.height >= 6 else {
            return extractAverageColor(from: ciImage)
        }
        let cols = 3, rows = 3
        let cw = extent.width / CGFloat(cols)
        let ch = extent.height / CGFloat(rows)
        var rs: [Double] = [], gs: [Double] = [], bs: [Double] = []
        for i in 0..<cols {
            for j in 0..<rows {
                let rect = CGRect(x: extent.origin.x + CGFloat(i) * cw,
                                  y: extent.origin.y + CGFloat(j) * ch,
                                  width: cw, height: ch)
                let c = extractAverageColor(from: ciImage, extent: rect)
                rs.append(c.r); gs.append(c.g); bs.append(c.b)
            }
        }
        func median(_ a: [Double]) -> Double {
            let s = a.sorted(); let n = s.count
            guard n > 0 else { return 0.5 }
            return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2.0
        }
        return RGBColor(r: median(rs), g: median(gs), b: median(bs))
    }

    private func extractAverageColor(from ciImage: CIImage, extent customExtent: CGRect? = nil) -> RGBColor {
        let extent = customExtent ?? ciImage.extent
        guard let filter = CIFilter(name: "CIAreaAverage") else {
            return RGBColor(r: 0.5, g: 0.5, b: 0.5)
        }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")

        guard let outputImage = filter.outputImage else {
            return RGBColor(r: 0.5, g: 0.5, b: 0.5)
        }

        // 1x1 픽셀에서 RGBA 추출
        var pixel = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            outputImage,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        return RGBColor(
            r: Double(pixel[0]) / 255.0,
            g: Double(pixel[1]) / 255.0,
            b: Double(pixel[2]) / 255.0
        )
    }

    // MARK: - Histogram Analysis

    private func analyzeHistogramSpread(ciImage: CIImage) -> Double {
        let extent = ciImage.extent
        guard let filter = CIFilter(name: "CIAreaHistogram") else { return 0.5 }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")
        filter.setValue(64, forKey: "inputCount") // 64-bin histogram
        filter.setValue(1.0, forKey: "inputScale")

        guard let outputImage = filter.outputImage else { return 0.5 }

        // 64×1 히스토그램 이미지에서 데이터 추출 (Float32 — CIAreaHistogram 출력은 부동소수점)
        var histData = [Float32](repeating: 0, count: 64 * 4) // RGBA × 64bins
        ciContext.render(
            outputImage,
            toBitmap: &histData,
            rowBytes: 64 * 4 * MemoryLayout<Float32>.size,
            bounds: CGRect(x: 0, y: 0, width: 64, height: 1),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        // 루미넌스 히스토그램 → 표준편차 (spread) 계산
        var lumValues: [Double] = []
        for i in 0..<64 {
            let r = Double(histData[i * 4])
            let g = Double(histData[i * 4 + 1])
            let b = Double(histData[i * 4 + 2])
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            lumValues.append(lum)
        }

        let mean = lumValues.reduce(0, +) / Double(lumValues.count)
        let variance = lumValues.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(lumValues.count)
        let stddev = sqrt(variance)

        // 정규화: 0.0(매우 좁은 분포/탁함) ~ 1.0(넓은 분포/선명)
        return min(1.0, stddev * 5.0)
    }

    // MARK: - Haziness Estimation

    private func estimateHaziness(brightness: Double, spread: Double) -> Double {
        // 밝기가 높고 히스토그램이 좁으면 → 탁함
        let brightnessFactor = brightness > 0.5 ? (brightness - 0.5) * 0.5 : 0
        let contrastFactor = max(0, 1.0 - spread)
        return min(1.0, brightnessFactor + contrastFactor * 0.7)
    }

    // MARK: - Water Type Classification

    private func classifyWaterType(result: UnderwaterAnalysisResult) -> WaterType {
        if result.greenExcess > 0.08 {
            return .coldGreen     // 녹조 우세
        } else if result.blueExcess > 0.1 && result.redDeficit > 0.15 {
            return .deepBlue      // 심해 청색
        } else if result.haziness > 0.5 {
            return .murky          // 탁한 물
        } else if result.redDeficit < 0.05 && result.avgBrightness > 0.4 {
            return .tropical       // 열대 맑은 물
        } else {
            return .temperate      // 온대
        }
    }

    // MARK: - Underwater Detection

    private func detectUnderwater(result: UnderwaterAnalysisResult) -> Bool {
        // 수중 사진 특징: red 부족 + blue/green 우세 + 낮은 채도
        let isRedDeficient = result.redDeficit > 0.04
        let isBlueGreenDominant = result.avgB > result.avgR || result.avgG > result.avgR
        let isBluish = result.blueExcess > 0.02 || result.greenExcess > 0.02
        return (isRedDeficient && isBlueGreenDominant) || (isBluish && isRedDeficient)
    }

    // MARK: - Auto Parameter Generation

    /// 분석 결과로부터 자동 보정 파라미터 생성 (ViewModel에서 직접 호출 가능)
    ///
    /// 보정 철학: "원래 이랬던 것처럼 자연스럽다"
    /// - 다큐멘터리 느낌의 자연 보정 — SNS 필터 스타일 아님
    /// - Red 채널 소폭 복원 위주, 대비/채도/선명도는 최소화
    /// - EnhancementIntensity가 이 값을 추가로 스케일링함
    func generateAutoParams(from result: UnderwaterAnalysisResult) -> PhotoCorrectionParams {
        var params = PhotoCorrectionParams()
        params.correctionMode = .auto
        params.waterType = result.detectedWaterType

        // v1.1.2 (2026-06): gray-world 채널 게인 기반 화이트밸런스 — redDeficit 휴리스틱 대신
        //   추정 조도(robust 지역 median)를 중성 회색으로 매핑하는 게인을 구해 엔진 채널 배수로
        //   역매핑한다. 수중에서 가장 손실되는 Red를 복원하고 과한 Green/Blue를 정확히 상쇄.
        //   채널 매트릭스가 1차 WB를 담당하고 colorTemperature는 약한 보조 워밍만(이중 보정 방지).
        let rA = max(0.02, result.avgR)
        let gA = max(0.02, result.avgG)
        let bA = max(0.02, result.avgB)
        let grayTarget = (rA + gA + bA) / 3.0
        let redGain = min(2.0, max(1.0, grayTarget / rA))   // Red는 항상 보강 방향(수중 손실 복원)
        let greenGain = min(1.3, max(0.7, grayTarget / gA))
        let blueGain = min(1.3, max(0.6, grayTarget / bA))

        // 엔진 배수 역매핑: rMul = 1 + red*(red>0 ? 0.6 : 0.3); g/b 양수 0.4 / 음수 0.3
        params.redChannel = min(0.9, (redGain - 1.0) / 0.6)
        params.greenChannel = greenGain >= 1.0
            ? min(0.30, (greenGain - 1.0) / 0.4)
            : max(-0.40, (greenGain - 1.0) / 0.3)
        params.blueChannel = blueGain >= 1.0
            ? min(0.30, (blueGain - 1.0) / 0.4)
            : max(-0.50, (blueGain - 1.0) / 0.3)

        // 색온도 — 파랑 우세일수록 약한 warm shift(보조). 채널 매트릭스가 주 WB라 소폭만.
        params.colorTemperature = min(0.15, result.blueExcess * 0.5)

        // 대비 — 최대 ±10% (이전: max 0.5 → 0.10)
        // 히스토그램이 매우 좁은 경우에만 소폭 보정
        params.contrast = min(0.10, (1.0 - result.histogramSpread) * 0.15)

        // 채도 — 최대 ±8% (이전: max 0.4 → 0.08)
        // 피부톤/피사체 색감 보호를 위해 최소화
        params.saturation = min(0.08, result.redDeficit * 0.15)

        // 디헤이즈 — 최소 적용 (이전: max 0.7 → 0.20)
        // HDR 느낌 방지, 하이라이트 과복원 금지
        params.dehaze = min(0.20, result.haziness * 0.3)

        // 선명도 / Clarity — 최소화 (이전: 0.15 base → 0.03 base)
        // Structure 과보정 방지
        params.clarity = min(0.10, 0.03 + result.haziness * 0.08)

        // 밝기 (어두우면 소폭 보정)
        if result.avgBrightness < 0.30 {
            params.brightness = min(0.20, 0.30 - result.avgBrightness)
        }

        return params
    }

    // MARK: - Helpers

    private func downsample(_ image: UIImage, to maxSize: CGFloat) -> UIImage? {
        let size = image.size
        let scale: CGFloat
        if size.width > size.height {
            scale = maxSize / size.width
        } else {
            scale = maxSize / size.height
        }
        if scale >= 1.0 { return image }
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
#endif
