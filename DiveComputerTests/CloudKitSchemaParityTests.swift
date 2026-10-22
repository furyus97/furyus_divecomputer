//
//  CloudKitSchemaParityTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09-05) — 코드가 쓰는 CloudKit 키가 프로덕션 스키마에 실제로 배포돼 있는지 고정한다.
//
//  이 테스트가 존재하는 이유는 실제로 터진 결함이다. 2026-09-03 커밋 43b4d3e가
//  AccountDataOwnership.stamp(record)를 다섯 레코드타입 전부에 추가하면서 dataOwnerToken(String)을
//  기록하기 시작했는데, 그 필드는 CloudKit 프로덕션 스키마에 배포되지 않았다.
//
//  CloudKit Development 환경은 첫 write 때 필드를 자동 생성하지만 **Production은 스키마가 잠겨 있어
//  미정의 필드가 든 레코드를 거부한다**. 즉 시뮬레이터·디버그 빌드에서는 아무 증상이 없고,
//  TestFlight/App Store 빌드에서만 CloudKit 업로드가 전량 실패한다 — 사용자에게는 로컬이 멀쩡해 보이는데
//  백업은 한 건도 올라가지 않고, 기기를 바꾸면 다이브 이력 전체가 사라진다.
//  컴파일러도 기존 265+92개 테스트도 이 관계를 잡을 수 없다. 그래서 소스를 텍스트로 읽어 대조한다
//  (SafetyDisclaimerVersionParityTests / SurfacePressureOwnershipTests와 같은 방식).
//
//  ⚠️ 이 테스트가 실패하면 상수를 고치기 전에 **CloudKit Console에서 필드를 먼저 배포**하라.
//     Development에 필드 추가 → Save Changes → Deploy Schema Changes… → 그 다음 아래 목록에 추가.
//     프로덕션 필드는 한 번 배포하면 삭제할 수 없으니 이름·타입을 확정하고 배포할 것.
//

import XCTest
@testable import DiveComputer

final class CloudKitSchemaParityTests: XCTestCase {

    // MARK: - 2026-09-05 기준 프로덕션에 실제 배포된 필드 (CloudKit Console 실측)
    //   2026-09-28 (오너 추가 결정 3): DiveLog에 산소 노출 네 필드를 오너가 배포 — OxygenExposureCloudSync 게이트와 같은 커밋.
    //   같은 날 시간대 세 필드도 배포 — DiveTimeZoneCloudSync 게이트와 같은 커밋.
    //   이 키들은 Models+CloudKit.swift에 리터럴로 나타나지 않는다(게이트 파일이 쓴다). C1은 리터럴만 보므로, 게이트 테스트
    //   (OxygenExposureCloudSyncTests · DiveTimeZoneDataModelTests)가 이 목록과 게이트를 대조한다.

    private static let diveLogFields: Set<String> = [
        "avgDepth", "avgSAC", "buddy", "dataOwnerToken", "date", "decoRequired", "diveMode",
        "duration", "endBar", "entryPointLat", "entryPointLng", "exitPointLat", "exitPointLng",
        "freediveDiscipline", "freediveSubDivesJSON", "freediveSurfaceRestTime", "gfHigh", "gfLow",
        "location", "markersJSON", "maxDepth", "modifiedDate", "noFlyUntil", "note",
        "photoIDsJSON", "pressureUserEntered", "routeMetricsJSON", "routeSamplesJSON", "startBar",
        "tankConfigJSON", "totalDives", "waterTempAvg", "waterTempMax", "waterTempMin",
        "cnsPercent", "otu", "o2ModelRangeExceeded", "o2ExposureSource",
        "timeZoneIdentifier", "utcOffsetSeconds", "timeZoneSource",
    ]

    /// 2026-09-28 (오너 추가 결정 3): 다이버 카드 사진 자산 레코드 타입 — DiverCardCloudSync 게이트와 같은 커밋. 인코더는
    ///   DiverCardCloudSync.makeRecord(`record[Field.…]` 상수라 C1의 리터럴 스캔 밖)라, 필드 단위 대조는
    ///   DiverCardShareAndSyncTests.testC2_gateAndSchemaParityListMoveTogether가 이 선언과 DiverCardCloudSync.schema로 한다.
    ///   고정 이름(`diverCardPhoto.front`/`.back`)으로만 읽고 지워 CKQuery가 없다 — recordName Queryable 불필요(UserProfile과 같다).
    private static let diverCardPhotoFields: Set<String> = [
        "photo", "side", "updatedAt", "dataOwnerToken",
    ]

