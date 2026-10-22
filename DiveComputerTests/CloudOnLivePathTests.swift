//
//  CloudOnLivePathTests.swift
//  DiveComputerTests
//
//  2.2 cloudon (오너 추가 결정 3, 2026-09-28) — CloudKit Production 스키마 배포 뒤 네 게이트(OxygenExposureCloudSync ·
//  DiveTimeZoneCloudSync · DiverCardCloudSync · ImportedDiveCloudSync)를 켰다. 게이트 테스트는 '게이트와 배포 목록이 함께
//  움직인다'를 본다. 이 파일은 켜진 뒤 **처음으로 도는 경로**를 네트워크 없이 돌린다 — 실제 인코더·디코더(toCKRecord /
//  DiveLog.from(record:))와 순수 함수, 그리고 바꿀 수 없는 곳은 주석을 뺀 소스로.
//
//  고정하는 것:
//   L1  실제 인코더는 새 DiveLog 필드에 **명시적 nil을 쓰지 않는다**(새 CKRecord + .changedKeys 업로드에서 nil 대입은 서버 값을
//       지운다 — 이미 iCloud에 있는 기록이 값을 모르는 기기의 업로드로 지워지면 안 된다). 인코더가 만드는 모든 키는 배포 목록 안이다
//       (CloudKitSchemaParityTests C1은 Models+CloudKit.swift의 리터럴만 보므로 게이트 파일이 쓰는 키는 여기서 런타임으로 본다).
//   L2  기록값·계산값 산소 노출과 출처가 실제 코덱 왕복 뒤에도 같다. 표지 없는 값은 계산값으로 돌아온다.
//   L3  시간대가 실제 코덱 왕복 뒤에도 같고, 시간대 키가 없는(구버전·게이트 전) 레코드는 이 기기의 기록을 지우지 않는다.
//       모르는 키가 든 레코드도 그대로 읽힌다(구버전이 새 키를 무시하는 것과 같은 성질).
//   L4  병합에서 이 기기 사본이 이겨도 iCloud 사본의 워치 기록 사실을 받아들인다(SyncLocalOnlyFields.adoptingCloudRecordedFacts) —
//       기록값은 없을 때만 채우고, 시간대는 신뢰 순위가 내려가지 않으며, 사용자 편집 필드는 건드리지 않는다. mergeLogs가 부른다.
//   L5  계정 삭제가 새 레코드 타입을 핵심 기록보다 먼저 지운다 — 쿼리로 지우는 가져온 다이브 둘이 맨 앞, 고정 이름의 카드 사진이
//       그다음(리뷰: 조회가 실패하면 아무것도 지워지지 않아야 한다). 로컬 삭제 대기 표시와 올린 사진 지문도 지운다.
//   L6  카드 사진 자산 경로: 올리는 것은 줄인 JPEG이고, 자기 소유자의 레코드만 사진으로 읽는다. 키는 배포 목록 안이다.
//   L7  지운 카드 사진은 iCloud 사본으로 되살아나지 않는다(DiverCardCloudDeletionLedger) — 표시는 지우는 순간 걸리고, 새 사진을
//       저장해도 그 자리에서 풀리지 않는다(리뷰: 첫 판은 업로드 전에 풀었다). 풀리는 순서는 DiverCardCloudReconcilerTests가 돌린다.
//   L8  가져온 다이브 동기화의 여러 주기: 툼스톤이 붙은 ID는 다시 오르내리지 않고, 중복으로 버린 사본은 다시 받지 않으며, 기억은
//       클라우드에서 사라지면 가지를 친다. 실제 소유권 스탬프로 인코딩한 레코드가 배포 목록과 같은 키를 쓴다.
//   L9  게이트가 켜지며 처음 보이는 카드 사진 iCloud 안내가 14개 언어 모두 'iCloud 백업이 켜져 있으면' 조건을 가져온 다이브 안내와
//       같은 표현으로 단다.
//

import XCTest
import CloudKit
import UIKit
@testable import DiveComputer

