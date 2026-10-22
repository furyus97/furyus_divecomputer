//
//  Audit21G2iosreportTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) — G2 아이폰 AI 리포트 묶음. 각 테스트는 결함을 되돌리면 실패하도록 작성했다.
//
//  #40  심박이 측정되지 않은 다이브에 '평균 대비 HR −100%'가 초록('좋음')으로 찍혔다 — hrVsAvg = (0 − 72) / 72.
//  #43  위험도 범례 네 라벨을 한 줄에 눌러 담아 pl/ru(모든 iPhone)·tr/es/nl/pt-BR(6.1–6.3")·en/de(375pt)에서 끊겼다.
//  #44  목록 카드의 56pt 점수 원 안 'SCORE' 라벨이 es/pt-BR/it에서 원보다 넓었다(한 단어라 줄바꿈 불가).
//  #46  실측 0점 리포트가 표시 대상에서 빠져, 투데이가 그 전 다이브의 좋은 점수를 최신처럼 보여줬다.
//  #47  위험도 타임라인 차트에 VoiceOver 요약이 없어 축 글자만 읽혔다.
//  #48  리포트 목록이 배열(삽입) 순서를 그대로 그렸다 — 8월 다이브가 9월 다이브 위에 섰다.
//  #49  감압·NDL 접근 '분'이 '12 × 5pts'(ko '12회 × 5점')로 찍혔다 — 분인데 횟수로 읽힌다.
//  #50  비교 타일이 원시 값으로 색을 정해 '+0min' 초록, '-0ft' 황색이 떴다. 단위도 숫자에 붙어 있었다.
//
//  폭은 iOS 런타임의 UIFont로 잰다 — em 근사 모델을 쓰지 않는다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class Audit21G2iosreportTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - Helpers (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `//` 주석 줄을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") },
                                 "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    /// `start`부터 다음 최상위 선언(줄 첫 칸의 struct/enum/extension)까지.
    private func declarationBody(_ src: String, from start: String) throws -> String {
        let r = try XCTUnwrap(src.range(of: start), "선언을 찾지 못했다: \(start)")
        var out: [Substring] = []
        for (i, line) in src[r.lowerBound...].split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i > 0, line.hasPrefix("struct ") || line.hasPrefix("enum ") || line.hasPrefix("extension ") { break }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f]).width
    }

    private func traits(_ c: UIContentSizeCategory) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: c)
    }

    private func pointSize(_ style: UIFont.TextStyle, _ c: UIContentSizeCategory) -> CGFloat {
        UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: traits(c)).pointSize
    }

    /// DiveTypography.Phone.microLabel = .system(.caption, weight: .medium)
    private func microLabelFont(_ c: UIContentSizeCategory) -> UIFont {
        UIFont.systemFont(ofSize: pointSize(.caption1, c), weight: .medium)
    }

    private func samples(seconds: Int, depth: Double = 18, heartRate: Int, ndl: Int = 30) -> [DiveSample] {
        (0..<seconds).map { i in
            DiveSample(timestamp: TimeInterval(i), depth: depth, heartRate: heartRate, temperature: 24,
                       heading: 0, ascentRate: 0, ndl: ndl, ceiling: 0, tissueLoad: 0.3)
        }
    }

    private func report(date: Date, score: Int = 80, measured: Bool = true,
                        maxDepth: Double = 18, duration: TimeInterval = 2400) -> DiveReport {
        DiveReport(diveDate: date, diveScore: score, summary: "s",
                   stressZones: [], sacProfiles: [], riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: maxDepth, duration: duration, avgHR: 0, maxHR: 0,
                   depthProfile: measured ? [DepthProfilePoint(t: 0, depth: maxDepth, temp: nil, hr: nil)] : nil)
    }

    private typealias Tile = ReportComparisonDisplay.Tile

    // MARK: - #40 심박 미측정 다이브의 '평균 대비 HR'

    /// 엔진: 모든 샘플의 심박이 0이면 비교를 만들지 않는다(−1.0이 아니라 0).
    func testEngineDoesNotCompareHeartRateWhenNoneWasMeasured() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())   // restingHR 기본 72
        let r = engine.analyze(samples: samples(seconds: 600, heartRate: 0), diveDate: Date(timeIntervalSince1970: 1_780_000_000))
        XCTAssertEqual(r.avgHR, 0)
        XCTAssertEqual(r.comparison.hrVsAvg, 0, accuracy: 1e-9, "심박 미측정 다이브가 평균 대비 −100%로 저장된다")
    }

    /// 측정된 심박은 그대로 비교한다(과잉 수정 방지).
    func testEngineStillComparesMeasuredHeartRate() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())
        let r = engine.analyze(samples: samples(seconds: 600, heartRate: 80), diveDate: Date(timeIntervalSince1970: 1_780_000_000))
        XCTAssertEqual(r.comparison.hrVsAvg, (80.0 - 72.0) / 72.0, accuracy: 1e-9)
    }

    /// 표시: avgHR ≤ 0이면 저장값과 무관하게 '--'·중립 — 2.1 이전에 −1.0으로 저장된 리포트도 막는다.
    func testHeartRateTileShowsDashesWhenHeartRateWasNotMeasured() {
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: -1.0, avgHR: 0), Tile(text: "--", tone: .neutral))
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: 0, avgHR: 0), Tile(text: "--", tone: .neutral),
                       "CloudKit에서 복원한 리포트(avgHR 스크럽)도 '0%'가 아니라 '--'")
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: -0.3, avgHR: -1), Tile(text: "--", tone: .neutral))
    }

    /// 심박 %: 화면 정수로 반올림한 값에 ±5 % 중립 구간을 적용한다. 낮은 심박이 '좋음'.
    func testHeartRateTileRoundsBeforeColouring() {
        func pct(_ n: Double) -> String { UnitConversion.decimal(n, fractionDigits: 0) }
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: 0.11, avgHR: 80), Tile(text: "+" + pct(11) + "%", tone: .bad))
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: -0.2, avgHR: 80), Tile(text: "-" + pct(20) + "%", tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: -0.054, avgHR: 80), Tile(text: "-" + pct(5) + "%", tone: .neutral),
                       "'−5%'로 찍히는 값이 중립 구간(±5)을 넘은 것처럼 칠해진다")
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: -0.056, avgHR: 80), Tile(text: "-" + pct(6) + "%", tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.heartRate(hrVsAvg: 0.004, avgHR: 80), Tile(text: pct(0) + "%", tone: .neutral),
                       "반올림해 0이면 부호 없이 중립")
    }

    // MARK: - #50 비교 타일: 반올림 값으로 색 · 단위 앞 공백

    func testDurationTileColoursTheRoundedMinute() {
        let unit = " " + "unit.min".localized
        func n(_ v: Double) -> String { UnitConversion.decimal(v, fractionDigits: 0) }
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: 20), Tile(text: n(0) + unit, tone: .neutral),
                       "+20초가 '+0 min' 초록으로 찍힌다")
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: -20), Tile(text: n(0) + unit, tone: .neutral),
                       "−20초가 '−0 min' 황색으로 찍힌다")
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: 29), Tile(text: n(0) + unit, tone: .neutral))
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: 31), Tile(text: "+" + n(1) + unit, tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: 480), Tile(text: "+" + n(8) + unit, tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.duration(deltaSeconds: -480), Tile(text: "-" + n(8) + unit, tone: .bad))
    }

    func testDepthTileColoursTheRoundedValueInTheUsersUnit() {
        let ft = " " + DepthUnit.feet.symbol
        let m = " " + DepthUnit.meters.symbol
        // 피트: 정수 — 0.1 m = 0.33 ft는 '0 ft'이고 중립이어야 한다.
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: 0.1, unit: .feet),
                       Tile(text: UnitConversion.decimal(0, fractionDigits: 0) + ft, tone: .neutral), "+0.1 m가 '+0 ft' 초록으로 찍힌다")
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: -0.1, unit: .feet),
                       Tile(text: UnitConversion.decimal(0, fractionDigits: 0) + ft, tone: .neutral), "−0.1 m가 '-0 ft' 황색으로 찍힌다")
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: 0.2, unit: .feet),
                       Tile(text: "+" + UnitConversion.decimal(1, fractionDigits: 0) + ft, tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: 3.0, unit: .feet),
                       Tile(text: "+" + UnitConversion.decimal(10, fractionDigits: 0) + ft, tone: .good), "3 m = 9.84 ft → 10 ft")
        // 미터: 소수 1자리.
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: 0.04, unit: .meters),
                       Tile(text: UnitConversion.decimal(0, fractionDigits: 1) + m, tone: .neutral))
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: 0.06, unit: .meters),
                       Tile(text: "+" + UnitConversion.decimal(0.1, fractionDigits: 1) + m, tone: .good))
        XCTAssertEqual(ReportComparisonDisplay.depth(deltaMeters: -2.34, unit: .meters),
                       Tile(text: "-" + UnitConversion.decimal(2.3, fractionDigits: 1) + m, tone: .bad))
    }

    /// 뷰는 타일 규칙만 그린다 — 원시 값 임계(±0.05)로 색을 정하던 경로와 숫자에 붙은 단위가 남아 있으면 안 된다.
    func testComparisonCardUsesTheDisplayRules() throws {
        let s = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(s.contains("tile: ReportComparisonDisplay.heartRate(hrVsAvg: report.comparison.hrVsAvg, avgHR: report.avgHR)"))
        XCTAssertTrue(s.contains("tile: ReportComparisonDisplay.depth(deltaMeters: report.comparison.maxDepthVsAvg, unit: depthUnit)"))
        XCTAssertTrue(s.contains("tile: ReportComparisonDisplay.duration(deltaSeconds: report.comparison.durationVsAvg)"))
        XCTAssertFalse(s.contains("value < -0.05"), "비교 타일이 여전히 원시 값으로 색을 정한다")
        XCTAssertFalse(s.contains("+ \"unit.min\".localized, goodIsNegative"), "시간 단위가 숫자에 붙어 있다")
    }

    // MARK: - #49 분 단위 감점의 문구

    func testPerMinutePenaltiesReadAsMinutes() {
        for key in ["breakdown.deco_obligation", "breakdown.ndl_approach"] {
            let item = ScoreBreakdownItem(labelKey: key, count: 12, pointsPer: -5, totalPoints: -60, type: .penalty)
            XCTAssertEqual(ScoreBreakdownText.description(for: item),
                           String(format: "breakdown.minutes_format".localized, 12, 5) + " " + NSLocalizedString(key, comment: ""),
                           "\(key): 분 수가 횟수 형식으로 찍힌다")
        }
        let ascent = ScoreBreakdownItem(labelKey: "breakdown.rapid_ascent", count: 3, pointsPer: -5, totalPoints: -15, type: .penalty)
        XCTAssertEqual(ScoreBreakdownText.description(for: ascent),
                       String(format: "breakdown.count_format".localized, 3, 5) + " " + NSLocalizedString("breakdown.rapid_ascent", comment: ""),
                       "횟수 항목은 그대로 횟수 형식")
        let risk = ScoreBreakdownItem(labelKey: "breakdown.high_avg_risk", count: 62, pointsPer: 0, totalPoints: -6, type: .penalty)
        XCTAssertEqual(ScoreBreakdownText.description(for: risk), String(format: "breakdown.avg_risk_format".localized, 62))
    }

    /// 분 형식을 쓰는 키 집합 = 엔진이 count에 '분 수'를 넣는 항목. 엔진에 분 항목이 늘면 이 테스트가 먼저 알린다.
    func testPerMinuteKeysMatchTheEngine() throws {
        let s = compact(try source("DiveComputer/DiveAnalytics.swift"))
        XCTAssertTrue(s.contains("labelKey: \"breakdown.ndl_approach\", count: ndlMinutes,"))
        XCTAssertTrue(s.contains("labelKey: \"breakdown.deco_obligation\", count: decoMinutes,"))
        XCTAssertEqual(ScoreBreakdownText.perMinuteKeys, ["breakdown.ndl_approach", "breakdown.deco_obligation"])
        let view = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(view.contains("ScoreBreakdownText.description(for: item)"), "분해 카드가 규칙을 거치지 않는다")
    }

    /// 14개 언어: %d 두 개, 라틴 문자 언어는 숫자와 분 단위 사이가 띄어져 있다('12min' 금지 — 같은 화면의 다른 시간 표기와 같게).
    func testMinutesFormatExistsInEveryLocale() throws {
        let unspaced: Set<String> = ["ja", "ko", "zh-Hans", "zh-Hant"]   // 숫자에 단위를 붙여 쓰는 표기
        for loc in Self.locales {
            let v = try value("breakdown.minutes_format", loc)
            XCTAssertEqual(v.components(separatedBy: "%d").count - 1, 2, "\(loc) '\(v)': %d가 두 개가 아니다")
            XCTAssertFalse(v.contains("%@"), "\(loc): 정수 인자에 %@")
            if !unspaced.contains(loc) {
                XCTAssertTrue(v.hasPrefix("%d "), "\(loc) '\(v)': 분 수가 단위에 붙어 있다")
            }
        }
    }

    // MARK: - #46 실측 0점

    func testMeasuredZeroScoreIsDisplayable() {
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        XCTAssertEqual(DiveReportPolicy.displayableScore(report(date: t, score: 0)), 0, "실측 0점이 숨겨진다")
        XCTAssertNil(DiveReportPolicy.displayableScore(report(date: t, score: 0, measured: false)), "합성은 여전히 숨긴다")
        XCTAssertNil(DiveReportPolicy.displayableScore(report(date: t, score: 0, maxDepth: 0, duration: 0)),
                     "빈 리포트 표식(0점·수심 0·시간 0)은 프로파일이 붙어 있어도 숨긴다")
        XCTAssertEqual(DiveReportPolicy.displayableScore(report(date: t, score: 92)), 92)
    }

    /// 실제 엔진이 0점을 내는 다이브(감압 30분 = −150점)가 표시된다. 샘플이 없는 빈 리포트는 표시되지 않는다.
    func testEngineZeroScoreDiveReachesTheScreen() {
        let engine = DiveAnalysisEngine(baseline: PersonalBaseline())
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        let deco = engine.analyze(samples: samples(seconds: 1800, depth: 30, heartRate: 80, ndl: 0), diveDate: t)
        XCTAssertEqual(deco.diveScore, 0, "전제: 감압 30분이면 점수는 0으로 클램프된다")
        XCTAssertFalse(DiveReportPolicy.isSynthetic(deco))
        XCTAssertEqual(DiveReportPolicy.displayableScore(deco), 0)
        XCTAssertNil(DiveReportPolicy.displayableScore(engine.analyze(samples: [], diveDate: t)))
    }

    // MARK: - #48 목록은 다이브 날짜 순

    func testReportsAreOrderedByDiveDateWithStableTies() {
        let aug = Date(timeIntervalSince1970: 1_786_000_000)
        let sep1 = aug.addingTimeInterval(20 * 86_400)
        let sep2 = aug.addingTimeInterval(30 * 86_400)
        let a = report(date: aug), b = report(date: sep1), c = report(date: sep2)
        let tieFirst = report(date: sep1, score: 70), tieSecond = report(date: sep1, score: 60)
        XCTAssertEqual(DiveReportPolicy.byDiveDateDescending([a, c, b]).map(\.id), [c.id, b.id, a.id],
                       "8월 다이브가 9월 다이브 위에 선다")
        XCTAssertEqual(DiveReportPolicy.byDiveDateDescending([tieFirst, a, tieSecond]).map(\.id),
                       [tieFirst.id, tieSecond.id, a.id], "같은 날짜의 순서가 흔들린다")
        XCTAssertTrue(DiveReportPolicy.byDiveDateDescending([]).isEmpty)
    }

    func testReportListDrawsInDiveDateOrder() throws {
        let s = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(s.contains("ForEach(DiveReportPolicy.byDiveDateDescending(viewModel.diveReports)) { report in"))
        XCTAssertFalse(s.contains("ForEach(viewModel.diveReports) { report in"), "목록이 배열 순서를 그대로 그린다")
    }

    // MARK: - #47 위험도 타임라인 VoiceOver 요약

    func testRiskTimelineSummary() {
        XCTAssertNil(RiskTimelineSummary.make(timeline: [], duration: 600))
        XCTAssertEqual(RiskTimelineSummary.make(timeline: [10, 20, 80, 30, 80], duration: 400),
                       RiskTimelineSummary.Summary(average: 44, peak: 80, peakSeconds: 200),
                       "평균은 정수 나눗셈, 최고치는 처음 닿은 시점(인덱스 2 → 2/4 × 400 s)")
        XCTAssertEqual(RiskTimelineSummary.make(timeline: [55], duration: 900),
                       RiskTimelineSummary.Summary(average: 55, peak: 55, peakSeconds: 0))
        XCTAssertEqual(RiskTimelineSummary.make(timeline: [5, 9], duration: 0)?.peakSeconds, 0, "시간 0이면 시점 0")
        let text = RiskTimelineSummary.Summary(average: 44, peak: 80, peakSeconds: 200).spokenText
        XCTAssertTrue(text.contains("44") && text.contains("80"), "요약에 평균·최고 위험도가 없다: \(text)")
        XCTAssertFalse(text.contains("%"), "형식 지정자가 채워지지 않았다: \(text)")
    }

    func testRiskTimelineIsOneAccessibilityElement() throws {
        let src = try source("DiveComputer/DiveReportView.swift")
        let view = compact(try declarationBody(src, from: "struct RiskTimelineView: View {"))
        XCTAssertTrue(view.contains(".accessibilityElement(children: .ignore) .accessibilityLabel(Text(\"a11y.risk_timeline_chart\".localized)) .accessibilityValue(Text(RiskTimelineSummary.make(timeline: timeline, duration: duration)?.spokenText ?? \"\"))"),
                      "위험도 차트에 VoiceOver 요약이 없다 — 축 글자만 읽힌다")
        for loc in Self.locales {
            let label = try value("a11y.risk_timeline_chart", loc)
            XCTAssertFalse(label.isEmpty, loc)
            let v = try value("a11y.risk_timeline_value", loc)
            for spec in ["%1$d", "%2$d", "%3$@"] {
                XCTAssertEqual(v.components(separatedBy: spec).count - 1, 1, "\(loc) '\(v)': \(spec)")
            }
        }
    }

    // MARK: - #43 위험도 범례

    /// 기본 글자 크기: 14개 언어 모두 375pt 화면에서 적어도 2×2로는 들어간다(라벨을 줄이지 않고).
    /// 한 줄은 pl/ru에서 어느 iPhone에도 들어가지 않는다 — 한 줄 고정이던 것이 결함이었다.
    func testRiskLegendFitsWithoutShrinkingAtTheDefaultSize() throws {
        let available = 375 - RiskLegendLayout.horizontalInsets
        let f = microLabelFont(.large)
        for loc in Self.locales {
            let widths = try RiskLegendLayout.entries.map { width(try value($0.key, loc), f) }
            XCTAssertLessThanOrEqual(RiskLegendLayout.gridWidth(labels: widths), available,
                                     "\(loc): 2×2 범례가 375pt 카드에 안 들어간다 — \(widths)")
        }
        let pl = try RiskLegendLayout.entries.map { width(try value($0.key, "pl"), f) }
        XCTAssertGreaterThan(RiskLegendLayout.rowWidth(labels: pl), 440 - RiskLegendLayout.horizontalInsets,
                             "전제: pl 한 줄 범례는 가장 넓은 iPhone에도 안 들어간다")
    }

    /// 큰 글자: XXXL까지는 마지막 후보(세로 열)가 줄이지 않고 들어가고, 접근성 최대 크기에서도 축소 하한 안이다(잘리지 않는다).
    func testRiskLegendColumnHoldsEveryLocaleAtLargeSizes() throws {
        let available = 375 - RiskLegendLayout.horizontalInsets
        for loc in Self.locales {
            let xxxl = try RiskLegendLayout.entries.map { width(try value($0.key, loc), microLabelFont(.extraExtraExtraLarge)) }
            XCTAssertLessThanOrEqual(RiskLegendLayout.columnWidth(labels: xxxl), available, "\(loc): XXXL 세로 열이 넘친다")
            let ax5 = try RiskLegendLayout.entries.map { width(try value($0.key, loc), microLabelFont(.accessibilityExtraExtraExtraLarge)) }
            let widest = try XCTUnwrap(ax5.max())
            let room = available - RiskLegendLayout.itemWidth(label: 0)
            XCTAssertGreaterThanOrEqual(min(1, room / widest), RiskLegendLayout.columnMinimumScale,
                                        "\(loc): 접근성 최대 크기에서 축소 하한으로도 안 들어간다 — 잘린다")
        }
    }

    func testRiskLegendPicksTheFirstLayoutThatFits() throws {
        let src = try source("DiveComputer/DiveReportView.swift")
        let view = compact(try declarationBody(src, from: "struct RiskTimelineView: View {"))
        XCTAssertTrue(view.contains("ViewThatFits(in: .horizontal) { HStack(spacing: RiskLegendLayout.itemSpacing)"))
        XCTAssertTrue(view.contains("Grid(alignment: .leading, horizontalSpacing: RiskLegendLayout.itemSpacing, verticalSpacing: RiskLegendLayout.rowSpacing)"))
        XCTAssertTrue(view.contains("VStack(alignment: .leading, spacing: RiskLegendLayout.rowSpacing)"))
        // 한 줄·2×2 후보는 라벨을 제 폭으로 잰다 — 줄이거나 자르면 ViewThatFits가 '들어간다'고 오판한다.
        XCTAssertTrue(view.contains("if fitted { Text(label) .font(DiveTypography.Phone.microLabel) .foregroundColor(DiveColors.iphoneLabelSecondary) .lineLimit(1) .fixedSize() }"))
        XCTAssertFalse(view.contains("legendItem(color: DiveColors.ndlDanger, label: \"report.risk.high\".localized) Spacer() }"),
                       "네 라벨을 한 줄에 눌러 담던 범례가 남아 있다")
    }

    // MARK: - #44 목록 카드 점수 원

    /// DiveTypography.Phone.statValue = .title3 semibold + monospacedDigit
    private func scoreNumberFont(_ c: UIContentSizeCategory) -> UIFont {
        UIFont.monospacedDigitSystemFont(ofSize: pointSize(.title3, c), weight: .semibold)
    }

    func testCardRingGeometry() {
        XCTAssertEqual(ReportCardScoreRing.diameter(scaled: 56), 56)
        XCTAssertEqual(ReportCardScoreRing.diameter(scaled: 40), 56, "작은 글자에서도 원안보다 작아지지 않는다")
        XCTAssertEqual(ReportCardScoreRing.diameter(scaled: 300), ReportCardScoreRing.maxDiameter)
        // 숫자 폭은 원 안쪽 지름보다 좁다.
        XCTAssertLessThan(ReportCardScoreRing.numberMaxWidth(diameter: 56), 56 - 2 * ReportCardScoreRing.stroke)
    }

    /// '100'이 기본 크기에서는 줄지 않고, 접근성 최대 크기에서도 축소 하한 안에서 원 안에 머문다(잘리지도, 테두리를 넘지도 않는다).
    func testThreeDigitScoreStaysInsideTheCardRing() {
        let sizes: [UIContentSizeCategory] = [.large, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge,
                                              .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
        for c in sizes {
            let scaled = UIFontMetrics(forTextStyle: .title3).scaledValue(for: ReportCardScoreRing.baseDiameter, compatibleWith: traits(c))
            let ring = ReportCardScoreRing.diameter(scaled: scaled)
            let room = ReportCardScoreRing.numberMaxWidth(diameter: ring)
            let number = width("100", scoreNumberFont(c))
            if c == .large {
                XCTAssertLessThanOrEqual(number, room, "기본 크기에서 '100'이 원 안에서 줄어든다 (\(number) > \(room))")
            }
            XCTAssertLessThanOrEqual(number * ReportCardScoreRing.numberMinimumScale, room,
                                     "\(c.rawValue): '100'이 축소 하한으로도 원 안에 안 들어간다 — 잘린다")
        }
    }

    /// 'SCORE' 라벨은 원 밖(아래)에 있고 잘리지 않는다. 원 안에는 숫자만 있다.
    func testScoreLabelSitsBelowTheCardRing() throws {
        let src = try source("DiveComputer/DiveReportView.swift")
        let card = compact(try declarationBody(src, from: "struct DiveReportCardView: View {"))
        let label = "Text(\"report.score\".localized) .font(DiveTypography.Phone.unitText) .foregroundColor(DiveColors.iphoneLabelSecondary) .lineLimit(1) .minimumScaleFactor(0.6) .frame(maxWidth: ring * 1.7)"   // 리뷰 반영: 큰 글자에서 헤더를 밀지 않게
        XCTAssertTrue(card.contains(".frame(maxWidth: ReportCardScoreRing.numberMaxWidth(diameter: ring)) } .frame(width: ring, height: ring) " + label),
                      "'SCORE' 라벨이 원 안에 있거나, 원 아래에서 잘릴 수 있다")
        XCTAssertFalse(card.contains(".frame(width: 56, height: 56)"), "목록 카드 원이 다시 56pt 고정이다")
        XCTAssertTrue(card.contains("@ScaledMetric(relativeTo: .title3) private var ringBase: CGFloat = ReportCardScoreRing.baseDiameter"))

        // 원 밖의 라벨도 카드 헤더를 과하게 차지하지 않는다(기본 크기, 375pt 카드 안 폭 303pt 중 96pt 이하).
        let mono = UIFont.monospacedSystemFont(ofSize: pointSize(.caption2, .large), weight: .medium)
        for loc in Self.locales {
            let w = width(try value("report.score", loc), mono)
            XCTAssertLessThanOrEqual(w, 96, "\(loc): 'SCORE' 라벨 \(w)pt")
        }
    }
}
