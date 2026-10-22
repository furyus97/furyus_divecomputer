//
//  WorkoutAttemptGateTests.swift
//  watch Watch AppTests
//
//  워크아웃 시도마다의 착용자 해제 게이트와, 영속 상태에서 다이브를 이어받을 때의 회수 한도.
//   · 게이트(WorkoutAttemptLockGate)는 런타임 세션 재시작 규칙에 지금 읽은 OS 잠금을 얹는다 — 틱이 아직 못 본 해제도 해제다.
//   · 게이트가 닫힌 시도는 원장이 거절한다(refuseAttempt): 세션 없이 그 시리즈가 실패로 닫히고, 다음 시리즈는 재시도 일정이
//     같은 게이트를 보며(상한을 쓰지 않고) 연다. 거절은 발급과 정확히 같은 조건에서만 성립한다.
//   · 수중 재부팅 복구·프리다이브 세션 재개 안에서 연 시리즈만 회수를 길게(10 s) 기다린다. 그동안 수심은 워크아웃 없이 흐른다.
//  원장은 실제 WorkoutStartupLedger를 쓴다(세션은 메타타입 식별자로 흉내). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

final class WorkoutAttemptGateTests: XCTestCase {

    private typealias L = WorkoutStartupLedger
    private typealias S = WorkoutRetrySchedule
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let s1 = ObjectIdentifier(Int.self)
    private let s2 = ObjectIdentifier(String.self)
    private let s3 = ObjectIdentifier(Double.self)

    private func conditions(wearer: Bool) -> S.Conditions {
        S.Conditions(diveActive: true, workoutActive: false, healthKitEnabled: true, debugMode: false,
                     appInBackground: false, wearerAllowsRestart: wearer)
    }

    // MARK: - 게이트

    func testTheGateSeesAReleaseTheTickHasNotSampled() {
        typealias G = WorkoutAttemptLockGate
        XCTAssertFalse(G.allows(lastObservedOSLocked: true, osLockedNow: false, releasedLatch: false, diverUnderwater: false),
                       "틱이 아직 못 본 수면의 해제를 열린 게이트로 읽었다 — 새 세션이 착용자가 푼 잠금을 되돌릴 수 있다")
        XCTAssertTrue(G.allows(lastObservedOSLocked: true, osLockedNow: false, releasedLatch: false, diverUnderwater: true),
                      "물속의 해제에도 시도를 막았다 — 런타임 세션 규칙은 물속 재잠금을 허용한다")
        XCTAssertFalse(G.allows(lastObservedOSLocked: false, osLockedNow: false, releasedLatch: true, diverUnderwater: false),
                       "틱이 이미 본 해제가 지금 읽기로 지워졌다")
        XCTAssertTrue(G.allows(lastObservedOSLocked: false, osLockedNow: true, releasedLatch: true, diverUnderwater: false),
                      "다시 잠긴 뒤에도 게이트가 닫혀 있다 — 래치는 OS 잠금이 돌아오면 풀린다")
        XCTAssertTrue(G.allows(lastObservedOSLocked: nil, osLockedNow: false, releasedLatch: false, diverUnderwater: false),
                      "한 번도 잠긴 적 없는 상태의 '풀림'을 해제로 봤다 — 관측 전의 풀림은 해제가 아니다")
        XCTAssertTrue(G.allows(lastObservedOSLocked: true, osLockedNow: true, releasedLatch: false, diverUnderwater: false))
    }

