//
//  DiveTimeZoneMigrationWatchTests.swift
//  watch Watch AppTests
//
//  2.2 (lane timezone, 오너 결정 §8 마지막 항) — 워치 SwiftData 레코드의 시간대 1회 고정.
//
//  고정하는 것:
//   · 시간대 없는 레코드(2.2 이전 저장본)만 이 워치의 지금 시간대로, 그 다이브 순간의 오프셋과 함께, 추정으로 적는다.
//   · 기록된 레코드는 건드리지 않고, 절대 시각·다른 필드는 그대로, 두 번째 실행(여행 뒤)은 아무것도 바꾸지 않는다.
//   · 배선: configure가 flush 전에 고정하고, 2.2 이전 백업(PendingDiveLog)도 flush 시점에 같은 규칙을 지난다.
//
//  watchOS: MainActor 타입(DiveLogRecord)을 만드는 테스트는 async다(CLAUDE.md).
//

import XCTest
import SwiftData
@testable import watch_Watch_App

@MainActor
final class DiveTimeZoneMigrationWatchTests: XCTestCase {

    private let bali = TimeZone(identifier: "Asia/Makassar")!
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let t0 = Date(timeIntervalSince1970: 1_790_388_000)

    private func record(start: Date, zone: DiveTimeZoneStamp = .unknown) -> DiveLogRecord {
        DiveLogRecord(date: start, startTime: start, endTime: start.addingTimeInterval(2400), duration: 2400,
                      diveMode: "scuba", maxDepth: 18, avgDepth: 11, temperature: 24, maxAscentRate: 8,
                      ndlMin: 30, diveNumber: 3, timeZone: zone)
    }

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func compact(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { line -> Substring in
                if let r = line.range(of: " //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testLegacyRecordsAreStampedOnceAndRecordedOnesAreUntouched() async throws {
        let container = try ModelContainer(for: DiveLogRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let recordedStamp = DiveTimeZoneStamp(identifier: "Europe/Lisbon", utcOffsetSeconds: 3600, source: .recordedAtDive)
        let legacy = record(start: t0)
        let recorded = record(start: t0.addingTimeInterval(86_400), zone: recordedStamp)
        context.insert(legacy)
        context.insert(recorded)
        try context.save()

        XCTAssertEqual(DiveLogStore.stampLegacyRecordTimeZones(in: context, zone: bali), 1)
        XCTAssertEqual(legacy.timeZoneIdentifier, "Asia/Makassar")
        XCTAssertEqual(legacy.utcOffsetSeconds, 28800)
        XCTAssertEqual(legacy.timeZoneSource, "inferredAtMigration", "추정을 '기록'으로 적으면 안 된다")
        XCTAssertEqual(legacy.startTime, t0, "절대 시각이 바뀌었다")
        XCTAssertEqual(legacy.diveNumber, 3)
        XCTAssertEqual(recorded.timeZoneStamp, recordedStamp, "기록된 시간대를 추정으로 덮었다")

        // 저장까지 됐는가 — 새 컨텍스트로 다시 읽는다.
        let fresh = ModelContext(container)
        let all = try fresh.fetch(FetchDescriptor<DiveLogRecord>())
        XCTAssertEqual(all.filter { $0.timeZoneSource == "inferredAtMigration" }.count, 1, "고정이 저장되지 않았다")

        XCTAssertEqual(DiveLogStore.stampLegacyRecordTimeZones(in: context, zone: seoul), 0,
                       "두 번째 실행(여행 뒤)이 첫 고정을 다시 적었다 — '한 번'이 아니다")
        XCTAssertEqual(legacy.utcOffsetSeconds, 28800)
        XCTAssertEqual(DiveLogStore.stampLegacyRecordTimeZones(in: nil), 0, "컨텍스트 전에는 아무것도 하지 않는다")
    }

    func testConfigureStampsBeforeFlushAndLegacyBackupsFollowTheSameRule() async throws {
        let store = try compact("DiveLogStore.swift")
        // 통합 w1 — **의도적으로 바꾼 고정값**: cns 레인이 같은 자리(loadLastDive 뒤·flush 앞)에 산소 노출 장부 복원
        //   (restoreOxygenLedgerIfNeeded)을 넣어 두 호출이 이웃하게 됐다. 계약 — 기존 레코드 고정은 configure 안에서
        //   loadLastDive 뒤, 백업 flush 앞 — 은 그대로이고, 인접 문자열 대신 그 구간 안에 있는지로 본다.
        let cfg = try XCTUnwrap(store.range(of: "func configure(modelContext: ModelContext) {"))
        let load = try XCTUnwrap(store.range(of: "loadLastDive()", range: cfg.upperBound..<store.endIndex))
        let flush = try XCTUnwrap(store.range(of: "if !pendingSaves.isEmpty {", range: load.upperBound..<store.endIndex))
        XCTAssertTrue(store[load.upperBound..<flush.lowerBound].contains("Self.stampLegacyRecordTimeZones(in: modelContext)"),
                      "configure가 flush 전에 기존 레코드를 고정하지 않는다")
        XCTAssertTrue(store.contains("timeZone: DiveTimeZoneStamp.stampingLegacy(pending.timeZone ?? .unknown, diveStart: pending.startTime)"),
                      "2.2 이전 백업(시간대 없음)이 '모름'으로 저장된다 — 로그북이 여행 중에 그 시각을 바꾼다")
        XCTAssertTrue(store.contains("context.rollback()"), "고정 저장이 실패했을 때 반쯤 바뀐 컨텍스트를 남긴다")
        XCTAssertTrue(store.contains("predicate: #Predicate { $0.timeZoneIdentifier == nil && $0.utcOffsetSeconds == nil }"),
                      "후보만 가져와야 한다 — 매 실행 전 레코드(경로 blob 포함)를 올리지 않게")
    }
}
