//
//  VideoEditorViewModel.swift
//  DiveComputer
//
//  DiveCore Studio — 영상 편집기 상태 관리
//  프리뷰 렌더링 + 파라미터 관리 + 내보내기 제어
//

#if os(iOS)

import SwiftUI
import AVFoundation
import Combine
import Photos

@MainActor
final class VideoEditorViewModel: ObservableObject {
    // MARK: - Published State

    @Published var project: VideoProject
    @Published var params: PhotoCorrectionParams {
        didSet {
            project.correctionParams = params
            schedulePreviewRender()
        }
    }
    @Published var watermarkSettings: WatermarkSettings {
        didSet {
            project.watermarkSettings = watermarkSettings
            schedulePreviewRender()
        }
    }

    @Published var previewImage: UIImage?
    @Published var isRenderingPreview: Bool = false
    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0.0
    @Published var exportError: String?
    @Published var exportSuccess: Bool = false
    /// v2.1 (2026-09-22, 전체 점검): 사진 보관함 저장까지 성공했는가. 종전에는 저장을 시도하기 **전에**
    ///   exportSuccess를 세워, 권한이 없어 저장에 실패해도 초록 '내보내기 완료 — 사진 앱에 저장됨'이 경고와 나란히 떴다.
    @Published var exportSavedToPhotos: Bool = false
    // v1.1.2 (2026-06 audit P2): Photos 라이브러리 저장 실패는 비치명(처리 영상은 이미 프로젝트에 저장됨).
    //   exportError로 올리면 success(녹색)+error(빨강)가 동시에 떠 모순 → 별도 경고로 분리.
    @Published var photosSaveWarning: String?
    /// v2.1 (2026-09-22, 전체 점검): 다른 편집기 인스턴스가 시작한 **같은 프로젝트의** 내보내기를 이 화면이 따라가는 중.
    ///   내보내기 중 뒤로 갔다가 같은 영상을 다시 열면, 새 화면은 진행 중인 내보내기를 전혀 모른 채 Export 버튼만 보였다.
    @Published private(set) var isFollowingExternalExport: Bool = false

    /// AI 분석 결과 (자동 모드에서 사용 — PhotoEditor와 동일 패턴)
    @Published var analysisResult: UnderwaterAnalysisResult?

    @Published var previewTime: Double = 0.0 {
        didSet { schedulePreviewRender() }
    }

    // MARK: - Video Playback State

    @Published var showVideoPlayer: Bool = false
    @Published var playerURL: URL?

    // MARK: - Private

    private let processingEngine = VideoProcessingEngine.shared
    private let analyzer = UnderwaterAnalyzer.shared
    private var previewDebounceTask: Task<Void, Never>?

    /// 프리뷰 generation 토큰 — Task 취소로 못 막는 in-flight previewFrame await 레이스 방지
    /// (워치 deco 엔진 decoGeneration 패턴과 동일)
    private var previewGeneration: Int = 0
    private weak var viewModel: iPhoneDiveViewModel?

    /// v2.1: 내보내는 동안 화면 자동 잠금 해제 + 백그라운드 진입 시 정직한 중단(VideoExportKeepAlive 참고).
    private let keepAlive = VideoExportKeepAlive()
    private var backgroundedDuringExport = false
    /// 따라가던 외부 내보내기를 이 화면에서 취소했는가(결과 문구용).
    private var cancelRequestedWhileFollowing = false

    var videoDuration: Double { project.durationSeconds }

    // MARK: - Init

