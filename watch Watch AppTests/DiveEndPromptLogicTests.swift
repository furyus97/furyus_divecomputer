//
//  DiveEndPromptLogicTests.swift
//  watch Watch AppTests
//
//  P1 재검증: 종료 확인창 상태 전이(source×resolution) 단위 테스트.
//
//  v2.0.1 (오너 결정 2026-09-13 자동 종료): 출수 확인창(.waterExit)과 promoteOnWaterExit가 삭제됐다.
//   출수는 이제 확인창이 아니라 ScubaSurfaceEndPolicy가 판정한다((A) 워터락 해제 / (B) 물 밖 2분).
//   그래서 승격 테스트 둘(testWaterExitPromotesEveryOpenSource, testPromotionRestartsCountdownOnlyForManual)과
//   waterExit 해제 테스트 둘(testWaterExitWindowNotDismissedByStuckDepth, testWaterExitWindowDismissedOnResubmersionEvidence)은
//   대상 함수·출처가 없어져 지웠다. 그 의도 — '고착 수심이 증거 기반 종료를 취소하면 안 된다', '재입수는 종료를
//   멈춘다' — 는 ScubaSurfaceEndPolicyTests의 testOutOfWaterEndNeedsFreshEvidenceShallowDepthAndFullCredit,
//   testSplashPausesButDoesNotReset, testSustainedSubmersionFiveSecondsResets로 옮겨 갔다.
//   남은 출처(manual/surfacing/stuckShallow/legacyDoubleTap)의 계약은 값 하나 바꾸지 않았다.
//

import XCTest
@testable import watch_Watch_App

final class DiveEndPromptLogicTests: XCTestCase {

    // MARK: - 카운트다운 진행

    func testCountdownRunsForAllButManual() {
        XCTAssertFalse(DiveEndPromptLogic.countdownRuns(source: .manual))
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): .waterExit 줄 삭제 — 출처 자체가 없어졌다.
        XCTAssertTrue(DiveEndPromptLogic.countdownRuns(source: .surfacing))
        XCTAssertTrue(DiveEndPromptLogic.countdownRuns(source: .stuckShallow))
        XCTAssertTrue(DiveEndPromptLogic.countdownRuns(source: .legacyDoubleTap))
    }

    // MARK: - 해제(dismiss) 판정

    func testManualWindowNeverDismissedByDepth() {
        XCTAssertFalse(DiveEndPromptLogic.shouldDismiss(
            source: .manual, currentDepth: 18.5, reDescentDepth: 1.2,
            waterEvidence: .submerged, stuckCounterResolved: true))
    }

    func testSurfacingWindowDismissedByReDescent() {
        XCTAssertTrue(DiveEndPromptLogic.shouldDismiss(
            source: .surfacing, currentDepth: 2.0, reDescentDepth: 1.2,
            waterEvidence: .unknown, stuckCounterResolved: false))
        XCTAssertFalse(DiveEndPromptLogic.shouldDismiss(
            source: .surfacing, currentDepth: 0.5, reDescentDepth: 1.2,
            waterEvidence: .unknown, stuckCounterResolved: false))
    }

    func testStuckShallowDismissedOnlyByCounterResolution() {
        XCTAssertTrue(DiveEndPromptLogic.shouldDismiss(
            source: .stuckShallow, currentDepth: 3.0, reDescentDepth: 1.2,
            waterEvidence: .unknown, stuckCounterResolved: true))
        XCTAssertFalse(DiveEndPromptLogic.shouldDismiss(
            source: .stuckShallow, currentDepth: 3.0, reDescentDepth: 1.2,
            waterEvidence: .unknown, stuckCounterResolved: false))
    }

    // MARK: - 종료 사유 매핑 (자동 만료 ≠ 사용자 확정)

    func testUserConfirmedReasonsPreserveSource() {
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .manual, resolution: .userConfirmed), .manualConfirm)
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): .waterExit → .promptWaterExit 줄 삭제 — 출처·사유 모두 없어졌다.
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .surfacing, resolution: .userConfirmed), .promptSurfacing)
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .stuckShallow, resolution: .userConfirmed), .promptStuckShallow)
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .legacyDoubleTap, resolution: .userConfirmed), .manualConfirm)
    }

    func testCountdownExpiryNeverRecordsUserConfirmed() {
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 루프에서 .waterExit, 단언에서 .promptWaterExit를 뺐다(삭제된 값).
        for src in [DiveEndPromptSource.surfacing, .stuckShallow, .legacyDoubleTap] {
            let reason = DiveEndPromptLogic.endReason(source: src, resolution: .countdownExpired)
            XCTAssertNotEqual(reason, .manualConfirm, "\(src) 만료가 사용자 확정으로 기록되면 안 됨")
            XCTAssertNotEqual(reason, .promptSurfacing)
            XCTAssertNotEqual(reason, .promptStuckShallow)
        }
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .stuckShallow, resolution: .countdownExpired), .stuckShallow)
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .surfacing, resolution: .countdownExpired), .promptExpiredSurfacing)
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 같은 계약(레거시 계열 만료 = 자동 만료 사유)을 남은 출처로 재고정.
        //   promptExpiredWaterExit는 promptExpiredDoubleTap으로 이름이 바뀌었고, 이제 레거시 더블탭 창의 만료를 뜻한다.
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .legacyDoubleTap, resolution: .countdownExpired), .promptExpiredDoubleTap)
    }
}
