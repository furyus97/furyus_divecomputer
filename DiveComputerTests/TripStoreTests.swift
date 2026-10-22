//
//  TripStoreTests.swift
//  DiveComputerTests
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§11) — 승인한 여행만 저장하는 여행 저장소.
//
//  고정하는 계약:
//   S1  영속 타입(Trip · DismissedTripSuggestion · TripLibrary)은 키가 빠진 옛 JSON을 읽는다(decodeIfPresent),
//       모르는 출처는 .manual, id 없는 여행은 첫 소속 다이브 id로 결정적으로, 깨진 원소 하나가 나머지를 버리지 않는다.
//   S2  저장은 이 기기 UserDefaults `trips.v1` — 빈 라이브러리는 키를 지우고, 읽지 못한 저장본은 덮어쓰기 전에 백업한다.
//       계정 삭제와 '빈 저장소' 판정이 키 목록을 소비한다.
//   S3  조작(만들기·이름·추가·빼기·해제·합치기·나누기)은 '한 다이브는 한 여행' 불변식을 지키고, 뺀 다이브·해제한 여행의
//       다이브는 다시 제안하지 않도록 닫은 제안으로 남긴다.
//   S4  제안 승인은 묶이지 않은 다이브만 묶고, 옛 이름 힌트를 쓰면 그 키를 '옮겨 감'으로 남긴다. 닫기는 다이브를 기억한다.
//

import XCTest
@testable import DiveComputer

