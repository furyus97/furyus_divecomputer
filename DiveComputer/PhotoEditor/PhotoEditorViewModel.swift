//
//  PhotoEditorViewModel.swift
//  DiveComputer
//
//  DiveCore Studio — 사진 에디터 핵심 ViewModel
//  보정 파라미터 관리, 실시간 렌더링, 프로젝트 저장/로드
//  50ms debounce + 스크린 해상도 다운샘플로 메모리 안전 보장
//

#if os(iOS)

import SwiftUI
import Combine
import Photos

@MainActor
final class PhotoEditorViewModel: ObservableObject {

    // MARK: - Published State

    /// 현재 프로젝트
    @Published var project: PhotoProject

    /// 보정 파라미터 (슬라이더와 바인딩)
    @Published var params: PhotoCorrectionParams {
        didSet {
            project.correctionParams = params
            scheduleRender()
        }
    }

    /// 보정 모드
    @Published var correctionMode: CorrectionMode = .manual {
        didSet {
            params.correctionMode = correctionMode
            // 자동 보정 적용 중이면 재귀 호출 방지
            if correctionMode == .auto && !isApplyingAutoCorrection {
                applyAutoCorrection()
            }
        }
    }

    /// 보정된 미리보기 이미지 (스크린 해상도)
    @Published var previewImage: UIImage?

    /// 원본 이미지 (미리보기용 다운샘플)
    @Published var originalPreview: UIImage?

    /// Before/After 토글
    @Published var showOriginal: Bool = false

    /// 렌더링 중
    @Published var isRendering: Bool = false

    /// 내보내기 중
    @Published var isExporting: Bool = false

    /// 연결된 DiveLog
    @Published var linkedDiveLog: DiveLog?

    /// AI 분석 결과 (자동 모드에서 사용)
    @Published var analysisResult: UnderwaterAnalysisResult?

    /// 워터마크 설정 (프로젝트별 저장)
    @Published var watermarkSettings: WatermarkSettings {
        didSet {
            project.watermarkSettings = watermarkSettings
        }
    }

    /// AI 업스케일 배율 선택
    @Published var selectedUpscaleRatio: UpscaleRatio = .x1

    /// AI 전체 파이프라인 실행 중
    @Published var isRunningAIPipeline: Bool = false

    /// 에러 메시지 (치명적 실패 — 에러 알림 + 성공 배너 억제)
    @Published var errorMessage: String?

    /// 경고 메시지 (비치명 안내 — 예: 메모리 보호로 업스케일 배율 강등). 성공 배너를 막지 않는다.
    @Published var warningMessage: String?

    // MARK: - Private

    /// 편집/분석용 다운샘플 원본 (최대 4096pt). 풀해상도는 export 시점에 lazy 로드 — 메모리 spike 방지
    private var originalFullImage: UIImage?

    /// 원본 CIImage (미리보기 해상도)
    private var previewCIImage: CIImage?

    /// 렌더링 debounce
    private var renderCancellable: AnyCancellable?
    private let renderSubject = PassthroughSubject<Void, Never>()

    /// 렌더 generation 토큰 — 느린 이전 렌더가 최신 렌더 결과를 덮어쓰는 레이스 방지
    /// (워치 deco 엔진 decoGeneration 패턴과 동일: 비동기 시작 전 캡처, 매 요청마다 증가, 완료 시 현재값과 일치할 때만 적용)
    private var renderGeneration: Int = 0

    /// 자동 보정 중 무한 루프 방지 플래그
    private var isApplyingAutoCorrection = false

    /// 사용자가 수동으로 WaterType을 변경했는지 여부
    private var userDidSelectWaterType = false

    /// 엔진 참조
    private let engine = UnderwaterCorrectionEngine.shared
    private let analyzer = UnderwaterAnalyzer.shared
    private let storage = PhotoStorageManager.shared

