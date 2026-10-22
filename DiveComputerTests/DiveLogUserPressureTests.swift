//
//  DiveLogUserPressureTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 오너 승인) — 다이버가 직접 입력한 SPG 압력의 계약.
//
//  이 앱에는 트랜스미터가 없어 종료압·소모량·SAC가 전부 추정치였고, 다이버가 실제로 읽은 숫자를
//  적을 곳이 자유 메모밖에 없었다 — 거기 적으면 아무것도 그 값을 쓰지 못한다.
//  입력을 받되, 두 가지가 깨지면 안 된다:
//    (1) 사용자 값이 들어오면 SAC가 그 값으로 다시 계산되고 '추정' 표시가 빠진다.
//    (2) 워치의 재전송(추정치)이 사용자가 적은 값을 덮지 않는다 — note/buddy와 같은 규칙.
//

import XCTest
@testable import DiveComputer

final class DiveLogUserPressureTests: XCTestCase {

    /// P1 — 표면 환산 소모율: 20 L 탱크, 200→50 bar, 평균 20 m(3 ata), 30분.
    ///   사용 기체 = 150 bar × 20 L = 3000 L → 3000 / 3 ata / 30 min = 33.3 L/min.
    func testP1_surfaceAirConsumptionMatchesHandCalculation() throws {
        var tank = TankConfig()
        tank.volumeLiters = 20
        let sac = try XCTUnwrap(iPhoneDiveViewModel.surfaceAirConsumption(
            startBar: 200, endBar: 50, tank: tank, duration: 30 * 60, avgDepth: 20))
        XCTAssertEqual(sac, 3000.0 / 3.0 / 30.0, accuracy: 0.01)
    }

    /// P2 — 정의되지 않는 입력에서는 계산하지 않는다(0으로 나누기·역전 압력).
    func testP2_refusesUndefinedInputs() {
        var tank = TankConfig()
        tank.volumeLiters = 12
        XCTAssertNil(iPhoneDiveViewModel.surfaceAirConsumption(
            startBar: 200, endBar: 50, tank: tank, duration: 0, avgDepth: 20), "시간 0")
        XCTAssertNil(iPhoneDiveViewModel.surfaceAirConsumption(
            startBar: 50, endBar: 200, tank: tank, duration: 1800, avgDepth: 20), "역전된 압력")
        var empty = TankConfig(); empty.volumeLiters = 0
        XCTAssertNil(iPhoneDiveViewModel.surfaceAirConsumption(
            startBar: 200, endBar: 50, tank: empty, duration: 1800, avgDepth: 20), "용적 0")
    }

    /// P3 — 수심 0(수영장/수면)에서도 1 ata로 정의된다 — 나눗셈이 깨지지 않아야 한다.
    func testP3_surfaceDiveUsesOneAta() throws {
        var tank = TankConfig()
        tank.volumeLiters = 10
        let sac = try XCTUnwrap(iPhoneDiveViewModel.surfaceAirConsumption(
            startBar: 200, endBar: 100, tank: tank, duration: 10 * 60, avgDepth: 0))
        XCTAssertEqual(sac, 1000.0 / 1.0 / 10.0, accuracy: 0.01)
    }

    /// P4 — 사용자 입력 표시가 붙은 로그는 '추정'이 아니다. 표시 로직이 이 플래그를 읽는다.
    func testP4_userEnteredFlagIsCarriedOnTheLog() {
        var log = DiveLog(id: UUID(), date: Date(), maxDepth: 20, avgDepth: 12,
                          duration: 1800, avgSAC: 0, startBar: 200, endBar: 50,
                          tankConfig: TankConfig(), location: nil, totalDives: 1)
        XCTAssertNil(log.pressureUserEntered, "기본값은 nil — 구 로그는 그대로 추정치로 남는다")
        log.pressureUserEntered = true
        XCTAssertEqual(log.pressureUserEntered, true)

        // Codable 왕복에서도 살아남아야 한다(UserDefaults·WCSession·CloudKit이 전부 이 경로다).
        let data = try! JSONEncoder().encode(log)
        let back = try! JSONDecoder().decode(DiveLog.self, from: data)
        XCTAssertEqual(back.pressureUserEntered, true)
    }

    /// P5 — 마커도 같은 왕복을 견뎌야 한다(액션 버튼이 남긴 유일한 기록이다).
    func testP5_markersSurviveCodableRoundTrip() {
        var log = DiveLog(id: UUID(), date: Date(), maxDepth: 30, avgDepth: 18,
                          duration: 2400, avgSAC: 15, startBar: 200, endBar: 60,
                          tankConfig: TankConfig(), location: nil, totalDives: 2)
        log.markers = [DiveMarker(seconds: 120, depth: 18.4),
                       DiveMarker(seconds: 900, depth: 29.7)]
        let back = try! JSONDecoder().decode(DiveLog.self, from: try! JSONEncoder().encode(log))
        XCTAssertEqual(back.markers?.count, 2)
        XCTAssertEqual(back.markers?.last?.depth ?? 0, 29.7, accuracy: 0.001)
        XCTAssertEqual(back.markers?.first?.seconds ?? 0, 120, accuracy: 0.001)
    }

