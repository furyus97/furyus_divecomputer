//
//  PostDivePersistenceTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 로그 저장 전에 '복구 불가 상태'를 영속하면 안 된다.
//
//  DiveSessionController.finalizeSessionPersistence의 계약은 명시적이다:
//    "반드시 로그 저장/전송 후에 호출 — 저장 '전' 크래시면 state=diving 유지가 옳다
//     (복구 경로가 다이브를 finalize해 로그를 보존)."
//
//  그런데 handlePhaseTransition이 그 계약을 깨고 있었다. FSM이 (surfacing → postDive)를 내면
//  즉시 `diveSession.state = "postDive"`를 쓰는데, 실제 로그 저장과 비행금지 계산은 endDive 안의
//  **비동기** finalize(HK stopDiveWorkout 콜백 또는 10초 폴백)에서야 실행된다.
//
//  "postDive"는 저장소 어디에서도 읽지 않는 상태다 — restoreFromPersistence의 switch도,
//  WatchRootView.hasRecoverableDiveSession도 "diving"/"surfacing"만 인정한다. 그래서 그 창에서
//  프로세스가 죽으면 다이브 로그·아이폰 전송본·감압 다이브의 24h 비행금지가 **영구히 사라졌다**.
//  (다이브 종료 시점은 배터리 5% CRITICAL이 이미 떠 있기 쉽고, surfacing 센서유실 fast-path는
//   출수 ~30초 뒤 종료 확인창이 아직 열려 있을 때 발화한다.)
//  v2.0.1 (오너 결정 2026-09-13 자동 종료): 주석만 갱신 — 당시의 .waterExit 출수 확인창은 삭제됐다.
//   (A) 워터락 해제 / (B) 물 밖 2분 자동 종료도 같은 endDive → 비동기 finalize를 거치므로 P1–P5 계약은 그대로다.
//
//  watchOS 주의: @MainActor 컨트롤러를 할당하는 메서드는 async여야 한다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class PostDivePersistenceTests: XCTestCase {

    private let stateKey = "diveSession.state"
    private let startTimeKey = "diveSession.startTime"
    private let lastDepthKey = "diveSession.lastDepth"
    private let waterLockKey = "diveSession.waterLockActive"

    private func clear() {
        let d = UserDefaults.standard
        [stateKey, startTimeKey, lastDepthKey, waterLockKey].forEach { d.removeObject(forKey: $0) }
    }
    override func setUp() async throws { try await super.setUp(); clear() }
    override func tearDown() async throws { clear(); try await super.tearDown() }

    private var state: String { UserDefaults.standard.string(forKey: stateKey) ?? "(없음)" }

    // MARK: - P1. postDive 전이는 영속 상태를 덮어쓰지 않는다

    func testP1_postDiveTransitionDoesNotOverwriteTheRecoverableState() async {
        let sc = DiveSessionController()
        UserDefaults.standard.set("surfacing", forKey: stateKey)

        sc.handlePhaseTransition(from: .surfacing, to: .postDive)

        XCTAssertEqual(state, "surfacing",
            "postDive 전이가 영속 상태를 '\(state)'로 덮어썼다 — 로그 저장은 아직 비동기 finalize에 있고, "
            + "이 상태는 어떤 복구 경로도 인정하지 않는다. 그 창에서 죽으면 다이브가 통째로 사라진다.")
    }

    /// P2. diving 전이는 종전대로 영속되어야 한다(수정이 과하지 않았는지).
    func testP2_otherTransitionsStillPersist() async {
        let sc = DiveSessionController()
        UserDefaults.standard.set("idle", forKey: stateKey)
        sc.handlePhaseTransition(from: .idle, to: .diving)
        XCTAssertEqual(state, "diving", "diving 전이 영속이 함께 사라졌다")
        sc.handlePhaseTransition(from: .diving, to: .surfacing)
        XCTAssertEqual(state, "surfacing", "surfacing 전이 영속이 함께 사라졌다")
    }

    // MARK: - P3. 남겨둔 상태가 실제로 복구 경로를 탄다

    func testP3_theRetainedStateActuallyEntersRecovery() async {
        let d = UserDefaults.standard
        d.set("surfacing", forKey: stateKey)
        d.set(Date().timeIntervalSince1970 - 60, forKey: startTimeKey)   // stale(12h) 아님
        d.set(2.0, forKey: lastDepthKey)

        let sc = DiveSessionController()
        sc.restoreFromPersistence(enteringFreedive: false)

        XCTAssertTrue(sc.pendingUnderwaterRecovery,
            "'surfacing'이 남아 있는데 복구 경로로 들어가지 않았다 — P1이 상태를 보존하는 의미가 없어진다")
    }

    /// P4. 반대편 — "postDive"가 남으면 복구되지 않는다는 사실 자체를 고정한다.
    ///     (이 단언이 깨지면 P1의 근거가 바뀐 것이므로 함께 재검토해야 한다.)
    func testP4_postDiveWouldNotBeRecoverable() async {
        let d = UserDefaults.standard
        d.set("postDive", forKey: stateKey)
        d.set(Date().timeIntervalSince1970 - 60, forKey: startTimeKey)
        d.set(2.0, forKey: lastDepthKey)

        let sc = DiveSessionController()
        sc.restoreFromPersistence(enteringFreedive: false)

        XCTAssertFalse(sc.pendingUnderwaterRecovery,
            "'postDive'가 복구 후보가 되도록 바뀌었다 — 그렇다면 P1 대신 그쪽을 정식 경로로 삼는 편이 나을 수 있다")
        XCTAssertEqual(state, "idle", "postDive는 default 분기에서 idle로 소거된다는 전제가 바뀌었다")
    }

    /// P5. 저장 뒤 마감은 여전히 idle이어야 한다(상태가 잔존하지 않음).
    func testP5_finalizeStillClearsToIdle() async {
        let sc = DiveSessionController()
        UserDefaults.standard.set("surfacing", forKey: stateKey)
        sc.finalizeSessionPersistence()
        XCTAssertEqual(state, "idle", "저장 후 마감이 idle로 가지 않으면 다음 실행이 유령 복구를 시도한다")
    }
}
