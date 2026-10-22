//
//  BatchProcessor.swift
//  DiveComputer
//
//  DiveCore Studio — 배치 사진 처리 엔진
//  다수 사진 일괄 보정 + 업스케일 + 워터마크 적용
//

#if os(iOS)

import Foundation
import UIKit
import Combine
import Photos

// MARK: - Batch Job

/// 배치 처리 작업 단위
struct BatchJob: Identifiable {
    let id: UUID
    var project: PhotoProject
    var status: BatchJobStatus = .queued
    var progress: Double = 0.0
}

/// 배치 작업 상태
enum BatchJobStatus: Equatable {
    case queued
    case processing
    case completed
    case completedWithWarning(String)
    case cancelled
    case failed(String)

    var icon: String {
        switch self {
        case .queued: return "clock"
        case .processing: return "arrow.triangle.2.circlepath"
        case .completed: return "checkmark.circle.fill"
        case .completedWithWarning: return "exclamationmark.circle.fill"
        case .cancelled: return "xmark.circle"
        case .failed: return "xmark.circle.fill"
        }
    }
}

// MARK: - Batch Processor

@MainActor
final class BatchProcessor: ObservableObject {
    static let shared = BatchProcessor()

    nonisolated private static let maxBatchOutputPixels = AIUpscaler.maxSafeOutputPixels
    nonisolated private static let maxBatchOutputDimension = AIUpscaler.maxSafeOutputDimension
    nonisolated private static let maxBatchInputPixels: CGFloat = 24_000_000
    nonisolated private static let maxBatchInputDimension: CGFloat = 6_144

    @Published var jobs: [BatchJob] = []
    @Published var isProcessing: Bool = false
    @Published var overallProgress: Double = 0.0
    @Published var completedCount: Int = 0
    @Published var failedCount: Int = 0
    @Published var lastRunSummary: String?

    private var isCancelled = false

    private init() {}

    /// 프로젝트 목록을 배치 큐에 추가
    func enqueue(projects: [PhotoProject]) {
        let existing = Set(jobs.map(\.id))
        let newJobs = projects
            .filter { !existing.contains($0.id) }
            .map { BatchJob(id: $0.id, project: $0) }
        jobs.append(contentsOf: newJobs)
    }

    /// 배치 처리 시작
    func startProcessing(
        correctionParams: PhotoCorrectionParams,
        correctionMode: CorrectionMode = .auto,
        upscaleRatio: UpscaleRatio = .x1,
        watermarkSettings: WatermarkSettings,
        diveLogLookup: ((UUID) -> DiveLog?)? = nil,
        projectUpdater: ((PhotoProject) -> Void)? = nil,
        projectLookup: ((UUID) -> PhotoProject?)? = nil
    ) async {
        guard !isProcessing else { return }
        isProcessing = true
        isCancelled = false
        let total = jobs.filter { $0.status == .queued }.count
        guard total > 0 else {
            isProcessing = false
            overallProgress = 0
            return
        }
        var completed = 0
        completedCount = 0
        failedCount = 0
        lastRunSummary = nil
        overallProgress = 0

        for index in jobs.indices {
            guard !isCancelled else { break }
            guard jobs[index].status == .queued else { continue }

            jobs[index].status = .processing

            // v2.1 (2026-09-22, 전체 점검 리뷰): 대기열에 넣을 때의 스냅숏이 아니라 **작업을 시작하는 시점의** 저장본을 쓴다.
            //   BatchProcessor.shared는 배치 화면을 떠나도 계속 돌고, 결과는 projectUpdater가 통째로 쓴다 — 대기 중에
            //   편집기에서 저장한 편집이 배치 결과로 되돌려졌다(편집기 → 배치 방향만 병합으로 고쳐져 있었다).
            let project = projectLookup?(jobs[index].project.id) ?? jobs[index].project
            // v2.1 (2026-09-22, 전체 점검): 연결된 다이브 로그를 워터마크에 넘긴다. 종전에는 diveInfo: nil이라
            //   '상세'·'다이브 카드'로 저장해 둔 사진이 배치에서는 'DiveCore' 한 줄로 강등됐다(편집기 내보내기와 다름).
            //   위치명은 WatermarkRenderer가 showLocation(기본 끔)일 때만 굽는다.
            let linkedLog = project.linkedDiveLogID.flatMap { id in diveLogLookup?(id) }
            let diveInfo = linkedLog.map { WatermarkDiveInfo.from($0) }
            let result = await Self.processJob(
                project: project,
                correctionParams: correctionParams,
                correctionMode: correctionMode,
                requestedUpscaleRatio: upscaleRatio,
                watermarkSettings: watermarkSettings,
                diveInfo: diveInfo,
                diveLog: linkedLog,
                shouldCancel: { [weak self] in
                    let weakSelf = self
                    return await MainActor.run { weakSelf?.isCancelled ?? true }
                }
            )

            switch result {
            case .success(let updatedProject, let photosWarning):
                jobs[index].project = updatedProject
                jobs[index].status = photosWarning.map { .completedWithWarning($0) } ?? .completed
                if photosWarning == nil {
                    completedCount += 1
                } else {
                    completedCount += 1
                }
                projectUpdater?(updatedProject)
            case .failure(let message):
                jobs[index].status = .failed(message)
                failedCount += 1
            case .cancelled:
                jobs[index].status = .cancelled
            }

            completed += 1
            overallProgress = Double(completed) / Double(total)
            await MainActor.run {
                UnderwaterCorrectionEngine.shared.clearCaches()
                AIUpscaler.shared.clearCaches()
            }
            await Task.yield()
        }

        if isCancelled {
            for i in jobs.indices where jobs[i].status == .queued || jobs[i].status == .processing {
                jobs[i].status = .cancelled
            }
        }
        // v2.0 (2026-09, 전체 감사): 화면에 그대로 출력되는 문자열인데 하드코딩 영어였다(14개 로케일).
        lastRunSummary = String(format: "batch.summary_fmt".localized, completedCount, failedCount)
        isProcessing = false
    }

