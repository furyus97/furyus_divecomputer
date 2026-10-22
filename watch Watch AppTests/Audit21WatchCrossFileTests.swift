//
//  Audit21WatchCrossFileTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — 워치 그룹 병합 뒤 여러 파일에 걸친 후속 작업.
//   1. 멈춘 안전정지 표시(W2)가 DiveMainView에서 엔진 잔여를 받지 못해 동작하지 않았다(리뷰 지적, major).
//   2. 프리다이빙 종료 확인의 'N dives recorded'에 단수형이 없었다('1 dives'), pl은 1·2–4가 틀렸다.
//

import XCTest
@testable import watch_Watch_App

final class Audit21WatchCrossFileTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testBothScreenCallSitesPassTheEngineSafetyStopRemainder() throws {
        let s = try source("watch Watch App/DiveMainView.swift")
        XCTAssertEqual(s.components(separatedBy: "safetyStopEngineRemainingSeconds: safetyStopSeconds,").count - 1, 2,
                       "라이브·AOD 두 호출이 엔진 잔여를 넘겨야 멈춘 정지가 예정값 '5m / 3:00'으로 보이지 않는다")
    }

    private func render(_ key: String, _ loc: String, _ n: Int) throws -> String {
        let host = Bundle(for: DiveViewModel.self)
        let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), "\(loc).lproj 없음")
        let bundle = try XCTUnwrap(Bundle(path: path))
        let format = bundle.localizedString(forKey: key, value: "«missing»", table: nil)
        XCTAssertNotEqual(format, "«missing»", "\(loc): \(key) 없음")
        return String(format: format, locale: Locale(identifier: loc), n)
    }

    func testFreediveEndPromptCountIsPluralized() throws {
        XCTAssertTrue(try render("freedive.end_prompt.detail", "en", 1).hasPrefix("1 dive recorded."))
        XCTAssertTrue(try render("freedive.end_prompt.detail", "en", 3).hasPrefix("3 dives recorded."))
        XCTAssertTrue(try render("freedive.end_prompt.detail", "pl", 1).hasPrefix("Zapisano 1 nurkowanie."))
        XCTAssertTrue(try render("freedive.end_prompt.detail", "pl", 3).hasPrefix("Zapisano 3 nurkowania."))
        XCTAssertTrue(try render("freedive.end_prompt.detail", "pl", 5).hasPrefix("Zapisano 5 nurkowań."))
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            for n in [1, 2, 5, 21] {
                let s = try render("freedive.end_prompt.detail", loc, n)
                XCTAssertTrue(s.contains("\(n)"), "\(loc) \(n): \(s)")
                XCTAssertFalse(s.contains("%") || s.contains("#@"), "\(loc): 풀리지 않은 지정자 — \(s)")
            }
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            XCTAssertFalse(strings.contains("\"freedive.end_prompt.detail\" = "), "\(loc): .strings에도 남아 있다")
        }
        let s = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(s.contains("String(format: \"freedive.end_prompt.detail\".localized, locale: .current, freediveEngine.diveCount)"),
                      "locale이 없으면 %#@…@ 복수 규칙이 풀리지 않는다")
    }
}

/// W4 교차 작업: 지도 화면 제목의 영어 대체값.
final class Audit21WatchMapTitleTests: XCTestCase {
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }
    func testTheMapTitleFallbackIsLocalized() throws {
        let s = try source("watch Watch App/MapThumbnailView.swift")
        XCTAssertFalse(s.contains("?? \"Dive Location\""))
        XCTAssertTrue(s.contains(".navigationTitle(locationName ?? \"map.dive_location\".localized)"))
    }
}

/// W1 리뷰 반영(2026-09-22): 재입수 flush 뒤 경고 재해제 · idle 탈출구 모서리 · 권한 거부 카드 버튼 위치.
final class Audit21W1ReviewFollowUpTests: XCTestCase {
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// flush된 직전 다이브의 finalize가 경고를 다시 켜도, 새 다이브 시작 경로가 그 뒤에 내린다.
    func testAFlushedFinalizeCannotRaiseTheDecoAlertOverANewDive() throws {
        let s = try source("watch Watch App/DiveMainView.swift")
        let flush = try XCTUnwrap(s.range(of: "vm.pendingScubaFinalize?()\n        // v2.1 (2026-09-22, 전체 점검 리뷰)"))
        let after = String(s[flush.upperBound...].prefix(600))
        XCTAssertTrue(after.contains("showDecoViolationAlert = false"), "flush 뒤에 경고를 내리지 않는다 — 새 다이브 계기를 8초 가린다")
    }

    func testTheIdleExitOnlyUsesAFreeCorner() throws {
        XCTAssertTrue(IdleDiveViewExit.cornerIsFree(legacyLayout: false, pageIndex: 0))
        XCTAssertFalse(IdleDiveViewExit.cornerIsFree(legacyLayout: false, pageIndex: 2), "V5 2페이지 'DEPTH m' 라벨 위")
        XCTAssertFalse(IdleDiveViewExit.cornerIsFree(legacyLayout: false, pageIndex: 4), "V5 4페이지 'TANK START' 라벨 위")
        XCTAssertTrue(IdleDiveViewExit.cornerIsFree(legacyLayout: true, pageIndex: 3), "클래식은 헤더 아이콘 자리를 대신한다")
        let s = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(s.contains("&& IdleDiveViewExit.cornerIsFree(legacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout,"))
    }

    func testPermissionOverlayActionsComeBeforeTheLongGuidance() throws {
        let s = try source("watch Watch App/PermissionDeniedOverlay.swift")
        let retry = try XCTUnwrap(s.range(of: "Text(\"permission.denied.retry\".localized)"))
        let close = try XCTUnwrap(s.range(of: "Text(\"common.close\".localized)"))
        let guidance = try XCTUnwrap(s.range(of: "Text(guidanceText)"))
        XCTAssertLessThan(retry.lowerBound, guidance.lowerBound, "재시도가 긴 안내 아래 — 첫 화면 밖이다")
        XCTAssertLessThan(close.lowerBound, guidance.lowerBound, "닫기가 긴 안내 아래 — 첫 화면 밖이다")
    }
}
