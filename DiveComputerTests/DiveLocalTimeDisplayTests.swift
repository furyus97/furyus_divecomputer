//
//  DiveLocalTimeDisplayTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone, 오너 결정 §8 · §17) — 다이브 시각은 다이브 현지 시각으로 찍히고, 귀국해도 바뀌지 않는다.
//
//  고정하는 것:
//   · 발리(UTC+8) 10:00 다이브는 이 기기가 어느 시간대에 있든 10:00으로 찍힌다(행·제목·상세·접근성 라벨·공유 카드 규칙).
//   · 날짜 묶음(월 섹션·차트의 '같은 날'·여행 범위·카드의 최근 다이브)도 다이브 현지 날짜를 쓴다.
//   · 시간대를 모르면(가져온 파일에 오프셋 없음) 이 기기 시간대로 적는다 — 추측하지 않는다.
//   · 24시간제를 강제한 압축 표기는 14개 로케일 모두 분이 두 자리다('10:5' 사건).
//   · 리포트는 짝 로그(report(for:)와 같은 창)의 시간대를 쓴다.
//   · 위젯 스냅샷이 마지막 다이브의 시간대를 싣고, 구 스냅샷도 읽는다.
//   · 다이브 시각을 찍는 모든 화면이 공유 도우미 하나(DiveLocalTime)를 지난다 — 소스 계약(주석 제외).
//

import XCTest
@testable import DiveComputer

final class DiveLocalTimeDisplayTests: XCTestCase {

    /// 2026-09-26 02:00:00 UTC = 발리 10:00 = 서울 11:00.
    private let diveStart = Date(timeIntervalSince1970: 1_790_388_000)
    private let bali = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let newYork = TimeZone(identifier: "America/New_York")!

