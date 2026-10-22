//
//  InstrumentAuditFixesTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09) — 전체 감사의 계기·표시 확정분을 고정한다. 각 테스트 이름이 무엇을 막는지 말한다.
//
//   · STOP AT '예정 5m / 3:00'은 안전정지가 대기 중일 때만(무장 전·완료 뒤엔 '지금 할 정지'로 읽혔다).
//   · 레거시 상승 색은 상승일 때만(abs()가 남아 빠른 하강이 빨강 — 울리지 않는 알람처럼 보였다).
//   · 무감압 TTS 표시식은 DecoEngine과 같은 이동 속도(표시식만 9 m/min에 남아 엔진보다 짧게 보였다).
//   · SURFACE 비행금지 잔여는 시간 길이('17:59'는 시계 시각으로 읽힌다), 라벨은 8pt 초과.
//   · V5 배터리 경고는 원인 칩(채워진 타일이 시계와 겹치고 칩 행을 끝까지 가렸다).
//   · 스쿠버 종료 뒤 요약·감압 위반 화면에서는 모드 전환이 화면을 바꾸지 않는다.
//   · 워크아웃 시작 실패는 입수 전에 알린다(6 m를 지나며 수중에서 처음 알게 됐다).
//   · 스쿠버 경로의 심박은 최근 실측만(멈춘 값이 1 Hz 실측처럼 로그에 저장됐다).
//   · 오버레이 'LAST'는 로컬라이즈. 새 키는 14개 로케일 모두에.
//

import XCTest
@testable import watch_Watch_App

final class InstrumentAuditFixesTests: XCTestCase {

    private let locales = ["en", "ko", "ja", "zh-Hans", "zh-Hant", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "ru", "tr"]

    private func source(_ path: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(path), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        SourceContractText.compact(s)
    }

    private func body(of signature: String, in src: String) -> String? {
        guard let a = src.range(of: signature),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else { return nil }
        return String(src[a.lowerBound..<e.upperBound])
    }

    // MARK: - STOP AT

    func testPlannedSafetyStopShownOnlyWhilePending() throws {
        let screen = compact(try source("ScubaMainScreenV2.swift"))
        XCTAssertTrue(screen.contains("guard isDiving, safetyStopPlanned else { return \"--\" }"),
                      "예정 안전정지가 무장 전·완료 뒤에도 '5m / 3:00'으로 보인다 — 지금 할 정지로 읽힌다")
        let view = compact(try source("DiveMainView.swift"))
        let n = view.components(separatedBy: "safetyStopPlanned: safetyStopRequired && !safetyStopCompleted,").count - 1
        XCTAssertEqual(n, 2, "메인·AOD 두 렌더러 호출 모두 대기 상태를 넘겨야 한다")
    }

    // MARK: - 레거시 상승 색

    func testLegacyAscentColorIsAscentOnly() throws {
        let src = try source("ScubaMainScreenV2.swift")
        let fn = compact(try XCTUnwrap(body(of: "private func classicAscentColor(normal: Color) -> Color {", in: src)))
        XCTAssertTrue(fn.contains("guard ascentRateDisplay < -0.3 else { return normal }"),
                      "레거시 상승 색이 하강에도 칠해진다 — AlarmEngine은 상승에만 알람을 낸다")
        XCTAssertFalse(fn.contains("abs(ascentRateDisplay)"), "abs()가 돌아왔다(V5는 v1.1.7에 뗐다)")
    }

    // MARK: - TTS 이동 속도

    func testTTSDisplayUsesTheEngineTravelRate() throws {
        XCTAssertEqual(DecoEngine.ttsTravelRateMpm, 8.0, "TTS 이동 속도는 8 m/min(9.0은 CAUTION 임계라 낙관적)")
        for file in ["ScubaMainScreenV2.swift", "DiveMainView.swift"] {
            let src = compact(try source(file))
            XCTAssertFalse(src.contains("ceil(max(0, depthMeters) / 9.0)") || src.contains("ceil(max(0, depth) / 9.0)"),
                           "\(file)의 무감압 TTS 표시식이 9 m/min에 남아 있다 — 엔진보다 짧게 보인다")
            XCTAssertTrue(src.contains("/ DecoEngine.ttsTravelRateMpm))"), "\(file)이 엔진 이동 속도 상수를 쓰지 않는다")
        }
        let engine = compact(try source("DecoEngine.swift"))
        XCTAssertTrue(engine.contains("let travelRateMetersPerMinute = DecoEngine.ttsTravelRateMpm"), "엔진 스케줄이 단일 상수를 쓰지 않는다")
    }

