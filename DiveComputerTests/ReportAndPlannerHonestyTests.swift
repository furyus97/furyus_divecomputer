//
//  ReportAndPlannerHonestyTests.swift
//  DiveComputerTests
//
//  v1.1.7 (2026-09, 출시 감사 — 리포트/플래너 묶음). 모두 "없는 값을 있는 것처럼 보여준다"는
//  같은 결함 계열이고, 각 항목은 결함을 되돌려 넣으면 실패하도록 작성했다.
//
//  R1  리포트 **목록 카드**만 DiveReportPolicy를 참조하지 않아, 실측 프로파일이 없는 합성
//      리포트의 점수·심박·위험도·스트레스 구간을 실측처럼 그렸다. 그 값의 출처는
//      synthesizeSamples()의 sin() 곡선과 Int.random이다. 상세·홈 히어로·목록 점수는 이미 지켰다.
//  R2  수심 프로파일 차트의 곡선만 0.9배로 그려, 최대수심 점이 '90% 눈금'에 닿았다 —
//      차트에서 값을 읽으면 실제보다 10% 얕다. 눈금과 곡선이 같은 축을 써야 한다.
//  R3  점수 방법론 시트에 감압 의무 감점(1분당 -5점, DiveAnalytics의 breakdown.deco_obligation)이
//      빠져 있었다. 가장 무거운 감점인데 "이 점수는 어떻게 나왔나"를 설명하는 화면이 그것을 뺐다.
//  R4  사진에 구워지는 워터마크 카드가 ShareCardOptions.default(미터/섭씨)로 렌더돼,
//      피트·화씨 사용자의 공유물에만 앱의 나머지와 다른 단위가 새겨졌다. 합성 후에는 되돌릴 수 없다.
//  P1  RDP: 종료 그룹이 없으면(= NDL 초과 = 비상 감압 대상) safetyStopRequired가 false로 떨어져,
//      "NDL 초과 — 비상 감압" 오류 행 밑에 "안전 정지 권장"이라는 정보 톤 행이 함께 떴다.
//  P2  플래너의 '평균 수심'이 plannedDepth × 0.75라는 근거 없는 계수였다. 같은 화면이 사각
//      프로파일을 그리고 필요 공기도 계획 수심 기준으로 계산하므로 두 값이 서로를 부정했다.
//  L1  로그 편집 시트가 잘못된 압력 입력을 조용히 버리고 '저장'으로 닫혔다 — 실패를 성공처럼 보여줬다.
//

import XCTest
@testable import DiveComputer

final class ReportAndPlannerHonestyTests: XCTestCase {

