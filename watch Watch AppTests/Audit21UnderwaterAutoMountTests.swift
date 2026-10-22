//
//  Audit21UnderwaterAutoMountTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-23, 오너 결정 "물속 자동실행 구현") — 물속에서 앱이 살아 있으면 화면은 다이브 계기판이다.
//
//  종전: 수중 자동 실행·물속에서 앱 열기·물속 Ready 타임아웃이 전부 런처 카드 메뉴로 떨어졌다. 워터락에서 탭이 먹지
//  않아 빠져나올 수 없고, 수심·NDL·상승·천장 경보가 돌지 않고, 로그·조직 부하·비행금지도 기록되지 않는다.
//

import XCTest
@testable import watch_Watch_App

final class Audit21UnderwaterAutoMountTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func mount(waterLock: Bool = false, submerged: Bool = false, authorized: Bool = true,
                       onboarded: Bool = true, pro: Bool = true, showing: Bool = false,
                       session: Bool = false, recoverable: Bool = false) -> Bool {
        UnderwaterAutoMount.shouldMountDiveView(waterLockOn: waterLock, submerged: submerged,
                                                authorized: authorized, onboarded: onboarded, isPro: pro,
                                                diveViewShowing: showing, sessionActive: session,
                                                recoverableSession: recoverable)
    }

    func testEitherWaterSignalMountsTheDiveScreen() {
        XCTAssertTrue(mount(waterLock: true), "수중 자동 실행·물속에서 앱 열기 — 시스템이 워터락을 건 상태")
        XCTAssertTrue(mount(submerged: true), "CM 수몰 시작")
        XCTAssertFalse(mount(), "물 신호가 없으면 런처 그대로")
    }

    func testTheExistingGatesStillDecide() {
        XCTAssertFalse(mount(waterLock: true, authorized: false), "로그인 게이트는 물속이라고 열리지 않는다")
        XCTAssertFalse(mount(waterLock: true, onboarded: false), "온보딩 미완료")
        // 2.2 (오너 추가 결정 2 #2, 2026-09-27) — 의도적으로 바꾼 메시지·추가한 단언. 순수 판정은 불변이라 '권한 입력이 거부하면
        //   마운트하지 않는다'는 기대값(false)은 그대로다. 바뀐 것은 운영 호출부가 넘기는 권한 입력이다: 종전 메시지 "Pro 게이트 — 새 다이빙은
        //   구독이 필요하다"는 '권한 없음 → 물속에서도 런처'를 뜻했고, 이제 물속 마운트는 DiveStartEntitlementPolicy가 권한 없이 허용한다.
        XCTAssertFalse(mount(waterLock: true, pro: false), "권한 입력이 거부하면 마운트하지 않는다(순수 판정 불변)")
        for water in [(lock: true, sub: false), (lock: false, sub: true), (lock: true, sub: true)] {
            let input = DiveStartEntitlementPolicy.permits(.underwaterAutoMount, waterSignal: water.lock || water.sub, entitled: false)
            XCTAssertTrue(mount(waterLock: water.lock, submerged: water.sub, pro: input),
                          "권한 없는 워치가 물속에서 런처를 띄운다 — 오너 추가 결정 2 #2: 물속 계기·경보는 권한과 무관하다")
        }
    }

    /// 이미 다이브 화면이 뜰 조건이면 여기서 다시 켜지 않는다(소유권은 기존 경로에 있다).
    func testItNeverFightsThePathsThatAlreadyMountTheDiveView() {
        XCTAssertFalse(mount(waterLock: true, showing: true))
        XCTAssertFalse(mount(waterLock: true, session: true))
        XCTAssertFalse(mount(waterLock: true, recoverable: true))
    }

    /// v2.1 (2026-09-25, 오너 실기기 보고): 종전 표는 `staysInDiveView(waterLockOn: false, inWater: true) == true`를 고정해,
    ///   주석("크라운 해제는 런처로")과 정반대 동작을 녹색으로 지켰다. 원인별 판정은 WaterLockReleaseRealDeviceTests가 고정한다.
    func testReadyTimeoutUnderwaterStillStaysOnTheDiveScreen() {
        XCTAssertTrue(UnderwaterAutoMount.staysInDiveView(cause: .timeout, waterLockOn: true, inWater: false), "시간 초과 · 잠김")
        XCTAssertTrue(UnderwaterAutoMount.staysInDiveView(cause: .timeout, waterLockOn: false, inWater: true), "시간 초과 · 수심·CM 접촉")
        XCTAssertFalse(UnderwaterAutoMount.staysInDiveView(cause: .timeout, waterLockOn: false, inWater: false))
    }

    // MARK: - 배선

    func testTheLauncherChecksOnLaunchForegroundAndSubmersion() throws {
        let s = compact(try source("watch Watch App/WatchRootView.swift"))
        XCTAssertTrue(s.contains("diveLogStore.configure(modelContext: modelContext) mountDiveViewIfUnderwater(reason: \"launch\")"),
                      "실행 시 물속 판정을 하지 않는다")
        XCTAssertTrue(s.contains("if phase == .active { mountDiveViewIfUnderwater(reason: \"foreground\") }"))
        XCTAssertTrue(s.contains("publisher(for: .WaterSubmersionDidBegin)) { _ in mountDiveViewIfUnderwater(reason: \"submersion\", submerged: true) }"))
        XCTAssertTrue(s.contains("let waterLockOn = WKInterfaceDevice.current().isWaterLockEnabled"),
                      "워터락은 OS 단일 권위로 읽어야 한다(앱 플래그는 사용자 조작 없이도 바뀐다)")
        XCTAssertTrue(s.contains("guard UnderwaterAutoMount.shouldMountDiveView("), "판정이 순수 함수를 거치지 않는다")
    }

    func testReadyEndReturnsBeforeLeavingTheDiveViewUnderwater() throws {
        let s = try source("watch Watch App/DiveMainView.swift")
        let endFn = try XCTUnwrap(s.range(of: "private func endReadyMode(cause: UnderwaterAutoMount.ReadyEndCause) {"))
        let end = try XCTUnwrap(s.range(of: "\n    }\n", range: endFn.upperBound..<s.endIndex))
        let body = String(s[endFn.upperBound..<end.lowerBound])
        let stay = try XCTUnwrap(body.range(of: "if UnderwaterAutoMount.staysInDiveView("), "물속 판정이 없다")
        let exit = try XCTUnwrap(body.range(of: "NotificationCenter.default.post(name: .ExitDiveView"))
        XCTAssertLessThan(stay.lowerBound, exit.lowerBound, "런처 복귀를 먼저 보내고 나서 판정한다")
        let between = String(body[stay.upperBound..<exit.lowerBound])
        XCTAssertTrue(between.contains("return"), "물속인데도 런처로 나간다")
        XCTAssertTrue(compact(body).contains("cause: cause, waterLockOn: osWaterLocked, inWater: vm.waterContactEvidence == .submerged || calcDepth >= UnderwaterAutoMount.inWaterDepthMeters"),
                      "판정이 종료 원인을 넘기지 않는다 — 크라운 해제가 물 접촉 증거로 뒤집힌다(b428d49b 결함)")
    }
}
