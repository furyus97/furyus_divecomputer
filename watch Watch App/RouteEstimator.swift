//
//  RouteEstimator.swift
//  watch Watch App
//
//  추정 수중 경로 (Estimated Dive Route) — 하이브리드 Dead-Reckoning
//  ⚠️ 실제 GPS 추적이 아님. 센서 융합 기반 추정.
//
//  알고리즘:
//    - 1Hz 샘플링 (다이빙 1Hz coordinator와 정합)
//    - heading: CompassManager의 보간된 값을 EMA로 추가 평활화 — **유효한 방위만** (v2.0.1 F073)
//    - 활동성(activity): CMDeviceMotion userAcceleration magnitude의 EMA
//    - 수영속도(speed) 추정: 기본 0.10 m/s + activity × 0.55, clamp(0.02, 0.85)
//      (v2.0.1: 헤더의 옛 수치 0.25 / clamp(0.05, 0.8)는 코드와 달랐다 — 코드 값으로 정정)
//    - 변위: dx += speed·sin(heading)·dt, dy += speed·cos(heading)·dt
//    - 다이빙 종료 후 GPS exit fix가 있으면 drift correction을 샘플 순번 비례로 분산(저장 경로용)
//    - 지표(경로 길이·속도·굴곡도·패턴)는 **보정 전 물 기준** 샘플로 계산한다 (v2.0.1 F094/F095)
//
//  배터리 영향:
//    - 1Hz tick에서 가벼운 산술만 수행
//    - CMMotionManager는 50Hz로 자체 운영(다이빙 중 이미 가동), 1Hz 샘플만 가져옴
//

#if os(watchOS)
import Foundation
import CoreMotion

/// 다이빙 추정 경로 추적기
final class RouteEstimator {

    // MARK: - Constants

    /// 기본 수영 속도 (활동성 0일 때) — 측면 표류만 있는 정지 상태 (m/s)
    /// v2.0.1 (감사 3라운드 F073): tick과 computeMetrics가 같은 속도 모델을 쓰도록 static 단일 소스로 올렸다 —
    ///   방위가 무효라 위치를 적분하지 않은 tick의 이동 거리를 지표 계산에서 같은 모델로 되살리기 위해서다.
    static let baseSpeedMps: Double = 0.10
    /// 활동성→속도 변환 계수 (m/s per unit activity)
    static let activityToSpeedScale: Double = 0.55
    /// 속도 클램프 (m/s)
    static let minSpeedMps: Double = 0.02
    static let maxSpeedMps: Double = 0.85
    /// 한 tick이 적분할 수 있는 최대 경과 시간(초) — AOD 재개 시 과대 점프 차단 (v1.1.2 상한과 같은 값)
    static let maxStepSeconds: Double = 30.0

    /// heading EMA 계수 (1Hz tick 기준 — 큰 alpha = 빠른 반응)
    private let headingEMA: Double = 0.35
    /// activity EMA 계수
    private let activityEMA: Double = 0.25

    /// 활동성 정규화 임계 — userAcceleration magnitude (g 단위)에서 활동성 1.0 도달
    private let activityNormScale: Double = 0.5

    /// 샘플 상한 — CKRecord 1MB / 페이로드 부담 / 메모리 보호 (1시간 분량 = 1Hz × 3600)
    /// 초과 시 매 2번째 샘플만 유지하는 점진 다운샘플로 자연스럽게 감소
    private let maxSamples: Int = 3600

    // MARK: - State

    private(set) var samples: [DiveRouteSample] = []
    private(set) var isRunning: Bool = false

    private var startTimestamp: TimeInterval = 0
    /// v2.0.1 (감사 3라운드 F073): nil = 이번 다이브에서 아직 유효한 방위를 한 번도 받지 못함.
    ///   종전에는 0(정북)으로 시작해 첫 유효 방위가 EMA로 0°에서 끌려오며 몇 초간 북쪽 성분을 만들었고,
    ///   권한 거부·자기 간섭으로 방위가 끝내 오지 않으면 다이브 전체가 정북 직선으로 적분됐다.
    private var smoothedHeading: Double? = nil
    private var smoothedActivity: Double = 0
    private var accumulatedX: Double = 0  // 동쪽 누적 (m)
    private var accumulatedY: Double = 0  // 북쪽 누적 (m)

    private let motionManager = CMMotionManager()

    // MARK: - Lifecycle

