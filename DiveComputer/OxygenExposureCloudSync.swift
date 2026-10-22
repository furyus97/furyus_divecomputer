//
//  OxygenExposureCloudSync.swift
//  DiveComputer (iPhone)
//
//  2.2 통합 w2 (오너 추가 결정 2026-09-27 후속 — "CNS·OTU 값도 iCloud로 동기화한다"): 워치가 기록한 산소 노출의 CloudKit
//  매핑. **2.2 cloudon (오너 추가 결정 3, 2026-09-28): 오너가 네 필드를 Production에 배포했고 게이트가 열렸다.**
//
//  CloudKit Production 스키마는 잠겨 있어 정의되지 않은 필드가 든 레코드를 통째로 거부한다(CLAUDE.md — 43b4d3e
//  dataOwnerToken 사건). Development(디버그·시뮬레이터)에서는 필드가 자동 생성돼 아무 증상이 없고, TestFlight/App Store
//  빌드에서만 로그 업로드가 전량 실패한다. 그래서 매핑은 여기 두고, 배포 전(`fieldsDeployed == false`)에는 **아무 키도 쓰지
//  않았다.** 그동안 값은 로컬 파일과 워치 페이로드에만 살았고, 병합·교체 복원이 이 기기 값을 되돌려 실었다
//  (CloudKitManager.mergeLogs · SyncLocalOnlyFields — '승자에 값이 없을 때만'). 그 규칙은 게이트가 열린 뒤에도 그대로 맞다 —
//  값을 모르는 기기(구버전, 게이트 전 사본)가 올린 레코드에는 여전히 이 키들이 없다. 이 기기 사본이 병합에서 이겨도 iCloud 사본의
//  기록값은 받아들인다(SyncLocalOnlyFields.adoptingCloudRecordedFacts). 기록값이 iCloud에 없는 로그를 새 기기에서 복원하면
//  CNS·OTU를 프로파일로 다시 계산해 '계산값'으로 보인다(LogOxygenExposure).
//  구버전 앱(2.1.x, 게이트가 닫힌 2.2 TestFlight)은 모르는 키를 읽지 않고(DiveLog.from(record:)는 이름으로 읽는다), 올릴 때도
//  새 CKRecord + `.changedKeys`라 이 키들을 보내지 않는다 — 다른 기기가 올린 기록값을 지우지 않는다.
//
//  ━━━ 출처(기록값 vs 계산값)를 동기화 뒤에도 보존하는 방법 ━━━
//  폰이 보여 주는 CNS·OTU는 둘 중 하나다 — 워치가 다이브 중 알람과 같은 ppO₂로 적산한 **기록값**(DiveLog.cnsPercent/.otu,
//  잔류 CNS 포함), 또는 기록이 없을 때 폰이 1 Hz 프로파일로 다시 돌린 **계산값**(잔류 CNS 없음, '계산값' 태그). 계산값이 iCloud를
//  한 바퀴 돌아 기록값처럼 돌아오면 안 된다(잔류가 빠진 숫자에서 태그만 떨어진다 — 허위 정확도, 오너 결정 §3).
//   1. 쓰기는 **저장된 기록 필드만** 읽는다. 계산값은 저장되지 않는다(LogOxygenExposure.resolve가 그때그때 만든다) —
//      이 파일은 resolve를 부르지 않는다(OxygenExposureCloudSyncTests가 주석을 뺀 소스로 고정).
//   2. 값을 쓸 때는 **출처 표지** `o2ExposureSource = "recorded"`를 함께 쓴다. 읽기는 표지가 정확히 "recorded"일 때만 값을
//      기록값으로 받아들이고, 표지가 없거나 다른 값이면 세 값을 모두 버린다 → 그 로그는 폰에서 다시 계산값(태그 포함)이 된다.
//      표지 없는 값은 어떤 경로로 들어왔든(앞으로의 다른 쓰기, 수동 편집, 다른 앱 버전) 기록값으로 승격되지 않는다.
//   3. 조건부 쓰기: 기록값이 하나도 없는 로그는 키를 하나도 쓰지 않는다. 명시적 nil도 쓰지 않는다 — 업로드는
//      `.changedKeys`라, 값을 모르는 기기(게이트 전에 복원한 사본)가 메모만 고쳐 올려도 다른 기기가 올린 기록값을 지우지 않는다.
//      기록값은 다이브가 끝난 뒤 바뀌지 않는 사실이라 '지움'을 전할 일이 없다.
//
//  ━━━ 배포(오너, 2026-09-28 완료) — 게이트를 연 순서의 기록 ━━━
//  CloudKit Console → Development → Record Type `DiveLog`에 아래 네 필드 추가 → **Save Changes** → Deploy Schema Changes…
//    · cnsPercent           : Double   (Queryable 불필요)
//    · otu                  : Double   (Queryable 불필요)
//    · o2ModelRangeExceeded : Int(64)  (Queryable 불필요 — 0/1)
//    · o2ExposureSource     : String   (Queryable 불필요 — 지금은 "recorded"만 쓴다)
//  배포가 끝난 뒤 `fieldsDeployed`를 true로 바꾸고 DiveComputerTests/CloudKitSchemaParityTests의 `diveLogFields`에 네 이름을
//  같은 커밋에서 추가했다. OxygenExposureCloudSyncTests.testGateCannotOpenWithoutTheParityListAndNoLiteralBypassExists가
//  둘이 함께 움직이도록 강제한다(게이트가 열렸는데 목록에 없으면 실패, 목록에 있는데 게이트가 닫혀 있어도 실패).
//  Production 필드는 지울 수 없다 — 이름·타입을 바꾸지 말 것.
//  이미 iCloud에 있는 로그는 다음에 다시 올라갈 때(편집·수동 백업의 전체 업로드) 값을 싣는다 — 자동 동기화는 바뀐 로그만
//  올린다(델타 업로드). 시간대 게이트와 같은 한계이고, 의도적으로 전체 재업로드를 새로 걸지 않았다(전체 업로드는 모든 필드를
//  이 기기 값으로 덮는다 — 수동 백업이 먼저 병합하는 이유다).
//
//  키를 `record["…"]` 리터럴로 Models+CloudKit.swift에 쓰지 않는 이유: CloudKitSchemaParityTests는 그 파일의 리터럴 키를
//  배포 목록과 대조한다. 배포 전 필드를 그 검사 밖에 두되, 게이트 테스트가 '닫힌 동안 아무것도 쓰지 않는다'를 런타임으로 증명한다.
//

