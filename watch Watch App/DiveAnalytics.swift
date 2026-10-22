//
//  DiveAnalytics.swift
//  DiveComputer
//
//  AI 기반 다이빙 퍼포먼스 분석 엔진
//  Watch + iPhone 공용 (양쪽 타겟에 복사)
//
//  ⚠️ DISCLAIMER: 모든 분석 결과는 참고용 정보(Informational Only)이며,
//  감압 계산, 의학적 판단, 안전 장비를 대체하지 않습니다.
//

import Foundation

// MARK: - 1Hz Dive Sample (핵심 데이터 단위)

/// 1초 간격으로 수집하는 다이빙 원시 데이터
struct DiveSample: Codable {
    let timestamp: TimeInterval   // 다이빙 시작 후 경과 시간 (초)
    let depth: Double             // 수심 (m)
    let heartRate: Int            // 심박수 (bpm, 0 = 데이터 없음)
    let temperature: Double       // 수온 (°C)
    let heading: Double           // 나침반 방위 (0-359°)
    let ascentRate: Double        // 상승/하강 속도 (m/s, 음수=상승)
    let ndl: Int                  // 무감압 한계 (분)
    let ceiling: Double           // 감압 정지 수심 (m)
    let tissueLoad: Double        // 최대 조직 부하율 (0~1)
}

// MARK: - Dive Sample Buffer (Watch에서 실시간 수집)

/// Watch에서 다이빙 중 1Hz 데이터를 버퍼링
@MainActor
class DiveSampleBuffer {
    private(set) var samples: [DiveSample] = []
    private let maxSamples = 7200  // 최대 2시간 (7200초)

    var count: Int { samples.count }
    var isEmpty: Bool { samples.isEmpty }
    var duration: TimeInterval {
        guard let last = samples.last else { return 0 }
        return last.timestamp
    }

    func append(_ sample: DiveSample) {
        samples.append(sample)
        // 메모리 보호: 2시간 초과 시 오래된 샘플 일괄 제거 (성능 최적화)
        if samples.count > maxSamples {
            let removeCount = max(1, samples.count - maxSamples + 600) // 10분치 일괄 제거로 O(n) 빈도 감소
            samples.removeFirst(removeCount)
        }
    }

    func reset() {
        samples.removeAll()
    }

    /// 최근 N초 샘플 반환
    func recentSamples(_ seconds: Int) -> ArraySlice<DiveSample> {
        let startIndex = max(0, samples.count - seconds)
        return samples[startIndex...]
    }

    /// JSON 데이터로 인코딩 (iPhone 전송용)
    func encode() -> Data? {
        try? JSONEncoder().encode(samples)
    }

    /// JSON 데이터에서 복원
    static func decode(from data: Data) -> [DiveSample]? {
        try? JSONDecoder().decode([DiveSample].self, from: data)
    }
}

// MARK: - Personal Baseline (개인 기저 데이터)

/// 다이빙 히스토리 기반 개인화 베이스라인
struct PersonalBaseline: Codable {
    var restingHR: Double = 72.0          // 수중 안정 심박 (최근 5회 평균)
    var avgSAC: Double = 15.0             // 평균 SAC (L/min at surface)
    var avgMaxDepth: Double = 18.0        // 평균 최대 수심
    var avgDuration: TimeInterval = 2400  // 평균 다이빙 시간 (초)
    var avgRiskIndex: Double = 25.0       // 평균 Risk Index
    var diveCount: Int = 0                // 학습에 사용된 다이빙 횟수
    /// avgSAC 학습에 실제로 쓰인 **실측** SAC 표본 수.
    /// v2.0.1 (감사 3라운드, 오너 결정 #4): 아이폰 사본과 같은 계약. 워치에는 SPG 입력 수단이 없어
    ///   실제로는 늘 0이다(생성부가 measuredSAC: nil을 넘긴다). 구 저장본에는 키가 없다 — 아래 init(from:).
    var sacSampleCount: Int = 0

