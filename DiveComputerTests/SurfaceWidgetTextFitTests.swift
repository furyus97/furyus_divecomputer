//
//  SurfaceWidgetTextFitTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 위젯·Live Activity 문구 폭을 14개 로케일에서 UIFont로 잰다(추정 모델 금지 — CLAUDE.md 워치 라벨 폭 사건).
//  위젯 텍스트는 lineLimit(1)이라 폭을 넘으면 말줄임이 된다. 예산은 지원 기기 중 좁은 쪽 기준:
//   · 잠금화면 accessoryRectangular 폭 150 pt(6.1형 158–160, SE 계열이 더 좁다)
//   · 홈 화면 systemSmall 내용 폭 123 pt(155 pt − 여백 16 × 2)
//   · Live Activity 잠금화면 머리줄 230 pt, 데이터 셀 라벨 94 pt(3열), 캡션 280 pt
//  원형 자리는 ViewThatFits가 단위를 떼는 폴백을 갖는다 — 폴백(숫자만)이 들어가는지만 잰다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class SurfaceWidgetTextFitTests: XCTestCase {

    private let locales = SurfaceWidgetLocalizationTests.locales
    /// 12/24시간 표기와 오전/오후 위치를 대표하는 지역.
    private let regions = ["de": "de_DE", "en": "en_US", "es": "es_ES", "fr": "fr_FR", "it": "it_IT", "ja": "ja_JP",
                           "ko": "ko_KR", "nl": "nl_NL", "pl": "pl_PL", "pt-BR": "pt_BR", "ru": "ru_RU", "tr": "tr_TR",
                           "zh-Hans": "zh_Hans_CN", "zh-Hant": "zh_Hant_TW"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func strings(_ dir: String, _ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("\(dir)/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func font(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = false, mono: Bool = false) -> UIFont {
        var f = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        if rounded, let d = f.fontDescriptor.withDesign(.rounded) { f = UIFont(descriptor: d, size: size) }
        return f
    }

    private func width(_ s: String, _ f: UIFont, tracking: CGFloat = 0) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: f]).width + tracking * CGFloat(s.count))
    }

    /// 로캘의 하루 중 가장 넓은 짧은 시각.
    private func widestShortTime(_ region: String, _ f: UIFont) -> String {
        var widest = ("", CGFloat(0))
        for minute in stride(from: 0, to: 1440, by: 1) {
            let s = SurfaceWidgetFormat.shortTime(Date(timeIntervalSince1970: Double(minute * 60)),
                                                  locale: Locale(identifier: region),
                                                  timeZone: TimeZone(identifier: "UTC")!)
            let w = width(s, f)
            if w > widest.1 { widest = (s, w) }
        }
        return widest.0
    }

    private func check(_ dir: String, _ key: String, font f: UIFont, budget: CGFloat, tracking: CGFloat = 0,
                       fill: ((String, String) -> String)? = nil) throws -> [String] {
        var over: [String] = []
        for loc in locales {
            let s = try strings(dir, loc)
            guard var v = s[key] else { over.append("\(loc): \(key) 없음"); continue }
            if let fill { v = fill(v, loc) }
            let w = width(v, f, tracking: tracking)
            if w > budget { over.append("\(loc) '\(v)' \(Int(w))pt > \(Int(budget))") }
        }
        return over
    }

    // MARK: - Lock screen rectangular (iOS) — 150 pt

    func testRectangularLinesFitInEveryLocale() throws {
        let T = SurfaceWidgetTokens.self
        var over: [String] = []
        let headerBudget: CGFloat = 150 - 17   // 기호 11 pt(≈14) + 간격 3
        over += try check("NoFlyWidget", "widget.min_wait.title", font: font(T.headerSize, .semibold), budget: headerBudget)
        over += try check("NoFlyWidget", "widget.si.title", font: font(T.headerSize, .semibold), budget: headerBudget)
        for key in ["widget.min_wait.ended", "widget.min_wait.none", "widget.si.none", "widget.si.over_48h"] {
            over += try check("NoFlyWidget", key, font: font(T.rectStateSize, .semibold), budget: 150)
        }
        let detail = font(T.rectDetailSize, .regular)
        for key in ["widget.min_wait.ends_fmt", "widget.min_wait.ended_at_fmt"] {
            over += try check("NoFlyWidget", key, font: detail, budget: 150) { v, loc in
                v.replacingOccurrences(of: "%@", with: self.widestShortTime(self.regions[loc]!, detail))
            }
        }
        XCTAssertTrue(over.isEmpty, "잠금화면 직사각형에서 잘린다: \(over)")
    }

    func testInlineLabelPlusCountdownFits() throws {
        // 잠금화면 인라인은 시계 위 한 줄 — 기호 + '라벨 23:59:59'. 예산 190 pt.
        let f = font(15, .regular)
        var over: [String] = []
        for key in ["widget.inline.min_wait", "widget.inline.si"] {
            over += try check("NoFlyWidget", key, font: f, budget: 190 - 20) { v, _ in v + " 23:59:59" }
        }
        for key in ["widget.inline.min_wait_ended", "widget.inline.min_wait_none", "widget.si.none"] {
            over += try check("NoFlyWidget", key, font: f, budget: 190 - 20)
        }
        XCTAssertTrue(over.isEmpty, "\(over)")
    }

    // MARK: - Home screen small — 123 pt

    func testSmallWidgetTextFits() throws {
        let T = SurfaceWidgetTokens.self
        var over: [String] = []
        // 소형 머리줄은 최소 0.8배까지 줄어든다(headerMinScale) — 줄어든 폭이 예산 안이어야 한다(잘림 금지).
        let smallHeaderBudget = (123 - 17) / T.headerMinScale
        XCTAssertGreaterThanOrEqual(T.headerSize * T.headerMinScale, 9, "머리줄이 9 pt 아래로 줄면 안 된다")
        over += try check("NoFlyWidget", "widget.min_wait.title", font: font(T.headerSize, .semibold), budget: smallHeaderBudget)
        over += try check("NoFlyWidget", "widget.si.title", font: font(T.headerSize, .semibold), budget: smallHeaderBudget)
        over += try check("NoFlyWidget", "widget.last_dive", font: font(T.footerSize, .regular), budget: 123)
        let detail = font(T.smallDetailSize, .regular)
        for key in ["widget.min_wait.ends_fmt", "widget.min_wait.ended_at_fmt"] {
            over += try check("NoFlyWidget", key, font: detail, budget: 123) { v, loc in
                v.replacingOccurrences(of: "%@", with: self.widestShortTime(self.regions[loc]!, detail))
            }
        }
        // 상태 문구는 두 줄까지 — 단어 하나가 한 줄(123 pt)을 넘으면 음절이 끊긴다.
        let state = font(T.smallStateSize, .semibold)
        for loc in locales {
            let s = try strings("NoFlyWidget", loc)
            for key in ["widget.min_wait.ended", "widget.min_wait.none", "widget.si.none"] {
                let v = try XCTUnwrap(s[key])
                for word in v.split(separator: " ") where width(String(word), state) > 123 {
                    over.append("\(loc) \(key) 단어 '\(word)'")
                }
                if width(v, state) > 123 * 2 { over.append("\(loc) \(key) 두 줄 초과 '\(v)'") }
            }
        }
        // 마지막 다이브 요약의 최장 형태('131 ft · 999 min' 계열)
        let footer = font(T.footerSize, .regular)
        over += try check("NoFlyWidget", "widget.duration_min_fmt", font: footer, budget: 123) { v, _ in
            "131 ft · " + v.replacingOccurrences(of: "%d", with: "999")
        }
        // 카운트다운 23:59:59 — 소형 30 pt(최소 0.7배까지 줄 수 있음)
        let timer = width("23:59:59", font(T.smallValueSize, .semibold, mono: true))
        XCTAssertLessThanOrEqual(timer * 0.7, 123)
        XCTAssertTrue(over.isEmpty, "홈 화면 소형에서 잘린다: \(over)")
    }

    // MARK: - Circular fallback

    func testCircularFallbackAlwaysFits() {
        let f = font(SurfaceWidgetTokens.circularValueSize, .semibold)
        for bare in ["24", "48", "<1", "48+", "–"] {
            XCTAssertLessThanOrEqual(width(bare, f), 28, "원형 폴백 '\(bare)'도 들어가지 않는다")
        }
        XCTAssertEqual(SurfaceWidgetText.compact(.hours(18)).bare, "18")
        XCTAssertEqual(SurfaceWidgetText.compact(.underOneHour).bare, "<1")
    }

    // MARK: - Live Activity (lock screen + Smart Stack)

    func testLiveActivityWordingFits() throws {
        var over: [String] = []
        over += try check("NoFlyWidget", "MIN. WAIT ENDED", font: font(13, .black, rounded: true), budget: 230, tracking: 2.4)
        over += try check("NoFlyWidget", "MIN. WAIT ENDS IN", font: font(8, .bold, rounded: true), budget: 280, tracking: 1.8)
        over += try check("NoFlyWidget", "MIN. WAIT ENDS", font: font(8, .bold, rounded: true), budget: 94, tracking: 1.4)
        // Dynamic Island 확장 중앙: 26 pt heavy mono, 최소 0.6배 — 약 160 pt
        over += try check("NoFlyWidget", "MIN. ENDED", font: font(26, .heavy, mono: true), budget: 160 / 0.6)
        // 워치 Smart Stack small: 머리줄 12 pt(0.8배까지) ≈ 140 pt, 종료 줄 라벨 11 pt ≈ 90 pt
        over += try check("NoFlyWidget", "MIN. WAIT ENDED", font: font(12, .bold, rounded: true), budget: 140 / 0.8)
        over += try check("NoFlyWidget", "MIN. WAIT ENDS", font: font(11, .semibold, rounded: true), budget: 90 / 0.8)
        // 워치 Smart Stack small의 해제 줄('Ended at 12:00 AM', 11 pt semibold rounded, 0.8배까지) — 머리줄과 같은 140 pt
        let smallLine = font(11, .semibold, rounded: true)
        over += try check("NoFlyWidget", "widget.min_wait.ended_at_fmt", font: smallLine, budget: 140 / 0.8) { v, loc in
            v.replacingOccurrences(of: "%@", with: self.widestShortTime(self.regions[loc]!, smallLine))
        }
        XCTAssertTrue(over.isEmpty, "Live Activity 문구가 잘린다: \(over)")
    }
}
