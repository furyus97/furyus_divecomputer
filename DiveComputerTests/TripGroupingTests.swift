//
//  TripGroupingTests.swift
//  DiveComputerTests
//
//  2.2 (lane F) — 로그북 '여행' 묶음과 여행 이름.
//
//  고정하는 계약:
//   G1  이웃한 두 다이브는 간격 ≤ 2일(앞 다이브 종료 → 다음 시작) 그리고 ≤ 100 km면 같은 여행.
//   G2  어느 한쪽에 좌표가 없으면 시간만으로 — 장소 이름은 묶음을 가르지 않는다(이름은 제목·검색에만).
//       분할된 새 여행은 이전 여행의 위치를 물려받지 않는다.
//   G3  입력 순서와 무관, 최신 여행 먼저, 여행 id = 첫 다이브 id, 요약(수·시간·최대 수심·제목).
//   N1  이름은 첫 다이브 id를 키로 이 기기에만 — 재묶음(더 이른 다이브 추가·첫 다이브 삭제·분할)에도 가능하면 살아남는다.
//       이름을 바꿔도 메모리에 없는 여행의 이름은 지우지 않고, 초기화한 여행에 합쳐진 다른 이름이 되살아나지 않는다.
//   N2  이름 맵은 2.2 초판의 모양(memberIDs 없음)도 읽는다.
//   L1  로그북의 기본 모드는 오늘과 같은 '모든 다이브', 여행 묶음은 여행 모드에서만 계산한다.
//       (2.2 wave1, 오너 결정 2026-09-27 §11: 묶음은 이제 제안이다 — 승인한 여행만 저장·표시한다. 이 파일의 G/N 계약은
//        제안 휴리스틱과 옛 이름 맵의 규칙으로 그대로 유효하다. 저장·제안·이전은 TripStoreTests / TripSuggestionsTests /
//        TripsCardMigrationTests가 맡는다.)
//   P1  날짜 범위의 끝은 마지막 다이브의 시작 날짜(자정을 넘긴 야간 다이브가 이틀짜리 범위가 되지 않는다).
//

import XCTest
@testable import DiveComputer

