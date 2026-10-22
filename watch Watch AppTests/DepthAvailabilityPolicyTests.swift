//
//  DepthAvailabilityPolicyTests.swift
//  watch Watch AppTests
//
//  수심 가용성 판정(DepthAvailabilityPolicy)의 표.
//
//  규칙: 기준은 '마지막으로 수락한 측정의 나이' 하나다.
//    · CoreMotion이 수심을 주는 구간 — 15초 침묵이면 SENSOR LOST와 전체 화면이 함께 뜬다
//      (오너 수영장 게이트: 물속에서 센서를 가리면 15초 안에 전체 화면).
//    · HealthKit만 수심을 주는 구간 — 30초에 SENSOR LOST, 60초에 전체 화면. 그 전에는 숫자를 가리지 않는다.
//    · 이번 다이브에 수심을 한 번도 못 받았으면 15초(보여 줄 측정이 없다).
//  HK 주 구간은 CM의 한계 접근·초과 보고나 한계 대역 이상의 마지막 수락 수심으로만 정한다(마지막 수락이 HK라는 것만으로는 아니다).
//  한계 대역의 수심은 CM이고, CM보다 한 주기 넘게 낡지 않은 측정 5초 안의 HK가 더 깊을 때만 HK다.
//  HK 샘플의 신선도 시각은 '늦은 만큼만' 되감는다.
//

import XCTest
@testable import watch_Watch_App

final class DepthAvailabilityPolicyTests: XCTestCase {

    private typealias P = DepthAvailabilityPolicy

    // MARK: - 임계

    func testThresholdsAreTheAgreedValues() {
        XCTAssertEqual(P.cmPrimaryUnavailableAfter, 15)
        XCTAssertEqual(P.cmPrimaryOverlayAfter, 15)
        XCTAssertEqual(P.hkPrimaryUnavailableAfter, 30)
        XCTAssertEqual(P.hkPrimaryOverlayAfter, 60)
        XCTAssertEqual(P.neverReceivedAfter, 15)
        XCTAssertEqual(P.bandHKMaxMeasuredAge, 5)
        XCTAssertEqual(P.defaultCMMaximumDepth, 6.0)
        XCTAssertEqual(DepthSourceArbitration.nearAuthorizedLimitRatio, 0.90)
        // SENSOR DELAY(isStale)의 임계 — HK 주 구간에서 SENSOR LOST(30 s) 전까지 멈춘 수심을 알리는 유일한 신호다.
        XCTAssertEqual(P.staleAfter, 5, "SENSOR DELAY 임계가 바뀌었다 — 6 m 아래에서 수심이 멈춰도 경고가 늦거나 없다")
        XCTAssertLessThan(P.staleAfter, P.hkPrimaryUnavailableAfter)
        XCTAssertLessThan(P.staleAfter, P.cmPrimaryUnavailableAfter)
        XCTAssertLessThan(P.staleAfter, P.neverReceivedAfter)
    }

    // MARK: - decide

    func testDecideTable() {
        // (나이, HK 주 구간, 이번 다이브 수신) → (유실, 전체 화면)
        let rows: [(Double, Bool, Bool, Bool, Bool)] = [
            // CM 주 구간: 15초까지는 보인다, 넘으면 둘 다.
            (0, false, true, false, false),
            (5.1, false, true, false, false),
            (15, false, true, false, false),
            (15.01, false, true, true, true),
            (30, false, true, true, true),
            (3600, false, true, true, true),
            // HK 주 구간: 30초까지는 아무것도 아니다, 30–60초는 유실만, 60초를 넘으면 전체 화면.
            (0, true, true, false, false),
            (15.01, true, true, false, false),
            (20, true, true, false, false),
            (30, true, true, false, false),
            (30.01, true, true, true, false),
            (45, true, true, true, false),
            (60, true, true, true, false),
            (60.01, true, true, true, true),
            (3600, true, true, true, true),
            // 이번 다이브에 한 번도 못 받았다: 구간과 무관하게 15초.
            (0, false, false, false, false),
            (15, false, false, false, false),
            (15.01, false, false, true, true),
            (15, true, false, false, false),
            (15.01, true, false, true, true),
            (40, true, false, true, true),
            // 유한하지 않은 나이는 낡은 것이다.
            (.infinity, false, true, true, true),
            (.infinity, true, true, true, true),
            (.nan, false, true, true, true),
            (.nan, true, true, true, true),
            (.nan, true, false, true, true),
        ]
        for (age, hk, received, unavailable, overlay) in rows {
            let v = P.decide(clockAge: age, hkIsPrimary: hk, receivedThisDive: received)
            XCTAssertEqual(v, P.Verdict(unavailable: unavailable, overlay: overlay),
                           "age=\(age) hk=\(hk) received=\(received)")
        }
    }

