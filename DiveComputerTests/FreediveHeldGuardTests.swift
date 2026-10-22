//
//  FreediveHeldGuardTests.swift
//  DiveComputerTests
//
//  3차 점검(158)의 프리다이브 반복 표시 보강 (오너 결정 2026-10-09 (6), 새 저장 필드 없음).
//  워치는 반복(heldSampleIndices)을 '도착 시계'(5 s 넘게 새 측정 없음)로 표시하지만 기록하는 값은 필터를 지난 화면 수심이다.
//  반복이 끝나고 새 측정이 도착해도 값은 이상치 거부(2틱)·스파이크 거부(4 Hz에서 최대 약 2.5 s)·칼만/EMA 수렴을 지나서야 바뀌므로,
//  반복 직후 몇 초는 표시 없는 옛 값(직전 반복값 그대로)이나 중간 값으로 남는다. 그 값을 측정으로 읽으면 경계 시각이 틀린다:
//  실제 1.00 m/s 상승이 2.4~3.1 m/s로, 실제 1.00 m/s 하강이 0.67 m/s로 보인다(하니스 3,840 구성 중 29 %).
//   · 분석 — 경계 앞 4개 샘플(FreediveDiveAnalysis.heldGuardSamples) 안에 반복이 있으면 그 경계를 모른다('—').
//   · UDDF — 반복 직후 직전 반복값과 같은 값은 모두, 그 뒤 표시 없는 샘플 하나(중간 값일 수 있다)를 싣지 않는다.
//  기록된 샘플·표시는 그대로이므로 이미 저장된 로그에도 소급된다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class FreediveHeldGuardTests: XCTestCase {

    private typealias A = FreediveDiveAnalysis

    private func metrics(_ samples: [Double], held: [Int]) throws -> A.DepthMetrics {
        try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: samples, duration: Double(samples.count - 1), heldIndices: held).points))
    }

    func testTheGuardIsFourSamples() {
        XCTAssertEqual(A.heldGuardSamples, 4)
    }

    // 15 m 잠수, HK가 12 s 간격: 15.0이 붙잡힌 채(반복 4개) 상승하다 CM이 6.0 m로 돌아온다. 돌아온 직후 2틱은 필터가 옛 15.00을 표시 없이 남긴다.
    // 종전(경계 바로 앞 하나만 봄)은 그 15.00을 측정으로 읽어 상승 속도가 실제 1.00 m/s의 2.4배가 된다.
    func testAStaleValueRightAfterAHeldRunIsNotReadAsAMeasuredBoundary() throws {
        let samples: [Double] = [2, 4, 6, 8, 10, 12, 14, 15, 15, 15, 15, 15,   // 0~11: 하강 뒤 15.0 (8~11 반복)
                                 15, 15,                                          // 12~13: 표시 없는 옛 값(필터가 아직 15.00)
                                 6.0, 5.0, 4.0, 3.0, 2.0, 1.0, 0.2, 0.2]          // 14~21: CM 복귀 후 1 m/s 상승
        let marked = try metrics(samples, held: [8, 9, 10, 11])
        XCTAssertNil(marked.ascentSpeed, "반복 직후의 옛 15.00 m를 측정으로 읽어 상승 속도를 냈다")
        XCTAssertNil(marked.bottomTime)
        // 대조: 종전 규칙(경계 바로 앞 하나만)이라면 13번 샘플(표시 없음)을 경계로 읽는다 — 이 픽스처가 결함을 실제로 만든다.
        let legacyPoints = A.timeline(samples: samples, duration: Double(samples.count - 1), heldIndices: [8, 9, 10, 11]).points
        XCTAssertFalse(legacyPoints[13].held, "시나리오 불성립")
        let controlWithoutMarks = try metrics(samples, held: [])
        let wrong = try XCTUnwrap(controlWithoutMarks.ascentSpeed)
        XCTAssertGreaterThan(wrong, 1.5, "시나리오 불성립: 표시 없는 옛 값이 속도를 부풀리지 않는다 — \(wrong) m/s")
    }

    // 경계의 정확한 가장자리: 마지막 반복에서 4번째 샘플이 경계 앞 마지막 샘플이면 앎, 3번째면 모름.
    func testTheGuardEdges() throws {
        // 구간 0.9 × 20 = 18 m. 반복은 idx 5까지, 마지막 구간 안 샘플(iExit)의 위치를 바꾼다.
        func ascent(plateauThrough iExit: Int) throws -> Double? {
            var samples: [Double] = [2, 5, 9, 14, 20, 20]       // 0~5 (4~5가 반복)
            while samples.count <= iExit { samples.append(20) }
            samples += [10, 5, 2, 0.2, 0.2]
            return try metrics(samples, held: [4, 5]).ascentSpeed
        }
        // iExit = 8 → 창 5...8에 반복(5) 포함 → 모름.  iExit = 9 → 창 6...9 → 앎.
        XCTAssertNil(try ascent(plateauThrough: 8), "마지막 반복에서 3번째 샘플의 경계를 앎으로 읽었다")
        XCTAssertNotNil(try ascent(plateauThrough: 9), "마지막 반복에서 4번째 샘플의 경계를 모름으로 읽었다 — 창이 4개보다 넓다")
        XCTAssertNotNil(try ascent(plateauThrough: 12))
    }

    // 하강 경계: 반복(수면 쪽 정체) 직후 3개 안에 구간에 들어가면 모른다.
    func testTheEntryBoundaryGuard() throws {
        // 6 m에 붙잡혀 반복(3~6) → 20 m 도착. 진입(첫 구간 안 샘플) 앞 4개 샘플 안에 반복이 있으면 모른다.
        let near: [Double] = [2, 4, 6, 6, 6, 6, 6, 12, 20, 20, 20, 20, 20, 19, 10, 5, 2, 0.2]
        XCTAssertNil(try metrics(near, held: [3, 4, 5, 6]).descentSpeed, "반복 직후 구간에 들어갔는데 진입 시각을 안다고 했다")
        // 반복 뒤 4개 샘플이 지나 구간에 들어가면 안다(느린 하강이 반복 뒤 계속된다).
        let far: [Double] = [2, 4, 6, 6, 6, 6, 6, 7, 8, 9, 10, 12, 14, 16, 18, 20, 20, 20, 19, 10, 5, 2, 0.2]
        XCTAssertNotNil(try metrics(far, held: [3, 4, 5, 6]).descentSpeed, "반복에서 멀리 떨어진 진입 경계를 모른다고 했다")
    }

    // 반복이 없는 기록은 종전과 같다 — 가드는 반복이 있을 때만 켜진다.
    func testNoMarksMeansNothingChanges() throws {
        let samples: [Double] = [2, 5, 9, 14, 18, 20, 20, 20, 18, 12, 6, 2, 0.2]
        let plain = try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: samples, duration: Double(samples.count - 1)).points))
        XCTAssertNotNil(plain.descentSpeed)
        XCTAssertNotNil(plain.ascentSpeed)
        XCTAssertNotNil(plain.bottomTime)
    }

    // MARK: - UDDF

    func testUDDFDropsTheCarriedValueAndOneIntermediateAfterAHeldRun() {
        // 0~2 측정, 3~5 반복(15.0), 6~7 옛 값 그대로(15.0), 8 중간 값(11.0), 9~ 측정.
        let samples: [Double] = [10, 12, 14, 15, 15, 15, 15, 15, 11.0, 6.0, 5.0, 4.0]
        let waypoints = UDDFWriter.freediveWaypoints(samples: samples, heldIndices: [3, 4, 5])
        XCTAssertEqual(waypoints.map(\.t), [0, 1, 2, 9, 10, 11], "반복 직후의 옛 값 둘과 중간 값 하나가 측정처럼 실렸다")
        XCTAssertEqual(waypoints.map(\.depth), [10, 12, 14, 6.0, 5.0, 4.0])
    }

    func testUDDFHandlesSeveralRunsAndRunsAtTheEnds() {
        // 처음부터 반복, 중간 두 번째 반복, 끝이 반복.
        let samples: [Double] = [3, 3, 4, 5, 6, 7, 7, 7, 8, 9, 9, 9]
        // 반복: 0~1, 6~7, 10~11.  0~1 뒤 idx 2(4 ≠ 3)는 중간 값 하나로 버린다. 6~7(7.0) 뒤 idx 8(8 ≠ 7)도 버린다. 10~11 뒤는 없다.
        let waypoints = UDDFWriter.freediveWaypoints(samples: samples, heldIndices: [0, 1, 6, 7, 10, 11])
        XCTAssertEqual(waypoints.map(\.t), [3, 4, 5, 9])
        // 반복이 없으면 매초를 싣는다.
        XCTAssertEqual(UDDFWriter.freediveWaypoints(samples: samples, heldIndices: nil).map(\.t), samples.indices.map(Double.init))
        XCTAssertEqual(UDDFWriter.freediveWaypoints(samples: samples, heldIndices: []).count, samples.count)
    }

    func testTheGuardIsPhoneSideOnlyWithNoNewStoredField() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
        let models = try String(contentsOf: url.appendingPathComponent("DiveComputer/Models.swift"), encoding: .utf8)
        XCTAssertTrue(models.contains("heldSampleIndices"), "종전 optional 키가 사라졌다")
        let watchModels = try String(contentsOf: url.appendingPathComponent("watch Watch App/Models.swift"), encoding: .utf8)
        XCTAssertFalse(watchModels.contains("heldGuard"), "워치 저장 형식에 새 필드가 생겼다")
        XCTAssertFalse(models.contains("heldGuard"), "폰 저장 형식에 새 필드가 생겼다")
    }
}
