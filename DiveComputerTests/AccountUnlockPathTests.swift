//
//  AccountUnlockPathTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 오너 보고) — 잠금 화면에서 빠져나올 수 있어야 한다.
//
//  `.blockedUnresolvedLegacy`는 소유자 표시가 없는 자료를 만났을 때의 상태다. 자동 귀속을 막는 것은
//  옳지만, 종전에는 화면에 로그아웃 버튼 하나뿐이라 어떤 조작으로도 상태가 바뀌지 않았다 —
//  로그인하면 막히고, 로그아웃하고 다시 로그인해도 그대로다. 오너가 실제로 여기서 갇혔다.
//
//  이 상태에 빠지는 흔한 경로는 도용이 아니라 정상적인 1인 사용이다: 로그인 전에 앱을 써서 자료가
//  생겼거나, 재설치했거나, 소유권 표시가 없던 버전에서 올라온 경우. 그래서 **사람이 명시적으로
//  누르는** 귀속 경로를 열되, 이미 다른 소유자가 표시된 자료에는 절대 적용되지 않아야 한다.
//

import XCTest
@testable import DiveComputer

final class AccountUnlockPathTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suiteName = "AccountUnlockPathTests.suite"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }
    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    /// U1 — 소유자 표시가 없으면 명시적 귀속이 성공하고, 그 뒤로는 정상 진입한다.
    func testU1_explicitClaimResolvesUnownedStore() {
        let uid = "apple-user-A"
        XCTAssertNil(AccountDataOwnership.persistedOwnerToken(defaults: defaults))

        XCTAssertTrue(AccountDataOwnership.claimUnownedLegacyStore(userID: uid, defaults: defaults),
                      "소유자 표시가 없는 자료는 사용자가 선언하면 귀속되어야 한다")

        // 귀속 후에는 같은 계정이 정상 통과한다 — 잠금이 풀렸다는 뜻.
        let decision = AccountDataOwnership.accessDecision(
            persistedOwner: AccountDataOwnership.persistedOwnerToken(defaults: defaults),
            signingInOwner: AccountDataOwnership.ownerToken(for: uid),
            hasLegacyPayload: true)
        XCTAssertEqual(decision, .allowExisting, "귀속 후에도 막히면 탈출 경로가 없는 것과 같다")
    }

    /// U2 — 다른 계정이 이미 소유한 자료는 이 경로로 가져올 수 없다. 이것이 가드의 본체다.
    func testU2_claimNeverStealsAnotherOwnersStore() {
        let owner = "apple-user-A", intruder = "apple-user-B"
        defaults.set(AccountDataOwnership.ownerToken(for: owner),
                     forKey: AccountDataOwnership.localOwnerKey)

        XCTAssertFalse(AccountDataOwnership.claimUnownedLegacyStore(userID: intruder, defaults: defaults),
                       "이미 소유자가 표시된 자료를 다른 계정이 가져가면 안 된다")
        XCTAssertEqual(AccountDataOwnership.persistedOwnerToken(defaults: defaults),
                       AccountDataOwnership.ownerToken(for: owner),
                       "실패한 시도가 소유자 표시를 바꾸면 안 된다")

        // 침입자는 계속 막힌다.
        XCTAssertEqual(AccountDataOwnership.accessDecision(
            persistedOwner: AccountDataOwnership.persistedOwnerToken(defaults: defaults),
            signingInOwner: AccountDataOwnership.ownerToken(for: intruder),
            hasLegacyPayload: true), .blockedByDifferentOwner)
    }

    /// U3 — 잠금 상태의 전수 확인: 소유자 표시가 없는 경우에만 귀속 가능.
    func testU3_exhaustive_claimOnlyWhenUnowned() {
        for hasOwner in [false, true] {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            let d = UserDefaults(suiteName: suiteName)!
            if hasOwner {
                d.set(AccountDataOwnership.ownerToken(for: "someone-else"),
                      forKey: AccountDataOwnership.localOwnerKey)
            }
            let claimed = AccountDataOwnership.claimUnownedLegacyStore(userID: "me", defaults: d)
            XCTAssertEqual(claimed, !hasOwner,
                           "소유자 표시 유무(\(hasOwner))에 따라 귀속 가능 여부가 정해져야 한다")
        }
    }
}
