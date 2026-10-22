//
//  DiverCardPhotoFixedRecordIDContractTests.swift
//  DiveComputerTests
//
//  2.2 cloudon (오너 추가 결정 3, 2026-09-28) — `DiverCardPhoto` 레코드 타입은 Production에 **recordName Queryable 인덱스 없이**
//  배포됐다(UserProfile과 같은 방식). 카드 사진은 고정 이름 두 개(`diverCardPhoto.front` / `.back`)로만 저장·읽기·삭제하기 때문에
//  인덱스가 필요 없다는 설계다. 그런데 이 타입을 CKQuery로 조회하는 순간(예: 계정 삭제의 '타입별 전체 조회 후 삭제' 목록에 넣기,
//  '내 카드 사진 전부' 조회) Production에서만 실패한다 — Development는 인덱스를 자동으로 만들어 주므로 시뮬레이터·디버그 빌드에서는
//  아무 증상이 없고(CLAUDE.md — 43b4d3e와 같은 계열), 계정 삭제 경로라면 '.cloudDeleteFailed'로 계정 삭제 전체가 막힌다.
//  이 파일은 그 설계를 고정한다.
//
//   F1  레코드 ID는 기본 영역의 고정 이름 두 개뿐이고, 올리는 레코드도 그 ID를 쓴다(런타임).
//   F2  카드 사진 타입 이름은 어떤 쿼리에도 닿을 수 없다 — 리터럴은 선언 한 곳, 한정 참조(`DiverCardCloudSync.recordType`)는
//       비교(==, !=)의 피연산자로만 쓰이고(인자·배열·대입으로 넘기는 통로가 없다), 매핑 파일 안의 맨 이름 참조는 레코드를 만들고
//       확인하는 두 곳뿐이며, 쿼리 기반 계정 삭제 목록에도 없다(런타임).
//   F3  CloudKit에 닿는 카드 사진 경로(한 차례의 소유자 확인·올리기·지우기·받기, 계정 삭제)는 전부 비공개 DB에 고정 ID로만 간다 —
//       쿼리 API가 하나도 없다.
//   F4  앱의 모든 CKQuery가 대상으로 삼는 레코드 타입의 목록(Queryable로 배포된 타입만). 새 쿼리 경로를 더하면 여기서 멈추고,
//       그 타입의 recordName이 Production에서 Queryable인지 먼저 확인하게 한다.
//   F5  앱은 비공개 데이터베이스 하나만 쓴다(공개·공유 DB 없음, 컨테이너 하나).
//
//  소스 검사는 주석을 뺀 소스로 한다(주석 줄과 줄 끝 주석 — 문자열 안의 `//`는 남긴다).
//

import XCTest
import CloudKit
@testable import DiveComputer

@MainActor
final class DiverCardPhotoFixedRecordIDContractTests: XCTestCase {

    /// 앱 코드가 있는 폴더(세 앱 타깃). 테스트 폴더는 넣지 않는다.
    private static let sourceFolders = ["DiveComputer", "watch Watch App", "NoFlyWidget"]

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    /// 한 줄에서 코드 부분만 — 문자열 밖의 `//`부터 줄 끝까지를 버린다.
    private static func codePart(of line: String) -> String {
        let chars = Array(line)
        var inString = false
        var escaped = false
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else {
                if c == "\"" { inString = true }
                if c == "/", i + 1 < chars.count, chars[i + 1] == "/" { break }
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// 주석(주석 줄, 줄 끝 주석)을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map(Self.codePart(of:))
            .joined(separator: " ")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 앱 타깃의 모든 Swift 파일(저장소 기준 경로 → 주석을 뺀 소스).
    private func appSources() throws -> [(path: String, code: String)] {
        let root = repoRoot()
        var out: [(String, String)] = []
        for folder in Self.sourceFolders {
            let base = root.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else {
                XCTFail("폴더 없음: \(folder)"); continue
            }
            for case let url as URL in walker where url.pathExtension == "swift" {
                let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
                out.append((rel, compact(try String(contentsOf: url, encoding: .utf8))))
            }
        }
        XCTAssertGreaterThan(out.count, 100, "앱 소스를 거의 찾지 못했다 — 경로가 바뀌었다")
        return out.sorted { $0.0 < $1.0 }
    }

    private func matches(_ pattern: String, in s: String) throws -> [String] {
        let re = try NSRegularExpression(pattern: pattern)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            let r = m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range
            return String(s[Range(r, in: s)!])
        }
    }

    private func ranges(_ pattern: String, in s: String) throws -> [Range<String.Index>] {
        let re = try NSRegularExpression(pattern: pattern)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s) }
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private func count(_ needle: String, in s: String) -> Int {
        s.components(separatedBy: needle).count - 1
    }

