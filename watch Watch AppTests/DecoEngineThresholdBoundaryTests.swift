//
//  DecoEngineThresholdBoundaryTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 출시 전 감사) — NDL 0.3 m / Deco 0.1 m 임계의 **경계 동작 고정**.
//
//  NDL / Deco depth epsilon asymmetry is intentional for the current validated model.
//  Do not normalize without model-level validation and golden-test review.
//
//  두 임계는 **같은 숫자**를 비교한다: gfHigh 기준 surface ceiling(미터).
//    · DecoEngine.updateDecoModel   `surfaceCeilingMeters > 0.1` → decoRequired(+앵커·스케줄 4필드)
//    · DecoEngine.computeNDLMinutes `currentCeilM > 0.3`         → ndlMinutes(+predictedNDL3min)
//  그래서 (0.1, 0.3] 구간에서는 decoRequired == true 이면서 ndlMinutes >= 1 인 상태가 존재한다.
//  화면에서는 DiveMainView.applyDecoResult가 다이빙 중 NDL을 0으로 클램프해 가려지지만,
//  **엔진의 반환값 자체는 그렇다.** 이 테스트는 그 사실을 있는 그대로 고정한다 —
//  값을 통일하려는 사람이 먼저 이 계약을 보게 하기 위해서다.
//
//  종전 커버리지: DecoEngineGoldenTests가 0.3을 **자기 참조 구현에 복제**해 두고 있어
//  (ndlCeilThresholdMeters = 0.3), 엔진과 참조를 같이 바꾸면 조용히 통과한다. 0.1은 방향 일치만
//  본다. 어느 쪽도 경계를 찍어 보지 않았다.
//
//  ⚠️ 정확히 0.30 / 0.10을 만들 수는 없다. 조직압을 역산해 목표 천장을 맞추면 부동소수점 오차로
//     0.30000000000000027 처럼 `>` 쪽에 떨어진다. 그래서 경계 자체는 (a) 양옆(0.29/0.31, 0.09/0.11)을
//     엔진으로 확인하고, (b) 비교가 `>=`가 아니라 **엄격한 `>`** 라는 사실을 소스 계약으로 고정한다.
//     `>`이므로 '정확히 같음'은 임계를 넘지 않은 것으로 취급된다.
//

import XCTest
@testable import watch_Watch_App

final class DecoEngineThresholdBoundaryTests: XCTestCase {

    /// 수면 평형 조직압(bar) — 나머지 15개 구획을 여기에 둔다.
    private let equilibrium = (1.01325 - 0.0627) * 0.7808

    /// gfHigh 기준 천장이 정확히 `meters`가 되도록 구획 0을 역산한 조직 벡터.
    /// computeCeilingBar: pAllow = (p - a·gf) / (gf/b + 1 - gf) 의 역함수.
    private func tissues(ceiling meters: Double, gfHigh: Double = 0.80, pAtm: Double = 1.0) -> [Double] {
        var t = Array(repeating: equilibrium, count: 16)
        let denom = gfHigh / ZHL16C_N2.b[0] + (1.0 - gfHigh)
        t[0] = (pAtm + meters / 10.0) * denom + ZHL16C_N2.a[0] * gfHigh
        return t
    }

    /// dtSeconds 0 → 조직 로딩이 그대로 통과한다(applyTissueLoading 조기 반환). 순수 프로브.
    private func probe(ceiling meters: Double, depth: Double = 1.0) async -> DecoResult {
        await DecoEngine().tick(depthMeters: depth, dtSeconds: 0,
                                tissuesPN2: tissues(ceiling: meters),
                                maxDepth: 40.0, gfLow: 0.40, gfHigh: 0.80,
                                fN2: 0.79, pAtm: 1.0, gfAnchorDepthM: 0)
    }

