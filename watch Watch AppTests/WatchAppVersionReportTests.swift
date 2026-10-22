//
//  WatchAppVersionReportTests.swift
//  watch Watch AppTests
//
//  2.2.2 (160) — 워치 앱이 자기 버전을 아이폰에 알린다(WatchAppVersionReport).
//
//  아이폰이 2.2.1 (159)인데 짝 워치 앱이 2.2 (157)에 남은 사용자가 159가 고친 옛 동작을 계속 보았고, 아이폰은 알 길이 없었다.
//  워치는 활성화 때와 이후 모든 applicationContext 쓰기에 CFBundleShortVersionString·CFBundleVersion을 싣는다.
//  아이폰은 '워치가 보낸 context는 있는데 버전 키가 없다'를 '2.2.2 미만 워치 앱'으로 읽는다 — 그래서 2.2.2 이후 워치는
//  **어떤 context도** 버전 키 없이 내보내서는 안 된다. 여기서는 (1) 값 변환 (2) 모든 쓰기 경로가 session.applicationContext에서
//  시작해 키를 싣는다는 소스 계약 (3) 활성화에서 가장 먼저 쓴다는 순서를 고정한다.
//  워터락·런타임 세션·다이브 경로는 이 기능이 건드리지 않는다 — 마지막 테스트가 그 파일들에 이름이 없음을 확인한다.
//  인자 없는 테스트 메서드만 둔다 — #filePath는 헬퍼에만.
//

import XCTest
@testable import watch_Watch_App

final class WatchAppVersionReportTests: XCTestCase {

    typealias R = WatchAppVersionReport

    private func info(_ version: Any? = "2.2.2", _ build: Any? = "160") -> [String: Any] {
        var d: [String: Any] = ["CFBundleName": "watch"]
        if let version { d["CFBundleShortVersionString"] = version }
        if let build { d["CFBundleVersion"] = build }
        return d
    }

    // MARK: - (1) 값 변환

    func testTheKeysAreTheStringsThePhoneReads() {
        XCTAssertEqual(R.versionKey, "watchAppVersion")
        XCTAssertEqual(R.buildKey, "watchAppBuild", "아이폰 PairedWatchAppVersion의 키와 어긋나면 아이폰이 모든 워치를 옛 버전으로 읽는다")
    }

    func testCurrentReadsBothValuesOrNothing() {
        XCTAssertEqual(R.current(info: info())?.version, "2.2.2")
        XCTAssertEqual(R.current(info: info())?.build, "160")
        XCTAssertEqual(R.current(info: info(" 2.2.2\n", " 160 "))?.version, "2.2.2", "공백을 다듬지 않는다")
        XCTAssertEqual(R.current(info: info(" 2.2.2\n", " 160 "))?.build, "160")
        // 하나라도 없거나 비었거나 문자열이 아니면 반쪽 보고를 하지 않는다.
        XCTAssertNil(R.current(info: nil))
        XCTAssertNil(R.current(info: [:]))
        XCTAssertNil(R.current(info: info(nil, "160")))
        XCTAssertNil(R.current(info: info("2.2.2", nil)))
        XCTAssertNil(R.current(info: info("", "160")))
        XCTAssertNil(R.current(info: info("2.2.2", "   ")))
        XCTAssertNil(R.current(info: info(2, 160)), "숫자 값을 문자열로 읽었다")
    }

    func testTheRealBundleHasBothValuesSoTheWatchActuallyReports() throws {
        let current = try XCTUnwrap(R.current(), "워치 번들이 버전·빌드를 읽히지 않는다 — 워치가 아무것도 보고하지 않아 아이폰이 옛 버전으로 읽는다")
        XCTAssertNotNil(Int(current.build), "워치 빌드가 정수가 아니다 — 아이폰이 숫자 비교를 못 한다: \(current.build)")
    }

