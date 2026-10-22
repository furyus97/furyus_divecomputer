//
//  AuditRoundThreeWatchFixesTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 확정분 — 워치 로그 표시) — 각 테스트가 무엇을 막는지 말한다.
//
//  공통 주제 하나: **없는 값을 실측처럼 보여주지 않는다.**
//   · 프리다이브 세션 로그는 저장 시점에 avgDepth·maxAscentRate를 0으로, depthSamples를 []로 쓴다
//     (DiveMainView의 두 저장 지점). 그런데 상세 화면은 CWT/FIM에서 그 0을 '평균 수심 0.0m',
//     '최대 상승 0.0m/min'으로 그렸고, 같은 화면의 최대수심은 실측이라 한 카드가 스스로를 부정했다.
//   · 로그북 목록은 종목을 보지 않고 언제나 maxDepth를 찍어 STA/DYN 세션이 '0.0m'가 됐다.
//     상세 화면에는 이미 판정자가 있었는데 목록 사본에만 미러가 빠진, 전형적인 '사본 분기' 결함이다.
//     그래서 판정자를 **모델로 올려** 두 화면이 갈라질 수 없게 만든다.
//

import XCTest
@testable import watch_Watch_App

final class AuditRoundThreeWatchFixesTests: XCTestCase {

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    /// #filePath는 **헬퍼의 기본 인자**로만 받는다 — test 메서드에 달면 발견되지 않는다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 전제: 저장부는 실제로 0을 쓴다

