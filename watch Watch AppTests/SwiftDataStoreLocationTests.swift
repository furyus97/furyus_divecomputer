//
//  SwiftDataStoreLocationTests.swift
//  watch Watch AppTests
//
//  v2.2 lane E — App Group을 추가해도 워치 다이브 로그(SwiftData)는 **예전 자리**에서 열려야 한다.
//
//  SwiftData의 기본 ModelConfiguration은 groupContainer: .automatic이라, entitlements에 App Group이 생기면 스토어를
//  그룹 컨테이너에 연다. 컴플리케이션용 App Group을 넣은 첫 빌드가 시뮬레이터에서 정확히 그렇게 됐다 — 그룹 경로
//  default.store가 'Sandbox access to file-write-create denied'로 열리지 않았고, watchApp의 catch가
//  quarantineCorruptStore()로 **멀쩡한 기존 스토어를 corrupt 백업으로 옮겼다**. 실기기에서는 그룹 경로가 열리면
//  빈 스토어가 생겨 업데이트 직후 로그북이 비어 보이고, 안 열리면 위와 같이 격리된다. 둘 다 사용자 입장에선 로그 유실이다.
//
//  고정: (1) 디스크 스토어 두 곳(정상·재생성)이 모두 groupContainer: .none 구성을 쓴다, (2) 그 구성의 URL이
//  격리 함수가 보는 Application Support/default.store와 같다(= App Group 추가 전 기본 위치).
//

import XCTest
import SwiftData
@testable import watch_Watch_App

final class SwiftDataStoreLocationTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testDiskStoresArePinnedOutsideTheAppGroup() throws {
        let src = compact(try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App/watchApp.swift"),
                                     encoding: .utf8))
        XCTAssertTrue(src.contains("let onDisk = ModelConfiguration(groupContainer: .none)"),
                      "디스크 스토어 구성이 App Group 밖으로 고정돼 있지 않다")
        XCTAssertEqual(src.components(separatedBy: "ModelContainer(for: DiveLogRecord.self, configurations: onDisk)").count - 1, 2,
                       "정상 오픈과 격리 후 재생성 둘 다 같은 고정 구성을 써야 한다")
        XCTAssertFalse(src.contains("ModelContainer(for: DiveLogRecord.self)"),
                       "구성 없는 ModelContainer(for:)는 groupContainer: .automatic — App Group 컨테이너를 연다")
    }

    func testPinnedStoreURLIsTheLegacyApplicationSupportLocation() throws {
        let url = ModelConfiguration(groupContainer: .none).url
        let appSupport = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        XCTAssertEqual(url.standardizedFileURL.path,
                       appSupport.appendingPathComponent("default.store").standardizedFileURL.path,
                       "고정 구성의 스토어가 기존 위치(격리 함수가 보는 경로)와 다르다")
        XCTAssertFalse(url.path.contains("/AppGroup/"), "스토어가 App Group 컨테이너에 있다")
    }
}
