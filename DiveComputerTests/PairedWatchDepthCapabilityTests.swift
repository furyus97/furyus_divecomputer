//
//  PairedWatchDepthCapabilityTests.swift
//  DiveComputerTests
//
//  2.2 (오너 결정 §15, 2026-09-27) — 아이폰 모드 선택은 페어링된 워치가 보고한 수심 능력을 따른다.
//
//  판정은 워치(WatchDepthCapability)가 하고 applicationContext["watchDepthCapability"]로 보낸다. 아이폰은 읽기만 하고,
//  모르면 막지 않는다(워치가 시작 지점에서 다시 막는다). 두 타깃의 원시값·키가 어긋나면 아이폰이 언제나 '모름'으로
//  읽어 게이트가 조용히 꺼진다 — 그래서 워치 소스와 대조한다. #filePath는 헬퍼의 기본 인자로만 받는다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class PairedWatchDepthCapabilityTests: XCTestCase {

    func testParsingTheWatchContext() {
        typealias C = PairedWatchDepthCapability
        XCTAssertNil(C.from(context: [:]), "키가 없는 context(구버전 워치 앱)를 무언가로 읽었다")
        XCTAssertNil(C.from(context: ["watchDepthCapability": "ultraMaybe"]))
        XCTAssertNil(C.from(context: ["watchDepthCapability": 1]))
        XCTAssertEqual(C.from(context: ["watchDepthCapability": "fullDepth"]), .fullDepth)
        XCTAssertEqual(C.from(context: ["watchDepthCapability": "shallowOnly", "settings": Data()]), .shallowOnly)
        XCTAssertEqual(C.from(context: ["watchDepthCapability": "noDepthGauge"]), .noDepthGauge)
    }

    func testOnlyAReportedLimitedWatchBlocksScuba() {
        typealias C = PairedWatchDepthCapability
        XCTAssertFalse(C.blocksScubaSelection(nil), "보고 전(모름)에 스쿠버를 막았다 — Ultra 사용자가 첫 실행에서 스쿠버를 못 고른다")
        XCTAssertFalse(C.blocksScubaSelection(.fullDepth))
        XCTAssertTrue(C.blocksScubaSelection(.shallowOnly), "수심계 6 m 워치에서 스쿠버를 고를 수 있다")
        XCTAssertTrue(C.blocksScubaSelection(.noDepthGauge))
    }

    // MARK: - 두 타깃의 대조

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

    private func caseNames(in s: String) -> [String] {
        s.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("case ") && !$0.contains("(") && !$0.contains(":") }
            .map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
    }

    func testRawValuesAndTheContextKeyMatchTheWatch() throws {
        let watch = try source("watch Watch App/WatchDepthCapability.swift")
        let phone = try source("DiveComputer/PairedWatchDepthCapability.swift")
        XCTAssertEqual(caseNames(in: watch), ["fullDepth", "shallowOnly", "noDepthGauge"])
        XCTAssertEqual(caseNames(in: phone), caseNames(in: watch), "두 타깃의 원시값이 어긋났다 — 아이폰이 언제나 '모름'으로 읽는다")
        XCTAssertTrue(watch.contains("static let contextKey = \"watchDepthCapability\""))
        XCTAssertEqual(PairedWatchDepthCapability.contextKey, "watchDepthCapability")
        for c in ["fullDepth", "shallowOnly", "noDepthGauge"] {
            XCTAssertNotNil(PairedWatchDepthCapability(rawValue: c), c)
        }
    }

    /// 새 영속 키를 만들지 않는다 — WCSession이 받은 context를 보관한다(계정 삭제 목록에 넣을 개인 데이터도 아니다).
    func testNoNewPersistedKey() throws {
        let phone = compact(try source("DiveComputer/PairedWatchDepthCapability.swift"))
        XCTAssertFalse(phone.contains("UserDefaults"), "아이폰이 수심 능력을 자체 키로 영속한다 — 퍼지·삭제 목록 대상이 된다")
    }

    // MARK: - 배선

    /// 2.2 리뷰(의도적 갱신): 첫 버전(41130bdc)은 '키 없는 context는 기존 값을 지우지 않는다'를 활성화 경로에도 적용해
    ///   값이 한 번 들어오면 지워지지 않았다 — 워치를 바꿔도 이전 워치의 판정이 남았다. 수명 규칙을 표로 고정한다.
    func testTheCapabilityLifecycleNeverCarriesAPreviousWatchsVerdict() {
        typealias C = PairedWatchDepthCapability
        // 활성화: 지금 활성 워치의 보관 context가 정답 — 키가 없으면 모름(이전 값을 받지 않는 시그니처다).
        XCTAssertNil(C.afterActivation(receivedContext: [:]), "활성화 때 키 없는 context를 무언가로 읽었다")
        XCTAssertNil(C.afterActivation(receivedContext: ["settings": Data()]))
        XCTAssertEqual(C.afterActivation(receivedContext: ["watchDepthCapability": "fullDepth"]), .fullDepth)
        XCTAssertEqual(C.afterActivation(receivedContext: ["watchDepthCapability": "shallowOnly"]), .shallowOnly)
        // 같은 워치의 새 context: 키가 있으면 바꾸고, 없으면(구버전 워치 앱의 settings 전송 등) 이미 받은 값을 둔다.
        for current in [nil, .fullDepth, .shallowOnly, .noDepthGauge] as [C?] {
            XCTAssertEqual(C.afterContext([:], current: current), current)
            XCTAssertEqual(C.afterContext(["settings": Data()], current: current), current)
            XCTAssertEqual(C.afterContext(["watchDepthCapability": "fullDepth"], current: current), .fullDepth)
            XCTAssertEqual(C.afterContext(["watchDepthCapability": "noDepthGauge"], current: current), .noDepthGauge)
            XCTAssertEqual(C.afterContext(["watchDepthCapability": "bogus"], current: current), current)
        }
        // 워치 전환·해제: 모름 — 모름은 막지 않는다.
        XCTAssertNil(C.afterWatchChange())
        XCTAssertFalse(C.blocksScubaSelection(C.afterWatchChange()))
    }

    func testThePhoneReadsTheCapabilityOnActivationAndOnEveryContextAndForgetsItOnAWatchChange() throws {
        let wcm = compact(try source("DiveComputer/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("@Published var pairedWatchDepthCapability: PairedWatchDepthCapability?"))
        XCTAssertTrue(wcm.contains("self.setPairedWatchDepthCapability( PairedWatchDepthCapability.afterActivation(receivedContext: received))"),
                      "활성화 때 보관된 context로 덮어쓰지 않는다 — 워치를 바꿔도 이전 워치의 판정이 남는다")
        // 2.2.2 리뷰 B3: 보관 context는 페어링돼 있고 워치 앱이 설치돼 있을 때만 읽는다 — 아니면 빈 context(모름)다.
        XCTAssertTrue(wcm.contains("let received: [String: Any] = (self.isPaired && self.isWatchAppInstalled) ? session.receivedApplicationContext : [:]"),
                      "활성화가 페어링·설치를 보지 않고 보관 context를 읽는다 — 지운 워치 앱의 옛 수심 능력이 남을 수 있다")
        XCTAssertTrue(wcm.contains("self.setPairedWatchDepthCapability( PairedWatchDepthCapability.afterContext(applicationContext, current: self.pairedWatchDepthCapability)) self.handleReceivedMessage(applicationContext)"),
                      "새 context를 받을 때 갱신하지 않는다")
        let deactivate = try XCTUnwrap(wcm.range(of: "func sessionDidDeactivate(_ session: WCSession) {"))
        let body = String(wcm[deactivate.upperBound...].prefix(400))
        let clear = try XCTUnwrap(body.range(of: "self.setPairedWatchDepthCapability(PairedWatchDepthCapability.afterWatchChange())"),
                                  "활성 워치가 바뀔 때(sessionDidDeactivate) 이전 워치의 판정을 지우지 않는다")
        let reactivate = try XCTUnwrap(body.range(of: "session.activate()"))
        XCTAssertLessThan(clear.lowerBound, reactivate.lowerBound, "재활성화 뒤에 지우면 새 워치의 판정을 지운다")
        XCTAssertTrue(wcm.contains("if !session.isPaired || !session.isWatchAppInstalled { self.setPairedWatchDepthCapability(PairedWatchDepthCapability.afterWatchChange()) }"),
                      "페어링 해제·워치 앱 삭제 뒤에도 그 워치의 판정이 남는다")
        // 값을 바꾸는 곳은 setter 하나 — 직접 대입이 늘면 수명 규칙을 우회한다.
        XCTAssertEqual(wcm.components(separatedBy: "pairedWatchDepthCapability = ").count - 1, 1,
                       "pairedWatchDepthCapability에 직접 대입하는 곳이 setter 밖에 생겼다")
        XCTAssertTrue(wcm.contains("private func setPairedWatchDepthCapability(_ capability: PairedWatchDepthCapability?) { guard pairedWatchDepthCapability != capability else { return } pairedWatchDepthCapability = capability"))
    }

    func testTheWatchPublishesItsCapabilityWithoutDroppingOtherContextKeys() throws {
        let wcm = compact(try source("watch Watch App/WatchConnectivityManager.swift"))
        XCTAssertTrue(wcm.contains("self.publishDepthCapabilityContext()"), "워치가 활성화 때 수심 능력을 보내지 않는다")
        let a = try XCTUnwrap(wcm.range(of: "func publishDepthCapabilityContext() {"))
        let body = String(wcm[a.upperBound...].prefix(700))
        XCTAssertTrue(body.contains("var context = session.applicationContext"),
                      "기존 context를 병합하지 않는다 — settings·tankConfig와 신선도 스탬프가 사라진다")
        XCTAssertTrue(body.contains("guard (context[WatchDepthCapability.contextKey] as? String) != raw else { return }"),
                      "값이 같아도 매 활성화마다 context를 다시 보낸다")
        XCTAssertTrue(body.contains("try session.updateApplicationContext(context)"))
    }

    func testThePhoneModePickerBlocksScubaAndExplainsWhy() throws {
        let s = compact(try source("DiveComputer/SettingsView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var diveModeSection: some View {"))
        let body = String(s[a.upperBound...].prefix(3600))
        XCTAssertTrue(body.contains("let scubaBlocked = PairedWatchDepthCapability.blocksScubaSelection(connectivity.pairedWatchDepthCapability)"))
        XCTAssertTrue(body.contains("guard !scubaBlocked else { return } vm.settings.diveMode = .scuba"),
                      "막힌 스쿠버 칩이 여전히 모드를 스쿠버로 바꾼다")
        XCTAssertTrue(body.contains(".disabled(scubaBlocked)"))
        XCTAssertTrue(body.contains("if scubaBlocked { Text(\"dive_mode.scuba_unavailable_watch\".localized)"),
                      "막기만 하고 이유를 말하지 않는다")
    }

    // MARK: - 문구 — 40 m를 말하지 않는다(§15)

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    func testThePickerExplanationExistsInEveryLocaleAndClaimsNoDepthFigure() throws {
        for loc in locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"dive_mode.scuba_unavailable_watch\"") },
                                     "\(loc): 키 없음")
            XCTAssertTrue(line.contains("Apple Watch Ultra"), "\(loc): 무엇이 필요한지 말하지 않는다")
            XCTAssertFalse(line.contains("40"), "\(loc): 전체 엔타이틀먼트 전에 40 m를 말한다 — \(line)")
            XCTAssertFalse(line.contains("%"))
        }
    }
}
