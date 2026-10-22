//
//  DiverCardCloudReconcilerTests.swift
//  DiveComputerTests
//
//  2.2 cloudon 리뷰 — 게이트를 켠 뒤 처음 도는 다이버 카드 사진 iCloud 경로. 리뷰가 찾은 두 결함을 실제 코드(DiverCardCloudReconciler ·
//  DiverCardCloudQueue)에 가짜 저장소·네트워크를 넘겨 돌린다(CloudKit에는 가지 않는다).
//   (a) 오프라인·백업 꺼짐에서 사진을 지운 뒤 새 사진을 넣으면, 첫 판은 업로드가 되기 전에 삭제 표시를 지웠다 — iCloud에는 지운
//       사진이 남고 표시는 없어, 백업 없이 설정한 새 iPhone(또는 로컬을 잃은 기기)이 그 사진을 내려받았다.
//   (b) 사진을 넣자마자 지우면, 삭제의 완료가 아직 올라가는 저장을 앞질러 표시를 지웠다 — 저장이 도착한 뒤 같은 기기의 다음 화면
//       진입이 지운 사진을 되살렸다.
//  그리고 미업로드(게이트 전·백업 꺼짐·오프라인에 저장한 사진이 영영 올라가지 않던 것)와 다른 소유자 레코드 보호.
//
//   R1  순수 결정 nextStep — 16행 전체 표.
//   R2  올린 사진 지문 장부: 키·형식, 읽지 못하는 값은 '올린 적 없음', 빈 장부는 키를 지운다, 지문은 SHA-256.
//   R3  한 차례의 순서들(가짜 환경): (a)·(b) 변형, 올리는 중·지우는 중·받는 중의 사용자 동작, 잠긴 파일, 실패, 다른 소유자.
//   R4  면별 줄: 같은 면은 앞 작업이 끝나야 다음이 시작하고, 다른 면은 기다리지 않는다 — (b)를 실제 줄로 돌린다.
//   R5  배선(주석을 뺀 소스): 뷰모델 훅은 줄에 동기적으로 넣고 표시를 풀지 않는다, 실제 Environment의 각 칸, 화면 진입은 항상 맞춘다.
//   R6  isOwnRecord — 소유자 필드만 받은 레코드로도 판정하고, 다른 소유자·다른 타입은 아니다.
//   R7  (후속) 줄에서 기다린 차례는 시작할 때 소유자를 다시 보고, 소유자 필드 없는 카드 사진 레코드는 올리지 않는다.
//

import XCTest
import CloudKit
@testable import DiveComputer

/// 한 면의 로컬 사진 · 삭제 표시 · 지문 · iCloud 레코드를 흉내 낸다.
@MainActor
private final class FakeCardSide {
    typealias Owner = DiverCardCloudReconciler.RemoteOwner

    var local: Data?
    var localReadable = true
    var pending = false
    var fingerprint: String?
    var remote: (data: Data, owner: Owner)?
    var online = true

    var ownerChecks = 0
    var uploads: [Data] = []
    var deletes = 0
    var fetches = 0

    /// 올리기·지우기·받기가 '진행 중'일 때 한 번 끼어드는 사용자 동작(그 await 안에서, 결과가 도착하기 전에).
    var duringUpload: (@MainActor () -> Void)?
    var duringDelete: (@MainActor () -> Void)?
    var duringFetch: (@MainActor () -> Void)?

    /// true면 올리기가 release()까지 멈춘다(줄 검사용).
    var holdUploads = false
    private(set) var heldUpload: CheckedContinuation<Void, Never>?

    struct Offline: Error {}

    func release() {
        let c = heldUpload
        heldUpload = nil
        c?.resume()
    }

    /// 사용자가 이 면의 사진을 지웠다(화면 — 로컬 삭제 성공 뒤 표시).
    func userDeletes() { local = nil; pending = true }
    /// 사용자가 새 사진을 저장했다(표시는 건드리지 않는다 — 고친 뷰모델 훅과 같다).
    func userSaves(_ data: Data) { local = data }

