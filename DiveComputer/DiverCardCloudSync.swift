//
//  DiverCardCloudSync.swift
//  DiveComputer (iPhone)
//
//  2.2 wave1 (오너 결정 2026-09-27 §10): 다이버 카드 사진은 새 iPhone에서도 유지돼야 한다. 기기 백업 포함(DiverCardPhotoStore)이
//  첫 번째 경로이고, 이 파일은 두 번째 경로 — iCloud 비공개 데이터베이스의 자산(CKAsset) 동기화 — 의 레코드 매핑이다.
//
//  **2.2 cloudon (오너 추가 결정 3, 2026-09-28): 오너가 `DiverCardPhoto`를 Production에 배포했고 게이트가 열렸다.**
//     프로덕션은 스키마가 잠겨 있어 미정의 레코드 타입·필드가 든 저장을 거부한다(CLAUDE.md — 43b4d3e 사고). 개발 환경에서는
//     첫 저장이 타입을 자동으로 만들기 때문에 시뮬레이터·디버그 빌드는 멀쩡하고 TestFlight/App Store에서만 실패한다.
//     그래서 배포 전(`recordTypeDeployed == false`)에는 **아무것도 쓰지도, 읽지도, 지우지도 않았다**(CloudKitManager의 네 경로가
//     모두 먼저 확인한다 — 되돌리는 한 줄도 그대로 안전하다). 게이트를 연 뒤: 사진을 저장하면 올리고(iCloud 백업이 켜져 있을 때),
//     지우면 iCloud 사본도 지우며(실패하면 DiverCardCloudDeletionLedger가 기억해 되살리지 않는다), 카드 화면을 열면 로컬에 없는 면을
//     내려받는다.
//
//  **2.2 cloudon 리뷰 (게이트를 켠 뒤 처음 도는 경로 — 되살아남·미업로드 수정):** 모든 iCloud 작업은 한 면씩 줄을 서고
//     (`DiverCardCloudQueue`), 매 차례 **그때의 로컬 상태**를 보고 올리기·지우기·받기를 고른다(`DiverCardCloudReconciler`).
//     첫 판은 (1) 새 사진을 저장하는 순간 — 업로드가 되었는지 보기 전에, 게이트·백업·데이터 접근 가드보다도 먼저 — 삭제 표시를 지웠고,
//     (2) 삭제가 끝나면 앞서 보낸 저장이 아직 올라가는 중이어도 표시를 지웠다. 그래서 오프라인에서 지운 뒤 새 사진을 넣거나, 넣자마자
//     지우면 iCloud에 지운 사진이 남고 표시는 없어, 백업 없이 설정한 새 iPhone이나 같은 기기의 다음 화면 진입이 그 사진을 되살렸다.
//     이제 표시는 **iCloud 사본이 지금 로컬에 있는 사진으로 바뀐 것(또는 없어진 것)을 확인한 뒤에만** 지운다. 또 카드 화면을 열면
//     올린 적 없는 면(게이트 전·백업 꺼짐·오프라인에 저장한 사진)을 올린다 — 무엇을 올렸는지는 `DiverCardCloudUploadLedger`의 지문으로
//     안다(같은 사진을 다시 올리지 않고, 다른 기기가 지우거나 바꾼 iCloud 사본을 이 기기의 옛 사진으로 덮지 않는다).
//     고정 이름은 같은 iCloud 비공개 DB를 쓰는 모든 앱 계정이 함께 쓰므로, 덮어쓰거나 지우기 전에 서버 레코드의 소유자만 읽어
//     다른 소유자의 사진이면 손대지 않는다(`AccountDataOwnership.canDecode`가 그 세션의 동기화를 멈춘다).
//     알려진 한계: 두 기기가 오프라인에서 엇갈리면(한 기기가 지운 뒤, 다른 기기가 새 사진을 올리고, 먼저 지운 기기가 나중에 연결)
//     나중에 연결된 기기의 삭제가 이긴다 — 레코드의 updatedAt과 삭제 시각을 비교하지 않는다.
//
//  켜는 순서(오너 — 2026-09-28 완료, 기록):
//   1) CloudKit Console → Development → Record Types → `DiverCardPhoto` 추가, 아래 `schema`의 필드 추가 → **Save Changes**
//   2) Deploy Schema Changes… → Production (저장 단계를 건너뛰면 배포 대화상자가 변경 0건이라고 한다)
//   3) `recordTypeDeployed = true`, CloudKitSchemaParityTests에 이 타입의 배포 목록을 **주석이 아닌 선언**으로 추가 —
//      `private static let diverCardPhotoFields: Set<String> = [...]`, 필드는 아래 `schema`와 정확히 같게. 두 변경은 한 커밋에
//      (DiverCardShareAndSyncTests.testC2_gateAndSchemaParityListMoveTogether가 선언 이름과 필드를 대조한다).
//   레코드는 고정 이름(`diverCardPhoto.front` / `.back`)으로만 읽고 지운다 — CKQuery가 없으므로 recordName Queryable은 필요 없다.
//   (UserProfile과 같은 방식. 이 타입을 쿼리 경로에 넣으려면 그때 Queryable을 배포할 것.)
//

