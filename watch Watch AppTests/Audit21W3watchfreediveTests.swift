//
//  Audit21W3watchfreediveTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 점검 W3-watch-freedive) — 프리다이브 제어 페이지·계기 페이저·상태 엔진 회귀.
//
//  150  탈락한 '잠수'(파도 담금·START/STOP 연타)가 휴식 타이머를 리셋하고, 가짜 휴식 부족 경고를 내고,
//       직전 잠수의 프로파일·심박 추이를 덮어쓰던 결함 — 엔진 표 테스트.
//  149/151/153/154/155/177  제어 페이지 텍스트의 잘림 — 워치 런타임 UIFont로 실제 폭을 재서
//       각 자리의 예산(`.frame`·간격·아이콘을 뺀 값)과 비교한다. em 근사 모델은 쓰지 않는다
//       (FreediveCompactLabelTests 머리 주석: 근사 모델이 8pt 위반 두 건을 통과시켰다).
//  152  잠긴 STA/DYN 수면 도크에 끝내는 방법(크라운) 안내.
//  159/160  STA 심박 통계가 실시간 값을 지어내던 것, DYN 게이지가 목표를 25로 올리던 것.
//
//  예산의 기준은 Ultra 49mm 캔버스 205pt에서 제어 화면 좌우 inset 10pt(실기기 검증값 — FreediveMainScreen
//  body 주석)를 뺀 185pt다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

// MARK: - 150. 엔진 — 탈락한 잠수는 흔적을 남기지 않는다

