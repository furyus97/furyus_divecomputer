//
//  CloudKitManager.swift
//  DiveComputer
//
//  CloudKit Private Database 동기화 매니저
//  오프라인 우선: UserDefaults가 1차 저장소, CloudKit은 동기화 레이어
//

#if os(iOS)
import Foundation
import CloudKit
import Combine

// MARK: - 동기화 상태

enum SyncStatus: Equatable {
    case idle
    case syncing
    case error(String)
}

// MARK: - Cloud Sync Errors

/// v4.0.8 (audit fix): 부분 실패를 호출자에게 전파하기 위한 명시적 에러 타입.
/// `prepareCloudSync` 가 한 단계라도 실패하면 throttle 미세팅 → 다음 foreground 자동 재시도.
enum CloudSyncError: Error {
    case iCloudUnavailable
    case backupDisabled
    // v1.2 (2026-06 P0): 디코드 실패(skip)된 레코드가 있는 '불완전한' 클라우드 읽기.
    //   .replace(로컬 전체 교체) 경로에서만 strict:true로 throw해 로컬 파괴를 막는다.
    //   비-strict(.merge/fullSync)는 forward-compat로 계속 skip 허용.
    case partialDecodeFailure
}

/// v1.2 (2026-08 timeout-hardening): 구조화된 task group은 먼저 끝난 child가 있어도
/// scope를 빠져나가기 전에 취소된 다른 child의 종료를 기다린다. CloudKit 호출이 취소에
/// 협조하지 않으면 "8초 timeout" 자체가 같이 멈추므로, 공유 probe의 waiter만 timeout하고
/// 실제 OS 호출은 단 하나로 유지한다.
private enum CloudKitAccountStatusProbeOutcome {
    case result(Bool)
    case timedOut
}

/// OS accountStatus 호출 하나를 모든 동시/후속 waiter가 공유한다. 각 waiter는 8초 뒤 UI를
/// 풀 수 있지만, 실제 OS 호출은 완료될 때까지 manager에 남아 재시도마다 wedged Task가 늘지 않는다.
@MainActor
private final class CloudKitAccountStatusProbe {
    private var result: Bool?
    private var waiters: [UUID: CheckedContinuation<CloudKitAccountStatusProbeOutcome, Never>] = [:]

    func wait(timeoutNanoseconds: UInt64) async -> CloudKitAccountStatusProbeOutcome {
        if let result { return .result(result) }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                self?.timeOutWaiter(id)
            }
        }
    }

    func resolve(_ value: Bool) {
        guard result == nil else { return }
        result = value
        let pending = Array(waiters.values)
        waiters.removeAll()
        pending.forEach { $0.resume(returning: .result(value)) }
    }

    private func timeOutWaiter(_ id: UUID) {
        guard result == nil, let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: .timedOut)
    }
}

// MARK: - CloudKit Manager

@MainActor
final class CloudKitManager: ObservableObject {
    static let shared = CloudKitManager()

    @Published var syncStatus: SyncStatus = .idle
    @Published private(set) var isICloudAvailable: Bool = false
    @Published private(set) var lastSyncDate: Date? = UserDefaults.standard.object(forKey: "lastCloudKitSyncDate") as? Date
    @Published var backupEnabled: Bool = UserDefaults.standard.object(forKey: "iCloudDiveLogBackupEnabled") as? Bool ?? true

    // CloudKit 컨테이너 및 데이터베이스
    private let container = CKContainer(identifier: "iCloud.furyus.dev.DiveComputer1")
    private var privateDB: CKDatabase { container.privateCloudDatabase }

    // v1.1.2 (2026-06 prune): 삭제 툼스톤을 영구 정리해도 안전한 최소 나이(초). 보수적으로 180일 —
    //   이 캡을 넘긴 툼스톤은 사용자의 모든 기기가 이미 흡수했다고 간주(기기간 동기 간극의 현실적 상한을
    //   크게 상회). 캡 미만 툼스톤은 종전대로 매 동기에 클라우드 레코드 삭제+재저장돼 교차기기 부활을 막는다.
    private static let tombstonePruneAgeCap: TimeInterval = 180 * 24 * 60 * 60

    // 마지막 동기화 시간 (증분 동기화용)
    private let lastSyncDateKey = "lastCloudKitSyncDate"
    /// v2.0.1 (감사 P1): **로그 업로드 전용** 워터마크 — fetch/툼스톤 동기화와 분리한다.
    ///
    ///   `lastCloudKitSyncDate`는 markSyncCompleted()가 올리는데, 그 호출자는 업로드만이 아니다:
    ///   fullSync(fetch 직후), 툼스톤 동기화, noteSuccessfulSync가 모두 같은 값을 전진시킨다.
    ///   그래서 12:00에 저장된 워치 다이브가 폰에 12:03:20에 배달되면, 12:03의 fullSync가 이미
    ///   워터마크를 올려놓아 `modifiedDate > lastSync`가 거짓이 되고 그 다이브는 **영영 업로드되지
    ///   않는다** — 그런데 화면에는 SYNCED로 표시된다. 기기를 바꾸면 그대로 유실이다.
    ///
    ///   기본값을 .distantPast로 두는 것은 의도적이다: 업데이트 후 첫 동기화가 옛 공유 워터마크
    ///   때문에 좌초해 있던 로그들을 한 번 걷어 올린다. CKRecord 저장은 recordName 기준 멱등이라
    ///   재업로드는 안전하고, 이 앱의 로그 수(수십~수백)에서 1회 비용은 유실 위험보다 작다.
    private let lastLogUploadDateKey = "lastCloudKitLogUploadDate"
    private let backupEnabledKey = "iCloudDiveLogBackupEnabled"

    // v1.1.4 (2026-07 RCA): 계정상태 짧은 캐시 — 한 백업 사이클이 accountStatus()를 18회 라이브 호출해,
    //   일시적 flaky 응답 하나가 전체 작업을 중단시키던 것을 합친다(TTL 내 재사용).
    private var cachedAccountAvailable: Bool?
    private var cachedAccountAt: Date?
    private let accountCacheTTL: TimeInterval = 5.0
    /// accountStatus OS 호출은 취소 비협조 가능성이 있어 프로세스당 하나만 in-flight로 유지한다.
    private var accountStatusProbe: CloudKitAccountStatusProbe?

    private init() {}

    // MARK: - 계정 상태 확인

    /// - Parameter force: true면 캐시 무시하고 라이브 재확인(사용자 '지금 백업'/포그라운드 재검사 등).
    func checkAccountStatus(force: Bool = false) async -> Bool {
        if !force, let at = cachedAccountAt, let cached = cachedAccountAvailable,
           Date().timeIntervalSince(at) < accountCacheTTL {
            isICloudAvailable = cached
            return cached
        }
        switch await accountStatusWithTimeout() {
        case .result(let available):
            cachedAccountAvailable = available
            cachedAccountAt = Date()
            isICloudAvailable = available
            return available
        case .timedOut:
            // timeout은 실제 iCloud unavailable 결과가 아니다. false를 캐시하면 OS probe가 바로 뒤늦게
            // 성공한 경우에도 오래된 timeout이 최신 결과를 덮을 수 있으므로 UI 상태만 보수적으로 내린다.
            isICloudAvailable = false
            return false
        }
    }

    /// v1.1.4 (2026-07 RCA): 타임아웃 래핑 — container.accountStatus()가 무한 대기(cloudd/네트워크 wedge)해
    ///   isPreparingCloudSync 플래그가 stranded되어 "이미 동기화 진행 중" 레이스/멈춘 오버레이가 나던 것 방지.
    ///   8초 내 응답 없으면 false(하드 실패 아님 — 상위에서 iCloudUnavailable→계정 안내로 분류, 다음에 재시도).
    private func accountStatusWithTimeout() async -> CloudKitAccountStatusProbeOutcome {
        let probe: CloudKitAccountStatusProbe
        if let existing = accountStatusProbe {
            probe = existing
        } else {
            let created = CloudKitAccountStatusProbe()
            accountStatusProbe = created
            // 새 live probe가 시작되면 이전 cache는 더 이상 진실로 사용하지 않는다.
            cachedAccountAvailable = nil
            cachedAccountAt = nil

            let systemTask = Task { [container] in
                (try? await container.accountStatus()) == .available
            }
            Task { @MainActor [weak self, weak created] in
                let available = await systemTask.value
                guard let self, let created else { return }
                created.resolve(available)
                // 같은 probe가 여전히 최신일 때만 cache/UI를 commit한다. force 호출도 기존
                // in-flight에 합류하므로 완료 역순으로 오래된 결과가 덮는 경로가 없다.
                if self.accountStatusProbe === created {
                    self.accountStatusProbe = nil
                    self.cachedAccountAvailable = available
                    self.cachedAccountAt = Date()
                    self.isICloudAvailable = available
                }
            }
            probe = created
        }
        return await probe.wait(timeoutNanoseconds: 8_000_000_000)
    }

    func refreshAccountStatus() async {
        _ = await checkAccountStatus(force: true)
    }

