//
//  RuntimeSessionRelockTests.swift
//  watch Watch AppTests
//
//  v2.1.2 (2026-09-26, 오너 실기기 보고 — 2.1.1 판매 빌드):
//   1. Ready에서 크라운을 길게 눌러 해제해도 다시 잠긴다.
//   2. 다이빙 화면에서도 길게 눌러도 바로 풀리지 않는다.
//   3. 다이빙 화면에 들어가면 '워크아웃 시작 실패 — 백업 컴퓨터' 알림이 잠깐 떴다 사라진다.
//
//  1·2의 원인: 언더워터 런타임 세션의 시작은 워터락을 자동으로 켠다(Apple 'Accessing submersion data').
//  착용자의 해제가 세션을 끝내면 앱이 종료 알림 경로와 매초 ensure 경로에서 곧바로 재시작해 잠금을 되돌렸다.
//  3의 원인(추정 — 기기 로그 없음): 끝나지 못한 다이브가 앱 종료로 끝나며 시스템에 남은 워크아웃이 새 워크아웃 시작을 막았다.
//
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만).
//

import XCTest
@testable import watch_Watch_App

final class RuntimeSessionRelockTests: XCTestCase {

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    /// 주석(줄 끝 주석 포함)을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        SourceContractText.compact(s)
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 순수 판정

    func testWearerReleaseLatchTable() {
        typealias P = RuntimeSessionStartPolicy
        XCTAssertTrue(P.wearerReleaseLatch(previousOSLocked: true, osLocked: false, released: false),
                      "잠김→풀림 엣지를 해제로 보지 않는다 — 세션이 재시작돼 워터락이 다시 걸린다")
        XCTAssertFalse(P.wearerReleaseLatch(previousOSLocked: nil, osLocked: false, released: false),
                       "관측 전의 '풀림'을 해제로 봤다 — 한 번도 잠긴 적 없는 상태의 세션 시작이 막힌다")
        XCTAssertTrue(P.wearerReleaseLatch(previousOSLocked: false, osLocked: false, released: true),
                      "해제 래치가 다음 관측에서 저절로 풀렸다 — 매초 ensure가 5초 뒤 잠금을 되돌린다")
        XCTAssertFalse(P.wearerReleaseLatch(previousOSLocked: false, osLocked: true, released: true),
                       "다시 잠겼는데 해제 래치가 남았다 — 물속 재잠금 뒤에도 세션이 돌아오지 않는다")
        XCTAssertFalse(P.wearerReleaseLatch(previousOSLocked: true, osLocked: true, released: false))
    }

    func testMayStartTable() {
        typealias P = RuntimeSessionStartPolicy
        XCTAssertTrue(P.mayStart(wearerReleasedLock: false, diverUnderwater: false), "해제가 없는데 시작을 막았다")
        XCTAssertFalse(P.mayStart(wearerReleasedLock: true, diverUnderwater: false),
                       "수면에서 착용자가 푼 잠금을 세션 재시작이 되돌린다 — Ready·수면 종료가 막힌다")
        XCTAssertTrue(P.mayStart(wearerReleasedLock: true, diverUnderwater: true), "물속에서는 재잠금이 맞다")
    }

    func testDiverUnderwaterTable() {
        func u(_ scuba: Bool, _ ready: Bool, _ depth: Double, held: Bool = false, fd: Bool = false) -> Bool {
            RuntimeSessionStartPolicy.diverUnderwater(scubaDiving: scuba, readyMode: ready, calcDepth: depth,
                                                      readyHeldInWater: held, freediveSubmerged: fd,
                                                      reDescentDepth: DiveThresholds.reDescentDepth)
        }
        XCTAssertTrue(u(true, false, 5.0), "다이빙 중 5 m가 물속이 아니다")
        XCTAssertFalse(u(true, false, 0.4), "수면(0.4 m)의 다이빙을 물속으로 봤다 — 수면 해제가 되돌려진다")
        XCTAssertFalse(u(true, false, 1.2), "1.2 m는 재하강 경계 — 수면 쪽이다")
        XCTAssertTrue(u(true, false, .nan), "NaN 수심은 깊은 쪽이어야 한다")
        XCTAssertTrue(u(false, true, 0.2, held: true), "물속 마운트 Ready가 물 접촉 중인데 재잠금을 막았다")
        XCTAssertFalse(u(false, true, 0.2), "사용자가 켠 수면 Ready의 해제가 되돌려진다 — 오너 보고 1번")
        XCTAssertTrue(u(false, true, 3.0), "자동 시작 직전(3 m)의 Ready가 물속이 아니다")
        XCTAssertTrue(u(false, false, 0, fd: true), "프리다이브 잠수 중이 물속이 아니다")
        XCTAssertFalse(u(false, false, 12.0), "hold·복구 대기(다이브·Ready·프리다이브 아님)를 물속으로 봤다 — 수심을 모른다")
    }