@MainActor
final class CloudOnLivePathTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)
    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private static let newDiveLogFields = ["cnsPercent", "otu", "o2ModelRangeExceeded", "o2ExposureSource",
                                           "timeZoneIdentifier", "utcOffsetSeconds", "timeZoneSource"]

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private func position(of needle: String, in haystack: String) throws -> String.Index {
        try XCTUnwrap(haystack.range(of: needle), "없음: \(needle)").lowerBound
    }

    /// CloudKitSchemaParityTests의 선언 `name: Set<String> = [ … ]`을 읽는다(주석을 뺀 소스).
    private func deployedList(_ name: String) throws -> Set<String> {
        let src = compact(try source("DiveComputerTests/CloudKitSchemaParityTests.swift"))
        let decl = try XCTUnwrap(src.range(of: "static let \(name): Set<String> = ["), "\(name) 선언 없음")
        let close = try XCTUnwrap(src.range(of: "]", range: decl.upperBound..<src.endIndex))
        return Set(src[decl.upperBound..<close.lowerBound].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty })
    }

    /// 실제 소유권으로 인코딩·디코딩한다 — stamp가 소유자를 찍고 canDecode가 받아들인다. 끝나면 되돌린다
    /// (AccountDataCorrectnessTests.testCloudCodecStampsOwnerAndRejectsForeignOwner와 같은 방식).
    private func withAuthorizedOwner(_ body: () throws -> Void) rethrows {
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
        let userID = "cloudon-live-path-owner"
        defaults.set(AuthManager.ownerToken(for: userID), forKey: AccountDataOwnership.localOwnerKey)
        XCTAssertEqual(AccountDataOwnership.authorize(userID: userID), .allowExisting)
        try body()
    }

    /// 30 m / 25분 EAN32 — 프로파일이 있어 기록값이 없으면 계산값이 나오는 로그.
    private func log(cns: Double? = nil, otu: Double? = nil, flag: Bool? = nil, profile: Bool = true,
                     stamp: DiveTimeZoneStamp = .unknown) -> DiveLog {
        // 나이트록스로 선언해야 한다 — TankConfig 디코더는 tankType이 공기면 O₂를 21 %로 정리하므로, 공기 + 32 %는 코덱 왕복에서
        //   계산값이 바뀐다(메모리에서만 가능한 조합이다).
        let tank = TankConfig(tankType: .nitrox, oxygenPercent: 32)
        var l = DiveLog(id: UUID(), date: t0, maxDepth: 30, avgDepth: 22, duration: 1500, avgSAC: 15,
                        startBar: 200, endBar: 60, tankConfig: tank)
        if profile {
            l.routeSamples = (0...1500).map { t in
                let depth = t < 120 ? Double(t) / 4 : (t > 1380 ? Double(1500 - t) / 4 : 30)
                return DiveRouteSample(t: t, heading: 0, depth: depth, dx: 0, dy: 0, activity: 0)
            }
        }
        l.cnsPercent = cns
        l.otu = otu
        l.o2ModelRangeExceeded = flag
        l.timeZoneStamp = stamp
        l.note = "note"
        return l
    }

    private let bali = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)
    private let seoulInferred = DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .inferredAtMigration)
    private let importedOffset = DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile)

    /// 모든 시간대 모양 — 알고/모르고, 출처 있고/없고, 범위 밖 오프셋, 빈 식별자.
    private var allStamps: [DiveTimeZoneStamp] {
        [.unknown, bali, seoulInferred, importedOffset,
         DiveTimeZoneStamp(identifier: "Europe/Berlin", utcOffsetSeconds: nil, source: .recordedAtDive),
         DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: nil),   // 미래 버전 출처(읽지 못함)
         DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: 99_999, source: .recordedAtDive),  // 범위 밖 = 모름
         DiveTimeZoneStamp(identifier: "", utcOffsetSeconds: 3600, source: .inferredAtMigration)]
    }

    private var allOxygen: [(cns: Double?, otu: Double?, flag: Bool?)] {
        [(nil, nil, nil), (55, 40, true), (nil, 21.5, nil), (.nan, -1, nil), (0, 0, false), (101.2, .infinity, true)]
    }

    private struct Shown: Equatable {
        let cns: Int, otu: Int, source: LogOxygenExposure.Source, exceeded: Bool
        init?(_ r: LogOxygenExposure.Resolved?) {
            guard let r else { return nil }
            cns = Int((r.cnsPercent * 1000).rounded()); otu = Int((r.otu * 1000).rounded())
            source = r.source; exceeded = r.modelRangeExceeded
        }
    }

    // MARK: - L1 no explicit nil, every key deployed

    func testL1_theRealEncoderNeverWritesAnExplicitNilIntoTheNewFieldsAndEveryKeyIsDeployed() throws {
        // 전제: 새 CKRecord에 nil을 대입하면 그 키가 '바뀐 키'가 된다 — .changedKeys 업로드가 서버 값을 지우는 경로다.
        let probe = CKRecord(recordType: CloudKitRecordType.diveLog)
        probe["probe"] = nil
        XCTAssertTrue(probe.changedKeys().contains("probe"), "전제가 깨졌다 — 이 검사가 아무것도 보지 못한다")

        XCTAssertTrue(OxygenExposureCloudSync.fieldsDeployed && DiveTimeZoneCloudSync.fieldsDeployed, "두 게이트가 열려 있어야 한다")
        let deployed = try deployedList("diveLogFields")
        XCTAssertTrue(Set(Self.newDiveLogFields).isSubset(of: deployed), "배포 목록에 새 필드가 없다")

        var writtenTZ = 0, writtenO2 = 0
        for stamp in allStamps {
            for o2 in allOxygen {
                let rec = log(cns: o2.cns, otu: o2.otu, flag: o2.flag, stamp: stamp).toCKRecord()
                let label = "stamp=\(stamp) o2=\(o2)"
                for key in Self.newDiveLogFields where rec.changedKeys().contains(key) {
                    XCTAssertNotNil(rec[key], "\(key)에 명시적 nil을 썼다 — 서버의 기록을 지운다 (\(label))")
                }
                let keys = Set(rec.allKeys()).union(rec.changedKeys())
                XCTAssertTrue(keys.isSubset(of: deployed), "배포되지 않은 키: \(keys.subtracting(deployed).sorted()) (\(label))")

                let tzKeys = keys.intersection(DiveTimeZoneCloudSync.Field.all)
                if !stamp.isKnown || stamp.source == nil {
                    XCTAssertTrue(tzKeys.isEmpty, "모르는(또는 출처 없는) 시간대가 키를 썼다: \(tzKeys) (\(label))")
                } else {
                    XCTAssertTrue(tzKeys.contains(DiveTimeZoneCloudSync.Field.source), label)
                    writtenTZ += 1
                }
                if keys.contains(OxygenExposureCloudSync.Field.source) { writtenO2 += 1 }
            }
        }
        XCTAssertGreaterThan(writtenTZ, 10, "시간대를 쓴 조합이 거의 없다 — 검사가 아무것도 안 한다")
        XCTAssertGreaterThan(writtenO2, 10)

        // 2.2 cloudon 리뷰(의도한 선택을 고정): 추정만 가진 사본(inferredAtMigration)도 시간대 세 키를 쓴다. 서버의 기록을 추정으로
        //   덮을 수 있는 드문 경합이 있지만(DiveTimeZoneCloudSync.write 머리말), 쓰지 않으면 워치가 다이브 현장에서 적은 추정이 새 기기로
        //   가지 않는다. 이 선택을 바꾸면 이 행이 먼저 실패한다.
        let inferred = log(stamp: seoulInferred).toCKRecord()
        XCTAssertEqual(Set(inferred.changedKeys()).intersection(DiveTimeZoneCloudSync.Field.all), Set(DiveTimeZoneCloudSync.Field.all))
        XCTAssertEqual(inferred[DiveTimeZoneCloudSync.Field.source] as? String, DiveTimeZoneSource.inferredAtMigration.rawValue,
                       "추정을 기록으로 올리면 다른 기기의 preferred가 추정을 기록보다 믿는다")
    }

    // MARK: - L2 oxygen provenance through the real codec

    func testL2_recordedAndCalculatedOxygenSurviveTheRealCodecRoundTrip() throws {
        try withAuthorizedOwner {
            var recorded = 0, calculated = 0
            for o2 in allOxygen {
                for profile in [true, false] {
                    let original = log(cns: o2.cns, otu: o2.otu, flag: o2.flag, profile: profile)
                    let before = Shown(LogOxygenExposure.resolve(original))
                    let rec = original.toCKRecord()
                    let back = try XCTUnwrap(DiveLog.from(record: rec), "실제 디코더가 자기 레코드를 읽지 못했다")
                    XCTAssertEqual(Shown(LogOxygenExposure.resolve(back)), before, "o2=\(o2) profile=\(profile)")
                    if before?.source == .recorded { recorded += 1 }
                    if before?.source == .calculated { calculated += 1 }
                }
            }
            XCTAssertGreaterThan(recorded, 3)
            XCTAssertGreaterThan(calculated, 1)

            // 표지 없는 값(다른 쓰기·수동 편집)은 기록값이 아니다 — 계산값으로 돌아온다.
            let rec = log(cns: 55, otu: 40, flag: true).toCKRecord()
            rec[OxygenExposureCloudSync.Field.source] = nil
            let unlabeled = try XCTUnwrap(DiveLog.from(record: rec))
            XCTAssertNil(unlabeled.cnsPercent)
            XCTAssertEqual(LogOxygenExposure.resolve(unlabeled)?.source, .calculated)
        }
    }

    // MARK: - L3 time zone through the real codec

    func testL3_theZoneSurvivesTheRealCodecAndARecordWithoutItKeepsTheLocalZone() throws {
        try withAuthorizedOwner {
            for stamp in [bali, seoulInferred, importedOffset] {
                let back = try XCTUnwrap(DiveLog.from(record: log(stamp: stamp).toCKRecord()))
                XCTAssertEqual(back.timeZoneStamp, stamp, "왕복이 시간대를 바꿨다")
            }
            let unknown = try XCTUnwrap(DiveLog.from(record: log().toCKRecord()))
            XCTAssertFalse(unknown.timeZoneStamp.isKnown, "모르는 시간대는 모르는 채로 — 추측하지 않는다")

            // 구버전·게이트 전 레코드: 시간대 키가 없다. 이 기기의 기록을 지우지 않는다(병합 두 규칙 모두).
            let local = log(stamp: bali)
            var older = local
            older.timeZoneStamp = .unknown
            let olderCopy = try XCTUnwrap(DiveLog.from(record: older.toCKRecord()))
            XCTAssertEqual(SyncLocalOnlyFields.adoptingCloudRecordedFacts(into: local, from: olderCopy).timeZoneStamp, bali)
            XCTAssertEqual(DiveTimeZoneMigration.carryingLocalStamps(into: [olderCopy], from: [local]).first?.timeZoneStamp, bali)

            // 모르는 키가 든 레코드(앞으로의 필드)도 그대로 읽힌다 — 구버전이 이번 새 키를 무시하는 것과 같은 성질.
            let rec = log(cns: 55, otu: 40, flag: true, stamp: bali).toCKRecord()
            rec["someFutureField"] = "x" as NSString
            let back = try XCTUnwrap(DiveLog.from(record: rec))
            XCTAssertEqual(back.timeZoneStamp, bali)
            XCTAssertEqual(back.cnsPercent, 55)
        }
    }

    // MARK: - L4 merge adoption

    func testL4_aLocalWinnerAdoptsTheCloudRecordedFactsAndNeverDowngrades() throws {
        let stamps: [DiveTimeZoneStamp] = [.unknown, seoulInferred, importedOffset, bali,
                                           DiveTimeZoneStamp(identifier: "Europe/Lisbon", utcOffsetSeconds: 0, source: .recordedAtDive)]
        let oxygen: [(Double?, Double?, Bool?)] = [(nil, nil, nil), (64.2, 51, true), (nil, 12, nil)]
        var adoptedAny = false
        for ls in stamps { for cs in stamps { for lo in oxygen { for co in oxygen {
            var local = log(cns: lo.0, otu: lo.1, flag: lo.2, stamp: ls)
            local.note = "local edit"; local.location = "Here"; local.modifiedDate = t0.addingTimeInterval(7200)
            var cloud = local
            cloud.cnsPercent = co.0; cloud.otu = co.1; cloud.o2ModelRangeExceeded = co.2
            cloud.timeZoneStamp = cs
            cloud.note = "older cloud note"; cloud.location = "There"; cloud.modifiedDate = t0
            let r = SyncLocalOnlyFields.adoptingCloudRecordedFacts(into: local, from: cloud)
            let label = "local=\(ls)/\(lo) cloud=\(cs)/\(co)"
            XCTAssertEqual(r.cnsPercent, lo.0 ?? co.0, label)
            XCTAssertEqual(r.otu, lo.1 ?? co.1, label)
            XCTAssertEqual(r.o2ModelRangeExceeded, lo.2 ?? co.2, label)
            XCTAssertEqual(r.timeZoneStamp, .preferred(existing: ls, incoming: cs), label)
            if ls.isKnown {
                XCTAssertGreaterThanOrEqual(r.timeZoneStamp.source?.trustRank ?? 0, ls.source?.trustRank ?? 0, "신뢰 순위가 내려갔다: \(label)")
            }
            XCTAssertEqual(r.note, "local edit"); XCTAssertEqual(r.location, "Here"); XCTAssertEqual(r.modifiedDate, local.modifiedDate)
            if r.timeZoneStamp != ls || r.cnsPercent != lo.0 { adoptedAny = true }
        }}}}
        XCTAssertTrue(adoptedAny, "받아들인 조합이 없다 — 검사가 아무것도 안 한다")

        // 게이트 전 복원 사본(추정·값 없음)이 이 기기 로그일 때, 같은 수정 시각의 재업로드가 싣고 온 기록이 reconcile 뒤에도 남는다.
        let bare = log(stamp: seoulInferred)
        var reuploaded = bare
        reuploaded.timeZoneStamp = bali; reuploaded.cnsPercent = 64.2; reuploaded.otu = 51
        let merged = SyncLocalOnlyFields.adoptingCloudRecordedFacts(into: bare, from: reuploaded)
        let state = iPhoneDiveViewModel.SyncState(logs: [bare], reports: [], logDeletionMarkers: [], reportDeletionMarkers: [])
        let result = iPhoneDiveViewModel.reconcileSyncState(
            base: state,
            merged: .init(logs: [merged], reports: [], logDeletionMarkers: [], reportDeletionMarkers: []),
            current: state)
        XCTAssertEqual(result.logs.first?.timeZoneStamp, bali, "추정이 기록을 이겼다")
        XCTAssertEqual(result.logs.first?.cnsPercent, 64.2)
        XCTAssertEqual(LogOxygenExposure.resolve(try XCTUnwrap(result.logs.first))?.source, .recorded)

        // mergeLogs의 '이 기기 사본이 이긴다' 가지가 이 규칙을 부른다(비공개 함수라 소스로).
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let merge = try slice(manager, from: "private func mergeLogs(", to: "let deletedIDs = Set(deletions.map(\\.id))")
        XCTAssertTrue(merge.contains("incoming: cloudLog.timeZoneStamp) } else { logMap[cloudLog.id] = SyncLocalOnlyFields.adoptingCloudRecordedFacts(into: existing, from: cloudLog) }"),
                      "이 기기 사본이 이기면 iCloud 사본의 기록 사실을 버린다")
    }

    // MARK: - L5 account deletion

    func testL5_accountDeletionRemovesTheNewRecordTypesBeforeTheCoreRecords() throws {
        XCTAssertEqual(CloudKitRecordType.gatedAuxiliaryRecordTypes, ["ImportedDive", "ImportedDiveDeletion"],
                       "게이트가 열린 뒤 계정 삭제는 가져온 다이브와 그 툼스톤까지 지운다")
        XCTAssertTrue(DiverCardCloudSync.recordTypeDeployed)

        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let delete = try slice(manager, from: "func deleteAllUserRecordsThrowing() async throws {", to: "private func deleteAllRecordsThrowing(")
        // 2.2 cloudon 리뷰(의도한 기대값 갱신): 순서가 '카드 사진 → 보조 타입 → 핵심'에서 '보조 타입 → 카드 사진 → 핵심'으로 바뀌었다.
        let accountCheck = try position(of: "case .available:", in: delete)
        let auxList = try position(of: "let auxiliaryRecordTypes = CloudKitRecordType.gatedAuxiliaryRecordTypes", in: delete)
        let auxLoop = try position(of: "for recordType in auxiliaryRecordTypes { try await deleteAllRecordsThrowing(of: recordType) }", in: delete)
        let card = try position(of: "try await deleteAllDiverCardPhotoRecordsThrowing()", in: delete)
        let core = try position(of: "let coreRecordTypes = [ CloudKitRecordType.diveLog,", in: delete)
        let coreLoop = try position(of: "for recordType in coreRecordTypes { try await deleteAllRecordsThrowing(of: recordType) }", in: delete)
        let profile = try position(of: "privateDB.deleteRecord(withID: profileID)", in: delete)
        XCTAssertLessThan(accountCheck, auxList, "계정 상태를 확인하기 전에 지우기 시작했다")
        XCTAssertLessThan(auxList, auxLoop)
        XCTAssertLessThan(auxLoop, card, "카드 사진을 보조 타입 조회보다 먼저 지운다 — 조회가 실패하면 카드 사진만 사라진 채 '.cloudDeleteFailed'가 된다")
        XCTAssertLessThan(card, core, "카드 사진을 핵심 기록 뒤에 지운다 — 실패하면 '.cloudDeleteFailed'가 거짓이 된다")
        XCTAssertLessThan(auxLoop, core, "보조 타입을 핵심 기록 뒤에 지운다 — Queryable이 없으면 로그가 지워진 뒤 실패한다")
        XCTAssertLessThan(core, coreLoop)
        XCTAssertLessThan(coreLoop, profile)
        XCTAssertEqual(delete.components(separatedBy: "try await deleteAllDiverCardPhotoRecordsThrowing()").count - 1, 1)
        XCTAssertEqual(delete.components(separatedBy: "deleteAllRecordsThrowing(of:").count - 1, 2, "쿼리 삭제는 두 루프뿐이다")

        // 카드 사진 삭제는 고정 이름으로 — CKQuery(recordName Queryable)에 기대지 않는다. 각 면의 줄 뒤에 서서, 앞서 넣은 올리기가
        //   계정 삭제 뒤에 도착하지 않게 한다.
        let cardDelete = try slice(manager, from: "func deleteAllDiverCardPhotoRecordsThrowing() async throws {", to: "#endif")
        XCTAssertTrue(cardDelete.contains("for side in DiverCardPhotoSide.allCases {"))
        XCTAssertTrue(cardDelete.contains("DiverCardCloudQueue.shared.enqueue(side)"))
        XCTAssertTrue(cardDelete.contains("privateDB.deleteRecord(withID: DiverCardCloudSync.recordID(for: side))"))
        XCTAssertTrue(cardDelete.contains("try outcome.get()"), "줄 안의 삭제 실패를 삼키면 계정 삭제가 성공으로 보고된다")
        XCTAssertFalse(cardDelete.contains("CKQuery"))

        // 로컬 정리는 삭제 대기 표시와 올린 사진 지문도 지운다 — 다음 사용자의 복원을 막거나 그 사람의 사본을 지우지 않게,
        //   다음 사용자의 사진을 '이미 올렸다'고 보지 않게.
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        XCTAssertTrue(auth.contains("for key in DiverCardCloudDeletionLedger.allKeys + DiverCardCloudUploadLedger.allKeys { UserDefaults.standard.removeObject(forKey: key) }"))
    }

    // MARK: - L6 card photo asset path

    func testL6_theCardPhotoRecordCarriesTheReducedJPEGAndOnlyItsOwnerReadsIt() throws {
        let size = CGSize(width: 4000, height: 3000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let original = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.darkGray.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill(); ctx.fill(CGRect(x: 400, y: 400, width: 1200, height: 300))
        }
        let jpeg = try XCTUnwrap(DiverCardPhotoStore.preparedJPEG(from: original))
        let decoded = try XCTUnwrap(UIImage(data: jpeg)?.cgImage)
        XCTAssertLessThanOrEqual(max(decoded.width, decoded.height), Int(DiverCardPhotoStore.maxPixelLength),
                                 "원본 크기 그대로 올리지 않는다(오너 결정 §10)")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloudon-card-\(UUID().uuidString).jpg")
        try jpeg.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }

        let deployed = try deployedList("diverCardPhotoFields")
        try withAuthorizedOwner {
            let record = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: .front, fileURL: url, updatedAt: t0),
                                       "게이트가 열려 있으면 기본 인자로 레코드를 만든다")
            XCTAssertEqual(record.recordID.recordName, "diverCardPhoto.front")
            XCTAssertNotNil(record[AccountDataOwnership.cloudOwnerField], "소유자를 찍는다")
            XCTAssertEqual(Set(record.allKeys()), deployed, "배포 목록과 같은 키")
            XCTAssertEqual(DiverCardCloudSync.photoData(from: record), jpeg, "자기 레코드는 같은 바이트로 읽힌다")

            let foreign = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: .back, fileURL: url, updatedAt: t0))
            foreign[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: "someone-else") as NSString
            XCTAssertNil(DiverCardCloudSync.photoData(from: foreign), "다른 Apple ID의 신분 문서 이미지를 받지 않는다")

            let otherType = CKRecord(recordType: "UserProfile", recordID: DiverCardCloudSync.recordID(for: .front))
            otherType[DiverCardCloudSync.Field.photo] = CKAsset(fileURL: url)
            AccountDataOwnership.stamp(otherType)
            XCTAssertNil(DiverCardCloudSync.photoData(from: otherType), "다른 레코드 타입은 카드 사진이 아니다")
        }
    }

    // MARK: - L7 pending cloud deletions

    func testL7_theDeletionLedgerMarksClearsAndReadsLegacyValuesSafely() throws {
        let name = "CloudOnLivePathTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        typealias L = DiverCardCloudDeletionLedger

        XCTAssertEqual(L.key, "diverCard.cloudDeletionPending.v1")
        XCTAssertEqual(L.allKeys, [L.key])
        XCTAssertEqual(L.pending(defaults: defaults), [], "처음에는 비어 있다")
        L.markPending(.front, defaults: defaults)
        L.markPending(.back, defaults: defaults)
        L.markPending(.front, defaults: defaults)
        XCTAssertEqual(L.pending(defaults: defaults), [.front, .back])
        XCTAssertEqual(defaults.array(forKey: L.key) as? [String], ["back", "front"], "면 원시값의 문자열 배열(정렬)")
        L.clear(.front, defaults: defaults)
        XCTAssertTrue(L.isPending(.back, defaults: defaults))
        XCTAssertFalse(L.isPending(.front, defaults: defaults))
        L.clear(.back, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: L.key), "빈 집합은 흔적을 남기지 않는다")

        // 읽지 못하는 값은 '표시 없음' — 던지지 않는다.
        defaults.set(["front", 3, "sideways"] as [Any], forKey: L.key)
        XCTAssertEqual(L.pending(defaults: defaults), [.front])
        defaults.set("front", forKey: L.key)
        XCTAssertEqual(L.pending(defaults: defaults), [])
    }

    func testL7_aDeletedCardPhotoIsRememberedEvenWhenCloudSyncCannotRunAndANewPhotoDoesNotClearIt() throws {
        let defaults = UserDefaults.standard
        let key = DiverCardCloudDeletionLedger.key
        let previous = defaults.object(forKey: key)
        defer {
            if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        defaults.removeObject(forKey: key)

        // 데이터 접근이 열리지 않은 뷰모델 — iCloud로는 아무것도 보내지 못한다. 그래도 삭제는 기억한다.
        let vm = iPhoneDiveViewModel()
        XCTAssertFalse(vm.diverCardCloudSyncAllowed, "전제: 이 뷰모델은 CloudKit에 가지 않는다")
        vm.deleteDiverCardPhotoFromCloud(.back)
        XCTAssertTrue(DiverCardCloudDeletionLedger.isPending(.back), "지금 못 지워도 기억해야 다음 화면 진입에서 되살리지 않는다")
        XCTAssertFalse(DiverCardCloudDeletionLedger.isPending(.front))
        // 2.2 cloudon 리뷰(의도한 기대값 갱신 — 첫 판은 여기서 표시가 풀리는 것을 정답으로 고정했다): 올리지 못한 새 사진은 삭제를
        //   대신하지 못한다. iCloud에는 지운 사진이 그대로 있으므로, 여기서 표시를 풀면 백업 없이 설정한 새 iPhone이나 이 기기의 다음
        //   화면 진입이 그 사진을 내려받는다. 표시는 iCloud 사본이 새 사진으로 덮인 것을 확인한 뒤에만 풀린다.
        vm.syncDiverCardPhotoToCloud(.back)
        XCTAssertTrue(DiverCardCloudDeletionLedger.isPending(.back), "올리지 못한 새 사진이 삭제 표시를 풀었다 — 지운 사진이 되살아난다")

        // 표시를 푸는 곳은 Reconciler 한 곳뿐이다 — 뷰모델·CloudKitManager·뷰 어디에도 clear 호출이 없다.
        for path in ["DiveComputer/DiverCardView.swift", "DiveComputer/iPhoneDiveViewModel.swift", "DiveComputer/AuthManager.swift"] {
            XCTAssertFalse(compact(try source(path)).contains("DiverCardCloudDeletionLedger.clear("), "\(path)가 삭제 표시를 직접 푼다")
        }
        let sync = compact(try source("DiveComputer/DiverCardCloudSync.swift"))
        let hooks = try slice(sync, from: "extension iPhoneDiveViewModel {", to: "#endif")
        XCTAssertFalse(hooks.contains("DiverCardCloudDeletionLedger.clear("), "뷰모델 훅이 삭제 표시를 푼다")
        let reconciler = try slice(sync, from: "enum DiverCardCloudReconciler {", to: "final class DiverCardCloudQueue {")
        XCTAssertEqual(reconciler.components(separatedBy: "env.clearPending()").count - 1, 2, "표시를 푸는 곳은 올리기 확인·지우기 확인 두 곳뿐이다")
        // CloudKitManager에서는 Reconciler에 넘기는 Environment의 한 칸뿐이다.
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        XCTAssertEqual(manager.components(separatedBy: "DiverCardCloudDeletionLedger.clear(").count - 1, 1)
        XCTAssertEqual(manager.components(separatedBy: "clearPending: { DiverCardCloudDeletionLedger.clear(side) }").count - 1, 1)
    }

    // MARK: - L8 imported dives over several sync cycles

    func testL8_importedDiveSyncCyclesRespectTombstonesAndRememberRejectedDuplicates() throws {
        func dive(_ date: Date) -> ImportedDiveLog {
            ImportedDiveLog(sourceName: "Subsurface", sourceFileName: "trip.uddf", sourceDiveID: "d1",
                            sourceComputer: "Suunto D5", sourceFormat: ImportedDiveSourceFormat.uddf, sourceSoftwareVersion: "5.0",
                            date: date, duration: 2820, maxDepth: 24.3, avgDepth: 14.1,
                            waterTempMin: 24, oxygenPercent: 32, tankVolumeLiters: 12, startBar: 200, endBar: 65,
                            siteName: "Blue Hole", latitude: nil, longitude: nil, notes: "", buddy: "",
                            diveNumber: 1, samples: [])
        }
        // 두 기기가 같은 파일을 따로 가져왔다: 이 기기의 mine, 다른 기기의 twin(다른 ID, 같은 다이브).
        let mine = dive(t0)
        var twin = dive(t0.addingTimeInterval(30)); twin.id = UUID()
        let other = dive(t0.addingTimeInterval(86_400))

        // 주기 1: 클라우드에는 다른 기기의 twin과 other. 이 기기는 mine을 올리고 twin·other를 받는다 → twin은 중복으로 버린다.
        var known: Set<UUID> = []
        let cloud1: Set<UUID> = [twin.id, other.id]
        let plan1 = ImportedDiveCloudSync.plan(localIDs: [mine.id], cloudIDs: cloud1, cloudTombstones: [], localTombstones: [],
                                               knownDuplicates: known)
        XCTAssertEqual(plan1.upload, [mine.id])
        XCTAssertEqual(Set(plan1.download), cloud1)
        let merged1 = ImportedDiveMerge.merge(candidates: [twin, other], imported: [mine], logs: [])
        XCTAssertEqual(merged1.duplicateIDs, [twin.id], "같은 다이브는 한 번만")
        known = ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: known, cloudIDs: cloud1, rejected: Set(merged1.duplicateIDs))
        let local2 = Set(merged1.importedLogs.map(\.id))
        XCTAssertEqual(local2, [mine.id, other.id])

        // 주기 2: 아무것도 오르내리지 않는다 — 버린 twin을 다시 받지 않는다(본문 1 Hz 프로파일 재다운로드 없음).
        let cloud2: Set<UUID> = [twin.id, other.id, mine.id]
        let plan2 = ImportedDiveCloudSync.plan(localIDs: local2, cloudIDs: cloud2, cloudTombstones: [], localTombstones: [],
                                               knownDuplicates: known)
        XCTAssertEqual(plan2, ImportedDiveCloudSync.Plan(), "안정 상태에서 계획이 비어 있지 않다: \(plan2)")

        // 주기 3: 이 기기에서 other를 지웠다(툼스톤). 클라우드 사본을 지우고 툼스톤을 올린다 — 다시 받지 않는다.
        let plan3 = ImportedDiveCloudSync.plan(localIDs: [mine.id], cloudIDs: cloud2, cloudTombstones: [], localTombstones: [other.id],
                                               knownDuplicates: known)
        XCTAssertEqual(plan3.pushTombstones, [other.id])
        XCTAssertFalse(plan3.download.contains(other.id), "지운 다이브를 클라우드 사본으로 되살렸다")
        XCTAssertTrue(plan3.upload.isEmpty)

        // 주기 4: 다른 기기가 twin을 지웠다 → 클라우드에서 사라진 twin은 기억에서 가지를 친다. 툼스톤이 붙은 ID는 어느 쪽으로도 가지 않는다.
        let cloud4: Set<UUID> = [mine.id]
        let plan4 = ImportedDiveCloudSync.plan(localIDs: [mine.id], cloudIDs: cloud4, cloudTombstones: [twin.id, other.id],
                                               localTombstones: [other.id], knownDuplicates: known)
        XCTAssertEqual(plan4, ImportedDiveCloudSync.Plan(), "\(plan4)")
        XCTAssertEqual(ImportedDiveCloudSync.knownDuplicatesAfterSync(previous: known, cloudIDs: cloud4, rejected: []), [])

        // 실제 소유권 스탬프로 인코딩한 레코드: 배포 목록(= pendingSchema)과 같은 키, 출처 메타데이터 보존, 자기 소유자만 읽는다.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CloudOnLivePathTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        try withAuthorizedOwner {
            let record = try mine.cloudRecord(payloadDirectory: dir)
            let schema = Set(ImportedDiveCloudSync.pendingSchema.filter { $0.recordType == "ImportedDive" }.map(\.name))
            XCTAssertEqual(Set(record.allKeys()), schema, "기본 스탬프가 소유자를 찍고, 키가 배포 목록과 같다")
            XCTAssertEqual(record["source"] as? String, "imported")
            XCTAssertEqual(ImportedDiveLog.from(cloudRecord: record), mine, "기본 canDecode로 자기 레코드를 읽는다")
            let tomb = ImportedDiveCloudTombstone(id: other.id, deletedAt: t0).cloudRecord()
            let tombSchema = Set(ImportedDiveCloudSync.pendingSchema.filter { $0.recordType == "ImportedDiveDeletion" }.map(\.name))
            XCTAssertEqual(Set(tomb.allKeys()), tombSchema)
            XCTAssertEqual(ImportedDiveCloudTombstone.from(record: tomb)?.id, other.id)
        }
    }

    // MARK: - L9 the copy that the gate newly shows

    func testL9_theCardPhotoICloudNoteStatesTheBackupConditionInEveryLocale() throws {
        XCTAssertTrue(DiverCardCloudSync.recordTypeDeployed, "게이트가 열려 이 문구가 보인다")
        // 각 언어에서 가져온 다이브 안내(imported.notice_synced)가 이미 쓰는 조건 표현 — 두 문구가 같은 말로 조건을 단다.
        let condition: [String: String] = [
            "en": "When iCloud backup is on", "ko": "iCloud 백업이 켜져 있으면", "ja": "iCloudバックアップがオンの場合",
            "zh-Hans": "开启 iCloud 备份时", "zh-Hant": "開啟 iCloud 備份時", "de": "Ist das iCloud-Backup aktiv",
            "es": "Si la copia de seguridad de iCloud está activada", "fr": "Si la sauvegarde iCloud est activée",
            "it": "Se il backup iCloud è attivo", "nl": "Als de iCloud-back-up aanstaat",
            "pl": "Gdy kopia zapasowa iCloud jest włączona", "pt-BR": "Com o backup do iCloud ativado",
            "ru": "Если резервное копирование в iCloud включено", "tr": "iCloud yedeklemesi açıksa",
        ]
        XCTAssertEqual(Set(condition.keys), Set(Self.locales))
        let host = Bundle(for: iPhoneDiveViewModel.self)
        var problems: [String] = []
        for loc in Self.locales {
            let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), loc)
            let b = try XCTUnwrap(Bundle(path: path))
            let note = b.localizedString(forKey: "diver_card.photos_cloud_note", value: "", table: nil)
            let imported = b.localizedString(forKey: "imported.notice_synced", value: "", table: nil)
            let fragment = condition[loc]!
            if !imported.contains(fragment) { problems.append("\(loc): 가져온 다이브 안내의 조건 표현이 바뀌었다") }
            if !note.contains(fragment) { problems.append("\(loc): 카드 사진 안내가 백업 조건 없이 iCloud 보관을 말한다 — \(note)") }
            if !note.contains("iPhone") { problems.append("\(loc): 기기 백업 경로를 말하지 않는다") }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems)")
    }
}
