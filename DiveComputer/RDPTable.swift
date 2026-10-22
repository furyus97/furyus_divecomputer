//
//  RDPTable.swift
//  DiveComputer
//
//  PADI Recreational Dive Planner (RDP, 미터법) — 표 데이터 + 조회 로직.
//
//  v1.1.7 (2026-08): 아이폰 플래너의 NDL 계산을 ZHL-16C+GF High 근사(18m에서 24~40분)에서
//  다이버가 교육받은 PADI RDP(18m 56분 / 30m 20분)로 교체. 사용자 혼란의 원인이었던
//  "플래너 NDL이 표와 전혀 다르다"를 해소한다. 실시간 워치 감압 엔진(ZHL-16C)은 불변 —
//  플래너는 사전 계획 참고치이며, 실제 다이빙은 다이브 컴퓨터(워치)가 권위 소스다.
//
//  표 출처: PADI RDP Table (Metric) — 1/2/3표 전체를 전사. 전사 검증:
//   · Table 1 각 수심 열이 분·그룹 모두 단조 증가, 마지막 값 = NDL
//   · Table 2 26개 시작 그룹 행 모두 구간이 빈틈·겹침 없이 연속, A 열 폭 3:00
//   · Table 3 모든 셀 RNT+ABT = 해당 수심 NDL, RNT = Table 1의 같은 그룹 분
//  조회 규칙(RDP 사용 규칙 그대로): 수심·시간은 '같거나 다음 큰 값'으로 올림, 표 밖은 불가.
//
//  ⚠️ 순수 값 타입 + static 함수만 — UI/상태 없음. DiveComputerTests/RDPTableTests가 표 고정점을 잠근다.
//

import Foundation

/// PADI RDP (미터법) 표와 조회 함수
enum RDPTable {

    // MARK: - Types

    struct Entry: Equatable {
        let minutes: Int
        let group: Character
    }
    struct SurfaceEntry: Equatable {
        let group: Character
        let minMinutes: Int
        let maxMinutes: Int
    }
    struct ResidualEntry: Equatable {
        let group: Character
        let rnt: Int   // Residual Nitrogen Time (분)
        let abt: Int   // Adjusted No-Decompression Limit / Actual Bottom Time 허용치 (분)
    }

    // 표 리터럴 가독성용 축약 생성자
    private static func E(_ m: Int, _ g: Character) -> Entry { Entry(minutes: m, group: g) }
    private static func S(_ g: Character, _ lo: Int, _ hi: Int) -> SurfaceEntry { SurfaceEntry(group: g, minMinutes: lo, maxMinutes: hi) }
    private static func R(_ g: Character, _ rnt: Int, _ abt: Int) -> ResidualEntry { ResidualEntry(group: g, rnt: rnt, abt: abt) }

    /// 표의 수심 열 (m). 42m는 비상용(RDP 주석) — 반복 다이빙 표(Table 3)에는 없음.
    static let depths: [Int] = [10, 12, 14, 16, 18, 20, 22, 25, 30, 35, 40, 42]
    /// 반복 다이빙(Table 3) 최대 수심
    static let maxRepetitiveDepth: Int = 40
    /// 비상 전용 수심 — 계획 대상 아님
    static let emergencyOnlyDepth: Int = 42
    /// 안전 정지 필수 수심 (RDP: 30m 이상 모든 다이빙)
    static let safetyStopRequiredDepth: Int = 30
    /// W/X 그룹 최소 표층 휴식 (분), Y/Z 그룹 최소 표층 휴식 (분)
    static let minSurfaceIntervalWX: Int = 60
    static let minSurfaceIntervalYZ: Int = 180
    /// 비상 감압 규칙 경계 (NDL 초과 5분)
    static let emergencyDecoShortOverrunMinutes: Int = 5
    /// 이 시간 미만의 표층 휴식은 '하나의 연속 다이빙'으로 계산 (RDP 규칙: 바텀 타임 합산 + 더 깊은 수심)
    static let continuousDiveSurfaceIntervalMinutes: Int = 10

