//
//  WorkoutStartupWiringContractTests.swift
//  watch Watch AppTests
//
//  WorkoutStartupLedger·WorkoutRetrySchedule·DeepSourceWarning이 옳아도 DiveSensorManager·DiveMainView가 그것을 거치지 않으면
//  결함은 그대로 나간다. 시뮬레이터에는 HealthKit 워크아웃 세션 경합도, 시스템 워터락도 CM도 없으므로 배선은 소스를 읽어 고정한다.
//  모든 비교는 주석을 뺀 compact() 소스 위에서 한다 — 줄 전체 주석뿐 아니라 코드 뒤의 `//` 꼬리 주석도(문자열 리터럴 밖이면) 뺀다.
//  주석이 금지 문장이나 필요한 문장을 인용해 계약이 거짓으로 통과하거나 실패하지 않게.
//
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만).
//

import XCTest
@testable import watch_Watch_App

final class WorkoutStartupWiringContractTests: XCTestCase {

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    /// 주석을 빼고 공백을 하나로 접는다 — 줄마다 문자열 리터럴 밖의 첫 `//`부터 줄 끝까지 지운다(줄 전체 주석 포함).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { stripLineComment(String($0)) }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 한 줄에서 문자열 리터럴 밖의 `//` 주석을 지운다. 따옴표는 이스케이프(`\"`)를 건너뛰며 짝을 센다 —
    ///   보간 안의 중첩 따옴표도 짝이 맞으므로 줄 끝에서의 안/밖 판정은 맞다. 검사 대상 세 파일에 블록 주석은 없다
    ///   (testScannedSourcesHaveNoBlockComments).
    private func stripLineComment(_ line: String) -> String {
        var inString = false
        var escaped = false
        var previousWasSlash = false
        var index = line.startIndex
        while index < line.endIndex {
            let c = line[index]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                previousWasSlash = false
            } else if c == "\"" {
                inString = true
                previousWasSlash = false
            } else if c == "/" {
                if previousWasSlash { return String(line[..<line.index(before: index)]) }
                previousWasSlash = true
            } else {
                previousWasSlash = false
            }
            index = line.index(after: index)
        }
        return line
    }

    /// 함수 본문(4칸 들여쓴 닫는 중괄호까지)을 주석 없이 접은 것.
    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature) — 옮겨졌다면 이 계약을 함께 옮겨라")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    /// 이름으로 찾은 함수의 본문 — 시그니처 뒤 첫 `{`부터 4칸 들여쓴 닫는 중괄호까지, 주석 없이 접은 것.
    private func bodyAfterFirstBrace(of name: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: name), "함수를 찾지 못했다: \(name) — 옮겨졌다면 이 계약을 함께 옮겨라")
        let open = try XCTUnwrap(s.range(of: "{", range: a.upperBound..<s.endIndex))
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: open.upperBound..<s.endIndex))
        return compact(String(s[open.upperBound..<b.lowerBound]))
    }

    private func sensor() throws -> String { try source("DiveSensorManager.swift") }

    private func index(of needle: String, in hay: String, _ what: String) throws -> String.Index {
        try XCTUnwrap(hay.range(of: needle), "\(what): '\(needle)'를 찾지 못했다").lowerBound
    }

    // MARK: - 전달자와 이벤트 판정

    func testForwarderPassesTheSendingSession() throws {
        let fwd = try body(of: "final class WorkoutSessionForwarder: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {",
                           in: try sensor())
        XCTAssertTrue(fwd.contains("owner?.handleWorkoutSessionStateChange(to: toState, from: workoutSession)"),
                      "전달자가 상태 변화를 보낸 세션을 버린다 — 끝낸 세션·밀려난 형제의 .ended가 살아 있는 세션의 회수로 읽힌다")
        XCTAssertTrue(fwd.contains("owner?.handleWorkoutSessionFailure(error, from: workoutSession)"),
                      "전달자가 실패를 보낸 세션을 버린다 — 남의 세션 실패가 지금 시도의 실패로 계산된다")
    }

    func testFailureHandlerConsultsTheLedgerBeforeTouchingAnything() throws {
        let src = try sensor()
        let fail = try body(of: "fileprivate func handleWorkoutSessionFailure(_ error: Error, from session: HKWorkoutSession) {", in: src)
        let decide = try index(of: "self.workoutLedger.decideFailure(ticket: nil, session: sessionID,", in: fail, "didFail 판정")
        let ignore = try index(of: "case .ignore(let reason):", in: fail, "무시 분기")
        let reArm = try index(of: "case .reArm:", in: fail, "재무장 분기")
        let nilRef = try index(of: "self.workoutSession = nil", in: fail, "참조 정리")
        let begin = try index(of: "self.beginWorkoutStartup()", in: fail, "재무장")
        XCTAssertLessThan(decide, ignore)
        XCTAssertLessThan(reArm, nilRef, "원장 판정 전에 현재 세션 참조를 지운다 — 남의 세션 실패가 살아 있는 세션을 버린다")
        XCTAssertLessThan(nilRef, begin)
        XCTAssertFalse(fail.contains("if case .starting(let attempt) = self.workoutStartupState"),
                       "옛 판정('시작 중이면 무엇이든 지금 시도의 실패')이 남아 있다")
        XCTAssertTrue(fail.contains("case .retry, .fail: self.noteCountedWorkoutFailure(decision, failure) self.applyStartupFailureDecision(decision, message: message) return"),
                      "지금 시도의 실패가 원장 판정을 적용하는 단일 경로를 거치지 않는다(센 실패의 코드도 남긴다)")
        XCTAssertTrue(fail.contains("let failure = WorkoutFailureCode(error)"), "didFail의 domain·code를 남기지 않는다 — 코드 8 뒤의 회수 선행이 동작하지 않는다")
        XCTAssertTrue(fail.contains("let sessionID = ObjectIdentifier(session)"),
                      "실패를 보낸 세션이 아니라 다른 세션(예: 현재 참조)으로 판정한다 — 남의 세션 실패가 지금 시도에 계산된다")
        XCTAssertFalse(fail.contains("self.workoutSession.map"), "보낸 세션 대신 현재 참조로 귀속한다")

        let state = try body(of: "fileprivate func handleWorkoutSessionStateChange(to toState: HKWorkoutSessionState, from session: HKWorkoutSession) {", in: src)
        let ended = try index(of: "let decision = self.workoutLedger.decideSessionEnded(sessionID, retryAllowed: WatchSettingsManager.shared.settings.enableHealthKit, at: Date())", in: state, "종료 판정")
        let startFail = try index(of: "case .retry, .fail: self.noteCountedWorkoutFailure(decision, nil) self.applyStartupFailureDecision(decision, message:", in: state, "시작 중 세션 종료 = 그 시도의 실패(코드 없음)")
        let endIgnore = try index(of: "case .ignore, .activate: return", in: state, "남의 세션 종료 무시")
        let endReArm = try index(of: "case .reArm: break", in: state, "재무장 분기")
        let clear = try index(of: "self.workoutSession = nil", in: state, "참조 정리")
        XCTAssertLessThan(ended, startFail)
        XCTAssertLessThan(ended, endIgnore)
        XCTAssertLessThan(endIgnore, clear, "종료 알림이 현재 세션인지 묻기 전에 참조를 지운다")
        XCTAssertLessThan(endReArm, clear)
        XCTAssertLessThan(startFail, clear, "시작 중 세션의 종료가 H10 재무장 경로로 흘러간다")
        XCTAssertFalse(state.contains("guard decision == .reArm else { return }"),
                       "시작 중인 지금 시도의 세션 종료를 버린다 — 종료만 알리는 실패에 원장이 .starting으로 멈춘다(콜백·토스트 없음)")
        XCTAssertTrue(state.contains("let sessionID = ObjectIdentifier(session)"),
                      "종료 알림을 보낸 세션이 아니라 다른 세션으로 판정한다")
        XCTAssertFalse(state.contains("self.workoutSession.map"), "보낸 세션 대신 현재 참조로 귀속한다")
        XCTAssertFalse(state.contains("guard self.isWorkoutActive else { return }"),
                       "옛 판정(isWorkoutActive만 확인)이 남아 있다 — 끝낸 세션의 .ended가 새 활성 세션을 회수로 만든다")
    }

    func testTicketedFailuresGoThroughTheLedger() throws {
        let src = try sensor()
        let fin = try body(of: "private func finishWorkoutStartupFailure(_ message: String, failure: WorkoutFailureCode?, ticket: WorkoutStartupLedger.Ticket,", in: src)
        let decide = try index(of: "let decision = workoutLedger.decideFailure(ticket: ticket, session: sessionID,", in: fin, "티켓 실패 판정")
        let note = try index(of: "noteCountedWorkoutFailure(decision, failure)", in: fin, "센 실패의 코드")
        let apply = try index(of: "applyStartupFailureDecision(decision, message: message)", in: fin, "판정 적용")
        XCTAssertLessThan(decide, note)
        XCTAssertLessThan(note, apply)
        XCTAssertFalse(fin.contains("DispatchQueue.main.asyncAfter"),
                       "실패 보고가 원장을 거치지 않고 재시도를 직접 예약한다 — 한 실패의 두 채널 보고가 재시도 둘이 된다")
        let noteFn = try body(of: "private func noteCountedWorkoutFailure(_ decision: WorkoutStartupLedger.Decision, _ failure: WorkoutFailureCode?) {", in: src)
        XCTAssertEqual(noteFn, "switch decision { case .retry, .fail: lastWorkoutFailure = failure case .ignore, .activate, .reArm: break }",
                       "원장이 무시한 보고(남의 세션·두 번째 채널)의 코드가 '직전 실패'가 된다")
    }

    // beginCollection 실패는 수집 실패 판정(decideCollectionFailure)을 거친다 — 세션이 돌고 있으면 끊지 않고 활성으로 둔다.
    func testBeginFailureGoesThroughDecideCollectionFailure() throws {
        let src = try sensor()
        let start = try body(of: "private func startWorkoutSession(generation: Int, attempt: Int) {", in: src)
        XCTAssertTrue(start.contains("builder.beginCollection(withStart: startDate) { [weak self, weak session] success, error in"))
        let running = try index(of: "let sessionRunning = session?.state == .running", in: start, "보고 순간의 세션 상태")
        let hop = try index(of: "Task { @MainActor [weak self] in", in: start, "메인 홉")
        XCTAssertLessThan(running, hop, "세션 상태를 보고 순간이 아니라 나중에 읽는다")
        XCTAssertTrue(start.contains("guard ok else { self.finishWorkoutCollectionFailure(message, failure: failure, ticket: ticket, sessionID: sessionID, sessionRunning: sessionRunning) return }"),
                      "beginCollection 실패가 수집 실패 판정을 거치지 않는다 — 도는 세션을 끊는다")
        XCTAssertFalse(start.contains("origin: \"begin\""), "beginCollection 실패가 옛 경로(무조건 시도 실패)로 간다")
        let fin = try body(of: "private func finishWorkoutCollectionFailure(", in: src)
        XCTAssertTrue(fin.contains("let decision = workoutLedger.decideCollectionFailure(ticket: ticket, session: sessionID, sessionRunning: sessionRunning,"))
        let keep = try index(of: "guard decision != .activate else { keepWorkoutWithoutCollection(attempt: ticket.attempt, failure: failure) return }", in: fin, "유지 분기")
        let apply = try index(of: "applyStartupFailureDecision(decision, message: message)", in: fin, "실패 적용")
        XCTAssertLessThan(keep, apply, "유지할 세션이 실패 적용(end())을 지난다")
        let kept = try body(of: "private func keepWorkoutWithoutCollection(attempt: Int, failure: WorkoutFailureCode?) {", in: src)
        XCTAssertTrue(kept.hasPrefix("isWorkoutActive = true workoutCollectionDegraded = true workoutActivatedAt = Date() workoutStartupState = .active logWorkoutDiagnostic(\"begin_fail_kept\","),
                      "유지한 세션이 활성·수집 없음 표시·활성 시각·진단을 남기지 않는다")
        XCTAssertFalse(kept.contains(".end()"), "유지한다면서 세션을 끝낸다")
        XCTAssertFalse(kept.contains("workoutSession = nil"), "유지한다면서 세션 참조를 버린다")
        XCTAssertFalse(kept.contains("noteWorkoutBecameActive("), "수집 없는 세션을 '복구됨'으로 알린다")
        // 새 세션을 만들 때마다 '수집 없음' 표시를 지운다.
        let create = try index(of: "let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)", in: start, "세션 생성")
        let reset = try index(of: "workoutCollectionDegraded = false", in: start, "표시 초기화")
        XCTAssertLessThan(reset, create)
    }

    // 수집이 열리지 않은 세션은 다이브 끝에 저장하지 않고 버린다 — 빈 워크아웃이 건강 기록에 남지 않게.
    func testAWorkoutWithoutCollectionIsDiscardedAtTheEnd() throws {
        let src = try sensor()
        for name in ["func stopDiveWorkout(", "private func stopRealSensors("] {
            let b = try bodyAfterFirstBrace(of: name, in: src)
            let discard = try index(of: "if let builder = workoutBuilder, workoutCollectionDegraded { builder.discardWorkout()", in: b, "\(name) 버림")
            let save = try index(of: "} else if let builder = workoutBuilder { builder.endCollection(withEnd: Date())", in: b, "\(name) 저장")
            XCTAssertLessThan(discard, save)
            XCTAssertTrue(b.contains("workoutCollectionDegraded = false"), "\(name)가 '수집 없음' 표시를 지우지 않는다")
        }
        XCTAssertTrue(try body(of: "private func adoptRecoveredWorkout(_ session: HKWorkoutSession, generation: Int) {", in: src)
                        .contains("workoutCollectionDegraded = false"), "회수한 세션에 앞 세션의 '수집 없음' 표시가 남는다")
    }

    func testSeriesFailureClosesTheSeriesBeforeCallbacks() throws {
        let apply = try body(of: "private func applyStartupFailureDecision(_ decision: WorkoutStartupLedger.Decision, message: String) {", in: try sensor())
        let failCase = try index(of: "case .fail:", in: apply, "시리즈 실패 분기")
        let callbacks = try index(of: "finishWorkoutStartCallbacks(success: false, source: \"series_fail\")", in: apply, "시리즈 실패 콜백")
        XCTAssertLessThan(failCase, callbacks)
        XCTAssertEqual(apply.components(separatedBy: "finishWorkoutStartCallbacks(").count - 1, 1,
                       "시리즈 실패 콜백 말고 다른 콜백 호출이 생겼다")
        let retryCase = try index(of: "case .retry(let nextAttempt):", in: apply, "재시도 분기")
        let delay = try index(of: "DispatchQueue.main.asyncAfter(deadline: .now() + WorkoutRetrySchedule.attemptDelay(beforeAttempt: nextAttempt))", in: apply, "시도 간격")
        let retryGuard = try index(of: "guard let self, generation == self.workoutLedger.generation else { return }", in: apply, "재시도 세대 가드")
        XCTAssertLessThan(retryCase, delay)
        XCTAssertLessThan(delay, retryGuard)
        XCTAssertFalse(apply.contains("asyncAfter(deadline: .now() + 1.0)"), "시도 간격이 정책 함수가 아니라 고정 1 s다")
        // 세대 증가 자체는 원장의 .fail 판정 안에 있다(WorkoutStartupLedgerTests.testRetryQueuedBeforeTerminalDoesNothing).
        let ledger = compact(try source("WorkoutStartupLedger.swift"))
        let decideFailure = try XCTUnwrap(ledger.range(of: "mutating func decideFailure("))
        let tail = String(ledger[decideFailure.upperBound...])
        let bump = try index(of: "generation &+= 1 pendingRetryAttempt = nil phase = .failed", in: tail, "시리즈 실패의 세대 증가")
        let ret = try index(of: "return .fail", in: tail, ".fail 반환")
        XCTAssertLessThan(bump, ret, "원장이 .fail을 돌려주기 전에 세대를 올리지 않는다 — 콜백 뒤에 옛 세대 재시도가 세션을 되살린다")
    }

    func testBeginCollectionSuccessChecksTheCurrentSession() throws {
        let start = try body(of: "private func startWorkoutSession(generation: Int, attempt: Int) {", in: try sensor())
        XCTAssertTrue(start.hasPrefix("guard let ticket = workoutLedger.issueAttempt(generation: generation, attempt: attempt, at: Date()) else {"),
                      "시도가 원장의 발급으로 시작하지 않는다 — 재시도 클로저가 세대만 보고 같은 번호의 세션을 둘 만든다")
        let decide = try index(of: "let decision = self.workoutLedger.decideSuccess(ticket: ticket, session: sessionID)", in: start, "성공 판정")
        let gate = try index(of: "guard decision == .activate else { return }", in: start, "활성 게이트")
        let active = try index(of: "self.isWorkoutActive = true", in: start, "활성 표시")
        XCTAssertLessThan(decide, gate)
        XCTAssertLessThan(gate, active, "beginCollection 성공이 지금 시도의 세션인지 묻지 않고 활성으로 표시한다")
        XCTAssertTrue(start.contains("workoutLedger.bind(sessionID, to: ticket)"), "새 세션을 발급한 시도에 묶지 않는다")
    }

    func testPreviousSessionIsEndedBeforeANewOne() throws {
        let start = try body(of: "private func startWorkoutSession(generation: Int, attempt: Int) {", in: try sensor())
        let orphan = try index(of: "if previous.state != .ended { previous.end() }", in: start, "앞 세션 종료")
        let create = try index(of: "let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)", in: start, "세션 생성")
        XCTAssertLessThan(orphan, create, "앞 세션을 끝내지 않고 새 세션으로 덮어쓴다 — 고아가 밀려나며 보낸 실패가 새 시도를 죽인다")
    }

    func testLedgerIsTheOnlyGenerationCounter() throws {
        let code = compact(try sensor())
        XCTAssertFalse(code.contains("workoutStartGeneration"),
                       "옛 세대 카운터가 돌아왔다 — 원장과 따로 움직이면 늦은 콜백 가드가 둘로 갈라진다")
        XCTAssertTrue(code.contains("private var workoutLedger = WorkoutStartupLedger(maxAttempts: 3)"))
        // 이름까지만 고정한다 — 진단 전용 인자(file/line)는 기기 RCA가 끝나면 지워도 되는 것이라 계약이 아니다.
        for name in ["func stopDiveWorkout(", "private func stopRealSensors("] {
            XCTAssertTrue(try bodyAfterFirstBrace(of: name, in: try sensor()).hasPrefix("workoutLedger.invalidate()"),
                          "\(name)가 대기 중인 시작 시리즈를 먼저 닫지 않는다 — 정지 뒤 재시도·늦은 성공이 워크아웃을 되살린다")
        }
    }

    // MARK: - 워치독

    func testWatchdogSkipsReArmWhileStarting() throws {
        let src = try sensor()
        let code = compact(src)
        XCTAssertTrue(code.contains("startupInFlightSeconds: self.workoutStartupInFlightSeconds,"),
                      "워치독 판정에 '시작 진행 중' 입력이 없다 — 시작 중인 세션을 뜯어 연쇄 실패의 입구가 된다")
        let inFlight = try XCTUnwrap(code.range(of: "private var workoutStartupInFlightSeconds: TimeInterval? {"))
        XCTAssertTrue(String(code[inFlight.upperBound...].prefix(160)).hasPrefix(" guard case .starting = workoutStartupState else { return nil }"),
                      "'시작 진행 중'이 workoutStartupState의 .starting에서 오지 않는다")
        let decide = try index(of: "let writerDecision = WorkoutWriterWatchdog.decide(.init(", in: code, "워치독 판정")
        let gate = try index(of: "if writerDecision == .reArm {", in: code, "재무장 게이트")
        XCTAssertLessThan(decide, gate)
        let teardown = try index(of: "let rearmGeneration = self.workoutLedger.invalidate()", in: code, "해체")
        XCTAssertNotNil(code.range(of: "self.workoutReArmCount += 1", range: gate..<teardown),
                        "재무장 예산 사용이 판정 게이트 안에 있지 않다")
        XCTAssertNil(code.range(of: "self.workoutReArmCount += 1", range: decide..<gate),
                     "판정 전에 재무장 예산을 쓴다")
        XCTAssertFalse(code.contains("if hkAge > self.hkWatchdogInterval * 2, WatchSettingsManager.shared.settings.enableHealthKit, self.workoutReArmCount < self.maxWorkoutReArm {"),
                       "옛 인라인 재무장 조건이 남아 있다 — 순수 판정의 표 테스트가 실제 배선을 증명하지 못한다")
    }

    func testWatchdogDryDeckGuardReadsThisDivesWaterContact() throws {
        let src = try sensor()
        let code = compact(src)
        XCTAssertTrue(code.contains("workoutActive: self.isWorkoutActive, waterContactThisDive: self.waterContactObservedThisDive, cmRecentlyReportedDry: self.cmRecentlyReportedDry))"),
                      "워치독 판정이 활성 여부·이번 다이브 물 접촉·CM의 지금 물 밖 보고를 입력으로 받지 않는다")
        let wet = compact(try XCTUnwrap(src.range(of: "var waterContactObservedThisDive: Bool {").map { String(src[$0.upperBound...].prefix(400)) }))
        XCTAssertTrue(wet.contains("submersionBeganThisDive || depthSampleReceivedThisDive || (cmLastSubmergedReportAt.map { $0 >= diveActiveSince } ?? false)"),
                      "물 접촉 증거가 DidBegin·수락된 수심 샘플·CM 잠김 보고(이번 다이브)의 합이 아니다")
        // 리뷰: 마른 갑판 증거는 '지금'이어야 한다 — 역사적 '보고한 적 있음'은 CM이 죽은 뒤에도 참으로 남아 침묵을 물 밖으로 읽었다.
        let dry = compact(try XCTUnwrap(src.range(of: "var cmRecentlyReportedDry: Bool {").map { String(src[$0.upperBound...].prefix(400)) }))
        XCTAssertTrue(dry.hasPrefix("WorkoutWriterWatchdog.cmRecentlyReportedDry(lastNotSubmergedAt: lastCMNotSubmergedAt, lastSubmergedReportAt: cmLastSubmergedReportAt, now: Date()) }"),
                      "마른 갑판 증거가 나이 제한이 있는 순수 판정(현재 시각 기준)을 거치지 않는다 — 죽은 CM의 옛 보고가 다이브 내내 물 밖 증거로 남는다")
        XCTAssertFalse(code.contains("cmWaterStateObservedForDive"), "역사적 CM 관측 입력이 남아 있다")
        XCTAssertFalse(code.contains("cmWaterStateLookbackBeforeDive"), "다이브 시작 기준 되돌아보기 창(나이 제한 없음)이 남아 있다")
        let ledger = compact(try source("WorkoutStartupLedger.swift"))
        XCTAssertTrue(ledger.contains("if i.workoutActive, !i.waterContactThisDive, i.cmRecentlyReportedDry { return .skip(.dryHealthyWorkout) }"),
                      "마른 갑판 가드의 조건이 바뀌었다")
        let setActive = try XCTUnwrap(src.range(of: "func setDiveActive(_ active: Bool) {"))
        let elseBranch = try XCTUnwrap(src.range(of: "} else {", range: setActive.upperBound..<src.endIndex))
        XCTAssertTrue(compact(String(src[setActive.upperBound..<elseBranch.lowerBound])).contains("diveActiveSince = Date()"),
                      "다이브 시작이 '이번 다이브' 기준 시각을 찍지 않는다 — 지난 다이브의 물 접촉이 이번 갑판을 물속으로 만든다")
    }

    func testWatchdogRestartIsGenerationAndDiveGuarded() throws {
        let code = compact(try sensor())
        let invalidate = try index(of: "let rearmGeneration = self.workoutLedger.invalidate()", in: code, "해체 시 원장 닫기")
        let restartGuard = try index(of: "guard self.workoutLedger.generation == rearmGeneration, self.isDiveActive else {", in: code, "지연 재시작 가드")
        let begin = try XCTUnwrap(code.range(of: "self.beginWorkoutStartup()", range: restartGuard..<code.endIndex),
                                  "가드 뒤에 재시작이 없다").lowerBound
        let end = try index(of: "oldSession?.end()", in: code, "옛 세션 종료")
        XCTAssertLessThan(invalidate, restartGuard)
        XCTAssertLessThan(restartGuard, begin, "지연 재시작이 세대·다이브 가드 없이 워크아웃을 띄운다 — 다이브가 끝난 뒤 워크아웃이 새로 돈다")
        XCTAssertLessThan(invalidate, end, "옛 세션을 끝낸 뒤에 원장을 닫는다 — 그 사이 옛 세션 이벤트가 현재 세션으로 읽힐 수 있다")
    }

    // MARK: - 회수한 워크아웃 입양

    func testAdoptRequiresRunningOrPausedSession() throws {
        let adopt = try body(of: "private func adoptRecoveredWorkout(_ session: HKWorkoutSession, generation: Int) {", in: try sensor())
        XCTAssertTrue(adopt.hasPrefix("guard session.state == .running || session.state == .paused else {"),
                      "회수한 세션의 상태를 보지 않고 입양한다 — 끝난·멈춘 세션을 성공으로 콜백해 워크아웃 없는 다이브가 조용히 가능하다")
        let refuse = try index(of: "endRecoveredWorkoutThenStart(session, generation: generation)", in: adopt, "비활성 세션의 종료 후 새 시작")
        let success = try index(of: "finishWorkoutStartCallbacks(success: true, source: \"adopt\")", in: adopt, "입양 성공 콜백")
        XCTAssertLessThan(refuse, success)
        XCTAssertTrue(adopt.contains("guard workoutLedger.adopt(ObjectIdentifier(session), generation: generation) else {"),
                      "입양한 세션을 원장의 현재 세션으로 묶지 않는다 — 그 세션의 OS 회수가 무시된다")
        let recover = try body(of: "private func recoverLingeringWorkoutThenStart() {", in: try sensor())
        XCTAssertTrue(recover.contains("self.adoptRecoveredWorkout(session, generation: generation)"))
    }

    // MARK: - 진단 로거

    func testWorkoutLoggerUsesPublicPrivacy() throws {
        let src = try sensor()
        let code = compact(src)
        XCTAssertTrue(code.contains("private let _workoutDiagLogger = Logger(subsystem: \"dev.furyus.DiveComputer\", category: \"Workout\")"),
                      "Workout 진단 로거의 subsystem/category가 CLAUDE.md의 읽는 법과 다르다")
        let sig = try XCTUnwrap(src.range(of: "nonisolated func workoutDiag(_ event: String, _ fields: [(String, String)] = []) {"),
                                "Workout 진단 헬퍼를 찾지 못했다")
        let close = try XCTUnwrap(src.range(of: "\n}\n", range: sig.upperBound..<src.endIndex))
        let helper = compact(String(src[sig.upperBound..<close.lowerBound]))
        XCTAssertTrue(helper.contains("_workoutDiagLogger.notice(\"wk \\(event, privacy: .public) \\(body, privacy: .public)\")"),
                      "Workout 진단이 .notice + privacy: .public이 아니다 — 출시 빌드 로그에서 <private>로 가려져 첫 실패를 다시 읽을 수 없다")
        // 진단은 한 헬퍼로만 나간다 — 다른 곳에서 로거를 직접 쓰면 privacy 규칙이 갈라진다.
        XCTAssertEqual(code.components(separatedBy: "_workoutDiagLogger.").count - 1, 1)
        // HealthKit 오류는 domain·code를 싣는다(문장만으로는 원인 판별 불가). 필드 순서·다른 필드 추가는 계약이 아니다.
        let errFn = try XCTUnwrap(src.range(of: "func workoutErrorFields("), "HealthKit 오류 필드 헬퍼를 찾지 못했다")
        let errClose = try XCTUnwrap(src.range(of: "\n}\n", range: errFn.upperBound..<src.endIndex))
        let errBody = compact(String(src[errFn.upperBound..<errClose.lowerBound]))
        XCTAssertTrue(errBody.contains("(\"domain\", ns.domain)"), "HealthKit 오류 진단에 domain이 없다")
        XCTAssertTrue(errBody.contains("(\"code\", \"\\(ns.code)\")"), "HealthKit 오류 진단에 code가 없다")
        // 기록 지점: 시작 분기·회수 결과·세션 생성·beginCollection 완료·델리게이트 두 이벤트·원장 판정·콜백·워치독.
        for event in ["\"start_request\"", "\"recover_done\"", "\"session_created\"", "\"begin_done\"", "\"sess_fail\"",
                      "\"sess_state\"", "\"ledger\"", "\"callbacks\"", "\"watchdog\"", "\"retry_series\"", "\"series_open\"",
                      "\"begin_fail_kept\"", "\"recover_timeout\"", "\"deep_source_warning\""] {
            XCTAssertTrue(code.contains(event), "Workout 진단 지점 \(event)가 없다")
        }
        XCTAssertTrue(code.contains("WKApplication.shared().applicationState.rawValue"),
                      "진단에 앱 상태가 없다 — 백그라운드 시작 거부(code 14) 가설을 가릴 수 없다")
    }

    // 시작 시리즈의 실패는 진단만 남긴다 — 갑판이든 물속이든 토스트·실패 햅틱·복구 기억이 없다.
    func testStartFailureObserverOnlyLogs() throws {
        let main = compact(try source("DiveMainView.swift"))
        let anchor = ".onChange(of: sessionController.workoutStartupFailed) { _, failed in "
        let r = try XCTUnwrap(main.range(of: anchor), "시작 실패 관찰자를 찾지 못했다")
        let end = try XCTUnwrap(main.range(of: ".onChange(of: sensorManager.deepSourceWarningCount)", range: r.upperBound..<main.endIndex),
                                "깊은 수심원 경고 관찰자가 시작 실패 관찰자 뒤에 없다")
        let observer = String(main[r.upperBound..<end.lowerBound])
        XCTAssertTrue(observer.hasPrefix("sensorManager.logWorkoutDiagnostic(failed ? \"toast_gate\" : \"toast_clear\","),
                      "시작 실패 관찰자의 첫 문장이 진단 기록이 아니다")
        XCTAssertTrue(observer.contains("sm?.logWorkoutDiagnostic(\"after_toast\")"), "20 s 뒤 진단 스냅샷이 없다")
        for forbidden in ["showBlockToast(", "haptic:", "noteWorkoutFailureToastShown()", "toast.workout_unavailable_depth_fmt"] {
            XCTAssertFalse(observer.contains(forbidden),
                           "시작 실패 관찰자가 \(forbidden)을 낸다 — 증명되지 않은 '6 m 아래 수심 없음'을 갑판에서 알린다")
        }
    }

    // 깊은 수심원 경고: 센서 매니저가 펌프 주기로 순수 판정(DeepSourceWarning)을 묻고, 다이브 화면이 증가를 보고 기존 문장의
    // 토스트 + 실패 햅틱 + 복구 기억을 낸다. 맥락과 워터락 게이트는 화면이 주입하고 사라질 때 걷는다.
    func testTheDeepSourceWarningIsTheOnlyPlaceThatShowsTheToast() throws {
        let src = try sensor()
        let timer = try body(of: "private func startHKDepthPump() {", in: src)
        let tick = try index(of: "self?.hkDepthPumpTick()", in: timer, "펌프 틱")
        let check = try index(of: "self?.checkDeepSourceWarning()", in: timer, "경고 판정")
        XCTAssertLessThan(tick, check, "주 소스 시각을 갱신하기 전에 경고를 판정한다")
        let checkFn = try body(of: "private func checkDeepSourceWarning() {", in: src)
        // 2.2.2: 입력은 deepSourceWarningInput(at:) 한 곳에서 만든다(시험이 가짜 시각으로 읽는다) — 필드 배선은 그 함수가 가진다.
        XCTAssertTrue(checkFn.hasPrefix("let now = Date() let input = deepSourceWarningInput(at: now) guard DeepSourceWarning.shouldFire(input) else { return } deepSourceWarningFiredThisDive = true deepSourceWarningCount &+= 1"),
                      "경고 판정이 입력 빌더(deepSourceWarningInput)를 거치지 않는다 — 표 테스트가 실제 배선을 증명하지 못한다")
        let inputFn = try body(of: "func deepSourceWarningInput(at now: Date) -> DeepSourceWarning.Input {", in: src)
        XCTAssertTrue(inputFn.contains("DeepSourceWarning.Input( context: deepSourceWarningContext(), hkPrimarySeconds: hkNeededSince.map { now.timeIntervalSince($0) }, secondsSinceCMLiveDepth: now.timeIntervalSince(cmLiveDepthEndedAt), secondsSinceHKSample: now.timeIntervalSince(lastHKDepthDeliveryWhileCMSilentAt), workoutActive: isWorkoutActive && !workoutCollectionDegraded, pumpRequeriesSincePrimary: hkNeededSince.map { hkPump.requeries(since: $0) } ?? 0, alreadyFired: deepSourceWarningFiredThisDive, cmSupplyingDepth: cmSuppliesLiveDepth(at: now))"),
                      "경고 판정의 입력 배선이 바뀌었다 — 표 테스트가 실제 배선을 증명하지 못한다")
        // 수집 없이 유지한 세션은 '돌고 있는 워크아웃'이 아니다 — 경고를 막으면 6 m 아래 수심원 없음이 워치독 재무장(약 50 s)까지 늦는다.
        XCTAssertFalse(checkFn.contains("workoutActive: isWorkoutActive,"), "수집 없이 유지한 세션이 깊은 수심원 경고를 막는다")
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: src)
        let age = try index(of: "guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }", in: ingest, "나이 가드")
        // 0 근처라 수락 판정이 버릴 값은 'HK 수심이 왔다'가 아니다 — 세면 수심이 멈춘 채 경고가 그 값에 가려진다.
        // 판정은 수락 판정과 같은 순수 함수다(HKDepthAcceptanceTests가 둘이 같은 값을 내는지 본다).
        // 2.2.2: 받는 순간 CM이 수심을 주고 있었으면(한계 대역 keep-alive) 세지 않는다 — 그 판정(countsAsDeliveryAfterCoreMotionStopped)이 CM 우선 분기보다
        //   **앞**에서 모든 측정에 걸린다(분기 안으로 들어가면 keep-alive 아닌 측정까지 놓친다).
        let stamp = try index(of: "let nearZeroNoise = HKDepthAcceptance.isNearZeroNoise(latest: latestDepth, anchor: handoffAnchorDepth, cmAge: now.timeIntervalSince(lastCMDepthTime), cmRequiresFallback: cmSourceRequiresFallback) if DeepSourceWarning.countsAsDeliveryAfterCoreMotionStopped(isNewMeasurement: isNewMeasurement, nearZeroNoise: nearZeroNoise, cmSupplyingDepth: cmSuppliesLiveDepth(at: now)) { lastHKDepthDeliveryWhileCMSilentAt = now }",
                              in: ingest, "새 HK 측정 시각")
        let keepAlive = try index(of: "if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {", in: ingest, "CM 우선 keep-alive")
        XCTAssertLessThan(age, stamp, "20 s보다 묵은 측정을 'HK 수심이 왔다'로 센다")
        XCTAssertLessThan(stamp, keepAlive, "도착 시각을 CM 우선 분기보다 뒤에서 찍는다 — 분기를 지난 측정만 세거나, 살아 있는 CM 옆의 측정을 가를 자리가 없다")
        let code = compact(src)
        XCTAssertEqual(code.components(separatedBy: "lastHKDepthDeliveryWhileCMSilentAt = now").count - 1, 1)
        XCTAssertEqual(code.components(separatedBy: "deepSourceWarningCount &+= 1").count - 1, 1)
        // 다이브마다 한 번 — 새 다이브와 세션 완전 초기화가 지운다.
        let setActive = try XCTUnwrap(src.range(of: "func setDiveActive(_ active: Bool) {"))
        let elseBranch = try XCTUnwrap(src.range(of: "} else {", range: setActive.upperBound..<src.endIndex))
        XCTAssertTrue(compact(String(src[setActive.upperBound..<elseBranch.lowerBound])).contains("deepSourceWarningFiredThisDive = false"))
        XCTAssertTrue(try body(of: "func hardResetDiveSession(reason: String) {", in: src).contains("deepSourceWarningFiredThisDive = false"))

        let main = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(main.contains(".onChange(of: sensorManager.deepSourceWarningCount) { _, _ in presentDeepSourceWarning() }"))
        let present = try XCTUnwrap(main.range(of: "private func presentDeepSourceWarning() {"))
        let presentBody = String(main[present.upperBound...].prefix(900))
        // 2.2.2: 토스트 문장·복구 기억은 즉시, 실패 햅틱은 settleSeconds 뒤에 같은 순간의 다른 실패 햅틱을 보고 정한다(DeepSourceWarningTests가 전체 문장을 고정한다).
        XCTAssertTrue(presentBody.hasPrefix(" addLog(\"🚨 No new depth reading below the CoreMotion limit for \\(Int(DeepSourceWarning.silenceSeconds)) s\") showBlockToast(workoutFailureToastText) sensorManager.noteWorkoutFailureToastShown() let toastAt = Date()"),
                      "경고가 토스트 문장·복구 기억을 한 번에 내지 않는다")
        // 햅틱은 규칙(DeepSourceWarningHaptic.decide)이 .play일 때만 울린다 — 판정 함수(decideDeepSourceHaptic)가 그 한 곳이다(DeepSourceWarningTests가 전체 모양을 고정한다).
        XCTAssertTrue(presentBody.contains("decideDeepSourceHaptic(toastAt: toastAt, restoredCountAtToast: restoredCountAtToast, isRecheck: false)"), "경고가 토스트 햅틱 판정을 부르지 않는다")
        let decideFn = try XCTUnwrap(main.range(of: "private func decideDeepSourceHaptic(toastAt: Date, restoredCountAtToast: Int, isRecheck: Bool) {"))
        XCTAssertTrue(String(main[decideFn.upperBound...].prefix(900)).contains("case .play: playHaptic(.failure)"), "경고가 실패 햅틱을 내지 않는다(비킬 때만 생략)")
        XCTAssertEqual(main.components(separatedBy: "showBlockToast(workoutFailureToastText)").count - 1, 1)
        XCTAssertEqual(main.components(separatedBy: "\"toast.workout_unavailable_depth_fmt\".localized").count - 1, 1,
                       "토스트 문장이 깊은 수심원 경고 말고 다른 자리에서도 쓰인다")
        XCTAssertTrue(main.contains("private var deepSourceWarningDiveContext: DeepSourceWarning.DiveContext { DeepSourceWarning.DiveContext( scubaDiving: effectiveDiveMode == .scuba && isDiving, freediveDepthDip: freediveSessionActive && freediveSessionDiscipline.usesDepthSensor && freediveEngine.phase == .diving) }"),
                      "경고 맥락이 '스쿠버 다이빙 중 또는 수심 종목 프리다이브 잠수 중'이 아니다")
        XCTAssertTrue(main.contains("private func installDiveScreenHooks() { sensorManager.workoutRetryAllowed = { workoutAttemptMayStart } sensorManager.deepSourceWarningContext = { deepSourceWarningDiveContext } sensorManager.hkDepthCaptureWanted = { hkDepthCaptureWanted } sensorManager.hkPumpReadyInWater = { readyArmedInWater } }"),
                      "워크아웃 시도의 워터락 게이트가 지금 읽은 OS 잠금을 얹은 런타임 세션 규칙(workoutAttemptMayStart)이 아니다")
        XCTAssertTrue(main.contains("private func removeDiveScreenHooks() { sensorManager.workoutRetryAllowed = { false } sensorManager.deepSourceWarningContext = { .notDiving } sensorManager.hkDepthCaptureWanted = { true } sensorManager.hkPumpReadyInWater = { false } }"))
        XCTAssertTrue(main.contains("setupNotificationObserver() installDiveScreenHooks()"), "화면이 나타날 때 판정을 걸지 않는다")
        XCTAssertTrue(main.contains(".onDisappear { removeNotificationObservers() removeDiveScreenHooks()"),
                      "화면이 사라질 때 판정을 걷지 않는다 — 클로저가 화면을 붙잡아 센서 매니저와 순환한다")
        // 센서 매니저의 기본값은 '아니오'다(주입 전·화면이 사라진 뒤에는 재시도도 경고도 없다).
        XCTAssertTrue(code.contains("var workoutRetryAllowed: @MainActor () -> Bool = { false }"))
        XCTAssertTrue(code.contains("var deepSourceWarningContext: @MainActor () -> DeepSourceWarning.DiveContext = { .notDiving }"))
    }

    // MARK: - 시리즈 실패 뒤의 재시도(종결 없음)

    func testSeriesFailureSchedulesGuardedRetrySeries() throws {
        let src = try sensor()
        let apply = try body(of: "private func applyStartupFailureDecision(_ decision: WorkoutStartupLedger.Decision, message: String) {", in: src)
        let failCase = try index(of: "case .fail:", in: apply, "시리즈 실패 분기")
        let captured = try index(of: "let failedGeneration = workoutLedger.generation", in: apply, "실패 세대 캡처")
        let counted = try index(of: "workoutFailedSeriesThisDive += 1", in: apply, "실패한 시리즈 세기")
        let callbacks = try index(of: "finishWorkoutStartCallbacks(success: false, source: \"series_fail\")", in: apply, "시리즈 실패 콜백")
        let schedule = try index(of: "scheduleWorkoutRetrySeries(afterFailureGeneration: failedGeneration)", in: apply, "재시도 예약")
        XCTAssertLessThan(failCase, captured)
        XCTAssertLessThan(captured, callbacks, "콜백 뒤에 세대를 캡처한다 — 콜백이 연 시리즈를 실패한 시리즈의 세대로 오인할 수 있다")
        XCTAssertLessThan(counted, schedule, "세기 전에 다음 간격을 고른다 — 상한이 한 시리즈 늦게 걸린다")
        XCTAssertLessThan(callbacks, schedule)
        // 실패 시각 — 앱 활성 즉시 시도가 '다음 시리즈의 때'를 예약과 같은 기준(실패 순간)에서 잰다.
        let stamped = try index(of: "lastWorkoutSeriesFailedAt = Date()", in: apply, "실패 시각")
        XCTAssertLessThan(failCase, stamped)
        XCTAssertLessThan(stamped, schedule, "실패 시각을 다음 시리즈를 예약한 뒤에 찍는다")
        XCTAssertEqual(compact(src).components(separatedBy: "lastWorkoutSeriesFailedAt = Date()").count - 1, 1,
                       "실패 시각을 시리즈 실패 말고 다른 곳에서도 찍는다")
        XCTAssertEqual(apply.components(separatedBy: "scheduleWorkoutRetrySeries(").count - 1, 1,
                       "재시도 시리즈가 시리즈 실패 말고 다른 분기에서도 예약된다")

        let scheduleFn = try body(of: "private func scheduleWorkoutRetrySeries(afterFailureGeneration failedGeneration: Int) {", in: src)
        XCTAssertTrue(scheduleFn.hasPrefix("guard let delay = WorkoutRetrySchedule.seriesDelay(afterFailedSeries: workoutFailedSeriesThisDive) else {"),
                      "다음 시리즈의 간격·상한이 정책 함수에서 오지 않는다")
        XCTAssertTrue(scheduleFn.contains("checkWorkoutRetrySeries(scheduledGeneration: failedGeneration, after: delay)"))
        XCTAssertFalse(scheduleFn.contains("finishWorkoutStartCallbacks("), "재시도 시리즈가 시작 콜백을 다시 부른다")

        let check = try body(of: "private func checkWorkoutRetrySeries(scheduledGeneration: Int, after delay: TimeInterval) {", in: src)
        let delay = try index(of: "DispatchQueue.main.asyncAfter(deadline: .now() + delay)", in: check, "유예")
        let decide = try index(of: "let verdict = WorkoutRetrySchedule.decide(scheduledGeneration: scheduledGeneration, ledger: self.workoutLedger, failedSeries: self.workoutFailedSeriesThisDive, conditions: self.workoutRetryConditions)", in: check, "실행 판정")
        let start = try index(of: "case .start: self.openWorkoutSeries(reason: \"retry\")", in: check, "새 시리즈")
        let wait = try index(of: "case .wait: self.checkWorkoutRetrySeries(scheduledGeneration: scheduledGeneration, after: WorkoutRetrySchedule.blockedRecheckSeconds)", in: check, "다시 보기")
        XCTAssertLessThan(delay, decide)
        XCTAssertLessThan(decide, start, "실행 순간의 판정 없이 워크아웃을 띄운다 — 다이브가 끝난 뒤 워크아웃이 남는다")
        XCTAssertLessThan(start, wait)
        XCTAssertFalse(check.contains("workoutFailedSeriesThisDive +="), "기다림이 상한을 쓴다")

        let code = compact(src)
        let conditions = try XCTUnwrap(code.range(of: "private var workoutRetryConditions: WorkoutRetrySchedule.Conditions {"))
        XCTAssertTrue(String(code[conditions.upperBound...].prefix(500)).hasPrefix(" WorkoutRetrySchedule.Conditions(diveActive: isDiveActive, workoutActive: isWorkoutActive, healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit, debugMode: debugModeActive, appInBackground: appIsInBackground, wearerAllowsRestart: workoutRetryAllowed())"),
                      "재시도 조건이 다이브 활성·워크아웃 비활성·HealthKit·디버그·백그라운드·워터락 게이트가 아니다")
        XCTAssertTrue(code.contains("private var appIsInBackground: Bool { #if os(watchOS) return WKApplication.shared().applicationState == .background"))

        // 상한은 다이브마다 — 리셋은 새 다이브 분기 한 곳뿐이다.
        XCTAssertEqual(code.components(separatedBy: "workoutFailedSeriesThisDive = 0").count - 1, 2, "상한의 선언·리셋이 한 곳씩이 아니다")
        let startDive = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        let joinActive = try index(of: "logWorkoutDiagnostic(\"start_request\", [(\"branch\", \"join_active\")])", in: startDive, "활성 합류")
        let joinStarting = try index(of: "logWorkoutDiagnostic(\"start_request\", [(\"branch\", \"join_starting\")]) return", in: startDive, "진행 중 합류")
        let reset = try index(of: "workoutReArmCount = 0 workoutFailedSeriesThisDive = 0", in: startDive, "새 다이브 리셋")
        XCTAssertLessThan(joinActive, reset, "활성 합류 전에 상한을 리셋한다")
        XCTAssertLessThan(joinStarting, reset, "진행 중 합류 전에 상한을 리셋한다 — 합류할 때마다 재시도가 늘어난다")
        // 입수·잠수 시작 몫과 실패 시각도 새 다이브 분기에서만 리셋한다(프리다이브는 세션마다 — 잠수마다가 아니다).
        let entryReset = try index(of: "workoutReArmCount = 0 workoutFailedSeriesThisDive = 0 lastWorkoutSeriesFailedAt = .distantPast workoutEntryReserve = WorkoutEntryReserve() workoutDipReserve = WorkoutEntryReserve()", in: startDive, "입수·잠수 시작 몫 리셋")
        XCTAssertEqual(entryReset, reset)
        for reserve in ["workoutEntryReserve", "workoutDipReserve"] {
            XCTAssertEqual(code.components(separatedBy: "\(reserve) = WorkoutEntryReserve()").count - 1, 2,
                           "\(reserve)의 선언·리셋이 한 곳씩이 아니다")
        }
        XCTAssertEqual(code.components(separatedBy: "lastWorkoutSeriesFailedAt: Date = .distantPast").count - 1, 1)
        XCTAssertEqual(code.components(separatedBy: "lastWorkoutSeriesFailedAt = .distantPast").count - 1, 1)
        XCTAssertFalse(code.contains("WorkoutLateStartupRetry"), "한 번뿐인 지연 재시작(종결 상태)이 남아 있다")
        XCTAssertFalse(code.contains("workoutLateRetryUsed"))
    }

    // 앱이 앞에 오거나(scenePhase .active) 물에 들어가거나(CM DidBegin) 프리다이브 잠수가 시작되면 기다리던 재시도를 한 번 바로 연다.
    // 모두 decideImmediate를 거친다 — 앱 활성은 예약한 다음 시리즈의 때가 됐을 때만, 입수는 입수 몫, 잠수 시작은 잠수 시작 몫으로.
    func testImmediateRetryOnActiveAndOnSubmersion() throws {
        let src = try sensor()
        let now = try body(of: "func retryWorkoutStartNow(_ trigger: WorkoutRetrySchedule.ImmediateTrigger, reason: String) {", in: src)
        XCTAssertTrue(now.hasPrefix("let now = Date() let verdict = WorkoutRetrySchedule.decideImmediate(trigger, ledger: workoutLedger, failedSeries: workoutFailedSeriesThisDive, secondsSinceSeriesFailed: now.timeIntervalSince(lastWorkoutSeriesFailedAt), reserve: trigger == .dipStart ? workoutDipReserve : workoutEntryReserve, now: now, conditions: workoutRetryConditions) switch verdict { case .start:"),
                      "즉시 시도가 재시도 판정(조건·예산·때·워터락 게이트)을 거치지 않거나, 잠수 시작이 자기 몫을 받지 않는다")
        XCTAssertFalse(now.contains("WorkoutRetrySchedule.decide(scheduledGeneration:"), "즉시 시도가 예약의 판정(입수 몫 없음)을 쓴다")
        // 몫은 그 계기로 연 시리즈만, 연 순간에 쓴다 — 시리즈를 열기 전. 앱 활성은 몫을 쓰지 않는다.
        let note = try index(of: "case .start: switch trigger { case .waterEntry: workoutEntryReserve.noteOpened(at: now) case .dipStart: workoutDipReserve.noteOpened(at: now) case .foreground: break }", in: now, "몫 사용")
        let open = try index(of: "openWorkoutSeries(reason: reason)", in: now, "새 시리즈")
        XCTAssertLessThan(note, open)
        XCTAssertEqual(now.components(separatedBy: "openWorkoutSeries(reason: reason)").count - 1, 1)
        for reserve in ["workoutEntryReserve", "workoutDipReserve"] {
            XCTAssertEqual(compact(src).components(separatedBy: "\(reserve).noteOpened(").count - 1, 1,
                           "\(reserve)를 즉시 시도 말고 다른 곳에서도 쓴다")
        }
        let beginFrom = try XCTUnwrap(src.range(of: "forName: .WaterSubmersionDidBegin,"))
        let beginTo = try XCTUnwrap(src.range(of: "forName: .WaterSubmersionDidEnd,", range: beginFrom.upperBound..<src.endIndex))
        XCTAssertTrue(compact(String(src[beginFrom.upperBound..<beginTo.lowerBound])).contains("self.retryWorkoutStartNow(.waterEntry, reason: \"cm_begin\")"),
                      "입수가 입수 몫을 쓰는 워크아웃 재시도의 기회가 아니다")
        XCTAssertEqual(compact(src).components(separatedBy: "retryWorkoutStartNow(").count - 1, 2,
                       "센서 매니저의 즉시 재시도가 선언과 CM DidBegin 한 곳이 아니다")
        let main = try source("DiveMainView.swift")
        let phase = try body(of: "private func handleScenePhaseChange(_ newPhase: ScenePhase) {", in: main)
        let active = try index(of: "case .active:", in: phase, "활성 분기")
        let retry = try index(of: "sensorManager.retryWorkoutStartNow(.foreground, reason: \"active\")", in: phase, "활성 재시도")
        let inactive = try index(of: "case .inactive:", in: phase, "비활성 분기")
        XCTAssertLessThan(active, retry)
        XCTAssertLessThan(retry, inactive, "앱 활성 재시도가 .active 분기 밖에 있다")
        // 프리다이브 잠수 시작 — 수면에서 손목이 물에 잠긴 채면 CM DidBegin이 다시 오지 않는다.
        let event = try body(of: "private func handleFreediveEvent(_ event: FreediveStateEngine.Event) {", in: main)
        let diveStarted = try index(of: "case .diveStarted:", in: event, "잠수 시작 분기")
        let dipRetry = try index(of: "sensorManager.retryWorkoutStartNow(.dipStart, reason: \"fd_dip\")", in: event, "잠수 시작 재시도")
        let diveEnded = try index(of: "case .diveEnded(let sub):", in: event, "잠수 끝 분기")
        XCTAssertLessThan(diveStarted, dipRetry)
        XCTAssertLessThan(dipRetry, diveEnded, "잠수 시작 재시도가 .diveStarted 분기 밖에 있다")
        XCTAssertEqual(compact(main).components(separatedBy: "retryWorkoutStartNow(").count - 1, 2,
                       "다이브 화면의 즉시 재시도가 앱 활성·프리다이브 잠수 시작 두 곳이 아니다")
        XCTAssertFalse(compact(main).contains("retryWorkoutStartNow(.foreground, reason: \"fd_dip\")"))
        XCTAssertFalse(compact(main).contains("retryWorkoutStartNow(.waterEntry, reason: \"fd_dip\")"),
                       "잠수 시작이 입수 몫을 쓴다 — 수면의 물 튐이 입수 몫을 다 쓰면 잠수 시작이 막힌다")
    }

    // 재시도 경로 어디에도 워터락·런타임 세션 호출이 없다 — 잠금 규칙은 다이브 화면의 동결된 코드만 정한다.
    func testTheRetryPathTouchesNoLock() throws {
        let src = try sensor()
        let code = compact(src)
        for forbidden in ["enableWaterLock", "isWaterLockEnabled", "WKExtendedRuntimeSession", "startExtendedRuntimeSession",
                          "engageWaterLockOnly", "RuntimeSessionStartPolicy"] {
            XCTAssertFalse(code.contains(forbidden), "센서 매니저가 \(forbidden)을 부른다 — 워크아웃 재시도가 잠금을 건드린다")
        }
        for signature in ["private func openWorkoutSeries(reason: String) {",
                          "private func scheduleWorkoutRetrySeries(afterFailureGeneration failedGeneration: Int) {",
                          "private func checkWorkoutRetrySeries(scheduledGeneration: Int, after delay: TimeInterval) {",
                          "func retryWorkoutStartNow(_ trigger: WorkoutRetrySchedule.ImmediateTrigger, reason: String) {",
                          "private func recoverLingeringWorkoutThenStart() {",
                          "private func beginWorkoutStartup() {", "private func startWorkoutSession(generation: Int, attempt: Int) {",
                          "private func startDeferredWorkoutAttempt(generation: Int, attempt: Int) {",
                          "func restoringPersistedSession(_ restoring: Bool, _ body: () -> Void) {"] {
            let b = try body(of: signature, in: src)
            XCTAssertFalse(b.contains("WKInterfaceDevice"), "\(signature)가 WKInterfaceDevice를 부른다")
            XCTAssertFalse(b.lowercased().contains("waterlock"), "\(signature)가 워터락을 다룬다")
        }
        for name in ["WorkoutRetrySchedule.swift", "DeepSourceWarning.swift"] {
            let pure = compact(try source(name))
            XCTAssertFalse(pure.contains("WKInterfaceDevice") || pure.contains("enableWaterLock"), "\(name)이 워터락을 다룬다")
        }
    }

    // 수심 가용성은 워크아웃 실패를 이유로 바뀌지 않는다.
    func testWorkoutFailureNeverHidesTheDepth() throws {
        let src = try sensor()
        XCTAssertFalse(compact(src).contains(".unavailable(.workoutStartupFailed)"), "워크아웃 실패가 수심을 '없음'으로 만든다")
        let apply = try body(of: "private func applyStartupFailureDecision(_ decision: WorkoutStartupLedger.Decision, message: String) {", in: src)
        XCTAssertFalse(apply.contains("depthAvailability"), "시작 실패 처리가 수심 가용성을 건드린다")
        XCTAssertFalse(apply.contains("rawDepth"))
    }

    // 회수는 조건부(WorkoutRecoveryGate)이고, 응답이 없으면 타임아웃 뒤 시도 1을 연다. 그 밖에는 곧바로 세션을 만든다.
    func testRecoveryIsConditionalAndBoundedByATimeout() throws {
        let src = try sensor()
        let open = try body(of: "private func openWorkoutSeries(reason: String) {", in: src)
        XCTAssertTrue(open.hasPrefix("let recoverFirst = WorkoutRecoveryGate.recoversFirst(checkedThisProcess: workoutRecoveryCheckedThisProcess, lastFailure: lastWorkoutFailure)"))
        XCTAssertTrue(open.contains("if recoverFirst { recoverLingeringWorkoutThenStart() } else { beginWorkoutStartup() }"),
                      "회수하지 않는 경우 세션을 곧바로(동기) 만들지 않는다 — 세션 생성이 워터락 요청 뒤로 밀린다")
        let start = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        XCTAssertTrue(start.contains("openWorkoutSeries(reason: \"start\")"))
        XCTAssertFalse(start.contains("recoverLingeringWorkoutThenStart()"), "다이브 시작이 회수를 무조건 먼저 한다")
        let recover = try body(of: "private func recoverLingeringWorkoutThenStart() {", in: src)
        let pending = try index(of: "workoutRecoveryPendingGeneration = generation", in: recover, "대기 세대")
        let limit = try index(of: "let restoring = workoutStartRestoresPersistedSession let timeout = WorkoutRecoveryGate.timeout(restoringPersistedSession: restoring, systemReportedLingeringWorkout: Self.systemReportedLingeringWorkout)", in: recover, "한도 선택")
        let call = try index(of: "healthStore.recoverActiveWorkoutSession", in: recover, "회수 요청")
        let timeout = try index(of: "scheduleWorkoutRecoveryTimeout(generation: generation, after: timeout, waited: timeout, restoring: restoring)", in: recover, "타임아웃")
        XCTAssertLessThan(pending, call)
        XCTAssertLessThan(limit, call, "한도를 회수 요청 뒤에 고른다 — 감싼 복원 호출이 끝난 뒤의 값을 읽는다")
        XCTAssertLessThan(call, timeout)
        // 한도가 찼을 때: 대기 가드 → (시스템이 그 사이 남은 워크아웃을 알렸으면 그 한도까지 한 번 더 기다림) → 시도 1.
        let schedule = try body(of: "private func scheduleWorkoutRecoveryTimeout(generation: Int, after delay: TimeInterval, waited: TimeInterval, restoring: Bool) {", in: src)
        XCTAssertEqual(schedule, "DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in Task { @MainActor [weak self] in guard let self, self.workoutRecoveryPendingGeneration == generation else { return } if let extra = WorkoutRecoveryGate.extraWait(afterWaiting: waited, restoringPersistedSession: restoring, systemReportedLingeringWorkout: Self.systemReportedLingeringWorkout) { self.logWorkoutDiagnostic(\"recover_extend\", [(\"reqGen\", \"\\(generation)\"), (\"waited\", String(format: \"%.0f\", waited)), (\"extra\", String(format: \"%.0f\", extra))]) self.scheduleWorkoutRecoveryTimeout(generation: generation, after: extra, waited: waited + extra, restoring: restoring) return } self.workoutRecoveryPendingGeneration = nil self.workoutRecoveryCheckedThisProcess = true self.logWorkoutDiagnostic(\"recover_timeout\", [(\"reqGen\", \"\\(generation)\"), (\"waited\", String(format: \"%.0f\", waited))]) guard generation == self.workoutLedger.generation else { return } self.startDeferredWorkoutAttempt(generation: generation, attempt: 1) } }",
                       "타임아웃이 세대·대기 가드 없이 시도 1을 열거나(또는 열지 않거나), 착용자 해제 게이트를 거치지 않거나, 시스템의 알림을 다시 읽지 않는다")
        XCTAssertTrue(recover.contains("let late = self.workoutRecoveryPendingGeneration != generation self.workoutRecoveryCheckedThisProcess = true"),
                      "회수 결과가 타임아웃 뒤에 왔는지 가리지 않는다 — 시도 1이 두 번 열리거나 회수 세션이 겹친다")
        XCTAssertTrue(recover.contains("if late { if generation == self.workoutLedger.generation, let session, session !== self.workoutSession, let started = session.startDate, started < requestedAt { self.endRecoveredWorkout(session) } return }"),
                      "늦게 온 회수 세션을 가리지 않고 끝낸다 — 지금 시도의 세션일 수 있다")
        let code = compact(src)
        XCTAssertEqual(code.components(separatedBy: "workoutRecoveryCheckedThisProcess = true").count - 1, 2,
                       "'이 프로세스에서 회수를 해 봤다'를 회수 결과·타임아웃 말고 다른 곳에서도 세운다")
        XCTAssertEqual(code.components(separatedBy: "lastWorkoutFailure = nil").count - 1, 1, "직전 실패를 지우는 곳이 정상 활성 말고도 있다")
        // '이 프로세스에서 회수를 해 봤다'와 직전 실패는 프로세스 단위다. 센서 매니저는 다이브 화면과 함께 새로 생기므로
        // (다이브가 끝나면 화면이 닫힌다) 인스턴스에 두면 런처에서 시작한 모든 다이브가 '첫 시작'이 되어 회수를 먼저 하고,
        // 세션이 워터락 요청 뒤에 생긴다(157의 순서) — 기기에서 순서 가설을 시험할 수도 없다.
        XCTAssertTrue(code.contains("private static var processWorkoutRecoveryChecked = false"))
        XCTAssertTrue(code.contains("private static var processLastWorkoutFailure: WorkoutFailureCode? = nil"))
        XCTAssertTrue(code.contains("private var workoutRecoveryCheckedThisProcess: Bool { get { Self.processWorkoutRecoveryChecked } set { Self.processWorkoutRecoveryChecked = newValue } }"),
                      "회수 여부가 인스턴스 상태다 — 다이브마다 회수를 먼저 한다")
        XCTAssertTrue(code.contains("private var lastWorkoutFailure: WorkoutFailureCode? { get { Self.processLastWorkoutFailure } set { Self.processLastWorkoutFailure = newValue } }"),
                      "직전 실패가 인스턴스 상태다 — 다이브 화면이 다시 열리면 HKError 8 뒤의 회수를 잊는다")
        XCTAssertFalse(code.contains("private var workoutRecoveryCheckedThisProcess = false"))
        XCTAssertFalse(code.contains("private var lastWorkoutFailure: WorkoutFailureCode? = nil"))
    }

    // 시리즈를 연 호출 밖에서 시작하는 시도(시도 2·3, 회수·앞 세션 정리를 기다린 시도 1)는 모두 착용자 해제 게이트를 그 순간 다시 묻는다.
    // 닫혀 있으면 세션 없이 시리즈를 실패로 닫고(원장 refuseAttempt) 재시도 일정에 맡긴다. 같은 호출 안의 시도 1(beginWorkoutStartup)만
    // 직접 세션을 만든다 — 재시도 시리즈는 그 직전에 decide가 같은 게이트를 읽었다.
    func testEveryDeferredAttemptAsksTheWearerGate() throws {
        let src = try sensor()
        let helper = try body(of: "private func startDeferredWorkoutAttempt(generation: Int, attempt: Int) {", in: src)
        XCTAssertEqual(helper, "guard !workoutRetryAllowed() else { startWorkoutSession(generation: generation, attempt: attempt) return } guard workoutLedger.refuseAttempt(generation: generation, attempt: attempt) else { logWorkoutDiagnostic(\"attempt_skip\", [(\"reqGen\", \"\\(generation)\"), (\"n\", \"\\(attempt)\")]) return } logWorkoutDiagnostic(\"attempt_refused\", [(\"n\", \"\\(attempt)\"), (\"why\", \"wearerReleasedLock\")]) applyStartupFailureDecision(.fail, message: \"wearer released Water Lock before attempt \\(attempt)\")",
                       "미룬 시도가 게이트를 묻지 않거나, 거절이 원장을 거쳐 시리즈 실패(재시도 일정)로 가지 않는다")
        let code = compact(src)
        XCTAssertEqual(code.components(separatedBy: "startWorkoutSession(generation:").count - 1, 3,
                       "세션을 만드는 시도가 같은 호출의 시도 1(beginWorkoutStartup)과 게이트를 거친 미룬 시도 말고도 있다")
        XCTAssertTrue(try body(of: "private func beginWorkoutStartup() {", in: src)
                        .contains("let generation = workoutLedger.beginSeries(at: Date()) startWorkoutSession(generation: generation, attempt: 1)"))
        XCTAssertEqual(code.components(separatedBy: "startDeferredWorkoutAttempt(generation:").count - 1, 6,
                       "미룬 시도의 자리가 다섯(시도 2·3, 회수 없음, 회수 타임아웃, 회수 세션 정리 뒤, 남은 세션 정리 뒤)이 아니다")
        let apply = try body(of: "private func applyStartupFailureDecision(_ decision: WorkoutStartupLedger.Decision, message: String) {", in: src)
        XCTAssertTrue(apply.contains("guard let self, generation == self.workoutLedger.generation else { return } self.startDeferredWorkoutAttempt(generation: generation, attempt: nextAttempt)"),
                      "시도 2·3이 착용자 해제 게이트 없이 세션을 만든다")
        let recover = try body(of: "private func recoverLingeringWorkoutThenStart() {", in: src)
        XCTAssertEqual(recover.components(separatedBy: "self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)").count - 1, 1,
                       "회수를 기다린 시도 1(남은 세션 없음)이 게이트를 거치지 않는다")
        XCTAssertEqual(try body(of: "private func scheduleWorkoutRecoveryTimeout(generation: Int, after delay: TimeInterval, waited: TimeInterval, restoring: Bool) {", in: src)
                        .components(separatedBy: "self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)").count - 1, 1,
                       "회수 타임아웃 뒤의 시도 1이 게이트를 거치지 않는다")
        XCTAssertTrue(try body(of: "private func endRecoveredWorkoutThenStart(_ session: HKWorkoutSession, generation: Int) {", in: src)
                        .contains("guard let self, generation == self.workoutLedger.generation else { return } self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)"))
        XCTAssertTrue(try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
                        .contains("guard let self, generation == self.workoutLedger.generation else { return } self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)"),
                      "남은 세션을 정리하고 1 s 뒤 여는 시도 1이 게이트를 거치지 않는다")
        // 거절은 원장의 한 판정이다 — 세대를 올리고 실패 상태로 닫는다(표는 WorkoutAttemptGateTests).
        let ledger = compact(try source("WorkoutStartupLedger.swift"))
        XCTAssertTrue(ledger.contains("mutating func refuseAttempt(generation g: Int, attempt n: Int) -> Bool { guard isIssuable(generation: g, attempt: n) else { return false } generation &+= 1"))
        XCTAssertTrue(ledger.contains("mutating func issueAttempt(generation g: Int, attempt n: Int, at now: Date) -> Ticket? { guard isIssuable(generation: g, attempt: n) else { return nil }"),
                      "발급과 거절이 같은 조건을 보지 않는다 — 거절할 수 없는 시도가 발급되거나 그 반대가 된다")
    }

    // 게이트는 다이브 화면이 답한다: 런타임 세션 재시작 규칙과 같은 물속 근거에, 지금 읽은 OS 잠금을 얹는다(틱이 아직 못 본 해제).
    // 해제 래치는 읽기만 한다 — 쓰는 곳은 틱(noteOSWaterLockForRuntimeGate)과 새 맥락의 초기화(resetRuntimeGateLatch)뿐이다.
    func testTheGateReadsTheOSLockNowAndWritesNoLatch() throws {
        let main = compact(try source("DiveMainView.swift"))
        let underwater = "diverUnderwater: RuntimeSessionStartPolicy.diverUnderwater( scubaDiving: isDiving, readyMode: isReadyMode, calcDepth: calcDepth, readyHeldInWater: readyHeldInWater, freediveSubmerged: freediveSessionActive && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive), reDescentDepth: DiveThresholds.reDescentDepth))"
        XCTAssertTrue(main.contains("private var workoutAttemptMayStart: Bool { WorkoutAttemptLockGate.allows( lastObservedOSLocked: vm.lastObservedOSWaterLock, osLockedNow: WKInterfaceDevice.current().isWaterLockEnabled, releasedLatch: vm.waterLockReleasedByWearer, \(underwater) }"),
                      "워크아웃 시도의 게이트가 지금 읽은 OS 잠금·해제 래치·마지막 관측·런타임 세션과 같은 물속 근거가 아니다")
        XCTAssertTrue(main.contains("private var runtimeSessionMayStart: Bool { RuntimeSessionStartPolicy.mayStart( wearerReleasedLock: vm.waterLockReleasedByWearer, \(underwater) }"),
                      "두 게이트의 물속 근거가 갈라졌다 — 워크아웃이 런타임 세션이 되돌리지 않는 해제를 되돌린다")
        XCTAssertEqual(main.components(separatedBy: "vm.waterLockReleasedByWearer =").count - 1, 2, "해제 래치를 쓰는 곳이 늘었다")
        XCTAssertEqual(main.components(separatedBy: "vm.lastObservedOSWaterLock =").count - 1, 2, "마지막 관측을 쓰는 곳이 늘었다")
        XCTAssertEqual(main.components(separatedBy: "sensorManager.workoutRetryAllowed =").count - 1, 2)
        let schedule = compact(try source("WorkoutRetrySchedule.swift"))
        XCTAssertTrue(schedule.contains("static func allows(lastObservedOSLocked: Bool?, osLockedNow: Bool, releasedLatch: Bool, diverUnderwater: Bool) -> Bool { let released = RuntimeSessionStartPolicy.wearerReleaseLatch(previousOSLocked: lastObservedOSLocked, osLocked: osLockedNow, released: releasedLatch) return RuntimeSessionStartPolicy.mayStart(wearerReleasedLock: released, diverUnderwater: diverUnderwater) }"),
                      "게이트가 런타임 세션의 래치·시작 규칙을 그대로 쓰지 않는다")
    }

    // 시스템이 남은 워크아웃과 함께 앱을 다시 실행하면(앱 델리게이트 handleActiveWorkoutRecovery — 영속된 다이브가 있어 그
    // 워크아웃을 다이브 화면에 맡기는 분기) 센서 매니저에 알린다. 프로세스 단위 값이고, 세우는 곳은 그 하나다.
    func testTheAppDelegateReportsALingeringWorkoutToTheRecoveryWait() throws {
        let app = compact(try source("watchApp.swift"))
        XCTAssertTrue(app.contains("freediveSessionActive: defaults.bool(forKey: \"freediveSessionActive_v1\")) else { DiveSensorManager.noteSystemReportedLingeringWorkout() diveLog("),
                      "영속된 다이브가 있을 때 남은 워크아웃을 센서 매니저에 알리지 않는다 — 회수가 4 s에 포기하고 새 세션이 그것을 밀어낸다")
        XCTAssertEqual(app.components(separatedBy: "noteSystemReportedLingeringWorkout()").count - 1, 1,
                       "끝난 다이브의 워크아웃을 정리하는 분기까지 알린다")
        let code = compact(try sensor())
        XCTAssertTrue(code.contains("private(set) static var systemReportedLingeringWorkout = false static func noteSystemReportedLingeringWorkout() { systemReportedLingeringWorkout = true }"),
                      "시스템의 알림이 인스턴스 상태다 — 센서 매니저는 다이브 화면과 함께 새로 생긴다")
        XCTAssertEqual(code.components(separatedBy: "systemReportedLingeringWorkout = true").count - 1, 1)
        XCTAssertFalse(code.contains("systemReportedLingeringWorkout = false }") , "알림을 되돌리는 곳이 생겼다")
    }

    // 영속 상태에서 살아 있는 다이브를 이어받는 두 호출(스쿠버 복원, 프리다이브 세션 재개)이 워크아웃 시작을 감싸고, 그 안에서 연
    // 시리즈만 회수를 더 기다린다. 감싼 동안에만 참이다.
    func testRestoringADiveWaitsLongerForTheLingeringWorkout() throws {
        let src = try sensor()
        let bracket = try body(of: "func restoringPersistedSession(_ restoring: Bool, _ body: () -> Void) {", in: src)
        XCTAssertEqual(bracket, "let previous = workoutStartRestoresPersistedSession workoutStartRestoresPersistedSession = restoring defer { workoutStartRestoresPersistedSession = previous } body()")
        let code = compact(src)
        XCTAssertTrue(code.contains("private(set) var workoutStartRestoresPersistedSession = false"))
        XCTAssertEqual(code.components(separatedBy: "workoutStartRestoresPersistedSession = ").count - 1, 3,
                       "'다이브를 이어받는 중'을 감싸는 함수 말고 다른 곳에서도 세운다")
        let main = try source("DiveMainView.swift")
        let mainCode = compact(main)
        XCTAssertTrue(mainCode.contains("sensorManager.restoringPersistedSession(true) { sc.restoreFromPersistence(enteringFreedive: effectiveDiveMode == .freedive) }"),
                      "앱 재시작 복원이 워크아웃 시작을 감싸지 않는다 — 수중 재부팅 다이브의 남은 워크아웃이 2 s 뒤 새 세션에 밀려난다")
        XCTAssertEqual(mainCode.components(separatedBy: "restoreFromPersistence(").count - 1, 1)
        let begin = try body(of: "private func beginFreediveSession(startWorkout: Bool) {", in: main)
        XCTAssertTrue(begin.contains("if startWorkout { sensorManager.restoringPersistedSession(resumedExistingSession) { sessionController.startFreediveWorkout() } } else {"),
                      "재개한 프리다이브 세션의 워크아웃 시작이 회수를 길게 기다리지 않는다")
        XCTAssertEqual(mainCode.components(separatedBy: "startFreediveWorkout()").count - 1, 1)
    }

    // 회수를 기다리는 동안에도 수심은 흐른다 — 리더는 시리즈를 열기 전에 보장되고, 회수·게이트·감싸기 어디에도 수심 상태가 없다.
    func testDepthNeverWaitsForTheWorkoutRecovery() throws {
        let src = try sensor()
        let start = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        let readers = try index(of: "ensureHealthKitReadersStarted()", in: start, "리더 보장")
        let join = try index(of: "if isWorkoutActive {", in: start, "활성 합류")
        let open = try index(of: "openWorkoutSeries(reason: \"start\")", in: start, "시리즈 열기")
        XCTAssertLessThan(readers, join, "HealthKit 수심 리더가 워크아웃 상태에 따라 시작된다")
        XCTAssertLessThan(readers, open)
        for signature in ["private func recoverLingeringWorkoutThenStart() {",
                          "private func scheduleWorkoutRecoveryTimeout(generation: Int, after delay: TimeInterval, waited: TimeInterval, restoring: Bool) {",
                          "private func startDeferredWorkoutAttempt(generation: Int, attempt: Int) {",
                          "func restoringPersistedSession(_ restoring: Bool, _ body: () -> Void) {"] {
            let b = try body(of: signature, in: src)
            for forbidden in ["rawDepth", "depthAvailability", "stopHKDepth", "depthQuery", "setDiveActive", "hkPump", "cmDepth"] {
                XCTAssertFalse(b.contains(forbidden), "\(signature)가 \(forbidden)을 건드린다 — 수심이 워크아웃 회수를 기다린다")
            }
        }
    }

    /// v2.1.3 (델타 리뷰): 워치독은 물 접촉 증거로 예산을 고르고(budgetCount), 판정에 그 횟수를 넘기고, 같은 쪽을 올린다.
    ///   갑판 예산은 새 다이브 분기 한 곳에서만 리셋한다.
    func testWatchdogChargesDeckReArmsToTheDeckBudget() throws {
        let src = try sensor()
        let code = compact(src)
        let decide = try index(of: "let writerDecision = WorkoutWriterWatchdog.decide(.init(", in: code, "워치독 판정")
        let pick = try index(of: "let reArmBudgetUsed = WorkoutWriterWatchdog.budgetCount(waterContactThisDive: wetThisDive, wetReArmCount: self.workoutReArmCount, dryReArmCount: self.workoutDryReArmCount)", in: code, "예산 선택")
        let wet = try index(of: "let wetThisDive = self.waterContactObservedThisDive", in: code, "물 접촉 증거 읽기")
        XCTAssertLessThan(wet, pick)
        XCTAssertLessThan(pick, decide, "판정 뒤에 예산을 고른다")
        XCTAssertTrue(code.contains("reArmCount: reArmBudgetUsed, maxReArm: self.maxWorkoutReArm,"),
                      "워치독 판정이 고른 예산이 아니라 다른 횟수를 본다 — 갑판 재무장이 수중 예산을 다시 쓴다")
        let gate = try index(of: "if writerDecision == .reArm {", in: code, "재무장 게이트")
        let teardown = try index(of: "let rearmGeneration = self.workoutLedger.invalidate()", in: code, "해체")
        XCTAssertNotNil(code.range(of: "if wetThisDive { self.workoutReArmCount += 1 } else { self.workoutDryReArmCount += 1 }",
                                   range: gate..<teardown),
                        "재무장이 고른 예산 쪽을 올리지 않는다")
        let start = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        XCTAssertTrue(start.contains("workoutDryReArmCount = 0"), "새 다이브에서 갑판 예산을 리셋하지 않는다")
        XCTAssertEqual(code.components(separatedBy: "workoutDryReArmCount = 0").count - 1, 2,
                       "갑판 예산의 선언·리셋이 한 곳씩이 아니다")
    }

    // MARK: - compact() 자체

    func testCompactStripsTrailingCommentsButKeepsStrings() {
        XCTAssertEqual(compact("let a = ObjectIdentifier(x) // let a = ObjectIdentifier(session)"), "let a = ObjectIdentifier(x)",
                       "꼬리 주석이 남는다 — 주석에 옛 문장을 남긴 뮤턴트가 contains 계약을 통과한다")
        XCTAssertEqual(compact("    // 줄 전체 주석\nlet b = 1"), "let b = 1")
        XCTAssertEqual(compact("let u = \"https://example.com\" // c"), "let u = \"https://example.com\"",
                       "문자열 안의 //를 주석으로 지웠다")
        XCTAssertEqual(compact("log(\"a \\\"q\\\" // not\") // yes"), "log(\"a \\\"q\\\" // not\")",
                       "이스케이프된 따옴표 뒤의 문자열을 밖으로 읽었다")
        XCTAssertEqual(compact("f(\"\\(x ? \"1\" : \"0\")\") // tail"), "f(\"\\(x ? \"1\" : \"0\")\")")
    }

    func testScannedSourcesHaveNoBlockComments() throws {
        for name in ["DiveSensorManager.swift", "WorkoutStartupLedger.swift", "DiveMainView.swift", "WorkoutRetrySchedule.swift",
                     "DeepSourceWarning.swift"] {
            let src = try source(name)
            XCTAssertFalse(src.contains("/*"), "\(name)에 블록 주석이 생겼다 — compact()가 줄 주석만 지우므로 계약이 주석을 코드로 읽을 수 있다")
        }
    }
}