@MainActor
final class Audit21W3FreediveEngineTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_701_000_000)
    private func t(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    override func setUp() async throws {
        try await super.setUp()
        FreediveStateEngine.clearOrphanState()
    }
    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    private func makeEngine() -> FreediveStateEngine {
        var s = FreediveSettings()
        s.surfaceIntervalMultiplier = 2.0
        s.minSurfaceInterval = 120            // 권장 휴식 = max(직전 × 2, 120초)
        s.enableSurfaceIntervalWarning = true
        let e = FreediveStateEngine(settings: s)
        e.startSession(logTag: "CWT")
        return e
    }

    @discardableResult
    private func tick(_ e: FreediveStateEngine, _ depth: Double, at offset: Double) -> [FreediveStateEngine.Event] {
        e.tick(.init(depth: depth, velocity: 0, now: t(offset), isSensorUnavailable: false))
    }

    private func hasShortRest(_ events: [FreediveStateEngine.Event]) -> Bool {
        events.contains { if case .surfaceIntervalShort = $0 { return true }; return false }
    }

    /// 유효 잠수 1회(시작 = s, 6 m, 수면 도달 = s + 7). 수면 복귀 시각(offset)을 돌려준다.
    @discardableResult
    private func recordValidDive(_ e: FreediveStateEngine, at s: Double) -> Double {
        let sustain = Double(FreediveThresholds.surfaceSustainSec)
        tick(e, 6.0, at: s)
        tick(e, 6.0, at: s + 1)          // sustain → 잠수 시작(시작 = s)
        tick(e, 6.0, at: s + 5)
        tick(e, 0.1, at: s + 7)          // 수면 도달
        tick(e, 0.1, at: s + 7 + sustain)
        return s + 7
    }

    /// 파도 담금: 1 m를 1초 넘게 넘지만 1.5 m에 못 미치고 3초 안에 올라온다 — 유효성 필터에 탈락한다.
    /// 모든 tick의 이벤트를 모아 돌려준다.
    @discardableResult
    private func noiseDip(_ e: FreediveStateEngine, at s: Double) -> [FreediveStateEngine.Event] {
        let sustain = Double(FreediveThresholds.surfaceSustainSec)
        var all: [FreediveStateEngine.Event] = []
        all += tick(e, 1.2, at: s)
        all += tick(e, 1.2, at: s + 1)   // sustain → '잠수' 시작
        XCTAssertEqual(e.phase, .diving, "담금이 잠수 시작으로 감지되는 전제가 깨졌다")
        all += tick(e, 1.3, at: s + 2)
        all += tick(e, 0.1, at: s + 3)   // 수면 도달
        all += tick(e, 0.1, at: s + 3 + sustain)
        XCTAssertEqual(e.phase, .surface)
        return all
    }

    func test150a_noiseDipDoesNotRestartTheRestTimer() async {
        let e = makeEngine()
        let surfaced = recordValidDive(e, at: 0)                    // 수면 복귀 t=7
        tick(e, 0.1, at: 37)
        XCTAssertEqual(e.surfaceIntervalElapsed, 30, accuracy: 0.001)

        let events = noiseDip(e, at: 40)
        XCTAssertEqual(e.diveCount, 1, "담금이 기록되면 안 된다")
        XCTAssertFalse(hasShortRest(events), "잠수가 아닌 담금에 휴식 부족 경고(.retry 햅틱·배너)가 떴다")
        // 담금 직후에도 휴식은 첫 수면 복귀(t=7)부터 계속 센다 — 0:04로 떨어지면 안 된다.
        XCTAssertEqual(e.surfaceIntervalElapsed, 43 - surfaced, accuracy: 0.001,
                       "담금이 휴식 타이머를 0부터 다시 세게 만들었다")
        tick(e, 0.1, at: 60)
        XCTAssertEqual(e.surfaceIntervalElapsed, 60 - surfaced, accuracy: 0.001)

        // 다음 유효 잠수의 '이전 휴식'도 첫 수면 복귀부터다.
        recordValidDive(e, at: 200)
        XCTAssertEqual(e.diveCount, 2)
        XCTAssertEqual(e.subDives[1].surfaceIntervalBefore, 200 - surfaced, accuracy: 0.001,
                       "다음 서브잠수의 이전 휴식이 담금부터 측정됐다")
    }

    func test150b_noiseDipKeepsTheLastDiveProfileAndSessionMax() async {
        let e = makeEngine()
        recordValidDive(e, at: 0)
        let recorded = e.subDives.last?.depthSamples
        XCTAssertNotNil(recorded)
        XCTAssertEqual(e.currentDiveDepthSamples, recorded)

        noiseDip(e, at: 40)
        XCTAssertEqual(e.currentDiveDepthSamples, recorded,
                       "회복 화면이 담금의 곡선을 직전 잠수 옆에 그린다 — 진행 버퍼가 되돌려지지 않았다")

        // 2초짜리 25 m 스파이크(센서 튐)도 기록되지 않으므로 세션 최대 수심을 바꾸지 않는다.
        let sustain = Double(FreediveThresholds.surfaceSustainSec)
        tick(e, 2.0, at: 100)
        tick(e, 2.0, at: 101)            // 시작(=100)
        tick(e, 25.0, at: 101.5)         // 잠수 중 tick — 최대 25 m
        tick(e, 0.1, at: 102)            // 수면 도달 102 → 2초
        tick(e, 0.1, at: 102 + sustain)
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.sessionMaxDepth, 6.0, accuracy: 0.001,
                       "기록되지 않은 스파이크가 제어 페이지의 세션 MAX로 남는다")
    }

    func test150c_shortRestWarningWaitsUntilTheDiveIsCertain() async {
        let e = makeEngine()
        let surfaced = recordValidDive(e, at: 0)                    // 권장 휴식 120초
        // t=20에 재하강(휴식 13초) — 시작 tick에서는 경고하지 않는다(아직 잠수인지 모른다).
        XCTAssertFalse(hasShortRest(tick(e, 5.0, at: 20)))
        XCTAssertFalse(hasShortRest(tick(e, 5.0, at: 21)), "유효성이 정해지기 전에 경고했다")
        XCTAssertEqual(e.phase, .diving)
        XCTAssertFalse(hasShortRest(tick(e, 5.0, at: 22)), "2초 경과 — 아직 기록이 보장되지 않는다")
        // 3초 경과 + 1.5 m 도달 + 수면 아래 → 이 잠수는 반드시 기록된다 → 이때 1회.
        let fired = tick(e, 5.0, at: 23)
        XCTAssertTrue(hasShortRest(fired), "잠수가 확실해진 뒤에도 휴식 부족 경고가 나오지 않았다")
        if let warning = fired.first(where: { if case .surfaceIntervalShort = $0 { return true }; return false }),
           case let .surfaceIntervalShort(elapsed, recommended) = warning {
            XCTAssertEqual(elapsed, Int(21 - surfaced), "경고의 휴식 경과는 재하강 감지 시점의 값이어야 한다")
            XCTAssertEqual(recommended, 120)
        }
        XCTAssertFalse(hasShortRest(tick(e, 5.0, at: 24)), "경고가 반복됐다")
        XCTAssertFalse(hasShortRest(tick(e, 5.0, at: 30)))
    }

    /// 1.5 m는 넘었지만 3초 전에 수면에 닿은 잠수 — 경과 3초가 되는 tick에는 이미 수면 위라서 기록이
    /// 보장되지 않는다. 경고는 '기록될 것이 확실한' 잠수에만 난다.
    func test150d_deepButShortDipThatSurfacesBeforeThreeSecondsNeverWarns() async {
        let e = makeEngine()
        recordValidDive(e, at: 0)
        var all: [FreediveStateEngine.Event] = []
        all += tick(e, 2.0, at: 20)
        all += tick(e, 2.0, at: 21)      // 시작(=20), 휴식 14초 < 권장 120초 → 경고 보류
        all += tick(e, 3.0, at: 21.5)    // 잠수 중 — 최대 3 m(≥ 1.5 m)
        all += tick(e, 0.1, at: 22)      // 수면 도달 22 → 2초
        all += tick(e, 0.1, at: 23)      // 경과 3초지만 수면 위
        all += tick(e, 0.1, at: 24)      // 종료 확정 — 2초라 탈락
        XCTAssertEqual(e.phase, .surface)
        XCTAssertEqual(e.diveCount, 1, "2초짜리 담금이 기록됐다")
        XCTAssertFalse(hasShortRest(all), "기록되지 않은 담금에 휴식 부족 경고가 떴다")
    }

    func test150e_manualFalseStartKeepsRestAndTheLastHoldHeartTrend() async {
        let e = makeEngine()
        e.startManualDive(now: t(0))
        e.recordHeartRate(80); e.recordHeartRate(72); e.recordHeartRate(66)
        XCTAssertNotNil(e.endManualDive(now: t(30)))                // 유효 홀드, 수면 복귀 t=30
        XCTAssertEqual(e.heartRateSeries, [80, 72, 66])
        XCTAssertEqual(e.startHeartRate, 80)
        e.tickManual(now: t(40))
        XCTAssertEqual(e.surfaceIntervalElapsed, 10, accuracy: 0.001)

        // 액션 버튼 두 번 / 젖은 손 더블탭 — 1초짜리 '홀드'.
        let started = e.startManualDive(now: t(45))
        XCTAssertFalse(hasShortRest(started), "START 순간에 휴식 부족 경고가 났다 — 기록될지 아직 모른다")
        e.recordHeartRate(95)
        XCTAssertNil(e.endManualDive(now: t(46)), "3초 미만 홀드는 기록되지 않는다")

        XCTAssertEqual(e.diveCount, 1)
        XCTAssertEqual(e.heartRateSeries, [80, 72, 66], "직전 홀드의 심박 추이가 지워졌다")
        XCTAssertEqual(e.startHeartRate, 80, "직전 홀드의 START HR이 지워졌다")
        e.tickManual(now: t(50))
        XCTAssertEqual(e.surfaceIntervalElapsed, 20, accuracy: 0.001,
                       "START/STOP 연타가 휴식 타이머를 0부터 다시 세게 만들었다")
    }

    func test150f_manualShortRestWarningFiresOnceAfterThreeSeconds() async {
        let e = makeEngine()
        e.startManualDive(now: t(0))
        XCTAssertNotNil(e.endManualDive(now: t(30)))                // 권장 휴식 max(60, 120) = 120
        e.tickManual(now: t(35))

        XCTAssertFalse(hasShortRest(e.startManualDive(now: t(40))))
        XCTAssertFalse(hasShortRest(e.tickManual(now: t(41))))
        XCTAssertFalse(hasShortRest(e.tickManual(now: t(42))))
        XCTAssertTrue(hasShortRest(e.tickManual(now: t(43))),
                      "STA/DYN 홀드가 3초를 넘었는데 휴식 부족 경고가 없다 — 종목의 경고가 사라졌다")
        XCTAssertFalse(hasShortRest(e.tickManual(now: t(44))), "경고가 반복됐다")
    }

    /// 리뷰 반영(2026-09-22): 탈락한 담금은 휴식 타이머는 되돌리지만 **30분 idle 창은 다시 시작한다** — 수정 전 동작 그대로다.
    ///   1.2 m 넘게 1초 이상 잠겨야 담금으로 잡히므로 갑판에 방치된 워치에서는 생기지 않는다. 물에서 활동 중인 세션이
    ///   첫 수면 복귀 기준으로 끝날 후보가 되면 안 된다(이 테스트의 첫 판은 반대 동작을 고정했다 — 결함 150의 범위 밖 변경이었다).
    func test150g_invalidDipStillCountsAsWaterActivityForTheIdleWindow() async {
        let e = FreediveStateEngine()
        e.startSession(logTag: "CWT")
        let started = Date()                       // startSession은 실제 시각을 쓴다 — 그 뒤로 주입한다
        let sustain = Double(FreediveThresholds.surfaceSustainSec)
        func at(_ s: Double) -> Date { started.addingTimeInterval(s) }
        e.tick(.init(depth: 1.2, velocity: 0, now: at(600), isSensorUnavailable: false))
        e.tick(.init(depth: 1.2, velocity: 0, now: at(601), isSensorUnavailable: false))
        e.tick(.init(depth: 0.1, velocity: 0, now: at(602), isSensorUnavailable: false))
        e.tick(.init(depth: 0.1, velocity: 0, now: at(602 + sustain), isSensorUnavailable: false))
        XCTAssertEqual(e.diveCount, 0)
        XCTAssertEqual(e.surfaceIntervalElapsed, 0, accuracy: 0.001, "잠수가 없는데 휴식 경과가 생겼다")

        let idle = Double(FreediveThresholds.sessionIdleEndSec)
        let early = e.tick(.init(depth: 0.1, velocity: 0, now: at(idle + 5), isSensorUnavailable: false))
        XCTAssertFalse(early.contains(.sessionIdleEnd), "물에서 담금이 있었는데 세션 시작 기준으로 idle 종료 후보가 됐다")
        let late = e.tick(.init(depth: 0.1, velocity: 0, now: at(602 + idle + 5), isSensorUnavailable: false))
        XCTAssertTrue(late.contains(.sessionIdleEnd), "담금 뒤 30분이 지나도 idle 종료 후보가 나오지 않는다")
    }
}

