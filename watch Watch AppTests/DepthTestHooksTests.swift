//
//  DepthTestHooksTests.swift
//  watch Watch AppTests
//
//  수영장 시험 훅(DEBUG 전용) — CM 한계 2 m · 워크아웃 생략 · 펌프 강제.
//
//  고정하는 것:
//    [1] DepthTestCMLimit: 2 m 미만은 그대로(최대 수심만 2 m), 2 m 이상은 한계 초과, 2.2 m 너머는 수심 없음 + 센서 오류.
//        최대 수심을 2 m로 바꾸는 것이 재현의 조건이다 — 6 m로 두면 2.2 m 너머가 'CoreMotion 주 구간'으로 남아 실제 6.6 m와 다르게 판정된다.
//    [2] 실제 DiveSensorManager가 훅을 지난 측정을 쓰고, 다이브 끝(stopDiveWorkout)에서 CM 한계 시험이 꺼진다.
//    [3] 실행 인자 읽기와 기본값(꺼짐).
//    [4] 출시 바이너리에 없다: 훅 심볼·실행 인자 이름·칩 코드는 워치 소스 어디서든 #if DEBUG 안에만 있다.
//    [5] 배선: CM 측정의 맨 앞, 워크아웃 생략의 두 지점, 펌프 입력, 다이브 끝, 칩(가장 낮은 자리), 설정 화면 토글.
//

