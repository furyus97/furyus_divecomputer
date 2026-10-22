//
//  DataProvenanceTests.swift
//  DiveComputerTests
//
//  Phase 3 (Pressure Slate §F-3): 데이터 출처 3분류 판정식 검증 — 모델 변경 없음(읽기 전용).
//

import XCTest
@testable import DiveComputer

final class DataProvenanceTests: XCTestCase {

    /// 스쿠버 full 기록 픽스처 — route·entry·수온·GF 모두 보유.
    private func fullScubaLog() -> DiveLog {
        var log = DiveLog(
            id: UUID(), date: Date(), maxDepth: 18.5, avgDepth: 12.0,
            duration: 2400, avgSAC: 15.0, startBar: 200, endBar: 80,
            tankConfig: TankConfig(), location: "Test",
            totalDives: 1, waterTempMin: 18.0, waterTempMax: 21.0, waterTempAvg: 19.5,
            diveMode: .scuba
        )
        log.entryPoint = DiveCoordinate(latitude: 33.5, longitude: 126.5)
        log.routeSamples = [DiveRouteSample(t: 0, heading: 90, depth: 5, dx: 0, dy: 0, activity: 0.5)]
        log.gfLow = 30
        log.gfHigh = 85
        log.modifiedDate = Date()
        return log
    }

    // MARK: - 요약 스텁 (P2: modifiedDate 마커 제거 — 스텁은 결손 판정으로 '부분 측정')

