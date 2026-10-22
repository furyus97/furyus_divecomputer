//
//  DiveTimeZoneMigrationTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone, 오너 결정 §8 마지막 항 — '기존 데이터 migration도 현재 표시 시각을 최대한 보존') —
//  2.2 이전 로그의 시간대 1회 고정.
//
//  고정하는 것:
//   · 시간대를 모르는 로그만, 이 기기의 지금 시간대로, 그 다이브 순간의 오프셋과 함께, **추정**(inferredAtMigration)으로 적는다.
//   · 절대 시각(date)·modifiedDate·다른 모든 필드는 바이트 단위로 그대로다(시간대 세 키만 늘어난다).
//   · 멱등 — 이미 아는 기록(워치 기록·가져온 오프셋·앞선 추정)은 다시 적지 않는다. 여행 뒤 두 번째 실행도 첫 고정을 지킨다.
//   · 보존 성질: 고정 직후 표시 = 고정 전 표시(같은 기기), 여행 뒤에도 표시가 그대로(고정하지 않았다면 바뀌었을 것).
//   · 배선: 로드 세 경로가 고정하고 곧바로 **로컬에만** 쓴다(iCloud 업로드를 일으키지 않는다), iCloud 병합 결과와
//     워치 수신(보류 큐에 넣기 전)도 같은 규칙을 지난다.
//

import XCTest
@testable import DiveComputer

final class DiveTimeZoneMigrationTests: XCTestCase {

    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let bali = TimeZone(identifier: "Asia/Makassar")!
    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    private let recorded = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    private func compactSource(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { line -> Substring in
                // 줄 끝 주석도 뺀다(주석이 계약 문자열을 인용해 통과하지 않게).
                if let r = line.range(of: " //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(_ src: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(src.range(of: start), "시작을 찾지 못했다: \(start)")
        let b = try XCTUnwrap(src.range(of: end, range: a.upperBound..<src.endIndex), "끝을 찾지 못했다: \(end)")
        return String(src[a.lowerBound..<b.lowerBound])
    }

    /// 2.1.x가 저장한 로그 파일(시간대 키 없음) — 겨울·여름 두 다이브(서머타임 오프셋 확인용).
    private static let legacyFile = """
    [{"id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","date":757000000,"maxDepth":18.5,"avgDepth":11.2,"duration":2400,
      "avgSAC":15.1,"startBar":200,"endBar":60,"tankConfig":{"oxygenPercent":32,"volumeLiters":12,"startBar":200},
      "totalDives":4,"note":"wreck","buddy":"Kim","modifiedDate":757100000,"noFlyUntil":757050000,"gfLow":40,"gfHigh":85},
     {"id":"7C2E3B51-2066-4D68-8D3C-3C2F1F7E8B22","date":770000000,"maxDepth":24,"avgDepth":14,"duration":3000,
      "avgSAC":14,"startBar":200,"endBar":50,"tankConfig":{"oxygenPercent":21,"volumeLiters":12,"startBar":200},
      "totalDives":5,"note":"","buddy":""}]
    """

    // MARK: - 규칙

    func testLegacyLogsAreStampedOnceAsInferredAndNothingElseChanges() throws {
        let legacy = try JSONDecoder().decode([DiveLog].self, from: Data(Self.legacyFile.utf8))
        var withRecorded = legacy
        withRecorded[1].timeZoneStamp = recorded

        let result = DiveTimeZoneMigration.stampingLegacy(withRecorded, zone: berlin)
        XCTAssertEqual(result.changed, 1, "모르는 로그 한 건만 고정한다")
        let stamped = result.logs[0]
        XCTAssertEqual(stamped.timeZoneSource, .inferredAtMigration, "추정을 '기록'으로 적으면 안 된다")
        XCTAssertEqual(stamped.timeZoneIdentifier, "Europe/Berlin")
        XCTAssertEqual(stamped.utcOffsetSeconds, berlin.secondsFromGMT(for: stamped.date),
                       "오프셋은 그 다이브 순간의 값이다(서머타임 반영) — 고정한 오늘의 오프셋이 아니다")
        XCTAssertEqual(result.logs[1].timeZoneStamp, recorded, "워치가 기록한 시간대를 추정으로 덮었다")

        // 절대 시각·수정 시각·다른 필드는 그대로 — 인코딩에서 시간대 세 키만 빼면 원본과 같다.
        XCTAssertEqual(stamped.date, legacy[0].date)
        XCTAssertEqual(stamped.modifiedDate, legacy[0].modifiedDate,
                       "수정 시각을 올리면 CloudKit에 없는 필드 때문에 전체 로그가 헛재업로드된다")
        func withoutZone(_ l: DiveLog) throws -> NSDictionary {
            let d = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(l)) as? [String: Any])
            return d.filter { !["timeZoneIdentifier", "utcOffsetSeconds", "timeZoneSource"].contains($0.key) } as NSDictionary
        }
        XCTAssertEqual(try withoutZone(stamped), try withoutZone(legacy[0]), "시간대 외의 필드가 바뀌었다")

        let again = DiveTimeZoneMigration.stampingLegacy(result.logs, zone: seoul)
        XCTAssertEqual(again.changed, 0, "두 번째 실행(여행 뒤)이 첫 고정을 다시 적었다 — '한 번'이 아니다")
        XCTAssertEqual(again.logs.map(\.timeZoneStamp), result.logs.map(\.timeZoneStamp))
    }

