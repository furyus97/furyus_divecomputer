//
//  FreediveSafetyNoticeLifecycleTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 출시 전 감사) — 워치 프리다이브 안전 고지 동의의 수명.
//
//  이 고지는 **기기 로컬**인 것이 의도다(FreediveSafetyNotice의 주석 참조 — 프리다이빙이 실제로
//  벌어지는 기기는 워치이므로 아이폰의 동의를 가져오지 않는다). 그러나 '기기 로컬'과 '기기가
//  주인을 바꿔도 남는다'는 다른 이야기다. 종전에는 원격 와이프 목록에도, 최초 실행 퍼지 목록에도
//  이 키가 없어서, 계정을 지운 뒤 기기를 넘겨받은 사람이 고지를 한 번도 보지 않고 프리다이브에
//  들어갈 수 있었다.
//

import XCTest
@testable import watch_Watch_App

final class FreediveSafetyNoticeLifecycleTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: FreediveSafetyNotice.persistenceKey)
        super.tearDown()
    }

    /// 키는 소유자만 선언하고 목록은 그것을 소비한다 — 문자열을 손으로 옮겨 적으면 어긋난다
    /// (이 저장소에서 이미 tissuesPN2 / NoFly* 두 건의 실제 결함이 그렇게 나왔다).
    func testPersistenceKeyIsTheSingleSource() {
        XCTAssertEqual(FreediveSafetyNotice.persistenceKey, "FreediveSafetyNoticeAcceptedVersion")
    }

    /// 삭제 경로는 키를 지우는 방식이다(별도 clear 함수를 두지 않는다 — 호출부 없는 함수는 만들지 않는다).
    /// 그 방식으로 실제로 게이트가 다시 열리는지 확인한다.
    func testRemovingTheKeyReopensTheGate() {
        FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)
        XCTAssertEqual(FreediveSafetyNotice.acceptedVersion, FreediveSafetyNotice.currentVersion)

        UserDefaults.standard.removeObject(forKey: FreediveSafetyNotice.persistenceKey)
        XCTAssertEqual(FreediveSafetyNotice.acceptedVersion, 0,
                       "동의를 지웠는데 남아 있다 — 다음 사용자가 고지를 보지 않는다")
        XCTAssertLessThan(FreediveSafetyNotice.acceptedVersion, FreediveSafetyNotice.currentVersion,
                          "게이트가 다시 열리지 않는다")
    }

    /// 고지 버전이 오르면 기존 동의자도 다시 본다(아이폰과 같은 계약).
    func testVersionBumpReopensGate() {
        FreediveSafetyNotice.accept(version: 1)
        XCTAssertLessThan(FreediveSafetyNotice.acceptedVersion, FreediveSafetyNotice.currentVersion)
    }

    /// 원격 와이프(계정 삭제)가 이 키를 지운다.
    func testRemoteWipeIncludesTheNoticeKey() throws {
        let src = try source("watch Watch App/WatchConnectivityManager.swift")
        guard let r = src.range(of: "private func performRemoteWipe") else {
            return XCTFail("원격 와이프를 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(4600))
        XCTAssertTrue(block.contains("FreediveSafetyNotice.persistenceKey"),
                      "원격 와이프가 프리다이브 안전 고지 동의를 남긴다")
        XCTAssertTrue(block.contains("keysToRemove.forEach"),
                      "삭제 루프가 사라졌다면 이 계약의 전제를 재검토할 것")
    }

    /// 최초 실행 퍼지(iCloud/개발 복원 잔재)도 지운다 — 남의 기기 동의가 넘어오면 안 된다.
    func testFirstLaunchPurgeIncludesTheNoticeKey() throws {
        let src = try source("watch Watch App/WatchSettingsManager.swift")
        guard let r = src.range(of: "private static func purgeLegacySessionKeys") else {
            return XCTFail("최초 실행 퍼지를 찾지 못했다")
        }
        let block = String(src[r.lowerBound...].prefix(3200))
        XCTAssertTrue(block.contains("FreediveSafetyNotice.persistenceKey"),
                      "최초 실행 퍼지가 프리다이브 안전 고지 동의를 남긴다")
    }

    /// 워치 고지 버전은 아이폰 상수와 같아야 한다 — 두 기기가 다른 문서에 동의를 받으면 안 된다.
    /// (기존 SafetyDisclaimerVersionParityTests와 같은 계약을 워치 쪽에서도 확인한다.)
    func testVersionMirrorsPhoneConstant() throws {
        let appConfig = try source("DiveComputer/AppConfig.swift")
        guard let r = appConfig.range(of: "static let currentSafetyDisclaimerVersion =") else {
            return XCTFail("아이폰 상수를 찾지 못했다")
        }
        let tail = appConfig[r.upperBound...].prefix(8)
        let phone = Int(tail.trimmingCharacters(in: .whitespaces).prefix(while: { $0.isNumber }))
        XCTAssertEqual(phone, FreediveSafetyNotice.currentVersion,
                       "워치와 아이폰의 고지 버전이 어긋났다")
    }
}