    /// 다이빙 시작 시 호출
    func start() {
        samples.removeAll(keepingCapacity: true)
        smoothedHeading = nil
        smoothedActivity = 0
        accumulatedX = 0
        accumulatedY = 0
        startTimestamp = Date().timeIntervalSince1970
        isRunning = true

        // DeviceMotion 50Hz 시작 (현재 활동성 측정 전용 — 가벼움)
        if motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive {
            motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
            motionManager.startDeviceMotionUpdates()
        }

        diveLog("🗺️ RouteEstimator: started")
    }

    /// 다이빙 1Hz tick에서 호출
    /// - Parameters:
    ///   - depth: 현재 수심 (m)
    ///   - heading: 현재 자북 heading (0~360°), CompassManager에서 보간된 값
    ///   - headingValid: 이 방위를 믿어도 되는가(CompassManager.isHeadingValid). 기본값을 두지 않는다 —
    ///         새 호출부가 유효성을 빠뜨리면 컴파일이 멈추게 해, 무효 방위가 조용히 적분되던 결함이 돌아오지 않게 한다.
    ///   - dt: 직전 tick 이후 실제 경과 시간(초). AOD/백그라운드에서 1Hz 타이머가 정지하면
    ///         여러 초가 한 번의 tick으로 합쳐지므로 실제 dt로 변위를 적분한다(기본 1.0).
    // v1.1.2 (2026-06): dt 파라미터 추가 — AOD/백그라운드 타이머 정지 시 dead-reckoning 거리 과소집계 방지.
    // v2.0.1 (감사 3라운드 F073/F097): 나침반 화면이 `--°`로 거절한 방위(headingAccuracy < 0, 권한 없음)가
    //   같은 초에 dx/dy로 적분돼 로그·CloudKit·3D 경로와 '추정 조류'에 저장됐다. 무효 tick은 **위치를 적분하지 않고**
    //   (마지막 위치 유지) 샘플은 그대로 남긴다 — routeSamples[].depth는 아이폰에 가는 유일한 1Hz 수심 프로파일이라
    //   tick 자체를 건너뛰면 그 다이브의 수심 프로파일이 사라진다. 이동 거리는 방위와 무관하므로
    //   computeMetrics가 활동성·경과 시간으로 되살린다(heldStepLength).
    func tick(depth: Double, heading: Double, headingValid: Bool, dt: Double = 1.0) {
        guard isRunning else { return }

        // dt 위생화: 시계 역행/0(클램프 실패)은 1초로, AOD 재개 시의 거대 점프는 상한으로 차단.
        //   route는 GPS가 아닌 추정치이며 거리 과대표시(stale clock)가 더 오해를 부르므로 보수적으로 클램프.
        // v1.1.2 (2026-06): 정상 1Hz는 ~1초, AOD 재개는 수~수십초 → 30초 상한이면 통상 정지를 보정하면서 과대점프 차단.
        let dtStep = (dt > 0 && dt.isFinite) ? min(dt, RouteEstimator.maxStepSeconds) : 1.0

        // 1. heading 평활화 — 유효한 방위만 반영(원형 보간, 360° 경계 처리). 첫 유효 방위는 그대로 시드.
        smoothedHeading = RouteEstimator.nextSmoothedHeading(previous: smoothedHeading,
                                                              measured: heading,
                                                              valid: headingValid,
                                                              alpha: headingEMA)

        // 2. 활동성 측정 — userAcceleration magnitude 기반 (방위 유효성과 무관하게 갱신)
        let rawActivity = currentActivityLevel()
        smoothedActivity = smoothedActivity * (1 - activityEMA) + rawActivity * activityEMA

        // 3. 수영 속도 추정
        let speed = RouteEstimator.modelSpeed(activity: smoothedActivity)

        // 4. 변위 누적 (실제 dt로 적분 — 위생화·클램프된 dtStep)
        //    heading 0° = 북쪽, 90° = 동쪽 (compass 표준)
        // v1.1.2 (2026-06): speed·dt 로 적분 — 타이머 정지로 합쳐진 초만큼 거리를 채워 과소집계 보정.
        let step = RouteEstimator.displacementStep(smoothedHeading: smoothedHeading,
                                                   headingValidThisTick: headingValid,
                                                   speed: speed,
                                                   dt: dtStep)
        accumulatedX += step.dx
        accumulatedY += step.dy

        // 5. 샘플 저장
        let t = Int(Date().timeIntervalSince1970 - startTimestamp)
        samples.append(DiveRouteSample(
            t: t,
            heading: smoothedHeading ?? 0,
            depth: depth,
            dx: accumulatedX,
            dy: accumulatedY,
            activity: smoothedActivity
        ))
        // 상한 초과 시 매 2번째 샘플만 유지 — 1Hz → 0.5Hz → 0.25Hz로 점진 감소
        if samples.count > maxSamples {
            samples = stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
        }
    }

