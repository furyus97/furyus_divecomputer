//
//  NDLStabilizerTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2차 감사 P0) 회귀 잠금: 감압 에피소드 후 NDL 표시값이 0에 영구 고착되던 문제.
//  알람 입력이 이 표시값이라(DiveCoreEngine: ndl: displayedNDL) 고착은 곧 NDL-CRITICAL 알람의
//  영구 고착을 의미했다. 규칙: 감소는 즉시, 증가·∞ 복귀는 5샘플(≈5초) 연속일 때만.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class NDLStabilizerTests: XCTestCase {

    private func feed(_ s: NDLStabilizer, _ values: [Int], depth: Double = 20) {
        for v in values { s.update(rawNDL: v, isDiving: true, depth: depth) }
    }

    func testStartsUnlimited() async {
        let s = NDLStabilizer()
        XCTAssertEqual(s.displayedNDL, 99)
    }

    func testDecreaseIsImmediate() async {
        let s = NDLStabilizer()
        feed(s, [30])
        XCTAssertEqual(s.displayedNDL, 30, "∞ → 유한값은 즉시 반영")
        feed(s, [12])
        XCTAssertEqual(s.displayedNDL, 12, "감소는 1샘플로 즉시 반영(안전 우선)")
        feed(s, [0])
        XCTAssertEqual(s.displayedNDL, 0)
    }

    func testIncreaseRequiresFullWindow() async {
        let s = NDLStabilizer()
        feed(s, [10])
        XCTAssertEqual(s.displayedNDL, 10)
        // 4샘플만 상승 → 아직 유지
        feed(s, [20, 20, 20, 20])
        XCTAssertEqual(s.displayedNDL, 10, "창이 다 차기 전에는 증가 억제")
        feed(s, [20])
        XCTAssertEqual(s.displayedNDL, 20, "5샘플 연속 상승에서만 증가 허용")
    }

    /// 핵심 회귀: 감압으로 0까지 내려간 뒤 엔진이 무제한(99)을 돌려주면 표시도 회복해야 한다.
    func testRecoversToUnlimitedAfterDecoEpisode() async {
        let s = NDLStabilizer()
        feed(s, [20, 8, 3, 0, 0, 0])
        XCTAssertEqual(s.displayedNDL, 0, "감압 진입: 0 표시")

        // 감압 해소 → 엔진 raw NDL = 99(무제한). 5초(5샘플) 연속이면 ∞ 복귀.
        feed(s, [99, 99, 99, 99])
        XCTAssertEqual(s.displayedNDL, 0, "4샘플로는 아직 복귀하지 않음(히스테리시스)")
        feed(s, [99])
        XCTAssertEqual(s.displayedNDL, 99, "5샘플 연속 무제한이면 ∞ 복귀 — 구 버전은 0에 영구 고착했다")
    }

    /// 무제한 사이에 유한값이 섞이면 즉시 그 값으로 내려간다(위험 방향 지연 없음).
    func testFiniteSampleAmongUnlimitedDropsImmediately() async {
        let s = NDLStabilizer()
        feed(s, [99, 99, 99, 99, 99])
        XCTAssertEqual(s.displayedNDL, 99)
        feed(s, [4])
        XCTAssertEqual(s.displayedNDL, 4)
    }

    func testSurfaceResetsToUnlimited() async {
        let s = NDLStabilizer()
        feed(s, [5, 5, 5])
        XCTAssertEqual(s.displayedNDL, 5)
        s.update(rawNDL: 5, isDiving: false, depth: 0)
        XCTAssertEqual(s.displayedNDL, 99, "다이브 종료/수면에서 리셋")
    }
}