    // MARK: - Table 1 — 무감압 한계 & 압력 그룹 (수심 m → [(분, 그룹)] 오름차순; 마지막 = NDL)
    static let table1: [Int: [Entry]] = [
        10: [E(10, "A"), E(20, "B"), E(26, "C"), E(30, "D"), E(34, "E"), E(37, "F"), E(41, "G"), E(45, "H"), E(50, "I"), E(54, "J"), E(59, "K"), E(64, "L"), E(70, "M"), E(75, "N"), E(82, "O"), E(88, "P"), E(95, "Q"), E(104, "R"), E(112, "S"), E(122, "T"), E(133, "U"), E(145, "V"), E(160, "W"), E(178, "X"), E(199, "Y"), E(219, "Z")],
        12: [E(9, "A"), E(17, "B"), E(23, "C"), E(26, "D"), E(29, "E"), E(32, "F"), E(35, "G"), E(38, "H"), E(42, "I"), E(45, "J"), E(49, "K"), E(53, "L"), E(57, "M"), E(62, "N"), E(66, "O"), E(71, "P"), E(76, "Q"), E(82, "R"), E(88, "S"), E(94, "T"), E(101, "U"), E(108, "V"), E(116, "W"), E(125, "X"), E(134, "Y"), E(147, "Z")],
        14: [E(8, "A"), E(15, "B"), E(19, "C"), E(22, "D"), E(24, "E"), E(27, "F"), E(29, "G"), E(32, "H"), E(35, "I"), E(37, "J"), E(40, "K"), E(43, "L"), E(47, "M"), E(50, "N"), E(53, "O"), E(57, "P"), E(61, "Q"), E(64, "R"), E(68, "S"), E(73, "T"), E(77, "U"), E(82, "V"), E(87, "W"), E(92, "X"), E(98, "Y")],
        16: [E(7, "A"), E(13, "B"), E(17, "C"), E(19, "D"), E(21, "E"), E(23, "F"), E(25, "G"), E(27, "H"), E(29, "I"), E(32, "J"), E(34, "K"), E(37, "L"), E(39, "M"), E(42, "N"), E(45, "O"), E(48, "P"), E(50, "Q"), E(53, "R"), E(56, "S"), E(60, "T"), E(63, "U"), E(67, "V"), E(70, "W"), E(72, "X")],
        18: [E(6, "A"), E(11, "B"), E(15, "C"), E(16, "D"), E(18, "E"), E(20, "F"), E(22, "G"), E(24, "H"), E(26, "I"), E(28, "J"), E(30, "K"), E(32, "L"), E(34, "M"), E(36, "N"), E(39, "O"), E(41, "P"), E(43, "Q"), E(46, "R"), E(48, "S"), E(51, "T"), E(53, "U"), E(55, "V"), E(56, "W")],
        20: [E(6, "A"), E(10, "B"), E(13, "C"), E(15, "D"), E(16, "E"), E(18, "F"), E(20, "G"), E(21, "H"), E(23, "I"), E(25, "J"), E(26, "K"), E(28, "L"), E(30, "M"), E(32, "N"), E(34, "O"), E(36, "P"), E(38, "Q"), E(40, "R"), E(42, "S"), E(44, "T"), E(45, "U")],
        22: [E(5, "A"), E(9, "B"), E(12, "C"), E(13, "D"), E(15, "E"), E(16, "F"), E(18, "G"), E(19, "H"), E(21, "I"), E(22, "J"), E(24, "K"), E(25, "L"), E(27, "M"), E(29, "N"), E(30, "O"), E(32, "P"), E(34, "Q"), E(36, "R"), E(37, "S")],
        25: [E(4, "A"), E(8, "B"), E(10, "C"), E(11, "D"), E(13, "E"), E(14, "F"), E(15, "G"), E(17, "H"), E(18, "I"), E(19, "J"), E(21, "K"), E(22, "L"), E(23, "M"), E(25, "N"), E(26, "O"), E(28, "P"), E(29, "Q")],
        30: [E(3, "A"), E(6, "B"), E(8, "C"), E(9, "D"), E(10, "E"), E(11, "F"), E(12, "G"), E(13, "H"), E(14, "I"), E(15, "J"), E(16, "K"), E(17, "L"), E(19, "M"), E(20, "N")],
        35: [E(3, "A"), E(5, "B"), E(7, "C"), E(8, "D"), E(9, "F"), E(10, "G"), E(11, "H"), E(12, "I"), E(13, "J"), E(14, "K")],
        40: [E(5, "B"), E(6, "C"), E(7, "E"), E(8, "F"), E(9, "G")],
        42: [E(4, "B"), E(6, "D"), E(7, "E"), E(8, "F")],
    ]

