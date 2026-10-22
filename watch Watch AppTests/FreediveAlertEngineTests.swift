//
//  FreediveAlertEngineTests.swift
//  watch Watch AppTests
//
//  2.2 (2026-09) 프리다이빙 정보 알림 — FreediveStateEngine 배선(수심 경로 · 수동 경로 · 수면 휴식).
//  판정표 자체는 FreediveAlertPolicyTests. 여기서는 엔진이 그 판정을 **어디서, 어떤 상태로** 부르는지를 고정한다:
//  잠수마다 리셋, 목표 알림과의 중복 제거, 경고 우선, STA 목표 시간 예약, 휴식마다 한 번, 탈락한 담금의 되돌림,
//  그리고 기본값(전부 꺼짐)에서 새 이벤트가 하나도 나오지 않는 것.
//  엔진이 @MainActor라 테스트 메서드는 async다(CLAUDE.md — main-actor-isolated-deinit back-deploy 크래시).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveAlertEngineTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    private func engine(_ configure: (inout FreediveSettings) -> Void, logTag: String? = nil) -> FreediveStateEngine {
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false   // 휴식 부족 경고와의 상호작용은 별도 테스트에서
        configure(&s)
        let e = FreediveStateEngine(settings: s)
        e.startSession(logTag: logTag)
        return e
    }

    @discardableResult
    private func tick(_ e: FreediveStateEngine, _ depth: Double, at offset: Double) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: 0, now: t(offset), isSensorUnavailable: false))
    }

    private func depthMarks(_ events: [FreediveStateEngine.Event]) -> [Double] {
        events.compactMap { if case .depthMark(let m) = $0 { return m } else { return nil } }
    }

    private func timeMarks(_ events: [FreediveStateEngine.Event]) -> [Int] {
        events.compactMap { if case .diveTimeMark(let s) = $0 { return s } else { return nil } }
    }

    private func restAlerts(_ events: [FreediveStateEngine.Event]) -> [Int] {
        events.compactMap { if case .restTimeReached(let s) = $0 { return s } else { return nil } }
    }

    /// 수심 프로파일 한 번을 (시각, 수심) 목록으로 돌린다. 첫 두 tick이 잠수 시작 sustain이다.
    private func run(_ e: FreediveStateEngine, _ samples: [(Double, Double)]) -> [FreediveStateEngine.Event] {
        samples.flatMap { tick(e, $0.1, at: $0.0) }
    }

    // MARK: - 수심 표지

    func testDepthMarksFireOnceEachAndResetOnTheNextDive() async {
        let e = engine { $0.enableDepthIntervalAlert = true; $0.depthIntervalMeters = 5; $0.enableTargetAlarm = false }
        let dive1 = run(e, [(0, 2), (1, 2), (2, 4), (3, 5.1), (4, 8), (5, 10.2), (6, 16), (7, 12), (8, 16.5),
                            (9, 8), (10, 3), (11, 0.2), (12, 0.2), (13, 0.2)])
        XCTAssertEqual(depthMarks(dive1), [5, 10, 15])
        XCTAssertEqual(e.diveCount, 1)

        let dive2 = run(e, [(30, 2), (31, 2), (32, 5.5), (33, 7), (34, 3), (35, 0.2), (36, 0.2), (37, 0.2)])
        XCTAssertEqual(depthMarks(dive2), [5], "표지는 잠수 단위 — 다음 잠수에서 5 m가 다시 울린다")
    }

    /// 기존 목표 수심 알림은 복제하지 않는다 — 같은 깊이의 표지를 흡수한다.
    func testTargetAlertAbsorbsTheSameDepthMark() async {
        let e = engine { $0.enableDepthIntervalAlert = true; $0.depthIntervalMeters = 5
                         $0.enableTargetAlarm = true; $0.targetDepth = 10 }
        let events = run(e, [(0, 2), (1, 2), (2, 5.2), (3, 10.3), (4, 15.1)])
        XCTAssertEqual(depthMarks(events), [5, 15])
        XCTAssertEqual(events.filter { if case .targetDepthReached = $0 { return true }; return false }.count, 1)
        XCTAssertTrue(events.contains(.targetDepthReached(10)))
    }

    /// 휴식 부족 경고가 난 tick의 표지는 한 tick 미뤄진다(햅틱이 겹치지 않게).
    func testShortRestWarningDefersAMarkByOneTick() async {
        let e = engine { $0.enableDepthIntervalAlert = true; $0.depthIntervalMeters = 5
                         $0.enableTargetAlarm = false; $0.enableSurfaceIntervalWarning = true }
        _ = run(e, [(0, 2), (1, 2), (2, 4), (3, 4), (5, 4), (6, 0.2), (7, 0.2), (8, 0.2)])   // 짧은 첫 잠수
        XCTAssertEqual(e.diveCount, 1)
        // 곧바로 재하강 — 휴식 부족. 경고는 잠수가 3초·1.5 m를 채운 첫 tick(여기서 5 m 표지와 같은 tick)에 난다.
        _ = run(e, [(10, 2), (11, 2), (12, 3)])
        let warnTick = tick(e, 5.2, at: 13)
        XCTAssertTrue(warnTick.contains { if case .surfaceIntervalShort = $0 { return true }; return false })
        XCTAssertEqual(depthMarks(warnTick), [], "경고 tick에는 정보 알림 없음")
        XCTAssertEqual(depthMarks(tick(e, 6, at: 14)), [5], "다음 tick에 미뤄진 표지가 울린다")
    }

    /// (2.2 리뷰) 목표 근처 표지의 흡수는 **목표가 이미 울린 뒤**에만 — 엔진이 targetAlarmFiredThisDive를 정책에 넘긴다.
    ///   목표 30 m · 간격 10 ft(3.048 m): 30.0 m에서 목표가 울리고, 다음 tick의 100 ft(30.48 m) 표지는 흡수된다.
    func testTargetAnnouncedIsWiredIntoTheMarkAbsorption() async {
        let e = engine { $0.enableDepthIntervalAlert = true; $0.depthIntervalMeters = 3.048
                         $0.enableTargetAlarm = true; $0.targetDepth = 30 }
        let events = run(e, [(0, 2), (1, 2), (2, 29.9), (3, 30.2), (4, 30.6), (5, 31)])
        XCTAssertTrue(events.contains(.targetDepthReached(30)))
        let marks = depthMarks(events)
        XCTAssertEqual(marks.count, 1, "90 ft 표지 하나 — 100 ft 표지는 이미 울린 목표 30 m가 알렸다: \(marks)")
        XCTAssertEqual(marks.first ?? 0, 9 * 3.048, accuracy: 1e-9)
    }

    // MARK: - 크래시 재개

    private func resume(_ e: FreediveStateEngine, settings: FreediveSettings, now: Date, lastSurfaceAt: Date?,
                        subDives: [FreediveSubDive] = [], inProgress: FreediveStateEngine.InProgressDive? = nil) {
        e.resumeSession(.init(start: now.addingTimeInterval(-900), disciplineTag: "CWT", settings: settings,
                              lastSurfaceAt: lastSurfaceAt, subDives: subDives, inProgress: inProgress))
    }

    private func liveTick(_ e: FreediveStateEngine, _ depth: Double, _ now: Date, _ offset: Double) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: 0, now: now.addingTimeInterval(offset), isSensorUnavailable: false))
    }

    /// 재실행 뒤 같은 잠수를 이으면 크래시 전에 이미 지난 수심·시간 표지는 다시 울리지 않는다(DiveMarks.resumed 배선).
    func testResumedContinuingDiveDoesNotReplayPassedMarks() async {
        let now = Date()
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        s.enableTargetAlarm = false
        s.enableDepthIntervalAlert = true; s.depthIntervalMeters = 5
        s.enableDiveTimeAlert = true; s.diveTimeIntervalSec = 30
        let ip = FreediveStateEngine.InProgressDive(startedAt: now.addingTimeInterval(-40), maxDepth: 17,
                                                    lastSampleAt: now.addingTimeInterval(-3), samples: [2, 6, 11, 17],
                                                    isManual: false)
        let e = FreediveStateEngine(settings: FreediveSettings())
        resume(e, settings: s, now: now, lastSurfaceAt: nil, inProgress: ip)

        let first = liveTick(e, 18, now, 0)
        XCTAssertEqual(e.phase, .diving, "신선한 수심이 아직 잠수 깊이 — 같은 잠수를 잇는다")
        XCTAssertEqual(depthMarks(first), [], "15 m 표지는 크래시 전에 지났다")
        XCTAssertEqual(timeMarks(first), [], "30초 표지는 크래시 전에 지났다")
        XCTAssertEqual(depthMarks(liveTick(e, 20.2, now, 1)), [20], "새 표지는 정상대로")
        XCTAssertEqual(timeMarks((2...25).flatMap { liveTick(e, 21, now, Double($0)) }), [60])
    }

    /// 수면에서 재개: 재실행 전에 이미 휴식 알림 시각을 넘겼으면 울리지 않고, 아직이면 정상대로 한 번.
    func testResumeAtTheSurfaceLatchesAPassedRestAlert() async {
        let now = Date()
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        s.enableRestTimeAlert = true; s.restTimeAlertSec = 120
        var sub = FreediveSubDive(index: 1, maxDepth: 12, duration: 40, surfaceIntervalBefore: 0)

        sub.startedAt = now.addingTimeInterval(-240); sub.endedAt = now.addingTimeInterval(-200)
        let passed = FreediveStateEngine(settings: FreediveSettings())
        resume(passed, settings: s, now: now, lastSurfaceAt: now.addingTimeInterval(-200), subDives: [sub])
        XCTAssertEqual(restAlerts((0...30).flatMap { liveTick(passed, 0.1, now, Double($0)) }), [],
                       "재개 전에 이미 2:00을 넘겼다 — 크래시 전에 울렸을 수 있다")

        FreediveStateEngine.clearOrphanState()
        sub.startedAt = now.addingTimeInterval(-100); sub.endedAt = now.addingTimeInterval(-60)
        let pending = FreediveStateEngine(settings: FreediveSettings())
        resume(pending, settings: s, now: now, lastSurfaceAt: now.addingTimeInterval(-60), subDives: [sub])
        XCTAssertEqual(restAlerts((0...58).flatMap { liveTick(pending, 0.1, now, Double($0)) }), [])
        XCTAssertEqual(restAlerts((59...62).flatMap { liveTick(pending, 0.1, now, Double($0)) }), [120])
    }

    /// (2.2 리뷰) 재실행이 휴식 알림 시각보다 오래 걸려 resumeSession이 래치를 세웠는데 중단된 잠수가 이어지면,
    ///   그 잠수 뒤 휴식은 새 휴식이다 — 알림이 다시 한 번 울린다(resumeInterruptedDive가 래치를 푼다).
    func testContinuedInterruptedDiveRearmsTheRestAlert() async {
        let now = Date()
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        s.enableTargetAlarm = false
        s.enableRestTimeAlert = true; s.restTimeAlertSec = 30
        let ip = FreediveStateEngine.InProgressDive(startedAt: now.addingTimeInterval(-60), maxDepth: 15,
                                                    lastSampleAt: now.addingTimeInterval(-40), samples: [3, 9, 15],
                                                    isManual: false)
        let e = FreediveStateEngine(settings: FreediveSettings())
        resume(e, settings: s, now: now, lastSurfaceAt: nil, inProgress: ip)
        _ = liveTick(e, 14, now, 0)
        XCTAssertEqual(e.phase, .diving)
        _ = [(1, 5.0), (2, 0.2), (3, 0.2), (4, 0.2)].flatMap { liveTick(e, $0.1, now, Double($0.0)) }
        XCTAssertEqual(e.diveCount, 1, "이어진 잠수가 수면 복귀로 끝났다")
        XCTAssertEqual(restAlerts((5...40).flatMap { liveTick(e, 0.1, now, Double($0)) }), [30])
    }

    // MARK: - 경고 우선

    /// 모든 이벤트의 '정보 알림 미룸' 분류 — 목록에서 하나를 빼면(예: .blackoutRisk) 그 경고와 같은 tick에 표지가 울린다.
    ///   caseName은 default 없는 switch라, 이벤트가 늘면 이 테스트가 컴파일되지 않아 분류를 강제한다.
    func testEveryEventIsClassifiedForInformationalPreemption() async {
        typealias E = FreediveStateEngine.Event
        func caseName(_ e: E) -> String {
            switch e {
            case .diveStarted: return "diveStarted"
            case .diveEnded: return "diveEnded"
            case .targetDepthReached: return "targetDepthReached"
            case .diveTimeLimit: return "diveTimeLimit"
            case .blackoutRisk: return "blackoutRisk"
            case .surfaceIntervalShort: return "surfaceIntervalShort"
            case .sessionIdleEnd: return "sessionIdleEnd"
            case .sessionForceEnd: return "sessionForceEnd"
            case .sensorLost: return "sensorLost"
            case .depthMark: return "depthMark"
            case .diveTimeMark: return "diveTimeMark"
            case .restTimeReached: return "restTimeReached"
            }
        }
        let table: [(E, Bool)] = [
            (.diveStarted(index: 1), false),
            (.diveEnded(FreediveSubDive(index: 1, maxDepth: 10, duration: 30, surfaceIntervalBefore: 0)), false),
            (.targetDepthReached(30), false),
            (.diveTimeLimit(180), true),
            (.blackoutRisk, true),
            (.surfaceIntervalShort(elapsed: 60, recommended: 120), true),
            (.sessionIdleEnd, false),
            (.sessionForceEnd, false),
            (.sensorLost, true),
            (.depthMark(meters: 10), false),
            (.diveTimeMark(seconds: 30), false),
            (.restTimeReached(seconds: 120), false),
        ]
        XCTAssertEqual(Set(table.map { caseName($0.0) }).count, 12, "표가 모든 이벤트를 한 번씩 담는다")
        for (event, expected) in table {
            XCTAssertEqual(event.preemptsInformationalAlerts, expected, "\(caseName(event))")
        }
    }

    /// (2.2 리뷰) 수심을 기록하는 DYN에서 센서가 끊기면 뷰가 전체 화면 'NO DEPTH SENSOR'를 덮는다 — 그 동안 시간 표지는
    ///   판정하지 않고(소진하지 않음) 미룬다. 복귀하면 가장 최근 표지 하나만.
    func testDynamicTimeMarksWaitWhileTheDepthSensorIsLost() async {
        let e = engine({ $0.enableDiveTimeAlert = true; $0.diveTimeIntervalSec = 15 }, logTag: "DYN")
        e.startManualDive(now: t(0))
        let lost = (1...20).flatMap { e.tickManual(now: t(Double($0)), depth: 1.2, captureDepth: true, isSensorUnavailable: true) }
        XCTAssertTrue(lost.contains(.sensorLost))
        XCTAssertEqual(timeMarks(lost), [], "전체 화면 경고 동안 정보 알림 없음")
        XCTAssertEqual(timeMarks(e.tickManual(now: t(21), depth: 1.2, captureDepth: true)), [15], "복귀하면 미뤄진 표지 하나")
        XCTAssertEqual(timeMarks((22...31).flatMap { e.tickManual(now: t(Double($0)), depth: 1.2, captureDepth: true) }), [30])
    }

    // MARK: - 시간 표지

    func testDepthPathTimeMarksOnlyWhileSubmerged() async {
        let e = engine { $0.enableDiveTimeAlert = true; $0.diveTimeIntervalSec = 10 }
        var samples: [(Double, Double)] = [(0, 2), (1, 2)]
        for s in 2...28 { samples.append((Double(s), 5)) }
        samples += [(29, 0.2), (30, 0.2), (31, 0.2)]          // 30초 표지는 수면 확정 중 — 울리지 않는다
        let events = run(e, samples)
        XCTAssertEqual(timeMarks(events), [10, 20])
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.subDives.last?.duration, 29, "기록된 잠수 시간은 수면 도달 시점 — 30초 알림은 거짓이었을 것")
    }

    /// STA: 목표 시간 알림(뷰가 발화)과 겹치는 표지는 예약으로 소진.
    func testStaticSessionReservesTheTargetTime() async {
        let e = engine({ $0.enableDiveTimeAlert = true; $0.diveTimeIntervalSec = 15
                         $0.staTargetTime = 30; $0.enableTargetAlarm = true }, logTag: "STA")
        e.startManualDive(now: t(0))
        let events = (1...50).flatMap { e.tickManual(now: t(Double($0))) }
        XCTAssertEqual(timeMarks(events), [15, 45])
    }

    func testDynamicSessionTimeMarksHaveNoReservation() async {
        let e = engine({ $0.enableDiveTimeAlert = true; $0.diveTimeIntervalSec = 15
                         $0.staTargetTime = 30; $0.enableTargetAlarm = true }, logTag: "DYN")
        e.startManualDive(now: t(0))
        let events = (1...50).flatMap { e.tickManual(now: t(Double($0)), depth: 1.2, captureDepth: true) }
        XCTAssertEqual(timeMarks(events), [15, 30, 45])
        XCTAssertEqual(depthMarks(events), [], "DYN 수심은 수심 표지를 만들지 않는다")
    }

    // MARK: - 휴식 알림

    func testRestAlertFiresOncePerRestAndNeverBeforeTheFirstDive() async {
        let e = engine({ $0.enableRestTimeAlert = true; $0.restTimeAlertSec = 20 }, logTag: "STA")
        XCTAssertEqual(restAlerts((1...40).flatMap { e.tickManual(now: t(Double(-100 + $0))) }), [],
                       "첫 잠수 전에는 휴식 타이머가 없다")

        e.startManualDive(now: t(0))
        _ = e.endManualDive(now: t(10))
        XCTAssertEqual(restAlerts(e.tickManual(now: t(29))), [])
        XCTAssertEqual(restAlerts(e.tickManual(now: t(30))), [20])
        XCTAssertEqual(restAlerts((31...80).flatMap { e.tickManual(now: t(Double($0))) }), [], "휴식마다 한 번")

        // 탈락한 담금(3초 미만)은 휴식을 되돌린다 — 이미 울린 알림을 다시 울리지 않는다.
        e.startManualDive(now: t(90))
        _ = e.endManualDive(now: t(91))
        XCTAssertEqual(restAlerts((92...120).flatMap { e.tickManual(now: t(Double($0))) }), [])

        // 유효한 다음 잠수 후에는 다시 한 번.
        e.startManualDive(now: t(130))
        _ = e.endManualDive(now: t(160))
        XCTAssertEqual(restAlerts((161...185).flatMap { e.tickManual(now: t(Double($0))) }), [20])
    }

    func testRestAlertOnTheDepthPathSurface() async {
        let e = engine { $0.enableRestTimeAlert = true; $0.restTimeAlertSec = 30 }
        _ = run(e, [(0, 2), (1, 2), (2, 5), (5, 5), (8, 0.2), (9, 0.2), (10, 0.2)])   // 수면 복귀 t=8
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(restAlerts(tick(e, 0.1, at: 37)), [])
        XCTAssertEqual(restAlerts(tick(e, 0.1, at: 38)), [30])
        XCTAssertEqual(restAlerts(tick(e, 0.1, at: 60)), [])
    }

    /// (2.2 리뷰) 휴식 부족 경고가 켜져 있으면 휴식 알림은 권장 휴식(직전 잠수 × 배수)보다 먼저 울리지 않는다.
    ///   40초 홀드 × 2 = 1:20 — 사용자 타이머 0:30이 아니라 1:20에, 값도 1:20으로.
    func testRestAlertWaitsForTheRecommendedRestWhileTheShortRestWarningIsOn() async {
        let e = engine({ $0.enableRestTimeAlert = true; $0.restTimeAlertSec = 30
                         $0.enableSurfaceIntervalWarning = true
                         $0.surfaceIntervalMultiplier = 2; $0.minSurfaceInterval = 20 }, logTag: "STA")
        e.startManualDive(now: t(0))
        _ = e.endManualDive(now: t(40))
        XCTAssertEqual(restAlerts((41...119).flatMap { e.tickManual(now: t(Double($0))) }), [],
                       "권장 휴식 전에 울리면 그 신호를 믿고 내려간 다이버가 곧바로 휴식 부족 경고를 받는다")
        XCTAssertEqual(restAlerts(e.tickManual(now: t(120))), [80])

        // 경고를 끄면 사용자 타이머 그대로(CO₂ 테이블 등).
        let off = engine({ $0.enableRestTimeAlert = true; $0.restTimeAlertSec = 30
                           $0.surfaceIntervalMultiplier = 2; $0.minSurfaceInterval = 20 }, logTag: "STA")
        off.startManualDive(now: t(0))
        _ = off.endManualDive(now: t(40))
        XCTAssertEqual(restAlerts((41...69).flatMap { off.tickManual(now: t(Double($0))) }), [])
        XCTAssertEqual(restAlerts(off.tickManual(now: t(70))), [30])
    }

    // MARK: - 기본값

    /// 기본 설정(전부 꺼짐)에서는 새 이벤트가 하나도 없다 — 기존 동작 그대로.
    func testDefaultSettingsEmitNoInformationalEvents() async {
        let e = FreediveStateEngine(settings: FreediveSettings())
        e.startSession()
        var samples: [(Double, Double)] = [(0, 2), (1, 2)]
        for s in 2...70 { samples.append((Double(s), min(25, Double(s)))) }
        samples += [(71, 0.2), (72, 0.2), (73, 0.2)]
        for s in 74...400 { samples.append((Double(s), 0.1)) }
        let events = run(e, samples)
        XCTAssertEqual(depthMarks(events), [])
        XCTAssertEqual(timeMarks(events), [])
        XCTAssertEqual(restAlerts(events), [])
        XCTAssertFalse(events.contains(.targetDepthReached(30)), "기본 목표 30 m에 닿지 않은 잠수")
    }
}