    /// 다이빙 종료 시 호출 — 메모리 정리만 수행. drift 보정은 별도 호출.
    func end() {
        isRunning = false
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        diveLog("🗺️ RouteEstimator: ended with \(samples.count) samples")
    }

    /// drift 보정 — GPS exit fix가 있을 때만 의미 있음
    /// - Parameters:
    ///   - entryPoint: 입수 GPS 좌표
    ///   - exitPoint: 출수 GPS 좌표 (수면 복귀 후 얻음)
    ///   - entryAccuracyM / exitAccuracyM: 각 fix의 horizontalAccuracy(m). 모르면 nil —
    ///     그때는 수용 상한(DiveRouteLocationManager.maxAcceptedHorizontalAccuracyM)을 가정한다.
    /// - Returns: 보정된 샘플 배열 + 메트릭
    /// - Parameter explicitSamples: nil이면 인스턴스의 현재 샘플을 쓴다.
    ///   v2.0 (2026-09, 감사 2라운드): 다이브 **종료 시점의 스냅샷**을 넘길 수 있게 열어 둔다.
    ///   이 추정기는 DiveViewModel이 소유한 단일 공유 인스턴스라, 출수 GPS를 기다리는 30초 사이에
    ///   재하강이 일어나면 start()의 samples.removeAll()이 직전 다이브의 샘플을 지운다.
    ///   호출부가 종료 시점에 스냅샷해 두면 그 경로를 잃지 않는다.
    func finalize(entryPoint: DiveCoordinate?,
                  exitPoint: DiveCoordinate?,
                  entryAccuracyM: Double? = nil,
                  exitAccuracyM: Double? = nil,
                  explicitSamples: [DiveRouteSample]? = nil) -> (samples: [DiveRouteSample], metrics: DiveRouteMetrics)? {
        let samples = explicitSamples ?? self.samples
        guard !samples.isEmpty else { return nil }

        var corrected = samples

        // Drift correction — 실제 GPS exit이 있고 entry도 있으면 수행 (저장·3D 표시용 경로)
        if let entry = entryPoint, let exit = exitPoint, let last = samples.last {
            // entry → exit 실제 벡터 (m 단위)
            let (actualDx, actualDy) = RouteEstimator.meterDelta(from: entry, to: exit)

            // 추정 끝점과의 오차
            let errDx = actualDx - last.dx
            let errDy = actualDy - last.dy

            // 샘플 순번 비례로 분산 (선형 누적 — 마지막 샘플 가중치 1)
            let total = Double(samples.count)
            if total > 1 {
                for i in 0..<samples.count {
                    let weight = Double(i) / (total - 1)
                    corrected[i].dx += errDx * weight
                    corrected[i].dy += errDy * weight
                }
            }
            diveLog("🗺️ RouteEstimator: drift correction Δx=\(String(format: "%.1f", errDx))m Δy=\(String(format: "%.1f", errDy))m")
        }

        // v2.0.1 (감사 3라운드 F094/F095): 지표는 **보정 전** 샘플로 계산한다. 종전에는 보정된 샘플을 넘겨
        //   (a) 매 스텝에 조류·GPS 끝점 오차 err/(N-1)이 더해져 경로 길이·평균/최대 속도가 대지 기준으로 부풀었고
        //       (250 m를 0.25 m/s로 헤엄친 다이브 + 출수 fix 1 km 차 → 평균 1.03 m/s, '활발'),
        //   (b) 굴곡도의 분모가 GPS 두 점 거리가 돼, 같은 다이브가 출수 fix 유무로 '탐색형'↔'직선형'으로 뒤집혔다.
        let metrics = RouteEstimator.computeMetrics(
            rawSamples: samples,
            entryPoint: entryPoint,
            exitPoint: exitPoint,
            entryAccuracyM: entryAccuracyM,
            exitAccuracyM: exitAccuracyM
        )
        return (corrected, metrics)
    }

