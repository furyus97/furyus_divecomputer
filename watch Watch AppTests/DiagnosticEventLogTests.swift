//
//  DiagnosticEventLogTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (출시 게이트 진단): 개발자 모드 CSV가 실기기 출시 게이트에 답할 수 있어야 한다.
//  종전 상태:
//   (1) 헤더가 '기록한다'고 적은 phase/safetyStopPhase/sessionState 세 칸이, 두 라이터 모두
//       인자를 주지 않아 **모든 다이브의 모든 행에서** 비어 있었다.
//   (2) 수면 자동 종료 판정(무장·거부·물 밖 종료·감압 보류)은 addLog(메모리 500줄)에만 남아
//       CSV로도 폰으로도 나가지 않았다 — 오너 결정 2026-09-13의 풀 검증을 할 수 없었다.
//   (3) 수중 재부팅으로 재개된 다이브는 CSV를 한 줄도 쓰지 않고, 재부팅 전 파일도 전송되지 않았다.
//   (4) latestHKMeasurementTime은 "진단 로그용"이라는 주석과 함께 대입만 되고 읽히지 않았다.
//   (5) 실패한 진단 CSV 전송은 어떤 재시도 큐에도 들어가지 않았다.
//
//  이 테스트가 고정하는 것: 행 형식(헤더와 같은 칸 수), 문맥 칸 채우기와 **명시 인자 우선**,
//  **문맥을 넣는 생산자 배선**(이게 없으면 로거 폴백만 고치고 결함은 그대로 나간다),
//  하트비트 스로틀(감압 보류가 매 틱 fsync하지 않는다 / 판정 행은 절대 스로틀되지 않는다),
//  센서 스트림 행의 flush 규칙, '수집이 꺼지면 한 바이트도 쓰지 않는다', 게이트별 배선,
//  그리고 고아 파일 회수가 **입수 순간이 아니라 다이브 종료**에 돈다는 타이밍 결정.
//  시뮬레이터에는 시스템 워터락도 CM도 없으므로 배선은 소스를 읽어 고정한다(TickOrderContractTests와 같은 이유).
//

import XCTest
@testable import watch_Watch_App

final class DiagnosticEventLogTests: XCTestCase {

    // MARK: - 헬퍼 (#filePath는 private 헬퍼에만 — test 메서드는 인자를 가질 수 없다)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func watchSource(_ name: String) throws -> String {
        let url = repoRoot().appendingPathComponent("watch Watch App").appendingPathComponent(name)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// 주석·빈 줄·전처리기 줄을 뺀 '바로 위 n개 코드 줄' + 해당 줄.
    ///   고정 줄 수를 그대로 자르면 주석이 창을 잡아먹어 게이트가 밀려난다 — 먼저 거르고 센다.
    private func codeWindow(_ lines: [String], before i: Int, count: Int) -> String {
        let prior = lines[0..<i]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") && !$0.hasPrefix("#") }
        return (Array(prior.suffix(count)) + [lines[i]]).joined(separator: " ")
    }

    private func freshLogger() throws -> DiveDebugLogger {
        let logger = DiveDebugLogger.shared
        logger.stop()   // 다른 테스트/이전 실행의 잔재 (XCTest는 한 프로세스에서 직렬 실행)
        logger.start()
        guard logger.logFilePath != nil else { throw XCTSkip("Documents를 쓸 수 없어 로거를 시작하지 못했다") }
        return logger
    }

    private func rows(of path: String) throws -> [String] {
        try String(contentsOfFile: path, encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    private func sliceText(_ s: String, from start: String, to end: String) -> String {
        guard let a = s.range(of: start),
              let b = s.range(of: end, range: a.upperBound..<s.endIndex) else {
            XCTFail("구간을 찾지 못했다: '\(start)' … '\(end)' — 코드가 옮겨졌다면 이 계약을 함께 옮겨라")
            return ""
        }
        return String(s[a.lowerBound..<b.lowerBound])
    }

    /// 함수 본문(4칸 들여쓴 닫는 중괄호까지) — ScubaSurfaceEndWiringContractTests와 같은 방식.
    private func functionBody(_ s: String, _ signature: String) -> String {
        sliceText(s, from: signature, to: "\n    }\n")
    }

    /// tick1s() 본문 줄(중괄호 균형).
    private func tick1sLines(_ src: String) -> [String] {
        let lines = src.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("private func tick1s() {") }) else {
            XCTFail("tick1s()를 찾지 못했다 — 이름이 바뀌었다면 이 계약을 함께 옮겨라")
            return []
        }
        var depth = 0
        for i in start..<lines.count {
            depth += lines[i].filter { $0 == "{" }.count
            depth -= lines[i].filter { $0 == "}" }.count
            if i > start && depth == 0 { return Array(lines[start...i]) }
        }
        XCTFail("tick1s() 본문 끝을 찾지 못했다")
        return []
    }