    // MARK: - Table 2 — 표층 휴식 크레딧 (시작 그룹 → [(도달 그룹, 최소 분, 최대 분)] 시작 그룹부터 A까지)
    static let table2: [Character: [SurfaceEntry]] = [
        "A": [S("A", 0, 180)],
        "B": [S("B", 0, 47), S("A", 48, 228)],
        "C": [S("C", 0, 21), S("B", 22, 69), S("A", 70, 250)],
        "D": [S("D", 0, 8), S("C", 9, 30), S("B", 31, 78), S("A", 79, 259)],
        "E": [S("E", 0, 7), S("D", 8, 16), S("C", 17, 38), S("B", 39, 87), S("A", 88, 268)],
        "F": [S("F", 0, 7), S("E", 8, 15), S("D", 16, 24), S("C", 25, 46), S("B", 47, 94), S("A", 95, 275)],
        "G": [S("G", 0, 6), S("F", 7, 13), S("E", 14, 22), S("D", 23, 31), S("C", 32, 53), S("B", 54, 101), S("A", 102, 282)],
        "H": [S("H", 0, 5), S("G", 6, 12), S("F", 13, 20), S("E", 21, 28), S("D", 29, 37), S("C", 38, 59), S("B", 60, 107), S("A", 108, 288)],
        "I": [S("I", 0, 5), S("H", 6, 11), S("G", 12, 18), S("F", 19, 26), S("E", 27, 34), S("D", 35, 43), S("C", 44, 65), S("B", 66, 113), S("A", 114, 294)],
        "J": [S("J", 0, 5), S("I", 6, 11), S("H", 12, 17), S("G", 18, 24), S("F", 25, 31), S("E", 32, 40), S("D", 41, 49), S("C", 50, 71), S("B", 72, 119), S("A", 120, 300)],
        "K": [S("K", 0, 4), S("J", 5, 10), S("I", 11, 16), S("H", 17, 22), S("G", 23, 29), S("F", 30, 37), S("E", 38, 45), S("D", 46, 54), S("C", 55, 76), S("B", 77, 124), S("A", 125, 305)],
        "L": [S("L", 0, 4), S("K", 5, 9), S("J", 10, 15), S("I", 16, 21), S("H", 22, 27), S("G", 28, 34), S("F", 35, 42), S("E", 43, 50), S("D", 51, 59), S("C", 60, 81), S("B", 82, 129), S("A", 130, 310)],
        "M": [S("M", 0, 4), S("L", 5, 9), S("K", 10, 14), S("J", 15, 19), S("I", 20, 25), S("H", 26, 32), S("G", 33, 39), S("F", 40, 46), S("E", 47, 55), S("D", 56, 64), S("C", 65, 85), S("B", 86, 134), S("A", 135, 315)],
        "N": [S("N", 0, 3), S("M", 4, 8), S("L", 9, 13), S("K", 14, 18), S("J", 19, 24), S("I", 25, 30), S("H", 31, 36), S("G", 37, 43), S("F", 44, 51), S("E", 52, 59), S("D", 60, 68), S("C", 69, 90), S("B", 91, 138), S("A", 139, 319)],
        "O": [S("O", 0, 3), S("N", 4, 8), S("M", 9, 12), S("L", 13, 17), S("K", 18, 23), S("J", 24, 28), S("I", 29, 34), S("H", 35, 41), S("G", 42, 47), S("F", 48, 55), S("E", 56, 63), S("D", 64, 72), S("C", 73, 94), S("B", 95, 143), S("A", 144, 324)],
        "P": [S("P", 0, 3), S("O", 4, 7), S("N", 8, 12), S("M", 13, 16), S("L", 17, 21), S("K", 22, 27), S("J", 28, 32), S("I", 33, 38), S("H", 39, 45), S("G", 46, 51), S("F", 52, 59), S("E", 60, 67), S("D", 68, 76), S("C", 77, 98), S("B", 99, 147), S("A", 148, 328)],
        "Q": [S("Q", 0, 3), S("P", 4, 7), S("O", 8, 11), S("N", 12, 16), S("M", 17, 20), S("L", 21, 25), S("K", 26, 30), S("J", 31, 36), S("I", 37, 42), S("H", 43, 48), S("G", 49, 55), S("F", 56, 63), S("E", 64, 71), S("D", 72, 80), S("C", 81, 102), S("B", 103, 150), S("A", 151, 331)],
        "R": [S("R", 0, 3), S("Q", 4, 7), S("P", 8, 11), S("O", 12, 15), S("N", 16, 19), S("M", 20, 24), S("L", 25, 29), S("K", 30, 34), S("J", 35, 40), S("I", 41, 46), S("H", 47, 52), S("G", 53, 59), S("F", 60, 67), S("E", 68, 75), S("D", 76, 84), S("C", 85, 106), S("B", 107, 154), S("A", 155, 335)],
        "S": [S("S", 0, 3), S("R", 4, 6), S("Q", 7, 10), S("P", 11, 14), S("O", 15, 18), S("N", 19, 23), S("M", 24, 27), S("L", 28, 32), S("K", 33, 38), S("J", 39, 43), S("I", 44, 49), S("H", 50, 56), S("G", 57, 63), S("F", 64, 70), S("E", 71, 78), S("D", 79, 87), S("C", 88, 109), S("B", 110, 158), S("A", 159, 339)],
        "T": [S("T", 0, 2), S("S", 3, 6), S("R", 7, 10), S("Q", 11, 13), S("P", 14, 17), S("O", 18, 22), S("N", 23, 26), S("M", 27, 31), S("L", 32, 36), S("K", 37, 41), S("J", 42, 47), S("I", 48, 53), S("H", 54, 59), S("G", 60, 66), S("F", 67, 73), S("E", 74, 82), S("D", 83, 91), S("C", 92, 113), S("B", 114, 161), S("A", 162, 342)],
        "U": [S("U", 0, 2), S("T", 3, 6), S("S", 7, 9), S("R", 10, 13), S("Q", 14, 17), S("P", 18, 21), S("O", 22, 25), S("N", 26, 29), S("M", 30, 34), S("L", 35, 39), S("K", 40, 44), S("J", 45, 50), S("I", 51, 56), S("H", 57, 62), S("G", 63, 69), S("F", 70, 77), S("E", 78, 85), S("D", 86, 94), S("C", 95, 116), S("B", 117, 164), S("A", 165, 345)],
        "V": [S("V", 0, 2), S("U", 3, 5), S("T", 6, 9), S("S", 10, 12), S("R", 13, 16), S("Q", 17, 20), S("P", 21, 24), S("O", 25, 28), S("N", 29, 33), S("M", 34, 37), S("L", 38, 42), S("K", 43, 47), S("J", 48, 53), S("I", 54, 59), S("H", 60, 65), S("G", 66, 72), S("F", 73, 80), S("E", 81, 88), S("D", 89, 97), S("C", 98, 119), S("B", 120, 167), S("A", 168, 348)],
        "W": [S("W", 0, 2), S("V", 3, 5), S("U", 6, 8), S("T", 9, 12), S("S", 13, 15), S("R", 16, 19), S("Q", 20, 23), S("P", 24, 27), S("O", 28, 31), S("N", 32, 36), S("M", 37, 40), S("L", 41, 45), S("K", 46, 50), S("J", 51, 56), S("I", 57, 62), S("H", 63, 68), S("G", 69, 75), S("F", 76, 83), S("E", 84, 91), S("D", 92, 100), S("C", 101, 122), S("B", 123, 170), S("A", 171, 351)],
        "X": [S("X", 0, 2), S("W", 3, 5), S("V", 6, 8), S("U", 9, 11), S("T", 12, 15), S("S", 16, 18), S("R", 19, 22), S("Q", 23, 26), S("P", 27, 30), S("O", 31, 34), S("N", 35, 39), S("M", 40, 43), S("L", 44, 48), S("K", 49, 53), S("J", 54, 59), S("I", 60, 65), S("H", 66, 71), S("G", 72, 78), S("F", 79, 86), S("E", 87, 94), S("D", 95, 103), S("C", 104, 125), S("B", 126, 173), S("A", 174, 354)],
        "Y": [S("Y", 0, 2), S("X", 3, 5), S("W", 6, 8), S("V", 9, 11), S("U", 12, 14), S("T", 15, 18), S("S", 19, 21), S("R", 22, 25), S("Q", 26, 29), S("P", 30, 33), S("O", 34, 37), S("N", 38, 41), S("M", 42, 46), S("L", 47, 51), S("K", 52, 56), S("J", 57, 62), S("I", 63, 68), S("H", 69, 74), S("G", 75, 81), S("F", 82, 89), S("E", 90, 97), S("D", 98, 106), S("C", 107, 128), S("B", 129, 176), S("A", 177, 357)],
        "Z": [S("Z", 0, 2), S("Y", 3, 5), S("X", 6, 8), S("W", 9, 11), S("V", 12, 14), S("U", 15, 17), S("T", 18, 20), S("S", 21, 24), S("R", 25, 28), S("Q", 29, 31), S("P", 32, 35), S("O", 36, 40), S("N", 41, 44), S("M", 45, 49), S("L", 50, 54), S("K", 55, 59), S("J", 60, 65), S("I", 66, 71), S("H", 72, 77), S("G", 78, 84), S("F", 85, 91), S("E", 92, 100), S("D", 101, 109), S("C", 110, 131), S("B", 132, 179), S("A", 180, 360)],
    ]