    // MARK: - Activity

    private func currentActivityLevel() -> Double {
        guard let m = motionManager.deviceMotion else { return 0 }
        let a = m.userAcceleration
        let mag = sqrt(a.x*a.x + a.y*a.y + a.z*a.z)
        // 정규화: activityNormScale를 1.0으로 매핑, clamp 0~1.5
        return min(1.5, mag / activityNormScale)
    }
}

// MARK: - Pure Helpers (테스트 가능)

extension RouteEstimator {

    /// 활동성 → 추정 수영 속도(m/s). tick과 computeMetrics의 단일 속도 모델.
    static func modelSpeed(activity: Double) -> Double {
        let raw = baseSpeedMps + activity * activityToSpeedScale
        guard raw.isFinite else { return baseSpeedMps }
        return max(minSpeedMps, min(maxSpeedMps, raw))
    }

    /// 한 tick의 방위 평활화.
    /// v2.0.1 (감사 3라운드 F073): 무효 방위는 상태를 바꾸지 않는다(직전 값 유지). 첫 유효 방위는 EMA 없이 그대로 시드한다.
    static func nextSmoothedHeading(previous: Double?, measured: Double, valid: Bool, alpha: Double) -> Double? {
        guard valid, measured.isFinite else { return previous }
        let normalized = normalizeDegrees(measured)
        guard let previous = previous else { return normalized }
        return circularEMA(prev: previous, new: normalized, alpha: alpha)
    }

    /// 한 tick의 (동쪽, 북쪽) 변위.
    /// v2.0.1 (감사 3라운드 F073): **이번 tick의 방위가 유효할 때만** 적분한다. 직전 유효 방위로 이어 붙이지 않는다 —
    ///   수 분 묵은 방위로 그린 직선은 그럴듯해 보이는 조작 데이터라, '제자리'보다 더 오해를 부른다.
    static func displacementStep(smoothedHeading: Double?,
                                 headingValidThisTick: Bool,
                                 speed: Double,
                                 dt: Double) -> (dx: Double, dy: Double) {
        guard headingValidThisTick, let h = smoothedHeading, speed.isFinite, dt.isFinite else { return (0, 0) }
        let rad = h * .pi / 180.0
        return (speed * sin(rad) * dt, speed * cos(rad) * dt)
    }

    /// 원형(0~360°) EMA — heading 360→0 경계 안전
    static func circularEMA(prev: Double, new: Double, alpha: Double) -> Double {
        var diff = new - prev
        if diff > 180 { diff -= 360 }
        if diff < -180 { diff += 360 }
        return normalizeDegrees(prev + diff * alpha)
    }

    static func normalizeDegrees(_ d: Double) -> Double {
        var r = d.truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        return r
    }

    /// GPS 좌표 두 점 사이의 (동쪽 m, 북쪽 m) 변위
    static func meterDelta(from a: DiveCoordinate, to b: DiveCoordinate) -> (Double, Double) {
        let latMid = (a.latitude + b.latitude) / 2.0
        let dyN = (b.latitude - a.latitude) * 111_000.0
        let dxE = (b.longitude - a.longitude) * 111_000.0 * cos(latMid * .pi / 180.0)
        return (dxE, dyN)
    }
}

// MARK: - Metrics Computation

extension RouteEstimator {

    /// '출발점으로 돌아옴' 판정 반경의 하한(m).
    static let closureRadiusFloorM: Double = 10.0
    /// '출발점으로 돌아옴' 판정 반경의 경로 길이 비율 — dead-reckoning 끝점 오차는 경로 길이에 비례해 커진다.
    static let closureRadiusPathFraction: Double = 0.1