    // 격자 전체에서 성립해야 하는 불변식.
    func testDecideInvariantsOverTheGrid() {
        let ages = stride(from: 0.0, through: 90.0, by: 0.5).map { $0 } + [15.01, 30.01, 60.01, 1e6]
        for hk in [false, true] {
            for received in [false, true] {
                var previous = P.Verdict(unavailable: false, overlay: false)
                for age in ages.sorted() {
                    let v = P.decide(clockAge: age, hkIsPrimary: hk, receivedThisDive: received)
                    if v.overlay { XCTAssertTrue(v.unavailable, "숫자를 가렸는데 SENSOR LOST가 꺼져 있다(age \(age))") }
                    if previous.unavailable { XCTAssertTrue(v.unavailable, "나이가 늘었는데 유실이 풀렸다(age \(age))") }
                    if previous.overlay { XCTAssertTrue(v.overlay, "나이가 늘었는데 전체 화면이 내려갔다(age \(age))") }
                    previous = v
                }
            }
        }
        // HK 주 구간은 CM 주 구간보다 먼저 경고하지 않는다.
        for age in ages {
            let cm = P.decide(clockAge: age, hkIsPrimary: false, receivedThisDive: true)
            let hk = P.decide(clockAge: age, hkIsPrimary: true, receivedThisDive: true)
            if hk.unavailable { XCTAssertTrue(cm.unavailable) }
            if hk.overlay { XCTAssertTrue(cm.overlay) }
        }
    }

    // 20초 배달 주기(권한 한계 아래에서 실제로 관측된 주기)에서는 유실도 전체 화면도 없다.
    func testTwentySecondDeliveriesNeverCrossAThresholdInTheHealthKitZone() {
        for tenth in 0...200 {
            let v = P.decide(clockAge: Double(tenth) / 10, hkIsPrimary: true, receivedThisDive: true)
            XCTAssertEqual(v, P.Verdict(unavailable: false, overlay: false), "age \(Double(tenth) / 10)")
        }
    }

    // MARK: - hkIsPrimary

    func testHKIsPrimaryTable() {
        let states: [CMDepthLimitState] = [.unknown, .notSubmerged, .submergedShallow, .submergedDeep,
                                           .approachingMaxDepth, .pastMaxDepth, .sensorDepthError]
        let depths: [Double] = [0, 3, 5.39, 5.4, 6.5, 31]
        for state in states {
            for depth in depths {
                for maximum in [nil, 6.0, 0, -1, .nan] as [Double?] {
                    let expected = state == .approachingMaxDepth || state == .pastMaxDepth || depth >= 5.4
                    XCTAssertEqual(P.hkIsPrimary(cmState: state, lastAcceptedDepth: depth, cmMaximumDepth: maximum),
                                   expected, "\(state) depth=\(depth) max=\(String(describing: maximum))")
                }
            }
        }
    }

    // 대역의 시작은 CM이 알려 준 최대 수심의 90 %다 — 전체 수심 엔타이틀먼트(40 m)면 36 m.
    func testBandStartFollowsTheReportedMaximum() {
        XCTAssertEqual(P.limitBandStart(cmMaximumDepth: nil), 5.4, accuracy: 1e-9)
        XCTAssertEqual(P.limitBandStart(cmMaximumDepth: 6.0), 5.4, accuracy: 1e-9)
        XCTAssertEqual(P.limitBandStart(cmMaximumDepth: 40.0), 36.0, accuracy: 1e-9)
        XCTAssertFalse(P.hkIsPrimary(cmState: .submergedDeep, lastAcceptedDepth: 20, cmMaximumDepth: 40))
        XCTAssertTrue(P.hkIsPrimary(cmState: .submergedDeep, lastAcceptedDepth: 36, cmMaximumDepth: 40))
    }

    // 수심을 모르면(NaN) 깊다고 본다 — 얕다고 단정하면 15초 규칙으로 살아 있는 HK 구간을 가린다.
    func testUnknownDepthCountsAsDeep() {
        XCTAssertTrue(P.hkIsPrimary(cmState: .submergedDeep, lastAcceptedDepth: .nan, cmMaximumDepth: 6))
    }

