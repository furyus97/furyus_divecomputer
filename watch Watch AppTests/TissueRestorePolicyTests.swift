//
//  TissueRestorePolicyTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 앱 재시작 시 조직 복원 판정의 특성화 테스트.
//
//  이 판정은 restorePersistedDiveState() 안에 인라인으로 있어 테스트가 0개였다.
//  잘못되면 조용하고 위험하다 — 크레딧 과다는 다음 다이빙 NDL 과대, 수중 재부팅에 크레딧을
//  주면 비행금지 시간 과소 청구. 둘 다 '비보수' 방향이라 여기서 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class TissueRestorePolicyTests: XCTestCase {

    private typealias Policy = TissueRestorePolicy

    // MARK: - T1: 수중 재부팅 후보에는 절대 배출 크레딧을 주지 않는다

    func testUnderwaterRebootNeverGetsOffGasCredit() {
        // 경과 시간이 얼마든(1초든 47시간이든) 크레딧 금지 — 실제로는 수중일 수 있다.
        for elapsed: TimeInterval in [0, 1, 60, 3600, 47 * 3600] {
            XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: true, elapsedSeconds: elapsed),
                           .useSavedRaw(reason: .possibleUnderwaterReboot),
                           "elapsed \(elapsed)s에서 수중 재부팅 후보에 크레딧이 부여됐다")
        }
    }

    func testUnderwaterRebootBeatsFullEquilibrium() {
        // 48시간이 넘어도 수중 재부팅 후보면 평형으로 밀어버리지 않는다.
        // (평형은 조직을 비우는 것이라 크레딧을 최대로 주는 것과 같다.)
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: true, elapsedSeconds: 72 * 3600),
                       .useSavedRaw(reason: .possibleUnderwaterReboot))
    }

    // MARK: - T2: 유효 구간은 해석적 배출

    func testValidElapsedAppliesOffGassingInMinutes() {
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false, elapsedSeconds: 5400),
                       .applySurfaceOffGassing(minutes: 90))
    }

    func testJustUnderFortyEightHoursStillOffGasses() {
        let justUnder: TimeInterval = 48 * 3600 - 1
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false, elapsedSeconds: justUnder),
                       .applySurfaceOffGassing(minutes: justUnder / 60.0))
    }

    // MARK: - T3: 48시간 경계

    func testExactlyFortyEightHoursIsEquilibrium() {
        // 경계 규약: 48h '이상'이 평형. 경계가 반대로 뒤집히면 잔류 질소가 남아 보수 방향이지만,
        // 종전 동작과 달라지므로 여기서 못박는다.
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false,
                                     elapsedSeconds: Policy.fullEquilibriumSeconds),
                       .surfaceEquilibrium)
    }

    func testWellBeyondFortyEightHoursIsEquilibrium() {
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false, elapsedSeconds: 30 * 24 * 3600),
                       .surfaceEquilibrium)
    }

    // MARK: - T4: 신뢰할 수 없는 경과 시간은 보수적 폴백

    func testZeroElapsedUsesSavedRaw() {
        // 타임스탬프가 없으면 호출부가 0을 넘긴다 — 크레딧 없이 저장값 그대로.
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false, elapsedSeconds: 0),
                       .useSavedRaw(reason: .untrustedElapsed))
    }

    func testNegativeElapsedUsesSavedRaw() {
        // 시계 역행(사용자 시간 변경·DST)에서 음수가 나올 수 있다 — 크레딧을 주면 안 된다.
        XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: false, elapsedSeconds: -3600),
                       .useSavedRaw(reason: .untrustedElapsed))
    }

    // MARK: - 리팩터 등가성: 종전 인라인 분기와 전수 비교

    func testMatchesLegacyInlineBranchesExhaustively() {
        /// 리팩터 이전 restorePersistedDiveState()의 원문 분기.
        func legacy(_ mayResume: Bool, _ elapsed: TimeInterval) -> Policy.Action {
            if mayResume { return .useSavedRaw(reason: .possibleUnderwaterReboot) }
            if elapsed > 0 && elapsed < 48 * 3600 { return .applySurfaceOffGassing(minutes: elapsed / 60.0) }
            if elapsed >= 48 * 3600 { return .surfaceEquilibrium }
            return .useSavedRaw(reason: .untrustedElapsed)
        }
        let elapsedCases: [TimeInterval] = [
            -86_400, -1, 0, 0.5, 1, 59, 60, 3600, 24 * 3600,
            48 * 3600 - 1, 48 * 3600, 48 * 3600 + 1, 240 * 3600
        ]
        for mayResume in [true, false] {
            for e in elapsedCases {
                XCTAssertEqual(Policy.decide(mayResumeUnderwaterDive: mayResume, elapsedSeconds: e),
                               legacy(mayResume, e),
                               "mayResume=\(mayResume) elapsed=\(e)")
            }
        }
    }
}
