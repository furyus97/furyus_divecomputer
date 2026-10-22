//
//  OxygenExposureDisplayTests.swift
//  watch Watch AppTests
//
//  v2.2 (lane B) — 가스·탱크 페이지(크라운 4)의 CNS·OTU 칸 기하와 폭.
//
//  계기 텍스트는 줄바꿈·말줄임·8pt 미만 축소가 모두 금지다(오너 상시 규칙). 칸이 좁아(45pt) 값은 축소를 허용하지 않고
//  `fixedSize`로 그린다 — 그래서 폭을 여기서 워치 런타임 폰트로 잰다(em 근사 금지 — FreediveCompactLabelTests의 교훈).
//  라벨 CNS/OTU·단위 %/24h는 START·EST·GAS와 같은 비로컬라이즈 다이브 약어라 로케일마다 재지 않는다.
//  VoiceOver 문장(a11y.cns_exposure / a11y.otu_24h)은 14개 로케일에 있다(CnsAlarmTests).
//
//  기하는 205×251pt 캔버스 좌표다. 시스템 시계 글자 아래, 판독부 라벨 줄(x ≤ 148) 오른쪽,
//  밴드 헤어라인(y 101) 위, 울트라 우상단 곡면(반경 = 화면폭 × 0.284) 안쪽.
//
//  2.2 (2026-09-28, 스토어 캡처 중 발견): 시계 검사는 `topY > 28`이었다 — 문서의 시계 자리(y 8~28)를 그대로 믿은 조건이라,
//  y 30에서 시작한 CNS 라벨이 실제 시계 글자(울트라 1·2 화면 y 33.5, 울트라 3·4 34.5까지)에 1pt 겹쳐 그려지는 동안 통과했다.
//  이제 시계는 캡처 실측(WatchSystemClockZone)이고, 비교하는 쪽도 칸의 위끝이 아니라 **첫 줄의 잉크 윗끝**이다 — 워치 런타임
//  UIFont 메트릭(ascender)과 CoreText 글리프 경계로 계산하고, 캡처 고정값과 대조한다. 두 화면(배율 1 · 1.0239) 모두에서 잰다.
//

import XCTest
import UIKit
import CoreText
@testable import watch_Watch_App

final class OxygenExposureDisplayTests: XCTestCase {

