//
//  RouteEstimatorMetricsTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (감사 3라운드 F073/F094/F095/F096/F097/F106/F115) — 추정 수중 경로(dead-reckoning)의 사후 로그 지표.
//
//  이 산출물은 감압·알람에 들어가지 않지만, 아이폰 로그 상세의 '평균 속도(활발)'·'탐색 패턴'·'굴곡도'·'추정 조류'
//  카드로 그대로 표시된다. 고친 결함과 각 테스트:
//    · F073/F097  나침반 화면이 `--°`로 거절한 방위가 같은 초에 dx/dy로 적분됐다        → testF073_*
//    · F094       GPS 보정(조류·끝점 오차)이 경로 길이·평균/최대 속도에 더해졌다          → testF094_*
//    · F095       굴곡도·패턴이 출수 fix 유무로 뒤집혔다(분모 = GPS 두 점 거리)            → testF095_*
//    · F096       `displacement > 1.0` 절벽 — 0.8 m '직선형 1.0' / 1.2 m '탐색형 582'     → testF096_*
//    · F106/F115  잔차 전체를 '조류'로, 5 m 문턱은 수용 fix 정확도(100 m)와 무관            → testF115_*, testF106_*
//                 (예산 = fix 정확도 + 속도·방위 모델 오차(적분 경로 × 0.5) + 방위 무효 구간 이동. 예산을 넘는
//                  모델 오차는 여전히 '조류'에 섞인다 — F106은 부분 해결, 카드 문구는 오너 결정)
//
//  합성 트랙은 전부 보정 전(물 기준) 샘플로 만든다. 옛 코드에서 실패하는 값은 각 테스트 주석에 적었다.
//

import XCTest
@testable import watch_Watch_App

final class RouteEstimatorMetricsTests: XCTestCase {

    // MARK: - Helpers

    private let entry = DiveCoordinate(latitude: 33.25, longitude: 126.5)

    /// 입수점 기준 대지(對地) 변위(동쪽, 북쪽 m)에 놓인 출수 좌표 — RouteEstimator.meterDelta의 정확한 역함수.
    private func exitCoordinate(east: Double, north: Double) -> DiveCoordinate {
        let lat2 = entry.latitude + north / 111_000.0
        let latMid = (entry.latitude + lat2) / 2.0
        let lon2 = entry.longitude + east / (111_000.0 * cos(latMid * .pi / 180.0))
        return DiveCoordinate(latitude: lat2, longitude: lon2)
    }

    /// 1초 간격 물 기준 트랙. legs = (방위°, 길이 m). 마지막 스텝은 남은 길이만큼.
    private func track(_ legs: [(headingDeg: Double, meters: Double)],
                       speed: Double,
                       activity: Double = 0) -> [DiveRouteSample] {
        var out = [DiveRouteSample(t: 0, heading: legs.first?.headingDeg ?? 0, depth: 10,
                                   dx: 0, dy: 0, activity: activity)]
        var x = 0.0, y = 0.0, t = 0
        for leg in legs {
            var remaining = leg.meters
            let rad = leg.headingDeg * .pi / 180.0
            while remaining > 1e-9 {
                let step = min(speed, remaining)
                remaining -= step
                t += 1
                x += step * sin(rad)
                y += step * cos(rad)
                out.append(DiveRouteSample(t: t, heading: leg.headingDeg, depth: 10,
                                           dx: x, dy: y, activity: activity))
            }
        }
        return out
    }

    /// 방위 무효로 위치를 적분하지 않은 tick을 n개 이어 붙인다(위치 그대로, 시간만 흐름).
    private func appendHeld(_ samples: [DiveRouteSample], count: Int, activity: Double = 0) -> [DiveRouteSample] {
        var out = samples
        guard let last = samples.last else { return out }
        for k in 1...count {
            out.append(DiveRouteSample(t: last.t + k, heading: last.heading, depth: 10,
                                       dx: last.dx, dy: last.dy, activity: activity))
        }
        return out
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    // MARK: - F094: 속도·경로 길이는 물 기준

    /// 250 m를 0.25 m/s로 곧게 헤엄친 다이브. 출수 fix가 DR 끝점보다 1 km 북쪽(조류)이어도
    /// 평균·최대 속도와 경로 길이는 헤엄친 만큼이어야 한다.
    /// 옛 코드: 보정된 스텝으로 계산 → 평균 1.031 m/s('활발'), 최대 1.031, 경로 1030.8 m.
    @MainActor
    func testF094_speedAndPathLengthIgnoreTheGPSCorrection() async throws {
        let samples = track([(90, 250)], speed: 0.25)
        let est = RouteEstimator()
        let none = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil, explicitSamples: samples))
        let fixed = try XCTUnwrap(est.finalize(entryPoint: entry,
                                               exitPoint: exitCoordinate(east: 250, north: 1000),
                                               explicitSamples: samples))

