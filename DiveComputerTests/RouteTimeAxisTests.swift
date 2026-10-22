//
//  RouteTimeAxisTests.swift
//  DiveComputerTests
//
//  v2.0.1 (감사 3라운드 F100/F112/F117/F101) — 아이폰에서 경로 샘플의 **인덱스를 균일한 시간으로
//  취급하던** 두 소비자(3D 재생의 마커·진행 튜브, 공유 카드 수심 프로파일)가 이제 각 샘플의 `t`로
//  위치를 정한다는 계약.
//
//  픽스처는 워치 `RouteEstimator.tick`의 누적·솎음 규칙을 그대로 재현한다: 1 Hz로 쌓다가 3600개를
//  넘는 순간 전체를 2개 중 1개로 줄이고 다시 1 Hz로 쌓는다. 90분(t 0…5399) 다이브는 앞 60분이 2초
//  간격 1801개, 뒤 30분이 1초 간격 1799개가 된다. 균일 간격 픽스처(개발자 모드 mock, 프로모 샘플)로는
//  인덱스 배치와 시간 배치가 같아서 이 결함이 드러나지 않는다 — 첫 테스트가 픽스처의 비균일성을 확인한다.
//

import XCTest
import SceneKit
import CoreGraphics
@testable import DiveComputer

final class RouteTimeAxisTests: XCTestCase {

    // MARK: - 픽스처

