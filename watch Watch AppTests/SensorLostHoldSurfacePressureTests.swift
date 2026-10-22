//
//  SensorLostHoldSurfacePressureTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 4라운드) — 센서 상실 hold의 N₂ 보상은 **이 다이브의 수면 기압**을 써야 한다.
//
//  [결함] finalizeSensorLostHold가 `let holdPAtm = diveSurfacePressureBar`로 뷰모델 값을 그대로 읽었다.
//  hold는 정의상 수중 재부팅 복구 타임아웃에서만 들어오고(DiveSessionController.checkRecoveryTimeout),
//  그 경로는 performDiveStartInitialization도 onDiveResume(영속값 복원)도 거치지 않는다 —
//  즉 그 값은 이 다이브의 고도 보정값이 아니라 DiveViewModel 초기화값 1.0이다(예외 없이 항상).
//  DecoEngine의 의무 판정은 `max_i pAllow_i > pAtm + 0.01`이므로, 해발 2,000 m(0.79 bar)에서
//  실제로 감압 의무인 조직 상태가 무감압으로 판정된다 → decoWasRequiredThisDive 래치가 서지 않고
//  비행금지가 24 h 대신 12 h로 청구된다. 둘 다 비보수(부상) 방향이다.
//

import XCTest
@testable import watch_Watch_App

final class SensorLostHoldSurfacePressureTests: XCTestCase {

    // MARK: - 소스 헬퍼
    // ⚠️ #filePath는 여기(private 헬퍼)에만 둔다 — 테스트 메서드에 기본값 인자를 두면
    //    XCTest가 조용히 건너뛴다(CLAUDE.md, 2.0.1 감사에서 실제로 두 건 발생).