    /// 처리 취소
    func cancel() {
        isCancelled = true
    }

    /// 완료된 작업 제거
    func clearCompleted() {
        jobs.removeAll {
            if case .completed = $0.status { return true }
            if case .completedWithWarning = $0.status { return true }
            return false
        }
    }

    /// 전체 큐 초기화
    func clearAll() {
        guard !isProcessing else { return }
        jobs.removeAll()
        overallProgress = 0.0
        completedCount = 0
        failedCount = 0
        lastRunSummary = nil
    }

    private enum JobProcessingResult {
        case success(PhotoProject, photosWarning: String?)
        case failure(String)
        case cancelled
    }

    private nonisolated static func processJob(
        project: PhotoProject,
        correctionParams: PhotoCorrectionParams,
        correctionMode: CorrectionMode,
        requestedUpscaleRatio: UpscaleRatio,
        watermarkSettings: WatermarkSettings,
        diveInfo: WatermarkDiveInfo?,
        diveLog: DiveLog?,
        shouldCancel: @escaping @Sendable () async -> Bool
    ) async -> JobProcessingResult {
        let storage = PhotoStorageManager.shared
        let engine = UnderwaterCorrectionEngine.shared
        let analyzer = UnderwaterAnalyzer.shared

        if await shouldCancel() {
            return .cancelled
        }

        let sourcePixelSize = storage.imagePixelSize(filename: project.originalImageID)
        let decodeMaxDimension = sourcePixelSize.map {
            calculateSafeDecodeMaxDimension(
                originalSize: $0,
                requestedRatio: requestedUpscaleRatio
            )
        }

        guard let image = autoreleasepool(invoking: {
            storage.loadOriginalForProcessing(
                filename: project.originalImageID,
                maxDimension: decodeMaxDimension
            )
        }) else {
            return .failure("batch.err.load_original".localized)
        }

        if await shouldCancel() {
            return .cancelled
        }

        let autoParams: PhotoCorrectionParams? = correctionMode == .auto
            ? autoreleasepool(invoking: {
                let analysis = analyzer.analyzeDetailed(image: image)
                return analyzer.generateAutoParams(from: analysis)
            })
            : nil
        // v1.1.4 (2026-07 실기기 피드백): 배치 Manual = 각 프로젝트에 '저장된' 수동 보정값 적용.
        //   기존엔 전역 기본값 PhotoCorrectionParams()가 넘어와 사실상 무보정이었다(사용자 오해).
        // v2.1 (2026-09-22, 전체 점검): Auto도 프로젝트가 고른 보정 강도·수중환경 선택을 이어받는다(batchParams).
        let paramsToApply = batchParams(mode: correctionMode, project: project,
                                        autoParams: autoParams, fallback: correctionParams)

        if await shouldCancel() {
            return .cancelled
        }

        // v2.1 (2026-09-22, 전체 점검): 편집기 프리뷰·내보내기와 같은 강도 프로파일(profileScaled — '사진·영상 공통
        //   단일 소스')을 적용해 굽는다. 종전에는 원값 그대로 렌더해 Natural 기준 red 0.9가 0.405 대신 0.9(≈2.2배)로,
        //   Manual 대비 +60이 캡 0.10 대신 0.60으로 구워져 배치 결과가 편집기가 약속한 것보다 붉고 거칠었다.
        //   저장되는 correctionParams는 편집기와 같은 규칙으로 '프로파일 적용 전' 값이다.
        guard let corrected = autoreleasepool(invoking: {
            engine.renderFullResolution(originalImage: image, params: paramsToApply.profileScaled())
        }) else {
            return .failure("batch.err.correction".localized)
        }

        let safeRatio = AIUpscaler.safeRatio(
            for: corrected.size,
            requested: requestedUpscaleRatio,
            maxOutputPixels: maxBatchOutputPixels,
            maxOutputDimension: maxBatchOutputDimension
        )

        var finalImage = corrected
        if safeRatio != .x1 {
            if let upscaled = await AIUpscaler.shared.upscale(image: corrected, ratio: safeRatio) {
                finalImage = upscaled
            } else if requestedUpscaleRatio != .x1 {
                finalImage = corrected
            }
        }

        if await shouldCancel() {
            return .cancelled
        }

        // v2.0.1 (감사 3라운드): 배치 토글은 '이번 실행에서 워터마크를 굽는가'만 정한다.
        //   스타일·로고·불투명도는 **각 프로젝트가 저장해 둔 값**에서 온다. 종전에는 화면이
        //   `WatermarkSettings(enabled:)` 기본값(.detailed / showLogo true / opacity 0.6)을 만들어
        //   넘겼고, 그것으로 굽고 그것을 프로젝트에 다시 써 넣었다 — '로고만'으로 저장해 둔 사진과
        //   '워터마크 끄기'로 저장해 둔 사진이 배치 한 번에 전부 기본값으로 덮였다.
        //   correctionParams가 이미 같은 원칙(각 프로젝트 저장값)을 따른다.
        var effectiveWatermark = project.watermarkSettings
        effectiveWatermark.enabled = watermarkSettings.enabled
        if effectiveWatermark.enabled {
            let watermarker = WatermarkRenderer()
            finalImage = autoreleasepool(invoking: {
                watermarker.apply(to: finalImage, settings: effectiveWatermark, diveInfo: diveInfo, log: diveLog)
            })
        }

        if await shouldCancel() {
            return .cancelled
        }

        guard let editedFilename = autoreleasepool(invoking: {
            storage.saveEdited(image: finalImage, id: project.id)
        }) else {
            return .failure("batch.err.save".localized)
        }

        var updatedProject = project
        updatedProject.editedImageID = editedFilename
        updatedProject.correctionParams = paramsToApply
        updatedProject.watermarkSettings = effectiveWatermark
        updatedProject.upscaleRatio = safeRatio.rawValue
        updatedProject.markModified()

        var warningMessages: [String] = []
        if let sourcePixelSize,
           let decodeMaxDimension,
           decodeMaxDimension < max(sourcePixelSize.width, sourcePixelSize.height) * meaningfulDownscaleRatio {
            warningMessages.append(NSLocalizedString("batch.warn.downscaled", comment: ""))
        }
        if safeRatio != requestedUpscaleRatio {
            warningMessages.append(String(format: NSLocalizedString("batch.warn.upscale_reduced", comment: ""), safeRatio.label))
        }

        if let photosSaveWarning = await saveToPhotoLibrary(finalImage) {
            warningMessages.append(photosSaveWarning)
        }
        return .success(updatedProject, photosWarning: warningMessages.isEmpty ? nil : warningMessages.joined(separator: " · "))
    }

