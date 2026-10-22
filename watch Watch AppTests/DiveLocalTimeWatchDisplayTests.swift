//
//  DiveLocalTimeWatchDisplayTests.swift
//  watch Watch AppTests
//
//  2.2 (lane timezone, 오너 결정 §8) — 워치 로그북·로그 상세·컴플리케이션이 다이브 현지 시각을 찍는다.
//
//  고정하는 것:
//   · 로그의 날짜(오늘/어제/날짜)는 다이브 현지 달력으로 정하고, 이 워치의 오늘·어제와 비교한다 — 발리 26일 밤 다이브는
//     서울로 돌아와 27일에 봐도 '어제'다(서울 달력으로 자르면 '오늘'이 된다).
//   · 시각(timeString)은 레코드의 시간대로 — 이 워치의 지금 시간대로 다시 읽지 않는다.
//   · diveZone을 주지 않으면 종전과 같다(구 테스트·구 레코드 호환).
//   · 컴플리케이션 스냅샷이 마지막 다이브의 시간대를 싣는다.
//
//  watchOS: MainActor 타입(DiveLogRecord)을 만드는 테스트는 async다(CLAUDE.md).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DiveLocalTimeWatchDisplayTests: XCTestCase {

    /// 2026-09-26 15:30 UTC = 발리 23:30(26일) = 서울 00:30(27일).
    private let lateNight = Date(timeIntervalSince1970: 1_790_436_600)
    private let bali = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)

    private func seoulCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return cal
    }

    func testRelativeDateUsesTheDivesLocalDayAgainstTheWatchsToday() async {
        let cal = seoulCalendar()
        let now = Date(timeIntervalSince1970: 1_790_478_000)   // 2026-09-27 03:00 UTC = 서울 27일 12:00
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(DiveLogRecordText.relativeDate(lateNight, now: now, calendar: cal, locale: locale),
                       "logbook.today".localized, "전제: 서울 달력으로 자르면 27일 = 오늘")
        XCTAssertEqual(DiveLogRecordText.relativeDate(lateNight, now: now, calendar: cal, locale: locale,
                                                      diveZone: bali.timeZone),
                       "logbook.yesterday".localized, "발리 26일 밤 다이브가 귀국 후 '오늘'이 됐다")

        let weekLater = now.addingTimeInterval(7 * 86_400)
        let older = DiveLogRecordText.relativeDate(lateNight, now: weekLater, calendar: cal, locale: locale, diveZone: bali.timeZone)
        XCTAssertTrue(older.contains("26"), "현지 날짜(26일)가 아니다: \(older)")
        XCTAssertFalse(older.contains("27"), "서울 날짜(27일)로 찍혔다: \(older)")
    }

    func testRecordStringsUseTheRecordsZone() async {
        let start = Date(timeIntervalSince1970: 1_790_388_000)   // 2026-09-26 02:00 UTC = 발리 10:00
        let r = DiveLogRecord(date: start, startTime: start, endTime: start.addingTimeInterval(2400), duration: 2400,
                              diveMode: "scuba", maxDepth: 18, avgDepth: 11, temperature: 24, maxAscentRate: 8,
                              ndlMin: 30, timeZone: bali)
        XCTAssertEqual(r.displayTimeZone.secondsFromGMT(for: start), 28800)
        XCTAssertEqual(r.timeString, DiveLocalTime.dateTime(start, date: .omitted, time: .shortened, in: bali.timeZone!))
        XCTAssertNotEqual(r.timeString,
                          DiveLocalTime.dateTime(start, date: .omitted, time: .shortened, in: TimeZone(secondsFromGMT: 32400)!),
                          "서울 시각(11:00)과 같다 — 레코드 시간대를 쓰지 않는다")
        XCTAssertEqual(r.relativeDateString,
                       DiveLogRecordText.relativeDate(start, diveZone: r.displayTimeZone))

        let legacy = DiveLogRecord(date: start, startTime: start, endTime: start.addingTimeInterval(2400), duration: 2400,
                                   diveMode: "scuba", maxDepth: 18, avgDepth: 11, temperature: 24, maxAscentRate: 8, ndlMin: 30)
        XCTAssertEqual(legacy.displayTimeZone, TimeZone.current, "시간대 없는 레코드는 이 워치 시간대(추측하지 않는다)")
    }

    func testComplicationSnapshotCarriesTheLastDiveZone() async {
        let last = WatchSurfaceWidgetSync.LastDive(start: lateNight, end: lateNight.addingTimeInterval(2400),
                                                   maxDepthMeters: 18, durationSeconds: 2400, noFlyUntil: nil,
                                                   timeZone: bali)
        let snap = WatchSurfaceWidgetSync.makeSnapshot(noFlyUntilTimestamp: 0, lastDive: last, usesFeet: false, now: lateNight)
        XCTAssertEqual(snap.lastDiveTimeZone, bali, "컴플리케이션 스냅샷에 시간대가 빠졌다")
        XCTAssertTrue(SurfaceWidgetFormat.shortDate(lateNight, locale: Locale(identifier: "en_US"), timeZone: bali.timeZone!)
                        .contains("26"))
    }
}
