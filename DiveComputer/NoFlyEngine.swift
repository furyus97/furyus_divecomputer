//
//  NoFlyEngine.swift
//  DiveComputer
//
//  비행금지(No-Fly) 시간 계산 엔진 — DAN/UHMS 비행 전 표층휴식 가이드라인 기반
//  ⚠️ watch Watch App/NoFlyEngine.swift의 복제본 — iPhone에서는 현재 호출되지 않지만(워치가 계산해 noFlyUntil을 전송)
//     두 파일은 동일하게 유지할 것. 로그 함수(dlog vs diveLog)만 다르다.
//
//  v1.1.7 (2026-08, 실사용 정합): 이전 v1.2 모델(기본 티어 × 수심계수 × 시간계수 × 횟수계수 + 조직부하 페널티,
//  상한 48h)은 '반복 다이빙' 효과를 18h 티어·횟수계수·시간계수·조직 페널티에서 4중으로 가산해
//  평범한 하루 2탱크(25m/45분 + 18m/50분)에 ~28h, 3탱크에 ~39h, 리브어보드에선 48h 상한을 찍었다.
//  이는 다이버가 교육받은 DAN/PADI 가이드라인(반복 다이빙 18h)의 1.5~2배라 "비행금지가 안 맞는다"는
//  혼란의 원인이었다. → 업계 표준(DAN/UHMS 2002 합의, PADI 교육 내용, Garmin/Suunto 구현)과 동일한
//  3티어로 단순화하고, '절대 짧아지지 않음(existing 유지)'·손상 이력 보수 폴백은 그대로 유지한다.
//

import Foundation

/// 비행금지 시간 계산 엔진
///
/// **기준 (DAN/UHMS Flying After Diving 가이드라인 — PADI 교육 내용과 동일):**
/// 1. 단일 무감압 다이빙 → 최소 **12시간**
/// 2. 하루 여러 번 또는 여러 날 연속 다이빙 → 최소 **18시간**
/// 3. 감압 정지가 필요했던 다이빙 → **24시간** (DAN: "18시간보다 상당히 길게" — 업계 표준 구현 24h)
///
/// **보수적 확장(문서화):**
/// - 단일이라도 120분 이상 장시간 다이빙 → 18시간 (느린 조직 포화 고려, v2.x부터 유지)
/// - 반복/연속일 판정 윈도우는 **48시간** — "여러 날 연속 다이빙"을 포함하기 위함
///   (어제 오전 1회 + 오늘 오후 1회 = 연속일 → 18h)
/// - 기존 비행금지 종료 시각이 더 늦으면 그대로 유지 (절대 짧아지지 않음)
/// - 이력 저장소 손상 시 '반복 다이빙' 티어로 보수 폴백 (silent 12h 강등 방지)
///
/// 수심/수온/운동량 등 개인·환경 요인은 가이드라인의 범위 밖이며, 앱은 최소치를 표시한다.
@MainActor
final class NoFlyEngine {

    static let shared = NoFlyEngine()

    // MARK: - Constants (DAN/UHMS tiers)

    /// 단일 무감압 다이빙 최소 비행금지 시간
    nonisolated static let singleNoDecoHours: Double = 12.0
    /// 반복(하루 여러 번) 또는 연속일 다이빙 최소 비행금지 시간
    nonisolated static let repetitiveHours: Double = 18.0
    /// 감압 다이빙 비행금지 시간
    nonisolated static let decompressionHours: Double = 24.0
    /// 단일 다이빙이라도 이 시간 이상이면 18h 티어 (보수적 확장)
    nonisolated static let longSingleDiveThreshold: TimeInterval = 120 * 60

    /// 반복/연속일 판정 이력 윈도우 (초) — 48시간
    nonisolated static let repetitiveWindow: TimeInterval = 48 * 3600

    // MARK: - UserDefaults Keys
    // 이력 키 이름은 v1.2와 동일하게 유지(영속 연속성 — 업데이트 직후 기존 이력이 그대로 반복 판정에 쓰이도록).
    // 윈도우는 24h → 48h로 넓어졌고 과거 24h 이력은 새 윈도우의 부분집합이라 손실 없음.

