//
//  OxygenExposureExportTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §3 — 'CSV와 UDDF 모두 CNS/OTU 포함, UDDF는 표준 element만') —
//  - CSV: cns_end_percent(%)·otu·o2_exposure_source(recorded/calculated). 모르면 빈 칸, 절대 0이 아니다. 소수 1자리 내림.
//  - UDDF 3.2: CNS·OTU의 표준 자리는 waypoint의 <cns>·<otu>뿐이다(informationafterdive에는 없다 — 명세 확인).
//    워치 기록값만, 그 값이 성립하는 마지막 waypoint에. 폰의 계산값은 싣지 않는다('계산값' 표시가 없는 형식).
//  - 2.2 통합 w1 (두 레인의 이음매, 비평 반영): ppO₂가 1.6 bar를 넘은 다이브(cns 레인 o2ModelRangeExceeded / 계산값의
//    exceededModelRange)의 CNS는 하한이다. CSV는 cns_model_range_exceeded(yes/no, CNS가 없으면 빈 칸)로 옮기고, UDDF는 그런
//    다이브의 <cns>를 싣지 않는다(<otu>는 식대로 센 값이라 싣는다).
//

import XCTest
@testable import DiveComputer

final class OxygenExposureExportTests: XCTestCase {

    private let utc = TimeZone(secondsFromGMT: 0)!
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    private func scuba(recorded: (cns: Double, otu: Double)?, withProfile: Bool = true) -> DiveLog {
        var log = DiveLog(date: t0, maxDepth: 30, avgDepth: 18, duration: 1800, avgSAC: 16, startBar: 200, endBar: 70,
                          tankConfig: TankConfig(tankType: .nitrox, volumeLiters: 12, startBar: 200, oxygenPercent: 32),
                          diveMode: .scuba)
        log.cnsPercent = recorded?.cns
        log.otu = recorded?.otu
        if withProfile {
            log.routeSamples = [0, 120, 600, 1500, 1740, 1800].map {
                DiveRouteSample(t: $0, heading: 0, depth: [0: 0, 120: 12, 600: 30, 1500: 28, 1740: 5, 1800: 0][$0]!,
                                dx: 0, dy: 0, activity: 0)
            }
        }
        return log
    }

    private func row(_ log: DiveLog) -> [String: String] {
        Dictionary(uniqueKeysWithValues: zip(DiveLogCSVExporter.columns, DiveLogCSVExporter.row(for: log, timeZone: utc)))
    }

    // MARK: - CSV

    func testCSVHasClearlyNamedOxygenColumns() throws {
        let cols = DiveLogCSVExporter.columns
        for name in ["cns_end_percent", "otu", "o2_exposure_source"] {
            XCTAssertEqual(cols.filter { $0 == name }.count, 1, name)
        }
        let cns = try XCTUnwrap(cols.firstIndex(of: "cns_end_percent"))
        XCTAssertEqual(cols[cns + 1], "otu")
        XCTAssertEqual(cols[cns + 2], "o2_exposure_source")
        XCTAssertEqual(cols[cns + 3], "cns_model_range_exceeded", "2.2 통합 w1: 하한 표시는 CNS 출처 열 바로 옆에")
        XCTAssertGreaterThan(cns, try XCTUnwrap(cols.firstIndex(of: "deco_required")), "안전 설정·감압 열 옆에")
        let doc = DiveLogCSVExporter.document(logs: [scuba(recorded: (23.47, 41.96))], imported: [], timeZone: utc)
        XCTAssertTrue(doc.contains(",cns_end_percent,otu,o2_exposure_source,"), "헤더 이름 그대로")
    }

    func testRecordedValuesAreExportedFlooredToOneDecimal() {
        let r = row(scuba(recorded: (23.47, 41.96)))
        XCTAssertEqual(r["cns_end_percent"], "23.4", "내림 — 반올림하지 않는다")
        XCTAssertEqual(r["otu"], "41.9")
        XCTAssertEqual(r["o2_exposure_source"], "recorded")
        // 80 % 주의 경계를 반올림으로 넘지 않는다(워치·상세의 정수 내림과 같은 방향).
        XCTAssertEqual(row(scuba(recorded: (79.96, 0.3)))["cns_end_percent"], "79.9")
        XCTAssertEqual(row(scuba(recorded: (79.96, 0.3)))["otu"], "0.3", "부동소수 표현 오차가 한 자리를 깎지 않는다")
        XCTAssertEqual(row(scuba(recorded: (100, 250)))["cns_end_percent"], "100.0")
    }

