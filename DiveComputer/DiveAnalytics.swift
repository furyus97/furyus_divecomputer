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
nonisolated struct DiveSample: Codable {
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
/// iPhone판은 백그라운드 task에서 일회용 인스턴스로만 사용되므로 isolation 불필요
nonisolated class DiveSampleBuffer {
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
nonisolated struct PersonalBaseline: Codable {
    var restingHR: Double = 72.0          // 수중 안정 심박 (최근 5회 평균)
    var avgSAC: Double = 15.0             // 평균 SAC (L/min at surface)
    var avgMaxDepth: Double = 18.0        // 평균 최대 수심
    var avgDuration: TimeInterval = 2400  // 평균 다이빙 시간 (초)
    var avgRiskIndex: Double = 25.0       // 평균 Risk Index
    var diveCount: Int = 0                // 학습에 사용된 다이빙 횟수
    /// avgSAC 학습에 실제로 쓰인 **실측** SAC 표본 수 — 사용자 SPG 입력에서 계산된 값만 센다.
    /// v2.0.1 (감사 3라운드, 오너 결정 #4): 0이면 avgSAC는 한 번도 학습되지 않은 기본값이다.
    ///   Codable 하위호환: 구 저장본에는 이 키가 없다 — 아래 extension의 init(from:)이 0으로 채운다.
    var sacSampleCount: Int = 0

    // 구간별 SAC 베이스라인
    var sacShallow: Double = 14.0     // 0-10m
    var sacMid: Double = 16.0         // 10-20m
    var sacDeep: Double = 19.0        // 20-30m
    var sacVeryDeep: Double = 22.0    // 30m+

    /// 실측 표본이 없을 때 쓰는 모집단 기본 SAC (L/min, 표면 환산) — avgSAC의 초기값과 같다.
    static let populationDefaultSAC: Double = 15.0
    /// 실측 SAC 유효 범위. 벗어나면 표본이 아니라 입력 오류·계산 잡음으로 보고 학습에서 뺀다.
    ///   5 미만은 레크리에이션 다이버가 낼 수 없는 값(대개 종료압을 크게 적은 입력),
    ///   40 초과는 공황 호흡·장비 누설 수준으로 '평소 소비'의 표본이 아니다.
    static let measuredSACRange: ClosedRange<Double> = 5...40
    /// 개인 SAC 기준을 '확정'으로 볼 최소 실측 표본 수.
    ///   3: 첫 표본이 기본값을 대체(시드)하고 처음 5개는 누적 평균이므로(update 참조) 표본 3개면
    ///   각 표본 가중이 정확히 1/3이다 — SPG 판독 오차(±5 bar)나 이례적 다이브 한 번이 기준을 혼자
    ///   결정하지 못한다. 1~2개일 때 '당신의 평균'이라 부르면 그 한두 번의 다이브를 평균이라 부르는 셈이다.
    static let minimumMeasuredSACSamples = 3
    /// 개인 SAC 기준이 확정됐는가(실측 표본 ≥ minimumMeasuredSACSamples).
    var hasPersonalSAC: Bool { sacSampleCount >= Self.minimumMeasuredSACSamples }
    /// 리포트 SAC 추정이 기대는 기준값 — 개인 기준이 확정되기 전에는 모집단 기본값을 쓴다.
    var referenceSAC: Double { hasPersonalSAC ? avgSAC : Self.populationDefaultSAC }

    /// 새 다이빙 데이터로 베이스라인 업데이트 (지수 이동 평균)
    mutating func update(with session: DiveSessionSummary) {
        // 입력값 유효성 검증 — 비현실적 값은 무시 (베이스라인 오염 방지)
        guard session.maxDepth > 0.5, session.maxDepth < 200 else { return }
        guard session.duration > 30, session.duration < 14400 else { return }  // 30초~4시간
        // audit: 워치 copy와 동일하게 음수 SAC는 베이스라인 오염이므로 세션 전체를 무시.
        //   v2.0.1: 입력이 '실측 SAC(있을 때만)'로 바뀌었다 — nil(실측 없음)은 이 가드와 무관하다.
        if let sac = session.measuredSAC, sac < 0 { return }

        let alpha: Double = diveCount < 5 ? 0.5 : 0.2  // 초기엔 빠르게 학습

        if session.baselineHR > 40 && session.baselineHR < 150 {
            restingHR = restingHR * (1 - alpha) + session.baselineHR * alpha
        }
        avgMaxDepth = avgMaxDepth * (1 - alpha) + session.maxDepth * alpha
        avgDuration = avgDuration * (1 - alpha) + session.duration * alpha
        // audit: 범위 밖(0~100) Risk Index는 EMA에서 제외 — 베이스라인 오염 방지.
        if session.avgRiskIndex >= 0, session.avgRiskIndex <= 100 {
            avgRiskIndex = avgRiskIndex * (1 - alpha) + session.avgRiskIndex * alpha
        }
        // v2.0.1 (감사 3라운드, 오너 결정 #4): SAC는 **독립 실측 표본**만 학습한다.
        //   종전 호출부는 리포트의 추정 SAC(= baseline.avgSAC × 심박 비율)를 넣었다 — 그대로 학습하면
        //   baseline이 자기 출력으로 표류하는 순환이다(당시엔 update가 avgSAC를 대입하지 않아 잠복해 있었다).
        //   EMA는 검증된 원시 표본 흐름에만 건다: 첫 표본이 기본값을 대체(α=1)하고, 처음 5개는 누적 평균
        //   (α = 1/(n+1)), 이후 α = 0.2. 모집단 기본값이 개인 기준에 섞여 들지 않는다.
        //   alpha(위)는 diveCount 기준이라 SPG를 늦게 입력하기 시작한 다이버에게 0.2가 걸린다 — 따로 쓴다.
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
    /// v2.0.1 (감사 3라운드): 구 저장본 하위호환. 합성 Codable은 프로퍼티 기본값이 있어도 **없는 키를
    ///   채우지 않고 keyNotFound로 실패**한다 — load()의 try?가 그 실패를 삼켜, 새 키 하나 때문에 학습된
    ///   심박·수심·시간 기저가 전부 초기화됐을 것이다. 기존 키는 종전과 똑같이 필수로 읽고 새 키만 선택.
    ///   extension에 두어야 PersonalBaseline()·멤버와이즈 이니셜라이저가 사라지지 않는다.
    nonisolated init(from decoder: Decoder) throws {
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
nonisolated struct DiveSessionSummary: Codable {
    let maxDepth: Double
    let duration: TimeInterval
    let baselineHR: Double        // 초반 5분 평균 HR
    let avgRiskIndex: Double
    /// **실측** 표면 환산 SAC(L/min). 사용자가 SPG 시작·종료 압력을 입력한 다이브에서만 값이 있다.
    ///
    /// v2.0.1 (감사 3라운드, 오너 결정 #4): 종전 `avgSAC: Double`에는 리포트의 **추정** SAC가 들어갔다.
    ///   그 추정은 baseline.avgSAC에서 파생되므로(computeSACProfiles) 학습하면 자기 출력으로 표류한다.
    ///   이름과 옵셔널로 계약을 드러내고, 아이폰에서 값을 채우는 곳은
    ///   iPhoneDiveViewModel.measuredSACForBaseline 하나다. 워치는 SPG 입력 수단이 없어 항상 nil.
    let measuredSAC: Double?
}

// MARK: - Risk Index (실시간 위험도 지표)

/// Risk Index 계산 컴포넌트
nonisolated struct RiskComponents: Codable {
    var heartRate: Double = 0     // H(t): 심박 스트레스 (0-100)
    var depthChange: Double = 0   // D(t): 수심 변동성 (0-100)
    var ascentRate: Double = 0    // A(t): 상승속도 위험 (0-100)
    var thermal: Double = 0       // T(t): 수온 스트레스 (0-100)
    var repetitive: Double = 0    // R(t): 반복 다이빙 인자 (0-100)
}

/// Risk Level 분류
nonisolated enum RiskLevel: String, Codable {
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
nonisolated struct RiskWeights {
    var heartRate: Double    = 0.30  // w₁
    var depthChange: Double  = 0.20  // w₂
    var ascentRate: Double   = 0.25  // w₃
    var thermal: Double      = 0.10  // w₄
    var repetitive: Double   = 0.15  // w₅
}

// MARK: - Real-Time Analyzer (Watch에서 실행)

/// Watch에서 1초마다 실행되는 경량 실시간 분석기
/// iPhone판은 `computeRiskTimeline`이 백그라운드 task 내부에서 일회용 인스턴스로 사용
nonisolated class RealTimeAnalyzer {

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

    init(baseline: PersonalBaseline = .load()) {
        self.baseline = baseline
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
nonisolated struct StressZone: Codable, Identifiable {
    let id: UUID
    let startTime: TimeInterval   // 다이빙 시작 후 (초)
    let endTime: TimeInterval
    let avgDepth: Double
    let peakHR: Int
    let avgRiskIndex: Double
    let trigger: StressTrigger

    var duration: TimeInterval { endTime - startTime }

    // v1.2 (2026-06 audit V3-hr-residue): id 기본인자 — CloudKit 업로드용 HR 제거 사본(toCKRecord)이
    //   원본 id를 보존해 라운드트립 식별 안정성 유지(DiveReport audit4 id 패턴과 동일). 기존 호출부 변경 없음.
    init(id: UUID = UUID(), startTime: TimeInterval, endTime: TimeInterval, avgDepth: Double,
         peakHR: Int, avgRiskIndex: Double, trigger: StressTrigger) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.avgDepth = avgDepth
        self.peakHR = peakHR
        self.avgRiskIndex = avgRiskIndex
        self.trigger = trigger
    }
}

/// 스트레스 유발 원인
nonisolated enum StressTrigger: String, Codable {
    case hrSpike = "HR_SPIKE"              // 10초 내 HR 20bpm 급등
    case rapidAscent = "RAPID_ASCENT"      // 12m/min 초과 5초 이상
    case coldExposure = "COLD_EXPOSURE"    // 15°C 미만 3분 이상
    case depthOscillation = "YOYO"         // 10초 내 3m 이상 진동
    case ndlApproach = "NDL_APPROACH"      // NDL < 5분 진입
}

// MARK: - SAC Profile (구간별 공기소비 분석)

/// 수심 구간별 SAC 분석 결과
nonisolated struct SACProfile: Codable, Identifiable {
    let id: UUID
    let depthBand: DepthBand
    let estimatedSAC: Double     // L/min at surface (추정)
    let sampleCount: Int         // 구간 체류 시간 (초)
    let avgHR: Double            // 구간 평균 심박
    let confidence: Double       // 0~1 (데이터 양 기반 신뢰도)

    // v1.2 (2026-06 audit V3-hr-residue): id 기본인자 — StressZone과 동일 사유(CloudKit HR 제거 사본의 id 보존).
    init(id: UUID = UUID(), depthBand: DepthBand, estimatedSAC: Double, sampleCount: Int,
         avgHR: Double, confidence: Double) {
        self.id = id
        self.depthBand = depthBand
        self.estimatedSAC = estimatedSAC
        self.sampleCount = sampleCount
        self.avgHR = avgHR
        self.confidence = confidence
    }
}

/// 수심 구간
nonisolated enum DepthBand: String, Codable, CaseIterable {
    case shallow  = "0-10m"
    case mid      = "10-20m"
    case deep     = "20-30m"
    case veryDeep = "30m+"

    /// 표시용 라벨 — 사용자 단위로 환산한다.
    ///
    /// v2.0 (2026-09, 전체 감사): SAC 프로파일 행이 `rawValue`를 그대로 찍어, 피트 사용자에게도
    ///   "0-10m / 10-20m / 20-30m / 30m+"가 나왔다. 같은 화면의 다른 수심은 ft로 그려지므로
    ///   한 화면에 두 단위가 섞였다.
    ///   ⚠️ rawValue는 Codable 영속 키이자 CloudKit 저장값이라 **바꾸면 안 된다** — 표시만 분리한다.
    var localizedLabel: String {
        let unit = AppSettings.persistedDepthUnit
        func d(_ m: Double) -> String {
            UnitConversion.formatDepth(m, unit: unit, fractionDigits: 0, withSymbol: false)
        }
        switch self {
        case .shallow:  return "0-\(d(10)) \(unit.symbol)"
        case .mid:      return "\(d(10))-\(d(20)) \(unit.symbol)"
        case .deep:     return "\(d(20))-\(d(30)) \(unit.symbol)"
        case .veryDeep: return "\(d(30))+ \(unit.symbol)"
        }
    }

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

// MARK: - Score Breakdown (점수 분해 항목)

/// 점수 분해 항목 유형
nonisolated enum BreakdownType: String, Codable {
    case base     // 기본 점수 (100)
    case penalty  // 감점 항목
    case bonus    // 가산 항목
    case total    // 최종 점수
}

/// 점수 분해 개별 항목
nonisolated struct ScoreBreakdownItem: Codable, Identifiable {
    let id: UUID
    let labelKey: String       // 로컬라이즈 키 (예: "breakdown.rapid_ascent")
    let count: Int             // 발생 횟수 또는 분 수
    let pointsPer: Int         // 항목당 점수 (예: -5)
    let totalPoints: Int       // 합계 (예: -10)
    let type: BreakdownType

    init(labelKey: String, count: Int, pointsPer: Int, totalPoints: Int, type: BreakdownType) {
        self.id = UUID()
        self.labelKey = labelKey
        self.count = count
        self.pointsPer = pointsPer
        self.totalPoints = totalPoints
        self.type = type
    }
}

// MARK: - Dive Report (다이빙 후 AI 리포트)

/// 다이빙 종합 분석 리포트
/// v3.3: 경량 다이빙 프로필 포인트 (차트 렌더용)
/// 전체 DiveSample은 300+ 필드/초 → 1시간 다이빙 3MB+
/// DepthProfilePoint는 4필드만 → 1시간 다이빙 <500KB
/// 다운샘플링으로 최대 500 포인트까지만 저장
nonisolated struct DepthProfilePoint: Codable {
    let t: Int          // 다이빙 시작 후 경과 시간 (초)
    let depth: Double   // 수심 (m)
    let temp: Double?   // 수온 (°C, 옵셔널)
    let hr: Int?        // 심박수 (bpm, 옵셔널)
}

nonisolated struct DiveReport: Codable, Identifiable {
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

    // 점수 분해 항목 (XAI — 설명 가능한 AI)
    let scoreBreakdown: [ScoreBreakdownItem]

    /// v3.3: 실제 다이빙 수심 프로필 (차트 렌더용)
    /// nil이면 구 리포트 (sin() 합성 차트 fallback)
    let depthProfile: [DepthProfilePoint]?

    // v1.2 (audit4): id 기본인자 추가 — 분석엔진 호출부는 그대로 새 UUID를 받고,
    //                CloudKit from(record:)는 recordName의 안정 id를 넘겨 라운드트립을 보존한다.
    //                (없으면 매 fetch마다 새 UUID → 재업로드 중복/삭제 부활/머지 dedup 무력화)
    init(id: UUID = UUID(),
         diveDate: Date, diveScore: Int, summary: String,
         stressZones: [StressZone], sacProfiles: [SACProfile],
         riskTimeline: [Int], recommendations: [String],
         comparison: DiveComparison, maxDepth: Double,
         duration: TimeInterval, avgHR: Double, maxHR: Int,
         scoreBreakdown: [ScoreBreakdownItem] = [],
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
        self.scoreBreakdown = scoreBreakdown
        self.depthProfile = depthProfile
    }

    // Backward-compatible Codable (기존 저장된 리포트에 scoreBreakdown/depthProfile 없을 수 있음)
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
        scoreBreakdown = try container.decodeIfPresent([ScoreBreakdownItem].self, forKey: .scoreBreakdown) ?? []
        depthProfile = try container.decodeIfPresent([DepthProfilePoint].self, forKey: .depthProfile)
    }
}

/// 개인 평균 대비 비교
nonisolated struct DiveComparison: Codable {
    let sacVsAvg: Double       // +0.12 = 12% 더 많이 소비
    let hrVsAvg: Double        // -0.05 = 5% 더 안정 · 0 = 비교 없음(심박 미측정 포함 — v2.1)
    let maxDepthVsAvg: Double  // +3.2 = 3.2m 더 깊음
    let durationVsAvg: Double  // +480 = 8분 더 길게
}

// MARK: - Dive Analysis Engine (iPhone에서 실행)

/// 다이빙 후 분석 엔진 — 1Hz 샘플 데이터를 받아 리포트 생성
nonisolated class DiveAnalysisEngine {

    private let baseline: PersonalBaseline
    private let weights = RiskWeights()

    /// '반복 다이빙 아님' 센티널 — computeRepetitiveFactor의 guard와 **같은 값**이어야 한다.
    static let noRepetitiveSurfaceIntervalHours: Double = 24.0

    /// 표층 휴식(시간) — 직전 **스쿠버** 다이브 종료부터 이번 다이브 시작까지.
    ///
    /// v2.0.1 (감사 3라운드): 생산 호출부 세 곳이 전부 이 인자를 생략해 기본값 24가 들어갔고,
    ///   computeRepetitiveFactor의 `guard surfaceIntervalHours < 24`가 24에서 항상 0을 돌려줬다 —
    ///   즉 **사용자가 볼 수 있는 리포트 중 R(t)가 0이 아닌 것이 하나도 없었다**. 방법론 시트는
    ///   같은 값을 'Risk Index의 15 %'로 광고한다. 워치 실시간 경로는 lastDiveEndTime으로 실제 SI를
    ///   넣고 있었으므로(DiveMainView), 리포트 경로만 이 보정이 빠져 있던 것이다.
    ///   duration은 초다(Models.swift) — 종료시각 = date + duration(DiveLogShareCard의 선례와 동일).
    ///   프리다이브는 스쿠버 감압 모델의 반복 인자 대상이 아니라 제외한다.
    static func surfaceIntervalHours(before diveDate: Date, logs: [DiveLog]) -> Double {
        let priorEnds: [Date] = logs.compactMap { log in
            guard (log.diveMode ?? .scuba) != .freedive else { return nil }
            let end = log.date.addingTimeInterval(log.duration)
            return end <= diveDate ? end : nil
        }
        guard let latest = priorEnds.max() else { return noRepetitiveSurfaceIntervalHours }
        let hours = diveDate.timeIntervalSince(latest) / 3600.0
        guard hours.isFinite, hours >= 0 else { return noRepetitiveSurfaceIntervalHours }
        return min(hours, noRepetitiveSurfaceIntervalHours)
    }

    init(baseline: PersonalBaseline = .load()) {
        self.baseline = baseline
    }

    /// 핵심: 전체 분석 실행 → DiveReport 반환
    func analyze(samples: [DiveSample], diveDate: Date,
                 surfaceIntervalHours: Double = 24) -> DiveReport {
        guard !samples.isEmpty else {
            return emptyReport(date: diveDate)
        }

        // 1. Risk Timeline 계산
        let riskTimeline = computeRiskTimeline(samples: samples,
                                                surfaceIntervalHours: surfaceIntervalHours)

        // 2. 스트레스 구간 감지
        let stressZones = detectStressZones(samples: samples, riskTimeline: riskTimeline)

        // 3. SAC 프로파일
        let sacProfiles = computeSACProfiles(samples: samples)

        // 4. 통계
        let maxDepth = samples.map(\.depth).max() ?? 0
        let duration = samples.last?.timestamp ?? 0
        let validHR = samples.filter { $0.heartRate > 0 }.map { Double($0.heartRate) }
        let avgHR = validHR.isEmpty ? 0 : validHR.reduce(0, +) / Double(validHR.count)
        let maxHR = samples.map(\.heartRate).max() ?? 0

        // 5. 개인 평균 대비 비교
        let comparison = computeComparison(maxDepth: maxDepth, duration: duration,
                                            avgHR: avgHR, sacProfiles: sacProfiles)

        // 6. 다이빙 점수 + 분해
        let breakdown = computeScoreBreakdown(samples: samples, riskTimeline: riskTimeline,
                                               stressZones: stressZones)
        let score = breakdown.last?.totalPoints ?? 0  // total item

        // 7. 자연어 요약
        let summary = generateSummary(score: score, stressZones: stressZones,
                                       comparison: comparison, maxDepth: maxDepth)

        // 8. 권장사항
        let recommendations = generateRecommendations(score: score, stressZones: stressZones,
                                                       comparison: comparison)

        // 9. v3.3: 경량 depth profile 생성 (차트 렌더용)
        //    sin() 합성이 아닌 실제 수심 샘플 사용 — 최대 500 포인트로 다운샘플
        let profile = buildDepthProfile(samples: samples)

        return DiveReport(
            diveDate: diveDate,
            diveScore: score,
            summary: summary,
            stressZones: stressZones,
            sacProfiles: sacProfiles,
            riskTimeline: downsampleRiskTimeline(riskTimeline),  // audit: 저장 필드만 상한선으로 다운샘플
            recommendations: recommendations,
            comparison: comparison,
            maxDepth: maxDepth,
            duration: duration,
            avgHR: avgHR,
            maxHR: maxHR,
            scoreBreakdown: breakdown,
            depthProfile: profile
        )
    }

    /// v3.3: 원본 1Hz 샘플에서 경량 차트 프로필 생성
    /// 최대 500 포인트로 다운샘플 (1시간 다이빙 = 3600 → 500, 7.2초 간격)
    /// 짧은 다이빙은 원본 그대로 (10분 = 600 → 다운샘플 불필요)

    /// v1.1.7 (감사): 수온 유효성 — 이전 `> 0` 필터는 겨울/빙하 다이빙의 실측 -2~0°C를 버렸다.
    ///   센티널은 0(레거시 기본)과 -99(STA/DYN '수온 없음') 뿐이므로, 유한 && != 0 && > -50 이면 유효.
    nonisolated static func validTemp(_ t: Double) -> Double? {
        guard t.isFinite, t != 0, t > -50 else { return nil }
        return t
    }
    private func buildDepthProfile(samples: [DiveSample]) -> [DepthProfilePoint] {
        guard !samples.isEmpty else { return [] }
        let maxPoints = 500
        let step = max(1, samples.count / maxPoints)
        var points: [DepthProfilePoint] = []
        points.reserveCapacity(min(samples.count, maxPoints))
        for i in stride(from: 0, to: samples.count, by: step) {
            let s = samples[i]
            points.append(DepthProfilePoint(
                t: Int(s.timestamp),
                depth: s.depth,
                temp: Self.validTemp(s.temperature),
                hr: s.heartRate > 0 ? s.heartRate : nil
            ))
        }
        // 마지막 샘플 포함 (다운샘플 step에서 누락될 수 있음)
        if let last = samples.last, points.last?.t != Int(last.timestamp) {
            points.append(DepthProfilePoint(
                t: Int(last.timestamp),
                depth: last.depth,
                temp: Self.validTemp(last.temperature),
                hr: last.heartRate > 0 ? last.heartRate : nil
            ))
        }
        return points
    }

    // MARK: - Risk Timeline

    private func computeRiskTimeline(samples: [DiveSample],
                                      surfaceIntervalHours: Double) -> [Int] {
        let analyzer = RealTimeAnalyzer(baseline: baseline)
        analyzer.setSurfaceInterval(hours: surfaceIntervalHours)

        var timeline: [Int] = []
        for sample in samples {
            analyzer.tick(
                depth: sample.depth,
                heartRate: sample.heartRate,
                ascentRate: sample.ascentRate,
                temperature: sample.temperature
            )
            timeline.append(analyzer.riskIndex)
        }
        return timeline
    }

    /// audit: riskTimeline은 차트/집계용이라 손실 다운샘플 허용. 매우 긴 다이브(수 시간)는
    /// 1초 단위면 수천~만 포인트가 되어 DiveReport CloudKit 필드를 1MB CKRecord 한계로 밀어
    /// 배치 전체 업로드를 실패시킬 수 있으므로 stride 다운샘플로 길이를 상한선으로 제한한다.
    /// 주의: 풀 해상도 timeline은 내부 분석(detectStressZones/computeScoreBreakdown)에 그대로 쓰고,
    ///   여기서 줄인 사본만 DiveReport에 저장한다(인덱스 정합성 유지).
    private static let maxStoredRiskTimeline = 600
    private func downsampleRiskTimeline(_ timeline: [Int]) -> [Int] {
        let maxPoints = Self.maxStoredRiskTimeline
        guard timeline.count > maxPoints else { return timeline }
        let stride = Int(ceil(Double(timeline.count) / Double(maxPoints)))
        return Swift.stride(from: 0, to: timeline.count, by: stride).map { timeline[$0] }
    }

    // MARK: - Stress Zone Detection

    private func detectStressZones(samples: [DiveSample],
                                    riskTimeline rawRiskTimeline: [Int]) -> [StressZone] {
        var zones: [StressZone] = []
        let count = samples.count
        guard count > 10 else { return zones }

        // riskTimeline이 samples보다 짧거나 길 수 있으므로 samples.count에 맞게 정규화
        // (짧으면 0으로 패딩, 길면 잘라냄) — 배열 범위 초과 크래시 방지
        let riskTimeline: [Int] = {
            if rawRiskTimeline.count == count { return rawRiskTimeline }
            if rawRiskTimeline.count > count { return Array(rawRiskTimeline.prefix(count)) }
            return rawRiskTimeline + Array(repeating: 0, count: count - rawRiskTimeline.count)
        }()

        // === HR 스파이크 감지 ===
        for i in 10..<count {
            let hrNow = samples[i].heartRate
            let hr10Ago = samples[i-10].heartRate
            if hrNow > 0 && hr10Ago > 0 && (hrNow - hr10Ago) > 20 {
                let window = samples[max(0,i-15)...min(count-1,i+15)]
                let avgD = window.map(\.depth).reduce(0, +) / Double(window.count)
                let peakHR = window.map(\.heartRate).max() ?? hrNow
                let avgRisk = Double(riskTimeline[max(0,i-15)...min(count-1,i+15)]
                    .reduce(0, +)) / Double(min(31, window.count))

                zones.append(StressZone(
                    startTime: samples[max(0,i-10)].timestamp,
                    endTime: samples[min(count-1,i+5)].timestamp,
                    avgDepth: avgD,
                    peakHR: peakHR,
                    avgRiskIndex: avgRisk,
                    trigger: .hrSpike
                ))
            }
        }

        // === 급속 상승 감지 (5초 이상 12m/min 초과) ===
        var rapidCount = 0
        var rapidStart = 0
        for i in 0..<count {
            let ratePerMin = samples[i].ascentRate * 60
            if ratePerMin < -12 {
                if rapidCount == 0 { rapidStart = i }
                rapidCount += 1
                if rapidCount >= 5 {
                    let window = samples[rapidStart...i]
                    let avgD = window.map(\.depth).reduce(0, +) / Double(window.count)
                    let peakHR = window.map(\.heartRate).max() ?? 0
                    zones.append(StressZone(
                        startTime: samples[rapidStart].timestamp,
                        endTime: samples[i].timestamp,
                        avgDepth: avgD, peakHR: peakHR,
                        avgRiskIndex: Double(riskTimeline[rapidStart...i].reduce(0, +)) / Double(window.count),
                        trigger: .rapidAscent
                    ))
                    rapidCount = 0
                }
            } else {
                rapidCount = 0
            }
        }

        // === NDL 접근 감지 (NDL < 5분 진입 구간) ===
        var ndlLowStart: Int? = nil
        for i in 0..<count {
            if samples[i].ndl < 5 && samples[i].ndl > 0 {
                if ndlLowStart == nil { ndlLowStart = i }
            } else {
                if let start = ndlLowStart, (i - start) >= 10 {
                    let window = samples[start...i-1]
                    zones.append(StressZone(
                        startTime: samples[start].timestamp,
                        endTime: samples[i-1].timestamp,
                        avgDepth: window.map(\.depth).reduce(0, +) / Double(window.count),
                        peakHR: window.map(\.heartRate).max() ?? 0,
                        avgRiskIndex: Double(riskTimeline[start...i-1].reduce(0, +)) / Double(window.count),
                        trigger: .ndlApproach
                    ))
                }
                ndlLowStart = nil
            }
        }

        // === 저수온 노출 감지 (15°C 미만 3분 이상) ===
        var coldStart: Int? = nil
        for i in 0..<count {
            if samples[i].temperature < 15.0 && Self.validTemp(samples[i].temperature) != nil {   // v1.1.7: -2~0°C 실측 포함
                if coldStart == nil { coldStart = i }
            } else {
                if let start = coldStart, (i - start) >= 180 {  // 3분 = 180초
                    let window = samples[start...i-1]
                    zones.append(StressZone(
                        startTime: samples[start].timestamp,
                        endTime: samples[i-1].timestamp,
                        avgDepth: window.map(\.depth).reduce(0, +) / Double(window.count),
                        peakHR: window.map(\.heartRate).max() ?? 0,
                        avgRiskIndex: Double(riskTimeline[start...i-1].reduce(0, +)) / Double(window.count),
                        trigger: .coldExposure
                    ))
                }
                coldStart = nil
            }
        }

        // === 수심 요동 (Yo-Yo) 감지 (10초 내 3m 이상 진동 반복) ===
        let yoyoWindow = 10
        if count > yoyoWindow * 2 {
            var yoyoStart: Int? = nil
            var yoyoCount = 0
            for i in yoyoWindow..<count {
                let window = samples[(i-yoyoWindow)...i]
                let depths = window.map(\.depth)
                guard let maxD = depths.max(), let minD = depths.min() else { continue }
                if (maxD - minD) >= 3.0 {
                    if yoyoStart == nil { yoyoStart = i - yoyoWindow }
                    yoyoCount += 1
                } else {
                    if let start = yoyoStart, yoyoCount >= 20 {  // 최소 20초 지속
                        let w = samples[start...i-1]
                        zones.append(StressZone(
                            startTime: samples[start].timestamp,
                            endTime: samples[i-1].timestamp,
                            avgDepth: w.map(\.depth).reduce(0, +) / Double(w.count),
                            peakHR: w.map(\.heartRate).max() ?? 0,
                            avgRiskIndex: Double(riskTimeline[start...i-1].reduce(0, +)) / Double(w.count),
                            trigger: .depthOscillation
                        ))
                    }
                    yoyoStart = nil
                    yoyoCount = 0
                }
            }
        }

        // 중복 제거 (시간 겹침 병합)
        return mergeOverlappingZones(zones)
    }

    private func mergeOverlappingZones(_ zones: [StressZone]) -> [StressZone] {
        guard zones.count > 1 else { return zones }
        let sorted = zones.sorted { $0.startTime < $1.startTime }
        guard let first = sorted.first else { return zones }
        var merged: [StressZone] = [first]

        for zone in sorted.dropFirst() {
            if let last = merged.last, zone.startTime <= last.endTime + 5 {
                // 5초 이내 겹치면 병합
                let newEnd = max(last.endTime, zone.endTime)
                let newZone = StressZone(
                    startTime: last.startTime,
                    endTime: newEnd,
                    avgDepth: (last.avgDepth + zone.avgDepth) / 2,
                    peakHR: max(last.peakHR, zone.peakHR),
                    avgRiskIndex: max(last.avgRiskIndex, zone.avgRiskIndex),
                    trigger: last.avgRiskIndex >= zone.avgRiskIndex ? last.trigger : zone.trigger
                )
                merged[merged.count - 1] = newZone
            } else {
                merged.append(zone)
            }
        }
        return merged
    }

    // MARK: - SAC Profiling

    private func computeSACProfiles(samples: [DiveSample]) -> [SACProfile] {
        var profiles: [SACProfile] = []

        for band in DepthBand.allCases {
            let bandSamples = samples.filter { band.contains($0.depth) && $0.heartRate > 0 }
            guard bandSamples.count >= 30 else { continue }  // 최소 30초

            // 기저 HR 계산 (초반 5분 평균)
            let first5min = samples.prefix(300).filter { $0.heartRate > 0 }
            let baseHR: Double = first5min.isEmpty ? baseline.restingHR :
                Double(first5min.map(\.heartRate).reduce(0, +)) / Double(first5min.count)

            let avgHR = Double(bandSamples.map(\.heartRate).reduce(0, +)) / Double(bandSamples.count)

            // SAC 추정: SAC_base × (currentHR / baseHR)^0.8
            // v2.0.1 (감사 3라운드, F062/F084): 이 값이 **이미 표면 환산 SAC**다.
            //   baseline.avgSAC는 'L/min at surface'(PersonalBaseline 선언부)이고, 로그 avgSAC도
            //   워치 calculateAverageSAC·아이폰 surfaceAirConsumption 모두 (1 + 평균수심/10)으로 나눈
            //   표면 환산값이다. 종전에는 여기서 한 번 더 `/ (1 + avgDepth/10)`을 해 **이중 환산**했다 —
            //   20~30 m 구간은 ÷3.5가 되어 항상 하한 클램프 5.0에 붙었고, 리포트 평균 SAC가 같은
            //   다이브의 로그 상세 SAC보다 2~3배 낮게 나왔다. 수심은 이미 구간(band)으로 드러나므로
            //   추정 자체에 수심 인자를 다시 곱하거나 나누지 않는다.
            //   v2.0.1 (오너 결정 #4): 기준값은 referenceSAC — 실측 표본이 minimumMeasuredSACSamples개
            //   모이기 전에는 모집단 기본값(15)이다. 개인 기준이라 부를 근거가 없는 동안 개인화하지 않는다.
            let surfaceSAC = baseline.referenceSAC * pow(avgHR / max(baseHR, 40), 0.8)

            // 신뢰도: 300초(5분) 이상 데이터 → confidence 1.0
            let confidence = min(1.0, Double(bandSamples.count) / 300.0)

            profiles.append(SACProfile(
                depthBand: band,
                estimatedSAC: max(5, min(40, surfaceSAC)),  // 현실적 범위 클램프
                sampleCount: bandSamples.count,
                avgHR: avgHR,
                confidence: confidence
            ))
        }
        return profiles
    }


    // MARK: - Score Breakdown (XAI 점수 분해)

    /// computeDiveScore와 동일한 로직이지만, 항목별 분해를 반환
    private func computeScoreBreakdown(samples: [DiveSample], riskTimeline: [Int],
                                        stressZones: [StressZone]) -> [ScoreBreakdownItem] {
        var items: [ScoreBreakdownItem] = []

        // 기본 점수
        items.append(ScoreBreakdownItem(
            labelKey: "breakdown.base", count: 1, pointsPer: 100, totalPoints: 100, type: .base))

        // 감점: 급속 상승
        let rapidAscents = stressZones.filter { $0.trigger == .rapidAscent }
        if rapidAscents.count > 0 {
            let pts = rapidAscents.count * -5
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.rapid_ascent", count: rapidAscents.count, pointsPer: -5, totalPoints: pts, type: .penalty))
        }

        // 감점: NDL 접근 (무감압 한계에 근접한 시간)
        // audit: 정수 절삭(.count / 60)은 1분 미만 노출을 무음 폐기 → 반올림으로 보정(+30초).
        // v1.1.7 (2026-09 감사): `$0.ndl > 0` 조건이 ndl==0, 즉 **실제 감압 의무 상태를 통째로 제외**했다.
        //   그런데 감압에 대한 별도 감점 항목이 아예 없어서, 31분을 감압한 다이브가 'NDL 접근 0분'으로
        //   집계돼 90점대를 받았다. 감압은 NDL 접근보다 무거운 사건이므로 별도 항목으로 분리해 가중한다.
        let ndlMinutes = (samples.filter { $0.ndl < 5 && $0.ndl > 0 }.count + 30) / 60
        if ndlMinutes > 0 {
            let pts = ndlMinutes * -3
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.ndl_approach", count: ndlMinutes, pointsPer: -3, totalPoints: pts, type: .penalty))
        }

        // 감점: 감압 의무 발생 (ndl == 0 — 무감압 한계 초과)
        let decoMinutes = (samples.filter { $0.ndl <= 0 }.count + 30) / 60
        if decoMinutes > 0 {
            let pts = decoMinutes * -5
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.deco_obligation", count: decoMinutes, pointsPer: -5, totalPoints: pts, type: .penalty))
        }

        // 감점: 평균 위험도 초과
        let avgRisk = riskTimeline.isEmpty ? 0.0 :
            Double(riskTimeline.reduce(0, +)) / Double(riskTimeline.count)
        if avgRisk > 50 {
            let pts = Int((avgRisk - 50) * -0.5)
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.high_avg_risk", count: Int(avgRisk), pointsPer: 0, totalPoints: pts, type: .penalty))
        }

        // 감점: 수심 요동
        let yoyo = stressZones.filter { $0.trigger == .depthOscillation }
        if yoyo.count > 0 {
            let pts = yoyo.count * -8
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.depth_oscillation", count: yoyo.count, pointsPer: -8, totalPoints: pts, type: .penalty))
        }

        // 감점: 심박 급상승
        let hrSpikes = stressZones.filter { $0.trigger == .hrSpike }
        if hrSpikes.count > 0 {
            let pts = hrSpikes.count * -3
            items.append(ScoreBreakdownItem(
                labelKey: "breakdown.hr_spike", count: hrSpikes.count, pointsPer: -3, totalPoints: pts, type: .penalty))
        }

        // 보너스: 안정적 심박
        let validHR = samples.filter { $0.heartRate > 0 }.map { Double($0.heartRate) }
        if validHR.count > 10 {
            let hrMean = validHR.reduce(0, +) / Double(validHR.count)
            let hrVar = validHR.map { ($0 - hrMean) * ($0 - hrMean) }.reduce(0, +) / Double(validHR.count)
            if sqrt(hrVar) < 10 {
                items.append(ScoreBreakdownItem(
                    labelKey: "breakdown.stable_hr", count: 1, pointsPer: 5, totalPoints: 5, type: .bonus))
            }
        }

        // 보너스: 적정 상승속도
        let ascentSamples = samples.filter { $0.ascentRate < 0 }
        if !ascentSamples.isEmpty {
            let avgAscent = abs(ascentSamples.map { $0.ascentRate * 60 }.reduce(0, +) / Double(ascentSamples.count))
            if avgAscent >= DiveReport.goodAscentRangeMpm.lowerBound && avgAscent <= DiveReport.goodAscentRangeMpm.upperBound {
                items.append(ScoreBreakdownItem(
                    labelKey: "breakdown.good_ascent", count: 1, pointsPer: 5, totalPoints: 5, type: .bonus))
            }
        }

        // 최종 점수
        let totalPenalties = items.filter { $0.type == .penalty }.map(\.totalPoints).reduce(0, +)
        let totalBonuses = items.filter { $0.type == .bonus }.map(\.totalPoints).reduce(0, +)
        let finalScore = min(100, max(0, 100 + totalPenalties + totalBonuses))
        items.append(ScoreBreakdownItem(
            labelKey: "breakdown.total", count: 0, pointsPer: 0, totalPoints: finalScore, type: .total))

        return items
    }

    // MARK: - Summary Generation

    private func generateSummary(score: Int, stressZones: [StressZone],
                                  comparison: DiveComparison, maxDepth: Double) -> String {
        var parts: [String] = []

        switch score {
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
            // v2.0 (감사): 종전에는 원시 미터 정수를 넘기고 단위 "m"이 로컬라이즈 문자열에 구워져 있었다.
            //   피트 사용자의 리포트가 'MAX DEPTH 98 ft'와 '18m 구간에서…'를 나란히 보여줘, 다이버가
            //   자기 프로파일에서 18 ft(≈5.5 m)를 찾게 됐다 — 실제 급상승은 18 m(≈59 ft)다.
            //   문자열은 이제 %@(단위 포함)를 받고, 표시 단위로 변환해 넣는다.
            // 영속본은 표시되지 않지만(위 localizedScubaSummary가 표시 담당) 저장 텍스트도 온전하게 둔다.
            let peakDepthText = UnitConversion.formatDepth(peak.avgDepth,
                                                           unit: AppSettings.persistedDepthUnit,
                                                           fractionDigits: 0)
            switch peak.trigger {
            case .hrSpike:
                parts.append(String(format: "analysis.stress.hr_spike".localized, peakDepthText))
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

        // v1.1.2 (2026-06): 워치에 압력 트랜스미터가 없어 SAC는 추정치이고
        // sacVsAvg는 동일 baseline.avgSAC 대비 HR 비율에서만 파생되는 순환 비교라 무의미 → 표시 억제
        // if comparison.sacVsAvg > 0.1 {
        //     parts.append(String(format: "analysis.sac.high".localized, Int(comparison.sacVsAvg * 100)))
        // } else if comparison.sacVsAvg < -0.1 {
        //     parts.append(String(format: "analysis.sac.low".localized, Int(abs(comparison.sacVsAvg) * 100)))
        // }

        return parts.joined(separator: " ")
    }

    // MARK: - Recommendations

    private func generateRecommendations(score: Int, stressZones: [StressZone],
                                          comparison: DiveComparison) -> [String] {
        var recs: [String] = []

        let triggers = Set(stressZones.map(\.trigger))

        if triggers.contains(.rapidAscent) {
            // v2.1 (2026-09-22, 단위 점검): 문자열이 %@를 받는다 — 속도는 사용자 수심 단위로("9 m/min" / "30 ft/min").
            recs.append(String(format: "analysis.rec.rapid_ascent".localized,
                               UnitConversion.formatAscentRate(DiveReport.recommendedMaxAscentMpm,
                                                               unit: AppSettings.persistedDepthUnit)))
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
        // v1.1.2 (2026-06): high_sac 권장은 순환 비교(sacVsAvg)에 의존 → 추정치라 무의미하므로 억제
        // if comparison.sacVsAvg > 0.15 {
        //     recs.append("analysis.rec.high_sac".localized)
        // }

        if score >= 85 && recs.isEmpty {
            recs.append("analysis.rec.excellent".localized)
        }

        // 다음 다이빙 권장 휴식 시간
        if score < 70 {
            recs.append("analysis.rec.rest_2h".localized)
        } else {
            recs.append("analysis.rec.rest_1h".localized)
        }

        return recs
    }

    // MARK: - Comparison

    private func computeComparison(maxDepth: Double, duration: TimeInterval,
                                    avgHR: Double, sacProfiles: [SACProfile]) -> DiveComparison {
        let avgSAC = sacProfiles.isEmpty ? baseline.referenceSAC :
            sacProfiles.map(\.estimatedSAC).reduce(0, +) / Double(sacProfiles.count)

        // v2.0.1 (감사 3라운드, 오너 결정 #4): '평균 대비' SAC 비교는 개인 기준이 확정된 뒤에만 만든다.
        //   실측 표본이 부족하면 비교 대상이 '당신의 평균'이 아니라 모집단 기본값이다 — 0으로 둔다.
        //   (확정 뒤에도 이 값은 심박 비율에서만 파생돼 v1.1.2부터 어느 화면에도 표시되지 않는다.)
        // v2.1 (2026-09-22, 전체 점검): 심박이 한 번도 측정되지 않은 다이브(avgHR 0 — 워치 HealthKit 심박 권한 거부,
        //   손목 센서 무응답)는 심박 비교를 만들지 않는다. 전에는 (0 − 72) / 72 = −1.0이 저장돼, 같은 화면의 지표 카드가
        //   'AVG HR --'를 보이는 바로 아래에서 '평균 대비 HR −100%'를 '좋음'(초록)으로 그렸다 — 없는 측정에서 만든 결론이다.
        //   0은 '비교 없음'이다(CloudKit 사본도 이 필드를 0으로 보낸다). 표시는 ReportComparisonDisplay가 avgHR로 한 번 더 막는다.
        return DiveComparison(
            sacVsAvg: (baseline.hasPersonalSAC && baseline.avgSAC > 0)
                ? (avgSAC - baseline.avgSAC) / baseline.avgSAC : 0,
            hrVsAvg: (avgHR > 0 && baseline.restingHR > 0) ? (avgHR - baseline.restingHR) / baseline.restingHR : 0,
            maxDepthVsAvg: maxDepth - baseline.avgMaxDepth,
            durationVsAvg: duration - baseline.avgDuration
        )
    }

    // MARK: - Helpers

    private func emptyReport(date: Date) -> DiveReport {
        DiveReport(
            diveDate: date,
            diveScore: 0,
            summary: "analysis.empty.summary".localized,
            stressZones: [],
            sacProfiles: [],
            riskTimeline: [],
            recommendations: ["analysis.empty.recommendation".localized],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 0, duration: 0, avgHR: 0, maxHR: 0
        )
    }
}


// MARK: - ═══════════════════════════════════════════
// MARK:   DiveReport 동적 로컬라이즈 (표시 시점에 현재 언어로 생성)
// MARK: ═══════════════════════════════════════════

extension DiveReport {
    /// 권장 문구가 말하는 상승 속도 상한(m/min) — 표시할 때 사용자 수심 단위로 바꾼다.
    static let recommendedMaxAscentMpm: Double = 9
    /// '적정 상승속도' 보너스 구간(m/min) — 채점 규칙과 점수 산정 안내 문구가 **같은 값**을 쓴다.
    static let goodAscentRangeMpm: ClosedRange<Double> = 7...11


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
            // v2.0 (감사 회귀 수정): **여기가 화면에 그려지는 경로다.**
            //   report.summary(영속본)는 어떤 뷰도 읽지 않는다 — 4개 표시부가 전부 localizedSummary를 읽는다.
            //   문자열을 "%d<단위>" → "%@" 로 바꾸면서 이 호출부를 놓쳐 Int를 %@에 넘기고 있었다.
            //   표시 시점 생성이라 오히려 이쪽이 옳다: 나중에 단위를 바꿔도 현재 설정으로 다시 그려진다.
            let peakDepthText = UnitConversion.formatDepth(peak.avgDepth,
                                                           unit: AppSettings.persistedDepthUnit,
                                                           fractionDigits: 0)
            switch peak.trigger {
            case .hrSpike:
                parts.append(String(format: "analysis.stress.hr_spike".localized, peakDepthText))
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
            // v2.1 (2026-09-22, 단위 점검): 문자열이 %@를 받는다 — 속도는 사용자 수심 단위로("9 m/min" / "30 ft/min").
            recs.append(String(format: "analysis.rec.rapid_ascent".localized,
                               UnitConversion.formatAscentRate(DiveReport.recommendedMaxAscentMpm,
                                                               unit: AppSettings.persistedDepthUnit)))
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
