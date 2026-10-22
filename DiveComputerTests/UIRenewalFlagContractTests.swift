//
//  UIRenewalFlagContractTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-21) — 리뉴얼 플래그의 Release 값 고정.
//
//  테스트는 DEBUG 빌드에서 돈다. Release 분기(`#else`)는 실행해 볼 수 없으므로 소스로 고정한다 —
//  이 값들은 "출시 앱이 어떤 화면을 그리는가" 그 자체라, 한 글자가 조용히 바뀌면 사용자 전원의 IA가 바뀐다.
//
//   · Phase 2·3 = Release ON  (오너 parity 매트릭스 승인 2026-09-21)
//   · Phase 5   = Release OFF, DEBUG도 opt-in — 워치의 수신 표시가 미출시 경로라 아이폰만 켜면 받을 곳이 없다.
//   · Phase 4   = 항상 false (워치 VNext는 V5 레퍼런스 보드로 대체됐다)
//   · Datum 화면별 플래그(2.2 on/final, 오너 추가 결정 3·5) = Release ON, DEBUG 기본값 ON — 아이폰 datumSurfaces · datumNavigation ·
//     datumProfileChart · datumClassic, 워치 datumClassic · datumReady · datumFreedivePalette. -uirLegacy가 전부, -uirDatumOff가 이름 댄 화면만 끈다.
//

import XCTest
@testable import DiveComputer

