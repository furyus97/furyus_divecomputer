//
//  SyncReconcileDeterminismTests.swift
//  DiveComputerTests
//
//  2.2 통합 w1 (시간대 레인이 찾은 레인 밖 결함, 오케스트레이터 결정 — 판단 순서 1: 안전·데이터 무결성).
//
//  결함: iPhoneDiveViewModel.reconcileSyncState의 'await 동안 이 기기에서 바뀌었나' 판정이
//  `JSONEncoder().encode(before) != encode(now)`였다 — sortedKeys가 없다. iOS 런타임의 JSONEncoder는 같은 값을 인코딩할
//  때마다 키 순서가 달라서(시간대 레인 측정: 같은 DiveLog 200쌍 중 0쌍 일치), base와 current에 모두 있는 로그·리포트는 늘
//  '바뀐 것'으로 판정돼 이 기기 사본이 이겼다. 결과:
//   · 다른 기기에서 편집해 클라우드가 더 새로운 로그(mergeLogs가 고른 클라우드 승자)를 reconcile이 이 기기의 옛 사본으로
//     되돌렸다 — 두 번째 기기의 메모·버디·SPG 수정이 이 iPhone에 영영 보이지 않는다.
//   · '교체' 복원이 공유 로그의 내용을 교체하지 않았다.
//
//  고치면 열리는 경로 — 그래서 같은 변경에 함께 막는다(아래 테스트가 고정):
//   · 클라우드 사본이 담지 못하는 이 기기 전용 값: cnsPercent·otu·o2ModelRangeExceeded(CloudKit 필드 아님), 프리다이브
//     서브 잠수의 minHR(HealthKit 파생 — iCloud 저장 금지로 CloudKit 사본에서 제거), 1 MB 한계로 줄인 서브 잠수 수심 샘플.
//     클라우드 사본이 이기면 이것들이 사라진다 → 이 기기 사본에서 되돌려 싣는다(시간대의 carryingLocalStamps와 같은 자리).
//   · '교체' 복원에서 iCloud에 없는(업로드되지 않은) 이 기기 로그가 사라진다 → 삭제 툼스톤이 없는 한 남긴다.
//   · 리포트는 불변(let)이고 CloudKit 사본은 심박 파생 값을 뺀 투영이다 → 이 기기에 있는 리포트는 이 기기 사본을 쓴다
//     (mergeReports와 같은 규칙).
//

import XCTest
@testable import DiveComputer

@MainActor
final class SyncReconcileDeterminismTests: XCTestCase {

    private let diveDate = Date(timeIntervalSince1970: 1_780_000_000)

    private func log(id: UUID = UUID(), note: String = "", modified: TimeInterval = 100) -> DiveLog {
        var value = DiveLog(
            id: id,
            date: diveDate,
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
        value.buddy = "Kim"
        value.location = "Moalboal"
        value.waterTempMin = 26
        value.gfLow = 40
        value.gfHigh = 85
        return value
    }

    private func report(id: UUID = UUID(), avgHR: Double = 0, maxHR: Int = 0,
                        stressZones: [StressZone] = []) -> DiveReport {
        DiveReport(
            id: id,
            diveDate: diveDate,
            diveScore: 88,
            summary: "report",
            stressZones: stressZones,
            sacProfiles: [],
            riskTimeline: [],
            recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 18,
            duration: 2_400,
            avgHR: avgHR,
            maxHR: maxHR
        )
    }

    private func state(
        logs: [DiveLog] = [],
        reports: [DiveReport] = [],
        logMarkers: [DiveLogDeletionMarker] = [],
        reportMarkers: [DiveLogDeletionMarker] = []
    ) -> iPhoneDiveViewModel.SyncState {
        .init(logs: logs, reports: reports, logDeletionMarkers: logMarkers, reportDeletionMarkers: reportMarkers)
    }

    /// 저장했다 다시 읽은 사본 — 운영의 current는 base와 같은 값의 다른 인스턴스다(saveLogs/loadLogs 왕복).
    private func roundTripped<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    // MARK: - 결함 고정(수정 전 코드에서 실패한다)

    /// await 동안 이 기기에서 아무것도 바뀌지 않았으면 mergeLogs가 고른 클라우드 승자(다른 기기의 편집)가 남아야 한다.
    func testAnUnchangedLocalLogDoesNotRevertTheCloudNewerEdit() throws {
        let id = UUID()
        let baseLog = log(id: id, note: "before", modified: 100)
        let currentLog = try roundTripped(baseLog)
        let cloudWinner = log(id: id, note: "edited on the other iPhone", modified: 200)

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [baseLog]),
            merged: state(logs: [cloudWinner]),
            current: state(logs: [currentLog])
        )

