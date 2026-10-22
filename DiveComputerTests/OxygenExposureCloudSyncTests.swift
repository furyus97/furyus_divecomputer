//
//  OxygenExposureCloudSyncTests.swift
//  DiveComputerTests
//
//  2.2 통합 w2 (오너 추가 결정 2026-09-27 후속) — CNS·OTU의 iCloud 매핑과 그 게이트, 그리고 동기화 뒤의 출처(기록값 vs 계산값).
//
//  고정하는 것:
//   · 게이트(fieldsDeployed)가 닫혀 있으면 DiveLog 레코드에 네 키가 **하나도** 생기지 않는다(Production 스키마 잠김).
//     2.2 cloudon: 오너가 2026-09-28 배포를 마쳐 게이트가 열렸다 — 실제 인코더가 기록값을 쓰는 것도 고정한다.
//   · 게이트를 여는 순서: Production 배포 → CloudKitSchemaParityTests.diveLogFields에 네 이름 → 게이트. 어긋나면 실패한다.
//     Models+CloudKit.swift가 네 키를 리터럴로 직접 쓰지 않고(게이트 우회 금지) 인코더·디코더가 게이트를 거친다.
//   · 출처: 계산값은 어떤 경로로도 쓰이지 않고(저장된 기록 필드만 읽는다), 표지 "recorded"가 없는 값은 읽을 때 버려진다.
//     그래서 동기화를 한 바퀴 돈 로그의 CNS·OTU 표시(값·출처·모델 범위 초과)는 동기화 전과 같다 — 게이트를 열어도, 닫아도.
//   · 조건부 쓰기: 기록값이 없는 로그는 키를 쓰지 않는다(.changedKeys 업로드가 다른 기기의 기록값을 지우지 않게).
//   · SyncLocalOnlyFields의 '승자에 값이 없을 때만' 규칙이 게이트가 닫혀도 열려도 기록값을 지킨다.
//

import XCTest
import CloudKit
@testable import DiveComputer

final class OxygenExposureCloudSyncTests: XCTestCase {

