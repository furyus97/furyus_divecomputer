//
//  SafetyStopAfterDecoTests.swift
//  watch Watch AppTests
//
//  감압 정지를 마친 다이브의 안전정지 — AlarmEngine.safetyStopAfterDecoPolicy 한 줄이 정한다.
//
//    .fullStop               감압 정지 시간을 인정하지 않는다(의무가 풀리면 3:00부터).
//    .creditShallowDecoTime  감압 의무 중 1.5~6.0 m에서 관측한 초를 3분에서 뺀다(기본).
//    .subsumedByDeco         그 시간이 60초 이상이면 안전정지를 요구하지 않는다.
//
//  감압 엔진·스케줄·NDL·조직은 이 규칙과 무관하다 — 바뀌는 것은 권고 정지의 안내뿐이다.
//  실제 AlarmEngine을 1 Hz로 몰고, 오너 프로파일(30 m / 18분, GF 40/80)은 실제 DecoEngine으로 스케줄을 만든다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SafetyStopAfterDecoTests: XCTestCase {

    // MARK: - 드라이버

    /// AlarmEngine을 1초 틱으로 몬다. 햅틱 시계는 틱마다 1초씩 가는 가짜 시계다 — 실시간으로 몰면 3초 debounce가
    /// 같은 키의 '정지 시작'과 '정지 완료' 햅틱을 하나로 삼킨다.
    @MainActor
    private final class Driver {
        let e = AlarmEngine()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var maxDepth = 0.0
        var seconds = 100
        var lastDepth = 0.0
        var haptics: [HapticEvent] = []
        var overlayEverShown = false
        var bannerMessages = Set<String>()
        var phases: [SafetyStopState.Phase] = []

        init(policy: SafetyStopAfterDecoPolicy) {
            e.reset()
            e.afterDecoPolicy = policy
            e.clock = { [unowned self] in self.now }
        }

        func tick(_ depth: Double, deco: Bool = false, phase: DivePhaseV2 = .diving, isDiving: Bool = true,
                  ceiling: Double = 0) {
            now = now.addingTimeInterval(1)
            seconds += 1
            maxDepth = max(maxDepth, depth)
            var i = AlarmInput()
            i.depth = depth
            i.calcDepth = depth
            i.bypassSnapDepth = depth
            i.decoRequired = deco
            i.ceiling = ceiling
            i.ndl = deco ? 0 : 99
            i.isDiving = isDiving
            i.maxDepthReached = maxDepth
            i.diveSeconds = seconds
            i.phase = phase
            e.tick(i)
            lastDepth = depth
            haptics.append(contentsOf: e.hapticQueue)
            if e.safetyStop.showOverlay { overlayEverShown = true }
            bannerMessages.insert(e.bannerState.message)
            phases.append(e.safetyStop.phase)
        }

        func hold(_ depth: Double, deco: Bool = false, ticks: Int, ceiling: Double = 0) {
            for _ in 0..<ticks { tick(depth, deco: deco, ceiling: ceiling) }
        }

        var ceilingCriticalActive: Bool { e.activeAlarms.contains { $0.type == .deco && $0.level == .critical } }

        var stopHaptics: [HapticEvent] { haptics.filter { $0.alarmType == .safetyStop } }
        var decoDoneCues: [HapticEvent] { haptics.filter { $0.alarmType == .deco && $0.level == .info } }
        var remaining: Int { e.safetyStop.remainingSeconds }
        var isCounting: Bool { if case .counting = e.safetyStop.phase { return true }; return false }
        /// 화면의 `safetyStopPlanned`(요구됨 && 미완료)와 같은 값.
        var stopOutstanding: Bool { e.safetyStop.isRequired && !e.safetyStop.isCompleted }
    }

    private static let allPolicies: [SafetyStopAfterDecoPolicy] = [.fullStop, .creditShallowDecoTime, .subsumedByDeco]

    private func completeBanner() -> String { "alarm.safety_stop_complete".localized }

    /// 30 m로 무장한 뒤, 3.0 m에서 감압 의무를 `decoTicks`초 겪는다(의무는 아직 풀리지 않았다).
    private func armedThenDecoAtThreeMetres(policy: SafetyStopAfterDecoPolicy, decoTicks: Int) -> Driver {
        let d = Driver(policy: policy)
        d.tick(30.0, deco: true)
        d.hold(12.0, deco: true, ticks: 3)
        d.hold(3.0, deco: true, ticks: decoTicks)
        return d
    }

    // MARK: - 기본 정책

    /// 운영이 쓰는 정책은 상수 한 줄이고, 엔진은 그 값을 그대로 따른다.
    func testTheShippingPolicyIsTheCreditPolicyAndIsChosenOnOneLine() async throws {
        XCTAssertEqual(AlarmEngine.safetyStopAfterDecoPolicy, .creditShallowDecoTime)
        XCTAssertEqual(AlarmEngine().afterDecoPolicy, AlarmEngine.safetyStopAfterDecoPolicy,
                       "엔진이 상수와 다른 정책으로 시작한다 — 한 줄로 고를 수 없다")
        let src = compact(try source("watch Watch App/AlarmEngine.swift"))
        XCTAssertEqual(count("static let safetyStopAfterDecoPolicy: SafetyStopAfterDecoPolicy = ", in: src), 1)
        XCTAssertEqual(count("var afterDecoPolicy: SafetyStopAfterDecoPolicy = AlarmEngine.safetyStopAfterDecoPolicy", in: src), 1)
        XCTAssertEqual(count("afterDecoPolicy = ", in: src), 0, "엔진 안에서 정책을 다시 쓰는 곳이 생겼다")
    }

    // MARK: - 순수 규칙 표

    func testShallowDecoSecondTable() {
        // (수심, 감압 의무, 기대) — 구간은 1.5 m 이상 6.0 m 이하, 감압 의무 중에만.
        let rows: [(Double, Bool, Bool)] = [
            (0.5, true, false), (1.49, true, false), (1.5, true, true), (2.8, true, true), (3.0, true, true),
            (5.0, true, true), (6.0, true, true), (6.01, true, false), (9.0, true, false), (12.0, true, false),
            (3.0, false, false), (6.0, false, false), (.nan, true, false), (.infinity, true, false),
        ]
        func counts(_ policy: SafetyStopAfterDecoPolicy, _ depth: Double, _ deco: Bool, ceiling: Double = 0,
                    reference: Double? = nil, violation: Bool = false) -> Bool {
            SafetyStopAfterDecoRule.countsShallowDecoSecond(policy: policy, depth: depth, decoRequired: deco,
                                                            ceiling: ceiling, ceilingReferenceDepth: reference ?? depth,
                                                            ceilingViolationActive: violation)
        }
        for policy in [SafetyStopAfterDecoPolicy.creditShallowDecoTime, .subsumedByDeco] {
            for (depth, deco, expected) in rows {
                XCTAssertEqual(counts(policy, depth, deco), expected, "\(policy) depth=\(depth) deco=\(deco)")
            }
            // 천장보다 얕은 초, 천장 위반 경보가 서 있는 초는 감압 정지 시간이 아니다.
            // (수심, 천장, 천장 비교 수심, 경보, 기대)
            let ceilingRows: [(Double, Double, Double, Bool, Bool)] = [
                (2.0, 3.0, 2.0, false, false), (2.99, 3.0, 2.99, false, false), (3.0, 3.0, 3.0, false, true),
                (3.0, 2.4, 3.0, false, true), (2.0, 0.0, 2.0, false, true), (5.0, 4.5, 5.0, false, true),
                (3.0, 2.4, 3.0, true, false), (2.0, 0.0, 2.0, true, false),
                (3.0, .nan, 3.0, false, false), (3.0, 2.4, .nan, false, false),
                // 표시 수심은 구간 안이어도 천장 비교 수심(bypassSnapDepth)이 천장보다 얕으면 세지 않는다.
                (3.0, 2.8, 2.5, false, false),
            ]
            for (depth, ceiling, reference, violation, expected) in ceilingRows {
                XCTAssertEqual(counts(policy, depth, true, ceiling: ceiling, reference: reference, violation: violation), expected,
                               "\(policy) depth=\(depth) ceiling=\(ceiling) ref=\(reference) violation=\(violation)")
            }
        }
        for (depth, deco, _) in rows {
            XCTAssertFalse(counts(.fullStop, depth, deco), "fullStop은 감압 정지 시간을 세지 않는다 — depth=\(depth)")
        }
        // 구간의 두 끝은 새 숫자가 아니라 기존 경계다.
        XCTAssertEqual(DiveThresholds.shallowestDecoStopZoneFloor, 1.5)
        XCTAssertEqual(DiveThresholds.shallowestDecoStopZoneFloor,
                       DiveThresholds.decoShallowestStopDepth - DiveThresholds.decoStopZoneHalfWidth)
        XCTAssertEqual(DiveThresholds.safetyStopEntryDepth, 6.0)
    }

    func testStartSecondsTableForTheThreePolicies() {
        // (인정 초, fullStop, creditShallowDecoTime, subsumedByDeco)
        let rows: [(Int, Int, Int, Int)] = [
            (-5, 180, 180, 180), (0, 180, 180, 180), (1, 180, 179, 180), (59, 180, 121, 180),
            (60, 180, 120, 0), (61, 180, 119, 0), (120, 180, 60, 0), (179, 180, 1, 0),
            (180, 180, 0, 0), (192, 180, 0, 0), (3600, 180, 0, 0),
        ]
        for (credit, full, credited, subsumed) in rows {
            XCTAssertEqual(SafetyStopAfterDecoRule.startSeconds(policy: .fullStop, shallowDecoSeconds: credit, totalSeconds: 180),
                           full, "fullStop credit=\(credit)")
            XCTAssertEqual(SafetyStopAfterDecoRule.startSeconds(policy: .creditShallowDecoTime, shallowDecoSeconds: credit, totalSeconds: 180),
                           credited, "credit credit=\(credit)")
            XCTAssertEqual(SafetyStopAfterDecoRule.startSeconds(policy: .subsumedByDeco, shallowDecoSeconds: credit, totalSeconds: 180),
                           subsumed, "subsumed credit=\(credit)")
        }
        XCTAssertEqual(SafetyStopState().totalSeconds, 180, "안전정지 전체 시간이 3분이 아니다")
        XCTAssertEqual(DiveThresholds.safetyStopDecoSubsumeSec, 60)
    }

    func testZoneAndNominalDepthTable() {
        XCTAssertEqual(SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: false), 3.0)
        XCTAssertEqual(SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: false),
                       DiveThresholds.safetyStopDepthRange.lowerBound)
        XCTAssertEqual(SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: true), 1.5)
        XCTAssertEqual(SafetyStopAfterDecoRule.nominalDepth(continuesFromDecoStop: false), 5.0)
        XCTAssertEqual(SafetyStopAfterDecoRule.nominalDepth(continuesFromDecoStop: true), 3.0)

        var state = SafetyStopState()
        XCTAssertEqual(state.zoneLowerBound, 3.0)
        XCTAssertEqual(state.nominalDepth, 5.0)
        state.continuesFromDecoStop = true
        XCTAssertEqual(state.zoneLowerBound, 1.5)
        XCTAssertEqual(state.nominalDepth, 3.0)

        // 감압 정지에서 이어지는 정지는 시간 인정 정책에서만, 의무가 풀린 수심이 3 m 정지 구간(1.5~4.5 m) 안이고
        // 그 구간에서 30초 이상 인정받았을 때만. (정책, 풀린 수심, 구간 인정 초, 기대)
        let rows: [(SafetyStopAfterDecoPolicy, Double, Int, Bool)] = [
            (.fullStop, 3.0, 0, false), (.fullStop, 3.0, 90, false),
            (.creditShallowDecoTime, 3.0, 0, false), (.creditShallowDecoTime, 3.0, 1, false),
            (.creditShallowDecoTime, 3.0, 29, false), (.creditShallowDecoTime, 3.0, 30, true),
            (.creditShallowDecoTime, 3.0, 90, true), (.creditShallowDecoTime, 2.8, 90, true),
            (.creditShallowDecoTime, 1.5, 30, true), (.creditShallowDecoTime, 1.49, 120, false),
            (.creditShallowDecoTime, 4.5, 30, true), (.creditShallowDecoTime, 4.51, 120, false),
            (.creditShallowDecoTime, 5.1, 120, false), (.creditShallowDecoTime, 6.0, 120, false),
            (.creditShallowDecoTime, .nan, 90, false), (.creditShallowDecoTime, .infinity, 90, false),
            (.subsumedByDeco, 3.0, 0, false), (.subsumedByDeco, 3.0, 90, false),
        ]
        for (policy, depth, band, expected) in rows {
            XCTAssertEqual(SafetyStopAfterDecoRule.continuesFromDecoStop(policy: policy, clearingDepth: depth,
                                                                         shallowStopBandSeconds: band),
                           expected, "\(policy) depth=\(depth) band=\(band)")
        }
        XCTAssertEqual(DiveThresholds.shallowestDecoStopZoneTop,
                       DiveThresholds.decoShallowestStopDepth + DiveThresholds.decoStopZoneHalfWidth)
        XCTAssertEqual(DiveThresholds.safetyStopContinuesFromDecoMinSec, 30)
    }

    func testRedescentTable() {
        let rows: [(Double, Bool)] = [(0, false), (5.0, false), (6.5, false), (7.5, false), (10.0, false),
                                      (10.01, true), (12.0, true), (40.0, true), (.nan, false)]
        for (depth, expected) in rows {
            XCTAssertEqual(SafetyStopAfterDecoRule.redescentClearsCredit(depth: depth), expected, "depth=\(depth)")
        }
        XCTAssertEqual(DiveThresholds.safetyStopMinDiveDepth, 10.0)
    }

    func testDecoClearedCueTable() {
        for cleared in [false, true] {
            for diving in [false, true] {
                for outstanding in [false, true] {
                    for depth in [0.0, 0.99, 1.0, 3.0, 12.0] {
                        let expected = cleared && diving && !outstanding && depth >= 1.0
                        XCTAssertEqual(SafetyStopAfterDecoRule.decoClearedCueFires(decoJustCleared: cleared,
                                                                                   phaseIsDiving: diving,
                                                                                   depth: depth,
                                                                                   stopOutstanding: outstanding),
                                       expected, "cleared=\(cleared) diving=\(diving) outstanding=\(outstanding) depth=\(depth)")
                    }
                }
            }
        }
    }

    func testEndVerdictTable() {
        XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: true), .completed)
        XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: false), .skipped)
        XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: nil), .notApplicable)
    }

    // MARK: - 세 정책 표(실제 엔진)

    /// 3.0 m에서 감압 의무를 N초 겪은 뒤 의무가 풀리고 같은 수심에 머문다.
    /// 기대: (정책, N) → 풀린 뒤 4틱째의 상태.
    func testEachPolicyAfterDecoAtTheThreeMetreStop() async {
        enum Expect: Equatable { case counting(Int), completedSilently, exempt }
        // 풀린 뒤 4틱: 시간 인정은 풀린 틱에 바로 시작해 3초를 센다(180 − N − 3).
        //   fullStop·미달 대체는 진입 히스테리시스 2틱 뒤 3:00에서 시작해 2초를 센다(178).
        let rows: [(SafetyStopAfterDecoPolicy, Int, Expect)] = [
            (.fullStop, 30, .counting(178)), (.fullStop, 60, .counting(178)), (.fullStop, 200, .counting(178)),
            (.creditShallowDecoTime, 30, .counting(147)), (.creditShallowDecoTime, 60, .counting(117)),
            (.creditShallowDecoTime, 100, .counting(77)), (.creditShallowDecoTime, 179, .completedSilently),
            (.creditShallowDecoTime, 180, .completedSilently), (.creditShallowDecoTime, 200, .completedSilently),
            (.subsumedByDeco, 30, .counting(178)), (.subsumedByDeco, 59, .counting(178)),
            (.subsumedByDeco, 60, .exempt), (.subsumedByDeco, 200, .exempt),
        ]
        for (policy, n, expected) in rows {
            let d = armedThenDecoAtThreeMetres(policy: policy, decoTicks: n)
            d.hold(3.0, deco: false, ticks: 4)
            let ss = d.e.safetyStop
            switch expected {
            case .counting(let r):
                XCTAssertEqual(ss.phase, .counting(r), "\(policy) N=\(n)")
                XCTAssertFalse(ss.satisfiedByDeco, "\(policy) N=\(n)")
            case .completedSilently:
                // N=179는 3:00에서 1초가 남아 한 틱 세고 끝난다 — 그 경우만 완료 배너가 뜬다.
                XCTAssertEqual(ss.phase, .completed, "\(policy) N=\(n)")
                XCTAssertEqual(ss.loggableCompletion, true, "\(policy) N=\(n)")
                XCTAssertEqual(ss.satisfiedByDeco, n >= 180, "\(policy) N=\(n)")
            case .exempt:
                XCTAssertEqual(ss.phase, .inactive, "\(policy) N=\(n)")
                XCTAssertTrue(ss.satisfiedByDeco, "\(policy) N=\(n)")
                XCTAssertFalse(ss.isRequired, "\(policy) N=\(n): 대체된 정지가 아직 요구된다")
                XCTAssertNil(ss.loggableCompletion, "\(policy) N=\(n)")
            }
        }
    }

    // MARK: - 시간 인정(기본): 다 채운 정지는 조용히 끝난다

    func testAFullyCreditedStopEndsWithoutOverlayBannerOrStopHaptic() async {
        let d = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 200)
        // 의무가 아직 남아 있어도 3분을 채운 순간 정지는 끝난 것이다 — 풀리는 순간 예정 정지가 다시 뜨지 않게.
        XCTAssertEqual(d.e.safetyStop.phase, .completed)
        XCTAssertTrue(d.e.safetyStop.satisfiedByDeco)
        XCTAssertFalse(d.stopOutstanding)
        XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 200)

        d.hold(3.0, deco: false, ticks: 30)
        XCTAssertFalse(d.overlayEverShown, "감압 정지가 채운 정지에 카운트다운 카드가 떴다")
        XCTAssertTrue(d.stopHaptics.isEmpty, "감압 정지가 채운 정지에 안전정지 햅틱이 났다: \(d.stopHaptics)")
        XCTAssertFalse(d.e.safetyStop.showCompleteBanner)
        XCTAssertFalse(d.bannerMessages.contains(completeBanner()), "본 적 없는 카운트다운의 '완료' 배너가 떴다")
        XCTAssertFalse(d.phases.contains { if case .counting = $0 { return true }; return false },
                       "다 채운 정지가 카운트다운을 거쳤다")
        XCTAssertEqual(d.e.safetyStop.loggableCompletion, true)
    }

    /// 의무가 풀린 틱에 남은 정지가 없으면 '감압 끝' 신호 한 번(.strong → 뷰가 .success로 재생).
    func testDecoClearedCueFiresOnceWhenNoStopRemains() async throws {
        for policy in [SafetyStopAfterDecoPolicy.creditShallowDecoTime, .subsumedByDeco] {
            let d = armedThenDecoAtThreeMetres(policy: policy, decoTicks: 200)
            XCTAssertTrue(d.decoDoneCues.isEmpty, "\(policy): 의무가 풀리기 전에 신호가 났다")
            d.tick(3.0, deco: false)
            XCTAssertEqual(d.decoDoneCues, [HapticEvent(alarmType: .deco, level: .info, pattern: .strong)], "\(policy)")
            d.hold(3.0, deco: false, ticks: 30)
            XCTAssertEqual(d.decoDoneCues.count, 1, "\(policy): 신호가 한 번이 아니다")
        }
        let view = try source("watch Watch App/DiveMainView.swift")
        let strong = try XCTUnwrap(view.range(of: "case .strong:"))
        XCTAssertTrue(view[strong.upperBound...].prefix(60).contains("playHaptic(.success)"),
                      ".strong 패턴이 .success로 재생되지 않는다")
    }

    func testDecoClearedCueDoesNotFireWhenAStopRemainsOrAtTheSurface() async {
        // 남은 정지가 있으면 그 정지의 시작 진동이 대신한다.
        let partial = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 60)
        partial.hold(3.0, deco: false, ticks: 5)
        XCTAssertTrue(partial.decoDoneCues.isEmpty)
        XCTAssertEqual(partial.stopHaptics, [HapticEvent(alarmType: .safetyStop, level: .info, pattern: .single)])

        // fullStop은 정지가 남는다 — 지금까지와 같이 2틱 뒤 시작 진동만.
        let full = armedThenDecoAtThreeMetres(policy: .fullStop, decoTicks: 200)
        full.hold(3.0, deco: false, ticks: 5)
        XCTAssertTrue(full.decoDoneCues.isEmpty)
        XCTAssertEqual(full.stopHaptics, [HapticEvent(alarmType: .safetyStop, level: .info, pattern: .single)])

        // 수면(1 m 미만)과 surfacing에서는 내지 않는다.
        let surface = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 200)
        surface.hold(0.6, deco: true, ticks: 3)
        surface.hold(0.6, deco: false, ticks: 3)
        XCTAssertTrue(surface.decoDoneCues.isEmpty, "수면에서 '감압 끝' 진동이 났다")

        let surfacing = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 200)
        surfacing.tick(2.0, deco: true, phase: .surfacing)
        surfacing.tick(2.0, deco: false, phase: .surfacing)
        XCTAssertTrue(surfacing.decoDoneCues.isEmpty, "surfacing에서 '감압 끝' 진동이 났다")
    }

    // MARK: - 시간 인정(기본): 남은 시간은 3 m 정지에서 이어 센다

    func testAOneMinuteThreeMetreDecoLeavesAboutTwoMinutesCountedAtTheStop() async {
        let d = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 60)
        XCTAssertEqual(d.e.safetyStop.phase, .pending)
        XCTAssertFalse(d.overlayEverShown)

        // 의무가 풀린 틱(엔진이 그것을 보는 틱)에 바로 센다 — 카드도 같은 틱에.
        d.tick(3.0, deco: false)
        XCTAssertEqual(d.e.safetyStop.phase, .counting(120))
        XCTAssertTrue(d.e.safetyStop.showOverlay, "감압 카드가 내려간 자리에 정지 카드가 바로 이어지지 않는다")
        XCTAssertTrue(d.e.safetyStop.continuesFromDecoStop)
        XCTAssertEqual(d.e.safetyStop.zoneLowerBound, 1.5)
        XCTAssertEqual(d.e.safetyStop.nominalDepth, 3.0, "3 m 정지에 있는 다이버에게 5 m를 말한다")

        // 3 m 정지에서 ±0.4 m 흔들린다(2.6~3.4 m) — 한 틱도 얼지 않고, 카드가 내려가지 않고, 주의 햅틱이 없다.
        var expected = 120
        for k in 0..<119 {
            d.tick(3.0 + 0.4 * sin(Double(k) / 3.0), deco: false)
            expected -= 1
            XCTAssertEqual(d.remaining, expected, "k=\(k): 3 m 정지에서 카운트다운이 얼었다")
            XCTAssertTrue(d.e.safetyStop.showOverlay, "k=\(k): 정지 카드가 내려갔다")
        }
        XCTAssertEqual(d.remaining, 1)
        d.tick(2.7, deco: false)
        XCTAssertEqual(d.e.safetyStop.phase, .completed)
        XCTAssertFalse(d.e.safetyStop.satisfiedByDeco, "센 정지는 완료 신호를 낸다")
        XCTAssertEqual(d.stopHaptics, [HapticEvent(alarmType: .safetyStop, level: .info, pattern: .single),
                                       HapticEvent(alarmType: .safetyStop, level: .info, pattern: .strong)],
                       "시작 한 번·완료 한 번 말고 다른 안전정지 햅틱이 났다(너무 얕음 주의 등)")
        XCTAssertFalse(d.haptics.contains { $0.alarmType == .safetyStop && $0.level >= .caution })
        XCTAssertEqual(d.e.safetyStop.loggableCompletion, true)
    }

    /// 같은 흔들림을 fullStop으로 몰면 지금까지의 동작이 나온다 — 3.0 m 아래에서 얼고 카드가 깜빡인다.
    func testTheSameHoverUnderFullStopFreezesBelowThreeMetres() async {
        let d = armedThenDecoAtThreeMetres(policy: .fullStop, decoTicks: 60)
        d.hold(3.0, deco: false, ticks: 2)
        XCTAssertEqual(d.e.safetyStop.phase, .counting(180), "fullStop은 의무가 풀린 2틱 뒤 3:00부터 센다")
        XCTAssertEqual(d.e.safetyStop.zoneLowerBound, 3.0)
        XCTAssertEqual(d.e.safetyStop.nominalDepth, 5.0)
        var overlayDrops = 0
        for k in 0..<119 {
            let before = d.e.safetyStop.showOverlay
            d.tick(3.0 + 0.4 * sin(Double(k) / 3.0), deco: false)
            if before && !d.e.safetyStop.showOverlay { overlayDrops += 1 }
        }
        XCTAssertGreaterThan(d.remaining, 180 - 119, "fullStop인데 3.0 m 아래에서 얼지 않았다")
        XCTAssertGreaterThan(overlayDrops, 0, "fullStop인데 카드가 한 번도 내려가지 않았다")
    }

    /// 이어지는 정지도 그 구간(1.5 m)보다 얕아지면 얼고, 6 m보다 깊어지면 멈춘다.
    func testTheContinuingStopStillFreezesAboveItsOwnZoneAndPausesBelowSixMetres() async {
        let d = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 60)
        d.hold(3.0, deco: false, ticks: 11)
        XCTAssertEqual(d.remaining, 110)
        d.hold(1.49, deco: false, ticks: 5)
        XCTAssertEqual(d.remaining, 110, "정지 구간(1.5 m)보다 얕은데 카운트다운이 갔다")
        XCTAssertFalse(d.e.safetyStop.showOverlay)
        d.hold(1.5, deco: false, ticks: 3)
        XCTAssertEqual(d.remaining, 107, "1.5 m는 3 m 감압 정지의 정지 구간이다")
        d.hold(6.5, deco: false, ticks: 4)
        guard case .paused(107) = d.e.safetyStop.phase else {
            return XCTFail("6 m 초과 이탈이 일시정지로 가지 않았다: \(d.e.safetyStop.phase)")
        }
        // 복귀 배너는 그 정지의 수심(3 m)을 말한다 — 5 m를 말하면 3 m 정지에 있던 다이버를 더 깊이 보낸다.
        let unit = WatchSettingsManager.shared.settings.depthUnit
        XCTAssertEqual(d.e.bannerState.message,
                       String(format: "alarm.safety_stop_return_fmt".localized,
                              AlarmDepthText.token(meters: 3.0, unit: unit), 1, 47))

        // 보통 정지의 복귀 배너는 지금까지처럼 5 m다.
        let plain = Driver(policy: .creditShallowDecoTime)
        plain.tick(25.0)
        plain.hold(5.0, ticks: 12)
        plain.hold(6.5, ticks: 4)
        XCTAssertEqual(plain.e.bannerState.message,
                       String(format: "alarm.safety_stop_return_fmt".localized,
                              AlarmDepthText.token(meters: 5.0, unit: unit), 2, 50))
    }

    // MARK: - 감압이 깊은 곳에서 풀리면 지금까지와 같다

    func testDecoClearedAtTwelveMetresStillAsksForTheFullThreeMinutesAtFive() async {
        for policy in Self.allPolicies {
            let d = Driver(policy: policy)
            d.tick(30.0, deco: true)
            d.hold(12.0, deco: true, ticks: 200)
            XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 0, "\(policy): 12 m의 감압 시간이 얕은 정지 시간으로 세졌다")
            d.hold(12.0, deco: false, ticks: 5)
            XCTAssertEqual(d.e.safetyStop.phase, .pending, "\(policy)")
            XCTAssertTrue(d.decoDoneCues.isEmpty, "\(policy): 정지가 남았는데 '감압 끝' 진동이 났다")
            d.tick(5.0)
            XCTAssertEqual(d.e.safetyStop.phase, .pending, "\(policy): 진입 히스테리시스(2틱)가 사라졌다")
            d.tick(5.0)
            XCTAssertEqual(d.e.safetyStop.phase, .counting(180), "\(policy)")
            XCTAssertFalse(d.e.safetyStop.continuesFromDecoStop, "\(policy)")
            XCTAssertEqual(d.e.safetyStop.zoneLowerBound, 3.0, "\(policy)")
            XCTAssertEqual(d.e.safetyStop.nominalDepth, 5.0, "\(policy)")
            d.hold(5.0, ticks: 180)
            XCTAssertEqual(d.e.safetyStop.phase, .completed, "\(policy)")
            XCTAssertFalse(d.e.safetyStop.satisfiedByDeco, "\(policy)")
        }
    }

    // MARK: - 재하강

    func testRedescentPastTenMetresRearmsAFullStopAndHoveringAtSixAndAHalfDoesNot() async {
        for policy in [SafetyStopAfterDecoPolicy.creditShallowDecoTime, .subsumedByDeco] {
            let d = armedThenDecoAtThreeMetres(policy: policy, decoTicks: 200)
            d.hold(3.0, deco: false, ticks: 5)
            XCTAssertFalse(d.stopOutstanding, "\(policy): 전제 — 감압 정지가 정지를 채웠다")
            let hapticsBefore = d.haptics.count

            // 6.5 m에서 서성인다(6 m 감압 정지 구간 안) — 되살아나지 않는다.
            d.hold(6.5, ticks: 20)
            XCTAssertFalse(d.stopOutstanding, "\(policy): 6.5 m에서 정지가 되살아났다")
            XCTAssertTrue(d.e.safetyStop.satisfiedByDeco, "\(policy)")
            XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 200, "\(policy): 6.5 m에서 인정 시간이 지워졌다")
            d.hold(10.0, ticks: 5)
            XCTAssertFalse(d.stopOutstanding, "\(policy): 10.0 m는 아직 재하강이 아니다")
            XCTAssertEqual(d.haptics.count, hapticsBefore, "\(policy): 서성이는 동안 햅틱이 났다")

            // 10 m를 넘는다 — 인정 시간이 지워지고 3분을 다시 요구한다.
            d.hold(10.5, ticks: 2)
            XCTAssertEqual(d.e.safetyStop.phase, .pending, "\(policy): 10 m 초과 재하강이 정지를 되살리지 않았다")
            XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 0, "\(policy)")
            XCTAssertFalse(d.e.safetyStop.satisfiedByDeco, "\(policy)")
            d.hold(5.0, ticks: 2)
            XCTAssertEqual(d.e.safetyStop.phase, .counting(180), "\(policy): 재하강 뒤의 정지가 3:00이 아니다")
            XCTAssertEqual(d.e.safetyStop.zoneLowerBound, 3.0, "\(policy)")
        }
    }

    /// 인정 시간으로 줄어든 정지를 세어 끝낸 뒤에는 보통 정지처럼 6 m 초과 재하강이 정지를 되살리고, 인정 시간은 10 m까지 남는다.
    func testACountedContinuingStopFollowsTheOrdinarySixMetreReset() async {
        let d = armedThenDecoAtThreeMetres(policy: .creditShallowDecoTime, decoTicks: 60)
        d.hold(3.0, deco: false, ticks: 121)
        XCTAssertEqual(d.e.safetyStop.phase, .completed)
        d.hold(7.0, ticks: 2)
        XCTAssertEqual(d.e.safetyStop.phase, .pending)
        d.hold(5.0, ticks: 2)
        XCTAssertEqual(d.e.safetyStop.phase, .counting(120), "10 m를 넘지 않았는데 인정 시간이 지워졌다")
    }

    // MARK: - 천장 위반은 감압 정지 시간이 아니다

    /// 천장보다 얕은 초와 천장 위반 경보(CRITICAL)가 서 있는 초는 안전정지에서 빼지 않는다 — 빼면 천장 위반이 안전정지를 채운다.
    /// 6 m 정지를 건너뛰고 2.0 m에서 기다린 다이버는 위반한 120초만큼 안전정지를 덜 받으면 안 된다.
    func testCeilingViolationSecondsAreNotCreditedTowardTheSafetyStop() async {
        let d = Driver(policy: .creditShallowDecoTime)
        d.tick(30.0, deco: true, ceiling: 9.0)
        d.hold(12.0, deco: true, ticks: 3, ceiling: 6.0)
        // 천장(3.5 m)보다 얕은 2.0 m.
        d.hold(2.0, deco: true, ticks: 90, ceiling: 3.5)
        XCTAssertTrue(d.ceilingCriticalActive, "시나리오 불성립: 천장 위반 경보가 서지 않았다")
        XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 0, "천장보다 얕은 초를 감압 정지 시간으로 셌다")
        // 천장이 2.0 m 위로 풀렸지만 경보는 천장 + 0.5 m까지 내려와야 풀린다 — 경보가 서 있는 동안은 세지 않는다.
        d.hold(2.0, deco: true, ticks: 30, ceiling: 1.8)
        XCTAssertTrue(d.ceilingCriticalActive, "시나리오 불성립: 경보가 히스테리시스 전에 풀렸다")
        XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 0, "천장 위반 경보가 서 있는 초를 감압 정지 시간으로 셌다")
        // 3 m로 내려가 경보가 풀린 틱부터 센다.
        d.hold(3.0, deco: true, ticks: 60, ceiling: 1.8)
        XCTAssertFalse(d.ceilingCriticalActive)
        XCTAssertEqual(d.e.safetyStop.shallowDecoSeconds, 60)
        XCTAssertEqual(d.e.safetyStop.phase, .pending, "천장 위반 시간으로 정지가 채워졌다")
        // 의무가 풀리면 남은 정지는 180 − 60 = 120초다.
        d.tick(3.0, deco: false)
        XCTAssertEqual(d.e.safetyStop.phase, .counting(120))
        XCTAssertTrue(d.e.safetyStop.continuesFromDecoStop)
    }

    // MARK: - 감압 정지가 채운 정지의 로그 판정

    func testCreditedStopLogsCompleteTable() {
        // (의무 남음, 의무가 이 틱에 풀림, 다이빙 단계, 수심, 기대)
        let rows: [(Bool, Bool, Bool, Double, Bool)] = [
            (false, true, true, 3.0, true), (false, true, true, 1.0, true), (false, true, true, 0.99, false),
            (false, true, false, 3.0, false), (true, false, true, 3.0, false), (false, false, true, 3.0, false),
            (true, true, true, 3.0, false), (false, true, true, .nan, false),
        ]
        for (owed, cleared, diving, depth, expected) in rows {
            XCTAssertEqual(SafetyStopAfterDecoRule.creditedStopLogsComplete(decoOwed: owed, decoJustCleared: cleared,
                                                                            phaseIsDiving: diving, depth: depth),
                           expected, "owed=\(owed) cleared=\(cleared) diving=\(diving) depth=\(depth)")
        }
    }

    /// 감압 정지가 정지를 채운 뒤 남은 감압을 생략하고 출수하면 로그는 '완료'가 아니다 — 의무가 물속에서 풀린 다이브만 완료다.
    /// 출수한 뒤(수면에서 의무가 풀리든 아니든) 남는 판정은 '해당 없음'이다(감압 다이브는 '건너뜀'도 내지 않는다).
    func testAStopFilledWhileDecoIsOwedIsNotLoggedCompleteWhenTheDiveSurfacesWithTheObligation() async {
        for clearsAtSurface in [false, true] {
            let d = Driver(policy: .creditShallowDecoTime)
            d.tick(30.0, deco: true)
            d.hold(12.0, deco: true, ticks: 3)
            // 6 m 정지 200초 — 인정 시간이 180을 넘어 정지는 조용히 채워진다(의무는 남아 있다).
            d.hold(6.0, deco: true, ticks: 200)
            XCTAssertEqual(d.e.safetyStop.phase, .completed)
            XCTAssertTrue(d.e.safetyStop.satisfiedByDeco)
            XCTAssertNil(d.e.safetyStop.loggableCompletion, "의무가 남아 있는데 로그 판정이 벌써 '완료'다")
            // 3 m 정지를 건너뛰고 출수한다.
            d.hold(2.0, deco: true, ticks: 3)
            d.tick(0.4, deco: !clearsAtSurface, phase: .surfacing)
            d.tick(0.2, deco: false, phase: .surfacing)
            d.tick(0.0, deco: false, phase: .postDive, isDiving: false)
            XCTAssertNil(d.e.safetyStop.loggableCompletion,
                         "clearsAtSurface=\(clearsAtSurface): 남은 감압을 생략한 다이브가 '안전정지 완료'로 남았다")
            XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: d.e.safetyStop.loggableCompletion), .notApplicable)
            XCTAssertFalse(d.e.safetyStop.wasIncomplete)
            XCTAssertFalse(d.haptics.contains { $0.alarmType == .safetyStop }, "채운 정지에 안전정지 진동이 났다")
        }
    }

    /// 같은 채운 정지라도 의무가 물속에서 풀리면 그 틱에 '완료'가 되고, 다이브가 끝난 뒤에도 남는다.
    func testAStopFilledWhileDecoIsOwedLogsCompleteWhenTheObligationClearsUnderwater() async {
        let d = Driver(policy: .creditShallowDecoTime)
        d.tick(30.0, deco: true)
        d.hold(12.0, deco: true, ticks: 3)
        d.hold(6.0, deco: true, ticks: 200)
        XCTAssertNil(d.e.safetyStop.loggableCompletion)
        d.hold(3.0, deco: true, ticks: 30)
        d.tick(3.0, deco: false)
        XCTAssertEqual(d.e.safetyStop.loggableCompletion, true, "의무가 물속에서 풀렸는데 완료로 남지 않는다")
        d.tick(0.4, phase: .surfacing)
        d.tick(0.0, phase: .postDive, isDiving: false)
        XCTAssertEqual(d.e.safetyStop.loggableCompletion, true)
    }

    // MARK: - stuck-shallow 의무 하한

    func testObligationFloorTable() {
        // (감압 정지가 채움, 단계, 시작 때 정한 '이어지는 정지', 지금 풀리면 이어지는 정지, 기대 하한)
        typealias P = SafetyStopState.Phase
        let rows: [(Bool, P, Bool, Bool, Double)] = [
            (true, .completed, false, false, 1.5), (true, .inactive, false, false, 1.5), (true, .completed, true, true, 1.5),
            (false, .counting(100), true, false, 1.5), (false, .counting(100), false, true, 3.0),
            (false, .paused(100), true, false, 1.5), (false, .paused(100), false, true, 3.0),
            (false, .completed, true, false, 1.5), (false, .completed, false, true, 3.0),
            (false, .pending, false, true, 1.5), (false, .pending, true, false, 3.0), (false, .pending, false, false, 3.0),
            (false, .inactive, false, false, 3.0),
        ]
        for (satisfied, phase, stored, wouldContinue, expected) in rows {
            XCTAssertEqual(SafetyStopAfterDecoRule.obligationFloor(satisfiedByDeco: satisfied, phase: phase,
                                                                   continuesFromDecoStop: stored,
                                                                   wouldContinueIfDecoClearedNow: wouldContinue),
                           expected, "satisfied=\(satisfied) phase=\(phase) stored=\(stored) would=\(wouldContinue)")
            // 세는·멈춘·끝난 정지의 하한은 그 정지가 실제로 세는 구간의 하한이다.
            if !satisfied, phase != .pending {
                var state = SafetyStopState()
                state.phase = phase
                state.continuesFromDecoStop = stored
                XCTAssertEqual(expected, state.zoneLowerBound, "phase=\(phase) stored=\(stored)")
            }
        }
        XCTAssertEqual(SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: true), 1.5)
        XCTAssertEqual(SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: false),
                       DiveThresholds.safetyStopDepthRange.lowerBound)
    }

    // MARK: - 출수

    func testSurfacingAfterASatisfiedStopShowsNoIncompleteSignalAndLogsTheVerdict() async {
        let rows: [(SafetyStopAfterDecoPolicy, Bool?, SafetyStopEndVerdict)] = [
            (.creditShallowDecoTime, true, .completed),
            (.subsumedByDeco, nil, .notApplicable),
        ]
        for (policy, loggable, verdict) in rows {
            let d = armedThenDecoAtThreeMetres(policy: policy, decoTicks: 200)
            d.hold(3.0, deco: false, ticks: 3)
            d.hold(2.0, ticks: 5)
            d.hold(0.8, ticks: 3)
            var chipFired = false
            var bannerBefore = false
            for (depth, phase, diving) in [(0.4, DivePhaseV2.surfacing, true), (0.2, .surfacing, true),
                                           (0.1, .surfacing, true), (0.0, .postDive, false), (0.0, .postDive, false)] {
                d.tick(depth, phase: phase, isDiving: diving)
                let now = d.e.safetyStop.showIncompleteBanner
                if SafetyStopIncompleteCue.firesV5Chip(bannerNow: now, bannerBefore: bannerBefore, useLegacyLayout: false) {
                    chipFired = true
                }
                bannerBefore = now
                XCTAssertFalse(now, "\(policy): 채운 정지에 미완료 배너가 떴다")
            }
            XCTAssertFalse(chipFired, "\(policy): STOP MISSED 칩이 떴다")
            XCTAssertFalse(d.e.safetyStop.wasIncomplete, "\(policy)")
            XCTAssertFalse(d.haptics.contains { $0.alarmType == .safetyStop && $0.level == .caution }, "\(policy)")
            // 다이브가 끝난 뒤(phase는 비워졌다)에도 로그 판정이 남아 있어야 finalize와 로그 저장이 같은 값을 읽는다.
            XCTAssertEqual(d.e.safetyStop.phase, .inactive, "\(policy)")
            XCTAssertEqual(d.e.safetyStop.loggableCompletion, loggable, "\(policy)")
            XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: d.e.safetyStop.loggableCompletion), verdict, "\(policy)")
        }
    }

    /// 다이브 종료의 '건너뜀' 진동은 엔진의 로그 판정을 따른다 — 화면 값(요구됨 && 미완료)을 보지 않는다.
    func testFinalizeTakesTheSkippedHapticFromTheEngineVerdict() throws {
        let view = try source("watch Watch App/DiveMainView.swift")
        let body = compact(try slice(view, from: "private func finalizeScubaDiveEnd(", to: "\n    private func "))
        XCTAssertTrue(body.contains("switch SafetyStopEndVerdict.from(loggableCompletion: alarmEngine.safetyStop.loggableCompletion) { case .skipped: addLog(\"⚠️ Safety Stop Skipped!\", haptic: .failure) case .completed: addLog(\"✅ Safety Stop Completed\", haptic: .success) case .notApplicable: break }"),
                      "종료 햅틱이 엔진 판정을 따르지 않는다")
        XCTAssertFalse(body.contains("safetyStopRequired && !safetyStopCompleted"),
                       "종료 햅틱이 다시 화면 값으로 판정한다 — 감압 정지로 채운 다이브에 '건너뜀' 진동이 난다")
        XCTAssertEqual(count("Safety Stop Skipped", in: compact(view)), 1)
        // 로그 저장도 같은 엔진 값을 읽는다.
        XCTAssertEqual(count("safetyStopCompleted: coreEngine.alarmEngine.safetyStop.loggableCompletion,", in: compact(view)), 1)
    }

    func testANoDecoDiveThatSkipsTheStopIsStillSkipped() async {
        for policy in Self.allPolicies {
            let d = Driver(policy: policy)
            d.tick(20.0)
            d.hold(4.0, ticks: 5)
            d.tick(0.5, phase: .surfacing, isDiving: true)
            d.tick(0.0, phase: .postDive, isDiving: false)
            XCTAssertEqual(SafetyStopEndVerdict.from(loggableCompletion: d.e.safetyStop.loggableCompletion), .skipped, "\(policy)")
        }
    }

    // MARK: - 비감압 다이브는 정책과 무관하다

    /// 무장 → 진입 → 너무 얕음 → 복귀 → 6 m 초과 이탈 → 복귀 → 완료 → 재하강 리셋 → 다시 진입.
    /// 세 정책의 틱별 자취(단계·카드·배너·햅틱)가 같아야 한다.
    func testANoDecoDiveIsIdenticalUnderAllThreePolicies() async {
        func trace(_ policy: SafetyStopAfterDecoPolicy) -> [String] {
            let d = Driver(policy: policy)
            var out: [String] = []
            func step(_ depth: Double, _ n: Int) {
                for _ in 0..<n {
                    d.tick(depth)
                    let ss = d.e.safetyStop
                    out.append("\(depth)|\(ss.phase)|\(ss.showOverlay)|\(ss.showCompleteBanner)|\(ss.zoneLowerBound)|\(ss.nominalDepth)|\(d.e.bannerState.level)|\(d.e.bannerState.message)|\(d.e.hapticQueue.map { "\($0.alarmType.rawValue)/\($0.level)/\($0.pattern)" })")
                }
            }
            step(25.0, 3); step(8.0, 3); step(6.0, 1); step(5.0, 20); step(2.5, 35); step(4.0, 10)
            step(6.4, 5); step(5.0, 160); step(4.0, 5); step(6.5, 3); step(5.0, 5); step(12.0, 3); step(5.0, 4)
            return out
        }
        let full = trace(.fullStop)
        XCTAssertEqual(trace(.creditShallowDecoTime), full)
        XCTAssertEqual(trace(.subsumedByDeco), full)
        // 자취가 실제로 안전정지를 지났는지(빈 비교로 통과하지 않게).
        XCTAssertTrue(full.contains { $0.contains("counting(180)") || $0.contains("counting(179)") })
        XCTAssertTrue(full.contains { $0.contains("completed") })
        XCTAssertTrue(full.contains { $0.contains("SAFETY_STOP/caution/single") }, "너무 얕음 주의가 자취에 없다")
        XCTAssertTrue(full.contains { $0.contains("paused(") }, "6 m 초과 일시정지가 자취에 없다")
        XCTAssertTrue(full.allSatisfy { $0.contains("|3.0|5.0|") }, "비감압 다이브의 구간·표시 수심이 3.0 / 5 m가 아니다")
    }

    /// 비감압 다이브의 기준값: 6 m 이하 2틱 뒤 3:00부터, 3.0~6.0 m에서만 줄고, 180틱 뒤 완료.
    func testNoDecoControlValues() async {
        let d = Driver(policy: AlarmEngine.safetyStopAfterDecoPolicy)
        d.tick(25.0)
        d.tick(5.0)
        XCTAssertEqual(d.e.safetyStop.phase, .pending)
        d.tick(5.0)
        XCTAssertEqual(d.e.safetyStop.phase, .counting(180))
        d.hold(2.9, ticks: 10)
        XCTAssertEqual(d.remaining, 180, "비감압 정지가 3.0 m보다 얕은 곳에서 줄었다")
        d.hold(3.0, ticks: 179)
        XCTAssertEqual(d.remaining, 1)
        d.tick(3.0)
        XCTAssertEqual(d.e.safetyStop.phase, .completed)
        XCTAssertTrue(d.e.safetyStop.showCompleteBanner)
        XCTAssertTrue(d.bannerMessages.contains(completeBanner()))
        XCTAssertTrue(d.decoDoneCues.isEmpty)
        d.hold(6.5, ticks: 1)
        XCTAssertEqual(d.e.safetyStop.phase, .pending, "비감압 다이브의 완료된 정지는 6 m 초과 재하강에서 되돌아간다")
    }

    // MARK: - 오너 프로파일(실제 DecoEngine)

    /// DiveMainView.tick1s의 배선을 흉내낸다 — 알람은 '직전 틱'의 감압 의무를 받는다.
    @MainActor
    private final class DiveSim {
        let deco = DecoEngine()
        let d: Driver
        var tissues: [Double] = []
        var anchor = 0.0
        var decoRequired = false
        var ceiling = 0.0
        var firstStopDepth = 0.0
        var schedule: [DecoStopInfo] = []
        var depth = 0.0
        let gfLow: Double, gfHigh: Double

        init(policy: SafetyStopAfterDecoPolicy, gfLow: Double, gfHigh: Double) async {
            d = Driver(policy: policy)
            d.seconds = 0
            self.gfLow = gfLow; self.gfHigh = gfHigh
            tissues = await deco.surfaceEquilibriumTissues()
        }

        func tick(_ newDepth: Double) async {
            depth = newDepth
            // 알람은 직전 틱의 감압 의무와 천장을 받는다(DiveCoreEngine의 배선).
            d.tick(newDepth, deco: decoRequired, ceiling: ceiling)
            let r = await deco.tick(depthMeters: newDepth, dtSeconds: 1, tissuesPN2: tissues, maxDepth: d.maxDepth,
                                    gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79, pAtm: 1.0, gfAnchorDepthM: anchor)
            tissues = r.tissuesPN2
            anchor = r.gfAnchorDepthM
            decoRequired = r.decoRequired
            ceiling = r.ceiling
            firstStopDepth = r.firstStopDepth
            schedule = r.decoSchedule
        }

        /// 목표 수심 쪽으로 한 틱(분당 rate m).
        func step(toward target: Double, rateMpm: Double) async {
            let s = rateMpm / 60.0
            let next = abs(depth - target) <= s ? target : depth + (target > depth ? s : -s)
            await tick(next)
        }
    }

    /// 30 m / 18분, GF 40/80 — 바닥을 떠날 때의 스케줄과, 계획대로 상승해 의무가 풀린 시점의 시뮬.
    private func ownerProfile(policy: SafetyStopAfterDecoPolicy) async -> (sim: DiveSim, scheduleAtBottom: [DecoStopInfo]) {
        let s = await DiveSim(policy: policy, gfLow: 0.40, gfHigh: 0.80)
        while s.depth < 30.0 { await s.step(toward: 30.0, rateMpm: 18) }
        while s.d.seconds < 18 * 60 { await s.tick(30.0) }
        let atBottom = s.schedule
        var guardTicks = 0
        while s.decoRequired && guardTicks < 3600 {
            guardTicks += 1
            await s.step(toward: s.firstStopDepth, rateMpm: 9)
        }
        return (s, atBottom)
    }

    func testOwnerProfileAsksForNoExtraSafetyStopAfterTheDecoStops() async {
        let (s, atBottom) = await ownerProfile(policy: AlarmEngine.safetyStopAfterDecoPolicy)
        XCTAssertEqual(atBottom, [DecoStopInfo(depth: 12, minutes: 1), DecoStopInfo(depth: 9, minutes: 1),
                                  DecoStopInfo(depth: 6, minutes: 1), DecoStopInfo(depth: 3, minutes: 2)],
                       "오너가 본 안내(12 m 1분 · 9 m 1분 · 6 m 1분 · 3 m 2분)가 재현되지 않는다")
        XCTAssertEqual(atBottom.last?.depth, DiveThresholds.decoShallowestStopDepth,
                       "스케줄의 마지막 정지가 decoShallowestStopDepth가 아니다")
        XCTAssertFalse(s.decoRequired, "계획대로 상승했는데 의무가 풀리지 않았다")
        XCTAssertEqual(s.depth, 3.0, accuracy: 0.01, "의무가 3 m 정지에서 풀리지 않았다")
        XCTAssertGreaterThanOrEqual(s.d.e.safetyStop.shallowDecoSeconds, 180,
                                    "6 m·3 m 감압 정지에서 3분을 채우지 못했다")

        // 의무가 풀린 뒤 3 m에 1분 더 머문다 — 정지 안내가 하나도 없어야 한다.
        for _ in 0..<60 { await s.tick(3.0) }
        XCTAssertFalse(s.d.stopOutstanding, "감압이 끝난 뒤 안전정지가 다시 요구된다")
        XCTAssertFalse(s.d.overlayEverShown, "감압이 끝난 뒤 안전정지 카드가 떴다")
        XCTAssertTrue(s.d.stopHaptics.isEmpty, "안전정지 햅틱이 났다: \(s.d.stopHaptics)")
        XCTAssertFalse(s.d.phases.contains { if case .counting = $0 { return true }; return false })
        XCTAssertFalse(s.d.bannerMessages.contains(completeBanner()))
        XCTAssertEqual(s.d.decoDoneCues.count, 1, "'감압 끝' 신호가 한 번이 아니다")

        // 수면으로 — 미완료 신호 없음, 로그는 완료.
        while s.depth > 0.5 { await s.step(toward: 0.5, rateMpm: 9) }
        s.d.tick(0.3, phase: .surfacing)
        XCTAssertFalse(s.d.e.safetyStop.showIncompleteBanner)
        s.d.tick(0.0, phase: .postDive, isDiving: false)
        XCTAssertEqual(s.d.e.safetyStop.loggableCompletion, true)
        XCTAssertFalse(s.d.haptics.contains { $0.alarmType == .safetyStop })
    }

    /// 같은 프로파일을 fullStop으로 몰면 오너가 본 현상이 나온다 — 의무가 풀린 2초 뒤 3:00이 새로 시작한다.
    func testOwnerProfileUnderFullStopReproducesTheReportedExtraStop() async {
        let (s, _) = await ownerProfile(policy: .fullStop)
        XCTAssertEqual(s.d.e.safetyStop.shallowDecoSeconds, 0)
        for _ in 0..<3 { await s.tick(3.0) }
        XCTAssertEqual(s.d.e.safetyStop.phase, .counting(179))
        XCTAssertTrue(s.d.e.safetyStop.showOverlay)
        XCTAssertEqual(s.d.stopHaptics, [HapticEvent(alarmType: .safetyStop, level: .info, pattern: .single)])
        XCTAssertTrue(s.d.decoDoneCues.isEmpty)
    }

    // MARK: - 배선(소스 계약)

    func testTheViewReadsTheZoneAndStopDepthFromTheEngine() throws {
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        let footer = compact(try slice(try source("watch Watch App/DiveMainView.swift"),
                                       from: "private var safetyStopFooter: some View {", to: "\n    // MARK: - DECO Bottom Card"))
        XCTAssertTrue(footer.contains("let inZone = depth >= alarmEngine.safetyStop.zoneLowerBound && depth <= 6.0"),
                      "클래식 정지 카드가 구간 하한을 엔진에서 읽지 않는다 — 3 m 정지에서 '5m 하강'을 지시한다")
        XCTAssertTrue(footer.contains("let stopDepthText = \"\\(depthStr(alarmEngine.safetyStop.nominalDepth))\\(depthSymbol)\""),
                      "클래식 정지 카드가 정지 수심을 엔진에서 읽지 않는다")
        XCTAssertTrue(view.contains("if safetyStopDepth != alarmEngine.safetyStop.nominalDepth { safetyStopDepth = alarmEngine.safetyStop.nominalDepth }"),
                      "V5의 정지 수심이 엔진을 따르지 않는다")
        // 감압 정지 '정지 수심에 있음' 판정과 이어지는 안전정지의 구간이 같은 상수를 쓴다.
        XCTAssertEqual(count("let atStop = depth >= (firstStopDepth - DiveThresholds.decoStopZoneHalfWidth) && depth <= (firstStopDepth + DiveThresholds.decoStopZoneHalfWidth)", in: view), 1,
                       "감압 정지 구간 판정이 decoStopZoneHalfWidth를 쓰지 않는다")
        XCTAssertEqual(DiveThresholds.decoStopZoneHalfWidth, 1.5)
        // 이 규칙은 감압 계산에 들어가지 않는다.
        for file in ["DecoEngine.swift", "ZHL16C.swift", "DiveStateEngine.swift"] {
            let s = compact(try source("watch Watch App/\(file)"))
            for token in ["SafetyStopAfterDeco", "shallowDecoSeconds", "satisfiedByDeco", "continuesFromDecoStop"] {
                XCTAssertFalse(s.contains(token), "\(file)가 \(token)을 읽는다")
            }
        }
    }

    // MARK: - 도우미

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석(전체 줄·문자열 밖의 줄 끝 `//`)을 지우고 공백을 한 칸으로.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { stripTrailingComment(String($0)) }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func stripTrailingComment(_ line: String) -> String {
        var inString = false
        var previous: Character = " "
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" && previous != "\\" { inString.toggle() }
            if !inString && c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                return String(chars[0..<i])
            }
            previous = c
            i += 1
        }
        return line
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 표식을 찾지 못했다: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 표식을 찾지 못했다: \(to)")
        return String(s[a.lowerBound..<b.lowerBound])
    }

    private func count(_ needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }
}
