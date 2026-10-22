//
//  CloudSyncHonestyTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 동기화 표시가 실제 결과와 일치해야 한다.
//
//  C1  saveLogs 디바운스 업로드가 로그만 throwing 변형을 쓰고 **삭제 툼스톤 두 건은 에러를 삼키는**
//      변형을 쓴 뒤, 바로 다음 줄에서 cloudSyncStatus를 .failed/.offline → .succeeded로 승격했다.
//      즉 사용자가 지운 다이브가 클라우드에 그대로 남아 있는데도 홈 화면이 '동기화됨'을 표시했다 —
//      같은 블록의 주석이 막으려던 '거짓 백업 착시'와 정면으로 어긋난다.
//  C2  isRestoringFromiCloud를 끄는 defer가 함수 최상단에 있어 **어느 지점에서 return하든** 실행됐다.
//      그런데 조기 return 두 개(`!isPreparingCloudSync` 가드, 30초 throttle)는 '다른 호출이 이미
//      복원 중'이라는 뜻이라, 두 번째 호출이 첫 번째가 켜 둔 오버레이를 꺼 버렸다.
//      prepareCloudSync는 실제로 세 경로에서 거의 동시에 호출된다.
//  C3  addDiveLog 머지의 탱크 게이트가 기본 생성자 TankConfig()를 걸러내지 못해,
//      **저장돼 있던 실제 에어 탱크 설정이 기본값(12L)으로 교체**됐다. 나이트록스만 보호되고
//      가장 흔한 에어 다이브가 무방비였다.
//

import XCTest
@testable import DiveComputer

final class CloudSyncHonestyTests: XCTestCase {

    private func vmSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/iPhoneDiveViewModel.swift"),
                          encoding: .utf8)
    }

    /// C1. 성공 승격 앞의 툼스톤 동기화가 throwing이어야 한다.
    func testC1_tombstoneFailureBlocksSuccessPromotion() throws {
        let src = try vmSource()
        guard let r = src.range(of: "try await CloudKitManager.shared.syncDiveLogsThrowing(logSnapshot)") else {
            return XCTFail("디바운스 업로드 블록을 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(1800))
        XCTAssertTrue(block.contains("syncDiveLogDeletionMarkersThrowing(logMarkerSnapshot)"),
                      "로그 삭제 툼스톤이 여전히 에러를 삼킨다 — 지운 다이브가 클라우드에 남았는데 '동기화됨'이 뜬다")
        XCTAssertTrue(block.contains("syncDiveReportDeletionMarkersThrowing(reportMarkerSnapshot)"),
                      "리포트 삭제 툼스톤이 여전히 에러를 삼킨다")
        XCTAssertTrue(block.contains("case .failed, .offline: cloudSyncStatus = .succeeded"),
                      "성공 승격 지점이 사라졌다 — C1의 전제를 재검토할 것")
    }

    /// C2. 복원 오버레이는 켠 호출만 끌 수 있어야 한다.
    func testC2_restoreOverlayIsOwnedByTheCallThatShowedIt() throws {
        let src = try vmSource()
        XCTAssertTrue(src.contains("var ownsRestoreOverlay = false"),
                      "오버레이 소유권을 추적하지 않는다")
        XCTAssertTrue(src.contains("if ownsRestoreOverlay {"),
                      "defer가 소유권과 무관하게 오버레이를 끈다 — 동시 호출이 남의 오버레이를 꺼 버린다")
    }

    /// C3. 기본 TankConfig()는 '정보 없음'으로 취급해야 한다.
    func testC3_defaultTankConfigDoesNotOverwriteRealSettings() throws {
        let src = try vmSource()
        XCTAssertTrue(src.contains("let incomingTankIsDefault = log.tankConfig == TankConfig()"),
                      "기본값 판별이 없다 — 스텁의 TankConfig()가 실제 에어 설정을 덮어쓴다")
        XCTAssertFalse(src.contains("if log.tankConfig.oxygenPercent != 21 || log.tankConfig.startBar > 1 {"),
                       "OR 게이트가 남아 있다 — 기본값이 `startBar 200 > 1`로 통과한다")
        // 전제: 기본 생성자가 여전히 200bar라 옛 게이트를 통과했을 것이다.
        XCTAssertGreaterThan(TankConfig().startBar, 1.0,
                             "기본 startBar가 바뀌었다 — 결함의 근거를 재검토할 것")
        XCTAssertEqual(TankConfig().oxygenPercent, 21,
                       "기본 산소%가 바뀌었다 — 결함의 근거를 재검토할 것")
    }
}
