//
//  PhotoExportDownscaleTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 3라운드) — 무음 축소는 알리되, 알림이 상시화되면 안 된다.
//
//  배치 경로는 입력이 메모리 보호로 줄어들면 경고를 띄우는데 **편집기 단일 내보내기만 무음**이었다.
//  24 MP 초과 원본이 말없이 줄어든 채 저장되고, 사용자는 사진 앱에서 원본과 나란히 놓고서야 안다.
//  (앱 저장소의 원본 JPEG은 보존되므로 데이터 유실이 아니라 '무음 품질 저하 + 경로 간 비대칭'이다.)
//
//  ⚠️ 다만 발견이 제안한 판정(`max(원본변) > decodeMaxDimension + 1`)을 그대로 쓰면 5712 → 5655 같은
//     **1 % 축소에서도 참**이 되어, 아이폰 기본 24 MP 사진을 x1로 내보내는 거의 모든 사용자에게 뜬다.
//     눈에 보이지 않는 차이로 경고를 상시화하면 진짜 큰 축소(48 MP → 선형 71 %)를 아무도 읽지 않는다.
//     그래서 선형 5 % 초과로 좁히고, **같은 상수를 두 경로가 공유**한다 — 임계가 갈리면 같은 사진이
//     화면마다 다르게 말한다.
//
//  ⚠️ test 메서드에는 인자를 달지 않는다 — XCTest가 발견하지 못해 조용히 실행되지 않는다(CLAUDE.md).
//

import XCTest
@testable import DiveComputer

final class PhotoExportDownscaleTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 실제 판정과 같은 식 — 소스의 함수와 상수를 그대로 호출한다(모델 복제가 아니다).
    private func warns(_ width: CGFloat, _ height: CGFloat, _ ratio: UpscaleRatio) -> Bool {
        let cap = BatchProcessor.calculateSafeDecodeMaxDimension(
            originalSize: CGSize(width: width, height: height), requestedRatio: ratio)
        return cap < max(width, height) * BatchProcessor.meaningfulDownscaleRatio
    }

    // MARK: - 임계는 조용해야 할 때 조용하고, 울려야 할 때 울린다

    /// 아이폰이 실제로 찍는 사진에서는 뜨지 않는다 — 여기서 뜨면 경고가 배경소음이 된다.
    func testOrdinaryPhonePhotosDoNotWarn() {
        XCTAssertFalse(warns(4032, 3024, .x1), "12 MP(구형 아이폰 기본)에서 축소 경고가 뜬다")
        XCTAssertFalse(warns(5712, 4284, .x1), "24 MP(아이폰 15 Pro 이후 기본)에서 축소 경고가 뜬다")
    }

    /// 실제로 크게 줄어드는 경우에는 반드시 알린다(48 MP → 선형 약 70 %).
    func testGenuinelyLargeDownscalesDoWarn() {
        XCTAssertTrue(warns(8064, 6048, .x1), "48 MP 원본이 절반 이하로 줄어드는데 알리지 않는다")
        let cap = BatchProcessor.calculateSafeDecodeMaxDimension(
            originalSize: CGSize(width: 8064, height: 6048), requestedRatio: .x1)
        XCTAssertLessThan(cap / 8064.0, 0.80, "48 MP 축소폭이 예상(선형 ~70 %)과 다르다 — 임계를 재검토하라")
    }

    /// 발견이 제안한 임계를 그대로 썼다면 24 MP에서도 떴다는 것을 수치로 남긴다.
    /// 이 단언이 없으면 위 테스트가 무엇을 막고 있는지 알 수 없다.
    func testTheNaiveThresholdWouldHaveFiredOnOrdinaryPhotos() {
        let side: CGFloat = 5712
        let cap = BatchProcessor.calculateSafeDecodeMaxDimension(
            originalSize: CGSize(width: side, height: 4284), requestedRatio: .x1)
        XCTAssertTrue(cap > side * BatchProcessor.meaningfulDownscaleRatio,
                      "24 MP가 5 % 임계 안에 들어오지 않는다 — 이 서술의 전제가 깨졌다")
        XCTAssertTrue(cap < side - 1,
                      """
                      24 MP에서 상한이 원본 최대변보다 작지 않다 — 그렇다면 발견이 제안한 \
                      `> decodeMaxDimension + 1` 판정이 상시 발화한다는 근거가 성립하지 않으므로 \
                      임계 완화의 정당성을 다시 확인해야 한다.
                      """)
    }

    // MARK: - 두 경로가 같은 임계를 쓴다

    func testBothExportPathsShareOneThreshold() throws {
        let bp = compact(try source("DiveComputer/PhotoEditor/BatchProcessor.swift"))
        let pe = compact(try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift"))

        XCTAssertTrue(bp.contains("nonisolated static let meaningfulDownscaleRatio: CGFloat = 0.95"),
                      "공유 임계 상수가 없다")
        XCTAssertTrue(bp.contains("decodeMaxDimension < max(sourcePixelSize.width, sourcePixelSize.height) * meaningfulDownscaleRatio"),
                      "배치가 공유 임계를 쓰지 않는다")
        XCTAssertFalse(bp.contains("max(sourcePixelSize.width, sourcePixelSize.height) > decodeMaxDimension + 1"),
                       "1 % 축소에도 발화하던 판정이 남아 있다 — 24 MP 사진 대부분에서 경고가 뜬다")
        XCTAssertTrue(pe.contains("cap < max(size.width, size.height) * BatchProcessor.meaningfulDownscaleRatio"),
                      "편집기가 배치와 같은 임계를 쓰지 않는다 — 같은 사진이 화면마다 다르게 말한다")
    }

    func testTheEditorAnnouncesTheDownscaleOnItsWarningChannel() throws {
        let pe = compact(try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift"))
        XCTAssertTrue(pe.contains("appendWarning(NSLocalizedString(\"batch.warn.downscaled\", comment: \"\"))"),
                      """
                      편집기가 무음 축소를 알리지 않는다. 경고 채널이어야 한다 — 오류 채널로 보내면 \
                      성공 배너가 억제돼 실제로 저장된 내보내기가 실패로 읽힌다.
                      """)
        XCTAssertTrue(pe.contains("let sourcePixelSize = storageRef.imagePixelSize(filename: filename)"),
                      "원본 픽셀 크기를 보관하지 않는다 — 축소 여부를 판정할 수 없다")
    }

    /// 재사용한 문자열이 14개 로케일에 모두 있어야 한다(없으면 키가 그대로 보인다).
    func testTheDownscaleStringExistsInEveryLocale() throws {
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                    "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try String(contentsOf: repoRoot()
                .appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings"), encoding: .utf8)
            XCTAssertTrue(s.contains("\"batch.warn.downscaled\""), "\(loc)에 batch.warn.downscaled가 없다")
        }
    }
}