    // MARK: - Table 3 — 잔류 질소 시간(RNT) / 조정 무감압 한계(ABT) (수심 m → [(그룹, RNT, ABT)]; 없는 셀 = 반복 다이빙 불가)
    static let table3: [Int: [ResidualEntry]] = [
        10: [R("A", 10, 209), R("B", 20, 199), R("C", 26, 193), R("D", 30, 189), R("E", 34, 185), R("F", 37, 182), R("G", 41, 178), R("H", 45, 174), R("I", 50, 169), R("J", 54, 165), R("K", 59, 160), R("L", 64, 155), R("M", 70, 149), R("N", 75, 144), R("O", 82, 137), R("P", 88, 131), R("Q", 95, 124), R("R", 104, 115), R("S", 112, 107), R("T", 122, 97), R("U", 133, 86), R("V", 145, 74), R("W", 160, 59), R("X", 178, 41), R("Y", 199, 20)],
        12: [R("A", 9, 138), R("B", 17, 130), R("C", 23, 124), R("D", 26, 121), R("E", 29, 118), R("F", 32, 115), R("G", 35, 112), R("H", 38, 109), R("I", 42, 105), R("J", 45, 102), R("K", 49, 98), R("L", 53, 94), R("M", 57, 90), R("N", 62, 85), R("O", 66, 81), R("P", 71, 76), R("Q", 76, 71), R("R", 82, 65), R("S", 88, 59), R("T", 94, 53), R("U", 101, 46), R("V", 108, 39), R("W", 116, 31), R("X", 125, 22), R("Y", 134, 13)],
        14: [R("A", 8, 90), R("B", 15, 83), R("C", 19, 79), R("D", 22, 76), R("E", 24, 74), R("F", 27, 71), R("G", 29, 69), R("H", 32, 66), R("I", 35, 63), R("J", 37, 61), R("K", 40, 58), R("L", 43, 55), R("M", 47, 51), R("N", 50, 48), R("O", 53, 45), R("P", 57, 41), R("Q", 61, 37), R("R", 64, 34), R("S", 68, 30), R("T", 73, 25), R("U", 77, 21), R("V", 82, 16), R("W", 87, 11), R("X", 92, 6)],
        16: [R("A", 7, 65), R("B", 13, 59), R("C", 17, 55), R("D", 19, 53), R("E", 21, 51), R("F", 23, 49), R("G", 25, 47), R("H", 27, 45), R("I", 29, 43), R("J", 32, 40), R("K", 34, 38), R("L", 37, 35), R("M", 39, 33), R("N", 42, 30), R("O", 45, 27), R("P", 48, 24), R("Q", 50, 22), R("R", 53, 19), R("S", 56, 16), R("T", 60, 12), R("U", 63, 9), R("V", 67, 5), R("W", 70, 2)],
        18: [R("A", 6, 50), R("B", 11, 45), R("C", 15, 41), R("D", 16, 40), R("E", 18, 38), R("F", 20, 36), R("G", 22, 34), R("H", 24, 32), R("I", 26, 30), R("J", 28, 28), R("K", 30, 26), R("L", 32, 24), R("M", 34, 22), R("N", 36, 20), R("O", 39, 17), R("P", 41, 15), R("Q", 43, 13), R("R", 46, 10), R("S", 48, 8), R("T", 51, 5), R("U", 53, 3)],
        20: [R("A", 6, 39), R("B", 10, 35), R("C", 13, 32), R("D", 15, 30), R("E", 16, 29), R("F", 18, 27), R("G", 20, 25), R("H", 21, 24), R("I", 23, 22), R("J", 25, 20), R("K", 26, 19), R("L", 28, 17), R("M", 30, 15), R("N", 32, 13), R("O", 34, 11), R("P", 36, 9), R("Q", 38, 7), R("R", 40, 5), R("S", 42, 3)],
        22: [R("A", 5, 32), R("B", 9, 28), R("C", 12, 25), R("D", 13, 24), R("E", 15, 22), R("F", 16, 21), R("G", 18, 19), R("H", 19, 18), R("I", 21, 16), R("J", 22, 15), R("K", 24, 13), R("L", 25, 12), R("M", 27, 10), R("N", 29, 8), R("O", 30, 7), R("P", 32, 5), R("Q", 34, 3)],
        25: [R("A", 4, 25), R("B", 8, 21), R("C", 10, 19), R("D", 11, 18), R("E", 13, 16), R("F", 14, 15), R("G", 15, 14), R("H", 17, 12), R("I", 18, 11), R("J", 19, 10), R("K", 21, 8), R("L", 22, 7), R("M", 23, 6), R("N", 25, 4), R("O", 26, 3)],
        30: [R("A", 3, 17), R("B", 6, 14), R("C", 8, 12), R("D", 9, 11), R("E", 10, 10), R("F", 11, 9), R("G", 12, 8), R("H", 13, 7), R("I", 14, 6), R("J", 15, 5), R("K", 16, 4), R("L", 17, 3)],
        35: [R("A", 3, 11), R("B", 5, 9), R("C", 7, 7), R("D", 8, 6), R("E", 9, 5), R("F", 9, 5), R("G", 10, 4), R("H", 11, 3)],
        40: [R("A", 2, 7), R("B", 5, 4)],
    ]

