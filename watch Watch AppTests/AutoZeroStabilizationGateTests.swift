//
//  AutoZeroStabilizationGateTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09, 실기기 전 감사 P1) — 수중 재부팅 복구가 기다리도록 만들어진 게이트를 고정한다.
//
//  `DepthFilter.setDiveMode(true)`는 '다이브 중이라 surface offset을 새로 학습하지 않는다'는 뜻이지
//  '깊이 파이프라인이 안정화됐다'는 뜻이 아니다. 한 플래그가 둘을 겸하고 있어서, 수중에서 앱이
//  재시작되면 복구가 무장된 직후 첫 1 Hz 틱에 게이트가 통과했다 — 그 시점 calcDepth는 아직 0.0이라
//  '수면 재부팅'으로 판정돼 다이버가 25 m에 있는 동안 다이브가 종료됐다(조직 적산·상승속도·천장
//  경보가 모두 멈추는 비보수 방향).
//

import XCTest
@testable import watch_Watch_App

final class AutoZeroStabilizationGateTests: XCTestCase {

    /// G1 — 다이브 모드 진입만으로는 '안정화됨'이 되지 않는다.
    func testG1_enteringDiveModeDoesNotClaimStabilization() {
        let filter = DepthFilter()
        XCTAssertFalse(filter.isAutoZeroStabilized, "초기 상태는 미안정화여야 한다")
        filter.setDiveMode(true)
        XCTAssertFalse(filter.isAutoZeroStabilized, """
            setDiveMode(true)가 안정화를 선언하면, 수중 재부팅 복구 게이트가 실제 수심 샘플이
            도착하기 전에 통과한다 — 그 틱의 수심은 0.0이라 다이버가 물속에 있는데도
            '수면 재부팅'으로 판정된다.
            """)
    }

    /// G2 — 실제 샘플이 규정 시간만큼 들어오면 다이브 중에도 안정화된다(복구가 영영 대기하지 않도록).
    func testG2_stabilizesFromRealSamplesEvenWhileDiveModeIsActive() {
        let filter = DepthFilter()
        filter.setDiveMode(true)
        // 10 Hz 보간 중 1 Hz 실제 샘플을 5초간 공급.
        var out: Double = 0
        for i in 0..<50 {
            let isSample = (i % 10 == 0)
            out = filter.update(rawDepth: 12.0, dt: 0.1, isNewSensorSample: isSample,
                                sensorSampleDt: isSample ? 1.0 : nil).display
        }
        XCTAssertTrue(filter.isAutoZeroStabilized,
                      "실제 샘플이 2개 이상 & 3초 이상 들어오면 다이브 중에도 안정화되어야 한다")
        XCTAssertGreaterThan(out, 5.0, """
            다이브 중 진입한 세션에서는 실수심을 surface offset으로 흡수하면 안 된다 —
            12 m가 0 m 근처로 읽히면 감압 계산이 통째로 무너진다.
            """)
    }

    /// G3 — 보간 틱만으로는 안정화되지 않는다(같은 rawDepth 반복은 새 증거가 아니다).
    func testG3_interpolationTicksAloneNeverStabilize() {
        let filter = DepthFilter()
        filter.setDiveMode(true)
        for _ in 0..<200 {
            _ = filter.update(rawDepth: 12.0, dt: 0.1, isNewSensorSample: false, sensorSampleDt: nil)
        }
        XCTAssertFalse(filter.isAutoZeroStabilized,
                       "보간 틱은 센서 증거가 아니다 — 20초를 돌려도 안정화되면 안 된다")
    }
}