    func setBackupEnabled(_ enabled: Bool) {
        backupEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: backupEnabledKey)
    }

    // MARK: - DiveLog 동기화

    /// 다이브 로그 일괄 업로드 (마이그레이션용) — best-effort, 실패해도 throw 안 함.
    /// 부분 실패 검출이 필요한 경로(prepareCloudSync 등)는 `batchUploadDiveLogsThrowing` 사용.
    func batchUploadDiveLogs(_ logs: [DiveLog]) async {
        try? await batchUploadDiveLogsThrowing(logs)
    }

    /// v4.0.8 (audit fix): 부분 실패를 호출자에게 전파하는 throwing 변형.
    /// `prepareCloudSync` 가 lastCloudSyncAt 을 마킹하기 전 호출하여, 한 단계라도 실패하면
    /// throttle 을 미세팅 → 다음 foreground 에서 자동 재시도.
    func batchUploadDiveLogsThrowing(_ logs: [DiveLog]) async throws {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else {
            throw CloudSyncError.iCloudUnavailable
        }
        guard !logs.isEmpty else { return }
        syncStatus = .syncing
        defer { syncStatus = .idle }

        let records = logs.map { $0.toCKRecord() }
        try await saveBatchThrowing(records: records)
        dlog("☁️ 다이브 로그 \(logs.count)개 CloudKit 업로드 완료")
    }

    /// 변경된 다이브 로그 동기화 (증분) — fire-and-forget 변형 (에러 무시)
    func syncDiveLogs(_ logs: [DiveLog]) async {
        try? await syncDiveLogsThrowing(logs)
    }

    /// v1.2 (2026-06 실사용 점검): throwing 변형 추가 — saveLogs의 디바운스 업로드가
    /// 실패(오프라인/계정 미가용)를 홈 cloudSyncStatus 인디케이터로 표면화할 수 있게.
    /// 기존 non-throwing 단독 구조는 에러를 삼켜(게다가 아래 .idle 리셋이 syncStatus의
    /// .error도 덮어씀) 오프라인 보트에서도 '백업 완료' 착시를 만들었다.
    func syncDiveLogsThrowing(_ logs: [DiveLog]) async throws {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        guard !logs.isEmpty else { return }

        // 최근 수정된 로그만 업로드 (마지막 **업로드** 이후 — fetch/툼스톤은 이 값을 올리지 않는다)
        let lastUpload = UserDefaults.standard.object(forKey: lastLogUploadDateKey) as? Date ?? .distantPast
        let recentLogs = logs.filter { $0.modifiedDate > lastUpload }

        guard !recentLogs.isEmpty else { return }

        syncStatus = .syncing
        let records = recentLogs.map { $0.toCKRecord() }

        do {
            try await saveBatchThrowing(records: records)
            // Only advance the watermarks if ALL records saved successfully.
            // v2.0.1 (감사 P1): 업로드 워터마크는 여기서만 전진한다.
            UserDefaults.standard.set(Date(), forKey: lastLogUploadDateKey)
            markSyncCompleted()
        } catch {
            handleCloudKitError(error)
            syncStatus = .idle
            throw error
        }

        syncStatus = .idle
    }

    /// CloudKit에서 다이브 로그 가져오기 (cursor-based pagination)
    func fetchDiveLogs() async -> [DiveLog] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { return [] }
        let query = CKQuery(
            recordType: CloudKitRecordType.diveLog,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        do {
            var logs: [DiveLog] = []
            let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
            for (_, result) in results {
                if case .success(let record) = result,
                   let log = DiveLog.from(record: record) {
                    logs.append(log)
                }
            }

            // Keep fetching while there are more pages
            var currentCursor = cursor
            while let nextCursor = currentCursor {
                let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
                for (_, result) in moreResults {
                    if case .success(let record) = result,
                       let log = DiveLog.from(record: record) {
                        logs.append(log)
                    }
                }
                currentCursor = nextNextCursor
            }

            dlog("☁️ CloudKit에서 다이브 로그 \(logs.count)개 가져옴")
            return logs
        } catch {
            dlog("❌ CloudKit 다이브 로그 가져오기 실패: \(error.localizedDescription)")
            recordSyncError(error)   // v1.1.2: 일시성/친화키 분류 기록(홈 인디케이터 OFFLINE 분기)
            return []
        }
    }

    /// v4.0.9 (audit fix F2): 에러를 삼키지 않는 throwing 변형.
    /// .replace 복구는 빈 결과로 로컬을 덮어쓰기 전에 에러와 '진짜 비어있음'을 구분해야 하므로
    /// 이 변형을 사용한다. 비-throwing fetchDiveLogs는 .merge/fullSync 용도로 그대로 둔다.
    // v1.2 (2026-06 P0): strict=true면 decodeSkipped>0일 때 throw — .replace가 불완전한
    //   클라우드 읽기로 로컬 로그를 파괴(소실)하는 것을 차단. 기본 false(=.merge/fullSync는
    //   기존대로 skip 허용, forward-compat).
    // v1.2 (2026-06 P0 데이터유실): 디코드 nil(forward-compat) 레코드의 (id, 수정일)도 함께 반환한다.
    //   호출자(fullSync)가 이를 cloudLogIndex에 합쳐, '클라우드에 있으나 못 읽은' 레코드를
    //   stale 로컬 사본으로 재업로드/덮어쓰지 않도록 한다. 빈 결과/strict 동작은 불변.
    func fetchDiveLogsThrowing(strict: Bool = false) async throws -> (logs: [DiveLog], skipped: [(id: UUID, modDate: Date)]) {
        guard backupEnabled else { return ([], []) }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        let query = CKQuery(
            recordType: CloudKitRecordType.diveLog,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        var logs: [DiveLog] = []
        // v1.2 (2026-06 점검9): 페이지(쿼리) 성공 + 개별 레코드 .failure가 침묵 누락되던 문제 —
        //   per-record 실패는 throw해 부분 데이터로 .replace 전체 교체/병합·완료마킹이 진행되는 것을 차단.
        //   단 DiveLog.from(record:) 디코드 nil은 신버전 앱이 올린 forward-compat 레코드일 수 있어
        //   정책상 throw하지 않고 skip+카운트 로그만 남긴다(구버전 기기 브릭 방지 우선).
        var decodeSkipped = 0
        // v1.2 (2026-06 P0 데이터유실): 못 읽은(forward-compat) 레코드의 recordID(UUID)+수정일을 수집.
        var skipped: [(id: UUID, modDate: Date)] = []
        let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
        for (_, result) in results {
            switch result {
            case .success(let record):
                if let log = DiveLog.from(record: record) {
                    logs.append(log)
                } else {
                    decodeSkipped += 1
                    if let skipID = UUID(uuidString: record.recordID.recordName) {
                        skipped.append((id: skipID, modDate: record.modificationDate ?? .distantFuture))
                    }
                }
            case .failure(let recordError):
                throw recordError
            }
        }
        var currentCursor = cursor
        while let nextCursor = currentCursor {
            let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
            for (_, result) in moreResults {
                switch result {
                case .success(let record):
                    if let log = DiveLog.from(record: record) {
                        logs.append(log)
                    } else {
                        decodeSkipped += 1
                        if let skipID = UUID(uuidString: record.recordID.recordName) {
                            skipped.append((id: skipID, modDate: record.modificationDate ?? .distantFuture))
                        }
                    }
                case .failure(let recordError):
                    throw recordError
                }
            }
            currentCursor = nextNextCursor
        }
        if decodeSkipped > 0 {
            dlog("⚠️ 다이브 로그 \(decodeSkipped)개 디코드 실패 — skip(신버전 레코드 가능성, forward-compat)")
            // v1.2 (2026-06 P0): .replace는 불완전 읽기로 로컬을 파괴하면 안 됨 → throw로 복구 중단(로컬 보존).
            if strict { throw CloudSyncError.partialDecodeFailure }
        }
        return (logs, skipped)
    }

    /// 다이브 로그 삭제
    func deleteDiveLog(id: UUID) async {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else { return }
        let recordID = CKRecord.ID(recordName: id.uuidString)
        do {
            try await privateDB.deleteRecord(withID: recordID)
            dlog("☁️ CloudKit 다이브 로그 삭제: \(id)")
        } catch {
            dlog("❌ CloudKit 다이브 로그 삭제 실패: \(error.localizedDescription)")
        }
    }

    /// 다이브 로그 삭제 (실패 시 throw). 삭제 마커는 실제 삭제가 전부 성공한 뒤에만 저장해야
    /// '안 보이지만 안 지워진' 기기간 드리프트를 막을 수 있어, 그 경로에서 이 변형을 사용한다.
    /// 이미 없는 레코드(unknownItem)는 멱등 처리(성공 간주).
    func deleteDiveLogThrowing(id: UUID) async throws {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        do {
            try await privateDB.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            // 이미 삭제됨 — 성공으로 간주
        }
    }

    // MARK: - DiveReport 동기화

    /// 다이브 리포트 일괄 업로드 (마이그레이션용) — best-effort, 실패해도 throw 안 함.
    func batchUploadDiveReports(_ reports: [DiveReport]) async {
        try? await batchUploadDiveReportsThrowing(reports)
    }

    /// v4.0.8 (audit fix): 부분 실패 전파 throwing 변형. 사용처는 `batchUploadDiveLogsThrowing` 참조.
    func batchUploadDiveReportsThrowing(_ reports: [DiveReport]) async throws {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else {
            throw CloudSyncError.iCloudUnavailable
        }
        guard !reports.isEmpty else { return }
        syncStatus = .syncing
        defer { syncStatus = .idle }

        let records = reports.map { $0.toCKRecord() }
        try await saveBatchThrowing(records: records)
        dlog("☁️ 다이브 리포트 \(reports.count)개 CloudKit 업로드 완료")
    }

    /// 변경된 다이브 리포트 동기화
    func syncDiveReports(_ reports: [DiveReport]) async {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else { return }
        guard !reports.isEmpty else { return }
        syncStatus = .syncing

        let records = reports.map { $0.toCKRecord() }
        await saveBatch(records: records)

        syncStatus = .idle
    }

    /// CloudKit에서 다이브 리포트 가져오기
    func fetchDiveReports() async -> [DiveReport] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { return [] }
        let query = CKQuery(
            recordType: CloudKitRecordType.diveReport,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "diveDate", ascending: false)]

        do {
            var reports: [DiveReport] = []
            let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
            for (_, result) in results {
                if case .success(let record) = result,
                   let report = DiveReport.from(record: record) {
                    reports.append(report)
                }
            }

            // 커서 페이지네이션 — 리포트 500개 초과 사용자도 전부 복원(이전: 첫 500개에서 절단·유실).
            var currentCursor = cursor
            while let nextCursor = currentCursor {
                let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
                for (_, result) in moreResults {
                    if case .success(let record) = result,
                       let report = DiveReport.from(record: record) {
                        reports.append(report)
                    }
                }
                currentCursor = nextNextCursor
            }

            dlog("☁️ CloudKit에서 다이브 리포트 \(reports.count)개 가져옴")
            return reports
        } catch {
            dlog("❌ CloudKit 다이브 리포트 가져오기 실패: \(error.localizedDescription)")
            recordSyncError(error)   // v1.1.2: 일시성/친화키 분류 기록
            return []
        }
    }

    /// v4.0.9 (audit fix F2): 에러를 삼키지 않는 throwing 변형. fetchDiveLogsThrowing 참조.
    // v1.2 (2026-06 P0): strict=true면 decodeSkipped>0에서 throw(=.replace의 로컬 파괴 차단). 기본 false.
    func fetchDiveReportsThrowing(strict: Bool = false) async throws -> [DiveReport] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        let query = CKQuery(
            recordType: CloudKitRecordType.diveReport,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "diveDate", ascending: false)]
        var reports: [DiveReport] = []
        // v1.2 (2026-06 점검9): per-record .failure는 throw(부분 데이터로 .replace 교체/병합 차단).
        //   디코드 nil은 forward-compat(신버전 레코드) — skip+카운트 로그만(브릭 방지 우선).
        var decodeSkipped = 0
        let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
        for (_, result) in results {
            switch result {
            case .success(let record):
                if let report = DiveReport.from(record: record) {
                    reports.append(report)
                } else {
                    decodeSkipped += 1
                }
            case .failure(let recordError):
                throw recordError
            }
        }
        var currentCursor = cursor
        while let nextCursor = currentCursor {
            let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
            for (_, result) in moreResults {
                switch result {
                case .success(let record):
                    if let report = DiveReport.from(record: record) {
                        reports.append(report)
                    } else {
                        decodeSkipped += 1
                    }
                case .failure(let recordError):
                    throw recordError
                }
            }
            currentCursor = nextNextCursor
        }
        if decodeSkipped > 0 {
            dlog("⚠️ 다이브 리포트 \(decodeSkipped)개 디코드 실패 — skip(신버전 레코드 가능성)")
            // v1.2 (2026-06 P0): .replace 로컬 파괴 차단 — 불완전 읽기면 throw로 복구 중단.
            if strict { throw CloudSyncError.partialDecodeFailure }
        }
        return reports
    }

    /// 다이브 리포트 삭제
    func deleteDiveReport(id: UUID) async {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else { return }
        let recordID = CKRecord.ID(recordName: id.uuidString)
        do {
            try await privateDB.deleteRecord(withID: recordID)
            dlog("☁️ CloudKit 다이브 리포트 삭제: \(id)")
        } catch {
            dlog("❌ CloudKit 다이브 리포트 삭제 실패: \(error.localizedDescription)")
        }
    }

    /// 리포트 삭제 — throwing + unknownItem 멱등(이미 삭제됨=성공). 툼스톤 sync용(deleteDiveLogThrowing 미러).
    func deleteDiveReportThrowing(id: UUID) async throws {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        do {
            try await privateDB.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            // 이미 삭제됨 — 성공으로 간주
        }
    }

    // MARK: - v4.0.5: 계정 삭제 (Apple Guideline 5.1.1(v))

    /// 사용자의 모든 CloudKit 데이터 영구 삭제 — 계정 삭제 플로우용.
    ///
    /// v4.0.8 (audit fix): 원자성 보강.
    ///   기존: 모든 단계가 silent best-effort → 일부 실패해도 호출자(AuthManager)가 그대로
    ///         로컬 wipe 진행 → 같은 Apple ID 재로그인 시 부분 잔존 데이터 → GDPR / 약관 위반 소지.
    ///   수정: 한 record type 이라도 삭제 실패하면 throw → AuthManager 가 로컬 wipe 보류
    ///         + 사용자에게 명시적 에러 표시.
    ///
    /// iCloud 미사용(계정 X) 케이스는 '과거 동기화 이력이 없을 때만' 정상으로 간주.
    /// v1.2 (2026-06 audit V5): 동기화 이력(lastCloudKitSyncDate/cloudKitMigrationComplete)이 있으면
    ///   .noAccount여도 throw — iCloud 로그아웃 상태에서 클라우드 데이터가 남은 채 '삭제 성공'으로
    ///   보고되는 false-success 방지 (GDPR / Apple 5.1.1(v)).
    @discardableResult
    func deleteAllUserRecords() async -> Bool {
        do {
            try await deleteAllUserRecordsThrowing()
            return true
        } catch {
            dlog("❌ CloudKit 사용자 데이터 삭제 실패: \(error.localizedDescription)")
            return false
        }
    }

    func deleteAllUserRecordsThrowing() async throws {
        // v5 r (2026-05-29): 계정 상태 세분화 — .noAccount만 '클라우드 데이터 없음 확실'로 정상 반환.
        //   이전: checkAccountStatus()==false면(노계정/불확정/제한/일시불가 모두) early-return하여
        //         iCloud 로그아웃·일시 장애 상태에서도 '삭제 성공'으로 보고 → 클라우드 데이터 잔존 위험.
        //   수정: 불확정/제한/일시불가/조회실패는 throw → AuthManager가 로컬 wipe 보류 + 사용자 안내.
        let status: CKAccountStatus
        do {
            status = try await container.accountStatus()
        } catch {
            dlog("❌ CloudKit 계정 상태 조회 실패 — 삭제 중단(데이터 잔존 가능): \(error.localizedDescription)")
            throw CloudSyncError.iCloudUnavailable
        }
        switch status {
        case .noAccount:
            // v1.2 (2026-06 audit V5): .noAccount를 무조건 '클라우드 데이터 없음'으로 간주하면,
            //   과거에 동기화한 사용자가 iCloud에서 로그아웃한 채 계정을 삭제할 때 클라우드에
            //   다이브/의료 데이터가 그대로 남는데도 '삭제 성공'으로 보고됨 — GDPR / 5.1.1(v) 위반.
            //   lastCloudKitSyncDate는 계정 가용+백업 활성 상태의 성공적 동기화에서만 세팅되고
            //   계정 삭제(keysToRemove)에서만 제거되므로(앱 로그아웃에는 유지) '클라우드 데이터가
            //   존재할 수 있음'의 보수적 마커. cloudKitMigrationComplete는 보조 마커(signOut이
            //   제거하므로 단독으론 불충분). 여기서는 읽기만 한다 — 증분 동기화 워터마크(L108)
            //   의미는 불변. 동기화 이력이 전혀 없는 사용자는 기존대로 통과(로컬 wipe만으로 완전).
            let syncedBefore = UserDefaults.standard.object(forKey: lastSyncDateKey) != nil
                || UserDefaults.standard.bool(forKey: "cloudKitMigrationComplete")
            if syncedBefore {
                dlog("❌ iCloud 로그아웃 + 과거 동기화 이력 있음 — 클라우드 데이터 잔존 가능, 삭제 중단")
                isICloudAvailable = false
                throw CloudSyncError.iCloudUnavailable
            }
            dlog("⚠️ iCloud 계정 없음 + 동기화 이력 없음 — 클라우드 데이터 없음, 로컬만 삭제 진행")
            isICloudAvailable = false
            return
        case .available:
            isICloudAvailable = true
        default:
            // .couldNotDetermine / .restricted / .temporarilyUnavailable — 데이터 존재 여부 불확실
            dlog("❌ iCloud 상태 불확실(\(status.rawValue)) — 삭제 중단(데이터 잔존 방지)")
            isICloudAvailable = false
            throw CloudSyncError.iCloudUnavailable
        }
        // 순서: ① 보조 타입(쿼리) → ② 카드 사진(고정 이름) → ③ 핵심 네 타입(쿼리) → ④ 프로필(고정 이름).
        // v2.2 (io): 보조 레코드 타입(Production 배포가 끝난 것만 — 배포 전 타입을 조회하면 오류로 계정 삭제 전체가 실패한다).
        // 2.2 cloudon: 보조 타입을 **맨 먼저** 지운다. 게이트를 켠 뒤 처음 도는 경로이고, CKQuery는 Production의 recordName
        //   Queryable 인덱스에 기대는데 이 저장소에서는 그 설정을 확인할 수 없다. 조회가 실패하면 아무것도 지우기 전에 멈춰야
        //   AuthManager의 `.cloudDeleteFailed`('아무것도 지워지지 않았다 — 로컬 보존, 재시도')가 사실이 된다. 종전 순서(핵심 먼저)로는
        //   로그가 이미 지워진 뒤 실패해, 데이터 접근이 다시 열리며 로컬 로그가 iCloud로 되살아날 수 있었다.
        //   2.2 cloudon 리뷰: 카드 사진도 이 조회보다 **뒤에** 지운다 — 앞에 두면 조회가 실패했을 때 카드 사진의 iCloud 사본만 이미
        //   사라진 채 '아무것도 지워지지 않았다'고 안내하게 된다(로컬 사진은 다시 올라가지도 않았다).
        let auxiliaryRecordTypes = CloudKitRecordType.gatedAuxiliaryRecordTypes
        for recordType in auxiliaryRecordTypes {
            try await deleteAllRecordsThrowing(of: recordType)
        }
        // 2.2 wave1: 다이버 카드 사진 자산(게이트가 꺼져 있으면 곧바로 돌아온다 — DiverCardCloudSync). 고정 이름 삭제라 쿼리가 없다.
        try await deleteAllDiverCardPhotoRecordsThrowing()
        let coreRecordTypes = [
            CloudKitRecordType.diveLog,
            CloudKitRecordType.diveReport,
            CloudKitRecordType.diveLogDeletion,
            CloudKitRecordType.diveReportDeletion   // AI 리포트 삭제 툼스톤도 함께 제거(GDPR — 계정 삭제 후 잔존 방지)
        ]
        for recordType in coreRecordTypes {
            try await deleteAllRecordsThrowing(of: recordType)
        }
        // 프로필도 삭제 (단일 레코드 — `currentUserProfile`)
        let profileID = CKRecord.ID(recordName: "currentUserProfile")
        do {
            try await privateDB.deleteRecord(withID: profileID)
            dlog("☁️ 사용자 프로필 삭제 완료")
        } catch let error as CKError where error.code == .unknownItem {
            // 프로필 자체가 없었음 — 정상
        }
        dlog("☁️ CloudKit 모든 사용자 데이터 삭제 완료")
    }

    /// 특정 record type의 모든 레코드를 페이지네이션으로 fetch & delete — 실패 시 throw.
    private func deleteAllRecordsThrowing(of recordType: String) async throws {
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        var cursor: CKQueryOperation.Cursor? = nil
        var deletedCount = 0
        repeat {
            let (results, nextCursor): ([(CKRecord.ID, Result<CKRecord, Error>)], CKQueryOperation.Cursor?)
            if let c = cursor {
                (results, nextCursor) = try await privateDB.records(continuingMatchFrom: c)
            } else {
                (results, nextCursor) = try await privateDB.records(matching: query, resultsLimit: 200)
            }

            // v1.2 (2026-06 점검9): 기존 compactMap은 per-record fetch .failure를 침묵 skip —
            //   해당 레코드가 삭제되지 않은 채 '삭제 완료'(true)로 보고될 수 있었다(GDPR 잔존 위험).
            //   삭제에는 ID만 필요하고 truth-predicate 쿼리에 매치된 레코드는 전부 삭제 대상이므로,
            //   per-record 결과와 무관하게 ID를 삭제 목록에 포함한다. 실제 삭제 실패는 아래
            //   per-record 검증이 throw → deleteAllUserRecords가 false 반환(로컬 wipe 보류)을 보장.
            let recordIDs = results.map { $0.0 }

            if !recordIDs.isEmpty {
                let (_, deleted) = try await privateDB.modifyRecords(saving: [], deleting: recordIDs)
                // 개별 레코드 삭제 결과 검증 — 하나라도 실패하면 throw
                for (_, result) in deleted {
                    if case .failure(let recordError) = result {
                        throw recordError
                    }
                }
                deletedCount += recordIDs.count
            }
            cursor = nextCursor
        } while cursor != nil
        dlog("☁️ \(recordType): \(deletedCount)개 레코드 삭제됨")
    }

    // MARK: - 보조 레코드 타입 (v2.2 io) — 제네릭 헬퍼

    /// 보조 레코드 타입 동기화를 시도할 수 있는가 — 백업이 켜져 있고 iCloud 계정을 쓸 수 있을 때만.
    func auxiliarySyncAvailable() async -> Bool {
        guard backupEnabled else { return false }
        return await checkAccountStatus()
    }

    /// 한 레코드 타입 전체(커서 페이지). 개별 레코드 실패는 throw — 부분 목록으로 계획을 세우면 삭제한 것이 되살아난다.
    /// - desiredKeys: 받을 필드(자산을 빼면 ID 목록만 가볍게 받는다). nil이면 전부.
    func fetchAuxiliaryRecordsThrowing(recordType: String, desiredKeys: [CKRecord.FieldKey]?) async throws -> [CKRecord] {
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        var records: [CKRecord] = []
        var cursor: CKQueryOperation.Cursor? = nil
        repeat {
            let page: ([(CKRecord.ID, Result<CKRecord, Error>)], CKQueryOperation.Cursor?)
            if let c = cursor {
                page = try await privateDB.records(continuingMatchFrom: c, desiredKeys: desiredKeys, resultsLimit: 400)
            } else {
                page = try await privateDB.records(matching: query, desiredKeys: desiredKeys, resultsLimit: 400)
            }
            for (_, result) in page.0 {
                switch result {
                case .success(let record): records.append(record)
                case .failure(let error): throw error
                }
            }
            cursor = page.1
        } while cursor != nil
        return records
    }

    /// 이름으로 레코드를 받는다. 없는 레코드(unknownItem)는 빠진다 — 그사이 다른 기기가 지웠다.
    func fetchAuxiliaryRecordsThrowing(recordNames: [String]) async throws -> [CKRecord] {
        guard !recordNames.isEmpty else { return [] }
        let ids = recordNames.map { CKRecord.ID(recordName: $0) }
        let results = try await privateDB.records(for: ids)
        var records: [CKRecord] = []
        for id in ids {
            switch results[id] {
            case .success(let record): records.append(record)
            case .failure(let error as CKError) where error.code == .unknownItem: continue
            case .failure(let error): throw error
            case nil: continue
            }
        }
        return records
    }

    /// 레코드 저장 — 400개 단위, 개별 실패는 throw.
    func saveAuxiliaryRecordsThrowing(_ records: [CKRecord]) async throws {
        try await saveBatchThrowing(records: records)
    }

    /// 레코드 삭제 — 이미 없으면 성공(멱등).
    func deleteAuxiliaryRecordIfPresentThrowing(recordName: String) async throws {
        do {
            try await privateDB.deleteRecord(withID: CKRecord.ID(recordName: recordName))
        } catch let error as CKError where error.code == .unknownItem {
            // 이미 삭제됨
        }
    }

    // MARK: - UserProfile 동기화

    /// 사용자 프로필 저장 — best-effort, throw 안 함. 부분 실패 검출 필요시 throwing 변형 사용.
    func saveUserProfile(_ profile: UserProfile) async {
        try? await saveUserProfileThrowing(profile)
    }

    /// v4.0.8 (audit fix): 부분 실패 전파 throwing 변형. serverRecordChanged 충돌은 자체 해결됨 → 성공으로 간주.
    func saveUserProfileThrowing(_ profile: UserProfile) async throws {
        guard backupEnabled else { return }
        guard await checkAccountStatus() else {
            throw CloudSyncError.iCloudUnavailable
        }
        let record = profile.toCKRecord()
        do {
            _ = try await privateDB.save(record)   // v1.1.2: 반환 CKRecord 미사용 명시(경고 제거)
            dlog("☁️ 사용자 프로필 CloudKit 저장 완료")
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 충돌 — 서버 레코드로 덮어쓰기 (아래 LWW 게이트 통과 시).
            if let serverRecord = error.serverRecord {
                // v1.2 (2026-06 실사용 점검): 진짜 last-writer-wins 게이트 — 서버 프로필의
                //   updatedAt이 로컬보다 엄격히 더 최신이면(예: prepareCloudSync의 fetch~업로드
                //   사이 창에서 타 기기가 막 저장) 덮어쓰지 않고 서버를 보존한다. 기존엔 비교
                //   없이 무조건 로컬로 덮어써('local-writer-wins') 더 새로운 타 기기 프로필이
                //   더 오래된 타임스탬프와 함께 클라우드에서 후퇴했다(제3 기기가 stale 채택).
                //   서버 채택(로컬 반영)은 다음 fullSync의 LWW 경로(iPhoneDiveViewModel)가
                //   수행하므로 여기서는 성공으로 간주하고 종료(throw 아님 — 재시도 불필요).
                //   updatedAt이 없는 구버전 서버 레코드(nil)는 게이트를 통과해 기존대로 덮어쓴다.
                if let serverUpdatedAt = serverRecord["updatedAt"] as? Date,
                   serverUpdatedAt > profile.updatedAt {
                    dlog("☁️ 프로필 충돌 — 서버가 더 최신(LWW), 덮어쓰기 생략(다음 동기화에서 채택)")
                    return
                }
                let updatedRecord = profile.toCKRecord()
                updatedRecord.allKeys().forEach { key in
                    serverRecord[key] = updatedRecord[key]
                }
                // v1.2 (2026-06 audit V9): allKeys()는 nil 필드를 포함하지 않아, 로컬에서 사진을
                //   삭제해도 서버의 stale profilePhoto CKAsset이 살아남았다(타 기기에서 사진 부활).
                //   로컬 기준 레코드에 사진이 없으면 서버 레코드에서도 명시적으로 제거한다.
                //   (기존 레코드 갱신은 사실상 항상 이 충돌 경로를 탄다 — 신규 CKRecord에는
                //    change tag가 없어 기본 .ifServerRecordUnchanged 정책상 serverRecordChanged 발생)
                if updatedRecord["profilePhoto"] == nil {
                    serverRecord["profilePhoto"] = nil
                }
                // v1.2 (2026-06 audit N5): 건강 필드(혈액형·의료메모)도 동일 — toCKRecord가 더 이상
                //   쓰지 않으므로(5.1.3(ii)), 과거 버전이 올린 서버 잔존값을 충돌 경로에서 명시 스크럽.
                serverRecord["bloodType"] = nil
                serverRecord["medicalNotes"] = nil
                _ = try await privateDB.save(serverRecord)   // v1.1.2: 반환 CKRecord 미사용 명시(경고 제거)
                dlog("☁️ 프로필 충돌 해결 후 저장 완료")
            } else {
                throw error
            }
        }
    }

    /// CloudKit에서 사용자 프로필 가져오기 (best-effort — nil은 "없음"과 "실패"를 구분하지 못함).
    /// v4.1.0 (audit fix F5): 실패와 미존재를 구분해야 하는 경로는 아래 throwing 변형을 쓸 것.
    func fetchUserProfile() async -> UserProfile? {
        return try? await fetchUserProfileThrowing()
    }

    /// v4.1.0 (audit fix F5, F2 패턴): 미존재(.unknownItem)는 nil로, 그 외 fetch 실패는 throw로 구분.
    ///   nil=정상(레코드 없음) → 로컬 업로드 안전 / throw=읽기 실패 → 로컬을 절대 클라우드에 덮어쓰면 안 됨.
    func fetchUserProfileThrowing() async throws -> UserProfile? {
        guard backupEnabled else { return nil }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        let recordID = CKRecord.ID(recordName: "currentUserProfile")
        do {
            let record = try await privateDB.record(for: recordID)
            let profile = UserProfile.from(record: record)
            dlog("☁️ CloudKit에서 프로필 가져옴")
            return profile
        } catch let error as CKError where error.code == .unknownItem {
            // 아직 프로필이 없음 — 정상(실패 아님)
            return nil
        } catch {
            dlog("❌ CloudKit 프로필 가져오기 실패: \(error.localizedDescription)")
            throw error
        }
    }

    // MARK: - 배치 저장 헬퍼

    /// CKRecord 배치 저장 (최대 400개 단위로 분할)
    private func saveBatch(records: [CKRecord]) async {
        // CloudKit은 한 번에 최대 400개 레코드 저장
        let batchSize = 400
        for startIndex in stride(from: 0, to: records.count, by: batchSize) {
            let endIndex = min(startIndex + batchSize, records.count)
            let batch = Array(records[startIndex..<endIndex])

            do {
                let (saved, _) = try await privateDB.modifyRecords(saving: batch, deleting: [], savePolicy: .changedKeys)
                let successCount = saved.filter {
                    if case .success = $0.value { return true }
                    return false
                }.count
                dlog("☁️ 배치 저장: \(successCount)/\(batch.count) 성공")
            } catch {
                handleCloudKitError(error)
            }
        }
    }

    /// CKRecord 배치 저장 (throwing — 부분 실패 시 에러 전파)
    private func saveBatchThrowing(records: [CKRecord]) async throws {
        let batchSize = 400
        for startIndex in stride(from: 0, to: records.count, by: batchSize) {
            let endIndex = min(startIndex + batchSize, records.count)
            let batch = Array(records[startIndex..<endIndex])

            let (saved, _) = try await privateDB.modifyRecords(saving: batch, deleting: [], savePolicy: .changedKeys)
            // Check that every record in the batch succeeded
            for (_, result) in saved {
                if case .failure(let recordError) = result {
                    throw recordError
                }
            }
        }
    }

    // MARK: - 에러 분류 (v1.1.2)

    /// 마지막 동기화 에러가 일시적(네트워크/서버혼잡)인지 — 홈 인디케이터를 OFFLINE(자동 재시도) vs
    ///   동기화 실패(조치 필요)로 분기. dataFetchFailed처럼 raw error를 못 잡는 호출부가 읽는다.
    private(set) var lastErrorIsTransient: Bool = false
    /// 마지막 동기화 에러의 사용자 친화 메시지 '키'(원시 CKError.localizedDescription 노출 금지).
    private(set) var lastErrorFriendlyKey: String = "cloud.error.generic"

    /// 일시적(transient) CloudKit 에러 — 해상/약전계에서 흔한 일시 실패. 하드 실패가 아니라 자동 재시도 대상.
    nonisolated static func isTransient(_ error: Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        switch ck.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable,
             .requestRateLimited, .zoneBusy, .serverResponseLost,
             .accountTemporarilyUnavailable:   // v1.1.4 (2026-07): 일시적 계정 미가용 = 자동 재시도(amber), 하드실패 아님
            return true
        default:
            return false
        }
    }

    /// 사용자 노출용 친화 메시지 키(원시 CKError 노출 금지).
    nonisolated static func friendlyErrorKey(for error: Error) -> String {
        if isTransient(error) { return "cloud.error.transient" }
        // v1.1.4 (2026-07 RCA): 앱 자체 에러(CloudSyncError)를 generic으로 떨구지 않고 분류 —
        //   iCloudUnavailable(계정 확인 실패/미가용)이 "일반 오류"로 표시돼, 사용자가 백업이 깨진 줄 알고
        //   파괴적 '교체'를 눌러 로컬을 날린 원인. 계정/저장공간 확인 안내(cloud.error.account)로 분기.
        if let sync = error as? CloudSyncError {
            switch sync {
            case .iCloudUnavailable, .backupDisabled: return "cloud.error.account"
            default: return "cloud.error.generic"
            }
        }
        if let ck = error as? CKError {
            switch ck.code {
            case .notAuthenticated, .managedAccountRestricted: return "cloud.error.auth"
            case .quotaExceeded: return "cloud.error.quota"
            default: return "cloud.error.generic"
            }
        }
        return "cloud.error.generic"
    }

    /// syncStatus=.error 설정 + 마지막 에러 분류(일시성/친화키)를 한곳에서 기록.
    private func recordSyncError(_ error: Error) {
        lastErrorIsTransient = Self.isTransient(error)
        lastErrorFriendlyKey = Self.friendlyErrorKey(for: error)
        syncStatus = .error(error.localizedDescription)
        #if os(iOS)
        DiagnosticLog.log("syncError key=\(lastErrorFriendlyKey) transient=\(lastErrorIsTransient) raw=\(error.localizedDescription)", "cloudkit")
        #endif
    }

    // MARK: - 에러 처리

    private func handleCloudKitError(_ error: Error) {
        // v1.1.2: 분류 상태 기록(홈 인디케이터 OFFLINE↔실패 분기 + 친화 메시지용).
        lastErrorIsTransient = Self.isTransient(error)
        lastErrorFriendlyKey = Self.friendlyErrorKey(for: error)
        if let ckError = error as? CKError {
            switch ckError.code {
            case .notAuthenticated:
                dlog("❌ CloudKit 인증 안됨 — iCloud 로그인 필요")
                syncStatus = .error("iCloud 로그인이 필요합니다")
            case .quotaExceeded:
                dlog("❌ iCloud 저장 공간 부족")
                syncStatus = .error("iCloud 저장 공간이 부족합니다")
            case .networkUnavailable, .networkFailure:
                dlog("⚠️ 네트워크 사용 불가 — 나중에 재시도")
                syncStatus = .error("네트워크 연결을 확인하세요")
            case .zoneBusy, .requestRateLimited:
                dlog("⚠️ CloudKit 서버 바쁨 — 나중에 재시도")
                syncStatus = .idle
            default:
                dlog("❌ CloudKit 에러: \(ckError.localizedDescription)")
                syncStatus = .error(ckError.localizedDescription)
            }
        } else {
            dlog("❌ 알 수 없는 에러: \(error.localizedDescription)")
            syncStatus = .error(error.localizedDescription)
        }
    }

    // MARK: - 전체 동기화 (로그인 후 실행)

    /// 삭제 마커 동기화 — best-effort, throw 안 함. 부분 실패 검출이 필요한 경로는 throwing 변형 사용.
    /// v1.1.2 (2026-06 prune): fire-and-forget 경로 — 신선한 로컬 스토어 스냅샷을 재저장하지 않으므로
    ///   prune 반환값은 무시한다. 로컬 정리는 다음 prepareCloudSync(throwing 경로)가 수행.
    func syncDiveLogDeletionMarkers(_ markers: [DiveLogDeletionMarker]) async {
        _ = try? await syncDiveLogDeletionMarkersThrowing(markers)
    }

    /// v4.0.8 (audit fix): 부분 실패 전파 throwing 변형.
    /// v1.1.2 (2026-06 prune): 반환 = 이번 사이클에 영구 정리(prune)된 툼스톤 id. 호출자(스토어 소유자)는
    ///   이 id들을 로컬 logDeletionMarkers에서 제거해야 무한 증식/매-동기 RPC 폭주를 멈춘다.
    @discardableResult
    func syncDiveLogDeletionMarkersThrowing(_ markers: [DiveLogDeletionMarker]) async throws -> [UUID] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else {
            throw CloudSyncError.iCloudUnavailable
        }
        guard !markers.isEmpty else { return [] }

        // v4.0.9 (audit fix): deletedAt > lastSync 필터 제거. 동시 syncDiveLogs가 lastCloudKitSyncDate를
        //   마커 생성 이후로 진전시키면 그 마커가 필터에 걸려 누락 → 클라우드 로그가 영영 안 지워지고
        //   (타 기기/재설치에서 부활) 마커도 업로드 안 됨. deleteDiveLogThrowing는 unknownItem 멱등(이미
        //   지워진 레코드는 no-op), saveBatchThrowing은 .changedKeys 멱등이라 전체 마커를 매번 처리해도
        //   저렴·안전. (markers는 위에서 비어있지 않음 보장됨.)
        // v1.1.2 (2026-06 prune): 나이-캡 분기. live(< 캡) 마커는 기존 동작 그대로 유지하고,
        //   캡을 넘긴 마커만 영구 정리한다. (기본 동작 위에 가산만 — 안전 보수.)
        let now = Date()
        let recentMarkers = markers.filter { now.timeIntervalSince($0.deletedAt) < Self.tombstonePruneAgeCap }
        let expiredMarkers = markers.filter { now.timeIntervalSince($0.deletedAt) >= Self.tombstonePruneAgeCap }

        syncStatus = .syncing
        defer { syncStatus = .idle }

        // v1.1.2 (2026-06 prune): 캡 초과 툼스톤 영구 정리. DiveLog와 DiveLogDeletion은 같은
        //   recordName(id.uuidString)을 공유하므로(기본 zone), 첫 사이클 이후 그 recordName은 곧
        //   '툼스톤 자신'이다. deleteDiveLogThrowing는 멱등(unknownItem=성공)이라, 이 삭제가 throw
        //   없이 끝나면 클라우드 레코드(=로그/툼스톤)는 확실히 부재 → 로컬에서 안전히 제거 가능.
        //   캡(180일)은 모든 기기가 이미 이 툼스톤을 흡수했음을 보장하는 보수적 프록시이고,
        //   클라우드 툼스톤까지 지우므로 mergeDeletionMarkers(local∪cloud)로 되살아나지 않는다.
        //   캡 미만(recentMarkers)은 아래에서 종전대로 재저장돼 교차기기 전파가 유지된다.
        //   삭제가 unknownItem 외 에러로 throw하면 사이클 전체가 중단돼(여기서 throw) 아직 남아있는
        //   삭제 의도를 절대 prune하지 않는다.
        var prunedIDs: [UUID] = []
        for marker in expiredMarkers {
            try await deleteDiveLogThrowing(id: marker.id)
            prunedIDs.append(marker.id)
        }

        // 실제 로그 레코드를 먼저 삭제하고, 전부 성공한 뒤에만 삭제 마커를 저장한다.
        // (마커를 먼저 저장하면, 이후 삭제 RPC가 실패했을 때 CloudKit엔 '마커 + 안 지워진 로그'가
        //  남아 다른 기기에서 로그가 보이지 않지만 사라지지도 않는 드리프트가 생긴다. throwing 삭제로
        //  하나라도 실패하면 마커 저장/동기화 완료를 진행하지 않아 다음 동기화에서 재시도된다.)
        for marker in recentMarkers {
            try await deleteDiveLogThrowing(id: marker.id)
        }
        // v1.1.2 (2026-06 prune): live 마커만 재저장 — expired는 클라우드에서 막 지웠으므로 다시 올리지 않는다.
        try await saveBatchThrowing(records: recentMarkers.map { $0.toCKRecord() })
        markSyncCompleted()
        return prunedIDs
    }

    func fetchDiveLogDeletionMarkers() async -> [DiveLogDeletionMarker] {
        // best-effort 변형 — 에러를 []로 삼킨다(.merge처럼 로컬-base 머지라 []여도 안전한 경로 전용).
        // v1.2 (2026-06 audit): 실패와 "마커 없음"을 구분해야 하는 경로(.replace)는 throwing 변형을 쓸 것.
        do {
            return try await fetchDiveLogDeletionMarkersThrowing()
        } catch {
            dlog("❌ CloudKit 삭제 마커 가져오기 실패: \(error.localizedDescription)")
            syncStatus = .error(error.localizedDescription)
            return []
        }
    }

    /// v1.2 (2026-06 audit, 완전성 점검): .replace 복원은 반환값이 로컬 logDeletionMarkers를 통째로
    ///   교체하므로, fetch 실패가 []로 둔갑하면 오프라인에서 삭제한 로그의 툼스톤이 사라져
    ///   다음 머지에서 클라우드 사본이 부활한다(F2와 동일 데이터 보존 원칙). 실패는 throw로 구분.
    // v1.2 (2026-06 P0): strict=true면 decodeSkipped>0에서 throw — .replace가 불완전한 마커 읽기로
    //   로컬 툼스톤을 통째로 교체/소실시켜 삭제 로그가 부활하는 것을 차단. 기본 false(.merge/fullSync는 skip 허용).
    func fetchDiveLogDeletionMarkersThrowing(strict: Bool = false) async throws -> [DiveLogDeletionMarker] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }

        let query = CKQuery(
            recordType: CloudKitRecordType.diveLogDeletion,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "deletedAt", ascending: false)]

        var markers: [DiveLogDeletionMarker] = []
        // v1.2 (2026-06 점검9): per-record .failure는 throw — 부분 마커가 로컬 툼스톤을 통째로
        //   교체(.replace)하거나 병합 기준이 되면 삭제 로그가 부활한다. 디코드 nil은
        //   forward-compat(신버전 레코드)이라 skip+카운트 로그만(브릭 방지 우선).
        var decodeSkipped = 0
        let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
        for (_, result) in results {
            switch result {
            case .success(let record):
                if let marker = DiveLogDeletionMarker.from(record: record) {
                    markers.append(marker)
                } else {
                    decodeSkipped += 1
                }
            case .failure(let recordError):
                throw recordError
            }
        }

        var currentCursor = cursor
        while let nextCursor = currentCursor {
            let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
            for (_, result) in moreResults {
                switch result {
                case .success(let record):
                    if let marker = DiveLogDeletionMarker.from(record: record) {
                        markers.append(marker)
                    } else {
                        decodeSkipped += 1
                    }
                case .failure(let recordError):
                    throw recordError
                }
            }
            currentCursor = nextNextCursor
        }

        if decodeSkipped > 0 {
            dlog("⚠️ 로그 삭제 마커 \(decodeSkipped)개 디코드 실패 — skip(신버전 레코드 가능성)")
            // v1.2 (2026-06 P0): .replace는 불완전 툼스톤 읽기로 로컬 툼스톤을 파괴하면 안 됨 → throw로 복구 중단.
            if strict { throw CloudSyncError.partialDecodeFailure }
        }
        return markers
    }

    // MARK: - 리포트 삭제 툼스톤(크로스기기 부활 방지) — 로그 삭제마커 패턴 미러

    func syncDiveReportDeletionMarkers(_ markers: [DiveLogDeletionMarker]) async {
        // v1.1.2 (2026-06 prune): fire-and-forget — prune 반환 무시(로그판과 동일). 로컬 정리는 throwing 경로 담당.
        _ = try? await syncDiveReportDeletionMarkersThrowing(markers)
    }

    /// 로컬 리포트 삭제 툼스톤을 CloudKit에 반영: 클라우드 리포트 레코드 삭제(멱등) 후 툼스톤 업로드(.changedKeys 멱등).
    /// 이로써 한 기기에서의 리포트 삭제가 다른 기기에도 전파돼 stale 로컬 사본이 부활하지 않는다.
    /// v1.1.2 (2026-06 prune): 반환 = 정리된 툼스톤 id (로그판 미러). 호출자는 로컬 reportDeletionMarkers에서 제거.
    @discardableResult
    func syncDiveReportDeletionMarkersThrowing(_ markers: [DiveLogDeletionMarker]) async throws -> [UUID] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        guard !markers.isEmpty else { return [] }
        syncStatus = .syncing
        defer { syncStatus = .idle }
        // v1.1.2 (2026-06 prune): 로그 툼스톤과 동일 정책 — 나이-캡 분기. (DiveReport/DiveReportDeletion도
        //   같은 recordName 공유, deleteDiveReportThrowing 멱등 → 캡 초과분은 클라우드 부재 확인 후 영구 정리.)
        let now = Date()
        let liveMarkers = markers.filter { now.timeIntervalSince($0.deletedAt) < Self.tombstonePruneAgeCap }
        let expiredMarkers = markers.filter { now.timeIntervalSince($0.deletedAt) >= Self.tombstonePruneAgeCap }
        var prunedIDs: [UUID] = []
        for marker in expiredMarkers {
            try await deleteDiveReportThrowing(id: marker.id)
            prunedIDs.append(marker.id)
        }
        for marker in liveMarkers {
            try await deleteDiveReportThrowing(id: marker.id)
        }
        // v1.1.2 (2026-06 prune): live 마커만 재저장 — expired는 방금 클라우드에서 제거.
        try await saveBatchThrowing(records: liveMarkers.map { $0.toReportDeletionCKRecord() })
        markSyncCompleted()
        return prunedIDs
    }

    /// CloudKit에서 리포트 삭제 툼스톤 가져오기(diveReportDeletion 레코드타입). from(record:)는 타입 무관 재사용.
    /// best-effort 변형 — 실패가 []로 둔갑하므로, 머지/재업로드를 좌우하는 경로는 throwing 변형을 쓸 것.
    func fetchDiveReportDeletionMarkers() async -> [DiveLogDeletionMarker] {
        (try? await fetchDiveReportDeletionMarkersThrowing()) ?? []
    }

    /// v1.2 (2026-06 audit N4): throwing 변형 — 실패(빈 것과 구분)와 미가용을 호출자가 판단.
    ///   prepareCloudSync가 이걸 쓴다: 마커 fetch 실패를 []로 받으면 타 기기에서 삭제된 리포트가
    ///   부활한 채 전체 재업로드돼 삭제 기록이 클라우드에 재생성된다.
    func fetchDiveReportDeletionMarkersThrowing() async throws -> [DiveLogDeletionMarker] {
        guard backupEnabled else { return [] }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        let query = CKQuery(
            recordType: CloudKitRecordType.diveReportDeletion,
            predicate: NSPredicate(value: true)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "deletedAt", ascending: false)]
        do {
            var markers: [DiveLogDeletionMarker] = []
            // v1.2 (2026-06 점검9): per-record .failure는 throw — 부분 마커로 병합/재업로드가
            //   진행되면 타 기기에서 삭제된 리포트가 부활한다. 디코드 nil은 forward-compat
            //   skip+카운트 로그만(브릭 방지 우선).
            var decodeSkipped = 0
            let (results, cursor) = try await privateDB.records(matching: query, resultsLimit: 500)
            for (_, result) in results {
                switch result {
                case .success(let record):
                    if let marker = DiveLogDeletionMarker.from(record: record) {
                        markers.append(marker)
                    } else {
                        decodeSkipped += 1
                    }
                case .failure(let recordError):
                    throw recordError
                }
            }
            var currentCursor = cursor
            while let nextCursor = currentCursor {
                let (moreResults, nextNextCursor) = try await privateDB.records(continuingMatchFrom: nextCursor, resultsLimit: 500)
                for (_, result) in moreResults {
                    switch result {
                    case .success(let record):
                        if let marker = DiveLogDeletionMarker.from(record: record) {
                            markers.append(marker)
                        } else {
                            decodeSkipped += 1
                        }
                    case .failure(let recordError):
                        throw recordError
                    }
                }
                currentCursor = nextNextCursor
            }
            if decodeSkipped > 0 {
                dlog("⚠️ 리포트 삭제 마커 \(decodeSkipped)개 디코드 실패 — skip(신버전 레코드 가능성)")
            }
            return markers
        } catch {
            dlog("❌ CloudKit 리포트 삭제 마커 가져오기 실패: \(error.localizedDescription)")
            throw error
        }
    }

    func restoreDiveLogs(
        strategy: CloudRestoreStrategy,
        localLogs: [DiveLog],
        localReports: [DiveReport],
        localDeletionMarkers: [DiveLogDeletionMarker]
    ) async -> (logs: [DiveLog], reports: [DiveReport], deletions: [DiveLogDeletionMarker])? {
        // v4.0.9 (audit fix F2): .replace는 빈 결과로 로컬을 영구 덮어쓰므로,
        //   fetch 에러('비어있음'과 구분 불가)가 나면 nil을 반환해 호출자가 복구를 중단하게 한다.
        // v1.2 (2026-06 audit N4): .merge도 더 이상 "에러→[] 병합"이 아니다 — fullSync가
        //   fetch 실패 시 dataFetchFailed=true로 로컬을 그대로 반환하므로, 그 경우 nil을 반환해
        //   "복구 성공" 오표시(noteSuccessfulSync)와 stale 재업로드를 막는다.
        if strategy == .replace {
            guard await checkAccountStatus() else { return nil }
            do {
                // v1.2 (2026-06 P0): .replace는 클라우드 결과로 로컬을 통째로 교체(파괴)하므로,
                //   디코드 skip(불완전 읽기)이 있으면 strict:true로 throw시켜 아래 catch가 nil 반환
                //   → 로컬 보존, markSyncCompleted 미실행. (.merge/fullSync는 비-strict로 skip 허용.)
                // v1.2 (2026-06): .replace는 .logs만 사용 — strict:true라 디코드 skip이 있으면 위 함수가
                //   throw하므로 여기로 도달하면 skipped는 빈 배열. 동작 불변.
                let cloudLogs = try await fetchDiveLogsThrowing(strict: true).logs
                let cloudReports = try await fetchDiveReportsThrowing(strict: true)
                // v1.2 (2026-06 audit, 완전성 점검): 마커도 throwing — 실패가 []로 둔갑하면
                //   로컬 툼스톤이 통째로 교체·소실돼 삭제 로그가 다음 머지에서 부활한다.
                let cloudDeletions = try await fetchDiveLogDeletionMarkersThrowing(strict: true)
                // v1.1.4 (2026-07 실기기 데이터손실 P0): '빈 클라우드'로 로컬을 통째로 지우는 파괴적 교체를 막는다.
                //   업로드가 (iCloud 계정/용량 문제로) 조용히 실패해 클라우드가 비어 있을 때 사용자가 '교체'를 누르면,
                //   fetch는 '빈 성공'이라 F2 가드(fetch throw만 감지)가 안 걸려 로컬 로그가 []로 영구 삭제됐다(16→0 재현).
                //   로컬은 있는데 클라우드 로그가 0건이면 교체를 거부(nil→호출자 로컬 보존)하고 명확한 사유를 남긴다.
                if !localLogs.isEmpty && cloudLogs.isEmpty {
                    dlog("⛔️ .replace 거부 — 클라우드 로그 0건, 로컬 \(localLogs.count)건 존재. 로컬 보존(빈 교체 방지).")
                    lastErrorIsTransient = false
                    lastErrorFriendlyKey = "cloud.error.empty_cloud"
                    syncStatus = .error("empty-cloud replace refused")
                    #if os(iOS)
                    DiagnosticLog.log("REPLACE REFUSED — cloud=0 local=\(localLogs.count) (preserved local, empty-cloud wipe blocked)", "restore")
                    #endif
                    return nil
                }
                markSyncCompleted()
                return (cloudLogs, cloudReports, cloudDeletions)
            } catch {
                dlog("❌ CloudKit .replace 복구 fetch 실패 — 로컬 보존, 복구 중단: \(error.localizedDescription)")
                syncStatus = .error(error.localizedDescription)
                return nil
            }
        }
        let result = await fullSync(
            localLogs: localLogs,
            localReports: localReports,
            localDeletionMarkers: localDeletionMarkers
        )
        if result.dataFetchFailed {
            dlog("❌ CloudKit .merge 복구 fetch 실패 — 로컬 보존, 복구 중단")
            return nil
        }
        return (result.logs, result.reports, result.deletions)
    }

    /// 앱 시작 시 CloudKit ↔ 로컬 병합
    /// v1.2 (2026-06 audit N4, P1): fetch 실패를 []로 삼키지 않는다.
    ///   기존: 로그/리포트/삭제마커 fetch가 실패해도 []로 병합 → markSyncCompleted() →
    ///   호출자(prepareCloudSync)가 로컬 전체를 재업로드. 부분 실패(예: 로그는 성공,
    ///   마커만 실패) 시 타 기기에서 삭제된 로그가 부활하고, 오래된 기기의 기록이
    ///   최신 클라우드를 덮을 수 있었다. 이제 셋 중 하나라도 실패하면 로컬을 그대로
    ///   반환하고 dataFetchFailed=true — 호출자는 병합 결과 저장/재업로드/완료마킹을
    ///   모두 건너뛴다(다음 foreground 재시도). 프로필은 별도 플래그(profileFetchFailed) 유지.
    func fullSync(
        localLogs: [DiveLog],
        localReports: [DiveReport],
        localDeletionMarkers: [DiveLogDeletionMarker]
    ) async -> (logs: [DiveLog], reports: [DiveReport], deletions: [DiveLogDeletionMarker], profile: UserProfile?, profileFetchFailed: Bool, dataFetchFailed: Bool, cloudLogIndex: [UUID: Date]) {
        guard backupEnabled else {
            return (localLogs, localReports, localDeletionMarkers, nil, false, false, [:])
        }
        guard await checkAccountStatus() else {
            // v4.1.0 (audit fix F5): 계정 미가용 = 클라우드를 읽지 못함 → 업로드도 차단해야 함.
            // v1.1.4 (2026-07 RCA): 진짜 사유 기록 — 안 하면 cloudStatusFromLastError()가 stale generic을
            //   읽어 "일반 오류"로 오표시(계정 미가용을 계정/저장공간 확인 안내로 표시하게).
            recordSyncError(CloudSyncError.iCloudUnavailable)
            return (localLogs, localReports, localDeletionMarkers, nil, true, true, [:])
        }
        syncStatus = .syncing

        // 프로필은 독립 플래그로 먼저 (실패해도 로그 동기화와 분리 판단)
        let (fetchedProfile, profileFetchFailed): (UserProfile?, Bool) = await fetchUserProfileResult()

        // 병렬로 CloudKit 데이터 가져오기 — throwing 변형 (실패 ≠ 빈 데이터)
        let fetchedLogs: [DiveLog]
        let skippedLogs: [(id: UUID, modDate: Date)]
        let fetchedReports: [DiveReport]
        let fetchedDeletionMarkers: [DiveLogDeletionMarker]
        do {
            async let logsTask = fetchDiveLogsThrowing()
            async let reportsTask = fetchDiveReportsThrowing()
            async let markersTask = fetchDiveLogDeletionMarkersThrowing()
            let logsResult = try await logsTask
            fetchedLogs = logsResult.logs
            skippedLogs = logsResult.skipped
            fetchedReports = try await reportsTask
            fetchedDeletionMarkers = try await markersTask
        } catch {
            dlog("❌ fullSync fetch 실패 — 병합/재업로드/완료마킹 차단, 로컬 보존: \(error.localizedDescription)")
            // v1.1.4 (2026-07 RCA): 실제 CKError 클래스 기록(quota/network/account 구분) — 안 하면
            //   cloudStatusFromLastError()가 stale generic을 읽어 진짜 원인이 가려진다.
            recordSyncError(error)
            return (localLogs, localReports, localDeletionMarkers, fetchedProfile, profileFetchFailed, true, [:])
        }

        // 로그 병합 (ID 기준, 더 최신 버전 유지)
        let mergedDeletionMarkers = mergeDeletionMarkers(local: localDeletionMarkers, cloud: fetchedDeletionMarkers)
        let mergedLogs = mergeLogs(local: localLogs, cloud: fetchedLogs, deletions: mergedDeletionMarkers)

        // 리포트 병합 (ID 기준)
        let mergedReports = mergeReports(local: localReports, cloud: fetchedReports)

        // v1.2 (2026-06 실사용 점검): 클라우드 레코드 (id → modifiedDate) 인덱스 —
        //   prepareCloudSync가 "클라우드에 같은/더 새 버전이 이미 있는 로그"의 재업로드를 건너뛰는 데 사용.
        //   fetch 성공 사이클에서만 채워짐(실패/미가용 경로는 [:] — 호출자가 dataFetchFailed로 업로드 차단).
        var cloudLogIndex = Dictionary(fetchedLogs.map { ($0.id, $0.modifiedDate) }, uniquingKeysWith: max)
        // v1.2 (2026-06 P0 데이터유실): 못 읽은(forward-compat) 클라우드 레코드도 인덱스에 포함.
        //   이 ID가 인덱스에 없으면 prepareCloudSync가 '클라우드에 없음'으로 보고 stale 로컬 사본을
        //   재업로드해 더 새로운 클라우드 레코드를 덮어쓴다(소실). modDate는 가능하면 레코드 수정일,
        //   없으면 .distantFuture — 어느 쪽이든 델타 필터(log.modifiedDate - cloud > 1s)가 음수가 되어
        //   재업로드를 막는다. 디코드된 같은 ID가 동시에 있으면(이론상 거의 없음) 더 새 값을 채택(max).
        for s in skippedLogs {
            cloudLogIndex[s.id] = cloudLogIndex[s.id].map { Swift.max($0, s.modDate) } ?? s.modDate
        }
        syncStatus = .idle
        markSyncCompleted()
        return (mergedLogs, mergedReports, mergedDeletionMarkers, fetchedProfile, profileFetchFailed, false, cloudLogIndex)
    }

    /// v4.1.0 (audit fix F5): fetchUserProfileThrowing을 (프로필, 실패여부)로 래핑.
    ///   미존재(.unknownItem)는 (nil, false), 그 외 fetch 실패는 (nil, true).
    private func fetchUserProfileResult() async -> (UserProfile?, Bool) {
        do {
            let profile = try await fetchUserProfileThrowing()
            return (profile, false)
        } catch {
            return (nil, true)
        }
    }

    /// 로그 병합: 같은 ID → modifiedDate가 더 최신인 것 유지
    private func mergeLogs(local: [DiveLog], cloud: [DiveLog], deletions: [DiveLogDeletionMarker]) -> [DiveLog] {
        var logMap: [UUID: DiveLog] = [:]

        // 로컬 데이터 먼저 추가
        for log in local {
            logMap[log.id] = log
        }

        // 클라우드 데이터로 업데이트 (더 최신이면 덮어쓰기)
        for cloudLog in cloud {
            if let existing = logMap[cloudLog.id] {
                if cloudLog.modifiedDate > existing.modifiedDate {
                    // v2.2 (lane B): 워치 산소 노출(cnsPercent·otu)은 게이트가 열리기 전(2.2 cloudon 전) CloudKit 사본에 없었고,
                    //   열린 뒤에도 옛 레코드·값을 모르는 기기(구버전)의 레코드에는 없다 — 다른 기기의 편집본이 이겨도 이 기기에 있던
                    //   워치 기록을 잃지 않게, 승자에 없을 때만 옮겨 싣는다.
                    var winner = cloudLog
                    if winner.cnsPercent == nil { winner.cnsPercent = existing.cnsPercent }
                    if winner.otu == nil { winner.otu = existing.otu }
                    // v2.2 (cns 레인): 모델 범위 초과 표시도 같은 이유(같은 게이트).
                    if winner.o2ModelRangeExceeded == nil { winner.o2ModelRangeExceeded = existing.o2ModelRangeExceeded }
                    logMap[cloudLog.id] = winner
                    // 2.2 (lane timezone): 시간대 필드는 게이트가 열리기 전(2.2 cloudon 전) CloudKit에 오르지 않았고, 구버전이 올린
                    //   레코드에는 지금도 없다(DiveTimeZoneCloudSync) — 다른 기기의 편집본이 이겨도 이 기기에 있던 시간대 기록(찍힌
                    //   현지 시각)을 잃지 않게 더 믿을 만한 쪽을 남긴다.
                    logMap[cloudLog.id]?.timeZoneStamp = .preferred(existing: existing.timeZoneStamp,
                                                                    incoming: cloudLog.timeZoneStamp)
                } else {
                    // 2.2 cloudon: 이 기기 사본이 이긴다(더 새것이거나 같은 수정 시각) — 그래도 iCloud 사본만 싣고 온 워치 기록 사실
                    //   (산소 노출 기록값, 더 믿을 만한 시간대)은 받아들인다. 수정 시각이 같은 재업로드(수동 백업)의 기록값을 영영 못 받거나,
                    //   이 기기의 추정 시간대가 다음 전체 업로드로 서버의 기록을 덮지 않게(SyncLocalOnlyFields.adoptingCloudRecordedFacts).
                    logMap[cloudLog.id] = SyncLocalOnlyFields.adoptingCloudRecordedFacts(into: existing, from: cloudLog)
                }
            } else {
                // 클라우드에만 있는 새 로그
                logMap[cloudLog.id] = cloudLog
            }
        }

        let deletedIDs = Set(deletions.map(\.id))
        for deletedID in deletedIDs {
            logMap.removeValue(forKey: deletedID)
        }

        return Array(logMap.values).sorted { $0.date > $1.date }
    }

    /// 리포트 병합: ID 기준 중복 제거
    private func mergeReports(local: [DiveReport], cloud: [DiveReport]) -> [DiveReport] {
        var reportMap: [UUID: DiveReport] = [:]

        for report in local {
            reportMap[report.id] = report
        }

        for cloudReport in cloud {
            if reportMap[cloudReport.id] == nil {
                reportMap[cloudReport.id] = cloudReport
            }
        }

        return Array(reportMap.values).sorted { $0.diveDate > $1.diveDate }
    }

    private func mergeDeletionMarkers(local: [DiveLogDeletionMarker], cloud: [DiveLogDeletionMarker]) -> [DiveLogDeletionMarker] {
        var markerMap: [UUID: DiveLogDeletionMarker] = [:]
        for marker in local {
            markerMap[marker.id] = marker
        }
        for marker in cloud {
            if let existing = markerMap[marker.id] {
                if marker.deletedAt > existing.deletedAt {
                    markerMap[marker.id] = marker
                }
            } else {
                markerMap[marker.id] = marker
            }
        }
        return Array(markerMap.values).sorted { $0.deletedAt > $1.deletedAt }
    }

    private func markSyncCompleted() {
        let now = Date()
        lastSyncDate = now
        UserDefaults.standard.set(now, forKey: lastSyncDateKey)
        #if os(iOS)
        DiagnosticLog.log("syncCompleted", "cloudkit")
        #endif
    }

    func noteSuccessfulSync() {
        markSyncCompleted()
    }
}

