//
//  Audit21G3biostodayTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) G3b — iPhone Today 탭 · 공용 홈 섹션 · 탭 바.
//
//  고친 결함과 이 파일의 고정:
//   · #3   STA/DYN 세션이 최근 다이빙 히어로에 '0.0 m', 프리다이빙만 있는 사용자의 '스쿠버 최대 수심 0.0 m'
//   · #5   AI 카드 점수 링(56pt 고정) 안의 '100'이 큰 글자에서 잘림
//   · #6   큰 글자에서 히어로 값 줄이 카드 밖으로 넘치고(심박 끝자리 잘림) 통계 라벨이 잘림
//   · #7/#105 지도 수온 칩 — 주의색(statAmber) 고정 라벨 + 다크 모드 흰 글자 대비 ≈1.8:1
//   · #8   당겨서 새로고침이 30초 스로틀에 막히고(force 없음) 백업 OFF면 7초 스피너
//   · #11  지도가 새 다이빙 사이트로 다시 맞춰지지 않음(Map(initialPosition:)은 한 번만 읽힘)
//   · #12  다이빙 1개일 때 빈 '최근 다이빙' 제목
//   · #13  탭 바 재탭이 버려지고, 키보드 위에 올라탐
//   · #51  프리다이빙만 있는 사용자에게 오지 않을 '자동 분석' 약속 + 막다른 링크
//
//  폭은 iOS 런타임 UIFont로 잰다(em 근사 금지). 소스 고정은 주석 줄을 지운 뒤 비교한다.
//

import XCTest
import SwiftUI
import UIKit
import CoreLocation
@testable import DiveComputer