    /// 배치가 이 사진에 적용할 보정값(프로파일 적용 전) — 편집기와 같은 규칙.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 배치 Auto는 generateAutoParams 결과를 통째로 썼는데, 그 함수는
    ///   `PhotoCorrectionParams()`에서 시작하므로 보정 강도가 항상 Natural이었다. 그 값을 프로젝트에 되써 넣어,
    ///   다시 열면 사용자가 고른 Balanced/Enhanced가 Natural로 돌아가 있었다(편집기는 v2.0부터 보존한다).
    ///   수중환경을 수동으로 고른 프로젝트는 그 선택도 유지한다(편집기 applyAutoCorrection과 같다).
    nonisolated static func batchParams(
        mode: CorrectionMode,
        project: PhotoProject,
        autoParams: PhotoCorrectionParams?,
        fallback: PhotoCorrectionParams
    ) -> PhotoCorrectionParams {
        switch mode {
        case .auto:
            guard var auto = autoParams else { return fallback }
            let saved = project.correctionParams
            auto.enhancementIntensity = saved.enhancementIntensity
            auto.autoWaterTypeDetection = saved.autoWaterTypeDetection
            if !saved.autoWaterTypeDetection {
                auto.waterType = saved.waterType
            }
            auto.correctionMode = .auto
            return auto
        case .manual:
            return project.correctionParams
        case .depthBased:
            return fallback
        }
    }

