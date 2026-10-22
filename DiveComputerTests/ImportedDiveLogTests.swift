//
//  ImportedDiveLogTests.swift
//  DiveComputerTests
//
//  v2.2 (lane A) — 가져온 다이브의 저장·중복 판정·계정 삭제·격리.
//
//  격리 계약: 가져온 다이브는 이 앱이 측정한 기록이 아니다. 비행금지·조직/NDL 이력·PersonalBaseline·AI 리포트·
//  워치 경로에 들어가면 남의 컴퓨터가 잰 값(또는 잘못 읽은 값)이 이 앱의 안전 계산을 바꾼다. 그래서
//  `ImportedDiveLog`는 `DiveLog`와 다른 타입이고, 이 테스트가 그 타입을 언급할 수 있는 파일을 고정한다.
//  v2.2 (io, 오너 결정 2026-09-27 §7)로 두 경로가 **의도적으로** 열렸다 — (1) CloudKit 동기화: DiveLog 경로가 아니라
//  자기 레코드 타입만 다루는 ImportedDiveCloudSync.swift 한 파일(게이트 OFF — ImportedDiveCloudSyncTests),
//  (2) 로그북 통계: 시각·프로파일·기체가 없는 LogbookStatSample로만(LogbookStatisticsIsolationTests).
//

import XCTest
@testable import DiveComputer