enum CloudRestoreStrategy {
    case merge
    case replace
}

// MARK: - Diver card photos (2.2 wave1 — DiverCardCloudSync 게이트, 2.2 cloudon 2026-09-28 배포로 열림)

/// 다이버 카드 사진의 iCloud 비공개 DB 자산 동기화. **`DiverCardCloudSync.recordTypeDeployed`가 false인 동안 모든 경로가
/// 첫 줄에서 돌아간다** — 프로덕션에 없는 레코드 타입을 쓰면 거부되고, 읽기·지우기도 보낼 이유가 없다.
/// 2.2 cloudon 리뷰: 저장·삭제·화면 진입은 모두 면별 줄(DiverCardCloudQueue)에 서서 DiverCardCloudReconciler의 한 차례를 돈다 —
/// 무엇을 할지는 그 차례가 시작될 때의 로컬 상태가 정한다. 관례대로 non-throwing(화면이 부르는 fire-and-forget) / throwing(한 차례의
/// 결과를 확인하는 경로) 두 변형을 둔다. throwing 변형은 줄 밖에서 직접 부르지 않는다.
extension CloudKitManager {
    /// 사진을 저장했거나 지웠다 — 그 면의 줄에 **지금** 한 차례를 넣는다(fire-and-forget). 메인 액터에서 동기적으로 넣으므로
    /// 저장·삭제를 누른 순서가 곧 줄의 순서다.
    @discardableResult
    func enqueueDiverCardPhotoSync(_ side: DiverCardPhotoSide) -> Task<Bool, Never> {
        DiverCardCloudQueue.shared.enqueue(side) {
            (try? await self.syncDiverCardPhotoThrowing(side, trigger: .localChanged)) ?? false
        }
    }

