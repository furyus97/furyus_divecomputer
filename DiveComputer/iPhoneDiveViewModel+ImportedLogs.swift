//
//  iPhoneDiveViewModel+ImportedLogs.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): 가져온 다이브(UDDF)의 메모리 상태 — `importedLogs`.
//
//  이 확장은 **읽기·저장·삭제**와, v2.2 (io)부터 **CloudKit 동기화(게이트 — 2.2 cloudon, 2026-09-28 배포로 ON)**를 한다. 가져온 다이브는 이 앱의
//  `logs`에 들어가지 않고, 그래서 비행금지·조직 이력·PersonalBaseline·AI 리포트·워치 어디에도 닿지 않는다
//  (ImportedDiveLog.swift 머리말, ImportedDiveLogTests). 여기서 그 경로들을 부르지 말 것.
//  CloudKit은 오너 결정 2026-09-27 §7로 허용됐다 — 단 `DiveLog` 경로(CloudKitManager의 로그 동기화)가 아니라
//  자기 레코드 타입만 다루는 `ImportedDiveCloudSync`를 통해서, `fieldsDeployed`가 켜진 뒤에만.
//
//  소유권: 로드·저장은 데이터 접근이 열린(.ready) 동안에만 한다. 다른 Apple ID가 로그인하면 `activateDataAccess`가
//  메모리를 비우고(clearUserDataFromMemory) 소유권 판정을 다시 한다 — 이 파일이 그 판정을 우회하지 않는다.
//
//  로드는 메인 밖이다(2.2 리뷰): 파일에는 샘플까지 들어 있어 커질 수 있다. 읽기는 ImportedDiveLogStore(actor)에서
//  돌고, 결과는 로드를 시작할 때 잡은 세대·소유자가 그대로일 때만 대입한다. **로드가 끝나기(`.loaded`) 전에는
//  쓰지 않는다** — 빈 메모리로 저장하면 파일에 있던 기록이 지워진다.
//

#if os(iOS)
import Foundation

extension iPhoneDiveViewModel {

    /// 앱 시작·로그인 시 파일에서 읽는다(loadUserDataForAuthorizedOwner가 부른다). 메인 밖에서 읽는다.
    func loadImportedLogs() {
        guard let context = captureDataWorkContext() else { return }
        guard importedLogsLoadState != .loading, importedLogsLoadState != .loaded else { return }
        importedLogsLoadState = .loading
        Task { [weak self] in
            let result = await ImportedDiveLogStore.shared.readFromDisk()
            // 로그아웃·계정 전환·계정 삭제가 그사이 일어났으면 버린다 — 다른 사용자의 메모리에 넣지 않는다.
            guard let self, self.isCurrentDataWork(context) else { return }
            self.applyImportedLoad(result)
        }
    }

    /// 읽지 못했거나(첫 잠금 해제 전 등) 아직 읽지 않았으면 다시 읽는다 — 내보내기·가져오기 화면이 열릴 때 부른다.
    func ensureImportedLogsLoaded() {
        guard importedLogsLoadState == .idle || importedLogsLoadState == .unreadable else { return }
        loadImportedLogs()
    }

    private func applyImportedLoad(_ result: ImportedDiveLogStore.LoadResult) {
        switch result {
        case .empty:
            importedLogs = []
            importedLogsLoadState = .loaded
        case .loaded(let logs):
            // 2.2 (lane timezone 리뷰 #2): 2.2 TestFlight에서 가져온 다이브의 벽시계를 지금 보이는 대로 한 번 고정하고 곧바로 쓴다 —
            //   쓰지 않으면 다음 실행이 그때의 시간대로 다시 고정한다('한 번'이 아니게 된다).
            let pinned = ImportedDiveWallClock.pinningLegacy(logs)
            importedLogs = pinned.dives.sorted { $0.date > $1.date }
            importedLogsLoadState = .loaded
            if pinned.changed > 0 {
                persistImportedLogs()
                dlog("🕐 2.2 가져온 다이브 벽시계 1회 고정: \(pinned.changed)개 — \(TimeZone.current.identifier)")
            }
        case .salvaged(let logs, let lost):
            // 부분 복원은 아래에서 어차피 저장한다 — 같은 고정을 거친다.
            importedLogs = ImportedDiveWallClock.pinningLegacy(logs).dives.sorted { $0.date > $1.date }
            importedLogsLoadState = .loaded
            dlog("⚠️ importedDiveLogs 부분 복원: \(logs.count)개, 손실 \(lost)개 — 원본은 격리본으로 이동")
            persistImportedLogs()
        case .unreadable:
            // 파일은 있는데 읽지 못했다 — 빈 목록으로 저장하면 기록을 잃는다. 쓰기를 막고 다음 화면 진입 때 재시도한다.
            importedLogs = []
            importedLogsLoadState = .unreadable
            dlog("⚠️ importedDiveLogs 읽기 실패(파일 있음) — 저장을 막고 재시도 대기")
        }
    }

