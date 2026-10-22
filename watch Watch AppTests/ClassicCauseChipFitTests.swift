//
//  ClassicCauseChipFitTests.swift
//  watch Watch AppTests
//
//  2.2 (2026-09-28, fix/classic-truncation) — 클래식(미니멀, Datum 플래그 OFF) 수심 라벨 줄의 **알람 원인 칩이 말줄임되지 않는다.**
//
//  결함(최종 통합 비평, 레인 'before' 캡처): 칩이 'DEPTH' 라벨의 오버레이라 **라벨 폭을 제안받았다** — 오버레이는 잘리지는 않지만
//  바탕 뷰의 크기를 제안받고, 칩의 글자는 minimumScaleFactor(0.9)까지 줄어든 뒤 말줄임됐다. en '↑ AS…'(라벨 45pt), ko·ja·zh
//  '↑ .'(라벨 22.5pt), de '⏱ 4…'(수심 한계 칩), 'SENSOR DELAY' 등. 종전 폭 테스트(ClassicLayoutParityWiringTests)는 '칩은 오버레이라
//  부모 폭으로 잘리지 않는다'는 전제로 열 예산만 쟀다 — 전제가 틀렸다.
//
//  고친 배치: 칩을 이상적 폭으로 고정한다(.fixedSize() — Datum 클래식과 같은 방식). 그러면 칩이 넘칠 수 있는 한계는 이 열
//  (W − 좌 8 − 우 72, MAX 링 왼쪽)이다. 여기서 잰다: 칩이 그릴 수 있는 모든 코드(엔진 · 센서 · CNS · 천장 · 배터리 · 수심 한계
//  14개 언어 × m/ft · aux 14개 언어)가 9pt 그대로(축소 없이) 그 열 안에 든다 — 워치 런타임 UIFont와 SF 심볼 실측(em 근사 금지).
//  클래식이 지금 칩으로 그리는 것은 센서 상실 · SENSOR DELAY · CNS · 래치 뒤 행동 경고(ASCENT/NDL/PPO₂)뿐이지만, 게이트가 넓어져도
//  (또는 -promoLegacy 화면에서도) 잘리지 않도록 전 범위를 잰다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class ClassicCauseChipFitTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    /// 캔버스 폭 — 문서의 울트라 49mm(205pt)와 이 레인의 울트라 3 시뮬레이터(211pt). legacyBody는 스케일되지 않는다.
    private let screenWidths: [CGFloat] = [205, 211]

    // MARK: - 헬퍼 (#filePath는 헬퍼에만)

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

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func number(after prefix: String, in s: String) throws -> CGFloat {
        let r = try XCTUnwrap(s.range(of: prefix), "앵커 없음: \(prefix)")
        let digits = s[r.upperBound...].prefix { $0.isNumber || $0 == "." }
        return CGFloat(try XCTUnwrap(Double(digits), "숫자 없음: \(prefix)"))
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func textWidth(_ code: String) -> CGFloat {
        let f = UIFont.systemFont(ofSize: 9, weight: .heavy)
        return (code as NSString).size(withAttributes: [.font: f, .kern: 0.2]).width
    }

    private func symbolWidth(_ name: String) throws -> CGFloat {
        let cfg = UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size.width
    }

    /// V5AlarmCauseChip의 이상적 폭 — 좌우 5 + (12자 이하면 아이콘 + 간격 3) + 9pt heavy 자간 0.2 글자. 수치는 아래 testTheChipMetricsAreTheOnesMeasured가 고정한다.
    private func chipWidth(code: String, icon: String?) throws -> CGFloat {
        let showIcon = code.count <= 12 && icon != nil
        return 10 + (showIcon ? try symbolWidth(icon!) + 3 : 0) + textWidth(code)
    }

    /// 클래식 수심 열의 칩 예산 — W − 좌측 여백 − 우측 여백(MAX 링).
    private func budgets() throws -> [CGFloat: CGFloat] {
        let depth = compact(try slice(try source("watch Watch App/ScubaMainScreenV2.swift"),
                                      from: "private var depthSection: some View {", to: "// MARK: - 3. ASCENT RATE / NDL"))
        let tail = try slice(depth, from: ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)", to: "MaxDepthRing(")
        let leading = try number(after: ".padding(.leading, ", in: tail)
        let trailing = try number(after: ".padding(.trailing, ", in: tail)
        // 우측 여백이 MAX 링(프레임 68 + 우측 4)을 비우는가 — 칩이 예산 안이면 링을 침범하지 않는다.
        let ring = try slice(depth, from: "MaxDepthRing(", to: ".accessibilityElement(children: .combine)")
        let ringWidth = try number(after: ".frame(width: ", in: ring)
        let ringPad = try number(after: ".padding(.trailing, ", in: ring)
        XCTAssertGreaterThanOrEqual(trailing, ringWidth + ringPad, "수심 열의 우측 여백이 MAX 링보다 좁다 — 칩이 링을 덮는다")
        return Dictionary(uniqueKeysWithValues: screenWidths.map { ($0, $0 - leading - trailing) })
    }

    // MARK: - 1. 배선

    /// 칩은 이상적 폭으로 고정된다 — 라벨 폭을 제안받아 말줄임되지 않게.
    func testTheClassicChipTakesItsIdealWidthInsteadOfTheLabelWidth() throws {
        let depth = compact(try slice(try source("watch Watch App/ScubaMainScreenV2.swift"),
                                      from: "private var depthSection: some View {", to: "// MARK: - 3. ASCENT RATE / NDL"))
        XCTAssertTrue(depth.contains(".overlay(alignment: .leading) { if let code = alarmCauseCode { v5AlarmCauseChip(code).fixedSize() } }"),
                      "클래식 칩이 오버레이의 제안(라벨 폭)을 받는다 — 'DEPTH'(en 45pt · ko 22.5pt) 폭으로 눌려 '↑ AS…'가 된다")
        let v2 = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(v2.contains("func v5AlarmCauseChip(_ code: String) -> some View { V5AlarmCauseChip(code: code, icon: alarmCauseIcon, color: alarmCauseColor) }"),
                      "클래식 칩이 잰 칩(V5AlarmCauseChip)과 다른 뷰를 그린다")
    }

    /// 폭 공식의 수치는 칩 뷰의 것이다 — 뷰가 바뀌면 여기서 멈추고 다시 잰다(V5·Datum 칩과 같은 뷰라 이 수정에서 바꾸지 않았다).
    func testTheChipMetricsAreTheOnesMeasured() throws {
        let chip = compact(try slice(try source("watch Watch App/Components/V5/V5AlarmCauseChip.swift"),
                                     from: "struct V5AlarmCauseChip: View {", to: ".accessibilityElement(children: .ignore)"))
        XCTAssertTrue(chip.contains("let showIcon = code.count <= 12"))
        XCTAssertTrue(chip.contains("HStack(spacing: 3) { if showIcon, let icon { Image(systemName: icon).font(.system(size: 9, weight: .bold)) }"))
        XCTAssertTrue(chip.contains("Text(code) .font(.system(size: 9, weight: .heavy)) .kerning(0.2) .lineLimit(1)"))
        XCTAssertTrue(chip.contains(".padding(.horizontal, 5)"))
    }

    // MARK: - 2. 폭

    /// 칩이 그릴 수 있는 모든 (코드, 아이콘) — 14개 언어 × m/ft.
    private func allChips(_ locale: String, unit: DepthUnit) throws -> [(code: String, icon: String?)] {
        var out: [(String, String?)] = []
        // (a) 엔진 알람 코드표(DiveMainView.v5AlarmCauseDisplay의 리터럴 쌍 — 소스에서 읽는다).
        let mv = compact(try source("watch Watch App/DiveMainView.swift"))
        let table = try slice(mv, from: "private func v5AlarmCauseDisplay(_ type: AlarmType?) -> (icon: String, code: String) {",
                              to: "private func showV5AuxAlarm(")
        let re = try NSRegularExpression(pattern: #"return \("([^"]+)", "([^"]+)"\)"#)
        let pairs = re.matches(in: table, range: NSRange(table.startIndex..., in: table)).map { m -> (String, String?) in
            (String(table[Range(m.range(at: 2), in: table)!]), String(table[Range(m.range(at: 1), in: table)!]))
        }
        XCTAssertGreaterThanOrEqual(pairs.count, 7, "엔진 코드표를 읽지 못했다 — 이 검사가 아무것도 안 한다")
        out += pairs
        out.append((AlarmCauseChipPolicy.cnsCode, AlarmCauseChipPolicy.cnsIcon))
        // (b) 정책 칸(v5CauseChipInfo) — 아이콘·코드 쌍이 소스에 그대로 있는지 확인하고 잰다.
        let info = try slice(mv, from: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {",
                             to: "private func v5AlarmCauseDisplay(")
        for (needle, code, icon) in [
            ("return (\"sensor.tag.radiowaves.forward.fill\", AlarmCauseChipPolicy.sensorLostCode,", AlarmCauseChipPolicy.sensorLostCode, "sensor.tag.radiowaves.forward.fill"),
            ("return (\"clock.badge.exclamationmark\", AlarmCauseChipPolicy.sensorDelayCode,", AlarmCauseChipPolicy.sensorDelayCode, "clock.badge.exclamationmark"),
            ("return (AlarmCauseChipPolicy.ceilingViolationIcon, AlarmCauseChipPolicy.ceilingViolationCode,", AlarmCauseChipPolicy.ceilingViolationCode, AlarmCauseChipPolicy.ceilingViolationIcon),
            ("return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCriticalCode,", AlarmCauseChipPolicy.cnsCriticalCode, AlarmCauseChipPolicy.cnsIcon),
            ("return (\"battery.0percent\", \"BATT \\(pct)%\", color)", "BATT 100%", "battery.0percent"),
        ] {
            XCTAssertTrue(info.contains(needle), "칩 칸이 바뀌었다: \(needle)")
            out.append((code, icon))
        }
        // (c) 수심 한계 칩 — 사용자 단위 토큰(40M / 131FT).
        XCTAssertTrue(table.contains("return (\"gauge\", String(format: \"alarm.depth_limit_fmt\".localized, limitText))"))
        let token = AlarmDepthText.token(meters: DiveThresholds.sensorMaxDepthNominal, unit: unit)
        out.append((String(format: try value("alarm.depth_limit_fmt", locale), token), "gauge"))
        // (d) aux(V5에서 칩으로 뜨는 비엔진 원인) — 아이콘은 종류별(FreediveBanner.icon).
        typealias Banner = DiveMainView.FreediveBanner
        for (key, kind) in [("label.deco_violation", Banner.Kind.danger), ("alarm.chip.depth_limit", .danger),
                            ("alarm.chip.target_depth", .info), ("alarm.chip.target_time", .info), ("alarm.chip.low_temp", .warn)] {
            let text = try value(key, locale)
            out.append((text, Banner(text: text, kind: kind).icon))
        }
        out.append((SafetyStopIncompleteCue.v5ChipCode, Banner(text: SafetyStopIncompleteCue.v5ChipCode, kind: .warn).icon))
        return out
    }

    func testEveryChipCodeFitsTheClassicDepthColumnAtNinePoints() throws {
        let budget = try budgets()
        var widest = (tag: "", width: CGFloat(0))
        for loc in locales {
            for unit in [DepthUnit.meters, .feet] {
                for chip in try allChips(loc, unit: unit) {
                    let w = try chipWidth(code: chip.code, icon: chip.icon)
                    for sw in screenWidths {
                        let b = try XCTUnwrap(budget[sw])
                        XCTAssertLessThanOrEqual(w, b, "\(loc) \(unit) W\(Int(sw)) '\(chip.code)': 칩 \(w)pt > 열 \(b)pt — MAX 링을 침범한다")
                    }
                    if w > widest.width { widest = ("\(loc) \(unit) '\(chip.code)'", w) }
                }
            }
        }
        print("ClassicCauseChipFitTests widest chip \(widest.tag) \(widest.width)pt, budget \(budget)")
    }

    /// 칩이 가리는 라벨보다 넓다는 것이 결함의 조건이었다 — 고정하지 않으면 실제로 잘리는 조합이 있음을 확인해 둔다(전제 검사).
    func testWithoutFixedSizeTheLabelWidthWouldTruncateTheChip() throws {
        let label = UIFont.systemFont(ofSize: 13, weight: .semibold)
        let rounded = UIFont(descriptor: try XCTUnwrap(label.fontDescriptor.withDesign(.rounded)), size: 13)
        var truncating: [String] = []
        for loc in locales {
            let depth = try value("label.depth", loc)
            let labelWidth = (depth as NSString).size(withAttributes: [.font: rounded, .kern: 1.2]).width
            // 칩은 minimumScaleFactor(0.9)까지 줄어든 뒤 말줄임된다.
            let chip = try chipWidth(code: "ASCENT", icon: "arrow.up.circle.fill")
            if chip * 0.9 > labelWidth { truncating.append(loc) }
        }
        // 캡처로 본 조합(en '↑ AS…', ko·ja·zh '↑ .')이 계산에서도 잘린다 — 이 조건이 사라지면 전제 자체를 다시 보라.
        XCTAssertTrue(Set(["en", "ko", "ja", "zh-Hans", "zh-Hant"]).isSubset(of: Set(truncating)),
                      "전제: 'ASCENT' 칩이 라벨 폭에 눌리면 잘린다 — 계산상 잘리는 언어 \(truncating)")
        print("ClassicCauseChipFitTests truncating without fixedSize: \(truncating)")
    }
}
