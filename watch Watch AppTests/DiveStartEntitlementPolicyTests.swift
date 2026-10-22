//
//  DiveStartEntitlementPolicyTests.swift
//  watch Watch AppTests
//
//  2.2 (오너 추가 결정 2 #2, 2026-09-27 — "전부 권장대로") — 프로모가 끝난 뒤 권한이 없는 워치라도 물에 들어가면 계기와 경보를 띄운다.
//  물속 자동 마운트·그 마운트가 무장하는 Ready·Ready 깊이 자동 시작·경보·로그는 권한으로 막지 않고, 물 밖에서 사용자가 새 다이빙을
//  여는 경로(런처 START 카드, 물 밖 액션 버튼·인텐트, 로그북 시작)만 유료다. 워터락 동작 규칙은 바꾸지 않고 권한 입력만 바꾼다.
//
//  종전(2.1 ~ 2.2 통합 w2): 물속 자동 마운트가 `isPro: connectivity.effectiveIsPro`를 받아, 권한이 없는 워치가 물속에서 깨어나면
//  런처가 떴다(탭이 먹지 않는 화면, 경보·로그 없음).
//
//  고정하는 것:
//   · 경로 × 물 신호 × 권한의 전 조합 표(판정).
//   · 동결된 마운트 판정(UnderwaterAutoMount.shouldMountDiveView)과 합친 결과: 권한과 무관하게 물 신호가 있으면 마운트하고, 인증·온보딩·
//     기존 소유권 게이트는 그대로다. 스쿠버 마운트는 권한과 무관하게 Ready를 요청한다.
//   · 배선: 런처의 네 진입점이 각자 자기 경로로 판정을 거치고, 날것의 권한 가드가 남지 않는다. 액션 버튼의 물 신호는 물속 마운트와
//     같은 정의이고 억제 상태를 바꾸지 않는다(읽기 전용).
//   · 런처 너머(다이브 화면·엔진·로그)는 권한을 읽지 않는다 — 권한 읽기는 허용 목록 파일에만 있다.
//   · 알려진 한계(갑판에서 켠 워터락도 물 신호다)를 현행대로 — 런처의 물 신호는 lockSignal 하나이고 다른 증거를 묻지 않는다.
//
//  테스트 메서드는 인자를 받지 않는다(#filePath는 헬퍼에만). 소스 계약은 주석을 뺀 소스로 비교한다.
//

import XCTest
@testable import watch_Watch_App

final class DiveStartEntitlementPolicyTests: XCTestCase {