    // 구간별 SAC 베이스라인
    var sacShallow: Double = 14.0     // 0-10m
    var sacMid: Double = 16.0         // 10-20m
    var sacDeep: Double = 19.0        // 20-30m
    var sacVeryDeep: Double = 22.0    // 30m+

    /// 실측 SAC 유효 범위 — 아이폰 사본과 같은 값(근거는 그쪽 주석).
    static let measuredSACRange: ClosedRange<Double> = 5...40

    /// 새 다이빙 데이터로 베이스라인 업데이트 (지수 이동 평균)
    mutating func update(with session: DiveSessionSummary) {
        // 입력값 유효성 검증 — 비현실적 값은 무시
        guard session.maxDepth > 0.5, session.maxDepth < 200 else {
            diveLog("⚠️ Baseline update skipped: invalid maxDepth \(session.maxDepth)")
            return
        }
        guard session.duration > 30, session.duration < 14400 else {  // 30초~4시간
            diveLog("⚠️ Baseline update skipped: invalid duration \(session.duration)")
            return
        }
        // v2.0.1: 입력이 '실측 SAC(있을 때만)'로 바뀌었다 — nil(실측 없음)은 이 가드와 무관하다.
        if let sac = session.measuredSAC, sac < 0 {
            diveLog("⚠️ Baseline update skipped: invalid measured SAC \(sac)")
            return
        }

        let alpha: Double = diveCount < 5 ? 0.5 : 0.2  // 초기엔 빠르게 학습

        if session.baselineHR > 40 && session.baselineHR < 150 {
            restingHR = restingHR * (1 - alpha) + session.baselineHR * alpha
        }
        avgMaxDepth = avgMaxDepth * (1 - alpha) + session.maxDepth * alpha
        avgDuration = avgDuration * (1 - alpha) + session.duration * alpha
        if session.avgRiskIndex >= 0, session.avgRiskIndex <= 100 {
            avgRiskIndex = avgRiskIndex * (1 - alpha) + session.avgRiskIndex * alpha
        }
        // v2.0.1 (감사 3라운드, 오너 결정 #4): SAC는 독립 실측 표본만 학습한다 — 아이폰 사본과 같은 규칙
        //   (첫 표본 시드, 처음 5개 누적 평균, 이후 α=0.2, 5~40 L/min 밖은 제외).
        //   종전 워치 생성부는 `avgSAC: baseline.avgSAC`, 즉 자기 값을 자기에게 넣고 있었다.
        if let sac = session.measuredSAC, Self.measuredSACRange.contains(sac) {
            let sacAlpha = max(0.2, 1.0 / Double(sacSampleCount + 1))
            avgSAC = avgSAC * (1 - sacAlpha) + sac * sacAlpha
            sacSampleCount += 1
        }
        diveCount += 1
    }

    // MARK: Persistence

    private static let key = "personalBaseline"

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    static func load() -> PersonalBaseline {
        guard let data = UserDefaults.standard.data(forKey: key),
              let baseline = try? JSONDecoder().decode(PersonalBaseline.self, from: data)
        else { return PersonalBaseline() }
        return baseline
    }
}

extension PersonalBaseline {
    /// v2.0.1 (감사 3라운드): 구 저장본 하위호환 — 합성 Codable은 없는 키를 기본값으로 채우지 않고
    ///   실패한다(load()의 try?가 삼켜 학습된 기저가 초기화된다). 기존 키는 필수, 새 키만 선택.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        restingHR = try c.decode(Double.self, forKey: .restingHR)
        avgSAC = try c.decode(Double.self, forKey: .avgSAC)
        avgMaxDepth = try c.decode(Double.self, forKey: .avgMaxDepth)
        avgDuration = try c.decode(TimeInterval.self, forKey: .avgDuration)
        avgRiskIndex = try c.decode(Double.self, forKey: .avgRiskIndex)
        diveCount = try c.decode(Int.self, forKey: .diveCount)
        sacSampleCount = try c.decodeIfPresent(Int.self, forKey: .sacSampleCount) ?? 0
        sacShallow = try c.decode(Double.self, forKey: .sacShallow)
        sacMid = try c.decode(Double.self, forKey: .sacMid)
        sacDeep = try c.decode(Double.self, forKey: .sacDeep)
        sacVeryDeep = try c.decode(Double.self, forKey: .sacVeryDeep)
    }
}

