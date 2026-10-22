//
//  DiveTimeZoneRestoreCarryTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone 리뷰 major #1) — iCloud 동기화 결과(병합·'교체' 복원·수동 백업)가 이 기기의 시간대 기록을 지우지 않는다.
//
//  무엇이 비어 있었나: 시간대 세 필드는 Production 배포 전까지 CloudKit에 오르지 않는다(DiveTimeZoneCloudSync 게이트).
//  fullSync의 mergeLogs는 이 기기에 있던 기록을 지켰지만, '교체' 복원은 `DiveLog.from(record:)` 사본(시간대 없음)을 그대로
//  돌려준다. reconcileSyncState가 그 사본을 결과로 남기면, applySyncStateAtomically가 '모름'을 지금 이 기기 시간대의 추정으로
//  찍는다 — 발리(UTC+8) 10:00 다이브가 서울에서 11:00이 되고, 추정이 기기와 같아 캡션도 뜨지 않는다(오너 결정 §8 위반).
//
//  ⚠️ 현재 런타임에서 이 경로가 실제로 열리지 않는 이유(이 테스트를 쓰다 발견 — 레인 밖, 보고만 함): reconcileSyncState의
//  'await 동안 바뀌었나' 판정은 `JSONEncoder().encode(before) != encode(now)`로 비교하는데 sortedKeys가 없다. iOS 런타임의
//  JSONEncoder는 같은 값을 인코딩할 때마다 키 순서가 달라서(측정: 같은 DiveLog 200쌍 중 0쌍 일치), base와 current에 모두 있는
//  로그는 항상 '바뀐 것'으로 판정돼 current(이 기기)가 이긴다. 그래서 오늘은 교체 복원도 로컬 로그를 그대로 두고, 시간대도 남는다.
//  그 판정이 고쳐지는 순간 교체 복원은 클라우드 사본을 남기게 되고, 그때 이 되돌려 싣기가 없으면 기록이 지워진다.
//  그래서 아래 reconcile 수준 테스트는 어느 쪽 사본이 이기든 참이어야 하는 성질만 단언하고, 규칙 자체는 헬퍼로 직접 고정한다.
//  2.2 통합 w1: 그 판정을 결정적으로 고쳤다(syncContentDiffers — SyncReconcileDeterminismTests). 이제 교체 복원은 공유 로그를
//  클라우드 사본으로 남기고, 이 되돌려 싣기가 실제로 시간대를 지킨다(다른 기기 전용 값은 SyncLocalOnlyFields가 같은 자리에서).
//
//  고정하는 것:
//   · carryingLocalStamps: id가 같은 이 기기 로그의 시간대 기록을 되돌려 싣는다 — 병합과 같은 규칙
//     (DiveTimeZoneStamp.preferred: 더 믿을 만한 쪽, 같은 순위면 이 기기 값). 클라우드가 더 믿을 만하면(게이트를 연 뒤
//     다른 기기의 워치 기록) 클라우드가 이긴다. 이 기기에 없는 로그는 건드리지 않는다(적용 단계의 1회 고정이 맡는다).
//   · reconcileSyncState 결과가 어느 사본을 고르든 이 기기의 기록을 잃지 않는다.
//   · 배선: reconcileSyncState가 current.logs로 되돌려 싣고, 동기화 결과를 적용하는 모든 호출(세 곳)이 reconcile을 지난다.
//

import XCTest
@testable import DiveComputer

final class DiveTimeZoneRestoreCarryTests: XCTestCase {