    private func width(_ s: String, _ font: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    // MARK: - 줄 조판 모형(워치 런타임 메트릭)

    /// 글자열의 잉크가 기준선 위로 올라가는 양과 아래로 내려가는 양(pt) — CoreText 글리프 경계(위가 +y).
    private func ink(_ s: String, _ font: UIFont) throws -> (above: CGFloat, below: CGFloat) {
        let ct = font as CTFont
        var chars = Array(s.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(ct, &chars, &glyphs, chars.count), "'\(s)': 글리프 없음")
        var rects = [CGRect](repeating: .zero, count: glyphs.count)
        CTFontGetBoundingRectsForGlyphs(ct, .default, glyphs, &rects, glyphs.count)
        let above = try XCTUnwrap(rects.map(\.maxY).max())
        let below = try XCTUnwrap(rects.map(\.minY).min())
        return (above, max(0, -below))
    }

    /// 모델 범위 초과 표시(8pt bold 심볼)의 상자 — 기준선 위·아래(pt). 잉크가 아니라 **상자**라 보수적이다(잉크 ⊆ 상자).
    private func markerBox() throws -> (above: CGFloat, below: CGFloat) {
        let cfg = UIImage.SymbolConfiguration(pointSize: V5OxygenColumn.modelRangeMarkerSize, weight: .bold)
        let symbol = try XCTUnwrap(UIImage(systemName: V5OxygenColumn.modelRangeMarkerSymbol, withConfiguration: cfg),
                                   "심볼이 이 OS에 없다")
        let baseline = try XCTUnwrap(symbol.baselineOffsetFromBottom, "심볼에 기준선이 없다 — firstTextBaseline 정렬 모형이 맞지 않는다")
        return (symbol.size.height - baseline, baseline)
    }

    /// v5O2Cell 한 칸의 세로 조판(칸 위끝 기준, pt). 라벨 줄은 HStack(firstTextBaseline) — 라벨(heavy)·단위(medium)·[표시]의
    ///   기준선을 맞추고 줄 높이는 셋의 위·아래 중 큰 쪽이다. 값 줄은 라벨 줄 아래 `labelValueSpacing`(음수면 빈 줄상자끼리 겹침).
    private struct CellLayout {
        var labelInkTop: CGFloat        // 라벨 줄 잉크 윗끝(표시가 붙으면 그 상자 윗끝까지)
        var labelInkBottom: CGFloat     // 라벨 줄 잉크 아랫끝(표시가 붙으면 그 상자 아랫끝까지)
        var valueInkTop: CGFloat        // 값(숫자) 잉크 윗끝
        var valueInkBottom: CGFloat     // 값(숫자) 잉크 아랫끝
        var contentHeight: CGFloat      // 라벨 줄 + 간격 + 값 줄 — 칸 프레임이 이보다 작으면 안 된다
    }

    private func cellLayout(label: String, unit: String, marker: Bool) throws -> CellLayout {
        let c = V5OxygenColumn.self
        let heavy = UIFont.systemFont(ofSize: c.labelSize, weight: .heavy)
        let medium = UIFont.systemFont(ofSize: c.labelSize, weight: .medium)
        let value = UIFont.monospacedDigitSystemFont(ofSize: c.valueSize, weight: .regular)
        let box: (above: CGFloat, below: CGFloat) = marker ? try markerBox() : (0, 0)
        let ascent = max(heavy.ascender, medium.ascender, box.above)
        let descent = max(-heavy.descender, -medium.descender, box.below)
        let labelInk = try ink(label, heavy)
        let unitInk = try ink(unit, medium)
        let digits = try ink("0123456789", value)
        // 줄 높이는 lineHeight(행간 포함)와 ascender − descender 중 큰 쪽 — 행간이 있어도 내용 높이를 작게 잡지 않는다.
        let labelLine = max(ascent + descent, heavy.lineHeight, medium.lineHeight)
        let valueLine = max(value.ascender - value.descender, value.lineHeight)
        let valueTop = labelLine + c.labelValueSpacing
        return CellLayout(
            labelInkTop: ascent - max(labelInk.above, unitInk.above, box.above),
            labelInkBottom: ascent + max(labelInk.below, unitInk.below, box.below),
            valueInkTop: valueTop + value.ascender - digits.above,
            valueInkBottom: valueTop + value.ascender + digits.below,
            contentHeight: valueTop + valueLine)
    }

    func testLabelsAndUnitsFitTheColumnWithoutShrinking() {
        let heavy = UIFont.systemFont(ofSize: V5OxygenColumn.labelSize, weight: .heavy)
        let medium = UIFont.systemFont(ofSize: V5OxygenColumn.labelSize, weight: .medium)
        let budget = V5OxygenColumn.width - V5OxygenColumn.leadingPadding
        for (label, unit) in [(V5OxygenColumn.cnsLabel, "%"), (V5OxygenColumn.otuLabel, V5OxygenColumn.otuUnit)] {
            let w = width(label, heavy) + V5OxygenColumn.labelUnitSpacing + width(unit, medium)
            XCTAssertLessThanOrEqual(w, budget, "'\(label) \(unit)' \(w)pt > \(budget)pt — 칸 밖으로 넘친다")
        }
        XCTAssertGreaterThanOrEqual(V5OxygenColumn.labelSize, 8, "8pt 미만은 마스크 너머로 읽히지 않는다")
    }

    /// 값은 3자리에서 포화한다(OxygenExposureDisplay.saturationValue) — 가장 넓은 값('888'·'999'·'--')이 들어가야 한다.
    func testTheWidestValuesFitTheColumnWithoutShrinking() {
        let font = UIFont.monospacedDigitSystemFont(ofSize: V5OxygenColumn.valueSize, weight: .regular)
        let budget = V5OxygenColumn.width - V5OxygenColumn.leadingPadding
        XCTAssertEqual(OxygenExposureDisplay.saturationValue, 999)
        for v in ["888", "999", "100", "--", OxygenExposureDisplay.valueText(12_345)] {
            XCTAssertLessThanOrEqual(width(v, font), budget, "'\(v)' \(width(v, font))pt > \(budget)pt — 값이 칸을 넘는다")
        }
        XCTAssertLessThanOrEqual(OxygenExposureDisplay.valueText(12_345).count, 3)
        // v2.2 (cns 레인): '—'(데이터 부족)도 같은 칸에 축소 없이.
        let dash = OxygenExposureDisplay.insufficientDataText
        XCTAssertLessThanOrEqual(width(dash, font), budget, "'—' \(width(dash, font))pt > \(budget)pt")
    }

    /// v2.2 (cns 레인): 모델 범위 초과 표시(빨간 삼각형)가 CNS 라벨 줄에 붙어도 칸을 넘지 않는다 — 워치 런타임 폰트·심볼 크기로 잰다.
    func testTheModelRangeMarkerFitsTheCnsLabelLine() throws {
        let heavy = UIFont.systemFont(ofSize: V5OxygenColumn.labelSize, weight: .heavy)
        let medium = UIFont.systemFont(ofSize: V5OxygenColumn.labelSize, weight: .medium)
        let cfg = UIImage.SymbolConfiguration(pointSize: V5OxygenColumn.modelRangeMarkerSize, weight: .bold)
        let symbol = try XCTUnwrap(UIImage(systemName: V5OxygenColumn.modelRangeMarkerSymbol, withConfiguration: cfg),
                                   "심볼이 이 OS에 없다")
        let budget = V5OxygenColumn.width - V5OxygenColumn.leadingPadding
        let w = width(V5OxygenColumn.cnsLabel, heavy) + V5OxygenColumn.labelUnitSpacing + width("%", medium)
            + V5OxygenColumn.labelUnitSpacing + symbol.size.width
        XCTAssertLessThanOrEqual(w, budget, "'CNS % ⚠' \(w)pt > \(budget)pt — 표시가 칸 밖으로 넘친다")
    }

    func testTheColumnStaysClearOfTheClockTheReadoutTheRuleAndTheCorner() throws {
        let c = V5OxygenColumn.self
        // 시스템 시계 — 2.2 (2026-09-28): 종전 `topY > 28`(문서의 시계 바닥)은 겹침을 통과시켰다. 실측 시계 글자 바닥과
        //   첫 줄 잉크의 간격은 testTheCnsLineInkClearsTheMeasuredSystemClockOnBothUltraScreens가 두 화면에서 잰다.
        // 판독부 라벨 줄·알람 칩(x ≤ 148)과 겹치지 않는다
        XCTAssertGreaterThan(c.minX, 148)
        XCTAssertGreaterThan(c.ruleX, 148)
        XCTAssertLessThan(c.ruleX, c.minX)
        // 세로 헤어라인은 알람 칩 줄(y ≈ 23~37) 아래에서 시작하고 밴드 헤어라인(y 101) 전에 끝난다
        XCTAssertGreaterThan(c.ruleCenterY - c.ruleHeight / 2, 37)
        XCTAssertLessThanOrEqual(c.ruleCenterY + c.ruleHeight / 2, 101)
        XCTAssertLessThanOrEqual(c.bottomY, 101, "밴드 헤어라인을 넘는다")
        XCTAssertEqual(c.cnsCenterY + c.cellHeight / 2, c.otuCenterY - c.cellHeight / 2, accuracy: 0.01,
                       "두 칸이 겹치거나 틈이 벌어진다")
        // 우상단 곡면: 칸의 가장 높은 줄에서 보이는 오른쪽 끝
        let radius: CGFloat = 205 * 0.284
        let d = c.topY
        let inset = radius - sqrt(radius * radius - (radius - d) * (radius - d))
        XCTAssertLessThanOrEqual(c.minX + c.width, 205 - inset, "우상단 곡면이 칸 오른쪽을 가린다")
        // 칸 높이 = 라벨 줄 + 라벨·값 간격 + 값 줄이 들어가야 한다(프레임이 내용보다 작으면 위계가 조용히 뭉개진다) —
        //   CNS 칸은 모델 범위 표시가 붙은 줄까지.
        for (label, unit, marker) in [(c.cnsLabel, "%", false), (c.cnsLabel, "%", true), (c.otuLabel, c.otuUnit, false)] {
            let l = try cellLayout(label: label, unit: unit, marker: marker)
            XCTAssertLessThanOrEqual(l.contentHeight, c.cellHeight,
                                     "'\(label) \(unit)\(marker ? " ⚠" : "")' 칸 내용 \(l.contentHeight)pt > 칸 높이 \(c.cellHeight)pt")
        }
    }

    /// 2.2 (2026-09-28): 첫 줄(CNS 라벨 줄)의 **잉크 윗끝**이 실측 시계 글자 바닥보다 `WatchSystemClockZone.minimumClearance`
    ///   이상 아래다 — 울트라 1·2(205×251, 배율 1)와 울트라 3·4(211×257, 배율 1.0239) 모두, 모델 범위 표시가 붙은 줄까지.
    ///   `topY > 28`(문서의 시계 바닥)을 검사하던 종전 테스트는 CNS 라벨이 시계에 1pt 겹쳐 그려지는 동안 통과했다.
    ///   식은 캡처 고정값과 대조한다: 이 수정 뒤 울트라 1·2 캡처(en, 페이지 4)에서 CNS 라벨 줄의 첫 잉크 행(밝기 > 40)은
    ///   화면 y `capturedUltra2InkTop`에서 시작했다. 배치가 바뀌어 식이 캡처에서 0.75pt 넘게 멀어지면 실패한다 — 다시 찍어 이 값을 고친다.
    func testTheCnsLineInkClearsTheMeasuredSystemClockOnBothUltraScreens() throws {
        let c = V5OxygenColumn.self
        let plain = try cellLayout(label: c.cnsLabel, unit: "%", marker: false)
        let marked = try cellLayout(label: c.cnsLabel, unit: "%", marker: true)
        let capturedUltra2InkTop: CGFloat = 36.5
        XCTAssertEqual(c.topY + plain.labelInkTop, capturedUltra2InkTop, accuracy: 0.75,
                       "CNS 라벨 줄 잉크 윗끝의 식(\(c.topY + plain.labelInkTop))이 울트라 1·2 캡처 고정값과 다르다 — 배치가 바뀌었으면 다시 잰다")
        XCTAssertEqual(WatchSystemClockZone.measuredScreens.count, 2, "울트라 1·2와 3·4 두 화면을 모두 재야 한다")
        for screen in WatchSystemClockZone.measuredScreens {
            // 칸이 시계와 **가로로 겹친다** — 그래서 세로 간격이 이 칸의 규칙이다(겹치지 않으면 이 검사는 아무것도 지키지 않는다).
            XCTAssertLessThan(screen.screenX(canvasX: c.minX + c.leadingPadding), screen.glyphMaxX, screen.name)
            XCTAssertGreaterThan(screen.screenX(canvasX: c.minX + c.width), screen.glyphMinX, screen.name)
            for (name, layout) in [("CNS %", plain), ("CNS % ⚠", marked)] {
                let inkTop = screen.screenY(canvasY: c.topY + layout.labelInkTop)
                let clearance = inkTop - screen.glyphBottom
                print("O2-CLOCK \(screen.name) '\(name)': ink top screen \(inkTop)pt, clock bottom \(screen.glyphBottom)pt, clearance \(clearance)pt")
                XCTAssertGreaterThanOrEqual(clearance, WatchSystemClockZone.minimumClearance,
                                            "\(screen.name) '\(name)': 첫 줄 잉크 윗끝(화면 y \(inkTop))이 시계 글자 바닥(\(screen.glyphBottom))에서 \(clearance)pt — 시스템 시계 밑에 그린다")
            }
        }
    }

    /// 2.2 (2026-09-28): 라벨·값 간격을 좁혀도(음수 간격) 두 줄의 **잉크**는 떨어져 있고, 라벨은 자기 값에 묶여 읽힌다 —
    ///   한 칸 안(라벨 잉크 아래 → 값 숫자 위)이 칸 사이(CNS 값 아래 → OTU 라벨 위)보다 좁다.
    func testTheLabelAndValueInkStayApartAndReadAsOnePair() throws {
        let c = V5OxygenColumn.self
        let cns = try cellLayout(label: c.cnsLabel, unit: "%", marker: false)
        let cnsMarked = try cellLayout(label: c.cnsLabel, unit: "%", marker: true)
        let otu = try cellLayout(label: c.otuLabel, unit: c.otuUnit, marker: false)
        for (name, l) in [("CNS %", cns), ("CNS % ⚠", cnsMarked), ("OTU 24h", otu)] {
            let gap = l.valueInkTop - l.labelInkBottom
            print("O2-CLOCK '\(name)': label ink bottom \(l.labelInkBottom), value ink top \(l.valueInkTop), gap \(gap)pt; content \(l.contentHeight)pt / cell \(c.cellHeight)pt")
            XCTAssertGreaterThanOrEqual(gap, 3, "'\(name)': 라벨과 값 숫자 사이가 \(gap)pt — 음수 간격이 두 줄의 글자를 붙였다")
        }
        let within = cns.valueInkTop - cns.labelInkBottom
        let between = (c.cellHeight + otu.labelInkTop) - cns.valueInkBottom
        print("O2-CLOCK within a cell \(within)pt, between cells \(between)pt")
        XCTAssertLessThan(within, between, "한 칸 안(\(within)pt)이 칸 사이(\(between)pt)보다 넓다 — CNS 값이 OTU 라벨에 붙어 읽힌다")
    }

    /// 뷰가 위 기하를 **실제로** 쓴다 — 칸 VStack의 간격, 두 칸의 프레임·위치(주석을 걷어 낸 소스).
    func testTheCellsAreDrawnWithTheMeasuredGeometry() throws {
        let url = repoRoot().appendingPathComponent("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        let page = compact(try String(contentsOf: url, encoding: .utf8))
        let cellStart = try XCTUnwrap(page.range(of: "fileprivate func v5O2Cell("))
        let cellEnd = try XCTUnwrap(page.range(of: "fileprivate func v5RefHLine(", range: cellStart.upperBound..<page.endIndex))
        let cell = page[cellStart.upperBound..<cellEnd.lowerBound]
        XCTAssertTrue(cell.contains("VStack(alignment: .leading, spacing: V5OxygenColumn.labelValueSpacing) {"),
                      "칸의 라벨·값 간격이 V5OxygenColumn.labelValueSpacing이 아니다 — 테스트가 잰 조판과 다르게 그린다")
        for centre in ["cnsCenterY", "otuCenterY"] {
            let placed = ".frame(width: V5OxygenColumn.width, height: V5OxygenColumn.cellHeight) .position(x: V5OxygenColumn.centerX, y: V5OxygenColumn.\(centre))"
            XCTAssertEqual(page.components(separatedBy: placed).count - 1, 1, "\(centre) 칸이 V5OxygenColumn의 높이·위치로 그려지지 않는다")
        }
        XCTAssertEqual(V5OxygenColumn.cnsCenterY - V5OxygenColumn.cellHeight / 2, V5OxygenColumn.topY, accuracy: 0.001)
        XCTAssertEqual(V5OxygenColumn.otuCenterY + V5OxygenColumn.cellHeight / 2, V5OxygenColumn.bottomY, accuracy: 0.001)
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    /// 주석 줄을 버리고 공백을 한 칸으로 접는다(다른 계약 테스트와 같은 관용 — 주석이 인용한 코드에 속지 않게).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