    // MARK: - Lookups

    /// 실제 수심(m) → 표 수심(같거나 다음 큰 열). 표 범위(42m) 초과면 nil. 10m 미만은 10m.
    static func tableDepth(forDepthMeters depth: Double) -> Int? {
        guard depth.isFinite, depth <= Double(depths.last!) else { return nil }
        return depths.first { Double($0) >= depth }
    }

    /// 표 수심의 무감압 한계 (분)
    static func ndl(tableDepth: Int) -> Int? {
        table1[tableDepth]?.last?.minutes
    }

    /// Table 1: 표 수심 + 바텀 타임 → 종료 압력 그룹 ('같거나 다음 큰 시간'). NDL 초과 시 nil.
    static func pressureGroup(tableDepth: Int, bottomTimeMinutes: Int) -> Character? {
        guard let column = table1[tableDepth] else { return nil }
        let t = max(0, bottomTimeMinutes)
        return column.first { $0.minutes >= t }?.group
    }

    /// Table 2: 시작 그룹 + 표층 휴식(분) → 휴식 후 그룹. 표 최대 시간(A 열 상한) 초과면 nil = 잔류 질소 없음(새 다이빙으로 계획).
    static func pressureGroup(afterSurfaceIntervalMinutes si: Int, from start: Character) -> Character? {
        guard let row = table2[start] else { return nil }
        let m = max(0, si)
        return row.first { m >= $0.minMinutes && m <= $0.maxMinutes }?.group
    }