    init(project: VideoProject, viewModel: iPhoneDiveViewModel) {
        self.project = project
        self.params = project.correctionParams
        // v2.0.1 (감사 3라운드): 영상에서 렌더가 갈리지 않는 스타일이 저장돼 있으면 실제 결과에 맞춘다
        //   (피커에서 사라진 값이 남아 있으면 어느 캡슐도 선택돼 보이지 않는다).
        var initialWatermark = project.watermarkSettings
        if !WatermarkStyle.videoSupported.contains(initialWatermark.style) {
            initialWatermark.style = .minimal
        }
        self.watermarkSettings = initialWatermark
        self.viewModel = viewModel

        // 초기 프리뷰 생성
        schedulePreviewRender()

        // 초기 로드 시 Auto 모드면 자동 보정 실행 (PhotoEditor와 동일 패턴)
        // v2.1 (2026-09-22, 전체 점검): 열 때마다 AI 자동 보정을 다시 돌려, 사용자가 자동 보정 위에서 손본 슬라이더와
        //   Reset이 화면을 열 때마다 자동값으로 되돌아갔고(떠날 때 그 값이 저장돼 영구 손실), 미리보기가 이미 내보낸 영상과
        //   달라졌다. 사진 편집기는 Auto 패널에 슬라이더가 없어 재실행이 결정적이지만, 영상은 8개 슬라이더를 늘 보여 준다.
        //   저장된 값이 곧 이전 자동 보정의 결과이므로 다시 돌리지 않는다(shouldRunAutoCorrectionOnOpen).
        if Self.shouldRunAutoCorrectionOnOpen(params) {
            applyAutoCorrection()
        }

        followExternalExportIfNeeded()
    }

    /// 화면을 열 때 자동 보정을 다시 실행할지 — 저장된 값이 비어 있는 Auto 프로젝트뿐이다.
    nonisolated static func shouldRunAutoCorrectionOnOpen(_ params: PhotoCorrectionParams) -> Bool {
        params.correctionMode == .auto && params.isDefault
    }

    // MARK: - Preview Rendering