    /// v2.2 (io, 오너 결정 §7): 로그북 통계의 입력 — 이 앱의 로그와 가져온 다이브를 합치는 **유일한** 곳.
    ///   통계(`DiveAggregateStats`·`DiveLogSummaryDepth`·vm.totalDives/totalDiveTime)만 이 값을 읽는다. 표본에는 시각·
    ///   프로파일·기체가 없어 비행금지·조직 부하·NDL·감압·CNS 계산의 입력이 될 수 없다(LogbookStatisticsIsolationTests).
    ///   io 리뷰: 이 앱의 로그와 같은 다이브인 가져온 다이브는 여기서 뺀다 — 가져온 뒤에 같은 다이브가 `logs`에 들어오면
    ///   (새 기기의 iCloud 복원이 파일 열기보다 늦게 끝나는 경우) 두 번 세졌다(ImportedDiveMerge.excludingAppLogDuplicates).
    var logbookStatSamples: [LogbookStatSample] {
        logs.map(\.logbookStatSample)
            + ImportedDiveMerge.excludingAppLogDuplicates(importedLogs, logs: logs).map(\.logbookStatSample)
    }

    /// 가져온 다이브 목록을 바꿀 수 있는가 — 데이터 접근이 열려 있고 파일을 끝까지 읽은 뒤에만.
    var canModifyImportedLogs: Bool {
        dataAccessState == .ready && importedLogsLoadState == .loaded
    }

    /// 가져오기 결과를 반영한다 — 중복(이 앱의 로그·이미 가져온 다이브·같은 파일 안)은 버리고 새 것만 추가.
    /// - Returns: 추가된 수와 중복으로 건너뛴 수. 데이터 접근이 닫혀 있거나 파일을 아직 읽지 못했으면 nil(아무것도 바꾸지 않는다).
    @discardableResult
    func mergeImportedDives(_ candidates: [ImportedDiveLog]) -> (added: Int, duplicates: Int)? {
        guard canModifyImportedLogs else { return nil }
        let outcome = ImportedDiveMerge.merge(candidates: candidates, imported: importedLogs, logs: logs)
        if outcome.added > 0 { commitImportedLogs(outcome.importedLogs) }
        return (outcome.added, outcome.duplicates)
    }

    func deleteImportedDive(id: UUID) {
        guard canModifyImportedLogs else { return }
        recordImportedCloudTombstones([id])
        commitImportedLogs(ImportedDiveMerge.removing(id: id, from: importedLogs))
    }

    func deleteAllImportedDives() {
        guard canModifyImportedLogs else { return }
        recordImportedCloudTombstones(importedLogs.map(\.id))
        commitImportedLogs([])
    }

    /// v2.2 (io): CloudKit 동기화가 켜져 있을 때만 삭제를 툼스톤으로 기억한다 — 오프라인에서 지운 다이브가 다음 동기화에서
    ///   클라우드 사본으로 되살아나지 않게. 게이트가 꺼져 있으면 클라우드에 사본이 없으니 기억할 것도 없다.
    private func recordImportedCloudTombstones(_ ids: [UUID]) {
        guard ImportedDiveCloudSync.fieldsDeployed, !ids.isEmpty, let context = captureDataWorkContext() else { return }
        ImportedDiveCloudTombstoneLedger.shared.record(ids: ids, context: context)
    }

    // MARK: - CloudKit (v2.2 io — gated; on since the 2026-09-28 schema deployment, 2.2 cloudon)

    /// 가져온 다이브 ↔ CloudKit — fire-and-forget 변형. prepareCloudSync가 이 앱의 로그 동기화를 끝낸 뒤 부른다.
    ///   실패해도 로그 동기화의 완료 표시는 바꾸지 않는다: 워터마크가 없어 다음 동기화가 같은 계획을 다시 세운다.
    func syncImportedDives() async {
        do {
            try await syncImportedDivesThrowing()
        } catch {
            dlog("⚠️ 가져온 다이브 CloudKit 동기화 실패 — 다음 동기화에서 재시도: \(error.localizedDescription)")
        }
    }