    /// 시작 그룹 → 표 최대 표층 휴식(분). 이 시간을 넘기면 잔류 질소 없음.
    static func maxTabulatedSurfaceInterval(from start: Character) -> Int? {
        table2[start]?.last?.maxMinutes
    }

    /// Table 3: 표 수심 + 휴식 후 그룹 → (RNT, ABT). 해당 셀이 없으면(표에 비어 있음 = 그 그룹으로 그 수심 반복 다이빙 불가) nil.
    static func residual(tableDepth: Int, group: Character) -> ResidualEntry? {
        table3[tableDepth]?.first { $0.group == group }
    }

    /// RDP 안전 정지 '필수' 규칙: 종료 그룹이 해당 수심 NDL의 3개 그룹 이내이거나, 수심 30m 이상.
    ///   종료 그룹이 없으면(= 표의 NDL 초과) 비상 감압 절차 대상이라 정지는 선택이 아니다.
    ///
    /// v1.1.7 (출시 감사): endGroup == nil이 `false`로 떨어져, 25m·NDL 초과 계획에서
    ///   "NDL 초과 — 비상 감압" 오류 행 바로 밑에 "안전 정지 권장"이라는 정보 톤 행이 함께 떴다.
    ///   30m 이상에서만 우연히 가려졌던 결함이다. evaluate()의 다른 '계획 불가' 경로는
    ///   모두 이미 safety: true를 넘기고 있어, 이쪽만 예외였다.
    static func safetyStopRequired(tableDepth: Int, endGroup: Character?) -> Bool {
        if tableDepth >= safetyStopRequiredDepth { return true }
        guard let endGroup else { return true }   // NDL 초과 → 비상 감압 정지 필수
        guard let column = table1[tableDepth],
              let idx = column.firstIndex(where: { $0.group == endGroup }) else { return false }
        return idx >= column.count - 3
    }

    /// 종료 그룹에 따른 RDP 최소 표층 휴식 (분): W/X → 60, Y/Z → 180, 그 외 0.
    /// ⚠️ RDP 원문은 이 규칙을 '하루 3회 이상 다이빙 계획 시'에 적용한다 — 플래너는 2회만 모델링하므로
    ///   위반을 '오류'가 아닌 '주의'로 표시한다(v1.1.7 감사 — 합법적 2회 계획을 차단하지 않기).
    static func minimumSurfaceInterval(afterGroup group: Character) -> Int {
        switch group {
        case "W", "X": return minSurfaceIntervalWX
        case "Y", "Z": return minSurfaceIntervalYZ
        default: return 0
        }
    }

    /// 등가 공기 수심 (EAD, m) — 나이트록스를 공기 표로 계획할 때. 10m = 1bar 가정(RDP 미터법과 동일).
    static func equivalentAirDepth(depthMeters: Double, fO2: Double) -> Double {
        let fN2 = max(0.0, 1.0 - fO2)
        return max(0.0, (depthMeters + 10.0) * (fN2 / 0.79) - 10.0)
    }

    // MARK: - Plan evaluation

    /// 반복 다이빙 입력 — 이전 다이빙(EAD 환산 수심·바텀 타임) + 표층 휴식
    struct PreviousDive: Equatable {
        let depthMeters: Double
        let bottomTimeMinutes: Int
        let surfaceIntervalMinutes: Int
    }

