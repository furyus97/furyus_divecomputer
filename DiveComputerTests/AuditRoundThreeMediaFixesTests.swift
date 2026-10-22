//
//  AuditRoundThreeMediaFixesTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 3라운드 — 스튜디오/위젯) — 각 테스트가 무엇을 막는지 말한다.
//
//  공통 주제: **사용자가 고른 것을 말없이 바꾸지 않는다, 그리고 고를 수 있는 것은 실제로 달라야 한다.**
//   · 배치 처리가 각 사진에 저장된 워터마크 선택(스타일·로고·불투명도)을 화면 토글 기본값으로 덮었다.
//   · 영상 워터마크는 네 스타일 중 셋이 픽셀 단위로 같은 결과를 냈다 — 영상에는 다이브 로그를
//     연결할 방법 자체가 없기 때문이다(linkedDiveLogID는 저장소 전체에서 대입되는 곳이 없다).
//   · 위젯의 '비행 가능 시각'만 로캘을 무시한 24시간제였다(앱 본체는 사용자 설정을 따른다).
//   · 임포트 루프에 오토릴리스 풀이 없어 디코드된 비트맵이 장당 쌓였고, 못 불러온 사진은 조용히 사라졌다.
//   · 로그 상세의 수심 프로파일 차트만 VoiceOver에 무음이었다(형제 차트 셋은 전부 읽어 준다).
//
//  ⚠️ test 메서드에는 인자를 달지 않는다 — XCTest가 발견하지 못해 조용히 실행되지 않는다(CLAUDE.md).
//

import XCTest
@testable import DiveComputer

final class AuditRoundThreeMediaFixesTests: XCTestCase {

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

    // MARK: - 배치 처리는 각 사진의 저장된 워터마크 설정을 쓴다

    func testBatchBakesEachProjectsOwnWatermarkSettings() throws {
        let bp = compact(try source("DiveComputer/PhotoEditor/BatchProcessor.swift"))
        XCTAssertTrue(bp.contains("var effectiveWatermark = project.watermarkSettings effectiveWatermark.enabled = watermarkSettings.enabled"),
                      """
                      배치가 각 프로젝트의 워터마크 설정을 읽지 않는다. 화면 토글은 '굽는가'만 정해야 하고 \
                      스타일·로고·불투명도는 프로젝트가 저장해 둔 값이어야 한다(correctionParams와 같은 원칙).
                      """)
        // v2.1 (2026-09-22, 전체 점검 #93): `diveInfo: nil` 자체가 결함이었다 — '상세'·'다이브 카드'가 배치에서
        //   'DiveCore' 한 줄로 강등됐다. 이제 연결된 로그를 넘긴다(Audit21G6iosstudioTests가 그 배선을 따로 고정).
        XCTAssertTrue(bp.contains("watermarker.apply(to: finalImage, settings: effectiveWatermark, diveInfo: diveInfo, log: diveLog)"),
                      "굽는 지점이 프로젝트 설정을 쓰지 않는다")
        XCTAssertFalse(bp.contains("watermarker.apply(to: finalImage, settings: watermarkSettings, diveInfo: nil)"),
                       "화면 기본값(.detailed/로고on/0.6)으로 굽던 형태가 돌아왔다")
    }

    /// 굽는 것보다 이쪽이 더 오래 남는다 — 다음에 편집기를 열면 사용자의 선택이 사라져 있다.
    func testBatchDoesNotOverwriteSavedWatermarkPreferences() throws {
        let bp = compact(try source("DiveComputer/PhotoEditor/BatchProcessor.swift"))
        XCTAssertTrue(bp.contains("updatedProject.watermarkSettings = effectiveWatermark"),
                      "배치가 프로젝트에 되써 넣는 값이 프로젝트 자신의 설정이 아니다")
        XCTAssertFalse(bp.contains("updatedProject.watermarkSettings = watermarkSettings"),
                       """
                       배치 한 번이 선택한 모든 사진의 저장된 워터마크 선택을 화면 토글 기본값으로 덮는다 \
                       — '로고만'과 '끄기'로 저장해 둔 사진이 모두 '상세 + 로고'가 된다.
                       """)
    }

    // MARK: - 영상 워터마크: 고를 수 있는 것은 실제로 달라야 한다

    func testVideoPickerOffersOnlyStylesThatDiffer() throws {
        XCTAssertEqual(Set(WatermarkStyle.videoSupported), Set<WatermarkStyle>([.minimal, .logoOnly]),
                       "영상에서 결과가 갈리는 스타일 목록이 바뀌었다")
        XCTAssertFalse(WatermarkStyle.videoSupported.contains(.detailed),
                       """
                       .detailed가 영상 목록에 있다 — 영상 경로는 diveInfo가 항상 nil이라(연결 UI도, \
                       DiveLog.videoIDs 같은 저장 구조도 없다) 'DiveCore' 한 줄로 강등된다.
                       """)
        XCTAssertFalse(WatermarkStyle.videoSupported.contains(.diveLogCard),
                       ".diveLogCard가 영상 목록에 있다 — 호출부가 log를 넘기지 않아 fallthrough로 같은 그림이 된다")

        let vev = compact(try source("DiveComputer/PhotoEditor/VideoEditorView.swift"))
        XCTAssertTrue(vev.contains("ForEach(WatermarkStyle.videoSupported) { style in"),
                      "영상 스타일 피커가 여전히 전 스타일을 노출한다")
        XCTAssertFalse(vev.contains("ForEach(WatermarkStyle.allCases) { style in"),
                       "allCases를 그대로 그리던 형태가 돌아왔다 — 셋이 픽셀 단위로 같은 결과를 낸다")

        let vvm = compact(try source("DiveComputer/PhotoEditor/VideoEditorViewModel.swift"))
        XCTAssertTrue(vvm.contains("if !WatermarkStyle.videoSupported.contains(initialWatermark.style) { initialWatermark.style = .minimal }"),
                      "저장된 미지원 스타일을 보정하지 않는다 — 피커에서 사라진 값이 남으면 아무 캡슐도 선택돼 보이지 않는다")
    }