    // MARK: - v2.0.1 (감사 3라운드, F085) — SPG 입력 타당성
    //
    //   단위는 bar 고정인데 종전 판정은 `s > 1, e >= 0, s > e`뿐이라 psi로 적은 3000/700이 bar로 저장되고
    //   '사용자 입력(실측)' 표시가 붙었다. 그 SAC는 플래너 평균과 PersonalBaseline 학습 입력이 된다.

    /// P6 — 경계. 시작 50…350 bar(유한), 종료 0 이상 · 시작 미만.
    func testP6_spgValidatorBoundaries() {
        typealias V = SPGPressureInput.Verdict
        func v(_ s: Double?, _ e: Double?) -> V { SPGPressureInput.validate(startBar: s, endBar: e) }

        XCTAssertEqual(v(50, 0), .valid, "시작 하한 50 bar 포함, 종료 0 포함")
        XCTAssertEqual(v(350, 349.9), .valid, "시작 상한 350 bar 포함")
        XCTAssertEqual(v(49.9, 10), .outOfRange, "시작 50 bar 미만")
        XCTAssertEqual(v(350.1, 50), .outOfRange, "시작 350 bar 초과")
        XCTAssertEqual(v(200, -0.1), .outOfRange, "음수 종료압")
        XCTAssertEqual(v(200, 200), .notDecreasing, "종료 = 시작")
        XCTAssertEqual(v(200, 199.9), .valid)
        XCTAssertEqual(v(nil, 50), .missing)
        XCTAssertEqual(v(200, nil), .missing)
        XCTAssertEqual(v(.nan, 50), .outOfRange)
        XCTAssertEqual(v(.infinity, 50), .outOfRange)
        XCTAssertEqual(v(200, .nan), .outOfRange)
    }

    /// P7 — 실제로 막으려던 입력: psi로 적은 값.
    func testP7_psiEntriesAreRejected() {
        XCTAssertEqual(SPGPressureInput.validate(startBar: 3000, endBar: 700), .outOfRange,
                       "3000/700 psi를 bar로 저장하면 안 된다")
        XCTAssertEqual(SPGPressureInput.validate(startBar: 200, endBar: 700), .notDecreasing,
                       "시작만 bar, 종료를 psi로 적은 혼합 입력")
        // 설정 스테퍼 범위(100…300 bar)에서 나온 추정 프리필은 항상 통과해야 한다 — 위치만 고치려는
        // 다이버가 압력 칸을 비워야만 저장할 수 있게 되면 안 된다.
        // v2.0.1: 2.0 (148)부터 워치 종료압 추정의 바닥은 30 bar가 아니라 **0**이다
        //   (ScubaLogGasEstimate.endBar가 GasEstimator.estimate().remainingBar를 그대로 쓴다, F056).
        //   그 0은 편집 시트 프리필의 `endBar > 1`에 걸려 **빈 칸**이 되므로 이 숫자 표가 아니라
        //   EditLogPressureGateTests(E1)가 다룬다.
        for start in stride(from: 100.0, through: 300.0, by: 10.0) {
            XCTAssertEqual(SPGPressureInput.validate(startBar: start, endBar: 30), .valid, "프리필 \(start)/30")
        }
    }

    /// P8 — 저장 경로와 편집 시트가 **같은 판정 함수**를 쓴다. 한쪽만 고치면 다른 쪽이 psi를 받는다.
    func testP8_bothWritePathsUseTheValidator() throws {
        let vm = try source("DiveComputer/iPhoneDiveViewModel.swift")
        let update = try XCTUnwrap(vm.range(of: "func updateDiveLog("), "updateDiveLog 없음")
        let body = vm[update.lowerBound...].prefix(2500)
        let gate = try XCTUnwrap(body.split(separator: "\n").first { $0.contains("pressureUserEntered = true") == false
                                                                      && $0.contains("if let s = startBar") },
                                 "압력 반영 조건 줄이 없다")
        XCTAssertTrue(gate.contains("SPGPressureInput.validate("),
                      "updateDiveLog가 SPG 판정 함수를 쓰지 않는다 — psi 입력이 실측으로 저장된다: \(gate)")

        let view = try source("DiveComputer/DiveLogDetailView.swift")
        let sheet = try XCTUnwrap(view.range(of: "struct EditDiveLogView"), "EditDiveLogView 없음")
        let sheetBody = view[sheet.lowerBound...].prefix(6000)
        XCTAssertTrue(sheetBody.contains("SPGPressureInput.validate(startBar: parsedStart, endBar: parsedEnd)"),
                      "편집 시트가 저장 경로와 다른 판정을 쓴다")
        XCTAssertTrue(sheetBody.contains("private var pressureIsValid: Bool { pressureVerdict == .valid }"),
                      "저장 버튼 활성·압력 전달이 판정 함수를 따라야 한다")
    }

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }
}
