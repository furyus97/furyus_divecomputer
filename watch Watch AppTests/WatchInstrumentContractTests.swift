//
//  WatchInstrumentContractTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 워치 계기의 축·단위·페이지 상태 계약.
//
//  W1  STA 심박 그래프가 40~110 bpm으로 **고정 클램프**돼, 이 페이지의 존재 이유인 무호흡 서맥
//      구간이 축 바닥에 붙어 평평한 선이 됐다. 엔진은 20~260 bpm을 모두 기록하고, 같은 페이지의
//      LOWEST HR 판독부는 클램프 없이 실제 최솟값을 찍으므로 그래프와 숫자가 어긋났다.
//  W2  수심 프로파일의 실제 y축 상한(samples.max()*1.1)이 하단 라벨(maxScale)과 달라,
//      라벨이 가리키는 위치에 그 수심이 없었다.
//  W3  AVG PACE의 분자는 '거리가 기록된 시도'인데 분모는 **모든** 시도의 시간이라 페이스가 느리게 나왔다.
//  W4  프리다이브 상승속도가 미터 사용자에겐 m/s, 피트 사용자에겐 ft/min — 같은 계기 한 칸의
//      표시 차원이 단위 설정에 따라 바뀌어 같은 상승이 1.0과 197로 보였다(197배).
//  W5  MOD를 nearest 반올림해 **상한을 실제보다 깊게** 적었고, 아이폰과 자릿수가 달라 같은 탱크에
//      다른 숫자를 보여줬다. 구조적 원인은 워치 UnitConversion에 formatDepth가 아예 없던 것이다.
//  W6  레거시 레이아웃에서 크라운은 5페이지를 도는데 화면·점은 4개뿐이었고,
//      AOD↔손목 올림 전환마다 크라운 상태가 0으로 리셋돼 페이지 1로 점프했다.
//

import XCTest
@testable import watch_Watch_App

final class WatchInstrumentContractTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// W1. HR 축이 계열에서 나와야 하고, 눈금도 함께 움직여야 한다.
    func testW1_heartAxisFollowsTheSeries() throws {
        let src = try source("watch Watch App/Components/Freedive/FreediveStaticPages.swift")
        XCTAssertFalse(src.contains("let lo = 40.0, hi = 110.0"),
                       "심박 축이 여전히 40~110으로 고정돼 있다 — 서맥 구간이 평평해진다")
        XCTAssertTrue(src.contains("let sMin = series.min() ?? 40.0"),
                      "축이 실제 계열에서 나오지 않는다")
        XCTAssertFalse(src.contains("private let axis: [Double] = [100, 70, 40]"),
                       "눈금 라벨이 고정이라 동적 축과 어긋난다")
        XCTAssertTrue(src.contains("round5(hi), round5((lo + hi) / 2), round5(lo)"),
                      "눈금이 축과 함께 움직이지 않는다")
    }

    /// W2. 프로파일 축 상한이 라벨과 같아야 한다.
    func testW2_profileAxisMatchesItsLabel() throws {
        let src = try source("watch Watch App/Components/Freedive/FreediveDepthPages.swift")
        XCTAssertFalse(src.contains("(samples.max() ?? 0) * 1.1"),
                       "축 상한이 라벨(maxScale)과 다른 값으로 늘어난다")
        XCTAssertTrue(src.contains("let peak = max(maxScale, 1)"),
                      "축 상한이 maxScale을 쓰지 않는다")
    }

    /// W3. AVG PACE의 분자·분모 모집단이 같아야 한다.
    func testW3_avgPaceNumeratorAndDenominatorMatch() throws {
        let src = try source("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertTrue(src.contains("let measured = engine.subDives.filter { ($0.distance ?? 0) > 0.5 }"),
                      "분모가 거리 미기록 시도의 시간까지 더한다 — 페이스가 실제보다 느리게 나온다")
        XCTAssertFalse(src.contains("seconds: engine.subDives.map(\\.duration).reduce(0, +)"),
                       "옛 분모가 남아 있다")
    }

    /// W4. 상승속도 표시 차원이 단위와 무관하게 분당이어야 한다.
    func testW4_freediveAscentIsAlwaysPerMinute() throws {
        let src = try source("watch Watch App/FreediveMainScreen.swift")
        XCTAssertFalse(src.contains("fractionDigits: 1))m/s"),
                       "미터 사용자에게만 m/s를 찍는 옛 경로가 남아 있다")
        XCTAssertTrue(src.contains(#""\(UnitConversion.decimal(value, fractionDigits: 0))\(depthUnit.symbol)/min""#),
                      "상승속도가 분당으로 통일되지 않았다")
    }

    /// W5. MOD는 내림 + 아이폰과 같은 포맷 경로여야 한다.
    func testW5_modRoundsDownAndSharesTheFormatPath() throws {
        let gas = try source("watch Watch App/GasSelectionView.swift")
        XCTAssertFalse(gas.contains(#"String(format: "%.0f%@", displayMOD(), depthUnitLabel)"#),
                       "MOD가 여전히 nearest 반올림이다 — 상한을 실제보다 깊게 적는다(비보수)")
        XCTAssertTrue(gas.contains("floorToDisplayStep(calculateMOD())"),
                      "MOD가 내림되지 않는다")
        // 구조적 원인: 워치에 formatDepth가 없었다.
        let uc = try source("watch Watch App/UnitConversion.swift")
        XCTAssertTrue(uc.contains("static func formatDepth(_ meters: Double?, unit: DepthUnit"),
                      "워치 UnitConversion에 formatDepth가 없다 — CLAUDE.md의 단위 계약을 워치에서 강제할 수 없다")
        XCTAssertTrue(uc.contains("static func formatTemp(_ celsius: Double?, unit: TemperatureUnit"),
                      "워치 UnitConversion에 formatTemp가 없다")
    }

    /// W6. 크라운 범위·점 개수가 활성 레이아웃을 따르고, 생성 시 동기화돼야 한다.
    func testW6_crownMatchesTheActiveLayoutAndSyncsOnAppear() throws {
        let src = try source("watch Watch App/ScubaMainScreenV2.swift")
        XCTAssertTrue(src.contains("private var activePageCount: Int { useLegacyLayout ? 4 : pageCount }"),
                      "활성 레이아웃의 페이지 수 개념이 없다")
        XCTAssertTrue(src.contains("from: 0, through: Double(activePageCount - 1),"),
                      "크라운 범위가 레이아웃과 무관하게 걸려 있다 — 레거시에서 5번째 스톱이 생긴다")
        XCTAssertTrue(src.contains("ForEach(0..<activePageCount, id: \\.self) { i in"),
                      "페이지 점 개수가 고정이다")
        XCTAssertTrue(src.contains("lastSnappedPage = clamped"),
                      "생성 시 크라운 상태를 현재 페이지와 맞추지 않는다 — AOD 전환마다 페이지 1로 점프한다")
    }
}
