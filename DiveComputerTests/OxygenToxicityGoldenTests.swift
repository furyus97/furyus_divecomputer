//
//  OxygenToxicityGoldenTests.swift
//  DiveComputerTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — 아이폰 사본의 **골든 값**(워치 OxygenToxicityGoldenTests와 같은 표).
//  아이폰은 워치 기록이 없는 로그의 CNS·OTU를 이 사본으로 다시 계산한다 — 두 사본이 같은 숫자를 내야 같은 다이브의
//  '기록값'과 '계산값'이 일치한다(소스 동일성은 OxygenToxicityParityTests).
//
//  고정하는 것: ppO₂ 구간(< 0.5 둘 다 0 / 0.5~0.6 OTU만 / 0.6~1.6 표 / > 1.6 CNS는 1.6 bar 줄의 속도 + 모델 범위 초과),
//  OTU 지수 0.83(5/6이면 어긋난다), 수면 반감기 90분(모델링 가정), 로그 상세의 '모델 범위 초과' 판정과 각주.
//

import XCTest
@testable import DiveComputer

final class OxygenToxicityGoldenTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    /// (ppO₂ bar, 분, 기대 CNS %, 기대 OTU, 모델 범위 초과) — 워치 표와 같다.
    private let golden: [(Double, Double, Double, Double, Bool)] = [
        (0.21, 60, 0, 0, false),
        (0.45, 600, 0, 0, false),
        (0.50, 600, 0, 0, false),
        (0.55, 60, 0, 8.874650329009246, false),
        (0.60, 72, 10, 18.931603182845663, false),
        (0.84, 40, 9.66183574879227, 29.043061124947982, false),
        (1.00, 1, 100.0 / 300.0, 1, false),
        (1.28, 40, 21.50537634408602, 57.85666656230803, false),
        (1.40, 60, 40, 97.72989442625847, false),
        (1.40, 150, 100, 244.32473606564616, false),
        (1.60, 45, 100, 86.58114778644547, false),
        (1.70, 9, 20, 18.613062689131816, true),
        (2.00, 9, 20, 22.40026472632681, true),
    ]

    func testGoldenValues() {
        for (p, minutes, cns, otu, outside) in golden {
            let seconds = minutes * 60
            XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: p, seconds: seconds), cns, accuracy: 1e-9, "CNS @ \(p) bar · \(minutes)분")
            XCTAssertEqual(OxygenToxicity.otuIncrement(ppO2: p, seconds: seconds), otu, accuracy: 1e-9, "OTU @ \(p) bar · \(minutes)분")
            XCTAssertEqual(OxygenToxicity.isOutsideCNSModel(ppO2: p), outside, "모델 범위 판정 @ \(p) bar")
            // 프로파일 적산(아이폰 계산값 경로)도 같은 값이다.
            let e = OxygenToxicity.exposure(profile: [OxygenToxicity.ProfilePoint(seconds: 0, ppO2: p),
                                                      OxygenToxicity.ProfilePoint(seconds: seconds, ppO2: p)])
            XCTAssertEqual(e.cnsPercent, cns, accuracy: 1e-9)
            XCTAssertEqual(e.otu, otu, accuracy: 1e-9)
            XCTAssertEqual(e.exceededModelRange, outside)
        }
    }

    func testOtuExponentIsPointEightThreeNotFiveSixths() {
        XCTAssertEqual(OxygenToxicity.otuExponent, 0.83, "오너 결정: 0.83 유지(5/6으로 바꾸지 않는다)")
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.4), 1.6288315737709744, accuracy: 1e-12)
        XCTAssertNotEqual(OxygenToxicity.otuPerMinute(ppO2: 1.4), pow(1.8, 5.0 / 6.0), accuracy: 1e-6)
        XCTAssertEqual(OxygenToxicity.cnsHalfLifeMinutes, 90, "수면 배출 반감기 90분 — 모델링 가정")
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(100, seconds: 90 * 60), 50, accuracy: 1e-12)
    }

    // MARK: - 로그 상세의 '모델 범위 초과'

    private func log(o2: Int, depth: Double, minutes: Int) -> DiveLog {
        let tank = TankConfig(tankType: o2 == 21 ? .air : .nitrox, volumeLiters: 12, startBar: 200, oxygenPercent: o2)
        var l = DiveLog(date: Date(timeIntervalSince1970: 1_900_000_000), maxDepth: depth, avgDepth: depth,
                        duration: TimeInterval(minutes * 60), avgSAC: 15, startBar: 200, endBar: 60, tankConfig: tank, diveMode: .scuba)
        l.routeSamples = stride(from: 0, through: minutes * 60, by: 1).map {
            DiveRouteSample(t: $0, heading: 0, depth: depth, dx: 0, dy: 0, activity: 0)
        }
        return l
    }

    func testCalculatedValuesFlagTheModelRangeAndCountAtTheOnePointSixRate() {
        let deep = LogOxygenExposure.resolve(log(o2: 40, depth: 32, minutes: 9))   // (1 + 3.2) × 0.40 = 1.68 bar
        XCTAssertEqual(deep?.source, .calculated)
        XCTAssertEqual(deep?.modelRangeExceeded, true, "1.68 bar 프로파일이 모델 범위 초과로 표시되지 않는다")
        XCTAssertEqual(deep?.cnsPercent ?? 0, 20, accuracy: 1e-6, "1.6 bar 위를 외삽했다 — 1.6 bar 줄의 속도(9/45)여야 한다")

        let inside = LogOxygenExposure.resolve(log(o2: 32, depth: 30, minutes: 40))
        XCTAssertEqual(inside?.modelRangeExceeded, false)
    }

    func testRecordedValuesCarryTheWatchFlag() {
        var l = log(o2: 32, depth: 30, minutes: 10)
        l.cnsPercent = 55
        l.otu = 30
        l.o2ModelRangeExceeded = true
        XCTAssertEqual(LogOxygenExposure.resolve(l), .init(cnsPercent: 55, otu: 30, source: .recorded, modelRangeExceeded: true))
        l.o2ModelRangeExceeded = nil
        XCTAssertEqual(LogOxygenExposure.resolve(l)?.modelRangeExceeded, false, "옛 기록(키 없음)은 초과 없음")
    }

    func testTheDetailDrawsTheModelRangeNote() throws {
        let view = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/LogOxygenExposure.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains("if let resolved, resolved.modelRangeExceeded {"), "로그 상세가 모델 범위 초과를 밝히지 않는다")
        XCTAssertTrue(view.contains("\"log.o2.model_range_exceeded\".localized"))
    }
}
