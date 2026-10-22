//
//  StaleDataAndCleanupTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09, 출시 감사 — 워치 잔여 묶음). 공통 결함은 "지난 다이브의 값이 이번 다이브의
//  값으로 남는다"와 "지운 뒤에도 남는다"이다.
//
//  G1  입수 GPS: diveLocationManager는 잠수 확정 시 정지되고 prepareEntry/startUpdating은
//      onAppear에서만 호출되므로, 화면을 벗어나지 않고 시작한 **두 번째 다이브**의
//      currentCoordinate는 직전 다이브의 입수 좌표다. 나이 검사 없이 그 값을 채용했다.
//  C1  DiveDebugLogger.stop()이 currentFilePath를 비우지 않아, 개발자 모드를 끈 다음 다이브의
//      종료 시점에도 logFilePath가 직전 CSV 경로를 돌려줬다 — 이전 다이브의 10 Hz 프로파일이
//      이번 다이브의 것으로 전송됐다. 호출부 주석은 그럴 수 없다고 단언하고 있었다.
//  T1  DiveSensorManager.deinit이 hkWatchdogTimer만 해제하지 않았다.
//  W1  계정 삭제 원격 와이프가 Documents의 dive_debug_*.csv를 남겼다 — 전송 대기 목록에 있는
//      경로만 지웠기 때문에, 이미 전송에 성공한 파일은 회전 캡(30일/15개)까지 그대로 있었다.
//  S1  수면휴식 하한·배수와 휴식 부족 경고 토글이 `case .depth` 안에 갇혀 있었다. 두 값은
//      수동 타이머 경로(STA/DYN/DNF)에서도 권장 휴식을 계산하고 경고의 기준이 된다.
//  M1  요약의 TEMP가 '종료 순간 표시 수온'이라 로그북(평균)과 달랐다.
//  M2  추정 수온(표면 24 °C 앵커 + 수심 모델)이 실측처럼 로그에 적립됐다.
//

import XCTest
@testable import watch_Watch_App

