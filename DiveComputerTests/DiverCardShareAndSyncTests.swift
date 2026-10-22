//
//  DiverCardShareAndSyncTests.swift
//  DiveComputerTests
//
//  2.2 wave1 (오너 결정 2026-09-27 §10 + 같은 메시지의 추가 지시) — 다이버 카드의 공유 이미지와 사진 동기화.
//
//  고정하는 계약:
//   C1  공유 이미지의 자격증 번호는 **기본 꺼짐**, 켜면 들어가고 마지막 선택을 기억한다(이 기기 UserDefaults, 계정 삭제 목록).
//       번호 스위치는 카드 면의 번호 칸만 뺀다 — 카드 사진을 넣고 번호를 넣지 않으면, 사진에 인쇄된 번호가 보일 수 있다고
//       공유 시트가 알린다(리뷰 2026-09-27).
//   C2  카드 사진의 iCloud 자산 동기화는 새 레코드 타입이 필요하다 — 배포 전에는 게이트가 false였고(2.2 cloudon — 2026-09-28
//       배포로 열림), 게이트가 꺼져 있으면
//       레코드를 만들지도 보내지도 읽지도 지우지도 않는다. 게이트를 켜려면 CloudKitSchemaParityTests에 배포 목록
//       (`static let diverCardPhotoFields: Set<String> = [...]`, 주석이 아닌 선언)이 함께 들어가야 하고, 그 목록은
//       DiverCardCloudSync.schema의 필드와 정확히 같아야 한다. 주석 속 언급은 어느 쪽으로도 세지 않는다(리뷰 2026-09-27).
//

import XCTest
import CloudKit
@testable import DiveComputer

final class DiverCardShareAndSyncTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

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

    // MARK: - C1 cert number in the share image

    func testC1_certNumberIsOffByDefaultAndTheChoiceIsRemembered() throws {
        let name = "DiverCardShareAndSyncTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }

        XCTAssertFalse(DiverCardSharePreferences.includeCertNumberDefault, "개인정보 기본 최소 노출 — 기본은 꺼짐")
        XCTAssertFalse(DiverCardSharePreferences.includeCertNumber(defaults: defaults), "처음 여는 사람은 번호가 빠진 이미지를 본다")
        DiverCardSharePreferences.setIncludeCertNumber(true, defaults: defaults)
        XCTAssertTrue(DiverCardSharePreferences.includeCertNumber(defaults: defaults), "마지막 선택을 기억한다")
        DiverCardSharePreferences.setIncludeCertNumber(false, defaults: defaults)
        XCTAssertFalse(DiverCardSharePreferences.includeCertNumber(defaults: defaults))
        XCTAssertEqual(DiverCardSharePreferences.includeCertNumberKey, "diverCard.share.includeCertNumber.v1")
        XCTAssertEqual(DiverCardSharePreferences.allKeys, [DiverCardSharePreferences.includeCertNumberKey])
    }

    func testC1_sharedNumberAppearsOnlyWhenIncluded() {
        XCTAssertNil(DiverCardSharePreferences.sharedCertNumber("OW-12345", include: false))
        XCTAssertEqual(DiverCardSharePreferences.sharedCertNumber("  OW-12345 ", include: true), "OW-12345")
        XCTAssertNil(DiverCardSharePreferences.sharedCertNumber("   ", include: true), "번호가 없으면 켜져 있어도 칸이 없다")
    }

    func testC1_cardPhotosCanRevealTheNumberSoTheSheetSaysSo() throws {
        for includePhotos in [false, true] {
            for hasCardPhotos in [false, true] {
                for includesNumber in [false, true] {
                    XCTAssertEqual(DiverCardSharePreferences.cardPhotosMayShowCertNumber(
                        includePhotos: includePhotos, hasCardPhotos: hasCardPhotos, includesCertNumber: includesNumber),
                                   includePhotos && hasCardPhotos && !includesNumber,
                                   "사진 \(includePhotos) · 카드 사진 \(hasCardPhotos) · 번호 \(includesNumber)")
                }
            }
        }
        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        let sheet = try slice(view, from: "struct DiverCardShareSheet: View {", to: "private func render()")
        XCTAssertTrue(sheet.contains("if DiverCardSharePreferences.cardPhotosMayShowCertNumber( includePhotos: includePhotos, hasCardPhotos: !photos.isEmpty, includesCertNumber: includeCertNumber && hasCertNumber) { Text(\"diver_card.share_photos_show_cert_number\".localized) }"),
                      "카드 사진(프로필 사진이 아니다)과 실제로 이미지에 들어가는 번호 상태로 판단한다")
    }

    // MARK: - C2 gated CloudKit asset sync

    /// 2.2 cloudon — 의도적 갱신(오너 추가 결정 3, 2026-09-28 Production 배포 완료): 종전 `testC2_recordTypeIsGatedOffUntilDeployed`는
    ///   정적 게이트가 꺼져 있고 기본 인자의 makeRecord가 nil이라고 고정했다. 배포로 그 전제가 바뀌었으므로 기본 인자가 레코드를
    ///   만드는 것을 고정하고, 닫힌 경로(`deployed: false`)가 레코드를 만들지 않는다는 성질과 스키마 모양 검사는 그대로 남긴다.
    func testC2_recordTypeIsDeployedAndTheClosedPathStillMakesNothing() throws {
        XCTAssertTrue(DiverCardCloudSync.recordTypeDeployed, "오너가 2026-09-28 Production에 배포했다 — 게이트가 열려 있어야 한다")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8]).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        XCTAssertNotNil(DiverCardCloudSync.makeRecord(side: .front, fileURL: url, updatedAt: Date()),
                        "게이트가 열려 있으면 기본 인자로 레코드를 만든다")
        XCTAssertNil(DiverCardCloudSync.makeRecord(side: .front, fileURL: url, updatedAt: Date(), deployed: false),
                     "닫힌 경로는 여전히 레코드를 만들지 않는다(되돌리는 한 줄이 안전하다)")

        // 배포 뒤의 모양 — 오너가 배포할 스키마와 정확히 같은 키만 쓴다(소유자 필드는 stamp가 로그인 상태에서 더한다).
        let record = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: .back, fileURL: url, updatedAt: Date(), deployed: true))
        XCTAssertEqual(record.recordType, "DiverCardPhoto")
        XCTAssertEqual(record.recordID.recordName, "diverCardPhoto.back")
        let schemaFields = Set(DiverCardCloudSync.schema.map(\.field))
        XCTAssertTrue(Set(record.allKeys()).isSubset(of: schemaFields), "스키마 밖의 키: \(Set(record.allKeys()).subtracting(schemaFields))")
        XCTAssertEqual(Set(record.allKeys()).subtracting([AccountDataOwnership.cloudOwnerField]), ["photo", "side", "updatedAt"])
        XCTAssertEqual(DiverCardCloudSync.schema.map(\.field), ["photo", "side", "updatedAt", "dataOwnerToken"])
        XCTAssertEqual(DiverCardCloudSync.schema.map(\.type), ["Asset", "String", "Date/Time", "String"])
    }

    /// 게이트를 켤 때 CloudKitSchemaParityTests에 넣을 배포 목록의 선언 — 단어 'DiverCardPhoto'가 아니라 이 선언을 찾는다.
    static let parityListDeclaration = "static let diverCardPhotoFields: Set<String> = ["

    /// (게이트, 동등성 파일 원문, 스키마 필드) → 문제 목록. **주석을 뺀 소스**만 본다 — 주석 속 언급이 게이트를 켠 빌드를
    /// 통과시키거나(목록 없이), 게이트가 꺼진 빌드를 실패시키지 않게. 목록이 있으면 필드가 스키마와 정확히 같아야 한다 —
    /// 동등성 스위트의 `record["…"]` 스캔은 DiverCardCloudSync의 `record[Field.…]` 상수를 보지 못하므로, 필드 단위 대조는 여기서 한다
    /// (레코드 키 ⊆ schema는 testC2_recordTypeIsGatedOffUntilDeployed가 고정).
    private func gateParityProblems(gateOn: Bool, paritySource: String, schemaFields: Set<String>) -> [String] {
        let src = compact(paritySource)
        guard let declaration = src.range(of: Self.parityListDeclaration) else {
            return gateOn ? ["게이트를 켰는데 CloudKitSchemaParityTests에 `\(Self.parityListDeclaration)…]` 배포 목록이 없다"] : []
        }
        guard gateOn else {
            return ["게이트가 꺼져 있는데 CloudKitSchemaParityTests에 DiverCardPhoto 배포 목록이 있다 — 배포했다면 게이트도 켤 것"]
        }
        guard let close = src.range(of: "]", range: declaration.upperBound..<src.endIndex) else { return ["배포 목록의 끝(])이 없다"] }
        let listed = Set(src[declaration.upperBound..<close.lowerBound].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty })
        return listed == schemaFields ? [] : ["배포 목록 \(listed.sorted())이 DiverCardCloudSync.schema \(schemaFields.sorted())와 다르다"]
    }

    /// 게이트를 켜는 사람이 스키마 동등성 테스트를 함께 고치도록 — 둘이 어긋나면 실패한다.
    func testC2_gateAndSchemaParityListMoveTogether() throws {
        let schema = Set(DiverCardCloudSync.schema.map(\.field))
        let parity = try source("DiveComputerTests/CloudKitSchemaParityTests.swift")
        XCTAssertEqual(gateParityProblems(gateOn: DiverCardCloudSync.recordTypeDeployed, paritySource: parity, schemaFields: schema), [])

        // 판정 자체 — 게이트가 켜진 경로는 오늘 실행되지 않으므로 합성 소스로 돌린다.
        let exact = "    " + Self.parityListDeclaration + "\n        \"photo\", \"side\", \"updatedAt\", \"dataOwnerToken\",\n    ]\n"
        let commented = exact.split(separator: "\n").map { "// " + $0 }.joined(separator: "\n")
        XCTAssertEqual(gateParityProblems(gateOn: true, paritySource: exact, schemaFields: schema), [], "배포 목록과 스키마가 같다")
        XCTAssertEqual(gateParityProblems(gateOn: true, paritySource: "// TODO: DiverCardPhoto\n" + commented, schemaFields: schema).count, 1,
                       "주석 속 목록·언급은 배포 목록이 아니다 — 게이트를 켠 빌드는 실패해야 한다")
        let short = exact.replacingOccurrences(of: ", \"dataOwnerToken\"", with: "")
        XCTAssertEqual(gateParityProblems(gateOn: true, paritySource: short, schemaFields: schema).count, 1,
                       "필드 하나가 빠진 배포 목록(소유자 필드 — 실제로 빠질 뻔했던 것)")
        XCTAssertEqual(gateParityProblems(gateOn: false, paritySource: "// DiverCardPhoto: 배포 전, 게이트 뒤\n", schemaFields: schema), [],
                       "게이트가 꺼져 있을 때 주석으로 적어 둔 것은 실패가 아니다")
        XCTAssertEqual(gateParityProblems(gateOn: false, paritySource: exact, schemaFields: schema).count, 1,
                       "목록을 넣었으면 게이트도 켜야 한다")
    }

    func testC2_everyCloudPathChecksTheGateFirst() throws {
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        // 2.2 cloudon 리뷰(의도한 기대값 갱신): 저장·삭제·복원 세 경로가 한 차례(syncDiverCardPhotoThrowing)로 합쳐졌다 — 저장·삭제는
        //   enqueueDiverCardPhotoSync가 그 차례를 줄에 넣고, 화면 진입은 reconcileDiverCardPhotosOnScreenOpen이 넣는다. 게이트는 CloudKit에
        //   닿는 두 입구(한 차례, 화면 진입)와 계정 삭제의 첫 줄에 있다.
        let block = try slice(manager, from: "extension CloudKitManager { @discardableResult func enqueueDiverCardPhotoSync(", to: "#endif")
        for (fn, guardLine) in [
            ("func syncDiverCardPhotoThrowing(", "guard DiverCardCloudSync.recordTypeDeployed, backupEnabled else { return false }"),
            ("func reconcileDiverCardPhotosOnScreenOpen(", "guard DiverCardCloudSync.recordTypeDeployed, backupEnabled else { return false }"),
            ("func deleteAllDiverCardPhotoRecordsThrowing(", "guard DiverCardCloudSync.recordTypeDeployed else { return }"),
        ] {
            let start = try XCTUnwrap(block.range(of: fn), "\(fn) 없음")
            let body = String(block[start.upperBound...].prefix(260))
            XCTAssertTrue(body.contains(guardLine), "\(fn)의 첫 줄이 게이트가 아니다")
        }
        // 한 차례 밖에서 CloudKit에 닿는 카드 사진 함수는 계정 삭제뿐이다 — 나머지 네 입출력은 한 차례가 넘기는 Environment로만 쓰인다.
        let enqueue = try slice(block, from: "func enqueueDiverCardPhotoSync(", to: "func syncDiverCardPhotoThrowing(")
        XCTAssertTrue(enqueue.contains("self.syncDiverCardPhotoThrowing(side, trigger: .localChanged)"))
        XCTAssertTrue(block.contains("DiverCardPhotoStore.saveIfMissing($0, side: side)"), "복원은 로컬 사진을 덮어쓰지 않는다")
        let deletion = try slice(manager, from: "func deleteAllUserRecordsThrowing()", to: "dlog(\"☁️ CloudKit 모든 사용자 데이터 삭제 완료\")")
        XCTAssertTrue(deletion.contains("try await deleteAllDiverCardPhotoRecordsThrowing()"),
                      "게이트를 켠 뒤 계정 삭제가 카드 사진 자산을 남기지 않게 — 실패는 throw로 알린다")
        // C3(스탬프 개수 = 5)는 Models+CloudKit.swift만 센다 — 새 인코더는 거기에 두지 않는다.
        let models = try source("DiveComputer/Models+CloudKit.swift")
        XCTAssertFalse(models.contains("DiverCardPhoto"))
    }
}
