//
//  WorkoutStartupLedgerTests.swift
//  watch Watch AppTests
//
//  워크아웃 시작 원장(WorkoutStartupLedger)의 판정을 고정한다 — 한 실패의 두 채널 보고는 한 번만 센다, 남의 세션 이벤트는
//  무시한다, 같은 번호의 재시도는 세션 하나만 만든다, 성공은 지금 시도의 세션만, 서로 다른 3회 실패면 시리즈 실패(세대 증가),
//  beginCollection 실패라도 세션이 돌고 있으면 활성으로 둔다, 활성 세션의 OS 회수는 재무장. 시리즈 실패는 종결이 아니다 —
//  다음 시리즈는 WorkoutRetrySchedule이 연다(WorkoutRetryScheduleTests). 워치독의 WRITER 재무장 판정(WorkoutWriterWatchdog)도 표로 고정한다.
//
//  세션은 ObjectIdentifier로만 구별하므로 실제 HKWorkoutSession 없이 메타타입 식별자로 흉내 낸다(할당 없음 —
//  @MainActor 타입을 만들지 않으므로 async가 필요 없다). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

final class WorkoutStartupLedgerTests: XCTestCase {

    private typealias L = WorkoutStartupLedger
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let s1 = ObjectIdentifier(Int.self)
    private let s2 = ObjectIdentifier(String.self)
    private let s3 = ObjectIdentifier(Double.self)
    private let s4 = ObjectIdentifier(Bool.self)

    /// 새 시리즈를 열고 시도 1을 발급해 세션에 묶는다.
    private func startedLedger(session: ObjectIdentifier) throws -> (L, L.Ticket) {
        var l = L(maxAttempts: 3)
        let g = l.beginSeries(at: t0)
        let ticket = try XCTUnwrap(l.issueAttempt(generation: g, attempt: 1, at: t0))
        XCTAssertTrue(l.bind(session, to: ticket))
        return (l, ticket)
    }

    // MARK: - 한 번의 실패는 한 번의 판정

    func testOneFailureReportedOnBothChannelsSchedulesOneRetry() throws {
        var (l, t1) = try startedLedger(session: s1)
        // didFailWithError가 먼저, 같은 시도의 beginCollection 실패가 뒤에.
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "같은 실패의 두 번째 채널 보고가 재시도를 하나 더 예약한다 — 실패 한 번이 시도 1과 2를 함께 쓴다")
        XCTAssertEqual(l.failedAttempts, 1, "실패 한 번이 두 번 계산됐다")