#if os(iOS)
import Foundation
import CloudKit

enum OxygenExposureCloudSync {
    /// Production 스키마에 네 필드가 배포됐는가. 2.2 cloudon — 오너가 2026-09-28 배포를 마쳤다(오너 추가 결정 3).
    ///   되돌리면(false) 쓰기만 멈춘다 — 읽기는 게이트와 무관하다. Production 필드는 지울 수 없으니 되돌려도 스키마는 그대로다.
    nonisolated static let fieldsDeployed = true

    /// DiveLog 레코드의 필드 이름(2026-09-28 Production 배포). 앞의 셋은 로컬·워치 페이로드의 키와 같은 이름이다.
    nonisolated enum Field {
        static let cnsPercent = "cnsPercent"
        static let otu = "otu"
        static let modelRangeExceeded = "o2ModelRangeExceeded"
        static let source = "o2ExposureSource"
        static let all: [String] = [cnsPercent, otu, modelRangeExceeded, source]
    }

    /// 출처 표지 값 — 워치가 다이브 중에 적산한 기록값. CSV의 `o2_exposure_source` 어휘와 같다.
    ///   계산값("calculated")은 CloudKit에 쓰지 않는다. 읽기는 이 값이 아닌 표지를 모두 '기록 아님'으로 본다.
    nonisolated static let recordedSource = "recorded"

