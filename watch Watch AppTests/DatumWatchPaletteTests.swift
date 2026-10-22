//
//  DatumWatchPaletteTests.swift
//  watch Watch AppTests
//
//  2.3 Datum (오너 결정 2026-09-27 §1.1·§1.7) — 워치 Datum 색.
//
//   · 심박 잉크 #F07FC0은 빨강이 아니다: critical(#FF5156)·caution(#FFB224)·clear(#42D384)의 색상각에서 20° 이상 떨어져 있고
//     검정 위 대비 4.5:1 이상. 프리다이빙 보드·로그 상세의 심박 표시는 이 잉크를 쓰고(플래그 뒤), 신호 상실·스테일 수심은 빨강 그대로.
//   · 액센트는 보드 블루 #4BA3EC 하나 — 보드 밖 액센트 토큰(figmaCyan · v5AccentBlue · depth · surfaceInterval · ascent ·
//     파일별 brandCyan)이 플래그 뒤에서 그 값으로 바뀌고, 꺼져 있으면 종전 Pressure Cyan 그대로다.
//   · 워치 팔레트 플래그 UIRenewal.datumFreedivePalette(2.2 on/final 화면별 플래그 — 오너의 '프리다이빙 색', 심박 잉크와 보드 밖 액센트)는
//     Release ON, DEBUG 기본값도 ON. 꺼진 쪽(종전 색)은 그 플래그만 강제로 끄고 확인한다.
//
//  watchOS: test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다.
//

import XCTest
import SwiftUI
import UIKit
@testable import watch_Watch_App