    // MARK: - 행 형식

    func testEventRowKeepsTwentyTwoColumns() {
        let row = DiveDebugLogger.eventRow(
            at: Date(timeIntervalSince1970: 1_700_000_000.25),
            code: "surface_end",
            fields: [("unlock", "end"), ("credit", "120.0")],
            context: DiveDebugLogger.Context(phase: "diving",
                                             safetyStopPhase: "inactive",
                                             sessionState: "surfacing"))
        XCTAssertTrue(row.hasSuffix("\n"), "행이 개행으로 끝나지 않는다")
        let cols = row.trimmingCharacters(in: .newlines).components(separatedBy: ",")
        let headerCols = DiveDebugLogger.csvHeader
            .trimmingCharacters(in: .newlines).components(separatedBy: ",")
        XCTAssertEqual(cols.count, headerCols.count,
                       "이벤트 행의 칸 수가 헤더와 다르다 — 이벤트 행이 수심 칸을 밀어 넣어 기존 CSV 파서가 조용히 잘못된 열을 읽는다")
        XCTAssertEqual(cols.count, 22)
        XCTAssertEqual(cols[0], "1700000000.250")
        XCTAssertEqual(headerCols[13], "phase")
        XCTAssertEqual(headerCols[14], "safetyStopPhase")
        XCTAssertEqual(headerCols[16], "sessionState")
        XCTAssertEqual(headerCols[21], "reason")
        XCTAssertEqual(cols[13], "diving", "phase 칸(14번째)이 아니다")
        XCTAssertEqual(cols[14], "inactive", "safetyStopPhase 칸(15번째)이 아니다")
        XCTAssertEqual(cols[16], "surfacing", "sessionState 칸(17번째)이 아니다")
        XCTAssertEqual(cols[21], "evt=surface_end|unlock=end|credit=120.0",
                       "값이 마지막 reason 칸에 evt=…|k=v 형식으로 들어가지 않는다")
        for i in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15, 17, 18, 19, 20] {
            XCTAssertEqual(cols[i], "",
                           "이벤트 행이 수심 칸 \(i + 1)을 채운다 — 10 Hz 행과 섞여 프로파일이 오염된다")
        }
    }

    func testEventRowSanitizesSeparators() {
        let row = DiveDebugLogger.eventRow(
            at: Date(timeIntervalSince1970: 0), code: "cm_meas",
            fields: [("note", "a,b|c\nd\"e")],
            context: DiveDebugLogger.Context())
        XCTAssertEqual(row.trimmingCharacters(in: .newlines).components(separatedBy: ",").count, 22,
                       "값 안의 쉼표가 칸을 늘린다 — 따옴표 없이 22칸을 유지한다는 전제가 깨졌다")
        XCTAssertFalse(row.contains("\""), "값의 따옴표가 그대로 들어간다")
        XCTAssertTrue(row.hasSuffix("evt=cm_meas|note=a;b/c d'e\n"),
                      "구분자 치환 규칙이 , → ; · | → / · 개행 → 공백 · \" → ' 가 아니다")
    }

    // MARK: - 문맥 칸 (핵심 결함 1)

    func testTenHertzRowsCarryTheFsmContext() throws {
        let logger = try freshLogger()
        logger.setContext(DiveDebugLogger.Context(phase: "diving",
                                                  safetyStopPhase: "counting120",
                                                  sessionState: "surfacing"))
        logger.log(cmDepth: 5.0, hkDepth: nil, rawDepth: 5.0, effectiveRaw: 5.0, kalmanOut: 5.0,
                   displayDepth: 5.0, internalDepth: 5.0, isDiveActive: true, zeroCounter: 0,
                   lastValidDepth: 5.0, sensorFreshness: "live", depthRate: 0.0)
        let finished = try XCTUnwrap(logger.stop())
        defer { try? FileManager.default.removeItem(atPath: finished) }
        let r = try rows(of: finished)
        XCTAssertEqual(r.count, 2, "헤더 + 데이터 1행이 아니다")
        let cols = r[1].components(separatedBy: ",")
        XCTAssertEqual(cols.count, 22)
        XCTAssertEqual(cols[13], "diving",
                       "phase 칸이 비어 있다 — 헤더가 기록한다고 적어 둔 칸이 모든 다이브에서 비어 있던 바로 그 결함")
        XCTAssertEqual(cols[14], "counting120", "safetyStopPhase 칸이 비어 있다")
        XCTAssertEqual(cols[16], "surfacing", "sessionState 칸이 비어 있다")
    }

    /// 이벤트 행도 같은 문맥을 싣는다. CSV 헤더 주석이 '조기 반환 틱에서는 10 Hz 행의 문맥이 한 틱 낡을 수
    ///   있으니 판정은 이벤트 행을 기준으로 읽어라'고 안내하므로, **이벤트 행의 문맥이 비면 그 안내가 거짓이 된다.**
    ///   event()가 저장된 문맥 대신 Context()를 넘기는 변형을 잡는다.
    func testEventRowsCarryTheStoredContext() throws {
        let logger = try freshLogger()
        logger.setContext(DiveDebugLogger.Context(phase: "hold",
                                                  safetyStopPhase: "pending",
                                                  sessionState: "diving"))
        logger.event("surface_end", [("unlock", "armed")])
        let finished = try XCTUnwrap(logger.stop())
        defer { try? FileManager.default.removeItem(atPath: finished) }
        let r = try rows(of: finished)
        XCTAssertEqual(r.count, 2, "헤더 + 이벤트 1행이 아니다")
        let cols = r[1].components(separatedBy: ",")
        XCTAssertEqual(cols.count, 22)
        XCTAssertEqual(cols[13], "hold",
                       "이벤트 행의 phase 칸이 비었다 — CSV를 읽는 사람에게 '판정은 이벤트 행 기준'이라고 적어 두고 그 행의 문맥이 없다")
        XCTAssertEqual(cols[14], "pending")
        XCTAssertEqual(cols[16], "diving")
        XCTAssertEqual(cols[21], "evt=surface_end|unlock=armed")
    }

    /// 명시 인자는 문맥보다 우선한다 — 무조건 문맥으로 덮는 구현을 잡는다.
    func testExplicitArgumentsOutrankTheContext() throws {
        let logger = try freshLogger()
        logger.setContext(DiveDebugLogger.Context(phase: "ctx", safetyStopPhase: "ctx", sessionState: "ctx"))
        logger.log(cmDepth: nil, hkDepth: nil, rawDepth: 1, effectiveRaw: 1, kalmanOut: 1,
                   displayDepth: 1, internalDepth: 1, isDiveActive: true, zeroCounter: 0,
                   lastValidDepth: 1, sensorFreshness: "live", depthRate: 0,
                   phase: "explicit", safetyStopPhase: "explicitStop", sessionState: "explicitSession")
        let finished = try XCTUnwrap(logger.stop())
        defer { try? FileManager.default.removeItem(atPath: finished) }
        let cols = try rows(of: finished)[1].components(separatedBy: ",")
        XCTAssertEqual(cols[13], "explicit",
                       "명시 인자를 1 Hz 문맥이 덮어쓴다 — 실제 값을 넘기는 호출부가 생기면 낡은 문맥으로 조용히 바뀐다")
        XCTAssertEqual(cols[14], "explicitStop")
        XCTAssertEqual(cols[16], "explicitSession")
    }

    // MARK: - 스로틀 (감압 보류 무한 1 Hz fsync)

    func testHeartbeatThrottleKeepsOneRowPerIntervalAndZeroKeepsEveryRow() throws {
        let logger = try freshLogger()
        logger.event("beat", minInterval: 600, [("n", "1")])
        logger.event("beat", minInterval: 600, [("n", "2")])
        logger.event("decision", [("n", "1")])
        logger.event("decision", [("n", "2")])
        let finished = try XCTUnwrap(logger.stop())
        defer { try? FileManager.default.removeItem(atPath: finished) }
        let text = try String(contentsOfFile: finished, encoding: .utf8)
        XCTAssertTrue(text.contains("evt=beat|n=1"), "하트비트 첫 행이 없다")
        XCTAssertFalse(text.contains("evt=beat|n=2"),
                       "간격 안의 두 번째 하트비트가 기록된다 — 감압 보류 상태에서 1 Hz로 행 + fsync가 무한히 쌓인다")
        XCTAssertTrue(text.contains("evt=decision|n=1"))
        XCTAssertTrue(text.contains("evt=decision|n=2"),
                      "minInterval 0인데도 버려진다 — 자동 종료 판정 행이 사라진다")
    }

    func testSurfaceEndIntervalThrottlesOnlyTheStandingStates() {
        typealias U = ScubaSurfaceEndPolicy.UnlockDecision
        typealias O = ScubaSurfaceEndPolicy.OutOfWaterDecision
        let decisive: [(U, O)] = [
            (.end, .none),
            (.armed, .none),
            (.refused(.depthAtUnlock), .none),
            (.refused(.windowExpired), .none),
            (.refused(.decoObligation), .deferredForDeco),
            (.none, .end)
        ]
        for (u, o) in decisive {
            XCTAssertEqual(DiveDebugLogger.surfaceEndInterval(unlock: u, outOfWater: o, exitEvidence: true), 0,
                           "판정이 움직인 틱(\(u)/\(o))이 스로틀된다 — 그 다이브의 자동 종료 판정 기록이 통째로 사라질 수 있다")
            XCTAssertEqual(DiveDebugLogger.surfaceEndInterval(unlock: u, outOfWater: o, exitEvidence: false), 0)
        }
        XCTAssertEqual(DiveDebugLogger.surfaceEndInterval(unlock: .none, outOfWater: .deferredForDeco, exitEvidence: true), 10,
                       "감압 보류가 스로틀되지 않는다 — 수면 간격 내내 매 틱 한 줄 + 메인스레드 fsync (기존 addLog도 30 s 스로틀이다)")
        XCTAssertEqual(DiveDebugLogger.surfaceEndInterval(unlock: .none, outOfWater: .deferredForDeco, exitEvidence: false), 10)
        XCTAssertEqual(DiveDebugLogger.surfaceEndInterval(unlock: .none, outOfWater: .none, exitEvidence: true), 10,
                       "물 밖 대기 하트비트가 없다 — 적립 곡선을 재구성할 수 없다")
        XCTAssertNil(DiveDebugLogger.surfaceEndInterval(unlock: .none, outOfWater: .none, exitEvidence: false),
                     "판정도 물 밖 증거도 없는 평상시 틱이 기록된다 — 60분 다이브에 3,600행이 그냥 늘어난다")
    }

    func testOnlySensorStreamRowsSkipTheImmediateFlush() throws {
        for code in ["cm_meas", "hk_sample", "hk_pump", "cm_begin", "cm_end"] {
            XCTAssertFalse(DiveDebugLogger.flushesImmediately(code),
                           "\(code)를 줄마다 fsync한다 — 수중 초당 한 줄까지 오는 센서 스트림 행이고, 메인스레드 플래시 동기화가 게이트 2·4·6이 재려는 지연에 지터를 더한다")
        }
        for code in ["surface_end", "waterlock", "depth_unavail", "depth_avail", "dive_start", "dive_resume"] {
            XCTAssertTrue(DiveDebugLogger.flushesImmediately(code),
                          "\(code) 행이 즉시 디스크에 남지 않는다 — 수중 재부팅이면 직전 판정을 잃는다")
        }
        XCTAssertTrue(try watchSource("DiveDebugLogger.swift").contains("Self.flushesImmediately(code)"),
                      "event()가 flush 규칙을 쓰지 않는다 — 규칙만 있고 배선이 없다")
    }

    // MARK: - 꺼져 있으면 아무것도 하지 않는다

    func testNothingIsWrittenWhileCaptureIsOff() throws {
        let logger = try freshLogger()
        logger.setContext(DiveDebugLogger.Context(phase: "diving", safetyStopPhase: "inactive", sessionState: "diving"))
        logger.event("probe", [("k", "v")])
        let finished = try XCTUnwrap(logger.stop())
        defer { try? FileManager.default.removeItem(atPath: finished) }
        let afterStop = try String(contentsOfFile: finished, encoding: .utf8)
        XCTAssertTrue(afterStop.contains("evt=probe|k=v"), "수집 중에 이벤트가 기록되지 않았다")

        // 수집이 꺼진 뒤의 호출은 한 바이트도 쓰면 안 된다 — 일반 사용자 다이브의 디스크 I/O가 0이어야 한다.
        logger.setContext(DiveDebugLogger.Context(phase: "x", safetyStopPhase: "y", sessionState: "z"))
        logger.event("probe", [("k", "v")])
        logger.event("other", minInterval: 0, [("a", "b")])
        logger.log(cmDepth: 1, hkDepth: nil, rawDepth: 1, effectiveRaw: 1, kalmanOut: 1,
                   displayDepth: 1, internalDepth: 1, isDiveActive: true, zeroCounter: 0,
                   lastValidDepth: 1, sensorFreshness: "live", depthRate: 0)
        let afterOff = try String(contentsOfFile: finished, encoding: .utf8)
        XCTAssertEqual(afterOff, afterStop,
                       "수집이 꺼진 뒤에도 파일이 자란다 — 개발자 모드가 아닌 다이브에 디스크 I/O가 남는다")
    }

    // MARK: - 고아 파일 회수 (수중 재부팅)

    func testOrphanSweepFindsThePreviousRunsFileAndNotTheCurrentOne() throws {
        DiveDebugLogger.shared.stop()
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw XCTSkip("Documents를 쓸 수 없다")
        }
        let orphan = docs.appendingPathComponent("dive_debug_19700101_000000.csv")
        FileManager.default.createFile(atPath: orphan.path, contents: Data("x\n".utf8))
        defer { try? FileManager.default.removeItem(at: orphan) }

        let logger = try freshLogger()
        let current = try XCTUnwrap(logger.logFilePath)
        let found = logger.orphanedLogPaths()
        logger.stop()
        try? FileManager.default.removeItem(atPath: current)

        guard FileManager.default.fileExists(atPath: orphan.path) else {
            throw XCTSkip("start()의 회전 캡이 고아 파일을 지웠다 — 이 호스트에 진단 CSV가 15개 이상 남아 있다")
        }
        XCTAssertTrue(found.contains(orphan.path),
                      "수중 재부팅으로 마감되지 못한 직전 CSV를 회수하지 못한다 — 그 다이브의 진단은 영영 사라진다")
        XCTAssertFalse(found.contains(current),
                       "진행 중인 파일을 고아로 잡는다 — 쓰는 도중에 전송된다")
    }

    /// 회수는 **다이브 종료**에 돈다. 입수 순간에 최대 15개 파일을 WCSession에 넘기면
    ///   (transferFile은 파일을 복사한다) 폰이 닿지 않는 배 위에서 수 MB 복사와 무선 깨우기가
    ///   다이버가 물에 들어가는 그 초에 걸린다.
    func testOrphanSweepRunsAtDiveEndNotAtEntry() throws {
        let main = try watchSource("DiveMainView.swift")
        XCTAssertEqual(main.components(separatedBy: "DiveDebugLogger.shared.orphanedLogPaths()").count - 1, 1,
                       "고아 회수 지점이 정확히 한 곳이 아니다")
        guard let sweep = main.range(of: "DiveDebugLogger.shared.orphanedLogPaths()"),
              let stopCall = main.range(of: "DiveDebugLogger.shared.stop()") else {
            return XCTFail("고아 회수 또는 수집 종료 지점을 찾지 못했다")
        }
        XCTAssertLessThan(sweep.lowerBound, stopCall.lowerBound,
                          "회수가 stop() 뒤에 있다 — 방금 마감한 파일이 currentFilePath에서 지워져 고아로 잡히고, 같은 파일이 두 번 전송된다")
        XCTAssertLessThan(main.distance(from: sweep.upperBound, to: stopCall.lowerBound), 800,
                          "회수가 다이브 종료의 전송 지점에서 멀리 떨어져 있다 — 다른 시점(입수 등)으로 옮겨졌는지 확인하라")
        let start = functionBody(main, "private func performDiveStartInitialization() {")
        XCTAssertFalse(start.contains("orphanedLogPaths"),
                       "고아 회수가 다이브 시작에 있다 — 입수하는 그 초에 최대 15개 파일 복사와 무선 깨우기가 걸린다")
        let resume = sliceText(main, from: "sc.onDiveResume = { [self] elapsedSeconds in", to: "vm.routeEstimator.start()")
        XCTAssertFalse(resume.contains("orphanedLogPaths"),
                       "고아 회수가 수중 재개 콜백에 있다 — 수중에서 파일 복사와 전송을 시작한다")
    }

    // MARK: - 배선: 게이트는 기록 바로 위에

    func testEveryEmissionSiteIsGatedOnCaptureBeingOn() throws {
        for name in ["DiveMainView.swift", "DiveSensorManager.swift"] {
            let lines = try watchSource(name).components(separatedBy: "\n")
            var checked = 0
            for (i, line) in lines.enumerated()
            where line.contains("DiveDebugLogger.shared.event(")
                || line.contains("DiveDebugLogger.shared.setContext(") {
                checked += 1
                let window = codeWindow(lines, before: i, count: 4)
                XCTAssertTrue(window.contains("DiveDebugLogger.shared.isLogging")
                                || window.contains("isDiagnosticLoggingEnabled"),
                              "\(name):\(i + 1) 기록 바로 위 4개 코드 줄 안에 수집 게이트가 없다 — 필드 계산을 헬퍼로 빼고 게이트를 호출에 붙여라. 게이트가 멀어지면 개발자 모드가 꺼진 일반 다이브에서도 매 틱 문자열 포맷과 배열 할당이 일어난다")
            }
            XCTAssertGreaterThan(checked, 0,
                                 "\(name)에 진단 기록 지점이 하나도 없다 — 찾지 못했다고 조용히 통과하면 계약이 무방비다")
        }
    }

    // MARK: - 배선: 문맥을 넣는 생산자 (핵심 결함 1의 나머지 절반)

    /// 로거 쪽 폴백만 고치면 결함은 그대로 나간다 — 문맥을 넣는 곳이 없으면 세 칸은 여전히 빈다.
    ///   이 계약이 없을 때 '틱의 setContext 한 줄 삭제'가 모든 테스트를 초록으로 둔 채 결함을 되살렸다.
    func testTheTickWiresTheFsmContextAfterThePresentationUpdate() throws {
        let main = try watchSource("DiveMainView.swift")
        let lines = tick1sLines(main)
        XCTAssertGreaterThan(lines.count, 100, "tick1s 본문을 제대로 잘라내지 못했다")
        guard let update = lines.firstIndex(where: { $0.contains("vm.presentation.update(") }) else {
            return XCTFail("프레젠테이션 갱신 앵커를 찾지 못했다")
        }
        guard let ctx = lines.firstIndex(where: {
            $0.contains("DiveDebugLogger.shared.setContext(")
                && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }) else {
            return XCTFail("tick1s가 진단 CSV의 FSM 문맥을 넣지 않는다 — 10 Hz 라이터는 FSM을 모르므로 phase/safetyStopPhase/sessionState 세 칸이 모든 다이브의 모든 행에서 비어 있게 된다(로거 폴백만으로는 고쳐지지 않는다)")
        }
        XCTAssertGreaterThan(ctx, update,
                             "문맥 주입이 presentation.update보다 앞이다 — 같은 틱의 상태가 확정되기 전 값을 싣는다")
        XCTAssertTrue(lines[ctx].contains("diagCsvContext()"),
                      "문맥이 실측 헬퍼가 아닌 값으로 채워진다 — 상수나 빈 Context면 세 칸은 여전히 무의미하다")
        // 문맥 주입은 틱 경로마다 하나다 — 스쿠버는 tick1s, 프리다이브는 tickFreedive. tick1s는 프리다이브 세션이면 자기 주입보다
        // 앞에서 tickFreedive로 넘기고 돌아가므로 한 틱에 두 곳이 같이 쓰지 않는다.
        XCTAssertEqual(main.components(separatedBy: "DiveDebugLogger.shared.setContext(").count - 1, 2,
                       "문맥 주입 지점이 스쿠버 틱·프리다이브 틱 하나씩이 아니다 — 두 곳이 같은 틱에 다른 값을 쓰면 어느 것이 찍혔는지 알 수 없다")
        let freediveTick = functionBody(main, "private func tickFreedive() {")
        XCTAssertEqual(freediveTick.components(separatedBy: "DiveDebugLogger.shared.setContext(").count - 1, 1,
                       "프리다이브의 문맥 주입이 tickFreedive 안에 있지 않다")
        guard let handOff = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "tickFreedive()" }) else {
            return XCTFail("tick1s가 프리다이브 세션을 tickFreedive로 넘기는 자리를 찾지 못했다")
        }
        XCTAssertLessThan(handOff, ctx, "tick1s가 프리다이브 세션에서도 스쿠버 문맥을 쓴다")
        XCTAssertEqual(lines[handOff + 1].trimmingCharacters(in: .whitespaces), "return",
                       "tickFreedive로 넘긴 뒤 tick1s가 돌아가지 않는다 — 한 틱에 문맥이 두 번 쓰인다")
        let helper = functionBody(main, "private func diagCsvContext() -> DiveDebugLogger.Context {")
        XCTAssertTrue(helper.contains("vm.stateEngine.phase.rawValue"),
                      "sessionState 칸이 FSM 페이즈에서 오지 않는다")
        XCTAssertTrue(helper.contains("sessionController.sensorLostHoldActive"),
                      "센서 상실 hold가 phase 칸에 구분되지 않는다 — isDiving이 거짓인 두 라이브 상태가 idle로 찍힌다")
        XCTAssertTrue(helper.contains("sessionController.pendingUnderwaterRecovery"),
                      "수중 재부팅 복구 대기가 phase 칸에 구분되지 않는다")
    }

    // MARK: - 배선: 출시 게이트별 기록 지점

    func testEveryReleaseGateHasAnEventRowWhereItCanBeMeasured() throws {
        let sensor = try watchSource("DiveSensorManager.swift")
        // 게이트 1·3·6 (CM 측정), 6 (물 튐), 2·3 (DidEnd 지연·마지막 수중 수심), 6 m 핸드오프 (HK 배달 지연).
        let sensorSites: [(String, String)] = [
            ("cm_meas", "surfaceExitEvidence: isNilDepthNotSubmerged && scubaSurfaceExitEvidence))"),
            ("cm_begin", ".submersionBegan(at: Date())"),
            ("cm_end", ".submersionEnded(at: Date())"),
            ("hk_sample", "lastHKSampleDeliveredAt = now")
        ]
        for (code, anchor) in sensorSites {
            guard let a = sensor.range(of: anchor) else {
                XCTFail("앵커를 찾지 못했다: \(anchor) — 코드가 옮겨졌다면 이 계약을 함께 옮겨라")
                continue
            }
            let window = String(sensor[a.upperBound...].prefix(1400))
            XCTAssertTrue(window.contains("\"\(code)\""),
                          "\(code) 이벤트 행이 '\(anchor)' 뒤에 없다 — 이 출시 게이트를 CSV만으로 답할 수 없다")
        }
        XCTAssertTrue(sensor.contains("(\"lastMeasAge\", String(format: \"%.2f\", max(0, min(Date().timeIntervalSince(self.latestCMMeasurementTime)"),
                      "DidEnd 행이 마지막 CM 측정 나이를 싣지 않는다 — DidEnd 지연(게이트 2)을 잴 수 없다")
        // hk_sample 행의 meas는 **이번 배달**의 측정 시각이다(가장 최근 HK 측정은 뒤로 돌아가지 않으므로 둘이 다를 수 있다).
        XCTAssertTrue(sensor.contains("(\"meas\", String(format: \"%.3f\", latest.measuredAt.timeIntervalSince1970))"),
                      "hk_sample 행이 이번 배달의 측정 시각을 싣지 않는다 — 배달 지연을 CSV로 읽을 수 없다")
        // '가장 최근 HK 측정 시각'은 대입만 있는 필드가 아니다 — 한계 대역의 수심과 '새 측정인가' 판정이 읽는다.
        XCTAssertTrue(sensor.contains("hk: latestHKDepth, hkMeasuredAt: latestHKMeasurementTime,"),
                      "latestHKMeasurementTime을 읽는 곳(한계 대역의 HK 측정 시각)이 없다")
        XCTAssertTrue(sensor.contains("let isNewMeasurement = latest.measuredAt > latestHKMeasurementTime"),
                      "latestHKMeasurementTime을 읽는 곳('새 측정인가')이 없다")

        let main = try watchSource("DiveMainView.swift")
        guard let decide = main.range(of: "ScubaSurfaceEndPolicy.decide("),
              let end = main.range(of: "endDive(reason: surfaceEndReason)",
                                   range: decide.upperBound..<main.endIndex) else {
            return XCTFail("수면 자동 종료 블록을 찾지 못했다")
        }
        let block = String(main[decide.upperBound..<end.lowerBound])
        XCTAssertTrue(block.contains("\"surface_end\""),
                      "자동 종료 판정이 CSV에 남지 않는다 — 결정이 메모리 로그에만 있고 어디에도 내보내지지 않는다")
        XCTAssertTrue(block.contains("DiveDebugLogger.surfaceEndInterval("),
                      "간격 규칙이 호출부에 인라인돼 있다 — 순수 함수를 거치지 않으면 표 테스트가 실제 배선을 증명하지 못한다")
        XCTAssertFalse(String(main[end.upperBound...].prefix(120)).contains("DiveDebugLogger"),
                       "종료 호출과 return 사이에 기록을 끼워 넣었다 — 기존 배선 계약을 깬다")

        let helper = sliceText(main, from: "private func noteScubaOsWaterLock(_ isLocked: Bool) {", to: "\n    }\n")
        XCTAssertTrue(helper.contains("\"waterlock\""),
                      "OS 워터락 플립 시각이 CSV에 없다 — 크라운 회전 반응 시간(게이트 4)을 잴 수 없다")
        XCTAssertTrue(main.contains("\"depth_unavail\"") && main.contains("\"depth_avail\""),
                      "수심 없음/복구 전이가 CSV에 없다 — 벽에서의 거짓 'NO DEPTH SENSOR'(게이트 7)를 검증할 수 없다")

        let resume = sliceText(main, from: "sc.onDiveResume = { [self] elapsedSeconds in", to: "vm.routeEstimator.start()")
        XCTAssertTrue(resume.contains("DiveDebugLogger.shared.start()"),
                      "수중 재부팅 재개가 진단 수집을 다시 열지 않는다 — 재개된 다이브는 CSV가 한 줄도 없다")
        XCTAssertTrue(resume.contains("\"dive_resume\""),
                      "재개 행이 없다 — 두 CSV가 같은 다이브인지 이을 단서가 없다")
        XCTAssertTrue(resume.contains("diagDiveStartEpochText()"),
                      "재개 행이 다이브 시작 epoch를 싣지 않는다 — 재부팅 전 CSV와 짝지을 열쇠가 없다")
    }

    func testFailedDiagnosticTransferIsRequeuedAndNotDuplicated() throws {
        let wcm = try watchSource("WatchConnectivityManager.swift")
        guard let r = wcm.range(of: "diveLog(\"⚠️ Dive samples transfer failed — kept on disk for retry\")") else {
            return XCTFail("파일 전송 실패 분기를 찾지 못했다 — 코드가 옮겨졌다면 이 계약을 함께 옮겨라")
        }
        let block = String(wcm[r.upperBound...].prefix(800))
        XCTAssertTrue(block.contains("\"debugCSV\""),
                      "진단 CSV 전송 실패를 분기에서 다루지 않는다")
        XCTAssertTrue(block.contains("enqueuePendingDebugCSV("),
                      "실패한 진단 CSV가 재시도 큐에 들어가지 않는다 — 그 다이브의 진단은 영영 사라진다")
        XCTAssertTrue(wcm.contains("session.outstandingFileTransfers.contains"),
                      "이미 전송 큐에 있는 파일을 다시 넘긴다 — 폰이 닿지 않는 날 종료마다 같은 파일이 중복 전송된다")
    }
}
