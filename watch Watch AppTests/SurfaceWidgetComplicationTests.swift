//
//  SurfaceWidgetComplicationTests.swift
//  watch Watch AppTests
//
//  v2.2 lane E — 워치 컴플리케이션(DiveCoreComplications)과 워치 앱의 App Group 스냅샷 기록.
//
//   W1 공유 스냅샷 코덱이 워치 모듈에서도 같은 계약(왕복·레거시 JSON·손상 nil)을 지킨다.
//   W2 워치 스냅샷 빌더 — 최소 대기 = NoFlyEngine 영속본과 마지막 레코드 noFlyUntil 중 늦은 쪽.
//      영속본이 만료돼 0으로 정리돼도 레코드 값이 '종료' 상태를 24 h 보여 준다. 레코드가 없으면 영속본만.
//   W3 컴플리케이션 문구 폭 — 워치 런타임 UIFont(SF Compact)로 14개 로케일을 잰다(추정 모델 금지).
//      직사각형 예산 170 pt(49 mm 191 pt, 45 mm 184 pt에서 여유), 원형 폴백은 숫자만.
//   W4 모든 패밀리 × 상태가 ImageRenderer로 그려진다(프리뷰 없이). `TEST_RUNNER_SURFACE_WIDGET_SNAPSHOT_DIR`를 주면 PNG.
//   W5 '마지막 다이브'(수면 휴식 기준) = 가장 늦게 **끝난 스쿠버** 레코드 — 인메모리 SwiftData로 실제 fetch를 돌린다.
//      predicate를 지우면 더 늦게 끝난 프리다이브 세션이, 정렬을 뒤집으면 가장 오래된 다이브가 뽑혀 실패한다.
//   W6 첫 실행 purge가 App Group 스냅샷도 지우고, 깊이 단위 변경이 스냅샷을 다시 쓴다(다이브 중 제외).
//

import XCTest
import SwiftUI
import UIKit
import WidgetKit
import SwiftData
@testable import watch_Watch_App

