//
//  DepthFreshnessClockOnDiveStartTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09) 실기기 현장 버그 회귀 고정 —
//  "배 위/육상에서 다이빙을 시작하면 입수 전에 '수심 센서 없음'이 뜨고 8초 뒤 자동 종료된다".
//
//  재현 경로(오너 실기기 Apple Watch Ultra, 사진 확인):
//    1. 앱 실행 → DiveSensorManager.init이 lastDepthUpdateMonotonic을 '지금'으로 찍는다.
//    2. 물 밖이라 CMWaterSubmersionManager가 깊이를 주지 않는다 — updateDepthFromSubmersion의
//       `guard let depthMeters` 조기반환 때문에 recordAcceptedDepthSample이 한 번도 안 불린다.
//       → timeSinceLastSensorUpdate가 앱 실행 시점부터 단조 증가한다.
//    3. 액션 버튼 1회(Ready, 워터락 ON) → 안내를 읽고 2회(다이빙 시작). 이 사이에 15초는 쉽게 넘는다.
//       handleActionButtonPress의 isReadyMode 분기에는 수심 조건이 없다 — 육상에서도 시작된다.
//    4. performDiveStartInitialization → setDiveActive(true)가 `guard isDiveActive`를 열어준다.
//    5. 그런데 setDiveActive(true)는 신선도 시계를 리셋하지 않았다 → refreshDepthAvailability가
//       **첫 틱에** timeSinceLastSensorUpdate > 15로 .unavailable(.allSourcesStale)를 찍고,
//       transientDepthUnavailableView("수심 센서 없음 / LAST 0m")가 즉시 떴다.
//    6. 8초 뒤 DiveStateEngine의 입수 전 surface hard override가 .postDive로 보내 다이빙이 자동 종료됐다.
//
//  물속에서는 입수 즉시 CM 깊이가 들어와 .available로 복귀하므로 스스로 낫는다. 문제는 **모든 다이빙의
//  시작 순간**이 거짓 경보로 시작된다는 것 — 다이버가 같은 화면을 무시하게 만드는 방향이다.
//
//  DiveSensorManager는 @MainActor + CoreMotion/HealthKit 의존이라 단위 테스트에서 인스턴스화하지
//  않는다(SensorReadinessContractTests와 같은 이유). 그래서 (a) 판정 규칙을 순수 함수로 고정하고
//  (b) 소스에 수정이 남아 있는지 계약으로 고정한다.
//

import XCTest

final class DepthFreshnessClockOnDiveStartTests: XCTestCase {

    // MARK: - 판정 규칙(순수)

    /// refreshDepthAvailability의 stale 분기와 1:1.
    /// 반환값 true = .unavailable(.allSourcesStale)로 떨어진다.
    private func fallsToAllSourcesStale(isDiveActive: Bool,
                                        secondsSinceLastDepthSample: TimeInterval) -> Bool {
        guard isDiveActive else { return false }   // guard isDiveActive else { return }
        return secondsSinceLastDepthSample > 15.0
    }

    /// 다이브 시작 시각을 0으로 두고, '앱 실행 후 입수 전 대기시간'이 idleBeforeStart일 때
    /// 다이브 시작 tSinceStart초 시점의 신선도 경과.
    ///   - 수정 후: 시작 시점에 시계를 찍으므로 경과 = tSinceStart
    ///   - 수정 전: 대기시간을 물려받으므로 경과 = idleBeforeStart + tSinceStart
    private func elapsed(clockStampedOnStart: Bool,
                         idleBeforeStart: TimeInterval,
                         tSinceStart: TimeInterval) -> TimeInterval {
        clockStampedOnStart ? tSinceStart : idleBeforeStart + tSinceStart
    }

    // MARK: - 결함 자체

    /// 오너가 실제로 겪은 값: 앱을 켜고 40초쯤 뒤 액션 버튼으로 시작.
    /// 수정 전에는 시작 직후(0초)에 이미 stale이라 입수 전에 경고가 떴다.
    func testPreFixWarnsBeforeEntry_postFixDoesNot() {
        let idle: TimeInterval = 40

        let before = fallsToAllSourcesStale(
            isDiveActive: true,
            secondsSinceLastDepthSample: elapsed(clockStampedOnStart: false,
                                                 idleBeforeStart: idle, tSinceStart: 0))
        XCTAssertTrue(before, "회귀 재현 전제: 수정 전에는 다이브 시작 즉시 stale로 떨어졌다")

        let after = fallsToAllSourcesStale(
            isDiveActive: true,
            secondsSinceLastDepthSample: elapsed(clockStampedOnStart: true,
                                                 idleBeforeStart: idle, tSinceStart: 0))
        XCTAssertFalse(after, "다이브 시작 직후에 '수심 센서 없음'이 뜨면 안 된다")
    }

    /// 입수 전 자동 종료(DiveThresholds.preEntryAbortSec)보다 먼저 뜨는지가 오너 증상의 핵심이었다.
    /// 신고 당시엔 그 창이 8초였고 v2.0에서 180초가 됐다 — 시작 직후 구간은 어느 쪽이든 조용해야 한다.
    /// (15초를 넘는 구간은 CM의 .notSubmerged 수신이 시계를 살려 두는 쪽이 담당한다 —
    ///  PreEntryAbortWindowTests 참조.)
    func testQuietThroughTheStartOfThePreEntryWindow() {
        for t in stride(from: 0.0, through: 15.0, by: 0.5) {
            XCTAssertFalse(
                fallsToAllSourcesStale(isDiveActive: true,
                                       secondsSinceLastDepthSample: elapsed(clockStampedOnStart: true,
                                                                           idleBeforeStart: 600,
                                                                           tSinceStart: t)),
                "입수 전 8초 창(t=\(t)s)에서는 대기시간이 아무리 길었어도 경고가 뜨면 안 된다")
        }
    }

