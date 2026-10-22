//
//  DatumClassicFillTests.swift
//  watch Watch AppTests
//
//  2.2 오너 추가 결정 5(2026-09-28) — Datum 클래식(워치 미니멀, `DatumClassicGate` → `UIRenewal.datumClassic` 뒤 — 2.2 on/final Release ON)의 두 가지:
//
//   1. **MAX 링은 종전 그대로다.** 첫 재도안은 링을 'MAX 18.5 m' 숫자 칸으로 바꿔 오른쪽이 비었다. 이제 종전 클래식의 MaxDepthRing을
//      그대로 쓴다 — 같은 68pt, 같은 화면 자리(오른쪽 끝에서 4pt, 종전 90pt 수심 구역의 세로 가운데), 사용자 설정의 표시 항목과 링 색,
//      같은 진행률·VoiceOver. 종전 호출(legacyBody.depthSection)과 Datum 호출의 인자를 **문자열로 대조**하므로 한쪽만 바뀌면 실패한다.
//   2. **아래 줄은 페이지 점 바로 위까지 채운다.** 첫 재도안은 페이지 밴드(64pt)가 점을 y 236..241에 두고 칸 내용을 위에 붙여, 값
//      아래와 점 위에 빈 띠가 남았다(종전 클래식의 하단 카드는 y 167..237, 점은 y 241..246). 여기서 잰다: 점이 종전과 같은 자리,
//      밴드 아래끝이 종전 카드 아래끝과 같다, 캔버스(251pt, 점 포함) 안이다(ClassicLayoutGeometryTests의 Datum 짝), 칸 내용이 밴드 세로
//      가운데라 위아래 빈 높이가 종전 타일 안의 빈 높이보다 크지 않다, 205×251(울트라 1·2)과 211×257(울트라 3) 두 화면 모두.
//   3. **Ready도 같은 빈 띠가 있었다** — 첫 점검표는 판 전체를 위에 붙여 정상 상태에서 아래 약 40pt가 비었다(종전 Ready는 화면 전체를
//      쓰고 취소가 바닥에 있다). 이제 시작 블록·취소·자동 해제가 캔버스 바닥에 붙는다. 프리다이빙 페이지는 Datum이 심박 색만 바꾸므로
//      빈 띠 차이가 없다(캡처 쌍의 차이 영역이 심박 칸 하나뿐 — 보고서).
//      단 바닥 블록은 **왼쪽 정렬**이라 디스플레이 둥근 모서리를 비켜야 한다(DatumReadyLayout.bottomCornerLift) — 바닥에 바로 붙인 첫
//      수정은 실오버레이 캡처에서 '대기 자동 해제'의 첫 글자가 모서리 밖이었다(시뮬레이터 기기 마스크 밖 194 px). 종전 Ready의 취소는
//      가운데라 모서리에 닿지 않는다.
//
//  2.2 리뷰(2026-09-28)로 의도적으로 바꾼 것:
//   · Ready 모서리 검사가 두 화면을 본다(205 울트라 1·2 — 글자 x 10, 곡선이 23.25pt를 요구 · 211 울트라 3 — x 13, 21pt). 첫 판은 211만
//     쟀고, 글리프 높이를 캡처 상수(띄움 0에서 3.5pt — '설명되지 않는 호스트 오프셋')로 박아 두었다. 그 오프셋은 판이 오버레이 틀 높이에
//     놓여 생긴 것이었다(DiveMainView의 틀이 화면보다 약 5.5pt 길다). 이제 판은 물리 화면 높이에 놓이고(DatumReadyOverlay.screenHeight),
//     글리프 높이는 bottomInset과 워치 글꼴로 계산한 식이며, 울트라 3 실오버레이 캡처(띄움 16에서 24.5pt)가 식과 맞는지 확인한다.
//   · testTheBottomBandReachesTheDotsLikeTheLegacyCards의 화면별 루프는 `sc.h − L.dotsBottom ≤ sc.h − lg.dotsBottom`이라 바로 위의 동등
//     단언과 대수적으로 같았다(화면을 보지 않았다). 화면마다 달라지는 것 — 캔버스 원점과 그 화면의 모서리 곡선 — 으로 바꿨다.
//
//  watchOS: test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다. 소스 계약은 주석을 뺀 compact 소스에서.
//

import XCTest
import SwiftUI
import UIKit
import CoreText
#if os(watchOS)
import WatchKit
#endif
@testable import watch_Watch_App

