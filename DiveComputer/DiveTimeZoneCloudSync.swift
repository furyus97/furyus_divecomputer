//
//  DiveTimeZoneCloudSync.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane timezone, 오너 결정 §8): 다이브 시간대 필드의 CloudKit 매핑.
//  **2.2 cloudon (오너 추가 결정 3, 2026-09-28): 오너가 세 필드를 Production에 배포했고 게이트가 열렸다.**
//
//  CloudKit Production 스키마는 잠겨 있어 정의되지 않은 필드가 든 레코드를 통째로 거부한다(CLAUDE.md — 43b4d3e
//  dataOwnerToken 사건). 디버그·시뮬레이터(Development)에서는 필드가 자동 생성돼 아무 증상이 없고, TestFlight/App Store
//  빌드에서만 로그 업로드가 전량 실패한다. 그래서 매핑은 여기 두고, 배포 전(`fieldsDeployed == false`)에는 **아무 키도 쓰지
//  않았다.** 로컬 저장(diveLogs.json)과 워치 전송은 이 게이트와 무관하게 시간대를 싣는다. 게이트가 열린 뒤 새로 올라가는 로그는
//  시간대를 싣고, 새 기기 복원은 그 기록을 받는다. iCloud 사본에 시간대가 없는 로그(게이트 전에 올라가 다시 올라가지 않은 로그,
//  구버전이 올린 로그)는 그 기기에서 처음 읽을 때 추정으로 고정된다(DiveTimeZoneMigration). 병합·교체 복원은 더 믿을 만한 기록을
//  남긴다(CloudKitManager.mergeLogs — 이 기기 사본이 이겨도 SyncLocalOnlyFields.adoptingCloudRecordedFacts · reconcileSyncState의
//  carryingLocalStamps · addDiveLog의 DiveTimeZoneStamp.preferred). 구버전은 이 키를 읽지도 보내지도 않는다(.changedKeys).
//
//  ━━━ 배포(오너, 2026-09-28 완료) — 게이트를 연 순서의 기록 ━━━
//  CloudKit Console → Development → Record Type `DiveLog`에 아래 세 필드 추가 → **Save Changes** → Deploy Schema Changes…
//    · timeZoneIdentifier : String   (Queryable 불필요)
//    · utcOffsetSeconds   : Int(64)  (Queryable 불필요)
//    · timeZoneSource     : String   (Queryable 불필요)
//  배포가 끝난 뒤 `fieldsDeployed`를 true로 바꾸고 DiveComputerTests/CloudKitSchemaParityTests의 `diveLogFields`에 세 이름을
//  같은 커밋에서 추가했다. DiveTimeZoneDataModelTests.testGateCannotOpenWithoutTheParityListAndNoLiteralBypassExists가
//  둘이 함께 움직이도록 강제한다(게이트가 열렸는데 목록에 없으면 실패, 그 반대도).
//  Production 필드는 지울 수 없다 — 이름·타입을 바꾸지 말 것. 이미 iCloud에 있는 로그는 편집·수동 백업으로 다시 올라갈 때
//  시간대를 싣는다(자동 동기화는 델타 업로드).
//
//  키를 `record["…"]` 리터럴로 쓰지 않는 이유: CloudKitSchemaParityTests는 Models+CloudKit.swift의 리터럴 키를 배포 목록과
//  대조한다. 배포 전 필드를 그 검사 밖에 두되, 게이트 테스트가 '닫힌 동안 아무것도 쓰지 않는다'를 런타임으로 증명한다.
//

#if os(iOS)
import Foundation
import CloudKit

enum DiveTimeZoneCloudSync {
    /// Production 스키마에 세 필드가 배포됐는가. 2.2 cloudon — 오너가 2026-09-28 배포를 마쳤다(오너 추가 결정 3).
    ///   되돌리면(false) 쓰기만 멈춘다 — 읽기는 게이트와 무관하다. Production 필드는 지울 수 없으니 되돌려도 스키마는 그대로다.
    nonisolated static let fieldsDeployed = true

    /// DiveLog 레코드의 필드 이름(2026-09-28 Production 배포).
    nonisolated enum Field {
        static let identifier = "timeZoneIdentifier"
        static let utcOffsetSeconds = "utcOffsetSeconds"
        static let source = "timeZoneSource"
        static let all: [String] = [identifier, utcOffsetSeconds, source]
    }

    /// 오너가 배포한 목록(2026-09-28) — (레코드 타입, 필드, 타입).
    nonisolated static let pendingDeployment: [(recordType: String, field: String, type: String)] = [
        ("DiveLog", Field.identifier, "String"),
        ("DiveLog", Field.utcOffsetSeconds, "Int(64)"),
        ("DiveLog", Field.source, "String"),
    ]