    /// 경로 지표 계산 — **보정 전(물 기준) 샘플**을 받는다.
    ///
    /// v2.0.1 (감사 3라운드 F094/F095/F096/F106/F115):
    ///   · 경로 길이·평균/최대 속도: 물 기준 스텝. 방위 무효로 위치를 적분하지 않은 스텝(위치가 정확히 그대로인 스텝)은
    ///     같은 속도 모델(활동성)×경과 시간으로 길이를 되살린다 — 이동 거리는 방위와 무관하다.
    ///   · 변위·굴곡도·패턴: 물 기준 적분 경로(방위가 유효했던 스텝)만. GPS fix 유무와 무관해 분류가 뒤집히지 않는다.
    ///     굴곡도 = 적분 길이 / max(변위, 폐합 반경) — 1 m 절벽(0.8 m → 1.0 '직선형', 1.2 m → 583 '탐색형')이 없고,
    ///     폐합 반경이 경로의 10% 이상이라 값이 10을 넘지 않는다(무한대·거대값 없음). 폐합 반경 안으로 돌아온
    ///     다이브는 '순환형'이다 — 종전 임계(1.4~2.8)로는 출발점 복귀 다이브가 구조적으로 순환형이 될 수 없었다.
    ///   · 추정 조류: GPS 입→출수 벡터 − 물 기준 추정 끝점(잔차). 잔차가 설명 가능한 오차 예산
    ///     (driftAttributionBudgetM — 두 fix의 수평 정확도 + 속도·방위 모델 오차(적분 경로의 50%) +
    ///     방위 무효 구간에서 적분하지 못한 이동 거리) 안에 들면 조류로 내지 않는다. 종전 5 m 문턱은
    ///     수용 fix 정확도(최대 100 m)보다 한 자릿수 작아 GPS 잡음을 거의 항상 '조류'로 표시했다.
    ///     ⚠️ 예산을 넘은 잔차도 조류만은 아니다 — 모델 오차가 예산보다 크면 여전히 섞여 있다(F106 부분 해결, 문구는 오너 결정).
    static func computeMetrics(
        rawSamples samples: [DiveRouteSample],
        entryPoint: DiveCoordinate?,
        exitPoint: DiveCoordinate?,
        entryAccuracyM: Double?,
        exitAccuracyM: Double?
    ) -> DiveRouteMetrics {
        guard let first = samples.first, let last = samples.last else {
            return DiveRouteMetrics(
                pathLengthM: 0, displacementM: 0, tortuosity: 1,
                avgSpeedMps: 0, maxSpeedMps: 0, activityLevel: 0,
                currentDriftBearing: nil, currentDriftMps: nil,
                patternType: .straight
            )
        }

        // 누적 경로 길이 + 최대 순간 속도
        var pathLength = 0.0          // 전체 이동 길이(적분 + 되살린 무효 방위 구간)
        var integratedLength = 0.0    // 방위가 유효해 위치로 적분된 길이(굴곡도의 분자)
        var heldLength = 0.0          // 방위 무효로 위치에 반영되지 않은 이동 길이(조류 잔차에 섞여 있다)
        var maxSpeed = 0.0
        if samples.count > 1 {
            for i in 1..<samples.count {
                let dx = samples[i].dx - samples[i-1].dx
                let dy = samples[i].dy - samples[i-1].dy
                let spanSec = max(0, Double(samples[i].t - samples[i-1].t))
                var step = sqrt(dx*dx + dy*dy)
                if dx == 0 && dy == 0 {
                    // 방위 무효 tick — 유효 방위 tick은 속도 ≥ 0.02 m/s라 변위가 정확히 0일 수 없다.
                    step = modelSpeed(activity: samples[i].activity) * min(spanSec, maxStepSeconds)
                    heldLength += step
                } else {
                    integratedLength += step
                }
                pathLength += step
                // v2.0.1: 종전 `step`(m)을 그대로 m/s로 썼다 — AOD 재개로 30초가 합쳐진 스텝이 25 'm/s'가 됐다.
                let speed = step / max(spanSec, 1)
                if speed > maxSpeed { maxSpeed = speed }
            }
        }

        // 직선 거리 — entry(0,0) → 물 기준 추정 끝점
        let displacement = sqrt(last.dx*last.dx + last.dy*last.dy)

        let closureRadius = max(closureRadiusFloorM, closureRadiusPathFraction * integratedLength)
        let returnedToStart = integratedLength > closureRadius && displacement < closureRadius
        let tortuosity = max(1.0, integratedLength / max(displacement, closureRadius))

        let durationSec = max(1, Double(last.t - first.t))
        let avgSpeed = pathLength / durationSec

        // 평균 활동성
        let activitySum = samples.reduce(0.0) { $0 + $1.activity }
        let avgActivity = activitySum / Double(samples.count)

        // 조류 추정 — 잔차가 이미 알려진 오차원(두 fix의 정확도 + 속도·방위 모델 오차 + 적분하지 못한 이동)을 넘을 때만
        var driftBearing: Double? = nil
        var driftMps: Double? = nil
        if let entry = entryPoint, let exit = exitPoint {
            let (gpsDx, gpsDy) = meterDelta(from: entry, to: exit)
            let errDx = gpsDx - last.dx
            let errDy = gpsDy - last.dy
            let errMag = sqrt(errDx*errDx + errDy*errDy)
            let budget = driftAttributionBudgetM(entryAccuracyM: entryAccuracyM,
                                                 exitAccuracyM: exitAccuracyM,
                                                 integratedLengthM: integratedLength,
                                                 heldLengthM: heldLength)
            if errMag.isFinite, errMag > budget {
                driftMps = errMag / durationSec
                var bearingRad = atan2(errDx, errDy)
                if bearingRad < 0 { bearingRad += 2 * .pi }
                driftBearing = bearingRad * 180 / .pi
            }
        }

        // 탐색 패턴 분류
        let pattern: ExplorationPattern
        if returnedToStart {
            pattern = .loop
        } else if tortuosity < 1.4 {
            pattern = .straight
        } else if tortuosity < 2.8 {
            pattern = .loop
        } else {
            pattern = .exploratory
        }

        return DiveRouteMetrics(
            pathLengthM: pathLength,
            displacementM: displacement,
            tortuosity: tortuosity,
            avgSpeedMps: avgSpeed,
            maxSpeedMps: maxSpeed,
            activityLevel: avgActivity,
            currentDriftBearing: driftBearing,
            currentDriftMps: driftMps,
            patternType: pattern
        )
    }