#if os(iOS)

import Foundation
import CloudKit
import CryptoKit

enum DiverCardCloudSync {
    /// 프로덕션에 `DiverCardPhoto`가 배포됐는가. 2.2 cloudon — 오너가 2026-09-28 배포를 마쳤다(오너 추가 결정 3).
    static let recordTypeDeployed = true

    static let recordType = "DiverCardPhoto"

    enum Field {
        /// 카드 사진 JPEG(축소·재압축본, DiverCardPhotoStore.preparedJPEG).
        static let photo = "photo"
        /// "front" / "back" — recordName에도 들어 있지만 레코드만 보고도 알 수 있게.
        static let side = "side"
        /// 마지막으로 올린 시각.
        static let updatedAt = "updatedAt"
    }

    /// 오너가 배포한 스키마(2026-09-28) — 필드 이름과 CloudKit 타입. 소유자 필드는 AccountDataOwnership.stamp가 쓴다.
    static var schema: [(field: String, type: String)] {
        [(Field.photo, "Asset"), (Field.side, "String"), (Field.updatedAt, "Date/Time"),
         (AccountDataOwnership.cloudOwnerField, "String")]
    }

    static func recordName(for side: DiverCardPhotoSide) -> String { "diverCardPhoto.\(side.rawValue)" }

    static func recordID(for side: DiverCardPhotoSide) -> CKRecord.ID {
        CKRecord.ID(recordName: recordName(for: side))
    }

    /// 올릴 레코드. **게이트가 꺼져 있으면 nil** — 호출자는 아무것도 보내지 않는다.
    static func makeRecord(side: DiverCardPhotoSide, fileURL: URL, updatedAt: Date,
                           deployed: Bool = recordTypeDeployed) -> CKRecord? {
        guard deployed else { return nil }
        let record = CKRecord(recordType: recordType, recordID: recordID(for: side))
        record[Field.photo] = CKAsset(fileURL: fileURL)
        record[Field.side] = side.rawValue as NSString
        record[Field.updatedAt] = updatedAt as NSDate
        AccountDataOwnership.stamp(record)
        return record
    }

    /// 이 계정의 카드 사진 레코드인가 — 타입이 맞고 소유자가 지금 계정이다. 다른 소유자의 레코드면 canDecode가 그 세션의 업로드를
    /// 멈춘다(프로필의 고정 ID와 같은 규칙). 소유자 필드만 받아 온 레코드(desiredKeys)로도 판정할 수 있다.
    static func isOwnRecord(_ record: CKRecord) -> Bool {
        record.recordType == recordType && AccountDataOwnership.canDecode(record)
    }

    /// 2.2 cloudon 리뷰(후속): 한 차례가 **실제로 시작할 때** 소유자가 확정돼 있고, 이 세션이 다른 소유자의 레코드를 보지 않았는가.
    /// 훅은 줄에 넣는 순간 같은 조건(`diverCardCloudSyncAllowed`)을 보지만, 줄은 앞 차례(느린 올리기)를 기다리는 동안 로그아웃이나
    /// 다른 소유자 발견을 지나칠 수 있다. 조건이 깨졌으면 그 차례는 아무것도 하지 않는다(표시·지문 그대로 — 다음 화면 진입이 다시 한다).
    static var turnOwnerReady: Bool {
        AccountDataOwnership.activeOwnerToken != nil && !AccountDataOwnership.rejectedForeignCloudRecord
    }

