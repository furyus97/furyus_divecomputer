//
//  SurfaceWidgetLocalizationTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 위젯(NoFlyWidget)·컴플리케이션(DiveCoreComplications) 문자열 계약.
//   L1 뷰가 쓰는 모든 키가 두 익스텐션의 14개 로케일에 있다(런처 키는 워치에만). 빠지면 키 이름이 잠금화면에 뜬다.
//   L2 형식 지정자(%@, %d)의 개수·종류가 영어와 같다.
//   L3 '비행 가능/비행 안전' 판정 문구가 어느 로케일에도 없다 — 표시하는 것은 '최소 대기 종료'다.
//   L4 새 키는 파일 끝 `/* 2.2 lane E */` 아래에 있다. Live Activity의 옛 판정 키는 지워졌다.
//   L5 짝을 이루는 문구(대기 중 'Ends %@' ↔ 종료 'Ended at %@' 등)는 어느 로케일에서도 같은 문자열이 아니다 —
//      번역이 둘을 같게 만들면 코드의 분기는 남아도 화면에서 구분이 사라진다(ja '%@に終了'가 둘 다였다).
//

import XCTest
@testable import DiveComputer

final class SurfaceWidgetLocalizationTests: XCTestCase {

    static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func strings(_ dir: String, _ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("\(dir)/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(dir)/\(loc) 파싱 실패")
    }

    private func raw(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func codeLines(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func matches(_ pattern: String, in s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: pattern)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { String(s[$0]) }
        }
    }