    func testCalculatedValuesSayTheyAreCalculated() throws {
        let log = scuba(recorded: nil)
        let resolved = try XCTUnwrap(LogOxygenExposure.resolve(log))
        XCTAssertEqual(resolved.source, .calculated)
        let r = row(log)
        XCTAssertEqual(r["o2_exposure_source"], "calculated", "폰이 프로파일로 다시 계산한 값(잔류 없음)은 그렇다고 적는다")
        XCTAssertEqual(r["cns_end_percent"], DiveLogExportFormatting.flooredNumber(resolved.cnsPercent, digits: 1))
        XCTAssertEqual(r["otu"], DiveLogExportFormatting.flooredNumber(resolved.otu, digits: 1))
        XCTAssertGreaterThan(resolved.cnsPercent, 0, "EAN32 30 m — 계산값이 실제로 있다(검사가 빈 값끼리 비교하지 않게)")
    }

    func testUnknownIsEmptyNeverZero() {
        let noData = row(scuba(recorded: nil, withProfile: false))
        for key in ["cns_end_percent", "otu", "o2_exposure_source"] {
            XCTAssertEqual(noData[key], "", "기록도 프로파일도 없으면 빈 칸 — '0'은 거짓 정밀도다 (\(key))")
        }
        var free = scuba(recorded: nil)
        free.diveMode = .freedive
        free.freediveDiscipline = "CWT"
        XCTAssertEqual(row(free)["cns_end_percent"], "", "프리다이빙 세션은 산소 노출 대상이 아니다")
        let imported = ImportedDiveLog(date: t0, duration: 1800, maxDepth: 30, oxygenPercent: 32)
        let importedRow = Dictionary(uniqueKeysWithValues: zip(DiveLogCSVExporter.columns,
                                                               DiveLogCSVExporter.row(for: imported, timeZone: utc)))
        XCTAssertEqual(importedRow["cns_end_percent"], "", "가져온 다이브의 CNS는 모른다 — 계산하지도 않는다")
        XCTAssertEqual(importedRow["otu"], "")
        XCTAssertEqual(importedRow["o2_exposure_source"], "")
    }

    /// 2.2 통합 w1: 워치 기록값이 모델 범위를 넘었다(o2ModelRangeExceeded) — CSV는 값과 하한 표시를 함께, UDDF는 <cns>를 싣지 않는다.
    func testRecordedModelRangeExceededIsFlaggedInCSVAndItsLowerBoundCNSStaysOutOfUDDF() throws {
        var exceeded = scuba(recorded: (112.34, 180.56))
        exceeded.o2ModelRangeExceeded = true
        let r = row(exceeded)
        XCTAssertEqual(r["cns_end_percent"], "112.3")
        XCTAssertEqual(r["o2_exposure_source"], "recorded")
        XCTAssertEqual(r["cns_model_range_exceeded"], "yes", "ppO₂ > 1.6 bar의 CNS 하한이 정확한 값처럼 나간다 — 표시 열이 비었다")
        XCTAssertEqual(row(scuba(recorded: (23.47, 41.96)))["cns_model_range_exceeded"], "no")
        var explicitNo = scuba(recorded: (23.47, 41.96))
        explicitNo.o2ModelRangeExceeded = false
        XCTAssertEqual(row(explicitNo)["cns_model_range_exceeded"], "no")
        XCTAssertEqual(row(scuba(recorded: nil, withProfile: false))["cns_model_range_exceeded"], "",
                       "CNS를 모르면 하한 표시도 모른다 — 빈 칸")
        let imported = ImportedDiveLog(date: t0, duration: 1800, maxDepth: 30, oxygenPercent: 32)
        let importedRow = Dictionary(uniqueKeysWithValues: zip(DiveLogCSVExporter.columns,
                                                               DiveLogCSVExporter.row(for: imported, timeZone: utc)))
        XCTAssertEqual(importedRow["cns_model_range_exceeded"], "")

        let xml = UDDFWriter.document(logs: [exceeded], imported: [], generatorVersion: "t", exportedAt: t0, timeZone: utc).xml
        XCTAssertFalse(xml.contains("<cns>"), "하한 표시가 없는 UDDF에 CNS 하한을 다이브 컴퓨터의 종료값처럼 실었다")
        XCTAssertEqual(waypoints(xml).last, "<waypoint><depth>0.00</depth><divetime>1800</divetime><otu>180.5</otu></waypoint>",
                       "OTU는 식대로 센 값(1.6 bar에서 끊지 않는다)이라 그대로 싣는다")
        // 같은 다이브가 범위 안이면 <cns>가 그대로 실린다 — 이 검사가 '언제나 뺀다'로 통과하지 않게.
        let inRange = UDDFWriter.document(logs: [scuba(recorded: (112.34, 180.56))], imported: [], generatorVersion: "t",
                                          exportedAt: t0, timeZone: utc).xml
        XCTAssertEqual(inRange.components(separatedBy: "<cns>112.3</cns>").count - 1, 1)
    }

