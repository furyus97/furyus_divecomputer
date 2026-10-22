//
//  OxygenExposureTrackingTests.swift
//  watch Watch AppTests
//
//  v2.2 (lane B) — 산소 노출의 다이브 단위 상태·다이브 사이 장부·재개 시드·영속 형식.
//
//  고정하는 것:
//   · 잔류 CNS는 다이브 시작 시각까지 반감기 90분으로 배출해 이어받고, 다이브 중에는 줄지 않는다.
//   · 다이브 종료가 장부에 종료 CNS와 이번 OTU를 남기고, 24시간 밖 OTU는 잘라낸다.
//   · 값을 모르는 다이브(스냅샷 없는 복구)는 새 노출을 지어내지 않지만, 다이브 시작 이후에 배출 크레딧도 주지 않는다.
//     v2.2 cns 레인(오너 결정 2026-09-27 §3): 그리고 잔류는 '알 수 없음(데이터 부족)'이 된다 — 0으로 가정하지 않는다
//     (종전 고정값 '빈 장부는 비어 있는 채로'·'손상은 빈 장부'는 의도적으로 바꿨다).
//   · 수중 재개는 같은 다이브의 스냅샷만 잇는다 — 다른 다이브·구 스냅샷이면 잔류에서 다시 시작해 전체를 재적산.
//   · 새 저장 필드는 구 JSON(2.1.x 스냅샷·백업·워치 페이로드)을 그대로 읽는다(CLAUDE.md decodeIfPresent 규칙).
//   · 장부 키는 DiveSessionStore에 있어 최초 실행 퍼지·원격 초기화 목록에 자동으로 들어간다.
//
//  watchOS: MainActor 타입(ScubaLogAccumulators·DiveLogRecord)을 만드는 테스트는 async다(CLAUDE.md).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class OxygenExposureTrackingTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)

    // MARK: - 라이브 상태

    func testStateAccumulatesAndNeverDropsBelowTheInheritedResidual() {
        var s = OxygenExposureState(startCNSPercent: 12)
        XCTAssertEqual(s.cnsPercent, 12)
        XCTAssertEqual(s.otu, 0)
        s = s.advanced(ppO2: 1.4, seconds: 150 * 60)
        XCTAssertEqual(s.cnsPercent, 112, accuracy: 1e-9, "잔류 12 % + 1.4 bar 150분(100 %)")
        XCTAssertEqual(s.otu, 150 * 1.6288315737709744, accuracy: 1e-9)
        XCTAssertEqual(s.startCNSPercent, 12, "시작 잔류는 적산으로 바뀌지 않는다")

        let shallow = s.advanced(ppO2: 0.4, seconds: 3600)
        XCTAssertEqual(shallow, s, "0.5 bar 이하에서는 증가만 멈춘다 — 다이브 중에는 배출하지 않는다")

        let seeded = OxygenExposureState(startCNSPercent: 30, cnsPercent: 10, otu: -4)
        XCTAssertEqual(seeded.cnsPercent, 30, "다이브 중 CNS가 시작 잔류보다 낮을 수는 없다")
        XCTAssertEqual(seeded.otu, 0)
        XCTAssertEqual(OxygenExposureState(startCNSPercent: .nan).cnsPercent, 0)
    }

    // MARK: - 장부

    func testLedgerCarriesResidualWithNinetyMinuteDecay() {
        var ledger = OxygenExposureLedger()
        XCTAssertEqual(ledger.residualCNS(at: t0), 0, "빈 장부의 잔류는 0")
        XCTAssertEqual(ledger.startingDive(at: t0), OxygenExposureState(startCNSPercent: 0))

        let dive1 = OxygenExposureState(startCNSPercent: 0).advanced(ppO2: 1.4, seconds: 75 * 60)   // 50 %
        ledger = ledger.recordingDiveEnd(at: t0, state: dive1)
        XCTAssertEqual(ledger.cnsPercent, 50, accuracy: 1e-9)
        XCTAssertEqual(ledger.cnsAsOf, t0)
        XCTAssertEqual(ledger.otuEntries.count, 1)
        XCTAssertEqual(ledger.otuEntries.first?.otu ?? 0, 75 * 1.6288315737709744, accuracy: 1e-9)

        let start2 = ledger.startingDive(at: t0.addingTimeInterval(90 * 60))
        XCTAssertEqual(start2.startCNSPercent, 25, accuracy: 1e-9, "90분 휴식 뒤 잔류는 절반")
        XCTAssertEqual(start2.cnsPercent, 25, accuracy: 1e-9)
        XCTAssertEqual(ledger.residualCNS(at: t0.addingTimeInterval(24 * 3600)), 0, "24시간이면 초기화")
        XCTAssertEqual(ledger.residualCNS(at: t0.addingTimeInterval(-600)), 50, accuracy: 1e-9,
                       "시계가 거꾸로 가면 배출 크레딧 없이 그대로")
    }

    func testDiveEndPrunesOtuOlderThanTwentyFourHoursAndSumsTheRest() {
        var ledger = OxygenExposureLedger(cnsPercent: 0, cnsAsOf: nil, otuEntries: [
            OxygenToxicity.OTUEntry(endedAt: t0.addingTimeInterval(-30 * 3600), otu: 99),
            OxygenToxicity.OTUEntry(endedAt: t0.addingTimeInterval(-2 * 3600), otu: 40),
        ])
        XCTAssertEqual(ledger.dailyOTU(at: t0), 40, accuracy: 1e-12)
        XCTAssertEqual(ledger.dailyOTU(at: t0, liveDiveOTU: 15), 55, accuracy: 1e-12, "진행 중 다이브 OTU도 더한다")

        ledger = ledger.recordingDiveEnd(at: t0, state: OxygenExposureState(startCNSPercent: 0, cnsPercent: 10, otu: 20))
        XCTAssertEqual(ledger.otuEntries.map(\.otu), [40, 20], "24시간 밖 기록은 기록 시점에 잘라낸다")
        XCTAssertEqual(ledger.dailyOTU(at: t0), 60, accuracy: 1e-12)

        let zeroOTU = ledger.recordingDiveEnd(at: t0.addingTimeInterval(60), state: OxygenExposureState(startCNSPercent: 5))
        XCTAssertEqual(zeroOTU.otuEntries.count, 2, "OTU 0인 다이브는 목록을 늘리지 않는다")
    }

    /// 스냅샷 없는 복구 finalize: 새 노출을 지어내지 않되, 다이브 시작 이후의 시간에 배출 크레딧도 주지 않는다.
    func testUnknownDiveHoldsTheResidualAtDiveStartWithoutCredit() {
        let ledger = OxygenExposureLedger(cnsPercent: 60, cnsAsOf: t0, otuEntries: [])
        let diveStart = t0.addingTimeInterval(90 * 60)           // 잔류 30 %
        let diveEnd = diveStart.addingTimeInterval(3 * 3600)     // 3시간 뒤(앱이 죽어 있었다)
        let next = ledger.recordingUnknownDive(start: diveStart, end: diveEnd)
        XCTAssertEqual(next.cnsPercent, 30, accuracy: 1e-9, "다이브 시작 시점 잔류를 그대로 붙잡는다")
        XCTAssertEqual(next.cnsAsOf, diveEnd, "배출은 종료 시각부터 다시 시작한다")
        XCTAssertEqual(next.residualCNS(at: diveEnd), 30, accuracy: 1e-9)
        XCTAssertLessThan(ledger.residualCNS(at: diveEnd), next.residualCNS(at: diveEnd),
                          "크레딧을 줬다면 종료 시점 잔류가 이보다 낮다")

        XCTAssertEqual(next.cnsUnknownUntil, diveEnd.addingTimeInterval(24 * 3600), "값을 모르는 다이브 뒤의 잔류가 '앎'으로 남았다")

        // v2.2 cns 레인 — **의도적으로 바꾼 고정값**(종전: 빈 장부는 비어 있는 채로 = 잔류 0으로 가정).
        let empty = OxygenExposureLedger().recordingUnknownDive(start: diveStart, end: diveEnd)
        XCTAssertEqual(empty.residualCNS(at: diveEnd), 0, "값을 지어내지 않는다 — 하한은 0")
        XCTAssertNotNil(empty.cnsUnknownUntil, "값을 모르는 다이브를 0으로 가정했다 — '알 수 없음'이어야 한다")
        XCTAssertFalse(empty.isResidualKnown(at: diveEnd))
    }

    // MARK: - 틱 입력

    func testTickSecondsFollowTheGasIntegrationDeltaAndOnlyWhileDiving() {
        XCTAssertEqual(OxygenExposureTick.seconds(isDiving: true, diveSeconds: 61, lastIntegratedDiveSeconds: 60), 1)
        XCTAssertEqual(OxygenExposureTick.seconds(isDiving: true, diveSeconds: 400, lastIntegratedDiveSeconds: 100), 300,
                       "갭 보정 틱은 놓친 초 전체를 적산한다")
        XCTAssertEqual(OxygenExposureTick.seconds(isDiving: true, diveSeconds: 5, lastIntegratedDiveSeconds: 9), 0,
                       "워터마크가 앞서 있으면(재개 시드) 음수를 쌓지 않는다")
        XCTAssertEqual(OxygenExposureTick.seconds(isDiving: false, diveSeconds: 400, lastIntegratedDiveSeconds: 100), 0,
                       "Ready·hold·복구 대기(isDiving == false)에서는 적산하지 않는다")
        XCTAssertEqual(OxygenExposureTick.floorDepth(didCompensateGap: true, gapLoadDepth: 31.5), 31.5)
        XCTAssertEqual(OxygenExposureTick.floorDepth(didCompensateGap: false, gapLoadDepth: 31.5), 0,
                       "정상 틱에는 하한이 없다 — 알람의 ppO₂ 그대로")
        XCTAssertEqual(OxygenExposureTick.floorDepth(didCompensateGap: true, gapLoadDepth: .nan), 0)
        XCTAssertEqual(OxygenExposureTick.floorDepth(didCompensateGap: true, gapLoadDepth: -2), 0)
    }

    // MARK: - 수중 재개 시드

    private func snapshot(epoch: Double, cns: Double? = 44, otu: Double? = 21, integrated: Int? = 1200,
                          start: Double? = 9) -> ScubaLogAccumulators {
        ScubaLogAccumulators(diveStartEpoch: epoch, gasUsedLiters: 900, gasIntegratedSeconds: 1200,
                             depthSampleSum: 20_000, depthSampleCount: 1200,
                             o2StartCNSPercent: start, o2CNSPercent: cns, o2OTU: otu, o2IntegratedSeconds: integrated)
    }

    func testResumeContinuesTheSameDivesSnapshot() async {
        let epoch = t0.timeIntervalSince1970
        let seed = OxygenExposureResume.seed(snapshot: snapshot(epoch: epoch), recoveredDiveStartEpoch: epoch,
                                             seededDiveSeconds: 1500, ledger: OxygenExposureLedger(), now: t0)
        XCTAssertEqual(seed.state, OxygenExposureState(startCNSPercent: 9, cnsPercent: 44, otu: 21))
        XCTAssertEqual(seed.integratedDiveSeconds, 1200, "스냅샷이 적산한 초부터 이어서 적산한다")

        let clamped = OxygenExposureResume.seed(snapshot: snapshot(epoch: epoch, integrated: 5000), recoveredDiveStartEpoch: epoch,
                                                seededDiveSeconds: 1500, ledger: OxygenExposureLedger(), now: t0)
        XCTAssertEqual(clamped.integratedDiveSeconds, 1500, "워터마크는 재개 시드 diveSeconds를 넘지 않는다")
    }

    func testResumeRestartsFromTheLedgerWhenTheSnapshotIsForeignOrPre22() async {
        let epoch = t0.timeIntervalSince1970
        let ledger = OxygenExposureLedger(cnsPercent: 40, cnsAsOf: t0.addingTimeInterval(-90 * 60), otuEntries: [])
        for snap in [snapshot(epoch: epoch - 7200),                               // 다른 다이브
                     snapshot(epoch: epoch, cns: nil, otu: nil, integrated: nil),  // 2.1.x 스냅샷(산소 키 없음)
                     nil] as [ScubaLogAccumulators?] {
            let seed = OxygenExposureResume.seed(snapshot: snap, recoveredDiveStartEpoch: epoch,
                                                 seededDiveSeconds: 1500, ledger: ledger, now: t0.addingTimeInterval(1500))
            XCTAssertEqual(seed.state.startCNSPercent, 20, accuracy: 1e-9, "잔류는 다이브 **시작** 시각까지 배출")
            XCTAssertEqual(seed.integratedDiveSeconds, 0, "다이브 전체를 갭 보상의 보수 수심으로 다시 적산해야 한다")
        }
    }

    // MARK: - 로그 없이 정리되는 크래시 다이브 (프리다이브 진입 finalize)

    func testUnfinalizedDiveRecordsTheSameDivesSnapshotAtNowWithoutCredit() async {
        let epoch = t0.timeIntervalSince1970
        let now = t0.addingTimeInterval(4 * 3600)                      // 앱이 죽어 있던 뒤 프리다이브로 진입
        let prior = OxygenExposureLedger(cnsPercent: 10, cnsAsOf: t0.addingTimeInterval(-3600),
                                         otuEntries: [OxygenToxicity.OTUEntry(endedAt: t0.addingTimeInterval(-3600), otu: 12)])
        let next = OxygenExposureUnfinalizedDive.ledger(prior, snapshot: snapshot(epoch: epoch),
                                                        savedDiveStartEpoch: epoch, now: now)
        XCTAssertEqual(next.cnsPercent, 44, accuracy: 1e-12, "스냅샷의 CNS(잔류 포함)를 기록한다")
        XCTAssertEqual(next.cnsAsOf, now, "마지막 스냅샷 이후 구간에는 배출 크레딧이 없다 — 지금부터 배출")
        XCTAssertEqual(next.otuEntries.map(\.otu), [12, 21], "이번 다이브 OTU를 24 h 목록에 더한다")
        XCTAssertEqual(next, prior.recordingDiveEnd(at: now, state: OxygenExposureState(startCNSPercent: 9, cnsPercent: 44, otu: 21)))

        // 스냅샷 쪽 허용 오차(0.5 s) 안은 같은 다이브다.
        let jitter = OxygenExposureUnfinalizedDive.ledger(prior, snapshot: snapshot(epoch: epoch + 0.4),
                                                          savedDiveStartEpoch: epoch, now: now)
        XCTAssertEqual(jitter, next)
    }

    func testUnfinalizedDiveWithoutAMatchingSnapshotHoldsTheResidualAtDiveStart() async {
        let epoch = t0.timeIntervalSince1970
        let now = t0.addingTimeInterval(3 * 3600)
        let prior = OxygenExposureLedger(cnsPercent: 60, cnsAsOf: t0.addingTimeInterval(-90 * 60), otuEntries: [])  // 시작 시 30 %
        let unknown = prior.recordingUnknownDive(start: t0, end: now)
        for snap in [nil,                                                                  // 스냅샷 없음
                     snapshot(epoch: epoch - 7200),                                        // 다른 다이브
                     snapshot(epoch: epoch, cns: nil, otu: nil, integrated: nil)]          // 2.1.x 스냅샷(산소 키 없음)
                as [ScubaLogAccumulators?] {
            let next = OxygenExposureUnfinalizedDive.ledger(prior, snapshot: snap, savedDiveStartEpoch: epoch, now: now)
            XCTAssertEqual(next, unknown, "값 모르는 다이브로 기록해야 한다: \(String(describing: snap))")
            XCTAssertEqual(next.residualCNS(at: now), 30, accuracy: 1e-9, "다이브 시작 시점 잔류를 크레딧 없이 붙잡는다")
            XCTAssertGreaterThan(next.residualCNS(at: now), prior.residualCNS(at: now), "크레딧을 줬다면 이보다 낮다")
        }

        // 시작 시각이 없으면(0) 스냅샷과 짝지을 수 없다 — '지금'의 잔류를 지금 시각으로(새 노출을 지어내지 않는다).
        let noStart = OxygenExposureUnfinalizedDive.ledger(prior, snapshot: snapshot(epoch: epoch), savedDiveStartEpoch: 0, now: now)
        XCTAssertEqual(noStart, prior.recordingUnknownDive(start: nil, end: now))
        // v2.2 cns 레인 — **의도적으로 바꾼 고정값**(종전: 빈 장부 그대로 = 0 가정): 값을 지어내지 않되 '알 수 없음'이다.
        let emptyNext = OxygenExposureUnfinalizedDive.ledger(OxygenExposureLedger(), snapshot: nil, savedDiveStartEpoch: epoch, now: now)
        XCTAssertEqual(emptyNext, OxygenExposureLedger().recordingUnknownDive(start: t0, end: now))
        XCTAssertEqual(emptyNext.residualCNS(at: now), 0)
        XCTAssertFalse(emptyNext.isResidualKnown(at: now), "크래시한 다이브를 0으로 가정했다")
    }

    // MARK: - 표시

    func testDisplayTextSaturatesAndStateColoursUseTheAlarmThresholds() {
        XCTAssertEqual(OxygenExposureDisplay.valueText(nil), "--")
        XCTAssertEqual(OxygenExposureDisplay.valueText(.nan), "--")
        XCTAssertEqual(OxygenExposureDisplay.valueText(12.4), "12")
        XCTAssertEqual(OxygenExposureDisplay.valueText(79.99), "79", "내림 — '80'이 보이면 그때는 경고색이어야 한다")
        XCTAssertEqual(OxygenExposureDisplay.valueText(80), "80")
        XCTAssertEqual(OxygenExposureDisplay.valueText(99.9), "99")
        XCTAssertEqual(OxygenExposureDisplay.valueText(1234), "999", "3자리에서 포화 — 칸 폭이 값에 따라 변하지 않는다")
        XCTAssertEqual(OxygenExposureDisplay.valueText(-3), "0")
        XCTAssertEqual(OxygenExposureDisplay.cnsLevel(nil), .unknown)
        XCTAssertEqual(OxygenExposureDisplay.cnsLevel(79.99), .normal)
        XCTAssertEqual(OxygenExposureDisplay.cnsLevel(80), .caution, "80 %는 caution — DiveCore의 사전 경고 임계(독성 경계 아님)")
        XCTAssertEqual(OxygenExposureDisplay.cnsLevel(99.99), .caution)
        XCTAssertEqual(OxygenExposureDisplay.cnsLevel(100), .critical)
    }

    // MARK: - 영속 형식 (구 JSON 호환)

    func testLedgerDecodesLegacyAndPartialJSON() throws {
        let empty = try JSONDecoder().decode(OxygenExposureLedger.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, OxygenExposureLedger())
        let partial = try JSONDecoder().decode(OxygenExposureLedger.self, from: Data(#"{"cnsPercent":40}"#.utf8))
        XCTAssertEqual(partial.cnsPercent, 40)
        XCTAssertNil(partial.cnsAsOf)
        XCTAssertEqual(partial.otuEntries, [])
        let full = OxygenExposureLedger(cnsPercent: 33.3, cnsAsOf: t0,
                                        otuEntries: [OxygenToxicity.OTUEntry(endedAt: t0, otu: 12.5)])
        XCTAssertEqual(try JSONDecoder().decode(OxygenExposureLedger.self, from: JSONEncoder().encode(full)), full)
    }

    /// 2.1.x가 다이브 중 남긴 스냅샷(산소 키 없음)은 그대로 읽혀야 한다 — 복구 finalize가 그 스냅샷에 기댄다.
    func testScubaLogAccumulatorsReadsA21SnapshotWithoutOxygenKeys() async throws {
        let legacy = #"{"diveStartEpoch":1900000000,"gasUsedLiters":1234.5,"gasIntegratedSeconds":1800,"depthSampleSum":27000,"depthSampleCount":1800}"#
        let snap = try JSONDecoder().decode(ScubaLogAccumulators.self, from: Data(legacy.utf8))
        XCTAssertEqual(snap.gasUsedLiters, 1234.5)
        XCTAssertEqual(snap.depthSampleCount, 1800)
        XCTAssertNil(snap.o2CNSPercent)
        XCTAssertNil(snap.o2OTU)
        XCTAssertNil(snap.o2IntegratedSeconds)
        XCTAssertNil(snap.o2StartCNSPercent)

        let withO2 = snapshot(epoch: 1_900_000_000)
        XCTAssertEqual(try JSONDecoder().decode(ScubaLogAccumulators.self, from: JSONEncoder().encode(withO2)), withO2)

        // 기존 필수 키는 여전히 필수다 — 손상된 스냅샷을 0으로 읽어 값을 지어내지 않는다.
        let broken = #"{"diveStartEpoch":1900000000,"gasUsedLiters":1234.5}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ScubaLogAccumulators.self, from: Data(broken.utf8)))
    }

    /// 구 빌드의 저장 재시도 백업(산소 키 없음) — 백업이 유일본일 수 있다.
    func testLegacyPendingBackupWithoutOxygenKeysStillDecodes() async throws {
        let legacy = """
        {"startTime":780000000,"endTime":780002400,"duration":2400,"diveMode":"scuba","maxDepth":18.5,
         "avgDepth":11.2,"temperature":24,"maxAscentRate":8.4,"ndlMin":31,
         "depthSamples":[{"timestamp":0,"depth":0.5}],"heartRateSamples":[{"timestamp":0,"bpm":88}],
         "id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","gfLow":40,"gfHigh":85,"diveNumber":4}
        """
        var decoded = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.cnsPercent)
        XCTAssertNil(decoded.otu)
        decoded.cnsPercent = 23.4
        decoded.otu = 41.2
        let round = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(round.cnsPercent, 23.4)
        XCTAssertEqual(round.otu, 41.2)
    }

    /// 워치 → 아이폰 페이로드(DiveLog): 구 빌드가 보낸 JSON에는 키가 없다.
    func testWatchDiveLogPayloadCarriesOxygenAndReadsLegacyJSON() async throws {
        var log = DiveLog(date: t0, maxDepth: 30, avgDepth: 18, duration: 2400, avgSAC: 15,
                          startBar: 200, endBar: 60, tankConfig: TankConfig())
        log.cnsPercent = 21.5
        log.otu = 57.9
        let data = try JSONEncoder().encode(log)
        let back = try JSONDecoder().decode(DiveLog.self, from: data)
        XCTAssertEqual(back.cnsPercent, 21.5)
        XCTAssertEqual(back.otu, 57.9)

        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(dict["cnsPercent"], "페이로드 키 이름이 바뀌면 아이폰이 읽지 못한다")
        XCTAssertNotNil(dict["otu"])
        dict.removeValue(forKey: "cnsPercent")
        dict.removeValue(forKey: "otu")
        let legacy = try JSONDecoder().decode(DiveLog.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(legacy.cnsPercent)
        XCTAssertNil(legacy.otu)
    }

    func testDiveLogRecordStoresOxygenAndLegacyRecordsAreNil() async {
        let rec = DiveLogRecord(date: t0, startTime: t0, endTime: t0.addingTimeInterval(2400), duration: 2400,
                                diveMode: "scuba", maxDepth: 30, avgDepth: 18, temperature: 22,
                                maxAscentRate: 9, ndlMin: 5, cnsPercent: 33.3, otu: 44.4)
        XCTAssertEqual(rec.cnsPercent, 33.3)
        XCTAssertEqual(rec.otu, 44.4)
        let legacy = DiveLogRecord(date: t0, startTime: t0, endTime: t0, duration: 600, diveMode: "scuba",
                                   maxDepth: 12, avgDepth: 8, temperature: 22, maxAscentRate: 6, ndlMin: 99)
        XCTAssertNil(legacy.cnsPercent, "옵셔널 → SwiftData lightweight migration: 기존 레코드는 nil(미기록)")
        XCTAssertNil(legacy.otu)
    }

    // MARK: - 영속 키

    func testLedgerKeyIsFrozenAndCoveredByWipeAndPurge() {
        XCTAssertEqual(DiveSessionStore.Key.oxygenExposureLedgerJSON.rawValue, "oxygenExposureLedgerJSON",
                       "키를 바꾸면 기존 잔류 CNS·24시간 OTU가 사라진다")
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains("oxygenExposureLedgerJSON"),
                      "최초 실행 퍼지·원격 초기화 목록에 없다 — 남의 기기 잔류 CNS가 살아남는다")
        XCTAssertFalse(DiveSessionStore.Key.oxygenExposureLedgerJSON.rawValue.hasPrefix("diveSession."),
                       "장부는 다이브 사이에 살아 있어야 한다 — 세션 키 접두어를 쓰지 않는다")
    }

    func testLedgerAccessorRoundTripsAndCorruptionReadsAsEmpty() {
        let d = UserDefaults.standard
        let key = DiveSessionStore.Key.oxygenExposureLedgerJSON.rawValue
        let saved = d.object(forKey: key)
        defer { saved == nil ? d.removeObject(forKey: key) : d.set(saved, forKey: key) }

        let ledger = OxygenExposureLedger(cnsPercent: 42, cnsAsOf: t0,
                                          otuEntries: [OxygenToxicity.OTUEntry(endedAt: t0, otu: 30)])
        DiveSessionStore.oxygenExposureLedger = ledger
        XCTAssertEqual(DiveSessionStore.oxygenExposureLedger, ledger)
        XCTAssertNotNil(d.string(forKey: key), "접근자가 선언된 키에 쓰지 않는다")

        // v2.2 cns 레인 — **의도적으로 바꾼 고정값**(종전: 손상·없음 = 빈 장부 = 잔류 0): '복원 전'(알 수 없음)으로 읽는다.
        d.set("{not json", forKey: key)
        XCTAssertEqual(DiveSessionStore.oxygenExposureLedger, .unrestored,
                       "손상된 한 줄이 잔류를 지어내지도, 0으로 가정하지도 않는다")
        d.removeObject(forKey: key)
        XCTAssertEqual(DiveSessionStore.oxygenExposureLedger, .unrestored)
    }
}
