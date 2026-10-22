//
//  UDDFImportTests.swift
//  DiveComputerTests
//
//  v2.2 (lane A) — UDDF 가져오기. Subsurface 형식 픽스처(Fixtures/subsurface_export.uddf)를 읽어
//  값·단위 변환·빠진 선택 요소·읽을 수 없는 다이브·오류 문구를 고정한다.
//

import XCTest
@testable import DiveComputer

final class UDDFImportTests: XCTestCase {

    // #filePath는 헬퍼에만 — 인자를 받는 test 메서드는 XCTest가 실행하지 않는다.
    private func fixtureData(file: StaticString = #filePath) throws -> Data {
        let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            .appendingPathComponent("Fixtures/subsurface_export.uddf")
        return try Data(contentsOf: url)
    }

    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func parseFixture() throws -> UDDFImportResult {
        try UDDFImporter.parse(data: try fixtureData(), fileName: "subsurface_export.uddf",
                               importedAt: Date(timeIntervalSince1970: 1_800_000_000), defaultTimeZone: berlin)
    }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0, tz: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    // MARK: - Fixture

    func testFixtureReadsThreeDivesAndCountsTheUndatedOneAsUnreadable() throws {
        let result = try parseFixture()
        XCTAssertEqual(result.generatorName, "Subsurface Divelog")
        XCTAssertEqual(result.dives.count, 3)
        XCTAssertEqual(result.unreadableDiveCount, 1, "날짜 없는 dive_103은 받지 않고 센다")
        XCTAssertFalse(result.fileWasIncomplete)
        XCTAssertEqual(result.dives.map(\.sourceDiveID), ["dive_101", "dive_102", "dive_104_manual"], "날짜순")
        XCTAssertTrue(result.dives.allSatisfy { $0.sourceFileName == "subsurface_export.uddf" })
    }

    func testCompleteDiveValuesAndSIUnitConversion() throws {
        let dive = try XCTUnwrap(parseFixture().dives.first { $0.sourceDiveID == "dive_101" })
        // 오프셋 없는 datetime은 기기 시간대(여기서는 Berlin)로 해석한다.
        XCTAssertEqual(dive.date, date(2024, 5, 10, 9, 12, tz: berlin))
        XCTAssertEqual(dive.duration, 2820)
        XCTAssertEqual(dive.maxDepth, 24.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(dive.avgDepth), 14.1, accuracy: 0.001, "원본 averagedepth 우선")
        // 켈빈 → 섭씨. 최저는 lowesttemperature와 샘플 중 낮은 쪽.
        XCTAssertEqual(try XCTUnwrap(dive.waterTempMin), 24.0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(dive.waterTempMax), 26.0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(dive.oxygenPercent), 32, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(dive.heliumPercent), 0, accuracy: 0.01)
        XCTAssertEqual(dive.gasLabel, "EAN32")
        XCTAssertEqual(try XCTUnwrap(dive.tankVolumeLiters), 12, accuracy: 0.001, "Subsurface는 L로 쓴다")
        XCTAssertEqual(try XCTUnwrap(dive.startBar), 200, accuracy: 0.01, "Pa → bar")
        XCTAssertEqual(try XCTUnwrap(dive.endBar), 65, accuracy: 0.01)
        XCTAssertEqual(dive.siteName, "Blue Hole, Dahab")
        XCTAssertEqual(try XCTUnwrap(dive.latitude), 28.572, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(dive.longitude), 34.537, accuracy: 1e-6)
        XCTAssertEqual(dive.buddy, "Jane Doe")
        XCTAssertEqual(dive.notes, "Turtle at the arch.\nMild current < 0.5 kn")
        XCTAssertEqual(dive.diveNumber, 101)
        XCTAssertEqual(dive.sourceComputer, "Suunto D5", "이름과 모델이 같으면 한 번만")
        // 샘플은 divetime 그대로 — 간격이 고르지 않다(0, 30, 90, 600 …).
        XCTAssertEqual(dive.samples.map(\.t), [0, 30, 90, 600, 1800, 2400, 2820])
        XCTAssertEqual(dive.samples.map(\.depth), [0, 8.4, 18.2, 24.3, 12, 5, 0])
        XCTAssertEqual(try XCTUnwrap(dive.samples[0].temperature), 26.0, accuracy: 0.01)
        XCTAssertNil(dive.samples[1].temperature)
    }

