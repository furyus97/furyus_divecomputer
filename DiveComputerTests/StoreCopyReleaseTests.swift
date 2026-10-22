//
//  StoreCopyReleaseTests.swift
//  DiveComputerTests
//
//  스토어 문구와 심사 노트는 이 저장소가 빌드하는 버전을 설명한다.
//
//    [1] copy.json 14개 로케일의 '새 기능' 첫 줄이 project.pbxproj의 MARKETING_VERSION을 말한다 —
//        버전을 올리고 문구를 그대로 두면 asc_push.py가 이전 버전의 '새 기능'을 올린다.
//    [2] REVIEW_NOTES_CLEAN.txt 첫 줄이 같은 버전과 빌드 번호를 말한다. 이 파일은 긴 원본이다 — App Store Connect의 심사 노트
//        칸(4,000바이트)에는 들어가지 않는다.
//    [3] APPSTORE_COPY_CLEAN.md는 copy.json의 14개 '새 기능'과 en/ko 설명문을 글자 그대로 싣는다.
//    [4] 모든 필드가 App Store Connect 길이 한도 안이다.
//    [5] 설명문의 안전 정지 줄과 심사 노트가 감압 뒤 안전정지 정책(AlarmEngine.safetyStopAfterDecoPolicy)과 맞는다.
//    [6] 심사 노트가 다이빙 시작 때의 '워크아웃 시작 실패' 알림을 지금 동작으로 설명하지 않고, 2.2.2(160)가 바꾼 6 m 아래
//        '새 수심 없음' 알림(30 s 침묵 뒤에만, 워크아웃 실패를 말하지 않는 문구)과 아이폰의 워치 앱 업데이트 안내를 출시 코드의
//        상수·문자열과 같게 설명한다.
//    [7] 심사 노트가 인용하는 수심 표시 임계(지연·끊김·전체 화면)와 재질의 주기가 워치 소스의 상수와 같다.
//    [8] screenshots/asc/review_notes.txt — App Store Connect의 심사 노트 칸에 실제로 붙여 넣는 압축본. ASC는 새 버전에 이전
//        버전의 심사 노트를 채워 두므로, 이 파일이 없으면 심사자는 이전 버전의 노트를 읽는다. 4,000바이트 안, ASCII, 첫 줄이
//        빌드하는 버전·빌드, 이전 버전의 변경 목록이 아니라 이 버전의 항목(긴 원본과 같은 글자 항목), 인용한 수치는 워치 상수.
//
//  인자 없는 테스트 메서드만 둔다 — #filePath는 헬퍼에만.
//

import XCTest
@testable import DiveComputer

final class StoreCopyReleaseTests: XCTestCase {

    static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func raw(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func copyJSON() throws -> [String: [String: String]] {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("screenshots/asc/copy.json"))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        return obj.mapValues { fields in fields.compactMapValues { $0 as? String } }
    }