#if DEBUG
import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class DepthTestHooksTests: XCTestCase {

    private var saved: (Bool, Bool, Bool) = (false, false, false)
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        try await super.setUp()
        let h = DepthTestHooks.shared
        saved = (h.cmLimit2m, h.skipWorkout, h.forcePump)
    }

    override func tearDown() async throws {
        let h = DepthTestHooks.shared
        h.cmLimit2m = saved.0
        h.skipWorkout = saved.1
        h.forcePump = saved.2
        try await super.tearDown()
    }

    private func update(_ depth: Double?, _ state: CMDepthLimitState, max: Double? = 6.0) -> CMDepthMeasurementUpdate {
        CMDepthMeasurementUpdate(depthMeters: depth, state: state, maximumDepthMeters: max, measuredAt: base)
    }

    // MARK: - [1] CM 한계 2 m

    func testCMLimitConstants() {
        XCTAssertEqual(DepthTestCMLimit.limitMeters, 2.0)
        XCTAssertEqual(DepthTestCMLimit.noDepthBeyondMeters, 2.2)
        XCTAssertEqual(DepthTestCMLimit.noDepthBeyondMeters, DepthTestCMLimit.limitMeters * 1.1, accuracy: 1e-9,
                       "CoreMotion은 최대 수심의 110 %까지 값을 준다 — 시험 한계도 같은 비율이어야 실제 6.6 m의 모양이다")
    }

    func testCMLimitTable() {
        let rows: [(depth: Double?, state: CMDepthLimitState, outDepth: Double?, outState: CMDepthLimitState)] = [
            (0.4, .submergedShallow, 0.4, .submergedShallow),
            (1.79, .submergedDeep, 1.79, .submergedDeep),
            (1.99, .submergedDeep, 1.99, .submergedDeep),
            (2.0, .submergedDeep, 2.0, .pastMaxDepth),
            (2.1, .submergedDeep, 2.1, .pastMaxDepth),
            (2.2, .submergedDeep, 2.2, .pastMaxDepth),
            (2.2001, .submergedDeep, nil, .sensorDepthError),
            (3.5, .submergedDeep, nil, .sensorDepthError),
            (5.6, .approachingMaxDepth, nil, .sensorDepthError),
            (nil, .notSubmerged, nil, .notSubmerged),
            (nil, .sensorDepthError, nil, .sensorDepthError),
            (nil, .unknown, nil, .unknown),
            (.nan, .submergedDeep, .nan, .submergedDeep),
        ]
        for r in rows {
            let out = DepthTestCMLimit.apply(update(r.depth, r.state))
            let label = "\(String(describing: r.depth)) \(r.state)"
            if let expected = r.outDepth, expected.isNaN {
                XCTAssertTrue(out.depthMeters?.isNaN == true, label)
            } else {
                XCTAssertEqual(out.depthMeters, r.outDepth, label)
            }
            XCTAssertEqual(out.state, r.outState, label)
            XCTAssertEqual(out.maximumDepthMeters, 2.0, "\(label): 보고 최대 수심이 2 m가 아니다")
            XCTAssertEqual(out.measuredAt, base, "\(label): 측정 시각이 바뀌었다")
        }
        // 최대 수심을 모르는 측정도 2 m가 된다 — 측정마다 최대가 오가면 한계 대역이 깜박인다.
        XCTAssertEqual(DepthTestCMLimit.apply(update(1.0, .submergedDeep, max: nil)).maximumDepthMeters, 2.0)
    }

    // 2 m 한계에서 HealthKit 주 구간·펌프의 판정이 실제 6 m 한계와 같은 모양이 된다.
    func testTheTwoMetreWorldIsJudgedLikeTheSixMetreWorld() {
        let band = DepthTestCMLimit.apply(update(2.05, .submergedDeep))
        XCTAssertTrue(DepthSourceArbitration.cmRequiresFallback(state: band.state, depthMeters: band.depthMeters,
                                                                maximumDepthMeters: band.maximumDepthMeters),
                      "2 m 이상이 한계 대역이 아니다 — 대역 수심 규칙(limitBandDepth)이 재현되지 않는다")
        XCTAssertTrue(HKDepthPump.needsHK(cmRequiresFallback: true, secondsSinceCMDepth: 0, latestCMDepth: 2.05))
        let ratio = DepthTestCMLimit.apply(update(1.85, .submergedDeep))
        XCTAssertTrue(DepthSourceArbitration.cmRequiresFallback(state: ratio.state, depthMeters: ratio.depthMeters,
                                                                maximumDepthMeters: ratio.maximumDepthMeters),
                      "1.8 m(최대의 90 %)부터 대역이 아니다 — 실제 5.4 m의 모양이 아니다")
        let beyond = DepthTestCMLimit.apply(update(2.6, .submergedDeep))
        XCTAssertNil(beyond.depthMeters)
        // 마지막 수락이 대역의 CoreMotion 값(2.15 m)이고 지금은 센서 오류 — 실제 6.6 m 너머처럼 HealthKit 주 구간이다.
        XCTAssertTrue(DepthAvailabilityPolicy.hkIsPrimary(cmState: beyond.state,
                                                          lastAcceptedDepth: 2.15,
                                                          cmMaximumDepth: beyond.maximumDepthMeters))
        XCTAssertFalse(DepthAvailabilityPolicy.hkIsPrimary(cmState: .sensorDepthError,
                                                           lastAcceptedDepth: 2.15, cmMaximumDepth: 6.0),
                       "대조: 최대 수심을 6 m로 두면 같은 순간이 CoreMotion 주 구간(15 s 전체 화면)이 된다")
    }

    // MARK: - [2] 실제 센서 매니저

    func testTheRealSensorManagerUsesTheLimitedMeasurementAndTheDiveEndTurnsItOff() async {
        let hooks = DepthTestHooks.shared
        hooks.cmLimit2m = true
        let sm = DiveSensorManager()
        sm.setDiveActive(true)
        func measure(_ depth: Double?, _ state: CMDepthLimitState) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state,
                                                                  maximumDepthMeters: 6, measuredAt: Date()))
        }
        measure(1.5, .submergedDeep)
        XCTAssertEqual(sm.rawDepth, 1.5, accuracy: 1e-9)
        measure(2.1, .submergedDeep)
        XCTAssertEqual(sm.rawDepth, 2.1, accuracy: 1e-9, "대역의 CoreMotion 값이 반영되지 않았다")
        measure(3.0, .submergedDeep)
        XCTAssertEqual(sm.rawDepth, 2.1, accuracy: 1e-9, "2.2 m 너머의 실측 CoreMotion 값이 수심이 됐다 — 시험 훅이 측정을 바꾸지 않았다")
        sm.stopDiveWorkout()
        XCTAssertFalse(hooks.cmLimit2m, "다이브 끝에서 CM 한계 시험이 꺼지지 않았다 — 다음 다이브가 실측 수심을 버린다")
        XCTAssertFalse(hooks.skipWorkout || hooks.forcePump, "다이브 끝이 다른 훅을 켰다")
        sm.setDiveActive(true)
        measure(3.0, .submergedDeep)
        XCTAssertEqual(sm.rawDepth, 3.0, accuracy: 1e-9, "훅이 꺼진 뒤에도 실측 값을 버린다")
        sm.setDiveActive(false)
    }

    func testTheDiveEndClearsOnlyTheCMLimit() async {
        let hooks = DepthTestHooks(arguments: [])
        hooks.cmLimit2m = true
        hooks.skipWorkout = true
        hooks.forcePump = true
        hooks.diveEnded()
        XCTAssertFalse(hooks.cmLimit2m)
        XCTAssertTrue(hooks.skipWorkout, "워크아웃 생략은 다이브마다 끄지 않는다(여러 번 잠수하는 시험)")
        XCTAssertTrue(hooks.forcePump)
    }

    // MARK: - [3] 실행 인자

    func testLaunchArgumentsAndDefaults() async {
        typealias H = DepthTestHooks
        XCTAssertEqual(H.cmLimitArgument, "-DepthTestCMLimit2m")
        XCTAssertEqual(H.skipWorkoutArgument, "-DepthTestSkipWorkout")
        XCTAssertEqual(H.forcePumpArgument, "-DepthTestForcePump")
        let none = H(arguments: ["app"])
        XCTAssertFalse(none.cmLimit2m || none.skipWorkout || none.forcePump, "인자가 없는데 훅이 켜졌다")
        let all = H(arguments: ["app", "-DepthTestCMLimit2m", "YES", "-DepthTestSkipWorkout", "1", "-DepthTestForcePump", "true"])
        XCTAssertTrue(all.cmLimit2m && all.skipWorkout && all.forcePump)
        let rows: [([String], Bool)] = [
            (["-DepthTestForcePump", "YES"], true),
            (["-DepthTestForcePump", "NO"], false),
            (["-DepthTestForcePump"], false),
            (["-DepthTestForcePump", "-promoDepth"], false),
            (["DepthTestForcePump", "YES"], false),
            (["-DepthTestForcePumpX", "YES"], false),
        ]
        for (args, expected) in rows {
            XCTAssertEqual(H.flag("-DepthTestForcePump", in: args), expected, "\(args)")
        }
    }

    // MARK: - [4] 출시 바이너리에 없다

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func watchSource(_ name: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App").appendingPathComponent(name), encoding: .utf8)
    }

    // 문자열 리터럴 밖의 첫 `//`부터 줄 끝까지 지운다.
    static func stripLineComment(_ line: String) -> String {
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

    // 각 줄이 `#if DEBUG`의 참 갈래 안에 있는가(중첩 포함). `#else`·`#elseif`는 그 갈래를 닫는다.
    static func debugOnlyLines(_ source: String) -> [(line: Int, code: String, insideDebug: Bool)] {
        enum Branch { case debugTrue, debugFalse, other }
        var stack: [Branch] = []
        var out: [(Int, String, Bool)] = []
        for (i, raw) in source.components(separatedBy: "\n").enumerated() {
            let code = stripLineComment(raw)
            let trimmed = code.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if ") {
                let condition = trimmed.dropFirst(4).trimmingCharacters(in: .whitespaces)
                stack.append(condition == "DEBUG" ? .debugTrue : .other)
                continue
            }
            if trimmed.hasPrefix("#elseif") {
                if let top = stack.popLast() { stack.append(top == .other ? .other : .debugFalse) }
                continue
            }
            if trimmed == "#else" {
                if let top = stack.popLast() { stack.append(top == .debugTrue ? .debugFalse : .other) }
                continue
            }
            if trimmed.hasPrefix("#endif") {
                _ = stack.popLast()
                continue
            }
            out.append((i + 1, code, stack.contains(.debugTrue)))
        }
        return out
    }

    static let hookTokens = ["DepthTestHooks", "DepthTestCMLimit", "-DepthTestCMLimit2m", "-DepthTestSkipWorkout",
                             "-DepthTestForcePump", "TEST 2M"]

    func testEveryHookReferenceSitsInsideDebugOnly() throws {
        let dir = repoRoot().appendingPathComponent("watch Watch App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "워치 소스를 찾지 못했다 — 검사가 빈 목록으로 통과하면 안 된다")
        var offenders: [String] = []
        var referencesByFile: [String: Int] = [:]
        for url in files {
            let src = try String(contentsOf: url, encoding: .utf8)
            for entry in Self.debugOnlyLines(src) {
                for token in Self.hookTokens where entry.code.contains(token) {
                    referencesByFile[url.lastPathComponent, default: 0] += 1
                    if !entry.insideDebug { offenders.append("\(url.lastPathComponent):\(entry.line) \(token)") }
                }
            }
        }
        XCTAssertEqual(offenders, [], "시험 훅이 출시 빌드에 들어간다 — 실측 CoreMotion 수심을 버리는 코드는 #if DEBUG 안에만 있어야 한다")
        // 찾지 못해서 통과하지 않게 — 훅을 쓰는 다섯 파일이 모두 검사됐다.
        for name in ["DepthTestHooks.swift", "DiveSensorManager.swift", "DiveMainView.swift", "WatchSettingsView.swift"] {
            XCTAssertGreaterThan(referencesByFile[name] ?? 0, 0, "\(name)에서 훅 참조를 찾지 못했다 — 검사가 그 파일을 보지 않았다")
        }
    }

    func testTheHookFileIsEntirelyDebugOnly() throws {
        let entries = Self.debugOnlyLines(try watchSource("DepthTestHooks.swift"))
        let code = entries.filter { !$0.code.trimmingCharacters(in: .whitespaces).isEmpty }
        XCTAssertGreaterThan(code.count, 20)
        XCTAssertEqual(code.filter { !$0.insideDebug }.map(\.line), [], "DepthTestHooks.swift에 #if DEBUG 밖의 코드가 있다")
    }

    // 판정기 자체 — 갈래를 제대로 읽는가.
    func testTheDebugRegionReader() {
        let src = """
        a
        #if DEBUG
        b
        #if os(watchOS)
        c
        #else
        d
        #endif
        #else
        e
        #endif
        #if os(watchOS)
        f
        #endif
        g // #if DEBUG
        """
        let inside = Dictionary(uniqueKeysWithValues: Self.debugOnlyLines(src).map {
            ($0.code.trimmingCharacters(in: .whitespaces), $0.insideDebug) })
        XCTAssertEqual(inside["a"], false)
        XCTAssertEqual(inside["b"], true)
        XCTAssertEqual(inside["c"], true)
        XCTAssertEqual(inside["d"], true)
        XCTAssertEqual(inside["e"], false, "#if DEBUG의 #else 갈래를 DEBUG 안으로 읽었다")
        XCTAssertEqual(inside["f"], false)
        XCTAssertEqual(inside["g"], false)
    }

    // MARK: - [5] 배선

    private func compact(_ s: String) -> String {
        s.components(separatedBy: "\n").map(Self.stripLineComment).joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    func testTheCMLimitIsAppliedBeforeAnythingReadsTheMeasurement() throws {
        let fn = try body(of: "func updateDepthFromSubmersion(_ update: CMDepthMeasurementUpdate) {", in: try watchSource("DiveSensorManager.swift"))
        XCTAssertTrue(fn.hasPrefix("#if DEBUG let cmLimitTest = DepthTestHooks.shared.cmLimit2m let cmLimitTestFields: [(String, String)] = cmLimitTest ? [(\"cmTrue\", update.depthMeters.map { String(format: \"%.3f\", $0) } ?? \"nil\")] : [] let update = cmLimitTest ? DepthTestCMLimit.apply(update) : update #else let cmLimitTestFields: [(String, String)] = [] #endif guard !debugModeActive else { return }"),
                      "CM 한계 시험이 함수 맨 앞이 아니다 — 상태 기록·출수 onset·적립이 실측 측정을 본다")
        XCTAssertTrue(fn.contains("] + cmLimitTestFields)"), "cm_meas 행에 실측 수심(cmTrue) 칸이 붙지 않는다")
    }

    func testSkipWorkoutStopsBothSessionOpeningPoints() throws {
        let src = try watchSource("DiveSensorManager.swift")
        let start = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        let ensure = try XCTUnwrap(start.range(of: "ensureHealthKitReadersStarted()"))
        let skip = try XCTUnwrap(start.range(of: "#if DEBUG if DepthTestHooks.shared.skipWorkout { logWorkoutDiagnostic(\"start_request\", [(\"branch\", \"test_skip\")]) workoutStartupState = .failed(message: \"test hook: workout skipped\") finishWorkoutStartCallbacks(success: false, source: \"test_skip\") return } #endif"),
                                 "다이브 시작의 워크아웃 생략 분기가 없다")
        let series = try XCTUnwrap(start.range(of: "openWorkoutSeries(reason: \"start\")"))
        let stale = try XCTUnwrap(start.range(of: "if workoutSession != nil {"))
        XCTAssertLessThan(ensure.lowerBound, skip.lowerBound, "생략 분기가 리더·펌프 보장보다 앞이다 — 생략 시험에서 수심 리더가 서지 않는다")
        XCTAssertLessThan(skip.lowerBound, stale.lowerBound)
        XCTAssertLessThan(skip.lowerBound, series.lowerBound)
        let begin = try body(of: "private func beginWorkoutStartup() {", in: src)
        XCTAssertTrue(begin.hasPrefix("#if DEBUG if DepthTestHooks.shared.skipWorkout { logWorkoutDiagnostic(\"series_skip\", [(\"why\", \"test_skip\")]) return } #endif let generation = workoutLedger.beginSeries(at: Date())"),
                      "워치독·OS 회수 재무장이 생략 시험 중에도 세션을 연다")
    }

    func testTheDiveEndAndTheChipAndTheSettingsToggles() throws {
        let sensor = try watchSource("DiveSensorManager.swift")
        let stop = compact(try XCTUnwrap(sensor.components(separatedBy: "func stopDiveWorkout(").dropFirst().first))
        XCTAssertTrue(stop.prefix(2500).contains("isWorkoutActive = false #if DEBUG DepthTestHooks.shared.diveEnded() #endif"),
                      "다이브 끝(stopDiveWorkout)이 CM 한계 시험을 끄지 않는다")
        let main = try watchSource("DiveMainView.swift")
        let chip = try body(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {", in: main)
        XCTAssertTrue(chip.contains("#if DEBUG if kind == .none, DepthTestHooks.shared.cmLimit2m { return (DepthTestHooks.cmLimitChipIcon, DepthTestHooks.cmLimitChipCode, DiveColors.v5AccentOrange) } #endif"),
                      "'TEST 2M' 칩이 원인 칩 판정의 가장 낮은 자리(.none)에 있지 않다 — 실제 원인을 가린다")
        XCTAssertEqual(DepthTestHooks.cmLimitChipCode, "TEST 2M")
        let settings = compact(try watchSource("WatchSettingsView.swift"))
        for binding in ["$depthTestHooks.cmLimit2m", "$depthTestHooks.skipWorkout", "$depthTestHooks.forcePump"] {
            XCTAssertTrue(settings.contains(binding), "설정 화면에 \(binding) 토글이 없다")
        }
    }

    // 칩 코드는 이미 배송 중인 가장 긴 센서 코드보다 좁다(같은 글꼴) — 아이콘과 함께 칩 한 줄에 들어간다.
    func testTheChipCodeIsNarrowerThanTheShippingSensorDelayCode() {
        let font = UIFont.systemFont(ofSize: 9, weight: .heavy)
        func width(_ s: String) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: font, .kern: 0.2]).width
        }
        XCTAssertLessThanOrEqual(DepthTestHooks.cmLimitChipCode.count, 12, "12자를 넘으면 칩이 아이콘을 떼어 낸다")
        XCTAssertLessThan(width(DepthTestHooks.cmLimitChipCode), width(AlarmCauseChipPolicy.sensorDelayCode))
    }
}
#endif