    func testLingeringWorkoutPolicy() {
        typealias L = LingeringWorkoutPolicy
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertEqual(L.decide(startDate: now.addingTimeInterval(-3600), now: now), .adopt, "1시간 전 워크아웃(같은 다이브의 복구)을 버렸다")
        XCTAssertEqual(L.decide(startDate: now.addingTimeInterval(-4 * 3600), now: now), .endThenStart,
                       "4시간 전 워크아웃을 이어 썼다 — 건강 기록이 몇 시간짜리 하나로 뭉친다")
        XCTAssertEqual(L.decide(startDate: nil, now: now), .endThenStart)
        XCTAssertEqual(L.decide(startDate: now.addingTimeInterval(60), now: now), .endThenStart, "미래 시각은 믿지 않는다")
        XCTAssertTrue(L.appDelegateShouldEnd(persistedDiveState: "idle", freediveSessionActive: false))
        XCTAssertTrue(L.appDelegateShouldEnd(persistedDiveState: nil, freediveSessionActive: false))
        XCTAssertFalse(L.appDelegateShouldEnd(persistedDiveState: "diving", freediveSessionActive: false),
                       "진행 중 다이브의 워크아웃을 앱 시작에서 끝냈다 — 수중 재부팅 복구가 6 m 아래 수심을 잃는다")
        XCTAssertFalse(L.appDelegateShouldEnd(persistedDiveState: "surfacing", freediveSessionActive: false))
        XCTAssertFalse(L.appDelegateShouldEnd(persistedDiveState: "idle", freediveSessionActive: true),
                       "프리다이브 세션의 워크아웃을 끝냈다")
    }

    // MARK: - 배선

    func testEveryRuntimeSessionStartPassesTheGate() throws {
        let main = try source("DiveMainView.swift")
        let start = compact(try body(of: "private func startExtendedRuntimeSession() {", in: main))
        XCTAssertTrue(start.hasPrefix("guard runtimeSessionMayStart else {"),
                      "세션 시작 함수의 첫 문장이 게이트가 아니다 — 종료 알림·매초 ensure 경로가 해제를 되돌린다")
        let code = compact(main)
        XCTAssertEqual(code.components(separatedBy: "session.start()").count - 1, 1,
                       "게이트를 거치지 않는 두 번째 세션 시작 지점이 생겼다")
        XCTAssertTrue(code.contains("private var runtimeSessionMayStart: Bool { RuntimeSessionStartPolicy.mayStart( wearerReleasedLock: vm.waterLockReleasedByWearer, diverUnderwater: RuntimeSessionStartPolicy.diverUnderwater( scubaDiving: isDiving, readyMode: isReadyMode, calcDepth: calcDepth, readyHeldInWater: readyHeldInWater, freediveSubmerged: freediveSessionActive && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive), reDescentDepth: DiveThresholds.reDescentDepth)) }"),
                      "게이트 입력이 해제 래치·Kalman 수심·물속 Ready·프리다이브 잠수가 아니다")
    }

    func testTickAndExpiryFeedTheLatchBeforeRestart() throws {
        let code = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(code.contains("osWaterLockActive = WKInterfaceDevice.current().isWaterLockEnabled noteOSWaterLockForRuntimeGate(osWaterLockActive)"),
                      "틱이 OS 워터락 관측을 해제 래치에 넣지 않는다")
        let expiry = try XCTUnwrap(code.range(of: ".onReceive(NotificationCenter.default.publisher(for: .ExtendedRuntimeSessionExpiring)) { _ in"))
        let tail = String(code[expiry.upperBound...].prefix(2400))
        let note = try XCTUnwrap(tail.range(of: "noteOSWaterLockForRuntimeGate(WKInterfaceDevice.current().isWaterLockEnabled)"),
                                 "종료 알림이 그 순간의 OS 워터락을 래치에 넣지 않는다 — 해제가 틱보다 먼저 되돌려진다")
        let gate = try XCTUnwrap(tail.range(of: "guard runtimeSessionMayStart else {"), "종료 알림 경로에 게이트가 없다")
        let restart = try XCTUnwrap(tail.range(of: "startExtendedRuntimeSession()"))
        XCTAssertLessThan(note.lowerBound, gate.lowerBound)
        XCTAssertLessThan(gate.lowerBound, restart.lowerBound, "재시작 예산을 쓰기 전에 게이트를 봐야 한다")
    }

