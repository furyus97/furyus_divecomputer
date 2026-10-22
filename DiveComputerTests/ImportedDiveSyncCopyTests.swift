//
//  ImportedDiveSyncCopyTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §7) — 가져온 다이브가 '어디에 있는지' 말하는 네 문구(로그북 가져오기 각주, 상세 안내,
//  전체 삭제·한 건 삭제 확인)가 CloudKit 게이트와 같은 순간에 바뀐다. 게이트가 꺼져 있는 동안 기존 문구('이 iPhone에만,
//  iCloud에 동기화하지 않음')가 사실이고, 켜지면 'iCloud 백업에도' 문구가 사실이다 — 둘이 어긋나면 삭제 확인이 iCloud 사본을
//  말하지 않은 채 지우거나, 동기화되지 않는 기록을 백업된다고 말한다.
//

import XCTest
@testable import DiveComputer

final class ImportedDiveSyncCopyTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private static let syncedKeys = ["import.footer_synced", "imported.notice_synced",
                                     "import.delete_all_message_synced", "imported.delete_message_synced"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func bundle(_ loc: String) throws -> Bundle {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        return try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), loc)))
    }

    func testCopyFollowsTheCloudGate() {
        XCTAssertEqual(ImportedDiveSyncCopy.footerKey(synced: false), "import.footer")
        XCTAssertEqual(ImportedDiveSyncCopy.footerKey(synced: true), "import.footer_synced")
        XCTAssertEqual(ImportedDiveSyncCopy.noticeKey(synced: false), "imported.notice")
        XCTAssertEqual(ImportedDiveSyncCopy.noticeKey(synced: true), "imported.notice_synced")
        // io 리뷰 4 — 의도적 갱신: 삭제 확인 두 문구는 게이트 **그리고** iCloud 백업 설정을 본다(아래 전용 테스트).
        XCTAssertEqual(ImportedDiveSyncCopy.deleteAllMessageKey(synced: false, backupEnabled: true), "import.delete_all_message")
        XCTAssertEqual(ImportedDiveSyncCopy.deleteAllMessageKey(synced: true, backupEnabled: true), "import.delete_all_message_synced")
        XCTAssertEqual(ImportedDiveSyncCopy.deleteMessageKey(synced: false, backupEnabled: true), "imported.delete_message")
        XCTAssertEqual(ImportedDiveSyncCopy.deleteMessageKey(synced: true, backupEnabled: true), "imported.delete_message_synced")
        // 기본값은 게이트 그 자체다 — 2.2 cloudon(2026-09-28 배포) 뒤에는 동기화 문구.
        let gate = ImportedDiveCloudSync.fieldsDeployed
        XCTAssertEqual(ImportedDiveSyncCopy.footerKey(), ImportedDiveSyncCopy.footerKey(synced: gate))
        XCTAssertEqual(ImportedDiveSyncCopy.noticeKey(), ImportedDiveSyncCopy.noticeKey(synced: gate))
        XCTAssertEqual(ImportedDiveSyncCopy.deleteAllMessageKey(backupEnabled: true),
                       ImportedDiveSyncCopy.deleteAllMessageKey(synced: gate, backupEnabled: true))
        XCTAssertEqual(ImportedDiveSyncCopy.deleteMessageKey(backupEnabled: true),
                       ImportedDiveSyncCopy.deleteMessageKey(synced: gate, backupEnabled: true))
        // 2.2 cloudon — 의도적 갱신: 배포 전에는 "import.footer"(이 iPhone에만)를 고정했다. 2026-09-28 배포로 게이트가 열려
        //   출하 빌드는 동기화 문구를 보인다 — 동기화되는 기록을 '동기화하지 않는다'고 말하지 않게.
        XCTAssertEqual(ImportedDiveSyncCopy.footerKey(), "import.footer_synced", "배포 뒤 출하 빌드는 동기화 문구")
        XCTAssertEqual(ImportedDiveSyncCopy.noticeKey(), "imported.notice_synced")
    }

    /// 삭제 확인이 'iCloud 백업에서도 삭제'라고 말하는 것은 그 삭제가 지금 클라우드에 닿을 때뿐이다 — 게이트가 켜져 있어도
    /// iCloud 백업이 꺼져 있으면 툼스톤은 이 기기에 남아 백업을 다시 켤 때까지 올라가지 않는다(io 리뷰 4).
    func testDeleteConfirmationMentionsICloudOnlyWhenTheDeletionReachesIt() throws {
        for synced in [false, true] { for backup in [false, true] {
            let reaches = synced && backup
            XCTAssertEqual(ImportedDiveSyncCopy.deletionReachesCloud(synced: synced, backupEnabled: backup), reaches)
            XCTAssertEqual(ImportedDiveSyncCopy.deleteAllMessageKey(synced: synced, backupEnabled: backup),
                           reaches ? "import.delete_all_message_synced" : "import.delete_all_message", "synced=\(synced) backup=\(backup)")
            XCTAssertEqual(ImportedDiveSyncCopy.deleteMessageKey(synced: synced, backupEnabled: backup),
                           reaches ? "imported.delete_message_synced" : "imported.delete_message", "synced=\(synced) backup=\(backup)")
        } }
        // 동기화 코드가 실제로 백업 설정에 묶여 있다 — 백업이 꺼져 있으면 원격 상태를 읽지 않아 툼스톤도 올리지 않는다.
        let sync = compact(try source("DiveComputer/ImportedDiveCloudSync.swift"))
        XCTAssertTrue(sync.contains("guard await CloudKitManager.shared.auxiliarySyncAvailable() else { return nil }"))
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        XCTAssertTrue(manager.contains("func auxiliarySyncAvailable() async -> Bool {\n        guard backupEnabled else { return false }"),
                      "보조 동기화가 백업 설정을 보지 않게 되면 이 문구 선택도 다시 검토하라")
    }

    func testScreensUseTheSelectorNotTheLiteralKeys() throws {
        let export = compact(try source("DiveComputer/DataExportView.swift"))
        let views = compact(try source("DiveComputer/ImportedDiveLogViews.swift"))
        XCTAssertTrue(export.contains("footerText(ImportedDiveSyncCopy.footerKey().localized)"))
        // io 리뷰 4 — 의도적 갱신: 삭제 확인은 지금의 iCloud 백업 설정을 넘긴다.
        XCTAssertTrue(export.contains("Text(ImportedDiveSyncCopy.deleteAllMessageKey(backupEnabled: CloudKitManager.shared.backupEnabled).localized)"))
        XCTAssertTrue(views.contains("Text(ImportedDiveSyncCopy.noticeKey().localized)"))
        XCTAssertTrue(views.contains("Text(ImportedDiveSyncCopy.deleteMessageKey(backupEnabled: CloudKitManager.shared.backupEnabled).localized)"))
        for (text, key) in [(export, "import.footer"), (export, "import.delete_all_message"),
                            (views, "imported.notice"), (views, "imported.delete_message")] {
            XCTAssertFalse(text.contains("\"\(key)\".localized"), "\(key)를 게이트 없이 직접 쓴다 — 동기화가 켜지면 거짓이 된다")
        }
    }

    func testSyncedStringsExistOnceInEveryLocaleInTheLaneBlock() throws {
        for loc in Self.locales {
            let file = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertEqual(file.components(separatedBy: "/* 2.2 lane io */").count - 1, 1, "\(loc): 레인 블록 헤더")
            let block = try XCTUnwrap(file.components(separatedBy: "/* 2.2 lane io */").last)
            let b = try bundle(loc)
            for key in Self.syncedKeys {
                XCTAssertEqual(file.components(separatedBy: "\n\"\(key)\" = ").count - 1, 1, "\(loc): \(key)는 정확히 한 번")
                XCTAssertTrue(block.contains("\"\(key)\" = "), "\(loc): \(key)는 io 블록 안에")
                let value = b.localizedString(forKey: key, value: "«missing»", table: nil)
                XCTAssertNotEqual(value, "«missing»", "\(loc): \(key)")
                XCTAssertTrue(value.contains("iCloud"), "\(loc) \(key): 동기화 문구가 iCloud를 말하지 않는다 — \(value)")
            }
            // 안전 제외 목록이 동기화 문구에서 빠지지 않는다(비행금지·NDL은 모든 언어에서 NDL 표기로 확인).
            for key in ["import.footer_synced", "imported.notice_synced"] {
                let value = b.localizedString(forKey: key, value: "", table: nil)
                XCTAssertTrue(value.contains("NDL") && value.contains("CNS"), "\(loc) \(key): 안전 계산 제외를 말하지 않는다")
            }
        }
    }

    func testEnglishWordingSaysWhereTheDiveIsAndMakesNoSafetyPromise() throws {
        let en = try bundle("en")
        func s(_ key: String) -> String { en.localizedString(forKey: key, value: nil, table: nil) }
        XCTAssertEqual(s("imported.delete_message_synced"),
                       "It will be removed from this iPhone and your iCloud backup. The original file isn't changed.")
        XCTAssertTrue(s("import.footer_synced").contains("count toward your logbook statistics"), "통계 포함(오너 결정)을 밝힌다")
        XCTAssertTrue(s("import.footer_synced").contains("When iCloud backup is on"), "백업을 끈 사용자에게 '백업됨'이라 하지 않는다")
        for key in Self.syncedKeys {
            let lower = s(key).lowercased()
            for word in ["safe", "guarantee", "prevent", "protect"] {
                XCTAssertFalse(lower.contains(word), "\(key): '\(word)' — 안전을 보장하는 것처럼 읽히는 표현 금지(오너 결정 §16)")
            }
        }
        // 배포 전 문구는 그대로 사실이어야 한다 — '이 iPhone에만'.
        XCTAssertTrue(s("import.footer").contains("aren't synced to iCloud"))
        XCTAssertTrue(s("imported.notice").contains("isn't synced to iCloud"))
    }
}
