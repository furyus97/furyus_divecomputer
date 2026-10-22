//
//  ScubaLogGasEstimateTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (감사 3라운드 F056·F057·F079): 스쿠버 로그 endBar·avgSAC과 복구 finalize 누적값 회귀 잠금.
//
//  고정하는 계약
//   E1  로그 endBar == 라이브 EST(GasEstimator.estimate().remainingBar) — 하한이 30이 아니라 0이다.
//   E2  누적 소비가 없으면 endBar는 미기록(0) — 18 L/min × 1 ata 폴백이 돌아오면 실패한다.
//   S1  avgSAC은 원시 누적 리터에서 계산 — 탱크 한계에 걸린 다이브에서 모델 SAC보다 낮아지지 않는다.
//   S2  누적값이 없으면 avgSAC은 미기록(0).
//   R1  누적값 스냅샷이 DiveSessionStore를 왕복하고, 같은 다이브일 때만 복구에 채택된다.
//   R2  복구 로그는 스냅샷이 담은 추정을 그대로 싣는다(avgDepth·SAC·endBar 모두 0/수면압이 아님).
//   W1  DiveMainView가 이 순수 함수로 위임하고, 두 복구 시드 지점이 스냅샷을 되살리며, 다이브 중 영속한다.
//

import XCTest
@testable import watch_Watch_App

final class ScubaLogGasEstimateTests: XCTestCase {

    private func tank(_ volume: Double = 12, _ startBar: Double = 200) -> TankConfig {
        var t = TankConfig(); t.volumeLiters = volume; t.startBar = startBar
        return t
    }

    private func liveRemainingBar(_ tank: TankConfig, used: Double) -> Double {
        GasEstimator.estimate(tank: tank, usedLiters: used, currentDepth: 0, heartRate: 0,
                              baseline: PersonalBaseline()).remainingBar
    }

    // MARK: - E1/E2 endBar

    /// F056 재현: 25 m/40분·12 L/200 bar. 모델 소비 19 × 3.5 × 1.1 × 40 = 2926 L > 탱크 2400 L.
    ///   라이브 EST는 0 bar, 종전 로그는 max(30, 200 − 243.8) = 30 bar.
    func testEndBarUsesTheLiveFloorWhenConsumptionExceedsTheTank() {
        let t = tank()
        let used = 19.0 * 3.5 * 1.10 * 40.0
        let logEnd = ScubaLogGasEstimate.endBar(tank: t, integratedGasUsedLiters: used)
        XCTAssertEqual(logEnd, liveRemainingBar(t, used: used), accuracy: 1e-9,
                       "로그 endBar와 라이브 EST가 같은 다이브를 다르게 말한다")
        XCTAssertEqual(logEnd, 0, accuracy: 1e-9, "30 bar 하한이 돌아왔다(F056)")
    }

    /// 종전 30 bar 하한과 새 하한 0 사이의 구간 — 가장 흔한 클램프 발화 대역(모델 2040~2400 L).
    func testEndBarBetweenOldAndNewFloorIsNotRaisedTo30() {
        let t = tank()
        let used = 2112.0   // 평균 10 m/60분 수준
        XCTAssertEqual(ScubaLogGasEstimate.endBar(tank: t, integratedGasUsedLiters: used), 24.0, accuracy: 1e-9)
    }

    /// 클램프 밖 정상 대역은 종전과 같은 값이어야 한다(동작 변경은 하한뿐).
    func testEndBarInTheNormalRangeIsUnchanged() {
        let t = tank()
        let used = 16.0 * 2.8 * 1.10 * 30.0    // 18 m/30분 → 1478.4 L
        XCTAssertEqual(ScubaLogGasEstimate.endBar(tank: t, integratedGasUsedLiters: used), 76.8, accuracy: 1e-9)
        XCTAssertEqual(ScubaLogGasEstimate.endBar(tank: t, integratedGasUsedLiters: used),
                       liveRemainingBar(t, used: used), accuracy: 1e-9)
    }

    /// F079 재현: 누적 0인 복구 로그. 종전 폴백은 18 × 40분 × (0/10 + 1) = 720 L → 140 bar를 지어냈다.
    func testEndBarIsUnknownWithoutIntegratedConsumption() {
        XCTAssertEqual(ScubaLogGasEstimate.endBar(tank: tank(), integratedGasUsedLiters: 0), ScubaLogGasEstimate.unknown)
        XCTAssertEqual(ScubaLogGasEstimate.unknown, 0, "아이폰 병합(endBar > 1)과 공유 카드가 미기록으로 읽는 값")
    }

    // MARK: - S1/S2 avgSAC

