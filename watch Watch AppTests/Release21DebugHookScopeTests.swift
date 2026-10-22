//
//  Release21DebugHookScopeTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-23): 캡처 훅은 출시 바이너리에 닿지 않는다.
//
//  종전: DiveMainView가 `-promoLegacy`/`-promoV5`를 #if DEBUG 밖에서 두 곳에서 직접 읽었다. 둘 다 다이브
//  계기판의 레이아웃을 계산하므로, 출시 빌드에도 '다이버가 아닌' 입력(런치 인자)이 다이버의 레이아웃 선택을
//  뒤집을 수 있는 경로가 열려 있었다. 프로젝트의 다른 프로모/디버그 훅은 전부 DEBUG로 가둬져 있다
//  (watchApp.swift의 PromoCapture — Release에서 false).
//
//  이 테스트는 소스를 읽어 그 두 인자가 #if DEBUG 영역 밖에 있으면 실패한다.
//  · 영역 판정은 '가장 가까운 줄'이 아니라 #if / #elseif / #else / #endif 중첩을 추적한다.
//  · 주석은 제거하고 본다 — 2.1 점검에서 '금지 문자열을 인용한 주석'에 걸린 소스 계약 테스트가 실제로 있었다.
//  · 아무것도 못 찾아서 통과하는 일이 없도록, DEBUG 안에 실제로 남아 있는지도 함께 요구한다(캡처 도구는
//    DEBUG 빌드에서 계속 동작해야 한다).
//

import XCTest
@testable import watch_Watch_App

final class Release21DebugHookScopeTests: XCTestCase {

    /// 캡처 전용 런치 인자 — Release 바이너리에서 읽혀서는 안 된다.
    private let captureFlags = ["-promoLegacy", "-promoV5"]

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 아예 발견하지 못한다(2.0.1 감사에서 2건).
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - 주석 제거 (문자열 리터럴 안의 // 는 살린다)

    private func strippingComments(_ line: String) -> String {
        var out = ""
        var inString = false
        var escaped = false
        var previous: Character? = nil
        for ch in line {
            if inString {
                out.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                previous = ch
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); previous = ch; continue }
            if ch == "/" && previous == "/" {
                out.removeLast()          // 앞의 '/' 도 주석의 일부
                return out
            }
            out.append(ch)
            previous = ch
        }
        return out
    }

    // MARK: - #if DEBUG 영역 추적

    /// `#if` 조건이 DEBUG 전용인가 — `&&`로 나눈 항 중 하나가 정확히 DEBUG일 때만 참(보수적으로: `||`는 인정하지 않는다).
    private func conditionIsDebugOnly(_ condition: String) -> Bool {
        guard !condition.contains("||") else { return false }
        return condition.components(separatedBy: "&&")
            .contains { $0.trimmingCharacters(in: .whitespaces) == "DEBUG" }
    }

    /// 각 줄이 DEBUG에서만 컴파일되는 영역 안인지 — 중첩된 #if/#elseif/#else/#endif를 따라간다.
    /// 반환: (줄 번호(1-based), 주석 제거된 본문, DEBUG 영역 여부)
    private func linesWithDebugScope(_ source: String) -> [(line: Int, text: String, inDebug: Bool)] {
        var stack: [Bool] = []          // 프레임마다 '현재 분기가 DEBUG 전용인가'
        var result: [(Int, String, Bool)] = []

        for (index, rawLine) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let text = strippingComments(String(rawLine))
            let trimmed = text.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("#if") {
                let condition = String(trimmed.dropFirst("#if".count))
                stack.append(conditionIsDebugOnly(condition))
                continue                                 // 지시자 줄 자체는 검사 대상이 아니다
            }
            if trimmed.hasPrefix("#elseif") {
                let condition = String(trimmed.dropFirst("#elseif".count))
                if !stack.isEmpty { stack[stack.count - 1] = conditionIsDebugOnly(condition) }
                continue
            }
            if trimmed.hasPrefix("#else") {
                // #if DEBUG 의 else 분기는 Release 분기다.
                if !stack.isEmpty { stack[stack.count - 1] = false }
                continue
            }
            if trimmed.hasPrefix("#endif") {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }

            result.append((index + 1, text, stack.contains(true)))
        }

