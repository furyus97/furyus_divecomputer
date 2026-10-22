//
//  DisplayColorThemeLegacyDecodeTests.swift
//  watch Watch AppTests
//
//  DisplayColorTheme의 데이터 호환(워치 사본; 아이폰 DiveComputerTests에 같은 테스트가 있다).
//
//  2.2 (오너 결정 2026-09-28 추가 결정 5): 155가 classicDark 하나로 줄였던 열거형을 2.2(154)의 다섯 값으로 되돌렸다.
//   155의 이 파일은 '모든 값이 classicDark로 읽힌다 · allCases == [.classicDark] · 인코드는 항상 "classicDark"'를 고정했다 —
//   그 기대값은 **의도적으로 154의 것으로 되돌렸다**(다섯 값, 아는 값은 제 값으로, 인코드는 제 원시값).
//   155에서 남긴 것은 관대한 디코더 하나다:
//   DisplayColorTheme은 WatchDisplayConfig.colorTheme으로 UserDefaults에 영속되고 WatchConnectivity로 오간다. 모르는 값(미래 빌드)·
//   문자열이 아닌 값이 와도 디코드가 던지면 WatchDisplayConfig → AppSettings 전체가 실패해 GF·ppO₂까지 기본값으로 돌아간다. 그래서:
//   · 아는 다섯 원시값은 제 값으로 읽힌다(154와 같다 — 롤백 경로에서 사용자의 저장값이 그대로다).
//   · 모르는 값·손상된 값·null·키 없음은 던지지 않고 classicDark로 읽힌다 — 다른 필드(GF, 칸, WatchDisplayTheme 선택)는 그대로다.
//   · 새 빌드가 쓰는 값은 제 원시값이고, 154의 합성 열거형이 그대로 읽는다(섞인 페어링에서 구버전이 실패하지 않는다).
//   어떤 팔레트로 그릴지는 저장값이 아니라 DatumClassicGate가 정한다(DatumClassicGateTests).
//

import XCTest
@testable import watch_Watch_App

final class DisplayColorThemeLegacyDecodeTests: XCTestCase {

    /// 2.2(154)의 열거형 그대로 — 합성 디코더(모르는 값이면 던진다). 구버전 앱이 새 빌드의 페이로드를 받는 쪽을 흉내 낸다.
    private enum Build154DisplayColorTheme: String, Codable, CaseIterable {
        case classicDark, oceanBlue, garminStyle, mk3iStyle, highContrast
    }
    private struct Build154Config: Decodable { let colorTheme: Build154DisplayColorTheme }

    private static let knownRawValues = ["classicDark", "oceanBlue", "garminStyle", "mk3iStyle", "highContrast"]

    private func configJSON(colorTheme: String) -> Data {
        """
        {"version":2,"bottomCardFields":["heartRate","maxDepth","gf"],"maxRingField":"waterTemp","theme":"sunset",
         "accentRed":1.0,"accentGreen":0.55,"accentBlue":0.2,"useLegacyDiveLayout":true,
         "layoutStyle":"gauge","colorTheme":\(colorTheme),"footerFields":["ndl","maxDepth","waterTemp"]}
        """.data(using: .utf8)!
    }

    private func assertOtherFieldsSurvive(_ c: WatchDisplayConfig, _ raw: String, file: StaticString = #filePath, line: UInt = #line) {
        // 다른 필드는 그대로 — 디코드가 부분 실패로 기본값을 채우지 않았다.
        XCTAssertEqual(c.bottomCardFields, [.heartRate, .maxDepth, .gf], raw, file: file, line: line)
        XCTAssertEqual(c.maxRingField, .waterTemp, raw, file: file, line: line)
        XCTAssertEqual(c.theme, .sunset, "저장된 테마 선택이 지워졌다(\(raw))", file: file, line: line)
        XCTAssertEqual(c.accentGreen, 0.55, raw, file: file, line: line)
        XCTAssertTrue(c.useLegacyDiveLayout, raw, file: file, line: line)
    }

