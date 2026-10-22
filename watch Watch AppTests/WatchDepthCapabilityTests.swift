//
//  WatchDepthCapabilityTests.swift
//  watch Watch AppTests
//
//  2.2 (오너 결정 §15, 2026-09-27) — 스쿠버 다이브 컴퓨터는 Apple Watch Ultra에서만 제공한다.
//
//  세 층을 고정한다.
//   1. 판정표(WatchDepthCapability.classify): 모델 식별자 표가 먼저, 전체 엔타이틀먼트 뒤의 CM maximumDepth,
//      그 밖에는 보수적으로(스쿠버 미제공). 표에 없는 새 모델이 스쿠버를 얻지 못하는 것은 의도다.
//   2. 배선: 스쿠버를 **새로 여는** 모든 지점(런처 카드·액션 버튼/Siri/단축어·물속 마운트·로그북 시작·enterReadyMode·
//      설정·온보딩)이 게이트를 거치고, 진행 중 상태(다이브·Ready·hold·수중 복구)는 끊지 않는다.
//   3. 문구: 14개 로케일, 워치 런타임 UIFont로 폭을 재고(잘림·축소 없음), 40 m를 말하지 않는다.
//  #filePath는 헬퍼의 기본 인자로만 받는다 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class WatchDepthCapabilityTests: XCTestCase {

    typealias C = WatchDepthCapability

    // MARK: - 1. 판정표

    func testEveryUltraOffersScubaWhateverCoreMotionSays() {
        XCTAssertEqual(C.ultraModelIdentifiers, ["Watch6,18", "Watch7,5", "Watch7,12", "Watch8,1"])
        for id in C.ultraModelIdentifiers {
            for avail in [false, true] {
                for cm in [nil, 6.0, 40.0] as [Double?] {
                    for evidence in [false, true] {
                        XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: avail, cmMaximumDepthMeters: cm,
                                                  cmDepthEvidenceEnabled: evidence), .fullDepth,
                                       "\(id) (avail \(avail), cm \(String(describing: cm)), evidence \(evidence)): Ultra에서 스쿠버가 닫혔다 — shallow 엔타이틀먼트는 Ultra에서도 6 m를 보고한다")
                    }
                    XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: avail, cmMaximumDepthMeters: cm), .fullDepth)
                }
            }
        }
    }

    /// Series 10·11·12는 CM이 있어도, CM이 무엇을 보고해도 스쿠버를 제공하지 않는다(6 m 하드웨어).
    func testSixMetreSeriesNeverOfferScuba() {
        let series10 = ["Watch7,8", "Watch7,9", "Watch7,10", "Watch7,11"]
        let series11 = ["Watch7,17", "Watch7,18", "Watch7,19", "Watch7,20"]
        let series12 = ["Watch8,2", "Watch8,3", "Watch8,4", "Watch8,5"]
        XCTAssertEqual(C.shallowDepthModelIdentifiers, Set(series10 + series11 + series12))
        for id in series10 + series11 + series12 {
            for avail in [false, true] {
                for cm in [nil, 6.0, 40.0] as [Double?] {
                    let c = C.classify(modelIdentifier: id, submersionAvailable: avail, cmMaximumDepthMeters: cm)
                    XCTAssertEqual(c, .shallowOnly, "\(id): 6 m 기종에 스쿠버 40 m UI가 열린다")
                    XCTAssertFalse(c.offersScuba)
                    // CM 증거 경로를 켜도 표가 이긴다 — 표의 6 m 기종이 40 m를 보고해도 믿지 않는다.
                    XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: avail, cmMaximumDepthMeters: cm,
                                              cmDepthEvidenceEnabled: true), .shallowOnly, "\(id): 표보다 CM 보고가 이겼다")
                }
            }
        }
        XCTAssertTrue(C.ultraModelIdentifiers.isDisjoint(with: C.shallowDepthModelIdentifiers))
    }

    func testWatchesWithoutADepthGaugeAreNoDepthGauge() {
        // Series 9 (Watch7,1–7,4), SE 3 (Watch7,13–7,16), Series 8 (Watch6,14) — Apple: "Not available on SE 3 and Series 9".
        for id in ["Watch7,1", "Watch7,3", "Watch7,4", "Watch7,13", "Watch7,14", "Watch7,15", "Watch7,16", "Watch6,14"] {
            XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: false, cmMaximumDepthMeters: nil), .noDepthGauge, id)
        }
    }

    /// 표에 없는 모델: 수심 하드웨어가 있으면 shallowOnly, 없으면 noDepthGauge — 스쿠버는 열지 않는다.
    ///   2.2 리뷰(의도적 갱신): CM이 40 m를 보고해도 **지금은** fullDepth가 아니다. 'CM > 6.5 m = 40 m 하드웨어'는
    ///   '6 m 하드웨어는 전체 엔타이틀먼트 뒤에도 6 m를 보고한다'는 확인되지 않은 가정에 기대므로 정적 게이트
    ///   (cmMaximumDepthEvidenceEnabled = false) 뒤에 있다. 이 테스트의 첫 버전(41130bdc)은 그 경우 fullDepth를 기대했다.
    func testUnknownModelsNeverOfferScubaWhateverCoreMotionReportsWhileTheEvidenceGateIsOff() {
        XCTAssertFalse(C.cmMaximumDepthEvidenceEnabled,
                       "CM 수심 증거 경로가 켜졌다 — 실기기 Series 10/11/12의 maximumDepth 확인 전에는 6 m 기기에 스쿠버가 열릴 수 있다")
        let unknownIDs: [String?] = ["Watch9,1", "Watch99,99", "", nil]
        for id in unknownIDs {
            XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: true, cmMaximumDepthMeters: nil), .shallowOnly)
            XCTAssertEqual(C.classify(modelIdentifier: id, submersionAvailable: false, cmMaximumDepthMeters: nil), .noDepthGauge)
            for cm in [6.0, 6.5, 6.6, 40.0, 100.0, .nan, .infinity] as [Double] {
                for avail in [false, true] {
                    let c = C.classify(modelIdentifier: id, submersionAvailable: avail, cmMaximumDepthMeters: cm)
                    XCTAssertEqual(c, avail ? .shallowOnly : .noDepthGauge,
                                   "\(String(describing: id)) cm \(cm): 게이트가 꺼져 있는데 CM 보고로 판정이 바뀌었다")
                    XCTAssertFalse(c.offersScuba, "\(String(describing: id)) cm \(cm): 표에 없는 모델에 스쿠버가 열린다")
                }
            }
        }
    }

    /// 게이트를 켠 뒤의 경로(오너가 실기기 확인 후 켠다): 6.5 m 초과만 증거, 경계·NaN·무한은 증거가 아니다.
    func testTheCoreMotionEvidencePathOnceEnabledAcceptsOnlyAFiniteReportAboveTheThreshold() {
        XCTAssertEqual(C.cmFullDepthThresholdMeters, 6.5)
        for id in ["Watch9,1", "Watch99,99", "", nil] as [String?] {
            func on(_ cm: Double?) -> WatchDepthCapability {
                C.classify(modelIdentifier: id, submersionAvailable: true, cmMaximumDepthMeters: cm, cmDepthEvidenceEnabled: true)
            }
            XCTAssertEqual(on(nil), .shallowOnly)
            XCTAssertEqual(on(6.0), .shallowOnly, "shallow 엔타이틀먼트의 6 m 보고를 40 m 증거로 읽었다")
            XCTAssertEqual(on(6.5), .shallowOnly, "경계 6.5 m는 증거가 아니다(초과만)")
            XCTAssertEqual(on(.nan), .shallowOnly)
            XCTAssertEqual(on(.infinity), .shallowOnly)
            XCTAssertEqual(on(40.0), .fullDepth, "켜진 경로가 40 m 보고를 인정하지 않는다")
        }
    }

    // MARK: - 1b. 식별자 출처(2.2 리뷰)

    /// 식별자마다 출처를 적는다. SIM = Xcode 26.6 CoreSimulator 기기 프로필(Apple 배포물), EM = EveryMac 모델별 페이지·
    ///   'All Current Apple Watch' 표. SIM에 없는 식별자는 실기기 확인 목록(owner_actions)에 올라 있다.
    private enum Src: String { case sim = "[SIM]", em = "[EM]" }
    private let provenance: [String: (WatchDepthCapability, Set<Src>)] = [
        "Watch6,18": (.fullDepth, [.sim]),  "Watch7,5": (.fullDepth, [.sim]),
        "Watch7,12": (.fullDepth, [.sim]),  "Watch8,1": (.fullDepth, [.sim, .em]),
        "Watch7,8": (.shallowOnly, [.sim]), "Watch7,9": (.shallowOnly, [.sim]),
        "Watch7,10": (.shallowOnly, [.em]), "Watch7,11": (.shallowOnly, [.em]),
        "Watch7,17": (.shallowOnly, [.sim, .em]), "Watch7,18": (.shallowOnly, [.sim]),
        "Watch7,19": (.shallowOnly, [.em]), "Watch7,20": (.shallowOnly, [.em]),
        "Watch8,2": (.shallowOnly, [.em]),  "Watch8,3": (.shallowOnly, [.sim, .em]),
        "Watch8,4": (.shallowOnly, [.sim, .em]), "Watch8,5": (.shallowOnly, [.em]),
    ]
    /// 실기기 uname으로 확인할 식별자 — 시뮬레이터 프로필에 없어 제3자 자료만 근거다.
    private let needsRealDeviceCheck: Set<String> = ["Watch7,10", "Watch7,11", "Watch7,19", "Watch7,20", "Watch8,2", "Watch8,5"]

    func testEveryTableIdentifierHasADocumentedSource() throws {
        XCTAssertEqual(C.ultraModelIdentifiers, Set(provenance.filter { $0.value.0 == .fullDepth }.keys),
                       "Ultra 표가 출처 표와 다르다 — 새 식별자에 출처를 적지 않았다")
        XCTAssertEqual(C.shallowDepthModelIdentifiers, Set(provenance.filter { $0.value.0 == .shallowOnly }.keys),
                       "6 m 표가 출처 표와 다르다 — 새 식별자에 출처를 적지 않았다")
        XCTAssertEqual(Set(provenance.filter { !$0.value.1.contains(.sim) }.keys), needsRealDeviceCheck,
                       "시뮬레이터 프로필에 없는 식별자가 실기기 확인 목록과 다르다")
        // 소스의 각 식별자 줄이 같은 출처 표지를 단다(주석이 곧 근거 목록이다 — compact 이전 원문에서 줄 단위로 본다).
        let lines = try source("WatchDepthCapability.swift").split(separator: "\n").map(String.init)
        for (id, entry) in provenance {
            let line = try XCTUnwrap(lines.first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\"\(id)\",") },
                                     "\(id): 표에 한 줄로 없다")
            for tag in [Src.sim, .em] {
                XCTAssertEqual(line.contains(tag.rawValue), entry.1.contains(tag), "\(id): 출처 표지 \(tag.rawValue)가 어긋났다 — \(line)")
            }
        }
    }

    /// 로컬 Xcode의 CoreSimulator 기기 프로필(Apple 배포물)과 표를 대조한다 — 새 Xcode가 식별자를 바꾸거나 새 기종을
    ///   더하면 여기서 드러난다. 프로필 폴더가 없는 환경에서는 건너뛴다.
    func testTheLocalSimulatorDeviceProfilesAgreeWithTheTable() throws {
        let dir = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Profiles/DeviceTypes")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            throw XCTSkip("CoreSimulator 기기 프로필 폴더를 읽을 수 없다")
        }
        var seen: [String: String] = [:]
        for name in names where name.hasPrefix("Apple Watch") && name.hasSuffix(".simdevicetype") {
            let plist = dir.appendingPathComponent(name).appendingPathComponent("Contents/Resources/profile.plist")
            guard let data = try? Data(contentsOf: plist),
                  let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let id = dict["modelIdentifier"] as? String else { continue }
            seen[id] = name
            if name.hasPrefix("Apple Watch Ultra") {
                XCTAssertTrue(C.ultraModelIdentifiers.contains(id), "\(name) → \(id): Ultra 표에 없다 — 이 Ultra에서 스쿠버가 닫힌다")
            } else if ["Apple Watch Series 10", "Apple Watch Series 11", "Apple Watch Series 12"].contains(where: { name.hasPrefix($0) }) {
                XCTAssertTrue(C.shallowDepthModelIdentifiers.contains(id), "\(name) → \(id): 6 m 표에 없다")
            } else {
                XCTAssertFalse(C.classify(modelIdentifier: id, submersionAvailable: false, cmMaximumDepthMeters: nil).offersScuba,
                               "\(name) → \(id): 수심계 없는 기종이 스쿠버를 제공한다")
            }
        }
        guard !seen.isEmpty else { throw XCTSkip("Apple Watch 기기 프로필이 없다") }
        for (id, entry) in provenance where entry.1.contains(.sim) {
            XCTAssertNotNil(seen[id], "\(id): [SIM]으로 적었는데 로컬 시뮬레이터 프로필에 없다")
        }
    }

    func testOnlyFullDepthOffersScubaAndFreedivingIsNeverGated() {
        XCTAssertEqual(C.allCases.filter(\.offersScuba), [.fullDepth])
        for c in C.allCases {
            XCTAssertEqual(C.scubaStartAllowed(mode: .scuba, capability: c), c == .fullDepth, "\(c)")
            XCTAssertTrue(C.scubaStartAllowed(mode: .freedive, capability: c),
                          "\(c): 프리다이빙까지 막았다 — STA·DYN·얕은 수심 종목은 오늘 동작하는 곳에서 그대로여야 한다")
        }
    }

    /// 살아 있는 스쿠버 상태가 있으면 어떤 기기에서도 다이브 화면을 닫지 않는다(진행 중 상태를 끊지 않는다).
    func testTheIdleScubaViewCloseNeverCutsALiveState() {
        for mode in DiveMode.allCases {
            for c in C.allCases {
                XCTAssertFalse(C.closesIdleScubaView(mode: mode, capability: c, liveScubaState: true),
                               "\(mode)/\(c): 진행 중 다이브·Ready·hold·복구를 닫는다")
                XCTAssertEqual(C.closesIdleScubaView(mode: mode, capability: c, liveScubaState: false),
                               mode == .scuba && c != .fullDepth, "\(mode)/\(c)")
            }
        }
    }

    /// 테스트 호스트(Ultra 시뮬레이터)는 Ultra로 판정된다 — 시뮬레이터에서는 SIMULATOR_MODEL_IDENTIFIER를 읽는다.
    ///   이게 깨지면 모든 캡처·promoDepth 검증이 설명 카드에 막힌다.
    func testTheSimulatorHostReportsItsModel() {
        let id = C.modelIdentifier
        XCTAssertNotNil(id, "모델 식별자를 읽지 못한다")
        if let id, C.ultraModelIdentifiers.contains(id),
           UserDefaults.standard.string(forKey: "DiveCoreDepthCapability") == nil {
            XCTAssertEqual(C.current, .fullDepth, "Ultra 시뮬레이터(\(id))가 스쿠버를 제공하지 않는다고 판정된다")
        }
    }

    // MARK: - 2. 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App").appendingPathComponent(name),
                   encoding: .utf8)
    }

    /// 주석 줄을 걷어내고 공백을 한 칸으로 — 소스 계약 비교용.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: start), "시작 표지 없음: \(start)")
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), "끝 표지 없음: \(end)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func position(_ needle: String, in s: String) throws -> String.Index {
        try XCTUnwrap(s.range(of: needle), "없음: \(needle)").lowerBound
    }

    func testTheLauncherGatesEveryScubaEntry() throws {
        let root = compact(try source("WatchRootView.swift"))
        XCTAssertTrue(root.contains("private var depthCapability: WatchDepthCapability { WatchDepthCapability.current }"))
        XCTAssertTrue(root.contains("private var scubaStartAllowed: Bool { WatchDepthCapability.scubaStartAllowed(mode: effectiveDiveMode, capability: depthCapability) }"))

        // 액션 버튼·Siri·단축어(.ForceDiveStart): 다이브 화면이 없을 때 스쿠버 Ready를 무장하기 전에 막는다.
        let force = try slice(root, from: ".onReceive(NotificationCenter.default.publisher(for: .ForceDiveStart)) { _ in",
                              to: ".onReceive(NotificationCenter.default.publisher(for: .DiveStateChanged))")
        // 2.2 통합 w2 — 의도적 갱신: 권한 레인(§14)이 '다이브 화면이 떠 있으면 반환'을 핸들러 맨 앞으로 옮기고
        //   '다이빙 중' 조건을 더했다(Ready·다이빙 중 버튼마다 "Pro 필요" 배너가 뜨던 결함). 계약(그 가드가 기기 게이트보다 먼저)은 그대로다.
        let showing = try position("guard !showDiveMainView && !settingsManager.isDivingActive else { return }", in: force)
        let gate = try position("guard scubaStartAllowed else {", in: force)
        let arm = try position("UserDefaults.standard.set(true, forKey: \"LaunchInReadyMode\")", in: force)
        XCTAssertLessThan(showing, gate, "다이브 화면이 떠 있을 때(세션 중) 판단은 DiveMainView 몫이다 — 그 앞에서 막으면 세션 버튼이 죽는다")
        XCTAssertLessThan(gate, arm, "게이트보다 먼저 Ready를 무장한다 — 6 m 워치에서 40 m 계기가 뜬다")
        XCTAssertTrue(force[gate...].prefix(400).contains("return }"), "게이트가 돌아가지 않는다")

        // 물속 자동 마운트: 동결된 판정(shouldMountDiveView) 뒤, Ready 무장 앞.
        let mount = try slice(root, from: "private func mountDiveViewIfUnderwater(reason: String, submerged: Bool = false) {",
                              to: "private let primaryCardHeight")
        let lockSig = try position("let lock = UnderwaterAutoMount.lockSignal(", in: mount)
        let should = try position("guard UnderwaterAutoMount.shouldMountDiveView(", in: mount)
        let mountGate = try position("guard scubaStartAllowed else {", in: mount)
        let ready = try position("if UnderwaterAutoMount.mountRequestsReady(isScuba: effectiveDiveMode == .scuba) {", in: mount)
        let show = try position("showDiveMainView = true", in: mount)
        XCTAssertLessThan(lockSig, mountGate, "잠금 억제 상태 갱신보다 먼저 돌아가면 억제 상태가 어긋난다(동결 영역)")
        XCTAssertLessThan(should, mountGate)
        XCTAssertLessThan(mountGate, ready, "6 m 워치에서 물속 마운트가 스쿠버 Ready를 무장한다")
        XCTAssertLessThan(mountGate, show)

        // 로그북의 다이빙 시작(스쿠버 idle 계기로 들어가는 경로).
        let logbook = try slice(root, from: "NavigationLink(destination: WatchLogbookView(onStartDive: {", to: "menuRow(")
        XCTAssertLessThan(try position("guard scubaStartAllowed else {", in: logbook), try position("showDiveMainView = true", in: logbook))

        // 런처 카드: 스쿠버 불가면 시작하지 않는 카드.
        XCTAssertTrue(root.contains("if scubaStartAllowed { availableStartDiveCard } else { scubaUnavailableCard }"))
        let card = try slice(root, from: "private var scubaUnavailableCard: some View {", to: "private var availableStartDiveCard: some View {")
        XCTAssertTrue(card.contains("showScubaUnavailable = true"))
        XCTAssertFalse(card.contains("LaunchInReadyMode"), "스쿠버 불가 카드가 Ready를 무장한다")
        XCTAssertFalse(card.contains("showDiveMainView = true"), "스쿠버 불가 카드가 다이브 화면을 연다")
        XCTAssertTrue(root.contains(".sheet(isPresented: $showScubaUnavailable) { ScubaUnavailableView() }"))
    }

    func testReadyRefusesAndTheDiveViewClosesOnlyWithoutALiveState() throws {
        let main = compact(try source("DiveMainView.swift"))
        let ready = try slice(main, from: "private func enterReadyMode() {", to: "private func cancelReadyMode() {")
        let notDiving = try position("guard !isDiving else { return }", in: ready)
        let gate = try position("guard WatchDepthCapability.current.offersScuba else {", in: ready)
        XCTAssertLessThan(notDiving, gate)
        for later in ["isReadyMode = true", "WKInterfaceDevice.current().enableWaterLock()", "startExtendedRuntimeSession()"] {
            XCTAssertLessThan(gate, try position(later, in: ready), "\(later)가 게이트보다 먼저다")
        }

        let setup = try position("setupSessionController()", in: main)
        let close = try position("if WatchDepthCapability.closesIdleScubaView(", in: main)
        let perms = try position("sensorManager.requestPermissions { [self] success in", in: main)
        XCTAssertLessThan(setup, close, "복원 전에 판정하면 복구할 다이브의 화면을 닫는다 — 진행 중 상태를 끊는다")
        XCTAssertLessThan(close, perms)
        let block = String(main[close...].prefix(1000))
        XCTAssertTrue(block.contains("liveScubaState: isDiving || isReadyMode || sessionController.sensorLostHoldActive || sessionController.pendingUnderwaterRecovery"),
                      "살아 있는 상태의 한 축이 빠졌다")
        XCTAssertTrue(block.contains("NotificationCenter.default.post(name: .ExitDiveView, object: nil) return }"))
    }

    func testSettingsAndOnboardingCannotSelectScubaOnALimitedWatch() throws {
        let settings = compact(try source("WatchSettingsView.swift"))
        XCTAssertTrue(settings.contains("if mode == .scuba && !scubaOffered { scubaUnavailableOptionRow(isSelected: settingsManager.settings.diveMode == .scuba) } else {"))
        XCTAssertTrue(settings.contains("private var showsScubaSettings: Bool { isScubaMode && scubaOffered }"))
        XCTAssertEqual(settings.components(separatedBy: "if showsScubaSettings {").count - 1, 3, "스쿠버 전용 설정 세 섹션이 게이트를 거치지 않는다")
        XCTAssertFalse(settings.contains("if isScubaMode {"))
        let row = try slice(settings, from: "private func scubaUnavailableOptionRow(isSelected: Bool) -> some View {",
                            to: "private func settingsOptionButton(")
        XCTAssertTrue(row.contains("Button { showScubaUnavailableAlert = true } label: {"))
        XCTAssertFalse(row.contains("selectDiveMode"), "고를 수 없는 행이 모드를 바꾼다")
        XCTAssertFalse(row.contains("diveMode ="), "고를 수 없는 행이 모드를 바꾼다")

        let onboarding = compact(try source("WatchOnboardingView.swift"))
        XCTAssertTrue(onboarding.contains("guard scubaOffered else { showScubaUnavailableAlert = true return } settingsManager.settings.diveMode = .scuba"),
                      "온보딩 스쿠버 카드가 6 m 워치에서 모드를 스쿠버로 바꾼다")
        XCTAssertTrue(onboarding.contains("Text(scubaOffered ? \"onboarding.scuba_desc\".localized : \"device.scuba_unavailable.card\".localized)"))
    }

    /// 설명 시트의 '프리다이빙 사용'은 설정·온보딩과 같은 안전 고지를 거친다 — 세 진입점이 같은 문서에 동의를 받는다.
    func testTheExplanationSheetSwitchesToFreedivingThroughTheSameSafetyNotice() throws {
        let sheet = compact(try source("ScubaUnavailableView.swift"))
        XCTAssertTrue(sheet.contains("if FreediveSafetyNotice.acceptedVersion < FreediveSafetyNotice.currentVersion { pendingFreediveSafetyNotice = true } else {"))
        XCTAssertTrue(sheet.contains("FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion) settingsManager.settings.diveMode = .freedive"))
        for key in ["disclaimer.point5_title", "disclaimer.point5_desc", "disclaimer.accept"] {
            XCTAssertTrue(sheet.contains(key), key)
        }
        XCTAssertFalse(sheet.contains("40"), "설명 화면이 40 m를 말한다(§15 — 전체 엔타이틀먼트 전)")
    }

    func testCoreMotionMaximumDepthFeedsTheDecisionAndTheFrozenFilesAreUntouched() throws {
        let wsm = compact(try source("WaterSubmersionManager.swift"))
        XCTAssertTrue(wsm.contains("if meters.isFinite, meters > 0 { WatchDepthCapability.observedCMMaximumDepthMeters = meters }"))
        // 워터락 동결 영역(2026-09-26)은 이 게이트를 모른다 — 게이트는 호출부에만 있다.
        for frozen in ["UnderwaterAutoMount.swift", "RuntimeSessionStartPolicy.swift", "ScubaSurfaceEndPolicy.swift", "DiveRuntimeSession.swift"] {
            XCTAssertFalse(try source(frozen).contains("WatchDepthCapability"), "\(frozen): 동결된 워터락 코드에 기기 게이트가 들어갔다")
        }
    }

    // MARK: - 3. 문구

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]
    private let keys = ["device.scuba_unavailable.title", "device.scuba_unavailable.card", "device.scuba_unavailable.body",
                        "device.scuba_unavailable.use_freedive", "device.scuba_unavailable.hint"]

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func font(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f, .kern: kern]).width
    }

    /// 탐욕 줄바꿈 줄 수. 공백 없는 CJK는 글자 단위. 한 토큰이 폭보다 넓으면 nil(= 단어 중간에서 끊긴다).
    private func lineCount(_ text: String, _ f: UIFont, width limit: CGFloat, locale: String) -> Int? {
        var lines = 0
        for paragraph in text.components(separatedBy: "\n") {
            let tokens: [String] = cjk.contains(locale) ? paragraph.map(String.init)
                                                        : paragraph.split(separator: " ").map(String.init)
            let joiner = cjk.contains(locale) ? "" : " "
            var current = ""
            lines += 1
            for t in tokens {
                if width(t, f) > limit { return nil }
                let candidate = current.isEmpty ? t : current + joiner + t
                if width(candidate, f) <= limit { current = candidate } else { lines += 1; current = t }
            }
        }
        return lines
    }

    func testEveryKeyExistsTranslatedAndClaimsNoDepthFigure() throws {
        for loc in locales {
            for key in keys {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc): \(key) 비어 있음")
                XCTAssertFalse(v.contains("%"), "\(loc): \(key) — 호출부는 인자를 넘기지 않는다")
                XCTAssertFalse(v.contains("40"), "\(loc): \(key) — 전체 엔타이틀먼트 전에 40 m를 말한다(§15)")
                if loc != "en" { XCTAssertNotEqual(v, try value(key, "en"), "\(loc): \(key) 번역되지 않았다") }
            }
            for key in ["device.scuba_unavailable.card", "device.scuba_unavailable.body", "device.scuba_unavailable.hint"] {
                XCTAssertTrue(try value(key, loc).contains("Apple Watch Ultra"), "\(loc): \(key)가 무엇이 필요한지 말하지 않는다")
            }
        }
    }

    /// 런처 카드: 'SCUBA'는 한 줄, 부제는 두 줄 안(축소 없음) — 카드 폭 193pt에서 패딩·아이콘·간격을 뺀 열.
    func testTheLauncherCardFitsWithoutTruncation() throws {
        let column = LauncherLayout.unavailableCardTextWidth
        XCTAssertEqual(column, 143)
        XCTAssertLessThanOrEqual(width("SCUBA", font(24, .bold, rounded: true), kern: 0.5), column)
        let f = font(LauncherLayout.unavailableCardSubtitleSize, .semibold, rounded: true)
        for loc in locales {
            let t = try value("device.scuba_unavailable.card", loc)
            let n = try XCTUnwrap(lineCount(t, f, width: column, locale: loc), "\(loc) '\(t)': 한 단어가 열보다 넓다")
            XCTAssertLessThanOrEqual(n, LauncherLayout.unavailableCardSubtitleLines, "\(loc) '\(t)': \(n)줄 — 잘린다")
        }
    }

    /// 온보딩 스쿠버 카드의 설명 자리(스크롤 없는 한 장) — 기존 설명과 같은 두 줄 한도.
    func testTheOnboardingCardDescriptionFitsTwoLines() throws {
        let f = font(OnboardingModeCardLayout.descriptionSize, .bold)
        for loc in locales {
            let t = try value("device.scuba_unavailable.card", loc)
            let n = try XCTUnwrap(lineCount(t, f, width: OnboardingModeCardLayout.textColumnWidth, locale: loc),
                                  "\(loc) '\(t)': 한 단어가 열보다 넓다")
            XCTAssertLessThanOrEqual(n, 2, "\(loc) '\(t)': \(n)줄 — 카드가 페이지 밖으로 밀린다")
        }
    }

    /// 런처 안내 배너(두 줄 제한)와 다이브 화면 토스트(WatchTopBannerText) — 끝의 'Apple Watch Ultra'가 잘리면 안 된다.
    ///   배너 글자 폭 = 205 − 바깥 패딩 8×2 − 안쪽 패딩 10×2 − 아이콘(12pt 심볼 ≈ 14) − 간격 6 = 149pt.
    func testTheHintBannerAndToastFit() throws {
        let root = compact(try source("WatchRootView.swift"))
        let banner = try slice(root, from: "private func hintBanner(text: String, icon: String, color: Color) -> some View {",
                               to: "private var mainCardNavigation: some View {")
        XCTAssertTrue(banner.contains(".font(.system(size: 11, weight: .semibold, design: .rounded))"))
        XCTAssertTrue(banner.contains(".lineLimit(2)"))
        XCTAssertTrue(banner.contains(".padding(.horizontal, 10)") && banner.contains(".padding(.horizontal, 8)"))
        let bannerWidth: CGFloat = 205 - 2 * 8 - 2 * 10 - 14 - 6
        let bannerFont = font(11, .semibold, rounded: true)
        let toastFont = font(11, .semibold)
        for loc in locales {
            let t = try value("device.scuba_unavailable.hint", loc)
            let n = try XCTUnwrap(lineCount(t, bannerFont, width: bannerWidth, locale: loc), "\(loc) '\(t)'")
            XCTAssertLessThanOrEqual(n, 2, "\(loc) '\(t)': 배너에서 \(n)줄 — 'Apple Watch Ultra'가 잘린다")
            let m = try XCTUnwrap(lineCount(t, toastFont, width: WatchTopBannerText.toastTextWidth, locale: loc), "\(loc) '\(t)'")
            XCTAssertLessThanOrEqual(m, WatchTopBannerText.toastLines, "\(loc) '\(t)': 토스트에서 \(m)줄")
        }
    }

    /// 감싸는 문구(설정 행 부제·설명 시트)는 줄 수 제한이 없다 — 한 단어가 열보다 넓지만 않으면 잘리지 않는다.
    func testWrappingTextsHaveNoTokenWiderThanTheirColumn() throws {
        // 설정 행: 205 − 섹션 바깥 8×2 − 안쪽 8×2 − 행 패딩 10×2 − 체크(≈12) − 간격 8 = 133pt, 11pt medium.
        let rowWidth: CGFloat = 205 - 16 - 16 - 20 - 12 - 8
        // 설명 시트: 205 − 좌우 8×2 = 189pt.
        let sheetWidth: CGFloat = 205 - 16
        for loc in locales {
            let card = try value("device.scuba_unavailable.card", loc)
            let rows = try XCTUnwrap(lineCount(card, font(11, .medium), width: rowWidth, locale: loc), "\(loc) '\(card)'")
            XCTAssertLessThanOrEqual(rows, 3, "\(loc) '\(card)': 설정 행 부제가 \(rows)줄")
            XCTAssertNotNil(lineCount(try value("device.scuba_unavailable.title", loc), font(16, .bold), width: sheetWidth, locale: loc), loc)
            XCTAssertNotNil(lineCount(try value("device.scuba_unavailable.body", loc), font(13, .regular), width: sheetWidth, locale: loc), loc)
            XCTAssertNotNil(lineCount(try value("device.scuba_unavailable.use_freedive", loc), font(14, .semibold), width: sheetWidth, locale: loc), loc)
        }
    }
}