    /// 이 배치의 표시 게이트는 '값이 애초에 기록되지 않는다'는 사실 위에 서 있다.
    /// 누군가 나중에 실제 평균 수심을 집계하도록 저장부를 고치면 이 테스트가 먼저 깨져,
    /// 표시 게이트를 함께 되돌려야 한다는 것을 알려준다.
    func testFreediveSaveSitesStillRecordNoDepthAggregates() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertEqual(src.components(separatedBy: "avgDepth: 0,").count - 1, 2,
                       """
                       프리다이브 저장 지점의 `avgDepth: 0`이 2곳이 아니다. 저장부가 실제 값을 집계하도록 \
                       바뀌었다면 상세 화면의 표시 게이트(!isFreedive)도 함께 재검토해야 한다.
                       """)
        XCTAssertEqual(src.components(separatedBy: "maxAscentRate: 0,").count - 1, 2,
                       "프리다이브 저장 지점의 `maxAscentRate: 0`이 2곳이 아니다 — 같은 이유로 재검토가 필요하다")
    }

    // MARK: - 판정자는 모델 한 곳에서 온다

    func testTheDepthDisciplineDecisionLivesOnTheModel() throws {
        let rec = compact(try source("DiveLogRecord.swift"))
        XCTAssertTrue(rec.contains("var freediveUsesDepth: Bool {"),
                      "판정자가 모델에 없다 — 화면마다 사본을 두면 이번처럼 한쪽만 고쳐진다")
        XCTAssertTrue(rec.contains("if tag == \"STA\" || tag == \"DYN\" || tag == \"DNF\" { return false }"),
                      "STA/DYN/DNF 판정이 없다")
        XCTAssertTrue(rec.contains("return maxDepth > 0.05"),
                      "태그 없는 구 로그의 데이터 폴백이 없다 — 종목 태그 이전 로그가 전부 오분류된다")
    }

    /// 상세 화면은 **자기 사본을 갖지 않고** 모델에 위임해야 한다.
    func testDetailViewDelegatesToTheModelInsteadOfCopyingTheRule() throws {
        let det = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(det.contains("private var freediveUsesDepth: Bool { dive.freediveUsesDepth }"),
                      "상세 화면이 판정 규칙 사본을 다시 들고 있다 — 사본이 갈라진 것이 이번 결함이다")
        XCTAssertFalse(det.contains("if [\"CWT\", \"CWTB\", \"FIM\"].contains(freediveTag) { return true }"),
                       "판정 규칙 사본이 상세 화면에 남아 있다")
    }

    func testLogbookRowUsesTheSameDecision() throws {
        let log = compact(try source("WatchLogbookView.swift"))
        XCTAssertTrue(log.contains("dive.freediveUsesDepth"),
                      """
                      로그북 목록이 종목을 보지 않는다 — STA/DYN 세션의 대표값이 '0.0m'로 찍힌다. \
                      상세 화면은 이미 고쳐져 있어 같은 로그가 화면마다 다른 값을 보여준다.
                      """)
        XCTAssertTrue(log.contains("dive.freediveHeadlineText ?? \"—\""),
                      "수심을 쓰지 않는 종목의 대표값(거리·호흡정지)을 그리지 않는다")
        XCTAssertFalse(log.contains("Text(logDepthVal(dive.maxDepth) + logDepthSym()) .font(.system(size: 14, weight: .bold, design: .rounded)) .foregroundColor(.white) .monospacedDigit() }"),
                       "무조건 최대수심을 찍던 형태가 남아 있다")
    }

    // MARK: - 기록되지 않은 값은 행 자체를 그리지 않는다

    func testUnrecordedFreediveAggregatesAreNotDrawnAtAll() throws {
        let det = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(det.contains("if !isFreedive { detailRow(icon: \"chart.line.downtrend.xyaxis\", label: \"log.avg_depth\".localized,"),
                      """
                      평균 수심 행이 프리다이브 전체에서 숨겨지지 않는다. 저장부가 종목과 무관하게 0을 쓰므로 \
                      CWT/FIM에서 '평균 수심 0.0m'가 실측처럼 표시된다 — 같은 화면의 최대수심은 실측이다.
                      """)
        XCTAssertTrue(det.contains("if !isFreedive { detailRow(icon: \"arrow.up\", label: \"log.max_ascent\".localized,"),
                      "최대 상승 행이 프리다이브 전체에서 숨겨지지 않는다(저장부 maxAscentRate: 0)")
    }

    /// 수심 종목이라도 세션 로그의 depthSamples는 비어 있다 — 빈 축만 그리는 대신 실제 기록을 보여준다.
    func testEmptyProfileFallsBackToTheSubDiveList() throws {
        let det = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(det.contains("if !freediveUsesDepth || dive.depthSamples.count < 2 { freediveSubDiveCard"),
                      """
                      프로파일 샘플이 없어도 DepthGraphView를 그린다 — CWT/FIM 세션 로그는 depthSamples가 \
                      []로 저장되므로 축만 있는 빈 그래프가 나온다(그래프 헤더는 'Max 32.4m'를 찍는다).
                      """)
    }

    // MARK: - 목표 수심 스테퍼가 표시 단위 격자에 착지한다

    func testTargetDepthStepperStepsOnTheDisplayUnitGrid() throws {
        let src = compact(try source("WatchSettingsView.swift"))
        XCTAssertTrue(src.contains("value: targetDepthInDisplayUnit, in: settingsManager.settings.depthUnit == .feet ? 17...131 : 5...40, step: settingsManager.settings.depthUnit == .feet ? 10 : 5"),
                      """
                      목표 수심 스테퍼가 표시 단위로 움직이지 않는다. 저장 단위(m)에 10 ft 상당의 \
                      스텝을 걸면 **기준점**이 격자에서 벗어난 채로 남아, 60·80·100 ft에 영영 닿지 않는다.
                      """)
        XCTAssertTrue(src.contains("let snapped = (newValue / 10).rounded() * 10"),
                      "set에서 표시 단위 격자로 스냅하지 않는다 — 기존 사용자의 off-grid 값이 그대로 이어진다")
        XCTAssertFalse(src.contains("step: settingsManager.settings.depthUnit == .feet ? 10 * UnitConversion.feetToMeters : 5"),
                       "미터 저장값에 10 ft 스텝을 걸던 형태가 돌아왔다")
    }

    /// 회귀 재현: 기본값 30 m는 98.4 ft다. 거기서 ±10 ft로는 …78/88/98/108… 에만 닿고
    /// 실제로 쓰는 60·80·100 ft에는 **어떤 조작으로도** 도달할 수 없었다.
    func testSixtyEightyAndHundredFeetWereUnreachableFromTheDefault() {
        let base = UnitConversion.depthInFeet(fromMeters: 30.0)
        var reachable = Set<Int>()
        var v = base
        while v <= 131 { reachable.insert(Int(v.rounded())); v += 10 }
        v = base
        while v >= 17 { reachable.insert(Int(v.rounded())); v -= 10 }
        for target in [60, 80, 100] {
            XCTAssertFalse(reachable.contains(target),
                           "\(target) ft가 옛 격자로 도달 가능하다 — 이 회귀 서술을 다시 검토해야 한다")
        }
        // 스냅 뒤의 격자값은 저장 범위(5...40 m) 안에 있어야 한다.
        for target in [60.0, 80.0, 100.0] {
            let meters = UnitConversion.depthInMeters(fromFeet: target)
            XCTAssertTrue((5.0...40.0).contains(meters), "\(target) ft(\(meters) m)가 저장 범위를 벗어난다")
        }
    }

    // MARK: - 미정의 문자열 키

    /// 앞선 감사 수정이 만든 유일한 로케일 구멍이었다 — VoiceOver가 키를 그대로 읽었다.
    /// 새 키를 14개 만들지 않고, 뜻이 같고 이미 14/14인 기존 키를 재사용한다.
    /// ⚠️ 이 테스트의 첫 판은 `(file: StaticString = #filePath)` 파라미터를 달고 있었다. XCTest는
    ///   **인자 없는 test 메서드만 발견**하므로 그대로 조용히 실행되지 않았다(통과 목록에도 없었다).
    ///   기본값이 있어도 마찬가지다 — #filePath는 헬퍼로 내려야 한다.
    func testNoUndefinedLocalizationKeyOnTheCompassCard() throws {
        let swipe = try source("Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        XCTAssertFalse(swipe.contains("sensor.status.unavailable"),
                       "정의되지 않은 키가 남아 있다 — VoiceOver가 \"sensor.status.unavailable\"을 그대로 읽는다")

        let root = repoRoot().appendingPathComponent("watch Watch App")
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                    "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try String(contentsOf: root.appendingPathComponent("\(loc).lproj/Localizable.strings"),
                               encoding: .utf8)
            XCTAssertTrue(s.contains("\"compass.unavailable\""),
                          "\(loc)에 대체 키 compass.unavailable이 없다 — 재사용 전제가 깨졌다")
        }
    }
}
