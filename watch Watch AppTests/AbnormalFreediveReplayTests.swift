//
//  AbnormalFreediveReplayTests.swift
//  watch Watch AppTests
//
//  2.1.2(152) 프리다이브 세션의 세 잠수(#4, #16, #20)를 지금 규칙에 다시 돌린다.
//
//  기록된 모양(잠수 #16): … 5.08 5.52 5.88 6.35 6.55 | 6.93 ×9 | (약 10초 샘플 없음) | 4.99 4.68 …
//    · 5.4 m(권한 최대 수심의 90 %)에 들어간 뒤에도 CM은 6.6 m까지 값을 줬다
//    · 6.6 m를 넘자 CM이 멈추고 HealthKit 값이 **한 번** 왔다(6.93 m)
//    · 지워진 규칙은 그 값을 5초 + 유예 3초 동안만 인정한 뒤 '수심 없음'으로 넘어가 샘플 수집을 멈췄고,
//      상승 중 CM이 다시 준 6.6→5.4 m 값은 '지금 값보다 얕다'는 이유로 버렸다
//  기록에 없는 구간(6.6 m 아래 체류와 대역 상승)은 길이만 기록에서 가져오고 값은 재구성했다 —
//  각 잠수의 `reconstructed…` 칸이 그것이고, 단언은 그 값의 크기가 아니라 '반영되는가'만 본다.
//  재구성 값은 기록과 모순되지 않는 범위(6.0–6.6 m)에 둔다: 지워진 규칙은 5.4–6.0 m의 CM 값이 오면
//  동결 샘플을 더 남겼을 텐데 기록에는 그런 샘플이 없다.
//
//  고정하는 것:
//    [1] 한계 대역의 CM 값이 하강·상승 양방향으로 그대로 화면에 반영된다(깊은 쪽만 받는 래칫 없음).
//    [2] HK 값이 한 번만 와도 수심 숫자는 가려지지 않고(늦으면 주의색), 프리다이브 엔진은 매초 샘플을 쌓는다(샘플 index =
//        잠수 시작 후 초). 새 측정이 5 s(DepthAvailabilityPolicy.staleAfter) 넘게 도착하지 않은 초는 반복으로 표시된다
//        (heldSampleIndices) — 그 초의 값은 측정이 아니다. 최대 수심은 그대로 HK 값이다.
//    [3] 지워진 규칙은 같은 입력에서 기록과 같은 지문(HK 값 8–9개 동결 + 샘플 결손)을 만든다.
//    [4] 2.2.2(160): 이 세 잠수에서 '6 m 아래 새 수심 없음' 토스트(깊은 수심원 경고)가 서지 않는다 — 6.6 m 아래 침묵이 15–19 s로 30 s에 못 미친다.
//        (HK 값이 한 번 왔지만 CM이 아직 살아 있는 0.5–1 s 안이라 keep-alive로 세지 않는다 — 그래도 침묵이 30 s에 닿기 전에 CM이 돌아온다.)
//        프리다이브는 세션마다 한 번이므로, 거짓 알림 하나가 그 세션의 유일한 알림을 쓴다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class AbnormalFreediveReplayTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    // MARK: - 기록된 세 잠수

    struct LoggedDive {
        let name: String
        // 기록된 하강(CM) — 마지막 값이 CM이 6.6 m 안에서 준 마지막 값이다.
        let descent: [Double]
        // 한 번 온 HK 값과, 마지막 CM 샘플 뒤 몇 초에 도착했는가.
        let hkDepth: Double
        let hkArrivalAfterLastCM: Double
        // 기록에서 HK 값이 동결돼 있던 샘플 수와, 그 뒤 빠진 샘플 수(잠수 시간 − 샘플 수).
        let loggedFrozenRun: Int
        let loggedMissingSamples: Int
        // 재구성: 상승 중 6.6→5.4 m 대역에서 CM이 다시 준 값(기록에는 버려져서 없다).
        let reconstructedBandAscent: [Double]
        // 기록된 상승(CM).
        let ascent: [Double]
        let loggedSampleCount: Int
    }

    static let dive4 = LoggedDive(
        name: "#4",
        descent: [2.11, 2.45, 2.78, 3.18, 3.47, 3.97, 4.35, 4.78, 5.21, 5.64, 6.31, 6.53],
        hkDepth: 7.44, hkArrivalAfterLastCM: 0.5,
        loggedFrozenRun: 8, loggedMissingSamples: 10,
        reconstructedBandAscent: [6.55, 6.35, 6.10],
        ascent: [5.15, 4.62, 4.03, 3.22, 2.51, 1.62, 0.74],
        loggedSampleCount: 27)

    static let dive16 = LoggedDive(
        name: "#16",
        descent: [2.16, 2.43, 2.75, 3.09, 3.40, 3.80, 4.21, 4.62, 5.08, 5.52, 5.88, 6.35, 6.55],
        hkDepth: 6.93, hkArrivalAfterLastCM: 1.0,
        loggedFrozenRun: 9, loggedMissingSamples: 10,
        reconstructedBandAscent: [6.50, 6.30, 6.05],
        ascent: [4.99, 4.68, 4.27, 3.82, 3.49, 2.96, 2.82, 2.47, 1.78, 1.15, 0.64],
        loggedSampleCount: 33)

    static let dive20 = LoggedDive(
        name: "#20",
        descent: [2.53, 2.95, 3.31, 3.73, 3.86, 3.82, 4.21, 4.11, 4.49, 4.89, 5.35, 5.64, 6.19],
        hkDepth: 6.97, hkArrivalAfterLastCM: 0.5,
        loggedFrozenRun: 8, loggedMissingSamples: 6,
        reconstructedBandAscent: [6.45, 6.15],
        ascent: [5.14, 5.01, 4.48, 4.26, 3.71, 3.27, 2.73, 1.92, 0.88],
        loggedSampleCount: 30)

    static let dives = [dive4, dive16, dive20]

    // MARK: - 재생

    enum Rules { case current, removed }

    struct Run {
        var samples: [Double] = []
        var subDiveMaxDepth = 0.0
        var subDiveDuration = 0.0
        var unavailableSeconds = 0
        var overlaySeconds = 0
        // 초마다(그 초의 측정을 반영한 뒤) 화면에 보이는 원시 수심.
        var shown: [Int: Double] = [:]
        var bandDescentSeconds: [Int] = []
        var bandAscentSeconds: [Int] = []
        // 잠수 중 새 측정이 5 s 넘게 도착하지 않았던 초(다이브 화면이 isDepthHeld를 엔진에 넘기는 초 — 지금 규칙만).
        var heldDiveSeconds: [Int] = []
        // 기록된 서브 잠수의 반복 표시.
        var heldSampleIndices: [Int] = []
        var sensorLostEvents = 0
        // 깊은 수심원 경고(2.2.2)가 선 시각(s) — 지금 규칙만.
        var deepSourceWarnings: [Double] = []
    }

    // 초 단위 CM 입력: 수면 → 진입 2초 → 기록된 하강 → (CM 없음) → 재구성한 대역 상승 → 기록된 상승 → 수면.
    private func timeline(_ dive: LoggedDive) -> (cm: [Int: Double], lastDescent: Int, hkAt: Double,
                                                  bandAscent: ClosedRange<Int>, end: Int) {
        var cm: [Int: Double] = [0: 0.3, 1: 1.2, 2: 1.7]
        var t = 3
        for d in dive.descent { cm[t] = d; t += 1 }
        let lastDescent = t - 1
        // 기록의 숨은 구간 = 동결 샘플 + 빠진 샘플. 그 끝에 대역 상승이 들어간다.
        let hidden = dive.loggedFrozenRun + dive.loggedMissingSamples
        let bandStart = lastDescent + 1 + hidden - dive.reconstructedBandAscent.count
        t = bandStart
        for d in dive.reconstructedBandAscent { cm[t] = d; t += 1 }
        let bandAscent = bandStart...(t - 1)
        for d in dive.ascent { cm[t] = d; t += 1 }
        for d in [0.3, 0.2, 0.2, 0.2] { cm[t] = d; t += 1 }
        return (cm, lastDescent, Double(lastDescent) + dive.hkArrivalAfterLastCM, bandAscent, t - 1)
    }

    private func run(_ dive: LoggedDive, rules: Rules, mapping: ReplayCMStateMapping) -> Run {
        let line = timeline(dive)
        var current = DepthReplayModel(diveStartedAt: 0)
        var legacy = LegacyHandoffModel(diveStartedAt: 0)
        let engine = FreediveStateEngine(settings: FreediveSettings())
        engine.startSession()
        var out = Run()
        var previousShown = 0.0
        let hkTenth = Int((line.hkAt * 10).rounded())

        for tenth in 0...(line.end * 10) {
            let t = Double(tenth) / 10
            legacy.refresh(at: t)
            if tenth % 10 == 0 {
                let second = tenth / 10
                if let depth = line.cm[second] {
                    let state = mapping.state(forDepth: depth)
                    current.cm(depth: depth, state: state, at: t)
                    legacy.cm(depth: depth, state: state, at: t)
                } else {
                    // 6.6 m 아래: CM은 수심 없는 .sensorDepthError를 보고한다.
                    current.cm(depth: nil, state: .sensorDepthError, at: t)
                    legacy.cm(depth: nil, state: .sensorDepthError, at: t)
                }
            }
            if tenth == hkTenth {
                current.hk(depth: dive.hkDepth, measuredAt: t - 0.2, at: t)
                legacy.hk(depth: dive.hkDepth, measuredAt: t - 0.2, at: t)
            }
            guard tenth % 10 == 0 else { continue }
            let second = tenth / 10
            // 펌프 틱(1 Hz) — 깊은 수심원 경고. 프리다이브 맥락은 엔진이 잠수 중일 때만이다(워크아웃 없음 가정 — 가장 엄격한 쪽).
            if rules == .current {
                current.pumpTick(at: t, context: DeepSourceWarning.DiveContext(scubaDiving: false, freediveDepthDip: engine.phase == .diving))
            }
            let shown: Double
            let unavailable: Bool
            let held: Bool
            switch rules {
            case .current:
                let verdict = current.verdict(at: t)
                shown = current.rawDepth
                unavailable = verdict.unavailable
                held = current.isDepthHeld(at: t)
                if verdict.overlay { out.overlaySeconds += 1 }
            case .removed:
                shown = legacy.rawDepth
                unavailable = legacy.isUnavailable(at: t)
                held = false   // 지워진 규칙(157)의 엔진에는 반복 입력이 없었다
                if legacy.availability == .unavailable { out.overlaySeconds += 1 }
            }
            if unavailable { out.unavailableSeconds += 1 }
            out.shown[second] = shown
            if let depth = line.cm[second], depth >= 5.4 {
                if second <= line.lastDescent { out.bandDescentSeconds.append(second) }
                if line.bandAscent.contains(second) { out.bandAscentSeconds.append(second) }
            }
            if held && engine.phase == .diving { out.heldDiveSeconds.append(second) }
            let events = engine.tick(.init(depth: shown, velocity: shown - previousShown,
                                           now: base.addingTimeInterval(t), isSensorUnavailable: unavailable,
                                           isDepthHeld: held))
            out.sensorLostEvents += events.filter { $0 == .sensorLost }.count
            previousShown = shown
        }
        out.deepSourceWarnings = current.deepSourceWarningFiredAt
        if let sub = engine.subDives.last {
            out.samples = sub.depthSamples ?? []
            out.heldSampleIndices = sub.heldSampleIndices ?? []
            out.subDiveMaxDepth = sub.maxDepth
            out.subDiveDuration = sub.duration
        }
        return out
    }

    // MARK: - [1] 대역의 CM 값이 양방향으로 반영된다

    func testBandCoreMotionValuesAreShownOnTheWayDownAndOnTheWayUp() async {
        for dive in Self.dives {
            for mapping in ReplayCMStateMapping.allCases {
                let line = timeline(dive)
                let r = run(dive, rules: .current, mapping: mapping)
                let label = "\(dive.name) \(mapping)"
                XCTAssertFalse(r.bandDescentSeconds.isEmpty, "\(label): 하강 중 대역 샘플이 없다 — 입력을 다시 확인하라")
                XCTAssertEqual(r.bandAscentSeconds.count, dive.reconstructedBandAscent.count)
                for second in r.bandDescentSeconds + r.bandAscentSeconds {
                    XCTAssertEqual(r.shown[second], line.cm[second],
                                   "\(label) t=\(second): 대역의 CM 값 \(line.cm[second] ?? .nan)이 화면에 반영되지 않았다")
                }
                // 대역 상승은 HK 값(더 깊다)보다 얕다 — 깊은 쪽만 받는 래칫이 있으면 여기서 멈춘다.
                let ascentShown = r.bandAscentSeconds.compactMap { r.shown[$0] }
                XCTAssertTrue(zip(ascentShown, ascentShown.dropFirst()).allSatisfy { $0 > $1 },
                              "\(label): 상승이 화면에서 멈췄다 — \(ascentShown)")
                XCTAssertLessThan(ascentShown.first ?? .infinity, dive.hkDepth)
            }
        }
    }

    // HK 값은 측정된 지 5초 안일 때만 CM보다 깊은 쪽으로 반영된다 — 도착 직후에는 그 값이, 그 뒤에는 CM이 보인다.
    func testTheSingleHealthKitValueIsShownUntilCoreMotionReturns() async {
        for dive in Self.dives {
            let line = timeline(dive)
            let r = run(dive, rules: .current, mapping: .limitStates)
            let firstAfterHK = Int(line.hkAt.rounded(.up))
            for second in firstAfterHK..<line.bandAscent.lowerBound {
                XCTAssertEqual(r.shown[second], dive.hkDepth,
                               "\(dive.name) t=\(second): 6.6 m 아래에서는 마지막으로 수락한 HK 값이 보여야 한다")
            }
        }
    }

    // MARK: - [2] 가리지 않고, 매초 샘플로 — 반복된 초는 표시한다

    func testNoOverlayNoSensorLostAndNoSampleGap() async {
        for dive in Self.dives {
            for mapping in ReplayCMStateMapping.allCases {
                let line = timeline(dive)
                let r = run(dive, rules: .current, mapping: mapping)
                let label = "\(dive.name) \(mapping)"
                XCTAssertEqual(r.overlaySeconds, 0, "\(label): 전체 화면이 떴다")
                XCTAssertEqual(r.unavailableSeconds, 0, "\(label): 센서 유실 판정이 \(r.unavailableSeconds) s 참이었다")
                XCTAssertEqual(r.sensorLostEvents, 0, "\(label): 프리다이브 엔진이 센서 유실을 알렸다")
                XCTAssertEqual(r.subDiveMaxDepth, dive.hkDepth, accuracy: 0.001, "\(label): 잠수 최대 수심")
                // 6.6 m 아래에서 HK 값 하나 뒤로 새 측정이 없는 구간은 도착 5 s 뒤부터 반복이다 — 재생 입력 확인.
                XCTAssertFalse(r.heldDiveSeconds.isEmpty, "\(label): 반복된 초가 없다 — 재생 입력을 다시 확인하라")
                XCTAssertTrue(r.heldDiveSeconds.allSatisfy { $0 > line.lastDescent && $0 < line.bandAscent.lowerBound },
                              "\(label): 6.6 m 아래 구간 밖에서 반복으로 표시됐다 — \(r.heldDiveSeconds)")
                // 잠수 시작 다음 틱부터 수면 확정까지 매초 하나씩 — 그 초에 보인 수심 그대로(샘플 index = 초).
                let firstSample = 3   // 잠수 시작(1 s, 판정 2 s) 다음 틱
                let last = firstSample + r.samples.count - 1
                XCTAssertEqual(r.samples, (firstSample...last).map { r.shown[$0]! },
                               "\(label): 프로파일이 매초 보인 수심과 다르다 — 빠지거나 겹친 초가 있다")
                XCTAssertGreaterThanOrEqual(Double(r.samples.count), r.subDiveDuration - 1.0, "\(label): 빠진 초가 있다")
                // 반복된 초는 그 초의 샘플 index로 표시된다 — 붙잡힌 HK 값이 측정처럼 남지 않는다.
                XCTAssertEqual(r.heldSampleIndices, r.heldDiveSeconds.map { $0 - firstSample },
                               "\(label): 반복 표시가 반복된 초의 샘플을 가리키지 않는다")
                for index in r.heldSampleIndices {
                    XCTAssertEqual(r.samples[index], dive.hkDepth, "\(label): 표시된 샘플 \(index)가 붙잡힌 HK 값이 아니다")
                }
                let unmarkedHK = r.samples.enumerated().filter { $0.element == dive.hkDepth && !r.heldSampleIndices.contains($0.offset) }
                XCTAssertLessThanOrEqual(unmarkedHK.count, Int(DepthAvailabilityPolicy.staleAfter) + 1,
                                         "\(label): 붙잡힌 HK 값이 도착 5 s 뒤에도 표시 없이 적혔다")
                for depth in dive.reconstructedBandAscent {
                    XCTAssertTrue(r.samples.contains(depth), "\(label): 대역 상승 값 \(depth)가 프로파일에 없다")
                }
                // 기록(152)에서 빠졌던 초가 전부 들어 있다.
                let hidden = dive.loggedFrozenRun + dive.loggedMissingSamples
                XCTAssertGreaterThanOrEqual(r.samples.count, dive.descent.count + hidden + dive.ascent.count,
                                            "\(label): 기록(\(dive.loggedSampleCount)개)에서 빠졌던 초가 여전히 빠져 있다")
            }
        }
    }

    // MARK: - [3] 지워진 규칙은 기록의 지문을 그대로 만든다

    func testTheRemovedRulesReproduceTheLoggedFreezeAndGap() async {
        // 기록은 5.4–6.0 m 하강 샘플을 전부 담고 있다 — 그 구간에서 CM이 한계 상태를 보고했다면
        // 지워진 규칙은 3초 뒤 수집을 멈췄을 것이므로, 대조는 '수심이 있는 동안 한계 상태 없음' 매핑으로 돌린다.
        for dive in Self.dives {
            let r = run(dive, rules: .removed, mapping: .ratioOnly)
            let frozen = r.samples.filter { $0 == dive.hkDepth }.count
            // 동결 길이는 HK 도착·CM 콜백이 1 Hz 틱의 어느 위상에 떨어지는가에 따라 한 개 차이가 난다(5초 + 유예 3초).
            XCTAssertEqual(Double(frozen), Double(dive.loggedFrozenRun), accuracy: 1,
                           "\(dive.name): 지워진 규칙의 동결 길이 \(frozen) ≠ 기록 \(dive.loggedFrozenRun) — 대조 모델이 지워진 규칙과 다르다")
            XCTAssertGreaterThan(r.unavailableSeconds, 0, "\(dive.name): 지워진 규칙이 수심을 가리지 않았다")
            for depth in dive.reconstructedBandAscent {
                XCTAssertFalse(r.samples.contains(depth), "\(dive.name): 지워진 규칙이 대역 상승 값 \(depth)를 받았다")
            }
            // HK 값 바로 다음 샘플이 기록의 첫 상승 값이다(…6.93 → 4.99).
            if let lastFrozen = r.samples.lastIndex(of: dive.hkDepth), lastFrozen + 1 < r.samples.count {
                XCTAssertEqual(r.samples[lastFrozen + 1], dive.ascent[0],
                               "\(dive.name): 동결 뒤 첫 값이 기록(\(dive.ascent[0]))과 다르다")
            } else {
                XCTFail("\(dive.name): 동결 구간 뒤의 샘플이 없다")
            }
            XCTAssertEqual(Double(r.samples.count), Double(dive.loggedSampleCount), accuracy: 3,
                           "\(dive.name): 지워진 규칙의 샘플 수가 기록과 다르다")
            // 지금 규칙은 빠졌던 초를 되찾는다 — 매초 샘플이 있고, 새 측정이 없던 초는 반복으로 표시된다.
            let current = run(dive, rules: .current, mapping: .ratioOnly)
            XCTAssertGreaterThanOrEqual(current.samples.count - r.samples.count, dive.loggedMissingSamples - 1,
                                        "\(dive.name): 지금 규칙이 되찾은 초가 기록의 결손(\(dive.loggedMissingSamples))보다 적다")
        }
    }

    // MARK: - [4] 깊은 수심원 경고 (2.2.2 / 160)

    func testNoNewDepthWarningStandsInTheLoggedDips() async {
        for dive in Self.dives {
            for mapping in ReplayCMStateMapping.allCases {
                let line = timeline(dive)
                let r = run(dive, rules: .current, mapping: mapping)
                XCTAssertTrue(r.deepSourceWarnings.isEmpty,
                              "\(dive.name) \(mapping): '새 수심 없음'이 \(r.deepSourceWarnings)에 섰다 — 6.6 m 아래 침묵은 \(line.bandAscent.lowerBound - line.lastDescent) s였다")
                // 시나리오 확인: 침묵(마지막 하강 CM ~ 대역 상승의 첫 CM)이 실제로 30 s보다 짧고, 그래서 알리지 않는다.
                XCTAssertLessThan(Double(line.bandAscent.lowerBound - line.lastDescent), DeepSourceWarning.silenceSeconds,
                                  "\(dive.name): 재구성한 침묵이 30 s 이상이다 — 이 시험의 전제가 바뀌었다")
            }
        }
    }
}