/// 다이빙 세션 요약 (베이스라인 업데이트용)
struct DiveSessionSummary: Codable {
    let maxDepth: Double
    let duration: TimeInterval
    let baselineHR: Double        // 초반 5분 평균 HR
    let avgRiskIndex: Double
    /// **실측** 표면 환산 SAC(L/min) — 워치에는 SPG 입력 수단이 없어 항상 nil이다.
    /// v2.0.1 (감사 3라운드, 오너 결정 #4): 종전 `avgSAC: Double`에 워치는 baseline.avgSAC(자기 값)를,
    ///   아이폰은 baseline에서 파생된 추정 SAC를 넣었다 — 둘 다 자기 출력을 입력으로 되먹이는 순환이다.
    let measuredSAC: Double?
}

// MARK: - Risk Index (실시간 위험도 지표)

/// Risk Index 계산 컴포넌트
struct RiskComponents: Codable {
    var heartRate: Double = 0     // H(t): 심박 스트레스 (0-100)
    var depthChange: Double = 0   // D(t): 수심 변동성 (0-100)
    var ascentRate: Double = 0    // A(t): 상승속도 위험 (0-100)
    var thermal: Double = 0       // T(t): 수온 스트레스 (0-100)
    var repetitive: Double = 0    // R(t): 반복 다이빙 인자 (0-100)
}

/// Risk Level 분류
enum RiskLevel: String, Codable {
    case low = "LOW"              // 0-25
    case moderate = "MODERATE"    // 26-50
    case elevated = "ELEVATED"    // 51-75
    case high = "HIGH"            // 76-100

    init(index: Int) {
        switch index {
        case 0...25: self = .low
        case 26...50: self = .moderate
        case 51...75: self = .elevated
        default: self = .high
        }
    }
}

/// Risk Index 가중치
struct RiskWeights {
    var heartRate: Double    = 0.30  // w₁
    var depthChange: Double  = 0.20  // w₂
    var ascentRate: Double   = 0.25  // w₃
    var thermal: Double      = 0.10  // w₄
    var repetitive: Double   = 0.15  // w₅
}

// MARK: - Real-Time Analyzer (Watch에서 실행)

/// Watch에서 1초마다 실행되는 경량 실시간 분석기
@MainActor
class RealTimeAnalyzer {

    private let weights = RiskWeights()
    private var baseline: PersonalBaseline
    private var surfaceIntervalHours: Double = 24.0

    // 슬라이딩 윈도우 (최근 N초 캐시)
    private var recentDepths: [Double] = []   // 최근 10초 수심
    private var recentHR: [Int] = []          // 최근 30초 심박
    private let depthWindowSize = 10
    private let hrWindowSize = 30

    // 출력 (Published 대신 직접 읽기)
    private(set) var riskIndex: Int = 0
    private(set) var riskLevel: RiskLevel = .low
    private(set) var components = RiskComponents()
    private(set) var stressDetected: Bool = false
    private(set) var estimatedBreathRate: Double = 0  // 추정 호흡수 (회/분)

    init(baseline: PersonalBaseline? = nil) {
        self.baseline = baseline ?? .load()
    }

    /// 표면 휴식 시간 설정 (반복 다이빙 계산용)
    func setSurfaceInterval(hours: Double) {
        surfaceIntervalHours = hours
    }

    func updateBaseline(_ newBaseline: PersonalBaseline) {
        self.baseline = newBaseline
    }