    private func source(_ relativePath: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 파일에서 `struct <name>: View {` 부터 파일 끝까지가 아니라, 다음 `\n// MARK: -` 또는
    /// 다음 최상위 `struct`/`extension` 선언 직전까지를 그 타입의 소스로 잘라낸다.
    private func typeBody(_ src: String, _ declaration: String) throws -> String {
        guard let start = src.range(of: declaration) else {
            throw XCTSkip("선언을 찾지 못했다: \(declaration)")
        }
        let rest = src[start.lowerBound...]
        // 다음 최상위 선언 시작(줄 첫 칸의 struct/extension/final class)에서 자른다.
        let lines = rest.split(separator: "\n", omittingEmptySubsequences: false)
        var out: [Substring] = []
        for (i, line) in lines.enumerated() {
            if i > 0, line.hasPrefix("struct ") || line.hasPrefix("extension ")
                || line.hasPrefix("final class ") || line.hasPrefix("enum ") {
                break
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    // MARK: - R1. 목록 카드의 합성 리포트 정책

    func testR1_reportCardGatesSyntheticValues() throws {
        let src = try source("DiveComputer/DiveReportView.swift")
        let card = try typeBody(src, "struct DiveReportCardView: View {")

        XCTAssertTrue(card.contains("DiveReportPolicy.isSynthetic(report)"),
                      "목록 카드가 DiveReportPolicy를 참조하지 않는다 — 합성 리포트의 값을 실측처럼 그린다")

        // 점수 게이지 / 심박 / RISK / 스트레스 구간은 전부 isSynthetic 가드 뒤에 있어야 한다.
        XCTAssertTrue(card.contains("if isSynthetic {"),
                      "점수 게이지가 합성 분기 없이 그려진다")
        XCTAssertTrue(card.contains("if !isSynthetic {"),
                      "심박·RISK 지표가 합성 분기 없이 그려진다")
        XCTAssertTrue(card.contains("!report.stressZones.isEmpty && !isSynthetic"),
                      "스트레스 구간이 합성 리포트에서도 그려진다")

        // 회귀 방지: 무가드 점수 원호가 남아 있으면 안 된다.
        let scoreTrims = card.components(separatedBy: ".trim(from: 0, to: CGFloat(report.diveScore) / 100)").count - 1
        XCTAssertEqual(scoreTrims, 1, "점수 원호가 예상과 다른 개수다 — 가드 구조를 재검토할 것")
    }

    /// R1의 근거: 정책 자체가 '합성 = 실측 프로파일 없음'이고 점수를 숨긴다.
    func testR1_policyHidesScoreForSyntheticReport() {
        let synthetic = DiveReport(
            diveDate: Date(timeIntervalSince1970: 1_780_000_000),
            diveScore: 92, summary: "s",
            stressZones: [], sacProfiles: [], riskTimeline: [], recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 20, duration: 1800, avgHR: 0, maxHR: 0,
            depthProfile: nil)
        XCTAssertTrue(DiveReportPolicy.isSynthetic(synthetic))
        XCTAssertNil(DiveReportPolicy.displayableScore(synthetic))
    }

    // MARK: - R2. 차트 축

    func testR2_depthCurveSharesGridAxis() throws {
        let src = try source("DiveComputer/DiveReportView.swift")
        XCTAssertFalse(src.contains("CGFloat(pt.depth / maxD) * 0.9"),
                       "수심 곡선이 여전히 0.9배로 그려진다 — 눈금에서 읽은 수심이 10% 얕게 나온다")
        XCTAssertFalse(src.contains("CGFloat(depth / maxD) * 0.9"),
                       "합성 폴백 곡선이 여전히 0.9배로 그려진다")
        XCTAssertTrue(src.contains("let plotH = max(h - barHeight, 1)"),
                      "곡선과 눈금이 공유할 plot 높이 정의가 사라졌다")
        XCTAssertTrue(src.contains("let y = plotH * CGFloat(i) / CGFloat(gridLines)"),
                      "눈금이 plotH를 쓰지 않는다 — 곡선과 다른 축이 된다")
        XCTAssertTrue(src.contains("let y = plotH * CGFloat(pt.depth / maxD)"),
                      "실측 곡선이 plotH를 쓰지 않는다")
    }

    // MARK: - R3. 방법론 시트의 감압 감점

    func testR3_methodologyListsDecoPenalty() throws {
        let view = try source("DiveComputer/DiveReportView.swift")
        XCTAssertTrue(view.contains("\"methodology.penalty.deco\""),
                      "방법론 시트에 감압 의무 감점 항목이 없다")

        let analytics = try source("DiveComputer/DiveAnalytics.swift")
        XCTAssertTrue(analytics.contains("labelKey: \"breakdown.deco_obligation\""),
                      "감압 감점 계산이 사라졌다면 시트 항목의 전제가 무너진다 — 함께 재검토할 것")

        // 14개 로케일 전부에 문구가 있어야 한다(키만 추가하고 번역을 빠뜨리는 결함 계열).
        for locale in Self.locales {
            let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("\"methodology.penalty.deco\""),
                          "\(locale): methodology.penalty.deco 누락")
        }
    }

    // MARK: - R4. 워터마크 단위

    func testR4_watermarkCardUsesPersistedUnits() throws {
        let src = try source("DiveComputer/DiveLogShareCard.swift")
        XCTAssertTrue(src.contains("options: ShareCardOptions = .persistedUnits"),
                      "워터마크 오버레이가 여전히 .default(미터/섭씨)로 렌더된다")
        XCTAssertTrue(src.contains("hasBackgroundImage: true, options: options"),
                      "renderOverlay가 options를 카드에 전달하지 않는다 — 인자만 받고 버린다")
    }

    /// persistedUnits는 저장된 설정을 실제로 읽어야 한다(선언만 있고 값이 기본이면 결함 그대로).
    func testR4_persistedUnitsReadsSavedSettings() throws {
        let key = "appSettings"
        let defaults = UserDefaults.standard
        let backup = defaults.data(forKey: key)
        defer {
            if let backup { defaults.set(backup, forKey: key) } else { defaults.removeObject(forKey: key) }
        }

        var settings = AppSettings()
        settings.depthUnit = .feet
        settings.temperatureUnit = .fahrenheit
        defaults.set(try JSONEncoder().encode(settings), forKey: key)

        let options = ShareCardOptions.persistedUnits
        XCTAssertEqual(options.depthUnit, .feet, "저장된 피트 설정이 워터마크에 반영되지 않는다")
        XCTAssertEqual(options.temperatureUnit, .fahrenheit, "저장된 화씨 설정이 워터마크에 반영되지 않는다")

        // 설정이 없으면 기존 동작(미터/섭씨)으로 남아야 한다.
        defaults.removeObject(forKey: key)
        XCTAssertEqual(ShareCardOptions.persistedUnits.depthUnit, .meters)
        XCTAssertEqual(ShareCardOptions.persistedUnits.temperatureUnit, .celsius)
    }

    // MARK: - P1. NDL 초과 시 안전 정지

    func testP1_ndlExceededRequiresStop() {
        // 25 m는 안전 정지 '수심' 기준(30 m) 아래라, 종료 그룹 부재만으로 판정해야 한다.
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 25, endGroup: nil),
                      "NDL 초과(그룹 없음)인데 안전 정지가 '권장'으로 떨어진다 — 비상 감압 오류 행과 모순")
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: nil))

