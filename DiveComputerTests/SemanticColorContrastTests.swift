//
//  SemanticColorContrastTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 안전 의미색이 라이트/다크 양쪽에서 읽혀야 한다.
//
//  iphoneCard는 라이트 모드에서 흰색이다. 그런데 세 의미색이 고정 hex라 흰 카드 위에서
//    · ndlWarning #FFB224 → 1.80:1
//    · ndlDanger  #FF5156 → 3.20:1
//    · safe       #42D384 → 1.93:1
//  로 WCAG AA(본문 4.5:1)에 한참 못 미쳤다. 실제로 걸린 곳은 ppO₂ 산소독성 경고 문구(SettingsView)와
//  무비행 카드의 상태·잔여시간(DiveLogDetailView)이다 — **안전 경고가 안 보이는 것은 안 뜨는 것과 같다.**
//
//  이 테스트는 UITraitCollection으로 실제 해석된 색을 뽑아 대비를 계산한다(하드코딩 값 대조가 아니다).
//  C4(2026-09-28)는 Datum(색·배경 플래그 UIRenewal.datumSurfaces) 표면 위의 같은 질문이다 — 시트 안(elevated)까지.
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

final class SemanticColorContrastTests: XCTestCase {

    private func components(_ color: Color, dark: Bool) -> (CGFloat, CGFloat, CGFloat) {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let ui = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }
    private func luminance(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v/12.92 : pow((v+0.055)/1.055, 2.4) }
        return 0.2126*f(c.0) + 0.7152*f(c.1) + 0.0722*f(c.2)
    }
    private func contrast(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// C1. 세 의미색이 라이트(흰 카드)·다크(슬레이트 카드) 양쪽에서 본문 4.5:1을 넘어야 한다.
    func testC1_semanticColorsMeetAAOnBothCardSurfaces() {
        let cases: [(String, Color)] = [
            ("ndlWarning", DiveColors.ndlWarning),
            ("ndlDanger",  DiveColors.ndlDanger),
            ("safe",       DiveColors.safe),
        ]
        var failures: [String] = []
        for (name, color) in cases {
            for dark in [false, true] {
                let bg = components(DiveColors.iphoneCard, dark: dark)
                let fg = components(color, dark: dark)
                let ratio = contrast(fg, bg)
                if ratio < 4.5 {
                    failures.append(String(format: "%@ [%@] %.2f:1", name, dark ? "다크" : "라이트", Double(ratio)))
                }
            }
        }
        XCTAssertTrue(failures.isEmpty,
            "안전 의미색이 카드 위에서 WCAG AA(4.5:1) 미달이다 — 경고가 보이지 않는다: \(failures)")
    }

    /// C2. 다크 모드의 값이 바뀌지 않았는지(라이트를 고치며 다크를 깨지 않았는가).
    func testC2_darkVariantsAreUnchanged() {
        let expected: [(String, Color, (CGFloat, CGFloat, CGFloat))] = [
            ("ndlWarning", DiveColors.ndlWarning, (0xFF/255.0, 0xB2/255.0, 0x24/255.0)),
            ("ndlDanger",  DiveColors.ndlDanger,  (0xFF/255.0, 0x51/255.0, 0x56/255.0)),
            ("safe",       DiveColors.safe,       (0x42/255.0, 0xD3/255.0, 0x84/255.0)),
        ]
        for (name, color, want) in expected {
            let got = components(color, dark: true)
            XCTAssertEqual(got.0, want.0, accuracy: 0.01, "\(name) 다크 R이 바뀌었다")
            XCTAssertEqual(got.1, want.1, accuracy: 0.01, "\(name) 다크 G가 바뀌었다")
            XCTAssertEqual(got.2, want.2, accuracy: 0.01, "\(name) 다크 B가 바뀌었다")
        }
    }

    /// C4 (Datum, 2026-09-28). 세 의미색이 Datum의 바탕·카드 위에서 **시트 안(elevated)까지** 본문 4.5:1 — 라이트·다크·고대비.
    ///   시트 안에서 시스템 그룹 배경이 한 단 올라가면 카드가 다크 #2C2C2E · 고대비 #363638이 되고, 감사 값으로 동결된
    ///   state.critical(#FF5156)이 그 위에서 4.36:1 · 3.77:1이었다(시트 안의 빨간 경고·오류 글자). 상태색은 그대로 두고 Datum
    ///   표면을 base 레벨로 푼다(Datum.Color.atBaseLevel). C1은 끈 쪽(iphoneCard) 기준이라 이 경우를 보지 못한다.
    func testC4_datumStateColorsMeetAAOnCardsInsideSheets() {
        let looks: [(String, UITraitCollection)] = [
            ("라이트", UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .normal)])),
            ("다크", UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .normal)])),
            ("라이트 고대비", UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .light), .init(accessibilityContrast: .high)])),
            ("다크 고대비", UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(accessibilityContrast: .high)])),
        ]
        let states: [(String, Color)] = [("critical", Datum.Color.stateCritical), ("caution", Datum.Color.stateCaution),
                                         ("clear", Datum.Color.stateClear)]
        let surfaces: [(String, Color)] = [("bgBase", Datum.Color.bgBase), ("bgCard", Datum.Color.bgCard)]
        func resolve(_ color: Color, _ traits: UITraitCollection) -> (CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b)
        }
        var failures: [String] = []
        var worstInSheet: (String, CGFloat) = ("", .infinity)
        for (lookName, lookTraits) in looks {
            for (levelName, level) in [("시트 밖", UIUserInterfaceLevel.base), ("시트 안", .elevated)] {
                let traits = UITraitCollection(traitsFrom: [lookTraits, UITraitCollection(userInterfaceLevel: level)])
                for (surfaceName, surface) in surfaces {
                    let bg = resolve(surface, traits)
                    for (stateName, state) in states {
                        let ratio = contrast(resolve(state, traits), bg)
                        let label = "\(stateName) on \(surfaceName) [\(lookName) \(levelName)]"
                        if level == .elevated && ratio < worstInSheet.1 { worstInSheet = (label, ratio) }
                        if ratio < 4.5 { failures.append(String(format: "%@ %.2f:1", label, Double(ratio))) }
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "Datum 의미색이 시트 안팎의 바탕·카드 위에서 AA(4.5:1) 미달 — 경고가 흐려진다: \(failures)")
        print(String(format: "SemanticColorContrastTests C4 worst in-sheet: %@ %.2f:1", worstInSheet.0, Double(worstInSheet.1)))
    }

    /// C3. 색상(hue)이 유지됐는지 — 앰버가 갈색, 코랄이 자주색으로 변하면 의미가 흐려진다.
    func testC3_hueIsPreservedInLightMode() {
        let cases: [(String, Color)] = [
            ("ndlWarning", DiveColors.ndlWarning),
            ("ndlDanger",  DiveColors.ndlDanger),
            ("safe",       DiveColors.safe),
        ]
        for (name, color) in cases {
            func hue(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                return h * 360
            }
            let d = hue(components(color, dark: true))
            let l = hue(components(color, dark: false))
            let delta = min(abs(d - l), 360 - abs(d - l))
            XCTAssertLessThan(delta, 12,
                "\(name)의 라이트 변형이 색상을 \(Int(delta))° 옮겼다 — 의미색이 다른 색으로 읽힌다")
        }
    }
}
