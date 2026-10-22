//
//  WatchDepthDiagnosticsTests.swift
//  watch Watch AppTests
//
//  수심 경로 진단 스냅샷(WatchDepthDiagnostics) — 아이폰 피드백 첨부의 'Watch' 블록이 되는 기록.
//
//  고정하는 것:
//    [1] 코덱: 칸이 없거나 형이 틀려도 던지지 않고 나머지를 읽는다(레거시·미래 JSON). 인코딩은 8 KB 상한 안이고, 넘으면 저장·송신하지 않는다.
//    [2] 개인정보: 심박·위치·계정 식별자 칸이 없다.
//    [3] 순수 도우미 표: 대역 판정, 중앙값, OS 빌드 읽기, 워크아웃 채널·원장 채널, 길이 상한.
//    [4] 기록기: CoreMotion 대역 카운터, HealthKit 배달·펌프 성공·지연, 시계 최대 나이·SENSOR LOST 진입, 워크아웃 실패의 판정 뒤 승격.
//    [5] 실제 DiveSensorManager: CM 측정과 워크아웃 진단 줄이 스냅샷에 들어가고, 실패는 곧바로 저장되며, 다음 다이브는 저장본의 마지막 실패만 이어받는다.
//    [6] 저장 키: 첫 실행 퍼지와 원격 계정 삭제 목록이 선언된 상수를 쓴다(철자를 선언과 대조).
//    [7] applicationContext: 다른 키(설정·탱크·수심 능력)를 보존하고, 전체 크기가 작다.
//    [8] 배선: 세션 끝·워크아웃 실패·활성화에서 보내고, 원격 삭제가 context의 사본도 뺀다. 수심 판정은 압력·진단 값을 읽지 않는다.
//

import XCTest
import HealthKit
@testable import watch_Watch_App

@MainActor
final class WatchDepthDiagnosticsTests: XCTestCase {

    typealias D = WatchDepthDiagnostics

    // MARK: - 소스 읽기

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func watchSource(_ name: String) throws -> String { try source("watch Watch App/\(name)") }

    // 문자열 밖의 `//` 뒤를 지운다.
    private static func stripLineComment(_ line: String) -> String {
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

    private func compact(_ s: String) -> String {
        s.components(separatedBy: "\n").map(Self.stripLineComment).joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String, closing: String = "\n    }\n") throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: closing, range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    private func count(_ needle: String, in hay: String) -> Int {
        hay.components(separatedBy: needle).count - 1
    }

    private func index(_ needle: String, in hay: String, _ what: String) throws -> String.Index {
        try XCTUnwrap(hay.range(of: needle), "\(what)를 찾지 못했다: \(needle)").lowerBound
    }

    // MARK: - 표본

    private func populated() -> D {
        var r = D.Recorder()
        r.noteCM(depth: 5.2, pressureKPa: 152, state: "submergedDeep", maximumDepth: 6, lastKnownDepth: 5.0)
        r.noteCM(depth: 6.3, pressureKPa: 164, state: "approachingMaxDepth", maximumDepth: 6, lastKnownDepth: 6.1)
        r.noteCM(depth: nil, pressureKPa: nil, state: "sensorDepthError", maximumDepth: 6, lastKnownDepth: 7.2)
        r.notePumpRequery()
        r.noteHKDelivery(via: "initial", isNewMeasurement: true, lag: 1.4, sampleCount: 3, source: "com.apple.health.ABC")
        r.noteDepthClock(age: 21.0, lost: false, diveActive: true)
        _ = r.noteWorkoutDiagnostic(event: "begin_done", fields: [("ok", "0"), ("domain", "com.apple.healthkit"), ("code", "5"),
                                                                ("n", "1"), ("ss", "1"), ("app", "0")],
                                    at: Date(timeIntervalSince1970: 1_700_000_000), shareAuthorization: { 2 })
        _ = r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_begin"), ("decision", "retry2")],
                                    at: Date(timeIntervalSince1970: 1_700_000_001), shareAuthorization: { 2 })
        return r.snapshot(capturedAt: Date(timeIntervalSince1970: 1_700_000_100), reason: "session_end",
                          device: D.Device(model: "Watch7,5", osVersion: "27.0.0", osBuild: "24R5091f", appVersion: "2.2.1",
                                           appBuild: "158", sdk: "watchos27.0", depthCapability: "fullDepth"),
                          motionStatus: D.Motion(authorization: 3, submersionAvailable: true, maximumDepth: 6),
                          workout: D.Workout(healthKitEnabled: true, healthDataAvailable: true, shareAuthorization: 2,
                                             active: false, startupState: "failed", degraded: false, failedSeries: 1,
                                             reArms: 0, deepSourceWarning: true),
                          depthSource: "HK", debugHooks: D.DebugHooks(cmLimit2m: false, skipWorkout: true, forcePump: false))
    }

    // MARK: - [1] 코덱

    func testConstants() {
        XCTAssertEqual(D.schemaVersion, 1)
        XCTAssertEqual(D.storageKey, "watchDepthDiagnostics.v1")
        XCTAssertEqual(D.contextKey, "watchDepthDiag")
        XCTAssertEqual(D.maxEncodedBytes, 8_192)
        XCTAssertEqual(D.failurePublishDelay, 5)
        XCTAssertEqual(D.bandLowerMeters, 6.0)
        XCTAssertEqual(D.bandUpperMeters, 6.6)
        XCTAssertEqual(D.bandUpperMeters, D.bandLowerMeters * 1.1, accuracy: 1e-9,
                       "대역 끝은 권한 최대(6 m)의 110 % — CoreMotion이 값을 주는 마지막 수심이다")
    }

    func testRoundTrip() throws {
        let s = populated()
        let data = try XCTUnwrap(D.encoded(s))
        XCTAssertEqual(D.decoded(data), s)
        XCTAssertEqual(D.encoded(s), data, "같은 스냅샷이 다른 바이트가 된다 — '바뀌었을 때만 송신'이 매번 송신이 된다")
    }

