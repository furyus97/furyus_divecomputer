//
//  PreEntryAbortWindowTests.swift
//  watch Watch AppTests
//
//  [이 파일이 고정하는 것]
//
//  v2.0 (2026-09) 오너 요청: "8초 안에 입수하지 않으면 자동 종료되는 걸 3분으로".
//    실제 순서는 '배 위에서 액션 버튼 → 버디 체크·신호 → 자이언트 스트라이드'라 8초는 빠듯했다.
//
//  v2.0.1 (2026-09 감사) 정정: 그때 tickDiving에 넣은 '입수 전 중단' 분기는 **한 번도 실행된 적이 없다.**
//    tickDiving은 phase == .diving일 때만 돌고, `.diving` 진입 경로는 performTransition 하나뿐이며
//    거기서 hasEverSubmerged가 항상 true가 된다(evaluateDiveEntry·forceEnterDiving[액션 버튼 수동
//    시작·Ready 자동 시작·디버그 점프]·restorePhase 전부). 그래서 `hasEverSubmerged ? 8초 : 180초`의
//    거짓 가지와 그 아래 전이는 도달 불가였다.
//    이 파일의 옛 판은 그 사실을 잡지 못했다 — [A] 테스트들이 **테스트 파일 안에 복사한 삼항**을 검사했고
//    (엔진을 한 번도 돌리지 않았다), 소스 계약 테스트는 도달 불가한 삼항의 '문자열이 있는지'만 봤다.
//    전부 녹색이었지만 아무것도 증명하지 않았다.
//
//  그래서 분기를 삭제하고 이 파일을 **엔진을 실제로 돌리는 테스트**로 다시 썼다. 현재 계약:
//
//   1. 갑판 수동 시작(depth 0 m)은 6초 뒤 §1로 .surfacing이 되고, 거기서 surfaceAutoEndSec(300초)까지
//      종료되지 않는다 → 오너 요구치(180초)를 실제로 만족한다. 영원히 고착되지도 않는다(305틱에 종료).
//   2. hasEverSubmerged는 '입수 증명'이 아니라 **수면/고착 안전망의 무장 스위치**다. 수동 시작에서
//      false로 두면 §1(수면 확정)·§4(STUCK-SHALLOW 강제 종료)·워터락 해제 안전 판정이 함께 꺼져,
//      수심이 0.6~1.2 m에 고착된 다이브에 자동 종료가 하나도 남지 않는다(v4.0 실해양 필드 버그
//      '출수 후 2.4 m 고착 → 영원히 .diving'을 밴드만 옮겨 재현).
//      v2.1 (2026-09-25, 오너 실기기 보고): ScubaSurfaceEndPolicy는 이제 입수 이력이 없는 다이브의 **워터락 해제**를
//      종료로 받는다 — 단 CM이 지금 깊이 없는 .notSubmerged를 능동 보고하고 이번 다이브에 DidBegin이 없었을 때만
//      (ScubaSurfaceExitEvidence.isPreEntryDry). 사용자의 명시적 해제이지 자동 종료가 아니므로 위의 3분 유예와
//      충돌하지 않고, (B) 물 밖 2분은 여전히 입수 이력이 있는 다이브에만 발화한다.
//   3. 센서 유실 자동 종료에는 입수 이력 게이트가 없고, 있어서도 안 된다. CM이 침묵하는 구성
//      (동작·피트니스 권한 거부 등)에서 갑판 다이브가 ~30초에 .sensorLoss로 끝나는 것은 **알려진
//      한계**이며 오너 결정 대상이다 — 살아 있는 안전망을 끄는 방식으로 고치지 않는다.
//   4. 입수 전 `.notSubmerged` 신선도 유지(거짓 '수심 센서 없음' 방지) 계약은 그대로 유지한다([B]).
//
//  watchOS 주의: @MainActor 엔진을 생성하는 테스트 메서드는 async여야 한다(메인액터 격리 deinit
//  백디플로이 크래시). 테스트 메서드는 인자를 받지 않는다 — 인자가 있으면 XCTest가 아예 실행하지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class PreEntryAbortWindowTests: XCTestCase {

    // MARK: - [A] 임계값 — 리터럴로 고정(상수에서 파생한 단언은 상수를 낮춰도 통과한다)

    func testPreEntryGraceRequirementIsThreeMinutes() {
        XCTAssertEqual(DiveThresholds.preEntryAbortSec, 180,
                       "오너 결정: 입수 전 유예는 3분이다(요구치)")
    }

    func testSurfaceConfirmOverrideStaysEightSeconds() {
        XCTAssertEqual(DiveThresholds.emergencySurfaceSec, 8,
                       """
                       emergencySurfaceSec가 8이 아니다. 이 상수는 diving → surfacing(다이빙 **끝**의 \
                       수면 확정)에 쓰인다. 입수 전 유예를 늘리려고 이 값을 건드리면 모든 다이빙의 종료 \
                       감지가 함께 늦어진다.
                       """)
    }

    func testTwoThresholdsAreNotTheSameValue() {
        XCTAssertNotEqual(DiveThresholds.emergencySurfaceSec, DiveThresholds.preEntryAbortSec,
                          "두 값이 합쳐졌다 — 하나는 요구치(3분), 하나는 수면 확정(8초)이다")
    }

    /// 요구치를 실제로 주는 것은 surfacing의 자동 종료 창이다. 이 관계가 깨지면 갑판 유예가 줄어든다.
    func testDeliveredGraceCoversTheRequirement() {
        XCTAssertEqual(DiveThresholds.surfaceAutoEndSec, 300,
                       "갑판 유예를 실제로 제공하는 창이 바뀌었다")
        XCTAssertGreaterThanOrEqual(DiveThresholds.surfaceAutoEndSec, 180,
                                    """
                                    수면 자동 종료가 오너 요구치(180초)보다 짧아졌다 — 갑판에서 버디 체크를 \
                                    하는 동안 다이브가 조용히 끝난다.
                                    """)
    }

    // MARK: - 엔진 구동 헬퍼

    private func input(depth: Double,
                       velocity: Double = 0.0,
                       sensorLost: Bool = false,
                       evidence: WaterContactEvidence = .unknown) -> StateEngineInput {
        StateEngineInput(depth: depth,
                         velocity: velocity,
                         decoRequired: false,
                         safetyStopActive: false,
                         isDebugMode: false,
                         isSensorUnavailable: sensorLost,
                         waterContactEvidence: evidence)
    }

    /// 갑판 수동 시작 재현 — DiveMainView.handleActionButtonPress와 같은 순서:
    /// 액션 버튼 1회차(armForDive) → 2회차(forceEnterDiving). 수심은 0 m다.
    private func makeDeckManualStartEngine() -> DiveStateEngine {
        let e = DiveStateEngine()
        e.armForDive()
        XCTAssertEqual(e.phase, .armed, "precondition: 1회차는 Ready(.armed)여야 한다")
        e.forceEnterDiving(reason: "Action Button manual start")
        XCTAssertEqual(e.phase, .diving, "precondition: 2회차는 .diving이어야 한다")
        return e
    }

    /// 자연 입수: depth > diveEntryDepth + 하강 속도 유지 → evaluateDiveEntry 경로.
    private func makeNaturallyEnteredEngine() -> DiveStateEngine {
        let e = DiveStateEngine()
        for _ in 0..<DiveThresholds.diveEntrySustainSec {
            _ = e.tick(input(depth: 5.0, velocity: 0.6))
        }
        XCTAssertEqual(e.phase, .diving, "precondition: 자연 입수가 .diving에 도달해야 한다")
        for _ in 0..<5 { _ = e.tick(input(depth: 15.0)) }
        return e
    }

    // MARK: - [A′] 엔진이 실제로 주는 갑판 유예

    /// 갑판에서 3분(요구치) 동안 다이브가 끝나지 않는다 — 엔진을 직접 돌려서 확인한다.
    func testManualDeckStartSurvivesTheRequiredThreeMinutes() async {
        let e = makeDeckManualStartEngine()
        for tick in 1...180 {
            let out = e.tick(input(depth: 0.0))
            if let t = out.transition, t.to == .postDive {
                XCTFail("""
                        갑판 대기 \(tick)초에 다이브가 종료됐다(사유 \(e.lastPostDiveReason.rawValue)). \
                        오너 요구치는 180초이고, 그 유예를 주는 주체는 .surfacing의 수면 자동 종료 창이다.
                        """)
                return
            }
        }
        XCTAssertEqual(e.phase, .surfacing,
                       "180초 뒤에도 .surfacing이어야 한다(유예를 제공하는 위상)")
    }

    /// 그러나 영원히 고착되지도 않는다 — 305틱에 정확히 종료된다.
    /// 계산: §1 수면 확정 6틱(surfaceConfirmSec) + surfacing 299틱 = surfacingSeconds 300(surfaceAutoEndSec).
    func testManualDeckStartEndsAtSurfaceAutoEnd() async {
        let e = makeDeckManualStartEngine()
        var endTick = 0
        for tick in 1...400 {
            let out = e.tick(input(depth: 0.0))
            if let t = out.transition, t.to == .postDive { endTick = tick; break }
        }
        XCTAssertEqual(endTick, 305,
                       """
                       갑판 다이브의 종료 시점이 \(endTick)틱으로 바뀌었다(기대 305 = 6 + 299). \
                       180초 요구치보다 짧아지면 안 되고, 0(영원히 종료 안 됨)이어도 안 된다 — \
                       워터락이 걸린 채 다이버가 다이브를 끝낼 수단이 없다.
                       """)
        XCTAssertEqual(e.lastPostDiveReason, .surfaceTimeout,
                       "갑판 종료 사유는 수면 자동 종료다")
    }

    /// 이 플래그가 왜 수동 시작에서도 true여야 하는가 — 안전망 무장 스위치이기 때문이다.
    func testEveryDivingEntryArmsTheSurfaceSafetyNets() async {
        let manual = makeDeckManualStartEngine()
        XCTAssertTrue(manual.hasEverSubmerged,
                      """
                      수동 시작이 hasEverSubmerged를 세우지 않는다. 이 플래그는 '입수 증명'이 아니라 \
                      §1(수면 확정)·§4(STUCK-SHALLOW 강제 종료)·워터락 해제 안전 판정의 무장 스위치다 — \
                      끄면 0.6~1.2 m 고착에서 자동 종료가 하나도 남지 않는다.
                      """)
        let natural = makeNaturallyEnteredEngine()
        XCTAssertTrue(natural.hasEverSubmerged, "자연 입수도 당연히 세운다")
    }

    /// 회귀 방지: 수동 시작 뒤 수심이 0.6~1.2 m 밴드에 고착돼도 강제 종료가 살아 있어야 한다.
    /// (§1·§2는 < 0.6 m를 요구하므로 이 밴드에서 유일한 자동 탈출구는 §4다.)
    func testShallowStuckAfterManualStartStillForceEnds() async {
        let e = makeDeckManualStartEngine()
        var endTick = 0
        for tick in 1...(DiveThresholds.stuckShallowTimeoutSec + 30) {
            let out = e.tick(input(depth: 0.8, evidence: .confirmedExited))
            if let t = out.transition, t.to == .postDive { endTick = tick; break }
        }
        XCTAssertEqual(endTick, 150,
                       """
                       0.8 m 고착에서 강제 종료가 \(endTick)틱에 발화했다(기대 150 = stuckShallowTimeoutSec). \
                       0이면 자동 종료가 사라진 것이다 — v4.0 실해양 필드 버그(필터 고착 → 영원히 .diving)의 \
                       재현이며, 워터락이 걸린 다이버에게 탈출구가 없다.
                       """)
        XCTAssertEqual(e.lastPostDiveReason, .stuckShallow,
                       "사고 분석용 사유가 정상 수면 종료와 구분돼야 한다")
    }

    /// 실제 다이브의 수면 확정(8초, velocity 무관)은 그대로여야 한다.
    func testSurfaceHardOverrideStillFiresAtEightSeconds() async {
        let e = makeNaturallyEnteredEngine()
        var surfacingTick = 0
        for tick in 1...20 {
            // |velocity| >= surfaceConfirmMaxVelocity(0.08) → §1 정상 수면 확정은 막히고 §2만 남는다.
            let out = e.tick(input(depth: 0.3, velocity: -0.5))
            if let t = out.transition, t.to == .surfacing { surfacingTick = tick; break }
        }
        XCTAssertEqual(surfacingTick, 8,
                       """
                       velocity 노이즈로 정상 경로가 실패했을 때의 강제 수면 전환이 \(surfacingTick)틱이다 \
                       (기대 8 = emergencySurfaceSec). 여기에 입수 전 분기를 되살리면 이 값이 180으로 늘어나 \
                       모든 다이빙의 종료 감지가 3분 늦어진다.
                       """)
    }

    /// 센서 유실 자동 종료는 입수 이력과 무관하게 발화한다 — 그렇게 유지해야 한다.
    /// 현장 의미: CM이 침묵하는 구성에서 갑판 다이브는 ~30초에 끝난다(알려진 한계, 오너 결정 대상).
    /// 이 테스트는 그 한계를 '기록'하는 동시에, 이력 게이트를 달아 안전망을 끄는 수리를 금지한다.
    func testSensorLossEndsAPreEntryDiveRegardlessOfSubmersionHistory() async {
        let e = makeDeckManualStartEngine()
        var endTick = 0
        for tick in 1...120 {
            // 실기기: 신선도 시계가 15초 뒤 stale → isUnavailable.
            let out = e.tick(input(depth: 0.0, sensorLost: tick > 15))
            if let t = out.transition, t.to == .postDive { endTick = tick; break }
        }
        XCTAssertEqual(e.lastPostDiveReason, .sensorLoss,
                       """
                       센서 유실 자동 종료가 입수 이력 게이트에 막혔다. 게이트를 다는 것은 살아 있는 \
                       안전망을 끄는 것이다 — 갑판의 거짓 경고는 센서 계층에서 해결할 문제다.
                       """)
        XCTAssertEqual(endTick, 30,
                       "기대 30 = 수면 확정 6틱 + (유실 시작 16틱부터) sensorLossAutoEndSec 15틱")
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

    /// 도달 불가했던 입수 전 분기가 다시 들어오지 않았는지.
    func testDeadPreEntryBranchStaysOutOfTheEngine() throws {
        let src = try source("DiveStateEngine.swift")
        XCTAssertFalse(src.contains("hasEverSubmerged ? p.emergencySurfaceSec : p.preEntryAbortSec"),
                       """
                       도달 불가한 삼항이 돌아왔다. hasEverSubmerged는 `.diving` 진입에서 항상 true가 되므로 \
                       거짓 가지는 실행되지 않는다 — 실행되게 만들면 §1·§4·워터락 해제 판정이 함께 꺼진다.
                       """)
        XCTAssertFalse(src.contains("p.preEntryAbortSec"),
                       "상태 엔진이 다시 입수 전 임계를 읽는다 — 갑판 유예는 surfacing이 담당한다")
        XCTAssertFalse(src.contains("let preEntryAbortSec: Int"),
                       "TransitionProfile에 입수 전 임계 필드가 다시 생겼다(도달 불가 배선)")
        XCTAssertTrue(src.contains("if emergencyCounter >= p.emergencySurfaceSec {"),
                      "수면 확정 강제 전환이 단일 임계(8초)를 직접 쓰지 않는다")
    }

    /// 센서 유실 자동 종료에 입수 이력 게이트가 붙지 않았는지 — 소스 수준 금지.
    /// 갑판의 거짓 경고를 여기서 '고치면' 진짜 센서 사망에서도 자동 종료가 사라진다(상해 방향).
    func testSensorLossAutoEndHasNoSubmersionHistoryGate() throws {
        let src = try source("DiveStateEngine.swift")
        let plain = src.components(separatedBy: "if input.isSensorUnavailable {").count - 1
        XCTAssertEqual(plain, 2,
                       """
                       센서 유실 블록의 진입 조건이 바뀌었다(현재 \(plain)곳, 기대 diving·surfacing 2곳). \
                       입수 이력 같은 조건을 여기에 더하면 센서가 실제로 죽었을 때 자동 종료가 사라진다 — \
                       갑판 거짓 경고는 센서 계층(신선도 시계)에서 다뤄야 한다.
                       """)
        for bad in ["hasEverSubmerged && input.isSensorUnavailable",
                    "input.isSensorUnavailable && hasEverSubmerged"] {
            XCTAssertFalse(src.contains(bad), "센서 유실 자동 종료에 입수 이력 게이트가 붙었다: \(bad)")
        }
    }

    /// 이 한 문장이 v2.0의 도달 불가 분기를 낳았다 — 다시 들어오면 안 된다.
    func testTransitionCommentNoLongerClaimsEntryProof() throws {
        let src = try source("DiveStateEngine.swift")
        XCTAssertFalse(src.contains("진입 조건(depth > 1.2m, 3s)이 이미 입수를 증명"),
                       """
                       performTransition의 `.diving` 주석이 다시 '진입 조건이 입수를 증명한다'고 말한다. \
                       그 문장은 evaluateDiveEntry에만 참이고, forceEnterDiving(갑판 수동 시작·Ready 자동 \
                       시작·디버그 점프)에는 거짓이다.
                       """)
    }

    // MARK: - [B] 늘어난 창에서 거짓 경보가 없을 것

    /// updateDepthFromSubmersion의 조기반환 분기와 1:1 (v2.0.1 조건).
    /// 반환값 = 이 측정으로 신선도 시계를 다시 찍는가.
    ///   v2.0.1: 조건이 `!hasReceivedDepthData`에서 `!depthSampleReceivedThisDive || rawDepth < surfaceConfirmDepth`로
    ///   바뀌었다 — 전자는 다이브 단위가 아니어서, 수면 휴식 중 한 번 젖으면 두 번째 다이브에서 15 s 오버레이·30 s
    ///   자동 종료가 났고, 입수 전 수면 튐 한 번에도 유지가 꺼졌다.
    ///   v2.0.1 (오너 결정 2026-09-13 자동 종료): `surfaceExitEvidence`(= DiveSensorManager.scubaSurfaceExitEvidence)가
    ///   `.notSubmerged` 절에 OR로 더해졌다. 기본값 false — 기존 행은 모두 증거 없음 그대로이고 기대값도 그대로다.
    private func stampsFreshnessClock(state: String,
                                      hasDepthValue: Bool,
                                      receivedThisDive: Bool,
                                      rawDepth: Double = 0,
                                      surfaceExitEvidence: Bool = false) -> Bool {
        if hasDepthValue { return true }                       // 정상 수심 수신 경로
        if ["approachingMaxDepth", "pastMaxDepth", "sensorDepthError"].contains(state) {
            return false                                       // requiresAlternateSource → 핸드오프
        }
        return state == "notSubmerged"
            && (!receivedThisDive || rawDepth < DiveThresholds.surfaceConfirmDepth || surfaceExitEvidence)
    }

    func testPreEntryNotSubmergedKeepsTheClockAlive() {
        XCTAssertTrue(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false, receivedThisDive: false),
                      """
                      입수 전 .notSubmerged 수신이 시계를 살리지 않으면, 배 위 대기 15초 뒤 \
                      "수심 센서 없음 — 백업 컴퓨터로 상승하세요"가 유예 내내 뜬다.
                      """)
    }

    /// 두 번째 다이브: 수면 휴식 중 젖었어도(이전 수심이 남아 있어도) 새 다이브는 '입수 전'으로 시작한다.
    func testSecondDiveStartsAsPreEntryEvenWithStaleRawDepth() {
        XCTAssertTrue(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false,
                                           receivedThisDive: false, rawDepth: 1.8),
                      "새 다이브에서 아직 수심을 받지 않았으면 이전 다이브의 원시 수심과 무관하게 입수 전이다")
    }

    /// 수면 튐(0.3 m)이나 출수 뒤 팔이 물 밖에 있을 때 — 수면대 수심이면 유지가 계속된다.
    func testSurfaceSplashDoesNotDisableKeepAlive() {
        XCTAssertTrue(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false,
                                           receivedThisDive: true, rawDepth: 0.3),
                      "수면대(< 0.6 m) 수심 뒤 .notSubmerged는 '물 밖'의 설명이다 — 거짓 '수심 센서 없음'이 뜨면 안 된다")
    }

    /// 안전의 핵심 — 수중(마지막 수심 ≥ 0.6 m)에서는 .notSubmerged가 와도 시계를 살리지 않는다.
    func testUnderwaterNotSubmergedNeverKeepsAlive() {
        for depth in [DiveThresholds.surfaceConfirmDepth, 1.2, 3.0, 20.0] {
            XCTAssertFalse(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false,
                                                receivedThisDive: true, rawDepth: depth),
                           """
                           수심 \(depth) m에서 .notSubmerged가 시계를 살렸다. 수중에서 CM이 잘못 보고할 때 센서 상실 \
                           경고가 억제되는 것은 상해 방향이다.
                           """)
        }
    }

    /// v2.0.1 (오너 결정 2026-09-13 자동 종료): keep-alive 확장은 **출수 증거가 있을 때만** 0.6~1.2 m 잔여 수심을 넘는다.
    func testResidualShallowDepthNeedsExitEvidenceToKeepAlive() {
        XCTAssertFalse(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false,
                                            receivedThisDive: true, rawDepth: 1.0, surfaceExitEvidence: false),
                       """
                       출수 증거 없이 1.0 m 잔여 수심에서 .notSubmerged가 시계를 살렸다 — 확장이 증거 게이트 없이 열리면 \
                       수중에서 CM이 잘못 보고할 때 센서 상실 경고가 억제된다(상해 방향).
                       """)
        XCTAssertTrue(stampsFreshnessClock(state: "notSubmerged", hasDepthValue: false,
                                           receivedThisDive: true, rawDepth: 1.0, surfaceExitEvidence: true),
                      "출수 증거가 있는데 1.0 m 잔여 수심 때문에 벽에서 거짓 '수심 센서 없음'이 뜬다(현장 보고)")
    }

    /// 침묵은 여전히 고장으로 본다. 적극적 수신이 있을 때만 설명이 성립한다.
    func testSilenceIsStillTreatedAsFailure() {
        XCTAssertFalse(stampsFreshnessClock(state: "unknown", hasDepthValue: false, receivedThisDive: false),
                       "상태 미상은 '물 밖이라 깊이가 없다'는 설명이 아니다")
    }

    /// 센서 오류/한계 상태는 핸드오프 경로로 가야 한다(억제 아님).
    func testErrorAndLimitStatesStillHandOff() {
        for state in ["sensorDepthError", "pastMaxDepth", "approachingMaxDepth"] {
            XCTAssertFalse(stampsFreshnessClock(state: state, hasDepthValue: false, receivedThisDive: false),
                           "\(state)는 대체 소스 핸드오프 대상이지 억제 대상이 아니다")
        }
    }

    /// 입수 전/수면 유지가 '다이브 단위 입수 전 또는 수면대 수심'으로 좁혀져 있는지 — 이 좁힘이 안전의 핵심이다.
    func testSuppressionIsNarrowedToPreEntryOrSurface() throws {
        let src = try source("DiveSensorManager.swift")
        let flat = src.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ")
        let compact = flat.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        XCTAssertTrue(
            compact.contains("} else if update.state == .notSubmerged, !depthSampleReceivedThisDive || rawDepth < DiveThresholds.surfaceConfirmDepth || scubaSurfaceExitEvidence {"),
            """
            .notSubmerged 유지가 `!depthSampleReceivedThisDive || rawDepth < surfaceConfirmDepth`로 좁혀져 있지 않다. \
            수면대 조건이 빠지면 수중에서 CM이 .notSubmerged를 잘못 보고할 때 센서 상실 경고가 억제된다 — 상해 방향이다.
            """)
        XCTAssertFalse(compact.contains("else if update.state == .notSubmerged, !hasReceivedDepthData {"),
                       "다이브 단위가 아닌 옛 조건(hasReceivedDepthData)이 돌아왔다 — 두 번째 다이브에서 15 s 오버레이·30 s 자동 종료")
    }

    /// 다이브 단위 플래그는 다이브 시작에서만 내리고, 샘플 수락에서만 세운다.
    func testPerDiveFlagLifecycle() throws {
        let src = try source("DiveSensorManager.swift")
        guard let a = src.range(of: "func setDiveActive(_ active: Bool) {"),
              let b = src.range(of: "} else {", range: a.upperBound..<src.endIndex) else { return XCTFail("setDiveActive를 찾지 못했다") }
        XCTAssertTrue(src[a.upperBound..<b.lowerBound].contains("depthSampleReceivedThisDive = false"),
                      "setDiveActive(true)가 다이브 단위 플래그를 내리지 않는다 — 두 번째 다이브가 '입수 후'로 시작한다")
        guard let r = src.range(of: "private func recordAcceptedDepthSample("),
              let e = src.range(of: "\n    }\n", range: r.upperBound..<src.endIndex) else { return XCTFail("recordAcceptedDepthSample을 찾지 못했다") }
        XCTAssertTrue(src[r.upperBound..<e.lowerBound].contains("depthSampleReceivedThisDive = true"),
                      "샘플 수락이 다이브 단위 플래그를 세우지 않는다")
    }
}
