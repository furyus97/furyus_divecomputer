//
//  PairedWatchAppVersionTests.swift
//  DiveComputerTests
//
//  2.2.2 (160) — 아이폰이 짝 워치 앱의 버전을 알고, 현재 버전을 보고하지 않았거나 이 아이폰 앱보다 낮은 빌드를 마지막으로 보고했으면 Today가 안내한다.
//  안내는 '워치가 옛 버전이다'라고 단정하지 않는다 — 아이폰이 가진 것은 워치 앱이 마지막으로 돌았을 때의 context뿐이라, 업데이트됐지만 아직 안 열린 워치 앱도 같은 모양이다(리뷰 B1·F4).
//
//  계기: 아이폰이 2.2.1 (159)인데 짝 워치 앱이 2.2 (157)에 남은 사용자가 159가 고친 옛 동작을 계속 보았고, 아이폰은 알 길이 없었다.
//  워치는 활성화 때와 이후 모든 context 쓰기에 버전 키를 싣는다(WatchAppVersionReport, 워치 테스트가 따로 고정한다).
//  여기서는 (1) 수명 표 (2) 업데이트 필요 비교 표 (3) 두 타깃의 키 대조 (4) 연결 관리자 배선 (5) 피드백 첨부·미리보기
//  (6) Today 카드의 배선과 Datum 규칙 (7) 14개 로케일의 문자열을 고정한다.
//  어떤 단언도 이 앱의 실제 빌드 번호에 기대지 않는다 — 비교는 phoneBuild를 넣어 부른다(빌드 번호는 릴리스마다 바뀐다).
//  인자 없는 테스트 메서드만 둔다 — #filePath는 헬퍼에만.
//

import XCTest
@testable import DiveComputer

@MainActor
final class PairedWatchAppVersionTests: XCTestCase {

    typealias V = PairedWatchAppVersion

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func ctx(_ version: Any? = nil, _ build: Any? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        var c = extra
        if let version { c["watchAppVersion"] = version }
        if let build { c["watchAppBuild"] = build }
        return c
    }

    // 워치 앱이 쓰는 다른 키들(2.2·2.2.1 워치 앱의 context).
    private let oldWatchKeys: [String: Any] = ["watchDepthCapability": "fullDepth", "settings": Data(), "settingsSentAt": 1.0]

    // MARK: - (1) 수명 표

    func testActivationOverwritesFromTheStoredContext() {
        // 버전 키가 있다 → 보고된 버전.
        XCTAssertEqual(V.afterActivation(receivedContext: ctx("2.2.2", "160")), .reported(version: "2.2.2", build: "160"))
        XCTAssertEqual(V.afterActivation(receivedContext: ctx("2.2.2", "160", extra: oldWatchKeys)),
                       .reported(version: "2.2.2", build: "160"), "다른 키가 함께 있어도 버전 키를 읽어야 한다")
        // 키는 없는데 워치가 쓰는 키가 있다 → 보고하지 않는 옛 워치 앱(2.2.2 미만).
        XCTAssertEqual(V.afterActivation(receivedContext: oldWatchKeys), .noVersionReported)
        XCTAssertEqual(V.afterActivation(receivedContext: ["watchDepthCapability": "shallowOnly"]), .noVersionReported)
        // context가 비었다 → 모름(아직 아무것도 보내지 않은 워치, 2.1.x 워치일 수 있다) — 주장하지 않는다.
        XCTAssertEqual(V.afterActivation(receivedContext: [:]), .unknown)
        // 읽을 수 없는 키 → 모름(옛 워치라고 단정하지 않는다).
        XCTAssertEqual(V.afterActivation(receivedContext: ctx("2.2.2")), .unknown, "빌드 키만 있는 context를 읽었다")
        XCTAssertEqual(V.afterActivation(receivedContext: ctx(nil, "160")), .unknown)
        XCTAssertEqual(V.afterActivation(receivedContext: ctx(2, 160, extra: oldWatchKeys)), .unknown, "숫자 값을 읽었다")
        XCTAssertEqual(V.afterActivation(receivedContext: ctx("", "160", extra: oldWatchKeys)), .unknown)
        XCTAssertEqual(V.afterActivation(receivedContext: ctx("2.2.2", "  ", extra: oldWatchKeys)), .unknown)
        // 공백은 다듬는다.
        XCTAssertEqual(V.afterActivation(receivedContext: ctx(" 2.2.2 ", "160\n")), .reported(version: "2.2.2", build: "160"))
    }

