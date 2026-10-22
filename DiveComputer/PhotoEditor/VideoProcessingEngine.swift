//
//  VideoProcessingEngine.swift
//  DiveComputer
//
//  DiveCore Studio — AVFoundation 기반 영상 보정 파이프라인
//  프레임별 CIFilter 적용 + H.264 인코딩 + 오디오 패스스루
//  ⚠️ 프레임 처리는 DispatchQueue.global에서 실행 (메인 스레드 블록 방지)
//

#if os(iOS)

@preconcurrency import AVFoundation
import CoreImage
import UIKit
import Combine

// MARK: - Video Error

enum VideoProcessingError: Error, LocalizedError {
    case noVideoTrack
    case readerSetupFailed
    case writerSetupFailed
    case invalidDimensions
    case processingFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        // v2.0 (2026-09, 전체 감사): VideoEditorView가 그대로 표시하는 문장인데 전 케이스가 영어였다.
        case .noVideoTrack: return "video.err.no_track".localized
        case .readerSetupFailed: return "video.err.reader".localized
        case .writerSetupFailed: return "video.err.writer".localized
        case .invalidDimensions: return "video.err.dimensions".localized
        case .processingFailed(let msg): return String(format: "video.err.processing_fmt".localized, msg)
        case .cancelled: return "video.err.cancelled".localized
        }
    }
}

// MARK: - Processing State (메인 ↔ 백그라운드 공유, 동기화)

private final class ProcessingState: @unchecked Sendable {
    private let lock = NSLock()

    private var _isCancelled: Bool = false
    private var _progress: Double = 0.0
    // v2.1 (2026-09-22, 전체 점검): 초기값 "Preparing..." 영어 리터럴 → 빈 값. 시작 시 reset(status:)이 번역 문장을 넣는다.
    private var _status: String = ""

    var isCancelled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isCancelled }
        set { lock.lock(); _isCancelled = newValue; lock.unlock() }
    }
    var progress: Double {
        get { lock.lock(); defer { lock.unlock() }; return _progress }
        set { lock.lock(); _progress = newValue; lock.unlock() }
    }
    var status: String {
        get { lock.lock(); defer { lock.unlock() }; return _status }
        set { lock.lock(); _status = newValue; lock.unlock() }
    }

    func reset(status: String) {
        lock.lock()
        _isCancelled = false
        _progress = 0.0
        _status = status
        lock.unlock()
    }
}

// MARK: - Video Processing Engine

@MainActor
final class VideoProcessingEngine: ObservableObject {
    static let shared = VideoProcessingEngine()

    @Published var isProcessing: Bool = false
    @Published var progress: Double = 0.0
    @Published var currentStatus: String = ""
    /// v2.1 (2026-09-22, 전체 점검): 지금 내보내는 영상 프로젝트. 내보내기 중 같은 영상을 다시 연 편집기가
    ///   진행 중인 작업을 알아보고 진행률을 따라가게 한다(VideoEditorViewModel.followExternalExportIfNeeded).
    @Published private(set) var activeProjectID: UUID?

    private let correctionEngine = UnderwaterCorrectionEngine.shared
    private let ciContext: CIContext
    private let state = ProcessingState()