    /// 154와 같은 다섯 값 — 155의 `[.classicDark]` 기대값을 154로 되돌린 자리다.
    func testTheFiveThemesOf154AreBack() {
        XCTAssertEqual(DisplayColorTheme.allCases, [.classicDark, .oceanBlue, .garminStyle, .mk3iStyle, .highContrast],
                       "DisplayColorTheme이 2.2(154)의 다섯 값이 아니다 — 롤백 경로가 154와 달라진다")
        XCTAssertEqual(DisplayColorTheme.allCases.map(\.rawValue), Self.knownRawValues)
        XCTAssertEqual(Build154DisplayColorTheme.allCases.map(\.rawValue), Self.knownRawValues, "테스트의 154 열거형 사본이 어긋났다")
    }

    /// 아는 값은 제 값으로 — 155처럼 classicDark로 뭉개면 플래그를 끈 롤백 경로에서 사용자의 저장값이 사라진다.
    func testEveryKnownThemeDecodesToItsOwnCase() throws {
        for raw in Self.knownRawValues {
            let c = try JSONDecoder().decode(WatchDisplayConfig.self, from: configJSON(colorTheme: "\"\(raw)\""))
            XCTAssertEqual(c.colorTheme.rawValue, raw, "colorTheme \(raw)이 제 값으로 읽히지 않았다")
            assertOtherFieldsSurvive(c, raw)
        }
    }

    /// 모르는 값·손상된 값은 던지지 않고 classicDark — 155의 관대한 디코더를 남긴 이유.
    func testUnknownOrCorruptThemesDecodeToClassicDarkWithoutThrowing() throws {
        let values = ["\"futureDatumTheme\"", "\"\"", "\"OceanBlue\"", "\"garmin\"", "123", "true", "{\"x\":1}", "[\"garminStyle\"]", "null"]
        for raw in values {
            let c = try JSONDecoder().decode(WatchDisplayConfig.self, from: configJSON(colorTheme: raw))
            XCTAssertEqual(c.colorTheme, .classicDark, "colorTheme \(raw)")
            assertOtherFieldsSurvive(c, raw)
        }
        let missing = try JSONDecoder().decode(WatchDisplayConfig.self, from: Data("{\"useLegacyDiveLayout\":true}".utf8))
        XCTAssertEqual(missing.colorTheme, .classicDark)
        XCTAssertTrue(missing.useLegacyDiveLayout)
    }

    /// 어떤 테마 값을 담은 설정이 와도 AppSettings 전체(GF 포함)가 살아남는다.
    func testAThemeValueNeverResetsTheWholeSettings() throws {
        for raw in Self.knownRawValues + ["futureDatumTheme"] {
            let json = """
            {"conservativeLevel":"30/70","ppO2Dive":1.3,
             "watchDisplayConfig":{"useLegacyDiveLayout":true,"colorTheme":"\(raw)","theme":"nightDive"}}
            """
            let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertEqual(s.conservativeLevel, .high, "\(raw): GF가 기본값으로 돌아갔다")
            XCTAssertEqual(s.ppO2Dive, 1.3, raw)
            XCTAssertEqual(s.watchDisplayConfig.colorTheme, DisplayColorTheme(rawValue: raw) ?? .classicDark, raw)
            XCTAssertEqual(s.watchDisplayConfig.theme, .nightDive, raw)
            XCTAssertTrue(s.watchDisplayConfig.useLegacyDiveLayout, raw)
        }
    }

    /// 새 빌드가 쓰는 값은 제 원시값이고 154의 열거형이 그대로 읽는다 — 새 아이폰 ↔ 옛 워치(또는 반대) 페어링.
    func testEveryThemeEncodesItsRawValueAndIsReadableBy154() throws {
        for theme in DisplayColorTheme.allCases {
            var c = WatchDisplayConfig.default
            c.useLegacyDiveLayout = true
            c.colorTheme = theme
            let data = try JSONEncoder().encode(c)
            let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["colorTheme"] as? String, theme.rawValue, "\(theme): 인코드가 제 원시값이 아니다")
            XCTAssertEqual(try JSONDecoder().decode(Build154Config.self, from: data).colorTheme.rawValue, theme.rawValue,
                           "\(theme): 154 빌드가 새 빌드의 페이로드를 읽지 못한다")
            XCTAssertEqual(try JSONDecoder().decode(WatchDisplayConfig.self, from: data).colorTheme, theme, "\(theme): 왕복이 같지 않다")
        }
    }
}
