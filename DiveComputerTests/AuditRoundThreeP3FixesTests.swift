//
//  AuditRoundThreeP3FixesTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 3라운드 P3) — 판단이 필요 없는 표기·번역 확정분.
//
//   · 플래너의 표층 휴식은 **설정값**인데 시계 표기(1:00)로 그려져, 바로 위 '40 min' 행과
//     읽는 법이 갈렸다. 1:00이 1분인지 1시간인지 행마다 다르게 읽힌다.
//   · 한국어에만 사진 편집기 슬라이더 두 개와 비교 제목이 영어로 남아 있었다
//     (형제 슬라이더는 전부 한국어이고, 같은 그룹의 '보정 전'/'보정 후'도 번역돼 있다).
//
//  ⚠️ test 메서드에는 인자를 달지 않는다 — XCTest가 발견하지 못해 조용히 실행되지 않는다(CLAUDE.md).
//

import XCTest
@testable import DiveComputer

final class AuditRoundThreeP3FixesTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func localizable(_ locale: String) throws -> String {
        try String(contentsOf: repoRoot()
            .appendingPathComponent("DiveComputer/\(locale).lproj/Localizable.strings"), encoding: .utf8)
    }

    // MARK: - 표층 휴식은 단위를 달고 적는다

    func testSurfaceIntervalIsWrittenWithUnitsNotClockNotation() throws {
        let src = compact(try source("DiveComputer/DivePlannerView.swift"))
        XCTAssertFalse(src.contains("return String(format: \"%d:%02d\", m / 60, m % 60)"),
                       """
                       표층 휴식이 여전히 시계 표기다 — 같은 카드의 '이전 다이빙 시간'은 '40 min'으로 \
                       단위를 달고 있어, 1:00이 1분인지 1시간인지 행마다 다르게 읽힌다.
                       """)
        XCTAssertTrue(src.contains("guard hours > 0 else { return \"\\(minutes) \\(minuteUnit)\" }"),
                      "60분 미만을 '분'만으로 적지 않는다")
        XCTAssertTrue(src.contains("let hourUnit = \"unit.hour_short\".localized"),
                      "시간 단위를 기존 키(unit.hour_short)에서 가져오지 않는다")
        XCTAssertTrue(src.contains("let minuteUnit = \"unit.min\".localized"),
                      "분 단위를 이웃 행과 같은 키(unit.min)에서 가져오지 않는다")
    }

    /// 새로 의존하게 된 단위 키가 14개 로케일에 모두 있어야 한다(없으면 키가 그대로 표시된다).
    func testTheDurationUnitKeysExistInEveryLocale() throws {
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                    "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let s = try localizable(loc)
            XCTAssertTrue(s.contains("\"unit.hour_short\""), "\(loc)에 unit.hour_short가 없다")
            XCTAssertTrue(s.contains("\"unit.min\""), "\(loc)에 unit.min이 없다")
        }
    }

    // MARK: - 한국어에만 남아 있던 영어

    func testKoreanPhotoEditorStringsAreActuallyTranslated() throws {
        let ko = try localizable("ko")
        XCTAssertTrue(ko.contains("\"photo.slider.green\" = \"녹색\";"),
                      "photo.slider.green이 한국어에서 여전히 영어다(형제 슬라이더는 전부 한국어다)")
        XCTAssertTrue(ko.contains("\"photo.slider.blue\" = \"파랑\";"),
                      "photo.slider.blue가 한국어에서 여전히 영어다")
        XCTAssertTrue(ko.contains("\"photo.compare.title\" = \"보정 전 / 후\";"),
                      """
                      비교 제목이 한국어에서 여전히 'Before / After'다 — 같은 그룹의 \
                      photo.compare.before/after는 이미 '보정 전'/'보정 후'로 번역돼 있다.
                      """)
        XCTAssertFalse(ko.contains("\"photo.compare.title\" = \"Before / After\";"), "영어 원문이 남아 있다")
    }
}