    private let lastDiveEndKey = "NoFlyEngine_LastDiveEnd"
    private let diveHistoryKey = "NoFlyEngine_DiveHistory24h"
    /// v1.2 조직부하 모델 키 — v1.1.7에서 모델 제거. reset()에서만 정리(잔존 값은 더 이상 읽지 않음).
    private let legacyTissueLoadKey = "NoFlyEngine_TissueLoad"

    private init() {}

    // MARK: - Public API

    /// 비행금지 종료 시각 계산 (다이빙 종료 시 호출)
    ///
    /// - Parameters:
    ///   - newDive: 방금 종료한 다이빙의 프로파일
    ///   - existingNoFlyEnd: 이전 다이빙으로 인한 현재 비행금지 종료 시각 (있으면)
    /// - Returns: 새로운 비행금지 종료 시각 (기존보다 절대 빨라지지 않음)
    func calculateNoFly(newDive: DiveProfile, existingNoFlyEnd: Date?) -> Date {
        // 입력값 유효성 검증 (음수 maxDepth/duration 방어)
        let validatedDive = DiveProfile(
            maxDepth: max(0, newDive.maxDepth),
            duration: max(0, newDive.duration),
            decoRequired: newDive.decoRequired,
            endTime: newDive.endTime
        )

        // 1. 이력 로드 + 48h 윈도우 정리
        var history = loadDiveHistory()
        pruneHistory(&history, before: validatedDive.endTime)

        // 2. 반복/연속일 여부 — 48h 내 대상 다이빙이 하나라도 있으면 true
        let isRepetitive = !history.isEmpty
        let diveCount = history.count + 1

        // 3. DAN/UHMS 티어
        let totalHours = Self.noFlyHours(
            decoRequired: validatedDive.decoRequired,
            isRepetitive: isRepetitive,
            duration: validatedDive.duration
        )
        let newNoFlyEnd = validatedDive.endTime.addingTimeInterval(totalHours * 3600)

        // 4. 기존 비행금지 시각과 비교 — 더 늦은 쪽 유지 (절대 짧아지지 않음)
        let finalNoFlyEnd: Date
        if let existing = existingNoFlyEnd, existing > newNoFlyEnd {
            finalNoFlyEnd = existing
        } else {
            finalNoFlyEnd = newNoFlyEnd
        }

        // 5. 상태 저장
        history.append(validatedDive)
        saveDiveHistory(history)
        saveLastDiveEnd(validatedDive.endTime)

        dlog("🛫 NoFlyEngine: tier=\(String(format: "%.0f", totalHours))h (deco=\(validatedDive.decoRequired), repetitive=\(isRepetitive), dives48h=\(diveCount), duration=\(Int(validatedDive.duration / 60))min)")
        dlog("🛫 NoFlyEngine: noFlyUntil=\(finalNoFlyEnd)\(finalNoFlyEnd != newNoFlyEnd ? " (existing longer — kept)" : "")")

        return finalNoFlyEnd
    }

    /// DAN/UHMS 티어 선택 — 순수 함수 (테스트 고정점)
    ///
    /// - decoRequired: 이번 다이빙에 감압 의무가 있었는가 → 24h
    /// - isRepetitive: 48h 내 다른 대상 다이빙이 있는가(하루 여러 번·연속일) → 18h
    /// - duration: 단일이라도 120분 이상 → 18h (보수적 확장)
    /// - 그 외 단일 무감압 → 12h
    nonisolated static func noFlyHours(decoRequired: Bool, isRepetitive: Bool, duration: TimeInterval) -> Double {
        if decoRequired {
            return decompressionHours
        }
        if isRepetitive || duration >= longSingleDiveThreshold {
            return repetitiveHours
        }
        return singleNoDecoHours
    }

