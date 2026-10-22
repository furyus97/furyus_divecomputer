//
//  FeedbackWatchDiagnosticsDisclosureTests.swift
//  DiveComputerTests
//
//  피드백 첨부(divecore_diag.txt)에 실리는 'Watch' 블록을 사용자가 보내기 전에 읽는 모든 곳이 말한다.
//
//    [1] 고지 문구(feedback.diagnostics_explainer) 14개 로케일이 Apple Watch 모델·watchOS·수심 센서·워크아웃 진단을 말한다.
//        fr은 'iOS'만 말하지 않는다.
//    [2] 진단 미리보기에 워치 줄이 있다 — 블록이 실리면 모델·watchOS와 진단 줄, 없으면 '아직 없음'. 첨부와 같은 저장본을 읽는다.
//        미리보기 줄은 자르지 않는다.
//    [3] previewSummary는 블록이 'Watch: unknown'일 때만 nil이다.
//    [4] 개인정보처리방침 1.7(한·영)과 심사 노트가 같은 내용을 말한다.
//    [5] 웹사이트 문의 페이지(contact.html)의 '앱에서 피드백' 카드도 첨부에 워치 진단 요약이 들어간다고 말한다(한·영).
//
//  소스 계약은 SourceContractText로 주석을 지운 본문에서 본다. 인자 없는 테스트 메서드만 둔다 — #filePath는 헬퍼에만.
//

import XCTest
@testable import DiveComputer

@MainActor
final class FeedbackWatchDiagnosticsDisclosureTests: XCTestCase {

    typealias P = PairedWatchDepthDiagnostics

