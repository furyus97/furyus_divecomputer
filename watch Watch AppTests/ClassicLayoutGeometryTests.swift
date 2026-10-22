//
//  ClassicLayoutGeometryTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 워치 디자인 점검) — 미니멀(클래식) 레이아웃의 기하 결함 2건을 고정한다. 둘 다 시뮬레이터 캡처로 확인했다.
//
//   1. 세로 예산: 고정 높이의 합이 캔버스(251pt)를 이미 다 써서, 그 아래의 페이지 점이 화면 밖(y 255~260)에 그려졌다.
//      실제 다이브 캡처에서 윗부분 3px만 보였다 — 4페이지 중 어디인지 알 수 없다.
//   2. 헤더: 감압 중에 '≋ DIVE MODE' + 심박 + DECO 배지가 시계 왼쪽 134pt를 넘어 제목이 'DIVE MO…'로 잘렸다.
//
//  뷰 트리는 테스트에서 잴 수 없으므로 소스의 고정 높이를 **더해서** 예산과 비교한다 — 숫자 하나를 키우면 여기서 깨진다.
//

import XCTest
@testable import watch_Watch_App

final class ClassicLayoutGeometryTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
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

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    /// `prefix` 바로 뒤의 정수 하나.
    private func number(after prefix: String, in s: String) throws -> Double {
        let r = try XCTUnwrap(s.range(of: prefix), "앵커 없음: \(prefix)")
        let digits = s[r.upperBound...].prefix { $0.isNumber || $0 == "." }
        return try XCTUnwrap(Double(digits), "숫자 없음: \(prefix)")
    }

    private static let canvasHeight: Double = 251      // Ultra 49mm 캔버스(ScubaMainScreenV2의 고정 캔버스와 같다)
    private static let minBottomMargin: Double = 4

    func testThePageDotsLandInsideTheCanvas() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(s, from: "private var legacyBody: some View {", to: ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }")

        let top = try number(after: "Color.clear.frame(height: ", in: body)
        let header = try number(after: "headerSection.frame(height: ", in: body)
        let depth = try number(after: "depthSection.frame(height: ", in: body)
        let gap1 = try number(after: "depthSection.frame(height: \(Int(depth))) Spacer().frame(height: ", in: body)
        let ascent = try number(after: "ascentRateCard .padding(.horizontal, hPad) .frame(height: ", in: body)
        let gap2 = try number(after: ".frame(height: \(Int(ascent))) Spacer().frame(height: ", in: body)
        let override = try number(after: "bottomOverride .padding(.horizontal, hPad) .frame(height: ", in: body)
        let cards = try number(after: "bottomCardContent .padding(.horizontal, hPad) .frame(height: ", in: body)
        let dotsTop = try number(after: ".padding(.top, ", in: try slice(body, from: "ForEach(0..<activePageCount", to: ".accessibilityHidden(true)"))
        let dotHeight = try number(after: ": 5, height: ", in: body)

        let fixed = top + header + depth + gap1 + ascent + gap2
        let withDots = fixed + cards + dotsTop + dotHeight
        XCTAssertLessThanOrEqual(withDots, Self.canvasHeight - Self.minBottomMargin,
                                 "페이지 점의 아래끝이 y \(withDots) — 캔버스 \(Self.canvasHeight)pt 안(여백 \(Self.minBottomMargin)pt)에 있어야 한다")
        XCTAssertLessThanOrEqual(fixed + override, Self.canvasHeight, "안전정지·감압 카드 분기가 캔버스를 넘는다")
        // 회수는 여유가 있는 곳에서만 — 86pt 수심 숫자가 든 프레임을 줄이면 minimumScaleFactor가 핵심 숫자를 더 줄인다.
        XCTAssertGreaterThanOrEqual(depth, 90, "수심 섹션 높이를 줄였다 — 가장 중요한 숫자가 작아진다")
    }

    /// 상태 배지가 붙으면 고정 문구인 제목이 자리를 내준다(실시간 값인 심박과 상태 배지는 남는다).
    func testTheHeaderTitleYieldsToAStatusBadge() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let header = try slice(s, from: "private var headerSection: some View {", to: "var classicHeaderShowsStatusBadge: Bool {")
        XCTAssertTrue(header.contains("if !classicHeaderShowsStatusBadge { Text(diveModeTitle)"), "제목이 배지와 무관하게 항상 그려진다 — 감압 중 'DIVE MO…'")
        XCTAssertTrue(header.contains(".lineLimit(1) .fixedSize() }"), "제목이 그려질 때는 잘리지 않아야 한다")
        // 술어는 실제 배지 조건 두 개의 합집합과 같아야 한다 — 한쪽만 바뀌면 배지는 뜨는데 제목도 남는다.
        XCTAssertTrue(header.contains("if decoRequired && isDiving { StatusBadge(text: \"DECO\""))
        XCTAssertTrue(header.contains("if isReadyMode && !isDiving { StatusBadge(text: \"READY\""))
        XCTAssertTrue(s.contains("var classicHeaderShowsStatusBadge: Bool { (decoRequired && isDiving) || (isReadyMode && !isDiving) }"))
    }
}
