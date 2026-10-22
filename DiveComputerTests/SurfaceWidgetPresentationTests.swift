//
//  SurfaceWidgetPresentationTests.swift
//  DiveComputerTests
//
//  v2.2 lane E (리뷰 반영) — 위젯 상태마다 무엇을 그리는가(문구 키·타이머 방향·색 토큰).
//
//  렌더 테스트(SurfaceWidgetRenderTests)는 '패밀리 크기만큼 그려지는가'만 본다. 그래서 대기 중 카운트다운을
//  카운트업으로 바꾸거나 종료 분기에 '기록된 대기 없음'을 그려도 통과했다. 매핑을 순수 함수
//  `SurfaceWidgetLogic.presentation`으로 옮기고 여기서 표로 고정한다.
//
//   P1 최소 대기: 대기 중 = amber + 카운트다운(종료 시각까지) + 'Ends %@', 종료 = 중립 + '최소 대기 종료' +
//      'Ended at %@', 없음 = 중립 + '기록된 대기 없음' + 마지막 다이브 요약.
//   P2 수면 휴식: 진행 중 = cyan + 카운트업(마지막 다이브 종료부터), 48 h 초과·없음 = 중립 + 문구. 세부 줄은 요약.
//   P3 값의 색은 값의 종류에서 나온다 — 카운트다운 amber, 카운트업 cyan, 상태 문구 중립. 중립에 해제색 없음.
//   P4 소스 계약(주석 제외): 초 단위 타이머는 `SurfaceWidgetText.primaryText` 한 곳에서만 만들고, 카운트다운은
//      `countsDown: true`다. 뷰 파일에는 상태 문구 키 리터럴이 없다(전부 presentation에서 온다). 뷰는 presentation을 부른다.
//

import XCTest
@testable import DiveComputer

final class SurfaceWidgetPresentationTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 주석 줄을 뺀 소스(주석이 금지 문구를 인용해도 걸리지 않게).
    private func code(_ rel: String) throws -> String {
        let s = try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
        return s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func count(_ needle: String, in s: String) -> Int {
        s.components(separatedBy: needle).count - 1
    }

    // MARK: - P1 최소 대기

    func testP1_minimumWaitStatesMapToTheirKeysTimerAndTone() {
        let end = t0.addingTimeInterval(18 * 3600)
        let active = SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.active(start: t0, end: end))
        XCTAssertEqual(active, SurfaceWidgetPresentation(
            tone: .caution,
            primary: .countdown(end: end),
            detail: .time(formatKey: "widget.min_wait.ends_fmt", date: end),
            inlineKeys: ["widget.inline.min_wait"],
            inlineTimer: .countdown(end: end)))

        let ended = SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.ended(end: end))
        XCTAssertEqual(ended, SurfaceWidgetPresentation(
            tone: .neutral,
            primary: .state(key: "widget.min_wait.ended"),
            detail: .time(formatKey: "widget.min_wait.ended_at_fmt", date: end),
            inlineKeys: ["widget.inline.min_wait_ended"],
            inlineTimer: nil))

        let none = SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.none)
        XCTAssertEqual(none, SurfaceWidgetPresentation(
            tone: .neutral,
            primary: .state(key: "widget.min_wait.none"),
            detail: .lastDiveSummary,
            inlineKeys: ["widget.inline.min_wait_none"],
            inlineTimer: nil))
    }

    /// 상태 판정부터 표시까지 이어서 — 종료 시각 직전은 카운트다운, 종료 시각에는 '종료' 문구, 24 h 뒤 '없음'.
    func testP1_endToEndFromSnapshotAcrossTheBoundaries() {
        let end = t0.addingTimeInterval(12 * 3600)
        let snap = SurfaceWidgetSnapshot(minimumWaitEnd: end, lastDiveEnd: t0)
        func primary(at now: Date) -> SurfaceWidgetPrimary {
            SurfaceWidgetLogic.presentation(SurfaceWidgetLogic.minimumWait(snap, now: now)).primary
        }
        XCTAssertEqual(primary(at: end.addingTimeInterval(-1)), .countdown(end: end))
        XCTAssertEqual(primary(at: end), .state(key: "widget.min_wait.ended"))
        XCTAssertEqual(primary(at: end.addingTimeInterval(24 * 3600)), .state(key: "widget.min_wait.none"))
    }

    // MARK: - P2 수면 휴식

    func testP2_surfaceIntervalStatesMapToTheirKeysTimerAndTone() {
        let since = SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.since(t0))
        XCTAssertEqual(since, SurfaceWidgetPresentation(
            tone: .current,
            primary: .countUp(since: t0),
            detail: .lastDiveSummary,
            inlineKeys: ["widget.inline.si"],
            inlineTimer: .countUp(since: t0)))

        let beyond = SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.beyondWindow(t0))
        XCTAssertEqual(beyond, SurfaceWidgetPresentation(
            tone: .neutral,
            primary: .state(key: "widget.si.over_48h"),
            detail: .lastDiveSummary,
            inlineKeys: ["widget.inline.si", "widget.compact.over_48h"],
            inlineTimer: nil))

        let none = SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.none)
        XCTAssertEqual(none, SurfaceWidgetPresentation(
            tone: .neutral,
            primary: .state(key: "widget.si.none"),
            detail: .lastDiveSummary,
            inlineKeys: ["widget.si.none"],
            inlineTimer: nil))
    }

    // MARK: - P3 색

    func testP3_valueToneFollowsTheKindOfValue() {
        XCTAssertEqual(SurfaceWidgetPrimary.countdown(end: t0).tone, .caution)
        XCTAssertEqual(SurfaceWidgetPrimary.countUp(since: t0).tone, .current)
        XCTAssertEqual(SurfaceWidgetPrimary.state(key: "widget.min_wait.ended").tone, .neutral)
        XCTAssertFalse(SurfaceWidgetPrimary.countdown(end: t0).isState)
        XCTAssertFalse(SurfaceWidgetPrimary.countUp(since: t0).isState)
        XCTAssertTrue(SurfaceWidgetPrimary.state(key: "widget.si.none").isState)
        // 한 표시 안에서 머리줄 색과 값의 색이 어긋나지 않는다(대기 중 amber 머리줄에 cyan 값 같은 것).
        let all: [SurfaceWidgetPresentation] = [
            SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.active(start: t0, end: t0.addingTimeInterval(60))),
            SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.ended(end: t0)),
            SurfaceWidgetLogic.presentation(SurfaceWidgetMinimumWait.none),
            SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.since(t0)),
            SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.beyondWindow(t0)),
            SurfaceWidgetLogic.presentation(SurfaceWidgetSurfaceInterval.none),
        ]
        for p in all { XCTAssertEqual(p.tone, p.primary.tone, "\(p)") }
    }

    func testP3_neutralToneIsNotAClearanceColor() throws {
        let views = try code("SurfaceWidgetKit/SurfaceWidgetViews.swift")
        // headerColor/valueColor의 중립 분기는 흰색 계열이다 — 해제색(Clearance Green)이나 앰버·시안이 아니다.
        XCTAssertTrue(views.contains("case .neutral: return label2"), "머리줄 중립색이 바뀌었다")
        XCTAssertTrue(views.contains("case .neutral: return label"), "값 중립색이 바뀌었다")
        XCTAssertFalse(views.contains("0x42"), "위젯이 Clearance Green을 쓴다")
    }

    // MARK: - P4 소스 계약

    func testP4_secondsTimersAreBuiltInOnePlaceWithTheRightDirection() throws {
        let views = try code("SurfaceWidgetKit/SurfaceWidgetViews.swift")
        XCTAssertEqual(count("Text(timerInterval:", in: views), 1, "카운트다운 타이머가 primaryText 밖에서도 만들어진다")
        XCTAssertEqual(count("style: .timer", in: views), 1, "카운트업 타이머가 primaryText 밖에서도 만들어진다")
        XCTAssertFalse(views.contains("countsDown: false"), "최소 대기 타이머가 늘어나는 방향이다")
        let fn = try XCTUnwrap(views.range(of: "static func primaryText("), "primaryText가 없다")
        let body = String(views[fn.lowerBound...].prefix(600))
        XCTAssertTrue(body.contains("case .countdown(let end):"), body)
        XCTAssertTrue(body.contains("Text(timerInterval: now...max(now, end), countsDown: true)"),
                      "카운트다운이 종료 시각까지 줄어드는 타이머가 아니다")
        XCTAssertTrue(body.contains("case .countUp(let since):"), body)
        XCTAssertTrue(body.contains("Text(since, style: .timer)"), "카운트업이 마지막 다이브 종료부터 늘어나지 않는다")
        let countdownAt = try XCTUnwrap(body.range(of: "case .countdown(let end):"))
        let timerAt = try XCTUnwrap(body.range(of: "Text(timerInterval:"))
        let countUpAt = try XCTUnwrap(body.range(of: "case .countUp(let since):"))
        XCTAssertTrue(countdownAt.lowerBound < timerAt.lowerBound && timerAt.lowerBound < countUpAt.lowerBound,
                      "카운트다운 분기가 timerInterval 타이머를 그리지 않는다")
    }

    func testP4_viewsTakeStateKeysOnlyFromThePresentation() throws {
        let views = try code("SurfaceWidgetKit/SurfaceWidgetViews.swift")
        for key in ["widget.min_wait.none", "widget.min_wait.ended", "widget.min_wait.ends_fmt",
                    "widget.min_wait.ended_at_fmt", "widget.inline.min_wait", "widget.inline.min_wait_ended",
                    "widget.inline.min_wait_none", "widget.si.none", "widget.si.over_48h", "widget.inline.si"] {
            XCTAssertFalse(views.contains("\"\(key)\""), "뷰가 상태 키 \(key)를 직접 고른다 — presentation을 거쳐야 한다")
        }
        XCTAssertGreaterThanOrEqual(count("SurfaceWidgetLogic.presentation(", in: views), 4,
                                    "뷰가 presentation을 부르지 않는다")
        XCTAssertTrue(views.contains("SurfaceWidgetText.inline(presentation, now: entry.date)"))
        XCTAssertTrue(views.contains("SurfaceWidgetTokens.headerColor(p.tone)"))
        XCTAssertTrue(views.contains("SurfaceWidgetTokens.valueColor(p.primary.tone)"))
    }
}