    /// 올릴 레코드에 소유자 필드가 찍혀 있는가. `stamp`는 확정된 소유자가 없으면 필드를 비워 두고, 소유자 필드가 없는 레코드는
    /// `canDecode`가 **그 기기의 소유자에게** 열어 준다 — 같은 iCloud 비공개 DB를 쓰는 다른 앱 계정이 이 신분 문서 사진을 받게 된다.
    /// 그래서 소유자 없는 카드 사진은 올리지 않는다(차례 시작 뒤 네트워크를 기다리는 사이 로그아웃한 경우).
    static func carriesOwner(_ record: CKRecord) -> Bool {
        guard let owner = record[AccountDataOwnership.cloudOwnerField] as? String else { return false }
        return !owner.isEmpty
    }

    /// 내려받은 레코드 → 사진 데이터. 다른 타입이거나 소유자가 다르면 nil(다른 Apple ID의 신분 문서 이미지를 받지 않는다).
    static func photoData(from record: CKRecord) -> Data? {
        guard isOwnRecord(record), let asset = record[Field.photo] as? CKAsset, let url = asset.fileURL else { return nil }
        return try? Data(contentsOf: url)
    }
}

// MARK: - Pending cloud deletions

/// 2.2 cloudon (게이트를 켜기 전 수정): 이 기기에서 지웠지만 iCloud 사본을 아직 지우지 못한 면.
///
/// 왜 필요한가: 사진 삭제의 iCloud 반영은 fire-and-forget이라 오프라인·일시 오류면 조용히 실패한다. 그러면 로컬에는 사진이 없고
/// iCloud에는 남는데, 카드 화면을 열 때마다 도는 복원(`reconcileDiverCardPhotosWithCloud`)은 '로컬에 없는 면'을 iCloud에서 되살린다 —
/// 사용자가 지운 신분 문서 이미지(자격증 사진)가 다음에 화면을 열 때 되돌아온다. 게이트가 꺼져 있던 동안에는 복원이 돌지 않아
/// 드러나지 않았다. iCloud 백업을 꺼 둔 채 지운 경우도 같다 — 예전에 올라간 사본은 백업을 다시 켜는 순간 되살아났다.
///
/// 규칙: 게이트가 켜져 있으면 로컬 삭제가 성공한 순간 표시한다(백업 설정·소유자 확인과 무관 — 그래야 나중에 켜도 되살리지 않는다).
/// 표시된 면은 복원하지 않는다. **표시를 지우는 곳은 `DiverCardCloudReconciler` 한 곳뿐**이고, iCloud 사본이 없어졌거나(로컬도
/// 없을 때) 지금 로컬에 있는 사진과 같은 바이트로 덮였음을 확인한 뒤에만 지운다(2.2 cloudon 리뷰 — 첫 판은 새 사진을 저장하는
/// 순간, 업로드 전에 지웠다). 계정 삭제가 `allKeys`를 지운다(AuthManager). 선호처럼 사용자 자료가 아니라 '빈 저장소'
/// 판정에는 넣지 않는다. 로컬 저장소는 계정 삭제 전까지 한 소유자의 것이라(다른 Apple ID는 `.blockedByDifferentOwner`로 막힌다)
/// 이 표시도 소유자별로 나눌 필요가 없다. 저장 형식은 면 원시값의 문자열 배열 — 없거나 읽지 못하는 값은 '표시 없음'으로 읽는다(던지지 않는다).
nonisolated enum DiverCardCloudDeletionLedger {
    static let key = "diverCard.cloudDeletionPending.v1"
    static var allKeys: [String] { [key] }

    static func pending(defaults: UserDefaults = .standard) -> Set<DiverCardPhotoSide> {
        let raw = defaults.array(forKey: key) ?? []
        return Set(raw.compactMap { ($0 as? String).flatMap(DiverCardPhotoSide.init(rawValue:)) })
    }

    static func isPending(_ side: DiverCardPhotoSide, defaults: UserDefaults = .standard) -> Bool {
        pending(defaults: defaults).contains(side)
    }

    static func markPending(_ side: DiverCardPhotoSide, defaults: UserDefaults = .standard) {
        write(pending(defaults: defaults).union([side]), defaults: defaults)
    }

    static func clear(_ side: DiverCardPhotoSide, defaults: UserDefaults = .standard) {
        write(pending(defaults: defaults).subtracting([side]), defaults: defaults)
    }

    /// 빈 집합은 키를 지운다 — 흔적을 남기지 않는다.
    private static func write(_ sides: Set<DiverCardPhotoSide>, defaults: UserDefaults) {
        if sides.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(sides.map(\.rawValue).sorted(), forKey: key)
        }
    }
}