    /// 매 초 호출 — 핵심 계산
    func tick(depth: Double, heartRate: Int, ascentRate: Double, temperature: Double) {
        // 슬라이딩 윈도우 업데이트
        recentDepths.append(depth)
        if recentDepths.count > depthWindowSize { recentDepths.removeFirst() }

        if heartRate > 0 {
            recentHR.append(heartRate)
            if recentHR.count > hrWindowSize { recentHR.removeFirst() }
        }

        // 각 컴포넌트 계산
        components.heartRate = computeHeartRateStress(heartRate)
        components.depthChange = computeDepthChangeStress()
        components.ascentRate = computeAscentRateRisk(ascentRate)
        components.thermal = computeThermalStress(temperature)
        components.repetitive = computeRepetitiveFactor()

        // 가중 합산
        let raw = weights.heartRate * components.heartRate
                 + weights.depthChange * components.depthChange
                 + weights.ascentRate * components.ascentRate
                 + weights.thermal * components.thermal
                 + weights.repetitive * components.repetitive

        riskIndex = min(100, max(0, Int(raw)))
        riskLevel = RiskLevel(index: riskIndex)

        // 스트레스 감지 (Risk > 50 or HR 급등)
        stressDetected = riskIndex > 50 || detectHRSpike()

        // 호흡수 추정 (HR 기반)
        estimatedBreathRate = estimateBreathRate(heartRate)
    }

    /// 다이빙 종료 시 리셋
    func reset() {
        recentDepths.removeAll()
        recentHR.removeAll()
        riskIndex = 0
        riskLevel = .low
        components = RiskComponents()
        stressDetected = false
        estimatedBreathRate = 0
    }

    // MARK: - Component Calculations

    /// H(t) — 심박 스트레스 (0~100)
    private func computeHeartRateStress(_ currentHR: Int) -> Double {
        guard currentHR > 0 else { return 0 }
        let baseHR = baseline.restingHR
        guard baseHR > 0 else { return 0 }

        // 심박 상승률 = (현재 - 기저) / 기저
        let elevation = (Double(currentHR) - baseHR) / baseHR

        // 50% 상승 → 100점 (선형 스케일링)
        return min(100, max(0, elevation / 0.5 * 100))
    }

    /// D(t) — 수심 변동성 (0~100)
    private func computeDepthChangeStress() -> Double {
        guard recentDepths.count >= 3 else { return 0 }

        let mean = recentDepths.reduce(0, +) / Double(recentDepths.count)
        let variance = recentDepths.map { ($0 - mean) * ($0 - mean) }
                                   .reduce(0, +) / Double(recentDepths.count)
        let stdDev = sqrt(variance)

        // stdDev < 0.5m = 안정, > 5m = 불안정
        return min(100, max(0, (stdDev - 0.5) / 4.5 * 100))
    }

    /// A(t) — 상승속도 위험 (0~100)
    private func computeAscentRateRisk(_ rate: Double) -> Double {
        let ratePerMin = rate * 60  // m/min

        // 하강 or 정지 → 0
        guard ratePerMin < 0 else { return 0 }

        let absRate = abs(ratePerMin)
        // DAN 권장 9m/min 이하, 한계 18m/min
        return min(100, max(0, (absRate - 9) / 9 * 100))
    }

    /// T(t) — 수온 스트레스 (0~100)
    private func computeThermalStress(_ temp: Double) -> Double {
        let optimal = 26.0
        let deviation = abs(temp - optimal)
        // 24-28°C = 0점, <12°C or >40°C = 100점
        return min(100, max(0, (deviation - 2) / 14 * 100))
    }

    /// R(t) — 반복 다이빙 인자 (0~100)
    private func computeRepetitiveFactor() -> Double {
        // 24시간 이상 → 0점, 1시간 이하 → 100점
        guard surfaceIntervalHours < 24 else { return 0 }
        // v1.1.2 (2026-06): 기존 (1-SI/24) 선형식은 SI=1h에서 95.8점뿐이라 "1시간 → 100" 주석과 불일치했음.
        //   SI≤1h를 100점으로 포화시키고 1~24h를 선형 감쇠 → 모든 SI에서 기존값 이상(잔여N2 패널티 약화 없음, 보수적).
        guard surfaceIntervalHours > 1 else { return 100 }
        return max(0, (1 - (surfaceIntervalHours - 1) / 23) * 100)
    }

