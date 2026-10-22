//
//  DecoGFAnchorTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09, 3차 정밀 감사 P1) 회귀 잠금 — GF-Low 앵커 래치.
//
//  [수정 전 결함] updateDecoModel이 GF 램프의 앵커로 '매 틱 새로 계산한 gfLow 천장' 자체를 넣었다.
//    currentGF는 t = depth/anchor로 보간하므로, 앵커가 곧 천장이면 ceiling(d) 곡선이 y = d 직선과
//    정확히 gfLow 천장에서 만나는 자기참조 고정점이 생긴다. 실측된 결과는 셋이었다.
//      (a) GF-High가 운용 천장에 전혀 반영되지 않음 — 40/70과 40/95의 상승 한계가 소수점까지 동일.
//      (b) 앱이 표시한 감압 계획을 그대로 따르면 앱 자신의 CRITICAL 천장 위반 알람이 울림
//          (40m 25분 GF40/80에서 6개 정지 중 4개).
//      (c) TTS/총감압이 실제 집행 의무보다 22~34% 짧게 표시됨(40m 25분: 48분 표시 / 64분 실제).
//
//  [수정] 앵커를 '이번 상승의 첫 정지 수심'(gfLow 천장을 3m 격자로 올림)에 래치하고,
//    감압 의무가 지속되는 동안 유지한다(더 깊어질 때만 갱신). 감압 스케줄도 같은 곡선을 쓰고,
//    정지 이탈 판정을 '다음 정지에서 적용될 GF'로 바꿔 계획과 집행을 일치시켰다.
//
//  이 테스트는 세 성질을 각각 고정한다. 하나라도 깨지면 위 결함이 재발한 것이다.
//

import XCTest
@testable import watch_Watch_App

final class DecoGFAnchorTests: XCTestCase {

    // 엔진과 동일한 표면 평형 조직 (DiveMainView.hydrateTissuesAtSurface와 같은 상수)
    private func freshSurfaceTissues() -> [Double] {
        Array(repeating: (1.01325 - 0.0627) * 0.7808, count: 16)
    }

    /// 바닥에 `minutes`분 머문 뒤의 엔진 결과 + 조직 + 래치된 앵커.
    private func bottomDive(_ engine: DecoEngine,
                            depth: Double,
                            minutes: Int,
                            gfLow: Double,
                            gfHigh: Double) async -> DecoResult {
        var tissues = freshSurfaceTissues()
        var anchor: Double = 0
        var last: DecoResult!
        for _ in 0..<max(1, minutes) {
            last = await engine.tick(
                depthMeters: depth, dtSeconds: 60,
                tissuesPN2: tissues, maxDepth: depth,
                gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79,
                pAtm: 1.0, gfAnchorDepthM: anchor
            )
            tissues = last.tissuesPN2
            anchor = last.gfAnchorDepthM
        }
        return last
    }

    /// 조직 상태를 고정한 채 수심만 바꿔 '표시 천장'을 재는 0-초 틱.
    private func ceilingAt(_ engine: DecoEngine,
                           depth: Double,
                           tissues: [Double],
                           anchor: Double,
                           gfLow: Double,
                           gfHigh: Double) async -> Double {
        let r = await engine.tick(
            depthMeters: depth, dtSeconds: 0,
            tissuesPN2: tissues, maxDepth: 40.0,
            gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79,
            pAtm: 1.0, gfAnchorDepthM: anchor
        )
        return r.ceiling
    }

    /// '천장 ≤ 수심'을 만족하는 가장 얕은 수심 = 다이버가 실제로 올라갈 수 있는 한계.
    private func shallowestAllowed(_ engine: DecoEngine,
                                   tissues: [Double],
                                   anchor: Double,
                                   gfLow: Double,
                                   gfHigh: Double) async -> Double {
        var d = 0.0
        while d <= 60.0 {
            let c = await ceilingAt(engine, depth: d, tissues: tissues, anchor: anchor,
                                    gfLow: gfLow, gfHigh: gfHigh)
            if c <= d + 1e-9 { return d }
            d += 0.05
        }
        return 60.0
    }

    // MARK: - (a) GF-High가 운용 천장에 실제로 반영된다

    func testGFHighActuallyMovesTheOperationalCeiling() async {
        // 같은 GF-Low(40)에 GF-High만 70 vs 95. 수정 전에는 두 한계가 완전히 동일했다.
        let e1 = DecoEngine(), e2 = DecoEngine()
        let low = await bottomDive(e1, depth: 40.0, minutes: 25, gfLow: 0.40, gfHigh: 0.70)
        let high = await bottomDive(e2, depth: 40.0, minutes: 25, gfLow: 0.40, gfHigh: 0.95)

        XCTAssertTrue(low.decoRequired && high.decoRequired, "40m 25분은 GF40에서 감압 다이브여야 한다")

        let limLow = await shallowestAllowed(e1, tissues: low.tissuesPN2, anchor: low.gfAnchorDepthM,
                                             gfLow: 0.40, gfHigh: 0.70)
        let limHigh = await shallowestAllowed(e2, tissues: high.tissuesPN2, anchor: high.gfAnchorDepthM,
                                              gfLow: 0.40, gfHigh: 0.95)

        // GF-High가 관대할수록 더 얕게 올라갈 수 있어야 한다.
        XCTAssertLessThan(limHigh, limLow - 0.5,
                          "GF-High 95가 70보다 최소 0.5m는 얕은 한계를 줘야 한다 — 같으면 자기참조 고정점이 재발한 것 (70→\(limLow)m, 95→\(limHigh)m)")
    }