    // MARK: - SURFACE 비행금지

    func testNoFlyRemainingIsADurationNotAClockTime() {
        let s = V5SurfaceModeView.formatNoFlyRemaining(17 * 3600 + 59 * 60)
        XCTAssertFalse(s.contains(":"), "'\(s)' — HH:MM은 시계 시각('17시 59분까지')으로 읽힌다")
        XCTAssertTrue(s.contains("17") && s.contains("59"), "'\(s)'에 시간·분 값이 없다")
        XCTAssertFalse(V5SurfaceModeView.formatNoFlyRemaining(3600).contains(":"))
    }

    func testNoFlyRemainingRoundsUpSoItNeverReadsZeroEarly() {
        let s = V5SurfaceModeView.formatNoFlyRemaining(30)
        XCTAssertTrue(s.hasPrefix("1"), "'\(s)' — 30초 남았는데 0분으로 보이면 안 된다(보수 방향은 올림)")
    }

    func testSurfaceLabelsAreAboveTheReadabilityFloor() throws {
        let src = try source("Components/V5/V5SurfaceModeView.swift")
        XCTAssertFalse(src.contains(".font(.system(size: 8, weight: .heavy))"), "SURFACE 라벨에 8pt가 남아 있다 — 마스크 너머 가독 불가")
        XCTAssertFalse(src.contains("Text(\"Surface mode"), "접근성 라벨이 영어 하드코딩이다")
    }

    // MARK: - V5 배터리