    /// 경고를 없앤 것이 아니다 — 진짜로 샘플이 안 오면 시작 15초 뒤에 똑같이 뜬다.
    func testAlarmStillFiresFifteenSecondsAfterStart() {
        XCTAssertFalse(fallsToAllSourcesStale(isDiveActive: true,
                                              secondsSinceLastDepthSample: 15.0),
                       "경계값: 15.0초는 아직 아니다(`> 15.0`)")
        XCTAssertTrue(fallsToAllSourcesStale(isDiveActive: true,
                                             secondsSinceLastDepthSample: 15.01),
                      "센서가 실제로 죽어 있으면 다이브 시작 15초 뒤에 반드시 경고가 떠야 한다")
    }

    /// 다이브가 아닐 때는 어느 쪽이든 조용하다(guard isDiveActive).
    func testNoWarningWhenNotDiving() {
        for idle in [0.0, 16.0, 3600.0] {
            XCTAssertFalse(fallsToAllSourcesStale(isDiveActive: false,
                                                  secondsSinceLastDepthSample: idle))
        }
    }

    // MARK: - 소스 계약

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("watch Watch App").appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("소스를 열 수 없다: \(url.path)")
            return ""
        }
        return text
    }

    /// setDiveActive 본문을 (활성화 분기, 비활성화 분기)로 쪼갠다.
    ///   분기가 없으면 빈 문자열을 돌려준다 — 그 자체가 결함이므로, 파싱 실패로 죽는 대신
    ///   호출측 단언이 제 메시지를 내도록 한다(수정 제거 뮤테이션에서 "분기를 찾지 못했다"라는
    ///   엉뚱한 실패가 났고, 그게 미래의 독자를 오도했다).
    private func setDiveActiveBranches(file: StaticString = #filePath)
        throws -> (active: String, inactive: String, whole: String) {
        let src = try source("DiveSensorManager.swift")
        guard let decl = src.range(of: "func setDiveActive(_ active: Bool) {") else {
            XCTFail("setDiveActive 선언을 찾지 못했다 — 이름이 바뀌었다면 이 계약을 옮겨라")
            return ("", "", "")
        }
        let tail = src[decl.upperBound...]
        guard let bodyEnd = tail.range(of: "\n    }") else {
            XCTFail("setDiveActive 본문 끝을 찾지 못했다")
            return ("", "", "")
        }
        let whole = String(tail[..<bodyEnd.lowerBound])

        // 주석 줄 제거 — 이 분기의 주석이 resetSensorState()를 '부르지 않는 이유'로 언급하므로,
        //   문자열 포함만 보면 자기 설명 주석 때문에 오탐이 난다(실제로 한 번 그렇게 실패했다).
        func stripComments(_ t: String) -> String {
            t.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
        }

        guard let activeStart = whole.range(of: "if active {") else {
            return ("", stripComments(whole), whole)   // 활성화 분기 자체가 없다
        }
        guard let elseStart = whole.range(of: "} else {", range: activeStart.upperBound..<whole.endIndex) else {
            return (stripComments(String(whole[activeStart.upperBound...])), "", whole)
        }
        return (stripComments(String(whole[activeStart.upperBound..<elseStart.lowerBound])),
                stripComments(String(whole[elseStart.upperBound...])),
                whole)
    }

    /// 다이브 시작이 신선도 시계를 찍는지. 이 한 줄이 빠지면 결함이 그대로 돌아온다.
    func testSetDiveActiveStampsFreshnessClockOnActivation() throws {
        let b = try setDiveActiveBranches()
        XCTAssertTrue(b.active.contains("lastDepthUpdateMonotonic = ProcessInfo.processInfo.systemUptime"),
                      """
                      setDiveActive의 활성화 경로가 lastDepthUpdateMonotonic을 찍지 않는다. \
                      이러면 다이브 시작이 '앱 실행 후 입수 전 대기 시간'을 신선도로 물려받아, \
                      refreshDepthAvailability가 첫 틱에 ALL_SOURCES_STALE로 떨어지고 \
                      입수 전에 '수심 센서 없음'이 뜬다(실기기에서 확인된 결함).
                      """)
        XCTAssertTrue(b.active.contains("lastDepthUpdateTime = Date()"),
                      "monotonic과 wall-clock을 함께 찍어야 한다 — 한쪽만 찍으면 두 시계가 어긋난다")
    }

    /// 활성화 경로가 resetSensorState() 전체를 부르면 안 된다.
    /// 그것은 hasReceivedDepthData를 지우는데, 수중 재부팅 복구가 setDiveActive(true)로 무장한다.
    func testActivationDoesNotCallFullResetSensorState() throws {
        let b = try setDiveActiveBranches()
        XCTAssertFalse(b.active.contains("resetSensorState()"),
                       """
                       활성화 경로가 resetSensorState()를 부른다. 그 함수는 hasReceivedDepthData와 \
                       EMA/필터 상태까지 지우는데, DiveSessionController.restoreFromPersistence의 \
                       수중 재부팅 복구가 setDiveActive(true)로 무장하므로 복구 판정이 망가진다. \
                       시작 경로에서는 신선도 시계만 만져야 한다.
                       """)
    }

    /// 종료 경로의 전체 리셋은 그대로 남아 있어야 한다(기존 계약).
    func testDeactivationStillResetsSensorState() throws {
        let b = try setDiveActiveBranches()
        XCTAssertTrue(b.inactive.contains("resetSensorState()"),
                      "다이빙 종료 시의 전체 센서 리셋이 사라졌다 — 다음 다이브가 이전 상태를 물려받는다")
    }

}
