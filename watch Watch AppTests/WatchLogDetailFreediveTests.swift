//
//  WatchLogDetailFreediveTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09, 출시 감사): 워치 로그 상세가 모든 로그를 스쿠버로 그렸다.
//
//  W1  STA/DYN/DNF 세션은 수심 센서를 쓰지 않아 maxDepth·avgDepth·maxAscentRate가 전부 0인데,
//      히어로에 "0.0 m", 통계에 "평균 수심 0.0 m"·"최대 상승 0.0 m/min"을 실측처럼 찍었다.
//  W2  세션의 실제 내용 — 종목 태그·잠수 횟수·수면 휴식·서브잠수 목록 — 이 어디에도 없었다.
//      같은 로그를 아이폰 상세는 v2.0부터 전부 보여준다(한 로그를 두 기기가 다르게 말한다).
//  W3  2페이지의 수심 그래프는 STA/DYN 세션에서 그릴 샘플이 없어 빈 축만 남았다.
//
//  뷰의 private 프로퍼티는 호출할 수 없으므로 소스 계약으로 고정하고, 판정 규칙 자체는
//  같은 로직을 독립 구현해 태그별로 검증한다.
//

import XCTest
@testable import watch_Watch_App

final class WatchLogDetailFreediveTests: XCTestCase {

