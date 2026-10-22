//
//  OxygenToxicityParityTests.swift
//  DiveComputerTests
//
//  v2.2 (lane B) — 산소 노출 모델의 두 사본(워치·아이폰)이 갈라지지 않게 고정한다.
//
//  워치는 이 모델로 다이브 중 CNS/OTU를 적산해 로그에 싣고, 아이폰은 워치 기록이 없는 로그를 같은 모델로 다시 계산한다.
//  두 사본이 다르면 같은 다이브가 '기록값'과 '계산값'에서 다른 숫자를 말한다. NoFlyEngine처럼 사본을 유지하되, 이쪽은
//  MIRROR-BEGIN 줄 이후를 **글자 하나까지** 같게 둔다(머리말만 다르다). 컴파일러가 잡을 수 없는 관계라 소스를 비교한다.
//

import XCTest
@testable import DiveComputer

final class OxygenToxicityParityTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func mirroredBody(_ rel: String) throws -> String {
        let src = try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
        let lines = src.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("// MIRROR-BEGIN") }, "\(rel)에 MIRROR-BEGIN 줄이 없다")
        return lines[start...].joined(separator: "\n")
    }

    func testBothCopiesAreIdenticalFromTheMirrorMarkerOn() throws {
        let phone = try mirroredBody("DiveComputer/OxygenToxicity.swift")
        let watch = try mirroredBody("watch Watch App/OxygenToxicity.swift")
        XCTAssertGreaterThan(phone.count, 2000, "미러 본문을 제대로 잘라내지 못했다")
        if phone != watch {
            let p = phone.components(separatedBy: "\n"), w = watch.components(separatedBy: "\n")
            let firstDiff = zip(p, w).enumerated().first { $0.element.0 != $0.element.1 }
            XCTFail("""
                OxygenToxicity 두 사본이 갈라졌다 — 한쪽만 고치면 같은 다이브의 기록값과 계산값이 달라진다. \
                첫 차이(미러 본문 \(firstDiff.map { "\($0.offset + 1)" } ?? "끝")번째 줄): \
                아이폰 '\(firstDiff?.element.0 ?? "(끝)")' / 워치 '\(firstDiff?.element.1 ?? "(끝)")'
                """)
        }
    }

    /// 아이폰 사본도 같은 정확값을 낸다(런타임 확인 — 워치 쪽 전체 표는 OxygenToxicityTests가 고정한다).
    func testPhoneCopyReproducesThePinnedValues() {
        XCTAssertEqual(OxygenToxicity.noaaSingleExposureLimits.count, 15)
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 1.4) ?? -1, 150, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 1.28) ?? -1, 186, accuracy: 1e-9)
        // v2.2 (cns 레인) — **의도적으로 바꾼 고정값**(오너 결정 2026-09-27 §3): 0.6 미만은 CNS 0(종전 0.55 → 720분),
        //   1.6 위는 1.6 bar 줄의 45분(종전 1.62 → 29.8분 외삽).
        XCTAssertNil(OxygenToxicity.cnsLimitMinutes(ppO2: 0.55))
        XCTAssertNil(OxygenToxicity.cnsLimitMinutes(ppO2: 0.5))
        XCTAssertEqual(OxygenToxicity.cnsLimitMinutes(ppO2: 1.62) ?? -1, 45, accuracy: 1e-12)
        XCTAssertTrue(OxygenToxicity.isOutsideCNSModel(ppO2: 1.62))
        XCTAssertEqual(OxygenToxicity.otuPerMinute(ppO2: 1.4), 1.6288315737709744, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsAfterSurfaceInterval(50, seconds: 90 * 60), 25, accuracy: 1e-12)
        XCTAssertEqual(OxygenToxicity.cnsIncrement(ppO2: 1.6, seconds: 45 * 60), 100, accuracy: 1e-9)
    }
}
