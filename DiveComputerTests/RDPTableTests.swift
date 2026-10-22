//
//  RDPTableTests.swift
//  DiveComputerTests
//
//  Regression lock for the PADI RDP (metric) table data + lookup rules that drive the iPhone
//  dive planner (v1.1.7). Values below are the published RDP values divers are trained on —
//  if any of these change, the planner no longer "matches the table" and user trust is gone.
//
//  Covers: NDL per depth, Table 1 group lookup with round-up, Table 2 surface-interval credit
//  (incl. the beyond-table "no residual" case and the W/X · Y/Z minimum-interval rules),
//  Table 3 RNT/ABT consistency (RNT + ABT == NDL, RNT == Table 1 minutes), safety-stop rule,
//  EAD conversion, and end-to-end evaluate() for single + repetitive plans.
//

import XCTest
@testable import DiveComputer

final class RDPTableTests: XCTestCase {

    // MARK: - Table 1 — NDL & pressure groups

    func testNoDecompressionLimits_matchPublishedRDP() {
        let expected: [Int: Int] = [10: 219, 12: 147, 14: 98, 16: 72, 18: 56, 20: 45,
                                    22: 37, 25: 29, 30: 20, 35: 14, 40: 9, 42: 8]
        for (depth, ndl) in expected {
            XCTAssertEqual(RDPTable.ndl(tableDepth: depth), ndl, "NDL at \(depth) m")
        }
    }

    func testTable1_columnsAreMonotonicAndLetterOrdered() {
        for depth in RDPTable.depths {
            let col = RDPTable.table1[depth]!
            for i in 1..<col.count {
                XCTAssertGreaterThan(col[i].minutes, col[i - 1].minutes, "\(depth) m minutes not increasing at \(i)")
                XCTAssertGreaterThan(col[i].group.asciiValue!, col[i - 1].group.asciiValue!, "\(depth) m groups not ordered at \(i)")
            }
        }
    }

