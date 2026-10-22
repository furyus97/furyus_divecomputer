//
//  FreediveDepthSignalTests.swift
//  watch Watch AppTests
//
//  프리다이브 잠수 중 수심이 늦을 때 — 마지막 수락 측정이 DepthAvailabilityPolicy.staleAfter(5 s)보다 오래됐지만 아직 끊김
//  (isUnavailable) 판정 전. 권한 한계 아래(HK 주 구간)에서는 끊김이 한참 뒤에 서므로, 그 사이 붙잡힌 숫자가 흰색으로 살아 있는
//  값처럼 보였다.
//
//  고정하는 것:
//    [1] 판정(FreediveDisplayRules.depthSignal) 전수 표 — 시도 중에만, 끊김이 늦음보다 앞.
//    [2] 엔진: 프로파일은 매초 남긴다(샘플 index = 잠수 시작 후 초 — 건너뛰면 뒤 샘플의 시각이 당겨지고 늦게 도착한 측정이
//        기록에서 빠진다). 새 측정 없이 반복된 초(isDepthHeld)는 그 index를 heldSampleIndices에 표시한다. 최대 수심·목표 알림·
//        수면 판정은 표시와 무관하다. 수동(DYN) 경로도 같다.
//    [3] 배선: 다이브 화면이 isStale을 화면 판정에, isDepthHeld(도착 기준)를 엔진에 넘기고, 계기·제어 페이지가 늦음을 그 페이지의
//        상태 앰버로 그린다(숫자는 그대로).
//    [4] 계기 페이지의 늦음 기호는 신호 상실 기호의 자리를 넘지 않는다(상태줄 끝·자물쇠·시계 사이).
//    [5] 프로파일 시간축 끝 라벨은 그 페이지의 잠수 시간보다 짧지 않다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class FreediveDepthSignalTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    // MARK: - [1] 판정

    func testDepthSignalTable() {
        typealias R = FreediveDisplayRules
        for unavailable in [false, true] {
            for stale in [false, true] {
                XCTAssertEqual(R.depthSignal(isUnavailable: unavailable, isStale: stale, attemptActive: false), .live,
                               "수면(시도 아님)에서 수심 상태를 경고로 그린다 — 수면의 낡음은 정상이다")
            }
        }
        XCTAssertEqual(R.depthSignal(isUnavailable: false, isStale: false, attemptActive: true), .live)
        XCTAssertEqual(R.depthSignal(isUnavailable: false, isStale: true, attemptActive: true), .delayed,
                       "잠수 중 5 s 넘게 새 측정이 없는데 숫자가 살아 있는 값처럼 그려진다")
        XCTAssertEqual(R.depthSignal(isUnavailable: true, isStale: false, attemptActive: true), .lost)
        XCTAssertEqual(R.depthSignal(isUnavailable: true, isStale: true, attemptActive: true), .lost, "끊김이 늦음보다 앞이 아니다")
    }

    // MARK: - [2] 엔진

    private func engine(_ configure: (inout FreediveSettings) -> Void = { _ in }) -> FreediveStateEngine {
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        configure(&s)
        let e = FreediveStateEngine(settings: s)
        e.startSession(logTag: "CWT")
        return e
    }

    private struct Second { let depth: Double; let held: Bool }

    // 하강 3–6.5 m(새 측정) → 6.5 m에 붙잡힘(8초 동안 새 측정 없음, 실제로는 더 내려감) → 9.2 m(새 측정, 목표 9 m) → 상승 → 수면.
    private static let dip: [Second] = [
        Second(depth: 2.0, held: false), Second(depth: 2.0, held: false),
        Second(depth: 3.0, held: false), Second(depth: 4.5, held: false), Second(depth: 6.0, held: false),
        Second(depth: 6.5, held: false),
    ] + Array(repeating: Second(depth: 6.5, held: true), count: 8) + [
        Second(depth: 9.2, held: false), Second(depth: 7.0, held: false), Second(depth: 5.0, held: false),
        Second(depth: 3.0, held: false), Second(depth: 1.0, held: false),
        Second(depth: 0.2, held: false), Second(depth: 0.2, held: false), Second(depth: 0.2, held: false),
    ]

    private func run(_ seconds: [Second], honourHeld: Bool, target: Double = 9.0)
        -> (sub: FreediveSubDive?, events: [FreediveStateEngine.Event]) {
        let e = engine { $0.enableTargetAlarm = true; $0.targetDepth = target }
        var events: [FreediveStateEngine.Event] = []
        var previous = 0.0
        for (i, s) in seconds.enumerated() {
            events += e.tick(.init(depth: s.depth, velocity: s.depth - previous, now: t(Double(i)),
                                   isSensorUnavailable: false, isDepthHeld: honourHeld && s.held))
            previous = s.depth
        }
        return (e.subDives.last, events)
    }

    private func targetReachedCount(_ events: [FreediveStateEngine.Event]) -> Int {
        events.filter { if case .targetDepthReached = $0 { return true } else { return false } }.count
    }

    // 프로파일은 매초 남는다: 샘플 index가 잠수 시작 후 초이고(내보내기·그래프·평균 수심이 그렇게 읽는다), 반복된 초는
    // 값이 아니라 index로 표시된다. 반복을 건너뛰면 뒤 샘플의 시각이 당겨진다(샘플 − 1 < 잠수 시간).
    func testHeldSecondsStayInTheProfileAndAreMarked() async throws {
        let r = run(Self.dip, honourHeld: true)
        let sub = try XCTUnwrap(r.sub)
        // 잠수 시작 다음 틱(2 s)부터 수면 확정 틱까지 매초 하나.
        let logged = Array(Self.dip.enumerated().dropFirst(2))
        XCTAssertEqual(sub.depthSamples ?? [], logged.map(\.element.depth), "프로파일이 매초의 수심이 아니다 — 샘플 index가 초가 아니게 된다")
        XCTAssertEqual(sub.heldSampleIndices ?? [], logged.enumerated().filter { $0.element.element.held }.map(\.offset),
                       "반복된 초의 표시가 그 초의 샘플 index가 아니다")
        XCTAssertEqual(sub.heldSampleIndices ?? [], Array(4...11))
        for i in sub.heldSampleIndices ?? [] { XCTAssertEqual(sub.depthSamples?[i], 6.5) }
        // 샘플 수는 잠수 시간과 맞는다(아이폰의 1 Hz 허용치 안) — 시간축이 당겨지지 않는다.
        XCTAssertLessThanOrEqual(abs(sub.duration - Double((sub.depthSamples ?? []).count - 1)), try phoneOneHzTolerance(),
                                 "샘플 수가 잠수 시간과 어긋난다 — 아이폰이 시간축을 펼친다")
        // 표시는 다른 것을 바꾸지 않는다: 잠수 시간·최대·목표 알림·샘플 값.
        let control = run(Self.dip, honourHeld: false)
        let controlSub = try XCTUnwrap(control.sub)
        XCTAssertEqual(sub.depthSamples, controlSub.depthSamples)
        XCTAssertNil(controlSub.heldSampleIndices, "반복이 없는 잠수에 표시가 남았다")
        XCTAssertEqual(sub.duration, controlSub.duration)
        XCTAssertEqual(sub.maxDepth, 9.2, accuracy: 1e-9)
        XCTAssertEqual(targetReachedCount(r.events), 1)
    }

    // 가장 깊은 값이 반복으로 표시된 초에만 보였어도(늦게 도착한 측정이 도착 뒤 5 s를 넘겨 필터를 지난 경우 등) 잠수 최대는
    // 그 값이다 — 화면에 보인 측정된 하한이다. 최대를 반복 아닌 초에서만 올리면 5.0이 남는다.
    func testAValueSeenOnlyOnHeldTicksStillCountsTowardTheMaximum() async throws {
        let seconds: [Second] = [Second(depth: 2.0, held: false), Second(depth: 2.0, held: false),
                                 Second(depth: 4.0, held: false)]
            + Array(repeating: Second(depth: 7.0, held: true), count: 6)
            + [Second(depth: 5.0, held: false), Second(depth: 2.0, held: false), Second(depth: 0.2, held: false),
               Second(depth: 0.2, held: false), Second(depth: 0.2, held: false)]
        let sub = try XCTUnwrap(run(seconds, honourHeld: true).sub)
        XCTAssertEqual(sub.maxDepth, 7.0, accuracy: 1e-9, "반복으로 표시된 초의 값이 잠수 최대에서 빠졌다")
        XCTAssertEqual(sub.depthSamples ?? [], [4.0, 7.0, 7.0, 7.0, 7.0, 7.0, 7.0, 5.0, 2.0, 0.2, 0.2, 0.2])
        XCTAssertEqual(sub.heldSampleIndices ?? [], [1, 2, 3, 4, 5, 6])
    }

    // 목표 수심이 반복으로 표시된 초에만 보였어도 목표 알림은 한 번 울린다 — 판정은 지금 수심이다.
    func testTheTargetAlertFiresOnAHeldTick() async throws {
        let seconds: [Second] = [Second(depth: 2.0, held: false), Second(depth: 2.0, held: false),
                                 Second(depth: 6.0, held: false)]
            + Array(repeating: Second(depth: 9.2, held: true), count: 6)
            + [Second(depth: 5.0, held: false), Second(depth: 0.2, held: false), Second(depth: 0.2, held: false),
               Second(depth: 0.2, held: false)]
        let r = run(seconds, honourHeld: true)
        XCTAssertEqual(targetReachedCount(r.events), 1, "목표에 닿은 값이 반복으로 표시된 초에 왔다고 알림이 빠졌다")
        XCTAssertEqual(try XCTUnwrap(r.sub).maxDepth, 9.2, accuracy: 1e-9)
    }

    // 상한(1,200)을 넘기면 가장 오래된 샘플을 버린다 — 표시한 index도 한 칸씩 당겨져 같은 샘플을 가리킨다.
    func testHeldMarksFollowTheirSamplesWhenTheBufferRolls() {
        var buffer = DepthProfileBuffer()
        for i in 0..<5 { buffer.append(Double(i), held: i == 0 || i == 3, capacity: 4) }
        XCTAssertEqual(buffer.samples, [1, 2, 3, 4])
        XCTAssertEqual(buffer.heldIndices, [2], "버린 샘플의 표시가 남았거나, 남은 표시가 다른 샘플을 가리킨다")
        XCTAssertEqual(buffer.samples[2], 3)
        XCTAssertNil(DepthProfileBuffer().heldIndicesOrNil)
        // 영속 스냅샷에서 되살릴 때 범위를 벗어난 index는 버린다.
        XCTAssertEqual(DepthProfileBuffer(samples: [1, 2], heldIndices: [1, 5, -1]).heldIndices, [1])
    }

    // 권한 한계 아래의 HK 수심이 늦게 도착해도(측정 뒤 6~19 s — 20 s까지 수심으로 받는다) 그 측정은 프로파일에 남는다.
    // 통합 시계는 10 s 넘게 늦은 측정을 도착하자마자 낡았다고 하므로, 그것으로 샘플을 가르면(대조) 6.6 m 아래의 측정이
    // 전부 '반복'이 되어 25 m 잠수의 기록이 6 m에서 끊긴다. 출시 규칙은 도착 기준이다.
    private struct LateDip {
        var samples: [Double] = []
        var held: [Int] = []
        var maxDepth = 0.0
        var duration = 0.0
        var unavailableSeconds = 0
        // 수락한 6.6 m 아래의 HK 측정과, 그 가운데 1 Hz 틱에 화면 수심이었던 것(다음 측정이 1 s 안에 덮은 값은 틱이 보지 못한다).
        var deepMeasurements: [Double] = []
        var deepShownAtATick: [Double] = []
    }

    private func lateDip(cadence: Double, lag: Double, phase: Double, heldByClockAge: Bool) -> LateDip {
        // 1 m/s로 25 m까지 내려가 5 s 머문 뒤 1 m/s로 올라온다. CM은 6.6 m 안에서 매초, 그 아래에서는 수심 없는 보고.
        func truth(_ t: Double) -> Double {
            if t < 2 { return 0.3 }
            if t < 27 { return t - 2 }
            if t < 32 { return 25 }
            return max(0.2, 25 - (t - 32))
        }
        var model = DepthReplayModel(diveStartedAt: 0)
        let e = engine()
        var out = LateDip()
        var previous = 0.0
        for tenth in 0...650 {
            let time = Double(tenth) / 10
            if tenth % 10 == 0 {
                let d = truth(time)
                if d <= 6.6 {
                    model.cm(depth: d, state: ReplayCMStateMapping.limitStates.state(forDepth: d), at: time)
                } else {
                    model.cm(depth: nil, state: .sensorDepthError, at: time)
                }
            }
            let k = ((time - phase) / cadence).rounded()
            if time >= phase, abs(time - phase - k * cadence) < 1e-9, truth(time - lag) > 6.6 {
                let before = model.acceptedMeasurements.count
                model.hk(depth: truth(time - lag), measuredAt: time - lag, at: time)
                if model.acceptedMeasurements.count > before { out.deepMeasurements.append(model.rawDepth) }
            }
            guard tenth % 10 == 0 else { continue }
            let verdict = model.verdict(at: time)
            if verdict.unavailable, e.phase == .diving { out.unavailableSeconds += 1 }
            let shown = model.rawDepth
            if e.phase == .diving, shown > 6.6, !verdict.unavailable, out.deepShownAtATick.last != shown {
                out.deepShownAtATick.append(shown)
            }
            _ = e.tick(.init(depth: shown, velocity: shown - previous, now: t(time), isSensorUnavailable: verdict.unavailable,
                             isDepthHeld: heldByClockAge ? model.isStale(at: time) : model.isDepthHeld(at: time)))
            previous = shown
        }
        if let sub = e.subDives.last {
            out.samples = sub.depthSamples ?? []
            out.held = sub.heldSampleIndices ?? []
            out.maxDepth = sub.maxDepth
            out.duration = sub.duration
        }
        return out
    }

    func testLateHealthKitReadingsStayInTheProfile() async {
        var controlLostEverything = 0
        for cadence in [2.0, 3.0, 8.0, 20.0] {
            for lag in [0.0, 6.0, 9.5, 10.5, 12.0, 15.0, 19.0] {
                for phase in [0.0, 0.4] {
                    let label = "배달 \(cadence) s · 지연 \(lag) s · 위상 \(phase)"
                    let r = lateDip(cadence: cadence, lag: lag, phase: phase, heldByClockAge: false)
                    XCTAssertFalse(r.deepMeasurements.isEmpty, "\(label): 시나리오 불성립 — 6.6 m 아래의 HK 측정이 하나도 수락되지 않았다")
                    XCTAssertFalse(r.deepShownAtATick.isEmpty, "\(label): 시나리오 불성립 — 틱이 본 6.6 m 아래 수심이 없다")
                    // 틱이 보지 못하는 측정은 CM이 돌아오기 직전의 마지막 하나뿐이다(1 s 안에 CM 값이 덮는다).
                    let unseen = Set(r.deepMeasurements).subtracting(r.deepShownAtATick)
                    XCTAssertTrue(unseen.isEmpty || unseen == [r.deepMeasurements.last ?? .nan],
                                  "\(label): 틱이 보지 못한 측정이 마지막 하나가 아니다 — \(unseen.sorted())")
                    let unmarked = r.samples.enumerated().filter { !r.held.contains($0.offset) }.map(\.element)
                    for depth in r.deepShownAtATick {
                        XCTAssertTrue(unmarked.contains(depth),
                                      "\(label): 수락한 측정 \(depth) m가 프로파일에 측정으로 남지 않았다 — 6 m 아래 기록이 끊긴다")
                    }
                    XCTAssertEqual(r.samples.max() ?? 0, r.maxDepth, accuracy: 1e-9, "\(label): 프로파일의 최대가 잠수 최대와 다르다")
                    XCTAssertEqual(r.maxDepth, r.deepShownAtATick.max() ?? 0, accuracy: 1e-9)
                    // 표시된 샘플은 앞 샘플의 반복이다(새 측정을 반복이라고 하지 않는다).
                    for index in r.held {
                        XCTAssertGreaterThan(index, 0)
                        XCTAssertEqual(r.samples[index], r.samples[index - 1], "\(label): 반복 표시가 새 값에 붙었다(샘플 \(index))")
                    }
                    if r.unavailableSeconds == 0 {
                        XCTAssertLessThanOrEqual(abs(r.duration - Double(r.samples.count - 1)), 2,
                                                 "\(label): 샘플 index가 잠수 시작 후 초가 아니다(샘플 \(r.samples.count), 잠수 \(r.duration) s)")
                    }
                    if cadence <= DepthAvailabilityPolicy.staleAfter {
                        XCTAssertTrue(r.held.allSatisfy { r.samples[$0] <= 6.6 },
                                      "\(label): 5 s 안에 이어지는 배달 사이의 초가 반복으로 표시됐다")
                    }
                    // 대조: 통합 시계의 낡음으로 가르면 10 s 넘게 늦은 스트림의 깊은 측정은 전부 반복으로 표시된다.
                    if lag > 10 {
                        let control = lateDip(cadence: cadence, lag: lag, phase: phase, heldByClockAge: true)
                        let controlUnmarked = control.samples.enumerated().filter { !control.held.contains($0.offset) }.map(\.element)
                        if !controlUnmarked.contains(where: { $0 > 6.6 }) { controlLostEverything += 1 }
                    }
                }
            }
        }
        XCTAssertEqual(controlLostEverything, 4 * 4 * 2, "대조가 결함을 재현하지 못했다 — 이 재생이 규칙의 차이를 보지 못한다")
    }

    // DYN(수심 기록): 같은 규칙 — 매초 남기고 반복만 표시한다.
    func testTheManualPathKeepsEverySecondAndMarksHeldOnes() async throws {
        let e = FreediveStateEngine(settings: FreediveSettings())
        e.startSession(logTag: "DYN")
        e.startManualDive(now: t(0))
        _ = e.tickManual(now: t(1), depth: 1.2, captureDepth: true)
        _ = e.tickManual(now: t(2), depth: 1.8, captureDepth: true, isDepthHeld: true)
        _ = e.tickManual(now: t(3), depth: 1.8, captureDepth: true, isDepthHeld: true)
        XCTAssertEqual(e.currentDepth, 1.8)
        XCTAssertEqual(e.currentDiveMaxDepth, 1.8)
        _ = e.tickManual(now: t(4), depth: 1.5, captureDepth: true)
        let sub = try XCTUnwrap(e.endManualDive(now: t(5)))
        XCTAssertEqual(sub.depthSamples ?? [], [1.2, 1.8, 1.8, 1.5], "DYN 프로파일이 매초의 수심이 아니다")
        XCTAssertEqual(sub.heldSampleIndices ?? [], [1, 2])
        XCTAssertEqual(sub.maxDepth, 1.8, accuracy: 1e-9)
    }

    // 진행 중 잠수의 영속 스냅샷도 표시를 싣는다 — 앱이 죽었다 이어받은 잠수의 프로파일이 반복을 측정으로 바꾸지 않는다.
    // 표시가 없는 옛 스냅샷도 읽는다.
    func testTheInProgressSnapshotCarriesTheMarks() throws {
        let snap = FreediveStateEngine.InProgressDive(startedAt: t(0), maxDepth: 7, lastSampleAt: t(4),
                                                      samples: [4, 7, 7, 7], isManual: false, heldSampleIndices: [2, 3])
        let decoded = try JSONDecoder().decode(FreediveStateEngine.InProgressDive.self, from: JSONEncoder().encode(snap))
        XCTAssertEqual(decoded.heldSampleIndices, [2, 3])
        let legacy = #"{"startedAt":0,"maxDepth":7,"lastSampleAt":4,"samples":[4,7,7,7],"isManual":false}"#
        let old = try JSONDecoder().decode(FreediveStateEngine.InProgressDive.self, from: Data(legacy.utf8))
        XCTAssertNil(old.heldSampleIndices)
        XCTAssertEqual(old.samples, [4, 7, 7, 7])
        // 서브 잠수: 표시가 없는 옛 기록도 읽고, 표시는 왕복한다.
        let legacySub = #"{"id":"7C6C6E7B-6C6D-4B9B-8A39-0C9B3C4C1A11","index":1,"maxDepth":7,"duration":12,"surfaceIntervalBefore":0,"depthSamples":[4,7,7]}"#
        let oldSub = try JSONDecoder().decode(FreediveSubDive.self, from: Data(legacySub.utf8))
        XCTAssertNil(oldSub.heldSampleIndices)
        var marked = oldSub
        marked.heldSampleIndices = [2]
        XCTAssertEqual(try JSONDecoder().decode(FreediveSubDive.self, from: JSONEncoder().encode(marked)).heldSampleIndices, [2])
    }

    // MARK: - [3] 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    // 함수(또는 계산 프로퍼티) 본문 — 시그니처부터 4칸 들여쓴 닫는 중괄호까지, 주석을 지우고 공백을 접은 것.
    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return SourceContractText.compact(String(s[a.upperBound..<b.lowerBound]))
    }

    private func phoneOneHzTolerance() throws -> Double {
        let phone = SourceContractText.compact(try source("DiveComputer/FreediveDiveAnalysis.swift"))
        let marker = "static let oneHzToleranceSeconds: TimeInterval = "
        let r = try XCTUnwrap(phone.range(of: marker), "아이폰 분석의 1 Hz 허용치를 찾지 못했다")
        let tail = phone[r.upperBound...].prefix { "0123456789.".contains($0) }
        return try XCTUnwrap(Double(String(tail)))
    }

    func testTheDiveScreenFeedsStalenessToTheSignalAndToTheEngine() throws {
        let main = try source("watch Watch App/DiveMainView.swift")
        let screen = try body(of: "private var freediveActiveScreen: some View {", in: main)
        XCTAssertTrue(screen.contains("let depthSignal = FreediveDisplayRules.depthSignal( isUnavailable: sensorManager.isUnavailable, isStale: sensorManager.isStale, attemptActive: freediveEngine.phase == .diving || freediveEngine.isManualDiveActive) let signalAvailable = depthSignal != .lost let signalDelayed = depthSignal == .delayed"),
                      "프리다이브 화면의 수심 신호가 isStale을 보지 않는다")
        XCTAssertTrue(screen.contains("isDepthSignalAvailable: signalAvailable, isDepthSignalDelayed: signalDelayed ) {"), "계기 페이지에 늦음을 넘기지 않는다")
        XCTAssertTrue(screen.contains("freediveControlScreen(poolMeters: poolMeters, signalAvailable: signalAvailable, signalDelayed: signalDelayed)"))
        let control = try body(of: "private func freediveControlScreen(poolMeters: Double, signalAvailable: Bool, signalDelayed: Bool) -> some View {", in: main)
        XCTAssertTrue(control.contains("isDepthSignalAvailable: signalAvailable, isDepthSignalDelayed: signalDelayed,"), "제어 페이지에 늦음을 넘기지 않는다")

        // 엔진에는 통합 시계의 낡음(isStale)이 아니라 '새 측정이 5 s 넘게 도착하지 않았다'(isDepthHeld)를 넘긴다 —
        // isStale은 늦게 도착한 측정을 도착하자마자 낡았다고 하므로, 그것으로 표시하면 새로 도착한 측정까지 반복이 된다.
        let tick = try body(of: "private func tickFreedive() {", in: main)
        XCTAssertTrue(tick.contains("let events = freediveEngine.tick(.init( depth: calcDepth, velocity: sensorManager.depthRate, now: Date(), isSensorUnavailable: sensorManager.isUnavailable, isDepthHeld: sensorManager.isDepthHeld ))"),
                      "수심 종목 틱이 반복 여부를 엔진에 넘기지 않는다 — 붙잡힌 값이 측정으로 남는다")
        XCTAssertTrue(tick.contains("freediveEngine.tickManual(now: Date(), depth: calcDepth, captureDepth: captureDepth, isSensorUnavailable: captureDepth && sensorManager.isUnavailable, isDepthHeld: captureDepth && sensorManager.isDepthHeld)"),
                      "DYN 틱이 반복 여부를 엔진에 넘기지 않는다")
        XCTAssertFalse(tick.contains("sensorManager.isStale"), "프리다이브 틱이 통합 시계의 낡음으로 샘플을 가른다")

        let engineSrc = try source("watch Watch App/FreediveStateEngine.swift")
        let code = SourceContractText.compact(engineSrc)
        XCTAssertTrue(code.contains("var isDepthHeld: Bool = false }"))
        XCTAssertTrue(code.contains("sessionMaxDepth = max(sessionMaxDepth, currentDiveMaxDepth) appendDepthSample(input.depth, held: input.isDepthHeld)"),
                      "수심 경로가 매초 샘플을 남기지 않는다(또는 반복을 표시하지 않는다)")
        XCTAssertTrue(code.contains("sessionMaxDepth = max(sessionMaxDepth, currentDiveMaxDepth) appendDepthSample(currentDepth, held: isDepthHeld) }"),
                      "DYN 경로가 매초 샘플을 남기지 않는다(또는 반복을 표시하지 않는다)")
        XCTAssertEqual(code.components(separatedBy: "appendDepthSample(").count - 1, 3, "샘플을 남기는 자리가 두 경로(+선언)가 아니다")
        XCTAssertFalse(code.contains("{ appendDepthSample("), "샘플을 조건부로 남긴다 — 건너뛴 초만큼 뒤 샘플의 시각이 당겨진다")
        // 표시는 샘플과 함께 다닌다: 서브 잠수 첨부 두 자리, 끊긴 잠수의 마감, 영속 스냅샷과 그 복원.
        XCTAssertEqual(code.components(separatedBy: "sub.heldSampleIndices = depthBuffer.heldIndicesOrNil").count - 1, 2)
        XCTAssertTrue(code.contains("sub.heldSampleIndices = ip.samples.isEmpty ? nil : ip.heldSampleIndices"))
        XCTAssertTrue(code.contains("samples: depthBuffer.samples, isManual: isManual, heldSampleIndices: depthBuffer.heldIndicesOrNil)"))
        XCTAssertTrue(code.contains("depthBuffer = DepthProfileBuffer(samples: ip.samples, heldIndices: ip.heldSampleIndices ?? [])"))
        XCTAssertTrue(SourceContractText.compact(main).contains("sub.depthSamples = ip.samples.isEmpty ? nil : ip.samples sub.heldSampleIndices = ip.samples.isEmpty ? nil : ip.heldSampleIndices"),
                      "재개하지 못한 세션의 마지막 잠수가 표시를 잃는다")
    }

    func testThePagesDrawDelayInTheirStateAmberWithoutHidingTheNumber() throws {
        let pager = try source("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertEqual(try body(of: "private var depthValueColor: Color {", in: pager),
                       "if isDepthSignalAvailable, isDepthSignalDelayed, discipline.usesDepthSensor { return DiveColors.fdStatic } return (!isDepthSignalAvailable && discipline.usesDepthSensor) ? DiveColors.fdHeart : .white",
                       "계기 페이지의 늦은 수심이 주의색(fdStatic)이 아니다 — 끊김(fdHeart)이 앞서야 한다")
        let glyph = try body(of: "@ViewBuilder private var signalLostGlyph: some View {", in: pager)
        let lost = try XCTUnwrap(glyph.range(of: "if !isDepthSignalAvailable, discipline.usesDepthSensor { Image(systemName: \"antenna.radiowaves.left.and.right.slash\")"))
        let delayed = try XCTUnwrap(glyph.range(of: "} else if isDepthSignalDelayed, discipline.usesDepthSensor { Image(systemName: \"antenna.radiowaves.left.and.right\") .font(.system(size: 9, weight: .black)) .foregroundColor(DiveColors.fdStatic) .position(x: 118, y: 18) .accessibilityLabel(Text(\"alarm.sensor_delay\".localized))"),
                                    "계기 페이지가 늦음을 신호 기호 자리에 그리지 않는다")
        XCTAssertLessThan(lost.lowerBound, delayed.lowerBound, "끊김 기호가 늦음 기호보다 앞서지 않는다")
        // 히어로·다이얼이 그 색을 숫자에 쓴다(숫자를 지우지 않는다).
        XCTAssertEqual(SourceContractText.compact(pager).components(separatedBy: "depthValueColor: depthValueColor").count - 1, 2)
        // fdStatic은 이 페이지들이 이미 상태에 쓰는 앰버다(히어로 SURFACE — 권장 휴식 미만).
        XCTAssertTrue(SourceContractText.compact(try source("watch Watch App/Components/Freedive/FreediveDepthPages.swift"))
            .contains("valueColor: (recommendedRest > 0 && surfaceInterval < recommendedRest) ? DiveColors.fdStatic : accent,"))

        let control = try source("watch Watch App/FreediveMainScreen.swift")
        XCTAssertEqual(try body(of: "private func depthSignalColor(live: Color) -> Color {", in: control),
                       "if !isDepthSignalAvailable { return FreediveVisual.danger } return isDepthSignalDelayed ? FreediveVisual.accent : live",
                       "제어 페이지의 늦은 수심이 주의색이 아니다")
        XCTAssertEqual(try body(of: "private var depthSignalLabelKey: String {", in: control),
                       "if !isDepthSignalAvailable { return \"freedive.alert.sensor_lost\" } return isDepthSignalDelayed ? \"alarm.sensor_delay\" : \"freedive.col.depth\"")
        let code = SourceContractText.compact(control)
        XCTAssertTrue(code.contains(".foregroundColor(depthSignalColor(live: FreediveVisual.depth)) .accessibilityLabel(Text(depthSignalLabelKey.localized))"),
                      "헤더의 신호 기호가 늦음을 그리지 않는다")
        XCTAssertTrue(code.contains("accent: depthSignalColor(live: FreediveVisual.depth) )"), "수심 레일이 늦음을 그리지 않는다")
        XCTAssertTrue(code.contains(".monospacedDigit() .foregroundColor(depthSignalColor(live: .white))"), "큰 수심 숫자가 늦음을 그리지 않는다")
        XCTAssertTrue(code.contains("depthValue = depthString(displayDepth) + depthUnit.symbol depthColor = depthSignalColor(live: FreediveVisual.depth)"),
                      "DYN 수심 칸이 늦음을 그리지 않는다")
        // FreediveVisual.accent는 이 화면이 이미 상태에 쓰는 앰버다(휴식 부족).
        XCTAssertTrue(code.contains("siEnough ? FreediveVisual.recovery : FreediveVisual.accent"))
        // 새 문자열 없음 — 늦음의 VoiceOver 문구는 기존 키다.
        for loc in ["en", "ko", "de", "ja"] {
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("\"alarm.sensor_delay\" = "), "\(loc)에 alarm.sensor_delay가 없다")
        }
    }

    // MARK: - [4] 계기 페이지 늦음 기호의 자리

    private func symbolSize(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight) throws -> CGSize {
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: config), "심볼 \(name)이 없다").size
    }

    func testTheDelayGlyphFitsTheSignalSlot() throws {
        let delayed = try symbolSize("antenna.radiowaves.left.and.right", 9, .black)
        let lost = try symbolSize("antenna.radiowaves.left.and.right.slash", 9, .black)
        let lock = try symbolSize("lock.fill", 9, .black)
        XCTAssertLessThanOrEqual(delayed.width, lost.width + 0.01, "늦음 기호가 신호 상실 기호 자리보다 넓다")
        XCTAssertLessThanOrEqual(delayed.height, lost.height + 0.5)
        let left = 118 - delayed.width / 2
        let right = 118 + delayed.width / 2
        // 왼쪽: 상태줄 칸(FreediveStatusLabel, 캔버스 x 22…108)의 오른쪽 끝 — 캔버스는 화면에 맞춰 확대되므로 화면마다 옮긴다.
        // 오른쪽: 자물쇠(x 132)와 1pt 띄우고, 시계 왼쪽의 상태 아이콘(x 138) · 시계 글자(화면별 최소 x)보다 앞.
        for screen in WatchSystemClockZone.measuredScreens {
            let labelRight = screen.screenX(canvasX: 108)
            XCTAssertGreaterThanOrEqual(left, labelRight,
                                        String(format: "%@: 늦음 기호(%.2f)가 상태줄 칸 끝(%.2f)을 덮는다", screen.name, left, labelRight))
            XCTAssertLessThan(right, screen.glyphMinX - WatchSystemClockZone.minimumClearance, "\(screen.name): 시계에 닿는다")
        }
        XCTAssertLessThanOrEqual(right, 132 - lock.width / 2 - 1, "자물쇠 기호에 붙는다")
        XCTAssertLessThan(right, 138, "시계 왼쪽 상태 아이콘 자리에 닿는다")
        // 같은 자리의 신호 상실 기호보다 왼쪽으로 더 나가지 않는다(지금 출시된 배치를 넘지 않는다).
        XCTAssertGreaterThanOrEqual(left, 118 - lost.width / 2 - 0.01)
    }

    // MARK: - [5] 프로파일 시간축

    func testTheProfileTimeAxisIsNeverShorterThanTheDiveTime() throws {
        typealias R = FreediveDisplayRules
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 34, elapsed: 33), 33)
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 35, elapsed: 33), 34, "샘플이 더 길면 샘플을 따른다")
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 20, elapsed: 33), 33, "낡은 초가 빠진 프로파일의 끝 라벨이 잠수 시간보다 짧다")
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 1, elapsed: 33), 0, "곡선이 없는데 시간축을 늘린다")
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 0, elapsed: 33), 0)
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 20, elapsed: .nan), 19)
        XCTAssertEqual(R.profileSpanSeconds(sampleCount: 20, elapsed: -5), 19)
        let pages = SourceContractText.compact(try source("watch Watch App/Components/Freedive/FreediveDepthPages.swift"))
        XCTAssertTrue(pages.contains("Text(FreediveFormat.clock(FreediveDisplayRules.profileSpanSeconds(sampleCount: samples.count, elapsed: elapsed)))"))
        XCTAssertTrue(pages.contains("FreediveDepthProfileGraph(samples: samples, maxScale: maxScale, accent: accent, scaleBottomText: scaleBottomText, elapsed: diveElapsed)"))
        XCTAssertFalse(pages.contains("FreediveFormat.clock(TimeInterval(max(samples.count - 1, 0)))"))
    }
}