    // 오너 수영장 게이트: 얕은 물에서 센서가 죽으면(CM 침묵, 또는 CM이 `.sensorDepthError`만 보고) 15초에 전체 화면.
    // 그 뒤 HK 샘플이 하나 수락돼도 같다 — 3 m의 HK 값은 HK 주 구간의 증거가 아니다(마지막 수락이 HK라는 입력 자체가 없다).
    func testADeadSensorInShallowWaterStillBringsTheOverlayAtFifteenSeconds() {
        for state in [CMDepthLimitState.submergedDeep, .sensorDepthError, .unknown] {
            for depth in [3.0, 3.1, 4.0, 5.39] {
                let hk = P.hkIsPrimary(cmState: state, lastAcceptedDepth: depth, cmMaximumDepth: 6.0)
                XCTAssertFalse(hk, "\(state) \(depth) m: CM이 수심을 주는 구간이다")
                XCTAssertFalse(P.decide(clockAge: 15, hkIsPrimary: hk, receivedThisDive: true).overlay)
                XCTAssertEqual(P.decide(clockAge: 15.1, hkIsPrimary: hk, receivedThisDive: true),
                               P.Verdict(unavailable: true, overlay: true), "\(state) \(depth) m: 15초를 넘겼는데 전체 화면이 없다")
            }
        }
    }

    // MARK: - limitBandDepth