    // MARK: - (b) 앱의 감압 계획을 따라도 앱의 천장을 위반하지 않는다

    func testFollowingOwnScheduleNeverViolatesOwnCeiling() async {
        let gfLow = 0.40, gfHigh = 0.80
        let engine = DecoEngine()
        var r = await bottomDive(engine, depth: 40.0, minutes: 25, gfLow: gfLow, gfHigh: gfHigh)
        XCTAssertTrue(r.decoRequired, "테스트 전제: 감압 다이브")
        XCTAssertFalse(r.decoSchedule.isEmpty, "테스트 전제: 감압 스케줄 존재")

        var tissues = r.tissuesPN2
        var anchor = r.gfAnchorDepthM

        // 계획의 각 정지를 지시된 시간만큼 소화하고, 다음 정지에 '도착한 순간'의 천장을 검사한다.
        let plan = r.decoSchedule
        for (i, stop) in plan.enumerated() {
            for _ in 0..<max(1, stop.minutes) {
                r = await engine.tick(
                    depthMeters: stop.depth, dtSeconds: 60,
                    tissuesPN2: tissues, maxDepth: 40.0,
                    gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79,
                    pAtm: 1.0, gfAnchorDepthM: anchor
                )
                tissues = r.tissuesPN2
                anchor = r.gfAnchorDepthM
            }
            let nextDepth = (i + 1 < plan.count) ? plan[i + 1].depth : 0.0
            let ceilingThere = await ceilingAt(engine, depth: nextDepth, tissues: tissues,
                                               anchor: anchor, gfLow: gfLow, gfHigh: gfHigh)
            // AlarmEngine의 CRITICAL 천장 위반 조건: 수심 < 천장.
            XCTAssertLessThanOrEqual(ceilingThere, nextDepth + 0.1,
                                     "계획대로 \(stop.depth)m를 \(stop.minutes)분 소화하고 \(nextDepth)m로 올라갔는데 천장이 \(ceilingThere)m — 앱이 자기 계획을 따르는 다이버에게 CRITICAL 알람을 울린다")
        }
    }

    // MARK: - (c) 앵커는 상승 중 얕아지지 않는다(래치)

    func testAnchorIsLatchedAndDoesNotFollowTheCeilingUpward() async {
        let gfLow = 0.40, gfHigh = 0.80
        let engine = DecoEngine()
        let r0 = await bottomDive(engine, depth: 40.0, minutes: 25, gfLow: gfLow, gfHigh: gfHigh)
        let latched = r0.gfAnchorDepthM
        XCTAssertGreaterThan(latched, 0, "감압 다이브는 앵커를 래치해야 한다")
        XCTAssertEqual(latched.truncatingRemainder(dividingBy: 3.0), 0, accuracy: 1e-9,
                       "앵커는 3m 격자의 실제 정지 수심이어야 한다")

        // 3m 정지에서 오래 배출시켜 천장이 크게 내려가도 앵커는 유지되어야 한다.
        var tissues = r0.tissuesPN2
        var anchor = latched
        for _ in 0..<40 {
            let r = await engine.tick(
                depthMeters: 3.0, dtSeconds: 60,
                tissuesPN2: tissues, maxDepth: 40.0,
                gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79,
                pAtm: 1.0, gfAnchorDepthM: anchor
            )
            tissues = r.tissuesPN2
            // 의무가 남아 있는 동안에는 앵커가 절대 얕아지지 않는다.
            if r.decoRequired {
                XCTAssertEqual(r.gfAnchorDepthM, latched, accuracy: 1e-9,
                               "감압 의무가 지속되는 동안 앵커가 \(latched)m → \(r.gfAnchorDepthM)m로 이동했다 — 래치가 깨졌다")
            } else {
                // 의무 해소 시에는 0으로 놓아준다(다음 에피소드가 새로 래치).
                XCTAssertEqual(r.gfAnchorDepthM, 0, accuracy: 1e-9,
                               "감압 의무 해소 후에는 앵커를 해제해야 한다")
            }
            anchor = r.gfAnchorDepthM
        }
    }

    // MARK: - 재하강으로 의무가 커지면 앵커는 더 깊게 갱신된다

    func testAnchorDeepensWhenObligationGrows() async {
        let gfLow = 0.40, gfHigh = 0.80
        let engine = DecoEngine()
        let shallow = await bottomDive(engine, depth: 30.0, minutes: 30, gfLow: gfLow, gfHigh: gfHigh)
        XCTAssertTrue(shallow.decoRequired, "테스트 전제: 30m 30분이 감압 다이브")
        let a1 = shallow.gfAnchorDepthM

        // 같은 다이빙에서 45m로 재하강 → 첫 정지가 깊어져야 하고 앵커도 따라 깊어져야 한다.
        var tissues = shallow.tissuesPN2
        var anchor = a1
        var r: DecoResult!
        for _ in 0..<10 {
            r = await engine.tick(
                depthMeters: 45.0, dtSeconds: 60,
                tissuesPN2: tissues, maxDepth: 45.0,
                gfLow: gfLow, gfHigh: gfHigh, fN2: 0.79,
                pAtm: 1.0, gfAnchorDepthM: anchor
            )
            tissues = r.tissuesPN2
            anchor = r.gfAnchorDepthM
        }
        XCTAssertGreaterThan(anchor, a1,
                             "재하강으로 의무가 커졌는데 앵커가 \(a1)m에서 움직이지 않았다 — 깊어지는 방향 갱신이 빠졌다")
    }
}
