//
//  ImportedDiveCloudSyncTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §7) — 가져온 다이브의 CloudKit 동기화(게이트 — 2.2 cloudon, 2026-09-28 배포로 ON).
//
//  CloudKitSchemaParityTests와 같은 이유로 존재한다: Production 스키마는 잠겨 있어, 배포되지 않은 필드·레코드 타입이 든
//  저장은 TestFlight/App Store 빌드에서만 거부된다(43b4d3e 사고). 여기서 고정하는 것 —
//  - 게이트(`fieldsDeployed`)는 배포된 필드 목록(`deployedFields`)을 채우지 않고는 켤 수 없다.
//  - 매핑이 쓰는 `record["…"]` 키 = 오너에게 넘기는 `pendingSchema`(하나라도 어긋나면 배포 후에도 저장이 거부된다).
//  - 모든 네트워크 진입점과 삭제 기록이 게이트를 먼저 본다. 계정 삭제 목록은 배포 전 비어 있다(없는 타입 조회 = 계정 삭제 실패).
//  - 레코드 왕복이 출처 메타데이터와 다이브 전체를 보존하고, 소유권·출처가 맞지 않는 레코드는 버린다.
//  - 동기화 계획은 툼스톤이 있는 ID를 절대 올리거나 내려받지 않는다.
//  - 배포 목록의 단일 소스는 CloudKitSchemaParityTests의 importedDiveFields · importedDiveDeletionFields다(리뷰 반영 2026-09-28 —
//    오너가 그 파일을 배포 목록으로 지목했다). 그 두 목록의 이름은 다른 레코드 타입의 목록에 섞이지 않는다.
//

import XCTest
import CloudKit
@testable import DiveComputer

final class ImportedDiveCloudSyncTests: XCTestCase {

    /// 오너가 CloudKit Console에서 Production에 배포한 필드("RecordType.field"). 배포 전에는 비어 있었다.
    /// 2026-09-28 (오너 추가 결정 3): 배포 완료 — `ImportedDiveCloudSync.pendingSchema`의 항목을 그대로 옮기고 게이트를 켰다(같은 커밋).
    /// 두 타입 모두 recordName Queryable(CKQuery 전체 조회 — 동기화와 계정 삭제)로 배포하도록 되어 있다.
    /// 리뷰 반영(2026-09-28)으로 의도적으로 바꾼 것: 목록 자체는 CloudKitSchemaParityTests(오너가 지목한 배포 목록 파일)로 옮겼고, 여기서는
    ///   그 두 선언을 "RecordType.field"로 펼쳐 쓴다 — 값(열 개)은 그대로다.
    private static var deployedFields: Set<String> {
        Set(CloudKitSchemaParityTests.importedDiveFields.map { "\(ImportedDiveCloudSync.recordType).\($0)" })
            .union(CloudKitSchemaParityTests.importedDiveDeletionFields.map { "\(ImportedDiveCloudSync.deletionRecordType).\($0)" })
    }

    // MARK: - Helpers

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

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ImportedDiveCloudSyncTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func region(_ src: String, from start: String, to end: String?) throws -> String {
        let s = try XCTUnwrap(src.range(of: start), start)
        let tail = src[s.upperBound...]
        if let end, let e = tail.range(of: end) { return String(tail[..<e.lowerBound]) }
        return String(tail)
    }

