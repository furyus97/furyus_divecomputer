//
//  WatchUnitConversionTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 오너 요청 "m와 ft가 표기뿐 아니라 실제로도 변환되는지 점검") — 워치 쪽 단위 변환의 **수치** 계약.
//
//  아이폰에는 UnitConversionLayerTests가 있지만 워치에는 수치 테스트가 없었다. 워치의 UnitConversion은 아이폰과
//  **별도 사본**이고(decimal 구현부터 다르다), 다이버가 수중에서 읽는 숫자는 워치가 만든다. 그래서 여기서 직접 고정한다:
//   · 알려진 값 쌍(수심·온도·상승 속도) — 계수 한 자리가 틀리면 여기서 먼저 깨진다.
//   · 설정 스테퍼의 되쓰기(피트 → 미터 저장 → 다시 피트) — 100 ft를 고른 사용자에게 다음에 99나 101이 보이면 안 된다.
//   · 표기 규칙: 피트는 정수, 미터는 소수 1자리. 기호는 설정을 따른다.
//  화면별 배선(값이 변환 함수를 실제로 거치는지)은 피트·화씨 설정의 시뮬레이터 캡처로 확인했다 — 테크니컬 5페이지 ·
//  미니멀 · 안전정지 · 감압 · 프리다이빙 계기 · 설정 · 로그북. 이 파일은 그 밑의 산수를 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class WatchUnitConversionTests: XCTestCase {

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

    // MARK: - 알려진 값

    /// 1 ft = 0.3048 m는 정의다. 다이빙에서 흔한 수심들 — 안전정지 5 m, 18 m, 30 m, 레크리에이션 한계 40 m.
    func testDepthInFeetMatchesTheDefinition() {
        let pairs: [(Double, Double)] = [(0, 0), (5, 16.404), (10, 32.808), (18, 59.055), (30, 98.425), (40, 131.234)]
        for (m, ft) in pairs {
            XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: m), ft, accuracy: 0.01, "\(m) m")
            XCTAssertEqual(UnitConversion.depthValue(m, unit: .feet), ft, accuracy: 0.01, "\(m) m")
            XCTAssertEqual(UnitConversion.depthValue(m, unit: .meters), m, accuracy: 1e-12, "미터는 항등 — 이중 변환 금지")
        }
        XCTAssertEqual(UnitConversion.depthInMeters(fromFeet: 100), 30.48, accuracy: 1e-9)
    }

    func testTemperatureMatchesTheDefinition() {
        let pairs: [(Double, Double)] = [(-2, 28.4), (0, 32), (10, 50), (21, 69.8), (24, 75.2), (30, 86), (100, 212)]
        for (c, f) in pairs {
            XCTAssertEqual(UnitConversion.celsiusToFahrenheit(c), f, accuracy: 1e-9, "\(c) °C")
            XCTAssertEqual(UnitConversion.fahrenheitToCelsius(f), c, accuracy: 1e-9, "\(f) °F")
        }
    }

    /// 상승 속도 알람 밴드 9 / 12 / 15 m/min은 피트 사용자에게 30 / 39 / 49 ft/min으로 보인다.
    /// 색·알람 임계는 m/min 원시값으로 판정하고(단위 설정과 무관), 표시만 변환한다.
    func testAscentRateBandsInFeetPerMinute() {
        XCTAssertEqual(UnitConversion.metersPerMinToFeetPerMin, UnitConversion.metersToFeet, accuracy: 1e-12)
        // 임계 자체는 m/min 상수다 — 누가 피트 값으로 바꿔 넣으면 여기서 깨진다.
        XCTAssertEqual(DiveThresholds.ascentAlarmCautionMpm, 9.0)
        XCTAssertEqual(DiveThresholds.ascentAlarmWarningMpm, 12.0)
        XCTAssertEqual(DiveThresholds.ascentAlarmCriticalMpm, 15.0)
        let shown = [DiveThresholds.ascentAlarmCautionMpm, DiveThresholds.ascentAlarmWarningMpm, DiveThresholds.ascentAlarmCriticalMpm]
            .map { Int(($0 * UnitConversion.metersPerMinToFeetPerMin).rounded()) }
        XCTAssertEqual(shown, [30, 39, 49])
    }

    /// 화면의 상승 속도 환산은 UnitConversion과 같은 계수를 쓴다(ScubaMainScreenV2.ascentInDisplayUnit의 리터럴).
    func testTheScreenUsesTheSameFeetFactorForAscentRate() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(s.contains("unitSettings.depthUnit == .feet ? mpm * 3.28084 : mpm"), "상승 속도 환산식이 바뀌었다 — 계수를 확인할 것")
        XCTAssertEqual(UnitConversion.metersToFeet, 3.28084, accuracy: 1e-12)
    }

    // MARK: - 되쓰기(스테퍼): 고른 값이 그대로 돌아온다

    /// 피트 사용자가 10 ft 단위로 고른 목표 수심은 미터로 저장됐다가 다시 피트로 그려질 때 **같은 정수**여야 한다.
    func testRoundFeetValuesSurviveTheMetricRoundTrip() {
        for ft in stride(from: 10.0, through: 200.0, by: 10.0) {
            let stored = UnitConversion.depthInMeters(fromFeet: ft)
            let shown = UnitConversion.depthInFeet(fromMeters: stored)
            XCTAssertEqual(shown.rounded(), ft, "\(ft) ft → \(stored) m → \(shown) ft")
            XCTAssertEqual(shown, ft, accuracy: 0.001, "두 상수(3.28084 × 0.3048)의 오차가 표시 반올림을 넘었다")
        }
        for f in stride(from: 32.0, through: 95.0, by: 1.0) {
            let shown = UnitConversion.celsiusToFahrenheit(UnitConversion.fahrenheitToCelsius(f))
            XCTAssertEqual(shown.rounded(), f, "\(f) °F")
        }
    }

    // MARK: - 표기 규칙

    /// 피트는 정수, 미터는 소수 1자리 — 숫자만 세서 로케일 구분자(18,5 / 18.5)와 무관하게 검사한다.
    func testFeetAreWholeNumbersAndMetresCarryOneDecimal() {
        func digits(_ s: String) -> Int { s.filter(\.isNumber).count }
        let ft = UnitConversion.formatDepth(18.5, unit: .feet)
        XCTAssertTrue(ft.hasSuffix("ft"), ft)
        XCTAssertEqual(digits(ft), 2, "18.5 m = 60.7 ft → '61 ft'여야 한다: \(ft)")
        XCTAssertTrue(ft.hasPrefix("61"), ft)
        let m = UnitConversion.formatDepth(18.5, unit: .meters)
        XCTAssertTrue(m.hasSuffix("m"), m)
        XCTAssertEqual(digits(m), 3, "'18.5 m' — 소수 1자리: \(m)")
        XCTAssertEqual(UnitConversion.formatDepth(nil, unit: .feet), "--")
        // 요청한 자릿수가 있어도 피트는 정수다(호출부가 fractionDigits: 1을 넘겨도 '60.7 ft'가 되지 않는다).
        XCTAssertEqual(digits(UnitConversion.formatDepth(18.5, unit: .feet, fractionDigits: 1)), 2)

        let f = UnitConversion.formatTemp(21, unit: .fahrenheit, fractionDigits: 0)
        XCTAssertTrue(f.hasPrefix("70") && f.hasSuffix(TemperatureUnit.fahrenheit.symbol), f)
        let c = UnitConversion.formatTemp(21, unit: .celsius, fractionDigits: 0)
        XCTAssertTrue(c.hasPrefix("21") && c.hasSuffix(TemperatureUnit.celsius.symbol), c)
        XCTAssertNotEqual(TemperatureUnit.fahrenheit.symbol, TemperatureUnit.celsius.symbol)
        XCTAssertNotEqual(DepthUnit.feet.symbol, DepthUnit.meters.symbol)
    }

    // MARK: - 배선 (소스): 수중에서 가장 큰 숫자와, 이번에 고친 한 곳

    /// 히어로 수심 문자열은 설정이 피트면 변환한 **정수**다 — 예전에 m 숫자가 ft 기호와 함께 찍힌 안전 결함이 있던 자리.
    func testTheLiveDepthStringConvertsBeforeFormatting() throws {
        let s = compact(try source("watch Watch App/PresentationThrottle.swift"))
        XCTAssertTrue(s.contains("if WatchSettingsManager.shared.settings.depthUnit == .feet { return UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: depth), fractionDigits: 0)"),
                      "실시간 수심이 피트 설정에서 변환되지 않거나 정수가 아니다")
        XCTAssertTrue(s.contains("return UnitConversion.decimal(depth, fractionDigits: 1) }"))
    }

    // MARK: - 문자열에 글자로 박힌 미터 값 (전수 조사에서 나온 4곳, 5개 키)

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func value(_ key: String, locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") }, "\(locale): \(key) 없음")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    func testDepthTokensFollowTheUnit() {
        XCTAssertEqual(AlarmDepthText.token(meters: 5, unit: .meters), "5M")
        XCTAssertEqual(AlarmDepthText.token(meters: 5, unit: .feet), "16FT")
        XCTAssertEqual(AlarmDepthText.token(meters: 40, unit: .meters), "40M")
        XCTAssertEqual(AlarmDepthText.token(meters: 40, unit: .feet), "131FT")
        XCTAssertTrue(AlarmDepthText.phrase(meters: 6, unit: .feet).hasPrefix("20"))
        XCTAssertTrue(AlarmDepthText.phrase(meters: 6, unit: .feet).hasSuffix("ft"))
        XCTAssertTrue(AlarmDepthText.phrase(meters: 1.2, unit: .feet, metricFractionDigits: 1).hasPrefix("4"))
        XCTAssertEqual(AlarmDepthText.phrase(meters: 1.2, unit: .meters, metricFractionDigits: 1).filter(\.isNumber), "12")
        XCTAssertEqual(DiveThresholds.safetyStopNominalDepth, 5.0)
        XCTAssertEqual(DiveThresholds.diveEntryDepth, 1.2)
    }

    /// 수심 한계 알람만 값을 받는다 — 다른 문구에 String(format:)을 돌리면 문구 속 `%`가 지정자로 읽힌다.
    func testOnlyTheDepthLimitMessageIsResolved() {
        XCTAssertEqual(AlarmDepthText.resolve("NEAR %@ GAUGE LIMIT", type: .depthLimit, unit: .feet), "NEAR 131FT GAUGE LIMIT")
        XCTAssertEqual(AlarmDepthText.resolve("NEAR %@ GAUGE LIMIT", type: .depthLimit, unit: .meters), "NEAR 40M GAUGE LIMIT")
        XCTAssertEqual(AlarmDepthText.resolve("BATTERY 20% — %@", type: .sensor, unit: .feet), "BATTERY 20% — %@", "다른 알람 문구는 건드리지 않는다")
        XCTAssertEqual(AlarmDepthText.resolve("수심계 한계 — 상승", type: .depthLimit, unit: .feet), "수심계 한계 — 상승", "ko처럼 값이 없는 문구는 그대로")
    }

    /// 14개 언어: 다섯 키 어디에도 미터 값이 글자로 남아 있지 않고, 지정자 수가 호출부와 맞는다.
    func testNoLocaleHardCodesAMetricDepthInTheseStrings() throws {
        let expectedAt: [String: Int] = ["alarm.safety_stop_return_fmt": 1, "alarm.depth_sensor_limit_near": 1,
                                         "alarm.depth_sensor_limit": 1, "toast.healthkit_required_scuba": 1,
                                         "onboarding.howto.start_desc": 1]
        let literals = ["5M", "5М", "5米", "40M", "40М", "40米", "6 m", "6m", "6 м", "6 米", "1.2", "1,2"]
        for loc in Self.locales {
            for (key, count) in expectedAt {
                let v = try value(key, locale: loc)
                let at = v.components(separatedBy: "%@").count - 1
                if loc == "ko" && key == "alarm.depth_sensor_limit" {
                    XCTAssertEqual(at, 0, "ko는 이 문구에 값이 없다(원문 그대로)")
                } else {
                    XCTAssertEqual(at, count, "\(loc) \(key): %@ \(at)개 — \(v)")
                }
                for lit in literals { XCTAssertFalse(v.contains(lit), "\(loc) \(key): 미터 값 '\(lit)'이 글자로 남아 있다 — \(v)") }
            }
            // 복귀 배너: 수심(%@)이 시간(%d:%02d)보다 앞 — 호출부의 인자 순서(token, min, sec)와 같아야 한다.
            let ret = try value("alarm.safety_stop_return_fmt", locale: loc)
            let a = try XCTUnwrap(ret.range(of: "%@")), d = try XCTUnwrap(ret.range(of: "%d:%02d"), "\(loc): 시간 지정자 없음 — \(ret)")
            XCTAssertTrue(a.lowerBound < d.lowerBound, "\(loc): 인자 순서가 호출부와 다르다 — \(ret)")
            XCTAssertEqual(String(format: ret, "16FT", 2, 10).contains("16FT"), true)
            XCTAssertTrue(String(format: ret, "16FT", 2, 10).contains("2:10"), "\(loc): \(String(format: ret, "16FT", 2, 10))")
        }
        XCTAssertEqual(String(format: try value("alarm.safety_stop_return_fmt", locale: "en"), "16FT", 2, 10), "RETURN TO 16FT 2:10")
    }

    /// 배선: 엔진은 활성화 시점에 값을 채우고(규칙은 앱이 뜰 때 한 번 만들어지는 상수다), 토스트·온보딩은 %@를 채워 부른다.
    func testCallSitesFillTheDepthInTheUsersUnit() throws {
        let engine = compact(try source("watch Watch App/AlarmEngine.swift"))
        // 복귀 수심은 그 정지의 표시 수심이다 — 보통 정지는 5 m(safetyStopNominalDepth), 감압 정지에서 이어진 정지는 3 m.
        //   단위는 여전히 설정에서 온다(문자열에 '5M'를 박지 않는다).
        XCTAssertTrue(engine.contains("msg = String(format: \"alarm.safety_stop_return_fmt\".localized, AlarmDepthText.token(meters: safetyStop.nominalDepth, unit: WatchSettingsManager.shared.settings.depthUnit), min, sec)"))
        XCTAssertEqual(SafetyStopState().nominalDepth, DiveThresholds.safetyStopNominalDepth,
                       "보통 안전정지의 표시 수심이 5 m(safetyStopNominalDepth)가 아니다")
        XCTAssertTrue(engine.contains("message: AlarmDepthText.resolve(rule.message, type: rule.type, unit: WatchSettingsManager.shared.settings.depthUnit),"),
                      "수심 한계 문구가 활성화 시점에 채워지지 않는다 — %@가 그대로 화면에 나간다")
        XCTAssertFalse(engine.contains("message: rule.message,"))
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertFalse(view.contains("showBlockToast(\"toast.healthkit_required_scuba\".localized)"), "%@가 채워지지 않은 토스트 호출이 남아 있다")
        XCTAssertEqual(view.components(separatedBy: "showBlockToast(healthKitRequiredScubaToast)").count - 1, 4)
        let onboarding = compact(try source("watch Watch App/WatchOnboardingView.swift"))
        XCTAssertTrue(onboarding.contains("String(format: \"onboarding.howto.start_desc\".localized, AlarmDepthText.phrase(meters: DiveThresholds.diveEntryDepth,"))
    }

    /// 프리다이빙 컨트롤 페이지: 값 변환은 원래 맞았고, 피트에 소수 1자리가 붙던 것만 고쳤다(`98.4ft` → `98ft`).
    func testTheFreediveControlPagePrintsWholeFeet() throws {
        let s = compact(try source("watch Watch App/FreediveMainScreen.swift"))
        XCTAssertTrue(s.contains("let value = depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: meters) : meters"))
        XCTAssertTrue(s.contains("return UnitConversion.decimal(value, fractionDigits: depthUnit == .feet ? 0 : 1)"),
                      "컨트롤 페이지의 피트 수심이 다시 소수 1자리다 — 계기 페이지의 정수 표기와 어긋난다")
    }
}
