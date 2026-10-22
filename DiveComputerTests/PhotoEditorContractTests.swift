//
//  PhotoEditorContractTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 사진·영상 편집기. 이번 세션의 어떤 감사도 보지 않았던 서브시스템이다.
//
//  P1  자동/AI/수심 보정이 사용자가 고른 보정 강도(EnhancementIntensity)를 **소리 없이 Natural로**
//      되돌렸다. generateAutoParams / DepthCorrectionModel.calculate는 `var params = PhotoCorrectionParams()`로
//      시작하므로 강도가 항상 기본값이고, 결과를 통째로 대입하면 화면의 세그먼트 컨트롤(같은 값에 바인딩)이
//      눈앞에서 되돌아간다. 영상 쪽은 이미 보존하고 있어 의도가 아니라 누락이었다.
//  P2  중단된 내보내기의 .exporting 상태가 영속되고 로드 시 정리되지 않아, 스튜디오 목록에
//      **가짜 진행 스피너가 영원히** 남았다(앱 전체에 beginBackgroundTask 0건이라 긴 인코딩 중
//      백그라운드 진입/jetsam이면 완료 콜백이 실행되지 않는다).
//  P3  임포트 저장 실패가 어떤 사용자 피드백도 없이 버려졌다 — 피커는 이미 닫혀 있어
//      '실패'와 '아직 처리 중'을 구분할 수 없었다.
//  P4  배치·영상 처리의 상태·오류 문자열이 화면에 그대로 나오는데 하드코딩 영어였다.
//  P5  싱글턴 엔진의 전역 취소 플래그 — 두 번째 영상의 취소가 첫 번째의 진행 중 내보내기를 파괴했다.
//

import XCTest
@testable import DiveComputer

final class PhotoEditorContractTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// P1. 세 보정 경로 모두 사용자 강도를 보존해야 한다.
    func testP1_allCorrectionPathsPreserveUserIntensity() throws {
        let vm = try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift")
        XCTAssertTrue(vm.contains("autoParams.enhancementIntensity = preservedIntensity"),
                      "자동 보정이 사용자 강도를 되돌리지 않는다")
        XCTAssertTrue(vm.contains("params.enhancementIntensity = preservedIntensity"),
                      "수심 보정이 사용자 강도를 되돌리지 않는다")
        XCTAssertTrue(vm.contains("autoParams.enhancementIntensity = params.enhancementIntensity"),
                      "AI 파이프라인이 사용자 강도를 되돌리지 않는다")
        // 전제: 생성 함수는 여전히 기본값으로 시작한다(그래서 보존이 필요하다).
        XCTAssertEqual(PhotoCorrectionParams().enhancementIntensity, .natural,
                       "기본 강도가 바뀌었다 — P1의 근거를 재검토할 것")
    }

    /// P2. 진행 중 상태는 로드 시 idle로 정리돼야 한다(프로세스가 죽으면 진행 중일 수 없다).
    func testP2_transientExportStatusIsClearedOnLoad() throws {
        let vm = try source("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertTrue(vm.contains("p.processingStatus == .exporting || p.processingStatus == .processing"),
                      "중단된 내보내기 상태를 정리하지 않는다 — 가짜 진행 스피너가 영원히 남는다")
        XCTAssertTrue(vm.contains("|| p.processingStatus == .importing"),
                      ".importing도 함께 정리해야 한다(같은 부류의 일시 상태)")
    }

    /// P3. 임포트 실패가 사용자에게 보여야 한다.
    func testP3_importFailureIsSurfaced() throws {
        let studio = try source("DiveComputer/PhotoEditor/StudioTabView.swift")
        XCTAssertTrue(studio.contains("importFailureMessage"),
                      "임포트 실패를 담을 상태가 없다")
        XCTAssertTrue(studio.contains("studio.import_failed_title"),
                      "임포트 실패 알럿이 없다 — 같은 파일의 다른 실패 경로와 비대칭이다")
        XCTAssertFalse(studio.contains("continue   // 저장 실패 이미지는 프로젝트 미생성 — 기존 동작 보존."),
                       "사진 저장 실패를 조용히 넘기는 옛 경로가 남아 있다")
    }

    /// P4. 배치·영상 문자열에 영어 리터럴이 남아 있지 않아야 한다.
    func testP4_batchAndVideoStringsAreLocalized() throws {
        let batch = try source("DiveComputer/PhotoEditor/BatchProcessor.swift")
        for lit in ["\"Failed to load original\"", "\"Correction failed\"", "\"Save failed\"",
                    "\"Saved local only, Photos export failed\""] {
            XCTAssertFalse(batch.contains(lit), "BatchProcessor에 영어 리터럴이 남아 있다: \(lit)")
        }
        let engine = try source("DiveComputer/PhotoEditor/VideoProcessingEngine.swift")
        for lit in ["\"No video track found\"", "\"Invalid video dimensions\"", "\"Processing cancelled\""] {
            XCTAssertFalse(engine.contains(lit), "VideoProcessingEngine에 영어 리터럴이 남아 있다: \(lit)")
        }
        let videoVM = try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift")
        XCTAssertFalse(videoVM.contains("\"Original video not found\""),
                       "VideoEditorViewModel에 영어 리터럴이 남아 있다")
    }

    /// P5. 동시 내보내기를 막아야 한다(전역 취소 플래그가 서로를 파괴하지 않게).
    func testP5_engineRejectsConcurrentProcessing() throws {
        let engine = try source("DiveComputer/PhotoEditor/VideoProcessingEngine.swift")
        XCTAssertTrue(engine.contains("guard !isProcessing else {"),
                      "동시 실행 가드가 없다 — 두 번째 영상의 state.reset()이 첫 번째의 취소 요청을 지운다")
        XCTAssertTrue(engine.contains("video.err.busy"),
                      "거절 사유가 사용자에게 전달되지 않는다")
    }
}
