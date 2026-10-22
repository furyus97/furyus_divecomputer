//
//  ImportedWallClockTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone 리뷰 major #2) — 오프셋 없는 UDDF의 벽시계를 그대로 보존한다(시간대는 계속 '모름').
//
//  무엇이 깨져 있었나: `<datetime>2025-03-10T10:30:00</datetime>`(Subsurface 등 대부분의 파일)은 가져올 때 이 기기 시간대로
//  절대 시각만 만들고 오프셋은 nil이었다. 그래서 표시·CSV·UDDF가 모두 '지금 이 기기 시간대'로 다시 읽었다 — 서울에서 가져온
//  10:30 다이브가 발리에서는 09:30, 발리에서 가져온 것은 귀국 후 11:30. 오너 결정 §8("현재 iPhone timezone 기준으로 과거 다이브
//  시각을 다시 해석하는 구조 폐기", "표시용 local dive time 보존")을 어겼다. 파일에 적힌 벽시계를 그대로 두는 것은 시간대를
//  추측하는 일이 아니다.
//
//  고정하는 것:
//   · 오프셋 없는 파일: 벽시계 기준(`wallClockOffsetSeconds` = 같은 글자를 UTC로 읽은 순간 − 저장한 절대 시각)을 저장하고,
//     어느 기기 시간대에서 보든 파일의 10:30이 10:30이다. `timeZoneStamp`는 계속 '모름'이다(다이브의 시간대라고 주장하지 않는다).
//   · 서머타임 공백(존재하지 않는 벽시계)에서도 파일의 글자가 그대로 돌아온다.
//   · 오프셋 있는 파일은 기준을 따로 두지 않는다(원본 오프셋이 우선).
//   · 새 필드는 decodeIfPresent — 2.2 TestFlight(154) JSON이 그대로 읽히고, 범위 밖 값은 버린다.
//   · 내보내기: 시간대를 모르는 가져온 다이브는 파일의 벽시계를 **오프셋 없이** 쓴다(CSV utc_offset 빈칸) — 이 기기의 오프셋을
//     붙이면 다시 가져올 때 추측이 '파일 오프셋'으로 둔갑한다. 다른 기기에서 다시 가져와도 같은 벽시계.
//   · 날짜 범위 선택도 파일의 날짜로.
//   · 마이그레이션: 2.2 TestFlight에서 이미 가져온 다이브(오프셋도 기준도 없음)는 처음 읽을 때 이 기기의 지금 시간대로 **한 번**
//     고정한다 — 지금 보이는 시각 보존(§8 마지막 항). 멱등, 절대 시각 불변, 이미 아는 다이브는 그대로. 로드 두 경로가 고정하고 쓴다.
//

import XCTest
@testable import DiveComputer

final class ImportedWallClockTests: XCTestCase {

    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let bali = TimeZone(identifier: "Asia/Makassar")!
    private let newYork = TimeZone(identifier: "America/New_York")!

