//
//  OxygenExposureWiringTests.swift
//  watch Watch AppTests
//
//  v2.2 (lane B) — 산소 노출이 다이브 수명 주기에 **실제로** 배선됐는지의 소스 계약.
//
//  tick1s·finalize·persist는 8,000줄짜리 SwiftUI 뷰의 private 메서드라 테스트가 부를 수 없다(TickOrderContractTests와 같은 사정).
//  그래서 주석을 걷어 낸 소스로 배선을 고정한다. 순수 판정은 OxygenExposureTrackingTests, 알람은 CnsAlarmTests가 맡는다.
//  한계: 텍스트 검사다 — 함수 밖에서 값을 덮어쓰는 변경은 잡지 못한다.
//

import XCTest
@testable import watch_Watch_App

final class OxygenExposureWiringTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    /// 주석 줄을 버리고 공백을 한 칸으로 접는다(다른 계약 테스트와 같은 관용 — 주석이 인용한 코드에 속지 않게).
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                // 줄 끝 주석 제거(문자열 리터럴 안의 // 는 이 파일들의 대상 코드에 없다)
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 두 번째 ppO₂ 산식 금지

    func testThereIsOnePpO2FormulaAndTheExposureUsesTheAlarmsValue() throws {
        let core = compact(try source("watch Watch App/DiveCoreEngine.swift"))
        let tick = try slice(core, from: "func tick(input: CoreEngineInput) -> CoreEngineOutput {", to: "func applyDecoResult(")
        XCTAssertTrue(tick.contains("let livePPO2 = DecoEngine.computePPO2(depth: max(input.depth, input.bypassSnapDepth), fO2: currentFO2)"),
                      "알람 ppO₂의 원천이 바뀌었다")
        XCTAssertTrue(tick.contains("let exposurePPO2 = input.oxygenExposureFloorDepth > 0 ? max(livePPO2, DecoEngine.computePPO2(depth: input.oxygenExposureFloorDepth, fO2: currentFO2)) : livePPO2"),
                      "산소 노출이 알람 ppO₂(livePPO2)를 쓰지 않는다 — 두 번째 ppO₂가 생겼다")
        XCTAssertTrue(tick.contains("let oxygenExposure = input.oxygenExposure?.advanced(ppO2: exposurePPO2, seconds: input.oxygenExposureSeconds)"))
        XCTAssertTrue(tick.contains("cnsPercent: oxygenExposure?.cnsPercent ?? 0"), "적산 CNS가 알람 입력으로 가지 않는다")
        XCTAssertTrue(tick.contains("oxygenExposure: oxygenExposure"), "출력이 적산값을 돌려주지 않는다 — 왕복이 끊긴다")
        XCTAssertTrue(tick.contains("let currentFO2 = Self.alarmFO2(tankO2Percent: input.tankO2Percent)"))
        XCTAssertEqual(tick.components(separatedBy: "computePPO2(").count - 1, 2,
                       "코어 틱의 ppO₂ 계산은 알람 하나 + 갭 하한 하나(같은 함수)뿐이어야 한다")

        // 산소 노출 파일들에는 ppO₂ 산식이 없다(ppO₂는 입력으로만 받는다).
        for rel in ["watch Watch App/OxygenToxicity.swift", "watch Watch App/OxygenExposureTracking.swift"] {
            let s = compact(try source(rel))
            XCTAssertFalse(s.contains("/ 10.0") || s.contains("/ 10)") || s.contains("computePPO2"),
                           "\(rel)에 수심→ppO₂ 계산이 있다 — ppO₂는 알람과 같은 원천에서만 와야 한다")
        }
    }

    // MARK: - 수명 주기

    func testDiveStartInheritsTheResidualAfterThePreviousFinalizeFlush() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let start = try slice(s, from: "private func performDiveStartInitialization() {", to: "private func ")
        let flush = try XCTUnwrap(start.range(of: "vm.pendingScubaFinalize?()"), "직전 다이브 flush가 없다")
        let seed = try XCTUnwrap(start.range(of: "vm.oxygenLedger = DiveSessionStore.oxygenExposureLedger vm.oxygenExposure = vm.oxygenLedger.startingDive(at: Date()) vm.lastO2ExposureDiveSeconds = 0"),
                                 "다이브 시작이 (원본에서 다시 읽은) 장부의 잔류에서 산소 노출을 시작하지 않는다")
        XCTAssertLessThan(flush.lowerBound, seed.lowerBound,
                          "flush 앞에서 시작하면 직전 다이브의 종료 CNS가 장부에 들어가기 전의 잔류를 이어받는다")
    }

    func testResumeSeedsFromTheSnapshotOrTheLedger() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let resume = try slice(s, from: "sc.onDiveResume = { [self] elapsedSeconds in", to: "sc.onDiveEnd = {")
        XCTAssertTrue(resume.contains("vm.oxygenLedger = DiveSessionStore.oxygenExposureLedger let o2Seed = OxygenExposureResume.seed(snapshot: DiveSessionStore.scubaLogAccumulators, recoveredDiveStartEpoch: diveStart?.timeIntervalSince1970, seededDiveSeconds: diveSeconds, ledger: vm.oxygenLedger, now: Date())"),
                      "수중 재개가 산소 노출 시드를 계산하지 않는다")
        XCTAssertTrue(resume.contains("vm.oxygenExposure = o2Seed.state vm.lastO2ExposureDiveSeconds = o2Seed.integratedDiveSeconds"))
        let seeded = try XCTUnwrap(resume.range(of: "diveSeconds = max(0, elapsedSeconds - gapSeconds)"))
        let o2 = try XCTUnwrap(resume.range(of: "OxygenExposureResume.seed("))
        XCTAssertLessThan(seeded.lowerBound, o2.lowerBound, "재개 diveSeconds 시드보다 먼저 계산하면 워터마크 클램프가 틀린다")
    }

    func testFinalizeRecordsTheLedgerBeforeTheLogIsSavedAndSent() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let fin = try slice(s, from: "private func finalizeScubaDiveEnd(logMessage: String) {", to: "private func cancelEndDive()")
        let rec = try XCTUnwrap(fin.range(of: "recordOxygenExposureAtDiveEnd(endTime: Date())"), "종료가 장부에 기록되지 않는다")
        let save = try XCTUnwrap(fin.range(of: "saveDiveLogLocally()"))
        let send = try XCTUnwrap(fin.range(of: "sendDiveLogToiPhone()"))
        XCTAssertLessThan(rec.lowerBound, save.lowerBound)
        XCTAssertLessThan(save.lowerBound, send.lowerBound)

        let helper = try slice(s, from: "private func recordOxygenExposureAtDiveEnd(endTime: Date) {", to: "private func saveDiveLogLocally()")
        XCTAssertTrue(helper.contains("vm.oxygenLedger.recordingDiveEnd(at: endTime, state: exposure)"))
        XCTAssertTrue(helper.contains("vm.oxygenLedger.recordingUnknownDive(start: endTime.addingTimeInterval(-Double(diveSeconds)), end: endTime)"),
                      "추적하지 못한 다이브가 장부를 건드리지 않거나 크레딧을 준다")
        XCTAssertTrue(helper.contains("vm.oxygenLedger = next DiveSessionStore.oxygenExposureLedger = next"),
                      "장부가 영속되지 않는다 — 재실행하면 잔류 CNS가 사라진다")
    }

    func testLogRecordAndPayloadCarryTheEndOfDiveValues() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let save = try slice(s, from: "private func saveDiveLogLocally() {", to: "captureExitAndFinalizeRouteAsync(forRecordID: savedRecordID)")
        // v2.2 (cns 레인) — **의도적으로 바꾼 고정값**: 종료 CNS는 잔류를 알 때만(loggableEndCNSPercent — 모르면 nil, 허위 정확도 금지),
        //   모델 범위 초과 표시가 함께 실린다.
        // 통합 w1 — **의도적으로 바꾼 고정값**: 시간대 레인이 같은 호출에 기본값 없는 마지막 인자 timeZone을 더했다
        //   (DiveTimeZoneWatchModelTests가 'timeZone: DiveTimeZoneStamp ) -> UUID {'로 고정). 세 산소 값은 그대로 실리고,
        //   닫는 괄호 앞에는 이제 timeZone이 온다.
        XCTAssertTrue(save.contains("cnsPercent: vm.oxygenExposure?.loggableEndCNSPercent, otu: vm.oxygenExposure?.otu, o2ModelRangeExceeded: vm.oxygenExposure?.exceededModelRange, timeZone: scubaLogTimeZone(diveStart: startTime) )"),
                      "SwiftData 레코드에 종료 CNS·OTU·모델 범위 초과가 실리지 않거나, 모르는 잔류를 포함한 CNS를 적는다")
        let send = try slice(s, from: "private func sendDiveLogToiPhone() {", to: "connectivity.sendDiveLog(diveLog)")
        XCTAssertTrue(send.contains("diveLog.cnsPercent = vm.oxygenExposure?.loggableEndCNSPercent diveLog.otu = vm.oxygenExposure?.otu diveLog.o2ModelRangeExceeded = vm.oxygenExposure?.exceededModelRange"),
                      "아이폰 페이로드에 종료 CNS·OTU·모델 범위 초과가 실리지 않는다")

        let store = compact(try source("watch Watch App/DiveLogStore.swift"))
        XCTAssertTrue(store.contains("cnsPercent: pending.cnsPercent, otu: pending.otu"), "재시도 저장 경로가 값을 버린다")
        XCTAssertTrue(store.contains("log.cnsPercent = record.cnsPercent log.otu = record.otu"),
                      "폴백 재전송(makeDiveLog)이 값을 버린다 — 오프라인 다이브의 아이폰 로그가 '계산값'으로만 남는다")
        XCTAssertTrue(store.contains("endBar: endBar, cnsPercent: cnsPercent, otu: otu, o2ModelRangeExceeded: o2ModelRangeExceeded )"), "saveDiveLog가 대기 항목에 값을 싣지 않는다")
        XCTAssertTrue(store.contains("o2ModelRangeExceeded: pending.o2ModelRangeExceeded"), "재시도 저장 경로가 모델 범위 초과를 버린다")
        XCTAssertTrue(store.contains("log.o2ModelRangeExceeded = record.o2ModelRangeExceeded"), "폴백 재전송이 모델 범위 초과를 버린다")
    }

    func testSnapshotPersistAdoptAndHoldCompensation() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let persist = try slice(s, from: "private func persistDiveState() {", to: "private func hydrateTissuesAtSurface()")
        XCTAssertTrue(persist.contains("o2StartCNSPercent: vm.oxygenExposure?.startCNSPercent, o2CNSPercent: vm.oxygenExposure?.cnsPercent, o2OTU: vm.oxygenExposure?.otu, o2IntegratedSeconds: vm.oxygenExposure == nil ? nil : vm.lastO2ExposureDiveSeconds"),
                      "10 s 스냅샷에 산소 노출이 없다 — 수중 재부팅 뒤 CNS가 사라진다")

        let adopt = try slice(s, from: "private func adoptPersistedLogAccumulatorsForRecoveredDive() {", to: "private var liveGasEstimate")
        XCTAssertTrue(adopt.contains("if vm.oxygenExposure == nil, let cns = snap.o2CNSPercent, let otu = snap.o2OTU {"),
                      "복구 finalize가 스냅샷의 산소 노출을 되살리지 않는다")

        let hold = try slice(s, from: "private func finalizeSensorLostHold() {", to: "guard holdSeconds > 0, holdDepth > DiveThresholds.surfaceConfirmDepth else {")
        XCTAssertTrue(hold.contains("if holdSeconds > 0, let exposure = vm.oxygenExposure { let holdPPO2 = DecoEngine.computePPO2(depth: holdDepth, fO2: DiveCoreEngine.alarmFO2(tankO2Percent: loadTankConfig().oxygenPercent)) vm.oxygenExposure = exposure.advanced(ppO2: holdPPO2, seconds: Double(holdSeconds)) }"),
                      "센서 상실 hold 구간의 산소 노출을 질소 보상과 같은 창·같은 ppO₂ 함수로 적산하지 않는다")
        let clear = try XCTUnwrap(hold.range(of: "sessionController.clearSensorLostHold()"))
        let o2 = try XCTUnwrap(hold.range(of: "exposure.advanced(ppO2: holdPPO2"))
        XCTAssertLessThan(clear.lowerBound, o2.lowerBound, "holdSeconds 계산(해제 직전)보다 먼저면 창이 정해지지 않았다")
    }

    // MARK: - 표시

    func testBothScubaScreensReceiveTheValuesAndTheGasPageDrawsThem() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(s.components(separatedBy: "oxygenCNSPercent: oxygenCNSForDisplay,").count - 1, 2,
                       "라이브·AOD 두 호출부가 모두 CNS를 넘겨야 한다")
        XCTAssertEqual(s.components(separatedBy: "oxygenOTU24h: oxygenOTU24hForDisplay,").count - 1, 2)
        let cns = try slice(s, from: "private var oxygenCNSForDisplay: Double? {", to: "private var oxygenOTU24hForDisplay")
        XCTAssertTrue(cns.contains("if isDiving || isDiveEnding { return vm.oxygenExposure?.cnsPercent }"))
        XCTAssertTrue(cns.contains("return DiveSessionStore.oxygenExposureLedger.residualCNS(at: Date())"),
                      "수면 표시가 저장소의 장부를 읽지 않는다 — 원격 초기화·프리다이브 진입 finalize 뒤에도 옛 잔류를 그린다")
        let otu = try slice(s, from: "private var oxygenOTU24hForDisplay: Double? {", to: "private var liveGasEstimate")
        XCTAssertTrue(otu.contains("return DiveSessionStore.oxygenExposureLedger.dailyOTU(at: now)"))

        // v2.2 (lane B 리뷰): hold·수중 재부팅 복구 대기(isDiving == false)는 비-다이브 분기로 떨어져 장부의 다이브 전 잔류를
        //   수면 속도로 배출한 값을 그렸다 — 같은 화면이 다른 수심 파생값은 전부 '--'로 거부하는 상태에서. 두 값 모두 첫 줄에서 nil.
        for (name, body) in [("CNS", cns), ("OTU", otu)] {
            let gate = try XCTUnwrap(body.range(of: "if depthReadingsUnavailable { return nil }"),
                                     "\(name): hold·복구 대기에서 '--'가 아니다")
            let live = try XCTUnwrap(body.range(of: "if isDiving || isDiveEnding"))
            XCTAssertLessThan(gate.lowerBound, live.lowerBound, "\(name): 게이트가 분기보다 뒤면 비-다이브 분기가 먼저 값을 돌려준다")
        }
        XCTAssertTrue(s.contains("private var depthReadingsUnavailable: Bool { sessionController.sensorLostHoldActive || (sessionController.pendingUnderwaterRecovery && !isDiving) }"),
                      "게이트가 쓰는 술어가 바뀌었다 — hold·복구 대기를 그대로 덮는지 다시 확인하라")

        let page = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        // v2.2 (cns 레인) — **의도적으로 바꾼 고정값**: 두 값 모두 '아는가'를 함께 넘긴다(모르면 '—').
        XCTAssertTrue(page.contains("value: OxygenExposureDisplay.valueText(oxygenCNSPercent, known: oxygenCNSKnown)"))
        XCTAssertTrue(page.contains("value: OxygenExposureDisplay.valueText(oxygenOTU24h, known: oxygenOTU24hKnown)"))
        let cell = try slice(page, from: "fileprivate func v5O2Cell(", to: "fileprivate func v5RefHLine(")
        XCTAssertFalse(cell.contains("minimumScaleFactor"), "좁은 칸에서 축소를 허용하면 곧 말줄임을 허용하는 것이다 — 폭은 테스트가 보장한다")
        XCTAssertEqual(cell.components(separatedBy: ".lineLimit(1)").count - 1, 3, "라벨·단위·값 모두 한 줄")
        let colour = try slice(page, from: "var v5CnsValueColor: Color {", to: "fileprivate func v5O2Cell(")
        XCTAssertTrue(colour.contains("switch OxygenExposureDisplay.cnsLevel(oxygenCNSPercent)"),
                      "CNS 색이 상태 술어(알람 임계) 뒤에 있지 않다")
    }

    /// 크래시로 남은 스쿠버 세션을 로그 없이 정리하는 프리다이브 진입 경로도 산소 장부에 그 다이브를 남긴다 — 세션 정리 전에.
    func testFreediveEntryFinalizeRecordsTheCrashedDiveInTheLedger() throws {
        let s = compact(try source("watch Watch App/DiveSessionController.swift"))
        let branch = try slice(s, from: "if enteringFreedive, savedState == \"diving\" || savedState == \"surfacing\" {", to: "return }")
        let write = try XCTUnwrap(branch.range(of: "DiveSessionStore.oxygenExposureLedger = OxygenExposureUnfinalizedDive.ledger( DiveSessionStore.oxygenExposureLedger, snapshot: DiveSessionStore.scubaLogAccumulators, savedDiveStartEpoch: savedStartTime, now: Date())"),
                                  "프리다이브 진입 finalize가 산소 장부를 건드리지 않는다 — 크래시한 다이브의 CNS가 사라지고 이전 잔류가 배출 크레딧을 받는다")
        let clean = try XCTUnwrap(branch.range(of: "cleanSessionPersistence()"))
        XCTAssertLessThan(write.lowerBound, clean.lowerBound, "세션 정리 뒤면 시작 시각(savedStartTime)과 짝지을 근거가 사라진 뒤다")

        // stale(12 h 초과) 분기는 쓰지 않는다 — 그 다이브를 '지금' 기록하면 이미 배출됐을 CNS·24 h 밖 OTU를 되살린다.
        let stale = try slice(s, from: "if isStale {", to: "if enteringFreedive,")
        XCTAssertFalse(stale.contains("oxygenExposureLedger"))
    }

    func testTheChipMapsTheCnsTypeToItsCode() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(s.contains("case .cns: return (AlarmCauseChipPolicy.cnsIcon, AlarmCauseChipPolicy.cnsCode)"))
    }
}
