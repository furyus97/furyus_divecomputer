//
//  SensorLostHoldTissueTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 전체 감사 P1) — 센서 상실 hold 구간의 N₂ 로딩은 **버려지면 안 된다**.
//
//  hold는 '다이버가 아직 수중에 있다고 추정'하는 상태다. 앱이 수중에서 죽고(워치독·메모리 압박·재부팅)
//  재실행 후 15 s 안에 수심 샘플이 없으면, 마지막 수심(recoveredLastDepth ≥ diveEntryDepth)을 근거로
//  hold로 들어간다. 다이버는 그동안 백업 컴퓨터로 잠수를 계속한다.
//
//  [결함] finalizeSensorLostHold가 `lastTissueAdvanceTime = Date(); pendingLoadDepthMax = 0`으로
//    워터마크만 전진시켰다. 그 의도("얼어 있던 구간에 수면 off-gassing 크레딧을 주지 않는다")는
//    옳았지만, **on-gassing까지 같이 사라졌다**. 30 m에서 7분 만에 죽고 다이버가 20분까지 30 m에
//    머물다 올라오면 그 13분의 조직 부하가 통째로 누락된다 →
//      · 다음 다이브 NDL 과대(18 m·SI 30분에서 약 +10분)
//      · 비행금지가 24 h 대상에서 12/18 h로 (감압 의무가 그 구간에 발생했다면)
//    둘 다 비보수(부상) 방향이다.
//
//  [수정] 그 구간을 추정 수심으로 1회 compensateGap 적재한 뒤 finalize한다. 적재 후에 워터마크를
//    전진시키므로 '수면 크레딧 금지'라는 원래 보호는 그대로다.
//

import XCTest

final class SensorLostHoldTissueTests: XCTestCase {

    private func diveMainViewSource(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// finalizeSensorLostHold의 본문(다음 `private func`까지).
    private func holdFinalizeBody() throws -> String {
        let src = try diveMainViewSource()
        guard let a = src.range(of: "private func finalizeSensorLostHold() {"),
              let e = src.range(of: "\n    /// confirmEndDive", range: a.upperBound..<src.endIndex) else {
            XCTFail("finalizeSensorLostHold를 찾지 못했다 — 구조가 바뀌었다면 이 계약을 옮겨라")
            return ""
        }
        return compact(String(src[a.lowerBound..<e.lowerBound]))
    }

    // MARK: - 로딩을 버리지 않는다

    func testHoldIntervalIsLoadedNotDiscarded() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("engine.compensateGap("),
                      """
                      hold 종료가 그 구간을 조직에 적재하지 않는다. 워터마크만 전진시키면 다이버가 \
                      백업 컴퓨터로 수중에 머문 시간의 N₂ 로딩이 통째로 사라진다 — 다음 다이브 NDL 과대, \
                      비행금지 과소(둘 다 비보수).
                      """)
        XCTAssertTrue(body.contains("missedSeconds: holdSeconds"), "hold 경과 시간을 보상 구간으로 넘기지 않는다")
        XCTAssertTrue(body.contains("depthMeters: holdDepth"), "추정 수심을 로딩 수심으로 넘기지 않는다")
    }

    /// 로딩 수심은 '마지막으로 알려진 수심'에서 와야 한다 — hold의 전제 자체가 그것이다.
    func testLoadDepthComesFromTheRecoveredDepth() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("sensorLimitLoadDepth(max(sessionController.recoveredLastDepth, calcDepth, lastDepth))"),
                      "추정 수심이 recoveredLastDepth 기반이 아니다 — 40 m 캡 마진(sensorLimitLoadDepth)도 함께 적용해야 한다")
    }

    /// 수중 추정 상태이므로 흡기는 탱크 가스다. 수면 공기(0.79)로 적분하면 더 빨리 탈기돼 비보수다.
    func testHoldBreathesTankGasNotSurfaceAir() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("let holdFN2 = max(0.0, (100.0 - Double(loadTankConfig().oxygenPercent)) / 100.0)"),
                      "hold 보상이 탱크 가스 fN2를 쓰지 않는다")
        XCTAssertTrue(body.contains("fN2: holdFN2"), "계산한 탱크 fN2를 엔진에 넘기지 않는다")
    }

    // MARK: - 원래 보호(수면 크레딧 금지)는 유지된다

    func testWatermarkStillAdvancesSoNoSurfaceCreditIsGiven() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("lastTissueAdvanceTime = Date()"),
                      """
                      워터마크를 전진시키지 않는다 — hold 해제 직후 틱이 그 구간을 수면 off-gassing으로 \
                      일괄 적산해 크레딧을 준다(v1.1.7이 막았던 결함).
                      """)
        XCTAssertTrue(body.contains("pendingLoadDepthMax = 0"), "이월 로딩 수심을 정리하지 않는다")
    }

    /// 결과가 stale이라 버려지는 경로에서도 finalize와 워터마크 전진이 빠지면 안 된다.
    func testStaleResultStillFinalizesAndAdvances() throws {
        let body = try holdFinalizeBody()
        guard let g = body.range(of: "guard capturedGen == decoGeneration else {") else {
            return XCTFail("generation 가드가 없다 — 디스패치 규약 위반")
        }
        let tail = String(body[g.upperBound...].prefix(400))
        XCTAssertTrue(tail.contains("endDive(reason: .sensorLostHold)"),
                      "stale 결과 경로가 finalize하지 않는다 — hold가 해제됐는데 다이브가 끝나지 않고 남는다")
        XCTAssertTrue(tail.contains("lastTissueAdvanceTime = Date()"),
                      "stale 경로가 워터마크를 전진시키지 않는다 — 수면 크레딧이 되살아난다")
    }

    // MARK: - 디스패치 규약(D1~D3)을 이 지점도 따른다

    func testHoldDispatchFollowsTheGenerationProtocol() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("decoGeneration += 1 let capturedGen = decoGeneration"),
                      "generation 증가 직후에 캡처하지 않는다(D1)")
        XCTAssertTrue(body.contains("decoTasksInFlight += 1"), "in-flight 카운터를 올리지 않는다")
        XCTAssertTrue(body.contains("decoTasksInFlight -= 1 guard capturedGen == decoGeneration else {"),
                      "가드보다 먼저 in-flight를 되돌리지 않는다(D3) — 되돌리지 않으면 조직 로딩이 영구 동결된다")
    }
}