    /// 한 면의 한 차례 — 게이트·백업·계정을 확인한 뒤 Reconciler가 로컬 상태를 보고 올리기·지우기·받기를 고른다. 받아서 저장했으면 true.
    func syncDiverCardPhotoThrowing(_ side: DiverCardPhotoSide, trigger: DiverCardCloudReconciler.Trigger) async throws -> Bool {
        guard DiverCardCloudSync.recordTypeDeployed, backupEnabled else { return false }
        // 2.2 cloudon 리뷰(후속): 줄에 넣을 때의 소유자 확인은 그 차례가 시작할 때 이미 지났을 수 있다(앞 차례를 기다리는 사이 로그아웃·
        //   다른 소유자 발견). 지금 다시 본다 — 깨졌으면 아무것도 하지 않는다(표시·지문 그대로).
        guard DiverCardCloudSync.turnOwnerReady else { return false }
        guard await checkAccountStatus() else { throw CloudSyncError.iCloudUnavailable }
        return try await DiverCardCloudReconciler.run(trigger, env: diverCardCloudEnvironment(for: side))
    }

    /// 카드 화면을 열 때 — 두 면 모두 줄에 한 차례씩 넣고 기다린다(로컬에 없는 면은 받고, 지운 면은 iCloud 사본을 지우고, 올린 적 없는
    /// 면은 올린다). 로컬 사진을 덮어쓰지 않는다. 하나라도 받았으면 true.
    func reconcileDiverCardPhotosOnScreenOpen() async -> Bool {
        guard DiverCardCloudSync.recordTypeDeployed, backupEnabled else { return false }
        let turns = DiverCardPhotoSide.allCases.map { side in
            DiverCardCloudQueue.shared.enqueue(side) {
                (try? await self.syncDiverCardPhotoThrowing(side, trigger: .screenOpened)) ?? false
            }
        }
        var restored = false
        for turn in turns where await turn.value { restored = true }
        return restored
    }