final class TripStoreTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 전체 줄 주석을 빼고 공백을 하나로 — 주석이 인용한 코드에 테스트가 속지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: - S1 legacy decode

    func testS1_tripDecodesWithMissingKeys() throws {
        let a = UUID(), b = UUID()
        let id = UUID()
        let full = try JSONDecoder().decode(Trip.self, from: Data("""
        {"id":"\(id.uuidString)","name":"Dahab","memberIDs":["\(a.uuidString)","\(b.uuidString)"],
         "createdAt":780000000,"origin":"suggested"}
        """.utf8))
        XCTAssertEqual(full, Trip(id: id, name: "Dahab", memberIDs: [a, b],
                                  createdAt: Date(timeIntervalSinceReferenceDate: 780000000), origin: .suggested))

        let bare = try JSONDecoder().decode(Trip.self, from: Data("{}".utf8))
        XCTAssertEqual(bare.name, "")
        XCTAssertEqual(bare.memberIDs, [])
        XCTAssertEqual(bare.createdAt, .distantPast)
        XCTAssertEqual(bare.origin, .manual)

        // id가 없으면 첫(uuid 문자열 순) 소속 다이브 id — 읽을 때마다 같은 id여야 상세 화면이 여행을 잃지 않는다.
        let noID = Data("""
        {"name":"x","memberIDs":["\(b.uuidString)","\(a.uuidString)"]}
        """.utf8)
        let first = try JSONDecoder().decode(Trip.self, from: noID)
        let again = try JSONDecoder().decode(Trip.self, from: noID)
        XCTAssertEqual(first.id, again.id, "결정적이어야 한다")
        XCTAssertEqual(first.id, [a, b].min(by: { $0.uuidString < $1.uuidString }))

        let future = try JSONDecoder().decode(Trip.self, from: Data("""
        {"memberIDs":[],"origin":"importedFromSomewhere"}
        """.utf8))
        XCTAssertEqual(future.origin, .manual, "모르는 출처는 사용자가 만든 것으로")
    }

    func testS1_libraryDecodesLegacyShapesAndSkipsBrokenElements() throws {
        XCTAssertEqual(try JSONDecoder().decode(TripLibrary.self, from: Data("{}".utf8)), TripLibrary())
        let good = UUID()
        let json = """
        {"trips":[{"id":"\(good.uuidString)","name":"Kept","memberIDs":[],"createdAt":0,"origin":"manual"},
                  {"id":42,"name":[1]}],
         "dismissed":[{"memberIDs":["\(UUID().uuidString)"]},"junk"],
         "consumedLegacyNameKeys":["not-a-uuid","\(good.uuidString)"]}
        """
        let library = try JSONDecoder().decode(TripLibrary.self, from: Data(json.utf8))
        XCTAssertEqual(library.trips.map(\.id), [good], "깨진 여행 하나가 나머지를 버리지 않는다")
        XCTAssertEqual(library.dismissed.count, 1)
        XCTAssertEqual(library.dismissed.first?.dismissedAt, .distantPast, "dismissedAt이 없는 기록도 읽는다")
        XCTAssertEqual(library.consumedLegacyNameKeys, [good])
    }

    func testS1_roundTrip() throws {
        var library = TripLibrary()
        library.createTrip(name: "Anilao", diveIDs: [UUID(), UUID()], origin: .suggested, now: t0)
        library.dismissed.append(DismissedTripSuggestion(memberIDs: [UUID()], dismissedAt: t0))
        library.consumedLegacyNameKeys.append(UUID())
        XCTAssertEqual(TripStore.decode(TripStore.encode(library)), library)
    }

    // MARK: - S2 store

    private func suite() throws -> UserDefaults {
        let name = "TripStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testS2_saveLoadAndEmptyRemovesTheKey() throws {
        let defaults = try suite()
        var library = TripLibrary()
        library.createTrip(name: "Jeju", diveIDs: [UUID()], origin: .manual, now: t0)
        TripStore.save(library, defaults: defaults)
        XCTAssertEqual(TripStore.load(defaults: defaults), library)
        XCTAssertNotNil(defaults.data(forKey: "trips.v1"))
        TripStore.save(TripLibrary(), defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "trips.v1"), "빈 라이브러리는 키를 지운다 — 빈 값은 '빈 저장소' 판정이 자료로 센다")
        XCTAssertEqual(TripStore.allKeys, ["trips.v1", "trips.v1.corruptBackup"], "계정 삭제 목록이 소비하는 단일 소스")
    }

    func testS2_undecodableDataIsBackedUpBeforeItIsOverwritten() throws {
        let defaults = try suite()
        let garbage = Data("not json at all".utf8)
        defaults.set(garbage, forKey: TripStore.key)
        XCTAssertTrue(TripStore.isUndecodable(garbage))
        XCTAssertEqual(TripStore.load(defaults: defaults), TripLibrary(), "읽지 못하면 빈 라이브러리로 보인다")
        var library = TripLibrary()
        library.createTrip(name: "New", diveIDs: [UUID()], origin: .manual, now: t0)
        TripStore.save(library, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: TripStore.corruptBackupKey), garbage, "덮어쓰기 전에 원본을 옮겨 둔다")
        XCTAssertEqual(TripStore.load(defaults: defaults), library)
        // 백업은 첫 원본만 — 다음 저장이 백업을 바꾸지 않는다.
        defaults.set(Data("other garbage".utf8), forKey: TripStore.key)
        TripStore.save(library, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: TripStore.corruptBackupKey), garbage)
        XCTAssertFalse(TripStore.isUndecodable(nil))
        XCTAssertFalse(TripStore.isUndecodable(Data()))
    }

    func testS2_accountDeletionAndOwnershipConsumeTheTripStoreKeys() throws {
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        let deletion = try slice(auth, from: "func deleteAccount", to: "static func deleteDiveLogFiles")
        XCTAssertTrue(deletion.contains("for key in TripStore.allKeys + DiverCardSharePreferences.allKeys { UserDefaults.standard.removeObject(forKey: key) }"),
                      "승인한 여행과 공유 설정도 계정 삭제가 지운다")
        let payload = try slice(auth, from: "static func hasLegacyLocalPayload", to: "static func stamp")
        XCTAssertTrue(payload.contains("if TripStore.allKeys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }"),
                      "승인한 여행만 남은 저장소를 새 Apple ID가 '빈 저장소'로 승계하면 이전 사용자의 여행이 보인다")
        XCTAssertFalse(payload.contains("DiverCardSharePreferences"), "공유 설정은 자료가 아니라 선호 — 승계를 막지 않는다")
    }

    // MARK: - S3 operations

    func testS3_createMovesDivesAndDropsTripsItEmptied() throws {
        let a = UUID(), b = UUID(), c = UUID()
        var library = TripLibrary()
        let first = try XCTUnwrap(library.createTrip(name: "  First  ", diveIDs: [a, b, a], origin: .suggested, now: t0))
        XCTAssertEqual(library.trip(withID: first)?.memberIDs, [a, b], "중복 id는 한 번만")
        XCTAssertEqual(library.trip(withID: first)?.name, "First", "앞뒤 공백 제거")
        let second = try XCTUnwrap(library.createTrip(name: nil, diveIDs: [b, c], origin: .manual, now: t0))
        XCTAssertEqual(library.trip(withID: first)?.memberIDs, [a], "옮겨 간 다이브는 원래 여행에서 빠진다")
        XCTAssertEqual(library.tripIDByDive[b], second)
        XCTAssertNil(library.createTrip(name: "x", diveIDs: [], origin: .manual, now: t0), "다이브 없는 여행은 만들지 않는다")
        library.createTrip(name: "Takes a", diveIDs: [a], origin: .manual, now: t0)
        XCTAssertNil(library.trip(withID: first), "마지막 다이브를 옮겨 간 여행은 지운다 — 보이지 않는 빈 여행이 남지 않게")
        XCTAssertEqual(library.trips.count, 2)
        XCTAssertTrue(library.dismissed.isEmpty, "옮기기는 제안을 닫은 것이 아니다")
    }

    func testS3_renameClipsAndEmptyMeansAutoTitle() throws {
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "A", diveIDs: [UUID()], origin: .manual, now: t0))
        library.rename(id, to: String(repeating: "가", count: 200))
        XCTAssertEqual(library.trip(withID: id)?.name.count, TripLibrary.maxNameLength)
        library.rename(id, to: "   ")
        XCTAssertEqual(library.trip(withID: id)?.name, "", "빈 이름 → 자동 이름")
    }

    func testS3_addAndRemoveDives() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var library = TripLibrary()
        let t1 = try XCTUnwrap(library.createTrip(name: "One", diveIDs: [a, b], origin: .suggested, now: t0))
        let t2 = try XCTUnwrap(library.createTrip(name: "Two", diveIDs: [c], origin: .manual, now: t0))
        library.addDives([c, d, a], to: t1)
        XCTAssertEqual(library.trip(withID: t1)?.memberIDs, [a, b, c, d], "이미 있는 다이브는 그대로, 새 다이브는 뒤에")
        XCTAssertNil(library.trip(withID: t2), "마지막 다이브를 옮겨 간 여행은 지운다")
        XCTAssertEqual(Set(library.tripIDByDive.values), [t1])

        let later = t0.addingTimeInterval(60)
        library.removeDives([b, UUID()], from: t1, now: later)
        XCTAssertEqual(library.trip(withID: t1)?.memberIDs, [a, c, d])
        XCTAssertEqual(library.dismissed, [DismissedTripSuggestion(memberIDs: [b], dismissedAt: later)],
                       "뺀 다이브는 다시 그 여행에 넣자는 제안이 곧바로 뜨지 않게 기억한다")
        library.removeDives([a, c, d], from: t1, now: later)
        XCTAssertNil(library.trip(withID: t1), "마지막 다이브를 빼면 여행이 없어진다")
        XCTAssertEqual(library.dismissedDiveIDs, [a, b, c, d])
    }

    func testS3_deleteTripUngroupsAndRemembersTheDives() throws {
        let a = UUID(), b = UUID()
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "Gone", diveIDs: [a, b], origin: .suggested, now: t0))
        library.deleteTrip(id, now: t0)
        XCTAssertTrue(library.trips.isEmpty)
        XCTAssertEqual(library.dismissedDiveIDs, [a, b], "해제한 여행의 다이브를 곧바로 다시 제안하지 않는다")
        library.deleteTrip(UUID(), now: t0)
        XCTAssertEqual(library.dismissed.count, 1, "없는 여행 해제는 아무것도 하지 않는다")
    }

    func testS3_mergeKeepsTheTargetAndBorrowsANameOnlyWhenItHasNone() throws {
        let a = UUID(), b = UUID(), c = UUID()
        var library = TripLibrary()
        let target = try XCTUnwrap(library.createTrip(name: "", diveIDs: [a], origin: .suggested, now: t0))
        let source = try XCTUnwrap(library.createTrip(name: "Red Sea", diveIDs: [b, c], origin: .manual, now: t0.addingTimeInterval(5)))
        library.merge(source, into: target)
        XCTAssertNil(library.trip(withID: source))
        let merged = library.trip(withID: target)
        XCTAssertEqual(merged?.memberIDs, [a, b, c])
        XCTAssertEqual(merged?.name, "Red Sea", "이름 없는 쪽에 합치면 다른 쪽 이름을 가져온다")
        XCTAssertEqual(merged?.origin, .suggested, "합친 여행의 id·출처·만든 날은 target 그대로")
        XCTAssertEqual(merged?.createdAt, t0)

        let other = try XCTUnwrap(library.createTrip(name: "Keep me", diveIDs: [UUID()], origin: .manual, now: t0))
        library.rename(target, to: "Target name")
        library.merge(other, into: target)
        XCTAssertEqual(library.trip(withID: target)?.name, "Target name", "이름이 있으면 target 이름")
        library.merge(target, into: target)
        XCTAssertNotNil(library.trip(withID: target), "자기 자신과 합치기는 아무것도 하지 않는다")
        XCTAssertTrue(library.dismissed.isEmpty, "합치기는 제안을 닫은 것이 아니다")
    }

    func testS3_splitMovesThePivotAndLaterDivesToANewManualTrip() throws {
        let ids = (0..<4).map { _ in UUID() }
        var dates: [UUID: Date] = [:]
        for (i, id) in ids.enumerated() { dates[id] = t0.addingTimeInterval(Double(i) * 3600) }
        let unknown = UUID()                                           // 메모리에 없는 다이브 — 시각을 모른다
        var library = TripLibrary()
        let trip = try XCTUnwrap(library.createTrip(name: "Week", diveIDs: [ids[2], ids[0], unknown, ids[3], ids[1]],
                                      origin: .suggested, now: t0))
        let later = t0.addingTimeInterval(99)
        let newID = try XCTUnwrap(library.split(trip, at: ids[2], diveDates: dates, now: later))
        XCTAssertEqual(Set(try XCTUnwrap(library.trip(withID: trip)).memberIDs), [ids[0], ids[1], unknown],
                       "시각을 모르는 다이브는 원래 여행에 남긴다 — 추측하지 않는다")
        let split = try XCTUnwrap(library.trip(withID: newID))
        XCTAssertEqual(split.memberIDs, [ids[2], ids[3]], "기준 다이브부터 뒤쪽, 시각 순")
        XCTAssertEqual(split.origin, .manual)
        XCTAssertEqual(split.name, "", "나눈 뒤쪽 여행은 자동 이름")
        XCTAssertEqual(split.createdAt, later)
        XCTAssertEqual(library.trip(withID: trip)?.name, "Week", "앞쪽 여행은 이름 그대로")

        XCTAssertNil(library.split(trip, at: ids[0], diveDates: dates, now: t0), "첫 다이브에서 나누면 한쪽이 빈다 — 하지 않는다")
        XCTAssertNil(library.split(trip, at: ids[3], diveDates: dates, now: t0), "다른 여행의 다이브로는 나누지 않는다")
        XCTAssertNil(library.split(trip, at: unknown, diveDates: dates, now: t0), "시각을 모르는 다이브로는 나누지 않는다")
        XCTAssertTrue(library.dismissed.isEmpty)
    }

    func testS3_splitOrdersSimultaneousDivesByID() throws {
        let a = UUID(), b = UUID()
        let (low, high) = a.uuidString < b.uuidString ? (a, b) : (b, a)
        var library = TripLibrary()
        let trip = try XCTUnwrap(library.createTrip(name: "", diveIDs: [low, high], origin: .manual, now: t0))
        let dates = [low: t0, high: t0]
        let newID = try XCTUnwrap(library.split(trip, at: high, diveDates: dates, now: t0), "같은 시각이면 id 순으로 기준 다이브부터 옮긴다")
        XCTAssertEqual(library.trip(withID: newID)?.memberIDs, [high], "같은 시각이면 id 순 — TripGrouping.group과 같은 정렬")
        XCTAssertEqual(library.trip(withID: trip)?.memberIDs, [low])
    }

    // MARK: - S4 accept / dismiss

    func testS4_acceptNewTripUsesHintNameAndConsumesTheLegacyKey() throws {
        let a = UUID(), b = UUID(), taken = UUID(), key = UUID()
        var library = TripLibrary()
        let other = try XCTUnwrap(library.createTrip(name: "Other", diveIDs: [taken], origin: .manual, now: t0))
        let suggestion = TripSuggestion(kind: .newTrip, diveIDs: [a, taken, b], hintName: "Red Sea 2026", hintKey: key)
        let id = try XCTUnwrap(library.accept(suggestion, now: t0))
        let trip = try XCTUnwrap(library.trip(withID: id))
        XCTAssertEqual(trip.memberIDs, [a, b], "그 사이 다른 여행에 들어간 다이브는 옮기지 않는다")
        XCTAssertEqual(trip.name, "Red Sea 2026")
        XCTAssertEqual(trip.origin, .suggested)
        XCTAssertEqual(library.trip(withID: other)?.memberIDs, [taken])
        XCTAssertEqual(library.consumedLegacyNameKeys, [key])

        var again = library
        XCTAssertNil(again.accept(TripSuggestion(kind: .newTrip, diveIDs: [a, b]), now: t0),
                     "모두 이미 묶인 오래된 제안은 아무것도 만들지 않는다")
        XCTAssertEqual(again, library)
    }

    func testS4_acceptExtendAddsToTheTrip() throws {
        let a = UUID(), b = UUID(), c = UUID()
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "Dahab", diveIDs: [a], origin: .suggested, now: t0))
        XCTAssertEqual(library.accept(TripSuggestion(kind: .extend(tripID: id), diveIDs: [b, c]), now: t0), id)
        XCTAssertEqual(library.trip(withID: id)?.memberIDs, [a, b, c])
        XCTAssertEqual(library.trips.count, 1)
        XCTAssertNil(library.accept(TripSuggestion(kind: .extend(tripID: UUID()), diveIDs: [UUID()]), now: t0),
                     "없어진 여행에 더하자는 제안은 아무것도 하지 않는다")
    }

    func testS4_dismissRemembersTheDives() {
        let a = UUID(), b = UUID()
        var library = TripLibrary()
        library.dismiss(TripSuggestion(kind: .newTrip, diveIDs: [a, b, a]), now: t0)
        XCTAssertEqual(library.dismissed, [DismissedTripSuggestion(memberIDs: [a, b], dismissedAt: t0)])
        XCTAssertTrue(library.trips.isEmpty, "닫기는 여행을 만들지 않는다")
        XCTAssertFalse(library.isEmpty, "닫은 제안도 저장할 것이다 — 다시 조르지 않으려면")
    }
}
