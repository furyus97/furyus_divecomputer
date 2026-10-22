//
//  DiveTimeZoneImportExportTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone, 오너 결정 §8 'Import 시 원본 timezone 정보가 있으면 유지, 없으면 임의 추측 금지') —
//  UDDF 가져오기의 오프셋 보존과, CSV·UDDF 내보내기의 다이브 현지 시각 + 오프셋.
//
//  고정하는 것:
//   · 가져오기: datetime에 오프셋이 있으면(Z 포함) 그 오프셋을 다이브의 시간대로 보존하고, 없으면 nil — 절대 시각을
//     얻으려고 쓴 이 기기 시간대를 다이브의 시간대로 저장하지 않는다.
//   · 내보내기: 각 다이브의 datetime은 그 다이브의 현지 벽시계 + 그 오프셋(오프셋을 무시하는 도구에서도 현지 시각).
//     시간대를 모르는 다이브만 문서 시간대. CSV `utc_offset` 열도 같은 오프셋.
//   · 왕복: 발리 다이브를 UDDF로 내보내 뉴욕 기기에서 가져와도 같은 순간·같은 현지 시각(10:00).
//   · 날짜 범위 선택은 다이브의 현지 날짜로 — 로그북에 '26일'로 찍힌 다이브가 26일 범위에서 빠지지 않는다.
//

import XCTest
@testable import DiveComputer

final class DiveTimeZoneImportExportTests: XCTestCase {

    /// 2026-09-26 02:00:00 UTC = 발리 10:00 = 서울 11:00.
    private let start = Date(timeIntervalSince1970: 1_790_388_000)
    private let bali = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func log(start s: Date? = nil, stamp: DiveTimeZoneStamp? = nil) -> DiveLog {
        var l = DiveLog(date: s ?? start, maxDepth: 18.5, avgDepth: 11.2, duration: 2400, avgSAC: 15,
                        startBar: 200, endBar: 60, tankConfig: TankConfig(), diveMode: .scuba)
        l.timeZoneStamp = stamp ?? bali
        return l
    }

    private func csvRow(_ doc: String) -> [String: String] {
        let lines = doc.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\r\n").filter { !$0.isEmpty }
        let header = lines[0].components(separatedBy: ",")
        let values = lines[1].components(separatedBy: ",")
        return Dictionary(uniqueKeysWithValues: zip(header, values))
    }

    // MARK: - 가져오기

