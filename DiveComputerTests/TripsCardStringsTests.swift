//
//  TripsCardStringsTests.swift
//  DiveComputerTests
//
//  2.2 wave1 tripscard — 새 문자열(14개 로케일)과 바뀐 사진 안내.
//
//  고정하는 계약:
//   T1  새 키는 14개 로케일 전부에 정확히 한 번(이 레인의 블록), 값이 비어 있지 않고, 형식 문자열의 %@는 하나.
//   T2  카드 사진 안내(diver_card.photos_local_note)는 오너 결정 §10 이후 '백업에 포함되지 않는다'고 말하지 않는다.
//   T3  다이브 하나짜리 제안의 단수 문구는 복수 문구와 모든 로케일에서 다르다(복사해 붙인 채 남지 않게, 리뷰 2026-09-27).
//

import XCTest
@testable import DiveComputer

final class TripsCardStringsTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    static let newKeys = [
        "trip.suggestions_section", "trip.suggestion.question", "trip.suggestion.extend_format",
        "trip.suggestion.accept", "trip.suggestion.accept_extend", "trip.suggestion.dismiss",
        "trip.suggestion.note", "trip.suggestion.a11y_hint", "trip.suggestion.preview_title",
        "trip.new", "trip.add_dives", "trip.picker.select_dives", "trip.picker.move_note",
        "trip.picker.in_trip_format", "trip.picker.none_available", "trip.remove_dive", "trip.split_here",
        "trip.merge_previous", "trip.merge_next", "trip.ungroup", "trip.ungroup_confirm_title",
        "trip.ungroup_confirm_message", "trip.empty_title", "trip.empty_message", "trip.more_actions", "trip.gone",
        "diver_card.share_include_cert_number", "diver_card.share_include_cert_number_desc",
        "diver_card.photos_cloud_note",
        // 리뷰 반영(2026-09-27): 다이브 하나짜리 제안의 단수 질문, 카드 사진에 인쇄된 번호 안내.
        "trip.suggestion.question_one", "trip.suggestion.extend_one_format",
        "diver_card.share_photos_show_cert_number",
    ]

    private func bundle(_ loc: String) throws -> Bundle {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), "\(loc).lproj 없음")
        return try XCTUnwrap(Bundle(path: path))
    }

    func testT1_everyNewKeyExistsOnceInEveryLocale() throws {
        var problems: [String] = []
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let b = try bundle(loc)
            for key in Self.newKeys + ["diver_card.photos_local_note"] {
                let count = strings.components(separatedBy: "\n\"\(key)\" =").count - 1
                if count != 1 { problems.append("\(loc)/\(key) ×\(count)") }
                let value = b.localizedString(forKey: key, value: "\u{0}", table: nil)
                if value == "\u{0}" || value == key || value.isEmpty { problems.append("\(loc)/\(key) 비어 있음") }
            }
            for key in ["trip.suggestion.extend_format", "trip.suggestion.extend_one_format", "trip.picker.in_trip_format"] {
                let value = b.localizedString(forKey: key, value: "", table: nil)
                if value.components(separatedBy: "%@").count - 1 != 1 { problems.append("\(loc)/\(key) %@ 개수") }
            }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems.prefix(12))")
    }

    /// 오너 결정 §10 — 카드 사진은 기기 백업에 포함된다. 종전 문구의 '백업에 포함되지 않는다'가 한 로케일에도 남으면 안 된다.
    func testT2_photoNoteNoLongerSaysPhotosStayOutOfBackups() throws {
        let oldFragments: [String: String] = [
            "en": "not included in iPhone backups", "ko": "백업에도 포함되지 않으므로",
            "de": "nicht in iPhone-Backups enthalten", "es": "ni se incluyen en las copias",
            "fr": "ne figurent pas dans les sauvegardes", "it": "né incluse nei backup",
            "ja": "バックアップにも含まれない", "nl": "zitten niet in iPhone-reservekopieën",
            "pl": "nie trafiają do kopii zapasowych", "pt-BR": "nem entram nos backups",
            "ru": "не попадают в резервные копии", "tr": "yedeklerine dahil edilmez",
            "zh-Hans": "也不会包含在 iPhone 备份中", "zh-Hant": "也不會包含在 iPhone 備份中",
        ]
        XCTAssertEqual(Set(oldFragments.keys), Set(Self.locales))
        for loc in Self.locales {
            let value = try bundle(loc).localizedString(forKey: "diver_card.photos_local_note", value: "", table: nil)
            XCTAssertFalse(value.contains(oldFragments[loc]!), "\(loc): 사진 안내가 아직 '백업에 포함되지 않는다'고 말한다")
            XCTAssertTrue(value.contains("iPhone"), "\(loc): \(value)")
        }
    }

    func testT3_singularSuggestionStringsDifferFromThePluralOnes() throws {
        var problems: [String] = []
        for loc in Self.locales {
            let b = try bundle(loc)
            for (one, many) in [("trip.suggestion.question_one", "trip.suggestion.question"),
                                ("trip.suggestion.extend_one_format", "trip.suggestion.extend_format")] {
                let a = b.localizedString(forKey: one, value: "", table: nil)
                let z = b.localizedString(forKey: many, value: "", table: nil)
                if a.isEmpty || a == z { problems.append("\(loc)/\(one)") }
            }
        }
        XCTAssertTrue(problems.isEmpty, "단수 문구가 복수 문구와 같다: \(problems)")
        let en = try bundle("en")
        XCTAssertFalse(en.localizedString(forKey: "trip.suggestion.extend_one_format", value: "", table: nil).contains("these"))
        XCTAssertFalse(try bundle("ko").localizedString(forKey: "trip.suggestion.extend_one_format", value: "", table: nil).contains("들을"))
    }
}