        XCTAssertEqual(result.logs.count, 1)
        XCTAssertEqual(result.logs.first?.note, "edited on the other iPhone",
                       "같은 값을 '바뀐 것'으로 판정해 다른 기기의 편집을 이 기기의 옛 사본으로 되돌렸다")
        XCTAssertEqual(result.logs.first?.modifiedDate, Date(timeIntervalSince1970: 200))
    }

    /// 비교 자체가 결정적이다 — 같은 값은 몇 번을 인코딩해도 '같다', 한 필드라도 다르면 '다르다'.
    func testTheChangedDuringAwaitComparisonIsDeterministic() throws {
        let a = log(note: "same")
        let b = try roundTripped(a)
        for _ in 0..<50 {
            XCTAssertFalse(iPhoneDiveViewModel.syncContentDiffers(a, b), "같은 값을 다르다고 판정했다")
        }
        var edited = b
        edited.buddy = "Lee"
        XCTAssertTrue(iPhoneDiveViewModel.syncContentDiffers(a, edited))
        let r = report(avgHR: 110)
        XCTAssertFalse(iPhoneDiveViewModel.syncContentDiffers(r, try roundTripped(r)))
    }

    /// await 동안 이 기기에서 바뀐 로그는 여전히 이 기기 사본이 이긴다(종전 계약 — AccountDataCorrectnessTests와 같은 성질).
    func testALocalEditDuringTheAwaitStillWins() throws {
        let id = UUID()
        let baseLog = log(id: id, note: "before", modified: 100)
        var edited = try roundTripped(baseLog)
        edited.note = "edited here while the fetch awaited"
        edited.modifiedDate = Date(timeIntervalSince1970: 300)

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [baseLog]),
            merged: state(logs: [log(id: id, note: "cloud", modified: 200)]),
            current: state(logs: [edited])
        )
        XCTAssertEqual(result.logs.first?.note, "edited here while the fetch awaited")
    }

    // MARK: - 고치면 열리는 경로를 막는다

    /// 클라우드 사본이 이겨도 이 기기에만 있는 값(산소 노출 기록, 서브 잠수 심박·수심 샘플)은 남는다.
    func testACloudWinnerKeepsThisDevicesLocalOnlyValues() throws {
        let scubaID = UUID()
        var scuba = log(id: scubaID, note: "before", modified: 100)
        scuba.cnsPercent = 42.5
        scuba.otu = 31
        scuba.o2ModelRangeExceeded = true
        var scubaCloud = log(id: scubaID, note: "edited on the other iPhone", modified: 200)
        scubaCloud.cnsPercent = nil
        scubaCloud.otu = nil
        scubaCloud.o2ModelRangeExceeded = nil

        let freeID = UUID()
        let subID = UUID()
        let fullSamples = (0..<120).map { Double($0) * 0.1 }
        var free = log(id: freeID, note: "before", modified: 100)
        free.diveMode = .freedive
        free.freediveSubDives = [FreediveSubDive(id: subID, index: 1, maxDepth: 12, duration: 120,
                                                 surfaceIntervalBefore: 0, minHR: 48, depthSamples: fullSamples)]
        var freeCloud = log(id: freeID, note: "buddy fixed elsewhere", modified: 200)
        freeCloud.diveMode = .freedive
        // Models+CloudKit: minHR 제거, 1 MB 한계면 수심 샘플을 1/2씩 줄인다.
        freeCloud.freediveSubDives = [FreediveSubDive(id: subID, index: 1, maxDepth: 12, duration: 120,
                                                      surfaceIntervalBefore: 0, minHR: nil,
                                                      depthSamples: stride(from: 0, to: fullSamples.count, by: 2).map { fullSamples[$0] })]

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [scuba, free]),
            merged: state(logs: [scubaCloud, freeCloud]),
            current: state(logs: [try roundTripped(scuba), try roundTripped(free)])
        )
        let byID = Dictionary(uniqueKeysWithValues: result.logs.map { ($0.id, $0) })

        let s = try XCTUnwrap(byID[scubaID])
        XCTAssertEqual(s.note, "edited on the other iPhone", "클라우드 승자의 편집이 남아야 한다")
        XCTAssertEqual(s.cnsPercent, 42.5, "워치가 기록한 종료 CNS를 잃었다 — CloudKit 필드가 아니다")
        XCTAssertEqual(s.otu, 31)
        XCTAssertEqual(s.o2ModelRangeExceeded, true)

        let f = try XCTUnwrap(byID[freeID])
        XCTAssertEqual(f.note, "buddy fixed elsewhere")
        XCTAssertEqual(f.freediveSubDives?.first?.minHR, 48, "기기 전용 심박(minHR)을 잃었다 — iCloud에는 없다")
        XCTAssertEqual(f.freediveSubDives?.first?.depthSamples, fullSamples, "줄인 클라우드 수심 샘플로 원본을 덮었다")
    }

    /// 클라우드 사본에 값이 있으면 그 값이 남는다(mergeLogs와 같은 '비어 있을 때만 채운다' 규칙).
    func testLocalOnlyValuesOnlyFillWhatTheWinnerLacks() throws {
        let id = UUID()
        var local = log(id: id, modified: 100)
        local.cnsPercent = 42
        var cloud = log(id: id, note: "cloud", modified: 200)
        cloud.cnsPercent = 55

        let carried = SyncLocalOnlyFields.carrying(into: [cloud], from: [local])
        XCTAssertEqual(carried.first?.cnsPercent, 55)
        XCTAssertEqual(carried.first?.note, "cloud")
        // 이 기기에 없는 로그(새 기기 복원)는 그대로다.
        let other = log(note: "cloud only")
        XCTAssertEqual(SyncLocalOnlyFields.carrying(into: [other], from: [local]).first?.note, "cloud only")
    }

    /// CloudKit 사본이 서브 잠수 필드를 통째로 생략했으면(요약만 남겨도 1 MB 초과 — Models+CloudKit의 3단계 강등) 이 기기 원본이 남는다.
    func testASubDiveFieldTheCloudOmittedComesBackFromThisDevice() throws {
        let id = UUID()
        var local = log(id: id, modified: 100)
        local.diveMode = .freedive
        local.freediveSubDives = [FreediveSubDive(index: 1, maxDepth: 20, duration: 95, surfaceIntervalBefore: 0,
                                                  minHR: 44, depthSamples: [0, 5, 10, 20, 10, 0])]
        var cloud = log(id: id, note: "cloud", modified: 200)
        cloud.diveMode = .freedive
        cloud.freediveSubDives = nil

        let carried = try XCTUnwrap(SyncLocalOnlyFields.carrying(into: [cloud], from: [local]).first)
        XCTAssertEqual(carried.freediveSubDives, local.freediveSubDives, "iCloud가 생략한 서브 잠수를 이 기기에서 되돌려 싣지 않았다")
        XCTAssertEqual(carried.note, "cloud")
    }

    /// '교체' 복원: iCloud에 없는 이 기기 로그(업로드되지 않은 다이브)는 삭제 툼스톤이 없는 한 남는다.
    func testAReplaceRestoreKeepsLocalLogsICloudDoesNotHave() throws {
        let shared = log(note: "shared", modified: 100)
        let localOnly = log(note: "never uploaded", modified: 100)
        let deletedElsewhere = log(note: "deleted on the other iPhone", modified: 100)
        let marker = DiveLogDeletionMarker(id: deletedElsewhere.id, deletedAt: Date(timeIntervalSince1970: 500))

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(logs: [shared, localOnly, deletedElsewhere]),
            merged: state(logs: [log(id: shared.id, note: "shared (iCloud copy)", modified: 200)], logMarkers: [marker]),
            current: state(logs: [try roundTripped(shared), try roundTripped(localOnly), try roundTripped(deletedElsewhere)])
        )
        let notes = Set(result.logs.map(\.note))
        XCTAssertTrue(notes.contains("never uploaded"), "iCloud에 없는 이 기기 로그를 지웠다 — 업로드 실패 뒤의 교체 복원이 다이브를 잃는다")
        XCTAssertTrue(notes.contains("shared (iCloud copy)"), "교체 복원이 공유 로그를 iCloud 사본으로 바꾸지 않았다")
        XCTAssertFalse(notes.contains("deleted on the other iPhone"), "툼스톤이 있는 로그를 되살렸다")
        XCTAssertEqual(result.logs.count, 2)
    }

    /// 리포트는 불변이고 CloudKit 사본은 심박 파생 값을 뺀 투영이다 — 이 기기에 있는 리포트는 이 기기 사본을 쓴다.
    func testReportsOnThisDeviceKeepTheirOwnCopy() throws {
        let id = UUID()
        let zone = StressZone(startTime: 60, endTime: 90, avgDepth: 15, peakHR: 142, avgRiskIndex: 40, trigger: .hrSpike)
        let local = report(id: id, avgHR: 118, maxHR: 142, stressZones: [zone])
        let cloudCopy = report(id: id, avgHR: 0, maxHR: 0, stressZones: [])
        let localOnly = report(avgHR: 101)
        let cloudOnly = report(avgHR: 0)

        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state(reports: [local, localOnly]),
            merged: state(reports: [cloudCopy, cloudOnly]),
            current: state(reports: [try roundTripped(local), try roundTripped(localOnly)])
        )
        let byID = Dictionary(uniqueKeysWithValues: result.reports.map { ($0.id, $0) })
        XCTAssertEqual(byID[id]?.avgHR, 118, "심박을 뺀 iCloud 사본으로 이 기기 리포트를 덮었다")
        XCTAssertEqual(byID[id]?.stressZones.count, 1)
        XCTAssertNotNil(byID[localOnly.id], "iCloud에 없는 이 기기 리포트를 지웠다")
        XCTAssertNotNil(byID[cloudOnly.id], "iCloud에만 있는 리포트를 받지 않았다")
    }

    // MARK: - 배선

    func testReconcileUsesTheDeterministicComparisonAndCarriesLocalOnlyValues() throws {
        let src = try compactSource("DiveComputer/iPhoneDiveViewModel.swift")
        let start = try XCTUnwrap(src.range(of: "nonisolated static func reconcileSyncState("))
        let end = try XCTUnwrap(src.range(of: "private var currentSyncState: SyncState {", range: start.upperBound..<src.endIndex))
        let body = String(src[start.upperBound..<end.lowerBound])
        XCTAssertFalse(body.contains("try? JSONEncoder().encode(value)"), "sortedKeys 없는 인코딩 비교가 돌아왔다")
        XCTAssertTrue(body.contains("syncContentDiffers(before, now)"))
        XCTAssertTrue(body.contains("SyncLocalOnlyFields.carrying("), "클라우드 사본에 이 기기 전용 값을 되돌려 싣지 않는다")
        XCTAssertTrue(body.contains("DiveTimeZoneMigration.carryingLocalStamps("), "시간대 되돌려 싣기가 빠졌다")
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    /// 주석 줄과 줄 끝 주석을 뺀 소스(공백 정규화).
    private func compactSource(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { line -> Substring in
                if let r = line.range(of: " //") { return line[..<r.lowerBound] }
                return line
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