    /// 단일/반복 다이빙 계획 평가 결과 (모두 RDP 표 값 — 참고용)
    struct PlanResult: Equatable {
        /// 표 조회에 사용된 수심 열 (EAD·올림 반영). nil이면 표 범위(42m) 밖.
        let tableDepth: Int?
        /// 해당 열의 표 NDL (분)
        let tableNDL: Int?
        /// 계획 바텀 타임 (분)
        let plannedBottomTime: Int
        /// 잔류 질소 시간 RNT (반복일 때만, 분)
        let residualNitrogenTime: Int?
        /// 이번 다이빙에 허용되는 무감압 바텀 타임 — 단일이면 표 NDL, 반복이면 조정 NDL(ABT). 산출 불가면 nil.
        let allowedBottomTime: Int?
        /// 총 바텀 타임 TBT (RNT + 계획 시간; 단일이면 계획 시간)
        let totalBottomTime: Int
        /// 종료 압력 그룹 (NDL 초과/표 밖이면 nil)
        let endGroup: Character?
        /// 안전 정지 필수 여부 (RDP 규칙: NDL 3그룹 이내 또는 30m 이상)
        let safetyStopRequired: Bool
        /// 반복 다이빙인데 해당 수심·그룹 셀이 없어 불가 (또는 40m 초과)
        let repetitiveNotPermitted: Bool
        /// 반복 다이빙 수심이 40m 초과 (Table 3 범위 밖) — repetitiveNotPermitted의 세부 사유
        let repetitiveDepthBeyondTable: Bool
        /// 이전 다이빙이 표 밖/NDL 초과라 압력 그룹 산출 불가
        let previousDiveExceedsNDL: Bool
        /// 이전 다이빙 종료 그룹 / 휴식 후 그룹 (반복일 때)
        let previousEndGroup: Character?
        let groupAfterInterval: Character?
        /// 표층 휴식이 표 최대를 넘어 잔류 질소 없음 → 단일 다이빙으로 평가됨
        let noResidualAfterInterval: Bool
        /// RDP 최소 표층 휴식 위반 (W/X 1h, Y/Z 3h) — 필요한 최소 분, 위반 아니면 nil
        let minimumSurfaceIntervalViolation: Int?
        /// 표층 휴식 10분 미만 → 두 다이빙을 하나의 연속 다이빙으로 계산함(바텀 타임 합산·더 깊은 수심)
        let treatedAsContinuousDive: Bool

        /// 계획 시간이 허용 바텀 타임(NDL 또는 ABT)을 넘는가
        var exceedsNDL: Bool {
            guard let allowed = allowedBottomTime else { return false }
            return plannedBottomTime > allowed
        }
        /// NDL 초과 분 (초과 아니면 0)
        /// v1.1.7 (감사 P1): 연속 다이빙(<10분 휴식)에서는 allowed가 max(0, NDL-이전 시간)으로 클램프되므로
        ///   '계획-allowed'는 이전 다이빙만으로 이미 NDL을 넘긴 분량을 삼켜 비상 감압 규칙(≤5분/‌>5분)을
        ///   잘못 고를 수 있다 → 합산 바텀 타임 대비 열 NDL로 계산.
        var overrunMinutes: Int {
            guard let allowed = allowedBottomTime else { return 0 }
            if treatedAsContinuousDive {
                return max(0, totalBottomTime - (tableNDL ?? 0))
            }
            return max(0, plannedBottomTime - allowed)
        }
        /// 계획을 '유효'하게 평가할 수 있었는가 (표 안 + 허용치 산출)
        var isEvaluable: Bool { tableDepth != nil && allowedBottomTime != nil }
    }