    /// v1.1.2(2026-06): 저장 시점 비교용 스냅샷 — 열기만 하고 닫아도 modifiedDate가 bump되어
    ///   갤러리 순서/썸네일 캐시가 흔들리던 문제 방지. 실제 편집(params/워터마크 변경)이 있을 때만 persist.
    private var savedParams: PhotoCorrectionParams
    private var savedWatermarkSettings: WatermarkSettings

    // MARK: - Init

    init(project: PhotoProject) {
        self.project = project
        self.params = project.correctionParams
        self.correctionMode = project.correctionParams.correctionMode
        self.watermarkSettings = project.watermarkSettings
        // v1.1.2 (2026-06): 재오픈 시 이전에 선택한 업스케일 배율 복원 (기존엔 항상 .x1로 초기화돼 손실)
        self.selectedUpscaleRatio = UpscaleRatio(rawValue: project.upscaleRatio) ?? .x1
        // v1.1.2(2026-06): 진입 시점 값을 스냅샷 — saveProject()에서 변경 여부 비교 기준
        self.savedParams = project.correctionParams
        self.savedWatermarkSettings = project.watermarkSettings

        // 50ms debounce 렌더링 파이프라인
        renderCancellable = renderSubject
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                self?.performRender()
            }

        // 원본 이미지 로드
        loadOriginalImage()
    }

    // MARK: - Image Loading

    private func loadOriginalImage() {
        let filename = project.originalImageID
        let storageRef = storage
        // 로드 중에는 ProgressView 표시 (init 직후 빈 화면 방지)
        isRendering = true
        // ImageIO 다운샘플(최대 4096pt) 후 백그라운드에서 로드 — main thread block + 풀해상도 메모리 spike 회피
        Task.detached(priority: .userInitiated) {
            let editingImage = autoreleasepool {
                storageRef.loadOriginalForProcessing(filename: filename, maxDimension: 4096)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard let editingImage else {
                    self.errorMessage = "photo.error.load_failed".localized
                    self.isRendering = false
                    return
                }
                self.originalFullImage = editingImage

                let preview = self.storage.downsampleForPreview(image: editingImage) ?? editingImage
                self.originalPreview = preview
                self.previewCIImage = CIImage(image: preview)

                if !self.params.isDefault {
                    self.performRender()  // 자체적으로 isRendering 토글
                } else {
                    self.previewImage = preview
                    self.isRendering = false
                }

                if self.correctionMode == .auto && !self.isApplyingAutoCorrection {
                    self.applyAutoCorrection()
                }
            }
        }
    }

    // MARK: - Rendering

    private func scheduleRender() {
        renderSubject.send()
    }

    private func performRender() {
        guard let ciInput = previewCIImage else { return }
        isRendering = true

        // generation 증가 + 캡처: 이 렌더가 시작된 뒤 더 새로운 렌더가 요청되면 이 결과는 버린다(stale 방지)
        renderGeneration += 1
        let capturedGen = renderGeneration

        // EnhancementIntensity 프로파일 적용 (모든 모드)
        let adjustedParams = applyEnhancementProfile(params)

        // GPU 렌더링 (백그라운드 — CIContext는 thread-safe)
        let engine = self.engine
        Task.detached(priority: .userInitiated) {
            let ciOutput = engine.apply(to: ciInput, params: adjustedParams)
            let rendered = engine.render(ciOutput)
            await MainActor.run {
                // stale 결과 무시: 더 새로운 렌더가 시작됐으면 previewImage는 그 렌더에 맡긴다.
                //   isRendering은 항상 해제 — 마지막 렌더가 버려져도 스피너가 남지 않도록.
                self.isRendering = false
                guard capturedGen == self.renderGeneration else { return }
                self.previewImage = rendered ?? self.originalPreview
            }
        }
    }

    /// EnhancementIntensity 프로파일 기반 파라미터 스케일링 + 캡 적용
    ///
    /// "자연스럽고 다큐멘터리 느낌" 보정을 위해:
    /// - Natural: 모든 값 × 0.45 + 엄격한 캡 (대비 ±10%, 채도 ±8%)
    /// - Balanced: 모든 값 × 0.70 + 중간 캡
    /// - Enhanced: 원래 값 유지 (이전 버전 수준)
    ///
    /// Manual 모드에서는 사용자가 직접 슬라이더를 조절하므로 스케일링 없이 캡만 적용
    private func applyEnhancementProfile(_ params: PhotoCorrectionParams) -> PhotoCorrectionParams {
        let intensity = params.enhancementIntensity
        let scale = intensity.scaleFactor
        var p = params

        if correctionMode == .manual {
            // Manual 모드: 사용자 슬라이더 값 존중 — 캡만 적용 (스케일링 없음)
            p.contrast = clamp(p.contrast, limit: intensity.contrastCap)
            p.saturation = clamp(p.saturation, limit: intensity.saturationCap)
            p.clarity = min(p.clarity, intensity.clarityCap)
            p.dehaze = min(p.dehaze, intensity.dehazeCap)
        } else {
            // Auto / Depth 모드: 전체 스케일링 + 캡
            p.redChannel *= scale
            p.greenChannel *= scale
            p.blueChannel *= scale
            p.colorTemperature *= scale
            p.brightness *= scale

            // 대비: 스케일링 후 캡 적용
            p.contrast = clamp(p.contrast * scale, limit: intensity.contrastCap)

            // 채도: 스케일링 후 캡 적용 (피부톤 보호)
            p.saturation = clamp(p.saturation * scale, limit: intensity.saturationCap)

            // Clarity: 스케일링 후 캡 적용
            p.clarity = min(p.clarity * scale, intensity.clarityCap)

            // Dehaze: HDR 느낌 방지 — 스케일링 후 캡
            p.dehaze = min(p.dehaze * scale, intensity.dehazeCap)
        }

        return p
    }

    /// 양방향 캡 (±limit)
    private func clamp(_ value: Double, limit: Double) -> Double {
        max(-limit, min(limit, value))
    }

    // MARK: - Auto Correction

    func applyAutoCorrection() {
        // 프리뷰용 다운샘플 이미지 사용 (풀 해상도 분석 불필요)
        guard let image = originalPreview ?? originalFullImage else { return }

        isRendering = true
        isApplyingAutoCorrection = true
        let analyzer = self.analyzer
        let currentWaterType = params.waterType
        let useAutoDetection = params.autoWaterTypeDetection
        let didSelectWaterType = userDidSelectWaterType

        let preservedIntensity = params.enhancementIntensity   // v2.0 (감사): 사용자 선택 강도 보존
        Task.detached(priority: .userInitiated) {
            // 단일 분석 호출 (이전: analyze + analyzeDetailed 이중 호출)
            let detailedResult = analyzer.analyzeDetailed(image: image)
            var autoParams = analyzer.generateAutoParams(from: detailedResult)
            // v2.0 (2026-09, 전체 감사): 사용자가 고른 보정 강도를 보존한다.
            //   generateAutoParams / DepthCorrectionModel.calculate는 var params = PhotoCorrectionParams()로
            //   시작하므로 enhancementIntensity가 **항상 기본값 .natural**이다. 결과를 통째로 대입하면
            //   화면의 세그먼트 컨트롤(같은 값에 바인딩)이 눈앞에서 Natural로 되돌아간다.
            //   영상 쪽(VideoEditorViewModel.applyAutoCorrection)은 이미 같은 방식으로 보존하고 있다.
            autoParams.enhancementIntensity = preservedIntensity

            // AI 자동 감지 OFF → 사용자가 수동 선택한 WaterType 유지
            if !useAutoDetection && didSelectWaterType {
                autoParams.waterType = currentWaterType
            }
            autoParams.correctionMode = .auto
            autoParams.autoWaterTypeDetection = useAutoDetection
            let finalAutoParams = autoParams

            await MainActor.run {
                self.analysisResult = detailedResult
                // correctionMode를 먼저 설정 (didSet 재귀 방지 플래그 활성 상태)
                self.correctionMode = .auto
                // params 설정 → scheduleRender() 트리거
                self.params = finalAutoParams
                self.isApplyingAutoCorrection = false
            }
        }
    }

    // MARK: - Depth-Based Correction

    func applyDepthCorrection(diveLog: DiveLog) {
        linkedDiveLog = diveLog
        project.linkedDiveLogID = diveLog.id

        // v2.1 (2026-09-22, 전체 점검): avgDepth 직접 사용 → correctionDepth. 프리다이빙 세션 로그는 avgDepth가
        //   항상 0이라 32 m 세션이 0 m 보정(사실상 무보정)이 됐다. estimatedDepth(배지)도 이 값을 따른다.
        let depthParams = DepthCorrectionModel.calculate(
            avgDepth: DepthCorrectionModel.correctionDepth(for: diveLog),
            waterTempAvg: diveLog.waterTempAvg,
            waterType: params.waterType
        )

        // v2.0 (2026-09, 전체 감사): 위와 같은 이유 — 통째 대입이 사용자 선택 강도를 지운다.
        let preservedIntensity = params.enhancementIntensity
        params = depthParams
        params.enhancementIntensity = preservedIntensity
        correctionMode = .depthBased
        params.correctionMode = .depthBased
    }

    // MARK: - Mode Selection

    /// 모드 버튼의 단일 진입점. 반환값: 다이브 로그 선택 시트를 띄워야 하는가.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 종전 버튼은 `correctionMode = mode`만 대입하고, 로그가 **없을 때만** 시트를 열었다.
    ///   로그가 이미 연결된 채 Manual/Auto에 다녀와 Depth를 다시 누르면 아무것도 재계산되지 않아, 화면은 연결된 다이브의
    ///   카드와 배지를 보여 주면서 이미지는 직전 모드의 값이었다(그리고 applyEnhancementProfile이 비-Manual 분기로 바뀌어
    ///   Manual 값이 탭 한 번에 Natural 기준 45 %로 약해졌다). 이제 다른 모드에서 Depth로 **바뀔 때** 연결된 로그로
    ///   수심 보정을 다시 적용한다. 이미 Depth인데 다시 누른 경우는 미세 조정 슬라이더를 지우지 않도록 건드리지 않는다.
    @discardableResult
    func selectCorrectionMode(_ mode: CorrectionMode) -> Bool {
        let modeChanged = correctionMode != mode
        correctionMode = mode
        guard mode == .depthBased else { return false }
        guard let log = linkedDiveLog else { return true }
        if modeChanged {
            applyDepthCorrection(diveLog: log)
        }
        return false
    }

    // MARK: - Reset

    func resetToDefault() {
        params.reset()
        correctionMode = .manual
        params.correctionMode = .manual
        previewImage = originalPreview
        linkedDiveLog = nil
        analysisResult = nil
        userDidSelectWaterType = false
        params.autoWaterTypeDetection = true
    }

    // MARK: - AI Full Pipeline

    /// AI 전체 파이프라인 실행: 자동 보정 + 디노이즈 + 업스케일
    func applyFullAIPipeline() async {
        guard let image = originalPreview ?? originalFullImage else { return }

        isRunningAIPipeline = true
        isRendering = true
        isApplyingAutoCorrection = true

        let analyzer = self.analyzer
        let useAutoDetection = params.autoWaterTypeDetection

        let detailedResult = await Task.detached(priority: .userInitiated) {
            analyzer.analyzeDetailed(image: image)
        }.value

        var autoParams = analyzer.generateAutoParams(from: detailedResult)
        if !useAutoDetection && userDidSelectWaterType {
            autoParams.waterType = params.waterType
        }
        // v2.0 (2026-09, 전체 감사): 위와 같은 이유 — 사용자 선택 강도 보존.
        autoParams.enhancementIntensity = params.enhancementIntensity

        // AI 디노이즈 추가
        autoParams.denoiseStrength = 0.3

        analysisResult = detailedResult
        correctionMode = .auto
        autoParams.correctionMode = .auto
        autoParams.autoWaterTypeDetection = useAutoDetection
        params = autoParams
        project.aiProcessingApplied = true

        isApplyingAutoCorrection = false
        isRunningAIPipeline = false
    }

    // MARK: - Export

    /// 원본 해상도에서 최종 렌더링 + 업스케일 + 워터마크 합성 + 저장
    func exportImage() async -> UIImage? {
        isExporting = true
        defer { isExporting = false }

        // 풀해상도는 export 시점에 lazy 로드 — 편집 중에는 메모리 점유 회피
        let filename = project.originalImageID
        let storageRef = storage
        // H11: 풀해상도 원본을 무제한 디코드하면 구형 기기에서 jetsam(메모리 강제종료) 위험.
        //   배치 경로와 동일한 안전 디코드 상한을 원본 픽셀크기 기준으로 계산해 전달(nil → 상한).
        let sourcePixelSize = storageRef.imagePixelSize(filename: filename)
        let decodeMaxDimension = sourcePixelSize.map {
            BatchProcessor.calculateSafeDecodeMaxDimension(originalSize: $0, requestedRatio: selectedUpscaleRatio)
        }
        // v2.0.1 (감사 3라운드): 배치는 같은 축소에 경고를 띄우는데 편집기만 무음이었다.
        //   24 MP 초과 원본이 말없이 줄어든 채 저장되고, 사용자는 사진 앱에서 원본과 나란히 놓고서야
        //   알게 된다(앱 저장소의 원본 자체는 보존되므로 데이터 유실은 아니고 '무음 품질 저하'다).
        //   임계는 배치와 공유한다 — 두 경로가 다르면 같은 사진이 화면마다 다르게 말한다.
        if let size = sourcePixelSize, let cap = decodeMaxDimension,
           cap < max(size.width, size.height) * BatchProcessor.meaningfulDownscaleRatio {
            appendWarning(NSLocalizedString("batch.warn.downscaled", comment: ""))
        }
        let original = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                storageRef.loadOriginalForProcessing(filename: filename, maxDimension: decodeMaxDimension)
            }
        }.value
        guard let original else {
            errorMessage = "photo.error.load_failed".localized
            return nil
        }

        // EnhancementIntensity 프로파일 적용 (프리뷰와 동일한 결과 보장)
        let exportParams = applyEnhancementProfile(params)

        let engine = self.engine
        let wmSettings = self.watermarkSettings
        let diveInfo: WatermarkDiveInfo? = linkedDiveLog.map { WatermarkDiveInfo.from($0) }
        let logForCard = linkedDiveLog  // diveLogCard 스타일 합성용 (옵션)
        let upscaleRatio = self.selectedUpscaleRatio

        let result = await Task.detached(priority: .userInitiated) {
            // Step 1: 색 보정 렌더링
            guard let corrected = autoreleasepool(invoking: {
                engine.renderFullResolution(originalImage: original, params: exportParams)
            }) else {
                return nil as UIImage?
            }

            // Step 2: AI 업스케일 (요청 시, 안전 배율 적용)
            let safeRatio = AIUpscaler.safeRatio(for: corrected.size, requested: upscaleRatio)
            var processed = corrected
            if safeRatio != .x1,
               let upscaled = await AIUpscaler.shared.upscale(image: corrected, ratio: safeRatio) {
                processed = upscaled
            }

            // Step 3: 워터마크 합성
            let watermarker = WatermarkRenderer()
            let final = autoreleasepool(invoking: {
                watermarker.apply(to: processed, settings: wmSettings, diveInfo: diveInfo, log: logForCard)
            })
            await MainActor.run {
                UnderwaterCorrectionEngine.shared.clearCaches()
                AIUpscaler.shared.clearCaches()
            }
            return final
        }.value

        if let exported = result {
            // 편집본 저장 (앱 내부)
            let safeRatio = AIUpscaler.safeRatio(for: original.size, requested: upscaleRatio)
            // audit: 메모리 보호로 사용자가 선택한 업스케일 배율이 강등되면 — 배치 경로처럼
            //   사용자에게 알린다(편집기 경로는 그동안 무음 강등). 기존 키 재사용.
            if upscaleRatio != .x1, safeRatio.rawValue != upscaleRatio.rawValue {
                // 비치명 경고 — 에러 채널이 아니라 warningMessage로(성공 배너를 막지 않도록).
                warningMessage = String(format: NSLocalizedString("batch.warn.upscale_reduced", comment: ""), safeRatio.label)
            }
            let editedFilename = storage.saveEdited(image: exported, id: project.id)
            project.editedImageID = editedFilename
            project.upscaleRatio = safeRatio.rawValue
            project.markModified()
            hasUnpersistedExport = true   // v2.1: 편집본 필드는 이 세션이 내보냈을 때만 저장소에 쓴다(persistableProject).

            // Photos 라이브러리에 저장
            await saveToPhotoLibrary(exported)

            return exported
        }

        errorMessage = "photo.error.export_failed".localized
        return nil
    }

    /// Photos 라이브러리에 이미지 저장
    ///
    /// v2.0.1 (감사 3라운드): 실패를 **경고 채널**로 보낸다. 이 함수가 불릴 때 편집본은 이미 앱
    ///   내부에 저장(saveEdited)되고 프로젝트도 갱신된 뒤다. 여기서 errorMessage를 세우면
    ///   'common.error' 알럿이 뜨고 성공 배너까지 억제돼(View: `exported != nil, errorMessage == nil`)
    ///   사용자는 **내보내기 자체가 실패했다고 읽는다** — 실제로는 갤러리에 편집본이 저장돼 있어
    ///   화면끼리 모순되고, 같은 4K 렌더+업스케일을 반복하게 만든다(결과는 매번 같다).
    ///   errorMessage는 산출물이 없는 실패(로드·렌더)에만 남긴다.
    private func saveToPhotoLibrary(_ image: UIImage) async {
        do {
            let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if status == .notDetermined {
                let requested = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard requested == .authorized || requested == .limited else {
                    appendWarning(NSLocalizedString("batch.warn.photos_denied", comment: ""))
                    return
                }
            } else if status != .authorized && status != .limited {
                appendWarning(NSLocalizedString("batch.warn.photos_denied", comment: ""))
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
        } catch {
            appendWarning(String(format: "video.err.photos_save_fmt".localized, error.localizedDescription))
        }
    }

    /// 경고를 **덮어쓰지 않고 잇는다**. 업스케일 강등 경고(batch.warn.upscale_reduced)와 사진 권한
    /// 경고는 같은 내보내기에서 함께 날 수 있는데, 뒤엣것이 앞엣것을 지우면 '해상도가 낮아졌다'는
    /// 안내가 사용자에게 도달하지 않는다.
    private func appendWarning(_ text: String) {
        if let existing = warningMessage, !existing.isEmpty {
            warningMessage = existing + "\n" + text
        } else {
            warningMessage = text
        }
    }

    // MARK: - Save Project

    /// 반환값: 이번 호출에서 저장할 편집이 있었는가(v2.1 — 호출부가 변경 없을 때 저장소를 건드리지 않도록).
    @discardableResult
    func saveProject() -> Bool {
        // v1.1.2(2026-06): 실제 편집이 있을 때만 modifiedDate bump + persist.
        //   변경 없으면(열기→닫기) modifiedDate를 건드리지 않아 갤러리 순서/썸네일 캐시 유지.
        guard params != savedParams || watermarkSettings != savedWatermarkSettings else { return false }
        project.correctionParams = params
        project.watermarkSettings = watermarkSettings
        project.markModified()
        // 스냅샷 갱신 — 같은 세션에서 재호출 시 중복 bump 방지
        savedParams = params
        savedWatermarkSettings = watermarkSettings
        return true
    }

    // MARK: - Merge-based Persist

    /// 이 편집기 세션의 내보내기 결과(editedImageID·upscaleRatio)가 아직 저장소에 반영되지 않았는가.
    private(set) var hasUnpersistedExport = false

    /// 저장소에 쓸 프로젝트 — **최신 저장본 위에 이 편집기가 소유한 필드만 얹는다.**
    ///
    /// v2.1 (2026-09-22, 전체 점검): 화면을 떠날 때 `updatePhotoProject(editorVM.project)`를 무조건 불러, 편집기가 열릴 때
    ///   잡은 스냅샷이 그사이 배치 처리(BatchProcessor → projectUpdater)가 저장한 결과(편집본·보정값·배율)를 통째로 덮었다.
    ///   배치 대기열에 있던 사진을 열어 보기만 하고 나와도 초록 '편집됨' 체크와 배치 결과가 사라졌다.
    ///   이제 편집기는 자신이 바꾼 것(보정값·워터마크·로그 연결·AI 적용 여부)만 쓰고, 편집본 파일 필드는 **이 세션에서
    ///   직접 내보냈을 때만** 쓴다. 호출부는 변경이 없으면(saveProject() == false && !hasUnpersistedExport) 아예 쓰지 않는다.
    func persistableProject(latest: PhotoProject?) -> PhotoProject {
        let merged = Self.mergingEditorFields(of: project, onto: latest ?? project,
                                              includeExportResult: hasUnpersistedExport)
        hasUnpersistedExport = false
        return merged
    }

    nonisolated static func mergingEditorFields(of editor: PhotoProject, onto latest: PhotoProject,
                                                includeExportResult: Bool) -> PhotoProject {
        var merged = latest
        merged.correctionParams = editor.correctionParams
        merged.watermarkSettings = editor.watermarkSettings
        merged.linkedDiveLogID = editor.linkedDiveLogID ?? latest.linkedDiveLogID
        merged.aiProcessingApplied = editor.aiProcessingApplied || latest.aiProcessingApplied
        merged.modifiedDate = max(editor.modifiedDate, latest.modifiedDate)
        if includeExportResult {
            merged.editedImageID = editor.editedImageID
            merged.upscaleRatio = editor.upscaleRatio
        }
        return merged
    }

    // MARK: - Resolve Linked DiveLog

    /// DiveLog 목록에서 연결된 로그 참조 확보
    func resolveDiveLog(from logs: [DiveLog]) {
        if let logID = project.linkedDiveLogID, linkedDiveLog == nil {
            linkedDiveLog = logs.first(where: { $0.id == logID })
        }
    }

    // MARK: - Water Type Change

    func changeWaterType(_ type: WaterType) {
        params.waterType = type
        userDidSelectWaterType = true
        if correctionMode == .depthBased, let log = linkedDiveLog {
            applyDepthCorrection(diveLog: log)
        } else if correctionMode == .auto {
            // 자동 모드: 수중환경 변경 시 재분석 + 보정
            applyAutoCorrection()
        }
    }

    // MARK: - Auto Water Type Detection Toggle

    /// AI 자동 수중환경 감지 ↔ 수동 선택 전환
    func toggleAutoWaterTypeDetection(_ enabled: Bool) {
        params.autoWaterTypeDetection = enabled
        if enabled {
            // AI 자동 감지로 전환 → 수동 선택 플래그 리셋 + 재분석
            userDidSelectWaterType = false
            if correctionMode == .auto {
                applyAutoCorrection()
            }
        }
        // 수동 선택으로 전환 시에는 현재 waterType 유지 (재분석 불필요)
    }
}
#endif
