//
//  SurfaceWidgetSnapshotTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 비행금지 최소 대기·수면 휴식 위젯의 데이터 계약(SurfaceWidgetKit/SurfaceWidgetSnapshot.swift).
//
//  고정하는 것:
//   S1 인코드/디코드 왕복 — 모든 필드 보존, 키가 빠진 구 JSON·모르는 키가 섞인 신 JSON도 디코드, 손상은 nil.
//   S2 저장은 '표시 내용이 바뀐 경우에만' true — updatedAt만 다른 기록이 위젯 리로드를 헛돌리지 않는다.
//   S3 최소 대기 상태 경계 — 종료 시각에 정확히 '종료', 24 h 뒤 '없음'.
//   S4 짧은 표기는 최소 대기 **올림**(짧게 보이지 않음), 수면 휴식 **내림**(길게 보이지 않음) —
//      타임라인 항목 시각(정확한 시 경계)에서도 한 시간짜리 오차가 나지 않는다.
//   S5 타임라인 시각은 정렬·중복 없음·지평선 안, 상태 전환 시각을 모두 포함.
//

import XCTest
@testable import DiveComputer

final class SurfaceWidgetSnapshotTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)   // 고정 기준 시각

    private func tempDefaults() -> (UserDefaults, String) {
        let name = "laneE.surfaceWidget.test.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func full() -> SurfaceWidgetSnapshot {
        SurfaceWidgetSnapshot(minimumWaitEnd: t0.addingTimeInterval(18 * 3600),
                              lastDiveEnd: t0,
                              lastDiveStart: t0.addingTimeInterval(-2700),
                              lastDiveMaxDepthMeters: 18.4,
                              lastDiveDurationSeconds: 2700,
                              usesFeet: true,
                              updatedAt: t0)
    }

    // MARK: - S1 Codable

    func testS1_roundTripPreservesEveryField() throws {
        let s = full()
        let data = try XCTUnwrap(SurfaceWidgetStore.encode(s))
        XCTAssertEqual(SurfaceWidgetStore.decode(data), s)
    }

    func testS1_legacyJSONWithMissingKeysDecodesWithDefaults() throws {
        // 스키마·단위·요약이 없는 최소 형태 — 키가 빠져도 기본값으로 디코드돼야 한다(decodeIfPresent).
        let legacy = #"{"minimumWaitEnd":1790064800}"#.data(using: .utf8)!
        let s = try XCTUnwrap(SurfaceWidgetStore.decode(legacy))
        XCTAssertEqual(s.minimumWaitEnd, Date(timeIntervalSince1970: 1_790_064_800))
        XCTAssertNil(s.lastDiveEnd)
        XCTAssertFalse(s.usesFeet)
        XCTAssertEqual(s.schema, SurfaceWidgetSnapshot.currentSchema)

        let empty = try XCTUnwrap(SurfaceWidgetStore.decode(#"{}"#.data(using: .utf8)!))
        XCTAssertTrue(empty.isEmpty)
    }

    func testS1_futureJSONWithUnknownKeysStillDecodes() throws {
        let future = #"{"schema":7,"lastDiveEnd":1790000000,"usesFeet":true,"newThing":{"a":1},"cnsPercent":42}"#
        let s = try XCTUnwrap(SurfaceWidgetStore.decode(future.data(using: .utf8)))
        XCTAssertEqual(s.schema, 7)
        XCTAssertEqual(s.lastDiveEnd, t0)
        XCTAssertTrue(s.usesFeet)
    }

    func testS1_corruptOrEmptyDataDecodesToNil() {
        XCTAssertNil(SurfaceWidgetStore.decode(nil))
        XCTAssertNil(SurfaceWidgetStore.decode(Data()))
        XCTAssertNil(SurfaceWidgetStore.decode("not json".data(using: .utf8)))
        XCTAssertNil(SurfaceWidgetStore.decode(#"{"minimumWaitEnd":"yesterday"}"#.data(using: .utf8)))
    }

    // MARK: - S2 Store

    func testS2_saveReportsChangeOnlyWhenDisplayedContentChanges() {
        let (d, name) = tempDefaults()
        defer { UserDefaults().removePersistentDomain(forName: name) }
        var s = full()
        XCTAssertTrue(SurfaceWidgetStore.save(s, to: d), "첫 기록은 변경이다")
        s.updatedAt = t0.addingTimeInterval(60)
        XCTAssertFalse(SurfaceWidgetStore.save(s, to: d), "updatedAt만 바뀐 기록은 리로드할 이유가 없다")
        s.lastDiveMaxDepthMeters = 20
        XCTAssertTrue(SurfaceWidgetStore.save(s, to: d))
        XCTAssertEqual(SurfaceWidgetStore.load(from: d)?.lastDiveMaxDepthMeters, 20)
    }

    func testS2_nilOrEmptySnapshotClearsTheKey() {
        let (d, name) = tempDefaults()
        defer { UserDefaults().removePersistentDomain(forName: name) }
        XCTAssertFalse(SurfaceWidgetStore.clear(in: d), "지울 것이 없으면 변경이 아니다")
        XCTAssertTrue(SurfaceWidgetStore.save(full(), to: d))
        XCTAssertTrue(SurfaceWidgetStore.save(SurfaceWidgetSnapshot(usesFeet: true), to: d),
                      "빈 스냅샷(다이브·대기 없음)은 키를 지운다")
        XCTAssertNil(d.data(forKey: SurfaceWidgetStore.snapshotKey))
        XCTAssertTrue(SurfaceWidgetStore.save(full(), to: d))
        XCTAssertTrue(SurfaceWidgetStore.clear(in: d))
        XCTAssertNil(SurfaceWidgetStore.load(from: d))
    }

    func testS2_minimumWaitOnlyKeepsTheSafetyValueAndDropsDiveDetails() {
        let kept = full().minimumWaitOnly()
        XCTAssertEqual(kept.minimumWaitEnd, full().minimumWaitEnd)
        XCTAssertNil(kept.lastDiveEnd)
        XCTAssertNil(kept.lastDiveStart)
        XCTAssertNil(kept.lastDiveMaxDepthMeters)
        XCTAssertNil(kept.lastDiveDurationSeconds)
    }

    // MARK: - S3 Minimum-wait state

    func testS3_minimumWaitStateBoundaries() {
        let end = t0.addingTimeInterval(12 * 3600)
        let s = SurfaceWidgetSnapshot(minimumWaitEnd: end, lastDiveEnd: t0)
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: t0), .active(start: t0, end: end))
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: end.addingTimeInterval(-1)), .active(start: t0, end: end))
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: end), .ended(end: end), "종료 시각에는 '종료'다")
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: end.addingTimeInterval(24 * 3600 - 1)), .ended(end: end))
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: end.addingTimeInterval(24 * 3600)), .none)
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(nil, now: t0), .none)
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(SurfaceWidgetSnapshot(lastDiveEnd: t0), now: t0), .none)
    }

    func testS3_gaugeStartFallsBackTo24hWhenTheDiveEndIsImplausible() {
        let end = t0.addingTimeInterval(18 * 3600)
        // 다이브 종료가 대기 종료 뒤(시계 이상) → 24 h 창
        let odd = SurfaceWidgetSnapshot(minimumWaitEnd: end, lastDiveEnd: end.addingTimeInterval(60))
        XCTAssertEqual(SurfaceWidgetLogic.gaugeStart(snapshot: odd, end: end), end.addingTimeInterval(-24 * 3600))
        XCTAssertEqual(SurfaceWidgetLogic.remainingFraction(start: t0, end: end, now: t0), 1)
        XCTAssertEqual(SurfaceWidgetLogic.remainingFraction(start: t0, end: end, now: end), 0)
        XCTAssertEqual(SurfaceWidgetLogic.remainingFraction(start: t0, end: end, now: t0.addingTimeInterval(9 * 3600)),
                       0.5, accuracy: 1e-9)
        XCTAssertEqual(SurfaceWidgetLogic.remainingFraction(start: end, end: end, now: t0), 0, "0 길이 창은 0")
    }

    // MARK: - S4 Compact time (conservative rounding)

    func testS4_compactRemainingNeverShowsLessThanTheTruth() {
        let end = t0.addingTimeInterval(24 * 3600)
        var r = SystemRandomNumberGenerator()
        for _ in 0..<5_000 {
            let remaining = Double.random(in: 1...(24 * 3600), using: &r)
            let now = end.addingTimeInterval(-remaining)
            switch SurfaceWidgetLogic.compactRemaining(until: end, now: now) {
            case .hours(let h)?:
                XCTAssertGreaterThanOrEqual(Double(h) * 3600 + 0.5, remaining,
                                            "\(remaining)s 남았는데 \(h)h로 표기 — 대기를 짧게 보인다")
                XCTAssertGreaterThan(remaining, 3600 - 0.5, "1 h 이하는 '<1h'여야 한다")
            case .underOneHour?:
                XCTAssertLessThanOrEqual(remaining, 3600.5)
            case nil:
                XCTFail("대기 중인데 nil")
            }
        }
        XCTAssertNil(SurfaceWidgetLogic.compactRemaining(until: end, now: end))
        XCTAssertNil(SurfaceWidgetLogic.compactRemaining(until: end, now: end.addingTimeInterval(5)))
    }

    func testS4_compactRemainingAtExactTimelineBoundaries() {
        let end = t0.addingTimeInterval(18 * 3600 + 0.123)   // 소수 초가 붙은 실제 종료 시각
        for k in 2...18 {
            let at = end.addingTimeInterval(-Double(k) * 3600)
            XCTAssertEqual(SurfaceWidgetLogic.compactRemaining(until: end, now: at), .hours(k),
                           "경계 end−\(k)h 항목은 \(k)h를 그려야 한다")
            XCTAssertEqual(SurfaceWidgetLogic.compactRemaining(until: end, now: at.addingTimeInterval(-2)), .hours(k + 1))
        }
        XCTAssertEqual(SurfaceWidgetLogic.compactRemaining(until: end, now: end.addingTimeInterval(-3600)), .underOneHour)
    }

    func testS4_surfaceIntervalHoursRoundDown() {
        XCTAssertNil(SurfaceWidgetLogic.elapsedWholeHours(since: t0, now: t0.addingTimeInterval(3599)))
        XCTAssertEqual(SurfaceWidgetLogic.elapsedWholeHours(since: t0, now: t0.addingTimeInterval(3600)), 1)
        XCTAssertEqual(SurfaceWidgetLogic.elapsedWholeHours(since: t0, now: t0.addingTimeInterval(2 * 3600 - 1)), 1,
                       "1h 59m 59s는 1h — 휴식을 길게 보이지 않는다")
        XCTAssertEqual(SurfaceWidgetLogic.elapsedWholeHours(since: t0, now: t0.addingTimeInterval(47 * 3600 + 3599)), 47)
    }

    func testS4_surfaceIntervalStates() {
        let s = SurfaceWidgetSnapshot(lastDiveEnd: t0)
        XCTAssertEqual(SurfaceWidgetLogic.surfaceInterval(s, now: t0.addingTimeInterval(60)), .since(t0))
        XCTAssertEqual(SurfaceWidgetLogic.surfaceInterval(s, now: t0.addingTimeInterval(48 * 3600 - 1)), .since(t0))
        XCTAssertEqual(SurfaceWidgetLogic.surfaceInterval(s, now: t0.addingTimeInterval(48 * 3600)), .beyondWindow(t0))
        XCTAssertEqual(SurfaceWidgetLogic.surfaceInterval(nil, now: t0), .none)
        // 미래 종료 시각(시계 되돌림) — 음수 타이머 대신 지금부터 센다.
        let future = SurfaceWidgetSnapshot(lastDiveEnd: t0.addingTimeInterval(600))
        XCTAssertEqual(SurfaceWidgetLogic.surfaceInterval(future, now: t0), .since(t0))
    }

    // MARK: - S5 Timeline

    func testS5_timelineDatesAreSortedUniqueAndBounded() {
        let s = full()
        let now = t0.addingTimeInterval(30 * 60)
        let dates = SurfaceWidgetLogic.timelineDates(for: s, now: now)
        XCTAssertEqual(dates.first, now)
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(Set(dates).count, dates.count)
        XCTAssertTrue(dates.allSatisfy { $0 >= now && $0 <= now.addingTimeInterval(48 * 3600) })
        let end = s.minimumWaitEnd!
        XCTAssertTrue(dates.contains(end), "대기 → 종료 전환 시각이 없다")
        XCTAssertTrue(dates.contains(end.addingTimeInterval(-3600)), "'<1h'로 바뀌는 시각이 없다")
        XCTAssertTrue(dates.contains(end.addingTimeInterval(24 * 3600)), "종료 → 없음 전환 시각이 없다")
        XCTAssertTrue(dates.contains(t0.addingTimeInterval(3600)), "수면 휴식 1 h 표기 전환이 없다")
        XCTAssertLessThan(dates.count, 110, "타임라인 항목이 과하다")
        XCTAssertEqual(SurfaceWidgetLogic.reloadDate(for: s, now: now), dates.last)
    }

    func testS5_noDataMeansASingleEntryAndNoReload() {
        XCTAssertEqual(SurfaceWidgetLogic.timelineDates(for: nil, now: t0), [t0])
        XCTAssertNil(SurfaceWidgetLogic.reloadDate(for: nil, now: t0))
        // 오래된 데이터 — 남은 전환이 없으면 스스로 깨어나지 않는다(앱 기록이 리로드한다).
        let old = SurfaceWidgetSnapshot(minimumWaitEnd: t0.addingTimeInterval(-40 * 3600),
                                        lastDiveEnd: t0.addingTimeInterval(-60 * 3600))
        XCTAssertNil(SurfaceWidgetLogic.reloadDate(for: old, now: t0))
    }

    // MARK: - Formatting

    func testDepthFormattingRoundsAndUsesWholeFeet() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(SurfaceWidgetFormat.depth(meters: 18.4, usesFeet: false, locale: en), "18 m")
        XCTAssertEqual(SurfaceWidgetFormat.depth(meters: 18.5, usesFeet: false, locale: en), "19 m")
        XCTAssertEqual(SurfaceWidgetFormat.depth(meters: 18, usesFeet: true, locale: en), "59 ft")
        XCTAssertEqual(SurfaceWidgetFormat.depth(meters: 40, usesFeet: true, locale: en), "131 ft")
        XCTAssertEqual(SurfaceWidgetFormat.durationMinutes(2700), 45)
        XCTAssertEqual(SurfaceWidgetFormat.durationMinutes(-5), 0)
    }

    func testDeepLinksAreRecognisedAndForeignURLsAreNot() {
        XCTAssertTrue(SurfaceWidgetDeepLink.isWidgetLink(SurfaceWidgetDeepLink.minimumWait))
        XCTAssertTrue(SurfaceWidgetDeepLink.isWidgetLink(SurfaceWidgetDeepLink.surfaceInterval))
        XCTAssertTrue(SurfaceWidgetDeepLink.isWidgetLink(SurfaceWidgetDeepLink.launcher))
        XCTAssertFalse(SurfaceWidgetDeepLink.isWidgetLink(URL(string: "https://widget/minimum-wait")!))
        XCTAssertFalse(SurfaceWidgetDeepLink.isWidgetLink(URL(string: "divecore://other")!))
    }
}
