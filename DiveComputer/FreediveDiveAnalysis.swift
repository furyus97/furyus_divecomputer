//
//  FreediveDiveAnalysis.swift
//  DiveComputer
//
//  2.2 (2026-09) 프리다이빙 로그 상세의 **잠수별 분석** — 순수 계산(FreediveDiveAnalysisTests가 고정).
//
//  입력은 워치가 보내는 `FreediveSubDive.depthSamples`(1 Hz, index = 잠수 시작 후 초)와, 그 가운데 새 측정 없이 반복된
//  초의 표시(`heldSampleIndices`)다. 계산 결과는 저장하지 않는다 — 로그를 열 때마다 여기서 다시 계산한다.
//
//  규칙(화면 각주 `freedive.analysis.note_depth`가 사용자에게 같은 말로 설명한다):
//   · 턴 수심 = 잠수의 최대 수심.
//   · 바닥 구간 = 최대 수심의 90 % 이상(수심 범위의 가장 깊은 10 %).
//   · 하강 속도 = 첫 샘플부터 바닥 구간 진입까지의 평균 속도. 수면의 덕 다이브(첫 샘플 이전)는 빠진다.
//   · 상승 속도 = 바닥 구간 이탈부터 수면(0.5 m — 워치의 수면 판정 수심)까지의 평균 속도.
//   · 바닥 시간 = 바닥 구간에 처음 들어간 순간부터 마지막으로 나온 순간까지.
//   · 경계 시각은 인접한 두 샘플 사이를 **선형 보간**한다 — 간격이 고르지 않아도 인덱스가 아니라 시각으로 잰다.
//   · 모르는 것은 지어내지 않는다: 바닥 구간에서 시작했거나 끝난 잠수(재개·센서 상실로 끊긴 잠수)는 그쪽 속도와
//     바닥 시간이 nil(화면은 '—'), 1초 미만이거나 0.5 m 미만의 구간은 속도로 보지 않는다.
//   · 반복된 초(권한 한계 아래에서 새 측정이 한동안 오지 않은 동안 워치가 붙잡은 값)는 측정이 아니다. 경계 바로 앞의
//     샘플이 반복이면 그 경계를 언제 지났는지 모른다 — 그 경계에 기대는 속도와 바닥 시간은 nil이다.
//
//  시간축: 모델 계약상 샘플 i는 i초다. 그러나 워치의 1 Hz 틱은 화면이 꺼진 동안(AOD) 건너뛸 수 있어, 샘플 수가
//  실측 잠수 시간(`duration`, 벽시계)보다 눈에 띄게 적으면 인덱스를 1초로 읽는 순간 속도가 과대평가된다.
//  그 경우에만 샘플을 실측 시간에 **고르게 펼친다**(resampled) — 빠진 틱이 어디였는지는 모르므로 추정이고,
//  화면은 그 사실을 각주로 밝힌다. 샘플이 1,200개 상한에 닿은 잠수는 앞부분이 잘린 것이라 펼치지 않는다.
//

import Foundation

enum FreediveDiveAnalysis {

    // MARK: - 규칙 상수

    /// 바닥 구간: 최대 수심의 이 비율 이상.
    static let bottomFraction = 0.9
    /// 수면 판정 수심(m) — 워치 FreediveThresholds.surfaceDepth와 같은 값.
    static let surfaceDepth = 0.5
    /// 분석할 최소 최대수심(m) — 워치 FreediveThresholds.minValidDiveDepth와 같은 값.
    static let minimumMaxDepth = 1.5
    /// 속도로 인정할 최소 구간.
    static let minimumLegSeconds: TimeInterval = 1.0
    static let minimumLegMeters = 0.5
    /// 샘플 수 − 1과 실측 잠수 시간의 차이가 이보다 크면 틱이 빠진 것으로 본다(초).
    ///   정상 잠수는 시작 sustain과 수면 sustain 때문에 샘플이 잠수 시간보다 약 1–2초 **많다**.
    static let oneHzToleranceSeconds: TimeInterval = 3.0
    /// 경계(바닥 구간 진입·이탈, 수면 도달) 앞에서 반복 표시를 찾는 샘플 수. 워치는 반복이 끝난 뒤 도착한 새 측정을 필터와 스파이크 거부
    ///   (4 Hz에서 최대 약 2.5 s)를 지나서야 보여 주고, 그동안의 초는 반복 표시 없이 옛 값·중간 값으로 남는다 — 새 필드 없이 폰이 막는다.
    static let heldGuardSamples = 4
    /// 워치 depthBuffer 상한(FreediveStateEngine.maxDepthSamples).
    static let watchSampleCapacity = 1200
    /// DYN 페이스 기준 거리(풀 단위 — 50 m 또는 50 yd).
    static let paceReferenceDistance = 50.0
    static let metersPerYard = 0.9144

