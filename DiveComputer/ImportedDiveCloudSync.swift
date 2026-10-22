//
//  ImportedDiveCloudSync.swift
//  DiveComputer (iPhone)
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §7): 가져온 다이브의 CloudKit 동기화.
//  **2.2 cloudon (오너 추가 결정 3, 2026-09-28): 오너가 두 레코드 타입을 Production에 배포했고 게이트가 열렸다.**
//
//  왜 게이트인가 — CloudKit Production 스키마는 잠겨 있고, 정의되지 않은 필드·레코드 타입이 든 저장을 거부한다.
//  Development는 첫 쓰기에서 필드를 자동으로 만들기 때문에 시뮬레이터·디버그 빌드에서는 멀쩡하고, TestFlight·App Store
//  빌드에서만 실패한다(CLAUDE.md — 43b4d3e의 dataOwnerToken 사고). 게다가 계정 삭제는 레코드 타입마다 CKQuery를
//  돌리는데, Production에 없는 타입을 조회하면 오류가 나 **계정 삭제 전체가 실패**한다. 그래서 배포 전(`fieldsDeployed = false`)
//  에는 이 파일의 어떤 네트워크 경로도 돌지 않았고, 계정 삭제 목록에도 이 타입들이 들어가지 않았다(`accountDeletionRecordTypes`).
//  되돌리는 한 줄(false)도 그대로 안전하다.
//
//  배포 순서(오너 — 2026-09-28 완료, 기록): Development에 두 레코드 타입과 필드 추가 → Save Changes → 두 타입의 recordName을
//  Queryable 인덱스로 → Deploy Schema Changes… → 그 다음에 `fieldsDeployed = true`, 배포 목록에 같은 목록을 옮겼고(지금은
//  DiveComputerTests/CloudKitSchemaParityTests의 `importedDiveFields` · `importedDiveDeletionFields` — 리뷰 반영 2026-09-28로 오너가 지목한
//  그 파일에 모았다. ImportedDiveCloudSyncTests가 그 두 선언과 `pendingSchema`를 대조한다), `import.footer`를 동기화 문구
//  (`import.footer_synced`)로 바꾸는 게이트도 같이 켜졌다.
//  Production 필드는 지울 수 없다 — 이름·타입을 바꾸지 말 것. ⚠️ recordName Queryable 인덱스는 이 저장소에서 확인할 수 없다:
//  빠져 있으면 동기화의 CKQuery와 계정 삭제의 CKQuery가 실패한다. 계정 삭제는 이 타입들을 핵심 기록보다 먼저 지우므로
//  (CloudKitManager.deleteAllUserRecordsThrowing) 그 경우에도 아무것도 지우기 전에 멈추고 '.cloudDeleteFailed — 재시도'가 된다.
//
//  설계
//  - **자기 레코드 타입**(`ImportedDive`)이다 — `DiveLog` 레코드에 `source` 필드를 다는 방식은 쓰지 않는다. 그렇게 하면
//    이 필드를 모르는 구버전 앱(2.1 이하)이 DiveLog를 받아 가져온 다이브를 **자기 로그로** 읽고, 비행금지·조직 이력·
//    PersonalBaseline에 넣는다. 타입이 다르면 구버전은 이 레코드를 조회조차 하지 않는다.
//  - 출처 메타데이터는 CloudKit 필드로 보존한다: `source` = "imported", `sourceFormat`(uddf), `sourceName`(원본 소프트웨어),
//    `sourceSoftwareVersion`, `sourceComputer`(원본 기기). 다이브 본문(샘플 포함)은 앱 저장본과 같은 JSON 코덱으로
//    `payload` 자산 하나에 싣는다 — 1 Hz 프로파일은 수천 샘플이라 레코드 1 MB 한도를 넘을 수 있고, 앞으로 필드가
//    늘어도(시간대 등) Production 스키마를 다시 배포하지 않아도 된다(ImportedDiveLog의 decodeIfPresent 규칙이 그대로 적용).
//  - 소유권: 모든 인코더가 `AccountDataOwnership.stamp`, 모든 디코더가 `canDecode`를 거친다(다른 레코드 타입과 같다).
//  - 동기화는 상태가 없다(워터마크 없음): 매번 클라우드의 ID 목록·툼스톤과 로컬을 비교해 계획(`plan`)을 세운다.
//    삭제는 로컬 툼스톤(`ImportedDiveCloudTombstoneLedger`, 파일은 ImportedDiveLogStore가 관리 — 계정 삭제가 함께 지운다)
//    으로 기억해, 오프라인에서 지운 다이브가 다음 동기화에서 클라우드 사본으로 되살아나지 않게 한다.
//  - 중복으로 버린 클라우드 사본도 기억한다(io 리뷰, `knownDuplicates` — 파일은 ImportedDiveLogStore, 계정 삭제가 함께 지운다).
//    상태 없는 계획만으로는 다른 기기가 따로 가져온 같은 다이브를 매 동기화마다 '클라우드에만 있음'으로 보고 본문을 다시 받았다.
//  - 안전 계산과는 무관하다: 내려받은 다이브도 `importedLogs`(별도 타입·별도 저장소)로만 들어간다.
//