    // MARK: - 위젯 시각은 사용자의 12/24시간 설정을 따른다

    func testWidgetClockFollowsTheUsersTimeFormat() throws {
        let w = compact(try source("NoFlyWidget/NoFlyLiveActivityWidget.swift"))
        XCTAssertTrue(w.contains("f.timeStyle = .short"),
                      "위젯의 '비행 가능 시각'이 짧은 지역화 시각 형식을 쓰지 않는다")
        XCTAssertFalse(w.contains("en_US_POSIX"),
                       """
                       위젯이 로캘을 고정한다 — 같은 시각을 앱 본체는 사용자 설정(12/24h)으로 보여주므로 \
                       잠금화면·Dynamic Island만 낯선 형식이 된다.
                       """)
        XCTAssertFalse(w.contains("f.dateFormat = \"HH:mm\""), "24시간 고정 형식이 돌아왔다")
        // 12시간제는 "12:30 AM"으로 더 길다 — 폭은 형식 고정이 아니라 스케일로 지킨다.
        XCTAssertTrue(w.contains(".minimumScaleFactor(0.8)"),
                      "12시간제 최장 문자열에 대한 폭 보호가 없다")
    }

    // MARK: - 임포트: 메모리와 실패 보고

    func testImportLoopDrainsEachDecodeInsideAnAutoreleasePool() throws {
        let stv = compact(try source("DiveComputer/PhotoEditor/StudioTabView.swift"))
        XCTAssertTrue(stv.contains("let saved = autoreleasepool(invoking: { PhotoStorageManager.shared.saveOriginal(image: image, id: projectID) })"),
                      """
                      임포트 루프에 오토릴리스 풀이 없다. saveOriginal이 jpegData(0.95)와 썸네일 렌더로 \
                      그 장의 디코드를 강제하고, 회수 지점이 없으면 24 MP 기준 장당 약 96 MB가 루프가 \
                      끝날 때까지 쌓인다 — 저메모리 기기에서 jetsam으로 끝나고 실패 알럿조차 뜨지 못한다.
                      """)
        XCTAssertFalse(stv.contains("guard let filename = PhotoStorageManager.shared.saveOriginal(image: image, id: projectID) else {"),
                       "풀 없이 직접 저장하던 형태가 돌아왔다")
    }

    func testImportCountsPhotosItCouldNotLoad() throws {
        let pip = compact(try source("DiveComputer/PhotoEditor/PhotoImportPicker.swift"))
        XCTAssertTrue(pip.contains("let onImport: ([UIImage], Int) -> Void"),
                      "피커가 불러오지 못한 장수를 보고하지 않는다")
        XCTAssertTrue(pip.contains("if let image = object as? UIImage { images.append(image) } else { failedLoads += 1 }"),
                      """
                      로드 실패(아이클라우드 원본 내려받기 실패 등)를 세지 않는다 — 10장을 고르고 7장만 \
                      들어와도 아무 안내가 없다.
                      """)
        XCTAssertTrue(pip.contains("self?.parent.onImport(images, failedLoads)"), "실패 장수를 호출부에 넘기지 않는다")

        let stv = compact(try source("DiveComputer/PhotoEditor/StudioTabView.swift"))
        XCTAssertTrue(stv.contains("importImages(images, failedLoads: failedLoads)"), "호출부가 실패 장수를 받지 않는다")
        XCTAssertTrue(stv.contains("var failedCount = failedLoads"),
                      "저장 실패만 세고 로드 실패는 버린다 — 기존 알럿과 같은 채널로 합쳐야 한다")
    }

    // MARK: - 수심 프로파일 차트는 VoiceOver에 무음이면 안 된다

    func testDepthProfileChartIsNotSilentToVoiceOver() throws {
        let dld = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(dld.contains(".accessibilityElement(children: .ignore) .accessibilityLabel(Text(\"a11y.depth_profile_chart\".localized))"),
                      """
                      로그 상세의 수심 프로파일 차트에 VoiceOver 라벨이 없다 — 형제 차트 셋과 \
                      DiveReportView의 같은 차트는 모두 요약을 읽어 준다. 화면에서 가장 큰 그래프가 \
                      스크린리더에는 존재하지 않는 것과 같다.
                      """)
        XCTAssertTrue(dld.contains(".accessibilityValue(Text(String(format: \"a11y.depth_profile_value\".localized, UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit), formatDuration(log.duration))))"),
                      "라벨만 있고 값(최대 수심·시간)이 없다 — 무엇을 그린 차트인지만 말하고 내용을 말하지 않는다")
    }

    /// 재사용한 두 키가 실제로 14개 로케일에 있어야 한다(없으면 VoiceOver가 키를 그대로 읽는다).
    func testTheReusedAccessibilityKeysExistInEveryLocale() throws {
        let root = repoRoot().appendingPathComponent("DiveComputer")
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                    "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try String(contentsOf: root.appendingPathComponent("\(loc).lproj/Localizable.strings"),
                               encoding: .utf8)
            XCTAssertTrue(s.contains("\"a11y.depth_profile_chart\""), "\(loc)에 a11y.depth_profile_chart가 없다")
            XCTAssertTrue(s.contains("\"a11y.depth_profile_value\""), "\(loc)에 a11y.depth_profile_value가 없다")
        }
    }
}
