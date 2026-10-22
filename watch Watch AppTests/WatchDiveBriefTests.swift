//
//  WatchDiveBriefTests.swift
//  watch Watch AppTests
//
//  Phase 5: DiveBrief 코덱 계약 v1 — 크로스 타깃 바이트 계약(secondsSince1970·CodingKeys) 검증.
//

import XCTest
@testable import watch_Watch_App

final class WatchDiveBriefTests: XCTestCase {

    private func makeBrief() -> DiveBrief {
        DiveBrief(briefID: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
                  targetDepth: 24.0, bottomTimeMin: 35, gasO2Percent: 32,
                  gfLow: 30, gfHigh: 85, site: "문섬",
                  createdAt: Date(timeIntervalSince1970: 1_780_000_000))
    }

    func testRoundTrip() {
        let brief = makeBrief()
        let data = brief.encoded()
        XCTAssertNotNil(data)
        let decoded = DiveBrief.decoded(from: data!)
        XCTAssertEqual(decoded, brief)
    }

    func testFutureVersionRejected() {
        var brief = makeBrief()
        brief.version = DiveBrief.currentVersion + 1
        let data = brief.encoded()!
        XCTAssertNil(DiveBrief.decoded(from: data), "미래 버전은 보수 원칙으로 거부해야 한다")
    }

    /// 워치 타깃과의 크로스 계약 고정 픽스처 — 필드명/전략이 바뀌면 이 테스트가 깨진다.
    func testDecodesStableWireFixture() {
        let json = """
        {"version":1,"briefID":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","targetDepth":24,\
        "bottomTimeMin":35,"gasO2Percent":32,"gfLow":30,"gfHigh":85,"site":"문섬",\
        "createdAt":1780000000}
        """
        let decoded = DiveBrief.decoded(from: Data(json.utf8))
        XCTAssertEqual(decoded, makeBrief())
    }

    func testFreshnessTTL() {
        var brief = makeBrief()
        let now = Date()
        brief = DiveBrief(briefID: brief.briefID, targetDepth: 24, bottomTimeMin: 35,
                          gasO2Percent: 32, gfLow: 30, gfHigh: 85, site: nil,
                          createdAt: now.addingTimeInterval(-23 * 3600))
        XCTAssertTrue(brief.isFresh(now: now))
        let stale = DiveBrief(briefID: brief.briefID, targetDepth: 24, bottomTimeMin: 35,
                              gasO2Percent: 32, gfLow: 30, gfHigh: 85, site: nil,
                              createdAt: now.addingTimeInterval(-25 * 3600))
        XCTAssertFalse(stale.isFresh(now: now))
    }

    func testGasLabel() {
        XCTAssertEqual(makeBrief().gasLabel, "EAN32")
        let air = DiveBrief(briefID: UUID(), targetDepth: 10, bottomTimeMin: 20,
                            gasO2Percent: 21, gfLow: 30, gfHigh: 85, site: nil, createdAt: Date())
        XCTAssertEqual(air.gasLabel, "AIR")
    }
}

// MARK: - P1 재검증: 수락 판정(tombstone·epoch·시간 창·dedup·역순)

extension WatchDiveBriefTests {

    private func brief(id: UUID = UUID(), createdAt: Date) -> DiveBrief {
        DiveBrief(briefID: id, targetDepth: 24, bottomTimeMin: 35, gasO2Percent: 32,
                  gfLow: 30, gfHigh: 85, site: nil, createdAt: createdAt)
    }

    /// live(sendMessage)+delayed(userInfo) 이중 전달 — 두 번째는 duplicateAck(상태 불변).
    func testLivePlusDelayedDuplicateAcksWithoutStateChange() {
        let now = Date()
        let b = brief(createdAt: now.addingTimeInterval(-60))
        XCTAssertEqual(DiveBriefAcceptance.evaluate(brief: b, existing: nil, clearedAt: nil, consumedIDs: [], now: now), .accept)
        XCTAssertEqual(DiveBriefAcceptance.evaluate(brief: b, existing: b, clearedAt: nil, consumedIDs: [], now: now), .duplicateAck)
    }

    /// 역순 도착 — 보유본보다 오래된 payload는 거부(ack 없음).
    func testOutOfOrderOlderRejected() {
        let now = Date()
        let newer = brief(createdAt: now.addingTimeInterval(-60))
        let older = brief(createdAt: now.addingTimeInterval(-600))
        let verdict = DiveBriefAcceptance.evaluate(brief: older, existing: newer, clearedAt: nil, consumedIDs: [], now: now)
        guard case .reject = verdict else { return XCTFail("역순 payload는 거부되어야 함: \(verdict)") }
    }

    /// consume(다이빙 시작) 후 지연 복제 재도착 — tombstone으로 거부.
    func testConsumedTombstoneRejectsDelayedDuplicate() {
        let now = Date()
        let b = brief(createdAt: now.addingTimeInterval(-120))
        let verdict = DiveBriefAcceptance.evaluate(brief: b, existing: nil, clearedAt: now.addingTimeInterval(-30),
                                                   consumedIDs: [b.briefID], now: now)
        guard case .reject = verdict else { return XCTFail("소비된 briefID 재수락 금지: \(verdict)") }
    }

    /// wipe/로그아웃 epoch — 정리 시각 이전 createdAt payload는 ID가 달라도 거부.
    func testClearedEpochRejectsPreClearPayloads() {
        let now = Date()
        let preClear = brief(createdAt: now.addingTimeInterval(-3600))
        let clearedAt = now.addingTimeInterval(-1800)   // wipe/로그아웃 시각
        let verdict = DiveBriefAcceptance.evaluate(brief: preClear, existing: nil, clearedAt: clearedAt,
                                                   consumedIDs: [], now: now)
        guard case .reject = verdict else { return XCTFail("정리 이전 payload 재등장 금지: \(verdict)") }
        // 정리 이후 새 브리프는 수락
        let fresh = brief(createdAt: now.addingTimeInterval(-60))
        XCTAssertEqual(DiveBriefAcceptance.evaluate(brief: fresh, existing: nil, clearedAt: clearedAt,
                                                    consumedIDs: [], now: now), .accept)
    }

    /// 과거(TTL 초과)·과도한 미래 createdAt 거부.
    func testTemporalWindowRejectsStaleAndFuture() {
        let now = Date()
        let stale = brief(createdAt: now.addingTimeInterval(-25 * 3600))
        guard case .reject = DiveBriefAcceptance.evaluate(brief: stale, existing: nil, clearedAt: nil, consumedIDs: [], now: now)
        else { return XCTFail("TTL 초과 과거 payload 거부") }
        let future = brief(createdAt: now.addingTimeInterval(2 * 3600))
        guard case .reject = DiveBriefAcceptance.evaluate(brief: future, existing: nil, clearedAt: nil, consumedIDs: [], now: now)
        else { return XCTFail("+1h 초과 미래 payload 거부") }
    }
}
