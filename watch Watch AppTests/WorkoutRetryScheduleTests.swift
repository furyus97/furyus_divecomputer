//
//  WorkoutRetryScheduleTests.swift
//  watch Watch AppTests
//
//  워크아웃 시작 재시도의 순수 판정(WorkoutRetrySchedule · WorkoutRecoveryGate · WorkoutFailureCode)을 표로 고정한다.
//  종결 상태가 없다: 실패한 시리즈 뒤에도 다이브가 살아 있고 워크아웃이 비활성이면 10·20·30·30… s 뒤 새 시리즈를 연다(다이브당 12 시리즈).
//  즉시 시도(decideImmediate): 앱 활성은 예약한 다음 시리즈의 때가 됐을 때만 연다(앞당기지 않는다). 입수(CM DidBegin)와 프리다이브
//  잠수 시작은 예약 상한이 아니라 각자의 몫(WorkoutEntryReserve — 다이브당 12, 60 s 간격, 서로 나눠 쓰지 않는다)을 쓴다.
//  어떤 오류 코드도 영구 거부로 분류하지 않는다 — 실제 코드가 기기에서 확인되지 않았다.
//  원장은 실제 WorkoutStartupLedger를 쓴다(세션은 메타타입 식별자로 흉내 — @MainActor 타입을 만들지 않으므로 async가 필요 없다).
//

import XCTest
import HealthKit
@testable import watch_Watch_App

final class WorkoutRetryScheduleTests: XCTestCase {

    private typealias S = WorkoutRetrySchedule
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let s1 = ObjectIdentifier(Int.self)
    private let s2 = ObjectIdentifier(String.self)
    private let s3 = ObjectIdentifier(Double.self)

    private func conditions(dive: Bool = true, active: Bool = false, hk: Bool = true, debug: Bool = false,
                            background: Bool = false, wearer: Bool = true) -> S.Conditions {
        S.Conditions(diveActive: dive, workoutActive: active, healthKitEnabled: hk, debugMode: debug,
                     appInBackground: background, wearerAllowsRestart: wearer)
    }