    private let diveStart = Date(timeIntervalSince1970: 1_790_388_000)   // 2026-09-26 02:00 UTC = 발리 10:00 = 서울 11:00
    private let baliRecorded = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
    private let seoulInferred = DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .inferredAtMigration)

    private func log(id: UUID = UUID(), note: String = "", stamp: DiveTimeZoneStamp = .unknown) -> DiveLog {
        var l = DiveLog(id: id, date: diveStart, maxDepth: 18.5, avgDepth: 11.2, duration: 2400, avgSAC: 15,
                        startBar: 200, endBar: 60, tankConfig: TankConfig(), diveMode: .scuba)
        l.note = note
        l.timeZoneStamp = stamp
        return l
    }

    /// CloudKit이 돌려주는 사본 — 같은 id, 시간대 없음(필드가 레코드에 없다).
    private func cloudCopy(of l: DiveLog, note: String? = nil) -> DiveLog {
        var c = l
        c.timeZoneStamp = .unknown
        if let note { c.note = note }
        return c
    }

    private func state(_ logs: [DiveLog]) -> iPhoneDiveViewModel.SyncState {
        .init(logs: logs, reports: [], logDeletionMarkers: [], reportDeletionMarkers: [])
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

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

    // MARK: - 규칙(헬퍼)

    func testCloudCopiesGetThisDevicesZoneBack() throws {
        let bali = log(note: "bali", stamp: baliRecorded)
        let legacy = log(note: "pre-2.2", stamp: seoulInferred)
        let carried = DiveTimeZoneMigration.carryingLocalStamps(
            into: [cloudCopy(of: bali, note: "edited on iPad"), cloudCopy(of: legacy)], from: [bali, legacy])

        let back = try XCTUnwrap(carried.first { $0.id == bali.id })
        XCTAssertEqual(back.note, "edited on iPad", "되돌려 싣기가 시간대 말고 다른 필드까지 로컬 값으로 바꿨다")
        XCTAssertEqual(back.timeZoneStamp, baliRecorded, "클라우드 사본이 워치가 기록한 다이브 시간대를 지웠다")
        XCTAssertEqual(DiveLocalTime.clock24(back.date, in: back.displayTimeZone), "10:00",
                       "서울에서 교체 복원하면 발리 10:00 다이브가 11:00이 된다")
        XCTAssertEqual(try XCTUnwrap(carried.first { $0.id == legacy.id }).timeZoneStamp, seoulInferred,
                       "2.2 이전 로그의 1회 고정이 복원 때마다 그곳의 시간대로 다시 찍힌다")
    }

    func testTheMoreTrustedStampWinsAndTiesKeepThisDevice() throws {
        // 로컬은 추정, 클라우드는 (게이트를 연 뒤) 다른 기기의 워치 기록 → 클라우드.
        let local = log(stamp: seoulInferred)
        var cloud = local
        cloud.timeZoneStamp = baliRecorded
        XCTAssertEqual(DiveTimeZoneMigration.carryingLocalStamps(into: [cloud], from: [local])[0].timeZoneStamp, baliRecorded,
                       "더 믿을 만한 클라우드 기록을 로컬 추정이 막았다")

        // 같은 순위면 이 기기 값 — 도착 순서로 찍힌 시각이 바뀌지 않는다.
        var otherGuess = local
        otherGuess.timeZoneStamp = DiveTimeZoneStamp(identifier: "Europe/Berlin", utcOffsetSeconds: 7200, source: .inferredAtMigration)
        XCTAssertEqual(DiveTimeZoneMigration.carryingLocalStamps(into: [otherGuess], from: [local])[0].timeZoneStamp, seoulInferred)
    }

    func testLogsThisDeviceNeverHadAreLeftForTheApplyStep() {
        let onlyInCloud = log(stamp: .unknown)
        let carried = DiveTimeZoneMigration.carryingLocalStamps(into: [onlyInCloud], from: [log(stamp: baliRecorded)])
        XCTAssertFalse(carried[0].timeZoneStamp.isKnown, "이 기기에 없던 로그에 다른 로그의 시간대를 실었다")
        let viaReconcile = iPhoneDiveViewModel.reconcileSyncState(base: state([]), merged: state([onlyInCloud]), current: state([]))
        XCTAssertEqual(viaReconcile.logs.map(\.id), [onlyInCloud.id])
        XCTAssertFalse(viaReconcile.logs[0].timeZoneStamp.isKnown)
    }

    // MARK: - reconcile · 배선

    /// 어느 사본이 이기든(현재는 JSON 키 순서 때문에 이 기기 사본, 판정이 고쳐지면 클라우드 사본) 기록은 남아야 한다.
    func testReplaceRestoreKeepsTheRecordedZoneWhicheverCopyWins() throws {
        let bali = log(note: "bali", stamp: baliRecorded)
        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state([bali]), merged: state([cloudCopy(of: bali, note: "edited on iPad")]), current: state([bali]))
        let back = try XCTUnwrap(result.logs.first { $0.id == bali.id })
        XCTAssertEqual(back.timeZoneStamp, baliRecorded, "교체 복원이 워치가 기록한 다이브 시간대를 지웠다")
    }

    func testEveryAppliedSyncResultGoesThroughTheCarryingReconcile() throws {
        let vm = try compactSource("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertTrue(vm.contains("logs: DiveTimeZoneMigration.carryingLocalStamps(into: resultLogs.values.sorted { $0.date > $1.date }, from: current.logs),"),
                      "reconcileSyncState가 이 기기의 시간대 기록을 되돌려 싣지 않는다 — '교체' 복원이 기록을 지운다")
        let applies = vm.components(separatedBy: "applySyncStateAtomically(").count - 1
        let throughReconcile = vm.components(separatedBy: "applySyncStateAtomically(Self.reconcileSyncState(").count - 1
        XCTAssertEqual(throughReconcile, 3, "앱 시작 동기화·복원·수동 백업 세 곳")
        XCTAssertEqual(applies, throughReconcile + 1, "reconcileSyncState를 거치지 않고 동기화 결과를 적용하는 경로가 생겼다(+1은 정의)")
        let ck = try compactSource("DiveComputer/CloudKitManager.swift")
        XCTAssertTrue(ck.contains("markSyncCompleted() return (cloudLogs, cloudReports, cloudDeletions)"),
                      "'교체' 복원이 클라우드 사본을 그대로 돌려주는 전제가 바뀌었다 — 이 테스트의 가정을 다시 볼 것")
    }
}