    /// Reconciler가 닿는 실제 저장소·네트워크. 레코드 ID는 전부 고정 이름(DiverCardCloudSync.recordID)이다.
    private func diverCardCloudEnvironment(for side: DiverCardPhotoSide) -> DiverCardCloudReconciler.Environment {
        DiverCardCloudReconciler.Environment(
            localExists: { DiverCardPhotoStore.exists(side) },
            loadLocal: { DiverCardPhotoStore.load(side) },
            saveLocalIfMissing: { (try? DiverCardPhotoStore.saveIfMissing($0, side: side)) == true },
            isPending: { DiverCardCloudDeletionLedger.isPending(side) },
            markPending: { DiverCardCloudDeletionLedger.markPending(side) },
            clearPending: { DiverCardCloudDeletionLedger.clear(side) },
            uploadedFingerprint: { DiverCardCloudUploadLedger.fingerprint(for: side) },
            setUploadedFingerprint: { DiverCardCloudUploadLedger.set($0, for: side) },
            remoteOwner: { try await self.diverCardRemoteOwnerThrowing(side) },
            upload: { try await self.uploadDiverCardPhotoThrowing($0, side: side) },
            deleteRemote: { try await self.deleteDiverCardPhotoRecordThrowing(side) },
            fetchRemote: { try await self.fetchDiverCardPhotoThrowing(side) })
    }

