//
//  NormalLogReplayTests.swift
//  watch Watch AppTests
//
//  빌드 139로 31.1 m까지 간 실제 스쿠버 다이브(1 Hz 기록 2,599개)의 수심 시퀀스를 지금 규칙에 다시 돌린다.
//
//  그 다이브에서 수심은 이렇게 들어왔다:
//    · t 1–31 s   CoreMotion이 1 Hz로 6.38 m까지
//    · t 32–41 s  값 없음(권한 한계 밖 — CM은 6.6 m 아래에서 수심을 주지 않는다)
//    · t 42 s     HealthKit 첫 값 8.07 m(CM이 멈춘 지 11초 뒤)
//    · t 42–2142 s HealthKit 값이 정확히 20초마다 106번(t ≡ 2 mod 20). t 202 s의 값은 0.5 mm만 달라졌다
//    · t 2151 s~  CoreMotion이 6.58 m에서 다시 값을 주기 시작해 수면까지
//  기록은 화면 수심(필터 출력)의 변화점만 옮겼다 — 위치·심박 등 다른 칸은 없다.
//
//  고정하는 것:
//    [1] 지금 규칙에서는 이 다이브 내내 전체 화면 'NO DEPTH SENSOR'가 뜨지 않고 SENSOR LOST도 없다.
//        화면의 수심은 언제나 '마지막으로 수락한 측정'이다(추정·외삽 없음).
//    [2] 지워진 규칙(HK 배달 5초 + 유예 3초)은 같은 입력에서 20초 주기마다 11초 넘게 수심을 가렸다.
//    [3] SENSOR DELAY(주의)는 주기마다 다시 서지만 진동은 60초에 한 번을 넘지 않는다(실제 AlarmEngine). 측정이 늦게 와도
//        (지연 9·14 s) 일상 주기에서는 '배달 주기를 넘긴 끊김'의 진동을 한 번 더 내지 않는다 — 배달 나이는 20 s를 넘지 않는다.
//    [4] 2.2.2(160): '6 m 아래 새 수심 없음' 토스트(깊은 수심원 경고)는 이 다이브에서 한 번도 나지 않는다 — 한계 아래 첫 HK 값이 CM이 멈춘 11초 뒤에
//        왔고 그 뒤 20초 주기로 흘렀다. 지워진 8 s 규칙은 CM이 6.38 m에서 멈춘 직후(HK 주 소스 8 s 뒤, 첫 HK 값 11 s 전)에 알렸다 — 대조로 남긴다.
//        HK가 영영 안 오는 같은 다이브에서는 SENSOR LOST와 같은 때(몇 초 안)에 한 번 서고, 그 토스트 햅틱은 SENSOR LOST 햅틱의 앞뒤 3 s 안에 울리지 않는다(2.2.2 리뷰 A1).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class NormalLogReplayTests: XCTestCase {

    // MARK: - 실제 기록 (변화점)

    // t = 1…31 s의 CoreMotion 수심(m).
    static let cmDescent: [Double] = [
        1.82, 2.04, 2.18, 2.48, 2.72, 2.93, 3.20, 3.42, 3.68, 3.85, 3.92, 4.07, 4.22, 4.35,
        4.35, 4.45, 4.65, 4.77, 4.84, 5.02, 5.11, 5.30, 5.45, 5.52, 5.48, 5.50, 5.71, 5.97,
        6.18, 6.36, 6.38,
    ]

    // HealthKit 값이 도착한 시각(s)과 그 값(m) — 106개, 간격은 전부 20초.
    static let hkDeliveries: [(t: Int, depth: Double)] = [
        (42, 8.07), (62, 9.96), (82, 13.50), (102, 16.14), (122, 17.87), (142, 20.75), (162, 21.95),
        (182, 23.13), (202, 23.13), (222, 21.48), (242, 22.64), (262, 23.06), (282, 23.77), (302, 24.16),
        (322, 25.12), (342, 25.38), (362, 25.07), (382, 25.29), (402, 27.49), (422, 28.87), (442, 28.72),
        (462, 28.56), (482, 28.70), (502, 29.39), (522, 30.54), (542, 30.00), (562, 27.53), (582, 27.66),
        (602, 29.90), (622, 30.23), (642, 30.52), (662, 31.08), (682, 30.88), (702, 29.48), (722, 27.78),
        (742, 26.56), (762, 25.80), (782, 25.99), (802, 24.88), (822, 24.11), (842, 25.16), (862, 25.52),
        (882, 24.69), (902, 24.66), (922, 24.22), (942, 23.29), (962, 22.33), (982, 21.59), (1002, 20.12),
        (1022, 19.03), (1042, 19.13), (1062, 20.25), (1082, 20.98), (1102, 19.77), (1122, 20.17), (1142, 20.69),
        (1162, 19.75), (1182, 19.37), (1202, 20.09), (1222, 19.42), (1242, 18.39), (1262, 17.66), (1282, 17.36),
        (1302, 17.31), (1322, 16.82), (1342, 16.70), (1362, 17.09), (1382, 17.24), (1402, 16.12), (1422, 15.23),
        (1442, 14.55), (1462, 14.71), (1482, 14.90), (1502, 14.86), (1522, 15.00), (1542, 14.51), (1562, 14.60),
        (1582, 14.44), (1602, 14.57), (1622, 14.31), (1642, 14.07), (1662, 13.82), (1682, 13.50), (1702, 13.05),
        (1722, 13.08), (1742, 13.09), (1762, 13.44), (1782, 12.63), (1802, 12.45), (1822, 11.65), (1842, 10.87),
        (1862, 10.59), (1882, 11.32), (1902, 11.42), (1922, 11.77), (1942, 11.88), (1962, 11.93), (1982, 12.17),
        (2002, 11.81), (2022, 10.49), (2042, 9.13), (2062, 8.10), (2082, 7.82), (2102, 7.88), (2122, 7.17),
        (2142, 6.73),
    ]

    // t = 2151…2540 s의 CoreMotion 수심(m) — 상승·안전정지·출수.
    static let cmAscentStart = 2151
    static let cmAscent: [Double] = [
        6.58, 6.33, 6.28, 6.18, 5.99, 5.94, 5.93, 5.82, 5.77, 5.75, 5.70, 5.68, 5.65, 5.67, 5.57, 5.44,
        5.35, 5.40, 5.43, 5.48, 5.49, 5.46, 5.47, 5.47, 5.47, 5.47, 5.49, 5.49, 5.46, 5.48, 5.48, 5.44,
        5.44, 5.46, 5.44, 5.45, 5.49, 5.49, 5.45, 5.48, 5.39, 5.38, 5.36, 5.35, 5.25, 5.22, 5.17, 5.14,
        5.09, 5.04, 5.04, 5.01, 5.01, 5.08, 5.13, 5.19, 5.22, 5.26, 5.29, 5.37, 5.38, 5.37, 5.35, 5.36,
        5.41, 5.42, 5.49, 5.50, 5.49, 5.49, 5.49, 5.53, 5.50, 5.47, 5.50, 5.52, 5.53, 5.52, 5.51, 5.50,
        5.50, 5.48, 5.45, 5.44, 5.42, 5.45, 5.51, 5.48, 5.50, 5.48, 5.48, 5.50, 5.51, 5.52, 5.52, 5.52,
        5.57, 5.58, 5.59, 5.55, 5.55, 5.58, 5.56, 5.57, 5.57, 5.51, 5.46, 5.41, 5.31, 5.26, 5.25, 5.24,
        5.18, 5.16, 5.14, 5.11, 5.15, 5.19, 5.20, 5.18, 5.11, 5.03, 4.99, 4.92, 4.88, 4.88, 4.90, 4.93,
        4.98, 5.06, 5.12, 5.12, 5.09, 5.16, 5.19, 5.26, 5.34, 5.45, 5.65, 5.73, 5.79, 5.81, 5.80, 5.79,
        5.86, 5.86, 5.86, 5.77, 5.66, 5.55, 5.39, 5.30, 5.17, 5.04, 4.97, 4.94, 4.92, 4.95, 5.00, 5.02,
        5.07, 5.12, 5.16, 5.16, 5.16, 5.16, 5.21, 5.26, 5.31, 5.37, 5.36, 5.32, 5.32, 5.32, 5.29, 5.22,
        5.15, 5.09, 5.05, 4.96, 4.91, 4.83, 4.70, 4.69, 4.67, 4.70, 4.74, 4.74, 4.74, 4.82, 4.86, 4.87,
        4.91, 4.97, 5.05, 5.14, 5.21, 5.26, 5.27, 5.22, 5.19, 5.19, 5.19, 5.20, 5.25, 5.32, 5.37, 5.45,
        5.52, 5.57, 5.60, 5.62, 5.65, 5.73, 5.83, 5.85, 5.84, 5.86, 5.91, 5.90, 5.84, 5.74, 5.66, 5.60,
        5.51, 5.44, 5.33, 5.14, 5.02, 4.98, 4.96, 4.93, 4.87, 4.88, 4.85, 4.80, 4.76, 4.78, 4.75, 4.73,
        4.74, 4.87, 4.86, 4.81, 4.76, 4.75, 4.75, 4.73, 4.70, 4.70, 4.71, 4.82, 4.85, 4.91, 4.99, 5.08,
        5.16, 5.24, 5.30, 5.36, 5.45, 5.48, 5.48, 5.46, 5.41, 5.36, 5.32, 5.32, 5.36, 5.41, 5.44, 5.47,
        5.51, 5.56, 5.60, 5.63, 5.64, 5.62, 5.53, 5.39, 5.20, 5.01, 4.89, 4.80, 4.75, 4.73, 4.73, 4.75,
        4.75, 4.75, 4.74, 4.77, 4.78, 4.78, 4.79, 4.81, 4.86, 4.90, 4.92, 4.92, 4.97, 5.05, 5.09, 5.08,
        5.05, 5.02, 5.01, 4.99, 4.99, 5.02, 5.06, 5.10, 5.14, 5.16, 5.19, 5.23, 5.25, 5.24, 5.23, 5.22,
        5.23, 5.23, 5.24, 5.22, 5.18, 5.17, 5.17, 5.14, 5.12, 5.11, 5.10, 5.13, 5.14, 5.10, 5.15, 5.20,
        5.24, 5.27, 5.29, 5.34, 5.36, 5.35, 5.36, 5.39, 5.36, 5.26, 5.11, 4.93, 4.80, 4.71, 4.66, 4.62,
        4.61, 4.60, 4.58, 4.48, 4.43, 4.33, 4.24, 4.18, 4.11, 3.96, 3.85, 3.75, 3.62, 3.46, 3.30, 3.13,
        2.95, 2.71, 2.48, 2.29, 2.18, 2.06, 1.91, 1.77, 1.59, 1.49, 1.42, 1.31, 1.20, 1.08, 0.94, 0.81,
        0.74, 0.64, 0.48, 0.29, 0.13, 0.01,
    ]

    static let diveEnd = 2599

    // MARK: - 재생

    enum CMGap: CaseIterable {
        // 한계 밖에서 CM이 수심 없는 .sensorDepthError를 매초 보고한다(헤더가 말하는 동작).
        case reportsSensorError
        // 한계 밖에서 CM이 아무것도 보내지 않는다.
        case silent
    }

    struct Outcome {
        var overlayTenths = 0
        var unavailableTenths = 0
        var staleTenths = 0
        var maxClockAge = 0.0
        var maxShownDepth = 0.0
        var shownDepthMismatches: [String] = []
        // 초 단위 센서 상태(1 Hz 틱이 읽는 값) — AlarmEngine 재생용.
        var statusPerSecond: [(t: Int, depth: Double, isUnavailable: Bool, isStale: Bool, deliveryAge: Double)] = []
        // 깊은 수심원 경고(2.2.2)가 선 시각(s)과, HK가 주 소스가 된 첫 시각, SENSOR LOST 입력이 처음 참이 된 시각.
        var deepSourceWarnings: [Double] = []
        var firstHKPrimaryAt: Double?
        var firstUnavailableAt: Double?
        // 토스트 햅틱(리뷰 A1) — 출시 코드의 규칙(DeepSourceWarningHaptic.decide)을 이 재생의 시각으로 돌린 결과와 SENSOR LOST의 햅틱 시각들.
        var toastHaptic = ToastHapticReplay()
    }

    // 0.1초 간격으로 판정을 읽는다(전체 화면 게시가 10 Hz 보간 틱에서 갱신된다).
    // 정수 초의 판정은 그 초의 측정이 들어오기 **전**에 읽는다 — 가장 낡은 순간을 본다.
    // `observeFrom` 이전의 판정은 세지 않는다(정상 상태만 볼 때).
    private func replay(hkLag: Double, mapping: ReplayCMStateMapping, gap: CMGap, observeFrom: Double = 0,
                        deliverHK: Bool = true, until: Int = NormalLogReplayTests.diveEnd) -> Outcome {
        var model = DepthReplayModel(diveStartedAt: 0)
        var out = Outcome()
        let hkByTime = Dictionary(uniqueKeysWithValues: Self.hkDeliveries.map { ($0.t, $0.depth) })
        let ascentEnd = Self.cmAscentStart + Self.cmAscent.count - 1

        for tenth in 0...(until * 10) {
            let t = Double(tenth) / 10
            let verdict = model.verdict(at: t)
            if verdict.unavailable, out.firstUnavailableAt == nil { out.firstUnavailableAt = t }
            // 정수 초는 tick1s가 SENSOR LOST를 읽는 시각이다(첫 박자 + 3 s 반복). 기한이 된 토스트 햅틱 판정은 그 뒤에 한다.
            if tenth % 10 == 0 { out.toastHaptic.tick1s(at: t, sensorLostActive: verdict.unavailable) }
            out.toastHaptic.advance(to: t, model: model)
            if t >= observeFrom {
                if verdict.overlay { out.overlayTenths += 1 }
                if verdict.unavailable { out.unavailableTenths += 1 }
                if model.isStale(at: t) { out.staleTenths += 1 }
                out.maxClockAge = max(out.maxClockAge, model.clockAge(at: t))
            }

            guard tenth % 10 == 0 else { continue }
            let second = tenth / 10
            out.statusPerSecond.append((second, model.rawDepth, verdict.unavailable, model.isStale(at: t), model.deliveryAge(at: t)))

            if (1...Self.cmDescent.count).contains(second) {
                let depth = Self.cmDescent[second - 1]
                model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
                if model.rawDepth != depth { out.shownDepthMismatches.append("CM 하강 t=\(second): \(model.rawDepth) ≠ \(depth)") }
            } else if second > Self.cmDescent.count, second < Self.cmAscentStart {
                if gap == .reportsSensorError { model.cm(depth: nil, state: .sensorDepthError, at: t) }
            } else if (Self.cmAscentStart...ascentEnd).contains(second) {
                let depth = Self.cmAscent[second - Self.cmAscentStart]
                model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
                if model.rawDepth != depth { out.shownDepthMismatches.append("CM 상승 t=\(second): \(model.rawDepth) ≠ \(depth)") }
            } else if second > ascentEnd {
                model.cm(depth: nil, state: .notSubmerged, at: t)
            }
            if deliverHK, let depth = hkByTime[second] {
                model.hk(depth: depth, measuredAt: t - hkLag, at: t)
                if model.rawDepth != depth { out.shownDepthMismatches.append("HK t=\(second): \(model.rawDepth) ≠ \(depth)") }
            }
            out.maxShownDepth = max(out.maxShownDepth, model.rawDepth)
            // 펌프 틱(1 Hz) — 깊은 수심원 경고. 다이브 내내 스쿠버 다이빙 중이고 워크아웃은 없다고 본다(가장 엄격한 쪽 — 워크아웃이 돌면 알리지 않는다).
            let warningsBefore = model.deepSourceWarningFiredAt.count
            model.pumpTick(at: t, context: DeepSourceWarning.DiveContext(scubaDiving: true, freediveDepthDip: false))
            if model.deepSourceWarningFiredAt.count > warningsBefore { out.toastHaptic.noteToast(at: t) }
            if out.firstHKPrimaryAt == nil, let primarySince = model.hkNeededSince { out.firstHKPrimaryAt = primarySince }
        }
        out.deepSourceWarnings = model.deepSourceWarningFiredAt
        return out
    }

    // MARK: - 기록 자체의 모양

    func testTheFixtureIsTheLoggedSequence() async {
        XCTAssertEqual(Self.cmDescent.count, 31)
        XCTAssertEqual(Self.cmDescent.last, 6.38, "CM이 마지막으로 준 값")
        XCTAssertEqual(Self.hkDeliveries.count, 106)
        XCTAssertEqual(Self.hkDeliveries.first?.t, 42, "HK 첫 값은 CM이 멈춘 지 11초 뒤다")
        XCTAssertEqual(Self.hkDeliveries.first?.depth, 8.07)
        for (a, b) in zip(Self.hkDeliveries, Self.hkDeliveries.dropFirst()) {
            XCTAssertEqual(b.t - a.t, 20, "HK 값은 20초마다 들어왔다(t=\(a.t))")
        }
        XCTAssertEqual(Self.hkDeliveries.map(\.depth).max(), 31.08)
        XCTAssertEqual(Self.hkDeliveries.last?.t, 2142)
        XCTAssertEqual(Self.cmAscent.first, 6.58, "상승 중 CM이 다시 값을 주기 시작한 수심 — 6.6 m 이내")
        XCTAssertEqual(Self.cmAscentStart + Self.cmAscent.count - 1, 2540)
    }

    // MARK: - [1] 지금 규칙: 가리지 않는다

    // 측정 나이 0·2·5초(재실행 시점의 샘플은 거의 지금 값이다) × CM 상태 매핑 × 한계 밖 CM의 두 모습.
    func testTheDepthIsNeverHiddenAndSensorLostNeverFires() async {
        for lag in [0.0, 2.0, 5.0] {
            for mapping in ReplayCMStateMapping.allCases {
                for gap in CMGap.allCases {
                    let r = replay(hkLag: lag, mapping: mapping, gap: gap)
                    let label = "lag=\(lag) \(mapping) \(gap)"
                    XCTAssertEqual(r.overlayTenths, 0, "\(label): 전체 화면 'NO DEPTH SENSOR'가 \(Double(r.overlayTenths) / 10) s 떴다")
                    XCTAssertEqual(r.unavailableTenths, 0, "\(label): SENSOR LOST 입력이 \(Double(r.unavailableTenths) / 10) s 참이었다")
                    XCTAssertTrue(r.shownDepthMismatches.isEmpty,
                                  "\(label): 화면 수심이 마지막 수락 측정이 아니다 — \(r.shownDepthMismatches.prefix(3))")
                    XCTAssertEqual(r.maxShownDepth, 31.08, "\(label): 최대 수심")
                    XCTAssertLessThanOrEqual(r.maxClockAge, 20.0 + 1e-9, "\(label): 가장 낡은 순간은 다음 배달 직전의 20초다")
                    XCTAssertGreaterThan(r.staleTenths, 0, "\(label): 20초 주기에서는 낡음(SENSOR DELAY 입력)이 정직하게 보여야 한다")
                }
            }
        }
    }

    // 실제 AlarmEngine에 같은 다이브를 1 Hz로 넣는다 — SENSOR LOST(critical)는 한 번도 서지 않는다.
    func testTheRealAlarmEngineNeverRaisesSensorLost() async {
        let r = replay(hkLag: 0, mapping: .limitStates, gap: .reportsSensorError)
        let run = runAlarmEngine(over: r)
        XCTAssertEqual(run.lostActiveSeconds, 0, "SENSOR LOST가 \(run.lostActiveSeconds) s 활성이었다")
        XCTAssertEqual(run.lostHaptics, 0)
    }

    // 배달이 늦게 측정된 값이어도(나이 14초까지) 가리지 않고 SENSOR LOST도 없다. 나이가 하드 캡(20초)에 가까우면
    // 주기 끝에서 SENSOR LOST 입력이 참이 되지만(시계가 30초를 넘는다) 전체 화면은 여전히 뜨지 않는다.
    func testLateMeasurementsNeverBringTheOverlay() async {
        XCTAssertEqual(replay(hkLag: 14, mapping: .limitStates, gap: .reportsSensorError).overlayTenths, 0)
        // 첫 HK 값(t=42)은 측정 시각이 마지막 CM 샘플(t=31)보다 과거라 '더 새롭지 않아' 수락되지 않는다 —
        // 그 한 번을 지난 뒤(t ≥ 100)의 정상 상태를 본다.
        let late = replay(hkLag: 14, mapping: .limitStates, gap: .reportsSensorError, observeFrom: 100)
        XCTAssertEqual(late.unavailableTenths, 0, "측정 나이 14 s: 시계는 9 s 되감겨 29 s까지 간다 — 30 s를 넘지 않는다")
        XCTAssertEqual(late.maxClockAge, 29.0, accuracy: 0.11)

        let veryLate = replay(hkLag: 19, mapping: .limitStates, gap: .reportsSensorError)
        XCTAssertEqual(veryLate.overlayTenths, 0, "20초 묵은 측정이 20초마다 와도 60 s에는 닿지 않는다 — 숫자는 계속 보인다")
        XCTAssertGreaterThan(veryLate.unavailableTenths, 0, "측정이 19 s 묵었으면 주기 끝에서 SENSOR LOST가 정직하게 선다")
    }

    // MARK: - [2] 지워진 규칙은 같은 입력을 가렸다

    func testTheRemovedHandoffRuleHidTheDepthMostOfEveryCycle() async {
        var legacy = LegacyHandoffModel(diveStartedAt: 0)
        let hkByTime = Dictionary(uniqueKeysWithValues: Self.hkDeliveries.map { ($0.t, $0.depth) })
        var unavailableTenthsByCycle: [Int: Int] = [:]
        for tenth in 0...(2142 * 10) {
            let t = Double(tenth) / 10
            legacy.refresh(at: t)
            if tenth % 10 == 0 {
                let second = tenth / 10
                if (1...Self.cmDescent.count).contains(second) {
                    let depth = Self.cmDescent[second - 1]
                    legacy.cm(depth: depth, state: ReplayCMStateMapping.limitStates.state(forDepth: depth), at: t)
                } else if second > Self.cmDescent.count {
                    legacy.cm(depth: nil, state: .sensorDepthError, at: t)
                }
                if let depth = hkByTime[second] { legacy.hk(depth: depth, measuredAt: t, at: t) }
            }
            // 주기 번호: 첫 배달(t=42) 이후의 20초 구간.
            if t >= 42, t < 2142, legacy.isUnavailable(at: t) {
                unavailableTenthsByCycle[Int((t - 42) / 20), default: 0] += 1
            }
        }
        XCTAssertEqual(unavailableTenthsByCycle.count, 105, "105개 주기 전부에서 수심이 가려졌어야 한다")
        for (cycle, tenths) in unavailableTenthsByCycle.sorted(by: { $0.key < $1.key }) {
            XCTAssertGreaterThanOrEqual(Double(tenths) / 10, 11.0,
                                        "주기 \(cycle): 지워진 규칙이 \(Double(tenths) / 10) s만 가렸다 — 대조 모델이 지워진 규칙과 다르다")
        }
        let total = Double(unavailableTenthsByCycle.values.reduce(0, +)) / 10
        XCTAssertGreaterThan(total / 2100, 0.55, "6 m 아래 35분 가운데 절반 넘게 수심이 가려졌다(\(total) s)")
    }

    // MARK: - [3] SENSOR DELAY 햅틱 (실제 AlarmEngine)

    private struct AlarmRun {
        var delayHapticTimes: [Int] = []
        var delayHapticDeliveryAges: [Double] = []
        var delayActivations = 0
        var delayActiveSeconds = 0
        var lostActiveSeconds = 0
        var lostHaptics = 0
    }

    // 가짜 시계를 초마다 1초씩 올리며 실제 AlarmEngine을 돌린다(쿨다운·햅틱 최소 간격이 같은 시계를 본다).
    private func runAlarmEngine(over r: Outcome) -> AlarmRun {
        let engine = AlarmEngine()
        engine.reset()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now = start
        engine.clock = { now }
        var run = AlarmRun()
        var delayWasActive = false
        for status in r.statusPerSecond where status.t >= 1 {
            now = start.addingTimeInterval(Double(status.t))
            var input = AlarmInput()
            input.depth = status.depth
            input.calcDepth = status.depth
            input.bypassSnapDepth = status.depth
            input.isDiving = true
            input.phase = .diving
            input.diveSeconds = status.t
            input.maxDepthReached = status.depth
            input.depthDeliveryAge = status.deliveryAge
            input.sensorStatus = DiveTickPlanner.sensorStatus(
                isDiving: true, isUsingRealSensors: true,
                isUnavailable: status.isUnavailable, isStale: status.isStale, isSurfacing: false)
            engine.tick(input)
            let delayActive = engine.activeAlarms.contains { $0.type == .sensor && $0.level == .caution }
            if delayActive { run.delayActiveSeconds += 1 }
            if delayActive && !delayWasActive { run.delayActivations += 1 }
            delayWasActive = delayActive
            if engine.activeAlarms.contains(where: { $0.type == .sensor && $0.level == .critical }) { run.lostActiveSeconds += 1 }
            for haptic in engine.hapticQueue where haptic.alarmType == .sensor {
                if haptic.level == .caution {
                    run.delayHapticTimes.append(status.t)
                    run.delayHapticDeliveryAges.append(status.deliveryAge)
                } else {
                    run.lostHaptics += 1
                }
            }
        }
        return run
    }

    // 20초 배달이면 SENSOR DELAY 주의는 주기마다 풀렸다 다시 선다(칩은 그대로 뜬다). 진동은 60초에 한 번까지만.
    func testSensorDelayChipReturnsEveryCycleButItsHapticIsRateLimited() async {
        let r = replay(hkLag: 0, mapping: .limitStates, gap: .reportsSensorError)
        let run = runAlarmEngine(over: r)
        XCTAssertGreaterThanOrEqual(run.delayActivations, 100,
                                    "주의가 주기마다 다시 서지 않는다(\(run.delayActivations)회) — 칩으로 지연을 알리는 축이 사라졌다")
        XCTAssertGreaterThan(run.delayActiveSeconds, 600, "주의 칩이 떠 있던 시간이 너무 짧다")
        XCTAssertFalse(run.delayHapticTimes.isEmpty, "SENSOR DELAY 진동이 한 번도 없다 — 최초 알림까지 지웠다")
        for (a, b) in zip(run.delayHapticTimes, run.delayHapticTimes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(Double(b - a), AlarmEngine.sensorDelayHapticMinInterval,
                                        "SENSOR DELAY 진동이 \(b - a) s 만에 다시 울렸다(t=\(a) → \(b))")
        }
        // 6 m 아래 2,100초 — 60초에 한 번이면 36번 안쪽이다. 제한이 없으면 주기마다(105번) 울린다.
        XCTAssertLessThanOrEqual(run.delayHapticTimes.count, 36,
                                 "SENSOR DELAY 진동이 \(run.delayHapticTimes.count)번 — 20초 주기마다 울리고 있다")
    }

    // 측정이 늦게 와도(지연 0–14 s) 일상 20 s 주기에서는 '배달 주기를 넘긴 끊김'의 진동을 한 번 더 내지 않는다 — 배달은 20 s마다 온다.
    // 통합 시계는 지연 9·14 s에서 주기 끝에 24·29 s까지 가므로, 그것으로 재면 주기마다 진동한다(SensorDelayEscalationTests의 대조).
    // 정상 상태(t 100–2142 s)만 본다 — 첫 HK 값 전후의 전환은 일상 주기가 아니다.
    func testLateDeliveriesNeverAddAnEscalationHapticToTheRoutineCycle() async {
        for lag in [0.0, 2.0, 5.0, 9.0, 14.0] {
            let r = replay(hkLag: lag, mapping: .limitStates, gap: .reportsSensorError)
            let run = runAlarmEngine(over: r)
            let routine = zip(run.delayHapticTimes, run.delayHapticDeliveryAges).filter { (100...2142).contains($0.0) }
            XCTAssertTrue(routine.allSatisfy { $0.1 <= AlarmEngine.sensorDelayEpisodeEscalationAge },
                          "지연 \(lag) s: 일상 주기에서 한 번 더 내는 진동이 났다 — t \(routine.filter { $0.1 > AlarmEngine.sensorDelayEpisodeEscalationAge }.map(\.0))")
            for (a, b) in zip(routine, routine.dropFirst()) {
                XCTAssertGreaterThanOrEqual(Double(b.0 - a.0), AlarmEngine.sensorDelayHapticMinInterval,
                                            "지연 \(lag) s: SENSOR DELAY 진동이 \(b.0 - a.0) s 만에 다시 울렸다(t=\(a.0) → \(b.0))")
            }
            XCTAssertLessThanOrEqual(routine.count, 36, "지연 \(lag) s: SENSOR DELAY 진동이 \(routine.count)번")
        }
    }

    // MARK: - [4] 깊은 수심원 경고 — '6 m 아래 새 수심 없음' (2.2.2 / 160)

    // 실제 다이브: CM이 6.38 m에서 멈추고 첫 HK 값은 11초 뒤, 그 뒤 20초마다. 어떤 지연·CM 상태 매핑·한계 밖 CM의 모습에서도 알리지 않는다
    // (워크아웃 없음 가정 — 가장 엄격한 쪽). HK가 CM이 멈춘 뒤에 흘렀으므로 SENSOR DELAY·SENSOR LOST가 맡는 일이다.
    func testTheRealDiveNeverRaisesTheNoNewDepthWarning() async {
        for lag in [0.0, 2.0, 5.0, 14.0, 19.0] {
            for mapping in ReplayCMStateMapping.allCases {
                for gap in CMGap.allCases {
                    let r = replay(hkLag: lag, mapping: mapping, gap: gap)
                    XCTAssertTrue(r.deepSourceWarnings.isEmpty,
                                  "lag=\(lag) \(mapping) \(gap): 흐르는 HK 위에서 '새 수심 없음'이 \(r.deepSourceWarnings)에 섰다")
                    XCTAssertNotNil(r.firstHKPrimaryAt, "lag=\(lag) \(mapping) \(gap): 시나리오 불성립 — HK가 주 소스가 된 적이 없다")
                }
            }
        }
    }

    // 대조: 지워진 8 s 규칙(HK 주 소스가 된 지 8 s, 그 사이 HK 수심 0건 — 살아 있는 CM 옆의 keep-alive도 '받은 것')은 같은 입력에서 첫 HK 값(t=42)보다 먼저,
    // CM이 6.38 m에서 멈춘 직후에 알렸다 — 중국 프리다이버가 본 거짓 알림과 같은 모양이다. 규칙 산식은 지워진 코드의 것을 그대로 옮긴 인라인 계산이다.
    func testTheRemovedEightSecondRuleWouldHaveWarnedBeforeTheFirstHealthKitValue() async {
        for mapping in ReplayCMStateMapping.allCases {
            let r = replay(hkLag: 0, mapping: mapping, gap: .reportsSensorError, until: 60)
            guard let primary = r.firstHKPrimaryAt else { XCTFail("\(mapping): HK가 주 소스가 된 적이 없다"); continue }
            let oldMinPrimarySeconds = 8.0, oldRoutineCadenceBound = 25.0, slack = 2.0
            // 첫 HK 값(t=42) 전에는 받은 HK가 없다(아주 큰 값). 지워진 규칙은 primary ≥ 8이면서 '받은 것'이 아닐 때 알렸다.
            var oldFiredAt: Double?
            for t in stride(from: 0.0, through: 41.0, by: 1.0) where t >= primary {
                let p = t - primary
                if p >= oldMinPrimarySeconds, !(Double.infinity <= max(p + slack, oldRoutineCadenceBound)) { oldFiredAt = t; break }
            }
            XCTAssertEqual(oldFiredAt ?? -1, primary + oldMinPrimarySeconds, accuracy: 0.001, "\(mapping): 대조 모델이 지워진 규칙과 다르다")
            XCTAssertLessThan(oldFiredAt ?? .infinity, 42, "\(mapping): 지워진 규칙이 첫 HK 값(t=42)보다 먼저 서지 않았다")
            XCTAssertGreaterThanOrEqual(oldFiredAt ?? 0, 28, "\(mapping): 대조가 CM이 멈추기(t=31 안팎) 전에 선다")
            XCTAssertTrue(replay(hkLag: 0, mapping: mapping, gap: .reportsSensorError).deepSourceWarnings.isEmpty)
        }
    }

    // HK가 영영 오지 않는 같은 다이브(HK 쿼리가 죽었거나 워크아웃·펌프 모두 실패): CM이 멈춘 뒤 30 s에 한 번 서고, SENSOR LOST와 몇 초 안에 같이 선다 —
    // 햅틱이 겹치지 않게 비키는 이유(DeepSourceWarningHaptic). 통합 시계는 마지막 수락 측정(t=31)에서 30 s를 넘길 때 SENSOR LOST를 세운다.
    func testWithoutAnyHealthKitDepthTheWarningStandsOnceAndWithinAFewSecondsOfSensorLost() async {
        for mapping in ReplayCMStateMapping.allCases {
            for gap in CMGap.allCases {
                let r = replay(hkLag: 0, mapping: mapping, gap: gap, deliverHK: false, until: 120)
                XCTAssertEqual(r.deepSourceWarnings.count, 1, "\(mapping) \(gap): 한 번이어야 한다 — \(r.deepSourceWarnings)")
                let warned = r.deepSourceWarnings.first ?? -1
                let lost = r.firstUnavailableAt ?? -1
                XCTAssertGreaterThanOrEqual(warned, 31 - 4 + DeepSourceWarning.silenceSeconds, "\(mapping) \(gap): CM이 멈춘 뒤 30 s 전에 알렸다(t=\(warned))")
                XCTAssertLessThanOrEqual(warned, 31 + DeepSourceWarning.silenceSeconds + 1, "\(mapping) \(gap): 30 s 뒤 한 틱 안에 알리지 않았다(t=\(warned))")
                XCTAssertGreaterThan(lost, 0, "\(mapping) \(gap): 시나리오 불성립 — SENSOR LOST가 서지 않았다")
                // 리뷰 A1: 둘이 '몇 초 안'에 선다는 느슨한 창(4 s) 대신 햅틱 성질을 고정한다 — 토스트 햅틱은 SENSOR LOST 햅틱(첫 박자와 3 s 반복)의 앞뒤 3 s 안에 울리지 않고,
                //   안 울렸다면 다른 실패 햅틱이 방금 울렸기 때문이다. (limitStates에서는 SENSOR LOST가 토스트보다 3 s 늦게 선다 — 한계 상태 보고의 값은 수락되지만 증거가 아니다.)
                XCTAssertFalse(r.toastHaptic.sensorLostHaptics.isEmpty, "\(mapping) \(gap): SENSOR LOST 햅틱이 없다")
                XCTAssertFalse(r.toastHaptic.stackedWithSensorLost,
                               "\(mapping) \(gap): 토스트 햅틱(t=\(String(describing: r.toastHaptic.hapticAt)))이 SENSOR LOST 햅틱 \(r.toastHaptic.sensorLostHaptics.prefix(3))과 3 s 안에서 겹친다")
                if r.toastHaptic.hapticAt == nil {
                    XCTAssertEqual(r.toastHaptic.verdicts.last?.verdict, .yieldToFailureHaptic, "\(mapping) \(gap): 토스트 햅틱이 이유 없이 사라졌다 — \(r.toastHaptic.verdicts)")
                }
            }
        }
    }
}