    // MARK: - Detection Helpers

    /// 10초 내 20bpm 이상 급등 감지 (min/max 비교로 비단조 스파이크도 감지)
    private func detectHRSpike() -> Bool {
        guard recentHR.count >= 10 else { return false }
        let recent10 = Array(recentHR.suffix(10))
        guard let minHR = recent10.min(), let maxHR = recent10.max() else { return false }
        return (maxHR - minHR) > 20
    }

    /// HR 기반 호흡수 추정 (Lindholm & Lundgren, 2006 근사)
    /// 일반 성인: 호흡수 ≈ HR / 4 ~ HR / 5
    private func estimateBreathRate(_ hr: Int) -> Double {
        guard hr > 40 else { return 0 }
        return Double(hr) / 4.5
    }
}

// MARK: - Stress Zone Detection (다이빙 후 분석)

/// 스트레스가 감지된 구간
struct StressZone: Codable, Identifiable {
    let id: UUID
    let startTime: TimeInterval   // 다이빙 시작 후 (초)
    let endTime: TimeInterval
    let avgDepth: Double
    let peakHR: Int
    let avgRiskIndex: Double
    let trigger: StressTrigger

    var duration: TimeInterval { endTime - startTime }

    init(startTime: TimeInterval, endTime: TimeInterval, avgDepth: Double,
         peakHR: Int, avgRiskIndex: Double, trigger: StressTrigger) {
        self.id = UUID()
        self.startTime = startTime
        self.endTime = endTime
        self.avgDepth = avgDepth
        self.peakHR = peakHR
        self.avgRiskIndex = avgRiskIndex
        self.trigger = trigger
    }
}

/// 스트레스 유발 원인
enum StressTrigger: String, Codable {
    case hrSpike = "HR_SPIKE"              // 10초 내 HR 20bpm 급등
    case rapidAscent = "RAPID_ASCENT"      // 12m/min 초과 5초 이상
    case coldExposure = "COLD_EXPOSURE"    // 15°C 미만 3분 이상
    case depthOscillation = "YOYO"         // 10초 내 3m 이상 진동
    case ndlApproach = "NDL_APPROACH"      // NDL < 5분 진입
}

// MARK: - SAC Profile (구간별 공기소비 분석)

/// 수심 구간별 SAC 분석 결과
struct SACProfile: Codable, Identifiable {
    let id: UUID
    let depthBand: DepthBand
    let estimatedSAC: Double     // L/min at surface (추정)
    let sampleCount: Int         // 구간 체류 시간 (초)
    let avgHR: Double            // 구간 평균 심박
    let confidence: Double       // 0~1 (데이터 양 기반 신뢰도)

    init(depthBand: DepthBand, estimatedSAC: Double, sampleCount: Int,
         avgHR: Double, confidence: Double) {
        self.id = UUID()
        self.depthBand = depthBand
        self.estimatedSAC = estimatedSAC
        self.sampleCount = sampleCount
        self.avgHR = avgHR
        self.confidence = confidence
    }
}

/// 수심 구간
enum DepthBand: String, Codable, CaseIterable {
    case shallow  = "0-10m"
    case mid      = "10-20m"
    case deep     = "20-30m"
    case veryDeep = "30m+"

    /// 해당 수심 범위에 속하는지 확인 (반개방 구간: 경계값 중복 방지)
    func contains(_ depth: Double) -> Bool {
        switch self {
        case .shallow:  return depth >= 0 && depth < 10
        case .mid:      return depth >= 10 && depth < 20
        case .deep:     return depth >= 20 && depth < 30
        case .veryDeep: return depth >= 30
        }
    }
}

// MARK: - Dive Report (다이빙 후 AI 리포트)

/// 다이빙 종합 분석 리포트
/// v3.3: 경량 다이빙 프로필 포인트 (차트 렌더용)
struct DepthProfilePoint: Codable {
    let t: Int          // 다이빙 시작 후 경과 시간 (초)
    let depth: Double   // 수심 (m)
    let temp: Double?   // 수온 (°C, 옵셔널)
    let hr: Int?        // 심박수 (bpm, 옵셔널)
}

