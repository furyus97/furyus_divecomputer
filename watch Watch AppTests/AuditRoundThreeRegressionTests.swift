//
//  AuditRoundThreeRegressionTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드) — **앞선 수정 배치가 스스로 만든 회귀 4건**의 계약.
//
//  이 파일의 존재 이유가 조금 특별하다. 여기 고정된 결함들은 원래 코드의 결함이 아니라
//  2.0.1 감사 1·2라운드의 *수정*이 만든 것이다. 넷 다 "고쳤다"고 커밋된 뒤에 발견됐고,
//  셋은 고치려던 결함을 그대로 남긴 채 새 결함만 추가했다. 그래서 각 테스트는
//  '원래 결함'과 '수정이 만든 결함'을 **양쪽 다** 막는 형태로 쓴다 — 한쪽만 막으면
//  다음 사람이 반대쪽으로 되돌린다.
//
//   R1 hold N₂ 보상 창의 기준점이 앱 실행 시각이었다 → 커밋이 내세운 13분 시나리오가 창 밖.
//      끝점은 무제한(86400 s)이라 갑판 방치가 30 m 로딩이 됐다.
//   R3 액션 버튼 종료 확인창이 워터락(=탭 차단) 중에 떠서 답할 수 없었다.
//   R4 신선도를 측정 시각으로 되감아, 몇 초 늦게 오는 배달(4~9 s 가정 — 실기기에서 잰 값이 아니다)에서 SENSOR DELAY가 플랩했다.
//  (R2 프리다이브 idle 보류의 도달 불가 회귀는 WaterContactEvidenceTests에 있다 —
//   그 파일이 물 접촉 증거의 수명 계약을 이미 소유하고 있어서 같이 둔다.)
//

import XCTest
@testable import watch_Watch_App

final class AuditRoundThreeRegressionTests: XCTestCase {

    // MARK: - 소스 읽기

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    /// #filePath는 **헬퍼의 기본 인자**로만 받는다 — test 메서드에 달면 XCTest가 발견하지 못해
    /// 그 테스트가 조용히 실행되지 않는다(통과 목록에도 나타나지 않는다).
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// finalizeSensorLostHold의 본문(다음 doc 주석까지) — SensorLostHoldTissueTests와 같은 경계.
    private func holdFinalizeBody() throws -> String {
        let src = try source("DiveMainView.swift")
        guard let a = src.range(of: "private func finalizeSensorLostHold() {"),
              let e = src.range(of: "\n    /// confirmEndDive", range: a.upperBound..<src.endIndex) else {
            XCTFail("finalizeSensorLostHold를 찾지 못했다"); return ""
        }
        return compact(String(src[a.lowerBound..<e.lowerBound]))
    }

    // MARK: - R1 · hold N₂ 보상 창