    private func detailSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveLogDetailView.swift"),
                          encoding: .utf8)
    }

    /// W1. 수심 유래 값(평균 수심·최대 상승)은 **프리다이브 전체**에서 그리지 않는다.
    ///
    /// v2.0.1 (감사 3라운드): 첫 판은 게이트를 `freediveUsesDepth`로 고정했다. 그런데 그 값은
    ///   CWT/FIM에서 참이고, 저장부는 **종목과 무관하게** avgDepth·maxAscentRate에 0을 쓴다
    ///   (DiveMainView의 두 저장 지점). 그래서 수심 종목 로그에서 '평균 수심 0.0m'·
    ///   '최대 상승 0.0m/min'이 실측처럼 찍혔고, 같은 화면의 최대수심은 실측이라 한 카드가
    ///   스스로를 부정했다. 게이트를 `!isFreedive`로 좁힌다.
    func testW1_depthDerivedRowsAreGated() throws {
        let src = try detailSource()
        XCTAssertTrue(src.contains("private var freediveUsesDepth: Bool"),
                      "종목이 수심을 쓰는지 판정하는 곳이 없다 — STA/DYN에 0.0 m가 실측처럼 찍힌다")

        for anchor in ["label: \"log.avg_depth\".localized", "label: \"log.max_ascent\".localized"] {
            guard let r = src.range(of: anchor) else { return XCTFail("행을 찾지 못했다: \(anchor)") }
            let before = String(src[..<r.lowerBound].suffix(320))
            XCTAssertTrue(before.contains("if !isFreedive {"),
                          "\(anchor) 행이 프리다이브 가드 밖에 있다 — 저장되지 않은 0이 실측처럼 찍힌다")
        }
    }

    /// W1. 히어로 수심도 같은 가드 안에 있고, 대체 값이 준비돼야 한다.
    func testW1_heroFallsBackToDisciplineValue() throws {
        let src = try detailSource()
        XCTAssertTrue(src.contains("} else if let hero = freediveHeroValue {"),
                      "수심을 쓰지 않는 종목의 히어로 대체 값이 없다")
        XCTAssertTrue(src.contains("private var freediveHeroValue: (value: String, caption: String)?"),
                      "히어로 대체 값 계산이 사라졌다")
        // DYN/DNF는 거리, 그 외(STA)는 호흡정지 시간.
        XCTAssertTrue(src.contains("if freediveIsDynamic {"),
                      "DYN/DNF의 히어로가 거리로 갈라지지 않는다")
        XCTAssertTrue(src.contains("FreediveFormat.clock(longest, padMinutes: true)"),
                      "STA 히어로가 최장 호흡정지를 쓰지 않는다")
    }

    /// W2. 종목 태그·횟수·수면 휴식·서브잠수 목록이 화면에 있어야 한다.
    func testW2_sessionContentIsShown() throws {
        let src = try detailSource()
        XCTAssertTrue(src.contains("label: \"freedive.discipline.title\".localized"),
                      "종목 태그 행이 없다")
        XCTAssertTrue(src.contains("label: \"freedive.stat.reps\".localized"),
                      "잠수 횟수 행이 없다")
        XCTAssertTrue(src.contains("label: \"freedive.rest.surface\".localized"),
                      "수면 휴식 합계 행이 없다")
        XCTAssertTrue(src.contains("private var freediveSubDiveCard: some View"),
                      "서브잠수 목록이 없다 — 세션의 내용이 여전히 보이지 않는다")
    }

    /// W3. 2페이지가 수심 없는 종목에서 목록으로 갈라져야 한다.
    func testW3_depthPageSwitchesToSubDiveList() throws {
        let src = try detailSource()
        guard let r = src.range(of: "private var depthGraphPage: some View") else {
            return XCTFail("2페이지를 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(600))
        // v2.0.1 (감사 3라운드): 조건이 넓어졌다. 수심 종목(CWT/FIM)도 **세션 로그**는
        //   depthSamples를 []로 저장하므로(프로파일은 FreediveSubDive.depthSamples에 있다)
        //   축만 있는 빈 그래프가 나왔다 — 그래프 헤더는 'Max 32.4m'를 찍는데도.
        XCTAssertTrue(block.contains("if !freediveUsesDepth || dive.depthSamples.count < 2 {"),
                      "빈 프로파일에서도 수심 그래프를 그린다 — 축만 남은 화면이 된다")
        XCTAssertTrue(block.contains("freediveSubDiveCard"),
                      "대체 화면이 서브잠수 목록이 아니다")
    }

    /// 판정 규칙 재현 — 태그가 1순위, 태그 없는 구 로그만 데이터 폴백.
    private func usesDepth(tag: String, maxDepth: Double) -> Bool {
        if tag == "STA" || tag == "DYN" || tag == "DNF" { return false }
        if ["CWT", "CWTB", "FIM"].contains(tag) { return true }
        return maxDepth > 0.05
    }

    func testDisciplineRuleByTag() {
        XCTAssertFalse(usesDepth(tag: "STA", maxDepth: 0))
        XCTAssertFalse(usesDepth(tag: "DYN", maxDepth: 1.2))   // 워크아웃 부수 수심에 속으면 안 된다
        XCTAssertFalse(usesDepth(tag: "DNF", maxDepth: 0.8))
        XCTAssertTrue(usesDepth(tag: "CWT", maxDepth: 32))
        XCTAssertTrue(usesDepth(tag: "FIM", maxDepth: 0))      // 태그가 있으면 데이터로 뒤집지 않는다
        // 태그 없는 구 로그
        XCTAssertTrue(usesDepth(tag: "", maxDepth: 18))
        XCTAssertFalse(usesDepth(tag: "", maxDepth: 0))
    }

    /// 거리는 항상 m로 저장하고 표시할 때만 기록 당시 풀 단위로 되돌린다.
    func testPoolDistanceRoundTripsToRecordedUnit() {
        let yards25 = 25.0 * 0.9144
        var sub = FreediveSubDive(index: 1, maxDepth: 0, duration: 90, surfaceIntervalBefore: 0)
        sub.distance = yards25 * 3
        sub.poolIsYards = true
        let shown = (sub.poolIsYards ?? false) ? (sub.distance! / 0.9144) : sub.distance!
        XCTAssertEqual(shown, 75, accuracy: 0.01, "야드 풀 3랩이 75 yd로 되돌아오지 않는다")

        sub.poolIsYards = false
        sub.distance = 75
        let metric = (sub.poolIsYards ?? false) ? (sub.distance! / 0.9144) : sub.distance!
        XCTAssertEqual(metric, 75, accuracy: 0.01)
    }
}
