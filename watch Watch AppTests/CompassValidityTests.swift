//
//  CompassValidityTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사 2라운드) — 무효한 방위를 정밀 방위처럼 표시하면 안 된다.
//
//  종전에는 '유효성'이라는 개념 자체가 없었다:
//    · headingAccuracy는 @Published로 저장만 되고 **저장소 어디에서도 소비되지 않았다**.
//    · 화면은 isAvailable(= CLLocationManager.headingAvailable(), 하드웨어 유무일 뿐 권한이 아니다)만
//      보고 heading을 그대로 그렸다.
//  그래서 (a) 위치 권한 거부 시 heading이 초기값 0.0에 머물러 "000° N"이 정밀 방위처럼 표시되고,
//  (b) CoreLocation이 headingAccuracy < 0으로 **무효**라고 표시한 값(자기 간섭·보정 필요)도
//  그대로 흰색으로 찍혔다. 나침반 페이지는 다이버가 방위를 잡고 오래 머무는 화면이다.
//
//  이 저장소는 같은 원칙을 수심에 이미 적용한다 — 신호가 끊기면 값을 '스테일'로 표시한다.
//
//  v2.0.1 (감사 3라운드 F074/F107/F118 + 비평): V1~V4는 V5 스와이프 카드 파일 **하나만** 읽었다.
//  그래서 v2.0 게이트가 레거시(CLASSIC) 나침반 카드에는 이식되지 않았는데도 테스트는 초록이었다.
//  V5~V6은 레거시 카드를, V9는 **방위를 읽는 모든 선언**을 워치 타깃 전체에서 찾아 검사한다 —
//  새 표시면이 생겨도 유효성을 보지 않으면 여기서 실패한다. V7~V8은 권한 전이 경로의 유효성이다.
//
//  2.2 (오너 결정 2026-09-27 §2): 테크니컬 하단 바에 HDG 칸이 생겼다(V5BarHeadingCell) — 세 번째 라이브 표시면이다.
//  V9가 스캐너로 그것을 찾아야 하고(못 찾으면 실패), V10이 그 칸의 게이트·관찰 격리를 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class CompassValidityTests: XCTestCase {

    private func source(_ rel: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// V1. 매니저가 유효성을 노출하고, CoreLocation 규약(음수 정확도 = 무효)과 권한을 함께 본다.
    func testV1_managerExposesValidity() throws {
        let src = try source("watch Watch App/CompassManager.swift")
        XCTAssertTrue(src.contains("@Published private(set) var isHeadingValid: Bool = false"),
                      "유효성 플래그가 없다 — 화면이 무효한 방위를 구분할 수단이 없다")
        XCTAssertTrue(src.contains("self.isHeadingValid = accuracy >= 0 && self.permissionStatus == .authorized"),
                      "유효성 판정이 CoreLocation 규약(정확도 음수 = 무효) + 권한을 함께 보지 않는다")
        XCTAssertTrue(src.contains("isHeadingValid = false   // v2.0"),
                      "권한 상실 시 즉시 무효화하지 않는다 — 마지막 방위가 살아 있는 값처럼 남는다")
        // 기본값은 false여야 한다 — 첫 fix 전에는 아직 믿을 방위가 없다.
        XCTAssertFalse(src.contains("var isHeadingValid: Bool = true"),
                       "기본값이 true다 — 첫 방위 수신 전에도 '유효'로 읽힌다")
    }

    /// V2. 화면이 하드웨어 가용성이 아니라 유효성으로 판단한다.
    func testV2_pageGatesOnValidityNotHardwareAvailability() throws {
        let src = try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        XCTAssertTrue(src.contains("compassManager.isAvailable && compassManager.isHeadingValid"),
                      "화면이 유효성을 보지 않는다")
        XCTAssertTrue(src.contains(#"Text(headingIsValid ? String(format: "%03d°", degrees) : "--°")"#),
                      "무효할 때도 숫자를 그린다 — 다이버가 정밀 방위로 읽는다")
        XCTAssertFalse(src.contains(#"Text(String(format: "%03d°", degrees))"#),
                       "무조건 숫자를 그리는 옛 경로가 남아 있다")
    }

    /// V3. 접근성 값도 함께 정직해야 한다(시각 표시만 고치고 VoiceOver가 거짓말하면 안 된다).
    func testV3_accessibilityValueIsHonestToo() throws {
        let src = try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        XCTAssertTrue(src.contains("? Text(\"\\(degrees)°, \\(cardinal)\")"),
                      "접근성 값이 유효성에 따라 갈리지 않는다")
        // v2.0.1 (감사 3라운드): 이 단언의 첫 판은 `sensor.status.unavailable`을 고정했는데,
        //   그 키는 **14개 로케일 어디에도 없었다** — 즉 결함(VoiceOver가 키 문자열을 그대로 읽는 것)을
        //   계약으로 박아 둔 셈이었다. 뜻이 같고 이미 14/14인 compass.unavailable을 재사용한다.
        //   키의 실재 여부는 AuditRoundThreeWatchFixesTests가 로케일 파일에서 직접 확인한다.
        XCTAssertTrue(src.contains(#": Text("compass.unavailable".localized))"#),
                      "무효일 때 VoiceOver가 여전히 숫자를 읽는다")
        XCTAssertFalse(src.contains("sensor.status.unavailable"),
                       "정의되지 않은 키가 돌아왔다 — VoiceOver가 키 문자열을 그대로 읽는다")
    }

    /// V4. 유효성 플래그가 실제로 소비되는지 — 선언만 있고 안 쓰면 종전과 같다(headingAccuracy의 전철).
    func testV4_theFlagIsActuallyConsumed() throws {
        let pages = try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift")
        let uses = pages.components(separatedBy: "headingIsValid").count - 1
        XCTAssertGreaterThanOrEqual(uses, 4,
            "유효성이 선언만 되고 거의 쓰이지 않는다(사용 \(uses)곳) — "
            + "headingAccuracy가 저장만 되고 소비되지 않았던 것과 같은 상태다")
    }

    // MARK: - v2.0.1 (감사 3라운드 F074/F107/F118): 레거시(CLASSIC) 나침반 카드

    /// V5. 레거시 카드의 판독 순수 함수 — 무효면 숫자·방위 문자를 짓지 않고 테이프를 흐린다.
    ///
    /// 재현(수정 전): CLASSIC 레이아웃 · 하단 페이지 2 · headingAccuracy = -1 → 카드가 `123°` 흰색 +
    /// 시안 `SE` + 살아 있는 테이프를 그렸다(V5CompassCardContent는 isHeadingValid를 한 번도 읽지 않았다).
    @MainActor
    func testV5_legacyCardReadoutRefusesInvalidHeading() async {
        // 무효: 숫자 없음, 방향 문자 없음, 테이프 흐림
        XCTAssertEqual(V5CompassCardContent.readoutDigits(123, isValid: false), "--")
        XCTAssertEqual(V5CompassCardContent.readoutDigits(0, isValid: false), "--",
                       "권한 거부·첫 콜백 전의 초기값 0.0이 000으로 찍힌다")
        XCTAssertEqual(V5CompassCardContent.readoutCardinal(123, isValid: false), "")
        XCTAssertEqual(V5CompassCardContent.readoutCardinal(0, isValid: false), "",
                       "무효인데 시안색 N이 방향을 주장한다")
        XCTAssertEqual(V5CompassCardContent.tapeOpacity(isValid: false), 0.28, accuracy: 1e-9)

        // 유효: 종전 표시 그대로 — 게이트가 정상 방위를 지우면 그것도 회귀다.
        XCTAssertEqual(V5CompassCardContent.readoutDigits(7, isValid: true), "007")
        XCTAssertEqual(V5CompassCardContent.readoutDigits(0, isValid: true), "000")
        XCTAssertEqual(V5CompassCardContent.readoutDigits(359, isValid: true), "359")
        XCTAssertEqual(V5CompassCardContent.readoutCardinal(350, isValid: true), "N")
        XCTAssertEqual(V5CompassCardContent.readoutCardinal(123, isValid: true), "SE")
        XCTAssertEqual(V5CompassCardContent.tapeOpacity(isValid: true), 1.0, accuracy: 1e-9)
    }

    /// V6. 레거시 카드가 V5 페이지와 **같은 술어**로 판독부·방위 문자·테이프·VoiceOver를 모두 가른다.
    ///   (SwiftUI body는 테스트에서 구동할 수 없어 배선만 소스로 고정한다.)
    func testV6_legacyCardIsWiredToTheSameGate() throws {
        let src = try source("watch Watch App/ScubaMainScreenV2.swift")
        let card = Self.declarationChunks(in: src).first { $0.name == "V5CompassCardContent" }?.text ?? ""
        XCTAssertFalse(card.isEmpty, "V5CompassCardContent 선언을 찾지 못했다 — 옮겼다면 이 테스트의 경로를 갱신할 것")

        XCTAssertTrue(card.contains("private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }"),
                      "레거시 카드가 V5 페이지와 같은 유효성 술어를 갖지 않는다")
        XCTAssertTrue(card.contains("Text(V5CompassCardContent.readoutDigits(normalizedHeading, isValid: headingIsValid))"),
                      "판독부 숫자가 유효성으로 갈리지 않는다")
        XCTAssertTrue(card.contains(".foregroundColor(headingIsValid ? .white : dimColor)"),
                      "무효 방위의 `--`가 정밀 방위와 같은 흰색이다")
        XCTAssertTrue(card.contains("Text(V5CompassCardContent.readoutCardinal(liveHeading, isValid: headingIsValid))"),
                      "방위 문자가 유효성으로 갈리지 않는다")
        XCTAssertTrue(card.contains(#": Text("compass.unavailable".localized))"#),
                      "무효일 때 VoiceOver가 숫자를 읽는다")

        // 옛 무조건 경로가 남아 있으면 안 된다.
        XCTAssertFalse(card.contains(#"Text(String(format: "%03d", normalizedHeading))"#),
                       "무조건 3자리 방위를 그리는 옛 경로가 남아 있다")
        XCTAssertFalse(card.contains("Text(V5CompassCardContent.cardinal(liveHeading))"),
                       "무조건 방위 문자를 그리는 옛 경로가 남아 있다")

        // 테이프 — 판독부만 지우고 테이프를 두면 베젤이 같은 거짓말을 한다(V5CompassDepthDial 주석).
        let lines = card.components(separatedBy: "\n")
        let tapeLines = lines.indices.filter { lines[$0].contains("CompassTapeBar(") }
        XCTAssertFalse(tapeLines.isEmpty, "레거시 카드에서 CompassTapeBar를 찾지 못했다")
        for i in tapeLines {
            let window = lines[i..<min(lines.count, i + 4)].joined(separator: "\n")
            XCTAssertTrue(window.contains(".opacity(V5CompassCardContent.tapeOpacity(isValid: headingIsValid))"),
                          "CompassTapeBar가 유효성과 무관하게 살아 있는 계기처럼 그려진다:\n\(window)")
        }
        // 흐림 계수는 V5 링과 같아야 한다 — 두 레이아웃이 같은 상태를 다른 강도로 말하지 않게.
        let dial = try source("watch Watch App/Components/V5/V5CompassDepthDial.swift")
        XCTAssertTrue(dial.contains(".opacity(isValid ? 1.0 : 0.28)"),
                      "V5 링의 흐림 계수가 바뀌었다 — V5CompassCardContent.tapeOpacity와 맞출 것")
    }

    // MARK: - v2.0.1 (감사 3라운드 비평): 권한 전이가 유효성을 남기지 않는다

    /// V7. 권한 전이 후 유효성 — 순수 함수.
    ///
    /// 재현(수정 전): authorized에서 유효 콜백 → isHeadingValid = true → 권한이 `.restricted`로 전이 →
    /// updatePermissionStatus는 `.denied`만 무효화했으므로 true가 남아, 다음 콜백 전까지 마지막 방위가
    /// 흰 정밀 방위로 남았다(headingFilter = 1.0이라 방향을 유지하면 다음 콜백이 안 올 수 있다).
    @MainActor
    func testV7_permissionTransitionNeverLeavesAValidHeadingWithoutAuthorization() async {
        let nonAuthorized: [CompassPermissionStatus] = [.restricted, .notDetermined, .denied, .unavailable]
        for p in nonAuthorized {
            XCTAssertFalse(CompassManager.headingValidityAfterPermissionChange(wasValid: true, permission: p),
                           "\(p) 전이 뒤에도 마지막 방위가 '유효'로 남는다")
        }
        XCTAssertTrue(CompassManager.headingValidityAfterPermissionChange(wasValid: true, permission: .authorized),
                      "authorized → authorized(예: whenInUse → always) 전이가 멀쩡한 방위를 지운다")
        // 전이는 유효성을 올리지 않는다 — 올리는 것은 실제 방위 콜백뿐이다.
        for p in nonAuthorized + [.authorized] {
            XCTAssertFalse(CompassManager.headingValidityAfterPermissionChange(wasValid: false, permission: p),
                           "\(p) 전이가 방위 콜백 없이 유효성을 올린다")
        }
    }

    /// V8. 순수 함수가 실제 전이 경로에 배선돼 있고, 하드웨어 미가용 조기 리턴도 빠져나가지 못한다.
    func testV8_permissionTransitionIsWiredOnEveryExit() throws {
        let src = try source("watch Watch App/CompassManager.swift")
        let lines = src.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("private func updatePermissionStatus(from status: CLAuthorizationStatus)") }) else {
            return XCTFail("updatePermissionStatus 선언을 찾지 못했다")
        }
        var depth = 0, end = start
        for i in start..<lines.count {
            depth += lines[i].filter { $0 == "{" }.count - lines[i].filter { $0 == "}" }.count
            if depth == 0 && i > start { end = i; break }
        }
        let body = lines[start...end].joined(separator: "\n")
        guard let deferRange = body.range(of: "defer {"),
              let guardRange = body.range(of: "guard isAvailable else") else {
            return XCTFail("전이 경로에 defer 또는 하드웨어 가드가 없다:\n\(body)")
        }
        XCTAssertLessThan(deferRange.lowerBound, guardRange.lowerBound,
                          "defer가 조기 리턴(guard isAvailable) 뒤에 있다 — 그 경로는 유효성을 갱신하지 않는다")
        XCTAssertTrue(body.contains("CompassManager.headingValidityAfterPermissionChange(wasValid: isHeadingValid"),
                      "권한 전이 경로가 유효성 순수 함수를 쓰지 않는다")
    }

    // MARK: - v2.0.1 (감사 3라운드 F118): 방위를 읽는 **모든** 선언

    /// V9. 워치 타깃에서 `compassManager.heading`을 읽는 선언은 모두 isHeadingValid를 봐야 한다.
    ///
    /// V1~V4가 파일 하나만 읽어서 레거시 카드를 놓쳤다 — 그 구조를 되풀이하지 않게 폴더 전체를 뒤진다.
    /// 예외는 **표시가 아닌 것**과 **도달 불가인 것**뿐이고, 각 예외는 그 전제가 지금도 참인지 함께 검사한다.
    func testV9_everyDeclarationThatReadsTheLiveHeadingConsultsValidity() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return XCTFail("워치 소스 폴더를 열 수 없다: \(root.path)")
        }
        var files: [(name: String, text: String)] = []
        for case let url as URL in e where url.pathExtension == "swift" {
            files.append((url.lastPathComponent, (try? String(contentsOf: url, encoding: .utf8)) ?? ""))
        }
        XCTAssertFalse(files.isEmpty, "워치 소스를 하나도 읽지 못했다 — 조용히 통과하면 안 된다")
        let allSource = files.map { $0.text }.joined(separator: "\n")

        let reader = try NSRegularExpression(pattern: #"compassManager\.heading(?![A-Za-z0-9_])"#)
        // 주석 줄은 읽기가 아니다 — `/// 종전 liveHeading(= compassManager.heading을 …)` 같은 설명 주석이
        //   예외 검사의 창(window)을 오염시켜 멀쩡한 코드를 실패시킨다(수정본을 파이썬 복제로 돌려 확인한 함정).
        func readHits(_ lines: [String]) -> [Int] {
            lines.indices.filter { i in
                guard !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return false }
                return reader.firstMatch(in: lines[i],
                                         range: NSRange(location: 0, length: (lines[i] as NSString).length)) != nil
            }
        }
        var readers: [(file: String, name: String, text: String)] = []
        for f in files {
            for chunk in Self.declarationChunks(in: f.text)
            where !readHits(chunk.text.components(separatedBy: "\n")).isEmpty {
                readers.append((f.name, chunk.name, chunk.text))
            }
        }
        // 스캐너 자체의 건전성 — 두 라이브 표시면을 못 찾으면 이 테스트는 아무것도 지키지 못한다.
        XCTAssertTrue(readers.contains { $0.name == "V5CompassDepthPage" }, "V5 나침반 페이지를 스캐너가 찾지 못했다")
        XCTAssertTrue(readers.contains { $0.name == "V5CompassCardContent" }, "레거시 나침반 카드를 스캐너가 찾지 못했다")
        XCTAssertTrue(readers.contains { $0.name == "V5BarHeadingCell" }, "하단 바 HDG 칸을 스캐너가 찾지 못했다(2.2 §2)")

        for r in readers where !r.text.contains("isHeadingValid") {
            let readLines = r.text.components(separatedBy: "\n")
            let hits = readHits(readLines)
            switch r.name {
            case "DiveSensorManager":
                // 1 Hz 포워딩(vm.heading) — 표시가 아니다. 그 소비처인 fallbackHeading은 두 표시면 모두에서
                // `isAvailable && isHeadingValid` 게이트 뒤에만 그려진다(하드웨어 미가용이면 게이트가 false).
                for i in hits {
                    XCTAssertTrue(readLines[i].contains("self.heading = self.compassManager.heading"),
                                  "DiveSensorManager가 포워딩 외의 용도로 방위를 읽는다:\n\(readLines[i])")
                }
            case "DiveMainView":
                // 경로 추정(dead-reckoning) 적분 — 화면 표시가 아니다. 무효 방위 적분은 경로 레인(F073/F097) 소관.
                for i in hits {
                    let window = readLines[max(0, i - 3)...i].joined(separator: "\n")
                    XCTAssertTrue(window.contains("routeEstimator"),
                                  "DiveMainView가 경로 추정 외의 곳에서 게이트 없이 방위를 읽는다:\n\(window)")
                }
            case "CompassView":
                // 권한만 보고 정확도·유효성은 보지 않는다 — **도달 불가일 때만** 허용한다.
                let instantiations = try Self.count(#"(?<![A-Za-z0-9_])CompassView\("#, in: allSource)
                let property = try Self.count(#"(?<![A-Za-z0-9_])compassView(?![A-Za-z0-9_])"#, in: allSource)
                XCTAssertLessThanOrEqual(instantiations, 1,
                    "CompassView가 새로 인스턴스화됐다 — isHeadingValid 게이트 없이 방위를 그린다. 게이트를 넣을 것")
                XCTAssertLessThanOrEqual(property, 1,
                    "DiveMainView.compassView가 다시 참조된다 — CompassView는 무효 방위를 흰 3자리로 그린다. 게이트를 넣을 것")
            case "ScubaMainScreenV2":
                // v5ReferenceCompassHeading — 소비처가 없을 때만 허용한다(선언 1회).
                for i in hits {
                    let window = readLines[max(0, i - 2)...i].joined(separator: "\n")
                    XCTAssertTrue(window.contains("v5ReferenceCompassHeading"),
                                  "ScubaMainScreenV2 확장이 게이트 없이 방위를 읽는다:\n\(window)")
                }
                XCTAssertEqual(try Self.count(#"v5ReferenceCompassHeading"#, in: allSource), 1,
                    "v5ReferenceCompassHeading에 소비처가 생겼다 — 이 값은 유효성을 모른다. 게이트를 넣을 것")
            default:
                XCTFail("\(r.file)의 \(r.name)가 compassManager.heading을 읽는데 isHeadingValid를 보지 않는다 — "
                        + "V5CompassDepthPage/V5CompassCardContent와 같은 게이트를 넣을 것")
            }
        }
    }

    // MARK: - 2.2 (오너 결정 §2): 하단 바 HDG 칸

    /// V10. HDG 칸은 (a) 나침반 페이지·클래식 카드와 **같은 술어**로 숫자·색·VoiceOver를 가르고, (b) 자기만 CompassManager를
    ///   관찰한다 — ScubaMainScreenV2는 관찰자가 아니다(30 Hz가 8,000줄 body를 다시 그린다, CLAUDE.md).
    func testV10_barHeadingCellGatesOnValidityAndOwnsTheObservation() throws {
        let cellSrc = try source("watch Watch App/Components/V5/V5BarHeadingCell.swift")
        let cell = Self.declarationChunks(in: cellSrc).first { $0.name == "V5BarHeadingCell" }?.text ?? ""
        XCTAssertFalse(cell.isEmpty, "V5BarHeadingCell 선언을 찾지 못했다 — 옮겼다면 이 테스트의 경로를 갱신할 것")
        XCTAssertTrue(cell.contains("@ObservedObject var compassManager: CompassManager"), "HDG 칸이 방위를 관찰하지 않는다(값이 멈춘다)")
        XCTAssertTrue(cell.contains("private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }"),
                      "HDG 칸이 나침반 페이지와 같은 유효성 술어를 갖지 않는다")
        XCTAssertTrue(cell.contains("let valid = headingIsValid"))
        XCTAssertTrue(cell.contains("Text(TechnicalBarSlot.headingText(heading, isValid: valid))"), "HDG 숫자가 유효성으로 갈리지 않는다")
        XCTAssertTrue(cell.contains(".foregroundColor(valid ? .white : DiveColors.v5LabelGray)"), "무효 '--'가 정밀 방위와 같은 흰색이다")
        XCTAssertTrue(cell.contains(#": Text("compass.unavailable".localized))"#), "무효일 때 VoiceOver가 숫자를 읽는다")
        // 순수 판독 — 무효면 숫자를 짓지 않는다.
        XCTAssertEqual(TechnicalBarSlot.headingText(123, isValid: false), "--")
        XCTAssertEqual(TechnicalBarSlot.headingText(0, isValid: false), "--")
        XCTAssertEqual(TechnicalBarSlot.headingText(123, isValid: true), "123°")

        // 관찰 격리: 화면 구조체는 CompassManager를 `let`으로만 갖는다.
        let v2 = try source("watch Watch App/ScubaMainScreenV2.swift")
        let screen = Self.declarationChunks(in: v2).first { $0.name == "ScubaMainScreenV2" }?.text ?? ""
        XCTAssertFalse(screen.isEmpty)
        XCTAssertTrue(screen.contains("let compassManager: CompassManager"))
        XCTAssertFalse(screen.contains("@ObservedObject var compassManager") || screen.contains("@StateObject var compassManager"),
                       "ScubaMainScreenV2가 CompassManager를 관찰한다 — 30 Hz 재평가가 화면 전체로 번진다")
        // 바는 HDG 칸에 매니저를 넘긴다(관찰은 그 칸이 한다).
        XCTAssertTrue(v2.contains("V5BarHeadingCell(compassManager: compassManager,"))
    }

    // MARK: - Helpers

    /// 파일을 최상위 선언(struct/class/extension/enum/actor) 단위로 자른다. 들여쓰기 없는 선언 줄이 경계다.
    private static func declarationChunks(in text: String) -> [(name: String, text: String)] {
        let decl = try! NSRegularExpression(
            pattern: #"^(?:@\w+(?:\([^)]*\))?\s+)*(?:public\s+|internal\s+|private\s+|fileprivate\s+)?(?:final\s+)?(?:struct|class|extension|enum|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        var chunks: [(name: String, text: String)] = []
        var currentName = ""
        var current: [String] = []
        for line in text.components(separatedBy: "\n") {
            let ns = line as NSString
            if let m = decl.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                if !current.isEmpty { chunks.append((currentName, current.joined(separator: "\n"))) }
                currentName = ns.substring(with: m.range(at: 1))
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { chunks.append((currentName, current.joined(separator: "\n"))) }
        return chunks
    }

    private static func count(_ pattern: String, in text: String) throws -> Int {
        let re = try NSRegularExpression(pattern: pattern)
        return re.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
}
