//
//  FreediveInstrumentLabelContractTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 출시 재검증) — 프리다이브 계기 페이지의 '어느 시도의 값인가' 계약.
//
//  프리다이브 엔진은 시도가 끝나는 **순간** currentDiveElapsed를 0으로 돌리고,
//  거리·랩은 시도가 끝난 **뒤에** 다이버가 입력한다. 그래서 계기 페이지의 큰 숫자는
//  상태에 따라 '지금 시도'일 수도 '직전 시도'일 수도 있는데, 라벨은 하나뿐이었다.
//  실제로 터진 것들:
//
//  L1  회복 중 시간이 0:00으로 붕괴 — 다이버가 숨을 쉬고 시계를 보는 바로 그 순간
//      방금 한 잠수/홀드가 화면에서 사라졌다. 수심 페이지는 v2.0에서 displayDiveElapsed로
//      고쳤지만 DYN·STA 페이지는 engine.currentDiveElapsed를 계속 직접 읽고 있었다
//      (STA 홀드 링은 값과 함께 링까지 비었다).
//      예외는 STA 세션 페이지의 totalTime 뿐 — 누적에 더하는 항이라 회복 중 0이 맞다
//      (끝난 홀드는 이미 subDives에 들어 있어, 직전 값을 쓰면 이중 계상이 된다).
//
//  L2  DYN 히어로가 "3번째 랩" 상태줄 아래에 **직전** 랩의 거리를 REP DIST로 찍었다.
//      다이버는 방금 헤엄친 거리로 읽는다.
//
//  L3  히어로의 LAPS는 '한 시도의 랩', 요약 페이지의 LAPS는 '세션 누적'이었다 —
//      같은 라벨이 페이지마다 다른 값을 가리켰다.
//
//  v2.0.1 (2026-09, 감사 3라운드 #3): 계기 라벨이 영어 리터럴에서 `freedive.compact.*` 키로
//    바뀌었다. L2·L3 의 소스 검사는 같은 계약을 키 형태로 확인한다. 그리고 **번역 뒤에도**
//    계약이 살아 있는지를 14개 로케일에서 따로 본다 — 영어 리터럴일 때는 "LAST LAPS"와 "LAPS"가
//    다르다는 게 자명했지만, 번역에서는 두 키가 같은 문자열이 되는 순간 코드의 삼항은 그대로인데
//    화면에서 상태 구분이 사라진다.
//

import XCTest
@testable import watch_Watch_App

final class FreediveInstrumentLabelContractTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// ⚠️ 기본값 매개변수(file: StaticString = #filePath)를 테스트 메서드에 두면 XCTest가
    ///   조용히 건너뛸 수 있으므로(같은 실수가 SurfacePressureOwnershipTests에서 있었다)
    ///   소스 로딩은 인자 없는 헬퍼로 분리한다.
    private func source(_ relativePath: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }
    private func pager() throws -> String {
        try source("watch Watch App/Components/Freedive/FreediveReferencePager.swift")
    }

    private func localized(_ key: String, _ locale: String) throws -> String? {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) where line.hasPrefix("\"\(key)\"") {
            guard let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        return nil
    }

    /// 두 라벨이 모든 로케일에서 **서로 다른 문자열**인가 — 같으면 화면에서 둘을 구분할 수 없다.
    private func assertDistinctInEveryLocale(_ a: String, _ b: String, _ why: String) throws {
        for loc in locales {
            let va = try XCTUnwrap(localized(a, loc), "\(loc)에 \(a)가 없다")
            let vb = try XCTUnwrap(localized(b, loc), "\(loc)에 \(b)가 없다")
            XCTAssertNotEqual(va, vb, "\(loc): \(a) 와 \(b) 가 둘 다 '\(va)' — \(why)")
        }
    }

    // MARK: - L1. 계기 페이지의 경과 시간은 회복을 아는 값이어야 한다

    func testL1_noInstrumentPageReadsCurrentDiveElapsedDirectly() throws {
        let src = try pager()

        // 계기 페이지에 넘기는 시간 인자만 본다: `diveElapsed:` / `elapsed:`.
        // `totalTime:`(누적)은 의도적 예외라 검사 대상에서 제외한다.
        var offenders: [String] = []
        for line in src.split(separator: "\n", omittingEmptySubsequences: false) {
            let l = String(line)
            let trimmed = l.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("diveElapsed:") || trimmed.hasPrefix("elapsed:") else { continue }
            if trimmed.contains("engine.currentDiveElapsed") { offenders.append(trimmed) }
        }
        XCTAssertTrue(offenders.isEmpty,
                      "계기 페이지가 engine.currentDiveElapsed를 직접 읽는다 — 회복 중 0:00이 뜬다. "
                      + "displayDiveElapsed를 쓸 것. 위반: \(offenders)")

        // 우회로를 막는다 — 헬퍼 자체가 회복을 반영해야 의미가 있다.
        XCTAssertTrue(src.contains("isRecovering ? engine.lastDiveDuration : engine.currentDiveElapsed"),
                      "displayDiveElapsed가 더 이상 회복 중 직전 시도의 시간을 돌려주지 않는다")

        // 예외는 딱 하나 — STA 세션 페이지의 누적.
        let totalTimeUses = src.components(separatedBy: "totalTime:").count - 1
        XCTAssertEqual(totalTimeUses, 1,
                       "totalTime 인자가 늘었다 — 누적 예외가 다른 곳으로 번지지 않았는지 확인할 것")
    }

    func testL1_recoveryAwarePagesAreLabelledAsSuch() throws {
        let src = try pager()
        // 회복 중 직전 시도의 값을 보여주는 페이지는 그 사실을 라벨로 말해야 한다.
        for flag in ["showsLastDive: isRecovering",
                     "showsLastTime: isRecovering",
                     "showsLastHold: isRecovering"] {
            XCTAssertTrue(src.contains(flag),
                          "\(flag) 가 사라졌다 — 직전 시도의 값이 '지금 값'처럼 보인다")
        }
    }

    /// L1 의 라벨이 번역에서도 '지금'과 '직전'을 구분하는가.
    func testL1_recoveryLabelsStayDistinctAfterTranslation() throws {
        try assertDistinctInEveryLocale("freedive.compact.dive_time", "freedive.compact.last_dive",
                                        "수심 페이지가 회복 중 직전 잠수 시간을 '지금 잠수'처럼 보여준다")
        try assertDistinctInEveryLocale("freedive.compact.dive_time", "freedive.compact.last_time",
                                        "DYN 페이지가 회복 중 직전 시도 시간을 '지금 시도'처럼 보여준다")
        try assertDistinctInEveryLocale("freedive.compact.hold_time", "freedive.compact.last_hold",
                                        "STA 링이 회복 중 직전 홀드를 '지금 홀드'처럼 보여준다")
    }

    // MARK: - L2. DYN 히어로의 거리·랩은 '직전 시도'임을 라벨로 밝혀야 한다

    func testL2_dynamicHeroDistanceIsLabelledByAttemptState() throws {
        let src = try pager()
        XCTAssertTrue(src.contains("showsLastRep: isAttemptActive"),
                      "DYN 히어로가 시도 진행 여부를 라벨에 반영하지 않는다 — "
                      + "\"3번째 랩\" 아래에 직전 랩의 거리가 REP DIST로 찍힌다")
        XCTAssertTrue(src.contains("engine.phase == .diving || engine.isManualDiveActive"),
                      "isAttemptActive의 판정이 바뀌었다 — 수동(STA/DYN) 시도를 놓치면 라벨이 다시 굳는다")

        let pages = try source("watch Watch App/Components/Freedive/FreediveDynamicPages.swift")
        XCTAssertTrue(pages.contains(#"Text(showsLastRep ? "freedive.compact.last_rep".localized : "freedive.compact.rep_dist".localized)"#),
                      "거리 판독부의 라벨이 상태와 무관하게 고정됐다")
        XCTAssertTrue(pages.contains(#"showsLastRep ? "freedive.compact.last_laps".localized : "freedive.compact.laps".localized"#),
                      "랩 셀의 라벨이 상태와 무관하게 고정됐다")

        try assertDistinctInEveryLocale("freedive.compact.rep_dist", "freedive.compact.last_rep",
                                        "코드의 삼항은 살아 있지만 화면에서 '지금 시도'와 '직전 시도' 거리를 구분할 수 없다")
        try assertDistinctInEveryLocale("freedive.compact.laps", "freedive.compact.last_laps",
                                        "코드의 삼항은 살아 있지만 화면에서 '지금 시도'와 '직전 시도' 랩을 구분할 수 없다")
    }

    // MARK: - L3. 같은 라벨이 페이지마다 다른 값을 가리켜서는 안 된다

    func testL3_lapsLabelMeansOneThingPerPage() throws {
        let pages = try source("watch Watch App/Components/Freedive/FreediveDynamicPages.swift")

        // 세션 누적은 TOTAL LAPS. 히어로의 '한 시도' 랩과 구분된다.
        XCTAssertTrue(pages.contains(#"label: "freedive.compact.total_laps".localized"#),
                      "요약 페이지가 세션 누적 랩을 다시 LAPS로 부른다 — 히어로의 LAPS(한 시도)와 충돌한다")

        // 조건 없는 bare LAPS 라벨은 남아 있으면 안 된다(삼항 안의 laps 키는 히어로 한 곳).
        // 영어 리터럴 시절의 형태도 함께 막는다.
        for bare in [#"label: "freedive.compact.laps".localized"#, #"label: "LAPS""#] {
            XCTAssertEqual(pages.components(separatedBy: bare).count - 1, 0,
                           "무조건 LAPS로 적는 셀이 남아 있다(\(bare)) — 어느 시도의 랩인지 화면이 말하지 않는다")
        }

        try assertDistinctInEveryLocale("freedive.compact.laps", "freedive.compact.total_laps",
                                        "히어로의 한 시도 랩과 요약의 세션 누적 랩이 같은 말로 찍힌다")
    }
}