    // MARK: - 수심 종목

    struct Point: Equatable {
        let t: TimeInterval
        let depth: Double
        // 새 측정 없이 반복된 초인가(FreediveSubDive.heldSampleIndices).
        var held: Bool = false
    }

    struct DepthMetrics: Equatable {
        let turnDepth: Double              // m
        let descentSpeed: Double?          // m/s
        let ascentSpeed: Double?           // m/s
        let bottomTime: TimeInterval?      // s
    }

    /// 핵심 계산 — 시각은 고르지 않아도 된다(오름차순이 아니면 정렬한다). 유효 샘플 2개 미만·최대수심 1.5 m 미만은 nil.
    static func depthMetrics(points raw: [Point]) -> DepthMetrics? {
        let pts = raw.filter { $0.t.isFinite && $0.depth.isFinite }
            .map { Point(t: $0.t, depth: max(0, $0.depth), held: $0.held) }
            .enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        guard pts.count >= 2, let maxDepth = pts.map(\.depth).max(), maxDepth >= minimumMaxDepth else { return nil }

        let zone = bottomFraction * maxDepth
        guard let iEntry = pts.firstIndex(where: { $0.depth >= zone }),
              let iExit = pts.lastIndex(where: { $0.depth >= zone }) else { return nil }
        let last = pts.count - 1
        let enteredFromAbove = iEntry > 0
        let leftUpward = iExit < last

        // 바닥 구간 진입·이탈 시각(보간).
        let tEntry = enteredFromAbove ? crossingTime(pts[iEntry - 1], pts[iEntry], level: zone) : pts[0].t
        let tExit = leftUpward ? crossingTime(pts[iExit], pts[iExit + 1], level: zone) : pts[last].t
        // 경계 앞의 샘플이 반복이면 그 사이 언제 경계를 지났는지 모른다(마지막 측정과 다음 측정 사이 어디든).
        // 바로 앞 하나만 보지 않는다 — 반복이 끝나고 새 측정이 도착해도 워치는 그 값을 필터·스파이크 거부(최대 약 2.5 s)를 지나
        // 보여 주므로, 반복 직후 몇 초는 '표시 없는' 옛 값·중간 값으로 남는다(heldGuardSamples).
        let entryKnown = enteredFromAbove && !heldWithin(pts, from: iEntry - heldGuardSamples, to: iEntry - 1)
        let exitKnown = leftUpward && !heldWithin(pts, from: iExit - (heldGuardSamples - 1), to: iExit)

        // 하강: 첫 샘플 → 바닥 구간 진입.
        var descent: Double? = nil
        if entryKnown {
            descent = speed(meters: zone - pts[0].depth, seconds: tEntry - pts[0].t)
        }

        // 상승: 바닥 구간 이탈 → 수면(0.5 m) 도달. 수면에 닿지 않고 끝난 기록은 모른다.
        var ascent: Double? = nil
        if exitKnown, let j = pts[(iExit + 1)...].firstIndex(where: { $0.depth <= surfaceDepth }),
           !heldWithin(pts, from: j - heldGuardSamples, to: j - 1) {
            let tSurface = crossingTime(pts[j - 1], pts[j], level: surfaceDepth)
            ascent = speed(meters: zone - surfaceDepth, seconds: tSurface - tExit)
        }

        // 바닥 시간: 들어간 순간과 나온 순간을 **둘 다** 본 잠수만.
        let bottom: TimeInterval? = (entryKnown && exitKnown) ? max(0, tExit - tEntry) : nil

        return DepthMetrics(turnDepth: maxDepth, descentSpeed: descent, ascentSpeed: ascent, bottomTime: bottom)
    }

    /// pts[from...to] 안에 반복 표시가 있는가(범위는 배열 안으로 자른다).
    private static func heldWithin(_ pts: [Point], from: Int, to: Int) -> Bool {
        let lower = max(0, from), upper = min(pts.count - 1, to)
        guard lower <= upper else { return false }
        return pts[lower...upper].contains { $0.held }
    }