    /// 2026-09-28 (오너 추가 결정 3): 가져온 다이브와 그 삭제 기록 — ImportedDiveCloudSync 게이트와 함께 배포됐다. 리뷰 반영(같은 날):
    ///   오너가 '같은 커밋에서 갱신하라'고 이름을 댄 이 파일에 두 목록이 없어(io 레인이 ImportedDiveCloudSyncTests에 따로 두었다) 이 파일만
    ///   보면 배포 상태가 빠져 보였다. 이제 두 목록의 단일 소스는 여기이고(DiverCardPhoto와 같은 방식), 인코더(ImportedDiveCloudSync.swift —
    ///   C1의 Models+CloudKit.swift 밖)와의 필드 단위 대조는 ImportedDiveCloudSyncTests가 이 선언과 ImportedDiveCloudSync.pendingSchema로 한다.
    ///   두 타입 모두 CKQuery 전체 조회(동기화 · 계정 삭제)를 하므로 recordName Queryable 인덱스가 필요하다 — 저장소에서는 확인할 수 없다.
    static let importedDiveFields: Set<String> = [
        "source", "sourceFormat", "sourceName", "sourceSoftwareVersion", "sourceComputer", "diveDate", "payload", "dataOwnerToken",
    ]
    static let importedDiveDeletionFields: Set<String> = ["deletedAt", "dataOwnerToken"]

    /// DiveLogDeletion과 DiveReportDeletion은 필드 구성이 같고 한 extension에서 함께 인코딩된다.
    private static let deletionMarkerFields: Set<String> = ["dataOwnerToken", "deletedAt"]

    private static let diveReportFields: Set<String> = [
        "avgHR", "comparisonJSON", "dataOwnerToken", "depthProfileJSON", "diveDate", "diveScore",
        "duration", "freediveAnalysisJSON", "maxDepth", "maxHR", "recommendationsJSON",
        "riskTimelineJSON", "sacProfilesJSON", "scoreBreakdownJSON", "stressZonesJSON", "summary",
    ]

    private static let userProfileFields: Set<String> = [
        "bloodType", "certAgency", "certLevel", "dataOwnerToken", "diverName", "emergencyContact",
        "emergencyNumber", "insuranceNumber", "insuranceProvider", "medicalNotes", "profilePhoto",
        "updatedAt",
    ]

