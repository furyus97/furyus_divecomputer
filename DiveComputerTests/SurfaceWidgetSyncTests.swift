//
//  SurfaceWidgetSyncTests.swift
//  DiveComputerTests
//
//  v2.2 lane E — 아이폰 앱이 App Group에 쓰는 위젯 스냅샷의 파생 규칙(DiveComputer/SurfaceWidgetSync.swift).
//
//  P1 최소 대기 = 로그 noFlyUntil 최댓값과 Live Activity 종료 시각 중 늦은 쪽 — 앞선 다이브의 더 짧은 대기가
//     뒤 다이브의 대기를 가리지 않는다(NoFlyEngine의 '절대 짧아지지 않음'과 같은 방향).
//  P2 수면 휴식 = 마지막 **스쿠버** 로그의 date + duration(프리다이브 세션 제외, DiveAnalysisEngine과 같은 정의).
//  P3 로그아웃은 최소 대기만 남기고, 계정 삭제·다른 소유자는 전부 지운다(소스 계약).
//

import XCTest
@testable import DiveComputer

final class SurfaceWidgetSyncTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func log(start: Date, minutes: Double, depth: Double = 18,
                     noFly: Date? = nil, mode: DiveMode? = nil) -> DiveLog {
        DiveLog(date: start, maxDepth: depth, avgDepth: depth / 2, duration: minutes * 60,
                avgSAC: 0, startBar: 200, endBar: 50, tankConfig: TankConfig(),
                noFlyUntil: noFly, diveMode: mode)
    }

    func testP1_minimumWaitIsTheLatestAcrossLogsAndTheLiveActivity() {
        let early = log(start: t0, minutes: 40, noFly: t0.addingTimeInterval(20 * 3600))
        let later = log(start: t0.addingTimeInterval(3 * 3600), minutes: 45, noFly: t0.addingTimeInterval(18 * 3600))
        let s1 = SurfaceWidgetSync.makeSnapshot(logs: [later, early], liveActivityEnd: nil, usesFeet: false, now: t0)
        XCTAssertEqual(s1.minimumWaitEnd, t0.addingTimeInterval(20 * 3600),
                       "가장 늦은 종료가 이겨야 한다 — 최신 로그의 더 짧은 값을 쓰면 대기를 짧게 보인다")
        let s2 = SurfaceWidgetSync.makeSnapshot(logs: [later, early],
                                                liveActivityEnd: t0.addingTimeInterval(22 * 3600),
                                                usesFeet: false, now: t0)
        XCTAssertEqual(s2.minimumWaitEnd, t0.addingTimeInterval(22 * 3600))
    }

    func testP2_lastDiveIsTheLatestEndingScubaLog() {
        let scuba = log(start: t0, minutes: 50, depth: 24.6)
        let freedive = log(start: t0.addingTimeInterval(4 * 3600), minutes: 90, depth: 12, mode: .freedive)
        let shortLater = log(start: t0.addingTimeInterval(-600), minutes: 20)   // 더 늦게 시작 X, 더 일찍 끝남
        let s = SurfaceWidgetSync.makeSnapshot(logs: [freedive, shortLater, scuba], liveActivityEnd: nil,
                                               usesFeet: true, now: t0)
        XCTAssertEqual(s.lastDiveEnd, t0.addingTimeInterval(50 * 60), "프리다이브 세션은 수면 휴식 기준이 아니다")
        XCTAssertEqual(s.lastDiveStart, t0)
        XCTAssertEqual(s.lastDiveMaxDepthMeters, 24.6)
        XCTAssertEqual(s.lastDiveDurationSeconds, 3000)
        XCTAssertTrue(s.usesFeet)
    }

    func testP2_legacyLogWithoutModeCountsAsScuba() {
        let legacy = log(start: t0, minutes: 30, mode: nil)
        let s = SurfaceWidgetSync.makeSnapshot(logs: [legacy], liveActivityEnd: nil, usesFeet: false, now: t0)
        XCTAssertEqual(s.lastDiveEnd, t0.addingTimeInterval(1800))
    }

    func testP2_noLogsMeansAnEmptySnapshot() {
        let s = SurfaceWidgetSync.makeSnapshot(logs: [], liveActivityEnd: nil, usesFeet: false, now: t0)
        XCTAssertTrue(s.isEmpty)
        // Live Activity만 살아 있어도(로그 동기화 전) 최소 대기는 보여 준다.
        let la = SurfaceWidgetSync.makeSnapshot(logs: [], liveActivityEnd: t0.addingTimeInterval(3600),
                                                usesFeet: false, now: t0)
        XCTAssertEqual(la.minimumWaitEnd, t0.addingTimeInterval(3600))
    }

    // MARK: - P3 (소스 계약)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func testP3_signOutKeepsOnlyTheMinimumWaitAndDeletionClearsEverything() throws {
        let src = compact(try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/SurfaceWidgetSync.swift"),
                                     encoding: .utf8))
        XCTAssertTrue(src.contains("case .deleting, .blockedByDifferentOwner, .blockedUnresolvedLegacy: commit(nil)"),
                      "계정 삭제·다른 소유자에서 위젯 스냅샷을 지우지 않는다")
        XCTAssertTrue(src.contains("case .inactive where old == .ready: commit(SurfaceWidgetStore.load()?.minimumWaitOnly())"),
                      "로그아웃에서 최소 대기만 남기는 규칙이 사라졌다")
        XCTAssertTrue(src.contains("guard let viewModel, viewModel.dataAccessState == .ready else { return }"),
                      "지연 기록이 데이터 접근 상태를 다시 확인하지 않는다 — 로그아웃의 logs = []가 위젯을 지운다")
    }

    func testP3_appRootAttachesTheSyncModifierAndHandlesTheDeepLink() throws {
        let src = compact(try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/ContentView.swift"),
                                     encoding: .utf8))
        XCTAssertTrue(src.contains(".modifier(SurfaceWidgetSyncModifier(viewModel: viewModel))"))
        XCTAssertTrue(src.contains("if SurfaceWidgetDeepLink.isWidgetLink(url) { promoTab = 0 }"))
    }
}
