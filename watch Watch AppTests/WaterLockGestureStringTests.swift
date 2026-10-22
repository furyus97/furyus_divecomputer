//
//  WaterLockGestureStringTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-25) — 워터락 해제 제스처 안내는 'Digital Crown 길게 누르기'다.
//
//  Apple 지원 문서 108352: watchOS 9 이상은 "Digital Crown을 '잠금 해제됨'이 표시될 때까지 길게 누르기",
//  watchOS 8 이하만 "Digital Crown 돌리기". 이 앱의 최소 지원은 watchOS 10이므로 '돌리기'를 가르치는
//  문구는 전부 틀렸다 — 따라 하면 다이버가 잠금을 풀 수 없고, 스쿠버 수면 종료(해제 = 종료)와
//  프리다이브 세션 종료(해제 → 확인창)가 둘 다 막힌다. 2026-09-04·09-05 감사가 '길게 누르기는 Siri'라는
//  이유로 '돌리기'로 바꿨는데, 그 말은 워터락이 **꺼져 있을 때만** 맞다(7월 실기기 수정 34bc7142는 길게 누르기).
//
//  고정하는 것:
//    · 바꾼 모든 키 × 14 로케일 — 그 언어의 '돌리기' 동사가 없고 '길게 누르기' 동사가 있다.
//    · 수동 종료 안내가 없는 '화면에서 종료' 컨트롤을 약속하지 않는다(수면 해제 = 종료, 물 밖 2분 자동 종료).
//    · 프리다이브 도크의 크라운 기호가 돌리기 화살표가 아니라 누르기 기호다.
//    · v2.1.1 (2026-09-25) 아이폰 '다이빙 종료 방법' 인텐트(EmergencyEndDiveIntent) 대화 문구 — 종전의
//      '다이브 화면 두 번 탭'은 워터락 중 불가능했다. 리터럴이 곧 .strings 키이므로 소스의 리터럴과
//      14개 로케일 문구를 함께 고정한다.
//
//  .strings는 디스크에서 직접 읽는다. 테스트 메서드는 인자를 받지 않는다 — XCTest는 인자가 있는
//  메서드를 조용히 건너뛴다(CLAUDE.md). #filePath는 private 헬퍼에만 둔다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class WaterLockGestureStringTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 워치 앱에서 해제 제스처를 가르치는 키 — 이번에 전부 '길게 누르기'로 바꿨다.
    private let watchKeys = [
        "freedive.waterlock.end_hint",
        "waterlock.unlock",
        "ready.crown_unlock_hint",
        "recovery.no_sensor_end_hint",
        "onboarding.howto.waterlock_desc",
        "onboarding.howto.manual_end_desc",
        "onboarding.howto.controls_desc",
        "a11y.dive_ended_unlock",
    ]

    /// v2.1.1 (2026-09-25): 아이폰 '다이빙 종료 방법' 인텐트의 대화 문구. App Intents는 리터럴 자체를 키로
    /// 메인 번들에서 찾으므로, 이 문자열은 DiveComputerAppIntent.swift의 리터럴이자 .strings 키다.
    private let endDiveIntentDialogKey =
        "This can’t end an active dive. End it on your Apple Watch: at the surface, press and hold the Digital Crown "
        + "to release Water Lock — that ends the dive. While a decompression obligation is still owed, the dive keeps running."

    /// 아이폰 앱(워치 설정 안내 · 다이빙 종료 방법 인텐트)에서 해제 제스처를 가르치는 키.
    private var iPhoneKeys: [String] { ["watch_setup.callout.body", endDiveIntentDialogKey] }

    /// 로케일별 '돌리기' 동사(소문자). 라틴·키릴 문자는 단어 시작에서만 찾는다('return'의 'turn' 오탐 방지).
    private let turnVerbs: [String: [String]] = [
        "en": ["turn", "rotate", "rotating"],
        "ko": ["돌려", "돌리", "회전"],
        "ja": ["回し", "回す", "回転"],
        "de": ["dreh"],
        "es": ["gira", "girar", "rota"],
        "fr": ["tourn", "pivot"],
        "it": ["ruota", "ruotare", "gira"],
        "nl": ["draai"],
        "pl": ["obróć", "obroc", "przekręć"],
        "pt-BR": ["gire", "girar", "rode"],
        "ru": ["поверн", "вращ", "проверн"],
        "tr": ["çevir", "döndür"],
        "zh-Hans": ["转动", "旋转"],
        "zh-Hant": ["轉動", "旋轉"],
    ]

    /// 로케일별 '길게 누르기' 동사(소문자) — 하나 이상 들어 있어야 한다.
    private let holdVerbs: [String: [String]] = [
        "en": ["hold"],
        "ko": ["길게 누", "길게 눌"],
        "ja": ["長押し"],
        "de": ["halten"],
        "es": ["mantén"],
        "fr": ["maintenez"],
        "it": ["tieni premut"],
        "nl": ["ingedrukt"],
        "pl": ["przytrzymaj"],
        "pt-BR": ["pressionad", "segure"],
        "ru": ["удержива"],
        "tr": ["basılı tut"],
        "zh-Hans": ["按住"],
        "zh-Hant": ["按住"],
    ]

    private let scriptWithoutWordBreaks: Set<String> = ["ja", "ko", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼 (#filePath는 여기에만)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func table(_ appFolder: String, _ locale: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("\(appFolder)/\(locale).lproj/Localizable.strings")
        let dict = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String],
                                 "\(appFolder)/\(locale) Localizable.strings를 읽지 못했다(파싱 실패)")
        return dict
    }

    private func contains(_ text: String, verb: String, locale: String) -> Bool {
        let lower = text.lowercased()
        if scriptWithoutWordBreaks.contains(locale) { return lower.contains(verb) }
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: verb)
        return lower.range(of: pattern, options: .regularExpression) != nil
    }

    private func gestureProblems(appFolder: String, keys: [String]) throws -> [String] {
        var problems: [String] = []
        for loc in locales {
            let strings = try table(appFolder, loc)
            let turns = try XCTUnwrap(turnVerbs[loc]), holds = try XCTUnwrap(holdVerbs[loc])
            for key in keys {
                guard let v = strings[key], !v.isEmpty else {
                    problems.append("[\(loc)] \(key): 값이 없다"); continue
                }
                if let t = turns.first(where: { contains(v, verb: $0, locale: loc) }) {
                    problems.append("[\(loc)] \(key): '돌리기'(\(t))가 남아 있다 — '\(v)'")
                }
                if !holds.contains(where: { contains(v, verb: $0, locale: loc) }) {
                    problems.append("[\(loc)] \(key): '길게 누르기' 동사(\(holds.joined(separator: "/")))가 없다 — '\(v)'")
                }
            }
        }
        return problems
    }

    // MARK: - 문구

    func testWatchUnlockInstructionsSayPressAndHoldInEveryLocale() throws {
        let problems = try gestureProblems(appFolder: "watch Watch App", keys: watchKeys)
        XCTAssertTrue(problems.isEmpty,
                      "watchOS 10에서 워터락은 Digital Crown 길게 누르기로 풀린다 — 돌리기 안내를 따르면 잠금을 풀 수 없다:\n"
                      + problems.joined(separator: "\n"))
    }

    func testIPhoneWatchSetupGuideSaysPressAndHoldInEveryLocale() throws {
        let problems = try gestureProblems(appFolder: "DiveComputer", keys: iPhoneKeys)
        XCTAssertTrue(problems.isEmpty, "아이폰 워치 설정 안내가 틀린 해제 제스처를 가르친다:\n" + problems.joined(separator: "\n"))
    }

    func testIPhoneEndDiveIntentDialogIsTheCheckedKeyAndPromisesNoTap() throws {
        // v2.1.1 (2026-09-25): 인텐트 문구는 코드 리터럴이 곧 키다. 리터럴만 바뀌고 .strings가 그대로면
        // 14개 로케일 전부 영어로 떨어지고, 위의 동사 검사는 이미 쓰이지 않는 키를 검사하며 초록으로 남는다.
        // 그래서 (1) 소스의 IntentDialog 리터럴이 검사 대상 키와 같고 (2) 옛 '두 번 탭' 약속이 소스에도,
        // 어느 로케일의 키로도 남아 있지 않음을 함께 확인한다. 소스 검사는 주석 줄을 뺀 코드에만 한다.
        let raw = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/DiveComputerAppIntent.swift"),
                             encoding: .utf8)
        let code = raw.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertTrue(code.contains("IntentDialog(\"\(endDiveIntentDialogKey)\")"),
                      "EmergencyEndDiveIntent의 대화 리터럴이 검사 대상 키와 다르다 — 리터럴과 14개 로케일 키를 함께 바꿔라")
        XCTAssertFalse(code.lowercased().contains("double-tap"),
                       "인텐트가 다시 '다이브 화면 두 번 탭'을 안내한다 — 워터락 중에는 탭이 먹지 않는다")
        let oldKeyFragment = "surface, or double-tap the dive screen"
        for loc in locales {
            let stale = try table("DiveComputer", loc).keys.filter { $0.contains(oldKeyFragment) }
            XCTAssertTrue(stale.isEmpty, "[\(loc)] 옛 '두 번 탭' 인텐트 키가 남아 있다: \(stale)")
        }
    }

    func testManualEndHintNoLongerPromisesAnOnScreenEndControl() throws {
        // V5 다이브 화면에는 터치 종료 컨트롤이 없다. 수면에서 워터락 해제가 곧 종료이고(ScubaSurfaceEndPolicy),
        // 물 밖 2분이면 스스로 끝난다 — 두 사실을 모든 로케일이 말해야 한다('2' 숫자로 확인).
        var problems: [String] = []
        for loc in locales {
            let v = try XCTUnwrap(try table("watch Watch App", loc)["onboarding.howto.manual_end_desc"], "\(loc) 값 없음")
            if !v.contains("2") { problems.append("[\(loc)] 물 밖 2분 자동 종료가 빠졌다 — '\(v)'") }
            if v.contains("End Dive") { problems.append("[\(loc)] 삭제된 'End Dive' 버튼을 설명한다 — '\(v)'") }
        }
        let en = try XCTUnwrap(try table("watch Watch App", "en")["onboarding.howto.manual_end_desc"])
        XCTAssertFalse(en.lowercased().contains("from the screen"), "없는 화면 종료 컨트롤을 약속한다: '\(en)'")
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
    }

    // MARK: - 기호

    func testFreediveDockDrawsAPressSymbolNotATurnArrow() throws {
        let src = try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/FreediveMainScreen.swift"),
                             encoding: .utf8)
        XCTAssertFalse(src.contains("digitalcrown.arrow.clockwise"),
                       "프리다이브 도크가 크라운 돌리기 화살표를 다시 그린다 — 해제는 길게 누르기다")
        XCTAssertEqual(src.components(separatedBy: "\"digitalcrown.press.fill\"").count - 1, 3,
                       "워터락 도크 종료 안내 · 비-Ultra 첫 줄 · 잠긴 STA/DYN 종료 안내 세 곳 모두 누르기 기호여야 한다")
        // 기호가 있는가 — 없으면 SwiftUI는 빈 칸을 그린다. 이 검사는 **테스트를 돌리는 시뮬레이터의 OS 하나**만
        // 확인한다(watchOS 10 전 범위를 증명하지 않는다). 최소 지원 버전에서도 안전한 근거는 CoreGlyphs의
        // 도입 버전이다: digitalcrown.press.fill은 watchOS 8.0부터 있다. (v2.1.1 2026-09-25: 메시지 정정)
        XCTAssertNotNil(UIImage(systemName: "digitalcrown.press.fill"),
                        "이 시뮬레이터 OS에서 digitalcrown.press.fill 기호를 찾지 못했다 (CoreGlyphs 기준 watchOS 8.0부터 제공)")
    }
}
