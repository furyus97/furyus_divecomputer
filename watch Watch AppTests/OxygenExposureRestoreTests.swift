//
//  OxygenExposureRestoreTests.swift
//  watch Watch AppTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — 업데이트 후 산소 노출 장부 복원(OxygenExposureRestore)과 '데이터 부족' 상태.
//
//  고정하는 것:
//   · 장부가 없으면 무조건 0으로 시작하지 않는다 — 최근 24시간 안에 끝난 스쿠버 로그를 수심 프로파일 + 탱크 O₂로 다시 계산한다.
//   · 다이브 사이는 반감기 90분(모델링 가정)으로 배출한다 — 라이브 장부와 같은 함수다.
//   · 가스 기록이 없거나(공기로 가정하지 않는다) 프로파일이 다이브를 덮지 못하면(크래시 복구 로그) 그 다이브는 다시 계산하지 않는다 —
//     잔류와 24시간 OTU는 '알 수 없음(데이터 부족)'이 되고, 0이 아니다. **그 다이브** 종료 24시간 뒤 다시 앎이 된다 — 뒤 다이브들이
//     연장하지 않는다(리뷰 2026-09-27: 종전에는 마지막 다이브 종료가 기준이라 리브어보드에서 여행 내내 '—'였다).
//   · 24시간보다 먼저 끝난 다이브는 결과에 영향이 없다(모델상 16 반감기 — 초기화 규칙과 같은 경계).
//   · ppO₂는 라이브 알람과 같은 원천(DecoEngine.computePPO2 × DiveCoreEngine.alarmFO2).
//   · 저장소: 키가 없거나 손상되면 '복원 전'(알 수 없음)으로 읽는다. 원격 초기화·퍼지 목록에는 그대로 들어 있다.
//   · 스냅샷 없는 복구 finalize도 같은 규칙 — '알 수 없음'이다(종전: 빈 장부는 빈 채로 — 0 가정).
//
//  watchOS: MainActor 타입(DiveLogStore)을 만지는 테스트는 async다(CLAUDE.md). 테스트 메서드는 인자를 받지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class OxygenExposureRestoreTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_900_000_000)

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

    /// `endedAgo`초 전에 끝난 평탄 프로파일 다이브(2초 샘플 — 워치 저장 간격).
    private func dive(depth: Double, minutes: Double, endedAgo: TimeInterval, o2: Int? = 32,
                      scuba: Bool = true, profileFrom: Double = 0) -> OxygenRestoreDive {
        let duration = minutes * 60
        let end = now.addingTimeInterval(-endedAgo)
        let samples = stride(from: profileFrom, through: duration, by: 2).map {
            OxygenRestoreDive.Sample(seconds: $0, depthMeters: depth)
        }
        return OxygenRestoreDive(start: end.addingTimeInterval(-duration), end: end, durationSeconds: duration,
                                 isScuba: scuba, profile: samples, oxygenPercent: o2)
    }

    // MARK: - 다시 계산

    func testRecentDivesAreRecomputedAndDecayedWithTheNinetyMinuteHalfLife() {
        // EAN32 · 30 m(ppO₂ 1.28) · 40분 두 번, 사이 수면 90분. 두 번째는 60분 전에 끝났다.
        let first = dive(depth: 30, minutes: 40, endedAgo: 60 * 60 + 40 * 60 + 90 * 60)
        let second = dive(depth: 30, minutes: 40, endedAgo: 60 * 60)
        let ledger = OxygenExposureRestore.ledger(from: [second, first], now: now)   // 입력 순서와 무관
        let perDive = 40.0 / 186.0 * 100
        let expectedEnd = perDive * 0.5 + perDive               // 첫 다이브 몫이 90분 반감 + 두 번째
        XCTAssertEqual(ledger.cnsPercent, expectedEnd, accuracy: 1e-6)
        XCTAssertEqual(ledger.cnsAsOf, second.end)
        XCTAssertTrue(ledger.isResidualKnown(at: now))
        XCTAssertEqual(ledger.residualCNS(at: now), expectedEnd * pow(0.5, 60.0 / 90.0), accuracy: 1e-6,
                       "지금까지의 수면 배출도 반감기 90분이어야 한다")
        XCTAssertEqual(ledger.dailyOTU(at: now), 2 * 57.85666656230803, accuracy: 1e-6)
        XCTAssertTrue(ledger.isDailyOTUKnown(at: now))
        XCTAssertFalse(ledger == OxygenExposureLedger(), "최근 다이브가 있는데 빈 장부(0)로 시작했다")
    }

    func testThePpO2ComesFromTheAlarmsSource() {
        let d = dive(depth: 10, minutes: 30, endedAgo: 3600, o2: 99)   // O₂ 40 % 클램프 → 0.8 bar
        let e = OxygenExposureRestore.exposure(d)
        XCTAssertEqual(e?.cnsPercent ?? -1, OxygenToxicity.cnsIncrement(
            ppO2: DecoEngine.computePPO2(depth: 10, fO2: DiveCoreEngine.alarmFO2(tankO2Percent: 99)), seconds: 1800), accuracy: 1e-9)
        XCTAssertEqual(DiveCoreEngine.alarmFO2(tankO2Percent: 99), 0.40, accuracy: 1e-12)
    }

    func testOnlyDivesThatEndedInTheLastTwentyFourHoursCountAndFreediveIsIgnored() {
        let old = dive(depth: 30, minutes: 40, endedAgo: 25 * 3600, o2: nil)            // 데이터 부족이지만 창 밖
        let freedive = dive(depth: 30, minutes: 40, endedAgo: 3600, o2: nil, scuba: false)
        let ledger = OxygenExposureRestore.ledger(from: [old, freedive], now: now)
        XCTAssertTrue(ledger.isResidualKnown(at: now), "24시간 밖·프리다이브 로그가 잔류를 '알 수 없음'으로 만들었다")
        XCTAssertEqual(ledger.residualCNS(at: now), 0)
        XCTAssertTrue(ledger.isDailyOTUKnown(at: now))
        XCTAssertEqual(OxygenExposureRestore.ledger(from: [], now: now), OxygenExposureLedger(), "로그가 없으면 앎 — 잔류 0")

        // 24시간보다 먼저 끝난 다이브는 뒤 다이브의 시작 잔류에도 끼지 않는다 — 지금 시점 기여가 16 반감기 아래(< 0.002 %)라
        //   모델의 초기화 규칙과 같은 경계로 0이다. 창을 넓히면 25시간 전의 데이터 부족 다이브가 지금의 잔류를 '알 수 없음'으로 만든다.
        let recent = dive(depth: 30, minutes: 40, endedAgo: 3600)
        let chained = OxygenExposureRestore.ledger(from: [old, recent], now: now)
        XCTAssertTrue(chained.isResidualKnown(at: now), "24시간 밖의 다이브가 최근 다이브의 잔류를 '알 수 없음'으로 만들었다")
        XCTAssertEqual(chained.residualCNS(at: now), 40.0 / 186.0 * 100 * pow(0.5, 60.0 / 90.0), accuracy: 1e-6)
    }

    // MARK: - 데이터 부족

    func testMissingGasIsNotGuessedAsAir() {
        let d = dive(depth: 30, minutes: 40, endedAgo: 3600, o2: nil)
        XCTAssertEqual(OxygenExposureRestore.verdict(d), .missingGas)
        XCTAssertNil(OxygenExposureRestore.exposure(d), "가스 기록이 없는 로그를 공기로 가정해 계산했다")
        let ledger = OxygenExposureRestore.ledger(from: [d], now: now)
        XCTAssertFalse(ledger.isResidualKnown(at: now), "데이터가 없는 로그를 0으로 가정했다 — '알 수 없음'이어야 한다")
        XCTAssertFalse(ledger.isDailyOTUKnown(at: now))
        XCTAssertTrue(ledger.isResidualKnown(at: d.end.addingTimeInterval(24 * 3600)), "24시간 뒤에는 모델상 0 — 다시 앎")
        XCTAssertTrue(ledger.isDailyOTUKnown(at: d.end.addingTimeInterval(24 * 3600)))
    }

    func testProfilesThatDoNotCoverTheDiveAreInsufficient() {
        var empty = dive(depth: 30, minutes: 40, endedAgo: 3600)
        empty.profile = []
        XCTAssertEqual(OxygenExposureRestore.verdict(empty), .insufficientProfile, "크래시 복구 로그(빈 버퍼)")
        let lateStart = dive(depth: 30, minutes: 40, endedAgo: 3600, profileFrom: 900)      // 재개 이후 샘플만
        XCTAssertEqual(OxygenExposureRestore.verdict(lateStart), .insufficientProfile)
        var truncated = dive(depth: 30, minutes: 40, endedAgo: 3600)
        truncated.profile = truncated.profile.filter { $0.seconds <= 1800 }                  // 앞 30분만
        XCTAssertEqual(OxygenExposureRestore.verdict(truncated), .insufficientProfile)
        var gap = dive(depth: 30, minutes: 40, endedAgo: 3600)
        gap.profile = gap.profile.filter { $0.seconds < 600 || $0.seconds > 1000 }           // 400초 구멍
        XCTAssertEqual(OxygenExposureRestore.verdict(gap), .insufficientProfile)
        var nan = dive(depth: 30, minutes: 40, endedAgo: 3600)
        nan.profile = nan.profile.map { OxygenRestoreDive.Sample(seconds: $0.seconds, depthMeters: .nan) }
        XCTAssertEqual(OxygenExposureRestore.verdict(nan), .insufficientProfile)

        XCTAssertEqual(OxygenExposureRestore.verdict(dive(depth: 30, minutes: 40, endedAgo: 3600)), .recomputable)
        XCTAssertEqual(OxygenExposureRestore.verdict(dive(depth: 30, minutes: 40, endedAgo: 3600, profileFrom: 60)), .recomputable,
                       "첫 샘플이 2분 안이면 다이브를 덮는다")
    }

    /// 데이터 부족 다이브 **뒤**의 다이브는 다시 계산할 수 있어도 잔류가 하한일 뿐이다 — **그 다이브 종료 24시간까지** '알 수 없음'.
    func testAnInsufficientDiveMakesEveryLaterResidualUnknown() {
        let unknown = dive(depth: 30, minutes: 40, endedAgo: 4 * 3600, o2: nil)
        let later = dive(depth: 30, minutes: 40, endedAgo: 3600)
        let ledger = OxygenExposureRestore.ledger(from: [unknown, later], now: now)
        XCTAssertFalse(ledger.isResidualKnown(at: now))
        XCTAssertEqual(ledger.residualCNS(at: now), 40.0 / 186.0 * 100 * pow(0.5, 60.0 / 90.0), accuracy: 1e-6,
                       "하한은 아는 부분(다시 계산한 두 번째 다이브)이다")
        XCTAssertTrue(ledger.isResidualKnown(at: later.end.addingTimeInterval(24 * 3600)))
        // 리뷰(2026-09-27): 만료 기준은 데이터가 부족했던 다이브다 — 뒤 다이브(later)의 종료가 만료를 밀지 않는다.
        XCTAssertFalse(ledger.isResidualKnown(at: unknown.end.addingTimeInterval(24 * 3600 - 1)))
        XCTAssertTrue(ledger.isResidualKnown(at: unknown.end.addingTimeInterval(24 * 3600)),
                      "뒤 다이브가 '알 수 없음'의 만료를 연장했다 — 모델상 이미 0인 기여 때문에 그 다이브의 기록이 사라진다")
        XCTAssertEqual(ledger.cnsUnknownUntil, unknown.end.addingTimeInterval(24 * 3600))
        XCTAssertFalse(ledger.isDailyOTUKnown(at: now))
        XCTAssertTrue(ledger.isDailyOTUKnown(at: unknown.end.addingTimeInterval(24 * 3600)),
                      "모르는 OTU는 그 다이브가 24시간 창을 벗어나면 앎이다")

        // 그 뒤 다이브의 시작 상태도 '알 수 없음'을 이어받는다 — 로그의 종료 CNS는 nil로 남는다.
        let next = ledger.startingDive(at: now)
        XCTAssertFalse(next.residualKnown)
        XCTAssertNil(next.loggableEndCNSPercent)
    }

    /// 리뷰(2026-09-27) — 리브어보드: 데이터 부족 다이브 U 뒤로 24시간 안쪽 간격의 다이브가 이어진다. '알 수 없음'은 **U 종료 + 24시간**에
    ///   풀려야 한다. 종전(마지막 다이브 종료가 기준)에는 다이브마다 만료가 하루씩 밀려 여행 내내 '—', 모든 로그의 종료 CNS가 nil이었다.
    ///   라이브 장부 경로(recordingDiveEnd)와 업데이트 복원 경로(OxygenExposureRestore.ledger)가 같은 답을 낸다.
    func testUnknownnessExpiresTwentyFourHoursAfterTheInsufficientDiveEvenWhenDivesChain() {
        let d0 = now.addingTimeInterval(-3 * 24 * 3600)
        func at(_ hours: Double) -> Date { d0.addingTimeInterval(hours * 3600) }
        func restoreDive(start: Double, end: Double, o2: Int?) -> OxygenRestoreDive {
            let duration = (end - start) * 3600
            return OxygenRestoreDive(start: at(start), end: at(end), durationSeconds: duration, isScuba: true,
                                     profile: stride(from: 0, through: duration, by: 2).map { .init(seconds: $0, depthMeters: 30) },
                                     oxygenPercent: o2)
        }
        let u = (start: 9.0 + 10.0 / 60, end: 10.0)          // 1일차 10:00에 끝난 데이터 부족 다이브
        let expiry = at(u.end + 24)                           // 2일차 10:00
        // (시작, 종료, 시작 시점에 잔류를 아는가) — 1일차 13:00 · 2일차 09:00 · 2일차 12:00 · 2일차 15:00
        let table: [(start: Double, end: Double, knownAtStart: Bool)] = [
            (13, 13 + 50.0 / 60, false),
            (33, 33 + 50.0 / 60, false),
            (36, 36 + 50.0 / 60, true),
            (39, 39 + 50.0 / 60, true),
        ]

        // 라이브 장부 경로
        var ledger = OxygenExposureLedger().recordingUnknownDive(start: at(u.start), end: at(u.end))
        for row in table {
            let start = ledger.startingDive(at: at(row.start))
            XCTAssertEqual(start.residualKnown, row.knownAtStart, "\(row.start)시 시작 다이브의 잔류 앎")
            let state = start.advanced(ppO2: 1.28, seconds: (row.end - row.start) * 3600)
            XCTAssertEqual(state.loggableEndCNSPercent == nil, !row.knownAtStart,
                           "\(row.start)시 다이브의 로그 종료 CNS — U 종료 24시간 뒤에는 기록돼야 한다")
            ledger = ledger.recordingDiveEnd(at: at(row.end), state: state)
            XCTAssertEqual(ledger.cnsUnknownUntil, row.knownAtStart ? nil : expiry,
                           "\(row.start)시 다이브의 종료가 '알 수 없음'의 만료를 옮겨 싣지 않고 바꿨다(연장·삭제)")
        }

        // 업데이트 복원 경로 — 2일차 09:50 직후(U 종료 23시간 55분 뒤)에 장부가 없어 로그로 다시 계산한다.
        let restoredAt = at(33 + 55.0 / 60)
        let restored = OxygenExposureRestore.ledger(from: [restoreDive(start: u.start, end: u.end, o2: nil),
                                                           restoreDive(start: 13, end: 13 + 50.0 / 60, o2: 32),
                                                           restoreDive(start: 33, end: 33 + 50.0 / 60, o2: 32)],
                                                    now: restoredAt)
        XCTAssertFalse(restored.isResidualKnown(at: restoredAt))
        XCTAssertEqual(restored.cnsUnknownUntil, expiry, "복원 경로가 뒤 다이브 종료로 만료를 밀었다")
        XCTAssertTrue(restored.isResidualKnown(at: expiry))
    }

    // MARK: - 스냅샷 없는 복구 finalize

    /// **의도적으로 바꾼 동작**(종전 고정값: '빈 장부는 비어 있는 채로 남는다' · '시작 시점 잔류를 붙잡는다') — 값을 모르는 다이브는
    ///   0으로 가정하지 않고 '알 수 없음'이다(오너 결정 §3). 하한은 종전 규칙대로 시작 시점 잔류를 크레딧 없이 붙잡는다.
    func testUnknownDiveIsInsufficientDataNotZero() {
        let end = now
        let empty = OxygenExposureLedger().recordingUnknownDive(start: end.addingTimeInterval(-2400), end: end)
        XCTAssertEqual(empty.cnsUnknownUntil, end.addingTimeInterval(24 * 3600), "값을 모르는 다이브 뒤의 빈 장부가 '잔류 0'으로 남았다")
        XCTAssertFalse(empty.isResidualKnown(at: end.addingTimeInterval(3600)))
        XCTAssertEqual(empty.otuUnknownUntil, end.addingTimeInterval(24 * 3600))
        XCTAssertTrue(empty.isResidualKnown(at: end.addingTimeInterval(24 * 3600)))

        let held = OxygenExposureLedger(cnsPercent: 60, cnsAsOf: end.addingTimeInterval(-4 * 3600))
            .recordingUnknownDive(start: end.addingTimeInterval(-4 * 3600 + 90 * 60), end: end)
        XCTAssertEqual(held.cnsPercent, 30, accuracy: 1e-9, "하한은 시작 시점 잔류를 크레딧 없이 붙잡는다")
        XCTAssertEqual(held.cnsAsOf, end)
        XCTAssertEqual(held.cnsUnknownUntil, end.addingTimeInterval(24 * 3600))
    }

    // MARK: - 저장소 · 배선

    func testMissingOrCorruptStoreReadsAsUnrestoredAndNeedsRestore() {
        let d = UserDefaults.standard
        let key = DiveSessionStore.Key.oxygenExposureLedgerJSON.rawValue
        let saved = d.object(forKey: key)
        defer { saved == nil ? d.removeObject(forKey: key) : d.set(saved, forKey: key) }

        d.removeObject(forKey: key)
        XCTAssertTrue(DiveSessionStore.oxygenExposureLedgerNeedsRestore)
        XCTAssertEqual(DiveSessionStore.oxygenExposureLedger, .unrestored, "없는 장부를 빈 장부(잔류 0)로 읽었다")
        XCTAssertFalse(DiveSessionStore.oxygenExposureLedger.isResidualKnown(at: now))
        XCTAssertFalse(DiveSessionStore.oxygenExposureLedger.isDailyOTUKnown(at: now))

        d.set("{not json", forKey: key)
        XCTAssertTrue(DiveSessionStore.oxygenExposureLedgerNeedsRestore)
        XCTAssertEqual(DiveSessionStore.oxygenExposureLedger, .unrestored, "손상된 장부를 잔류 0으로 읽었다")

        DiveSessionStore.oxygenExposureLedger = OxygenExposureLedger(cnsPercent: 12, cnsAsOf: now)
        XCTAssertFalse(DiveSessionStore.oxygenExposureLedgerNeedsRestore)
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains(key), "퍼지·원격 초기화 목록에서 빠졌다")
    }

    func testRestoreIsWiredAtConfigureAndBeforeTheDiveStartSeed() throws {
        let store = compact(try source("watch Watch App/DiveLogStore.swift"))
        let configure = try XCTUnwrap(store.range(of: "func configure(modelContext: ModelContext) {"))
        // 통합 w1 — **의도적으로 바꾼 고정값**: 시간대 레인이 같은 자리(loadLastDive 뒤·flush 앞)에 2.2 이전 레코드의 시간대
        //   1회 고정(stampLegacyRecordTimeZones)을 넣어 두 호출이 이웃하게 됐다. 계약 — configure 안에서 loadLastDive 뒤,
        //   백업 flush 앞에 복원한다(복원은 저장 대기 목록을 인자로 받는다) — 은 그대로이고, 인접 문자열 대신 구간으로 본다.
        let load = try XCTUnwrap(store.range(of: "loadLastDive()", range: configure.upperBound..<store.endIndex))
        let flush = try XCTUnwrap(store.range(of: "if !pendingSaves.isEmpty {", range: load.upperBound..<store.endIndex))
        XCTAssertNotNil(store[load.upperBound..<flush.lowerBound].range(of: "restoreOxygenLedgerIfNeeded()"),
                        "configure가 장부를 복원하지 않는다 — 업데이트한 워치가 잔류 0으로 시작한다")
        XCTAssertLessThan(configure.lowerBound, load.lowerBound)
        XCTAssertTrue(store.contains("guard DiveSessionStore.oxygenExposureLedgerNeedsRestore, let context = modelContext else { return false }"),
                      "복원이 멱등이 아니거나 컨텍스트 없이 '레코드 없음'을 사실로 쓴다")
        // 리뷰(2026-09-27) — **의도적으로 바꾼 고정값**: 복원 계산이 fetch 실패를 주입할 수 있는 정적 함수(restoredOxygenLedger)로
        //   옮겨 가 저장 대기 목록을 인자(pending)로 받는다. 인스턴스 경로가 pendingSaves를 넘기는지도 함께 본다.
        XCTAssertTrue(store.contains("dives += pending.filter { !persistedIDs.contains($0.id) }.map(Self.oxygenRestoreDive(from:))"),
                      "저장 대기 중인 다이브를 빠뜨린다 — 그 다이브를 0으로 가정하는 셈이다")
        XCTAssertTrue(store.contains("Self.restoredOxygenLedger(now: now, pending: pendingSaves, fetchRecordsEndedAfter:"),
                      "인스턴스 복원이 저장 대기 목록을 넘기지 않는다")
        XCTAssertTrue(store.contains("oxygenPercent: record.tankConfig?.oxygenPercent"), "가스 기록이 없을 때 기본값(공기)을 쓴다")

        let view = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(view.contains("DiveLogStore.shared.restoreOxygenLedgerIfNeeded() vm.oxygenLedger = DiveSessionStore.oxygenExposureLedger vm.oxygenExposure = vm.oxygenLedger.startingDive(at: Date())"),
                      "다이브 시작이 장부를 읽기 전에 복원하지 않는다")
    }

    /// 리뷰(2026-09-27): SwiftData fetch가 실패하면 아무것도 쓰지 않는다 — 실패한 fetch의 '레코드 없음'은 사실이 아니다. 종전에는
    ///   `try? … ?? []`가 그 실패를 '최근 다이브 없음'으로 바꿔 잔류 0·앎 장부를 저장했고, 키가 생겨 다시 복원하지도 않았다.
    func testAFailedFetchWritesNothingSoTheLedgerStaysUnrestoredAndIsRetried() async throws {
        struct FetchFailure: Error {}
        XCTAssertNil(DiveLogStore.restoredOxygenLedger(now: now, pending: [], fetchRecordsEndedAfter: { _ in throw FetchFailure() }),
                     "fetch 실패를 '최근 다이브 없음'으로 바꿨다 — 잔류 0·앎 장부가 저장되고 다시 복원하지 않는다")

        var asked: Date?
        let empty = DiveLogStore.restoredOxygenLedger(now: now, pending: [], fetchRecordsEndedAfter: { since in asked = since; return [] })
        XCTAssertEqual(empty, OxygenExposureLedger(), "성공한 fetch의 '레코드 없음'은 사실이다 — 앎·잔류 0")
        XCTAssertEqual(asked, now.addingTimeInterval(-24 * 3600), "창이 최근 24시간이 아니다")

        let start = now.addingTimeInterval(-3000)
        let rec = DiveLogRecord(date: start, startTime: start, endTime: now.addingTimeInterval(-600), duration: 2400, diveMode: "scuba",
                                maxDepth: 30, avgDepth: 30, temperature: 22, maxAscentRate: 9, ndlMin: 20,
                                depthSamples: stride(from: 0.0, through: 2400, by: 2).map { DepthSampleRecord(timestamp: $0, depth: 30) },
                                tankConfig: TankConfig(tankType: .nitrox, oxygenPercent: 32))
        let restored = try XCTUnwrap(DiveLogStore.restoredOxygenLedger(now: now, pending: [], fetchRecordsEndedAfter: { _ in [rec] }))
        XCTAssertTrue(restored.isResidualKnown(at: now))
        XCTAssertEqual(restored.cnsPercent, 40.0 / 186.0 * 100, accuracy: 1e-6, "가져온 레코드로 다시 계산하지 않았다")

        // 배선: 인스턴스 경로는 nil이면 쓰지 않고 false — 저장소 키가 없는 채로 남아 다음 기회에 다시 복원한다.
        let store = compact(try source("watch Watch App/DiveLogStore.swift"))
        let fn = try XCTUnwrap(store.range(of: "func restoreOxygenLedgerIfNeeded(now: Date = Date()) -> Bool {"))
        let next = try XCTUnwrap(store.range(of: "static func restoredOxygenLedger(", range: fn.upperBound..<store.endIndex))
        let body = String(store[fn.upperBound..<next.lowerBound])
        let guardRange = try XCTUnwrap(body.range(of: "guard let ledger = Self.restoredOxygenLedger("),
                                       "복원 결과가 nil(fetch 실패)이어도 쓴다")
        let bail = try XCTUnwrap(body.range(of: "return false }", range: guardRange.upperBound..<body.endIndex))
        let write = try XCTUnwrap(body.range(of: "DiveSessionStore.oxygenExposureLedger = ledger"))
        XCTAssertLessThan(bail.lowerBound, write.lowerBound, "fetch 실패 분기가 쓰기보다 뒤다")
        XCTAssertEqual(body.components(separatedBy: "DiveSessionStore.oxygenExposureLedger =").count - 1, 1,
                       "복원 경로가 장부를 두 곳에서 쓴다 — fetch 실패 분기에서 대체 장부를 쓰는 셈이다")
        XCTAssertFalse(body.contains("try?"), "복원 fetch의 실패를 다시 삼킨다")
        let core = String(store[next.lowerBound...].prefix(700))
        XCTAssertTrue(core.contains("} catch { return nil }"), "정적 복원이 fetch 실패를 nil로 돌려주지 않는다")
    }

    /// 레코드 → 입력 변환: 2초 수심 샘플이 우선, 없으면(보존 정리) 1 Hz 경로 수심, 탱크가 없으면 가스 nil.
    func testRecordAdapterPrefersDepthSamplesAndNeverInventsAGas() async {
        let start = now.addingTimeInterval(-3000)
        let rec = DiveLogRecord(date: start, startTime: start, endTime: now, duration: 2400, diveMode: "scuba",
                                maxDepth: 30, avgDepth: 25, temperature: 22, maxAscentRate: 9, ndlMin: 20,
                                depthSamples: [DepthSampleRecord(timestamp: 0, depth: 1), DepthSampleRecord(timestamp: 2, depth: 3)],
                                tankConfig: TankConfig(tankType: .nitrox, oxygenPercent: 32))
        let input = DiveLogStore.oxygenRestoreDive(from: rec)
        XCTAssertEqual(input.profile.map(\.depthMeters), [1, 3])
        XCTAssertEqual(input.oxygenPercent, 32)
        XCTAssertEqual(input.durationSeconds, 2400)
        XCTAssertTrue(input.isScuba)

        let noTank = DiveLogRecord(date: start, startTime: start, endTime: now, duration: 2400, diveMode: "scuba",
                                   maxDepth: 30, avgDepth: 25, temperature: 22, maxAscentRate: 9, ndlMin: 20)
        XCTAssertNil(DiveLogStore.oxygenRestoreDive(from: noTank).oxygenPercent, "탱크 기록이 없는 레코드에 가스를 지어냈다")
        let freedive = DiveLogRecord(date: start, startTime: start, endTime: now, duration: 600, diveMode: DiveMode.freedive.rawValue,
                                     maxDepth: 20, avgDepth: 0, temperature: 22, maxAscentRate: 0, ndlMin: 99)
        XCTAssertFalse(DiveLogStore.oxygenRestoreDive(from: freedive).isScuba)
    }
}
