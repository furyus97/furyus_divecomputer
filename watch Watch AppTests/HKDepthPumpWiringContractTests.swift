//
//  HKDepthPumpWiringContractTests.swift
//  watch Watch AppTests
//
//  HKDepthPump·HKDepthReading이 옳아도 DiveSensorManager가 그것을 거치지 않으면 결함은 그대로 나간다.
//  시뮬레이터에는 HealthKit 수심 샘플도 CoreMotion 수심도 없으므로 배선은 소스를 읽어 고정한다.
//  모든 비교는 주석을 뺀 소스 위에서 한다(줄 전체 주석과 문자열 밖의 꼬리 주석).
//
//  고정하는 것:
//   [1] 쿼리 재실행(startDepthSensor)은 타이머를 만들지 않는다 — 만들면 재실행마다 판정 주기가 밀린다.
//   [2] 두 쿼리 핸들러는 지금 쿼리의 콜백만 처리한다 — 멈춘 쿼리의 늦은 콜백이 앵커를 되돌리지 않는다.
//   [3] 펌프는 워크아웃 상태를 보지 않는다.
//   [4] 워치독·펌프 타이머는 리더를 여는 모든 길에서 만들어진다.
//   [5] 워치독은 리더를 다시 실행하지 않고, 침묵을 'HealthKit이 필요해진 뒤'부터 잰다.
//   [6] 앵커 쿼리와 빌더는 같은 수락 경로로 들어온다. 빌더 경로는 정적 게이트 하나로 끈다.
//   [7] 펌프는 수면 자동 종료의 입력(출수 onset·물 밖 증거·신선도 시계)을 직접 건드리지 않는다.
//
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만).
//

import XCTest
@testable import watch_Watch_App

final class HKDepthPumpWiringContractTests: XCTestCase {

    // MARK: - 소스 도우미

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    private func sensor() throws -> String { try source("DiveSensorManager.swift") }