    private typealias P = DiveStartEntitlementPolicy

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄·줄끝 주석을 지우고 공백을 한 칸으로 — 소스 계약은 주석이 인용한 문자열에 속지 않는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: start), "시작 표지 없음: \(start)")
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), "끝 표지 없음: \(end)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func occurrences(_ needle: String, in s: String) -> Int {
        s.components(separatedBy: needle).count - 1
    }

    // MARK: - 판정 표

    /// 경로 × 물 신호 × 권한 — 16행 전부를 문자 그대로 적는다. 경로가 늘면 이 표도 함께 늘려야 한다(allCases 개수로 강제).
    func testEntitlementByWaterSignalByStartPathTable() {
        typealias Row = (path: P.StartPath, water: Bool, entitled: Bool, requires: Bool, permits: Bool)
        let table: [Row] = [
            // 물속 자동 마운트 — 권한을 묻지 않는다(물 신호 없는 행은 shouldMountDiveView가 먼저 거절한다 — 아래 합성 테스트).
            (.underwaterAutoMount, true, true, false, true),
            (.underwaterAutoMount, true, false, false, true),
            (.underwaterAutoMount, false, true, false, true),
            (.underwaterAutoMount, false, false, false, true),
            // 액션 버튼·Siri·단축어 — 물 밖일 때만 유료.
            (.actionButtonOrIntent, true, true, false, true),
            (.actionButtonOrIntent, true, false, false, true),
            (.actionButtonOrIntent, false, true, true, true),
            (.actionButtonOrIntent, false, false, true, false),
            // 런처 START 카드 — 언제나 유료.
            (.launcherStartCard, true, true, true, true),
            (.launcherStartCard, true, false, true, false),
            (.launcherStartCard, false, true, true, true),
            (.launcherStartCard, false, false, true, false),
            // 로그북 시작 — 언제나 유료.
            (.logbookStart, true, true, true, true),
            (.logbookStart, true, false, true, false),
            (.logbookStart, false, true, true, true),
            (.logbookStart, false, false, true, false),
        ]
        XCTAssertEqual(P.StartPath.allCases.count, 4, "새 경로가 생겼다 — 이 표에 네 행을 더하고 오너 결정을 확인한다")
        XCTAssertEqual(table.count, P.StartPath.allCases.count * 4)
        for r in table {
            XCTAssertEqual(P.requiresEntitlement(r.path, waterSignal: r.water), r.requires,
                           "\(r.path) · 물 신호 \(r.water): 권한 필요 여부가 표와 다르다")
            XCTAssertEqual(P.permits(r.path, waterSignal: r.water, entitled: r.entitled), r.permits,
                           "\(r.path) · 물 신호 \(r.water) · 권한 \(r.entitled): 판정이 표와 다르다")
        }
        // 권한이 있으면 어떤 경로도 막지 않는다 — 유료 사용자의 동작은 종전과 같다.
        for path in P.StartPath.allCases {
            for water in [false, true] {
                XCTAssertTrue(P.permits(path, waterSignal: water, entitled: true), "\(path): 권한이 있는데 막았다")
            }
        }
    }

    /// 동결된 마운트 판정과 합친 결과 — 운영 호출부(WatchRootView.mountDiveViewIfUnderwater)와 같은 식.
    ///   권한과 무관하게 물 신호가 있으면 마운트하고, 없으면 마운트하지 않는다. 인증·온보딩·기존 소유권 게이트는 그대로다.
    func testTheUnderwaterMountIgnoresTheEntitlementButKeepsEveryOtherGate() {
        func mount(lock: Bool, submerged: Bool, entitled: Bool, authorized: Bool = true, onboarded: Bool = true,
                   showing: Bool = false, session: Bool = false, recoverable: Bool = false) -> Bool {
            UnderwaterAutoMount.shouldMountDiveView(
                waterLockOn: lock, submerged: submerged, authorized: authorized, onboarded: onboarded,
                isPro: P.permits(.underwaterAutoMount, waterSignal: lock || submerged, entitled: entitled),
                diveViewShowing: showing, sessionActive: session, recoverableSession: recoverable)
        }
        for lock in [false, true] {
            for submerged in [false, true] {
                for entitled in [false, true] {
                    XCTAssertEqual(mount(lock: lock, submerged: submerged, entitled: entitled), lock || submerged,
                                   "잠금 \(lock) · 수몰 \(submerged) · 권한 \(entitled): 물속 마운트가 권한에 좌우된다(오너 추가 결정 2 #2)")
                    guard lock || submerged else { continue }
                    XCTAssertFalse(mount(lock: lock, submerged: submerged, entitled: entitled, authorized: false),
                                   "인증 게이트가 물속이라고 열렸다 — 바꾼 것은 권한 입력뿐이다")
                    XCTAssertFalse(mount(lock: lock, submerged: submerged, entitled: entitled, onboarded: false),
                                   "온보딩 게이트가 물속이라고 열렸다 — 바꾼 것은 권한 입력뿐이다")
                    XCTAssertFalse(mount(lock: lock, submerged: submerged, entitled: entitled, showing: true))
                    XCTAssertFalse(mount(lock: lock, submerged: submerged, entitled: entitled, session: true))
                    XCTAssertFalse(mount(lock: lock, submerged: submerged, entitled: entitled, recoverable: true))
                }
            }
        }
        // 앱이 남긴 잠금(다이브 화면이 잠긴 채 닫힌 뒤)은 권한과 무관하게 여전히 물 신호가 아니다 — 워터락 규칙 불변.
        for entitled in [false, true] {
            let lock = UnderwaterAutoMount.lockSignal(waterLockOn: true, suppressedSinceExit: true)
            XCTAssertFalse(mount(lock: lock.counts, submerged: false, entitled: entitled), "앱이 남긴 잠금으로 마운트했다")
        }
        // 스쿠버 마운트의 Ready 요청은 권한 입력이 없다 — 권한이 없어도 Ready 깊이 자동 시작 경로가 무장된다.
        XCTAssertTrue(UnderwaterAutoMount.mountRequestsReady(isScuba: true))
    }

    // MARK: - 배선

    /// 런처의 네 진입점이 각자 자기 경로로 판정을 거친다. 날것의 권한 가드(`guard connectivity.effectiveIsPro else {`)는 남지 않는다.
    func testTheLauncherWiresEachEntryPointThroughThePolicyWithItsOwnPath() throws {
        let root = compact(try source("watch Watch App/WatchRootView.swift"))
        XCTAssertEqual(occurrences("guard connectivity.effectiveIsPro else {", in: root), 0,
                       "판정을 거치지 않는 권한 가드가 남았다 — 물속 여부와 무관하게 막는다")
        XCTAssertEqual(occurrences("DiveStartEntitlementPolicy.permits(", in: root), 4, "진입점 네 곳 — 각 한 번")

        let mount = try slice(root, from: "private func mountDiveViewIfUnderwater(reason: String, submerged: Bool = false) {",
                              to: "private let primaryCardHeight")
        XCTAssertTrue(mount.contains("isPro: DiveStartEntitlementPolicy.permits(.underwaterAutoMount, waterSignal: lock.counts || submerged, entitled: connectivity.effectiveIsPro),"),
                      "물속 자동 마운트의 권한 입력이 판정(.underwaterAutoMount)을 거치지 않는다")
        XCTAssertFalse(mount.contains("isPro: connectivity.effectiveIsPro"),
                       "물속 자동 마운트가 권한을 그대로 요구한다 — 권한 없는 워치가 물속에서 런처를 띄운다(오너 추가 결정 2 #2 위반)")
        // 동결된 나머지 입력은 그대로다.
        XCTAssertTrue(mount.contains("waterLockOn: lock.counts, submerged: submerged, authorized: isAuthorized, onboarded: settingsManager.hasCompletedOnboarding,"),
                      "물 신호·인증·온보딩 입력이 바뀌었다 — 바꿔도 되는 것은 권한 입력뿐이다")
        XCTAssertTrue(mount.contains("diveViewShowing: showDiveMainView, sessionActive: settingsManager.isDivingActive, recoverableSession: hasRecoverableDiveSession) else { return }"))

        let force = try slice(root, from: ".onReceive(NotificationCenter.default.publisher(for: .ForceDiveStart)) { _ in",
                              to: ".onReceive(NotificationCenter.default.publisher(for: .DiveStateChanged))")
        let proGuard = "guard DiveStartEntitlementPolicy.permits(.actionButtonOrIntent, waterSignal: launcherWaterSignal, entitled: connectivity.effectiveIsPro) else {"
        XCTAssertTrue(force.contains(proGuard), "액션 버튼·인텐트가 물 신호를 보는 판정(.actionButtonOrIntent)을 거치지 않는다")
        let viewGuard = try XCTUnwrap(force.range(of: "guard !showDiveMainView && !settingsManager.isDivingActive else { return }"))
        let authGuard = try XCTUnwrap(force.range(of: "guard isAuthorized else {"))
        let pro = try XCTUnwrap(force.range(of: proGuard))
        let arm = try XCTUnwrap(force.range(of: "UserDefaults.standard.set(true, forKey: \"LaunchInReadyMode\")"))
        XCTAssertLessThan(viewGuard.lowerBound, pro.lowerBound, "다이브 화면이 떠 있을 때 권한 배너가 덮는다")
        XCTAssertLessThan(authGuard.lowerBound, pro.lowerBound, "인증 게이트가 권한 판정 뒤로 갔다")
        XCTAssertLessThan(pro.lowerBound, arm.lowerBound, "권한 판정보다 먼저 Ready를 무장한다")
        XCTAssertFalse(force.contains("pendingUnderwaterReadyArm"),
                       "액션 버튼이 켠 Ready를 '앱이 켠 Ready'로 표시한다 — 물속 해제 규칙이 바뀐다(워터락 동결)")

        let card = try slice(root, from: "private var availableStartDiveCard: some View {", to: "ZStack(alignment: .bottomLeading) {")
        XCTAssertTrue(card.contains("guard DiveStartEntitlementPolicy.permits(.launcherStartCard, waterSignal: launcherWaterSignal, entitled: connectivity.effectiveIsPro) else {"),
                      "START 카드가 유료 경로(.launcherStartCard)로 판정되지 않는다")
        let logbook = try slice(root, from: "NavigationLink(destination: WatchLogbookView(onStartDive: {", to: "menuRow(")
        XCTAssertTrue(logbook.contains("guard DiveStartEntitlementPolicy.permits(.logbookStart, waterSignal: launcherWaterSignal, entitled: connectivity.effectiveIsPro) else {"),
                      "로그북 시작이 유료 경로(.logbookStart)로 판정되지 않는다")
    }

    /// 액션 버튼의 물 신호는 물속 마운트와 같은 정의이고(OS 워터락 → lockSignal, 앱이 남긴 잠금 제외), 억제 상태를 바꾸지 않는다.
    func testTheLauncherWaterSignalMatchesTheMountDefinitionAndIsReadOnly() throws {
        let root = compact(try source("watch Watch App/WatchRootView.swift"))
        let signal = try slice(root, from: "private var launcherWaterSignal: Bool {", to: "private var isAuthorized: Bool {")
        XCTAssertTrue(signal.contains("let waterLockOn = WKInterfaceDevice.current().isWaterLockEnabled"),
                      "물 신호가 OS 워터락(단일 권위)이 아니다 — 앱 플래그는 사용자 조작 없이도 바뀐다")
        XCTAssertTrue(signal.contains("return UnderwaterAutoMount.lockSignal(waterLockOn: waterLockOn, suppressedSinceExit: lockOnlyMountSuppressed).counts"),
                      "앱이 남긴 잠금을 걸러 내지 않는다 — 물속 마운트와 정의가 갈린다")
        XCTAssertFalse(signal.contains("lockOnlyMountSuppressed ="), "권한 판정용 읽기가 잠금 억제 상태를 바꾼다(워터락 동결 영역)")
        XCTAssertFalse(signal.contains("isWaterLockActive"), "앱 워터락 플래그를 물 신호로 읽는다")
        // 억제 상태의 쓰기는 종전 세 곳(+ 선언)뿐이다.
        XCTAssertEqual(occurrences("lockOnlyMountSuppressed = ", in: root), 4)
        XCTAssertTrue(root.contains("@State private var lockOnlyMountSuppressed = false"))
        XCTAssertTrue(root.contains("lockOnlyMountSuppressed = lock.stillSuppressed"))
        XCTAssertTrue(root.contains("if WKInterfaceDevice.current().isWaterLockEnabled { lockOnlyMountSuppressed = true }"))
        XCTAssertTrue(root.contains("if phase == .background { lockOnlyMountSuppressed = false }"))
    }

    /// 런처 너머는 권한을 읽지 않는다 — 한 번 마운트된 다이브 화면에서 Ready 깊이 자동 시작·idle FSM·경보·로그가 권한과 무관하게 돈다.
    ///   권한 토큰은 허용 목록 파일(런처·권한 모델·연결 관리자·인증 게이트 화면·이 판정)에만 있어야 한다.
    func testNothingPastTheLauncherReadsTheEntitlement() throws {
        let appDir = repoRoot().appendingPathComponent("watch Watch App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: appDir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let names = Set(files.map { $0.lastPathComponent })
        XCTAssertGreaterThan(files.count, 50, "워치 소스를 찾지 못했다 — 검사가 빈 목록으로 통과하면 안 된다")
        for inWater in ["DiveMainView.swift", "DiveSessionController.swift", "AlarmEngine.swift", "DiveLogStore.swift",
                        "DiveSensorManager.swift", "FreediveStateEngine.swift", "UnderwaterAutoMount.swift", "ScubaSurfaceEndPolicy.swift"] {
            XCTAssertTrue(names.contains(inWater), "\(inWater)를 찾지 못했다 — 검사가 그 파일을 보지 않고 통과한다")
        }
        let allowed: Set<String> = ["WatchRootView.swift", "WatchConnectivityManager.swift", "WatchEntitlement.swift",
                                    "WatchEntitlementStore.swift", "WatchAuthGateView.swift", "DiveStartEntitlementPolicy.swift"]
        let tokens = ["effectiveIsPro", "newDiveAccess", "permitsNewDive", "isProOnPhone", "DiveStartEntitlementPolicy",
                      "WatchEntitlementPolicy", "entitlementRecord", "EntitlementGate"]
        var offenders: [String] = []
        for url in files where !allowed.contains(url.lastPathComponent) {
            let src = compact(try String(contentsOf: url, encoding: .utf8))
            for t in tokens where src.contains(t) {
                offenders.append("\(url.lastPathComponent): \(t)")
            }
        }
        XCTAssertEqual(offenders, [], "런처 너머(다이브 화면·엔진·로그)가 권한을 읽는다 — 물속 다이브가 권한으로 막힐 수 있다")
    }

    /// 알려진 한계를 현행대로 고정한다(2.2 통합 w2 비평 반영, 오너에게 보고): 물 신호의 단일 권위가 OS 워터락이라, 권한이 없는 사용자가
    ///   갑판에서 워터락을 켜면 물속 마운트(계기 + 앱이 켠 Ready)와 잠긴 액션 버튼이 권한 없이 열린다. 결과는 안전 방향이다.
    ///   권한 판정에만 CM 수몰·수심 증거를 더 요구하면 런처에서는 CM이 돌지 않으므로 '워터락만 있는 물속 깨어남'이 다시 런처가 된다 —
    ///   추가 결정 2 #2가 없앤 결함이다. 이 테스트가 실패했다면 그 틈을 닫으려 한 것이다: 오너 결정 없이 바꾸지 않는다.
    func testADeckWaterLockCountsAsWaterByDesignAndTheSignalAsksForNoOtherEvidence() throws {
        // 판정: 앱이 남기지 않은 OS 잠금 하나면 물 신호다(수심·CM 증거 없이).
        let deckLock = UnderwaterAutoMount.lockSignal(waterLockOn: true, suppressedSinceExit: false)
        XCTAssertTrue(deckLock.counts, "OS 워터락이 물 신호가 아니다 — 워터락만 있는 물속 깨어남이 런처로 돌아간다")
        XCTAssertTrue(P.permits(.actionButtonOrIntent, waterSignal: deckLock.counts, entitled: false),
                      "잠긴 채 누른 액션 버튼이 권한을 요구한다 — 물속에서 누른 버튼이 'Pro 필요' 배너를 띄운다")
        XCTAssertTrue(UnderwaterAutoMount.shouldMountDiveView(
            waterLockOn: deckLock.counts, submerged: false, authorized: true, onboarded: true,
            isPro: P.permits(.underwaterAutoMount, waterSignal: deckLock.counts, entitled: false),
            diveViewShowing: false, sessionActive: false, recoverableSession: false),
                      "잠금만 있고 CM 수몰 알림이 없는 깨어남이 권한 때문에 런처로 간다")
        XCTAssertTrue(UnderwaterAutoMount.mountRequestsReady(isScuba: true))
        // 탭 경로는 잠금과 무관하게 유료다 — 그 경로들은 이 한계에 포함되지 않는다.
        XCTAssertFalse(P.permits(.launcherStartCard, waterSignal: deckLock.counts, entitled: false))
        XCTAssertFalse(P.permits(.logbookStart, waterSignal: deckLock.counts, entitled: false))

        // 배선: 런처의 물 신호 본문은 lockSignal 하나다 — 다른 증거(CM·수심·기기)를 덧붙이지 않는다. 문자 그대로 비교한다.
        let root = compact(try source("watch Watch App/WatchRootView.swift"))
        let body = try slice(root, from: "private var launcherWaterSignal: Bool {", to: "private var isAuthorized: Bool {")
            .trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(body,
                       "#if os(watchOS) let waterLockOn = WKInterfaceDevice.current().isWaterLockEnabled #else let waterLockOn = false #endif return UnderwaterAutoMount.lockSignal(waterLockOn: waterLockOn, suppressedSinceExit: lockOnlyMountSuppressed).counts }",
                       "런처의 물 신호가 OS 워터락(lockSignal) 외의 조건을 묻는다 — 갑판 워터락 틈을 닫으려는 변경이면 오너 결정이 필요하다(물속 깨어남이 런처로 돌아갈 수 있다)")
    }
}
