//
//  UnitDisplayAuditTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 오너 요청 "m와 ft가 표기뿐 아니라 실제로도 변환되는지 점검") — 아이폰 전수 조사에서 나온 3건.
//
//  조사 결론: 미터 숫자에 피트 라벨이 붙은 곳, 이중 변환된 곳은 **없었다**(투데이·로그북·상세·차트 축·공유 카드·플래너·
//  설정 스테퍼·워치 미리보기·Live Activity까지 호출 경로를 끝까지 읽어 확인). 남은 것은 표기 규약 1건과, 코드 검색으로는
//  보이지 않는 **번역 문자열 속에 글자로 박힌 m/min** 2건이다.
//   1. 투데이 통계 카드: 피트가 소수 1자리("60.7 ft") — 같은 화면의 히어로("61 ft")와 어긋났다. 값의 변환은 맞았다.
//   2. AI 리포트 권장 문구 "…below 9m/min" — 14개 언어 전부 글자로 박혀 있었다.
//   3. 점수 산정 안내 "Good ascent rate (7-11m/min)" — 같은 문제.
//  변환 계층 자체의 수치 계약은 UnitConversionLayerTests가 갖고 있다. 여기는 위 3건과 새 포맷터만 고정한다.
//

import XCTest
@testable import DiveComputer

