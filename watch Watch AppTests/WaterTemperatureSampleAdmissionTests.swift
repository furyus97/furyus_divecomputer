//
//  WaterTemperatureSampleAdmissionTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (감사 3라운드 F049): 수온 표본의 나이가 채택 순간 지워지던 결함과, 지연 배치가 최신 실측을 덮어쓰던 결함.
//
//  재현(수정 전 코드):
//    - HK 표본 endDate = now − 280 s → 나이 검사(≤ 300 s) 통과 → `lastTemperatureUpdate = Date()`
//      → hasFreshSensorTemperature(90 s)가 참 → 계기·저수온 경보·로그가 280 s 전 물의 값을 '지금 수온'으로 사용.
//    - CM 실측(now − 3 s) 채택 뒤 HK 배치(endDate = now − 240 s) 도착 → 순서 가드 없음 → 값이 4분 전으로 역행하고
//      수신 시각으로 찍혀 새 표본으로 한 번 더 적립.
//

import XCTest
@testable import watch_Watch_App

final class WaterTemperatureSampleAdmissionTests: XCTestCase {

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    /// 계산 프로퍼티 — @MainActor 클래스의 static을 저장 프로퍼티 초기화식(비격리 init 문맥)에서 읽지 않는다.
    private var maxAge: TimeInterval { DiveSensorManager.maxTemperatureSampleAge }

    private func decide(measuredAgo: TimeInterval, lastAcceptedAgo: TimeInterval?) -> WaterTemperatureSampleAdmission.Decision {
        WaterTemperatureSampleAdmission.decide(
            measuredAt: now.addingTimeInterval(-measuredAgo),
            now: now,
            lastAcceptedSampleTime: lastAcceptedAgo.map { now.addingTimeInterval(-$0) } ?? .distantPast,
            maxSampleAge: maxAge)
    }

    // MARK: - 나이는 지워지지 않는다

    func testLateSampleKeepsItsMeasurementAgeAndIsNotCurrent() {
        let d = decide(measuredAgo: 280, lastAcceptedAgo: nil)
        XCTAssertEqual(d, .accept(sampleTime: now.addingTimeInterval(-280)),
                       "채택 시각이 측정 시각이 아니다 — 나이가 지워져 280 s 전 물이 '지금 수온'이 된다")
        guard case .accept(let stamp) = d else { return }
        XCTAssertFalse(WaterTemperatureSampleAdmission.isFresh(lastSampleTime: stamp, now: now),
                       "280 s 전 측정이 신선한 수온으로 취급된다(계기·저수온 경보·로그 적립)")
    }

    func testWorstCaseCurrentWindowIsNinetySecondsOfMeasurementAge() {
        // 종전 최악: 300 s(채택 상한) + 90 s(신선도 창) = 390 s. 이제 신선도는 측정 나이 90 s 미만뿐이다.
        guard case .accept(let stamp) = decide(measuredAgo: 8, lastAcceptedAgo: nil) else {
            return XCTFail("정상 지연(8 s) 표본이 거부됐다")
        }
        XCTAssertTrue(WaterTemperatureSampleAdmission.isFresh(lastSampleTime: stamp, now: now))
        XCTAssertTrue(WaterTemperatureSampleAdmission.isFresh(lastSampleTime: stamp, now: now.addingTimeInterval(81)),
                      "측정 나이 89 s는 아직 신선해야 한다(CM 수신 주기 ~60 s 여유)")
        XCTAssertFalse(WaterTemperatureSampleAdmission.isFresh(lastSampleTime: stamp, now: now.addingTimeInterval(83)),
                       "측정 나이 91 s가 신선하다 — 신선도가 수신 시각 기준으로 되돌아갔다")
    }

    // MARK: - 순서: 채택은 '더 새로운가'

    func testDelayedHealthKitBatchCannotOverwriteANewerCMReading() {
        XCTAssertEqual(decide(measuredAgo: 240, lastAcceptedAgo: 3), .rejectNotNewer,
                       "4분 전 HK 측정이 3 s 전 CM 실측을 덮어쓴다 — 표시 수온이 역행하고 로그에 한 번 더 쌓인다")
    }