    // 게이트는 '틱이 지금 OS 값을 샘플했다면' 런타임 세션 게이트가 낼 답과 같다 — 래치·시작 규칙을 따로 만들지 않는다.
    func testTheGateIsTheRuntimeRuleOnAFreshObservation() {
        typealias P = RuntimeSessionStartPolicy
        for last in [nil, false, true] as [Bool?] {
            for now in [false, true] { for latch in [false, true] { for underwater in [false, true] {
                let allows = WorkoutAttemptLockGate.allows(lastObservedOSLocked: last, osLockedNow: now,
                                                           releasedLatch: latch, diverUnderwater: underwater)
                let sampled = P.wearerReleaseLatch(previousOSLocked: last, osLocked: now, released: latch)
                let label = "last=\(String(describing: last)) now=\(now) latch=\(latch) underwater=\(underwater)"
                XCTAssertEqual(allows, P.mayStart(wearerReleasedLock: sampled, diverUnderwater: underwater), label)
                // 지금 읽기는 다시 잠긴 경우에만 저장된 래치보다 더 연다.
                if allows && !P.mayStart(wearerReleasedLock: latch, diverUnderwater: underwater) {
                    XCTAssertTrue(now, "\(label): 지금 잠금이 없는데 저장된 래치가 닫은 게이트를 열었다")
                }
                // 수면에서 잠김 → 풀림을 지금 보면 언제나 닫는다.
                if last == true && !now && !underwater { XCTAssertFalse(allows, label) }
            } } }
        }
    }

    // MARK: - 원장의 거절

    // 시도 2가 예약된 사이 착용자가 수면에서 잠금을 풀었다 — 시도 2는 거절되고, 그 시리즈의 어떤 예약도 세션을 만들지 못한다.
    func testRefusingThePendingRetryClosesTheSeriesWithoutASession() throws {
        var l = L(maxAttempts: 3)
        let g = l.beginSeries(at: t0)
        let a1 = try XCTUnwrap(l.issueAttempt(generation: g, attempt: 1, at: t0))
        XCTAssertTrue(l.bind(s1, to: a1))
        XCTAssertEqual(l.decideFailure(ticket: a1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))

        XCTAssertTrue(l.refuseAttempt(generation: g, attempt: 2), "예약된 시도 2를 거절하지 못한다")
        XCTAssertEqual(l.phase, .failed, "거절한 시리즈가 실패로 닫히지 않는다 — 재시도 일정이 다음 시리즈를 열지 못한다(drop_notFailed)")
        XCTAssertEqual(l.generation, g + 1, "거절이 세대를 올리지 않는다 — 이 시리즈의 예약이 세션을 만들 수 있다")
        XCTAssertNil(l.currentSession)
        for n in 1...3 {
            XCTAssertNil(l.issueAttempt(generation: g, attempt: n, at: t0), "거절 뒤 옛 세대의 시도 \(n)가 발급됐다")
            XCTAssertNil(l.issueAttempt(generation: l.generation, attempt: n, at: t0), "거절 뒤 새 세대에 시도 \(n)가 발급됐다")
        }
        XCTAssertEqual(l.decideSuccess(ticket: a1, session: s1), .ignore(.staleGeneration))
        XCTAssertEqual(l.decideFailure(ticket: a1, session: s1, retryAllowed: true, at: t0), .ignore(.staleGeneration))
        XCTAssertFalse(l.refuseAttempt(generation: g, attempt: 2), "같은 시도를 두 번 거절했다 — 실패 시리즈를 두 번 센다")

        // 다음 시리즈는 재시도 일정이 같은 게이트로 연다 — 닫혀 있으면 기다리고(상한 미사용), 열리면 연다.
        XCTAssertEqual(S.decide(scheduledGeneration: l.generation, ledger: l, failedSeries: 1, conditions: conditions(wearer: false)),
                       .wait(.wearerReleasedLock))
        XCTAssertEqual(S.decide(scheduledGeneration: l.generation, ledger: l, failedSeries: 1, conditions: conditions(wearer: true)),
                       .start)
        let next = l.beginSeries(at: t0)
        let t = try XCTUnwrap(l.issueAttempt(generation: next, attempt: 1, at: t0))
        XCTAssertTrue(l.bind(s2, to: t))
        XCTAssertEqual(l.decideSuccess(ticket: t, session: s2), .activate, "거절 뒤 새 시리즈가 활성이 되지 못한다")
    }