#if os(iOS)
import Foundation
import CloudKit

enum ImportedDiveCloudSync {

    /// Production에 `pendingSchema`가 배포됐는가. 2.2 cloudon — 오너가 2026-09-28 배포를 마쳤다(오너 추가 결정 3).
    nonisolated static let fieldsDeployed = true

    nonisolated static let recordType = "ImportedDive"
    nonisolated static let deletionRecordType = "ImportedDiveDeletion"

    /// 다이브 레코드 이름 — 다른 레코드 타입(이 앱의 DiveLog는 UUID 그대로)과 이름 공간을 나눈다.
    nonisolated static let recordNamePrefix = "imported."
    /// 툼스톤 레코드 이름 — 다이브 레코드와 다른 이름이라, 다이브 레코드 삭제가 실패해도 이름 충돌이 없다.
    nonisolated static let deletionRecordNamePrefix = "imported-deletion."

    nonisolated static func recordName(for id: UUID) -> String { recordNamePrefix + id.uuidString }
    nonisolated static func deletionRecordName(for id: UUID) -> String { deletionRecordNamePrefix + id.uuidString }

    nonisolated static func id(fromRecordName name: String) -> UUID? {
        guard name.hasPrefix(recordNamePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(recordNamePrefix.count)))
    }

    nonisolated static func id(fromDeletionRecordName name: String) -> UUID? {
        guard name.hasPrefix(deletionRecordNamePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(deletionRecordNamePrefix.count)))
    }

    // MARK: - Schema the owner must deploy

    nonisolated struct SchemaField: Equatable {
        let recordType: String
        let name: String
        /// CloudKit Console의 필드 타입 이름.
        let type: String
    }

    /// 오너가 CloudKit Console(Development → Production)에 배포한 필드 전부(2026-09-28). 매핑이 쓰는 `record["…"]` 키와
    /// 정확히 같아야 한다(ImportedDiveCloudSyncTests). 인덱스: 두 타입 모두 `recordName` Queryable(CKQuery 전체 조회용).
    nonisolated static let pendingSchema: [SchemaField] = [
        SchemaField(recordType: recordType, name: "source", type: "String"),
        SchemaField(recordType: recordType, name: "sourceFormat", type: "String"),
        SchemaField(recordType: recordType, name: "sourceName", type: "String"),
        SchemaField(recordType: recordType, name: "sourceSoftwareVersion", type: "String"),
        SchemaField(recordType: recordType, name: "sourceComputer", type: "String"),
        SchemaField(recordType: recordType, name: "diveDate", type: "Date/Time"),
        SchemaField(recordType: recordType, name: "payload", type: "Asset"),
        SchemaField(recordType: recordType, name: "dataOwnerToken", type: "String"),
        SchemaField(recordType: deletionRecordType, name: "deletedAt", type: "Date/Time"),
        SchemaField(recordType: deletionRecordType, name: "dataOwnerToken", type: "String"),
    ]

    /// 계정 삭제가 지워야 하는 추가 레코드 타입. **배포 전에는 비어 있다** — Production에 없는 타입을 CKQuery로 조회하면
    /// 오류가 나 계정 삭제 전체가 실패한다. 배포 뒤에는 두 타입 모두(툼스톤 포함 — GDPR 잔존 방지).
    nonisolated static func accountDeletionRecordTypes(deployed: Bool = fieldsDeployed) -> [String] {
        deployed ? [recordType, deletionRecordType] : []
    }

    // MARK: - Plan (pure)

    nonisolated struct Plan: Equatable {
        /// 로컬에만 있는 다이브 — 올린다.
        var upload: [UUID] = []
        /// 클라우드에만 있는 다이브 — 내려받는다(다른 기기에서 가져왔거나, 새 기기로 복원).
        var download: [UUID] = []
        /// 다른 기기에서 지운 다이브(클라우드 툼스톤) — 로컬에서도 지운다.
        var removeLocally: [UUID] = []
        /// 이 기기에서 지운 다이브 중 클라우드에 아직 툼스톤이 없는 것 — 클라우드 사본을 지우고 툼스톤을 올린다.
        var pushTombstones: [UUID] = []
    }

    /// 순수 판정 — 툼스톤(어느 쪽이든)이 있는 ID는 절대 올리거나 내려받지 않는다(삭제한 다이브의 부활 방지).
    /// - knownDuplicates: v2.2 (io 리뷰) 전에 내려받았다가 이 기기의 기록(이 앱의 로그 또는 이 기기에서 가져온 같은 다이브)과
    ///   중복이라 버린 클라우드 레코드 ID. 상태 없는 계획은 그런 레코드를 매번 '클라우드에만 있음'으로 보고 본문(1 Hz 프로파일)을
    ///   영원히 다시 내려받았다 — 두 기기가 같은 파일을 따로 가져오면 동기화마다 상대 기기의 사본 전부를 받아 전부 버렸다.
    ///   내려받기에서만 뺀다(로컬에 없는 ID라 올리기·로컬 삭제와는 무관하고, 툼스톤 반영도 그대로다).
    nonisolated static func plan(localIDs: Set<UUID>,
                                 cloudIDs: Set<UUID>,
                                 cloudTombstones: Set<UUID>,
                                 localTombstones: Set<UUID>,
                                 knownDuplicates: Set<UUID> = []) -> Plan {
        let tombstoned = cloudTombstones.union(localTombstones)
        func sorted(_ s: Set<UUID>) -> [UUID] { s.sorted { $0.uuidString < $1.uuidString } }
        return Plan(
            upload: sorted(localIDs.subtracting(cloudIDs).subtracting(tombstoned)),
            download: sorted(cloudIDs.subtracting(localIDs).subtracting(tombstoned).subtracting(knownDuplicates)),
            removeLocally: sorted(localIDs.intersection(tombstoned)),
            pushTombstones: sorted(localTombstones.subtracting(cloudTombstones)))
    }

    /// 동기화 뒤의 '중복으로 버린 클라우드 레코드' 집합 — 이번에 버린 것을 더하고, 클라우드에서 사라진 레코드(원래 기기가 지웠다)는
    ///   뺀다(집합이 무한히 자라지 않게). 이 기기에서 이긴 쪽을 나중에 지워도 버린 사본은 계속 받지 않는다 — 사용자는 그 다이브를
    ///   지웠고, 다른 기기의 사본이 되살아나면 안 된다.
    nonisolated static func knownDuplicatesAfterSync(previous: Set<UUID>, cloudIDs: Set<UUID>, rejected: Set<UUID>) -> Set<UUID> {
        previous.intersection(cloudIDs).union(rejected.intersection(cloudIDs))
    }

    // MARK: - Network (every entry point checks the gate first)

    nonisolated struct RemoteState: Equatable {
        var diveIDs: Set<UUID>
        var tombstoneIDs: Set<UUID>
    }

    /// 클라우드의 다이브 ID와 툼스톤 ID — 본문(자산)은 받지 않는다. 백업이 꺼졌거나 iCloud를 쓸 수 없으면 nil.
    @MainActor
    static func fetchRemoteStateThrowing() async throws -> RemoteState? {
        guard fieldsDeployed else { return nil }
        guard await CloudKitManager.shared.auxiliarySyncAvailable() else { return nil }
        let dives = try await CloudKitManager.shared.fetchAuxiliaryRecordsThrowing(recordType: recordType,
                                                                                   desiredKeys: ["dataOwnerToken"])
        let tombstones = try await CloudKitManager.shared.fetchAuxiliaryRecordsThrowing(recordType: deletionRecordType,
                                                                                        desiredKeys: ["dataOwnerToken", "deletedAt"])
        // 소유권: 다른 소유자가 찍힌 레코드는 없는 것으로 본다(canDecode가 세션 업로드도 막는다).
        let diveIDs = dives.filter { AccountDataOwnership.canDecode($0) }.compactMap { id(fromRecordName: $0.recordID.recordName) }
        let tombstoneIDs = tombstones.compactMap { ImportedDiveCloudTombstone.from(record: $0)?.id }
        return RemoteState(diveIDs: Set(diveIDs), tombstoneIDs: Set(tombstoneIDs))
    }

    /// 다이브를 올린다 — 본문은 임시 파일의 JSON 자산. 한 번에 25개씩(자산 크기 상한), 끝나면 임시 파일을 지운다.
    @MainActor
    static func uploadThrowing(_ dives: [ImportedDiveLog]) async throws {
        guard fieldsDeployed, !dives.isEmpty else { return }
        guard !AccountDataOwnership.rejectedForeignCloudRecord else { return }
        let dir = payloadDirectory()
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for start in stride(from: 0, to: dives.count, by: 25) {
            let chunk = Array(dives[start..<min(start + 25, dives.count)])
            let records = try chunk.map { try $0.cloudRecord(payloadDirectory: dir) }
            try await CloudKitManager.shared.saveAuxiliaryRecordsThrowing(records)
        }
    }

    /// 클라우드에만 있는 다이브를 내려받는다. 소유자가 다르거나 본문을 읽지 못한 레코드는 건너뛴다(로컬을 덮지 않는다).
    @MainActor
    static func downloadThrowing(ids: [UUID]) async throws -> [ImportedDiveLog] {
        guard fieldsDeployed, !ids.isEmpty else { return [] }
        var out: [ImportedDiveLog] = []
        for start in stride(from: 0, to: ids.count, by: 25) {
            let names = ids[start..<min(start + 25, ids.count)].map(recordName(for:))
            let records = try await CloudKitManager.shared.fetchAuxiliaryRecordsThrowing(recordNames: names)
            for record in records {
                guard let payloadURL = ImportedDiveLog.ownedPayloadURL(of: record) else { continue }
                // 자산 JSON 디코드는 메인 밖에서(수천 샘플).
                let decoded = await Task.detached(priority: .utility) {
                    ImportedDiveLog.decodePayload(at: payloadURL)
                }.value
                if let decoded, decoded.id == id(fromRecordName: record.recordID.recordName) { out.append(decoded) }
            }
        }
        return out
    }

    /// 이 기기에서 지운 다이브를 클라우드에 반영한다 — 다이브 레코드를 먼저 지우고(없으면 성공), 전부 성공한 뒤에 툼스톤을
    /// 올린다(DiveLog 툼스톤과 같은 순서: 툼스톤만 있고 레코드가 남는 기기 간 드리프트를 막는다).
    @MainActor
    static func pushTombstonesThrowing(_ tombstones: [ImportedDiveCloudTombstone]) async throws {
        guard fieldsDeployed, !tombstones.isEmpty else { return }
        guard !AccountDataOwnership.rejectedForeignCloudRecord else { return }
        for t in tombstones {
            try await CloudKitManager.shared.deleteAuxiliaryRecordIfPresentThrowing(recordName: recordName(for: t.id))
        }
        try await CloudKitManager.shared.saveAuxiliaryRecordsThrowing(tombstones.map { $0.cloudRecord() })
    }

    nonisolated static func payloadDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportedDiveCloudUpload", isDirectory: true)
    }
}