final class DatumWatchPaletteTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[line.startIndex..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func hue(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0 else { return 0 }
        var h: Double
        if mx == r { h = (g - b) / d } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }
    private func hueDistance(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: 360); return min(d, 360 - d) }
    private func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    // MARK: - 심박 잉크

    func testTheHeartInkIsNotAnAlarmColour() {
        let h = DatumWatchPalette.heartRGB
        let heartHue = hue(h.r, h.g, h.b)
        let critical = hue(0xFF / 255.0, 0x51 / 255.0, 0x56 / 255.0)
        let caution = hue(0xFF / 255.0, 0xB2 / 255.0, 0x24 / 255.0)
        let clear = hue(0x42 / 255.0, 0xD3 / 255.0, 0x84 / 255.0)
        for (name, state) in [("critical", critical), ("caution", caution), ("clear", clear)] {
            XCTAssertGreaterThanOrEqual(hueDistance(heartHue, state), 20, "심박 잉크가 \(name) 상태색과 \(hueDistance(heartHue, state))°")
        }
        // systemPink(#FF375F)는 critical과 10° 남짓이라 쓰지 않는다 — 가드가 실제로 그것을 거른다는 전제 확인.
        XCTAssertLessThan(hueDistance(hue(1.0, 0x37 / 255.0, 0x5F / 255.0), critical), 20)
        // 검정 위 대비(텍스트 4.5:1).
        let contrast = (luminance(h.r, h.g, h.b) + 0.05) / 0.05
        XCTAssertGreaterThanOrEqual(contrast, 4.5, "심박 잉크 대비 \(contrast):1")
    }

    /// 경고가 아닌 심박 표시는 플래그 뒤에서 심박 잉크를 쓰고, 신호 상실(경고)은 빨강을 유지한다.
    func testNonAlarmHeartDisplaysUseTheInkAndAlarmsStayRed() throws {
        let depth = compact(try source("watch Watch App/Components/Freedive/FreediveDepthPages.swift"))
        XCTAssertEqual(depth.components(separatedBy: "DatumWatchPalette.heart(legacy: DiveColors.fdHeart)").count - 1, 3,
                       "깊이 페이지의 심박 라벨·글리프·값이 모두 심박 잉크를 거치지 않는다")
        XCTAssertFalse(depth.contains(".foregroundColor(DiveColors.fdHeart)"), "깊이 페이지에 빨간 심박 표시가 남았다")
        for file in ["FreediveStaticPages.swift", "FreediveDynamicPages.swift"] {
            let s = compact(try source("watch Watch App/Components/Freedive/\(file)"))
            XCTAssertTrue(s.contains("accent: DatumWatchPalette.heart(legacy: DiveColors.fdHeart), valueColor: DatumWatchPalette.heart(legacy: DiveColors.fdHeart)"),
                          "\(file): 심박 칸이 심박 잉크를 거치지 않는다")
            XCTAssertFalse(s.contains("accent: DiveColors.fdHeart"), "\(file): 빨간 심박 칸이 남았다")
        }
        // 신호 상실 글리프와 스테일 수심은 경고 — 빨강(fdHeart) 그대로.
        let pager = compact(try source("watch Watch App/Components/Freedive/FreediveReferencePager.swift"))
        XCTAssertTrue(pager.contains("(!isDepthSignalAvailable && discipline.usesDepthSensor) ? DiveColors.fdHeart : .white"))
        XCTAssertFalse(pager.contains("DatumWatchPalette.heart"), "경고(신호 상실)까지 심박 잉크로 바꿨다")
        let log = compact(try source("watch Watch App/DiveLogDetailView.swift"))
        XCTAssertEqual(log.components(separatedBy: "color: DatumWatchPalette.heart(legacy: DiveColors.heartRate))").count - 1, 2,
                       "로그 상세의 평균·최대 심박이 심박 잉크를 거치지 않는다")
        // 플래그가 꺼져 있으면 종전 색 그대로, 켜져 있으면 심박 잉크. 2.2 on/final: 종전에는 기본 실행(꺼짐)에서만 확인했다 —
        //   이제 팔레트 플래그를 강제로 끄고/켜고 둘 다 본다.
        withDatumScreen(.freedivePalette, on: false) {
            XCTAssertEqual(DatumWatchPalette.heart(legacy: DiveColors.fdHeart), DiveColors.fdHeart)
        }
        withDatumScreen(.freedivePalette, on: true) {
            XCTAssertEqual(DatumWatchPalette.heart(legacy: DiveColors.fdHeart), DatumWatchPalette.heart)
        }
    }

    // MARK: - 액센트

    func testTheAccentIsTheBoardBlueAndTheLegacyValueSurvivesWithTheFlagOff() throws {
        XCTAssertEqual(DatumWatchPalette.accent, DiveColors.v5ReferenceBlue, "워치 Datum 액센트가 보드 블루가 아니다")
        let tokens = compact(try source("watch Watch App/DiveDesignSystem.swift"))
        for token in ["static var figmaCyan: Color { DatumWatchPalette.accent(legacy: pressureCyan) }",
                      "static var v5AccentBlue: Color { DatumWatchPalette.accent(legacy: pressureCyan) }",
                      "static var depth: Color { DatumWatchPalette.accent(legacy: pressureCyan) }",
                      "static var surfaceInterval: Color { DatumWatchPalette.accent(legacy: pressureCyan) }",
                      "static var ascent: Color { DatumWatchPalette.accent(legacy: pressureCyan) }"] {
            XCTAssertTrue(tokens.contains(token), "보드 밖 액센트 토큰이 플래그 교체를 거치지 않는다: \(token)")
        }
        XCTAssertTrue(tokens.contains("static let pressureCyan = Color(red: DatumWatchPalette.pressureCyanRGB.r, green: DatumWatchPalette.pressureCyanRGB.g, blue: DatumWatchPalette.pressureCyanRGB.b)"))
        let p = DatumWatchPalette.pressureCyanRGB
        XCTAssertEqual(p.r, 0x16 / 255.0); XCTAssertEqual(p.g, 0xC7 / 255.0); XCTAssertEqual(p.b, 0xD9 / 255.0)
        for file in ["DiveLogDetailView.swift", "DepthGraphView.swift", "MapThumbnailView.swift", "WatchLogbookView.swift"] {
            let s = compact(try source("watch Watch App/\(file)"))
            XCTAssertFalse(s.contains("private let brandCyan"), "\(file): 브랜드 시안이 플래그 교체 없이 고정돼 있다")
            XCTAssertTrue(s.contains("private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }"), file)
        }
        // 보드 페이지 0–4는 이 토큰들을 쓰지 않는다 — 보드 픽셀은 플래그와 무관하다(오너 결정: 보드 팔레트 동결).
        let board = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let hero = try XCTUnwrap(board.range(of: "private var v5ReferenceMainContent: some View {"))
        let heroEnd = try XCTUnwrap(board.range(of: "private var v5CompassDepthPage: some View {", range: hero.upperBound..<board.endIndex))
        let heroBody = String(board[hero.upperBound..<heroEnd.lowerBound])
        for token in ["figmaCyan", "v5AccentBlue", "DiveColors.depth", "DiveColors.ascent", "DatumWatchPalette"] {
            XCTAssertFalse(heroBody.contains(token), "보드 히어로가 교체되는 액센트 토큰(\(token))을 읽는다")
        }
        // 2.2 on/final: 종전에는 기본 실행(꺼짐)에서만 확인했다 — 이제 팔레트 플래그를 강제로 끄고/켜고 둘 다 본다.
        withDatumScreen(.freedivePalette, on: false) {
            XCTAssertEqual(DiveColors.figmaCyan, DiveColors.pressureCyan, "플래그가 꺼져 있는데 액센트가 바뀌었다")
            XCTAssertEqual(DiveColors.v5AccentBlue, DiveColors.pressureCyan)
            XCTAssertEqual(DatumWatchPalette.accent(legacy: .orange), .orange)
        }
        withDatumScreen(.freedivePalette, on: true) {
            XCTAssertEqual(DiveColors.figmaCyan, DiveColors.v5ReferenceBlue, "플래그가 켜져 있는데 액센트가 보드 블루가 아니다")
            XCTAssertEqual(DatumWatchPalette.accent(legacy: .orange), DatumWatchPalette.accent)
        }
    }

    // MARK: - 플래그

    /// 워치 화면별 플래그 셋(클래식 · Ready · 팔레트)은 Release ON, DEBUG는 한 규칙(datumDebugValue — -uirLegacy 우선, -uirDatumOff 이름).
    ///   팔레트를 읽는 곳은 DatumWatchPalette의 두 함수뿐이다(DatumIntegrationContractTests I5가 워치 전체를 스캔한다).
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: '워치 phase8Datum — Release OFF · DEBUG -uirDatum opt-in' → '워치 화면별 플래그 셋 —
    ///   Release ON · DEBUG datumDebugValue(.화면)', 그리고 DEBUG 기본값 OFF → ON.
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testTheWatchFlagShipsOffAndIsOptInInDebug — 단언과 반대였다).
    func testTheWatchFlagsShipOnInReleaseAndFollowTheDebugRule() throws {
        let src = compact(try source("watch Watch App/UIRenewal.swift"))
        XCTAssertFalse(src.contains("phase8Datum"), "워치에 나뉘기 전 전체 플래그가 남았다")
        for (flag, screen) in [("datumClassic", "classic"), ("datumReady", "ready"), ("datumFreedivePalette", "freedivePalette")] {
            let head = try XCTUnwrap(src.range(of: "static var \(flag): Bool {"), "워치 \(flag) 선언 없음")
            let end = try XCTUnwrap(src.range(of: "#endif }", range: head.upperBound..<src.endIndex))
            let body = String(src[head.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
            XCTAssertEqual(body, "#if DEBUG return datumDebugValue(.\(screen)) #else return true",
                           "워치 \(flag)이 Release ON · DEBUG datumDebugValue(.\(screen))가 아니다 — \(body)")
        }
        let palette = compact(try source("watch Watch App/Components/Datum/DatumWatchPalette.swift"))
        XCTAssertTrue(palette.contains("static func accent(legacy: Color) -> Color { UIRenewal.datumFreedivePalette ? accent : legacy }"))
        XCTAssertTrue(palette.contains("static func heart(legacy: Color) -> Color { UIRenewal.datumFreedivePalette ? heart : legacy }"))
        guard datumRunsWithShippingDefaults else { return }
        XCTAssertTrue(UIRenewal.datumFreedivePalette, "검증 도구(DEBUG)의 기본값이 출시본(ON)과 다르다")
        XCTAssertTrue(UIRenewal.datumClassic)
        XCTAssertTrue(UIRenewal.datumReady)
        withDatumScreen(.ready, on: false) {
            XCTAssertFalse(UIRenewal.datumReady)
            XCTAssertTrue(UIRenewal.datumFreedivePalette, "Ready 강제가 팔레트까지 껐다")
        }
        XCTAssertNil(UIRenewal.datumTestOverride[.ready], "강제가 테스트 뒤에 남았다")
    }
}