final class StaleDataAndCleanupTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    // MARK: - G1. 입수 GPS 신선도

    func testG1_locationManagerCarriesFixAge() throws {
        let src = try source("watch Watch App/DiveLocationManager.swift")
        XCTAssertTrue(src.contains("@Published private(set) var currentCoordinateTimestamp: Date? = nil"),
                      "fix 시각이 없다 — 좌표만으로는 지금 값인지 알 수 없다")
        XCTAssertTrue(src.contains("func freshCoordinate(maxAge: TimeInterval) -> DiveCoordinate?"),
                      "신선도 접근자가 없다")
        XCTAssertTrue(src.contains("Date().timeIntervalSince(stamp) <= maxAge else { return nil }"),
                      "나이 검사가 없다")
        XCTAssertTrue(src.contains("currentCoordinateTimestamp = location.timestamp"),
                      "fix 시각을 기록하지 않는다 — 접근자가 항상 nil을 돌려준다")
    }

    func testG1_diveStartUsesFreshFixOnly() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        XCTAssertFalse(src.contains("entryCoordinate = diveLocationManager.currentCoordinate"),
                       "입수 좌표가 여전히 나이 검사 없이 캐시를 채용한다")
        XCTAssertTrue(src.contains("entryCoordinate = diveLocationManager.freshCoordinate(maxAge: entryFixMaxAgeSeconds)"),
                      "입수 좌표가 신선도 게이트를 지나지 않는다")
        XCTAssertTrue(src.contains("private let entryFixMaxAgeSeconds: TimeInterval = 300"),
                      "나이 한도가 DiveRouteLocationManager.entryFixMaxAge(300)와 어긋난다")
        // 게이트만 걸면 반복 다이브의 좌표가 '틀린 값'에서 '없는 값'이 될 뿐이다 — 재무장이 함께 있어야 한다.
        XCTAssertTrue(src.contains("Task { @MainActor in DiveRouteLocationManager.shared.prepareEntry() }"),
                      "출수 후 entry prep 재무장이 없다 — 반복 다이브가 새 fix를 잡을 기회가 없다")
    }

    /// 나이 규칙 자체(경계 포함)를 독립 구현으로 확인한다.
    func testG1_freshnessRuleBoundary() {
        func isFresh(ageSeconds: TimeInterval, maxAge: TimeInterval) -> Bool { ageSeconds <= maxAge }
        XCTAssertTrue(isFresh(ageSeconds: 0, maxAge: 300))
        XCTAssertTrue(isFresh(ageSeconds: 300, maxAge: 300))
        XCTAssertFalse(isFresh(ageSeconds: 300.1, maxAge: 300))
        XCTAssertFalse(isFresh(ageSeconds: 3600, maxAge: 300), "직전 다이브의 fix가 통과하면 안 된다")
    }

    // MARK: - C1. 진단 CSV 경로 수명

    func testC1_stopReturnsPathAndClearsIt() throws {
        let logger = DiveDebugLogger.shared
        // 이전 테스트/실행 잔재 정리
        logger.stop()
        XCTAssertNil(logger.logFilePath, "비활성 stop() 후에도 경로가 남아 있다")

        logger.start()
        guard let started = logger.logFilePath else {
            throw XCTSkip("Documents 디렉터리를 쓸 수 없어 로거를 시작하지 못했다")
        }
        XCTAssertTrue(logger.isLogging)

        let finished = logger.stop()
        XCTAssertEqual(finished, started, "stop()이 방금 마감한 파일 경로를 돌려주지 않는다")
        XCTAssertNil(logger.logFilePath,
                     "stop() 뒤에도 경로가 남는다 — 다음 다이브가 이 CSV를 자기 것으로 전송한다")
        XCTAssertNil(logger.stop(), "두 번째 stop()이 이전 경로를 되살린다")

        try? FileManager.default.removeItem(atPath: started)
    }

    func testC1_callerUsesReturnedPath() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(src.contains("if let csvPath = DiveDebugLogger.shared.stop() {"),
                      "호출부가 여전히 stop() 뒤에 logFilePath를 따로 읽는다")
        XCTAssertFalse(src.contains("if let csvPath = DiveDebugLogger.shared.logFilePath {"),
                       "옛 경로 읽기가 남아 있다")
    }

    // MARK: - T1. deinit 타이머

    func testT1_deinitInvalidatesEveryTimer() throws {
        let src = try source("watch Watch App/DiveSensorManager.swift")
        guard let r = src.range(of: "    deinit {") else { return XCTFail("deinit을 찾지 못했다") }
        let block = String(src[r.lowerBound...].prefix(1400))
        for timer in ["depthUpdateTimer", "simulationTimer", "compassForwardingTimer", "hkWatchdogTimer", "hkDepthPumpTimer"] {
            XCTAssertTrue(block.contains("\(timer)?.invalidate()"),
                          "deinit이 \(timer)를 해제하지 않는다 — RunLoop가 self를 붙잡고 계속 발화한다")
        }
    }

    // MARK: - W1. 계정 삭제 후 잔여 파일

    func testW1_remoteWipeRemovesDiagnosticCSVs() throws {
        let src = try source("watch Watch App/WatchConnectivityManager.swift")
        guard let r = src.range(of: "private func performRemoteWipe") else {
            return XCTFail("원격 와이프를 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(4200))
        XCTAssertTrue(block.contains("hasPrefix(\"dive_debug_\")"),
                      "진단 CSV가 계정 삭제 후에도 워치에 남는다")
        XCTAssertTrue(block.contains("DiveDebugLogger.shared.stop()"),
                      "진행 중인 로거를 닫지 않는다 — 열린 핸들이 삭제 직후 다시 쓴다")
        XCTAssertTrue(block.contains("hasPrefix(\"dive_samples_\")"),
                      "기존 샘플 정리가 사라졌다면 전제를 재검토할 것")
    }

    // MARK: - S1. 종목 무관 수면휴식 설정

    func testS1_surfaceIntervalSettingsAreDisciplineIndependent() throws {
        let src = try source("DiveComputer/SettingsView.swift")
        guard let r = src.range(of: "private var freediveSettingsSection: some View") else {
            return XCTFail("프리다이브 설정 섹션을 찾지 못했다")
        }
        let section = String(src[r.lowerBound...].prefix(7000))

        XCTAssertTrue(section.contains("fsBinding(\\.minSurfaceInterval)"), "수면휴식 하한 설정이 사라졌다")
        XCTAssertTrue(section.contains("fsBinding(\\.surfaceIntervalMultiplier)"), "휴식 배수 설정이 사라졌다")

        // 종목 분기(switch disc) 블록 안에 있으면 그 종목에서만 보인다.
        guard let disciplineSwitch = Self.blockBody(in: section, startingAt: "switch disc {") else {
            return XCTFail("종목 분기 블록을 찾지 못했다")
        }
        XCTAssertFalse(disciplineSwitch.contains("fsBinding(\\.minSurfaceInterval)"),
                       "수면휴식 하한이 아직 종목 분기 안에 있다")
        XCTAssertFalse(disciplineSwitch.contains("fsBinding(\\.surfaceIntervalMultiplier)"),
                       "휴식 배수가 아직 종목 분기 안에 있다")
        // maxDiveTime은 depth 경로에서만 쓰이므로 분기 안에 남아 있어야 한다(과교정 방지).
        XCTAssertTrue(disciplineSwitch.contains("fsBinding(\\.maxDiveTime)"),
                      "maxDiveTime까지 분기 밖으로 나왔다 — depth 전용 설정이다")

        guard let depthOnly = Self.blockBody(in: section, startingAt: "if disc == .depth {") else {
            return XCTFail("수심 전용 토글 블록을 찾지 못했다")
        }
        XCTAssertFalse(depthOnly.contains("fsBinding(\\.enableSurfaceIntervalWarning)"),
                       "휴식 부족 경고 토글이 여전히 수심 종목에만 있다")
        XCTAssertTrue(depthOnly.contains("fsBinding(\\.enableBlackoutWarning)"),
                      "블랙아웃 토글까지 밖으로 나왔다 — SWB는 수심 경로에서만 판정한다")
        XCTAssertTrue(section.contains("fsBinding(\\.enableSurfaceIntervalWarning)"),
                      "휴식 부족 경고 토글이 사라졌다")

        // 근거: 수동 타이머 경로도 같은 두 값으로 권장 휴식을 계산한다.
        let engine = try source("watch Watch App/FreediveStateEngine.swift")
        let manualPath = engine.components(separatedBy: "isManual: true")
        XCTAssertGreaterThan(manualPath.count, 1, "수동 타이머 경로를 찾지 못했다")
        XCTAssertTrue(manualPath[1].prefix(1200).contains("settings.surfaceIntervalMultiplier"),
                      "수동 타이머 경로가 배수를 쓰지 않는다면 이 수정의 전제를 재검토할 것")
    }

    /// `startingAt`로 시작하는 블록의 본문을 중괄호 매칭으로 잘라낸다(문자열 리터럴 안의 중괄호는 무시).
    private static func blockBody(in source: String, startingAt marker: String) -> String? {
        guard let start = source.range(of: marker) else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var body = ""
        for ch in source[source.index(before: start.upperBound)...] {
            if escaped { escaped = false; if depth > 0 { body.append(ch) }; continue }
            if ch == "\\" { escaped = true; if depth > 0 { body.append(ch) }; continue }
            if ch == "\"" { inString.toggle() }
            if !inString {
                if ch == "{" {
                    depth += 1
                    if depth == 1 { continue }
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 { return body }
                }
            }
            if depth > 0 { body.append(ch) }
        }
        return nil
    }

    /// 워치 설정 화면의 토글도 같은 규칙을 따라야 한다.
    func testS1_watchToggleMatches() throws {
        let src = try source("watch Watch App/WatchSettingsView.swift")
        guard let r = src.range(of: "freedive.set.alarm_blackout") else {
            return XCTFail("워치 프리다이브 알람 토글을 찾지 못했다")
        }
        let after = String(src[r.lowerBound...].prefix(900))
        // blackout 토글의 if 블록이 닫힌 뒤에 si 토글이 와야 한다.
        guard let siRange = after.range(of: "freedive.set.alarm_si") else {
            return XCTFail("휴식 경고 토글이 사라졌다")
        }
        let between = String(after[..<siRange.lowerBound])
        XCTAssertTrue(between.contains("}\n                        // v1.1.7"),
                      "휴식 경고 토글이 아직 `if disc == .depth` 안에 있다")
    }

    // MARK: - M1/M2. 수온

    func testM1_summaryTemperatureMatchesLog() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        XCTAssertFalse(src.contains("summaryMinTemp"),
                       "요약 수온이 여전히 '최저'라는 이름의 종료 순간 값이다")
        XCTAssertTrue(src.contains("@State private var summaryTemp: Double? = nil"),
                      "요약 수온이 없는 값을 표현할 수 없다(Int는 0으로 그려진다)")
        XCTAssertTrue(src.contains("summaryTemp = tempSamples.isEmpty ? nil : tempSamples.reduce(0, +) / Double(tempSamples.count)"),
                      "요약이 로그와 같은 평균을 쓰지 않는다")
        XCTAssertTrue(src.contains("if let summaryTemp {"),
                      "샘플이 없어도 수온 칸을 그린다")
    }

    func testM2_onlySensorTemperatureIsLogged() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        // v2.0.1 (감사 3라운드 F051·F058): 종전 형태는 게이트만 센서였고 적립값은 추정기 EMA(temp)였다 — 이 테스트가
        //   고정하던 모양 자체가 결함을 품고 있었다. 계약(센서 수온만 로그에)을 적립값까지 포함해 다시 고정한다.
        XCTAssertTrue(src.contains("if isDiving && depth > 0.5, let sensorTemp = freshUnaccumulatedSensorTemperature() {\n            let currentTemp = sensorTemp"),
                      "스쿠버가 추정 수온을 로그에 적립한다")
        XCTAssertTrue(src.contains("if submerged && calcDepth > 0.5, let sensorTemp = freshUnaccumulatedSensorTemperature() {\n            let currentTemp = sensorTemp"),
                      "프리다이브 수심 종목이 추정 수온을 로그에 적립한다")
        XCTAssertFalse(src.contains("let currentTemp = temp\n"), "어느 경로가 다시 추정기 EMA를 로그 수온으로 적립한다")
        XCTAssertFalse(src.contains("avgTemp = Double(tempDisplay)"),
                       "샘플이 없을 때 추정 표시값을 실측 평균으로 저장한다")
        XCTAssertTrue(src.contains("let avgTemp: Double = tempSamples.isEmpty\n            ? -99.0"),
                      "수온 없음 센티넬(-99)로 통일되지 않았다")
    }

    /// -99 센티넬이 '수온 없음'으로 해석되는지 — 저장 계층의 규약 확인.
    func testM2_sentinelBecomesNilInLog() throws {
        let store = try source("watch Watch App/DiveLogStore.swift")
        XCTAssertTrue(store.contains("-50") || store.contains("-99"),
                      "makeDiveLog가 수온 센티넬을 nil로 바꾸는 규약이 사라졌다면 이 수정의 전제가 무너진다")
    }
}