    /// 계획 평가.
    /// - Parameters:
    ///   - depthMeters: 계획 수심(m) — 나이트록스면 이미 EAD로 환산된 값을 넘긴다.
    ///   - bottomTimeMinutes: 계획 바텀 타임(분)
    ///   - previous: 반복 다이빙 입력 — nil이면 단일 다이빙
    static func evaluate(depthMeters: Double, bottomTimeMinutes: Int, previous: PreviousDive?) -> PlanResult {
        let time = max(0, bottomTimeMinutes)

        func result(tableDepth td: Int?, ndl: Int?, rnt: Int?, allowed: Int?, end: Character?,
                    safety: Bool, notPermitted: Bool = false, beyondTable: Bool = false,
                    prevExceeds: Bool = false, prevEnd: Character? = nil, afterSI: Character? = nil,
                    noResidual: Bool = false, siViolation: Int? = nil, continuous: Bool = false) -> PlanResult {
            PlanResult(tableDepth: td, tableNDL: ndl, plannedBottomTime: time,
                       residualNitrogenTime: rnt, allowedBottomTime: allowed,
                       totalBottomTime: (rnt ?? 0) + time, endGroup: end,
                       safetyStopRequired: safety, repetitiveNotPermitted: notPermitted,
                       repetitiveDepthBeyondTable: beyondTable, previousDiveExceedsNDL: prevExceeds,
                       previousEndGroup: prevEnd, groupAfterInterval: afterSI,
                       noResidualAfterInterval: noResidual, minimumSurfaceIntervalViolation: siViolation,
                       treatedAsContinuousDive: continuous)
        }

        guard let td = tableDepth(forDepthMeters: depthMeters), let ndl = ndl(tableDepth: td) else {
            // 표 범위(42m) 밖 — 계획 불가
            return result(tableDepth: nil, ndl: nil, rnt: nil, allowed: nil, end: nil, safety: true)
        }

        // ── 단일 다이빙 ──
        guard let prev = previous else {
            let end = pressureGroup(tableDepth: td, bottomTimeMinutes: time)
            return result(tableDepth: td, ndl: ndl, rnt: nil, allowed: ndl, end: end,
                          safety: safetyStopRequired(tableDepth: td, endGroup: end))
        }

        // ── 표층 휴식 10분 미만: 하나의 연속 다이빙으로 계산 (RDP 규칙 — 바텀 타임 합산, 더 깊은 수심) ──
        if prev.surfaceIntervalMinutes < continuousDiveSurfaceIntervalMinutes {
            let deeper = max(depthMeters, prev.depthMeters)
            guard let ctd = tableDepth(forDepthMeters: deeper), let cndl = Self.ndl(tableDepth: ctd) else {
                return result(tableDepth: nil, ndl: nil, rnt: nil, allowed: nil, end: nil, safety: true, continuous: true)
            }
            let prevTime = max(0, prev.bottomTimeMinutes)
            let combined = prevTime + time
            let end = pressureGroup(tableDepth: ctd, bottomTimeMinutes: combined)
            // RNT 자리에 이전 바텀 타임, 허용치 = 합산 NDL − 이전 바텀 타임(음수면 0 = 이미 초과)
            return result(tableDepth: ctd, ndl: cndl, rnt: prevTime, allowed: max(0, cndl - prevTime), end: end,
                          safety: safetyStopRequired(tableDepth: ctd, endGroup: end), continuous: true)
        }

        // ── 반복 다이빙: 1차 종료 그룹 ──
        let prevEnd: Character? = tableDepth(forDepthMeters: prev.depthMeters)
            .flatMap { pressureGroup(tableDepth: $0, bottomTimeMinutes: prev.bottomTimeMinutes) }
        guard let prevEndGroup = prevEnd else {
            // 이전 다이빙이 표 밖/NDL 초과 → 그룹 산출 불가 → 계획 불가
            return result(tableDepth: td, ndl: ndl, rnt: nil, allowed: nil, end: nil, safety: true, prevExceeds: true)
        }

        // 최소 표층 휴식 규칙 (W/X 1h, Y/Z 3h)
        let minSI = minimumSurfaceInterval(afterGroup: prevEndGroup)
        let siViolation: Int? = (minSI > 0 && prev.surfaceIntervalMinutes < minSI) ? minSI : nil

        // 휴식 후 그룹 (표 최대 초과 → 잔류 질소 없음 → 단일 다이빙으로 평가)
        guard let afterSI = pressureGroup(afterSurfaceIntervalMinutes: prev.surfaceIntervalMinutes, from: prevEndGroup) else {
            let end = pressureGroup(tableDepth: td, bottomTimeMinutes: time)
            return result(tableDepth: td, ndl: ndl, rnt: nil, allowed: ndl, end: end,
                          safety: safetyStopRequired(tableDepth: td, endGroup: end),
                          prevEnd: prevEndGroup, noResidual: true, siViolation: siViolation)
        }

        // Table 3 범위(≤40m) 밖이면 반복 다이빙 계획 불가
        guard td <= maxRepetitiveDepth else {
            return result(tableDepth: td, ndl: ndl, rnt: nil, allowed: nil, end: nil, safety: true,
                          notPermitted: true, beyondTable: true, prevEnd: prevEndGroup, afterSI: afterSI,
                          siViolation: siViolation)
        }

        // Table 3 셀 없음 = 그 그룹으로 그 수심 반복 다이빙 불가
        guard let res = residual(tableDepth: td, group: afterSI) else {
            return result(tableDepth: td, ndl: ndl, rnt: nil, allowed: nil, end: nil, safety: true,
                          notPermitted: true, prevEnd: prevEndGroup, afterSI: afterSI, siViolation: siViolation)
        }

        let tbt = res.rnt + time
        let end = pressureGroup(tableDepth: td, bottomTimeMinutes: tbt)   // TBT로 종료 그룹 — NDL 초과면 nil
        return result(tableDepth: td, ndl: ndl, rnt: res.rnt, allowed: res.abt, end: end,
                      safety: safetyStopRequired(tableDepth: td, endGroup: end),
                      prevEnd: prevEndGroup, afterSI: afterSI, siViolation: siViolation)
    }
}