    private func collapsed(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // project.pbxproj의 한 빌드 설정 — 열두 구성이 모두 같은 값이어야 한다(CLAUDE.md 버전 규칙).
    private func buildSetting(_ name: String) throws -> String {
        let pbx = try raw("DiveComputer.xcodeproj/project.pbxproj")
        let re = try NSRegularExpression(pattern: "\\b\(name) = ([^;]+);")
        let values = re.matches(in: pbx, range: NSRange(pbx.startIndex..., in: pbx)).compactMap { m -> String? in
            Range(m.range(at: 1), in: pbx).map { String(pbx[$0]).trimmingCharacters(in: .whitespaces) }
        }
        XCTAssertGreaterThanOrEqual(values.count, 12, "\(name)을 거의 찾지 못했다")
        XCTAssertEqual(Set(values).count, 1, "\(name)이 구성마다 다르다: \(Set(values))")
        return try XCTUnwrap(values.first)
    }

    // MARK: - [1] [2]

    func testWhatsNewNamesTheShippingVersionInEveryLocale() throws {
        let version = try buildSetting("MARKETING_VERSION")
        let pattern = "v" + NSRegularExpression.escapedPattern(for: version) + "(?![0-9.])"
        let re = try NSRegularExpression(pattern: pattern)
        let copy = try copyJSON()
        XCTAssertEqual(Set(copy.keys), Set(Self.locales))
        var stale: [String] = []
        for loc in Self.locales {
            let whatsNew = try XCTUnwrap(copy[loc]?["whatsnew"], "\(loc) whatsnew 없음")
            let firstLine = whatsNew.components(separatedBy: "\n").first ?? ""
            if re.firstMatch(in: firstLine, range: NSRange(firstLine.startIndex..., in: firstLine)) == nil {
                stale.append("\(loc): '\(firstLine)'")
            }
        }
        XCTAssertTrue(stale.isEmpty, "'새 기능'이 빌드하는 버전 v\(version)을 말하지 않는다 — 이전 버전의 노트가 올라간다: \(stale)")
    }

    func testReviewNotesHeaderNamesTheShippingBuild() throws {
        let version = try buildSetting("MARKETING_VERSION")
        let build = try buildSetting("CURRENT_PROJECT_VERSION")
        let first = try raw("REVIEW_NOTES_CLEAN.txt").components(separatedBy: "\n").first
        XCTAssertEqual(first, "=== DiveCore v\(version) (Build \(build)) - App Review Notes ===",
                       "심사 노트 머리줄이 빌드하는 버전·빌드를 말하지 않는다")
        let notes = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        XCTAssertTrue(notes.contains("WHAT CHANGED SINCE THE LAST APPROVED BUILD (\(version) / \(build) vs"),
                      "심사 노트에 이 빌드의 변경 항목이 없다")
    }

    // MARK: - [3] [4]

    func testCleanCopyCarriesCopyJSONVerbatim() throws {
        let copy = try copyJSON()
        let clean = try raw("APPSTORE_COPY_CLEAN.md")
        var drift: [String] = []
        for loc in Self.locales {
            let whatsNew = try XCTUnwrap(copy[loc]?["whatsnew"])
            if !clean.contains(whatsNew) { drift.append("\(loc).whatsnew") }
        }
        for loc in ["en", "ko"] {
            let desc = try XCTUnwrap(copy[loc]?["desc"])
            if !clean.contains(desc) { drift.append("\(loc).desc") }
        }
        XCTAssertTrue(drift.isEmpty, "APPSTORE_COPY_CLEAN.md가 copy.json(asc_push.py가 올리는 정본)과 다르다: \(drift)")
    }

    func testEveryFieldFitsTheAppStoreConnectLimits() throws {
        let limits = ["desc": 4000, "whatsnew": 4000, "promo": 170, "keywords": 100]
        var over: [String] = []
        for (loc, fields) in try copyJSON() {
            for (field, value) in fields {
                guard let limit = limits[field] else { continue }
                let n = max(value.unicodeScalars.count, value.utf16.count)
                if n > limit { over.append("\(loc).\(field): \(n) > \(limit)") }
            }
        }
        XCTAssertTrue(over.isEmpty, "App Store Connect 길이 한도를 넘는다: \(over)")
    }

    // MARK: - [5]

    func testTheSafetyStopLineFollowsTheAfterDecoPolicy() throws {
        let engine = SourceContractText.compact(try raw("watch Watch App/AlarmEngine.swift"))
        let re = try NSRegularExpression(pattern: #"static let safetyStopAfterDecoPolicy: SafetyStopAfterDecoPolicy = \.(\w+)"#)
        let m = try XCTUnwrap(re.firstMatch(in: engine, range: NSRange(engine.startIndex..., in: engine)),
                              "감압 뒤 안전정지 정책 선언을 찾지 못했다")
        let policy = String(engine[try XCTUnwrap(Range(m.range(at: 1), in: engine))])
        let copy = try copyJSON()
        let enLine = try XCTUnwrap(copy["en"]?["desc"]?.components(separatedBy: "\n")
            .first { $0.hasPrefix("- Automatic safety stop countdown") }, "en 설명문에 안전 정지 줄이 없다")
        let koLine = try XCTUnwrap(copy["ko"]?["desc"]?.components(separatedBy: "\n")
            .first { $0.hasPrefix("- 안전 정지 자동 카운트다운") }, "ko 설명문에 안전 정지 줄이 없다")
        let notes = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        switch policy {
        case "creditShallowDecoTime":
            XCTAssertTrue(enLine.contains("shallow deco stop time"), "en 설명문이 감압 뒤 얕은 감압 정지 시간 포함을 말하지 않는다: \(enLine)")
            XCTAssertTrue(koLine.contains("얕은 감압 정지 시간"), "ko 설명문이 감압 뒤 얕은 감압 정지 시간 포함을 말하지 않는다: \(koLine)")
            XCTAssertTrue(notes.contains("F. SAFETY STOP AFTER DECOMPRESSION."), "심사 노트에 감압 뒤 안전정지 항목이 없다")
            XCTAssertTrue(notes.contains("the seconds spent between 1.5 m and 6 m during the obligation count toward the 3-minute safety stop"))
            // 2.2.2(160)의 '새 기능'은 안전정지 변경을 싣지 않는다 — 그 변경은 2.2.1(159)의 것이고 이미 판매 중이다. 이 정책이 새로
            // 출시되는 버전이면 그 버전의 '새 기능'이 말해야 하지만, 2.2.2에서는 설명문·심사 노트(위)가 정책을 따르는 것으로 충분하다.
        case "fullStop":
            let whatsNew = try XCTUnwrap(copy["en"]?["whatsnew"])
            XCTAssertFalse(whatsNew.contains("counts toward the 3-minute safety stop"), "정책이 전체 3분 정지인데 en '새 기능'이 감압 시간 포함을 말한다")
            XCTAssertEqual(enLine, "- Automatic safety stop countdown (3 min @ 3-6 m)", "정책이 전체 3분 정지인데 설명문이 감압 시간 포함을 말한다")
            XCTAssertEqual(koLine, "- 안전 정지 자동 카운트다운 (3분 @ 3-6m)", "정책이 전체 3분 정지인데 설명문이 감압 시간 포함을 말한다")
        default:
            XCTFail("정책 '\(policy)'에 맞는 스토어 문구가 정해져 있지 않다 — 설명문과 심사 노트를 함께 고칠 것")
        }
    }

    // MARK: - [7]

    // 워치 소스의 `static let <이름>... = <정수>` 값.
    private func watchConstant(_ name: String, in rel: String) throws -> Int {
        let src = SourceContractText.compact(try raw(rel))
        let re = try NSRegularExpression(pattern: "static let \(name)(?:: TimeInterval)? = (\\d+)(?![0-9.])")
        let m = try XCTUnwrap(re.firstMatch(in: src, range: NSRange(src.startIndex..., in: src)), "\(rel)에서 \(name)을 찾지 못했다")
        return try XCTUnwrap(Int(src[try XCTUnwrap(Range(m.range(at: 1), in: src))]))
    }

    func testReviewNotesQuoteTheShippedDepthThresholds() throws {
        let policy = "watch Watch App/DepthAvailabilityPolicy.swift"
        let pump = "watch Watch App/HKDepthPump.swift"
        let stale = try watchConstant("staleAfter", in: policy)
        let lost = try watchConstant("hkPrimaryUnavailableAfter", in: policy)
        let overlay = try watchConstant("hkPrimaryOverlayAfter", in: policy)
        let shallowOverlay = try watchConstant("cmPrimaryOverlayAfter", in: policy)
        let requery = try watchConstant("requeryInterval", in: pump)
        let backoff = try watchConstant("backoffInterval", in: pump)
        XCTAssertEqual(try watchConstant("backoffAfterEmptyRequeries", in: pump), 10, "심사 노트 B의 'ten empty answers'를 함께 고칠 것")
        let notes = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        for sentence in [
            "\"SENSOR DELAY\" appears after \(stale) seconds without a new reading, \"SENSOR LOST\" after \(lost) seconds and the full-screen notice after \(overlay) seconds.",
            "the notice appears after \(shallowOverlay) seconds without a reading.",
            "it re-runs its HealthKit depth query every \(requery) seconds (every \(backoff) seconds after ten empty answers in a row;",
            "When no new reading has arrived for more than \(stale) seconds, the held depth is shown in amber",
            "The profile keeps one sample per second; the seconds without a new reading are marked as repeated values",
        ] {
            XCTAssertTrue(notes.contains(sentence), "심사 노트의 수치가 출시 코드의 상수와 다르다: \(sentence)")
        }
    }

    // MARK: - [8] App Store Connect에 붙여 넣는 압축본

    private static let ascNotesPath = "screenshots/asc/review_notes.txt"
    // App Store Connect 'App Review Information > Notes' 칸의 한도(바이트).
    private static let ascNotesByteLimit = 4000

    func testTheASCReviewNotesFitTheFieldAndNameTheShippingBuild() throws {
        let notes = try raw(Self.ascNotesPath)
        XCTAssertLessThanOrEqual(notes.utf8.count, Self.ascNotesByteLimit,
                                 "ASC 심사 노트 칸은 \(Self.ascNotesByteLimit)바이트다 — \(notes.utf8.count)바이트는 붙여 넣을 수 없다")
        XCTAssertGreaterThan(notes.utf8.count, 2000, "압축본이 비어 있다시피 하다")
        let nonASCII = notes.unicodeScalars.filter { $0.value >= 128 }
        XCTAssertTrue(nonASCII.isEmpty, "ASC 심사 노트에 비ASCII 문자가 있다: \(nonASCII.prefix(5).map { String($0) })")
        let version = try buildSetting("MARKETING_VERSION")
        let build = try buildSetting("CURRENT_PROJECT_VERSION")
        XCTAssertEqual(notes.components(separatedBy: "\n").first, "DiveCore \(version) (\(build)) - App Review Notes",
                       "ASC 심사 노트 머리줄이 빌드하는 버전·빌드를 말하지 않는다 — 이전 버전의 노트가 그대로 남는다")
        // 이 버전의 변경 목록이다: 긴 원본의 'vs <이전 버전> / <이전 빌드>'와 같은 기준.
        let long = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        let re = try NSRegularExpression(pattern: #"WHAT CHANGED SINCE THE LAST APPROVED BUILD \([0-9.]+ / [0-9]+ vs ([0-9.]+) / ([0-9]+)\)"#)
        let m = try XCTUnwrap(re.firstMatch(in: long, range: NSRange(long.startIndex..., in: long)), "긴 원본의 변경 절 머리를 찾지 못했다")
        let previousVersion = String(long[try XCTUnwrap(Range(m.range(at: 1), in: long))])
        let previousBuild = String(long[try XCTUnwrap(Range(m.range(at: 2), in: long))])
        XCTAssertTrue(notes.contains("CHANGES SINCE \(previousVersion) (\(previousBuild)):"),
                      "ASC 심사 노트의 변경 목록이 직전 승인 빌드(\(previousVersion) / \(previousBuild)) 기준이 아니다")
        XCTAssertEqual(notes.components(separatedBy: "CHANGES SINCE ").count - 1, 1)
        // 2.2(157)에 올렸던 압축본의 문장들 — 남아 있으면 이전 버전의 노트를 고쳐 쓰다 만 것이다.
        for stale in ["CHANGES SINCE 2.1.2", "New in 2.2:", "Workout start retries a brief HealthKit failure",
                      "tries once more",
                      // 2.2.1(159) 압축본의 문장 — 2.2.2 압축본에는 이 버전의 항목만 있다.
                      "CHANGES SINCE 2.2 (157)", "a bug-fix release about showing the measured depth during a dive",
                      "The alert appears at most once per dive, only below 6 m when no depth reading is arriving"] {
            XCTAssertFalse(notes.contains(stale), "ASC 심사 노트에 이전 버전의 문장이 남아 있다: \(stale)")
        }
        // 안전을 보장한다고 쓰지 않는다(긴 원본과 같은 문장).
        XCTAssertTrue(notes.contains("it does not guarantee diving safety"), "ASC 심사 노트에서 안전 비보장 문장이 빠졌다")
    }

    // 긴 원본의 이 버전 변경 항목(A., B., …)과 압축본의 항목이 같은 글자들이다 — 원본에 항목을 더하고 압축본을 잊지 않게.
    func testTheASCReviewNotesCoverEveryLetteredItemOfTheLongForm() throws {
        let long = try raw("REVIEW_NOTES_CLEAN.txt")
        let start = try XCTUnwrap(long.range(of: "WHAT CHANGED SINCE THE LAST APPROVED BUILD"))
        // 2.2.2(160)부터 이 버전의 변경 절 바로 뒤는 이전(2.2.1) 절이다 — 그 항목(A–G)은 압축본이 싣지 않는 이력이다.
        let end = try XCTUnwrap(long.range(of: "WHAT 2.2.1 (159) CHANGED", range: start.upperBound..<long.endIndex),
                                "긴 원본에서 이 버전 변경 절의 끝을 찾지 못했다 — 절 제목이 바뀌었으면 이 테스트를 함께 고칠 것")
        func letters(in text: String) throws -> [String] {
            let re = try NSRegularExpression(pattern: #"^([A-Z])\. \S"#, options: [.anchorsMatchLines])
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
                Range(m.range(at: 1), in: text).map { String(text[$0]) }
            }
        }
        let longLetters = try letters(in: String(long[start.upperBound..<end.lowerBound]))
        XCTAssertGreaterThanOrEqual(longLetters.count, 3, "긴 원본의 글자 항목을 거의 찾지 못했다")
        XCTAssertEqual(try letters(in: try raw(Self.ascNotesPath)), longLetters,
                       "ASC 심사 노트의 항목이 긴 원본의 항목과 다르다")
    }

    // 압축본이 인용하는 수치와 동작도 출시 코드와 같다(긴 원본의 [5]·[6]·[7]과 같은 기준).
    func testTheASCReviewNotesQuoteTheShippedBehaviour() throws {
        let policy = "watch Watch App/DepthAvailabilityPolicy.swift"
        let stale = try watchConstant("staleAfter", in: policy)
        let lost = try watchConstant("hkPrimaryUnavailableAfter", in: policy)
        let overlay = try watchConstant("hkPrimaryOverlayAfter", in: policy)
        let shallowOverlay = try watchConstant("cmPrimaryOverlayAfter", in: policy)
        let requery = try watchConstant("requeryInterval", in: "watch Watch App/HKDepthPump.swift")
        let notes = collapsed(try raw(Self.ascNotesPath))
        for sentence in [
            "\"SENSOR DELAY\" appears after \(stale) seconds without a new reading, \"SENSOR LOST\" after \(lost) seconds and the full-screen \"NO DEPTH SENSOR\" notice after \(overlay) seconds (\(shallowOverlay) seconds in shallower water).",
            "re-runs its HealthKit depth query every \(requery) seconds while no new reading arrives",
            "never displays an estimated depth",
        ] {
            XCTAssertTrue(notes.contains(sentence), "ASC 심사 노트가 출시 코드와 다르다: \(sentence)")
        }
        // 감압 뒤 안전정지 줄은 정책을 따른다.
        let engine = SourceContractText.compact(try raw("watch Watch App/AlarmEngine.swift"))
        let credits = engine.contains("static let safetyStopAfterDecoPolicy: SafetyStopAfterDecoPolicy = .creditShallowDecoTime")
        XCTAssertEqual(notes.contains("shallow deco stop time counts toward the 3-minute safety stop"), credits,
                       "ASC 심사 노트의 감압 뒤 안전정지 줄이 정책(AlarmEngine.safetyStopAfterDecoPolicy)과 다르다")
    }

    // MARK: - [6]

    func testReviewNotesDescribeTheCurrentWorkoutStart() throws {
        let notes = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        XCTAssertFalse(notes.contains("after three genuine failures the app tries once more"),
                       "심사 노트가 2.2의 '세 번 실패 뒤 한 번 더 시도하고 알림' 동작을 지금 동작으로 설명한다")
        // 이력(2.2.1 절 항목 D)에 그대로 남는다 — 다이빙을 시작할 때의 알림은 지금도 없다.
        XCTAssertTrue(notes.contains("The \"workout failed\" alert no longer appears when a dive starts"),
                      "심사 노트에 다이빙 시작 때 알림이 없어졌다는 설명이 없다")
        // 2.2.1에서는 이 자리가 '"Dive session restored" appears only when a new depth reading measured after that alert arrives'였다.
        // 그 단언은 2.2.1 한정 전제였다 — 2.2.2(160)가 문구를 바꿨다. 같은 사실(알림 뒤에 측정된 새 수심이 왔을 때만)을 새 문구로 고정한다.
        let restored = try watchEnglish("toast.dive_session_restored")
        XCTAssertTrue(notes.contains("The follow-up message \"\(restored)\" (\"Dive session restored\" in 2.2.1) appears only when a new depth reading measured after the message arrives"),
                      "심사 노트가 뒤따르는 알림의 현재 문구와 조건을 말하지 않는다")
        XCTAssertFalse(notes.contains("\"Dive session restored\" appears only when"),
                       "심사 노트가 지워진 문구를 지금 동작으로 설명한다")
    }

    // 심사 노트가 따옴표로 인용하는 알림 문구와 침묵 시간은 출시 코드의 문자열·상수다(긴 원본과 압축본 모두).
    func testReviewNotesQuoteTheShippedNoNewDepthMessageAndTheUpdateCard() throws {
        let src = SourceContractText.compact(try raw("watch Watch App/DeepSourceWarning.swift"))
        XCTAssertTrue(src.contains("static var silenceSeconds: TimeInterval { DepthAvailabilityPolicy.hkPrimaryUnavailableAfter }"),
                      "알림의 침묵 시간이 SENSOR LOST의 HK 한계 상수를 읽지 않는다 — 심사 노트의 30초를 함께 고칠 것")
        let silence = try watchConstant("hkPrimaryUnavailableAfter", in: "watch Watch App/DepthAvailabilityPolicy.swift")
        // 노트는 ASCII다 — 문자열의 em dash는 '-'로, 깊이 자리 %@는 노트의 예(미터)로 쓴다.
        let message = try watchEnglish("toast.workout_unavailable_depth_fmt")
            .replacingOccurrences(of: "%@", with: "6 m")
            .replacingOccurrences(of: " \u{2014} ", with: " - ")
        let restored = try watchEnglish("toast.dive_session_restored")
        let cardTitle = try phoneEnglish("today.watch_update.title")
        let cardBody = try phoneEnglish("today.watch_update.body")
        // 화면에 보이는 버전 줄의 이름(피드백 목록·워치 설정)은 이 라벨이다 — 'Watch app: …'는 첨부 파일 안의 줄이다(리뷰 B4·F5: 노트가 화면에 없는 글자를 인용했다).
        let screenLabel = try phoneEnglish("watch.app_version.label")
        XCTAssertTrue(message.unicodeScalars.allSatisfy { $0.value < 128 }, "알림 문구에 노트로 옮길 수 없는 문자가 있다: \(message)")
        XCTAssertFalse(message.lowercased().contains("workout"), "알림이 다시 워크아웃 실패를 말한다 — 2.2.2는 이를 없앴다")
        let line = PairedWatchAppVersion.attachmentLine(.reported(version: "<version>", build: "<build>"))
        XCTAssertEqual(line, "Watch app: <version> (<build>)")

        let long = collapsed(try raw("REVIEW_NOTES_CLEAN.txt"))
        for sentence in [
            "appears only when no new depth reading has arrived for \(silence) seconds after Core Motion stopped supplying depth",
            "The message reads \"\(message)\"",
            "Today shows a card \"\(cardTitle)\": \"\(cardBody)\"",
            "\"\(screenLabel): <version> (<build>)\", in Me > Other > Send Feedback and under Me > Device > Apple Watch",
            "carries it as \"\(line)\"",
            "Me > Other > Send Feedback lists \"\(screenLabel): No data yet\" and \"Apple Watch: No data yet\"",
            "reporting depth within its rated range (about 6 m)",
        ] {
            XCTAssertTrue(long.contains(sentence), "긴 심사 노트가 출시 코드와 다르다: \(sentence)")
        }
        // 지운 단정: 햅틱이 '겹치지 않는다'고 보장하지 않고, CoreMotion이 수심을 주는 동안 늘 조용하다고 말하지 않으며, 카드가 워치 앱을 '옛 버전'이라고 단정하지 않는다(리뷰 A1·F3·F6·B1).
        for removed in ["so the two do not stack", "never while Core Motion is supplying depth", "its version is older than this iPhone app",
                        "The version on your watch is older than this iPhone app"] {
            XCTAssertFalse(long.contains(removed), "긴 심사 노트에 지운 문장이 남았다: \(removed)")
        }
        let short = collapsed(try raw(Self.ascNotesPath))
        for sentence in [
            "message now appears only after \(silence) seconds without a new depth reading",
            "\"\(message)\"",
            "The follow-up reads \"\(restored)\"",
            "\"\(cardTitle)\" card",
            "lists \"\(screenLabel): <version>\"",
            "the attachment carries \"\(line)\"",
            "\"\(screenLabel): No data yet\" and \"Apple Watch: No data yet\"",
            "reports depth within its rated range (about 6 m)",
        ] {
            XCTAssertTrue(short.contains(sentence), "ASC 심사 노트가 출시 코드와 다르다: \(sentence)")
        }
        for removed in ["Core Motion supplies depth", "yields to another failure vibration", "when the paired watch app is older than the iPhone app", "lists \"Watch app: <version>\""] {
            XCTAssertFalse(short.contains(removed), "ASC 심사 노트에 지운 문장이 남았다: \(removed)")
        }
        XCTAssertTrue(line.hasPrefix("Watch app: <version>"), "첨부 줄의 머리가 압축본이 인용하는 글자와 다르다")
    }

    private func watchEnglish(_ key: String) throws -> String {
        try englishString(key, in: "watch Watch App")
    }

    private func phoneEnglish(_ key: String) throws -> String {
        try englishString(key, in: "DiveComputer")
    }

    private func englishString(_ key: String, in dir: String) throws -> String {
        let url = repoRoot().appendingPathComponent("\(dir)/en.lproj/Localizable.strings")
        let strings = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(dir)/en 파싱 실패")
        return try XCTUnwrap(strings[key], "\(dir)/en에 \(key)가 없다")
    }
}
