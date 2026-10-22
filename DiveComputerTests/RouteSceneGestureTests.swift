//
//  RouteSceneGestureTests.swift
//  DiveComputerTests
//
//  2.2 (오너 결정 §17-3, 2026-09-27) — 로그 상세의 3D 경로 씬이 페이지의 세로 스크롤을 삼키지 않는다.
//
//  SCNView의 allowsCameraControl 한 손가락 팬이 420pt 씬 위의 모든 스와이프를 가져가 페이지가 움직이지 않았다.
//  해법: SceneKit 기본 컨트롤을 끄고 우리 인식기(한 손가락 회전 팬 — 수평 시작만, 두 손가락 확대 핀치)가 같은 카메라
//  컨트롤러를 구동한다. 제스처 중재 자체는 UIKit이 하므로 여기서는 판정표와 배선을 고정하고, 실제 스크롤·회전·확대는
//  시뮬레이터에서 스와이프·두 손가락 경로를 주입해 캡처로 확인했다(보고서).
//

import XCTest
import UIKit
@testable import DiveComputer

@MainActor
final class RouteSceneGestureTests: XCTestCase {

    private func yields(_ touches: Int, _ t: CGPoint, _ v: CGPoint = .zero) -> Bool {
        RouteSceneGesturePolicy.yieldsToPageScroll(touchCount: touches, translation: t, velocity: v)
    }

    func testAVerticalOneFingerDragGoesToThePage() {
        XCTAssertTrue(yields(1, CGPoint(x: 0, y: -12)), "위로 스와이프가 씬 회전에 먹힌다 — 페이지가 스크롤되지 않는다")
        XCTAssertTrue(yields(1, CGPoint(x: 3, y: 14)))
        XCTAssertTrue(yields(1, CGPoint(x: -5, y: -5.5)))
    }

    func testAHorizontalOneFingerDragStillRotates() {
        XCTAssertFalse(yields(1, CGPoint(x: 12, y: 0)), "좌우 드래그(회전)까지 페이지에 넘긴다 — 씬을 돌릴 수 없다")
        XCTAssertFalse(yields(1, CGPoint(x: -14, y: 6)))
        XCTAssertFalse(yields(1, CGPoint(x: 8, y: 8)), "정확히 45°는 회전으로 둔다")
    }

    func testMultiTouchGesturesAreNeverTakenFromTheScene() {
        for n in [2, 3] {
            XCTAssertFalse(yields(n, CGPoint(x: 0, y: 40)), "\(n)손가락 팬(이동)을 페이지에 넘겼다")
        }
        XCTAssertFalse(yields(0, CGPoint(x: 0, y: 40)))
    }

    /// 시작 순간 이동량이 0이면 속도로 판정한다. 둘 다 0이면 회전(씬)에 둔다.
    func testVelocityDecidesWhenThereIsNoTranslationYet() {
        XCTAssertTrue(yields(1, .zero, CGPoint(x: 10, y: -400)))
        XCTAssertFalse(yields(1, .zero, CGPoint(x: 300, y: 50)))
        XCTAssertFalse(yields(1, .zero, .zero))
        // 이동량이 있으면 속도보다 이동량이 우선이다.
        XCTAssertFalse(yields(1, CGPoint(x: 20, y: 1), CGPoint(x: 0, y: 900)))
    }