    func testMinimalDiveDerivesWhatTheFileLeftOut() throws {
        let dive = try XCTUnwrap(parseFixture().dives.first { $0.sourceDiveID == "dive_102" })
        XCTAssertEqual(dive.date, date(2024, 5, 10, 13, 40, tz: berlin), "공백 구분 · 초 없음")
        XCTAssertEqual(dive.duration, 1320, "diveduration이 없으면 마지막 샘플의 divetime")
        XCTAssertEqual(dive.maxDepth, 10, accuracy: 0.001)
        // 시간가중 평균: (0→10 60 s) 300 + (10 1200 s) 12000 + (10→0 60 s) 300 = 12600 / 1320.
        XCTAssertEqual(try XCTUnwrap(dive.avgDepth), 12600.0 / 1320.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(dive.oxygenPercent), 21, accuracy: 0.01, "탱크가 없으면 첫 switchmix")
        XCTAssertEqual(dive.gasLabel, "Air")
        XCTAssertEqual(try XCTUnwrap(dive.waterTempMin), 22.0, accuracy: 0.01, "섭씨로 쓴 값도 받는다")
        XCTAssertNil(dive.tankVolumeLiters)
        XCTAssertNil(dive.startBar)
        XCTAssertNil(dive.siteName)
        XCTAssertEqual(dive.buddy, "")
        XCTAssertEqual(dive.notes, "")
    }

    func testManualDiveWithoutSamplesIsKept() throws {
        let dive = try XCTUnwrap(parseFixture().dives.first { $0.sourceDiveID == "dive_104_manual" })
        XCTAssertEqual(dive.date, date(2024, 5, 12, 10, 5, 30, tz: berlin))
        XCTAssertEqual(dive.duration, 1800)
        XCTAssertEqual(dive.maxDepth, 15)
        XCTAssertNil(dive.avgDepth, "샘플도 averagedepth도 없으면 평균은 모른다 — 0이 아니다")
        XCTAssertTrue(dive.samples.isEmpty)
        XCTAssertEqual(dive.siteName, "Capernwray & Quarry", "XML 엔티티 해석")
        XCTAssertNil(dive.latitude)
        XCTAssertNil(dive.oxygenPercent, "기체 정보가 없으면 공기로 가정하지 않는다")
    }

    func testTruncatedFileKeepsTheDivesReadBeforeTheBreak() throws {
        let text = try XCTUnwrap(String(data: try fixtureData(), encoding: .utf8))
        let cut = try XCTUnwrap(text.range(of: "<dive id=\"dive_102\">"))
        let truncated = String(text[..<cut.upperBound]) + "<informationbeforedive><datetime>2024-05-10"
        let result = try UDDFImporter.parse(data: Data(truncated.utf8), fileName: "t.uddf", defaultTimeZone: berlin)
        XCTAssertTrue(result.fileWasIncomplete)
        XCTAssertEqual(result.dives.map(\.sourceDiveID), ["dive_101"])
    }

    // MARK: - Errors (plain-language keys)

    func testErrorsForFilesThatAreNotUDDF() {
        XCTAssertThrowsError(try UDDFImporter.parse(data: Data(), fileName: "e")) {
            XCTAssertEqual($0 as? UDDFImportError, .notXML)
        }
        XCTAssertThrowsError(try UDDFImporter.parse(data: Data("hello, not xml".utf8), fileName: "e")) {
            XCTAssertEqual($0 as? UDDFImportError, .notXML)
        }
        let gpx = "<?xml version=\"1.0\"?><gpx version=\"1.1\"><trk/></gpx>"
        XCTAssertThrowsError(try UDDFImporter.parse(data: Data(gpx.utf8), fileName: "e")) {
            XCTAssertEqual($0 as? UDDFImportError, .notUDDF)
        }
        let empty = "<?xml version=\"1.0\"?><uddf version=\"3.2.0\"><generator><name>X</name></generator></uddf>"
        XCTAssertThrowsError(try UDDFImporter.parse(data: Data(empty.utf8), fileName: "e")) {
            XCTAssertEqual($0 as? UDDFImportError, .noDives)
        }
        XCTAssertThrowsError(try UDDFImporter.parse(data: Data(count: UDDFImporter.maxFileBytes + 1), fileName: "e")) {
            XCTAssertEqual($0 as? UDDFImportError, .tooLarge)
        }
    }

