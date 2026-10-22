//
//  UnitConsistencyTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 한 화면 안에서 단위가 갈리면 안 된다.
//
//  감사가 확정한 단위 결함들을 함께 고정한다:
//   U1  SAC 프로파일의 수심 구간 라벨이 DepthBand.rawValue("0-10m" …)를 그대로 찍어,
//       피트 사용자에게도 미터로 나왔다. rawValue는 Codable·CloudKit 영속 키라 바꿀 수 없으므로
//       표시용 라벨을 따로 만든다.
//   U2  경로 인사이트의 평균 이동속도·조류가 "m/s"로 하드코딩돼, **같은 그리드의 경로 길이만** ft였다.
//   U3  로그 차트 범례가 "(m)"/"(°C)"로 고정 — 축은 사용자 단위로 그려져 범례와 축이 어긋났다.
//   U4  플래너 수심 슬라이더가 저장 단위(m)에서 step 1이라, 피트 사용자는 16.4 → 19.7 → 23.0 ft처럼
//       뛰어 60/100/130 ft 같은 기본 계획 수심에 **도달할 수 없었다**.
//

import XCTest
@testable import DiveComputer

final class UnitConsistencyTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// U1. 영속 rawValue는 그대로, 표시 라벨만 사용자 단위여야 한다.
    func testU1_depthBandKeepsRawValueButLocalizesTheLabel() throws {
        // rawValue는 CloudKit·Codable 키 — 절대 바뀌면 안 된다.
        XCTAssertEqual(DepthBand.shallow.rawValue, "0-10m")
        XCTAssertEqual(DepthBand.veryDeep.rawValue, "30m+")

        let report = try source("DiveComputer/DiveReportView.swift")
        XCTAssertTrue(report.contains("profile.depthBand.localizedLabel"),
                      "SAC 프로파일이 아직 rawValue를 표시한다 — 피트 사용자에게 미터가 나온다")
        XCTAssertFalse(report.contains("Text(profile.depthBand.rawValue)"),
                       "rawValue를 그대로 그리는 옛 경로가 남아 있다")

        // 미터 설정에서는 종전과 같은 숫자여야 한다(과잉 변경 방지).
        UserDefaults.standard.removeObject(forKey: "appSettings")
        XCTAssertTrue(DepthBand.mid.localizedLabel.contains("10"),
                      "미터 설정에서 라벨이 달라졌다: \(DepthBand.mid.localizedLabel)")
    }

    /// U2. 경로 인사이트에 m/s 하드코딩이 남아 있지 않아야 한다.
    func testU2_routeInsightsUseTheUserLengthUnit() throws {
        let detail = try source("DiveComputer/DiveLogDetailView.swift")
        XCTAssertFalse(detail.contains(#"unit: "m/s","#),
                       "경로 인사이트가 m/s를 하드코딩한다 — 같은 그리드의 경로 길이만 ft로 나온다")
        XCTAssertTrue(detail.contains(#"unit: "\(depthUnit.symbol)/s""#),
                      "속도 단위가 사용자 설정을 따르지 않는다")
    }

    /// U3. 차트 범례가 단위를 주입받아야 한다(문자열에 고정돼 있으면 안 된다).
    func testU3_chartLegendTakesTheUnitFromSettings() throws {
        let detail = try source("DiveComputer/DiveLogDetailView.swift")
        XCTAssertTrue(detail.contains(#"String(format: "log.chart.depth".localized, viewModel.settings.depthUnit.symbol)"#),
                      "수심 범례가 단위를 주입받지 않는다")
        XCTAssertTrue(detail.contains(#"String(format: "log.chart.temp".localized, viewModel.settings.temperatureUnit.symbol)"#),
                      "수온 범례가 단위를 주입받지 않는다")
        // 문구 쪽도 %@ 자리표시자를 가져야 한다 — 14개 로케일 전수.
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var bad: [String] = []
        for loc in ["en","ko","ja","de","es","fr","it","nl","pl","pt-BR","ru","tr","zh-Hans","zh-Hant"] {
            let p = repoRoot.appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")
            guard let t = try? String(contentsOf: p, encoding: .utf8) else { continue }
            for key in ["log.chart.depth", "log.chart.temp"] {
                guard let r = t.range(of: "\"\(key)\"") else { continue }
                let line = String(t[r.lowerBound...].prefix(160))
                if !line.contains("%@") { bad.append("\(loc)/\(key)") }
            }
        }
        XCTAssertTrue(bad.isEmpty, "범례 문구에 단위 자리표시자가 없는 로케일: \(bad)")
    }

    /// U4. 플래너 슬라이더가 표시 단위로 움직여야 60/100/130 ft에 도달한다.
    func testU4_plannerDepthSliderStepsInDisplayUnits() throws {
        let planner = try source("DiveComputer/DivePlannerView.swift")
        XCTAssertTrue(planner.contains("ThinSlider(value: plannedDepthInDisplayUnit,"),
                      "슬라이더가 저장 단위(m)에 직접 묶여 있다 — 피트 사용자가 정수 피트에 착지할 수 없다")
        XCTAssertTrue(planner.contains("viewModel.settings.depthUnit == .feet ? 17...137 : 5...42"),
                      "표시 단위별 범위가 없다")
        // 상한은 RDP 표(42 m) 안이어야 한다 — 138 ft = 42.06 m는 tableDepth가 nil이 된다.
        XCTAssertNotNil(RDPTable.tableDepth(forDepthMeters: UnitConversion.depthInMeters(fromFeet: 137)),
                        "137 ft가 RDP 표 범위를 벗어난다 — 상한을 재검토할 것")
        XCTAssertNil(RDPTable.tableDepth(forDepthMeters: UnitConversion.depthInMeters(fromFeet: 138)),
                     "138 ft가 표 안이라면 상한을 늘릴 수 있다 — 전제를 재검토할 것")
        // 대표 계획 수심에 도달 가능한지
        for ft in [60.0, 100.0, 130.0] {
            XCTAssertTrue((17.0...137.0).contains(ft), "\(ft) ft가 슬라이더 범위 밖이다")
        }
    }
}
