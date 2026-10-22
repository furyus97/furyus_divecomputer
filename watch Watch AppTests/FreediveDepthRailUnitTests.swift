//
//  FreediveDepthRailUnitTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 프리다이브 수심 레일의 눈금 라벨도 사용자 단위여야 한다.
//
//  스쿠버 레일(V5ReferenceDepthGauge)은 `isFeet`로 라벨을 환산한다. 프리다이브 레일
//  (FreediveVerticalGauge)에는 그 인자 자체가 없어, 피트 설정 사용자에게 판독부는 "93 ft",
//  바로 옆 레일 눈금은 "0/10/20/30/40"(m)이 함께 찍혔다 — 3.28배 어긋난 두 숫자가 한 화면에
//  나란히 있었다. 다이버가 레일을 보고 수심을 가늠하면 실제보다 훨씬 깊다고 읽는다.
//
//  같은 게이지를 DYN 거리 바도 쓰는데, 거리는 이미 풀 단위(m 또는 yd)로 넘어오므로
//  환산하면 안 된다 — 그래서 기본값은 false이고 수심 페이지에서만 켠다.
//

import XCTest
@testable import watch_Watch_App

final class FreediveDepthRailUnitTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// U1. 게이지가 라벨을 환산할 수 있어야 하고, 기본값은 환산하지 않음(거리 바 보호).
    func testU1_gaugeConvertsLabelsAndDefaultsToNoConversion() throws {
        let kit = try source("watch Watch App/Components/Freedive/FreediveReferenceKit.swift")
        XCTAssertTrue(kit.contains("var isFeet: Bool = false"),
                      "레일에 단위 인자가 없다 — 피트 사용자에게 m 눈금이 찍힌다. "
                      + "기본값은 false여야 DYN 거리 바(이미 풀 단위)가 이중 환산되지 않는다")
        XCTAssertTrue(kit.contains(#"Text("\(isFeet ? Int((v * 3.28084).rounded()) : Int(v))")"#),
                      "눈금 라벨이 사용자 단위로 환산되지 않는다")
    }

    /// U2. 수심 페이지가 실제로 켜서 넘기는가 — 인자만 있고 안 쓰면 결함은 그대로다.
    func testU2_depthPageActuallyPassesTheUnit() throws {
        let pages = try source("watch Watch App/Components/Freedive/FreediveDepthPages.swift")
        XCTAssertTrue(pages.contains("isFeet: isFeet)"),
                      "수심 히어로가 레일에 단위를 넘기지 않는다")
        let pager = try source("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertTrue(pager.contains("isFeet: depthUnit == .feet"),
                      "페이저가 설정의 수심 단위를 히어로에 넘기지 않는다 — "
                      + "기호 문자열 비교 같은 우회로로 되돌아갔는지 확인할 것")
    }

    /// U3. DYN 거리 바는 환산하면 안 된다(거리는 이미 풀 단위).
    func testU3_distanceGaugeIsNotConverted() throws {
        let dyn = try source("watch Watch App/Components/Freedive/FreediveDynamicPages.swift")
        XCTAssertFalse(dyn.contains("isFeet"),
                       "DYN 거리 바가 단위 환산을 켰다 — 거리는 이미 풀 단위(m/yd)라 이중 환산된다")
    }

    /// U4. 스쿠버 레일의 환산 계수와 같은 값인지(두 레일이 다른 상수를 쓰면 눈금이 어긋난다).
    func testU4_matchesTheScubaRailConversion() throws {
        let scuba = try source("watch Watch App/ScubaMainScreenV2.swift")
        XCTAssertTrue(scuba.contains("isFeet ? Int((Double(mark) * 3.28084).rounded()) : mark"),
                      "스쿠버 레일의 환산이 바뀌었다 — 프리다이브 레일과 같은 계수를 유지할 것")
    }
}
