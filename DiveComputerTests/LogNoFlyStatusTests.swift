//
//  LogNoFlyStatusTests.swift
//  DiveComputerTests
//
//  2.2 (오너 결정 §17-1, 2026-09-27) — 로그 상세의 비행 제한 섹션은 **지금의 제한**을 말한다.
//
//  재현: 같은 날 두 다이브. 첫 다이브의 noFlyUntil(12 h)은 이미 지났고, 두 번째 다이브의 값(18 h 반복)은 아직
//  남아 있다. 종전 섹션은 자기 값만 보고 첫 다이브 상세에 초록 체크 + 'Min. Wait Ended'를 띄웠다.
//  #filePath는 헬퍼의 기본 인자로만 받는다 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class LogNoFlyStatusTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private func h(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    // MARK: - 재현 → 수정

    /// 재현: 첫 다이브의 값만 보면 '종료'다(종전 판정). 수정 뒤에는 뒤 다이브의 대기로 '비행 제한'이다.
    func testEarlierDiveShowsTheLaterDivesActiveWait() {
        let firstDive = h(-1)      // 09:00 다이브 + 12 h → 이미 지났다
        let secondDive = h(5)      // 13:00 다이브 + 18 h → 아직 5시간
        // 종전 판정(자기 값만): 첫 다이브는 '종료'로 읽혔다 — 이것이 결함이다.
        XCTAssertFalse(firstDive > now, "재현 전제: 첫 다이브 자신의 대기는 이미 지났다")

        let s = LogNoFlyStatus.evaluate(logNoFlyUntil: firstDive, allNoFlyUntil: [firstDive, secondDive],
                                        liveActivityEnd: nil, now: now)
        XCTAssertEqual(s.state, .active, "뒤 다이브의 대기가 돌고 있는데 앞 다이브 상세가 '최소 대기 종료'를 말한다")
        XCTAssertEqual(s.waitEnd, secondDive, "남은 시간·날짜가 지금 유효한(가장 늦은) 대기에서 오지 않는다")
        XCTAssertTrue(s.setByAnotherDive, "그 대기가 다른 다이브에서 온다는 표시가 없다")
    }

    func testTheLatestDiveOwnsItsWait() {
        let s = LogNoFlyStatus.evaluate(logNoFlyUntil: h(5), allNoFlyUntil: [h(-1), h(5)],
                                        liveActivityEnd: nil, now: now)
        XCTAssertEqual(s, LogNoFlyStatus(state: .active, waitEnd: h(5), setByAnotherDive: false))
    }

    /// 앞 다이브(감압 24 h)의 대기가 뒤 다이브의 것보다 길면, 뒤 다이브 상세도 앞 다이브의 대기를 보인다.
    func testALongerEarlierWaitOutranksALaterShorterOne() {
        let s = LogNoFlyStatus.evaluate(logNoFlyUntil: h(2), allNoFlyUntil: [h(10), h(2)],
                                        liveActivityEnd: nil, now: now)
        XCTAssertEqual(s.state, .active)
        XCTAssertEqual(s.waitEnd, h(10), "더 짧은 대기가 더 긴 대기를 가린다")
        XCTAssertTrue(s.setByAnotherDive)
    }

    func testEveryWaitOverShowsEndedWithThisDivesOwnDate() {
        let s = LogNoFlyStatus.evaluate(logNoFlyUntil: h(-30), allNoFlyUntil: [h(-30), h(-2)],
                                        liveActivityEnd: h(-2), now: now)
        XCTAssertEqual(s, LogNoFlyStatus(state: .ended, waitEnd: h(-30), setByAnotherDive: false),
                       "모든 대기가 지났으면 '종료', 날짜 행은 이 다이브 자신의 기록값이다")
    }

    /// 정확히 지금 끝나는 대기는 끝난 것이다(엄격한 >). 1초라도 남으면 활성.
    func testBoundaryAtNow() {
        XCTAssertEqual(LogNoFlyStatus.evaluate(logNoFlyUntil: now, allNoFlyUntil: [now],
                                               liveActivityEnd: nil, now: now).state, .ended)
        XCTAssertEqual(LogNoFlyStatus.evaluate(logNoFlyUntil: now.addingTimeInterval(1), allNoFlyUntil: [],
                                               liveActivityEnd: nil, now: now).state, .active,
                       "이 로그의 값이 목록에 없어도 판정에 들어가야 한다")
    }

    /// Live Activity 종료 시각도 지금의 대기다(위젯 SurfaceWidgetSync와 같은 정의) — 로그가 아직 저장되기 전일 수 있다.
    func testLiveActivityEndCountsAsTheCurrentWait() {
        let s = LogNoFlyStatus.evaluate(logNoFlyUntil: h(-1), allNoFlyUntil: [h(-1)],
                                        liveActivityEnd: h(3), now: now)
        XCTAssertEqual(s.state, .active)
        XCTAssertEqual(s.waitEnd, h(3))
        XCTAssertTrue(s.setByAnotherDive)
    }

    /// 같은 대기의 초 단위 어긋남(전송 경로가 다름)은 '다른 다이브'가 아니다 — 1분 이내면 이 로그의 대기다.
    func testSecondsOfJitterIsTheSameWait() {
        let own = h(4)
        let jitter = LogNoFlyStatus.evaluate(logNoFlyUntil: own, allNoFlyUntil: [own],
                                             liveActivityEnd: own.addingTimeInterval(30), now: now)
        XCTAssertFalse(jitter.setByAnotherDive, "30초 어긋남이 '다른 다이브의 대기'로 표시된다")
        let other = LogNoFlyStatus.evaluate(logNoFlyUntil: own, allNoFlyUntil: [own],
                                            liveActivityEnd: own.addingTimeInterval(120), now: now)
        XCTAssertTrue(other.setByAnotherDive)
        XCTAssertEqual(LogNoFlyStatus.sameWaitTolerance, 60)
    }

    // MARK: - 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// 주석 줄을 걷어내고 공백을 한 칸으로.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testTheDetailSectionUsesTheCurrentWaitNotItsOwnValue() throws {
        let s = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var noFlySection: some View {"))
        let b = try XCTUnwrap(s.range(of: "// MARK: - Linked Photos", range: a.upperBound..<s.endIndex)
                                ?? s.range(of: "private var linkedPhotosSection", range: a.upperBound..<s.endIndex))
        let body = String(s[a.upperBound..<b.lowerBound])
        XCTAssertTrue(body.contains("let status = LogNoFlyStatus.evaluate( logNoFlyUntil: noFlyUntil, allNoFlyUntil: viewModel.logs.compactMap(\\.noFlyUntil), liveActivityEnd: NoFlyLiveActivityManager.shared.noFlyEndDate, now: context.date)"),
                      "섹션이 모든 로그 + Live Activity로 지금의 대기를 판정하지 않는다")
        XCTAssertTrue(body.contains("let isActive = status.state == .active"))
        XCTAssertFalse(body.contains("noFlyUntil > now"), "자기 값만 보는 활성 판정이 돌아왔다 — 앞 다이브가 '종료'를 말한다")
        XCTAssertTrue(body.contains("status.waitEnd.timeIntervalSince(context.date)"), "남은 시간이 지금의 대기에서 오지 않는다")
        XCTAssertTrue(body.contains("Text(status.waitEnd.formatted(date: .abbreviated, time: .shortened))"),
                      "날짜 행이 상태와 다른 값(이 로그의 값)을 말한다")
        XCTAssertFalse(body.contains("Text(noFlyUntil.formatted("))
        XCTAssertTrue(body.contains("if status.setByAnotherDive { Text(\"log.no_fly.other_dive\".localized)"))
    }

    // MARK: - 문구

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func value(_ key: String, _ loc: String) throws -> String {
        let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
        for line in strings.split(separator: "\n") where line.hasPrefix("\"\(key)\"") {
            guard let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(loc): \(key) 없음"); return ""
    }

    func testTheOtherDiveNoteExistsInEveryLocaleAndDiffersFromTheStatusWords() throws {
        for loc in locales {
            let note = try value("log.no_fly.other_dive", loc)
            XCTAssertFalse(note.isEmpty)
            XCTAssertFalse(note.contains("%"), "\(loc): 호출부는 인자를 넘기지 않는다")
            XCTAssertNotEqual(note, try value("log.no_fly.active", loc))
            XCTAssertNotEqual(note, try value("log.no_fly.clear", loc))
            if loc != "en" { XCTAssertNotEqual(note, try value("log.no_fly.other_dive", "en"), "\(loc): 번역되지 않았다") }
        }
    }
}
