//
//  HKDepthReading.swift
//  watch Watch App
//
//  HealthKit 수심 샘플 하나에서 (수심, 측정 시각, 구간 최대)를 읽는다.
//  여러 값을 묶은 샘플의 quantity는 평균이다 — 그것을 지금 수심으로 쓰면 하강 중에는 실제보다 얕게 읽힌다.
//

import Foundation
import HealthKit

nonisolated enum HKDepthReading {

    // 샘플이 들어온 길. 진단 CSV에만 쓴다 — 수락 규칙은 길을 가리지 않는다.
    enum Via: String, Equatable {
        case initial    // 앵커 쿼리를 실행했을 때의 첫 결과
        case update     // 앵커 쿼리의 스트리밍 갱신
        case builder    // 워크아웃 빌더의 통계
    }

    // HealthKit 객체에서 꺼낸 값 그대로.
    struct Raw: Equatable {
        // sample.quantity — 값이 여럿이면 평균이다.
        var quantityMeters: Double
        var endDate: Date
        var count: Int
        var mostRecentMeters: Double? = nil
        var mostRecentEnd: Date? = nil
        var maximumMeters: Double? = nil
        var source: String? = nil
        // sample.startDate — 값이 여럿인 샘플의 구간 최대가 언제부터의 최대인지.
        var startDate: Date? = nil
    }

    struct Reading: Equatable {
        // 가장 최근 측정 — 화면 수심과 수락 판정에 쓴다.
        var depth: Double
        var measuredAt: Date
        // 이 샘플 구간의 최대 — 갭 보상 이력과 지난 구간 최대에 쓴다(조직 로딩의 보수 방향).
        var maxDepth: Double
        var count: Int
        var average: Double
        var mostRecent: Double?
        var source: String?
        // maxDepth가 덮는 구간의 시작. 값이 하나면 측정 시각, 여럿인데 모르면 nil(구간 최대를 어느 잠수에도 돌리지 않는다).
        var intervalStart: Date? = nil
    }

    // 값이 하나면 quantity와 endDate가 곧 측정이다.
    // 여럿이면 최신 값과 그 구간의 끝을 쓴다. 최신 값을 읽을 수 없으면 평균과 endDate로 물러선다.
    static func resolve(_ raw: Raw) -> Reading? {
        let average = raw.quantityMeters
        var depth: Double? = average.isFinite ? max(0, average) : nil
        var measuredAt = raw.endDate
        if raw.count > 1, let recent = raw.mostRecentMeters, recent.isFinite {
            depth = max(0, recent)
            measuredAt = raw.mostRecentEnd ?? raw.endDate
        }
        guard let depth else { return nil }
        var maxDepth = depth
        var intervalStart: Date? = measuredAt
        if raw.count > 1 {
            if let maximum = raw.maximumMeters, maximum.isFinite { maxDepth = max(maxDepth, maximum) }
            if average.isFinite { maxDepth = max(maxDepth, average) }
            intervalStart = raw.startDate
        }
        return Reading(depth: depth, measuredAt: measuredAt, maxDepth: maxDepth, count: raw.count,
                       average: average, mostRecent: raw.mostRecentMeters, source: raw.source,
                       intervalStart: intervalStart)
    }

    // 잠수 시작 판정(dipStart)보다 이만큼 앞서 시작한 구간도 그 잠수의 것으로 본다. dipStart는 필터를 거친 수심이 1.0 m를
    // 넘은 첫 1 Hz 틱이라 물에 든 순간보다 늦다 — 입수에서 1 m까지(느린 출발 0.5 m/s로 2 s), 필터 지연 약 1 s, 틱 양자화
    // 최대 1 s에 여유 1 s.
    static let dipAttributionLeadSeconds: TimeInterval = 5

    // 잠수(dipStart에 시작 판정)에 돌릴 수 있는 값. 구간이 그 잠수에서 시작했으면 구간 최대, 아니면 그 구간의 최신 값만 —
    // 앞 잠수의 최대가 이번 잠수의 최대가 되지 않게. '그 잠수에서 시작'은 판정보다 dipAttributionLeadSeconds 앞까지이되
    // 앞 잠수가 끝난 뒤(previousDipEndedAt 이후)다 — 앞 잠수의 끝이 그 창 안에 있으면 앞 잠수의 끝이 경계다.
    static func valueAttributable(toDipStartingAt dipStart: Date, previousDipEndedAt: Date?, intervalStart: Date?,
                                  maxDepth: Double, mostRecentDepth: Double) -> Double {
        guard let start = intervalStart else { return mostRecentDepth }
        var boundary = dipStart.addingTimeInterval(-dipAttributionLeadSeconds)
        if let previousDipEndedAt, previousDipEndedAt > boundary { boundary = previousDipEndedAt }
        return start >= boundary ? maxDepth : mostRecentDepth
    }

    // 헤더가 nonnull이라고 적은 값도 저장 전의 샘플에서는 비어 있을 수 있다 — 옵셔널로 받아 읽는다.
    static func raw(from sample: HKQuantitySample) -> Raw {
        let unit = HKUnit.meter()
        let revision: HKSourceRevision? = sample.sourceRevision
        var raw = Raw(quantityMeters: sample.quantity.doubleValue(for: unit),
                      endDate: sample.endDate,
                      count: sample.count,
                      source: revision?.source.bundleIdentifier,
                      startDate: sample.startDate)
        if let discrete = sample as? HKDiscreteQuantitySample {
            let recent: HKQuantity? = discrete.mostRecentQuantity
            let recentInterval: DateInterval? = discrete.mostRecentQuantityDateInterval
            let maximum: HKQuantity? = discrete.maximumQuantity
            raw.mostRecentMeters = recent?.doubleValue(for: unit)
            raw.mostRecentEnd = recentInterval?.end
            raw.maximumMeters = maximum?.doubleValue(for: unit)
        }
        return raw
    }

    static func read(_ sample: HKQuantitySample) -> Reading? {
        resolve(raw(from: sample))
    }

    // 빌더 통계의 최신 값. 측정 시각이 없는 값은 얼마나 낡았는지 알 수 없으므로 읽지 않는다.
    static func builderReading(mostRecentMeters: Double?, intervalEnd: Date?) -> Reading? {
        guard let meters = mostRecentMeters, let end = intervalEnd else { return nil }
        return resolve(Raw(quantityMeters: meters, endDate: end, count: 1, source: "builder"))
    }
}
