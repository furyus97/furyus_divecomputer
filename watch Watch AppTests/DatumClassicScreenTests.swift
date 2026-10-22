//
//  DatumClassicScreenTests.swift
//  watch Watch AppTests
//
//  2.3 Datum (오너 결정 2026-09-27 §1.6) — 클래식(미니멀) 재도안(DatumClassicScreen)의 계약.
//
//   · 플래그가 꺼져 있으면 종전 legacyBody가 그대로 그려진다(분기 한 줄, 정지 카드 타일 불투명도 1).
//   · 세로 예산: 고정 밴드의 합 + 페이지 점이 캔버스(251pt) 안, 정지·감압 카드 분기도 안.
//   · 시스템 시계(x 150..193, y 8..28) 아래에는 아무것도 없다 — 머리줄은 x 142에서 끊고, 제목이 못 들어가면 빠진다.
//   · 14개 로케일의 라벨과 최악 값이 줄이지 않은 크기(또는 한 단계 내린 크기)로 칸 안에 들어간다 — 워치 런타임 UIFont로 잰다.
//   · 값은 종전 클래식과 같은 접근자에서 오고, 사용자 테마·색은 읽지 않는다.
//   · 상태색이 값까지 닿는다: 수심·NDL(값·삼각형)·상승 속도(값·화살표)·배터리·원인 칩·DECO 상태가 각자의 상태색 입력으로 칠해지고,
//     호출부는 그 입력을 기존 술어에서 넘긴다(리뷰 2026-09-28: 뷰에서 `.white`로 바꿔도 통과하던 빈틈).
//   · NDL 깜빡임의 최저점에서도 상태색이 검정 위 3:1 이상이다(최저 불투명도 0.72 — 보드 펄스와 같다).
//   · 수심 숫자는 경보 수준에 반응한다(2.2 최종 통합 — CLAUDE.md 'Every page that prints a depth reacts to the alarm level'):
//     색은 v5DepthAlarmColor(alarmLevelRaw), 깜빡임은 alarmFlashing에서 보드와 같은 0.86 ± 0.14 펄스. 종전 기대값
//     `depthColor: depthDerivedValuesUnavailable ? v5DepthAlarmColor : .white`(무효 상태에서만 경보색)는 이 통합에서 의도적으로 바꿨다.
//   · 2.2 오너 추가 결정 5(2026-09-28)로 **의도적으로 바꾼 기대값**: 수심 옆 '보조 칸'(라벨·값·단위 숫자 칸)이 종전 MAX 링으로 돌아왔다 —
//     보조 칸의 높이·폭 검사(sideValueSize · sideTextWidth)는 칸이 없어져 지웠고, 사용자 색 금지 목록에서 `maxRingColor`를 뺐다(링 색은
//     사용자 설정 그대로가 오너 결정이다). 링의 크기·자리·배선과 아래 줄 채움은 DatumClassicFillTests가 잰다.
//
//  watchOS: test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다. 소스 계약은 주석을 뺀 compact 소스에서.
//

import XCTest
import SwiftUI
import UIKit
@testable import watch_Watch_App

final class DatumClassicScreenTests: XCTestCase {

