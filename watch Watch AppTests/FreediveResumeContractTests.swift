//
//  FreediveResumeContractTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09, 출시 감사) — 프리다이브 세션 복구·유휴 계약 회귀 테스트.
//
//  두 결함을 고정한다. 둘 다 시뮬레이터에서 눈에 띄지 않고, 실제 세션에서만 드러났다:
//
//  R1  크래시 재개 시 휴식 타이머가 **직전 잠수**가 아니라 그 앞 잠수 기준으로 복원됐다.
//      persistOrphanState()가 lastSurfaceAt 갱신 '전에' 호출돼 영속값이 항상 한 잠수 뒤처졌기
//      때문이다. 그 결과 (a) 수면휴식 부족 경고가 무장 해제되고 (b) 재개 첫 tick에서 곧바로
//      유휴 자동종료 임계를 넘겨 방금 재개한 세션이 닫혔다.
//
//  R2  유휴 자동종료 이벤트에 래치가 없어, 임계를 넘긴 뒤 매 tick(1 Hz) 다시 emit됐다.
//      호출부가 세션을 유지하기로 판단하는 경우 배너·로그가 초당 한 번씩 갱신됐다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveResumeContractTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_500_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    override func setUp() async throws {
        try await super.setUp()
        FreediveStateEngine.clearOrphanState()
    }
    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    @discardableResult
    private func tick(_ e: FreediveStateEngine, depth: Double, at offset: Double)
    -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: 0, now: t(offset), isSensorUnavailable: false))
    }

    /// 한 번의 유효 잠수를 기록하고 수면 복귀까지 마친다. 반환값은 수면 복귀 시각(offset).
    @discardableResult
    private func recordDive(_ e: FreediveStateEngine, startingAt s: Double) -> Double {
        let sustain = Double(FreediveThresholds.surfaceSustainSec)
        tick(e, depth: 6.0, at: s)
        tick(e, depth: 6.0, at: s + 1)
        tick(e, depth: 6.0, at: s + 5)
        tick(e, depth: 0.1, at: s + 7)
        tick(e, depth: 0.1, at: s + 7 + sustain)
        return s + 7
    }

    // MARK: - R1. 재개 후 휴식 타이머는 '마지막' 잠수 기준이어야 한다

    func testR1_resumeRestoresSurfaceIntervalFromTheLastDive_notThePreviousOne() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let firstSurface = recordDive(e, startingAt: 0)          // 잠수 1 수면 복귀
        let secondSurface = recordDive(e, startingAt: 600)       // 잠수 2 수면 복귀(10분 뒤)
        XCTAssertEqual(e.diveCount, 2)
        XCTAssertGreaterThan(secondSurface, firstSurface)

        // 프로세스 사망 → 재실행: 영속 블롭에서 세션을 재개한다.
        guard let persisted = FreediveStateEngine.loadResumableSession(now: t(secondSurface + 30)) else {
            return XCTFail("직전 잠수 30초 뒤는 재개 창 안이어야 한다")
        }
        // 계약: 영속된 마지막 수면복귀 시각은 **두 번째** 잠수의 것이다.
        guard let restored = persisted.lastSurfaceAt else {
            return XCTFail("lastSurfaceAt이 영속되지 않았다")
        }
        XCTAssertEqual(restored.timeIntervalSince1970, t(secondSurface).timeIntervalSince1970,
                       accuracy: 1.0,
                       "영속된 휴식 기준이 직전 잠수(t=\(secondSurface))가 아니라 그 앞 잠수를 가리킨다")

        let resumed = FreediveStateEngine()
        resumed.resumeSession(persisted)
        // 재개 후 30초만 지난 시점의 tick — 휴식 경과는 ~30초여야 한다(10분이 아니라).
        resumed.tick(.init(depth: 0.1, velocity: 0, now: t(secondSurface + 30), isSensorUnavailable: false))
        XCTAssertEqual(resumed.surfaceIntervalElapsed, 30, accuracy: 2.0,
                       "재개 직후 휴식 경과가 실제보다 한 사이클 길게 복원됐다")
    }

    func testR1b_resumeDoesNotImmediatelyFireIdleEnd() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        _ = recordDive(e, startingAt: 0)
        let lastSurface = recordDive(e, startingAt: 600)

        guard let persisted = FreediveStateEngine.loadResumableSession(now: t(lastSurface + 60)) else {
            return XCTFail("재개 창 안이어야 한다")
        }
        let resumed = FreediveStateEngine()
        resumed.resumeSession(persisted)
        let events = resumed.tick(.init(depth: 0.1, velocity: 0,
                                        now: t(lastSurface + 60), isSensorUnavailable: false))
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "재개 60초 뒤에 유휴 자동종료가 발화하면 재개한 세션이 곧바로 닫힌다")
    }

    // MARK: - R2. 유휴 자동종료 이벤트는 한 번만 emit된다

    func testR2_idleEndEmitsOnceThenLatchesUntilNextDive() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let surfaced = recordDive(e, startingAt: 0)
        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        let first = tick(e, depth: 0.1, at: surfaced + idle)
        XCTAssertTrue(first.contains(.sessionIdleEnd), "임계를 넘으면 한 번은 emit되어야 한다")

        // 임계를 넘긴 채로 계속 tick — 다시 emit되면 배너/로그가 1 Hz로 갱신된다.
        for k in 1...5 {
            let again = tick(e, depth: 0.1, at: surfaced + idle + Double(k))
            XCTAssertFalse(again.contains(.sessionIdleEnd),
                           "유휴 이벤트가 \(k)초 뒤 다시 emit됐다 — 래치가 없다")
        }

        // 새 잠수가 시작되면 래치가 풀려 다음 휴식에서 다시 한 번 발화할 수 있어야 한다.
        let nextSurface = recordDive(e, startingAt: surfaced + idle + 10)
        let rearmed = tick(e, depth: 0.1, at: nextSurface + idle)
        XCTAssertTrue(rearmed.contains(.sessionIdleEnd),
                      "다음 휴식에서는 다시 발화해야 한다(래치가 영구적이면 방치 세션을 회수 못 한다)")
    }

    /// 2차 감사: 호출부가 세션을 '유지'하기로 판단해도 자동 종료는 **다시 무장돼야** 한다.
    /// Bool 래치였을 때는 유지 판정에서도 소모돼, 다음 잠수가 없으면 자동 종료가 영영 안 걸렸다 —
    /// 물에서 나온 다이버가 종료를 안 누르면 워크아웃/Extended Runtime이 배터리가 닳을 때까지 살아
    /// 있고 세션 로그도 남지 않는다.
    func testR2b_idleEndReArmsAfterAnotherIdleWindow_withoutAnyDive() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let surfaced = recordDive(e, startingAt: 0)
        let idle = Double(FreediveThresholds.sessionIdleEndSec)

        XCTAssertTrue(tick(e, depth: 0.1, at: surfaced + idle).contains(.sessionIdleEnd))
        // 창 안에서는 조용하다.
        XCTAssertFalse(tick(e, depth: 0.1, at: surfaced + idle + 60).contains(.sessionIdleEnd))
        XCTAssertFalse(tick(e, depth: 0.1, at: surfaced + idle * 2 - 5).contains(.sessionIdleEnd))
        // 다음 창에서 잠수 없이도 다시 한 번 발화한다.
        XCTAssertTrue(tick(e, depth: 0.1, at: surfaced + idle * 2 + 1).contains(.sessionIdleEnd),
                      "유지 판정 뒤 자동 종료가 재무장되지 않으면 방치된 세션을 회수할 수 없다")
    }

    /// 유휴 경로는 반대로 **보류 가능한** 이벤트만 낸다 — 호출부가 물속이면 세션을 유지한다.
    /// 두 사건이 같은 이벤트를 쓰면 한쪽 계약이 반드시 깨진다.
    func testR2c_idleEndIsNotAForceEnd() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let surfaced = recordDive(e, startingAt: 0)
        let events = tick(e, depth: 0.1, at: surfaced + Double(FreediveThresholds.sessionIdleEndSec))
        XCTAssertTrue(events.contains(.sessionIdleEnd))
        XCTAssertFalse(events.contains(.sessionForceEnd),
                       "수면 유휴는 보류 가능한 사건이다 — 강제 종료로 승격되면 안 된다")
    }

    // MARK: - S. 수면 복귀는 세션의 끝이 아니다 (프리다이빙의 기본 계약)

    /// 스쿠버는 지속된 수면 복귀가 다이브의 끝이지만, 프리다이빙은 정반대다 —
    /// 수면은 서브잠수 하나가 끝나고 수면 휴식이 시작되는 지점일 뿐이다.
    /// 이 테스트가 깨지면 다이버가 첫 잠수 뒤 올라오는 순간 세션이 저장되고 런처로 빠진다.
    func testS1_surfacingEndsTheSubDiveButNotTheSession() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let events = { () -> [FreediveStateEngine.Event] in
            let sustain = Double(FreediveThresholds.surfaceSustainSec)
            tick(e, depth: 6.0, at: 0)
            tick(e, depth: 6.0, at: 1)
            tick(e, depth: 6.0, at: 5)
            tick(e, depth: 0.1, at: 7)
            return tick(e, depth: 0.1, at: 7 + sustain)
        }()

        XCTAssertEqual(e.diveCount, 1, "수면 복귀로 서브잠수 1회가 기록되어야 한다")
        XCTAssertTrue(e.sessionActive, "수면 복귀가 세션을 끝내면 안 된다")
        XCTAssertFalse(events.contains(.sessionIdleEnd),
                       "수면 복귀 자체는 세션 종료 후보 이벤트를 내지 않는다")
        XCTAssertTrue(events.contains { if case .diveEnded = $0 { return true }; return false },
                      "서브잠수 종료 이벤트는 나와야 한다")
    }

    /// 여러 번의 잠수-휴식 사이클을 돌아도 세션은 살아 있어야 한다.
    func testS2_repeatedDiveSurfaceCyclesKeepTheSessionAlive() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        var start = 0.0
        for i in 1...4 {
            _ = recordDive(e, startingAt: start)
            XCTAssertEqual(e.diveCount, i)
            XCTAssertTrue(e.sessionActive, "\(i)번째 잠수 후 세션이 종료됐다")
            start += 120   // 2분 휴식 — 유휴 임계(30분)보다 훨씬 짧다
        }
    }

    // MARK: - R3. 유휴 임계는 실제 프리다이빙 회복 시간보다 길어야 한다

    func testR3_idleThresholdOutlastsARealRecovery() {
        XCTAssertGreaterThanOrEqual(
            FreediveThresholds.sessionIdleEndSec, 900,
            """
            유휴 임계가 15분 미만이면 30~40 m CWT 뒤의 일상적인 회복(10~20분) 중에 세션이 종료된다. \
            사용자는 계속 기록 중이라고 믿으므로 이후 잠수가 통째로 유실된다.
            """)
    }
}