    // 시도 3개가 모두 실패해 시리즈가 실패한 원장.
    private func failedSeries(_ ledger: inout WorkoutStartupLedger) throws {
        let g = ledger.beginSeries(at: t0)
        let a1 = try XCTUnwrap(ledger.issueAttempt(generation: g, attempt: 1, at: t0))
        XCTAssertTrue(ledger.bind(s1, to: a1))
        XCTAssertEqual(ledger.decideFailure(ticket: a1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let a2 = try XCTUnwrap(ledger.issueAttempt(generation: ledger.generation, attempt: 2, at: t0))
        XCTAssertTrue(ledger.bind(s2, to: a2))
        XCTAssertEqual(ledger.decideFailure(ticket: a2, session: s2, retryAllowed: true, at: t0), .retry(nextAttempt: 3))
        let a3 = try XCTUnwrap(ledger.issueAttempt(generation: ledger.generation, attempt: 3, at: t0))
        XCTAssertTrue(ledger.bind(s3, to: a3))
        XCTAssertEqual(ledger.decideFailure(ticket: a3, session: s3, retryAllowed: true, at: t0), .fail)
    }

    // MARK: - 간격

    func testAttemptDelaysInsideASeries() {
        XCTAssertEqual(S.attemptDelay(beforeAttempt: 0), 0)
        XCTAssertEqual(S.attemptDelay(beforeAttempt: 1), 0, "시도 1은 기다리지 않는다 — 다이브 시작에서 세션 생성이 워터락 요청보다 앞서야 한다")
        XCTAssertEqual(S.attemptDelay(beforeAttempt: 2), 2, "시도 2 전 대기가 2 s가 아니다 — 1 s 간격은 앞 세션이 정리되기 전에 다시 실패했다")
        XCTAssertEqual(S.attemptDelay(beforeAttempt: 3), 5)
        XCTAssertEqual(S.attemptDelay(beforeAttempt: 4), 5)
        // 한 시리즈(시도 3개)는 7 s 안에 끝난다 — 첫 재시도 시리즈(10 s)보다 짧아야 시리즈가 겹치지 않는다.
        let seriesSpan = (1...3).map { S.attemptDelay(beforeAttempt: $0) }.reduce(0, +)
        XCTAssertEqual(seriesSpan, 7)
        XCTAssertLessThan(seriesSpan, S.seriesDelay(afterFailedSeries: 1) ?? 0)
    }

    func testSeriesDelaysAndTheCap() {
        XCTAssertEqual(S.maxSeriesPerDive, 12, "다이브당 시리즈 상한이 바뀌었다")
        XCTAssertNil(S.seriesDelay(afterFailedSeries: 0), "실패한 시리즈 없이 재시도를 예약한다")
        XCTAssertEqual(S.seriesDelay(afterFailedSeries: 1), 10)
        XCTAssertEqual(S.seriesDelay(afterFailedSeries: 2), 20)
        for n in 3...11 {
            XCTAssertEqual(S.seriesDelay(afterFailedSeries: n), 30, "실패 \(n)회 뒤 간격이 30 s가 아니다")
        }
        XCTAssertNil(S.seriesDelay(afterFailedSeries: 12), "12번째 시리즈가 실패했는데 또 연다 — 영구 거부에서 배터리를 태운다")
        XCTAssertNil(S.seriesDelay(afterFailedSeries: 40))
        XCTAssertNil(S.seriesDelay(afterFailedSeries: -1))
        XCTAssertEqual(S.blockedRecheckSeconds, 10)
    }

    // 계속 실패하는 다이브: 첫 시리즈 + 재시도 11번 = 12 시리즈, 그다음은 없다. 첫 실패부터 마지막 시리즈까지 약 5분.
    func testAPersistentFailureRunsTwelveSeriesAndThenStops() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        var failed = 0
        var opened = 0
        var clock: TimeInterval = 0
        while true {
            opened += 1
            try failedSeries(&ledger)
            failed += 1
            guard let delay = S.seriesDelay(afterFailedSeries: failed) else { break }
            clock += delay
            XCTAssertEqual(S.decide(scheduledGeneration: ledger.generation, ledger: ledger, failedSeries: failed,
                                    conditions: conditions()), .start, "시리즈 \(failed) 실패 뒤 다음 시리즈를 열지 않는다")
        }
        XCTAssertEqual(opened, 12)
        XCTAssertEqual(clock, 10 + 20 + 30 * 9)
        XCTAssertEqual(S.decide(scheduledGeneration: nil, ledger: ledger, failedSeries: failed, conditions: conditions()),
                       .drop(.budgetSpent), "상한 뒤에도 예약 판정이 새 시리즈를 연다")
        // 상한 뒤: 앱 활성은 열지 않고, 입수·잠수 시작은 자기 몫으로 연다 — 수면에서 다 쓴 상한이 물에 든 순간의 시도를 막지 않는다.
        XCTAssertEqual(S.decideImmediate(.foreground, ledger: ledger, failedSeries: failed, secondsSinceSeriesFailed: 3600,
                                         reserve: WorkoutEntryReserve(), now: t0, conditions: conditions()),
                       .drop(.budgetSpent), "상한 뒤에도 앱 활성이 새 시리즈를 연다")
        for trigger in [S.ImmediateTrigger.waterEntry, .dipStart] {
            XCTAssertEqual(S.decideImmediate(trigger, ledger: ledger, failedSeries: failed, secondsSinceSeriesFailed: 0,
                                             reserve: WorkoutEntryReserve(), now: t0, conditions: conditions()),
                           .start, "\(trigger): 수면에서 상한을 다 쓴 뒤 물에 든 순간의 재시도가 막힌다")
        }
    }

    // MARK: - 실행 판정

    func testDecisionTable() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&ledger)
        let g = ledger.generation
        func d(_ gen: Int? = nil, _ c: S.Conditions = S.Conditions(diveActive: true, workoutActive: false, healthKitEnabled: true,
                                                                       debugMode: false, appInBackground: false, wearerAllowsRestart: true),
               failed: Int = 1, on l: WorkoutStartupLedger? = nil) -> S.Verdict {
            S.decide(scheduledGeneration: gen, ledger: l ?? ledger, failedSeries: failed, conditions: c)
        }
        XCTAssertEqual(d(g), .start, "실패한 시리즈 뒤 다이브가 살아 있는데 재시도를 열지 않는다 — 종결 상태가 남아 있다")
        XCTAssertEqual(d(nil), .start, "즉시 시도(앱 활성·입수)가 열리지 않는다")
        XCTAssertEqual(d(g + 1), .drop(.staleSeries), "다른 경로가 새 시리즈를 연 뒤의 예약이 시리즈를 겹친다")
        XCTAssertEqual(d(g, conditions(dive: false)), .drop(.diveInactive), "다이브가 끝났는데 워크아웃을 새로 띄운다")
        XCTAssertEqual(d(g, conditions(active: true)), .drop(.workoutActive))
        XCTAssertEqual(d(g, conditions(hk: false)), .drop(.healthKitOff))
        XCTAssertEqual(d(g, conditions(debug: true)), .drop(.debugMode))
        XCTAssertEqual(d(g, failed: 12), .drop(.budgetSpent))
        XCTAssertEqual(d(g, failed: 11), .start)
        XCTAssertEqual(d(g, conditions(background: true)), .wait(.background), "백그라운드에서 시작을 시도한다")
        XCTAssertEqual(d(g, conditions(wearer: false)), .wait(.wearerReleasedLock),
                       "착용자가 푼 워터락을 되돌릴 수 있는데 새 세션을 연다")
        // 버림이 기다림보다 앞이다: 다이브가 끝났으면 백그라운드여도 다시 보지 않는다.
        XCTAssertEqual(d(g, conditions(dive: false, background: true)), .drop(.diveInactive))
        XCTAssertEqual(d(g, conditions(background: true, wearer: false)), .wait(.background))

