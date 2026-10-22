//
//  SurfaceWidgetContractTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 위젯/컴플리케이션 배선의 구성 계약(프로젝트 파일·entitlements·소스). 실행해서는 볼 수 없는 것들이다:
//   C1 App Group이 네 타깃(아이폰 앱·NoFlyWidget·워치 앱·DiveCoreComplications)의 entitlements에 모두 있고
//      코드의 SurfaceWidgetStore.appGroupID와 같다. 하나라도 빠지면 그 쪽 위젯은 조용히 '다이브 없음'만 그린다.
//   C2 DiveCoreComplications 타깃 — watchOS 10, 번들 ID, 워치 앱에 PlugIns로 임베드, 의존성, WidgetKit 확장점.
//   C3 SurfaceWidgetKit 공유 폴더가 네 타깃에 모두 속한다.
//   C4 Live Activity — 판정 문구(FLY OK/FLIGHT SAFE/FLY AT) 제거, Smart Stack(.small) 패밀리, 속성 파일 byte-identical.
//   C5 워치 기록 시점 — finalize에서 1회, 다이브 중 10초 주기 persistDiveState에는 없다. 원격 초기화는 스냅샷을 지운다.
//   C6 위젯 토큰 = SlateTokens(다크) 값.
//

import XCTest
@testable import DiveComputer

final class SurfaceWidgetContractTests: XCTestCase {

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

    private func body(of function: String, in src: String) throws -> String {
        let start = try XCTUnwrap(src.range(of: function), "함수 없음: \(function)")
        var depth = 0
        var began = false
        var idx = start.upperBound
        while idx < src.endIndex {
            let c = src[idx]
            if c == "{" { depth += 1; began = true }
            if c == "}" { depth -= 1; if began && depth == 0 { return String(src[start.lowerBound...idx]) } }
            idx = src.index(after: idx)
        }
        XCTFail("본문 끝을 찾지 못함: \(function)")
        return ""
    }

    // MARK: - C1

    func testC1_appGroupIsInAllFourEntitlementsAndMatchesTheCode() throws {
        let files = ["DiveComputer/DiveComputer.entitlements",
                     "NoFlyWidget/NoFlyWidget.entitlements",
                     "watch Watch App/watch Watch App.entitlements",
                     "DiveCoreComplications/DiveCoreComplications.entitlements"]
        for f in files {
            let url = repoRoot().appendingPathComponent(f)
            let plist = try XCTUnwrap(NSDictionary(contentsOf: url), "\(f) 파싱 실패")
            let groups = plist["com.apple.security.application-groups"] as? [String]
            XCTAssertEqual(groups, [SurfaceWidgetStore.appGroupID], "\(f)의 App Group이 코드와 다르다")
        }
        XCTAssertEqual(SurfaceWidgetStore.appGroupID, "group.furyus.dev.DiveComputer1")
        // 워치 앱의 기존 권한(HealthKit·수심 센서)이 그대로다 — entitlements 편집이 깨뜨리면 수심이 사라진다.
        let watch = try XCTUnwrap(NSDictionary(contentsOf: repoRoot().appendingPathComponent(files[2])))
        XCTAssertEqual(watch["com.apple.developer.submerged-shallow-depth-and-pressure"] as? Bool, true)
        XCTAssertEqual(watch["com.apple.developer.healthkit"] as? Bool, true)
        let phone = try XCTUnwrap(NSDictionary(contentsOf: repoRoot().appendingPathComponent(files[0])))
        XCTAssertEqual(phone["com.apple.developer.icloud-services"] as? [String], ["CloudKit"])
    }

    func testC1_extensionsPointTheirSigningAtTheEntitlementFiles() throws {
        let pbx = try source("DiveComputer.xcodeproj/project.pbxproj")
        XCTAssertEqual(pbx.components(separatedBy: "CODE_SIGN_ENTITLEMENTS = NoFlyWidget/NoFlyWidget.entitlements;").count - 1, 2,
                       "NoFlyWidget의 Debug/Release 모두 entitlements를 가리켜야 한다")
        XCTAssertEqual(pbx.components(separatedBy: "CODE_SIGN_ENTITLEMENTS = DiveCoreComplications/DiveCoreComplications.entitlements;").count - 1, 2)
    }

    // MARK: - C2

