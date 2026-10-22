//
//  DecoHeroNdlCellTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (오너 피드백 2026-09-17) — 감압 중 히어로 NDL 칸.
//
//  종전: 감압 의무가 생기면 히어로의 NDL 칸 전체가 "STOP <수심> ↑"로 바뀌었다. 같은 정지 수심·시간이 바로 아래
//  STOP AT("9m / 1:00")에 있어 중복이었고, NDL은 히어로에서 사라졌다.
//  지금: NDL 칸은 항상 NDL이고, 감압 의무가 있으면 표시값이 0(빨강 + 경고 삼각형)이다. 정상 경로는 호출부가 이미
//  0으로 누르지만 갭 보정 틱·다이브 종료 창(AOD)·잔여 의무 Ready는 그 강제를 거치지 않는다 — 화면이 스스로 지킨다.
//  정지 수심·시간은 STOP AT 한 곳에만 있고, 감압 정지 중에는 그 라벨이 빨강이다.
//

import SwiftUI
import XCTest
@testable import watch_Watch_App

final class DecoHeroNdlCellTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source() throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/ScubaMainScreenV2.swift"), encoding: .utf8)
    }

    @MainActor
    private func screen(ndl: Int, decoRequired: Bool, firstStopDepth: Double = 15, firstStopMinutes: Int = 2,
                        unavailable: Bool = false) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: "20.0",
            maxDepth: 30,
            ascentRateDisplay: 0,
            ndl: ndl,
            ndlBlinking: false,
            diveTime: "20:00",
            avgDepth: 18,
            tempDisplay: 20,
            tankConfig: TankConfig(),
            gasEstimate: GasEstimator.estimate(tank: TankConfig(), usedLiters: 500, currentDepth: 20, heartRate: 80,
                                               baseline: PersonalBaseline()),
            heading: 0,
            gfLow: 0.4,
            gfHigh: 0.85,
            isDiving: true,
            decoRequired: decoRequired,
            heartRate: 80,
            batteryLevel: 0.8,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: .constant(0),
            displayConfig: .default,
            depthMeters: 20,
            firstStopDepth: firstStopDepth,
            firstStopMinutes: firstStopMinutes,
            decoTotalMinutes: 8,
            ascentRateMps: 0,
            isSafetyStopActive: false,
            safetyStopRemainingSeconds: 0,
            safetyStopDepth: 5,
            compassManager: CompassManager(),
            isDebugMode: false,
            onDebugTap: nil
        )
        s.depthDerivedValuesUnavailable = unavailable
        return s
    }

    // MARK: - 표시값

    /// 엔진 NDL이 0이 아니어도(0.1~0.3 m 천장 구간, 또는 안정기 지연) 의무가 있으면 화면의 NDL은 0이다.
    func testDecoObligationShowsNdlZeroEvenWhenTheEngineValueIsHigher() async {
        await MainActor.run {
            for engineNdl in [0, 1, 2, 18, 99] {
                let s = screen(ndl: engineNdl, decoRequired: true)
                XCTAssertEqual(s.shownNdl, 0, "엔진 NDL \(engineNdl)")
                XCTAssertEqual(s.v5NdlText, "0", "감압 의무 중 NDL 칸이 \(s.v5NdlText)로 보인다 — '감압 필요'와 모순")
                XCTAssertEqual(s.v5ReferenceNdlColor, DiveColors.v5AccentRed, "감압 의무 중 NDL이 위험색이 아니다")
                XCTAssertEqual(s.v5ReferenceNdlListColor, DiveColors.v5AccentRed)
                XCTAssertNotNil(s.v5NdlWarningSymbol, "색 외 경고(삼각형)가 없다 — 색맹 대비")
            }
        }
    }

    func testWithoutAnObligationTheEngineNdlIsShownUnchanged() async {
        await MainActor.run {
            XCTAssertEqual(screen(ndl: 18, decoRequired: false).v5NdlText, "18")
            // 색 임계는 종전 그대로(DiveThresholds 경고 20 · 위험 10분) — 의무가 없으면 보정이 끼어들지 않는다.
            XCTAssertEqual(screen(ndl: 30, decoRequired: false).v5ReferenceNdlColor, DiveColors.v5ReferenceGreen)
            XCTAssertEqual(screen(ndl: 18, decoRequired: false).v5ReferenceNdlColor, DiveColors.v5AccentOrange)
            XCTAssertEqual(screen(ndl: 5, decoRequired: false).v5ReferenceNdlColor, DiveColors.v5AccentRed)
            XCTAssertEqual(screen(ndl: 99, decoRequired: false).v5NdlText, "∞")
            XCTAssertEqual(screen(ndl: 3, decoRequired: false).v5NdlText, "3")
            XCTAssertNil(screen(ndl: 18, decoRequired: false).v5NdlWarningSymbol)
            XCTAssertNotNil(screen(ndl: 5, decoRequired: false).v5NdlWarningSymbol)
        }
    }

    /// 정지 수심·시간은 STOP AT에 있고(중복 제거 후 유일한 자리), 라벨 강조 술어는 감압 정지에서만 참이다.
    func testStopAtCarriesTheDecoStopAndItsEmphasisIsDecoOnly() async {
        await MainActor.run {
            let deco = screen(ndl: 0, decoRequired: true, firstStopDepth: 9, firstStopMinutes: 1)
            // 단위 설정(m/ft)과 무관하게: 정지 텍스트는 v5StopAtText 그대로이고 비어 있지 않다.
            XCTAssertEqual(deco.v5ReferenceStopText, deco.v5StopAtText)
            XCTAssertTrue(deco.v5ReferenceStopText.hasSuffix(" / 1:00"), deco.v5ReferenceStopText)
            XCTAssertFalse(deco.v5ReferenceStopIsPlanned, "실제 감압 정지가 '예정' 회색으로 보인다")
            XCTAssertTrue(deco.v5DecoPriority)
            XCTAssertFalse(screen(ndl: 18, decoRequired: false).v5DecoPriority, "무감압 다이빙에서 STOP AT 라벨이 빨강이다")
        }
    }

    /// 센서 상실 hold·복구 대기의 '--'가 보정보다 먼저다 — 멈춘 값 대신 0을 찍으면 안 된다.
    func testUnavailableDepthStillBlanksNdlUnderAnObligation() async {
        await MainActor.run {
            XCTAssertEqual(screen(ndl: 18, decoRequired: true, unavailable: true).v5NdlText, "--")
            XCTAssertEqual(screen(ndl: 18, decoRequired: false, unavailable: true).v5NdlText, "--")
            XCTAssertEqual(screen(ndl: 0, decoRequired: true, unavailable: true).v5ReferenceStopText, "--")
        }
    }

    // MARK: - 배선

    /// 히어로 격자(안전정지 카드가 아닐 때)의 좌상단 칸은 NDL 하나뿐이고, STOP 칸으로 바뀌는 분기가 없다.
    func testHeroGridHasOneNdlCellAndNoStopCell() throws {
        let src = try source()
        let start = try XCTUnwrap(src.range(of: "v5ReferenceGridLines   //"), "히어로 격자를 찾지 못했다")
        let end = try XCTUnwrap(src.range(of: "v5ReferenceStopAt\n", range: start.upperBound..<src.endIndex))
        let grid = src[start.upperBound..<end.lowerBound]
        XCTAssertEqual(grid.components(separatedBy: "label: \"NDL\",").count - 1, 1, "히어로 NDL 칸이 하나가 아니다")
        // 라벨만 NDL이고 값은 정지 수심인 변형도 막는다 — 히어로 NDL 칸의 값은 v5NdlText 그대로.
        let ndlCell = try XCTUnwrap(grid.range(of: "label: \"NDL\","))
        XCTAssertTrue(grid[ndlCell.upperBound...].prefix(120).contains("value: v5NdlText,"), "히어로 NDL 칸의 값이 NDL이 아니다")
        XCTAssertFalse(grid.contains("label: \"STOP\""), "감압 중 NDL 칸을 STOP으로 바꾸는 분기가 돌아왔다 — STOP AT과 중복")
        XCTAssertFalse(grid.contains("if v5DecoPriority {"), "감압 여부로 NDL 칸을 교체한다")
        XCTAssertEqual(src.components(separatedBy: ".foregroundColor(v5DecoPriority ? DiveColors.v5AccentRed : .white)").count - 1, 2,
                       "히어로와 페이지2의 STOP AT 라벨이 같은 술어로 강조되지 않는다")
        XCTAssertTrue(src.contains(".foregroundColor(v5DecoPriority ? DiveColors.v5AccentRed : .white)"),
                      "STOP AT 라벨이 감압 정지 중 강조되지 않는다 — 정지 지시가 17pt 한 칸에만 남는다")
    }

    /// 화면의 모든 NDL 소비(히어로·나침반·정지·리스트 페이지, 레거시 카드, VoiceOver)는 shownNdl을 거친다.
    func testEveryNdlReadGoesThroughTheShownValue() throws {
        let src = try source()
        XCTAssertTrue(src.contains("    var shownNdl: Int { decoRequired ? 0 : ndl }\n"))
        var raw: [String] = []
        for line in src.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            var code = String(line)
            if let c = code.range(of: "//") { code = String(code[..<c.lowerBound]) }
            // 문자열 리터럴 제거("label.ndl" 같은 현지화 키는 읽기가 아니다)
            code = code.replacingOccurrences(of: #""[^"]*""#, with: "\"\"", options: .regularExpression)
            // '.'도 경계로 본다 — 문자열은 위에서 지웠으므로 남은 `.ndl`은 `self.ndl` 같은 실제 읽기다.
            if code.range(of: #"(?<![A-Za-z0-9_])ndl(?![A-Za-z0-9_])"#, options: .regularExpression) != nil {
                raw.append(trimmed)
            }
        }
        XCTAssertEqual(raw, ["let ndl: Int", "var shownNdl: Int { decoRequired ? 0 : ndl }"],
                       "NDL을 감압 의무 보정 없이 읽는 자리가 있다: \(raw)")
        // 현지화 키는 그대로여야 한다(치환 사고 방지).
        XCTAssertFalse(src.contains("shownNdl\"") || src.contains(".shownNdl\""), "현지화 키가 바뀌었다")
        XCTAssertTrue(src.contains("\"label.ndl\".localized") && src.contains("\"a11y.ndl\".localized"))
    }
}