    func testImportKeepsARealOffsetAndNeverStoresTheDeviceZone() throws {
        let plus2 = try XCTUnwrap(UDDFImporter.dateAndOffset("2024-05-10T11:12:05+02:00", defaultTimeZone: seoul))
        XCTAssertEqual(plus2.utcOffsetSeconds, 7200)
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.dateAndOffset("2024-05-10T09:12:05Z", defaultTimeZone: seoul)).utcOffsetSeconds, 0,
                       "'Z'는 UTC라는 정보다 — 모름이 아니다")
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.dateAndOffset("2024-05-10T04:42:05-0430", defaultTimeZone: seoul)).utcOffsetSeconds,
                       -16200)
        let bare = try XCTUnwrap(UDDFImporter.dateAndOffset("2024-05-10T11:12:05", defaultTimeZone: berlin))
        XCTAssertNil(bare.utcOffsetSeconds, "오프셋 없는 파일에 이 기기 시간대를 다이브의 시간대로 적었다(추측)")
        XCTAssertEqual(bare.date, UDDFImporter.date("2024-05-10T11:12:05", defaultTimeZone: berlin),
                       "절대 시각은 종전처럼 이 기기 시간대로 해석한다")
        XCTAssertEqual(plus2.date, UDDFImporter.date("2024-05-10T11:12:05+02:00", defaultTimeZone: seoul))
    }

    func testImportedDivesCarryTheFileOffsetOrNothing() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">
          <generator><name>Test</name></generator>
          <profiledata><repetitiongroup id="g">
            <dive id="a"><informationbeforedive><datetime>2026-09-26T10:00:00+08:00</datetime></informationbeforedive>
              <informationafterdive><diveduration>2400</diveduration><greatestdepth>18.5</greatestdepth></informationafterdive></dive>
            <dive id="b"><informationbeforedive><datetime>2026-09-27T09:00:00</datetime></informationbeforedive>
              <informationafterdive><diveduration>2400</diveduration><greatestdepth>12</greatestdepth></informationafterdive></dive>
          </repetitiongroup></profiledata>
        </uddf>
        """
        let result = try UDDFImporter.parse(data: Data(xml.utf8), fileName: "t.uddf", defaultTimeZone: newYork)
        XCTAssertEqual(result.dives.count, 2)
        let withOffset = try XCTUnwrap(result.dives.first { $0.sourceDiveID == "a" })
        let bare = try XCTUnwrap(result.dives.first { $0.sourceDiveID == "b" })
        XCTAssertEqual(withOffset.utcOffsetSeconds, 28800)
        XCTAssertEqual(withOffset.date, start)
        XCTAssertEqual(DiveLocalTime.clock24(withOffset.date, in: withOffset.displayTimeZone), "10:00",
                       "가져온 다이브가 원본 현지 시각이 아니라 기기 시간대로 찍힌다")
        XCTAssertNil(bare.utcOffsetSeconds, "오프셋 없는 다이브에 시간대를 지어냈다")
        XCTAssertFalse(bare.timeZoneStamp.isKnown)
    }

    // MARK: - 내보내기

    func testCSVWritesEachDivesLocalTimeWithItsOffset() {
        let row = csvRow(DiveLogCSVExporter.document(logs: [log()], imported: [], timeZone: seoul))
        XCTAssertEqual(row["date_time"], "2026-09-26T10:00:00+08:00", "다이브 현지 벽시계 + 그 오프셋")
        XCTAssertEqual(row["utc_offset"], "+08:00")

        let unknown = csvRow(DiveLogCSVExporter.document(logs: [log(stamp: .unknown)], imported: [], timeZone: seoul))
        XCTAssertEqual(unknown["date_time"], "2026-09-26T11:00:00+09:00", "시간대를 모르는 다이브는 문서 시간대")

        var imported = ImportedDiveLog(sourceName: "Test", date: start, duration: 2400, maxDepth: 18)
        imported.utcOffsetSeconds = -10800
        let imp = csvRow(DiveLogCSVExporter.document(logs: [], imported: [imported], timeZone: seoul))
        XCTAssertEqual(imp["date_time"], "2026-09-25T23:00:00-03:00", "가져온 파일의 오프셋으로 되돌려 적는다")
        XCTAssertEqual(imp["utc_offset"], "-03:00")
    }

    func testUDDFWritesLocalTimeAndRoundTripsThroughImportOnAnotherDevice() throws {
        let xml = UDDFWriter.document(logs: [log()], imported: [], generatorVersion: "t", exportedAt: start, timeZone: seoul).xml
        XCTAssertTrue(xml.contains("<datetime>2026-09-26T10:00:00+08:00</datetime>"),
                      "UDDF datetime이 다이브 현지 시각이 아니다 — Subsurface는 오프셋을 무시하고 이 벽시계를 읽는다")
        XCTAssertTrue(xml.contains("rg_day_2026-09-26"), "반복 그룹의 날짜도 현지 날짜")
        XCTAssertTrue(xml.contains("<datetime>2026-09-26T11:00:00+09:00</datetime>"), "생성 시각(generator)은 문서 시간대")

        let back = try XCTUnwrap(UDDFImporter.parse(data: Data(xml.utf8), fileName: "rt.uddf", defaultTimeZone: newYork).dives.first)
        XCTAssertEqual(back.date, start, "같은 순간이어야 한다")
        XCTAssertEqual(back.utcOffsetSeconds, 28800, "왕복에서 시간대를 잃었다")
        XCTAssertEqual(DiveLocalTime.clock24(back.date, in: back.displayTimeZone), "10:00")

        let unknown = UDDFWriter.document(logs: [log(stamp: .unknown)], imported: [], generatorVersion: "t",
                                          exportedAt: start, timeZone: seoul).xml
        XCTAssertTrue(unknown.contains("<datetime>2026-09-26T11:00:00+09:00</datetime>"))
    }

    func testDateRangeSelectionUsesTheDivesLocalDay() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoul
        let lateNight = log(start: Date(timeIntervalSince1970: 1_790_436_600))   // 발리 26일 23:30 = 서울 27일 00:30
        func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 9, day: d, hour: 12))! }
        let on26 = DiveLogExportSelection.select(logs: [lateNight], imported: [], scope: .dateRange(from: day(26), to: day(26)),
                                                 includeImported: false, calendar: cal)
        XCTAssertEqual(on26.logs.count, 1, "로그북에 26일로 찍힌 다이브가 26일 범위에서 빠졌다")
        let on27 = DiveLogExportSelection.select(logs: [lateNight], imported: [], scope: .dateRange(from: day(27), to: day(27)),
                                                 includeImported: false, calendar: cal)
        XCTAssertTrue(on27.logs.isEmpty, "서울 달력의 날짜로 골랐다")

        var zoneless = lateNight
        zoneless.timeZoneStamp = .unknown
        let legacy = DiveLogExportSelection.select(logs: [zoneless], imported: [], scope: .dateRange(from: day(27), to: day(27)),
                                                   includeImported: false, calendar: cal)
        XCTAssertEqual(legacy.logs.count, 1, "시간대를 모르는 다이브는 달력의 시간대 — 종전과 같다")
    }
}
