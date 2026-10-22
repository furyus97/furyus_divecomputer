//
//  WaterLockReleaseRealDeviceTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-25, 오너 실기기 보고) — 두 결함의 계약.
//
//   1. "Ready에서 워터락을 풀면 종료돼야 하는데 워터락이 풀리지 않는다."
//      · b428d49b(빌드 150)가 Ready 종료 판정을 `waterLockOn || inWater`로 바꿨다. 한 번 선 뒤 DidEnd 전까지 내려가지
//        않는 `.submerged` 증거(수면에 떠 있거나 젖은 워치)가 크라운 해제를 '물속'으로 뒤집어 0 m idle 계기에 가뒀고,
//        시간 초과에서는 앱이 직접 건 Ready 워터락을 물 신호로 읽어 물기 없는 수면에서도 잠긴 idle 계기에 가뒀다.
//        그 뒤 해제에 반응하는 코드가 없었다. 게다가 종전 감시는 OS가 아니라 앱 플래그를 읽었다.
//   2. "수면에서 (물에 들어가지 않고) 다이빙 모드에 들어간 뒤 워터락을 풀면 다이빙이 끝나야 하는데 안 끝난다."
//      · ScubaSurfaceEndPolicy R3가 입수 이력이 없는 다이브를 무판정으로 두었다. 갑판 수동 시작(Ready에서 액션 버튼
//        두 번째 누름)은 hasSubmergedThisDive == false라 해제가 조용히 버려졌다.
//   공통: 화면 안내가 해제 제스처를 '돌리기'로 가르쳤다 — watchOS 9+는 길게 누르기다(WaterLockGestureStringTests).
//
//  이 파일은 순수 판정(표)과 배선(소스)을 함께 고정한다. 시뮬레이터에는 시스템 워터락도 CM도 없다.
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만). @MainActor 객체를 만드는 메서드는 async다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class WaterLockReleaseRealDeviceTests: XCTestCase {

    private typealias Policy = ScubaSurfaceEndPolicy
    private let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000)

    // MARK: - 소스 헬퍼

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 입수 전 물 밖 증거 (128칸 전수)

    func testPreEntryDryEvidenceTruthTableIsExhaustive() {
        let ages: [TimeInterval] = [-0.1, 0, 5.0, 5.001]
        let depths: [Double] = [0, 1.2, 1.201, .nan]
        var total = 0, trues = 0
        for tracking in [false, true] {
            for onset in [false, true] {
                for began in [false, true] {
                    for age in ages {
                        for depth in depths {
                            total += 1
                            let r = ScubaSurfaceExitEvidence.isPreEntryDry(.init(
                                trackingEnabled: tracking, secondsSinceNotSubmergedReport: age,
                                submersionBeganThisDive: began, exitOnsetOpen: onset, depthAtExitOnset: depth))
                            let label = "(tracking \(tracking), onset \(onset), began \(began), age \(age), depth \(depth))"
                            if r {
                                trues += 1
                                XCTAssertTrue(tracking && onset && !began, "추적·onset·'DidBegin 없음' 중 하나가 거짓인데 물 밖이다 \(label)")
                                XCTAssertTrue(age == 0 || age == 5.0, "5 s 경계·음수 나이 \(label)")
                                XCTAssertTrue(depth == 0 || depth == 1.2, "1.2 m 경계·NaN \(label)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(total, 128)
        XCTAssertEqual(trues, 4, "참인 칸은 정확히 4개(모든 조건 참 × 나이 {0, 5} × 수심 {0, 1.2})")
    }

    func testPreEntryDryEvidenceRefusesAfterAnySubmersion() {
        XCTAssertTrue(ScubaSurfaceExitEvidence.isPreEntryDry(.init(
            trackingEnabled: true, secondsSinceNotSubmergedReport: 1, submersionBeganThisDive: false,
            exitOnsetOpen: true, depthAtExitOnset: 0)))
        XCTAssertFalse(ScubaSurfaceExitEvidence.isPreEntryDry(.init(
            trackingEnabled: true, secondsSinceNotSubmergedReport: 1, submersionBeganThisDive: true,
            exitOnsetOpen: true, depthAtExitOnset: 0)),
                       "이번 다이브에 DidBegin이 있었는데 입수 전 증거가 섰다 — 물에 들어갔다 나온 다이브는 DidEnd 경로가 맡는다")
    }

    // MARK: - 정책: 입수 이력이 없는 다이브

    private func input(submerged: Bool = false, edge: Bool = false, osLocked: Bool = true, armedAt: Date? = nil,
                       depth: Double = 0.3, evidence: Bool = false, atLive: Bool = false,
                       credit: TimeInterval = 0, preEntry: Bool = false, deco: Bool = false,
                       hold: Bool = false, recovery: Bool = false) -> Policy.Input {
        Policy.Input(now: t0, isDiving: true, isDiveEnding: false, hasSubmergedThisDive: submerged,
                     sensorLostHoldActive: hold, pendingUnderwaterRecovery: recovery,
                     unlockEdgePending: edge, osIsLocked: osLocked, unlockArmedAt: armedAt,
                     calcDepth: depth, outOfWaterEvidence: evidence, atLiveSurface: atLive,
                     outOfWaterCreditSeconds: credit, preEntryDryEvidence: preEntry, decoRequired: deco)
    }

    /// 버그 2 — 갑판 수동 시작 뒤 크라운 해제가 다이브를 끝낸다.
    func testDeckStartedDiveEndsOnUnlockWithDryEvidence() {
        let out = Policy.decide(input(edge: true, osLocked: false, depth: 0.0, preEntry: true))
        XCTAssertEqual(out.unlock, .end, "물에 들어가지 않은 다이브의 해제가 버려졌다 — 오너 실기기 보고 버그 2")
        XCTAssertEqual(out.endReason, .waterLockReleased)
    }

    func testDeckStartedDiveNamedRows() {
        // 증거 없이 수면처럼 보이기만 하면(atLiveSurface) 끝내지 않고 무장만 한다.
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, atLive: true)).unlock, .armed,
                       "입수 이력 없는 다이브에서 atLiveSurface가 종료 근거가 됐다 — 입수 전 keep-alive가 '수면'으로 보일 뿐이다")
        // 수심 가드: 깊거나 NaN이면 거부하고 무장하지 않는다.
        for d in [1.21, Double.nan] {
            let out = Policy.decide(input(edge: true, osLocked: false, depth: d, preEntry: true))
            XCTAssertEqual(out.unlock, .refused(.depthAtUnlock), "수심 \(d)")
            XCTAssertNil(out.unlockArmedAt, "깊은 해제가 무장됐다 (수심 \(d))")
        }
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, depth: 1.2, preEntry: true)).unlock, .end, "1.2 m 경계")
        // 감압 의무는 거부.
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, preEntry: true, deco: true)).unlock,
                       .refused(.decoObligation))
        // 무장 창 안에서 증거가 오면 종료, 창이 지나면 거부, 재잠금이면 무장 취소.
        XCTAssertEqual(Policy.decide(input(osLocked: false, armedAt: t0.addingTimeInterval(-4), preEntry: true)).unlock, .end)
        XCTAssertEqual(Policy.decide(input(osLocked: false, armedAt: t0.addingTimeInterval(-10.01))).unlock, .refused(.windowExpired))
        let relocked = Policy.decide(input(osLocked: true, armedAt: t0.addingTimeInterval(-4), preEntry: true))
        XCTAssertEqual(relocked.unlock, .none)
        XCTAssertNil(relocked.unlockArmedAt, "재잠금이 무장을 취소하지 않았다")
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: true)).unlock, .refused(.reLockedBeforeSurfaceEvidence))
        // 일반 물 밖 증거(DidEnd 경로 — 얕게 담갔다 나온 경우)도 입수 이력 없는 다이브의 수면 증거다.
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, evidence: true)).unlock, .end)
        // hold·복구 대기는 가장 먼저 거부.
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, preEntry: true, hold: true)).unlock, .refused(.sensorLostHold))
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, preEntry: true, recovery: true)).unlock, .refused(.underwaterRecovery))
    }

    /// (B) 물 밖 2분은 입수 이력이 있는 다이브에만 — 갑판 3분 유예(preEntryAbortSec)는 FSM이 지킨다.
    func testOutOfWaterTimeoutNeverFiresForADeckStartedDive() {
        XCTAssertEqual(Policy.decide(input(evidence: true, credit: 500, preEntry: true)).outOfWater, .none,
                       "입수 이력 없는 다이브에서 (B)가 발화했다 — 갑판 수동 시작의 3분 유예를 깬다")
        XCTAssertEqual(Policy.decide(input(submerged: true, evidence: true, credit: 500)).outOfWater, .end,
                       "입수 이력 있는 다이브의 (B)가 사라졌다")
    }

    /// 입수 이력이 있는 다이브는 입수 전 증거를 읽지 않는다 — 종전 판정 그대로.
    func testPreEntryEvidenceDoesNotLeakIntoSubmergedDives() {
        XCTAssertEqual(Policy.decide(input(submerged: true, edge: true, osLocked: false, preEntry: true)).unlock, .armed,
                       "입수 이력 있는 다이브가 입수 전 증거로 끝났다 — DidEnd 없는 수면 증거가 새어 들었다")
        XCTAssertEqual(Policy.decide(input(submerged: true, edge: true, osLocked: false, atLive: true)).unlock, .end,
                       "입수 이력 있는 다이브의 atLiveSurface 종료가 사라졌다")
    }

    /// 전수: 입수 이력 없는 다이브의 종료는 정확히 `(엣지 ∨ 유효 무장) ∧ 얕음 ∧ (입수 전 증거 ∨ 물 밖 증거) ∧ ¬감압`이고,
    ///   atLiveSurface는 결과를 바꾸지 않으며, (B)는 발화하지 않는다.
    func testDeckStartedDiveEndConditionIsExact() {
        let depths: [Double] = [0.3, 1.2, 1.21, .nan]
        let armed: [Date?] = [nil, t0.addingTimeInterval(-4)]
        var cells = 0, ends = 0
        for edge in [false, true] {
            for osLocked in [false, true] {
                for depth in depths {
                    for preEntry in [false, true] {
                        for evidence in [false, true] {
                            for deco in [false, true] {
                                for armedAt in armed {
                                    var results: [Policy.Output] = []
                                    for atLive in [false, true] {
                                        results.append(Policy.decide(input(edge: edge, osLocked: osLocked, armedAt: armedAt,
                                                                           depth: depth, evidence: evidence, atLive: atLive,
                                                                           credit: 500, preEntry: preEntry, deco: deco)))
                                    }
                                    cells += 1
                                    let label = "(edge \(edge), locked \(osLocked), depth \(depth), preEntry \(preEntry), evidence \(evidence), deco \(deco), armed \(armedAt != nil))"
                                    XCTAssertEqual(results[0], results[1], "atLiveSurface가 입수 이력 없는 다이브의 결과를 바꿨다 \(label)")
                                    let shallow = depth.isFinite && depth <= 1.2
                                    let validArm = armedAt != nil && !osLocked
                                    let expectEnd = (edge || validArm) && shallow && (preEntry || evidence) && !deco
                                    let out = results[0]
                                    XCTAssertEqual(out.endReason == .waterLockReleased, expectEnd, "종료 조건 불일치 \(label)")
                                    XCTAssertEqual(out.outOfWater, .none, "입수 이력 없는 다이브에서 (B) \(label)")
                                    if expectEnd { ends += 1 }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(cells, 256)
        XCTAssertGreaterThan(ends, 0)
    }

    // MARK: - 센서 매니저: DidBegin 래치와 입수 전 증거

    func testSensorManagerPreEntryEvidenceFollowsCMReports() async throws {
        let sm = DiveSensorManager()
        sm.setDiveActive(true)
        sm.setScubaSurfaceExitTracking(true)
        func measure(_ depth: Double?, _ state: CMDepthLimitState) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state,
                                                                  maximumDepthMeters: 6, measuredAt: Date()))
        }
        func waitFor(_ condition: @autoclosure () -> Bool) async throws {
            for _ in 0..<100 where !condition() {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        XCTAssertFalse(sm.scubaPreEntryDryEvidence, "CM 보고가 한 번도 없는데 입수 전 증거가 섰다 — 침묵은 증거가 아니다")
        measure(nil, .notSubmerged)
        XCTAssertTrue(sm.scubaPreEntryDryEvidence, "갑판에서 깊이 없는 .notSubmerged가 왔는데 입수 전 증거가 없다 — 버그 2")
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "입수 전 증거가 DidEnd를 요구하는 일반 물 밖 증거까지 세웠다")

        measure(0.4, .submergedShallow)
        XCTAssertFalse(sm.scubaPreEntryDryEvidence, "잠김 측정 뒤에도 입수 전 증거가 남았다")
        measure(nil, .notSubmerged)
        XCTAssertTrue(sm.scubaPreEntryDryEvidence, "다시 물 밖 측정이 왔는데 onset이 열리지 않았다")

        NotificationCenter.default.post(name: .WaterSubmersionDidBegin, object: nil)
        try await waitFor(!sm.scubaPreEntryDryEvidence)
        XCTAssertFalse(sm.scubaPreEntryDryEvidence, "DidBegin 뒤에도 입수 전 증거가 남았다")
        measure(nil, .notSubmerged)
        XCTAssertFalse(sm.scubaPreEntryDryEvidence, "DidBegin이 있었던 다이브에서 물 밖 측정 하나로 입수 전 증거가 다시 섰다 — 래치가 없다")

        sm.setDiveActive(true)   // 새 다이브 — 래치는 다이브 단위다
        measure(nil, .notSubmerged)
        XCTAssertTrue(sm.scubaPreEntryDryEvidence, "새 다이브에서 DidBegin 래치가 리셋되지 않았다")

        sm.setScubaSurfaceExitTracking(false)
        XCTAssertFalse(sm.scubaPreEntryDryEvidence, "추적이 꺼졌는데(프리다이브) 입수 전 증거가 선다")
    }

    // MARK: - 배선: 정책 입력

    func testPolicyReceivesPreEntryEvidenceFromTheSensorManager() throws {
        let main = try source("DiveMainView.swift")
        let code = compact(main)
        XCTAssertTrue(code.contains("let surfacePreEntryDryEvidence = sensorManager.scubaPreEntryDryEvidence"))
        XCTAssertTrue(code.contains("preEntryDryEvidence: surfacePreEntryDryEvidence, decoRequired: decoRequired))"),
                      "정책에 입수 전 증거가 들어가지 않는다 — 갑판 수동 시작 뒤 해제가 다시 버려진다")
        let sensor = compact(try source("DiveSensorManager.swift"))
        XCTAssertTrue(sensor.contains("self.submersionBeganThisDive = true"), "DidBegin이 래치를 세우지 않는다")
        XCTAssertEqual(sensor.components(separatedBy: "submersionBeganThisDive = false").count - 1, 3,
                       "래치를 내리는 곳은 선언·setDiveActive(true)·hardResetDiveSession 세 곳이어야 한다")
    }

    // MARK: - Ready: 원인별 종료와 OS 레벨 해제

    func testReadyEndCauseTable() {
        typealias M = UnderwaterAutoMount
        for lock in [false, true] {
            for water in [false, true] {
                XCTAssertEqual(M.staysInDiveView(cause: .crownUnlock, waterLockOn: lock, inWater: water), lock,
                               "크라운 해제는 OS 재잠금일 때만 남는다 (lock \(lock), water \(water)) — b428d49b 결함")
                XCTAssertEqual(M.staysInDiveView(cause: .cancelButton, waterLockOn: lock, inWater: water), lock,
                               "취소 버튼 (lock \(lock), water \(water))")
                XCTAssertEqual(M.staysInDiveView(cause: .timeout, waterLockOn: lock, inWater: water), lock || water,
                               "시간 초과는 종전 규칙 (lock \(lock), water \(water))")
            }
        }
    }

    func testUserMayEndReadyOnlyAtTheSurface() {
        XCTAssertTrue(UnderwaterAutoMount.userMayEndReady(calcDepth: 0))
        XCTAssertTrue(UnderwaterAutoMount.userMayEndReady(calcDepth: 1.2))
        XCTAssertFalse(UnderwaterAutoMount.userMayEndReady(calcDepth: 1.201))
        XCTAssertFalse(UnderwaterAutoMount.userMayEndReady(calcDepth: .nan), "NaN은 깊은 것으로 본다")
        XCTAssertFalse(UnderwaterAutoMount.userMayEndReady(calcDepth: .infinity))
    }

    func testReadyUnlockTable() {
        typealias M = UnderwaterAutoMount
        // 잠김을 보면 seen이 선다.
        let seenLock = M.readyUnlock(seen: false, osLocked: true, calcDepth: 0, keepArmedInWater: false)
        XCTAssertTrue(seenLock.seen); XCTAssertEqual(seenLock.action, .none)
        // 한 번도 잠긴 적이 없으면(시뮬레이터·디버그) 풀림은 해제가 아니다.
        XCTAssertEqual(M.readyUnlock(seen: false, osLocked: false, calcDepth: 0, keepArmedInWater: false).action, .none)
        // 수면이면 종료, 깊으면 거부.
        let end = M.readyUnlock(seen: true, osLocked: false, calcDepth: 0.3, keepArmedInWater: false)
        XCTAssertEqual(end.action, .endReady, "Ready에서 크라운 해제가 Ready를 끝내지 않는다 — 버그 1")
        XCTAssertFalse(end.seen, "해제를 처리한 뒤 래치가 남아 다음 틱에 다시 발화한다")
        for d in [1.21, Double.nan] {
            XCTAssertEqual(M.readyUnlock(seen: true, osLocked: false, calcDepth: d, keepArmedInWater: false).action, .refusedUnderwater,
                           "깊은 Ready의 해제가 Ready를 끝냈다 (수심 \(d)) — 자동 시작 기계가 사라진다")
        }
        // v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready가 물 접촉 중이면 수면 수심이어도 유지한다 — 래치는 소비한다.
        let kept = M.readyUnlock(seen: true, osLocked: false, calcDepth: 0.3, keepArmedInWater: true)
        XCTAssertEqual(kept.action, .keptArmedInWater, "물속 마운트 Ready의 물속 해제가 Ready를 끝냈다 — 계기가 런처로 닫힌다")
        XCTAssertFalse(kept.seen, "유지 뒤 래치가 남아 매 틱 같은 해제를 다시 처리한다")
        XCTAssertEqual(M.readyUnlock(seen: true, osLocked: true, calcDepth: 0, keepArmedInWater: true).action, .none,
                       "잠겨 있는 동안에는 아무 일도 없어야 한다")
        XCTAssertEqual(M.readyUnlock(seen: false, osLocked: false, calcDepth: 0, keepArmedInWater: true).action, .none,
                       "잠김을 본 적 없는 풀림은 해제가 아니다 — 유지 로그도 남기지 않는다")
    }

    func testTickUsesOsLevelForReadyUnlock() throws {
        let main = try source("DiveMainView.swift")
        let code = compact(main)
        let gate = "if isReadyMode && !isDiving && !sessionController.sensorLostHoldActive && !sessionController.pendingUnderwaterRecovery { let readyUnlock = UnderwaterAutoMount.readyUnlock("
        XCTAssertTrue(code.contains(gate),
                      "Ready 해제 판정이 Ready로 한정되지 않거나 hold·복구 대기를 먼저 제외하지 않는다")
        let rest = String(code[try XCTUnwrap(code.range(of: gate)).upperBound...].prefix(700))
        XCTAssertTrue(rest.contains("osLocked: osWaterLockActive"), "해제 판정 입력이 OS 레벨이 아니다")
        XCTAssertFalse(rest.contains("sessionController.isWaterLockActive"), "해제 판정에 앱 플래그가 들어갔다 — 유령 해제")
        XCTAssertTrue(rest.contains("case .endReady: addLog(") && rest.contains("endReadyMode(cause: .crownUnlock) return"),
                      "Ready 해제가 원인을 넘기지 않거나 이번 틱을 끝내지 않는다")
        XCTAssertFalse(code.contains("vm.readyWaterLockEngaged"), "앱 플래그로 무장하던 옛 Ready 감시가 남아 있다")
        let unlockAt = try XCTUnwrap(code.range(of: gate)).lowerBound
        let readyAt = try XCTUnwrap(code.range(of: "if isReadyMode && !isDiving { readyModeElapsedSeconds += 1")).lowerBound
        XCTAssertLessThan(unlockAt, readyAt, "해제 판정이 Ready 타임아웃보다 뒤다")
    }

    /// 리뷰 반영: idle 계기의 워터락 해제는 아무것도 닫지 않는다. 물속 자동 마운트된 idle 계기에서 페이지를 보려고 푼
    ///   해제가 계기를 닫아 이어지는 하강이 기록되지 않았다('물속이면 계기판' 결정 위반). idle은 수동 탈출구(‹)로만 닫힌다.
    func testIdleUnlockNeverClosesTheInstrument() throws {
        let code = compact(try source("DiveMainView.swift"))
        let auto = compact(try source("UnderwaterAutoMount.swift"))
        XCTAssertFalse(auto.contains("exitIdleView"), "해제로 idle 계기를 닫는 판정이 되살아났다")
        XCTAssertFalse(code.contains("offDiveUnlock"), "Ready 밖의 해제 판정이 틱에 남아 있다")
        // idle 탈출구를 부르는 곳은 버튼(`Button(action: exitIdleDiveView)`)과 권한 오버레이 클로저 한 곳뿐이다 — 틱은 부르지 않는다.
        //   `exitIdleDiveView()` 문자열은 선언 1 + 오버레이 1 = 2곳이어야 한다.
        let calls = code.components(separatedBy: "exitIdleDiveView()").count - 1
        XCTAssertEqual(calls, 2, "exitIdleDiveView()가 선언·권한 오버레이 밖에서 불린다 — 틱의 자동 탈출이 되살아났을 수 있다")
        XCTAssertTrue(code.contains("private func exitIdleDiveView() {"))
        XCTAssertTrue(code.contains("return idleDiveViewExitAvailable ? { exitIdleDiveView() } : nil"))
    }

    /// 리뷰 반영: 갑판 수동 시작 다이브의 해제가 10 s 창을 무장한 채 입수하면, 그 DidBegin은 입수 그 자체다 — 보류하지 않는다.
    func testDeckDiveEntryReLocksImmediatelyEvenWhileArmed() throws {
        let code = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(code.contains("if vm.scubaUnlockArmedAt != nil && hasSubmergedThisDive { vm.scubaReLockSuppressedDuringUnlockWindow = true"),
                      "DidBegin 재잠금 보류가 입수 이력 없는 다이브에도 적용된다 — 하강 중 터치가 최대 10 s 살아 있다")
    }

    /// 리뷰 반영: 입수 임계에 못 미친 다이브는 로그로 남지 않는다 — 요약이 '저장됨'이라 말하지 않고, 수면 휴식 기준점도 옮기지 않는다.
    func testUnloggedDiveIsNotReportedAsSavedAndKeepsTheSurfaceIntervalAnchor() throws {
        let main = try source("DiveMainView.swift")
        let code = compact(main)
        XCTAssertTrue(code.contains("private var summaryDiveWasLogged: Bool { summaryMaxDepth >= DiveThresholds.diveEntryDepth }"))
        XCTAssertTrue(code.contains("} else if summaryDiveWasLogged { Image(systemName: \"checkmark.circle.fill\")"),
                      "기록되지 않은 다이브에도 '저장됨 ✓'이 뜬다")
        XCTAssertTrue(code.contains("Text(\"vnext.not_saved\".localized)"))
        XCTAssertTrue(code.contains("if maxDepth >= DiveThresholds.diveEntryDepth { lastDiveEndTime = Date() }"),
                      "기록되지 않은 다이브가 수면 휴식 기준점을 옮긴다 — 다음 다이브의 R(t)가 부푼다")
        // 로그 가드와 같은 임계여야 두 판정이 어긋나지 않는다.
        XCTAssertTrue(code.contains("let minLogDepth = DiveThresholds.diveEntryDepth guard maxDepth >= minLogDepth else {"))
    }

    func testReadyEndingPathsPassTheirCause() throws {
        let main = try source("DiveMainView.swift")
        let code = compact(main)
        XCTAssertTrue(code.contains(": \"⏹️ Ready Mode timed out (\\(timeoutMin) min)\") endReadyMode(cause: .timeout)"),
                      "Ready 시간 초과가 원인을 넘기지 않는다")
        let cancel = compact(try body(of: "private func cancelReadyMode() {", in: main))
        XCTAssertTrue(cancel.hasPrefix("guard UnderwaterAutoMount.userMayEndReady(calcDepth: calcDepth) else {"),
                      "취소 버튼이 수심 가드 없이 Ready를 끝낸다")
        XCTAssertTrue(cancel.contains("endReadyMode(cause: .cancelButton)"))
        let reset = compact(try body(of: "private func performDiveStartInitialization() {", in: main))
        XCTAssertTrue(reset.contains("vm.readyWaterLockSeen = false"), "다이브 시작이 Ready 해제 래치를 내리지 않는다")
    }

    func testOffDiveLatchIsNotPublishedOrPersisted() throws {
        let vm = try source("DiveViewModel.swift")
        XCTAssertTrue(vm.contains("    var readyWaterLockSeen: Bool = false"),
                      "@Published로 바뀌면 틱마다 8,000줄 뷰가 다시 그려진다 — 표시하지 않는 값이다")
        XCTAssertFalse(try source("DiveSessionStore.swift").contains("readyWaterLockSeen"), "영속되면 재실행 직후 유령 해제가 생긴다")
    }
}
