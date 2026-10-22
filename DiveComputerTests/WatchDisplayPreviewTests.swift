//
//  WatchDisplayPreviewTests.swift
//  DiveComputerTests
//
//  v2.0.2 (2026-09, 오너 요청) — 아이폰 '다이빙 디스플레이' 설정의 워치 미리보기.
//
//   · 클래식은 설정의 액센트·수심·링 색과 하단 3슬롯·링 필드를 그대로 쓴다.
//   · 테크니컬(V5)은 시안 고정 팔레트라 사용자 색을 읽지 않는다(워치와 같다).
//   · 라벨 코드·단위·값 색 표는 워치 ScubaMainScreenV2의 labelFor/unitFor/colorFor와 같아야 한다 —
//     워치 소스를 직접 파싱해 대조한다(두 벌이 조용히 갈라지지 않게).
//   · 설정 화면은 미리보기를 맨 위에 두고, 설정 값을 그대로 넘긴다.
//

import XCTest
@testable import DiveComputer

final class WatchDisplayPreviewTests: XCTestCase {

    private typealias Model = WatchDisplayPreviewModel

    // #filePath는 헬퍼에만 둔다(test 메서드가 인자를 받으면 XCTest가 발견하지 못한다).
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func classicConfig() -> WatchDisplayConfig {
        var c = WatchDisplayConfig.default
        c.useLegacyDiveLayout = true
        c.accentRed = 0.10; c.accentGreen = 0.20; c.accentBlue = 0.30
        c.depthColorR = 0.40; c.depthColorG = 0.50; c.depthColorB = 0.60
        c.maxRingColorR = 0.70; c.maxRingColorG = 0.80; c.maxRingColorB = 0.90
        c.bottomCardFields = [.heartRate, .maxDepth, .gf]
        c.maxRingField = .waterTemp
        return c
    }

    // MARK: - 클래식: 설정이 그대로 화면이 된다

    func testClassicTakesColoursFieldsAndRingFromTheConfig() {
        let m = Model(config: classicConfig(), depthUnit: .meters, temperatureUnit: .celsius)
        XCTAssertEqual(m.layout, .classic)
        XCTAssertEqual(m.accent, Model.RGB(r: 0.10, g: 0.20, b: 0.30))
        XCTAssertEqual(m.depthColor, Model.RGB(r: 0.40, g: 0.50, b: 0.60))
        XCTAssertEqual(m.ringColor, Model.RGB(r: 0.70, g: 0.80, b: 0.90))

        XCTAssertEqual(m.cards.map(\.field), [.heartRate, .maxDepth, .gf], "하단 3슬롯 순서가 설정과 다르다")
        XCTAssertEqual(m.cards.map(\.label), ["HR", "MAX", "GF"])
        // 의미색 두 가지는 액센트로 덮이지 않는다(워치 colorFor와 같은 규칙).
        XCTAssertEqual(m.cards[0].color, PreviewPalette.figmaRed, "심박 카드가 빨강이 아니다")
        XCTAssertEqual(m.cards[1].color, PreviewPalette.figmaOrange, "MAX 카드가 주황이 아니다")
        XCTAssertEqual(m.cards[2].color, m.accent, "일반 필드가 액센트를 따르지 않는다")
        XCTAssertEqual(m.cards.map(\.unit), ["bpm", "m", nil])

        XCTAssertEqual(m.ring.field, .waterTemp)
        XCTAssertEqual(m.ring.label, "TEMP")
        XCTAssertEqual(m.ring.unit, "°C")
        XCTAssertEqual(m.ring.value, "24", "링 값에 단위 기호가 섞였다(워치는 값과 단위를 따로 그린다)")
    }

