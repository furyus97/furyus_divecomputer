//
//  SafetyStopGraceResetTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 안전정지 '유예 초과 이탈 → 타이머 리셋'이 실제로 리셋하는가.
//
//  AlarmEngine의 `.counting` 분기는 6 m 초과 이탈에서 돌아온 다이버가 30초 유예를 넘겼으면
//  타이머를 3:00으로 되돌리고 경고 햅틱(double)을 울리도록 쓰여 있다. 그런데 리셋 대입
//  (`safetyStop.phase = .counting(totalSeconds)`) 뒤에, **같은 tick의 같은 분기**가
//  switch에서 캡처한 옛 `remaining`으로 `newRemaining = remaining - 1`을 계산해
//  `phase`를 다시 덮어썼다. 리셋은 한 줄도 살아남지 못했고 경고 햅틱만 울렸다 —
//  다이버는 '타이머를 되돌렸다'는 진동을 받은 뒤, 이탈 이전 잔여시간 그대로 카운트다운을
//  마치고 상승한다. 설계가 의도한 방향(더 긴 정지)의 정반대다.
//
//  안전정지는 감압 의무가 아니지만, 이 앱이 스스로 약속한 동작이 지켜지지 않는 것이고
//  햅틱이 사실과 다른 것을 알린다.
//
//  ⚠️ 재현 조건이 좁아 보이지만 물속에서는 평범하다: 6 m를 잠깐 넘었다가(.paused 진입),
//     부력 과보정으로 3 m보다 얕게 떠서 30초 이상 머물고(.paused의 >6 m 리셋 분기는
//     깊이가 6 m 초과일 때만 도는데 이때는 얕으므로 돌지 않는다), 다시 5 m로 돌아오는 흐름.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SafetyStopGraceResetTests: XCTestCase {

    private func input(depth: Double) -> AlarmInput {
        var i = AlarmInput()
        i.depth = depth
        i.calcDepth = depth
        i.bypassSnapDepth = depth
        i.decoRequired = false
        i.isDiving = true
        i.maxDepthReached = 20.0      // 안전정지 무장(>= 10 m)
        i.phase = .diving
        i.ndl = 99
        i.diveSeconds = 60            // 센서 안정화 가드 통과
        return i
    }

    /// 4 m에서 카운트다운이 도는 상태까지 몰고 간다. 반환값은 그 시점의 잔여 초.
    @discardableResult
    private func bringToCounting(_ e: AlarmEngine, ticks: Int) -> Int {
        e.tick(input(depth: 20.0))              // 무장
        for _ in 0..<(ticks + 2) {              // 진입 히스테리시스 2틱 + 카운트다운
            e.tick(input(depth: 4.0))
        }
        return e.safetyStop.remainingSeconds
    }

    // MARK: - G1. 유예를 넘겨 복귀하면 타이머가 실제로 3:00으로 돌아가야 한다

    func testG1_returnAfterGraceExceededActuallyRestartsTheTimer() async {
        let e = AlarmEngine()
        e.reset()

        let before = bringToCounting(e, ticks: 10)
        XCTAssertLessThan(before, e.safetyStop.totalSeconds,
                          "전제 실패 — 카운트다운이 시작되지 않았다")

        // 6 m 초과 이탈(이탈 히스테리시스 3틱) → .paused + gracePauseTime 무장
        for _ in 0..<4 { e.tick(input(depth: 7.0)) }
        guard case .paused = e.safetyStop.phase else {
            return XCTFail("전제 실패 — 6 m 초과 이탈이 .paused로 가지 않았다: \(e.safetyStop.phase)")
        }
        XCTAssertNotNil(e.safetyStop.gracePauseTime, "유예 시계가 무장되지 않았다")

        // 유예(30초) 초과를 만든다.
        // ⚠️ 실제로 31초를 기다린다. AlarmEngine이 유예 판정에 Date()를 직접 읽고
        //    safetyStop이 private(set)이라, 시계를 앞당길 주입점이 없다. 느리지만
        //    이 계약은 실측으로만 고정할 수 있다(엔진에 클럭 주입을 넣는 것은 별개 작업).
        // 이 사이 다이버는 3 m보다 얕은 곳에 있어 .paused의 >6 m 리셋 분기는 돌지 않는다.
        for _ in 0..<3 { e.tick(input(depth: 1.5)) }
        try? await Task.sleep(nanoseconds: 31_000_000_000)
        e.tick(input(depth: 1.5))
        guard case .paused = e.safetyStop.phase else {
            return XCTFail("전제 실패 — 얕은 구간에서 .paused가 유지되지 않았다: \(e.safetyStop.phase)")
        }

        // 3~6 m 복귀 → 진입 히스테리시스 2틱 후 .counting, 그 다음 틱에서 유예 초과 판정이 돈다.
        for _ in 0..<4 { e.tick(input(depth: 5.0)) }

        // 리셋이 살아 있다면 잔여는 3:00 근처(복귀 후 몇 틱 감산분만 빠진 값)여야 한다.
        let after = e.safetyStop.remainingSeconds
        XCTAssertGreaterThan(after, before,
            "유예를 넘겨 복귀했는데 타이머가 리셋되지 않았다 — 잔여 \(before)초 → \(after)초. "
            + "리셋 대입이 같은 tick의 `remaining - 1`에 덮어써지고 있다(경고 햅틱만 울린다).")
        XCTAssertGreaterThanOrEqual(after, e.safetyStop.totalSeconds - 6,
            "리셋은 됐지만 3:00에서 시작하지 않았다 — 잔여 \(after)초")
    }

    // MARK: - G2. 유예 안에 복귀하면 이어서 진행해야 한다(리셋 금지 — 반대 방향 회귀 방지)

    func testG2_returnWithinGraceResumesInsteadOfRestarting() async {
        let e = AlarmEngine()
        e.reset()

        bringToCounting(e, ticks: 10)
        for _ in 0..<4 { e.tick(input(depth: 7.0)) }
        guard case .paused(let paused) = e.safetyStop.phase else {
            return XCTFail("전제 실패 — .paused로 가지 않았다")
        }
        // 유예 이내(기본 gracePauseTime = 방금) 그대로 복귀
        for _ in 0..<4 { e.tick(input(depth: 5.0)) }

        let after = e.safetyStop.remainingSeconds
        XCTAssertLessThanOrEqual(after, paused,
            "유예 이내 복귀인데 타이머가 늘어났다 — 배너가 약속한 '이어서 진행'과 어긋난다")
        XCTAssertGreaterThan(after, paused - 6,
            "유예 이내 복귀인데 진행분이 사라졌다 — 잔여 \(paused)초 → \(after)초")
    }
}
