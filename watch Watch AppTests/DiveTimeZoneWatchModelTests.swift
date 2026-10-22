//
//  DiveTimeZoneWatchModelTests.swift
//  watch Watch AppTests
//
//  2.2 (lane timezone, 오너 결정 §8) — 워치가 다이브 당시 시간대를 기록·영속·전송하는 데이터 계약.
//
//  고정하는 것:
//   · 새 저장 필드는 구 JSON을 그대로 읽는다 — 저장 재시도 백업(PendingDiveLog), 워치→아이폰 페이로드(DiveLog),
//     그리고 모르는 출처 원시값(미래 버전)은 nil로 읽고 던지지 않는다(백업은 유일본일 수 있다).
//   · 요약(diveSummary) 딕셔너리에는 plist 타입만, 모르면 키 자체를 생략한다(NSNull 예외 = 큐 전체 유실 사건).
//   · 스쿠버 시작 시간대 키는 DiveSessionStore에 있어 최초 실행 퍼지·원격 초기화 목록에 자동으로 들어가고, 철자가 고정된다.
//   · 프리다이브 세션은 시작 시 시간대를 기록·영속하고, 재실행 복구(orphan·재개)가 그것을 돌려준다.
//   · (리뷰 #4) 계정 삭제 원격 초기화가 프리다이브 세션 키를 시간대까지 전부 지운다 — performRemoteWipe가
//     clearOrphanState()를 부르고, clearOrphanState가 allPersistenceKeys 전부를 지운다(두 목록이 어긋나지 않게).
//   · 저장 경로가 실제로 그 값을 넘긴다(스쿠버 둘·프리다이브 둘) — 소스 계약.
//
//  watchOS: MainActor 타입(FreediveStateEngine·DiveLogRecord)을 만드는 테스트는 async다(CLAUDE.md).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DiveTimeZoneWatchModelTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다(주석이 계약 문자열을 인용해도 통과하지 않게).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { line -> Substring in
                // 줄 끝 주석도 뺀다(문자열 안의 // 는 이 파일의 대상 코드에 없다).
                if let r = line.range(of: " //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - Stamp

    func testCaptureRecordsIdentifierAndTheOffsetAtThatInstant() async throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let winter = Date(timeIntervalSince1970: 1_894_000_000)   // 2030-01 (CET, +1)
        let summer = Date(timeIntervalSince1970: 1_908_000_000)   // 2030-06 (CEST, +2)
        let w = DiveTimeZoneStamp.capture(at: winter, zone: berlin, source: .recordedAtDive)
        let s = DiveTimeZoneStamp.capture(at: summer, zone: berlin, source: .recordedAtDive)
        XCTAssertEqual(w.identifier, "Europe/Berlin")
        XCTAssertEqual(w.utcOffsetSeconds, 3600, "그 순간의 오프셋 — 서머타임이 아니면 +1")
        XCTAssertEqual(s.utcOffsetSeconds, 7200, "서머타임이면 +2 — 오프셋을 기록 시점의 값으로 굳혔다")
        XCTAssertEqual(w.source, .recordedAtDive)
        XCTAssertEqual(w.timeZone?.secondsFromGMT(for: summer), 3600,
                       "표시 시간대는 기록된 오프셋 우선이다 — 식별자로 다시 계산하면 tz 개정에 흔들린다")
        XCTAssertFalse(DiveTimeZoneStamp.unknown.isKnown)
        XCTAssertNil(DiveTimeZoneStamp(utcOffsetSeconds: 20 * 3600).timeZone, "±18 h 밖 오프셋은 모름")
        XCTAssertEqual(DiveTimeZoneStamp(identifier: "Asia/Seoul").timeZone?.identifier, "Asia/Seoul",
                       "오프셋이 없으면 식별자")
    }

    func testPreferredKeepsTheMoreTrustedRecordAndExistingOnTies() async {
        let recorded = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        let inferred = DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .inferredAtMigration)
        let otherRecorded = DiveTimeZoneStamp(identifier: "Asia/Tokyo", utcOffsetSeconds: 32400, source: .recordedAtDive)
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: inferred, incoming: recorded), recorded)
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: recorded, incoming: inferred), recorded,
                       "추정이 기록을 덮으면 발리 다이브가 서울 시각으로 바뀐다")
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: recorded, incoming: otherRecorded), recorded,
                       "같은 순위면 기존 값 — 도착 순서로 찍힌 시각이 바뀌지 않는다")
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: recorded, incoming: .unknown), recorded,
                       "모르는 값(구 빌드 전송)이 기록을 지웠다")
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: .unknown, incoming: inferred), inferred)
    }

    func testStampDecodingIsTolerantOfFutureSourcesAndMissingKeys() async throws {
        let future = #"{"identifier":"Asia/Seoul","utcOffsetSeconds":32400,"source":"measuredBySatellite"}"#
        let s = try JSONDecoder().decode(DiveTimeZoneStamp.self, from: Data(future.utf8))
        XCTAssertEqual(s.utcOffsetSeconds, 32400)
        XCTAssertNil(s.source, "모르는 출처는 nil — 던지면 이 값을 품은 백업·세션 전체를 잃는다")
        XCTAssertEqual(try JSONDecoder().decode(DiveTimeZoneStamp.self, from: Data("{}".utf8)), .unknown)
        let round = DiveTimeZoneStamp(identifier: "Pacific/Chatham", utcOffsetSeconds: 49500, source: .recordedAtDive)
        XCTAssertEqual(try JSONDecoder().decode(DiveTimeZoneStamp.self, from: JSONEncoder().encode(round)), round)
    }

    // MARK: - 영속·전송 형식

    /// 구 빌드의 저장 재시도 백업(시간대 키 없음) — 백업이 유일본일 수 있다.
    func testLegacyPendingBackupWithoutTimeZoneStillDecodes() async throws {
        let legacy = """
        {"startTime":780000000,"endTime":780002400,"duration":2400,"diveMode":"scuba","maxDepth":18.5,
         "avgDepth":11.2,"temperature":24,"maxAscentRate":8.4,"ndlMin":31,
         "depthSamples":[{"timestamp":0,"depth":0.5}],"heartRateSamples":[{"timestamp":0,"bpm":88}],
         "id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","gfLow":40,"gfHigh":85,"diveNumber":4}
        """
        var decoded = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.timeZone)
        decoded.timeZone = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        let round = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(round.timeZone, decoded.timeZone)

        let futureSource = legacy.replacingOccurrences(
            of: #""diveNumber":4}"#,
            with: #""diveNumber":4,"timeZone":{"identifier":"Asia/Seoul","utcOffsetSeconds":32400,"source":"x"}}"#)
        let tolerant = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: Data(futureSource.utf8))
        XCTAssertEqual(tolerant.timeZone?.utcOffsetSeconds, 32400, "모르는 출처 하나로 백업이 버려졌다")
    }

    /// 워치 → 아이폰 페이로드(DiveLog): 아이폰이 읽는 키 이름으로 싣고, 구 빌드 JSON(키 없음)도 읽는다.
    func testWatchPayloadCarriesTheZoneUnderThePhoneKeys() async throws {
        var log = DiveLog(date: t0, maxDepth: 18, avgDepth: 11, duration: 2400, avgSAC: 15,
                          startBar: 200, endBar: 60, tankConfig: TankConfig())
        log.timeZoneStamp = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        let data = try JSONEncoder().encode(log)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(dict["timeZoneIdentifier"] as? String, "Asia/Makassar")
        XCTAssertEqual(dict["utcOffsetSeconds"] as? Int, 28800)
        XCTAssertEqual(dict["timeZoneSource"] as? String, "recordedAtDive",
                       "원시값이 바뀌면 아이폰이 출처를 모름으로 읽는다")
        XCTAssertEqual(try JSONDecoder().decode(DiveLog.self, from: data).timeZoneStamp, log.timeZoneStamp)

        var legacy = dict
        legacy.removeValue(forKey: "timeZoneIdentifier")
        legacy.removeValue(forKey: "utcOffsetSeconds")
        legacy["timeZoneSource"] = "someFutureSource"
        let old = try JSONDecoder().decode(DiveLog.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(old.timeZoneStamp.isKnown)
        XCTAssertNil(old.timeZoneSource, "모르는 출처가 페이로드 디코드를 깨뜨렸다")
    }

    func testSummaryFieldsArePlistTypesAndOmitUnknowns() async throws {
        var log = DiveLog(date: t0, maxDepth: 18, avgDepth: 11, duration: 2400, avgSAC: 15,
                          startBar: 200, endBar: 60, tankConfig: TankConfig())
        XCTAssertTrue(log.summaryTimeZoneFields.isEmpty, "모르면 키를 싣지 않는다 — nil은 NSNull이 되어 transferUserInfo가 던진다")
        log.timeZoneStamp = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        let f = log.summaryTimeZoneFields
        XCTAssertEqual(f["timeZoneIdentifier"] as? String, "Asia/Makassar")
        XCTAssertEqual(f["utcOffsetSeconds"] as? Int, 28800)
        XCTAssertEqual(f["timeZoneSource"] as? String, "recordedAtDive")
        XCTAssertTrue(PropertyListSerialization.propertyList(f, isValidFor: .binary), "plist 비허용 타입이 섞였다")

        let wcm = compact(try source("WatchConnectivityManager.swift"))
        XCTAssertEqual(wcm.components(separatedBy: "summary.merge(log.summaryTimeZoneFields)").count - 1, 2,
                       "두 요약 빌더(메인·오프라인 드레인)가 모두 시간대를 실어야 한다 — noFlyUntil이 한쪽에서 빠졌던 부류")
    }

    func testRecordStoresTheZoneAndBridgesItBack() async {
        let zone = DiveTimeZoneStamp(identifier: "America/St_Johns", utcOffsetSeconds: -12600, source: .recordedAtDive)
        let r = DiveLogRecord(date: t0, startTime: t0, endTime: t0.addingTimeInterval(2400), duration: 2400,
                              diveMode: "scuba", maxDepth: 18, avgDepth: 11, temperature: 24, maxAscentRate: 8,
                              ndlMin: 30, timeZone: zone)
        XCTAssertEqual(r.timeZoneIdentifier, "America/St_Johns")
        XCTAssertEqual(r.utcOffsetSeconds, -12600)
        XCTAssertEqual(r.timeZoneSource, "recordedAtDive")
        XCTAssertEqual(r.timeZoneStamp, zone)
        r.timeZoneSource = "fromTheFuture"
        XCTAssertNil(r.timeZoneStamp.source, "레코드의 모르는 출처 문자열은 nil로 읽는다")
        XCTAssertEqual(r.timeZoneStamp.utcOffsetSeconds, -12600)
    }

    // MARK: - 영속 키

    func testScubaStartZoneKeyIsInTheSingleKeySourceWithAFrozenSpelling() async {
        XCTAssertEqual(DiveSessionStore.Key.diveStartTimeZoneJSON.rawValue, "diveSession.startTimeZoneJSON")
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains("diveSession.startTimeZoneJSON"),
                      "퍼지·원격 초기화 목록에 없으면 남의 기기 시간대가 다음 복구 로그에 섞인다")
        let d = UserDefaults.standard
        let saved = d.object(forKey: "diveSession.startTimeZoneJSON")
        defer { saved == nil ? d.removeObject(forKey: "diveSession.startTimeZoneJSON") : d.set(saved, forKey: "diveSession.startTimeZoneJSON") }
        let zone = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        DiveSessionStore.diveStartTimeZone = zone
        XCTAssertNotNil(d.string(forKey: "diveSession.startTimeZoneJSON"), "접근자가 선언된 키에 쓰지 않는다")
        XCTAssertEqual(DiveSessionStore.diveStartTimeZone, zone)
        DiveSessionStore.diveStartTimeZone = nil
        XCTAssertNil(d.object(forKey: "diveSession.startTimeZoneJSON"), "nil 대입이 키를 지우지 않는다")
    }

    func testFreediveSessionRecordsPersistsAndRecoversItsZone() async throws {
        let d = UserDefaults.standard
        let keys = FreediveStateEngine.allPersistenceKeys
        XCTAssertTrue(keys.contains("freediveSessionTimeZone_v1"), "퍼지 목록(allPersistenceKeys)에 없다")
        let saved = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { v == nil ? d.removeObject(forKey: k) : d.set(v, forKey: k) } }

        let engine = FreediveStateEngine()
        engine.startSession(logTag: "CWT")
        let zone = try XCTUnwrap(engine.sessionTimeZone, "세션 시작이 시간대를 기록하지 않았다")
        XCTAssertEqual(zone.source, .recordedAtDive)
        XCTAssertEqual(zone.identifier, TimeZone.current.identifier)
        XCTAssertEqual(engine.sessionSummary(endedAt: Date()).timeZone, zone, "요약이 시간대를 싣지 않는다")
        XCTAssertNotNil(d.data(forKey: "freediveSessionTimeZone_v1"), "시작 즉시 영속되지 않는다 — 첫 잠수 중 사망 시 유실")

        let resumable = try XCTUnwrap(FreediveStateEngine.loadResumableSession())
        XCTAssertEqual(resumable.timeZone, zone, "재개 경로가 시간대를 돌려주지 않는다")
        let other = FreediveStateEngine()
        other.resumeSession(resumable)
        XCTAssertEqual(other.sessionTimeZone, zone, "재개가 원 세션의 시간대를 잇지 않는다")

        // orphan 복구 — 서브잠수가 있어야 반환된다. 진행 중 잠수 스냅샷 하나로 대신한다.
        let prog = FreediveStateEngine.InProgressDive(startedAt: t0, maxDepth: 12, lastSampleAt: t0.addingTimeInterval(40),
                                                      samples: [1, 5, 12, 6, 1], isManual: false)
        d.set(try JSONEncoder().encode(prog), forKey: "freediveDiveInProgress_v1")
        XCTAssertEqual(FreediveStateEngine.loadOrphanState()?.timeZone, zone, "orphan 복구가 시간대를 돌려주지 않는다")

        FreediveStateEngine.clearOrphanState()
        XCTAssertNil(d.object(forKey: "freediveSessionTimeZone_v1"), "정리 경로가 시간대 키를 남겼다")
    }

    /// 리뷰 #4: 계정 삭제 원격 초기화의 `keysToRemove`에는 프리다이브 키가 없지만, 같은 함수가 먼저 부르는
    ///   `FreediveStateEngine.clearOrphanState()`가 지운다. 그 함수는 키를 손으로 나열하므로(allPersistenceKeys와 따로),
    ///   키를 하나 더하고 한쪽만 고치면 계정을 지운 뒤에도 남의 세션이 다음 실행에 로그로 저장된다 — 두 사실을 함께 고정한다.
    func testAccountDeletionWipeClearsEveryFreediveKeyIncludingTheZone() async throws {
        let d = UserDefaults.standard
        let keys = FreediveStateEngine.allPersistenceKeys
        XCTAssertTrue(keys.contains("freediveSessionTimeZone_v1"))
        let saved = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { v == nil ? d.removeObject(forKey: k) : d.set(v, forKey: k) } }

        for k in keys { d.set(Data("residue".utf8), forKey: k) }
        FreediveStateEngine.clearOrphanState()
        for k in keys {
            XCTAssertNil(d.object(forKey: k), "clearOrphanState가 \(k)를 남겼다 — 계정 삭제·세션 정리 뒤에도 남는다")
        }

        let wcm = compact(try source("WatchConnectivityManager.swift"))
        let start = try XCTUnwrap(wcm.range(of: "private func performRemoteWipe(_ command: RemoteWipeCommand) {"))
        let end = try XCTUnwrap(wcm.range(of: "keysToRemove.forEach { defaults.removeObject(forKey: $0) }",
                                          range: start.upperBound..<wcm.endIndex))
        XCTAssertTrue(wcm[start.upperBound..<end.lowerBound].contains("FreediveStateEngine.clearOrphanState()"),
                      "계정 삭제 원격 초기화가 프리다이브 세션 키(세션 시간대 포함)를 지우지 않는다")
    }

    // MARK: - 저장 경로 배선

    func testEverySaveSitePassesTheDiveZone() async throws {
        let main = try source("DiveMainView.swift")
        let c = compact(main)
        XCTAssertEqual(c.components(separatedBy: "DiveLogStore.shared.saveDiveLog(").count - 1, 3,
                       "저장 경로가 늘었다 — 새 경로도 timeZone을 넘기는지 이 테스트를 함께 고쳐라")

        let fd = compact(try body(of: "private func finalizeFreediveEnd() {", in: main))
        XCTAssertTrue(fd.contains("timeZone: summary.timeZone ?? .capture(at: summary.startedAt, source: .inferredAtMigration)"))
        let orphan = compact(try body(of: "private func saveOrphanFreediveSessionIfAny() {", in: main))
        XCTAssertTrue(orphan.contains("timeZone: orphan.timeZone ?? .capture(at: startTime, source: .inferredAtMigration)"))

        let local = compact(try body(of: "private func saveDiveLogLocally() {", in: main))
        XCTAssertTrue(local.contains("timeZone: scubaLogTimeZone(diveStart: startTime)"))
        let send = compact(try body(of: "private func sendDiveLogToiPhone() {", in: main))
        XCTAssertTrue(send.contains("diveLog.timeZoneStamp = scubaLogTimeZone(diveStart: diveLog.date)"),
                      "아이폰으로 바로 보내는 로그에 시간대가 빠졌다")
        let helper = compact(try body(of: "private func scubaLogTimeZone(diveStart: Date) -> DiveTimeZoneStamp {", in: main))
        XCTAssertTrue(helper.contains("vm.diveTimeZoneSnapshot ?? .capture(at: diveStart, source: .inferredAtMigration)"),
                      "시작 스냅샷이 단일 진실이어야 한다 — 저장 시점의 시간대(귀국 뒤 복구)를 기록으로 적으면 안 된다")

        let start = compact(try body(of: "private func performDiveStartInitialization() {", in: main))
        XCTAssertTrue(start.contains("let startZone = DiveTimeZoneStamp.capture(at: Date(), source: .recordedAtDive)"))
        XCTAssertTrue(start.contains("vm.diveTimeZoneSnapshot = startZone"))
        XCTAssertTrue(start.contains("DiveSessionStore.diveStartTimeZone = startZone"), "영속하지 않으면 복구 로그가 시간대를 잃는다")

        let restore = compact(try body(of: "private func restorePersistedDiveState() {", in: main))
        XCTAssertTrue(restore.contains("if let zone = DiveSessionStore.diveStartTimeZone { vm.diveTimeZoneSnapshot = zone }"),
                      "수중 재부팅 복구가 시작 시간대를 되살리지 않는다")
        XCTAssertTrue(c.contains("DiveSessionStore.diveStartTimeZone = nil vm.diveTimeZoneSnapshot = nil"),
                      "finalize가 다이브 단위 시간대를 정리하지 않는다")

        let store = compact(try source("DiveLogStore.swift"))
        XCTAssertTrue(store.contains("log.timeZoneStamp = record.timeZoneStamp"), "폴백 재전송(makeDiveLog)에서 시간대가 빠졌다")
        XCTAssertTrue(store.contains("pending.timeZone = timeZone attemptSave(pending, attempt: 0)"),
                      "saveDiveLog가 대기 항목에 시간대를 싣지 않는다 — 저장 재시도·백업이 '모름'으로 남는다")
        XCTAssertTrue(store.contains("timeZone: DiveTimeZoneStamp ) -> UUID {"),
                      "saveDiveLog의 timeZone에 기본값이 생기면 새 경로가 '모름'을 조용히 저장한다")
    }
}