    func testBatteryWarningIsAChipOnV5() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("if isDiving && showBatteryWarning && settingsManager.activeDisplayConfig.useLegacyDiveLayout {"),
                      "V5에서도 배터리 타일 배너를 그린다 — 채워진 타일 금지, 시계 영역 침범")
        let chip = compact(try XCTUnwrap(body(of: "private var v5CauseChipInfo: (icon: String, code: String, color: Color)? {",
                                              in: try source("DiveMainView.swift"))))
        XCTAssertTrue(chip.contains("\"BATT \\(pct)%\""), "V5 원인 칩에 배터리가 없다")
        // v2.0.1 (감사 3라운드): 우선순위 판정이 v5CauseChipInfo 안의 if 사슬에서 AlarmCauseChipPolicy.choose로
        //   옮겨졌다(SENSOR LOST·SENSOR DELAY 추가). 계약은 그대로 — 배터리는 칩으로, 엔진 알람이 배터리보다 먼저.
        //   소스 순서가 아니라 판정 함수의 결과로 확인한다.
        XCTAssertTrue(chip.contains("case .battery:"), "원인 칩이 배터리 종류를 그리지 않는다")
        XCTAssertTrue(chip.contains("batteryWarningShown: showBatteryWarning"), "배터리 경고가 칩 판정에 전달되지 않는다")
        XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                                                   engineAlarmAtLeastWarning: true,
                                                   sensorDelayActive: false, batteryWarningShown: true, auxAlarmPresent: false),
                       .engineAlarm, "엔진 알람(상승·천장)이 배터리보다 먼저여야 한다")
        XCTAssertEqual(AlarmCauseChipPolicy.choose(isDiving: true, sensorLostHoldActive: false, ceilingViolationActive: false,
                                                   engineAlarmAtLeastWarning: false,
                                                   sensorDelayActive: false, batteryWarningShown: true, auxAlarmPresent: false),
                       .battery, "엔진 알람이 없을 때 배터리 칩이 뜨지 않는다")
    }

    // MARK: - 모드 전환

    func testModeSwitchWaitsForScubaPostDiveScreens() throws {
        let src = try source("DiveMainView.swift")
        let def = compact(try XCTUnwrap(body(of: "private var effectiveDiveMode: DiveMode {", in: src)))
        XCTAssertTrue(def.contains("if isDiveEnding || showDiveSummary || showDecoViolationAlert, vm.diveModeSnapshot == .scuba { return .scuba }"),
                      "스쿠버 종료 직후 큐잉된 모드 전환이 요약·감압 위반 화면을 프리다이브 시작 화면으로 바꾼다")
    }

    // MARK: - 워크아웃 실패 알림

    // 워크아웃 시작 실패는 갑판에서 알리지 않는다(수심원이 없다는 증명이 아니다). 권한 한계 아래의 수심원이 실제로 없을 때
    // 깊은 수심원 경고가 같은 문장의 토스트와 실패 햅틱을 낸다(WorkoutStartupWiringContractTests가 배선을 고정한다).
    func testWorkoutStartFailureIsAnnouncedOnlyOnEvidence() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains(".onChange(of: sessionController.workoutStartupFailed) { _, failed in"),
                      "워크아웃 시작 실패를 관찰하지 않는다 — Workout 로그의 toast_gate 줄이 사라진다")
        XCTAssertFalse(src.contains("addLog(\"🚨 Workout failed — no depth beyond the CoreMotion limit\", haptic: .failure)"),
                       "갑판의 시작 실패가 실패 햅틱을 낸다")
        // 2.2.2(160)에서 의도적으로 바꾼 기대값: 종전에는 경고가 즉시 `addLog(…, haptic: .failure)`로 울렸다. 지금은 같은 순간 서는 SENSOR LOST와 겹치지 않게
        //   문장은 즉시, 실패 햅틱은 3 s 뒤에 다른 실패 햅틱을 보고 정한다(DeepSourceWarningHaptic) — 햅틱 자체는 그대로 있다. 배선 전체는
        //   DeepSourceWarningTests.testTheViewYieldsTheToastHapticToOtherFailureHaptics가 고정한다.
        XCTAssertFalse(src.contains("addLog(\"🚨 No depth source below the CoreMotion limit — workout inactive\", haptic: .failure)"),
                       "종전의 즉시 실패 햅틱이 돌아왔다 — 같은 순간의 SENSOR LOST와 겹친다")
        let present = try XCTUnwrap(src.range(of: "private func presentDeepSourceWarning() {"), "깊은 수심원 경고 표시 함수가 없다")
        // 햅틱은 판정 함수(decideDeepSourceHaptic, presentDeepSourceWarning 바로 뒤)의 .play 가지에서 울린다(160 수정 라운드).
        XCTAssertTrue(String(src[present.upperBound...].prefix(2000)).contains("case .play: playHaptic(.failure)"), "깊은 수심원 경고에 실패 햅틱이 없다")
        XCTAssertTrue(src.contains("\"toast.workout_unavailable_depth_fmt\".localized"), "실패 안내 토스트 문장이 없다")
    }

    // MARK: - 심박

    func testScubaPathsUseLiveHeartRateOnly() throws {
        let src = try source("DiveMainView.swift")
        XCTAssertTrue(compact(src).contains("sensorManager.hasRealHeartRateSample || PromoCapture.isActive ? heartRate : 0"),
                      "실측 심박 게이트가 없다")
        XCTAssertEqual(src.components(separatedBy: "heartRate: heartRate,").count - 1, 0,
                       "스쿠버 경로에 멈춘 심박이 그대로 넘어간다 — 1 Hz 실측처럼 로그·가스 추정에 쓰인다")
    }

    // MARK: - 로컬라이즈

    func testOverlayLastLabelIsLocalized() throws {
        let src = try source("DiveMainView.swift")
        XCTAssertFalse(src.contains("Text(\"LAST  "), "오버레이 'LAST'가 영어 하드코딩이다")
        XCTAssertTrue(src.contains("\"label.last_depth_fmt\".localized"))
    }

    func testNewKeysExistInAllLocalesWithOneArgument() throws {
        for loc in locales {
            let strings = try source("\(loc).lproj/Localizable.strings")
            for key in ["label.last_depth_fmt", "toast.workout_unavailable_depth_fmt", "a11y.surface_mode_fmt"] {
                guard let line = strings.split(separator: "\n").first(where: { $0.hasPrefix("\"\(key)\"") }) else {
                    XCTFail("\(loc)에 \(key)가 없다 — 키가 그대로 노출된다"); continue
                }
                XCTAssertEqual(line.components(separatedBy: "%@").count - 1, 1, "\(loc) \(key): %@가 정확히 하나여야 한다")
            }
        }
    }
}