final class ImportedDiveLogTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 주석 줄을 뺀 소스 — 금지 문구를 인용한 주석이 계약 검사를 속이지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }
            .joined(separator: "\n")
    }

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ImportedDiveLogTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    private func dive(start offset: TimeInterval, duration: TimeInterval, depth: Double = 18) -> ImportedDiveLog {
        ImportedDiveLog(sourceName: "Subsurface Divelog", sourceFileName: "f.uddf", date: t0.addingTimeInterval(offset),
                        duration: duration, maxDepth: depth, samples: [ImportedDiveSample(t: 0, depth: 0),
                                                                        ImportedDiveSample(t: duration, depth: 0)])
    }

    // MARK: - Codable (legacy-safe)

    func testLegacyJSONWithOnlyADateStillDecodes() throws {
        // 향후 필드가 늘어도 옛 저장본이 통째로 버려지지 않는다(WatermarkSettings 사고와 같은 부류 — CLAUDE.md).
        let json = #"[{"date": 800000000, "samples": [{"t": 5}], "maxDepth": 12.5}]"#
        let decoded = try JSONDecoder().decode([ImportedDiveLog].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        let d = decoded[0]
        XCTAssertEqual(d.date, Date(timeIntervalSinceReferenceDate: 800_000_000))
        XCTAssertEqual(d.importedAt, d.date, "가져온 시각을 모르면 다이브 시각")
        XCTAssertEqual(d.maxDepth, 12.5)
        XCTAssertEqual(d.duration, 0)
        XCTAssertEqual(d.notes, "")
        XCTAssertEqual(d.buddy, "")
        XCTAssertEqual(d.sourceName, "")
        XCTAssertNil(d.avgDepth)
        XCTAssertEqual(d.samples, [ImportedDiveSample(t: 5, depth: 0)])
    }

    func testEncodeDecodeRoundTripAndCompactSampleKeys() throws {
        var src = dive(start: 0, duration: 1800)
        src.samples = [ImportedDiveSample(t: 0, depth: 0, temperature: 26, pressure: 200),
                       ImportedDiveSample(t: 1.5, depth: 3.25)]
        src.notes = "n"
        src.oxygenPercent = 32
        let data = try JSONEncoder().encode([src])
        XCTAssertEqual(try JSONDecoder().decode([ImportedDiveLog].self, from: data), [src])
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"d\":3.25"), "샘플 키는 짧게(파일 크기) — \(text.prefix(200))")
        XCTAssertFalse(text.contains("\"temperature\""))
    }

    func testGasLabel() {
        var d = dive(start: 0, duration: 60)
        XCTAssertNil(d.gasLabel, "기체를 모르면 '공기'라고 가정하지 않는다")
        d.oxygenPercent = 21
        XCTAssertEqual(d.gasLabel, "Air")
        d.oxygenPercent = 36
        XCTAssertEqual(d.gasLabel, "EAN36")
        d.oxygenPercent = 18
        d.heliumPercent = 45
        XCTAssertEqual(d.gasLabel, "Tx 18/45")
    }

    // MARK: - Duplicate detection (date + duration)

    func testSameDiveImportedTwiceIsADuplicate() {
        XCTAssertTrue(ImportedDiveDuplicateDetector.isDuplicate(startA: t0, durationA: 2700, startB: t0, durationB: 2700))
    }

    func testSameDiveFromAnotherComputerIsADuplicate() {
        // 워치와 백업 컴퓨터: 시작 90 s, 시간 2분 차이(시작·종료 기준이 다르다).
        XCTAssertTrue(ImportedDiveDuplicateDetector.isDuplicate(startA: t0, durationA: 2700,
                                                                startB: t0.addingTimeInterval(90), durationB: 2820))
    }

    func testDifferentDivesAreNotDuplicates() {
        XCTAssertFalse(ImportedDiveDuplicateDetector.isDuplicate(startA: t0, durationA: 2700,
                                                                 startB: t0.addingTimeInterval(600), durationB: 2700),
                       "10분 뒤 시작은 다른 다이브")
        XCTAssertFalse(ImportedDiveDuplicateDetector.isDuplicate(startA: t0, durationA: 2700,
                                                                 startB: t0.addingTimeInterval(60), durationB: 1200),
                       "시간이 크게 다르면 다른 다이브")
        // 프리다이빙: 1분 잠수가 3분 간격으로 이어진다 — 이웃 잠수를 중복으로 버리면 안 된다.
        XCTAssertFalse(ImportedDiveDuplicateDetector.isDuplicate(startA: t0, durationA: 60,
                                                                 startB: t0.addingTimeInterval(180), durationB: 70))
    }

    func testPartitionChecksExistingDivesAndTheBatchItself() {
        let existingWatchDive = (start: t0, duration: TimeInterval(2700))
        let candidates = [dive(start: 30, duration: 2760),        // 워치 다이브와 같은 다이브
                          dive(start: 7200, duration: 2400),      // 새 다이브
                          dive(start: 7200, duration: 2400),      // 같은 파일 안의 중복
                          dive(start: 14_400, duration: 1800)]    // 새 다이브
        let p = ImportedDiveDuplicateDetector.partition(candidates: candidates, existing: [existingWatchDive])
        XCTAssertEqual(p.fresh.map(\.date), [t0.addingTimeInterval(7200), t0.addingTimeInterval(14_400)])
        XCTAssertEqual(p.duplicates.count, 2)
    }

    // MARK: - Local store

    func testStoreSavesLoadsAndDeletesInADirectory() async throws {
        let dir = try tempDir()
        let store = ImportedDiveLogStore()
        let logs = [dive(start: 0, duration: 1800), dive(start: 7200, duration: 2400)]
        try await store.save(logs, revision: 1, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.load(from: dir), .loaded(logs))
        XCTAssertTrue(ImportedDiveLogStore.hasAnyFile(in: dir))
        try await store.deleteAll(revision: 2, in: dir)
        XCTAssertEqual(ImportedDiveLogStore.load(from: dir), .empty)
        XCTAssertFalse(ImportedDiveLogStore.hasAnyFile(in: dir))
    }

    func testStaleWritesCannotOverwriteANewerSaveOrResurrectADeletedStore() async throws {
        let dir = try tempDir()
        let store = ImportedDiveLogStore()
        let old = [dive(start: 0, duration: 1800)]
        let new = [dive(start: 0, duration: 1800), dive(start: 7200, duration: 2400)]
        try await store.save(new, revision: 5, in: dir)
        try await store.save(old, revision: 4, in: dir)   // 늦게 도착한 옛 스냅숏
        XCTAssertEqual(ImportedDiveLogStore.load(from: dir), .loaded(new))
        try await store.deleteAll(revision: 7, in: dir)     // 계정 삭제
        try await store.save(new, revision: 6, in: dir)     // 삭제 전에 만들어진 저장이 뒤늦게 도착
        XCTAssertFalse(ImportedDiveLogStore.hasAnyFile(in: dir), "계정 삭제가 지운 파일이 되살아났다")
    }

    func testSavingAnEmptyListRemovesTheFile() async throws {
        let dir = try tempDir()
        let store = ImportedDiveLogStore()
        try await store.save([dive(start: 0, duration: 60)], revision: 1, in: dir)
        try await store.save([], revision: 2, in: dir)
        XCTAssertFalse(ImportedDiveLogStore.hasAnyFile(in: dir), "빈 저장소가 '자료 있음'으로 남지 않는다(소유권 판정)")
    }

    func testCorruptFileIsQuarantinedAndSalvaged() throws {
        let dir = try tempDir()
        let good = dive(start: 0, duration: 1800)
        let goodJSON = try XCTUnwrap(String(data: try JSONEncoder().encode(good), encoding: .utf8))
        let blob = "[\(goodJSON), {\"no\": \"date\"}]"
        try Data(blob.utf8).write(to: try XCTUnwrap(ImportedDiveLogStore.fileURL(in: dir)))
        XCTAssertEqual(ImportedDiveLogStore.load(from: dir), .salvaged([good], lost: 1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(ImportedDiveLogStore.corruptFileName).path),
                      "손상본은 격리 — 다음 저장이 남은 레코드를 덮지 않게")
        XCTAssertTrue(ImportedDiveLogStore.hasAnyFile(in: dir), "격리본도 계정 삭제·소유권 판정 대상")
        try ImportedDiveLogStore.deleteFiles(in: dir)
        XCTAssertFalse(ImportedDiveLogStore.hasAnyFile(in: dir))
        XCTAssertNoThrow(try ImportedDiveLogStore.deleteFiles(in: dir), "재시도는 멱등")
    }

    // MARK: - Account deletion (list + wiring)

    func testAccountDeletionRemovesTheImportedStoreAndReportsFailureHonestly() throws {
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        let deleteStart = try XCTUnwrap(auth.range(of: "func deleteAccount() async -> AccountDeletionOutcome"))
        let body = String(auth[deleteStart.upperBound...])
        let call = try XCTUnwrap(body.range(of: "try await ImportedDiveLogStore.shared.deleteAll(revision: ImportedDiveLogRevision.next())"),
                                 "계정 삭제가 가져온 다이브 저장소를 지우지 않는다")
        let success = try XCTUnwrap(body.range(of: "return .success"))
        XCTAssertLessThan(call.lowerBound, success.lowerBound, "성공을 알리기 전에 지운다")
        let cloud = try XCTUnwrap(body.range(of: "CloudKitManager.shared.deleteAllUserRecords()"))
        XCTAssertLessThan(cloud.lowerBound, call.lowerBound, "CloudKit 하드게이트 뒤(실패 시 아무것도 지우지 않는다)")
        let afterCall = String(body[call.upperBound...].prefix(400))
        XCTAssertTrue(afterCall.contains("return .localCleanupFailed"),
                      "실패를 숨기면 '삭제 완료'라고 알리고 가져온 다이브가 남는다 — CloudKit은 이미 지워졌으니 .localCleanupFailed")
        XCTAssertTrue(body.contains("try? FileManager.default.removeItem(at: DiveLogExportFile.exportDirectory())"),
                      "내보내기 임시 파일(로그 전체 사본)이 계정 삭제 뒤에도 남는다")
        XCTAssertTrue(auth.contains("if ImportedDiveLogStore.hasAnyFile() { return true }"),
                      "소유권 판정이 가져온 다이브를 '자료 있음'으로 보지 않으면 새 Apple ID가 승계한다")
        // 메모리에서도 비운다(다음 로그인 사용자가 이전 사용자의 목록을 보지 않게).
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let clear = try XCTUnwrap(vm.range(of: "private func clearUserDataFromMemory() {"))
        XCTAssertTrue(String(vm[clear.upperBound...].prefix(600)).contains("importedLogs = []"))
        let load = try XCTUnwrap(vm.range(of: "private func loadUserDataForAuthorizedOwner() {"))
        XCTAssertTrue(String(vm[load.upperBound...].prefix(400)).contains("loadImportedLogs()"))
    }

    func testDeletionListCoversBothFiles() throws {
        let dir = try tempDir()
        let names = ImportedDiveLogStore.allFileURLs(in: dir).map(\.lastPathComponent)
        // v2.2 (io — 의도적 갱신): CloudKit 삭제 툼스톤 파일이 세 번째로, io 리뷰의 '중복으로 버린 클라우드 레코드' 파일이
        //   네 번째로 들어간다(계정 삭제가 함께 지운다).
        XCTAssertEqual(Set(names), [ImportedDiveLogStore.fileName, ImportedDiveLogStore.corruptFileName,
                                    ImportedDiveLogStore.cloudTombstoneFileName, ImportedDiveLogStore.cloudDuplicateFileName])
        for name in names { try Data("x".utf8).write(to: dir.appendingPathComponent(name)) }
        try ImportedDiveLogStore.deleteFiles(in: dir)
        for name in names { XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path)) }
    }

    // MARK: - Isolation

    /// 가져온 다이브 계열 이름(`ImportedDive…` 타입 전부, `importedLogs…`, `UDDFImport…`)을 언급할 수 있는 파일은
    /// 이 목록뿐이다. CloudKit·워치 연결·비행금지·PersonalBaseline·리포트·통계 파일에 나타나면 격리가 깨진 것이다.
    /// 2.2 리뷰: 예전 패턴(`ImportedDiveLog`·`importedLogs`만)은 `ImportedDiveLogStore.load()`로 우회할 수 있었다.
    private static let isolationToken = #"\bImportedDive\w*\b|\bimportedLogs\w*\b|\bUDDFImport\w*\b"#

    func testImportedDivesReachOnlyTheirOwnFiles() throws {
        let allowed: Set<String> = [
            "ImportedDiveLog.swift", "UDDFImporter.swift", "DiveLogExport.swift", "DataExportView.swift",
            "ImportedDiveLogViews.swift", "iPhoneDiveViewModel+ImportedLogs.swift",
            "iPhoneDiveViewModel.swift",   // @Published 선언 두 줄 + 메모리 비우기 두 줄만(아래 줄 검사)
            "PaywallView.swift",           // 강제 페이월의 내보내기 버튼 표시 조건(비어 있는지)만
            "ContentView.swift",           // DEBUG 캡처 목적지(-promoDestination imported) 한 곳만 — 아래 검사
            "AuthManager.swift",           // 소유권 판정(hasAnyFile)·계정 삭제(deleteAll) 두 곳만 — 아래 검사
            "DiveLogListView.swift",       // 로그북 섹션 한 줄 + 빈 상태 판정 두 곳만 — 아래 검사
            // v2.2 (io, 오너 결정 §7 — 의도적 확장): 자기 레코드 타입(ImportedDive)만 다루는 CloudKit 동기화 한 파일.
            //   CloudKitManager·Models+CloudKit(DiveLog 경로)는 여전히 이 목록 밖이다 — 거기 나타나면 격리가 깨진 것.
            "ImportedDiveCloudSync.swift",
        ]
        let token = try NSRegularExpression(pattern: Self.isolationToken)
        let dir = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "소스 폴더를 못 찾으면 검사가 아무것도 안 하고 통과한다")
        var offenders: [String] = []
        var seen: Set<String> = []
        for url in files {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            if token.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                seen.insert(url.lastPathComponent)
                if !allowed.contains(url.lastPathComponent) { offenders.append(url.lastPathComponent) }
            }
        }
        XCTAssertTrue(offenders.isEmpty, "가져온 다이브가 격리 밖 파일에 닿았다: \(offenders)")
        XCTAssertTrue(seen.isSuperset(of: ["ImportedDiveLog.swift", "iPhoneDiveViewModel.swift", "AuthManager.swift",
                                           "DiveLogListView.swift"]),
                      "검사가 실제 파일을 보고 있는지(자기 확인)")

        // 뷰모델 본문: 선언 두 줄과 비우기 두 줄뿐 — 동기화·리포트·통계 경로에서 읽으면 안 된다.
        XCTAssertEqual(Set(try matchingLines("DiveComputer/iPhoneDiveViewModel.swift", token)), [
            "@Published var importedLogs: [ImportedDiveLog] = []",
            "@Published var importedLogsLoadState: ImportedLogsLoadState = .idle",
            "importedLogs = []   // v2.2 (lane A)",
            "importedLogsLoadState = .idle",
        ])
        XCTAssertEqual(try matchingLines("DiveComputer/iPhoneDiveViewModel.swift", token).count, 4)

        // AuthManager: 소유권 판정과 계정 삭제, 딱 두 줄.
        XCTAssertEqual(try matchingLines("DiveComputer/AuthManager.swift", token), [
            "if ImportedDiveLogStore.hasAnyFile() { return true }",
            "try await ImportedDiveLogStore.shared.deleteAll(revision: ImportedDiveLogRevision.next())",
        ], "AuthManager는 가져온 다이브를 읽지 않는다 — 있는지 보고 지우기만")

        // 로그북: 섹션 한 줄과 빈 상태 판정 두 곳 — 가져온 다이브를 이 앱의 목록·통계에 섞지 않는다.
        let list = try matchingLines("DiveComputer/DiveLogListView.swift", token)
        XCTAssertEqual(list.count, 3, "\(list)")
        XCTAssertTrue(list.allSatisfy { $0.contains("ImportedDiveLogbookSection") && !$0.contains("importedLogs") }, "\(list)")

        // ContentView: 모든 참조가 DEBUG 캡처 목적지 `case .imported:` 안에 있다.
        let content = compact(try source("DiveComputer/ContentView.swift"))
        let contentUses = token.matches(in: content, range: NSRange(content.startIndex..., in: content))
        XCTAssertLessThanOrEqual(contentUses.count, 2, "ContentView는 DEBUG 캡처 목적지에서만 가져온 다이브를 연다")
        for use in contentUses {
            let r = try XCTUnwrap(Range(use.range, in: content))
            let before = String(content[..<r.lowerBound])
            let lastCase = try XCTUnwrap(before.range(of: "case .", options: .backwards))
            XCTAssertTrue(before[lastCase.lowerBound...].hasPrefix("case .imported:"), "가져온 다이브 참조가 캡처 목적지 밖에 있다")
            let lastDebug = try XCTUnwrap(before.range(of: "#if DEBUG", options: .backwards), "DEBUG 블록 안이어야 한다")
            XCTAssertFalse(before[lastDebug.upperBound...].contains("#endif"), "DEBUG 블록 안이어야 한다 — Release 경로에서 열리면 안 된다")
        }

        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        for forbidden in ["CloudKitManager", "WatchConnectivityManager", "personalBaseline", "PersonalBaseline",
                          "generateReport", "NoFly", "saveLogs(", "logs.append", "logs.insert", "addDiveLog("] {
            XCTAssertFalse(ext.contains(forbidden), "가져온 다이브 확장이 \(forbidden)에 닿는다")
        }
    }

    /// 격리 패턴이 실제로 우회 경로를 잡는지 — 타입 이름 없이 저장소만 쓰는 코드도 걸려야 한다.
    func testIsolationTokenCatchesTheStoreAndImporterNames() throws {
        let token = try NSRegularExpression(pattern: Self.isolationToken)
        for probe in ["if case .loaded(let x) = ImportedDiveLogStore.load() {}", "ImportedDiveMerge.merge(",
                      "UDDFImporter.parse(data: d, fileName: f)", "vm.importedLogsLoadState", "let s: [ImportedDiveSample]"] {
            XCTAssertNotNil(token.firstMatch(in: probe, range: NSRange(probe.startIndex..., in: probe)), probe)
        }
        for clean in ["DiveLogStore.shared", "loadImportedLogs()", "let imported = 1"] {
            XCTAssertNil(token.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)), clean)
        }
    }

    private func matchingLines(_ relativePath: String, _ token: NSRegularExpression) throws -> [String] {
        compact(try source(relativePath)).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { token.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    // MARK: - Merge & delete wiring (2.2 review: 변이 2건이 살아남았다)

    func testMergeTreatsTheAppsOwnWatchDivesAsExisting() {
        let watchDive = DiveLog(date: t0, maxDepth: 18, avgDepth: 11, duration: 2700, avgSAC: 0,
                                startBar: 200, endBar: 0, tankConfig: TankConfig())
        let keys = ImportedDiveMerge.existingKeys(logs: [watchDive], imported: [dive(start: 7200, duration: 1800)])
        XCTAssertEqual(keys.count, 2, "이 앱의 로그도 기존 기록이다")
        XCTAssertTrue(keys.contains { $0.start == t0 && $0.duration == 2700 })

        let sameDiveFromBackupComputer = dive(start: 40, duration: 2760)
        let fresh = dive(start: 20_000, duration: 1500)
        let outcome = ImportedDiveMerge.merge(candidates: [sameDiveFromBackupComputer, fresh], imported: [], logs: [watchDive])
        XCTAssertEqual(outcome.added, 1, "워치로 기록한 다이브를 다른 컴퓨터 파일에서 다시 가져오면 중복이다")
        XCTAssertEqual(outcome.duplicates, 1)
        XCTAssertEqual(outcome.importedLogs.map(\.date), [fresh.date])
        let none = ImportedDiveMerge.merge(candidates: [sameDiveFromBackupComputer], imported: [fresh], logs: [watchDive])
        XCTAssertEqual(none.added, 0)
        XCTAssertEqual(none.importedLogs.map(\.id), [fresh.id], "추가가 없으면 목록을 그대로 둔다")
    }

    func testRemovingDropsOnlyThatDive() {
        let a = dive(start: 0, duration: 60), b = dive(start: 7200, duration: 60)
        XCTAssertEqual(ImportedDiveMerge.removing(id: a.id, from: [a, b]).map(\.id), [b.id])
    }

    func testViewModelMergesThroughThePureRuleAndPersistsEveryChange() throws {
        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        XCTAssertTrue(ext.contains("ImportedDiveMerge.merge(candidates: candidates, imported: importedLogs, logs: logs)"),
                      "병합은 이 앱의 로그(logs)까지 넘겨 중복을 판정한다 — logs를 빼면 워치 다이브가 두 번 들어간다")
        func body(_ signature: String) throws -> String {
            let start = try XCTUnwrap(ext.range(of: signature), signature)
            let rest = ext[start.upperBound...]
            let end = rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
            return String(rest[..<end])
        }
        XCTAssertTrue(try body("func mergeImportedDives(").contains("commitImportedLogs(outcome.importedLogs)"))
        XCTAssertTrue(try body("func deleteImportedDive(id: UUID) {")
            .contains("commitImportedLogs(ImportedDiveMerge.removing(id: id, from: importedLogs))"))
        XCTAssertTrue(try body("func deleteAllImportedDives() {").contains("commitImportedLogs([])"))
        let commit = try body("private func commitImportedLogs(_ updated: [ImportedDiveLog]) {")
        let assign = try XCTUnwrap(commit.range(of: "importedLogs = updated"))
        let persist = try XCTUnwrap(commit.range(of: "persistImportedLogs()"),
                                    "저장이 빠지면 삭제한 다이브가 재실행 후 되살아난다")
        XCTAssertLessThan(assign.lowerBound, persist.lowerBound)
        // 목록을 바꾸는 대입은 로드 반영과 commit뿐 — 다른 곳에서 바꾸면 저장을 건너뛸 수 있다.
        let assigns = ext.components(separatedBy: "\n").filter { $0.contains("importedLogs = ") }
        XCTAssertEqual(assigns.count, 5, "로드 4곳(empty·loaded·salvaged·unreadable) + commit 1곳: \(assigns)")
        for mutator in ["func mergeImportedDives(", "func deleteImportedDive(id: UUID) {", "func deleteAllImportedDives() {"] {
            XCTAssertTrue(try body(mutator).contains("guard canModifyImportedLogs else"), "\(mutator): 로드 전에는 쓰지 않는다")
        }
        XCTAssertTrue(ext.contains("dataAccessState == .ready && importedLogsLoadState == .loaded"))
    }

    func testViewModelRefusesChangesBeforeTheStoreIsLoaded() async {
        let vm = iPhoneDiveViewModel()   // 인증 전(.inactive), 로드 전(.idle)
        XCTAssertFalse(vm.canModifyImportedLogs)
        XCTAssertNil(vm.mergeImportedDives([dive(start: 0, duration: 1800)]), "데이터 접근 전에는 아무것도 바꾸지 않는다")
        XCTAssertTrue(vm.importedLogs.isEmpty)
    }

    // MARK: - Off-main load (2.2 review)

    func testImportedLogsAreLoadedOffTheMainActorAndOnlyForTheSameOwner() throws {
        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        let start = try XCTUnwrap(ext.range(of: "func loadImportedLogs() {"))
        let body = String(ext[start.upperBound...].prefix(900))
        XCTAssertTrue(body.contains("guard let context = captureDataWorkContext() else { return }"))
        XCTAssertTrue(body.contains("await ImportedDiveLogStore.shared.readFromDisk()"), "읽기·디코드는 actor(메인 밖)에서")
        XCTAssertTrue(body.contains("self.isCurrentDataWork(context)"), "로그아웃·계정 전환 뒤 도착한 결과는 버린다")
        XCTAssertFalse(ext.contains("ImportedDiveLogStore.load("), "메인에서 동기로 읽지 않는다")
        let view = compact(try source("DiveComputer/DataExportView.swift"))
        XCTAssertTrue(view.contains(".disabled(isImporting || !viewModel.canModifyImportedLogs)"),
                      "로드가 끝나기 전에는 가져오기를 누를 수 없다(빈 메모리로 파일을 덮지 않게)")
        XCTAssertTrue(view.contains(".onAppear { viewModel.ensureImportedLogsLoaded() }"), "읽기에 실패했으면 화면을 열 때 다시 읽는다")
    }

    func testAFileThatExistsButCannotBeReadIsNotTreatedAsEmpty() throws {
        let dir = try tempDir()
        // 파일 자리에 폴더 — 존재하지만 읽을 수 없다(데이터 보호로 잠긴 파일과 같은 갈래).
        try FileManager.default.createDirectory(at: try XCTUnwrap(ImportedDiveLogStore.fileURL(in: dir)),
                                                withIntermediateDirectories: false)
        XCTAssertEqual(ImportedDiveLogStore.load(from: dir), .unreadable,
                       "'없음'으로 읽으면 다음 가져오기·삭제의 저장이 기존 기록을 덮어쓴다")
        XCTAssertEqual(ImportedDiveLogStore.load(from: try tempDir()), .empty, "진짜 없는 파일은 빈 저장소")
    }

    // MARK: - Strings (14 locales, plural rules)

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private static let pluralKeys = ["export.count_fmt", "import.result.added", "import.result.duplicates", "import.result.unreadable",
                                     "export.uddf_skipped_fmt"]

    private func bundle(_ loc: String) throws -> Bundle {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        return try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), loc)))
    }

    func testEveryLaneStringExistsInEveryLocale() throws {
        let en = try source("DiveComputer/en.lproj/Localizable.strings")
        let block = try laneBlock(en)
        let keys = block.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.hasPrefix("\""), let end = line.dropFirst().firstIndex(of: "\"") else { return nil }
            return String(line[line.index(after: line.startIndex)..<end])
        }
        XCTAssertGreaterThanOrEqual(keys.count, 50)
        for loc in Self.locales {
            let b = try bundle(loc)
            let file = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(file.contains("/* 2.2 lane A */"), "\(loc): 헤더")
            for key in keys {
                let v = b.localizedString(forKey: key, value: "«missing»", table: nil)
                XCTAssertNotEqual(v, "«missing»", "\(loc): \(key)")
                XCTAssertFalse(v.isEmpty, "\(loc): \(key)")
            }
        }
        // 안전 문구: '비행해도 안전' 류의 표현 금지 — 이 기능은 비행 제한 계산에 쓰이지 않는다고만 말한다.
        for loc in Self.locales {
            let file = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let lane = try laneBlock(file)
            XCTAssertFalse(lane.lowercased().contains("safe to fly"), loc)
        }
    }

    /// '/* 2.2 lane A */'부터 다음 lane 헤더(또는 파일 끝)까지 — 병합 후 뒤에 붙는 다른 lane의 키를 이 lane 키로 검사하지 않게.
    private func laneBlock(_ file: String) throws -> String {
        let start = try XCTUnwrap(file.range(of: "/* 2.2 lane A */"))
        let rest = file[start.upperBound...]
        let end = rest.range(of: "/* 2.2 lane ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    /// 전체 내보내기(JSON)를 '백업'이라 부르지 않는다 — 앱에 되돌려 가져오는 길이 없다(2.2 리뷰).
    func testJSONExportIsNotSoldAsARestorableBackup() throws {
        let en = try bundle("en")
        XCTAssertEqual(en.localizedString(forKey: "export.format.json", value: nil, table: nil), "Full Export (JSON)")
        let note = en.localizedString(forKey: "export.note.json", value: nil, table: nil)
        XCTAssertTrue(note.contains("can't import this file back"), note)
        XCTAssertFalse(en.localizedString(forKey: "export.format.json_desc", value: nil, table: nil).contains("nothing left out"))
        for loc in Self.locales {
            let lane = try laneBlock(try source("DiveComputer/\(loc).lproj/Localizable.strings"))
            for key in ["export.format.json", "export.entry_desc"] {
                let line = try XCTUnwrap(lane.components(separatedBy: "\n").first { $0.hasPrefix("\"\(key)\" = ") }, "\(loc) \(key)")
                for word in ["Backup", "backup", "백업", "バックアップ", "back-up", "kopia", "copia completa", "sauvegarde",
                             "копия", "yedek", "备份", "備份", "Sicherung"] {
                    XCTAssertFalse(line.contains(word), "\(loc) \(key): '\(word)' — 복원할 수 없는 파일을 백업이라 부른다")
                }
            }
        }
    }

    func testPluralKeysResolveInEveryLocaleAndLiveOnlyInStringsdict() throws {
        for loc in Self.locales {
            let b = try bundle(loc)
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            for key in Self.pluralKeys {
                XCTAssertFalse(strings.contains("\"\(key)\" = "), "\(loc): \(key)가 .strings에도 있다")
                let fmt = b.localizedString(forKey: key, value: "«missing»", table: nil)
                XCTAssertNotEqual(fmt, "«missing»", "\(loc): \(key)")
                for n in [1, 2, 5, 21] {
                    let s = String(format: fmt, locale: Locale(identifier: loc), n)
                    XCTAssertTrue(s.contains("\(n)"), "\(loc) \(key) \(n): \(s)")
                    XCTAssertFalse(s.contains("%") || s.contains("#@"), "\(loc) \(key): \(s)")
                }
            }
        }
        let en = try bundle("en")
        func render(_ key: String, _ b: Bundle, _ loc: String, _ n: Int) -> String {
            String(format: b.localizedString(forKey: key, value: "", table: nil), locale: Locale(identifier: loc), n)
        }
        XCTAssertEqual(render("export.count_fmt", en, "en", 1), "1 dive will be exported")
        XCTAssertEqual(render("export.count_fmt", en, "en", 3), "3 dives will be exported")
        let ru = try bundle("ru")
        XCTAssertEqual(render("import.result.added", ru, "ru", 1), "Добавлено 1 погружение.")
        XCTAssertEqual(render("import.result.added", ru, "ru", 3), "Добавлено 3 погружения.")
        XCTAssertEqual(render("import.result.added", ru, "ru", 5), "Добавлено 5 погружений.")
        // 호출부는 locale을 넘긴다 — 없으면 %#@…@ 규칙이 'other'로 떨어진다.
        let view = try source("DiveComputer/DataExportView.swift")
        XCTAssertTrue(view.contains("String(format: \"export.count_fmt\".localized, locale: .current, exportCount)"))
        XCTAssertTrue(view.contains("String(format: \"export.uddf_skipped_fmt\".localized, locale: .current, skippedCount)"))
        XCTAssertTrue(view.contains("String(format: \"export.uddf_skipped_fmt\".localized, locale: locale, skipped)"))
        for key in ["import.result.added", "import.result.duplicates", "import.result.unreadable"] {
            XCTAssertTrue(view.contains("String(format: \"\(key)\".localized, locale: locale,"), key)
        }
    }

    // MARK: - Entry points & paywall

    func testExportIsReachableAndNotBehindThePaywall() throws {
        let me = compact(try source("DiveComputer/MeView.swift"))
        XCTAssertTrue(me.contains("DataExportView(viewModel: viewModel)"), "Me → 데이터 내보내기")
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("DiveLogExportToolbarButton(log: log)"), "로그 상세 → 이 다이브 내보내기")
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(list.contains("ImportedDiveLogbookSection(viewModel: viewModel, searchText: searchText)"))
        let paywall = compact(try source("DiveComputer/PaywallView.swift"))
        XCTAssertTrue(paywall.contains("DataExportView(viewModel: exportVM, showsImport: false)"),
                      "강제 페이월에서도 자기 기록을 꺼낼 수 있다 — 열어 볼 수 없는 로그북에 가져오기는 숨긴다")
        for file in ["DiveComputer/DataExportView.swift", "DiveComputer/DiveLogExport.swift", "DiveComputer/UDDFImporter.swift",
                     "DiveComputer/ImportedDiveLogViews.swift"] {
            let text = compact(try source(file))
            for gate in ["subscriptionManager", "isPro", "hasAccess", "PaywallView"] {
                XCTAssertFalse(text.contains(gate), "\(file)가 구독 상태(\(gate))를 읽는다 — 내보내기는 무료다")
            }
        }
    }
}
