//
//  WatermarkSettingsLegacyDecodeTests.swift
//  DiveComputerTests
//
//  v2.0.1 (출시 전 점검, 데이터 손실) — 2.0 (147)이 저장한 사진·영상 프로젝트가 2.0.1에서 그대로 읽혀야 한다.
//  WatermarkSettings에 추가된 비옵셔널 필드(showLocation) 때문에 옛 JSON이 keyNotFound로 실패해 편집값이 전부 초기화됐다.
//

import XCTest
@testable import DiveComputer

final class WatermarkSettingsLegacyDecodeTests: XCTestCase {

    /// 2.0 (147)이 인코딩한 워터마크 — showLocation 키가 없다. 기본값과 다른 값으로 채워 '초기화되지 않았음'을 본다.
    private let legacyWatermark = #"{"enabled":false,"showLogo":false,"style":"minimal","opacity":0.5}"#

    func testBuild147WatermarkDecodesWithLocationOff() throws {
        let w = try JSONDecoder().decode(WatermarkSettings.self, from: Data(legacyWatermark.utf8))
        XCTAssertFalse(w.enabled)
        XCTAssertFalse(w.showLogo)
        XCTAssertEqual(w.style, .minimal)
        XCTAssertEqual(w.opacity, 0.5, accuracy: 1e-9)
        XCTAssertFalse(w.showLocation, "옛 데이터의 위치 표시는 새 기본값(끔)이어야 한다 — 사진에 위치를 굽지 않는다")
    }

    func testLegacyPhotoProjectKeepsItsEdits() throws {
        let json = #"{"originalImageID":"orig-1","upscaleRatio":2,"watermarkSettings":\#(legacyWatermark)}"#
        let p = try JSONDecoder().decode(PhotoProject.self, from: Data(json.utf8))
        XCTAssertEqual(p.originalImageID, "orig-1")
        XCTAssertEqual(p.upscaleRatio, 2, "편집값이 초기화됐다")
        XCTAssertEqual(p.watermarkSettings.style, .minimal, "워터마크가 기본값으로 초기화됐다")
        XCTAssertEqual(p.watermarkSettings.opacity, 0.5, accuracy: 1e-9)
    }

    func testLegacyVideoProjectKeepsItsEdits() throws {
        let json = #"{"originalVideoURL":"clip.mov","durationSeconds":42,"watermarkSettings":\#(legacyWatermark)}"#
        let v = try JSONDecoder().decode(VideoProject.self, from: Data(json.utf8))
        XCTAssertEqual(v.originalVideoURL, "clip.mov")
        XCTAssertEqual(v.durationSeconds, 42, accuracy: 1e-9, "편집값이 초기화됐다")
        XCTAssertFalse(v.watermarkSettings.enabled, "워터마크가 기본값으로 초기화됐다")
    }

    /// 저장소는 배열 전체를 한 번에 디코딩한다(iPhoneDiveViewModel의 photoProjects/videoProjects 로드) — 한 요소라도 실패하면
    /// 요소별 구제로 넘어가는데 그것도 같은 이유로 실패했다. 배열 형태 그대로 확인한다.
    func testLegacyProjectArraysDecodeAsStored() throws {
        let photos = #"[{"originalImageID":"a","watermarkSettings":\#(legacyWatermark)},{"originalImageID":"b","watermarkSettings":\#(legacyWatermark)}]"#
        XCTAssertEqual(try JSONDecoder().decode([PhotoProject].self, from: Data(photos.utf8)).count, 2)
        let videos = #"[{"originalVideoURL":"a.mov","watermarkSettings":\#(legacyWatermark)}]"#
        XCTAssertEqual(try JSONDecoder().decode([VideoProject].self, from: Data(videos.utf8)).count, 1)
    }

    func testNewFieldSurvivesRoundTrip() throws {
        var w = WatermarkSettings(enabled: true)
        w.showLocation = true
        w.style = .diveLogCard
        let back = try JSONDecoder().decode(WatermarkSettings.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back, w)
    }
}