    // 살아 있는(고정되지 않은) CM 값은 그대로 수심이다 — 같은 순간의 더 깊은 HK도 이기지 못한다(상승 중에는 HK가 늘 더 깊다).
    func testALiveCoreMotionValueIsTheBandDepthWhateverHealthKitSays() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        // (CM, HK, HK 측정 − 지금 (s)) → 대역 수심: 모두 CM
        let rows: [(Double, Double?, Double)] = [
            (5.8, nil, 0), (5.8, 6.9, 0), (5.8, 6.9, -0.5), (5.8, 6.9, -3), (5.8, 20, 0), (6.5, 6.1, 0), (6.5, 0.2, 0), (6.5, .nan, 0), (6.0, 6.0, 0),
        ]
        for (cm, hk, lead) in rows {
            XCTAssertEqual(P.limitBandDepth(cm: cm, cmPinned: false, hk: hk, hkMeasuredAt: t0.addingTimeInterval(lead), now: t0), cm,
                           "cm=\(cm) hk=\(String(describing: hk)) 측정 \(lead) s: 살아 있는 CM 값이 HK에 밀렸다")
        }
        XCTAssertEqual(P.limitBandDepth(cm: 5.8, cmPinned: false, hk: 6.9, hkMeasuredAt: nil, now: t0), 5.8)
        XCTAssertEqual(P.limitBandDepth(cm: 6.0, cmPinned: true, hk: 20, hkMeasuredAt: nil, now: t0), 6.0)
    }

    // 한계에 고정된 CM 값(cmPinned)은 지금 수심이 아니다 — 측정 5 s 안이고 더 깊은 HK가 이긴다.
    func testAPinnedCoreMotionValueYieldsToAnyDeeperHealthKitWithinFiveSeconds() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        // (CM, HK, HK 측정 나이 (s), 고정) → 대역 수심
        let rows: [(Double, Double, Double, Bool, Double)] = [
            (6.0, 20.0, 2, true, 20.0),      // 펌프가 2 s 늦게 준 HK — 고정된 6.0 m를 넘는다
            (6.0, 20.0, 5, true, 20.0),      // 측정 5 s까지
            (6.0, 20.0, 5.01, true, 6.0),    // 5 s를 넘긴 HK는 고정된 CM도 넘지 못한다
            (6.0, 20.0, 2, false, 6.0),      // 고정되지 않은 CM: HK가 이기지 않는다
            (6.6, 6.2, 2, true, 6.6),        // 더 얕은 HK는 고정된 값도 낮추지 못한다
            (6.0, .nan, 2, true, 6.0),
        ]
        for (cm, hk, age, pinned, expected) in rows {
            XCTAssertEqual(P.limitBandDepth(cm: cm, cmPinned: pinned, hk: hk, hkMeasuredAt: now.addingTimeInterval(-age), now: now), expected,
                           "cm=\(cm) hk=\(hk) 측정 나이 \(age) pinned=\(pinned)")
        }
        // 고정된 값의 첫 측정보다 앞서 잰 HK는 이기지 못한다.
        XCTAssertEqual(P.limitBandDepth(cm: 6.0, cmPinned: true, cmPinnedSince: now.addingTimeInterval(-1.5), hk: 20,
                                        hkMeasuredAt: now.addingTimeInterval(-2), now: now), 6.0)
        XCTAssertEqual(P.limitBandDepth(cm: 6.0, cmPinned: true, cmPinnedSince: now.addingTimeInterval(-1.5), hk: 20,
                                        hkMeasuredAt: now.addingTimeInterval(-1), now: now), 20)
    }

    // 고정의 정의: 권한 최대 수심 이상에서 같은 값이 연달아 두 번 반복(같은 값 셋). 더 얕은 값, 다른 값, 수심 없는 보고는 끊는다.
    func testPinnedValueDetection() {
        XCTAssertEqual(P.cmPinnedRepeats, 2, "한 번의 반복을 고정으로 보면 그 수심에 머무는 다이버의 실측이 HK에 밀린다")
        func pinnedAfter(_ depths: [Double?], maximum: Double? = 6) -> [Bool] {
            var v = P.CMPinnedValue()
            return depths.map { v.note(depth: $0, maximumDepth: maximum); return v.isPinned }
        }
        XCTAssertEqual(pinnedAfter([6.0, 6.0, 6.0, 6.0]), [false, false, true, true], "최대에 고정된 값")
        XCTAssertEqual(pinnedAfter([6.6, 6.6, 6.6]), [false, false, true], "최대의 110 %에 고정된 값")
        XCTAssertEqual(pinnedAfter([6.0, 6.0, 6.01, 6.01]), [false, false, false, false], "움직이는 값은 반복 한 번으로 고정이 아니다")
        XCTAssertEqual(pinnedAfter([5.9, 5.9, 5.9, 5.9]), [false, false, false, false], "권한 최대보다 얕은 값은 머무는 다이버의 실측이다")
        XCTAssertEqual(pinnedAfter([6.0, 6.0, 6.0, 5.8, 6.0, 6.0]), [false, false, true, false, false, false], "다른 값이 끊는다")
        XCTAssertEqual(pinnedAfter([6.0, 6.0, nil, 6.0, 6.0]), [false, false, false, false, false], "수심 없는 보고가 끊는다")
        XCTAssertEqual(pinnedAfter([6.0, 6.0, .nan, 6.0]), [false, false, false, false])
        XCTAssertEqual(pinnedAfter([6.0, 6.0, 6.0], maximum: nil), [false, false, true], "최대를 모르면 기본값 6.0 m")
        XCTAssertEqual(pinnedAfter([6.0, 6.0, 6.0], maximum: 40), [false, false, false], "전체 수심 권한에서는 6 m가 한계가 아니다")
        XCTAssertEqual(P.cmMaximum(nil), 6.0)
        XCTAssertEqual(P.cmMaximum(0), 6.0)
        XCTAssertEqual(P.cmMaximum(.nan), 6.0)
        XCTAssertEqual(P.cmMaximum(40), 40)
    }

    // 상승: CM이 내려가면 대역 수심도 내려간다 — CM보다 낡은 HK(상승 중에는 늘 더 깊다)는 한 번도 붙잡지 않는다.
    func testLimitBandDepthFollowsCoreMotionDownward() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let cmSeries = [6.5, 6.3, 6.1, 5.9, 5.7, 5.5]
        let shown = cmSeries.enumerated().map { (i, cm) in
            P.limitBandDepth(cm: cm, cmPinned: false, hk: 6.9, hkMeasuredAt: t0.addingTimeInterval(Double(i) - 3), now: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(shown, cmSeries, "낡은 HK가 신선한 CM 대신 보였다")
    }

    // 실제 DiveSensorManager: CM이 한계(6.0 m, `.pastMaxDepth`)에 같은 값을 세 번 보낸 뒤에는, 그보다 1.5 s 전에 측정된
    // 더 깊은 HK 값(펌프가 몇 초 늦게 가져온 20 m)이 수심이다. 고정 판정이 서기 전(같은 값 둘)에는 움직이는 CM의 규칙대로 CM이다.
    // 3차 점검(158) 의도적 변경 (오너 결정 2026-10-09 (5)): 그 HK 측정은 같은 값의 **첫 CM 측정 이후**에 잰 것이어야 한다 —
    // 종전 픽스처는 HK를 첫 고정 샘플(2.05 s 전)보다 앞선 2.5 s 전에 두었다. 그 앞선 HK는 이제 CM을 이기지 못한다(마지막 단언).
    @MainActor
    func testTheRealSensorManagerShowsHealthKitOverAPeggedCoreMotionValue() async throws {
        let suiteName = "DepthAvailabilityPolicyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func manager(peggedSamples: Int, hkAge: Double = 1.5) -> DiveSensorManager {
            let sm = DiveSensorManager()
            sm.depthDiagnosticsDefaults = defaults
            sm.setDiveActive(true)
            let now = Date()
            for i in 0..<peggedSamples {
                sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(
                    depthMeters: 6.0, state: .pastMaxDepth, maximumDepthMeters: 6,
                    measuredAt: now.addingTimeInterval(Double(i - peggedSamples + 1) - 0.05)))
            }
            sm.ingestHKDepth([HKDepthReading.builderReading(mostRecentMeters: 20.0, intervalEnd: now.addingTimeInterval(-hkAge))!],
                             via: .builder)
            return sm
        }
        let pinned = manager(peggedSamples: 3)
        XCTAssertEqual(pinned.rawDepth, 20.0, accuracy: 1e-9, "한계에 고정된 CM 값이 1.5 s 전의 HK 수심을 가렸다")
        // 다음 CM 보고(같은 값)에서도 HK 값이 수심이다.
        pinned.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: 6.0, state: .pastMaxDepth, maximumDepthMeters: 6,
                                                                  measuredAt: Date()))
        XCTAssertEqual(pinned.rawDepth, 20.0, accuracy: 1e-9)
        // CM이 다시 움직이면(상승해 한계 안으로) 고정이 풀리고 CM을 따른다.
        pinned.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: 5.9, state: .approachingMaxDepth, maximumDepthMeters: 6,
                                                                  measuredAt: Date()))
        XCTAssertEqual(pinned.rawDepth, 5.9, accuracy: 1e-9, "움직이는 CM 값을 따르지 않는다")
        pinned.setDiveActive(false)
        pinned.stopMonitoring()

        // 같은 값의 첫 CM 측정보다 앞서 잰 HK는 고정된 CM을 이기지 못한다(6 m 정지에서 0.2~0.45 m 재하강으로 보이던 값).
        let tooOld = manager(peggedSamples: 3, hkAge: 2.5)
        XCTAssertEqual(tooOld.rawDepth, 6.0, accuracy: 1e-9, "고정의 첫 측정보다 앞서 잰 HK가 고정된 CM을 이겼다")
        tooOld.setDiveActive(false)
        tooOld.stopMonitoring()

        let moving = manager(peggedSamples: 2)
        XCTAssertEqual(moving.rawDepth, 6.0, accuracy: 1e-9, "반복 한 번으로 고정이라고 봤다 — 머무는 다이버의 실측이 낡은 HK에 밀린다")
        moving.setDiveActive(false)
        moving.stopMonitoring()
    }

    // MARK: - hkFreshnessStamp

    func testHKFreshnessStampTable() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        // (측정 나이) → 시계가 되감기는 초
        let rows: [(Double, Double)] = [
            (0, 0), (2, 0), (4.99, 0), (5, 0),      // 나이 5초까지는 수신 시각
            (5.5, 0.5), (8, 3), (10, 5), (14, 9), (20, 15),   // 그 위로는 넘은 만큼만
            (-3, 0),                                 // 미래 시각의 측정은 지금으로 묶는다
        ]
        for (age, rewind) in rows {
            let stamp = P.hkFreshnessStamp(receivedAt: now, measuredAt: now.addingTimeInterval(-age), liveMaxAge: 5)
            XCTAssertEqual(now.timeIntervalSince(stamp), rewind, accuracy: 1e-6, "측정 나이 \(age) s")
            XCTAssertLessThanOrEqual(stamp, now, "신선도 시각이 미래다")
        }
    }

    // 두 회귀 형태를 수치로 남긴다: 전부 수신 시각이면 지연이 사라지고, 측정 시각 그대로면 정상 배달에서 시계가 낡는다.
    func testHKFreshnessStampIsNeitherReceiptOnlyNorMeasurementTime() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let late = now.addingTimeInterval(-12)
        let stamp = P.hkFreshnessStamp(receivedAt: now, measuredAt: late, liveMaxAge: 5)
        XCTAssertNotEqual(stamp, now, "12초 묵은 측정이 '방금'으로 찍혔다 — SENSOR DELAY가 영영 안 뜬다")
        XCTAssertNotEqual(stamp, late, "측정 시각 그대로 찍혔다 — 몇 초 늦게 오는 배달마다 SENSOR DELAY가 깜빡인다")
        XCTAssertEqual(now.timeIntervalSince(stamp), 7, accuracy: 1e-6)
    }
}
