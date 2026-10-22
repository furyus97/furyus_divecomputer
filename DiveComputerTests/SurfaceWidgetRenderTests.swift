//
//  SurfaceWidgetRenderTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 위젯 뷰를 ImageRenderer로 실제로 그려 본다(프리뷰 없이). 시뮬레이터에서 위젯을 붙이기 어렵기 때문에
//  각 패밀리 × 상태(대기 중·종료·없음 / 휴식 중·48 h 초과·없음)가 크래시 없이 그려지는지, 크기가 패밀리 크기인지 확인한다.
//  `TEST_RUNNER_SURFACE_WIDGET_SNAPSHOT_DIR=/경로`를 주면 PNG를 남긴다(검토용 스크린샷).
//  문자열은 앱 번들에서 찾으므로 키 이름으로 보일 수 있다 — 문구 폭은 SurfaceWidgetTextFitTests가 잰다.
//

import XCTest
import SwiftUI
import WidgetKit
@testable import DiveComputer

@MainActor
final class SurfaceWidgetRenderTests: XCTestCase {

    /// 실제 현재 시각 — Text(timerInterval:)·timer 스타일은 렌더 순간의 시스템 시계로 그려지므로 고정 과거 시각이면 0:00이 된다.
    private let now = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60)

    private var states: [(String, SurfaceWidgetSnapshot?)] {
        let lastEnd = now.addingTimeInterval(-100 * 60)
        return [
            ("active", SurfaceWidgetSnapshot(minimumWaitEnd: lastEnd.addingTimeInterval(18 * 3600), lastDiveEnd: lastEnd,
                                             lastDiveStart: lastEnd.addingTimeInterval(-2700),
                                             lastDiveMaxDepthMeters: 18.4, lastDiveDurationSeconds: 2700)),
            ("ended", SurfaceWidgetSnapshot(minimumWaitEnd: now.addingTimeInterval(-3600), lastDiveEnd: now.addingTimeInterval(-13 * 3600),
                                            lastDiveStart: now.addingTimeInterval(-14 * 3600),
                                            lastDiveMaxDepthMeters: 30, lastDiveDurationSeconds: 3000, usesFeet: true)),
            ("old", SurfaceWidgetSnapshot(minimumWaitEnd: now.addingTimeInterval(-40 * 3600), lastDiveEnd: now.addingTimeInterval(-60 * 3600),
                                          lastDiveStart: now.addingTimeInterval(-61 * 3600),
                                          lastDiveMaxDepthMeters: 12, lastDiveDurationSeconds: 2400)),
            ("empty", nil),
        ]
    }

    private let families: [(WidgetFamily, CGSize)] = [
        (.systemSmall, CGSize(width: 158, height: 158)),
        (.systemMedium, CGSize(width: 338, height: 158)),
        (.accessoryRectangular, CGSize(width: 160, height: 72)),
        (.accessoryCircular, CGSize(width: 72, height: 72)),
        (.accessoryInline, CGSize(width: 200, height: 22)),
    ]

    /// 홈 화면 위젯은 시스템 콘텐츠 여백(16 pt)이 있다 — 같은 여백을 두고 그린다.
    private func render<V: View>(_ view: V, size: CGSize, margin: CGFloat, name: String) throws {
        let framed = view
            .padding(margin)
            .frame(width: size.width, height: size.height)
            .background(SurfaceWidgetTokens.abyss)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "\(name): 렌더 실패")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1, name)
        XCTAssertEqual(image.size.height, size.height, accuracy: 1, name)
        if let dir = ProcessInfo.processInfo.environment["SURFACE_WIDGET_SNAPSHOT_DIR"], let png = image.pngData() {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ios_\(name).png"))
        }
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    override func tearDown() {
        SurfaceWidgetText.bundle = .main
        super.tearDown()
    }

    /// 위젯 익스텐션의 실제 문자열로 그린다(저장소의 NoFlyWidget/<lang>.lproj를 번들로 읽는다).
    func testEveryFamilyAndStateRendersInEnglishAndKorean() throws {
        for lang in ["en", "ko"] {
            let path = repoRoot().appendingPathComponent("NoFlyWidget/\(lang).lproj").path
            SurfaceWidgetText.bundle = try XCTUnwrap(Bundle(path: path), "\(lang).lproj 번들을 열 수 없다")
            XCTAssertNotEqual(SurfaceWidgetText.t("widget.min_wait.title"), "widget.min_wait.title",
                              "\(lang): 문자열을 찾지 못했다")
            try renderAll(prefix: lang)
        }
    }

    private func renderAll(prefix: String) throws {
        for (stateName, snapshot) in states {
            let entry = SurfaceWidgetEntry(date: now, snapshot: snapshot)
            for (family, size) in families {
                let margin: CGFloat = (family == .systemSmall || family == .systemMedium) ? 16 : 0
                try render(SurfaceMinimumWaitView(entry: entry, family: family), size: size, margin: margin,
                           name: "\(prefix)_minwait_\(family)_\(stateName)")
                try render(SurfaceIntervalView(entry: entry, family: family), size: size, margin: margin,
                           name: "\(prefix)_interval_\(family)_\(stateName)")
            }
        }
    }

    func testPlaceholderSampleIsAnActiveWaitWithASummary() {
        let e = SurfaceWidgetEntry.sample(now: now)
        guard case .active = SurfaceWidgetLogic.minimumWait(e.snapshot, now: now) else {
            return XCTFail("갤러리 예시는 대기 중 상태여야 한다")
        }
        XCTAssertNotNil(SurfaceWidgetText.lastDiveSummary(e.snapshot))
        XCTAssertNotNil(e.relevance, "대기 중에는 Smart Stack 우선순위를 준다")
        XCTAssertNil(SurfaceWidgetEntry(date: now, snapshot: nil).relevance)
    }
}