    private func uddf(_ datetime: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">
          <generator><name>Subsurface Divelog</name></generator>
          <profiledata><repetitiongroup id="g">
            <dive id="a"><informationbeforedive><datetime>\(datetime)</datetime></informationbeforedive>
              <informationafterdive><diveduration>2400</diveduration><greatestdepth>18.5</greatestdepth></informationafterdive></dive>
          </repetitiongroup></profiledata>
        </uddf>
        """.utf8)
    }

    private func imported(_ datetime: String, on device: TimeZone) throws -> ImportedDiveLog {
        try XCTUnwrap(UDDFImporter.parse(data: uddf(datetime), fileName: "t.uddf", defaultTimeZone: device).dives.first)
    }

    private func csvRow(_ doc: String) -> [String: String] {
        let lines = doc.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\r\n").filter { !$0.isEmpty }
        let header = lines[0].components(separatedBy: ",")
        let values = lines[1].components(separatedBy: ",")
        return Dictionary(uniqueKeysWithValues: zip(header, values))
    }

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
                if let r = line.range(of: " //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 데이터 모델

    /// 2.2 TestFlight(154)가 저장한 가져온 다이브(두 시간대 키 모두 없음)와, 기준이 있는 새 다이브.
    func testNewFieldDecodesFromBuild154JSONAndRoundTrips() throws {
        let build154 = #"[{"id":"0B6F7E2A-7C1D-4E3B-9A55-5D2C1B0A9F01","date":762000000,"sourceName":"Subsurface Divelog","duration":2400,"maxDepth":18.5,"notes":"","buddy":"","samples":[]}]"#
        let old = try XCTUnwrap(try JSONDecoder().decode([ImportedDiveLog].self, from: Data(build154.utf8)).first)
        XCTAssertNil(old.utcOffsetSeconds)
        XCTAssertNil(old.wallClockOffsetSeconds, "키가 없는 옛 기록에 기준을 지어냈다")
        XCTAssertNil(old.wallClockZone)

        let withBasis = #"{"date":762000000,"wallClockOffsetSeconds":32400}"#
        let decoded = try JSONDecoder().decode(ImportedDiveLog.self, from: Data(withBasis.utf8))
        XCTAssertEqual(decoded.wallClockOffsetSeconds, 32400)
        XCTAssertEqual(try JSONDecoder().decode(ImportedDiveLog.self, from: JSONEncoder().encode(decoded)).wallClockOffsetSeconds, 32400,
                       "저장·재로드에서 기준을 잃었다")
        let outOfRange = #"{"date":762000000,"wallClockOffsetSeconds":999999}"#
        XCTAssertNil(try JSONDecoder().decode(ImportedDiveLog.self, from: Data(outOfRange.utf8)).wallClockOffsetSeconds)
        let wrongType = #"{"date":762000000,"wallClockOffsetSeconds":"+09:00"}"#
        XCTAssertNil(try JSONDecoder().decode(ImportedDiveLog.self, from: Data(wrongType.utf8)).wallClockOffsetSeconds,
                     "형식이 틀린 값 하나가 가져온 다이브 파일 전체의 디코드를 깨뜨린다")

        // 원본 오프셋이 있으면 그쪽이 우선 — 기준은 쓰지 않는다.
        var both = decoded
        both.utcOffsetSeconds = 28800
        XCTAssertNil(both.wallClockZone)
        XCTAssertEqual(both.displayZone(fallback: newYork).secondsFromGMT(for: both.date), 28800)
        XCTAssertEqual(decoded.displayZone(fallback: newYork).secondsFromGMT(for: decoded.date), 32400)
        XCTAssertFalse(decoded.timeZoneStamp.isKnown, "벽시계 기준을 다이브의 시간대라고 주장했다")
    }

    // MARK: - 가져오기

    func testAnOffsetlessFileShowsItsOwnWallClockOnEveryDevice() throws {
        let inSeoul = try imported("2025-03-10T10:30:00", on: seoul)
        XCTAssertNil(inSeoul.utcOffsetSeconds, "오프셋 없는 파일에 시간대를 지어냈다")
        XCTAssertFalse(inSeoul.timeZoneStamp.isKnown)
        XCTAssertEqual(inSeoul.wallClockOffsetSeconds, 32400)
        for device in [seoul, bali, newYork] {
            XCTAssertEqual(DiveLocalTime.clock24(inSeoul.date, in: inSeoul.displayZone(fallback: device)), "10:30",
                           "파일의 10:30이 \(device.identifier)에서 다른 시각으로 다시 해석됐다")
            XCTAssertEqual(DiveLocalTime.localDay(inSeoul.date, in: inSeoul.displayZone(fallback: device)).day, 10)
        }
        // 발리에서 가져와도 벽시계는 같다(절대 시각은 가져온 기기 기준 — 알 수 없는 값이다).
        let inBali = try imported("2025-03-10T10:30:00", on: bali)
        XCTAssertEqual(DiveLocalTime.clock24(inBali.date, in: inBali.displayZone(fallback: seoul)), "10:30",
                       "발리에서 가져온 다이브가 귀국 후 11:30으로 보인다")

        // 오프셋 있는 파일은 원본 오프셋이 전부다.
        let withOffset = try imported("2025-03-10T10:30:00+08:00", on: seoul)
        XCTAssertEqual(withOffset.utcOffsetSeconds, 28800)
        XCTAssertNil(withOffset.wallClockOffsetSeconds, "원본 오프셋이 있는데 기준을 따로 저장했다")
        XCTAssertEqual(DiveLocalTime.clock24(withOffset.date, in: withOffset.displayZone(fallback: newYork)), "10:30")
    }

    func testAWallClockInsideADaylightSavingGapComesBackExactly() throws {
        // 2025-03-09 02:30은 뉴욕에 존재하지 않는다(02:00 → 03:00). 기기 오프셋을 그대로 쓰면 한 시간 어긋난다.
        let gap = try imported("2025-03-09T02:30:00", on: newYork)
        XCTAssertEqual(DiveLocalTime.clock24(gap.date, in: gap.displayZone(fallback: seoul)), "02:30")
        let fall = try imported("2025-11-02T01:30:00", on: newYork)   // 겹치는 한 시간
        XCTAssertEqual(DiveLocalTime.clock24(fall.date, in: fall.displayZone(fallback: seoul)), "01:30")
    }

    // MARK: - 내보내기 · 선택

    func testExportWritesTheFileWallClockWithoutInventingAnOffset() throws {
        let dive = try imported("2025-03-10T10:30:00", on: seoul)
        let row = csvRow(DiveLogCSVExporter.document(logs: [], imported: [dive], timeZone: bali))
        XCTAssertEqual(row["date_time"], "2025-03-10T10:30:00", "시간대를 모르는 다이브에 이 기기의 오프셋을 붙였다")
        XCTAssertEqual(row["utc_offset"], "", "모르는 오프셋을 지어냈다")

        let xml = UDDFWriter.document(logs: [], imported: [dive], generatorVersion: "t",
                                      exportedAt: dive.date, timeZone: bali).xml
        XCTAssertTrue(xml.contains("<datetime>2025-03-10T10:30:00</datetime>"), "UDDF가 원본 파일의 벽시계를 바꿨다")
        XCTAssertTrue(xml.contains("rg_day_2025-03-10"), "반복 그룹 날짜도 파일의 날짜")

        // 다른 기기(뉴욕)에서 다시 가져와도 같은 벽시계, 여전히 '모름'.
        let back = try XCTUnwrap(UDDFImporter.parse(data: Data(xml.utf8), fileName: "rt.uddf", defaultTimeZone: newYork).dives.first)
        XCTAssertFalse(back.timeZoneStamp.isKnown, "왕복에서 추측이 '파일 오프셋'으로 둔갑했다")
        XCTAssertEqual(DiveLocalTime.clock24(back.date, in: back.displayZone(fallback: seoul)), "10:30")

        // 원본 오프셋이 있는 다이브는 종전처럼 오프셋까지.
        let withOffset = try imported("2025-03-10T10:30:00+08:00", on: seoul)
        let offRow = csvRow(DiveLogCSVExporter.document(logs: [], imported: [withOffset], timeZone: bali))
        XCTAssertEqual(offRow["date_time"], "2025-03-10T10:30:00+08:00")
        XCTAssertEqual(offRow["utc_offset"], "+08:00")
    }

    func testDateRangeSelectionUsesTheFileDay() throws {
        // 서울 기기에서 가져온 3월 10일 00:30 — 뉴욕 달력으로 다시 읽으면 3월 9일이다.
        let dive = try imported("2025-03-10T00:30:00", on: seoul)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = newYork
        func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2025, month: 3, day: d, hour: 12))! }
        let on10 = DiveLogExportSelection.select(logs: [], imported: [dive], scope: .dateRange(from: day(10), to: day(10)),
                                                 includeImported: true, calendar: cal)
        XCTAssertEqual(on10.imported.count, 1, "파일에 3월 10일로 적힌 다이브가 3월 10일 범위에서 빠졌다")
        let on9 = DiveLogExportSelection.select(logs: [], imported: [dive], scope: .dateRange(from: day(9), to: day(9)),
                                                includeImported: true, calendar: cal)
        XCTAssertTrue(on9.imported.isEmpty)
    }

    // MARK: - 마이그레이션(2.2 TestFlight에서 이미 가져온 다이브)

    func testBuild154ImportsArePinnedOnceToWhatTheyShowNow() throws {
        let when = Date(timeIntervalSinceReferenceDate: 762_000_000)
        let legacy = ImportedDiveLog(sourceName: "Subsurface Divelog", date: when, duration: 2400, maxDepth: 18)
        let shownBefore = DiveLocalTime.yearMonthDayTime(when, in: legacy.displayZone(fallback: seoul))

        let first = ImportedDiveWallClock.pinningLegacy([legacy], zone: seoul)
        XCTAssertEqual(first.changed, 1)
        let pinned = first.dives[0]
        XCTAssertEqual(pinned.wallClockOffsetSeconds, seoul.secondsFromGMT(for: when))
        XCTAssertEqual(pinned.date, legacy.date, "고정이 절대 시각을 바꿨다")
        XCTAssertNil(pinned.utcOffsetSeconds, "고정이 원본 오프셋을 지어냈다")
        XCTAssertFalse(pinned.timeZoneStamp.isKnown)
        XCTAssertEqual(DiveLocalTime.yearMonthDayTime(when, in: pinned.displayZone(fallback: bali)), shownBefore,
                       "고정 뒤 여행하면 보이던 시각이 바뀐다")

        let again = ImportedDiveWallClock.pinningLegacy(first.dives, zone: newYork)
        XCTAssertEqual(again.changed, 0, "멱등이 아니다 — 여행 뒤 두 번째 실행이 첫 고정을 덮는다")
        XCTAssertEqual(again.dives[0].wallClockOffsetSeconds, pinned.wallClockOffsetSeconds)

        var withOffset = legacy
        withOffset.utcOffsetSeconds = 28800
        var fromFile = legacy
        fromFile.wallClockOffsetSeconds = -18000
        let untouched = ImportedDiveWallClock.pinningLegacy([withOffset, fromFile], zone: seoul)
        XCTAssertEqual(untouched.changed, 0)
        XCTAssertEqual(untouched.dives, [withOffset, fromFile], "이미 아는 다이브를 다시 적었다")
    }

    func testBothLoadPathsPinAndPersist() throws {
        let ext = try compactSource("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift")
        XCTAssertEqual(ext.components(separatedBy: "ImportedDiveWallClock.pinningLegacy(").count - 1, 2,
                       "정상 로드와 부분 복원 두 경로가 고정해야 한다")
        XCTAssertTrue(ext.contains("if pinned.changed > 0 { persistImportedLogs()"),
                      "고정을 파일에 쓰지 않으면 다음 실행이 그때의 시간대로 다시 고정한다")
    }
}