    private typealias L = DatumClassicLayout
    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝 `//`)을 지우고 공백을 하나로 접는다. 문자열 안의 `//`는 이 파일들에 없다.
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
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }
    private func width(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight, mono: Bool = false, kern: CGFloat = 0) -> CGFloat {
        let f = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        return ceil((s as NSString).size(withAttributes: [.font: f, .kern: kern]).width)
    }
    private func lineHeight(_ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        ceil(UIFont.systemFont(ofSize: size, weight: weight).lineHeight)
    }
    /// 주석을 뺀 소스에서 `anchor` 다음부터 다음 뷰 생성(`Text(` · `Image(` · 스택 · 칩) 직전까지 — 한 요소의 수식어 사슬.
    private func modifierChain(_ src: String, after anchor: String) throws -> String {
        let a = try XCTUnwrap(src.range(of: anchor), "앵커 없음: \(anchor)")
        let rest = src[a.upperBound...]
        let end = ["Text(", "Image(", "HStack(", "VStack(", "V5AlarmCauseChip("]
            .compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
        return String(rest[..<end])
    }
    /// 색의 sRGB 성분(워치 런타임에서 해석).
    private func rgb(_ color: Color) -> (r: Double, g: Double, b: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }
    /// 불투명도 `alpha`로 검정 위에 그린 색의 대비. 합성은 감마 부호화 공간(α × 부호값)으로 한다 — 선형 공간 합성보다 어둡게
    ///   나오는 보수적인 모델이다(리뷰의 2.84:1 @0.6 · 3.71:1 @0.72가 이 모델의 값).
    private func contrastOnBlack(_ c: (r: Double, g: Double, b: Double), alpha: Double) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.r * alpha) + 0.7152 * lin(c.g * alpha) + 0.0722 * lin(c.b * alpha)
        return (l + 0.05) / 0.05
    }
    private func symbolWidth(_ name: String, _ size: CGFloat) throws -> CGFloat {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size.width
    }

    // MARK: - 플래그: 꺼지면 종전 그대로

    /// 2.2 (오너 결정 2026-09-28 추가 결정 5) — 의도적으로 바꾼 기대값: 클래식 분기와 타일 스위치가 읽는 판정이
    ///   UIRenewal.phase8Datum 직접 읽기에서 DatumClassicGate.isOn(클래식 판정 한 곳)으로 바뀌었다. 판정 값은 같다
    ///   (DatumClassicGate.isOn == UIRenewal.datumClassic — DatumClassicGateTests가 도우미 본문을 고정한다).
    ///   2.2 on/final: 클래식 플래그가 Release·DEBUG 기본 ON이라, 꺼진 쪽은 그 플래그만 강제로 끄고 확인한다(종전에는 기본 실행이 꺼진 쪽).
    func testTheClassicBranchIsTheFlagAloneAndTheLegacyBodyStays() throws {
        let src = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(src.contains("if useLegacyLayout { if DatumClassicGate.isOn { datumClassicBody } else { legacyBody } } else {"),
                      "클래식 분기가 플래그 하나로 갈리지 않는다(또는 종전 legacyBody 경로가 사라졌다)")
        XCTAssertTrue(src.contains("private var legacyBody: some View {"), "종전 클래식 본문이 없다 — 플래그를 끄면 그릴 것이 없다")
        withDatumScreen(.classic, on: false) {
            XCTAssertFalse(UIRenewal.datumClassic)
            XCTAssertEqual(DatumClassicOverride.tileOpacity, 1, "플래그가 꺼져 있는데 정지·감압 카드의 타일이 사라졌다")
        }
        guard datumRunsWithShippingDefaults else { return }
        XCTAssertTrue(UIRenewal.datumClassic, "출시 구성(Release ON)과 DEBUG 기본값이 다르다")
        XCTAssertEqual(DatumClassicOverride.tileOpacity, 0, "출시 구성에서 정지·감압 카드의 타일이 남았다")
    }

    /// 정지·감압 카드(클래식 bottomOverride)의 타일 세 곳이 모두 같은 불투명도 스위치를 거친다 — 카드 내용은 그대로.
    func testTheStopAndDecoCardsLoseOnlyTheirTileUnderTheFlag() throws {
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        let stop = try slice(main, from: "private var safetyStopFooter: some View {", to: "private var decoBottomCard: some View {")
        XCTAssertEqual(stop.components(separatedBy: ".opacity(DatumClassicOverride.tileOpacity)").count - 1, 2,
                       "안전정지 카드의 두 타일(완료·카운트다운)이 모두 스위치를 거치지 않는다")
        let deco = try slice(main, from: "private var decoBottomCard: some View {", to: "var scubaUltraDiveComputerView: some View {")
        XCTAssertEqual(deco.components(separatedBy: ".opacity(DatumClassicOverride.tileOpacity)").count - 1, 1,
                       "감압 카드의 타일이 스위치를 거치지 않는다")
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertTrue(screen.contains("static var tileOpacity: Double { DatumClassicGate.isOn ? 0 : 1 }"))   // 추가 결정 5: 위와 같은 의도적 변경
    }

    // MARK: - 세로 예산

    func testTheBandsAndDotsFitTheCanvas() {
        XCTAssertEqual(L.depthBandTop, L.topInset + L.headerHeight)
        XCTAssertLessThanOrEqual(L.dotsBottom, L.canvasHeight - L.minBottomMargin,
                                 "페이지 점의 아래끝 y \(L.dotsBottom) — 캔버스 안(여백 \(L.minBottomMargin)pt)이어야 한다")
        XCTAssertLessThanOrEqual(L.overrideBottom, L.canvasHeight - L.minBottomMargin, "정지·감압 카드 분기가 캔버스를 넘는다")
        XCTAssertGreaterThanOrEqual(L.overrideBandHeight, 77, "정지·감압 카드 자리가 종전(77pt)보다 작다 — 카드 내부 배치가 눌린다")
    }

    /// 프레임이 내용보다 작으면 SwiftUI가 위계를 조용히 평평하게 만든다(CLAUDE.md) — 밴드마다 내용 높이 ≤ 프레임.
    func testEveryBandIsTallerThanItsContent() {
        let label = lineHeight(L.labelSize, .heavy)
        XCTAssertLessThanOrEqual(label + lineHeight(L.depthValueSize, .semibold), L.depthBandHeight, "수심 밴드")
        XCTAssertLessThanOrEqual(label + lineHeight(L.instrumentValueSize, .semibold), L.instrumentBandHeight, "상승 속도 | NDL")
        XCTAssertLessThanOrEqual(label + lineHeight(L.pageValueSize, .regular), L.pageBandHeight, "사용자 3칸")
        // 가스 페이지: 위 여백 + 라벨 + 간격 + 혼합 코드 줄 + 간격 + 시작 압력 줄(뷰와 같은 gasRowSpacing).
        let s = L.gasRowSpacing
        let gas = s + label + s + lineHeight(L.gasValueSize, .semibold) + s + max(label, lineHeight(L.tankValueSize, .regular))
        XCTAssertLessThanOrEqual(gas, L.pageBandHeight, "가스 페이지 \(gas)pt")
        // 나침반: 판독 줄 + 간격 2 + 테이프 36.
        XCTAssertLessThanOrEqual(lineHeight(L.compassValueSize, .semibold) + 2 + 36, L.pageBandHeight, "나침반 페이지")
    }

    // MARK: - 시스템 시계

    func testNothingIsDrawnUnderTheSystemClock() throws {
        XCTAssertLessThanOrEqual(L.horizontalPadding + L.headerWidth, L.clockMinX - 8, "머리줄이 시계 앞 8pt 여유를 넘는다")
        XCTAssertGreaterThanOrEqual(L.depthBandTop, L.clockMaxY, "수심 밴드가 시계 행으로 올라간다")
        // 머리줄의 폴백(제목 없음: 아이콘 칸 + 최악 심박 + DECO 상태)은 어느 로케일에서도 폭 안이다 — ViewThatFits의 마지막 후보.
        let heart = try symbolWidth("heart.fill", L.heartGlyphSize) + 2 + width("188", L.heartValueSize, .semibold, mono: true) + 2
        let deco = try symbolWidth("exclamationmark.octagon.fill", L.statusSize - 1) + 2 + width("DECO", L.statusSize, .heavy, kern: 0.3) + 2
        let fallback = L.headerIconSlot + L.headerSpacing + heart + L.headerSpacing + deco
        XCTAssertLessThanOrEqual(fallback, L.headerWidth, "제목을 뺀 머리줄도 시계 앞에서 끊기지 않는다: \(fallback)")
        // 두 후보가 뷰에 있다 — 제목은 들어갈 때만.
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertTrue(screen.contains("ViewThatFits(in: .horizontal) { headerRow(showsTitle: !(showsDecoStatus || showsReadyStatus)) headerRow(showsTitle: false) }"),
                      "머리줄에 제목 없는 폴백이 없다 — 긴 제목(de 'Gerätetauchen')이 시계 밑으로 들어간다")
        // 영어·한국어는 심박과 함께 제목이 보인다(대표 로케일에서 폴백이 기본이 되지 않게).
        for loc in ["en", "ko"] {
            let title = width(try value("dive_mode.scuba", loc), L.titleSize, .semibold)
            XCTAssertLessThanOrEqual(L.headerIconSlot + L.headerSpacing + title + L.headerSpacing + heart, L.headerWidth,
                                     "\(loc): 제목과 심박이 함께 들어가지 않는다")
        }
    }

    // MARK: - 라벨 폭(14개 로케일, 축소 없음)

    func testEveryLabelFitsItsCellInEveryLocale() throws {
        for loc in locales {
            let depthRow = width(try value("label.depth", loc), L.labelSize, .heavy) + 3 + width("ft", L.depthUnitSize, .bold)
            XCTAssertLessThanOrEqual(depthRow, L.depthColumnWidth, "\(loc) 수심 라벨 줄")
            XCTAssertLessThanOrEqual(width(try value("label.ascent_rate", loc), L.labelSize, .heavy), L.ascentTextWidth,
                                     "\(loc) 상승 속도 라벨")
            let ndl = width(try value("label.ndl", loc), L.labelSize, .heavy) + 3 + (try symbolWidth("exclamationmark.triangle.fill", L.labelSize - 1))
            XCTAssertLessThanOrEqual(ndl, L.ndlTextWidth, "\(loc) NDL 라벨 + 경고 삼각형")
            let gasRow = width("EAN40", L.gasValueSize, .semibold) + 6 + width(DatumClassicScreen.gasDetailText(oxygenPercent: 40), L.gasDetailSize, .medium, mono: true)
            XCTAssertLessThanOrEqual(gasRow, L.fullTextWidth, "\(loc) 가스 줄")
            let tankRow = width(try value("label.tank_start", loc), L.labelSize, .heavy) + 6
                + width("300", L.tankValueSize, .regular, mono: true) + L.valueUnitSpacing + width("bar", L.unitSize, .semibold)
            XCTAssertLessThanOrEqual(tankRow, L.fullTextWidth, "\(loc) 시작 압력 줄")
            let compass = width(try value("label.compass", loc), L.labelSize, .heavy) + 4 + 4
                + width("359", L.compassValueSize, .semibold, mono: true) + 1 + width("°", 11, .semibold) + 4 + width("NW", 13, .semibold)
            XCTAssertLessThanOrEqual(compass, L.fullTextWidth, "\(loc) 나침반 판독 줄")
            XCTAssertLessThanOrEqual(width(try value("label.gas", loc), L.labelSize, .heavy), L.pageTextWidth, "\(loc) 시스템 GAS 라벨")
        }
        // 사용자 칸 라벨은 비로컬라이즈 코드(종전 클래식 labelFor 표).
        for code in ["TIME", "AVG", "TEMP", "MAX", "HR", "GF"] {
            XCTAssertLessThanOrEqual(width(code, L.labelSize, .heavy), L.pageTextWidth, code)
        }
    }

    /// 원인 칩은 수심 라벨을 덮는 오버레이라 잘리지 않는다 — 가장 긴 코드도 수심 열 안이어야 보조 칸을 침범하지 않는다.
    func testTheCauseChipFitsTheDepthColumn() throws {
        let codes = [AlarmCauseChipPolicy.sensorDelayCode, AlarmCauseChipPolicy.sensorLostCode, SafetyStopIncompleteCue.v5ChipCode,
                     "CEILING ↓", "40M AUFSTEIGEN↑", "131FT AUFSTEIGEN↑"]
        for code in codes {
            let chip = width(code, 9, .heavy, kern: 0.2) + 10 + (code.count <= 12 ? 12 : 0)
            XCTAssertLessThanOrEqual(chip, L.depthColumnWidth, "\(code) 칩 \(chip)pt")
        }
    }

    // MARK: - 값 폭(최악 값, 한 단계 내림까지 포함해 칸 안)

    func testWorstValuesFitAtTheChosenSize() throws {
        // 수심 — 60pt가 안 되면 50pt로. 두 크기 모두에서 최악 값이 열 안.
        for depth in ["18.5", "88.8", "99.9", "18,5", "131", "328"] {
            let size = L.depthValueSize(for: depth)
            print("DATUM-CLASSIC depth '\(depth)' @60 = \(width(depth, 60, .semibold, mono: true))pt, @50 = \(width(depth, 50, .semibold, mono: true))pt, column \(L.depthColumnWidth)")
            XCTAssertLessThanOrEqual(width(depth, size, .semibold, mono: true), L.depthColumnWidth, "수심 \(depth) @\(size)")
        }
        XCTAssertEqual(L.depthValueSize(for: "18.5"), L.depthValueSize, "평상 수심이 60pt가 아니다 — 가장 중요한 숫자가 작아졌다")

        func check(_ value: String, unit: String?, base: CGFloat, reduced: CGFloat = L.reducedValueSize,
                   weight: UIFont.Weight, budget: CGFloat,
                   leading: @escaping (CGFloat) -> CGFloat = { _ in 0 }, _ what: String) {
            let size = L.valueSize(value, unit: unit, base: base, reduced: reduced, weight: weight, textWidth: budget, leading: leading)
            let row = L.valueRowWidth(value, unit: unit, size: size, weight: weight, leading: leading)
            XCTAssertLessThanOrEqual(row, budget, "\(what) '\(value)' @\(size): \(row) > \(budget)")
        }
        let sideValues: [(String, String?)] = [("1:05:23", nil), ("99:59", nil), ("88.8", "m"), ("288", "ft"), ("104", "°F"),
                                               ("-2", "°C"), ("188", "bpm"), ("70/85", nil), ("--", "bpm")]
        for (v, u) in sideValues {
            check(v, unit: u, base: L.pageValueSize, reduced: L.pageReducedValueSize, weight: .regular, budget: L.pageTextWidth, "사용자 칸")
        }
        // 상승 속도(종전 클래식과 같은 소수 1자리 표기 — classicAscentValueText) + 화살표 + 단위.
        let arrow: (CGFloat) -> CGFloat = { L.arrowSlot(forValueSize: $0) }
        for (v, u) in [("188.8", "ft/min"), ("88.8", "m/min"), ("12.3", "m/min"), ("--", "m/min")] {
            check(v, unit: u, base: L.instrumentValueSize, weight: .semibold, budget: L.ascentTextWidth, leading: arrow, "상승 속도")
        }
        // NDL은 한 크기 — 최악 '99'·'--'·'∞' + 'min'.
        for v in ["99", "--", "∞"] {
            XCTAssertLessThanOrEqual(L.valueRowWidth(v, unit: "min", size: L.instrumentValueSize, weight: .semibold), L.ndlTextWidth, "NDL \(v)")
        }
        // 시스템 칸.
        for v in ["100%", "EAN40", "AIR", "70/85"] {
            check(v, unit: nil, base: L.pageValueSize, reduced: L.pageReducedValueSize, weight: .regular, budget: L.pageTextWidth, "시스템 칸")
        }
    }

    // MARK: - 값의 출처와 색

    /// 판독은 종전 클래식과 같은 접근자에서 온다(무효 상태 '--' 계약 공유), 사용자 테마·색은 읽지 않는다.
    func testTheDatumBodyReadsTheSameAccessorsAndNoUserColours() throws {
        let src = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(src, from: "private var datumClassicBody: some View {", to: "private var legacyBody: some View {")
        for required in ["ascentText: classicAscentValueText", "ascentSymbol: classicAscentSymbol", "ndlText: classicNdlText",
                         "ndlA11yValue: classicNdlA11yValue", "ndlColor: v5ReferenceNdlColor", "ndlWarningSymbol: v5NdlWarningSymbol",
                         "depthColor: v5DepthAlarmColor", "depthFlashing: alarmFlashing",
                         "showsDecoStatus: decoRequired && isDiving", "showsReadyStatus: isReadyMode && !isDiving",
                         "alarmCauseCode: alarmCauseCode", "bottomOverride: bottomOverride",
                         "label: labelFor(field)", "value: valueFor(field)", "unit: unitFor(field)"] {
            XCTAssertTrue(body.contains(required), "Datum 클래식이 종전 접근자를 쓰지 않는다: \(required)")
        }
        // 2.2 오너 추가 결정 5: MAX 링의 색만은 사용자 설정(displayConfig.maxRingColor)이다 — 링 인자로 한 번. 그 밖의 사용자 색은 여전히 금지.
        for forbidden in ["accentColor", "displayConfig.depthColor", "accent,", "colorFor(", "brandCyan"] {
            XCTAssertFalse(body.contains(forbidden), "Datum 클래식이 사용자 색/종전 액센트를 읽는다: \(forbidden)")
        }
        XCTAssertEqual(body.components(separatedBy: "maxRingColor").count - 1, 1, "사용자 링 색은 MAX 링 인자 한 곳에서만 읽는다: \(body)")
        XCTAssertTrue(body.contains("color: displayConfig.maxRingColor,"), "MAX 링이 사용자 링 색을 받지 않는다")
    }

    /// 상태색이 값까지 닿는다 — 뷰의 각 판독 요소가 자기 상태색 입력으로 칠해지고(다른 색을 한 번 더 칠하지 않는다),
    ///   호출부는 그 입력을 기존 술어에서 넘긴다. 리뷰(2026-09-28)가 NDL·상승 속도 값을 `.white`로, Ready 위험 줄을 주의색으로
    ///   바꾼 변이가 기존 테스트 41건을 모두 통과하는 것을 보였다 — 이 테스트가 그 축을 닫는다.
    func testEveryStateColourReachesItsValue() throws {
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        let chains: [(anchor: String, colour: String)] = [
            ("Text(depthText)", ".foregroundColor(depthColor)"),
            ("Text(ndlText)", ".foregroundColor(ndlColor)"),
            ("if let warn = ndlWarningSymbol { Image(systemName: warn)", ".foregroundColor(ndlColor)"),
            ("Text(ascentText)", ".foregroundColor(ascentValueColor)"),
            ("if let sym = ascentSymbol { Image(systemName: sym)", ".foregroundColor(ascentArrowColor)"),
            ("Text(batteryText)", ".foregroundColor(batteryValueColor)"),
        ]
        for (anchor, colour) in chains {
            let chain = try modifierChain(screen, after: anchor)
            XCTAssertTrue(chain.contains(colour), "\(anchor)이 상태색 입력으로 칠해지지 않는다(\(colour) 없음): \(chain)")
            XCTAssertEqual(chain.components(separatedBy: ".foregroundColor(").count - 1, 1, "\(anchor)에 색이 두 번 칠해진다: \(chain)")
        }
        // 원인 칩은 호출부의 칩 색을, DECO 상태는 위험색을 받는다(상태 술어 showsDecoStatus 뒤). 상태 글자는 넘겨받은 색 하나로 칠한다.
        XCTAssertTrue(screen.contains("V5AlarmCauseChip(code: code, icon: alarmCauseIcon, color: alarmCauseColor)"), "원인 칩이 칩 색 입력을 받지 않는다")
        XCTAssertTrue(screen.contains("if showsDecoStatus { statusText(\"DECO\", color: DatumWatchPalette.critical, icon: \"exclamationmark.octagon.fill\") }"),
                      "DECO 상태가 위험색이 아니다")
        let status = try slice(screen, from: "private func statusText(_ code: String, color: Color, icon: String?) -> some View {",
                               to: "private var depthBand: some View {")
        XCTAssertTrue(status.contains(".foregroundColor(color)"), "상태 글자(DECO/READY)가 넘겨받은 상태색으로 칠해지지 않는다: \(status)")
        XCTAssertEqual(status.components(separatedBy: ".foregroundColor(").count - 1, 1, "상태 글자에 다른 색이 칠해진다")

        // 호출부 — 각 입력이 기존 술어에서 온다(값은 흰색, 상태일 때만 상태색).
        let main = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(main, from: "private var datumClassicBody: some View {", to: "private var legacyBody: some View {")
        for wiring in ["depthColor: v5DepthAlarmColor", "depthFlashing: alarmFlashing",
                       "ndlColor: v5ReferenceNdlColor", "ndlWarningSymbol: v5NdlWarningSymbol", "ndlBlinking: ndlBlinking",
                       "ascentValueColor: classicAscentColor(normal: .white)",
                       "ascentArrowColor: classicAscentColor(normal: DatumWatchPalette.unit)",
                       "alarmCauseIcon: alarmCauseIcon", "alarmCauseColor: alarmCauseColor",
                       "batteryValueColor: batteryLevel >= 0.20 ? .white : batteryColor"] {
            XCTAssertTrue(body.contains(wiring), "Datum 클래식의 상태색 입력이 기존 술어가 아니다: \(wiring)")
        }
        // 상승 속도 색은 종전 클래식과 같은 함수다 — Datum이 제 문턱을 따로 두지 않는다.
        XCTAssertTrue(main.contains("private func classicAscentColor(normal: Color) -> Color {"))
    }

    /// NDL 깜빡임의 최저점에서도 NDL이 가질 수 있는 모든 색이 검정 위 3:1 이상이다(CLAUDE.md 'Alarm flashing never dims a value
    ///   below readable'). 최저 불투명도 0.6이면 위험색이 2.84:1로 떨어진다 — Datum은 보드 펄스와 같은 0.72다. 플래그를 끈 종전
    ///   경로의 0.6은 그대로 둔다(ClassicLayoutParityWiringTests가 고정한다 — 꺼지면 오늘 그대로).
    func testTheNdlBlinkTroughStaysReadable() throws {
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        let chain = try modifierChain(screen, after: "Text(ndlText)")
        XCTAssertTrue(chain.contains(".opacity(ndlBlinking ? L.blinkTroughOpacity : 1.0)"), "NDL 깜빡임이 최저점 상수를 거치지 않는다: \(chain)")
        XCTAssertEqual(screen.components(separatedBy: ".opacity(ndlBlinking").count - 1, 1, "깜빡임이 두 곳에 있다")
        let palette: [(String, Color)] = [("critical", DatumWatchPalette.critical), ("caution", DatumWatchPalette.caution),
                                          ("board green", DiveColors.v5ReferenceGreen), ("white", .white)]
        for (name, colour) in palette {
            let trough = contrastOnBlack(rgb(colour), alpha: L.blinkTroughOpacity)
            XCTAssertGreaterThanOrEqual(trough, 3.0, "\(name): 깜빡임 최저점 대비 \(trough):1")
        }
        // 전제 확인 — 이 대비 모델에서 종전 0.6은 위험색을 3:1 아래로 떨어뜨린다(모델이 너무 관대하면 이 줄이 먼저 실패한다).
        XCTAssertLessThan(contrastOnBlack(rgb(DatumWatchPalette.critical), alpha: 0.6), 3.0)
    }

    /// 수심 숫자는 다른 모든 수심 페이지처럼 경보 수준에 반응한다(2.2 최종 통합, 플래그 뒤) — 색은 보드와 같은 입력
    ///   (v5DepthAlarmColor: alarmLevelRaw 2 빨강 · 1 주황 · 0 흰색), 깜빡임은 alarmFlashing에서 보드와 같은 펄스
    ///   0.86 ± 0.14(1.6 Hz, 최저 0.72 — 위험색 3.71:1). 종전 Datum 클래식은 무효 상태에서만 경보색을 썼고 깜빡이지 않았다
    ///   (상단 배너만 경보를 알렸다). 플래그를 끈 종전 클래식(classicDepthColor)은 ClassicLayoutParityWiringTests가 그대로 고정한다.
    func testTheDepthNumeralReactsToTheAlarmLevelLikeEveryDepthPage() throws {
        let main = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(main, from: "private var datumClassicBody: some View {", to: "private var legacyBody: some View {")
        XCTAssertTrue(body.contains("depthColor: v5DepthAlarmColor, depthFlashing: alarmFlashing,"),
                      "Datum 클래식 수심 숫자가 경보 수준(색·깜빡임)을 받지 않는다")
        XCTAssertFalse(body.contains("depthColor: depthDerivedValuesUnavailable"), "수심 색이 다시 무효 상태에서만 경보색이다")
        // 색 입력은 보드 페이지와 같은 함수 — 2 위험 · 1 경고 · 나머지 흰색.
        let alarmColour = try slice(main, from: "private var v5DepthAlarmColor: Color {", to: "private func v5ReferenceMetric(")
        XCTAssertTrue(alarmColour.contains("switch alarmLevelRaw { case 2: return DiveColors.v5AccentRed case 1: return DiveColors.v5AccentOrange default: return .white }"),
                      "v5DepthAlarmColor의 경보 수준 대응이 바뀌었다: \(alarmColour)")
        // 뷰 — 수심 숫자에 상태색 하나와 경보 펄스 하나.
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        let chain = try modifierChain(screen, after: "Text(depthText)")
        XCTAssertTrue(chain.contains(".foregroundColor(depthColor)"), "수심 숫자가 상태색 입력으로 칠해지지 않는다: \(chain)")
        XCTAssertTrue(chain.contains(".modifier(DatumAlarmPulse(active: depthFlashing))"), "수심 숫자에 경보 펄스가 없다: \(chain)")
        XCTAssertEqual(screen.components(separatedBy: "DatumAlarmPulse(active:").count - 1, 1, "경보 펄스가 수심 숫자 밖에도 있다")
        let pulse = try XCTUnwrap(screen.components(separatedBy: "struct DatumAlarmPulse: ViewModifier {").dropFirst().first, "DatumAlarmPulse 없음")
        XCTAssertTrue(pulse.contains("if active { TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in content.opacity(DatumClassicLayout.alarmPulseOpacity(at: context.date.timeIntervalSinceReferenceDate)) } } else { content }"),
                      "경보 펄스가 깜빡일 때만 공용 펄스 함수를 쓰지 않는다: \(pulse)")
        // 펄스 값 — 보드 식(0.86 + sin(t·2π·1.6)·0.14)과 같은 상수이고, 한 주기를 표본으로 재면 0.72–1.0.
        XCTAssertTrue(main.contains("let phase = 0.86 + sin(t * 2 * .pi * 1.6) * 0.14"), "보드 펄스 식이 바뀌었다 — Datum 상수와 다시 맞춘다")
        XCTAssertEqual(L.alarmPulseMid, 0.86); XCTAssertEqual(L.alarmPulseAmplitude, 0.14); XCTAssertEqual(L.alarmPulseHz, 1.6)
        let samples = (0..<2000).map { L.alarmPulseOpacity(at: Double($0) / 2000.0 / L.alarmPulseHz) }
        let lo = try XCTUnwrap(samples.min()), hi = try XCTUnwrap(samples.max())
        XCTAssertEqual(lo, L.blinkTroughOpacity, accuracy: 0.001, "펄스 최저점이 0.72가 아니다")
        XCTAssertEqual(hi, 1.0, accuracy: 0.001, "펄스 최고점이 1.0이 아니다")
        for (name, colour) in [("critical", DiveColors.v5AccentRed), ("caution", DiveColors.v5AccentOrange), ("white", Color.white)] {
            let trough = contrastOnBlack(rgb(colour), alpha: lo)
            XCTAssertGreaterThanOrEqual(trough, 3.0, "\(name): 수심 경보 펄스 최저점 대비 \(trough):1")
        }
    }

    /// Datum 표면에는 SF Rounded·조용한 축소·채운 타일이 없다(P08·P09·P04).
    func testDatumSurfacesUseTheDefaultFaceAndNoTiles() throws {
        for file in ["DatumClassicScreen.swift", "DatumReadyOverlay.swift", "DatumWatchPalette.swift", "DatumTopBanner.swift"] {
            let s = compact(try source("watch Watch App/Components/Datum/\(file)"))
            XCTAssertFalse(s.contains("design: .rounded"), "\(file): SF Rounded")
            XCTAssertFalse(s.contains(".minimumScaleFactor("), "\(file): 조용한 축소 — 폭은 구조(한 단계 내림·ViewThatFits)로 맞춘다")
            XCTAssertFalse(s.contains("RoundedRectangle("), "\(file): 채운 타일")
            XCTAssertFalse(s.contains(".shadow("), "\(file): 그림자")
        }
        let classic = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertFalse(classic.contains(".background("), "클래식 계기에 바탕이 있다 — 워터락 아래 표면은 검정과 헤어라인뿐")
    }
}