// MARK: - Uploaded fingerprints

/// 2.2 cloudon 리뷰: 면마다 '마지막으로 iCloud에 올린(또는 iCloud에서 받은) 사진'의 지문(SHA-256, 16진). 카드 화면을 열 때 로컬 사진의
/// 지문이 이것과 다르면 올린다 — 게이트 전·백업 꺼짐·오프라인에 저장한 사진이 영영 올라가지 않던 결함(안내 문구는 'iCloud 백업이
/// 켜져 있으면 iCloud에도 보관된다'고 말한다). 같으면 올리지 않아, 다른 기기가 지우거나 바꾼 iCloud 사본을 이 기기의 옛 사진으로
/// 되돌리지 않는다. 사용자 자료가 아니라 동기화 상태라 '빈 저장소' 판정에는 넣지 않고, 계정 삭제가 `allKeys`를 지운다(AuthManager).
/// 저장 형식은 `[면 원시값: 지문]` 사전 — 없거나 읽지 못하는 값(다른 타입, 모르는 면, 빈 문자열)은 '올린 적 없음'으로 읽는다(던지지
/// 않는다). 잘못 읽어도 결과는 같은 사진을 한 번 더 올리는 것뿐이다.
nonisolated enum DiverCardCloudUploadLedger {
    static let key = "diverCard.cloudUploadedFingerprint.v1"
    static var allKeys: [String] { [key] }

    static func fingerprint(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func fingerprints(defaults: UserDefaults = .standard) -> [DiverCardPhotoSide: String] {
        guard let raw = defaults.dictionary(forKey: key) else { return [:] }
        var out: [DiverCardPhotoSide: String] = [:]
        for (k, v) in raw {
            guard let side = DiverCardPhotoSide(rawValue: k), let fp = v as? String, !fp.isEmpty else { continue }
            out[side] = fp
        }
        return out
    }

    static func fingerprint(for side: DiverCardPhotoSide, defaults: UserDefaults = .standard) -> String? {
        fingerprints(defaults: defaults)[side]
    }

    /// nil은 그 면의 기록을 지운다. 빈 사전은 키를 지운다 — 흔적을 남기지 않는다.
    static func set(_ fingerprint: String?, for side: DiverCardPhotoSide, defaults: UserDefaults = .standard) {
        var all = fingerprints(defaults: defaults)
        all[side] = fingerprint
        if all.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(Dictionary(uniqueKeysWithValues: all.map { ($0.key.rawValue, $0.value) }), forKey: key)
        }
    }
}

// MARK: - Reconciler

/// 2.2 cloudon 리뷰: 한 면의 로컬 사진과 iCloud 사본을 맞추는 **한 차례**. 네트워크와 저장소는 호출자가 넘긴 `Environment`로만 닿는다
/// (CloudKitManager가 실제 것을, 테스트가 가짜를 넘긴다). 무엇을 할지는 매번 그때의 로컬 상태로 정하므로(`nextStep`), 사진 저장과 삭제는
/// 같은 차례를 부른다. 같은 면의 차례끼리는 겹치지 않게 `DiverCardCloudQueue`로 줄을 세운다 — 겹치면 삭제의 완료가 아직 올라가는
/// 저장을 앞질러 표시를 지운다.
///
/// 삭제 표시(DiverCardCloudDeletionLedger)를 지우는 곳은 여기뿐이고, 두 경우뿐이다:
///  · 올리기가 성공한 뒤 로컬 사진이 **방금 올린 것과 같은 바이트**일 때 — 같은 고정 이름이라 지운 옛 사본이 덮였다.
///    그사이 사진이 없어졌으면 표시를 다시 걸고 방금 올린 사본을 지우러 가고, 다른 사진으로 바뀌었으면(또는 잠겨 읽지 못하면)
///    표시를 둔 채 다음 단계에서 다시 올린다.
///  · 지우기가 성공한(또는 이미 없던) 뒤 로컬에 여전히 사진이 없을 때. 그사이 새 사진이 생겼으면 표시를 둔 채 그 사진을 올린다.
/// 실패(throw)는 표시와 지문을 그대로 둔 채 끝난다 — 다음 화면 진입이 다시 시도한다. 단계 수가 다해도 남는 상태는 보수적이다
/// (올린 뒤 로컬이 없으면 표시가 걸려 있고, 지운 뒤 로컬이 있으면 표시가 남아 다음 진입이 올린다).
enum DiverCardCloudReconciler {
    /// 로컬에서 사진을 저장·삭제했다 / 카드 화면을 열었다.
    nonisolated enum Trigger: Equatable { case localChanged, screenOpened }
    nonisolated enum Step: Equatable { case upload, delete, download, nothing }
    /// 그 고정 이름의 서버 레코드: 없다 / 이 계정의 것 / 다른 소유자의 것.
    nonisolated enum RemoteOwner: Equatable { case absent, ours, foreign }

