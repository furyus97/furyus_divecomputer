//
//  CnsPhoneDataModelTests.swift
//  DiveComputerTests
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — 아이폰 쪽 새 저장 필드와 설정 화면.
//
//  고정하는 것:
//   · AppSettings.cnsCautionAlertEnabled — 없으면 켬(구 설정 JSON), 워치와 같은 키 이름. CloudKit 필드가 아니다.
//   · DiveLog.o2ModelRangeExceeded — 구 JSON(키 없음)은 nil, **CloudKit 매핑에 없다**(Production 스키마 잠김), 다른 기기 편집본이
//     LWW로 이겨도 이 기기의 워치 기록을 옮겨 싣고, 워치 재전송 병합은 nil로 덮지 않는다.
//   · 설정 화면에는 80 % 사전 경고의 진동·소리 토글 하나만 있다 — 100 % 치명을 끄는 토글은 없다.
//

import XCTest
@testable import DiveComputer

final class CnsPhoneDataModelTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testCautionAlertSettingDefaultsOnReadsLegacyJSONAndKeepsTheWatchKeyName() throws {
        XCTAssertTrue(AppSettings().cnsCautionAlertEnabled)
        let legacy = #"{"ppO2Dive":1.3,"minTemperature":12}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(s.cnsCautionAlertEnabled, "구 설정 JSON이 80 % 경고를 끈 채로 읽혔다")
        XCTAssertEqual(s.minTemperature, 12)

        var off = AppSettings(); off.cnsCautionAlertEnabled = false
        let data = try JSONEncoder().encode(off)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(dict["cnsCautionAlertEnabled"] as? Bool, false, "워치 AppSettings와 같은 키여야 동기화된다")
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: data).cnsCautionAlertEnabled)
    }

    func testModelRangeFlagReadsLegacyJSONAndIsNotACloudKitField() throws {
        var log = DiveLog(date: Date(timeIntervalSince1970: 1_900_000_000), maxDepth: 30, avgDepth: 20, duration: 2400,
                          avgSAC: 15, startBar: 200, endBar: 60, tankConfig: TankConfig())
        log.o2ModelRangeExceeded = true
        let data = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(DiveLog.self, from: data).o2ModelRangeExceeded, true)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(dict["o2ModelRangeExceeded"] as? Bool, true, "워치 페이로드와 같은 키 이름이어야 한다")
        dict.removeValue(forKey: "o2ModelRangeExceeded")
        XCTAssertNil(try JSONDecoder().decode(DiveLog.self, from: JSONSerialization.data(withJSONObject: dict)).o2ModelRangeExceeded,
                     "옛 로그·iCloud 복원본은 nil이어야 한다")

        let mapping = try source("DiveComputer/Models+CloudKit.swift")
        XCTAssertFalse(mapping.contains("o2ModelRangeExceeded") || mapping.contains("cnsCautionAlertEnabled"),
                       "배포되지 않은 CloudKit 필드를 쓴다 — Production은 레코드 전체를 거부한다")

        let ck = compact(try source("DiveComputer/CloudKitManager.swift"))
        XCTAssertTrue(ck.contains("if winner.o2ModelRangeExceeded == nil { winner.o2ModelRangeExceeded = existing.o2ModelRangeExceeded }"),
                      "다른 기기 편집본이 이기면 이 기기의 워치 기록(모델 범위 초과)이 사라진다")
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(vm.contains("if let v = log.o2ModelRangeExceeded { merged.o2ModelRangeExceeded = v }"),
                      "워치 재전송 병합이 모델 범위 초과 기록을 버리거나 nil로 덮는다")
    }

    func testSettingsOffersOnlyTheCautionToggle() throws {
        let view = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(view.contains("cnsCautionAlertToggle"), "알람 설정에 80 % 사전 경고 토글이 없다")
        XCTAssertTrue(view.contains("set: { vm.settings.cnsCautionAlertEnabled = $0; vm.saveSettings() }"),
                      "토글이 저장·동기화하지 않는다")
        XCTAssertTrue(view.contains("Text(\"alarm.cns_caution_alert_note\".localized)"), "100 %는 끌 수 없다는 각주가 없다")
        XCTAssertFalse(view.lowercased().contains("cnscritical"), "100 % 치명을 끄는 설정을 만들었다 — 오너 결정 §3 위반")
    }
}
