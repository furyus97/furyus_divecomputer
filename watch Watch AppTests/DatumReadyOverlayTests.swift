//
//  DatumReadyOverlayTests.swift
//  watch Watch AppTests
//
//  2.3 Datum (오너 결정 2026-09-27 §1.9) — Ready 점검표(DatumReadyOverlay)의 계약.
//
//   · **시각만** 바뀐다: 플래그 분기 한 곳, 해제 안내·취소 버튼은 종전 오버레이와 같은 술어(OS 잠금 · 물속 유지),
//     버튼 동작은 종전 cancelReadyMode, 남은 시간은 ReadyAutoCancelCountdown, 값은 이 다이브가 실제로 쓸 pending 설정.
//     (해제·취소·시간 초과·깊이 자동 시작의 동작 자체는 WaterLockReleaseRealDeviceTests·UnderwaterReadyArmTests가 계속 고정한다.)
//   · 이상 상태는 기존 술어에서만 온다(ReadyPreDiveCheck 표), 위험도 순, Start보다 먼저.
//   · 이상 줄의 색은 위험도 표 하나(ReadyPreDiveSeverity.color)에서 온다 — critical은 위험색, 그 외는 주의색.
//   · 점검표는 오너 우선순위(Mode → Gas → GF → Sensor → 주요 설정) 그대로 **뒤에서부터** 접힌다 — 각 판은 전체판의 접두.
//   · 정상 상태에 초록·체크가 없다.
//   · 세로 예산: 14개 로케일 × 이상 조합 × 잠금 상태에서 최소판이 캔버스 안, 정상 상태는 전체판이 들어간다.
//     2.2 리뷰(2026-09-28)로 의도적으로 바꾼 기대값: 판이 물리 화면 높이에 놓인다(testTheViewStructureMatchesTheBudgetFormula의 기하 문장에
//     `.frame(height: screenHeight, alignment: .top)`이 붙었다).
//   · Ready 플래그를 끈 옛 오버레이(롤백)가 154의 색 그대로인지(플래그를 따르는 색 토큰 없음, 액센트 = Pressure Cyan 상수)는 같은 도출 토큰을
//     쓰는 watch DatumClassicGateTests.testTheRollbackReadyOverlayDrawsNoFlagDependentColor가 고정한다(리뷰 2026-09-28).
//
//  watchOS: test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다.
//

import XCTest
import SwiftUI
import UIKit
@testable import watch_Watch_App

final class DatumReadyOverlayTests: XCTestCase {

