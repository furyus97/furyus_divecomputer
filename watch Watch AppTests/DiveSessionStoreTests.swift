//
//  DiveSessionStoreTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 다이브 세션 영속 키의 단일 소스 잠금.
//
//  이번 세션에만 키 이름 불일치로 실제 버그가 둘 나왔다:
//   · 퍼지 목록이 "tissuesPN2"를 지웠는데 실제 키는 "tissuesPN2JSON" → 조직이 안 지워짐
//   · 퍼지 목록의 No-Fly 키 3개가 전부 실존하지 않는 이름 → 남의 기기 비행금지 이력이 살아남아
//     48h 반복 판정을 오염시킴(비보수 방향)
//  둘 다 "손으로 나열한 목록이 선언과 어긋난" 같은 부류다. 여기서 그 부류를 봉인한다.
//

import XCTest
@testable import watch_Watch_App

final class DiveSessionStoreTests: XCTestCase {

    /// 저장 키 문자열은 **절대** 바뀌면 안 된다 — 바뀌면 기존 사용자의 조직 분압과
    /// 비행금지 시간이 유실되고, 그 방향은 비보수(no-fly 소실)다.
    func testKeyStringsAreFrozen() {
        // @AppStorage 시절과 글자 하나까지 같아야 한다.
        XCTAssertEqual(DiveSessionStore.Key.decoViolationUntilTimestamp.rawValue, "decoViolationUntilTimestamp")
        XCTAssertEqual(DiveSessionStore.Key.lastSessionJSON.rawValue, "lastSessionJSON")
        XCTAssertEqual(DiveSessionStore.Key.noFlyUntilTimestamp.rawValue, "noFlyUntilTimestamp")
        XCTAssertEqual(DiveSessionStore.Key.tissuesPN2JSON.rawValue, "tissuesPN2JSON")
        XCTAssertEqual(DiveSessionStore.Key.tissuesPN2SavedAt.rawValue, "tissuesPN2SavedAt")
        XCTAssertEqual(DiveSessionStore.Key.decoWasRequired.rawValue, "diveSession.decoWasRequired")
        XCTAssertEqual(DiveSessionStore.Key.gfAnchorDepthM.rawValue, "diveSession.gfAnchorDepthM")
        XCTAssertEqual(DiveSessionStore.Key.surfacePressureBar.rawValue, "diveSession.surfacePressureBar")
    }

    func testAllKeysAreUniqueAndNonEmpty() {
        let all = DiveSessionStore.allKeyStrings
        XCTAssertEqual(Set(all).count, all.count, "중복된 키가 있다")
        XCTAssertFalse(all.contains(where: \.isEmpty), "빈 키 문자열이 있다")
    }

    /// 접근자가 실제로 그 키를 읽고 쓰는지 — 접근자와 키가 어긋나면 조용히 값이 사라진다.
    func testAccessorsReadAndWriteTheDeclaredKeys() {
        let d = UserDefaults.standard
        let saved = (
            d.object(forKey: "noFlyUntilTimestamp"),
            d.object(forKey: "tissuesPN2JSON"),
            d.object(forKey: "decoViolationUntilTimestamp"),
            d.object(forKey: "lastSessionJSON")
        )
        defer {
            // 테스트가 실사용 값을 훼손하지 않도록 원복
            saved.0 == nil ? d.removeObject(forKey: "noFlyUntilTimestamp") : d.set(saved.0, forKey: "noFlyUntilTimestamp")
            saved.1 == nil ? d.removeObject(forKey: "tissuesPN2JSON") : d.set(saved.1, forKey: "tissuesPN2JSON")
            saved.2 == nil ? d.removeObject(forKey: "decoViolationUntilTimestamp") : d.set(saved.2, forKey: "decoViolationUntilTimestamp")
            saved.3 == nil ? d.removeObject(forKey: "lastSessionJSON") : d.set(saved.3, forKey: "lastSessionJSON")
        }

        DiveSessionStore.noFlyUntilTimestamp = 1234.5
        XCTAssertEqual(d.double(forKey: "noFlyUntilTimestamp"), 1234.5, accuracy: 1e-9)
        XCTAssertEqual(DiveSessionStore.noFlyUntilTimestamp, 1234.5, accuracy: 1e-9)

        DiveSessionStore.tissuesPN2JSON = "[0.74]"
        XCTAssertEqual(d.string(forKey: "tissuesPN2JSON"), "[0.74]")

        DiveSessionStore.decoViolationUntilTimestamp = 99
        XCTAssertEqual(d.double(forKey: "decoViolationUntilTimestamp"), 99, accuracy: 1e-9)

        DiveSessionStore.lastSessionJSON = "{}"
        XCTAssertEqual(d.string(forKey: "lastSessionJSON"), "{}")
    }

    func testMissingKeysReturnTheSameDefaultsAsAppStorageDid() {
        let d = UserDefaults.standard
        let savedNoFly = d.object(forKey: "noFlyUntilTimestamp")
        let savedJSON = d.object(forKey: "tissuesPN2JSON")
        defer {
            savedNoFly == nil ? d.removeObject(forKey: "noFlyUntilTimestamp") : d.set(savedNoFly, forKey: "noFlyUntilTimestamp")
            savedJSON == nil ? d.removeObject(forKey: "tissuesPN2JSON") : d.set(savedJSON, forKey: "tissuesPN2JSON")
        }
        d.removeObject(forKey: "noFlyUntilTimestamp")
        d.removeObject(forKey: "tissuesPN2JSON")
        // @AppStorage 기본값은 각각 0 / "" 였다.
        XCTAssertEqual(DiveSessionStore.noFlyUntilTimestamp, 0, accuracy: 1e-12)
        XCTAssertEqual(DiveSessionStore.tissuesPN2JSON, "")
    }

    /// 초기화 목록이 선언된 키를 전부 포함하는지 — 손으로 나열하던 시절의 버그 재발 방지.
    func testWipeAndPurgeListsCoverEveryDeclaredKey() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        for path in ["watch Watch App/WatchConnectivityManager.swift",
                     "watch Watch App/WatchSettingsManager.swift"] {
            let src = try String(contentsOf: repoRoot.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(src.contains("DiveSessionStore.allKeyStrings"),
                          "\(path)가 세션 키를 단일 소스에서 가져오지 않는다 — "
                          + "손으로 나열하면 키를 추가할 때 빠뜨린다(이번 세션에 두 번 발생)")
        }
    }
}