    /// 2.2 통합 w1: 폰 계산값도 프로파일이 1.6 bar를 넘으면 하한 표시가 붙는다(로그 상세 각주와 같은 판정).
    func testCalculatedModelRangeExceededIsFlaggedInCSV() throws {
        var log = DiveLog(date: t0, maxDepth: 36, avgDepth: 24, duration: 1200, avgSAC: 16, startBar: 200, endBar: 70,
                          tankConfig: TankConfig(tankType: .nitrox, volumeLiters: 12, startBar: 200, oxygenPercent: 40),
                          diveMode: .scuba)
        log.routeSamples = [0, 120, 600, 1100, 1200].map {
            DiveRouteSample(t: $0, heading: 0, depth: [0: 0, 120: 20, 600: 36, 1100: 5, 1200: 0][$0]!, dx: 0, dy: 0, activity: 0)
        }
        let resolved = try XCTUnwrap(LogOxygenExposure.resolve(log))
        XCTAssertEqual(resolved.source, .calculated)
        XCTAssertTrue(resolved.modelRangeExceeded, "시나리오 불성립 — EAN40 36 m는 ppO₂ 1.84 bar")
        let r = row(log)
        XCTAssertEqual(r["o2_exposure_source"], "calculated")
        XCTAssertEqual(r["cns_model_range_exceeded"], "yes")
        XCTAssertEqual(row(scuba(recorded: nil))["cns_model_range_exceeded"], "no", "EAN32 30 m(ppO₂ 1.28)는 범위 안")
    }

    func testOxygenSourceVocabularyIsOneSet() {
        let logs = [scuba(recorded: (10, 5)), scuba(recorded: nil), scuba(recorded: nil, withProfile: false)]
        let values = Set(logs.map { row($0)["o2_exposure_source"] ?? "?" })
        XCTAssertEqual(values, ["recorded", "calculated", ""])
    }

    // MARK: - UDDF

