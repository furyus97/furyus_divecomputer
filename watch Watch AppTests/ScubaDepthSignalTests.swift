//
//  ScubaDepthSignalTests.swift
//  watch Watch AppTests
//
//  오너 결정 2026-10-09 (2): 스쿠버 화면은 낡은 수심을 원인 칩과 독립으로 알린다.
//  SENSOR DELAY 칩은 더 높은 경보(감압·NDL≤3·ppO₂ 경고)가 있으면 칩 자리를 내줘서(AlarmCauseChipPolicy — 이 순위는 오너 조건이다)
//  HealthKit 수심이 20 s 주기로 멈춘 동안 낡았다는 표시가 화면에서 사라졌다. 수심 숫자가 프리다이브 페이지와 같은 상태 술어로 색을 바꾼다 —
//  낡으면 주의 주황(SENSOR DELAY), 끊기면 위험 빨강(SENSOR LOST). 더 높은 경보색은 덮지 않는다(치명의 빨강은 그대로 빨강).
//  모든 수심 숫자 면(V5 페이지 0~3 · 클래식 · Datum 클래식 · AOD)이 같은 alarmLevelRaw 입력을 쓴다. 새 문자열 없음.
//

import SwiftUI
import XCTest
@testable import watch_Watch_App

final class ScubaDepthSignalTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testTheSignalFollowsTheSensorStatus() {
        XCTAssertEqual(ScubaDepthSignal.from(.normal), .live)
        XCTAssertEqual(ScubaDepthSignal.from(.stale), .delayed)
        XCTAssertEqual(ScubaDepthSignal.from(.unavailable), .lost)
        XCTAssertEqual([ScubaDepthSignal.live, .delayed, .lost].map(\.rawValue), [0, 1, 2])
    }

    // 수심 신호가 올리는 경보 수준 — 기본 수준보다 낮추지 않는다(치명 빨강 위에 주황을 칠하지 않는다).
    func testTheSignalNeverLowersTheAlarmLevel() {
        for base in 0...2 {
            XCTAssertEqual(ScubaDepthSignal.live.alarmLevelRaw(base: base), base)
            XCTAssertEqual(ScubaDepthSignal.delayed.alarmLevelRaw(base: base), max(base, 1), "낡음 + 기본 \(base)")
            XCTAssertEqual(ScubaDepthSignal.lost.alarmLevelRaw(base: base), 2, "끊김 + 기본 \(base)")
        }
        XCTAssertEqual(ScubaDepthSignal.delayed.alarmLevelRaw(base: 2), 2, "치명의 빨강 위에 주황을 칠했다")
        XCTAssertEqual(ScubaDepthSignal.delayed.alarmLevelRaw(base: 0), 1, "평상 + 낡음이 주황이 아니다")
    }

    // 센서 상태 판정은 틱의 판정(DiveTickPlanner.sensorStatus)과 같다 — 출수·surfacing·시뮬레이션에서는 낡음을 칠하지 않는다.
    func testTheStatusDecisionKeepsTheTickRules() {
        func signal(diving: Bool = true, real: Bool = true, unavailable: Bool, stale: Bool, surfacing: Bool = false, exited: Bool = false)
            -> ScubaDepthSignal {
            ScubaDepthSignal.from(DiveTickPlanner.sensorStatus(isDiving: diving, isUsingRealSensors: real, isUnavailable: unavailable,
                                                               isStale: stale, isSurfacing: surfacing, waterExitConfirmed: exited))
        }
        XCTAssertEqual(signal(unavailable: false, stale: true), .delayed)
        XCTAssertEqual(signal(unavailable: true, stale: true), .lost)
        XCTAssertEqual(signal(unavailable: false, stale: false), .live)
        XCTAssertEqual(signal(diving: false, unavailable: true, stale: true), .live, "다이브 밖에서 칠했다")
        XCTAssertEqual(signal(real: false, unavailable: true, stale: true), .live, "시뮬레이션 센서에서 칠했다")
        XCTAssertEqual(signal(unavailable: true, stale: true, surfacing: true), .delayed, "surfacing의 끊김은 낡음으로 완화된다(매 다이브 끝 오경보 방지)")
        XCTAssertEqual(signal(unavailable: true, stale: true, exited: true), .delayed, "출수 확정 뒤 끊김은 낡음으로 완화된다")
    }

    // 클래식(플래그를 끈 종전 레이아웃)의 수심 숫자는 평상시 사용자 색이고, 수심 신호가 있을 때만 경보색이다.
    @MainActor
    func testTheLegacyClassicDepthNumeralPaintsTheSignalOnly() async {
        func screen(signal: Int, level: Int) -> ScubaMainScreenV2 {
            var s = ScubaMainScreenV2(
                diveModeTitle: "DIVE MODE", depthFormatted: "20.0", maxDepth: 30, ascentRateDisplay: 0, ndl: 20, ndlBlinking: false,
                diveTime: "20:00", avgDepth: 18, tempDisplay: 20, tankConfig: TankConfig(),
                gasEstimate: GasEstimator.estimate(tank: TankConfig(), usedLiters: 500, currentDepth: 20, heartRate: 80, baseline: PersonalBaseline()),
                heading: 0, gfLow: 0.4, gfHigh: 0.85, isDiving: true, decoRequired: false, heartRate: 80, batteryLevel: 0.8,
                batteryIconName: "battery.75", batteryColor: .green, isReadyMode: false, bottomOverride: nil, bottomPageIndex: .constant(0),
                displayConfig: .default, depthMeters: 20, firstStopDepth: 0, firstStopMinutes: 0, decoTotalMinutes: 0,
                ascentRateMps: 0, isSafetyStopActive: false, safetyStopRemainingSeconds: 0, safetyStopDepth: 5,
                compassManager: CompassManager(), isDebugMode: false, onDebugTap: nil)
            s.alarmLevelRaw = level
            s.depthSignalRaw = signal
            return s
        }
        let user = screen(signal: 0, level: 0)
        XCTAssertEqual(user.classicDepthColor, user.displayConfig.depthColor, "평상시 클래식 수심색이 바뀌었다")
        XCTAssertEqual(screen(signal: 0, level: 1).classicDepthColor, user.displayConfig.depthColor, "엔진 경보만으로 클래식 수심색을 바꿨다 — 종전 클래식은 상단 배너가 맡는다")
        XCTAssertEqual(screen(signal: 1, level: 1).classicDepthColor, DiveColors.v5AccentOrange, "낡은 수심이 주황이 아니다")
        XCTAssertEqual(screen(signal: 2, level: 2).classicDepthColor, DiveColors.v5AccentRed, "끊긴 수심이 빨강이 아니다")
    }

    func testBothScreenCallSitesPassTheSignalAndTheSameLevelInput() throws {
        let view = SourceContractText.compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(view.components(separatedBy: "alarmLevelRaw: scubaDepthAlarmLevelRaw, depthSignalRaw: isDiving ? scubaDepthSignal.rawValue : 0,").count - 1, 2,
                       "ScubaMainScreenV2 호출부 두 곳(본 화면·AOD)이 같은 수심 신호 입력을 쓰지 않는다")
        XCTAssertTrue(view.contains("private var scubaDepthSignal: ScubaDepthSignal { ScubaDepthSignal.from(DiveTickPlanner.sensorStatus( isDiving: isDiving, isUsingRealSensors: sensorManager.isUsingRealSensors, isUnavailable: sensorManager.isUnavailable, isStale: sensorManager.isStale, isSurfacing: vm.stateEngine.phase == .surfacing, waterExitConfirmed: vm.waterContactEvidence == .confirmedExited && vm.waterContactEvidenceIsFresh())) }"),
                      "수심 신호가 틱의 센서 상태 판정과 다른 인자로 만들어진다")
        XCTAssertTrue(view.contains("if sessionController.sensorLostHoldActive { return 2 } guard isDiving else { return 0 } let banner = alarmBanner.level == .critical ? 2 : (alarmBanner.level == .warning ? 1 : 0) return scubaDepthSignal.alarmLevelRaw(base: banner)"))
        // 원인 칩의 순위는 그대로다 — 오너 조건(주의가 경고·치명을 이기지 않는다).
        let policy = SourceContractText.compact(try source("watch Watch App/SensorLostHoldPolicy.swift"))
        XCTAssertTrue(policy.contains("if engineAlarmAtLeastWarning { return .engineAlarm }"), "칩 순위가 바뀌었다")
        XCTAssertTrue(policy.contains("if sensorDelayActive { return .sensorDelay }"))
        // V5 페이지와 Datum 클래식은 같은 v5DepthAlarmColor(alarmLevelRaw)에서 색을 받는다.
        let screen = SourceContractText.compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(screen.contains("depthColor: v5DepthAlarmColor,"), "Datum 클래식 수심 숫자가 경보 수준을 거치지 않는다")
        XCTAssertTrue(screen.contains("alarmLevelRaw: alarmLevelRaw, alarmFlashing: alarmFlashing,"), "페이지 1이 경보 수준을 받지 않는다")
        XCTAssertTrue(screen.contains("(depthDerivedValuesUnavailable || depthSignalRaw > 0) ? v5DepthAlarmColor : displayConfig.depthColor"))
    }
}
