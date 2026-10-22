//
//  UnderwaterReadyArmTests.swift
//  watch Watch AppTests
//
//  v2.1.1 (2026-09-25, 최종 점검) — 2.1부터 출시 중이던 물속 자동 마운트의 두 결함.
//
//   1. [HIGH] 물속에서 마운트된 계기가 idle로 남아 느린 하강(< 9 m/min)·6 m 아래에서 다이브가 시작되지 않았다.
//      idle FSM의 진입은 하강 속도를 요구하고, idle에는 HK 워크아웃이 없어 CM 수심이 ~6 m에서 멈춘다. 화면에는 수심이
//      보이는데 경보·로그·조직 부하가 돌지 않았다. → 스쿠버는 Ready를 무장한다(속도와 무관한 1.2 m·10 s 시작 경로).
//   2. 프리다이브 세션을 잠긴 채 끝내면, 다음 손목 들기마다 남은 잠금을 물 신호로 읽어 다이브 화면과 새 세션이 다시
//      시작됐다(30분마다 반복). → 잠긴 채 닫힌 뒤에는 잠금이 한 번 풀릴 때까지 잠금만으로 마운트하지 않는다.
//
//   3. (리뷰 반영) 1번이 켠 Ready를 물속에서 크라운 해제·취소하면 Ready가 끝나고 계기가 런처로 닫혔다 — 2.1이 막은 결함의
//      재발. → 물속 마운트가 켠 Ready는 물 접촉 중의 해제·취소로 끝나지 않는다(경위는 메모리의 한 번짜리 신호로 넘긴다).
//      물 밖은 CM의 능동 보고만 증거다 — 끈적한 `.submerged`만 보면 보트 위 다이버가 30분 갇힌다.
//   4. (리뷰 반영) 잠긴 채 닫힌 뒤의 억제는 앱이 백그라운드로 가면 풀린다 — 그동안의 해제는 앱이 볼 수 없다.
//
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만).
//

import XCTest
@testable import watch_Watch_App

