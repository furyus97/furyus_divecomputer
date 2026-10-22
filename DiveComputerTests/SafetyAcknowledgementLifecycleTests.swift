//
//  SafetyAcknowledgementLifecycleTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 출시 전 감사) — 안전 고지 동의의 수명.
//
//  종전 상태: `acceptedSafetyDisclaimerVersion` 정수 하나가 전부였고, 저장소 어디에서도
//  지워지지 않았다(계정 삭제·원격 와이프·최초 실행 퍼지 세 목록 모두 누락). 사용자 신원과도
//  무관해, **계정을 삭제하고 다른 Apple ID로 로그인한 사람이 안전·면책 문서를 한 번도 보지 않은 채**
//  앱 전체에 들어갔다. 고지 버전이 오르면 다시 묻는다는 계약만 지켜지고 있었다.
//
//  아래는 요구된 10단계 시나리오를 그대로 순서대로 따라간다.
//

import XCTest
@testable import DiveComputer

final class SafetyAcknowledgementLifecycleTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suiteName = "SafetyAcknowledgementLifecycleTests.suite"
    private let userA = "000123.aaaaaaaaaaaaaaaa.1111"
    private let userB = "000456.bbbbbbbbbbbbbbbb.2222"
    private let v = AppConfig.currentSafetyDisclaimerVersion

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

    private func accepted(_ userID: String?, version: Int? = nil) -> Bool {
        SafetyAcknowledgementStore.isAccepted(userID: userID,
                                              currentVersion: version ?? v,
                                              defaults: defaults)
    }

    // MARK: - 요구된 10단계 시나리오

    func testScenario_acceptDeleteRelogVersionBump() {
        // 1. 사용자 A가 안전고지에 동의한다(로그인 상태).
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)

        // 2~3. 앱 재실행 — 저장소만 다시 읽는다. A는 그대로 동의 유지.
        XCTAssertTrue(accepted(userA), "재실행 후 A의 동의가 사라졌다")

        // 4. A 계정 삭제 → 동의 기록 제거.
        SafetyAcknowledgementStore.clear(defaults: defaults)

        // 5~6. 초기 상태 진입: 기존 동의가 존재하지 않아야 한다.
        XCTAssertNil(SafetyAcknowledgementStore.load(defaults: defaults),
                     "계정 삭제 후에도 동의 기록이 남아 있다")
        XCTAssertFalse(accepted(nil), "삭제 후 로그아웃 상태인데 '동의됨'으로 판정된다")
        XCTAssertFalse(accepted(userA), "삭제 후 같은 계정에도 동의가 남아 있다")

        // 7~8. 사용자 B 로그인 — A의 동의를 승계하지 않아야 한다.
        XCTAssertFalse(accepted(userB), "B가 A의 동의를 승계했다")

        // (승계 방지는 '삭제됐을 때'만이 아니라 '남아 있을 때'도 성립해야 한다.)
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        XCTAssertFalse(accepted(userB), "A의 동의가 남아 있는 기기에서 B가 그대로 통과했다")

        // 9~10. 고지 버전 증가 → 기존 사용자도 다시 동의를 요구받는다.
        XCTAssertTrue(accepted(userA), "전제 확인: 이 시점에는 A가 동의 상태여야 한다")
        XCTAssertFalse(accepted(userA, version: v + 1), "고지 버전이 올랐는데 재동의를 요구하지 않는다")
    }

    // MARK: - 신원 변경 처리(reconcile)

    /// 다른 계정이 로그인하면 기록 자체를 지운다 — 판정만 false가 아니라 잔재도 남기지 않는다.
    func testReconcileClearsAnotherUsersAcknowledgement() {
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        let cleared = SafetyAcknowledgementStore.reconcile(withUserID: userB, defaults: defaults)
        XCTAssertTrue(cleared, "다른 계정 로그인인데 기록을 지우지 않았다")
        XCTAssertNil(SafetyAcknowledgementStore.load(defaults: defaults))
        XCTAssertFalse(accepted(userB))
    }

    /// 같은 계정이 다시 로그인하면 아무것도 지우지 않는다(불필요한 재프롬프트 금지).
    func testReconcileKeepsSameUsersAcknowledgement() {
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        XCTAssertFalse(SafetyAcknowledgementStore.reconcile(withUserID: userA, defaults: defaults))
        XCTAssertTrue(accepted(userA))
    }

    /// 안전 고지는 로그인보다 **앞선** 게이트라, 동의 시점에 사용자가 없을 수 있다.
    /// 그 기록은 주인이 없고, 첫 로그인에서 그 사용자에게 귀속된다.
    func testUnownedAcknowledgementBindsToFirstUser() {
        SafetyAcknowledgementStore.record(userID: nil, version: v, defaults: defaults)
        XCTAssertTrue(accepted(nil), "로그인 전 동의가 즉시 무효가 되면 첫 실행에서 무한 재고지가 된다")

        XCTAssertFalse(SafetyAcknowledgementStore.reconcile(withUserID: userA, defaults: defaults))
        XCTAssertEqual(SafetyAcknowledgementStore.load(defaults: defaults)?.userID, userA,
                       "첫 로그인에서 동의가 그 사용자에게 귀속되지 않았다")

        // 귀속된 뒤에는 다른 계정이 승계하지 못한다.
        XCTAssertFalse(accepted(userB))
    }

    /// 로그아웃은 기존 정책대로 기록을 보존한다 — 같은 사람이 다시 로그인할 때 다시 묻지 않는다.
    func testSignOutDoesNotRevokeAcknowledgement() {
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        XCTAssertTrue(accepted(nil), "로그아웃 상태에서 기기 기록이 무효가 됐다")
        XCTAssertTrue(accepted(userA))
    }

    // MARK: - 마이그레이션(기존 사용자를 다시 묻지 않기)

    func testMigrationFromLegacyVersionKey() {
        defaults.set(v, forKey: SafetyAcknowledgementStore.legacyVersionKey)
        SafetyAcknowledgementStore.migrateLegacyIfNeeded(defaults: defaults)
        XCTAssertTrue(accepted(nil), "기존 동의자가 업데이트 후 다시 고지를 받는다")
        XCTAssertNil(SafetyAcknowledgementStore.load(defaults: defaults)?.userID,
                     "승격된 기록은 주인이 없어야 첫 로그인에서 귀속된다")
        XCTAssertNil(defaults.object(forKey: SafetyAcknowledgementStore.legacyVersionKey),
                     "레거시 키가 남아 있으면 마이그레이션이 다시 돈다")
    }

    func testMigrationFromLegacyBoolPromotesToVersionOne() {
        defaults.set(true, forKey: SafetyAcknowledgementStore.legacyBoolKey)
        SafetyAcknowledgementStore.migrateLegacyIfNeeded(defaults: defaults)
        XCTAssertEqual(SafetyAcknowledgementStore.load(defaults: defaults)?.noticeVersion, 1)
        // v1 동의자는 현재 v2 고지를 아직 못 봤다 — 재고지 대상이어야 한다(기존 동작과 동일).
        XCTAssertFalse(accepted(nil), "v1 동의자가 v2 고지를 건너뛴다")
    }

    func testMigrationDoesNotOverwriteExistingRecord() {
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        defaults.set(1, forKey: SafetyAcknowledgementStore.legacyVersionKey)
        SafetyAcknowledgementStore.migrateLegacyIfNeeded(defaults: defaults)
        XCTAssertEqual(SafetyAcknowledgementStore.load(defaults: defaults)?.userID, userA)
        XCTAssertEqual(SafetyAcknowledgementStore.load(defaults: defaults)?.noticeVersion, v)
    }

    func testFreshInstallRequiresAcknowledgement() {
        SafetyAcknowledgementStore.migrateLegacyIfNeeded(defaults: defaults)
        XCTAssertNil(SafetyAcknowledgementStore.load(defaults: defaults))
        XCTAssertFalse(accepted(nil))
    }

    // MARK: - 삭제 경로가 실제로 이 키를 지우는가(소스 계약)

    private func source(_ rel: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    /// iOS 계정 삭제가 동의 기록을 지운다. 키는 손으로 나열하지 않고 소유자에서 받아야 한다.
    func testAccountDeletionPurgesAcknowledgement() throws {
        let src = try source("DiveComputer/AuthManager.swift")
        guard let r = src.range(of: "func deleteAccount") else { return XCTFail("deleteAccount를 찾지 못했다") }
        // 2.2 통합: 검사 범위는 deleteAccount 본문 전체(바로 다음 선언 deleteDiveLogFiles 앞까지)다. 종전의 고정
        //   6000자 창은 함수 범위가 아니라 주석 길이를 쟀다 — 레인 F(다이버 카드 사진)와 레인 A(가져온 다이브)가 각자
        //   CloudKit 뒤·키 목록 앞에 로컬 정리 블록을 넣자(두 레인 테스트가 그 인라인 자리를 고정한다) 루프가 창 밖으로 밀렸다.
        //   단언하는 두 문자열은 그대로다.
        guard let end = src.range(of: "static func deleteDiveLogFiles", range: r.upperBound..<src.endIndex) else {
            return XCTFail("deleteAccount 다음 선언(deleteDiveLogFiles)을 찾지 못했다 — 범위 기준을 다시 잡을 것")
        }
        let block = String(src[r.lowerBound..<end.lowerBound])
        XCTAssertTrue(block.contains("+ SafetyAcknowledgementStore.allKeys"),
                      "계정 삭제가 안전 고지 동의를 지우지 않는다 — 다음 사용자가 고지를 보지 않는다")
        XCTAssertTrue(block.contains("for key in keysToRemove"),
                      "삭제 루프가 사라졌다면 이 계약의 전제를 재검토할 것")
    }

    /// 모든 형식(현재 키 + 레거시 둘)이 삭제 대상이어야 한다 — 하나만 지우면 마이그레이션이 되살린다.
    func testAllKeysCoversEveryStoredForm() {
        XCTAssertEqual(Set(SafetyAcknowledgementStore.allKeys),
                       ["safetyAcknowledgement.v1", "acceptedSafetyDisclaimerVersion", "hasAcceptedDisclaimer"],
                       "동의 상태를 담는 키 목록이 달라졌다 — 삭제 경로도 함께 검토할 것")

        defaults.set(1, forKey: SafetyAcknowledgementStore.legacyVersionKey)
        defaults.set(true, forKey: SafetyAcknowledgementStore.legacyBoolKey)
        SafetyAcknowledgementStore.record(userID: userA, version: v, defaults: defaults)
        SafetyAcknowledgementStore.clear(defaults: defaults)
        for key in SafetyAcknowledgementStore.allKeys {
            XCTAssertNil(defaults.object(forKey: key), "\(key)가 남았다")
        }
        SafetyAcknowledgementStore.migrateLegacyIfNeeded(defaults: defaults)
        XCTAssertFalse(accepted(nil), "레거시 잔재가 마이그레이션으로 동의를 되살렸다")
    }

    /// 게이트 화면이 새 저장소를 쓰고, 옛 @AppStorage 경로가 남아 있지 않아야 한다.
    func testRootViewUsesScopedStore() throws {
        let src = try source("DiveComputer/ContentView.swift")
        XCTAssertFalse(src.contains("@AppStorage(\"acceptedSafetyDisclaimerVersion\")"),
                       "옛 기기 전역 정수 바인딩이 남아 있다")
        XCTAssertTrue(src.contains("SafetyAcknowledgementStore.migrateLegacyIfNeeded()"),
                      "기존 동의자 승격이 없다 — 업데이트 직후 전원이 다시 고지를 받는다")
        XCTAssertTrue(src.contains("SafetyAcknowledgementStore.reconcile(withUserID: userID)"),
                      "신원 변경 시 동의를 정리하지 않는다")
        XCTAssertTrue(src.contains("SafetyAcknowledgementStore.record(userID: authManager.userIdentifier,"),
                      "동의 기록에 사용자가 실리지 않는다")
        XCTAssertTrue(src.contains("private func evaluateSafetyGate()"),
                      "게이트 재평가 지점이 없다 — 신원이 바뀌어도 고지가 다시 뜨지 않는다")
    }
}