        // 기존 규칙은 그대로여야 한다.
        XCTAssertFalse(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "A"))
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "W"))
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 30, endGroup: "A"))
    }

    /// 평가 경로 전체에서도 성립해야 한다 — 25 m에서 NDL을 넘긴 계획.
    func testP1_evaluateMarksStopWhenPlanExceedsNDL() {
        let ndl = RDPTable.ndl(tableDepth: 25) ?? 0
        XCTAssertGreaterThan(ndl, 0)
        let plan = RDPTable.evaluate(depthMeters: 25, bottomTimeMinutes: ndl + 15, previous: nil)
        XCTAssertTrue(plan.exceedsNDL, "전제 확인: 이 계획은 NDL 초과여야 한다")
        XCTAssertNil(plan.endGroup)
        XCTAssertTrue(plan.safetyStopRequired,
                      "비상 감압 대상 계획인데 안전 정지가 '권장' 정보 톤으로 표시된다")
    }

    // MARK: - P2. 플래너 평균 수심

    func testP2_averageDepthDerivedFromProfile() throws {
        let src = try source("DiveComputer/DivePlannerView.swift")
        // 결함 본문만 본다 — 결함을 설명하는 주석에도 같은 식이 들어 있다.
        XCTAssertFalse(src.contains("UnitConversion.formatDepth(plannedDepth * 0.75"),
                       "평균 수심이 여전히 근거 없는 0.75 계수다")
        XCTAssertTrue(src.contains("private var averageDepth: Double"),
                      "프로파일 적분 기반 평균 수심이 없다")
        XCTAssertTrue(src.contains("let points = descentProfile + bottomProfile + ascentProfile"),
                      "평균 수심이 화면에 그려지는 프로파일에서 나오지 않는다")
        XCTAssertTrue(src.contains("UnitConversion.formatDepth(averageDepth,"),
                      "평균 수심 행이 새 계산을 쓰지 않는다")
    }

    /// 같은 사다리꼴 적분을 테스트에서 독립 구현해 0.75 계수와 명확히 다름을 확인한다.
    /// (뷰의 private 프로퍼티는 직접 호출할 수 없으므로 모델만 재현한다.)
    func testP2_squareProfileAverageIsNotThreeQuarters() {
        let depth = 30.0, bottom = 40.0
        let descentTime = depth / 18.0
        let stopDepth = 5.0, stopTime = 3.0
        let ascentTime = depth / 9.0 + stopTime

        var area = 0.0
        area += (0 + depth) / 2 * descentTime                                    // 하강
        area += depth * bottom                                                    // 바텀
        area += (depth + stopDepth) / 2 * ((depth - stopDepth) / 9.0)             // 상승 → 정지 수심
        area += stopDepth * stopTime                                              // 안전 정지
        area += stopDepth / 2 * (ascentTime - (depth - stopDepth) / 9.0 - stopTime)  // 정지 → 수면
        let total = descentTime + bottom + ascentTime
        let average = area / total

        XCTAssertEqual(average, 26.9, accuracy: 0.3)
        XCTAssertGreaterThan(average, depth * 0.75 + 3.0,
                             "0.75 계수와 실제 프로파일 평균의 차이가 사라졌다면 전제를 재검토할 것")
    }

    // MARK: - L1. 편집 시트의 압력 저장

    func testL1_editSheetBlocksSaveOnInvalidPressure() throws {
        let src = try source("DiveComputer/DiveLogDetailView.swift")
        XCTAssertTrue(src.contains("private var canSave: Bool"),
                      "저장 가능 판정이 없다 — 잘못된 압력을 조용히 버리고 닫는다")
        XCTAssertTrue(src.contains("!(showsPressureFields && pressureDecision.blocksSave)"),
                      "저장 차단 조건이 압력 판정을 보지 않는다")
        // v2.0.1 (핫픽스): 종전 조건은 `pressureHasInput && !pressureIsValid`였고, 손대지 않은 추정
        //   프리필(종료압 미기록 → 빈칸)까지 막았다. 두 축(저장 차단 / 빨간 안내)의 전체 진리표는
        //   EditLogPressureGateTests가 순수 함수로 고정한다.
        XCTAssertTrue(src.contains(".disabled(!canSave)"),
                      "저장 버튼이 여전히 눌린다 — 실패가 성공처럼 보인다")
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko",
                                  "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
}
