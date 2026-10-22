//
//  PairedWatchDepthDiagnosticsTests.swift
//  DiveComputerTests
//
//  페어링된 워치의 수심 경로 진단 스냅샷 — 아이폰은 보관하고, 피드백 첨부(divecore_diag.txt)와 개발자 화면에 'Watch' 블록으로 그린다.
//
//  고정하는 것:
//    [1] context 키가 워치(WatchDepthDiagnostics.contextKey)와 같다.
//    [2] 받기: JSON 객체 · schema · 16 KB 안 · 마지막 계정 삭제 뒤에 찍힌 것만. 수명은 수심 능력과 같다(활성화 덮어쓰기,
//        키 없는 context는 유지, 워치 전환·해제는 지움).
//    [3] 보관: 키 하나(계정 삭제 목록에 있다), 깨진 저장본은 '없음'.
//    [4] 블록: 머리줄 · 정해진 칸 순서 · 안쪽 객체 펼침 · 배열 · 참거짓 · 공백 든 문자열의 따옴표 · 없으면 'Watch: unknown'.
//    [5] 배선: 첨부의 divecore_diag.txt와 개발자 화면이 같은 블록을 그리고, 보관 키를 쓰는 곳은 setter 하나다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class PairedWatchDepthDiagnosticsTests: XCTestCase {

    typealias P = PairedWatchDepthDiagnostics

    // MARK: - 소스

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "찾지 못했다: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "찾지 못했다: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 표본(워치 WatchDepthDiagnostics의 인코딩 모양 — 키 정렬 JSON)

    private let fixture = """
    {"capturedAt":1700000100,"debugHooks":{"cmLimit2m":false,"forcePump":false,"skipWorkout":true},\
    "depthPath":{"deliveriesBuilder":0,"deliveriesInitial":3,"deliveriesUpdate":0,"depthSource":"HK","hkSources":["com.apple.a","com.apple.b"],\
    "lagMax":2.5,"lagMedian":1.4,"maxClockAge":21,"maxSampleCount":3,"multiValueSampleSeen":true,"newMeasurements":3,"overlayCount":0,\
    "pumpRuns":5,"pumpSuccesses":3,"sensorLostCount":0},\
    "device":{"appBuild":"158","appVersion":"2.2.1","depthCapability":"fullDepth","model":"Watch7,5","osBuild":"24R5091f","osVersion":"27.0.0","sdk":"watchos27.0"},\
    "lastWorkoutEvent":{"appState":0,"at":1700000000,"attempt":1,"channel":"begin","code":5,"decision":"retry2","detail":"Not authorized here","domain":"com.apple.healthkit","kept":false,"sessionState":1,"shareAuthorization":2},\
    "motion":{"authorization":3,"bandDepthNil":1,"bandMeasurements":3,"bandPressureNil":2,"beyondDepthNil":0,"beyondMeasurements":0,"beyondPressureNil":0,"lastState":"pastMaxDepth","maximumDepth":6,"measurements":40,"submersionAvailable":true},\
    "reason":"session_end","schema":1,\
    "workout":{"active":false,"degraded":false,"deepSourceWarning":true,"failedSeries":1,"failureReports":1,"healthDataAvailable":true,"healthKitEnabled":true,"ignoredReports":0,"reArms":0,"shareAuthorization":2,"startupState":"failed"}}
    """

    private var fixtureData: Data { Data(fixture.utf8) }

    private func data(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    // MARK: - [1] 키

    func testKeysMatchTheWatch() throws {
        XCTAssertEqual(P.contextKey, "watchDepthDiag")
        XCTAssertEqual(P.storageKey, "pairedWatchDepthDiagnostics.v1")
        XCTAssertEqual(P.allKeys, [P.storageKey])
        let watch = try source("watch Watch App/WatchDepthDiagnostics.swift")
        XCTAssertTrue(watch.contains("static let contextKey = \"\(P.contextKey)\""),
                      "두 타깃의 context 키가 다르다 — 아이폰이 워치의 진단을 언제나 '없음'으로 읽는다")
        XCTAssertNotEqual(P.contextKey, PairedWatchDepthCapability.contextKey)
        XCTAssertEqual(P.clearedAtContextKey, "watchDepthDiagClearedAt")
        XCTAssertTrue(watch.contains("static let clearedAtContextKey = \"\(P.clearedAtContextKey)\""),
                      "두 타깃의 '진단을 지운 시각' 키가 다르다 — 원격 계정 삭제 뒤에도 삭제 전 사본이 남는다")
    }

    // MARK: - [2] 받기

    func testValidationTable() {
        XCTAssertEqual(P.validated(fixtureData, deletionEpoch: nil), fixtureData)
        XCTAssertNil(P.validated(nil, deletionEpoch: nil))
        XCTAssertNil(P.validated(Data(), deletionEpoch: nil))
        XCTAssertNil(P.validated(Data("not json".utf8), deletionEpoch: nil))
        XCTAssertNil(P.validated(Data("[1,2,3]".utf8), deletionEpoch: nil), "배열을 받았다")
        XCTAssertNil(P.validated(data(["capturedAt": 1]), deletionEpoch: nil), "schema 없는 객체를 받았다")
        XCTAssertNil(P.validated(data(["schema": "1"]), deletionEpoch: nil), "schema가 숫자가 아닌 객체를 받았다")
        XCTAssertNotNil(P.validated(data(["schema": 1]), deletionEpoch: nil))
        // 크기 상한.
        let padded = data(["schema": 1, "pad": String(repeating: "p", count: P.maxBytes)])
        XCTAssertGreaterThan(padded.count, P.maxBytes)
        XCTAssertNil(P.validated(padded, deletionEpoch: nil), "상한을 넘는 스냅샷을 받았다")
        let edge = data(["schema": 1, "pad": String(repeating: "p", count: P.maxBytes - 24)])
        XCTAssertLessThanOrEqual(edge.count, P.maxBytes)
        XCTAssertNotNil(P.validated(edge, deletionEpoch: nil))
        // 계정 삭제 시각: 그 전에 찍힌 것은 받지 않는다.
        let at100 = data(["schema": 1, "capturedAt": 100])
        XCTAssertNil(P.validated(at100, deletionEpoch: 101), "계정 삭제 전에 찍힌 진단이 다시 들어왔다")
        XCTAssertNotNil(P.validated(at100, deletionEpoch: 100))
        XCTAssertNotNil(P.validated(at100, deletionEpoch: 99))
        XCTAssertNotNil(P.validated(at100, deletionEpoch: 0), "삭제 기록이 없는 기기(0)에서 거부했다")
        XCTAssertNotNil(P.validated(at100, deletionEpoch: nil))
        XCTAssertNil(P.validated(data(["schema": 1]), deletionEpoch: 50), "찍힌 시각을 모르는 스냅샷을 삭제 뒤에 받았다")
        XCTAssertNil(P.validated(data(["schema": 1, "capturedAt": "late"]), deletionEpoch: 50))
        // 삭제 뒤에 찍혔어도 마지막 워크아웃 실패가 삭제 전 것이면 받지 않는다 — 워치는 다이브 중에 온 삭제를 다이브 뒤로 미루고,
        // 그 사이 다이브 끝 스냅샷이 지운 계정의 실패 기록을 이어 싣는다.
        let carried = data(["schema": 1, "capturedAt": 200, "lastWorkoutEvent": ["channel": "begin", "code": 5, "at": 90]])
        XCTAssertNil(P.validated(carried, deletionEpoch: 100), "지운 계정의 워크아웃 실패가 삭제 뒤 스냅샷에 실려 들어왔다")
        XCTAssertNotNil(P.validated(carried, deletionEpoch: 90))
        XCTAssertNotNil(P.validated(carried, deletionEpoch: nil))
        XCTAssertNotNil(P.validated(carried, deletionEpoch: 0))
        let fresh = data(["schema": 1, "capturedAt": 200, "lastWorkoutEvent": ["channel": "begin", "code": 5, "at": 150]])
        XCTAssertNotNil(P.validated(fresh, deletionEpoch: 100))
        let undated = data(["schema": 1, "capturedAt": 200, "lastWorkoutEvent": ["channel": "begin"]])
        XCTAssertNotNil(P.validated(undated, deletionEpoch: 100))
    }

    func testLifecycleMatchesTheCapability() {
        let other = data(["schema": 1, "capturedAt": 200])
        // 활성화: 지금 활성 워치의 보관 context가 정답 — 키가 없으면 지운다.
        XCTAssertNil(P.afterActivation(receivedContext: [:], deletionEpoch: nil))
        XCTAssertNil(P.afterActivation(receivedContext: ["settings": Data()], deletionEpoch: nil))
        XCTAssertNil(P.afterActivation(receivedContext: [P.contextKey: "text"], deletionEpoch: nil))
        XCTAssertEqual(P.afterActivation(receivedContext: [P.contextKey: fixtureData], deletionEpoch: nil), fixtureData)
        XCTAssertNil(P.afterActivation(receivedContext: [P.contextKey: fixtureData], deletionEpoch: 1_800_000_000),
                     "계정 삭제 뒤 재실행이 삭제 전의 사본을 보관 context에서 되살렸다")
        // 같은 워치의 새 context: 키가 있을 때만 바꾼다.
        for current in [nil, other] as [Data?] {
            XCTAssertEqual(P.afterContext([:], current: current, deletionEpoch: nil), current)
            XCTAssertEqual(P.afterContext(["settings": Data(), "settingsSentAt": 1.0], current: current, deletionEpoch: nil), current,
                           "설정만 담은 context가 진단을 지웠다")
            XCTAssertEqual(P.afterContext([P.contextKey: Data("bogus".utf8)], current: current, deletionEpoch: nil), current)
            XCTAssertEqual(P.afterContext([P.contextKey: fixtureData], current: current, deletionEpoch: nil), fixtureData)
        }
        // 워치의 원격 계정 삭제: 진단을 지운 시각을 싣고 키를 뺀다 — 그보다 먼저 찍힌 사본은 지운다(삭제가 다이브 뒤로 미뤄진 동안 받은 것).
        let at150 = data(["schema": 1, "capturedAt": 150])
        XCTAssertNil(P.afterContext([P.clearedAtContextKey: 160.0], current: at150, deletionEpoch: nil),
                     "워치가 지운 진단의 사본이 아이폰에 남는다")
        XCTAssertNil(P.afterContext([P.clearedAtContextKey: 150.0], current: at150, deletionEpoch: nil))
        XCTAssertEqual(P.afterContext([P.clearedAtContextKey: 140.0], current: at150, deletionEpoch: nil), at150,
                       "지운 뒤에 찍힌 사본까지 지웠다")
        XCTAssertNil(P.afterContext([P.clearedAtContextKey: 160.0], current: nil, deletionEpoch: nil))
        XCTAssertNil(P.afterContext([P.clearedAtContextKey: 160.0], current: data(["schema": 1]), deletionEpoch: nil),
                     "찍힌 시각을 모르는 사본을 지우지 않았다")
        // 지운 뒤 새 스냅샷이 오면 그것을 받는다.
        let at170 = data(["schema": 1, "capturedAt": 170])
        XCTAssertEqual(P.afterContext([P.clearedAtContextKey: 160.0, P.contextKey: at170], current: at150, deletionEpoch: nil), at170)
        XCTAssertEqual(P.capturedAt(at150), 150)
        XCTAssertNil(P.capturedAt(nil))
        // 워치 전환·해제: 지운다.
        XCTAssertNil(P.afterWatchChange())
    }

    // MARK: - [3] 보관

    func testLoadAndSaveUseTheStorageKey() throws {
        let suiteName = "PairedWatchDepthDiagnosticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertNil(P.load(defaults))
        P.save(fixtureData, defaults)
        XCTAssertEqual(defaults.data(forKey: P.storageKey), fixtureData)
        XCTAssertEqual(P.load(defaults), fixtureData)
        P.save(nil, defaults)
        XCTAssertNil(defaults.object(forKey: P.storageKey), "nil 저장이 키를 지우지 않는다")
        defaults.set(Data("{broken".utf8), forKey: P.storageKey)
        XCTAssertNil(P.load(defaults), "깨진 저장본을 진단으로 읽었다")
        defaults.set(1_700_000_000.0, forKey: AuthManager.accountDeletionEpochKey)
        XCTAssertEqual(P.deletionEpoch(defaults), 1_700_000_000)
    }

    func testAccountDeletionRemovesTheKey() throws {
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        let iosBlock = try slice(auth, from: "for key in TripNameStore.allKeys {", to: "#endif")
        XCTAssertTrue(iosBlock.contains("for key in PairedWatchDepthDiagnostics.allKeys { UserDefaults.standard.removeObject(forKey: key) }"),
                      "계정 삭제가 워치 진단 스냅샷을 남긴다")
        // 삭제 시각 키는 지우지 않는다 — 지우면 보관 context가 삭제 전의 사본을 되살린다.
        XCTAssertFalse(iosBlock.contains("accountDeletionEpochKey"))
    }

    // MARK: - [4] 블록

    func testTheFeedbackBlockRendersEverySectionInOrder() {
        let block = P.feedbackBlock(fixtureData)
        let lines = block.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 9, block)
        XCTAssertEqual(lines[0], "Watch")
        XCTAssertEqual(lines[1], "-----")
        XCTAssertEqual(lines[2], "captured=2023-11-14T22:15:00Z reason=session_end schema=1")
        XCTAssertEqual(lines[3], "device: appBuild=158 appVersion=2.2.1 depthCapability=fullDepth model=Watch7,5 osBuild=24R5091f osVersion=27.0.0 sdk=watchos27.0")
        XCTAssertEqual(lines[4], "motion: authorization=3 bandDepthNil=1 bandMeasurements=3 bandPressureNil=2 beyondDepthNil=0 beyondMeasurements=0 beyondPressureNil=0 lastState=pastMaxDepth maximumDepth=6 measurements=40 submersionAvailable=true")
        XCTAssertEqual(lines[5], "workout: active=false deepSourceWarning=true degraded=false failedSeries=1 failureReports=1 healthDataAvailable=true healthKitEnabled=true ignoredReports=0 reArms=0 shareAuthorization=2 startupState=failed")
        XCTAssertEqual(lines[6], "lastWorkoutEvent: appState=0 at=1700000000 attempt=1 channel=begin code=5 decision=retry2 detail=\"Not authorized here\" domain=com.apple.healthkit kept=false sessionState=1 shareAuthorization=2")
        XCTAssertEqual(lines[7], "depthPath: deliveriesBuilder=0 deliveriesInitial=3 deliveriesUpdate=0 depthSource=HK hkSources=com.apple.a|com.apple.b lagMax=2.5 lagMedian=1.4 maxClockAge=21 maxSampleCount=3 multiValueSampleSeen=true newMeasurements=3 overlayCount=0 pumpRuns=5 pumpSuccesses=3 sensorLostCount=0")
        XCTAssertEqual(lines[8], "debugHooks: cmLimit2m=false forcePump=false skipWorkout=true")
    }

    func testUnknownSectionsAreAppendedAndNestedObjectsFlattened() {
        let d = data(["schema": 2, "zeta": ["b": 1, "a": ["y": true, "x": NSNull()]], "alpha": ["k": "two words\nhere"],
                      "device": ["model": "Watch8,1"]])
        XCTAssertEqual(P.feedbackBlock(d).components(separatedBy: "\n"), [
            "Watch", "-----", "schema=2",
            "device: model=Watch8,1",
            "alpha: k=\"two words here\"",
            "zeta: a.x=null a.y=true b=1",
        ])
    }

    func testNoSnapshotIsOneUnknownLine() {
        XCTAssertEqual(P.feedbackBlock(nil), "Watch: unknown")
        XCTAssertEqual(P.feedbackBlock(Data("garbage".utf8)), "Watch: unknown")
        XCTAssertEqual(P.feedbackBlock(Data("[]".utf8)), "Watch: unknown")
    }

    // MARK: - [5] 배선

    func testTheFeedbackAttachmentCarriesTheWatchBlock() throws {
        let feedback = compact(try source("DiveComputer/FeedbackView.swift"))
        let collect = try slice(feedback, from: "private func collectDiagnosticAttachments() -> [MailComposeView.Attachment] {",
                                to: "filename: \"divecore_diag.txt\"")
        let block = try XCTUnwrap(collect.range(of: "let watchBlock = PairedWatchDepthDiagnostics.feedbackBlock(PairedWatchDepthDiagnostics.load())"),
                                  "피드백 첨부가 워치 진단을 읽지 않는다")
        let text = try XCTUnwrap(collect.range(of: "let diagText = \"\"\""))
        XCTAssertLessThan(block.lowerBound, text.lowerBound)
        let literal = try slice(collect, from: "let diagText = \"\"\"", to: "\"\"\"")
        // 2.2.2 (160) 의도적 갱신: 블록 앞에 'Watch app' 줄(\(watchAppLine), PairedWatchAppVersionTests)이 한 줄 늘었다. 'Watch' 블록이
        //   Timezone 구분선 바로 뒤에 온다는 레이아웃 사실만 바뀌었다 — 블록이 첨부에 실린다는 단언은 그대로다.
        XCTAssertTrue(literal.contains("Timezone: \\(TimeZone.current.identifier) ============================ \\(watchAppLine) \\(watchBlock) ============================"),
                      "divecore_diag.txt에 'Watch' 블록이 없다")
        // 첨부는 진단 포함이 켜져 있을 때만 붙는다(기존 규칙).
        XCTAssertTrue(feedback.contains("attachments: includeDiagnostics ? collectDiagnosticAttachments() : [],"))
    }

    func testTheDeveloperScreenShowsTheSameBlock() throws {
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        let dev = try slice(settings, from: "struct DeveloperDebugView: View", to: "struct DebugNoFlyTestView")
        XCTAssertTrue(dev.contains("Text(PairedWatchDepthDiagnostics.feedbackBlock(PairedWatchDepthDiagnostics.load()))"),
                      "개발자 화면에 워치 진단이 없다")
        let logsHeader = try XCTUnwrap(dev.range(of: "listSectionHeader(\"settings.dev_logs_section\".localized)"))
        let release = String(dev[logsHeader.upperBound...])
        let debugGate = try XCTUnwrap(release.range(of: "#if DEBUG"))
        let shown = try XCTUnwrap(release.range(of: "PairedWatchDepthDiagnostics.feedbackBlock"))
        XCTAssertLessThan(shown.lowerBound, debugGate.lowerBound, "워치 진단을 DEBUG 안에 숨겼다 — 출시 빌드의 개발자 화면에서 볼 수 없다")
    }

    func testTheConnectivityManagerFollowsTheLifecycle() throws {
        let wcm = compact(try source("DiveComputer/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("self.setPairedWatchDepthDiagnostics( PairedWatchDepthDiagnostics.afterActivation(receivedContext: received, deletionEpoch: PairedWatchDepthDiagnostics.deletionEpoch()))"),
                      "활성화 때 보관 context로 덮어쓰지 않는다")
        XCTAssertTrue(wcm.contains("self.setPairedWatchDepthDiagnostics( PairedWatchDepthDiagnostics.afterContext(applicationContext, current: PairedWatchDepthDiagnostics.load(), deletionEpoch: PairedWatchDepthDiagnostics.deletionEpoch()))"),
                      "새 context를 받을 때 갱신하지 않는다")
        let deactivate = try XCTUnwrap(wcm.range(of: "func sessionDidDeactivate(_ session: WCSession) {"))
        let body = String(wcm[deactivate.upperBound...].prefix(400))
        let clear = try XCTUnwrap(body.range(of: "self.setPairedWatchDepthDiagnostics(PairedWatchDepthDiagnostics.afterWatchChange())"),
                                  "활성 워치가 바뀔 때 이전 워치의 진단을 지우지 않는다")
        XCTAssertLessThan(clear.lowerBound, try XCTUnwrap(body.range(of: "session.activate()")).lowerBound)
        XCTAssertTrue(wcm.contains("if !session.isPaired || !session.isWatchAppInstalled { self.setPairedWatchDepthDiagnostics(PairedWatchDepthDiagnostics.afterWatchChange()) }"),
                      "페어링 해제·워치 앱 삭제 뒤에도 그 워치의 진단이 남는다")
        XCTAssertEqual(wcm.components(separatedBy: "PairedWatchDepthDiagnostics.save(").count - 1, 1,
                       "보관 키에 쓰는 곳이 setter 밖에 생겼다")
        XCTAssertTrue(wcm.contains("private func setPairedWatchDepthDiagnostics(_ data: Data?) { guard PairedWatchDepthDiagnostics.load() != data else { return } PairedWatchDepthDiagnostics.save(data)"))
    }
}