final class DatumClassicFillTests: XCTestCase {

    private typealias L = DatumClassicLayout

    /// 두 화면 — 문서의 울트라 49mm(205×251)와 울트라 3(211×257). Datum 캔버스는 확대하지 않고 가로 가운데, 세로 위에 붙는다.
    private let screens: [(w: CGFloat, h: CGFloat)] = [(205, 251), (211, 257)]
    /// 시스템 시계 아래끝 — 문서 y 28과 울트라 3 캡처 실측 y 33.5 중 큰 값.
    private let clockBottom: CGFloat = 33.5

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝 ` //`)을 지우고 공백을 하나로 접는다.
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
    private func number(after prefix: String, in s: String) throws -> CGFloat {
        let r = try XCTUnwrap(s.range(of: prefix), "앵커 없음: \(prefix)")
        let digits = s[r.upperBound...].prefix { $0.isNumber || $0 == "." }
        return CGFloat(try XCTUnwrap(Double(digits), "숫자 없음: \(prefix)"))
    }
    private func lineHeight(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = false) -> CGFloat {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let d = base.fontDescriptor.withDesign(.rounded) else { return base.lineHeight }
        return UIFont(descriptor: d, size: size).lineHeight
    }

    /// 종전 클래식(legacyBody)의 고정 높이 — 소스의 숫자를 읽는다(ClassicLayoutGeometryTests와 같은 앵커).
    private struct Legacy { let top, header, depth, gap1, ascent, gap2, cards, dotsGap, dot: CGFloat
        var depthTop: CGFloat { top + header }
        var cardsBottom: CGFloat { top + header + depth + gap1 + ascent + gap2 + cards }
        var dotsTop: CGFloat { cardsBottom + dotsGap }
        var dotsBottom: CGFloat { dotsTop + dot }
    }
    private func legacy() throws -> Legacy {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(s, from: "private var legacyBody: some View {", to: ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }")
        let depth = try number(after: "depthSection.frame(height: ", in: body)
        let ascent = try number(after: "ascentRateCard .padding(.horizontal, hPad) .frame(height: ", in: body)
        return Legacy(top: try number(after: "Color.clear.frame(height: ", in: body),
                      header: try number(after: "headerSection.frame(height: ", in: body),
                      depth: depth,
                      gap1: try number(after: "depthSection.frame(height: \(Int(depth))) Spacer().frame(height: ", in: body),
                      ascent: ascent,
                      gap2: try number(after: ".frame(height: \(Int(ascent))) Spacer().frame(height: ", in: body),
                      cards: try number(after: "bottomCardContent .padding(.horizontal, hPad) .frame(height: ", in: body),
                      dotsGap: try number(after: ".padding(.top, ", in: try slice(body, from: "ForEach(0..<activePageCount", to: ".accessibilityHidden(true)")),
                      dot: try number(after: ": 5, height: ", in: body))
    }

    // MARK: - 1. MAX 링

    /// Datum 링의 인자는 종전 링 호출과 같은 식이다 — 표시 항목 · 값 · 진행률 · 링 색 · VoiceOver 라벨/값.
    func testTheRingArgumentsAreTheLegacyRingArguments() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let legacyRing = try slice(s, from: "MaxDepthRing( ", to: " ) .frame(width: 68, height: 68)")
        func arg(_ label: String, _ text: String) throws -> String {
            let r = try XCTUnwrap(text.range(of: "\(label): "), "\(label) 인자 없음: \(text)")
            let rest = text[r.upperBound...]
            // 다음 `, 라벨:` 또는 끝까지 — 인자 식 안에는 콤마가 없다.
            let end = rest.range(of: ", ")?.lowerBound ?? rest.endIndex
            return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        }
        let legacy = (label: try arg("label", legacyRing), value: try arg("value", legacyRing),
                      progress: try arg("progress", legacyRing), color: try arg("ringColor", legacyRing))
        XCTAssertEqual(legacy.label, "labelFor(displayConfig.maxRingField)", "종전 링의 표시 항목 식이 바뀌었다 — 대조 앵커를 다시 본다")
        let datum = try slice(s, from: "ring: DatumClassicRing(", to: "a11yValue: a11yValueFor(displayConfig.maxRingField)),")
        XCTAssertEqual(try arg("label", datum), legacy.label, "Datum 링의 라벨이 종전 링과 다르다")
        XCTAssertEqual(try arg("value", datum), legacy.value, "Datum 링의 값이 종전 링과 다르다")
        XCTAssertEqual(try arg("progress", datum), legacy.progress, "Datum 링의 진행률이 종전 링과 다르다(최대 수심일 때만 maxDepth / 40)")
        XCTAssertEqual(try arg("color", datum), legacy.color, "Datum 링의 색이 종전 링(사용자 링 색)과 다르다")
        XCTAssertEqual(legacy.color, "displayConfig.maxRingColor", "종전 링이 사용자 링 색을 읽지 않는다")
        // VoiceOver도 종전 링과 같은 항목 기반 라벨·값(v1.1.7 감사 — 링을 수온으로 바꾼 사용자에게 '최대 수심'으로 읽히던 결함).
        let legacyA11y = try slice(s, from: ".frame(width: 68, height: 68) .padding(.trailing, 4)", to: "private func classicAscentColor(")
        XCTAssertTrue(legacyA11y.contains(".accessibilityLabel(Text(a11yLabelFor(displayConfig.maxRingField))) .accessibilityValue(Text(a11yValueFor(displayConfig.maxRingField)))"))
        XCTAssertTrue(datum.contains("a11yLabel: a11yLabelFor(displayConfig.maxRingField),"))
        XCTAssertTrue(s.contains("a11yValue: a11yValueFor(displayConfig.maxRingField)),"))
    }

    /// 화면은 종전 컴포넌트(MaxDepthRing)를 한 번, 종전 크기로 그린다 — 다시 그린 링·숫자 보조 칸이 없다.
    func testTheScreenDrawsTheLegacyRingComponentOnce() throws {
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertEqual(screen.components(separatedBy: "MaxDepthRing(").count - 1, 1, "MaxDepthRing이 한 번이 아니다")
        XCTAssertTrue(screen.contains("MaxDepthRing(label: ring.label, value: ring.value, progress: ring.progress, ringColor: ring.color) .accessibilityElement(children: .combine) .accessibilityLabel(Text(ring.a11yLabel)) .accessibilityValue(Text(ring.a11yValue))"),
                      "링이 넘겨받은 값·색·VoiceOver를 그대로 쓰지 않는다")
        XCTAssertTrue(screen.contains("maxRing .frame(width: L.ringDiameter, height: L.ringDiameter) .offset(x: L.ringMinX(screenWidth: screenWidth), y: L.ringMinY)"),
                      "링이 측정한 기하에 놓이지 않는다")
        XCTAssertFalse(screen.contains(".trim(from:") || screen.contains("StrokeStyle("), "Datum 화면이 링을 다시 그린다 — 종전 컴포넌트를 써야 한다")
        XCTAssertFalse(screen.contains("cellView(side"), "숫자 보조 칸이 남았다")
        // 링 크기는 종전 호출의 프레임과 같다.
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let depthSection = try slice(s, from: "private var depthSection: some View {", to: "private func classicAscentColor(")
        let legacyDiameter = try number(after: ".frame(width: ", in: try slice(depthSection, from: "MaxDepthRing(", to: ".accessibilityElement"))
        let legacyTrailing = try number(after: ".padding(.trailing, ", in: try slice(depthSection, from: ".frame(width: 68", to: ".accessibilityElement"))
        XCTAssertEqual(L.ringDiameter, legacyDiameter)
        XCTAssertEqual(L.ringTrailingInset, legacyTrailing)
    }

    /// 링의 화면 자리가 종전과 같다 — 두 화면 모두(종전 legacyBody는 화면 폭 전체, Datum 캔버스는 가운데라 원점을 더한다).
    func testTheRingSitsWhereTheLegacyRingSitsOnBothScreens() throws {
        let lg = try legacy()
        XCTAssertEqual(L.legacyDepthSectionHeight, lg.depth, "종전 수심 구역 높이가 바뀌었다 — 링의 세로 자리를 다시 맞춘다")
        XCTAssertEqual(L.depthBandTop, lg.depthTop, "Datum 수심 밴드의 위끝이 종전 수심 구역과 다르다")
        for sc in screens {
            let legacyX = sc.w - L.ringTrailingInset - L.ringDiameter
            let legacyY = lg.depthTop + (lg.depth - L.ringDiameter) / 2
            let datumX = L.canvasOriginX(screenWidth: sc.w) + L.ringMinX(screenWidth: sc.w)
            XCTAssertEqual(datumX, legacyX, accuracy: 0.01, "\(sc): 링의 화면 x가 종전과 다르다")
            XCTAssertEqual(L.ringMinY, legacyY, accuracy: 0.01, "\(sc): 링의 화면 y가 종전과 다르다")
            // 링 바깥 획(선 두께 4의 절반만큼 밖)도 화면 안이고, 시계 아래이며, 수심 열(117pt)과 겹치지 않는다.
            XCTAssertLessThanOrEqual(datumX + L.ringDiameter + 2, sc.w, "\(sc): 링이 화면 밖으로 나간다")
            XCTAssertGreaterThan(L.ringMinY - 2, clockBottom, "\(sc): 링이 시계 행으로 올라간다")
            XCTAssertLessThan(L.canvasOriginX(screenWidth: sc.w) + L.horizontalPadding + L.depthColumnWidth, datumX - 2,
                              "\(sc): 수심 열이 링 바깥 획과 겹친다")
        }
        // 링은 수심 밴드와 그 아래 헤어라인 위에서 끝난다.
        XCTAssertLessThan(L.ringMinY + L.ringDiameter + 2, L.instrumentBandTop - L.ruleBand / 2, "링이 계기 밴드 헤어라인에 닿는다")
    }

    // MARK: - 2. 아래 줄 채움

    /// 페이지 점은 종전과 같은 y 241..246, 밴드 아래끝은 종전 하단 카드 아래끝(y 237)과 같다 — 첫 재도안은 점이 y 236..241이고
    ///   밴드가 y 232에서 끝나 점 위에 빈 띠가 남았다.
    func testTheBottomBandReachesTheDotsLikeTheLegacyCards() throws {
        let lg = try legacy()
        XCTAssertEqual(L.pageBandBottom, lg.cardsBottom, "페이지 밴드 아래끝 y \(L.pageBandBottom) — 종전 하단 카드 아래끝 y \(lg.cardsBottom)와 달라 빈 띠가 생긴다")
        XCTAssertEqual(L.dotsTop, lg.dotsTop, "페이지 점 위끝이 종전과 다르다")
        XCTAssertEqual(L.dotsBottom, lg.dotsBottom, "페이지 점 아래끝이 종전과 다르다")
        XCTAssertLessThanOrEqual(L.dotsTop - L.pageBandBottom, 4, "밴드와 점 사이가 4pt보다 넓다 — 빈 띠")
        // 세로 헤어라인도 밴드 위아래 3pt 안쪽까지 — 점에서 8pt 안.
        XCTAssertLessThanOrEqual(L.dotsTop - (L.pageBandBottom - L.pageRuleInset), 8, "칸 구분선이 점 위에서 일찍 끝난다")
        // 화면마다 달라지는 것 — 캔버스 원점(가로 가운데 · 세로 위)과 그 화면의 디스플레이 모서리 곡선. 아래 줄을 점까지 내렸으니 모서리에
        //   가까워진다: 첫 칸 글자의 왼쪽 아래, 셋째 칸 글자 폭의 오른쪽 아래, 페이지 점 줄의 양 끝이 그 화면의 둥근 모서리 안이고, 점 아래에
        //   물리 화면 여백이 남는다(캔버스 식의 합 검사는 251 캔버스만 본다).
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertTrue(screen.contains("HStack(spacing: 5) { ForEach(0..<pageCount, id: \\.self) { i in Circle()"), "점 간격이 바뀌었다 — 아래 점 줄 폭 식을 다시 본다")
        let maxDots: CGFloat = 5                                            // 클래식 페이지 수의 상한(보수)
        let dotsRow = maxDots * L.dotSize + (maxDots - 1) * 5
        let content = lineHeight(L.labelSize, .heavy) + lineHeight(L.pageValueSize, .regular)
        let textBottom = L.pageBandTop + (L.pageBandHeight + content) / 2   // 칸 내용은 밴드 세로 가운데
        for sc in screens {
            let origin = L.canvasOriginX(screenWidth: sc.w)
            let textCorner = DatumTopBannerTests.displayOpaqueMinX(distanceFromEdge: sc.h - textBottom, screenWidth: sc.w)
            let textLeft = origin + L.horizontalPadding + L.cellInset
            let textRight = origin + L.canvasWidth - L.horizontalPadding - L.cellInset
            XCTAssertGreaterThanOrEqual(textLeft, textCorner, "\(sc): 첫 칸 글자의 왼쪽 아래(x \(textLeft), 아래끝 위 \(sc.h - textBottom))가 둥근 모서리 밖")
            XCTAssertLessThanOrEqual(textRight, sc.w - textCorner, "\(sc): 셋째 칸 글자 폭의 오른쪽 아래가 둥근 모서리 밖")
            let dotCorner = DatumTopBannerTests.displayOpaqueMinX(distanceFromEdge: sc.h - L.dotsBottom, screenWidth: sc.w)
            XCTAssertGreaterThanOrEqual(sc.w / 2 - dotsRow / 2, dotCorner, "\(sc): 페이지 점 줄의 왼쪽 끝이 둥근 모서리 밖")
            XCTAssertGreaterThanOrEqual(sc.h - L.dotsBottom, L.minBottomMargin, "\(sc): 점 아래 물리 화면 여백 \(sc.h - L.dotsBottom)pt")
            print("DATUM-FILL corner \(sc): text x \(textLeft) vs curve \(textCorner) at \(sc.h - textBottom)pt · dots x \(sc.w / 2 - dotsRow / 2) vs \(dotCorner) at \(sc.h - L.dotsBottom)pt")
        }
    }

    /// Datum 판의 ClassicLayoutGeometryTests — 고정 높이의 합 + 점이 251pt 캔버스 안(여백 4pt), 정지·감압 카드 분기도 안.
    func testTheHeightsStayInsideTheCanvasWithTheDots() {
        let sum = L.topInset + L.headerHeight + L.depthBandHeight + L.ruleBand + L.instrumentBandHeight + L.ruleBand
            + L.pageBandHeight + L.dotsTopGap + L.dotSize
        XCTAssertEqual(sum, L.dotsBottom, "기하 합과 점 아래끝이 다르다 — 상수가 흩어졌다")
        XCTAssertLessThanOrEqual(sum, L.canvasHeight - L.minBottomMargin, "점 아래끝 y \(sum) — 251pt 캔버스 안(여백 \(L.minBottomMargin)pt)이어야 한다")
        XCTAssertLessThanOrEqual(L.pageBandTop + L.overrideBandHeight, L.canvasHeight - L.minBottomMargin, "정지·감압 카드 분기가 캔버스를 넘는다")
        XCTAssertEqual(L.overrideBandHeight, 77, "정지·감압 카드 자리가 종전(77pt)과 다르다")
    }

    /// 칸 내용은 밴드 세로 가운데이고, 위아래 빈 높이가 종전 타일(70pt 안 가운데) 안의 빈 높이보다 크지 않다 — 밴드가 채워진다.
    ///   가스·나침반 페이지도 밴드 안에 배율 1로 들어간다(가운데 정렬이라 위아래가 같다).
    func testTheCellContentIsCentredAndLeavesNoMoreRoomThanTheLegacyTile() throws {
        let screen = compact(try source("watch Watch App/Components/Datum/DatumClassicScreen.swift"))
        XCTAssertTrue(screen.contains("pageBand .frame(width: L.contentWidth, height: L.pageBandHeight, alignment: .leading) .offset(x: L.horizontalPadding, y: L.pageBandTop)"),
                      "페이지 밴드 내용이 세로 가운데가 아니다(위에 붙으면 아래가 빈다)")
        let cards = try slice(screen, from: "private var cardsPage: some View {", to: "private var pageRule: some View {")
        XCTAssertTrue(cards.contains("HStack(alignment: .center, spacing: 0) {"), "사용자 3칸이 세로 가운데 정렬이 아니다")
        XCTAssertTrue(cards.contains("if index > 0 { pageRule }"))
        let system = try slice(screen, from: "private var systemPage: some View {", to: "private var pageDots: some View {")
        XCTAssertTrue(system.contains("HStack(alignment: .center, spacing: 0) {"), "시스템 3칸이 세로 가운데 정렬이 아니다")
        XCTAssertEqual(system.components(separatedBy: "pageRule").count - 1, 2, "시스템 칸 구분선이 공용 헤어라인이 아니다")
        XCTAssertTrue(screen.contains("Rectangle() .fill(DatumWatchPalette.rule) .frame(width: 0.7, height: L.pageRuleHeight)"))
        XCTAssertFalse(screen.contains("L.pageBandHeight - 12"), "밴드 위아래 6pt 안쪽에서 끝나던 첫 재도안의 칸 구분선이 남았다")

        // 사용자 칸 내용(라벨 11 heavy + 값 20 regular)의 위아래 빈 높이.
        let content = lineHeight(L.labelSize, .heavy) + lineHeight(L.pageValueSize, .regular)
        let datumSlack = (L.pageBandHeight - content) / 2
        // 종전 CompactMetricCard: 라벨 9 bold + 간격 1 + 값 16 heavy rounded, 카드 높이(소스) 가운데.
        let lg = try legacy()
        let legacyContent = lineHeight(9, .bold) + 1 + lineHeight(16, .heavy, rounded: true)
        let legacySlack = (lg.cards - legacyContent) / 2
        print("DATUM-FILL cell slack datum \(datumSlack) (content \(content) in \(L.pageBandHeight)) · legacy tile \(legacySlack) (content \(legacyContent) in \(lg.cards))")
        XCTAssertGreaterThan(datumSlack, 0)
        XCTAssertLessThanOrEqual(datumSlack, legacySlack, "칸 내용 위아래 빈 높이 \(datumSlack)pt — 종전 타일 안(\(legacySlack)pt)보다 비어 있다")
        // 가스(세 줄)·나침반(판독 + 테이프 36) 페이지도 밴드 안.
        let label = lineHeight(L.labelSize, .heavy)
        let gas = L.gasRowSpacing * 3 + label + lineHeight(L.gasValueSize, .semibold) + max(label, lineHeight(L.tankValueSize, .regular))
        XCTAssertLessThanOrEqual(gas, L.pageBandHeight)
        XCTAssertLessThanOrEqual(lineHeight(L.compassValueSize, .semibold) + 2 + 36, L.pageBandHeight)
    }

    // MARK: - 3. Ready

    /// Ready 판은 오버레이 틀이 아니라 물리 화면 높이에 놓인다 — DiveMainView의 실오버레이에서 틀이 화면보다 약 5.5pt 길었다(울트라 3
    ///   캡처: READY 제목의 위끝은 V5DevPreview와 같은 y 32.5, 바닥 블록만 5.5pt 아래). 틀에 맞추면 바닥 블록의 높이가 호스트마다 달라져
    ///   식으로 모서리를 판단할 수 없고(울트라 1·2의 틀은 잰 적이 없다), ViewThatFits가 화면에 들어가지 않는 판을 고를 수 있었다.
    func testTheReadyPanelSitsOnThePhysicalScreenNotTheHostFrame() throws {
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        XCTAssertTrue(view.contains("var screenHeight: CGFloat = DatumReadyLayout.currentScreenHeight"), "판의 높이가 물리 화면에서 오지 않는다")
        XCTAssertTrue(view.contains(".padding(.bottom, L.bottomInset) .frame(height: screenHeight, alignment: .top) .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)"),
                      "판이 오버레이 틀의 높이를 쓴다 — 틀이 화면보다 길면 바닥 블록이 화면 아래끝으로 내려간다")
        XCTAssertTrue(view.contains("return WKInterfaceDevice.current().screenBounds.height"))
        // 호출부는 기본값(물리 화면)을 쓴다 — 틀 높이를 넘기지 않는다.
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(main.contains("DatumReadyOverlay(model: datumReadyModel, onCancel: cancelReadyMode)"))
        #if os(watchOS)
        XCTAssertEqual(DatumReadyLayout.currentScreenHeight, WKInterfaceDevice.current().screenBounds.height)
        #endif
        // 예산(217)은 더 작은 화면(울트라 1·2의 251)의 것이다 — 이 호스트(울트라 3 257)에서도 그 이상이다.
        XCTAssertGreaterThanOrEqual(DatumReadyLayout.currentScreenHeight - DatumReadyLayout.topInset - DatumReadyLayout.bottomInset, DatumReadyLayout.availableHeight)
    }

    /// '대기 자동 해제' 줄의 첫 글리프가 기준선 아래로 내려가는 양(pt) — 14개 언어의 첫 글자 중 가장 깊은 것(CoreText 글리프 경계, 대체 글꼴 포함).
    private func deepestCountdownGlyphDescent() throws -> (descent: CGFloat, sample: String) {
        let label = UIFont.systemFont(ofSize: DatumReadyLayout.countdownLabelSize, weight: .heavy) as CTFont
        var worst: (CGFloat, String) = (0, "")
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"ready.auto_cancel\"") }, "\(loc): ready.auto_cancel 없음")
            let value = try XCTUnwrap(line.split(separator: "\"").dropFirst(2).first, "\(loc): 값 없음")
            let first = String(try XCTUnwrap(value.first))
            let font = CTFontCreateForString(label, first as CFString, CFRange(location: 0, length: first.utf16.count))
            var chars = Array(first.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count), "\(loc) '\(first)': 글리프 없음")
            let box = CTFontGetBoundingRectsForGlyphs(font, .default, glyphs, nil, glyphs.count)
            let descent = max(0, -box.minY)                                   // CoreText는 위가 +y, 기준선 아래는 minY < 0
            if descent >= worst.0 { worst = (descent, "\(loc) '\(first)'") }
        }
        return (worst.0, worst.1)
    }

    /// Ready 바닥 블록은 디스플레이 둥근 모서리를 비킨다 — 두 화면 모두. 왼쪽 정렬 글자의 첫 글리프 아래 왼쪽(205: 화면 x 10 = 원점 0 + 여백 10,
    ///   211: x 13)이 그 화면의 모서리 곡선(DatumTopBannerTests.displayCorner — 기기 화면 마스크 PDF) 안이어야 한다 — 205는 23.25pt, 211은 21pt.
    ///   판이 물리 화면 높이에 놓이므로 글리프 아래끝의 높이는 식 하나다: bottomInset + (자동 해제 줄 아래끝 → 기준선: 값 11pt semibold의
    ///   descender) − (첫 글리프가 기준선 아래로 내려가는 양) + bottomCornerLift. 식은 **캡처 고정값**과 대조한다: 울트라 3 실오버레이
    ///   (DiveMainView의 Ready, ko, 띄움 16)에서 '대'의 가장 낮은 밝은 픽셀이 화면 아래끝 위 24.5pt(2 px/pt, 밝기 > 60). 배치가 바뀌어 식이
    ///   캡처에서 0.75pt 넘게 멀어지면 이 테스트가 실패한다 — 실오버레이로 다시 재고 이 값을 고친다.
    func testTheReadyBottomBlockClearsTheDisplayCorner() throws {
        let value = UIFont.monospacedDigitSystemFont(ofSize: DatumReadyLayout.countdownValueSize, weight: .semibold)
        let deepest = try deepestCountdownGlyphDescent()
        let glyphBottomAtZeroLift = DatumReadyLayout.bottomInset + (-value.descender) - deepest.descent
        // 캡처 고정값(ko '대', 띄움 16) — 식의 ko 값과 대조한다.
        let capturedKoGlyphBottomAtLift16: CGFloat = 24.5
        let koDescent: CGFloat = {
            let label = UIFont.systemFont(ofSize: DatumReadyLayout.countdownLabelSize, weight: .heavy) as CTFont
            let font = CTFontCreateForString(label, "대" as CFString, CFRange(location: 0, length: 1))
            var chars = Array("대".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: 1)
            _ = CTFontGetGlyphsForCharacters(font, &chars, &glyphs, 1)
            return max(0, -CTFontGetBoundingRectsForGlyphs(font, .default, glyphs, nil, 1).minY)
        }()
        let koPredictedAtLift16 = DatumReadyLayout.bottomInset + (-value.descender) - koDescent + 16
        XCTAssertEqual(koPredictedAtLift16, capturedKoGlyphBottomAtLift16, accuracy: 0.75,
                       "Ready 바닥 블록의 식(\(koPredictedAtLift16)pt)이 울트라 3 실오버레이 캡처 고정값(24.5pt)과 다르다 — 배치가 바뀌었으면 다시 잰다")
        let gap = glyphBottomAtZeroLift + DatumReadyLayout.bottomCornerLift
        for (w, textLeft) in [(CGFloat(205), CGFloat(10)), (CGFloat(211), CGFloat(13))] {
            XCTAssertEqual(textLeft, DatumClassicLayout.canvasOriginX(screenWidth: w) + DatumReadyLayout.horizontalPadding, "W \(w): 글자 x")
            var need: CGFloat = 0                                            // 이 x가 모서리 안이 되는 가장자리 거리
            while DatumTopBannerTests.displayOpaqueMinX(distanceFromEdge: need, screenWidth: w) > textLeft { need += 0.25 }
            print("DATUM-FILL ready corner W \(w): need \(need)pt at x \(textLeft); glyph bottom \(gap)pt (deepest \(deepest.sample) \(deepest.descent)pt below baseline, lift \(DatumReadyLayout.bottomCornerLift))")
            XCTAssertGreaterThanOrEqual(gap, need, "W \(w): Ready 바닥 블록 글자가 둥근 모서리 밖이다 — 화면 아래끝 위 \(gap)pt(필요 \(need)pt)")
        }
        // 띄움은 남는 높이가 있을 때만 쓴다 — 정상 상태(잠금 해제: 취소, 잠금: 크라운 안내 두 줄)는 더 작은 화면(예산 217)에서도 남는 높이가 띄움보다 크다.
        for (cancel, hint) in [(true, Int?.none), (false, Int?(2))] {
            let full = DatumReadyLayout.contentHeight(variant: .full, alertLines: [], actionLines: 1, hintLines: hint,
                                                      cancelButton: cancel, autoStart: false)
            XCTAssertGreaterThanOrEqual(DatumReadyLayout.availableHeight - full, DatumReadyLayout.bottomCornerLift,
                                        "정상 Ready(취소 \(cancel))의 남는 높이가 띄움보다 작다 — 모서리에 닿는다")
        }
    }

    /// Ready 점검표는 캔버스 높이를 다 쓴다 — 시작 블록 · 취소 · 자동 해제가 바닥에 붙고, 판을 고르는 이상 높이는 그대로다.
    func testTheReadyChecklistAnchorsItsStartBlockToTheCanvasBottom() throws {
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        let content = try slice(view, from: "private func content(_ variant: L.Variant) -> some View {", to: "private func checklist(")
        // 아래 블록: 시작 → 취소 → 자동 해제가 한 VStack이고, 그 VStack이 남는 높이를 받아 바닥에 붙는다.
        let bottom = try slice(content, from: "VStack(alignment: .leading, spacing: L.blockSpacing) { startBlock", to: ".frame(maxHeight: .infinity, alignment: .bottomLeading)")
        XCTAssertTrue(bottom.contains("if model.showsCancelButton { Button(action: onCancel) {"), "취소 버튼이 바닥 블록에 없다")
        XCTAssertTrue(bottom.contains("if variant.showsCountdown {"), "자동 해제가 바닥 블록에 없다")
        // 바닥 블록 아래에는 남는 높이 중 bottomCornerLift까지만 받는 Spacer가 있다 — 블록과 한 VStack(spacing: 0)이라 블록 사이 간격이
        //   하나 더 생기지 않는다(판을 고르는 이상 높이가 바뀌지 않는다).
        XCTAssertTrue(content.contains("VStack(alignment: .leading, spacing: 0) { VStack(alignment: .leading, spacing: L.blockSpacing) { startBlock"),
                      "바닥 블록과 모서리 Spacer가 간격 없는 한 묶음이 아니다")
        XCTAssertTrue(bottom.hasSuffix("} } Spacer(minLength: 0) .frame(maxHeight: L.bottomCornerLift) } "),
                      "바닥 블록 아래 모서리 Spacer(최대 bottomCornerLift, 이상 높이 0)가 없다 — 왼쪽 정렬 글자가 둥근 모서리에 잘린다")
        // 판의 세로 fixedSize가 없다 — 있으면 판이 이상 높이로 굳어 바닥 블록이 내려가지 못한다(첫 재도안의 빈 띠).
        XCTAssertFalse(content.contains(".fixedSize(horizontal: false, vertical: true) }"), "판이 이상 높이로 굳는다 — 아래가 빈다")
        // 이상은 여전히 시작 블록보다 먼저(위) 그려진다.
        let alerts = try XCTUnwrap(content.range(of: "if !model.anomalies.isEmpty {"))
        let start = try XCTUnwrap(content.range(of: "{ startBlock"))
        XCTAssertLessThan(alerts.lowerBound, start.lowerBound)
        // 정상 상태의 전체판은 캔버스보다 작다 — 남는 높이가 있어야 바닥 정렬이 의미가 있다(첫 재도안은 이 높이가 아래에 비었다).
        let full = DatumReadyLayout.contentHeight(variant: .full, alertLines: [], actionLines: 1, hintLines: nil,
                                                  cancelButton: true, autoStart: false)
        XCTAssertLessThan(full, DatumReadyLayout.availableHeight, "정상 Ready 전체판이 캔버스를 다 쓴다 — 전제가 바뀌었다")
        print("DATUM-FILL ready normal content \(full) of \(DatumReadyLayout.availableHeight) — leftover \(DatumReadyLayout.availableHeight - full)pt moves between the checklist and the start block")
    }
}