    func testALaterContextFollowsTheDepthCapabilityRules() {
        let reported = V.reported(version: "2.2.2", build: "160")
        let older = V.reported(version: "2.2.1", build: "159")
        // 버전 키가 있으면 어떤 상태에서도 바꾼다(워치 앱이 업데이트됐다).
        for current in [V.unknown, .noVersionReported, reported, older] {
            XCTAssertEqual(V.afterContext(ctx("2.2.2", "160", extra: oldWatchKeys), current: current), reported)
        }
        // 보고된 값은 키 없는 context가 지우지 않는다 — 깜박임 없음.
        for keyless in [oldWatchKeys, ["settings": Data()], ["watchDepthDiag": Data()]] as [[String: Any]] {
            XCTAssertEqual(V.afterContext(keyless, current: reported), reported)
            XCTAssertEqual(V.afterContext(keyless, current: older), older)
        }
        // 보고된 적 없으면(모름·옛 워치) 키 없는 비지 않은 context는 옛 워치 앱이다 — 모름에서도.
        XCTAssertEqual(V.afterContext(oldWatchKeys, current: .unknown), .noVersionReported)
        XCTAssertEqual(V.afterContext(oldWatchKeys, current: .noVersionReported), .noVersionReported)
        // 빈 context는 아무것도 말하지 않는다.
        for current in [V.unknown, .noVersionReported, reported] {
            XCTAssertEqual(V.afterContext([:], current: current), current)
        }
        // 읽을 수 없는 키는 이미 받은 것을 둔다(옛 워치라고 단정하지 않는다).
        for current in [V.unknown, .noVersionReported, reported] {
            XCTAssertEqual(V.afterContext(ctx("2.2.2", extra: oldWatchKeys), current: current), current)
            XCTAssertEqual(V.afterContext(ctx(1, 2, extra: oldWatchKeys), current: current), current)
        }
    }