struct DiveReport: Codable, Identifiable {
    let id: UUID
    let diveDate: Date
    let diveScore: Int                       // 0-100 종합 점수
    let summary: String                      // 자연어 요약
    let stressZones: [StressZone]
    let sacProfiles: [SACProfile]
    let riskTimeline: [Int]                  // 1초 단위 risk index 배열
    let recommendations: [String]
    let comparison: DiveComparison
    let maxDepth: Double
    let duration: TimeInterval
    let avgHR: Double
    let maxHR: Int
    /// v3.3: 실제 다이빙 수심 프로필 (차트용)
    let depthProfile: [DepthProfilePoint]?

    // v1.2 (audit4): id 기본인자 추가 — iPhone copy와 대칭 유지(CloudKit round-trip id 보존).
    //                워치는 현재 직접 호출하지 않지만 기본인자라 무위험, 잠재 divergence 버그 예방.
    init(id: UUID = UUID(),
         diveDate: Date, diveScore: Int, summary: String,
         stressZones: [StressZone], sacProfiles: [SACProfile],
         riskTimeline: [Int], recommendations: [String],
         comparison: DiveComparison, maxDepth: Double,
         duration: TimeInterval, avgHR: Double, maxHR: Int,
         depthProfile: [DepthProfilePoint]? = nil) {
        self.id = id
        self.diveDate = diveDate
        self.diveScore = diveScore
        self.summary = summary
        self.stressZones = stressZones
        self.sacProfiles = sacProfiles
        self.riskTimeline = riskTimeline
        self.recommendations = recommendations
        self.comparison = comparison
        self.maxDepth = maxDepth
        self.duration = duration
        self.avgHR = avgHR
        self.maxHR = maxHR
        self.depthProfile = depthProfile
    }

    // v3.3: 기존 저장 리포트(depthProfile 없음) 하위 호환
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        diveDate = try container.decode(Date.self, forKey: .diveDate)
        diveScore = try container.decode(Int.self, forKey: .diveScore)
        summary = try container.decode(String.self, forKey: .summary)
        stressZones = try container.decode([StressZone].self, forKey: .stressZones)
        sacProfiles = try container.decode([SACProfile].self, forKey: .sacProfiles)
        riskTimeline = try container.decode([Int].self, forKey: .riskTimeline)
        recommendations = try container.decode([String].self, forKey: .recommendations)
        comparison = try container.decode(DiveComparison.self, forKey: .comparison)
        maxDepth = try container.decode(Double.self, forKey: .maxDepth)
        duration = try container.decode(TimeInterval.self, forKey: .duration)
        avgHR = try container.decode(Double.self, forKey: .avgHR)
        maxHR = try container.decode(Int.self, forKey: .maxHR)
        depthProfile = try container.decodeIfPresent([DepthProfilePoint].self, forKey: .depthProfile)
    }
}

/// 개인 평균 대비 비교
struct DiveComparison: Codable {
    let sacVsAvg: Double       // +0.12 = 12% 더 많이 소비
    let hrVsAvg: Double        // -0.05 = 5% 더 안정
    let maxDepthVsAvg: Double  // +3.2 = 3.2m 더 깊음
    let durationVsAvg: Double  // +480 = 8분 더 길게
}

// MARK: - Dive Analysis Engine (iPhone에서 실행)


// v1.1.7 (2026-09 구조 정리): 워치 사본 DiveAnalysisEngine(470줄)을 제거했다.
//   어디서도 인스턴스화되지 않았고(참조 0), iPhone 사본(DiveComputer/DiveAnalytics.swift)과
//   점수 산식이 이미 갈라져 있었다. AI 리포트는 iPhone에서만 생성되며 워치는 샘플만 전송한다.
//   죽은 채 갈라진 안전·점수 로직은 다음 편집자에게 잘못된 단일 소스를 제시하므로 남기지 않는다.