    func testLegacyAndPartialJSONDecodesWithoutThrowing() throws {
        let empty = try XCTUnwrap(D.decoded(Data("{}".utf8)), "빈 객체를 읽지 못한다")
        XCTAssertEqual(empty.schema, D.schemaVersion)
        XCTAssertNil(empty.capturedAt)
        XCTAssertNil(empty.device)
        XCTAssertNil(empty.depthPath)

        // 미래 칸·틀린 형: 그 칸만 버리고 나머지는 읽는다.
        let json = """
        {"schema":7,"capturedAt":"yesterday","reason":"session_end","future":{"x":1},
         "device":{"model":"Watch7,5","osBuild":24,"sdk":"watchos27.0"},
         "motion":{"measurements":"many","bandDepthNil":3,"lastState":"pastMaxDepth"},
         "depthPath":{"hkSources":"com.apple.x","pumpRuns":9,"lagMedian":1.5},
         "lastWorkoutEvent":{"channel":"begin","code":"five","domain":"com.apple.healthkit","kept":true},
         "workout":{"failedSeries":2,"active":"yes","everActive":"sometimes"},
         "debugHooks":{"skipWorkout":true,"cmLimit2m":"no"}}
        """
        let s = try XCTUnwrap(D.decoded(Data(json.utf8)), "형이 틀린 칸 하나가 스냅샷 전체를 버린다")
        XCTAssertEqual(s.schema, 7)
        XCTAssertNil(s.capturedAt)
        XCTAssertEqual(s.reason, "session_end")
        XCTAssertEqual(s.device?.model, "Watch7,5")
        XCTAssertNil(s.device?.osBuild)
        XCTAssertEqual(s.device?.sdk, "watchos27.0")
        XCTAssertEqual(s.motion?.measurements, 0)
        XCTAssertEqual(s.motion?.bandDepthNil, 3)
        XCTAssertEqual(s.motion?.lastState, "pastMaxDepth")
        XCTAssertEqual(s.depthPath?.hkSources, [])
        XCTAssertEqual(s.depthPath?.pumpRuns, 9)
        XCTAssertEqual(s.depthPath?.lagMedian, 1.5)
        XCTAssertEqual(s.lastWorkoutEvent?.channel, "begin")
        XCTAssertNil(s.lastWorkoutEvent?.code)
        XCTAssertEqual(s.lastWorkoutEvent?.kept, true)
        XCTAssertEqual(s.workout?.failedSeries, 2)
        XCTAssertNil(s.workout?.active)
        XCTAssertNil(s.workout?.everActive, "형이 틀린 everActive가 다른 칸을 버리게 하거나 값을 지어낸다")
        // 158 이전의 스냅샷에는 everActive가 없다.
        let legacy = try XCTUnwrap(D.decoded(Data(#"{"schema":1,"workout":{"active":true,"startupState":"idle"}}"#.utf8)))
        XCTAssertNil(legacy.workout?.everActive)
        XCTAssertEqual(legacy.workout?.active, true)
        XCTAssertEqual(s.debugHooks?.skipWorkout, true)
        XCTAssertNil(s.debugHooks?.cmLimit2m)

        XCTAssertNil(D.decoded(nil))
        XCTAssertNil(D.decoded(Data()))
        XCTAssertNil(D.decoded(Data("[1,2]".utf8)))
        XCTAssertNil(D.decoded(Data(repeating: 0x20, count: D.maxEncodedBytes + 1)), "상한을 넘는 저장본을 읽었다")
    }

    // 모든 문자열 칸이 상한 길이이고 목록이 가득 차도 8 KB 안이다 — 실제 기록기를 지난 값으로 잰다.
    func testWorstCaseSnapshotStaysUnderTheCap() throws {
        let long = String(repeating: "x", count: 10_000)
        var r = D.Recorder()
        for i in 0..<10 {
            r.noteHKDelivery(via: "update", isNewMeasurement: true, lag: Double(i), sampleCount: 9_999,
                             source: "\(i)" + long)
        }
        for _ in 0..<1_000 { r.noteCM(depth: nil, pressureKPa: nil, state: long, maximumDepth: 1e9, lastKnownDepth: 6.3) }
        _ = r.noteWorkoutDiagnostic(event: "sess_fail", fields: [("domain", long), ("code", "\(Int.max)"), ("uDomain", long),
                                                               ("uCode", "\(Int.min)"), ("desc", long), ("n", "\(Int.max)"),
                                                               ("ss", "\(Int.max)"), ("app", "\(Int.max)")],
                                    at: Date(timeIntervalSince1970: 9_999_999_999), shareAuthorization: { Int.max })
        _ = r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "sess_fail"), ("decision", long)],
                                    at: Date(), shareAuthorization: { Int.max })
        XCTAssertEqual(r.lastEvent?.detail?.count, D.maxTextLength, "오류 설명의 길이 상한이 없다")
        XCTAssertEqual(r.depthPath.hkSources.count, D.maxSources)
        XCTAssertTrue(r.depthPath.hkSources.allSatisfy { $0.count <= 80 })
        let device = D.Device(model: D.clip(long, 32), osVersion: D.clip(long, 32), osBuild: D.clip(long, 32),
                              appVersion: D.clip(long, 32), appBuild: D.clip(long, 32), sdk: D.clip(long, 48),
                              depthCapability: "noDepthGauge")
        let s = r.snapshot(capturedAt: Date(timeIntervalSince1970: 9_999_999_999), reason: long, device: device,
                           motionStatus: D.Motion(authorization: Int.max, submersionAvailable: true, maximumDepth: 1e9),
                           workout: D.Workout(healthKitEnabled: true, healthDataAvailable: true, shareAuthorization: Int.max,
                                              active: true, startupState: long, degraded: true, failedSeries: Int.max,
                                              reArms: Int.max, deepSourceWarning: true),
                           depthSource: long, debugHooks: D.DebugHooks(cmLimit2m: true, skipWorkout: true, forcePump: true))
        let data = try XCTUnwrap(D.encoded(s), "최악의 스냅샷이 상한을 넘어 저장·송신되지 않는다")
        XCTAssertLessThanOrEqual(data.count, D.maxEncodedBytes)
        XCTAssertLessThan(data.count, 4_096, "최악의 경우도 상한의 절반 안이어야 여유가 있다 — 실제 \(data.count) B")
    }

    func testAnOversizedSnapshotIsNeitherStoredNorSent() {
        var s = populated()
        s.device?.model = String(repeating: "y", count: D.maxEncodedBytes)
        XCTAssertNil(D.encoded(s), "상한을 넘는 스냅샷을 인코딩했다 — applicationContext의 설정·탱크까지 밀려날 수 있다")
    }

    // MARK: - [2] 개인정보

    private func allKeys(_ value: Any) -> [String] {
        if let dict = value as? [String: Any] { return dict.keys.map { $0 } + dict.values.flatMap(allKeys) }
        if let array = value as? [Any] { return array.flatMap(allKeys) }
        return []
    }

    func testTheSnapshotCarriesNoHeartRateLocationOrAccountIdentifier() throws {
        let data = try XCTUnwrap(D.encoded(populated()))
        let keys = allKeys(try JSONSerialization.jsonObject(with: data)).map { $0.lowercased() }
        XCTAssertGreaterThan(keys.count, 40, "키를 거의 찾지 못했다 — 검사가 빈 목록으로 통과하면 안 된다")
        for key in keys {
            for forbidden in ["heart", "bpm", "latitude", "longitude", "location", "coordinate", "gps", "owner",
                              "account", "email", "token", "buddy", "name", "user", "apple"] {
                XCTAssertFalse(key.contains(forbidden), "스냅샷에 '\(key)' 칸이 있다 — 심박·위치·계정 정보는 싣지 않는다")
            }
            XCTAssertFalse(["hr", "lat", "lon", "id"].contains(key), "스냅샷에 '\(key)' 칸이 있다")
        }
        // 스냅샷을 만드는 함수도 그런 값을 읽지 않는다.
        let build = try body(of: "func depthDiagnosticsSnapshot(reason: String, now: Date = Date()) -> WatchDepthDiagnostics {",
                             in: try watchSource("DiveSensorManager.swift"))
        for token in ["heartRate", "Location", "location", "ownerToken", "Owner", "userID", "routeEstimator"] {
            XCTAssertFalse(build.contains(token), "스냅샷이 \(token)을 읽는다")
        }
    }

    private func allStrings(_ value: Any) -> [String] {
        if let dict = value as? [String: Any] { return dict.values.flatMap(allStrings) }
        if let array = value as? [Any] { return array.flatMap(allStrings) }
        if let string = value as? String { return [string] }
        return []
    }

