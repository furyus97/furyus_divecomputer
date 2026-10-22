import XCTest
import CloudKit
@testable import DiveComputer

@MainActor
final class AccountDataCorrectnessTests: XCTestCase {
    private func log(id: UUID = UUID(), note: String = "", modified: TimeInterval = 100) -> DiveLog {
        var value = DiveLog(
            id: id,
            date: Date(timeIntervalSince1970: 1_780_000_000),
            maxDepth: 18,
            avgDepth: 12,
            duration: 2_400,
            avgSAC: 17,
            startBar: 200,
            endBar: 70,
            tankConfig: TankConfig(),
            diveMode: .scuba,
            modifiedDate: Date(timeIntervalSince1970: modified)
        )
        value.note = note
        return value
    }

    private func report(id: UUID = UUID(), summary: String = "report") -> DiveReport {
        DiveReport(
            id: id,
            diveDate: Date(timeIntervalSince1970: 1_780_000_000),
            diveScore: 90,
            summary: summary,
            stressZones: [],
            sacProfiles: [],
            riskTimeline: [],
            recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 18,
            duration: 2_400,
            avgHR: 0,
            maxHR: 0
        )
    }

    private func state(
        logs: [DiveLog] = [],
        reports: [DiveReport] = [],
        logMarkers: [DiveLogDeletionMarker] = [],
        reportMarkers: [DiveLogDeletionMarker] = []
    ) -> iPhoneDiveViewModel.SyncState {
        .init(
            logs: logs,
            reports: reports,
            logDeletionMarkers: logMarkers,
            reportDeletionMarkers: reportMarkers
        )
    }

    // MARK: - v1.1.7 (2차 감사 P0): 인증 전 도착한 워치 로그는 버리지 않고 큐에 보관해야 한다
    //
    // 워치는 WCSession '전달 성공'만으로 해당 로그를 영구 synced 처리하고 다시 보내지 않는다.
    // 따라서 iPhone이 데이터 접근 준비 전(콜드 스타트, Sign in with Apple 자격 확인 진행 중)에
    // 도착한 로그를 폐기하면 다이브 로그가 영구 유실된다. addDiveLog는 준비 전이면 큐에 넣어야 한다.

    private static let pendingKey = "pendingInboundDiveLogs.v1"

    func testInboundLogArrivingBeforeDataAccessIsQueuedNotDropped() {
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        let vm = iPhoneDiveViewModel()          // dataAccessState == .inactive (인증 전)
        let incoming = log(note: "boat dive")
        vm.addDiveLog(incoming)

        XCTAssertTrue(vm.logs.isEmpty, "인증 전에는 메모리에 반영되지 않는다")
        let data = UserDefaults.standard.data(forKey: Self.pendingKey)
        XCTAssertNotNil(data, "인증 전 도착 로그는 폐기되지 않고 큐에 보관되어야 한다")
        let queued = try? JSONDecoder().decode([DiveLog].self, from: data ?? Data())
        XCTAssertEqual(queued?.count, 1)
        XCTAssertEqual(queued?.first?.id, incoming.id)

        // v1.1.7 (2026-09, 실기기 전 감사): 같은 다이브의 두 판본은 **둘 다 보관한다.**
        //   워치는 경로 없는 요약 stub과 경로·GPS·탱크·SAC·GF를 실은 full 로그를 따로 보내고,
        //   도착 순서는 보장되지 않는다. 종전처럼 큐에서 덮어쓰면 나중에 온 stub이 이미 있던 full을
        //   지워 그 다이브의 무거운 필드가 영구히 사라진다(워치는 재전송하지 않는다).
        //   필드별 머지는 addDiveLog가 담당하므로 큐는 판본을 보존만 하고 드레인이 순서대로 넘긴다.
        var richer = incoming
        richer.note = "boat dive (full)"
        vm.addDiveLog(richer)
        let data2 = UserDefaults.standard.data(forKey: Self.pendingKey)
        let queued2 = try? JSONDecoder().decode([DiveLog].self, from: data2 ?? Data())
        XCTAssertEqual(queued2?.count, 2, "두 판본이 모두 남아야 한다(머지는 드레인의 addDiveLog가 한다)")
        XCTAssertTrue(queued2?.allSatisfy { $0.id == incoming.id } ?? false)
        XCTAssertTrue(queued2?.contains { $0.note == "boat dive (full)" } ?? false,
                      "full 판본이 큐에서 사라지면 경로·GPS·가스가 영구 유실된다")

        // 역순 도착(full 먼저, stub 나중)에도 full이 살아남아야 한다 — 이것이 실제 결함 시나리오다.
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        let vm2 = iPhoneDiveViewModel()
        vm2.addDiveLog(richer)      // full 먼저
        vm2.addDiveLog(incoming)    // stub 나중
        let data3 = UserDefaults.standard.data(forKey: Self.pendingKey)
        let queued3 = try? JSONDecoder().decode([DiveLog].self, from: data3 ?? Data())
        XCTAssertTrue(queued3?.contains { $0.note == "boat dive (full)" } ?? false,
                      "나중에 온 요약 stub이 full 판본을 지우면 안 된다")

        // 판본이 3개 이상 쌓여도 큐를 잠식하지 않는다(같은 id는 2개까지).
        var third = incoming
        third.note = "boat dive (third)"
        vm2.addDiveLog(third)
        let data4 = UserDefaults.standard.data(forKey: Self.pendingKey)
        let queued4 = try? JSONDecoder().decode([DiveLog].self, from: data4 ?? Data())
        XCTAssertEqual(queued4?.filter { $0.id == incoming.id }.count, 2,
                       "같은 id의 판본은 2개까지만 — 그 이상은 큐 상한을 잠식한다")

        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
    }