    private typealias L = DatumReadyLayout
    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼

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
                if let r = line.range(of: " //") { return String(line[line.startIndex..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }
    private func font(_ size: CGFloat, _ weight: UIFont.Weight, mono: Bool = false) -> UIFont {
        mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
    }
    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: f, .kern: kern]).width)
    }
    /// 탐욕 줄바꿈 줄 수. 공백 없는 CJK는 글자 단위. 한 토큰이 폭보다 넓으면 nil(단어 중간에서 끊긴다).
    private func lineCount(_ text: String, _ f: UIFont, width limit: CGFloat, locale: String) -> Int? {
        let tokens: [String] = cjk.contains(locale) ? text.map(String.init) : text.split(separator: " ").map(String.init)
        let joiner = cjk.contains(locale) ? "" : " "
        var lines = 1
        var current = ""
        for t in tokens {
            if width(t, f) > limit { return nil }
            let candidate = current.isEmpty ? t : current + joiner + t
            if width(candidate, f) <= limit { current = candidate } else { lines += 1; current = t }
        }
        return lines
    }

    // MARK: - 이상 상태 표(순수)

    func testTheNormalStateHasNoAnomaly() {
        XCTAssertEqual(ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: .ready,
                                                   motionPermissionDenied: false, batteryLevel: 0.85), [])
        // 개발자 시뮬레이션은 준비 완료로 본다 — 배터리를 모르면(0·음수) 이상이 아니다.
        XCTAssertEqual(ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: .debugOnly,
                                                   motionPermissionDenied: false, batteryLevel: -1), [])
        XCTAssertEqual(ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: .ready,
                                                   motionPermissionDenied: false, batteryLevel: 0), [])
    }

    /// 배터리 문턱은 다이브 중 경고와 같다(20 % caution · 10 % warning · 5 % critical).
    func testBatteryThresholdsMatchTheInDiveWarnings() {
        func battery(_ level: Float) -> ReadyPreDiveAnomaly? {
            ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: .ready,
                                        motionPermissionDenied: false, batteryLevel: level).first
        }
        XCTAssertNil(battery(0.21))
        XCTAssertEqual(battery(0.20)?.severity, .caution)
        XCTAssertEqual(battery(0.11)?.severity, .caution)
        XCTAssertEqual(battery(0.10)?.severity, .warning)
        XCTAssertEqual(battery(0.06)?.severity, .warning)
        XCTAssertEqual(battery(0.05)?.severity, .critical)
        XCTAssertEqual(battery(0.01)?.severity, .critical)
        XCTAssertEqual(battery(0.08), .batteryLow(percent: 8))
        // 같은 문턱을 DiveMainView의 다이브 중 배터리 경고가 쓴다(값이 갈라지면 Ready와 다이브가 다른 말을 한다).
        let main = (try? source("watch Watch App/DiveMainView.swift")) ?? ""
        XCTAssertTrue(main.contains("if batteryLevel <= 0.05 && !batteryCriticalFired {"))
        XCTAssertTrue(main.contains("} else if batteryLevel <= 0.10 && !batteryLowFired {"))
        XCTAssertTrue(main.contains("} else if batteryLevel <= 0.20 && !batteryWarningFired {"))
    }

    func testEveryExistingPredicateMapsToOneAnomalyInSeverityOrder() {
        let all = ReadyPreDiveCheck.anomalies(decoViolationLockout: true, healthKitMissing: true, sensorReadiness: .permissionDenied,
                                              motionPermissionDenied: true, batteryLevel: 0.15)
        XCTAssertEqual(all, [.decoViolationLockout, .healthKitOff, .sensorNotReady(.permissionDenied), .motionOff, .batteryLow(percent: 15)])
        // 위험도 내림차순 — 배터리 5 %(critical)는 동작 권한(warning)보다 먼저.
        let mixed = ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: .ready,
                                                motionPermissionDenied: true, batteryLevel: 0.04)
        XCTAssertEqual(mixed, [.batteryLow(percent: 4), .motionOff])
        for readiness in [DiveSensorReadiness.permissionPending, .permissionDenied, .unsupported] {
            XCTAssertEqual(ReadyPreDiveCheck.anomalies(decoViolationLockout: false, healthKitMissing: false, sensorReadiness: readiness,
                                                       motionPermissionDenied: false, batteryLevel: 1), [.sensorNotReady(readiness)])
        }
        XCTAssertEqual(ReadyPreDiveAnomaly.decoViolationLockout.symbol, "exclamationmark.octagon.fill")
        XCTAssertEqual(ReadyPreDiveAnomaly.motionOff.symbol, "exclamationmark.triangle.fill")
    }

    /// 이상 줄의 상태색은 위험도 표 하나에서 온다 — critical만 위험색. 뷰는 그 표를 읽고 다른 색을 칠하지 않는다.
    ///   (리뷰 2026-09-28: 뷰 안의 삼항을 '항상 주의색'으로 바꾼 변이가 기존 테스트를 모두 통과했다.)
    func testTheAlertColourComesFromTheSeverityTable() throws {
        XCTAssertEqual(ReadyPreDiveSeverity.critical.color, DatumWatchPalette.critical)
        XCTAssertEqual(ReadyPreDiveSeverity.warning.color, DatumWatchPalette.caution)
        XCTAssertEqual(ReadyPreDiveSeverity.caution.color, DatumWatchPalette.caution)
        XCTAssertNotEqual(DatumWatchPalette.critical, DatumWatchPalette.caution, "위험색과 주의색이 같다 — 위험도가 색으로 구분되지 않는다")
        // 다이빙을 막는 이상(감압 위반 잠금·HealthKit·센서)과 배터리 5 % 이하는 위험색이다.
        let red: [ReadyPreDiveAnomaly] = [.decoViolationLockout, .healthKitOff, .sensorNotReady(.permissionDenied), .batteryLow(percent: 5)]
        for a in red { XCTAssertEqual(a.severity.color, DatumWatchPalette.critical, "\(a)") }
        let amber: [ReadyPreDiveAnomaly] = [.motionOff, .batteryLow(percent: 10), .batteryLow(percent: 20)]
        for a in amber { XCTAssertEqual(a.severity.color, DatumWatchPalette.caution, "\(a)") }
        // 뷰: 이상 줄은 표의 색 하나로만 칠한다.
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        let row = try slice(view, from: "private func alertRow(_ anomaly: ReadyPreDiveAnomaly) -> some View {",
                            to: "@ViewBuilder private var startBlock: some View {")
        XCTAssertTrue(row.contains(".foregroundColor(anomaly.severity.color)"), "이상 줄이 위험도 표의 색을 쓰지 않는다: \(row)")
        XCTAssertEqual(row.components(separatedBy: ".foregroundColor(").count - 1, 1, "이상 줄에 다른 색이 칠해진다: \(row)")
    }

    /// 점검표는 뒤에서부터 접힌다(오너 결정 §1.9: Mode → Gas → GF → Sensor → 주요 설정 → Start) — 앞의 세 판은 전체판의 접두다.
    ///   (리뷰 2026-09-28: 축약판이 1순위 MODE를 먼저 버리고 DEPTH를 남겼다. 주석은 '뒤쪽 행만 접힌다'고 적고 있었다.)
    func testTheChecklistFoldsFromTheEnd() {
        let full = L.Variant.full.rows
        XCTAssertEqual(full, [.mode, .gas, .gf, .depth, .water])
        for v in L.Variant.allCases {
            XCTAssertEqual(Array(full.prefix(v.rows.count)), v.rows, "\(v)가 점검표의 앞부분이 아니다 — 우선순위가 높은 행이 먼저 접힌다")
        }
        XCTAssertEqual(L.Variant.compact.rows, [.mode, .gas, .gf])
        XCTAssertTrue(L.Variant.minimal.rows.contains(.mode), "최소판이 1순위 MODE를 버렸다")
        XCTAssertTrue(L.Variant.minimal.rows.contains(.gas), "최소판에서 가스가 빠졌다")
    }

    // MARK: - 동작은 동결 — 뷰는 같은 술어로 그리기만 한다

    private func model(locked: Bool, held: Bool, autoStart: Int = 0, anomalies: [ReadyPreDiveAnomaly] = []) -> DatumReadyModel {
        DatumReadyModel(modeText: "Scuba", gasText: "EAN32", gfText: "40/80", depthText: "0.0", depthUnit: "m", waterText: "SEA",
                        anomalies: anomalies, remainingSeconds: 287, autoStartSeconds: autoStart, autoStartRequired: 10,
                        waterLocked: locked, heldInWater: held)
    }

    /// 종전 오버레이: 크라운 안내는 `waterLocked && !heldInWater`, 취소 버튼은 `!waterLocked && !heldInWater`.
    func testExitAffordancesUseTheLegacyPredicatesExactly() throws {
        for locked in [false, true] { for held in [false, true] {
            let m = model(locked: locked, held: held)
            XCTAssertEqual(m.showsCrownHint, locked && !held, "locked=\(locked) held=\(held)")
            XCTAssertEqual(m.showsCancelButton, !locked && !held, "locked=\(locked) held=\(held)")
            XCTAssertFalse(m.showsCrownHint && m.showsCancelButton, "탈출구가 둘 다 그려진다")
        }}
        // 종전 오버레이도 여전히 같은 두 술어다(한쪽만 바뀌면 두 디자인이 다른 약속을 한다).
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        let legacy = try slice(main, from: "private var legacyReadyModeOverlayView: some View {", to: "var safetyStopView: some View {")
        XCTAssertTrue(legacy.contains("if waterLocked && !heldInWater { HStack(spacing: 6) { Image(systemName: \"crown.fill\")"))
        XCTAssertTrue(legacy.contains("if !waterLocked && !heldInWater { Button(action: cancelReadyMode)"))
    }

    func testTheFlagIsTheOnlySwitchAndTheModelReadsTheFrozenInputs() throws {
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 분기 플래그 UIRenewal.phase8Datum → Ready 화면 플래그 UIRenewal.datumReady(Release ON).
        XCTAssertTrue(main.contains("@ViewBuilder private var readyModeOverlayView: some View { if UIRenewal.datumReady { DatumReadyOverlay(model: datumReadyModel, onCancel: cancelReadyMode) } else { legacyReadyModeOverlayView } }"),
                      "Ready 오버레이가 플래그 하나로 갈리지 않는다(또는 취소 동작이 종전 cancelReadyMode가 아니다)")
        let m = try slice(main, from: "private var datumReadyModel: DatumReadyModel {", to: "@ViewBuilder private var readyModeOverlayView")
        for required in ["let tc = (settingsManager.pendingTankConfig ?? loadTankConfig()).validated()",
                         "let s = settingsManager.pendingSettings ?? settingsManager.settings",
                         "remainingSeconds: ReadyAutoCancelCountdown.remainingSeconds(elapsed: readyModeElapsedSeconds, timeout: DiveThresholds.scubaReadyTimeoutSec)",
                         "autoStartSeconds: readyModeDepthSustainSeconds", "autoStartRequired: DiveThresholds.scubaReadySustainSec",
                         "waterLocked: osWaterLockActive", "heldInWater: readyHeldInWater",
                         "decoViolationLockout: isDecoViolationLockout", "healthKitMissing: scubaHealthKitMissing",
                         "sensorReadiness: sensorManager.sensorReadiness", "motionPermissionDenied: sensorManager.isMotionPermissionDenied",
                         "batteryLevel: batteryLevel"] {
            XCTAssertTrue(m.contains(required), "Ready 점검표가 종전 입력을 읽지 않는다: \(required)")
        }
        XCTAssertFalse(m.contains("sessionController.isWaterLockActive"), "잠금은 OS 레벨이어야 한다(앱 플래그 아님)")
        // 뷰: 안내·버튼은 모델 술어, 버튼 동작은 넘겨받은 onCancel, 자동 시작 중에는 안내 **대신** 진행률.
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        XCTAssertTrue(view.contains("if model.showsCancelButton { Button(action: onCancel) {"))
        let startAnchor = try XCTUnwrap(view.range(of: "private var startBlock: some View {"), "시작 블록 없음")
        let start = String(view[startAnchor.upperBound...])   // 파일의 마지막 멤버
        let auto = try XCTUnwrap(start.range(of: "if model.autoStartInProgress {"))
        let hint = try XCTUnwrap(start.range(of: "Text(\"ready.action_button_hint\".localized)"))
        XCTAssertLessThan(auto.lowerBound, hint.lowerBound)
        XCTAssertTrue(start[auto.upperBound..<hint.lowerBound].contains("} else {"), "자동 시작 진행률이 안내에 **더해진다**")
        XCTAssertTrue(start.contains("if model.showsCrownHint {"))
        XCTAssertTrue(start.contains("Text(\"ready.crown_unlock_hint\".localized)"), "해제 안내가 동결된 '길게 누르기' 문구가 아니다")
        // 이상 상태는 시작 블록보다 먼저 그려진다.
        let content = try slice(view, from: "private func content(_ variant: L.Variant) -> some View {", to: "private func checklist(")
        let alerts = try XCTUnwrap(content.range(of: "if !model.anomalies.isEmpty {"))
        let startAt = try XCTUnwrap(content.range(of: "startBlock"))
        XCTAssertLessThan(alerts.lowerBound, startAt.lowerBound, "이상 상태가 Start 뒤에 그려진다")
        // 점검표 순서: Mode → Gas → GF → Sensor(DEPTH) → 주요 설정(WATER).
        XCTAssertEqual(L.Variant.full.rows, [.mode, .gas, .gf, .depth, .water])
    }

    /// 정상 상태에 초록·체크가 없다 — 초록은 안전 또는 명확한 완료 상태에만(§1.3, §1.9).
    func testNoGreenAndNoCheckmarkOnTheReadySurface() throws {
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        for forbidden in ["figmaGreen", "v5AccentGreen", "ndlSafe", "v5ReferenceGreen", "checkmark", ".green", "DiveColors.safe"] {
            XCTAssertFalse(view.contains(forbidden), "Ready 점검표에 \(forbidden)")
        }
    }

    // MARK: - 세로 예산(14개 로케일 × 이상 조합 × 잠금 상태)

    private func lines(_ key: String, _ size: CGFloat, _ weight: UIFont.Weight, width: CGFloat, _ loc: String) throws -> Int {
        try XCTUnwrap(lineCount(try value(key, loc), font(size, weight), width: width, locale: loc), "\(loc): \(key)의 한 단어가 폭보다 넓다")
    }

    private func alertLines(_ a: ReadyPreDiveAnomaly, _ loc: String) throws -> Int {
        let text: String
        switch a {
        case .decoViolationLockout: text = try value("label.deco_violation", loc)
        case .healthKitOff: text = try value("predive.healthkit_off_hint", loc)
        case .sensorNotReady: text = try value("sensor.status.permission_denied", loc)
        case .motionOff: text = try value("ready.alert.motion_off", loc)
        case .batteryLow(let p): text = String(format: try value(p <= 10 ? "battery.low_warning" : "battery.caution_warning", loc), p)
        }
        return try XCTUnwrap(lineCount(text, font(L.alertSize, .semibold), width: L.glyphTextWidth, locale: loc), "\(loc): 이상 문구 한 단어가 폭보다 넓다")
    }

    private func height(_ v: L.Variant, _ loc: String, anomalies: [ReadyPreDiveAnomaly], locked: Bool, held: Bool, auto: Bool) throws -> CGFloat {
        let m = model(locked: locked, held: held, autoStart: auto ? 4 : 0, anomalies: anomalies)
        return L.contentHeight(variant: v,
                               alertLines: try L.shownAnomalies(anomalies, variant: v).map { try alertLines($0, loc) },
                               actionLines: try lines("ready.action_button_hint", L.actionSize, .semibold, width: L.contentWidth, loc),
                               hintLines: m.showsCrownHint ? try lines("ready.crown_unlock_hint", L.hintSize, .medium, width: L.glyphTextWidth, loc) : nil,
                               cancelButton: m.showsCancelButton, autoStart: m.autoStartInProgress)
    }

    private let lockStates: [(Bool, Bool)] = [(true, false), (false, false), (true, true), (false, true)]

    /// 정상 상태는 **전체판**(점검표 5행 + 카운트다운)이 모든 로케일·잠금 상태에서 들어간다.
    func testTheFullChecklistFitsInTheNormalStateInEveryLocale() throws {
        for loc in locales { for (locked, held) in lockStates { for auto in [false, true] {
            let h = try height(.full, loc, anomalies: [], locked: locked, held: held, auto: auto)
            XCTAssertLessThanOrEqual(h, L.availableHeight, "\(loc) locked=\(locked) held=\(held) auto=\(auto): 전체판 \(h)pt")
        }}}
    }

    /// 이상이 있어도 들어가는 판이 있다 — ViewThatFits의 뒤쪽 후보(이상·시작·해제 안내는 어느 판에서도 남는다).
    ///   · Ready 중에 실제로 생길 수 있는 조합(배터리 · 동작 권한, 방어적으로 감압 위반 잠금 하나 더)은 **최소판**(Mode·Gas 행 유지)이 들어간다.
    ///   · 모든 이상을 한꺼번에 둔 최악(대부분 Ready 진입 자체를 막는 조건이라 실제로는 겹치지 않는다)도 **마지막 후보**(점검표를 접고
    ///     이상을 위험도 순 셋으로 자른 alertsCapped)가 들어간다 — 어떤 경우에도 해제 안내가 캔버스 밖으로 밀리지 않는다.
    ///   · 이상은 점검표 행을 모두 접은 뒤에만 잘린다 — 이상을 모두 그리는 alertsOnly가 먼저다.
    func testAFittingVariantExistsForEveryAnomalyComboInEveryLocale() throws {
        let realistic: [[ReadyPreDiveAnomaly]] = [
            [.batteryLow(percent: 18)], [.motionOff], [.batteryLow(percent: 4), .motionOff],
            [.decoViolationLockout, .batteryLow(percent: 8), .motionOff],
        ]
        let worst: [ReadyPreDiveAnomaly] = [.decoViolationLockout, .healthKitOff, .sensorNotReady(.permissionDenied),
                                            .motionOff, .batteryLow(percent: 4)]
        var fullHolds = 0, total = 0
        for loc in locales { for (locked, held) in lockStates { for auto in [false, true] {
            for combo in realistic {
                total += 1
                let minimal = try height(.minimal, loc, anomalies: combo, locked: locked, held: held, auto: auto)
                XCTAssertLessThanOrEqual(minimal, L.availableHeight,
                                         "\(loc) \(combo) locked=\(locked) held=\(held) auto=\(auto): 최소판 \(minimal)pt > \(L.availableHeight)")
                if try height(.full, loc, anomalies: combo, locked: locked, held: held, auto: auto) <= L.availableHeight { fullHolds += 1 }
            }
            // 마지막 후보(alertsCapped): 모든 이상을 넣어도(앞의 셋만 그린다), 그리고 다섯 가지 중 어떤 셋이 겹쳐도 들어간다.
            var triples: [[ReadyPreDiveAnomaly]] = [worst]
            for i in 0..<worst.count { for j in (i + 1)..<worst.count { for k in (j + 1)..<worst.count {
                triples.append([worst[i], worst[j], worst[k]])
            }}}
            for combo in triples {
                let last = try height(.alertsCapped, loc, anomalies: combo, locked: locked, held: held, auto: auto)
                XCTAssertLessThanOrEqual(last, L.availableHeight,
                                         "\(loc) \(combo) locked=\(locked) held=\(held) auto=\(auto): 마지막 후보 \(last)pt > \(L.availableHeight)")
            }
        }}}
        // 자른 뒤에도 가장 위험한 것이 남는다(위험도 순 앞에서부터).
        XCTAssertEqual(L.shownAnomalies(worst, variant: .alertsCapped), Array(worst.prefix(L.maxAlertsInLastVariant)))
        for v in L.Variant.allCases where v != .alertsCapped {
            XCTAssertEqual(L.shownAnomalies(worst, variant: v), worst, "마지막 후보가 아닌 판(\(v))에서 이상을 잘랐다")
        }
        print("DATUM-READY full variant holds in \(fullHolds)/\(total) realistic anomaly layouts; the rest fold to compact/minimal")
        XCTAssertLessThan(L.Variant.minimal.rows.count, L.Variant.compact.rows.count)
        XCTAssertLessThan(L.Variant.compact.rows.count, L.Variant.full.rows.count)
        XCTAssertEqual(L.Variant.minimal.rows, [.mode, .gas], "최소판에서도 1순위 MODE와 가스는 남는다")
        XCTAssertEqual(L.Variant.alertsOnly.rows, [])
        XCTAssertEqual(L.Variant.alertsCapped.rows, [])
        XCTAssertEqual(L.Variant.allCases, [.full, .compact, .minimal, .alertsOnly, .alertsCapped],
                       "후보 순서가 바뀌었다 — ViewThatFits는 앞에서부터 고른다")
    }

    /// ViewThatFits가 고르는 판(들어가는 첫 후보)을 식으로 따라가, 이상이 잘리는 것은 점검표를 모두 접어도 넘칠 때뿐인지 본다.
    ///   리뷰 반영(2026-09-28)으로 최소판이 2행(Mode·Gas)이 되자, 영어의 최악 조합이 1행 최소판에서는 다섯 줄을 모두 그리던 것이
    ///   셋으로 잘리는 후보로 떨어졌다(재캡처에서 발견 — 배터리 4 %와 동작 권한 줄이 사라졌다). 이상을 모두 그리는 alertsOnly가
    ///   그 사이를 메운다.
    func testAnomaliesAreCutOnlyWhenNothingElseFits() throws {
        let worst: [ReadyPreDiveAnomaly] = [.decoViolationLockout, .healthKitOff, .sensorNotReady(.permissionDenied),
                                            .motionOff, .batteryLow(percent: 4)]
        var keptAll = 0, total = 0
        var keptAllByLocale: [String: Bool] = [:]
        for loc in locales { for (locked, held) in lockStates { for auto in [false, true] {
            total += 1
            var chosen: L.Variant?
            for v in L.Variant.allCases {
                if try height(v, loc, anomalies: worst, locked: locked, held: held, auto: auto) <= L.availableHeight { chosen = v; break }
            }
            let v = try XCTUnwrap(chosen, "\(loc) locked=\(locked) held=\(held) auto=\(auto): 들어가는 후보가 없다")
            if v == .alertsCapped {
                let uncapped = try height(.alertsOnly, loc, anomalies: worst, locked: locked, held: held, auto: auto)
                XCTAssertGreaterThan(uncapped, L.availableHeight, "\(loc): 이상을 모두 그릴 수 있는데 잘랐다")
            } else {
                keptAll += 1
            }
            if locked && !held && !auto { keptAllByLocale[loc] = (v != .alertsCapped) }
        }}}
        // 대표 로케일(영어·한국어)의 잠긴 Ready는 최악 조합에서도 다섯 줄을 모두 그린다(재캡처에서 영어가 잘렸던 상태).
        XCTAssertEqual(keptAllByLocale["en"], true, "영어 잠긴 Ready가 최악 조합의 이상을 잘랐다")
        XCTAssertEqual(keptAllByLocale["ko"], true, "한국어 잠긴 Ready가 최악 조합의 이상을 잘랐다")
        print("DATUM-READY worst combo keeps all 5 anomalies in \(keptAll)/\(total) layouts; locked by locale: \(keptAllByLocale.sorted { $0.key < $1.key })")
    }

    /// 뷰 구조가 contentHeight 식과 같다 — ViewThatFits 세 후보, 캔버스 기하.
    func testTheViewStructureMatchesTheBudgetFormula() throws {
        let view = compact(try source("watch Watch App/Components/Datum/DatumReadyOverlay.swift"))
        XCTAssertTrue(view.contains("ViewThatFits(in: .vertical) { content(.full) content(.compact) content(.minimal) content(.alertsOnly) content(.alertsCapped) }"))
        XCTAssertTrue(view.contains("if !variant.rows.isEmpty { checklist(variant.rows) }"), "점검표를 접는 판에서 빈 규칙선 블록이 남는다(식과 다르다)")
        // 2.2 리뷰(2026-09-28)로 의도적으로 바꾼 기대값: 판은 오버레이 틀이 아니라 **물리 화면 높이**에 놓인다(`.frame(height: screenHeight,
        //   alignment: .top)`) — DiveMainView의 실오버레이에서 틀이 화면보다 약 5.5pt 길어 예산(217 — 울트라 1·2 화면)보다 큰 판이 골라질 수
        //   있었다. 울트라 3 화면은 257이라 예산이 6pt 더 크다(더 작은 쪽인 217을 잰다). 근거와 캡처는 DatumClassicFillTests.
        XCTAssertTrue(view.contains(".padding(.top, L.topInset) .padding(.bottom, L.bottomInset) .frame(height: screenHeight, alignment: .top) .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) .ignoresSafeArea()"),
                      "캔버스 기하가 아니다 — 예산을 잰 높이와 실제 높이가 다르다")
        XCTAssertTrue(view.contains("VStack(alignment: .leading, spacing: L.blockSpacing) {"))
        XCTAssertGreaterThanOrEqual(L.topInset, 28, "READY가 시스템 시계 행(y 8..28)에 들어간다")
        XCTAssertEqual(L.availableHeight, ReadyOverlayLayout.availableHeight, "종전 오버레이와 같은 캔버스 예산이 아니다")
    }

    // MARK: - 폭(14개 로케일, 축소 없음)

    func testLabelsAndValuesFitTheirColumnsInEveryLocale() throws {
        let labelFont = font(L.labelSize, .heavy)
        let valueFont = font(L.valueSize, .semibold, mono: true)
        for loc in locales {
            for key in ["ready.check.mode", "label.gas", "label.depth", "ready.check.water"] {
                let w = width(try value(key, loc), labelFont)
                XCTAssertLessThanOrEqual(w, L.labelColumnWidth - 4, "\(loc) \(key) 라벨 \(w)pt — 값 열과 붙거나 겹친다")
            }
            // 모드 이름은 값 열에 들어가지 않으면 한 단계(12pt) — 그 크기에서는 반드시 들어간다.
            let modeText = try value("dive_mode.scuba", loc)
            let modeSize = L.valueSize(for: modeText)
            let mode = width(modeText, font(modeSize, .semibold, mono: true))
            XCTAssertLessThanOrEqual(mode, L.valueColumnWidth, "\(loc) 모드 이름 \(mode)pt @\(modeSize)")
            for key in ["ready.water_sea", "ready.water_fresh"] {
                XCTAssertLessThanOrEqual(width(try value(key, loc), valueFont), L.valueColumnWidth, "\(loc) \(key)")
            }
            let countdown = width(try value("ready.auto_cancel", loc), font(L.countdownLabelSize, .heavy)) + 4
                + width("29:59", font(L.countdownValueSize, .semibold, mono: true))
            XCTAssertLessThanOrEqual(countdown, L.contentWidth, "\(loc) 자동 해제 줄")
            let autoStart = width(String(format: try value("ready.auto_start_fmt", loc), 10, 10), font(L.autoStartSize, .heavy))
            XCTAssertLessThanOrEqual(autoStart, L.contentWidth, "\(loc) 자동 시작 줄(축소 없음)")
            XCTAssertLessThanOrEqual(width(try value("button.cancel", loc), font(L.cancelSize, .bold)) + 40, L.contentWidth, "\(loc) 취소 버튼")
        }
        XCTAssertLessThanOrEqual(width("GF", labelFont), L.labelColumnWidth - 4)
        for v in ["EAN40", "70/85", "AIR"] { XCTAssertLessThanOrEqual(width(v, valueFont), L.valueColumnWidth, v) }
        let depth = width("88.8", valueFont) + 2 + width("ft", font(L.labelSize, .semibold))
        XCTAssertLessThanOrEqual(depth, L.valueColumnWidth)
    }
}