    // MARK: - 소스 읽기

    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(
                atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `extension <name> {` 부터 다음 최상위 `extension` 직전까지를 잘라낸다.
    private func extensionBody(_ name: String, in src: String) throws -> String {
        guard let start = src.range(of: "extension \(name) {") else {
            XCTFail("extension \(name) 를 찾지 못했다 — 파일 구조가 바뀌었다면 이 테스트를 함께 고쳐라")
            return ""
        }
        let tail = src[start.upperBound...]
        if let next = tail.range(of: "\nextension ") {
            return String(tail[..<next.lowerBound])
        }
        return String(tail)
    }

    /// 해당 구간에서 `record["key"]` 로 참조되는 모든 키.
    private func recordKeys(in body: String) -> Set<String> {
        var keys: Set<String> = []
        var rest = Substring(body)
        while let open = rest.range(of: "record[\"") {
            let after = rest[open.upperBound...]
            if let close = after.range(of: "\"]") {
                keys.insert(String(after[..<close.lowerBound]))
                rest = after[close.upperBound...]
            } else { break }
        }
        return keys
    }

    // MARK: - 테스트

    /// C1: 코드가 참조하는 모든 CloudKit 키가 프로덕션에 배포된 필드여야 한다.
    func testEveryRecordKeyIsDeployedToProduction() throws {
        let src = try source("DiveComputer/Models+CloudKit.swift")

        let regions: [(String, String, Set<String>)] = [
            ("DiveLog", "DiveLog", Self.diveLogFields),
            ("DiveLogDeletionMarker", "DiveLogDeletion·DiveReportDeletion", Self.deletionMarkerFields),
            ("DiveReport", "DiveReport", Self.diveReportFields),
            ("UserProfile", "UserProfile", Self.userProfileFields),
        ]

        for (ext, label, deployed) in regions {
            let body = try extensionBody(ext, in: src)
            XCTAssertFalse(body.isEmpty, "\(ext) 구간이 비었다")
            let used = recordKeys(in: body)
            XCTAssertFalse(used.isEmpty, "\(ext) 에서 record[\"…\"] 키를 하나도 찾지 못했다 — 추출 로직이 깨졌다")

            let undeployed = used.subtracting(deployed).sorted()
            XCTAssertTrue(undeployed.isEmpty, """
                \(label) 레코드타입에서 프로덕션 스키마에 없는 필드를 참조한다: \(undeployed)
                프로덕션은 스키마가 잠겨 있어 미정의 필드가 든 레코드 저장을 거부한다 \
                — 이대로 출시하면 이 레코드타입의 업로드가 전량 실패하고, 디버그 빌드에서는 재현되지 않는다.
                CloudKit Console에서 필드를 먼저 배포한 뒤 이 테스트의 목록에 추가하라.
                """)
        }
    }

    /// C2: stamp/canDecode가 쓰는 소유권 필드 이름이 배포 목록과 일치해야 한다.
    ///     이 필드는 Models+CloudKit.swift에 문자열로 나타나지 않아 C1이 볼 수 없다 —
    ///     실제로 누락된 채 배포될 뻔한 것이 바로 이 필드다.
    func testOwnershipFieldNameIsDeployed() throws {
        let auth = try source("DiveComputer/AuthManager.swift")
        guard let decl = auth.range(of: "cloudOwnerField = \"") else {
            XCTFail("cloudOwnerField 선언을 찾지 못했다")
            return
        }
        let tail = auth[decl.upperBound...]
        guard let close = tail.range(of: "\"") else {
            XCTFail("cloudOwnerField 리터럴을 읽지 못했다")
            return
        }
        let fieldName = String(tail[..<close.lowerBound])

        for (label, deployed) in [
            ("DiveLog", Self.diveLogFields),
            ("DiveLogDeletion·DiveReportDeletion", Self.deletionMarkerFields),
            ("DiveReport", Self.diveReportFields),
            ("UserProfile", Self.userProfileFields),
            ("DiverCardPhoto", Self.diverCardPhotoFields),   // 2026-09-28 — makeRecord도 stamp를 부른다
            ("ImportedDive", Self.importedDiveFields),        // 2026-09-28 — cloudRecord(payloadDirectory:stamp:)도 stamp를 부른다
            ("ImportedDiveDeletion", Self.importedDiveDeletionFields),
        ] {
            XCTAssertTrue(deployed.contains(fieldName), """
                소유권 필드 "\(fieldName)" 이 \(label) 배포 목록에 없다.
                AccountDataOwnership.stamp 는 앱이 업로드하는 **모든** 레코드타입에 이 필드를 쓴다 \
                — 한 타입이라도 빠지면 그 타입의 업로드가 프로덕션에서 전량 거부된다.
                """)
        }
    }

    /// C3: stamp가 다섯 인코더 전부에 걸려 있어야 한다.
    ///     하나라도 빠지면 그 레코드는 소유자 표시 없이 올라가고, 계정 전환 시 남의 데이터로 읽힐 수 있다.
    func testEveryEncoderStampsOwnership() throws {
        let src = try source("DiveComputer/Models+CloudKit.swift")
        let stampCount = src.components(separatedBy: "AccountDataOwnership.stamp(record)").count - 1
        XCTAssertEqual(stampCount, 5, """
            AccountDataOwnership.stamp 호출이 5개가 아니라 \(stampCount)개다.
            인코더는 DiveLog / DiveLogDeletion / DiveReportDeletion / DiveReport / UserProfile 다섯 개이며 \
            전부 소유권을 찍어야 한다. 인코더를 추가했다면 stamp 호출과 배포 목록을 함께 갱신하라.
            """)
    }
}