    // 회수를 기다린 시도 1도 거절할 수 있다. 거절 뒤 늦게 온 회수 결과는 닫힌 시리즈에 입양되지 않는다.
    func testRefusingAttemptOneAfterTheRecoveryWaitClosesTheSeries() {
        var l = L(maxAttempts: 3)
        let g = l.beginSeries(at: t0)
        XCTAssertTrue(l.refuseAttempt(generation: g, attempt: 1))
        XCTAssertEqual(l.phase, .failed)
        XCTAssertFalse(l.adopt(s1, generation: g), "거절로 닫힌 시리즈에 늦은 회수 세션이 입양됐다")
        XCTAssertFalse(l.adopt(s1, generation: l.generation))
    }

    // 거절은 발급과 정확히 같은 조건에서만 성립하고, 성립하지 않으면 원장을 바꾸지 않는다.
    func testRefusalIsAvailableExactlyWhenIssuanceWouldBe() throws {
        var states: [(String, L)] = [("fresh", L(maxAttempts: 3))]
        var series = L(maxAttempts: 3)
        series.beginSeries(at: t0)
        states.append(("series_open", series))
        var live = series
        let a1 = try XCTUnwrap(live.issueAttempt(generation: live.generation, attempt: 1, at: t0))
        XCTAssertTrue(live.bind(s1, to: a1))
        states.append(("attempt1_live", live))
        var retry2 = live
        XCTAssertEqual(retry2.decideFailure(ticket: a1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        states.append(("retry2_pending", retry2))
        var live2 = retry2
        let a2 = try XCTUnwrap(live2.issueAttempt(generation: live2.generation, attempt: 2, at: t0))
        XCTAssertTrue(live2.bind(s2, to: a2))
        states.append(("attempt2_live", live2))
        var retry3 = live2
        XCTAssertEqual(retry3.decideFailure(ticket: a2, session: s2, retryAllowed: true, at: t0), .retry(nextAttempt: 3))
        states.append(("retry3_pending", retry3))
        var failed = retry3
        let a3 = try XCTUnwrap(failed.issueAttempt(generation: failed.generation, attempt: 3, at: t0))
        XCTAssertTrue(failed.bind(s3, to: a3))
        XCTAssertEqual(failed.decideFailure(ticket: a3, session: s3, retryAllowed: true, at: t0), .fail)
        states.append(("series_failed", failed))
        var active = live
        XCTAssertEqual(active.decideSuccess(ticket: a1, session: s1), .activate)
        states.append(("active", active))
        var adopted = series
        XCTAssertTrue(adopted.adopt(s1, generation: adopted.generation))
        states.append(("adopted", adopted))
        var idle = retry2
        idle.invalidate()
        states.append(("invalidated", idle))

        var refusable = 0
        for (name, state) in states {
            for g in [state.generation - 1, state.generation, state.generation + 1] {
                for n in 0...4 {
                    var issuing = state
                    let issued = issuing.issueAttempt(generation: g, attempt: n, at: t0) != nil
                    var refusing = state
                    let refused = refusing.refuseAttempt(generation: g, attempt: n)
                    XCTAssertEqual(refused, issued, "\(name) g=\(g) n=\(n): 거절과 발급의 조건이 다르다")
                    if refused {
                        refusable += 1
                        XCTAssertEqual(refusing.phase, .failed, "\(name) n=\(n)")
                        XCTAssertEqual(refusing.generation, state.generation + 1, "\(name) n=\(n)")
                        XCTAssertNil(refusing.inFlightAge(now: t0), "\(name) n=\(n): 거절한 시리즈가 '시작 중'으로 남았다 — 워치독이 멈춘 시작으로 본다")
                    } else {
                        XCTAssertEqual(refusing, state, "\(name) g=\(g) n=\(n): 성립하지 않은 거절이 원장을 바꿨다")
                    }
                }
            }
        }
        XCTAssertEqual(refusable, 3, "거절할 수 있는 상태가 '시리즈 첫 시도 전·시도 2 예약·시도 3 예약' 셋이 아니다")
    }

    // 시리즈가 열린 뒤 1 s에 착용자가 수면에서 잠금을 풀었다(틱은 아직 못 봄). 시도 2(2 s)·시도 3(7 s)은 세션을 만들지 않고,
    // 재시도 일정은 게이트가 다시 열릴 때(다시 잠금·물속)까지 기다렸다가 한 시리즈를 연다. 미룬 시도의 규칙(게이트가 열려 있으면 발급,
    // 아니면 거절)은 DiveSensorManager.startDeferredWorkoutAttempt의 것이다(WorkoutStartupWiringContractTests가 고정한다).
    func testAnUnlockBetweenAttemptsStartsNoFurtherSession() throws {
        var l = L(maxAttempts: 3)
        var lastObserved: Bool? = true
        var osLocked = true
        var latch = false
        func gate(underwater: Bool = false) -> Bool {
            WorkoutAttemptLockGate.allows(lastObservedOSLocked: lastObserved, osLockedNow: osLocked,
                                          releasedLatch: latch, diverUnderwater: underwater)
        }
        var sessionsAfterUnlock = 0
        var unlocked = false
        func deferredAttempt(generation g: Int, attempt n: Int) -> L.Ticket? {
            if gate() {
                let ticket = l.issueAttempt(generation: g, attempt: n, at: t0)
                if ticket != nil, unlocked { sessionsAfterUnlock += 1 }
                return ticket
            }
            _ = l.refuseAttempt(generation: g, attempt: n)
            return nil
        }

        XCTAssertTrue(gate(), "잠긴 채 연 시리즈의 게이트가 닫혀 있다")
        let g = l.beginSeries(at: t0)
        let a1 = try XCTUnwrap(l.issueAttempt(generation: g, attempt: 1, at: t0))
        XCTAssertTrue(l.bind(s1, to: a1))
        XCTAssertEqual(l.decideFailure(ticket: a1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        // 1 s: 착용자가 크라운을 길게 눌러 푼다. 틱은 아직 샘플하지 않았다.
        osLocked = false
        unlocked = true
        XCTAssertNil(deferredAttempt(generation: g, attempt: 2), "해제 뒤 시도 2가 세션을 만들었다")
        XCTAssertNil(deferredAttempt(generation: g, attempt: 3), "해제 뒤 시도 3이 세션을 만들었다")
        XCTAssertEqual(sessionsAfterUnlock, 0)
        XCTAssertEqual(l.phase, .failed)
        // 틱이 해제를 샘플한다(래치). 10 s 예약과 그 재확인은 기다린다 — 상한을 쓰지 않는다.
        latch = RuntimeSessionStartPolicy.wearerReleaseLatch(previousOSLocked: lastObserved, osLocked: osLocked, released: latch)
        lastObserved = osLocked
        for _ in 0..<3 {
            XCTAssertEqual(S.decide(scheduledGeneration: l.generation, ledger: l, failedSeries: 1, conditions: conditions(wearer: gate())),
                           .wait(.wearerReleasedLock), "해제한 수면에서 재시도 시리즈를 열었다")
        }
        // 물속 근거가 생기면(1.2 m 아래) 게이트가 열리고 한 시리즈를 연다.
        XCTAssertEqual(S.decide(scheduledGeneration: l.generation, ledger: l, failedSeries: 1,
                                conditions: conditions(wearer: gate(underwater: true))), .start)
    }

    // MARK: - 다이브를 이어받을 때의 회수 한도

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    // 회수 한도: 평소 2 s. 다이브를 이어받는 동안에는 4 s — 그리고 시스템이 남은 워크아웃을 알려 왔을 때만 10 s.
    func testTheRecoveryWaitsLongOnlyWhenTheSystemReportedALingeringWorkout() {
        let g = WorkoutRecoveryGate.self
        for reported in [false, true] {
            XCTAssertEqual(g.timeout(restoringPersistedSession: false, systemReportedLingeringWorkout: reported), 2,
                           "평소의 회수 한도가 바뀌었다 — 세션 생성이 워터락 요청 뒤로 더 밀린다")
        }
        XCTAssertEqual(g.timeout(restoringPersistedSession: true, systemReportedLingeringWorkout: false), 4,
                       "남은 워크아웃의 근거 없이 이어받는 다이브의 회수 한도가 4 s가 아니다")
        XCTAssertEqual(g.timeout(restoringPersistedSession: true, systemReportedLingeringWorkout: true), 10,
                       "시스템이 남은 워크아웃을 알렸는데 10 s를 기다리지 않는다 — 그 워크아웃이 새 세션에 밀려 건강 기록이 둘로 쪼개진다")
        XCTAssertEqual(g.timeoutSeconds, 2)
        XCTAssertEqual(g.restoringSessionTimeoutSeconds, 4)
        XCTAssertEqual(g.lingeringWorkoutReportedTimeoutSeconds, 10)
        XCTAssertGreaterThan(g.restoringSessionTimeoutSeconds, g.timeoutSeconds)
        // 기다리는 동안 원장은 진전 없이 '시작 중'이다 — 워치독이 멈춘 시작으로 보고 재무장하지 않을 만큼 짧다.
        XCTAssertLessThan(g.lingeringWorkoutReportedTimeoutSeconds, WorkoutWriterWatchdog.startupStallSeconds)
    }

    // 한도가 찼을 때 더 기다릴 시간. 한도를 고른 뒤에 시스템의 알림이 왔으면 그 한도까지 마저 기다리고, 그 밖에는 없다.
    func testTheWaitExtendsOnlyWhenTheReportArrivedAfterTheLimitWasChosen() {
        let g = WorkoutRecoveryGate.self
        // (기다린 시간, 이어받는 중, 알림) → 더 기다릴 시간
        let rows: [(TimeInterval, Bool, Bool, TimeInterval?)] = [
            (2, false, false, nil), (2, false, true, nil),
            (4, true, false, nil),
            (4, true, true, 6),         // 한도(4 s)를 고른 뒤 알림이 왔다 — 10 s까지 마저
            (10, true, true, nil),      // 한 번만 늘어난다
            (10, true, false, nil),
            (12, true, true, nil),
        ]
        for (waited, restoring, reported, expected) in rows {
            XCTAssertEqual(g.extraWait(afterWaiting: waited, restoringPersistedSession: restoring,
                                       systemReportedLingeringWorkout: reported), expected,
                           "waited=\(waited) restoring=\(restoring) reported=\(reported)")
        }
        // 드라이버: 한도를 고르고, 찰 때마다 다시 묻는다. 알림이 언제 오든 총 대기는 그 경우의 한도를 넘지 않는다.
        func totalWait(restoring: Bool, reportedAt: TimeInterval?) -> TimeInterval {
            var waited = g.timeout(restoringPersistedSession: restoring, systemReportedLingeringWorkout: reportedAt.map { $0 <= 0 } ?? false)
            var extensions = 0
            while let extra = g.extraWait(afterWaiting: waited, restoringPersistedSession: restoring,
                                          systemReportedLingeringWorkout: reportedAt.map { $0 <= waited } ?? false) {
                waited += extra
                extensions += 1
                XCTAssertLessThanOrEqual(extensions, 1, "한도를 두 번 넘게 늘린다")
            }
            return waited
        }
        XCTAssertEqual(totalWait(restoring: true, reportedAt: nil), 4)
        XCTAssertEqual(totalWait(restoring: true, reportedAt: 0), 10)
        XCTAssertEqual(totalWait(restoring: true, reportedAt: 3), 10, "한도를 고른 뒤 온 알림을 읽지 않는다")
        XCTAssertEqual(totalWait(restoring: true, reportedAt: 6), 4, "한도가 찬 뒤에 온 알림까지 기다린다")
        XCTAssertEqual(totalWait(restoring: false, reportedAt: 0), 2)
    }

    // 남은 워크아웃의 근거가 없을 때의 한도는 수중 재부팅 복구의 창 안에 들어야 한다. 복구는 수심이 안정될 때까지
    // recoveryTimeoutSeconds(동결된 DiveSessionController — 15 s)만 기다리고, 안정에는 실제 샘플 둘에 걸친 3 s가 필요하다.
    // 권한 한계 아래의 수심이 워크아웃 없이 오는지는 확인되지 않았으므로, 워크아웃 시작과 첫 측정 도착에 5 s를 남긴다 —
    // 회수 대기가 그 창을 다 쓰면 살아 있는 다이브가 센서 상실 hold('NO DEPTH SENSOR')로 떨어진다.
    func testTheUnreportedRestoreWaitFitsInsideTheUnderwaterRecoveryWindow() throws {
        let controller = SourceContractText.compact(
            try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveSessionController.swift"), encoding: .utf8))
        let marker = "private let recoveryTimeoutSeconds: Double = "
        let r = try XCTUnwrap(controller.range(of: marker), "복구 대기 창을 찾지 못했다")
        let window = try XCTUnwrap(Double(String(controller[r.upperBound...].prefix { "0123456789.".contains($0) })))
        XCTAssertEqual(window, 15, "복구 대기 창이 바뀌었다 — 아래 예산을 다시 계산하라")
        // 안정 판정: 실제 샘플 둘 이상, 그 측정 시각의 누적이 autoZeroStabilizationSamples × 0.1 s.
        let stabilization = Double(DepthFilterConfig().autoZeroStabilizationSamples) * 0.1
        XCTAssertEqual(stabilization, 3.0, accuracy: 1e-9, "수심 안정에 필요한 측정 간격이 바뀌었다 — 아래 예산을 다시 계산하라")
        let workoutStartAndFirstDepth = 5.0
        XCTAssertLessThanOrEqual(WorkoutRecoveryGate.restoringSessionTimeoutSeconds + workoutStartAndFirstDepth + stabilization, window,
                                 "회수 대기가 복구 창을 다 쓴다 — 남은 워크아웃이 없는데 회수 응답이 늦으면 다이브가 센서 상실 hold로 떨어진다")
    }

    // 실제 DiveSensorManager: 감싼 동안에만 '이어받는 중'이고(중첩은 바깥 값을 되돌린다), 워크아웃 없이도 그 안에서 받은 수심이 흐른다.
    @MainActor
    func testTheRestoreBracketHoldsOnlyForItsBodyAndDepthFlowsWithoutAWorkout() async throws {
        let suiteName = "WorkoutAttemptGateTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        XCTAssertFalse(sm.workoutStartRestoresPersistedSession)
        var inside = false
        var nested = true
        var afterNested = false
        sm.restoringPersistedSession(true) {
            inside = sm.workoutStartRestoresPersistedSession
            sm.restoringPersistedSession(false) { nested = sm.workoutStartRestoresPersistedSession }
            afterNested = sm.workoutStartRestoresPersistedSession
            sm.setDiveActive(true)
            sm.ingestHKDepth([HKDepthReading.builderReading(mostRecentMeters: 14.0, intervalEnd: Date())!], via: .builder)
        }
        XCTAssertTrue(inside, "감싼 호출 안에서 '이어받는 중'이 아니다 — 수중 재부팅 다이브의 회수가 2 s로 끝난다")
        XCTAssertFalse(nested)
        XCTAssertTrue(afterNested, "안쪽 감싸기가 바깥 값을 되돌리지 않는다")
        XCTAssertFalse(sm.workoutStartRestoresPersistedSession, "감싼 호출이 끝난 뒤에도 '이어받는 중'이다 — 다음 다이브의 회수까지 길어진다")
        XCTAssertFalse(sm.isWorkoutActive)
        XCTAssertEqual(sm.rawDepth, 14.0, accuracy: 1e-9, "워크아웃이 없는 동안 받은 HealthKit 수심이 수심이 되지 않았다")
        sm.setDiveActive(false)
        sm.stopMonitoring()
    }
}
