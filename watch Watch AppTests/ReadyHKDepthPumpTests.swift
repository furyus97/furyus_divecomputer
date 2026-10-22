//
//  ReadyHKDepthPumpTests.swift
//  watch Watch AppTests
//
//  권한 한계 아래에서 무장한 Ready — 다이브 전에도 HealthKit 수심 쿼리를 다시 실행한다.
//  CoreMotion은 6.6 m 아래에서 수심을 주지 않고, HealthKit 수심은 쿼리를 다시 실행할 때 온다. 펌프가 다이브 중에만 돌면
//  물속(예: 10 m)에서 연 Ready는 수심 0에 머물러 1.2 m·10 s 자동 시작이 영영 서지 않는다 — NDL·상승·천장 경보, 조직 로딩,
//  기록이 없다. 지금 규칙:
//    · 펌프의 첫 관문은 '다이브 중 또는 물속 Ready'다. 물속 Ready = Ready 무장 + 다이브 아님 + 물속 Ready의 물 접촉 판정
//      (UnderwaterAutoMount.holdsReadyInWater — 읽기만 한다). 나머지 관문(HealthKit·물 밖·CM이 수심을 줌·디버그)은 같다.
//    · 펌프는 쿼리 재실행뿐이다 — 워크아웃도 잠금도 열지 않는다(HKDepthPumpWiringContractTests [3]).
//    · 수락한 HK 수심은 다이브가 아니어도 화면·엔진 수심이 된다 — 자동 시작 규칙(calcDepth ≥ 1.2 m, 10 s)은 바뀌지 않는다.
//  판정표는 HKDepthPumpTests, 펌프 틱의 입력 배선은 HKDepthPumpWiringContractTests가 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class ReadyHKDepthPumpTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        SourceContractText.compact(try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8))
    }

    // 다이브 화면이 주입하는 판정: Ready 무장 + 다이브 아님 + 물속 Ready의 물 접촉(누가 켰든 같은 판정 — 수심 ≥ 0.3 m 또는
    // 잠김 증거, CM이 물 밖을 능동 보고하면 증거 무효). 화면이 사라지면 '아니오'로 걷는다.
    func testTheDiveScreenInjectsReadyInWaterFromTheExistingWaterContactRule() throws {
        let main = try source("watch Watch App/DiveMainView.swift")
        XCTAssertTrue(main.contains("private var readyArmedInWater: Bool { isReadyMode && !isDiving && UnderwaterAutoMount.holdsReadyInWater(armedByUnderwaterMount: true, calcDepth: calcDepth, submergedEvidence: vm.waterContactEvidence == .submerged, cmReportsOutOfWater: sensorManager.cmReportsOutOfWater) }"),
                      "물속 Ready 판정이 기존 물 접촉 규칙(holdsReadyInWater)이 아니다")
        XCTAssertTrue(main.contains("sensorManager.hkPumpReadyInWater = { readyArmedInWater }"), "화면이 판정을 걸지 않는다")
        XCTAssertTrue(main.contains("sensorManager.hkPumpReadyInWater = { false }"), "화면이 사라질 때 판정을 걷지 않는다")
        XCTAssertEqual(main.components(separatedBy: "sensorManager.hkPumpReadyInWater =").count - 1, 2)
        let sensor = try source("watch Watch App/DiveSensorManager.swift")
        XCTAssertTrue(sensor.contains("var hkPumpReadyInWater: @MainActor () -> Bool = { false }"),
                      "주입이 없을 때 다이브 밖에서 HealthKit을 당긴다")
        XCTAssertTrue(sensor.contains("readyArmedInWater: !isDiveActive && hkPumpReadyInWater())"))
        let pump = try source("watch Watch App/HKDepthPump.swift")
        XCTAssertTrue(pump.contains("static func decide(_ i: Input) -> Decision { guard i.diveActive || i.readyArmedInWater else { return .skip(.notDiving) } guard i.depthCaptureWanted else"),
                      "펌프의 첫 관문이 '다이브 중 또는 물속 Ready'가 아니다")
    }

    @MainActor
    func testTheDefaultInjectionDoesNotPollOutsideADive() async {
        let sm = DiveSensorManager()
        XCTAssertFalse(sm.hkPumpReadyInWater(), "주입 없이 다이브 밖에서 펌프가 돈다")
    }

    // 실제 DiveSensorManager, 다이브 아님(Ready): 수락한 HK 수심이 원시 수심이 되고, 10 Hz 보간 틱을 지나 엔진 수심(internalDepth →
    // calcDepth)이 1.2 m를 넘는다 — 자동 시작 규칙이 볼 수 있는 수심이다.
    @MainActor
    func testAnAcceptedHealthKitDepthReachesTheEngineDepthInReady() async throws {
        let suiteName = "ReadyHKDepthPumpTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        XCTAssertFalse(sm.isDiveActive)
        sm.ingestHKDepth([try XCTUnwrap(HKDepthReading.builderReading(mostRecentMeters: 10.0, intervalEnd: Date()))], via: .builder)
        XCTAssertEqual(sm.rawDepth, 10.0, accuracy: 1e-9, "다이브가 아닌 Ready에서 HK 수심을 받지 않았다")
        sm.ensureInterpolationTimerActive()
        var reached = false
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if sm.internalDepth >= DiveThresholds.diveEntryDepth { reached = true; break }
        }
        sm.stopMonitoring()
        XCTAssertTrue(reached, "Ready에서 HK 수심이 엔진 수심에 닿지 않았다(internalDepth \(sm.internalDepth)) — 자동 시작이 서지 않는다")
        XCTAssertLessThanOrEqual(sm.internalDepth, 10.0 + 1e-6, "측정보다 깊은 수심을 만들었다")
    }
}