    /// [수정이 만든 결함] 보상 구간의 시작점이 `lastTissueAdvanceTime`이었다. hold는 정의상
    /// 재실행 경로에서만 들어오고 그 값은 vm 초기화값 = **앱 실행 시각**이다. 커밋이 내세운
    /// 시나리오(30 m에서 앱 사망 → 13분 체류 → 상승)의 13분이 통째로 창 밖이라, 고치려던
    /// 비보수 결함(다음 다이브 NDL 과대·비행금지 과소)이 그대로 남아 있었다.
    func testHoldWindowStartsAtTheTissueSnapshotNotAppLaunch() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("let holdAnchor = holdCompensationStart(fallback: lastTissueAdvanceTime)"),
                      """
                      보상 구간의 시작점을 조직 스냅샷에서 잡지 않는다 — 앱 실행 시각을 기준으로 삼으면 \
                      크래시~재실행 사이의 수중 체류가 통째로 누락된다(비보수).
                      """)
        XCTAssertFalse(body.contains("holdNow.timeIntervalSince(lastTissueAdvanceTime)"),
                       "앱 실행 시각 기준(회귀 형태)이 돌아왔다")
    }

    /// 시작점은 재부팅 갭 경로(onDiveResume)와 **같은** 기준이어야 한다 — 두 경로가 다른 시각을
    /// 쓰면 같은 크래시가 hold로 끝나느냐 resume으로 끝나느냐에 따라 조직 부하가 달라진다.
    func testHoldStartUsesTheSameAnchorAsTheRebootGapPath() throws {
        let src = try source("DiveMainView.swift")
        guard let a = src.range(of: "private func holdCompensationStart(fallback: Date) -> Date {"),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else {
            return XCTFail("holdCompensationStart를 찾지 못했다")
        }
        let helper = compact(String(src[a.lowerBound..<e.upperBound]))
        XCTAssertTrue(helper.contains("UserDefaults.standard.double(forKey: \"tissuesPN2SavedAt\")"),
                      "hold 시작점이 tissuesPN2SavedAt에서 오지 않는다 — 재부팅 갭 경로와 기준이 갈린다")
        XCTAssertTrue(helper.contains("if let ds = sessionController.recoveredDiveStartTime, ds > start { start = ds }"),
                      "다이브 시작 클램프가 없다 — 입수 전 수면 구간까지 수심 로딩된다")
        XCTAssertTrue(helper.contains("return min(start, fallback)"),
                      """
                      워터마크보다 뒤로 갈 수 있다 — 그만큼의 조직 로딩이 사라진다(비보수 방향). \
                      시작점은 절대 워터마크보다 늦어선 안 된다.
                      """)
    }

    /// [수정이 만든 결함 ②] 끝점이 '지금'이고 상한이 86400 s였다. hold 오버레이가 갑판에서
    /// 몇 시간 방치되면 그 시간이 전부 추정 수심(30 m) 로딩으로 적재돼, 하지도 않은 감압 의무 →
    /// surfacedWithDecoObligation 래치 → DECO VIOL → 24 h 비행금지가 만들어진다.
    func testHoldWindowEndIsBoundedByEvidenceAndAPlausibleCap() throws {
        let body = try holdFinalizeBody()
        XCTAssertTrue(body.contains("let holdEnd = min(holdNow, max(vm.sensorLostHoldSubmergedUntil, holdAnchor))"),
                      """
                      끝점이 '지금'이다 — 갑판에 방치된 hold 시간이 전부 수심 로딩으로 적재된다. \
                      물 밖 증거가 잡힌 시점에서 멈춰야 한다.
                      """)
        XCTAssertTrue(body.contains("DiveThresholds.sensorLostHoldMaxCompensationSec"),
                      "보상 상한이 상수로 오지 않는다")
        XCTAssertFalse(body.contains("86400"), "24 h 상한(사실상 무제한)이 돌아왔다")
        XCTAssertLessThanOrEqual(DiveThresholds.sensorLostHoldMaxCompensationSec, 4 * 3600,
                                 """
                                 보상 상한이 \(DiveThresholds.sensorLostHoldMaxCompensationSec) s다 — 단일 탱크 \
                                 다이브의 남은 저면 시간보다 훨씬 크면 상한이 없는 것과 같다.
                                 """)
        XCTAssertGreaterThanOrEqual(DiveThresholds.sensorLostHoldMaxCompensationSec, 3600,
                                    "상한이 1 h 미만이면 정상적인 긴 다이브의 로딩을 잘라낸다(비보수)")
    }

    /// 증거 창은 hold 중 1 Hz로 연장되고, 물 밖 증거가 잡히면 멈춘다.
    func testHoldTickExtendsTheSubmergedEvidenceWindow() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("if !sensorManager.cmReportsOutOfWater { vm.sensorLostHoldSubmergedUntil = now }"),
                      """
                      hold 틱이 '아직 수중' 증거 창을 갱신하지 않는다 — 끝점이 영영 .distantPast에 \
                      머물러 보상이 0이 되거나(누락), 반대로 무한정 늘어난다.
                      """)
    }

    // MARK: - R3 · 워터락 중에는 답할 수 없는 창을 띄우지 않는다

    /// [수정이 만든 결함] 액션 버튼 종료를 확인창 경유로 바꾸면서, 그 창이 **잠긴 채로** 떴다.
    /// 워터락은 탭을 통째로 막으므로 '계속하기'도 '종료'도 누를 수 없고, 무응답 자동 종료도
    /// 설계상 없다 — 불투명 전체화면(0.94)이 계기를 가린 채 무기한 남고, 치우는 가장 쉬운
    /// 방법이 세션을 끝내는 것(액션 버튼 재누름)이 된다.
    func testActionButtonNeverOpensAnUnanswerablePromptUnderWaterLock() throws {
        let src = compact(try source("DiveMainView.swift"))
        // 게이트까지 함께 고정한다 — `let armed = …`만 세면 `if osWaterLockActive` → `if false`
        // 뮤테이션에서 이 테스트가 살아남는다(선언은 그대로 남으므로).
        XCTAssertTrue(src.contains("if osWaterLockActive { let window = FreediveThresholds.endConfirmWindowSec let armed = freediveEndArmedAt.map { Date().timeIntervalSince($0) <= window } ?? false"),
                      "워터락 게이트가 '한 번 더 누르면 종료' 경로를 지키지 않는다 — 잠긴 채 확인창이 뜨는 경로로 돌아갔다")
        XCTAssertTrue(src.contains("showFreediveBanner(\"freedive.end_prompt.press_again\".localized, kind: .warn, ttlOverride: window)"),
                      "잠긴 동안 계기를 가리지 않는 배너 대신 다른 표면을 쓴다")
        XCTAssertFalse(src.contains("freediveEndPromptFromActionButton"),
                       """
                       액션 버튼 창을 재잠금 규칙에서 면제하던 플래그가 남아 있다 — 그 면제가 바로 \
                       '답할 수 없는 창'을 무기한 살려 두던 경로다.
                       """)
    }

    /// 정책 수준의 불변식: 확인창이 떠 있는데 잠겨 있는 조합은 하나도 남김없이 닫힌다.
    func testPolicyLeavesNoPromptStandingWhileLocked() {
        for surf in [false, true] {
            for was in [false, true] {
                let d = FreediveWaterLockPolicy.decide(.init(
                    sessionActive: true, engineSessionActive: true, atSurface: surf,
                    wasLocked: was, isLocked: true, promptShown: true))
                XCTAssertEqual(d, .dismissPrompt,
                               "surf=\(surf) was=\(was) — 잠긴 확인창이 남는다(다이버가 답할 수 없다)")
            }
        }
    }

    /// 새 문자열은 14개 로케일 전부에 있어야 한다 — 하나라도 빠지면 그 언어에서 키가 그대로 보인다.
    func testPressAgainStringExistsInEveryLocale() throws {
        let root = repoRoot().appendingPathComponent("watch Watch App")
        let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                       "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
        for loc in locales {
            let url = root.appendingPathComponent("\(loc).lproj/Localizable.strings")
            let s = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(s.contains("\"freedive.end_prompt.press_again\""),
                          "\(loc)에 freedive.end_prompt.press_again이 없다 — 그 언어에서 키가 그대로 표시된다")
        }
    }

    // MARK: - R4 · SENSOR DELAY 축 (결과 모델)

    /// 소스의 상수를 그대로 읽는다 — 상수가 바뀌면 모델도 따라간다.
    private func constant(_ name: String, in file: String = "DiveSensorManager.swift") throws -> Double {
        let src = try source(file)
        guard let r = src.range(of: "\(name): TimeInterval = ") else {
            XCTFail("\(name) 상수를 찾지 못했다"); return .nan
        }
        return Double(src[r.upperBound...].prefix { "0123456789.".contains($0) }) ?? .nan
    }

    /// 백데이팅 규칙 세 가지.
    private enum Mapping {
        /// 항상 수신 시각 — 지연을 알리는 표면이 사라진다(2라운드가 막은 형태).
        case receiptOnly
        /// 2라운드가 랜딩한 형태: 나이 > live면 **측정 시각** 그대로. 이것이 이 회귀의 원인이다.
        case shippedEndDate
        /// 지금: 나이 > live면 '넘은 만큼'만 되감는다(측정 시각 + live).
        case excessOnly
        func backdate(lag: Double, live: Double) -> Double {
            switch self {
            case .receiptOnly:    return 0
            case .shippedEndDate: return lag <= live ? 0 : lag
            case .excessOnly:     return lag <= live ? 0 : lag - live
            }
        }
    }

    private struct DelayRun { var fires: Int; var maxClockAge: Double }

    /// 통합 신선도 시계(`timeSinceLastSensorUpdate`)를 옮긴 모델.
    ///   배달 j: 시각 j·n, 측정 나이 lag. 20 s 하드 캡 안이면 수락 → 시계 = 배달 시각 − backdate.
    ///   isStale = 시계 나이 > staleSec. AlarmEngine이 sustain 3 s를 요구하므로,
    ///   **연속 3 s 이상 참이 된 에피소드**만 실제 SENSOR DELAY 발화로 센다.
    private func delayRun(cadence n: Double, lag: Double, mapping: Mapping,
                          duration: Double = 600) throws -> DelayRun {
        let live = try constant("hkLiveSampleMaxAge")
        let staleSec = DepthAvailabilityPolicy.staleAfter, sustain = 3.0   // 출시 임계(DiveSensorManager.isStale)
        let b = mapping.backdate(lag: lag, live: live)
        var t = 0.0, j = 0.0, next = 0.0
        var lastUpdate = -1e9, staleSince: Double? = nil
        var fires = 0, counted = false, maxAge = 0.0
        while t < duration {
            while next <= t + 1e-9 {
                if lag <= 20 { lastUpdate = next - b }
                j += 1; next = j * n
            }
            let age = t - lastUpdate
            if age < 1e8 { maxAge = max(maxAge, age) }
            if age > staleSec {
                if staleSince == nil { staleSince = t; counted = false }
                if !counted, t - staleSince! >= sustain { fires += 1; counted = true }
            } else {
                staleSince = nil; counted = false
            }
            t = ((t + 0.1) * 10).rounded() / 10
        }
        return DelayRun(fires: fires, maxClockAge: maxAge)
    }

    /// 배달이 몇 초 늦는 구간(지연 4~8 s 가정 — 실기기에서 잰 값이 아니다)에서는 SENSOR DELAY가 한 번도 울리면 안 된다.
    /// caution은 출시 레이아웃 어디에도 시각 표시가 없으므로, 여기서 울리는 것은
    /// 다이버에게 **원인 없는 진동**일 뿐이다.
    func testNormalBatchDeliveryDoesNotFireSensorDelay() throws {
        for (n, lag) in [(5.0, 4.0), (5.0, 5.0), (5.0, 6.0), (5.0, 7.0), (5.0, 8.0),
                         (6.0, 4.0), (6.0, 5.0), (6.0, 6.0), (6.0, 7.0)] {
            let r = try delayRun(cadence: n, lag: lag, mapping: .excessOnly)
            XCTAssertEqual(r.fires, 0,
                           "배달 \(n) s·지연 \(lag) s에서 SENSOR DELAY가 \(r.fires)회 — 정상 운용에 원인 없는 햅틱")
        }
    }

    /// 회귀 형태가 실제로 울렸다는 것을 수치로 남긴다 — 이 단언이 없으면 위 테스트가 무엇을
    /// 막고 있는지 알 수 없다(그냥 통과하는 테스트가 된다).
    func testTheShippedMappingDidFireAcrossTheObservedLagBand() throws {
        for (n, lag) in [(5.0, 6.0), (5.0, 7.0), (5.0, 9.0), (6.0, 7.0)] {
            let r = try delayRun(cadence: n, lag: lag, mapping: .shippedEndDate)
            XCTAssertGreaterThan(r.fires, 0,
                                 "배달 \(n) s·지연 \(lag) s에서 랜딩된 형태가 울리지 않는다 — 회귀 서술을 다시 검토하라")
        }
    }

    /// **상해 방향 핵심**: 정상 배달대에서 통합 시계가 15 s를 넘으면 SENSOR LOST(critical)와
    /// ALL_SOURCES_STALE까지 거짓으로 뜬다. 측정 시각을 그대로 쓰면 지연 9 s·배달 8 s에서
    /// 시계가 17 s가 되어 실제로 그 선을 넘는다 — 그래서 '넘은 만큼만' 되감는다.
    func testNormalBandNeverReachesTheSensorLostThreshold() throws {
        for n in [5.0, 6.0, 7.0, 8.0] {
            for lag in [4.0, 5.0, 6.0, 7.0, 8.0, 9.0] {
                let now = try delayRun(cadence: n, lag: lag, mapping: .excessOnly)
                XCTAssertLessThan(now.maxClockAge, 15.0,
                                  "배달 \(n) s·지연 \(lag) s에서 시계가 \(now.maxClockAge) s — 거짓 SENSOR LOST 구간이다")
            }
        }
        let shipped = try delayRun(cadence: 8, lag: 9, mapping: .shippedEndDate)
        XCTAssertGreaterThan(shipped.maxClockAge, 15.0,
                             "측정 시각 그대로 쓰던 형태가 15 s를 넘지 않는다 — 이 계약의 전제를 다시 확인하라")
    }

    /// 반대 방향(누락 경고 금지): 진짜로 묵은 측정만 오면 여전히 정직하게 울려야 한다.
    /// 이 축을 없애면 15 s 묵은 값이 '라이브'로 표시되고, 상승 중 화면 수심이 실제보다 깊어
    /// 천장 위반 경고가 조용히 안 나간다.
    func testGenuinelyOldMeasurementsStillWarn() throws {
        for (n, lag) in [(5.0, 12.0), (5.0, 14.0), (5.0, 18.0)] {
            let r = try delayRun(cadence: n, lag: lag, mapping: .excessOnly)
            XCTAssertGreaterThan(r.fires, 0,
                                 "측정이 \(lag) s 묵었는데 SENSOR DELAY가 없다 — 멈춘 수심이 라이브로 남는다")
        }
        let quiet = try delayRun(cadence: 5, lag: 14, mapping: .receiptOnly)
        XCTAssertEqual(quiet.fires, 0,
                       "'항상 수신 시각'이 14 s 묵은 측정에도 울린다 — 이 계약이 무엇을 막는지 다시 확인하라")
    }

    /// 진짜 끊김: 배달이 멈추면 시계는 그대로 흘러 SENSOR DELAY → SENSOR LOST로 간다.
    func testARealOutageStillEscalates() throws {
        let live = try constant("hkLiveSampleMaxAge")
        XCTAssertEqual(live, 5.0, accuracy: 0.001, "hkLiveSampleMaxAge가 바뀌었다 — 위 모델의 경계를 다시 계산하라")
        // 배달이 없으면 시계는 무한정 늙는다 → 반드시 발화한다.
        let r = try delayRun(cadence: 1_000_000, lag: 4, mapping: .excessOnly, duration: 120)
        XCTAssertGreaterThan(r.fires, 0, "HK가 끊겼는데 SENSOR DELAY가 없다 — 누락 경고(상해 방향)")
        XCTAssertGreaterThan(r.maxClockAge, 15.0, "끊김이 SENSOR LOST 선까지 가지 않는다")
    }
}
