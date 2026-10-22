//
//  FreediveLateMaxDepthTests.swift
//  watch Watch AppTests
//
//  프리다이브 수심 잠수의 '늦게 온 HealthKit 최대 수심' — FreediveLateMaxDepth(순수) + FreediveStateEngine.noteLateMaxDepth + 배선.
//
//  고정하는 것:
//    [1] 올릴 값 = min(적립된 지난 측정의 최대, 이번 잠수 시작 뒤 측정된 HK 최대) — 앞 잠수의 늦은 배치는 이번 잠수 최대가 되지 않는다.
//    [2] noteLateMaxDepth는 잠수 중에만, 이 잠수의 최대와 세션 최대만 올린다. 샘플·목표 알림·간격 표지는 건드리지 않는다.
//    [3] 탈락한 담금의 되돌림(스냅샷)과 크래시 재개는 그대로다 — 새 영속 필드 없이 진행 스냅샷의 maxDepth가 값을 싣는다.
//    [4] 152 기록의 모양(잠수 #4)으로 7.4 m까지 내려가는 잠수: 5.4–6.6 m 대역과 그 아래에서 매초 샘플이 하나씩 쌓이고,
//        수심 숫자가 놓친 반환점(배치로 늦게 온 측정)이 기록의 최대가 된다.
//    [5] 배선: 수심 종목 틱이 매 틱 소비하고(엔진 틱 앞), 스쿠버의 소비는 그대로다.
//
//  재생의 HealthKit 배달(펌프 재실행마다 그 사이 측정이 몰려온다, 시스템이 초마다 측정을 쓴다)은 가정이다 — 실기기에서 잰 값이 아니다.
//  지난 측정을 적립하는 규칙(수신보다 3초 넘게 앞선 측정의 최대)은 DiveSensorManager.ingestHKDepth의 규칙을 옮긴 것이고,
//  그 문장은 HKDepthPumpWiringContractTests가 소스로 고정한다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveLateMaxDepthTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    private func engine(_ configure: (inout FreediveSettings) -> Void = { _ in }) -> FreediveStateEngine {
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        s.enableTargetAlarm = false
        configure(&s)
        let e = FreediveStateEngine(settings: s)
        e.startSession(logTag: "CWT")
        return e
    }

    @discardableResult
    private func tick(_ e: FreediveStateEngine, _ depth: Double, at offset: Double) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: 0, now: t(offset), isSensorUnavailable: false))
    }

    private func targetEvents(_ events: [FreediveStateEngine.Event]) -> Int {
        events.filter { if case .targetDepthReached = $0 { return true } else { return false } }.count
    }

    private func depthMarks(_ events: [FreediveStateEngine.Event]) -> [Double] {
        events.compactMap { if case .depthMark(let m) = $0 { return m } else { return nil } }
    }

    // MARK: - [1] 순수 판정

    func testValueTable() {
        typealias F = FreediveLateMaxDepth
        let rows: [(pending: Double?, inDive: Double?, expected: Double?, why: String)] = [
            (nil, 7.44, nil, "적립된 값이 없다"),
            (7.44, nil, nil, "잠수 중이 아니거나 이번 잠수의 HK 측정이 없다"),
            (nil, nil, nil, "둘 다 없다"),
            (7.44, 7.44, 7.44, "이번 잠수의 측정 그대로"),
            (7.38, 7.44, 7.38, "적립 값이 이번 잠수 최대보다 작다 — 적립 값"),
            (9.20, 7.44, 7.44, "앞 잠수의 늦은 배치(더 깊다) — 이번 잠수의 측정을 넘지 않는다"),
            (.nan, 7.44, nil, "NaN 적립"),
            (7.44, .nan, nil, "NaN 이번 잠수"),
            (.infinity, 7.44, nil, "무한대 적립"),
            (7.44, .infinity, nil, "무한대 이번 잠수"),
            (0, 7.44, nil, "0 적립"),
            (-1, 7.44, nil, "음수 적립"),
            (7.44, 0, nil, "0 이번 잠수"),
        ]
        for r in rows {
            XCTAssertEqual(F.value(pending: r.pending, inDiveHKMax: r.inDive), r.expected,
                           "\(String(describing: r.pending)), \(String(describing: r.inDive)): \(r.why)")
        }
        // 격자 불변식: 결과가 있으면 두 입력 모두 이하이고, 둘 중 하나와 같다.
        let grid: [Double?] = [nil, -2, 0, 0.5, 3, 6.6, 7.44, 30, .nan, .infinity]
        for p in grid {
            for d in grid {
                guard let v = F.value(pending: p, inDiveHKMax: d) else { continue }
                XCTAssertLessThanOrEqual(v, p!)
                XCTAssertLessThanOrEqual(v, d!)
                XCTAssertTrue(v == p! || v == d!)
                XCTAssertGreaterThan(v, 0)
            }
        }
    }

    // MARK: - [2] noteLateMaxDepth

    func testALateValueRaisesOnlyTheMaximaWhileDiving() async {
        let e = engine()
        // 수면: 버린다.
        XCTAssertFalse(e.noteLateMaxDepth(5.0), "수면에서 받은 값을 받아들였다 — 다음 잠수의 최대가 된다")
        XCTAssertNil(e.currentDiveStartedAt)
        XCTAssertEqual(e.sessionMaxDepth, 0)
        tick(e, 2.0, at: 0)
        tick(e, 2.0, at: 1)
        XCTAssertEqual(e.phase, .diving)
        XCTAssertEqual(e.currentDiveStartedAt, t(0))
        tick(e, 3.0, at: 2)
        let samplesBefore = e.currentDiveDepthSamples ?? []
        XCTAssertTrue(e.noteLateMaxDepth(4.2))
        XCTAssertEqual(e.currentDiveMaxDepth, 4.2)
        XCTAssertEqual(e.sessionMaxDepth, 4.2)
        XCTAssertEqual(e.currentDiveDepthSamples ?? [], samplesBefore, "늦은 값이 샘플 배열을 바꿨다")
        XCTAssertEqual(e.currentDepth, 3.0, "늦은 값이 지금 수심을 바꿨다")
        // 더 얕은 값·비유한 값은 무시한다.
        XCTAssertFalse(e.noteLateMaxDepth(4.0))
        XCTAssertFalse(e.noteLateMaxDepth(.nan))
        XCTAssertFalse(e.noteLateMaxDepth(.infinity))
        XCTAssertEqual(e.currentDiveMaxDepth, 4.2)
        // 기록: 잠수의 최대가 늦은 값이다.
        tick(e, 3.5, at: 3)
        tick(e, 0.2, at: 4)
        tick(e, 0.2, at: 4 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.subDives[0].maxDepth, 4.2, accuracy: 1e-9)
        XCTAssertEqual(e.subDives[0].depthSamples ?? [], [3.0, 3.5, 0.2, 0.2], "샘플은 매초 지금 수심만 담는다")
        XCTAssertFalse(e.noteLateMaxDepth(9.0), "잠수가 끝난 뒤의 값을 받아들였다")
        XCTAssertEqual(e.sessionMaxDepth, 4.2)
    }

    // 늦은 값은 목표 알림과 간격 표지를 울리지 않는다. 지금 수심이 닿으면 그때 울린다(한 번).
    // 목표(8 m)의 ±1 m 창 밖에 5 m 표지를 둔다 — 창 안의 표지는 목표가 흡수한다(FreediveAlertPolicy, 이 테스트와 무관).
    func testALateValueFiresNoTargetAndNoDepthMarkButLiveDepthStillDoes() async {
        let e = engine { $0.enableTargetAlarm = true; $0.targetDepth = 8.0
                         $0.enableDepthIntervalAlert = true; $0.depthIntervalMeters = 5 }
        var events: [FreediveStateEngine.Event] = []
        events += tick(e, 2.0, at: 0)
        events += tick(e, 2.0, at: 1)
        events += tick(e, 3.0, at: 2)
        XCTAssertTrue(e.noteLateMaxDepth(8.5), "목표·5 m 표지를 모두 넘는 늦은 값")
        events += tick(e, 3.5, at: 3)
        events += tick(e, 4.0, at: 4)
        XCTAssertEqual(targetEvents(events), 0, "지나간 순간의 값이 목표 알림을 울렸다")
        XCTAssertEqual(depthMarks(events), [], "지나간 순간의 값이 간격 표지를 울렸다")
        // 지금 수심이 5 m를 지나면 표지, 8 m에 닿으면 목표 — 각각 한 번.
        events += tick(e, 5.2, at: 5)
        events += tick(e, 6.5, at: 6)
        events += tick(e, 8.1, at: 7)
        events += tick(e, 8.3, at: 8)
        XCTAssertEqual(depthMarks(events), [5], "지금 수심의 5 m 표지가 한 번 울리지 않았다")
        XCTAssertEqual(targetEvents(events), 1, "지금 수심이 목표에 닿았는데 목표 알림이 한 번 울리지 않았다")
        // 목표가 이미 울린 뒤의 더 깊은 늦은 값도 다시 울리지 않는다.
        XCTAssertTrue(e.noteLateMaxDepth(9.0))
        events += tick(e, 8.2, at: 9)
        XCTAssertEqual(targetEvents(events), 1)
        XCTAssertEqual(e.currentDiveMaxDepth, 9.0)
    }

    // MARK: - [3] 탈락한 담금의 되돌림 · 크래시 재개

    func testAnInvalidDipDiscardsTheLateMaximumWithTheDip() async {
        let e = engine()
        tick(e, 2.0, at: 0)
        tick(e, 2.0, at: 1)
        tick(e, 4.0, at: 3)
        tick(e, 0.2, at: 6)
        tick(e, 0.2, at: 8)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.sessionMaxDepth, 4.0)
        // 2초짜리 담금(유효 최소 3초 미만) — 늦은 값이 최대를 올려도 담금이 탈락하면 함께 사라진다.
        tick(e, 1.2, at: 100)
        tick(e, 1.2, at: 101)
        XCTAssertEqual(e.phase, .diving)
        XCTAssertTrue(e.noteLateMaxDepth(5.0))
        XCTAssertEqual(e.sessionMaxDepth, 5.0)
        tick(e, 0.3, at: 102)
        tick(e, 0.3, at: 103)
        tick(e, 0.3, at: 104)
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1, "탈락한 담금이 기록됐다")
        XCTAssertEqual(e.sessionMaxDepth, 4.0, "탈락한 담금의 늦은 최대가 세션 최대에 남았다 — 스냅샷 되돌림이 깨졌다")
    }

    func testTheInProgressSnapshotCarriesTheLateMaximumAndAResumedDiveKeepsIt() async throws {
        FreediveStateEngine.clearOrphanState()
        let e1 = engine()
        tick(e1, 2.0, at: 0)
        tick(e1, 2.0, at: 1)
        tick(e1, 8.0, at: 6)                    // 진행 스냅샷 flush(max 8)
        XCTAssertTrue(e1.noteLateMaxDepth(9.5))
        tick(e1, 8.2, at: 11)                   // 다음 flush — 늦은 최대가 기존 maxDepth 칸에 실린다
        let p = try XCTUnwrap(FreediveStateEngine.loadResumableSession(now: t(15)))
        let ip = try XCTUnwrap(p.inProgress, "진행 중 잠수 스냅샷이 없다")
        XCTAssertEqual(ip.maxDepth, 9.5, accuracy: 1e-9, "진행 스냅샷이 늦은 최대를 싣지 않는다")

        let e2 = FreediveStateEngine()
        e2.resumeSession(p)
        tick(e2, 8.0, at: 20)                   // 아직 깊다 — 같은 잠수를 계속
        XCTAssertEqual(e2.phase, .diving)
        XCTAssertEqual(e2.currentDiveStartedAt, t(0), "재개한 잠수의 시작 시각이 원래 값이 아니다")
        XCTAssertGreaterThanOrEqual(e2.currentDiveMaxDepth, 9.5)
        XCTAssertTrue(e2.noteLateMaxDepth(10.0), "재개한 잠수가 늦은 값을 받지 않는다")
        tick(e2, 0.2, at: 30)
        tick(e2, 0.2, at: 30 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e2.diveCount, 1)
        XCTAssertEqual(e2.subDives[0].maxDepth, 10.0, accuracy: 1e-9)
    }

    // MARK: - [4] 152 기록의 모양 — 7.4 m 잠수

    struct HKDelivery { let at: Double; let readings: [(measuredAt: Double, depth: Double)] }

    struct DipRun {
        var shown: [Int: Double] = [:]
        var samples: [Double] = []
        var subDiveMaxDepth = 0.0
        var subDiveDuration = 0.0
        var subDiveStart: Date?
        var events: [FreediveStateEngine.Event] = []
        var overlaySeconds = 0
        var unavailableSeconds = 0
        var foldedLateValues: [Double] = []
    }

    // 잠수 #4의 기록된 하강(CM) → 6.6 m 아래(CM 수심 없음, HK만) → 재구성한 대역 상승(CM) → 기록된 상승(CM).
    static let loggedDescent = [2.11, 2.45, 2.78, 3.18, 3.47, 3.97, 4.35, 4.78, 5.21, 5.64, 6.31, 6.53]
    static let bandAscent = [6.55, 6.35, 6.10]
    static let loggedAscent = [5.15, 4.62, 4.03, 3.22, 2.51, 1.62, 0.74]
    // 6.6 m 아래의 실제 수심(초 15…24, 측정 시각 = 초 + 0.2). 반환점 7.44 m는 기록의 HK 값과 같다.
    static let deepTruth: [Int: Double] = [15: 6.80, 16: 7.05, 17: 7.25, 18: 7.40, 19: 7.44,
                                           20: 7.38, 21: 7.20, 22: 6.95, 23: 6.75, 24: 6.62]
    // 펌프 재실행마다 그 사이 측정이 몰려온다. 21.0 s의 재실행은 비어 있었고, 반환점(19.2 s)은 23.4 s에 4.2 s 늦게 왔다.
    static let deliveries: [HKDelivery] = [
        HKDelivery(at: 15.9, readings: [(15.2, 6.80)]),
        HKDelivery(at: 18.6, readings: [(16.2, 7.05), (17.2, 7.25), (18.2, 7.40)]),
        HKDelivery(at: 21.0, readings: []),
        HKDelivery(at: 23.4, readings: [(19.2, 7.44), (20.2, 7.38), (21.2, 7.20), (22.2, 6.95), (23.2, 6.75)]),
        HKDelivery(at: 25.6, readings: [(24.2, 6.62)]),
    ]

    private func cmTimeline() -> (cm: [Int: Double], end: Int) {
        var cm: [Int: Double] = [0: 0.3, 1: 1.2, 2: 1.7]
        var t = 3
        for d in Self.loggedDescent { cm[t] = d; t += 1 }       // 3…14
        t = 25
        for d in Self.bandAscent { cm[t] = d; t += 1 }          // 25…27
        for d in Self.loggedAscent { cm[t] = d; t += 1 }        // 28…34
        for d in [0.3, 0.2, 0.2, 0.2] { cm[t] = d; t += 1 }     // 35…38
        return (cm, t - 1)
    }

    // waterDensity: 담수(1.000)면 엔진이 받는 수심(calcDepth)은 원시 수심 × 1.025다 — 실제 DepthFilter의 보정 함수로 옮긴다.
    // convertLateValues: 늦은 값을 같은 보정으로 옮겨 견준다(출시 배선). false는 옮기지 않던 대조다.
    private func runDip(mapping: ReplayCMStateMapping, consumeLateValues: Bool, waterDensity: Double = 1.025,
                        convertLateValues: Bool = true,
                        configure: (inout FreediveSettings) -> Void = { _ in }) -> DipRun {
        let line = cmTimeline()
        var model = DepthReplayModel(diveStartedAt: 0)
        let e = engine(configure)
        var out = DipRun()
        let filter = DepthFilter()
        filter.setWaterDensity(waterDensity)
        let toCalcDepth: (Double) -> Double = { filter.correctedDepth(fromRaw: $0) }
        // DiveSensorManager의 갭 보상 이력과 '지난 측정' 적립을 옮긴 것.
        var history: [(start: Date?, end: Date, depth: Double, latest: Double)] = []
        var pending = 0.0
        var previousShown = 0.0
        var deliveryIndex = 0

        for tenth in 0...(line.end * 10) {
            let now = Double(tenth) / 10
            if tenth % 10 == 0 {
                let second = tenth / 10
                if let depth = line.cm[second] {
                    model.cm(depth: depth, state: mapping.state(forDepth: depth), at: now)
                } else {
                    model.cm(depth: nil, state: .sensorDepthError, at: now)
                }
            }
            while deliveryIndex < Self.deliveries.count, Self.deliveries[deliveryIndex].at <= now + 1e-9 {
                let d = Self.deliveries[deliveryIndex]
                deliveryIndex += 1
                for r in d.readings {
                    history.append((t(r.measuredAt), t(r.measuredAt), r.depth, r.depth))
                    if r.measuredAt < d.at - 3.0 { pending = max(pending, r.depth) }
                }
                if let newest = d.readings.max(by: { $0.measuredAt < $1.measuredAt }) {
                    model.hk(depth: newest.depth, measuredAt: newest.measuredAt, at: d.at)
                }
            }
            guard tenth % 10 == 0 else { continue }
            let second = tenth / 10
            let verdict = model.verdict(at: now)
            if verdict.overlay { out.overlaySeconds += 1 }
            if verdict.unavailable { out.unavailableSeconds += 1 }
            let shown = model.rawDepth
            out.shown[second] = shown
            // tickFreedive의 순서: 엔진 틱 앞에서 매 틱 소비한다.
            let consumed: Double? = pending > 0 ? pending : nil
            pending = 0
            let convert: (Double) -> Double = convertLateValues ? toCalcDepth : { $0 }
            if consumeLateValues,
               let late = FreediveLateMaxDepth.value(
                pending: consumed.map(convert),
                inDiveHKMax: e.currentDiveStartedAt.flatMap { start in
                    history.filter { $0.end >= start }
                        .map { HKDepthReading.valueAttributable(toDipStartingAt: start,
                                                                previousDipEndedAt: e.subDives.last?.endedAt,
                                                                intervalStart: $0.start,
                                                                maxDepth: $0.depth, mostRecentDepth: $0.latest) }
                        .max() }.map(convert)),
               e.noteLateMaxDepth(late) {
                out.foldedLateValues.append(late)
            }
            let calc = toCalcDepth(shown)
            out.events += e.tick(.init(depth: calc, velocity: calc - previousShown,
                                       now: t(now), isSensorUnavailable: verdict.unavailable,
                                       isDepthHeld: model.isDepthHeld(at: now)))
            previousShown = calc
        }
        if let sub = e.subDives.last {
            out.samples = sub.depthSamples ?? []
            out.subDiveMaxDepth = sub.maxDepth
            out.subDiveDuration = sub.duration
            out.subDiveStart = sub.startedAt
        }
        return out
    }

    func testADipBeyondTheLimitRecordsEverySecondAndTheTrueMaximum() async {
        for mapping in ReplayCMStateMapping.allCases {
            let r = runDip(mapping: mapping, consumeLateValues: true)
            let label = "\(mapping)"
            XCTAssertEqual(r.overlaySeconds, 0, "\(label): 전체 화면이 떴다")
            XCTAssertEqual(r.unavailableSeconds, 0, "\(label): 센서 유실 판정이 섰다")
            XCTAssertEqual(r.subDiveStart, t(1), "\(label): 잠수 시작 시각")
            // 잠수 시작 다음 틱(3 s)부터 수면 확정 틱(37 s)까지 매초 하나 — 샘플 = 그 초에 보인 수심 그대로.
            let expected = (3...37).map { r.shown[$0]! }
            XCTAssertEqual(r.samples, expected, "\(label): 프로파일이 매초 보인 수심과 다르다 — 빠지거나 겹친 초가 있다")
            XCTAssertGreaterThanOrEqual(Double(r.samples.count), r.subDiveDuration - 1, "\(label): 결손")
            // 대역(5.4–6.6 m)과 그 아래의 초가 전부 들어 있다.
            let bandAndBeyond = (3...37).filter { r.shown[$0]! >= 5.4 }
            XCTAssertEqual(bandAndBeyond.count, 16, "\(label): 5.4 m 아래에 머문 초의 수가 입력과 다르다 — 재생을 다시 확인하라")
            XCTAssertEqual(r.samples.filter { $0 >= 5.4 }.count, bandAndBeyond.count,
                           "\(label): 5.4 m 아래의 초가 프로파일에서 빠졌다")
            XCTAssertTrue(r.samples.contains { $0 > 6.6 }, "\(label): 6.6 m 아래의 HK 값이 프로파일에 없다")
            // 수심 숫자는 반환점(7.44)을 보지 못했다 — 그 값은 배치로 4.2 s 늦게 왔다. 기록의 최대는 반환점이다.
            XCTAssertEqual(r.samples.max() ?? 0, 7.40, accuracy: 1e-9, "\(label): 재생 입력이 바뀌었다")
            XCTAssertEqual(r.subDiveMaxDepth, 7.44, accuracy: 1e-9,
                           "\(label): 기록의 최대가 실제 최대(반환점 7.44 m)가 아니다")
            XCTAssertEqual(r.foldedLateValues, [7.44], "\(label): 늦은 값 반영이 한 번이 아니다")
        }
    }

    // 소비하지 않던 배선(스쿠버만 소비)에서는 같은 잠수의 기록 최대가 화면이 본 최대에 머문다.
    func testWithoutTheFoldTheLoggedMaximumStopsAtTheShownMaximum() async {
        let r = runDip(mapping: .ratioOnly, consumeLateValues: false)
        XCTAssertEqual(r.subDiveMaxDepth, 7.40, accuracy: 1e-9)
        XCTAssertLessThan(r.subDiveMaxDepth, 7.44)
    }

    // 목표가 반환점과 화면 최대 사이에 있으면, 늦게 온 반환점은 목표 알림을 울리지 않는다(상승 중에 울리게 된다).
    func testTheLateTurnDoesNotRingATargetTheLiveDepthNeverReached() async {
        let r = runDip(mapping: .ratioOnly, consumeLateValues: true) {
            $0.enableTargetAlarm = true
            $0.targetDepth = 7.42
        }
        XCTAssertEqual(r.subDiveMaxDepth, 7.44, accuracy: 1e-9)
        XCTAssertEqual(targetEvents(r.events), 0, "지나간 반환점이 상승 중에 목표 알림을 울렸다")
        // 같은 잠수에서 목표가 화면 최대 아래면 지금 수심으로 울린다(한 번).
        let reached = runDip(mapping: .ratioOnly, consumeLateValues: true) {
            $0.enableTargetAlarm = true
            $0.targetDepth = 7.0
        }
        XCTAssertEqual(targetEvents(reached.events), 1)
    }

    // MARK: - [5] 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    // 줄마다 문자열 리터럴 밖의 첫 `//`부터 줄 끝까지 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var inString = false, escaped = false, previousWasSlash = false
                var index = line.startIndex
                while index < line.endIndex {
                    let c = line[index]
                    if inString {
                        if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                        previousWasSlash = false
                    } else if c == "\"" {
                        inString = true; previousWasSlash = false
                    } else if c == "/" {
                        if previousWasSlash { return String(line[..<line.index(before: index)]) }
                        previousWasSlash = true
                    } else {
                        previousWasSlash = false
                    }
                    index = line.index(after: index)
                }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return compact(String(s[a.upperBound..<b.lowerBound]))
    }

    func testTheDepthDisciplineTickConsumesEveryTickBeforeTheEngineTick() throws {
        let main = try source("watch Watch App/DiveMainView.swift")
        let tick = try body(of: "private func tickFreedive() {", in: main)
        let fold = "if let lateMax = FreediveLateMaxDepth.value( pending: sensorManager.consumePendingHistoricalMaxDepth().map { sensorManager.correctedDepth(fromRawHK: $0) }, inDiveHKMax: freediveEngine.currentDiveStartedAt.flatMap { sensorManager.hkDipMaxDepth(since: $0, previousDipEndedAt: freediveEngine.subDives.last?.endedAt) }.map { sensorManager.correctedDepth(fromRawHK: $0) }), freediveEngine.noteLateMaxDepth(lateMax) {"
        let foldAt = try XCTUnwrap(tick.range(of: fold), "수심 종목 틱이 늦은 HK 최대를 소비·반영하지 않는다(또는 이번 잠수 측정으로 제한하지 않는다)")
        let manualGuard = try XCTUnwrap(tick.range(of: "guard freediveSessionDiscipline.usesDepthSensor else {"))
        let engineTick = try XCTUnwrap(tick.range(of: "let events = freediveEngine.tick(.init("))
        XCTAssertLessThan(manualGuard.lowerBound, foldAt.lowerBound, "STA/DYN 수동 경로에서도 소비한다 — 수심 종목만이다")
        XCTAssertLessThan(foldAt.lowerBound, engineTick.lowerBound,
                          "엔진 틱 뒤에서 소비한다 — 이 틱에 끝나는 잠수의 기록에 늦은 최대가 들어가지 않는다")
        let code = compact(main)
        XCTAssertEqual(code.components(separatedBy: "sensorManager.consumePendingHistoricalMaxDepth()").count - 1, 2,
                       "늦은 HK 최대의 소비 지점이 스쿠버 틱·프리다이브 틱 두 곳이 아니다")
        XCTAssertTrue(code.contains("if isDiving, let lateBatchMax = sensorManager.consumePendingHistoricalMaxDepth() { pendingLoadDepthMax = max(pendingLoadDepthMax, sensorLimitLoadDepth(lateBatchMax))"),
                      "스쿠버 틱의 소비·로딩 반영이 바뀌었다")
        // 이번 잠수의 상한: 구간이 잠수 안에서 시작한 샘플만 구간 최대를, 앞 잠수에 걸친 샘플은 최신 값만 센다.
        let sensor = try source("watch Watch App/DiveSensorManager.swift")
        let dipMax = try body(of: "func hkDipMaxDepth(since dipStart: Date, previousDipEndedAt: Date?) -> Double? {", in: sensor)
        XCTAssertEqual(dipMax, "var maxV: Double? = nil for s in hkDepthHistory where s.end >= dipStart { let v = HKDepthReading.valueAttributable(toDipStartingAt: dipStart, previousDipEndedAt: previousDipEndedAt, intervalStart: s.start, maxDepth: s.depth, mostRecentDepth: s.latest) if maxV == nil || v > maxV! { maxV = v } } return maxV",
                       "프리다이브 잠수 상한이 앞 잠수에 걸친 샘플의 구간 최대를 센다")
        XCTAssertEqual(try body(of: "func correctedDepth(fromRawHK raw: Double) -> Double {", in: sensor),
                       "depthFilter.correctedDepth(fromRaw: raw)")
        let filter = try source("watch Watch App/DepthFilter.swift")
        XCTAssertEqual(try body(of: "func correctedDepth(fromRaw rawDepth: Double) -> Double {", in: filter),
                       "let zeroed = config.autoZeroEnabled ? max(0.0, rawDepth - surfaceOffset) : rawDepth return max(0.0, zeroed * (1.025 / config.waterDensity))",
                       "보정이 update()의 칼만 앞 보정(수면 오프셋·밀도)과 다르다")
        // 스쿠버 갭 보상은 여전히 보수 방향의 구간 최대를 쓴다.
        XCTAssertTrue(compact(sensor).contains("func hkMaxDepth(since start: Date) -> Double? { var maxV: Double? = nil for s in hkDepthHistory where s.end >= start { if maxV == nil || s.depth > maxV! { maxV = s.depth } } return maxV }"))
    }

    // MARK: - 앞 잠수에 걸친 샘플·담수

    // 값이 여럿인 HealthKit 샘플 하나가 앞 잠수(12 m)부터 이번 잠수까지 걸쳐 있으면, 그 구간 최대(12 m)는 이번 잠수의 최대가 아니다.
    // 이번 잠수에는 그 샘플의 최신 값만 돌린다 — 구간 끝만 보고 구간 최대를 세면 7 m 잠수가 12 m로 기록된다.
    func testASeriesSampleThatBeganInThePreviousDipDoesNotLiftThisDipToThePreviousMaximum() async throws {
        // 1번 잠수는 0~9 s(12 m)다 — 걸친 샘플은 그 안(5 s)에서 시작해 2번 잠수 도중(190 s)에 끝난다.
        let straddling = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(
            quantityMeters: 9.0, endDate: t(190), count: 40, mostRecentMeters: 6.8, mostRecentEnd: t(190),
            maximumMeters: 12.0, source: nil, startDate: t(5))))
        XCTAssertEqual(straddling.depth, 6.8)
        XCTAssertEqual(straddling.maxDepth, 12.0)
        XCTAssertEqual(straddling.intervalStart, t(5), "값이 여럿인 샘플의 구간 시작을 잃었다")
        let single = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(quantityMeters: 6.9, endDate: t(185), count: 1)))
        XCTAssertEqual(single.intervalStart, t(185), "값이 하나인 샘플의 구간은 그 측정이다")
        let unknownStart = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(
            quantityMeters: 9.0, endDate: t(190), count: 40, mostRecentMeters: 6.8, mostRecentEnd: t(190), maximumMeters: 12.0)))
        XCTAssertNil(unknownStart.intervalStart, "시작을 모르는 구간 최대를 어느 잠수에 돌린다")
        // 돌릴 수 있는 값의 표(잠수 판정 180 s, 앞 잠수의 끝 9 s).
        func attributable(_ start: Date?, _ maxDepth: Double, _ latest: Double) -> Double {
            HKDepthReading.valueAttributable(toDipStartingAt: t(180), previousDipEndedAt: t(9), intervalStart: start,
                                             maxDepth: maxDepth, mostRecentDepth: latest)
        }
        XCTAssertEqual(attributable(t(5), 12.0, 6.8), 6.8, "앞 잠수 안에서 시작한 구간의 최대를 이번 잠수에 돌린다")
        XCTAssertEqual(attributable(nil, 12.0, 6.8), 6.8)
        XCTAssertEqual(attributable(t(180), 7.0, 6.9), 7.0)
        XCTAssertEqual(attributable(t(181), 7.44, 6.9), 7.44, "잠수 안에서 시작한 구간의 최대(반환점)를 버린다")

        // 엔진: 1번 잠수 12 m → 수면 → 2번 잠수 7 m. 걸친 샘플이 2번 잠수 도중(190 s)에 온다.
        let e = engine()
        tick(e, 2.0, at: 0); tick(e, 2.0, at: 1)
        for s in 2...8 { tick(e, 12.0, at: Double(s)) }
        tick(e, 0.2, at: 9); tick(e, 0.2, at: 9 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.subDives.last?.maxDepth ?? 0, 12.0, accuracy: 1e-9)
        XCTAssertEqual(e.subDives.last?.endedAt, t(9))
        tick(e, 2.0, at: 180); tick(e, 2.0, at: 181)
        let dipStart = try XCTUnwrap(e.currentDiveStartedAt)
        XCTAssertEqual(dipStart, t(180))
        for s in 182...194 { tick(e, 7.0, at: Double(s)) }
        XCTAssertEqual(e.currentDiveMaxDepth, 7.0)
        let history = [(start: straddling.intervalStart, end: straddling.measuredAt, depth: straddling.maxDepth, latest: straddling.depth)]
        let dipMax = history.filter { $0.end >= dipStart }
            .map { HKDepthReading.valueAttributable(toDipStartingAt: dipStart, previousDipEndedAt: e.subDives.last?.endedAt,
                                                    intervalStart: $0.start, maxDepth: $0.depth, mostRecentDepth: $0.latest) }.max()
        let late = try XCTUnwrap(FreediveLateMaxDepth.value(pending: straddling.maxDepth, inDiveHKMax: dipMax))
        XCTAssertEqual(late, 6.8)
        XCTAssertFalse(e.noteLateMaxDepth(late))
        XCTAssertEqual(e.currentDiveMaxDepth, 7.0, "앞 잠수의 최대가 이번 잠수의 기록에 올랐다")
        // 대조: 구간 끝만 보는 상한이면 12 m가 오른다.
        let endOnly = history.filter { $0.end >= dipStart }.map(\.depth).max()
        XCTAssertEqual(FreediveLateMaxDepth.value(pending: straddling.maxDepth, inDiveHKMax: endOnly), 12.0, "대조 불성립")
    }

    // 잠수 시작 판정은 필터를 거친 수심이 1 m를 넘은 첫 1 Hz 틱이라 물에 든 순간보다 늦다. 그 직전(판정 앞 5 s 안)에 시작한
    // 같은 잠수의 HealthKit 구간은 그 잠수의 것이다 — 판정 시각을 경계로 쓰면 그 구간의 반환점(구간 최대)이 최신 값으로 깎여
    // 기록에서 빠진다. 앞 잠수 보호는 그대로다: 앞 잠수가 끝나기 전에 시작한 구간은 판정 앞 5 s 안이어도 최신 값만 돌린다.
    func testATurnSampleThatBeganJustBeforeTheDetectedDipStartStillCounts() async throws {
        XCTAssertEqual(HKDepthReading.dipAttributionLeadSeconds, 5)
        func attributable(_ start: Double?, previousEnd: Double?) -> Double {
            HKDepthReading.valueAttributable(toDipStartingAt: t(180), previousDipEndedAt: previousEnd.map(t),
                                             intervalStart: start.map(t), maxDepth: 12.0, mostRecentDepth: 4.0)
        }
        // 판정 앞 창(5 s) — 앞 잠수가 오래전에 끝났으면 구간 최대.
        XCTAssertEqual(attributable(179.5, previousEnd: 9), 12.0, "판정 0.5 s 앞에 시작한 같은 잠수의 반환점을 버린다")
        XCTAssertEqual(attributable(176.0, previousEnd: 9), 12.0)
        XCTAssertEqual(attributable(175.0, previousEnd: 9), 12.0, "창의 경계(판정 − 5 s)를 포함하지 않는다")
        XCTAssertEqual(attributable(174.9, previousEnd: 9), 4.0, "창보다 앞에서 시작한 구간의 최대를 돌린다")
        XCTAssertEqual(attributable(20.0, previousEnd: 9), 4.0, "수면 휴식 초에 시작한 구간을 창 없이 돌린다")
        XCTAssertEqual(attributable(179.5, previousEnd: nil), 12.0, "첫 잠수(앞 잠수 없음)에서 창이 열리지 않는다")
        XCTAssertEqual(attributable(174.0, previousEnd: nil), 4.0)
        // 앞 잠수가 창 안에서 끝났으면 그 끝이 경계다 — 그 전에 시작한 구간은 앞 잠수의 값을 품을 수 있다.
        XCTAssertEqual(attributable(177.0, previousEnd: 178), 4.0, "앞 잠수가 끝나기 전에 시작한 구간의 최대를 이번 잠수에 돌린다")
        XCTAssertEqual(attributable(178.0, previousEnd: 178), 12.0)
        XCTAssertEqual(attributable(179.0, previousEnd: 178), 12.0)
        XCTAssertEqual(attributable(nil, previousEnd: nil), 4.0)

        // 실제 resolve와 엔진: 1번 잠수 9 m → 수면 → 2번 잠수(판정 180 s). 수심 숫자는 8 m까지만 봤고, 반환점 12 m는
        // 판정 0.6 s 앞(179.4 s)에 시작한 값 여러 개짜리 샘플에 담겨 잠수 도중(186 s)에 늦게 왔다.
        let e = engine()
        tick(e, 2.0, at: 0); tick(e, 2.0, at: 1)
        for s in 2...8 { tick(e, 9.0, at: Double(s)) }
        tick(e, 0.2, at: 9); tick(e, 0.2, at: 9 + Double(FreediveThresholds.surfaceSustainSec))
        tick(e, 2.0, at: 180); tick(e, 2.0, at: 181)
        let dipStart = try XCTUnwrap(e.currentDiveStartedAt)
        XCTAssertEqual(dipStart, t(180))
        for s in 182...186 { tick(e, 8.0, at: Double(s)) }
        XCTAssertEqual(e.currentDiveMaxDepth, 8.0)
        let turn = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(
            quantityMeters: 7.5, endDate: t(186), count: 7, mostRecentMeters: 4.0, mostRecentEnd: t(186),
            maximumMeters: 12.0, source: nil, startDate: t(179.4))))
        XCTAssertEqual(turn.intervalStart, t(179.4))
        XCTAssertEqual(turn.depth, 4.0)
        XCTAssertEqual(turn.maxDepth, 12.0)
        let history = [(start: turn.intervalStart, end: turn.measuredAt, depth: turn.maxDepth, latest: turn.depth)]
        let dipMax = history.filter { $0.end >= dipStart }
            .map { HKDepthReading.valueAttributable(toDipStartingAt: dipStart, previousDipEndedAt: e.subDives.last?.endedAt,
                                                    intervalStart: $0.start, maxDepth: $0.depth, mostRecentDepth: $0.latest) }.max()
        let late = try XCTUnwrap(FreediveLateMaxDepth.value(pending: turn.maxDepth, inDiveHKMax: dipMax))
        XCTAssertEqual(late, 12.0)
        XCTAssertTrue(e.noteLateMaxDepth(late), "같은 잠수의 반환점이 기록 최대에 오르지 않는다")
        tick(e, 0.2, at: 190); tick(e, 0.2, at: 190 + Double(FreediveThresholds.surfaceSustainSec))
        XCTAssertEqual(e.subDives.last?.maxDepth ?? 0, 12.0, accuracy: 1e-9, "잠수 기록의 최대가 반환점이 아니다")
        // 대조: 판정 시각을 경계로 쓰면 최신 값(4.0)만 돌아가 반영되지 않는다 — 기록은 8 m에 머문다.
        let atDetection = history.filter { $0.end >= dipStart }
            .map { ($0.start.map { $0 >= dipStart } ?? false) ? $0.depth : $0.latest }.max()
        XCTAssertEqual(FreediveLateMaxDepth.value(pending: turn.maxDepth, inDiveHKMax: atDetection), 4.0, "대조 불성립")
    }

    // 실제 DiveSensorManager: 수락 경로(ingestHKDepth)가 쌓은 이력에서 hkDipMaxDepth가 같은 경계를 쓴다 — 판정 0.6 s 앞에 시작한
    // 같은 잠수의 반환점은 구간 최대, 앞 잠수가 그 뒤에 끝났거나 창보다 앞에서 시작한 구간은 최신 값만.
    func testTheRealSensorManagerAttributesTheTurnSampleOfTheSameDip() async throws {
        let suiteName = "FreediveLateMaxDepthTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        defer { sm.stopDiveWorkout(); sm.setDiveActive(false) }
        let now = Date()
        let dipStart = now.addingTimeInterval(-6)
        let turn = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(
            quantityMeters: 7.5, endDate: now.addingTimeInterval(-0.5), count: 7, mostRecentMeters: 4.0,
            mostRecentEnd: now.addingTimeInterval(-0.5), maximumMeters: 12.0, source: nil,
            startDate: dipStart.addingTimeInterval(-0.6))))
        sm.ingestHKDepth([turn], via: .update)
        XCTAssertEqual(sm.hkDipMaxDepth(since: dipStart, previousDipEndedAt: now.addingTimeInterval(-120)), 12.0,
                       "판정 직전에 시작한 같은 잠수의 반환점이 이번 잠수의 HK 최대에서 빠진다")
        XCTAssertEqual(sm.hkDipMaxDepth(since: dipStart, previousDipEndedAt: nil), 12.0)
        XCTAssertEqual(sm.hkDipMaxDepth(since: dipStart, previousDipEndedAt: dipStart.addingTimeInterval(-0.3)), 4.0,
                       "앞 잠수가 끝나기 전에 시작한 구간의 최대를 이번 잠수에 돌린다")
        let early = try XCTUnwrap(HKDepthReading.resolve(HKDepthReading.Raw(
            quantityMeters: 6.0, endDate: now.addingTimeInterval(-0.4), count: 9, mostRecentMeters: 3.5,
            mostRecentEnd: now.addingTimeInterval(-0.4), maximumMeters: 14.0, source: nil,
            startDate: dipStart.addingTimeInterval(-HKDepthReading.dipAttributionLeadSeconds - 1))))
        sm.ingestHKDepth([early], via: .update)
        XCTAssertEqual(sm.hkDipMaxDepth(since: dipStart, previousDipEndedAt: now.addingTimeInterval(-120)), 12.0,
                       "창보다 앞에서 시작한 구간의 최대(14 m)를 이번 잠수에 돌린다")
    }

    // 담수: 화면·엔진의 수심(calcDepth)은 원시 HK 수심 × 1.025다. 늦은 반환점도 같은 보정으로 옮긴 뒤 견줘야 기록에 오른다 —
    // 옮기지 않으면 7.44(원시)는 7.585(보정한 화면 최대)보다 얕아 버려진다.
    func testInFreshWaterTheLateTurnIsComparedInTheEngineUnits() async {
        let r = runDip(mapping: .ratioOnly, consumeLateValues: true, waterDensity: 1.000)
        XCTAssertEqual(r.subDiveMaxDepth, 7.44 * 1.025, accuracy: 1e-9, "담수에서 늦은 반환점이 기록에 오르지 않는다")
        XCTAssertEqual(r.foldedLateValues.count, 1)
        let unconverted = runDip(mapping: .ratioOnly, consumeLateValues: true, waterDensity: 1.000, convertLateValues: false)
        XCTAssertEqual(unconverted.subDiveMaxDepth, 7.40 * 1.025, accuracy: 1e-9, "대조 불성립")
        XCTAssertTrue(unconverted.foldedLateValues.isEmpty)
    }

    func testTheFilterCorrectionIsTheEngineDepthUnit() {
        let f = DepthFilter()
        XCTAssertEqual(f.currentSurfaceOffset, 0)
        XCTAssertEqual(f.correctedDepth(fromRaw: 7.44), 7.44, accuracy: 1e-12, "해수에서 값을 바꾼다")
        f.setWaterDensity(1.000)
        XCTAssertEqual(f.correctedDepth(fromRaw: 7.44), 7.626, accuracy: 1e-9)
        XCTAssertEqual(f.correctedDepth(fromRaw: -1), 0)
    }

    func testTheEngineFoldTouchesOnlyTheMaximaAndTheTargetUsesTheLiveDepth() throws {
        let engineSrc = try source("watch Watch App/FreediveStateEngine.swift")
        let fold = try body(of: "func noteLateMaxDepth(_ depth: Double) -> Bool {", in: engineSrc)
        XCTAssertTrue(fold.hasPrefix("guard phase == .diving, depth.isFinite, depth > currentDiveMaxDepth else { return false }"),
                      "잠수 중이 아니거나 더 얕은 값도 받는다")
        for forbidden in ["depthBuffer", "appendDepthSample", "diveMarks", "targetAlarmFiredThisDive", "events", "flushInProgress",
                          "currentDepth =", "lastDiveMaxDepth"] {
            XCTAssertFalse(fold.contains(forbidden), "늦은 값 반영이 \(forbidden)을 건드린다")
        }
        let diving = try body(of: "private func tickDiving(_ input: Input, _ events: inout [Event]) {", in: engineSrc)
        XCTAssertTrue(diving.contains("if settings.enableTargetAlarm, !targetAlarmFiredThisDive, input.depth >= settings.targetDepth {"),
                      "목표 알림이 지금 수심으로 판정하지 않는다 — 늦은 최대가 상승 중에 목표 알림을 울린다")
        XCTAssertFalse(diving.contains("currentDiveMaxDepth >= settings.targetDepth"))
    }
}
