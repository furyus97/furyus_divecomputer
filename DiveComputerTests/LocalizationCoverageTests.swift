//
//  LocalizationCoverageTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 사용자가 읽는 문자열이 14개 로케일 전부에 있어야 한다.
//
//  감사가 확정한 하드코딩·복수형 결함들을 함께 고정한다:
//   L1  App Intents / Siri / 바로가기 — LocalizedStringResource·IntentDescription은 **리터럴 자체를
//       키로** 메인 번들에서 찾는다. 그 키가 .strings에 없어 14개 로케일 전부 영어로 노출됐다.
//   L2  Siri 호출 구문 — 한국어 구문이 코드의 기본 배열에 직접 섞여 있었고 나머지 12개 로케일은
//       영어만 남았다. AppShortcuts.strings로 분리한다(모든 구문에 ${applicationName} 필수).
//   L3  "%d days left"에 복수형 처리가 없어 14개 로케일 전부 "1 days left"가 나왔다.
//   L4  1일권(비갱신)을 "자동 갱신"으로 표시 — 앱 자신의 약관과 모순.
//

import XCTest
@testable import DiveComputer

final class LocalizationCoverageTests: XCTestCase {

    private let locales = ["en","ko","ja","de","es","fr","it","nl","pl","pt-BR","ru","tr","zh-Hans","zh-Hant"]

    private func bundle(_ loc: String) -> Bundle? {
        guard let path = Bundle(for: type(of: self)).path(forResource: loc, ofType: "lproj")
                ?? Bundle.main.path(forResource: loc, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    /// L1. App Intents가 쓰는 리터럴 키가 모든 로케일에 있어야 한다.
    func testL1_appIntentStringsExistInEveryLocale() throws {
        let keys = [
            "Start Dive Computer",
            "Opens the DiveCore app. Start the actual dive on your watch.",
            "How to End a Dive",
            "Quick Start Dive",
            "Start Dive",
            "Scuba Diving",
            "Dive Mode",
        ]
        var missing: [String] = []
        for loc in locales {
            guard let b = bundle(loc) else { missing.append("\(loc): lproj 없음"); continue }
            for k in keys where b.localizedString(forKey: k, value: "\u{0}", table: nil) == "\u{0}" {
                missing.append("\(loc)/\(k)")
            }
        }
        XCTAssertTrue(missing.isEmpty,
            "App Intents 문자열이 없는 로케일이 있다 — Siri·바로가기·설정에서 영어로 노출된다: \(missing.prefix(8))")
    }

    /// L2. Siri 호출 구문이 AppShortcuts.strings로 분리됐고, 토큰 규칙을 지켜야 한다.
    func testL2_siriPhrasesAreLocalizedAndKeepTheToken() throws {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var problems: [String] = []
        for loc in locales {
            let p = repoRoot.appendingPathComponent("DiveComputer/\(loc).lproj/AppShortcuts.strings")
            guard let text = try? String(contentsOf: p, encoding: .utf8) else {
                problems.append("\(loc): AppShortcuts.strings 없음"); continue
            }
            // 값(오른쪽)에 ${applicationName}이 없으면 Apple이 그 구문을 버린다.
            for line in text.components(separatedBy: "\n") where line.contains("\" = \"") {
                guard let rhs = line.components(separatedBy: "\" = \"").last else { continue }
                if !rhs.contains("${applicationName}") { problems.append("\(loc): \(line.prefix(50))") }
            }
        }
        XCTAssertTrue(problems.isEmpty, "Siri 구문 문제: \(problems.prefix(6))")

        let intent = try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/DiveComputerAppIntent.swift"),
                                encoding: .utf8)
        XCTAssertFalse(intent.contains("스쿠버 다이빙 시작"),
                       "기본 phrases 배열에 특정 언어가 다시 섞였다 — 번역은 AppShortcuts.strings의 몫이다")
    }

    /// L3. 복수형 — 1일은 단수여야 한다(ko/ja/zh는 단복 구분이 없어 같은 문자열이 정상).
    func testL3_dayCountUsesPluralRules() throws {
        var wrong: [String] = []
        for loc in locales {
            guard let b = bundle(loc) else { continue }
            // 복수 규칙(%#@…@)은 locale을 넘겨야 해석된다 — 앱의 localizedFormat과 같은 경로.
            let fmt = b.localizedString(forKey: "subscription.trial_days_left", value: "", table: nil)
            let one = String(format: fmt, locale: Locale(identifier: loc), arguments: [1])
            let many = String(format: fmt, locale: Locale(identifier: loc), arguments: [5])
            if one.isEmpty { wrong.append("\(loc): 키 없음"); continue }
            // 단복 구분이 있는 언어에서 1과 5의 문구가 같으면 복수 규칙이 적용되지 않은 것이다.
            let hasPluralForms = !["ko","ja","zh-Hans","zh-Hant","tr"].contains(loc)
            if hasPluralForms && one.replacingOccurrences(of: "1", with: "#") == many.replacingOccurrences(of: "5", with: "#") {
                wrong.append("\(loc): '\(one)' / '\(many)'")
            }
        }
        XCTAssertTrue(wrong.isEmpty,
            "복수형이 적용되지 않는 로케일이 있다 — \"1 days left\"가 그대로 나온다: \(wrong)")
    }

    /// L4. 1일권은 '자동 갱신'이 아니라 '만료'로 표시해야 한다.
    func testL4_dayPassIsNotDescribedAsAutoRenewing() throws {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/SubscriptionView.swift"),
                              encoding: .utf8)
        XCTAssertTrue(view.contains("subscriptionManager.activePlan == .dayPass"),
                      "1일권을 자동갱신 구독과 구분하지 않는다 — 앱 자신의 약관과 모순되는 문구가 나온다")
        XCTAssertTrue(view.contains("formattedDateTime(exp)"),
                      "24시간 상품인데 만료 '시각'을 표시하지 않는다")
        for loc in locales {
            guard let b = bundle(loc) else { continue }
            let s = b.localizedString(forKey: "subscription.status_daypass_desc", value: "\u{0}", table: nil)
            XCTAssertNotEqual(s, "\u{0}", "\(loc)에 1일권 만료 문구가 없다")
        }
    }
}
