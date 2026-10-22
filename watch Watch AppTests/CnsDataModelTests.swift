//
//  CnsDataModelTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — 산소 노출의 새 저장 필드와 '아는가/모르는가' 규칙.
//
//  고정하는 것:
//   · 새 필드는 전부 구 JSON을 그대로 읽는다(decodeIfPresent — CLAUDE.md): AppSettings.cnsCautionAlertEnabled(없으면 켬),
//     장부의 cnsUnknownUntil/otuUnknownUntil(없으면 앎 — 2.2(154) 장부의 의미 그대로), 10 s 스냅샷의 o2ResidualKnown/
//     o2ModelRangeExceeded, 레코드·대기 백업·페이로드의 o2ModelRangeExceeded(없으면 nil = 미기록).
//   · 잔류를 모르는 다이브는 로그에 종료 CNS를 적지 않는다(nil — 0이나 하한을 실측처럼 적지 않는다).
//   · 모르는 잔류는 마지막 다이브 종료 24시간 뒤(모델 초기화 규칙) 앎으로 돌아오고, 모르는 OTU는 그 다이브가 24시간 창을
//     벗어나면 앎으로 돌아온다. 복원 전 장부의 '끝까지 모름'은 다이브 종료 뒤 영구히 남지 않는다.
//   · 표시: 모르면 '—'(U+2014 — '--'와 다른 상태), 다이브 밖에서만 탭 설명, VoiceOver가 말로 풀어 준다.
//   · 설정은 진행 중 다이브에 바꾸지 않는다(다른 알람 설정과 같은 보존 목록).
//
//  watchOS: MainActor 타입을 만드는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class CnsDataModelTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 설정

    func testCautionAlertSettingDefaultsOnAndReadsLegacyJSON() throws {
        XCTAssertTrue(AppSettings().cnsCautionAlertEnabled, "기본값은 켬(오너 결정)")
        let legacy = #"{"ppO2Dive":1.3,"decoTimeRemaining":7}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(s.cnsCautionAlertEnabled, "2.2 이전 설정 JSON(키 없음)이 80 % 경고를 끈 채로 읽혔다")
        XCTAssertEqual(s.ppO2Dive, 1.3, "새 키 때문에 다른 설정이 기본값으로 돌아갔다")
        XCTAssertEqual(s.decoTimeRemaining, 7)

        var off = AppSettings(); off.cnsCautionAlertEnabled = false
        let data = try JSONEncoder().encode(off)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(dict["cnsCautionAlertEnabled"] as? Bool, false, "키 이름이 바뀌면 아이폰 ↔ 워치 동기화가 끊긴다")
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: data).cnsCautionAlertEnabled)
    }

    /// 다른 알람 설정과 같다: 진행 중 다이브에 도착한 푸시는 보존하고, Ready 중 수신분은 다이브 시작에 확정 적용.
    func testCautionAlertSettingIsMidDiveImmutableAndReachesTheTick() throws {
        let manager = compact(try source("watch Watch App/WatchSettingsManager.swift"))
        XCTAssertTrue(manager.contains("merged.decoTimeRemaining = self.settings.decoTimeRemaining merged.cnsCautionAlertEnabled = self.settings.cnsCautionAlertEnabled self.settings = merged"),
                      "진행 중 다이브에 도착한 설정 푸시가 80 % 햅틱 설정을 바꾼다")
        XCTAssertTrue(manager.contains("settings.cnsCautionAlertEnabled = pending.cnsCautionAlertEnabled"),
                      "Ready 중 수신한 설정이 다이브 시작에 적용되지 않는다")
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(view.contains("cnsCautionAlertEnabled: settingsManager.settings.cnsCautionAlertEnabled,"),
                      "틱이 사용자 설정을 코어 엔진에 넘기지 않는다 — 설정이 아무 동작도 하지 않는다")
        let core = compact(try source("watch Watch App/DiveCoreEngine.swift"))
        XCTAssertTrue(core.contains("cnsCautionAlertEnabled: input.cnsCautionAlertEnabled"), "코어 엔진이 설정을 알람 입력으로 넘기지 않는다")
    }

    // MARK: - 장부

    func testLedgerReadsA22_154LedgerAsKnownAndRoundTripsTheNewFields() throws {
        let legacy = #"{"cnsPercent":42.5,"cnsAsOf":780000000,"otuEntries":[{"endedAt":780000000,"otu":31}]}"#
        let l = try JSONDecoder().decode(OxygenExposureLedger.self, from: Data(legacy.utf8))
        XCTAssertEqual(l.cnsPercent, 42.5)
        XCTAssertNil(l.cnsUnknownUntil, "2.2(154)가 쓴 장부가 '알 수 없음'으로 읽혔다 — 그 빌드의 의미는 앎이다")
        XCTAssertNil(l.otuUnknownUntil)
        XCTAssertTrue(l.isResidualKnown(at: t0))

        let full = OxygenExposureLedger(cnsPercent: 12, cnsAsOf: t0, otuEntries: [], cnsUnknownUntil: t0.addingTimeInterval(7200),
                                        otuUnknownUntil: t0.addingTimeInterval(3600))
        let encoded = try JSONEncoder().encode(full)
        XCTAssertEqual(try JSONDecoder().decode(OxygenExposureLedger.self, from: encoded), full)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        XCTAssertTrue(keys.contains("cnsUnknownUntil"), "저장 키 이름이 바뀌었다 — 이미 쓴 장부의 '모름'이 앎으로 읽힌다")
        XCTAssertFalse(keys.contains("cnsResidualUnknown"), "만료 없는 Bool이 되살아났다 — 뒤 다이브마다 '모름'이 연장된다")
    }

    func testResidualAndDailyOtuKnownnessRules() {
        let unknown = OxygenExposureLedger(cnsPercent: 30, cnsAsOf: t0, otuEntries: [], cnsUnknownUntil: t0.addingTimeInterval(24 * 3600),
                                           otuUnknownUntil: t0.addingTimeInterval(20 * 3600))
        XCTAssertFalse(unknown.isResidualKnown(at: t0.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(unknown.isResidualKnown(at: t0.addingTimeInterval(24 * 3600)), "24시간이면 모델상 0 — 다시 앎")
        XCTAssertFalse(unknown.isDailyOTUKnown(at: t0.addingTimeInterval(19 * 3600)))
        XCTAssertTrue(unknown.isDailyOTUKnown(at: t0.addingTimeInterval(20 * 3600)))

        let start = unknown.startingDive(at: t0.addingTimeInterval(90 * 60))
        XCTAssertFalse(start.residualKnown, "모르는 잔류에서 시작한 다이브가 '앎'이 됐다")
        XCTAssertEqual(start.startCNSPercent, 15, accuracy: 1e-9, "하한은 여전히 반감기로 배출한 아는 부분이다")
        XCTAssertNil(start.loggableEndCNSPercent, "모르는 잔류를 포함한 종료 CNS를 로그에 적는다")

        let known = OxygenExposureLedger(cnsPercent: 30, cnsAsOf: t0).startingDive(at: t0)
        XCTAssertTrue(known.residualKnown)
        XCTAssertEqual(known.loggableEndCNSPercent, 30)

        // 복원 전 장부(기준 시각 없음 + 모름)는 끝까지 모른다.
        let unrestored = OxygenExposureLedger.unrestored
        XCTAssertEqual(unrestored.cnsUnknownUntil, .distantFuture)
        XCTAssertFalse(unrestored.isResidualKnown(at: t0.addingTimeInterval(100 * 24 * 3600)))
    }

    func testDiveEndCarriesUnknownnessAndClampsTheUnknownOtuWindow() {
        let unrestored = OxygenExposureLedger.unrestored
        let end = t0.addingTimeInterval(3600)
        var state = unrestored.startingDive(at: t0).advanced(ppO2: 1.4, seconds: 1800)
        state.exceededModelRange = true
        let next = unrestored.recordingDiveEnd(at: end, state: state)
        XCTAssertEqual(next.cnsUnknownUntil, end.addingTimeInterval(24 * 3600),
                       "모르는 잔류에서 시작한 다이브의 종료가 '앎'으로 기록됐거나, 복원 전의 '끝까지 모름'이 그대로 남았다")
        XCTAssertEqual(next.cnsAsOf, end)
        XCTAssertFalse(next.isResidualKnown(at: end.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(next.isResidualKnown(at: end.addingTimeInterval(24 * 3600)))
        XCTAssertEqual(next.otuUnknownUntil, end.addingTimeInterval(24 * 3600),
                       "복원 전 장부의 '끝까지 모름'이 다이브 종료 뒤에도 영구히 남는다")

        let clearedLater = OxygenExposureLedger(otuUnknownUntil: t0.addingTimeInterval(60))
            .recordingDiveEnd(at: t0.addingTimeInterval(3600), state: OxygenExposureState(startCNSPercent: 0))
        XCTAssertNil(clearedLater.otuUnknownUntil, "이미 지난 '모름'이 다음 기록에 남았다")
        let known = OxygenExposureLedger().recordingDiveEnd(at: end, state: OxygenExposureState(startCNSPercent: 10))
        XCTAssertNil(known.cnsUnknownUntil)
    }

    // MARK: - 10 s 스냅샷

    func testSnapshotCarriesKnownnessAndModelRangeAndReadsA22_154Snapshot() async throws {
        let legacy = #"{"diveStartEpoch":1900000000,"gasUsedLiters":900,"gasIntegratedSeconds":1200,"depthSampleSum":20000,"depthSampleCount":1200,"o2StartCNSPercent":9,"o2CNSPercent":44,"o2OTU":21,"o2IntegratedSeconds":1200}"#
        let snap = try JSONDecoder().decode(ScubaLogAccumulators.self, from: Data(legacy.utf8))
        XCTAssertNil(snap.o2ResidualKnown)
        XCTAssertNil(snap.o2ModelRangeExceeded)
        XCTAssertEqual(snap.oxygenExposureState(cns: 44, otu: 21),
                       OxygenExposureState(startCNSPercent: 9, cnsPercent: 44, otu: 21, residualKnown: true, exceededModelRange: false),
                       "2.2(154) 스냅샷은 앎·초과 없음으로 읽혀야 한다(그 빌드의 의미)")

        var withFlags = snap
        withFlags.o2ResidualKnown = false
        withFlags.o2ModelRangeExceeded = true
        let back = try JSONDecoder().decode(ScubaLogAccumulators.self, from: JSONEncoder().encode(withFlags))
        XCTAssertEqual(back, withFlags)
        let state = back.oxygenExposureState(cns: 44, otu: 21)
        XCTAssertFalse(state.residualKnown, "수중 재부팅 뒤 모르는 잔류가 '앎'으로 되살아났다")
        XCTAssertTrue(state.exceededModelRange, "수중 재부팅 뒤 모델 범위 초과 기록이 사라졌다")

        // 수중 재개·프리다이브 진입 finalize가 같은 규칙으로 읽는다.
        let seed = OxygenExposureResume.seed(snapshot: back, recoveredDiveStartEpoch: 1_900_000_000,
                                             seededDiveSeconds: 1500, ledger: OxygenExposureLedger(), now: t0)
        XCTAssertEqual(seed.state, state)
        let ledger = OxygenExposureUnfinalizedDive.ledger(OxygenExposureLedger(), snapshot: back,
                                                          savedDiveStartEpoch: 1_900_000_000, now: t0)
        // 스냅샷은 '모름'을 들고 왔는데 장부에는 만료가 없다(방어 분기) — 이 종료 + 24시간. 모르는 몫은 이보다 늦게 끝날 수 없다.
        XCTAssertEqual(ledger.cnsUnknownUntil, t0.addingTimeInterval(24 * 3600))
    }

    func testPersistWritesBothSnapshotFields() throws {
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(view.contains("o2ResidualKnown: vm.oxygenExposure?.residualKnown, o2ModelRangeExceeded: vm.oxygenExposure?.exceededModelRange )"),
                      "10 s 스냅샷이 잔류 앎·모델 범위 초과를 남기지 않는다")
        XCTAssertTrue(view.contains("vm.oxygenExposure = snap.oxygenExposureState(cns: cns, otu: otu)"),
                      "복구 finalize가 스냅샷의 두 표시를 되살리지 않는다")
    }

    // MARK: - 로그

    func testRecordPendingBackupAndPayloadCarryTheModelRangeFlag() async throws {
        let rec = DiveLogRecord(date: t0, startTime: t0, endTime: t0.addingTimeInterval(2400), duration: 2400,
                                diveMode: "scuba", maxDepth: 30, avgDepth: 18, temperature: 22,
                                maxAscentRate: 9, ndlMin: 5, cnsPercent: nil, otu: 44.4, o2ModelRangeExceeded: true)
        XCTAssertEqual(rec.o2ModelRangeExceeded, true)
        XCTAssertNil(rec.cnsPercent)
        let legacyRecord = DiveLogRecord(date: t0, startTime: t0, endTime: t0, duration: 600, diveMode: "scuba",
                                         maxDepth: 12, avgDepth: 8, temperature: 22, maxAscentRate: 6, ndlMin: 99)
        XCTAssertNil(legacyRecord.o2ModelRangeExceeded, "옵셔널 → lightweight migration: 기존 레코드는 nil")

        let backup = """
        {"startTime":780000000,"endTime":780002400,"duration":2400,"diveMode":"scuba","maxDepth":18.5,
         "avgDepth":11.2,"temperature":24,"maxAscentRate":8.4,"ndlMin":31,
         "depthSamples":[{"timestamp":0,"depth":0.5}],"heartRateSamples":[{"timestamp":0,"bpm":88}],
         "id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","cnsPercent":23.4,"otu":41.2}
        """
        var pending = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: Data(backup.utf8))
        XCTAssertNil(pending.o2ModelRangeExceeded, "2.2(154) 백업(키 없음)이 디코드되지 않거나 값을 지어냈다")
        pending.o2ModelRangeExceeded = true
        let round = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: JSONEncoder().encode(pending))
        XCTAssertEqual(round.o2ModelRangeExceeded, true)

        var log = DiveLog(date: t0, maxDepth: 30, avgDepth: 18, duration: 2400, avgSAC: 15,
                          startBar: 200, endBar: 60, tankConfig: TankConfig())
        log.o2ModelRangeExceeded = true
        let data = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(DiveLog.self, from: data).o2ModelRangeExceeded, true, "페이로드 왕복에서 값이 사라진다")
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(dict["o2ModelRangeExceeded"] as? Bool, true, "페이로드 키 이름이 아이폰과 다르다")
        dict.removeValue(forKey: "o2ModelRangeExceeded")
        XCTAssertNil(try JSONDecoder().decode(DiveLog.self, from: JSONSerialization.data(withJSONObject: dict)).o2ModelRangeExceeded)
    }

    // MARK: - 표시

    func testInsufficientDataIsAnEmDashNotAFakeZero() {
        XCTAssertEqual(OxygenExposureDisplay.insufficientDataText, "\u{2014}")
        XCTAssertNotEqual(OxygenExposureDisplay.insufficientDataText, "--", "'추적하지 않음'과 '데이터 부족'이 같은 글자다")
        XCTAssertEqual(OxygenExposureDisplay.valueText(0, known: false), "\u{2014}", "모르는 잔류를 0으로 찍었다")
        XCTAssertEqual(OxygenExposureDisplay.valueText(37.9, known: false), "\u{2014}", "하한을 정확한 값처럼 찍었다")
        XCTAssertEqual(OxygenExposureDisplay.valueText(37.9, known: true), "37")
        XCTAssertEqual(OxygenExposureDisplay.valueText(nil, known: false), "--", "추적하지 않는 상태는 '--' 그대로")

        // v2.2 (cns 레인 리뷰) — **의도적으로 바꾼 시그니처**: Ready도 설명을 띄우지 않는다(isReadyMode). 전 조합.
        for bits in 0..<16 {
            let diving = bits & 1 != 0, ready = bits & 2 != 0, cns = bits & 4 != 0, otu = bits & 8 != 0
            XCTAssertEqual(OxygenExposureDisplay.offersInsufficientDataExplanation(isDiving: diving, isReadyMode: ready,
                                                                                  cnsKnown: cns, otuKnown: otu),
                           !diving && !ready && (!cns || !otu),
                           "diving \(diving) ready \(ready) cnsKnown \(cns) otuKnown \(otu) — 다이브·Ready 중 계기 위에 설명을 띄우거나, 모름이 아닌데 띄운다")
        }

        XCTAssertEqual(V5OxygenColumn.accessibilityValue(value: "\u{2014}", unit: "%", modelRangeMarker: false),
                       "a11y.o2_insufficient_data".localized)
        XCTAssertEqual(V5OxygenColumn.accessibilityValue(value: "42", unit: "%", modelRangeMarker: false), "42%")
        XCTAssertEqual(V5OxygenColumn.accessibilityValue(value: "42", unit: "%", modelRangeMarker: true),
                       "42%, " + "a11y.o2_model_range_exceeded".localized)
    }

    func testTheScreenFeedsAndDrawsTheKnownnessAndTheMarker() throws {
        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        for feed in ["oxygenCNSKnown: oxygenCNSKnownForDisplay,", "oxygenOTU24hKnown: oxygenOTU24hKnownForDisplay,",
                     "oxygenModelRangeExceeded: oxygenModelRangeExceededForDisplay,"] {
            XCTAssertEqual(view.components(separatedBy: feed).count - 1, 2, "라이브·AOD 두 호출부가 모두 넘겨야 한다: \(feed)")
        }
        XCTAssertTrue(view.contains("if isDiving || isDiveEnding { return vm.oxygenExposure?.residualKnown ?? true } return DiveSessionStore.oxygenExposureLedger.isResidualKnown(at: Date())"),
                      "CNS '앎' 판정이 다이브 중에는 이어받은 잔류, 밖에서는 저장소 장부를 보지 않는다")
        let page = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        XCTAssertTrue(page.contains("modelRangeMarker: oxygenModelRangeExceeded)"), "CNS 칸이 모델 범위 초과를 그리지 않는다")
        XCTAssertTrue(page.contains("case .normal: return oxygenCNSKnown ? .white : DiveColors.v5LabelGray"),
                      "모르는 잔류의 '—'가 정상값처럼 흰색이다")
        XCTAssertTrue(page.contains("OxygenExposureDisplay.offersInsufficientDataExplanation( isDiving: isDiving, isReadyMode: isReadyMode, cnsKnown: oxygenCNSKnown, otuKnown: oxygenOTU24hKnown)"))
        XCTAssertTrue(page.contains("Text(\"o2.insufficient_data_explanation\".localized)"), "'—'의 설명이 없다")
    }

    /// v2.2 (cns 레인 리뷰): 탭 대상은 설명을 띄울 수 있을 때만 뷰에 있고(늘 붙어 있으면 그 영역에서 루트의 더블탭 — Idle의 Ready
    ///   토글 — 이 먹히지 않는다), 알림은 같은 술어로 표시된다(다이브 밖에서 띄운 알림이 Ready·워터락 아래 READY 오버레이를 덮지 않게).
    func testTheExplanationTapTargetAndAlertExistOnlyWhileTheExplanationIsOffered() throws {
        let page = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        let gate = try XCTUnwrap(page.range(of: "if v5OffersOxygenExplanation { Color.clear"),
                                 "탭 대상이 조건 없이 늘 붙어 있다 — 그 영역에서 더블탭(Ready 토글)이 먹히지 않는다")
        let tap = try XCTUnwrap(page.range(of: ".onTapGesture { oxygenInfoPresented = true }", range: gate.upperBound..<page.endIndex))
        let ruleAfter = try XCTUnwrap(page.range(of: "v5RefHLine(y: 101)", range: gate.upperBound..<page.endIndex))
        XCTAssertLessThan(tap.lowerBound, ruleAfter.lowerBound, "탭 제스처가 게이트된 블록 밖이다")
        XCTAssertEqual(page.components(separatedBy: "oxygenInfoPresented = true").count - 1, 1, "설명을 여는 경로가 둘이다")
        XCTAssertTrue(page.contains("isPresented: Binding(get: { oxygenInfoPresented && v5OffersOxygenExplanation }, set: { oxygenInfoPresented = $0 })"),
                      "알림이 Ready·다이브 진입 때 내려가지 않는다 — 워터락 아래에서 OK를 누를 수 없는 알림이 READY를 덮는다")
        XCTAssertFalse(page.contains("isPresented: $oxygenInfoPresented"), "알림이 게이트 없는 상태에 직접 묶였다")
        XCTAssertTrue(page.contains(".onChange(of: v5OffersOxygenExplanation) { _, offers in if !offers { oxygenInfoPresented = false } }"),
                      "Ready가 끝나면 닫혔던 알림이 다시 올라온다")
        XCTAssertTrue(page.contains("var v5OffersOxygenExplanation: Bool { OxygenExposureDisplay.offersInsufficientDataExplanation( isDiving: isDiving, isReadyMode: isReadyMode,"),
                      "탭 대상·알림이 한 술어를 쓰지 않는다")
    }
}