    private init() {
        ciContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false,
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .outputColorSpace: CGColorSpaceCreateDeviceRGB()
        ])
    }

    /// v2.0 (2026-09, 전체 감사): 동시 실행을 막는다.
    ///
    ///   이 엔진은 shared 싱글턴이고 취소·진행률을 **단 하나의** ProcessingState로 관리한다.
    ///   그런데 동시 실행을 막는 가드가 없었다(isProcessing은 defer로 내려갈 뿐 진입을 막지 않는다).
    ///   실제로 동시 실행은 가능하다 — export를 시작하는 Task는 버튼 액션의 비구조적 Task라 화면을
    ///   떠나도 계속 돌고, VideoEditorViewModel의 !isExporting 가드는 **인스턴스별**이라 다른
    ///   프로젝트의 새 뷰모델에는 걸리지 않는다.
    ///   그 상태에서 두 번째 영상의 cancel()은 전역 플래그를 세워 **첫 번째 영상의 진행 중인
    ///   내보내기를 파괴하고**, 두 번째 processVideo의 state.reset()은 첫 번째의 취소 요청을 지운다.
    ///   진행률도 서로 덮어써 화면이 엉킨다.
    ///   → 한 번에 하나만 돌게 한다(휴대기기에서 4K 인코딩 두 개를 동시에 돌리는 것 자체가 무리다).
    ///     정직한 오류를 던져 호출부가 사용자에게 알릴 수 있게 한다.
    func cancel() {
        state.isCancelled = true
    }

    // MARK: - Main Processing

    func processVideo(
        inputURL: URL,
        outputURL: URL,
        params: PhotoCorrectionParams,
        targetResolution: VideoResolution,
        watermarkSettings: WatermarkSettings = .default,
        diveInfo: WatermarkDiveInfo? = nil,
        projectID: UUID? = nil
    ) async throws {
        // v2.0 (감사): 진입 가드 — 이미 처리 중이면 두 번째 요청을 거절한다.
        //   guard가 없으면 state.reset()이 진행 중인 작업의 취소 플래그를 지우고 진행률을 덮어쓴다.
        guard !isProcessing else {
            throw VideoProcessingError.processingFailed("video.err.busy".localized)
        }
        // v2.1 (2026-09-22, 전체 점검): 진행 막대 아래 상태 문장과 오류 세부가 영어 리터럴이었다("Preparing...",
        //   "Processing frames...", "Frame decode failed (no image buffer)" 등). 번역 문장을 메인 액터에서 미리 만들어
        //   백그라운드 프레임 루프로 넘긴다. AVFoundation이 준 오류 설명(이미 시스템 번역)은 그대로 쓰고, 영어 접두어만 뺀다.
        let statusPreparing = "video.status.preparing".localized
        let statusFrames = "video.status.frames".localized
        let statusAudio = "video.status.audio".localized
        let statusFinalizing = "video.status.finalizing".localized
        let msgReader = "video.err.reader".localized
        let msgWriter = "video.err.writer".localized
        let msgFrame = "video.err.frame".localized
        // v2.1 (2026-09-22, 전체 점검 리뷰): 준비 실패(reader/writer 설정)와 **도중 실패**(프레임 쓰기·오디오·마무리)를
        //   구분한다. 종전엔 95%에서 죽은 내보내기도 '영상 쓰기를 준비하지 못했습니다'라고 알렸다.
        let msgEncode = "video.err.encode".localized
        isProcessing = true
        activeProjectID = projectID
        progress = 0.0
        currentStatus = statusPreparing
        state.reset(status: statusPreparing)
        defer {
            isProcessing = false
            activeProjectID = nil
        }

        let asset = AVURLAsset(url: inputURL)

        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoProcessingError.noVideoTrack
        }

        let duration = try await asset.load(.duration)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        // v1.1.6 (crash fix): duration이 indefinite면 CMTimeGetSeconds → NaN, Int(NaN)은 하드 트랩(앱 크래시).
        //   손상/파편화 MP4·timescale 0·VFR 클립에서 Export 시 발생(Import은 이미 가드됨). 유한성 확인 후 변환.
        let durationSecs = CMTimeGetSeconds(duration)
        guard durationSecs.isFinite, durationSecs > 0 else {
            throw VideoProcessingError.processingFailed("video.err.duration".localized)
        }
        let fps = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0
        let totalFrames = max(1, Int(durationSecs * fps))

        // v1.2 (2026-06): 회전을 픽셀로 굽는다 — export==preview(WYSIWYG) 보장.
        //   기존엔 naturalSize(회전 안 된 raw) 기준으로 워터마크를 굽고 transform은
        //   메타데이터로만 적용 → 세로/회전 클립에서 워터마크가 옆으로 눕거나 밖으로 나감.
        //   이제 프레임을 디스플레이(정립) 방향으로 회전시켜 쓰고, 워터마크도 정립 크기에
        //   맞춰 굽는다. (프리뷰의 appliesPreferredTrackTransform=true 경로와 일치)
        let orientation = decodeOrientation(from: transform)
        let displaySize = orientedSize(naturalSize, orientation: orientation)
        let rawOutputSize = calculateOutputSize(naturalSize: displaySize, targetResolution: targetResolution)

        // H.264 인코더는 짝수 해상도 필요
        let outputW = max(2, Int(rawOutputSize.width) & ~1)
        let outputH = max(2, Int(rawOutputSize.height) & ~1)

        guard outputW > 0 && outputH > 0 else {
            throw VideoProcessingError.invalidDimensions
        }

        // 스케일링 필요 여부 (해상도 변경 시) — 정립 크기 기준으로 비교
        let needsScale = abs(CGFloat(outputW) - displaySize.width) > 1 ||
                          abs(CGFloat(outputH) - displaySize.height) > 1

        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first

        try? FileManager.default.removeItem(at: outputURL)

        // Progress 동기화 타이머
        let processingState = state
        let progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                self?.progress = processingState.progress
                self?.currentStatus = processingState.status
            }
        }
        defer { progressTask.cancel() }

        let engine = correctionEngine
        let ctx = ciContext

        // 백그라운드 값 캡처
        let capturedOutputW = outputW
        let capturedOutputH = outputH
        let capturedNeedsScale = needsScale
        let capturedOrientation = orientation
        let capturedWatermark = watermarkSettings
        let capturedDiveInfo = diveInfo

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                // 스레드 안전한 continuation 단일 resume 보장
                let resumeLock = NSLock()
                var continuationResumed = false

                func resumeOnce(with result: Result<Void, Error>) {
                    resumeLock.lock()
                    guard !continuationResumed else { resumeLock.unlock(); return }
                    continuationResumed = true
                    resumeLock.unlock()
                    switch result {
                    case .success: continuation.resume()
                    case .failure(let e): continuation.resume(throwing: e)
                    }
                }

                    // ── Reader ──
                    let reader: AVAssetReader
                    do { reader = try AVAssetReader(asset: asset) }
                    catch { resumeOnce(with: .failure(VideoProcessingError.readerSetupFailed)); return }

                    let readerSettings: [String: Any] = [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                    ]
                    let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerSettings)
                    readerOutput.alwaysCopiesSampleData = false
                    guard reader.canAdd(readerOutput) else {
                        resumeOnce(with: .failure(VideoProcessingError.readerSetupFailed)); return
                    }
                    reader.add(readerOutput)

                    // ── Writer (H.264) ──
                    let writer: AVAssetWriter
                    do { writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4) }
                    catch { resumeOnce(with: .failure(VideoProcessingError.writerSetupFailed)); return }

                    let pixels = capturedOutputW * capturedOutputH
                    let baseBitrate = Double(pixels) * Double(nominalFrameRate) * 0.15
                    let bitrate = max(2_000_000, min(Int(baseBitrate), 50_000_000))

                    let writerSettings: [String: Any] = [
                        AVVideoCodecKey: AVVideoCodecType.h264,
                        AVVideoWidthKey: capturedOutputW,
                        AVVideoHeightKey: capturedOutputH,
                        AVVideoCompressionPropertiesKey: [
                            AVVideoAverageBitRateKey: bitrate,
                            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                            AVVideoExpectedSourceFrameRateKey: nominalFrameRate
                        ]
                    ]

                    let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerSettings)
                    writerInput.expectsMediaDataInRealTime = false
                    // v1.2 (2026-06): 회전을 픽셀로 구웠으므로 메타데이터 transform은 identity.
                    //   (capturedOrientation으로 프레임을 정립시켜 씀 — writerInput.transform 회전 제거)
                    writerInput.transform = .identity

                    // ★★★ 핵심 수정: 픽셀 버퍼 크기 = Writer 출력 크기 (반드시 일치해야 함)
                    let pixelBufferAttrs: [String: Any] = [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: capturedOutputW,
                        kCVPixelBufferHeightKey as String: capturedOutputH,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
                    ]
                    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                        assetWriterInput: writerInput,
                        sourcePixelBufferAttributes: pixelBufferAttrs
                    )
                    guard writer.canAdd(writerInput) else {
                        resumeOnce(with: .failure(VideoProcessingError.writerSetupFailed)); return
                    }
                    writer.add(writerInput)

                    // ── 오디오 패스스루 ──
                    var audioReaderOutput: AVAssetReaderTrackOutput?
                    var audioWriterInput: AVAssetWriterInput?

                    if let audioTrack = audioTrack {
                        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                        if reader.canAdd(audioOutput) {
                            reader.add(audioOutput)
                            audioReaderOutput = audioOutput

                            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: nil)
                            audioInput.expectsMediaDataInRealTime = false
                            if writer.canAdd(audioInput) {
                                writer.add(audioInput)
                                audioWriterInput = audioInput
                            }
                        }
                    }

                    // ── 시작 ──
                    guard reader.startReading() else {
                        resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                            reader.error?.localizedDescription ?? msgReader
                        ))); return
                    }
                    guard writer.startWriting() else {
                        resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                            writer.error?.localizedDescription ?? msgWriter
                        ))); return
                    }
                    writer.startSession(atSourceTime: .zero)

                    processingState.status = statusFrames
                    var frameCount = 0
                    // v1.2 (audit fix P2): autoreleasepool 클로저 안의 `return`은 클로저만 빠져나갈 뿐
                    //   바깥 while 루프를 끊지 못한다. writer 실패/취소/append 실패 후에도 루프가 계속 돌며
                    //   다음 프레임을 처리(이미 cancel된 writer에 append) → 잘못된 출력/리소스 낭비.
                    //   클로저에서 이 플래그를 세우고 루프 선두에서 break 한다.
                    var frameLoopFailed = false
                    var watermarkCI: CIImage?
                    if capturedWatermark.enabled {
                        let overlaySize = CGSize(width: capturedOutputW, height: capturedOutputH)
                        if let overlay = WatermarkRenderer().makeOverlay(
                            size: overlaySize,
                            scale: 1.0,
                            settings: capturedWatermark,
                            diveInfo: capturedDiveInfo
                        ),
                           let cg = overlay.cgImage {
                            watermarkCI = CIImage(cgImage: cg)
                        }
                    }

                    // ── 프레임 처리 루프 ──
                    while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                        if frameLoopFailed { break }  // 클로저 내부에서 치명적 오류 발생 시 즉시 탈출
                        if processingState.isCancelled {
                            reader.cancelReading()
                            writer.cancelWriting()
                            resumeOnce(with: .failure(VideoProcessingError.cancelled)); return
                        }

                        autoreleasepool {
                            // v1.2 (audit fix P2-F7): 프레임을 조용히 건너뛰면(return) 출력이 손상되고
                            //   이후 모든 프레임의 타이밍이 어긋난 채 .success로 마감된다 → 치명적 처리.
                            //   비디오 append 실패 경로와 동일하게 frameLoopFailed + resumeOnce(.failure)로 중단.
                            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(msgFrame)))
                                frameLoopFailed = true; return
                            }
                            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

                            // 색보정 적용
                            var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                            ciImage = engine.apply(to: ciImage, params: params)

                            // v1.2 (2026-06): 프레임을 디스플레이(정립) 방향으로 회전 후 origin (0,0) 정규화.
                            //   .oriented(_:)은 CIImage 좌표계의 Y-flip을 내부 처리하므로 안전.
                            //   이후 extent.width/height는 정립 크기 → 아래 스케일/렌더 bounds와 일치.
                            ciImage = ciImage.oriented(capturedOrientation)

                            // ★ 해상도 변경 시 스케일링 (정립 displaySize → outputSize)
                            if capturedNeedsScale {
                                let scaleX = CGFloat(capturedOutputW) / ciImage.extent.width
                                let scaleY = CGFloat(capturedOutputH) / ciImage.extent.height
                                ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                            }

                            if let wm = watermarkCI {
                                if let compositor = CIFilter(name: "CISourceOverCompositing") {
                                    compositor.setValue(wm, forKey: kCIInputImageKey)
                                    compositor.setValue(ciImage, forKey: kCIInputBackgroundImageKey)
                                    if let out = compositor.outputImage {
                                        ciImage = out
                                    }
                                } else {
                                    ciImage = wm.composited(over: ciImage)
                                }
                            }

                            // 출력 픽셀 버퍼 생성
                            // v1.2 (audit fix P2-F7): pool 부재/버퍼 생성 실패도 프레임 누락 → 치명적 처리(중단).
                            guard let pool = adaptor.pixelBufferPool else {
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(msgFrame)))
                                frameLoopFailed = true; return
                            }
                            var outputBuffer: CVPixelBuffer?
                            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outputBuffer)
                            guard status == kCVReturnSuccess, let buffer = outputBuffer else {
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(msgFrame)))
                                frameLoopFailed = true; return
                            }

                            // ★ 렌더링 bounds 명시 — extent와 버퍼 크기 정확히 매칭
                            let renderBounds = CGRect(x: 0, y: 0, width: capturedOutputW, height: capturedOutputH)
                            ctx.render(ciImage, to: buffer, bounds: renderBounds, colorSpace: CGColorSpaceCreateDeviceRGB())

                            // writer 실패(디스크 풀 등)/취소 시 탈출 — 안 그러면 isReadyForMoreMediaData가
                            //   영영 true가 안 돼 무한 대기(livelock)로 export가 끊을 수 없게 hang.
                            while !writerInput.isReadyForMoreMediaData {
                                if writer.status == .failed || processingState.isCancelled { break }
                                Thread.sleep(forTimeInterval: 0.01)
                            }
                            if writer.status == .failed {
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                                    writer.error?.localizedDescription ?? msgEncode)))
                                frameLoopFailed = true; return
                            }
                            if processingState.isCancelled {
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.cancelled))
                                frameLoopFailed = true; return
                            }
                            if !adaptor.append(buffer, withPresentationTime: presentationTime) {
                                // append 실패(디스크 풀/writer 내부 오류 등) — 무시하고 진행하면 출력이 손상되거나 누락.
                                reader.cancelReading(); writer.cancelWriting()
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                                    writer.error?.localizedDescription ?? msgFrame)))
                                frameLoopFailed = true; return
                            }
                        }

                        frameCount += 1
                        if frameCount % 5 == 0 {
                            processingState.progress = min(0.90, Double(frameCount) / Double(totalFrames))
                        }
                        // 30프레임마다 CIContext 캐시 해제 (메모리 관리)
                        if frameCount % 30 == 0 {
                            ctx.clearCaches()
                        }
                    }

                    // reader 에러 체크
                    if reader.status == .failed {
                        resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                            reader.error?.localizedDescription ?? msgFrame   // 도중 읽기 실패 — 준비 실패가 아니다
                        ))); return
                    }

                    // v1.2 (audit fix P2-F7): 프레임 루프에서 치명적 오류가 났으면(frameLoopFailed)
                    //   이미 reader/writer를 cancel하고 resumeOnce(.failure)로 마감했다.
                    //   취소된 writer에 markAsFinished/오디오복사/finishWriting을 돌리면 안 되므로 전부 건너뛴다.
                    if !frameLoopFailed {
                        writerInput.markAsFinished()

                        // ── 오디오 복사 ──
                        if let audioOutput = audioReaderOutput, let audioInput = audioWriterInput {
                            processingState.status = statusAudio
                            while let audioBuffer = audioOutput.copyNextSampleBuffer() {
                                if processingState.isCancelled {
                                    reader.cancelReading(); writer.cancelWriting()
                                    resumeOnce(with: .failure(VideoProcessingError.cancelled)); return
                                }
                                while !audioInput.isReadyForMoreMediaData {
                                    if writer.status == .failed || processingState.isCancelled { break }
                                    Thread.sleep(forTimeInterval: 0.01)
                                }
                                if writer.status == .failed {
                                    reader.cancelReading(); writer.cancelWriting()
                                    resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                                        writer.error?.localizedDescription ?? msgEncode))); return
                                }
                                // v1.2 (audit fix P2-F7): 비디오 append와 동일하게 결과를 검사 —
                                //   무시하면 오디오 트랙이 잘린 채 .success로 마감된다.
                                if !audioInput.append(audioBuffer) {
                                    reader.cancelReading(); writer.cancelWriting()
                                    resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                                        writer.error?.localizedDescription ?? msgEncode))); return
                                }
                            }
                            audioInput.markAsFinished()
                        }

                        // ── 마무리 ──
                        processingState.status = statusFinalizing
                        processingState.progress = 0.95
                        nonisolated(unsafe) let finalWriter = writer
                        finalWriter.finishWriting {
                            if finalWriter.status == .failed {
                                resumeOnce(with: .failure(VideoProcessingError.processingFailed(
                                    finalWriter.error?.localizedDescription ?? msgEncode
                                )))
                            } else {
                                processingState.progress = 1.0
                                resumeOnce(with: .success(()))
                            }
                        }
                    }
            }
        }

        currentStatus = "video.status.complete".localized
        progress = 1.0
    }

    // MARK: - Preview Frame

    func previewFrame(from videoURL: URL, at time: CMTime, params: PhotoCorrectionParams) async -> UIImage? {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        // MED: 프리뷰는 화면 크기면 충분 — 4K 풀프레임을 디코드하면 메인 액터에서 큰 메모리/CPU 스파이크.
        //   maximumSize로 디코드 단계에서 다운샘플(화면 픽셀 수준)해 비용을 크게 낮춘다.
        generator.maximumSize = CGSize(width: 1290, height: 1290)

        guard let cgImage = try? await generator.image(at: time).image else { return nil }

        let ciImage = CIImage(cgImage: cgImage)
        let corrected = correctionEngine.apply(to: ciImage, params: params)

        guard let outputCG = ciContext.createCGImage(corrected, from: corrected.extent) else { return nil }
        return UIImage(cgImage: outputCG)
    }

    // MARK: - Helpers

    private func calculateOutputSize(naturalSize: CGSize, targetResolution: VideoResolution) -> CGSize {
        guard targetResolution != .original else { return naturalSize }

        let targetHeight = CGFloat(targetResolution.pixelHeight)
        guard naturalSize.height > 0 else { return CGSize(width: targetHeight, height: targetHeight) }
        let aspect = naturalSize.width / naturalSize.height

        return CGSize(width: round(targetHeight * aspect), height: targetHeight)
    }

    // v1.2 (2026-06): preferredTransform을 정립 회전(.up/.down/.left/.right)으로 디코드.
    //   export 시 회전을 픽셀로 구워 프리뷰(appliesPreferredTrackTransform)와 WYSIWYG 일치시키기 위함.
    //   회전 성분(a,b,c,d)만 사용 — 미러/플립/비90도 등 예외는 .up으로 폴백(메타 회전 제거와 일치).
    private func decodeOrientation(from t: CGAffineTransform) -> CGImagePropertyOrientation {
        let a = t.a, b = t.b, c = t.c, d = t.d
        let e: CGFloat = 0.01
        if abs(a - 1) < e && abs(b) < e && abs(c) < e && abs(d - 1) < e { return .up }       // 0°
        if abs(a) < e && abs(b - 1) < e && abs(c + 1) < e && abs(d) < e { return .right }     // 90° CW
        if abs(a + 1) < e && abs(b) < e && abs(c) < e && abs(d + 1) < e { return .down }      // 180°
        if abs(a) < e && abs(b + 1) < e && abs(c - 1) < e && abs(d) < e { return .left }      // 270° CW
        return .up
    }

    // v1.2 (2026-06): 회전 적용 후의 디스플레이(정립) 크기. 90°/270°는 W/H 스왑.
    private func orientedSize(_ size: CGSize, orientation: CGImagePropertyOrientation) -> CGSize {
        switch orientation {
        case .left, .right, .leftMirrored, .rightMirrored:
            return CGSize(width: size.height, height: size.width)
        default:
            return size
        }
    }

    /// 프리뷰 프레임 생성 (워터마크 포함)
    func previewFrame(
        from videoURL: URL,
        at time: CMTime,
        params: PhotoCorrectionParams,
        watermarkSettings: WatermarkSettings,
        diveInfo: WatermarkDiveInfo?
    ) async -> UIImage? {
        guard let base = await previewFrame(from: videoURL, at: time, params: params) else { return nil }
        if !watermarkSettings.enabled { return base }
        return WatermarkRenderer().apply(to: base, settings: watermarkSettings, diveInfo: diveInfo)
    }
}

#endif
