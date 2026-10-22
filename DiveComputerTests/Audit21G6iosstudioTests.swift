//
//  Audit21G6iosstudioTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) — G6 Studio(사진·영상 편집기). 각 테스트가 무엇을 막는지 말한다.
//
//   #90  기본 '상세' 워터마크가 역지오코딩으로 자동 채워진 위치명을 showLocation(기본 끔)과 무관하게 사진에 구웠고,
//        프리뷰는 그것을 보여 주지 않았다. 긴 줄은 폭 검사 없이 가운데 정렬돼 이미지 양쪽 밖으로 잘렸다.
//   #91  긴 영상 내보내기 중 화면 자동 잠금·앱 전환 → iOS가 앱을 멈추고 몇 분의 처리가 사라졌다.
//   #92  영상 편집기가 열 때마다 AI 자동 보정을 다시 돌려 사용자가 손본 슬라이더와 Reset을 지웠다.
//   #93  배치 결과가 편집기와 달랐다(강도 프로파일 미적용), Auto가 저장된 강도를 Natural로 덮었고, 워터마크에 로그가 없었다.
//   #94  프리다이빙 세션 로그(avgDepth 항상 0)로 수심 보정 → 0 m, 카드는 '0 m · 흡수 0%'.
//   #95  사진 보관함 저장에 실패해도 '사진 앱에 저장됨'이 떴고, 실패 문구는 영어였다.
//   #96  내보내기/배치 중 다시 연 편집기의 낡은 사본이 완료된 결과를 덮었다.
//   #97  로그가 연결된 채 Depth로 돌아와도 수심 보정이 다시 적용되지 않았다.
//   #98  워터마크 스타일 줄·Studio 사진 헤더·영상 재생 줄이 로케일에 따라 폭을 넘었다.
//   #99/#106  강도 이름·'Red N% absorbed'·'45min'·내보내기 상태·'original'·오류 세부가 영어였다.
//   #100 영상 가져오기 실패가 dlog에만 남고 진행 표시가 없었다.
//   #101 다이브 로그가 없으면 Depth가 빈 목록 시트를 열었다.
//   #102/#111 VoiceOver가 선택 상태를 몰랐고, 슬라이더·아이콘 버튼에 이름이 없었다.
//
//  ⚠️ test 메서드에는 인자를 달지 않는다 — XCTest가 발견하지 못해 조용히 실행되지 않는다(CLAUDE.md).
//     #filePath는 private 헬퍼에만 둔다.
//

import XCTest
import UIKit
@testable import DiveComputer

