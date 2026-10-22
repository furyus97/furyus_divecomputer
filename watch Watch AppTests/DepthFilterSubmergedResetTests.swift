//
//  DepthFilterSubmergedResetTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 출시 전 감사) — `DepthFilter.reset()`이 `isSubmergedConfirmed`를 **보존한다**는 계약.
//
//  이 플래그는 필터 상태가 아니라 CM 하드웨어 래치의 거울이고, 그 이벤트는 에지 트리거다.
//  reset()에서 지우면 되돌릴 이벤트가 없고, reset()이 같은 자리에서 형제 가드 두 개
//  (`isAutoZeroReady`, `autoZeroFrozenForActiveDive`)를 지우기 때문에 안정화 분기에 남는 가드가
//  하나도 없어진다. 그러면 수중에서 리셋이 일어난 세션이 실수심을 surface offset으로 흡수해
//  corrected≈0 m가 되고, 복구 로직이 '수면 재부팅'으로 오판해 다이버가 물속에 있는 동안 다이브를
//  끝낸다 — v1.1.4에 실제로 있었던 P1이다.
//
//  기존 P1 재현 테스트는 없었다(AutoZeroStabilizationGateTests는 setDiveMode 경로만 본다).
//  아래가 그 재현이다: 수중 확정 → 일시적 필터 리셋 → 여전히 수중 세션으로 취급되어야 한다.
//

import XCTest
@testable import watch_Watch_App

final class DepthFilterSubmergedResetTests: XCTestCase {

    /// 1 Hz 실제 샘플을 10 Hz 보간과 함께 공급한다(운영과 같은 형태).
    @discardableResult
    private func feed(_ filter: DepthFilter, rawDepth: Double, seconds: Int) -> Double {
        var out: Double = 0
        for i in 0..<(seconds * 10) {
            let isSample = (i % 10 == 0)
            out = filter.update(rawDepth: rawDepth, dt: 0.1,
                                isNewSensorSample: isSample,
                                sensorSampleDt: isSample ? 1.0 : nil).display
        }
        return out
    }

    /// P1 재현 — 수중 확정 뒤의 리셋이 실수심을 surface offset으로 삼키면 안 된다.
    func testSubmergedStateSurvivesFilterReset() {
        let filter = DepthFilter()
        filter.handleSubmersionBegin()          // CM 하드웨어가 수중 확정
        filter.reset()                          // 일시적 필터 리셋(다이브 종료 경로가 실제로 호출한다)

        XCTAssertFalse(filter.isAutoZeroStabilized, "전제 확인: reset()은 안정화 플래그를 지운다")

        let shown = feed(filter, rawDepth: 6.2, seconds: 6)

        XCTAssertEqual(filter.currentSurfaceOffset, 0.0, accuracy: 0.0001, """
            리셋 뒤 재안정화에서 실수심을 surface offset으로 흡수했다 —
            `isSubmergedConfirmed`가 리셋에서 지워졌다는 뜻이다.
            이 상태가 되면 corrected≈0 m가 되고 복구 로직이 '수면 재부팅'으로 오판한다(v1.1.4 P1).
            """)
        XCTAssertGreaterThan(shown, 5.0, """
            6.2 m가 0 m 근처로 표시된다 — 수면 전환/새 다이브 시작으로 오처리되는 바로 그 상태다.
            """)
    }

    /// 대조군 — 수중 확정이 없던(육상 시작) 세션은 종전처럼 offset을 채택한다.
    /// 위 테스트가 "항상 offset 0"이라는 다른 이유로 통과하는 것을 배제한다.
    func testSurfaceStartStillAdoptsOffset() {
        let filter = DepthFilter()
        filter.reset()
        let shown = feed(filter, rawDepth: 2.0, seconds: 6)
        XCTAssertGreaterThan(filter.currentSurfaceOffset, 0.5,
                             "육상 시작에서는 대기압 오프셋을 학습해야 한다(기존 동작)")
        XCTAssertLessThan(shown, 1.0, "육상 시작이면 보정 후 0 m 근처로 표시되어야 한다")
    }

    /// 거울을 되돌리는 유일한 정당한 경로는 CM의 수면 이벤트다.
    func testOnlySurfacingEventClearsTheMirror() {
        let filter = DepthFilter()
        filter.handleSubmersionBegin()
        filter.handleSubmersionEnd()            // CM 하드웨어가 수면 확정
        filter.reset()
        let shown = feed(filter, rawDepth: 2.0, seconds: 6)
        XCTAssertGreaterThan(filter.currentSurfaceOffset, 0.5,
                             "수면 확정 뒤에는 다시 offset을 학습해야 한다 — 거울이 false로 돌아가지 않았다")
        XCTAssertLessThan(shown, 1.0)
    }

    /// 소스 계약 — reset() 본문에 이 플래그를 지우는 줄이 생기면 실패한다.
    func testResetBodyDoesNotClearTheMirror() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("watch Watch App/DepthFilter.swift"),
                             encoding: .utf8)
        guard let start = src.range(of: "    func reset() {"),
              let end = src.range(of: "\n    /// Update configuration", range: start.upperBound..<src.endIndex) else {
            return XCTFail("reset() 본문을 잘라내지 못했다")
        }
        let body = String(src[start.upperBound..<end.lowerBound])
        XCTAssertFalse(body.contains("isSubmergedConfirmed"), """
            reset()이 isSubmergedConfirmed를 건드린다 — v1.1.4 P1이 되살아난다.
            지워야 할 이유가 생겼다면 CM 델리게이트가 실제로 해체되는 경로에 별도 메서드를 두고,
            거울이 다음 실제 이벤트로 다시 세워지게 할 것.
            """)
        // 형제 가드 둘은 여전히 지워진다 — 이 테스트의 전제.
        XCTAssertTrue(body.contains("isAutoZeroReady = false"))
        XCTAssertTrue(body.contains("autoZeroFrozenForActiveDive = false"))
    }
}
