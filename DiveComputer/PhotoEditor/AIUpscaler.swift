//
//  AIUpscaler.swift
//  DiveComputer
//
//  DiveCore Studio — CoreML 기반 AI 이미지 업스케일러
//  Real-ESRGAN 4x + Lanczos 폴백 + 타일링 전략
//

#if os(iOS)

import CoreML
import CoreImage
import UIKit
import Combine
import Vision

// MARK: - Upscale Ratio

/// AI 업스케일 배율
enum UpscaleRatio: Int, CaseIterable, Identifiable {
    case x1 = 1
    case x2 = 2
    case x4 = 4

    nonisolated var id: Int { rawValue }
    nonisolated var label: String { "\(rawValue)x" }

    var icon: String {
        switch self {
        case .x1: return "1.circle"
        case .x2: return "2.circle"
        case .x4: return "4.circle"
        }
    }
}

// MARK: - AI Upscaler

/// CoreML 기반 AI 이미지 업스케일러
/// 모델 없을 시 CILanczosScaleTransform 폴백
@MainActor
final class AIUpscaler: ObservableObject {
    static let shared = AIUpscaler()

    nonisolated static let maxSafeOutputPixels = 64_000_000
    nonisolated static let maxSafeOutputDimension: CGFloat = 8_192

    /// nonisolated 메서드에서 재사용하는 CIContext (per-call 생성 방지)
    nonisolated static let sharedNonisolatedContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: false
    ])

    @Published var isProcessing: Bool = false
    @Published var progress: Double = 0.0

    private var model: MLModel?
    private var vnModel: VNCoreMLModel?

    private let ciContext: CIContext

    private init() {
        ciContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
        loadModel()
    }

    // MARK: - Model Loading

    private func loadModel() {
        guard let modelURL = Bundle.main.url(forResource: "RealESRGAN_x4", withExtension: "mlmodelc") else {
            dlog("⚠️ AIUpscaler: RealESRGAN_x4 model not found — using Lanczos fallback")
            return
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            let mlModel = try MLModel(contentsOf: modelURL, configuration: config)
            model = mlModel
            // Vision 래핑 — image-in/image-out SR 모델의 입력 feature 이름/포맷을 Vision이 자동 처리.
            //   (모델별 입력명을 하드코딩하지 않아 일반 RealESRGAN 계열에 호환)
            vnModel = try? VNCoreMLModel(for: mlModel)
            dlog("✅ AIUpscaler: CoreML model loaded (vision=\(vnModel != nil))")
        } catch {
            dlog("❌ AIUpscaler: Model load failed — \(error.localizedDescription)")
        }
    }

    /// CoreML 모델 사용 가능 여부 (Vision 래핑까지 성공해야 ML 경로 사용)
    var isModelAvailable: Bool { model != nil && vnModel != nil }

    // MARK: - Public API

    /// 이미지 업스케일 (비동기)
    /// - Parameters:
    ///   - image: 원본 UIImage
    ///   - ratio: 업스케일 배율 (1x, 2x, 4x)
    /// - Returns: 업스케일된 UIImage (실패 시 nil)
    func upscale(image: UIImage, ratio: UpscaleRatio) async -> UIImage? {
        guard ratio != .x1 else { return image }

        isProcessing = true
        progress = 0.0
        defer {
            isProcessing = false
            progress = 1.0
        }

        // v1.1.2 (2026-06): 모델 있으면 Core ML 초해상 시도 → 실패/무모델 시 Lanczos 폴백.
        //   vnModel은 @MainActor 프로퍼티라 detached 진입 전에 캡처.
        let vn = vnModel
        return await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return nil as UIImage? }
            if let vn = vn, let ml = self.mlUpscale(image: image, vnModel: vn, ratio: ratio) {
                return ml
            }
            return self.lanczosUpscale(image: image, ratio: ratio)
        }.value
    }

    // MARK: - Core ML Super-Resolution

    /// Core ML 초해상(단일 패스, image-in/image-out 모델 가정 — 예 RealESRGAN).
    /// Vision으로 추론해 입력 feature 이름/포맷을 자동 처리하므로 모델별 하드코딩 불필요.
    /// 어떤 단계든 실패하면 nil → 호출부가 Lanczos로 폴백(무모델 시 기본 경로와 동일하게 안전).
    /// 메모리 안전: 매우 큰 입력은 모델 투입 전 상한(maxInputDim)으로 축소 후, 출력에서 목표 배율로 핏.
    /// NOTE(후속): 초대형 이미지의 타일 분할 추론은 모델 입출력 규격 확정 후 추가 — 현재는 단일 패스.
    nonisolated func mlUpscale(image: UIImage, vnModel: VNCoreMLModel, ratio: UpscaleRatio) -> UIImage? {
        autoreleasepool {
            guard let cg = image.cgImage else { return nil }
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            guard w > 0, h > 0 else { return nil }

            // 모델 투입 입력 — 초대형이면 상한으로 축소(메모리/시간 보호)
            let maxInputDim: CGFloat = 1536
            var inputCI = CIImage(cgImage: cg)
            if max(w, h) > maxInputDim {
                let s = Double(maxInputDim / max(w, h))
                inputCI = scaleCI(inputCI, by: s)
            }
            guard let inputCG = AIUpscaler.sharedNonisolatedContext.createCGImage(inputCI, from: inputCI.extent) else { return nil }

            // Vision 추론
            let request = VNCoreMLRequest(model: vnModel)
            request.imageCropAndScaleOption = .scaleFill
            let handler = VNImageRequestHandler(cgImage: inputCG, options: [:])
            guard (try? handler.perform([request])) != nil else { return nil }
            guard let obs = request.results?.first as? VNPixelBufferObservation else { return nil }
            let sr = CIImage(cvPixelBuffer: obs.pixelBuffer)
            guard sr.extent.width > 0 else { return nil }

            // 목표 크기 = 원본 * ratio. SR 출력을 그 크기로 핏(모델 실제 배율과 무관하게 정확한 목표).
            let targetW = w * CGFloat(ratio.rawValue)
            let factor = Double(targetW / sr.extent.width)
            let finalCI = abs(factor - 1.0) < 0.01 ? sr : scaleCI(sr, by: factor)
            guard let outCG = AIUpscaler.sharedNonisolatedContext.createCGImage(finalCI, from: finalCI.extent) else { return nil }
            return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
        }
    }

    /// 임의 배율 Lanczos 스케일(축소/확대 모두 허용) — 내부 헬퍼.
    nonisolated func scaleCI(_ ciImage: CIImage, by scale: Double) -> CIImage {
        guard scale > 0, abs(scale - 1.0) > 0.001 else { return ciImage }
        guard let filter = CIFilter(name: "CILanczosScaleTransform") else { return ciImage }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(1.0, forKey: kCIInputAspectRatioKey)
        return filter.outputImage ?? ciImage
    }

    nonisolated static func safeRatio(
        for imageSize: CGSize,
        requested: UpscaleRatio,
        maxOutputPixels: Int = AIUpscaler.maxSafeOutputPixels,
        maxOutputDimension: CGFloat = AIUpscaler.maxSafeOutputDimension
    ) -> UpscaleRatio {
        guard requested != .x1, imageSize.width > 0, imageSize.height > 0 else { return .x1 }

        let inputPixels = imageSize.width * imageSize.height
        guard inputPixels > 0 else { return .x1 }

        let dimensionScaleLimit = min(maxOutputDimension / imageSize.width, maxOutputDimension / imageSize.height)
        let pixelScaleLimit = sqrt(CGFloat(maxOutputPixels) / inputPixels)
        let allowedScale = min(dimensionScaleLimit, pixelScaleLimit)

        if requested.rawValue <= Int(floor(allowedScale)) {
            return requested
        }
        if allowedScale >= 2.0 {
            return .x2
        }
        return .x1
    }

    func clearCaches() {
        ciContext.clearCaches()
    }

    // MARK: - Lanczos Upscale (고품질 보간)

    /// CILanczosScaleTransform 기반 업스케일
    /// CoreML 모델 없을 때 폴백 + 영상 프레임 업스케일에도 사용
    nonisolated func lanczosUpscale(image: UIImage, ratio: UpscaleRatio) -> UIImage? {
        autoreleasepool {
            guard let ciImage = CIImage(image: image) else { return nil }
            let scale = Double(ratio.rawValue)

            guard let filter = CIFilter(name: "CILanczosScaleTransform") else { return nil }
            filter.setValue(ciImage, forKey: kCIInputImageKey)
            filter.setValue(scale, forKey: kCIInputScaleKey)
            filter.setValue(1.0, forKey: kCIInputAspectRatioKey)

            guard let output = filter.outputImage else { return nil }

            // 업스케일 후 선명도 보정 — Lanczos 특유의 소프트함 보상
            let sharpened: CIImage
            if let sharpenFilter = CIFilter(name: "CISharpenLuminance") {
                sharpenFilter.setValue(output, forKey: kCIInputImageKey)
                sharpenFilter.setValue(0.15, forKey: kCIInputSharpnessKey)
                sharpened = sharpenFilter.outputImage ?? output
            } else {
                sharpened = output
            }

            guard let cgImage = AIUpscaler.sharedNonisolatedContext.createCGImage(sharpened, from: sharpened.extent) else { return nil }
            return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
        }
    }

    /// CIImage 직접 업스케일 (영상 프레임 처리용)
    nonisolated func lanczosUpscale(ciImage: CIImage, scale: Double) -> CIImage? {
        guard scale > 1.0 else { return ciImage }

        guard let filter = CIFilter(name: "CILanczosScaleTransform") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(1.0, forKey: kCIInputAspectRatioKey)
        return filter.outputImage
    }
}

#endif