    /// v1.1.7 (감사 P2): 12시간 초과 stale로 폐기되는 크래시 세션의 no-fly 이력 보존.
    /// 로그는 복구할 수 없어도 (a) 48h 반복 판정 이력, (b) 마지막 다이브 종료 시각,
    /// (c) 잔여 no-fly 표시(타임스탬프 키, 더 늦은 값만)를 남긴다 — 조용한 소거는
    /// 다음 다이빙을 '첫 다이빙'(12h)으로 과소 청구하게 만들었다.
    /// 종료 시각은 알 수 없으므로 '시작 + 1시간'으로 보수 추정한다.
    func registerUnfinalizedDive(startTime: Date, approxMaxDepth: Double, decoRequired: Bool) {
        // v1.1.7 (2차 감사 P1): 정상 종료와 동일한 얕은-세션 게이트 적용 — 이 게이트가 없으면
        //   1.2m 자동 진입으로 기록된 스노클 세션이 크래시로 남았을 때 12h 비행금지를 부과하고
        //   48h 반복 이력까지 오염시킨다(v1.2에서 없앤 오정보의 재발).
        //   크래시 세션은 최대수심이 절단됐을 수 있지만, 여기엔 지속시간 증거가 없으므로
        //   (종료 시각 미상) 수심·감압 증거만으로 판정한다 — 없으면 등록하지 않는다.
        // (iPhone 복제본: DiveThresholds는 워치 전용 파일이라 임계값을 인라인 — 워치 원본과 값 동일 3.0m)
        guard decoRequired || approxMaxDepth >= 3.0 else {
            dlog("🛫 NoFlyEngine: stale session skipped — shallow (max \(String(format: "%.1f", approxMaxDepth))m, no deco)")
            return
        }
        let assumedDuration: TimeInterval = 3600
        let estimatedEnd = startTime.addingTimeInterval(assumedDuration)
        let existingTs = UserDefaults.standard.double(forKey: "noFlyUntilTimestamp")
        let existing = existingTs > 0 ? Date(timeIntervalSince1970: existingTs) : nil
        let end = calculateNoFly(
            newDive: DiveProfile(maxDepth: max(0, approxMaxDepth), duration: assumedDuration,
                                 decoRequired: decoRequired, endTime: estimatedEnd),
            existingNoFlyEnd: existing
        )
        if end > Date() {
            UserDefaults.standard.set(end.timeIntervalSince1970, forKey: "noFlyUntilTimestamp")
        }
        dlog("🛫 NoFlyEngine: stale crashed session registered (est end \(estimatedEnd), deco=\(decoRequired)) → noFlyUntil=\(end)")
    }

    /// 엔진 초기화 (디버그/테스트용)
    func reset() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: legacyTissueLoadKey)
        defaults.removeObject(forKey: lastDiveEndKey)
        defaults.removeObject(forKey: diveHistoryKey)
        dlog("🛫 NoFlyEngine: reset complete")
    }

    // MARK: - Persistence

    private func loadDiveHistory() -> [DiveProfile] {
        guard let data = UserDefaults.standard.data(forKey: diveHistoryKey) else {
            return []
        }
        do {
            return try JSONDecoder().decode([DiveProfile].self, from: data)
        } catch {
            // v1.2 (2026-06 판정): silent fail 방지 + 보수 강화.
            // 손상 시 []를 반환하면 다음 다이빙이 '첫 다이빙'(12h)으로 계산될 수 있어 비보수.
            // 손상 키는 영속 방지를 위해 purge하되, [] 대신 합성 이력 1건을 반환해
            // 다음 no-fly가 반복 티어(18h)로 계산되게 한다. endTime=now 이므로 pruneHistory에
            // 살아남고, 윈도우 경과 후 자연 소멸한다. no-fly가 짧아지는 방향 변화는 없다.
            dlog("⚠️ NoFlyEngine: diveHistory corrupted (\(error.localizedDescription)) — purging and injecting conservative synthetic history")
            UserDefaults.standard.removeObject(forKey: diveHistoryKey)
            let conservativeSynthetic = DiveProfile(
                maxDepth: 40.0,
                duration: 3600,
                decoRequired: true,
                endTime: Date()
            )
            return [conservativeSynthetic]
        }
    }

    /// 윈도우(48h) 이전 다이빙 제거
    private func pruneHistory(_ history: inout [DiveProfile], before referenceTime: Date) {
        let cutoff = referenceTime.addingTimeInterval(-Self.repetitiveWindow)
        history.removeAll { $0.endTime < cutoff }
    }

    private func saveDiveHistory(_ history: [DiveProfile]) {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: diveHistoryKey)
        }
    }

    private func saveLastDiveEnd(_ date: Date) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: lastDiveEndKey)
    }
}
