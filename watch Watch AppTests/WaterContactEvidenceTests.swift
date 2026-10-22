//
//  WaterContactEvidenceTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 2라운드 P2 ×2 + P3) — 물 접촉 증거의 **수명** 계약.
//
//  `waterContactEvidence`는 선언 주석부터 "리셋 없음(기기 상태 추적)"이었고, 대입은
//  CM 알림 두 곳뿐이다. 그런데 CM은 **상태가 바뀔 때만** 게시한다 — CM이 침묵하면(센서 에러 후
//  재시작 억제, 권한 거부, 앱 서스펜드 후 스트림 미복구) 마지막 값이 그대로 굳는다.
//  읽는 쪽 다섯 군데는 그 값을 '지금 상태'로 썼고, 여기서 결함 둘이 나왔다:
//
//   [P2] S3′ — 1차 다이브 출수의 .confirmedExited가 남아, 2차 다이브 28 m에서 HK writer가 죽어도
//        SENSOR LOST critical이 아니라 **무표시 caution**으로 강등됐다(V5는 caution에 아무것도 안 그린다).
//   [P2] 프리다이브 idle — DidEnd가 오지 않아 .submerged로 고정되면 30분 자동 종료가 매번 보류돼,
//        워크아웃·Extended Runtime·보간 타이머가 배터리가 닳을 때까지 돌았다. 엔진의 센서 상실
//        강제 종료도 `phase == .diving` 안에서만 누적되므로 수면에서는 발화하지 않는다.
//
//  원칙: **증거 부재도, 낡은 증거도 완화 근거가 아니다.** 신선도는 완화(경고 약화·종료 보류)
//  쪽으로만 요구한다 — 보수적 방향으로는 요구하지 않는다.
//
//  [P3] 같은 배치: surfacing의 15 s 센서 유실 fast-path에만 감압 의무 가드가 없었다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class WaterContactEvidenceTests: XCTestCase {

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 신선도 자체

    func testEvidenceStartsStaleSoItCannotRelaxAnything() {
        let vm = DiveViewModel()
        XCTAssertEqual(vm.waterContactEvidence, .unknown)
        XCTAssertFalse(vm.waterContactEvidenceIsFresh(),
                       "관측한 적 없는 증거가 '신선'으로 나온다 — 재실행 직후 완화가 열린다")
    }

    func testFreshnessTracksTheObservationTime() {
        let vm = DiveViewModel()
        vm.waterContactEvidenceAt = Date()
        XCTAssertTrue(vm.waterContactEvidenceIsFresh(), "방금 관측한 증거가 신선하지 않다")
        XCTAssertTrue(vm.waterContactEvidenceIsFresh(within: 1))

        vm.waterContactEvidenceAt = Date().addingTimeInterval(-120)
        XCTAssertFalse(vm.waterContactEvidenceIsFresh(),
                       "2분 전 관측이 아직 '지금 상태'로 통한다 — 리셋 없는 래치와 같아진다")
        XCTAssertTrue(vm.waterContactEvidenceIsFresh(within: 300), "창을 넓히면 신선해야 한다")
    }

    // MARK: - 관측 시각이 실제로 찍히는가

    func testBothObservationSitesStampTheTime() throws {
        let src = compact(try source("DiveMainView.swift"))
        let n = src.components(separatedBy: "vm.waterContactEvidenceAt = Date()").count - 1
        XCTAssertEqual(n, 2,
                       """
                       CM 관측 두 곳(DidBegin → .submerged / DidEnd → .confirmedExited) 모두에서 시각을 \
                       찍어야 한다(현재 \(n)곳). 한쪽만 찍으면 그 방향의 완화가 영구히 살아 있다.
                       """)
    }

    // MARK: - 다이브·세션 단위 리셋

    func testEvidenceIsResetAtDiveStart() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("vm.waterContactEvidence = .unknown vm.waterContactEvidenceAt = .distantPast"),
                      """
                      다이브/세션 시작에서 물 접촉 증거를 되돌리지 않는다 — 이전 다이브의 출수가 \
                      이번 다이브의 진짜 센서 상실을 caution으로 강등시킨다.
                      """)
        // 두 곳이어야 한다: 스쿠버 다이브 시작 + 프리다이브 세션 시작(재개 포함).
        let n = src.components(separatedBy: "vm.waterContactEvidence = .unknown").count - 1
        XCTAssertEqual(n, 2, "리셋 지점이 \(n)곳이다 — 스쿠버 다이브 시작과 프리다이브 세션 시작 둘 다 필요하다")
    }

    func testFreediveSessionStartResetsEvidence() throws {
        let src = try source("DiveMainView.swift")
        guard let a = src.range(of: "private func beginFreediveSession(startWorkout: Bool) {") else {
            return XCTFail("beginFreediveSession을 찾지 못했다")
        }
        let head = compact(String(src[a.lowerBound...].prefix(700)))
        XCTAssertTrue(head.contains("vm.waterContactEvidence = .unknown"),
                      """
                      프리다이브 세션 시작에서 증거를 되돌리지 않는다 — 이전 세션의 .submerged가 남으면 \
                      30분 idle 자동 종료가 매번 보류돼 세션이 배터리가 닳을 때까지 살아 있다.
                      """)
    }

    // MARK: - 완화하는 두 소비자만 신선도를 요구한다

    /// ⚠️ 이 계약의 첫 판은 보류에 `waterContactEvidenceIsFresh()`(60 s)를 요구했다. 그것은
    ///   **구조적으로 도달 불가**였다 — 이 이벤트는 정의상 마지막 수면복귀로부터
    ///   sessionIdleEndSec(1800 s) 뒤에 발화하므로, 그 순간 60 s 이내의 CM 상태 변화가 존재할 수 없다.
    ///   즉 보류가 영원히 거짓이 되어, 아직 물에 있는 다이버의 세션이 30분마다 조용히 끝나는
    ///   원래 결함(안전망을 만든 이유 그 자체)이 그대로 돌아왔다.
    ///   지금 축은 증거의 나이가 아니라 **CM 스트림 생존**이다.
    func testIdleDeferralAsksWhetherCMIsAliveNotHowOldTheEvidenceIs() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("if vm.waterContactEvidence == .submerged, sensorManager.cmStreamIsAlive {"),
                      """
                      프리다이브 idle 보류가 CM 생존을 보지 않는다. 낡은 .submerged를 그대로 믿으면 \
                      CM이 죽었을 때 세션이 영영 안 끝나고(배터리 소진), 증거 '나이'를 요구하면 \
                      보류가 도달 불가가 되어 물속 다이버의 세션이 30분마다 끝난다 — 둘 다 결함이다.
                      """)
        XCTAssertFalse(src.contains("== .submerged, vm.waterContactEvidenceIsFresh()"),
                       "도달 불가였던 나이 기반 보류 조건이 돌아왔다")
    }

    /// 위 회귀가 왜 '도달 불가'였는지를 수치로 고정한다 — 상수는 소스에서 읽는다.
    func testTheOldFreshnessConditionWasStructurallyUnreachable() throws {
        let idle = Double(FreediveThresholds.sessionIdleEndSec)
        let vm = DiveViewModel()
        // idle 이벤트 시점의 증거 나이는 최소 idle초다(마지막 활동 = 마지막 수면복귀).
        vm.waterContactEvidenceAt = Date().addingTimeInterval(-idle)
        XCTAssertFalse(vm.waterContactEvidenceIsFresh(),
                       """
                       idle(\(idle) s) 시점의 증거가 기본 신선도 창(60 s) 안에 든다 — 그렇다면 앞선 판의 \
                       보류 조건이 도달 가능했다는 뜻이므로 이 회귀 서술을 다시 검토해야 한다.
                       """)
        XCTAssertGreaterThan(idle, 60.0, "idle 창이 신선도 창보다 짧아졌다 — 두 값의 관계가 이 계약의 전제다")
    }

    /// CM 생존 축이 '상태'가 아니라 '측정 콜백 시각'에서 와야 한다 — 상태는 조용히 굳는다.
    func testCMLivenessComesFromMeasurementCallbacksNotState() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("var cmStreamIsAlive: Bool { Date().timeIntervalSince(latestCMMeasurementTime) <= cmStreamLivenessMaxAge }"),
                      """
                      cmStreamIsAlive가 latestCMMeasurementTime(모든 CM 측정 콜백이 갱신)에서 오지 않는다. \
                      상태 기반 값(lastCMNotSubmergedAt 등)은 상태가 바뀔 때만 움직이므로 생존 증거가 아니다.
                      """)
    }

    func testS3PrimeRelaxationRequiresFreshExit() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("waterExitConfirmed: vm.waterContactEvidence == .confirmedExited && vm.waterContactEvidenceIsFresh())"),
                      """
                      S3′ 완화가 리셋 없는 래치를 그대로 쓴다 — 1차 다이브의 출수가 2차 다이브 28 m의 \
                      SENSOR LOST를 caution으로 강등시킨다(V5에서 caution은 화면에 아무것도 안 그린다).
                      """)
    }

    /// 상태엔진의 두 `.confirmedExited` 게이트는 **의도적으로 그대로 둔다** — 오너가 자동 종료의
    /// 유일한 근거로 삼은 독립 증거이고, 거기에 신선도를 걸면 '종료가 안 되는' 반대 방향 결함이 된다.
    /// 바꾸려면 의식적인 결정이어야 하므로 현재 상태를 고정해 둔다.
    func testStateEngineExitGatesAreDeliberatelyUnchanged() throws {
        let src = compact(try source("DiveStateEngine.swift"))
        let n = src.components(separatedBy: "input.waterContactEvidence == .confirmedExited").count - 1
        XCTAssertEqual(n, 2,
                       """
                       상태엔진의 출수 게이트 수가 바뀌었다(현재 \(n)곳, 기대 2곳). 여기에 신선도를 \
                       추가하는 것은 자동 종료를 막는 방향이므로 별도 결정이 필요하다.
                       """)
    }

    // MARK: - P3: surfacing fast-path 의무 가드

    /// ⚠️ 이 테스트의 첫 판은 `let fastPathObligationPending = …` **선언 개수**만 셌다. 그런데 결함은
    ///   '선언이 없는 것'이 아니라 '한쪽 분기가 그 값을 **쓰지 않는 것**'이다. 실제로 뮤테이션(surfacing의
    ///   `&& !fastPathObligationPending`만 제거)에서 이 테스트가 **살아남았다** — 선언은 그대로였고,
    ///   두 번째 단언의 문자열도 diving 분기에 남아 있어 통과했다. 그래서 **사용처**를 센다.
    func testSurfacingFastPathHasTheSameObligationGuardAsDiving() throws {
        let src = compact(try source("DiveStateEngine.swift"))

        let decls = src.components(separatedBy: "let fastPathObligationPending = input.decoRequired").count - 1
        XCTAssertEqual(decls, 2, "의무 가드 선언이 \(decls)곳이다 — diving과 surfacing 둘 다 필요하다")

        // 핵심: 두 fast-path가 **모두** 그 값을 조건에 쓰는가.
        let uses = src.components(separatedBy: "if input.depth < p.surfaceDepth && !fastPathObligationPending {").count - 1
        XCTAssertEqual(uses, 2,
                       """
                       의무 가드를 실제로 **쓰는** fast-path가 \(uses)곳이다(둘 다여야 한다). \
                       surfacing 쪽이 빠지면, 감압 의무를 진 채 수면에 도달한 다이브가 센서 유실 15 s 만에 \
                       종료되고 10초 주기 '감압 위반' 반복 경보 — 그 순간의 안전 채널 — 가 끊긴다.
                       """)

        // 가드 없는 맨 조건이 남아 있으면 안 된다(어느 분기든).
        XCTAssertFalse(src.contains("if input.depth < p.surfaceDepth { sensorLossCounter += 1"),
                       "의무 가드 없이 수심만으로 종료하는 fast-path가 남아 있다")
    }
}
