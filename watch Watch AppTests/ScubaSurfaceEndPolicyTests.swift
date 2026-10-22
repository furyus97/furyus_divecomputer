//
//  ScubaSurfaceEndPolicyTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (오너 결정 2026-09-13 자동 종료): 스쿠버 수면 자동 종료 — 순수 판정 계약.
//
//  오너 결정: 워터락이 켜진 수면에서는 END DIVE를 누를 수 없으므로 (A) 워터락 해제(크라운)와
//  (B) 물 밖 2분이 다이브를 끝낸다. 이 파일은 그 판정이 **다이버가 물속일 수 있는 동안에는 절대
//  끝내지 않는다**는 가드를 고정한다. 시뮬레이터에는 시스템 워터락도 CoreMotion도 없어 화면으로
//  재현할 수 없으므로(isWaterLockEnabled는 항상 false) 이 표가 유일한 자동 검증이다.
//
//  배선(OS 레벨 엣지, 틱 위치, 옵저버, 센서 keep-alive)은 ScubaSurfaceEndWiringContractTests가 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class ScubaSurfaceEndPolicyTests: XCTestCase {

    private typealias Credit = ScubaOutOfWaterCredit
    private typealias Policy = ScubaSurfaceEndPolicy

    /// 정수 초 기준 시각 — 간격 계산이 부동소수 오차 없이 떨어지게 한다.
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - 물 밖 증거 (128칸 전수)

    func testExitEvidenceTruthTableIsExhaustive() {
        let ages: [TimeInterval] = [-0.1, 0, 5.0, 5.001]
        let depths: [Double] = [0, 1.2, 1.201, .nan]
        var trueCases: [(TimeInterval, Double)] = []
        var total = 0
        for tracking in [false, true] {
            for onset in [false, true] {
                for exitLatch in [false, true] {
                    for age in ages {
                        for depth in depths {
                            total += 1
                            let r = ScubaSurfaceExitEvidence.isOutOfWater(.init(
                                trackingEnabled: tracking,
                                secondsSinceNotSubmergedReport: age,
                                lastEventWasExit: exitLatch,
                                exitOnsetOpen: onset,
                                depthAtExitOnset: depth))
                            if r {
                                XCTAssertTrue(tracking && onset && exitLatch,
                                              "추적·onset·DidEnd 래치 중 하나가 거짓인데 물 밖이다 (tracking \(tracking), onset \(onset), latch \(exitLatch)) — 물속 다이브가 종료될 수 있다")
                                trueCases.append((age, depth))
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(total, 128)
        XCTAssertEqual(trueCases.count, 4,
                       "물 밖 증거가 참인 칸은 정확히 4개여야 한다(모든 조건 참, 나이 {0, 5.0}, 수심 {0, 1.2}) — 현재 \(trueCases.count)")
        for (age, depth) in trueCases {
            XCTAssertTrue(age == 0 || age == 5.0, "나이 \(age) s의 보고가 증거로 인정됐다 — 5 s 경계·음수 나이 확인")
            XCTAssertTrue(depth == 0 || depth == 1.2, "onset 수심 \(depth) m가 증거로 인정됐다 — 1.2 m 경계·NaN 확인")
        }
    }

    func testExitEvidenceNamedRows() {
        func ev(age: TimeInterval = 0, depth: Double = 0.8, tracking: Bool = true,
                onset: Bool = true, latch: Bool = true) -> Bool {
            ScubaSurfaceExitEvidence.isOutOfWater(.init(trackingEnabled: tracking,
                                                        secondsSinceNotSubmergedReport: age,
                                                        lastEventWasExit: latch,
                                                        exitOnsetOpen: onset,
                                                        depthAtExitOnset: depth))
        }
        XCTAssertTrue(ev())
        XCTAssertTrue(ev(age: 5.0))
        XCTAssertFalse(ev(age: 5.001), "침묵한 CM의 5 s 넘은 보고는 증거가 아니다")
        XCTAssertFalse(ev(age: -0.1), "시계 역행은 신선하지 않다")
        XCTAssertTrue(ev(depth: 1.2))
        XCTAssertFalse(ev(depth: 1.201))
        XCTAssertFalse(ev(depth: .nan))
        XCTAssertFalse(ev(depth: .infinity))
        XCTAssertFalse(ev(tracking: false), "프리다이브(추적 꺼짐)에서 증거가 생기면 FreediveStateEngine의 isUnavailable이 바뀐다")
        XCTAssertFalse(ev(onset: false), "수락된 샘플·잠김 측정·DidBegin 뒤에도 증거가 남는다 — 수중 SENSOR LOST가 침묵한다")
        XCTAssertFalse(ev(latch: false), "최신 CM 이벤트가 DidBegin(또는 DidEnd 없음)인데 물 밖이다")
        XCTAssertEqual(ScubaSurfaceExitEvidence.maxCredibleExitDepth, DiveThresholds.reDescentDepth)
        XCTAssertEqual(ScubaSurfaceExitEvidence.notSubmergedMaxAge, 5.0)
    }

    // MARK: - (B) 적립기

    private func valid(_ s: Credit.State, _ t: Double) -> Credit.State {
        Credit.step(s, .cmMeasurement(at: at(t), kind: .notSubmerged, depth: nil, surfaceExitEvidence: true))
    }
    private func validRun(from a: Int, to b: Int, _ s: Credit.State = .init()) -> Credit.State {
        var s = s
        for t in a...b { s = valid(s, Double(t)) }
        return s
    }

    func testMeasurementKindMapping() {
        XCTAssertEqual(Credit.kind(for: .notSubmerged), .notSubmerged)
        for st in [CMDepthLimitState.submergedShallow, .submergedDeep, .approachingMaxDepth, .pastMaxDepth, .sensorDepthError] {
            XCTAssertEqual(Credit.kind(for: st), .submerged, "\(st)는 물 접촉이다 — 적립을 멈춰야 한다")
        }
        XCTAssertEqual(Credit.kind(for: .unknown), .indeterminate)
    }

    func testCreditAccruesOnlyAcrossCorroboratedMeasurements() {
        // (a) 1 Hz 유효 측정 — 첫 측정은 0, t = 120에 120.
        var s = valid(.init(), 0)
        XCTAssertEqual(s.creditedSeconds, 0, "첫 측정은 간격이 없으므로 적립하지 않는다")
        for t in 1...120 { s = valid(s, Double(t)) }
        XCTAssertEqual(s.creditedSeconds, 120, accuracy: 1e-9)

        // (b) 7 s 간격은 5 s만 준다.
        s = valid(valid(.init(), 0), 7)
        XCTAssertEqual(s.creditedSeconds, 5, accuracy: 1e-9, "간격당 5 s 상한이 없다 — 드문 보고가 시간을 부풀린다")

        // (i) 증거 없는 .notSubmerged 200 s는 0.
        s = .init()
        for t in 0...200 {
            s = Credit.step(s, .cmMeasurement(at: at(Double(t)), kind: .notSubmerged, depth: nil, surfaceExitEvidence: false))
        }
        XCTAssertEqual(s.creditedSeconds, 0, "증거 없이 적립했다 — CM의 .notSubmerged만으로는 물 밖이 아니다")
        s = valid(s, 201)
        XCTAssertEqual(s.creditedSeconds, 0, "증거 없는 구간에 다리를 놓았다")

        // (j) 미상 측정 사이는 다리를 놓지 않는다.
        s = validRun(from: 0, to: 10)
        XCTAssertEqual(s.creditedSeconds, 10, accuracy: 1e-9)
        s = Credit.step(s, .cmMeasurement(at: at(10.5), kind: .indeterminate, depth: nil, surfaceExitEvidence: false))
        s = valid(s, 11)
        XCTAssertEqual(s.creditedSeconds, 10, accuracy: 1e-9, "미상 측정을 건너 적립했다")
        s = valid(s, 12)
        XCTAssertEqual(s.creditedSeconds, 11, accuracy: 1e-9)
    }

    func testCreditSilenceOver15sResets() {
        // (c) 간격 15.0 → +5, 15.01 → 0.
        var s = valid(validRun(from: 0, to: 10), 25.0)
        XCTAssertEqual(s.creditedSeconds, 15, accuracy: 1e-9, "정확히 15 s 간격은 침묵이 아니다(> 15만 리셋)")
        s = valid(validRun(from: 0, to: 10), 25.01)
        XCTAssertEqual(s.creditedSeconds, 0, "15 s 넘은 침묵 뒤에도 적립이 남았다 — 손목 내림·서스펜드가 종료를 앞당길 수 있다")

        // (k) 시계 역행 → 0.
        s = valid(validRun(from: 0, to: 10), 9)
        XCTAssertEqual(s.creditedSeconds, 0, "시간이 거꾸로 간 측정 뒤에도 적립이 남았다")
    }

    func testSplashPausesButDoesNotReset() {
        // (d) 2 s 튐: 멈추되 되돌리지 않고, 튐 구간은 적립하지 않는다.
        var s = validRun(from: 0, to: 60)
        XCTAssertEqual(s.creditedSeconds, 60, accuracy: 1e-9)
        s = Credit.step(s, .submersionBegan(at: at(60.5)))
        s = Credit.step(s, .cmMeasurement(at: at(61), kind: .submerged, depth: 0.2, surfaceExitEvidence: false))
        s = Credit.step(s, .submersionEnded(at: at(62.5)))
        s = valid(s, 63)
        XCTAssertEqual(s.creditedSeconds, 60, accuracy: 1e-9,
                       "튐 뒤 첫 유효 측정이 튐 구간을 적립했거나(다리) 적립을 0으로 되돌렸다")
        s = valid(s, 64)
        XCTAssertEqual(s.creditedSeconds, 61, accuracy: 1e-9, "튐 뒤 적립이 재개되지 않는다")

        // (g) DidBegin → 3.5 s 뒤 DidEnd: 5 s 미만 잠김은 되돌리지 않는다.
        s = validRun(from: 0, to: 60)
        s = Credit.step(s, .submersionBegan(at: at(60.5)))
        s = Credit.step(s, .submersionEnded(at: at(64)))
        XCTAssertEqual(s.creditedSeconds, 60, accuracy: 1e-9)
        XCTAssertNil(s.submergedRunSince)
        s = valid(s, 64.5)
        XCTAssertEqual(s.creditedSeconds, 60, accuracy: 1e-9, "DidBegin 뒤 다리를 놓았다")
    }

    func testSustainedSubmersionFiveSecondsResets() {
        // (e) 잠김 측정으로 5 s.
        var s = validRun(from: 0, to: 60)
        s = Credit.step(s, .submersionBegan(at: at(60.5)))
        var t = 61.0
        while t <= 65.0 {
            s = Credit.step(s, .cmMeasurement(at: at(t), kind: .submerged, depth: 0.4, surfaceExitEvidence: false))
            t += 0.5
        }
        XCTAssertEqual(s.creditedSeconds, 60, accuracy: 1e-9, "4.5 s 잠김에서 이미 되돌렸다")
        s = Credit.step(s, .cmMeasurement(at: at(65.5), kind: .submerged, depth: 0.4, surfaceExitEvidence: false))
        XCTAssertEqual(s.creditedSeconds, 0, "정확히 5 s 연속 잠김에서 되돌리지 않았다(>= 5)")

        // (f) DidBegin 뒤 측정 없이 5.1 s 만에 온 유효 측정 — 다음 측정에서 판정한다.
        s = validRun(from: 0, to: 60)
        s = Credit.step(s, .submersionBegan(at: at(60.5)))
        s = valid(s, 65.6)
        XCTAssertEqual(s.creditedSeconds, 0,
                       "DidBegin 뒤 5 s 넘게 측정이 없었는데 되돌리지 않았다 — 잠김 판정이 .submerged 측정에만 걸려 있다")

        // DidEnd로 5 s 이상 잠김이 확인되는 경로.
        s = validRun(from: 0, to: 60)
        s = Credit.step(s, .submersionBegan(at: at(60.5)))
        s = Credit.step(s, .submersionEnded(at: at(65.5)))
        XCTAssertEqual(s.creditedSeconds, 0, "5 s 잠김 뒤 DidEnd가 되돌리지 않았다 — 길이 판정 전에 run을 지웠다")
        XCTAssertNil(s.submergedRunSince)
    }

    func testCMDepthAboveReDescentResetsCredit() {
        let kinds: [(Credit.MeasurementKind, Bool)] = [(.notSubmerged, true), (.notSubmerged, false), (.submerged, false), (.indeterminate, false)]
        for (kind, evidence) in kinds {
            var s = validRun(from: 0, to: 10)
            s = Credit.step(s, .cmMeasurement(at: at(11), kind: kind, depth: 1.21, surfaceExitEvidence: evidence))
            XCTAssertEqual(s.creditedSeconds, 0, "CM 수심 1.21 m(\(kind), 증거 \(evidence))가 적립을 되돌리지 않았다")

            s = validRun(from: 0, to: 10)
            s = Credit.step(s, .cmMeasurement(at: at(11), kind: kind, depth: 1.2, surfaceExitEvidence: evidence))
            let expected: TimeInterval = (kind == .notSubmerged && evidence) ? 11 : 10
            XCTAssertEqual(s.creditedSeconds, expected, accuracy: 1e-9,
                           "CM 수심 1.2 m(\(kind), 증거 \(evidence))에서 적립이 바뀌었다 — 경계는 > 1.2")
        }
    }

    // MARK: - 해제 엣지 래치

    func testSampleLockLatchesEdgeAndSurvivesAppReLock() {
        let rows: [((Bool, Bool, Bool), (Bool, Bool))] = [
            ((false, false, false), (false, false)),
            ((false, true, false), (true, false)),
            ((true, true, false), (true, false)),
            ((true, false, false), (false, true)),
            ((false, false, true), (false, true)),
            ((false, true, true), (true, true)),
            ((true, true, true), (true, true)),
            ((true, false, true), (false, true)),
        ]
        for ((was, isL, pending), (was2, pending2)) in rows {
            let r = Policy.sampleLock(wasLocked: was, isLocked: isL, edgePending: pending)
            XCTAssertEqual(r.wasLocked, was2, "(\(was),\(isL),\(pending)) wasLocked")
            XCTAssertEqual(r.edgePending, pending2, "(\(was),\(isL),\(pending)) edgePending")
        }
        // 경쟁: DidEnd에서 해제를 본 직후 앱의 DidBegin 재잠금이 다음 틱보다 먼저 온다.
        let first = Policy.sampleLock(wasLocked: true, isLocked: false, edgePending: false)
        XCTAssertEqual(first.wasLocked, false)
        XCTAssertEqual(first.edgePending, true)
        let second = Policy.sampleLock(wasLocked: first.wasLocked, isLocked: true, edgePending: first.edgePending)
        XCTAssertEqual(second.wasLocked, true)
        XCTAssertEqual(second.edgePending, true, "앱 재잠금이 이미 관측한 해제 엣지를 지웠다 — 다이버의 크라운 해제가 사라진다")
    }

    // MARK: - 정책

    private func input(now: Date? = nil,
                       isDiving: Bool = true,
                       isDiveEnding: Bool = false,
                       hasSubmerged: Bool = true,
                       hold: Bool = false,
                       recovery: Bool = false,
                       edge: Bool = false,
                       osLocked: Bool = true,
                       armedAt: Date? = nil,
                       depth: Double = 0.3,
                       evidence: Bool = false,
                       atLiveSurface: Bool = false,
                       credit: TimeInterval = 0,
                       preEntry: Bool = false,
                       deco: Bool = false) -> Policy.Input {
        Policy.Input(now: now ?? t0,
                     isDiving: isDiving,
                     isDiveEnding: isDiveEnding,
                     hasSubmergedThisDive: hasSubmerged,
                     sensorLostHoldActive: hold,
                     pendingUnderwaterRecovery: recovery,
                     unlockEdgePending: edge,
                     osIsLocked: osLocked,
                     unlockArmedAt: armedAt,
                     calcDepth: depth,
                     outOfWaterEvidence: evidence,
                     atLiveSurface: atLiveSurface,
                     outOfWaterCreditSeconds: credit,
                     preEntryDryEvidence: preEntry,
                     decoRequired: deco)
    }

    /// v2.1 (2026-09-25, 오너 실기기 보고): 종전 이름은 `…OutsideALiveSubmergedDive…`였다 — 입수 이력이 없는 다이브를
    ///   무판정으로 고정했고, 그래서 갑판 수동 시작 뒤 워터락을 풀어도 다이브가 끝나지 않았다. 이제 '살아 있는 다이브'는
    ///   입수 이력을 묻지 않는다(수면 증거의 종류만 입수 이력이 가른다 — WaterLockReleaseRealDeviceTests가 표로 고정).
    ///   (B)는 여전히 입수 이력이 있는 다이브에만 발화한다.
    func testPolicyNeverEndsOutsideALiveDiveExhaustive() {
        var ended = 0
        for diving in [false, true] {
            for ending in [false, true] {
                for submerged in [false, true] {
                    for hold in [false, true] {
                        for recovery in [false, true] {
                            let out = Policy.decide(input(isDiving: diving, isDiveEnding: ending, hasSubmerged: submerged,
                                                          hold: hold, recovery: recovery, edge: true, osLocked: false,
                                                          depth: 0.3, evidence: true, atLiveSurface: true, credit: 500))
                            let live = diving && !ending && !hold && !recovery
                            let label = "(diving \(diving), ending \(ending), submerged \(submerged), hold \(hold), recovery \(recovery))"
                            if live {
                                ended += 1
                                XCTAssertEqual(out.endReason, .waterLockReleased, label)
                                XCTAssertEqual(out.outOfWater, submerged ? .end : .none,
                                               "(B)는 입수 이력이 있는 다이브에만 발화해야 한다 \(label)")
                            } else {
                                XCTAssertNil(out.endReason, "살아 있는 다이브가 아닌데 종료했다 \(label)")
                                XCTAssertNil(out.unlockArmedAt, label)
                                XCTAssertEqual(out.outOfWater, .none, label)
                            }
                            if hold {
                                XCTAssertEqual(out.unlock, .refused(.sensorLostHold),
                                               "hold 중 해제가 hold 거부로 기록되지 않았다 \(label)")
                            } else if recovery {
                                XCTAssertEqual(out.unlock, .refused(.underwaterRecovery),
                                               "복구 대기 중 해제가 복구 거부로 기록되지 않았다 \(label)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(ended, 2, "살아 있는 다이브는 입수 이력과 무관하게 정확히 두 칸(입수 이력 거짓·참)이다")
        // 엣지 없이 hold/복구 → 거부 기록도 없음.
        XCTAssertEqual(Policy.decide(input(hold: true, evidence: true, credit: 500)).unlock, .none)
        XCTAssertEqual(Policy.decide(input(recovery: true, evidence: true, credit: 500)).unlock, .none)
    }

    func testUnderwaterUnlockIsRefusedAndNotCarried() {
        // 1.21 m에서 페이지를 보려고 해제 — 증거가 (잘못) 참이고 적립이 넉넉해도 거부.
        let deep = Policy.decide(input(edge: true, osLocked: false, depth: 1.21, evidence: true, credit: 500))
        XCTAssertEqual(deep.unlock, .refused(.depthAtUnlock))
        XCTAssertEqual(deep.outOfWater, .none, "1.2 m 아래에서 (B)가 발화했다")
        XCTAssertNil(deep.unlockArmedAt, "깊은 해제가 무장됐다 — 수면에 올라오는 순간 종료된다")
        XCTAssertNil(deep.endReason)

        // 다음 틱: 엣지는 소비됐다. 수면으로 올라와도(0.3 m) 증거가 없으면 끝나지 않는다.
        let next = Policy.decide(input(edge: false, osLocked: false, armedAt: deep.unlockArmedAt, depth: 0.3, evidence: false, credit: 0))
        XCTAssertNil(next.endReason)
        XCTAssertEqual(next.unlock, .none)

        // 그 뒤 물 밖 증거가 생겨도, 적립이 2분 미만이면 해제 때문에 끝나지 않는다((B)만 처리).
        let later = Policy.decide(input(edge: false, osLocked: false, armedAt: next.unlockArmedAt, depth: 0.2, evidence: true, credit: 30))
        XCTAssertNil(later.endReason, "물속 해제가 수면 도착 뒤에 다이브를 끝냈다")
    }

    func testUnlockWindowArmsEndsExpiresAndCancels() {
        let now = at(100)
        // 증거 없이 풀린 채 해제 → 무장.
        let armed = Policy.decide(input(now: now, edge: true, osLocked: false))
        XCTAssertEqual(armed.unlock, .armed)
        XCTAssertEqual(armed.unlockArmedAt, now)
        XCTAssertNil(armed.endReason)

        // 무장 4 s 뒤 증거 → 종료.
        XCTAssertEqual(Policy.decide(input(now: now, osLocked: false, armedAt: at(96), evidence: true)).endReason, .waterLockReleased)
        // 정확히 10.0 s + 증거 → 종료. 10.0 s 증거 없음 → 유지.
        XCTAssertEqual(Policy.decide(input(now: now, osLocked: false, armedAt: at(90), evidence: true)).endReason, .waterLockReleased)
        let kept = Policy.decide(input(now: now, osLocked: false, armedAt: at(90)))
        XCTAssertEqual(kept.unlock, .none)
        XCTAssertEqual(kept.unlockArmedAt, at(90), "10.0 s 창 끝에서 무장이 풀렸다")
        // 10.01 s → 만료.
        let expired = Policy.decide(input(now: now, osLocked: false, armedAt: at(89.99)))
        XCTAssertEqual(expired.unlock, .refused(.windowExpired), "10 s 창이 만료되지 않는다")
        XCTAssertNil(expired.unlockArmedAt)
        // 음수 나이 → 만료.
        let negative = Policy.decide(input(now: now, osLocked: false, armedAt: at(101)))
        XCTAssertEqual(negative.unlock, .refused(.windowExpired))
        XCTAssertNil(negative.unlockArmedAt)
        // 재잠금 → 조용히 취소(증거가 와도 끝나지 않는다).
        let relocked = Policy.decide(input(now: now, osLocked: true, armedAt: at(96), evidence: true))
        XCTAssertEqual(relocked.unlock, .none)
        XCTAssertNil(relocked.unlockArmedAt, "재잠금이 무장을 취소하지 않았다")
        XCTAssertNil(relocked.endReason, "재잠금 뒤 해제 창이 다이브를 끝냈다")
        // 창 안에서 재하강(1.3 m) → 거부.
        let redescent = Policy.decide(input(now: now, osLocked: false, armedAt: at(96), depth: 1.3, evidence: true))
        XCTAssertEqual(redescent.unlock, .refused(.depthDuringWindow))
        XCTAssertNil(redescent.unlockArmedAt)
        XCTAssertNil(redescent.endReason)
        // 엣지인데 이미 다시 잠겼고 증거도 없음 → 거부.
        let lockedEdge = Policy.decide(input(now: now, edge: true, osLocked: true))
        XCTAssertEqual(lockedEdge.unlock, .refused(.reLockedBeforeSurfaceEvidence))
        XCTAssertNil(lockedEdge.unlockArmedAt)

        // 엣지 + 수면 증거(0.6 m 이내 라이브 수면 또는 CM 물 밖) → 즉시 종료.
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, depth: 1.2, evidence: true)).endReason, .waterLockReleased)
        XCTAssertEqual(Policy.decide(input(edge: true, osLocked: false, atLiveSurface: true)).endReason, .waterLockReleased)
    }

    func testDecoObligationBlocksBothEndsWithoutLosingCredit() {
        let edge = Policy.decide(input(edge: true, osLocked: false, evidence: true, deco: true))
        XCTAssertEqual(edge.unlock, .refused(.decoObligation), "감압 의무 중 크라운 해제가 다이브를 끝냈다")
        XCTAssertNil(edge.endReason)
        XCTAssertNil(edge.unlockArmedAt)

        let armedDeco = Policy.decide(input(osLocked: false, armedAt: t0.addingTimeInterval(-3), evidence: true, deco: true))
        XCTAssertEqual(armedDeco.unlock, .refused(.decoObligation))
        XCTAssertNil(armedDeco.endReason)

        let deferred = Policy.decide(input(evidence: true, credit: 130, deco: true))
        XCTAssertEqual(deferred.outOfWater, .deferredForDeco, "감압 의무 중 (B)가 보류되지 않았다")
        XCTAssertNil(deferred.endReason)

        let cleared = Policy.decide(input(evidence: true, credit: 130, deco: false))
        XCTAssertEqual(cleared.outOfWater, .end, "의무가 풀린 뒤 같은 적립으로 (B)가 끝내지 못한다 — 적립이 사라졌다")
        XCTAssertEqual(cleared.endReason, .outOfWaterTimeout)
    }

    func testOutOfWaterEndNeedsFreshEvidenceShallowDepthAndFullCredit() {
        XCTAssertEqual(Policy.decide(input(evidence: true, credit: 119.9)).outOfWater, .none)
        XCTAssertNil(Policy.decide(input(evidence: true, credit: 119.9)).endReason)
        XCTAssertEqual(Policy.decide(input(evidence: true, credit: 120)).endReason, .outOfWaterTimeout,
                       "정확히 120 s에 끝나지 않는다(>= 120)")
        XCTAssertNil(Policy.decide(input(evidence: false, credit: 500)).endReason,
                     "물 밖 증거 없이 적립만으로 끝냈다 — 적립은 증거가 사라진 뒤에도 남는다")
        let liveSurfaceOnly = Policy.decide(input(evidence: false, atLiveSurface: true, credit: 500))
        XCTAssertEqual(liveSurfaceOnly.outOfWater, .none, "(B)에 라이브 수면 상태를 증거로 썼다 — 물에 떠 있는 다이버가 끝난다")
        XCTAssertNil(liveSurfaceOnly.endReason)
        XCTAssertNil(Policy.decide(input(depth: 1.3, evidence: true, credit: 500)).endReason,
                     "calcDepth 1.3 m에서 (B)가 끝냈다 — 얕은 수심 고착 경로(보이는 확인창)가 담당해야 한다")
        XCTAssertNil(Policy.decide(input(depth: .nan, evidence: true, credit: 500)).endReason, "NaN 수심은 깊은 것으로 본다")
    }

    func testAutoEndReasonsAreDistinctFromUserConfirmedReasons() {
        let auto: [DiveEndReason] = [.waterLockReleased, .outOfWaterTimeout]
        let userConfirmed: [DiveEndReason] = [.manualConfirm, .promptSurfacing, .promptStuckShallow]
        let expiry: [DiveEndReason] = [.promptExpiredSurfacing, .promptExpiredDoubleTap, .stuckShallow, .surfaceTimeout]
        XCTAssertNotEqual(DiveEndReason.waterLockReleased.rawValue, DiveEndReason.outOfWaterTimeout.rawValue)
        for a in auto {
            for other in userConfirmed + expiry {
                XCTAssertNotEqual(a.rawValue, other.rawValue, "자동 종료 \(a)가 \(other)와 같은 기록이다")
            }
        }
        for src in [DiveEndPromptSource.manual, .surfacing, .stuckShallow, .legacyDoubleTap] {
            for res in [DiveEndPromptResolution.userConfirmed, .countdownExpired] {
                let r = DiveEndPromptLogic.endReason(source: src, resolution: res)
                XCTAssertFalse(auto.contains(r), "확인창 경로(\(src), \(res))가 자동 종료 사유로 기록된다")
            }
        }
        XCTAssertEqual(DiveEndPromptLogic.endReason(source: .legacyDoubleTap, resolution: .countdownExpired), .promptExpiredDoubleTap)
        XCTAssertEqual(Policy.Output(unlock: .end, outOfWater: .end, unlockArmedAt: nil).endReason, .waterLockReleased,
                       "(A)와 (B)가 같은 틱이면 (A)가 사유다")
        XCTAssertEqual(Policy.unlockArmWindow, 10)
        XCTAssertEqual(Policy.outOfWaterEndSeconds, 120, "오너 결정: 물 밖 2분")
    }
}