    /// 속도·방위 모델 오차의 규모 — 방위가 유효해 위치로 적분한 경로 길이에 대한 비율.
    /// v2.0.1 (감사 3라운드 F106 재검토): 속도 모델(0.10 + 0.55·활동성)은 교정이 없고, 활동성은 손목 가속도라
    ///   핀 킥 속도와 거의 무관하다. 방위가 유효한 평범한 45분 다이브(실제 0.30 m/s, 모델 ≈0.21 m/s, 5 m fix 두 개)도
    ///   잔차가 적분 경로의 ≈43%(567 m 중 243 m)라, fix 정확도(10 m)만 예산으로 두면 속도 모델 오차가
    ///   '0.09 m/s 조류'로 표시됐다. 검증 노트가 제안한 25%로는 이 사례를 거르지 못하므로 50%로 둔다.
    ///   속도 스케일 오차는 변위에, 방위 편향은 2·sin(δ/2)·변위에 비례하고 변위 ≤ 경로라, 경로 기준이 보수적이다.
    ///   이 값을 넘는 모델 오차는 여전히 '조류'에 섞인다 — 수치를 올릴지·카드를 유지할지는 오너 결정.
    static let driftModelErrorPathFraction: Double = 0.5

    /// 잔차를 조류로 귀속하기 전에 이미 설명되는 오차 예산(m).
    /// = 입수 fix 정확도 + 출수 fix 정확도 + 모델 오차(적분 경로 × driftModelErrorPathFraction) + 방위 무효 구간 이동 길이.
    /// 서로 독립인 오차원의 **합**(상한)이다 — max로 두면 한 오차원이 다른 오차원을 가려 거짓 조류가 더 자주 나온다.
    /// 거짓 조류가 오해 방향이고, 예산을 못 넘으면 아이폰은 경로 길이 카드로 떨어진다(정보 손실 없음).
    static func driftAttributionBudgetM(entryAccuracyM: Double?,
                                        exitAccuracyM: Double?,
                                        integratedLengthM: Double,
                                        heldLengthM: Double) -> Double {
        let integrated = integratedLengthM.isFinite ? max(0, integratedLengthM) : 0
        let held = heldLengthM.isFinite ? max(0, heldLengthM) : 0
        return fixAccuracyOrCeiling(entryAccuracyM)
             + fixAccuracyOrCeiling(exitAccuracyM)
             + driftModelErrorPathFraction * integrated
             + held
    }

    /// fix 정확도를 모르면(nil·비유한·0 이하) 수용 상한을 가정한다 — 모르는 오차를 0으로 두면 GPS 잡음이 조류가 된다.
    static func fixAccuracyOrCeiling(_ accuracyM: Double?) -> Double {
        let ceiling = DiveRouteLocationManager.maxAcceptedHorizontalAccuracyM
        guard let a = accuracyM, a.isFinite, a > 0 else { return ceiling }
        return min(a, ceiling)
    }
}

#endif
