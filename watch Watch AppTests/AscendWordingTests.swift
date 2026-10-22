//
//  AscendWordingTests.swift
//  watch Watch AppTests
//
//  2.2 통합 w2 — 오너 결정 2026-09-27 §3의 문구 규칙("ASCEND" 금지 — 감압 다이빙에서 무조건 상승하라는 뜻으로 읽히는
//  문구는 쓰지 않는다, 감압 의무가 있는데 정지를 무시하고 올라가라는 문구는 절대 표시 금지)을 CNS 밖의 워치 경보에도 적용한다.
//  문구만 바꿨다 — 경보 규칙·조건·레벨·햅틱은 그대로다.
//
//   · alarm.ndl_zero(NDL ≤ 1분, 감압 전): 'NDL ZERO — ASCEND NOW' → 사실(NDL 0, 감압 시작)과 정지 안내. NDL 0은 감압 의무가
//     막 생기는 순간이라 '지금 상승'은 곧 생길 정지를 무시하라는 말로 읽힌다.
//   · alarm.depth_sensor_limit(39.5 m 치명) · alarm.depth_limit_fmt(V5 원인 칩): 'ASCEND' → 'REDUCE DEPTH' 계열.
//   · recovery.no_sensor_ascend(센서 상실 hold · 일시적 'NO DEPTH SENSOR' 화면): '백업 컴퓨터로 안전하게 상승' → '백업
//     컴퓨터로 전환해 정지를 포함해 그것을 따르라'. 그 순간 이 앱은 수심도 감압 상태도 모른다 — 백업이 정지를 안다.
//
//  고정하는 것: 네 키가 14개 로케일 어디에서도 상승 동사를 갖지 않는다. 두 번들(워치·아이폰)과 두 위젯 번들의 영어 문자열에서
//  'ascend' 계열이 남은 키는 검토한 목록(정지로 한정된 지시·도달 불가 코드·사후 계획 조언·부정문·서술어)뿐이다. 형식 지정자와
//  단위 토큰 규칙(WatchUnitConversionTests와 같은 %@ 수)이 유지된다. 폭은 워치 런타임 UIFont로 잰다 — 클래식 상단 배너
//  (10pt heavy rounded, 두 줄, 바닥 0.8 = 8pt), V5 원인 칩(9pt heavy, 자간 0.2, 102pt 줄 − 좌우 5), hold 화면 본문
//  (13pt semibold, 세 줄). 종료 확인창의 알람 줄은 기존 Audit21W1 테스트가 같은 키로 잰다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class AscendWordingTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    /// 로케일별 '상승하라' 계열(CnsStringsTests와 같은 목록 + 이번에 걷어 낸 말).
    private let ascendWords: [String: [String]] = [
        "en": ["ASCEND"], "ko": ["상승"], "ja": ["浮上"], "zh-Hans": ["上升"], "zh-Hant": ["上升"],
        "de": ["AUFTAUCHEN", "AUFSTEIGEN", "TAUCHE SICHER AUF"], "es": ["ASCIENDE", "ASCENDER", "SUBE"],
        "fr": ["REMONTEZ", "REMONTER"], "it": ["RISALI", "RISALIRE"], "nl": ["STIJG OP", "OPSTIJGEN", "STIJGEN"],
        "pl": ["WYNURZ"], "pt-BR": ["SUBA", "SUBIR"], "ru": ["ВСПЛЫВ", "ВСПЛЫТИЕ"], "tr": ["ÇIKIN", "ÇIK↑", "YÜKSEL", "GÜVENLE ÇIK"],
    ]

    /// 이번에 고친 키.
    private let rewordedKeys = ["alarm.ndl_zero", "alarm.depth_sensor_limit", "alarm.depth_limit_fmt", "recovery.no_sensor_ascend"]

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

    private func table(_ bundle: String, _ locale: String) throws -> [String: String] {
        let text = try source("\(bundle)/\(locale).lproj/Localizable.strings")
        var out: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\""), let mid = line.range(of: "\" = \""),
                  let end = line.range(of: "\";", options: .backwards), mid.upperBound <= end.lowerBound else { continue }
            out[String(line[line.index(after: line.startIndex)..<mid.lowerBound])] =
                String(line[mid.upperBound..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }
        return out
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        try XCTUnwrap(try table("watch Watch App", locale)[key], "\(locale): \(key) 없음")
    }

    private func font(_ size: CGFloat, _ weight: UIFont.Weight, design: UIFontDescriptor.SystemDesign? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let design, let d = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f, .kern: kern]).width
    }

    private func symbolWidth(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight) throws -> CGFloat {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size.width
    }

    /// 탐욕 줄바꿈 줄 수(Audit21W1과 같은 규칙). 공백 없는 CJK는 글자 단위. 한 토큰이 폭보다 넓으면 nil.
    private func lineCount(_ text: String, _ f: UIFont, width limit: CGFloat, locale: String) -> Int? {
        var lines = 0
        for paragraph in text.components(separatedBy: "\n") {
            let tokens: [String] = cjk.contains(locale) ? paragraph.map(String.init)
                                                        : paragraph.split(separator: " ").map(String.init)
            let joiner = cjk.contains(locale) ? "" : " "
            var current = ""
            lines += 1
            for t in tokens {
                if width(t, f) > limit { return nil }
                let candidate = current.isEmpty ? t : current + joiner + t
                if width(candidate, f) <= limit { current = candidate } else { lines += 1; current = t }
            }
        }
        return lines
    }

    /// 경보 문구의 %@를 가장 긴 실제 값(피트 한계 토큰 '131FT')으로 채운다.
    private func filled(_ s: String) -> String {
        s.replacingOccurrences(of: "%@", with: "131FT")
    }

    // MARK: - 1. 상승 동사

    func testTheRewordedAlarmsCarryNoAscendVerbInAnyLocale() throws {
        for loc in locales {
            for key in rewordedKeys {
                let upper = try value(key, loc).uppercased()
                for w in (ascendWords[loc] ?? []) + ["ASCEND"] {
                    XCTAssertFalse(upper.contains(w.uppercased()), "\(loc) \(key) '\(upper)': '\(w)' — 무조건 상승으로 읽힌다(§3)")
                }
            }
            // 사실을 말한다: NDL 0 문구는 'NDL'과 0으로 시작하고, 수심 한계 두 문구는 한계 값을 싣는다(ko 배너는 원래 값 없음).
            XCTAssertTrue(try value("alarm.ndl_zero", loc).hasPrefix("NDL 0 — "), "\(loc): NDL 0이라는 사실이 앞에 없다")
            XCTAssertTrue(try value("alarm.depth_limit_fmt", loc).hasPrefix("%@ "), "\(loc): 칩이 한계 값으로 시작하지 않는다")
        }
        XCTAssertEqual(try value("alarm.ndl_zero", "en"), "NDL 0 — DECO STARTS · FOLLOW STOPS")
        XCTAssertEqual(try value("alarm.depth_sensor_limit", "en"), "GAUGE LIMIT %@ — REDUCE DEPTH · USE BACKUP")
        XCTAssertEqual(try value("alarm.depth_limit_fmt", "en"), "%@ SHALLOWER")
        XCTAssertEqual(try value("recovery.no_sensor_ascend", "en"), "Switch to your backup computer and follow it, including any stops.")
    }

    /// 네 번들의 영어 문자열에서 'ascend' 계열이 남은 키는 검토한 목록뿐이다. 새 문자열이 상승을 지시하면 여기서 멈춘다.
    func testEveryRemainingAscendWordIsAReviewedException() throws {
        let reviewed: [String: Set<String>] = [
            // 부정문 — 천장 위에서 '상승 금지'.
            // 정지로 한정된 지시 — 정지보다 깊을 때 '정지 수심까지'(deco.ascend_to_fmt, 감압 카드). 정지를 따르라는 말이다.
            // 도달 불가 — instr.ascend_to_*는 safetyStopView/decoStopView에서만 쓰이고 두 뷰는 어디서도 그려지지 않는다(아래에서 확인).
            // 사후 계획 조언(분석 리포트) · VoiceOver 서술어.
            "watch Watch App": ["alarm.ceiling_violation", "deco.ascend_to_fmt", "instr.ascend_to_5m", "instr.ascend_to_fmt",
                                "analysis.rec.ndl_approach", "a11y.ascending"],
            "DiveComputer": ["analysis.rec.ndl_approach"],
            "NoFlyWidget": [], "DiveCoreComplications": [],
        ]
        let re = try NSRegularExpression(pattern: #"\bascend"#, options: [.caseInsensitive])
        for (bundle, allowed) in reviewed {
            let t = try table(bundle, "en")
            XCTAssertGreaterThan(t.count, 20, "\(bundle): 문자열을 읽지 못했다 — 이 검사가 아무것도 안 한다")
            let hits = Set(t.filter { re.firstMatch(in: $0.value, range: NSRange($0.value.startIndex..., in: $0.value)) != nil }.keys)
            XCTAssertEqual(hits, allowed, "\(bundle): 검토하지 않은 상승 문구 — \(hits.subtracting(allowed).sorted()) / 사라진 예외 \(allowed.subtracting(hits).sorted())")
        }
        XCTAssertEqual(try value("alarm.ceiling_violation", "en"), "CEILING — DO NOT ASCEND")

        // 도달 불가 예외가 계속 도달 불가인지 — 두 뷰를 누가 그리기 시작하면 이 예외를 다시 검토해야 한다.
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        for name in ["safetyStopView", "decoStopView"] {
            XCTAssertEqual(view.components(separatedBy: name).count - 1, 1, "\(name)가 그려진다 — instr.ascend_to_* 문구를 다시 검토하라")
        }
    }

    // MARK: - 2. 형식·단위(문구만 바뀌었다)

    func testFormatSpecifiersAndUnitTokensAreKept() throws {
        let literals = ["40M", "40М", "40米", "40 m", "131", "5M"]
        for loc in locales {
            let ndl = try value("alarm.ndl_zero", loc)
            XCTAssertFalse(ndl.contains("%"), "\(loc): NDL 0 문구에 형식 지정자가 생겼다 — 규칙 문구는 수심 한계만 포맷된다")
            let chip = try value("alarm.depth_limit_fmt", loc)
            XCTAssertEqual(chip.components(separatedBy: "%@").count - 1, 1, "\(loc): 칩의 %@ 수")
            XCTAssertEqual(chip.components(separatedBy: "%").count - 1, 1, "\(loc): 칩에 다른 지정자가 있다")
            XCTAssertTrue(String(format: chip, "131FT").contains("131FT"))
            let limit = try value("alarm.depth_sensor_limit", loc)
            XCTAssertEqual(limit.components(separatedBy: "%@").count - 1, loc == "ko" ? 0 : 1, "\(loc): 배너의 %@ 수(ko는 원래 값 없음)")
            for key in rewordedKeys {
                for lit in literals { XCTAssertFalse(try value(key, loc).contains(lit), "\(loc) \(key): 미터 값 '\(lit)'이 글자로 남았다") }
            }
        }
        // 조립·해석 경로는 그대로다: 칩은 AlarmDepthText 토큰으로, 배너는 활성화 시점에 채운다.
        XCTAssertEqual(AlarmDepthText.resolve("GAUGE LIMIT %@ — REDUCE DEPTH · USE BACKUP", type: .depthLimit, unit: .feet),
                       "GAUGE LIMIT 131FT — REDUCE DEPTH · USE BACKUP")
        XCTAssertEqual(AlarmDepthText.resolve("NDL 0 — DECO STARTS · FOLLOW STOPS", type: .ndl, unit: .feet),
                       "NDL 0 — DECO STARTS · FOLLOW STOPS")
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(view.contains("return (\"gauge\", String(format: \"alarm.depth_limit_fmt\".localized, limitText))"))
        let engine = compact(try source("watch Watch App/AlarmEngine.swift"))
        for key in ["alarm.ndl_zero", "alarm.depth_sensor_limit_near", "alarm.depth_sensor_limit"] {
            XCTAssertEqual(engine.components(separatedBy: "message: \"\(key)\".localized,").count - 1, 1, "\(key) 규칙이 사라졌거나 둘이 됐다")
        }
    }

    // MARK: - 3. 폭(워치 런타임 UIFont)

    /// 클래식 상단 배너: 10pt heavy rounded, lineLimit(2), minimumScaleFactor(0.8) — 바닥 8pt에서 두 줄 안(잘림 없음).
    ///   글자 폭 = 205 − 바깥 여백 6×2 − 안 여백 8×2 − 아이콘 − 간격 4 − (확인 표시가 있을 때) 간격 4×2 + 체크 아이콘.
    func testClassicBannerFitsTwoLinesAtTheEightPointFloor() throws {
        let icon = try symbolWidth("exclamationmark.triangle.fill", 9, .bold)
        let check = try symbolWidth("checkmark", 8, .bold)
        let row = 205 - 12 - 16 - icon - 4 - (4 + 4 + check)
        let floorFont = font(10 * 0.8, .heavy, design: .rounded)
        let fullFont = font(10, .heavy, design: .rounded)
        var report: [String] = []
        for loc in locales {
            for key in ["alarm.ndl_zero", "alarm.depth_sensor_limit", "alarm.depth_sensor_limit_near"] {
                let text = filled(try value(key, loc))
                let n = try XCTUnwrap(lineCount(text, floorFont, width: row, locale: loc), "\(loc) \(key): 한 단어가 배너보다 넓다")
                XCTAssertLessThanOrEqual(n, 2, "\(loc) \(key) '\(text)': 8pt에서도 \(n)줄 — 잘린다")
                let full = lineCount(text, fullFont, width: row, locale: loc)
                if full == nil || full! > 2 { report.append("\(loc) \(key) 10pt \(full.map(String.init) ?? "-")줄") }
            }
        }
        // 배너는 넘치는 만큼 두 번째 줄로 흡수하고 축소는 마지막 수단이다(DiveMainView 주석) — 이번 문구는 10pt 그대로 두 줄 안이다.
        XCTAssertEqual(report, [], "10pt에서 두 줄을 넘어 축소되는 배너: \(report)")
        print("AscendWordingTests classic banner row \(row)pt")
    }

    /// V5 원인 칩: 9pt heavy, 자간 0.2, 좌우 5 → 글자 폭 ≤ 92pt(12자 초과면 아이콘을 뺀다), 12자 이하면 92 − 아이콘 − 3.
    ///   미터 토큰('40M')은 축소 없이(9pt 그대로) 들어가야 한다. 피트 토큰('131FT')은 칩의 설계 바닥 minimumScaleFactor(0.9)
    ///   = 8.1pt(8pt 하한 위)까지 줄어들 수 있다 — es·pt-BR 'MENOS PROF.'가 94pt로 그 경우다(≈ 8.8pt로 그려진다, 잘림 없음).
    func testTheV5ChipCodeFitsWithoutTruncation() throws {
        let f = font(9, .heavy)
        let icon = try symbolWidth("gauge", 9, .bold)
        var shrunk: [String] = []
        for loc in locales {
            for token in ["40M", "131FT"] {
                let code = String(format: try value("alarm.depth_limit_fmt", loc), token)
                let budget: CGFloat = code.count <= 12 ? 92 - icon - 3 : 92
                let w = width(code, f, kern: 0.2)
                if token == "40M" {
                    XCTAssertLessThanOrEqual(w, budget, "\(loc) '\(code)': \(w)pt > \(budget)pt — 미터 칩이 줄어든다")
                }
                XCTAssertLessThanOrEqual(w * 0.9, budget, "\(loc) '\(code)': 8.1pt에서도 \(w * 0.9)pt > \(budget)pt — 잘린다")
                if w > budget { shrunk.append("\(loc) \(code) \(String(format: "%.1f", 9 * budget / w))pt") }
            }
        }
        XCTAssertLessThanOrEqual(shrunk.count, 2, "피트 칩이 줄어드는 로케일이 늘었다: \(shrunk)")
        print("AscendWordingTests chip shrink (feet): \(shrunk)")
    }

    /// 센서 상실 hold 화면 본문: 13pt semibold, lineLimit(3), 좌우 8 → 189pt 안 세 줄(축소 없이).
    func testTheSensorLostInstructionFitsTheHoldScreen() throws {
        let f = font(13, .semibold)
        var most = (loc: "", lines: 0)
        for loc in locales {
            let text = try value("recovery.no_sensor_ascend", loc)
            let n = try XCTUnwrap(lineCount(text, f, width: 205 - 16, locale: loc), "\(loc): 한 단어가 화면보다 넓다")
            XCTAssertLessThanOrEqual(n, 3, "\(loc) '\(text)': 13pt에서 \(n)줄 — hold 화면(lineLimit 3)이 줄이거나 자른다")
            if n > most.lines { most = (loc, n) }
        }
        print("AscendWordingTests hold body most lines: \(most)")
        // 두 화면이 같은 키를 쓴다(센서 상실 hold · 일시적 'NO DEPTH SENSOR').
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(view.components(separatedBy: "Text(\"recovery.no_sensor_ascend\".localized)").count - 1, 2)
    }
}