    nonisolated enum Failure: Error, Equatable {
        /// 서버 레코드가 다른 소유자의 것이다 — 덮어쓰지도 지우지도 않는다.
        case foreignRecord
        /// 올릴 레코드에 소유자가 없다(차례 도중 로그아웃) — 올리지 않는다(`DiverCardCloudSync.carriesOwner`).
        case ownerUnavailable
    }

    struct Environment {
        /// 파일이 있는가(읽을 수 있는지와 별개 — 잠긴 기기에서 `loadLocal`은 nil이어도 사진은 있다).
        var localExists: @MainActor () -> Bool
        var loadLocal: @MainActor () -> Data?
        /// 없을 때만 저장한다. 저장했으면 true.
        var saveLocalIfMissing: @MainActor (Data) -> Bool
        var isPending: @MainActor () -> Bool
        var markPending: @MainActor () -> Void
        var clearPending: @MainActor () -> Void
        var uploadedFingerprint: @MainActor () -> String?
        var setUploadedFingerprint: @MainActor (String?) -> Void
        var remoteOwner: @MainActor () async throws -> RemoteOwner
        var upload: @MainActor (Data) async throws -> Void
        var deleteRemote: @MainActor () async throws -> Void
        /// 이 계정의 사진 바이트. 없거나 다른 소유자면 nil.
        var fetchRemote: @MainActor () async throws -> Data?
    }

    /// 순수 결정 — 다음에 할 일. 로컬에 사진이 있으면 삭제 표시가 있든 없든 그 사진이 iCloud에 있어야 한다(표시가 있으면 새 사진이
    /// 앞선 삭제를 대신한다 — 같은 고정 이름을 덮어쓴다). 화면 진입에서는 이미 올린 사진이면 아무것도 하지 않는다. 로컬에 없고 표시가
    /// 있으면 지운다. 로컬에 없고 표시가 없으면 화면 진입에서만 내려받는다.
    nonisolated static func nextStep(trigger: Trigger, localExists: Bool, pending: Bool, localMatchesUploaded: Bool) -> Step {
        if localExists {
            if pending { return .upload }
            switch trigger {
            case .localChanged: return .upload
            case .screenOpened: return localMatchesUploaded ? .nothing : .upload
            }
        }
        if pending { return .delete }
        return trigger == .screenOpened ? .download : .nothing
    }

    /// 한 차례. 로컬에 없던 사진을 받아 저장했으면 true.
    static func run(_ trigger: Trigger, env: Environment, maxSteps: Int = 4) async throws -> Bool {
        for _ in 0..<maxSteps {
            let exists = env.localExists()
            let local = exists ? env.loadLocal() : nil
            let localFingerprint = local.map(DiverCardCloudUploadLedger.fingerprint(of:))
            let step = nextStep(trigger: trigger, localExists: exists, pending: env.isPending(),
                                localMatchesUploaded: localFingerprint != nil && localFingerprint == env.uploadedFingerprint())
            switch step {
            case .nothing:
                return false
            case .upload:
                // 파일은 있는데 읽지 못한다(잠김) — 다음에 다시 한다. 표시는 그대로.
                guard let data = local, let uploadedFingerprint = localFingerprint else { return false }
                guard try await env.remoteOwner() != .foreign else { throw Failure.foreignRecord }
                try await env.upload(data)
                env.setUploadedFingerprint(uploadedFingerprint)
                guard env.localExists() else {
                    // 올리는 사이에 지웠다 — 방금 올린 사본은 사용자가 지운 사진이다. 표시를 다시 걸고 지우러 간다.
                    env.markPending()
                    continue
                }
                if let now = env.loadLocal(), DiverCardCloudUploadLedger.fingerprint(of: now) == uploadedFingerprint {
                    env.clearPending()
                    return false
                }
                // 다른 사진으로 바뀌었다(또는 잠겨 읽지 못한다) — 표시를 둔 채 다음 단계에서 지금 사진을 올린다.
                continue
            case .delete:
                switch try await env.remoteOwner() {
                case .foreign: throw Failure.foreignRecord
                case .ours: try await env.deleteRemote()
                case .absent: break
                }
                guard !env.localExists() else { continue }   // 지우는 사이에 새 사진 — 표시를 둔 채 올린다.
                env.clearPending()
                env.setUploadedFingerprint(nil)
                return false
            case .download:
                guard let data = try await env.fetchRemote() else { return false }
                // 받는 사이에 이 면을 지웠다(사진을 넣었다가 지움) — 되살리지 않고 다음 단계에서 iCloud 사본을 지운다.
                guard !env.isPending() else { continue }
                guard env.saveLocalIfMissing(data) else { return false }
                env.setUploadedFingerprint(DiverCardCloudUploadLedger.fingerprint(of: data))
                return true
            }
        }
        return false
    }
}