    func testLatchIsResetAtEveryContextBoundary() throws {
        let main = try source("DiveMainView.swift")
        for sig in ["private func enterReadyMode() {",
                    "private func endReadyMode(cause: UnderwaterAutoMount.ReadyEndCause) {",
                    "private func performDiveStartInitialization() {",
                    "private func endDive(reason: DiveEndReason) {",
                    "private func endFreediveSession() {"] {
            let b = try body(of: sig, in: main)
            XCTAssertTrue(compact(b).contains("resetRuntimeGateLatch()"), "\(sig)가 해제 래치를 비우지 않는다 — 지난 해제가 새 세션을 막는다")
        }
        let code = compact(main)
        XCTAssertTrue(code.contains("resetRuntimeGateLatch() startExtendedRuntimeSession()"),
                      "프리다이브 세션 시작이 래치를 비우고 세션을 시작하지 않는다")
    }

    // 남은 워크아웃의 회수는 남은 세션이 생길 수 있을 때만(이 프로세스의 첫 시작, 직전 실패가 HKError 8) 먼저 한다 —
    // 그 밖에는 세션을 곧바로 만들어 다이브 시작의 워터락 요청보다 앞서게 한다(WorkoutRecoveryGate, WorkoutRetryScheduleTests).
    func testLingeringWorkoutIsRecoveredBeforeANewOne() throws {
        let sensor = try source("DiveSensorManager.swift")
        let start = compact(try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: sensor))
        XCTAssertTrue(start.contains("openWorkoutSeries(reason: \"start\")"), "다이브 시작이 회수 게이트를 거쳐 시리즈를 열지 않는다")
        XCTAssertFalse(start.contains("recoverLingeringWorkoutThenStart()"), "다이브 시작이 회수를 무조건 먼저 한다 — 세션 생성이 워터락 요청 뒤로 밀린다")
        let open = compact(try body(of: "private func openWorkoutSeries(reason: String) {", in: sensor))
        XCTAssertTrue(open.contains("let recoverFirst = WorkoutRecoveryGate.recoversFirst(checkedThisProcess: workoutRecoveryCheckedThisProcess, lastFailure: lastWorkoutFailure)"))
        XCTAssertTrue(open.contains("if recoverFirst { recoverLingeringWorkoutThenStart() } else { beginWorkoutStartup() }"),
                      "남은 세션이 있을 수 있는데 회수하지 않거나, 없을 텐데 회수를 기다린다")
        let recover = compact(try body(of: "private func recoverLingeringWorkoutThenStart() {", in: sensor))
        XCTAssertTrue(recover.contains("let timeout = WorkoutRecoveryGate.timeout(restoringPersistedSession: restoring, systemReportedLingeringWorkout: Self.systemReportedLingeringWorkout)")
                      && recover.contains("scheduleWorkoutRecoveryTimeout(generation: generation, after: timeout, waited: timeout, restoring: restoring)"),
                      "회수가 응답하지 않으면 워크아웃이 영영 시작되지 않는다")
        let schedule = compact(try body(of: "private func scheduleWorkoutRecoveryTimeout(generation: Int, after delay: TimeInterval, waited: TimeInterval, restoring: Bool) {", in: sensor))
        XCTAssertTrue(schedule.hasPrefix("DispatchQueue.main.asyncAfter(deadline: .now() + delay)")
                      && schedule.contains("self.startDeferredWorkoutAttempt(generation: generation, attempt: 1)"),
                      "회수 타임아웃이 시도 1을 열지 않는다")
        XCTAssertTrue(recover.contains("healthStore.recoverActiveWorkoutSession"))
        XCTAssertTrue(recover.contains("LingeringWorkoutPolicy.decide(startDate: session.startDate, now: Date())"))
        let app = compact(try source("watchApp.swift"))
        XCTAssertTrue(app.contains("@WKApplicationDelegateAdaptor(DiveCoreAppDelegate.self)"), "앱 델리게이트가 연결돼 있지 않다")
        XCTAssertTrue(app.contains("func handleActiveWorkoutRecovery() {"))
        XCTAssertTrue(app.contains("persistedDiveState: defaults.string(forKey: \"diveSession.state\")"),
                      "영속 다이브 상태 키가 DiveSessionController의 stateKey와 다르다")
        XCTAssertTrue(app.contains("freediveSessionActive: defaults.bool(forKey: \"freediveSessionActive_v1\")"))
        XCTAssertTrue(compact(try source("DiveSessionController.swift")).contains("private let stateKey = \"diveSession.state\""))
    }
}