    static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // 로케일별 '수심 센서'와 '워크아웃' — 고지 문구와 미리보기 진단 줄이 둘 다 말해야 한다.
    static let sensorAndWorkoutTerms: [String: [String]] = [
        "en": ["depth sensor", "workout"],
        "ko": ["수심 센서", "워크아웃"],
        "ja": ["水深センサー", "ワークアウト"],
        "zh-Hans": ["深度传感器", "体能训练"],
        "zh-Hant": ["深度感測器", "體能訓練"],
        "de": ["Tiefensensor", "Training"],
        "fr": ["capteur de profondeur", "entraînement"],
        "es": ["sensor de profundidad", "entrenamiento"],
        "it": ["sensore di profondità", "allenamento"],
        "pt-BR": ["sensor de profundidade", "treino"],
        "nl": ["dieptesensor", "training"],
        "pl": ["czujnika głębokości", "treningu"],
        "ru": ["датчика глубины", "тренировки"],
        "tr": ["derinlik sensörü", "antrenman"],
    ]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func raw(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func strings(_ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(loc) 파싱 실패")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "찾지 못했다: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "찾지 못했다: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func collapsed(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func data(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    // MARK: - [1] 고지 문구

    func testEveryLocaleExplainerNamesTheWatchItems() throws {
        var missing: [String] = []
        for loc in Self.locales {
            let text = try XCTUnwrap(try strings(loc)["feedback.diagnostics_explainer"], "\(loc) 고지 문구 없음")
            let terms = ["Apple Watch", "watchOS"] + (try XCTUnwrap(Self.sensorAndWorkoutTerms[loc]))
            for term in terms where text.range(of: term, options: .caseInsensitive) == nil {
                missing.append("\(loc): \(term)")
            }
        }
        XCTAssertTrue(missing.isEmpty, "보내기 전에 읽는 고지 문구가 첨부되는 워치 진단을 말하지 않는다: \(missing)")
        let fr = try XCTUnwrap(try strings("fr")["feedback.diagnostics_explainer"])
        XCTAssertFalse(fr.contains("version d'iOS"), "fr 고지 문구가 OS를 iOS로만 말한다 — watchOS 정보도 첨부된다")
    }

    // MARK: - [2] 미리보기

    func testThePreviewRowKeysExistInEveryLocale() throws {
        var problems: [String] = []
        for loc in Self.locales {
            let s = try strings(loc)
            if s["feedback.diag_watch"] != "Apple Watch" { problems.append("\(loc): feedback.diag_watch") }
            if (s["feedback.diag_watch_none"] ?? "").isEmpty { problems.append("\(loc): feedback.diag_watch_none") }
            let sensor = s["feedback.diag_watch_sensor"] ?? ""
            for term in try XCTUnwrap(Self.sensorAndWorkoutTerms[loc])
            where sensor.range(of: term, options: .caseInsensitive) == nil {
                problems.append("\(loc): feedback.diag_watch_sensor에 '\(term)' 없음")
            }
        }
        XCTAssertTrue(problems.isEmpty, "미리보기 워치 줄의 문자열이 빠졌다: \(problems)")
    }

    func testThePreviewDrawsTheWatchRowsFromTheAttachedSnapshot() throws {
        let src = SourceContractText.compact(try raw("DiveComputer/FeedbackView.swift"))
        let preview = try slice(src, from: "private var diagnosticPreview: some View {",
                                to: "private func diagnosticRow(_ bullet: String, _ text: String) -> some View {")
        XCTAssertTrue(preview.contains("if let watchSummary = PairedWatchDepthDiagnostics.previewSummary(PairedWatchDepthDiagnostics.load()) {"),
                      "미리보기가 첨부와 같은 워치 진단 저장본을 읽지 않는다")
        XCTAssertTrue(preview.contains("\"feedback.diag_watch\".localized + \": \" + watchSummary"),
                      "미리보기에 워치 모델·watchOS 줄이 없다")
        XCTAssertTrue(preview.contains("diagnosticRow(\"•\", \"feedback.diag_watch_sensor\".localized)"),
                      "미리보기에 수심 센서·워크아웃 진단 줄이 없다")
        XCTAssertTrue(preview.contains("} else { diagnosticRow(\"•\", \"feedback.diag_watch\".localized + \": \" + \"feedback.diag_watch_none\".localized) }"),
                      "워치 진단이 없을 때 미리보기가 그렇다고 말하지 않는다")
        // 첨부도 같은 저장본에서 블록을 만든다.
        XCTAssertTrue(src.contains("let watchBlock = PairedWatchDepthDiagnostics.feedbackBlock(PairedWatchDepthDiagnostics.load())"))
        // 미리보기 줄은 고지다 — 줄 수 제한으로 자르지 않는다.
        let row = try slice(src, from: "private func diagnosticRow(_ bullet: String, _ text: String) -> some View {",
                            to: "private var sendButton: some View {")
        XCTAssertTrue(row.contains(".lineLimit(nil) .fixedSize(horizontal: false, vertical: true)"), "미리보기 줄이 잘릴 수 있다")
        XCTAssertFalse(row.contains(".lineLimit(2)"), "미리보기 줄이 두 줄에서 잘린다")
    }

    // MARK: - [3] previewSummary

    func testPreviewSummaryExistsExactlyWhenTheBlockIsAttached() {
        let fixture = data(["schema": 1, "capturedAt": 1_700_000_100, "reason": "session_end",
                            "device": ["model": "Watch7,5", "osVersion": "27.0.0", "appBuild": "158"],
                            "workout": ["active": false]])
        let samples: [(String, Data?)] = [
            ("nil", nil),
            ("garbage", Data("garbage".utf8)),
            ("array", Data("[]".utf8)),
            ("fixture", fixture),
            ("no device", data(["schema": 1])),
            ("model only", data(["schema": 1, "device": ["model": "Watch8,1"]])),
            ("os only", data(["schema": 1, "device": ["osVersion": "11.2"]])),
            ("empty strings", data(["schema": 1, "device": ["model": "", "osVersion": ""]])),
        ]
        for (name, sample) in samples {
            XCTAssertEqual(P.previewSummary(sample) == nil, P.feedbackBlock(sample) == "Watch: unknown",
                           "\(name): 미리보기와 첨부가 워치 블록의 유무를 다르게 말한다")
        }
        XCTAssertEqual(P.previewSummary(fixture), "Watch7,5 · watchOS 27.0.0")
        XCTAssertEqual(P.previewSummary(data(["schema": 1])), "")
        XCTAssertEqual(P.previewSummary(data(["schema": 1, "device": ["model": "Watch8,1"]])), "Watch8,1")
        XCTAssertEqual(P.previewSummary(data(["schema": 1, "device": ["osVersion": "11.2"]])), "watchOS 11.2")
        XCTAssertNil(P.previewSummary(nil))
    }

    // MARK: - [4] 개인정보처리방침·심사 노트

    func testPrivacyPolicyDescribesTheWatchBlockInBothLanguages() throws {
        let html = try raw("website/privacy.html")
        let ko = collapsed(try slice(html, from: "<h3>1.7 피드백에 첨부되는 진단 정보</h3>", to: "<h2>2. 사용 목적</h2>"))
        for term in ["Apple Watch의 진단 요약", "watchOS", "수심 센서와 워크아웃 진단", "위치·심박수·계정 식별자는 들어 있지 않습니다"] {
            XCTAssertTrue(ko.contains(term), "개인정보처리방침 1.7(한국어)에 '\(term)'이 없다")
        }
        let en = collapsed(try slice(html, from: "<h3>1.7 Diagnostics Attached to Feedback</h3>", to: "<h2>2. How We Use Information</h2>"))
        for term in ["diagnostics summary from your paired Apple Watch", "watchOS", "depth sensor and workout diagnostics",
                     "It contains no location, heart rate or account identifier."] {
            XCTAssertTrue(en.contains(term), "개인정보처리방침 1.7(영어)에 '\(term)'이 없다")
        }
    }

    // 문의 페이지의 카드 문구는 세 곳에 있다: 본문(영어), 영어 사전, 한국어 사전. 본문과 영어 사전은 같은 문장이어야 한다
    // (언어 전환 전과 후에 다른 말을 하지 않게).
    func testTheContactPageNamesTheWatchSummaryInBothLanguages() throws {
        let html = try raw("website/contact.html")
        let inline = try slice(html, from: "<p data-i18n=\"c.c2.b\">", to: "</p>")
        let dictionary = html.components(separatedBy: "\"c.c2.b\": \"").dropFirst().map { $0.components(separatedBy: "\",").first ?? "" }
        XCTAssertEqual(dictionary.count, 2, "문의 페이지의 c.c2.b 사전 항목이 영어·한국어 둘이 아니다")
        let en = try XCTUnwrap(dictionary.first)
        let ko = try XCTUnwrap(dictionary.last)
        XCTAssertEqual(inline, en, "문의 페이지 본문과 영어 사전의 문장이 다르다")
        for term in ["diagnostics summary from your paired Apple Watch", "watchOS", "depth sensor and workout diagnostics",
                     "but not your name, email, heart rate, dive notes or buddy names"] {
            XCTAssertTrue(en.contains(term), "문의 페이지(영어)에 '\(term)'이 없다")
        }
        for term in ["Apple Watch의 진단 요약", "watchOS", "수심 센서·워크아웃 진단", "이름·이메일·심박수·메모·버디 이름은 포함되지 않습니다"] {
            XCTAssertTrue(ko.contains(term), "문의 페이지(한국어)에 '\(term)'이 없다")
        }
    }

    func testReviewNotesDescribeTheWatchBlock() throws {
        let notes = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        XCTAssertTrue(notes.contains("G. DIAGNOSTICS FOR SUPPORT."), "심사 노트에 워치 진단 항목이 없다")
        XCTAssertTrue(notes.contains("It contains no location, heart rate or account identifier."))
        XCTAssertTrue(notes.contains("only when the user sends feedback with \"Include diagnostic logs\" on"))
        XCTAssertFalse(notes.contains("Diagnostic sensor logging is available to the developer only"),
                       "심사 노트가 센서 진단 전부를 개발자 전용이라고 말한다 — 요약 스냅샷은 모든 사용자에게 기록된다")
    }
}
