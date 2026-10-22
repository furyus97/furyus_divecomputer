//
//  DiveCountdownLogicTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09 구조 정리): tick1s()의 카운트다운 판정을 처음으로 테스트한다.
//    이전에는 이 로직이 1,131줄짜리 tick1s 안에 있어 단위 테스트로 도달할 수 없었고,
//    다른 테스트들은 "mirrors DiveMainView.tick1s"라 적고 로직을 손으로 복제했다.
//    복제본은 조용히 갈라진다 — 그래서 판정을 순수 함수로 뽑아 여기서 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class DiveCountdownLogicTests: XCTestCase {

    func testInactiveDeadlineDoesNothing() {
        // 종료 시각이 0(=비활성)이면 잔여 0이고, 이미 정리된 상태이므로 지울 것도 없다.
        let r = DiveCountdownLogic.tick(deadlineEpoch: 0, now: 1_000_000)
        XCTAssertEqual(r, .init(remainingSeconds: 0, shouldClearDeadline: false, didExpire: false))
    }

    func testCountsDownWholeSeconds() {
        // 90.7초 남았으면 90초로 내림 표시(올림하면 0:00에서 1초 더 붙잡는다).
        let r = DiveCountdownLogic.tick(deadlineEpoch: 1_000_090.7, now: 1_000_000)
        XCTAssertEqual(r.remainingSeconds, 90)
        XCTAssertFalse(r.shouldClearDeadline)
        XCTAssertFalse(r.didExpire)
    }

    func testExactlyZeroIsExpiry() {
        // 경계 규약: 잔여가 정확히 0이면 만료로 본다(표시가 0에 닿는 순간 해제).
        let r = DiveCountdownLogic.tick(deadlineEpoch: 1_000_000, now: 1_000_000)
        XCTAssertEqual(r, .init(remainingSeconds: 0, shouldClearDeadline: true, didExpire: true))
    }

    func testPastDeadlineExpiresAndClears() {
        // 이미 지난 종료 시각 — 음수 잔여가 표시로 새어나가면 안 된다.
        let r = DiveCountdownLogic.tick(deadlineEpoch: 1_000_000, now: 1_003_600)
        XCTAssertEqual(r.remainingSeconds, 0, "만료 후 음수 잔여가 표시되면 안 된다")
        XCTAssertTrue(r.shouldClearDeadline)
        XCTAssertTrue(r.didExpire)
    }

    func testSubSecondRemainingStillCountsAsRunning() {
        // 0.4초 남음 — 아직 만료가 아니므로 지우면 안 된다(조기 해제 방지).
        let r = DiveCountdownLogic.tick(deadlineEpoch: 1_000_000.4, now: 1_000_000)
        XCTAssertEqual(r.remainingSeconds, 0)
        XCTAssertFalse(r.shouldClearDeadline, "0.4초 남았는데 종료 시각을 지우면 조기 해제다")
        XCTAssertFalse(r.didExpire)
    }

    func testNoFlyLongRangeIsNotTruncated() {
        // 비행금지는 최대 24시간 — Int 변환에서 잘리지 않아야 한다.
        let r = DiveCountdownLogic.tick(deadlineEpoch: 1_000_000 + 24 * 3600, now: 1_000_000)
        XCTAssertEqual(r.remainingSeconds, 86_400)
    }
}
