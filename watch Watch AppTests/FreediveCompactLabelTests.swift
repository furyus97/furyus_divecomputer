//
//  FreediveCompactLabelTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 #3) — 프리다이브 계기 라벨의 **폭 계약**.
//
//  결함: 계기 페이지 라벨이 전부 영어 하드코딩이었다(수심·STA·DYN 세 종목 모두). 그런데 일반 문구
//  키를 그대로 끼우면 더 나빠진다 — 66~88pt 셀에서 `minimumScaleFactor(0.75)`가 걸려 렌더가 8pt
//  아래로 떨어지고, CLAUDE.md의 '8pt 미만은 마스크 너머로 읽히지 않는다'를 깬다. 그래서 **계기 전용
//  축약 키**(`freedive.compact.*`)를 따로 만들었다. 일반 설명 문구는 짧아지지 않는다.
//
//  ⚠️ 이 파일의 첫 판은 **직접 만든 em 근사 폭 모델**을 썼고, 그 모델이 틀렸다.
//     모델은 통과라고 했지만 실제 시스템 폰트로 재보니 fr 'DERN. PLONGÉE'가 7.85pt,
//     de 'Abgeschlossen'(일반 키 재사용분)이 7.98pt로 **둘 다 8pt 하한을 깨고 이미 커밋돼 있었다**.
//     지금은 근사하지 않는다: 워치 런타임의 `UIFont.systemFont(ofSize:weight:)` 로 실제 조판 폭을
//     재고, 그 값을 셀 예산과 직접 비교한다. 번역이 길어지면 여기서 먼저 깨진다.
//
//  계약은 8pt 하한보다 **강하다 — 축소 자체를 금지한다**(오너 조건: "전부 10.0pt에서 축소 없이").
//  minimumScaleFactor 가 개입하는 순간 그 로케일만 글자가 작아져 계기 간 위계가 흐트러진다.
//  일부 키는 여유가 1pt 미만이다(avg_pace·last_time·dive_time) — 번역을 한 글자라도 늘리면 깨진다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class FreediveCompactLabelTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func strings(_ locale: String) throws -> String {
        try String(contentsOf: repoRoot()
            .appendingPathComponent("watch Watch App/\(locale).lproj/Localizable.strings"), encoding: .utf8)
    }

    private func pageSource(_ name: String) throws -> String {
        try String(contentsOf: repoRoot()
            .appendingPathComponent("watch Watch App/Components/Freedive/\(name)"), encoding: .utf8)
    }

    private func value(_ key: String, _ locale: String) throws -> String? {
        for line in try strings(locale).split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\"") else { continue }
            guard let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        return nil
    }

    /// SwiftUI `Text(s).font(.system(size:weight:)).kerning(k)` 가 차지하는 실제 폭(pt).
    /// 트레일링 커닝 1회분을 빼지 않는다 — 그만큼 보수적으로 본다.
    private func width(_ s: String, size: CGFloat, weight: UIFont.Weight = .heavy, kern: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        return (s as NSString).size(withAttributes: [.font: font, .kern: kern]).width
    }

    private struct Budget {
        /// 라벨이 들어갈 컨테이너 폭. FreediveCell 은 leading/trailing 6pt 패딩을 이미 뺀 값.
        let cell: CGFloat
        let size: CGFloat
        let kern: CGFloat
        /// 같은 HStack 에 붙는 단위 텍스트(9pt bold) — 있으면 그 폭과 spacing 3pt 를 뺀다.
        var trailingUnit: String? = nil
    }

    /// 단위 최악값. DYN 거리 단위는 m/yd, 페이스 단위는 /50m·/50yd — 넓은 쪽으로 잡는다.
    private static let widestDistanceUnit = "yd"
    private static let widestPaceUnit = "/50yd"

    /// 키 → 가장 좁은 사용처의 예산. 값은 각 페이지의 `.frame(width:)` 에서 왔다.
    private let budgets: [String: Budget] = [
        // 수심 종목 (FreediveDepthPages)
        "freedive.compact.dive_time":  Budget(cell: 78 - 12, size: 10, kern: 0.3),   // DYN 히어로도 78pt
        "freedive.compact.surface":    Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.max_depth":  Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.avg_depth":  Budget(cell: 88 - 12, size: 10, kern: 0.3),
        "freedive.compact.last_dive":  Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.last_max":   Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.last_avg":   Budget(cell: 88 - 12, size: 10, kern: 0.3),
        "freedive.compact.hr":         Budget(cell: 60 - 12, size:  9, kern: 0.3),   // STA/DYN 은 더 넓다
        "freedive.compact.depth":      Budget(cell: 84 - 12, size: 10, kern: 0.3),
        "freedive.compact.dives":      Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "label.temp":                  Budget(cell: 78 - 12, size: 10, kern: 0.3),
        // 정지 종목 (FreediveStaticPages)
        "freedive.compact.hold_time":  Budget(cell: 86, size: 11, kern: 0.4),         // FreediveStatusLabel
        "freedive.compact.last_hold":  Budget(cell: 86, size: 11, kern: 0.4),
        "freedive.compact.start_hr":   Budget(cell: 88 - 12, size: 10, kern: 0.3),
        // 가운데 정렬 헤더가 시스템 시계와 같은 높이(y 19~32)에 있다 — 프레임은 160pt지만 오른쪽 끝이
        //   시계 영역(x ≥ 150)에 닿으면 안 되므로 실효 폭은 중심 102.5 기준 2 × (150 − 102.5) = 95pt.
        //   (2026-09 캡처: de 'NIEDRIGSTE HF' 잉크가 캔버스 x ≈ 145에서 끝났다 — 여유 5pt.)
        "freedive.compact.lowest_hr":  Budget(cell: 95, size: 11, kern: 0.4),
        "freedive.compact.avg_hr":     Budget(cell: 181 - 12, size: 10, kern: 0.3),
        "freedive.compact.holds":      Budget(cell: 181, size: 11, kern: 0.4),
        "freedive.compact.rest_time":  Budget(cell: 181 - 12, size: 10, kern: 0.3),
        "freedive.compact.total_time": Budget(cell: 181 - 12, size: 10, kern: 0.3),
        // 다이나믹 종목 (FreediveDynamicPages)
        "freedive.compact.rep_dist":   Budget(cell: 100, size: 11.5, kern: 0, trailingUnit: widestDistanceUnit),
        "freedive.compact.last_rep":   Budget(cell: 100, size: 11.5, kern: 0, trailingUnit: widestDistanceUnit),
        "freedive.compact.pace":       Budget(cell: 110, size: 11.5, kern: 0, trailingUnit: widestPaceUnit),
        "freedive.compact.last_time":  Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.avg_pace":   Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.laps":       Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.last_laps":  Budget(cell: 78 - 12, size: 10, kern: 0.3),
        "freedive.compact.session":    Budget(cell: 181 - 12, size: 10, kern: 0.3),
        "freedive.compact.best_rep":   Budget(cell: 88 - 12, size: 10, kern: 0.3),
        "freedive.compact.total_laps": Budget(cell: 88 - 12, size: 10, kern: 0.3),
    ]

    private func available(_ b: Budget) -> CGFloat {
        guard let unit = b.trailingUnit else { return b.cell }
        return b.cell - width(unit, size: 9, weight: .bold, kern: 0) - 3
    }

    // MARK: - 폭 계약 (축소 금지)

    func testEveryInstrumentLabelFitsWithoutShrinking() throws {
        var over: [String] = []
        for (key, b) in budgets.sorted(by: { $0.key < $1.key }) {
            let room = available(b)
            for loc in locales {
                let v = try XCTUnwrap(value(key, loc), "\(loc)에 \(key)가 없다")
                let w = width(v, size: b.size, kern: b.kern)
                if w > room {
                    over.append(String(format: "%@[%@] '%@' %.1fpt > 예산 %.1fpt", key, loc, v, w, room))
                }
            }
        }
        XCTAssertTrue(over.isEmpty, """
            계기 라벨이 셀을 넘어 minimumScaleFactor 로 축소된다(오너 조건: 축소 없이 들어갈 것):
            \(over.joined(separator: "\n"))
            더 짧은 표준 축약형이 필요하다. 일반 설명 키를 대신 끼우지 말 것 — 그러면 설명 문구가 짧아진다.
            """)
    }

    /// 축소 금지 계약이 깨졌을 때에도 최소한 8pt는 지키는지 — CLAUDE.md 의 마스크 너머 가독 하한.
    /// (위 테스트가 더 강하므로 여기가 먼저 깨질 일은 없다. 하한이 어디인지 문서로 남기는 쪽이 목적이다.)
    func testNoInstrumentLabelEverRendersBelowTheMaskFloor() throws {
        for (key, b) in budgets {
            let room = available(b)
            for loc in locales {
                let v = try XCTUnwrap(value(key, loc))
                let w = width(v, size: b.size, kern: b.kern)
                let renderedPt = min(1.0, max(0.75, room / w)) * b.size
                XCTAssertGreaterThanOrEqual(renderedPt, 8.0,
                    "\(loc) \(key) = '\(v)' 이 \(renderedPt)pt 로 렌더된다 — 8pt 미만은 마스크 너머로 읽히지 않는다")
            }
        }
    }

    /// 측정 보정: 출시된 `label.ascent_rate` 는 82pt 라벨열에서 8pt 위로 렌더된다(CLAUDE.md 가
    /// 9.3~11pt 로 기록). 이 값이 크게 어긋나면 측정 방식 자체가 현실과 갈라진 것이다.
    func testMeasurementAgreesWithTheShippedAscentRateLabel() throws {
        for loc in locales {
            let v = try XCTUnwrap(value("label.ascent_rate", loc))
            let renderedPt = min(1.0, max(0.75, 82 / width(v, size: 11, kern: 0))) * 11
            XCTAssertGreaterThanOrEqual(renderedPt, 8.0,
                "\(loc) '\(v)' 이 82pt 열에서 \(renderedPt)pt — 출시본은 규칙을 지키므로 측정이 틀렸다")
        }
        // 가장 긴 폴란드어가 실제로 축소되는 쪽(9.3~11pt 범위)인지 — 측정이 무디지 않은지 확인.
        let pl = try XCTUnwrap(value("label.ascent_rate", "pl"))
        let plRendered = min(1.0, max(0.75, 82 / width(pl, size: 11, kern: 0))) * 11
        XCTAssertLessThan(plRendered, 11.0, "pl '\(pl)' 이 축소되지 않는다고 나온다 — 측정이 폭을 과소평가한다")
    }

    // MARK: - 키 존재

    func testCompactKeysExistInEveryLocale() throws {
        for key in budgets.keys where key.hasPrefix("freedive.compact.") {
            for loc in locales {
                XCTAssertNotNil(try value(key, loc), "\(loc)에 \(key)가 없다")
            }
        }
    }

    // MARK: - 분리 유지 — 축약형이 일반 문구를 오염시키지 않는다

    /// 오너 조건: "축약형은 해당 계기/compact UI 전용 key로 분리. 일반 설명 문구까지 짧아지면 안 된다."
    /// 계기가 일반 키를 재사용하면 (a) 폭 예산이 안 맞고 (b) 일반 문구를 줄이고 싶은 압력이 생긴다.
    /// 실제로 `freedive.stat.dives`("Abgeschlossen")를 계기에 끼워 8pt 하한을 깬 적이 있다.
    func testGeneralKeysKeepTheirFullTextAndAreNotUsedByInstruments() throws {
        XCTAssertEqual(try value("freedive.stat.dives", "de"), "Abgeschlossen",
                       "일반 키가 축약형으로 덮였다 — 설명 문구까지 짧아졌다는 뜻이다")
        XCTAssertEqual(try value("label.depth", "es"), "PROFUNDIDAD", "일반 키가 축약형으로 덮였다")
        XCTAssertEqual(try value("freedive.metric.lowest_hr", "en"), "Lowest heart rate",
                       "VoiceOver 용 일반 키가 계기 축약형으로 덮였다")

        let depth = try pageSource("FreediveDepthPages.swift")
        for general in ["\"label.depth\".localized", "\"freedive.stat.dives\".localized"] {
            XCTAssertFalse(depth.contains(general), """
                계기 페이지가 일반 키 \(general) 를 다시 쓴다. 그 키는 문장형이라 계기 셀에서 축소되거나 잘린다 — \
                freedive.compact.* 를 쓰라.
                """)
        }

        for loc in ["de", "es", "fr", "pl", "ru"] {
            let general = try XCTUnwrap(value("freedive.stat.dives", loc))
            let compact = try XCTUnwrap(value("freedive.compact.dives", loc))
            XCTAssertNotEqual(general, compact, "\(loc): 일반 문구가 계기 축약형과 같아졌다")
        }
    }

    // MARK: - 코드가 실제로 키를 쓰는가 (세 종목 전부)

    /// 한 종목만 고치면 같은 앱 안에서 수심 페이지는 독일어, 정지·다이나믹 페이지는 영어가 된다 —
    /// 2.0.1 감사 발견은 수심 페이지만 지목했지만 결함은 세 파일 모두에 있었다.
    func testEveryDisciplinePageUsesTheKeysInsteadOfEnglishLiterals() throws {
        let expected: [String: [String]] = [
            "FreediveDepthPages.swift": ["dive_time", "surface", "max_depth", "avg_depth", "last_dive",
                                         "last_max", "last_avg", "hr", "depth", "dives"],
            "FreediveStaticPages.swift": ["hold_time", "last_hold", "hr", "start_hr", "lowest_hr", "avg_hr",
                                          "holds", "rest_time", "total_time"],
            "FreediveDynamicPages.swift": ["rep_dist", "last_rep", "dive_time", "last_time", "avg_pace", "hr",
                                           "laps", "last_laps", "pace", "session", "best_rep", "total_laps"],
        ]
        for (file, keys) in expected {
            let src = try pageSource(file)
            for k in keys {
                XCTAssertTrue(src.contains("\"freedive.compact.\(k)\".localized"), "\(file) 가 freedive.compact.\(k) 를 쓰지 않는다")
            }
            // 주석을 뺀 코드에 대문자 영어 라벨 리터럴이 남아 있으면 안 된다.
            // "FREEDIVE" 는 statusText 의 기본값으로, 페이저가 항상 지역화된 값을 넘기는 폴백이다.
            let code = src.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            let pattern = try NSRegularExpression(pattern: "\"([A-Z][A-Z .]{1,20})\"")
            for line in code where !line.contains(".localized") {
                let s = String(line)
                for m in pattern.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                    let lit = (s as NSString).substring(with: m.range(at: 1))
                    guard lit != "FREEDIVE" else { continue }
                    XCTFail("\(file) 에 영어 하드코딩 계기 라벨이 남아 있다: \"\(lit)\" — \(s.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
    }

    /// 셀 밖의 단독 헤더 Text 는 FreediveCell 의 lineLimit 을 물려받지 않는다. 번역이 길어지면
    /// 두 줄로 꺾여 아래 큰 숫자를 밀어낸다(CLAUDE.md: 계기 행의 모든 Text 는 lineLimit(1)).
    func testStandaloneHeaderLabelsNeverWrap() throws {
        let sites: [(String, String)] = [
            ("FreediveStaticPages.swift", "freedive.compact.lowest_hr"),
            ("FreediveStaticPages.swift", "freedive.compact.holds"),
            ("FreediveDynamicPages.swift", "freedive.compact.rep_dist"),
            ("FreediveDynamicPages.swift", "freedive.compact.pace"),
        ]
        for (file, key) in sites {
            let lines = try pageSource(file).components(separatedBy: "\n")
            let i = try XCTUnwrap(lines.firstIndex { $0.contains("Text(") && $0.contains("\"\(key)\".localized") },
                                  "\(file) 에서 \(key) 헤더 Text 를 찾지 못했다")
            let modifiers = lines[(i + 1)..<min(lines.count, i + 7)].joined(separator: "\n")
            XCTAssertTrue(modifiers.contains(".lineLimit(1)"), "\(file) 의 \(key) 헤더에 lineLimit(1) 이 없다 — 긴 로케일에서 줄바꿈된다")
        }
    }
}