    var env: DiverCardCloudReconciler.Environment {
        DiverCardCloudReconciler.Environment(
            localExists: { self.local != nil },
            loadLocal: { self.localReadable ? self.local : nil },
            saveLocalIfMissing: { data in
                guard self.local == nil else { return false }
                self.local = data
                return true
            },
            isPending: { self.pending },
            markPending: { self.pending = true },
            clearPending: { self.pending = false },
            uploadedFingerprint: { self.fingerprint },
            setUploadedFingerprint: { self.fingerprint = $0 },
            remoteOwner: {
                guard self.online else { throw Offline() }
                self.ownerChecks += 1
                return self.remote?.owner ?? .absent
            },
            upload: { data in
                guard self.online else { throw Offline() }
                if self.holdUploads { await withCheckedContinuation { self.heldUpload = $0 } }
                let hook = self.duringUpload
                self.duringUpload = nil
                hook?()
                self.uploads.append(data)
                self.remote = (data, .ours)
            },
            deleteRemote: {
                guard self.online else { throw Offline() }
                let hook = self.duringDelete
                self.duringDelete = nil
                hook?()
                self.deletes += 1
                self.remote = nil
            },
            fetchRemote: {
                guard self.online else { throw Offline() }
                self.fetches += 1
                let hook = self.duringFetch
                self.duringFetch = nil
                hook?()
                guard let r = self.remote, r.owner == .ours else { return nil }
                return r.data
            })
    }
}

/// 줄 검사의 기록(탈출 클로저가 지역 변수를 바꾸지 않게 참조형으로).
@MainActor
private final class EventLog {
    var entries: [String] = []
    func append(_ s: String) { entries.append(s) }
    func contains(_ s: String) -> Bool { entries.contains(s) }
}

@MainActor
final class DiverCardCloudReconcilerTests: XCTestCase {

    private let a = Data("photo-A".utf8)
    private let b = Data("photo-B".utf8)
    private let c = Data("photo-C".utf8)

    private func fp(_ d: Data) -> String { DiverCardCloudUploadLedger.fingerprint(of: d) }