    /// 워치 RouteEstimator와 같은 규칙으로 만든 샘플. `depth`와 `dx`에 시각을 인코딩한다
    /// (depth = t / 100 m, dx = t m) — 그려진 점에서 원래 시각을 되읽기 위해서다.
    private func watchLikeSamples(durationSec: Int, maxSamples: Int = 3600) -> [DiveRouteSample] {
        var samples: [DiveRouteSample] = []
        for t in 0..<durationSec {
            samples.append(DiveRouteSample(t: t, heading: 0, depth: Double(t) / 100,
                                           dx: Double(t), dy: 0, activity: 0))
            if samples.count > maxSamples {
                samples = stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
            }
        }
        return samples
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    /// F0 — 픽스처가 실제로 비균일이다. 균일하면 아래 테스트가 인덱스 배치로도 통과해 아무것도 지키지 못한다.
    func testF0_fixtureReproducesWatchHalvingNonUniformSpacing() {
        let s = watchLikeSamples(durationSec: 5400)
        XCTAssertEqual(s.count, 3600)
        XCTAssertEqual(s.last?.t, 5399)
        XCTAssertEqual(s[1].t - s[0].t, 2, "앞부분(솎인 60분)은 2초 간격이어야 한다")
        XCTAssertEqual(s[s.count - 1].t - s[s.count - 2].t, 1, "뒷부분은 1초 간격이어야 한다")
        XCTAssertEqual(s[s.count / 2].t, 3600, "인덱스 중앙은 시각 중앙(2700 s)이 아니라 60분 지점이다")
    }

    // MARK: - 3D 재생 (F100 / F112 / F117)

    /// R1 — 진행도 전 구간에서 마커가 놓인 시각 = 시계가 가리키는 시각(1초 미만 차이),
    ///   그리고 진행 튜브의 끝 점은 목표 시각 이전의 마지막 점이다.
    func testR1_markerTimeMatchesClockAcrossWholeReplay() {
        let samples = watchLikeSamples(durationSec: 5400)
        let thinned = RouteReplayTimeline.downsample(samples, target: 220)   // 화면과 같은 추출
        let times = RouteReplayTimeline.monotonicTimes(thinned)
        let lastT = samples.last!.t

        for step in 0...200 {
            let progress = Double(step) / 200
            let target = RouteReplayTimeline.targetTime(progress: progress, lastSampleT: lastT)
            let at = RouteReplayTimeline.position(atTime: target, times: times)
            let markerTime = RouteReplayTimeline.time(at: at, times: times)
            let clock = RouteReplayTimeline.clockSeconds(progress: progress, lastSampleT: lastT)

            XCTAssertEqual(markerTime, target, accuracy: 1e-6, "progress \(progress)")
            XCTAssertLessThan(abs(markerTime - Double(clock)), 1.0,
                              "progress \(progress): 마커 \(markerTime)s, 시계 \(clock)s — 서로 다른 축")
            XCTAssertLessThanOrEqual(times[at.index], target, "progress \(progress): 튜브가 목표 시각을 넘어섰다")
            if at.index < times.count - 1 {
                XCTAssertGreaterThan(times[at.index + 1], target, "progress \(progress): 튜브가 목표 시각에 못 미친다")
            }
        }
    }

    /// R2 — 감사가 계산한 바로 그 지점: 90분 다이브, 진행도 0.5.
    ///   종전 인덱스 배치는 줄인 226점 중 113번째(t = 3608 s, 60:08)에 마커를 두고, 시계는 44:59였다.
    func testR2_ninetyMinuteMidpointIsTheClockTimeNotTheIndexMidpoint() {
        let samples = watchLikeSamples(durationSec: 5400)
        let thinned = RouteReplayTimeline.downsample(samples, target: 220)
        XCTAssertEqual(thinned.count, 226)
        let legacyCutoff = Int((Double(thinned.count - 1) * 0.5).rounded())
        XCTAssertEqual(thinned[legacyCutoff].t, 3608, "픽스처가 감사 재현값(60:08)과 달라졌다")

        let times = RouteReplayTimeline.monotonicTimes(thinned)
        let target = RouteReplayTimeline.targetTime(progress: 0.5, lastSampleT: 5399)
        let at = RouteReplayTimeline.position(atTime: target, times: times)

        XCTAssertEqual(RouteReplayTimeline.clockSeconds(progress: 0.5, lastSampleT: 5399), 2699)
        XCTAssertEqual(RouteReplayTimeline.time(at: at, times: times), 2699.5, accuracy: 1e-6)
        XCTAssertNotEqual(at.index, legacyCutoff)
        XCTAssertLessThanOrEqual(thinned[at.index].t, 2699)
        XCTAssertGreaterThan(thinned[at.index + 1].t, 2699)
    }

    /// R3 — 마커의 3D 좌표가 목표 시각에서 보간된다. 점의 x에 시각을 넣었으므로 마커 x가 곧 마커 시각이다.
    func testR3_markerPositionIsInterpolatedAtTheClockTime() {
        let samples = watchLikeSamples(durationSec: 5400)
        let thinned = RouteReplayTimeline.downsample(samples, target: 220)
        let points = thinned.map { SCNVector3(Float($0.t), 0, 0) }
        let times = RouteReplayTimeline.monotonicTimes(thinned)

        for progress in [0.1, 0.25, 0.5, 0.6667, 0.75, 0.9] {
            let target = RouteReplayTimeline.targetTime(progress: progress, lastSampleT: 5399)
            let at = RouteReplayTimeline.position(atTime: target, times: times)
            guard let p = RouteReplayTimeline.point(on: points, at: at) else {
                return XCTFail("점이 있는데 마커 좌표가 없다")
            }
            XCTAssertEqual(Double(p.x), target, accuracy: 0.05, "progress \(progress)")
        }
        XCTAssertNil(RouteReplayTimeline.point(on: [], at: .init(index: 0, fraction: 0)))
    }

    /// R4 — `t`는 벽시계 경과 초라 뒤로 가거나(시계 조정) 중복될(Int 절삭) 수 있다. 탐색이 깨지지 않아야 한다.
    func testR4_backwardAndDuplicateTimesStayOrdered() {
        let raw = [0, 5, 3, 8].map { DiveRouteSample(t: $0, heading: 0, depth: 0, dx: 0, dy: 0, activity: 0) }
        let times = RouteReplayTimeline.monotonicTimes(raw)
        XCTAssertEqual(times, [0, 5, 5, 8])

        let at = RouteReplayTimeline.position(atTime: 6, times: times)
        XCTAssertEqual(at.index, 2)
        XCTAssertEqual(at.fraction, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(RouteReplayTimeline.position(atTime: 5, times: times), .init(index: 2, fraction: 0))
        XCTAssertEqual(RouteReplayTimeline.position(atTime: -1, times: times), .init(index: 0, fraction: 0))
        XCTAssertEqual(RouteReplayTimeline.position(atTime: 99, times: times), .init(index: 3, fraction: 0))
        XCTAssertEqual(RouteReplayTimeline.position(atTime: 1, times: []), .init(index: 0, fraction: 0))
        XCTAssertEqual(RouteReplayTimeline.targetTime(progress: .nan, lastSampleT: 100), 0)
        XCTAssertEqual(RouteReplayTimeline.targetTime(progress: 2, lastSampleT: 100), 100)
    }

    /// R5 — 화면이 위 함수들을 실제로 쓴다. SceneKit 노드 갱신은 뷰 밖에서 구동할 수 없어 배선만 소스로 확인한다.
    func testR5_sceneMarkerTubeAndClockAreWiredToOneTimeline() throws {
        let src = try source("DiveComputer/Underwater3DRouteView.swift")
        XCTAssertFalse(src.contains("Double(pathPoints.count - 1) * clamped"),
                       "마커·진행 튜브가 다시 인덱스 비율로 놓인다 — 60분 넘는 다이브에서 시계와 최대 15분 어긋난다")
        XCTAssertFalse(src.contains("Int(totalSec * progress)"),
                       "시계가 마커와 다른 계산식으로 돌아갔다")
        XCTAssertTrue(src.contains("pathTimes = RouteReplayTimeline.monotonicTimes(thinned)"),
                      "줄인 점의 시각을 보관하지 않는다")
        XCTAssertTrue(src.contains("replayEndT = samples.last?.t ?? 0"),
                      "마커 시간축의 끝이 시계(samples.last.t)와 다르다")
        XCTAssertTrue(src.contains("let target = RouteReplayTimeline.targetTime(progress: progress, lastSampleT: replayEndT)"))
        XCTAssertTrue(src.contains("RouteReplayTimeline.position(atTime: target, times: pathTimes)"))
        XCTAssertTrue(src.contains("child.isHidden = i >= at.index"), "진행 튜브가 시간 위치를 쓰지 않는다")
        XCTAssertTrue(src.contains("RouteReplayTimeline.point(on: pathPoints, at: at)"), "마커가 시간 보간 좌표를 쓰지 않는다")
        XCTAssertTrue(src.contains("RouteReplayTimeline.clockSeconds(progress: progress, lastSampleT: samples.last?.t ?? 0)"),
                      "시계·VoiceOver 값이 마커와 같은 함수를 쓰지 않는다")
    }

    // MARK: - 공유 카드 (F101)

    /// P1 — 모든 점의 x가 그 샘플 시각 ÷ 다이브 길이다(인덱스 균등이 아니다).
    func testP1_shareCardXIsSampleTimeOverDuration() {
        let samples = watchLikeSamples(durationSec: 5400)
        let points = ShareCardDepthProfile.points(routeSamples: samples, duration: 5400, maxDepth: 54, avgDepth: 27)
        XCTAssertGreaterThan(points.count, 2)
        for p in points {
            let sampleT = p.depth * 100   // 픽스처가 depth에 t를 인코딩했다
            XCTAssertEqual(p.x * 5400, sampleT, accuracy: 1e-6)
        }
        XCTAssertEqual((points.last?.depth ?? 0) * 100, 5399, accuracy: 1e-6,
                       "마지막 샘플이 빠져 곡선이 다이브 끝 시각에 닿지 않는다")
    }

    /// P2 — 가운데 시간 라벨(duration/2 = 0:45)의 바로 아래 곡선이 45분 지점이다.
    ///   종전 인덱스 균등 배치에서는 가운데가 60분(3600 s)이었다. 렌더 좌표도 같은 매핑을 쓴다.
    func testP2_midLabelTimeSitsAtHorizontalCentre() throws {
        let samples = watchLikeSamples(durationSec: 5400)
        let points = ShareCardDepthProfile.points(routeSamples: samples, duration: 5400, maxDepth: 54, avgDepth: 27)

        let centre = try XCTUnwrap(points.min { abs($0.x - 0.5) < abs($1.x - 0.5) })
        XCTAssertEqual(centre.depth * 100, 2700, accuracy: 40, "가운데 라벨 아래 곡선이 45분 지점이 아니다")
        XCTAssertGreaterThan(abs(centre.depth * 100 - 3600), 600, "가운데 점이 인덱스 중앙(60분)이다")

        let rendered = ShareCardDepthProfile.cgPoints(points, in: CGRect(x: 0, y: 0, width: 300, height: 100))
        XCTAssertEqual(rendered.count, points.count)
        let sixty = try XCTUnwrap(points.firstIndex { abs($0.depth * 100 - 3600) < 1e-6 },
                                  "추출된 점에 60분 샘플이 없다 — 픽스처/추출 간격이 바뀌었다")
        XCTAssertEqual(rendered[sixty].x, 200, accuracy: 1e-6, "60분 샘플은 폭 300에서 x = 300 × 3600/5400 = 200")
        XCTAssertEqual(rendered[sixty].y, 100 * CGFloat(36.0 / 53.99), accuracy: 1e-6)
    }

    /// P3 — 기존 대체 경로가 유지된다: 기록 길이가 0이면 마지막 샘플 시각을 축으로,
    ///   샘플이 없으면 종전과 같은 V 합성 11점을 균등 배치, 조건 미달이면 빈 배열.
    func testP3_fallbacksArePreserved() throws {
        let samples = watchLikeSamples(durationSec: 5400)
        let noDuration = ShareCardDepthProfile.points(routeSamples: samples, duration: 0, maxDepth: 54, avgDepth: 27)
        XCTAssertEqual(try XCTUnwrap(noDuration.last).x, 1, accuracy: 1e-12)

        let v = ShareCardDepthProfile.points(routeSamples: nil, duration: 1800, maxDepth: 20, avgDepth: 12)
        XCTAssertEqual(v.map(\.depth), [0, 10, 20, 12, 12, 12, 12, 8, 5, 5, 0])
        XCTAssertEqual(v.first?.x, 0)
        XCTAssertEqual(try XCTUnwrap(v.last).x, 1, accuracy: 1e-12)
        XCTAssertEqual(v[5].x, 0.5, accuracy: 1e-12)

        XCTAssertTrue(ShareCardDepthProfile.points(routeSamples: nil, duration: 30, maxDepth: 20, avgDepth: 12).isEmpty)
        let four = Array(samples.prefix(4))
        XCTAssertEqual(ShareCardDepthProfile.points(routeSamples: four, duration: 1800, maxDepth: 20, avgDepth: 12).count, 11,
                       "5샘플 미만은 종전처럼 합성 프로파일(추정 태그)로 간다")
    }

    /// P4 — 카드가 위 함수를 실제로 쓴다(두 Shape 모두). ImageRenderer 출력은 테스트에서 비교할 수 없어 배선만 확인한다.
    func testP4_shareCardShapesDrawFromTimeMappedPoints() throws {
        let src = try source("DiveComputer/DiveLogShareCard.swift")
        XCTAssertFalse(src.contains("CGFloat(depths.count - 1)"), "수심 곡선이 다시 인덱스 균등(x = i × stepX)으로 그려진다")
        XCTAssertFalse(src.contains("private func profilePoints() -> [Double]"), "시각을 버리는 옛 추출이 돌아왔다")
        XCTAssertTrue(src.contains("ShareCardDepthProfile.points(routeSamples: log.routeSamples"))
        XCTAssertEqual(src.components(separatedBy: "ShareCardDepthProfile.cgPoints(points, in: rect)").count - 1, 2,
                       "라인과 영역 두 Shape가 모두 시간 매핑 좌표를 써야 한다")
    }
}