    /// 오너가 배포한 목록(2026-09-28) — (레코드 타입, 필드, 타입).
    nonisolated static let pendingDeployment: [(recordType: String, field: String, type: String)] = [
        ("DiveLog", Field.cnsPercent, "Double"),
        ("DiveLog", Field.otu, "Double"),
        ("DiveLog", Field.modelRangeExceeded, "Int(64)"),
        ("DiveLog", Field.source, "String"),
    ]

    /// 로그에 저장된 워치 기록값(계산값이 아님). 유효하지 않은 수(NaN·무한·음수)는 버린다. 셋 다 없으면 nil.
    struct Recorded: Equatable {
        var cnsPercent: Double?
        var otu: Double?
        var modelRangeExceeded: Bool?

        init?(cnsPercent: Double?, otu: Double?, modelRangeExceeded: Bool?) {
            self.cnsPercent = cnsPercent.flatMap(Self.valid)
            self.otu = otu.flatMap(Self.valid)
            self.modelRangeExceeded = modelRangeExceeded
            if self.cnsPercent == nil && self.otu == nil && self.modelRangeExceeded == nil { return nil }
        }

        /// 저장된 필드만 읽는다 — 계산값은 DiveLog에 저장되지 않는다.
        init?(storedIn log: DiveLog) {
            self.init(cnsPercent: log.cnsPercent, otu: log.otu, modelRangeExceeded: log.o2ModelRangeExceeded)
        }

        private static func valid(_ v: Double) -> Double? { v.isFinite && v >= 0 ? v : nil }
    }

    /// DiveLog → 레코드. 게이트가 닫혀 있으면 아무 키도 쓰지 않는다(키 자체가 레코드에 생기지 않는다).
    ///   열린 뒤에도 기록값이 있을 때만, 있는 값만, 출처 표지와 함께 쓴다(명시적 nil 없음 — 파일 머리말 3).
    static func write(_ log: DiveLog, to record: CKRecord, deployed: Bool = fieldsDeployed) {
        guard deployed else { return }
        guard let recorded = Recorded(storedIn: log) else { return }
        if let v = recorded.cnsPercent { record[Field.cnsPercent] = NSNumber(value: v) }
        if let v = recorded.otu { record[Field.otu] = NSNumber(value: v) }
        if let v = recorded.modelRangeExceeded { record[Field.modelRangeExceeded] = NSNumber(value: Int64(v ? 1 : 0)) }
        record[Field.source] = recordedSource as NSString
    }

    /// 레코드 → 기록값. 출처 표지가 "recorded"가 아니면 nil — 표지 없는 값은 기록값으로 승격하지 않는다(파일 머리말 2).
    static func recordedValues(in record: CKRecord) -> Recorded? {
        guard (record[Field.source] as? String) == recordedSource else { return nil }
        let flag: Bool?
        if let v = record[Field.modelRangeExceeded] as? Int64 { flag = v != 0 }
        else if let v = record[Field.modelRangeExceeded] as? Int { flag = v != 0 }
        else { flag = nil }
        return Recorded(cnsPercent: record[Field.cnsPercent] as? Double,
                        otu: record[Field.otu] as? Double,
                        modelRangeExceeded: flag)
    }

    /// 레코드 → DiveLog. 읽기는 무해하다(배포 전 레코드에는 키가 없어 아무것도 바뀌지 않는다). 게이트와 무관하게 읽어,
    ///   게이트를 연 첫 빌드부터 다른 기기의 기록을 받는다. 있는 값만 싣는다(없는 값은 로그의 nil 그대로).
    static func read(from record: CKRecord, into log: inout DiveLog) {
        guard let recorded = recordedValues(in: record) else { return }
        if let v = recorded.cnsPercent { log.cnsPercent = v }
        if let v = recorded.otu { log.otu = v }
        if let v = recorded.modelRangeExceeded { log.o2ModelRangeExceeded = v }
    }
}
#endif