    func testC2_complicationTargetIsConfiguredAndEmbeddedInTheWatchApp() throws {
        let pbx = try source("DiveComputer.xcodeproj/project.pbxproj")
        XCTAssertEqual(pbx.components(separatedBy: "PRODUCT_BUNDLE_IDENTIFIER = furyus.dev.DiveComputer1.watchkitapp.complications;").count - 1, 2)
        XCTAssertEqual(pbx.components(separatedBy: "INFOPLIST_FILE = DiveCoreComplicationsInfo.plist;").count - 1, 2)

        let target = try body(of: "/* DiveCoreComplications */ = {\n\t\t\tisa = PBXNativeTarget;", in: pbx)
        XCTAssertTrue(target.contains("productType = \"com.apple.product-type.app-extension\";"))
        XCTAssertTrue(target.contains("/* SurfaceWidgetKit */"))

        let watchTarget = try body(of: "/* watch Watch App */ = {\n\t\t\tisa = PBXNativeTarget;", in: pbx)
        XCTAssertTrue(watchTarget.contains("/* Embed Foundation Extensions */"), "워치 앱에 임베드 단계가 없다")
        XCTAssertTrue(watchTarget.contains("/* PBXTargetDependency */"), "워치 앱이 컴플리케이션에 의존하지 않는다")

        // 임베드 단계: PlugIns(13), 컴플리케이션 appex
        let embedID = "EE2200042F50000000000004"
        let embed = try body(of: "\(embedID) /* Embed Foundation Extensions */ = {", in: pbx)
        XCTAssertTrue(embed.contains("dstSubfolderSpec = 13;"))
        XCTAssertTrue(embed.contains("DiveCoreComplications.appex in Embed Foundation Extensions"))

        // 배포 타깃 — 두 구성 모두 watchOS 10
        for cfg in ["EE22000C2F5000000000000C /* Debug */", "EE22000D2F5000000000000D /* Release */"] {
            let b = try body(of: "\(cfg) = {", in: pbx)
            XCTAssertTrue(b.contains("WATCHOS_DEPLOYMENT_TARGET = 10.0;"), "\(cfg): watchOS 10이 아니다")
            XCTAssertTrue(b.contains("SDKROOT = watchos;"))
            XCTAssertTrue(b.contains("SKIP_INSTALL = YES;"))
        }

        let info = try XCTUnwrap(NSDictionary(contentsOf: repoRoot().appendingPathComponent("DiveCoreComplicationsInfo.plist")))
        let ext = try XCTUnwrap(info["NSExtension"] as? [String: Any])
        XCTAssertEqual(ext["NSExtensionPointIdentifier"] as? String, "com.apple.widgetkit-extension")
    }

    func testC2_bundlesRegisterTheNewWidgets() throws {
        let ios = compact(try source("NoFlyWidget/NoFlyWidgetBundle.swift"))
        XCTAssertTrue(ios.contains("NoFlyLiveActivityWidget() SurfaceMinimumWaitWidget() SurfaceIntervalWidget()"))
        let watch = compact(try source("DiveCoreComplications/DiveCoreComplicationsBundle.swift"))
        XCTAssertTrue(watch.contains("@main struct DiveCoreComplicationsBundle: WidgetBundle"))
        XCTAssertTrue(watch.contains("SurfaceMinimumWaitWidget() SurfaceIntervalWidget() DiveCoreLauncherWidget()"))
    }

    // MARK: - C3

    func testC3_sharedFolderIsCompiledByAllFourTargets() throws {
        let pbx = try source("DiveComputer.xcodeproj/project.pbxproj")
        for name in ["DiveComputer", "watch Watch App", "NoFlyWidgetExtension", "DiveCoreComplications"] {
            let t = try body(of: "/* \(name) */ = {\n\t\t\tisa = PBXNativeTarget;", in: pbx)
            XCTAssertTrue(t.contains("EE2200062F50000000000006 /* SurfaceWidgetKit */"),
                          "\(name)이(가) SurfaceWidgetKit를 컴파일하지 않는다")
        }
    }

    // MARK: - C4

    func testC4_liveActivityNoLongerSpeaksAsAMedicalVerdict() throws {
        let w = compact(try source("NoFlyWidget/NoFlyLiveActivityWidget.swift"))
        for banned in ["nfL(\"FLY OK\")", "\"TIME UNTIL FLIGHT SAFE\"", "nfL(\"FLY AT\")", "? \"FLY OK\""] {
            XCTAssertFalse(w.contains(banned), "판정 문구가 남아 있다: \(banned)")
        }
        XCTAssertTrue(w.contains("nfL(isCleared ? \"MIN. WAIT ENDED\" : \"MIN. WAIT ENDS IN\")"))
        XCTAssertTrue(w.contains("label: nfL(\"MIN. WAIT ENDS\")"))
        XCTAssertTrue(w.contains("Text(nfL(\"MIN. ENDED\"))"))
    }

    func testC4_liveActivityAppearsInTheWatchSmartStack() throws {
        let w = compact(try source("NoFlyWidget/NoFlyLiveActivityWidget.swift"))
        XCTAssertTrue(w.contains(".supplementalActivityFamilies([.small])"))
        XCTAssertTrue(w.contains("if activityFamily == .small { SmallWatchActivityView(context: context) } else { LockScreenView(context: context) }"))
        XCTAssertTrue(w.contains("ActivityFamilyRouter(context: context) .activityBackgroundTint(DC.bgDeep)"))
    }