    func testAWatchChangeUnpairingOrRemovingTheWatchAppForgetsTheVersion() {
        XCTAssertEqual(V.afterWatchChange(), .unknown)
        XCTAssertFalse(V.needsUpdate(V.afterWatchChange(), phoneBuild: "160"), "모름이 업데이트를 요구한다")
        XCTAssertFalse(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: V.afterWatchChange(), phoneBuild: "160"))
    }

    func testAnUpdatedWatchAppReplacesTheNoticeWithoutAnyOtherEvent() {
        // 순서 재생: 활성화(옛 워치) → 키 없는 설정 context → 워치 앱 업데이트 후 첫 활성화의 버전 context → 이후 키 없는 context.
        var state = V.afterActivation(receivedContext: oldWatchKeys)
        XCTAssertTrue(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: state, phoneBuild: "160"))
        state = V.afterContext(["settings": Data()], current: state)
        XCTAssertTrue(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: state, phoneBuild: "160"))
        state = V.afterContext(ctx("2.2.2", "160", extra: oldWatchKeys), current: state)
        XCTAssertFalse(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: state, phoneBuild: "160"),
                       "현재 버전이 보고됐는데 안내가 남았다")
        state = V.afterContext(["settings": Data()], current: state)
        XCTAssertEqual(state, .reported(version: "2.2.2", build: "160"))
        // 워치 전환 → 모름 → 새 워치가 보관한 context로 활성화.
        state = V.afterWatchChange()
        XCTAssertEqual(state, .unknown)
        state = V.afterActivation(receivedContext: oldWatchKeys)
        XCTAssertEqual(state, .noVersionReported, "이전 워치의 값을 들고 있다가 새 워치의 context를 못 읽었다")
    }

    /// 영속하지 않는다 — WCSession이 받은 context를 기기에 보관하고, 이 값은 계정 데이터가 아니라 기기 상태다(수심 능력과 같다).
    ///   그래서 계정 삭제 목록에 넣을 키도 없다. 앱을 다시 켜면 활성화 때 보관 context로 다시 만들어진다.
    func testItIsNeverPersistedSoAccountDeletionHasNothingToRemove() throws {
        let model = SourceContractText.compact(try source("DiveComputer/PairedWatchAppVersion.swift"))
        XCTAssertFalse(model.contains("UserDefaults"), "워치 앱 버전이 자체 키로 영속된다 — 퍼지·계정 삭제 목록 대상이 된다")
        XCTAssertFalse(model.contains("storageKey"))
        let auth = SourceContractText.compact(try source("DiveComputer/AuthManager.swift"))
        XCTAssertFalse(auth.contains("PairedWatchAppVersion"), "계정 삭제가 워치 앱 버전을 지운다 — 영속하지 않는 값이다")
    }

    // MARK: - (2) 업데이트 필요 비교

    func testNeedsUpdateTable() {
        // (워치 상태, 아이폰 빌드, 기대)
        let rows: [(V, String?, Bool, String)] = [
            (.noVersionReported, "160", true, "보고 없는 옛 워치 앱"),
            (.noVersionReported, nil, true, "아이폰 빌드를 읽지 못해도 보고 없는 옛 워치 앱은 업데이트 대상이다"),
            (.unknown, "160", false, "모름"),
            (.reported(version: "2.2.1", build: "159"), "160", true, "워치 빌드가 아이폰보다 낮다"),
            (.reported(version: "2.2", build: "157"), "160", true, "158 이전"),
            (.reported(version: "2.2.2", build: "160"), "160", false, "같은 빌드"),
            (.reported(version: "2.3", build: "161"), "160", false, "워치가 더 새롭다"),
            (.reported(version: "2.2.2", build: "1000"), "160", false, "자릿수가 달라도 숫자로 비교한다(문자열 비교가 아니다)"),
            (.reported(version: "2.2.2", build: "99"), "160", true, "문자열 비교였다면 '99' > '160'으로 읽힌다"),
            (.reported(version: "2.2.2", build: " 159 "), " 160 ", true, "공백은 다듬는다"),
            (.reported(version: "2.2.2", build: "1.5"), "160", false, "숫자로 읽을 수 없는 워치 빌드는 주장하지 않는다"),
            (.reported(version: "2.2.2", build: "abc"), "160", false, "숫자로 읽을 수 없는 워치 빌드는 주장하지 않는다"),
            (.reported(version: "2.2.2", build: ""), "160", false, "빈 워치 빌드"),
            (.reported(version: "2.2.1", build: "159"), nil, false, "아이폰 빌드를 읽지 못하면 주장하지 않는다"),
            (.reported(version: "2.2.1", build: "159"), "x", false, "아이폰 빌드가 숫자가 아니면 주장하지 않는다"),
        ]
        for (state, phone, expected, why) in rows {
            XCTAssertEqual(V.needsUpdate(state, phoneBuild: phone), expected, "\(state) vs 아이폰 \(phone ?? "nil"): \(why)")
        }
    }

    func testTheNoticeShowsOnlyWhenPairedInstalledAndOutdated() {
        let outdated = V.reported(version: "2.2.1", build: "159")
        for paired in [false, true] {
            for installed in [false, true] {
                for state in [V.unknown, .noVersionReported, outdated, .reported(version: "2.2.2", build: "160")] {
                    let expected = paired && installed && (state == .noVersionReported || state == outdated)
                    XCTAssertEqual(V.showsUpdateNotice(isPaired: paired, isWatchAppInstalled: installed, state: state, phoneBuild: "160"),
                                   expected, "paired=\(paired) installed=\(installed) \(state)")
                }
            }
        }
    }

    func testThePhoneBuildIsReadableSoTheComparisonCanClaimAnything() throws {
        let build = try XCTUnwrap(V.phoneBuild, "CFBundleVersion을 읽지 못한다 — 비교가 영원히 아무 말도 하지 않는다")
        XCTAssertNotNil(Int(build), "아이폰 빌드가 정수가 아니다 — needsUpdate가 보고된 버전에 대해 영원히 false다: \(build)")
    }

    // MARK: - (3) 두 타깃의 키 대조

    func testTheContextKeysMatchTheWatch() throws {
        let watch = try source("watch Watch App/WatchAppVersionReport.swift")
        XCTAssertTrue(watch.contains("static let versionKey = \"watchAppVersion\""))
        XCTAssertTrue(watch.contains("static let buildKey = \"watchAppBuild\""))
        XCTAssertEqual(V.versionKey, "watchAppVersion")
        XCTAssertEqual(V.buildKey, "watchAppBuild", "두 타깃의 키가 어긋나면 아이폰이 모든 워치를 '옛 버전'으로 읽는다")
        XCTAssertTrue(watch.contains("\"CFBundleShortVersionString\"") && watch.contains("\"CFBundleVersion\""))
        XCTAssertEqual(V.firstReportingVersion, "2.2.2")
    }

    // MARK: - (4) 연결 관리자 배선

    func testTheConnectivityManagerFollowsTheCapabilityLifecycle() throws {
        let wcm = SourceContractText.compact(try source("DiveComputer/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("@Published var pairedWatchAppVersion: PairedWatchAppVersion = .unknown"))
        XCTAssertTrue(wcm.contains("self.setPairedWatchAppVersion(PairedWatchAppVersion.afterActivation(receivedContext: received))"),
                      "활성화 때 보관된 context로 덮어쓰지 않는다 — 워치를 바꿔도 이전 워치의 버전이 남는다")
        // 리뷰 B3: 보관 context는 페어링돼 있고 워치 앱이 설치돼 있을 때만 읽는다(아니면 빈 context — 모름). 지운 워치 앱의 옛 버전이 설정·피드백에 남지 않는다.
        XCTAssertTrue(wcm.contains("let received: [String: Any] = (self.isPaired && self.isWatchAppInstalled) ? session.receivedApplicationContext : [:]"),
                      "활성화가 페어링·설치를 보지 않고 보관 context를 읽는다 — 지운 워치 앱의 옛 버전이 남을 수 있다")
        let activation = try XCTUnwrap(wcm.range(of: "func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {"))
        XCTAssertFalse(String(wcm[activation.upperBound...].prefix(2200)).contains("afterActivation(receivedContext: session.receivedApplicationContext"),
                       "활성화에 페어링·설치를 거치지 않고 보관 context를 읽는 자리가 남았다")
        XCTAssertTrue(wcm.contains("self.setPairedWatchAppVersion( PairedWatchAppVersion.afterContext(applicationContext, current: self.pairedWatchAppVersion))"),
                      "새 context를 받을 때 갱신하지 않는다")
        // 활성 워치가 바뀔 때(sessionDidDeactivate) 지우고, 그 뒤에 재활성화한다 — 거꾸로면 새 워치의 값을 지운다.
        let deactivate = try XCTUnwrap(wcm.range(of: "func sessionDidDeactivate(_ session: WCSession) {"))
        let body = String(wcm[deactivate.upperBound...].prefix(700))
        let clear = try XCTUnwrap(body.range(of: "self.setPairedWatchAppVersion(PairedWatchAppVersion.afterWatchChange())"),
                                  "활성 워치가 바뀔 때 이전 워치의 버전을 지우지 않는다")
        XCTAssertLessThan(clear.lowerBound, try XCTUnwrap(body.range(of: "session.activate()")).lowerBound)
        XCTAssertTrue(wcm.contains("if !session.isPaired || !session.isWatchAppInstalled { self.setPairedWatchAppVersion(PairedWatchAppVersion.afterWatchChange()) }"),
                      "페어링 해제·워치 앱 삭제 뒤에도 그 워치의 버전이 남는다")
        // 값을 바꾸는 곳은 setter 하나.
        XCTAssertEqual(wcm.components(separatedBy: "pairedWatchAppVersion = ").count - 1, 1,
                       "pairedWatchAppVersion에 직접 대입하는 곳이 setter 밖에 생겼다")
        XCTAssertTrue(wcm.contains("private func setPairedWatchAppVersion(_ version: PairedWatchAppVersion) { guard pairedWatchAppVersion != version else { return } pairedWatchAppVersion = version"))
    }

    // MARK: - (5) 피드백 첨부 · 미리보기 · 개발자 화면

    func testTheAttachmentLines() {
        XCTAssertEqual(V.attachmentLine(.reported(version: "2.2.2", build: "160")), "Watch app: 2.2.2 (160)")
        XCTAssertEqual(V.attachmentLine(.reported(version: "2.2", build: "157")), "Watch app: 2.2 (157)")
        // 리뷰 B1: '옛 버전'이라고 단정하지 않는다 — 업데이트됐지만 아직 안 열린 워치 앱도 같은 모양이다.
        XCTAssertEqual(V.attachmentLine(.noVersionReported), "Watch app: no version reported (older than 2.2.2, or not opened since updating)")
        XCTAssertEqual(V.attachmentLine(.unknown), "Watch app: unknown")
        for state in [V.unknown, .noVersionReported, .reported(version: "2.2.2", build: "160")] {
            XCTAssertFalse(V.attachmentLine(state).contains("\n"), "첨부 줄이 한 줄이 아니다")
        }
    }

    func testTheDisplayValueIsNilOnlyWhenUnknown() {
        let older = "No version reported (older than %@, or not opened since updating)"
        XCTAssertEqual(V.displayValue(.reported(version: "2.2.1", build: "159"), olderFormat: older), "2.2.1 (159)")
        XCTAssertEqual(V.displayValue(.noVersionReported, olderFormat: older), "No version reported (older than 2.2.2, or not opened since updating)")
        XCTAssertNil(V.displayValue(.unknown, olderFormat: older))
    }

    func testTheAttachmentAndPreviewAndDeveloperScreenCarryTheLine() throws {
        let feedback = SourceContractText.compact(try source("DiveComputer/FeedbackView.swift"))
        let collect = try slice(feedback, from: "private func collectDiagnosticAttachments() -> [MailComposeView.Attachment] {",
                                to: "filename: \"divecore_diag.txt\"")
        let line = try XCTUnwrap(collect.range(of: "let watchAppLine = PairedWatchAppVersion.attachmentLine(WatchConnectivityManager.shared.pairedWatchAppVersion)"),
                                 "첨부가 워치 앱 버전을 읽지 않는다")
        XCTAssertLessThan(line.lowerBound, try XCTUnwrap(collect.range(of: "let diagText = \"\"\"")).lowerBound)
        let literal = try slice(collect, from: "let diagText = \"\"\"", to: "\"\"\"")
        XCTAssertTrue(literal.contains("============================ \\(watchAppLine) \\(watchBlock) ============================"),
                      "divecore_diag.txt에 'Watch app' 줄이 'Watch' 블록 앞에 없다")
        // 미리보기: 같은 값을 번역된 줄로 — 모르면 '아직 없음'. 줄을 자르지 않는 diagnosticRow를 쓴다.
        let preview = try slice(feedback, from: "private var diagnosticPreview: some View {",
                                to: "private func diagnosticRow(_ bullet: String, _ text: String) -> some View {")
        XCTAssertTrue(preview.contains("diagnosticRow(\"•\", watchAppVersionRowText)"), "미리보기에 워치 앱 버전 줄이 없다")
        XCTAssertTrue(feedback.contains("PairedWatchAppVersion.displayValue(WatchConnectivityManager.shared.pairedWatchAppVersion, olderFormat: \"watch.app_version.older_fmt\".localized)"))
        XCTAssertTrue(feedback.contains("\"watch.app_version.label\".localized + \": \" + (value ?? \"feedback.diag_watch_none\".localized)"),
                      "버전을 모를 때 미리보기가 '아직 없음'이라고 말하지 않는다")
        // 개발자 화면도 같은 줄을 보인다(릴리스 빌드에서도 — DEBUG 밖).
        let settings = SourceContractText.compact(try source("DiveComputer/SettingsView.swift"))
        let dev = try slice(settings, from: "struct DeveloperDebugView: View", to: "struct DebugNoFlyTestView")
        XCTAssertTrue(dev.contains("Text(PairedWatchAppVersion.attachmentLine(WatchConnectivityManager.shared.pairedWatchAppVersion))"),
                      "개발자 화면에 워치 앱 버전이 없다")
        let logsHeader = try XCTUnwrap(dev.range(of: "listSectionHeader(\"settings.dev_logs_section\".localized)"))
        let release = String(dev[logsHeader.upperBound...])
        let releaseShown = try XCTUnwrap(release.range(of: "Text(PairedWatchAppVersion.attachmentLine("), "워치 앱 버전이 로그 섹션 뒤에 없다")
        let debugGate = try XCTUnwrap(release.range(of: "#if DEBUG"))
        XCTAssertLessThan(releaseShown.lowerBound, debugGate.lowerBound, "워치 앱 버전을 DEBUG 안에 숨겼다 — 출시 빌드의 개발자 화면에서 볼 수 없다")
    }

    /// 새 줄이 기존 고지 안에 있다 — 고지(feedback.diagnostics_explainer)와 개인정보처리방침 1.7은 '워치 모델·watchOS·앱 버전'을 말하고,
    ///   'Watch app: …' 줄은 워치 앱 버전이다. 새 종류의 데이터가 아니다(위치·심박·계정 식별자 없음).
    func testTheNewLineStaysInsideTheExistingDisclosure() throws {
        for loc in locales {
            let text = try XCTUnwrap(try strings(loc)["feedback.diagnostics_explainer"], loc)
            XCTAssertNotNil(text.range(of: "Apple Watch", options: .caseInsensitive), "\(loc): 고지가 Apple Watch를 말하지 않는다")
            XCTAssertNotNil(text.range(of: "watchOS", options: .caseInsensitive), "\(loc): 고지가 watchOS를 말하지 않는다")
        }
        let en = try XCTUnwrap(try strings("en")["feedback.diagnostics_explainer"])
        XCTAssertTrue(en.contains("from your Apple Watch its model, watchOS and app version"),
                      "영어 고지가 워치 앱 버전을 더는 말하지 않는다 — 첨부의 'Watch app' 줄이 고지 밖이 된다")
        let html = try source("website/privacy.html")
        XCTAssertTrue(html.contains("The Apple Watch diagnostics summary contains the watch model, the watchOS and app version"),
                      "개인정보처리방침 1.7이 워치 앱 버전을 말하지 않는다")
        XCTAssertTrue(html.contains("It contains no location, heart rate or account identifier."))
    }

    // MARK: - (6) Today 카드

    func testTodayShowsTheNoticeOnlyThroughThePureRuleAndKeepsTheOrderOfTheOtherCards() throws {
        let today = SourceContractText.compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertTrue(today.contains("private var watchAppUpdateNoticeVisible: Bool { PairedWatchAppVersion.showsUpdateNotice(isPaired: connectivity.isPaired, isWatchAppInstalled: connectivity.isWatchAppInstalled, state: connectivity.pairedWatchAppVersion) }"),
                      "Today의 표시 조건이 순수 규칙(showsUpdateNotice)에서 나오지 않는다")
        XCTAssertEqual(today.components(separatedBy: "WatchAppUpdateNoticeCard()").count - 1, 1)
        XCTAssertTrue(today.contains("if watchAppUpdateNoticeVisible { WatchAppUpdateNoticeCard() }"))
        // 위치: 히어로 → 보조 카드 스택 → 안내 → (로그가 있으면) 통계. 위 카드를 가리거나 순서를 바꾸지 않는다.
        XCTAssertTrue(today.contains("{ brandHeader } heroSlot secondaryStack if watchAppUpdateNoticeVisible { WatchAppUpdateNoticeCard() } if hasLogs {"),
                      "안내 카드가 히어로·보조 카드 스택 뒤, 통계 앞에 있지 않다 — 위 카드의 순서가 바뀌었거나 안내가 끼어들었다")
        // 히어로 우선순위 판정은 그대로다 — 안내는 hero 상태 기계에 들어가지 않는다.
        let heroFunc = try slice(today, from: "private var hero: Hero {", to: "private var hasLogs: Bool")
        XCTAssertFalse(heroFunc.contains("watchAppUpdate"), "안내가 히어로 우선순위에 끼어들었다")
        XCTAssertFalse(try slice(today, from: "private var watchIssue: WatchIssue? {", to: "private enum WatchIssue").contains("watchAppUpdate"))
    }

    func testTheCardUsesDatumTokensOnlyAndNoStateColour() throws {
        let raw = try source("DiveComputer/WatchAppUpdateNoticeCard.swift")
        let card = SourceContractText.compact(raw)
        XCTAssertTrue(card.contains(".premiumCard(.compact)"), "카드가 Datum이 재지정한 premiumCard를 쓰지 않는다")
        XCTAssertTrue(card.contains(".foregroundColor(DiveColors.depthAdaptive)"), "글리프가 액센트(Datum에서 재지정된 depthAdaptive)가 아니다")
        XCTAssertTrue(card.contains(".foregroundColor(DiveColors.iphoneLabelPrimary)"))
        XCTAssertTrue(card.contains(".foregroundColor(DiveColors.iphoneLabelSecondary)"))
        // 주의·위험·완료 상태색과 채운 모양을 쓰지 않는다 — 안전 판정이 아니라 설치 안내다.
        for forbidden in ["statAmber", "statRose", "statEmerald", "statCyan", "statOrange", ".red", ".orange", ".yellow", ".green", ".mint",
                          "UIColor", "accentProminent", ".fill(", ".background(", "RoundedRectangle", "Capsule", "UIRenewal"] {
            XCTAssertFalse(card.contains(forbidden), "카드가 \(forbidden)을(를) 쓴다 — 상태색·채움·플래그 직접 읽기 금지")
        }
        // 리터럴 `Color(...)`(foregroundColor( 같은 이름의 끝은 제외) — 토큰 밖의 색을 만들지 않는다.
        let literalColor = try NSRegularExpression(pattern: #"\bColor\("#)
        XCTAssertEqual(literalColor.numberOfMatches(in: card, range: NSRange(card.startIndex..., in: card)), 0, "카드가 토큰 밖의 Color(...)를 만든다")
        // 막지 않는다 — 버튼·링크 없음.
        for forbidden in ["Button", "NavigationLink", "onTapGesture", "fullScreenCover", ".sheet(", ".alert("] {
            XCTAssertFalse(card.contains(forbidden), "안내 카드가 \(forbidden)을(를) 쓴다 — 닫을 수 없는 막힘이 되어서는 안 된다")
        }
        XCTAssertTrue(card.contains("\"today.watch_update.title\".localized") && card.contains("\"today.watch_update.body\".localized"))
        // 모든 글자는 화면에서 잘리지 않는다.
        XCTAssertFalse(card.contains(".lineLimit("), "안내 문구를 줄 수로 자른다")
        XCTAssertEqual(card.components(separatedBy: ".fixedSize(horizontal: false, vertical: true)").count - 1, 2)
    }

    func testTheWatchSettingsRowShowsTheVersionOnlyWhenKnown() throws {
        let s = SourceContractText.compact(try source("DiveComputer/SettingsView.swift"))
        let a = try XCTUnwrap(s.range(of: "struct WatchSettingsView: View {"))
        let body = String(s[a.upperBound...].prefix(3000))
        XCTAssertTrue(body.contains("@ObservedObject private var connectivity = WatchConnectivityManager.shared"))
        XCTAssertTrue(body.contains("if let appVersion = PairedWatchAppVersion.displayValue(connectivity.pairedWatchAppVersion, olderFormat: \"watch.app_version.older_fmt\".localized) { Text(\"watch.app_version.label\".localized + \": \" + appVersion)"),
                      "워치 설정에 워치 앱 버전 줄이 없거나 모를 때도 그린다")
    }

    // MARK: - (7) 문자열

    func testTheStringsExistInEveryLocaleWithTheRightShape() throws {
        for loc in locales {
            let s = try strings(loc)
            for key in ["today.watch_update.title", "today.watch_update.body", "watch.app_version.label", "watch.app_version.older_fmt"] {
                XCTAssertFalse((s[key] ?? "").isEmpty, "\(loc): \(key) 없음")
            }
            // 안내는 DiveCore·Apple Watch·App Store 이름을 말하고 서식 지정자를 품지 않는다.
            let title = try XCTUnwrap(s["today.watch_update.title"])
            let body = try XCTUnwrap(s["today.watch_update.body"])
            XCTAssertTrue(title.contains("DiveCore") && title.contains("Apple Watch"), "\(loc): 제목이 DiveCore·Apple Watch를 말하지 않는다 — \(title)")
            XCTAssertTrue(body.contains("App Store") && body.contains("DiveCore"), "\(loc): 본문이 App Store·DiveCore를 말하지 않는다 — \(body)")
            XCTAssertFalse(title.contains("%") || body.contains("%"), "\(loc): 안내에 서식 지정자가 있다")
            // 라벨은 DiveCore·Apple Watch, 옛 버전 서식은 %@ 하나뿐이다.
            let label = try XCTUnwrap(s["watch.app_version.label"])
            XCTAssertTrue(label.contains("DiveCore") && label.contains("Apple Watch"), "\(loc): 라벨 — \(label)")
            let older = try XCTUnwrap(s["watch.app_version.older_fmt"])
            XCTAssertEqual(older.components(separatedBy: "%@").count - 1, 1, "\(loc): older_fmt에 %@가 정확히 하나가 아니다 — \(older)")
            XCTAssertFalse(older.replacingOccurrences(of: "%@", with: "").contains("%"), "\(loc): older_fmt에 다른 서식 지정자가 있다")
            XCTAssertEqual(String(format: older, "2.2.2").contains("2.2.2"), true)
            XCTAssertFalse(String(format: older, "2.2.2").contains("%"))
        }
        // 리뷰 S1: 러시아어 소프트웨어 용어에서 'старше'는 '더 새로운'(Android 8 и старше = Android 8 이상)으로 읽힐 수 있다 — 버전 비교에 쓰지 않는다. 비교는 '아래'(ниже)로 말한다.
        let ru = try strings("ru")
        for key in ["today.watch_update.title", "today.watch_update.body", "watch.app_version.older_fmt"] {
            let text = try XCTUnwrap(ru[key])
            XCTAssertNil(text.range(of: "старш", options: .caseInsensitive), "ru \(key): 'старше'는 소프트웨어 버전에서 '더 새로운'으로 읽힌다 — \(text)")
        }
        XCTAssertNotNil(try XCTUnwrap(ru["watch.app_version.older_fmt"]).range(of: "ниже"), "ru older_fmt가 버전 비교를 모호하지 않은 '아래(ниже)'로 말하지 않는다")
    }

    // 리뷰 B1·F4: 카드는 워치 앱이 '옛 버전이다'라고 단정하지 않는다 — 아이폰이 가진 것은 워치 앱이 마지막으로 돌았을 때의 context뿐이다.
    //   2.2.2 이상으로 자동 업데이트됐지만 아직 안 열린 워치 앱은 2.2.1 시절의 키 없는 context를 남긴 채라 같은 모양이다. 카드 문구는 그 경우에 거짓이 아니어야 한다.
    func testTheNoticeNeverClaimsTheWatchIsOlderWhenItOnlyHasNotReported() throws {
        // 이 context는 워치 앱이 업데이트됐지만 한 번도 열리지 않은 동안에도 그대로다 — 그 경우를 문구가 허용해야 한다.
        let staleContext: [String: Any] = ["watchDepthCapability": "fullDepth", "settings": Data()]
        let state = V.afterActivation(receivedContext: staleContext)
        XCTAssertEqual(state, .noVersionReported)
        XCTAssertTrue(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: state, phoneBuild: "160"))
        // 보고된 빌드가 아이폰보다 낮은 경우도 마지막 보고의 스냅샷이다 — 다음 릴리스에서 같은 일이 생긴다(워치 160 보고, 아이폰 161).
        let staleReported = V.reported(version: "2.2.2", build: "160")
        XCTAssertTrue(V.showsUpdateNotice(isPaired: true, isWatchAppInstalled: true, state: staleReported, phoneBuild: "161"))
        let en = try strings("en")
        let title = try XCTUnwrap(en["today.watch_update.title"])
        let body = try XCTUnwrap(en["today.watch_update.body"])
        for text in [title, body] {
            XCTAssertNil(text.range(of: "older", options: .caseInsensitive), "카드가 워치 앱이 옛 버전이라고 단정한다 — 업데이트된 뒤 안 열린 워치 앱에는 거짓이다: \(text)")
        }
        XCTAssertTrue(body.contains("has not received current version information"), "카드가 '아이폰이 현재 버전 정보를 받지 못했다'고 말하지 않는다 — \(body)")
        XCTAssertTrue(body.contains("Open DiveCore on the watch once"), "카드가 워치에서 한 번 열어 보라고 말하지 않는다 — \(body)")
        // 업데이트는 조건부다 — App Store가 권할 때만(If … update … first).
        let ifRange = try XCTUnwrap(body.range(of: "If the App Store on the watch offers an update"), "업데이트 안내가 조건부가 아니다 — \(body)")
        let installRange = try XCTUnwrap(body.range(of: "install it first"))
        XCTAssertLessThan(ifRange.lowerBound, installRange.lowerBound)
        XCTAssertTrue(title.hasPrefix("Open "), "제목이 열어 보라는 안내가 아니다 — \(title)")
        // 첨부·버전 줄도 같은 사실만 말한다.
        XCTAssertTrue(V.attachmentLine(.noVersionReported).contains("not opened since updating"))
        XCTAssertNil(V.attachmentLine(.noVersionReported).range(of: "older than 2.2.2 (no version reported)"))
        let older = try XCTUnwrap(en["watch.app_version.older_fmt"])
        XCTAssertTrue(older.contains("not opened since updating") && older.hasPrefix("No version reported"), "버전 줄이 '옛 버전'만 말한다 — \(older)")
        XCTAssertEqual(V.displayValue(.noVersionReported, olderFormat: older), "No version reported (older than 2.2.2, or not opened since updating)")
    }

    func testTheEnglishCopyMatchesTheOwnerSpecAndGuaranteesNothing() throws {
        let en = try strings("en")
        // 2.2.2 리뷰(B1·F4)로 바꾼 문구 — 종전('Update DiveCore on Apple Watch' · 'The version on your watch is older than this iPhone app. Open the App Store on the watch, update DiveCore, then open it once.')은
        //   워치 앱이 업데이트됐지만 아직 안 열린 경우에도 '옛 버전이다'라고 말했다. 오너 승인 필요 — 심사 노트(긴 원본·압축본)가 같은 문장을 인용한다.
        XCTAssertEqual(en["today.watch_update.title"], "Open DiveCore on Apple Watch")
        XCTAssertEqual(en["today.watch_update.body"],
                       "This iPhone has not received current version information from DiveCore on your watch. Open DiveCore on the watch once. If the App Store on the watch offers an update for DiveCore, install it first.")
        let banned = try NSRegularExpression(pattern: #"\b(safe|safer|safely|safety|guarantee[sd]?|prevent[s]?|protect[s]?|trusted|reliable)\b"#, options: .caseInsensitive)
        for key in ["today.watch_update.title", "today.watch_update.body", "watch.app_version.label", "watch.app_version.older_fmt"] {
            let text = try XCTUnwrap(en[key])
            XCTAssertEqual(banned.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, "안전을 보장하는 표현: \(key) — \(text)")
        }
    }

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func strings(_ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(loc) 파싱 실패")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "찾지 못했다: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "찾지 못했다: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }
}