        XCTAssertEqual(fixed.metrics.avgSpeedMps, 0.25, accuracy: 1e-6)
        XCTAssertEqual(fixed.metrics.avgSpeedMps, none.metrics.avgSpeedMps, accuracy: 1e-9)
        XCTAssertEqual(fixed.metrics.maxSpeedMps, 0.25, accuracy: 1e-6)
        XCTAssertEqual(fixed.metrics.pathLengthM, 250, accuracy: 1e-6)

        // 저장·3D 표시용 경로는 여전히 GPS 출수점에 맞춰진다(보정 자체는 유지).
        let last = try XCTUnwrap(fixed.samples.last)
        XCTAssertEqual(last.dx, 250, accuracy: 0.5)
        XCTAssertEqual(last.dy, 1000, accuracy: 0.5)
    }

    /// AOD 재개로 30초가 한 스텝에 합쳐져도 최대 속도는 m/s여야 한다.
    /// 옛 코드: `step`(m)을 그대로 m/s로 써 25.5 'm/s'.
    @MainActor
    func testF094_maxSpeedDividesByTheStepsElapsedTime() async throws {
        let samples = [
            DiveRouteSample(t: 0, heading: 90, depth: 10, dx: 0, dy: 0, activity: 1),
            DiveRouteSample(t: 1, heading: 90, depth: 10, dx: 0.5, dy: 0, activity: 1),
            DiveRouteSample(t: 31, heading: 90, depth: 10, dx: 26.0, dy: 0, activity: 1),
        ]
        let result = try XCTUnwrap(RouteEstimator().finalize(entryPoint: nil, exitPoint: nil,
                                                             explicitSamples: samples))
        XCTAssertLessThanOrEqual(result.metrics.maxSpeedMps, RouteEstimator.maxSpeedMps + 1e-9)
        XCTAssertEqual(result.metrics.maxSpeedMps, 0.85, accuracy: 1e-9)
    }

    // MARK: - F095: 패턴은 출수 fix 유무로 뒤집히지 않는다

    /// ㄷ자(동 100 → 북 100 → 서 100) — 물 기준 굴곡도 3.0, '탐색형'.
    /// 옛 코드: 출수 fix가 입수점 300 m 북쪽이면 분모가 GPS 두 점 거리가 돼 굴곡도 1.357 '직선형'.
    @MainActor
    func testF095_patternIsTheSameWithAndWithoutAnExitFix() async throws {
        let samples = track([(90, 100), (0, 100), (270, 100)], speed: 0.5)
        let est = RouteEstimator()
        let none = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil, explicitSamples: samples))
        let fixed = try XCTUnwrap(est.finalize(entryPoint: entry,
                                               exitPoint: exitCoordinate(east: 0, north: 300),
                                               explicitSamples: samples))

        XCTAssertEqual(none.metrics.patternType, .exploratory)
        XCTAssertEqual(fixed.metrics.patternType, none.metrics.patternType)
        XCTAssertEqual(fixed.metrics.tortuosity, none.metrics.tortuosity, accuracy: 1e-9)
        XCTAssertEqual(fixed.metrics.tortuosity, 3.0, accuracy: 1e-6)
        XCTAssertEqual(fixed.metrics.displacementM, none.metrics.displacementM, accuracy: 1e-9)
    }

    // MARK: - F096: 굴곡도에 절벽이 없다

    /// 350 m 나갔다가 거의 제자리로 돌아온 다이브 — 끝점이 0.8 m / 1.2 m.
    /// 옛 코드: 0.8 m → 굴곡도 1.0 '직선형', 1.2 m → 582.3 '탐색형'.
    @MainActor
    func testF096_returnToStartHasNoCliffAtOneMetre() async throws {
        let est = RouteEstimator()
        let near = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil,
                                              explicitSamples: track([(90, 350), (270, 349.2)], speed: 0.4)))
        let far = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil,
                                             explicitSamples: track([(90, 350), (270, 348.8)], speed: 0.4)))

        XCTAssertEqual(near.metrics.displacementM, 0.8, accuracy: 1e-6)
        XCTAssertEqual(far.metrics.displacementM, 1.2, accuracy: 1e-6)
        XCTAssertTrue(near.metrics.tortuosity.isFinite && far.metrics.tortuosity.isFinite)
        XCTAssertEqual(near.metrics.tortuosity, far.metrics.tortuosity, accuracy: 0.05,
                       "끝점 0.4 m 차이로 굴곡도가 갈라진다")
        XCTAssertNotEqual(near.metrics.patternType, .straight,
                          "700 m를 헤엄쳐 제자리로 돌아온 다이브가 '직선형'이다")
        // 폐합 반경(경로의 10%, 최소 10 m) 안으로 돌아온 다이브는 순환형이다.
        XCTAssertEqual(near.metrics.patternType, .loop)
        XCTAssertEqual(far.metrics.patternType, .loop)
    }

    /// 끝점을 0 m → 150 m로 0.5 m씩 옮기며 굴곡도가 연속이고 유한·상한 안인지 본다.
    /// 옛 코드: 1 m를 넘는 순간 1.0 → 465로 튄다.
    @MainActor
    func testF096_tortuosityIsContinuousAcrossTheWholeReturnRange() async throws {
        let est = RouteEstimator()
        var previous: Double? = nil
        var back = 350.0
        while back >= 200.0 {
            let r = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil,
                                               explicitSamples: track([(90, 350), (270, back)], speed: 2.0)))
            let tort = r.metrics.tortuosity
            XCTAssertTrue(tort.isFinite)
            XCTAssertGreaterThanOrEqual(tort, 1.0)
            XCTAssertLessThanOrEqual(tort, 1.0 / RouteEstimator.closureRadiusPathFraction + 1e-9)
            if let p = previous {
                XCTAssertLessThan(abs(tort - p), 0.5,
                                  "끝점 0.5 m 이동에 굴곡도가 \(p) → \(tort)로 튄다 (back=\(back))")
            }
            previous = tort
            back -= 0.5
        }
    }

    // MARK: - F115/F106: fix 자체의 오차 안에 드는 잔차는 조류가 아니다

    /// DR 끝점과 GPS 출수점이 30 m 차이 — 두 fix의 정확도 합보다 작으면 조류로 내지 않는다.
    /// 옛 코드: 30 m > 5 m 문턱이라 0.03 m/s '추정 조류'가 표시됐다.
    @MainActor
    func testF115_residualWithinUnknownFixAccuracyIsNotACurrent() async throws {
        let samples = track([(90, 250)], speed: 0.25)
        let r = try XCTUnwrap(RouteEstimator().finalize(entryPoint: entry,
                                                        exitPoint: exitCoordinate(east: 250, north: 30),
                                                        explicitSamples: samples))
        XCTAssertNil(r.metrics.currentDriftMps,
                     "정확도를 모르는 fix(최대 100 m 수용) 두 개의 30 m 차이를 조류로 표시한다")
        XCTAssertNil(r.metrics.currentDriftBearing)
    }

    /// v2.0.1 (F106 재검토): 예산에 모델 오차 항(적분 경로 × 0.5)이 들어가, 원래의 250 m 트랙에서는 그 항(125 m)이
    ///   fix 정확도 차이를 가린다. 같은 계약(문턱이 fix 자신의 정확도를 따른다)을 적분 경로가 짧은 트랙
    ///   (20 m, 1000 s — 모델 항 10 m)으로 다시 고정한다. 잔차·기대값(30 m → 0.03 m/s, 600 m → 0.6 m/s)은 그대로다.
    @MainActor
    func testF115_driftThresholdFollowsTheFixesOwnAccuracy() async throws {
        let samples = track([(90, 20)], speed: 0.02)   // 1000 s, 적분 경로 20 m
        let est = RouteEstimator()
        let exit30 = exitCoordinate(east: 20, north: 30)

        let loose = try XCTUnwrap(est.finalize(entryPoint: entry, exitPoint: exit30,
                                               entryAccuracyM: 20, exitAccuracyM: 20,
                                               explicitSamples: samples))
        XCTAssertNil(loose.metrics.currentDriftMps, "30 m 잔차는 20 m + 20 m fix 오차(+ 모델 10 m) 안이다")

        let tight = try XCTUnwrap(est.finalize(entryPoint: entry, exitPoint: exit30,
                                               entryAccuracyM: 5, exitAccuracyM: 5,
                                               explicitSamples: samples))
        let drift = try XCTUnwrap(tight.metrics.currentDriftMps, "30 m 잔차는 5 m + 5 m fix 오차(+ 모델 10 m)를 넘는다")
        XCTAssertEqual(drift, 0.03, accuracy: 1e-4)
        let bearing = try XCTUnwrap(tight.metrics.currentDriftBearing)
        XCTAssertLessThan(min(bearing, 360 - bearing), 1.0, "잔차는 정북 방향이다")

        // 정확도를 몰라도 수용 상한 두 개(200 m)를 넘는 잔차는 여전히 표시한다.
        let big = try XCTUnwrap(est.finalize(entryPoint: entry,
                                             exitPoint: exitCoordinate(east: 20, north: 600),
                                             explicitSamples: samples))
        XCTAssertEqual(try XCTUnwrap(big.metrics.currentDriftMps), 0.6, accuracy: 1e-3)
    }

    /// 방위가 무효라 적분하지 못한 이동은 잔차에 섞여 있다 — 그만큼은 조류로 귀속하지 않는다.
    /// 경로 길이·평균 속도는 방위와 무관하므로 그 구간도 되살린다(무효 구간을 건너뛰어 거리가 줄지 않게).
    @MainActor
    func testF106_movementDuringInvalidHeadingIsNeitherLostNorCalledACurrent() async throws {
        // 500 s 유효(동 50 m, 0.1 m/s) + 500 s 방위 무효(활동성 0 → 모델 속도 0.10 m/s → 50 m)
        let samples = appendHeld(track([(90, 50)], speed: 0.1), count: 500)
        let est = RouteEstimator()

        let none = try XCTUnwrap(est.finalize(entryPoint: nil, exitPoint: nil, explicitSamples: samples))
        XCTAssertEqual(none.metrics.pathLengthM, 100, accuracy: 1e-6)
        XCTAssertEqual(none.metrics.avgSpeedMps, 0.1, accuracy: 1e-6)
        XCTAssertEqual(none.metrics.displacementM, 50, accuracy: 1e-6)
        XCTAssertEqual(none.metrics.patternType, .straight)

        // 예산 = 5 + 5 + 모델(적분 50 m × 0.5 = 25) + 무효 구간 50 = 85 m.
        // 잔차 40 m → 조류 아님. 무효 구간 항이 없으면 예산 35 m라 표시되므로 이 줄이 그 항을 고정한다.
        let within = try XCTUnwrap(est.finalize(entryPoint: entry,
                                                exitPoint: exitCoordinate(east: 50, north: 40),
                                                entryAccuracyM: 5, exitAccuracyM: 5,
                                                explicitSamples: samples))
        XCTAssertNil(within.metrics.currentDriftMps)

        // 잔차 100 m > 85 m → 표시.
        // v2.0.1 (F106 재검토): 종전 80 m(예산 60 m 기준)는 모델 오차 항이 더해진 예산(85 m) 안이라,
        //   '예산을 넘으면 표시한다'는 같은 계약을 예산 밖 잔차 100 m로 다시 고정한다.
        let beyond = try XCTUnwrap(est.finalize(entryPoint: entry,
                                                exitPoint: exitCoordinate(east: 50, north: 100),
                                                entryAccuracyM: 5, exitAccuracyM: 5,
                                                explicitSamples: samples))
        XCTAssertEqual(try XCTUnwrap(beyond.metrics.currentDriftMps), 0.10, accuracy: 1e-4)
    }

    /// 방위가 내내 유효한 평범한 45분 다이브 — 모델이 속도를 과소 추정해 DR 경로가 540 m, GPS 출수점은 같은 방향으로
    /// 240 m 더 나가 있다(fix 5 m 두 개). 이 잔차는 속도 모델 오차이지 조류가 아니다.
    /// af79992 코드: 예산 = 5 + 5 = 10 m → 240 m를 '0.089 m/s 조류(정동)'로 표시했다.
    @MainActor
    func testF106_speedModelErrorAlongAValidHeadingTrackIsNotACurrent() async throws {
        let samples = track([(90, 540)], speed: 0.2)   // 2700 s, 방위 무효 구간 없음
        let est = RouteEstimator()

        let along = try XCTUnwrap(est.finalize(entryPoint: entry,
                                               exitPoint: exitCoordinate(east: 780, north: 0),
                                               entryAccuracyM: 5, exitAccuracyM: 5,
                                               explicitSamples: samples))
        XCTAssertNil(along.metrics.currentDriftMps,
                     "속도 모델 오차(경로의 44%)를 '추정 조류'로 표시한다")
        XCTAssertNil(along.metrics.currentDriftBearing)

        // 방위 편향(≈24°)으로 끝점이 옆으로 240 m 벗어난 경우도 같다.
        let sideways = try XCTUnwrap(est.finalize(entryPoint: entry,
                                                  exitPoint: exitCoordinate(east: 540, north: 240),
                                                  entryAccuracyM: 5, exitAccuracyM: 5,
                                                  explicitSamples: samples))
        XCTAssertNil(sideways.metrics.currentDriftMps)

        // 모델 오차로 설명되지 않는 표류(예산 280 m를 넘는 600 m)는 여전히 표시한다 — 게이트가 카드를 죽이지 않는다.
        let drifted = try XCTUnwrap(est.finalize(entryPoint: entry,
                                                 exitPoint: exitCoordinate(east: 540, north: 600),
                                                 entryAccuracyM: 5, exitAccuracyM: 5,
                                                 explicitSamples: samples))
        XCTAssertEqual(try XCTUnwrap(drifted.metrics.currentDriftMps), 600.0 / 2700.0, accuracy: 1e-4)
        let bearing = try XCTUnwrap(drifted.metrics.currentDriftBearing)
        XCTAssertLessThan(min(bearing, 360 - bearing), 1.0, "잔차는 정북 방향이다")
    }

    @MainActor
    func testF106_driftBudgetIsFixAccuracyPlusModelErrorPlusHeldMovement() async throws {
        // 평범한 다이브의 속도 모델 오차(≈43%)를 거를 수 있어야 한다 — 검증 노트의 25%로는 못 거른다.
        XCTAssertGreaterThanOrEqual(RouteEstimator.driftModelErrorPathFraction, 0.45)

        let f = RouteEstimator.driftModelErrorPathFraction
        XCTAssertEqual(RouteEstimator.driftAttributionBudgetM(entryAccuracyM: 5, exitAccuracyM: 5,
                                                              integratedLengthM: 540, heldLengthM: 0),
                       10 + f * 540, accuracy: 1e-9)
        XCTAssertEqual(RouteEstimator.driftAttributionBudgetM(entryAccuracyM: 5, exitAccuracyM: 8,
                                                              integratedLengthM: 100, heldLengthM: 30),
                       13 + f * 100 + 30, accuracy: 1e-9)
        // 정확도를 모르는 fix는 수용 상한, 비유한·음수 길이는 0으로 — 예산이 NaN이 되면 `errMag > NaN`이 늘 거짓이라
        // 조류가 조용히 사라지고, 음수면 예산이 줄어 거짓 조류가 난다.
        let ceiling = DiveRouteLocationManager.maxAcceptedHorizontalAccuracyM
        XCTAssertEqual(RouteEstimator.driftAttributionBudgetM(entryAccuracyM: nil, exitAccuracyM: nil,
                                                              integratedLengthM: .nan, heldLengthM: -5),
                       2 * ceiling, accuracy: 1e-9)
    }

    // MARK: - F073/F097: 무효 방위는 위치를 움직이지 않는다

    @MainActor
    func testF073_invalidHeadingDoesNotMoveTheRouteButKeepsTheDepthProfile() async throws {
        let est = RouteEstimator()
        est.start()
        est.tick(depth: 5, heading: 90, headingValid: true, dt: 1)
        est.tick(depth: 8, heading: 270, headingValid: false, dt: 1)
        est.tick(depth: 9, heading: 0, headingValid: false, dt: 5)
        est.end()

        let s = est.samples
        XCTAssertEqual(s.count, 3, "무효 방위 tick도 샘플(1Hz 수심 프로파일)은 남아야 한다")
        XCTAssertEqual(s.map(\.depth), [5, 8, 9])
        XCTAssertGreaterThan(s[0].dx, 0)
        XCTAssertEqual(s[1].dx, s[0].dx)
        XCTAssertEqual(s[1].dy, s[0].dy)
        XCTAssertEqual(s[2].dx, s[0].dx)
        XCTAssertEqual(s[2].dy, s[0].dy)
        XCTAssertEqual(s[1].heading, s[0].heading, accuracy: 1e-9, "무효 방위가 평활 방위를 끌어당긴다")
        XCTAssertEqual(s[2].heading, s[0].heading, accuracy: 1e-9)
    }

    /// 첫 유효 방위는 0°(정북)에서 EMA로 끌려오지 않는다.
    /// 옛 코드: 초기값 0에서 0.35 EMA → 첫 스텝이 31.5° 방향(북쪽 성분 0.085 m).
    @MainActor
    func testF073_firstValidHeadingIsNotBiasedTowardNorth() async throws {
        let est = RouteEstimator()
        est.start()
        est.tick(depth: 5, heading: 0, headingValid: false, dt: 1)
        est.tick(depth: 5, heading: 90, headingValid: true, dt: 1)
        est.end()

        let s = est.samples
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].dx, 0)
        XCTAssertEqual(s[0].dy, 0)
        XCTAssertGreaterThan(s[1].dx, 0)
        XCTAssertEqual(s[1].dy, 0, accuracy: 1e-9)
        XCTAssertEqual(s[1].heading, 90, accuracy: 1e-9)
    }

    @MainActor
    func testF073_pureStepAndSmoothingDecisions() async throws {
        XCTAssertEqual(RouteEstimator.nextSmoothedHeading(previous: 40, measured: 200, valid: false, alpha: 0.35), 40)
        XCTAssertNil(RouteEstimator.nextSmoothedHeading(previous: nil, measured: 200, valid: false, alpha: 0.35))
        XCTAssertEqual(RouteEstimator.nextSmoothedHeading(previous: nil, measured: 450, valid: true, alpha: 0.35) ?? -1,
                       90, accuracy: 1e-9)
        XCTAssertEqual(RouteEstimator.nextSmoothedHeading(previous: nil, measured: -90, valid: true, alpha: 0.35) ?? -1,
                       270, accuracy: 1e-9)
        XCTAssertEqual(RouteEstimator.nextSmoothedHeading(previous: 10, measured: .nan, valid: true, alpha: 0.35), 10)

        let held = RouteEstimator.displacementStep(smoothedHeading: 90, headingValidThisTick: false, speed: 0.5, dt: 1)
        XCTAssertEqual(held.dx, 0)
        XCTAssertEqual(held.dy, 0)
        let never = RouteEstimator.displacementStep(smoothedHeading: nil, headingValidThisTick: true, speed: 0.5, dt: 1)
        XCTAssertEqual(never.dx, 0)
        XCTAssertEqual(never.dy, 0)
        let moved = RouteEstimator.displacementStep(smoothedHeading: 90, headingValidThisTick: true, speed: 0.5, dt: 2)
        XCTAssertEqual(moved.dx, 1.0, accuracy: 1e-9)
        XCTAssertEqual(moved.dy, 0, accuracy: 1e-9)
    }

    /// 배선 — 실행할 수 없는 호출부는 소스로 고정한다.
    @MainActor
    func testF073_tickAndFinalizeCallSitesPassValidityAndAccuracy() async throws {
        let main = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(main.contains("headingValid: sensorManager.compassManager.isHeadingValid"),
                      "경로 tick이 나침반 유효성을 넘기지 않는다 — 화면이 거절한 방위가 다시 적분된다")
        XCTAssertTrue(main.contains("entryAccuracyM: DiveRouteLocationManager.shared.horizontalAccuracy(of: entry)"))
        XCTAssertTrue(main.contains("exitAccuracyM: DiveRouteLocationManager.shared.horizontalAccuracy(of: exitCoord)"))

        let est = try source("watch Watch App/RouteEstimator.swift")
        XCTAssertTrue(est.contains("func tick(depth: Double, heading: Double, headingValid: Bool, dt: Double = 1.0)"))
        XCTAssertFalse(est.contains("headingValid: Bool = true"),
                       "유효성에 기본값 true가 생겼다 — 새 호출부가 빠뜨리면 무효 방위가 조용히 적분된다")
    }

    // MARK: - 출수·입수 fix 위생 (잔차에 섞이는 GPS 오차원)

    /// 출수 캡처 시작 전에 측정된 캐시 위치(입수 전 위치)는 출수점이 될 수 없다.
    @MainActor
    func testExitCaptureRejectsACachedFixMeasuredBeforeCaptureStarted() async throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: 10,
                                                            measuredAt: start.addingTimeInterval(-120),
                                                            notBefore: start))
        XCTAssertTrue(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: 10,
                                                           measuredAt: start.addingTimeInterval(2),
                                                           notBefore: start))
        XCTAssertTrue(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: 99.9,
                                                           measuredAt: start, notBefore: nil))
        XCTAssertFalse(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: 100,
                                                            measuredAt: start, notBefore: nil))
        XCTAssertFalse(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: 0,
                                                            measuredAt: start, notBefore: nil))
        XCTAssertFalse(DiveRouteLocationManager.isUsableFix(horizontalAccuracy: -1,
                                                            measuredAt: start, notBefore: nil))

        let src = try source("watch Watch App/DiveRouteLocationManager.swift")
        XCTAssertTrue(src.contains("notBefore: mode == .awaitingExit ? exitCaptureStartedAt : nil"),
                      "델리게이트가 출수 대기 중 캐시 위치를 거르지 않는다")
    }

    /// 입수 fix의 나이는 수신 시각이 아니라 측정 시각으로 잰다.
    @MainActor
    func testEntryFixAgeIsMeasuredFromTheFixTimestamp() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(DiveRouteLocationManager.isEntryFixFresh(measuredAt: now.addingTimeInterval(-299),
                                                               now: now, maxAge: 300))
        XCTAssertFalse(DiveRouteLocationManager.isEntryFixFresh(measuredAt: now.addingTimeInterval(-301),
                                                                now: now, maxAge: 300))
        let src = try source("watch Watch App/DiveRouteLocationManager.swift")
        XCTAssertTrue(src.contains("latestFixTimestamp = loc.timestamp"))
        XCTAssertFalse(src.contains("latestFixTimestamp = Date()"),
                       "캐시 위치가 수신 시각으로 찍혀 5분 나이 게이트를 통과한다")
    }

    @MainActor
    func testFixAccuracyLedgerLooksUpByCoordinate() async throws {
        let a = DiveCoordinate(latitude: 33.1, longitude: 126.1)
        let b = DiveCoordinate(latitude: 33.2, longitude: 126.2)
        let c = DiveCoordinate(latitude: 33.3, longitude: 126.3)

        var ledger = FixAccuracyLedger(capacity: 2)
        ledger.record(a, accuracyM: 12)
        ledger.record(b, accuracyM: 40)
        ledger.record(c, accuracyM: 0)        // 무효 정확도는 기록하지 않는다
        ledger.record(c, accuracyM: .nan)
        XCTAssertEqual(ledger.accuracy(of: a), 12)
        XCTAssertEqual(ledger.accuracy(of: b), 40)
        XCTAssertNil(ledger.accuracy(of: c))
        XCTAssertNil(ledger.accuracy(of: nil))

        ledger.record(c, accuracyM: 8)        // 용량 2 — 가장 오래된 a가 밀려난다
        XCTAssertNil(ledger.accuracy(of: a))
        XCTAssertEqual(ledger.accuracy(of: c), 8)

        // 모르는 정확도는 수용 상한으로 가정 — 0으로 두면 GPS 잡음이 조류가 된다.
        XCTAssertEqual(RouteEstimator.fixAccuracyOrCeiling(nil), DiveRouteLocationManager.maxAcceptedHorizontalAccuracyM)
        XCTAssertEqual(RouteEstimator.fixAccuracyOrCeiling(-3), DiveRouteLocationManager.maxAcceptedHorizontalAccuracyM)
        XCTAssertEqual(RouteEstimator.fixAccuracyOrCeiling(15), 15)
    }
}
