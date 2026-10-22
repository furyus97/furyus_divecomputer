//
//  DeepSourceWarningReplayTests.swift
//  watch Watch AppTests
//
//  2.2.2(160): 중국 프리다이버의 제보 — '10 m 근처에서 수심을 얻을 수 없다는 알림이 떴고 몇 초 뒤 수심이 왔으며 로그는 11.3 m까지 갔다' — 를
//  지금 규칙(깊은 수심원 경고 = CoreMotion이 멈춘 뒤 새 HK 수심이 30 s 넘게 오지 않을 때만)에 다시 돌린다.
//
//  제보에서 읽은 모양(기기 로그는 없다 — 아래 숫자는 제보의 말을 옮긴 **재구성**이다):
//    · 잠수 47–58 s, 최대 9.4–11.3 m (수심 종목 프리다이브 세션, 세션마다 알림이 한 번 가능)
//    · CM은 6.6 m에서 멈추고(0.5 m/s 하강이면 잠수 시작 13.2 s), 한계 아래 첫 HK 값은 8–11 s 뒤에 왔고 그 뒤 7–8 s 간격이었다
//    · 지워진 8 s 규칙은 HK가 주 소스가 된 지 8 s(= 5.4 m에서 시작한 10.8 s + 8 s = 18.8 s, 수심 9.4 m — '10 m 근처')에 알렸다
//
//  고정하는 것:
//    [1] 첫 HK 값이 **CM의 마지막 수심 증거** 3·8·11·20·29 s 뒤에 오든(그 뒤 7·8 s 간격), 지금 규칙은 한 잠수도 알리지 않는다 — CM 상태 매핑 전부.
//    [2] 대조: 지워진 8 s 규칙은 첫 잠수의 9–10 m에서, 첫 HK 값보다 먼저 알렸다(제보와 같은 모양). 산식은 지워진 코드의 인라인 계산이다.
//    [3] HK가 영영 오지 않으면: CM의 마지막 수심 증거 뒤 30 s에, 그 침묵이 30 s를 넘는 첫 잠수에서만 한 번 선다(세션마다 한 번).
//    [4] (리뷰 A1) 토스트 햅틱은 SENSOR LOST의 햅틱(첫 박자와 3 s 반복)의 앞뒤 3 s 안에 울리지 않는다 — 6~18 m/min 하강이 한계 대역(5.4~6.6 m)을 지나는 동안
//        CM·펌프·tick1s의 위상을 0.1 s 격자로 돌리고, 두 CM 상태 매핑 모두에서 본다. 대조: 첫 판정 시각까지 울린 햅틱만 보던 종전 규칙은 limitStates에서 9 m/min 하강이
//        거의 매번 토스트 햅틱 직후에 SENSOR LOST 3연타를 불렀다(그 구간 CM 값이 수락되지만 증거가 아니라 SENSOR LOST가 토스트보다 늦게 선다).
//  'CM의 마지막 수심 증거'는 CM 상태 매핑에 따라 다르다 — 한계 상태 보고(.pastMaxDepth, 6.0 m부터)의 값은 증거가 아니므로(cmMeasurementSuppliesDepth)
//  limitStates 매핑에서는 6.6 m가 아니라 6.0 m 직전이 마지막이고 상승에서도 6.0 m 아래에서야 돌아온다. 침묵의 시작·끝은 출시 코드의 그 순수 규칙으로 계산한다.
//  프리다이브 맥락은 실제 FreediveStateEngine의 잠수 단계로 정한다. 워크아웃은 없다고 본다(가장 엄격한 쪽).
//  펌프 재실행은 'HK 주 소스인 동안 2 s마다'라는 가정이다(기기에서 잰 값이 아니다).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class DeepSourceWarningReplayTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    // MARK: - 재구성한 세션

    struct Dip {
        let start: Int
        let maxDepth: Double
        let duration: Int
    }

    // 제보의 범위(47–58 s, 9.4–11.3 m) 안에서 세 잠수. 수면 휴식 150 s.
    static let dips = [
        Dip(start: 30, maxDepth: 9.4, duration: 47),
        Dip(start: 30 + 47 + 150, maxDepth: 10.4, duration: 53),
        Dip(start: 30 + 47 + 150 + 53 + 150, maxDepth: 11.3, duration: 58),
    ]
    static let rate = 0.5   // m/s
    static let cmLimit = 6.6

    // 잠수 시작 뒤 s초의 수심(삼각 + 바닥 평탄). 수면은 0.2 m(팔을 물에 담근 상태).
    static func depth(_ dip: Dip, secondsIntoDip s: Double) -> Double {
        let td = dip.maxDepth / rate
        if s <= 0 || s >= Double(dip.duration) { return 0.2 }
        if s < td { return s * rate }
        if s > Double(dip.duration) - td { return (Double(dip.duration) - s) * rate }
        return dip.maxDepth
    }

    static func trueDepth(at t: Double) -> (depth: Double, dip: Dip?) {
        for dip in dips where t > Double(dip.start) && t < Double(dip.start + dip.duration) {
            return (depth(dip, secondsIntoDip: t - Double(dip.start)), dip)
        }
        return (0.2, nil)
    }

    // CM이 '지금 수심'의 증거를 준 마지막 초(하강 중)와, 멈춘 뒤 처음 다시 준 초(상승 중) — 출시 코드의 순수 규칙(cmMeasurementSuppliesDepth)으로 정한다.
    // CM은 6.6 m 안에서만 값을 준다(밖은 수심 없는 .sensorDepthError).
    static func liveWindow(_ dip: Dip, mapping: ReplayCMStateMapping) -> (lastLive: Int, firstLiveAfter: Int) {
        var lastLive = dip.start
        var firstAfter = dip.start + dip.duration
        var seenStop = false
        var previous: Double?
        for second in dip.start...(dip.start + dip.duration) {
            let d = trueDepth(at: Double(second)).depth
            guard d <= cmLimit else { seenStop = true; continue }
            let live = DeepSourceWarning.cmMeasurementSuppliesDepth(state: mapping.state(forDepth: d), depth: d, previousDepth: previous,
                                                                    maximumDepth: DepthReplayModel.cmMaximumDepth)
            previous = d
            if live {
                if !seenStop { lastLive = second } else if firstAfter == dip.start + dip.duration { firstAfter = second }
            }
        }
        return (lastLive, firstAfter)
    }

    struct Warning {
        let t: Double
        let silenceSeconds: Double
        let depth: Double
    }

    struct Run {
        var warnings: [Warning] = []
        // 지워진 8 s 규칙(대조) — 선 시각과 그때의 수심, 그리고 그 잠수의 첫 HK 값이 온 시각.
        var oldRuleFiredAt: Double?
        var oldRuleDepth: Double?
        var firstHKReceiptAfterOldRuleFiring: Double?
        var maxFreedivePhaseDepth = 0.0
        var divingSeconds = 0
    }

    // 첫 HK 값의 지연을 어디서부터 재는가 — 제보의 말('CM이 6.6 m에서 멈추고 8–11 s 뒤')은 6.6 m 통과이고, 규칙의 경계는 CM의 마지막 수심 증거다.
    enum DelayOrigin { case sixPointSixCrossing, lastLiveCMDepth }

    // firstDelay: 한계 아래 첫 HK 값이 delayOrigin 뒤 몇 초에 오는가(nil = HK가 영영 안 온다). cadence: 그 뒤 간격(s).
    private func run(firstDelay: Double?, cadence: Double, mapping: ReplayCMStateMapping, lag: Double = 0.5,
                     delayOrigin: DelayOrigin = .lastLiveCMDepth) -> Run {
        var model = DepthReplayModel(diveStartedAt: 0)
        let engine = FreediveStateEngine(settings: FreediveSettings())
        engine.startSession()
        var out = Run()
        var previousShown = 0.0
        // 잠수별 HK 도착 시각(정수 초) — 첫 값은 delayOrigin 뒤 firstDelay.
        var hkReceipts = Set<Int>()
        if let firstDelay {
            for dip in Self.dips {
                let origin = delayOrigin == .lastLiveCMDepth
                    ? Double(Self.liveWindow(dip, mapping: mapping).lastLive)
                    : Double(dip.start) + Self.cmLimit / Self.rate
                let end = Double(dip.start + dip.duration)
                var t = (origin + firstDelay).rounded(.up)
                while t < end {
                    hkReceipts.insert(Int(t))
                    t += cadence
                }
            }
        }
        // 지워진 규칙의 대조 상태.
        var oldFresh = -Double.infinity
        var oldFired = false
        let end = Self.dips.last.map { $0.start + $0.duration + 20 } ?? 0

        for second in 0...end {
            let t = Double(second)
            let truth = Self.trueDepth(at: t)
            // CM: 6.6 m 안은 수심을 주고, 그 밖은 수심 없는 .sensorDepthError를 보고한다.
            if truth.depth <= Self.cmLimit {
                model.cm(depth: truth.depth, state: mapping.state(forDepth: truth.depth), at: t)
            } else {
                model.cm(depth: nil, state: .sensorDepthError, at: t)
            }
            if hkReceipts.contains(second) {
                let measured = Self.trueDepth(at: t - lag).depth
                model.hk(depth: measured, measuredAt: t - lag, at: t)
                oldFresh = t   // 지워진 규칙은 살아 있는 CM 옆의 keep-alive도 '받은 것'으로 셌다
                if out.oldRuleFiredAt != nil, out.firstHKReceiptAfterOldRuleFiring == nil { out.firstHKReceiptAfterOldRuleFiring = t }
            }
            let context = DeepSourceWarning.DiveContext(scubaDiving: false, freediveDepthDip: engine.phase == .diving)
            let before = model.deepSourceWarningFiredAt.count
            model.pumpTick(at: t, context: context)
            if model.deepSourceWarningFiredAt.count > before {
                out.warnings.append(Warning(t: t, silenceSeconds: t - model.lastLiveCMDepthAt, depth: truth.depth))
            }
            // 지워진 8 s 규칙(인라인): 수심 잠수 중, 주 소스가 된 지 8 s, 그 사이 HK 수심 0건(받은 적 없거나 일상 주기 25 s 밖), CM이 수심을 주지 않는다.
            if !oldFired, context.freediveDepthDip, let since = model.hkNeededSince, !model.cmSuppliesLiveDepth(at: t) {
                let p = t - since
                if p >= 8, !(t - oldFresh <= max(p + 2, 25)) {
                    oldFired = true
                    out.oldRuleFiredAt = t
                    out.oldRuleDepth = truth.depth
                }
            }

            let shown = model.rawDepth
            let verdict = model.verdict(at: t)
            _ = engine.tick(.init(depth: shown, velocity: shown - previousShown, now: base.addingTimeInterval(t),
                                  isSensorUnavailable: verdict.unavailable, isDepthHeld: model.isDepthHeld(at: t)))
            previousShown = shown
            if engine.phase == .diving { out.divingSeconds += 1; out.maxFreedivePhaseDepth = max(out.maxFreedivePhaseDepth, truth.depth) }
        }
        return out
    }

    // MARK: - 재구성의 전제

    func testTheReconstructionMatchesTheReport() {
        for dip in Self.dips {
            XCTAssertTrue((47...58).contains(dip.duration), "잠수 시간이 제보(47–58 s) 밖이다")
            XCTAssertTrue((9.4...11.3).contains(dip.maxDepth), "최대 수심이 제보(9.4–11.3 m) 밖이다")
            XCTAssertLessThan(dip.maxDepth / Self.rate * 2, Double(dip.duration), "하강·상승이 잠수 시간을 넘는다")
        }
        // 가장 긴 잠수만 6.6 m 아래에서 30 s를 넘긴다 — 그래서 HK가 안 올 때 이 잠수에서만 알림이 선다.
        let silences = Self.dips.map { Double($0.duration) - 2 * Self.cmLimit / Self.rate }
        XCTAssertEqual(silences.map { ($0 * 10).rounded() / 10 }, [20.6, 26.6, 31.6])
    }

    // MARK: - [1] 첫 HK 값이 CM이 멈춘 몇 초 뒤에 오든 알리지 않는다

    func testNoWarningWhenTheFirstHealthKitValueArrivesWithinThirtySeconds() {
        for delay in [3.0, 8.0, 11.0, 20.0, 29.0] {
            for cadence in [7.0, 8.0] {
                for mapping in ReplayCMStateMapping.allCases {
                    let r = run(firstDelay: delay, cadence: cadence, mapping: mapping)
                    XCTAssertTrue(r.warnings.isEmpty,
                                  "첫 값 \(delay) s · 간격 \(cadence) s · \(mapping): '새 수심 없음'이 \(r.warnings.map { "t=\($0.t) \($0.depth)m" })에 섰다")
                    XCTAssertGreaterThan(r.divingSeconds, 100, "시나리오 불성립: 엔진이 잠수 단계에 들지 않았다")
                    XCTAssertEqual(r.maxFreedivePhaseDepth, 11.3, accuracy: 0.05, "시나리오 불성립: 마지막 잠수의 최대 수심")
                }
            }
        }
    }

    // 제보의 정확한 모양: CM이 6.6 m에서 멈추고(잠수 13.2 s) 8·11 s 뒤에 첫 HK 값, 그 뒤 7·8 s 간격 — 모든 CM 상태 매핑에서 알리지 않는다.
    func testTheReportedShapeNeverWarns() {
        for delay in [8.0, 11.0] {
            for cadence in [7.0, 8.0] {
                for mapping in ReplayCMStateMapping.allCases {
                    let r = run(firstDelay: delay, cadence: cadence, mapping: mapping, delayOrigin: .sixPointSixCrossing)
                    XCTAssertTrue(r.warnings.isEmpty,
                                  "6.6 m 통과 \(delay) s 뒤 첫 값 · 간격 \(cadence) s · \(mapping): \(r.warnings.map { "t=\($0.t) \($0.depth)m" })")
                }
            }
        }
    }

    // MARK: - [2] 대조: 지워진 8 s 규칙은 첫 값보다 먼저, 9–10 m에서 알렸다

    func testTheRemovedEightSecondRuleWarnedAroundTenMetersBeforeTheFirstValue() {
        for delay in [8.0, 11.0] {
            for mapping in ReplayCMStateMapping.allCases {
                let r = run(firstDelay: delay, cadence: 7.5, mapping: mapping, delayOrigin: .sixPointSixCrossing)
                guard let firedAt = r.oldRuleFiredAt, let depth = r.oldRuleDepth else {
                    XCTFail("첫 값 \(delay) s · \(mapping): 대조 모델이 지워진 규칙처럼 알리지 않았다"); continue
                }
                let dip = Self.dips[0]
                let intoDip = firedAt - Double(dip.start)
                XCTAssertTrue((16...22).contains(intoDip), "첫 값 \(delay) s · \(mapping): 지워진 규칙이 잠수 \(intoDip) s에 알렸다 — 제보는 첫 값이 오기 몇 초 전이다")
                XCTAssertTrue((8.5...10.8).contains(depth), "첫 값 \(delay) s · \(mapping): 알린 수심 \(depth) m — 제보는 '10 m 근처'다")
                // 첫 HK 값은 그 뒤에 왔다.
                let firstHK = Double(dip.start) + Self.cmLimit / Self.rate + delay
                XCTAssertLessThan(firedAt, firstHK.rounded(.up), "첫 값 \(delay) s · \(mapping): 지워진 규칙이 첫 값 뒤에 알렸다")
                XCTAssertNotNil(r.firstHKReceiptAfterOldRuleFiring, "그 알림 뒤에 수심이 왔다")
                // 같은 입력에서 지금 규칙은 조용하다.
                XCTAssertTrue(r.warnings.isEmpty)
            }
        }
    }

    // MARK: - [3] HK가 영영 오지 않으면 침묵이 30 s를 넘는 첫 잠수에서, CM의 마지막 수심 증거 뒤 30 s에 한 번

    func testWithoutAnyHealthKitValueTheWarningStandsOnceInTheFirstDipWhoseSilenceExceedsThirtySeconds() {
        for mapping in ReplayCMStateMapping.allCases {
            let r = run(firstDelay: nil, cadence: 8, mapping: mapping)
            // 기대: 침묵(마지막 증거 ~ 다시 준 첫 초)이 30 s를 넘는 첫 잠수.
            let windows = Self.dips.map { Self.liveWindow($0, mapping: mapping) }
            guard let index = windows.firstIndex(where: { $0.firstLiveAfter - $0.lastLive > Int(DeepSourceWarning.silenceSeconds) }) else {
                XCTAssertTrue(r.warnings.isEmpty, "\(mapping): 30 s를 넘는 침묵이 없는데 알렸다 — \(r.warnings.map { "t=\($0.t)" })")
                continue
            }
            XCTAssertEqual(r.warnings.count, 1, "\(mapping): 한 번이어야 한다(세션마다 한 번) — \(r.warnings.map { "t=\($0.t)" })")
            guard let w = r.warnings.first else { continue }
            let window = windows[index]
            XCTAssertGreaterThan(w.t, Double(window.lastLive), "\(mapping): CM의 마지막 수심 증거 앞에서 알렸다")
            XCTAssertLessThan(w.t, Double(window.firstLiveAfter), "\(mapping): CM이 다시 수심을 준 뒤에 알렸다(t=\(w.t))")
            XCTAssertEqual(w.t, Double(window.lastLive) + DeepSourceWarning.silenceSeconds, accuracy: 1.0,
                           "\(mapping): CM의 마지막 수심 증거 뒤 30 s(한 틱 안)에 알리지 않았다(t=\(w.t))")
            XCTAssertGreaterThanOrEqual(w.silenceSeconds, DeepSourceWarning.silenceSeconds, "\(mapping): 침묵 \(w.silenceSeconds) s — 30 s 전에 알렸다")
            // 그때 수심은 CM의 권한 최대 수심(6.0 m) 이상이다 — 한계 아래에서 선다.
            XCTAssertGreaterThanOrEqual(w.depth, DepthReplayModel.cmMaximumDepth, "\(mapping): 한계 위에서 알렸다")
        }
        // 대조 고정: ratioOnly에서는 첫 두 잠수(침묵 22·28 s)가 조용하고 세 번째(33 s)에서만 선다 — 제보의 잠수 길이가 경계에 있다.
        //   (대칭으로 재구성한 상승은 마지막 하강 값(6.5 m)과 같은 값으로 돌아와, 한계에 고정된 반복 값 규칙이 그 한 초를 증거로 세지 않는다 — 22 = 21 + 1.)
        let ratio = Self.dips.map { Self.liveWindow($0, mapping: .ratioOnly) }
        XCTAssertEqual(ratio.map { $0.firstLiveAfter - $0.lastLive }, [22, 28, 33], "재구성한 침묵이 바뀌었다 — \(ratio)")
    }

    // MARK: - [4] 토스트 햅틱과 SENSOR LOST (리뷰 A1)

    // 한계 대역을 rate(m/s)로 내려가는 하강 한 번. CM은 cm 위상(0.1 s 단위)의 1 Hz로 6.6 m까지 값을 주고(그 밖은 .sensorDepthError 보고 또는 침묵), HK는 영영 오지 않는다(워크아웃 없음).
    // 펌프 틱(깊은 수심원 경고)과 tick1s(SENSOR LOST)는 각자의 위상을 가진 독립한 1 Hz 타이머다. 토스트 햅틱은 출시 코드의 규칙(DeepSourceWarningHaptic.decide)이 정한다.
    private func descentRun(ratePerMinute: Double, mapping: ReplayCMStateMapping, cm: Int, pump: Int, tick: Int,
                            gap: NormalLogReplayTests.CMGap = .reportsSensorError) -> ToastHapticReplay {
        let rate = ratePerMinute / 60
        // 6.6 m 도달 + 침묵 30 s + 첫 판정·다시 보기(8.5 s)와 SENSOR LOST 반복 박자가 끝날 여유.
        let horizonSeconds = Int((Self.cmLimit / rate).rounded(.up)) + 70
        var model = DepthReplayModel(diveStartedAt: 0)
        var haptic = ToastHapticReplay()
        let context = DeepSourceWarning.DiveContext(scubaDiving: true, freediveDepthDip: false)
        for tenth in 0...(horizonSeconds * 10) {
            let t = Double(tenth) / 10
            if tenth >= cm, (tenth - cm) % 10 == 0 {
                let depth = rate * t
                if depth <= Self.cmLimit {
                    model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
                } else if gap == .reportsSensorError {
                    model.cm(depth: nil, state: .sensorDepthError, at: t)
                }
            }
            if tenth >= pump, (tenth - pump) % 10 == 0 {
                let before = model.deepSourceWarningFiredAt.count
                model.pumpTick(at: t, context: context)
                if model.deepSourceWarningFiredAt.count > before { haptic.noteToast(at: t) }
            }
            if tenth >= tick, (tenth - tick) % 10 == 0 {
                haptic.tick1s(at: t, sensorLostActive: model.verdict(at: t).unavailable)
            }
            haptic.advance(to: t, model: model)
        }
        return haptic
    }

    // 종전 규칙(대조): 첫 판정(토스트 뒤 settleSeconds) 시각까지 울린 SENSOR LOST 햅틱만 보고(토스트 전 3 s부터), 곧 설 SENSOR LOST는 보지 않는다.
    private func oldRuleStacks(_ r: ToastHapticReplay) -> Bool {
        guard let toastAt = r.toastAt else { return false }
        let decisionAt = toastAt + DeepSourceWarningHaptic.settleSeconds
        let other = r.sensorLostHaptics.filter { $0 <= decisionAt + 1e-9 }.last
        if let other, other >= toastAt - DeepSourceWarningHaptic.yieldWindowSeconds - 1e-9 { return false }   // 비킨다
        return r.sensorLostHaptics.contains { abs($0 - decisionAt) <= DeepSourceWarningHaptic.yieldWindowSeconds + 1e-9 }
    }

    func testTheToastHapticNeverStacksWithSensorLostOnADescentThroughTheLimitBand() {
        var violations: [String] = []
        var runs = 0, played = 0, rechecked = 0, yielded = 0
        var oldStacked: [ReplayCMStateMapping: [Double: Int]] = [:]
        var runsPerCell: [ReplayCMStateMapping: [Double: Int]] = [:]
        let rates = [3.0, 4.5, 6.0, 9.0, 12.0, 15.0, 18.0]
        for mapping in ReplayCMStateMapping.allCases {
            for ratePerMinute in rates {
                for cm in 0..<10 {
                    for pump in 0..<10 {
                        for tick in 0..<10 {
                            let r = descentRun(ratePerMinute: ratePerMinute, mapping: mapping, cm: cm, pump: pump, tick: tick)
                            runs += 1
                            runsPerCell[mapping, default: [:]][ratePerMinute, default: 0] += 1
                            guard r.toastAt != nil, !r.sensorLostHaptics.isEmpty else {
                                let lostTag = r.sensorLostHaptics.isEmpty ? "없음" : "있음"
                                violations.append("시나리오 불성립 \(mapping) \(ratePerMinute) m/min cm=\(cm) pump=\(pump) tick=\(tick): 토스트 \(String(describing: r.toastAt)) SENSOR LOST \(lostTag)")
                                continue
                            }
                            if r.verdicts.contains(where: { if case .recheck = $0.verdict { return true } else { return false } }) { rechecked += 1 }
                            if r.hapticAt != nil { played += 1 } else { yielded += 1 }
                            if oldRuleStacks(r) { oldStacked[mapping, default: [:]][ratePerMinute, default: 0] += 1 }
                            if r.stackedWithSensorLost, let at = r.hapticAt {
                                violations.append("\(mapping) \(ratePerMinute) m/min cm=\(cm) pump=\(pump) tick=\(tick): 토스트 햅틱 t=\(at) ↔ SENSOR LOST 박자 \(r.sensorLostHaptics.filter { abs($0 - at) <= 3 })")
                            }
                            // 햅틱이 안 울렸으면 그럴 만하다: 마지막 판정이 '다른 실패 햅틱이 가까이 울렸다'였다(SENSOR LOST가 안 오는 길에서는 반드시 울린다).
                            if r.hapticAt == nil, let last = r.verdicts.last {
                                if last.verdict != .yieldToFailureHaptic { violations.append("\(mapping) \(ratePerMinute) m/min cm=\(cm) pump=\(pump) tick=\(tick): 햅틱이 이유 없이 사라졌다 — \(last.verdict)") }
                            }
                            // 하드캡: 햅틱은 토스트 뒤 maxWaitSeconds 안에 정해진다.
                            if let at = r.hapticAt, let toast = r.toastAt, at - toast > DeepSourceWarningHaptic.maxWaitSeconds + 0.11 {
                                violations.append("\(mapping) \(ratePerMinute) m/min: 햅틱이 토스트 뒤 \(at - toast) s에 울렸다")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(runs, ReplayCMStateMapping.allCases.count * rates.count * 1000)
        XCTAssertTrue(violations.isEmpty, "토스트 햅틱이 SENSOR LOST와 3 s 안에서 겹치거나 사라졌다 — \(violations.count)건, 예: \(violations.prefix(3))")
        // 격자가 세 길(바로 울림 · 미뤘다 다시 봄 · 비킴)을 모두 지난다 — 아니면 시험이 비어 있다. 느린 하강(3~4.5 m/min)은 SENSOR LOST가 멀어 바로 울린다.
        XCTAssertGreaterThan(played, 0)
        XCTAssertGreaterThan(rechecked, 0)
        XCTAssertGreaterThan(yielded, 0)
        // 대조(시나리오가 실재한다): 종전 규칙은 limitStates에서 9 m/min 하강이 거의 매번 SENSOR LOST와 겹쳤고, ratioOnly(CM 값이 전부 증거)에서는 한 번도 겹치지 않았다.
        let old9 = oldStacked[.limitStates]?[9.0] ?? 0
        XCTAssertGreaterThan(Double(old9) / Double(runsPerCell[.limitStates]?[9.0] ?? 1), 0.8,
                             "대조가 성립하지 않는다 — 종전 규칙이 limitStates 9 m/min 하강에서 \(old9)/1000만 겹쳤다")
        XCTAssertEqual(oldStacked[.ratioOnly]?.values.reduce(0, +) ?? 0, 0, "ratioOnly에서는 SENSOR LOST가 토스트보다 앞서 서므로 종전 규칙도 겹치지 않아야 한다")
    }

    // 한계 밖 CM이 아무것도 보내지 않아도(.silent) 같다 — 위상은 성기게(0.5 s) 돌린다.
    func testTheToastHapticDoesNotStackWhenCoreMotionIsSilentOutsideItsRange() {
        var violations: [String] = []
        for mapping in ReplayCMStateMapping.allCases {
            for ratePerMinute in [6.0, 9.0, 15.0] {
                for cm in stride(from: 0, to: 10, by: 5) {
                    for pump in stride(from: 0, to: 10, by: 5) {
                        for tick in stride(from: 0, to: 10, by: 5) {
                            let r = descentRun(ratePerMinute: ratePerMinute, mapping: mapping, cm: cm, pump: pump, tick: tick, gap: .silent)
                            if r.toastAt == nil || r.sensorLostHaptics.isEmpty { violations.append("시나리오 불성립 \(mapping) \(ratePerMinute)"); continue }
                            if r.stackedWithSensorLost { violations.append("\(mapping) \(ratePerMinute) m/min cm=\(cm) pump=\(pump) tick=\(tick)") }
                        }
                    }
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "\(violations.count)건 — \(violations.prefix(3))")
    }
}
