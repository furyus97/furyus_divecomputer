//
//  SaveFailureTransferTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 로컬 저장 실패가 아이폰 전송까지 막으면 안 된다.
//
//  T1  attemptSave는 저장 성공(또는 중복 발견)일 때만 sendRecordToiPhone을 불렀다.
//      스쿠버는 finalizeScubaDiveEnd가 저장과 무관하게 별도로 전송하지만,
//      **프리다이브는 v2.0에서 '단일화'되어 이 경로가 아이폰 전송의 유일한 채널이다**(크래시 복구도 동일).
//      그래서 저장이 끝내 실패하면 그 세션은 아이폰에 '한 번도' 도달하지 못했다 —
//      워치에는 CloudKit 경로가 없으므로 최종 유실이다.
//
//  T2  updateLatestDiveRoute의 영속 실패는 로그 한 줄로만 처리됐다. 같은 파일의 다른 실패 처리와
//      비대칭이다(최초 저장은 3회 재시도 + 백업, '아직 저장 전' 분기조차 pendingSaves에 적재).
//      최초 전송이 이미 성공해 synced로 마킹된 뒤라 syncUnsyncedToiPhone도 다시 보내지 않는다.
//      게다가 이 save는 setRoute가 최대 900KB를 실은 직후라 다이브 전체에서 가장 큰 쓰기다.
//

import XCTest
@testable import watch_Watch_App

final class SaveFailureTransferTests: XCTestCase {

    private func storeSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveLogStore.swift"),
                          encoding: .utf8)
    }

    /// T1. 재시도 소진 경로도 전송을 시도해야 한다.
    func testT1_exhaustedRetriesStillAttemptTransfer() throws {
        let src = try storeSource()
        XCTAssertTrue(src.contains("let unsavedRecord = Self.makeRecord(from: pending, diveNumber: diveNumber)"),
                      "재시도 소진 경로가 전송용 레코드를 만들지 않는다")
        XCTAssertTrue(src.contains("sendRecordToiPhone(unsavedRecord)"),
                      "재시도 소진 경로가 아이폰 전송을 시도하지 않는다 — 프리다이브 세션이 영구 유실된다")
    }

    /// T2. 경로 부착 저장 실패도 전송 + 사용자 경고로 이어져야 한다.
    func testT2_routeAttachFailureStillTransfersAndWarns() throws {
        let src = try storeSource()
        guard let r = src.range(of: "route update save failed") else {
            return XCTFail("경로 저장 실패 처리를 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(400))
        XCTAssertTrue(block.contains("sendRecordToiPhone(record)"),
                      "경로 저장 실패 시 아이폰 전송을 시도하지 않는다 — 1Hz 프로파일이 영구 소실된다")
        XCTAssertTrue(block.contains("updateUnsavedFlags()"),
                      "사용자 경고 플래그를 갱신하지 않는다 — 조용한 실패로 남는다")
    }

    /// T3. 레코드 생성이 **한 곳**이어야 한다(두 경로가 갈라지면 전송본에서 필드가 조용히 빠진다).
    func testT3_recordConstructionHasASingleSource() throws {
        let src = try storeSource()
        let ctorCount = src.components(separatedBy: "id: pending.id,   // H7").count - 1
        XCTAssertEqual(ctorCount, 1,
            "pending → DiveLogRecord 생성자가 \(ctorCount)곳이다 — 새 필드를 추가할 때 한쪽만 갱신된다")
        XCTAssertTrue(src.contains("private static func makeRecord(from pending: PendingDiveLog, diveNumber: Int)"),
                      "레코드 생성 헬퍼가 없다")
    }
}
