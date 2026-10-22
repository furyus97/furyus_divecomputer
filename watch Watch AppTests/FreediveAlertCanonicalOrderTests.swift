//
//  FreediveAlertCanonicalOrderTests.swift
//  watch Watch AppTests
//
//  2.2 (오너 결정 2026-09-27 §5) — 프리다이빙 정보 알림의 순서는 **미터(canonical)로** 정하고, 표시 단위(m/ft)가 어느 알림이
//  먼저 울리는지를 바꾸면 버그다.
//
//  설정은 둘 다 미터로 저장되지만, 값이 오는 격자는 사용자가 쓰던 단위를 따른다: 피트 사용자의 목표는 100 ft(30.48 m),
//  간격은 한 번도 안 건드린 기본값 10 m일 수 있다. 2.2 첫 판은 목표가 아직 안 울렸으면 목표 창(±1 m) 안의 **얕은** 표지를
//  그대로 울렸다 — 같은 깊이를 두고 '30 m' 표지 뒤 1초쯤 '목표 100 ft'가 이어 울렸다. 미터·미터(30 m / 10 m)나 피트·피트
//  (100 ft / 10 ft)에서는 표지와 목표가 한 점이라 목표만 울린다. 즉 단위 조합이 순서를 바꿨다 — 오너가 불승인한 동작이다.
//
//  표(엔진 구동): m/m · ft/ft · m/ft 혼합 여덟 조합을 0→35 m로 곧게 내려가며 돌린다. 모든 조합에서
//   (a) 목표 알림은 정확히 한 번, (b) 목표 창 안의 표지는 하나도 울리지 않는다(목표가 알렸다),
//   (c) 창 밖 표지는 모두 한 번씩, 미터 순서대로 — 목표보다 얕은 것은 목표 앞, 깊은 것은 뒤,
//   (d) 알림 전체가 미터 기준 오름차순이다.
//  종전 동작은 (b)에서 실패한다(혼합 조합 3·5·8). 목표 앞에서 턴하면 보류한 표지가 턴 뒤에 한 번 울린다(2.2 리뷰가 지키려던 것).
//
//  엔진이 @MainActor라 테스트 메서드는 async다(CLAUDE.md). test… 메서드는 매개변수를 갖지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class FreediveAlertCanonicalOrderTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private let feet = 0.3048

    override func tearDown() async throws {
        FreediveStateEngine.clearOrphanState()
        try await super.tearDown()
    }

    private enum Alert: Equatable, CustomStringConvertible {
        case mark(Double)
        case target(Double)
        var meters: Double { switch self { case .mark(let m), .target(let m): return m } }
        var description: String {
            switch self {
            case .mark(let m):   return String(format: "mark %.3f", m)
            case .target(let m): return String(format: "TARGET %.3f", m)
            }
        }
    }

    private func engine(target: Double, interval: Double) -> FreediveStateEngine {
        var s = FreediveSettings()
        s.enableSurfaceIntervalWarning = false
        s.enableDepthIntervalAlert = true
        s.depthIntervalMeters = interval
        s.enableTargetAlarm = true
        s.targetDepth = target
        s.maxDiveTime = 3600              // 잠수 시간 한계 경고가 표에 끼지 않게
        let e = FreediveStateEngine(settings: s)
        e.startSession(logTag: nil)
        return e
    }

    /// 수심 목록을 1 s 간격으로 흘리고 수심 표지·목표 알림만 순서대로 모은다.
    private func run(_ e: FreediveStateEngine, _ depths: [Double]) -> [Alert] {
        var out: [Alert] = []
        for (i, d) in depths.enumerated() {
            let events = e.tick(.init(depth: d, velocity: 0, now: base.addingTimeInterval(Double(i)), isSensorUnavailable: false))
            for ev in events {
                switch ev {
                case .depthMark(let m):          out.append(.mark(m))
                case .targetDepthReached(let m): out.append(.target(m))
                default: break
                }
            }
        }
        return out
    }

    /// 수면 → 35 m까지 0.1 m씩 곧게 하강(시작 sustain 두 tick 포함).
    private var straightDescent: [Double] {
        [2, 2] + stride(from: 2.1, through: 35.0, by: 0.1).map { ($0 * 10).rounded() / 10 }
    }

    /// (이름, 목표 m, 간격 m) — 목표·간격이 온 격자(m/ft)를 이름에 적는다.
    private var table: [(String, Double, Double)] {
        [
            ("1 m/m: 목표 30 m · 간격 10 m", 30, 10),
            ("2 ft/ft: 목표 100 ft · 간격 10 ft", 100 * feet, 10 * feet),
            ("3 혼합: 목표 100 ft · 간격 10 m(기본값)", 100 * feet, 10),
            ("4 혼합: 목표 30 m · 간격 10 ft", 30, 10 * feet),
            ("5 혼합: 목표 100 ft · 간격 5 m", 100 * feet, 5),
            ("6 혼합: 목표 65 ft · 간격 5 m", 65 * feet, 5),
            ("7 혼합: 목표 20 m · 간격 15 ft", 20, 15 * feet),
            ("8 혼합: 목표 33 ft · 간격 10 m", 33 * feet, 10),
        ]
    }

    func testTheTargetWinsItsWindowWhateverUnitGridTheSettingsCameFrom() async {
        let window = FreediveAlertPolicy.targetMergeWindowMeters
        for (name, target, interval) in table {
            let e = engine(target: target, interval: interval)
            let alerts = run(e, straightDescent)

            // (a) 목표는 정확히 한 번.
            let targets = alerts.filter { if case .target = $0 { return true }; return false }
            XCTAssertEqual(targets.count, 1, "\(name): 목표 알림 \(targets.count)번 — \(alerts)")
            guard let targetIndex = alerts.firstIndex(where: { if case .target = $0 { return true }; return false }) else { continue }

            // (b) 목표 창 안의 표지는 울리지 않는다 — 목표가 그 깊이를 알렸다(앞이든 뒤든).
            let windowMarks = alerts.filter { if case .mark(let m) = $0 { return abs(m - target) <= window }; return false }
            XCTAssertTrue(windowMarks.isEmpty,
                          "\(name): 목표 창(±\(window) m) 안의 표지가 따로 울렸다 — 표시 단위 격자가 알림 순서를 바꿨다: \(alerts)")

            // (c) 창 밖 표지는 모두 한 번씩, 얕은 것은 목표 앞 · 깊은 것은 뒤.
            var expected: [Double] = []
            var k = 1
            while Double(k) * interval <= 35.0 + 1e-9 {
                let m = Double(k) * interval
                if abs(m - target) > window { expected.append(m) }
                k += 1
            }
            let marks = alerts.compactMap { a -> Double? in if case .mark(let m) = a { return m }; return nil }
            XCTAssertEqual(marks.count, expected.count, "\(name): 창 밖 표지 수가 다르다 — \(alerts)")
            for (got, want) in zip(marks, expected) { XCTAssertEqual(got, want, accuracy: 1e-6, name) }
            for (i, a) in alerts.enumerated() {
                guard case .mark(let m) = a else { continue }
                if m < target { XCTAssertLessThan(i, targetIndex, "\(name): 목표보다 얕은 \(m) m 표지가 목표 뒤에 울렸다") }
                if m > target { XCTAssertGreaterThan(i, targetIndex, "\(name): 목표보다 깊은 \(m) m 표지가 목표 앞에 울렸다") }
            }

            // (d) 전체가 미터 기준 오름차순(곧은 하강에서 알림 순서 = 깊이 순서).
            for (a, b) in zip(alerts, alerts.dropFirst()) {
                XCTAssertLessThanOrEqual(a.meters, b.meters + 1e-9, "\(name): 미터 순서가 아니다 — \(alerts)")
            }
        }
    }

    /// 같은 깊이의 목표를 서로 다른 격자로 적은 조합들은 목표 주변에서 **같은 순서**를 낸다(목표 하나, 창 안 표지 없음).
    func testUnitGridsProduceTheSameOrderAroundTheTarget() async {
        let window = FreediveAlertPolicy.targetMergeWindowMeters
        func aroundTarget(_ target: Double, _ interval: Double) -> [String] {
            run(engine(target: target, interval: interval), straightDescent)
                .filter { abs($0.meters - target) <= window }
                .map { if case .target = $0 { return "target" } else { return "mark" } }
        }
        let metric = aroundTarget(30, 10)
        XCTAssertEqual(metric, ["target"])
        XCTAssertEqual(aroundTarget(100 * feet, 10 * feet), metric, "피트·피트")
        XCTAssertEqual(aroundTarget(100 * feet, 10), metric, "목표 피트 · 간격 미터 — 얕은 표지가 먼저 울렸다")
        XCTAssertEqual(aroundTarget(30, 10 * feet), metric, "목표 미터 · 간격 피트")
    }

    /// 목표 앞에서 턴하면 보류한 표지가 **턴 뒤 한 번** 울린다 — 30 m 통과를 아무것도 알리지 않는 일은 없다(2.2 리뷰).
    ///   목표 창만큼 올라오기 전(표지 수심 − 1 m)에는 울리지 않는다 — 표지 근처에서 수심이 흔들려도 목표보다 먼저 울리지 않게.
    func testAHeldMarkIsAnnouncedOnceWhenTheDiverTurnsShortOfTheTarget() async {
        let e = engine(target: 100 * feet, interval: 10)
        let descent: [Double] = [2, 2, 5, 9.9, 10.2, 15, 20.1, 25, 29.5, 29.95, 30.0, 30.2, 30.1, 30.3, 29.9, 29.5, 29.2]
        let before = run(e, descent)
        XCTAssertEqual(before, [.mark(10), .mark(20)], "창 안의 30 m 표지가 턴 전에 울렸다(또는 목표가 울렸다)")
        let after = run(e, [28.9, 27, 20, 15])
        XCTAssertEqual(after.count, 1, "턴 뒤 보류한 표지가 한 번 울리지 않았다: \(after)")
        if case .mark(let m)? = after.first { XCTAssertEqual(m, 30, accuracy: 1e-9) } else { XCTFail("\(after)") }
    }

    /// 판정 코드에는 표시 단위가 들어오지 않는다 — 입력은 모두 미터(주석 제외 소스 검사).
    func testTheDecisionNeverSeesTheDisplayUnit() throws {
        let url = URL(fileURLWithPath: repoRootPath()).appendingPathComponent("watch Watch App/FreediveAlertPolicy.swift")
        let code = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        for forbidden in ["DepthUnit", "depthUnit", ".feet", "depthInFeet", "feetToMeters"] {
            XCTAssertFalse(code.contains(forbidden), "알림 순서 판정이 표시 단위(\(forbidden))를 읽는다")
        }
    }

    private func repoRootPath(file: StaticString = #filePath) -> String {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent().path
    }
}