extension CloudKitRecordType {
    /// 계정 삭제(CloudKitManager.deleteAllUserRecordsThrowing)가 함께 지우는 보조 레코드 타입 — Production 배포가 끝난
    /// 것만. 게이트가 꺼져 있으면 비어 있다(ImportedDiveCloudSync.accountDeletionRecordTypes).
    static var gatedAuxiliaryRecordTypes: [String] { ImportedDiveCloudSync.accountDeletionRecordTypes() }
}

/// v2.2 (io): 가져온 다이브가 '어디에 있는지' 말하는 문구 — 게이트가 꺼져 있는 동안은 기존 문구('이 iPhone에만, iCloud에
/// 동기화하지 않음')가 사실이고, 게이트가 켜지면 같은 순간에 'iCloud 백업에도'로 바뀐다. 게이트와 문구가 따로 놀면
/// 동기화되는 기록을 '동기화하지 않는다'고 말하거나 그 반대가 된다(ImportedDiveSyncCopyTests). 삭제 확인 두 문구는
/// 게이트에 더해 iCloud 백업 설정도 본다(`deletionReachesCloud`, io 리뷰 4).
enum ImportedDiveSyncCopy {
    static func footerKey(synced: Bool = ImportedDiveCloudSync.fieldsDeployed) -> String {
        synced ? "import.footer_synced" : "import.footer"
    }
    static func noticeKey(synced: Bool = ImportedDiveCloudSync.fieldsDeployed) -> String {
        synced ? "imported.notice_synced" : "imported.notice"
    }
    /// 삭제 확인은 '지금 지우면 iCloud 백업의 사본도 지워지는가'를 말한다 — 게이트가 켜져 있고 **iCloud 백업이 켜져 있을 때만**
    ///   그렇다(io 리뷰 4). 백업이 꺼져 있으면 툼스톤은 이 기기에 남았다가 백업을 다시 켠 뒤의 동기화에서야 올라가고
    ///   (`auxiliarySyncAvailable`이 false), 그동안 클라우드 사본은 그대로다 — 'iCloud 백업에서도 삭제'는 거짓이 된다.
    ///   각주·안내 문구는 이미 '백업이 켜져 있으면'이라고 조건을 달았으므로 백업 설정과 무관하다.
    static func deletionReachesCloud(synced: Bool = ImportedDiveCloudSync.fieldsDeployed, backupEnabled: Bool) -> Bool {
        synced && backupEnabled
    }
    static func deleteAllMessageKey(synced: Bool = ImportedDiveCloudSync.fieldsDeployed, backupEnabled: Bool) -> String {
        deletionReachesCloud(synced: synced, backupEnabled: backupEnabled) ? "import.delete_all_message_synced" : "import.delete_all_message"
    }
    static func deleteMessageKey(synced: Bool = ImportedDiveCloudSync.fieldsDeployed, backupEnabled: Bool) -> String {
        deletionReachesCloud(synced: synced, backupEnabled: backupEnabled) ? "imported.delete_message_synced" : "imported.delete_message"
    }
}

