//
//  UnitConversionLayerTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 3라운드 #7) — 단위 변환 **계층**의 계약. 사용자 설정 UI는 이번 범위 밖이다.
//
//  원칙: 계산은 canonical unit(수심 m · 온도 °C · 압력 bar · 용량 L · 소모율 L/min) 위에서만 돈다.
//  변환은 표시 직전에만 일어난다. 엔진(감압·가스·NoFly)이 사용자 단위 설정을 읽는 순간 같은 다이브가
//  기기 설정에 따라 다르게 계산되므로, 그 방향은 테스트로 막는다.
//
//  ⚠️ 포맷 문자열의 숫자 자릿수는 로케일 구분자에 영향받으므로(decimal 은 NumberFormatter 기반)
//     정확한 수치는 *Value 함수로 검증하고, 포맷 함수는 기호·nil 처리만 검증한다.
//

import XCTest
@testable import DiveComputer

final class UnitConversionLayerTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: - 라운드트립 (변환이 값을 잃지 않는가)

    func testPressureRoundTripsWithinTolerance() {
        for bar in [1.0, 30.0, 50.0, 200.0, 232.0, 300.0] {
            let psi = UnitConversion.pressureInPSI(fromBar: bar)
            let back = UnitConversion.pressureInBar(fromPSI: psi)
            XCTAssertEqual(back, bar, accuracy: bar * 1e-4, "bar→psi→bar 왕복에서 \(bar) 이 \(back) 이 됐다")
        }
    }

    func testVolumeRoundTripsWithinTolerance() {
        for liters in [3.0, 10.0, 11.1, 12.0, 15.0, 18.0] {
            let cuft = liters * UnitConversion.litersToCubicFeet
            let back = cuft * UnitConversion.cubicFeetToLiters
            XCTAssertEqual(back, liters, accuracy: liters * 1e-4, "L→cuft→L 왕복에서 \(liters) 이 \(back) 이 됐다")
        }
    }

    func testDepthAndTemperatureRoundTripToo() {
        // ⚠️ metersToFeet(3.28084) 와 feetToMeters(0.3048) 은 **정확한 역수가 아니다**
        //    (곱이 1.000000032). 그래서 절대 허용오차가 아니라 상대 허용오차로 본다.
        //    130 m 에서 오차는 약 4 µm — 물리적으로 무의미하지만, 숨기지 않고 아래에서 크기를 고정한다.
        for m in [0.0, 5.4, 18.0, 40.0, 130.0] {
            let back = UnitConversion.depthInMeters(fromFeet: UnitConversion.depthInFeet(fromMeters: m))
            XCTAssertEqual(back, m, accuracy: max(1e-9, abs(m) * 1e-6), "수심 왕복이 \(m) → \(back)")
        }
        for c in [-2.0, 0.0, 8.0, 24.0, 31.5] {
            let back = UnitConversion.fahrenheitToCelsius(UnitConversion.celsiusToFahrenheit(c))
            XCTAssertEqual(back, c, accuracy: max(1e-9, abs(c) * 1e-9), "온도 왕복이 \(c) → \(back)")
        }
    }

    /// 두 수심 상수가 정확한 역수가 아니라는 사실 자체를 고정한다 — 누가 한쪽만 자릿수를 바꾸면
    /// 왕복 오차가 커지고, 그때 위 테스트가 아니라 **이 테스트**가 원인을 가리킨다.
    func testDepthConstantsAreInverseWithinAStatedBound() {
        let product = UnitConversion.metersToFeet * UnitConversion.feetToMeters
        XCTAssertEqual(product, 1.0, accuracy: 1e-7,
                       "metersToFeet × feetToMeters = \(product) — 두 상수의 자릿수가 어긋났다")
    }

    // MARK: - 대표값

    func testRepresentativeValues() {
        // 200 bar 는 다이빙에서 가장 흔한 충전압이다.
        XCTAssertEqual(UnitConversion.pressureValue(200, unit: .psi), 2900.76, accuracy: 0.5)
        XCTAssertEqual(UnitConversion.pressureValue(200, unit: .bar), 200, accuracy: 1e-9)
        // 12 L 알루미늄 탱크
        XCTAssertEqual(UnitConversion.volumeValue(12, unit: .cubicFeet), 0.4238, accuracy: 0.001)
        XCTAssertEqual(UnitConversion.volumeValue(12, unit: .liters), 12, accuracy: 1e-9)
    }

    /// canonical 단위로 요청하면 **변환이 일어나면 안 된다** — 항등이어야 한다.
    /// (여기가 깨지면 어딘가에서 이중 변환이 들어간 것이다. 리포트 SAC 이중 변환이 그 부류다.)
    func testCanonicalUnitIsAnIdentity() {
        for v in [0.0, 1.0, 17.6, 200.0, 3000.0] {
            XCTAssertEqual(UnitConversion.pressureValue(v, unit: .bar), v, accuracy: 1e-12)
            XCTAssertEqual(UnitConversion.volumeValue(v, unit: .liters), v, accuracy: 1e-12)
            XCTAssertEqual(UnitConversion.depthValue(v, unit: .meters), v, accuracy: 1e-12)
        }
    }

    // MARK: - 표시 계층

    func testFormattersCarryTheRightSymbolAndHandleNil() {
        XCTAssertTrue(UnitConversion.formatPressure(200, unit: .bar).hasSuffix("bar"))
        XCTAssertTrue(UnitConversion.formatPressure(200, unit: .psi).hasSuffix("psi"))
        XCTAssertTrue(UnitConversion.formatVolume(12, unit: .liters).hasSuffix("L"))
        XCTAssertTrue(UnitConversion.formatVolume(12, unit: .cubicFeet).hasSuffix("cuft"))
        XCTAssertTrue(UnitConversion.formatSAC(17.6, unit: .liters).hasSuffix("L/min"))
        XCTAssertTrue(UnitConversion.formatSAC(17.6, unit: .cubicFeet).hasSuffix("cuft/min"))

        XCTAssertEqual(UnitConversion.formatPressure(nil, unit: .bar), "--")
        XCTAssertEqual(UnitConversion.formatVolume(nil, unit: .liters), "--")
        XCTAssertEqual(UnitConversion.formatSAC(nil, unit: .liters), "--")

        XCTAssertFalse(UnitConversion.formatPressure(200, unit: .bar, withSymbol: false).contains("bar"))
    }

    /// **영속 rawValue 가 화면으로 새지 않는다.** VolumeUnit.cubicFeet 의 rawValue 는 Codable 영속
    /// 문자열이고 하필 한국어("제곱 피트")다 — 표시에 쓰면 로케일과 무관하게 한국어가 뜬다.
    /// (rawValue 자체는 이번에 바꾸지 않는다: 영속 포맷 변경 + 마이그레이션이 필요하고,
    ///  단위 피커가 제거돼 있어 이 값을 가진 사용자가 사실상 없다 — 별도 결정 사항이다.)
    func testPersistedRawValueNeverLeaksIntoDisplay() {
        XCTAssertEqual(VolumeUnit.cubicFeet.rawValue, "제곱 피트", "영속 rawValue 가 바뀌었다 — 마이그레이션을 확인하라")
        XCTAssertEqual(UnitConversion.volumeSymbol(.cubicFeet), "cuft")
        XCTAssertFalse(UnitConversion.formatVolume(12, unit: .cubicFeet).contains("제곱"),
                       "영속 rawValue 가 표시 문자열로 새어 나왔다")
        XCTAssertFalse(UnitConversion.formatSAC(17.6, unit: .cubicFeet).contains("제곱"))
    }

    // MARK: - 크로스 타깃 동등성

    /// UnitConversion 은 두 타깃에 사본으로 존재한다(CLAUDE.md). 표시 계층이 한쪽에만 생기면
    /// 같은 값이 기기마다 다르게 찍힌다 — 이번 배치가 고치려던 바로 그 종류의 결함이다.
    func testBothTargetsExposeTheSameConversionLayer() throws {
        let names = ["pressureValue", "formatPressure", "volumeValue", "volumeSymbol", "formatVolume", "formatSAC"]
        for rel in ["DiveComputer/UnitConversion.swift", "watch Watch App/UnitConversion.swift"] {
            let src = try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
            for n in names {
                XCTAssertTrue(src.contains("static func \(n)("), "\(rel) 에 \(n) 이 없다 — 두 사본이 갈라졌다")
            }
        }
    }

    /// 엔진이 사용자 단위 설정을 읽으면 안 된다 — 읽는 순간 같은 다이브가 기기 설정에 따라 달라진다.
    func testEnginesDoNotReadUserUnitPreferences() throws {
        for rel in ["watch Watch App/DecoEngine.swift", "watch Watch App/NoFlyEngine.swift",
                    "watch Watch App/GasEstimator.swift"] {
            let src = try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
            for pref in ["depthUnit", "pressureUnit", "volumeUnit", "temperatureUnit"] {
                XCTAssertFalse(src.contains(pref), """
                    \(rel) 이 사용자 단위 설정(\(pref))을 읽는다 — 계산은 canonical unit 위에서만 돌아야 한다.
                    """)
            }
        }
    }
}
