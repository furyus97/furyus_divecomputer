//
//  DiveTimeZoneCaptionTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone) — 로그 상세의 시간대 한 줄과 그 14개 언어 문구.
//
//  고정하는 것:
//   · 언제 붙는가: 시간대를 모르면 항상('시간대 정보 없음'), 이 기기와 오프셋이 다르면 — 추정이면 '(추정)', 기록·가져온
//     오프셋이면 '다이브 현지 시각' — 같으면 붙이지 않는다. 추정을 '다이브 현지'라고 말하지 않는다.
//   · 14개 언어 모두 세 키가 있고, _fmt는 %@ 하나, '모름'에는 형식 지정자가 없다. 채운 결과에 시간대 표기가 들어간다.
//   · 로그 상세와 가져온 다이브 상세가 이 판정을 쓰고, 목록 행은 쓰지 않는다(행은 폭이 없다 — 잘림 금지).
//   · (리뷰 #2) 오프셋 없이 가져와 파일의 벽시계를 보존한 다이브는 '시간대 정보 없음 · 가져온 시각 그대로'라고 말한다 —
//     '이 iPhone 시간으로 표시'는 이제 사실이 아니다. 14개 언어에 새 키가 있고, 옛 '모름' 문구와 다르다.
//

import XCTest
@testable import DiveComputer

final class DiveTimeZoneCaptionTests: XCTestCase {

    private let date = Date(timeIntervalSince1970: 1_790_388_000)   // 2026-09-26 02:00 UTC
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let baliZone = TimeZone(identifier: "Asia/Makassar")!
    private let en = Locale(identifier: "en_US")
    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private static let keys = ["log.time_zone.dive_local_fmt", "log.time_zone.estimated_fmt", "log.time_zone.unknown"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func code(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testWhenTheLineAppearsAndWhatItClaims() {
        typealias C = DiveTimeZoneCaption
        let recorded = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
        let inferredSeoul = DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .inferredAtMigration)
        let imported = DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile)

        XCTAssertEqual(C.kind(stamp: .unknown, date: date, device: seoul, locale: en), .unknown, "모르는 시간대는 항상 말한다")
        XCTAssertEqual(C.kind(stamp: recorded, date: date, device: seoul, locale: en), .diveLocal(zoneLabel: "GMT+8"))
        XCTAssertNil(C.kind(stamp: recorded, date: date, device: baliZone, locale: en), "현지에서 본 현지 다이브에 줄을 더했다")
        XCTAssertEqual(C.kind(stamp: inferredSeoul, date: date, device: baliZone, locale: en), .estimated(zoneLabel: "GMT+9"),
                       "앞선 버전의 추정 시간대를 '다이브 현지 시각'이라고 말했다")
        XCTAssertNil(C.kind(stamp: inferredSeoul, date: date, device: seoul, locale: en), "집에서 본 추정 시간대에 줄을 더했다")
        XCTAssertEqual(C.kind(stamp: imported, date: date, device: seoul, locale: en), .diveLocal(zoneLabel: "GMT-3"))
    }

    func testEveryLocaleHasTheThreeStringsWithTheRightPlaceholders() throws {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        for loc in Self.locales {
            let bundle = try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), loc)))
            for key in Self.keys {
                let v = bundle.localizedString(forKey: key, value: "«missing»", table: nil)
                XCTAssertNotEqual(v, "«missing»", "\(loc): \(key) 없음")
                XCTAssertFalse(v.trimmingCharacters(in: .whitespaces).isEmpty, "\(loc): \(key) 빈 문자열")
                let specifiers = v.components(separatedBy: "%").count - 1
                if key.hasSuffix("_fmt") {
                    XCTAssertEqual(specifiers, 1, "\(loc): \(key) — 형식 지정자는 %@ 하나여야 한다: \(v)")
                    XCTAssertTrue(v.contains("%@"), "\(loc): \(key)")
                    XCTAssertTrue(String(format: v, "GMT+8").contains("GMT+8"), "\(loc): \(key)")
                } else {
                    XCTAssertEqual(specifiers, 0, "\(loc): \(key) — 형식 지정자가 섞였다: \(v)")
                }
            }
            XCTAssertNotEqual(bundle.localizedString(forKey: Self.keys[0], value: nil, table: nil),
                              bundle.localizedString(forKey: Self.keys[1], value: nil, table: nil),
                              "\(loc): '다이브 현지'와 '추정'이 같은 문구다 — 화면이 둘을 구분하지 못한다")
        }
    }

    func testAnImportedWallClockIsStillUnknownButNotConverted() {
        typealias C = DiveTimeZoneCaption
        XCTAssertEqual(C.kind(stamp: .unknown, date: date, device: seoul, locale: en, keepsImportedWallClock: true),
                       .unknownKeptAsImported, "파일 시각 그대로인 다이브에 '이 iPhone 시간으로 표시'라고 말한다")
        XCTAssertEqual(C.kind(stamp: .unknown, date: date, device: baliZone, locale: en, keepsImportedWallClock: true),
                       .unknownKeptAsImported, "모르는 시간대는 기기와 무관하게 항상 말한다")
        XCTAssertEqual(C.kind(stamp: .unknown, date: date, device: seoul, locale: en), .unknown, "기준이 없는 옛 기록은 종전 문구")
        let imported = DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile)
        XCTAssertEqual(C.kind(stamp: imported, date: date, device: seoul, locale: en, keepsImportedWallClock: true),
                       .diveLocal(zoneLabel: "GMT-3"), "원본 오프셋이 있으면 벽시계 기준은 판정에 끼지 않는다")
    }

    func testEveryLocaleHasTheImportedWallClockCaption() throws {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        for loc in Self.locales {
            let bundle = try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), loc)))
            let v = bundle.localizedString(forKey: "log.time_zone.unknown_as_imported", value: "«missing»", table: nil)
            XCTAssertNotEqual(v, "«missing»", "\(loc): log.time_zone.unknown_as_imported 없음")
            XCTAssertFalse(v.trimmingCharacters(in: .whitespaces).isEmpty, "\(loc): 빈 문자열")
            XCTAssertFalse(v.contains("%"), "\(loc): 형식 지정자가 섞였다: \(v)")
            XCTAssertNotEqual(v, bundle.localizedString(forKey: "log.time_zone.unknown", value: nil, table: nil),
                              "\(loc): '가져온 시각 그대로'와 '이 iPhone 시간으로'가 같은 문구다")
        }
    }

    func testDetailScreensUseTheCaptionAndLogbookRowsDoNot() throws {
        XCTAssertTrue(try code("DiveComputer/DiveLogDetailView.swift")
            .contains("if let zoneCaption = DiveTimeZoneCaption.text(stamp: log.timeZoneStamp, date: log.date) {"))
        XCTAssertTrue(try code("DiveComputer/ImportedDiveLogViews.swift")
            .contains("if let zoneCaption = DiveTimeZoneCaption.text(stamp: dive.timeZoneStamp, date: dive.date, keepsImportedWallClock: dive.wallClockZone != nil) {"),
                      "가져온 다이브 상세가 벽시계 기준을 넘기지 않는다 — 파일 시각 그대로인 다이브에 '이 iPhone 시간으로 표시'라고 말한다")
        XCTAssertFalse(try code("DiveComputer/DiveLogListView.swift").contains("DiveTimeZoneCaption"),
                       "목록 행에 시간대 줄을 넣으면 375pt 행이 잘린다 — 상세가 설명한다")
    }
}
