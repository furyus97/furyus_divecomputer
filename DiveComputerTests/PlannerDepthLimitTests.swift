//
//  PlannerDepthLimitTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 42 m 비상전용/레크리에이션 한계는 **실제 계획 수심** 기준이어야 한다.
//
//  플래너의 42 m 경고·depthAlert·planHasError·헤더 문구 네 곳이 모두 `rdp.tableDepth`
//  (= EAD로 환산한 조회 열)를 검사했다. 나이트록스는 EAD가 항상 실제 수심보다 얕으므로
//  41~42 m 계획이 40 m 열로 내려가고, MOD가 그보다 깊은 혼합기에서는 어떤 오류도 발화하지 않았다.
//
//  실측: EAN26 42 m → EAD 38.71 m → 열 40. MOD = (1.40/0.26 − 1) × 10 = 43.85 m 이므로 42 < MOD →
//  MOD 오류도 없음. 결과적으로 슬라이더는 파란색, 히어로 카드는 초록으로 'NDL 9분'을 표시하고
//  경고 햅틱도 울리지 않는다 — 레크리에이션 한계를 넘고 RDP가 비상용으로만 규정한 42 m 다이빙이
//  '유효한 계획'으로 보인다.
//
//  뷰의 private 계산 속성은 직접 부를 수 없으므로, (a) 결함의 산술적 전제를 RDPTable로 직접 재현하고
//  (b) 소스가 실제 수심 기준을 쓰는지 고정한다.
//

import XCTest
@testable import DiveComputer

final class PlannerDepthLimitTests: XCTestCase {

    private func plannerSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/DivePlannerView.swift"),
                          encoding: .utf8)
    }

    /// EAD(m) — 플래너와 같은 산식.
    private func ead(depth: Double, o2Percent: Int) -> Double {
        (depth + 10.0) * (Double(100 - o2Percent) / 79.0) - 10.0
    }
    /// MOD(m) — ppO2 1.40 기준.
    private func mod(o2Percent: Int) -> Double {
        (1.40 / (Double(o2Percent) / 100.0) - 1.0) * 10.0
    }

    /// P1. 결함의 전제: 나이트록스에서 실제 수심과 EAD 열이 갈린다(= EAD 기준 검사는 무력화된다).
    func testP1_nitroxEADFallsBelowTheEmergencyOnlyColumn() {
        var defeated: [String] = []
        for o2 in 22...32 {
            for depth in [41.0, 42.0] {
                let eadCol = RDPTable.tableDepth(forDepthMeters: ead(depth: depth, o2Percent: o2))
                let realCol = RDPTable.tableDepth(forDepthMeters: depth)
                // MOD 오류가 대신 잡아주는 경우는 제외 — 그때는 다른 경고가 뜬다.
                guard depth <= mod(o2Percent: o2) else { continue }
                if realCol == RDPTable.emergencyOnlyDepth && eadCol != RDPTable.emergencyOnlyDepth {
                    defeated.append("EAN\(o2) \(Int(depth))m")
                }
            }
        }
        XCTAssertFalse(defeated.isEmpty,
            "전제가 성립하지 않는다 — EAD 환산이 42m 열을 우회하는 조합이 없다면 이 테스트의 근거를 재검토할 것")
        XCTAssertTrue(defeated.contains("EAN26 42m"),
            "대표 조합(EAN26 42m)이 목록에 없다: \(defeated)")
    }

    /// P2. 실제 수심 41~42 m는 언제나 비상전용 열이어야 한다(가스와 무관).
    func testP2_realDepthAlwaysMapsToTheEmergencyColumn() {
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 41.0), RDPTable.emergencyOnlyDepth)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 42.0), RDPTable.emergencyOnlyDepth)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 40.0), 40,
                       "40m는 레크리에이션 한계 안이라 비상전용이 아니다")
    }

    /// P3. 네 개의 판정 지점이 모두 실제 수심 기준으로 바뀌었는지 소스로 고정.
    func testP3_allFourCheckSitesUseTheRealPlannedDepth() throws {
        let src = try plannerSource()
        XCTAssertTrue(
            src.contains("RDPTable.tableDepth(forDepthMeters: plannedDepth) == RDPTable.emergencyOnlyDepth"),
            "실제 계획 수심 기준 판정(plannedDepthIsEmergencyOnly)이 없다")
        XCTAssertFalse(src.contains("rdp.tableDepth == RDPTable.emergencyOnlyDepth"),
            "EAD 환산 열로 비상전용을 판정하는 곳이 남아 있다 — 나이트록스에서 경고가 사라진다")
        // 주석 줄은 세지 않는다 — 설명에도 이름이 등장한다.
        let codeHits = src.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .filter { $0.contains("plannedDepthIsEmergencyOnly") }
            .count
        XCTAssertEqual(codeHits, 5,
            "판정 지점 수가 바뀌었다(선언 1 + 사용 4를 기대, 실제 \(codeHits)) — "
            + "새 사용처가 EAD 기준으로 추가됐는지 확인할 것")
    }

    /// P4. NDL 조회는 종전대로 EAD 열이어야 한다(과잉 수정 방지 — 질소 부하는 EAD가 맞다).
    func testP4_ndlLookupStillUsesTheEADColumn() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains("rdp.tableDepth"),
                      "EAD 조회 열이 통째로 사라졌다 — 나이트록스의 NDL 이득이 없어진다")
    }
}