// MARK: - Record mapping

extension ImportedDiveLog {

    /// ImportedDiveLog → CKRecord. 본문은 저장본과 같은 JSON 코덱으로 `payload` 자산에, 출처 메타데이터는 필드로.
    /// - payloadDirectory: 자산 파일을 쓸 임시 폴더(저장이 끝날 때까지 남아 있어야 한다 — 호출자가 지운다).
    @MainActor
    func cloudRecord(payloadDirectory: URL, stamp: @MainActor (CKRecord) -> Void = AccountDataOwnership.stamp) throws -> CKRecord {
        let recordID = CKRecord.ID(recordName: ImportedDiveCloudSync.recordName(for: id))
        let record = CKRecord(recordType: ImportedDiveCloudSync.recordType, recordID: recordID)
        record["source"] = ImportedDiveLog.sourceKind as NSString
        record["sourceFormat"] = sourceFormat as NSString
        record["sourceName"] = sourceName as NSString
        record["sourceSoftwareVersion"] = sourceSoftwareVersion.map { $0 as NSString }
        record["sourceComputer"] = sourceComputer.map { $0 as NSString }
        record["diveDate"] = date as NSDate
        let fileURL = payloadDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        try JSONEncoder().encode(self).write(to: fileURL, options: [.atomic])
        record["payload"] = CKAsset(fileURL: fileURL)
        stamp(record)
        return record
    }