    /// 그 고정 이름의 서버 레코드가 누구의 것인가 — 소유자 필드만 받는다(사진 자산은 받지 않는다).
    private func diverCardRemoteOwnerThrowing(_ side: DiverCardPhotoSide) async throws -> DiverCardCloudReconciler.RemoteOwner {
        let id = DiverCardCloudSync.recordID(for: side)
        let results = try await privateDB.records(for: [DiverCardCloudSync.recordID(for: side)],
                                                  desiredKeys: [AccountDataOwnership.cloudOwnerField])
        switch results[id] {
        case .success(let record)?:
            return DiverCardCloudSync.isOwnRecord(record) ? .ours : .foreign
        case .failure(let error)?:
            if let ck = error as? CKError, ck.code == .unknownItem { return .absent }
            throw error
        case nil:
            return .absent
        }
    }

    /// 이 사진을 고정 이름으로 올린다(.allKeys — 같은 이름의 옛 사본을 덮는다).
    private func uploadDiverCardPhotoThrowing(_ data: Data, side: DiverCardPhotoSide) async throws {
        // 자산은 임시 사본에서 올린다 — 업로드 중에 사용자가 사진을 바꿔도 반쪽 파일이 올라가지 않게.
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("diverCard_\(side.rawValue)_upload.jpg")
        try data.write(to: temp, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: temp) }
        // 게이트가 닫혀 레코드가 없으면 '올렸다'고 보고하지 않는다 — 표시를 지우면 안 된다.
        guard let record = DiverCardCloudSync.makeRecord(side: side, fileURL: temp, updatedAt: Date()) else {
            throw CloudSyncError.backupDisabled
        }
        // 2.2 cloudon 리뷰(후속): 소유자 없는 카드 사진은 올리지 않는다 — 소유자 필드가 없는 레코드는 같은 iCloud를 쓰는 다른 앱 계정의
        //   기기에서도 읽힌다(canDecode). 차례가 시작한 뒤 네트워크를 기다리는 사이 로그아웃하면 stamp가 필드를 비워 둔다.
        guard DiverCardCloudSync.carriesOwner(record) else { throw DiverCardCloudReconciler.Failure.ownerUnavailable }
        let (saved, _) = try await privateDB.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        if case .failure(let error)? = saved[record.recordID] { throw error }
        dlog("☁️ 다이버 카드 사진 저장: \(side.rawValue)")
    }

    /// 고정 이름의 레코드를 지운다. 없던 레코드는 성공.
    private func deleteDiverCardPhotoRecordThrowing(_ side: DiverCardPhotoSide) async throws {
        do {
            try await privateDB.deleteRecord(withID: DiverCardCloudSync.recordID(for: side))
        } catch let error as CKError where error.code == .unknownItem {
            // 없던 레코드 — 정상
        }
    }

    /// 이 계정의 사진 바이트. 없거나 다른 소유자면 nil.
    private func fetchDiverCardPhotoThrowing(_ side: DiverCardPhotoSide) async throws -> Data? {
        do {
            let record = try await privateDB.record(for: DiverCardCloudSync.recordID(for: side))
            return DiverCardCloudSync.photoData(from: record)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    /// 계정 삭제(deleteAllUserRecordsThrowing) — 두 레코드를 지운다. 게이트가 꺼져 있으면 올린 적이 없으니 할 일이 없다.
    /// 2.2 cloudon 리뷰: 각 면의 줄 뒤에 선다 — 앞서 넣은 올리기가 이 삭제 뒤에 도착해 계정 삭제 뒤에 사진이 남지 않게.
    /// 소유자는 보지 않는다(다른 타입의 계정 삭제도 이 비공개 DB의 레코드를 소유자와 무관하게 지운다).
    func deleteAllDiverCardPhotoRecordsThrowing() async throws {
        guard DiverCardCloudSync.recordTypeDeployed else { return }
        for side in DiverCardPhotoSide.allCases {
            let outcome = await DiverCardCloudQueue.shared.enqueue(side) { () -> Result<Void, Error> in
                do {
                    try await self.privateDB.deleteRecord(withID: DiverCardCloudSync.recordID(for: side))
                } catch let error as CKError where error.code == .unknownItem {
                    // 없던 레코드 — 정상
                } catch {
                    return .failure(error)
                }
                return .success(())
            }.value
            try outcome.get()
        }
    }
}
#endif