    /// throwing 변형(CloudKitManager의 foo()/fooThrowing() 규칙). 게이트가 꺼져 있으면 즉시 반환한다.
    func syncImportedDivesThrowing() async throws {
        guard ImportedDiveCloudSync.fieldsDeployed else { return }
        guard canModifyImportedLogs, let context = captureDataWorkContext() else { return }
        guard let remote = try await ImportedDiveCloudSync.fetchRemoteStateThrowing() else { return }
        let disk = await ImportedDiveLogStore.shared.readCloudTombstones()
        let knownDuplicates = await ImportedDiveLogStore.shared.readCloudDuplicates()
        guard isCurrentDataWork(context), canModifyImportedLogs else { return }
        var local: [UUID: ImportedDiveCloudTombstone] = [:]
        for t in disk + ImportedDiveCloudTombstoneLedger.shared.added(for: context) where local[t.id] == nil {
            local[t.id] = t
        }
        let plan = ImportedDiveCloudSync.plan(localIDs: Set(importedLogs.map(\.id)),
                                              cloudIDs: remote.diveIDs,
                                              cloudTombstones: remote.tombstoneIDs,
                                              localTombstones: Set(local.keys),
                                              knownDuplicates: knownDuplicates)
        // 1) 이 기기의 삭제를 먼저 반영(레코드 삭제 → 툼스톤).
        try await ImportedDiveCloudSync.pushTombstonesThrowing(plan.pushTombstones.compactMap { local[$0] })
        guard isCurrentDataWork(context), canModifyImportedLogs else { return }
        // 2) 다른 기기에서 지운 다이브를 로컬에서도 지운다.
        if !plan.removeLocally.isEmpty {
            let drop = Set(plan.removeLocally)
            commitImportedLogs(importedLogs.filter { !drop.contains($0.id) })
        }
        // 3) 올리기 — 계획을 세운 뒤 지운 다이브가 있을 수 있어 현재 목록에서 다시 고른다.
        let uploadIDs = Set(plan.upload)
        try await ImportedDiveCloudSync.uploadThrowing(importedLogs.filter { uploadIDs.contains($0.id) })
        guard isCurrentDataWork(context), canModifyImportedLogs else { return }
        // 4) 내려받기 — 가져오기와 같은 병합 규칙(이 앱의 로그·가져온 다이브와 중복 판정). 그사이 이 기기에서 지운 것은 뺀다.
        let downloaded = try await ImportedDiveCloudSync.downloadThrowing(ids: plan.download)
        guard isCurrentDataWork(context), canModifyImportedLogs else { return }
        let deletedMeanwhile = Set(ImportedDiveCloudTombstoneLedger.shared.added(for: context).map(\.id))
        let knownIDs = Set(importedLogs.map(\.id))
        let fresh = downloaded.filter { !deletedMeanwhile.contains($0.id) && !knownIDs.contains($0.id) }
        var rejected: Set<UUID> = []
        if !fresh.isEmpty {
            let outcome = ImportedDiveMerge.merge(candidates: fresh, imported: importedLogs, logs: logs)
            if outcome.added > 0 { commitImportedLogs(outcome.importedLogs) }
            rejected = Set(outcome.duplicateIDs)
        }
        // 5) v2.2 (io 리뷰): 중복으로 버린 클라우드 레코드를 기억한다 — 다음 계획이 같은 본문을 다시 내려받지 않게
        //    (knownDuplicatesAfterSync). 클라우드에서 사라진 ID는 이때 가지를 친다. 바뀐 게 없으면 쓰지 않는다.
        let updatedDuplicates = ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: knownDuplicates,
                                                                                cloudIDs: remote.diveIDs,
                                                                                rejected: rejected)
        if updatedDuplicates != knownDuplicates {
            try await ImportedDiveLogStore.shared.saveCloudDuplicates(updatedDuplicates, revision: ImportedDiveLogRevision.next())
        }
    }

    /// 목록을 바꾸는 유일한 길 — 메모리 대입과 파일 저장을 떼어 놓지 않는다(저장이 빠지면 삭제한 다이브가 재실행 후 되살아난다).
    private func commitImportedLogs(_ updated: [ImportedDiveLog]) {
        importedLogs = updated
        persistImportedLogs()
    }

    /// 파일 쓰기는 ImportedDiveLogStore(actor)가 직렬화한다 — 계정 삭제의 deleteAll이 먼저 큐에 든 쓰기 뒤에 온다.
    private func persistImportedLogs() {
        let snapshot = importedLogs
        let revision = ImportedDiveLogRevision.next()
        Task.detached(priority: .utility) {
            do {
                try await ImportedDiveLogStore.shared.save(snapshot, revision: revision)
            } catch {
                await MainActor.run { dlog("⚠️ importedDiveLogs 저장 실패: \(error.localizedDescription)") }
            }
        }
    }
}
#endif
