//
//  CnsModelRangeTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — ppO₂ > 1.6 bar: 'PPO₂ HIGH' 치명과 CNS 모델 범위 초과 기록.
//
//  고정하는 것:
//   · ppO₂ > 1.6 bar는 **기존 PPO₂ 치명 규칙 하나**가 알린다(두 번째 알람을 만들지 않는다). 그 임계는 설정 ppO2Deco(1.50·1.60)이되
//     1.6을 넘지 않는다 — 손상·미래 빌드가 보낸 1.7·NaN 설정도 1.6 bar 위를 무음으로 두지 못한다.
//   · 다이브 상태는 초과가 한 번이라도 있으면 exceededModelRange를 세우고(다이브 중 내려가지 않는다), 그 구간 CNS는 1.6 bar 줄의
//     속도로만 누적한다. 코어 엔진은 알람과 같은 ppO₂로 그 표시를 세운다.
//
//  watchOS: @MainActor 엔진을 만드는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class CnsModelRangeTests: XCTestCase {

    private func input(ppO2: Double, setting: Double) -> AlarmInput {
        var i = AlarmInput()
        i.depth = 30; i.calcDepth = 30; i.bypassSnapDepth = 30
        i.isDiving = true; i.phase = .diving
        i.diveSeconds = 600; i.maxDepthReached = 30
        i.currentPPO2 = ppO2
        i.ppO2Limit = 1.4
        i.ppO2DecoLimit = setting
        return i
    }

    func testCriticalLimitNeverExceedsTheModelCeiling() {
        XCTAssertEqual(AlarmEngine.ppO2CriticalLimit(setting: 1.5), 1.5, "사용자 설정(1.50)은 그대로")
        XCTAssertEqual(AlarmEngine.ppO2CriticalLimit(setting: 1.6), 1.6)
        for bad in [1.7, 2.0, .infinity, .nan, 0, -1] {
            XCTAssertEqual(AlarmEngine.ppO2CriticalLimit(setting: bad), 1.6, "설정 \(bad)이 1.6 bar 위의 PPO₂ HIGH를 무음으로 둔다")
        }
    }

    func testAboveOnePointSixIsAlwaysOneCriticalAlarmWhateverTheSetting() async {
        for setting in [1.5, 1.6, 1.8, Double.nan] {
            let e = AlarmEngine(); e.reset()
            for _ in 0..<3 { e.tick(input(ppO2: 1.62, setting: setting)) }
            let critical = e.activeAlarms.filter { $0.type == .ppo2 && $0.level == .critical }
            XCTAssertEqual(critical.count, 1, "설정 \(setting): ppO₂ 1.62 bar에 PPO₂ 치명이 정확히 하나가 아니다")
            XCTAssertEqual(critical.first?.message, "alarm.ppo2_danger".localized)
        }
        // 설정 1.50이면 1.5 bar에서 이미 치명이다(종전 동작 그대로).
        let early = AlarmEngine(); early.reset()
        for _ in 0..<3 { early.tick(input(ppO2: 1.52, setting: 1.5)) }
        XCTAssertTrue(early.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical })
        // 1.6 설정에서 1.58 bar는 경고까지만.
        let below = AlarmEngine(); below.reset()
        for _ in 0..<3 { below.tick(input(ppO2: 1.58, setting: 1.6)) }
        XCTAssertFalse(below.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical })
        XCTAssertTrue(below.activeAlarms.contains { $0.type == .ppo2 && $0.level == .warning })
    }

    func testDiveStateLatchesTheOutOfModelFlagAndCountsAtTheOnePointSixRate() {
        var s = OxygenExposureState(startCNSPercent: 10)
        s = s.advanced(ppO2: 1.4, seconds: 600)
        XCTAssertFalse(s.exceededModelRange)
        s = s.advanced(ppO2: 1.7, seconds: 60)
        XCTAssertTrue(s.exceededModelRange, "1.7 bar 구간이 모델 범위 초과로 기록되지 않는다")
        XCTAssertEqual(s.cnsPercent, 10 + 100.0 * 600 / (150 * 60) + 100.0 / 45.0, accuracy: 1e-9,
                       "1.6 bar 위 구간이 1.6 bar 줄의 속도가 아니다")
        s = s.advanced(ppO2: 1.0, seconds: 600)
        XCTAssertTrue(s.exceededModelRange, "초과 기록은 다이브 단위 래치다 — ppO₂가 내려가도 지워지면 안 된다")
        XCTAssertFalse(OxygenExposureState(startCNSPercent: 0).advanced(ppO2: 1.7, seconds: 0).exceededModelRange,
                       "적산 0초에 초과를 기록했다")
        XCTAssertFalse(OxygenExposureState(startCNSPercent: 0).advanced(ppO2: .nan, seconds: 60).exceededModelRange)
    }

    func testCoreEngineRaisesTheFlagFromTheAlarmsOwnPpO2() async {
        let core = DiveCoreEngine(); core.reset()
        let input = CoreEngineInput(depth: 32, calcDepth: 32, elapsedSeconds: 1, bypassSnapDepth: 32,
                                    isDiving: true, maxDepth: 32, diveSeconds: 600,
                                    tissuesPN2: Array(repeating: 0.7405, count: 16), gfLow: 0.4, gfHigh: 0.85,
                                    tankO2Percent: 40, ppO2DiveLimit: 1.4, ppO2DecoLimit: 1.6, sensorStatus: .normal,
                                    predictedNDL3min: 99, displayedNDL: 99, decoRequired: false, ceiling: 0, phase: .diving,
                                    ndlEarlyWarningMinutes: 10,
                                    oxygenExposure: OxygenExposureState(startCNSPercent: 0), oxygenExposureSeconds: 60,
                                    oxygenExposureFloorDepth: 0)
        let out = core.tick(input: input)
        XCTAssertEqual(out.ppo2, 1.68, accuracy: 1e-9, "EAN40 · 32 m")
        XCTAssertEqual(out.oxygenExposure?.exceededModelRange, true)
        XCTAssertEqual(out.oxygenExposure?.cnsPercent ?? 0, 100.0 / 45.0, accuracy: 1e-9)
        XCTAssertTrue(core.alarmEngine.activeAlarms.contains { $0.type == .ppo2 && $0.level == .critical },
                      "같은 틱의 ppO₂로 PPO₂ HIGH 치명이 켜지지 않았다")
    }
}