        XCTAssertTrue(stack.isEmpty, "#if/#endif 짝이 맞지 않는다 — 영역 판정을 신뢰할 수 없다")
        return result.map { (line: $0.0, text: $0.1, inDebug: $0.2) }
    }

    // MARK: - 파서 자체 검증 (가장 가까운 줄 매칭으로 대충 통과하지 못하도록)

    func testTheRegionTrackerFollowsNesting() {
        let sample = """
        a
        #if DEBUG
        b
        #if os(watchOS)
        c
        #endif
        #else
        d
        #endif
        e
        #if os(watchOS)
        #if DEBUG
        f
        #else
        g
        #endif
        #endif
        #if DEBUG || RELEASE_CAPTURE
        h
        #endif
        #if DEBUG && os(watchOS)
        i
        #endif
        """
        var scope: [String: Bool] = [:]
        for row in linesWithDebugScope(sample) {
            let key = row.text.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { scope[key] = row.inDebug }
        }
        XCTAssertEqual(scope["a"], false)
        XCTAssertEqual(scope["b"], true)
        XCTAssertEqual(scope["c"], true, "DEBUG 안의 중첩 #if 안쪽도 DEBUG 영역이다")
        XCTAssertEqual(scope["d"], false, "#if DEBUG 의 #else 는 Release 분기")
        XCTAssertEqual(scope["e"], false, "#endif 이후로 영역이 닫혀야 한다")
        XCTAssertEqual(scope["f"], true)
        XCTAssertEqual(scope["g"], false)
        XCTAssertEqual(scope["h"], false, "`||`는 DEBUG 전용이 아니다")
        XCTAssertEqual(scope["i"], true)
    }

    func testCommentsAreStrippedButStringLiteralsSurvive() {
        XCTAssertEqual(strippingComments("let a = 1 // -promoLegacy").trimmingCharacters(in: .whitespaces),
                       "let a = 1")
        XCTAssertEqual(strippingComments("// 캡처 인자 -promoV5 설명").trimmingCharacters(in: .whitespaces), "")
        XCTAssertTrue(strippingComments("if a.contains(\"-promoLegacy\") { }").contains("-promoLegacy"),
                      "문자열 리터럴은 남아야 한다 — 아니면 이 테스트는 아무것도 검사하지 않는다")
        XCTAssertTrue(strippingComments("let u = \"https://x\" // 주석").contains("https://x"),
                      "문자열 안의 // 는 주석이 아니다")
    }

    // MARK: - 본 계약

    func testCaptureFlagsNeverReachTheReleaseBinary() throws {
        let path = "watch Watch App/DiveMainView.swift"
        let rows = linesWithDebugScope(try source(path))

        var guardedHits = 0
        for row in rows {
            for flag in captureFlags where row.text.contains(flag) {
                XCTAssertTrue(row.inDebug,
                              "\(path):\(row.line) — 캡처 인자 \(flag)가 #if DEBUG 밖에 있다. "
                              + "출시 빌드에서 런치 인자가 다이버의 레이아웃 선택을 뒤집는 입력 경로가 된다. "
                              + "PromoLayoutOverride를 통해 읽어라.")
                if row.inDebug { guardedHits += 1 }
            }
        }

        XCTAssertGreaterThan(guardedHits, 0,
                             "\(path)에서 캡처 인자를 하나도 찾지 못했다 — 캡처 도구(-promoLegacy/-promoV5)는 "
                             + "DEBUG 빌드에서 계속 동작해야 한다. 지우지 말고 가두는 것이 이 변경의 목적이다.")
    }

    /// 두 호출부가 각자 인자를 읽던 구조로 돌아가지 않도록, 해석은 한 곳(PromoLayoutOverride)에서만 한다.
    func testTheLayoutOverrideHasASingleResolver() throws {
        let path = "watch Watch App/DiveMainView.swift"
        let rows = linesWithDebugScope(try source(path))
        let body = rows.map { $0.text }.joined(separator: "\n")

        XCTAssertTrue(body.contains("enum PromoLayoutOverride"),
                      "레이아웃 캡처 오버라이드 헬퍼가 없다")
        XCTAssertTrue(body.contains("static func resolve(userSetting: Bool) -> Bool"),
                      "PromoLayoutOverride.resolve(userSetting:)가 두 호출부의 단일 진입점이다")

        let callSites = rows.filter { $0.text.contains("PromoLayoutOverride.resolve(") }
        XCTAssertEqual(callSites.count, 2,
                       "레이아웃을 계산하는 호출부는 둘(ScubaMainScreenV2 인자 · idle 탈출구)이다 — "
                       + "현재 \(callSites.count)곳. 새 호출부를 만들었다면 이 수를 함께 갱신하라.")
        for site in callSites {
            XCTAssertTrue(site.text.contains("settingsManager.activeDisplayConfig.useLegacyDiveLayout"),
                          "\(path):\(site.line) — 오버라이드가 없을 때의 값은 사용자 설정이어야 한다")
        }
    }

    /// v2.2 (2026-09-28): `-promoProductionChrome`(스토어·웹사이트 캡처용)은 **화면 표시만** 바꾼다.
    ///   인자는 DEBUG 영역에서만 읽히고, 소비처는 계기 화면(ScubaMainScreenV2)에 넘기는 isDebugMode 한 곳뿐이며,
    ///   상태 엔진 입력(StateEngineInput.isDebugMode)은 종전 그대로 디버그 모드를 받는다 — 캡처가 FSM을 바꾸면 찍힌 화면이
    ///   실제 동작과 달라진다.
    func testTheProductionChromeCaptureHookOnlyTouchesTheScreen() throws {
        let appPath = "watch Watch App/watchApp.swift"
        let appRows = linesWithDebugScope(try source(appPath))
        let flagRows = appRows.filter { $0.text.contains("-promoProductionChrome") }
        XCTAssertFalse(flagRows.isEmpty, "\(appPath)에서 -promoProductionChrome을 찾지 못했다")
        for row in flagRows {
            XCTAssertTrue(row.inDebug, "\(appPath):\(row.line) — 캡처 인자가 #if DEBUG 밖에서 읽힌다")
        }

        let viewPath = "watch Watch App/DiveMainView.swift"
        let viewRows = linesWithDebugScope(try source(viewPath))
        let consumers = viewRows.filter { $0.text.contains("PromoCapture.hidesDebugChrome") }
        XCTAssertEqual(consumers.count, 1, "소비처는 계기 화면에 넘기는 isDebugMode 한 곳이어야 한다 — 현재 \(consumers.count)곳")
        XCTAssertTrue(consumers.first?.text.contains("isDebugMode: sensorManager.debugModeActive && !PromoCapture.hidesDebugChrome") ?? false,
                      "훅은 화면에 넘기는 디버그 표시만 끈다")
        let engineInputs = viewRows.filter {
            $0.text.trimmingCharacters(in: .whitespaces) == "isDebugMode: sensorManager.debugModeActive,"
        }
        XCTAssertEqual(engineInputs.count, 1,
                       "StateEngineInput.isDebugMode는 훅 없이 디버그 모드를 그대로 받아야 한다 — 현재 \(engineInputs.count)곳")
    }
}