        // 순서가 반대여도(beginCollection 먼저) 판정은 한 번이다.
        var (m, u1) = try startedLedger(session: s1)
        XCTAssertEqual(m.decideFailure(ticket: u1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        XCTAssertEqual(m.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "beginCollection 실패 뒤의 didFail이 '이미 올라간 시도 2'의 실패로 계산된다 — 한 번도 돌지 않은 시도가 소모된다")
        XCTAssertEqual(m.failedAttempts, 1)

        // 세션 없이 티켓만 있는 두 번째 보고(생성 예외 경로)도 같은 시도라면 무시된다.
        var (n, v1) = try startedLedger(session: s1)
        XCTAssertEqual(n.decideFailure(ticket: v1, session: nil, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        XCTAssertEqual(n.decideFailure(ticket: v1, session: nil, retryAllowed: true, at: t0), .ignore(.alreadyDecided))
    }

    func testDuplicateRetryCreatesOnlyOneAttempt() throws {
        var (l, _) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let g = l.generation
        XCTAssertNotNil(l.issueAttempt(generation: g, attempt: 2, at: t0), "예약된 재시도가 발급되지 않는다")
        XCTAssertNil(l.issueAttempt(generation: g, attempt: 2, at: t0),
                     "같은 번호의 재시도가 두 번 발급된다 — 두 번째 세션이 첫 세션을 end() 없이 덮어써 고아로 만든다")
        XCTAssertNil(l.issueAttempt(generation: g, attempt: 3, at: t0), "예약되지 않은 번호의 시도가 발급된다")
        XCTAssertNil(l.issueAttempt(generation: g, attempt: 1, at: t0), "시리즈 도중에 시도 1이 다시 발급된다")
    }

    func testFailureFromNonCurrentSessionIsIgnored() throws {
        var (l, _) = try startedLedger(session: s2)
        // s1 = 밀려난 형제·이미 끝낸 세션·지난 시도의 세션. errorAnotherWorkoutSessionStarted가 여기로 온다.
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "남의 세션 실패가 지금 시도의 실패로 계산된다 — 살아 있는 새 세션이 끝나고 시도가 소모된다")
        XCTAssertEqual(l.failedAttempts, 0)
        XCTAssertEqual(l.currentSession, s2, "남의 세션 이벤트가 현재 세션 참조를 지웠다")
        XCTAssertEqual(l.phase, .starting)
    }

    func testThreeGenuineFailuresFailExactlyOnce() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s2, retryAllowed: true, at: t0), .retry(nextAttempt: 3))
        let t3 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 3, at: t0))
        XCTAssertTrue(l.bind(s3, to: t3))
        XCTAssertEqual(l.decideFailure(ticket: t3, session: s3, retryAllowed: true, at: t0), .fail,
                       "서로 다른 세 시도가 실패했는데 시리즈 실패가 아니다")
        XCTAssertEqual(l.failedAttempts, 3)
        XCTAssertEqual(l.phase, .failed)
        // 같은 마지막 시도의 두 번째 보고·지난 시도의 늦은 보고는 시리즈 실패를 다시 내지 않는다.
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s3, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertEqual(l.decideFailure(ticket: t3, session: s3, retryAllowed: true, at: t0), .ignore(.staleGeneration),
                       "시리즈 실패 뒤의 같은 시도 보고가 판정을 다시 낸다 — 콜백과 재시도 예약이 두 번")
        XCTAssertEqual(l.decideFailure(ticket: t2, session: nil, retryAllowed: true, at: t0), .ignore(.staleGeneration))
    }

    func testTwoFailuresDoNotReachTheTerminalState() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        // 시도 1의 두 번째 채널 + 밀려난 형제 세션 두 개가 더 보고해도 여전히 시도 2 대기다.
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s4, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s2), .activate,
                       "실패 한 번(두 채널)과 형제 세션 잡음 뒤의 정상 재시도가 활성이 되지 못한다")
    }

    func testHealthKitOffMakesTheFirstFailureTerminal() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: false, at: t0), .fail,
                       "HealthKit이 꺼졌는데 시리즈 안에서 재시도한다(설정이 꺼지면 남은 시도와 무관하게 시리즈 실패)")
    }

    // MARK: - 늦은 성공·예약 재시도

    func testLateSuccessFromEndedAttemptIsIgnored() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .ignore(.notCurrentSession),
                       "이미 실패로 끝낸 시도 1의 늦은 beginCollection 성공이 활성으로 표시된다 — 끝난 세션을 살아 있다고 믿는다")
        XCTAssertEqual(l.phase, .starting)
        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s2), .activate)
        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s2), .ignore(.alreadyDecided), "같은 성공이 두 번 활성이 된다")
    }

    func testSuccessMustComeFromTheBoundSession() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s2), .ignore(.notCurrentSession),
                       "지금 시도의 티켓을 들고 온 다른 세션의 성공을 받았다")
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .activate)
    }

    func testRetryQueuedBeforeTerminalDoesNothing() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideFailure(ticket: t2, session: s2, retryAllowed: true, at: t0), .retry(nextAttempt: 3))
        let seriesGeneration = l.generation   // 재시도 클로저가 캡처하는 세대
        let t3 = try XCTUnwrap(l.issueAttempt(generation: seriesGeneration, attempt: 3, at: t0))
        XCTAssertTrue(l.bind(s3, to: t3))
        XCTAssertEqual(l.decideFailure(ticket: t3, session: s3, retryAllowed: true, at: t0), .fail)
        XCTAssertNotEqual(l.generation, seriesGeneration,
                          "시리즈 실패가 세대를 올리지 않는다 — 이 시리즈로 예약된 재시도·늦은 성공이 실패 처리 뒤에 세션을 몰래 되살린다")
        for n in 1...4 {
            XCTAssertNil(l.issueAttempt(generation: seriesGeneration, attempt: n, at: t0),
                         "시리즈 실패 뒤 옛 세대의 시도 \(n)이 발급된다")
        }
        XCTAssertEqual(l.decideSuccess(ticket: t3, session: s3), .ignore(.staleGeneration),
                       "시리즈 실패 뒤 늦은 성공이 활성으로 표시된다")
        XCTAssertEqual(l.phase, .failed)
    }

    func testInvalidateDropsEverythingInFlight() throws {
        var (l, t1) = try startedLedger(session: s1)
        let g = l.generation
        l.invalidate()
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .ignore(.staleGeneration), "정지 뒤 늦은 성공이 활성이 된다")
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertNil(l.issueAttempt(generation: g, attempt: 1, at: t0))
        XCTAssertEqual(l.phase, .idle)
        XCTAssertNil(l.inFlightAge(now: t0))
    }

    // MARK: - H10: 활성 세션의 OS 회수는 지금과 똑같이 재무장

    func testGenuineReclaimOfCurrentActiveSessionReArms() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .activate)
        var ended = l
        XCTAssertEqual(ended.decideSessionEnded(s1, retryAllowed: true, at: t0), .reArm,
                       "활성 세션이 OS에 회수(.ended/.stopped)됐는데 재무장하지 않는다 — HR·수온·6 m 아래 수심이 무복구로 끊긴다")
        XCTAssertEqual(ended.phase, .idle)
        XCTAssertNil(ended.currentSession)
        var failed = l
        XCTAssertEqual(failed.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .reArm,
                       "활성 세션의 didFailWithError를 재무장하지 않는다")
        // 활성 세션에 대한 늦은 시작 티켓 보고는 회수가 아니다.
        var late = l
        XCTAssertEqual(late.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .ignore(.alreadyDecided))
        XCTAssertEqual(late.phase, .active)
    }

    func testEndedEventFromOldSessionDoesNotReArmLiveSession() throws {
        // s1이 끝나고(재시도·워치독·정지) s2가 활성이 된 뒤에 s1의 .ended가 도착한다.
        var (l, _) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s2), .activate)
        XCTAssertEqual(l.decideSessionEnded(s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "옛 세션의 .ended가 살아 있는 세션의 회수로 읽힌다 — 현재 참조를 버리고 재무장 예산을 쓰고, 새 세션이 살아 있는 세션을 밀어낸다")
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "옛 세션의 didFail이 활성 세션의 회수로 읽힌다")
        XCTAssertEqual(l.phase, .active)
        XCTAssertEqual(l.currentSession, s2)
    }

    // 결과가 정해지지 않은 지금 시도의 세션이 .ended/.stopped로 끝난 것은 그 시도의 실패 보고다 — 버리면 종료만 알리는 실패에
    // 원장이 .starting에 멈추고(콜백도 워크아웃도 없다), 뒤늦은 beginCollection 성공이 죽은 세션을 활성으로 만든다.
    func testEndOfStartingSessionCountsAsThatAttemptsFailureOnce() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideSessionEnded(s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2),
                       "시작 중인 지금 시도의 세션이 끝났는데 실패로 판정하지 않는다 — 원장이 .starting에 멈춘다")
        XCTAssertEqual(l.failedAttempts, 1)
        XCTAssertNil(l.currentSession)
        // 같은 시도의 다른 채널 보고(didFail·beginCollection 실패)는 두 번째로 세지 않는다.
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertEqual(l.decideSessionEnded(s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       ".stopped 뒤의 .ended가 같은 시도를 두 번 센다")
        XCTAssertEqual(l.failedAttempts, 1, "종료 알림과 실패 보고가 한 시도를 두 번 셌다")
        // 종료로 끝난 시도의 늦은 beginCollection 성공은 죽은 세션을 활성으로 만들지 못한다.
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .ignore(.notCurrentSession),
                       "이미 끝난 세션의 늦은 성공이 활성으로 표시된다 — 워크아웃이 없는데 있다고 믿는다")
        XCTAssertEqual(l.phase, .starting)
        // 재시도는 정상적으로 이어진다.
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s2, to: t2))
        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s2), .activate)

        // 마지막 시도의 종료 알림은 시리즈 실패다(세대를 올린다).
        var (m, u1) = try startedLedger(session: s1)
        XCTAssertEqual(m.decideFailure(ticket: u1, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let u2 = try XCTUnwrap(m.issueAttempt(generation: m.generation, attempt: 2, at: t0))
        XCTAssertTrue(m.bind(s2, to: u2))
        XCTAssertEqual(m.decideSessionEnded(s2, retryAllowed: true, at: t0), .retry(nextAttempt: 3))
        let u3 = try XCTUnwrap(m.issueAttempt(generation: m.generation, attempt: 3, at: t0))
        XCTAssertTrue(m.bind(s3, to: u3))
        let before = m.generation
        XCTAssertEqual(m.decideSessionEnded(s3, retryAllowed: true, at: t0), .fail)
        XCTAssertNotEqual(m.generation, before)
        XCTAssertEqual(m.phase, .failed)

        // HealthKit이 꺼졌으면 첫 종료 알림이 곧 시리즈 실패다(실패 보고와 같은 규칙).
        var (k, _) = try startedLedger(session: s1)
        XCTAssertEqual(k.decideSessionEnded(s1, retryAllowed: false, at: t0), .fail)

        // 앱이 스스로 끝낸 세션(재시도·정지로 현재 참조가 비워진 뒤)의 종료 알림은 실패가 아니다.
        var (j, _) = try startedLedger(session: s1)
        j.invalidate()
        XCTAssertEqual(j.decideSessionEnded(s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession))
        XCTAssertEqual(j.phase, .idle)
    }

    /// v2.1.3 (리뷰): 세션 주소 재사용. HKLiveWorkoutBuilder.workoutSession은 weak이라, 재시도가 `workoutSession = nil`로
    ///   놓은 시도 1의 세션은 beginCollection 완료가 아직 대기 중인데도 해제될 수 있고, 1 s 뒤 시도 2의 세션이 같은 주소에
    ///   놓일 수 있다 — ObjectIdentifier가 같아져 세대·세션 검사를 모두 통과한다. 그때 늦은 보고를 막는 것은 티켓 토큰뿐이다.
    ///   (decideFailure의 `ticket.token != live`, decideSuccess의 `ticket.token == live`.)
    func testTicketTokenGuardsSurviveSessionIdentifierReuse() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let t2 = try XCTUnwrap(l.issueAttempt(generation: l.generation, attempt: 2, at: t0))
        XCTAssertTrue(l.bind(s1, to: t2), "재사용된 식별자로 시도 2를 묶지 못했다(주소 재사용 흉내)")
        XCTAssertEqual(l.currentSession, s1)

        XCTAssertEqual(l.decideFailure(ticket: t1, session: s1, retryAllowed: true, at: t0), .ignore(.alreadyDecided),
                       "시도 1의 늦은 beginCollection 실패가 같은 주소의 시도 2 실패로 계산된다 — 살아 있는 시도 2가 끝나고 실패 한 번이 시리즈 실패 쪽으로 부푼다")
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .ignore(.alreadyDecided),
                       "시도 1의 늦은 성공이 시작 중인 시도 2를 활성으로 만든다 — 시도 2의 실제 실패가 뒤에 무시돼 워크아웃 없이 활성으로 남는다")
        XCTAssertEqual(l.phase, .starting)
        XCTAssertEqual(l.failedAttempts, 1)
        XCTAssertEqual(l.currentSession, s1)

        XCTAssertEqual(l.decideSuccess(ticket: t2, session: s1), .activate, "시도 2 자신의 성공이 활성이 되지 못한다")
    }

    func testAdoptionOnlyBeforeTheFirstAttempt() throws {
        var l = L(maxAttempts: 3)
        let g = l.beginSeries(at: t0)
        var adopted = l
        XCTAssertTrue(adopted.adopt(s1, generation: g))
        XCTAssertEqual(adopted.phase, .active)
        XCTAssertEqual(adopted.decideSessionEnded(s1, retryAllowed: true, at: t0), .reArm, "입양한 세션의 OS 회수를 재무장하지 않는다")
        XCTAssertFalse(l.adopt(s1, generation: g &+ 1), "옛 세대의 회수 결과를 입양했다")
        _ = l.issueAttempt(generation: g, attempt: 1, at: t0)
        XCTAssertFalse(l.adopt(s2, generation: g), "시도를 발급한 뒤에 회수 결과를 입양했다 — 세션 두 개가 한 시리즈에 묶인다")
    }

    func testInFlightAgeTracksTheLastProgress() throws {
        var l = L(maxAttempts: 3)
        XCTAssertNil(l.inFlightAge(now: t0))
        let g = l.beginSeries(at: t0)
        XCTAssertEqual(l.inFlightAge(now: t0.addingTimeInterval(12)) ?? -1, 12, accuracy: 0.001)
        let t1 = try XCTUnwrap(l.issueAttempt(generation: g, attempt: 1, at: t0.addingTimeInterval(5)))
        XCTAssertEqual(l.inFlightAge(now: t0.addingTimeInterval(12)) ?? -1, 7, accuracy: 0.001)
        XCTAssertTrue(l.bind(s1, to: t1))
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .activate)
        XCTAssertNil(l.inFlightAge(now: t0.addingTimeInterval(12)), "활성인데 시작 중으로 본다")
    }

    // MARK: - 워치독 WRITER 재무장 판정

    // 기본값은 '재무장이 되는' 입력이다: 침묵 50 s, 그 사이 리더 재실행 5회, 물 접촉 증거 있음, 시작 진행 중 아님.
    // `dry` = CM이 지금 물 밖을 보고하는가(cmRecentlyReportedDry — 최신 보고가 .notSubmerged이고 30 s 안).
    private func watchdog(silent: TimeInterval = 50, pump: Int = 5, hk: Bool = true, count: Int = 0,
                          starting: TimeInterval? = nil, active: Bool = true, wet: Bool = true,
                          dry: Bool = false) -> WorkoutWriterWatchdog.Decision {
        WorkoutWriterWatchdog.decide(.init(hkSilentSeconds: silent, pumpRequeriesWhileSilent: pump, healthKitEnabled: hk,
                                           reArmCount: count, maxReArm: 3, startupInFlightSeconds: starting,
                                           workoutActive: active, waterContactThisDive: wet, cmRecentlyReportedDry: dry))
    }

    func testWatchdogThresholds() {
        XCTAssertEqual(WorkoutWriterWatchdog.silenceBeforeReArm, 45,
                       "writer 사망으로 보는 침묵 길이가 바뀌었다 — 리더 재실행(2–5 s)이 여러 번 시도될 만큼 길어야 한다")
        XCTAssertEqual(WorkoutWriterWatchdog.minRequeriesBeforeReArm, 5)
        XCTAssertGreaterThan(WorkoutWriterWatchdog.silenceBeforeReArm,
                             Double(WorkoutWriterWatchdog.minRequeriesBeforeReArm) * HKDepthPump.backoffInterval,
                             "물러선 펌프(5 s 간격)가 침묵 구간 안에 필요한 횟수를 채울 수 없다 — 재무장이 영영 일어나지 않는다")
    }

    func testWatchdogDecisionTable() {
        // 수중(물 접촉 증거 있음)에서 오래 조용하고 리더 재실행도 소용없었다 → 재무장.
        XCTAssertEqual(watchdog(active: true), .reArm, "수중에서 죽은 활성 writer를 재무장하지 않는다 — 권한 한계 아래 수심 공백")
        XCTAssertEqual(watchdog(active: false), .reArm, "수중에서 실패한(비활성) 시작을 다시 열지 않는다")
        // 침묵 길이.
        XCTAssertEqual(watchdog(silent: 45), .skip(.hkAlive), "45 s는 아직 사망이 아니다(경계: 초과)")
        XCTAssertEqual(watchdog(silent: 45.001), .reArm)
        XCTAssertEqual(watchdog(silent: 25), .skip(.hkAlive),
                       "20 s 주기로 배달되는 정상 다이브에서 배달 사이의 침묵을 사망으로 읽는다 — 멀쩡한 세션을 끊는다")
        // 리더 재실행이 먼저다.
        XCTAssertEqual(watchdog(pump: 4), .skip(.pumpNotTried), "읽으려는 시도가 모자란데 writer를 끊는다")
        XCTAssertEqual(watchdog(pump: 0), .skip(.pumpNotTried))
        XCTAssertEqual(watchdog(pump: 5), .reArm)
        // 설정·예산.
        XCTAssertEqual(watchdog(hk: false), .skip(.healthKitOff))
        XCTAssertEqual(watchdog(count: 3), .skip(.capReached))
        XCTAssertEqual(watchdog(count: 2), .reArm)
        // 물 접촉 증거가 없으면 재무장하지 않는다 — 수심이 조용한 것이 정상일 수 있다.
        XCTAssertEqual(watchdog(active: true, wet: false, dry: true), .skip(.dryHealthyWorkout),
                       "마른 갑판의 멀쩡한 워크아웃을 뜯는다 — HK 수심은 물 밖에서 원래 조용하다")
        XCTAssertEqual(watchdog(active: false, wet: false, dry: true), .skip(.noWaterContact))
        XCTAssertEqual(watchdog(active: true, wet: false, dry: false), .skip(.noWaterContact),
                       "물 접촉 증거 없이 세션을 끊는다 — 갑판에서 CM 보고가 뜸하면 입수 전에 멀쩡한 세션과 예산을 잃는다")
        XCTAssertEqual(watchdog(active: false, wet: false, dry: false), .skip(.noWaterContact))
        // 물에 닿은 뒤에는 CM의 물 밖 보고가 판정을 바꾸지 않는다(물 밖은 호출부의 cmReportsOutOfWater 가드가 건너뛴다).
        XCTAssertEqual(watchdog(active: true, wet: true, dry: true), .reArm)
        // 시작 진행 중.
        XCTAssertEqual(watchdog(starting: 3, active: false), .skip(.startupInFlight),
                       "시작 중인 세션을 뜯는다 — 뜯긴 세션의 실패가 새 시도에 계산되는 연쇄의 입구")
        XCTAssertEqual(watchdog(starting: 29.9, active: false), .skip(.startupInFlight))
        XCTAssertEqual(watchdog(starting: WorkoutWriterWatchdog.startupStallSeconds, active: false), .reArm,
                       "멈춘 시작(회수·beginCollection 콜백 없음)을 영영 복구하지 않는다")
        XCTAssertEqual(watchdog(count: 3, starting: 3), .skip(.capReached))
    }

    // 재무장은 모든 조건의 논리곱이다 — 어느 하나가 빠져도 세션을 끊지 않는다.
    func testWatchdogReArmIsExactlyTheConjunctionOfItsConditions() {
        for silent in [0.0, 20, 20.001, 45, 45.001, 90, 3600] {
            for pump in [0, 4, 5, 30] {
                for hk in [false, true] {
                    for count in 0...4 {
                        for starting in [nil, 3.0, 30.0] as [TimeInterval?] {
                            for active in [false, true] {
                                for wet in [false, true] {
                                    for dry in [false, true] {
                                        let expected = silent > 45 && pump >= 5 && hk && count < 3
                                            && (starting ?? .infinity) >= 30 && wet
                                        let d = watchdog(silent: silent, pump: pump, hk: hk, count: count, starting: starting,
                                                         active: active, wet: wet, dry: dry)
                                        XCTAssertEqual(d == .reArm, expected,
                                                       "silent=\(silent) pump=\(pump) hk=\(hk) count=\(count) starting=\(String(describing: starting)) active=\(active) wet=\(wet) dry=\(dry) → \(d.diagText)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 침묵은 '마지막 배달'만이 아니라 넷(과 마지막 재무장) 가운데 가장 늦은 시각부터 잰다.
    // 한계 대역에 처음 들어설 때 HK 시계는 .distantPast다 — 그것만 보면 첫 워치독 발화가 멀쩡한 세션을 끊는다.
    func testSilenceStartsWhenHealthKitBecameNeededOrTheWorkoutCameAlive() {
        func silent(hk: Date = .distantPast, delivered: Date = .distantPast, needed: Date = .distantPast,
                    activated: Date = .distantPast, reArmed: Date = .distantPast, now: Date) -> TimeInterval {
            now.timeIntervalSince(WorkoutWriterWatchdog.silenceReference(
                lastHKDepthTime: hk, lastSampleDeliveredAt: delivered, hkNeededSince: needed,
                workoutActivatedAt: activated, lastReArmAt: reArmed))
        }
        let now = t0.addingTimeInterval(1000)
        // 한계 대역 진입 3 s 뒤의 첫 발화: HK는 한 번도 온 적이 없다.
        let firstFiring = silent(needed: now.addingTimeInterval(-3), activated: t0, now: now)
        XCTAssertEqual(firstFiring, 3, accuracy: 0.001)
        XCTAssertEqual(watchdog(silent: firstFiring, pump: 1), .skip(.hkAlive),
                       "한계 대역 진입 직후의 첫 발화가 멀쩡한 워크아웃을 끊는다")
        // 각 기준이 단독으로 가장 늦을 때 그 시각이 기준이 된다.
        XCTAssertEqual(silent(hk: now.addingTimeInterval(-7), needed: t0, now: now), 7, accuracy: 0.001)
        XCTAssertEqual(silent(delivered: now.addingTimeInterval(-8), needed: t0, now: now), 8, accuracy: 0.001)
        XCTAssertEqual(silent(needed: t0, activated: now.addingTimeInterval(-9), now: now), 9, accuracy: 0.001,
                       "막 살아난 워크아웃의 조용함을 침묵으로 센다 — 재무장 직후 다시 끊는다")
        XCTAssertEqual(silent(needed: t0, reArmed: now.addingTimeInterval(-11), now: now), 11, accuracy: 0.001,
                       "재무장 직후 다음 발화에서 또 재무장한다 — 예산 3회를 30 s 안에 다 쓴다")
        XCTAssertEqual(silent(hk: t0, delivered: t0, needed: t0.addingTimeInterval(100), activated: t0, reArmed: t0, now: now),
                       900, accuracy: 0.001)

        // 끝에서 끝까지: 한계 대역 진입 뒤 HK가 영영 오지 않고 펌프는 2 s마다(10회 뒤 5 s마다) 재실행한다.
        // 워치독은 10 s마다 발화한다. 첫 재무장은 45 s를 넘긴 첫 발화다.
        let entered = t0
        var pump = HKDepthPump.Ledger()
        var nextRequery = 0.0
        var firstReArm: Double?
        for second in stride(from: 0.0, through: 120, by: 1) {
            if second >= nextRequery {
                pump.noteRequery(at: entered.addingTimeInterval(second))
                nextRequery = second + HKDepthPump.interval(consecutiveEmptyRequeries: pump.consecutiveEmpty)
            }
            guard second > 0, second.truncatingRemainder(dividingBy: 10) == 0, firstReArm == nil else { continue }
            let at = entered.addingTimeInterval(second)
            let from = WorkoutWriterWatchdog.silenceReference(lastHKDepthTime: .distantPast, lastSampleDeliveredAt: .distantPast,
                                                              hkNeededSince: entered, workoutActivatedAt: .distantPast,
                                                              lastReArmAt: .distantPast)
            if watchdog(silent: at.timeIntervalSince(from), pump: pump.requeries(since: from)) == .reArm { firstReArm = second }
        }
        XCTAssertEqual(firstReArm, 50, "HK가 영영 오지 않을 때의 첫 재무장 시각이 45 s를 넘긴 첫 워치독 발화가 아니다")
    }

    // 물 접촉 증거 전(갑판)에는 재무장이 없다 — 수중 예산 3회가 입수 뒤까지 그대로 남는다.
    func testReArmBudgetIsSplitByWaterContact() {
        XCTAssertEqual(WorkoutWriterWatchdog.budgetCount(waterContactThisDive: true, wetReArmCount: 2, dryReArmCount: 0), 2)
        XCTAssertEqual(WorkoutWriterWatchdog.budgetCount(waterContactThisDive: false, wetReArmCount: 0, dryReArmCount: 2), 2)
        XCTAssertEqual(WorkoutWriterWatchdog.budgetCount(waterContactThisDive: false, wetReArmCount: 3, dryReArmCount: 1), 1,
                       "갑판 재무장이 수중 예산을 본다")
        XCTAssertEqual(WorkoutWriterWatchdog.budgetCount(waterContactThisDive: true, wetReArmCount: 0, dryReArmCount: 3), 0,
                       "수중 재무장이 갑판 예산을 본다 — 갑판에서 다 쓴 예산 때문에 수중 writer 사망을 복구하지 못한다")

        // 시나리오: 갑판에서 CM 물 밖 보고가 30 s 넘게 끊겨 마른 갑판 표기가 풀렸다. 그래도 재무장은 없다.
        var wet = 0, dry = 0
        for _ in 0..<5 {
            let used = WorkoutWriterWatchdog.budgetCount(waterContactThisDive: false, wetReArmCount: wet, dryReArmCount: dry)
            if watchdog(count: used, active: true, wet: false, dry: false) == .reArm { dry += 1 }
        }
        XCTAssertEqual(dry, 0, "갑판에서 멀쩡한 워크아웃을 재무장했다 — 입수 전에 세션을 끊는다")
        XCTAssertEqual(wet, 0, "갑판 재무장이 수중 예산을 썼다")
        // 입수 뒤 writer가 죽으면 수중 예산 3회가 그대로 쓰인다.
        for _ in 0..<5 {
            let used = WorkoutWriterWatchdog.budgetCount(waterContactThisDive: true, wetReArmCount: wet, dryReArmCount: dry)
            if watchdog(count: used, active: true, wet: true, dry: false) == .reArm { wet += 1 }
        }
        XCTAssertEqual(wet, 3, "입수 뒤 죽은 writer의 재무장 예산이 3회가 아니다")
        XCTAssertEqual(dry, 0)
    }

    // MARK: - 마른 갑판 표기의 CM 증거는 '지금'이어야 한다

    // 침묵은 건조가 아니다. 갑판의 .notSubmerged 한 번 뒤 CM이 죽으면 '물 밖'이라고 적지 않는다.
    func testDryDeckEvidenceExpiresWhenCMGoesSilent() {
        let maxAge = WorkoutWriterWatchdog.dryReportMaxAge
        XCTAssertLessThanOrEqual(maxAge, 60, "마른 갑판 증거 창이 CM 스트림 생존 창(60 s)보다 길다 — 죽은 CM을 물 밖으로 읽는다")
        func dry(_ notSubAge: TimeInterval, submergedAge: TimeInterval? = nil) -> Bool {
            WorkoutWriterWatchdog.cmRecentlyReportedDry(
                lastNotSubmergedAt: t0.addingTimeInterval(-notSubAge),
                lastSubmergedReportAt: submergedAge.map { t0.addingTimeInterval(-$0) },
                now: t0)
        }
        XCTAssertTrue(dry(0))
        XCTAssertTrue(dry(maxAge), "경계(= dryReportMaxAge)의 보고를 버렸다")
        XCTAssertFalse(dry(maxAge + 0.001), "오래된 .notSubmerged를 물 밖 증거로 쓴다")
        XCTAssertFalse(dry(120), "다이브 시작 무렵 한 번 본 보고가 그 뒤 침묵에도 증거로 남는다")
        XCTAssertFalse(WorkoutWriterWatchdog.cmRecentlyReportedDry(lastNotSubmergedAt: .distantPast,
                                                                   lastSubmergedReportAt: nil, now: t0),
                       "CM을 한 번도 관측하지 못했는데 물 밖이라고 본다")
        XCTAssertFalse(dry(3, submergedAge: 1), "최신 보고가 잠김인데 물 밖이라고 본다")
        XCTAssertFalse(dry(3, submergedAge: 3), "같은 순간의 잠김 보고를 무시했다")
        XCTAssertTrue(dry(1, submergedAge: 3), "잠김 뒤의 새 .notSubmerged를 버렸다")

        // 끝에서 끝까지: CM이 다이브 시작 때 물 밖을 보고한 뒤 조용해진다. 물 접촉 증거가 없는 동안에는 어느 쪽이든
        // 재무장하지 않고, 사유 표기만 '마른 갑판' → '물 접촉 증거 없음'으로 바뀐다. 증거가 생기면 재무장이 열린다.
        let reportAt = t0
        for elapsed in [0.0, 10, 29.9, 30, 30.1, 60, 600] {
            let now = reportAt.addingTimeInterval(elapsed)
            let isDry = WorkoutWriterWatchdog.cmRecentlyReportedDry(lastNotSubmergedAt: reportAt, lastSubmergedReportAt: nil, now: now)
            XCTAssertEqual(watchdog(active: true, wet: false, dry: isDry),
                           elapsed > maxAge ? .skip(.noWaterContact) : .skip(.dryHealthyWorkout),
                           "CM이 \(elapsed) s 조용한 뒤의 판정")
            XCTAssertEqual(watchdog(active: true, wet: true, dry: isDry), .reArm,
                           "물 접촉 증거가 있는데 CM의 옛 물 밖 보고가 재무장을 막는다")
        }
    }

    // MARK: - beginCollection 실패: 도는 세션은 끊지 않는다

    // 수집이 열리지 않았어도 세션이 돌고 있으면 그 시도는 활성이다 — 실패로 세면 도는 세션을 끝내고 다시 시작하는 동안
    // 세션 없이 잠수한다. 같은 시도의 다른 채널 보고는 무시되고, 그 세션이 나중에 정말 죽으면 OS 회수(재무장)다.
    func testCollectionFailureOfARunningSessionKeepsIt() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideCollectionFailure(ticket: t1, session: s1, sessionRunning: true, retryAllowed: true, at: t0), .activate,
                       "도는 세션의 수집 실패를 시도 실패로 센다 — 살아 있는 세션을 끝낸다")
        XCTAssertEqual(l.phase, .active)
        XCTAssertEqual(l.currentSession, s1)
        XCTAssertEqual(l.failedAttempts, 0)
        XCTAssertNil(l.inFlightAge(now: t0))
        XCTAssertEqual(l.decideCollectionFailure(ticket: t1, session: s1, sessionRunning: true, retryAllowed: true, at: t0),
                       .ignore(.alreadyDecided), "같은 보고가 두 번 활성이 된다")
        XCTAssertEqual(l.decideSuccess(ticket: t1, session: s1), .ignore(.alreadyDecided))
        var died = l
        XCTAssertEqual(died.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .reArm,
                       "유지한 세션이 didFail로 죽었는데 재무장하지 않는다")
        var ended = l
        XCTAssertEqual(ended.decideSessionEnded(s1, retryAllowed: true, at: t0), .reArm,
                       "유지한 세션이 OS에 회수됐는데 재무장하지 않는다")
    }

    // 세션이 돌지 않으면 그 시도의 실패다(시도 하나만 쓰고, 다른 채널 보고는 무시).
    func testCollectionFailureOfASessionThatIsNotRunningIsTheAttemptsFailure() throws {
        var (l, t1) = try startedLedger(session: s1)
        XCTAssertEqual(l.decideCollectionFailure(ticket: t1, session: s1, sessionRunning: false, retryAllowed: true, at: t0),
                       .retry(nextAttempt: 2))
        XCTAssertEqual(l.failedAttempts, 1)
        XCTAssertEqual(l.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .ignore(.notCurrentSession),
                       "수집 실패 뒤의 didFail이 시도를 하나 더 쓴다")
        // didFail이 먼저 온 뒤의 수집 실패는 세션이 돌고 있다고 보고해도 되살리지 못한다.
        var (m, u1) = try startedLedger(session: s1)
        XCTAssertEqual(m.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        XCTAssertEqual(m.decideCollectionFailure(ticket: u1, session: s1, sessionRunning: true, retryAllowed: true, at: t0),
                       .ignore(.notCurrentSession), "이미 실패로 센 시도의 늦은 수집 보고가 죽은 세션을 활성으로 만든다")
        XCTAssertEqual(m.phase, .starting)
        // HealthKit이 꺼졌으면 시리즈 실패.
        var (k, v1) = try startedLedger(session: s1)
        XCTAssertEqual(k.decideCollectionFailure(ticket: v1, session: s1, sessionRunning: false, retryAllowed: false, at: t0), .fail)
    }

    // '돌고 있다'는 토큰·세션·세대 검사를 건너뛰지 못한다 — 남의 세션·지난 시도·닫힌 시리즈의 보고는 무시된다.
    func testARunningFlagCannotRescueAReportThatIsNotTheCurrentAttempts() throws {
        // 남의 세션.
        var (a, at1) = try startedLedger(session: s2)
        XCTAssertEqual(a.decideCollectionFailure(ticket: at1, session: s1, sessionRunning: true, retryAllowed: true, at: t0),
                       .ignore(.notCurrentSession))
        XCTAssertEqual(a.phase, .starting)
        // 닫힌 시리즈.
        var (b, bt1) = try startedLedger(session: s1)
        b.invalidate()
        XCTAssertEqual(b.decideCollectionFailure(ticket: bt1, session: s1, sessionRunning: true, retryAllowed: true, at: t0),
                       .ignore(.staleGeneration))
        XCTAssertEqual(b.phase, .idle)
        // 주소 재사용: 시도 1의 늦은 수집 보고가 같은 주소의 시도 2를 활성으로 만들지 못한다.
        var (c, ct1) = try startedLedger(session: s1)
        XCTAssertEqual(c.decideFailure(ticket: nil, session: s1, retryAllowed: true, at: t0), .retry(nextAttempt: 2))
        let ct2 = try XCTUnwrap(c.issueAttempt(generation: c.generation, attempt: 2, at: t0))
        XCTAssertTrue(c.bind(s1, to: ct2))
        XCTAssertEqual(c.decideCollectionFailure(ticket: ct1, session: s1, sessionRunning: true, retryAllowed: true, at: t0),
                       .ignore(.alreadyDecided), "지난 시도의 토큰으로 지금 시도가 활성이 된다")
        XCTAssertEqual(c.phase, .starting)
        XCTAssertEqual(c.decideCollectionFailure(ticket: ct2, session: s1, sessionRunning: true, retryAllowed: true, at: t0), .activate)
    }

    // 세션이 돌지 않으면 decideFailure와 정확히 같다 — 원장 상태 여럿 × 보고 여럿을 둘 다에 넣어 비교한다.
    func testCollectionFailureWithoutARunningSessionMatchesDecideFailure() throws {
        var states: [(String, L, L.Ticket?)] = []
        let (fresh, ft) = try startedLedger(session: s1)
        states.append(("시도 1", fresh, ft))
        var retried = fresh
        _ = retried.decideFailure(ticket: ft, session: s1, retryAllowed: true, at: t0)
        let rt = retried.issueAttempt(generation: retried.generation, attempt: 2, at: t0)
        if let rt { _ = retried.bind(s2, to: rt) }
        states.append(("시도 2", retried, rt))
        var active = fresh
        _ = active.decideSuccess(ticket: ft, session: s1)
        states.append(("활성", active, ft))
        var closed = fresh
        closed.invalidate()
        states.append(("닫힘", closed, ft))
        for (name, ledger, ticket) in states {
            for t in [ticket, ft].compactMap({ $0 }) {
                for session in [s1, s2, s3] {
                    for hk in [false, true] {
                        var x = ledger, y = ledger
                        let viaCollection = x.decideCollectionFailure(ticket: t, session: session, sessionRunning: false,
                                                                      retryAllowed: hk, at: t0)
                        let viaFailure = y.decideFailure(ticket: t, session: session, retryAllowed: hk, at: t0)
                        XCTAssertEqual(viaCollection, viaFailure, "\(name) token=\(t.token) session=\(session) hk=\(hk)")
                        XCTAssertEqual(x, y, "\(name): 두 판정이 원장을 다르게 바꿨다")
                    }
                }
            }
        }
    }
}
