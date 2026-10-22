//
//  CnsStringsTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — CNS·산소 문구(워치 + 아이폰, 14개 로케일).
//
//  고정하는 것:
//   · 'ASCEND'(과 각 로케일의 '상승하라' 계열 동사)가 CNS·ppO₂ 문구 어디에도 없다 — 감압 의무 중 정지를 무시하고 올라가라는
//     뜻으로 읽힐 수 있다. 1차 문구는 'CNS 100%'(모든 로케일 같은 다이브 코드), 2차는 로케일별 'REDUCE PPO₂ WHEN SAFE'.
//   · 80 %는 '사전 경고'로 말한다(1차 'CNS 80%').
//   · 새 키는 14개 로케일 모두에 한 번씩, 영어 그대로가 아니다. 폭은 CnsAlarmTests(클래식 배너)·Audit21W1(종료 확인창)이 잰다.
//

import XCTest
@testable import watch_Watch_App

final class CnsStringsTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func table(_ target: String, _ locale: String) throws -> [(key: String, value: String)] {
        let url = repoRoot().appendingPathComponent("\(target)/\(locale).lproj/Localizable.strings")
        let text = try String(contentsOf: url, encoding: .utf8)
        var out: [(String, String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\""), let mid = line.range(of: "\" = \""),
                  let end = line.range(of: "\";", options: .backwards), mid.upperBound <= end.lowerBound else { continue }
            out.append((String(line[line.index(after: line.startIndex)..<mid.lowerBound]), String(line[mid.upperBound..<end.lowerBound])))
        }
        return out
    }

    private func value(_ target: String, _ key: String, _ locale: String) throws -> String {
        let hits = try table(target, locale).filter { $0.key == key }
        XCTAssertEqual(hits.count, 1, "\(target) \(locale): \(key)가 \(hits.count)번 있다")
        return hits.first?.value ?? ""
    }

    /// 로케일별 '상승하라' 계열 — 종전 alarm.cns_critical / alarm.ppo2_danger가 쓰던 말들이다.
    private let ascendWords: [String: [String]] = [
        "en": ["ASCEND"], "ko": ["상승"], "ja": ["浮上"], "zh-Hans": ["上升"], "zh-Hant": ["上升"],
        "de": ["AUFTAUCHEN", "AUFSTEIGEN"], "es": ["ASCIENDE", "ASCENDER", "SUBE"], "fr": ["REMONTEZ", "REMONTER"],
        "it": ["RISALI", "RISALIRE"], "nl": ["STIJG OP", "OPSTIJGEN"], "pl": ["WYNURZ"], "pt-BR": ["SUBA", "SUBIR"],
        "ru": ["ВСПЛЫВ"], "tr": ["ÇIKIN", "YÜKSEL"],
    ]

    func testNoCnsOrPpO2StringTellsTheDiverToAscend() throws {
        for loc in locales {
            let words = ascendWords[loc] ?? []
            for (target, prefixes) in [("watch Watch App", ["alarm.cns", "alarm.ppo2", "a11y.cns", "a11y.o2", "o2."]),
                                       ("DiveComputer", ["alarm.cns", "log.o2."])] {
                for entry in try table(target, loc) where prefixes.contains(where: { entry.key.hasPrefix($0) }) {
                    let upper = entry.value.uppercased()
                    for w in words + ["ASCEND"] {
                        XCTAssertFalse(upper.contains(w.uppercased()),
                                       "\(target) \(loc) \(entry.key) '\(entry.value)': '\(w)' — 정지를 무시하고 올라가라는 뜻으로 읽힌다")
                    }
                }
            }
        }
    }

    func testPrimaryCodesAreTheOwnersAndTheActionIsPresentEverywhere() throws {
        let englishAction = "REDUCE PPO₂ WHEN SAFE"
        for loc in locales {
            let critical = try value("watch Watch App", "alarm.cns_critical", loc)
            XCTAssertTrue(critical.hasPrefix("CNS 100% · "), "\(loc) alarm.cns_critical '\(critical)': 1차 문구가 'CNS 100%'가 아니다")
            let caution = try value("watch Watch App", "alarm.cns_warning", loc)
            XCTAssertTrue(caution.hasPrefix("CNS 80% · "), "\(loc) alarm.cns_warning '\(caution)': 80 %를 사전 경고로 밝히지 않는다")
            let ppo2 = try value("watch Watch App", "alarm.ppo2_danger", loc)
            let high = try value("watch Watch App", "alarm.ppo2_high", loc)
            XCTAssertTrue(ppo2.hasPrefix(high + " · "), "\(loc) alarm.ppo2_danger '\(ppo2)': 1차 문구가 PPO₂ HIGH(\(high))가 아니다")
            // 2차 문구(행동)는 두 치명 문구가 같은 말이다 — 같은 행동을 로케일마다 한 가지로.
            let action = String(critical.dropFirst("CNS 100% · ".count))
            XCTAssertTrue(ppo2.hasSuffix(" · " + action), "\(loc): CNS와 PPO₂ 치명의 행동 문구가 다르다 ('\(action)' / '\(ppo2)')")
            if loc == "en" { XCTAssertEqual(action, englishAction, "오너 결정의 영어 2차 문구") }
            else { XCTAssertNotEqual(action, englishAction, "\(loc): 행동 문구가 영어 그대로다") }
            XCTAssertFalse(critical.contains("%@") || critical.contains("%d"), "형식 지정자가 없는 문구다")
        }
        // 글자 '%'가 든 두 문장은 String(format:)을 거치지 않는다 — 알람 문구 해석은 수심 한계 규칙만 포맷한다.
        for type in [AlarmType.cns, .ppo2] {
            XCTAssertEqual(AlarmDepthText.resolve("CNS 100% · X", type: type, unit: .meters), "CNS 100% · X",
                           "\(type) 알람 문구가 포맷을 거쳐 '%'가 깨진다")
        }
    }

    func testNewWatchKeysExistOnceInEveryLocaleAndAreTranslated() throws {
        let keys = ["a11y.o2_insufficient_data", "a11y.o2_model_range_exceeded", "o2.insufficient_data_explanation"]
        let english = try keys.map { try value("watch Watch App", $0, "en") }
        for loc in locales {
            for (i, key) in keys.enumerated() {
                let v = try value("watch Watch App", key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc) \(key) 비어 있다")
                XCTAssertFalse(v.contains("%"), "\(loc) \(key): 형식 문자열이 아닌 키에 %가 있다")
                if loc != "en" { XCTAssertNotEqual(v, english[i], "\(loc) \(key): 영어 그대로다") }
            }
            XCTAssertTrue(try value("watch Watch App", "o2.insufficient_data_explanation", loc).contains("\u{2014}"),
                          "\(loc): 설명이 화면의 '—' 글자를 가리키지 않는다")
            XCTAssertTrue(try value("watch Watch App", "a11y.o2_model_range_exceeded", loc).contains("1"),
                          "\(loc): 모델 범위(1.6)를 말하지 않는다")
        }
        // 워치 전체에서 키가 중복되지 않는다(새 블록이 기존 키를 덮지 않게).
        for loc in locales {
            let all = try table("watch Watch App", loc).map(\.key)
            XCTAssertEqual(all.count, Set(all).count, "\(loc): 워치 Localizable.strings에 중복 키가 있다")
        }
    }

    func testNewPhoneKeysExistOnceInEveryLocaleAndAreTranslated() throws {
        let keys = ["alarm.cns_caution_alert", "alarm.cns_caution_alert_note", "log.o2.model_range_exceeded"]
        let english = try keys.map { try value("DiveComputer", $0, "en") }
        for loc in locales {
            for (i, key) in keys.enumerated() {
                let v = try value("DiveComputer", key, loc)
                XCTAssertFalse(v.isEmpty)
                if loc != "en" { XCTAssertNotEqual(v, english[i], "\(loc) \(key): 영어 그대로다") }
            }
            let note = try value("DiveComputer", "alarm.cns_caution_alert_note", loc)
            XCTAssertTrue(note.contains("80") && note.contains("100"),
                          "\(loc): 각주가 80 %(끌 수 있음)와 100 %(끌 수 없음)를 둘 다 말하지 않는다")
            XCTAssertTrue(try value("DiveComputer", "log.o2.model_range_exceeded", loc).contains("1"),
                          "\(loc): 1.6 bar를 말하지 않는다")
            let all = try table("DiveComputer", loc).map(\.key)
            XCTAssertEqual(all.count, Set(all).count, "\(loc): 아이폰 Localizable.strings에 중복 키가 있다")
        }
    }
}
