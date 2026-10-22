//
//  FreediveStateEngineTests.swift
//  watch Watch AppTests
//
//  Regression coverage for the freedive depth-discipline FSM (FreediveStateEngine).
//  `now` is injected into every tick so the wall-clock logic is fully deterministic
//  (no real timers / sleeps). Thresholds are read from FreediveThresholds so the
//  tests follow any future retune of those constants rather than hard-coding seconds.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveStateEngineTests: XCTestCase {

    // Fixed base instant — all tick times are base + offset seconds.
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    // v2.0: persistOrphanState가 UserDefaults.standard에 남기는 복구 잔류물 정리 —
    //   테스트 간 간섭 및 (동일 컨테이너 실행 시) 실제 복구 경로 오염 방지.
    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    private func makeEngine(_ settings: FreediveSettings = FreediveSettings()) -> FreediveStateEngine {
        let e = FreediveStateEngine(settings: settings)
        e.startSession()
        return e
    }

    /// Convenience: drive one depth tick.
    @discardableResult
    private func tick(_ e: FreediveStateEngine, depth: Double, velocity: Double = 0,
                      at offset: Double, sensorLost: Bool = false) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: velocity, now: t(offset), isSensorUnavailable: sensorLost))
    }

    // MARK: - 1. Dive begin

    func test01_diveBegin_sustainedDepthEntersDiving() async {
        let e = makeEngine()
        // Below start depth — stays at surface.
        tick(e, depth: 0.3, at: 0)
        XCTAssertEqual(e.phase, .surface)

        // depth >= diveStartDepth, but sustain not yet met at the first deep tick.
        tick(e, depth: 2.0, at: 1)            // pendingStartSince = t(1)
        XCTAssertEqual(e.phase, .surface, "should not enter diving before sustain elapses")

        // After diveStartSustainSec held → diving.
        let hold = Double(FreediveThresholds.diveStartSustainSec)
        tick(e, depth: 2.0, at: 1 + hold)
        XCTAssertEqual(e.phase, .diving)
        XCTAssertEqual(e.diveCount, 0, "diveCount must not change until a dive ends")
    }

    // MARK: - 2. Normal dive end records exactly one valid sub-dive

    func test02_normalDiveEnd_recordsOneValidSubDive() async {
        let e = makeEngine()
        // Enter diving at t=0 (deep), sustain 1s.
        tick(e, depth: 5.0, at: 0)
        tick(e, depth: 5.0, at: Double(FreediveThresholds.diveStartSustainSec))
        XCTAssertEqual(e.phase, .diving)

        // Stay deep well past minValidDiveSec and deeper than minValidDiveDepth.
        tick(e, depth: 6.0, at: 5)
        tick(e, depth: 6.0, at: 10)

        // Surface: depth < surfaceDepth, sustained surfaceSustainSec.
        tick(e, depth: 0.2, at: 12)           // pendingSurfaceSince = t(12)
        XCTAssertEqual(e.phase, .diving, "should not end before surface sustain elapses")
        tick(e, depth: 0.2, at: 12 + Double(FreediveThresholds.surfaceSustainSec))

        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.subDives.count, 1)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertNil(sub.incomplete, "normal dive must NOT be flagged incomplete")
        XCTAssertGreaterThanOrEqual(sub.maxDepth, FreediveThresholds.minValidDiveDepth)
        XCTAssertGreaterThanOrEqual(sub.duration, Double(FreediveThresholds.minValidDiveSec))
    }

    // MARK: - 3. Validity filter — short/shallow dip is not recorded

    func test03_validityFilter_shortShallowDipNotRecorded() async {
        let e = makeEngine()
        // Brief shallow dip just over diveStartDepth (1.0) but under minValidDiveDepth (1.5),
        // and far shorter than minValidDiveSec.
        tick(e, depth: 1.2, at: 0)
        tick(e, depth: 1.2, at: Double(FreediveThresholds.diveStartSustainSec))   // enters diving
        XCTAssertEqual(e.phase, .diving)
        // Immediately surface.
        tick(e, depth: 0.1, at: 2)
        tick(e, depth: 0.1, at: 2 + Double(FreediveThresholds.surfaceSustainSec))

        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 0, "too-short/too-shallow dip must not count")
        XCTAssertTrue(e.subDives.isEmpty)
    }

    // MARK: - 4. Sensor-loss force-end (P1/P3) — v1.2 (2026-06 audit V8): depth-gated + absolute backstop

    /// Deep last-known depth + sensorLostEndSec of loss must NOT force-end (diver may still be
    /// underwater — DiveSensorManager holds the last valid depth while stale). The loss timer keeps
    /// accruing, so the force-end fires immediately once the stale depth reads shallow.
    func test04_sensorLossDeep_staysAliveAt60s_endsWhenStaleShallow() async {
        let e = makeEngine()
        // Dive begins at t=0, deep & valid.
        tick(e, depth: 8.0, at: 0)
        tick(e, depth: 8.0, at: Double(FreediveThresholds.diveStartSustainSec))
        tick(e, depth: 9.0, at: 10)
        XCTAssertEqual(e.phase, .diving)

        // Sensor loss starts at t=20 with a DEEP last-known depth (9 m).
        let lossStart = 20.0
        tick(e, depth: 9.0, at: lossStart, sensorLost: true)
        XCTAssertEqual(e.phase, .diving)
        XCTAssertTrue(e.subDives.isEmpty)

        // Cross sensorLostEndSec while still deep → session must STAY alive (no force-end).
        let shallowGateAt = lossStart + Double(FreediveThresholds.sensorLostEndSec)
        var events = tick(e, depth: 9.0, at: shallowGateAt, sensorLost: true)
        XCTAssertEqual(e.phase, .diving, "deep last-known depth must keep the session alive at 60s")
        XCTAssertFalse(events.contains(.sessionIdleEnd))
        XCTAssertTrue(e.subDives.isEmpty)

        // Stale depth finally reads shallow (still sensor-lost) past the threshold → ends at once.
        events = tick(e, depth: 0.3, at: shallowGateAt + 10, sensorLost: true)
        XCTAssertEqual(e.phase, .surface, "accrued loss timer must fire once last-known depth is shallow")
        XCTAssertEqual(e.diveCount, 1)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertEqual(sub.incomplete, true, "sensor-loss dive must be flagged incomplete (P3)")
        // Duration ≈ (loss-start − dive-start) = 20 − 0, NOT including the loss window.
        XCTAssertEqual(sub.duration, lossStart, accuracy: 0.001,
                       "duration must end at loss-start, excluding the loss window")
        XCTAssertTrue(events.contains(.sessionForceEnd), """
            센서 손실 강제 종료는 .sessionForceEnd여야 한다 — v1.1.7에서 유휴(.sessionIdleEnd)와
            분리했다. 호출부가 '물속이면 세션 유지'를 판단하는데, 죽은 센서는 물속이 정상 상태라
            그 분기를 타면 워크아웃과 Extended Runtime이 영영 살아남는다.
            """)
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "강제 종료가 유휴 이벤트로 새면 호출부가 보류할 수 있게 된다")
    }

    /// Shallow last-known depth + sensorLostEndSec of loss → force-end (diver was effectively at
    /// the surface when the sensor died; safe to close the session).
    func test04b_sensorLossShallow_forceEndsAtSensorLostEndSec() async {
        let e = makeEngine()
        // Valid deep dive, then ascend into the surface band; the sensor dies BEFORE the normal
        // surface sustain completes, so the engine is still .diving with a shallow last-known depth.
        tick(e, depth: 8.0, at: 0)
        tick(e, depth: 8.0, at: Double(FreediveThresholds.diveStartSustainSec))
        tick(e, depth: 9.0, at: 10)
        XCTAssertEqual(e.phase, .diving)

        let lossStart = 12.0
        tick(e, depth: 0.3, at: lossStart, sensorLost: true)   // last-known depth < surfaceDepth
        XCTAssertEqual(e.phase, .diving)

        let events = tick(e, depth: 0.3, at: lossStart + Double(FreediveThresholds.sensorLostEndSec),
                          sensorLost: true)
        XCTAssertEqual(e.phase, .surface, "shallow last-known depth + 60s loss must force-end")
        XCTAssertEqual(e.diveCount, 1)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertEqual(sub.incomplete, true, "sensor-loss dive must be flagged incomplete (P3)")
        XCTAssertEqual(sub.duration, lossStart, accuracy: 0.001,
                       "duration must end at loss-start, excluding the loss window")
        XCTAssertTrue(events.contains(.sessionForceEnd), """
            센서 손실 강제 종료는 .sessionForceEnd여야 한다 — v1.1.7에서 유휴(.sessionIdleEnd)와
            분리했다. 호출부가 '물속이면 세션 유지'를 판단하는데, 죽은 센서는 물속이 정상 상태라
            그 분기를 타면 워크아웃과 Extended Runtime이 영영 살아남는다.
            """)
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "강제 종료가 유휴 이벤트로 새면 호출부가 보류할 수 있게 된다")
    }

    /// Deep last-known depth, sensor never recovers → the absolute backstop
    /// (sensorLostAbsoluteEndSec) force-ends regardless of depth so a dead-stuck sensor cannot
    /// trap the session/workout/Extended Runtime forever.
    func test04c_sensorLossDeep_absoluteBackstopForceEnds() async {
        let e = makeEngine()
        tick(e, depth: 8.0, at: 0)
        tick(e, depth: 8.0, at: Double(FreediveThresholds.diveStartSustainSec))
        tick(e, depth: 9.0, at: 10)
        XCTAssertEqual(e.phase, .diving)

        let lossStart = 20.0
        tick(e, depth: 9.0, at: lossStart, sensorLost: true)

        // Just under the absolute backstop, still deep → alive.
        let backstop = Double(FreediveThresholds.sensorLostAbsoluteEndSec)
        var events = tick(e, depth: 9.0, at: lossStart + backstop - 1, sensorLost: true)
        XCTAssertEqual(e.phase, .diving)
        XCTAssertFalse(events.contains(.sessionIdleEnd))

        // At the absolute backstop → force-end even though last-known depth is deep.
        events = tick(e, depth: 9.0, at: lossStart + backstop, sensorLost: true)
        XCTAssertEqual(e.phase, .surface, "absolute backstop must force-end a dead-sensor session")
        XCTAssertEqual(e.diveCount, 1)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertEqual(sub.incomplete, true)
        XCTAssertEqual(sub.duration, lossStart, accuracy: 0.001,
                       "duration must end at loss-start, excluding the loss window")
        XCTAssertTrue(events.contains(.sessionForceEnd), """
            센서 손실 강제 종료는 .sessionForceEnd여야 한다 — v1.1.7에서 유휴(.sessionIdleEnd)와
            분리했다. 호출부가 '물속이면 세션 유지'를 판단하는데, 죽은 센서는 물속이 정상 상태라
            그 분기를 타면 워크아웃과 Extended Runtime이 영영 살아남는다.
            """)
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "강제 종료가 유휴 이벤트로 새면 호출부가 보류할 수 있게 된다")
    }

    // MARK: - 5. Idle auto-end at surface after a dive (P2)

    func test05_idleAutoEndAtSurface_afterDive() async {
        let e = makeEngine()
        // Record one valid dive so lastSurfaceAt is set.
        tick(e, depth: 6.0, at: 0)
        tick(e, depth: 6.0, at: 1)
        tick(e, depth: 6.0, at: 5)
        tick(e, depth: 0.1, at: 7)
        tick(e, depth: 0.1, at: 7 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.diveCount, 1)
        let surfacedAt = 7.0   // pendingSurfaceSince = t(7) → lastSurfaceAt = t(7)

        // Idle at surface just under threshold → no idle-end.
        let idle = Double(FreediveThresholds.sessionIdleEndSec)
        var events = tick(e, depth: 0.1, at: surfacedAt + idle - 1)
        XCTAssertFalse(events.contains(.sessionIdleEnd))

        // Cross idle threshold → idle-end.
        events = tick(e, depth: 0.1, at: surfacedAt + idle)
        XCTAssertTrue(events.contains(.sessionIdleEnd))
    }

    // MARK: - 6. Pre-first-dive idle via sessionStartedAt fallback (P2)

    func test06_preFirstDiveIdle_usesSessionStartedFallback() async {
        // startSession sets sessionStartedAt = Date() (real now). We must drive ticks
        // relative to that, not our synthetic base — so capture it via a tiny window.
        let e = FreediveStateEngine()
        let before = Date()
        e.startSession()
        let after = Date()
        // sessionStartedAt ∈ [before, after]. A tick at after + idle is guaranteed ≥ threshold.
        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        // Just under threshold (relative to the latest possible start) → no idle-end.
        let underNow = before.addingTimeInterval(idle - 2)
        var events = e.tick(.init(depth: 0.1, velocity: 0, now: underNow, isSensorUnavailable: false))
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "pre-dive session must not idle-end before threshold")

        // Comfortably past threshold relative to the latest start → idle-end.
        let overNow = after.addingTimeInterval(idle + 2)
        events = e.tick(.init(depth: 0.1, velocity: 0, now: overNow, isSensorUnavailable: false))
        XCTAssertTrue(events.contains(.sessionIdleEnd),
                      "pre-dive session with no dive must idle-end via sessionStartedAt fallback")
        XCTAssertEqual(e.diveCount, 0)
    }

    // MARK: - 7. ascentRate sign convention (P3)

    func test07_ascentRateSign_descendingZero_ascendingPositive() async {
        let e = makeEngine()
        // Enter diving.
        tick(e, depth: 4.0, at: 0)
        tick(e, depth: 4.0, at: 1)
        XCTAssertEqual(e.phase, .diving)

        // Descending: positive velocity (going deeper). ascentRate must stay 0.
        for s in 2...8 { tick(e, depth: 4.0 + Double(s), velocity: 1.0, at: Double(s)) }
        XCTAssertEqual(e.ascentRate, 0, "descending (positive velocity) → ascentRate 0")

        // Ascending: negative velocity (coming up) well above the deadzone.
        // EMA needs a few ticks to climb above ascentDisplayDeadzone.
        for s in 9...14 { tick(e, depth: 20.0 - Double(s), velocity: -1.2, at: Double(s)) }
        XCTAssertGreaterThan(e.ascentRate, 0, "ascending above deadzone → ascentRate > 0")
    }

    // MARK: - 8. STA/DYN manual idle (P2)

    func test08_manualDive_thenSurfaceIdleEmitsIdleEnd() async {
        let e = makeEngine()
        // Manual STA dive: start then stop after a valid duration.
        e.startManualDive(now: t(0))
        XCTAssertTrue(e.isManualDiveActive)
        let dur = Double(FreediveThresholds.minValidDiveSec) + 2
        let sub = e.endManualDive(now: t(dur))
        XCTAssertNotNil(sub, "valid manual dive should record")
        XCTAssertEqual(e.diveCount, 1)
        let surfacedAt = dur   // lastSurfaceAt = t(dur)

        // Surface idle just under threshold → none.
        let idle = Double(FreediveThresholds.sessionIdleEndSec)
        var events = e.tickManual(now: t(surfacedAt + idle - 1))
        XCTAssertFalse(events.contains(.sessionIdleEnd))

        // Cross threshold → idle-end.
        events = e.tickManual(now: t(surfacedAt + idle))
        XCTAssertTrue(events.contains(.sessionIdleEnd))
    }

    // MARK: - 9. forceFinalizeCurrentDive records an incomplete sub-dive

    func test09_forceFinalize_recordsIncompleteSubDive() async {
        let e = makeEngine()
        tick(e, depth: 7.0, at: 0)
        tick(e, depth: 7.0, at: 1)
        tick(e, depth: 7.0, at: 8)
        XCTAssertEqual(e.phase, .diving)

        e.forceFinalizeCurrentDive(now: t(8))
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertEqual(sub.incomplete, true, "force-finalized dive must be flagged incomplete")
        XCTAssertEqual(sub.duration, 8, accuracy: 0.001)
    }

    // MARK: - Bonus: force-finalize on surface is a safe no-op

    func test09b_forceFinalize_whileSurface_isNoOp() async {
        let e = makeEngine()
        tick(e, depth: 0.1, at: 0)
        XCTAssertEqual(e.phase, .surface)
        e.forceFinalizeCurrentDive(now: t(5))
        XCTAssertEqual(e.diveCount, 0)
        XCTAssertTrue(e.subDives.isEmpty)
    }

    // MARK: - 10. (v2.0) 파도성 얕은 오탐 배제 — 교차 출렁임은 절대 .diving 진입 금지

    /// 1Hz에서 diveStartDepth(1.0m)를 잠깐 넘었다가 바로 내려가는 파도 패턴이 반복돼도
    /// sustain(연속 유지)이 리셋되므로 잠수로 오인하지 않아야 한다.
    func test10_waveOscillation_neverEntersDiving() async {
        let e = makeEngine()
        // 1.2 → 0.6 → 1.1 → 0.4 → 1.3 → 0.5 ... (경계를 넘지만 유지되지 않음)
        let waves: [Double] = [1.2, 0.6, 1.1, 0.4, 1.3, 0.5, 1.2, 0.7, 1.1, 0.3]
        for (i, d) in waves.enumerated() {
            tick(e, depth: d, at: Double(i) * 2)   // 2초 간격 — pendingStart가 매번 리셋
            XCTAssertEqual(e.phase, .surface, "파도 출렁임(t=\(i*2))이 잠수로 오인되면 안 됨")
        }
        XCTAssertEqual(e.diveCount, 0)
        XCTAssertTrue(e.subDives.isEmpty)
    }

    // MARK: - 11. (v2.0) 연속 3회 잠수 — 휴식 체인/권장 휴식 계산

    func test11_threeConsecutiveDives_surfaceIntervalChain() async {
        var settings = FreediveSettings()
        settings.surfaceIntervalMultiplier = 2.0
        settings.minSurfaceInterval = 10   // 테스트 편의상 짧게
        let e = makeEngine(settings)

        // ── 잠수 1: t0~t10 (10s), 이전 휴식 0 ──
        tick(e, depth: 5.0, at: 0)
        tick(e, depth: 5.0, at: 1)          // sustain → diving (시작 t0)
        tick(e, depth: 6.0, at: 8)
        tick(e, depth: 0.2, at: 10)          // 수면 도달 t10
        tick(e, depth: 0.2, at: 12)          // sustain → 종료 (surfacedAt=t10)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.subDives[0].surfaceIntervalBefore, 0, accuracy: 0.001, "첫 잠수의 이전 휴식은 0")
        XCTAssertEqual(e.subDives[0].duration, 10, accuracy: 0.001)

        // 권장 휴식 = max(직전 10s × 2.0, 10) = 20s — 수면 tick에서 갱신 확인
        tick(e, depth: 0.1, at: 20)
        XCTAssertEqual(e.recommendedSurfaceInterval, 20, accuracy: 0.001)

        // ── 잠수 2: t40 시작 (휴식 30s = t10→t40), 8s 잠수 ──
        tick(e, depth: 5.0, at: 40)
        tick(e, depth: 5.0, at: 41)
        tick(e, depth: 7.0, at: 46)
        tick(e, depth: 0.2, at: 48)
        tick(e, depth: 0.2, at: 50)
        XCTAssertEqual(e.diveCount, 2)
        XCTAssertEqual(e.subDives[1].surfaceIntervalBefore, 30, accuracy: 0.001, "잠수2 이전 휴식 = t10→t40 = 30s")
        XCTAssertEqual(e.subDives[1].duration, 8, accuracy: 0.001)

        // ── 잠수 3: t100 시작 (휴식 52s = t48→t100), 6s 잠수 ──
        tick(e, depth: 5.0, at: 100)
        tick(e, depth: 5.0, at: 101)
        tick(e, depth: 8.0, at: 104)
        tick(e, depth: 0.2, at: 106)
        tick(e, depth: 0.2, at: 108)
        XCTAssertEqual(e.diveCount, 3)
        XCTAssertEqual(e.subDives[2].surfaceIntervalBefore, 52, accuracy: 0.001, "잠수3 이전 휴식 = t48→t100 = 52s")

        // 집계: 총 잠수시간 = 10+8+6
        let summary = e.sessionSummary(endedAt: t(120))
        XCTAssertEqual(summary.totalDiveTime, 24, accuracy: 0.001)
        XCTAssertEqual(summary.diveCount, 3)
    }

    // MARK: - 12. (v2.0) 서브잠수 실제 시작/종료 시각 기록 (추정 금지)

    func test12_subDiveTimestamps_recordedExactly() async {
        let e = makeEngine()
        tick(e, depth: 5.0, at: 3)           // pendingStart = t3
        tick(e, depth: 5.0, at: 4)           // sustain → diving, 시작 = t3
        tick(e, depth: 6.0, at: 10)
        tick(e, depth: 0.2, at: 15)          // pendingSurface = t15
        tick(e, depth: 0.2, at: 17)          // 종료 확정 (surfacedAt = t15)
        let sub = try! XCTUnwrap(e.subDives.first)
        XCTAssertEqual(sub.startedAt, t(3), "시작 시각 = sustain 시작 시점(실측)")
        XCTAssertEqual(sub.endedAt, t(15), "종료 시각 = 수면 도달 시점(실측, sustain 대기 제외)")
        XCTAssertEqual(sub.duration, 12, accuracy: 0.001)
    }

    // MARK: - 13. (v2.0) 세션 실시각/총휴식 — 합산-추정이 아닌 실측 분리 저장

    func test13_sessionSummary_realTimesAndRest() async {
        let e = FreediveStateEngine()
        let before = Date()
        e.startSession()
        let after = Date()

        // 수동(STA) 잠수 1회: 세션 시작 후 실제 흐름과 무관하게 엔진 시각 주입
        let s0 = after.addingTimeInterval(5)
        e.startManualDive(now: s0)
        let s1 = s0.addingTimeInterval(20)   // 20s 잠수
        _ = e.endManualDive(now: s1)
        XCTAssertEqual(e.diveCount, 1)

        let end = s1.addingTimeInterval(40)  // 종료는 잠수 후 40s 뒤
        let summary = e.sessionSummary(endedAt: end)
        // startedAt은 startSession 시점(±범위) — 잠수+휴식 합산으로 역산한 값이 아님
        XCTAssertGreaterThanOrEqual(summary.startedAt, before)
        XCTAssertLessThanOrEqual(summary.startedAt, after)
        XCTAssertEqual(summary.endedAt, end)
        XCTAssertEqual(summary.totalDiveTime, 20, accuracy: 0.001)
        // 총휴식 = (end − startedAt) − 총잠수 — 실측 경과 기반
        let elapsed = end.timeIntervalSince(summary.startedAt)
        XCTAssertEqual(summary.totalSurfaceRestTime, elapsed - 20, accuracy: 0.5)
    }

    // MARK: - 14. (v2.0) DYN/DNF 랩 거리 — 거리 = 풀길이 × 랩(실측 입력만)

    func test14_lapDistance_setAndClear() async {
        let e = makeEngine()
        e.startManualDive(now: t(0))
        _ = e.endManualDive(now: t(30))      // 거리 없이 기록(목표값 미저장)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertNil(e.subDives[0].distance, "랩 입력 전 거리는 nil — 목표값이 저장되면 안 됨")

        // 랩 3 × 25m = 75m
        let updated = e.setLapsForLastDive(3, poolLength: 25)
        XCTAssertNotNil(updated)
        XCTAssertEqual(e.subDives[0].lapCount, 3)
        XCTAssertEqual(e.subDives[0].poolLength ?? 0, 25, accuracy: 0.001)
        XCTAssertEqual(e.subDives[0].distance ?? 0, 75, accuracy: 0.001)

        // 랩 0 = 기록 취소(전부 nil)
        _ = e.setLapsForLastDive(0, poolLength: 25)
        XCTAssertNil(e.subDives[0].lapCount)
        XCTAssertNil(e.subDives[0].distance)

        // 진행 중(.diving)에는 no-op
        e.startManualDive(now: t(60))
        XCTAssertNil(e.setLapsForLastDive(2, poolLength: 25), "잠수 중 랩 입력은 no-op")
        _ = e.endManualDive(now: t(90))
        FreediveStateEngine.clearOrphanState()   // UserDefaults 잔류 정리
    }

    // MARK: - 15. (v2.0) 세션 중 설정 동기화 불변 — updateSettings 잠금

    func test15_settingsImmutableDuringSession() async {
        var s = FreediveSettings()
        s.targetDepth = 10
        s.enableTargetAlarm = true
        let e = FreediveStateEngine(settings: s)
        e.startSession()   // sessionActive = true → 잠금

        // 세션 중 iPhone 동기화 시뮬레이션: 목표수심 30으로 변경 시도 → 무시돼야 함
        var pushed = FreediveSettings()
        pushed.targetDepth = 30
        e.updateSettings(pushed)

        // 10m 목표가 유지됐다면 12m 도달 시 목표 알람 발화(30이었다면 미발화)
        tick(e, depth: 5.0, at: 0)
        tick(e, depth: 5.0, at: 1)
        XCTAssertEqual(e.phase, .diving)
        let events = tick(e, depth: 12.0, at: 5)
        XCTAssertTrue(events.contains(.targetDepthReached(10)),
                      "세션 중 updateSettings는 무시 — 시작 시 스냅샷(10m)이 유지돼야 함")

        // 세션 종료 후에는 갱신 허용
        e.endSession()
        e.updateSettings(pushed)
        e.startSession()
        tick(e, depth: 5.0, at: 100)
        tick(e, depth: 5.0, at: 101)
        let events2 = tick(e, depth: 12.0, at: 105)
        XCTAssertFalse(events2.contains(.targetDepthReached(10)), "종료 후엔 새 설정(30m) 적용")
        FreediveStateEngine.clearOrphanState()
    }

    // MARK: - 16. (v2.0) orphan 영속 왕복 — 복구/중복 방지/종목 태그

    func test16_orphanPersistence_roundTripAndClear() async {
        FreediveStateEngine.clearOrphanState()   // 사전 정리
        let e = FreediveStateEngine()
        e.startSession(logTag: "STA")

        e.startManualDive(now: t(0))
        _ = e.endManualDive(now: t(25))          // 기록 → persistOrphanState
        XCTAssertEqual(e.diveCount, 1)

        // 왕복: 서브잠수/시작시각/종목 태그 복원
        let orphan = try! XCTUnwrap(FreediveStateEngine.loadOrphanState())
        XCTAssertEqual(orphan.subDives.count, 1)
        XCTAssertEqual(orphan.subDives[0].duration, 25, accuracy: 0.001)
        XCTAssertEqual(orphan.disciplineTag, "STA", "종목 태그가 orphan에 영속돼야 함")
        XCTAssertNotNil(orphan.subDives[0].startedAt, "서브잠수 실측 시각이 orphan에 보존")

        // clear 후 재로드 nil — 복구 로직의 이중 저장 방지 기반
        FreediveStateEngine.clearOrphanState()
        XCTAssertNil(FreediveStateEngine.loadOrphanState(), "clear 후엔 복구 대상이 없어야 함(중복 저장 방지)")
    }

    // MARK: - 18. (v2.0 P1) 센서 끊김 즉시 알림 — 진입 1회, 복귀 후 재무장

    func test18_sensorLost_emitsOnceAndRearms() async {
        let e = makeEngine()
        tick(e, depth: 6.0, at: 0)
        tick(e, depth: 6.0, at: 1)
        XCTAssertEqual(e.phase, .diving)

        // 끊김 진입 → 즉시 1회 .sensorLost
        var events = tick(e, depth: 6.0, at: 5, sensorLost: true)
        XCTAssertTrue(events.contains(.sensorLost), "끊김 진입 시 즉시 알림 이벤트")
        // 지속 끊김 → 반복 발화 없음(도배 방지)
        events = tick(e, depth: 6.0, at: 6, sensorLost: true)
        XCTAssertFalse(events.contains(.sensorLost))
        events = tick(e, depth: 6.0, at: 10, sensorLost: true)
        XCTAssertFalse(events.contains(.sensorLost))
        // 복귀 → 재무장 → 재끊김 시 다시 1회
        tick(e, depth: 6.0, at: 12)
        events = tick(e, depth: 6.0, at: 14, sensorLost: true)
        XCTAssertTrue(events.contains(.sensorLost), "복귀 후 재끊김엔 다시 1회 알림")
    }

    // MARK: - 19. (v2.0 P2) DYN 수동 tick 센서 상실 — 스테일 수심 미수집 + 1회 경고

    func test19_manualTick_sensorLost_stopsDepthCaptureAndWarnsOnce() async {
        let e = makeEngine()
        e.startManualDive(now: t(0))
        // 정상 수심 수집
        _ = e.tickManual(now: t(2), depth: 1.2, captureDepth: true)
        XCTAssertEqual(e.currentDiveMaxDepth, 1.2, accuracy: 0.001)

        // 센서 상실: 스테일 수심(2.5)이 최대수심/프로파일에 들어가면 안 됨 + .sensorLost 1회
        var events = e.tickManual(now: t(3), depth: 2.5, captureDepth: true, isSensorUnavailable: true)
        XCTAssertTrue(events.contains(.sensorLost), "끊김 진입 시 1회 경고")
        XCTAssertEqual(e.currentDiveMaxDepth, 1.2, accuracy: 0.001, "스테일 수심은 최대수심에 미반영")
        events = e.tickManual(now: t(4), depth: 3.0, captureDepth: true, isSensorUnavailable: true)
        XCTAssertFalse(events.contains(.sensorLost), "지속 끊김엔 반복 경고 없음")
        XCTAssertEqual(e.currentDiveMaxDepth, 1.2, accuracy: 0.001)

        // 복귀 → 수집 재개 + 재무장
        _ = e.tickManual(now: t(5), depth: 1.8, captureDepth: true)
        XCTAssertEqual(e.currentDiveMaxDepth, 1.8, accuracy: 0.001, "복귀 후 수집 재개")
        events = e.tickManual(now: t(6), depth: 1.8, captureDepth: true, isSensorUnavailable: true)
        XCTAssertTrue(events.contains(.sensorLost), "복귀 후 재끊김엔 다시 1회 경고")

        let sub = e.endManualDive(now: t(10))
        XCTAssertEqual(sub?.maxDepth ?? 0, 1.8, accuracy: 0.001)
        // 프로파일에 스테일 수심(2.5/3.0) 미포함
        XCTAssertFalse((sub?.depthSamples ?? []).contains { $0 > 2.0 }, "프로파일에 스테일 수심 미포함")
        FreediveStateEngine.clearOrphanState()
    }

    // MARK: - 20. Core Motion 출수 신호 — sustain 대기 없이 자동 수면 전환

    func test20_confirmSurface_immediatelyEndsDepthDive() async {
        let e = makeEngine()
        tick(e, depth: 5.0, at: 0)
        tick(e, depth: 5.0, at: 1)
        tick(e, depth: 8.0, at: 8)
        XCTAssertEqual(e.phase, .diving)

        let events = e.confirmSurface(now: t(12))

        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.currentDepth, 0, accuracy: 0.001)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.subDives.first?.endedAt, t(12))
        XCTAssertTrue(events.contains { event in
            if case .diveEnded = event { return true }
            return false
        })

        // 출수 직후 남은 깊은 스테일 샘플은 가짜 재잠수를 만들면 안 된다.
        tick(e, depth: 8.0, at: 13)
        tick(e, depth: 8.0, at: 14)
        XCTAssertEqual(e.phase, .surface)

        // 새 Core Motion 입수 신호 뒤에는 정상적으로 다음 잠수를 자동 감지한다.
        e.confirmSubmersion()
        tick(e, depth: 5.0, at: 15)
        tick(e, depth: 5.0, at: 16)
        XCTAssertEqual(e.phase, .diving)
    }

    func test20b_confirmSurface_isNoOpWhenAlreadyAtSurface() async {
        let e = makeEngine()
        XCTAssertTrue(e.confirmSurface(now: t(1)).isEmpty)
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 0)
    }

    // MARK: - 21. (v2.0 P0) 세션 재개 — 크래시/재시작 후 완료 잠수·휴식 타이머 연속

    /// 프로세스 사망 시뮬레이션: 세션+잠수 기록 → '새 엔진'이 영속 상태를 로드해 재개 —
    /// 완료 서브잠수/종목/실제 시작 시각/휴식 기준이 그대로 이어져야 한다.
    func test21_sessionResume_roundTripAfterRelaunch() async {
        FreediveStateEngine.clearOrphanState()
        let now = Date()
        let e1 = FreediveStateEngine()
        e1.startSession(logTag: "STA")
        e1.startManualDive(now: now.addingTimeInterval(-120))
        _ = e1.endManualDive(now: now.addingTimeInterval(-90))   // 30s 잠수, 90s 전 종료

        // ── 프로세스 사망 → 재실행: 완전히 새 엔진 ──
        let p = try! XCTUnwrap(FreediveStateEngine.loadResumableSession(now: now),
                               "idle 창(600s) 이내의 활성 세션은 재개 가능해야 함")
        XCTAssertEqual(p.disciplineTag, "STA")
        XCTAssertEqual(p.subDives.count, 1)
        XCTAssertNotNil(p.settings, "세션 설정 스냅샷도 영속돼야 함")

        let e2 = FreediveStateEngine()
        e2.resumeSession(p)
        XCTAssertTrue(e2.sessionActive)
        XCTAssertEqual(e2.diveCount, 1)
        XCTAssertEqual(e2.subDives.count, 1)
        XCTAssertEqual(e2.sessionLogTag, "STA")
        XCTAssertEqual(e2.phase, .surface)
        // 휴식 타이머 연속: 다음 tick에서 경과가 ~90s로 이어져야 함(0부터 재시작 금지)
        _ = e2.tickManual(now: now)
        XCTAssertEqual(e2.surfaceIntervalElapsed, 90, accuracy: 2.0,
                       "재개 후 수면휴식 경과는 실제 경과(≈90s)를 이어가야 함")
        // 세션 시작 시각도 원 세션 값 유지(합산-추정 금지)
        let summary = e2.sessionSummary(endedAt: now)
        XCTAssertEqual(summary.startedAt.timeIntervalSince1970,
                       p.start.timeIntervalSince1970, accuracy: 1.0)
        FreediveStateEngine.clearOrphanState()
    }

    /// idle 창(sessionIdleEndSec)을 넘긴 세션은 재개 불가 — 기존 orphan-저장 경로가 로그만 보존한다.
    func test21b_sessionResume_staleBeyondIdleWindowIsNil() async {
        FreediveStateEngine.clearOrphanState()
        let now = Date()
        let e1 = FreediveStateEngine()
        e1.startSession(logTag: "DYN")
        e1.startManualDive(now: now.addingTimeInterval(-2000))
        _ = e1.endManualDive(now: now.addingTimeInterval(-1900))   // 마지막 활동 1900s 전 (> 600s)

        XCTAssertNil(FreediveStateEngine.loadResumableSession(now: now),
                     "idle 창 초과 세션은 재개 대상이 아님")
        // orphan(로그 보존용)은 여전히 존재해야 함
        XCTAssertNotNil(FreediveStateEngine.loadOrphanState(), "stale 세션도 서브잠수 로그는 보존")
        FreediveStateEngine.clearOrphanState()
    }

    /// 정상 종료(endSession) 후에는 재개 대상이 아니어야 한다(이중 세션 방지).
    func test21c_sessionResume_clearedAfterEndSession() async {
        FreediveStateEngine.clearOrphanState()
        let e = FreediveStateEngine()
        e.startSession(logTag: "STA")
        e.startManualDive(now: Date().addingTimeInterval(-30))
        _ = e.endManualDive(now: Date().addingTimeInterval(-5))
        e.endSession()
        XCTAssertNil(FreediveStateEngine.loadResumableSession(),
                     "정상 종료된 세션은 재개 불가(활성 플래그 해제)")
        FreediveStateEngine.clearOrphanState()
    }

    /// 첫 잠수 전(서브잠수 0) 사망 → 세션 메타만으로도 재개 가능해야 한다(P0 핵심 시나리오).
    func test21d_sessionResume_zeroDiveSessionStillResumable() async {
        FreediveStateEngine.clearOrphanState()
        let e1 = FreediveStateEngine()
        e1.startSession(logTag: "CWT")
        // 잠수 기록 없음 — startSession의 메타 영속만 존재
        let p = try! XCTUnwrap(FreediveStateEngine.loadResumableSession(),
                               "0-잠수 활성 세션도 시작 직후에는 재개 가능해야 함(첫 잠수 중 사망 케이스)")
        XCTAssertEqual(p.disciplineTag, "CWT")
        XCTAssertTrue(p.subDives.isEmpty)
        FreediveStateEngine.clearOrphanState()
    }

    // MARK: - 22. (v2.0 P1) 수면 대기 중 센서 staleness는 정상 — 거짓 경고 금지

    func test22_sensorLostAtSurface_doesNotWarn() async {
        let e = makeEngine()
        // 수면 대기(.surface)에서 센서 끊김 — Apple 문서상 정상 상황 → 경고 이벤트 금지
        var events = tick(e, depth: 0.1, at: 0, sensorLost: true)
        XCTAssertFalse(events.contains(.sensorLost), "수면 대기 staleness에 경고하면 안 됨(오탐)")
        events = tick(e, depth: 0.1, at: 5, sensorLost: true)
        XCTAssertFalse(events.contains(.sensorLost))

        // 수동(STA/DYN) 휴식 중에도 동일 — captureDepth여도 phase가 .surface면 무경고
        let m = makeEngine()
        m.startManualDive(now: t(0))
        _ = m.endManualDive(now: t(10))
        let restEvents = m.tickManual(now: t(20), depth: 0.5, captureDepth: true, isSensorUnavailable: true)
        XCTAssertFalse(restEvents.contains(.sensorLost), "수면 휴식 중 staleness에 경고하면 안 됨(오탐)")
        FreediveStateEngine.clearOrphanState()
    }

    // MARK: - 17. (v2.0) 수동 잠수 이중 종료 no-op — 길게 눌러 종료의 엔진 계약

    func test17_manualDive_doubleEndIsNoOp() async {
        let e = makeEngine()
        e.startManualDive(now: t(0))
        let first = e.endManualDive(now: t(20))
        XCTAssertNotNil(first)
        // 두 번째 종료(오탭/이중 제스처) — 기록이 늘면 안 됨
        let second = e.endManualDive(now: t(21))
        XCTAssertNil(second, "이미 수면 상태의 재종료는 no-op")
        XCTAssertEqual(e.diveCount, 1)
        FreediveStateEngine.clearOrphanState()
    }

    // MARK: - 23. (v2.0 P0 후속) 진행 중 잠수 크래시 복구 — 계속 / 정직 마감 / 창 연장 / 타임아웃

    /// 잠수 도중 크래시 → 재실행 후에도 여전히 수중이면 '같은 잠수'를 계속한다(이중 계수 금지).
    func test23_interruptedDive_resumesAsSameDiveWhenStillSubmerged() async throws {
        FreediveStateEngine.clearOrphanState()
        let e1 = makeEngine()
        tick(e1, depth: 2.0, at: 0)
        tick(e1, depth: 2.0, at: 1)          // sustain 충족 → diving (시작 = t(0))
        XCTAssertEqual(e1.phase, .diving)
        tick(e1, depth: 12.0, at: 6)         // 5초 경과 → 진행 스냅샷 flush(max 12, lastSample t(6))

        // '크래시' — e1을 버리고 영속 상태에서 새 엔진으로 재개
        let p = try XCTUnwrap(FreediveStateEngine.loadResumableSession(now: t(10)))
        XCTAssertNotNil(p.inProgress, "진행 중 잠수 스냅샷이 영속돼야 함")
        let e2 = FreediveStateEngine()
        e2.resumeSession(p)

        // 재실행 첫 신선한 수심이 여전히 깊음 → 같은 잠수 계속(시작 시각·최대수심 연속)
        tick(e2, depth: 14.0, at: 30)
        XCTAssertEqual(e2.phase, .diving, "수중 재개는 같은 잠수를 계속해야 함")
        XCTAssertEqual(e2.diveCount, 0, "새 잠수로 이중 계수하면 안 됨")
        XCTAssertGreaterThanOrEqual(e2.currentDiveMaxDepth, 12.0, "크래시 전 최대수심 보존")

        // 정상 종료 — 크래시를 가로지르는 '단일' 서브잠수, 시작 시각은 원래 값
        tick(e2, depth: 0.2, at: 40)
        tick(e2, depth: 0.2, at: 40 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e2.diveCount, 1)
        XCTAssertEqual(e2.subDives[0].startedAt, t(0), "시작 시각은 크래시 전 원래 값이어야 함")
        XCTAssertGreaterThanOrEqual(e2.subDives[0].maxDepth, 14.0)
        FreediveStateEngine.clearOrphanState()
    }

    /// 잠수 도중 크래시 → 재실행 시 수면이면 마지막 관측 시각으로 정직 마감(incomplete) + 다음 하강은 새 잠수.
    func test23b_interruptedDive_finalizedHonestlyWhenSurfaced() async throws {
        FreediveStateEngine.clearOrphanState()
        let e1 = makeEngine()
        tick(e1, depth: 2.0, at: 0)
        tick(e1, depth: 2.0, at: 1)
        tick(e1, depth: 10.0, at: 6)         // flush: max 10, lastSample t(6)

        let p = try XCTUnwrap(FreediveStateEngine.loadResumableSession(now: t(60)))
        let e2 = FreediveStateEngine()
        e2.resumeSession(p)

        // 재실행 첫 신선한 수심 = 수면 → 마지막 관측(t(6))으로 마감, 그 이후는 추정하지 않는다
        tick(e2, depth: 0.1, at: 60)
        XCTAssertEqual(e2.phase, .surface)
        XCTAssertEqual(e2.diveCount, 1, "중단 잠수는 1회로 정직 마감")
        XCTAssertEqual(e2.subDives[0].incomplete, true, "관측 중단 마감은 incomplete 표시")
        XCTAssertEqual(e2.subDives[0].endedAt, t(6), "종료 = 마지막 관측 시각(추정 금지)")
        XCTAssertEqual(e2.subDives[0].startedAt, t(0))

        // 이후 실제 하강은 별개의 '새' 잠수로 정상 감지
        tick(e2, depth: 2.0, at: 70)
        tick(e2, depth: 2.0, at: 71)
        XCTAssertEqual(e2.phase, .diving)
        tick(e2, depth: 3.0, at: 74)   // .diving 중 심도 틱 — 유효성 필터(minValidDiveDepth) 충족용
        tick(e2, depth: 0.1, at: 80)
        tick(e2, depth: 0.1, at: 80 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e2.diveCount, 2)
        FreediveStateEngine.clearOrphanState()
    }

    /// 10분 넘게 '잠수 중'이던 크래시 — 진행 잠수의 마지막 관측이 재개 창 앵커가 되어 만료되지 않는다(리뷰 케이스).
    func test23c_interruptedDive_extendsResumeWindowAnchor() async {
        FreediveStateEngine.clearOrphanState()
        let e1 = makeEngine()
        tick(e1, depth: 2.0, at: 0)
        tick(e1, depth: 2.0, at: 1)
        XCTAssertEqual(e1.phase, .diving)
        tick(e1, depth: 8.0, at: 660)   // 세션 시작 후 11분 — 진행 flush의 lastSample = t(660)

        // 종전 앵커(세션 시작 t(0)) 기준이었다면 680s > 600s로 만료됐을 시나리오
        XCTAssertNotNil(FreediveStateEngine.loadResumableSession(now: t(680)),
                        "진행 잠수의 마지막 관측이 앵커 — 장시간 잠수 중 크래시도 재개 가능해야 함")
        FreediveStateEngine.clearOrphanState()
    }

    /// 수동(STA) 타이머 중 크래시 — 자동 재시작 대신 flush 워터마크까지로 즉시 정직 마감(incomplete).
    func test23d_interruptedManualDive_finalizedOnResume() async throws {
        FreediveStateEngine.clearOrphanState()
        let e1 = FreediveStateEngine()
        e1.startSession(logTag: "STA")
        e1.startManualDive(now: t(0))
        _ = e1.tickManual(now: t(90))        // flush → lastSample = t(90)

        let p = try XCTUnwrap(FreediveStateEngine.loadResumableSession(now: t(120)))
        XCTAssertEqual(p.inProgress?.isManual, true)
        let e2 = FreediveStateEngine()
        e2.resumeSession(p)                  // 수동은 재개 판정 불가 → 즉시 마감
        XCTAssertEqual(e2.phase, .surface)
        XCTAssertEqual(e2.diveCount, 1)
        XCTAssertEqual(e2.subDives[0].incomplete, true)
        XCTAssertEqual(e2.subDives[0].endedAt, t(90))
        XCTAssertEqual(Int(e2.subDives[0].duration), 90)
        FreediveStateEngine.clearOrphanState()
    }

    /// 신선한 증거가 타임아웃까지 오지 않으면 정직 마감(무한 대기·이중 계수 방지).
    /// 타임아웃 기준(armedAt)은 재개 시점의 실제 wall-clock이라 이 테스트만 실시각 기반으로 구동한다.
    func test23e_interruptedDive_decisionTimeoutFinalizes() async throws {
        FreediveStateEngine.clearOrphanState()
        let now = Date()
        let e1 = makeEngine()
        e1.tick(.init(depth: 2.0, velocity: 0, now: now, isSensorUnavailable: false))
        e1.tick(.init(depth: 2.0, velocity: 0, now: now.addingTimeInterval(1), isSensorUnavailable: false))
        e1.tick(.init(depth: 9.0, velocity: 0, now: now.addingTimeInterval(6), isSensorUnavailable: false))

        let p = try XCTUnwrap(FreediveStateEngine.loadResumableSession(now: now.addingTimeInterval(30)))
        let e2 = FreediveStateEngine()
        e2.resumeSession(p)   // armedAt ≈ 지금

        // 센서 스테일인 채 판정 타임아웃 경과 → 마지막 관측으로 마감
        let after = Date().addingTimeInterval(Double(FreediveThresholds.interruptedDiveDecisionTimeoutSec) + 1)
        e2.tick(.init(depth: 9.0, velocity: 0, now: after, isSensorUnavailable: true))
        XCTAssertEqual(e2.diveCount, 1)
        XCTAssertEqual(e2.subDives[0].incomplete, true)
        FreediveStateEngine.clearOrphanState()
    }
}