// MARK: - ═══════════════════════════════════════════
// MARK:   DiveReport 동적 로컬라이즈 (표시 시점에 현재 언어로 생성)
// MARK: ═══════════════════════════════════════════

extension DiveReport {

    /// 현재 시스템 언어에 맞춘 요약 (저장된 원본 데이터 기반 동적 생성)
    var localizedSummary: String {
        // 빈 리포트 (score == 0, 데이터 없음)
        if diveScore == 0 && stressZones.isEmpty && maxDepth == 0 {
            return "analysis.empty.summary".localized
        }
        return localizedScubaSummary
    }

    /// 현재 시스템 언어에 맞춘 권장사항 (저장된 원본 데이터 기반 동적 생성)
    var localizedRecommendations: [String] {
        // 빈 리포트
        if diveScore == 0 && stressZones.isEmpty && maxDepth == 0 {
            return ["analysis.empty.recommendation".localized]
        }
        return localizedScubaRecommendations
    }

    // MARK: - 스쿠버 요약 (동적)

    private var localizedScubaSummary: String {
        var parts: [String] = []

        switch diveScore {
        case 90...100:
            parts.append("analysis.summary.excellent".localized)
        case 70..<90:
            parts.append("analysis.summary.good".localized)
        case 50..<70:
            parts.append("analysis.summary.caution".localized)
        default:
            parts.append("analysis.summary.warning".localized)
        }

        if let peak = stressZones.max(by: { $0.avgRiskIndex < $1.avgRiskIndex }) {
            let depthInt = Int(peak.avgDepth)
            switch peak.trigger {
            case .hrSpike:
                parts.append(String(format: "analysis.stress.hr_spike".localized, depthInt))
            case .rapidAscent:
                parts.append("analysis.stress.rapid_ascent".localized)
            case .coldExposure:
                parts.append("analysis.stress.cold_exposure".localized)
            case .ndlApproach:
                parts.append("analysis.stress.ndl_approach".localized)
            case .depthOscillation:
                parts.append("analysis.stress.depth_oscillation".localized)
            }
        }

        // v1.1.2 (2026-06): SAC 추정치 기반 순환 비교(sacVsAvg) 표시 억제 (트랜스미터 부재)
        // if comparison.sacVsAvg > 0.1 {
        //     parts.append(String(format: "analysis.sac.high".localized, Int(comparison.sacVsAvg * 100)))
        // } else if comparison.sacVsAvg < -0.1 {
        //     parts.append(String(format: "analysis.sac.low".localized, Int(abs(comparison.sacVsAvg) * 100)))
        // }

        return parts.joined(separator: " ")
    }

    // MARK: - 스쿠버 권장사항 (동적)

    private var localizedScubaRecommendations: [String] {
        var recs: [String] = []

        let triggers = Set(stressZones.map(\.trigger))

        if triggers.contains(.rapidAscent) {
            recs.append("analysis.rec.rapid_ascent".localized)
        }
        if triggers.contains(.hrSpike) {
            recs.append("analysis.rec.hr_spike".localized)
        }
        if triggers.contains(.ndlApproach) {
            recs.append("analysis.rec.ndl_approach".localized)
        }
        if triggers.contains(.coldExposure) {
            recs.append("analysis.rec.cold_exposure".localized)
        }
        if triggers.contains(.depthOscillation) {
            recs.append("analysis.rec.depth_oscillation".localized)
        }
        // v1.1.2 (2026-06): high_sac 권장 억제 (SAC 추정 + 순환 비교)
        // if comparison.sacVsAvg > 0.15 {
        //     recs.append("analysis.rec.high_sac".localized)
        // }

        if diveScore >= 85 && recs.isEmpty {
            recs.append("analysis.rec.excellent".localized)
        }

        if diveScore < 70 {
            recs.append("analysis.rec.rest_2h".localized)
        } else {
            recs.append("analysis.rec.rest_1h".localized)
        }

        return recs
    }
}