    /// 두 샘플 사이에서 수심이 `level`을 지나는 시각(선형 보간). 같은 수심이면 뒤 샘플의 시각.
    static func crossingTime(_ a: Point, _ b: Point, level: Double) -> TimeInterval {
        let dd = b.depth - a.depth
        guard abs(dd) > 1e-9 else { return b.t }
        let f = min(1, max(0, (level - a.depth) / dd))
        return a.t + f * (b.t - a.t)
    }

    private static func speed(meters: Double, seconds: TimeInterval) -> Double? {
        guard seconds >= minimumLegSeconds, meters >= minimumLegMeters else { return nil }
        return meters / seconds
    }

    /// 서브잠수의 1 Hz 샘플 → 시각이 붙은 점. `resampled`는 실측 시간에 고르게 펼쳤는지(머리 주석 참조).
    /// `heldIndices`는 새 측정 없이 반복된 샘플의 index다.
    static func timeline(samples: [Double], duration: TimeInterval, heldIndices: [Int]? = nil)
        -> (points: [Point], resampled: Bool) {
        let n = samples.count
        let nominalSpan = Double(max(0, n - 1))
        let missedTicks = n >= 2 && n < watchSampleCapacity
            && duration.isFinite && duration - nominalSpan > oneHzToleranceSeconds
        let step = missedTicks ? duration / nominalSpan : 1.0
        let held = Set(heldIndices ?? [])
        let points = samples.enumerated().map {
            Point(t: Double($0.offset) * step, depth: $0.element, held: held.contains($0.offset))
        }
        return (points, missedTicks)
    }

    // MARK: - 잠수별 행 · 세션 요약

    struct DepthRow: Equatable, Identifiable {
        let id: UUID
        let index: Int
        let incomplete: Bool
        let turnDepth: Double                // m — 서브잠수에 기록된 최대 수심(세션 표와 같은 값)
        let metrics: DepthMetrics?           // 프로파일이 없거나 너무 얕으면 nil
        let resampled: Bool
    }

    struct DepthSession: Equatable {
        let rows: [DepthRow]
        let deepestTurn: Double?
        let averageTurn: Double?
        let averageDuration: TimeInterval?
        let averageDescent: Double?
        let averageAscent: Double?
        let averageBottom: TimeInterval?
        let anyResampled: Bool
    }

    /// **평균**은 완료된 잠수만 센다 — 센서 상실·재개로 끊긴 잠수(incomplete)는 시간이 잘려 평균을 끌어내린다.
    ///   잠수별 행에는 그대로 보이고, ⚠︎ 표시가 붙는다.
    /// **최대(최고 턴)**는 모든 잠수로 잰다 — 같은 화면의 히어로(LogHeadline)와 세션 요약이 끊긴 잠수를 포함한 최댓값을
    ///   쓰기 때문이다. 2.2 첫 판은 최댓값도 완료분만 세어, 한 화면에 같은 라벨의 두 값이 찍혔다(리뷰). 끊긴 잠수의 최대 수심은
    ///   관측된 값이라(끊긴 뒤는 모른다) 과대 추정이 아니다. 각주 note_incomplete는 '평균'에서 빠진다고만 말한다.
    static func depthSession(_ subs: [FreediveSubDive]) -> DepthSession {
        let rows: [DepthRow] = subs.sorted { $0.index < $1.index }.map { sub in
            let tl = timeline(samples: sub.depthSamples ?? [], duration: sub.duration, heldIndices: sub.heldSampleIndices)
            let m = depthMetrics(points: tl.points)
            return DepthRow(id: sub.id, index: sub.index, incomplete: sub.incomplete == true,
                            turnDepth: sub.maxDepth > 0 ? sub.maxDepth : (m?.turnDepth ?? 0),
                            metrics: m, resampled: m != nil && tl.resampled)
        }
        let complete = rows.filter { !$0.incomplete }
        let completeSubs = subs.filter { $0.incomplete != true }
        let turns = complete.map(\.turnDepth).filter { $0 > 0 }
        return DepthSession(
            rows: rows,
            deepestTurn: rows.map(\.turnDepth).filter { $0 > 0 }.max(),
            averageTurn: mean(turns),
            averageDuration: mean(completeSubs.map(\.duration).filter { $0 > 0 }),
            averageDescent: mean(complete.compactMap { $0.metrics?.descentSpeed }),
            averageAscent: mean(complete.compactMap { $0.metrics?.ascentSpeed }),
            averageBottom: mean(complete.compactMap { $0.metrics?.bottomTime }),
            anyResampled: rows.contains { $0.resampled }
        )
    }