    /// F056 재현: 같은 25 m/40분. 종전 SAC = 12 × (200 − 30) / (3.5 × 40) = 14.57 L/min.
    ///   원시 리터로는 2926 / (3.5 × 40) = 20.9 = 모델 SAC(19 × 1.1)과 같다.
    func testAverageSACIsNotDeflatedWhenTheTankLimitIsReached() {
        let used = 19.0 * 3.5 * 1.10 * 40.0
        let sac = ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: used, avgDepth: 25, integratedSeconds: 2400)
        XCTAssertEqual(sac, 19.0 * 1.10, accuracy: 1e-9)
        XCTAssertGreaterThan(sac, 14.57 + 1, "클램프된 endBar에서 역산하는 식으로 돌아갔다(F056)")
    }

    func testAverageSACInTheNormalRangeIsUnchanged() {
        let used = 16.0 * 2.8 * 1.10 * 30.0
        XCTAssertEqual(ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: used, avgDepth: 18, integratedSeconds: 1800),
                       17.6, accuracy: 1e-9)
    }

    func testAverageSACIsUnknownWhenAnyInputIsMissing() {
        XCTAssertEqual(ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: 0, avgDepth: 18, integratedSeconds: 1800), 0)
        XCTAssertEqual(ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: 1000, avgDepth: 0, integratedSeconds: 1800), 0)
        XCTAssertEqual(ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: 1000, avgDepth: 18, integratedSeconds: 0), 0)
    }

    /// 복구 finalize: 앱이 죽어 있던 구간은 분모에 넣지 않는다 — 적분 구간(40분)으로 나눈 모델 SAC이 나와야 한다.
    func testAverageSACUsesTheIntegratedWindowNotTheWallClockDuration() {
        let used = 16.0 * 2.5 * 1.10 * 40.0
        let sac = ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: used, avgDepth: 15, integratedSeconds: 2400)
        XCTAssertEqual(sac, 16.0 * 1.10, accuracy: 1e-9)
    }

    // MARK: - R1 스냅샷 왕복·채택

    private func withStoreRestored(_ body: () throws -> Void) rethrows {
        let d = UserDefaults.standard
        let key = DiveSessionStore.Key.scubaLogAccumulatorsJSON.rawValue
        let saved = d.object(forKey: key)
        defer { saved == nil ? d.removeObject(forKey: key) : d.set(saved, forKey: key) }
        try body()
    }

    private let sample = ScubaLogAccumulators(diveStartEpoch: 1_780_000_000.25,
                                              gasUsedLiters: 1760.0,
                                              gasIntegratedSeconds: 2400,
                                              depthSampleSum: 36_000.0,
                                              depthSampleCount: 2400)

    func testKeyIsFrozenAndCoveredByTheWipeLists() {
        XCTAssertEqual(DiveSessionStore.Key.scubaLogAccumulatorsJSON.rawValue, "diveSession.scubaLogAccumulatorsJSON")
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains("diveSession.scubaLogAccumulatorsJSON"),
                      "원격 wipe·최초 실행 퍼지 목록에서 빠진다")
    }

    func testSnapshotRoundTripsThroughTheStore() {
        withStoreRestored {
            DiveSessionStore.scubaLogAccumulators = sample
            XCTAssertEqual(DiveSessionStore.scubaLogAccumulators, sample)
            XCTAssertEqual(DiveSessionStore.scubaLogAccumulators?.avgDepth ?? -1, 15.0, accuracy: 1e-9)

            DiveSessionStore.scubaLogAccumulators = nil
            XCTAssertNil(DiveSessionStore.scubaLogAccumulators, "nil 대입이 키를 지우지 않는다")
            XCTAssertNil(UserDefaults.standard.object(forKey: "diveSession.scubaLogAccumulatorsJSON"))
        }
    }

    func testCorruptSnapshotDecodesAsNil() {
        withStoreRestored {
            UserDefaults.standard.set("{not json", forKey: "diveSession.scubaLogAccumulatorsJSON")
            XCTAssertNil(DiveSessionStore.scubaLogAccumulators)
        }
    }

    func testSnapshotIsAdoptedOnlyForTheSameDive() {
        XCTAssertEqual(ScubaLogAccumulators.recoverable(sample, recoveredDiveStartEpoch: sample.diveStartEpoch,
                                                        inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0), sample)
        // 다른 다이브(시작 시각 불일치) — 채택하면 그것이 곧 지어낸 값이다.
        XCTAssertNil(ScubaLogAccumulators.recoverable(sample, recoveredDiveStartEpoch: sample.diveStartEpoch + 3600,
                                                      inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0))
        // 복구 대상의 시작 시각을 모름 / 스냅샷의 시작 시각이 없음.
        XCTAssertNil(ScubaLogAccumulators.recoverable(sample, recoveredDiveStartEpoch: nil,
                                                      inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0))
        var noEpoch = sample; noEpoch.diveStartEpoch = 0
        XCTAssertNil(ScubaLogAccumulators.recoverable(noEpoch, recoveredDiveStartEpoch: 0,
                                                      inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0))
        XCTAssertNil(ScubaLogAccumulators.recoverable(nil, recoveredDiveStartEpoch: sample.diveStartEpoch,
                                                      inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0))
    }

    /// 메모리에 이미 이 다이브의 누적값이 있으면(수중 재개 뒤 계속 적분) 더 오래된 스냅샷으로 덮지 않는다.
    func testSnapshotDoesNotOverwriteLiveAccumulators() {
        XCTAssertNil(ScubaLogAccumulators.recoverable(sample, recoveredDiveStartEpoch: sample.diveStartEpoch,
                                                      inMemoryGasUsedLiters: 900, inMemoryDepthSampleCount: 0))
        XCTAssertNil(ScubaLogAccumulators.recoverable(sample, recoveredDiveStartEpoch: sample.diveStartEpoch,
                                                      inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 12))
    }

    // MARK: - R2 복구 로그 값

    /// F057/F079 시나리오: 12 L/200 bar, 평균 15 m, 40분 적분 후 크래시 → 수면 재실행 finalize.
    ///   종전 로그: avgDepth 0.0 / avgSAC 0.0 / endBar 140 bar(수면압 폴백).
    ///   이제: 스냅샷 그대로 — 평균 15 m, SAC 17.6, endBar = 라이브가 마지막으로 보인 53.3 bar.
    func testRecoveredLogCarriesTheSnapshotEstimateNotAFabricatedOne() {
        let snap = ScubaLogAccumulators(diveStartEpoch: 1_780_000_000,
                                        gasUsedLiters: 16.0 * 2.5 * 1.10 * 40.0,
                                        gasIntegratedSeconds: 2400,
                                        depthSampleSum: 15.0 * 2400,
                                        depthSampleCount: 2400)
        guard let adopted = ScubaLogAccumulators.recoverable(snap, recoveredDiveStartEpoch: 1_780_000_000,
                                                             inMemoryGasUsedLiters: 0, inMemoryDepthSampleCount: 0) else {
            return XCTFail("같은 다이브의 스냅샷이 채택되지 않았다")
        }
        let t = tank()
        XCTAssertEqual(adopted.avgDepth, 15.0, accuracy: 1e-9)
        XCTAssertEqual(ScubaLogGasEstimate.averageSAC(integratedGasUsedLiters: adopted.gasUsedLiters,
                                                      avgDepth: adopted.avgDepth,
                                                      integratedSeconds: adopted.gasIntegratedSeconds),
                       17.6, accuracy: 1e-9)
        let endBar = ScubaLogGasEstimate.endBar(tank: t, integratedGasUsedLiters: adopted.gasUsedLiters)
        XCTAssertEqual(endBar, 200.0 - 1760.0 / 12.0, accuracy: 1e-9)
        XCTAssertNotEqual(endBar, 140.0, accuracy: 1.0, "수면압(1 ata) 폴백 값이 나왔다(F079)")
    }

    // MARK: - W1 배선 (private 뷰 함수라 직접 호출 불가 → 소스 잠금)

    /// ⚠️ #filePath는 헬퍼에만 — test 메서드에 매개변수를 두면 XCTest가 실행하지 않는다.
    private func diveMainViewSource(file: StaticString = #filePath) throws -> String {
        let repoRoot = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// `marker`에서 시작해 중괄호 균형이 맞는 첫 블록 본문.
    private func block(after marker: String, in src: String) -> String? {
        guard let start = src.range(of: marker) else { return nil }
        guard let open = src[start.upperBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var i = open
        while i < src.endIndex {
            let c = src[i]
            if c == "{" { depth += 1 }
            if c == "}" { depth -= 1; if depth == 0 { return String(src[open...i]) } }
            i = src.index(after: i)
        }
        return nil
    }

    func testLogFunctionsDelegateToThePureEstimate() throws {
        let src = try diveMainViewSource()
        let sac = try XCTUnwrap(block(after: "private func calculateAverageSAC()", in: src))
        XCTAssertTrue(sac.contains("ScubaLogGasEstimate.averageSAC("), "calculateAverageSAC가 순수 함수로 위임하지 않는다")
        XCTAssertTrue(sac.contains("integratedGasUsedLiters: vm.estimatedGasUsedLiters"))
        XCTAssertTrue(sac.contains("integratedSeconds: vm.lastGasDiveSeconds"))
        XCTAssertFalse(sac.contains("estimateEndPressure"), "SAC이 다시 클램프된 endBar에서 역산된다(F056)")

        let end = try XCTUnwrap(block(after: "private func estimateEndPressure(tankConfig: TankConfig)", in: src))
        XCTAssertTrue(end.contains("ScubaLogGasEstimate.endBar("), "estimateEndPressure가 순수 함수로 위임하지 않는다")
        XCTAssertFalse(src.contains("max(30.0, tankConfig.startBar"), "30 bar 하한이 돌아왔다(F056)")
        XCTAssertFalse(src.contains("let avgSAC = 18.0"), "18 L/min 폴백이 돌아왔다(F055/F079)")
    }

    func testBothRecoverySeedPathsRestoreTheSnapshotBeforeEndingTheDive() throws {
        let src = try diveMainViewSource()
        // 마커는 클로저 여는 중괄호 '앞'에서 끝나야 한다 — 뒤에서 끝나면 첫 `{`가 내부 if 블록이 된다.
        let onDiveEnd = try XCTUnwrap(block(after: "sc.onDiveEnd =", in: src))
        let hold = try XCTUnwrap(block(after: "private func finalizeSensorLostHold()", in: src))
        for (name, body) in [("sc.onDiveEnd", onDiveEnd), ("finalizeSensorLostHold", hold)] {
            let seed = try XCTUnwrap(body.range(of: "adoptPersistedLogAccumulatorsForRecoveredDive()"),
                                     "\(name)의 복구 시드가 로그 누적값을 되살리지 않는다(F057/F079)")
            let firstEnd = try XCTUnwrap(body.range(of: "endDive("), "\(name)에 endDive가 없다")
            XCTAssertLessThan(seed.lowerBound, firstEnd.lowerBound, "\(name): endDive(로그 저장) 뒤에 복원하면 소용없다")
        }
    }

    func testDiveStatePersistenceWritesTheSnapshot() throws {
        let src = try diveMainViewSource()
        let persist = try XCTUnwrap(block(after: "private func persistDiveState()", in: src))
        XCTAssertTrue(persist.contains("DiveSessionStore.scubaLogAccumulators = ScubaLogAccumulators("),
                      "다이브 중 누적값을 영속하지 않는다 — 복구 finalize가 되살릴 것이 없다")
        // 복구 대기·hold 중 vm은 새로 만들어져 0이다 — 그때 쓰면 크래시 직전 스냅샷을 0으로 덮는다.
        XCTAssertTrue(persist.contains("ScubaLogAccumulatorsPersistence.decide("),
                      "스냅샷 쓰기 게이트가 순수 판정을 거치지 않는다")
    }

    // MARK: - 쓰기 게이트 (순수)

    func testSnapshotIsWrittenOnlyDuringALiveDive() {
        typealias P = ScubaLogAccumulatorsPersistence
        XCTAssertEqual(P.decide(isDiving: true, pendingUnderwaterRecovery: false, sensorLostHoldActive: false,
                                diveStartEpoch: 1_780_000_000, sessionStateIsIdle: false), .write)
        // 복구 대기·hold: vm 누적값은 0 — 덮어쓰면 크래시 직전 값이 사라진다. 지우지도 않는다.
        XCTAssertEqual(P.decide(isDiving: false, pendingUnderwaterRecovery: true, sensorLostHoldActive: false,
                                diveStartEpoch: 1_780_000_000, sessionStateIsIdle: false), .keep)
        XCTAssertEqual(P.decide(isDiving: false, pendingUnderwaterRecovery: false, sensorLostHoldActive: true,
                                diveStartEpoch: 1_780_000_000, sessionStateIsIdle: false), .keep)
        XCTAssertEqual(P.decide(isDiving: true, pendingUnderwaterRecovery: true, sensorLostHoldActive: false,
                                diveStartEpoch: 1_780_000_000, sessionStateIsIdle: false), .keep)
        // 시작 시각을 모르면 나중에 어느 다이브의 것인지 판정할 수 없다 → 쓰지 않는다.
        XCTAssertEqual(P.decide(isDiving: true, pendingUnderwaterRecovery: false, sensorLostHoldActive: false,
                                diveStartEpoch: 0, sessionStateIsIdle: false), .keep)
        // endDive → finalize 창(isDiving false, 세션 state는 아직 diving): 로그 저장 전 크래시에 대비해 보존.
        XCTAssertEqual(P.decide(isDiving: false, pendingUnderwaterRecovery: false, sensorLostHoldActive: false,
                                diveStartEpoch: 1_780_000_000, sessionStateIsIdle: false), .keep)
        // 세션이 idle로 마감된 뒤에만 정리.
        XCTAssertEqual(P.decide(isDiving: false, pendingUnderwaterRecovery: false, sensorLostHoldActive: false,
                                diveStartEpoch: 0, sessionStateIsIdle: true), .clear)
    }
}
