//
//  SafetyDisclaimerVersionParityTests.swift
//  DiveComputerTests
//
//  v1.1.7 (2026-09) — 안전 고지 버전의 두 소스가 어긋나지 않게 고정한다.
//
//  아이폰은 AppConfig.currentSafetyDisclaimerVersion으로, 워치는 FreediveSafetyNotice.currentVersion으로
//  같은 문서의 버전을 센다. AppConfig는 아이폰 타깃 전용 파일이라(워치가 가져가는 9개 파일 목록에 없다)
//  워치가 직접 참조할 수 없어 값이 미러돼 있다. 두 값이 어긋나면 한쪽 기기가 이미 동의한 사용자에게
//  다시 묻거나, 반대로 **새 경고를 보여주지 않은 채 통과**시킨다 — 후자가 이 테스트의 존재 이유다.
//
//  컴파일러가 잡을 수 없는 관계이므로 소스를 텍스트로 읽어 비교한다
//  (SurfacePressureOwnershipTests가 쓰는 것과 같은 방식).
//

import XCTest
@testable import DiveComputer

final class SafetyDisclaimerVersionParityTests: XCTestCase {

    /// 이 테스트 파일에서 리포지토리 루트를 거슬러 올라가 소스를 찾는다.
    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(
                atPath: url.appendingPathComponent("DiveComputer.xcodeproj").path) { return url }
        }
        return url
    }

    private func intLiteral(in file: String, after declaration: String) throws -> Int {
        let root = repoRoot()
        let path = root.appendingPathComponent(file)
        let src = try String(contentsOf: path, encoding: .utf8)
        guard let range = src.range(of: declaration) else {
            XCTFail("선언을 찾지 못했다: \(declaration) in \(file)")
            return -1
        }
        let tail = src[range.upperBound...].prefix(40)
        let digits = tail.drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber })
        guard let value = Int(digits) else {
            XCTFail("정수 리터럴을 읽지 못했다: \(declaration)")
            return -1
        }
        return value
    }

    func testDisclaimerVersionsMatchAcrossTargets() throws {
        let phone = try intLiteral(in: "DiveComputer/AppConfig.swift",
                                   after: "static let currentSafetyDisclaimerVersion =")
        let watch = try intLiteral(in: "watch Watch App/FreediveSafetyNotice.swift",
                                   after: "static let currentVersion =")
        XCTAssertEqual(phone, watch, """
            안전 고지 버전이 두 타깃에서 다르다 (아이폰 \(phone) / 워치 \(watch)). \
            고지 문구를 바꿀 때는 두 상수를 함께 올려야 한다 — 한쪽만 올리면 다른 기기의 사용자는 \
            새 경고를 보지 못한 채 프리다이빙에 들어간다.
            """)
    }

    /// 런타임 값도 같은 숫자여야 한다(아이폰 쪽은 직접 읽을 수 있다).
    func testPhoneRuntimeValueMatchesItsSource() throws {
        let phoneSource = try intLiteral(in: "DiveComputer/AppConfig.swift",
                                         after: "static let currentSafetyDisclaimerVersion =")
        XCTAssertEqual(AppConfig.currentSafetyDisclaimerVersion, phoneSource)
    }
}