    func testTechnicalLayoutIsChosenByTheFlagAndItsViewNeverReadsCustomColours() throws {
        var c = classicConfig(); c.useLegacyDiveLayout = false
        XCTAssertEqual(Model(config: c, depthUnit: .meters, temperatureUnit: .celsius).layout, .technical)

        // 뷰 계약: 테크니컬 히어로는 시안 고정 팔레트만 쓴다 — 사용자 색을 읽으면 워치와 다른 그림이 된다.
        let src = compact(try source("DiveComputer/WatchDisplayPreview.swift"))
        let start = try XCTUnwrap(src.range(of: "private struct TechnicalHeroPreview: View"))
        let end = try XCTUnwrap(src.range(of: "private struct PreviewDepthRail: View", range: start.upperBound..<src.endIndex))
        let technical = String(src[start.upperBound..<end.lowerBound])
        for forbidden in ["model.accent", "model.depthColor", "model.ringColor", "model.cards", "model.ring"] {
            XCTAssertFalse(technical.contains(forbidden), "테크니컬 미리보기가 \(forbidden)을 읽는다 — V5는 사용자 커스텀을 지원하지 않는다")
        }
        // 클래식 히어로는 반대로 셋 다 읽어야 한다.
        let cStart = try XCTUnwrap(src.range(of: "private struct ClassicHeroPreview: View"))
        let classic = String(src[cStart.upperBound...])
        for required in ["model.accent.color", "model.depthColor.color", "model.ringColor.color", "model.cards", "model.ring."] {
            XCTAssertTrue(classic.contains(required), "클래식 미리보기가 \(required)을 그리지 않는다")
        }
    }

    // MARK: - 단위는 설정을 따른다

    func testUnitsFollowTheUserSettings() {
        let feet = Model(config: classicConfig(), depthUnit: .feet, temperatureUnit: .fahrenheit)
        XCTAssertEqual(feet.depthUnitSymbol, "ft")
        XCTAssertEqual(feet.depthText, UnitConversion.formatDepth(18.5, unit: .feet, withSymbol: false))
        XCTAssertFalse(feet.depthText.contains("18.5"), "피트 설정인데 미터 값이 그대로다")
        XCTAssertEqual(feet.stopAtText, "15ft / 3:00")
        XCTAssertEqual(feet.ascentUnit, "ft/min")
        XCTAssertEqual(feet.tempText, UnitConversion.formatTemp(24.0, unit: .fahrenheit, fractionDigits: 0))
        XCTAssertTrue(feet.tempText.hasSuffix("°F"))
        XCTAssertEqual(feet.cards[1].unit, "ft", "MAX 카드 단위가 피트가 아니다")

        let metric = Model(config: classicConfig(), depthUnit: .meters, temperatureUnit: .celsius)
        XCTAssertEqual(metric.depthText, UnitConversion.formatDepth(18.5, unit: .meters, withSymbol: false))
        XCTAssertEqual(metric.stopAtText, "5m / 3:00")
        XCTAssertEqual(metric.ascentUnit, "m/min")
    }

    // MARK: - 워치 표와의 동일성(소스 대조)