final class UnderwaterReadyArmTests: XCTestCase {

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: watchDir().appendingPathComponent(name), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func body(of signature: String, in s: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let b = try XCTUnwrap(s.range(of: "\n    }\n", range: a.upperBound..<s.endIndex))
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 1. 물속 마운트는 Ready를 무장한다

    func testOnlyScubaMountsArmReady() {
        XCTAssertTrue(UnderwaterAutoMount.mountRequestsReady(isScuba: true),
                      "물속 스쿠버 마운트가 Ready를 무장하지 않는다 — 느린 하강·6 m 아래에서 다이브가 시작되지 않는다")
        XCTAssertFalse(UnderwaterAutoMount.mountRequestsReady(isScuba: false),
                       "프리다이브는 자기 세션이 수몰을 판정한다 — 스쿠버 Ready를 무장하면 안 된다")
    }

    func testUnderwaterMountSetsTheSameReadyFlagAsTheActionButton() throws {
        let mount = compact(try body(of: "private func mountDiveViewIfUnderwater(reason: String, submerged: Bool = false) {",
                                     in: try source("WatchRootView.swift")))
        // v2.1.1 (리뷰 반영): 같은 블록이 '물속 마운트가 켰다'는 한 번짜리 신호도 켠다(아래 경위 테스트).
        let arm = "if UnderwaterAutoMount.mountRequestsReady(isScuba: effectiveDiveMode == .scuba) { UserDefaults.standard.set(true, forKey: \"LaunchInReadyMode\") UnderwaterAutoMount.pendingUnderwaterReadyArm = true }"
        XCTAssertTrue(mount.contains(arm), "물속 마운트가 LaunchInReadyMode를 켜지 않는다")
        let armAt = try XCTUnwrap(mount.range(of: arm)).lowerBound
        let showAt = try XCTUnwrap(mount.range(of: "showDiveMainView = true")).lowerBound
        XCTAssertLessThan(armAt, showAt, "플래그를 마운트 뒤에 켜면 onAppear가 이미 지나가 Ready에 들어가지 않는다")
        let gateAt = try XCTUnwrap(mount.range(of: "guard UnderwaterAutoMount.shouldMountDiveView(")).lowerBound
        XCTAssertLessThan(gateAt, armAt, "게이트(인증·온보딩·권한 입력·기존 소유권)를 통과하기 전에 Ready 플래그를 켠다")
    }

    /// 플래그를 소비하는 경로가 살아 있어야 무장이 실제로 일어난다(두 onAppear 분기 모두).
    func testDiveViewConsumesTheReadyFlagIntoEnterReadyMode() throws {
        let code = compact(try source("DiveMainView.swift"))
        let consume = "let shouldLaunchReady = UserDefaults.standard.bool(forKey: \"LaunchInReadyMode\") UserDefaults.standard.set(false, forKey: \"LaunchInReadyMode\")"
        XCTAssertEqual(code.components(separatedBy: consume).count - 1, 2, "onAppear의 두 분기가 모두 Ready 플래그를 읽고 지워야 한다")
        XCTAssertEqual(code.components(separatedBy: "if shouldLaunchReady && !isReadyMode && !isDiving && effectiveDiveMode == .scuba {").count - 1, 2,
                       "Ready 플래그 소비가 스쿠버·비다이빙·비Ready로 게이트되지 않는다")
    }

    // MARK: - 2. 앱이 남긴 잠금은 물 신호가 아니다

    func testLeftoverLockTable() {
        typealias M = UnderwaterAutoMount
        let unlocked = M.lockSignal(waterLockOn: false, suppressedSinceExit: true)
        XCTAssertFalse(unlocked.counts); XCTAssertFalse(unlocked.stillSuppressed, "풀림을 보고도 억제가 풀리지 않는다")
        let free = M.lockSignal(waterLockOn: true, suppressedSinceExit: false)
        XCTAssertTrue(free.counts, "억제가 없는데 잠금이 물 신호로 인정되지 않는다 — 물속 자동 마운트가 죽는다")
        XCTAssertFalse(free.stillSuppressed)
        let suppressed = M.lockSignal(waterLockOn: true, suppressedSinceExit: true)
        XCTAssertFalse(suppressed.counts, "잠긴 채 닫힌 뒤의 잠금이 물 신호로 인정됐다 — 손목을 들 때마다 새 세션이 시작된다")
        XCTAssertTrue(suppressed.stillSuppressed, "잠금이 아직 걸려 있는데 억제가 풀렸다")
        XCTAssertFalse(M.lockSignal(waterLockOn: false, suppressedSinceExit: false).counts)
    }

    func testRootViewSuppressesLockOnlyRemountAfterALockedExit() throws {
        let root = try source("WatchRootView.swift")
        let code = compact(root)
        XCTAssertTrue(code.contains("@State private var lockOnlyMountSuppressed = false"), "억제 상태가 비영속 @State가 아니다")
        XCTAssertTrue(code.contains(".onReceive(NotificationCenter.default.publisher(for: .ExitDiveView)) { _ in if !settingsManager.isDivingActive { showDiveMainView = false #if os(watchOS) if WKInterfaceDevice.current().isWaterLockEnabled { lockOnlyMountSuppressed = true } #endif } }"),
                      "잠긴 채 닫힐 때 억제를 켜지 않는다")
        let mount = compact(try body(of: "private func mountDiveViewIfUnderwater(reason: String, submerged: Bool = false) {", in: root))
        XCTAssertTrue(mount.contains("let lock = UnderwaterAutoMount.lockSignal(waterLockOn: waterLockOn, suppressedSinceExit: lockOnlyMountSuppressed) lockOnlyMountSuppressed = lock.stillSuppressed"))
        XCTAssertTrue(mount.contains("waterLockOn: lock.counts, submerged: submerged,"),
                      "마운트 판정이 억제를 거친 잠금 신호가 아니라 날것의 잠금을 본다")
        XCTAssertFalse(mount.contains("waterLockOn: waterLockOn, submerged:"), "날것의 잠금이 마운트 판정에 들어간다")
    }

    // MARK: - 3. 물속 마운트가 켠 Ready는 물속 해제·취소로 끝나지 않는다

    func testHoldsReadyInWaterTable() {
        typealias M = UnderwaterAutoMount
        // 사용자가 켠 Ready(액션 버튼·START 카드)는 어떤 물 신호에도 붙잡지 않는다 — 오너 실기기 보고의 수정이 그대로다.
        for d in [0.0, 0.5, 5.0, Double.nan] {
            for sub in [false, true] {
                XCTAssertFalse(M.holdsReadyInWater(armedByUnderwaterMount: false, calcDepth: d, submergedEvidence: sub, cmReportsOutOfWater: false),
                               "사용자가 켠 Ready가 붙잡혔다 (수심 \(d), submerged \(sub)) — 수면 해제가 다시 Ready를 끝내지 못한다")
            }
        }
        // 물속 마운트가 켠 Ready: 수심 0.3 m 이상(NaN 포함)이면 CM 보고와 무관하게 붙잡는다.
        for d in [0.3, 1.0, 1.2, 5.0, Double.nan, .infinity] {
            XCTAssertTrue(M.holdsReadyInWater(armedByUnderwaterMount: true, calcDepth: d, submergedEvidence: false, cmReportsOutOfWater: true),
                          "물속(수심 \(d)) 해제가 물속 마운트 Ready를 끝낸다 — 계기가 런처로 닫힌다")
        }
        // 수면대: `.submerged` 증거가 있고 CM이 지금 물 밖이라고 말하지 않으면 붙잡는다.
        XCTAssertTrue(M.holdsReadyInWater(armedByUnderwaterMount: true, calcDepth: 0.1, submergedEvidence: true, cmReportsOutOfWater: false),
                      "수면에 떠 있는(물 접촉) 다이버의 해제가 Ready를 끝낸다")
        // 끈적한 `.submerged`가 남아 있어도 CM이 물 밖을 능동 보고하면 놓아준다 — 보트 위에서 30분 갇히지 않는다.
        XCTAssertFalse(M.holdsReadyInWater(armedByUnderwaterMount: true, calcDepth: 0.1, submergedEvidence: true, cmReportsOutOfWater: true),
                       "CM이 물 밖이라고 보고하는데 Ready를 붙잡는다 — 보트 위 다이버가 해제로도 취소로도 끝내지 못한다")
        XCTAssertFalse(M.holdsReadyInWater(armedByUnderwaterMount: true, calcDepth: 0.1, submergedEvidence: false, cmReportsOutOfWater: false),
                       "물 접촉 증거도 수심도 없는데 붙잡는다")
    }

    func testPendingUnderwaterArmIsOneShot() {
        UnderwaterAutoMount.pendingUnderwaterReadyArm = true
        XCTAssertTrue(UnderwaterAutoMount.consumePendingUnderwaterReadyArm())
        XCTAssertFalse(UnderwaterAutoMount.consumePendingUnderwaterReadyArm(),
                       "소비한 신호가 남아 다음 마운트(START 카드)의 Ready까지 물속 유지로 만든다")
        XCTAssertFalse(UnderwaterAutoMount.pendingUnderwaterReadyArm)
    }

    func testUnderwaterArmOriginIsRecordedConsumedAndCleared() throws {
        let code = compact(try source("DiveMainView.swift"))
        XCTAssertEqual(code.components(separatedBy: "let armedByUnderwaterMount = UnderwaterAutoMount.consumePendingUnderwaterReadyArm()").count - 1, 2,
                       "onAppear의 두 분기가 모두 물속 마운트 신호를 소비해야 한다 — 한쪽이 남기면 다음 마운트로 샌다")
        XCTAssertEqual(code.components(separatedBy: "enterReadyMode() vm.readyArmedUnderwater = isReadyMode && armedByUnderwaterMount }").count - 1, 2,
                       "시작 경위가 enterReadyMode **뒤에**, 실제로 Ready에 들어갔을 때만 적히지 않는다(enterReadyMode는 경위를 지운다)")
        let enter = compact(try body(of: "private func enterReadyMode() {", in: try source("DiveMainView.swift")))
        XCTAssertTrue(enter.contains("vm.readyArmedUnderwater = false"), "Ready 진입이 이전 경위를 지우지 않는다 — 액션 버튼 Ready가 물속 유지를 물려받는다")
        let end = compact(try body(of: "private func endReadyMode(cause: UnderwaterAutoMount.ReadyEndCause) {", in: try source("DiveMainView.swift")))
        XCTAssertTrue(end.contains("vm.readyArmedUnderwater = false"), "Ready 종료가 경위를 지우지 않는다")
        let cancel = compact(try body(of: "private func cancelReadyMode() {", in: try source("DiveMainView.swift")))
        XCTAssertTrue(cancel.contains("guard !readyHeldInWater else {"), "취소가 물속 유지 판정을 보지 않는다")
        let guardAt = try XCTUnwrap(cancel.range(of: "guard !readyHeldInWater else {")).lowerBound
        let endAt = try XCTUnwrap(cancel.range(of: "endReadyMode(cause: .cancelButton)")).lowerBound
        XCTAssertLessThan(guardAt, endAt)
        XCTAssertTrue(code.contains("private var readyHeldInWater: Bool { UnderwaterAutoMount.holdsReadyInWater( armedByUnderwaterMount: vm.readyArmedUnderwater, calcDepth: calcDepth, submergedEvidence: vm.waterContactEvidence == .submerged, cmReportsOutOfWater: sensorManager.cmReportsOutOfWater) }"),
                      "물속 유지 판정의 입력이 경위·Kalman 수심·CM 능동 보고가 아니다")
        XCTAssertTrue(code.contains("case .keptArmedInWater: addLog("), "틱이 물속 유지 결과를 처리하지 않는다")
        let vmSrc = compact(try source("DiveViewModel.swift"))
        XCTAssertTrue(vmSrc.contains("var readyArmedUnderwater: Bool = false"))
        XCTAssertFalse(vmSrc.contains("@Published var readyArmedUnderwater"), "렌더 원천이 아닌 값을 @Published로 두면 전체 뷰가 다시 평가된다")
    }

    // MARK: - 4. 백그라운드로 가면 억제가 풀린다

    func testSuppressionClearsWhenTheAppGoesToBackground() throws {
        let code = compact(try source("WatchRootView.swift"))
        XCTAssertTrue(code.contains(".onChange(of: scenePhase) { _, phase in if phase == .background { lockOnlyMountSuppressed = false } if phase == .active { mountDiveViewIfUnderwater(reason: \"foreground\") } }"),
                      "백그라운드 전환이 억제를 풀지 않거나, 활성화 마운트보다 뒤에 푼다 — 워치 페이스에서의 해제를 앱이 못 봐 다음 물속 자동 실행이 막힌다")
        XCTAssertFalse(code.contains("if phase == .inactive { lockOnlyMountSuppressed = false }"),
                       "손목 내림(inactive)마다 억제가 풀리면 30분 반복 재시작이 되살아난다")
    }
}