// MARK: - 표시 규칙·폭 예산

final class Audit21W3FreediveDisplayTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 제어 화면 콘텐츠 폭 — 205pt 캔버스 − 좌우 inset 10pt(실기기 검증값).
    private let contentWidth: CGFloat = 185

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func raw(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// `//` 주석을 뺀 소스(문자열 리터럴 안의 `//`는 보존).
    private func code(_ rel: String) throws -> String {
        try raw(rel).split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var inString = false, prev: Character = " "
            var out = ""
            for ch in line {
                if ch == "\"" && prev != "\\" { inString.toggle() }
                if !inString && ch == "/" && prev == "/" { out.removeLast(); break }
                out.append(ch); prev = ch
            }
            return out
        }.joined(separator: "\n")
    }

    /// `marker`로 시작하는 선언의 본문(첫 `{`부터 짝이 맞는 `}`까지).
    private func body(of marker: String, in src: String) throws -> String {
        let start = try XCTUnwrap(src.range(of: marker), "\(marker) 를 찾지 못했다")
        var depth = 0, inString = false, prev: Character = " ", began = false
        var out = ""
        for ch in src[start.lowerBound...] {
            if ch == "\"" && prev != "\\" { inString.toggle() }
            if !inString {
                if ch == "{" { depth += 1; began = true }
                if ch == "}" { depth -= 1 }
            }
            out.append(ch); prev = ch
            if began && depth == 0 { break }
        }
        return out
    }

    private func value(_ key: String, _ locale: String) throws -> String? {
        for line in try raw("watch Watch App/\(locale).lproj/Localizable.strings")
            .split(separator: "\n", omittingEmptySubsequences: false) where line.hasPrefix("\"\(key)\"") {
            guard let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        return nil
    }

    // MARK: 측정 (워치 런타임 폰트)

    private func textWidth(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width
    }
    private func monoWidth(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: size, weight: weight)]).width
    }
    private func symbolWidth(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight) throws -> CGFloat {
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: config), "심볼 \(name) 이 없다").size.width
    }

    /// `lineLimit(1) + minimumScaleFactor(floor)`인 Text가 `budget`에 잘리지 않고 8pt 이상으로 들어가는가.
    private func assertFits(_ key: String, size: CGFloat, weight: UIFont.Weight, floor: CGFloat,
                            budget: CGFloat, _ why: String, line: UInt = #line) throws {
        var over: [String] = []
        for loc in locales {
            let v = try XCTUnwrap(value(key, loc), "\(loc)에 \(key)가 없다", line: line)
            let w = textWidth(v, size, weight)
            let scale = min(1, budget / w)
            if scale < floor || scale * size < 8.0 {
                over.append(String(format: "[%@] '%@' %.1fpt > %.1fpt (필요 배율 %.2f < %.2f)", loc, v, w, budget / floor, scale, floor))
            }
        }
        XCTAssertTrue(over.isEmpty, "\(key) — \(why):\n" + over.joined(separator: "\n"), line: line)
    }

    // MARK: 149 — DYN 랩 입력 행

    func test149_lapRowShowsTheResultDistance() {
        XCTAssertEqual(FreediveDisplayRules.lapStepperText(laps: 3, poolLength: 25, targetDistance: 75, unitSymbol: "m"),
                       .init(labelKey: "dyn.lap", value: "= 75m", isEntered: true))
        XCTAssertEqual(FreediveDisplayRules.lapStepperText(laps: 12, poolLength: 25, targetDistance: 300, unitSymbol: "yd"),
                       .init(labelKey: "dyn.lap", value: "= 300yd", isEntered: true))
        XCTAssertEqual(FreediveDisplayRules.lapStepperText(laps: 0, poolLength: 25, targetDistance: 75, unitSymbol: "m"),
                       .init(labelKey: "dyn.lap", value: "/75m", isEntered: false),
                       "랩 입력 전에도 라벨은 LAP, 목표 거리는 '/75m' 참고값(리뷰 반영)")
    }

    /// 스테퍼 옆 텍스트 열: 185 − 좌우 패딩 5×2 − 버튼 44×2 − 카운터 22 − HStack 간격 5×3 = 50pt.
    private var lapColumn: CGFloat { contentWidth - 10 - 44 * 2 - 22 - 5 * 3 }

    func test149_lapRowValuesFitTheStepperColumnWithoutShrinking() {
        // 풀 10~100(설정 범위), 거리 ≤ 300(목표 상한)까지는 축소 없이 11pt 그대로 들어가야 한다.
        var over: [String] = []
        for unit in ["m", "yd"] {
            for pool in stride(from: 10, through: 100, by: 5) {
                var laps = 1
                while laps * pool <= 300 {
                    let v = FreediveDisplayRules.lapStepperText(laps: laps, poolLength: pool, targetDistance: 300, unitSymbol: unit).value
                    let w = monoWidth(v, 11, .bold)
                    if w > lapColumn { over.append(String(format: "'%@' %.1fpt", v, w)) }
                    laps += 1
                }
            }
            let target = FreediveDisplayRules.lapStepperText(laps: 0, poolLength: 25, targetDistance: 300, unitSymbol: unit).value
            if monoWidth(target, 11, .bold) > lapColumn { over.append("목표 '\(target)'") }
        }
        XCTAssertTrue(over.isEmpty, "랩 행 값이 \(lapColumn)pt 열을 넘는다:\n" + over.joined(separator: "\n"))
        // 비현실적으로 긴 입력(1000 yd)도 0.73 하한 안에서는 잘리지 않는다.
        let extreme = FreediveDisplayRules.lapStepperText(laps: 40, poolLength: 25, targetDistance: 300, unitSymbol: "yd").value
        XCTAssertLessThanOrEqual(monoWidth(extreme, 11, .bold) * 0.73, lapColumn)
    }

    func test149_lapRowLabelsFitInEveryLocale() throws {
        try assertFits("dyn.lap", size: 10, weight: .bold, floor: 0.8, budget: lapColumn, "랩 입력 행 라벨")

    }

    func test149_stepperRowUsesTheRuleAndTheLockedRowKeepsTheEquation() throws {
        let src = try code("watch Watch App/FreediveMainScreen.swift")
        let stepper = try body(of: "private func lapStepperRow", in: src)
        XCTAssertTrue(stepper.contains("FreediveDisplayRules.lapStepperText("), "스테퍼 행이 규칙을 쓰지 않는다")
        XCTAssertFalse(stepper.contains(" x \\(dynPoolLength)"), "스테퍼 행에 50pt 열을 넘는 등식이 다시 들어왔다")
        // 잠긴 행은 버튼이 없어 폭(≈149pt)이 충분하다 — 등식을 유지한다.
        let locked = try body(of: "private func lockedLapRow", in: src)
        XCTAssertTrue(locked.contains(" x \\(dynPoolLength)"))
        let lockedColumn = contentWidth - 8 * 2 - 6 - (try symbolWidth("lock.fill", 13, .black))
        XCTAssertLessThanOrEqual(monoWidth("12 x 25yd = 300yd", 11, .bold), lockedColumn)
    }

    // MARK: 151 · 153 — 수심 종목 휴식 패널

    func test151_theRestCountdownIsLabelledAsRemainingNotTarget() throws {
        XCTAssertEqual(FreediveDisplayRules.restValueLabelKey(isEnough: false), "freedive.control.rest_left")
        XCTAssertEqual(FreediveDisplayRules.restValueLabelKey(isEnough: true), "freedive.control.rest_time")
        for loc in locales {
            let left = try XCTUnwrap(value("freedive.control.rest_left", loc))
            let target = try XCTUnwrap(value("freedive.col.target", loc))
            XCTAssertNotEqual(left, target, "\(loc): 남은 휴식 라벨이 '목표'와 같다 — 카운트다운이 목표로 읽힌다")
        }
        let panel = try body(of: "private func depthRecoveryInstrument", in: try code("watch Watch App/FreediveMainScreen.swift"))
        XCTAssertTrue(panel.contains("label: FreediveDisplayRules.restValueLabelKey(isEnough: siEnough).localized"))
        XCTAssertTrue(panel.contains("value: siEnough ? siElapsedString : siRemainingString"),
                      "라벨과 값의 짝이 바뀌었다 — 권장 미만의 값은 남은 시간이다")
        XCTAssertFalse(panel.contains("\"freedive.col.target\".localized"),
                       "휴식 패널에 'Target' 라벨이 남아 있다")
    }

    /// 회복 다이얼 오른쪽 열: 185 − 다이얼 91 − HStack 간격 10 = 84pt.
    private var restColumn: CGFloat { contentWidth - 91 - 10 }

    func test153_restPanelTextFitsInEveryLocale() throws {
        let lungs = try symbolWidth("lungs.fill", 13, .bold)
        let check = try symbolWidth("checkmark.circle.fill", 13, .bold)
        try assertFits("freedive.control.resting", size: 13, weight: .black, floor: 0.66,
                       budget: restColumn - lungs - 4, "휴식 패널 머리글(권장 미만)")
        try assertFits("freedive.control.rest_ok", size: 13, weight: .black, floor: 0.66,
                       budget: restColumn - check - 4, "휴식 패널 머리글(충분)")
        for key in ["freedive.control.rest_left", "freedive.control.rest_time", "freedive.control.last_dive"] {
            try assertFits(key, size: 10, weight: .bold, floor: 0.8, budget: restColumn, "휴식 패널 값 라벨")
        }
        let panel = try body(of: "private func depthRecoveryInstrument", in: try code("watch Watch App/FreediveMainScreen.swift"))
        XCTAssertTrue(panel.contains("FreediveDisplayRules.restHeaderKey(isEnough: siEnough).localized"))
        XCTAssertTrue(panel.contains("label: FreediveDisplayRules.lastDiveLabelKey.localized"))
        for general in ["\"freedive.rest.surface\"", "\"freedive.rest.enough\"", "\"freedive.stat.last_dive\""] {
            XCTAssertFalse(panel.contains(general), "휴식 패널이 일반 키 \(general) 를 다시 쓴다 — 긴 로케일에서 잘린다")
        }
    }

    func test153_generalKeysKeepTheirFullText() throws {
        // 제어 페이지 축약은 새 키로 했다 — 일반 키(로그 상세 등)는 줄이지 않는다.
        XCTAssertEqual(try value("freedive.rest.surface", "de"), "Oberflächenpause")
        XCTAssertEqual(try value("freedive.stat.last_dive", "ru"), "Последнее погружение")
        XCTAssertEqual(try value("label.water_lock_on", "es"), "BLOQUEO POR AGUA ACTIVO")
    }

    // MARK: 154 · 177 — 워터락 상태 도크

    /// 도크 안쪽 폭: 185 − 좌우 패딩 11×2 = 163pt.
    private var dockInner: CGFloat { contentWidth - 22 }

    func test154_waterLockDockRowsFitInEveryLocale() throws {
        let lock = try symbolWidth("lock.fill", 11, .black)
        let arrow = try symbolWidth("arrow.down.to.line.compact", 11, .black)
        let auto = monoWidth("AUTO", 11, .black)
        // 첫 줄: 자물쇠 · 라벨 · Spacer(min 4) · 화살표 · AUTO, 간격 6 × 4.
        let row1 = dockInner - lock - 4 - arrow - auto - 6 * 4
        try assertFits("freedive.control.water_lock", size: 12, weight: .bold, floor: 0.73, budget: row1,
                       "워터락 도크 첫 줄 라벨")
        // 둘째 줄: 크라운 · 안내문 · Spacer(0), 간격 4 × 2 — 잠긴 다이버에게 끝내는 방법을 알려 주는 유일한 문장.
        // v2.1 (2026-09-25): 워터락 해제는 크라운 길게 누르기(watchOS 9+) — 기호도 누르기(press)로 바꿨다.
        let crown = try symbolWidth("digitalcrown.press.fill", 9, .bold)
        let row2 = dockInner - crown - 4 * 2
        try assertFits("freedive.waterlock.end_hint", size: 10, weight: .medium, floor: 0.8, budget: row2,
                       "워터락 도크 종료 안내")

        let dock = try body(of: "private func waterLockStatusDock", in: try code("watch Watch App/FreediveMainScreen.swift"))
        XCTAssertTrue(dock.contains("Text(\"freedive.control.water_lock\".localized)"))
        // 병합 후(2026-09-22): VoiceOver 라벨은 전체 문구(일반 키)가 맞다 — 화면에 **보이는** Text만 본다.
        let visible = dock.replacingOccurrences(of: ".accessibilityLabel(Text(\"label.water_lock_on\".localized))", with: "")
        XCTAssertFalse(visible.contains("Text(\"label.water_lock_on\".localized)"),
                       "도크가 8개 로케일에서 잘리는 일반 키를 다시 쓴다")
    }

    func test154_newKeysExistInEveryLocaleAndTheRussianHintIsTheShortForm() throws {
        for key in ["freedive.control.resting", "freedive.control.rest_ok", "freedive.control.rest_left",
                    "freedive.control.rest_time", "freedive.control.last_dive", "freedive.control.water_lock"] {
            for loc in locales {
                let v = try XCTUnwrap(value(key, loc), "\(loc)에 \(key)가 없다")
                XCTAssertFalse(v.isEmpty)
                XCTAssertFalse(v.contains("%"), "\(loc) \(key) 에 형식 지정자가 섞였다")
            }
        }
        // v2.1 (2026-09-25): 해제 제스처는 길게 누르기 — 'Удерживайте'가 더 길어 동사 뒤를 콜론형으로 줄였다(0.8 하한 안).
        XCTAssertEqual(try value("freedive.waterlock.end_hint", "ru"), "Удерживайте колёсико: выход")
    }

    // MARK: 177 — 제어 페이지 헤더

    func test177_headerStateFitsEveryDisciplineAndState() throws {
        let src = try code("watch Watch App/FreediveMainScreen.swift")
        let header = try body(of: "private func instrumentHeader", in: src)
        XCTAssertFalse(header.contains("\"lock.fill\""),
                       "헤더에 자물쇠 기호가 돌아왔다 — 페이저가 같은 기호를 이미 그리고, 138pt에서 15pt를 빼앗는다")
        let pager = try code("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertTrue(pager.contains("waterLockGlyph"), "페이저의 잠금 기호가 사라졌다 — 제어 페이지에 잠금 표시가 없다")
        XCTAssertTrue(try body(of: "private var waterLockGlyph", in: pager).contains(".position(x: 132, y: 18)"))

        let states = try body(of: "private var headerStateText", in: src)
        XCTAssertTrue(states.contains("FreediveDisplayRules.depthDivingHeaderText(diveNumber: engine.diveCount + 1)"))
        XCTAssertEqual(FreediveDisplayRules.depthDivingHeaderText(diveNumber: 12), "#12")

        // 헤더 폭 138pt = 막대 3 · 종목 코드(13pt black mono) · 구분선 1 · 상태 · [신호] · Spacer, 간격 5.
        XCTAssertTrue(header.contains("HStack(spacing: 5)"), "헤더 간격이 바뀌었다 — 아래 예산을 다시 잴 것")
        let signal = max(try symbolWidth("dot.radiowaves.left.and.right", 10, .bold),
                         try symbolWidth("antenna.radiowaves.left.and.right.slash", 10, .bold))
        func budget(code: String, withSignal: Bool) -> CGFloat {
            let elements: CGFloat = withSignal ? 6 : 5            // 막대·코드·구분선·상태·[신호]·Spacer
            return 138 - 3 - monoWidth(code, 13, .black) - 1 - (withSignal ? signal : 0) - 5 * (elements - 1)
        }
        func check(_ text: String, _ label: String, _ room: CGFloat) -> String? {
            let w = textWidth(text, 11, .bold)
            return w * 0.73 > room ? String(format: "%@ '%@' %.1fpt × 0.73 > %.1fpt", label, text, w, room) : nil
        }
        var over: [String] = []
        for code in ["CWT", "CWTB", "FIM"] {                     // 수심 종목: 신호 기호 항상
            let room = budget(code: code, withSignal: true)
            if let o = check(FreediveDisplayRules.depthDivingHeaderText(diveNumber: 99), "\(code) diving", room) { over.append(o) }
            for loc in locales {
                for key in ["label.ready", "freedive.status.surface"] {
                    if let o = check(try XCTUnwrap(value(key, loc)), "\(code) \(key)[\(loc)]", room) { over.append(o) }
                }
            }
        }
        for loc in locales {
            let staRoom = budget(code: "STA", withSignal: false)
            for key in ["sta.ready", "sta.recovery"] {
                if let o = check(try XCTUnwrap(value(key, loc)), "STA \(key)[\(loc)]", staRoom) { over.append(o) }
            }
            let hold = String(format: try XCTUnwrap(value("sta.hold_number", loc)), 99)
            if let o = check(hold, "STA hold[\(loc)]", staRoom) { over.append(o) }
            for code in ["DYN", "DNF"] {
                for key in ["label.ready", "dyn.recovery"] {
                    if let o = check(try XCTUnwrap(value(key, loc)), "\(code) \(key)[\(loc)]",
                                     budget(code: code, withSignal: false)) { over.append(o) }
                }
                let rep = String(format: try XCTUnwrap(value("dyn.rep_count", loc)), 99)
                if let o = check(rep, "\(code) rep[\(loc)]", budget(code: code, withSignal: true)) { over.append(o) }
            }
        }
        XCTAssertTrue(over.isEmpty, "제어 페이지 헤더 상태 문구가 0.73 하한으로도 잘린다:\n" + over.joined(separator: "\n"))
    }

    // MARK: 152 — 잠긴 STA/DYN 수면 도크의 종료 안내

    func test152_lockedSurfaceDockTellsHowToFinish_runningDockDoesNot() throws {
        let src = try code("watch Watch App/FreediveMainScreen.swift")
        let manualDock = try body(of: "private func manualActionDock", in: src)
        XCTAssertTrue(manualDock.contains("showsEndHint: true"),
                      "잠긴 준비·회복 도크에 끝내는 방법이 없다 — 보이는 조작이 'NEXT REP'뿐이라 액션 버튼이 새 홀드를 시작한다")
        let run = try body(of: "private func manualRunInstrument", in: src)
        XCTAssertFalse(run.contains("showsEndHint: true"),
                       "진행 중 홀드 도크에 종료 안내가 들어갔다 — 홀드 중 크라운 해제는 확인창을 띄우지 않는다")
        let dock = try body(of: "private func actionButtonDock", in: src)
        XCTAssertTrue(dock.contains("let endHint = showsEndHint && DiveSensorManager.hasActionButton"))
        XCTAssertTrue(dock.contains("Text(\"freedive.waterlock.end_hint\".localized)"))
        // 두 줄이어도 44pt 도크를 넘지 않는다(막대 19 + 간격 3 + 10pt 줄 + 세로 패딩 8) — 넘으면 회복 다이얼 줄이 눌린다.
        let hintLine = UIFont.systemFont(ofSize: 10, weight: .medium).lineHeight
        XCTAssertLessThanOrEqual(19 + 3 + hintLine + 8, 44)
        XCTAssertTrue(dock.contains(".padding(.vertical, endHint ? 4 : 0)"))
    }

    // MARK: 155 — 잠수 시간 줄

    func test155_diveTimeRowNoLongerCarriesTheAscentReadout() throws {
        let src = try code("watch Watch App/FreediveMainScreen.swift")
        let dive = try body(of: "private func depthDiveInstrument", in: src)
        XCTAssertFalse(dive.contains("Image(systemName: \"arrow.up\")"),
                       "잠수 시간 줄에 상승속도가 돌아왔다 — 피트에서 상승할 때마다 줄이 넘친다")
        XCTAssertEqual(dive.components(separatedBy: "ascentDisplayString").count - 1, 1,
                       "상승속도는 아래 스트립(ASCENT) 한 곳에만 있어야 한다")
        XCTAssertTrue(dive.contains("\"freedive.ascent.label\".localized"), "스트립의 ASCENT 칸이 사라졌다")

        // 잠수 시간 줄: 값 열 185 − 레일 29 − 간격 9 = 147pt. 타이머 아이콘 · 29pt 시간 · Spacer(0), 간격 5.
        let column = contentWidth - 29 - 9
        let timer = try symbolWidth("timer", 11, .bold)
        XCTAssertLessThanOrEqual(monoWidth("59:59", 29, .black), column - timer - 5 * 2)
        // 스트립 칸(≈(185 − 구분선 2) / 3)에서 가장 긴 상승속도(피트 세 자리)가 0.58 하한 안에 든다.
        let cell = (contentWidth - 2) / 3
        XCTAssertLessThanOrEqual(monoWidth("999ft/min", 15, .black) * 0.58, cell)
    }

    // MARK: 159 — STA 심박 통계

    func test159_heartStatisticsAreEmptyWithoutSamples() throws {
        XCTAssertNil(FreediveDisplayRules.lowestHeartRate([]), "샘플이 없는데 최저 심박이 생겼다")
        XCTAssertNil(FreediveDisplayRules.averageHeartRate([]), "샘플이 없는데 평균 심박이 생겼다")
        XCTAssertEqual(FreediveDisplayRules.lowestHeartRate([72, 64.6, 80]), 65)
        XCTAssertEqual(FreediveDisplayRules.averageHeartRate([70, 71, 73]), 71)
        let pager = try code("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertTrue(pager.contains("lowestHR: FreediveDisplayRules.lowestHeartRate(engine.heartRateSeries)"))
        XCTAssertTrue(pager.contains("avgHR: FreediveDisplayRules.averageHeartRate(engine.heartRateSeries)"))
        XCTAssertFalse(pager.contains("?? heartRate"), "실시간 심박이 통계 자리의 대체값으로 돌아왔다")
    }

    // MARK: 160 — DYN 거리 게이지 상한

    func test160_dynGaugeUsesTheDiversTargetAsIs() throws {
        for target in [10.0, 15, 20, 25, 75, 300] {
            XCTAssertEqual(FreediveDisplayRules.dynGaugeMax(targetDisplay: target), target,
                           "목표 \(target)가 게이지에서 다른 값으로 바뀌었다")
        }
        XCTAssertEqual(FreediveDisplayRules.dynGaugeMax(targetDisplay: 0), Double(FreediveSettings().dynTargetDistance))
        let pager = try code("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        XCTAssertTrue(pager.contains("targetDistance: FreediveDisplayRules.dynGaugeMax(targetDisplay: dynTargetDisplay)"))
        XCTAssertFalse(pager.contains("max(dynTargetDisplay, 25)"), "게이지가 목표를 25로 올리는 하한이 돌아왔다")
    }

    // MARK: 150 — 회복 화면은 기록된 직전 잠수를 읽는다

    func test150_recoveryProfileReadsTheRecordedDive() throws {
        let pager = try code("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
        let source = try body(of: "private var profileSamplesSource", in: pager)
        XCTAssertTrue(source.contains("if isRecovering, let r = recorded, r.count >= 2 { return r }"),
                      "회복 중 프로파일이 진행 버퍼를 먼저 읽는다 — 탈락한 담금의 곡선이 직전 잠수 옆에 그려질 수 있다")
        XCTAssertTrue(try body(of: "private var avgDepthText", in: pager).contains("profileSamplesSource"),
                      "평균 수심과 프로파일이 다른 소스를 본다")
    }
}