    private static let locales = ["ko", "en", "ja", "zh-Hans", "zh-Hant", "de", "fr", "es",
                                  "it", "nl", "pl", "pt-BR", "ru", "tr"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    /// 주석 줄과 줄 끝 주석을 뺀다(계약 문자열을 인용한 주석이 통과시키지 않게).
    private func codeOnly(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { line -> Substring in
                if let r = line.range(of: "  //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: "\n")
    }

    private func log(start: Date? = nil, stamp: DiveTimeZoneStamp? = nil, depth: Double = 18,
                     duration: TimeInterval = 2400) -> DiveLog {
        var l = DiveLog(date: start ?? diveStart, maxDepth: depth, avgDepth: 11, duration: duration, avgSAC: 15,
                        startBar: 200, endBar: 60, tankConfig: TankConfig(), diveMode: .scuba)
        l.timeZoneStamp = stamp ?? bali
        return l
    }

    // MARK: - 귀국해도 바뀌지 않는다

    func testABaliDiveStaysAtBaliTimeWhereverThePhoneIs() {
        let l = log()
        XCTAssertEqual(l.displayTimeZone.secondsFromGMT(for: diveStart), 28800)
        XCTAssertEqual(DiveLocalTime.clock24(l.date, in: l.displayTimeZone), "10:00",
                       "발리 10:00 다이브가 이 기기 시간대로 다시 읽혔다")
        let ko = Locale(identifier: "ko_KR")
        XCTAssertEqual(DiveLogRowFormat.compactDateTime(l.date, timeZone: l.displayTimeZone, locale: ko), "9월 26일 10:00")
        XCTAssertTrue(DiveLogRowFormat.titleTime(l.date, timeZone: l.displayTimeZone, locale: ko).contains("10:00"))
        XCTAssertFalse(DiveLogRowFormat.titleDateTime(l.date, timeZone: l.displayTimeZone, locale: ko).contains("11:00"),
                       "서울 시각(11:00)이 제목에 찍혔다")
        let a11y = DiveLogRowAccessibility.label(location: "Tulamben", date: l.date, timeZone: l.displayTimeZone,
                                                 depthText: "18 m", durationText: "40min", score: nil,
                                                 locale: Locale(identifier: "en_US"))
        XCTAssertTrue(a11y.contains("10:00"), "VoiceOver가 화면과 다른 시각을 읽는다: \(a11y)")

        // 같은 순간을 서울·뉴욕 기기가 '대신' 읽으면 다르다 — 즉 위 결과는 기기 시간대와 무관한 값이다.
        XCTAssertEqual(DiveLocalTime.clock24(l.date, in: seoul), "11:00")
        XCTAssertEqual(DiveLocalTime.clock24(l.date, in: newYork), "22:00")
    }

    func testUnknownZoneFallsBackToTheDeviceZoneWithoutGuessing() {
        XCTAssertEqual(DiveLocalTime.displayZone(.unknown, fallback: newYork), newYork)
        XCTAssertEqual(DiveLocalTime.displayZone(bali, fallback: newYork).secondsFromGMT(for: diveStart), 28800)
        let imported = DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile)
        XCTAssertEqual(DiveLocalTime.displayZone(imported, fallback: seoul).secondsFromGMT(for: diveStart), -10800)
    }

    func testCompactTimeKeepsTwoDigitMinutesInEveryLocale() {
        let fiveAfter = diveStart.addingTimeInterval(5 * 60)   // 발리 10:05
        for id in Self.locales {
            let s = DiveLocalTime.compactDateTime(fiveAfter, in: bali.timeZone!, locale: Locale(identifier: id))
            XCTAssertTrue(s.contains("10:05") || s.contains("10.05"), "\(id): '\(s)' — 분이 한 자리로 찍혔거나 시각이 틀렸다")
            XCTAssertFalse(s.contains("11:05"), "\(id): 서울 시각이 찍혔다")
        }
    }

    func testZoneLabelAndDeviceComparison() {
        let z = bali.timeZone!
        XCTAssertEqual(DiveLocalTime.zoneLabel(diveStart, in: z, locale: Locale(identifier: "en_US")), "GMT+8")
        XCTAssertTrue(DiveLocalTime.differsFromDevice(diveStart, zone: z, device: seoul))
        XCTAssertFalse(DiveLocalTime.differsFromDevice(diveStart, zone: TimeZone(secondsFromGMT: 32400)!, device: seoul),
                       "오프셋이 같으면 다른 시간대 이름이라도 표기를 붙일 필요가 없다")
    }

    // MARK: - 날짜 묶음도 현지 날짜

    func testLateNightDiveBelongsToItsLocalDay() {
        // 발리 23:30 = 서울 다음 날 00:30. 현지 날짜는 26일이다.
        let lateNight = Date(timeIntervalSince1970: 1_790_436_600)   // 2026-09-26 15:30 UTC
        let l = log(start: lateNight)
        XCTAssertEqual(DiveLocalTime.localDay(l.date, in: l.displayTimeZone).day, 26)
        XCTAssertEqual(DiveLocalTime.localDay(l.date, in: seoul).day, 27, "전제: 서울 달력으로는 다음 날")
        XCTAssertEqual(ChartDayDisambiguator.dayKey(l.date, in: l.displayTimeZone), 20260926)
        let morning = log(start: Date(timeIntervalSince1970: 1_790_467_200))   // 2026-09-27 00:00 UTC = 발리 08:00
        XCTAssertFalse(DiveLocalTime.isSameLocalDay(l.date, in: l.displayTimeZone, morning.date, in: morning.displayTimeZone),
                       "발리 26일 밤과 27일 아침이 같은 날로 묶였다(서울 달력으로 자른 결과)")
    }

    func testDiverCardLastDiveUsesTheDivesOwnZone() {
        let older = log(start: diveStart.addingTimeInterval(-86_400))
        let last = log(start: Date(timeIntervalSince1970: 1_790_436_600))   // 발리 26일 23:30
        let stats = DiverHistoryStats.compute([last, older])
        XCTAssertEqual(stats.lastDiveDate, last.date)
        XCTAssertEqual(stats.lastDiveTimeZone?.secondsFromGMT(for: last.date), 28800)
        XCTAssertEqual(stats.lastDiveText,
                       DiveLocalTime.dateTime(last.date, date: .abbreviated, time: .omitted, in: bali.timeZone!))
    }

    func testTripRangeFormatsEachEndInItsOwnZone() throws {
        let day1 = log(start: Date(timeIntervalSince1970: 1_790_436_600))            // 발리 26일 23:30
        let day2 = log(start: Date(timeIntervalSince1970: 1_790_467_200))            // 발리 27일 08:00
        let trip = try XCTUnwrap(TripGrouping.group([day1, day2]).first)
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(TripPresentation.startZone(trip).secondsFromGMT(for: day1.date), 28800)
        let range = TripPresentation.dateRange(trip, locale: en)
        XCTAssertTrue(range.contains("26"), "여행이 현지 26일에 시작했는데 '\(range)'")
        XCTAssertTrue(range.contains("27"), "여행이 현지 27일에 끝났는데 '\(range)'")
        let single = try XCTUnwrap(TripGrouping.group([day1]).first)
        XCTAssertEqual(TripPresentation.dateRange(single, locale: en),
                       DiveLocalTime.dateTime(day1.date, date: .abbreviated, time: .omitted, in: bali.timeZone!, locale: en))
    }

    // MARK: - 리포트

    private func report(date: Date, maxDepth: Double = 18, duration: TimeInterval = 2400) -> DiveReport {
        DiveReport(diveDate: date, diveScore: 80, summary: "s",
                   stressZones: [], sacProfiles: [], riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: maxDepth, duration: duration, avgHR: 0, maxHR: 0)
    }

    func testReportUsesItsLogsZoneWithTheSameMatchWindow() {
        let l = log()
        let other = log(start: diveStart.addingTimeInterval(4 * 3600),
                        stamp: DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .recordedAtDive))
        let r = report(date: diveStart.addingTimeInterval(20))
        XCTAssertEqual(DiveReportTimeZone.matchingLog(for: r, in: [other, l])?.id, l.id)
        XCTAssertEqual(DiveReportTimeZone.zone(for: r, in: [other, l], fallback: newYork).secondsFromGMT(for: diveStart), 28800)
        let unmatched = report(date: diveStart.addingTimeInterval(20), maxDepth: 30)
        XCTAssertEqual(DiveReportTimeZone.zone(for: unmatched, in: [l], fallback: newYork), newYork,
                       "짝이 없는 리포트는 이 기기 시간대 — 다른 로그의 시간대를 빌리지 않는다")

        // report(for:)와 같은 창이다 — 둘이 어긋나면 리포트 화면과 로그 상세의 시각이 달라진다.
        let vm = compactSource("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertTrue(vm.contains("return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30"),
                      "report(for:)의 창이 바뀌었다 — DiveReportTimeZone.matchingLog도 같이 고쳐라")
    }

    private func compactSource(_ path: String) -> String {
        codeOnly((try? source(path)) ?? "").components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 위젯 스냅샷

    func testWidgetSnapshotCarriesTheLastDiveZoneAndReadsOldSnapshots() throws {
        let legacy = #"{"schema":1,"lastDiveEnd":780002400,"lastDiveStart":780000000,"usesFeet":false}"#
        let old = try JSONDecoder().decode(SurfaceWidgetSnapshot.self, from: Data(legacy.utf8))
        XCTAssertNil(old.lastDiveTimeZone, "구 스냅샷(키 없음)은 모름")

        let snap = SurfaceWidgetSync.makeSnapshot(logs: [log()], liveActivityEnd: nil, usesFeet: false, now: diveStart)
        XCTAssertEqual(snap.lastDiveTimeZone, bali, "마지막 다이브의 시간대가 위젯까지 가지 않는다")
        XCTAssertEqual(try JSONDecoder().decode(SurfaceWidgetSnapshot.self, from: JSONEncoder().encode(snap)), snap)

        let broken = legacy.replacingOccurrences(of: "\"usesFeet\":false", with: "\"usesFeet\":false,\"lastDiveTimeZone\":7")
        XCTAssertNoThrow(try JSONDecoder().decode(SurfaceWidgetSnapshot.self, from: Data(broken.utf8)),
                         "깨진 시간대 값 하나로 스냅샷 전체를 버렸다")

        let lateNight = Date(timeIntervalSince1970: 1_790_436_600)   // 발리 26일
        XCTAssertTrue(SurfaceWidgetFormat.shortDate(lateNight, locale: Locale(identifier: "en_US"), timeZone: bali.timeZone!)
                        .contains("26"))
        let views = codeOnly(try source("SurfaceWidgetKit/SurfaceWidgetViews.swift"))
        XCTAssertTrue(views.contains("SurfaceWidgetFormat.shortDate(start, timeZone: zone)"),
                      "위젯의 '마지막 다이브' 날짜가 다이브 시간대를 쓰지 않는다")
    }

    // MARK: - 한 도우미를 지난다(소스 계약)

    /// 다이브 시각을 찍는 화면 파일들. 여기서 다이브·리포트·여행 날짜를 `.formatted`/`Text(date, style:)`로 직접 찍으면
    /// 그 화면만 이 기기 시간대로 돌아간다.
    private static let displayFiles = [
        "DiveComputer/DiveLogListView.swift", "DiveComputer/DiveLogDetailView.swift",
        "DiveComputer/DiveLogShareCard.swift", "DiveComputer/TodayView.swift", "DiveComputer/ImprovedHomeView.swift",
        "DiveComputer/HomeSharedSections.swift", "DiveComputer/TripViews.swift", "DiveComputer/DiveReportView.swift",
        "DiveComputer/AIAnalyticsTabView.swift", "DiveComputer/DiverCardView.swift", "DiveComputer/DiverCard.swift",
        "DiveComputer/ImportedDiveLogViews.swift", "DiveComputer/PhotoEditor/PhotoEditorView.swift",
        "SurfaceWidgetKit/SurfaceWidgetViews.swift",
    ]

    func testEveryDiveDateSurfaceGoesThroughTheOneHelper() throws {
        let forbidden = [
            "log.date.formatted(", "dive.date.formatted(", "report.diveDate.formatted(", "first.diveDate.formatted(",
            "last.diveDate.formatted(", "trip.startDate.formatted(", "Text(log.date,", "Text(report.diveDate,",
            "Text(dive.date,", "d.formatted(date:", "lastDiveDate.map { $0.formatted", "ChartDayDisambiguator.timeFormatter",
            "Calendar.current.startOfDay(for: report.diveDate)", "logs.first?.date.formatted(",
        ]
        let rowCall = try NSRegularExpression(pattern: #"DiveLogRowFormat\.(compactDateTime|titleDateTime|titleDate|titleTime)\(([^()]|\([^()]*\))*\)"#)
        var rowCalls = 0
        // 2.2 통합 w2: 식별자 경계로 찾는다. 단순 포함 검사는 'd.formatted(date:'가 기기 레인의 `status.waitEnd.formatted(date:`
        //   (로그 상세의 비행 제한 종료 — 시간대 레인 결정대로 **이 기기 시간대**가 맞는 절대 미래 시각)의 꼬리에 걸렸다.
        //   금지 목록 자체와 그 뜻(다이브 시각을 직접 찍지 않는다)은 그대로다.
        func containsToken(_ code: String, _ token: String) -> Bool {
            let pattern = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: token)
            return code.range(of: pattern, options: .regularExpression) != nil
        }
        XCTAssertTrue(containsToken("let s = d.formatted(date: .abbreviated, time: .omitted)", "d.formatted(date:"), "경계 검사가 진짜 위반을 놓친다")
        XCTAssertFalse(containsToken("Text(status.waitEnd.formatted(date: .abbreviated, time: .shortened))", "d.formatted(date:"))
        for file in Self.displayFiles {
            let code = codeOnly(try source(file))
            for f in forbidden {
                XCTAssertFalse(containsToken(code, f), "\(file): '\(f)' — 다이브 시각을 이 기기 시간대로 직접 찍는다(DiveLocalTime을 거쳐라)")
            }
            for m in rowCall.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                let call = String(code[Range(m.range, in: code)!])
                rowCalls += 1
                XCTAssertTrue(call.contains("timeZone:"), "\(file): \(call) — 시간대 없이 행 표기를 불렀다(기본값 .current)")
            }
        }
        XCTAssertGreaterThanOrEqual(rowCalls, 8, "행 표기 호출을 하나도 못 찾으면 이 검사는 아무것도 안 한다")

        // 도우미 자체: 강제 24시간 표기는 분 두 자리, 모든 포매터가 시간대를 받는다.
        let helper = codeOnly(try source("SurfaceWidgetKit/DiveLocalTime.swift"))
        XCTAssertTrue(helper.contains(".hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)"))
        XCTAssertFalse(helper.contains("in zone: TimeZone ="), "공유 도우미의 포매터가 기본값으로 이 기기 시간대를 몰래 쓴다")
    }
}