    // 워치가 쓴 HealthKit 샘플의 소스는 com.apple.health.<기기 UUID> 꼴이다 — 그 UUID는 워치를 가리키는 고정 식별자라
    // 피드백 첨부에 실리면 안 된다. 진단에는 '누가 썼는가'만 남긴다. 값 수준에서 UUID 모양이 하나도 없어야 한다.
    func testHealthKitSourcesCarryNoDeviceIdentifier() throws {
        let uuid = "81AF5A52-1C1B-4E5A-9F57-0D1E2C3B4A59"
        var r = D.Recorder()
        r.noteHKDelivery(via: "initial", isNewMeasurement: true, lag: 1, sampleCount: 1, source: "com.apple.health.\(uuid)")
        r.noteHKDelivery(via: "update", isNewMeasurement: true, lag: 1, sampleCount: 1, source: "com.apple.health.\(uuid.lowercased())")
        r.noteHKDelivery(via: "builder", isNewMeasurement: true, lag: 1, sampleCount: 1, source: "builder")
        r.noteHKDelivery(via: "update", isNewMeasurement: true, lag: 1, sampleCount: 1, source: "com.example.diveapp")
        let s = r.snapshot(capturedAt: Date(), reason: "test", device: D.Device(), motionStatus: D.Motion(),
                           workout: D.Workout(), depthSource: "HK", debugHooks: nil)
        XCTAssertEqual(s.depthPath?.hkSources, ["com.apple.health.*", "builder", "com.example.diveapp"],
                       "소스를 '누가 썼는가'로 줄이지 않았다")
        let data = try XCTUnwrap(D.encoded(s))
        let pattern = try NSRegularExpression(pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
        for string in allStrings(try JSONSerialization.jsonObject(with: data)) {
            let range = NSRange(string.startIndex..<string.endIndex, in: string)
            XCTAssertNil(pattern.firstMatch(in: string, range: range), "스냅샷에 UUID 모양의 값이 있다: \(string)")
        }
        // 표.
        XCTAssertEqual(D.sanitizedSource("com.apple.health.\(uuid)"), "com.apple.health.*")
        XCTAssertEqual(D.sanitizedSource("x.\(uuid).y.\(uuid)"), "x.*.y.*")
        XCTAssertEqual(D.sanitizedSource("com.apple.health"), "com.apple.health")
        XCTAssertNil(D.sanitizedSource(nil))
        // 진단 CSV의 src 칸도 같은 값을 쓴다.
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {",
                              in: try watchSource("DiveSensorManager.swift"))
        XCTAssertTrue(ingest.contains("(\"src\", WatchDepthDiagnostics.sanitizedSource(latest.source) ?? \"-\")"))
        XCTAssertFalse(ingest.contains("(\"src\", latest.source"), "진단 CSV에 원래 소스(기기 UUID 포함)를 쓴다")
    }

    // MARK: - [3] 순수 도우미

    func testDepthBandTable() {
        let rows: [(measured: Double?, lastKnown: Double, band: D.DepthBand)] = [
            (5.99, 0, .below), (6.0, 0, .band), (6.3, 9, .band), (6.6, 0, .band), (6.61, 0, .beyond), (40, 0, .beyond),
            (nil, 5.99, .below), (nil, 6.0, .band), (nil, 6.6, .band), (nil, 6.61, .beyond), (nil, 31, .beyond),
            (.nan, 6.2, .band), (.infinity, 7, .beyond), (nil, .nan, .below), (nil, -.infinity, .below), (-1, 7, .below),
        ]
        for row in rows {
            XCTAssertEqual(D.depthBand(measured: row.measured, lastKnown: row.lastKnown), row.band,
                           "measured=\(String(describing: row.measured)) lastKnown=\(row.lastKnown)")
        }
    }

    func testMedianTable() {
        XCTAssertNil(D.median([]))
        XCTAssertNil(D.median([.nan]))
        XCTAssertEqual(D.median([3]), 3)
        XCTAssertEqual(D.median([3, 1]), 2)
        XCTAssertEqual(D.median([10, 1, 2, 3]), 2.5)
        XCTAssertEqual(D.median([5, 1, 9]), 5)
        XCTAssertEqual(D.median([.nan, 4, 2, .infinity]), 3, "유한하지 않은 값은 세지 않는다")
    }

    func testOSBuildParsing() {
        XCTAssertEqual(D.osBuild(fromVersionString: "Version 27.0 (Build 24R5091f)"), "24R5091f")
        XCTAssertEqual(D.osBuild(fromVersionString: "Version 10.6.1 (Build 21U580)"), "21U580")
        XCTAssertNil(D.osBuild(fromVersionString: "Version 27.0"))
        XCTAssertNil(D.osBuild(fromVersionString: "Build "))
        XCTAssertNil(D.osBuild(fromVersionString: ""))
    }

    func testClipAndRounding() {
        XCTAssertNil(D.clip(nil))
        XCTAssertNil(D.clip(""))
        XCTAssertEqual(D.clip("abc", 3), "abc")
        XCTAssertEqual(D.clip("abcd", 3), "abc")
        XCTAssertEqual(D.clip(String(repeating: "z", count: 500))?.count, D.maxTextLength)
        XCTAssertEqual(D.rounded(1.23456), 1.23)
        XCTAssertNil(D.rounded(.nan))
        XCTAssertNil(D.rounded(nil))
    }

    func testWorkoutChannelTables() {
        XCTAssertEqual(D.failureChannel(event: "session_init_failed", fields: [:]), "init")
        XCTAssertEqual(D.failureChannel(event: "begin_done", fields: ["ok": "0"]), "begin")
        XCTAssertNil(D.failureChannel(event: "begin_done", fields: ["ok": "1"]))
        XCTAssertNil(D.failureChannel(event: "begin_done", fields: [:]))
        XCTAssertEqual(D.failureChannel(event: "sess_fail", fields: [:]), "fail")
        for to in 0...7 {
            let expected: String? = (to == HKWorkoutSessionState.ended.rawValue || to == HKWorkoutSessionState.stopped.rawValue)
                ? "end" : nil
            XCTAssertEqual(D.failureChannel(event: "sess_state", fields: ["to": "\(to)"]), expected, "to=\(to)")
        }
        XCTAssertEqual(HKWorkoutSessionState.ended.rawValue, 3)
        XCTAssertEqual(HKWorkoutSessionState.stopped.rawValue, 6)
        for event in ["ledger", "callbacks", "toast_gate", "deep_source_warning", "start_request", "begin_fail_kept"] {
            XCTAssertNil(D.failureChannel(event: event, fields: ["ok": "0", "to": "3"]), event)
        }
        XCTAssertEqual(D.ledgerChannel(on: "fail_init"), "init")
        XCTAssertEqual(D.ledgerChannel(on: "fail_begin"), "begin")
        XCTAssertEqual(D.ledgerChannel(on: "sess_fail"), "fail")
        XCTAssertEqual(D.ledgerChannel(on: "sess_end"), "end")
        XCTAssertEqual(D.ledgerChannel(on: "fail_unavail"), "unavail")
        for on in ["begin_ok", "fail_other", ""] { XCTAssertNil(D.ledgerChannel(on: on), on) }
        // 원장 판정 줄의 'on' 값은 센서 매니저 소스의 그 문자열과 같아야 한다.
        let src = (try? watchSource("DiveSensorManager.swift")) ?? ""
        for on in ["fail_begin", "sess_fail", "sess_end"] {
            XCTAssertTrue(src.contains("(\"on\", \"\(on)\")"), "원장 판정 줄 on=\(on)이 소스에 없다 — 실패가 승격되지 않는다")
        }
        XCTAssertTrue(src.contains("(\"on\", \"fail_\\(origin)\")"), "fail_<origin> 판정 줄이 소스에 없다")
        for origin in ["\"init\"", "\"unavail\""] {
            XCTAssertTrue(src.contains("origin: \(origin)"), "실패 경로 origin \(origin)이 소스에 없다")
        }
        XCTAssertEqual(D.fieldMap([("n", "1"), ("att", "2"), ("n", "9")]), ["n": "1", "att": "2"], "같은 키는 앞의 것")
    }

    // MARK: - [4] 기록기

    func testCoreMotionBandCounters() {
        var r = D.Recorder()
        r.noteCM(depth: 0.4, pressureKPa: 105, state: "submergedShallow", maximumDepth: 6, lastKnownDepth: 0.2)
        r.noteCM(depth: 6.2, pressureKPa: 163, state: "submergedDeep", maximumDepth: 6, lastKnownDepth: 5.9)
        r.noteCM(depth: 6.5, pressureKPa: nil, state: "approachingMaxDepth", maximumDepth: 6, lastKnownDepth: 6.2)
        r.noteCM(depth: nil, pressureKPa: 166, state: "pastMaxDepth", maximumDepth: 6, lastKnownDepth: 6.55)
        r.noteCM(depth: nil, pressureKPa: nil, state: "sensorDepthError", maximumDepth: 6, lastKnownDepth: 8.1)
        r.noteCM(depth: nil, pressureKPa: 190, state: "sensorDepthError", maximumDepth: nil, lastKnownDepth: 12)
        XCTAssertEqual(r.motion.measurements, 6)
        XCTAssertEqual(r.motion.bandMeasurements, 3)
        XCTAssertEqual(r.motion.bandDepthNil, 1)
        XCTAssertEqual(r.motion.bandPressureNil, 1)
        XCTAssertEqual(r.motion.beyondMeasurements, 2)
        XCTAssertEqual(r.motion.beyondDepthNil, 2)
        XCTAssertEqual(r.motion.beyondPressureNil, 1)
        XCTAssertEqual(r.motion.deepestDepth, 6.5)
        XCTAssertEqual(r.motion.lastState, "sensorDepthError")
        XCTAssertEqual(r.motion.maximumDepth, 6, "최대 수심을 주지 않는 측정이 이미 받은 값을 지웠다")
    }

    func testHealthKitDeliveriesPumpSuccessAndLag() {
        var r = D.Recorder()
        r.noteHKDelivery(via: "update", isNewMeasurement: true, lag: 10, sampleCount: 1, source: "com.apple.a")
        XCTAssertEqual(r.depthPath.pumpSuccesses, 0, "재실행 없이 온 측정을 펌프 성공으로 셌다")
        r.notePumpRequery()
        r.noteHKDelivery(via: "initial", isNewMeasurement: false, lag: 50, sampleCount: 1, source: "com.apple.a")
        XCTAssertEqual(r.depthPath.pumpSuccesses, 0, "같은 측정의 재배달을 펌프 성공으로 셌다")
        r.noteHKDelivery(via: "initial", isNewMeasurement: true, lag: 1, sampleCount: 4, source: "com.apple.b")
        r.noteHKDelivery(via: "initial", isNewMeasurement: true, lag: 2, sampleCount: 1, source: "com.apple.b")
        XCTAssertEqual(r.depthPath.pumpSuccesses, 1, "재실행 하나에 성공은 한 번이다")
        r.notePumpRequery()
        r.notePumpRequery()
        r.noteHKDelivery(via: "builder", isNewMeasurement: true, lag: 3, sampleCount: 1, source: nil)
        r.noteHKDelivery(via: "elsewhere", isNewMeasurement: true, lag: -1, sampleCount: 1, source: "")
        XCTAssertEqual(r.depthPath.pumpRuns, 3)
        XCTAssertEqual(r.depthPath.pumpSuccesses, 2)
        XCTAssertEqual(r.depthPath.deliveriesInitial, 3)
        XCTAssertEqual(r.depthPath.deliveriesUpdate, 1)
        XCTAssertEqual(r.depthPath.deliveriesBuilder, 1)
        XCTAssertEqual(r.depthPath.newMeasurements, 5)
        XCTAssertEqual(r.lags, [10, 1, 2, 3], "음수 지연·재배달 지연을 셌다")
        XCTAssertEqual(r.depthPath.lagMax, 10)
        XCTAssertEqual(r.depthPath.maxSampleCount, 4)
        XCTAssertTrue(r.depthPath.multiValueSampleSeen)
        XCTAssertEqual(r.depthPath.hkSources, ["com.apple.a", "com.apple.b"])
        let s = r.snapshot(capturedAt: Date(), reason: "t", device: D.Device(), motionStatus: D.Motion(),
                           workout: D.Workout(), depthSource: nil, debugHooks: nil)
        XCTAssertEqual(s.depthPath?.lagMedian, 2.5)
        // 지연 표본은 최근 keptLags개만.
        var many = D.Recorder()
        for i in 0..<(D.keptLags + 10) {
            many.noteHKDelivery(via: "update", isNewMeasurement: true, lag: Double(i), sampleCount: 1, source: nil)
        }
        XCTAssertEqual(many.lags.count, D.keptLags)
        XCTAssertEqual(many.lags.first, 10)
    }

    func testDepthClockMaxAgeAndSensorLostEntries() {
        var r = D.Recorder()
        r.noteDepthClock(age: 400, lost: true, diveActive: false)
        XCTAssertNil(r.depthPath.maxClockAge, "다이브 밖의 시계 나이를 셌다")
        XCTAssertEqual(r.depthPath.sensorLostCount, 0)
        for (age, lost) in [(1.0, false), (31.0, true), (32.0, true), (2.0, false), (35.5, true), (.nan, true)] {
            r.noteDepthClock(age: age, lost: lost, diveActive: true)
        }
        XCTAssertEqual(r.depthPath.sensorLostCount, 2, "SENSOR LOST 진입이 아니라 틱을 셌다")
        XCTAssertEqual(r.depthPath.maxClockAge, 35.5)
        r.noteDepthClock(age: 0, lost: false, diveActive: false)
        r.noteDepthClock(age: 31, lost: true, diveActive: true)
        XCTAssertEqual(r.depthPath.sensorLostCount, 3, "다이브 밖을 지난 뒤의 새 진입을 세지 않았다")
        r.noteOverlayShown()
        r.noteOverlayShown()
        XCTAssertEqual(r.depthPath.overlayCount, 2)
    }

    func testWorkoutFailuresArePromotedOnlyAfterTheLedgerCountsThem() {
        var r = D.Recorder()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var authReads = 0
        let auth: () -> Int? = { authReads += 1; return 2 }

        // beginCollection 실패 → 원장 retry: 마지막 실패, 세션은 끝남.
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "begin_done",
                                               fields: [("ok", "0"), ("n", "1"), ("domain", "com.apple.healthkit"), ("code", "5"),
                                                        ("desc", "Not authorized"), ("uDomain", "NSPOSIX"), ("uCode", "1"),
                                                        ("att", "9"), ("ss", "1"), ("app", "2")],
                                               at: t0, shareAuthorization: auth))
        XCTAssertNil(r.lastEvent, "원장 판정 전에 올렸다")
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_begin"), ("decision", "retry2")],
                                              at: t0.addingTimeInterval(1), shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent, D.WorkoutEvent(channel: "begin", domain: "com.apple.healthkit", code: 5,
                                                   underlyingDomain: "NSPOSIX", underlyingCode: 1, detail: "Not authorized",
                                                   attempt: 1, appState: 2, sessionState: 1, shareAuthorization: 2,
                                                   decision: "retry2", kept: false, at: 1_700_000_000))
        XCTAssertEqual(r.failureReports, 1)
        XCTAssertEqual(authReads, 1)

        // 남의 세션이 보낸 실패 → 원장이 무시: 올리지 않는다.
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "sess_fail", fields: [("isCur", "0"), ("domain", "x"), ("code", "8")],
                                               at: t0, shareAuthorization: auth))
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "ledger",
                                               fields: [("on", "sess_fail"), ("decision", "ignore_notCurrentSession")],
                                               at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.channel, "begin", "원장이 무시한 보고가 마지막 실패를 덮었다")
        XCTAssertNil(r.pendingEvent)
        XCTAssertEqual(r.ignoredReports, 1)

        // 도는 세션의 수집 실패 → 원장 activate: 세션을 유지했다.
        _ = r.noteWorkoutDiagnostic(event: "begin_done", fields: [("ok", "0"), ("code", "3")], at: t0, shareAuthorization: auth)
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_begin"), ("decision", "activate")],
                                              at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.kept, true)
        XCTAssertEqual(r.lastEvent?.code, 3)

        // 앞선 줄 없이 오는 판정(HealthKit 사용 불가).
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_unavail"), ("n", "1"), ("decision", "retry2")],
                                              at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.channel, "unavail")
        XCTAssertEqual(r.lastEvent?.attempt, 1)
        XCTAssertNil(r.lastEvent?.code)

        // 세션 생성 예외 → 시리즈 실패.
        _ = r.noteWorkoutDiagnostic(event: "session_init_failed", fields: [("n", "3"), ("domain", "com.apple.healthkit"), ("code", "14")],
                                    at: t0, shareAuthorization: auth)
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_init"), ("decision", "fail")],
                                              at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.channel, "init")
        XCTAssertEqual(r.lastEvent?.code, 14)
        XCTAssertEqual(r.lastEvent?.decision, "fail")

        // 활성 세션의 OS 회수(종료 상태) → 재무장. 돌기 시작한 상태 변화는 실패가 아니다.
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "sess_state", fields: [("to", "2"), ("isCur", "1")], at: t0, shareAuthorization: auth))
        XCTAssertNil(r.pendingEvent)
        _ = r.noteWorkoutDiagnostic(event: "sess_state", fields: [("to", "3"), ("isCur", "1")], at: t0, shareAuthorization: auth)
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "sess_end"), ("decision", "rearm")],
                                              at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.channel, "end")
        XCTAssertEqual(r.lastEvent?.kept, false)

        // 앱이 스스로 끝낸 세션 — 원장 무시.
        _ = r.noteWorkoutDiagnostic(event: "sess_state", fields: [("to", "3"), ("isCur", "0")], at: t0, shareAuthorization: auth)
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "sess_end"), ("decision", "ignore_staleGeneration")],
                                               at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent?.channel, "end")
        XCTAssertEqual(r.lastEvent?.decision, "rearm")

        // 성공·관계없는 줄은 실패 기록을 바꾸지 않는다(활성이 된 적이 있다는 사실과 경고가 났다는 사실만 남는다).
        // 깊은 수심원 경고는 저장할 때다.
        let before = r
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "begin_done", fields: [("ok", "1")], at: t0, shareAuthorization: auth))
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "begin_ok"), ("decision", "activate")],
                                               at: t0, shareAuthorization: auth))
        XCTAssertFalse(r.noteWorkoutDiagnostic(event: "callbacks", fields: [("ok", "0")], at: t0, shareAuthorization: auth))
        XCTAssertTrue(r.noteWorkoutDiagnostic(event: "deep_source_warning", fields: [], at: t0, shareAuthorization: auth))
        XCTAssertEqual(r.lastEvent, before.lastEvent)
        XCTAssertEqual(r.pendingEvent, before.pendingEvent)
        XCTAssertEqual(r.motion, before.motion)
        XCTAssertEqual(r.depthPath, before.depthPath)
        XCTAssertFalse(before.workoutEverActive)
        XCTAssertTrue(r.workoutEverActive, "정상 활성 줄을 '활성이 된 적 있음'으로 남기지 않는다")
        XCTAssertTrue(r.deepSourceWarningSeen)
        XCTAssertEqual(r.failureReports, 5)
        XCTAssertEqual(r.ignoredReports, 2)
    }

    func testANewDiveStartsFreshButCarriesTheLastFailure() {
        var r = D.Recorder()
        r.noteCM(depth: 6.3, pressureKPa: nil, state: "approachingMaxDepth", maximumDepth: 6, lastKnownDepth: 6)
        r.notePumpRequery()
        r.noteDepthClock(age: 40, lost: true, diveActive: true)
        _ = r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_unavail"), ("decision", "fail")],
                                    at: Date(), shareAuthorization: { nil })
        let carried = D.WorkoutEvent(channel: "fail", code: 7)
        r.beginDive(carrying: carried)
        XCTAssertEqual(r, D.Recorder(lastEvent: carried), "다이브 시작이 지난 다이브의 통계를 남겼다")
        r.beginDive(carrying: nil)
        XCTAssertNil(r.lastEvent, "저장본에 없는(원격 삭제가 지운) 실패를 이어받았다")
    }

    func testSnapshotAssemblesStatusAndCounters() {
        let s = populated()
        XCTAssertEqual(s.capturedAt, 1_700_000_100)
        XCTAssertEqual(s.reason, "session_end")
        XCTAssertEqual(s.motion?.authorization, 3)
        XCTAssertEqual(s.motion?.submersionAvailable, true)
        XCTAssertEqual(s.motion?.maximumDepth, 6)
        XCTAssertEqual(s.motion?.bandMeasurements, 1)
        XCTAssertEqual(s.motion?.beyondDepthNil, 1)
        XCTAssertEqual(s.workout?.failureReports, 1)
        XCTAssertEqual(s.workout?.failedSeries, 1)
        XCTAssertEqual(s.workout?.deepSourceWarning, true)
        XCTAssertEqual(s.lastWorkoutEvent?.code, 5)
        XCTAssertEqual(s.depthPath?.pumpSuccesses, 1)
        XCTAssertEqual(s.depthPath?.lagMedian, 1.4)
        XCTAssertEqual(s.depthPath?.maxClockAge, 21)
        XCTAssertEqual(s.depthPath?.depthSource, "HK")
        XCTAssertEqual(s.debugHooks?.skipWorkout, true)
        // 기록기가 최대 수심을 보지 못했으면 상태 쪽 값을 쓴다.
        let fallback = D.Recorder().snapshot(capturedAt: Date(), reason: "r", device: D.Device(),
                                             motionStatus: D.Motion(maximumDepth: 6.04), workout: D.Workout(),
                                             depthSource: nil, debugHooks: nil)
        XCTAssertEqual(fallback.motion?.maximumDepth, 6.04)
        XCTAssertNil(fallback.lastWorkoutEvent)
    }

    func testDeviceInfoIsReadFromTheRunningApp() {
        let d = D.currentDevice()
        XCTAssertNotNil(d.model)
        XCTAssertNotNil(d.osVersion)
        XCTAssertEqual(d.osVersion?.split(separator: ".").count, 3)
        XCTAssertNotNil(d.appBuild)
        XCTAssertNotNil(d.appVersion)
        XCTAssertNotNil(d.sdk, "DTSDKName을 읽지 못했다")
        XCTAssertEqual(d.depthCapability, WatchDepthCapability.current.rawValue)
    }

    // MARK: - [5] 실제 DiveSensorManager

    func testTheRealSensorManagerRecordsCoreMotionAndWorkoutFailures() async throws {
        let suiteName = "WatchDepthDiagnosticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        func measure(_ depth: Double?, _ state: CMDepthLimitState, pressure: Double?) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state, maximumDepthMeters: 6,
                                                                  measuredAt: Date(), pressureKPa: pressure))
        }
        measure(5.0, .submergedDeep, pressure: 150)
        measure(6.2, .submergedDeep, pressure: 162)
        measure(6.5, .approachingMaxDepth, pressure: nil)
        measure(nil, .pastMaxDepth, pressure: nil)
        var s = sm.depthDiagnosticsSnapshot(reason: "test")
        XCTAssertEqual(s.motion?.measurements, 4)
        XCTAssertEqual(s.motion?.bandMeasurements, 3)
        XCTAssertEqual(s.motion?.bandDepthNil, 1)
        XCTAssertEqual(s.motion?.bandPressureNil, 2)
        XCTAssertEqual(s.motion?.deepestDepth, 6.5)
        XCTAssertEqual(s.motion?.lastState, "pastMaxDepth")
        XCTAssertNil(defaults.data(forKey: D.storageKey), "CM 측정마다 저장했다 — 저장은 실패와 세션 끝에서만이다")

        sm.logWorkoutDiagnostic("begin_done", [("ok", "0"), ("n", "1"), ("domain", "com.apple.healthkit"), ("code", "5")])
        XCTAssertNil(sm.depthDiagnosticsSnapshot(reason: "test").lastWorkoutEvent)
        sm.logWorkoutDiagnostic("ledger", [("on", "fail_begin"), ("n", "1"), ("decision", "retry2")])
        s = sm.depthDiagnosticsSnapshot(reason: "test")
        XCTAssertEqual(s.lastWorkoutEvent?.channel, "begin")
        XCTAssertEqual(s.lastWorkoutEvent?.code, 5)
        XCTAssertEqual(s.lastWorkoutEvent?.decision, "retry2")
        XCTAssertNotNil(s.lastWorkoutEvent?.shareAuthorization, "실패 순간의 워크아웃 공유 권한을 남기지 않는다")
        let stored = try XCTUnwrap(D.decoded(defaults.data(forKey: D.storageKey)), "원장이 센 실패를 곧바로 저장하지 않았다")
        XCTAssertEqual(stored.reason, "workout_failure")
        XCTAssertEqual(stored.lastWorkoutEvent?.code, 5)
        XCTAssertNotNil(stored.device?.model)

        // 다음 다이브: 통계는 새로, 마지막 실패는 저장본에서.
        sm.setDiveActive(false)
        sm.setDiveActive(true)
        s = sm.depthDiagnosticsSnapshot(reason: "test")
        XCTAssertEqual(s.motion?.measurements, 0)
        XCTAssertEqual(s.lastWorkoutEvent?.code, 5)
        // 원격 삭제가 저장본을 지웠으면 이어받지 않는다.
        defaults.removeObject(forKey: D.storageKey)
        sm.setDiveActive(false)
        sm.setDiveActive(true)
        XCTAssertNil(sm.depthDiagnosticsSnapshot(reason: "test").lastWorkoutEvent)
        sm.setDiveActive(false)
    }

    // 다이브 끝 스냅샷은 워크아웃을 멈춘 뒤에 찍힌다 — 그때의 상태는 늘 idle/비활성이다. 멈추기 직전의 상태와
    // '한 번이라도 활성이 됐는가'를 남겨야 '워크아웃이 돌았는가, 시작 중에 걸려 있었는가'를 원격 제보에서 읽는다.
    func testTheSessionEndSnapshotReportsTheWorkoutAsItWasBeforeItWasStopped() {
        var r = D.Recorder()
        let idle = D.Workout(active: false, startupState: "idle", degraded: false)
        // 시작이 끝나지 않은 채 다이브가 끝났다.
        r.noteWorkoutStop(active: false, startupState: "starting2", degraded: false)
        var s = r.snapshot(capturedAt: Date(), reason: "session_end", device: D.Device(), motionStatus: D.Motion(),
                           workout: idle, depthSource: "CM", debugHooks: nil)
        XCTAssertEqual(s.workout?.startupState, "starting2", "멈춘 뒤의 idle을 그대로 싣는다 — 시작이 걸려 있었는지 알 수 없다")
        XCTAssertEqual(s.workout?.active, false)
        XCTAssertEqual(s.workout?.everActive, false)
        // 수집 없이 유지한 세션으로 다이브를 마쳤다.
        r = D.Recorder()
        _ = r.noteWorkoutDiagnostic(event: "begin_fail_kept", fields: [("n", "1")], at: Date(), shareAuthorization: { nil })
        r.noteWorkoutStop(active: true, startupState: "active", degraded: true)
        s = r.snapshot(capturedAt: Date(), reason: "session_end", device: D.Device(), motionStatus: D.Motion(),
                       workout: idle, depthSource: "CM", debugHooks: nil)
        XCTAssertEqual(s.workout?.active, true)
        XCTAssertEqual(s.workout?.degraded, true, "수집 없이 유지한 세션이 다이브 끝 스냅샷에서 사라진다")
        XCTAssertEqual(s.workout?.everActive, true)
        // 정상 활성 줄도 '활성이 된 적 있음'이다. 멈춘 뒤 다시 활성이 되면 앞의 멈춤 기록은 끝 상태가 아니다.
        r = D.Recorder()
        r.noteWorkoutStop(active: false, startupState: "failed", degraded: false)
        _ = r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "begin_ok"), ("n", "1"), ("decision", "activate")],
                                    at: Date(), shareAuthorization: { nil })
        s = r.snapshot(capturedAt: Date(), reason: "test", device: D.Device(), motionStatus: D.Motion(),
                       workout: D.Workout(active: true, startupState: "active", degraded: false), depthSource: "HK", debugHooks: nil)
        XCTAssertEqual(s.workout?.startupState, "active")
        XCTAssertEqual(s.workout?.everActive, true)
        // 활성 판정 표.
        XCTAssertTrue(D.isWorkoutActivation(event: "ledger", fields: ["on": "begin_ok", "decision": "activate"]))
        XCTAssertFalse(D.isWorkoutActivation(event: "ledger", fields: ["on": "begin_ok", "decision": "ignore_staleSession"]))
        XCTAssertFalse(D.isWorkoutActivation(event: "ledger", fields: ["on": "fail_begin", "decision": "activate"]),
                       "수집 실패의 유지 판정은 begin_fail_kept 줄로 센다(같은 시도를 두 번 세지 않는다)")
        XCTAssertTrue(D.isWorkoutActivation(event: "begin_fail_kept", fields: [:]))
        XCTAssertTrue(D.isWorkoutActivation(event: "adopted", fields: [:]))
        XCTAssertFalse(D.isWorkoutActivation(event: "begin_done", fields: ["ok": "1"]))
        // 경고가 났다는 사실은 기록기가 따로 남긴다 — 다이브 끝 앞에서 래치를 다시 시드해도 사라지지 않게.
        r = D.Recorder()
        _ = r.noteWorkoutDiagnostic(event: "deep_source_warning", fields: [], at: Date(), shareAuthorization: { nil })
        s = r.snapshot(capturedAt: Date(), reason: "session_end", device: D.Device(), motionStatus: D.Motion(),
                       workout: D.Workout(deepSourceWarning: false), depthSource: "HK", debugHooks: nil)
        XCTAssertEqual(s.workout?.deepSourceWarning, true)
    }

    // 배선: 멈추기 직전의 상태는 stopDiveWorkout이 무엇이든 지우기 전에 남긴다. 활성 줄이 기록기에 들어가는 이름은 소스와 같다.
    func testTheStopIsRecordedBeforeTheWorkoutStateIsCleared() throws {
        let sensor = try watchSource("DiveSensorManager.swift")
        let stop = try body(of: "func stopDiveWorkout(file: String = #fileID, line: Int = #line, completion: (() -> Void)? = nil) {", in: sensor)
        XCTAssertTrue(stop.hasPrefix("workoutLedger.invalidate() workoutRestoredNotice.reset() depthDiag.noteWorkoutStop(active: isWorkoutActive, startupState: workoutStartupStateText, degraded: workoutCollectionDegraded) workoutStartupState = .idle"),
                      "워크아웃 상태를 지운 뒤에 남긴다 — 다이브 끝 스냅샷이 늘 idle이다")
        let code = compact(sensor)
        XCTAssertTrue(code.contains("(\"ledger\", [(\"on\", \"begin_ok\"), (\"n\", \"\\(attempt)\"), (\"decision\", decision.diagText)])"))
        XCTAssertTrue(code.contains("logWorkoutDiagnostic(\"begin_fail_kept\""))
        XCTAssertTrue(code.contains("logWorkoutDiagnostic(\"adopted\""))
    }

    // 이미 활성인 채 다시 부르는 setDiveActive(true)(센서 상실 hold·복구 무장의 마감 시드, 수중 재부팅 재개)는 진단 기록을
    // 비우지 않는다 — 비우면 그 다이브(앱이 수중에서 다시 뜬 다이브)의 session_end 스냅샷이 '아무것도 없었다'로 읽힌다.
    func testReSeedingAnActiveDiveKeepsTheDiagnostics() async throws {
        let suiteName = "WatchDepthDiagnosticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        for depth in [3.0, 4.0, 5.0] {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: .submergedDeep, maximumDepthMeters: 6,
                                                                  measuredAt: Date(), pressureKPa: 140))
        }
        XCTAssertEqual(sm.depthDiagnosticsSnapshot(reason: "test").motion?.measurements, 3)
        sm.setDiveActive(true)   // 마감 시드
        XCTAssertEqual(sm.depthDiagnosticsSnapshot(reason: "session_end").motion?.measurements, 3,
                       "다시 부른 시드가 이번 다이브의 진단을 지웠다")
        sm.setDiveActive(false)
        sm.setDiveActive(true)   // 새 다이브
        XCTAssertEqual(sm.depthDiagnosticsSnapshot(reason: "test").motion?.measurements, 0, "새 다이브가 지난 다이브의 통계를 이어받는다")
        sm.setDiveActive(false)
    }

    // MARK: - [6] 저장 키

    func testThePurgeAndWipeListsUseTheDeclaredKey() throws {
        let decl = try watchSource("WatchDepthDiagnostics.swift")
        XCTAssertTrue(decl.contains("static let storageKey = \"\(D.storageKey)\""), "선언과 상수가 다르다")
        let wipe = try body(of: "private func performRemoteWipe(_ command: RemoteWipeCommand) {",
                            in: try watchSource("WatchConnectivityManager.swift"))
        let list = try XCTUnwrap(wipe.range(of: "let keysToRemove = ["))
        let loop = try XCTUnwrap(wipe.range(of: "keysToRemove.forEach { defaults.removeObject(forKey: $0) }"))
        XCTAssertTrue(String(wipe[list.upperBound..<loop.lowerBound]).contains("WatchDepthDiagnostics.storageKey"),
                      "원격 계정 삭제가 진단 스냅샷을 남긴다")
        let purge = try body(of: "private static func purgeLegacySessionKeys() {", in: try watchSource("WatchSettingsManager.swift"))
        let purgeList = try XCTUnwrap(purge.range(of: "let legacyKeys = ["))
        let purgeLoop = try XCTUnwrap(purge.range(of: "for key in legacyKeys {"))
        XCTAssertTrue(String(purge[purgeList.upperBound..<purgeLoop.lowerBound]).contains("WatchDepthDiagnostics.storageKey"),
                      "첫 실행 퍼지가 복원으로 넘어온 진단 스냅샷을 남긴다")
        // 키 문자열을 옮겨 적은 곳이 없다 — 선언 하나뿐이다.
        let dir = repoRoot().appendingPathComponent("watch Watch App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50)
        var literalCount = 0
        for url in files {
            literalCount += count("\"\(D.storageKey)\"", in: compact(try String(contentsOf: url, encoding: .utf8)))
        }
        XCTAssertEqual(literalCount, 1, "진단 저장 키를 문자열로 옮겨 적은 곳이 있다 — 철자가 어긋나면 퍼지·삭제가 비어 지나간다")
    }

    // MARK: - [7] applicationContext

    func testTheContextKeyMatchesThePhoneAndTheSectionsMatchThePhoneRenderer() throws {
        let phone = try source("DiveComputer/PairedWatchDepthDiagnostics.swift")
        XCTAssertTrue(phone.contains("static let contextKey = \"\(D.contextKey)\""), "두 타깃의 context 키가 다르다")
        XCTAssertTrue(phone.contains("static let clearedAtContextKey = \"\(D.clearedAtContextKey)\""),
                      "두 타깃의 '진단을 지운 시각' context 키가 다르다 — 아이폰이 원격 삭제를 알아보지 못한다")
        let order = try XCTUnwrap(phone.range(of: "static let sectionOrder = ["))
        let close = try XCTUnwrap(phone.range(of: "]", range: order.upperBound..<phone.endIndex))
        let phoneSections = phone[order.upperBound..<close.lowerBound]
            .split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\n")) }
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(D.encoded(populated()))) as? [String: Any])
        let watchSections = json.keys.filter { !["schema", "capturedAt", "reason"].contains($0) }.sorted()
        XCTAssertEqual(phoneSections.sorted(), watchSections, "아이폰 블록의 칸 순서가 워치 스냅샷의 칸과 다르다")
    }

    func testTheWholeContextStaysSmall() throws {
        let worst = String(repeating: "w", count: 10_000)
        var r = D.Recorder()
        for i in 0..<6 { r.noteHKDelivery(via: "update", isNewMeasurement: true, lag: 1, sampleCount: 2, source: "\(i)\(worst)") }
        _ = r.noteWorkoutDiagnostic(event: "ledger", fields: [("on", "fail_unavail"), ("decision", worst), ("desc", worst),
                                                              ("domain", worst)], at: Date(), shareAuthorization: { 2 })
        let diag = try XCTUnwrap(D.encoded(r.snapshot(capturedAt: Date(), reason: worst, device: D.currentDevice(),
                                                      motionStatus: D.Motion(), workout: D.Workout(startupState: worst),
                                                      depthSource: worst, debugHooks: D.DebugHooks())))
        let context: [String: Any] = [
            "settings": try JSONEncoder().encode(AppSettings()),
            "settingsSentAt": Date().timeIntervalSince1970,
            "tankConfig": try JSONEncoder().encode(TankConfig()),
            "tankConfigSentAt": Date().timeIntervalSince1970,
            WatchDepthCapability.contextKey: WatchDepthCapability.fullDepth.rawValue,
            D.contextKey: diag
        ]
        let total = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0).count
        XCTAssertLessThan(diag.count, D.maxEncodedBytes)
        XCTAssertLessThan(total, 16_384, "applicationContext 전체가 16 KB를 넘는다(진단 \(diag.count) B, 전체 \(total) B)")
    }

    // MARK: - [8] 배선

    func testThePublishPathsAndTheWipe() throws {
        let wcm = try watchSource("WatchConnectivityManager.swift")
        let publish = try body(of: "func publishDepthDiagnosticsContext(_ data: Data?, clearedAt: Double? = nil) {", in: wcm)
        XCTAssertTrue(publish.hasPrefix("guard let session = session, session.activationState == .activated else { return } var context = session.applicationContext guard clearedAt != nil || (context[WatchDepthDiagnostics.contextKey] as? Data) != data else { return }"),
                      "기존 context를 병합하지 않거나, 같은 값도 다시 보낸다")
        XCTAssertTrue(publish.contains("context.removeValue(forKey: WatchDepthDiagnostics.contextKey)"))
        XCTAssertTrue(publish.contains("if let clearedAt { context[WatchDepthDiagnostics.clearedAtContextKey] = clearedAt }"),
                      "원격 삭제의 시각을 context에 싣지 않는다 — 아이폰이 이미 받은 삭제 전 사본을 계속 둔다")
        XCTAssertTrue(publish.contains("try session.updateApplicationContext(context)"))
        let code = compact(wcm)
        let capability = try index("self.publishDepthCapabilityContext()", in: code, "수심 능력 송신")
        let diag = try index("self.publishDepthDiagnosticsContext(WatchDepthDiagnostics.storedData())", in: code, "활성화 송신")
        XCTAssertLessThan(capability, diag)
        let wipe = try body(of: "private func performRemoteWipe(_ command: RemoteWipeCommand) {", in: wcm)
        let loop = try index("keysToRemove.forEach { defaults.removeObject(forKey: $0) }", in: wipe, "삭제 루프")
        let drop = try index("publishDepthDiagnosticsContext(nil, clearedAt: Date().timeIntervalSince1970)", in: wipe, "context 사본 제거")
        XCTAssertLessThan(loop, drop, "context 사본을 저장본보다 먼저 뺐다")

        let main = try watchSource("DiveMainView.swift")
        let finish = try body(of: "private func finishDiagnosticCapture() {", in: main)
        XCTAssertTrue(finish.hasSuffix("sensorManager.publishDepthDiagnostics(reason: \"session_end\")"),
                      "세션 끝이 진단 스냅샷을 보내지 않는다 — 개발자 모드 밖에서는 아이폰이 받을 길이 없다")
        XCTAssertFalse(finish.contains("if isDiagnosticLoggingEnabled { sensorManager.publishDepthDiagnostics"),
                       "스냅샷을 개발자 모드 뒤에 숨겼다")

        let sensor = try watchSource("DiveSensorManager.swift")
        let log = try body(of: "func logWorkoutDiagnostic(_ event: String, _ fields: [(String, String)] = [], csvMinInterval: TimeInterval = 0) {",
                           in: sensor)
        let diagLine = try index("workoutDiag(event, all)", in: log, "Workout 로그")
        let mirror = try index("if depthDiag.noteWorkoutDiagnostic(event: event, fields: all, at: Date(), shareAuthorization: { self.workoutShareAuthorizationRaw }) { persistDepthDiagnosticsAndSchedulePublish() }",
                               in: log, "실패 미러")
        XCTAssertLessThan(diagLine, mirror)
        let persist = try body(of: "private func persistDepthDiagnosticsAndSchedulePublish() {", in: sensor)
        XCTAssertTrue(persist.hasPrefix("if let data = WatchDepthDiagnostics.encoded(depthDiagnosticsSnapshot(reason: \"workout_failure\")) { WatchDepthDiagnostics.store(data, depthDiagnosticsDefaults) }"),
                      "실패를 곧바로 저장하지 않는다 — 다이브 중 앱이 끝나면 그 실패가 사라진다")
        XCTAssertTrue(persist.contains("DispatchQueue.main.asyncAfter(deadline: .now() + WatchDepthDiagnostics.failurePublishDelay, execute: work)"))
        let pub = try body(of: "func publishDepthDiagnostics(reason: String) {", in: sensor)
        XCTAssertTrue(pub.contains("WatchDepthDiagnostics.store(data, depthDiagnosticsDefaults) WatchConnectivityManager.shared.publishDepthDiagnosticsContext(data)"))
    }

    func testTheRecorderIsFedAtEverySourceAndReadByNoDecision() throws {
        let sensor = try watchSource("DiveSensorManager.swift")
        let code = compact(sensor)
        let setActive = try XCTUnwrap(sensor.range(of: "func setDiveActive(_ active: Bool) {"))
        let elseBranch = try XCTUnwrap(sensor.range(of: "} else {", range: setActive.upperBound..<sensor.endIndex))
        XCTAssertTrue(compact(String(sensor[setActive.upperBound..<elseBranch.lowerBound]))
                        .contains("depthDiag.beginDive(carrying: WatchDepthDiagnostics.decoded( WatchDepthDiagnostics.storedData(depthDiagnosticsDefaults))?.lastWorkoutEvent)"),
                      "다이브 시작이 진단 통계를 새로 세지 않거나, 저장본이 아닌 곳에서 실패를 이어받는다")
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: sensor)
        let pumpDelivery = try index("if isNewMeasurement { lastNewHKMeasurementAt = now hkPump.noteDelivery() }", in: ingest, "펌프 배달")
        let note = try index("depthDiag.noteHKDelivery(via: via.rawValue, isNewMeasurement: isNewMeasurement, lag: now.timeIntervalSince(latest.measuredAt), sampleCount: latest.count, source: latest.source)",
                             in: ingest, "배달 기록")
        let ageGuard = try index("guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }", in: ingest, "나이 가드")
        XCTAssertLessThan(pumpDelivery, note)
        XCTAssertLessThan(note, ageGuard, "나이 가드 뒤에서 세면 늦게 온 배달이 통계에서 빠진다")
        let tick = try body(of: "private func hkDepthPumpTick() {", in: sensor)
        XCTAssertTrue(tick.contains("hkPump.noteRequery(at: now, replacingPendingQuery: depthQueryInitialResultsPending) depthDiag.notePumpRequery()"))
        XCTAssertTrue(code.contains("if self.isUnavailable { self.sensorFreshness = .lost } else if timeSinceLastUpdate > 5.0 { self.sensorFreshness = .delayed(seconds: Int(timeSinceLastUpdate)) } else { self.sensorFreshness = .live } self.depthDiag.noteDepthClock(age: self.timeSinceLastSensorUpdate, lost: self.sensorFreshness == .lost, diveActive: self.isDiveActive)"))
        let setter = try body(of: "private func setDepthAvailability(_ value: DepthAvailability) {", in: sensor)
        XCTAssertEqual(setter, "guard depthAvailability != value else { return } if value.isUnavailable && isDiveActive { depthDiag.noteOverlayShown() } depthAvailability = value")
        let cm = try body(of: "func updateDepthFromSubmersion(_ update: CMDepthMeasurementUpdate) {", in: sensor)
        let row = try index("(\"pressure\", update.pressureKPa.map { String(format: \"%.2f\", $0) } ?? \"nil\"), (\"maxDepth\", update.maximumDepthMeters.map { String(format: \"%.2f\", $0) } ?? \"nil\") ] + cmLimitTestFields)",
                            in: cm, "cm_meas 압력·최대 수심 칸")
        let noteCM = try index("depthDiag.noteCM(depth: update.depthMeters, pressureKPa: update.pressureKPa, state: update.state.rawValue, maximumDepth: update.maximumDepthMeters, lastKnownDepth: rawDepth)",
                               in: cm, "CM 기록")
        let depthGuard = try index("guard let depthMeters = update.depthMeters, depthMeters.isFinite else {", in: cm, "수심 가드")
        XCTAssertLessThan(row, noteCM)
        XCTAssertLessThan(noteCM, depthGuard, "수심이 없는 측정(권한 한계 너머)을 세지 않는다 — 그것이 재려는 값이다")

        // 압력은 기록 전용 — 수심 판정은 읽지 않는다(cm_meas 칸 하나 + 진단 기록 하나).
        XCTAssertEqual(count("update.pressureKPa", in: code), 2, "압력이 기록 밖에서 읽힌다")
        XCTAssertEqual(count("pressureKPa", in: code), 3)
        // 기록기는 기록만 받는다 — 읽는 곳은 스냅샷 하나다.
        let uses = code.components(separatedBy: "depthDiag.").dropFirst().map { String($0.prefix(while: { $0.isLetter })) }
        XCTAssertEqual(Set(uses), ["beginDive", "noteHKDelivery", "notePumpRequery", "noteDepthClock", "noteOverlayShown",
                                   "noteCM", "noteWorkoutDiagnostic", "noteWorkoutStop", "snapshot"],
                       "진단 기록기를 판정이 읽는다")

        let wsm = compact(try watchSource("WaterSubmersionManager.swift"))
        XCTAssertTrue(wsm.contains("guard let pressure = measurement.pressure else { return nil } let value = pressure.converted(to: .kilopascals).value return value.isFinite ? value : nil"))
        XCTAssertTrue(wsm.contains("measuredAt: measurement.date, pressureKPa: pressureKPa )"))
        XCTAssertTrue(wsm.contains("init(depthMeters: Double?, state: CMDepthLimitState, maximumDepthMeters: Double?, measuredAt: Date, pressureKPa: Double? = nil) {"),
                      "기존 생성식(압력 없음)이 그대로 컴파일되게 기본값이 nil이어야 한다")
    }

    func testTheOldConstructorStillBuildsAMeasurementWithoutPressure() {
        let u = CMDepthMeasurementUpdate(depthMeters: 3, state: .submergedShallow, maximumDepthMeters: 6, measuredAt: Date())
        XCTAssertNil(u.pressureKPa)
        XCTAssertEqual(CMDepthMeasurementUpdate(depthMeters: 3, state: .submergedShallow, maximumDepthMeters: 6,
                                                measuredAt: u.measuredAt, pressureKPa: 130).pressureKPa, 130)
    }
}
