//
//  DiveTimeZoneDataModelTests.swift
//  DiveComputerTests
//
//  2.2 (lane timezone, 오너 결정 §8) — 아이폰 DiveLog·가져온 다이브의 시간대 필드와 그 병합·CloudKit 게이트.
//
//  고정하는 것:
//   · 구 JSON(2.1.x 로그 파일·iCloud 복원본·구 워치 페이로드)은 시간대 없이 그대로 읽힌다. 모르는 출처 원시값은 nil이고
//     배열 디코드 전체를 깨뜨리지 않는다(한 건이 던지면 로그북 전체가 부분 복원 경로로 떨어진다).
//   · 워치 요약 스텁(diveSummary) 딕셔너리의 시간대 키를 읽는다.
//   · 병합(워치 재전송 · iCloud)은 더 믿을 만한 기록을 남기고, 모르는 값이 기존 기록을 지우지 않는다.
//   · CloudKit: 게이트(fieldsDeployed)가 닫혀 있으면 레코드에 시간대 키가 **하나도** 생기지 않는다. 게이트를 열려면
//     CloudKitSchemaParityTests의 배포 목록에 세 이름이 먼저 있어야 한다(열린 채 목록에 없으면 이 테스트가 실패한다).
//     2.2 cloudon: 오너가 2026-09-28 배포를 마쳐 게이트가 열렸다 — 실제 인코더가 기록을 쓰는 것도 고정한다.
//

import XCTest
import CloudKit
@testable import DiveComputer

final class DiveTimeZoneDataModelTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_900_000_000)
    private let bali = DiveTimeZoneStamp(identifier: "Asia/Makassar", utcOffsetSeconds: 28800, source: .recordedAtDive)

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

    private func log(_ stamp: DiveTimeZoneStamp = .unknown) -> DiveLog {
        var l = DiveLog(date: t0, maxDepth: 18, avgDepth: 11, duration: 2400, avgSAC: 15,
                        startBar: 200, endBar: 60, tankConfig: TankConfig())
        l.timeZoneStamp = stamp
        return l
    }

    // MARK: - Codable

    /// 2.1.x가 저장한 로그 파일 한 건(시간대 키 없음).
    private static let legacyLogJSON = """
    {"id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","date":780000000,"maxDepth":18.5,"avgDepth":11.2,"duration":2400,
     "avgSAC":15.1,"startBar":200,"endBar":60,
     "tankConfig":{"oxygenPercent":21,"volumeLiters":12,"startBar":200},
     "totalDives":4,"note":"","buddy":""}
    """

    func testLegacyLogFileDecodesWithoutAZone() throws {
        let decoded = try JSONDecoder().decode(DiveLog.self, from: Data(Self.legacyLogJSON.utf8))
        XCTAssertNil(decoded.timeZoneIdentifier)
        XCTAssertNil(decoded.utcOffsetSeconds)
        XCTAssertNil(decoded.timeZoneSource)
        XCTAssertFalse(decoded.timeZoneStamp.isKnown)
        XCTAssertEqual(decoded.date, Date(timeIntervalSinceReferenceDate: 780000000), "절대 시각은 그대로")
    }

    func testZoneRoundTripsAndAFutureSourceDoesNotBreakTheArray() throws {
        let data = try JSONEncoder().encode([log(bali)])
        let back = try JSONDecoder().decode([DiveLog].self, from: data)
        XCTAssertEqual(back.first?.timeZoneStamp, bali)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"timeZoneIdentifier\":\"Asia\\/Makassar\"") || json.contains("\"timeZoneIdentifier\":\"Asia/Makassar\""))
        XCTAssertTrue(json.contains("\"utcOffsetSeconds\":28800"))
        XCTAssertTrue(json.contains("\"timeZoneSource\":\"recordedAtDive\""), "워치 페이로드와 같은 키·원시값이어야 한다")

        let future = json.replacingOccurrences(of: "\"recordedAtDive\"", with: "\"fromSomeFutureBuild\"")
        let two = "[" + String(future.dropFirst().dropLast()) + "," + Self.legacyLogJSON + "]"
        let decoded = try JSONDecoder().decode([DiveLog].self, from: Data(two.utf8))
        XCTAssertEqual(decoded.count, 2, "모르는 출처 한 건이 배열 디코드 전체를 깨뜨렸다")
        XCTAssertNil(decoded[0].timeZoneSource)
        XCTAssertEqual(decoded[0].utcOffsetSeconds, 28800)
    }

    func testWatchSummaryStubReadsTheZoneKeys() {
        let message: [String: Any] = ["type": "diveSummary", "timeZoneIdentifier": "Asia/Makassar",
                                      "utcOffsetSeconds": 28800, "timeZoneSource": "recordedAtDive"]
        XCTAssertEqual(DiveLog.summaryTimeZone(message), bali)
        XCTAssertEqual(DiveLog.summaryTimeZone(["type": "diveSummary"]), .unknown, "구 워치 빌드의 요약에는 키가 없다")

        let wcm = compact(try! source("DiveComputer/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("summaryLog.timeZoneStamp = DiveLog.summaryTimeZone(message)"),
                      "요약 스텁 생성이 시간대를 읽지 않는다")
    }

    func testImportedDiveKeepsOnlyARealOffset() throws {
        let legacy = #"[{"id":"1B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","date":780000000,"duration":2400,"maxDepth":18}]"#
        let old = try JSONDecoder().decode([ImportedDiveLog].self, from: Data(legacy.utf8))
        XCTAssertNil(old.first?.utcOffsetSeconds, "이전에 가져온 다이브는 시간대를 모른다(추측하지 않는다)")
        XCTAssertFalse(old.first?.timeZoneStamp.isKnown ?? true)

        let withOffset = legacy.replacingOccurrences(of: "\"maxDepth\":18}", with: "\"maxDepth\":18,\"utcOffsetSeconds\":-10800}")
        let dive = try XCTUnwrap(try JSONDecoder().decode([ImportedDiveLog].self, from: Data(withOffset.utf8)).first)
        XCTAssertEqual(dive.utcOffsetSeconds, -10800)
        XCTAssertEqual(dive.timeZoneStamp, DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: -10800, source: .importedFromFile))
        XCTAssertEqual(try JSONDecoder().decode([ImportedDiveLog].self, from: JSONEncoder().encode([dive])), [dive])

        let absurd = legacy.replacingOccurrences(of: "\"maxDepth\":18}", with: "\"maxDepth\":18,\"utcOffsetSeconds\":99999}")
        XCTAssertNil(try JSONDecoder().decode([ImportedDiveLog].self, from: Data(absurd.utf8)).first?.utcOffsetSeconds,
                     "±18 h 밖 오프셋은 모름으로")
    }

    // MARK: - 병합

    func testMergesKeepTheMoreTrustedZone() throws {
        let inferred = DiveTimeZoneStamp(identifier: "Asia/Seoul", utcOffsetSeconds: 32400, source: .inferredAtMigration)
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: inferred, incoming: bali), bali)
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: bali, incoming: inferred), bali)
        XCTAssertEqual(DiveTimeZoneStamp.preferred(existing: bali, incoming: .unknown), bali)

        // 두 병합 경로가 같은 규칙을 쓴다 — 워치 재전송(addDiveLog)·iCloud(mergeLogs). 둘 다 비공개라 소스로 고정한다.
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(vm.contains("merged.timeZoneStamp = .preferred(existing: merged.timeZoneStamp, incoming: log.timeZoneStamp)"),
                      "워치 재전송 병합이 시간대를 덮거나 버린다")
        let ck = compact(try source("DiveComputer/CloudKitManager.swift"))
        XCTAssertTrue(ck.contains("logMap[cloudLog.id]?.timeZoneStamp = .preferred(existing: existing.timeZoneStamp, incoming: cloudLog.timeZoneStamp)"),
                      "iCloud 병합에서 이긴 사본이 이 기기의 시간대 기록을 지운다(필드가 아직 CloudKit에 없다)")
    }

    // MARK: - CloudKit 게이트

    /// 2.2 cloudon — 의도적 갱신(오너 추가 결정 3, 2026-09-28 Production 배포 완료): 종전 `testClosedGateWritesNoZoneKey…`는
    ///   정적 게이트가 닫혀 있고 실제 인코더가 시간대 키를 하나도 쓰지 않는다고 고정했다. 게이트가 열렸으므로 실제 인코더가 기록을
    ///   쓰는 것을 고정하고, 닫힌 경로(`deployed: false`)가 아무 키도 만들지 않는다는 성질은 그대로 남긴다.
    func testOpenGateWritesTheZoneAndTheClosedPathStillWritesNothing() throws {
        XCTAssertTrue(DiveTimeZoneCloudSync.fieldsDeployed, "오너가 2026-09-28 Production에 배포했다 — 게이트가 열려 있어야 한다")
        let rec = log(bali).toCKRecord()
        XCTAssertEqual(rec[DiveTimeZoneCloudSync.Field.identifier] as? String, "Asia/Makassar", "실제 인코더가 시간대를 싣는다")
        XCTAssertEqual(rec[DiveTimeZoneCloudSync.Field.utcOffsetSeconds] as? Int, 28800)
        XCTAssertEqual(rec[DiveTimeZoneCloudSync.Field.source] as? String, "recordedAtDive")
        let closed = CKRecord(recordType: CloudKitRecordType.diveLog)
        DiveTimeZoneCloudSync.write(log(bali), to: closed, deployed: false)
        XCTAssertTrue(closed.allKeys().isEmpty, "닫힌 경로는 여전히 아무 키도 만들지 않는다(되돌리는 한 줄이 안전하다)")

        // 매핑 자체는 준비돼 있다 — 연 게이트로 쓰고 읽으면 같은 값이 돌아온다.
        let open = CKRecord(recordType: CloudKitRecordType.diveLog)
        DiveTimeZoneCloudSync.write(log(bali), to: open, deployed: true)
        XCTAssertEqual(open[DiveTimeZoneCloudSync.Field.identifier] as? String, "Asia/Makassar")
        XCTAssertEqual(open[DiveTimeZoneCloudSync.Field.utcOffsetSeconds] as? Int, 28800)
        XCTAssertEqual(open[DiveTimeZoneCloudSync.Field.source] as? String, "recordedAtDive")
        var back = log()
        DiveTimeZoneCloudSync.read(from: open, into: &back)
        XCTAssertEqual(back.timeZoneStamp, bali)

        var untouched = log(bali)
        DiveTimeZoneCloudSync.read(from: CKRecord(recordType: CloudKitRecordType.diveLog), into: &untouched)
        XCTAssertEqual(untouched.timeZoneStamp, bali, "키 없는(배포 전) 레코드가 로컬 기록을 지웠다")

        XCTAssertEqual(DiveTimeZoneCloudSync.pendingDeployment.map(\.field), DiveTimeZoneCloudSync.Field.all)
        XCTAssertEqual(DiveTimeZoneCloudSync.pendingDeployment.map(\.type), ["String", "Int(64)", "String"])
        XCTAssertTrue(DiveTimeZoneCloudSync.pendingDeployment.allSatisfy { $0.recordType == "DiveLog" })
    }

    /// 게이트를 여는 순서를 강제한다: 배포 → CloudKitSchemaParityTests 목록 갱신 → 게이트.
    ///   그리고 Models+CloudKit.swift가 시간대 필드를 리터럴 키로 우회해 쓰지 않는다(게이트 밖 쓰기 금지).
    func testGateCannotOpenWithoutTheParityListAndNoLiteralBypassExists() throws {
        let parity = try source("DiveComputerTests/CloudKitSchemaParityTests.swift")
        let start = try XCTUnwrap(parity.range(of: "diveLogFields: Set<String> = ["))
        let end = try XCTUnwrap(parity.range(of: "]", range: start.upperBound..<parity.endIndex))
        let deployedList = String(parity[start.upperBound..<end.lowerBound])
        for field in DiveTimeZoneCloudSync.Field.all {
            let listed = deployedList.contains("\"\(field)\"")
            if DiveTimeZoneCloudSync.fieldsDeployed {
                XCTAssertTrue(listed, "게이트가 열렸는데 \(field)가 배포 목록에 없다 — CloudKit Console에서 먼저 배포하라")
            } else {
                XCTAssertFalse(listed, "\(field)가 배포 목록에 있는데 게이트가 닫혀 있다 — 둘 중 하나가 틀렸다")
            }
        }

        let codec = compact(try source("DiveComputer/Models+CloudKit.swift"))
        for field in DiveTimeZoneCloudSync.Field.all {
            XCTAssertFalse(codec.contains("\"\(field)\""), "Models+CloudKit.swift가 \(field)를 게이트 밖에서 직접 쓴다")
        }
        XCTAssertTrue(codec.contains("DiveTimeZoneCloudSync.write(self, to: record)"), "인코더가 게이트를 거치지 않는다")
        XCTAssertTrue(codec.contains("DiveTimeZoneCloudSync.read(from: record, into: &log)"))
        let gate = compact(try source("DiveComputer/DiveTimeZoneCloudSync.swift"))
        XCTAssertTrue(gate.contains("guard deployed else { return }"), "쓰기가 게이트를 확인하지 않는다")
    }
}