@MainActor
final class Audit21G6iosstudioTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다(원문 줄바꿈·들여쓰기에 테스트가 묶이지 않게).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 함수 본문(여는 중괄호부터 짝이 맞는 닫는 중괄호까지).
    private func body(of signature: String, in src: String) throws -> String {
        guard let start = src.range(of: signature) else {
            XCTFail("찾지 못함: \(signature)"); return ""
        }
        guard let open = src.range(of: "{", range: start.upperBound..<src.endIndex) else { return "" }
        var depth = 0
        var i = open.lowerBound
        while i < src.endIndex {
            let c = src[i]
            if c == "{" { depth += 1 }
            if c == "}" { depth -= 1; if depth == 0 { return String(src[open.lowerBound...i]) } }
            i = src.index(after: i)
        }
        return String(src[open.lowerBound...])
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let prefix = "\"\(key)\" = \""
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix(prefix) }, "\(locale): \(key) 없음")
        return String(line.dropFirst(prefix.count).dropLast(2))
    }

    private func pointSize(_ style: UIFont.TextStyle) -> CGFloat {
        UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: style,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
    }

    private func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize(style), weight: weight)
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: f]).width)
    }

    private func symbolWidth(_ name: String, _ f: UIFont) -> CGFloat {
        ceil(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: f))?.size.width ?? f.pointSize * 1.3)
    }

    private func info(location: String? = "Seogwipo-si, Jeju-do") -> WatermarkDiveInfo {
        WatermarkDiveInfo(depth: "18.5 m", duration: "45 min", location: location, diveMode: "Scuba")
    }

    private func log(avg: Double, max: Double, mode: DiveMode?) -> DiveLog {
        DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: max, avgDepth: avg, duration: 2_700,
                avgSAC: 0, startBar: 200, endBar: 60, tankConfig: TankConfig(), location: "Seogwipo-si",
                waterTempAvg: 24, diveMode: mode)
    }

    // MARK: - #90 워터마크 위치 (개인정보)

    func testDetailedWatermarkBakesLocationOnlyWhenShowLocationIsOn() {
        XCTAssertEqual(WatermarkRenderer.detailedInfoParts(info(), showLocation: false), ["18.5 m", "45 min", "Scuba"],
                       "showLocation이 꺼져 있는데 위치명이 '상세' 워터마크에 들어간다 — 되돌릴 수 없는 픽셀이다")
        XCTAssertEqual(WatermarkRenderer.detailedInfoParts(info(), showLocation: true),
                       ["18.5 m", "45 min", "Seogwipo-si, Jeju-do", "Scuba"])
        XCTAssertEqual(WatermarkRenderer.detailedInfoParts(info(location: ""), showLocation: true), ["18.5 m", "45 min", "Scuba"],
                       "빈 위치명이 빈 조각(• •)으로 들어간다")
        // 전제: 새 프로젝트의 기본값이 바로 이 경로다.
        XCTAssertEqual(WatermarkSettings.default.style, .detailed, "기본 스타일이 바뀌었다 — #90의 전제를 재검토할 것")
        XCTAssertTrue(WatermarkSettings.default.enabled)
        XCTAssertFalse(WatermarkSettings.default.showLocation)
    }

    func testRendererAndEditorPreviewDrawTheSameDetailedParts() throws {
        let wm = compact(try source("DiveComputer/PhotoEditor/WatermarkRenderer.swift"))
        XCTAssertFalse(wm.contains("if let loc = info.location { parts.append(loc) }"),
                       "showLocation을 보지 않고 위치를 붙이던 형태가 돌아왔다")
        XCTAssertTrue(wm.contains("let parts = Self.detailedInfoParts(info, showLocation: showLocation)"),
                      "내보내기가 단일 조각 함수를 쓰지 않는다")
        XCTAssertEqual(wm.components(separatedBy: "showLocation: settings.showLocation,").count - 1, 3,
                       "makeOverlay의 세 buildWatermarkText 호출(본문·축소 재빌드·그림자) 모두 showLocation을 넘겨야 한다")

        let view = compact(try source("DiveComputer/PhotoEditor/PhotoEditorView.swift"))
        XCTAssertTrue(view.contains("WatermarkRenderer.detailedInfoParts(info, showLocation: editorVM.watermarkSettings.showLocation)"),
                      "프리뷰가 내보내기와 다른 조각을 그린다 — 사용자는 저장된 파일에서야 차이를 알게 된다")
        XCTAssertFalse(view.contains("Text(\"\\(info.depth) \\u{2022} \\(info.duration)\")"),
                       "수심·시간만 그리던 옛 프리뷰가 돌아왔다")
    }

    func testFitScaleShrinksOnlyWhenTheLineIsTooWide() {
        XCTAssertEqual(WatermarkRenderer.fitScale(contentWidth: 100, availableWidth: 200), 1)
        XCTAssertEqual(WatermarkRenderer.fitScale(contentWidth: 400, availableWidth: 200), 0.5, accuracy: 1e-9)
        XCTAssertEqual(WatermarkRenderer.fitScale(contentWidth: 0, availableWidth: 200), 1)
        XCTAssertEqual(WatermarkRenderer.fitScale(contentWidth: 100, availableWidth: 0), 1)
        XCTAssertEqual(WatermarkRenderer.fitScale(contentWidth: .infinity, availableWidth: 200), 1)
    }

    /// 실제로 그려서 확인한다 — 긴 줄이 좁은 이미지의 양쪽 가장자리까지 번지지 않는다(구 코드는 startX < 0).
    func testLongDetailedLineStaysInsideANarrowImage() throws {
        var settings = WatermarkSettings.default
        settings.showLogo = true
        settings.showLocation = true
        settings.opacity = 1.0
        let longInfo = WatermarkDiveInfo(depth: "18.5 m", duration: "45 min",
                                         location: "Seogwipo-si, Jeju Special Self-Governing Province, Republic of Korea",
                                         diveMode: "Scuba")
        let size = CGSize(width: 400, height: 800)
        let overlay = try XCTUnwrap(WatermarkRenderer().makeOverlay(size: size, scale: 1, settings: settings, diveInfo: longInfo))
        let cg = try XCTUnwrap(overlay.cgImage)

        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn, "비트맵 컨텍스트를 만들지 못했다")
        var minX = w, maxX = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 8 {
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }
        XCTAssertGreaterThan(maxX, minX, "워터마크가 그려지지 않았다")
        XCTAssertGreaterThan(minX, 2, "워터마크가 이미지 왼쪽 가장자리 밖으로 잘린다")
        XCTAssertLessThan(maxX, w - 3, "워터마크가 이미지 오른쪽 가장자리 밖으로 잘린다")
    }

    // MARK: - #91 내보내기 중 화면 잠김·백그라운드

    private final class KeepAliveProbe {
        var idle = false
        var idleWrites: [Bool] = []
        var begun = 0
        var ended: [UIBackgroundTaskIdentifier] = []
        var expiration: (@MainActor @Sendable () -> Void)?
    }

    private func makeKeepAlive(_ probe: KeepAliveProbe, center: NotificationCenter) -> VideoExportKeepAlive {
        VideoExportKeepAlive(
            readIdleTimerDisabled: { probe.idle },
            setIdleTimerDisabled: { probe.idle = $0; probe.idleWrites.append($0) },
            beginBackgroundTask: { handler in probe.begun += 1; probe.expiration = handler; return UIBackgroundTaskIdentifier(rawValue: 42) },
            endBackgroundTask: { probe.ended.append($0) },
            notificationCenter: center
        )
    }

    func testExportKeepsTheScreenAwakeAndRestoresThePreviousSetting() {
        for previous in [false, true] {
            let probe = KeepAliveProbe()
            probe.idle = previous
            let keepAlive = makeKeepAlive(probe, center: NotificationCenter())
            keepAlive.begin(onBackground: {})
            XCTAssertTrue(probe.idle, "내보내는 동안 화면 자동 잠금이 꺼지지 않는다 — 30초 뒤 잠겨 인코딩이 멈춘다")
            XCTAssertEqual(probe.begun, 1, "백그라운드 작업 시간을 요청하지 않는다")
            keepAlive.end()
            XCTAssertEqual(probe.idle, previous, "내보내기 뒤 사용자의 원래 자동 잠금 설정을 되돌리지 않는다")
            XCTAssertEqual(probe.ended, [UIBackgroundTaskIdentifier(rawValue: 42)], "백그라운드 작업을 끝내지 않는다(시스템이 앱을 죽인다)")
            keepAlive.end()
            XCTAssertEqual(probe.ended.count, 1, "end()를 두 번 부르면 작업을 두 번 끝낸다")
            XCTAssertFalse(keepAlive.isActive)
        }
    }

    func testEnteringTheBackgroundStopsTheExportExactlyOnce() async {
        let probe = KeepAliveProbe()
        let center = NotificationCenter()
        let keepAlive = makeKeepAlive(probe, center: center)
        var fired = 0
        let exp = expectation(description: "onBackground")
        keepAlive.begin(onBackground: { fired += 1; exp.fulfill() })
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await fulfillment(of: [exp], timeout: 2)
        XCTAssertEqual(fired, 1)
        // 만료가 뒤따라 와도 두 번 멈추지 않고, 작업은 반드시 끝낸다.
        probe.expiration?()
        XCTAssertEqual(fired, 1, "알림과 만료가 함께 오면 취소가 두 번 불린다")
        XCTAssertEqual(probe.ended, [UIBackgroundTaskIdentifier(rawValue: 42)], "만료 핸들러가 백그라운드 작업을 끝내지 않는다")
        keepAlive.end()
        XCTAssertEqual(probe.ended.count, 1)
    }

    func testExportErrorMessageExplainsAnInterruption() {
        let other = VideoProcessingError.processingFailed("x")
        XCTAssertEqual(VideoExportMessages.exportErrorMessage(for: other, backgrounded: true), "video.err.export_interrupted".localized)
        XCTAssertEqual(VideoExportMessages.exportErrorMessage(for: VideoProcessingError.cancelled, backgrounded: true),
                       "video.err.export_interrupted".localized, "백그라운드로 인한 취소를 '사용자가 취소'로 말한다")
        XCTAssertEqual(VideoExportMessages.exportErrorMessage(for: VideoProcessingError.cancelled, backgrounded: false),
                       "video.err.export_cancelled".localized)
        XCTAssertEqual(VideoExportMessages.exportErrorMessage(for: other, backgrounded: false), other.localizedDescription)
    }

    func testVideoExportIsWrappedInTheKeepAlive() throws {
        let vm = try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift")
        let export = compact(try body(of: "func exportVideo() async", in: vm))
        XCTAssertTrue(export.contains("keepAlive.begin(onBackground:"), "내보내기가 화면 잠금·백그라운드를 다루지 않는다")
        XCTAssertTrue(export.contains("defer { keepAlive.end() }"), "모든 종료 경로에서 자동 잠금 설정을 되돌려야 한다")
        XCTAssertTrue(export.contains("self.processingEngine.cancel()"), "백그라운드 진입 시 GPU·인코더 작업을 멈추지 않는다")
        XCTAssertTrue(export.contains("VideoExportMessages.exportErrorMessage(for: error, backgrounded: backgroundedDuringExport)"))
    }

    // MARK: - #92 영상 자동 보정 재실행

    func testVideoEditorDoesNotRerunAutoCorrectionOverSavedValues() {
        var auto = PhotoCorrectionParams()
        auto.correctionMode = .auto
        XCTAssertTrue(VideoEditorViewModel.shouldRunAutoCorrectionOnOpen(auto), "비어 있는 Auto 프로젝트는 자동 보정을 돌려야 한다")
        auto.redChannel = 0.2   // 자동 보정 뒤 사용자가 손본 값
        XCTAssertFalse(VideoEditorViewModel.shouldRunAutoCorrectionOnOpen(auto),
                       "저장된 값 위에 자동 보정을 다시 돌린다 — 손본 슬라이더가 열 때마다 사라진다")
        var manual = PhotoCorrectionParams()
        manual.correctionMode = .manual
        XCTAssertFalse(VideoEditorViewModel.shouldRunAutoCorrectionOnOpen(manual))
        manual.correctionMode = .depthBased
        XCTAssertFalse(VideoEditorViewModel.shouldRunAutoCorrectionOnOpen(manual))
    }

    func testVideoResetLeavesAutoModeSoItIsNotUndoneOnReopen() throws {
        let vm = try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift")
        let reset = compact(try body(of: "func resetParams()", in: vm))
        XCTAssertTrue(reset.contains("params.reset() params.correctionMode = .manual"),
                      "Reset이 Auto 모드로 남아, 다음에 열 때 자동 보정이 Reset을 되돌린다")
        let initBody = compact(try body(of: "init(project: VideoProject, viewModel: iPhoneDiveViewModel)", in: vm))
        XCTAssertTrue(initBody.contains("if Self.shouldRunAutoCorrectionOnOpen(params) {"))
        XCTAssertFalse(initBody.contains("if params.correctionMode == .auto {"), "모드만 보고 재실행하던 형태가 돌아왔다")
    }

    // MARK: - #93 배치 = 편집기

    func testBatchAutoKeepsTheProjectsIntensityAndManualWaterType() {
        var saved = PhotoCorrectionParams()
        saved.enhancementIntensity = .enhanced
        saved.autoWaterTypeDetection = false
        saved.waterType = .coldGreen
        saved.redChannel = -0.3
        let project = PhotoProject(originalImageID: "p.jpg", correctionParams: saved)

        var generated = PhotoCorrectionParams()   // generateAutoParams처럼 기본값(Natural)에서 시작
        generated.redChannel = 0.9
        generated.waterType = .tropical

        let auto = BatchProcessor.batchParams(mode: .auto, project: project, autoParams: generated, fallback: PhotoCorrectionParams())
        XCTAssertEqual(auto.enhancementIntensity, .enhanced, "배치 Auto가 저장된 보정 강도를 Natural로 덮는다")
        XCTAssertEqual(auto.waterType, .coldGreen, "수동으로 고른 수중환경을 자동 감지값으로 덮는다")
        XCTAssertFalse(auto.autoWaterTypeDetection)
        XCTAssertEqual(auto.redChannel, 0.9, "분석 결과 자체는 그대로 써야 한다")
        XCTAssertEqual(auto.correctionMode, .auto)

        var autoDetect = saved
        autoDetect.autoWaterTypeDetection = true
        let detected = BatchProcessor.batchParams(mode: .auto, project: PhotoProject(originalImageID: "p.jpg", correctionParams: autoDetect),
                                                  autoParams: generated, fallback: PhotoCorrectionParams())
        XCTAssertEqual(detected.waterType, .tropical, "자동 감지 프로젝트는 감지된 수중환경을 쓴다")

        XCTAssertEqual(BatchProcessor.batchParams(mode: .manual, project: project, autoParams: nil, fallback: PhotoCorrectionParams()),
                       saved, "배치 Manual은 프로젝트에 저장된 값을 그대로 쓴다")
    }

    func testBatchRendersWithTheEditorsIntensityProfile() throws {
        let bp = compact(try source("DiveComputer/PhotoEditor/BatchProcessor.swift"))
        XCTAssertTrue(bp.contains("engine.renderFullResolution(originalImage: image, params: paramsToApply.profileScaled())"),
                      "배치가 강도 프로파일 없이 원값으로 굽는다 — 편집기가 보여 준 것보다 붉고 거칠다")
        XCTAssertFalse(bp.contains("engine.renderFullResolution(originalImage: image, params: paramsToApply)"))

        // 결함 보고의 수치: Natural Auto red 0.9 → 0.405, Manual 대비 +0.6 → 캡 0.10.
        var auto = PhotoCorrectionParams()
        auto.correctionMode = .auto
        auto.redChannel = 0.9
        XCTAssertEqual(auto.profileScaled().redChannel, 0.405, accuracy: 1e-9)
        var manual = PhotoCorrectionParams()
        manual.correctionMode = .manual
        manual.contrast = 0.6
        XCTAssertEqual(manual.profileScaled().contrast, 0.10, accuracy: 1e-9)
    }

    func testBatchWatermarkReceivesTheLinkedDiveLog() throws {
        let bp = compact(try source("DiveComputer/PhotoEditor/BatchProcessor.swift"))
        XCTAssertTrue(bp.contains("let linkedLog = project.linkedDiveLogID.flatMap { id in diveLogLookup?(id) }"))
        XCTAssertTrue(bp.contains("let diveInfo = linkedLog.map { WatermarkDiveInfo.from($0) }"))
        XCTAssertTrue(bp.contains("watermarker.apply(to: finalImage, settings: effectiveWatermark, diveInfo: diveInfo, log: diveLog)"),
                      "배치 워터마크가 여전히 로그 없이 굽는다 — '상세'·'다이브 카드'가 'DiveCore' 한 줄로 강등된다")
        let view = compact(try source("DiveComputer/PhotoEditor/BatchProcessingView.swift"))
        XCTAssertTrue(view.contains("diveLogLookup: { id in viewModel.logs.first(where: { $0.id == id }) }"),
                      "배치 화면이 로그를 찾아 주지 않는다")
    }

    // MARK: - #94 프리다이빙 로그의 보정 수심

    func testCorrectionDepthUsesMaxDepthForFreediveSessions() {
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 12, maxDepth: 18, isFreedive: false), 12, "스쿠버는 평균 수심 그대로")
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 0, maxDepth: 32, isFreedive: true), 32,
                       "프리다이빙 세션(avgDepth 항상 0)이 0 m 보정이 된다")
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 0, maxDepth: 18, isFreedive: false), 18, "평균 수심이 없는 로그")
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 0.05, maxDepth: 9, isFreedive: false), 9)
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 0, maxDepth: 0, isFreedive: true), 0, "STA(수심 없음)")
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: .nan, maxDepth: .nan, isFreedive: false), 0)
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(avgDepth: 0, maxDepth: -3, isFreedive: true), 0)

        let session = log(avg: 0, max: 32, mode: .freedive)
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(for: session), 32)
        XCTAssertGreaterThan(DepthCorrectionModel.calculate(avgDepth: DepthCorrectionModel.correctionDepth(for: session)).redChannel, 0.1,
                             "32 m 세션의 수심 보정이 사실상 무보정이다")
        XCTAssertEqual(DepthCorrectionModel.correctionDepth(for: log(avg: 12, max: 18, mode: .scuba)), 12)
    }

    func testDepthModeCardAndCorrectionUseTheSameDepth() throws {
        let vm = compact(try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift"))
        XCTAssertTrue(vm.contains("avgDepth: DepthCorrectionModel.correctionDepth(for: diveLog),"))
        XCTAssertFalse(vm.contains("avgDepth: diveLog.avgDepth,"), "수심 보정이 여전히 avgDepth를 직접 쓴다")
        let view = try source("DiveComputer/PhotoEditor/PhotoEditorView.swift")
        let card = compact(try body(of: "private func linkedLogCard(log: DiveLog) -> some View", in: view))
        XCTAssertTrue(card.contains("let depth = DepthCorrectionModel.correctionDepth(for: log)"))
        XCTAssertFalse(card.contains("log.avgDepth"), "카드가 보정에 쓰지 않은 수심(avgDepth)을 보여 준다")
    }

    // MARK: - #95 사진 보관함 저장 결과

    func testExportSuccessLineSaysPhotosOnlyWhenItWasSavedThere() throws {
        XCTAssertEqual(VideoExportMessages.exportSuccessLine(savedToPhotos: true), "video.export_success".localized)
        XCTAssertEqual(VideoExportMessages.exportSuccessLine(savedToPhotos: false), "video.export_success_local".localized)
        XCTAssertEqual(VideoExportMessages.photosDeniedWarning, "batch.warn.photos_denied".localized)
        for loc in Self.locales {
            XCTAssertNotEqual(try value("video.export_success", loc), try value("video.export_success_local", loc),
                              "\(loc): 저장 실패 시에도 같은 '사진 앱에 저장됨' 문장이 나온다")
        }

        let vm = try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift")
        XCTAssertFalse(vm.contains("\"Photos permission denied\""), "권한 거부가 영어 리터럴로 이중 포장된다")
        let export = try body(of: "func exportVideo() async", in: vm)
        let save = try XCTUnwrap(export.range(of: "await saveVideoToPhotoLibrary(outputURL)"))
        let success = try XCTUnwrap(export.range(of: "exportSuccess = true"))
        XCTAssertLessThan(save.lowerBound, success.lowerBound, "사진 저장을 시도하기 전에 성공(사진 앱에 저장됨)을 표시한다")
        let viewSrc = compact(try source("DiveComputer/PhotoEditor/VideoEditorView.swift"))
        XCTAssertTrue(viewSrc.contains("VideoExportMessages.exportSuccessLine(savedToPhotos: editorVM.exportSavedToPhotos)"))
    }

    // MARK: - #96 낡은 사본이 결과를 덮지 않는다

    func testStalePhotoEditorDoesNotOverwriteABatchResult() {
        var latest = PhotoProject(originalImageID: "p.jpg", editedImageID: "batch_edited.jpg", upscaleRatio: 2)
        latest.correctionParams.redChannel = 0.4
        var stale = PhotoProject(id: latest.id, originalImageID: "p.jpg", editedImageID: nil, upscaleRatio: 1)
        stale.correctionParams.redChannel = -0.2
        stale.watermarkSettings.style = .logoOnly

        let merged = PhotoEditorViewModel.mergingEditorFields(of: stale, onto: latest, includeExportResult: false)
        XCTAssertEqual(merged.editedImageID, "batch_edited.jpg", "편집기의 낡은 사본이 배치 편집본을 지운다")
        XCTAssertEqual(merged.upscaleRatio, 2)
        XCTAssertEqual(merged.correctionParams.redChannel, -0.2, "편집기에서 바꾼 보정값은 저장돼야 한다")
        XCTAssertEqual(merged.watermarkSettings.style, .logoOnly)

        var exported = stale
        exported.editedImageID = "editor_edited.jpg"
        exported.upscaleRatio = 4
        let own = PhotoEditorViewModel.mergingEditorFields(of: exported, onto: latest, includeExportResult: true)
        XCTAssertEqual(own.editedImageID, "editor_edited.jpg", "이 세션에서 내보낸 편집본은 저장돼야 한다")
        XCTAssertEqual(own.upscaleRatio, 4)
    }

    func testStaleVideoEditorDoesNotOverwriteAFinishedExport() {
        var latest = VideoProject(originalVideoURL: "v.mov", editedVideoURL: "v_processed.mp4", processingStatus: .completed)
        latest.correctionParams.redChannel = 0.3
        var stale = VideoProject(id: latest.id, originalVideoURL: "v.mov", editedVideoURL: nil, processingStatus: .exporting)
        stale.correctionParams.redChannel = 0.1
        stale.targetResolution = .hd1080
        stale.watermarkSettings.style = .logoOnly

        let merged = VideoEditorViewModel.mergingEditorFields(of: stale, onto: latest)
        XCTAssertEqual(merged.processingStatus, .completed, "다시 연 화면이 떠나며 .exporting을 되써 넣는다 — 스피너가 세션 내내 남는다")
        XCTAssertEqual(merged.editedVideoURL, "v_processed.mp4", "끝난 내보내기의 'Play Corrected'가 사라진다")
        XCTAssertEqual(merged.correctionParams.redChannel, 0.1)
        XCTAssertEqual(merged.targetResolution, .hd1080)
        XCTAssertEqual(merged.watermarkSettings.style, .logoOnly)
    }

    func testEditorsPersistByMergingNotBySnapshot() throws {
        let photoView = compact(try source("DiveComputer/PhotoEditor/PhotoEditorView.swift"))
        XCTAssertFalse(photoView.contains("viewModel.updatePhotoProject(editorVM.project)"),
                       "사진 편집기가 스냅샷을 통째로 쓴다 — 열려 있던 사이 배치 결과가 덮인다")
        XCTAssertTrue(photoView.contains("let changed = editorVM.saveProject() if changed || editorVM.hasUnpersistedExport {"),
                      "바뀐 것이 없어도 저장소를 쓴다")
        XCTAssertTrue(photoView.contains("viewModel.updatePhotoProject(editorVM.persistableProject(latest: storedProject))"))

        let videoVM = compact(try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift"))
        XCTAssertFalse(videoVM.contains("viewModel?.updateVideoProject(project)"),
                       "영상 편집기가 스냅샷을 통째로 쓰는 경로가 남아 있다")
        XCTAssertTrue(videoVM.contains("persistMerged { $0.processingStatus = .exporting }"),
                      "진행 중 상태를 저장소에 바로 쓰지 않아 다시 연 화면이 알 수 없다")
        XCTAssertTrue(videoVM.contains("projectID: project.id"), "엔진이 어느 프로젝트를 내보내는지 모른다")
        let engine = compact(try source("DiveComputer/PhotoEditor/VideoProcessingEngine.swift"))
        XCTAssertTrue(engine.contains("@Published private(set) var activeProjectID: UUID?"))
        XCTAssertTrue(engine.contains("isProcessing = false activeProjectID = nil"), "끝난 뒤에도 활성 프로젝트가 남는다")
    }

    // MARK: - #97 Depth로 돌아오면 수심 보정 재적용

    func testReturningToDepthModeReappliesTheLinkedLog() {
        let vm = PhotoEditorViewModel(project: PhotoProject(originalImageID: "audit21-g6-missing.jpg"))
        let linked = log(avg: 15, max: 22, mode: .scuba)
        vm.linkedDiveLog = linked

        XCTAssertFalse(vm.selectCorrectionMode(.manual))
        vm.params.redChannel = 0.9
        vm.params.contrast = 0.6

        XCTAssertFalse(vm.selectCorrectionMode(.depthBased), "로그가 연결돼 있는데 선택 시트를 연다")
        let expected = DepthCorrectionModel.calculate(avgDepth: 15, waterTempAvg: 24, waterType: vm.params.waterType)
        XCTAssertEqual(vm.correctionMode, .depthBased)
        XCTAssertEqual(vm.params.redChannel, expected.redChannel, accuracy: 1e-9,
                       "Depth로 돌아왔는데 직전 모드의 값이 남아 있다 — 카드는 수심 보정이라고 말한다")
        XCTAssertEqual(vm.params.contrast, expected.contrast, accuracy: 1e-9)

        // 이미 Depth인데 다시 누르면 미세 조정을 지우지 않는다.
        vm.params.redChannel = 0.33
        XCTAssertFalse(vm.selectCorrectionMode(.depthBased))
        XCTAssertEqual(vm.params.redChannel, 0.33, "Depth 탭을 다시 누르면 미세 조정 슬라이더가 초기화된다")

        let unlinked = PhotoEditorViewModel(project: PhotoProject(originalImageID: "audit21-g6-missing.jpg"))
        XCTAssertTrue(unlinked.selectCorrectionMode(.depthBased), "연결된 로그가 없으면 선택 시트를 열어야 한다")
    }

    // MARK: - #98 폭 넘침 (UIFont 실측)

    func testWatermarkStylesScrollAndTheFixedPartsLeaveRoomForAPill() throws {
        let view = try source("DiveComputer/PhotoEditor/PhotoEditorView.swift")
        let bar = compact(try body(of: "private var watermarkOptionsBar: some View", in: view))
        let scroll = try XCTUnwrap(bar.range(of: "ScrollView(.horizontal, showsIndicators: false)"),
                                   "스타일 캡슐이 가로 스크롤에 있지 않다 — 11개 로케일에서 줄이 넘친다")
        let styles = try XCTUnwrap(bar.range(of: "ForEach(WatermarkStyle.allCases)"))
        XCTAssertLessThan(scroll.lowerBound, styles.lowerBound)
        XCTAssertTrue(bar.contains("Text(style.localizedName) .font(DiveTypography.Phone.microLabel) .lineLimit(1) .fixedSize()"),
                      "캡슐 글자가 줄바꿈되거나 잘릴 수 있다")

        // 375pt 폰: 좌우 패딩 24×2, premiumCard(.compact) 14×2.
        let row: CGFloat = 375 - 48 - 28
        let micro = font(.caption1, .medium)
        for loc in Self.locales {
            let logo = symbolWidth("checkmark.seal.fill", micro) + 2 + width(try value("photo.watermark.logo_toggle", loc), micro)
            let pill = symbolWidth(WatermarkStyle.minimal.icon, micro) + 2 + width(try value("photo.watermark.style.minimal", loc), micro) + 16
            XCTAssertLessThanOrEqual(logo + 8 + pill, row, "\(loc): 로고 토글이 스크롤 영역에 캡슐 하나 들어갈 자리도 남기지 않는다")
        }
    }

    func testStudioPhotoHeaderStacksWhenItDoesNotFit() throws {
        let studio = try source("DiveComputer/PhotoEditor/StudioTabView.swift")
        let section = compact(try body(of: "private var photoSection: some View", in: studio))
        XCTAssertTrue(section.contains("ViewThatFits(in: .horizontal) {"), "사진 헤더가 한 줄 고정이다 — de/es/ru/tr에서 넘친다")

        // 세로로 쌓은 대안이 375pt 폰의 327pt에 들어가야 한다.
        let column: CGFloat = 375 - 48
        let caption = font(.caption1, .medium)
        let header = font(.footnote, .semibold)
        let bordered: CGFloat = 2 * 14   // .bordered 가로 여백(보수적)
        for loc in Self.locales {
            let title = symbolWidth("photo.fill", caption) + 6 + width(try value("studio.section.photo", loc), header)
            XCTAssertLessThanOrEqual(title, column, "\(loc): 사진 섹션 제목이 한 줄에 들어가지 않는다")
            let batch = symbolWidth("square.stack.3d.up.fill", caption) + 8 + width(try value("studio.batch", loc), caption) + bordered
            let importW = symbolWidth("plus", caption) + 8 + width(try value("studio.import", loc), caption) + bordered
            XCTAssertLessThanOrEqual(batch + 8 + importW, column, "\(loc): 쌓은 헤더의 버튼 줄도 넘친다")
        }
    }

    func testVideoPlayRowStacksWhenItDoesNotFit() throws {
        let view = try source("DiveComputer/PhotoEditor/VideoEditorView.swift")
        let row = compact(try body(of: "private var playbackSection: some View", in: view))
        XCTAssertTrue(row.contains("ViewThatFits(in: .horizontal) {"), "재생 버튼 줄이 한 줄 고정이다 — ru에서 넘친다")

        let column: CGFloat = 375 - 48
        let label = font(.footnote, .semibold)
        for loc in Self.locales {
            for (key, icon) in [("video.play_original", "play.circle"), ("video.play_exported", "play.circle.fill")] {
                let w = symbolWidth(icon, label) + 4 + width(try value(key, loc), label) + 24
                XCTAssertLessThanOrEqual(w, column, "\(loc): \(key) 버튼 하나도 한 줄에 들어가지 않는다")
            }
        }
    }

    // MARK: - #99/#106 영어 조각

    func testIntensityNamesAreLocalizedAndFitTheirColumn() throws {
        let model = try source("DiveComputer/PhotoEditor/PhotoProjectModel.swift")
        XCTAssertFalse(model.contains("return \"Natural\""), "강도 이름이 영어 리터럴이다")
        XCTAssertEqual(EnhancementIntensity.natural.localizedName, "photo.intensity.natural".localized)
        XCTAssertEqual(EnhancementIntensity.balanced.localizedName, "photo.intensity.balanced".localized)
        XCTAssertEqual(EnhancementIntensity.enhanced.localizedName, "photo.intensity.enhanced".localized)

        // 세 칸 균등 분할(375pt 폰: 좌우 24×2, 간격 8×2) — 줄바꿈 없이 들어가야 한다.
        let column: CGFloat = (375 - 48 - 16) / 3
        let label = font(.footnote, .semibold)
        for loc in Self.locales {
            for key in ["photo.intensity.natural", "photo.intensity.balanced", "photo.intensity.enhanced"] {
                XCTAssertLessThanOrEqual(width(try value(key, loc), label), column, "\(loc): \(key)가 칸을 넘는다")
            }
        }
    }

    func testVideoResolutionOriginalIsTranslated() {
        XCTAssertEqual(VideoResolution.original.localizedName, "photo.original".localized)
        XCTAssertNotEqual(VideoResolution.original.localizedName, "original", "첫 해상도 선택지가 소문자 rawValue다")
        XCTAssertEqual(VideoResolution.hd1080.localizedName, "1080p")
        XCTAssertEqual(VideoResolution.uhd4k.localizedName, "4K")
    }

    func testRedLossLineAndDurationAreLocalized() throws {
        let view = compact(try source("DiveComputer/PhotoEditor/PhotoEditorView.swift"))
        XCTAssertFalse(view.contains("Text(\"Red \\("), "'Red N% absorbed' 영어 조각이 남아 있다")
        XCTAssertTrue(view.contains("Text(DepthCorrectionModel.redLossText(depth: depth))"))
        XCTAssertFalse(view.contains("return \"\\(minutes)min\""), "로그 선택 시트의 '45min'이 영어 고정이다")
        XCTAssertTrue(view.contains("return \"\\(minutes) \\(\"unit.min\".localized)\""))

        let fr = Locale(identifier: "fr_FR")
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        formatter.locale = fr
        let pct = try XCTUnwrap(formatter.string(from: NSNumber(value: Double(DepthCorrectionModel.redLossPercentage(depth: 10)) / 100)))
        XCTAssertTrue(DepthCorrectionModel.redLossText(depth: 10, locale: fr).contains(pct), "퍼센트가 로케일 형식을 따르지 않는다")

        for loc in Self.locales {
            let fmt = try value("photo.depth.red_absorbed_fmt", loc)
            XCTAssertEqual(fmt.components(separatedBy: "%@").count - 1, 1, "\(loc): red_absorbed_fmt의 %@가 하나가 아니다")
        }
        XCTAssertFalse(try value("photo.depth.red_loss", "ko").contains("Red"), "ko 문장에 영어 'Red'가 섞여 있다")
    }

    func testVideoEngineStatusAndErrorDetailsAreLocalized() throws {
        let engine = try source("DiveComputer/PhotoEditor/VideoProcessingEngine.swift")
        let code = compact(engine)
        for lit in ["\"Preparing...\"", "\"Processing frames...\"", "\"Copying audio...\"", "\"Finalizing...\"", "\"Complete\"",
                    "\"invalid or indefinite video duration\"", "\"Frame decode failed (no image buffer)\"",
                    "\"Pixel buffer pool unavailable\"", "\"Reader: ", "\"Writer: ", "\"Reader error: ",
                    "\"Writer failed\"", "\"Frame append failed\"", "\"Audio append failed\"", "\"Finalize failed\""] {
            XCTAssertFalse(code.contains(lit), "VideoProcessingEngine에 화면에 나오는 영어 리터럴이 남아 있다: \(lit)")
        }
        for key in ["video.status.preparing", "video.status.frames", "video.status.audio", "video.status.finalizing",
                    "video.status.complete", "video.err.duration", "video.err.frame"] {
            XCTAssertTrue(engine.contains("\"\(key)\".localized"), "\(key)를 쓰지 않는다")
        }
    }

    // MARK: - #100 영상 가져오기 실패·진행

    func testVideoImportFailuresAreSurfacedAndProgressIsShown() throws {
        XCTAssertEqual(VideoImportFailure.load.messageKey, "studio.import_failed_video_load")
        XCTAssertEqual(VideoImportFailure.copy.messageKey, "studio.import_failed_video")

        let picker = compact(try source("DiveComputer/PhotoEditor/VideoImportPicker.swift"))
        XCTAssertFalse(picker.contains("[weak self] url, error in"),
                       "시트가 닫힌 뒤 코디네이터가 풀리면 성공한 복사본까지 버려진다")
        XCTAssertTrue(picker.contains("self.parent.onFailure(.load)"), "불러오기 실패가 dlog에만 남는다")
        XCTAssertTrue(picker.contains("self.parent.onFailure(.copy)"), "복사 실패가 dlog에만 남는다")
        XCTAssertTrue(picker.contains("parent.onLoadStarted()"), "불러오기 시작을 알리지 않는다 — 진행 표시가 없다")

        let studio = compact(try source("DiveComputer/PhotoEditor/StudioTabView.swift"))
        XCTAssertTrue(studio.contains("onLoadStarted: { isImportingVideo = true }"))
        XCTAssertTrue(studio.contains("importFailureMessage = failure.messageKey.localized"))
        XCTAssertTrue(studio.contains("if isImportingVideo { importingVideoRow }"))
        XCTAssertTrue(studio.contains("vm.addVideoProject(project) isImportingVideo = false"), "가져오기가 끝나도 진행 표시가 남는다")
    }

    // MARK: - #101 로그가 없을 때 Depth 시트

    func testDiveLogPickerExplainsWhenThereAreNoLogs() throws {
        let view = try source("DiveComputer/PhotoEditor/PhotoEditorView.swift")
        let sheet = compact(try body(of: "private var diveLogPickerSheet: some View", in: view))
        XCTAssertTrue(sheet.contains("if viewModel.logs.isEmpty { EmptyStateView("), "로그가 없으면 빈 목록만 뜬다")
        XCTAssertTrue(sheet.contains("\"photo.depth.no_logs_title\".localized"))
        XCTAssertTrue(sheet.contains("\"photo.depth.no_logs_message\".localized"))
    }

    // MARK: - #102/#111 VoiceOver

    func testSelectionPillsExposeTheSelectedTrait() throws {
        let photo = try source("DiveComputer/PhotoEditor/PhotoEditorView.swift")
        // 모드 · 강도 · 수중환경 · 업스케일 · 워터마크 스타일
        XCTAssertEqual(photo.components(separatedBy: ".accessibilityAddTraits(isSelected ? .isSelected : [])").count - 1, 5,
                       "선택 캡슐 중 VoiceOver에 선택 상태가 없는 것이 있다")
        XCTAssertTrue(photo.contains(".accessibilityAddTraits(isAuto ? .isSelected : [])"))
        XCTAssertTrue(photo.contains(".accessibilityAddTraits(!isAuto ? .isSelected : [])"))
        let video = try source("DiveComputer/PhotoEditor/VideoEditorView.swift")
        XCTAssertTrue(video.contains(".accessibilityAddTraits(editorVM.project.targetResolution == resolution ? .isSelected : [])"))
        XCTAssertTrue(video.contains(".accessibilityAddTraits(editorVM.watermarkSettings.style == style ? .isSelected : [])"))
        let batch = try source("DiveComputer/PhotoEditor/BatchProcessingView.swift")
        XCTAssertTrue(batch.contains(".accessibilityAddTraits(upscaleRatio == ratio ? .isSelected : [])"))
    }

    func testSlidersAndIconButtonsHaveNames() throws {
        let photo = compact(try source("DiveComputer/PhotoEditor/PhotoEditorView.swift"))
        XCTAssertTrue(photo.contains("Slider(value: value, in: range) .tint(color) .accessibilityLabel(Text(label)) .accessibilityValue(Text(valueText))"),
                      "사진 보정 슬라이더에 이름·표시값이 없다 — VoiceOver가 0을 '50%'로 읽는다")
        XCTAssertTrue(photo.contains(".accessibilityLabel(\"a11y.more_options\".localized)"), "툴바 메뉴에 이름이 없다")
        XCTAssertTrue(photo.contains(".accessibilityLabel(\"photo.depth.select_log\".localized)"), "로그 다시 연결 버튼에 이름이 없다")

        let video = compact(try source("DiveComputer/PhotoEditor/VideoEditorView.swift"))
        XCTAssertTrue(video.contains(".accessibilityLabel(Text(label)) .accessibilityValue(Text(UnitConversion.decimal(value.wrappedValue, fractionDigits: 2)))"),
                      "영상 보정 슬라이더에 이름·표시값이 없다")
        XCTAssertTrue(video.contains(".accessibilityLabel(\"general.close\".localized)"), "영상 플레이어 닫기 버튼에 이름이 없다")

        let studio = try source("DiveComputer/PhotoEditor/StudioTabView.swift")
        XCTAssertEqual(studio.components(separatedBy: ".accessibilityLabel(\"photo.delete\".localized)").count - 1, 2,
                       "편집 모드 삭제 버튼(사진·영상)을 VoiceOver가 '닫기'로 읽는다")
    }

    // MARK: - 새 문자열 / 재사용 키: 14개 로케일

    func testNewAndReusedKeysExistInEveryLocaleWithMatchingSpecifiers() throws {
        let keys = [
            "photo.intensity.natural", "photo.intensity.balanced", "photo.intensity.enhanced",
            "photo.depth.red_absorbed_fmt", "photo.depth.no_logs_title", "photo.depth.no_logs_message",
            "video.status.preparing", "video.status.frames", "video.status.audio", "video.status.finalizing", "video.status.complete",
            "video.export_success_local", "video.err.duration", "video.err.frame", "video.err.export_interrupted",
            "studio.import_failed_video_load", "studio.importing_video",
            // 재사용
            "photo.delete", "general.close", "a11y.more_options", "photo.depth.select_log", "photo.original", "unit.min",
            "batch.warn.photos_denied", "video.export_success",
        ]
        func specifiers(_ s: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: "%(\\d+\\$)?[@dfs]")
            return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }.sorted()
        }
        for key in keys {
            let en = try value(key, "en")
            for loc in Self.locales {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc): \(key)가 비어 있다")
                XCTAssertEqual(specifiers(v), specifiers(en), "\(loc): \(key)의 형식 지정자가 en과 다르다")
            }
        }
    }
}