    /// 하네스 검증 — 재구현으로 되짚지 않고, **전이 지점을 직접 찾아** 확인한다.
    ///
    /// 0.05 m부터 0.35 m까지 1 mm 간격으로 조직압을 역산해 넣으면서 두 출력이 뒤집히는 지점을 찾는다.
    /// 뒤집힘이 0.1 / 0.3 바로 위 한 칸에서 일어나면, (a) 역산이 목표 천장을 실제로 만들고 있고
    /// (b) 임계값이 그 자리에 있다는 것이 동시에 확인된다. `DecoResult.ceiling`으로 확인하지 않는 이유:
    /// 그 필드는 **운영 천장**(currentGF 기준)이라 여기서 조작하는 gfHigh 천장과 다른 값이다.
    func testHarnessAndThresholdsAgreeAtTheTransitionPoints() async {
        var firstDeco: Double? = nil
        var firstNDLZero: Double? = nil
        for step in 50...350 {
            let target = Double(step) / 1000.0
            let r = await probe(ceiling: target)
            if firstDeco == nil, r.decoRequired { firstDeco = target }
            if firstNDLZero == nil, r.ndlMinutes == 0 { firstNDLZero = target }
            if firstDeco != nil && firstNDLZero != nil { break }
        }
        guard let deco = firstDeco, let ndl = firstNDLZero else {
            return XCTFail("0.05~0.35 m 범위에서 전이가 일어나지 않았다 — 하네스가 천장을 움직이지 못한다")
        }
        XCTAssertEqual(deco, 0.101, accuracy: 0.0011,
                       "감압 의무 전이가 0.1 m 바로 위가 아니다(관측 \(deco) m)")
        XCTAssertEqual(ndl, 0.301, accuracy: 0.0011,
                       "NDL 전이가 0.3 m 바로 위가 아니다(관측 \(ndl) m)")
        XCTAssertLessThan(deco, ndl, "두 임계의 비대칭 방향이 뒤집혔다 — 감압 의무가 NDL보다 먼저 와야 한다")
    }

    // MARK: - Deco 임계 0.1 m

    func testDecoThreshold_below() async {
        let r = await probe(ceiling: 0.09)
        XCTAssertFalse(r.decoRequired, "천장 0.09 m에서 감압 의무가 발생했다")
        XCTAssertEqual(r.gfAnchorDepthM, 0.0, accuracy: 1e-9, "의무가 없는데 GF 앵커가 래치됐다")
        XCTAssertTrue(r.decoSchedule.isEmpty)
        XCTAssertEqual(r.firstStopDepth, 0.0, accuracy: 1e-9)
        XCTAssertEqual(r.decoStopMinutes, 0)
    }

    func testDecoThreshold_above() async {
        let r = await probe(ceiling: 0.11)
        XCTAssertTrue(r.decoRequired, "천장 0.11 m인데 감압 의무가 발생하지 않았다")
        XCTAssertGreaterThan(r.gfAnchorDepthM, 0.0, "의무가 생겼는데 GF 앵커가 래치되지 않았다")
        XCTAssertFalse(r.decoSchedule.isEmpty, "의무가 생겼는데 정지 스케줄이 비었다")
    }

    /// 명목 경계 0.10 — 조직압 역산으로는 정확히 0.10을 만들 수 없다(부동소수점).
    /// 관측 가능한 계약은 "0.09에서 아니고 0.11에서 맞다"이며, '정확히 같음'이 임계를 넘지 않는다는
    /// 규약은 소스의 엄격한 `>`가 보장한다(testSourceKeepsAsymmetryAndStrictComparison).
    func testDecoThreshold_atNominalBoundary() async {
        let below = await probe(ceiling: 0.10 - 0.0005)
        let above = await probe(ceiling: 0.10 + 0.0005)
        XCTAssertFalse(below.decoRequired, "0.1 m 바로 아래에서 감압 의무가 발생했다")
        XCTAssertTrue(above.decoRequired, "0.1 m 바로 위에서 감압 의무가 발생하지 않았다")
    }

    // MARK: - NDL 임계 0.3 m

    func testNDLThreshold_below() async {
        let r = await probe(ceiling: 0.29)
        XCTAssertEqual(r.ndlMinutes, 99, "천장 0.29 m에서 NDL 카운트다운이 시작됐다")
    }

