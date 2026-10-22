//
//  RouteSnapshotTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사 2라운드 — 누락 비평이 잡아낸 자기 결함) —
//  출수 GPS를 기다리는 30초 동안 재하강이 일어나도 **이 다이브의 경로**를 잃지 않아야 한다.
//
//  경위:
//   · 1차 수정(d91ddb0)은 세대 가드를 넣어 '새 다이브의 부분 경로가 이전 다이브 로그에 붙는' 것을 막았다.
//     그러나 그것은 **'남의 경로 부착'을 '경로 전량 소실'로 바꾼 것**에 불과했다 —
//     vm.routeEstimator는 단일 공유 인스턴스라 재하강 시 start()의 samples.removeAll()이
//     직전 다이브의 샘플을 이미 지워 버렸고, 가드는 그 뒤에 아무것도 저장하지 않고 반환했다.
//   · 올바른 해법은 **다이브 종료 시점에 샘플을 스냅샷**하는 것이다. 그러면 30초 사이에 무슨 일이
//     일어나든 이 다이브의 1Hz 프로파일을 그대로 저장할 수 있다.
//   · 세대 가드는 화면 상태(exitCoordinate) 대입에만 남긴다 — 그건 '지금 화면의 다이브'에 속한다.
//

import XCTest
@testable import watch_Watch_App

final class RouteSnapshotTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// S1. 종료 시점에 샘플을 스냅샷하고, finalize가 그 스냅샷을 쓴다.
    func testS1_samplesAreSnapshotAtDiveEnd() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(src.contains("let capturedRouteSamples = vm.routeEstimator.samples"),
                      "종료 시점 스냅샷이 없다 — 재하강이 이 다이브의 경로를 지운다")
        XCTAssertTrue(src.contains("explicitSamples: capturedRouteSamples"),
                      "finalize가 스냅샷이 아니라 라이브 샘플을 읽는다")
    }

    /// S2. 세대 가드가 경로 저장 자체를 막지 않아야 한다(1차 수정의 과잉 교정 방지).
    func testS2_generationGuardNoLongerBlocksTheWholeSave() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        XCTAssertFalse(src.contains("estimator samples belong to the new dive"),
                       "세대 불일치 시 경로 저장을 통째로 건너뛰는 옛 가드가 남아 있다 — "
                       + "스냅샷이 있으므로 그 다이브의 경로를 저장할 수 있다")
        XCTAssertTrue(src.contains("if let exitCoord = exitCoord, sameDive {"),
                      "세대 가드가 화면 상태(exitCoordinate) 대입에는 남아 있어야 한다")
    }

    /// S3. RouteEstimator가 명시 샘플을 받을 수 있고, 기본값은 종전 동작이어야 한다.
    func testS3_estimatorAcceptsExplicitSamplesWithBackwardCompatibleDefault() throws {
        let src = try source("watch Watch App/RouteEstimator.swift")
        XCTAssertTrue(src.contains("explicitSamples: [DiveRouteSample]? = nil"),
                      "명시 샘플 인자가 없다")
        XCTAssertTrue(src.contains("let samples = explicitSamples ?? self.samples"),
                      "명시 샘플이 없을 때 기존 동작(인스턴스 샘플)으로 떨어지지 않는다")
    }

    /// S4. 재하강이 실제로 샘플을 지운다는 전제 — 이 결함의 근거.
    func testS4_restartingTheEstimatorClearsSamples() throws {
        let src = try source("watch Watch App/RouteEstimator.swift")
        XCTAssertTrue(src.contains("samples.removeAll(keepingCapacity: true)"),
                      "start()가 샘플을 지우지 않는다 — 스냅샷이 필요한 근거가 바뀌었다")
    }
}