    // MARK: - 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compactSource(_ rel: String) throws -> String {
        let s = try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
        return s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: start), start)
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), end)
        return String(s[a.upperBound..<b.lowerBound])
    }

    /// SceneKit 기본 컨트롤(allowsCameraControl)은 꺼져 있고, 우리 두 인식기가 같은 카메라 컨트롤러를 구동한다.
    ///   계측: SceneKit 인식기가 떠 있는 한 부모 스크롤 팬은 시작하지 못했다 — 대리자 재정의·실패 대기로는 고쳐지지 않았다.
    func testTheSceneDrivesItsOwnCameraGesturesSoThePageCanScroll() throws {
        let s = try compactSource("DiveComputer/Underwater3DRouteView.swift")
        XCTAssertTrue(s.contains("let view = PageScrollFriendlySCNView(frame: .zero, options: nil)"),
                      "씬이 다시 기본 SCNView다 — 세로 스크롤을 삼킨다")
        XCTAssertFalse(s.contains("let view = SCNView()"))
        XCTAssertTrue(s.contains("view.allowsCameraControl = false"),
                      "SceneKit 기본 제스처가 다시 켜졌다 — 씬 위에서 시작한 세로 스와이프가 페이지를 스크롤하지 못한다")
        XCTAssertFalse(s.contains("view.allowsCameraControl = true"))

        let cls = try slice(s, from: "final class PageScrollFriendlySCNView: SCNView {", to: "final class RouteSceneGestureDelegate")
        XCTAssertTrue(cls.contains("orbitPan.maximumNumberOfTouches = 1"))
        XCTAssertTrue(cls.contains("orbitPan.delegate = gestureDelegate") && cls.contains("zoomPinch.delegate = gestureDelegate"))
        XCTAssertTrue(cls.contains("addGestureRecognizer(orbitPan)") && cls.contains("addGestureRecognizer(zoomPinch)"),
                      "회전·확대 인식기를 붙이지 않는다 — 스크롤을 고치려고 조작을 없앤 것이 된다")
        // 회전 = 같은 카메라 컨트롤러(orbitTurntable·관성).
        for call in ["c.beginInteraction(p, withViewport: bounds.size)",
                     "c.continueInteraction(p, withViewport: bounds.size, sensitivity: 1)",
                     "c.endInteraction(p, withViewport: bounds.size, velocity: g.velocity(in: self))"] {
            XCTAssertTrue(cls.contains(call), call)
        }
        XCTAssertTrue(cls.contains("c.interactionMode = .orbitTurntable") && cls.contains("c.inertiaEnabled = true"))
        // 확대 = 순수 함수가 정한 거리로.
        XCTAssertTrue(cls.contains("let desired = RouteSceneGesturePolicy.zoomedDistance(current: current, pinchFactor: factor, base: baseDistance)"))
        XCTAssertTrue(cls.contains("c.dolly(toTarget: desired - current)"), "확대 방향이 뒤집혔다(시뮬레이터 확인: 양수는 멀어진다)")
        // 씬을 만들 때 컨트롤러가 그 카메라·목표를 본다.
        XCTAssertTrue(s.contains("(view as? PageScrollFriendlySCNView)?.attachCameraController( camera: cameraNode, target: SCNVector3(0, -Float(maxDepth) / 2, 0))"),
                      "카메라 컨트롤러가 씬의 카메라를 모른다 — 회전·확대가 아무것도 움직이지 않는다")

        let delegate = try slice(s, from: "final class RouteSceneGestureDelegate: NSObject, UIGestureRecognizerDelegate {",
                                 to: "enum RouteSceneGesturePolicy {")
        XCTAssertTrue(delegate.contains("return !RouteSceneGesturePolicy.yieldsToPageScroll(touchCount: pan.numberOfTouches,"),
                      "회전 팬이 수직 시작에서도 시작한다 — 세로 스와이프가 페이지 대신 카메라를 움직인다")
        XCTAssertTrue(delegate.contains("gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView"),
                      "부모 스크롤 팬이 회전 팬만 기다려야 한다 — 핀치까지 기다리면(한 손가락에서 끝까지 '가능') 스크롤이 막힌다")
    }

    func testZoomDistanceFollowsThePinchWithinBounds() {
        typealias P = RouteSceneGesturePolicy
        XCTAssertEqual(P.zoomedDistance(current: 100, pinchFactor: 2, base: 100), 50, accuracy: 0.001, "벌리면 가까이")
        XCTAssertEqual(P.zoomedDistance(current: 100, pinchFactor: 0.5, base: 100), 200, accuracy: 0.001, "오므리면 멀리")
        XCTAssertEqual(P.zoomedDistance(current: 30, pinchFactor: 4, base: 100), 25, accuracy: 0.001, "가까이 한계 0.25배")
        XCTAssertEqual(P.zoomedDistance(current: 250, pinchFactor: 0.5, base: 100), 300, accuracy: 0.001, "멀리 한계 3배")
        XCTAssertEqual(P.zoomedDistance(current: 80, pinchFactor: 1, base: 100), 80, accuracy: 0.001)
        for bad: Float in [0, -1, .nan, .infinity] {
            XCTAssertEqual(P.zoomedDistance(current: 80, pinchFactor: bad, base: 100), 80, "잘못된 핀치 배율 \(bad)가 카메라를 움직였다")
        }
        XCTAssertEqual(P.zoomedDistance(current: 40, pinchFactor: 2, base: 0), 20, accuracy: 0.001, "기준 거리가 없으면 현재 거리 기준")
    }

    /// 안내 문구도 '좌우로' 드래그해 회전한다고 말한다(수직 드래그는 이제 페이지 스크롤).
    func testTheGestureHintSaysSideways() throws {
        let en = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/en.lproj/Localizable.strings"), encoding: .utf8)
        XCTAssertTrue(en.contains("\"route.3d.hint\" = \"Drag sideways to rotate · pinch to zoom\";"))
        let ko = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/ko.lproj/Localizable.strings"), encoding: .utf8)
        XCTAssertTrue(ko.contains("\"route.3d.hint\" = \"좌우로 드래그해 회전 · 핀치로 확대\";"))
    }
}