    private func recordKeys(in body: String) -> Set<String> {
        var keys: Set<String> = []
        var rest = Substring(body)
        while let open = rest.range(of: "record[\"") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "\"]") else { break }
            keys.insert(String(after[..<close.lowerBound]))
            rest = after[close.upperBound...]
        }
        return keys
    }

    private func pending(_ type: String) -> Set<String> {
        Set(ImportedDiveCloudSync.pendingSchema.filter { $0.recordType == type }.map(\.name))
    }

    private let stamp: (CKRecord) -> Void = { $0[AccountDataOwnership.cloudOwnerField] = "owner-token" as NSString }

    private func dive() -> ImportedDiveLog {
        ImportedDiveLog(sourceName: "Subsurface Divelog", sourceFileName: "trip.uddf", sourceDiveID: "dive_101",
                        sourceComputer: "Suunto D5", sourceFormat: ImportedDiveSourceFormat.uddf, sourceSoftwareVersion: "5.0.10",
                        date: Date(timeIntervalSince1970: 1_780_000_000), duration: 2820, maxDepth: 24.3, avgDepth: 14.1,
                        waterTempMin: 24, oxygenPercent: 32, tankVolumeLiters: 12, startBar: 200, endBar: 65,
                        siteName: "Blue Hole", latitude: 28.572, longitude: 34.537, notes: "Turtle", buddy: "Jane",
                        diveNumber: 101,
                        samples: (0...300).map { ImportedDiveSample(t: Double($0) * 9.4, depth: Double($0 % 25), temperature: 26) })
    }

    // MARK: - Gate & schema

    func testGateCannotBeTurnedOnWithoutRecordingTheDeployedFields() {
        let pendingKeys = Set(ImportedDiveCloudSync.pendingSchema.map { "\($0.recordType).\($0.name)" })
        XCTAssertEqual(ImportedDiveCloudSync.fieldsDeployed, !Self.deployedFields.isEmpty,
                       "게이트를 켜려면 Production에 배포한 필드를 deployedFields에 먼저 옮겨라(그 반대도)")
        if ImportedDiveCloudSync.fieldsDeployed {
            XCTAssertEqual(pendingKeys, Self.deployedFields, "배포되지 않은 필드를 쓰면 Production이 저장을 거부한다")
        }
        // 2.2 cloudon — 의도적 갱신: 2026-09-27에는 '아직 배포되지 않았다'(XCTAssertFalse)를 고정했다. 오너가 2026-09-28 배포를
        //   마쳐 게이트가 열렸으므로 열려 있음을 고정한다(목록과 게이트가 함께 움직이는지는 위 두 줄이 계속 본다).
        XCTAssertTrue(ImportedDiveCloudSync.fieldsDeployed)
        XCTAssertEqual(ImportedDiveCloudSync.recordType, "ImportedDive")
        XCTAssertEqual(ImportedDiveCloudSync.deletionRecordType, "ImportedDiveDeletion")
    }

    /// 매핑이 쓰는 키와 오너에게 넘기는 목록이 같아야 한다 — 키가 목록에 없으면 배포 후에도 저장이 거부되고,
    /// 목록에만 있으면 쓰지도 않는 필드를 지울 수 없는 Production에 영구히 남긴다.
    func testMappingKeysEqualThePendingSchema() throws {
        let src = compact(try source("DiveComputer/ImportedDiveCloudSync.swift"))
        let diveBody = try region(src, from: "extension ImportedDiveLog {", to: "\nnonisolated struct ImportedDiveCloudTombstone")
        let tombstoneBody = try region(src, from: "extension ImportedDiveCloudTombstone {", to: "final class ImportedDiveCloudTombstoneLedger")
        let owner = AccountDataOwnership.cloudOwnerField
        XCTAssertEqual(recordKeys(in: diveBody).union([owner]), pending(ImportedDiveCloudSync.recordType))
        XCTAssertEqual(recordKeys(in: tombstoneBody).union([owner]), pending(ImportedDiveCloudSync.deletionRecordType))
        XCTAssertTrue(pending(ImportedDiveCloudSync.recordType).contains("source"), "출처는 필드로 보존한다(오너 결정)")
        XCTAssertEqual(ImportedDiveCloudSync.pendingSchema.first { $0.name == "payload" }?.type, "Asset",
                       "수천 샘플 — 레코드 1 MB 한도를 넘지 않게 자산으로")

        // 실제 인코딩도 같은 키 집합이다(값이 있는 선택 필드까지 채워서).
        let record = try dive().cloudRecord(payloadDirectory: try tempDir(), stamp: stamp)
        XCTAssertEqual(Set(record.allKeys()), pending(ImportedDiveCloudSync.recordType))
        let tomb = ImportedDiveCloudTombstone(id: UUID(), deletedAt: Date()).cloudRecord(stamp: stamp)
        XCTAssertEqual(Set(tomb.allKeys()), pending(ImportedDiveCloudSync.deletionRecordType))
    }

    /// 두 타입의 배포 목록은 CloudKitSchemaParityTests의 제 선언(importedDiveFields · importedDiveDeletionFields)에만 있다 — 기존 목록
    /// (DiveLog · DiveReport · UserProfile · 삭제 표식 · DiverCardPhoto)에 섞이지 않았고(섞이면 다른 타입의 필드가 배포된 것처럼 읽힌다),
    /// DiveLog 매핑 파일에도 없다.
    /// 리뷰 반영(2026-09-28)으로 의도적으로 바꾼 기대값: 종전에는 '패리티 파일 어디에도 이 이름들이 없다'를 봤다(목록이 이 파일에 있었다).
    ///   목록을 패리티 파일로 옮겼으므로 '제 선언 밖에는 없다'를 본다. 테스트 이름도 계약에 맞게 바꿨다(종전 testExistingProductionParityListsAreUntouched).
    func testImportedDiveFieldsLiveOnlyInTheirOwnParityLists() throws {
        let parity = compact(try source("DiveComputerTests/CloudKitSchemaParityTests.swift"))
        let own = try region(parity, from: "static let importedDiveFields: Set<String> = [", to: "private static let deletionMarkerFields")
        XCTAssertTrue(own.contains("static let importedDiveDeletionFields: Set<String> = [\"deletedAt\", \"dataOwnerToken\"]"),
                      "삭제 기록 목록이 가져온 다이브 목록 바로 뒤에 있지 않다 — 이 검사의 구간이 틀렸다")
        let rest = parity.replacingOccurrences(of: own, with: "")
        // (diveDate는 DiveReport에 이미 배포된 이름이다 — CloudKit 필드는 레코드 타입마다 따로라 겹쳐도 무관해 검사하지 않는다.)
        for field in ["sourceFormat", "sourceSoftwareVersion", "payload", "sourceComputer"] {
            XCTAssertTrue(own.contains("\"\(field)\""), "\(field)가 가져온 다이브 배포 목록에 없다")
            XCTAssertFalse(rest.contains("\"\(field)\""), "\(field)를 다른 레코드 타입의 배포 목록에 올렸다 — 이 타입의 목록은 importedDiveFields다")
        }
        let models = compact(try source("DiveComputer/Models+CloudKit.swift"))
        XCTAssertFalse(models.contains("ImportedDive"), "DiveLog 매핑 파일이 가져온 다이브를 다룬다")
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        XCTAssertFalse(manager.contains("ImportedDive"), "CloudKitManager의 DiveLog 경로가 가져온 다이브를 안다")
    }

    // MARK: - Gate wiring

    func testEveryNetworkEntryPointAndDeletionRecordChecksTheGateFirst() throws {
        let src = compact(try source("DiveComputer/ImportedDiveCloudSync.swift"))
        for signature in ["static func fetchRemoteStateThrowing() async throws -> RemoteState? {",
                          "static func uploadThrowing(_ dives: [ImportedDiveLog]) async throws {",
                          "static func downloadThrowing(ids: [UUID]) async throws -> [ImportedDiveLog] {",
                          "static func pushTombstonesThrowing(_ tombstones: [ImportedDiveCloudTombstone]) async throws {"] {
            let body = try region(src, from: signature, to: nil)
            let firstLine = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            XCTAssertTrue(firstLine.hasPrefix("guard fieldsDeployed"), "\(signature): 첫 줄이 게이트가 아니다 — \(firstLine)")
        }
        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        let sync = try region(ext, from: "func syncImportedDivesThrowing() async throws {", to: nil)
        XCTAssertTrue(sync.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("guard ImportedDiveCloudSync.fieldsDeployed else { return }"))
        let tomb = try region(ext, from: "private func recordImportedCloudTombstones(_ ids: [UUID]) {", to: nil)
        XCTAssertTrue(tomb.trimmingCharacters(in: .whitespacesAndNewlines)
            .hasPrefix("guard ImportedDiveCloudSync.fieldsDeployed, !ids.isEmpty, let context = captureDataWorkContext() else { return }"))
        XCTAssertFalse(ext.contains("CloudKitManager"), "확장은 DiveLog 경로를 부르지 않는다 — ImportedDiveCloudSync만")
        for mutator in ["func deleteImportedDive(id: UUID) {", "func deleteAllImportedDives() {"] {
            let body = try region(ext, from: mutator, to: "\n    }\n")
            XCTAssertTrue(body.contains("recordImportedCloudTombstones("), "\(mutator): 삭제가 툼스톤을 남기지 않으면 다른 기기에서 되살아난다")
        }

        // prepareCloudSync는 로그 동기화가 성공으로 끝난 뒤 한 번 부른다(실패가 로그 동기화 완료 표시를 바꾸지 않게).
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertEqual(vm.components(separatedBy: "await syncImportedDives()").count - 1, 1)
        let prepare = try region(vm, from: "func prepareCloudSync(force: Bool = false) async {", to: "func restoreDiveLogsFromCloud(")
        let succeeded = try XCTUnwrap(prepare.range(of: "cloudSyncStatus = .succeeded"))
        let call = try XCTUnwrap(prepare.range(of: "await syncImportedDives()"), "prepareCloudSync가 가져온 다이브를 동기화하지 않는다")
        XCTAssertLessThan(succeeded.lowerBound, call.lowerBound)
    }

    func testAccountDeletionListIsEmptyUntilDeployedThenCoversBothTypes() throws {
        XCTAssertEqual(ImportedDiveCloudSync.accountDeletionRecordTypes(deployed: false), [],
                       "Production에 없는 타입을 조회하면 계정 삭제 전체가 실패한다")
        XCTAssertEqual(ImportedDiveCloudSync.accountDeletionRecordTypes(deployed: true), ["ImportedDive", "ImportedDiveDeletion"],
                       "배포 뒤에는 툼스톤까지 지운다(GDPR 잔존 방지)")
        XCTAssertEqual(CloudKitRecordType.gatedAuxiliaryRecordTypes,
                       ImportedDiveCloudSync.accountDeletionRecordTypes(deployed: ImportedDiveCloudSync.fieldsDeployed))
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let delete = try region(manager, from: "func deleteAllUserRecordsThrowing() async throws {", to: "private func deleteAllRecordsThrowing(")
        // 2.2 cloudon 리뷰(의도한 기대값 갱신): 보조 타입은 자기 루프에서 가장 먼저 지운다(카드 사진·핵심 기록보다 앞 — CloudOnLivePathTests L5).
        let add = try XCTUnwrap(delete.range(of: "let auxiliaryRecordTypes = CloudKitRecordType.gatedAuxiliaryRecordTypes"))
        let loop = try XCTUnwrap(delete.range(of: "for recordType in auxiliaryRecordTypes {"))
        XCTAssertLessThan(add.lowerBound, loop.lowerBound, "계정 삭제 루프가 보조 타입을 포함한다")
    }

    // MARK: - Mapping round trip

    func testRecordRoundTripKeepsTheSourceMetadataAndTheWholeDive() throws {
        let src = dive()
        let record = try src.cloudRecord(payloadDirectory: try tempDir(), stamp: stamp)
        XCTAssertEqual(record.recordType, "ImportedDive")
        XCTAssertEqual(record.recordID.recordName, "imported.\(src.id.uuidString)")
        XCTAssertEqual(record["source"] as? String, "imported")
        XCTAssertEqual(record["sourceFormat"] as? String, "uddf")
        XCTAssertEqual(record["sourceName"] as? String, "Subsurface Divelog")
        XCTAssertEqual(record["sourceSoftwareVersion"] as? String, "5.0.10")
        XCTAssertEqual(record["sourceComputer"] as? String, "Suunto D5")
        XCTAssertEqual(record["diveDate"] as? Date, src.date)
        XCTAssertNotNil((record["payload"] as? CKAsset)?.fileURL)

        let back = try XCTUnwrap(ImportedDiveLog.from(cloudRecord: record, canDecode: { _ in true }))
        XCTAssertEqual(back, src, "샘플까지 전부")

        XCTAssertNil(ImportedDiveLog.from(cloudRecord: record, canDecode: { _ in false }), "다른 소유자의 레코드는 버린다")
        let wrongSource = try src.cloudRecord(payloadDirectory: try tempDir(), stamp: stamp)
        wrongSource["source"] = "divecore" as NSString
        XCTAssertNil(ImportedDiveLog.from(cloudRecord: wrongSource, canDecode: { _ in true }), "출처가 imported가 아니면 받지 않는다")
        let renamed = CKRecord(recordType: "ImportedDive", recordID: CKRecord.ID(recordName: "imported.\(UUID().uuidString)"))
        for key in record.allKeys() where key != "payload" { renamed[key] = record[key] }
        renamed["payload"] = CKAsset(fileURL: try XCTUnwrap((record["payload"] as? CKAsset)?.fileURL))   // 자산은 레코드마다 새로
        XCTAssertNil(ImportedDiveLog.from(cloudRecord: renamed, canDecode: { _ in true }), "레코드 이름과 본문 ID가 다르면 버린다")
        XCTAssertNil(ImportedDiveCloudSync.id(fromRecordName: src.id.uuidString), "이 앱의 DiveLog 레코드 이름은 가져온 다이브가 아니다")
    }

    func testTombstoneRecordRoundTrip() throws {
        let t = ImportedDiveCloudTombstone(id: UUID(), deletedAt: Date(timeIntervalSince1970: 1_790_000_000))
        let record = t.cloudRecord(stamp: stamp)
        XCTAssertEqual(record.recordType, "ImportedDiveDeletion")
        XCTAssertEqual(record.recordID.recordName, "imported-deletion.\(t.id.uuidString)",
                       "다이브 레코드와 다른 이름 — 다이브 레코드 삭제가 실패해도 충돌하지 않는다")
        XCTAssertEqual(ImportedDiveCloudTombstone.from(record: record, canDecode: { _ in true }), t)
        XCTAssertNil(ImportedDiveCloudTombstone.from(record: record, canDecode: { _ in false }))
        let src = compact(try source("DiveComputer/ImportedDiveCloudSync.swift"))
        XCTAssertEqual(src.components(separatedBy: "stamp: @MainActor (CKRecord) -> Void = AccountDataOwnership.stamp").count - 1, 2,
                       "인코더 둘 다 기본값으로 소유권을 찍는다")
        XCTAssertGreaterThanOrEqual(src.components(separatedBy: "canDecode: @MainActor (CKRecord) -> Bool = AccountDataOwnership.canDecode").count - 1, 3)
        XCTAssertTrue(src.contains("dives.filter { AccountDataOwnership.canDecode($0) }"), "ID 목록도 소유자 확인을 거친다")
    }

    // MARK: - Plan

    func testPlanTableForEveryMembershipCombination() {
        for mask in 0..<16 {
            let local = mask & 1 != 0, cloud = mask & 2 != 0, cloudTomb = mask & 4 != 0, localTomb = mask & 8 != 0
            let id = UUID()
            let plan = ImportedDiveCloudSync.plan(localIDs: local ? [id] : [], cloudIDs: cloud ? [id] : [],
                                                  cloudTombstones: cloudTomb ? [id] : [], localTombstones: localTomb ? [id] : [])
            let tomb = cloudTomb || localTomb
            let label = "local=\(local) cloud=\(cloud) cloudTomb=\(cloudTomb) localTomb=\(localTomb)"
            XCTAssertEqual(plan.upload, local && !cloud && !tomb ? [id] : [], "upload \(label)")
            XCTAssertEqual(plan.download, cloud && !local && !tomb ? [id] : [], "download \(label)")
            XCTAssertEqual(plan.removeLocally, local && tomb ? [id] : [], "removeLocally \(label)")
            XCTAssertEqual(plan.pushTombstones, localTomb && !cloudTomb ? [id] : [], "pushTombstones \(label)")
        }
        // 새 기기 복원: 로컬이 비어 있으면 클라우드 전부를 내려받는다(툼스톤 제외).
        let a = UUID(), b = UUID(), c = UUID()
        let restore = ImportedDiveCloudSync.plan(localIDs: [], cloudIDs: [a, b], cloudTombstones: [c], localTombstones: [])
        XCTAssertEqual(Set(restore.download), [a, b])
        XCTAssertTrue(restore.upload.isEmpty && restore.removeLocally.isEmpty && restore.pushTombstones.isEmpty)
    }

    // MARK: - Known duplicates (io review)

    /// 중복으로 버린 클라우드 레코드는 다시 내려받지 않는다 — 그 밖의 계획은 그대로(32가지 조합 전부).
    func testPlanNeverRedownloadsAKnownDuplicateAndChangesNothingElse() {
        for mask in 0..<32 {
            let local = mask & 1 != 0, cloud = mask & 2 != 0, cloudTomb = mask & 4 != 0, localTomb = mask & 8 != 0
            let known = mask & 16 != 0
            let id = UUID()
            let plan = ImportedDiveCloudSync.plan(localIDs: local ? [id] : [], cloudIDs: cloud ? [id] : [],
                                                  cloudTombstones: cloudTomb ? [id] : [], localTombstones: localTomb ? [id] : [],
                                                  knownDuplicates: known ? [id] : [])
            let without = ImportedDiveCloudSync.plan(localIDs: local ? [id] : [], cloudIDs: cloud ? [id] : [],
                                                     cloudTombstones: cloudTomb ? [id] : [], localTombstones: localTomb ? [id] : [])
            let label = "local=\(local) cloud=\(cloud) cloudTomb=\(cloudTomb) localTomb=\(localTomb) known=\(known)"
            XCTAssertEqual(plan.download, known ? [] : without.download, "download \(label)")
            XCTAssertEqual(plan.upload, without.upload, "upload \(label)")
            XCTAssertEqual(plan.removeLocally, without.removeLocally, "removeLocally \(label)")
            XCTAssertEqual(plan.pushTombstones, without.pushTombstones, "pushTombstones \(label)")
        }
        // 두 기기가 같은 파일을 따로 가져온 경우: 상대 기기의 사본(x)은 한 번 버린 뒤로 받지 않고, 새 다이브(y)만 받는다.
        let x = UUID(), y = UUID()
        let second = ImportedDiveCloudSync.plan(localIDs: [], cloudIDs: [x, y], cloudTombstones: [], localTombstones: [],
                                                knownDuplicates: [x])
        XCTAssertEqual(second.download, [y])
    }

    func testKnownDuplicatesAddTheRejectedAndPruneRecordsThatLeftTheCloud() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: [], cloudIDs: [a, b], rejected: [a]), [a],
                       "이번에 버린 사본을 기억한다")
        XCTAssertEqual(ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: [a, c], cloudIDs: [a, b], rejected: [b]), [a, b],
                       "클라우드에서 사라진 레코드(c)는 가지를 친다 — 집합이 무한히 자라지 않게")
        XCTAssertEqual(ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: [a], cloudIDs: [a], rejected: []), [a],
                       "버린 쪽이 클라우드에 남아 있는 동안은 계속 기억한다(이긴 쪽을 지워도 되살리지 않는다)")
    }

    func testMergeReportsWhichCandidatesItRejectedAsDuplicates() {
        let kept = dive()
        var twin = dive()
        twin.id = UUID()
        twin.date = kept.date.addingTimeInterval(40)
        var other = dive()
        other.id = UUID()
        other.date = kept.date.addingTimeInterval(6 * 3600)
        let outcome = ImportedDiveMerge.merge(candidates: [twin, other], imported: [kept], logs: [])
        XCTAssertEqual(outcome.duplicateIDs, [twin.id])
        XCTAssertEqual(outcome.duplicates, 1)
        XCTAssertEqual(outcome.added, 1)
    }

    func testDuplicateFileIsASnapshotAndIsRemovedByAccountDeletion() async throws {
        let dir = try tempDir()
        let store = ImportedDiveLogStore()
        let a = UUID(), b = UUID()
        let url = dir.appendingPathComponent(ImportedDiveLogStore.cloudDuplicateFileName)
        try await store.saveCloudDuplicates([a, b], revision: 1, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.loadCloudDuplicates(from: dir), [a, b])
        try await store.saveCloudDuplicates([b], revision: 3, in: dir)
        try await store.saveCloudDuplicates([a], revision: 2, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.loadCloudDuplicates(from: dir), [b], "늦게 도착한 옛 스냅숏이 가지치기를 되돌렸다")
        XCTAssertTrue(ImportedDiveLogStore.allFileURLs(in: dir).map(\.lastPathComponent).contains(ImportedDiveLogStore.cloudDuplicateFileName),
                      "계정 삭제 목록에 들어 있다")

        try await store.deleteAll(revision: 5, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "계정 삭제가 중복 기록도 지운다")
        try await store.saveCloudDuplicates([a], revision: 4, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "계정 삭제 전에 만들어진 쓰기가 파일을 되살렸다")
        try await store.saveCloudDuplicates([a], revision: 6, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.loadCloudDuplicates(from: dir), [a])
        try await store.saveCloudDuplicates([], revision: 7, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "빈 집합은 흔적을 남기지 않는다(소유권 판정)")

        try JSONEncoder().encode(["not-a-uuid", b.uuidString]).write(to: url)
        XCTAssertEqual(ImportedDiveLogStore.loadCloudDuplicates(from: dir), [b], "잘못된 항목 하나가 집합 전체를 버리지 않는다")
    }

    func testSyncReadsAndRecordsTheKnownDuplicates() throws {
        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        let sync = try region(ext, from: "func syncImportedDivesThrowing() async throws {", to: "private func commitImportedLogs(")
        let read = try XCTUnwrap(sync.range(of: "let knownDuplicates = await ImportedDiveLogStore.shared.readCloudDuplicates()"))
        let plan = try XCTUnwrap(sync.range(of: "knownDuplicates: knownDuplicates)"), "계획이 기억한 중복을 받지 않는다")
        let merge = try XCTUnwrap(sync.range(of: "rejected = Set(outcome.duplicateIDs)"), "버린 사본의 ID를 모으지 않는다")
        let after = try XCTUnwrap(sync.range(of: "ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: knownDuplicates,"))
        let save = try XCTUnwrap(sync.range(of: "try await ImportedDiveLogStore.shared.saveCloudDuplicates(updatedDuplicates, revision: ImportedDiveLogRevision.next())"))
        XCTAssertLessThan(read.lowerBound, plan.lowerBound)
        XCTAssertLessThan(plan.lowerBound, merge.lowerBound)
        XCTAssertLessThan(merge.lowerBound, after.lowerBound)
        XCTAssertLessThan(after.lowerBound, save.lowerBound)
        XCTAssertFalse(sync.contains("guard !fresh.isEmpty else { return }"),
                       "새 다이브가 없을 때 일찍 돌아가면 클라우드에서 사라진 ID의 가지치기가 영영 안 된다")
    }

    // MARK: - Local tombstones

    func testTombstoneFileMergesAppendsAndIsRemovedByAccountDeletion() async throws {
        let dir = try tempDir()
        let store = ImportedDiveLogStore()
        let a = UUID(), b = UUID()
        let t1 = Date(timeIntervalSince1970: 1_790_000_000)
        try await store.appendCloudTombstones([ImportedDiveCloudTombstone(id: a, deletedAt: t1)], revision: 1, in: dir)
        // 늦게 도착한 앞 순번의 추가도 합친다(툼스톤은 스냅숏이 아니라 추가). 같은 ID는 먼저 지운 시각.
        try await store.appendCloudTombstones([ImportedDiveCloudTombstone(id: b, deletedAt: t1),
                                               ImportedDiveCloudTombstone(id: a, deletedAt: t1.addingTimeInterval(60))],
                                              revision: 1, in: dir)
        let loaded = ImportedDiveLogStore.loadCloudTombstones(from: dir)
        XCTAssertEqual(Set(loaded.map(\.id)), [a, b])
        XCTAssertEqual(loaded.first { $0.id == a }?.deletedAt, t1)
        XCTAssertTrue(ImportedDiveLogStore.allFileURLs(in: dir).map(\.lastPathComponent).contains(ImportedDiveLogStore.cloudTombstoneFileName))

        try await store.deleteAll(revision: 5, in: dir)
        XCTAssertTrue(ImportedDiveLogStore.loadCloudTombstones(from: dir).isEmpty, "계정 삭제가 툼스톤 파일도 지운다")
        try await store.appendCloudTombstones([ImportedDiveCloudTombstone(id: a, deletedAt: t1)], revision: 4, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(ImportedDiveLogStore.cloudTombstoneFileName).path),
                       "계정 삭제 전에 만들어진 추가가 파일을 되살렸다")
        try await store.appendCloudTombstones([ImportedDiveCloudTombstone(id: b, deletedAt: t1)], revision: 6, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.loadCloudTombstones(from: dir).map(\.id), [b])
    }

    func testLedgerHoldsDeletionsInMemoryOnlyForTheSameDataGeneration() throws {
        let dir = try tempDir()
        let ledger = ImportedDiveCloudTombstoneLedger()
        let owner = iPhoneDiveViewModel.DataWorkContext(generation: 1, ownerToken: "owner-a")
        let a = UUID()
        ledger.record(ids: [a], context: owner, directory: dir)
        XCTAssertEqual(ledger.added(for: owner).map(\.id), [a], "파일 쓰기가 끝나기 전에도 계획에 들어간다(메모리)")
        let nextGeneration = iPhoneDiveViewModel.DataWorkContext(generation: 2, ownerToken: "owner-a")
        XCTAssertTrue(ledger.added(for: nextGeneration).isEmpty, "로그아웃·계정 전환·계정 삭제 뒤에는 넘기지 않는다")
        XCTAssertTrue(ledger.added(for: owner).isEmpty, "세대가 바뀌면 버린다(되돌아와도 복원하지 않는다 — 파일이 원본)")
    }
}