    func testOwnerTokenIsStablePseudonymousAndAccountSpecific() {
        let first = AuthManager.ownerToken(for: "apple-stable-user-A")
        XCTAssertEqual(first, AuthManager.ownerToken(for: "apple-stable-user-A"))
        XCTAssertNotEqual(first, AuthManager.ownerToken(for: "apple-stable-user-B"))
        XCTAssertEqual(first.count, 64)
        XCTAssertFalse(first.contains("apple-stable-user-A"))
    }

    func testOwnershipDecisionNeverClaimsAmbiguousLegacyOrForeignStore() {
        let ownerA = AuthManager.ownerToken(for: "A")
        let ownerB = AuthManager.ownerToken(for: "B")
        XCTAssertEqual(AccountDataOwnership.accessDecision(
            persistedOwner: ownerA, signingInOwner: ownerA, hasLegacyPayload: true
        ), .allowExisting)
        XCTAssertEqual(AccountDataOwnership.accessDecision(
            persistedOwner: ownerA, signingInOwner: ownerB, hasLegacyPayload: false
        ), .blockedByDifferentOwner)
        XCTAssertEqual(AccountDataOwnership.accessDecision(
            persistedOwner: nil, signingInOwner: ownerA, hasLegacyPayload: true
        ), .blockedUnresolvedLegacy)
        XCTAssertEqual(AccountDataOwnership.accessDecision(
            persistedOwner: nil, signingInOwner: ownerA, hasLegacyPayload: false
        ), .claimEmptyStore)
    }

    func testCloudCodecStampsOwnerAndRejectsForeignOwner() {
        let defaults = UserDefaults.standard
        let previousOwner = defaults.string(forKey: AccountDataOwnership.localOwnerKey)
        defer {
            if let previousOwner {
                defaults.set(previousOwner, forKey: AccountDataOwnership.localOwnerKey)
            } else {
                defaults.removeObject(forKey: AccountDataOwnership.localOwnerKey)
            }
            AccountDataOwnership.deactivate()
        }

        let userID = "codec-owner"
        let owner = AuthManager.ownerToken(for: userID)
        defaults.set(owner, forKey: AccountDataOwnership.localOwnerKey)
        XCTAssertEqual(AccountDataOwnership.authorize(userID: userID), .allowExisting)

        let owned = CKRecord(recordType: "Test", recordID: .init(recordName: "owned"))
        AccountDataOwnership.stamp(owned)
        XCTAssertEqual(owned[AccountDataOwnership.cloudOwnerField] as? String, owner)
        XCTAssertTrue(AccountDataOwnership.canDecode(owned))

        let foreign = CKRecord(recordType: "Test", recordID: .init(recordName: "foreign"))
        foreign[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: "someone-else") as NSString
        XCTAssertFalse(AccountDataOwnership.canDecode(foreign))
        XCTAssertTrue(AccountDataOwnership.rejectedForeignCloudRecord)
    }

    func testAccountDeletionRemovesNormalAndCorruptLogFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let normal = directory.appendingPathComponent("diveLogs.json")
        let corrupt = directory.appendingPathComponent("diveLogs.corrupt.json")
        try Data("normal".utf8).write(to: normal)
        try Data("corrupt".utf8).write(to: corrupt)

        try AuthManager.deleteDiveLogFiles(primaryURL: normal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: normal.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: corrupt.path))
        XCTAssertNoThrow(try AuthManager.deleteDiveLogFiles(primaryURL: normal), "retry is idempotent")
    }

    func testThreeWayMergePreservesEditAndNewReportCompletedDuringFetch() {
        let logID = UUID()
        let baseLog = log(id: logID, note: "before")
        var edited = baseLog
        edited.note = "edited while fetch awaited"
        edited.modifiedDate = Date(timeIntervalSince1970: 200)
        let newReport = report(summary: "completed while fetch awaited")

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [baseLog]),
            merged: state(logs: [log(id: logID, note: "cloud")]),
            current: state(logs: [edited], reports: [newReport])
        )

        XCTAssertEqual(result.logs.first?.note, edited.note)
        XCTAssertEqual(result.reports.map(\.id), [newReport.id])
    }

    func testThreeWayMergeUnionsTombstonesAndPreventsResurrection() {
        let logID = UUID()
        let reportID = UUID()
        let oldLogMarker = DiveLogDeletionMarker(
            id: logID, deletedAt: Date(timeIntervalSince1970: 100)
        )
        let newLogMarker = DiveLogDeletionMarker(
            id: logID, deletedAt: Date(timeIntervalSince1970: 200)
        )
        let reportMarker = DiveLogDeletionMarker(
            id: reportID, deletedAt: Date(timeIntervalSince1970: 150)
        )

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [log(id: logID)], reports: [report(id: reportID)]),
            merged: state(
                logs: [log(id: logID, note: "stale cloud resurrection")],
                reports: [report(id: reportID, summary: "stale cloud resurrection")],
                logMarkers: [oldLogMarker]
            ),
            current: state(logMarkers: [newLogMarker], reportMarkers: [reportMarker])
        )

        XCTAssertTrue(result.logs.isEmpty)
        XCTAssertTrue(result.reports.isEmpty)
        XCTAssertEqual(result.logDeletionMarkers.first?.deletedAt, newLogMarker.deletedAt)
        XCTAssertEqual(result.reportDeletionMarkers.map(\.id), [reportID])
    }
}