    private typealias Sync = OxygenExposureCloudSync
    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)
    private let fixedID = UUID(uuidString: "0F5B8E7A-4D3C-4A21-9C1E-7B2A6D9E0C11")!

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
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

    /// 30 m / 25분 EAN32 — 프로파일이 있어 기록이 없으면 '계산값'이 나오는 로그.
    private func log(cns: Double? = nil, otu: Double? = nil, flag: Bool? = nil, profile: Bool = true) -> DiveLog {
        var tank = TankConfig()
        tank.oxygenPercent = 32
        var l = DiveLog(id: fixedID, date: t0, maxDepth: 30, avgDepth: 22, duration: 1500, avgSAC: 15,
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
        return l
    }

    /// 새 기기가 iCloud에서 받는 사본: 이 로그의 산소 필드를 비운 뒤, 레코드에서 읽은 값만 싣는다(DiveLog.from(record:)의 순서).
    private func restoredCopy(of original: DiveLog, from record: CKRecord) -> DiveLog {
        var copy = original
        copy.cnsPercent = nil
        copy.otu = nil
        copy.o2ModelRangeExceeded = nil
        Sync.read(from: record, into: &copy)
        return copy
    }

    private func record(for l: DiveLog, deployed: Bool) -> CKRecord {
        let r = CKRecord(recordType: CloudKitRecordType.diveLog)
        Sync.write(l, to: r, deployed: deployed)
        return r
    }

    /// 표시에 쓰는 판정 — 값·출처·모델 범위 초과. 부동소수 비교를 피하려고 0.001 단위로 반올림한다.
    private struct Shown: Equatable {
        let cns: Int, otu: Int, source: LogOxygenExposure.Source, exceeded: Bool
        init?(_ r: LogOxygenExposure.Resolved?) {
            guard let r else { return nil }
            cns = Int((r.cnsPercent * 1000).rounded()); otu = Int((r.otu * 1000).rounded())
            source = r.source; exceeded = r.modelRangeExceeded
        }
    }

    /// 산소 필드 조합 전부(있음 · 없음 · NaN · 음수) × 프로파일 유무.
    private func allCombinations() -> [DiveLog] {
        let cnsValues: [Double?] = [nil, 0, 42.6, 101.2, .nan, -3]
        let otuValues: [Double?] = [nil, 0, 37.9, .infinity]
        let flags: [Bool?] = [nil, false, true]
        var out: [DiveLog] = []
        for p in [true, false] { for c in cnsValues { for o in otuValues { for f in flags {
            out.append(log(cns: c, otu: o, flag: f, profile: p))
        }}}}
        return out
    }

    // MARK: - 게이트

    /// 2.2 cloudon — 의도적 갱신(오너 추가 결정 3, 2026-09-28 Production 배포 완료): 종전 `testClosedGateWritesNoOxygenKey…`는
    ///   정적 게이트가 닫혀 있고 실제 인코더(`toCKRecord()`)가 네 키를 하나도 쓰지 않는다고 고정했다. 배포가 끝나 게이트가 열렸으므로
    ///   이제 실제 인코더가 기록값을 쓰는 것을 고정하고, 닫힌 경로(`deployed: false`)가 아무것도 쓰지 않는다는 성질은 그대로 남긴다.
    ///   게이트와 배포 목록이 함께 움직이는지는 바로 아래 testGateCannotOpenWithoutTheParityList…가 계속 본다.
    func testOpenGateWritesRecordedValuesAndTheClosedPathStillWritesNothing() throws {
        XCTAssertTrue(Sync.fieldsDeployed, "오너가 2026-09-28 Production에 배포했다 — 게이트가 열려 있어야 한다")
        let rec = log(cns: 55, otu: 40, flag: true).toCKRecord()
        XCTAssertEqual(rec[Sync.Field.cnsPercent] as? Double, 55, "실제 인코더가 기록값을 싣는다")
        XCTAssertEqual(rec[Sync.Field.otu] as? Double, 40)
        XCTAssertEqual(rec[Sync.Field.modelRangeExceeded] as? Int64, 1)
        XCTAssertEqual(rec[Sync.Field.source] as? String, "recorded")
        XCTAssertTrue(record(for: log(cns: 55, otu: 40, flag: true), deployed: false).allKeys().isEmpty,
                      "닫힌 경로는 여전히 아무 키도 만들지 않는다(되돌리는 한 줄이 안전하다)")

        // 매핑 자체는 준비돼 있다 — 이름·타입이 오너에게 넘기는 목록과 같다.
        XCTAssertEqual(Sync.Field.all, ["cnsPercent", "otu", "o2ModelRangeExceeded", "o2ExposureSource"])
        XCTAssertEqual(Sync.pendingDeployment.map(\.field), Sync.Field.all)
        XCTAssertEqual(Sync.pendingDeployment.map(\.type), ["Double", "Double", "Int(64)", "String"])
        XCTAssertTrue(Sync.pendingDeployment.allSatisfy { $0.recordType == "DiveLog" })
        XCTAssertEqual(Sync.recordedSource, "recorded", "CSV o2_exposure_source와 같은 어휘")

        let open = record(for: log(cns: 55, otu: 40, flag: true), deployed: true)
        XCTAssertEqual(open[Sync.Field.cnsPercent] as? Double, 55)
        XCTAssertEqual(open[Sync.Field.otu] as? Double, 40)
        XCTAssertEqual(open[Sync.Field.modelRangeExceeded] as? Int64, 1, "Int(64) 0/1로 쓴다")
        XCTAssertEqual(open[Sync.Field.source] as? String, "recorded")
    }

    /// 게이트를 여는 순서를 강제한다: 배포 → CloudKitSchemaParityTests 목록 갱신 → 게이트.
    ///   그리고 Models+CloudKit.swift가 산소 필드를 리터럴 키로 우회해 쓰지 않는다(게이트 밖 쓰기 금지).
    func testGateCannotOpenWithoutTheParityListAndNoLiteralBypassExists() throws {
        let parity = try source("DiveComputerTests/CloudKitSchemaParityTests.swift")
        let start = try XCTUnwrap(parity.range(of: "diveLogFields: Set<String> = ["))
        let end = try XCTUnwrap(parity.range(of: "]", range: start.upperBound..<parity.endIndex))
        let deployedList = String(parity[start.upperBound..<end.lowerBound])
        for field in Sync.Field.all {
            let listed = deployedList.contains("\"\(field)\"")
            if Sync.fieldsDeployed {
                XCTAssertTrue(listed, "게이트가 열렸는데 \(field)가 배포 목록에 없다 — CloudKit Console에서 먼저 배포하라")
            } else {
                XCTAssertFalse(listed, "\(field)가 배포 목록에 있는데 게이트가 닫혀 있다 — 둘 중 하나가 틀렸다")
            }
        }

        let codec = compact(try source("DiveComputer/Models+CloudKit.swift"))
        for field in Sync.Field.all {
            XCTAssertFalse(codec.contains("\"\(field)\""), "Models+CloudKit.swift가 \(field)를 게이트 밖에서 직접 쓴다")
        }
        XCTAssertEqual(codec.components(separatedBy: "OxygenExposureCloudSync.write(self, to: record)").count - 1, 1,
                       "인코더가 게이트를 거치지 않는다")
        XCTAssertEqual(codec.components(separatedBy: "OxygenExposureCloudSync.read(from: record, into: &log)").count - 1, 1,
                       "디코더가 게이트의 출처 판정을 거치지 않는다")
        // 둘 다 DiveLog 매핑 안(다음 extension 전)에 있다.
        let diveLogEnd = try XCTUnwrap(codec.range(of: "extension DiveLogDeletionMarker {"))
        XCTAssertLessThan(try XCTUnwrap(codec.range(of: "OxygenExposureCloudSync.read(from: record, into: &log)")).lowerBound,
                          diveLogEnd.lowerBound)
        let gate = compact(try source("DiveComputer/OxygenExposureCloudSync.swift"))
        XCTAssertTrue(gate.contains("guard deployed else { return }"), "쓰기가 게이트를 확인하지 않는다")
        XCTAssertTrue(gate.contains("nonisolated static let fieldsDeployed = false") || Sync.fieldsDeployed)
    }

    // MARK: - 출처

    /// 계산값은 저장되지 않는 값이다 — 쓰기 경로가 계산 모델을 부를 길이 없다(주석을 뺀 소스).
    func testTheWritePathReadsOnlyStoredRecordedFields() throws {
        let gate = compact(try source("DiveComputer/OxygenExposureCloudSync.swift"))
        for forbidden in ["LogOxygenExposure", "OxygenToxicity", "resolve(", "routeSamples", "tankConfig"] {
            XCTAssertFalse(gate.contains(forbidden), "OxygenExposureCloudSync가 '\(forbidden)'을 읽는다 — 계산값이 기록값으로 올라갈 수 있다")
        }
        XCTAssertTrue(gate.contains("self.init(cnsPercent: log.cnsPercent, otu: log.otu, modelRangeExceeded: log.o2ModelRangeExceeded)"))

        // 기록이 없는 로그: 폰은 계산값을 보여 주지만(프로파일 있음), 레코드에는 아무 키도 가지 않는다.
        let calculatedOnly = log()
        XCTAssertEqual(LogOxygenExposure.resolve(calculatedOnly)?.source, .calculated, "전제: 계산값이 나오는 로그")
        let rec = record(for: calculatedOnly, deployed: true)
        XCTAssertTrue(rec.allKeys().isEmpty, "기록이 없는 로그가 키를 썼다: \(rec.allKeys())")
        XCTAssertEqual(LogOxygenExposure.resolve(restoredCopy(of: calculatedOnly, from: rec))?.source, .calculated,
                       "계산값 로그가 동기화 뒤에 기록값으로 돌아왔다")
    }

    /// 표지 없는 값은 기록값으로 승격하지 않는다 — 어떤 경로로 들어왔든(다른 쓰기, 수동 편집, 다른 버전).
    func testAValueWithoutTheRecordedLabelNeverComesBackAsRecorded() {
        let base = log()
        let expected = Shown(LogOxygenExposure.resolve(base))
        XCTAssertEqual(expected?.source, .calculated)
        for label: String? in [nil, "calculated", "Recorded", "recorded ", "", "watch"] {
            let r = CKRecord(recordType: CloudKitRecordType.diveLog)
            r[Sync.Field.cnsPercent] = NSNumber(value: 12.0)   // 잔류 없는 계산값처럼 보이는 숫자
            r[Sync.Field.otu] = NSNumber(value: 9.0)
            r[Sync.Field.modelRangeExceeded] = NSNumber(value: Int64(1))
            if let label { r[Sync.Field.source] = label as NSString }
            XCTAssertNil(Sync.recordedValues(in: r), "표지 \(label ?? "nil")를 기록값으로 받았다")
            let copy = restoredCopy(of: base, from: r)
            XCTAssertNil(copy.cnsPercent); XCTAssertNil(copy.otu); XCTAssertNil(copy.o2ModelRangeExceeded)
            XCTAssertEqual(Shown(LogOxygenExposure.resolve(copy)), expected, "표지 \(label ?? "nil"): 표시가 바뀌었다")
        }
        // 표지가 맞으면 받는다(Int·Int64 모두).
        let ok = CKRecord(recordType: CloudKitRecordType.diveLog)
        ok[Sync.Field.cnsPercent] = NSNumber(value: 12.0)
        ok[Sync.Field.modelRangeExceeded] = NSNumber(value: 0)
        ok[Sync.Field.source] = "recorded" as NSString
        XCTAssertEqual(Sync.recordedValues(in: ok)?.cnsPercent, 12)
        XCTAssertEqual(Sync.recordedValues(in: ok)?.modelRangeExceeded, false)
        XCTAssertNil(Sync.recordedValues(in: ok)?.otu)
    }

    /// 핵심 성질: 게이트를 연 뒤 새 기기가 받은 사본의 CNS·OTU 표시(값·출처·모델 범위 초과)는 원래 기기와 같다 — 조합 전부.
    func testTheShownExposureIsIdenticalAfterAnOpenGateRoundTrip() {
        var recordedCount = 0, calculatedCount = 0
        for original in allCombinations() {
            let before = Shown(LogOxygenExposure.resolve(original))
            let rec = record(for: original, deployed: true)
            let after = Shown(LogOxygenExposure.resolve(restoredCopy(of: original, from: rec)))
            XCTAssertEqual(after, before, "cns=\(String(describing: original.cnsPercent)) otu=\(String(describing: original.otu)) "
                           + "flag=\(String(describing: original.o2ModelRangeExceeded)) profile=\(original.routeSamples != nil)")
            if before?.source == .recorded { recordedCount += 1 }
            if before?.source == .calculated { calculatedCount += 1 }
            // 레코드에 값이 있으면 표지도 있다. 표지만 있고 값이 없는 레코드는 없다.
            let keys = Set(rec.allKeys())
            XCTAssertEqual(keys.contains(Sync.Field.source), !keys.subtracting([Sync.Field.source]).isEmpty)
            XCTAssertTrue(keys.isSubset(of: Set(Sync.Field.all)))
        }
        XCTAssertGreaterThan(recordedCount, 10, "기록값 조합이 거의 없다 — 이 검사가 아무것도 안 한다")
        XCTAssertGreaterThan(calculatedCount, 10)
    }

    /// 게이트가 닫혀 있으면 새 기기 사본은 기록값을 잃고 계산값(또는 없음)이 된다 — 절대 기록값처럼 보이지 않는다.
    func testAClosedGateRestoreFallsBackToCalculatedNeverRecorded() {
        for original in allCombinations() {
            let copy = restoredCopy(of: original, from: record(for: original, deployed: false))
            XCTAssertNil(copy.cnsPercent); XCTAssertNil(copy.otu); XCTAssertNil(copy.o2ModelRangeExceeded)
            XCTAssertNotEqual(LogOxygenExposure.resolve(copy)?.source, .recorded)
        }
    }

    /// 조건부 쓰기 — 값을 모르는 기기가 올린 레코드가 다른 기기의 기록값을 지우지 않는다(.changedKeys는 쓴 키만 보낸다).
    func testALogWithoutRecordedValuesWritesNoKeyAndInvalidValuesAreDropped() {
        XCTAssertTrue(record(for: log(profile: false), deployed: true).allKeys().isEmpty, "명시적 nil·표지만 쓰면 서버 값을 지운다")
        XCTAssertTrue(record(for: log(cns: .nan, otu: -1), deployed: true).allKeys().isEmpty, "유효하지 않은 값만 있는 로그")

        let partial = record(for: log(cns: nil, otu: 21.5), deployed: true)   // 잔류를 모르는 다이브(워치 loggableEndCNSPercent == nil)
        XCTAssertEqual(Set(partial.allKeys()), [Sync.Field.otu, Sync.Field.source])
        let nanCNS = record(for: log(cns: .nan, otu: 21.5, flag: false), deployed: true)
        XCTAssertEqual(Set(nanCNS.allKeys()), [Sync.Field.otu, Sync.Field.modelRangeExceeded, Sync.Field.source])
        XCTAssertEqual(nanCNS[Sync.Field.modelRangeExceeded] as? Int64, 0)

        // 키 없는(배포 전 또는 값 모르는 기기의) 레코드는 로컬 기록을 건드리지 않는다.
        var untouched = log(cns: 55, otu: 40, flag: true)
        Sync.read(from: CKRecord(recordType: CloudKitRecordType.diveLog), into: &untouched)
        XCTAssertEqual(untouched.cnsPercent, 55); XCTAssertEqual(untouched.otu, 40); XCTAssertEqual(untouched.o2ModelRangeExceeded, true)
    }

    // MARK: - 되돌려 싣기(SyncLocalOnlyFields · mergeLogs 규칙)

    /// '승자에 값이 없을 때만' — 게이트가 닫혀도(사본에 값 없음) 열려도(사본이 기록값을 싣고 옴) 이 기기의 기록이 남고,
    ///   출처는 '기록값'이다. 표지 없는 값을 실은 레코드는 이 기기 기록을 이기지 못한다.
    func testLocalOnlyCarryKeepsRecordedValuesWithTheGateOnAndOff() {
        let local = log(cns: 64.2, otu: 51.0, flag: true)
        let expected = Shown(LogOxygenExposure.resolve(local))
        XCTAssertEqual(expected?.source, .recorded)

        for deployed in [false, true] {
            var winner = restoredCopy(of: local, from: record(for: local, deployed: deployed))
            winner.note = "다른 기기 편집"
            winner.modifiedDate = t0.addingTimeInterval(3600)
            let merged = SyncLocalOnlyFields.carrying(into: [winner], from: [local])[0]
            XCTAssertEqual(Shown(LogOxygenExposure.resolve(merged)), expected, "deployed=\(deployed)")
            XCTAssertEqual(merged.note, "다른 기기 편집", "승자의 편집은 그대로")

            // 새 기기(이 기기 사본 없음): 열린 게이트면 기록값, 닫힌 게이트면 계산값.
            let fresh = SyncLocalOnlyFields.carrying(into: [winner], from: [])[0]
            XCTAssertEqual(LogOxygenExposure.resolve(fresh)?.source, deployed ? .recorded : .calculated, "deployed=\(deployed)")
        }

        // 이 기기가 게이트 전에 복원한 사본(값 없음)이 '이 기기 로그'이고 승자가 기록값을 싣고 오면 승자가 이긴다.
        let bare = log()
        let fromCloud = restoredCopy(of: local, from: record(for: local, deployed: true))
        let adopted = SyncLocalOnlyFields.carrying(into: [fromCloud], from: [bare])[0]
        XCTAssertEqual(Shown(LogOxygenExposure.resolve(adopted)), expected)

        // 표지 없는 숫자를 실은 레코드: 버려지므로 이 기기 기록이 채워진다(숫자 12가 이기지 않는다).
        let unlabeled = CKRecord(recordType: CloudKitRecordType.diveLog)
        unlabeled[Sync.Field.cnsPercent] = NSNumber(value: 12.0)
        unlabeled[Sync.Field.otu] = NSNumber(value: 9.0)
        let carried = SyncLocalOnlyFields.carrying(into: [restoredCopy(of: local, from: unlabeled)], from: [local])[0]
        XCTAssertEqual(Shown(LogOxygenExposure.resolve(carried)), expected)
    }

    /// 규칙 자체는 게이트와 무관한 코드다 — 게이트 값을 읽지 않는다(열어도 닫아도 같은 코드가 돈다).
    func testTheCarryRulesDoNotBranchOnTheGate() throws {
        for path in ["DiveComputer/SyncLocalOnlyFields.swift", "DiveComputer/CloudKitManager.swift"] {
            XCTAssertFalse(compact(try source(path)).contains("OxygenExposureCloudSync"), "\(path)가 게이트에 따라 되돌려 싣기를 바꾼다")
        }
        let carry = compact(try source("DiveComputer/SyncLocalOnlyFields.swift"))
        XCTAssertTrue(carry.contains("if w.cnsPercent == nil { w.cnsPercent = kept.cnsPercent } if w.otu == nil { w.otu = kept.otu } if w.o2ModelRangeExceeded == nil { w.o2ModelRangeExceeded = kept.o2ModelRangeExceeded }"))
    }
}