    private func waypoints(_ xml: String) -> [String] {
        xml.components(separatedBy: "\n").filter { $0.contains("<waypoint>") }.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func testRecordedValuesGoOnTheLastWaypointAsStandardElements() throws {
        let xml = UDDFWriter.document(logs: [scuba(recorded: (23.47, 41.96))], imported: [], generatorVersion: "t",
                                      exportedAt: t0, timeZone: utc).xml
        let points = waypoints(xml)
        XCTAssertEqual(points.count, 6)
        XCTAssertEqual(points.last, "<waypoint><cns>23.4</cns><depth>0.00</depth><divetime>1800</divetime><otu>41.9</otu></waypoint>",
                       "UDDF waypoint 자식은 이름순(cns · depth · divetime · otu …), 값은 종료 시점")
        XCTAssertTrue(points.dropLast().allSatisfy { !$0.contains("<cns>") && !$0.contains("<otu>") },
                      "종료 CNS를 다이브 내내의 값처럼 모든 waypoint에 뿌리지 않는다")
        XCTAssertEqual(xml.components(separatedBy: "<cns>").count - 1, 1)
        XCTAssertEqual(xml.components(separatedBy: "<otu>").count - 1, 1)
    }

    /// 표준에 없는 자리를 만들지 않는다 — informationafterdive에는 CNS·OTU 요소가 없다.
    func testNoNonStandardOxygenElements() throws {
        let xml = UDDFWriter.document(logs: [scuba(recorded: (55, 80))], imported: [], generatorVersion: "t",
                                      exportedAt: t0, timeZone: utc).xml
        let after = try XCTUnwrap(xml.range(of: "<informationafterdive>"))
        let afterEnd = try XCTUnwrap(xml.range(of: "</informationafterdive>"))
        let afterBlock = String(xml[after.upperBound..<afterEnd.lowerBound]).lowercased()
        XCTAssertFalse(afterBlock.contains("cns") || afterBlock.contains("otu") || afterBlock.contains("oxygen"),
                       "informationafterdive에 비표준 CNS·OTU 요소를 만들었다")
        for invented in ["<cnspercent", "<cns_", "<o2exposure", "<oxygentoxicity", "<otus", "<cnsend"] {
            XCTAssertFalse(xml.lowercased().contains(invented), invented)
        }
        // <cns>·<otu>는 waypoint 안에만.
        for line in xml.components(separatedBy: "\n") where line.contains("<cns>") || line.contains("<otu>") {
            XCTAssertTrue(line.contains("<waypoint>") && line.contains("</waypoint>"), line)
        }
    }

    func testCalculatedImportedFreediveAndProfilelessDivesCarryNoOxygenElements() {
        var free = scuba(recorded: nil)
        free.id = UUID()
        free.diveMode = .freedive
        free.freediveDiscipline = "CWT"
        var sub = FreediveSubDive(index: 1, maxDepth: 20, duration: 60, surfaceIntervalBefore: 0)
        sub.startedAt = t0
        sub.depthSamples = (0...60).map { Double($0) / 3 }
        free.freediveSubDives = [sub]
        free.cnsPercent = 3
        free.otu = 1
        let imported = ImportedDiveLog(date: t0.addingTimeInterval(-86_400), duration: 600, maxDepth: 12, oxygenPercent: 32,
                                       samples: [ImportedDiveSample(t: 0, depth: 0), ImportedDiveSample(t: 600, depth: 0)])
        var profileless = scuba(recorded: (40, 60), withProfile: false)
        profileless.id = UUID()
        let xml = UDDFWriter.document(logs: [scuba(recorded: nil), free, profileless], imported: [imported],
                                      generatorVersion: "t", exportedAt: t0, timeZone: utc).xml
        XCTAssertFalse(xml.contains("<cns>"), "계산값·프리다이빙·가져온 다이브·샘플 없는 다이브에는 싣지 않는다")
        XCTAssertFalse(xml.contains("<otu>"))
        XCTAssertEqual(waypoints(xml).count, 6 + 61 + 2, "샘플 없는 다이브에 가짜 waypoint를 만들지 않는다(스쿠버 6 + CWT 61 + 가져온 2)")
    }

    func testUDDFWithOxygenElementsStillReimports() throws {
        let log = scuba(recorded: (23.47, 41.96))
        let xml = UDDFWriter.document(logs: [log], imported: [], generatorVersion: "t", exportedAt: t0, timeZone: utc).xml
        let result = try UDDFImporter.parse(data: Data(xml.utf8), fileName: "o2.uddf", defaultTimeZone: utc)
        XCTAssertEqual(result.dives.count, 1)
        XCTAssertEqual(result.dives[0].samples.map(\.t), try XCTUnwrap(log.routeSamples).map { Double($0.t) })
        XCTAssertEqual(result.dives[0].samples.last?.depth, 0)
    }
}