@MainActor
final class SurfaceWidgetComplicationTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func strings(_ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("DiveCoreComplications/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(loc) 파싱 실패")
    }

    override func tearDown() async throws {
        SurfaceWidgetText.bundle = .main
        try await super.tearDown()
    }

    // MARK: - W1

    func testW1_sharedCodecRoundTripsAndToleratesLegacyJSON() async throws {
        let s = SurfaceWidgetSnapshot(minimumWaitEnd: t0.addingTimeInterval(24 * 3600), lastDiveEnd: t0,
                                      lastDiveStart: t0.addingTimeInterval(-3000), lastDiveMaxDepthMeters: 32.1,
                                      lastDiveDurationSeconds: 3000, usesFeet: false, updatedAt: t0)
        XCTAssertEqual(SurfaceWidgetStore.decode(SurfaceWidgetStore.encode(s)), s)
        let legacy = try XCTUnwrap(SurfaceWidgetStore.decode(#"{"lastDiveEnd":1790000000}"#.data(using: .utf8)))
        XCTAssertEqual(legacy.lastDiveEnd, t0)
        XCTAssertNil(legacy.minimumWaitEnd)
        XCTAssertNil(SurfaceWidgetStore.decode("{".data(using: .utf8)))
        XCTAssertEqual(SurfaceWidgetStore.appGroupID, "group.furyus.dev.DiveComputer1")
    }

    // MARK: - W2

    func testW2_waitIsTheLaterOfThePersistedEngineResultAndTheRecord() async {
        let persisted = t0.addingTimeInterval(18 * 3600)
        let record = WatchSurfaceWidgetSync.LastDive(start: t0.addingTimeInterval(-2700), end: t0, maxDepthMeters: 21,
                                                     durationSeconds: 2700, noFlyUntil: t0.addingTimeInterval(12 * 3600))
        let s = WatchSurfaceWidgetSync.makeSnapshot(noFlyUntilTimestamp: persisted.timeIntervalSince1970,
                                                    lastDive: record, usesFeet: false, now: t0)
        XCTAssertEqual(s.minimumWaitEnd, persisted, "더 늦은 엔진 영속값이 이겨야 한다")
        XCTAssertEqual(s.lastDiveEnd, t0)
        XCTAssertEqual(s.lastDiveStart, t0.addingTimeInterval(-2700))
        XCTAssertEqual(s.lastDiveMaxDepthMeters, 21)
        XCTAssertEqual(s.lastDiveDurationSeconds, 2700)
    }

    func testW2_expiredPersistedValueFallsBackToTheRecordSoEndedStillShows() async {
        // persistDiveState는 만료된 비행금지를 0으로 정리한다 — 레코드 값으로 '종료' 상태를 유지한다.
        let end = t0.addingTimeInterval(12 * 3600)
        let record = WatchSurfaceWidgetSync.LastDive(start: t0.addingTimeInterval(-2400), end: t0, maxDepthMeters: 15,
                                                     durationSeconds: 2400, noFlyUntil: end)
        let s = WatchSurfaceWidgetSync.makeSnapshot(noFlyUntilTimestamp: 0, lastDive: record, usesFeet: true,
                                                    now: end.addingTimeInterval(3600))
        XCTAssertEqual(s.minimumWaitEnd, end)
        XCTAssertTrue(s.usesFeet)
        XCTAssertEqual(SurfaceWidgetLogic.minimumWait(s, now: end.addingTimeInterval(3600)), .ended(end: end))
    }

    func testW2_noRecordUsesOnlyThePersistedValueAndNothingMeansEmpty() async {
        let persisted = t0.addingTimeInterval(3600)
        let s = WatchSurfaceWidgetSync.makeSnapshot(noFlyUntilTimestamp: persisted.timeIntervalSince1970,
                                                    lastDive: nil, usesFeet: false, now: t0)
        XCTAssertEqual(s.minimumWaitEnd, persisted)
        XCTAssertNil(s.lastDiveEnd)
        XCTAssertTrue(WatchSurfaceWidgetSync.makeSnapshot(noFlyUntilTimestamp: 0, lastDive: nil, usesFeet: false, now: t0).isEmpty)
    }

    // MARK: - W3 (widths)

    private func font(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight)
    }

    private func width(_ s: String, _ f: UIFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: f]).width)
    }

    private func widestShortTime(_ region: String, _ f: UIFont) -> String {
        var widest = ("", CGFloat(0))
        for minute in 0..<1440 {
            let s = SurfaceWidgetFormat.shortTime(Date(timeIntervalSince1970: Double(minute * 60)),
                                                  locale: Locale(identifier: region), timeZone: TimeZone(identifier: "UTC")!)
            let w = width(s, f)
            if w > widest.1 { widest = (s, w) }
        }
        return widest.0
    }

    func testW3_rectangularComplicationTextFitsOnTheUltraInEveryLocale() async throws {
        let T = SurfaceWidgetTokens.self
        let budget: CGFloat = 170
        let regions = ["de": "de_DE", "en": "en_US", "es": "es_ES", "fr": "fr_FR", "it": "it_IT", "ja": "ja_JP",
                       "ko": "ko_KR", "nl": "nl_NL", "pl": "pl_PL", "pt-BR": "pt_BR", "ru": "ru_RU", "tr": "tr_TR",
                       "zh-Hans": "zh_Hans_CN", "zh-Hant": "zh_Hant_TW"]
        var over: [String] = []
        let header = font(T.headerSize, .semibold), state = font(T.rectStateSize, .semibold), detail = font(T.rectDetailSize, .regular)
        for loc in locales {
            let s = try strings(loc)
            func check(_ key: String, _ f: UIFont, _ limit: CGFloat, fill: String? = nil) {
                guard var v = s[key] else { over.append("\(loc): \(key) 없음"); return }
                if let fill { v = v.replacingOccurrences(of: "%@", with: fill).replacingOccurrences(of: "%d", with: fill) }
                let w = width(v, f)
                if w > limit { over.append("\(loc) \(key) '\(v)' \(Int(w))pt") }
                XCTAssertGreaterThanOrEqual(f.pointSize, 8, "8 pt 미만 글자는 마스크 너머로 읽히지 않는다")
            }
            check("widget.min_wait.title", header, budget - 17)
            check("widget.si.title", header, budget - 17)
            for key in ["widget.min_wait.ended", "widget.min_wait.none", "widget.si.none", "widget.si.over_48h"] {
                check(key, state, budget)
            }
            let time = widestShortTime(regions[loc]!, detail)
            check("widget.min_wait.ends_fmt", detail, budget, fill: time)
            check("widget.min_wait.ended_at_fmt", detail, budget, fill: time)
            check("widget.duration_min_fmt", detail, budget, fill: "999")
            // 런처: 기호 26 pt + 간격 8 = 34 pt 뒤의 부제
            check("widget.launcher.subtitle", detail, budget - 34)
        }
        // 카운트다운 23:59:59(22 pt semibold)
        XCTAssertLessThanOrEqual(width("23:59:59", font(T.rectValueSize, .semibold)), budget)
        XCTAssertTrue(over.isEmpty, "워치 직사각형 컴플리케이션에서 잘린다: \(over)")
    }

    func testW3_circularFallbackIsJustANumber() async {
        let f = font(SurfaceWidgetTokens.circularValueSize, .semibold)
        for bare in ["24", "48", "<1", "48+", "–"] {
            XCTAssertLessThanOrEqual(width(bare, f), 26, "원형 폴백 '\(bare)'")
        }
    }

    // MARK: - W4 (render)

    private func render<V: View>(_ view: V, size: CGSize, name: String) throws {
        let framed = view
            .frame(width: size.width, height: size.height)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "\(name): 렌더 실패")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1, name)
        if let dir = ProcessInfo.processInfo.environment["SURFACE_WIDGET_SNAPSHOT_DIR"], let png = image.pngData() {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("watch_\(name).png"))
        }
    }

    func testW4_everyComplicationFamilyAndStateRenders() async throws {
        // 실제 현재 시각 기준 — 타이머 텍스트는 렌더 순간의 시스템 시계로 그려진다.
        let t0 = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60)
        let lastEnd = t0.addingTimeInterval(-100 * 60)
        let states: [(String, SurfaceWidgetSnapshot?)] = [
            ("active", SurfaceWidgetSnapshot(minimumWaitEnd: lastEnd.addingTimeInterval(18 * 3600), lastDiveEnd: lastEnd,
                                             lastDiveStart: lastEnd.addingTimeInterval(-2700),
                                             lastDiveMaxDepthMeters: 18.4, lastDiveDurationSeconds: 2700)),
            ("lasthour", SurfaceWidgetSnapshot(minimumWaitEnd: t0.addingTimeInterval(40 * 60), lastDiveEnd: t0.addingTimeInterval(-40 * 60))),
            ("ended", SurfaceWidgetSnapshot(minimumWaitEnd: t0.addingTimeInterval(-3600), lastDiveEnd: t0.addingTimeInterval(-13 * 3600),
                                            lastDiveStart: t0.addingTimeInterval(-14 * 3600),
                                            lastDiveMaxDepthMeters: 30, lastDiveDurationSeconds: 3000, usesFeet: true)),
            ("empty", nil),
        ]
        // 49 mm Ultra 기준 크기
        let families: [(WidgetFamily, CGSize)] = [
            (.accessoryRectangular, CGSize(width: 191, height: 81)),
            (.accessoryCircular, CGSize(width: 50, height: 50)),
            (.accessoryCorner, CGSize(width: 44, height: 44)),
            (.accessoryInline, CGSize(width: 160, height: 20)),
        ]
        for lang in ["en", "ko"] {
            let path = repoRoot().appendingPathComponent("DiveCoreComplications/\(lang).lproj").path
            SurfaceWidgetText.bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertNotEqual(SurfaceWidgetText.t("widget.si.title"), "widget.si.title", "\(lang): 문자열을 찾지 못했다")
            for (stateName, snapshot) in states {
                let entry = SurfaceWidgetEntry(date: t0, snapshot: snapshot)
                for (family, size) in families {
                    try render(SurfaceMinimumWaitView(entry: entry, family: family), size: size,
                               name: "\(lang)_minwait_\(family)_\(stateName)")
                    try render(SurfaceIntervalView(entry: entry, family: family), size: size,
                               name: "\(lang)_interval_\(family)_\(stateName)")
                }
            }
            for (family, size) in families {
                try render(SurfaceLauncherView(family: family), size: size, name: "\(lang)_launcher_\(family)")
            }
        }
    }

    func testW4_supportedFamiliesAreTheFourComplicationFamilies() async {
        XCTAssertEqual(Set(SurfaceWidgetFamilies.supported.map { "\($0)" }),
                       ["accessoryCircular", "accessoryRectangular", "accessoryCorner", "accessoryInline"])
    }

    // MARK: - W5 (latest scuba record)

    private func record(_ mode: DiveMode, end: Date, depth: Double) -> DiveLogRecord {
        DiveLogRecord(date: end.addingTimeInterval(-2400), startTime: end.addingTimeInterval(-2400), endTime: end,
                      duration: 2400, diveMode: mode.rawValue, maxDepth: depth, avgDepth: depth / 2,
                      temperature: 24, maxAscentRate: 6, ndlMin: 30)
    }

    func testW5_lastDiveIsTheLatestEndingScubaRecordNotALaterFreediveSession() async throws {
        let container = try ModelContainer(for: DiveLogRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        XCTAssertNil(DiveLogStore.latestScubaRecord(in: context), "빈 스토어는 '다이브 없음'")

        let middle = record(.scuba, end: t0.addingTimeInterval(-3 * 3600), depth: 18)
        let latestScuba = record(.scuba, end: t0.addingTimeInterval(-1 * 3600), depth: 24)
        let freedive = record(.freedive, end: t0, depth: 32)            // 가장 늦게 끝났지만 프리다이브 세션
        let oldest = record(.scuba, end: t0.addingTimeInterval(-30 * 3600), depth: 12)
        // 삽입 순서를 끝난 순서와 다르게 둔다 — 정렬 없이 삽입 순서에 기대는 fetch도 드러난다.
        for r in [middle, freedive, latestScuba, oldest] { context.insert(r) }
        try context.save()

        let picked = try XCTUnwrap(DiveLogStore.latestScubaRecord(in: context))
        XCTAssertEqual(picked.id, latestScuba.id,
                       "마지막 다이브가 가장 늦게 끝난 스쿠버가 아니다: \(picked.diveMode) \(picked.maxDepth) m")
        XCTAssertNotEqual(picked.diveMode, DiveMode.freedive.rawValue, "프리다이브 세션이 수면 휴식 기준이 됐다")
        XCTAssertNotEqual(picked.id, oldest.id, "정렬이 뒤집혀 가장 오래된 다이브가 뽑혔다")

        // 스냅샷까지 이어서 — 수면 휴식의 기준점과 요약이 그 레코드에서 온다.
        let snap = WatchSurfaceWidgetSync.makeSnapshot(
            noFlyUntilTimestamp: 0,
            lastDive: WatchSurfaceWidgetSync.LastDive(start: picked.startTime, end: picked.endTime,
                                                      maxDepthMeters: picked.maxDepth, durationSeconds: picked.duration,
                                                      noFlyUntil: picked.noFlyUntil),
            usesFeet: false, now: t0)
        XCTAssertEqual(snap.lastDiveEnd, t0.addingTimeInterval(-3600))
        XCTAssertEqual(snap.lastDiveMaxDepthMeters, 24)
    }

    func testW5_onlyFreediveSessionsMeansNoLastScubaDive() async throws {
        let container = try ModelContainer(for: DiveLogRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        context.insert(record(.freedive, end: t0, depth: 20))
        try context.save()
        XCTAssertNil(DiveLogStore.latestScubaRecord(in: context), "프리다이브 세션만 있으면 수면 휴식 기준이 없다")
    }

    // MARK: - W6 (purge / unit change)

    private func compactSource(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testW6_firstLaunchPurgeClearsTheSnapshotAndUnitChangesRewriteIt() async throws {
        let settings = try compactSource("watch Watch App/WatchSettingsManager.swift")
        let start = try XCTUnwrap(settings.range(of: "private static func purgeLegacySessionKeys()"))
        let end = try XCTUnwrap(settings.range(of: "private func saveDisplayConfig()"))
        XCTAssertLessThan(start.lowerBound, end.lowerBound)
        let purge = settings[start.lowerBound..<end.lowerBound]
        XCTAssertTrue(purge.contains("SurfaceWidgetStore.clear()"),
                      "첫 실행 purge가 복원된 컴플리케이션 스냅샷을 남긴다")

        let sync = try compactSource("watch Watch App/WatchSurfaceWidgetSync.swift")
        let unit = try XCTUnwrap(sync.range(of: "$settings.map { $0.depthUnit == .feet }.removeDuplicates()"),
                                 "깊이 단위 변경이 스냅샷을 다시 쓰지 않는다")
        let after = String(sync[unit.upperBound...].prefix(300))
        XCTAssertTrue(after.contains("guard !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else { return }"),
                      "단위 변경 refresh가 다이브·Ready·복구 창에서도 돈다")
        XCTAssertTrue(after.contains("WatchSurfaceWidgetSync.scheduleRefresh()"))
    }
}
