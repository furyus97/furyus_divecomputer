//
//  HKFreshnessReceiptTimeTests.swift
//  watch Watch AppTests
//
//  HealthKit 수심 샘플의 시각 계약.
//
//  권한 한계(얕은 수심 엔타이틀먼트 6 m) 아래의 수심은 전부 HealthKit 샘플로 오고, 샘플은 측정 시각보다
//  늦게 도착한다. 측정 시각은 HKDepthReading.measuredAt이다(값이 하나인 샘플은 endDate, 여럿이면 최신 값 구간의 끝 —
//  HKDepthReadingTests). 그래서 한 샘플에 시각이 셋 있다:
//   [A] 스트림 생존(lastHKDepthTime) — **수신 시각**.
//   [B] 필터 dt(latestAcceptedDepthSampleTime) — **측정 시각**. 수신 시각을 쓰면 몰려온 샘플 간격이 0에 가까워져
//       상승속도가 튄다.
//   [C] 통합 신선도 시계 — 측정 나이 5초까지는 수신 시각, 더 낡았으면 '측정 시각 + 5초'
//       (DepthAvailabilityPolicy.hkFreshnessStamp; 표는 DepthAvailabilityPolicyTests).
//   [D] CM은 측정 즉시 전달되므로 측정 시각 하나를 쓴다. 수락 지점은 한 곳이다(한계 대역 포함).
//   [E] 수락은 '더 새로운가'로 정한다 — 나이로 거부하지 않는다(20초 하드 가드 안에서).
//   [F] 결과: 배달 패턴이 어떻든 권한 한계 아래에서 수심 숫자는 60초 동안 가려지지 않는다.
//       낡음은 SENSOR DELAY(5초)와 SENSOR LOST(30초)가 알린다.
//

import XCTest
@testable import watch_Watch_App

final class HKFreshnessReceiptTimeTests: XCTestCase {

    // MARK: - 소스