    // MARK: - STA (정지 시간만)

    struct HoldSummary: Equatable {
        let longest: TimeInterval?
        let average: TimeInterval?
    }

    /// 최장은 모든 홀드(히어로·세션 요약과 같은 값), 평균은 완료된 홀드만(depthSession 주석과 같은 원칙).
    static func holdSummary(_ subs: [FreediveSubDive]) -> HoldSummary {
        let all = subs.map(\.duration).filter { $0 > 0 && $0.isFinite }
        let complete = subs.filter { $0.incomplete != true }.map(\.duration).filter { $0 > 0 }
        return HoldSummary(longest: all.max(), average: mean(complete))
    }

    // MARK: - DYN / DNF (거리 · 페이스)

    struct DynamicRow: Equatable, Identifiable {
        let id: UUID
        let index: Int
        let incomplete: Bool
        let duration: TimeInterval
        /// 기록 당시 풀 단위의 거리(랩 × 풀 길이). 랩을 입력하지 않았으면 nil.
        let distance: Double?
        let unitIsYards: Bool
        /// 풀 단위 50당 시간(초). 거리가 없으면 nil.
        let pacePer50: TimeInterval?
    }

    struct DynamicSession: Equatable {
        let rows: [DynamicRow]
        let unitIsYards: Bool
        let longestDistance: Double?
        let averageDistance: Double?
        let bestPacePer50: TimeInterval?
        /// 총 시간 ÷ 총 거리 × 50 — 거리 가중 평균(짧은 잠수 하나가 평균을 흔들지 않게).
        let averagePacePer50: TimeInterval?
    }

    /// 실측 거리만 쓴다 — 랩 입력(lapCount > 0)이 있는 서브잠수. 구버전 '목표값'(lapCount 없이 distance)은 실측이 아니다.
    /// 최장 거리는 모든 잠수(히어로·세션 요약과 같은 값), 평균·최고 페이스는 완료된 잠수만 — 끊긴 잠수는 시간이 잘려
    ///   페이스가 실제보다 빠르게 나올 수 있다(거짓 '최고'). 이 화면의 DYN 각주(note_incomplete_pace)가 그렇게 말한다.
    static func dynamicSession(_ subs: [FreediveSubDive]) -> DynamicSession {
        let sorted = subs.sorted { $0.index < $1.index }
        // 세션 단위 = 랩이 기록된 첫 잠수의 풀 단위(워치가 세션 설정을 고정하므로 섞이지 않는다 — 섞여도 이 단위로 환산).
        let unitIsYards = sorted.first { ($0.lapCount ?? 0) > 0 }?.poolIsYards ?? false
        let rows: [DynamicRow] = sorted.map { sub in
            let measured = (sub.lapCount ?? 0) > 0 && (sub.distance ?? 0) > 0
            let d = measured ? sub.distance.map { unitIsYards ? $0 / metersPerYard : $0 } : nil
            let pace: TimeInterval? = {
                guard let d, d > 0, sub.duration > 0 else { return nil }
                return sub.duration / (d / paceReferenceDistance)
            }()
            return DynamicRow(id: sub.id, index: sub.index, incomplete: sub.incomplete == true,
                              duration: sub.duration, distance: d, unitIsYards: unitIsYards, pacePer50: pace)
        }
        let complete = rows.filter { !$0.incomplete && $0.distance != nil }
        let distances = complete.compactMap(\.distance)
        let totalDistance = distances.reduce(0, +)
        let totalTime = complete.map(\.duration).reduce(0, +)
        return DynamicSession(
            rows: rows,
            unitIsYards: unitIsYards,
            longestDistance: rows.compactMap(\.distance).max(),
            averageDistance: mean(distances),
            bestPacePer50: complete.compactMap(\.pacePer50).min(),
            averagePacePer50: (totalDistance > 0 && totalTime > 0) ? totalTime / (totalDistance / paceReferenceDistance) : nil
        )
    }

    // MARK: - 공용

    static func mean(_ values: [Double]) -> Double? {
        let v = values.filter { $0.isFinite }
        guard !v.isEmpty else { return nil }
        return v.reduce(0, +) / Double(v.count)
    }
}
