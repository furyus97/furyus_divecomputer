//
//  FreediveSafetyGateTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 프리다이브 진입점은 모두 같은 안전 고지를 거쳐야 한다.
//
//  워치에서 프리다이브 모드를 처음 고를 때 얕은수심 블랙아웃 고지(disclaimer.point5_*)를 1회
//  받도록 WatchSettingsView.selectDiveMode가 게이트를 두고 있다. 그런데 설정에서 opt-in으로
//  재생되는 온보딩(WatchOnboardingView.DiveModeStep)의 프리다이브 카드는 그 게이트를 거치지 않고
//  settings.diveMode를 직접 .freedive로 썼다.
//
//  FreediveSafetyNotice는 워치 로컬 UserDefaults 값이고 아이폰 동의가 채워주지 않는다
//  (그 파일 주석에 의도로 명시). 그래서 아이폰 앱을 한 번도 열지 않은 사용자가
//  '설정 → 온보딩 다시 보기 → Freediving' 만으로 "혼자 잠수하지 말 것 / 이 앱은 얕은수심
//  블랙아웃을 감지하지 못한다"를 한 번도 보지 못한 채 프리다이빙 세션을 시작할 수 있었다.
//  고지 버전을 2로 올린 이유가 정확히 그 항목이다.
//

import XCTest
@testable import watch_Watch_App

final class FreediveSafetyGateTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// S1. 온보딩 카드가 diveMode를 직접 쓰지 않고 고지 버전을 먼저 확인해야 한다.
    func testS1_onboardingCardGoesThroughTheSafetyNotice() throws {
        let src = try source("watch Watch App/WatchOnboardingView.swift")
        XCTAssertFalse(src.contains("Button(action: { settingsManager.settings.diveMode = .freedive })"),
                       "온보딩 프리다이브 카드가 안전 고지를 우회해 diveMode를 직접 쓴다")
        XCTAssertTrue(src.contains("FreediveSafetyNotice.acceptedVersion < FreediveSafetyNotice.currentVersion"),
                      "온보딩이 고지 동의 버전을 확인하지 않는다")
        XCTAssertTrue(src.contains("FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)"),
                      "온보딩이 동의를 기록하지 않는다 — 매번 다시 뜨거나, 동의 없이 통과한다")
    }

    /// S2. 두 진입점이 **같은 문구 키**를 써야 한다(서로 다른 문서에 동의를 받으면 안 된다).
    func testS2_bothEntryPointsUseTheSameDisclaimerText() throws {
        let onboarding = try source("watch Watch App/WatchOnboardingView.swift")
        let settings = try source("watch Watch App/WatchSettingsView.swift")
        for key in ["disclaimer.point5_title", "disclaimer.point5_desc", "disclaimer.accept"] {
            XCTAssertTrue(onboarding.contains(key), "온보딩 고지에 \(key)가 없다")
            XCTAssertTrue(settings.contains(key), "설정 고지에 \(key)가 없다")
        }
    }

    /// S3. 설정 쪽 게이트가 그대로 살아 있는지(한쪽만 고치고 다른 쪽이 퇴화하는 것을 막는다).
    func testS3_settingsGateStillIntact() throws {
        let settings = try source("watch Watch App/WatchSettingsView.swift")
        XCTAssertTrue(settings.contains("pendingFreediveModeSelection = true"),
                      "설정의 프리다이브 고지 게이트가 사라졌다")
    }

    /// S4. 워치 고지 버전이 아이폰 상수와 같아야 한다(기존 계약 — 여기서도 함께 지킨다).
    func testS4_noticeVersionMatchesTheAppConfig() throws {
        let notice = try source("watch Watch App/FreediveSafetyNotice.swift")
        let appConfig = try source("DiveComputer/AppConfig.swift")
        func intAfter(_ token: String, in s: String) -> Int? {
            guard let r = s.range(of: token) else { return nil }
            let tail = s[r.upperBound...].prefix(12)
            return Int(tail.trimmingCharacters(in: CharacterSet(charactersIn: " =\n\r")).prefix(3)
                        .trimmingCharacters(in: CharacterSet.decimalDigits.inverted))
        }
        let watchV = intAfter("static let currentVersion =", in: notice)
        let phoneV = intAfter("static let currentSafetyDisclaimerVersion =", in: appConfig)
        XCTAssertNotNil(watchV); XCTAssertNotNil(phoneV)
        XCTAssertEqual(watchV, phoneV,
                       "워치 고지 버전(\(watchV ?? -1))과 아이폰(\(phoneV ?? -1))이 다르다 — "
                       + "두 기기가 서로 다른 문서에 동의를 받는다")
    }
}
