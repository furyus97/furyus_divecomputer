//
//  FreediveAlertSettingsTests.swift
//  DiveComputerTests
//
//  2.2 (2026-09) 프리다이빙 정보 알림 — 아이폰 쪽 계약.
//   · 새 필드는 구버전 블롭에서 꺼짐으로 풀린다(아이폰 사본). 워치 사본과 필드·기본값·키가 같다(WC 동기화).
//   · 스테퍼는 표시 단위 격자로 움직인다 — 피트 사용자가 30·35·40 ft 같은 둥근 값에 닿는다.
//   · 새 문구가 14개 로케일에 있고, 형식 문자열의 %@ 개수가 맞고, 안전·의학 주장을 하지 않는다.
//   · 진입점: 다이브 모드 설정의 프리다이빙 영역과 로그 상세 프리다이빙 영역에 한 줄씩(소스 계약, 주석 제외).
//

import XCTest
@testable import DiveComputer

@MainActor
final class FreediveAlertSettingsTests: XCTestCase {

    private let locales = ["en", "ko", "ja", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func value(_ key: String, _ locale: String) throws -> String? {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        return nil
    }

    // MARK: - 저장 · 동기화

    func testLegacyFreediveSettingsDecodeWithAlertsOff() throws {
        let legacy = """
        {"targetDepth":35,"maxDiveTime":180,"surfaceIntervalMultiplier":2,"minSurfaceInterval":120,
         "staTargetTime":180,"dynTargetDistance":75,"enableBlackoutWarning":false,
         "enableSurfaceIntervalWarning":true,"enableTargetAlarm":true,"depthStyle":"CWT",
         "dynPoolLength":25,"dynPoolLengthIsYards":false}
        """
        let s = try JSONDecoder().decode(FreediveSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(s.targetDepth, 35)
        XCTAssertFalse(s.enableDepthIntervalAlert)
        XCTAssertEqual(s.depthIntervalMeters, 10)
        XCTAssertFalse(s.enableDiveTimeAlert)
        XCTAssertEqual(s.diveTimeIntervalSec, 30)
        XCTAssertFalse(s.enableRestTimeAlert)
        XCTAssertEqual(s.restTimeAlertSec, 120)
    }

    /// 2.1 앱 설정 블롭 전체 — 중첩된 freediveSettings에 새 키가 없어도 AppSettings가 통째로 무너지지 않는다.
    func testLegacyAppSettingsBlobStillDecodes() throws {
        let legacy = #"{"freediveSettings":{"targetDepth":22,"enableTargetAlarm":false}}"#
        let app = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(app.freediveSettings.targetDepth, 22)
        XCTAssertFalse(app.freediveSettings.enableTargetAlarm)
        XCTAssertFalse(app.freediveSettings.enableRestTimeAlert)
    }

    func testAlertSettingsRoundTrip() throws {
        var s = FreediveSettings()
        s.enableDepthIntervalAlert = true
        s.depthIntervalMeters = 7.62
        s.enableDiveTimeAlert = true
        s.diveTimeIntervalSec = 60
        s.enableRestTimeAlert = true
        s.restTimeAlertSec = 240
        let back = try JSONDecoder().decode(FreediveSettings.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(back.enableDepthIntervalAlert)
        XCTAssertEqual(back.depthIntervalMeters, 7.62, accuracy: 1e-9)
        XCTAssertTrue(back.enableDiveTimeAlert)
        XCTAssertEqual(back.diveTimeIntervalSec, 60)
        XCTAssertTrue(back.enableRestTimeAlert)
        XCTAssertEqual(back.restTimeAlertSec, 240)
    }

    /// 아이폰·워치 사본이 같은 필드·기본값·코딩 키를 가진다 — 한쪽만 고치면 동기화가 조용히 값을 버린다.
    func testPhoneAndWatchCopiesDeclareTheSameAlertFields() throws {
        let phone = compact(try source("DiveComputer/Models.swift"))
        let watch = compact(try source("watch Watch App/Models.swift"))
        let declarations = [
            "var enableDepthIntervalAlert: Bool = false", "var depthIntervalMeters: Double = 10.0",
            "var enableDiveTimeAlert: Bool = false", "var diveTimeIntervalSec: Int = 30",
            "var enableRestTimeAlert: Bool = false", "var restTimeAlertSec: Int = 120",
            "case enableDepthIntervalAlert, depthIntervalMeters",
            "case enableDiveTimeAlert, diveTimeIntervalSec",
            "case enableRestTimeAlert, restTimeAlertSec",
            "self.enableDepthIntervalAlert = (try? container.decodeIfPresent(Bool.self, forKey: .enableDepthIntervalAlert)) ?? false",
            "self.depthIntervalMeters = (try? container.decodeIfPresent(Double.self, forKey: .depthIntervalMeters)) ?? 10.0",
            "self.restTimeAlertSec = (try? container.decodeIfPresent(Int.self, forKey: .restTimeAlertSec)) ?? 120",
        ]
        for d in declarations {
            XCTAssertTrue(phone.contains(d), "아이폰 사본에 없음: \(d)")
            XCTAssertTrue(watch.contains(d), "워치 사본에 없음: \(d)")
        }
    }

    // MARK: - 스테퍼(표시 단위 격자)

    func testMetricDepthStepperMovesByOneMetreAndClamps() {
        typealias S = FreediveAlertStepping
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 10, unit: .meters, up: true), 11)
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 10, unit: .meters, up: false), 9)
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 10.4, unit: .meters, up: true), 11, "격자로 스냅 후 한 칸")
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 10.4, unit: .meters, up: false), 10)
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 50, unit: .meters, up: true), 50)
        XCTAssertEqual(S.steppedDepthInterval(currentMeters: 3, unit: .meters, up: false), 3)
        XCTAssertFalse(S.canStepDepth(currentMeters: 50, unit: .meters, up: true))
        XCTAssertFalse(S.canStepDepth(currentMeters: 3, unit: .meters, up: false))
        XCTAssertTrue(S.canStepDepth(currentMeters: 10, unit: .meters, up: true))
    }

    /// 기본 10 m(= 32.8 ft)에서 한 번 누르면 35 / 30 ft — 그다음부터는 5 ft 격자 위다.
    func testFeetDepthStepperSnapsToRoundFeet() {
        typealias S = FreediveAlertStepping
        let up = S.steppedDepthInterval(currentMeters: 10, unit: .feet, up: true)
        let down = S.steppedDepthInterval(currentMeters: 10, unit: .feet, up: false)
        XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: up), 35, accuracy: 1e-3)
        XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: down), 30, accuracy: 1e-3)
        XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: S.steppedDepthInterval(currentMeters: up, unit: .feet, up: true)), 40, accuracy: 1e-3)
        XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: S.steppedDepthInterval(currentMeters: up, unit: .feet, up: false)), 30, accuracy: 1e-3)
        XCTAssertEqual(S.depthIntervalText(up, unit: .feet), "35 ft")
        XCTAssertEqual(S.depthIntervalText(10, unit: .meters), "10 m")
        XCTAssertEqual(UnitConversion.depthInFeet(fromMeters: S.steppedDepthInterval(currentMeters: 1, unit: .feet, up: false)), 10, accuracy: 1e-3,
                       "범위 아래 값은 하한으로")
    }

    func testSecondsStepperSnapsToItsGridAndClamps() {
        typealias S = FreediveAlertStepping
        XCTAssertEqual(S.steppedSeconds(current: 30, step: 15, range: S.timeRange, up: true), 45)
        XCTAssertEqual(S.steppedSeconds(current: 30, step: 15, range: S.timeRange, up: false), 15)
        XCTAssertEqual(S.steppedSeconds(current: 50, step: 15, range: S.timeRange, up: true), 60, "격자 밖 값은 격자로")
        XCTAssertEqual(S.steppedSeconds(current: 50, step: 15, range: S.timeRange, up: false), 45)
        XCTAssertEqual(S.steppedSeconds(current: 15, step: 15, range: S.timeRange, up: false), 15, "하한")
        XCTAssertEqual(S.steppedSeconds(current: 900, step: 15, range: S.restRange, up: true), 900, "상한")
        XCTAssertEqual(S.clock(120), "2:00")
        XCTAssertEqual(S.clock(45), "0:45")
        XCTAssertFalse(S.canStepSeconds(current: 600, range: S.timeRange, up: true), "상한 — 버튼을 끈다")
        XCTAssertFalse(S.canStepSeconds(current: 15, range: S.timeRange, up: false), "하한 — 버튼을 끈다")
        XCTAssertTrue(S.canStepSeconds(current: 15, range: S.timeRange, up: true))
        XCTAssertTrue(S.canStepSeconds(current: 900, range: S.restRange, up: false))
    }

    /// (2.2 리뷰) 범위 끝에서는 스테퍼 버튼이 **꺼진다** — nil 클로저를 넘긴다. 첫 판은 클로저 안의 guard로만 막아
    ///   끝에서도 버튼이 살아 있고 눌러도 아무 일이 없었다.
    func testSteppersDisableTheirButtonsAtTheRangeEnds() throws {
        let view = compact(try source("DiveComputer/FreediveAlertSettingsView.swift"))
        XCTAssertFalse(view.contains("guard FreediveAlertStepping.canStep"), "클로저 안의 guard — 버튼은 살아 있고 아무 일도 안 한다")
        XCTAssertEqual(view.components(separatedBy: "onIncrement: FreediveAlertStepping.canStep").count - 1, 2, "수심 스테퍼 + 초 스테퍼 헬퍼")
        XCTAssertEqual(view.components(separatedBy: "onDecrement: FreediveAlertStepping.canStep").count - 1, 2)
        XCTAssertEqual(view.components(separatedBy: ": nil").count - 1, 4, "네 버튼 모두 끝에서 nil")
        XCTAssertFalse(view.contains("} onIncrement: {"), "무조건 살아 있는 트레일링 클로저 스테퍼가 남지 않는다")
    }

    // MARK: - 문구

    private let newKeys = [
        "freedive.alerts.header", "freedive.alerts.depth", "freedive.alerts.time", "freedive.alerts.rest",
        "freedive.alerts.interval", "freedive.alerts.rest_at", "freedive.alerts.depth_note", "freedive.alerts.rest_note",
        "freedive.alerts.note",
        "freedive.analysis.title", "freedive.analysis.col_turn", "freedive.analysis.col_descent", "freedive.analysis.col_ascent",
        "freedive.analysis.col_bottom", "freedive.analysis.col_pace", "freedive.analysis.deepest", "freedive.analysis.avg_turn",
        "freedive.analysis.avg_time", "freedive.analysis.avg_descent", "freedive.analysis.avg_ascent", "freedive.analysis.avg_bottom",
        "freedive.analysis.avg_hold", "freedive.analysis.avg_distance", "freedive.analysis.best_pace", "freedive.analysis.avg_pace",
        "freedive.analysis.note_depth", "freedive.analysis.note_pace_fmt", "freedive.analysis.note_resampled",
        "freedive.analysis.note_incomplete", "freedive.analysis.note_incomplete_pace",
    ]

    func testNewKeysExistInEveryLocaleAndAreTranslated() throws {
        for loc in locales {
            for key in newKeys {
                let v = try value(key, loc)
                XCTAssertNotNil(v, "\(loc): \(key) 없음")
                XCTAssertFalse(v?.isEmpty ?? true, "\(loc): \(key) 비어 있음")
            }
        }
        for key in ["freedive.alerts.note", "freedive.analysis.note_depth", "freedive.alerts.rest_note",
                    "freedive.analysis.note_incomplete_pace"] {
            let en = try value(key, "en")
            for loc in locales where loc != "en" {
                XCTAssertNotEqual(try value(key, loc), en, "\(loc) \(key): 영어 그대로")
            }
        }
        // 재사용하는 기존 키도 있어야 한다.
        for key in ["freedive.stat.longest_static", "freedive.stat.longest_distance", "freedive.col.distance",
                    "freedive.col.time", "freedive.incomplete.note"] {
            for loc in locales { XCTAssertNotNil(try value(key, loc), "\(loc): \(key)") }
        }
    }

    /// 형식 문자열은 %@ 하나, 나머지 키에는 형식 지정자가 없다(값이 그대로 찍힌다).
    func testFormatSpecifiersMatch() throws {
        for loc in locales {
            for key in newKeys {
                let v = try XCTUnwrap(try value(key, loc))
                let specifiers = v.components(separatedBy: "%@").count - 1
                if key.hasSuffix("_fmt") {
                    XCTAssertEqual(specifiers, 1, "\(loc) \(key)")
                } else {
                    XCTAssertEqual(specifiers, 0, "\(loc) \(key)")
                }
                XCTAssertFalse(v.contains("%d") || v.contains("%1$") || v.contains("%s"), "\(loc) \(key)")
            }
        }
    }

    /// 정보 알림은 안전을 판정하지 않는다 — '안전하다'·'준비됐다'·블랙아웃 '감지/예방'을 말하지 않는다.
    ///   (블랙아웃은 '감지하지 못한다'는 부정문으로만 등장한다.)
    func testAlertCopyMakesNoSafetyOrMedicalClaims() throws {
        let en = try newKeys.filter { $0.hasPrefix("freedive.alerts.") }.compactMap { try value($0, "en") }.joined(separator: " ").lowercased()
        for banned in ["safe to", "safely", "ready to dive", "prevents", "detects blackout", "protect"] {
            XCTAssertFalse(en.contains(banned), "en: '\(banned)'")
        }
        XCTAssertTrue(en.contains("cannot detect blackout"))
        let ko = try newKeys.filter { $0.hasPrefix("freedive.alerts.") }.compactMap { try value($0, "ko") }.joined(separator: " ")
        for banned in ["안전합니다", "안전하게", "다이빙해도 됩니다", "준비 완료", "예방"] {
            XCTAssertFalse(ko.contains(banned), "ko: '\(banned)'")
        }
        XCTAssertTrue(ko.contains("감지하지 못"))
    }

    /// (2.2 리뷰) 휴식 알림은 휴식 부족 경고가 켜져 있으면 권장 휴식을 기다린다 — 설정 화면의 각주가 그 동작을 말한다.
    ///   첫 판의 각주('권장이 아닌 사용자 타이머')는 두 신호가 어긋나는 동작을 설명했다.
    func testRestNoteDescribesTheWaitForTheRecommendedRest() throws {
        let en = try XCTUnwrap(try value("freedive.alerts.rest_note", "en"))
        XCTAssertTrue(en.contains("recommended rest"))
        XCTAssertTrue(en.contains("waits"))
        XCTAssertFalse(en.contains("not a recommendation"), "옛 동작의 설명이 남지 않는다")
        let ko = try XCTUnwrap(try value("freedive.alerts.rest_note", "ko"))
        XCTAssertTrue(ko.contains("권장 휴식이 지날 때까지"))
    }

    /// (2.2 리뷰) 분석 카드의 각주는 화면에 보이는 것만 설명한다 — 속도 표가 없으면 속도 정의를 적지 않고,
    ///   DYN은 최고 페이스도 끊긴 잠수를 뺀다고 말한다.
    func testAnalysisCardNotesMatchWhatIsShown() throws {
        let card = compact(try source("DiveComputer/FreediveAnalysisCard.swift"))
        XCTAssertTrue(card.contains("if hasSpeedTable { note(\"freedive.analysis.note_depth\".localized) }"))
        XCTAssertTrue(card.contains("if hasIncomplete { note(\"freedive.analysis.note_incomplete_pace\".localized) }"))
        XCTAssertFalse(card.contains("FreediveAnalysisFormat.speedText(row."), "표 칸에는 단위를 붙이지 않는다(단위는 열 머리)")
        XCTAssertFalse(card.contains("FreediveAnalysisFormat.paceText(row."))
        XCTAssertTrue(card.contains(".accessibilityLabel(Text(accessibilityText(row, columns)))"), "VoiceOver는 행마다 열 이름·단위를 붙여 읽는다")
    }

    // MARK: - 진입점

    func testEntryPointsAreWired() throws {
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains("FreediveAlertSettingsSection(vm: vm).diveListRow()"))
        XCTAssertTrue(settings.contains("listSectionHeader(\"freedive.alerts.header\".localized)"))
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("freediveSubDiveSection logNotesSection FreediveAnalysisCard(log: log, depthUnit: viewModel.settings.depthUnit, accent: modeColor)"),
                      "분석 카드는 프리다이빙 세션 표(와 비어 있으면 그리지 않는 메모) 바로 아래")
        // 설정 화면의 스테퍼는 표시 단위 격자 함수를 쓴다(미터 스텝 고정 금지).
        let view = compact(try source("DiveComputer/FreediveAlertSettingsView.swift"))
        XCTAssertTrue(view.contains("FreediveAlertStepping.steppedDepthInterval(currentMeters: s.depthIntervalMeters, unit: unit, up: true)"))
        XCTAssertTrue(view.contains("if vm.settings.freediveDiscipline == .depth {"), "수심 간격은 수심 종목에만")
    }
}