    func testEveryErrorHasAPlainLanguageMessageInEveryLocale() throws {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        let errors: [UDDFImportError] = [.unreadableFile, .tooLarge, .notXML, .notUDDF, .noDives]
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let bundle = try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"))))
            for e in errors {
                let s = bundle.localizedString(forKey: e.messageKey, value: "«missing»", table: nil)
                XCTAssertNotEqual(s, "«missing»", "\(loc): \(e.messageKey)")
                XCTAssertFalse(s.lowercased().contains("xmlparser") || s.contains("NSError") || s.contains("error code"),
                               "\(loc): 기술 용어가 아니라 쉬운 말이어야 한다 — \(s)")
            }
        }
    }

    // MARK: - Value parsing

    func testDateParsingVariants() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let expected = date(2024, 5, 10, 9, 12, 5, tz: utc)
        XCTAssertEqual(UDDFImporter.date("2024-05-10T09:12:05Z", defaultTimeZone: berlin), expected)
        XCTAssertEqual(UDDFImporter.date("2024-05-10T11:12:05+02:00", defaultTimeZone: berlin), expected)
        XCTAssertEqual(UDDFImporter.date("2024-05-10T04:42:05-0430", defaultTimeZone: berlin), expected)
        XCTAssertEqual(UDDFImporter.date("20240510T111205", defaultTimeZone: berlin), expected, "압축형, 기기 시간대(CEST)")
        XCTAssertEqual(UDDFImporter.date("2024-05-10T09:12:05.250Z", defaultTimeZone: berlin)!.timeIntervalSince(expected),
                       0.25, accuracy: 0.001)
        XCTAssertEqual(UDDFImporter.date("2024-05-10", defaultTimeZone: utc), date(2024, 5, 10, 0, 0, tz: utc))
        XCTAssertNil(UDDFImporter.date("10/05/2024", defaultTimeZone: utc))
        XCTAssertNil(UDDFImporter.date("2024-13-10T00:00:00", defaultTimeZone: utc))
        XCTAssertNil(UDDFImporter.date("", defaultTimeZone: utc))
    }

    func testUnitToleranceHeuristics() throws {
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.celsius(fromUDDF: 293.15)), 20, accuracy: 1e-9)
        XCTAssertEqual(UDDFImporter.celsius(fromUDDF: 20), 20)
        XCTAssertNil(UDDFImporter.celsius(fromUDDF: 100), "끓는 물 온도는 물속 값이 아니다")
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.bar(fromUDDF: 20_000_000)), 200, accuracy: 1e-9)
        XCTAssertEqual(UDDFImporter.bar(fromUDDF: 200), 200)
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.liters(fromUDDF: 0.012)), 12, accuracy: 1e-9)
        XCTAssertEqual(UDDFImporter.liters(fromUDDF: 11.1), 11.1)
        XCTAssertNil(UDDFImporter.liters(fromUDDF: 0))
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.percent(fromUDDF: 0.32)), 32, accuracy: 1e-9)
        XCTAssertEqual(UDDFImporter.percent(fromUDDF: 32), 32)
        XCTAssertNil(UDDFImporter.percent(fromUDDF: 120))
        XCTAssertEqual(UDDFImporter.number("12,5"), 12.5, "쉼표 소수점 하나는 받는다")
        XCTAssertNil(UDDFImporter.number("1,234,5"))
        XCTAssertNil(UDDFImporter.number("abc"))
    }

    /// tankdata 안에 탱크 ref와 mix ref가 함께 올 때 — 순서와 무관하게 기체 정의를 가리키는 ref를 쓴다.
    func testTankDataPrefersTheMixReferenceWhateverTheOrder() throws {
        func uddf(_ links: String) -> Data {
            Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">
              <gasdefinitions><mix id="ean32"><o2>0.32</o2><he>0</he></mix></gasdefinitions>
              <profiledata><repetitiongroup id="rg"><dive id="d1">
                <informationbeforedive><datetime>2024-05-10T09:12:00</datetime></informationbeforedive>
                <tankdata>\(links)<tankvolume>0.012</tankvolume></tankdata>
                <informationafterdive><greatestdepth>18</greatestdepth><diveduration>2400</diveduration></informationafterdive>
              </dive></repetitiongroup></profiledata>
            </uddf>
            """.utf8)
        }
        for links in [#"<link ref="tank_al80"/><link ref="ean32"/>"#, #"<link ref="ean32"/><link ref="tank_al80"/>"#] {
            let dive = try XCTUnwrap(UDDFImporter.parse(data: uddf(links), fileName: "t.uddf", defaultTimeZone: berlin).dives.first)
            XCTAssertEqual(try XCTUnwrap(dive.oxygenPercent, links), 32, accuracy: 0.01, links)
            XCTAssertEqual(dive.gasLabel, "EAN32", links)
        }
    }

    /// 일부 도구는 빈 수온을 0으로 쓴다 — 0 K도, 0.0 °C 정각도 실제 물속 값으로 받지 않는다.
    func testTemperatureOfExactlyZeroIsTreatedAsMissing() throws {
        XCTAssertNil(UDDFImporter.celsius(fromUDDF: 0))
        XCTAssertEqual(try XCTUnwrap(UDDFImporter.celsius(fromUDDF: 0.5)), 0.5, accuracy: 1e-9, "0 근처의 실제 값은 받는다")
        let data = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">
          <profiledata><repetitiongroup id="rg"><dive id="d1">
            <informationbeforedive><datetime>2024-05-10T09:12:00</datetime></informationbeforedive>
            <samples>
              <waypoint><depth>0</depth><divetime>0</divetime><temperature>0</temperature></waypoint>
              <waypoint><depth>12</depth><divetime>60</divetime><temperature>0</temperature></waypoint>
            </samples>
            <informationafterdive><greatestdepth>12</greatestdepth><diveduration>60</diveduration>
              <lowesttemperature>0</lowesttemperature></informationafterdive>
          </dive></repetitiongroup></profiledata>
        </uddf>
        """.utf8)
        let dive = try XCTUnwrap(UDDFImporter.parse(data: data, fileName: "z.uddf", defaultTimeZone: berlin).dives.first)
        XCTAssertNil(dive.waterTempMin, "0을 0 °C로 읽으면 따뜻한 물의 다이브가 '최저 0 °C'로 남는다")
        XCTAssertNil(dive.waterTempMax)
        XCTAssertNil(dive.waterTempAvg)
    }

    func testThinningKeepsTheDeepestSample() {
        var samples = (0..<1000).map { ImportedDiveSample(t: Double($0), depth: 10) }
        samples[517].depth = 42
        let thinned = UDDFImporter.thin(samples, to: 100)
        XCTAssertLessThanOrEqual(thinned.count, 101)
        XCTAssertTrue(thinned.contains { $0.depth == 42 }, "최대 수심 샘플이 솎아져 사라지면 최대 수심 그래프가 틀린다")
        XCTAssertEqual(thinned.map(\.t), thinned.map(\.t).sorted(), "시간순 유지")
    }

    // MARK: - Outcome text

    func testOutcomeMessageUsesPluralRulesAndSaysWhereTheDivesAre() throws {
        let en = Locale(identifier: "en")
        let msg = UDDFImportOutcomeText.message(added: 1, duplicates: 2, unreadable: 1, incomplete: true, locale: en)
        // 시뮬레이터 언어와 무관하게 키가 풀렸는지만 본다(영어 번들 문구는 LocalizationTests가 고정).
        XCTAssertEqual(msg.components(separatedBy: "\n").count, 5, msg)
        XCTAssertFalse(msg.contains("import.result"), "키 이름이 샜다 — \(msg)")
        let nothing = UDDFImportOutcomeText.message(added: 0, duplicates: 3, unreadable: 0, incomplete: false, locale: en)
        XCTAssertEqual(nothing.components(separatedBy: "\n").count, 1, "추가가 없으면 '어디서 보나' 문장도 없다")
        XCTAssertEqual(UDDFImportOutcomeText.title(added: 0, duplicates: 3), "import.result_nothing_title".localized)
        XCTAssertEqual(UDDFImportOutcomeText.title(added: 2, duplicates: 0), "import.result_title".localized)
    }
}
