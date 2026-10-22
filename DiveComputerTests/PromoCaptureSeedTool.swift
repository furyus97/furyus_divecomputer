//
//  PromoCaptureSeedTool.swift
//  DiveComputerTests
//
//  **테스트가 아니라 도구다.** App Store 6번 슬롯(홈 화면) 캡처용 시뮬레이터 시드.
//  기본적으로 건너뛴다 — 환경변수 PROMO_SEED 가 있을 때만 동작하므로 일반 테스트 실행에는 영향이 없다.
//
//  왜 테스트 타깃인가: 홈 화면은 `dataAccessState == .ready` 일 때만 로그를 읽고, 그 상태는
//  Keychain의 Sign in with Apple userIdentifier 에서 출발한다(시뮬레이터에서는 Apple ID
//  provider를 무시하고 Keychain만 신뢰 — AuthManager.checkCredentialState). Keychain 항목은
//  앱의 접근 그룹 안에서만 쓸 수 있어 외부 도구(simctl spawn 등)로는 심을 수 없다.
//  테스트 번들은 앱(호스트) 프로세스 안에서 돌아가므로 같은 Keychain·UserDefaults·컨테이너를 쓴다.
//
//  넣는 값은 전부 **시뮬레이터 로컬 픽스처**다: 합성 사용자 식별자(실제 자격증명 아님),
//  8건의 다이브 로그, 4건의 리포트. 실기기·출시 빌드와는 무관하다.
//
//  입력·게이트는 앱 컨테이너 안의 파일이다(환경변수는 호스트 앱 단위 테스트로 전달되지 않는다):
//    <Application Support>/promo-seed/logs.json
//    <Application Support>/promo-seed/reports.json
//  두 파일이 없으면 건너뛴다. screenshots/_slot6_capture.sh 가 넣고 지운다.
//

import XCTest
import Security
@testable import DiveComputer

final class PromoCaptureSeedTool: XCTestCase {

    /// 합성 사용자 식별자 — Apple이 발급한 값이 아니라 캡처 전용 고정 문자열.
    private static let syntheticUserID = "promo.capture.local.fixture"
    private static let keychainService = "dev.furyus.DiveComputer.appleID"
    private static let keychainAccount = "userIdentifier"

    /// 캡처 스크립트가 넣어 두는 시드 입력 폴더. 없으면 이 도구는 아무 일도 하지 않는다.
    private static var seedDirectory: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            .appendingPathComponent("promo-seed", isDirectory: true)
    }

    func testSeedPromoCaptureData() throws {
        guard let seedDir = Self.seedDirectory else { throw XCTSkip("Application Support 경로 없음") }
        let logsURL = seedDir.appendingPathComponent("logs.json")
        let reportsURL = seedDir.appendingPathComponent("reports.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: logsURL.path)
                          && FileManager.default.fileExists(atPath: reportsURL.path),
                          "캡처 시드 도구 — promo-seed 입력이 있을 때만 실행된다(일반 테스트 실행에서는 건너뜀)")

        let logsData = try Data(contentsOf: logsURL)
        let reportsData = try Data(contentsOf: reportsURL)

        // 넣기 전에 앱의 디코더로 검증한다 — 조용히 빈 화면이 캡처되는 것을 막는다.
        let logs = try JSONDecoder().decode([DiveLog].self, from: logsData)
        let reports = try JSONDecoder().decode([DiveReport].self, from: reportsData)
        XCTAssertFalse(logs.isEmpty, "시드 로그가 비어 있다")
        XCTAssertFalse(reports.isEmpty, "시드 리포트가 비어 있다")
        XCTAssertFalse(DiveReportPolicy.isSynthetic(reports[0]),
                       "리포트에 depthProfile이 없으면 정책상 점수가 숨겨져 홈 히어로가 비어 보인다")

        // 1) Keychain — 시뮬레이터에서 로그인 상태의 유일한 근거.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(Self.syntheticUserID.utf8)
        let status = SecItemAdd(add as CFDictionary, nil)
        XCTAssertEqual(status, errSecSuccess, "Keychain 시드 실패(status \(status))")

        // 2) 소유자 토큰 — 이 사용자가 로컬 저장소의 소유자임을 확정(claimTrustedLegacyOwnerIfNeeded와 동일 값).
        let defaults = UserDefaults.standard
        defaults.set(AccountDataOwnership.ownerToken(for: Self.syntheticUserID),
                     forKey: AccountDataOwnership.localOwnerKey)
        // 3) 재설치 감지 플래그 — 없으면 다음 실행에서 Keychain이 정리된다.
        defaults.set(true, forKey: "DiveCore.HasLaunchedBefore.v1")
        // 4) 안전 고지 — 시트가 홈을 덮지 않도록 현재 버전 + 이 사용자로 동의 기록.
        //    (v2.0부터 동의는 사용자·버전에 묶인 기록이다 — SafetyAcknowledgementStore 참조.)
        SafetyAcknowledgementStore.record(userID: Self.syntheticUserID,
                                          version: AppConfig.currentSafetyDisclaimerVersion,
                                          defaults: defaults)
        // 5) 리포트
        defaults.set(reportsData, forKey: "diveReports")
        // 6) 캡처 결정성 — 아래 두 개가 없으면 같은 명령이 매번 다른 그림을 만든다.
        //    · dc_geocodeLang: 언어가 바뀌면 relocalizeLocationsIfLanguageChanged가 모든 로그를
        //      재지오코딩해, 세트의 다른 슬롯과 맞춰 둔 위치 문자열을 지명으로 덮어쓴다.
        //      이번 언어를 미리 기록해 두면 그 경로가 조기 반환한다.
        //    · iCloudDiveLogBackupEnabled=false: 합성 소유자로는 CloudKit 동기화가 실패하고
        //      홈 툴바의 구름이 빨간 '동기화 실패'로 바뀐다. 백업을 끄면 중립(.idle) 상태가 된다.
        if let lang = try? String(contentsOf: seedDir.appendingPathComponent("lang.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
            defaults.set(String(lang.prefix(2)), forKey: "dc_geocodeLang")
        }
        defaults.set(false, forKey: "iCloudDiveLogBackupEnabled")

        // 7) 로그 파일은 **여기서 쓰지 않는다.** 이 테스트는 호스트 앱(= 캡처할 그 앱) 안에서 돌고,
        //    앱은 종료 과정에서 자기 인메모리 `logs`를 diveLogs.json에 되쓴다. 여기서 쓰면 그 되쓰기가
        //    이겨서 직전 언어의 로그가 남는다(실제로 en 캡처에 ko 위치명이 섞여 나왔다).
        //    파일은 이 프로세스가 완전히 끝난 뒤 캡처 스크립트가 쓴다 — 마지막 기록자가 되도록.
        //    경로는 앱과 어긋나지 않게 여기서 알려 준다.
        guard let fileURL = iPhoneDiveViewModel.diveLogsFileURL() else {
            return XCTFail("diveLogs.json 경로를 얻지 못했다")
        }
        try (fileURL.path + "\n").write(to: seedDir.appendingPathComponent("logs-destination.txt"),
                                        atomically: true, encoding: .utf8)

        print("📸 promo seed: logs=\(logs.count) reports=\(reports.count) → \(fileURL.path)")
    }
}
