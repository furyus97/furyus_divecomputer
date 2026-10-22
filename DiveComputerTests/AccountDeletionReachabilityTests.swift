//
//  AccountDeletionReachabilityTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 계정 삭제는 앱 안에서 항상 도달 가능해야 한다 (Apple 5.1.1(v)).
//
//  AccountDeletionView의 진입점은 SettingsView 한 곳뿐이고, 그 화면은 ContentView 탭 구조 안에 있다.
//  그런데 `.notSubscribed`(구독 이력 없는 신규)는 **dismiss 불가** 페이월에 갇혀 ContentView에
//  도달하지 못한다. 페이월의 유일한 탈출구는 로그아웃인데, 로그아웃은 삭제가 아니다 —
//  Keychain의 userIdentifier만 지워질 뿐 CloudKit 레코드·UserProfile·인증 서버의 refresh_token은 남는다.
//  즉 Sign in with Apple로 계정을 만든 뒤 구독하지 않은 사용자는 앱 안에서 계정을 삭제할 방법이 없었다.
//
//  ⚠️ 지금 당장 심사에서 걸리지는 않는다: PromoConfig.promoFreeUntil(2027-01-01 UTC)까지 무료 프로모라
//  status가 .active로 강제돼 이 페이월 분기가 도달 불가다. 그래서 **날짜만으로 활성화되는 시한폭탄**이고,
//  PromoConfig 주석이 안내하는 '한 줄 되돌리기'(promoFreeUntil을 과거로)를 수행하는 순간 함께 열린다.
//  이 테스트는 그 관계까지 함께 고정한다 — 프로모를 끄더라도 삭제 경로는 남아야 한다.
//

import XCTest
@testable import DiveComputer

final class AccountDeletionReachabilityTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// A1. 강제 페이월이 계정 삭제 진입점을 갖는다.
    func testA1_forcedPaywallExposesAccountDeletion() throws {
        let paywall = try source("DiveComputer/PaywallView.swift")
        XCTAssertTrue(paywall.contains("AccountDeletionView(viewModel: deletionVM)"),
                      "강제 페이월에서 계정 삭제로 갈 수 없다 — Apple 5.1.1(v) 위반")
        XCTAssertTrue(paywall.contains("if onClose == nil, let deletionVM = accountDeletionViewModel {"),
                      "삭제 진입점의 표시 조건이 '강제 페이월일 때'가 아니다")
    }

    /// A2. 로그인한 모든 사용자가 계정 삭제에 닿는다.
    /// v2.2 (2026-09-27, 오너 결정 §13 — 의도적 기대값 변경): 종전 A2는 "RootView가 강제 페이월에 삭제 뷰모델을 넘긴다"를
    ///   고정했다. 그 강제 페이월(.notSubscribed 분기)은 프로모 종료 뒤 미구매자를 자기 로그북 밖에 가둬서 없앴다 — 이제
    ///   권한 확인이 끝난 모든 상태가 메인 앱(ContentView)에 들어가고, 삭제는 그 안의 설정 화면에서 닿는다. 그래서 A2는
    ///   '강제 페이월이 없다 + 메인 앱이 유일한 착지점이다 + 설정에 삭제 진입점이 있다'를 고정한다. A1(PaywallView 자체의
    ///   삭제 진입점)은 DEBUG 캡처 훅이 강제 모드를 여전히 그리므로 그대로 둔다.
    func testA2_everySignedInUserReachesAccountDeletion() throws {
        let content = try source("DiveComputer/ContentView.swift")
        XCTAssertFalse(content.contains("accountDeletionViewModel: viewModel"),
                       "강제 페이월 분기가 되살아났다 — 그 분기에 갇힌 사용자는 메인 앱의 설정(계정 삭제)에 닿지 못했다")
        XCTAssertTrue(content.contains("} else if subscriptionManager.entitlementAccess == .unresolved {"),
                      "권한 확인이 끝난 사용자가 모두 메인 앱으로 가지 않는다")
        let settings = try source("DiveComputer/SettingsView.swift")
        XCTAssertTrue(settings.contains("AccountDeletionView(viewModel: vm)"), "메인 앱 설정에 계정 삭제 진입점이 없다")
    }

    /// A3. 페이월의 탈출구가 여전히 로그아웃뿐인지 — 이 결함의 근거이자, 삭제 링크가 필요한 이유.
    func testA3_signOutIsStillNotDeletion() throws {
        let paywall = try source("DiveComputer/PaywallView.swift")
        XCTAssertTrue(paywall.contains("authManager.signOut()"),
                      "페이월 탈출구가 바뀌었다 — A1의 전제를 재검토할 것")
        let auth = try source("DiveComputer/AuthManager.swift")
        XCTAssertTrue(auth.contains("func deleteAccount"),
                      "deleteAccount가 사라졌다 — 로그아웃과 삭제가 다른 동작이라는 전제가 바뀌었다")
    }

    /// A4. 시한폭탄 관계 고정 — 프로모 상수가 이 분기의 도달성을 좌우한다는 사실을 기록한다.
    ///     프로모를 끄는 커밋이 이 테스트를 지나가더라도, 삭제 경로(A1/A2)가 이미 있으므로 안전하다.
    func testA4_promoGateIsWhatCurrentlyHidesTheBranch() throws {
        let sm = try source("DiveComputer/SubscriptionManager.swift")
        XCTAssertTrue(sm.contains("static var isFreeActive: Bool { Date() < promoFreeUntil }"),
                      "PromoConfig의 형태가 바뀌었다 — 강제 페이월 분기의 도달성을 다시 확인할 것")
        XCTAssertTrue(sm.contains("PromoConfig.isFreeActive ? .active : .loading"),
                      "프로모가 status를 .active로 시드하지 않는다 — 강제 페이월이 지금 바로 열린다. "
                      + "A1/A2의 삭제 경로가 반드시 살아 있어야 한다")
    }
}
