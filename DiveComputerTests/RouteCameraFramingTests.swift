//
//  RouteCameraFramingTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09) — 3D 경로 화면의 카메라가 경로를 **자르지 않는다**는 계약.
//
//  종전 거리 공식은 `half * 2.4 + maxDepth * 0.8 + 12` 였다. 시야각이 어느 축에 적용되는지와
//  무관한 상수 조합이라, SceneKit 기본값(.automatic)이 시야각을 세로에 적용하는 세로 화면에서는
//  가로로 담기는 폭이 계산보다 훨씬 좁았다 — 실측으로 좌·우 여백이 **0.0%**, 즉 경로의 양끝과
//  현재 위치 마커가 프레임 밖으로 잘려 나갔다. (App Store 6슬롯에서 이 화면이 빠졌던 이유다.)
//
//  이제 시야각을 가로에 고정하고, 거리를 "담아야 하는 반경"에서 역산한다.
//  아래는 그 역산이 실제로 담기는지를 넓은 입력 범위에서 확인한다.
//

import XCTest
import SceneKit
@testable import DiveComputer

final class RouteCameraFramingTests: XCTestCase {

    /// 실제로 나올 수 있는 경로 형태들 — 넓고 얕은 것, 좁고 깊은 것, 아주 작은 것까지.
    private let shapes: [(halfX: Float, halfZ: Float, maxDepth: Float, label: String)] = [
        (21.5, 15.0, 26.0, "넓고 얕은 해안 다이빙(구 프로모 픽스처 — 실제로 잘렸던 형태)"),
        (13.0,  9.0, 31.0, "벽 다이빙(현 프로모 픽스처)"),
        ( 5.0,  5.0,  6.0, "아주 짧은 다이빙(반경 하한 5 m)"),
        ( 5.0,  5.0, 40.0, "좁고 매우 깊은 다이빙"),
        (60.0, 10.0, 18.0, "한 방향으로 길게 이동한 드리프트"),
        (10.0, 60.0, 18.0, "위와 같은 길이, 축만 바뀐 경우"),
        (80.0, 75.0, 45.0, "아주 넓고 깊은 경로"),
        ( 5.0,  5.0,  1.0, "수심 하한(1 m)"),
    ]

    /// C1 — 어떤 형태에서도 담아야 하는 반경이 시야에 들어온다(= 잘리지 않는다).
    func testC1_everyShapeFitsInsideTheHorizontalFieldOfView() {
        for s in shapes {
            let scale = RouteCameraFraming.distance(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            let camDist = RouteCameraFraming.cameraDistance(scale: scale, maxDepth: s.maxDepth)
            let visible = RouteCameraFraming.visibleRadius(cameraDistance: camDist)
            let required = RouteCameraFraming.requiredRadius(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            XCTAssertGreaterThanOrEqual(visible, required, """
                \(s.label): 담기는 반경 \(visible) m < 필요한 반경 \(required) m — 경로가 잘린다.
                """)
        }
    }

    /// C2 — 여백은 있되 과하지 않다. 너무 멀면 경로가 화면 한가운데 점처럼 작아진다
    ///      (실제로 projectionDirection만 고치고 거리를 그대로 뒀을 때 그 상태가 됐다).
    func testC2_marginIsPresentButNotExcessive() {
        for s in shapes {
            let scale = RouteCameraFraming.distance(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            let camDist = RouteCameraFraming.cameraDistance(scale: scale, maxDepth: s.maxDepth)
            let visible = RouteCameraFraming.visibleRadius(cameraDistance: camDist)
            let required = RouteCameraFraming.requiredRadius(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            let ratio = visible / required
            XCTAssertGreaterThanOrEqual(ratio, 1.0, "\(s.label): 여백이 없다(\(ratio))")
            XCTAssertLessThanOrEqual(ratio, 1.35, """
                \(s.label): 필요 반경의 \(ratio)배까지 물러났다 — 경로가 프레임에서 작아진다.
                """)
        }
    }

    /// C3 — 거리 역산이 실제 카메라 거리와 일치한다.
    ///      `distance`가 돌려주는 것은 위치 벡터의 **스케일**이지 카메라 거리가 아니다.
    ///      둘을 근사 배수로 이었던 초안은 수심이 큰 경로에서 어긋났다.
    func testC3_solvedScaleMatchesTheIntendedCameraDistance() {
        let fovHalf = RouteCameraFraming.fieldOfViewDegrees / 2 * .pi / 180
        for s in shapes {
            let required = RouteCameraFraming.requiredRadius(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            let intended = required * RouteCameraFraming.margin / tan(fovHalf)
            let scale = RouteCameraFraming.distance(halfX: s.halfX, halfZ: s.halfZ, maxDepth: s.maxDepth)
            let actual = RouteCameraFraming.cameraDistance(scale: scale, maxDepth: s.maxDepth)
            XCTAssertEqual(actual, intended, accuracy: max(0.01, intended * 0.001),
                           "\(s.label): 역산한 거리가 의도한 거리와 다르다")
        }
    }

    /// C4 — 반경이 커지면 거리도 단조 증가한다(작은 경로가 더 멀리서 보이는 역전이 없어야 한다).
    func testC4_distanceGrowsWithContent() {
        var previous: Float = 0
        for half in stride(from: Float(5), through: Float(100), by: 5) {
            let d = RouteCameraFraming.distance(halfX: half, halfZ: half, maxDepth: 25)
            XCTAssertGreaterThan(d, previous, "반경 \(half) m에서 거리가 줄었다")
            previous = d
        }
    }

    /// C5 — 시야각은 **가로**에 고정돼야 한다. 이 한 줄이 빠지면 세로 화면에서 다시 잘린다.
    func testC5_projectionDirectionIsPinnedToHorizontal() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("DiveComputer/Underwater3DRouteView.swift"),
                             encoding: .utf8)
        XCTAssertTrue(src.contains("camera.projectionDirection = .horizontal"), """
            시야각이 가로에 고정돼 있지 않다 — SceneKit 기본값은 세로에 적용하므로
            402×874 세로 화면의 가로 시야각이 ~21°로 좁아져 경로가 잘린다.
            """)
        // 옛 공식은 주석에도 인용돼 있으므로, 되살아났을 때의 **코드 형태**로 검사한다.
        XCTAssertFalse(src.contains("let dist = half * 2.4"),
                       "축과 무관한 옛 상수 거리 공식이 돌아왔다")
        XCTAssertTrue(src.contains("RouteCameraFraming.distance(halfX:"),
                      "카메라가 프레이밍 계산을 쓰지 않는다 — 테스트가 검사하는 값과 화면이 어긋난다")
    }
}