    /// 쿼리 API — 카드 사진 경로에 하나도 있으면 안 된다.
    private static let queryAPIs = [
        "CKQuery", "NSPredicate", "records(matching", "records(continuingMatchFrom", "fetch(withQuery",
        "perform(", "recordZoneChanges", "CKFetchRecordZoneChangesOperation", "CKFetchRecordsOperation",
        "deleteAllRecordsThrowing(of", "fetchAuxiliaryRecordsThrowing", "gatedAuxiliaryRecordTypes",
    ]

    // MARK: - F1 fixed record IDs (runtime)

    func testF1_recordIDsAreTheTwoFixedNamesInTheDefaultZoneAndEveryRecordUsesThem() throws {
        XCTAssertEqual(DiverCardCloudSync.recordType, "DiverCardPhoto")
        XCTAssertEqual(DiverCardPhotoSide.allCases, [.front, .back], "면이 늘면 고정 이름도 늘고 계정 삭제의 목록도 따라가야 한다")

        let names = DiverCardPhotoSide.allCases.map { DiverCardCloudSync.recordID(for: $0).recordName }
        XCTAssertEqual(names, ["diverCardPhoto.front", "diverCardPhoto.back"],
                       "이름이 바뀌면 이미 올라간 사진을 다시 찾지 못한다 — 찾으려면 쿼리가 필요해진다(인덱스 없음)")
        for side in DiverCardPhotoSide.allCases {
            let id = DiverCardCloudSync.recordID(for: side)
            XCTAssertEqual(id, DiverCardCloudSync.recordID(for: side), "호출마다 같은 ID여야 고정 이름이다")
            XCTAssertEqual(id.zoneID, CKRecordZone.default().zoneID, "카드 사진은 비공개 DB의 기본 영역에 있다")
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixedid-card-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        for side in DiverCardPhotoSide.allCases {
            let record = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: side, fileURL: url, updatedAt: Date(), deployed: true))
            XCTAssertEqual(record.recordID, DiverCardCloudSync.recordID(for: side),
                           "올리는 레코드가 고정 ID를 쓰지 않으면 저장할 때마다 새 레코드가 생기고, 지우거나 찾으려면 쿼리가 필요하다")
            XCTAssertEqual(record.recordType, DiverCardCloudSync.recordType)
        }
    }

    // MARK: - F2 the type name cannot reach a query

    func testF2_theCardPhotoTypeNameCannotReachAnyQuery() throws {
        let sources = try appSources()
        let mappingPath = "DiveComputer/DiverCardCloudSync.swift"
        let mapping = try XCTUnwrap(sources.first { $0.path == mappingPath }?.code, "매핑 파일 없음")

        // (a) 리터럴은 선언 한 곳뿐이다.
        let literalSites = sources.filter { $0.code.contains("\"DiverCardPhoto\"") }
        XCTAssertEqual(literalSites.map(\.path), [mappingPath], "\"DiverCardPhoto\" 리터럴이 매핑 파일 밖에 있다")
        XCTAssertEqual(count("\"DiverCardPhoto\"", in: mapping), 1)
        XCTAssertTrue(mapping.contains("static let recordType = \"DiverCardPhoto\""))

        // (b) 한정 참조(`DiverCardCloudSync.recordType`)는 비교의 피연산자로만 쓸 수 있다 — 인자·배열 원소·대입으로 넘기는 것이 이 이름을
        //     쿼리·목록에 넘기는 유일한 통로다. 2.2 cloudon 리뷰(의도한 좁힘): 첫 판은 한정 참조 자체를 금지해 매핑 파일 밖의 정당한
        //     타입 확인(`record.recordType == DiverCardCloudSync.recordType`)까지 막았다.
        for (path, code) in sources {
            for r in try ranges(#"DiverCardCloudSync\s*\.\s*recordType(?![A-Za-z0-9_])"#, in: code) {
                let before = code[code.startIndex..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let after = code[r.upperBound...].trimmingCharacters(in: .whitespaces)
                let compared = before.hasSuffix("==") || before.hasSuffix("!=") || after.hasPrefix("==") || after.hasPrefix("!=")
                XCTAssertTrue(compared, "\(path)가 DiverCardCloudSync.recordType을 비교가 아닌 곳에 쓴다 — 쿼리·목록으로 흘러갈 수 있다: …\(before.suffix(40))⟨recordType⟩\(after.prefix(40))…")
            }
        }
        // 판정 자체 — 합성 소스로. 비교는 통과하고, 인자·대입·배열은 걸린다.
        func flagged(_ code: String) throws -> Int {
            try ranges(#"DiverCardCloudSync\s*\.\s*recordType(?![A-Za-z0-9_])"#, in: code).filter { r in
                let before = code[code.startIndex..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let after = code[r.upperBound...].trimmingCharacters(in: .whitespaces)
                return !(before.hasSuffix("==") || before.hasSuffix("!=") || after.hasPrefix("==") || after.hasPrefix("!="))
            }.count
        }
        XCTAssertEqual(try flagged("guard record.recordType == DiverCardCloudSync.recordType else { return }"), 0)
        XCTAssertEqual(try flagged("if DiverCardCloudSync.recordType != record.recordType { return }"), 0)
        XCTAssertEqual(try flagged("let query = CKQuery(recordType: DiverCardCloudSync.recordType, predicate: p)"), 1)
        XCTAssertEqual(try flagged("let types = [CloudKitRecordType.diveLog, DiverCardCloudSync.recordType]"), 1)
        XCTAssertEqual(try flagged("let t = DiverCardCloudSync.recordType"), 1)

        // (c) 매핑 파일 안의 맨 이름 참조는 선언·레코드 생성·타입 확인 세 곳뿐이다.
        var rest = mapping
        for allowed in [
            "static let recordType = \"DiverCardPhoto\"",
            "CKRecord(recordType: recordType, recordID: recordID(for: side))",
            "record.recordType == recordType",
        ] {
            XCTAssertEqual(count(allowed, in: rest), 1, "허용된 참조가 없거나 둘 이상이다: \(allowed)")
            rest = rest.replacingOccurrences(of: allowed, with: "")
        }
        let stray = try matches(#"(?<![A-Za-z0-9_])recordType(?![A-Za-z0-9_])"#, in: rest)
        XCTAssertTrue(stray.isEmpty, "매핑 파일에 레코드 타입 이름의 다른 쓰임이 있다(\(stray.count)곳)")
        for api in Self.queryAPIs {
            XCTAssertFalse(mapping.contains(api), "매핑 파일에 쿼리 API가 있다: \(api)")
        }

        // (d) 계정 삭제의 '타입별 전체 조회 후 삭제' 목록(쿼리 기반)에 카드 사진 타입이 없다 — 켠 게이트·끈 게이트 모두.
        XCTAssertFalse(CloudKitRecordType.gatedAuxiliaryRecordTypes.contains(DiverCardCloudSync.recordType))
        for deployed in [true, false] {
            XCTAssertFalse(ImportedDiveCloudSync.accountDeletionRecordTypes(deployed: deployed).contains(DiverCardCloudSync.recordType))
        }
    }

    // MARK: - F3 every CloudKit call is by fixed ID in the private database

    func testF3_everyCardPhotoCloudCallIsByFixedRecordIDInThePrivateDatabase() throws {
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        // 2.2 cloudon 리뷰(의도한 기대값 갱신): 저장·삭제·복원 세 경로가 면별 줄 + 한 차례(DiverCardCloudReconciler)로 바뀌었다.
        //   CloudKit 입출력은 한 차례가 넘기는 Environment의 네 함수(소유자 확인·올리기·지우기·받기)와 계정 삭제에만 있다.
        let card = try slice(manager, from: "extension CloudKitManager { @discardableResult func enqueueDiverCardPhotoSync(", to: "#endif")
        for entry in [
            "func enqueueDiverCardPhotoSync(_ side: DiverCardPhotoSide) -> Task<Bool, Never> {",
            "func syncDiverCardPhotoThrowing(_ side: DiverCardPhotoSide, trigger: DiverCardCloudReconciler.Trigger) async throws -> Bool {",
            "func reconcileDiverCardPhotosOnScreenOpen() async -> Bool {",
            "private func diverCardRemoteOwnerThrowing(_ side: DiverCardPhotoSide) async throws -> DiverCardCloudReconciler.RemoteOwner {",
            "private func uploadDiverCardPhotoThrowing(_ data: Data, side: DiverCardPhotoSide) async throws {",
            "private func deleteDiverCardPhotoRecordThrowing(_ side: DiverCardPhotoSide) async throws {",
            "private func fetchDiverCardPhotoThrowing(_ side: DiverCardPhotoSide) async throws -> Data? {",
            "func deleteAllDiverCardPhotoRecordsThrowing() async throws {",
        ] {
            XCTAssertEqual(count(entry, in: card), 1, "카드 사진 경로를 찾지 못했다(검사 구간이 줄었다): \(entry)")
        }

        // 쿼리 API가 하나도 없다.
        for api in Self.queryAPIs {
            XCTAssertFalse(card.contains(api), "카드 사진 경로에 쿼리 API가 있다: \(api)")
        }

        // CloudKit 호출의 전부 — 모두 비공개 DB, 고정 ID 또는 makeRecord(고정 ID)가 만든 레코드. 메서드는 네 가지뿐이고 넷 다 쓰인다.
        let calls = try matches(#"privateDB\s*\.\s*[A-Za-z]+\([^)]*\)"#, in: card)
        let methods = try calls.map { try XCTUnwrap(matches(#"privateDB\s*\.\s*([A-Za-z]+)\("#, in: $0).first) }
        XCTAssertEqual(Set(methods), ["records", "record", "deleteRecord", "modifyRecords"],
                       "카드 사진이 고정 ID 조회·저장·삭제가 아닌 방법으로 CloudKit에 닿는다: \(calls)")
        for call in calls where !call.contains("modifyRecords") {
            XCTAssertTrue(call.contains("DiverCardCloudSync.recordID(for: side)"), "고정 ID가 아닌 레코드에 닿는다: \(call)")
        }
        XCTAssertEqual(calls.filter { $0.contains("modifyRecords") },
                       ["privateDB.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)"])
        XCTAssertTrue(card.contains("guard let record = DiverCardCloudSync.makeRecord(side: side, fileURL: temp, updatedAt: Date()) else {"),
                      "저장하는 레코드는 makeRecord(고정 ID)가 만든 것이어야 한다")
        XCTAssertEqual(count("[record]", in: card), 1)
        XCTAssertTrue(card.contains("desiredKeys: [AccountDataOwnership.cloudOwnerField]"), "소유자 확인은 소유자 필드만 받는다(사진 자산을 받지 않는다)")
        XCTAssertTrue(card.contains("for side in DiverCardPhotoSide.allCases {"), "계정 삭제는 면마다 고정 ID로 지운다")
        for other in ["container.", "CKDatabase", "publicCloudDatabase", "sharedCloudDatabase", "CKRecord.ID(recordName:"] {
            XCTAssertFalse(card.contains(other), "카드 사진 경로가 다른 DB·임의 ID에 닿는다: \(other)")
        }

        // CloudKitManager의 나머지에는 카드 사진 경로가 없다 — 계정 삭제가 부르는 한 줄뿐.
        let outside = manager.replacingOccurrences(of: card, with: "")
        XCTAssertEqual(count("DiverCard", in: outside), 1, "카드 사진을 다루는 CloudKit 경로가 검사 구간 밖에 있다")
        XCTAssertTrue(outside.contains("try await deleteAllDiverCardPhotoRecordsThrowing()"))
    }

    // MARK: - F4 every CKQuery targets a Queryable type

    /// CKQuery의 recordType 인자로 허용되는 식. 전부 recordName이 Production에서 Queryable인 타입이다(2026-09-28 기준 —
    /// DiveLog·DiveReport·두 삭제 표지, 그리고 제네릭 헬퍼의 매개변수). 제네릭 헬퍼로 들어가는 값은 아래에서 따로 본다.
    private static let queryableRecordTypeArguments: Set<String> = [
        "CloudKitRecordType.diveLog", "CloudKitRecordType.diveReport",
        "CloudKitRecordType.diveLogDeletion", "CloudKitRecordType.diveReportDeletion",
        "recordType",
    ]

    func testF4_everyCKQueryInTheAppTargetsAQueryableType() throws {
        let sources = try appSources()
        var querySites: [String] = []
        for (path, code) in sources {
            XCTAssertEqual(count("CKQuery(", in: code), try matches(#"CKQuery\(\s*recordType:"#, in: code).count,
                           "\(path): recordType 인자를 읽을 수 없는 CKQuery가 있다")
            for arg in try matches(#"CKQuery\(\s*recordType:\s*([^,)]+)"#, in: code) {
                let expr = arg.trimmingCharacters(in: .whitespaces)
                querySites.append("\(path): \(expr)")
                XCTAssertTrue(Self.queryableRecordTypeArguments.contains(expr), """
                    \(path)의 CKQuery가 목록에 없는 레코드 타입(\(expr))을 조회한다. recordName이 Production에서 Queryable인지
                    CloudKit Console에서 먼저 확인할 것 — UserProfile과 DiverCardPhoto는 Queryable이 아니다.
                    """)
            }
        }
        XCTAssertFalse(querySites.isEmpty, "CKQuery를 하나도 찾지 못했다 — 검사가 아무것도 보지 않는다")

        // 제네릭 헬퍼(매개변수 `recordType`)는 CloudKitManager에만 있고 정확히 두 개다.
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let generic = querySites.filter { $0.hasSuffix(": recordType") }
        XCTAssertEqual(generic, ["DiveComputer/CloudKitManager.swift: recordType", "DiveComputer/CloudKitManager.swift: recordType"])
        XCTAssertEqual(count("CKQuery(recordType: recordType, predicate: NSPredicate(value: true))", in: manager), 2)
        XCTAssertTrue(manager.contains("private func deleteAllRecordsThrowing(of recordType: String) async throws { let query = CKQuery(recordType: recordType,"))
        XCTAssertTrue(manager.contains("func fetchAuxiliaryRecordsThrowing(recordType: String, desiredKeys: [CKRecord.FieldKey]?) async throws -> [CKRecord] { let query = CKQuery(recordType: recordType,"))

        // (1) 계정 삭제 헬퍼는 계정 삭제의 두 루프에서만, 그 목록은 보조 타입(런타임으로 본다)과 핵심 네 타입의 두 상수뿐이다.
        //     2.2 cloudon 리뷰(의도한 기대값 갱신): 한 목록·한 루프가 '보조 타입 루프 → 카드 사진 → 핵심 루프'로 나뉘었다.
        let deleteAll = try slice(manager, from: "func deleteAllUserRecordsThrowing() async throws {", to: "private func deleteAllRecordsThrowing(")
        XCTAssertEqual(count("deleteAllRecordsThrowing(of:", in: manager), 2)
        XCTAssertEqual(count("deleteAllRecordsThrowing(of:", in: deleteAll), 2, "계정 삭제 헬퍼를 계정 삭제 밖에서 부른다")
        XCTAssertTrue(deleteAll.contains("let auxiliaryRecordTypes = CloudKitRecordType.gatedAuxiliaryRecordTypes for recordType in auxiliaryRecordTypes { try await deleteAllRecordsThrowing(of: recordType) }"))
        XCTAssertTrue(deleteAll.contains("let coreRecordTypes = [ CloudKitRecordType.diveLog, CloudKitRecordType.diveReport, CloudKitRecordType.diveLogDeletion, CloudKitRecordType.diveReportDeletion ] for recordType in coreRecordTypes { try await deleteAllRecordsThrowing(of: recordType) }"))
        for list in ["auxiliaryRecordTypes", "coreRecordTypes"] {
            XCTAssertEqual(count(list, in: deleteAll), 2, "계정 삭제의 쿼리 목록(\(list))을 선언·루프 밖에서 쓰거나 바꾼다")
        }
        XCTAssertFalse(deleteAll.contains("var recordTypes"), "계정 삭제의 쿼리 목록이 다시 가변 목록이 됐다")
        XCTAssertEqual(Set(CloudKitRecordType.gatedAuxiliaryRecordTypes), ["ImportedDive", "ImportedDiveDeletion"],
                       "보조 타입은 recordName Queryable로 배포된 가져온 다이브 두 타입뿐이다")

        // (2) 보조 조회 헬퍼는 가져온 다이브 동기화에서만, 그 두 타입으로만 부른다(정의 `func …`는 호출이 아니다).
        for (path, code) in sources {
            let args = try matches(#"(?<!func )fetchAuxiliaryRecordsThrowing\(recordType:\s*([^,)]+)"#, in: code)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if path == "DiveComputer/ImportedDiveCloudSync.swift" {
                XCTAssertEqual(args.sorted(), ["deletionRecordType", "recordType"])
            } else {
                XCTAssertTrue(args.isEmpty, "\(path)가 보조 조회 헬퍼를 부른다 — 대상 타입이 Queryable인지 확인할 것")
            }
        }
        XCTAssertEqual(ImportedDiveCloudSync.recordType, "ImportedDive")
        XCTAssertEqual(ImportedDiveCloudSync.deletionRecordType, "ImportedDiveDeletion")
    }

    // MARK: - F5 private database only

    func testF5_theAppUsesOnlyThePrivateDatabaseOfOneContainer() throws {
        let sources = try appSources()
        for (path, code) in sources {
            XCTAssertFalse(code.contains("publicCloudDatabase"), "\(path)가 공개 DB를 쓴다")
            XCTAssertFalse(code.contains("sharedCloudDatabase"), "\(path)가 공유 DB를 쓴다")
            XCTAssertFalse(code.contains("databaseScope"), "\(path)가 DB 범위를 직접 고른다")
        }
        let containerSites = sources.filter { $0.code.contains("CKContainer") }.map(\.path)
        XCTAssertEqual(containerSites, ["DiveComputer/CloudKitManager.swift"], "CloudKit 컨테이너를 CloudKitManager 밖에서 만든다")
        let dbSites = sources.filter { $0.code.contains("privateCloudDatabase") }.map(\.path)
        XCTAssertEqual(dbSites, ["DiveComputer/CloudKitManager.swift"])

        let manager = try XCTUnwrap(sources.first { $0.path == "DiveComputer/CloudKitManager.swift" }?.code)
        XCTAssertEqual(count("CKContainer(", in: manager), 1)
        XCTAssertTrue(manager.contains("private let container = CKContainer(identifier: \"iCloud.furyus.dev.DiveComputer1\")"))
        XCTAssertEqual(count("privateCloudDatabase", in: manager), 1)
        XCTAssertTrue(manager.contains("private var privateDB: CKDatabase { container.privateCloudDatabase }"))
        XCTAssertEqual(Set(try matches(#"container\.([A-Za-z]+)"#, in: manager)), ["privateCloudDatabase", "accountStatus"],
                       "컨테이너의 다른 DB·기능을 쓴다 — 데이터는 privateDB로만 간다")
    }
}
