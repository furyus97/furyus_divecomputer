//
//  FreediveAlertCueTests.swift
//  watch Watch AppTests
//
//  2.2 (2026-09) 프리다이빙 정보 알림 — 배너·햅틱·설정 저장의 계약.
//   1. 한 줄 배너가 14개 로케일에서 축소 없이 들어간다(워치 런타임 UIFont로 잰다 — em 근사 금지).
//   2. 시스템 시계 아래에서 시작하고, 탭을 받지 않고, 모달이 아니다(소스 계약, 주석 제외).
//   3. 알림마다 햅틱이 다르고 기존 프리다이브 햅틱과 겹치지 않는다(목표만 기존 .success).
//   4. 새 설정 필드는 구버전 블롭에서 꺼짐으로 풀리고, WatchConnectivity 설정 왕복에서 살아남는다.
//

import XCTest
import UIKit
import WatchKit
@testable import watch_Watch_App

@MainActor
final class FreediveAlertCueTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 뺀 한 줄 소스 — 계약 검사가 주석 속 인용을 코드로 착각하지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func width(_ s: String, _ font: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    // MARK: - 1. 폭

    /// 가장 긴 라벨 + 가장 긴 값이 축소 없이 한 줄에 든다. 값은 숫자 고정폭(monospacedDigit)으로 잰다.
    ///   가장 긴 값: 수심은 세 자리(피트 목표 상한 100 m = 328 ft, 표지는 더 깊을 수 있어 888로), 시간은 20:00.
    func testCueFitsOnOneLineInEveryLocaleWithoutShrinking() throws {
        let labelFont = UIFont.systemFont(ofSize: FreediveAlertCueLayout.labelSize, weight: .heavy)
        let valueFont = UIFont.monospacedDigitSystemFont(ofSize: FreediveAlertCueLayout.valueSize, weight: .semibold)
        let values = ["888 ft", "888 m", "20:00", "15:00"]
        let widestValue = values.map { width($0, valueFont) }.max() ?? 0
        var worst: (CGFloat, String) = (0, "")
        for loc in locales {
            for key in ["freedive.cue.depth", "freedive.cue.target", "freedive.cue.time", "freedive.compact.rest_time"] {
                let label = try value(key, loc)
                XCTAssertFalse(label.isEmpty, "\(loc) \(key)")
                let total = width(label, labelFont) + widestValue
                if total > worst.0 { worst = (total, "\(loc) \(key) '\(label)'") }
                XCTAssertLessThanOrEqual(total, FreediveAlertCueLayout.maxTextWidth,
                                         "\(loc) \(key) '\(label)': \(total)pt > \(FreediveAlertCueLayout.maxTextWidth)pt")
            }
        }
        XCTAssertGreaterThan(worst.0, 0, "측정이 아무것도 재지 않았다")
        XCTAssertGreaterThanOrEqual(FreediveAlertCueLayout.labelSize, 8, "8pt 하한")
    }

    /// 아래 밴드: 페이지 점(하단 ~6pt) 위에 앉고, 위 가장자리가 시계(y 8..28)는 물론 히어로 값 영역에도 닿지 않는다.
    ///   높이는 값 글꼴의 줄 높이 + 상하 패딩으로 넉넉히 잡는다. 캔버스 폭(205) 안이다.
    func testCueSitsInTheBottomBandAboveThePageDots() {
        let valueLine = UIFont.systemFont(ofSize: FreediveAlertCueLayout.valueSize, weight: .semibold).lineHeight
        let height = valueLine + FreediveAlertCueLayout.verticalPadding * 2 + 2   // 테두리 여유
        let top = 251 - FreediveAlertCueLayout.bottomInset - height
        XCTAssertGreaterThanOrEqual(FreediveAlertCueLayout.bottomInset, 12, "페이지 점을 가린다")
        XCTAssertGreaterThan(top, 190, "배너 위 가장자리 \(top)pt — 아래 밴드(보조 값)를 넘어 히어로 값에 닿는다")
        XCTAssertEqual(FreediveAlertCueLayout.maxTextWidth + FreediveAlertCueLayout.outerInset * 2
                       + FreediveAlertCueLayout.horizontalPadding * 2 + FreediveAlertCueLayout.spacing, 205)
    }

    // MARK: - 2. 소스 계약

    func testCueViewIsOneLineUnscaledAndNeverTakesTaps() throws {
        let s = compact(try source("watch Watch App/FreediveAlertCue.swift"))
        XCTAssertEqual(s.components(separatedBy: ".lineLimit(1) .fixedSize()").count - 1, 2, "라벨·값 모두 한 줄 고정, 폭 고정")
        XCTAssertFalse(s.contains("minimumScaleFactor"), "축소 금지 — 폭은 테스트가 보장한다")
        XCTAssertTrue(s.contains(".allowsHitTesting(false)"), "배너가 아래 컨트롤의 탭을 삼키면 안 된다")
        XCTAssertTrue(s.contains(".padding(.bottom, FreediveAlertCueLayout.bottomInset)"))
        XCTAssertTrue(s.contains(".frame(maxWidth: .infinity, maxHeight: .infinity) .ignoresSafeArea() .allowsHitTesting(false)"),
                      "화면 기준 배치(세이프 에어리어 무시) — 계기 캔버스와 같은 좌표")
        XCTAssertTrue(s.contains(".background(Capsule().fill(Color.black))"), "채운 색 타일 금지 — 페이지와 같은 검정")
        XCTAssertFalse(s.contains(".alert(") || s.contains(".sheet(") || s.contains("fullScreenCover"), "모달 금지")
        XCTAssertFalse(s.lowercased().contains("underwaterdepth"), "수중 세션 밖에서 조용히 무시되는 햅틱 금지")
    }

    func testDiveMainViewRoutesEveryAlertEventToTheCueAndLetsWarningsWin() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(s.contains(".modifier(FreediveAlertCueOverlay( cue: (effectiveDiveMode == .freedive && !freediveWarningBannerShown) ? freediveCue : nil,"),
                      "경고 배너(warn/danger)가 떠 있으면 정보 배너는 그리지 않는다")
        XCTAssertTrue(s.contains("private var freediveWarningBannerShown: Bool { freediveBanner.map { $0.kind != .info } ?? false }"))
        for route in ["case .targetDepthReached(let meters): presentFreediveCue(.targetDepth(meters: meters, unit: settingsManager.settings.depthUnit))",
                      "case .depthMark(let meters): presentFreediveCue(.depthMark(meters: meters, unit: settingsManager.settings.depthUnit))",
                      "case .diveTimeMark(let seconds): presentFreediveCue(.diveTime(seconds: seconds))",
                      "case .restTimeReached(let seconds): presentFreediveCue(.rest(seconds: seconds))",
                      "presentFreediveCue(.targetTime(seconds: s.staTargetTime))"] {
            XCTAssertTrue(s.contains(route), "배선 없음: \(route)")
        }
        // 목표 알림은 확장이지 복제가 아니다 — 옛 배너 경로가 남아 두 번 울리지 않게.
        XCTAssertFalse(s.contains("showFreediveBanner(\"freedive.alert.target\".localized"))
    }

    /// (2.2 리뷰) 오버레이 순서: 정보 배너는 전체 화면 'NO DEPTH SENSOR'와 세션 종료 확인보다 **먼저** 붙어야 그것들에 덮인다.
    ///   첫 판은 둘 다의 뒤에 붙어 경고 지시 위에 검정 캡슐이 그려질 수 있었다 — 문자열 존재만 보던 테스트는 이를 못 잡았다.
    func testCueOverlayIsAttachedBelowTheFullScreenWarningsAndTheEndPrompt() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let cue = try XCTUnwrap(s.range(of: ".modifier(FreediveAlertCueOverlay("), "배너 모디파이어 없음").lowerBound
        let ready = try XCTUnwrap(s.range(of: "if isReadyMode && !isDiving { readyModeOverlayView")).lowerBound
        let noDepth = try XCTUnwrap(s.range(of: "if sensorManager.depthAvailability.isUnavailable, depthUnavailableWarningApplies, !showDiveEndConfirmation { transientDepthUnavailableView }")).lowerBound
        let endPrompt = try XCTUnwrap(s.range(of: "if effectiveDiveMode == .freedive, showFreediveEndPrompt { freediveEndPromptOverlay")).lowerBound
        let warningBanner = try XCTUnwrap(s.range(of: "if effectiveDiveMode == .freedive, let banner = freediveBanner { freediveBannerView(banner)")).lowerBound
        XCTAssertLessThan(ready, cue, "배너는 body 체인 안(Ready 오버레이 뒤)에 있다")
        XCTAssertLessThan(cue, noDepth, "전체 화면 NO DEPTH SENSOR가 배너를 덮어야 한다")
        XCTAssertLessThan(cue, endPrompt, "세션 종료 확인이 배너를 덮어야 한다")
        XCTAssertLessThan(cue, warningBanner)
        XCTAssertEqual(s.components(separatedBy: ".modifier(FreediveAlertCueOverlay(").count - 1, 1, "배너는 한 번만 붙는다")
    }

    /// (2.2 리뷰) 표시 게이트 배선: 햅틱·배너·VoiceOver 모두 게이트를 거치고, 전체 화면 경고 술어는 오버레이와 같은 식이다.
    func testPresentFreediveCueGoesThroughTheGate() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let fn = try XCTUnwrap(s.range(of: "private func presentFreediveCue(_ cue: FreediveAlertCue) {"))
        let body = String(s[fn.upperBound...].prefix(900))
        XCTAssertTrue(body.contains("let gate = FreediveAlertCueGate.decide(isTarget: cue.haptic == .targetReached, warningBannerShown: freediveWarningBannerShown, fullScreenWarningShown: freediveDepthUnavailableOverlayShown, endPromptShown: showFreediveEndPrompt)"))
        XCTAssertTrue(body.contains("if gate.playHaptic { cue.haptic.play() }"), "햅틱도 게이트 뒤 — 보이지 않는 진동 금지")
        XCTAssertTrue(body.contains("guard gate.showBanner else {"))
        XCTAssertTrue(body.contains("if gate.announce { AccessibilityNotification.Announcement(cue.announcement).post() }"))
        let hapticAt = try XCTUnwrap(body.range(of: "cue.haptic.play()")).lowerBound
        let gateAt = try XCTUnwrap(body.range(of: "FreediveAlertCueGate.decide(")).lowerBound
        XCTAssertLessThan(gateAt, hapticAt, "게이트를 묻기 전에 진동하면 안 된다")
        XCTAssertTrue(s.contains("private var freediveDepthUnavailableOverlayShown: Bool { sensorManager.depthAvailability.isUnavailable && depthUnavailableWarningApplies && !showDiveEndConfirmation }"),
                      "오버레이와 같은 술어")
    }

    /// 게이트 표 — 경고가 이긴다. 목표 도달은 2.1까지 있던 알림이라 햅틱은 항상.
    func testCueGateTable() {
        typealias G = FreediveAlertCueGate
        let clear = G.decide(isTarget: false, warningBannerShown: false, fullScreenWarningShown: false, endPromptShown: false)
        XCTAssertEqual(clear, G.Decision(playHaptic: true, showBanner: true, announce: true))
        for (w, f, e) in [(true, false, false), (false, true, false), (false, false, true), (true, true, true)] {
            XCTAssertEqual(G.decide(isTarget: false, warningBannerShown: w, fullScreenWarningShown: f, endPromptShown: e),
                           G.Decision(playHaptic: false, showBanner: false, announce: false), "\(w) \(f) \(e)")
            XCTAssertEqual(G.decide(isTarget: true, warningBannerShown: w, fullScreenWarningShown: f, endPromptShown: e),
                           G.Decision(playHaptic: true, showBanner: true, announce: false), "목표 \(w) \(f) \(e)")
        }
        XCTAssertEqual(G.decide(isTarget: true, warningBannerShown: false, fullScreenWarningShown: false, endPromptShown: false),
                       G.Decision(playHaptic: true, showBanner: true, announce: true))
    }

    // MARK: - 3. 햅틱

    func testHapticPatternsAreDistinctAndDoNotReuseExistingFreediveHaptics() {
        let patterns = FreediveAlertHaptic.allCases.map(\.steps)
        XCTAssertEqual(Set(patterns.map { $0.map(\.rawValue) }).count, FreediveAlertHaptic.allCases.count, "패턴이 서로 달라야 한다")
        XCTAssertEqual(FreediveAlertHaptic.targetReached.steps, [.success], "목표 도달은 기존 햅틱 그대로")
        // 프리다이브 세션이 이미 쓰는 햅틱: 잠수 시작·종료, 시간 한계·빠른 상승, 휴식 부족, 센서 상실·배터리 위험,
        //   배터리 주의·종료 확인·잔류 질소(notification), 버튼·제어 페이지 탭(click). (2.2 리뷰 — 첫 판은 뒤의 둘을 빠뜨렸다.)
        let existing = Set([WKHapticType.start, .stop, .directionUp, .retry, .failure, .notification, .click].map(\.rawValue))
        for h in FreediveAlertHaptic.allCases where h != .targetReached {
            XCTAssertTrue(Set(h.steps.map(\.rawValue)).isDisjoint(with: existing), "\(h): 기존 경고 햅틱과 겹친다")
            XCTAssertFalse(h.steps.contains(.success), "\(h): 목표 도달과 같은 햅틱")
        }
    }

    // MARK: - 배너 값

    func testCueValuesFollowTheDepthUnitAndClock() {
        XCTAssertEqual(FreediveAlertCue.depthMark(meters: 10, unit: .meters).value, "10 m")
        XCTAssertEqual(FreediveAlertCue.depthMark(meters: 6.096, unit: .feet).value, "20 ft")
        XCTAssertEqual(FreediveAlertCue.targetDepth(meters: 30, unit: .feet).value, "98 ft")
        XCTAssertEqual(FreediveAlertCue.diveTime(seconds: 90).value, "1:30")
        XCTAssertEqual(FreediveAlertCue.rest(seconds: 120).value, "2:00")
        XCTAssertEqual(FreediveAlertCue.targetTime(seconds: 1200).value, "20:00")
        XCTAssertEqual(FreediveAlertCue.depthMark(meters: 10, unit: .meters).labelKey, "freedive.cue.depth")
        XCTAssertEqual(FreediveAlertCue.rest(seconds: 1).haptic, .restReached)
        XCTAssertEqual(FreediveAlertCue.rest(seconds: 120).labelKey, "freedive.compact.rest_time",
                       "휴식 배너는 계기의 휴식 경과 칸과 같은 라벨 — 'REST 2:00'은 남은 시간으로도 읽혔다")
        XCTAssertEqual(FreediveAlertCue.diveTime(seconds: 90).announcement, "\("freedive.cue.time".localized) 1:30")
    }

    /// 첫 판의 'freedive.cue.rest'는 계기 키로 대체됐다 — 다시 쓰이거나 문자열에 남지 않는다.
    func testRestCueReusesTheInstrumentLabelKey() throws {
        XCTAssertFalse(compact(try source("watch Watch App/FreediveAlertCue.swift")).contains("\"freedive.cue.rest\""))
        for loc in locales {
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            XCTAssertFalse(strings.contains("\"freedive.cue.rest\""), "\(loc): 쓰지 않는 키")
        }
    }

    func testWatchSettingsToggleKeysExistInEveryLocale() throws {
        for loc in locales {
            for key in ["freedive.alerts.depth", "freedive.alerts.time", "freedive.alerts.rest"] {
                XCTAssertFalse(try value(key, loc).isEmpty, "\(loc) \(key)")
            }
        }
        // 영어가 그대로 남은 번역이 없다.
        for key in ["freedive.cue.target", "freedive.alerts.depth"] {
            let en = try value(key, "en")
            for loc in locales where !["en"].contains(loc) {
                XCTAssertNotEqual(try value(key, loc), en, "\(loc) \(key): 영어 그대로")
            }
        }
    }

    // MARK: - 4. 저장 · 동기화

    /// 2.1까지의 블롭(새 키 없음)은 전부 꺼짐 + 기본 간격으로 풀리고, 기존 값은 그대로다.
    func testLegacyFreediveSettingsDecodeWithAlertsOff() throws {
        let legacy = """
        {"targetDepth":42,"maxDiveTime":200,"surfaceIntervalMultiplier":2.5,"minSurfaceInterval":150,
         "staTargetTime":240,"dynTargetDistance":100,"enableBlackoutWarning":false,
         "enableSurfaceIntervalWarning":true,"enableTargetAlarm":true,"depthStyle":"FIM",
         "dynPoolLength":25,"dynPoolLengthIsYards":true}
        """
        let s = try JSONDecoder().decode(FreediveSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(s.targetDepth, 42)
        XCTAssertEqual(s.depthStyle, .fim)
        XCTAssertTrue(s.dynPoolLengthIsYards)
        XCTAssertFalse(s.enableDepthIntervalAlert)
        XCTAssertEqual(s.depthIntervalMeters, 10)
        XCTAssertFalse(s.enableDiveTimeAlert)
        XCTAssertEqual(s.diveTimeIntervalSec, 30)
        XCTAssertFalse(s.enableRestTimeAlert)
        XCTAssertEqual(s.restTimeAlertSec, 120)
    }

    /// 새 키의 타입이 틀려도(미래 빌드·손상) 설정 전체가 무너지지 않는다.
    func testWrongTypedAlertKeyDoesNotBreakTheWholeSettings() throws {
        let odd = #"{"targetDepth":25,"enableDepthIntervalAlert":"yes","depthIntervalMeters":"ten"}"#
        let s = try JSONDecoder().decode(FreediveSettings.self, from: Data(odd.utf8))
        XCTAssertEqual(s.targetDepth, 25)
        XCTAssertFalse(s.enableDepthIntervalAlert)
        XCTAssertEqual(s.depthIntervalMeters, 10)
    }

    /// 아이폰 → 워치 설정 동기화는 AppSettings 전체를 JSON으로 보낸다 — 새 값이 왕복에서 살아남는다.
    func testAlertSettingsSurviveTheAppSettingsRoundTrip() throws {
        var app = AppSettings()
        app.freediveSettings.enableDepthIntervalAlert = true
        app.freediveSettings.depthIntervalMeters = 6.096
        app.freediveSettings.enableDiveTimeAlert = true
        app.freediveSettings.diveTimeIntervalSec = 45
        app.freediveSettings.enableRestTimeAlert = true
        app.freediveSettings.restTimeAlertSec = 150
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(app))
        XCTAssertTrue(back.freediveSettings.enableDepthIntervalAlert)
        XCTAssertEqual(back.freediveSettings.depthIntervalMeters, 6.096, accuracy: 1e-9)
        XCTAssertTrue(back.freediveSettings.enableDiveTimeAlert)
        XCTAssertEqual(back.freediveSettings.diveTimeIntervalSec, 45)
        XCTAssertTrue(back.freediveSettings.enableRestTimeAlert)
        XCTAssertEqual(back.freediveSettings.restTimeAlertSec, 150)
    }
}
