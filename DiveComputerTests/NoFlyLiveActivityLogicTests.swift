//
//  NoFlyLiveActivityLogicTests.swift
//  DiveComputerTests
//

import XCTest
@testable import DiveComputer

final class NoFlyLiveActivityLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testPositiveFractionalSecondRoundsUpInsteadOfExpiringEarly() {
        let end = now.addingTimeInterval(0.25)
        XCTAssertEqual(NoFlyLiveActivityManager.displayRemainingSeconds(until: end, now: now), 1)
    }

    func testWholeAndFractionalSecondsRoundUpConservatively() {
        XCTAssertEqual(
            NoFlyLiveActivityManager.displayRemainingSeconds(
                until: now.addingTimeInterval(60.01),
                now: now
            ),
            61
        )
    }

    func testExactOrPastEndDateIsExpired() {
        XCTAssertNil(NoFlyLiveActivityManager.displayRemainingSeconds(until: now, now: now))
        XCTAssertNil(
            NoFlyLiveActivityManager.displayRemainingSeconds(
                until: now.addingTimeInterval(-0.01),
                now: now
            )
        )
    }
}