final class Audit21G3biostodayTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    /// 가장 좁은 지원 iPhone(SE 2/3세대 · 12/13 mini)의 화면 폭.
    private let narrowestPhoneWidth: CGFloat = 375

    // MARK: - 도우미 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다 — 주석 속 문장이 단언을 통과시키지 못하게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") }, "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    private func log(_ mode: DiveMode? = .scuba, depth: Double, tag: String? = nil, minutesAgo: Double = 0,
                     entry: DiveCoordinate? = nil) -> DiveLog {
        var l = DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000 - minutesAgo * 60), maxDepth: depth, avgDepth: depth / 2,
                        duration: 2_400, avgSAC: 15, startBar: 200, endBar: 70, tankConfig: TankConfig(),
                        entryPoint: entry, diveMode: mode)
        l.freediveDiscipline = tag
        return l
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f]).width
    }

    /// 탐욕 줄바꿈 줄 수(ScoreRingLayoutTests와 같은 방식). 한 단어가 폭보다 넓으면 nil.
    private func lines(_ text: String, _ f: UIFont, _ limit: CGFloat, _ locale: String) -> Int? {
        let tokens: [String] = cjk.contains(locale) ? text.map(String.init) : text.split(separator: " ").map(String.init)
        let joiner = cjk.contains(locale) ? "" : " "
        var n = 1, current = ""
        for t in tokens {
            if width(t, f) > limit { return nil }
            let c = current.isEmpty ? t : current + joiner + t
            if width(c, f) <= limit { current = c } else { n += 1; current = t }
        }
        return n
    }

    private func traits(_ size: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    }

    private let allCategories: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ]

    // MARK: - #3 수심을 쓰지 않는 세션의 '0.0 m'

    /// 히어로의 수심 판정 — 워치 DiveLogRecord.freediveUsesDepth와 같은 규칙 + 로그북·상세의 0.05 m 경계.
    func testHeroShowsDepthOnlyWhenADepthWasMeasured() {
        let table: [(String, DiveLog, Bool)] = [
            ("스쿠버 18.5 m", log(.scuba, depth: 18.5), true),
            ("모드 없는 옛 스쿠버 로그", log(nil, depth: 12), true),
            ("스쿠버 수심 0 (기록 없음)", log(.scuba, depth: 0), false),
            ("CWT 32 m", log(.freedive, depth: 32, tag: "CWT"), true),
            ("FIM 20 m", log(.freedive, depth: 20, tag: "FIM"), true),
            ("STA 0 m", log(.freedive, depth: 0, tag: "STA"), false),
            ("DYN 0 m", log(.freedive, depth: 0, tag: "DYN"), false),
            ("DYN인데 풀 수심 2.1 m가 남은 로그", log(.freedive, depth: 2.1, tag: "DYN"), false),
            ("DNF 1.8 m", log(.freedive, depth: 1.8, tag: "DNF"), false),
            ("태그 없는 옛 프리다이빙, 수심 0", log(.freedive, depth: 0), false),
            ("태그 없는 옛 프리다이빙, 수심 15 m", log(.freedive, depth: 15), true),
            ("경계 0.05 m", log(.scuba, depth: 0.05), false),
        ]
        for (name, l, expected) in table {
            XCTAssertEqual(TodayPresentation.heroShowsDepth(l), expected, name)
        }
    }

    /// 프리다이빙 세션은 히어로가 모드와 종목을 말한다 — 스쿠버에는 표시가 없다(종전과 같음).
    func testHeroNamesAFreediveSessionAndItsDiscipline() {
        let mode = DiveMode.freedive.localizedName
        XCTAssertNil(TodayPresentation.heroModeTag(log(.scuba, depth: 18)))
        XCTAssertNil(TodayPresentation.heroModeTag(log(nil, depth: 18)))
        XCTAssertEqual(TodayPresentation.heroModeTag(log(.freedive, depth: 0, tag: "STA")), "\(mode) · STA")
        XCTAssertEqual(TodayPresentation.heroModeTag(log(.freedive, depth: 32, tag: "CWT")), "\(mode) · CWT")
        XCTAssertEqual(TodayPresentation.heroModeTag(log(.freedive, depth: 0, tag: "")), mode, "빈 태그는 모드 이름만")
        XCTAssertEqual(TodayPresentation.heroModeTag(log(.freedive, depth: 0)), mode)
    }

    /// 스쿠버 로그가 없으면 '스쿠버 최대 수심'은 값이 아니라 nil이다.
    func testScubaMaxDepthIsNilWithoutAScubaDive() throws {
        XCTAssertNil(DiveAggregateStats.scubaMaxDepthM([]))
        XCTAssertNil(DiveAggregateStats.scubaMaxDepthM([log(.freedive, depth: 0, tag: "STA"),
                                                        log(.freedive, depth: 32, tag: "CWT")]),
                     "프리다이빙만 있으면 스쿠버 최대 수심은 없다 — 프리다이빙 32 m를 스쿠버로 세지도 않는다")
        XCTAssertNil(DiveAggregateStats.scubaMaxDepthM([log(.scuba, depth: 0)]), "수심 0은 측정값이 아니다")
        let mixed = try XCTUnwrap(DiveAggregateStats.scubaMaxDepthM([log(.scuba, depth: 18.5), log(nil, depth: 24.2),
                                                                     log(.freedive, depth: 40, tag: "CWT")]))
        XCTAssertEqual(mixed, 24.2, accuracy: 1e-9, "스쿠버(모드 없는 옛 로그 포함)만의 최대")
    }

    /// 배선: 히어로 수심은 판정 뒤에서만, 통계 칸은 값이 있을 때만(두 배치 모두), 계산은 한 곳.
    func testTodayWiresTheDepthGates() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let depth = try slice(today, from: "private func latestDiveDepthMetric(_ log: DiveLog) -> some View {",
                              to: "private func latestDiveTimeMetric")
        XCTAssertTrue(depth.contains("if TodayPresentation.heroShowsDepth(log) { MetricValue("), "히어로 수심이 판정 없이 그려진다")
        let card = try slice(today, from: "private var statsCard: some View {", to: "private func todayStat")
        XCTAssertTrue(card.contains("let maxDepth = maxDepthText"))
        XCTAssertEqual(card.components(separatedBy: "if let maxDepth {").count - 1, 2,
                       "세 칸 배치와 세로 목록 모두 최대 수심 칸을 값이 있을 때만 그려야 한다")
        // v2.2 (io — 의도적 갱신, 오너 결정 §7): 가져온 다이브도 통계에 든다 — 입력만 logbookStatSamples로, nil 규칙은 그대로.
        XCTAssertTrue(today.contains("private var maxDepthText: String? { guard let scubaMax = DiveAggregateStats.scubaMaxDepthM(samples: viewModel.logbookStatSamples) else { return nil }"))
        XCTAssertFalse(today.contains(".map(\\.maxDepth).max() ?? 0"), "'?? 0' — 스쿠버 로그가 없을 때 0.0 m가 돌아온다")
    }

    // MARK: - #5 점수 링

    /// 링 안의 '100'이 모든 글자 크기에서 0.7 축소 안에 들어간다 — 링이 숫자와 같은 비율로 커지기 때문.
    func testScoreRingHoldsAHundredAtEveryTextSize() {
        var failures: [String] = []
        for category in allCategories {
            let t = UITraitCollection(preferredContentSizeCategory: category)
            let scaledBase = UIFontMetrics.default.scaledValue(for: TodayScoreRingLayout.baseFontSize, compatibleWith: t)
            let fontSize = TodayScoreRingLayout.fontSize(scaledBase: scaledBase)
            let diameter = TodayScoreRingLayout.diameter(fontSize: fontSize)
            let budget = diameter - 2 * TodayScoreRingLayout.textPadding
            let needed = width("100", UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold))
            if needed * TodayScoreRingLayout.minimumScale > budget {
                failures.append(String(format: "%@: 숫자 %.1fpt, 링 %.1fpt, 필요 배율 %.2f",
                                       category.rawValue, Double(fontSize), Double(diameter), Double(budget / needed)))
            }
        }
        XCTAssertTrue(failures.isEmpty, "'100'이 링 안에서 잘린다: \(failures)")
        // 기본 크기의 모양은 그대로다.
        let base = UIFontMetrics.default.scaledValue(for: 30, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        XCTAssertEqual(TodayScoreRingLayout.diameter(fontSize: TodayScoreRingLayout.fontSize(scaledBase: base)), 56, accuracy: 0.5)
        // 되돌림 감지: 링을 56pt에 고정하면 상한 글자(39pt)에서 '100'은 0.7 축소로도 들어가지 않는다(결함 재현).
        let capped = width("100", UIFont.monospacedDigitSystemFont(ofSize: TodayScoreRingLayout.maxFontSize, weight: .semibold))
        XCTAssertGreaterThan(capped * TodayScoreRingLayout.minimumScale, 56 - 2 * TodayScoreRingLayout.textPadding)
    }

    /// 링 계산의 기준·상한이 실제 글꼴 토큰(metricNumber)과 같고, 뷰가 고정 56pt를 쓰지 않는다.
    func testScoreRingFollowsTheMetricNumberToken() throws {
        let design = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        XCTAssertTrue(design.contains("static var metricNumber: Font { Font.system(size: scaled(30, cap: 39), weight: .semibold).monospacedDigit() }"),
                      "metricNumber의 기준/상한이 바뀌었다 — TodayScoreRingLayout.baseFontSize/maxFontSize도 같이 바꿀 것")
        XCTAssertEqual(TodayScoreRingLayout.baseFontSize, 30)
        XCTAssertEqual(TodayScoreRingLayout.maxFontSize, 39)
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let ring = try slice(today, from: "Text(\"\\(score)\")", to: "VStack(alignment: .leading, spacing: DiveSpacing.xs)")
        XCTAssertTrue(ring.contains(".font(DiveTypography.Phone.metricNumber)"))
        XCTAssertTrue(ring.contains(".frame(width: TodayScoreRingLayout.currentDiameter, height: TodayScoreRingLayout.currentDiameter)"))
        XCTAssertFalse(today.contains(".frame(width: 56, height: 56)"), "고정 56pt 링이 돌아왔다")
    }

    // MARK: - #6 큰 글자

    /// 세 칸 통계를 쓰는 글자 크기에서는 14개 언어 라벨이 가장 좁은 폰의 칸에 0.85 축소 두 줄 안으로 들어간다.
    /// 그보다 큰 크기는 세로 목록이다(라벨 줄바꿈, 값 고정 — 잘림이 구조적으로 없다).
    func testStatsGridIsUsedOnlyWhereEveryLabelFits() throws {
        let column = (narrowestPhoneWidth - 2 * DiveSpacing.xxl - 2 * DiveSpacing.lg - 2) / 3
        let keys = ["home.total_dives_label", "home.total_time_label", "stats.scuba_max_depth"]
        var gridSizes: [DynamicTypeSize] = []
        var failures: [String] = []
        for size in DynamicTypeSize.allCases where !TodayPresentation.statsUseVerticalList(size) {
            gridSizes.append(size)
            let pt = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .caption1, compatibleWith: traits(size)).pointSize
            let floorFont = UIFont.systemFont(ofSize: pt * 0.85, weight: .medium)   // todayStat의 minimumScaleFactor(0.85)
            for loc in Self.locales {
                for key in keys {
                    let text = try value(key, loc)
                    let n = lines(text, floorFont, column, loc)
                    if n == nil || n! > 2 {
                        failures.append("\(size) \(loc) \(key) '\(text)' → \(n.map(String.init) ?? "단어가 칸보다 넓다")")
                    }
                }
            }
        }
        XCTAssertTrue(gridSizes.contains(.large), "기본 크기에서는 세 칸이어야 한다")
        XCTAssertTrue(failures.isEmpty, "세 칸 통계 라벨이 잘린다(칸 \(column)pt): \(failures)")
        for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
            XCTAssertTrue(TodayPresentation.statsUseVerticalList(size), "\(size): 접근성 크기는 세로 목록이어야 한다")
        }
    }

    /// 통계 카드는 판정 함수로 세로 목록을 고르고, 세로 목록은 줄바꿈되는 공용 행(HomeSecondaryStatRow)이다.
    func testStatsCardSwitchesToTheVerticalList() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let card = try slice(today, from: "private var statsCard: some View {", to: "private func todayStat")
        XCTAssertTrue(card.contains("let verticalList = TodayPresentation.statsUseVerticalList(dynamicTypeSize)"))
        let list = try slice(card, from: "if verticalList {", to: "} else {")
        XCTAssertTrue(list.contains("HomeSecondaryStatRow(icon: \"number\", label: \"home.total_dives_label\".localized"))
        XCTAssertTrue(list.contains("label: \"home.total_time_label\".localized"))
        XCTAssertTrue(list.contains("label: \"stats.scuba_max_depth\".localized"))
        XCTAssertFalse(list.contains("todayStat("), "세로 목록에 세 칸 셀이 섞였다")
        XCTAssertTrue(today.contains("@Environment(\\.dynamicTypeSize) private var dynamicTypeSize"))
        // 공용 행은 라벨에 줄 제한이 없고 값은 줄지 않는다 — 이것이 '잘림 없음'의 근거다.
        let shared = compact(try source("DiveComputer/HomeSharedSections.swift"))
        let row = try slice(shared, from: "struct HomeSecondaryStatRow: View {", to: "struct DiveMapLocationItem")
        XCTAssertFalse(row.contains(".lineLimit("), "보조 행 라벨에 줄 제한이 생겼다 — 큰 글자에서 잘린다")
        XCTAssertTrue(row.contains(".fixedSize()"))
    }

    /// 히어로 값 줄: 한 줄 두 후보 뒤에 두 줄, 마지막으로 폭 고정 없는 세로 쌓기가 있다 — 마지막 후보는 넘치지 않는다.
    func testHeroMetricsFallBackToAStackThatAlwaysFits() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let hero = try slice(today, from: "private func latestDiveHero(_ log: DiveLog) -> some View {", to: ".premiumCard(.hero)")
        XCTAssertTrue(hero.contains("ViewThatFits(in: .horizontal) { latestDiveMetrics(log, spacing: DiveSpacing.xxl) latestDiveMetrics(log, spacing: DiveSpacing.md) latestDiveMetricsTwoRows(log) latestDiveMetricsStacked(log) }"))
        let stacked = try slice(today, from: "private func latestDiveMetricsStacked(_ log: DiveLog) -> some View {",
                                to: "private func latestDiveDepthMetric")
        XCTAssertFalse(stacked.contains(".fixedSize(horizontal: true"), "마지막 후보가 폭 고정이면 안 들어갈 때 다시 넘친다")

        // 마지막 후보의 가장 넓은 한 줄 — 글자 상한(숫자 39pt · 단위 22pt)에서도 카드 안쪽 폭보다 좁다.
        let inner = narrowestPhoneWidth - 2 * DiveSpacing.xxl - 2 * DiveCardLevel.hero.padding
        let num = UIFont.monospacedDigitSystemFont(ofSize: 39, weight: .semibold)
        let unit = UIFont.systemFont(ofSize: 22, weight: .semibold)
        let caption = UIFont.preferredFont(forTextStyle: .caption1,
                                           compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        let heart = UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(font: caption))?.size.width ?? caption.pointSize * 1.2
        var widest: (String, CGFloat) = ("", 0)
        for loc in Self.locales {
            let minute = try value("unit.min", loc)
            let items: [(String, CGFloat)] = [
                ("수심 m", width("99.9", num) + 3 + width(DepthUnit.meters.symbol, unit)),
                ("수심 ft", width("328", num) + 3 + width(DepthUnit.feet.symbol, unit)),
                ("\(loc) 시간", width("999", num) + 3 + width(minute, unit)),
                ("심박", heart + DiveSpacing.xs + width("199", num)),
            ]
            for item in items where item.1 > widest.1 { widest = item }
        }
        XCTAssertLessThan(widest.1, inner, "세로 쌓기의 한 줄(\(widest.0), \(widest.1)pt)이 카드 안쪽 폭 \(inner)pt를 넘는다")
    }

    // MARK: - #7 / #105 지도 수온 칩

    private func components(_ color: Color, dark: Bool) -> (CGFloat, CGFloat, CGFloat) {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }
    private func luminance(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.0) + 0.7152 * f(c.1) + 0.0722 * f(c.2)
    }
    private func contrast(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// 수온 칩은 상태가 아닌 고정 라벨이다 — 주의색을 입지 않고, 양 모드에서 본문 대비(4.5:1)를 넘는다.
    func testMapTemperatureChipIsNeutralAndLegibleInBothModes() throws {
        let shared = compact(try source("DiveComputer/HomeSharedSections.swift"))
        let map = try slice(shared, from: "struct HomeDiveMapSection: View {", to: "#endif")
        let chip = try slice(map, from: "if let temp = location.temp {", to: "ZStack {")
        XCTAssertFalse(chip.contains("statAmber"), "고정 데이터 라벨에 주의색 — 의미색은 상태 조건 뒤에서만")
        XCTAssertFalse(chip.contains(".foregroundColor(.white)"), "다크 모드의 밝은 바탕 위 흰 글자")
        XCTAssertTrue(chip.contains(".foregroundColor(DiveColors.iphoneLabelPrimary)"))
        XCTAssertTrue(chip.contains(".background(DiveColors.iphoneCard, in: RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))"))
        XCTAssertFalse(map.contains("statAmber"), "지도 섹션 어디에도 주의색 고정 라벨이 없어야 한다")
        for dark in [false, true] {
            let ratio = contrast(components(DiveColors.iphoneLabelPrimary, dark: dark), components(DiveColors.iphoneCard, dark: dark))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(dark ? "다크" : "라이트") 수온 칩 대비 \(ratio):1")
        }
    }

    // MARK: - #11 지도 다시 맞추기

    private func item(_ id: UUID = UUID(), lat: Double, lon: Double, minutesAgo: Double) -> DiveMapLocationItem {
        DiveMapLocationItem(id: id, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), depth: 18, temp: 24,
                            date: Date(timeIntervalSince1970: 1_780_000_000 - minutesAgo * 60))
    }

    /// 지도 정체성은 '가장 최근 위치'가 바뀔 때만 바뀐다 — 새 사이트가 오면 다시 맞추고, 옛 로그가 더해져도 화면은 그대로다.
    func testMapRecenterKeyFollowsOnlyTheLatestLocation() {
        XCTAssertEqual(HomeDiveMapSection.recenterKey(for: []), "none")
        let jeju = item(lat: 33.5, lon: 126.5, minutesAgo: 600)
        let before = HomeDiveMapSection.recenterKey(for: [jeju])

        let older = item(lat: 37.0, lon: 129.4, minutesAgo: 6000)
        XCTAssertEqual(HomeDiveMapSection.recenterKey(for: [jeju, older]), before, "더 오래된 로그가 도착해도 사용자가 옮겨 둔 지도는 그대로")

        let newSite = item(lat: 13.7, lon: 100.5, minutesAgo: 10)
        XCTAssertNotEqual(HomeDiveMapSection.recenterKey(for: [jeju, older, newSite]), before, "새 사이트의 다이빙이 오면 다시 맞춘다")
        XCTAssertEqual(HomeDiveMapSection.latestLocation(in: [jeju, older, newSite])?.id, newSite.id)

        // 같은 로그의 입수 좌표가 나중에 채워지거나 바뀌어도 다시 맞춘다.
        let moved = item(newSite.id, lat: 13.8, lon: 100.6, minutesAgo: 10)
        XCTAssertNotEqual(HomeDiveMapSection.recenterKey(for: [newSite]), HomeDiveMapSection.recenterKey(for: [moved]))
    }

    func testMapCarriesTheRecenterIdentity() throws {
        let shared = compact(try source("DiveComputer/HomeSharedSections.swift"))
        let body = try slice(shared, from: "Map(initialPosition: .region(mapRegion)) {", to: ".frame(height: 240)")
        XCTAssertTrue(body.contains(".id(Self.recenterKey(for: diveMapLocations))"),
                      "Map(initialPosition:)은 한 번만 읽힌다 — 최근 위치로 정체성을 걸지 않으면 새 사이트로 옮겨 가지 않는다")
    }

    // MARK: - #12 빈 '최근 다이빙'

    func testRecentRowsSkipTheHeroDiveAndMayBeEmpty() {
        let a = log(depth: 18, minutesAgo: 0), b = log(depth: 20, minutesAgo: 60), c = log(depth: 22, minutesAgo: 120),
            d = log(depth: 24, minutesAgo: 180), e = log(depth: 26, minutesAgo: 240)
        XCTAssertTrue(TodayPresentation.recentRows([a], heroIsLatest: true).isEmpty, "첫 다이빙 1개 + 최신 히어로 → 빈 목록")
        XCTAssertEqual(TodayPresentation.recentRows([a], heroIsLatest: false).map(\.id), [a.id])
        XCTAssertEqual(TodayPresentation.recentRows([a, b, c, d, e], heroIsLatest: true).map(\.id), [b.id, c.id, d.id])
        XCTAssertEqual(TodayPresentation.recentRows([a, b, c, d, e], heroIsLatest: false).map(\.id), [a.id, b.id, c.id])
        XCTAssertTrue(TodayPresentation.recentRows([], heroIsLatest: false).isEmpty)
    }

    func testRecentDivesSectionIsSkippedWhenEmpty() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertTrue(today.contains("if !recentDiveRows.isEmpty { recentDivesSection }"), "빈 목록에도 '최근 다이빙' 제목이 그려진다")
        let section = try slice(today, from: "private var recentDivesSection: some View {", to: "private var latestDisplayableReport")
        XCTAssertTrue(section.contains("ForEach(recentDiveRows) { log in"), "목록과 표시 조건이 같은 배열을 써야 한다")
    }

    // MARK: - #8 당겨서 새로고침

    func testUserInitiatedRefreshesBypassTheThrottle() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertTrue(today.contains(".refreshable { await refreshFromPull() }"))
        let pull = try slice(today, from: "private func refreshFromPull() async {", to: "private var brandHeader")
        XCTAssertTrue(pull.contains("viewModel.syncWithWatch()"), "당김은 워치에 아직 안 온 로그도 요청한다")
        let guardRange = try XCTUnwrap(pull.range(of: "guard CloudKitManager.shared.backupEnabled, CloudKitManager.shared.isICloudAvailable else { return }"),
                                       "백업 OFF·iCloud 불가일 때 7초 재시도 대기를 건너뛰지 않는다")
        let syncRange = try XCTUnwrap(pull.range(of: "await viewModel.prepareCloudSync(force: true)"), "당김이 스로틀을 건너뛰지 않는다")
        XCTAssertTrue(guardRange.upperBound <= syncRange.lowerBound, "가능 여부 확인이 동기화보다 먼저여야 한다")
        XCTAssertTrue(pull.contains("await CloudKitManager.shared.refreshAccountStatus()"), "iCloud 상태를 새로 읽고 판단한다")
        // 사용자가 누르는 재시도(히어로 버튼·알림 버튼)도 스로틀을 건너뛴다 — force 없는 호출이 남아 있지 않다.
        XCTAssertFalse(today.contains("prepareCloudSync()"), "force 없는 prepareCloudSync()가 남았다 — 30초 안의 요청이 무시된다")
        XCTAssertEqual(today.components(separatedBy: "prepareCloudSync(force: true)").count - 1, 3)
    }

    // MARK: - #13 탭 바

    func testTabBarReportsReselectionAndStepsAsideForTheKeyboard() throws {
        let bar = compact(try source("DiveComputer/DiveTabBar.swift"))
        XCTAssertTrue(bar.contains("var onReselect: ((Int) -> Void)? = nil"))
        XCTAssertTrue(bar.contains("guard selection != i else { onReselect?(i) return }"), "재탭이 다시 버려진다")
        XCTAssertTrue(bar.contains("UIResponder.keyboardWillShowNotification") && bar.contains("UIResponder.keyboardWillHideNotification"))
        XCTAssertTrue(bar.contains(".frame(height: keyboardVisible ? 0 : nil, alignment: .top)"))
        XCTAssertTrue(bar.contains(".opacity(keyboardVisible ? 0 : 1)"))
        XCTAssertTrue(bar.contains(".allowsHitTesting(!keyboardVisible)"), "키보드 입력 중에 탭이 바뀐다")
        XCTAssertTrue(bar.contains(".accessibilityHidden(keyboardVisible)"))
        XCTAssertFalse(bar.contains(".clipped()"), "clipped()는 홈 인디케이터 뒤를 채우는 배경을 잘라 낸다")
    }

    // MARK: - #51 프리다이빙만 있는 사용자

    func testFreediveOnlyUsersAreToldAnalysisIsScubaOnly() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let section = try slice(today, from: "private var aiAnalysisSection: some View {", to: "private var statsCard")
        let branch = try slice(section, from: "} else if viewModel.analyzableLogs.isEmpty {", to: "} else {")
        XCTAssertTrue(branch.contains("\"report.empty.scuba_only\".localized"))
        XCTAssertFalse(branch.contains("report.empty.auto_analyze"), "오지 않을 자동 분석을 약속한다")
        XCTAssertFalse(branch.contains("NavigationLink"), "생성 버튼 없는 빈 목록으로 가는 막다른 링크")
        XCTAssertTrue(section.contains("\"report.empty.auto_analyze\".localized"), "스쿠버 로그가 있는 사용자의 안내는 그대로")
        // 분석 대상의 정의가 프리다이빙을 빼는지 — 이 분기의 전제.
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(vm.contains("var analyzableLogs: [DiveLog] { logs.filter { ($0.diveMode ?? .scuba) != .freedive } }"))
    }

    func testScubaOnlyNoticeIsTranslatedInAllLocales() throws {
        let key = "report.empty.scuba_only"
        let en = try value(key, "en")
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let matches = strings.split(separator: "\n").filter { $0.hasPrefix("\"\(key)\" = \"") }
            XCTAssertEqual(matches.count, 1, "\(loc): \(key) — \(matches.count)개")
            let text = try value(key, loc)
            XCTAssertGreaterThan(text.count, 10, "\(loc): 값이 비었다")
            XCTAssertFalse(text.contains("%"), "\(loc): 포맷 지정자가 없어야 한다")
            XCTAssertFalse(text.contains("\""), "\(loc): 이스케이프 안 된 따옴표")
            if loc != "en" { XCTAssertNotEqual(text, en, "\(loc): 영어 원문 그대로다(번역 누락)") }
            // 새 키는 같은 기능 영역(report.empty.*) 바로 옆에 둔다 — 파일 끝 삽입은 병렬 작업과 충돌한다.
            let lines = strings.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let idx = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("\"\(key)\" = ") })
            XCTAssertTrue(lines[idx - 1].hasPrefix("\"report.empty.auto_analyze\" = "), "\(loc): \(key)가 report.empty.auto_analyze 바로 뒤에 있지 않다")
        }
    }
}