// MARK: - Per-side queue

/// 2.2 cloudon 리뷰: 같은 면의 iCloud 작업을 도착 순서대로 **하나씩** 돌린다(앞 작업이 끝나야 다음이 시작한다). 면이 다르면 서로
/// 기다리지 않는다. 작업은 메인 액터에서 부르는 순간 줄에 들어간다 — 호출자는 `Task { … }` 안에서가 아니라 동기적으로 넣어야
/// 저장·삭제를 누른 순서가 곧 줄의 순서다.
final class DiverCardCloudQueue {
    static let shared = DiverCardCloudQueue()

    private var tails: [DiverCardPhotoSide: Task<Void, Never>] = [:]

    init() {}

    @discardableResult
    func enqueue<T: Sendable>(_ side: DiverCardPhotoSide, _ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = tails[side]
        let task = Task { @MainActor () -> T in
            await previous?.value
            return await work()
        }
        tails[side] = Task { @MainActor in _ = await task.value }
        return task
    }
}

// MARK: - View model hooks

/// 화면이 부르는 세 경로 — 게이트 + 데이터 접근(소유자 확정) + 다른 소유자 레코드 차단이 모두 된 때만 CloudKit에 간다.
/// (프로필 동기화의 captureDataWorkContext / cloudOwnerGateAllowsSync와 같은 조건 — 후자는 private이라 같은 판정을 직접 읽는다.)
extension iPhoneDiveViewModel {
    var diverCardCloudSyncAllowed: Bool {
        DiverCardCloudSync.recordTypeDeployed && captureDataWorkContext() != nil && !AccountDataOwnership.rejectedForeignCloudRecord
    }

    func syncDiverCardPhotoToCloud(_ side: DiverCardPhotoSide) {
        // 2.2 cloudon 리뷰: 삭제 표시는 여기서 지우지 않는다 — 올리기가 되기 전이고 가드도 통과하기 전이다. 표시는 iCloud 사본이
        //   이 사진으로 바뀐 것을 확인한 뒤에만 지운다(DiverCardCloudReconciler). 지금 못 올리면 카드 화면을 다시 열 때 올린다.
        guard diverCardCloudSyncAllowed else { return }
        CloudKitManager.shared.enqueueDiverCardPhotoSync(side)
    }

    func deleteDiverCardPhotoFromCloud(_ side: DiverCardPhotoSide) {
        // 2.2 cloudon: 먼저 표시한다 — 지금 지우지 못해도(오프라인·백업 꺼짐) 다음 화면 진입의 복원이 이 면을 되살리지 않는다.
        if DiverCardCloudSync.recordTypeDeployed { DiverCardCloudDeletionLedger.markPending(side) }
        guard diverCardCloudSyncAllowed else { return }
        CloudKitManager.shared.enqueueDiverCardPhotoSync(side)
    }

    /// 카드 화면을 열 때 — 로컬에 없는 면을 iCloud 자산에서 되살리고, 지운 면의 iCloud 사본을 지우고, 올린 적 없는 면을 올린다.
    /// 하나라도 되살렸으면 true(화면이 다시 읽는다).
    func reconcileDiverCardPhotosWithCloud() async -> Bool {
        guard diverCardCloudSyncAllowed else { return false }
        return await CloudKitManager.shared.reconcileDiverCardPhotosOnScreenOpen()
    }
}

#endif