final class TripGroupingTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Fixtures

    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)   // 2026-05 무렵
    private let hour: TimeInterval = 3600
    private let day: TimeInterval = 86_400

    // 실제 다이브 사이트 좌표
    private let seogwipo = DiveCoordinate(latitude: 33.2286, longitude: 126.5675)
    private let jejuCity = DiveCoordinate(latitude: 33.4996, longitude: 126.5312)      // 서귀포에서 약 30 km
    private let seoul = DiveCoordinate(latitude: 37.5665, longitude: 126.9780)         // 약 480 km
    private let busan = DiveCoordinate(latitude: 35.1796, longitude: 129.0756)

    private func log(at start: TimeInterval, minutes: Double = 45, depth: Double = 18,
                     entry: DiveCoordinate? = nil, location: String? = nil,
                     mode: DiveMode = .scuba, tag: String? = nil) -> DiveLog {
        var l = DiveLog(date: base.addingTimeInterval(start), maxDepth: depth, avgDepth: depth / 2,
                        duration: minutes * 60, avgSAC: 15, startBar: 200, endBar: 60, tankConfig: TankConfig(),
                        location: location, entryPoint: entry, diveMode: mode)
        l.freediveDiscipline = tag
        return l
    }

    private func ids(_ trips: [DiveTrip]) -> [[UUID]] { trips.map { $0.logs.map(\.id) } }

    // MARK: - G1 time and distance

    func testG1_sameAreaWithinTwoDaysIsOneTrip() {
        let a = log(at: 0, entry: seogwipo, location: "Seogwipo")
        let b = log(at: 3 * hour, entry: seogwipo, location: "Seogwipo")
        let c = log(at: day + 2 * hour, entry: jejuCity, location: "Jeju")
        let trips = TripGrouping.group([a, b, c])
        XCTAssertEqual(ids(trips), [[a.id, b.id, c.id]])
    }

    func testG1_gapIsMeasuredFromTheEndOfThePreviousDiveAndTwoDaysIsInclusive() {
        let a = log(at: 0, minutes: 60)
        let exactlyTwoDays = log(at: hour + 2 * day)            // 종료(1 h) + 정확히 2일
        XCTAssertEqual(TripGrouping.group([a, exactlyTwoDays]).count, 1, "간격 = 2일은 같은 여행(≤)")
        let justOver = log(at: hour + 2 * day + 1)
        XCTAssertEqual(TripGrouping.group([a, justOver]).count, 2, "2일 + 1초는 다른 여행")
        XCTAssertEqual(TripGrouping.joins(gap: -600, tripCoordinate: nil, coordinate: nil), true,
                       "겹치는 기록은 같은 여행")
    }

    func testG1_farApartOnTheSameDayIsTwoTrips() {
        let a = log(at: 0, entry: seogwipo)
        let b = log(at: 5 * hour, entry: seoul)
        XCTAssertEqual(ids(TripGrouping.group([a, b])), [[b.id], [a.id]], "480 km — 다른 여행, 최신 먼저")
        XCTAssertLessThan(TripGrouping.distanceMeters(seogwipo, jejuCity), 40_000)
        XCTAssertGreaterThan(TripGrouping.distanceMeters(seogwipo, seoul), 400_000)
    }

    func testG1_consecutiveRuleChainsARoadTrip() {
        // 약 80 km씩 동쪽으로 — 첫 곳과 마지막은 160 km지만 이웃끼리는 100 km 안이다.
        let p0 = DiveCoordinate(latitude: 35.0, longitude: 128.0)
        let p1 = DiveCoordinate(latitude: 35.0, longitude: 128.88)
        let p2 = DiveCoordinate(latitude: 35.0, longitude: 129.76)
        XCTAssertGreaterThan(TripGrouping.distanceMeters(p0, p2), 150_000)
        let trips = TripGrouping.group([log(at: 0, entry: p0), log(at: day, entry: p1), log(at: 2 * day, entry: p2)])
        XCTAssertEqual(trips.count, 1)
    }

    // MARK: - G2 fallbacks

    /// 규칙 전체 — joins 표. 이름은 인자조차 아니다(이름이 다르다는 것은 100 km를 넘었다는 증거가 아니다).
    func testG2_joinsTable() {
        let twoDays = TripGrouping.maxGap
        let rows: [(gap: TimeInterval, trip: DiveCoordinate?, next: DiveCoordinate?, joins: Bool, why: String)] = [
            (hour, seogwipo, jejuCity, true, "좌표 둘 — 30 km"),
            (hour, seogwipo, seoul, false, "좌표 둘 — 480 km"),
            (hour, seogwipo, nil, true, "다음 다이브에 좌표 없음 → 시간만"),
            (hour, nil, busan, true, "여행 쪽에 좌표 없음 → 시간만"),
            (hour, nil, nil, true, "위치 없음 → 시간만"),
            (twoDays, seogwipo, jejuCity, true, "2일은 포함"),
            (twoDays + 1, nil, nil, false, "2일 + 1초는 좌표와 무관하게 다른 여행"),
            (twoDays + 1, seogwipo, seogwipo, false, "같은 자리여도 간격이 넘으면 다른 여행"),
            (-600, seogwipo, seoul, false, "겹쳐도 480 km면 다른 여행"),
        ]
        for row in rows {
            XCTAssertEqual(TripGrouping.joins(gap: row.gap, tripCoordinate: row.trip, coordinate: row.next), row.joins, row.why)
        }
    }

    /// 리뷰 F2 — 다합의 한 주: GPS가 있는 'Dahab' 두 다이브 사이에 GPS 없이 'Blue Hole'이라고 적은 다이브.
    /// 좌표 없이 이름만 있는 로그는 다이버가 입력한 것이다(역지오코딩 이름은 언제나 좌표와 함께 온다). 한 여행이다.
    func testG2_aTypedSiteNameWithoutCoordinatesNeverSplitsATrip() {
        let dahab = DiveCoordinate(latitude: 28.5720, longitude: 34.5395)
        let lighthouse = DiveCoordinate(latitude: 28.5003, longitude: 34.5160)   // 약 8 km
        let a = log(at: 0, entry: dahab, location: "Dahab")
        let b = log(at: 5 * hour, location: "Blue Hole")                        // GPS 못 잡음, 직접 입력
        let c = log(at: day, entry: lighthouse, location: "Dahab")
        let trips = TripGrouping.group([a, b, c])
        XCTAssertEqual(ids(trips), [[a.id, b.id, c.id]])
        XCTAssertEqual(trips.first?.autoTitle, "Dahab", "이름은 제목에만 쓰인다 — 가장 많이 나온 이름")

        // 좌표가 하나도 없고 이름만 모두 다른 경우도 시간만으로.
        let k1 = log(at: 0, location: "Kaş"), k2 = log(at: 4 * hour, location: " kas "), k3 = log(at: 8 * hour, location: "Dahab")
        XCTAssertEqual(TripGrouping.group([k1, k2, k3]).count, 1, "이름 불일치는 분할 근거가 아니다")
    }

    /// 분할 뒤의 새 여행은 이전 여행의 좌표를 물려받지 않는다(리뷰 테스트 공백 b).
    /// 서귀포 여행 → 2일 넘는 간격 → 좌표 없는 첫 다이브 → 부산 다이브: 부산은 새 여행에 이어져야 한다.
    func testG2_aSplitDoesNotCarryThePreviousTripsCoordinate() {
        let s1 = log(at: 0, entry: seogwipo)
        let s2 = log(at: 3 * hour, entry: seogwipo)
        let firstNoFix = log(at: 6 * day)                                   // 새 여행의 첫 다이브, 좌표 없음
        let busanDive = log(at: 6 * day + 4 * hour, entry: busan)           // 서귀포에서 약 300 km
        XCTAssertGreaterThan(TripGrouping.distanceMeters(seogwipo, busan), 250_000)
        let trips = TripGrouping.group([s1, s2, firstNoFix, busanDive])
        XCTAssertEqual(ids(trips), [[firstNoFix.id, busanDive.id], [s1.id, s2.id]],
                       "이전 여행의 서귀포와 비교하면 부산 다이브가 세 번째 여행으로 떨어진다")
    }

    func testG2_logsWithoutLocationJoinByTimeOnly() {
        let a = log(at: 0, entry: seogwipo, location: "Seogwipo")
        let b = log(at: 5 * hour)                       // 위치 권한 꺼짐
        let c = log(at: day, location: nil)
        XCTAssertEqual(TripGrouping.group([a, b, c]).count, 1)
        // 좌표만 있는 로그 뒤에 이름만 있는 로그 — 비교할 수 있는 축이 없으면 시간만.
        let d = log(at: 0, entry: busan)
        let e = log(at: 3 * hour, location: "Somewhere")
        XCTAssertEqual(TripGrouping.group([d, e]).count, 1)
    }

    func testG2_zeroAndInvalidCoordinatesAreNotCoordinates() {
        XCTAssertNil(TripGrouping.coordinate(of: log(at: 0, entry: DiveCoordinate(latitude: 0, longitude: 0))))
        XCTAssertNil(TripGrouping.coordinate(of: log(at: 0, entry: DiveCoordinate(latitude: 120, longitude: 0))))
        var exitOnly = log(at: 0)
        exitOnly.exitPoint = seoul
        XCTAssertEqual(TripGrouping.coordinate(of: exitOnly), seoul, "입수 좌표가 없으면 출수 좌표")
        // (0,0) 로그는 좌표 없는 로그처럼 시간으로 묶인다(서울 다이브와 480 km로 오판하지 않는다).
        let a = log(at: 0, entry: seoul)
        let b = log(at: hour, entry: DiveCoordinate(latitude: 0, longitude: 0))
        XCTAssertEqual(TripGrouping.group([a, b]).count, 1)
    }

    // MARK: - G3 determinism and summary

    func testG3_orderIndependentNewestFirstAndIdIsFirstDive() {
        let trip1 = [log(at: 0, entry: seogwipo), log(at: 2 * hour, entry: seogwipo), log(at: day, entry: jejuCity)]
        let trip2 = [log(at: 10 * day, entry: busan), log(at: 10 * day + 3 * hour, entry: busan)]
        let all = trip1 + trip2
        let grouped = TripGrouping.group(all)
        XCTAssertEqual(ids(TripGrouping.group(all.shuffled())), ids(grouped))
        XCTAssertEqual(ids(TripGrouping.group(all.reversed())), ids(grouped))
        XCTAssertEqual(grouped.map(\.id), [trip2[0].id, trip1[0].id], "최신 여행 먼저, id는 그 여행의 첫 다이브")
        XCTAssertEqual(grouped[1].logsNewestFirst.map(\.id), trip1.reversed().map(\.id))
        XCTAssertTrue(TripGrouping.group([]).isEmpty)
    }

    func testG3_summary() {
        let a = log(at: 0, minutes: 40, depth: 18.4, entry: seogwipo, location: "Seogwipo")
        let b = log(at: 3 * hour, minutes: 50, depth: 27.9, entry: seogwipo, location: "Munseom")
        let c = log(at: day, minutes: 35, depth: 12, entry: seogwipo, location: "seogwipo")
        let sta = log(at: day + 5 * hour, minutes: 3, depth: 0, entry: seogwipo, mode: .freedive, tag: "STA")
        let trip = try! XCTUnwrap(TripGrouping.group([a, b, c, sta]).first)
        XCTAssertEqual(trip.diveCount, 4)
        XCTAssertEqual(trip.totalBottomTime, (40 + 50 + 35 + 3) * 60)
        XCTAssertEqual(trip.maxDepthM, 27.9)
        XCTAssertEqual(trip.startDate, a.date)
        XCTAssertEqual(trip.endDate, sta.date.addingTimeInterval(3 * 60))
        XCTAssertEqual(trip.autoTitle, "Seogwipo", "가장 많이 나온 이름(2회), 처음 나온 철자")

        let staOnly = try! XCTUnwrap(TripGrouping.group([log(at: 0, depth: 0, mode: .freedive, tag: "STA")]).first)
        XCTAssertNil(staOnly.maxDepthM, "STA만 있는 여행에 '0.0 m' 최대 수심을 찍지 않는다")
        XCTAssertNil(staOnly.autoTitle)
        XCTAssertEqual(TripGrouping.mostCommonLocation([log(at: 0, location: "A"), log(at: 1, location: "B")]), "A",
                       "동률이면 먼저 나온 이름")
    }

    func testG3_presentationTitleAndSections() {
        let named = try! XCTUnwrap(TripGrouping.group([log(at: 0, location: "Dahab")]).first)
        XCTAssertEqual(TripPresentation.title(for: named, customName: nil), "Dahab")
        XCTAssertEqual(TripPresentation.title(for: named, customName: "Red Sea 2026"), "Red Sea 2026")
        let unnamed = try! XCTUnwrap(TripGrouping.group([log(at: 0)]).first)
        let untitled = TripPresentation.title(for: unnamed, customName: nil)
        XCTAssertFalse(untitled.contains("%@"))
        XCTAssertFalse(untitled.isEmpty)

        let trips = TripGrouping.group([log(at: 0), log(at: 400 * day), log(at: 800 * day)])
        let years = TripPresentation.yearSections(trips).map(\.year)
        XCTAssertEqual(years, years.sorted(by: >), "최신 연도 먼저")
        XCTAssertEqual(TripPresentation.yearSections(trips).flatMap(\.trips).count, 3)
    }

    func testG3_searchMatchesTitleAndMemberLocations() {
        // 이름이 다른 두 다이브가 한 여행이다 — 검색은 소속 다이브의 장소로도 찾는다.
        let lycia = DiveCoordinate(latitude: 36.2, longitude: 29.64)
        let trips = TripGrouping.group([log(at: 0, entry: lycia, location: "Kaş"), log(at: hour, entry: lycia, location: "Kalkan")])
        XCTAssertEqual(trips.count, 1)
        let trip = try! XCTUnwrap(trips.first)
        XCTAssertTrue(TripGrouping.matches(trip, title: "Lycia", query: "lyc"))
        XCTAssertTrue(TripGrouping.matches(trip, title: "Lycia", query: "kalk"), "소속 다이브의 장소로도 찾는다")
        XCTAssertTrue(TripGrouping.matches(trip, title: "Lycia", query: "kas"), "발음 기호 무시(로그북 검색과 같다)")
        XCTAssertFalse(TripGrouping.matches(trip, title: "Lycia", query: "dahab"))
        XCTAssertTrue(TripGrouping.matches(trip, title: "Lycia", query: "  "))
    }

    // MARK: - N1 naming

    func testN1_nameSurvivesAnEarlierDiveJoiningTheTrip() {
        let b = log(at: day, entry: seogwipo)
        let c = log(at: day + 3 * hour, entry: seogwipo)
        let before = TripGrouping.group([b, c])
        let records = TripNameStore.settingName("Jeju spring", for: before[0], allTrips: before, records: [:])
        XCTAssertEqual(Array(records.keys), [b.id], "키는 이름을 붙일 때의 첫 다이브")
        XCTAssertEqual(TripNameStore.resolve(trips: before, records: records)[b.id], "Jeju spring")

        let a = log(at: 0, entry: seogwipo)                 // 나중에 동기화된 더 이른 다이브
        let after = TripGrouping.group([a, b, c])
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].id, a.id, "첫 다이브가 바뀌었다")
        XCTAssertEqual(TripNameStore.resolve(trips: after, records: records)[a.id], "Jeju spring")
    }

    func testN1_nameSurvivesDeletingTheFirstDive() {
        let a = log(at: 0, entry: seogwipo)
        let b = log(at: 2 * hour, entry: seogwipo)
        let c = log(at: day, entry: seogwipo)
        let trips = TripGrouping.group([a, b, c])
        let records = TripNameStore.settingName("Jeju", for: trips[0], allTrips: trips, records: [:])
        let afterDelete = TripGrouping.group([b, c])
        XCTAssertEqual(TripNameStore.resolve(trips: afterDelete, records: records)[b.id], "Jeju",
                       "키 다이브가 지워져도 이름 붙일 때의 소속 다이브로 다시 찾는다")
    }

    func testN1_splitTripKeepsTheNameOnlyOnTheKeyHalf() {
        let a = log(at: 0)
        let bridge = log(at: 2 * day)
        let c = log(at: 4 * day)
        let whole = TripGrouping.group([a, bridge, c])
        XCTAssertEqual(whole.count, 1)
        let records = TripNameStore.settingName("Long weekend", for: whole[0], allTrips: whole, records: [:])
        let split = TripGrouping.group([a, c])              // 가운데 다이브 삭제 → 4일 간격
        XCTAssertEqual(split.count, 2)
        let names = TripNameStore.resolve(trips: split, records: records)
        XCTAssertEqual(names[a.id], "Long weekend")
        XCTAssertNil(names[c.id], "이름 하나는 여행 하나에만 — 복제하지 않는다")
    }

    func testN1_renameResetAndPruning() {
        let t1 = [log(at: 0), log(at: hour)]
        let t2 = [log(at: 10 * day), log(at: 10 * day + hour)]
        var trips = TripGrouping.group(t1 + t2)
        var records = TripNameStore.settingName("First", for: trips[1], allTrips: trips, records: [:])
        records = TripNameStore.settingName("Second", for: trips[0], allTrips: trips, records: records)
        XCTAssertEqual(records.count, 2)
        records = TripNameStore.settingName("First (edited)", for: trips[1], allTrips: trips, records: records)
        XCTAssertEqual(records.count, 2, "같은 여행의 이름 교체는 기록을 늘리지 않는다")
        XCTAssertEqual(TripNameStore.resolve(trips: trips, records: records)[t1[0].id], "First (edited)")
        XCTAssertEqual(TripNameStore.resolve(trips: trips, records: records)[t2[0].id], "Second", "다른 여행 이름은 그대로")

        records = TripNameStore.settingName("   ", for: trips[0], allTrips: trips, records: records)
        XCTAssertNil(TripNameStore.resolve(trips: trips, records: records)[t2[0].id], "빈 이름 → 자동 이름으로")
        XCTAssertEqual(records.count, 1)

        // 두 번째 여행의 다이브가 메모리에 없을 때(복원 중 등) 다른 여행 이름을 바꿔도 그 이름은 지우지 않는다.
        records = TripNameStore.settingName("Second", for: trips[0], allTrips: trips, records: records)
        trips = TripGrouping.group(t1)
        records = TripNameStore.settingName("Only", for: trips[0], allTrips: trips, records: records)
        XCTAssertEqual(Set(records.keys), [t1[0].id, t2[0].id], "메모리에 없는 여행의 이름을 이름 변경이 지우지 않는다")
        XCTAssertEqual(TripNameStore.resolve(trips: trips, records: records), [t1[0].id: "Only"],
                       "다이브가 없는 이름은 어느 여행에도 보이지 않는다")
        let restored = TripGrouping.group(t1 + t2)
        XCTAssertEqual(TripNameStore.resolve(trips: restored, records: records)[t2[0].id], "Second",
                       "다이브가 다시 올라오면 이름도 돌아온다")

        let long = String(repeating: "가", count: 200)
        let clipped = TripNameStore.settingName(long, for: trips[0], allTrips: trips, records: [:])
        XCTAssertEqual(clipped[t1[0].id]?.name.count, TripNameStore.maxNameLength)
    }

    /// 2단계(키 다이브가 여행의 첫 다이브가 아닐 때)가 3단계(겹침)보다 먼저다 — 3단계만으로는 다른 여행이 이름을 가져간다
    /// (리뷰 테스트 공백 a: 기존 N1 테스트는 3단계의 겹침으로도 통과해 2단계를 지워도 잡지 못했다).
    func testN1_keyDiveClaimsBeforeOverlap() {
        let e = log(at: 0)
        let k = log(at: 3 * hour)
        let m1 = log(at: 10 * day)
        let m2 = log(at: 10 * day + hour)
        let trips = TripGrouping.group([e, k, m1, m2])
        XCTAssertEqual(ids(trips), [[m1.id, m2.id], [e.id, k.id]])
        let orphanKey = UUID()   // 지워진 다이브를 키로 가진 기록 — e·k와 둘 겹친다
        let records: [UUID: TripNameRecord] = [
            k.id: TripNameRecord(name: "Named at k", memberIDs: [k.id, m1.id, m2.id]),
            orphanKey: TripNameRecord(name: "Other", memberIDs: [orphanKey, e.id, k.id]),
        ]
        let names = TripNameStore.resolve(trips: trips, records: records)
        XCTAssertEqual(names[e.id], "Named at k", "키 다이브(k)가 들어 있는 여행이 그 이름을 가진다")
        XCTAssertNil(names[m1.id], "겹침이 더 많아도 키 다이브가 없는 여행은 그 이름을 가져가지 못한다")
    }

    /// 이름 붙은 두 여행이 가운데 다이브로 합쳐진 뒤 이름을 초기화하면 자동 이름이다 — 다른 쪽 이름이 되살아나지 않는다.
    func testN1_resettingAMergedTripDoesNotResurfaceTheOtherName() {
        let a1 = log(at: 0), a2 = log(at: hour)
        let c1 = log(at: 4 * day), c2 = log(at: 4 * day + hour)
        let apart = TripGrouping.group([a1, a2, c1, c2])
        XCTAssertEqual(apart.count, 2)
        var records = TripNameStore.settingName("X", for: apart[1], allTrips: apart, records: [:])
        records = TripNameStore.settingName("Y", for: apart[0], allTrips: apart, records: records)

        let bridge = log(at: 2 * day)                                       // 나중에 동기화된 가운데 다이브
        let merged = TripGrouping.group([a1, a2, bridge, c1, c2])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(TripNameStore.resolve(trips: merged, records: records)[a1.id], "X", "앞 여행의 이름(1단계)")

        let reset = TripNameStore.settingName(nil, for: merged[0], allTrips: merged, records: records)
        XCTAssertNil(TripNameStore.resolve(trips: merged, records: reset)[a1.id],
                     "초기화하면 자동 이름 — 합쳐진 'Y'가 2·3단계로 되살아나지 않는다")
        XCTAssertTrue(reset.isEmpty)
        let renamed = TripNameStore.settingName("Z", for: merged[0], allTrips: merged, records: records)
        XCTAssertEqual(renamed, [a1.id: TripNameRecord(name: "Z", memberIDs: [a1.id, a2.id, bridge.id, c1.id, c2.id])])
    }

    func testN1_persistenceRoundTripIsLocalUserDefaults() throws {
        let suite = "TripGroupingTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let trips = TripGrouping.group([log(at: 0), log(at: hour)])
        let records = TripNameStore.settingName("Anilao", for: trips[0], allTrips: trips, records: [:])
        TripNameStore.save(records, defaults: defaults)
        XCTAssertEqual(TripNameStore.load(defaults: defaults), records)
        XCTAssertNotNil(defaults.data(forKey: "tripNames.v1"))
        XCTAssertEqual(TripNameStore.allKeys, ["tripNames.v1"], "계정 삭제 목록이 소비하는 단일 소스")
        TripNameStore.save([:], defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "tripNames.v1"), "빈 맵은 키를 지운다")
    }

    // MARK: - N2 legacy decode

    func testN2_decodesRecordsWithoutMemberIDsAndIgnoresJunk() {
        let id = UUID()
        let json = """
        {"\(id.uuidString)":{"name":"  Dahab  "},"not-a-uuid":{"name":"x","memberIDs":[]},"\(UUID().uuidString)":{"name":"   "}}
        """
        let records = TripNameStore.decode(Data(json.utf8))
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[id]?.name, "Dahab")
        XCTAssertEqual(records[id]?.memberIDs, [])
        XCTAssertTrue(TripNameStore.decode(Data("garbage".utf8)).isEmpty)
        XCTAssertTrue(TripNameStore.decode(nil).isEmpty)
        let record = try? JSONDecoder().decode(TripNameRecord.self, from: Data("{}".utf8))
        XCTAssertEqual(record, TripNameRecord(name: "", memberIDs: []))
    }

    /// 2026-09-27 의도적 변경: 초판의 상세 화면은 로그가 바뀔 때마다 '처음 소속 다이브와 가장 많이 겹치는 묶음'을 다시 찾았다
    /// (TripDetailView.current). 오너 결정 §11로 여행은 저장된 Trip이 되었고 상세는 **저장된 id**로 찾는다 — 그 도우미는 지웠고,
    /// 같은 상황(첫 다이브 삭제, 여행의 모든 다이브 삭제)을 저장된 여행 기준으로 다시 고정한다.
    func testN2_detailFollowsTheSavedTripThroughLogChanges() throws {
        let a = log(at: 0), b = log(at: hour), c = log(at: 20 * day)
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "Weekend", diveIDs: [a.id, b.id], origin: .suggested,
                                                  now: base))
        let afterDelete = TripResolver.summaries(library: library, logs: [b, c])
        XCTAssertEqual(afterDelete.map(\.id), [id], "첫 다이브를 지워도 같은 여행(같은 id)이다")
        XCTAssertEqual(afterDelete.first?.logs.map(\.id), [b.id])
        XCTAssertTrue(TripResolver.summaries(library: library, logs: [c]).isEmpty, "다이브가 모두 없으면 보이지 않는다")
        XCTAssertNotNil(library.trip(withID: id), "보이지 않을 뿐 저장된 여행은 남는다")
    }

    // MARK: - L1 logbook wiring

    // MARK: - P1 presentation

    func testP1_dateRangeEndsOnTheLastDivesStartDay() throws {
        let en = Locale(identifier: "en_US")
        let cal = Calendar.current
        let night = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 5, day: 10, hour: 23, minute: 20)))
        let nightDive = DiveLog(date: night, maxDepth: 12, avgDepth: 6, duration: 70 * 60, avgSAC: 15, startBar: 200,
                                endBar: 80, tankConfig: TankConfig(), diveMode: .scuba)
        let single = try XCTUnwrap(TripGrouping.group([nightDive]).first)
        XCTAssertFalse(cal.isDate(single.startDate, inSameDayAs: single.endDate), "전제: 자정을 넘겨 끝난 다이브")
        XCTAssertEqual(TripPresentation.dateRange(single, locale: en),
                       night.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: en)),
                       "야간 다이브 하나는 날짜 하나 — 이틀짜리 범위가 아니다")

        let nextDay = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: night))
        let second = DiveLog(date: nextDay, maxDepth: 15, avgDepth: 7, duration: 40 * 60, avgSAC: 15, startBar: 200,
                             endBar: 80, tankConfig: TankConfig(), diveMode: .scuba)
        let two = try XCTUnwrap(TripGrouping.group([nightDive, second]).first)
        XCTAssertEqual(two.diveCount, 2)
        XCTAssertNotEqual(TripPresentation.dateRange(two, locale: en),
                          night.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: en)),
                          "다음 날 시작한 다이브가 있으면 범위")
    }

    func testL1_logbookDefaultsToAllDivesAndGroupsOnlyInTripsMode() throws {
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(list.contains("@State private var logbookMode: LogbookMode = .allDives"), "기본 모드는 오늘과 같다")
        XCTAssertTrue(list.contains("} else if logbookMode == .trips { TripListSections(viewModel: viewModel, searchText: searchText)"))
        XCTAssertFalse(list.contains("TripGrouping.group"), "묶음 계산은 여행 섹션 안에서만 — 기본 모드 스크롤 비용 0")
        // 2026-09-27 의도적 변경: 이름은 승인한 Trip의 필드가 되었다(tripNames.v1은 읽기 전용 옛 저장본). 목록·상세·미리보기가
        //   같은 키(trips.v1)를 봐야 이름 변경·승인이 곧바로 보인다. 빈 라이브러리를 쓰면 키를 지우는 규칙은 TripStore.commit으로 옮겼다.
        let trips = compact(try source("DiveComputer/TripViews.swift"))
        XCTAssertEqual(trips.components(separatedBy: "@AppStorage(TripStore.key) private var libraryData: Data = Data()").count - 1, 3,
                       "목록·미리보기·상세가 같은 키를 본다")
        XCTAssertTrue(trips.contains("@AppStorage(TripNameStore.key) private var legacyNamesData: Data = Data()"),
                      "옛 이름 맵은 힌트와 이전을 위해 읽기만 한다")
        XCTAssertTrue(trips.contains("if dynamicTypeSize.isAccessibilitySize"), "접근성 크기에서 행을 재배치한다")
        XCTAssertTrue(trips.contains("if library.isEmpty { data.wrappedValue = Data() defaults.removeObject(forKey: key) }"),
                      "빈 라이브러리를 쓰면 키를 지운다 — 빈 값이 남으면 '빈 저장소' 판정이 자료로 센다")
    }
}