final class UnitDisplayAuditTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func value(_ key: String, locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") }, "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    // MARK: - 상승 속도 포맷터

    func testAscentRateFollowsTheDepthUnit() {
        XCTAssertEqual(UnitConversion.formatAscentRate(9, unit: .meters), "9 m/min")
        XCTAssertEqual(UnitConversion.formatAscentRate(9, unit: .feet), "30 ft/min", "9 m/min = 29.5 ft/min")
        XCTAssertEqual(UnitConversion.formatAscentRate(18, unit: .feet), "59 ft/min")
        XCTAssertEqual(UnitConversion.formatAscentRateRange(7, 11, unit: .meters), "7–11 m/min")
        XCTAssertEqual(UnitConversion.formatAscentRateRange(7, 11, unit: .feet), "23–36 ft/min", "7 → 22.97, 11 → 36.09")
    }

    /// 문구의 구간과 채점 규칙의 구간은 같은 상수다 — 한쪽만 바뀌면 안내와 실제 채점이 어긋난다.
    func testMethodologyTextAndScoringShareTheSameRange() throws {
        XCTAssertEqual(DiveReport.goodAscentRangeMpm, 7...11)
        XCTAssertEqual(DiveReport.recommendedMaxAscentMpm, 9)
        let analytics = compact(try source("DiveComputer/DiveAnalytics.swift"))
        XCTAssertTrue(analytics.contains("if avgAscent >= DiveReport.goodAscentRangeMpm.lowerBound && avgAscent <= DiveReport.goodAscentRangeMpm.upperBound {"),
                      "채점 규칙이 상수가 아니라 리터럴을 쓴다")
        XCTAssertFalse(analytics.contains("avgAscent >= 7 && avgAscent <= 11"))
    }

    // MARK: - 14개 언어: 글자로 박힌 속도 단위가 없다

    func testNoLocaleHardCodesTheAscentRate() throws {
        let literals = ["m/min", "м/мин", "m/分", "米/分", "m/dk", "9m", "9 m", "7-11"]
        for loc in Self.locales {
            for key in ["analysis.rec.rapid_ascent", "methodology.bonus.good_ascent"] {
                let v = try value(key, locale: loc)
                XCTAssertEqual(v.components(separatedBy: "%@").count - 1, 1, "\(loc) \(key): %@가 하나여야 한다 — \(v)")
                XCTAssertEqual(v.filter { $0 == "%" }.count, 1, "\(loc) \(key): 다른 지정자가 섞였다 — \(v)")
                for lit in literals { XCTAssertFalse(v.contains(lit), "\(loc) \(key): '\(lit)'이 글자로 남아 있다 — \(v)") }
            }
        }
        // 조립 결과(영어)
        let rec = String(format: try value("analysis.rec.rapid_ascent", locale: "en"), UnitConversion.formatAscentRate(9, unit: .feet))
        XCTAssertEqual(rec, "Practice maintaining an ascent rate below 30 ft/min.")
        let rule = String(format: try value("methodology.bonus.good_ascent", locale: "en"), UnitConversion.formatAscentRateRange(7, 11, unit: .meters))
        XCTAssertEqual(rule, "Good ascent rate (7–11 m/min): +5 pts")
    }

    /// 호출부가 %@를 채운다 — 채우지 않으면 화면에 '%@'가 그대로 나간다. 권장 문구는 영속본과 표시본 두 곳이다.
    func testCallSitesFormatTheStrings() throws {
        let analytics = compact(try source("DiveComputer/DiveAnalytics.swift"))
        XCTAssertFalse(analytics.contains("recs.append(\"analysis.rec.rapid_ascent\".localized)"), "%@를 채우지 않는 호출이 남아 있다")
        XCTAssertEqual(analytics.components(separatedBy: "recs.append(String(format: \"analysis.rec.rapid_ascent\".localized, UnitConversion.formatAscentRate(DiveReport.recommendedMaxAscentMpm, unit: AppSettings.persistedDepthUnit)))").count - 1, 2)
        let view = compact(try source("DiveComputer/DiveReportView.swift"))
        XCTAssertTrue(view.contains("String(format: \"methodology.bonus.good_ascent\".localized, UnitConversion.formatAscentRateRange(range.lowerBound, range.upperBound, unit: AppSettings.persistedDepthUnit))"))
        // 보너스 규칙 루프는 **완성된 문장**을 그린다(감점 규칙 루프는 %@가 없는 키라 NSLocalizedString 그대로가 맞다).
        XCTAssertTrue(view.contains("ForEach(bonusRules, id: \\.self) { text in"), "보너스 규칙 루프가 키를 돌고 있다 — '%@'가 화면에 그대로 나간다")
        let loop = try XCTUnwrap(view.range(of: "ForEach(bonusRules, id: \\.self) { text in"))
        let after = String(view[loop.upperBound...].prefix(400))
        XCTAssertTrue(after.contains("Text(text)"), "보너스 규칙이 완성된 문장을 그리지 않는다")
        XCTAssertFalse(after.prefix(300).contains("NSLocalizedString(key"), "보너스 규칙을 키로 다시 현지화한다 — %@가 채워지지 않는다")
    }

    /// 단위 선택란 바로 아래의 HealthKit 설명 — "6 m"가 글자로 남아 있으면 피트를 고른 직후에도 미터가 보인다.
    func testTheHealthKitNoteOnTheUnitsScreenFollowsTheDepthUnit() throws {
        for loc in Self.locales {
            let v = try value("general.healthkit_desc", locale: loc)
            XCTAssertEqual(v.components(separatedBy: "%@").count - 1, 1, "\(loc): %@가 하나여야 한다 — \(v)")
            XCTAssertEqual(v.filter { $0 == "%" }.count, 1, "\(loc): 다른 지정자가 섞였다 — \(v)")
            for lit in ["6 m", "6m", "6 м", "6 米"] { XCTAssertFalse(v.contains(lit), "\(loc): '\(lit)'이 글자로 남아 있다") }
        }
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains("desc: String(format: \"general.healthkit_desc\".localized, UnitConversion.formatDepth(6.0, unit: vm.settings.depthUnit, fractionDigits: 0)),"))
        XCTAssertFalse(settings.contains("desc: \"general.healthkit_desc\".localized,"), "%@를 채우지 않는 호출")
        let en = String(format: try value("general.healthkit_desc", locale: "en"), UnitConversion.formatDepth(6.0, unit: .feet, fractionDigits: 0))
        XCTAssertTrue(en.contains("(depth beyond 20 ft)"), en)
    }

    // MARK: - 투데이 통계 카드: 피트는 정수

    func testTodayMaxDepthGoesThroughFormatDepth() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertTrue(today.contains("return UnitConversion.formatDepth(scubaMax, unit: viewModel.settings.depthUnit, withSymbol: false)"),
                      "투데이 최대 수심이 formatDepth를 거치지 않는다 — 피트가 '60.7 ft'로 찍힌다")
        XCTAssertFalse(today.contains("scubaMax * 3.28084"), "미리 환산한 값을 decimal로 찍는 옛 경로")
        XCTAssertFalse(today.contains("UnitConversion.decimal(displayMaxDepth)"))
        // 규약 자체: 18.5 m → '61'(숫자 2개), 미터는 '18.5'(숫자 3개) — 로케일 구분자와 무관하게 숫자만 센다.
        XCTAssertEqual(UnitConversion.formatDepth(18.5, unit: .feet, withSymbol: false).filter(\.isNumber), "61")
        XCTAssertEqual(UnitConversion.formatDepth(18.5, unit: .meters, withSymbol: false).filter(\.isNumber), "185")
    }
}