    /// 공유 코드가 조회하는 키(`"widget.…"` 리터럴). 상태 문구 키는 순수 매핑(SurfaceWidgetSnapshot.swift의
    ///   `SurfaceWidgetLogic.presentation`)에, 제목·단위·런처 키는 뷰에 있으므로 두 파일을 함께 읽는다.
    private func sharedViewKeys() throws -> Set<String> {
        let src = codeLines(try raw("SurfaceWidgetKit/SurfaceWidgetViews.swift"))
            + "\n" + codeLines(try raw("SurfaceWidgetKit/SurfaceWidgetSnapshot.swift"))
        return Set(matches(#""(widget\.[a-z0-9_.]+)""#, in: src))
    }

    /// Live Activity가 조회하는 키(`nfL("…")`, 삼항의 두 문자열 포함).
    private func liveActivityKeys() throws -> Set<String> {
        let src = codeLines(try raw("NoFlyWidget/NoFlyLiveActivityWidget.swift"))
        var keys = Set(matches(#"nfL\("([^"]+)"\)"#, in: src))
        let ternary = try! NSRegularExpression(pattern: #"nfL\([^")]*\?\s*"([^"]+)"\s*:\s*"([^"]+)"\)"#)
        for m in ternary.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
            for i in 1...2 { if let r = Range(m.range(at: i), in: src) { keys.insert(String(src[r])) } }
        }
        return keys
    }

    // MARK: - L1

    func testL1_everyKeyTheViewsUseExistsInBothExtensionsInAll14Locales() throws {
        let shared = try sharedViewKeys()
        XCTAssertGreaterThanOrEqual(shared.count, 20, "키 추출이 비었다 — 패턴이 깨졌는지 확인")
        let launcher = shared.filter { $0.hasPrefix("widget.launcher.") }
        XCTAssertEqual(launcher.count, 3)
        var missing: [String] = []
        for loc in Self.locales {
            let ios = try strings("NoFlyWidget", loc)
            let watch = try strings("DiveCoreComplications", loc)
            for key in shared {
                if !key.hasPrefix("widget.launcher."), ios[key] == nil { missing.append("NoFlyWidget/\(loc): \(key)") }
                if watch[key] == nil { missing.append("DiveCoreComplications/\(loc): \(key)") }
            }
        }
        XCTAssertTrue(missing.isEmpty, "빠진 키: \(missing)")
    }

    func testL1_everyLiveActivityKeyExistsInAll14Locales() throws {
        let keys = try liveActivityKeys()
        XCTAssertTrue(keys.isSuperset(of: ["MIN. WAIT ENDS IN", "MIN. WAIT ENDED", "MIN. ENDED", "MIN. WAIT ENDS", "NO FLY"]),
                      "추출된 키: \(keys.sorted())")
        var missing: [String] = []
        for loc in Self.locales {
            let s = try strings("NoFlyWidget", loc)
            for k in keys where s[k] == nil { missing.append("\(loc): \(k)") }
        }
        XCTAssertTrue(missing.isEmpty, "Live Activity 키 누락 — 영어 키가 그대로 뜬다: \(missing)")
    }

    // MARK: - L2

    func testL2_formatSpecifiersMatchEnglish() throws {
        func specs(_ v: String) -> [String] {
            matches(#"(%(?:\d+\$)?[@d])"#, in: v).map { $0.replacingOccurrences(of: #"\d+\$"#, with: "", options: .regularExpression) }
        }
        for dir in ["NoFlyWidget", "DiveCoreComplications"] {
            let en = try strings(dir, "en")
            for loc in Self.locales {
                let s = try strings(dir, loc)
                for (key, enValue) in en where key.hasPrefix("widget.") {
                    guard let v = s[key] else { continue }
                    XCTAssertEqual(specs(v).sorted(), specs(enValue).sorted(), "\(dir)/\(loc) \(key): '\(v)'")
                }
            }
        }
    }

    // MARK: - L3

    func testL3_noLocaleSaysFlyingIsSafeOrPermitted() throws {
        let banned = ["FLY OK", "FLIGHT SAFE", "SAFE TO FLY", "safe to fly", "비행 가능", "飛行可能", "可以飞行", "可以飛行",
                      "可飞时间", "可飛時間", "Flug OK", "FLUGSICHER", "Vol OK", "VOL SÛR", "Vuelo OK", "VOLAR SEGURO",
                      "Volo OK", "VOLO SICURO", "Vliegen OK", "VEILIG VLIEGEN", "Lot OK", "BEZPIECZNEGO LOTU",
                      "Voo OK", "VOO SEGURO", "Можно лететь", "БЕЗОПАСНОГО ПОЛЁТА", "Uçuş serbest", "GÜVENLİ UÇUŞ",
                      "安全飞行", "安全飛行", "FLY AT", "VOLAR A", "VOLO ALLE", "VLIEGEN OM", "LOT O", "VOAR ÀS", "ВЫЛЕТ В"]
        var hits: [String] = []
        for dir in ["NoFlyWidget", "DiveCoreComplications"] {
            for loc in Self.locales {
                let text = try raw("\(dir)/\(loc).lproj/Localizable.strings")
                for b in banned where text.contains(b) { hits.append("\(dir)/\(loc): \(b)") }
            }
        }
        XCTAssertTrue(hits.isEmpty, "비행 가능·안전 판정 문구가 남아 있다: \(hits)")
    }

    /// '최소 대기 없음'은 허가로 읽힌다 — 3 m 미만 무감압 다이브는 NoFlyEngine에서 빠지므로 방금 끝난 2.9 m·45분
    ///   다이브 바로 위에 'No minimum wait'가 떴다. 이 상태가 말하는 것은 '기록된 대기가 없다'이다.
    ///   옛 번역(정확히 같은 값)을 로케일마다 금지한다 — 부분 문자열로 막으면 새 문구('기록된 최소 대기 없음')도 걸린다.
    func testL3_noneStateSaysNothingWasRecordedNotThatNoWaitIsNeeded() throws {
        let old: Set<String> = ["No minimum wait", "No min. wait", "Keine Mindestzeit", "Sin espera mínima", "Sin espera mín.",
                                "Aucune attente min.", "Aucune attente minimale", "Nessuna attesa min.", "最小待機なし",
                                "최소 대기 없음", "Geen min. wachttijd", "Brak min. czasu", "Sem espera mín.",
                                "Нет мин. ожидания", "Нет мин. ожид.", "Min. bekleme yok", "无最短等待", "無最短等待"]
        var hits: [String] = []
        for dir in ["NoFlyWidget", "DiveCoreComplications"] {
            for loc in Self.locales {
                let s = try strings(dir, loc)
                for key in ["widget.min_wait.none", "widget.inline.min_wait_none"] {
                    let v = try XCTUnwrap(s[key], "\(dir)/\(loc) \(key) 없음").trimmingCharacters(in: .whitespaces)
                    if old.contains(v) { hits.append("\(dir)/\(loc) \(key): '\(v)'") }
                }
                let text = try raw("\(dir)/\(loc).lproj/Localizable.strings")
                if text.contains("No minimum wait") { hits.append("\(dir)/\(loc): No minimum wait") }
            }
        }
        XCTAssertTrue(hits.isEmpty, "'대기 없음'(허가처럼 읽힘)이 남아 있다: \(hits)")
        // 영어 원문은 '기록'을 말한다 — 다른 로케일의 번역 기준.
        let en = try strings("NoFlyWidget", "en")
        XCTAssertEqual(en["widget.min_wait.none"], "No wait recorded")
        XCTAssertEqual(en["widget.inline.min_wait_none"], "No min. wait recorded")
    }

    // MARK: - L4

    func testL4_newKeysLiveUnderTheLaneHeaderAndOldVerdictKeysAreGone() throws {
        for loc in Self.locales {
            let ios = try raw("NoFlyWidget/\(loc).lproj/Localizable.strings")
            let header = try XCTUnwrap(ios.range(of: "/* 2.2 lane E */"), "\(loc): lane E 머리말 없음")
            for key in ["\"widget.min_wait.title\"", "\"MIN. WAIT ENDS IN\"", "\"MIN. ENDED\""] {
                let r = try XCTUnwrap(ios.range(of: key), "\(loc): \(key) 없음")
                XCTAssertGreaterThan(r.lowerBound, header.lowerBound, "\(loc): \(key)가 머리말 위에 있다")
            }
            for old in ["\"TIME UNTIL FLIGHT SAFE\"", "\"FLY OK\"", "\"FLY AT\""] {
                XCTAssertFalse(ios.contains(old), "\(loc): 옛 판정 키 \(old)가 남아 있다")
            }
            let watch = try raw("DiveCoreComplications/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(watch.contains("/* 2.2 lane E */"), "\(loc): 컴플리케이션 파일에 머리말 없음")
        }
    }

    /// 같은 키는 두 익스텐션에서 같은 번역이어야 한다 — 폰 위젯과 워치 컴플리케이션이 같은 상태를 다르게 부르지 않는다.
    func testL4_sharedKeysReadTheSameOnPhoneAndWatch() throws {
        var diffs: [String] = []
        for loc in Self.locales {
            let ios = try strings("NoFlyWidget", loc)
            let watch = try strings("DiveCoreComplications", loc)
            for (k, v) in watch where k.hasPrefix("widget.") && !k.hasPrefix("widget.launcher.") {
                if ios[k] != v { diffs.append("\(loc) \(k): '\(ios[k] ?? "nil")' vs '\(v)'") }
            }
        }
        XCTAssertTrue(diffs.isEmpty, "\(diffs)")
    }

    // MARK: - L5

    func testL5_pairedPhrasesStayDistinctInEveryLocale() throws {
        let pairs = [("widget.min_wait.ends_fmt", "widget.min_wait.ended_at_fmt"),      // 대기 중 세부 ↔ 종료 세부
                     ("widget.min_wait.ended", "widget.min_wait.none"),                 // 종료 ↔ 기록 없음
                     ("widget.inline.min_wait", "widget.inline.min_wait_ended"),
                     ("widget.inline.min_wait_ended", "widget.inline.min_wait_none")]
        var same: [String] = []
        for dir in ["NoFlyWidget", "DiveCoreComplications"] {
            for loc in Self.locales {
                let s = try strings(dir, loc)
                for (a, b) in pairs {
                    let va = try XCTUnwrap(s[a], "\(dir)/\(loc) \(a) 없음")
                    let vb = try XCTUnwrap(s[b], "\(dir)/\(loc) \(b) 없음")
                    if va == vb { same.append("\(dir)/\(loc): \(a) = \(b) = '\(va)'") }
                }
            }
        }
        XCTAssertTrue(same.isEmpty, "짝 문구가 같은 문자열이다 — 화면에서 상태가 구분되지 않는다: \(same)")
    }
}