    func testStampWritesBothKeysKeepsEverythingElseAndReportsWhetherItChangedAnything() {
        var context: [String: Any] = ["settings": Data([1]), "settingsSentAt": 5.0, "watchDepthCapability": "fullDepth"]
        XCTAssertTrue(R.stamp(&context, info: info()), "첫 기록이 '바뀜'이 아니다 — 보내지 않는다")
        XCTAssertEqual(context["watchAppVersion"] as? String, "2.2.2")
        XCTAssertEqual(context["watchAppBuild"] as? String, "160")
        XCTAssertEqual(context["settings"] as? Data, Data([1]), "기존 키를 지웠다")
        XCTAssertEqual(context["settingsSentAt"] as? Double, 5.0)
        XCTAssertEqual(context["watchDepthCapability"] as? String, "fullDepth")
        // 같은 값이면 다시 보낼 이유가 없다.
        XCTAssertFalse(R.stamp(&context, info: info()))
        // 업데이트된 워치 앱 — 값이 바뀌었다.
        XCTAssertTrue(R.stamp(&context, info: info("2.3", "161")))
        XCTAssertEqual(context["watchAppVersion"] as? String, "2.3")
        XCTAssertEqual(context["watchAppBuild"] as? String, "161")
        // 빌드만 달라도 바뀐 것이다.
        XCTAssertTrue(R.stamp(&context, info: info("2.3", "162")))
        // 번들을 읽을 수 없으면 건드리지 않고(기존 키도 지우지 않고) false.
        XCTAssertFalse(R.stamp(&context, info: nil))
        XCTAssertFalse(R.stamp(&context, info: info("", "")))
        XCTAssertEqual(context["watchAppVersion"] as? String, "2.3", "읽을 수 없을 때 기존 버전 보고를 지웠다")
        XCTAssertEqual(context["watchAppBuild"] as? String, "162", "읽을 수 없을 때 기존 빌드 보고를 지웠다")
        // 반쪽 context(키 하나만 있음)도 완성한다.
        var half: [String: Any] = ["watchAppVersion": "2.2.2"]
        XCTAssertTrue(R.stamp(&half, info: info()))
        XCTAssertEqual(half["watchAppBuild"] as? String, "160")
    }