    func testSummaryStubClassifiesAsPartialWithoutModifiedDateMarker() {
        var log = fullScubaLog()
        log.modifiedDate = .distantPast   // 더 이상 판정에 사용되지 않음
        log.routeSamples = nil            // 요약 스텁의 실제 특징 = 결손
        log.entryPoint = nil
        log.waterTempAvg = nil
        log.gfLow = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    func testModifiedDateAloneDoesNotChangeClassification() {
        var log = fullScubaLog()
        log.modifiedDate = .distantPast   // full 결손 없음 + 과거 편집시각 → 여전히 full
        XCTAssertEqual(DataProvenance.classify(log), .fullRecord)
    }

    // MARK: - 스쿠버

    func testFullScubaIsFullRecord() {
        XCTAssertEqual(DataProvenance.classify(fullScubaLog()), .fullRecord)
    }

    func testScubaMissingGFIsPartial() {
        var log = fullScubaLog()
        log.gfLow = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    func testScubaMissingRouteIsPartial() {
        var log = fullScubaLog()
        log.routeSamples = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    func testScubaMissingWaterTempIsPartial() {
        var log = fullScubaLog()
        log.waterTempAvg = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    func testScubaMissingEntryPointIsPartial() {
        var log = fullScubaLog()
        log.entryPoint = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    // MARK: - 프리다이브 (route·GF 비적용 — 스쿠버 기준 적용 시 전량 '부분' 오분류 방지)

    func testFreediveWithEntryAndTempIsFullRecord() {
        var log = fullScubaLog()
        log.diveMode = .freedive
        log.routeSamples = nil   // 프리다이브에는 경로·GF가 원래 없음
        log.gfLow = nil
        XCTAssertEqual(DataProvenance.classify(log), .fullRecord)
    }

    func testFreediveMissingTempIsPartial() {
        var log = fullScubaLog()
        log.diveMode = .freedive
        log.routeSamples = nil
        log.gfLow = nil
        log.waterTempAvg = nil
        XCTAssertEqual(DataProvenance.classify(log), .partiallyMeasured)
    }

    // MARK: - 라벨 계약 (승인 조건 4: 'Measured' 금지 — 'Full record')

    func testFullRecordLabelKeyIsNotMeasured() {
        XCTAssertEqual(DataProvenance.fullRecord.labelKey, "provenance.full_record")
        XCTAssertEqual(DataProvenance.partiallyMeasured.labelKey, "provenance.partial")
        // v2.1 (오너 결정 2026-09-21): 리스트 행용 짧은 태그(shortLabelKey · ProvenanceRowTag)는 없앴다 —
        //   계약 자체가 바뀌었으므로 그 단언은 RenewalOwnerDecisionsTests의 '행에 태그 없음' 고정으로 대체됐다.
    }

    // MARK: - v2.1 '부분 측정'의 이유 — missingItems (오너 결정 2026-09-21)

    func testFullRecordsHaveNothingMissing() {
        XCTAssertEqual(DataProvenance.missingItems(fullScubaLog()), [])
        var free = fullScubaLog(); free.diveMode = .freedive; free.routeSamples = nil; free.gfLow = nil
        XCTAssertEqual(DataProvenance.missingItems(free), [], "프리다이브에는 경로·GF가 원래 없다 — 빠진 것으로 세면 안 된다")
    }

    func testEachMissingFieldIsNamedAndNothingElse() {
        var a = fullScubaLog(); a.routeSamples = nil
        XCTAssertEqual(DataProvenance.missingItems(a), [.route])
        var b = fullScubaLog(); b.entryPoint = nil
        XCTAssertEqual(DataProvenance.missingItems(b), [.entryGPS])
        var c = fullScubaLog(); c.waterTempAvg = nil
        XCTAssertEqual(DataProvenance.missingItems(c), [.waterTemp])
        var d = fullScubaLog(); d.gfLow = nil
        XCTAssertEqual(DataProvenance.missingItems(d), [.gradientFactors])
    }

    /// 화면에 나오는 순서 — 경로 · 입수 GPS · 수온 · GF.
    func testSummaryStubListsAllFourInDisplayOrder() {
        var log = fullScubaLog()
        log.routeSamples = nil; log.entryPoint = nil; log.waterTempAvg = nil; log.gfLow = nil
        XCTAssertEqual(DataProvenance.missingItems(log), [.route, .entryGPS, .waterTemp, .gradientFactors])
        log.diveMode = .freedive
        XCTAssertEqual(DataProvenance.missingItems(log), [.entryGPS, .waterTemp])
    }

    /// 뱃지(classify)와 설명(missingItems)은 어긋날 수 없다 — 모드 2 × 결손 조합 16 전수.
    func testClassificationIsExactlyWhetherAnythingIsMissing() {
        for freedive in [false, true] {
            for mask in 0..<16 {
                var log = fullScubaLog()
                if freedive { log.diveMode = .freedive }
                if mask & 1 != 0 { log.routeSamples = nil }
                if mask & 2 != 0 { log.entryPoint = nil }
                if mask & 4 != 0 { log.waterTempAvg = nil }
                if mask & 8 != 0 { log.gfLow = nil }
                let missing = DataProvenance.missingItems(log)
                XCTAssertEqual(DataProvenance.classify(log), missing.isEmpty ? .fullRecord : .partiallyMeasured,
                               "freedive=\(freedive) mask=\(mask)")
                // '부분'이면 설명할 항목이 반드시 있다 — 빈 설명이 펼쳐지는 일은 없다.
                if DataProvenance.classify(log) == .partiallyMeasured { XCTAssertFalse(missing.isEmpty) }
            }
        }
    }

    // MARK: - v2.0.1 (감사 3라운드, F033/F067/F082) — 추정 태그는 Release에서도 보여야 한다
    //
    //   종료압·소모량의 '추정' 태그가 `UIRenewal.phase3Provenance && …`에 묶여 있었고 그 플래그는
    //   (당시) Release에서 false였다. DEBUG 빌드(플래그 on)에서만 태그가 보여 개발자 눈에는 항상 정상이었고,
    //   출시 빌드는 30 bar 클램프·18 L/min 폴백 추정치를 시작 압력(설정값)과 같은 모양으로 찍었다.
    //   뷰 트리는 테스트에서 들여다볼 수 없으므로 소스 계약으로 고정한다.

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func detailViewSource(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("DiveComputer/DiveLogDetailView.swift"),
                          encoding: .utf8)
    }

    /// `start` 앵커부터 `end` 앵커 직전까지, 주석 줄을 뺀 코드만.
    private func codeBlock(_ src: String, from start: String, to end: String) throws -> String {
        let s = try XCTUnwrap(src.range(of: start), "앵커 없음: \(start)")
        let e = try XCTUnwrap(src.range(of: end, range: s.upperBound..<src.endIndex), "앵커 없음: \(end)")
        return src[s.lowerBound..<e.lowerBound]
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testGasEstimatedTagIsNotGatedOnPhase3Flag() throws {
        let gas = try codeBlock(detailViewSource(), from: "private var scubaDetailsSection",
                                to: "\"log.safety\"")
        let decl = try XCTUnwrap(gas.split(separator: "\n").first { $0.contains("let gasEstimated") },
                                 "gasEstimated 선언이 사라졌다")
        XCTAssertFalse(decl.contains("phase3Provenance"),
                       "추정 태그가 다시 IA 플래그에 묶였다 — Release에서 태그가 사라진다: \(decl)")
        XCTAssertTrue(decl.contains("pressureUserEntered != true"),
                      "사용자 SPG 입력 로그에서만 태그를 떼야 한다: \(decl)")
        for key in ["\"log.end_pressure\"", "\"log.gas_used\""] {
            let row = try XCTUnwrap(gas.range(of: key), "\(key) 행이 없다")
            let tail = gas[row.upperBound...].prefix(200)
            XCTAssertTrue(tail.contains("estimatedTag: gasEstimated"),
                          "\(key) 행이 추정 태그를 받지 않는다 — 추정치가 실측처럼 찍힌다")
        }
    }

    func testEstimatedTagAccessibilityFollowsTheSameBool() throws {
        let row = try codeBlock(detailViewSource(), from: "struct DetailRow: View",
                                to: "// MARK: - Route Insights Grid")
        XCTAssertFalse(row.contains("phase3Provenance"),
                       "DetailRow가 플래그를 직접 읽으면 화면 태그와 VoiceOver가 갈라질 수 있다")
        XCTAssertTrue(row.contains("if estimatedTag {"), "시각 태그가 estimatedTag를 따라야 한다")
        let a11y = try XCTUnwrap(row.split(separator: "\n").first { $0.contains(".accessibilityLabel(") },
                                 "DetailRow의 accessibilityLabel이 없다")
        XCTAssertTrue(a11y.contains("estimatedTag") && a11y.contains("provenance.estimated_tag"),
                      "VoiceOver도 '추정'을 읽어야 한다 — 시각 태그만 있으면 실측처럼 들린다: \(a11y)")
    }

    func testTemperatureSourceNoteIsNotGatedOnPhase3Flag() throws {
        let lines = try detailViewSource().split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        let idx = try XCTUnwrap(lines.firstIndex { $0.contains("\"provenance.temp_source_note\"") },
                                "수온 출처 문구가 사라졌다")
        let preceding = lines[max(0, idx - 3)..<idx].joined(separator: "\n")
        XCTAssertFalse(preceding.contains("phase3Provenance"),
                       "수온 출처 문구가 다시 IA 플래그 뒤로 들어갔다 — Release에서 사라진다")
    }
}