    private func sensorManagerSource(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("watch Watch App").appendingPathComponent("DiveSensorManager.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // 주석(줄 끝 주석 포함)을 걷어낸 코드만 — 주석이 인용한 옛 형태에 속지 않게.
    private func codeOnly(_ s: Substring) -> String {
        SourceContractText.stripComments(String(s))
    }

    private func compact(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // HK 샘플의 수락 경로 — '더 새로운가' 가드부터 CM 수신 함수 앞까지.
    private func hkAcceptanceRegion() throws -> String {
        let src = try sensorManagerSource()
        guard let start = src.range(of: "guard latest.measuredAt > latestAcceptedDepthSampleTime else {"),
              let end = src.range(of: "func updateDepthFromSubmersion(", range: start.upperBound..<src.endIndex) else {
            XCTFail("HK 수락 경로를 찾지 못했다 — 구조가 바뀌었다면 이 계약을 옮겨라")
            return ""
        }
        return codeOnly(src[start.lowerBound..<end.lowerBound])
    }

    private func functionBody(_ signature: String) throws -> String {
        let src = try sensorManagerSource()
        guard let start = src.range(of: signature),
              let end = src.range(of: "\n    }\n", range: start.upperBound..<src.endIndex) else {
            XCTFail("\(signature)를 찾지 못했다"); return ""
        }
        return codeOnly(src[start.lowerBound..<end.upperBound])
    }

    // MARK: - [A] 스트림 생존 = 수신 시각

    func testHKAcceptanceStampsReceiptTimeForStreamLiveness() throws {
        let region = try hkAcceptanceRegion()
        XCTAssertTrue(region.contains("lastHKDepthTime = now"),
                      "HK 수락 시 lastHKDepthTime이 수신 시각(now)이 아니다 — 워치독이 배달 지연을 '침묵'으로 읽어 멀쩡한 쿼리를 재시작한다")
        for measured in ["lastHKDepthTime = latest.measuredAt", "lastHKDepthTime = latest.endDate"] {
            XCTAssertFalse(region.contains(measured), "스트림 생존을 측정 시각으로 찍던 형태가 돌아왔다")
        }
    }

    // MARK: - [B] 필터 dt = 측정 시각

    func testFilterDtKeepsMeasurementTime() throws {
        let body = try functionBody("private func recordAcceptedDepthSample(")
        XCTAssertTrue(body.contains("let boundedDate = min(now, measuredAt)"), "측정 시각 경계 계산이 사라졌다")
        XCTAssertTrue(body.contains("latestAcceptedDepthSampleTime = boundedDate"),
                      "필터 dt가 측정 시각이 아니다 — 몰려온 샘플 간격이 0에 가까워져 상승속도가 튄다")
    }

    func testFreshnessClocksUseFreshnessDate() throws {
        let body = try functionBody("private func recordAcceptedDepthSample(")
        XCTAssertTrue(body.contains("let freshnessDate = min(now, freshnessAt ?? boundedDate)"),
                      "신선도 기준이 freshnessAt(없으면 측정 시각)에서 오지 않는다")
        XCTAssertTrue(body.contains("lastDepthUpdateTime = freshnessDate"), "wall-clock 신선도가 freshnessDate를 쓰지 않는다")
        XCTAssertTrue(body.contains("ProcessInfo.processInfo.systemUptime - freshnessAge"),
                      "monotonic 신선도가 freshnessAge를 쓰지 않는다")
    }

    // MARK: - [C] 통합 신선도 시계 = 늦은 만큼만 되감는다

    func testHKAcceptancePassesThePolicyStampToTheFreshnessClock() throws {
        let region = compact(try hkAcceptanceRegion())
        XCTAssertTrue(region.contains("let freshnessStamp = DepthAvailabilityPolicy.hkFreshnessStamp(receivedAt: now, measuredAt: measuredAt, liveMaxAge: hkLiveSampleMaxAge)"),
                      "HK 수락의 신선도 시각이 정책 함수에서 오지 않는다 — 표 테스트가 실제 배선을 증명하지 못한다")
        XCTAssertTrue(region.contains("recordAcceptedDepthSample(measuredAt: measuredAt, freshnessAt: freshnessStamp)"),
                      "계산한 신선도 시각을 넘기지 않는다 — 필터 dt와 신선도의 분리가 깨졌다")
        XCTAssertFalse(region.contains("freshnessAt: now)"),
                       "늦은 측정에도 수신 시각을 찍는다 — 20초 묵은 수심이 '방금'으로 보이고 SENSOR DELAY가 뜨지 않는다")
        for measured in ["freshnessAt: measuredAt)", "freshnessAt: latest.endDate)"] {
            XCTAssertFalse(region.contains(measured),
                           "측정 시각을 그대로 찍는다 — 몇 초 늦게 오는 배달마다 SENSOR DELAY가 깜빡인다")
        }
    }

    func testTheLiveAgeIsFiveSeconds() throws {
        let src = codeOnly(Substring(try sensorManagerSource()))
        XCTAssertTrue(src.contains("private let hkLiveSampleMaxAge: TimeInterval = 5.0"),
                      "수신 시각으로 찍는 측정 나이의 상한이 바뀌었다 — DepthAvailabilityPolicyTests와 AuditRoundThreeRegressionTests의 경계를 다시 계산하라")
    }

    // MARK: - [D] CM은 측정 시각, 수락 지점은 한 곳

    func testCoreMotionHasOneAcceptancePointUsingMeasurementTime() throws {
        let src = codeOnly(Substring(try sensorManagerSource()))
        let cmCalls = src.components(separatedBy: "recordAcceptedDepthSample(measuredAt: update.measuredAt)").count - 1
        XCTAssertEqual(cmCalls, 1,
                       "CM 수락은 한 자리여야 한다(한계 대역 포함) — 대역에 별도 분기가 생기면 CM 값을 버리는 경로가 돌아온다")
        XCTAssertFalse(src.contains("recordAcceptedDepthSample(measuredAt: update.measuredAt, freshnessAt:"),
                       "CM은 측정 즉시 전달된다 — 신선도 시각을 따로 넘길 이유가 없다")
    }

    // MARK: - [E] 수락은 '더 새로운가'

    func testAcceptanceIsMonotonicNotAgeBased() throws {
        let src = codeOnly(Substring(try sensorManagerSource()))
        XCTAssertTrue(src.contains("guard latest.measuredAt > latestAcceptedDepthSampleTime else {"),
                      "단조 수락 가드가 없다 — 중복·역순 배치가 수심을 되돌린다")
        XCTAssertFalse(src.contains("guard sampleAge <= hkLiveSampleMaxAge"),
                       "나이 기반 수락 가드가 돌아왔다 — 늦게 온 샘플을 버리면 화면에 더 낡은 값이 남는다")
        XCTAssertTrue(src.contains("guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }"),
                      "20초 하드 가드가 사라졌다 — 이전 다이브 샘플이 현재 수심으로 채택된다")
        XCTAssertEqual(DiveThresholds.hkDepthMaxSampleAge, 20, "하드 가드는 20초다(넓히면 수면에서 늦게 온 깊은 샘플이 출수 onset을 닫는다)")
    }

    // 수심을 갱신하지 않은 샘플이 통합 신선도 시계를 만지면 그 시계를 읽는 경고가 전부 침묵한다.
    func testStreamAliveMarkerOnlyStampsTheHKClock() throws {
        let body = try functionBody("private func markHKStreamAlive(receivedAt now: Date) {")
        XCTAssertTrue(body.contains("lastHKDepthTime = now"), "스트림 생존 시각을 기록하지 않는다")
        XCTAssertFalse(body.contains("lastDepthUpdateTime"), "통합 신선도 시계를 갱신한다 — 모든 센서 경고가 침묵한다")
        XCTAssertFalse(body.contains("lastDepthUpdateMonotonic"), "monotonic 신선도까지 갱신한다 — 같은 침묵 경로")
    }

    // MARK: - [F] 결과 — 배달 패턴과 전체 화면

    // 실제로 있을 법한 배달(간격 3–8초, 지연 2–4초): 전체 화면도 SENSOR LOST도 없다.
    func testRealisticBatchesNeverHideTheDepth() {
        for (n, lag) in [(5.0, 4.0), (6.0, 3.0), (7.0, 3.0), (8.0, 4.0), (3.0, 2.0)] {
            let r = HKZoneReplay.run(cadence: n, lag: { _ in lag })
            XCTAssertEqual(r.overlayFlashes, 0, "배달 \(n) s·지연 \(lag) s에서 전체 화면이 \(r.overlayFlashes)회 떴다")
            XCTAssertEqual(r.unavailableTenths, 0, "배달 \(n) s·지연 \(lag) s에서 SENSOR LOST 입력이 참이었다")
        }
    }

    // 배달이 늦기만 한 것(측정 나이 6–14초)은 숫자를 가릴 이유가 아니다 — 매번 더 새로운 수심이 온다.
    func testLateButNewerDeliveriesNeverHideTheDepth() {
        for (n, lag) in [(5.0, 6.0), (5.0, 7.0), (6.0, 9.0), (5.0, 14.0)] {
            let r = HKZoneReplay.run(cadence: n, lag: { _ in lag })
            XCTAssertEqual(r.overlayFlashes, 0, "배달 \(n) s·지연 \(lag) s — 새 수심이 계속 오는데 전체 화면이 떴다")
            XCTAssertEqual(r.unavailableTenths, 0)
        }
    }

    // 10초·20초 공백(권한 한계 아래에서 실제로 관측된 주기)은 숫자를 가리지 않는다. 낡음은 SENSOR DELAY 입력으로 보인다.
    func testTenAndTwentySecondGapsShowDelayNotTheOverlay() {
        for n in [10.0, 20.0] {
            let r = HKZoneReplay.run(cadence: n, lag: { _ in 0 })
            XCTAssertEqual(r.overlayFlashes, 0, "\(n) s 공백에서 전체 화면이 떴다 — 수심 숫자를 가린다")
            XCTAssertEqual(r.unavailableTenths, 0, "\(n) s 공백에서 SENSOR LOST 입력이 참이었다")
            XCTAssertGreaterThan(r.staleTenths, 0, "\(n) s 공백인데 낡음이 한 번도 보고되지 않았다 — 지연을 알리는 축이 없다")
            XCTAssertEqual(r.maxClockAge, n, accuracy: 0.11)
        }
    }

    // 묵은 측정만 계속 오면(나이 16–19초) 숫자는 보이되 낡았다고 계속 말한다 — '라이브'로 남지 않는다.
    func testOldMeasurementsAreShownButReportedAsStaleTheWholeTime() {
        for lag in [16.0, 19.0] {
            let r = HKZoneReplay.run(cadence: 5, lag: { _ in lag }, observeFrom: 10)
            XCTAssertEqual(r.overlayFlashes, 0, "지연 \(lag) s: 숫자를 가렸다")
            XCTAssertEqual(Double(r.staleTenths) / Double(r.totalTenths), 1.0, accuracy: 0.02,
                           "지연 \(lag) s: 묵은 측정이 낡음 없이 표시된 구간이 있다(누락 경고)")
            XCTAssertGreaterThanOrEqual(r.maxClockAge, lag - 5)
        }
    }

    // 진짜 끊김: 마지막 수락 뒤 5초에 낡음, 30초에 SENSOR LOST 입력, 60초에 전체 화면.
    func testARealOutageEscalatesAtFiveThirtyAndSixtySeconds() throws {
        let r = HKZoneReplay.run(cadence: 5, lag: { _ in 2 }, stopDeliveriesAt: 120, observeFrom: 115, duration: 300)
        XCTAssertEqual(r.lastAcceptedDelivery, 115, accuracy: 0.001)
        let stale = try XCTUnwrap(r.firstStaleAfter), lost = try XCTUnwrap(r.firstUnavailableAfter)
        let overlay = try XCTUnwrap(r.firstOverlayAfter, "HK가 끊겼는데 전체 화면이 끝내 뜨지 않는다 — 누락 경고(상해 방향)")
        XCTAssertEqual(stale - 115, DepthAvailabilityPolicy.staleAfter, accuracy: 0.11)
        XCTAssertEqual(lost - 115, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter, accuracy: 0.11)
        XCTAssertEqual(overlay - 115, DepthAvailabilityPolicy.hkPrimaryOverlayAfter, accuracy: 0.11)
        XCTAssertEqual(r.overlayFlashes, 1, "지속되는 끊김은 한 번 뜨고 유지돼야 한다(깜빡이지 않는다)")
    }

    // 대조: 지워진 규칙(HK 배달 5초 + 유예 3초)은 20초 주기에서 주기마다 숫자를 가렸다.
    func testTheRemovedRuleFlashedOnEveryTwentySecondCycle() {
        var legacy = LegacyHandoffModel(diveStartedAt: -20)
        legacy.cm(depth: 6.3, state: .pastMaxDepth, at: -1)
        legacy.cm(depth: nil, state: .sensorDepthError, at: 0)
        var flashes = 0, wasUnavailable = false
        for tenth in 0...6000 {
            let t = Double(tenth) / 10
            legacy.refresh(at: t)
            if tenth % 200 == 0 { legacy.hk(depth: 20, measuredAt: t, at: t) }
            let now = legacy.availability == .unavailable
            if now && !wasUnavailable { flashes += 1 }
            wasUnavailable = now
        }
        XCTAssertGreaterThanOrEqual(flashes, 29, "지워진 규칙이 20초 주기마다 전체 화면을 띄우지 않는다 — 대조 모델을 다시 확인하라")
    }
}