    // MARK: - (2) 모든 context 쓰기가 세션 context에서 시작해 버전 키를 싣는다

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        SourceContractText.compact(try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8))
    }

    /// 2.2.2 이후 워치가 내보내는 모든 applicationContext는 버전 키를 들고 있어야 한다 — 아이폰은 '키 없는 비지 않은 context'를
    ///   옛 워치 앱으로 읽는다. 쓰기 호출이 늘면 이 수가 어긋난다: 새 쓰기가 session.applicationContext에서 시작해 키를 싣는지
    ///   (또는 일부러 그러지 않는 이유가 있는지) 검토하라는 신호다.
    func testEveryContextWriterStartsFromTheSessionContextAndCarriesTheVersion() throws {
        let wcm = try source("watch Watch App/WatchConnectivityManager.swift")
        let call = "try session.updateApplicationContext(context)"
        var searchFrom = wcm.startIndex
        var found = 0
        while let r = wcm.range(of: call, range: searchFrom..<wcm.endIndex) {
            found += 1
            // 이 호출 앞, 같은 함수 안(가까운 `func ` 선언 이후)에서 병합 시작과 스탬프를 찾는다.
            let before = wcm[wcm.startIndex..<r.lowerBound]
            let funcStart = try XCTUnwrap(before.range(of: "func ", options: .backwards), "쓰기 호출이 함수 밖에 있다")
            let body = String(before[funcStart.lowerBound...])
            XCTAssertTrue(body.contains("var context = session.applicationContext"),
                          "context 쓰기가 session.applicationContext에서 시작하지 않는다 — 다른 키(설정·탱크·수심 능력·진단)와 버전 키를 지운다: \(body.prefix(80))")
            XCTAssertTrue(body.contains("WatchAppVersionReport.stamp(&context"),
                          "context 쓰기가 버전 키를 싣지 않는다 — 아이폰이 이 context를 '버전을 보고하지 않는 옛 워치 앱'으로 읽는다: \(body.prefix(80))")
            searchFrom = r.upperBound
        }
        XCTAssertEqual(found, 5, "워치의 applicationContext 쓰기가 5곳(탱크·설정·수심 능력·진단·앱 버전)이 아니다 — 새 쓰기는 버전 키를 실어야 한다")
        XCTAssertEqual(wcm.components(separatedBy: "updateApplicationContext(").count - 1, 5, "context 쓰기 호출 형태가 다르다")
        // 쓰기가 context를 새 사전으로 시작하는 곳이 없다 — 병합 없는 쓰기는 다른 키를 모두 지운다.
        XCTAssertFalse(wcm.contains("updateApplicationContext([") , "리터럴 사전으로 context를 덮어쓴다 — 버전 키와 다른 키가 사라진다")
    }

    /// 리뷰 B5: 위 검사는 WatchConnectivityManager.swift 한 파일만 센다 — 그 밖의 파일이 applicationContext를 쓰면(예: 센서 매니저가 진단을 직접 게시) 버전 키가 없는 context가 나가고
    ///   아이폰의 모든 짝 워치가 '버전을 보고하지 않는 워치 앱'으로 읽힌다(업데이트 카드). 그래서 워치 타깃이 컴파일하는 **모든** 소스 — `watch Watch App/` 전체, 프로젝트가
    ///   DiveComputer/에서 가져오는 아홉 파일(pbxproj 예외 집합), 네 타깃이 함께 컴파일하는 `SurfaceWidgetKit/` — 에서 `updateApplicationContext(`가 WatchConnectivityManager.swift
    ///   밖에 없는지 본다. 아홉 파일 목록이 pbxproj와 어긋나도 실패한다(목록이 바뀌면 이 검사의 범위도 바뀌어야 한다).
    func testNoOtherSourceTheWatchTargetCompilesWritesAnApplicationContext() throws {
        let root = repoRoot()
        let pbx = try String(contentsOf: root.appendingPathComponent("DiveComputer.xcodeproj/project.pbxproj"), encoding: .utf8)
        let marker = try XCTUnwrap(pbx.range(of: "/* Exceptions for \"DiveComputer\" folder in \"watch Watch App\" target */"), "pbxproj에서 워치 타깃의 DiveComputer/ 포함 목록을 찾지 못했다")
        let listStart = try XCTUnwrap(pbx.range(of: "membershipExceptions = (", range: marker.upperBound..<pbx.endIndex))
        let listEnd = try XCTUnwrap(pbx.range(of: ");", range: listStart.upperBound..<pbx.endIndex))
        let shared = pbx[listStart.upperBound..<listEnd.lowerBound]
            .split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "") }
            .filter { $0.hasSuffix(".swift") }
        XCTAssertEqual(Set(shared), ["AccountDeletionView.swift", "AuthManager.swift", "CloudKitManager.swift", "ContentView.swift", "iPhoneDiveViewModel.swift",
                                     "Models+CloudKit.swift", "SignInView.swift", "SubscriptionManager.swift", "SubscriptionView.swift"],
                       "워치 타깃이 DiveComputer/에서 가져오는 파일 목록이 바뀌었다 — applicationContext 쓰기 검사의 범위를 다시 정할 것")
        var files: [URL] = []
        for dir in ["watch Watch App", "SurfaceWidgetKit"] {
            let base = root.appendingPathComponent(dir)
            let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil), "\(dir)를 열 수 없다")
            for case let url as URL in enumerator where url.pathExtension == "swift" { files.append(url) }
        }
        files += shared.map { root.appendingPathComponent("DiveComputer/\($0)") }
        XCTAssertGreaterThan(files.count, 100, "스캔한 소스가 너무 적다 — 시험이 비어 있다")
        var writers: [String] = []
        for url in files {
            let text = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
            if text.contains("updateApplicationContext(") { writers.append(url.lastPathComponent) }
        }
        XCTAssertEqual(writers, ["WatchConnectivityManager.swift"],
                       "applicationContext를 쓰는 파일이 WatchConnectivityManager.swift 하나가 아니다 — 새 쓰기는 버전 키(WatchAppVersionReport.stamp)를 실어야 한다: \(writers)")
    }

    func testTheVersionPublisherGuardsActivationLogsFailureAndOnlyWritesWhenChanged() throws {
        let wcm = try source("watch Watch App/WatchConnectivityManager.swift")
        let a = try XCTUnwrap(wcm.range(of: "func publishAppVersionContext() {"))
        let body = String(wcm[a.upperBound...].prefix(900))
        XCTAssertTrue(body.contains("guard let session = session, session.activationState == .activated else { return }"),
                      "활성화 전에 context를 쓴다")
        XCTAssertTrue(body.contains("var context = session.applicationContext"))
        XCTAssertTrue(body.contains("guard WatchAppVersionReport.stamp(&context) else { return }"),
                      "버전이 같아도 활성화마다 context를 다시 보낸다")
        XCTAssertTrue(body.contains("try session.updateApplicationContext(context)"))
        XCTAssertTrue(body.contains("} catch { diveError(\"App version context update failed"), "던진 오류를 기록하지 않는다")
    }

    // MARK: - (3) 활성화 순서

    func testActivationPublishesTheVersionBeforeAnyOtherContextWrite() throws {
        let wcm = try source("watch Watch App/WatchConnectivityManager.swift")
        let a = try XCTUnwrap(wcm.range(of: "func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {"))
        let body = String(wcm[a.upperBound...].prefix(2600))
        let version = try XCTUnwrap(body.range(of: "self.publishAppVersionContext()"), "활성화가 버전을 알리지 않는다")
        // 활성화 직후 context를 쓸 수 있는 모든 경로보다 앞선다 — 키 없는 context가 아이폰에 나가는 틈이 없다.
        for later in ["self.drainPendingQueue()", "self.drainPendingActivationPayloads(reason: \"activation completed\")",
                      "self.publishDepthCapabilityContext()", "self.publishDepthDiagnosticsContext("] {
            let r = try XCTUnwrap(body.range(of: later), "활성화에 \(later)가 없다")
            XCTAssertLessThan(version.lowerBound, r.lowerBound, "버전 알림이 \(later)보다 늦다")
        }
        // 오류 없이 활성화됐을 때만(else 가지) — 실패한 활성화에서 쓰지 않는다.
        let elseBranch = try XCTUnwrap(body.range(of: "} else {"))
        XCTAssertLessThan(elseBranch.lowerBound, version.lowerBound)
        XCTAssertEqual(wcm.components(separatedBy: "publishAppVersionContext()").count - 1, 2, "버전 알림 호출이 활성화 한 곳이 아니다(선언 + 호출)")
    }

    // MARK: - 워터락·런타임 세션 경로를 건드리지 않는다

    func testTheVersionReportTouchesNoLockOrRuntimeSessionPath() throws {
        let report = try source("watch Watch App/WatchAppVersionReport.swift")
        for forbidden in ["WKInterfaceDevice", "isWaterLockEnabled", "WKExtendedRuntimeSession", "runtimeSession", "HKWorkout", "CMWaterSubmersion"] {
            XCTAssertFalse(report.contains(forbidden), "버전 보고가 \(forbidden)에 닿는다")
        }
        let wcm = try source("watch Watch App/WatchConnectivityManager.swift")
        let a = try XCTUnwrap(wcm.range(of: "func publishAppVersionContext() {"))
        let publisher = String(wcm[a.upperBound...].prefix(900))
        for forbidden in ["WaterLock", "waterLock", "runtimeSession", "RuntimeSession", "startExtendedRuntimeSession"] {
            XCTAssertFalse(publisher.contains(forbidden), "버전 알림이 \(forbidden)에 닿는다")
        }
    }
}
