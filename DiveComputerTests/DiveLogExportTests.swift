//
//  DiveLogExportTests.swift
//  DiveComputerTests
//
//  v2.2 (lane A) — 다이브 로그 내보내기: CSV 이스케이프·열 규칙, UDDF 3.2 작성기(구조·단위·t 배치·추정 경로 금지),
//  UDDF 왕복(내보내기 → 가져오기 → 같은 값), JSON 백업 무손실, 범위 선택.
//

import XCTest
@testable import DiveComputer

final class DiveLogExportTests: XCTestCase {

    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000.25)   // 소수 초 — 무손실 백업 검사용

    // MARK: - Fixtures

    private func scubaLog(userEntered: Bool = true) -> DiveLog {
        var log = DiveLog(date: t0, maxDepth: 18.73, avgDepth: 11.42, duration: 2465, avgSAC: 17.36,
                          startBar: 205, endBar: userEntered ? 62 : 58.4,
                          tankConfig: TankConfig(tankType: .nitrox, volumeLiters: 11.1, startBar: 205, oxygenPercent: 32),
                          location: "Munseom, \"Tiger\" Rock", entryPoint: DiveCoordinate(latitude: 33.2267891, longitude: 126.5670123),
                          exitPoint: DiveCoordinate(latitude: 33.2270012, longitude: 126.5681234),
                          waterTempMin: 19.4, waterTempMax: 23.1, waterTempAvg: 21.26,
                          noFlyUntil: t0.addingTimeInterval(2465 + 18 * 3600), diveMode: .scuba)
        log.pressureUserEntered = userEntered ? true : nil
        log.gfLow = 40
        log.gfHigh = 80
        log.decoRequired = false
        log.buddy = "=HYPERLINK(\"x\")"
        log.note = "Line one & <two>\nLine 'three', with comma"
        // 간격이 고르지 않은 1 Hz 프로파일(긴 다이브 앞부분 2 s 간격 → 1 s) + 추정 경로 dx/dy는 특이한 숫자로.
        let ts = [0, 2, 4, 6, 8, 9, 10, 11, 12, 13]
        log.routeSamples = ts.enumerated().map { i, t in
            DiveRouteSample(t: t, heading: 45, depth: Double(i) * 1.5, dx: 123.456 + Double(i), dy: -78.987, activity: 0.2)
        }
        log.markers = [DiveMarker(seconds: 6, depth: 9)]
        return log
    }

    private func freediveLog(tag: String, withSamples: Bool = true) -> DiveLog {
        var log = DiveLog(date: t0, maxDepth: tag == "STA" ? 0 : 24.6, avgDepth: 0, duration: 250, avgSAC: 0,
                          startBar: 0, endBar: 0, tankConfig: TankConfig(), location: "Dahab", diveMode: .freedive)
        log.freediveDiscipline = tag
        log.freediveSurfaceRestTime = 610
        var a = FreediveSubDive(index: 1, maxDepth: tag == "STA" ? 0 : 24.6, duration: 120, surfaceIntervalBefore: 0)
        var b = FreediveSubDive(index: 2, maxDepth: tag == "STA" ? 0 : 18.0, duration: 130, surfaceIntervalBefore: 300)
        a.startedAt = t0
        b.startedAt = t0.addingTimeInterval(420)
        if withSamples && tag != "STA" {
            a.depthSamples = (0...120).map { Double($0) / 120 * 24.6 }
            b.depthSamples = (0...130).map { Double($0) / 130 * 18.0 }
        }
        if tag == "DYN" { a.distance = 75; b.distance = 50 }
        log.freediveSubDives = [a, b]
        return log
    }

    private func importedDive() -> ImportedDiveLog {
        ImportedDiveLog(sourceName: "Subsurface Divelog", sourceFileName: "trip.uddf", sourceDiveID: "d7",
                        sourceComputer: "Suunto D5", date: Date(timeIntervalSince1970: 1_780_000_000 - 86_400),
                        duration: 1800, maxDepth: 21.5,
                        avgDepth: 12.25, waterTempMin: 24, waterTempMax: 27, waterTempAvg: 25.5,
                        oxygenPercent: 21, heliumPercent: 0, tankVolumeLiters: 12, startBar: 200, endBar: 70,
                        siteName: "Blue Hole", latitude: 28.572, longitude: 34.537, notes: "-dash first", buddy: "Jane",
                        diveNumber: 12,
                        samples: [ImportedDiveSample(t: 0, depth: 0, temperature: 27, pressure: 200),
                                  ImportedDiveSample(t: 20, depth: 10.5, temperature: 25),
                                  ImportedDiveSample(t: 1790, depth: 3, temperature: 24, pressure: 72),
                                  ImportedDiveSample(t: 1800, depth: 0, pressure: 70)])
    }

    private func csvRows(_ doc: String) -> [[String: String]] {
        let body = doc.hasPrefix(DiveLogCSVExporter.byteOrderMark) ? String(doc.dropFirst()) : doc
        let records = parseCSV(body)
        guard let header = records.first else { return [] }
        return records.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(header, $0)) }
    }

    /// 최소 RFC 4180 파서(테스트용) — 따옴표 안의 쉼표·줄바꿈·"" 처리.
    private func parseCSV(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else { field.append(c) }
            } else if c == "\"" {
                inQuotes = true
            } else if c == "," {
                record.append(field); field = ""
            } else if c == "\r\n" || c == "\n" || c == "\r" {
                record.append(field); field = ""
                records.append(record); record = []
            } else {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !record.isEmpty { record.append(field); records.append(record) }
        chars.removeAll()
        return records
    }

    // MARK: - CSV

    func testCSVEscapingFollowsRFC4180() {
        XCTAssertEqual(DiveLogCSVExporter.escape("plain"), "plain")
        XCTAssertEqual(DiveLogCSVExporter.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(DiveLogCSVExporter.escape("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(DiveLogCSVExporter.escape("two\nlines"), "\"two\nlines\"")
        XCTAssertEqual(DiveLogCSVExporter.escape("cr\rhere"), "\"cr\rhere\"")
        XCTAssertEqual(DiveLogCSVExporter.escape(" padded"), "\" padded\"")
        XCTAssertEqual(DiveLogCSVExporter.escape(""), "")
    }

    func testFreeTextIsGuardedAgainstSpreadsheetFormulasButNumbersAreNot() {
        XCTAssertEqual(DiveLogCSVExporter.text("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(DiveLogCSVExporter.text("+1 dive"), "'+1 dive")
        XCTAssertEqual(DiveLogCSVExporter.text("-dash"), "'-dash")
        XCTAssertEqual(DiveLogCSVExporter.text("@here"), "'@here")
        XCTAssertEqual(DiveLogCSVExporter.text("Munseom"), "Munseom")
        XCTAssertEqual(DiveLogCSVExporter.text(nil), "")
        var log = scubaLog()
        log.entryPoint = DiveCoordinate(latitude: -33.5, longitude: -122.25)
        let row = csvRows(DiveLogCSVExporter.document(logs: [log], imported: [], timeZone: seoul))[0]
        XCTAssertEqual(row["entry_lat"], "-33.500000", "음수 좌표는 숫자로 남는다")
        XCTAssertEqual(row["entry_lon"], "-122.250000")
        XCTAssertEqual(row["buddy"], "'=HYPERLINK(\"x\")")
    }

    func testCSVDocumentShapeHeaderBOMAndCRLF() {
        let doc = DiveLogCSVExporter.document(logs: [scubaLog()], imported: [importedDive()], timeZone: seoul)
        XCTAssertTrue(doc.hasPrefix("\u{FEFF}source,source_name,dive_id,date_time,"), "BOM + 영어 헤더")
        XCTAssertTrue(doc.hasSuffix("\r\n"))
        XCTAssertFalse(doc.replacingOccurrences(of: "\r\n", with: "").contains("\r"), "CR은 CRLF 안에서만")
        let rows = csvRows(doc)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map { $0["source"] }, ["imported", "divecore"], "날짜순 — 가져온 다이브가 하루 앞")
        XCTAssertTrue(rows.allSatisfy { $0.count == DiveLogCSVExporter.columns.count })
    }

    func testScubaRowFlagsEstimatesAndUsesMetricPeriodDecimals() throws {
        let measured = csvRows(DiveLogCSVExporter.document(logs: [scubaLog(userEntered: true)], imported: [], timeZone: seoul))[0]
        XCTAssertEqual(measured["date_time"], "2026-05-29T05:26:40+09:00")
        XCTAssertEqual(measured["utc_offset"], "+09:00")
        XCTAssertEqual(measured["duration_s"], "2465")
        XCTAssertEqual(measured["dive_mode"], "scuba")
        XCTAssertEqual(measured["max_depth"], "18.73")
        XCTAssertEqual(measured["avg_depth"], "11.42")
        XCTAssertEqual(measured["depth_unit"], "m")
        XCTAssertEqual(measured["water_temp_avg"], "21.3")
        XCTAssertEqual(measured["temperature_unit"], "C")
        XCTAssertEqual(measured["gas"], "EAN32")
        XCTAssertEqual(measured["o2_percent"], "32")
        XCTAssertEqual(measured["tank_volume_l"], "11.1")
        XCTAssertEqual(measured["start_pressure"], "205")
        XCTAssertEqual(measured["end_pressure"], "62")
        XCTAssertEqual(measured["pressure_source"], "diver_entered")
        XCTAssertEqual(measured["sac_l_min"], "17.4")
        XCTAssertEqual(measured["sac_source"], "diver_entered", "출처 어휘는 pressure_source와 같다")
        XCTAssertEqual(measured["gf_low"], "40")
        XCTAssertEqual(measured["gf_high"], "80")
        XCTAssertEqual(measured["deco_required"], "no")
        XCTAssertEqual(measured["location"], "Munseom, \"Tiger\" Rock", "쉼표·따옴표가 있어도 한 칸")
        XCTAssertEqual(measured["exit_lon"], "126.568123")
        XCTAssertEqual(measured["notes"], "Line one & <two>\nLine 'three', with comma", "줄바꿈이 있어도 한 칸")
        XCTAssertEqual(measured["profile_samples"], "10")
        XCTAssertTrue(try XCTUnwrap(measured["no_fly_until"]).hasSuffix("+09:00"))

        let estimated = csvRows(DiveLogCSVExporter.document(logs: [scubaLog(userEntered: false)], imported: [], timeZone: seoul))[0]
        XCTAssertEqual(estimated["pressure_source"], "estimated")
        XCTAssertEqual(estimated["sac_source"], "estimated", "게이지 값이 없으면 SAC는 추정이라고 적는다")
        XCTAssertEqual(estimated["end_pressure"], "58")
    }

    func testUnknownSentinelsBecomeEmptyNotZero() {
        var log = scubaLog(userEntered: false)
        log.endBar = 0          // '모름' 센티넬(≤ 1 bar)
        log.avgSAC = 0          // '모름'
        log.avgDepth = 0        // 구 로그 — 평균 모름
        log.gfLow = nil
        log.decoRequired = nil
        let row = csvRows(DiveLogCSVExporter.document(logs: [log], imported: [], timeZone: seoul))[0]
        XCTAssertEqual(row["end_pressure"], "")
        XCTAssertEqual(row["sac_l_min"], "")
        XCTAssertEqual(row["sac_source"], "")
        XCTAssertEqual(row["avg_depth"], "")
        XCTAssertEqual(row["gf_low"], "")
        XCTAssertEqual(row["deco_required"], "")
        XCTAssertEqual(row["pressure_source"], "estimated", "시작압(설정값)은 있다")
        // 다이버가 적은 0 bar는 판독값이다 — 비우지 않는다.
        var entered = scubaLog(userEntered: true)
        entered.endBar = 0
        XCTAssertEqual(csvRows(DiveLogCSVExporter.document(logs: [entered], imported: [], timeZone: seoul))[0]["end_pressure"], "0")
    }

    func testFreediveRowsWriteEmptyAverageDepthAndNoGas() {
        let rows = csvRows(DiveLogCSVExporter.document(logs: [freediveLog(tag: "CWT"), freediveLog(tag: "STA"), freediveLog(tag: "DYN")],
                                                       imported: [], timeZone: seoul))
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            XCTAssertEqual(row["dive_mode"], "freedive")
            XCTAssertEqual(row["avg_depth"], "", "프리다이빙은 평균 수심을 기록하지 않는다 — 0이 아니라 빈 칸")
            XCTAssertEqual(row["gas"], "")
            XCTAssertEqual(row["start_pressure"], "")
            XCTAssertEqual(row["sac_l_min"], "")
            XCTAssertEqual(row["freedive_dives"], "2")
            XCTAssertEqual(row["freedive_longest_s"], "130")
            XCTAssertEqual(row["freedive_surface_rest_s"], "610")
        }
        let byTag = Dictionary(uniqueKeysWithValues: rows.map { ($0["discipline"] ?? "", $0) })
        XCTAssertEqual(byTag["CWT"]?["max_depth"], "24.60")
        XCTAssertEqual(byTag["STA"]?["max_depth"], "", "STA의 수심은 값이 아니다")
        XCTAssertEqual(byTag["DYN"]?["max_depth"], "")
        XCTAssertEqual(byTag["DYN"]?["freedive_distance_m"], "125.0")
        XCTAssertEqual(byTag["CWT"]?["freedive_distance_m"], "")
    }

    func testImportedRowCarriesItsSource() {
        let row = csvRows(DiveLogCSVExporter.document(logs: [], imported: [importedDive()], timeZone: seoul))[0]
        XCTAssertEqual(row["source"], "imported")
        XCTAssertEqual(row["source_name"], "Subsurface Divelog · Suunto D5")
        XCTAssertEqual(row["dive_id"], "d7")
        XCTAssertEqual(row["pressure_source"], "imported")
        XCTAssertEqual(row["notes"], "'-dash first")
        XCTAssertEqual(row["gas"], "Air")
        XCTAssertEqual(row["profile_samples"], "4")
    }

    func testNumbersIgnoreTheUserLocaleDecimalSeparator() {
        XCTAssertEqual(DiveLogExportFormatting.number(3.25, digits: 2), "3.25")
        XCTAssertEqual(DiveLogExportFormatting.number(-0.5, digits: 1), "-0.5")
        XCTAssertEqual(DiveLogExportFormatting.utcOffset(t0, timeZone: TimeZone(secondsFromGMT: -12_600)!), "-03:30")
        XCTAssertEqual(DiveLogExportFormatting.isoDateTime(t0, timeZone: TimeZone(secondsFromGMT: 0)!), "2026-05-28T20:26:40+00:00")
    }

    /// 수심 종목 판정은 로그 상세·공유 카드(LogHeadline.usesDepth)와 같아야 한다 — 두 사본이 갈라지면
    ///   CSV가 상세 화면이 숨기는 '0 m'를 내보내거나, 보이는 수심을 빈 칸으로 만든다.
    func testFreediveDepthRuleMatchesTheLogDetailRule() {
        var cases: [DiveLog] = [scubaLog()]
        for tag in ["CWT", "CWTB", "FIM", "STA", "DYN", "DNF", ""] {
            cases.append(freediveLog(tag: tag))
            var shallow = freediveLog(tag: tag)
            shallow.maxDepth = 0
            cases.append(shallow)
        }
        var untagged = freediveLog(tag: "CWT")
        untagged.freediveDiscipline = nil
        cases.append(untagged)
        for log in cases {
            XCTAssertEqual(DiveLogExportFormatting.freediveUsesDepth(log), LogHeadline.usesDepth(log),
                           "tag=\(log.freediveDiscipline ?? "nil") maxDepth=\(log.maxDepth)")
        }
    }

    // MARK: - UDDF writer

    func testUDDFTopLevelStructureAndOrder() throws {
        let xml = UDDFWriter.document(logs: [scubaLog()], imported: [], generatorVersion: "2.2 (152)",
                                      exportedAt: t0, timeZone: seoul).xml
        XCTAssertTrue(xml.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<uddf xmlns=\"http://www.streit.cc/uddf/3.2/\" version=\"3.2.0\">"))
        let order = ["<generator>", "<diver>", "<divesite>", "<gasdefinitions>", "<profiledata>"]
        let positions = try order.map { try XCTUnwrap(xml.range(of: $0)?.lowerBound, $0) }
        XCTAssertEqual(positions, positions.sorted(), "UDDF 최상위 요소 순서(generator → diver → divesite → gasdefinitions → profiledata)")
        XCTAssertTrue(xml.contains("<repetitiongroup id="))
        XCTAssertTrue(xml.contains("<informationbeforedive>"))
        XCTAssertTrue(xml.contains("<datetime>2026-05-29T05:26:40+09:00</datetime>"))
        XCTAssertTrue(xml.contains("<apparatus>open-scuba</apparatus>"))
        // SI 단위: 부피 m³, 압력 Pa, 온도 K, 기체 비율.
        XCTAssertTrue(xml.contains("<tankvolume>0.0111</tankvolume>"))
        XCTAssertTrue(xml.contains("<tankpressurebegin>20500000</tankpressurebegin>"))
        XCTAssertTrue(xml.contains("<lowesttemperature>292.55</lowesttemperature>"))
        XCTAssertTrue(xml.contains("<o2>0.320</o2>"))
        // 특수문자 이스케이프.
        XCTAssertTrue(xml.contains("<para>Line one &amp; &lt;two&gt;</para>"))
        XCTAssertTrue(xml.contains("Munseom, &quot;Tiger&quot; Rock"))
        // waypoint 자식은 이름순(depth → divetime → switchmix), informationafterdive도 이름순.
        XCTAssertTrue(xml.contains("<waypoint><depth>0.00</depth><divetime>0</divetime><switchmix ref=\"mix_ean32\"/></waypoint>"))
        let after = ["<averagedepth>", "<diveduration>", "<greatestdepth>", "<lowesttemperature>", "<noflighttime>", "<notes>"]
        let afterPos = try after.map { try XCTUnwrap(xml.range(of: $0)?.lowerBound, $0) }
        XCTAssertEqual(afterPos, afterPos.sorted())
        XCTAssertTrue(xml.contains("<noflighttime>64800</noflighttime>"), "18 h = 비행 제한 종료 − 다이브 종료")
    }

    func testProfileIsPlacedBySampleTimeNotIndex() {
        let xml = UDDFWriter.document(logs: [scubaLog()], imported: [], generatorVersion: "t", exportedAt: t0, timeZone: seoul).xml
        let times = xml.components(separatedBy: "<divetime>").dropFirst().compactMap { $0.components(separatedBy: "<").first }
        XCTAssertEqual(times, ["0", "2", "4", "6", "8", "9", "10", "11", "12", "13"],
                       "routeSamples는 간격이 고르지 않다 — 인덱스(0…9)가 아니라 각 샘플의 t")
    }

    func testDeadReckoningPathIsNeverExportedAsPositions() {
        let xml = UDDFWriter.document(logs: [scubaLog()], imported: [], generatorVersion: "t", exportedAt: t0, timeZone: seoul).xml
        XCTAssertFalse(xml.contains("123.456"), "dx(추정 경로)가 들어갔다")
        XCTAssertFalse(xml.contains("78.987"), "dy(추정 경로)가 들어갔다")
        XCTAssertFalse(xml.contains("<heading>"), "추정 헤딩도 싣지 않는다")
        XCTAssertTrue(xml.contains("<latitude>33.226789</latitude>"), "좌표는 실제 GPS 입수 지점만")
        XCTAssertFalse(xml.contains("33.227001"), "출수 지점은 UDDF site 좌표가 아니다")
    }

    func testEstimatedPressuresStayOutOfUDDF() throws {
        let xml = UDDFWriter.document(logs: [scubaLog(userEntered: false)], imported: [], generatorVersion: "t",
                                      exportedAt: t0, timeZone: seoul).xml
        XCTAssertFalse(xml.contains("<tankpressurebegin>"), "추정 시작압(설정값)을 측정치처럼 싣지 않는다")
        XCTAssertFalse(xml.contains("<tankpressureend>"), "추정 종료압을 측정치처럼 싣지 않는다")
        XCTAssertTrue(xml.contains("<tankvolume>"), "탱크 부피(설정)는 싣는다")
        let back = try UDDFImporter.parse(data: Data(xml.utf8), fileName: "x.uddf", defaultTimeZone: seoul)
        XCTAssertNil(back.dives[0].startBar)
        XCTAssertNil(back.dives[0].endBar)
    }

    func testFreediveDepthSessionsExportSubDivesAndPoolSessionsAreSkipped() {
        let result = UDDFWriter.document(logs: [freediveLog(tag: "CWT"), freediveLog(tag: "STA"), freediveLog(tag: "DYN"),
                                                freediveLog(tag: "FIM", withSamples: false)],
                                         imported: [], generatorVersion: "t", exportedAt: t0, timeZone: seoul)
        XCTAssertEqual(result.diveCount, 2, "CWT 서브 잠수 2개만")
        XCTAssertEqual(result.skippedFreediveSessions, 3, "STA·DYN(수심 아님), 샘플 없는 FIM")
        XCTAssertFalse(result.xml.contains("<apparatus>"), "호흡 기체가 없는 잠수에 open-scuba를 붙이지 않는다")
        XCTAssertFalse(result.xml.contains("<tankdata>"))
    }

    // MARK: - Round trip (export → import)

    func testUDDFRoundTripPreservesValuesWithinRounding() throws {
        let log = scubaLog()
        let xml = UDDFWriter.document(logs: [log], imported: [], generatorVersion: "2.2", exportedAt: t0, timeZone: seoul).xml
        // 가져오기는 기기 시간대가 달라도 파일의 오프셋을 따른다.
        let result = try UDDFImporter.parse(data: Data(xml.utf8), fileName: "DiveCore.uddf",
                                            defaultTimeZone: TimeZone(identifier: "America/Los_Angeles")!)
        XCTAssertEqual(result.generatorName, "DiveCore")
        XCTAssertEqual(result.unreadableDiveCount, 0)
        let d = try XCTUnwrap(result.dives.first)
        XCTAssertEqual(d.date.timeIntervalSince1970, log.date.timeIntervalSince1970.rounded(.down), accuracy: 0.001, "초 단위")
        XCTAssertEqual(d.duration, log.duration)
        XCTAssertEqual(d.maxDepth, log.maxDepth, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(d.avgDepth), log.avgDepth, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(d.waterTempMin), try XCTUnwrap(log.waterTempMin), accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(d.oxygenPercent), 32, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(d.tankVolumeLiters), 11.1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(d.startBar), 205, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(d.endBar), 62, accuracy: 0.01)
        XCTAssertEqual(d.siteName, log.location)
        XCTAssertEqual(try XCTUnwrap(d.latitude), try XCTUnwrap(log.entryPoint?.latitude), accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(d.longitude), try XCTUnwrap(log.entryPoint?.longitude), accuracy: 1e-6)
        XCTAssertEqual(d.buddy, log.buddy)
        XCTAssertEqual(d.notes, log.note)
        let expected = try XCTUnwrap(log.routeSamples)
        XCTAssertEqual(d.samples.map(\.t), expected.map { Double($0.t) })
        for (a, b) in zip(d.samples, expected) { XCTAssertEqual(a.depth, b.depth, accuracy: 0.005) }
    }

    func testImportedDiveSurvivesReExport() throws {
        let src = importedDive()
        let xml = UDDFWriter.document(logs: [], imported: [src], generatorVersion: "t", exportedAt: t0, timeZone: seoul).xml
        let d = try XCTUnwrap(UDDFImporter.parse(data: Data(xml.utf8), fileName: "re.uddf", defaultTimeZone: seoul).dives.first)
        XCTAssertEqual(d.date, src.date)
        XCTAssertEqual(d.samples.map(\.t), src.samples.map(\.t))
        let temps = d.samples.compactMap(\.temperature), srcTemps = src.samples.compactMap(\.temperature)
        XCTAssertEqual(temps.count, srcTemps.count)
        for (a, b) in zip(temps, srcTemps) { XCTAssertEqual(a, b, accuracy: 0.01, "K ↔ °C") }
        let pressures = d.samples.compactMap(\.pressure), srcPressures = src.samples.compactMap(\.pressure)
        XCTAssertEqual(pressures.count, srcPressures.count)
        for (a, b) in zip(pressures, srcPressures) { XCTAssertEqual(a, b, accuracy: 0.01, "Pa ↔ bar") }
        XCTAssertEqual(try XCTUnwrap(d.startBar), 200, accuracy: 0.01)
        XCTAssertEqual(d.siteName, "Blue Hole")
        XCTAssertEqual(d.buddy, "Jane")
    }

    // MARK: - JSON backup

    func testJSONBackupIsLosslessForTheAppsOwnLogs() throws {
        var free = freediveLog(tag: "CWT")
        free.photoIDs = [UUID()]
        let logs = [scubaLog(), free]
        let backup = DiveLogJSONBackup(logs: logs, importedLogs: [importedDive()], appVersion: "2.2 (152)", exportedAt: t0)
        let data = try backup.encoded()
        let decoded = try JSONDecoder().decode(DiveLogJSONBackup.self, from: data)
        XCTAssertEqual(decoded.format, "divecore.backup")
        XCTAssertEqual(decoded.formatVersion, 1)
        XCTAssertEqual(decoded.appVersion, "2.2 (152)")
        XCTAssertEqual(decoded.importedLogs, backup.importedLogs)
        // 앱 저장소와 같은 인코더로 원본과 복원본을 인코드하면 바이트가 같다 — 잃은 필드·반올림이 없다.
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try enc.encode(decoded.logs), try enc.encode(logs))
        XCTAssertEqual(decoded.logs[0].date, t0, "소수 초까지")
        XCTAssertEqual(decoded.logs[0].routeSamples, logs[0].routeSamples)
        XCTAssertEqual(decoded.logs[1].freediveSubDives, logs[1].freediveSubDives)
    }

    func testJSONBackupEnvelopeDecodesWithMissingFields() throws {
        let decoded = try JSONDecoder().decode(DiveLogJSONBackup.self, from: Data("{}".utf8))
        XCTAssertTrue(decoded.logs.isEmpty)
        XCTAssertTrue(decoded.importedLogs.isEmpty)
        XCTAssertEqual(decoded.format, DiveLogJSONBackup.formatIdentifier)
    }

    // MARK: - Selection & files

    func testDateRangeSelectionIsInclusiveByCalendarDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoul
        func at(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 9, day: d, hour: h))! }
        func log(_ date: Date) -> DiveLog {
            DiveLog(date: date, maxDepth: 10, avgDepth: 5, duration: 600, avgSAC: 0, startBar: 200, endBar: 0, tankConfig: TankConfig())
        }
        let logs = [log(at(1, 23)), log(at(2, 0)), log(at(3, 23)), log(at(4, 0))]
        var imp = importedDive()
        imp.date = at(3, 12)
        let sel = DiveLogExportSelection.select(logs: logs, imported: [imp], scope: .dateRange(from: at(3, 18), to: at(2, 6)),
                                                includeImported: true, calendar: cal)
        XCTAssertEqual(sel.logs.map(\.date), [at(2, 0), at(3, 23)], "양 끝 날짜 포함, 순서가 뒤집혀도 같다")
        XCTAssertEqual(sel.imported.count, 1)
        let noImported = DiveLogExportSelection.select(logs: logs, imported: [imp], scope: .all, includeImported: false, calendar: cal)
        XCTAssertEqual(noImported.totalCount, 4)
        let single = DiveLogExportSelection.select(logs: logs, imported: [imp], scope: .single(logs[2].id), includeImported: true)
        XCTAssertEqual(single.logs.map(\.id), [logs[2].id])
        XCTAssertTrue(single.imported.isEmpty)
    }

    func testExportFileIsWrittenWithTheRightNameAndContent() throws {
        let sel = DiveLogExportSelection(logs: [scubaLog()], imported: [])
        let out = try DiveLogExportFile.write(selection: sel, format: .uddf, scope: .single(sel.logs[0].id),
                                              appVersion: "2.2", now: t0, timeZone: seoul)
        XCTAssertTrue(out.url.lastPathComponent.hasPrefix("DiveCore-Dive-"))
        XCTAssertEqual(out.url.pathExtension, "uddf")
        XCTAssertEqual(out.exportedCount, 1)
        let text = try String(contentsOf: out.url, encoding: .utf8)
        XCTAssertTrue(text.contains("<uddf"))
        let csv = try DiveLogExportFile.write(selection: sel, format: .csv, scope: .all, appVersion: "2.2", now: t0, timeZone: seoul)
        XCTAssertEqual(csv.url.pathExtension, "csv")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.url.path), "새 내보내기 전에 지난 파일을 지운다")
        let json = try DiveLogExportFile.write(selection: sel, format: .json, scope: .all, appVersion: "2.2", now: t0, timeZone: seoul)
        XCTAssertTrue(json.url.lastPathComponent.hasPrefix("DiveCore-Logs-"),
                      "'Backup'이라 부르지 않는다 — 이 앱은 이 파일을 다시 가져오지 못한다")
        XCTAssertEqual(json.url.pathExtension, "json")
    }

    // MARK: - UDDF skipped sessions (2.2 review)

    func testCSVSourceVocabularyIsOneSet() {
        let rows = csvRows(DiveLogCSVExporter.document(logs: [scubaLog(userEntered: true), scubaLog(userEntered: false)],
                                                       imported: [importedDive()], timeZone: seoul))
        let allowed: Set<String> = ["", "diver_entered", "estimated", "imported"]
        for row in rows {
            XCTAssertTrue(allowed.contains(row["pressure_source"] ?? "?"), "\(row["pressure_source"] ?? "nil")")
            XCTAssertTrue(allowed.contains(row["sac_source"] ?? "?"), "\(row["sac_source"] ?? "nil")")
        }
    }

    func testScreenCountAndFileAgreeOnSkippedFreediveSessions() throws {
        let logs = [scubaLog(), freediveLog(tag: "CWT"), freediveLog(tag: "STA"), freediveLog(tag: "DYN"),
                    freediveLog(tag: "FIM", withSamples: false)]
        let sel = DiveLogExportSelection(logs: logs, imported: [importedDive()])
        let written = UDDFWriter.document(logs: sel.logs, imported: sel.imported, generatorVersion: "t",
                                          exportedAt: t0, timeZone: seoul)
        XCTAssertEqual(sel.uddfSkippedSessionCount, 3)
        XCTAssertEqual(sel.uddfSkippedSessionCount, written.skippedFreediveSessions,
                       "화면이 세는 수와 파일에서 빠진 수가 다르면 개수 문구가 거짓이 된다")
        XCTAssertEqual(sel.exportedCount(for: .uddf), 3, "스쿠버 1 + CWT 세션 1 + 가져온 다이브 1")
        XCTAssertEqual(sel.exportedCount(for: .csv), 6)
        XCTAssertEqual(sel.exportedCount(for: .json), 6)
        let out = try DiveLogExportFile.write(selection: sel, format: .uddf, scope: .all, appVersion: "t", now: t0, timeZone: seoul)
        XCTAssertEqual(out.skippedFreediveSessions, 3, "공유 전 알림이 이 값을 쓴다")
        XCTAssertEqual(out.exportedCount, 3)
    }

    func testPoolOnlySelectionHasNothingForUDDF() {
        let sel = DiveLogExportSelection(logs: [freediveLog(tag: "STA"), freediveLog(tag: "DYN")], imported: [])
        XCTAssertEqual(sel.exportedCount(for: .uddf), 0, "버튼이 꺼져야 한다 — 다이브 0개인 .uddf를 조용히 공유하지 않는다")
        XCTAssertEqual(sel.exportedCount(for: .csv), 2)
    }

    func testFullScreenGatesUDDFOnTheSameCount() throws {
        let view = compactSource(try source("DiveComputer/DataExportView.swift"))
        XCTAssertTrue(view.contains("private var exportCount: Int { selection.exportedCount(for: format) }"))
        XCTAssertTrue(view.contains(".disabled(isExporting || exportCount == 0)"), "UDDF 결과가 0개면 내보내기를 막는다")
        XCTAssertTrue(view.contains("String(format: \"export.count_fmt\".localized, locale: .current, exportCount)"),
                      "개수 문구는 형식별로 실제로 들어가는 수")
        XCTAssertTrue(view.contains("String(format: \"export.uddf_skipped_fmt\".localized, locale: .current, skippedCount)"))
        // 빠진 세션이 있으면 공유 시트보다 알림이 먼저다.
        let run = try XCTUnwrap(view.range(of: "private func runExport() {"))
        let body = String(view[run.upperBound...].prefix(2400))
        let check = try XCTUnwrap(body.range(of: "if output.skippedFreediveSessions > 0 {"))
        let alert = try XCTUnwrap(body.range(of: "title: \"export.uddf_skipped_title\".localized"))
        let deferred = try XCTUnwrap(body.range(of: "ExportSharePresenter.present(url: url, afterDismissal: true)"))
        XCTAssertLessThan(check.lowerBound, alert.lowerBound)
        XCTAssertLessThan(alert.lowerBound, deferred.lowerBound, "알림을 확인한 뒤에 공유 시트를 띄운다")
        let single = compactSource(try source("DiveComputer/DataExportView.swift"))
        XCTAssertTrue(single.contains("selection.exportedCount(for: .uddf) == 0 ? [.csv, .json] : DiveLogExportFormat.allCases"),
                      "한 다이브 시트와 전체 화면이 같은 판정을 쓴다")
    }

    func testTimestampFormattersStayCorrectAcrossTimeZones() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let la = TimeZone(identifier: "America/Los_Angeles")!
        // 캐시가 시간대별로 나뉘는지 — 번갈아 불러도 섞이지 않는다.
        for _ in 0..<3 {
            XCTAssertEqual(DiveLogExportFormatting.isoDateTime(t0, timeZone: seoul), "2026-05-29T05:26:40+09:00")
            XCTAssertEqual(DiveLogExportFormatting.isoDateTime(t0, timeZone: utc), "2026-05-28T20:26:40+00:00")
            XCTAssertEqual(DiveLogExportFormatting.isoDateTime(t0, timeZone: la), "2026-05-28T13:26:40-07:00")
            XCTAssertEqual(DiveLogExportFormatting.fileDateStamp(t0, timeZone: seoul), "2026-05-29")
            XCTAssertEqual(DiveLogExportFormatting.fileDateStamp(t0, timeZone: la), "2026-05-28")
            XCTAssertEqual(DiveLogExportFormatting.fileTimeStamp(t0, timeZone: seoul), "2026-05-29-0526")
        }
    }

    // MARK: - Source helpers (#filePath는 헬퍼에만)

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compactSource(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }
}