    /// 소유권·출처를 확인한 레코드의 본문 자산 파일 — 다른 소유자·다른 출처·자산 없음이면 nil.
    @MainActor
    static func ownedPayloadURL(of record: CKRecord,
                                canDecode: @MainActor (CKRecord) -> Bool = AccountDataOwnership.canDecode) -> URL? {
        guard record.recordType == ImportedDiveCloudSync.recordType else { return nil }
        guard canDecode(record) else { return nil }
        guard record["source"] as? String == ImportedDiveLog.sourceKind else { return nil }
        return (record["payload"] as? CKAsset)?.fileURL
    }

    /// 본문 JSON 디코드 — 앱 저장본과 같은 디코더(decodeIfPresent)라 앞으로 늘어나는 필드도 옛 레코드를 버리지 않는다.
    nonisolated static func decodePayload(at url: URL) -> ImportedDiveLog? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ImportedDiveLog.self, from: data)
    }

    /// CKRecord → ImportedDiveLog(동기 — 테스트·소량용). 네트워크 경로는 디코드를 메인 밖으로 보내는 `downloadThrowing`.
    @MainActor
    static func from(cloudRecord record: CKRecord,
                     canDecode: @MainActor (CKRecord) -> Bool = AccountDataOwnership.canDecode) -> ImportedDiveLog? {
        guard let url = ownedPayloadURL(of: record, canDecode: canDecode),
              let dive = decodePayload(at: url),
              dive.id == ImportedDiveCloudSync.id(fromRecordName: record.recordID.recordName) else { return nil }
        return dive
    }
}

