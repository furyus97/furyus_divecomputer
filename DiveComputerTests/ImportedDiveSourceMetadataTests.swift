//
//  ImportedDiveSourceMetadataTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §7) — 가져온 다이브의 출처 메타데이터(source = imported, 원본 형식,
//  원본 소프트웨어·기기)가 저장·재실행·가져오기에서 보존되는지. CloudKit 동기화(ImportedDiveCloudSyncTests)가
//  이 값을 그대로 싣는다.
//

import XCTest
@testable import DiveComputer

final class ImportedDiveSourceMetadataTests: XCTestCase {

    private func fixtureData(file: StaticString = #filePath) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            .appendingPathComponent("Fixtures/subsurface_export.uddf"))
    }

    /// 2.2 (154)까지의 저장본 — sourceFormat·sourceSoftwareVersion 키가 없다. 통째로 버려지지 않고, 형식은 'uddf'
    /// (그때의 유일한 가져오기 경로), 버전은 모름(nil)으로 읽힌다(CLAUDE.md — decodeIfPresent + 옛 JSON 테스트).
    func testBuild154StoreWithoutSourceMetadataStillDecodes() throws {
        let json = #"""
        [{"id":"6B1C8F7E-6D2A-4A57-9B77-0F4C2A1D9E10","importedAt":800000100,"sourceName":"Subsurface Divelog",
          "sourceFileName":"trip.uddf","sourceDiveID":"dive_101","sourceComputer":"Suunto D5",
          "date":800000000,"duration":2820,"maxDepth":24.3,"avgDepth":14.1,"oxygenPercent":32,
          "notes":"Turtle","buddy":"Jane","samples":[{"t":0,"d":0},{"t":30,"d":8.4}]}]
        """#
        let decoded = try JSONDecoder().decode([ImportedDiveLog].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        let d = decoded[0]
        XCTAssertEqual(d.sourceFormat, ImportedDiveSourceFormat.uddf)
        XCTAssertEqual(d.sourceFormat, "uddf")
        XCTAssertNil(d.sourceSoftwareVersion, "모르는 버전을 지어내지 않는다")
        XCTAssertEqual(d.sourceName, "Subsurface Divelog")
        XCTAssertEqual(d.sourceComputer, "Suunto D5")
        XCTAssertEqual(d.samples.count, 2)
        // 다시 저장하면 새 키가 들어가고, 그 저장본도 같은 값으로 읽힌다.
        let again = try JSONDecoder().decode([ImportedDiveLog].self, from: try JSONEncoder().encode(decoded))
        XCTAssertEqual(again, decoded)
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self).contains("\"sourceFormat\":\"uddf\""))
    }

    func testImporterRecordsTheFormatAndTheGeneratorVersion() throws {
        let result = try UDDFImporter.parse(data: try fixtureData(), fileName: "subsurface_export.uddf",
                                            defaultTimeZone: TimeZone(identifier: "Europe/Berlin")!)
        XCTAssertEqual(result.generatorName, "Subsurface Divelog")
        XCTAssertEqual(result.generatorVersion, "5.0.10", "generator/version — 원본 소프트웨어 식별")
        XCTAssertFalse(result.dives.isEmpty)
        for dive in result.dives {
            XCTAssertEqual(dive.sourceFormat, ImportedDiveSourceFormat.uddf)
            XCTAssertEqual(dive.sourceSoftwareVersion, "5.0.10")
            XCTAssertEqual(dive.sourceName, "Subsurface Divelog")
        }
        XCTAssertEqual(result.dives.first { $0.sourceDiveID == "dive_101" }?.sourceComputer, "Suunto D5")
        // 제조사(manufacturer) 아래의 <name>·<version> 비슷한 요소가 generator 값을 덮지 않는다.
        XCTAssertNotEqual(result.generatorName, "Subsurface Team")
    }

    func testGeneratorWithoutAVersionLeavesItUnknown() throws {
        let xml = """
        <uddf version="3.2.0"><generator><name>Tool</name></generator>
        <profiledata><repetitiongroup><dive id="d1"><informationbeforedive><datetime>2024-05-10T09:12:00Z</datetime></informationbeforedive>
        <informationafterdive><greatestdepth>12</greatestdepth><diveduration>1800</diveduration></informationafterdive></dive></repetitiongroup></profiledata></uddf>
        """
        let result = try UDDFImporter.parse(data: Data(xml.utf8), fileName: "t.uddf", defaultTimeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertNil(result.generatorVersion)
        XCTAssertNil(result.dives.first?.sourceSoftwareVersion)
        XCTAssertEqual(result.dives.first?.sourceFormat, "uddf")
    }

    func testSourceKindIsTheCSVSourceValue() {
        XCTAssertEqual(ImportedDiveLog.sourceKind, "imported")
        let dive = ImportedDiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), duration: 60, maxDepth: 5)
        let row = DiveLogCSVExporter.row(for: dive, timeZone: TimeZone(secondsFromGMT: 0)!)
        let idx = DiveLogCSVExporter.columns.firstIndex(of: "source")!
        XCTAssertEqual(row[idx], ImportedDiveLog.sourceKind, "CSV·CloudKit이 같은 출처 어휘를 쓴다")
    }
}
