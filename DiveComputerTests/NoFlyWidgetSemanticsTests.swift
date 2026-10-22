//
//  NoFlyWidgetSemanticsTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 잠금화면 비행금지 위젯이 '제한 중'을 '해제'로 읽히게 하면 안 된다.
//
//  세 가지가 함께 깨져 있었다:
//
//  W1  LockScreenView가 `isUrgent: isRestricted`(= 비행금지 활성)를 넘기는데, FLY AT 셀과 FlyStamp가
//      그 값이 true일 때 DC.mint(주석에 'Clearance Green' — 이 위젯이 해제에 쓰는 바로 그 토큰)와
//      checkmark.circle.fill을 그렸다. 실제로 해제되면 오히려 mint가 꺼졌다. 같은 위젯의 축소 pill은
//      해제 시에만 mint 체크를 쓰므로, 한 위젯 안에서 '초록 체크'가 정반대 두 가지를 뜻했다.
//
//  W2  ko/ja는 "FLY AT"과 "FLY OK"를 **완전히 같은 문자열**로 번역해 뒀다("비행 가능" / "飛行可能").
//      zh-Hans/zh-Hant도 사실상 구분되지 않았다("可飞行" vs "可以飞行").
//      W1과 겹치면 한국어 사용자는 감압 다이브 직후 초록색 "비행 가능" + 체크마크를 본다.
//      "FLY AT"은 시각의 라벨이고 "FLY OK"는 상태다 — 다른 문자열이어야 한다.
//
//  W3  반복 다이빙이 비행금지를 E1 → E2로 연장할 때, 앱이 이미 종료된 상태였으면(배 위에서 흔하다)
//      currentActivity가 nil이라 endActivityImmediately() 가드가 걸리지 않고, E1은 아직 미래라
//      cleanupStaleActivities(만료분만 정리)도 건드리지 않아 **잠금화면에 서로 다른 비행 가능 시각
//      두 개**가 남았다. 다이버가 짧은 쪽을 보면 비행금지를 과소평가한다(비보수).
//
//  위젯 뷰는 ActivityKit 컨텍스트가 필요해 렌더 테스트가 불가능하므로 소스 수준으로 고정한다.
//  (⚠️ 인자 없는 헬퍼로 소스를 읽는다 — 기본값 매개변수를 테스트 메서드에 두면 XCTest가 조용히 건너뛴다.)
//
//  v2.2 (오너 결정 2026-09-27 §6) — W1/W1b의 기대값을 **의도적으로** 바꿨다. 종전 W1은 '해제 = mint'를,
//  W1b는 'mint가 여전히 해제 토큰'을 고정했다. 오너가 비행 대기 종료의 민트/강한 초록 완료 표현을 모든
//  Live Activity 표면에서 없애기로 결정해, 이제는 '제한 중 = cyan / 종료 = 중립(DC.cleared 기호, DC.label 글자)'
//  과 'Clearance Green 토큰이 코드에 없다'를 고정한다. 제한 중에 해제 신호를 쓰지 않는다는 W1의 원래
//  불변식(제한 중 체크마크 금지, 제한 중 해제색 금지)은 그대로 남는다.
//
//  v2.2 리뷰 반영 — W1b/W1c에는 빈틈이 있었다. SwiftUI 기본 초록(`.mint`/`.green`)은 금지 목록에 없었고, 삼항식이 아닌 종료
//  분기(HeroTimer·DICenter의 'MIN. ENDED', Header·Smart Stack 제목, Smart Stack 종료 줄)의 색은 어느 테스트도 보지 않았다.
//  HeroTimer 종료 문구를 `.foregroundColor(.mint)`로 바꿔도 이 파일의 테스트가 모두 통과했다. W1b에 기본 초록 계열과 팔레트
//  리터럴의 초록 우세 검사를, W1d에 `if isCleared { … }` 블록과 상태 의존 제목의 색 수식어 검사를 더했다.
//

import XCTest
@testable import DiveComputer