    func testDuplicateDeliveryOfTheSameMeasurementIsRejected() {
        XCTAssertEqual(decide(measuredAgo: 20, lastAcceptedAgo: 20), .rejectNotNewer)
    }

    func testGenuinelyNewerSampleIsAccepted() {
        XCTAssertEqual(decide(measuredAgo: 2, lastAcceptedAgo: 30), .accept(sampleTime: now.addingTimeInterval(-2)))
    }

    func testPreviousDiveSampleIsStillRejectedByTheAgeLimit() {
        XCTAssertEqual(decide(measuredAgo: maxAge + 1, lastAcceptedAgo: nil), .rejectTooOld,
                       "이전 다이브 표본 차단(나이 상한)이 사라졌다")
    }

    func testFutureStampedSampleCannotExtendFreshnessOrBlockLaterReadings() {
        // 시계 차로 30 s 미래가 찍힌 표본 — 신선도를 앞당겨 늘리면 끊긴 스트림이 120 s 동안 '지금'으로 남는다.
        let d = WaterTemperatureSampleAdmission.decide(measuredAt: now.addingTimeInterval(30), now: now,
                                                       lastAcceptedSampleTime: .distantPast, maxSampleAge: maxAge)
        XCTAssertEqual(d, .accept(sampleTime: now))
        // 그 뒤 1 s 후의 실측은 채택돼야 한다(미래 시각이 순서 키를 선점하면 30 s 동안 실측이 전부 거부된다).
        let next = WaterTemperatureSampleAdmission.decide(measuredAt: now.addingTimeInterval(1), now: now.addingTimeInterval(1),
                                                          lastAcceptedSampleTime: now, maxSampleAge: maxAge)
        XCTAssertEqual(next, .accept(sampleTime: now.addingTimeInterval(1)))
    }

    // MARK: - 배선 (DiveSensorManager는 @MainActor + HealthKit이라 인스턴스화하지 않는다)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func sensorManagerSource() throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/DiveSensorManager.swift"), encoding: .utf8)
    }
    private func count(_ needle: String, in hay: String) -> Int { hay.components(separatedBy: needle).count - 1 }

    func testBothTemperatureWritersGoThroughTheAdmissionRule() throws {
        let src = try sensorManagerSource()
        XCTAssertEqual(count("WaterTemperatureSampleAdmission.decide(", in: src), 2,
                       "HK·CM 두 수온 경로가 모두 같은 채택 규칙을 거쳐야 한다")
        XCTAssertEqual(count("lastTemperatureUpdate = ", in: src), 1,
                       "수온 시계를 쓰는 곳이 둘 이상이다 — 채택 규칙을 우회하는 쓰기가 생겼다")
        XCTAssertTrue(src.contains("lastTemperatureUpdate = sampleTime"),
                      "수온 시계가 측정 시각이 아닌 값으로 찍힌다")
        XCTAssertFalse(src.contains("lastTemperatureUpdate = Date()"),
                       "수온 시계를 수신 시각으로 찍는다 — 표본의 나이가 지워진다")
        XCTAssertTrue(src.contains("WaterTemperatureSampleAdmission.isFresh(lastSampleTime: lastTemperatureUpdate, now: Date())"),
                      "hasFreshSensorTemperature가 측정 나이 규칙을 쓰지 않는다")
    }

    func testHealthKitAdmissionIsNotDeferredPastTheGuard() throws {
        // main.async로 쓰기를 미루면 연속 배치 두 개가 모두 같은 옛 시계로 가드를 통과한다.
        let src = try sensorManagerSource()
        let start = try XCTUnwrap(src.range(of: "private func processTemperatureSamples("))
        let end = try XCTUnwrap(src.range(of: "func updateTemperatureFromSubmersion(", range: start.upperBound..<src.endIndex))
        let body = src[start.upperBound..<end.lowerBound]
        XCTAssertFalse(body.contains("DispatchQueue.main.async"),
                       "HK 수온 채택 쓰기가 비동기로 미뤄졌다 — 순서 가드가 경합으로 뚫린다")
    }
}