    func testStampingPreservesWhatTheUserSawAndSurvivesTravel() throws {
        let legacy = try JSONDecoder().decode([DiveLog].self, from: Data(Self.legacyFile.utf8))[0]
        // 업데이트 전: 이 기기(서울)의 시간대로 보고 있었다.
        let before = DiveLocalTime.yearMonthDayTime(legacy.date, in: DiveLocalTime.displayZone(legacy.timeZoneStamp, fallback: seoul))
        let migrated = DiveTimeZoneMigration.stampingLegacy(legacy, zone: seoul)
        let after = DiveLocalTime.yearMonthDayTime(migrated.date, in: DiveLocalTime.displayZone(migrated.timeZoneStamp, fallback: seoul))
        XCTAssertEqual(after, before, "고정 직후 표시가 바뀌었다")

        // 여행: 기기가 발리로 가도 고정된 로그는 서울 시각 그대로 — 고정하지 않았다면 발리 시각으로 바뀌었다.
        let travelled = DiveLocalTime.yearMonthDayTime(migrated.date, in: DiveLocalTime.displayZone(migrated.timeZoneStamp, fallback: bali))
        XCTAssertEqual(travelled, before, "여행 뒤 과거 다이브 시각이 바뀌었다")
        let unmigrated = DiveLocalTime.yearMonthDayTime(legacy.date, in: DiveLocalTime.displayZone(legacy.timeZoneStamp, fallback: bali))
        XCTAssertNotEqual(unmigrated, before, "전제: 고정하지 않은 로그는 기기 시간대를 따라 바뀐다")

        // 고정한 값은 파일 왕복을 견딘다.
        let round = try JSONDecoder().decode([DiveLog].self, from: JSONEncoder().encode([migrated]))
        XCTAssertEqual(round.first?.timeZoneStamp, migrated.timeZoneStamp)
    }

    func testSharedRuleLeavesKnownStampsAlone() {
        let d = Date(timeIntervalSince1970: 1_908_000_000)   // 2030-06 (CEST)
        XCTAssertEqual(DiveTimeZoneStamp.stampingLegacy(recorded, diveStart: d, zone: berlin), recorded)
        let offsetOnly = DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile)
        XCTAssertEqual(DiveTimeZoneStamp.stampingLegacy(offsetOnly, diveStart: d, zone: berlin), offsetOnly,
                       "가져온 파일의 오프셋을 이 기기 시간대로 덮었다")
        let s = DiveTimeZoneStamp.stampingLegacy(.unknown, diveStart: d, zone: berlin)
        XCTAssertEqual(s, DiveTimeZoneStamp(identifier: "Europe/Berlin", utcOffsetSeconds: 7200, source: .inferredAtMigration))
    }

    // MARK: - 배선

    func testLoadPathsStampAndWriteOnlyTheLocalFile() throws {
        let vm = try compactSource("DiveComputer/iPhoneDiveViewModel.swift")
        let load = try body(vm, from: "func loadLogs() {", to: "nonisolated static func persistedLogsForSurfaceInterval()")
        XCTAssertEqual(load.components(separatedBy: "stampLegacyTimeZonesAfterLoad()").count - 1, 4,
                       "로드 세 경로(파일·부분 복원·레거시 키) + 정의 한 곳이어야 한다 — 한 경로라도 빠지면 그 사용자의 과거 시각이 여행 중에 바뀐다")
        XCTAssertTrue(load.contains("logs = decoded stampLegacyTimeZonesAfterLoad() return"))
        XCTAssertTrue(load.contains("Self.quarantineCorruptFile(fileURL) stampLegacyTimeZonesAfterLoad()"),
                      "부분 복원에서는 손상 원본을 먼저 격리한 뒤에 쓴다")
        let helper = try body(vm, from: "private func stampLegacyTimeZonesAfterLoad() {", to: "nonisolated static func persistedLogsForSurfaceInterval()")
        XCTAssertTrue(helper.contains("guard result.changed > 0 else { return }"), "바뀐 것이 없으면 쓰지 않는다")
        XCTAssertTrue(helper.contains("persistLogsToFile(encoded)"), "로컬에 곧바로 쓰지 않으면 다음 실행이 다른 시간대로 다시 고정한다")
        XCTAssertFalse(helper.contains("saveLogs("), "saveLogs는 iCloud 업로드 디바운스까지 건다 — 고정은 로컬 전용이어야 한다")
        XCTAssertFalse(helper.contains("modifiedDate"), "고정이 수정 시각을 건드린다")

        XCTAssertTrue(vm.contains("private func applySyncStateAtomically(_ state: SyncState) { logs = DiveTimeZoneMigration.stampingLegacy(state.logs).logs"),
                      "iCloud에서만 온 로그(새 기기 복원)가 시간대 없이 남는다")
        XCTAssertTrue(vm.contains("func addDiveLog(_ log: DiveLog) { let log = DiveTimeZoneMigration.stampingLegacy(log) guard captureDataWorkContext() != nil else {"),
                      "워치 수신은 보류 큐에 넣기 전에 고정해야 한다 — 나중에 꺼낼 때의 시간대가 아니다")
    }
}