    func testPressureGroup_roundsTimeUp() {
        // 18 m: O=39, P=41, Q=43 → 40 min rounds up to P, 42 → Q, 39 exact → O
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 18, bottomTimeMinutes: 40), "P")
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 18, bottomTimeMinutes: 42), "Q")
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 18, bottomTimeMinutes: 39), "O")
        // 18 m NDL 56 = W; 57 exceeds
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 18, bottomTimeMinutes: 56), "W")
        XCTAssertNil(RDPTable.pressureGroup(tableDepth: 18, bottomTimeMinutes: 57))
        // 40 m column has gaps (no A, no D): 7 min → E
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 40, bottomTimeMinutes: 7), "E")
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 40, bottomTimeMinutes: 1), "B")
        // 10 m: tiny bottom time → A
        XCTAssertEqual(RDPTable.pressureGroup(tableDepth: 10, bottomTimeMinutes: 1), "A")
    }

    func testTableDepth_roundsUpAndCapsAt42() {
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 5), 10)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 10), 10)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 10.1), 12)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 19), 20)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 23), 25)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: 41), 42)
        XCTAssertNil(RDPTable.tableDepth(forDepthMeters: 42.5))
    }

    // MARK: - Table 2 — surface interval credit

    func testSurfaceInterval_rowsAreContiguousDownToA() {
        for (start, row) in RDPTable.table2 {
            XCTAssertEqual(row.first?.group, start, "row \(start) must start at itself")
            XCTAssertEqual(row.first?.minMinutes, 0)
            XCTAssertEqual(row.last?.group, "A")
            for i in 1..<row.count {
                XCTAssertEqual(row[i].minMinutes, row[i - 1].maxMinutes + 1, "row \(start) gap at \(row[i].group)")
            }
            // The A cell is always 3 h wide (3 more hours in A → no residual nitrogen)
            XCTAssertEqual(row.last!.maxMinutes - row.last!.minMinutes, 180, "row \(start) A width")
        }
        XCTAssertEqual(RDPTable.table2.count, 26)
    }

    func testSurfaceInterval_textbookValues() {
        // Z → A needs 3:00; A stays A up to 3:00; beyond table → nil (no residual)
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 180, from: "Z"), "A")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 179, from: "Z"), "B")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 360, from: "Z"), "A")
        XCTAssertNil(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 361, from: "Z"))
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 0, from: "A"), "A")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 180, from: "A"), "A")
        XCTAssertNil(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 181, from: "A"))
        // P + 1:00 → E (P row: E = 1:00–1:07), P + 0:59 → F
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 60, from: "P"), "E")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 59, from: "P"), "F")
        // K row boundary C/B at 1:16 / 1:17
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 76, from: "K"), "C")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 77, from: "K"), "B")
        // B → A after 0:48
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 48, from: "B"), "A")
        XCTAssertEqual(RDPTable.pressureGroup(afterSurfaceIntervalMinutes: 47, from: "B"), "B")
    }

    func testMinimumSurfaceIntervalRules() {
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "W"), 60)
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "X"), 60)
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "Y"), 180)
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "Z"), 180)
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "V"), 0)
        XCTAssertEqual(RDPTable.minimumSurfaceInterval(afterGroup: "A"), 0)
    }

    // MARK: - Table 3 — residual nitrogen

    func testTable3_consistentWithTable1AndNDL() {
        for (depth, rows) in RDPTable.table3 {
            let ndl = RDPTable.ndl(tableDepth: depth)!
            let t1 = RDPTable.table1[depth]!
            for r in rows {
                XCTAssertEqual(r.rnt + r.abt, ndl, "\(depth) m \(r.group): RNT+ABT must equal NDL")
                if let t1Entry = t1.first(where: { $0.group == r.group }) {
                    XCTAssertEqual(t1Entry.minutes, r.rnt, "\(depth) m \(r.group): RNT must equal Table 1 minutes")
                }
                XCTAssertGreaterThan(r.abt, 0)
            }
        }
        // Table 3 has no 42 m column (no repetitive dives to 42 m)
        XCTAssertNil(RDPTable.table3[42])
        XCTAssertNotNil(RDPTable.table3[40])
    }

    func testResidual_textbookValues() {
        // 18 m, group E → RNT 18 / ABT 38 ; group K → 30 / 26
        XCTAssertEqual(RDPTable.residual(tableDepth: 18, group: "E"), RDPTable.ResidualEntry(group: "E", rnt: 18, abt: 38))
        XCTAssertEqual(RDPTable.residual(tableDepth: 18, group: "K"), RDPTable.ResidualEntry(group: "K", rnt: 30, abt: 26))
        // 30 m group L → 17 / 3; group M is not tabulated (no repetitive dive)
        XCTAssertEqual(RDPTable.residual(tableDepth: 30, group: "L"), RDPTable.ResidualEntry(group: "L", rnt: 17, abt: 3))
        XCTAssertNil(RDPTable.residual(tableDepth: 30, group: "M"))
        // 40 m: only A/B tabulated
        XCTAssertEqual(RDPTable.residual(tableDepth: 40, group: "B"), RDPTable.ResidualEntry(group: "B", rnt: 5, abt: 4))
        XCTAssertNil(RDPTable.residual(tableDepth: 40, group: "C"))
    }

    // MARK: - Safety stop rule

    func testSafetyStopRule() {
        // 18 m NDL group W: U, V, W require; T does not
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "W"))
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "V"))
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "U"))
        XCTAssertFalse(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "T"))
        XCTAssertFalse(RDPTable.safetyStopRequired(tableDepth: 18, endGroup: "A"))
        // 30 m and deeper: always
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 30, endGroup: "A"))
        XCTAssertTrue(RDPTable.safetyStopRequired(tableDepth: 40, endGroup: nil))
    }

    // MARK: - EAD

    func testEquivalentAirDepth() {
        // EAN32 at 30 m → 24.4 m (rounds up to the 25 m column → NDL 29)
        let ead = RDPTable.equivalentAirDepth(depthMeters: 30, fO2: 0.32)
        XCTAssertEqual(ead, 24.43, accuracy: 0.01)
        XCTAssertEqual(RDPTable.tableDepth(forDepthMeters: ead), 25)
        // Air → identity
        XCTAssertEqual(RDPTable.equivalentAirDepth(depthMeters: 18, fO2: 0.21), 18, accuracy: 0.001)
        // EAN36 at 20 m → 14.3 m
        XCTAssertEqual(RDPTable.equivalentAirDepth(depthMeters: 20, fO2: 0.36), 14.30, accuracy: 0.01)
    }

    // MARK: - evaluate(): single dive

    func testEvaluate_singleDive() {
        let r = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 40, previous: nil)
        XCTAssertEqual(r.tableDepth, 18)
        XCTAssertEqual(r.tableNDL, 56)
        XCTAssertEqual(r.allowedBottomTime, 56)
        XCTAssertEqual(r.endGroup, "P")
        XCTAssertEqual(r.totalBottomTime, 40)
        XCTAssertFalse(r.exceedsNDL)
        XCTAssertFalse(r.safetyStopRequired)
        XCTAssertNil(r.residualNitrogenTime)
    }

    func testEvaluate_singleDive_exceedsNDL() {
        let r = RDPTable.evaluate(depthMeters: 21, bottomTimeMinutes: 40, previous: nil)   // → 22 m column, NDL 37
        XCTAssertEqual(r.tableDepth, 22)
        XCTAssertTrue(r.exceedsNDL)
        XCTAssertEqual(r.overrunMinutes, 3)
        XCTAssertNil(r.endGroup)
    }

    func testEvaluate_depthBeyondTable() {
        let r = RDPTable.evaluate(depthMeters: 45, bottomTimeMinutes: 5, previous: nil)
        XCTAssertNil(r.tableDepth)
        XCTAssertFalse(r.isEvaluable)
    }

    // MARK: - evaluate(): repetitive dive

    func testEvaluate_repetitive_textbook() {
        // Dive 1: 18 m / 40 min → P. SI 1:00 → E. Dive 2: 18 m → RNT 18, ABT 38. Plan 30 min → TBT 48 → S.
        let prev = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 40, surfaceIntervalMinutes: 60)
        let r = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 30, previous: prev)
        XCTAssertEqual(r.previousEndGroup, "P")
        XCTAssertEqual(r.groupAfterInterval, "E")
        XCTAssertEqual(r.residualNitrogenTime, 18)
        XCTAssertEqual(r.allowedBottomTime, 38)
        XCTAssertEqual(r.totalBottomTime, 48)
        XCTAssertEqual(r.endGroup, "S")
        XCTAssertFalse(r.exceedsNDL)
        XCTAssertNil(r.minimumSurfaceIntervalViolation)
        XCTAssertFalse(r.noResidualAfterInterval)
    }

    func testEvaluate_repetitive_exceedsAdjustedNDL() {
        let prev = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 40, surfaceIntervalMinutes: 60)
        let r = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 40, previous: prev)   // ABT 38
        XCTAssertTrue(r.exceedsNDL)
        XCTAssertEqual(r.overrunMinutes, 2)
        XCTAssertNil(r.endGroup)
    }

    func testEvaluate_repetitive_minimumSurfaceIntervalViolation() {
        // Dive 1: 18 m / 56 min → W → needs 1 h SI. 30 min SI → violation (60 required).
        let prev = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 56, surfaceIntervalMinutes: 30)
        let r = RDPTable.evaluate(depthMeters: 12, bottomTimeMinutes: 20, previous: prev)
        XCTAssertEqual(r.previousEndGroup, "W")
        XCTAssertEqual(r.minimumSurfaceIntervalViolation, 60)
    }

    func testEvaluate_repetitive_noResidualAfterLongInterval() {
        // P + 6 h → beyond table → no residual → evaluated as a single dive
        let prev = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 40, surfaceIntervalMinutes: 360)
        let r = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 40, previous: prev)
        XCTAssertTrue(r.noResidualAfterInterval)
        XCTAssertNil(r.residualNitrogenTime)
        XCTAssertEqual(r.allowedBottomTime, 56)
        XCTAssertEqual(r.endGroup, "P")
    }

    func testEvaluate_repetitive_notPermittedCellAndDepthLimit() {
        // 30 m repetitive with group M → no Table 3 cell → not permitted
        // Dive 1: 22 m / 34 min → Q; SI 0:18 → Q row: M = 0:17–0:20 → M
        let prev = RDPTable.PreviousDive(depthMeters: 22, bottomTimeMinutes: 34, surfaceIntervalMinutes: 18)
        let r = RDPTable.evaluate(depthMeters: 30, bottomTimeMinutes: 5, previous: prev)
        XCTAssertEqual(r.previousEndGroup, "Q")
        XCTAssertEqual(r.groupAfterInterval, "M")
        XCTAssertTrue(r.repetitiveNotPermitted)
        XCTAssertNil(r.allowedBottomTime)
        // Repetitive to 42 m is never permitted (Table 3 ends at 40 m)
        let prev2 = RDPTable.PreviousDive(depthMeters: 10, bottomTimeMinutes: 10, surfaceIntervalMinutes: 60)
        let r2 = RDPTable.evaluate(depthMeters: 41, bottomTimeMinutes: 5, previous: prev2)
        XCTAssertTrue(r2.repetitiveNotPermitted)
        XCTAssertTrue(r2.repetitiveDepthBeyondTable)
    }

    func testEvaluate_continuousDive_underTenMinuteInterval() {
        // SI < 10 min → one continuous dive: 18 m/30 min + 5 min SI + 20 m/10 min → 20 m column, 40 min combined → R (40)
        let prev = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 30, surfaceIntervalMinutes: 5)
        let r = RDPTable.evaluate(depthMeters: 20, bottomTimeMinutes: 10, previous: prev)
        XCTAssertTrue(r.treatedAsContinuousDive)
        XCTAssertEqual(r.tableDepth, 20)
        XCTAssertEqual(r.totalBottomTime, 40)
        XCTAssertEqual(r.allowedBottomTime, 15)          // 45 NDL − 30 already used
        XCTAssertEqual(r.endGroup, "R")
        XCTAssertFalse(r.exceedsNDL)
        // Exactly 10 min is a normal repetitive dive
        let prev2 = RDPTable.PreviousDive(depthMeters: 18, bottomTimeMinutes: 30, surfaceIntervalMinutes: 10)
        XCTAssertFalse(RDPTable.evaluate(depthMeters: 20, bottomTimeMinutes: 10, previous: prev2).treatedAsContinuousDive)
    }

    func testEvaluate_continuousDive_overrunUsesCombinedTotal() {
        // v1.1.7 (감사 P1): 이전 다이빙만으로 이미 NDL을 넘긴 연속 다이빙 — allowed 클램프(0)가 초과분을
        // 삼켜 '≤5분' 완화 규칙이 표시되던 문제. 20 m NDL 45: 48+5 = 53 → 초과 8분(>5 → 강한 비상 규칙).
        let prev = RDPTable.PreviousDive(depthMeters: 20, bottomTimeMinutes: 48, surfaceIntervalMinutes: 5)
        let r = RDPTable.evaluate(depthMeters: 20, bottomTimeMinutes: 5, previous: prev)
        XCTAssertTrue(r.treatedAsContinuousDive)
        XCTAssertEqual(r.allowedBottomTime, 0)
        XCTAssertTrue(r.exceedsNDL)
        XCTAssertEqual(r.overrunMinutes, 8, "overrun must be combined(53) - NDL(45), not planned - allowed")
    }

    func testEvaluate_repetitive_previousExceedsNDL() {
        let prev = RDPTable.PreviousDive(depthMeters: 30, bottomTimeMinutes: 25, surfaceIntervalMinutes: 60)   // > 20 NDL
        let r = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 20, previous: prev)
        XCTAssertTrue(r.previousDiveExceedsNDL)
        XCTAssertNil(r.allowedBottomTime)
        XCTAssertFalse(r.isEvaluable)
    }
}