    private func schedulePreviewRender() {
        previewDebounceTask?.cancel()
        previewDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 100_000_000)  // 100ms 디바운스
            guard !Task.isCancelled else { return }
            await renderPreview()
        }
    }

    private func renderPreview() async {
        guard let videoURL = VideoStorageManager.shared.originalVideoURL(filename: project.originalVideoURL) else { return }

        isRenderingPreview = true
        defer { isRenderingPreview = false }

        // generation 증가 + 캡처: previewFrame await 중에는 Task 취소가 막지 못하므로,
        //   완료 시점에 더 새로운 렌더가 시작됐는지 확인해 stale 프레임이 최신을 덮어쓰는 것을 방지
        previewGeneration += 1
        let capturedGen = previewGeneration
        let time = CMTime(seconds: previewTime, preferredTimescale: 600)
        let diveInfo = linkedDiveInfo()
        if let preview = await processingEngine.previewFrame(
            from: videoURL,
            at: time,
            params: params.profileScaled(),   // v1.1.2: 영상도 EnhancementIntensity 프로파일 적용(프리뷰=export 일치)
            watermarkSettings: watermarkSettings,
            diveInfo: diveInfo
        ) {
            // stale 프레임 무시: 더 새로운 프리뷰 렌더가 시작됐으면 그 렌더 결과에 맡긴다
            guard capturedGen == previewGeneration else { return }
            previewImage = preview
        }
    }

    // MARK: - Export

    func exportVideo() async {
        guard !isExporting else { return }
        guard let inputURL = VideoStorageManager.shared.originalVideoURL(filename: project.originalVideoURL) else {
            exportError = "video.err.original_missing".localized
            return
        }

        let outputURL = VideoStorageManager.shared.processedVideoURL(for: project.id)
        isExporting = true
        project.processingStatus = .exporting
        // v2.1 (2026-09-22, 전체 점검): 진행 중 상태를 저장소에도 바로 쓴다(병합). 종전에는 화면을 떠날 때의
        //   persistEdits가 이 스냅샷을 통째로 쓰는 방식이라, 다시 연 화면이 그 낡은 사본을 들고 있다가 나중에
        //   완료된 결과(.completed·editedVideoURL)를 덮었다.
        persistMerged { $0.processingStatus = .exporting }
        exportError = nil
        exportSuccess = false
        exportSavedToPhotos = false
        photosSaveWarning = nil

        // v2.1 (2026-09-22, 전체 점검): 화면 자동 잠금 해제 + 백그라운드 진입 시 취소(VideoExportKeepAlive).
        backgroundedDuringExport = false
        keepAlive.begin(onBackground: { [weak self] in
            guard let self else { return }
            self.backgroundedDuringExport = true
            self.processingEngine.cancel()
        })
        defer { keepAlive.end() }

        // progress 바인딩
        let progressTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                exportProgress = processingEngine.progress
            }
        }

        let diveInfo = linkedDiveInfo()
        do {
            try await processingEngine.processVideo(
                inputURL: inputURL,
                outputURL: outputURL,
                params: params.profileScaled(),   // v1.1.2: export도 강도 프로파일 적용(프리뷰와 WYSIWYG)
                targetResolution: project.targetResolution,
                watermarkSettings: watermarkSettings,
                diveInfo: diveInfo,
                projectID: project.id
            )
            project.editedVideoURL = "\(project.id.uuidString)_processed.mp4"
            project.correctionParams = params
            project.watermarkSettings = watermarkSettings
            project.processingStatus = .completed
            project.markModified()
            // v2.1: 통째 대입 → 최신 저장본 위에 이 내보내기가 만든 필드만 얹는다.
            let finished = project
            persistMerged { latest in
                latest.editedVideoURL = finished.editedVideoURL
                latest.correctionParams = finished.correctionParams
                latest.watermarkSettings = finished.watermarkSettings
                latest.processingStatus = .completed
                latest.modifiedDate = finished.modifiedDate
            }

            // 사진 라이브러리에 저장 (권한/실패 반영)
            // v2.1 (2026-09-22, 전체 점검): 성공 표시는 저장 시도 **뒤에** 세운다 — 무엇이 어디에 저장됐는지 한 문장으로.
            if FileManager.default.fileExists(atPath: outputURL.path) {
                if let warning = await saveVideoToPhotoLibrary(outputURL) {
                    // 비치명: export 자체는 성공(success 유지). Photos 저장만 실패 → 경고로 안내.
                    photosSaveWarning = warning
                } else {
                    exportSavedToPhotos = true
                }
            }
            exportSuccess = true
        } catch {
            project.processingStatus = .failed
            exportError = VideoExportMessages.exportErrorMessage(for: error, backgrounded: backgroundedDuringExport)
            if case VideoProcessingError.cancelled = error {
                try? FileManager.default.removeItem(at: outputURL)
            }
            persistMerged { $0.processingStatus = .failed }
        }

        progressTask.cancel()
        isExporting = false
        exportProgress = processingEngine.progress
    }

    func cancelExport() {
        if isFollowingExternalExport { cancelRequestedWhileFollowing = true }
        processingEngine.cancel()
    }

    // MARK: - External Export Follow (v2.1)

    /// 같은 프로젝트의 내보내기가 다른 편집기 인스턴스에서 돌고 있으면 진행률을 따라가고, 끝나면 결과를 받아 온다.
    private func followExternalExportIfNeeded() {
        guard !isExporting,
              processingEngine.isProcessing,
              processingEngine.activeProjectID == project.id else { return }
        isFollowingExternalExport = true
        cancelRequestedWhileFollowing = false
        exportProgress = processingEngine.progress
        Task { [weak self] in
            // 엔진이 멈춘 직후 원래 편집기가 결과를 저장하기 전일 수 있어, 저장본이 .exporting에서 벗어나거나
            // 엔진이 여러 번 연속 쉬고 있을 때까지 짧게 더 본다.
            var idlePolls = 0
            while !Task.isCancelled {
                guard let self else { return }
                let engineOnThisProject = self.processingEngine.isProcessing
                    && self.processingEngine.activeProjectID == self.project.id
                if engineOnThisProject {
                    self.exportProgress = self.processingEngine.progress
                    idlePolls = 0
                } else if self.latestStoredProject().processingStatus != .exporting {
                    break
                } else {
                    idlePolls += 1
                    if idlePolls >= 3 { break }
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            self?.finishFollowingExternalExport()
        }
    }

    private func finishFollowingExternalExport() {
        isFollowingExternalExport = false
        let latest = latestStoredProject()
        project.editedVideoURL = latest.editedVideoURL
        project.processingStatus = latest.processingStatus
        if latest.processingStatus == .failed, cancelRequestedWhileFollowing {
            exportError = "video.err.export_cancelled".localized
        }
        cancelRequestedWhileFollowing = false
    }

    // MARK: - Video Playback

    /// 원본 영상 URL
    var originalVideoURL: URL? {
        VideoStorageManager.shared.originalVideoURL(filename: project.originalVideoURL)
    }

    /// 보정 완료 영상 URL (존재할 때만)
    var exportedVideoURL: URL? {
        guard let edited = project.editedVideoURL else { return nil }
        return VideoStorageManager.shared.processedVideoURL(filename: edited)
    }

    /// 보정 영상 재생
    func playExportedVideo() {
        guard let url = exportedVideoURL else { return }
        playerURL = url
        showVideoPlayer = true
    }

    /// 원본 영상 재생
    func playOriginalVideo() {
        guard let url = originalVideoURL else { return }
        playerURL = url
        showVideoPlayer = true
    }

    // MARK: - Correction Modes

    func applyAutoCorrection() {
        guard let url = originalVideoURL else { return }
        let dur = videoDuration
        // v1.1.2 (2026-06): 단일 대표 프레임 대신 클립 전반 5개 프레임을 샘플·분석하고 파라미터의
        //   median을 취해 robust per-clip 자동 보정. 장면/수심/조명 변화나 비대표 1프레임(수면/흐림)
        //   편향을 제거해 영상 전체에 일관된 색복원을 적용한다.
        let fractions: [Double] = [0.1, 0.3, 0.5, 0.7, 0.9]
        let times: [CMTime] = fractions.map { f in
            CMTime(seconds: max(0.0, min(dur * f, max(0.0, dur - 0.1))), preferredTimescale: 600)
        }
        let analyzer = self.analyzer
        let intensity = self.params.enhancementIntensity   // 사용자 선택 강도 보존(@MainActor에서 캡처)
        Task.detached(priority: .userInitiated) { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            // 4K/8K 풀해상도 디코드 메모리 스파이크 방지 — 분석기는 256px로 다운샘플하므로 1024 cap 충분.
            generator.maximumSize = CGSize(width: 1024, height: 1024)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

            var samples: [PhotoCorrectionParams] = []
            var midResult: UnderwaterAnalysisResult?
            for (idx, t) in times.enumerated() {
                guard let cg = try? await generator.image(at: t).image else { continue }
                let result = analyzer.analyzeDetailed(image: UIImage(cgImage: cg))
                if idx == times.count / 2 { midResult = result }
                samples.append(analyzer.generateAutoParams(from: result))
            }
            guard !samples.isEmpty else { return }

            // 파라미터별 median (robust per-clip)
            func med(_ kp: (PhotoCorrectionParams) -> Double) -> Double {
                let v = samples.map(kp).sorted(); let n = v.count
                return n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2.0
            }
            var auto = PhotoCorrectionParams()
            auto.redChannel = med { $0.redChannel }
            auto.greenChannel = med { $0.greenChannel }
            auto.blueChannel = med { $0.blueChannel }
            auto.colorTemperature = med { $0.colorTemperature }
            auto.contrast = med { $0.contrast }
            auto.saturation = med { $0.saturation }
            auto.dehaze = med { $0.dehaze }
            auto.clarity = med { $0.clarity }
            auto.brightness = med { $0.brightness }
            auto.whiteBalance = med { $0.whiteBalance }
            auto.correctionMode = .auto
            auto.autoWaterTypeDetection = true
            auto.waterType = samples[samples.count / 2].waterType
            auto.enhancementIntensity = intensity
            // 영상은 압축/저조도 노이즈가 두드러져 디노이즈 하한을 사진보다 약간 높게.
            auto.denoiseStrength = max(med { $0.denoiseStrength }, 0.25)
            let finalAuto = auto
            let finalResult = midResult
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let r = finalResult { self.analysisResult = r }
                self.params = finalAuto
            }
        }
    }

    func resetParams() {
        params.reset()
        // v2.1 (2026-09-22, 전체 점검): reset()은 correctionMode를 건드리지 않아 Auto로 남았고, 다음에 열 때 자동 보정이
        //   다시 돌아 Reset이 되돌려졌다. 사진 편집기의 Reset(resetToDefault)과 같이 Manual로 둔다.
        params.correctionMode = .manual
        analysisResult = nil
    }

    func setTargetResolution(_ resolution: VideoResolution) {
        project.targetResolution = resolution
        project.markModified()
        persistEditorFields()
    }

    func persistEdits() {
        project.correctionParams = params
        project.watermarkSettings = watermarkSettings
        project.markModified()
        persistEditorFields()
    }

    // MARK: - Merge-based Persist (v2.1)

    /// v2.1 (2026-09-22, 전체 점검): 이 편집기가 소유한 필드(보정값·워터마크·출력 해상도)만 최신 저장본 위에 얹는다.
    ///   종전 persistEdits/setTargetResolution은 열 때 잡은 스냅샷을 통째로 써서, 내보내기 중에 다시 연 화면이 떠날 때
    ///   `.exporting`·`editedVideoURL == nil`을 되써 넣었다 — Studio 카드는 세션 내내 'Processing' 스피너로 남고,
    ///   내보내기가 끝나 사진 앱에도 들어간 영상의 'Play Corrected'가 사라졌다. 편집본·처리 상태는 내보내기 경로만 쓴다.
    nonisolated static func mergingEditorFields(of editor: VideoProject, onto latest: VideoProject) -> VideoProject {
        var merged = latest
        merged.correctionParams = editor.correctionParams
        merged.watermarkSettings = editor.watermarkSettings
        merged.targetResolution = editor.targetResolution
        merged.modifiedDate = max(editor.modifiedDate, latest.modifiedDate)
        return merged
    }

    private func latestStoredProject() -> VideoProject {
        viewModel?.videoProjects.first(where: { $0.id == project.id }) ?? project
    }

    private func persistEditorFields() {
        guard let viewModel else { return }
        viewModel.updateVideoProject(Self.mergingEditorFields(of: project, onto: latestStoredProject()))
    }

    /// 최신 저장본에 내보내기 경로가 소유한 필드만 반영한다.
    private func persistMerged(_ mutate: (inout VideoProject) -> Void) {
        guard let viewModel else { return }
        var latest = latestStoredProject()
        mutate(&latest)
        viewModel.updateVideoProject(latest)
    }

    private func linkedDiveInfo() -> WatermarkDiveInfo? {
        guard let logID = project.linkedDiveLogID,
              let log = viewModel?.logs.first(where: { $0.id == logID }) else {
            return nil
        }
        return WatermarkDiveInfo.from(log)
    }

    /// 사진 보관함에 저장한다. 반환값: 실패 시 사용자에게 보일 경고(성공이면 nil).
    ///
    /// v2.1 (2026-09-22, 전체 점검): 권한 거부를 영어 리터럴(Photos permission denied)로 던져 processingFailed와
    ///   photos_save_fmt가 이중으로 감쌌다(ko '사진 앱에 저장하지 못했습니다: 처리에 실패했습니다: Photos permission denied').
    ///   사진 편집기·배치와 같은 번역 문장(batch.warn.photos_denied)을 돌려준다.
    private func saveVideoToPhotoLibrary(_ url: URL) async -> String? {
        let auth = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if auth == .notDetermined {
            let requested = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard requested == .authorized || requested == .limited else {
                return VideoExportMessages.photosDeniedWarning
            }
        } else if auth != .authorized && auth != .limited {
            return VideoExportMessages.photosDeniedWarning
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return nil
        } catch {
            return String(format: "video.err.photos_save_fmt".localized, error.localizedDescription)
        }
    }
}

#endif
