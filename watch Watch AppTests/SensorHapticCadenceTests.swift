//
//  SensorHapticCadenceTests.swift
//  watch Watch AppTests
//
//  SENSOR DELAY(주의)와 SENSOR LOST(치명)의 진동 간격. 60 s 최소 간격은 SENSOR DELAY 하나에만 걸린다 —
//  권한 한계 아래에서 20 s 배달 주기마다 다시 서는 주의가 다이브 내내 20 s마다 울리지 않게 하려는 것이다.
//  그 간격이 SENSOR LOST로 번지면 수심이 30 s 넘게 멈춘 다이버가 3 s 반복 대신 1분에 한 번만 진동을 받는다.
//  실제 AlarmEngine을 가짜 시계(틱마다 1 s)로 몬다 — 치명 반복의 시각도 같은 시계를 본다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SensorHapticCadenceTests: XCTestCase {

    func testHapticDebounceTable() {
        for type in AlarmType.allCases {
            for level in AlarmLevel.allCases {
                let expected: TimeInterval = (type == .sensor && level == .caution) ? 60 : 3
                XCTAssertEqual(AlarmEngine.hapticDebounce(type: type, level: level), expected, "\(type) \(level)")
            }
        }
        XCTAssertEqual(AlarmEngine.sensorDelayHapticMinInterval, 60)
        XCTAssertEqual(AlarmEngine.hapticDebounceSeconds, 3)
    }

    private struct Run {
        var delayHapticTimes: [Int] = []
        var lostHapticTimes: [Int] = []
        var lostActiveSeconds = 0
    }

    // statusAt(t): 그 초의 센서 상태. 수심 18 m 다이브 중.
    private func run(seconds: Int, statusAt: (Int) -> SensorStatus) -> Run {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var out = Run()
        for t in 1...seconds {
            now = start.addingTimeInterval(Double(t))
            var input = AlarmInput()
            input.depth = 18
            input.calcDepth = 18
            input.bypassSnapDepth = 18
            input.isDiving = true
            input.phase = .diving
            input.diveSeconds = 100 + t
            input.maxDepthReached = 18
            input.sensorStatus = statusAt(t)
            engine.tick(input)
            if engine.activeAlarms.contains(where: { $0.type == .sensor && $0.level == .critical }) { out.lostActiveSeconds += 1 }
            for h in engine.hapticQueue where h.alarmType == .sensor {
                if h.level == .critical { out.lostHapticTimes.append(t) } else if h.level == .caution { out.delayHapticTimes.append(t) }
            }
        }
        return out
    }

    // 앞 240 s: 20 s 배달 주기(배달 뒤 6 s부터 낡음) — SENSOR DELAY가 주기마다 서고, 진동은 60 s에 한 번까지.
    // 뒤 120 s: 수심이 끊겼다(SENSOR LOST) — 치명 진동은 3 s마다 반복된다.
    func testDelayIsRateLimitedButSensorLostKeepsItsThreeSecondRepeat() async {
        let r = run(seconds: 360) { t in
            if t <= 240 { return (t % 20) >= 6 ? .stale : .normal }
            return .unavailable
        }
        XCTAssertFalse(r.delayHapticTimes.isEmpty, "시나리오 불성립: SENSOR DELAY 진동이 한 번도 없다")
        for (a, b) in zip(r.delayHapticTimes, r.delayHapticTimes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b - a, 60, "SENSOR DELAY 진동이 \(b - a) s 만에 다시 울렸다")
        }
        XCTAssertGreaterThan(r.lostActiveSeconds, 100, "시나리오 불성립: SENSOR LOST가 서지 않았다")
        let lostGaps = zip(r.lostHapticTimes.dropFirst(), r.lostHapticTimes).map { $0 - $1 }
        XCTAssertGreaterThanOrEqual(r.lostHapticTimes.count, 35,
                                    "SENSOR LOST 진동이 \(r.lostHapticTimes.count)회뿐이다 — 3 s 반복이 60 s 간격에 묶였다")
        XCTAssertEqual(Set(lostGaps), [3], "SENSOR LOST 반복 간격이 3 s가 아니다: \(Set(lostGaps))")
    }
}