    private func diveMainViewSource(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// finalizeSensorLostHold의 본문 — SensorLostHoldTissueTests와 같은 경계를 쓴다.
    private func holdFinalizeBody() throws -> String {
        let src = try diveMainViewSource()
        guard let a = src.range(of: "private func finalizeSensorLostHold() {"),
              let e = src.range(of: "\n    /// confirmEndDive", range: a.upperBound..<src.endIndex) else {
            XCTFail("finalizeSensorLostHold를 찾지 못했다 — 구조가 바뀌었다면 이 계약을 옮겨라")
            return ""
        }
        return compact(String(src[a.lowerBound..<e.lowerBound]))
    }

    // MARK: - W1 배선 (수정 전 실패)

    func testHoldFinalizeDoesNotReadTheViewModelPressureDirectly() throws {
        let body = try holdFinalizeBody()
        XCTAssertFalse(body.contains("let holdPAtm = diveSurfacePressureBar"),
                       """
                       hold 보상이 뷰모델의 수면 기압을 그대로 읽는다. 이 경로는 다이브 시작도 재개도 \
                       거치지 않으므로 그 값은 항상 초기화값 1.0이다 — 고도에서 감압 의무를 놓치고 \
                       비행금지를 12 h로 과소 청구한다(비보수).
                       """)
        XCTAssertTrue(body.contains("SensorLostHoldSurfacePressure.resolve("),
                      "hold 보상이 순수 판정을 거치지 않는다")
        XCTAssertTrue(body.contains("current: diveSurfacePressureBar"),
                      "현재 값을 상한으로 넘기지 않는다 — 넘기지 않으면 결과가 오늘보다 커질 수 있다")
        XCTAssertTrue(body.contains("DiveSessionStore.Key.surfacePressureBar.rawValue"),
                      "영속된 이 다이브의 수면 기압을 읽지 않는다(키는 단일 소스에서 와야 한다)")
        XCTAssertTrue(body.contains("pAtm: holdPAtm"), "계산한 pAtm을 엔진에 넘기지 않는다")
    }

    /// 읽는 키와 쓰는 키가 갈리면 이 수정은 조용히 무효가 된다(CLAUDE.md의 tissuesPN2 / NoFly* 버그류).
    func testPersistedKeyMatchesTheDiveStartWriter() throws {
        XCTAssertEqual(DiveSessionStore.Key.surfacePressureBar.rawValue, "diveSession.surfacePressureBar")
        let src = try diveMainViewSource()
        XCTAssertTrue(src.contains(
            "UserDefaults.standard.set(diveSurfacePressureBar, forKey: \"diveSession.surfacePressureBar\")"),
            "다이브 시작이 이 키에 쓰지 않는다 — hold가 읽을 값이 없다")
    }

    // MARK: - P 순수 판정

    func testAltitudeValueIsRecoveredWhenTheViewModelNeverGotIt() {
        // 복구 경로의 실제 상태: 뷰모델은 초기화값 1.0, 영속값은 이 다이브가 실제로 돈 0.79.
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 0.79),
                       0.79, accuracy: 1e-12,
                       "영속된 고도 보정값을 되찾지 못한다 — 결함 그대로다")
    }

    func testNeverRaisesThePressureAboveWhatTheDiveAlreadyUses() {
        // 재개가 이미 복원한 경우(두 값 같음) — 무변화.
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 0.79, persistedBar: 0.79),
                       0.79, accuracy: 1e-12)
        // 영속값이 더 높아도 올리지 않는다 — 올리면 천장이 얕아진다(비보수).
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 0.79, persistedBar: 1.0),
                       0.79, accuracy: 1e-12,
                       "영속값이 현재보다 높은데 그걸 채택했다 — pAtm을 올리는 방향은 금지다")
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 0.82, persistedBar: 0.90),
                       0.82, accuracy: 1e-12)
    }

    func testMissingOrOutOfRangePersistedValueChangesNothing() {
        // 미기록(0) — 기존 동작(1.0) 그대로. 회귀 0.
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 0.0),
                       1.0, accuracy: 1e-12)
        // sanity 밖(손상된 defaults) — 쓰기 지점과 같은 윈도우로 거른다. 걸러내지 않으면
        //   하지도 않은 감압 의무를 지어내고 화면 천장이 폭주한다.
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 0.0001),
                       1.0, accuracy: 1e-12,
                       "sanity 윈도우 밖 값을 그대로 채택했다")
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 0.5),
                       1.0, accuracy: 1e-12)
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 1.2),
                       1.0, accuracy: 1e-12)
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: .nan),
                       1.0, accuracy: 1e-12)
        // 윈도우 안이지만 1.0 초과(고기압) — 클램프 ≤ 1.0(다이브 시작과 같은 규약).
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.0, persistedBar: 1.05),
                       1.0, accuracy: 1e-12)
        // 현재 값이 손상된 경우에도 해수면으로 떨어진다(1.0 초과 금지).
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: 1.3, persistedBar: 0.0),
                       1.0, accuracy: 1e-12)
        XCTAssertEqual(SensorLostHoldSurfacePressure.resolve(current: .nan, persistedBar: 0.0),
                       1.0, accuracy: 1e-12)
    }

    /// 격자 전수 — 결과는 언제나 `min(current, 1.0)` 이하다. max/치환 형태의 편집을 전부 잡는다.
    func testResultNeverExceedsTheCurrentValueOverAGrid() {
        let currents: [Double] = [0.62, 0.70, 0.79, 0.88, 0.95, 1.0]
        let persisted: [Double] = [0.0, 0.0001, 0.5, 0.6, 0.64, 0.79, 0.90, 1.0, 1.1, 1.2]
        for c in currents {
            for p in persisted {
                let r = SensorLostHoldSurfacePressure.resolve(current: c, persistedBar: p)
                XCTAssertLessThanOrEqual(r, min(c, 1.0) + 1e-12,
                                         "current=\(c) persisted=\(p) → \(r): pAtm이 올라갔다(비보수 방향)")
                XCTAssertGreaterThan(r, 0.0, "current=\(c) persisted=\(p) → \(r): 0 이하 pAtm은 모델을 깬다")
            }
        }
    }

    // MARK: - 방향 증명 (엔진 수준)

    /// 왜 이것이 안전 문제인가 — 같은 조직 부하가 해수면 기준으로는 '무감압', 고도 기준으로는 '감압 의무'다.
    ///   (이 테스트는 수정 전후 모두 통과한다. 결함이 표시 문제가 아니라는 전제를 고정하는 용도다.)
    func testAltitudePAtmIsTheDifferenceBetweenDecoAndNoDeco() async {
        let engine = DecoEngine()
        let surface = Array(repeating: (1.0 - 0.0627) * 0.79, count: 16)
        var foundFlip = false
        for minutes in 1...30 {
            let sea = await engine.compensateGap(depthMeters: 30.0, missedSeconds: minutes * 60,
                                                 tissuesPN2: surface, maxDepth: 30.0,
                                                 gfLow: 0.30, gfHigh: 0.85,
                                                 fN2: 0.79, pAtm: 1.0, gfAnchorDepthM: 0)
            let alt = await engine.compensateGap(depthMeters: 30.0, missedSeconds: minutes * 60,
                                                 tissuesPN2: surface, maxDepth: 30.0,
                                                 gfLow: 0.30, gfHigh: 0.85,
                                                 fN2: 0.79, pAtm: 0.79, gfAnchorDepthM: 0)
            if sea.decoRequired {
                XCTAssertTrue(alt.decoRequired,
                              "\(minutes)분: 해수면은 의무인데 고도가 아니다 — pAtm 방향이 뒤집혔다")
            }
            if alt.decoRequired && !sea.decoRequired { foundFlip = true }
        }
        XCTAssertTrue(foundFlip,
                      """
                      30 m 어느 구간에서도 pAtm 1.0과 0.79의 의무 판정이 갈리지 않았다 — 이 수정의 전제 \
                      (hold 보상이 1.0을 쓰면 감압 의무를 놓친다)가 더 이상 성립하지 않는다. 모델이 \
                      바뀌었다면 이 계약을 다시 세워라.
                      """)
    }
}