    func testC4_activityAttributesStayByteIdenticalAcrossTargets() throws {
        let a = try Data(contentsOf: repoRoot().appendingPathComponent("DiveComputer/NoFlyActivityAttributes.swift"))
        let b = try Data(contentsOf: repoRoot().appendingPathComponent("NoFlyWidget/NoFlyActivityAttributes.swift"))
        XCTAssertEqual(a, b, "ActivityKit IPC — 두 사본이 달라지면 위젯이 활동을 디코드하지 못한다")
    }

    // MARK: - C5

    func testC5_watchWritesTheSnapshotAtFinalizeButNotEveryTenSeconds() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        let finalize = compact(try body(of: "private func finalizeScubaDiveEnd(logMessage: String)", in: src))
        XCTAssertTrue(finalize.contains("persistDiveState() WatchSurfaceWidgetSync.scheduleRefresh()"),
                      "다이브 finalize가 NoFlyEngine 결과를 영속한 직후 컴플리케이션 스냅샷을 쓰지 않는다")
        let persist = compact(try body(of: "private func persistDiveState()", in: src))
        XCTAssertFalse(persist.contains("WatchSurfaceWidgetSync"),
                       "persistDiveState는 다이브 중 10초마다 불린다 — 거기서 SwiftData 조회·위젯 리로드를 하면 안 된다")
        XCTAssertEqual(compact(src).components(separatedBy: "WatchSurfaceWidgetSync.").count - 1, 1,
                       "DiveMainView의 기록 호출은 finalize 한 곳뿐이어야 한다")
    }

    func testC5_scenePhaseRefreshSkipsLiveSessionsAndRemoteWipeClears() throws {
        let sync = compact(try source("watch Watch App/WatchSurfaceWidgetSync.swift"))
        XCTAssertTrue(sync.contains("guard phase != .inactive, !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else { return }"))
        let wcm = compact(try source("watch Watch App/WatchConnectivityManager.swift"))
        let wipe = try body(of: "private func performRemoteWipe(_ command: RemoteWipeCommand)", in: wcm)
        XCTAssertTrue(wipe.contains("WatchSurfaceWidgetSync.clearForRemoteWipe()"), "원격 계정 삭제가 컴플리케이션 스냅샷을 남긴다")
        let app = compact(try source("watch Watch App/watchApp.swift"))
        XCTAssertTrue(app.contains("WatchRootView() .modifier(WatchSurfaceWidgetSyncModifier())"))
    }

    // MARK: - C7

    /// App Group UserDefaults는 'required reason API'다 — 읽고 쓰는 네 번들 모두 1C8F.1(같은 App Group 전용)을 선언한다.
    ///   빠지면 App Store Connect가 업로드에 ITMS-91053 경고를 붙인다.
    func testC7_privacyManifestsDeclareAppGroupDefaultsAccess() throws {
        for f in ["DiveComputer/PrivacyInfo.xcprivacy", "watch Watch App/PrivacyInfo.xcprivacy",
                  "NoFlyWidget/PrivacyInfo.xcprivacy", "DiveCoreComplications/PrivacyInfo.xcprivacy"] {
            let plist = try XCTUnwrap(NSDictionary(contentsOf: repoRoot().appendingPathComponent(f)), "\(f) 없음/파싱 실패")
            let types = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]], f)
            let defaults = types.first { ($0["NSPrivacyAccessedAPIType"] as? String) == "NSPrivacyAccessedAPICategoryUserDefaults" }
            let reasons = defaults?["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
            XCTAssertTrue(reasons.contains("1C8F.1"), "\(f): App Group UserDefaults 사유(1C8F.1)가 없다")
            XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false, f)
        }
    }

    // MARK: - C6

    func testC6_widgetTokensMatchSlateTokensDarkValues() throws {
        let slate = try source("DiveComputer/SlateTokens.swift")
        let views = try source("SurfaceWidgetKit/SurfaceWidgetViews.swift")
        // (이름, 위젯 표기, SlateTokens 표기)
        let pairs = [("Abyss", "red: 0x06 / 255.0, green: 0x10 / 255.0, blue: 0x18 / 255.0", "red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0"),
                     ("Pressure Cyan", "red: 0x16 / 255.0, green: 0xC7 / 255.0, blue: 0xD9 / 255.0", "red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0"),
                     ("Stop Amber", "red: 0xFF / 255.0, green: 0xB2 / 255.0, blue: 0x24 / 255.0", "red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0")]
        for (name, widget, token) in pairs {
            XCTAssertTrue(views.contains(widget), "위젯 \(name) 값이 바뀌었다")
            XCTAssertTrue(slate.contains(token), "SlateTokens \(name) 값이 바뀌었다 — 위젯 토큰도 맞출 것")
        }
        // 종료 상태에 해제색(Clearance Green)·체크마크를 쓰지 않는다 — '비행해도 된다'로 읽힌다.
        let code = compact(views)
        XCTAssertFalse(code.contains("0x42"), "위젯이 Clearance Green을 쓴다")
        XCTAssertFalse(code.contains("\"checkmark"), "위젯이 체크마크를 그린다")
    }
}