    // MARK: - Source helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8)
    }

    /// 한 줄의 코드 부분 — 문자열 밖의 `//`부터 줄 끝을 버린다.
    private static func codePart(of line: String) -> String {
        var inString = false, escaped = false, out = ""
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                if ch == "/", i + 1 < chars.count, chars[i + 1] == "/" { break }
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    /// 주석(주석 줄, 줄 끝 주석)을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map(Self.codePart(of:))
            .joined(separator: " ")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private func count(_ needle: String, in s: String) -> Int { s.components(separatedBy: needle).count - 1 }

    // MARK: - R1 pure decision

    func testR1_nextStepCoversEveryInput() {
        typealias R = DiverCardCloudReconciler
        let table: [(R.Trigger, Bool, Bool, Bool, R.Step)] = [
            // trigger       exists pending matches  → step
            (.localChanged, true, true, true, .upload),     // 새 사진이 앞선 삭제를 대신한다 — 같은 이름을 덮어쓴다
            (.localChanged, true, true, false, .upload),
            (.localChanged, true, false, true, .upload),    // 저장했다 — 같은 지문이어도 올린다(서버 사본이 없을 수 있다)
            (.localChanged, true, false, false, .upload),
            (.localChanged, false, true, true, .delete),
            (.localChanged, false, true, false, .delete),
            (.localChanged, false, false, true, .nothing),  // 저장 경로는 내려받지 않는다
            (.localChanged, false, false, false, .nothing),
            (.screenOpened, true, true, true, .upload),     // 표시가 있으면 지문이 같아도 올린다 — 옛 사본을 덮는다
            (.screenOpened, true, true, false, .upload),
            (.screenOpened, true, false, true, .nothing),   // 이미 올린 사진 — 다른 기기의 변경을 덮지 않는다
            (.screenOpened, true, false, false, .upload),   // 올린 적 없는 사진(게이트 전·백업 꺼짐·오프라인)
            (.screenOpened, false, true, true, .delete),
            (.screenOpened, false, true, false, .delete),
            (.screenOpened, false, false, true, .download),
            (.screenOpened, false, false, false, .download),
        ]
        XCTAssertEqual(table.count, 16)
        for (trigger, exists, pending, matches, expected) in table {
            XCTAssertEqual(R.nextStep(trigger: trigger, localExists: exists, pending: pending, localMatchesUploaded: matches), expected,
                           "trigger=\(trigger) exists=\(exists) pending=\(pending) matches=\(matches)")
        }
    }

    // MARK: - R2 upload ledger

    func testR2_uploadLedgerReadsUnknownValuesAsNeverUploadedAndLeavesNoTrace() throws {
        let name = "DiverCardCloudReconcilerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        typealias L = DiverCardCloudUploadLedger

        XCTAssertEqual(L.key, "diverCard.cloudUploadedFingerprint.v1")
        XCTAssertEqual(L.allKeys, [L.key])
        XCTAssertEqual(L.fingerprint(of: Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 16진")
        XCTAssertEqual(L.fingerprints(defaults: defaults), [:])
        L.set("f1", for: .front, defaults: defaults)
        L.set("b1", for: .back, defaults: defaults)
        XCTAssertEqual(defaults.dictionary(forKey: L.key) as? [String: String], ["front": "f1", "back": "b1"], "면 원시값 → 지문 사전")
        XCTAssertEqual(L.fingerprint(for: .front, defaults: defaults), "f1")
        L.set(nil, for: .front, defaults: defaults)
        XCTAssertNil(L.fingerprint(for: .front, defaults: defaults))
        L.set(nil, for: .back, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: L.key), "빈 장부는 흔적을 남기지 않는다")

        // 읽지 못하는 값 — 던지지 않고 '올린 적 없음'(결과는 한 번 더 올리는 것뿐이다).
        defaults.set(["front": "ok", "back": 3, "sideways": "x", "": ""] as [String: Any], forKey: L.key)
        XCTAssertEqual(L.fingerprints(defaults: defaults), [.front: "ok"])
        defaults.set(["front": ""], forKey: L.key)
        XCTAssertEqual(L.fingerprints(defaults: defaults), [:])
        defaults.set(["front", "back"], forKey: L.key)
        XCTAssertEqual(L.fingerprints(defaults: defaults), [:])
        defaults.set("front", forKey: L.key)
        XCTAssertEqual(L.fingerprints(defaults: defaults), [:])
    }

    // MARK: - R3 sequences

    /// 리뷰 (a): 오프라인에서 지우고, 오프라인에서 새 사진을 넣고(올리지 못함), 온라인에서 화면을 연다.
    func testR3a_offlineDeleteThenAnUnsentNewPhotoKeepsTheMarkUntilTheNewPhotoReplacesTheCloudCopy() async throws {
        let side = FakeCardSide()
        side.local = a; side.remote = (a, .ours); side.fingerprint = fp(a)

        side.online = false
        side.userDeletes()
        do { _ = try await DiverCardCloudReconciler.run(.localChanged, env: side.env); XCTFail("오프라인이 성공했다") } catch {}
        XCTAssertTrue(side.pending)
        side.userSaves(b)
        do { _ = try await DiverCardCloudReconciler.run(.localChanged, env: side.env); XCTFail("오프라인이 성공했다") } catch {}
        XCTAssertTrue(side.pending, "올리지 못한 새 사진이 표시를 풀었다 — iCloud에는 지운 사진 A가 남는다")
        XCTAssertEqual(side.remote?.data, a, "전제: iCloud에는 아직 지운 사진이 있다")

        side.online = true
        let restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(restored)
        XCTAssertEqual(side.remote?.data, b, "화면 진입이 새 사진으로 옛 사본을 덮는다")
        XCTAssertFalse(side.pending, "덮인 것을 확인한 뒤에야 표시를 푼다")
        XCTAssertEqual(side.fingerprint, fp(b))
        XCTAssertEqual(side.local, b)
        XCTAssertEqual(side.fetches, 0, "로컬에 사진이 있는 면은 내려받지 않는다")
    }

    /// 같은 경우에서 새 사진 없이 — 온라인이 되면 iCloud 사본을 지우고, 그 뒤의 화면 진입은 아무것도 되살리지 않는다.
    func testR3a_anOfflineDeletionIsCompletedLaterAndNothingComesBack() async throws {
        let side = FakeCardSide()
        side.local = a; side.remote = (a, .ours); side.fingerprint = fp(a)
        side.online = false
        side.userDeletes()
        do { _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env); XCTFail() } catch {}
        XCTAssertNil(side.local, "오프라인 화면 진입이 지운 사진을 되살렸다")

        side.online = true
        var restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(restored)
        XCTAssertNil(side.remote); XCTAssertFalse(side.pending); XCTAssertNil(side.fingerprint)
        XCTAssertEqual(side.fetches, 0, "표시가 있는 면을 내려받으러 갔다")
        restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(restored); XCTAssertNil(side.local)
    }

    /// 올리는 사이에 지웠다 — 방금 올린 사본은 지운 사진이다. 표시를 다시 걸고 그 사본을 지운다.
    func testR3b_aPhotoDeletedWhileItsUploadIsInFlightIsRemovedFromTheCloudAgain() async throws {
        let side = FakeCardSide()
        side.local = a
        side.duringUpload = { side.userDeletes() }
        let restored = try await DiverCardCloudReconciler.run(.localChanged, env: side.env)
        XCTAssertFalse(restored)
        XCTAssertEqual(side.uploads, [a], "전제: 지운 사진이 올라갔다")
        XCTAssertNil(side.remote, "올라간 지운 사진을 지우지 않았다 — 다음 화면 진입이 되살린다")
        XCTAssertEqual(side.deletes, 1)
        XCTAssertFalse(side.pending)
        XCTAssertNil(side.local)
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertNil(side.local, "지운 사진이 되살아났다")
    }

    /// 같은 경우에서 지운 뒤 지우기가 실패하면 — 표시가 걸린 채 끝나고, 다음 화면 진입이 마저 지운다.
    func testR3b_whenTheFollowUpDeleteFailsTheMarkStaysAndTheNextVisitFinishesIt() async throws {
        let side = FakeCardSide()
        side.local = a
        side.duringUpload = { side.userDeletes(); side.online = false }
        do { _ = try await DiverCardCloudReconciler.run(.localChanged, env: side.env); XCTFail() } catch {}
        XCTAssertEqual(side.remote?.data, a)
        XCTAssertTrue(side.pending, "지우지 못했는데 표시가 없다 — 지운 사진이 되살아난다")
        side.online = true
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertNil(side.remote); XCTAssertFalse(side.pending); XCTAssertNil(side.local)
    }

    /// 올리는 사이에 다른 사진으로 바꿨다 — 표시가 있으면 두고, 지금 사진을 올린 뒤에 푼다.
    func testR3b_aPhotoReplacedWhileItsUploadIsInFlightIsUploadedBeforeTheMarkClears() async throws {
        let side = FakeCardSide()
        side.local = a
        side.pending = true     // 앞서 지운 사진이 있었다
        side.duringUpload = { side.userSaves(self.b) }
        _ = try await DiverCardCloudReconciler.run(.localChanged, env: side.env)
        XCTAssertEqual(side.uploads, [a, b])
        XCTAssertEqual(side.remote?.data, b)
        XCTAssertFalse(side.pending)
        XCTAssertEqual(side.fingerprint, fp(b))

        // 같은 경우에서 두 번째 올리기가 실패하면 표시가 남는다.
        let other = FakeCardSide()
        other.local = a; other.pending = true
        other.duringUpload = { other.userSaves(self.b); other.online = false }
        do { _ = try await DiverCardCloudReconciler.run(.localChanged, env: other.env); XCTFail() } catch {}
        XCTAssertEqual(other.remote?.data, a)
        XCTAssertTrue(other.pending, "iCloud에는 지운 사진의 자리에 A가 있고 로컬은 B — 표시를 풀면 안 된다")
    }

    /// 지우는 사이에 새 사진을 넣었다 — 표시를 둔 채 그 사진을 올리고, 올린 뒤에 푼다.
    func testR3_aNewPhotoSavedWhileTheDeleteIsInFlightIsUploadedAndOnlyThenClearsTheMark() async throws {
        let side = FakeCardSide()
        side.local = nil; side.pending = true; side.remote = (a, .ours)
        side.duringDelete = { side.userSaves(self.b) }
        _ = try await DiverCardCloudReconciler.run(.localChanged, env: side.env)
        XCTAssertEqual(side.deletes, 1)
        XCTAssertEqual(side.remote?.data, b)
        XCTAssertFalse(side.pending)
        XCTAssertEqual(side.fingerprint, fp(b))
    }

    /// 받는 사이에 그 면에 사진을 넣었다가 지웠다 — 받은 사진으로 되살리지 않고 iCloud 사본을 지운다.
    func testR3_aSideDeletedWhileItsDownloadIsInFlightIsNotRestored() async throws {
        let side = FakeCardSide()
        side.remote = (a, .ours)
        side.duringFetch = { side.userSaves(self.b); side.userDeletes() }
        let restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(restored)
        XCTAssertNil(side.local, "받는 사이에 지운 면을 되살렸다")
        XCTAssertNil(side.remote)
        XCTAssertFalse(side.pending)
    }

    /// 미업로드: 올린 적 없는 사진은 화면 진입에서 한 번 올라가고, 같은 사진은 다시 올리지 않는다. 바이트가 바뀌면(재압축) 한 번 더.
    func testR3_aNeverUploadedPhotoGoesUpOnceOnScreenOpenAndTheSamePhotoIsNotResent() async throws {
        let side = FakeCardSide()
        side.local = a
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertEqual(side.uploads, [a], "게이트 전·백업 꺼짐·오프라인에 저장한 사진이 올라가지 않는다")
        XCTAssertEqual(side.fingerprint, fp(a))
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertEqual(side.uploads, [a], "같은 사진을 화면을 열 때마다 올린다")
        side.local = b
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertEqual(side.uploads, [a, b])

        // 다른 기기가 iCloud 사본을 바꿨거나 지웠다 — 이 기기의 이미 올린 사진으로 되돌리지 않는다.
        side.remote = (c, .ours)
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertEqual(side.remote?.data, c, "다른 기기의 새 사진을 이 기기의 옛 사진으로 덮었다")
        side.remote = nil
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertNil(side.remote, "다른 기기가 지운 사진을 되살려 올렸다")
    }

    /// 받은 사진은 '이미 올린 것'으로 기억한다 — 다음 화면 진입이 같은 사진을 다시 올리지 않는다.
    func testR3_aDownloadedPhotoIsRememberedAsUploaded() async throws {
        let side = FakeCardSide()
        side.remote = (a, .ours)
        let restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertTrue(restored)
        XCTAssertEqual(side.local, a)
        XCTAssertEqual(side.fingerprint, fp(a))
        _ = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertEqual(side.uploads, [], "받은 사진을 되올렸다")
        // 로컬에 사진이 있으면 받지 않는다(덮어쓰지 않는다).
        side.remote = (b, .ours)
        let again = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(again); XCTAssertEqual(side.local, a)
    }

    /// 잠긴 기기: 파일은 있는데 읽지 못한다 — '지웠다'로 읽지 않고, 아무것도 올리거나 지우지 않고, 표시를 그대로 둔다.
    func testR3_anUnreadableLockedFileIsNeitherUploadedNorTreatedAsDeleted() async throws {
        let side = FakeCardSide()
        side.local = a; side.localReadable = false; side.pending = true; side.remote = (c, .ours)
        for trigger in [DiverCardCloudReconciler.Trigger.localChanged, .screenOpened] {
            let restored = try await DiverCardCloudReconciler.run(trigger, env: side.env)
            XCTAssertFalse(restored)
        }
        XCTAssertEqual(side.uploads, []); XCTAssertEqual(side.deletes, 0); XCTAssertEqual(side.fetches, 0)
        XCTAssertTrue(side.pending)
        XCTAssertEqual(side.remote?.data, c)

        // 올린 직후 잠겨 다시 읽지 못하면 — 표시를 풀지 않는다(같은 사진인지 모른다).
        let other = FakeCardSide()
        other.local = a; other.pending = true
        other.duringUpload = { other.localReadable = false }
        _ = try await DiverCardCloudReconciler.run(.localChanged, env: other.env)
        XCTAssertEqual(other.uploads, [a])
        XCTAssertTrue(other.pending)
        XCTAssertEqual(other.remote?.data, a)
    }

    /// 다른 소유자의 레코드는 덮어쓰지도 지우지도 받지도 않는다. 표시는 그대로.
    func testR3_aForeignOwnersRecordIsNeverOverwrittenDeletedOrRestored() async throws {
        let up = FakeCardSide()
        up.local = a; up.remote = (c, .foreign)
        do {
            _ = try await DiverCardCloudReconciler.run(.localChanged, env: up.env)
            XCTFail("다른 소유자의 레코드를 덮어썼다")
        } catch let failure as DiverCardCloudReconciler.Failure {
            XCTAssertEqual(failure, .foreignRecord)
        }
        XCTAssertEqual(up.uploads, []); XCTAssertEqual(up.remote?.data, c)

        let del = FakeCardSide()
        del.pending = true; del.remote = (c, .foreign)
        do { _ = try await DiverCardCloudReconciler.run(.screenOpened, env: del.env); XCTFail("다른 소유자의 레코드를 지웠다") } catch {}
        XCTAssertEqual(del.deletes, 0); XCTAssertEqual(del.remote?.data, c); XCTAssertTrue(del.pending)

        let down = FakeCardSide()
        down.remote = (c, .foreign)
        let restored = try await DiverCardCloudReconciler.run(.screenOpened, env: down.env)
        XCTAssertFalse(restored); XCTAssertNil(down.local)
    }

    /// 실패(오프라인)는 표시와 지문을 바꾸지 않는다.
    func testR3_aFailedTurnChangesNeitherTheMarkNorTheFingerprint() async throws {
        let cases: [(Bool, Data?)] = [(true, b), (true, nil), (false, b)]
        for (pending, local) in cases {
            let side = FakeCardSide()
            side.pending = pending; side.local = local; side.fingerprint = "old"; side.remote = (a, .ours)
            side.online = false
            for trigger in [DiverCardCloudReconciler.Trigger.localChanged, .screenOpened] {
                do { _ = try await DiverCardCloudReconciler.run(trigger, env: side.env) } catch {}
            }
            XCTAssertEqual(side.pending, pending, "pending=\(pending) local=\(String(describing: local))")
            XCTAssertEqual(side.fingerprint, "old")
            XCTAssertEqual(side.remote?.data, a)
        }
    }

    // MARK: - R4 per-side queue

    /// 리뷰 (b)를 실제 줄로: 올리기가 멈춰 있는 동안 사용자가 사진을 지우고 그 면의 차례를 하나 더 넣는다. 두 번째 차례는 첫 차례가
    /// 끝날 때까지 시작하지 않고, 끝난 뒤 iCloud에는 아무것도 남지 않으며 다음 화면 진입도 되살리지 않는다.
    func testR4_aDeleteQueuedBehindAnInFlightUploadNeverOvertakesIt() async throws {
        let queue = DiverCardCloudQueue()
        let side = FakeCardSide()
        side.local = a
        side.holdUploads = true

        let log = EventLog()
        let first = queue.enqueue(.front) { () -> Bool in
            log.append("first-start")
            let r = (try? await DiverCardCloudReconciler.run(.localChanged, env: side.env)) ?? false
            log.append("first-end")
            return r
        }
        for _ in 0..<200 where side.heldUpload == nil { await Task.yield() }
        XCTAssertNotNil(side.heldUpload, "전제: 첫 차례의 올리기가 멈춰 있다")

        side.holdUploads = false
        side.userDeletes()
        let second = queue.enqueue(.front) { () -> Bool in
            log.append("second-start")
            return (try? await DiverCardCloudReconciler.run(.localChanged, env: side.env)) ?? false
        }
        // 다른 면은 기다리지 않는다.
        let otherSide = queue.enqueue(.back) { () -> Bool in log.append("back"); return true }
        let backDone = await otherSide.value
        XCTAssertTrue(backDone)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(log.contains("second-start"), "같은 면의 두 번째 차례가 첫 차례를 앞질렀다: \(log.entries)")
        XCTAssertTrue(log.contains("back"), "다른 면이 같은 줄에서 기다렸다")

        side.release()
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(log.entries.filter { $0 != "back" }, ["first-start", "first-end", "second-start"])
        XCTAssertNil(side.remote, "지운 사진이 iCloud에 남았다")
        XCTAssertFalse(side.pending)
        let restored = try await DiverCardCloudReconciler.run(.screenOpened, env: side.env)
        XCTAssertFalse(restored)
        XCTAssertNil(side.local, "같은 기기의 다음 화면 진입이 지운 사진을 되살렸다")
    }

    // MARK: - R5 wiring

    func testR5_theViewModelHooksEnqueueSynchronouslyAndNeverClearTheMark() throws {
        let sync = compact(try source("DiveComputer/DiverCardCloudSync.swift"))
        let hooks = try slice(sync, from: "extension iPhoneDiveViewModel {", to: "#endif")
        XCTAssertTrue(hooks.contains(
            "func syncDiverCardPhotoToCloud(_ side: DiverCardPhotoSide) { guard diverCardCloudSyncAllowed else { return } CloudKitManager.shared.enqueueDiverCardPhotoSync(side) }"),
            "저장 훅은 가드 뒤에 줄에 넣기만 한다 — 표시를 풀거나 Task 안에서 넣으면(순서가 바뀐다) 안 된다")
        XCTAssertTrue(hooks.contains(
            "func deleteDiverCardPhotoFromCloud(_ side: DiverCardPhotoSide) { if DiverCardCloudSync.recordTypeDeployed { DiverCardCloudDeletionLedger.markPending(side) } guard diverCardCloudSyncAllowed else { return } CloudKitManager.shared.enqueueDiverCardPhotoSync(side) }"),
            "삭제 훅은 가드보다 먼저 표시한다")
        XCTAssertTrue(hooks.contains("return await CloudKitManager.shared.reconcileDiverCardPhotosOnScreenOpen()"))
        XCTAssertFalse(hooks.contains("Task {"), "훅이 Task 안에서 줄에 넣는다 — 누른 순서와 줄의 순서가 어긋날 수 있다")

        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        XCTAssertTrue(view.contains("photos = await Self.loadPhotosAfterMaintenance() if await viewModel.reconcileDiverCardPhotosWithCloud() { photos = await Self.loadPhotosAfterMaintenance() }"),
                      "카드 화면은 두 면이 다 있어도 iCloud와 맞춘다 — 올린 적 없는 사진이 올라가는 곳이다")
        XCTAssertFalse(view.contains("photos.count < DiverCardPhotoSide.allCases.count"))
    }

    func testR5_everyCloudTurnRunsInTheQueueAndTheEnvironmentIsTheRealStores() throws {
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let card = try slice(manager, from: "extension CloudKitManager { @discardableResult func enqueueDiverCardPhotoSync(", to: "#endif")

        // 한 차례(syncDiverCardPhotoThrowing)는 줄 안에서만 부른다 — 저장·삭제 한 곳, 화면 진입 한 곳.
        XCTAssertEqual(count("syncDiverCardPhotoThrowing(side, trigger:", in: card), 2)
        XCTAssertTrue(card.contains("DiverCardCloudQueue.shared.enqueue(side) { (try? await self.syncDiverCardPhotoThrowing(side, trigger: .localChanged)) ?? false }"))
        XCTAssertTrue(card.contains("DiverCardCloudQueue.shared.enqueue(side) { (try? await self.syncDiverCardPhotoThrowing(side, trigger: .screenOpened)) ?? false }"))
        XCTAssertEqual(count("syncDiverCardPhotoThrowing(", in: manager), 3, "선언 + 줄 안의 두 호출 밖에서 한 차례를 부른다")
        XCTAssertTrue(card.contains("return try await DiverCardCloudReconciler.run(trigger, env: diverCardCloudEnvironment(for: side))"))
        XCTAssertEqual(count("DiverCardCloudReconciler.run(", in: manager), 1)

        for wire in [
            "localExists: { DiverCardPhotoStore.exists(side) }",
            "loadLocal: { DiverCardPhotoStore.load(side) }",
            "saveLocalIfMissing: { (try? DiverCardPhotoStore.saveIfMissing($0, side: side)) == true }",
            "isPending: { DiverCardCloudDeletionLedger.isPending(side) }",
            "markPending: { DiverCardCloudDeletionLedger.markPending(side) }",
            "clearPending: { DiverCardCloudDeletionLedger.clear(side) }",
            "uploadedFingerprint: { DiverCardCloudUploadLedger.fingerprint(for: side) }",
            "setUploadedFingerprint: { DiverCardCloudUploadLedger.set($0, for: side) }",
            "remoteOwner: { try await self.diverCardRemoteOwnerThrowing(side) }",
            "upload: { try await self.uploadDiverCardPhotoThrowing($0, side: side) }",
            "deleteRemote: { try await self.deleteDiverCardPhotoRecordThrowing(side) }",
            "fetchRemote: { try await self.fetchDiverCardPhotoThrowing(side) }",
        ] {
            XCTAssertEqual(count(wire, in: card), 1, "실제 Environment의 칸이 다르다: \(wire)")
        }

        // 소유자 확인: 이 계정의 레코드면 ours, 아니면 foreign, 없으면 absent. 다른 오류는 던진다(표시를 바꾸지 않는다).
        let owner = try slice(card, from: "private func diverCardRemoteOwnerThrowing(", to: "private func uploadDiverCardPhotoThrowing(")
        XCTAssertTrue(owner.contains("case .success(let record)?: return DiverCardCloudSync.isOwnRecord(record) ? .ours : .foreign"))
        XCTAssertTrue(owner.contains("if let ck = error as? CKError, ck.code == .unknownItem { return .absent } throw error"))
        // 레코드를 만들지 못하면(게이트 닫힘) '올렸다'고 보고하지 않는다.
        let upload = try slice(card, from: "private func uploadDiverCardPhotoThrowing(", to: "private func deleteDiverCardPhotoRecordThrowing(")
        XCTAssertTrue(upload.contains("else { throw CloudSyncError.backupDisabled }"))
        XCTAssertFalse(upload.contains("else { return }"), "레코드가 없을 때 조용히 돌아가면 Reconciler가 성공으로 읽고 표시를 푼다")
    }

    // MARK: - R6 ownership

    func testR6_isOwnRecordAcceptsTheOwnerFieldAloneAndRejectsForeignOwnersAndOtherTypes() throws {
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
        let userID = "card-reconciler-owner"
        defaults.set(AuthManager.ownerToken(for: userID), forKey: AccountDataOwnership.localOwnerKey)
        XCTAssertEqual(AccountDataOwnership.authorize(userID: userID), .allowExisting)

        // desiredKeys로 소유자 필드만 받은 레코드 — 사진 자산이 없어도 판정한다.
        let ownerOnly = CKRecord(recordType: DiverCardCloudSync.recordType, recordID: DiverCardCloudSync.recordID(for: .front))
        ownerOnly[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: userID) as NSString
        XCTAssertTrue(DiverCardCloudSync.isOwnRecord(ownerOnly))

        let otherType = CKRecord(recordType: "UserProfile", recordID: DiverCardCloudSync.recordID(for: .front))
        otherType[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: userID) as NSString
        XCTAssertFalse(DiverCardCloudSync.isOwnRecord(otherType))

        let foreign = CKRecord(recordType: DiverCardCloudSync.recordType, recordID: DiverCardCloudSync.recordID(for: .back))
        foreign[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: "someone-else") as NSString
        XCTAssertFalse(DiverCardCloudSync.isOwnRecord(foreign))
        XCTAssertTrue(AccountDataOwnership.rejectedForeignCloudRecord, "다른 소유자를 본 세션은 카드 사진 동기화를 멈춘다(diverCardCloudSyncAllowed)")
    }

    // MARK: - R7 owner at turn time (2.2 cloudon 리뷰 후속)

    /// 줄에서 기다린 차례는 시작할 때 소유자를 다시 본다 — 로그아웃했거나 다른 소유자를 본 세션이면 아무것도 하지 않는다. 그리고 소유자
    /// 필드가 없는 카드 사진 레코드(차례 도중 로그아웃 — stamp가 필드를 비워 둔다)는 올릴 자격이 없다: 소유자 필드 없는 레코드는
    /// canDecode가 그 기기의 소유자에게 열어 주므로, 같은 iCloud를 쓰는 다른 앱 계정이 이 신분 문서 사진을 받게 된다.
    func testR7_theTurnOwnerAndTheUploadedRecordsOwnerFollowTheSessionsOwnership() throws {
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("card-turn-owner-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let userID = "card-turn-owner"
        defaults.set(AuthManager.ownerToken(for: userID), forKey: AccountDataOwnership.localOwnerKey)

        // 로그아웃 뒤(소유자 없음): 차례가 시작하지 않고, 만든 레코드에는 소유자가 없어 올릴 수 없다.
        AccountDataOwnership.deactivate()
        XCTAssertFalse(DiverCardCloudSync.turnOwnerReady, "로그아웃 뒤에 줄에서 깨어난 차례가 CloudKit에 간다")
        let ownerless = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: .front, fileURL: url, updatedAt: Date(), deployed: true))
        XCTAssertNil(ownerless[AccountDataOwnership.cloudOwnerField], "전제: 소유자가 없으면 stamp가 필드를 비워 둔다")
        XCTAssertFalse(DiverCardCloudSync.carriesOwner(ownerless), "소유자 없는 카드 사진을 올릴 수 있다고 판정했다")

        // 소유자 확정: 차례가 돌고, 레코드에 소유자가 찍힌다. 빈 문자열은 소유자가 아니다.
        XCTAssertEqual(AccountDataOwnership.authorize(userID: userID), .allowExisting)
        XCTAssertTrue(DiverCardCloudSync.turnOwnerReady)
        let owned = try XCTUnwrap(DiverCardCloudSync.makeRecord(side: .front, fileURL: url, updatedAt: Date(), deployed: true))
        XCTAssertTrue(DiverCardCloudSync.carriesOwner(owned))
        owned[AccountDataOwnership.cloudOwnerField] = "" as NSString
        XCTAssertFalse(DiverCardCloudSync.carriesOwner(owned))

        // 이 세션이 다른 소유자의 레코드를 봤다: 줄에 남은 차례도 멈춘다.
        let foreign = CKRecord(recordType: DiverCardCloudSync.recordType, recordID: DiverCardCloudSync.recordID(for: .back))
        foreign[AccountDataOwnership.cloudOwnerField] = AuthManager.ownerToken(for: "someone-else") as NSString
        XCTAssertFalse(DiverCardCloudSync.isOwnRecord(foreign))
        XCTAssertFalse(DiverCardCloudSync.turnOwnerReady, "다른 소유자를 본 세션에서 줄에 남은 차례가 CloudKit에 간다")
    }

    /// 배선(주석을 뺀 소스): 한 차례는 Reconciler를 돌리기 전에 소유자를 다시 보고, 올리기는 저장을 보내기 전에 레코드의 소유자를 본다.
    func testR7_theTurnAndTheUploadCheckTheOwnerBeforeTouchingCloudKit() throws {
        let manager = compact(try source("DiveComputer/CloudKitManager.swift"))
        let card = try slice(manager, from: "extension CloudKitManager { @discardableResult func enqueueDiverCardPhotoSync(", to: "#endif")

        let turn = try slice(card, from: "func syncDiverCardPhotoThrowing(", to: "func reconcileDiverCardPhotosOnScreenOpen(")
        let ownerGuard = try XCTUnwrap(turn.range(of: "guard DiverCardCloudSync.turnOwnerReady else { return false }"),
                                       "한 차례가 시작할 때 소유자를 다시 보지 않는다")
        let run = try XCTUnwrap(turn.range(of: "DiverCardCloudReconciler.run("))
        XCTAssertLessThan(ownerGuard.lowerBound, run.lowerBound, "소유자 확인이 Reconciler 뒤에 있다")

        let upload = try slice(card, from: "private func uploadDiverCardPhotoThrowing(", to: "private func deleteDiverCardPhotoRecordThrowing(")
        let carries = try XCTUnwrap(
            upload.range(of: "guard DiverCardCloudSync.carriesOwner(record) else { throw DiverCardCloudReconciler.Failure.ownerUnavailable }"),
            "소유자 없는 카드 사진 레코드를 올린다 — 실패는 던져야 표시·지문이 그대로 남는다")
        let save = try XCTUnwrap(upload.range(of: "privateDB.modifyRecords("))
        XCTAssertLessThan(carries.lowerBound, save.lowerBound, "레코드의 소유자 확인이 저장 뒤에 있다")
    }
}
