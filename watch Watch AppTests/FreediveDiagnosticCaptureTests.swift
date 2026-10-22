//
//  FreediveDiagnosticCaptureTests.swift
//  watch Watch AppTests
//
//  개발자 모드 진단 CSV가 프리다이브 세션에서도 열리고 닫힌다.
//  6 m 아래의 HealthKit 배달(hk_sample·hk_pump)과 CoreMotion 한계 상태(cm_meas)를 프리다이브 잠수마다 읽으려면 파일이 있어야 한다 —
//  수집 시작은 스쿠버 다이브 시작과 수중 재부팅 재개에만 있었다.
//
//  고정하는 것:
//    [1] 세션 시작: 안전 고지 게이트를 지난 뒤(새 세션·재개 모두), 워크아웃 시작보다 앞에서 연다.
//    [2] 세션 끝: 워크아웃 정지 뒤에 닫고 보낸다 — 스쿠버 다이브 끝과 같은 한 함수(finishDiagnosticCapture).
//    [3] 그 함수는 고아 회수를 stop() 앞에서 한다(DiagnosticEventLogTests의 회수 계약을 그대로 지킨다).
//

import XCTest
@testable import watch_Watch_App

final class FreediveDiagnosticCaptureTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func mainView() throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveMainView.swift"), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.components(separatedBy: "\n")
            .map { line -> String in
                var inString = false, escaped = false, previousWasSlash = false
                var index = line.startIndex
                while index < line.endIndex {
                    let c = line[index]
                    if inString {
                        if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                        previousWasSlash = false
                    } else if c == "\"" {
                        inString = true; previousWasSlash = false
                    } else if c == "/" {
                        if previousWasSlash { return String(line[..<line.index(before: index)]) }
                        previousWasSlash = true
                    } else {
                        previousWasSlash = false
                    }
                    index = line.index(after: index)
                }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    private func index(_ needle: String, in hay: String, _ what: String) throws -> String.Index {
        try XCTUnwrap(hay.range(of: needle), "\(what)를 찾지 못했다: \(needle)").lowerBound
    }

    func testTheFreediveSessionOpensTheCaptureAfterTheSafetyGateAndBeforeTheWorkout() throws {
        let begin = try body(of: "private func beginFreediveSession(startWorkout: Bool) {", in: try mainView())
        let gate = try index("guard FreediveSafetyNotice.acceptedVersion >= FreediveSafetyNotice.currentVersion else {", in: begin, "안전 고지 게이트")
        let newSession = try index("freediveEngine.startSession(logTag:", in: begin, "새 세션 시작")
        let open = try index("if isDiagnosticLoggingEnabled { DiveDebugLogger.shared.start() DiveDebugLogger.shared.event(\"freedive_start\", [(\"discipline\", freediveSessionDiscipline.rawValue), (\"resumed\", resumedExistingSession ? \"1\" : \"0\")]) }",
                             in: begin, "프리다이브 진단 수집 시작")
        let workout = try index("sessionController.startFreediveWorkout()", in: begin, "워크아웃 시작")
        XCTAssertLessThan(gate, open, "안전 고지 전에 수집을 연다 — 고지를 거절한 세션의 파일이 남는다")
        XCTAssertLessThan(newSession, open, "수집이 새 세션 분기 안에 있다 — 재개한 세션은 파일을 열지 않는다")
        XCTAssertLessThan(open, workout, "워크아웃 시작 뒤에 연다 — 시작 진단 줄(start_request·series_open)이 파일에 없다")
        XCTAssertEqual(begin.components(separatedBy: "DiveDebugLogger.shared.start()").count - 1, 1)
        XCTAssertTrue(begin.contains("resumedExistingSession = true let mapped = freediveDiscipline(fromLogTag: resumed.disciplineTag)"),
                      "재개 여부가 재개 분기에서 세워지지 않는다")
    }

    func testBothSessionEndsCloseTheCaptureThroughOneFunction() throws {
        let main = try mainView()
        let end = try body(of: "private func endFreediveSession() {", in: main)
        let stopWorkout = try index("sensorManager.stopDiveWorkout { }", in: end, "워크아웃 정지")
        let close = try index("finishDiagnosticCapture()", in: end, "진단 수집 종료")
        XCTAssertLessThan(stopWorkout, close, "워크아웃 정지 전에 닫는다 — 정지 진단 줄이 파일에 없다")
        let scuba = try body(of: "private func finalizeScubaDiveEnd(logMessage: String) {", in: main)
        let scubaClose = try index("finishDiagnosticCapture()", in: scuba, "스쿠버 진단 수집 종료")
        let reset = try index("sensorManager.hardResetDiveSession(reason:", in: scuba, "센서 리셋")
        XCTAssertLessThan(scubaClose, reset, "스쿠버 다이브 끝의 수집 종료가 센서 리셋 뒤로 밀렸다")
        let code = compact(main)
        XCTAssertEqual(code.components(separatedBy: "finishDiagnosticCapture()").count - 1, 3, "정의 하나와 호출 둘(스쿠버·프리다이브)이 아니다")
        let helper = try body(of: "private func finishDiagnosticCapture() {", in: main)
        let sweep = try index("for orphanPath in DiveDebugLogger.shared.orphanedLogPaths() {", in: helper, "고아 회수")
        let stop = try index("if let csvPath = DiveDebugLogger.shared.stop() { WatchConnectivityManager.shared.sendDebugCSV(filePath: csvPath) }", in: helper, "수집 종료·전송")
        XCTAssertLessThan(sweep, stop, "회수가 stop() 뒤다 — 방금 닫은 파일이 고아로 잡혀 두 번 보내진다")
        XCTAssertTrue(helper.hasPrefix("if isDiagnosticLoggingEnabled { for orphanPath in"), "회수가 수집 게이트 밖이다")
    }

    // 한 세션의 잠수들이 한 파일에 쌓이므로 잠수 경계와 늦은 최대 반영을 이벤트 행으로 남기고, 문맥 칸(phase·sessionState)을 채운다 —
    // 없으면 수영장 시험의 '잠수마다 기록 최대 vs cm_meas 실측 최대' 비교가 행을 수심으로 짐작해 잠수에 나눠야 한다.
    func testTheCaptureMarksDipBoundariesTheLateFoldAndTheContext() throws {
        let main = try mainView()
        let handler = try body(of: "private func handleFreediveEvent(_ event: FreediveStateEngine.Event) {", in: main)
        XCTAssertTrue(handler.contains("case .diveStarted: WKInterfaceDevice.current().play(.start) if DiveDebugLogger.shared.isLogging { DiveDebugLogger.shared.event(\"fd_dip_start\", [(\"index\", \"\\(freediveEngine.subDives.count + 1)\")]) }"),
                      "잠수 시작 행이 없거나 워터락 무장 뒤로 밀렸다")
        XCTAssertTrue(handler.contains("case .diveEnded(let sub): WKInterfaceDevice.current().play(.stop) if DiveDebugLogger.shared.isLogging { DiveDebugLogger.shared.event(\"fd_dip_end\", freediveDipEndFields(sub)) }"),
                      "잠수 끝 행이 없다")
        let fields = try body(of: "private func freediveDipEndFields(_ sub: FreediveSubDive) -> [(String, String)] {", in: main)
        for field in ["(\"index\", \"\\(sub.index)\")", "(\"max\", String(format: \"%.3f\", sub.maxDepth))",
                      "(\"samples\", \"\\(sub.depthSamples?.count ?? 0)\")", "(\"held\", \"\\(sub.heldSampleIndices?.count ?? 0)\")",
                      "(\"incomplete\", sub.incomplete == true ? \"1\" : \"0\")"] {
            XCTAssertTrue(fields.contains(field), "fd_dip_end 행에 \(field) 칸이 없다")
        }
        let tick = try body(of: "private func tickFreedive() {", in: main)
        XCTAssertTrue(tick.contains("if DiveDebugLogger.shared.isLogging { DiveDebugLogger.shared.setContext(.init(phase: \"freedive\", safetyStopPhase: \"-\", sessionState: freediveEngine.phase.rawValue)) }"),
                      "프리다이브 행의 문맥 칸이 비어 있다")
        XCTAssertTrue(tick.contains("freediveEngine.noteLateMaxDepth(lateMax) { addLog(\"📏 Late HK batch max folded into freedive dive max: \\(String(format: \"%.1f\", lateMax))m\") if DiveDebugLogger.shared.isLogging { DiveDebugLogger.shared.event(\"fd_late_max\", [(\"max\", String(format: \"%.3f\", lateMax))]) } }"),
                      "늦은 최대 반영이 CSV에 남지 않는다")
        // 문맥은 수동(STA/DYN) 경로에도 들어간다 — 수심 종목 가드보다 앞이다.
        let context = try index("DiveDebugLogger.shared.setContext(", in: tick, "문맥")
        let manual = try index("guard freediveSessionDiscipline.usesDepthSensor else {", in: tick, "수동 경로 가드")
        XCTAssertLessThan(context, manual)
    }
}