        // 원장이 시작 중·활성·유휴이면 열지 않는다(실패한 시리즈 뒤 기다리는 중일 때만).
        var starting = ledger
        starting.beginSeries(at: t0)
        XCTAssertEqual(d(nil, on: starting), .drop(.notFailed), "진행 중인 시작 위에 시리즈를 겹친다")
        XCTAssertEqual(d(g, on: starting), .drop(.staleSeries))
        var idle = ledger
        idle.invalidate()
        XCTAssertEqual(d(nil, on: idle), .drop(.notFailed), "정지 뒤에 재시도가 워크아웃을 되살린다")
        XCTAssertEqual(d(idle.generation, on: idle), .drop(.notFailed))
        XCTAssertEqual(d(nil, on: WorkoutStartupLedger(maxAttempts: 3)), .drop(.notFailed))
    }

    // .start는 모든 조건의 논리곱이다.
    func testStartIsExactlyTheConjunctionOfItsConditions() throws {
        var failedLedger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&failedLedger)
        var startingLedger = failedLedger
        startingLedger.beginSeries(at: t0)
        let bools = [false, true]
        for ledgerFailed in bools {
            let ledger = ledgerFailed ? failedLedger : startingLedger
            for genMatches in [nil, true, false] as [Bool?] {
                let gen: Int? = genMatches.map { $0 ? ledger.generation : ledger.generation + 7 }
                for failed in [0, 1, 11, 12, 13] {
                    for dive in bools { for active in bools { for hk in bools { for debug in bools {
                        for background in bools { for wearer in bools {
                            let c = conditions(dive: dive, active: active, hk: hk, debug: debug, background: background, wearer: wearer)
                            let v = S.decide(scheduledGeneration: gen, ledger: ledger, failedSeries: failed, conditions: c)
                            let expected = (genMatches ?? true) && ledgerFailed && dive && !active && hk && !debug
                                && failed < S.maxSeriesPerDive && !background && wearer
                            XCTAssertEqual(v == .start, expected,
                                           "failed=\(ledgerFailed) gen=\(String(describing: genMatches)) series=\(failed) dive=\(dive) active=\(active) hk=\(hk) debug=\(debug) bg=\(background) wearer=\(wearer) → \(v.diagText)")
                            // 기다림은 버릴 이유가 하나도 없고 풀릴 수 있는 이유만 있을 때다.
                            let dropReason = !(genMatches ?? true) || !ledgerFailed || !dive || debug || !hk || active
                                || failed >= S.maxSeriesPerDive
                            if case .wait = v { XCTAssertFalse(dropReason, v.diagText) }
                            if case .drop = v { XCTAssertTrue(dropReason, v.diagText) }
                        } }
                    } } } }
                }
            }
        }
    }

    // 기다림은 상한을 쓰지 않는다 — 백그라운드나 착용자 해제가 풀리면 같은 예약이 그대로 시리즈를 연다.
    func testWaitingDoesNotSpendTheBudget() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&ledger)
        let g = ledger.generation
        var checks = 0
        var verdict = S.Verdict.drop(.notFailed)
        for state in [conditions(background: true), conditions(wearer: false), conditions(background: true),
                      conditions(wearer: false), conditions()] {
            checks += 1
            verdict = S.decide(scheduledGeneration: g, ledger: ledger, failedSeries: 1, conditions: state)
            if verdict == .start { break }
        }
        XCTAssertEqual(verdict, .start)
        XCTAssertEqual(checks, 5)
        // 그 사이 다른 경로가 새 시리즈를 열었으면 같은 예약은 버려진다(시리즈가 겹치지 않는다).
        var moved = ledger
        moved.beginSeries(at: t0)
        XCTAssertEqual(S.decide(scheduledGeneration: g, ledger: moved, failedSeries: 1, conditions: conditions()), .drop(.staleSeries))
    }

    // 실패한 시리즈 뒤 새 시리즈는 정상적으로 활성이 될 수 있고, 옛 시리즈의 늦은 성공은 여전히 무시된다.
    func testANewSeriesAfterAFailedOneCanActivateWhileTheOldOneStaysDead() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&ledger)
        let oldGeneration = ledger.generation
        XCTAssertEqual(S.decide(scheduledGeneration: oldGeneration, ledger: ledger, failedSeries: 1, conditions: conditions()), .start)
        let g = ledger.beginSeries(at: t0)
        let ticket = try XCTUnwrap(ledger.issueAttempt(generation: g, attempt: 1, at: t0))
        let s4 = ObjectIdentifier(Bool.self)
        XCTAssertTrue(ledger.bind(s4, to: ticket))
        XCTAssertEqual(ledger.decideSuccess(ticket: ticket, session: s4), .activate, "재시도 시리즈가 활성이 되지 못한다")
        XCTAssertEqual(ledger.phase, .active)
        XCTAssertEqual(S.decide(scheduledGeneration: nil, ledger: ledger, failedSeries: 1, conditions: conditions(active: true)),
                       .drop(.notFailed))
    }

    // MARK: - 회수 게이트와 오류 코드

    func testRecoveryGateTable() {
        let g = WorkoutRecoveryGate.self
        let eight = WorkoutFailureCode(domain: WorkoutFailureCode.healthKitDomain, code: 8)
        XCTAssertTrue(g.recoversFirst(checkedThisProcess: false, lastFailure: nil),
                      "이 프로세스의 첫 시작이 남은 세션을 회수하지 않는다 — 이전 프로세스가 남긴 세션이 새 시작을 막는다")
        XCTAssertFalse(g.recoversFirst(checkedThisProcess: true, lastFailure: nil),
                       "회수를 매번 먼저 한다 — 세션 생성이 워터락 요청 뒤로 밀린다")
        XCTAssertTrue(g.recoversFirst(checkedThisProcess: true, lastFailure: eight), "직전 실패가 '다른 워크아웃이 이미 있음'인데 회수하지 않는다")
        XCTAssertTrue(g.recoversFirst(checkedThisProcess: false, lastFailure: eight))
        for code in [0, 1, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 100] {
            XCTAssertFalse(g.recoversFirst(checkedThisProcess: true,
                                           lastFailure: WorkoutFailureCode(domain: WorkoutFailureCode.healthKitDomain, code: code)),
                           "HealthKit 코드 \(code)에 회수를 먼저 한다")
        }
        XCTAssertFalse(g.recoversFirst(checkedThisProcess: true, lastFailure: WorkoutFailureCode(domain: NSCocoaErrorDomain, code: 8)),
                       "다른 도메인의 8을 HealthKit의 8로 읽는다")
        XCTAssertEqual(g.timeoutSeconds, 2, "회수 타임아웃이 바뀌었다")
    }

    func testFailureCodeMatchesHealthKitAndReadsAnyError() {
        XCTAssertEqual(WorkoutFailureCode.healthKitDomain, HKErrorDomain)
        XCTAssertEqual(WorkoutFailureCode.anotherWorkoutSessionStarted, HKError.Code.errorAnotherWorkoutSessionStarted.rawValue)
        XCTAssertNil(WorkoutFailureCode(nil))
        let hk = WorkoutFailureCode(NSError(domain: HKErrorDomain, code: HKError.Code.errorAnotherWorkoutSessionStarted.rawValue))
        XCTAssertEqual(hk, WorkoutFailureCode(domain: HKErrorDomain, code: 8))
        XCTAssertTrue(hk?.isAnotherWorkoutSessionStarted ?? false)
        let other = WorkoutFailureCode(NSError(domain: "x", code: 14))
        XCTAssertEqual(other?.domain, "x")
        XCTAssertEqual(other?.code, 14)
        XCTAssertFalse(other?.isAnotherWorkoutSessionStarted ?? true)
    }

    // 어떤 코드도 재시도를 막지 않는다 — 재시도 판정에는 오류 코드 입력이 없고, 회수 게이트만 코드 8에 반응한다.
    func testNoErrorCodeIsTreatedAsPermanent() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&ledger)
        XCTAssertEqual(S.decide(scheduledGeneration: ledger.generation, ledger: ledger, failedSeries: 1, conditions: conditions()), .start)
        let code = try watchSource("WorkoutRetrySchedule.swift")
            .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        XCTAssertFalse(code.lowercased().contains("permanent"), "영구 거부 분류가 생겼다 — 실제 코드가 확인되기 전에는 모두 재시도한다")
        for signature in ["static func decide(scheduledGeneration: Int?, ledger: WorkoutStartupLedger, failedSeries: Int,",
                          "static func decideImmediate(_ trigger: ImmediateTrigger, ledger: WorkoutStartupLedger, failedSeries: Int,"] {
            let decide = try XCTUnwrap(code.range(of: signature), signature)
            let signatureEnd = try XCTUnwrap(code.range(of: "-> Verdict {", range: decide.upperBound..<code.endIndex))
            XCTAssertFalse(code[decide.upperBound..<signatureEnd.lowerBound].contains("WorkoutFailureCode"),
                           "재시도 판정이 오류 코드를 입력으로 받는다 — 특정 코드에서 재시도를 멈출 수 있게 된다")
        }
    }

    // MARK: - 즉시 시도: 앱 활성은 앞당기지 않고, 입수·잠수 시작은 각자의 몫으로

    private func immediate(_ trigger: S.ImmediateTrigger, _ ledger: WorkoutStartupLedger, failed: Int = 1,
                           sinceFailed: TimeInterval = 3600, reserve: WorkoutEntryReserve = WorkoutEntryReserve(),
                           at now: Date? = nil, _ c: S.Conditions? = nil) -> S.Verdict {
        S.decideImmediate(trigger, ledger: ledger, failedSeries: failed, secondsSinceSeriesFailed: sinceFailed,
                          reserve: reserve, now: now ?? t0, conditions: c ?? conditions())
    }

    func testImmediateDecisionTable() throws {
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&ledger)
        // 앱 활성: 실패 n번 뒤의 예약 간격(10·20·30 s)이 지났을 때만.
        XCTAssertEqual(immediate(.foreground, ledger, failed: 1, sinceFailed: 9.9), .drop(.notDue),
                       "앱 활성이 예약한 다음 시리즈를 앞당긴다 — 손목을 들 때마다 상한을 더 빨리 쓴다")
        XCTAssertEqual(immediate(.foreground, ledger, failed: 1, sinceFailed: 10), .start)
        XCTAssertEqual(immediate(.foreground, ledger, failed: 2, sinceFailed: 19), .drop(.notDue))
        XCTAssertEqual(immediate(.foreground, ledger, failed: 2, sinceFailed: 20), .start)
        XCTAssertEqual(immediate(.foreground, ledger, failed: 7, sinceFailed: 29.5), .drop(.notDue))
        XCTAssertEqual(immediate(.foreground, ledger, failed: 7, sinceFailed: 30), .start)
        XCTAssertEqual(immediate(.foreground, ledger, failed: 11, sinceFailed: 30), .start)
        XCTAssertEqual(immediate(.foreground, ledger, failed: 12, sinceFailed: 3600), .drop(.budgetSpent))
        XCTAssertEqual(immediate(.foreground, ledger, failed: 0, sinceFailed: 3600), .drop(.notDue),
                       "실패한 시리즈 없이 앱 활성이 시리즈를 연다")
        XCTAssertEqual(immediate(.foreground, ledger, failed: 1, sinceFailed: .nan), .drop(.notDue))
        // 기다리던 시리즈(백그라운드 재확인 중)는 앱이 앞에 오면 바로 연다 — 앱 활성 시도가 있는 이유.
        XCTAssertEqual(immediate(.foreground, ledger, sinceFailed: 40), .start)
        XCTAssertEqual(immediate(.foreground, ledger, sinceFailed: 40, conditions(wearer: false)), .wait(.wearerReleasedLock))

        // 입수·잠수 시작: 예약 상한과 실패 시각을 보지 않는다 — 받은 몫만.
        var spent = WorkoutEntryReserve()
        for i in 0..<WorkoutEntryReserve.maxSeries { spent.noteOpened(at: t0.addingTimeInterval(Double(i) * 100)) }
        for trigger in [S.ImmediateTrigger.waterEntry, .dipStart] {
            XCTAssertEqual(immediate(trigger, ledger, failed: 12, sinceFailed: 0), .start, "\(trigger): 상한을 다 쓴 뒤 막힌다")
            XCTAssertEqual(immediate(trigger, ledger, failed: 40, sinceFailed: 0), .start)
            XCTAssertEqual(immediate(trigger, ledger, failed: 1, sinceFailed: 0.5), .start, "\(trigger): 예약의 때를 기다린다")
            var used = WorkoutEntryReserve()
            used.noteOpened(at: t0)
            XCTAssertEqual(immediate(trigger, ledger, reserve: used, at: t0.addingTimeInterval(59)), .drop(.entryTooSoon),
                           "\(trigger): 손목이 물을 드나들 때마다 시리즈를 연다")
            XCTAssertEqual(immediate(trigger, ledger, reserve: used, at: t0.addingTimeInterval(60)), .start)
            XCTAssertEqual(immediate(trigger, ledger, reserve: spent, at: t0.addingTimeInterval(99_999)), .drop(.entryReserveSpent))
            XCTAssertEqual(immediate(trigger, ledger, conditions(background: true)), .wait(.background))
            XCTAssertEqual(immediate(trigger, ledger, conditions(wearer: false)), .wait(.wearerReleasedLock),
                           "\(trigger): 착용자가 푼 잠금을 재시도가 되돌릴 수 있다")
        }

        // 예산과 무관한 버림은 세 계기 모두에서 예산보다 앞이다.
        for trigger in [S.ImmediateTrigger.foreground, .waterEntry, .dipStart] {
            XCTAssertEqual(immediate(trigger, ledger, conditions(dive: false)), .drop(.diveInactive))
            XCTAssertEqual(immediate(trigger, ledger, conditions(active: true)), .drop(.workoutActive))
            XCTAssertEqual(immediate(trigger, ledger, conditions(hk: false)), .drop(.healthKitOff))
            XCTAssertEqual(immediate(trigger, ledger, conditions(debug: true)), .drop(.debugMode))
            var starting = ledger
            starting.beginSeries(at: t0)
            XCTAssertEqual(immediate(trigger, starting), .drop(.notFailed), "\(trigger): 진행 중인 시작 위에 시리즈를 겹친다")
            XCTAssertEqual(immediate(trigger, WorkoutStartupLedger(maxAttempts: 3)), .drop(.notFailed))
        }
        XCTAssertEqual(immediate(.waterEntry, ledger, reserve: spent, conditions(dive: false)), .drop(.diveInactive))
        XCTAssertEqual(immediate(.dipStart, ledger, reserve: spent, conditions(dive: false)), .drop(.diveInactive))
    }

    // 즉시 시도의 .start는 모든 조건의 논리곱이다(계기마다 자기 예산).
    func testImmediateStartIsExactlyTheConjunctionOfItsConditions() throws {
        var failedLedger = WorkoutStartupLedger(maxAttempts: 3)
        try failedSeries(&failedLedger)
        var startingLedger = failedLedger
        startingLedger.beginSeries(at: t0)
        var tooSoon = WorkoutEntryReserve()
        tooSoon.noteOpened(at: t0.addingTimeInterval(-30))
        var spent = WorkoutEntryReserve()
        for i in 0..<WorkoutEntryReserve.maxSeries { spent.noteOpened(at: t0.addingTimeInterval(-10_000 + Double(i) * 100)) }
        let reserves: [(WorkoutEntryReserve, Bool)] = [(WorkoutEntryReserve(), true), (tooSoon, false), (spent, false)]
        let bools = [false, true]
        for trigger in [S.ImmediateTrigger.foreground, .waterEntry, .dipStart] {
            for ledgerFailed in bools {
                let ledger = ledgerFailed ? failedLedger : startingLedger
                for failed in [0, 1, 2, 11, 12, 13] {
                    for since in [0.0, 9.9, 10.0, 19.9, 20.0, 29.9, 30.0, 500.0] {
                        for (reserve, reserveOpen) in reserves {
                            for dive in bools { for active in bools { for hk in bools { for debug in bools {
                                for background in bools { for wearer in bools {
                                    let c = conditions(dive: dive, active: active, hk: hk, debug: debug, background: background, wearer: wearer)
                                    let v = S.decideImmediate(trigger, ledger: ledger, failedSeries: failed, secondsSinceSeriesFailed: since,
                                                              reserve: reserve, now: t0, conditions: c)
                                    let common = ledgerFailed && dive && !active && hk && !debug
                                    let budget: Bool
                                    switch trigger {
                                    case .foreground:
                                        budget = failed < S.maxSeriesPerDive && (S.seriesDelay(afterFailedSeries: failed).map { since >= $0 } ?? false)
                                    case .waterEntry, .dipStart:
                                        budget = reserveOpen
                                    }
                                    let expected = common && budget && !background && wearer
                                    XCTAssertEqual(v == .start, expected,
                                                   "\(trigger) failed=\(ledgerFailed) series=\(failed) since=\(since) reserve=\(reserveOpen) dive=\(dive) active=\(active) hk=\(hk) debug=\(debug) bg=\(background) wearer=\(wearer) → \(v.diagText)")
                                    if case .wait = v { XCTAssertTrue(common && budget, v.diagText) }
                                    if case .drop = v { XCTAssertFalse(common && budget, v.diagText) }
                                } }
                            } } } }
                        }
                    }
                }
            }
        }
    }

    func testEntryReserveTable() {
        XCTAssertEqual(WorkoutEntryReserve.maxSeries, 12)
        XCTAssertEqual(WorkoutEntryReserve.minSpacingSeconds, 60)
        var r = WorkoutEntryReserve()
        XCTAssertNil(r.refusal(at: t0))
        r.noteOpened(at: t0)
        XCTAssertEqual(r.opened, 1)
        XCTAssertEqual(r.lastOpenedAt, t0)
        XCTAssertEqual(r.refusal(at: t0), .entryTooSoon)
        XCTAssertEqual(r.refusal(at: t0.addingTimeInterval(59.9)), .entryTooSoon)
        XCTAssertNil(r.refusal(at: t0.addingTimeInterval(60)))
        XCTAssertEqual(r.refusal(at: t0.addingTimeInterval(-1)), .entryTooSoon, "시계가 뒤로 가면 간격이 지난 것으로 본다")
        for i in 1..<WorkoutEntryReserve.maxSeries { r.noteOpened(at: t0.addingTimeInterval(Double(i) * 60)) }
        XCTAssertEqual(r.opened, 12)
        XCTAssertEqual(r.refusal(at: t0.addingTimeInterval(100_000)), .entryReserveSpent)
    }

    // MARK: - 다이브(세션) 한 개의 재시도 재생 — DiveSensorManager의 배선을 순수 판정으로 옮긴 것

    // 배선(WorkoutStartupWiringContractTests가 소스로 고정): 시리즈를 열면 원장 beginSeries, 시도 3개(0·2·7 s)가 모두 실패하면
    // 7 s 뒤 시리즈 실패 → 실패 수 +1·실패 시각 기록·seriesDelay 뒤 예약 판정(decide). 예약이 기다림이면 10 s 뒤 다시 본다.
    // 앱 활성·입수·잠수 시작은 decideImmediate — 입수는 입수 몫, 잠수 시작은 잠수 시작 몫을 받고, 열면 그 몫을 쓴다.
    // sharedReserve는 대조용이다(잠수 시작도 입수 몫을 쓰는 배선 — 지금 규칙이 아니다). 이 재생은 모든 시도가 실패하는 다이브(영구 거부)다.
    private struct RetryReplay {
        struct Opened: Equatable { let at: TimeInterval; let why: String }
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        var failedSeries = 0
        var lastFailedAt: TimeInterval = -.infinity
        var entryReserve = WorkoutEntryReserve()
        var dipReserve = WorkoutEntryReserve()
        var opened: [Opened] = []
        var budgetSpentAt: TimeInterval?
        private var failsAt: TimeInterval?
        private var check: (at: TimeInterval, generation: Int)?
        let base: Date
        let sharedReserve: Bool

        init(base: Date, sharedReserve: Bool = false) {
            self.base = base
            self.sharedReserve = sharedReserve
        }

        mutating func open(_ why: String, at t: TimeInterval) {
            ledger.beginSeries(at: base.addingTimeInterval(t))
            opened.append(Opened(at: t, why: why))
            failsAt = t + 7
        }

        private mutating func failCurrentSeries(at t: TimeInterval) {
            let d = base.addingTimeInterval(t)
            for n in 1...3 {
                guard let ticket = ledger.issueAttempt(generation: ledger.generation, attempt: n, at: d) else { return }
                let session = [ObjectIdentifier(Int.self), ObjectIdentifier(String.self), ObjectIdentifier(Double.self)][n - 1]
                _ = ledger.bind(session, to: ticket)
                _ = ledger.decideFailure(ticket: ticket, session: session, retryAllowed: true, at: d)
            }
            failedSeries += 1
            lastFailedAt = t
            if failedSeries == WorkoutRetrySchedule.maxSeriesPerDive { budgetSpentAt = t }
            check = WorkoutRetrySchedule.seriesDelay(afterFailedSeries: failedSeries).map { (t + $0, ledger.generation) }
        }

        private mutating func immediate(_ trigger: WorkoutRetrySchedule.ImmediateTrigger, why: String, at t: TimeInterval,
                                        conditions: WorkoutRetrySchedule.Conditions) {
            let now = base.addingTimeInterval(t)
            let usesDipReserve = trigger == .dipStart && !sharedReserve
            let verdict = WorkoutRetrySchedule.decideImmediate(trigger, ledger: ledger, failedSeries: failedSeries,
                                                               secondsSinceSeriesFailed: t - lastFailedAt,
                                                               reserve: usesDipReserve ? dipReserve : entryReserve,
                                                               now: now, conditions: conditions)
            guard verdict == .start else { return }
            if trigger != .foreground {
                if usesDipReserve { dipReserve.noteOpened(at: now) } else { entryReserve.noteOpened(at: now) }
            }
            open(why, at: t)
        }

        // 한 순간(t)의 사건: 시리즈 실패 → 예약 판정 → 앱 활성 → 입수 → 잠수 시작 순서.
        mutating func step(at t: TimeInterval, conditions: (TimeInterval) -> WorkoutRetrySchedule.Conditions,
                           foreground: Bool, cmBegin: Bool, dipStart: Bool) {
            if let f = failsAt, t >= f { failsAt = nil; failCurrentSeries(at: f) }
            if let c = check, t >= c.at {
                check = nil
                switch WorkoutRetrySchedule.decide(scheduledGeneration: c.generation, ledger: ledger, failedSeries: failedSeries,
                                                   conditions: conditions(t)) {
                case .start: open("retry", at: t)
                case .wait: check = (t + WorkoutRetrySchedule.blockedRecheckSeconds, c.generation)
                case .drop: break
                }
            }
            if foreground { immediate(.foreground, why: "active", at: t, conditions: conditions(t)) }
            if cmBegin { immediate(.waterEntry, why: "cm_begin", at: t, conditions: conditions(t)) }
            if dipStart { immediate(.dipStart, why: "fd_dip", at: t, conditions: conditions(t)) }
        }
    }

    // 0.5 s 간격으로 재생한다. raiseEvery: 손목을 드는 간격(nil = 들지 않음), cmBegins/cmEvery: CM DidBegin 시각, dips/dipEvery: 잠수 시작 시각.
    private func replay(until end: TimeInterval, raiseEvery: TimeInterval?, cmBegins: Set<TimeInterval> = [],
                        cmEvery: TimeInterval? = nil, cmUntil: TimeInterval = .infinity, dips: Set<TimeInterval> = [],
                        dipEvery: TimeInterval? = nil, background: ClosedRange<TimeInterval>? = nil,
                        sharedReserve: Bool = false) -> RetryReplay {
        var r = RetryReplay(base: t0, sharedReserve: sharedReserve)
        r.open("start", at: 0)
        var t: TimeInterval = 0.5
        func every(_ period: TimeInterval?) -> Bool { period.map { t.truncatingRemainder(dividingBy: $0) == 0 } ?? false }
        while t <= end {
            let cm = cmBegins.contains(t) || (every(cmEvery) && t <= cmUntil)
            let dip = dips.contains(t) || every(dipEvery)
            r.step(at: t, conditions: { now in
                self.conditions(background: background?.contains(now) ?? false)
            }, foreground: every(raiseEvery) && !(background?.contains(t) ?? false), cmBegin: cm, dipStart: dip)
            t += 0.5
        }
        return r
    }

    // 지적된 그대로: 수면에서 시작이 계속 거부되는 동안 손목을 15 s마다 든다. 앱 활성은 예약을 앞당기지 않으므로 상한을 쓰는
    // 시각이 손목을 들지 않을 때와 같고(≈ 6.4분), 앱 활성이 연 시리즈는 없다. 그 뒤 10분에 물에 들어가면 입수 몫으로 한 번 연다.
    func testSurfaceWristRaisesNeitherSpendTheBudgetFasterNorBlockTheWaterEntry() {
        let quiet = replay(until: 1_000, raiseEvery: nil, cmBegins: [600])
        let raised = replay(until: 1_000, raiseEvery: 15, cmBegins: [600])
        let spentQuiet = quiet.budgetSpentAt ?? .nan
        XCTAssertEqual(spentQuiet, 7 * 12 + 10 + 20 + 30 * 9, "재생 입력이 바뀌었다 — 상한을 쓰는 시각을 다시 확인하라")
        XCTAssertEqual(raised.budgetSpentAt, quiet.budgetSpentAt, "손목을 들 때마다 예약 상한을 더 빨리 쓴다")
        XCTAssertEqual(raised.opened.filter { $0.why == "active" }.count, 0, "앱 활성이 예약에 없던 시리즈를 열었다")
        for r in [quiet, raised] {
            XCTAssertEqual(r.opened.filter { $0.why == "start" || $0.why == "retry" }.count, 12)
            XCTAssertEqual(r.opened.filter { $0.why == "cm_begin" }, [RetryReplay.Opened(at: 600, why: "cm_begin")],
                           "수면에서 상한을 다 쓴 뒤 입수(CM DidBegin)의 재시도가 열리지 않는다")
            XCTAssertEqual(r.entryReserve.opened, 1)
            XCTAssertEqual(r.dipReserve.opened, 0)
        }
        // 지금 규칙이 아니면(입수도 예약 상한을 보면) 같은 입수는 버려진다 — 대조.
        var ledger = WorkoutStartupLedger(maxAttempts: 3)
        try? failedSeries(&ledger)
        XCTAssertEqual(S.decide(scheduledGeneration: nil, ledger: ledger, failedSeries: 12, conditions: conditions()), .drop(.budgetSpent))
    }

    // 앱 활성이 있는 이유는 그대로다: 백그라운드라 기다리던 예약 시리즈를 앱이 앞에 오는 순간 연다(10 s 재확인을 기다리지 않는다).
    func testForegroundStillOpensASeriesThatWasWaitingInTheBackground() {
        let r = replay(until: 200, raiseEvery: 125, background: 15...124.5)
        // 첫 시리즈 실패 7 s → 예약 17 s(백그라운드 — 기다림, 27·37·…·117·127 s에 다시 본다). 125 s에 앱이 앞에 온다.
        XCTAssertEqual(r.opened.first { $0.at > 7 }, RetryReplay.Opened(at: 125, why: "active"),
                       "기다리던 시리즈를 앱 활성이 열지 않는다 — 다음 재확인(127 s)까지 기다렸다")
    }

    // 최악: 3시간 세션, 손목을 15 s마다 들고 손목이 10 s마다 물을 드나들고 90 s마다 잠수한다. 열리는 시리즈는 예약 12 + 입수 12 +
    // 잠수 시작 12 = 36을 넘지 않고, 같은 몫의 시리즈는 60 s보다 붙지 않는다(종전 상한은 12 시리즈 · 36 시도 → 36 시리즈 · 108 시도).
    func testTheWorstCaseIsBoundedByTheThreeBudgets() {
        let r = replay(until: 3 * 3600, raiseEvery: 15, cmEvery: 10, dipEvery: 90)
        let entry = r.opened.filter { $0.why == "cm_begin" }
        let dip = r.opened.filter { $0.why == "fd_dip" }
        let scheduled = r.opened.filter { $0.why != "cm_begin" && $0.why != "fd_dip" }
        XCTAssertLessThanOrEqual(scheduled.count, WorkoutRetrySchedule.maxSeriesPerDive, "예약·앱 활성이 상한보다 많이 열었다")
        XCTAssertEqual(entry.count, WorkoutEntryReserve.maxSeries)
        XCTAssertEqual(dip.count, WorkoutEntryReserve.maxSeries)
        XCTAssertLessThanOrEqual(r.opened.count, WorkoutRetrySchedule.maxSeriesPerDive + 2 * WorkoutEntryReserve.maxSeries)
        XCTAssertEqual(WorkoutRetrySchedule.maxSeriesPerDive + 2 * WorkoutEntryReserve.maxSeries, 36)
        for kind in [entry, dip] {
            for (a, b) in zip(kind, kind.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.at - a.at, WorkoutEntryReserve.minSpacingSeconds, "같은 몫의 시리즈가 60 s 안에 다시 열렸다")
            }
        }
        XCTAssertLessThan(max(entry.last?.at ?? .infinity, dip.last?.at ?? .infinity), 3600, "재생 입력 확인 — 두 몫은 첫 시간 안에 다 쓰인다")
    }

    // 프리다이브 세션: 보트에서 10분(상한을 다 쓴다) 뒤 3분마다 잠수. 잠수 시작마다 잠수 시작 몫으로 한 번씩 연다 — 12번째 잠수까지.
    func testEachFreediveDipGetsARetryAfterTheSurfaceSpentTheBudget() {
        let dips = Set((0..<15).map { 600 + Double($0) * 180 })
        let r = replay(until: 600 + 180 * 14 + 60, raiseEvery: 20, dips: dips)
        let perDip = r.opened.filter { $0.why == "fd_dip" }
        XCTAssertEqual(perDip.map(\.at), Array(dips.sorted().prefix(WorkoutEntryReserve.maxSeries)),
                       "잠수 시작이 자기 몫으로 재시도를 열지 않는다")
        XCTAssertEqual(r.opened.filter { $0.why == "start" || $0.why == "retry" }.count, 12)
    }

    // 수면에서 손목이 물을 드나들어(CM DidBegin 30 s마다, 15분) 입수 몫을 다 써도 그 뒤의 잠수는 저마다 재시도를 받는다.
    // 대조: 잠수 시작도 입수 몫을 쓰면 첫 잠수부터 아무것도 열리지 않는다(지적된 결함과 같은 꼴 — 수면 활동이 물속의 몫을 먹는다).
    func testSurfaceSplashesThatSpendTheEntryReserveLeaveEveryDipItsRetry() {
        let dips = Set((0..<12).map { 900 + Double($0) * 180 })
        let r = replay(until: 900 + 180 * 11 + 60, raiseEvery: 20, cmEvery: 30, cmUntil: 899, dips: dips)
        XCTAssertEqual(r.entryReserve.opened, WorkoutEntryReserve.maxSeries, "재생 입력 확인 — 수면의 물 튐이 입수 몫을 다 쓴다")
        XCTAssertLessThan(r.opened.filter { $0.why == "cm_begin" }.last?.at ?? .infinity, 900)
        XCTAssertEqual(r.opened.filter { $0.why == "fd_dip" }.map(\.at), dips.sorted(),
                       "수면에서 입수 몫을 다 쓴 뒤 잠수 시작의 재시도가 열리지 않는다")
        let shared = replay(until: 900 + 180 * 11 + 60, raiseEvery: 20, cmEvery: 30, cmUntil: 899, dips: dips, sharedReserve: true)
        XCTAssertEqual(shared.opened.filter { $0.why == "fd_dip" }.count, 0, "대조 불성립")
    }

    private func watchSource(_ name: String, file: StaticString = #filePath) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App").appendingPathComponent(name), encoding: .utf8)
    }
}
