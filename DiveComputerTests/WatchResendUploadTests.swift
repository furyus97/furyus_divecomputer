//
//  WatchResendUploadTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 전체 감사 P1) — 워치 2차 전송(1 Hz 경로 + 출수 GPS)이 CloudKit에 올라가야 한다.
//
//  워치는 한 다이브를 **두 번** 보낸다: 1차는 경로 없이(수면 복귀 직후), 2차는 약 30 s 뒤
//  1 Hz 수심 프로파일과 출수 GPS를 실어서. 그런데 두 결함이 겹쳐 2차 내용이 자동 경로로는
//  클라우드에 **영영 올라가지 않았다** — 그리고 홈 칩은 그동안 'SYNCED'였다.
//
//  [A] 머지가 modifiedDate를 올리지 않았다. `max(log.modifiedDate, 기존.modifiedDate)`뿐이라,
//      아이폰의 역지오코딩이 1차 도착 때 이미 modifiedDate를 now로 올려놨으면 2차 머지 결과의
//      시각이 업로드 워터마크보다 과거로 남는다 → 디바운스 업로드 필터에서 탈락.
//
//  [B] 업로드 필터가 읽는 워터마크(lastCloudKitSyncDate)를 **fetch도 전진시켰다.**
//      markSyncCompleted()는 fullSync(fetch 직후)·툼스톤 동기화·noteSuccessfulSync가 모두 부른다.
//      12:00 저장된 워치 다이브가 12:03:20에 배달되면, 12:03의 fullSync가 이미 워터마크를 올려
//      `modifiedDate > lastSync`가 거짓이 된다. 기기를 바꾸면 그 다이브는 그대로 유실이다.
//
//  두 결함은 독립이며 **둘 다** 고쳐야 한다: [A]만 고치면 [B]가 fetch 뒤 도착분을 계속 떨어뜨리고,
//  [B]만 고치면 [A] 때문에 2차 머지의 시각이 애초에 오르지 않는다.
//

import XCTest
@testable import DiveComputer

final class WatchResendUploadTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func log(modified: TimeInterval = 1_780_000_100) -> DiveLog {
        DiveLog(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            date: Date(timeIntervalSince1970: 1_780_000_000),
            maxDepth: 29.1,
            avgDepth: 9.46,
            duration: 3_535,
            avgSAC: 17.58,
            startBar: 200,
            endBar: 32,
            tankConfig: TankConfig(),
            diveMode: .scuba,
            modifiedDate: Date(timeIntervalSince1970: modified)
        )
    }

    // MARK: - [A] '내용이 바뀐 머지'만 시각을 올린다

    /// modifiedDate만 다른 두 판본은 '변경 없음'이어야 한다 — 아니면 매 재전송이 전체 업로드를 유발한다.
    func testModifiedDateAloneIsNotAContentChange() {
        let before = log(modified: 1_780_000_100)
        let after = log(modified: 1_780_000_900)
        XCTAssertFalse(iPhoneDiveViewModel.mergeChangedContent(before: before, after: after),
                       "modifiedDate만 다른데 '내용 변경'으로 본다 — 재전송마다 불필요한 업로드가 돈다")
    }

    /// 2차 전송이 실제로 채우는 값(출수 위치명·수온 등)이 들어오면 반드시 변경으로 봐야 한다.
    func testRealContentChangeIsDetected() {
        let before = log()
        var after = before
        after.location = "Rhodes, Greece"
        XCTAssertTrue(iPhoneDiveViewModel.mergeChangedContent(before: before, after: after),
                      "위치명이 새로 들어왔는데 '변경 없음'이다 — 2차 전송 내용이 업로드에서 탈락한다")

        var withTemp = before
        withTemp.waterTempMax = 27.1
        XCTAssertTrue(iPhoneDiveViewModel.mergeChangedContent(before: before, after: withTemp),
                      "수온이 새로 들어왔는데 '변경 없음'이다")

        XCTAssertFalse(iPhoneDiveViewModel.mergeChangedContent(before: before, after: before),
                       "같은 값끼리 비교했는데 변경으로 본다")
    }

    func testMergeBumpsModifiedDateWhenContentChanged() throws {
        let src = try source("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertTrue(src.contains("if Self.mergeChangedContent(before: logs[existingIndex], after: merged) {"),
                      """
                      머지가 '내용이 바뀌었는지'를 보지 않는다. 워치 2차 전송(경로·출수 GPS)의 modifiedDate가 \
                      업로드 워터마크를 넘지 못하면 그 내용은 자동 경로로 CloudKit에 올라가지 않는다.
                      """)
        XCTAssertTrue(src.contains("merged.modifiedDate = max(merged.modifiedDate, Date())"),
                      "변경이 확인돼도 modifiedDate를 올리지 않는다")
    }

    // MARK: - [B] 업로드 워터마크는 fetch와 분리되어야 한다

    func testUploadFilterUsesItsOwnWatermark() throws {
        let src = try source("DiveComputer/CloudKitManager.swift")
        XCTAssertTrue(src.contains("let lastUpload = UserDefaults.standard.object(forKey: lastLogUploadDateKey) as? Date ?? .distantPast"),
                      """
                      업로드 필터가 공용 워터마크(lastCloudKitSyncDate)를 읽는다. fetch·툼스톤 동기화가 그 값을 \
                      전진시키므로, 늦게 배달된 워치 다이브가 업로드 대상에서 빠진 채 'SYNCED'로 표시된다.
                      """)
        XCTAssertTrue(src.contains("let recentLogs = logs.filter { $0.modifiedDate > lastUpload }"),
                      "필터가 업로드 전용 워터마크를 쓰지 않는다")
        XCTAssertFalse(src.contains("let lastSync = UserDefaults.standard.object(forKey: lastSyncDateKey) as? Date ?? .distantPast"),
                       "옛 공용 워터마크 읽기가 업로드 경로에 남아 있다")
    }

    /// 업로드 워터마크는 **업로드가 실제로 성공했을 때만** 전진해야 한다.
    func testUploadWatermarkAdvancesOnlyAfterASuccessfulUpload() throws {
        let src = try source("DiveComputer/CloudKitManager.swift")
        let advances = src.components(separatedBy: "UserDefaults.standard.set(Date(), forKey: lastLogUploadDateKey)").count - 1
        XCTAssertEqual(advances, 1,
                       "업로드 워터마크를 전진시키는 지점이 \(advances)곳이다 — 업로드 성공 경로 한 곳이어야 한다")

        // markSyncCompleted는 fetch/툼스톤도 부르므로 업로드 워터마크를 만지면 안 된다.
        guard let r = src.range(of: "private func markSyncCompleted() {"),
              let e = src.range(of: "\n    }\n", range: r.upperBound..<src.endIndex) else {
            return XCTFail("markSyncCompleted를 찾지 못했다")
        }
        let body = String(src[r.lowerBound..<e.upperBound])
        XCTAssertFalse(body.contains("lastLogUploadDateKey"),
                       """
                       markSyncCompleted가 업로드 워터마크까지 전진시킨다 — fullSync(fetch)와 툼스톤 동기화가 \
                       이 함수를 부르므로 결함이 그대로 되돌아온다.
                       """)
    }
}