    /// DiveLog → 레코드. 게이트가 닫혀 있으면 아무 키도 쓰지 않는다(키 자체가 레코드에 생기지 않는다).
    ///   2.2 cloudon (게이트를 켜기 전 수정): 열린 뒤에도 **명시적 nil은 쓰지 않는다.** 로그 업로드는 새 CKRecord + `.changedKeys`라
    ///   nil 대입도 '바뀐 키'로 전송돼 서버 값을 지운다. 첫 설계는 모르는 값을 nil로 써서 서버를 이 기기와 똑같이 맞추려 했지만,
    ///   다이브의 시간대는 한 번 알면 '모름'으로 돌아갈 일이 없는 사실이다(DiveTimeZoneStamp.preferred는 모름에 지지 않는다) —
    ///   지울 이유가 없고, 값을 모르는 사본(아직 고정하지 않은 구 로그, 미래 버전의 출처를 읽지 못한 사본)이 메모만 고쳐 올려도
    ///   다른 기기가 올린 기록을 지우게 된다. 그래서 아는 기록만, 있는 값만 쓴다. 출처를 모르는 기록(source == nil)은 통째로
    ///   쓰지 않는다 — 식별자·오프셋만 올라가면 서버에 있던 다른 기록의 출처와 섞여 추정이 기록처럼 보일 수 있다.
    ///   2.2 cloudon 리뷰 — **추정(inferredAtMigration)도 쓴다, 그리고 그 한계.** 업로드는 서버 값과 비교하지 않으므로, 추정만 가진
    ///   사본이 올라가면 서버에 있던 더 믿을 만한 기록(recordedAtDive)을 추정으로 덮을 수 있다(`preferred`는 로컬 사본만 지킨다).
    ///   그래도 쓰는 이유: 추정 가운데에는 워치가 다이브 직후 현장에서 적은 것이 있다(2.2 이전에 시작한 다이브의 복구 finalize —
    ///   DiveMainView가 그때의 시간대를 추정으로 적는다). 올리지 않으면 새 기기는 자기 지금 시간대로 다시 추정해, 서울에서 복원한
    ///   발리 다이브가 서울 시각으로 보인다. 이 기기가 처음 볼 때 고정한 추정도 두 기기의 표시를 같게 맞춘다. 덮어쓰기가 일어나려면 기록을 가진 기기가 그 기록을 **싣지 않고** 올린 적이 있어야
    ///   하는데(게이트가 닫힌 2.2 ≤ 155 TestFlight 빌드), 게이트가 열린 빌드는 워치에서 받은 기록을 첫 업로드에 싣는다. 여기에 다른
    ///   기기가 그 사본을 병합하기 전에 편집해 올리는 경합이 겹쳐야 하고, 기록을 가진 기기가 그 로그를 다시 올리면 서버가 되돌아온다.
    ///   CloudOnLivePathTests L1이 '추정만 가진 사본도 시간대 세 키를 쓴다'를 고정한다 — 바꾸려면 그 행과 함께.
    static func write(_ log: DiveLog, to record: CKRecord, deployed: Bool = fieldsDeployed) {
        guard deployed else { return }
        let stamp = log.timeZoneStamp
        guard stamp.isKnown, let source = stamp.source else { return }
        if let identifier = stamp.identifier, !identifier.isEmpty { record[Field.identifier] = identifier as NSString }
        if let offset = stamp.utcOffsetSeconds, DiveTimeZoneStamp.isValidOffset(offset) {
            record[Field.utcOffsetSeconds] = NSNumber(value: offset)
        }
        record[Field.source] = source.rawValue as NSString
    }

    /// 레코드 → DiveLog. 읽기는 무해하다(배포 전 레코드에는 키가 없어 nil). 게이트와 무관하게 읽어, 게이트를 연 첫 빌드부터
    ///   다른 기기의 기록을 받는다. 오프셋이 범위 밖이면 버린다.
    static func read(from record: CKRecord, into log: inout DiveLog) {
        let offset = (record[Field.utcOffsetSeconds] as? Int).flatMap { DiveTimeZoneStamp.isValidOffset($0) ? $0 : nil }
        let stamp = DiveTimeZoneStamp(identifier: record[Field.identifier] as? String,
                                      utcOffsetSeconds: offset,
                                      source: DiveTimeZoneSource.tolerant(record[Field.source] as? String))
        if stamp.isKnown { log.timeZoneStamp = stamp }
    }
}
#endif