    /// 워치의 `case .x: return "Y"` 표를 읽어 온다.
    private func watchTable(_ function: String) throws -> [String: String] {
        let src = try source("watch Watch App/ScubaMainScreenV2.swift")
        let start = try XCTUnwrap(src.range(of: "private func \(function)(_ field: DiveDataField)"), "워치에 \(function)이 없다")
        let body = String(src[start.upperBound...]).prefix(900)
        var table: [String: String] = [:]
        for line in body.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("case ."), let colon = t.firstIndex(of: ":") else { if t.hasPrefix("default") { break } else { continue } }
            let field = String(t.dropFirst("case ".count)[..<colon]).trimmingCharacters(in: .whitespaces)
            guard let q1 = t.firstIndex(of: "\""), let q2 = t.lastIndex(of: "\""), q1 < q2 else { continue }
            table[field] = String(t[t.index(after: q1)..<q2])
        }
        return table
    }

    func testLabelCodesMatchTheWatchTable() throws {
        let watch = try watchTable("labelFor")
        XCTAssertGreaterThanOrEqual(watch.count, 8, "워치 labelFor 표를 읽지 못했다: \(watch)")
        let byName: [String: DiveDataField] = [
            ".diveTime": .diveTime, ".avgDepth": .avgDepth, ".waterTemp": .waterTemp, ".maxDepth": .maxDepth,
            ".heartRate": .heartRate, ".tissueLoad": .tissueLoad, ".safetyStop": .safetyStop, ".gf": .gf,
        ]
        for (name, code) in watch {
            let field = try XCTUnwrap(byName[name], "워치 표에 낯선 필드가 있다: \(name)")
            XCTAssertEqual(Model.label(for: field), code, "\(name)의 라벨 코드가 워치와 다르다")
        }
        // 워치 colorFor: 심박 빨강 · MAX 주황 · 나머지 액센트.
        let accent = Model.RGB(r: 0.1, g: 0.2, b: 0.3)
        XCTAssertEqual(Model.color(for: .heartRate, accent: accent), PreviewPalette.figmaRed)
        XCTAssertEqual(Model.color(for: .maxDepth, accent: accent), PreviewPalette.figmaOrange)
        for f in [DiveDataField.diveTime, .avgDepth, .waterTemp, .gf, .tissueLoad, .safetyStop] {
            XCTAssertEqual(Model.color(for: f, accent: accent), accent, "\(f)가 액센트를 따르지 않는다")
        }
        // 워치 unitFor.
        XCTAssertEqual(Model.unit(for: .avgDepth, depthUnit: .meters, temperatureUnit: .celsius), "m")
        XCTAssertEqual(Model.unit(for: .waterTemp, depthUnit: .meters, temperatureUnit: .fahrenheit), "°F")
        XCTAssertEqual(Model.unit(for: .heartRate, depthUnit: .meters, temperatureUnit: .celsius), "bpm")
        XCTAssertNil(Model.unit(for: .diveTime, depthUnit: .meters, temperatureUnit: .celsius))
    }

    /// V5 팔레트 복제본이 워치 토큰과 같은 값인지 — 워치 DiveDesignSystem의 16진 리터럴을 읽어 대조한다.
    func testTechnicalPaletteMatchesTheWatchTokens() throws {
        let watch = try source("watch Watch App/DiveDesignSystem.swift")
        let mine = try source("DiveComputer/WatchDisplayPreview.swift")
        for (token, hex) in [("v5ReferenceBlue", "0x4B/255.0, green: 0xA3/255.0, blue: 0xEC/255.0"),
                             ("v5ReferenceBlueBright", "0x7F/255.0, green: 0xC2/255.0, blue: 0xF5/255.0"),
                             ("v5ReferenceGreen", "0x94/255.0, green: 0xC8/255.0, blue: 0x68/255.0"),
                             ("v5ReferenceBlueLight", "0xA8/255.0, green: 0xD4/255.0, blue: 0xF5/255.0"),
                             ("v5ReferenceGas", "0x92/255.0, green: 0xBF/255.0, blue: 0xE0/255.0")] {
            XCTAssertTrue(watch.contains("static let \(token) = Color(red: \(hex))"), "워치 토큰 \(token)의 값이 바뀌었다 — 미리보기 팔레트도 같이 바꿔라")
            let short = hex.replacingOccurrences(of: "/255.0", with: "/255")
            XCTAssertTrue(mine.contains("Color(red: \(short))"), "미리보기 팔레트에 \(token)(\(short))가 없다")
        }
    }

    // MARK: - 2.2 (lane D) 테크니컬 하단 바 — 워치와 같은 표

    /// 두 사본의 '공유 블록'을 시작 표지 다음 줄부터 끝 표지까지 잘라 낸다(표지 줄의 '아이폰/워치 사본' 문구는 다르다).
    private func sharedBarBlock(_ relativePath: String) throws -> String {
        let src = try source(relativePath)
        let start = try XCTUnwrap(src.range(of: "// ── 공유 블록 시작"), "\(relativePath): 공유 블록 시작 표지가 없다")
        let lineEnd = try XCTUnwrap(src.range(of: "\n", range: start.upperBound..<src.endIndex))
        let end = try XCTUnwrap(src.range(of: "// ── 공유 블록 끝 ──", range: lineEnd.upperBound..<src.endIndex),
                                "\(relativePath): 공유 블록 끝 표지가 없다")
        return String(src[lineEnd.upperBound..<end.lowerBound])
    }

    /// 미리보기가 그리는 표식·색·글꼴·폭 맞춤은 워치 바와 **같은 소스**여야 한다 — 한쪽만 고치면 여기서 실패한다.
    func testTechnicalBarSharedBlockIsIdenticalOnBothTargets() throws {
        let phone = try sharedBarBlock("DiveComputer/TechnicalBarSlot.swift")
        let watch = try sharedBarBlock("watch Watch App/TechnicalBarSlot.swift")
        XCTAssertGreaterThan(phone.count, 2000, "공유 블록을 거의 읽지 못했다")
        XCTAssertEqual(phone, watch, "TechnicalBarSlot 공유 블록이 두 타깃에서 다르다 — 미리보기와 워치 바가 갈라진다")
    }

    /// 2.2 (오너 결정 §4 · lane watchui 리뷰 major): 공유 단위는 **이웃한** MAX·AVG에만 — 아이폰 사본(미리보기가 쓰는 공유 블록)도
    ///   같은 규칙이다. 사이에 경과시간이 있으면 공유하지 않고 경과시간 글리프를 떼며, 수심 값마다 자기 단위를 싣는다.
    ///   첫 버전은 [MAX, 경과시간, AVG]에서 MAX의 단위를 뗐다('MAX 18.4 · 1:05:23 · AVG 11.2m').
    func testTheBarSharesAUnitOnlyBetweenAdjacentDepthSlots() {
        let value: (TechnicalBarSlot) -> String = { $0 == .diveTime ? "1:05:23" : "99.9" }
        for slots in [[TechnicalBarSlot.maxDepth, .diveTime, .avgDepth], [.avgDepth, .diveTime, .maxDepth]] {
            let items = TechnicalBarLayout.items(slots: slots, depthUnitSymbol: "m", value: value)
            let fit = TechnicalBarLayout.fit(items, measure: .uiKit)
            let drawn = TechnicalBarLayout.renderedItems(items, fit: fit)
            XCTAssertFalse(fit.sharedUnit, "\(slots): 떨어진 MAX·AVG가 단위를 공유했다 — 한쪽이 단위 없이 그려진다")
            XCTAssertTrue(fit.compact && fit.timeMarkerHidden, "\(slots): 3b단계(경과시간 글리프 생략)로 가지 않았다 — \(fit)")
            XCTAssertEqual(drawn.map { $0?.unit }, ["m", nil, "m"])
            XCTAssertEqual(drawn.map { $0?.marker }, [items[0]?.slot.marker, TechnicalBarMarker.none, items[2]?.slot.marker])
            XCTAssertEqual(TechnicalBarLayout.sharingUnit(items), items)
        }
        let adjacent = TechnicalBarLayout.items(slots: [.maxDepth, .avgDepth, .diveTime], depthUnitSymbol: "m", value: value)
        let fit = TechnicalBarLayout.fit(adjacent, measure: .uiKit)
        XCTAssertTrue(fit.sharedUnit)
        XCTAssertFalse(fit.timeMarkerHidden)
        XCTAssertEqual(TechnicalBarLayout.renderedItems(adjacent, fit: fit).map { $0?.unit }, [nil, "m", nil])
    }

    /// 기본 3칸의 미리보기 = 종전 바(수온 · 경과시간 · AIR)와 같은 표식·색.
    func testTechnicalPreviewDefaultsReproduceTheShippedBar() {
        let m = Model(config: .default, depthUnit: .meters, temperatureUnit: .celsius)
        XCTAssertEqual(m.barItems, [.init(slot: .waterTemp, value: m.tempText),
                                    .init(slot: .diveTime, value: m.timeText),
                                    .init(slot: .gasMix, value: "AIR")])
        XCTAssertEqual(m.barItems.compactMap { $0?.slot.marker }, [.symbol("thermometer.medium"), .symbol("stopwatch"), .none])
        XCTAssertEqual(m.barItems.compactMap { $0?.slot.markerTone }, [.blueLight, .gray, .gas])
        XCTAssertEqual(m.barItems.compactMap { $0?.slot.valueStyle }, [.instrument, .instrument, .gas])
    }

    func testTechnicalPreviewFollowsTheChosenSlotsAndUnits() {
        var c = WatchDisplayConfig.default
        c.technicalBarSlots = [.maxDepth, .heading, .diveTime]
        let feet = Model(config: c, depthUnit: .feet, temperatureUnit: .fahrenheit)
        // 2.2 (오너 결정 §4): MAX/AVG는 단위와 함께 — 숫자는 값, 사용자 단위 기호는 칸의 unit(미리보기도 워치와 같은 표).
        XCTAssertEqual(feet.barItems, [.init(slot: .maxDepth, value: UnitConversion.formatDepth(Model.sampleMaxDepthMeters, unit: .feet, withSymbol: false),
                                             unit: "ft"),
                                       .init(slot: .heading, value: "\(Model.sampleHeadingDegrees)°"),
                                       .init(slot: .diveTime, value: Model.sampleTime)])
        XCTAssertFalse(feet.barItems[0]?.value.contains(".") ?? true, "피트 설정인데 미터 소수값이 그대로다")
        XCTAssertEqual(feet.barItems[1]?.value, TechnicalBarSlot.headingText(Double(Model.sampleHeadingDegrees), isValid: true),
                       "HDG 예시가 워치 HDG 칸과 같은 표기('274°')가 아니다")

        c.technicalBarSlots = [.heartRate, .avgDepth, .diveTime]
        let metric = Model(config: c, depthUnit: .meters, temperatureUnit: .celsius)
        XCTAssertEqual(metric.barItems.map { $0?.value }, ["\(Model.sampleHeartRate)",
                                                           UnitConversion.formatDepth(Model.sampleAvgDepthMeters, unit: .meters, withSymbol: false),
                                                           Model.sampleTime])
        XCTAssertEqual(metric.barItems.map { $0?.unit }, [nil, "m", nil], "AVG만 수심 단위를 싣는다(심박·경과시간은 단위 없음)")
        // 저장된 구성이 중복을 담고 있어도 미리보기는 정규화된 3칸을 그린다(워치와 같다) — 빠진 경과시간은 가운데로.
        c.technicalBarSlots = [.heading, .heading]
        XCTAssertEqual(Model(config: c, depthUnit: .meters, temperatureUnit: .celsius).barItems.map { $0?.slot },
                       [.heading, .diveTime, .gasMix])
    }

    /// 미리보기도 워치처럼 경과시간을 **정확히 한 번** 그린다 — 날것(중복·경과시간 없음)의 저장값이라도.
    ///   설정 화면에서 경과시간을 뺀 것처럼 보이는데 워치에는 남아 있는(또는 그 반대) 불일치를 막는다.
    func testTechnicalPreviewAlwaysShowsTheDiveTimeExactlyOnce() {
        var c = WatchDisplayConfig.default
        var checked = 0
        for a in TechnicalBarSlot.allCases {
            for b in TechnicalBarSlot.allCases {
                for d in TechnicalBarSlot.allCases {
                    c.technicalBarSlots = [a, b, d]
                    let items = Model(config: c, depthUnit: .meters, temperatureUnit: .celsius).barItems.compactMap { $0 }
                    let times = items.filter { $0.slot == .diveTime }
                    XCTAssertEqual(times.count, 1, "[\(a), \(b), \(d)]: 미리보기 바에 경과시간이 \(times.count)번")
                    XCTAssertEqual(times.first?.value, Model.sampleTime)
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 512)
    }

    /// 미리보기와 워치가 **같은 배선**으로 그린다 — 표(공유 블록)에서 표식·색·글꼴을 읽고, 같은 폭 맞춤을 쓴다.
    func testPreviewAndWatchBarsDrawFromTheSharedTable() throws {
        let preview = compact(try source("DiveComputer/WatchDisplayPreview.swift"))
        let tStart = try XCTUnwrap(preview.range(of: "private struct TechnicalHeroPreview: View"))
        let tEnd = try XCTUnwrap(preview.range(of: "private struct PreviewBarSlot: View", range: tStart.upperBound..<preview.endIndex))
        let technical = String(preview[tStart.upperBound..<tEnd.lowerBound])
        // 2.2 (오너 결정 §4): 세 단계 폭 맞춤(fit)과 그 단계의 칸(renderedItems — 단위 공유)으로 그린다(워치와 같다).
        XCTAssertTrue(technical.contains("let fit = TechnicalBarLayout.fit(model.barItems, measure: .uiKit)"))
        XCTAssertTrue(technical.contains("let items = TechnicalBarLayout.renderedItems(model.barItems, fit: fit)"))
        XCTAssertTrue(technical.contains("return HStack(spacing: fit.barSpacing) {"))
        XCTAssertTrue(technical.contains(".padding(.leading, fit.leadingInset)"))
        XCTAssertTrue(technical.contains(".padding(.trailing, TechnicalBarLayout.trailingInset)"))
        XCTAssertFalse(technical.contains("Text(\"AIR\")"), "미리보기 바가 여전히 고정 3칸을 그린다")

        let watch = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        // lane watchui 리뷰(의도한 변경): 표식은 칸이 정한다(`item.marker`) — 폭 맞춤 3b단계가 경과시간 글리프를 뗀다. 종전 계약은
        //   'switch item.slot.marker'였다 — 그대로 두면 3b에서 모델은 글리프를 빼고 뷰는 그려 폭이 어긋난다.
        for required in ["switch item.marker", "v5BarColor(item.slot.markerTone)", "TechnicalBarLayout.markerSize",
                         "TechnicalBarLayout.fit(v5BarItems, measure: .uiKit)", "TechnicalBarLayout.renderedItems(v5BarItems, fit: fit)",
                         "TechnicalBarLayout.items(slots: displayConfig.technicalBarSlots"] {
            XCTAssertTrue(watch.contains(required), "워치 바가 공유 표를 읽지 않는다: \(required)")
        }
        let slot = try XCTUnwrap(preview.range(of: "private struct PreviewBarSlot: View"))
        let slotBody = String(preview[slot.upperBound...].prefix(2400))
        for required in ["switch item.marker", "Self.color(item.slot.markerTone)", "Self.color(item.slot.valueTone)",
                         "TechnicalBarLayout.markerSize", ".lineLimit(1) .fixedSize()",
                         "if let unit = item.unit { Text(unit) .font(.system(size: TechnicalBarLayout.unitSize, weight: .semibold))"] {
            XCTAssertTrue(slotBody.contains(required), "미리보기 칸이 공유 표를 읽지 않는다: \(required)")
        }
        XCTAssertFalse(watch.contains("switch item.slot.marker") || slotBody.contains("switch item.slot.marker"),
                       "뷰가 칸의 표식(item.marker) 대신 선택지의 표식을 그린다 — 3b단계에서 폭 모델과 어긋난다")
        // 회색 토큰(스톱워치·심박 표식)도 워치 값과 같다.
        XCTAssertTrue(try source("watch Watch App/DiveDesignSystem.swift").contains("static let v5LabelGray = Color(red: 0.60, green: 0.63, blue: 0.65)"))
        XCTAssertTrue(try source("DiveComputer/WatchDisplayPreview.swift").contains("static let v5LabelGray  = Color(red: 0.60, green: 0.63, blue: 0.65)"))
    }

    // MARK: - 설정 화면 배선

    func testConfigScreenShowsThePreviewFirstAndPassesTheLiveSettings() throws {
        let src = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        let body = try XCTUnwrap(src.range(of: "VStack(spacing: DiveSpacing.xl) { previewSection layoutVariantSection"),
                                 "미리보기가 레이아웃 선택 위(맨 위)에 있지 않다")
        _ = body
        XCTAssertTrue(src.contains("WatchDisplayPreview(model: model)"))
        XCTAssertTrue(src.contains("WatchDisplayPreviewModel(config: vm.settings.watchDisplayConfig, depthUnit: vm.settings.depthUnit, temperatureUnit: vm.settings.temperatureUnit)"),
                      "미리보기가 라이브 설정(구성·단위)을 그대로 받지 않는다")
        XCTAssertTrue(src.contains(".animation(.easeInOut(duration: 0.2), value: model)"), "선택이 바뀔 때 미리보기가 전환 애니메이션 없이 튄다")
        XCTAssertTrue(src.contains("\"display.preview_note\".localized"), "'예시 값' 고지가 없다 — 다이버가 미리보기 숫자를 측정값으로 읽는다")
    }

    // MARK: - 목업 에셋 ↔ 뷰 상수

    /// 목업 사진의 투명 화면 구멍이 `WatchDisplayPreview.mockScreenHole`과 맞는지 픽셀을 직접 읽는다.
    /// 상수가 어긋나면 화면 내용이 베젤 위로 삐져나오거나 구멍 안에 검은 띠가 남는다 — 캡처로만 알 수 있던 것.
    func testMockAssetHoleMatchesTheViewConstants() throws {
        let image = try XCTUnwrap(UIImage(named: "WatchUltraMock", in: Bundle(for: iPhoneDiveViewModel.self), compatibleWith: nil),
                                  "에셋 WatchUltraMock이 없다")
        let cg = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(CGSize(width: cg.width, height: cg.height), WatchDisplayPreview.mockImageSize, "에셋 크기가 뷰 상수와 다르다")

        // RGBA8 비트맵으로 다시 그려 알파를 읽는다.
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[((h - 1 - y) * w + x) * 4 + 3] }   // CG는 원점이 아래

        let hole = WatchDisplayPreview.mockScreenHole
        let (x0, x1, y0, y1) = (Int(hole.minX), Int(hole.maxX) - 1, Int(hole.minY), Int(hole.maxY) - 1)
        let (cx, cy) = (Int(hole.midX), Int(hole.midY))
        XCTAssertEqual(alpha(cx, cy), 0, "구멍 중앙이 투명하지 않다")
        // 구멍 안쪽 가장자리(중앙 행/열)는 투명, 그 바깥 8px는 베젤(불투명).
        XCTAssertEqual(alpha(x0 + 1, cy), 0, "구멍 왼쪽 가장자리가 상수보다 안쪽이다")
        XCTAssertEqual(alpha(x1 - 1, cy), 0, "구멍 오른쪽 가장자리가 상수보다 안쪽이다")
        XCTAssertEqual(alpha(cx, y0 + 1), 0, "구멍 위 가장자리가 상수보다 안쪽이다")
        XCTAssertEqual(alpha(cx, y1 - 1), 0, "구멍 아래 가장자리가 상수보다 안쪽이다")
        XCTAssertGreaterThan(alpha(x0 - 8, cy), 200, "구멍 왼쪽 바깥이 베젤이 아니다 — 상수가 실제 구멍보다 좁다")
        XCTAssertGreaterThan(alpha(x1 + 8, cy), 200, "구멍 오른쪽 바깥이 베젤이 아니다")
        XCTAssertGreaterThan(alpha(cx, y0 - 8), 200, "구멍 위 바깥이 베젤이 아니다")
        XCTAssertGreaterThan(alpha(cx, y1 + 8), 200, "구멍 아래 바깥이 베젤이 아니다")
        // 사진 바깥(모서리)은 투명 — 카드 배경이 비쳐야 한다.
        XCTAssertEqual(alpha(4, 4), 0)
        XCTAssertEqual(alpha(w - 5, h - 5), 0)
        // 구멍 비율은 Ultra 화면(205×251)과 같아야 한다 — 다른 비율이면 내용이 한쪽으로 눌린다.
        XCTAssertEqual(hole.width / hole.height, 205.0 / 251.0, accuracy: 0.01)
    }

    func testPreviewStringsAndClassicLabelsExistInEveryLocale() throws {
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            for key in ["display.preview", "display.preview_note", "display.preview.depth", "display.preview.ndl", "display.preview.ascent_rate"] {
                XCTAssertTrue(strings.contains("\n\"\(key)\" = \""), "\(loc): \(key) 키가 없다 — 그 로케일은 키 이름이 화면에 찍힌다")
            }
        }
        // 클래식 계기 라벨은 워치와 **같은 문구**여야 한다(아이폰 미리보기 ↔ 워치 실제 화면).
        //   아이폰 공용 label.depth는 es/it가 축약형('PROF.')이라 쓰지 않고, 미리보기 전용 키에 워치 값을 복사했다.
        func value(_ s: String, _ key: String) -> String? {
            s.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = ") }
                .map { String($0.dropFirst(key.count + 5)) }   // `"key" = ` 뒤의 값 부분만
        }
        for loc in Self.locales {
            let watch = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            let phone = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            for (phoneKey, watchKey) in [("display.preview.depth", "label.depth"),
                                         ("display.preview.ndl", "label.ndl"),
                                         ("display.preview.ascent_rate", "label.ascent_rate")] {
                XCTAssertEqual(value(phone, phoneKey), value(watch, watchKey), "\(loc): \(phoneKey)가 워치 \(watchKey)와 다르다")
            }
        }
    }
}