final class UIRenewalFlagContractTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석(줄 전체·줄 끝)을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let r = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<r.lowerBound])
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// `static var <name>: Bool { … }` 본문.
    private func body(of flag: String, in src: String) throws -> String {
        let head = "static var \(flag): Bool {"
        let a = try XCTUnwrap(src.range(of: head), "\(flag) 선언 없음")
        let rest = src[a.upperBound...]
        let end = try XCTUnwrap(rest.range(of: " static var ") ?? rest.range(of: " }"), "\(flag) 끝 없음")
        return String(rest[rest.startIndex..<end.lowerBound])
    }

    func testPhaseTwoAndThreeShipEnabled() throws {
        let src = compact(try source("DiveComputer/UIRenewal.swift"))
        for flag in ["phase2TodayIA", "phase3Provenance"] {
            let b = try body(of: flag, in: src)
            XCTAssertTrue(b.contains("#if DEBUG return !legacyOverride #else return true #endif"),
                          "\(flag): Release 값이 true가 아니거나 DEBUG의 -uirLegacy 대조 경로가 사라졌다 — \(b)")
        }
    }

    func testDiveBriefStaysOffInReleaseAndOptInInDebug() throws {
        let src = compact(try source("DiveComputer/UIRenewal.swift"))
        let b = try body(of: "phase5DiveBrief", in: src)
        XCTAssertTrue(b.contains("#if DEBUG return !legacyOverride && diveBriefOptIn #else return false #endif"),
                      "phase5DiveBrief: 워치 수신 표시가 출시되기 전에는 Release OFF · DEBUG opt-in이어야 한다 — \(b)")
        XCTAssertTrue(src.contains("static var phase4WatchRenderer: Bool { false }"))
        // 워치 쪽도 같은 상태여야 한다 — 한쪽만 켜지면 보내는 카드/받는 카드 중 하나가 허공에 뜬다.
        let watch = compact(try source("watch Watch App/UIRenewal.swift"))
        let wb = try body(of: "phase5DiveBrief", in: watch)
        XCTAssertTrue(wb.contains("#else return false #endif"), "워치 phase5DiveBrief의 Release 값이 false가 아니다 — \(wb)")
    }

    // MARK: - Datum 화면별 플래그 (오너 추가 결정 3·5, 2026-09-28)

    /// iPhone·워치 Datum 화면별 플래그 — 이름 → DatumScreen 케이스. 추가 결정 3: "iPhone: 색·배경 / 탭 바·투데이 / 프로필 차트,
    ///   워치: 클래식 / Ready / 프리다이빙 색", 추가 결정 5: 워치 클래식도 ON. 아이폰의 datumClassic은 워치 클래식의 짝이다
    ///   ('다이빙 디스플레이'의 테마 선택·미리보기가 워치가 그리는 것을 따라가야 한다).
    static let phoneDatumFlags: [(flag: String, screen: String)] = [
        ("datumSurfaces", "surfaces"), ("datumNavigation", "navigation"), ("datumProfileChart", "profileChart"), ("datumClassic", "classic"),
    ]
    static let watchDatumFlags: [(flag: String, screen: String)] = [
        ("datumClassic", "classic"), ("datumReady", "ready"), ("datumFreedivePalette", "freedivePalette"),
    ]

    /// `static var <flag>: Bool { … #endif }` 본문(`#endif` 앞까지, 양끝 공백 제거).
    private func flagBody(_ flag: String, in src: String) throws -> String {
        let head = try XCTUnwrap(src.range(of: "static var \(flag): Bool {"), "\(flag) 선언 없음")
        let end = try XCTUnwrap(src.range(of: "#endif }", range: head.upperBound..<src.endIndex), "\(flag) 끝 없음")
        return String(src[head.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    /// DatumScreen이 선언된 DEBUG 블록(`#if DEBUG enum DatumScreen …` ~ 그 `#endif` 앞).
    private func datumDebugBlock(in src: String) throws -> String {
        let head = try XCTUnwrap(src.range(of: "#if DEBUG enum DatumScreen: String, CaseIterable {"), "Datum DEBUG 블록 없음")
        let end = try XCTUnwrap(src.range(of: "#endif", range: head.upperBound..<src.endIndex), "Datum DEBUG 블록 끝 없음")
        return String(src[head.lowerBound..<end.lowerBound])
    }

    /// Release는 여섯 플래그 모두 ON이다(`#else return true`) — 롤백은 그 플래그의 `#else` 한 줄. DEBUG는 한 규칙(datumDebugValue)을
    ///   거친다. 종전 phase8Datum(Release OFF, DEBUG도 -uirDatum opt-in)은 두 타깃 어디에도 없다.
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum: Release false · DEBUG -uirDatum opt-in' → 화면별 플래그 여섯의
    ///   'Release true · DEBUG datumDebugValue(.화면)'(오너 추가 결정 3·5가 화면별 Release ON을 정했다).
    func testDatumScreenFlagsShipOnInRelease() throws {
        for (file, flags) in [("DiveComputer/UIRenewal.swift", Self.phoneDatumFlags), ("watch Watch App/UIRenewal.swift", Self.watchDatumFlags)] {
            let src = compact(try source(file))
            for (flag, screen) in flags {
                XCTAssertEqual(try flagBody(flag, in: src), "#if DEBUG return datumDebugValue(.\(screen)) #else return true",
                               "\(file) \(flag): Release 값이 true가 아니거나 DEBUG가 datumDebugValue(.\(screen))를 거치지 않는다")
            }
            XCTAssertFalse(src.contains("phase8Datum"), "\(file): 나뉘기 전 전체 플래그 phase8Datum이 남았다")
            XCTAssertFalse(src.contains("\"-uirDatum\""), "\(file): 종전 opt-in 인자 -uirDatum을 아직 읽는다 — DEBUG 기본값은 출시본(ON)이다")
        }
    }

    /// DEBUG 규칙: 테스트 강제 > -uirLegacy(전부 끔) > -uirDatumOff(이름을 댄 화면만) > 기본 ON. 두 타깃이 같은 본문이고,
    ///   강제·인자 해석·규칙은 모두 DEBUG 블록 안에만 있다(출시 빌드는 여섯 플래그가 상수 true다).
    func testDatumDebugRuleIsTheSameOnBothTargetsAndLivesOnlyInDebug() throws {
        let rule = "static func datumDebugValue(_ screen: DatumScreen) -> Bool { if let forced = datumTestOverride[screen] { return forced } if legacyOverride { return false } return !(datumOffArgument.contains(\"all\") || datumOffArgument.contains(screen.rawValue.lowercased())) }"
        let parse = "static func datumOffNames(in arguments: [String]) -> Set<String> { guard let i = arguments.firstIndex(of: \"-uirDatumOff\"), arguments.indices.contains(i + 1) else { return [] } return Set(arguments[i + 1].split(separator: \",\").map { raw -> String in let name = raw.trimmingCharacters(in: .whitespaces).lowercased() return name.hasPrefix(\"datum\") ? String(name.dropFirst(5)) : name }) }"
        for (file, flags) in [("DiveComputer/UIRenewal.swift", Self.phoneDatumFlags), ("watch Watch App/UIRenewal.swift", Self.watchDatumFlags)] {
            let src = compact(try source(file))
            XCTAssertTrue(src.contains("private static let legacyOverride = ProcessInfo.processInfo.arguments.contains(\"-uirLegacy\")"),
                          "\(file): -uirLegacy가 Datum을 끄지 못한다")
            let block = try datumDebugBlock(in: src)
            XCTAssertTrue(block.hasPrefix("#if DEBUG enum DatumScreen: String, CaseIterable { case \(flags.map(\.screen).joined(separator: ", ")) }"),
                          "\(file): DatumScreen 케이스가 이 타깃의 화면 플래그와 다르다 — \(block.prefix(160))")
            XCTAssertTrue(block.contains(rule), "\(file): DEBUG 규칙(강제 > -uirLegacy > -uirDatumOff > ON)이 다르다")
            XCTAssertTrue(block.contains(parse), "\(file): -uirDatumOff 해석이 다르다")
            XCTAssertTrue(block.contains("static var datumTestOverride: [DatumScreen: Bool] = [:]"), "\(file): 테스트 강제가 DEBUG 블록 밖에 있다")
            XCTAssertTrue(block.contains("private static let datumOffArgument = datumOffNames(in: ProcessInfo.processInfo.arguments)"))
            // DEBUG 블록과 각 플래그의 DEBUG 가지를 지우면 강제·규칙·인자가 한 번도 나오지 않는다(출시 빌드가 읽지 않는다).
            var outside = src.replacingOccurrences(of: block, with: "")
            for (_, screen) in flags {
                outside = outside.replacingOccurrences(of: "#if DEBUG return datumDebugValue(.\(screen)) #else", with: "")
            }
            for token in ["datumTestOverride", "datumDebugValue", "datumOffNames", "-uirDatumOff", "DatumScreen"] {
                XCTAssertFalse(outside.contains(token), "\(file): \(token)이 DEBUG 밖에 있다 — 출시 빌드가 강제·인자를 읽는다")
            }
        }
    }

    /// -uirDatumOff 값 해석(런타임, 순수 함수): 콤마로 나누고, 공백·대소문자·`datum` 접두를 무시한다. 값이 없거나 인자가 없으면 빈 집합.
    func testDatumOffArgumentParsing() {
        XCTAssertEqual(UIRenewal.datumOffNames(in: ["app", "-uirDatumOff", "classic,Surfaces, datumNavigation"]), ["classic", "surfaces", "navigation"])
        XCTAssertEqual(UIRenewal.datumOffNames(in: ["app", "-uirDatumOff", "all"]), ["all"])
        XCTAssertEqual(UIRenewal.datumOffNames(in: ["app", "-uirDatumOff", "datumProfileChart"]), ["profilechart"])
        XCTAssertEqual(UIRenewal.datumOffNames(in: ["app", "-uirDatumOff"]), [])
        XCTAssertEqual(UIRenewal.datumOffNames(in: ["app", "-uirLegacy"]), [])
        // 규칙은 케이스 이름을 소문자로 비교한다 — profileChart도 이름으로 끌 수 있다.
        XCTAssertTrue(UIRenewal.datumOffNames(in: ["app", "-uirDatumOff", "profileChart"]).contains(UIRenewal.DatumScreen.profileChart.rawValue.lowercased()))
    }

    /// 테스트 강제는 한 화면만 바꾸고, 지우면 기본값(출시본 = ON)으로 돌아온다.
    func testDatumTestOverrideForcesOneScreenOnly() {
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDatumOff") else { return }
        withDatumScreen(.surfaces, on: false) {
            XCTAssertFalse(UIRenewal.datumSurfaces)
            XCTAssertTrue(UIRenewal.datumNavigation, "강제가 다른 화면까지 껐다")
            XCTAssertTrue(UIRenewal.datumProfileChart)
            XCTAssertTrue(UIRenewal.datumClassic)
        }
        XCTAssertNil(UIRenewal.datumTestOverride[.surfaces], "강제가 테스트 뒤에 남았다")
        XCTAssertTrue(UIRenewal.datumSurfaces)
    }

    /// 테스트 프로세스에는 -uirLegacy·-uirDiveBrief가 없다 — DEBUG 기본값이 출시 구성과 같은지(= 검증 도구가 출시본을 그리는지).
    func testDebugDefaultsMatchWhatShips() {
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDiveBrief"), !args.contains("-uirVNext") else { return }
        XCTAssertTrue(UIRenewal.phase2TodayIA)
        XCTAssertTrue(UIRenewal.phase3Provenance)
        XCTAssertFalse(UIRenewal.phase5DiveBrief)
        XCTAssertFalse(UIRenewal.phase4WatchRenderer)
        // 2.2 on/final: Datum 화면별 플래그 넷(Release ON) — -uirDatumOff가 없으면 DEBUG도 넷 다 켜져 있어야 한다.
        //   의도적으로 바꾼 기대값: 종전에는 Datum(phase8Datum)이 DEBUG 기본 OFF였다(Release OFF와 같게).
        guard !args.contains("-uirDatumOff") else { return }
        XCTAssertTrue(UIRenewal.datumSurfaces)
        XCTAssertTrue(UIRenewal.datumNavigation)
        XCTAssertTrue(UIRenewal.datumProfileChart)
        XCTAssertTrue(UIRenewal.datumClassic)
    }

    /// 탭 구성은 플래그 하나로만 갈린다 — 롤백이 "flag 하나"라는 약속의 실체.
    func testTheTabSetIsSelectedByTheFlagAlone() throws {
        let src = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(src.contains("if UIRenewal.phase2TodayIA { renewalTabs } else { legacyTabs }"))
    }
}
