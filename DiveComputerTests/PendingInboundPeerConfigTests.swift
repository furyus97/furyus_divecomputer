//
//  PendingInboundPeerConfigTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 데이터 게이트가 닫힌 동안 도착한 워치 설정·탱크를 버리면 안 된다.
//
//  WatchConnectivityManager는 payload를 receivedSettings/receivedTankConfig에 넘긴 **직후**
//  markPeerPayloadApplied()로 신선도 기준선(peerPayloadAppliedAt_*)을 무조건 전진시킨다.
//  그런데 이 값을 실제로 적용하는 유일한 소비자인 iPhoneDiveViewModel의 Combine sink는
//  captureDataWorkContext() != nil(= dataAccessState == .ready)이 아니면 조용히 return했다.
//  @Published 대입은 willSet에서 동기 발화하므로 sink가 먼저 돌아 값을 버리고, 그 뒤에 스탬프가 찍힌다.
//  applicationContext가 같은 내용으로 재배달돼도 sentAt이 같아 shouldApplyPeerPayload가 스킵한다 —
//  **복구 경로가 없다.**
//
//  실제 흐름: 아이폰 앱이 종료된 상태에서 워치에서 나이트록스 O₂%를 21→32로 바꾸면 워치가
//  updateApplicationContext로 큐잉한다. 앱을 열면 프로세스 init에서 WCSession이 활성화돼
//  didReceiveApplicationContext가 즉시 발화하지만, AuthManager는 아직 getCredentialState 비동기
//  콜백을 기다리는 중이라 게이트가 닫혀 있다. 그 변경은 영영 아이폰에 도달하지 못한다.
//
//  다이브 로그는 pendingInboundDiveLogs.v1 영속 큐로 이미 막혀 있었는데 설정·탱크에는 없었다.
//

import XCTest
@testable import DiveComputer

final class PendingInboundPeerConfigTests: XCTestCase {

    private func viewModelSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/iPhoneDiveViewModel.swift"),
                          encoding: .utf8)
    }

    /// Q1. 두 sink가 게이트 미개방 시 조용히 버리지 않아야 한다.
    func testQ1_sinksQueueInsteadOfDropping() throws {
        let src = try viewModelSource()
        XCTAssertFalse(
            src.contains("guard let self = self, self.captureDataWorkContext() != nil else { return }"),
            "설정/탱크 sink가 게이트 미개방 시 payload를 그대로 버린다 — "
            + "WCM이 이미 신선도 스탬프를 전진시켰으므로 재배달도 스킵돼 영구 유실이다")
        XCTAssertTrue(src.contains("persistPendingInbound(settings, forKey: Self.pendingInboundSettingsKey)"),
                      "설정이 보관되지 않는다")
        XCTAssertTrue(src.contains("persistPendingInbound(tankConfig, forKey: Self.pendingInboundTankKey)"),
                      "탱크 설정이 보관되지 않는다")
    }

    /// Q2. 보관된 값이 접근 활성 직후 재투입되어야 한다.
    func testQ2_queuedPayloadsAreDrainedWhenAccessOpens() throws {
        let src = try viewModelSource()
        XCTAssertTrue(src.contains("drainPendingInboundPeerConfig()"),
                      "배수 호출이 없다 — 보관만 하고 영영 적용되지 않는다")
        // 로그 배수와 같은 함수 안에서 돌아야 한다(접근 활성 직후).
        guard let drainLogs = src.range(of: "drainPendingInboundLogs()"),
              let drainCfg = src.range(of: "drainPendingInboundPeerConfig()") else {
            return XCTFail("배수 호출부를 찾지 못했다")
        }
        XCTAssertLessThan(src.distance(from: src.startIndex, to: drainLogs.lowerBound),
                          src.distance(from: src.startIndex, to: drainCfg.lowerBound),
                          "설정 배수가 로그 배수보다 앞에 있다 — 같은 활성 시점 블록에 두는 것이 계약이다")
    }

    /// Q3. 새 큐 키가 '계정 삭제·소유권'이 아는 단일 소스 목록에 들어가야 한다.
    ///     (CLAUDE.md의 반복 결함: 목록에 빠진 키가 계정 전환 후 이전 사용자 데이터로 남는다.)
    func testQ3_newKeysAreInTheSingleSourceList() {
        for key in ["pendingInboundSettings.v1", "pendingInboundTankConfig.v1"] {
            XCTAssertTrue(iPhoneDiveViewModel.pendingInboundQueueKeys.contains(key),
                          "\(key)가 pendingInboundQueueKeys에 없다 — 계정 삭제 시 이전 사용자의 "
                          + "설정·가스가 남아 다음 사용자에게 재투입된다")
        }
    }

    /// Q3b. **'단일 소스'가 실제로 소비되어야 한다.**
    ///
    /// v2.0 (2026-09, 감사 2라운드 — 누락 비평이 잡아낸 자기 결함): Q3만으로는 아무것도 보장하지 못했다.
    ///   pendingInboundQueueKeys는 선언만 있고 **프로덕션 소비자가 0개**였고, 실제로 키를 지우는 목록
    ///   두 개(AuthManager의 hasLegacyLocalPayload / 계정 삭제 wipe)는 손으로 적힌 리터럴이라
    ///   새 키가 어디에도 들어가지 않았다. 그런데 Q3은 그 미사용 목록만 읽었으므로 통과했다 —
    ///   테스트가 거짓 확신을 준 셈이다. 이제 소비 자체를 고정한다.
    func testQ3b_theRealPurgeListsActuallyConsumeTheSingleSource() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let auth = try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/AuthManager.swift"),
                              encoding: .utf8)
        let uses = auth.components(separatedBy: "+ iPhoneDiveViewModel.pendingInboundQueueKeys").count - 1
        XCTAssertEqual(uses, 2,
            "AuthManager의 두 목록(hasLegacyLocalPayload / 계정 삭제 wipe)이 단일 소스를 소비하지 않는다 "
            + "— 실제 소비 \(uses)곳. 손으로 나열하면 새 큐를 추가할 때 한쪽만 갱신되는 사고가 반복된다.")
        XCTAssertFalse(auth.contains("\"pendingInboundDiveLogs.v1\""),
            "AuthManager에 손으로 적힌 pendingInbound 리터럴이 남아 있다 — 단일 소스와 갈라진다")
    }

    /// Q4. 재투입이 워치로 되돌아 전송되지 않아야 한다(피드백 루프 방지).
    func testQ4_drainSuppressesEchoBackToWatch() throws {
        let src = try viewModelSource()
        guard let r = src.range(of: "private func drainPendingInboundPeerConfig()") else {
            return XCTFail("배수 함수를 찾지 못했다")
        }
        let body = String(src[r.upperBound...].prefix(1600))
        XCTAssertTrue(body.contains("isReceivingFromPeer = true"),
                      "재투입이 isReceivingFromPeer를 세우지 않는다 — 워치로 되돌림 전송이 발생한다")
        XCTAssertTrue(body.contains("isReceivingFromPeer = false"),
                      "재투입 뒤 플래그가 해제되지 않는다 — 이후 사용자의 아이폰 변경이 워치로 가지 않는다")
    }
}