    /// 축소를 '알릴 만한가' 판정하는 단일 임계 — 선형 5 % 초과.
    ///
    /// v2.0.1 (감사 3라운드): 종전 판정은 `max(원본변) > decodeMaxDimension + 1`이라 5712 → 5657처럼
    ///   **1 % 축소에서도 참**이었다. 아이폰 15 Pro 이후 기본 24 MP 사진을 x1로 내보내면 거의 항상
    ///   '메모리 보호를 위해 입력이 축소되었습니다'가 뜬다 — 눈에 보이지 않는 차이인데도. 경고가
    ///   상시화되면 진짜 큰 축소(48 MP → 24 MP, 선형 70 %)를 아무도 읽지 않는다.
    ///   편집기 경로도 같은 상수를 쓴다 — 두 경로가 다른 임계를 쓰면 같은 사진이 화면마다 다르게 말한다.
    nonisolated static let meaningfulDownscaleRatio: CGFloat = 0.95

    /// H11: 단일 export 경로(PhotoEditorViewModel)에서도 재사용하므로 internal로 공개.
    nonisolated static func calculateSafeDecodeMaxDimension(
        originalSize: CGSize,
        requestedRatio: UpscaleRatio
    ) -> CGFloat {
        let ratio = CGFloat(max(1, requestedRatio.rawValue))
        let outputBoundDimension = maxBatchOutputDimension / ratio
        let outputBoundPixels = CGFloat(maxBatchOutputPixels) / (ratio * ratio)
        let pixelBound = min(maxBatchInputPixels, outputBoundPixels)

        let originalPixels = max(1, originalSize.width * originalSize.height)
        let pixelScale = sqrt(pixelBound / originalPixels)
        let dimensionBound = min(maxBatchInputDimension, outputBoundDimension)
        let scaledMaxDimension = max(originalSize.width, originalSize.height) * min(1.0, pixelScale)

        return max(1, min(max(originalSize.width, originalSize.height), min(dimensionBound, scaledMaxDimension)))
    }

    private nonisolated static func saveToPhotoLibrary(_ image: UIImage) async -> String? {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            let requested = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard requested == .authorized || requested == .limited else {
                return NSLocalizedString("batch.warn.photos_denied", comment: "")
            }
        } else if status != .authorized && status != .limited {
            return NSLocalizedString("batch.warn.photos_denied", comment: "")
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return nil
        } catch {
            return "batch.warn.photos_export".localized
        }
    }
}

#endif
