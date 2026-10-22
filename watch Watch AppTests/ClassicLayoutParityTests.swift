//
//  ClassicLayoutParityTests.swift
//  watch Watch AppTests
//
//  v2.0.2 (2026-09) — 클래식(레거시) 레이아웃의 수심 파생값 공백.
//
//  2.0.1은 센서 상실 hold·수중 재부팅 복구 대기에서 NDL·TTS·상승속도·STOP을 '--'로 그리도록 고쳤지만,
//  그 수정은 V5 접근자에만 붙었다. 아이폰 '워치 화면' 설정에서 고를 수 있는 클래식 레이아웃은 같은 상태에서
//  멈춘 ∞와 0.0 m/min을 측정값처럼 계속 그렸다(2.0.1 148에 출시). 여기서는 두 레이아웃이 같은 상태에서
//  같은 문자열·같은 색을 그리는지 **값으로** 고정한다(배선은 ClassicLayoutParityWiringTests).
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async 여야 한다(CLAUDE.md). test… 메서드는 매개변수를 갖지 않는다.
//

import SwiftUI
import XCTest
@testable import watch_Watch_App

final class ClassicLayoutParityTests: XCTestCase {

    /// 사용자가 수심 색을 바꾼 설정 — 평상시 색 / 알람 색 / 공백 색 셋이 서로 구분되게 한다.
    private var cyanDepth: WatchDisplayConfig {
        var c = WatchDisplayConfig.default
        c.depthColorR = 0.0
        c.depthColorG = 0.8
        c.depthColorB = 1.0
        return c
    }

    @MainActor
    private func screen(ndl: Int = 18, decoRequired: Bool = false, ascentRateDisplay: Double = -12,
                        unavailable: Bool, alarmLevel: Int = 0,
                        config: WatchDisplayConfig = .default) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: unavailable ? "--" : "20.0",
            maxDepth: 30,
            ascentRateDisplay: ascentRateDisplay,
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
            isDiving: false,
            decoRequired: decoRequired,
            heartRate: 80,
            batteryLevel: 0.8,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: .constant(0),
            displayConfig: config,
            depthMeters: unavailable ? 0 : 20,
            firstStopDepth: 0,
            firstStopMinutes: 0,
            decoTotalMinutes: 0,
            ascentRateMps: ascentRateDisplay / 60.0,
            isSafetyStopActive: false,
            safetyStopRemainingSeconds: 0,
            safetyStopDepth: 5,
            compassManager: CompassManager(),
            isDebugMode: false,
            onDebugTap: nil
        )
        s.depthDerivedValuesUnavailable = unavailable
        s.alarmLevelRaw = alarmLevel
        return s
    }

    // MARK: - 공백: 같은 상태에서 두 레이아웃이 같은 문자열을 그린다

    func testClassicBlanksTheSameValuesAsV5WhenDepthIsUnavailable() async {
        await MainActor.run {
            for engineNdl in [0, 4, 18, 99] {
                for deco in [false, true] {
                    let s = screen(ndl: engineNdl, decoRequired: deco, unavailable: true)
                    XCTAssertEqual(s.classicNdlText, "--",
                                   "클래식 NDL이 멈춘 값을 측정값처럼 그린다(ndl=\(engineNdl), deco=\(deco))")
                    XCTAssertEqual(s.classicNdlText, s.v5NdlText,
                                   "같은 상태에서 두 레이아웃의 NDL이 다르다 — 술어가 하나가 아니다")
                    XCTAssertEqual(s.classicAscentValueText, "--", "클래식 상승속도가 멈춘 값을 그린다")
                    XCTAssertEqual(s.classicAscentValueText, s.v5AscentReferenceValueText,
                                   "같은 상태에서 두 레이아웃의 상승속도가 다르다")
                    XCTAssertNil(s.classicAscentSymbol,
                                 "'--' 옆에 방향 화살표가 남았다 — 측정되지 않은 방향을 진술한다")
                    XCTAssertEqual(s.v5ReferenceStopText, "--")
                    XCTAssertEqual(s.v5TTSText, "--")
                    XCTAssertEqual(s.v5AscentChevronCount, 0,
                                   "페이지2 셰브런이 멈춘 상승속도로 계속 켜져 있다 — 'ASC --' 옆의 실측처럼 읽힌다")
                }
            }
        }
    }

    // MARK: - 유효 상태 불변 — 이 수정으로 평상시 화면이 바뀌면 안 된다

    func testClassicKeepsItsReadingsWhenDepthIsAvailable() async {
        await MainActor.run {
            let up = screen(ndl: 18, unavailable: false, config: cyanDepth)
            XCTAssertEqual(up.classicNdlText, "18")
            XCTAssertEqual(screen(ndl: 99, unavailable: false).classicNdlText, "∞")
            XCTAssertEqual(screen(ndl: 0, decoRequired: true, unavailable: false).classicNdlText, "0",
                           "감압 의무 중 클래식 NDL은 shownNdl(0)이어야 한다")
            XCTAssertEqual(up.classicAscentValueText,
                           UnitConversion.decimal(abs(up.ascentInDisplayUnit(-12)), fractionDigits: 1),
                           "유효 상태에서 상승속도 포맷이 바뀌었다")
            XCTAssertEqual(up.classicAscentSymbol, "arrow.up", "상승(음수)인데 화살표가 위가 아니다")
            XCTAssertEqual(screen(ascentRateDisplay: 8, unavailable: false).classicAscentSymbol, "arrow.down")
            XCTAssertEqual(up.v5AscentChevronCount, 6, "12 m/min 상승에서 셰브런 칸 수가 바뀌었다(2 m/min당 1칸)")
            // 평상시 수심 색은 사용자 설정 그대로 — 알람 색 경로로 새지 않는다.
            let normal = screen(unavailable: false, alarmLevel: 2, config: cyanDepth).classicDepthColor
            XCTAssertEqual(normal, Color(red: 0.0, green: 0.8, blue: 1.0),
                           "유효 상태인데 사용자 설정 수심 색이 아니다 — 알람 색 경로로 샜다")
        }
    }

    // MARK: - 공백 색은 V5와 같은 입력(alarmLevelRaw)에서 나온다

    /// hold는 호출부가 2를(적색), 복구 대기는 0을(흰색) 넘긴다 — V5가 받는 바로 그 값이다.
    func testBlankedDepthColourMatchesWhatV5Draws() async {
        await MainActor.run {
            XCTAssertEqual(screen(unavailable: true, alarmLevel: 2, config: cyanDepth).classicDepthColor,
                           DiveColors.v5AccentRed,
                           "센서 상실 hold에서 클래식 '--'가 평상시 판독색이다 — 정상 판독으로 읽힌다")
            XCTAssertEqual(screen(unavailable: true, alarmLevel: 0, config: cyanDepth).classicDepthColor,
                           Color.white,
                           "복구 대기에서 클래식만 V5와 다른 색을 쓴다(V5는 alarmLevelRaw 0 → 흰색)")
        }
    }
}
