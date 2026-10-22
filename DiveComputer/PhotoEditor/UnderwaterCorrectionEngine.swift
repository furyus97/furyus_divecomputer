//
//  UnderwaterCorrectionEngine.swift
//  DiveComputer
//
//  DiveCore Studio — CoreImage 기반 수중 사진 보정 파이프라인
//  GPU 가속 필터 체인: 색온도 → 채널 보정 → 노출 → 대비/채도 → 디노이즈
//                   → 디헤이즈(dark-channel-prior 가이드) → 클래리티 → 샤프닝
//

#if os(iOS)

import CoreImage
import UIKit

nonisolated final class UnderwaterCorrectionEngine: @unchecked Sendable {
    static let shared = UnderwaterCorrectionEngine()

    /// GPU-backed CIContext (중간 캐시 비활성화로 메모리 절약)
    private let ciContext: CIContext

    private init() {
        ciContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
    }

    // MARK: - Main Pipeline

    /// 8단계 필터 체인 적용 → CIImage 반환
    /// 메모리 안전: CIImage는 레이지 — 실제 렌더는 최종 출력 시에만 발생
    func apply(to source: CIImage, params: PhotoCorrectionParams) -> CIImage {
        var image = source

        // [1] 색온도 (CITemperatureAndTint)
        image = applyTemperature(image, colorTemp: params.colorTemperature, whiteBalance: params.whiteBalance)

        // [2] R/G/B 채널 보정 (CIColorMatrix)
        image = applyColorMatrix(image, red: params.redChannel, green: params.greenChannel, blue: params.blueChannel)

        // [3] 밝기 (CIExposureAdjust)
        image = applyExposure(image, brightness: params.brightness)

        // [4] 대비 + 채도 (CIColorControls)
        image = applyColorControls(image, contrast: params.contrast, saturation: params.saturation)

        // [4.5] AI 디노이즈 (CINoiseReduction)
        image = applyDenoise(image, strength: params.denoiseStrength)

        // [5] 디헤이즈 — v1.1.2 (2026-06): dark-channel-prior 가이드 국소 디헤이즈.
        //   다크채널(min RGB + 국소 최소)로 헤이즈 밀도 맵을 만들어, 헤이즈가 짙은 영역에만
        //   국소대비(veil 제거)·대비/채도 복원을 마스크 블렌딩. 기존 전역 하이라이트/섀도+감마 근사 대체.
        image = applyDehaze(image, dehaze: params.dehaze)

        // [7] 선명도 / Clarity (CIUnsharpMask)
        image = applyClarity(image, clarity: params.clarity)

        // [8] 최종 샤프닝 (CISharpenLuminance)
        image = applySharpen(image, clarity: params.clarity)

        return image
    }

    // MARK: - Stage 1: Temperature & Tint

    private func applyTemperature(_ image: CIImage, colorTemp: Double, whiteBalance: Double) -> CIImage {
        guard colorTemp != 0 || whiteBalance != 0 else { return image }

        // colorTemp: -1.0~1.0 → 3500K~9500K (중간=6500K)
        let kelvin = 6500.0 + colorTemp * 3000.0
        // whiteBalance: -1.0~1.0 → tint -100~+100
        let tint = whiteBalance * 100.0

        guard let filter = CIFilter(name: "CITemperatureAndTint") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: CGFloat(kelvin), y: CGFloat(tint)), forKey: "inputNeutral")
        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
        return filter.outputImage ?? image
    }

    // MARK: - Stage 2: Color Channel Matrix

    private func applyColorMatrix(_ image: CIImage, red: Double, green: Double, blue: Double) -> CIImage {
        guard red != 0 || green != 0 || blue != 0 else { return image }

        guard let filter = CIFilter(name: "CIColorMatrix") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)

        // 채널 부스트 (이전: +1.0/-0.5 → +0.6/-0.3 — 자연스러운 색 복원)
        // Red 복원이 핵심이지만 과도하면 피부톤이 비현실적으로 변함
        let rMul = 1.0 + red * (red > 0 ? 0.6 : 0.3)
        let gMul = 1.0 + green * (green > 0 ? 0.4 : 0.3)
        let bMul = 1.0 + blue * (blue > 0 ? 0.4 : 0.3)

        filter.setValue(CIVector(x: CGFloat(rMul), y: 0, z: 0, w: 0), forKey: "inputRVector")
        filter.setValue(CIVector(x: 0, y: CGFloat(gMul), z: 0, w: 0), forKey: "inputGVector")
        filter.setValue(CIVector(x: 0, y: 0, z: CGFloat(bMul), w: 0), forKey: "inputBVector")
        filter.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        filter.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")

        return filter.outputImage ?? image
    }

    // MARK: - Stage 3: Exposure

    private func applyExposure(_ image: CIImage, brightness: Double) -> CIImage {
        guard brightness != 0 else { return image }

        // brightness: -1.0~1.0 → EV: -1.0~+1.0 (이전: ±2.0 — 과도한 밝기 변경 방지)
        let ev = brightness * 1.0

        guard let filter = CIFilter(name: "CIExposureAdjust") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(ev, forKey: kCIInputEVKey)
        return filter.outputImage ?? image
    }

    // MARK: - Stage 4: Contrast + Saturation

    private func applyColorControls(_ image: CIImage, contrast: Double, saturation: Double) -> CIImage {
        guard contrast != 0 || saturation != 0 else { return image }

        // contrast: -1.0~1.0 → 0.75~1.25 (이전: 0.5~1.5 — 과도한 대비 방지)
        let contrastVal = 1.0 + contrast * 0.25
        // saturation: -1.0~1.0 → 0.70~1.30 (이전: 0.4~1.6 — 과포화 방지, 피부톤 보호)
        let satVal = 1.0 + saturation * 0.30

        guard let filter = CIFilter(name: "CIColorControls") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(contrastVal, forKey: kCIInputContrastKey)
        filter.setValue(satVal, forKey: kCIInputSaturationKey)
        return filter.outputImage ?? image
    }

    // MARK: - Stage 4.5: Denoise (CINoiseReduction)

    /// AI 디노이즈 — 수중 사진 노이즈 제거 (저조도/고ISO 보정)
    /// 노이즈 레벨과 디테일 보존을 동적으로 조절
    private func applyDenoise(_ image: CIImage, strength: Double) -> CIImage {
        guard strength > 0.02 else { return image }

        guard let filter = CIFilter(name: "CINoiseReduction") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        // noiseLevel: 0.0~0.10 (strength 0~1 맵핑)
        filter.setValue(strength * 0.10, forKey: "inputNoiseLevel")
        // sharpness: 디테일 보존 (디노이즈가 강할수록 sharpness 낮춤 → 스무딩)
        filter.setValue(max(0.1, 0.6 - strength * 0.4), forKey: "inputSharpness")
        return filter.outputImage ?? image
    }

    // MARK: - Stage 5: Dehaze (Dark-Channel-Prior guided)

    /// v1.1.2 (2026-06): 물리 기반 가이드 디헤이즈.
    ///   1) 다크채널(min(R,G,B) + 국소 최소 필터) = 수중 veiling-light(헤이즈) 밀도 추정.
    ///   2) 강한 디헤이즈 버전(국소대비 언샵 + 대비/채도 복원) 생성.
    ///   3) 다크채널을 알파 마스크로 변환·dehaze로 스케일 → 헤이즈가 짙은 영역에만 강보정 블렌딩.
    ///   division 없는 마스크 블렌딩이라 GPU만으로 안정(영상 export에도 안전). dehaze 0이면 무동작.
    private func applyDehaze(_ image: CIImage, dehaze: Double) -> CIImage {
        guard dehaze > 0.02 else { return image }

        // [1] 다크채널 — min(R,G,B) 후 국소 최소(morphology)로 veil 밀도 맵
        var dark = image
        if let minComp = CIFilter(name: "CIMinimumComponent") {
            minComp.setValue(image, forKey: kCIInputImageKey)
            dark = minComp.outputImage ?? image
        }
        if let morph = CIFilter(name: "CIMorphologyMinimum") {
            morph.setValue(dark, forKey: kCIInputImageKey)
            morph.setValue(7.0, forKey: kCIInputRadiusKey)
            dark = morph.outputImage ?? dark
        }

        // [2] 강한 디헤이즈 버전 — 큰 radius 언샵(국소대비=veil 제거) + 대비/채도 복원
        var strong = image
        if let unsharp = CIFilter(name: "CIUnsharpMask") {
            unsharp.setValue(image, forKey: kCIInputImageKey)
            unsharp.setValue(25.0, forKey: kCIInputRadiusKey)
            unsharp.setValue(dehaze * 0.9, forKey: kCIInputIntensityKey)
            strong = unsharp.outputImage ?? strong
        }
        if let cc = CIFilter(name: "CIColorControls") {
            cc.setValue(strong, forKey: kCIInputImageKey)
            cc.setValue(1.0 + dehaze * 0.12, forKey: kCIInputContrastKey)    // 디헤이즈 대비 소폭
            cc.setValue(1.0 + dehaze * 0.10, forKey: kCIInputSaturationKey)  // 디헤이즈 탈색 보상
            strong = cc.outputImage ?? strong
        }

        // [3] 다크채널 → 알파 마스크(밝은 veil → 불투명) → dehaze로 알파 스케일
        var mask = dark
        if let m2a = CIFilter(name: "CIMaskToAlpha") {
            m2a.setValue(dark, forKey: kCIInputImageKey)
            mask = m2a.outputImage ?? dark
        }
        if let am = CIFilter(name: "CIColorMatrix") {
            am.setValue(mask, forKey: kCIInputImageKey)
            let s = CGFloat(min(1.0, dehaze * 1.3))   // 알파 *= s (전체 디헤이즈 강도)
            am.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
            am.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
            am.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
            am.setValue(CIVector(x: 0, y: 0, z: 0, w: s), forKey: "inputAVector")
            am.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
            mask = am.outputImage ?? mask
        }

        // [4] 헤이즈 영역에만 강보정 블렌딩 (마스크 알파로 origin↔strong 보간)
        guard let blend = CIFilter(name: "CIBlendWithMask") else { return strong }
        blend.setValue(image, forKey: kCIInputBackgroundImageKey)
        blend.setValue(strong, forKey: kCIInputImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        // 마스크가 원본 extent로 crop되도록 보장
        return (blend.outputImage ?? strong).cropped(to: image.extent)
    }

    // MARK: - Stage 7: Clarity (Unsharp Mask)

    private func applyClarity(_ image: CIImage, clarity: Double) -> CIImage {
        guard clarity > 0.02 else { return image }

        guard let filter = CIFilter(name: "CIUnsharpMask") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        // 로컬 대비 강화 — 미세한 수준만 (이전: radius 20, intensity *1.5)
        // Structure/Clarity 과보정 방지: radius 줄이고 intensity 대폭 감소
        filter.setValue(12.0, forKey: kCIInputRadiusKey)
        filter.setValue(clarity * 0.5, forKey: kCIInputIntensityKey)
        return filter.outputImage ?? image
    }

    // MARK: - Stage 8: Sharpen Luminance

    private func applySharpen(_ image: CIImage, clarity: Double) -> CIImage {
        // clarity가 0.05 이상일 때만 선명화 적용 (이전: 0.1)
        guard clarity > 0.05 else { return image }

        guard let filter = CIFilter(name: "CISharpenLuminance") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        // 선명화 강도 절반 이하 (이전: 0.2~0.5 → 0.05~0.20)
        // 과도한 샤프닝 방지 — 자연스러운 디테일 유지
        let sharpness = 0.05 + clarity * 0.15
        filter.setValue(sharpness, forKey: kCIInputSharpnessKey)
        return filter.outputImage ?? image
    }

    // MARK: - Rendering

    /// CIImage → UIImage 렌더링 (GPU)
    func render(_ ciImage: CIImage) -> UIImage? {
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// UIImage 입력 → 보정 → UIImage 출력 (편의 메서드)
    func process(image: UIImage, params: PhotoCorrectionParams) -> UIImage? {
        guard let ciInput = CIImage(image: image) else { return nil }
        let ciOutput = apply(to: ciInput, params: params)
        return render(ciOutput)
    }

    /// 원본 해상도에서 1회 렌더링 (내보내기용)
    func renderFullResolution(originalImage: UIImage, params: PhotoCorrectionParams) -> UIImage? {
        guard let ciInput = CIImage(image: originalImage) else { return nil }
        let ciOutput = apply(to: ciInput, params: params)
        guard let cgImage = ciContext.createCGImage(ciOutput, from: ciOutput.extent) else { return nil }
        return UIImage(cgImage: cgImage, scale: originalImage.scale, orientation: originalImage.imageOrientation)
    }

    func clearCaches() {
        ciContext.clearCaches()
    }
}
#endif