final class NoFlyWidgetSemanticsTests: XCTestCase {

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }
    private func widgetSource() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent("NoFlyWidget/NoFlyLiveActivityWidget.swift"),
                   encoding: .utf8)
    }

    /// 주석 줄과 줄 끝 주석을 걷어 낸 코드 — 주석에 남은 옛 토큰 이름(mint)이 검사를 흐리지 않게 한다.
    private func widgetCode() throws -> String {
        try widgetSource().split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("//") { return nil }
            if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
            return String(line)
        }.joined(separator: "\n")
    }

    // MARK: - W1. 제한 중에는 해제 신호를 쓰지 않고, 종료는 중립색이다 (v2.2 §6: mint → 중립)

    func testW1_clearanceGreenIsNotUsedWhileRestricted() throws {
        let src = try widgetCode()
        XCTAssertFalse(src.contains("color: isUrgent ? DC.mint : DC.label"),
                       "FLY AT 셀이 제한 중(isUrgent)에 해제색 mint를 쓴다 — "
                       + "다이버가 비행 가능 신호로 읽는다")
        // v2.2 §6: 종전 기대값 'isUrgent ? DC.cyan : DC.mint' → 종료 쪽은 흰색(중립).
        XCTAssertTrue(src.contains("color: isUrgent ? DC.cyan : DC.label"),
                      "최소 대기 종료 시각 셀의 색 규칙이 '제한=cyan / 종료=흰색(중립)'이 아니다")
        XCTAssertFalse(src.contains(".foregroundColor(isUrgent ? DC.mint : DC.cyan)"),
                       "FlyStamp가 제한 중에 해제색 mint를 쓴다")
        XCTAssertTrue(src.contains(".foregroundColor(isUrgent ? DC.cyan : DC.cleared)"),
                      "FlyStamp 기호가 '제한=cyan / 종료=중립'이 아니다")
        XCTAssertTrue(src.contains(".foregroundColor(isUrgent ? DC.cyan : DC.label)"),
                      "FlyStamp 시각이 '제한=cyan / 종료=흰색'이 아니다")
        XCTAssertTrue(src.contains(#"Image(systemName: isUrgent ? "airplane" : "checkmark.circle.fill")"#),
                      "FlyStamp가 제한 중에도 체크마크를 그린다 — 체크마크는 '완료/해제' 기호다")
    }

    /// W1b. (v2.2 §6, 의도적 변경) Clearance Green은 Live Activity 어디에도 없다 — 토큰째 지워졌고,
    ///   종료 상태의 기호·링·게이지는 중립 토큰 DC.cleared(흰색 78 %)를 쓴다.
    ///   종전 W1b('mint가 여전히 해제 토큰')는 오너 결정으로 뒤집혔다.
    func testW1b_clearanceGreenIsGoneFromTheLiveActivity() throws {
        let src = try widgetCode()
        for banned in ["DC.mint", "static let mint", "0x42/255.0, green: 0xD3", "Color.green", ".green)",
                       "systemGreen", "clearedColor"] {
            XCTAssertFalse(src.contains(banned), "Live Activity에 성공 판정색(초록)이 남아 있다: \(banned)")
        }
        // 리뷰 반영: SwiftUI 기본 초록 계열 — `.foregroundColor(.mint)`, `.foregroundStyle(.green)`, `Color.mint`, `systemMint`.
        //   위 문자열 목록은 `.mint)`를 빠져나갔다.
        let systemGreen = try NSRegularExpression(
            pattern: #"(?<![A-Za-z0-9_])\.(mint|green)\b|\bColor\.(mint|green)\b|\bsystem(Mint|Green)\b"#)
        let greens = systemGreen.matches(in: src, range: NSRange(src.startIndex..., in: src))
            .compactMap { Range($0.range, in: src).map { String(src[$0]) } }
        XCTAssertTrue(greens.isEmpty, "Live Activity에 SwiftUI 기본 초록 계열 색이 있다: \(greens)")
        // 리뷰 반영: 팔레트 리터럴도 초록 우세 색을 두지 않는다 — 민트를 다른 이름으로 되살려도 걸린다.
        //   기준: green − max(red, blue) ≥ 0.15 (옛 Clearance Green #42D384는 0.31, Pressure Cyan #16C7D9는 −0.07).
        let literal = try NSRegularExpression(
            pattern: #"Color\(\s*red:\s*([^,]+),\s*green:\s*([^,]+),\s*blue:\s*([^,)]+)\)"#)
        func channel(_ text: String) -> Double? {
            let t = text.trimmingCharacters(in: .whitespaces)
            if let m = t.range(of: #"^0x([0-9A-Fa-f]{2})\s*/\s*255(\.0)?$"#, options: .regularExpression) {
                return Double(Int(t[m].dropFirst(2).prefix(2), radix: 16) ?? -1) / 255.0
            }
            return Double(t)
        }
        var literals = 0
        var greenDominant: [String] = []
        for m in literal.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
            guard let all = Range(m.range, in: src) else { continue }
            let parts = (1...3).compactMap { Range(m.range(at: $0), in: src).map { String(src[$0]) } }
            let rgb = parts.compactMap(channel)
            literals += 1
            guard rgb.count == 3 else { greenDominant.append("해석할 수 없는 색 리터럴: \(src[all])"); continue }
            if rgb[1] - max(rgb[0], rgb[2]) >= 0.15 { greenDominant.append(String(src[all])) }
        }
        XCTAssertGreaterThanOrEqual(literals, 7, "DC 팔레트 리터럴을 거의 찾지 못했다 — 패턴이 깨졌는지 확인")
        XCTAssertTrue(greenDominant.isEmpty, "Live Activity 팔레트에 초록 우세 색이 있다: \(greenDominant)")
        XCTAssertTrue(src.contains("static let cleared = Color.white.opacity(0.78)"),
                      "종료 토큰 DC.cleared가 중립(흰색 78 %)이 아니다")
        XCTAssertTrue(src.contains(".keylineTint(context.isStale ? DC.cleared : DC.cyan)"),
                      "Dynamic Island 키라인이 종료 시 중립색이 아니다")
        XCTAssertTrue(src.contains(".tint(isCleared ? DC.cleared : DC.amber)"),
                      "게이지가 종료 시 중립색이 아니다")
        XCTAssertTrue(src.contains(".foregroundColor(isCleared ? DC.cleared : DC.cyan)"),
                      "비행기 기호가 종료 시 중립색이 아니다")
        // 축소 pill의 체크 — 기호는 남겨도 되지만 중립색이어야 한다.
        let start = try XCTUnwrap(src.range(of: "} compactTrailing: {"))
        let end = try XCTUnwrap(src.range(of: "} minimal: {", range: start.upperBound..<src.endIndex))
        let compact = String(src[start.upperBound..<end.lowerBound])
        XCTAssertTrue(compact.contains(#"Image(systemName: "checkmark")"#), "축소 pill의 종료 기호가 사라졌다")
        XCTAssertTrue(compact.contains(".foregroundColor(DC.cleared)"), "축소 pill의 체크가 중립색이 아니다")
    }

    /// W1c. 상태 분기 색의 '종료 쪽 팔'은 모두 중립(DC.cleared / DC.label)이다 — 새 표면이 초록이나 다른 의미색을
    ///   종료에 붙이면 여기서 걸린다. `isCleared ? A : B` / `context.isStale ? A : B`는 A가, `isUrgent ? A : B`는 B가 종료 쪽이다.
    func testW1c_everyClearedArmIsNeutral() throws {
        let src = try widgetCode()
        let neutral: Set<String> = ["cleared", "label"]
        var bad: [String] = []
        var seen = 0
        func scan(_ pattern: String, clearedGroup: Int) {
            let re = try! NSRegularExpression(pattern: pattern)
            for m in re.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
                seen += 1
                guard let r = Range(m.range(at: clearedGroup), in: src) else { continue }
                let token = String(src[r])
                if !neutral.contains(token), let all = Range(m.range, in: src) { bad.append(String(src[all])) }
            }
        }
        scan(#"(?:isCleared|context\.isStale)\s*\?\s*DC\.(\w+)\s*:\s*DC\.(\w+)"#, clearedGroup: 1)
        scan(#"isUrgent\s*\?\s*DC\.(\w+)\s*:\s*DC\.(\w+)"#, clearedGroup: 2)
        XCTAssertGreaterThanOrEqual(seen, 8, "상태 분기 색을 거의 찾지 못했다 — 패턴이 깨졌는지 확인")
        XCTAssertTrue(bad.isEmpty, "종료 상태에 중립이 아닌 색을 쓰는 분기: \(bad)")
    }

    /// W1d. (리뷰 반영) 삼항식 밖의 종료 분기도 중립이다. 대상은 두 가지다.
    ///   (1) `if isCleared { … }` / `if context.isStale { … }`의 본문 — HeroTimer·DICenter의 'MIN. ENDED', Smart Stack의 종료 시각 줄,
    ///       축소 pill의 체크, 게이지. 글자나 기호를 그리는 본문은 색을 **명시적으로** 중립 토큰으로 준다(바깥 컨테이너 색을 물려받지 않게).
    ///   (2) 상태에 따라 글이 바뀌는 `Text(nfL(isCleared ? …))`의 수식어 사슬 — 잠금화면 머리줄·Smart Stack 제목·히어로 캡션.
    ///       두 상태가 한 색을 공유하므로 그 색이 곧 종료 상태의 색이다.
    ///   색 수식어(foregroundColor/foregroundStyle/tint/fill/stroke/background)의 인자는 DC.cleared/label/label2/label3/dim으로 시작해야 한다.
    func testW1d_endedBranchesOutsideTernariesAreNeutral() throws {
        let src = try widgetCode()
        let colorMod = try NSRegularExpression(
            pattern: #"\.(foregroundColor|foregroundStyle|tint|fill|stroke|background)\(\s*([^)]*)\)"#)
        let neutralArg = try NSRegularExpression(pattern: #"^\(?\s*DC\.(cleared|label|label2|label3|dim)\b"#)
        var bad: [String] = []

        /// 색 수식어 인자를 모아 중립이 아닌 것을 기록하고, 찾은 수식어 수를 돌려준다.
        func checkColors(_ body: String, _ whereName: String) -> Int {
            let mods = colorMod.matches(in: body, range: NSRange(body.startIndex..., in: body))
            for m in mods {
                guard let r = Range(m.range(at: 2), in: body) else { continue }
                let arg = String(body[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if neutralArg.firstMatch(in: arg, range: NSRange(arg.startIndex..., in: arg)) == nil {
                    bad.append("\(whereName): \(arg)")
                }
            }
            return mods.count
        }

        // (1) 종료 분기 본문 — 여는 중괄호부터 짝이 맞는 닫는 중괄호까지.
        let opener = try NSRegularExpression(pattern: #"\bif\s+(isCleared|context\.isStale)\s*\{"#)
        var blocks = 0
        for m in opener.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
            guard let r = Range(m.range, in: src) else { continue }
            var depth = 0
            var end = src.endIndex
            var i = src.index(before: r.upperBound)
            while i < src.endIndex {
                if src[i] == "{" { depth += 1 }
                if src[i] == "}" { depth -= 1; if depth == 0 { end = i; break } }
                i = src.index(after: i)
            }
            let body = String(src[r.upperBound..<end])
            let line = src[..<r.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).count
            blocks += 1
            let found = checkColors(body, "종료 분기(\(line)행)")
            if (body.contains("Text(") || body.contains("Image(")) && found == 0 {
                bad.append("종료 분기(\(line)행): 글자·기호에 명시적 중립색이 없다")
            }
        }
        XCTAssertGreaterThanOrEqual(blocks, 5, "종료 분기 본문을 거의 찾지 못했다 — 패턴이 깨졌는지 확인")

        // (2) 상태에 따라 글이 바뀌는 제목·캡션의 수식어 사슬.
        let lines = src.components(separatedBy: "\n")
        var chains = 0
        for (idx, l) in lines.enumerated()
        where l.contains("Text(nfL(isCleared ?") || l.contains("Text(nfL(context.isStale ?") {
            var chain = l
            var j = idx + 1
            while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).hasPrefix(".") {
                chain += "\n" + lines[j]; j += 1
            }
            chains += 1
            if checkColors(chain, "상태 의존 제목(\(idx + 1)행)") == 0 {
                bad.append("상태 의존 제목(\(idx + 1)행): 명시적 중립색이 없다")
            }
        }
        XCTAssertGreaterThanOrEqual(chains, 3, "상태 의존 제목을 거의 찾지 못했다 — 패턴이 깨졌는지 확인")

        // HeroTimer·DICenter의 종료 문구는 흰색(DC.label)이다 — 오너가 지목한 두 표면을 이름으로도 고정한다.
        XCTAssertEqual(src.components(separatedBy: "Text(nfL(\"MIN. ENDED\"))").count - 1, 2,
                       "'MIN. ENDED' 종료 문구가 두 곳(잠금화면 히어로·Dynamic Island 중앙)이 아니다")
        let endedText = try NSRegularExpression(pattern: #"Text\(nfL\("MIN\. ENDED"\)\)\s*\n\s*\.foregroundColor\(DC\.label\)"#)
        XCTAssertEqual(endedText.numberOfMatches(in: src, range: NSRange(src.startIndex..., in: src)), 2,
                       "'MIN. ENDED' 종료 문구가 흰색(DC.label)이 아니다")
        XCTAssertTrue(bad.isEmpty, "삼항식 밖의 종료 분기에 중립이 아닌 색이 있다: \(bad)")
    }

    // MARK: - W2. 시각 라벨과 해제 상태는 다른 문자열이어야 한다 (v2.2: FLY AT/FLY OK → MIN. WAIT ENDS/ENDED)

    func testW2_flyAtAndFlyOkDifferInEveryLocale() throws {
        let fm = FileManager.default
        let widgetDir = repoRoot.appendingPathComponent("NoFlyWidget")
        let lprojs = (try fm.contentsOfDirectory(atPath: widgetDir.path))
            .filter { $0.hasSuffix(".lproj") }.sorted()
        XCTAssertGreaterThanOrEqual(lprojs.count, 14, "위젯 로케일이 줄었다: \(lprojs.count)")

        var same: [String] = []
        for l in lprojs {
            let path = widgetDir.appendingPathComponent(l).appendingPathComponent("Localizable.strings")
            guard let text = try? String(contentsOf: path, encoding: .utf8) else { continue }
            func value(_ key: String) -> String? {
                guard let r = text.range(of: "\"\(key)\"") else { return nil }
                let rest = text[r.upperBound...]
                guard let eq = rest.range(of: "=") else { return nil }
                let after = rest[eq.upperBound...]
                guard let open = after.range(of: "\""),
                      let close = after[open.upperBound...].range(of: "\"") else { return nil }
                return String(after[open.upperBound..<close.lowerBound])
            }
            // v2.2 lane E: 'FLY AT'/'FLY OK'(비행 가능 판정)는 'MIN. WAIT ENDS'(시각 라벨)/'MIN. WAIT ENDED'·'MIN. ENDED'
            //   (종료 상태)로 교체됐다. 같은 불변식 — 시각 라벨과 상태 문구는 어느 로케일에서도 달라야 한다.
            guard let at = value("MIN. WAIT ENDS") else {
                same.append("\(l): MIN. WAIT ENDS 없음"); continue
            }
            for stateKey in ["MIN. WAIT ENDED", "MIN. ENDED"] {
                guard let ok = value(stateKey) else { same.append("\(l): \(stateKey) 없음"); continue }
                if at == ok { same.append("\(l.replacingOccurrences(of: ".lproj", with: "")): \"\(at)\"") }
            }
        }
        XCTAssertTrue(same.isEmpty,
            "\"MIN. WAIT ENDS\"(시각 라벨)과 종료 상태 문구가 같거나 빠진 로케일이 있다 — "
            + "제한 중 잠금화면이 해제 문구를 띄운다: \(same)")
    }

    // MARK: - W3. 연장된 비행금지는 이전 활동을 종료해야 한다

    func testW3_supersededActivitiesAreEndedNotJustExpiredOnes() throws {
        let src = try String(
            contentsOf: repoRoot.appendingPathComponent("DiveComputer/NoFlyLiveActivityManager.swift"),
            encoding: .utf8)
        XCTAssertTrue(src.contains("cleanupStaleActivities(supersededBy: noFlyUntil)"),
            "새 비행금지 시작 시 '다른 종료시각의 활성 활동'을 정리하지 않는다 — "
            + "앱이 종료된 상태에서 반복 다이빙이 오면 잠금화면에 카드가 두 개 남는다")
        XCTAssertTrue(src.contains("if remaining <= 0 || isSuperseded {"),
            "정리 조건이 만료분만 보고 있다(supersededBy가 무시된다)")
        XCTAssertTrue(src.contains("abs(activity.content.state.noFlyEndDate.timeIntervalSince(target)) >= 2"),
            "같은 다이브(±2s) 판정이 사라졌다 — 방금 채택한 활동까지 종료하면 카운트다운이 깜빡인다")
    }
}
