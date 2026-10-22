//
//  Audit21W1watchdivemainTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 점검) — W1 그룹(다이브 메인 뷰) 결함 13건의 회귀 테스트.
//
//   114  Ready가 거절되면 idle 0 m 계기판에 갇혔다 — idle 탈출구 · HK 꺼짐 분기의 Ready 요청 소비 · 거절 문구 순서
//   117/138  권한 거부 오버레이가 화면보다 커서 복구 안내·재시도가 잘렸고 닫기가 없었다
//   125  수중 재부팅 복구 대기 중 SURFACE / 비행금지 화면이 떴다(안전)
//   128  클래식 CRITICAL 배너가 배너 전체를 0.35까지 점멸했다(≈1.4:1)
//   135  클래식 안전정지 카드 머리줄이 두 줄로 접혔다
//   140  종료 확인창의 감압 줄이 상승률과 한 줄을 나눠 TTS가 잘렸다
//   141  자동 종료 경로에서 감압 위반 경고가 뜨지 않았다(안전 — 요약과 같은 래치를 본다)
//   142  종료 확인창이 고착 얕은 수심·감압 변형에서 캔버스를 넘었다
//   143  안전정지 미완료 타일 배너가 V5 히어로를 덮었다
//   145/181  Ready 오버레이가 화면보다 컸다
//   146  Ready 카운트다운이 0:00에 멈췄고 AUTO-START가 영어였다
//   147  복구 다이브 요약이 모르는 평균 수심을 'AVG 0.0 m'로 그렸다
//
//  폭과 줄은 근사하지 않는다(FreediveCompactLabelTests의 교훈) — 워치 런타임의 UIFont로 잰다. 뷰 트리는 테스트에서
//  잴 수 없으므로 세로 합은 뷰와 **같은 식**(DiveEndPromptLayout.contentHeight · ReadyOverlayLayout.contentHeight)에
//  실측 줄 높이를 넣어 비교하고, 뷰가 그 식의 구조를 유지하는지는 소스 계약으로 고정한다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class Audit21W1watchdivemainTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `//` 주석 줄을 걷어내고 공백을 한 칸으로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func mainView() throws -> String { compact(try source("watch Watch App/DiveMainView.swift")) }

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
            return String(line[eq.upperBound..<end.lowerBound])
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func font(_ size: CGFloat, _ weight: UIFont.Weight,
                      design: UIFontDescriptor.SystemDesign? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let design, let d = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f, .kern: kern]).width
    }

    private func lineHeight(_ f: UIFont) -> CGFloat { ceil(f.lineHeight) }

    /// 탐욕 줄바꿈 줄 수. 공백 없는 CJK는 글자 단위. 한 토큰이 폭보다 넓으면 nil(=단어 중간에서 끊긴다).
    /// `inflation`은 설계 여유 확인용 — 1.0이 런타임의 실제 폭이다.
    private func lineCount(_ text: String, _ f: UIFont, width limit: CGFloat, locale: String,
                           inflation: CGFloat = 1) -> Int? {
        var lines = 0
        for paragraph in text.components(separatedBy: "\n") {
            let tokens: [String] = cjk.contains(locale) ? paragraph.map(String.init)
                                                        : paragraph.split(separator: " ").map(String.init)
            let joiner = cjk.contains(locale) ? "" : " "
            var current = ""
            lines += 1
            for t in tokens {
                if width(t, f) * inflation > limit { return nil }
                let candidate = current.isEmpty ? t : current + joiner + t
                if width(candidate, f) * inflation <= limit { current = candidate } else { lines += 1; current = t }
            }
        }
        return lines
    }

    private func symbolSize(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight) throws -> CGSize {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size
    }

    /// 알람 문구의 형식 지정자를 가장 긴 실제 값으로 채운다(피트 한계 토큰 '131FT', 안전정지 '2:59').
    private func filled(_ s: String) -> String {
        var t = s
        for (pattern, replacement) in [("%(\\d\\$)?@", "131FT"), ("%(\\d\\$)?02d", "59"), ("%(\\d\\$)?d", "3")] {
            t = t.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return t
    }

    private let alarmKeys = [
        "alarm.ascent_caution", "alarm.ascent_critical", "alarm.ascent_warning", "alarm.ceiling_violation",
        "alarm.deco_required", "alarm.depth_sensor_limit", "alarm.depth_sensor_limit_near", "alarm.ndl_critical_msg",
        "alarm.ndl_dropping", "alarm.ndl_low", "alarm.ndl_zero", "alarm.ppo2_danger", "alarm.ppo2_high",
        "alarm.safety_stop_complete", "alarm.safety_stop_fmt", "alarm.safety_stop_return_fmt",
        "alarm.sensor_delay", "alarm.sensor_lost",
        "alarm.cns_warning", "alarm.cns_critical",   // v2.2 (lane B): CNS 산소 노출 알람 — 같은 행 폭·8pt 하한으로 잰다
    ]

    // MARK: - 114 · idle 탈출구

    func testIdleExitIsOfferedOnlyOnAnIdleScubaScreen() {
        var offered = 0
        for mask in 0..<(1 << 9) {
            let b = (0..<9).map { mask & (1 << $0) != 0 }
            let (scuba, diving, ready, ending, session, hold, recovery, modal, water) =
                (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8])
            let got = IdleDiveViewExit.isAvailable(isScuba: scuba, isDiving: diving, isReadyMode: ready,
                                                   isDiveEnding: ending, sessionActive: session,
                                                   sensorLostHoldActive: hold, pendingUnderwaterRecovery: recovery,
                                                   modalShowing: modal, inWater: water)
            let expected = scuba && !diving && !ready && !ending && !session && !hold && !recovery && !modal && !water
            XCTAssertEqual(got, expected, "scuba=\(scuba) diving=\(diving) ready=\(ready) ending=\(ending) "
                           + "session=\(session) hold=\(hold) recovery=\(recovery) modal=\(modal) water=\(water)")
            if got { offered += 1 }
        }
        XCTAssertEqual(offered, 1, "탈출구는 정확히 한 상태 — 스쿠버 idle, 모달·물 접촉 없음")
    }

    /// 센서 상실 hold와 수중 재부팅 복구 대기는 isDiving == false인 살아 있는 다이브다 — 어떤 조합에서도 닫지 않는다.
    func testIdleExitNeverClosesALiveDive() {
        for hold in [false, true] { for recovery in [false, true] where hold || recovery {
            XCTAssertFalse(IdleDiveViewExit.isAvailable(isScuba: true, isDiving: false, isReadyMode: false,
                                                        isDiveEnding: false, sessionActive: false,
                                                        sensorLostHoldActive: hold, pendingUnderwaterRecovery: recovery,
                                                        modalShowing: false, inWater: false),
                           "hold=\(hold) recovery=\(recovery) — 살아 있는 다이브의 화면을 닫는다")
        }}
    }

    func testIdleExitIsWiredOverTheScubaScreenAndPostsExitDiveView() throws {
        let s = try mainView()
        // 리뷰 반영(2026-09-22): V5는 모서리가 빈 첫 페이지에서만(IdleDiveViewExit.cornerIsFree).
        XCTAssertTrue(s.contains(".overlay { if idleDiveViewExitAvailable && IdleDiveViewExit.cornerIsFree(legacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout, pageIndex: bottomPageIndex) { idleDiveViewExitButton } }"),
                      "스쿠버 화면 위에 탈출구가 걸려 있지 않다")
        let predicate = try slice(s, from: "private var idleDiveViewExitAvailable: Bool {", to: "private var idleDiveViewExitButton")
        for arg in ["isScuba: effectiveDiveMode == .scuba", "isDiving: isDiving", "isReadyMode: isReadyMode",
                    "sessionActive: settingsManager.isDivingActive",
                    "sensorLostHoldActive: sessionController.sensorLostHoldActive",
                    "pendingUnderwaterRecovery: sessionController.pendingUnderwaterRecovery",
                    "inWater: vm.waterContactEvidence == .submerged || calcDepth >= IdleDiveViewExit.inWaterDepthMeters"] {
            XCTAssertTrue(predicate.contains(arg), "판정 입력이 빠졌다: \(arg)")
        }
        for modal in ["showDiveEndConfirmation", "showDecoViolationAlert", "showDiveStartSplash",
                      "showWaterlockReleased", "showDiveSummary"] {
            XCTAssertTrue(predicate.contains(modal), "모달 위에 탈출구가 뜬다: \(modal)")
        }
        let exit = try slice(s, from: "private func exitIdleDiveView() {", to: "private func instrumentHeader(")
        XCTAssertTrue(exit.contains("guard idleDiveViewExitAvailable else { return }"), "탭 시점에 판정을 다시 보지 않는다")
        XCTAssertTrue(exit.contains("NotificationCenter.default.post(name: .ExitDiveView, object: nil)"),
                      "Ready 취소와 같은 통로(.ExitDiveView)로 나가지 않는다")
        XCTAssertTrue(s.contains(".accessibilityLabel(Text(\"common.close\".localized))"), "VoiceOver 이름이 없다")
    }

    /// HK가 꺼져 있으면 Start SCUBA의 Ready 요청이 소비되지 않고 버려졌다 — 이유를 말하는 토스트도 없었다.
    func testHealthKitOffLaunchConsumesTheReadyRequest() throws {
        let s = try mainView()
        let branch = try slice(s, from: "guard settingsManager.settings.enableHealthKit else {",
                               to: "sensorManager.requestPermissions { [self] success in")
        let clear = try XCTUnwrap(branch.range(of: "UserDefaults.standard.set(false, forKey: \"LaunchInReadyMode\")"),
                                  "HK 꺼짐 분기가 Ready 요청을 소비하지 않는다")
        let enter = try XCTUnwrap(branch.range(of: "enterReadyMode()"), "HK 꺼짐 분기가 Ready 거절(토스트)을 부르지 않는다")
        XCTAssertLessThan(clear.lowerBound, enter.lowerBound, "플래그를 지우기 전에 Ready를 부른다")
        XCTAssertTrue(branch.contains("effectiveDiveMode == .scuba"), "프리다이브에 스쿠버 Ready를 띄운다")
    }

    /// HK 꺼짐에서 readiness는 요청된 적 없는 .permissionPending이다 — 그 가드가 먼저면 '권한 요청 중…'이라는 거짓 토스트.
    func testReadyRefusalNamesHealthKitBeforeReadiness() throws {
        let s = try mainView()
        let fn = try slice(s, from: "private func enterReadyMode() {", to: "isReadyMode = true")
        let hk = try XCTUnwrap(fn.range(of: "guard !scubaHealthKitMissing else {"))
        let readiness = try XCTUnwrap(fn.range(of: "guard sensorManager.sensorReadiness.canEnterReadyMode else {"))
        XCTAssertLessThan(hk.lowerBound, readiness.lowerBound)
    }

    func testIdleExitGlyphSitsInTheClockMirrorAndClearsTheInstruments() throws {
        let chevron = try symbolSize("chevron.backward", 15, .semibold)
        let c = IdleDiveViewExit.glyphCenter
        let glyph = CGRect(x: c.x - chevron.width / 2, y: c.y - chevron.height / 2, width: chevron.width, height: chevron.height)
        let clock = CGRect(x: 150, y: 8, width: 43, height: 20)
        XCTAssertFalse(glyph.intersects(clock))
        XCTAssertGreaterThanOrEqual(glyph.minX, 8, "둥근 모서리에 걸린다(시계 오른쪽 여백의 거울)")
        XCTAssertGreaterThanOrEqual(glyph.minY, 4)
        XCTAssertLessThanOrEqual(glyph.maxX, 38, "V5 판독부(x 40~)에 닿는다")
        XCTAssertLessThanOrEqual(glyph.maxY, 31.5, "V5 수심 레일(y 31.5~)에 닿는다")

        // 클래식: 헤더(y 16..32)의 물결 아이콘(x 8, 12pt bold) 자리를 덮고 그 자리에 그린다. 제목은 아이콘 + 간격 2 뒤.
        let waves = try symbolSize("water.waves", 12, .bold)
        let icon = CGRect(x: 8, y: 24 - waves.height / 2, width: waves.width, height: waves.height)
        let titleStart = icon.maxX + 2
        let lc = IdleDiveViewExit.legacyGlyphCenter
        let m = IdleDiveViewExit.legacyIconMask
        let mask = CGRect(x: lc.x - m.width / 2, y: lc.y - m.height / 2, width: m.width, height: m.height)
        XCTAssertLessThanOrEqual(mask.minX, icon.minX, "물결 아이콘의 왼쪽이 남는다")
        XCTAssertGreaterThanOrEqual(mask.maxX, icon.maxX, "물결 아이콘의 오른쪽이 남는다")
        XCTAssertLessThanOrEqual(mask.maxX, titleStart, "가림판이 제목('DIVE MODE')의 첫 글자를 덮는다")
        XCTAssertLessThanOrEqual(mask.minY, icon.minY)
        XCTAssertGreaterThanOrEqual(mask.maxY, icon.maxY)
        let legacyGlyph = CGRect(x: lc.x - chevron.width / 2, y: lc.y - chevron.height / 2,
                                 width: chevron.width, height: chevron.height)
        XCTAssertLessThanOrEqual(legacyGlyph.maxX, titleStart, "갈매기표가 제목에 닿는다")
        XCTAssertFalse(legacyGlyph.intersects(clock))
    }

    // MARK: - 117 / 138 · 권한 거부 오버레이

    func testPermissionOverlayScrollsAndNeverTruncates() throws {
        let s = compact(try source("watch Watch App/PermissionDeniedOverlay.swift"))
        XCTAssertTrue(s.contains("var body: some View { ScrollView { VStack(spacing: 8) {"), "스크롤하지 않는다 — 화면보다 크다")
        XCTAssertFalse(s.contains(".lineLimit("), "줄 제한이 있으면 복구 안내가 말줄임표로 잘린다")
        for anchor in ["Text(guidanceText) .font(DiveTypography.Watch.caption) .multilineTextAlignment(.center) .foregroundColor(DiveColors.labelSecondary) .fixedSize(horizontal: false, vertical: true)",
                       "Text(\"permission.denied.open_settings_hint\".localized) .font(DiveTypography.Watch.caption) .multilineTextAlignment(.center) .foregroundColor(DiveColors.labelSecondary) .fixedSize(horizontal: false, vertical: true)"] {
            XCTAssertTrue(s.contains(anchor), "복구 안내가 세로로 자라지 않는다: \(anchor.prefix(60))")
        }
        // 행동(재시도·닫기)이 진단 목록보다 먼저 — 첫 화면 가까이.
        let retry = try XCTUnwrap(s.range(of: "\"permission.denied.retry\".localized"))
        let close = try XCTUnwrap(s.range(of: "\"common.close\".localized"))
        let rows = try XCTUnwrap(s.range(of: "\"permission.row.depth_cm\".localized"))
        XCTAssertLessThan(retry.lowerBound, rows.lowerBound)
        XCTAssertLessThan(close.lowerBound, rows.lowerBound)
        XCTAssertTrue(s.contains("readiness == .permissionDenied || readiness == .unsupported"), "SensorReadinessContractTests 계약")
    }

    func testPermissionOverlayOffersACloseThatNeverClosesALiveSession() throws {
        let overlay = compact(try source("watch Watch App/PermissionDeniedOverlay.swift"))
        XCTAssertTrue(overlay.contains("var onBack: (() -> Void)? = nil"))
        XCTAssertTrue(overlay.contains("if let onBack { Button(action: onBack) { Text(\"common.close\".localized)"))
        let s = try mainView()
        XCTAssertTrue(s.contains("onRetry: { retrySensorPermissionsFromOverlay() }, onBack: permissionOverlayBackAction )"))
        let action = try slice(s, from: "private var permissionOverlayBackAction: (() -> Void)? {", to: "private func exitIdleDiveView()")
        XCTAssertTrue(action.contains("if effectiveDiveMode == .freedive { return freediveSessionActive ? nil : { cancelFreediveStartup() } }"),
                      "프리다이브 시작 차단 화면의 취소를 대신하지 않거나, 살아 있는 세션 위에 닫기가 뜬다")
        XCTAssertTrue(action.contains("return idleDiveViewExitAvailable ? { exitIdleDiveView() } : nil"),
                      "스쿠버에서 idle 탈출구와 다른 판정으로 닫는다")
        for loc in locales {
            XCTAssertFalse(try value("common.close", loc).isEmpty, "\(loc): common.close 없음")
        }
    }

    // MARK: - 125 · 복구 대기 중 SURFACE 화면 금지

    func testSurfaceScreenNeverShowsDuringUnderwaterRecovery() throws {
        let s = try mainView()
        let surface = try XCTUnwrap(s.range(of: "V5SurfaceModeView( noFlyRemainingSeconds:"))
        let branchStart = try XCTUnwrap(s.range(of: "} else if ", options: .backwards, range: s.startIndex..<surface.lowerBound))
        let condition = String(s[branchStart.upperBound..<surface.lowerBound])
        XCTAssertTrue(condition.contains("!sessionController.sensorLostHoldActive"), "접힌 hold가 SURFACE로 떨어진다")
        XCTAssertTrue(condition.contains("!sessionController.pendingUnderwaterRecovery"),
                      "수중 재부팅 복구 대기(isDiving == false)가 SURFACE · 비행금지 화면을 그린다 — 18 m의 다이버에게 '다이브 끝'")
        XCTAssertTrue(condition.contains("!isDiving"))
    }

    // MARK: - 128 · 클래식 CRITICAL 배너 점멸

    func testClassicCriticalFlashKeepsTheMessageLegible() {
        for t in stride(from: 0.0, to: 3.0, by: 0.25) {
            XCTAssertEqual(ClassicAlarmBannerFlash.backgroundFactor(isFlashing: false, time: t), 1.0)
        }
        let values = stride(from: 0.0, to: 3.0, by: 0.25).map { ClassicAlarmBannerFlash.backgroundFactor(isFlashing: true, time: $0) }
        XCTAssertEqual(Set(values), [1.0, ClassicAlarmBannerFlash.troughFactor], "점멸이 멈췄거나 다른 값으로 내려간다")
        XCTAssertGreaterThanOrEqual(ClassicAlarmBannerFlash.troughFactor, 0.86, "V5 맥동의 바닥(0.86)보다 깊다")

        // 골에서 검은 글자 on 빨강(검정 위 합성)의 대비. systemRed는 밝은 변형(255,59,48)이 어두운 변형보다 어둡다 — 보수적으로 그쪽.
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func contrastOfBlackOnRed(alpha a: Double) -> Double {
            let (r, g, b) = (1.0 * a, 0.231 * a, 0.188 * a)
            let l = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
            return (l + 0.05) / 0.05
        }
        let trough = contrastOfBlackOnRed(alpha: ClassicAlarmBannerFlash.criticalBackgroundAlpha * ClassicAlarmBannerFlash.troughFactor)
        XCTAssertGreaterThanOrEqual(trough, 3.0, "골의 대비 \(trough):1 — 알람 문구를 읽을 수 없다")
        XCTAssertLessThan(contrastOfBlackOnRed(alpha: 0.85 * 0.35), 3.0, "전제: 옛 0.35 점멸은 3:1 아래였다")
    }

    func testClassicBannerPulsesTheBackgroundNotTheText() throws {
        let s = try mainView()
        let banner = try slice(s, from: "private var alarmBannerTappable: some View {", to: "private var batteryWarningBanner: some View {")
        XCTAssertFalse(banner.contains(".opacity(alarmBanner.isFlashing"), "배너 전체(글자 포함)를 점멸한다")
        // 2.2 추가 결정 5로 의도적으로 바꾼 기대값: 이 `.background(…)`를 가진 띠는 Datum 클래식 경로에만 남아 있다가 DatumTopBanner로
        //   바뀌었다(채운 면 없음 — 점멸은 글자에 최저 0.72, DatumTopBannerTests). Datum OFF 클래식의 ClassicTopBanner는 같은 배경 맥동을
        //   인자로 받는다 — 글자는 늘 불투명이라는 이 테스트의 계약은 그 경로에서 그대로다.
        XCTAssertTrue(banner.contains("background: bgColor.opacity(ClassicAlarmBannerFlash.backgroundFactor( isFlashing: alarmBanner.isFlashing, time: timeline.date.timeIntervalSinceReferenceDate)), acknowledged: isAcknowledged)"))
        XCTAssertTrue(banner.contains("case .critical: return Color.red.opacity(ClassicAlarmBannerFlash.criticalBackgroundAlpha)"),
                      "계산에 쓴 배경 알파와 실제 배경이 갈라진다")
    }

    // MARK: - 135 · 클래식 안전정지 카드 머리줄

    func testSafetyStopHeaderFallsBackToTheInstructionAndNeverTruncates() throws {
        let f = font(9, .bold, design: .rounded)
        let cardInner: CGFloat = 205 - 16 - 24     // 캔버스 − bottomOverride 좌우 8 − 카드 좌우 12
        var widestCombined: CGFloat = 0
        for loc in locales {
            let label = width(try value("label.safety_stop", loc), f, kern: 0.8)
            for key in ["deco.hold_at_fmt", "deco.ascend_to_fmt", "deco.descend_to_fmt"] {
                for stop in ["5m", "16ft"] {
                    let status = String(format: try value(key, loc), stop)
                    let w = width(status, f)
                    XCTAssertLessThanOrEqual(w, cardInner, "\(loc) '\(status)' \(w)pt — 지시만 남겨도 잘린다")
                    widestCombined = max(widestCombined, label + 8 + w)
                }
            }
        }
        XCTAssertGreaterThan(widestCombined, cardInner, "전제: 라벨 + 지시가 한 줄에 안 들어가는 언어가 있다(ru ASCEND 등)")

        let s = try mainView()
        let footer = try slice(s, from: "private var safetyStopFooter: some View {", to: "Text(timeText)")
        XCTAssertTrue(footer.contains("ViewThatFits(in: .horizontal) { HStack(spacing: 0) { Text(\"label.safety_stop\".localized)"))
        XCTAssertTrue(footer.contains(".tracking(0.8) .lineLimit(1) Spacer(minLength: 8) Text(statusText) .font(.system(size: 9, weight: .bold, design: .rounded)) .foregroundColor(statusColor) .lineLimit(1) }"))
        XCTAssertTrue(footer.contains("} Text(statusText) .font(.system(size: 9, weight: .bold, design: .rounded)) .foregroundColor(statusColor) .lineLimit(1) .frame(maxWidth: .infinity) }"),
                      "한 줄에 안 들어갈 때 지시만 남기는 대안이 없다")
    }

    // MARK: - 140 · 종료 확인창의 감압 줄

    func testDecoInstrumentLineFitsTheRowWithoutTheAscentRate() {
        XCTAssertEqual(DiveEndPromptLayout.decoInstrumentText(ceiling: "3.0", stop: "3", unit: "m", ttsMinutes: 4),
                       "CEIL 3.0m · STOP 3m · TTS 4MIN")
        let f = font(11, .black)
        XCTAssertGreaterThanOrEqual(11 * DiveEndPromptLayout.instrumentMinimumScale, 8, "8pt 하한")
        let worst = [DiveEndPromptLayout.decoInstrumentText(ceiling: "30.0", stop: "30", unit: "m", ttsMinutes: 999),
                     DiveEndPromptLayout.decoInstrumentText(ceiling: "99", stop: "99", unit: "ft", ttsMinutes: 999),
                     DiveEndPromptLayout.decoInstrumentText(ceiling: "12.3", stop: "15", unit: "m", ttsMinutes: 34)]
        for text in worst {
            let needed = width(text, f) * DiveEndPromptLayout.instrumentMinimumScale
            XCTAssertLessThanOrEqual(needed, DiveEndPromptLayout.rowWidth, "'\(text)' — 하한에서도 행을 넘는다(TTS가 잘린다)")
        }
    }

    func testDecoBranchNoLongerSharesTheRowWithTheAscentRate() throws {
        let s = try mainView()
        let deco = try slice(s, from: "if decoRequired { Text(DiveEndPromptLayout.decoInstrumentText(",
                             to: "} else { HStack(spacing: 6) { Text(\"NDL")
        XCTAssertFalse(deco.contains("vnextAscentValueText"), "감압 줄이 다시 상승률과 한 줄을 나눈다")
        XCTAssertTrue(deco.contains(".lineLimit(1) .minimumScaleFactor(DiveEndPromptLayout.instrumentMinimumScale)"))
    }

    // MARK: - 142 · 종료 확인창의 세로 예산

    /// dense의 최악 — 수심 + STILL SUBMERGED + 감압 위반 + 감압 줄 + 두 줄 알람 + 제목·카운트다운 + 버튼 둘.
    func testDenseEndPromptFitsTheCanvasInEveryLocale() {
        let m = DiveEndPromptLayout.dense(compact: false)
        XCTAssertTrue(m.countdownInline)
        XCTAssertFalse(m.showsProgressBar)
        XCTAssertFalse(m.showsReadinessRow, "dense에 진단 행이 남으면 최악이 예산을 넘는다")
        let mono22 = font(m.countdownSize, .black, design: .monospaced)
        let rows: [CGFloat] = [
            max(lineHeight(font(m.depthSize, .black, design: .monospaced)), lineHeight(font(10, .bold))),   // 수심
            lineHeight(font(9, .black)),                                                                    // STILL SUBMERGED
            lineHeight(font(11, .black)),                                                                   // 감압 위반
            lineHeight(font(11, .black)),                                                                   // 감압 줄
            CGFloat(DiveEndPromptLayout.alarmLines) * lineHeight(font(10, .black)),                          // 알람 문구
            max(lineHeight(font(13, .bold)), lineHeight(mono22)),                                           // 제목 + 카운트다운
        ]
        let button = lineHeight(font(14, .black)) + 2 * m.buttonVerticalPadding
        let h = DiveEndPromptLayout.contentHeight(infoRowHeights: rows, buttonHeights: [button, button], spacing: m.spacing)
        XCTAssertLessThanOrEqual(h, DiveEndPromptLayout.availableHeight,
                                 "dense 최악 \(h)pt > \(DiveEndPromptLayout.availableHeight)pt — CONTINUE DIVE가 잘린다")
        XCTAssertGreaterThanOrEqual(DiveEndPromptLayout.topInset, 28, "첫 줄이 시스템 시계 행(y 8..28)에 들어간다")
    }

    /// 평소 창(수면, 감압 없음)은 종전 모습(regular)을 유지한다 — 영어 기준.
    func testRegularEndPromptStillFitsTheOrdinarySurfacingPrompt() throws {
        let m = DiveEndPromptLayout.regular(compact: false)
        let titleLines = try XCTUnwrap(lineCount(try value("dive.end_confirmation", "en"), font(13, .bold),
                                                 width: DiveEndPromptLayout.rowWidth, locale: "en"))
        let rows: [CGFloat] = [lineHeight(font(11, .black)),
                               lineHeight(font(m.countdownSize, .black, design: .monospaced)),
                               4,
                               CGFloat(titleLines) * lineHeight(font(13, .bold))]
        let button = lineHeight(font(14, .black)) + 2 * m.buttonVerticalPadding
        let h = DiveEndPromptLayout.contentHeight(infoRowHeights: rows, buttonHeights: [button, button], spacing: m.spacing)
        XCTAssertLessThanOrEqual(h, DiveEndPromptLayout.availableHeight, "평소 창이 dense로 떨어진다(\(h)pt)")
    }

    func testEndPromptTextsFitTheirRowsInEveryLocale() throws {
        XCTAssertGreaterThanOrEqual(10 * DiveEndPromptLayout.alarmMinimumScale, 8, "알람 문구 8pt 하한")
        XCTAssertGreaterThanOrEqual(13 * DiveEndPromptLayout.inlineTitleMinimumScale, 8)
        XCTAssertGreaterThanOrEqual(14 * DiveEndPromptLayout.buttonMinimumScale, 8)
        let row = DiveEndPromptLayout.rowWidth
        let countdown = width("60", font(DiveEndPromptLayout.dense(compact: false).countdownSize, .black, design: .monospaced))
        let triangle = try symbolSize("exclamationmark.triangle.fill", 10, .black).width
        let stop = try symbolSize("stop.fill", 12, .regular).width
        let swim = try symbolSize("figure.pool.swim", 12, .regular).width
        let alarmFloor = font(10 * DiveEndPromptLayout.alarmMinimumScale, .black)
        for loc in locales {
            XCTAssertLessThanOrEqual(width(try value("label.still_submerged", loc), font(9, .black), kern: 1), row, "\(loc) STILL SUBMERGED")
            XCTAssertLessThanOrEqual(triangle + 4 + width(try value("label.deco_violation", loc), font(11, .black)) * 0.75, row,
                                     "\(loc) DECO VIOLATION")
            let title = width(try value("dive.end_confirmation", loc), font(13, .bold)) * DiveEndPromptLayout.inlineTitleMinimumScale
            XCTAssertLessThanOrEqual(title, row - countdown - DiveEndPromptLayout.inlineCountdownSpacing,
                                     "\(loc): dense의 제목이 카운트다운 옆 한 줄에 들어가지 않는다")
            XCTAssertLessThanOrEqual(width(try value("dive.end_button", loc), font(14, .black)) * DiveEndPromptLayout.buttonMinimumScale,
                                     row - stop - 6, "\(loc) END")
            XCTAssertLessThanOrEqual(width(try value("dive.continue_button", loc), font(14, .black)) * DiveEndPromptLayout.buttonMinimumScale,
                                     row - swim - 6, "\(loc) CONTINUE")
            for key in alarmKeys {
                let text = filled(try value(key, loc))
                let n = try XCTUnwrap(lineCount(text, alarmFloor, width: row, locale: loc), "\(loc) \(key): 한 단어가 행보다 넓다")
                XCTAssertLessThanOrEqual(n, DiveEndPromptLayout.alarmLines, "\(loc) \(key) '\(text)': 8pt에서도 \(n)줄 — 잘린다")
            }
        }
    }

    func testEndPromptPicksTheFirstLayoutThatFits() throws {
        let s = try mainView()
        XCTAssertTrue(s.contains("ViewThatFits(in: .vertical) { diveEndPromptContent(DiveEndPromptLayout.regular(compact: compactWatch)) diveEndPromptContent(DiveEndPromptLayout.dense(compact: compactWatch)) } .padding(.horizontal, DiveEndPromptLayout.horizontalPadding) .padding(.top, DiveEndPromptLayout.topInset) .padding(.bottom, DiveEndPromptLayout.bottomInset)"))
        let content = try slice(s, from: "private func diveEndPromptContent(_ m: DiveEndPromptLayout.Metrics) -> some View {",
                                to: "private var diveStartSplashView: some View {")
        // contentHeight와 같은 구조: 정보 블록 · 최소 간격 여백 · 버튼 블록.
        XCTAssertTrue(content.hasPrefix(" VStack(spacing: 0) { Spacer(minLength: 0) VStack(spacing: m.spacing) {"))
        XCTAssertTrue(content.contains("} Spacer(minLength: m.spacing) VStack(spacing: m.spacing) {"))
        XCTAssertTrue(content.contains(".lineLimit(DiveEndPromptLayout.alarmLines) .minimumScaleFactor(DiveEndPromptLayout.alarmMinimumScale)"),
                      "알람 문구가 한 줄 · 7.5pt로 돌아갔다")
        XCTAssertTrue(content.contains("if m.showsReadinessRow &&"))
        XCTAssertTrue(content.contains(".font(.system(size: m.countdownSize, weight: .black, design: .monospaced))"))
        XCTAssertTrue(content.contains(".padding(.vertical, m.buttonVerticalPadding)"))
    }

    // MARK: - 141 · 자동 종료 경로의 감압 위반 경고

    func testPostDiveDecoViolationAlertReadsTheSameLatchAsTheSummary() throws {
        let s = try mainView()
        let finalize = try slice(s, from: "private func finalizeScubaDiveEnd(logMessage: String) {", to: "saveDiveLogLocally()")
        XCTAssertTrue(finalize.contains("if summaryDecoViolated { showDecoViolationAlert = true"),
                      "경고가 요약의 래치를 보지 않는다 — (A)/(B)는 decoRequired == false일 때만 끝내므로 경고가 영영 뜨지 않는다")
        XCTAssertFalse(finalize.contains("if decoRequired { showDecoViolationAlert = true"), "순간 decoRequired로 돌아갔다")
        let end = try slice(s, from: "private func endDive(reason: DiveEndReason) {", to: "private func confirmEndDive() {")
        let latch = try XCTUnwrap(end.range(of: "summaryDecoViolated = vm.surfacedWithDecoObligation || decoRequired"))
        let scheduled = try XCTUnwrap(end.range(of: "let finalize: () -> Void"))
        XCTAssertLessThan(latch.lowerBound, scheduled.lowerBound, "래치를 캡처하기 전에 finalize가 무장된다")
    }

    // MARK: - 143 · 안전정지 미완료 — V5는 타일 대신 칩

    func testSafetyStopIncompleteTileIsClassicOnly() throws {
        let s = try mainView()
        XCTAssertTrue(s.contains("if alarmEngine.safetyStop.showIncompleteBanner && settingsManager.activeDisplayConfig.useLegacyDiveLayout { safetyStopIncompleteBanner"),
                      "채워진 주황 타일이 V5 히어로를 덮는다")
    }

    func testV5GetsTheIncompleteCueAsAnAlarmChipOnTheRisingEdge() throws {
        for now in [false, true] { for before in [false, true] { for legacy in [false, true] {
            XCTAssertEqual(SafetyStopIncompleteCue.firesV5Chip(bannerNow: now, bannerBefore: before, useLegacyLayout: legacy),
                           now && !before && !legacy, "now=\(now) before=\(before) legacy=\(legacy)")
        }}}
        let s = try mainView()
        XCTAssertTrue(s.contains("let safetyStopIncompleteNow = alarmEngine.safetyStop.showIncompleteBanner if SafetyStopIncompleteCue.firesV5Chip(bannerNow: safetyStopIncompleteNow, bannerBefore: safetyStopIncompleteCueSeen, useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout) { showV5AuxAlarm(SafetyStopIncompleteCue.v5ChipCode, kind: .warn) } safetyStopIncompleteCueSeen = safetyStopIncompleteNow"),
                      "V5에 미완료 신호가 없다(또는 엣지가 아니라 매 틱 뜬다)")
        // 스냅샷(displayData)보다 먼저 — '스냅샷은 모든 @State 쓰기 뒤에' 계약.
        let cue = try XCTUnwrap(s.range(of: "safetyStopIncompleteCueSeen = safetyStopIncompleteNow"))
        let snapshot = try XCTUnwrap(s.range(of: "displayData = DiveDisplayData(", range: cue.upperBound..<s.endIndex))
        XCTAssertLessThan(cue.lowerBound, snapshot.lowerBound)
    }

    func testStopMissedCodeFitsTheChipWithItsIcon() {
        let code = SafetyStopIncompleteCue.v5ChipCode
        XCTAssertLessThanOrEqual(code.count, 12, "V5AlarmCauseChip이 아이콘을 뗀다(code.count <= 12)")
        let f = font(9, .heavy)
        let w = width(code, f, kern: 0.2)
        XCTAssertLessThanOrEqual(w, SafetyStopIncompleteCue.chipTextBudget, "'\(code)' \(w)pt — 칩 텍스트 예산을 넘는다")
        // 이미 배송 중인 가장 긴 코드와 같은 자로 — 절대 예산만 보면 UIFont 과대 추정에 흔들린다(CLAUDE.md 상승률 판독 참조).
        XCTAssertLessThanOrEqual(w, width(AlarmCauseChipPolicy.sensorDelayCode, f, kern: 0.2), "SENSOR DELAY보다 넓다")
        XCTAssertEqual(code, code.uppercased(), "다이브 코드는 대문자 비로컬라이즈(ASCENT · SENSOR DELAY와 같은 관용)")
    }

    // MARK: - 145 / 181 · Ready 오버레이의 세로 예산

    private func readyOverlayHeights(_ loc: String, inflation: CGFloat) throws -> [String: CGFloat] {
        let base: [CGFloat] = [
            lineHeight(font(30, .black)),                                                               // READY
            max(lineHeight(font(22, .bold, design: .monospaced)), lineHeight(font(12, .bold))),           // 수심
            lineHeight(font(8, .heavy)) + lineHeight(font(14, .bold, design: .monospaced)),               // AUTO-CANCEL + 시간
            max(lineHeight(font(10, .bold, design: .monospaced)), lineHeight(font(8, .bold))),            // 가스 · GF · 수질
        ]
        let action = try XCTUnwrap(lineCount(try value("ready.action_button_hint", loc), font(12, .semibold),
                                             width: ReadyOverlayLayout.actionHintTextWidth, locale: loc, inflation: inflation),
                                   "\(loc): 액션 버튼 안내의 한 단어가 폭보다 넓다")
        let crown = try XCTUnwrap(lineCount(try value("ready.crown_unlock_hint", loc), font(11, .medium),
                                            width: ReadyOverlayLayout.crownHintTextWidth, locale: loc, inflation: inflation),
                                  "\(loc): 크라운 안내의 한 단어가 폭보다 넓다")
        let actionRow = CGFloat(action) * lineHeight(font(12, .semibold))
        let crownRow = CGFloat(crown) * lineHeight(font(11, .medium))
        let progress: CGFloat = 8                                          // 선형 ProgressView — 보수적으로
        let autoStart = lineHeight(font(11, .black))
        let cancel = lineHeight(font(13, .bold)) + 12
        return [
            "locked": ReadyOverlayLayout.contentHeight(rowHeights: base + [actionRow, crownRow], cancelButtonHeight: nil),
            "unlocked": ReadyOverlayLayout.contentHeight(rowHeights: base + [actionRow], cancelButtonHeight: cancel),
            "autoLocked": ReadyOverlayLayout.contentHeight(rowHeights: base + [progress, autoStart], cancelButtonHeight: nil),
            "autoUnlocked": ReadyOverlayLayout.contentHeight(rowHeights: base + [progress, autoStart], cancelButtonHeight: cancel),
        ]
    }

    func testReadyOverlayFitsTheCanvasInEveryLocale() throws {
        for loc in locales {
            for (variant, h) in try readyOverlayHeights(loc, inflation: 1) {
                XCTAssertLessThanOrEqual(h, ReadyOverlayLayout.availableHeight,
                                         "\(loc) \(variant): \(h)pt — 넘치면 SwiftUI가 크라운 안내(유일한 탈출 안내)를 줄인다")
            }
        }
        // 설계 여유: 폭이 6% 넓게 렌더돼 줄이 하나 늘어도 들어간다(ru 크라운 안내 3 → 4줄).
        for loc in ["ru", "de", "es", "nl", "pl"] {
            for (variant, h) in try readyOverlayHeights(loc, inflation: 1.06) {
                XCTAssertLessThanOrEqual(h, ReadyOverlayLayout.availableHeight, "\(loc) \(variant) (+6%): \(h)pt")
            }
        }
        XCTAssertGreaterThanOrEqual(ReadyOverlayLayout.topInset, 28, "READY가 시스템 시계 행(y 8..28)에 들어간다")
    }

    func testReadyOverlayShowsOneExitAndAutoStartReplacesTheHints() throws {
        let s = try mainView()
        let overlay = try slice(s, from: "private var readyModeOverlayView: some View {", to: "var safetyStopView: some View {")
        XCTAssertTrue(overlay.contains("let waterLocked = osWaterLockActive"), "워터락은 OS 값이어야 한다(앱 플래그 아님)")
        XCTAssertTrue(overlay.contains("return VStack(spacing: 0) { Spacer(minLength: 0) VStack(spacing: ReadyOverlayLayout.spacing) {"))
        XCTAssertTrue(overlay.contains("} Spacer(minLength: waterLocked ? 0 : ReadyOverlayLayout.spacing)"))
        let auto = try XCTUnwrap(overlay.range(of: "if autoStartInProgress {"))
        let hints = try XCTUnwrap(overlay.range(of: "Text(\"ready.action_button_hint\".localized)"))
        XCTAssertLessThan(auto.lowerBound, hints.lowerBound)
        XCTAssertTrue(overlay[auto.upperBound..<hints.lowerBound].contains("} else {"), "AUTO-START가 안내에 **더해진다**")
        // v2.1.1 (리뷰 반영): 물속 마운트가 켠 Ready가 물 접촉 중이면(heldInWater) 해제·취소가 Ready를 끝내지 않으므로 둘 다 그리지 않는다.
        XCTAssertTrue(overlay.contains("let heldInWater = readyHeldInWater"), "오버레이가 물속 유지 판정을 보지 않는다")
        XCTAssertTrue(overlay.contains("if waterLocked && !heldInWater { HStack(spacing: 6) { Image(systemName: \"crown.fill\")"), "크라운 안내가 잠금과 무관하거나, 끝나지 않을 해제를 안내한다")
        XCTAssertTrue(overlay.contains("if !waterLocked && !heldInWater { Button(action: cancelReadyMode)"), "잠금 중에도 누를 수 없는 취소 버튼이 예산을 쓰거나, 물속에서 아무 일도 없을 취소 버튼을 그린다")
        XCTAssertTrue(overlay.contains(".padding(.top, ReadyOverlayLayout.topInset) .padding(.bottom, ReadyOverlayLayout.bottomInset) .frame(maxWidth: .infinity, maxHeight: .infinity) .ignoresSafeArea()"),
                      "캔버스 기하가 아니다 — 예산을 잰 높이와 실제 높이가 다르다")
        XCTAssertTrue(overlay.contains(".padding(.horizontal, ReadyOverlayLayout.horizontalPadding)"))
        for hint in ["Text(\"ready.action_button_hint\".localized) .font(.system(size: 12, weight: .semibold)) .foregroundColor(Color(white: 0.85)) .multilineTextAlignment(.leading) .fixedSize(horizontal: false, vertical: true)",
                     "Text(\"ready.crown_unlock_hint\".localized) .font(.system(size: 11, weight: .medium)) .foregroundColor(Color(white: 0.68)) .multilineTextAlignment(.leading) .fixedSize(horizontal: false, vertical: true)"] {
            XCTAssertTrue(overlay.contains(hint), "안내가 세로로 자라지 않는다 — 넘치면 줄어드는 쪽이 된다")
        }
    }

    // MARK: - 146 · Ready 카운트다운 · AUTO-START 번역

    func testReadyCountdownNeverParksAtZeroWhileAutoStartIsArmed() throws {
        let t = DiveThresholds.scubaReadyTimeoutSec
        let cap = t * ReadyAutoCancelCountdown.hardCapMultiplier
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: 0, timeout: t), t)
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: t - 1, timeout: t), 1)
        // 물 접촉으로 보류된 구간: 0:00이 아니라 실제 해제 상한까지.
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: t, timeout: t), cap - t)
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: cap - 1, timeout: t), 1)
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: cap, timeout: t), 0)
        XCTAssertEqual(ReadyAutoCancelCountdown.remainingSeconds(elapsed: cap + 60, timeout: t), 0)
        for e in stride(from: t, to: cap, by: 7) {
            XCTAssertGreaterThan(ReadyAutoCancelCountdown.remainingSeconds(elapsed: e, timeout: t), 0, "보류 중 \(e)s에 0:00")
        }
        let s = try mainView()
        XCTAssertTrue(s.contains("let hardCap = readyTimeout * ReadyAutoCancelCountdown.hardCapMultiplier"),
                      "tick의 상한과 화면의 상한이 다른 출처다")
        XCTAssertTrue(s.contains("let remaining = ReadyAutoCancelCountdown.remainingSeconds(elapsed: readyModeElapsedSeconds, timeout: timeout)"))
    }

    func testAutoStartLabelIsLocalizedInEveryLocale() throws {
        let en = try value("ready.auto_start_fmt", "en")
        let f = font(11, .black)
        for loc in locales {
            let v = try value("ready.auto_start_fmt", loc)
            XCTAssertEqual(v.components(separatedBy: "%d").count - 1, 2, "\(loc): 형식 지정자 %d 두 개가 아니다 — '\(v)'")
            XCTAssertFalse(v.contains("%@"), loc)
            if loc != "en" { XCTAssertNotEqual(v, en, "\(loc): 영어 그대로") }
            let text = String(format: v, 10, 10)
            XCTAssertLessThanOrEqual(width(text, f) * ReadyOverlayLayout.autoStartMinimumScale, ReadyOverlayLayout.contentWidth,
                                     "\(loc) '\(text)': 한 줄에 들어가지 않는다")
        }
        let s = try mainView()
        XCTAssertTrue(s.contains("Text(String(format: \"ready.auto_start_fmt\".localized, readyModeDepthSustainSeconds, sustainRequired))"))
        XCTAssertFalse(s.contains("Text(\"AUTO-START \\("), "하드코딩 영어가 남아 있다")
        XCTAssertGreaterThanOrEqual(11 * ReadyOverlayLayout.autoStartMinimumScale, 8)
    }

    // MARK: - 147 · 요약의 평균 수심 '모름'

    func testSummaryAvgDepthUnknownIsADashNotAMeasurement() throws {
        XCTAssertFalse(DiveSummaryAvgDepth.isKnown(0), "복구 finalize가 누적값을 못 찾은 0을 측정값처럼 그린다")
        XCTAssertFalse(DiveSummaryAvgDepth.isKnown(-0.5))
        XCTAssertTrue(DiveSummaryAvgDepth.isKnown(0.1))
        XCTAssertTrue(DiveSummaryAvgDepth.isKnown(12.4))
        XCTAssertEqual(DiveSummaryAvgDepth.unknownText, "—", "아이폰의 '모름' 표기와 같다")
        let s = try mainView()
        let summary = try slice(s, from: "private var diveSummaryView: some View {", to: "if let summaryTemp {")
        XCTAssertTrue(summary.contains("let avgKnown = DiveSummaryAvgDepth.isKnown(summaryAvgDepth) Text(avgKnown ? depthStr(summaryAvgDepth) : DiveSummaryAvgDepth.unknownText)"))
        XCTAssertTrue(summary.contains("Text(avgKnown ? depthSymbol : \" \")"), "모르는 값 옆에 단위가 남는다")
        XCTAssertFalse(summary.contains("Text(depthStr(summaryAvgDepth))"), "게이트 없는 AVG가 남아 있다")
    }
}