/// 가져온 다이브 삭제 툼스톤 — 로컬 파일(ImportedDiveLogStore)과 CloudKit `ImportedDiveDeletion` 레코드가 같은 모양.
nonisolated struct ImportedDiveCloudTombstone: Codable, Equatable {
    var id: UUID
    var deletedAt: Date

    init(id: UUID, deletedAt: Date) {
        self.id = id
        self.deletedAt = deletedAt
    }

    private enum CodingKeys: String, CodingKey { case id, deletedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt) ?? Date(timeIntervalSinceReferenceDate: 0)
    }
}

extension ImportedDiveCloudTombstone {
    @MainActor
    func cloudRecord(stamp: @MainActor (CKRecord) -> Void = AccountDataOwnership.stamp) -> CKRecord {
        let recordID = CKRecord.ID(recordName: ImportedDiveCloudSync.deletionRecordName(for: id))
        let record = CKRecord(recordType: ImportedDiveCloudSync.deletionRecordType, recordID: recordID)
        record["deletedAt"] = deletedAt as NSDate
        stamp(record)
        return record
    }

    @MainActor
    static func from(record: CKRecord, canDecode: @MainActor (CKRecord) -> Bool = AccountDataOwnership.canDecode) -> ImportedDiveCloudTombstone? {
        guard record.recordType == ImportedDiveCloudSync.deletionRecordType, canDecode(record),
              let id = ImportedDiveCloudSync.id(fromDeletionRecordName: record.recordID.recordName) else { return nil }
        let deletedAt = record["deletedAt"] as? Date ?? record.modificationDate ?? Date()
        return ImportedDiveCloudTombstone(id: id, deletedAt: deletedAt)
    }
}

// MARK: - Local tombstone ledger

/// 이 기기에서 지운 가져온 다이브의 툼스톤 — 메모리(이번 데이터 세대에서 추가된 것) + 파일(ImportedDiveLogStore).
///
/// 메모리 사본이 있는 이유: 삭제는 동기(메인)이고 파일 쓰기는 actor로 넘어가는 비동기다. 동기화 계획이 파일만 보면,
/// 방금 지운 다이브의 툼스톤이 아직 파일에 없어 클라우드 사본을 '새 기기 복원'으로 내려받아 되살린다.
/// 데이터 세대(DataWorkContext)가 바뀌면(로그아웃·계정 전환·계정 삭제) 메모리를 버린다 — 다른 사용자에게 넘기지 않는다.
@MainActor
final class ImportedDiveCloudTombstoneLedger {
    static let shared = ImportedDiveCloudTombstoneLedger()

    private var context: iPhoneDiveViewModel.DataWorkContext?
    private var added: [UUID: Date] = [:]

    /// 이번 세대에서 추가한 툼스톤.
    func added(for context: iPhoneDiveViewModel.DataWorkContext) -> [ImportedDiveCloudTombstone] {
        resetIfNeeded(context)
        return added.map { ImportedDiveCloudTombstone(id: $0.key, deletedAt: $0.value) }
    }

    /// 삭제를 기록한다 — 메모리에 즉시, 파일에는 actor를 거쳐(기존 툼스톤과 합쳐 쓴다).
    /// - directory: 툼스톤 파일 폴더(테스트는 임시 폴더를 넘긴다 — 테스트 호스트 앱의 저장소를 더럽히지 않게).
    func record(ids: [UUID], context: iPhoneDiveViewModel.DataWorkContext, at date: Date = Date(),
                directory: URL? = ImportedDiveLogStore.defaultDirectory()) {
        guard !ids.isEmpty else { return }
        resetIfNeeded(context)
        let new = ids.map { ImportedDiveCloudTombstone(id: $0, deletedAt: date) }
        for t in new where added[t.id] == nil { added[t.id] = t.deletedAt }
        let revision = ImportedDiveLogRevision.next()
        Task.detached(priority: .utility) {
            try? await ImportedDiveLogStore.shared.appendCloudTombstones(new, revision: revision, in: directory)
        }
    }

    private func resetIfNeeded(_ context: iPhoneDiveViewModel.DataWorkContext) {
        guard self.context != context else { return }
        self.context = context
        added = [:]
    }
}
#endif