    // 주석을 빼고 공백을 하나로 접는다 — 줄마다 문자열 리터럴 밖의 첫 `//`부터 줄 끝까지 지운다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { stripLineComment(String($0)) }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func stripLineComment(_ line: String) -> String {
        var inString = false
        var escaped = false
        var previousWasSlash = false
        var index = line.startIndex
        while index < line.endIndex {
            let c = line[index]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                previousWasSlash = false
            } else if c == "\"" {
                inString = true
                previousWasSlash = false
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

    // 함수 본문(시그니처 뒤부터 4칸 들여쓴 닫는 중괄호 앞까지)을 주석 없이 접은 것.
    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature) — 옮겨졌다면 이 계약을 함께 옮겨라")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    private func count(_ needle: String, in hay: String) -> Int {
        hay.components(separatedBy: needle).count - 1
    }

    private func index(of needle: String, in hay: String, _ what: String) throws -> String.Index {
        try XCTUnwrap(hay.range(of: needle), "\(what)를 찾지 못했다: \(needle)").lowerBound
    }

    // MARK: - [1] 재실행은 타이머를 만들지 않는다

    func testRequeryingTheDepthQueryDoesNotRecreateAnyTimer() throws {
        let start = try body(of: "private func startDepthSensor() {", in: try sensor())
        for forbidden in ["startHKWatchdog()", "startHKDepthPump()", "ensureHKTimersStarted()", "Timer."] {
            XCTAssertFalse(start.contains(forbidden),
                           """
                           startDepthSensor가 \(forbidden)를 부른다. 리더 쿼리를 다시 실행할 때마다 타이머가 새로 서면 \
                           다음 발화가 한 주기 뒤로 밀린다 — 10 s 워치독이 20 s마다만 재실행하던 이유다.
                           """)
        }
        XCTAssertTrue(start.contains("if let existingQuery = depthQuery { healthStore.stop(existingQuery) depthQuery = nil }"),
                      "실행 중인 쿼리를 멈추지 않고 새 쿼리를 연다 — 쿼리가 쌓인다")
        XCTAssertTrue(start.contains("anchor: depthQueryAnchor,"), "저장한 앵커에서 이어받지 않는다 — 재실행마다 지난 샘플이 다시 온다")
        XCTAssertFalse(start.contains("depthQueryAnchor = nil"), "재실행이 앵커를 지운다")
        XCTAssertTrue(start.hasSuffix("healthStore.execute(query) depthQuery = query depthQueryInitialResultsPending = true"),
                      "새 쿼리를 실행하고 '첫 결과 대기'를 세우는 끝 문장이 바뀌었다 — 펌프가 방금 연 쿼리를 결과 전에 끊는다")
        // 시도 시각은 HealthKit 토글 가드 바로 뒤, 다른 조기 반환보다 앞에서 찍는다.
        let attempt = try index(of: "depthQueryAttemptedAt = Date()", in: start, "시도 시각")
        let available = try index(of: "guard HKHealthStore.isHealthDataAvailable() else { return }", in: start, "HealthKit 가용성 가드")
        XCTAssertLessThan(attempt, available,
                          "쿼리를 실행하지 못하고 돌아가는 길에서 시도 시각이 남지 않는다 — 펌프가 간격 없이 매 틱 다시 부른다")
        XCTAssertTrue(start.hasPrefix("guard WatchSettingsManager.shared.settings.enableHealthKit else {"),
                      "HealthKit을 끈 사용자의 수심 쿼리를 펌프가 다시 연다")
    }

    // MARK: - [2] 지금 쿼리의 콜백만 처리한다

    func testBothHandlersIgnoreCallbacksFromAStoppedQuery() throws {
        let start = try body(of: "private func startDepthSensor() {", in: try sensor())
        let guardLine = "guard query === self.depthQuery else { return }"
        XCTAssertEqual(count(guardLine, in: start), 2, "두 핸들러(첫 결과·갱신)에 쿼리 동일성 가드가 하나씩 있어야 한다")
        XCTAssertTrue(start.contains("guard let self = self else { return } \(guardLine) self.depthQueryInitialResultsPending = false self.hkPump.noteInitialResults(latency: Date().timeIntervalSince(self.depthQueryAttemptedAt)) if let errorMessage { self.handleDepthQueryError(errorMessage, phase: \"initial\") return } if let newAnchor = newAnchor { self.depthQueryAnchor = newAnchor } self.processDepthSamples(samples, via: .initial)"),
                      """
                      첫 결과 핸들러의 순서가 바뀌었다. 동일성 가드가 앵커 저장·샘플 처리보다 앞이어야 한다 — 멈춘 쿼리의 \
                      늦은 콜백을 받으면 앵커가 뒤로 돌아가 같은 샘플이 다시 배달되고, 펌프와 워치독이 그것을 '배달'로 센다.
                      """)
        XCTAssertTrue(start.contains("guard let self = self else { return } \(guardLine) if let errorMessage { self.handleDepthQueryError(errorMessage, phase: \"update\") return } if let newAnchor = newAnchor { self.depthQueryAnchor = newAnchor } self.processDepthSamples(samples, via: .update)"),
                      "갱신 핸들러의 순서가 바뀌었다 — 동일성 가드가 앵커 저장·샘플 처리보다 앞이어야 한다")
        let code = compact(try sensor())
        XCTAssertEqual(count("depthQueryAnchor = newAnchor", in: code), 2, "앵커를 저장하는 곳이 두 핸들러 밖에 생겼다")
        XCTAssertEqual(count("processDepthSamples(samples, via:", in: code), 2)
        // '첫 결과 대기'는 실행에서 서고 지금 쿼리의 첫 결과에서만 내려간다.
        XCTAssertEqual(count("depthQueryInitialResultsPending = true", in: code), 1)
        XCTAssertEqual(count("depthQueryAttemptedAt = Date()", in: code), 1, "쿼리 시도 시각을 startDepthSensor 밖에서 찍는다")
        XCTAssertEqual(count("depthQueryInitialResultsPending = false", in: code), 2, "선언과 첫 결과 핸들러 말고도 내리는 곳이 있다")
    }

    // MARK: - [3] 펌프는 워크아웃 상태를 보지 않는다

    func testThePumpIsNotGatedOnWorkoutState() throws {
        let src = try sensor()
        for signature in ["private func hkDepthPumpTick() {", "private func startHKDepthPump() {"] {
            let b = try body(of: signature, in: src)
            XCTAssertFalse(b.lowercased().contains("workout"),
                           """
                           \(signature) 본문이 워크아웃 상태를 읽는다. 수심 읽기는 워크아웃 시작의 성패에 달려 있으면 안 된다 — \
                           워크아웃이 실패한 다이브에서 권한 한계 아래의 수심을 당겨 올 수단이 사라진다.
                           """)
        }
        let pump = compact(try source("HKDepthPump.swift"))
        XCTAssertFalse(pump.lowercased().contains("workout"), "펌프 판정에 워크아웃 입력이 생겼다")
        let tick = try body(of: "private func hkDepthPumpTick() {", in: src)
        XCTAssertTrue(tick.contains("let input = HKDepthPump.Input( diveActive: isDiveActive, healthKitEnabled: WatchSettingsManager.shared.settings.enableHealthKit, debugMode: debugModeActive, cmReportsOutOfWater: cmReportsOutOfWater, cmRequiresFallback: cmSourceRequiresFallback || pumpForcedByTestHook, secondsSinceCMDepth: cmAge, latestCMDepth: latestCMDepth, secondsSinceLastDelivery: now.timeIntervalSince(lastNewHKMeasurementAt), secondsSinceLastRequery: now.timeIntervalSince(depthQueryAttemptedAt), consecutiveEmptyRequeries: hkPump.consecutiveEmpty, initialResultsPending: depthQueryInitialResultsPending, initialResultsWait: hkPump.resultsWait, depthCaptureWanted: isUsingRealSensors && hkDepthCaptureWanted(), readyArmedInWater: !isDiveActive && hkPumpReadyInWater()) guard HKDepthPump.shouldRequery(input) else { return } hkPump.noteRequery(at: now, replacingPendingQuery: depthQueryInitialResultsPending)"),
                      "펌프 틱의 입력 배선이 바뀌었다 — 표 테스트가 실제 배선을 증명하지 못한다")
        // 첫 결과를 받은 쿼리만 응답 시간을 남긴다 — 멈춘 쿼리의 늦은 콜백은 동일성 가드가 먼저 버린다.
        let start = try body(of: "private func startDepthSensor() {", in: src)
        XCTAssertTrue(start.contains("guard query === self.depthQuery else { return } self.depthQueryInitialResultsPending = false self.hkPump.noteInitialResults(latency: Date().timeIntervalSince(self.depthQueryAttemptedAt))"),
                      "첫 결과의 응답 시간을 펌프에 남기지 않는다 — 첫 결과가 10 s보다 늦으면 모든 쿼리가 결과 전에 끊긴다")
        // 이 세션이 수심을 기록하는가는 다이브 화면이 주입한다(기본은 '예' — 주입이 빠져도 펌프는 돈다).
        let code = compact(src)
        XCTAssertTrue(code.contains("var hkDepthCaptureWanted: @MainActor () -> Bool = { true }"))
        let main = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(main.contains("sensorManager.hkDepthCaptureWanted = { hkDepthCaptureWanted }"))
        XCTAssertTrue(main.contains("sensorManager.hkDepthCaptureWanted = { true }"), "화면이 사라질 때 주입을 걷지 않는다")
        XCTAssertTrue(main.contains("private var hkDepthCaptureWanted: Bool { effectiveDiveMode == .scuba || freediveDepthCaptureEnabled }"),
                      "스쿠버 또는 수심을 기록하는 프리다이브 세션이 아닌데 펌프가 돈다, 또는 그 반대")
        // 시험 훅(펌프 강제)은 DEBUG에서만 needsHK 입력에 더해진다 — 출시 빌드에서는 상수 false다(DepthTestHooksTests).
        XCTAssertTrue(tick.contains("#if DEBUG let pumpForcedByTestHook = DepthTestHooks.shared.forcePump #else let pumpForcedByTestHook = false #endif let input = HKDepthPump.Input("),
                      "펌프 강제 훅이 DEBUG 밖으로 나왔거나 출시 빌드의 값이 false가 아니다")
        XCTAssertTrue(tick.contains("let cmAge = now.timeIntervalSince(lastCMDepthTime)"))
        XCTAssertTrue(tick.hasSuffix("startDepthSensor()"), "판정이 재실행인데 쿼리를 다시 실행하지 않는다")
        XCTAssertEqual(count("startDepthSensor()", in: tick), 1)
        let timer = try body(of: "private func startHKDepthPump() {", in: src)
        XCTAssertTrue(timer.contains("Timer.scheduledTimer(withTimeInterval: HKDepthPump.tickInterval, repeats: true)"),
                      "펌프 타이머의 주기가 정책 상수가 아니다")
        XCTAssertTrue(timer.contains("self?.hkDepthPumpTick()"))
    }

    // 펌프의 '배달'은 새 측정뿐이다. 같은 측정이 다시 와도(빌더의 반복, 중복 배달) 스트림이 흐르는 것이 아니다 —
    // 그것을 배달로 세면 펌프가 쉬고, 앵커 쿼리가 가져올 새 값이 오지 않는다.
    func testOnlyANewMeasurementCountsAsADeliveryForThePump() throws {
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: try sensor())
        XCTAssertTrue(ingest.contains("let isNewMeasurement = latest.measuredAt > latestHKMeasurementTime if latest.measuredAt >= latestHKMeasurementTime { latestHKDepth = latestDepth latestHKMeasurementTime = latest.measuredAt } lastHKSampleDeliveredAt = now"),
                      "'새 측정인가'를 이전 측정 시각을 덮어쓴 뒤에 묻는다 — 항상 거짓이 된다. 또는 가장 최근 HK 측정이 뒤로 돌아간다")
        XCTAssertTrue(ingest.contains("if isNewMeasurement { lastNewHKMeasurementAt = now hkPump.noteDelivery() }"))
        let code = compact(try sensor())
        XCTAssertEqual(count("hkPump.noteDelivery()", in: code), 1, "새 측정이 아닌 것을 펌프의 배달로 세는 곳이 생겼다")
        XCTAssertEqual(count("lastNewHKMeasurementAt = now", in: code), 1)
        XCTAssertEqual(count("hkPump.noteRequery(at:", in: code), 1, "펌프 틱 밖에서 재실행을 센다")
    }

    // MARK: - [4] 타이머는 리더를 여는 모든 길에서 만들어진다

    func testWatchdogAndPumpTimersAreCreatedOnEveryReaderPath() throws {
        let src = try sensor()
        let code = compact(src)
        let ensureTimers = try body(of: "private func ensureHKTimersStarted() {", in: src)
        XCTAssertEqual(ensureTimers, "if hkWatchdogTimer == nil { startHKWatchdog() } if hkDepthPumpTimer == nil { startHKDepthPump() }",
                       "타이머는 없을 때만, 둘 다 만든다")
        // 만드는 곳은 그 한 곳뿐이다(선언 1 + 호출 1).
        XCTAssertEqual(count("startHKWatchdog()", in: code), 2, "워치독 타이머를 만드는 호출이 ensureHKTimersStarted 밖에 있다")
        XCTAssertEqual(count("startHKDepthPump()", in: code), 2, "펌프 타이머를 만드는 호출이 ensureHKTimersStarted 밖에 있다")

        // 모니터링 시작.
        let real = try body(of: "private func startRealSensors() {", in: src)
        XCTAssertTrue(real.hasSuffix("startDepthSensor() startHeartRateSensor() startWaterTemperatureSensor() ensureHKTimersStarted()"),
                      "센서 시작이 타이머를 만들지 않는다 — startDepthSensor는 더 이상 워치독을 만들지 않는다")
        // 다이브 시작·HealthKit 토글 ON.
        let readers = try body(of: "private func ensureHealthKitReadersStarted() {", in: src)
        XCTAssertTrue(readers.contains("if depthQuery == nil { startDepthSensor() }"))
        XCTAssertTrue(readers.hasSuffix("ensureHKTimersStarted()"), "리더 복구가 타이머를 만들지 않는다")
        let startDive = try body(of: "func startDiveWorkout(completion: ((Bool) -> Void)? = nil) {", in: src)
        let ensureAt = try index(of: "ensureHealthKitReadersStarted()", in: startDive, "다이브 시작의 리더 보장")
        let activeJoin = try index(of: "if isWorkoutActive {", in: startDive, "활성 합류 분기")
        XCTAssertLessThan(ensureAt, activeJoin, "리더·타이머 보장이 워크아웃 분기 뒤에 있다 — 워크아웃 상태에 따라 리더가 서지 않는 길이 생긴다")
        let toggle = try body(of: "func applyHealthKitEnabled(_ enabled: Bool) {", in: src)
        XCTAssertTrue(toggle.contains("self.ensureHealthKitReadersStarted()"), "HealthKit 토글 ON이 리더·타이머를 복구하지 않는다")
        XCTAssertTrue(toggle.contains("stopHKWatchdog() stopHKDepthPump()"), "HealthKit 토글 OFF가 펌프를 멈추지 않는다 — 꺼진 뒤에도 쿼리 재실행을 시도한다")
        // H10 재무장(OS가 세션을 회수) 두 경로.
        for signature in ["fileprivate func handleWorkoutSessionStateChange(", "fileprivate func handleWorkoutSessionFailure("] {
            let h10 = try body(of: signature, in: src)
            XCTAssertTrue(h10.hasSuffix("self.workoutReArmCount += 1 self.beginWorkoutStartup() self.ensureHealthKitReadersStarted() }"),
                          "\(signature): 재무장이 리더·워치독·펌프를 함께 살리지 않는다")
        }
        // 정지와 해제.
        let stop = try body(of: "func stopMonitoring() {", in: src)
        XCTAssertTrue(stop.contains("stopHKWatchdog() stopHKDepthPump()"))
        let deinitAt = try XCTUnwrap(src.range(of: "    deinit {"))
        XCTAssertTrue(String(src[deinitAt.lowerBound...].prefix(1400)).contains("hkDepthPumpTimer?.invalidate()"),
                      "deinit이 펌프 타이머를 해제하지 않는다 — RunLoop가 self를 붙잡고 계속 발화한다")
    }

    // MARK: - [5] 워치독

    func testTheWatchdogLeavesTheReaderAloneAndLatchesWhenHealthKitBecamePrimary() throws {
        let src = try sensor()
        let watchdog = try body(of: "private func startHKWatchdog() {", in: src)
        for forbidden in ["startDepthSensor()", "healthStore.stop(", "healthStore.execute(", "depthQuery"] {
            XCTAssertFalse(watchdog.contains(forbidden), "워치독이 리더 쿼리를 건드린다(\(forbidden)) — 펌프와 서로의 쿼리를 끊는다")
        }
        XCTAssertTrue(watchdog.contains("self.refreshHKNeededSince(now: now) let silenceFrom = WorkoutWriterWatchdog.silenceReference("),
                      "침묵 기준을 계산하기 전에 'HealthKit이 주 소스가 된 시각'을 갱신하지 않는다")
        XCTAssertTrue(watchdog.contains("self.isWorkoutActive = false self.lastWriterReArmAt = now"),
                      "재무장 시각을 남기지 않는다 — 다음 발화가 곧바로 또 재무장한다")
        let latch = try body(of: "private func refreshHKNeededSince(now: Date) {", in: src)
        XCTAssertEqual(latch, "if isDiveActive, hkIsPrimaryDepthSource { if hkNeededSince == nil { hkNeededSince = now } } else { hkNeededSince = nil }",
                       """
                       'HealthKit이 필요해진 시각'의 래치가 바뀌었다. 주 소스가 아닐 때 nil로 돌아가야 한다 — 수면 휴식이나 \
                       얕은 물에서의 조용함이 침묵으로 쌓이면 멀쩡한 워크아웃을 끊는다.
                       """)
        let code = compact(src)
        XCTAssertEqual(count("workoutActivatedAt = Date()", in: code), 3,
                       "워크아웃이 활성이 되는 세 자리(원장 .activate · 회수 채택 · 수집 없이 유지한 세션)가 시각을 남기지 않는다")
        let setActive = try XCTUnwrap(src.range(of: "func setDiveActive(_ active: Bool) {"))
        let elseBranch = try XCTUnwrap(src.range(of: "} else {", range: setActive.upperBound..<src.endIndex))
        XCTAssertTrue(compact(String(src[setActive.upperBound..<elseBranch.lowerBound])).contains("hkPump.reset() hkNeededSince = nil"),
                      "새 다이브가 지난 다이브의 물러선 펌프 간격·필요 시각을 물려받는다")
        // 펌프 틱도 같은 래치를 갱신한다(워치독은 10 s마다만 돈다).
        XCTAssertTrue(try body(of: "private func hkDepthPumpTick() {", in: src).hasPrefix("let now = Date() refreshHKNeededSince(now: now)"))
    }

    // MARK: - [6] 수락 경로는 하나다

    func testAnchoredQueryAndBuilderShareOneAcceptancePath() throws {
        let src = try sensor()
        let code = compact(src)
        let process = try body(of: "private func processDepthSamples(_ samples: [HKSample]?, via: HKDepthReading.Via) {", in: src)
        XCTAssertEqual(process, "guard let quantitySamples = samples as? [HKQuantitySample], !quantitySamples.isEmpty else { return } ingestHKDepth(quantitySamples.compactMap { HKDepthReading.read($0) }, via: via)",
                       "앵커 쿼리의 샘플이 읽기(HKDepthReading)를 거쳐 공통 수락 경로로 가지 않는다")
        XCTAssertEqual(count("ingestHKDepth(", in: code), 3, "수락 경로의 선언 1 + 호출 2(앵커 쿼리·빌더)가 아니다")
        XCTAssertEqual(count("recordAcceptedDepthSample(", in: code), 3,
                       "수심 수락 지점이 늘었다(선언 1 + CoreMotion 1 + HealthKit 1) — 펌프·빌더는 새 수락 지점을 만들지 않는다")

        // 수락 경로의 순서: 20 s 나이 가드 → CM 우선 keep-alive → '더 새로운가' → 수락.
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: src)
        let age = try index(of: "guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }", in: ingest, "나이 가드")
        let keepAlive = try index(of: "if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {", in: ingest, "CM 우선 keep-alive")
        let newer = try index(of: "guard latest.measuredAt > latestAcceptedDepthSampleTime else {", in: ingest, "'더 새로운가' 가드")
        let accept = try index(of: "acceptHKDepth(latestDepth, measuredAt: latest.measuredAt, now: now)", in: ingest, "수락")
        XCTAssertLessThan(age, keepAlive)
        XCTAssertLessThan(keepAlive, newer)
        XCTAssertLessThan(newer, accept)
        XCTAssertFalse(ingest.contains("via =="), "수락 규칙이 들어온 길을 가린다 — 길마다 규칙이 달라지면 빌더 값이 앵커 쿼리의 더 새로운 측정을 되돌릴 수 있다")
        XCTAssertFalse(ingest.contains("switch via"))

        // 화면 수심은 최신 측정, 이력은 구간 최대.
        XCTAssertTrue(ingest.contains("guard let latest = readings.max(by: { $0.measuredAt < $1.measuredAt }) else { return } let latestDepth = latest.depth"))
        XCTAssertTrue(ingest.contains("hkDepthHistory.append((start: reading.intervalStart, end: reading.measuredAt, depth: reading.maxDepth, latest: reading.depth))"),
                      "갭 보상 이력에 구간 최대가 아닌 값을 남기거나, 구간 시작·최신 값을 남기지 않는다")
        XCTAssertTrue(ingest.contains("pendingHistoricalMaxDepth = max(pendingHistoricalMaxDepth, reading.maxDepth)"))

        // 빌더 경로.
        XCTAssertTrue(code.contains("static let builderDepthSourceEnabled = true"), "빌더 수심원의 정적 게이트가 없거나 꺼져 있다")
        let builder = try body(of: "fileprivate func handleWorkoutBuilderCollected(", in: src)
        XCTAssertTrue(builder.contains("if Self.builderDepthSourceEnabled, let depthType = HKObjectType.quantityType(forIdentifier: .underwaterDepth), collectedTypes.contains(depthType), let statistics = builder.statistics(for: depthType) { reading = HKDepthReading.builderReading( mostRecentMeters: statistics.mostRecentQuantity()?.doubleValue(for: HKUnit.meter()), intervalEnd: statistics.mostRecentQuantityDateInterval()?.end) }"),
                      "빌더 통계의 최신 값·측정 시각을 게이트 뒤에서 읽지 않는다")
        XCTAssertTrue(builder.contains("guard let reading else { return } self.ingestHKDepth([reading], via: .builder)"))
        XCTAssertTrue(code.contains("func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) { owner?.handleWorkoutBuilderCollected(collectedTypes, from: workoutBuilder) }"),
                      "빌더의 수집 통지가 센서 매니저로 전달되지 않는다")
    }

    // 수집 목록은 기록만 한다. 명시적으로 켜면 권한 요구가 달라져 수집 시작이 새로 실패할 수 있다.
    func testCollectionTypesAreLoggedNotChanged() throws {
        let src = try sensor()
        let start = try body(of: "private func startWorkoutSession(generation: Int, attempt: Int) {", in: src)
        XCTAssertTrue(start.contains("builder.dataSource = dataSource if attempt == 1 { logWorkoutDiagnostic(\"data_source\", [(\"types\", Self.collectedTypeNames(dataSource.typesToCollect))]) }"),
                      "기본 수집 목록을 한 번 기록하지 않는다")
        let files = try FileManager.default.contentsOfDirectory(atPath: watchDir().path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(files.count, 50, "워치 소스를 찾지 못했다")
        for name in files {
            XCTAssertFalse(compact(try source(name)).contains("enableCollection("), "\(name)가 수집 타입을 명시적으로 켠다")
        }
    }

    // MARK: - 진단 행

    func testDiagnosticRowsCarryTheDeliveryPath() throws {
        let src = try sensor()
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: src)
        for field in ["(\"via\", via.rawValue)", "(\"n\", \"\\(readings.count)\")", "(\"count\", \"\\(latest.count)\")",
                      "(\"lag\", String(format: \"%.2f\", now.timeIntervalSince(latest.measuredAt)))",
                      "(\"src\", WatchDepthDiagnostics.sanitizedSource(latest.source) ?? \"-\")", "(\"mostRecent\", latest.mostRecent.map { String(format: \"%.3f\", $0) } ?? \"-\")"] {
            XCTAssertTrue(ingest.contains(field), "hk_sample 행에 \(field) 칸이 없다 — 어느 길로 얼마나 늦게 누가 쓴 샘플이 왔는지 CSV로 읽을 수 없다")
        }
        let tick = try body(of: "private func hkDepthPumpTick() {", in: src)
        XCTAssertTrue(tick.contains("DiveDebugLogger.shared.event(\"hk_pump\", ["), "재실행마다 hk_pump 행을 남기지 않는다")
        let requery = try index(of: "hkPump.noteRequery(at: now, replacingPendingQuery: depthQueryInitialResultsPending)", in: tick, "재실행 기록")
        let row = try index(of: "DiveDebugLogger.shared.event(\"hk_pump\", [", in: tick, "hk_pump 행")
        XCTAssertLessThan(requery, row, "재실행하지 않은 틱에도 행을 남긴다 — 초당 한 줄이 그냥 늘어난다")
        XCTAssertFalse(DiveDebugLogger.flushesImmediately("hk_pump"),
                       "hk_pump를 줄마다 fsync한다 — 2 s마다 오는 스트림 행이다")
    }

    // MARK: - [7] 수면 자동 종료의 입력

    // 펌프가 하는 일은 쿼리를 다시 실행하는 것뿐이다. 수심·신선도 시계·출수 onset·물 밖 증거는 수락 경로만 바꾼다 —
    // 그 경로의 규칙(20 s 나이 가드, CM 우선, 더 새로운 측정만)은 펌프가 있든 없든 같다.
    func testThePumpTouchesNoSurfaceEndInput() throws {
        let src = try sensor()
        let writes = ["rawDepth =", "exitOnsetAt", "depthAtExitOnset", "recordAcceptedDepthSample", "lastDepthUpdateTime",
                      "lastDepthUpdateMonotonic", "outOfWaterCredit", "lastCMNotSubmergedAt", "lastSubmersionEventWasExit",
                      "submersionBeganThisDive", "depthSampleReceivedThisDive", "setDepthAvailability", "depthAvailability =",
                      "scubaSurfaceExitTrackingEnabled", "lastCMDepthTime ="]
        for signature in ["private func hkDepthPumpTick() {", "private func startHKDepthPump() {", "private func startDepthSensor() {",
                          "private func refreshHKNeededSince(now: Date) {", "private func ensureHKTimersStarted() {"] {
            let b = try body(of: signature, in: src)
            for token in writes {
                XCTAssertFalse(b.contains(token), "\(signature)가 \(token)을 건드린다 — 스쿠버 수면 자동 종료의 입력이다")
            }
        }
        // 물 밖(능동 보고 + 수면대 수심)에서는 쉰다 — 판정의 관문 순서로 고정한다.
        let pump = compact(try source("HKDepthPump.swift"))
        let out = try index(of: "guard !i.cmReportsOutOfWater else { return .skip(.outOfWater) }", in: pump, "물 밖 관문")
        let need = try index(of: "guard needsHK(", in: pump, "필요 판정")
        XCTAssertLessThan(out, need)
        XCTAssertEqual(DiveThresholds.hkDepthMaxSampleAge, 20, "나이 가드를 넓히면 수면에서 늦게 온 깊은 샘플이 출수 onset을 닫는다")
        XCTAssertLessThanOrEqual(HKDepthPump.backoffInterval, DiveThresholds.hkDepthMaxSampleAge)
    }
}
