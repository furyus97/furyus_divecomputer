//
//  SensorLostHoldWindowTests.swift
//  watch Watch AppTests
//
//  v2.0.2 (오너 결정 2026-09-18, 감사 4라운드) — 센서 상실 hold의 N₂ 보상 구간 **끝점** 계약.
//
//    · 물 밖 증거(깊이 없는 .notSubmerged가 연 출수 onset)가 있으면 → **그 onset 시각**이 끝점이다.
//      35분짜리 hold의 출수도 실제 출수이므로 예산으로 자르지 않는다.
//    · 없고 CM이 잠김 상태를 **능동 보고**했다면 → 그 마지막 보고 시각까지. 얕은 수심 엔타이틀먼트라
//      30 m에서는 수심이 HK에서 오므로 'HK 사망 + CM 생존'이 hold의 정상적인 모습이다. 그 다이브를
//      15분에서 자르면 정상적인 긴 다이브의 로딩이 잘린다(비보수).
//    · CM 증거가 하나도 없으면(Motion & Fitness 거부·CM 미탑재·침묵) → hold 시작 + 15분.
//      묶지 않으면 갑판에 방치된 hold가 절대 상한(3 h)까지 추정 수심으로 적재돼, 하지도 않은 감압
//      의무 → surfacedWithDecoObligation 래치 → DECO VIOL → 24 h 비행금지를 만들어낸다.
//
//  watchOS 주의: @MainActor 객체를 할당하는 메서드는 async여야 한다
//  (main-actor-isolated-deinit 백디플로이 크래시).
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SensorLostHoldWindowTests: XCTestCase {

    /// 조직 스냅샷(tissuesPN2SavedAt) = 보상 구간의 시작점.
    private let anchor = Date(timeIntervalSince1970: 1_700_000_000)

    private func boundedEnd(_ holdEnd: Date,
                            start: Date?,
                            exit: Date? = nil,
                            submerged: Date? = nil) -> Date {
        SensorLostHoldWindow.boundedEnd(holdEnd: holdEnd,
                                        holdStartedAt: start,
                                        holdAnchor: anchor,
                                        exitOnsetAt: exit,
                                        lastSubmergedReportAt: submerged)
    }

    // MARK: - 증거 없음 → hold 시작 + 15분

    /// 크래시 3분 뒤 hold 진입, CM은 끝까지 침묵, 시계는 갑판에서 3시간 방치.
    func testNoEvidenceIsCappedAtHoldStartPlusFifteenMinutes() {
        let start = anchor.addingTimeInterval(180)
        let end = anchor.addingTimeInterval(3 * 3600)
        XCTAssertEqual(boundedEnd(end, start: start).timeIntervalSince(anchor), 180 + 900, accuracy: 0.001, """
            증거 없는 hold가 15분 예산으로 묶이지 않는다 — 갑판 시간이 통째로 추정 수심 로딩이 되어 \
            하지도 않은 감압 의무·DECO VIOL·24 h 비행금지를 만든다.
            """)
    }

    /// 예산은 구간을 **늘리지 않는다** — 4분짜리 hold는 4분이다.
    func testTheBudgetNeverStretchesAShortHold() {
        let start = anchor.addingTimeInterval(120)
        let end = start.addingTimeInterval(240)
        XCTAssertEqual(boundedEnd(end, start: start), end,
                       "예산이 짧은 구간을 늘렸다 — 하지 않은 로딩을 만든다")
    }

    /// hold 진입 시각이 없으면(진입이 시각을 남기지 않음) 기준이 조직 스냅샷으로 내려가 구간이
    /// **짧아진다** — 의무를 지어내지 않는 방향으로 실패해야 한다.
    func testAMissingHoldStartFallsBackToTheShorterAnchorBase() {
        let end = anchor.addingTimeInterval(3 * 3600)
        let withStart = boundedEnd(end, start: anchor.addingTimeInterval(180))
        let withoutStart = boundedEnd(end, start: nil)
        XCTAssertEqual(withoutStart.timeIntervalSince(anchor), 900, accuracy: 0.001,
                       "폴백 기준점이 조직 스냅샷이 아니다")
        XCTAssertLessThan(withoutStart, withStart,
                          "폴백이 구간을 늘린다 — 없는 증거로 더 많이 적재하는 방향이다")
    }

    // MARK: - 물 밖 증거 → 그 시각이 끝점이다 (값을 실제로 쓴다)

    /// **이 행이 'nil인지만 보고 holdEnd를 그대로 돌려주는' 구현을 죽인다.**
    /// onset은 hold 5분째, 래칫은 3시간째 — 두 값이 달라야 증거의 '값'이 쓰이는지 알 수 있다.
    func testTheExitOnsetTimeIsUsedAsTheEndNotJustAsAFlag() {
        let start = anchor.addingTimeInterval(60)
        let exit = start.addingTimeInterval(300)
        let end = start.addingTimeInterval(3 * 3600)
        XCTAssertEqual(boundedEnd(end, start: start, exit: exit), exit, """
            출수 증거가 '있다/없다'로만 쓰이고 그 **시각**이 끝점이 되지 않는다 — 출수 5분 뒤부터 \
            3시간 동안 갑판에 놓인 시계가 30 m 로딩을 계속 받는다(하지 않은 감압 의무).
            """)
    }

    /// 35분짜리 hold의 출수도 실제 출수다 — 15분 예산으로 자르지 않는다.
    func testEvidenceBeyondTheBudgetIsNotTruncated() {
        let start = anchor.addingTimeInterval(60)
        let exit = start.addingTimeInterval(35 * 60)
        let end = start.addingTimeInterval(36 * 60)
        XCTAssertEqual(boundedEnd(end, start: start, exit: exit), exit, """
            물 밖 증거가 있는데도 15분으로 잘렸다 — 실제 수중 35분 중 20분의 N₂ 로딩이 사라진다 \
            (다음 다이브 NDL 과대·비행금지 과소 = 비보수).
            """)
    }

    /// onset이 열려 있다는 것은 그 뒤로 물 접촉 신호가 없었다는 뜻이다(물 접촉이 onset을 닫는다).
    /// 그래도 우선순위를 명시로 고정한다 — 출수 증거가 잠김 보고를 이긴다.
    func testTheExitOnsetOutranksASubmergedReport() {
        let start = anchor.addingTimeInterval(60)
        let exit = start.addingTimeInterval(300)
        let submerged = start.addingTimeInterval(600)
        let end = start.addingTimeInterval(3 * 3600)
        XCTAssertEqual(boundedEnd(end, start: start, exit: exit, submerged: submerged), exit,
                       "출수 증거가 잠김 보고에 밀린다 — 물 밖에 있는 시계가 계속 적재된다")
    }

    /// hold 진입 **이전**에 열려 그대로 남은 onset(진입 게이트는 5 s 신선도를 요구하므로 가능하다).
    /// 끝점이 시작점보다 앞서면 호출부의 max(..., 0)이 0초로 잘라 148과 같은 '적재 없음'이 된다 —
    /// 그 경계를 명시로 남긴다(로딩을 **만들어내지는** 않는다는 뜻이기도 하다).
    func testAnOnsetOlderThanTheAnchorCollapsesTheWindowInsteadOfInventingOne() {
        let start = anchor.addingTimeInterval(180)
        let exit = anchor.addingTimeInterval(-60)
        let end = start.addingTimeInterval(1800)
        XCTAssertLessThan(boundedEnd(end, start: start, exit: exit), anchor,
                          "구간이 시작점 이전으로 접히지 않는다 — 호출부의 0초 클램프 전제가 깨졌다")
    }

    // MARK: - 잠김 능동 보고 → 예산을 연장한다

    /// CM이 멀쩡한 40 m/25 min 다이브가 15분에서 잘리면 안 된다.
    func testALiveSubmergedReportExtendsTheWindowBeyondTheBudget() {
        let start = anchor.addingTimeInterval(60)
        let submerged = start.addingTimeInterval(35 * 60)
        let end = start.addingTimeInterval(36 * 60)
        XCTAssertEqual(boundedEnd(end, start: start, submerged: submerged), submerged, """
            CM이 잠김을 계속 보고하는데도 15분 예산에서 잘렸다 — 실제 수중 시간의 N₂ 로딩이 사라진다 \
            (다음 다이브 NDL 과대 = 비보수).
            """)
    }

    /// 낡은 잠김 보고는 예산을 줄이지 못한다 — 둘 중 늦은 쪽이다.
    func testAStaleSubmergedReportDoesNotShortenTheBudget() {
        let start = anchor.addingTimeInterval(60)
        let submerged = start.addingTimeInterval(120)
        let end = start.addingTimeInterval(3 * 3600)
        XCTAssertEqual(boundedEnd(end, start: start, submerged: submerged).timeIntervalSince(anchor),
                       60 + 900, accuracy: 0.001,
                       "낡은 잠김 보고가 15분 예산보다 우선했다 — 구간이 근거 없이 짧아진다")
    }

    /// 어떤 증거도 래칫(=지금)을 넘기지 못한다 — 시계 역행·미래 시각 방어.
    func testNothingEverExceedsTheRatchet() {
        let start = anchor.addingTimeInterval(60)
        let end = start.addingTimeInterval(600)
        let future = start.addingTimeInterval(9 * 3600)
        XCTAssertEqual(boundedEnd(end, start: start, submerged: future), end,
                       "미래 시각의 잠김 보고가 끝점을 지금 너머로 밀었다 — 아직 오지 않은 시간을 적재한다")
        XCTAssertEqual(boundedEnd(end, start: start, exit: future), end,
                       "미래 시각의 출수 증거가 끝점을 지금 너머로 밀었다")
    }

    // MARK: - 상수: 두 상한은 다른 축이다

    func testTheNoEvidenceBudgetIsFifteenMinutesAndIsNotTheAbsoluteCap() {
        XCTAssertEqual(DiveThresholds.sensorLostHoldNoEvidenceMaxSec, 900,
                       "증거 없는 hold의 보상 예산이 15분이 아니다(오너 결정 2026-09-18)")
        XCTAssertLessThan(DiveThresholds.sensorLostHoldNoEvidenceMaxSec,
                          DiveThresholds.sensorLostHoldMaxCompensationSec, """
                          증거 없음 예산이 절대 상한 이상이면 예산이 없는 것과 같다. 두 값은 다른 축이다 — \
                          절대 상한은 '증거가 있어도 이 이상은 적재하지 않는다'(그래서 3600 s 이상이어야 \
                          정상적인 긴 다이브가 잘리지 않는다), 예산은 'CM이 아무 말도 하지 않을 때 어디까지 \
                          믿어 줄 것인가'다. CM이 잠김을 보고하는 동안에는 예산이 상한으로 쓰이지 않는다.
                          """)
    }

    // MARK: - 배선: hold 진입이 기준점을 남긴다

    /// sensorLostHoldStartedAt이 nil이면 예산 기준이 조직 스냅샷으로 내려가 구간이 짧아진다.
    /// 진입이 반드시 찍는다는 것을 실제 컨트롤러로 확인한다.
    func testHoldEntryStampsTheStartTime() async {
        let d = UserDefaults.standard
        d.set("diving", forKey: "diveSession.state")
        d.set(true, forKey: "diveSession.waterLockActive")
        d.set(Date().timeIntervalSince1970 - 60, forKey: "diveSession.startTime")
        d.set(30.0, forKey: "diveSession.lastDepth")
        defer {
            d.removeObject(forKey: "diveSession.state")
            d.removeObject(forKey: "diveSession.waterLockActive")
            d.removeObject(forKey: "diveSession.startTime")
            d.removeObject(forKey: "diveSession.lastDepth")
        }

        let controller = DiveSessionController()
        controller.restoreFromPersistence()
        XCTAssertTrue(controller.pendingUnderwaterRecovery, "전제: 복구가 무장돼야 한다")
        XCTAssertNil(controller.sensorLostHoldStartedAt, "hold 전에는 진입 시각이 없어야 한다")

        let before = Date()
        controller._testForceRecoveryElapsed()
        controller.checkRecoveryTimeout()

        XCTAssertTrue(controller.sensorLostHoldActive, "전제: 30 m 마지막 수심이면 hold로 들어가야 한다")
        guard let stamped = controller.sensorLostHoldStartedAt else {
            return XCTFail("""
                hold 진입이 시각을 찍지 않는다 — 보상 예산의 기준이 조직 스냅샷으로 폴백해 \
                크래시~재실행 구간만큼 구간이 짧아진다(로딩 누락).
                """)
        }
        XCTAssertGreaterThanOrEqual(stamped, before, "진입 시각이 진입보다 이르다")
        XCTAssertLessThanOrEqual(stamped.timeIntervalSinceNow, 1.0, "진입 시각이 미래다")
    }
}