    func testNDLThreshold_above() async {
        let r = await probe(ceiling: 0.31)
        XCTAssertEqual(r.ndlMinutes, 0, "천장 0.31 m인데 NDL이 0이 아니다")
    }

    /// 명목 경계 0.30 — 위와 같은 이유로 양옆으로 고정한다.
    func testNDLThreshold_atNominalBoundary() async {
        let below = await probe(ceiling: 0.30 - 0.0005)
        let above = await probe(ceiling: 0.30 + 0.0005)
        XCTAssertEqual(below.ndlMinutes, 99, "0.3 m 바로 아래에서 NDL 카운트다운이 시작됐다")
        XCTAssertEqual(above.ndlMinutes, 0, "0.3 m 바로 위에서 NDL이 0이 아니다")
    }

    /// 30 m에서는 NDL이 조기 반환(L403)이 아니라 루프 탈출(L417) 분기를 탄다 — 그쪽도 같은 0.3을 쓴다.
    func testNDLThreshold_loopExitBranchUsesSameValue() async {
        let below = await probe(ceiling: 0.29, depth: 30.0)
        let above = await probe(ceiling: 0.31, depth: 30.0)
        XCTAssertGreaterThan(below.ndlMinutes, 0, "0.29 m에서 이미 NDL 0이면 두 분기가 어긋난 것이다")
        XCTAssertEqual(above.ndlMinutes, 0)
    }

    // MARK: - 비대칭 자체를 고정한다

    /// (0.1, 0.3] 구간 — 의무는 있는데 NDL은 아직 남아 있다. 이것이 현재 모델의 의도된 상태다.
    func testAsymmetryProducesADeliberateDeadBand() async {
        let r = await probe(ceiling: 0.2)
        XCTAssertTrue(r.decoRequired, "0.2 m는 감압 의무 구간이어야 한다(0.1 초과)")
        XCTAssertEqual(r.ndlMinutes, 99, "0.2 m는 아직 NDL 임계(0.3) 아래여야 한다")
        // 화면에서는 가려진다는 사실도 함께 고정한다 — 엔진 값과 표시값을 혼동하지 않도록.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try? String(contentsOf: root.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                               encoding: .utf8)
        XCTAssertEqual(view?.contains("if decoRequired && isDiving") , true,
                       "표시 클램프가 사라지면 다이버가 감압 중에 NDL 잔여를 보게 된다")
    }

    /// 두 임계는 서로 다른 값이며, 비교는 엄격한 `>`다. 통일하거나 `>=`로 바꾸면 실패한다.
    func testSourceKeepsAsymmetryAndStrictComparison() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("watch Watch App/DecoEngine.swift"),
                             encoding: .utf8)
        XCTAssertTrue(src.contains("let deco = surfaceCeilingMeters > 0.1"),
                      "감압 의무 임계가 0.1이 아니거나 비교가 엄격한 `>`가 아니다")
        XCTAssertTrue(src.contains("if currentCeilM > 0.3 {"),
                      "NDL 진입 임계가 0.3이 아니거나 비교가 엄격한 `>`가 아니다")
        XCTAssertTrue(src.contains("if ceilM > 0.3 {"),
                      "NDL 전방 시뮬레이션의 임계가 0.3이 아니다 — 두 곳은 함께 움직여야 한다")
        XCTAssertTrue(src.contains("NDL / Deco depth epsilon asymmetry is intentional"),
                      "비대칭이 의도임을 밝히는 주석이 사라졌다")
    }

    /// 골든 테스트가 0.3을 자기 참조 구현에 복제해 두고 있다는 사실을 남긴다 —
    /// 엔진만 바꾸면 골든이 잡지만, 둘을 함께 바꾸면 조용히 통과한다는 뜻이다.
    func testGoldenSuiteStillPinsTheSameNDLValue() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let golden = try String(contentsOf: root.appendingPathComponent("DecoEngineGoldenTests.swift"),
                                encoding: .utf8)
        XCTAssertTrue(golden.contains("private static let ndlCeilThresholdMeters = 0.3"),
                      "골든 테스트의 참조 임계가 달라졌다 — 엔진과 함께 검토할 것")
    }
}
