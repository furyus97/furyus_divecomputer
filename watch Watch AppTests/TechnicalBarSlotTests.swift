//
//  TechnicalBarSlotTests.swift
//  watch Watch AppTests
//
//  2.2 (lane D) — 테크니컬(V5) 히어로 하단 바 3칸 선택.
//
//   1. 저장·전송 모양: 키가 없는 2.1 JSON은 종전 바(수온·경과시간·가스), 모르는 값은 비움, 절대 throw하지 않는다
//      (throw하면 상위 AppSettings가 통째로 기본값이 된다 — GF·ppO₂ 포함).
//   2. 폭: 모든 선택지 × 14개 로케일 × 미터/피트의 최악값 조합이 바에 들어간다 — 워치 런타임 UIFont(SF Compact)로
//      잰다(em 근사 금지 — FreediveCompactLabelTests의 교훈). 값 글꼴은 8.75pt(0.7) 아래로 내려가지 않고, 평상시
//      기본 3칸은 배율 1(종전 바와 같은 크기)이다. 2.2 (오너 결정 2026-09-27 §4): MAX/AVG는 단위를 싣는다 — 세 단계 폭 맞춤
//      (평상시 → 좁힘 → MAX·AVG 단위 공유) 어디서든 단위가 바에서 사라지지 않는다.
//   3. 값: 각 칸이 화면의 규칙(수온 '--', 심박 '--', HDG 폭 표본)을 따른다. 2.2 (오너 결정 2026-09-27 §2): GTR은 선택지에서
//      빠지고 HDG가 들어왔다 — HDG 칸만 CompassManager를 관찰하고 방위가 무효면 '--'(CompassValidityTests V9·V10).
//   4. 다이빙 중 도착한 변경은 세션이 끝날 때까지 적용되지 않는다(pendingDisplayConfig).
//   5. 안전 격자는 이 구성과 무관하다 — 선택지에 격자 칸이 없고, 격자 코드는 구성을 읽지 않는다.
//   6. 경과시간은 **정확히 한 번** 바에 있다(뺄 수 없고 자리만 옮긴다). 테크니컬 다이브 페이지에서 바텀타임을
//      그리는 곳이 이 바뿐이기 때문이다 — 그 사실(페이지 3에 TIME 행이 없다)도 소스로 고정해, 누가 다른 페이지에
//      TIME을 더하면 여기서 깨져 규칙과 설정 화면 문구를 다시 보게 한다(레인 D 리뷰 차단 사유).
//   7. 폭 모델은 실제 SwiftUI 배치와 교차 확인한다(ImageRenderer) — 폭 테스트가 모델 자신만 믿지 않게.
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async. test… 메서드는 매개변수를 갖지 않는다(#filePath는 헬퍼에만).
//

import SwiftUI
import UIKit
import XCTest
@testable import watch_Watch_App

final class TechnicalBarSlotTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 1. 저장·전송 모양

    func testDefaultsReproduceTheShippedBar() {
        XCTAssertEqual(TechnicalBarSlot.defaultSlots, [.waterTemp, .diveTime, .gasMix])
        XCTAssertEqual(WatchDisplayConfig.default.technicalBarSlots, [.waterTemp, .diveTime, .gasMix])
        XCTAssertEqual(WatchDisplayConfig.default.validated().technicalBarSlots, [.waterTemp, .diveTime, .gasMix])
        // 종전 바의 표식·색·글꼴: 온도계(연파랑) · 스톱워치(회색) · 가스(표식 없음, 13pt semibold 가스색)
        XCTAssertEqual(TechnicalBarSlot.waterTemp.marker, .symbol("thermometer.medium"))
        XCTAssertEqual(TechnicalBarSlot.waterTemp.markerTone, .blueLight)
        XCTAssertEqual(TechnicalBarSlot.diveTime.marker, .symbol("stopwatch"))
        XCTAssertEqual(TechnicalBarSlot.diveTime.markerTone, .gray)
        XCTAssertEqual(TechnicalBarSlot.gasMix.marker, .none)
        XCTAssertEqual(TechnicalBarSlot.gasMix.valueStyle, .gas)
        XCTAssertEqual(TechnicalBarSlot.gasMix.valueTone, .gas)
        XCTAssertEqual(TechnicalBarValueStyle.instrument.size, 12.5)
        XCTAssertEqual(TechnicalBarValueStyle.gas.size, 13)
        XCTAssertTrue(TechnicalBarValueStyle.instrument.monospacedDigits)
        XCTAssertFalse(TechnicalBarValueStyle.gas.monospacedDigits)
    }

    /// 2.1(151)이 저장한 모양 그대로 — technicalBarSlots 키가 없다.
    func testLegacyJSONWithoutTheKeyDecodesToTheShippedBar() throws {
        let json = #"{"version":2,"bottomCardFields":["diveTime","avgDepth","waterTemp"],"maxRingField":"maxDepth","theme":"ocean","accentRed":0.1,"accentGreen":0.7,"accentBlue":0.85,"useLegacyDiveLayout":false,"alertStyle":"all"}"#
        let c = try JSONDecoder().decode(WatchDisplayConfig.self, from: Data(json.utf8))
        XCTAssertEqual(c.technicalBarSlots, [.waterTemp, .diveTime, .gasMix])
        XCTAssertEqual(c.theme, .ocean, "새 키의 기본값이 다른 필드를 건드렸다")
        XCTAssertEqual(c.accentBlue, 0.85)

        // 아이폰 설정 페이로드(AppSettings에 중첩) — 워치가 실제로 받는 모양.
        let settingsJSON = #"{"ppO2Dive":1.3,"watchDisplayConfig":{"useLegacyDiveLayout":false}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(settingsJSON.utf8))
        XCTAssertEqual(s.watchDisplayConfig.technicalBarSlots, [.waterTemp, .diveTime, .gasMix])
        XCTAssertEqual(s.ppO2Dive, 1.3, "다른 설정이 기본값으로 초기화됐다")
    }

    /// 더 새 빌드(아이폰이 먼저 업데이트)가 보낸 모르는 선택지·잘못된 모양은 **throw하지 않는다**.
    func testUnknownOrMalformedSlotsNeverFailTheSettingsDecode() throws {
        let unknown = #"{"ppO2Dive":1.3,"watchDisplayConfig":{"technicalBarSlots":["waterTemp","cnsPercent","heading"]}}"#
        let a = try JSONDecoder().decode(AppSettings.self, from: Data(unknown.utf8))
        XCTAssertEqual(a.watchDisplayConfig.technicalBarSlots, [.waterTemp, .diveTime, .heading],
                       "모르는 값은 그 칸만 비우고, 빠진 경과시간이 그 빈칸(가운데)으로 들어간다")
        XCTAssertEqual(a.ppO2Dive, 1.3, "모르는 선택지 하나 때문에 ppO₂ 설정이 기본값으로 돌아갔다")

        let wrongType = #"{"ppO2Dive":1.25,"watchDisplayConfig":{"technicalBarSlots":7,"theme":"sunset"}}"#
        let b = try JSONDecoder().decode(AppSettings.self, from: Data(wrongType.utf8))
        XCTAssertEqual(b.watchDisplayConfig.technicalBarSlots, TechnicalBarSlot.defaultSlots)
        XCTAssertEqual(b.watchDisplayConfig.theme, .sunset)
        XCTAssertEqual(b.ppO2Dive, 1.25)
    }

    /// 2.2 (오너 결정 2026-09-27 §2 — 마이그레이션): GTR이 선택지에서 빠졌다. 2.2 TestFlight(154)까지의 저장본·짝 기기 페이로드에
    ///   남은 "gtr"은 throw 없이 **그 자리의 기본값**(수온 · 경과시간 · 가스)으로 읽힌다 — 그 값이 이미 다른 칸에 있으면 비움.
    ///   사용자가 고른 다른 칸은 옮기거나 지우지 않고, 다른 설정(GF·ppO₂·단위)은 그대로다.
    func testALegacyGTRSlotDecodesToThatPositionsDefault() throws {
        let table: [([String], [TechnicalBarSlot])] = [
            (["gtr", "diveTime", "gasMix"], [.waterTemp, .diveTime, .gasMix]),
            (["waterTemp", "diveTime", "gtr"], [.waterTemp, .diveTime, .gasMix]),
            (["gtr", "heartRate", "diveTime"], [.waterTemp, .heartRate, .diveTime]),
            (["maxDepth", "gtr", "diveTime"], [.maxDepth, .none, .diveTime]),        // 가운데 기본(경과시간)은 이미 있다
            (["gasMix", "diveTime", "gtr"], [.gasMix, .diveTime, .none]),            // 오른쪽 기본(가스)은 이미 있다
            (["gtr", "waterTemp", "diveTime"], [.none, .waterTemp, .diveTime]),      // 사용자가 옮겨 둔 수온을 건드리지 않는다
            (["diveTime", "gtr", "avgDepth"], [.diveTime, .none, .avgDepth]),
            (["gtr"], [.waterTemp, .diveTime, .gasMix]),
            (["heartRate", "maxDepth", "gtr"], [.heartRate, .diveTime, .gasMix]),    // 경과시간 규칙은 그대로(가운데를 덮는다)
            (["gtr", "diveTime", "heading"], [.waterTemp, .diveTime, .heading]),
        ]
        for (raw, expected) in table {
            XCTAssertEqual(TechnicalBarSlot.decodeTolerant(raw), expected, "\(raw)")
            // 워치가 실제로 받는 모양(아이폰 설정 페이로드 · UserDefaults의 WatchDisplayConfig) — throw하지 않고 다른 설정을 지킨다.
            let list = raw.map { "\"\($0)\"" }.joined(separator: ",")
            let json = #"{"ppO2Dive":1.3,"watchDisplayConfig":{"theme":"sunset","technicalBarSlots":["# + list + #"]}}"#
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertEqual(settings.watchDisplayConfig.technicalBarSlots, expected, "\(raw) (AppSettings)")
            XCTAssertEqual(settings.ppO2Dive, 1.3, "\(raw): 옛 GTR 칸 하나 때문에 ppO₂ 설정이 기본값으로 돌아갔다")
            XCTAssertEqual(settings.watchDisplayConfig.theme, .sunset)
        }
        // 다시 저장하면 새 모양이다 — "gtr"이 남지 않는다.
        var c = try JSONDecoder().decode(WatchDisplayConfig.self, from: Data(#"{"technicalBarSlots":["gtr","diveTime","maxDepth"]}"#.utf8))
        c = c.validated()
        let data = try JSONEncoder().encode(c)
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(raw["technicalBarSlots"] as? [String], ["waterTemp", "diveTime", "maxDepth"])
        // 은퇴 목록은 지금의 선택지와 겹치지 않는다(겹치면 살아 있는 선택이 기본값으로 바뀐다).
        for retired in TechnicalBarSlot.retiredRawValues { XCTAssertNil(TechnicalBarSlot(rawValue: retired)) }
    }

    func testNormalizationKeepsExactlyThreeSlotsWithoutDuplicates() {
        XCTAssertEqual(TechnicalBarSlot.normalized([.heading, .heading, .maxDepth]), [.heading, .diveTime, .maxDepth],
                       "중복을 비운 자리(가운데)에 빠진 경과시간이 들어간다")
        XCTAssertEqual(TechnicalBarSlot.normalized([.maxDepth]), [.maxDepth, .diveTime, .gasMix])
        XCTAssertEqual(TechnicalBarSlot.normalized([.diveTime]), [.diveTime, .none, .gasMix],
                       "빠진 칸을 기본값으로 채우다 이미 있는 값이 두 번 들어갔다")
        XCTAssertEqual(TechnicalBarSlot.normalized([]), TechnicalBarSlot.defaultSlots)
        XCTAssertEqual(TechnicalBarSlot.normalized([.heartRate, .avgDepth, .heading, .maxDepth]), [.heartRate, .diveTime, .heading],
                       "빈칸이 없으면 경과시간이 기본 자리(가운데)를 덮는다")

        var c = WatchDisplayConfig.default
        c.technicalBarSlots = [.avgDepth, .avgDepth]
        XCTAssertEqual(c.validated().technicalBarSlots, [.avgDepth, .diveTime, .gasMix])
    }

    // MARK: - 6. 경과시간은 정확히 한 번

    /// 경과시간을 넣는 자리: 가운데가 비었으면 가운데, 아니면 첫 빈칸, 빈칸이 없으면 가운데를 덮는다.
    ///   빈칸을 먼저 쓰는 이유 — 사용자가 고른 값을 하나도 잃지 않는다.
    func testAMissingDiveTimeGoesIntoAnEmptySpotBeforeReplacingAChoice() {
        XCTAssertEqual(TechnicalBarSlot.requiredSlot, .diveTime)
        XCTAssertEqual(TechnicalBarSlot.defaultSlots[TechnicalBarSlot.requiredSlotHomeIndex], .diveTime,
                       "기본 자리가 기본 배치의 경과시간 자리와 다르다")
        XCTAssertEqual(TechnicalBarSlot.normalized([.none, .none, .none]), [.none, .diveTime, .none])
        XCTAssertEqual(TechnicalBarSlot.normalized([.none, .none, .heading]), [.none, .diveTime, .heading])
        XCTAssertEqual(TechnicalBarSlot.normalized([.none, .maxDepth, .heading]), [.diveTime, .maxDepth, .heading],
                       "가운데가 차 있으면 첫 빈칸을 쓴다 — MAX를 지우지 않는다")
        XCTAssertEqual(TechnicalBarSlot.normalized([.heading, .maxDepth, .none]), [.heading, .maxDepth, .diveTime])
        XCTAssertEqual(TechnicalBarSlot.normalized([.heading, .maxDepth, .heartRate]), [.heading, .diveTime, .heartRate])
        // 이미 있는 경과시간은 움직이지 않는다 — 사용자가 옮긴 자리를 존중한다.
        XCTAssertEqual(TechnicalBarSlot.normalized([.diveTime, .heading, .none]), [.diveTime, .heading, .none])
        XCTAssertEqual(TechnicalBarSlot.normalized([.gasMix, .waterTemp, .diveTime]), [.gasMix, .waterTemp, .diveTime])
        XCTAssertEqual(TechnicalBarSlot.normalized([.diveTime, .diveTime, .diveTime]), [.diveTime, .none, .none])
        // 키가 없는 저장본·모르는 값만 있는 저장본도 경과시간을 그린다.
        XCTAssertEqual(TechnicalBarSlot.decodeTolerant(nil), TechnicalBarSlot.defaultSlots)
        XCTAssertEqual(TechnicalBarSlot.decodeTolerant(["x", "y", "z"]), [.none, .diveTime, .none])
        XCTAssertEqual(TechnicalBarSlot.decodeTolerant([]), TechnicalBarSlot.defaultSlots)
    }

    /// 전수: 길이 0~4의 모든 입력(8⁰ + … + 8⁴ = 4,681가지)에서 결과는 3칸, 경과시간은 정확히 한 번, 중복 없음,
    ///   멱등이며, 이미 올바른 구성은 바꾸지 않고, 빈칸이 있었다면 사용자가 고른 값을 하나도 잃지 않는다.
    func testEveryPossibleInputNormalizesToExactlyOneDiveTime() {
        let all = TechnicalBarSlot.allCases
        var inputs: [[TechnicalBarSlot]] = [[]]
        var frontier: [[TechnicalBarSlot]] = [[]]
        for _ in 1...4 {
            frontier = frontier.flatMap { prefix in all.map { prefix + [$0] } }
            inputs += frontier
        }
        XCTAssertEqual(inputs.count, 1 + 8 + 64 + 512 + 4096, "입력 열거가 깨졌다")
        for input in inputs {
            let out = TechnicalBarSlot.normalized(input)
            XCTAssertEqual(out.count, TechnicalBarSlot.slotCount, "\(input)")
            XCTAssertEqual(out.filter { $0 == .diveTime }.count, 1, "\(input) → \(out): 경과시간이 정확히 한 번이 아니다")
            let present = out.filter { $0 != .none }
            XCTAssertEqual(Set(present).count, present.count, "\(input) → \(out): 중복")
            XCTAssertEqual(TechnicalBarSlot.normalized(out), out, "\(input): 멱등이 아니다")

            let firstThree = Array(input.prefix(3))
            let firstThreeValid = firstThree.count == 3
                && firstThree.filter { $0 == .diveTime }.count == 1
                && Set(firstThree.filter { $0 != .none }).count == firstThree.filter { $0 != .none }.count
            if firstThreeValid {
                XCTAssertEqual(out, firstThree, "\(input): 이미 올바른 구성을 바꿨다")
            }
        }
    }

    /// 화면(모델 아님): 저장값이 무엇이든 — validated()를 거치지 않은 날것이라도 — 히어로 바는 경과시간을 정확히 한 번,
    ///   화면이 받은 실제 경과시간 문자열로 그린다. normalized에서 경과시간 보장을 빼면 이 테스트가 실패한다.
    func testTheHeroBarAlwaysDrawsTheDiveTimeExactlyOnce() async {
        await MainActor.run {
            let compass = CompassManager()
            var s = screen(config: .default, diveTime: "1:05:23", compass: compass)
            var checked = 0
            for a in TechnicalBarSlot.allCases {
                for b in TechnicalBarSlot.allCases {
                    for c in TechnicalBarSlot.allCases {
                        s.displayConfig.technicalBarSlots = [a, b, c]   // 날것 — 중복·경과시간 없음 포함
                        let times = s.v5BarItems.compactMap { $0 }.filter { $0.slot == .diveTime }
                        XCTAssertEqual(times.count, 1, "[\(a), \(b), \(c)]: 히어로 바에 경과시간이 \(times.count)번")
                        XCTAssertEqual(times.first?.value, "1:05:23", "[\(a), \(b), \(c)]: 경과시간 칸이 실제 경과시간을 그리지 않는다")
                        checked += 1
                    }
                }
            }
            XCTAssertEqual(checked, 512)
        }
    }

    /// 사실 고정: 테크니컬(V5) 경로에서 `diveTime`을 읽는 곳은 하단 바(`v5BarValue`) 하나뿐이다 — 페이지 3 정보 목록에
    ///   TIME 행이 없다. 나머지 한 곳은 클래식 전용 `valueFor`다. 이 사실이 '경과시간은 뺄 수 없다'의 근거이고,
    ///   아이폰 설정 화면 문구(display.bar.time_note)도 여기에 기댄다. 누가 다른 페이지에 TIME을 더하면 이 테스트가
    ///   깨진다 — 그때 규칙을 풀지, 문구를 바꿀지 다시 정하라.
    func testTheBottomBarIsTheOnlyTechnicalSurfaceThatShowsTheDiveTime() throws {
        let raw = try source("watch Watch App/ScubaMainScreenV2.swift")
        let v2 = raw.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        // 읽기 = 앞이 '.'·식별자 문자가 아니고 뒤가 식별자 문자·':'가 아닌 `diveTime`(케이스 `.diveTime`, 선언 `let diveTime:` 제외).
        let reads = try NSRegularExpression(pattern: #"(?<![.\w])diveTime(?![\w:])"#)
        let ns = v2 as NSString
        let matches = reads.matches(in: v2, range: NSRange(location: 0, length: ns.length))
        let lines = matches.map { m -> String in
            let lineRange = ns.lineRange(for: m.range)
            return ns.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(lines.count, 2, "ScubaMainScreenV2에서 diveTime을 읽는 곳이 늘었다(또는 줄었다): \(lines)")
        // 2.2 (오너 결정 §2): GTR 계산(v5BarGtrText)이 빠져 끝 앵커를 바로 다음 선언(v5BarSlot)으로 옮겼다.
        let barValue = try slice(compact(raw), from: "func v5BarValue(_ slot: TechnicalBarSlot) -> String {", to: "private func v5BarSlot(")
        XCTAssertTrue(barValue.contains("case .diveTime: return diveTime"), "하단 바가 경과시간을 그리지 않는다")
        let classic = try slice(compact(raw), from: "private func valueFor(_ field: DiveDataField) -> String {", to: "static func classicHeartRateText")
        XCTAssertTrue(classic.contains("case .diveTime: return diveTime"), "클래식 슬롯 경로가 바뀌었다 — 읽는 곳 목록을 다시 확인하라")
        // 페이지 3 정보 목록은 7행이고 TIME 행이 없다.
        let list = try slice(compact(raw), from: "var v5InfoScreenReference: some View {", to: ".frame(width: 197, height: 244)")
        XCTAssertEqual(list.components(separatedBy: "v5InfoRow(label:").count - 1, 7, "페이지 3 정보 목록의 행 수가 바뀌었다")
        XCTAssertFalse(list.contains("a11y.dive_time") || list.contains("label.time") || list.contains("\"TIME\""),
                       "페이지 3에 TIME 행이 생겼다 — '경과시간은 바에만 있다'는 전제가 바뀌었다")
        // V5 전용 컴포넌트(나침반·정지·가스 페이지)도 경과시간을 받지 않는다(미리보기 진입점의 생성자 인자는 제외).
        let v5Dir = repoRoot().appendingPathComponent("watch Watch App/Components/V5")
        let files = try FileManager.default.contentsOfDirectory(atPath: v5Dir.path).filter { $0.hasSuffix(".swift") }
        XCTAssertFalse(files.isEmpty)
        for file in files where file != "V5DevPreviewEntry.swift" {
            let src = try String(contentsOf: v5Dir.appendingPathComponent(file), encoding: .utf8)
            let n = reads.numberOfMatches(in: src, range: NSRange(location: 0, length: (src as NSString).length))
            XCTAssertEqual(n, 0, "\(file)이 경과시간을 읽는다 — 하단 바 규칙과 설정 화면 문구를 다시 볼 것")
        }
    }

    func testRoundTripPreservesTheChoice() throws {
        var c = WatchDisplayConfig.default
        c.technicalBarSlots = [.heading, .none, .diveTime]
        let data = try JSONEncoder().encode(c)
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(raw["technicalBarSlots"] as? [String], ["heading", "none", "diveTime"], "영속 모양은 rawValue 문자열 배열이다")
        XCTAssertEqual(try JSONDecoder().decode(WatchDisplayConfig.self, from: data), c)
    }

    // MARK: - 2. 폭 (워치 런타임 UIFont)

    private enum Units: CaseIterable { case metric, imperial }

    private func depthFormatter(_ locale: String) -> NumberFormatter {
        // UnitConversion.decimal과 같은 설정 — 로케일 소수점만 다르다.
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        f.locale = Locale(identifier: locale)
        return f
    }

    /// 선택지별 후보 값 — 실제 화면이 만들 수 있는 모양의 끝값까지.
    private func candidates(_ slot: TechnicalBarSlot, locale: String, units: Units) -> [String] {
        switch slot {
        case .waterTemp:
            return units == .metric ? ["--", "-2°C", "9°C", "24°C", "35°C", "40°C"]
                                    : ["--", "28°F", "75°F", "95°F", "104°F"]
        case .diveTime:
            return ["00:00", "12:34", "59:59", "1:05:23", "9:59:59"]
        case .gasMix:
            return ["AIR", "EAN22", "EAN32", "EAN40"]
        case .maxDepth, .avgDepth:
            if units == .imperial { return ["0", "33", "80", "131", "148", "328"] }
            let f = depthFormatter(locale)
            return [0, 9.9, 24.3, 39.9, 45.0, 99.9].map { f.string(from: NSNumber(value: $0)) ?? "" }
        case .heartRate:
            return ["--", "96", "188", "220"]
        case .heading:
            // 2.2 (오너 결정 §2): 폭 맞춤은 표본('000°')으로 한다 — 화면은 라이브 방위를 관찰하지 않는다. 실제 값도 이 폭 이하다.
            return ["--", "000°", "359°", TechnicalBarSlot.headingWidthSample]
        case .none:
            return [""]
        }
    }

    private let measure = TechnicalBarLayout.Measure.uiKit

    private func widest(_ slot: TechnicalBarSlot, locale: String, units: Units) -> String {
        candidates(slot, locale: locale, units: units).max { a, b in
            TechnicalBarLayout.valueWidth(.init(slot: slot, value: a), scale: 1, measure: measure)
                < TechnicalBarLayout.valueWidth(.init(slot: slot, value: b), scale: 1, measure: measure)
        } ?? ""
    }

    /// 핵심: 어떤 3칸 조합이든, 어떤 로케일·단위의 최악값이든 바닥 배율(8.75pt) 안에서 154pt에 들어간다.
    func testEveryCombinationFitsTheBarAtOrAboveTheFloor() {
        XCTAssertGreaterThanOrEqual(TechnicalBarValueStyle.instrument.size * TechnicalBarLayout.minimumValueScale, 8.75 - 0.001)
        XCTAssertGreaterThanOrEqual(TechnicalBarValueStyle.gas.size * TechnicalBarLayout.minimumValueScale, 8.75 - 0.001)
        XCTAssertGreaterThanOrEqual(TechnicalBarLayout.markerSize, 9, "표식은 줄이지 않는다 — 8pt는 마스크 너머로 읽히지 않는다")

        var worstScale: CGFloat = 1
        var worstCombo = ""
        var worstSlack: CGFloat = .greatestFiniteMagnitude
        var checked = 0
        var compactLayouts = 0
        var sharedLayouts = 0
        var unmarkedTimeLayouts = 0
        for locale in locales {
            for units in Units.allCases {
                var widestValue: [TechnicalBarSlot: String] = [:]
                for slot in TechnicalBarSlot.allCases { widestValue[slot] = widest(slot, locale: locale, units: units) }
                for a in TechnicalBarSlot.allCases {
                    for b in TechnicalBarSlot.allCases {
                        for c in TechnicalBarSlot.allCases {
                            let slots = [a, b, c]
                            guard TechnicalBarSlot.normalized(slots) == slots else { continue }   // 저장될 수 없는 조합
                            let items = TechnicalBarLayout.items(slots: slots, depthUnitSymbol: units == .metric ? "m" : "ft") { widestValue[$0] ?? "" }
                            let fit = TechnicalBarLayout.fit(items, measure: measure)
                            let drawn = TechnicalBarLayout.renderedItems(items, fit: fit)
                            let scale = fit.scale
                            let width = TechnicalBarLayout.requiredWidth(drawn, scale: scale, barSpacing: fit.barSpacing, measure: measure)
                            XCTAssertLessThanOrEqual(width, fit.availableWidth + 0.01,
                                                     "\(locale)/\(units) \(slots.map(\.rawValue)): 바닥 배율 \(scale)에서도 \(width)pt > \(fit.availableWidth)pt — 잘린다")
                            XCTAssertGreaterThanOrEqual(scale, TechnicalBarLayout.minimumValueScale)
                            // 2.2 (오너 결정 §4 · lane watchui 리뷰 major): 그려지는 수심 값은 **하나도 빠짐없이** 자기 단위를 싣거나,
                            //   바로 이웃한(자리 차이 1) 수심 칸이 공유 단위를 싣는다. 종전 검사('수심 단위가 적어도 하나')는
                            //   [MAX, 경과시간, AVG]에서 MAX가 단위 없이 남는 것을 통과시켰다.
                            let unitSymbol = units == .metric ? "m" : "ft"
                            let depthPositions = drawn.indices.filter { drawn[$0]?.slot.showsDepthUnit == true }
                            for i in depthPositions where drawn[i]?.unit != unitSymbol {
                                XCTAssertNil(drawn[i]?.unit, "\(locale)/\(units) \(slots.map(\.rawValue)): 수심 단위가 다른 기호다")
                                let neighbours = [i - 1, i + 1].filter { drawn.indices.contains($0) }
                                XCTAssertTrue(neighbours.contains { drawn[$0]?.slot.showsDepthUnit == true && drawn[$0]?.unit == unitSymbol },
                                              "\(locale)/\(units) \(slots.map(\.rawValue)) → \(drawn.map { $0.map { "\($0.value)\($0.unit ?? "")" } ?? "_" }): "
                                              + "\(drawn[i]?.slot.rawValue ?? "?") 값에 자기 단위도, 이웃한 공유 단위도 없다")
                            }
                            // 값·자리는 어느 단계에서도 그대로다(단계는 단위·표식만 뗀다). 표식을 떼는 칸은 3b의 경과시간뿐이다.
                            XCTAssertEqual(drawn.map { $0?.slot }, items.map { $0?.slot })
                            XCTAssertEqual(drawn.map { $0?.value }, items.map { $0?.value })
                            for item in drawn.compactMap({ $0 }) where item.slot != .diveTime {
                                XCTAssertTrue(item.showsMarker, "\(slots.map(\.rawValue)): \(item.slot.rawValue) 표식을 뗐다 — 경과시간만 뗄 수 있다")
                            }
                            if fit.sharedUnit {
                                XCTAssertFalse(fit.timeMarkerHidden)
                                XCTAssertEqual(depthPositions.count, 2, "\(slots.map(\.rawValue)): MAX·AVG가 함께가 아닌데 단위를 공유했다")
                                XCTAssertEqual(depthPositions.last! - depthPositions.first!, 1, "\(slots.map(\.rawValue)): 이웃이 아닌 두 수심 칸이 단위를 공유했다")
                                XCTAssertNil(drawn[depthPositions.first!]?.unit)
                                XCTAssertNotNil(drawn[depthPositions.last!]?.unit, "공유 단위는 두 번째 수심 칸 뒤에 있어야 한다")
                                sharedLayouts += 1
                            } else if fit.timeMarkerHidden {
                                XCTAssertEqual(depthPositions.count, 2, "\(slots.map(\.rawValue)): MAX·AVG가 함께가 아닌데 경과시간 글리프를 뗐다")
                                XCTAssertGreaterThan(depthPositions.last! - depthPositions.first!, 1, "\(slots.map(\.rawValue)): 이웃인데 공유 대신 글리프를 뗐다")
                                XCTAssertTrue(depthPositions.allSatisfy { drawn[$0]?.unit == unitSymbol }, "3b에서는 수심 값마다 자기 단위다")
                                XCTAssertEqual(drawn.compactMap { $0 }.first { $0.slot == .diveTime }?.marker, TechnicalBarMarker.none)
                                unmarkedTimeLayouts += 1
                            } else if fit.compact {
                                compactLayouts += 1
                            }
                            if scale < worstScale || (scale == worstScale && fit.availableWidth - width < worstSlack) {
                                worstScale = scale
                                worstSlack = fit.availableWidth - width
                                worstCombo = "\(locale)/\(units) \(slots.map(\.rawValue)) \(drawn.compactMap { $0.map { "\($0.value)\($0.unit ?? "")" } }) compact=\(fit.compact) shared=\(fit.sharedUnit)"
                            }
                            checked += 1
                        }
                    }
                }
            }
        }
        // 저장될 수 있는 조합 = 경과시간 자리 3 × 나머지 두 칸(다른 선택지 n개 + 비움, 같은 선택지 중복 제외).
        let others = TechnicalBarSlot.allCases.count - 2
        let perLocaleUnits = TechnicalBarSlot.slotCount * ((others + 1) * (others + 1) - others)
        XCTAssertEqual(checked, 14 * 2 * perLocaleUnits, "조합 열거가 깨졌다")
        // 기록용: 최악 배율과 조합(실패 메시지에 같이 찍힌다).
        XCTAssertGreaterThanOrEqual(worstScale, TechnicalBarLayout.minimumValueScale, worstCombo)
        print("LANE-D worst bar scale \(worstScale) slack \(worstSlack)pt at \(worstCombo) over \(checked) layouts "
              + "(compact \(compactLayouts), shared unit \(sharedLayouts), time glyph off \(unmarkedTimeLayouts))")
        // 두 3단계가 실제로 쓰인다 — 쓰이지 않으면 위 검사는 아무것도 재지 않은 것이다.
        XCTAssertGreaterThan(sharedLayouts, 0, "이웃한 MAX·AVG의 단위 공유 단계를 한 번도 거치지 않았다")
        XCTAssertGreaterThan(unmarkedTimeLayouts, 0, "사이에 경과시간이 있는 MAX·AVG 배치(3b)를 한 번도 거치지 않았다")
    }

    /// 평상시 기본 3칸(1시간 미만 · 흔한 수온 · AIR/EAN32)은 배율 1 — 종전 바와 같은 12.5/13pt다.
    func testTheDefaultBarKeepsTheShippedSizesForOrdinaryValues() {
        for units in Units.allCases {
            let temps = units == .metric ? ["24°C", "9°C", "--"] : ["75°F", "48°F", "--"]
            for temp in temps {
                for time in ["00:00", "12:34", "59:59"] {
                    for gas in ["AIR", "EAN32", "EAN40"] {
                        let items = TechnicalBarLayout.items(slots: TechnicalBarSlot.defaultSlots, depthUnitSymbol: units == .metric ? "m" : "ft") { slot in
                            switch slot {
                            case .waterTemp: return temp
                            case .diveTime:  return time
                            default:         return gas
                            }
                        }
                        XCTAssertEqual(TechnicalBarLayout.valueScale(items, measure: measure), 1,
                                       "\(temp) · \(time) · \(gas): 평상시 기본 바가 종전보다 작게 그려진다")
                        XCTAssertEqual(TechnicalBarLayout.fit(items, measure: measure),
                                       TechnicalBarLayout.Fit(scale: 1, compact: false, sharedUnit: false),
                                       "\(temp) · \(time) · \(gas): 평상시 기본 바가 좁힘·단위 공유 단계로 갔다(종전과 다른 그림)")
                    }
                }
            }
        }
    }

    func testTheScaleShrinksOnlyAsFarAsNeeded() {
        // 평상시 단계에서 넘치는 조합: 바닥까지 떨어뜨리지 않고 들어가는 가장 큰 배율을 고른다.
        let items = TechnicalBarLayout.items(slots: [.maxDepth, .heartRate, .diveTime], depthUnitSymbol: "m") { slot in
            switch slot {
            case .maxDepth:  return "39.9"
            case .heartRate: return "188"
            default:         return "1:05:23"
            }
        }
        let fit = TechnicalBarLayout.fit(items, measure: measure)
        XCTAssertFalse(fit.compact, "평상시 단계에 드는 조합이 좁힘 단계로 갔다")
        XCTAssertLessThan(fit.scale, 1, "넘치는 조합인데 줄지 않았다 — 사례가 사례가 아니다")
        XCTAssertLessThanOrEqual(TechnicalBarLayout.requiredWidth(items, scale: fit.scale, measure: measure), TechnicalBarLayout.contentWidth)
        XCTAssertGreaterThan(TechnicalBarLayout.requiredWidth(items, scale: min(1, fit.scale + 0.02), measure: measure),
                             TechnicalBarLayout.contentWidth, "필요 이상으로 줄였다")
        // 빈 바, 경과시간 한 칸 + 짧은 값은 배율 1.
        XCTAssertEqual(TechnicalBarLayout.valueScale([nil, nil, nil], measure: measure), 1)
        let sparse = TechnicalBarLayout.items(slots: [.none, .diveTime, .heading], depthUnitSymbol: "m") { $0 == .diveTime ? "9:59:59" : TechnicalBarSlot.headingWidthSample }
        XCTAssertEqual(sparse.compactMap { $0?.slot }, [.diveTime, .heading])
        XCTAssertEqual(TechnicalBarLayout.valueScale(sparse, measure: measure), 1)
    }

    /// 2.2 (오너 결정 §4): 세 단계는 **필요할 때만** 차례로 간다 — 좁힘은 평상시가 바닥에서도 넘칠 때, 3단계는 좁힘도
    ///   넘치고 MAX·AVG가 함께일 때만. 3단계의 방법은 배치가 정한다(lane watchui 리뷰 major): 두 수심 칸이 이웃이면 단위
    ///   공유(두 번째 수심 칸 뒤에 한 번), 사이에 경과시간이 있으면 공유하지 않고 경과시간 글리프를 뗀다(수심 값마다 자기 단위).
    func testTheFitStepsAreTakenOnlyWhenNeeded() {
        let floor = TechnicalBarLayout.minimumValueScale
        // 좁힘: 1시간+ · MAX(단위) · HDG.
        let compact = TechnicalBarLayout.items(slots: [.diveTime, .maxDepth, .heading], depthUnitSymbol: "m") { slot in
            switch slot {
            case .diveTime: return "9:59:59"
            case .maxDepth: return "99.9"
            default:        return TechnicalBarSlot.headingWidthSample
            }
        }
        XCTAssertGreaterThan(TechnicalBarLayout.requiredWidth(compact, scale: floor, measure: measure), TechnicalBarLayout.contentWidth,
                             "평상시 단계에 드는 조합이다 — 좁힘 사례가 아니다")
        let c = TechnicalBarLayout.fit(compact, measure: measure)
        XCTAssertTrue(c.compact)
        XCTAssertFalse(c.sharedUnit, "MAX 하나뿐인데 단위를 공유했다")
        XCTAssertEqual(c.leadingInset, 0)
        XCTAssertEqual(c.barSpacing, TechnicalBarLayout.compactSpacing)
        XCTAssertLessThanOrEqual(TechnicalBarLayout.requiredWidth(compact, scale: c.scale, barSpacing: c.barSpacing, measure: measure),
                                 c.availableWidth)
        XCTAssertEqual(TechnicalBarLayout.renderedItems(compact, fit: c), compact, "좁힘 단계가 단위를 뗐다")

        // 3a 단위 공유: 1시간+ · MAX · AVG가 **이웃**(미터). 좁힘만으로는 넘친다.
        let adjacent = TechnicalBarLayout.items(slots: [.maxDepth, .avgDepth, .diveTime], depthUnitSymbol: "m") { slot in
            switch slot {
            case .diveTime: return "9:59:59"
            default:        return "99.9"
            }
        }
        XCTAssertGreaterThan(TechnicalBarLayout.requiredWidth(adjacent, scale: floor, barSpacing: TechnicalBarLayout.compactSpacing, measure: measure),
                             TechnicalBarLayout.frameWidth, "좁힘 단계에 드는 조합이다 — 3단계 사례가 아니다")
        let a = TechnicalBarLayout.fit(adjacent, measure: measure)
        XCTAssertTrue(a.compact && a.sharedUnit)
        XCTAssertFalse(a.timeMarkerHidden, "이웃한 두 수심 칸인데 경과시간 글리프를 뗐다")
        let drawnAdjacent = TechnicalBarLayout.renderedItems(adjacent, fit: a)
        XCTAssertEqual(drawnAdjacent.map { $0?.unit }, [nil, "m", nil], "공유 단위는 바 순서상 두 번째 수심 칸(AVG) 뒤에 한 번")
        XCTAssertEqual(drawnAdjacent.map { $0?.value }, adjacent.map { $0?.value }, "단위 공유가 값을 바꿨다")
        XCTAssertEqual(drawnAdjacent.map { $0?.marker }, adjacent.map { $0?.slot.marker }, "단위 공유가 표식을 뗐다")
        XCTAssertLessThanOrEqual(TechnicalBarLayout.requiredWidth(drawnAdjacent, scale: a.scale, barSpacing: a.barSpacing, measure: measure),
                                 a.availableWidth)

        // 3b: 1시간+ · MAX · AVG 사이에 경과시간(미터) — 오너가 고른 [수온, 경과시간, 가스]의 양옆을 MAX·AVG로 바꾸면 이 배치다.
        //   AVG 옆 단위는 경과시간 너머의 MAX를 설명하지 못한다 → 공유하지 않는다. 경과시간 글리프를 떼고 두 값이 각자 단위를 싣는다.
        for slots in [[TechnicalBarSlot.maxDepth, .diveTime, .avgDepth], [.avgDepth, .diveTime, .maxDepth]] {
            let apart = TechnicalBarLayout.items(slots: slots, depthUnitSymbol: "m") { slot in
                switch slot {
                case .diveTime: return "1:05:23"
                default:        return "18.4"
                }
            }
            XCTAssertGreaterThan(TechnicalBarLayout.requiredWidth(apart, scale: floor, barSpacing: TechnicalBarLayout.compactSpacing, measure: measure),
                                 TechnicalBarLayout.frameWidth, "\(slots): 좁힘 단계에 드는 조합이다 — 3단계 사례가 아니다")
            let b = TechnicalBarLayout.fit(apart, measure: measure)
            XCTAssertTrue(b.compact && b.timeMarkerHidden, "\(slots): 3b단계로 가지 않았다 — \(b)")
            XCTAssertFalse(b.sharedUnit, "\(slots): 이웃이 아닌 MAX·AVG가 단위를 공유했다 — 한쪽 값이 단위 없이 남는다")
            let drawn = TechnicalBarLayout.renderedItems(apart, fit: b)
            XCTAssertEqual(drawn.map { $0?.unit }, ["m", nil, "m"], "\(slots): 수심 값마다 자기 단위가 있어야 한다")
            XCTAssertEqual(drawn.map { $0?.value }, apart.map { $0?.value }, "3b가 값을 바꿨다")
            XCTAssertEqual(drawn.map { $0?.marker }, [apart[0]?.slot.marker, TechnicalBarMarker.none, apart[2]?.slot.marker],
                           "\(slots): 3b는 경과시간 글리프만 뗀다 — MAX·AVG 코드는 남는다")
            XCTAssertGreaterThanOrEqual(b.scale, floor)
            XCTAssertLessThanOrEqual(TechnicalBarLayout.requiredWidth(drawn, scale: b.scale, barSpacing: b.barSpacing, measure: measure),
                                     b.availableWidth, "\(slots): 3b에서도 넘친다")
            // 3b 없이(공유도 없이) 각자 단위를 8pt 바닥까지 눌러도 들어가지 않는다 — 3b가 필요한 이유(주석의 161pt).
            XCTAssertGreaterThan(TechnicalBarLayout.requiredWidth(apart, scale: 8 / TechnicalBarValueStyle.instrument.size,
                                                                  barSpacing: TechnicalBarLayout.compactSpacing, measure: measure),
                                 TechnicalBarLayout.frameWidth, "\(slots): 8pt 바닥이면 표식을 떼지 않고도 든다 — 3b를 다시 검토할 것")
        }
        // 수심 칸이 하나거나 두 수심 칸이 떨어져 있으면 공유는 아무것도 하지 않는다.
        XCTAssertEqual(TechnicalBarLayout.sharingUnit(compact), compact)
        let apart = TechnicalBarLayout.items(slots: [.maxDepth, .diveTime, .avgDepth], depthUnitSymbol: "m") { _ in "18.4" }
        XCTAssertEqual(TechnicalBarLayout.sharingUnit(apart), apart, "떨어진 두 수심 칸이 단위를 나눠 쓴다")
        XCTAssertFalse(TechnicalBarLayout.depthSlotsAreAdjacent(apart))
        XCTAssertTrue(TechnicalBarLayout.depthSlotsAreAdjacent(adjacent))
    }

    // MARK: - 3. 값 (화면이 실제로 만드는 문자열)

    @MainActor
    private func screen(config: WatchDisplayConfig, heartRate: Int = 96, tempMeasured: Bool = true,
                        unavailable: Bool = false, estimate: GasEstimator.Estimate? = nil,
                        diveTime: String = "12:34", maxDepth: Double = 24.3, avgDepth: Double = 14.2,
                        compass: CompassManager? = nil) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: unavailable ? "--" : "18.5",
            maxDepth: maxDepth,
            ascentRateDisplay: 0,
            ndl: 32,
            ndlBlinking: false,
            diveTime: diveTime,
            avgDepth: avgDepth,
            tempDisplay: 24,
            tankConfig: TankConfig(),
            gasEstimate: estimate,
            heading: 0,
            gfLow: 0.4,
            gfHigh: 0.8,
            isDiving: true,
            decoRequired: false,
            heartRate: heartRate,
            batteryLevel: 0.8,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: .constant(0),
            displayConfig: config,
            depthMeters: unavailable ? 0 : 18.5,
            compassManager: compass ?? CompassManager()
        )
        s.depthDerivedValuesUnavailable = unavailable
        s.tempIsMeasured = tempMeasured
        return s
    }

    private func config(_ slots: [TechnicalBarSlot]) -> WatchDisplayConfig {
        var c = WatchDisplayConfig.default
        c.technicalBarSlots = slots
        return c
    }

    func testTheDefaultScreenDrawsTheShippedThreeValues() async {
        await MainActor.run {
            let s = screen(config: .default)
            let tempUnit = WatchSettingsManager.shared.settings.temperatureUnit
            let expectedTemp = "\(s.v5TempValue)\(tempUnit.symbol)"
            XCTAssertEqual(s.v5BarItems, [.init(slot: .waterTemp, value: expectedTemp),
                                          .init(slot: .diveTime, value: "12:34"),
                                          .init(slot: .gasMix, value: "AIR")])
        }
    }

    func testEachSlotFollowsTheInstrumentRules() async {
        await MainActor.run {
            let all = screen(config: config([.maxDepth, .avgDepth, .diveTime]))
            XCTAssertEqual(all.v5BarItems.map { $0?.value }, [all.v5DepthStr(24.3), all.v5DepthStr(14.2), "12:34"])
            XCTAssertEqual(screen(config: config([.heartRate, .diveTime, .none])).v5BarItems.map { $0?.value }, ["96", "12:34", nil])
            XCTAssertEqual(all.v5BarA11yValue(.init(slot: .maxDepth, value: all.v5DepthStr(24.3))),
                           "\(all.v5DepthStr(24.3)) \(WatchSettingsManager.shared.settings.depthUnit.symbol)",
                           "VoiceOver는 단위를 읽는다(화면은 MAX 코드 + 숫자)")

            // 측정되지 않은 값은 '--' — 수온 24 °C 앵커, 심박 0을 측정값처럼 그리지 않는다.
            XCTAssertEqual(screen(config: .default, tempMeasured: false).v5BarValue(.waterTemp), "--")
            XCTAssertEqual(screen(config: .default, heartRate: 0).v5BarValue(.heartRate), "--")

            // HDG: 화면(v5BarValue)은 폭 맞춤용 표본만 싣는다 — 라이브 방위는 V5BarHeadingCell이 관찰해 그린다.
            let hdg = screen(config: config([.heading, .none, .none]))
            XCTAssertEqual(hdg.v5BarValue(.heading), TechnicalBarSlot.headingWidthSample)
            XCTAssertEqual(hdg.v5BarItems.map { $0?.slot }, [.heading, .diveTime, nil],
                           "비움 칸이 그려지거나, 빠진 경과시간이 가운데 빈칸에 들어가지 않았다")
            XCTAssertNil(hdg.v5BarItems[0]?.unit, "HDG에 수심 단위가 붙었다")
            XCTAssertEqual(TechnicalBarSlot.heading.marker, .code("HDG"))
            XCTAssertEqual(TechnicalBarSlot.heading.markerTone, .blue)
        }
    }

    /// HDG 값 — 나침반 페이지 판독부와 같은 3자리 + '°', 무효면 '--'(무효한 방위를 정밀 방위처럼 그리지 않는다).
    func testTheHeadingTextFollowsTheCompassPageRules() {
        XCTAssertEqual(TechnicalBarSlot.headingText(7, isValid: true), "007°")
        XCTAssertEqual(TechnicalBarSlot.headingText(0, isValid: true), "000°")
        XCTAssertEqual(TechnicalBarSlot.headingText(359.4, isValid: true), "359°")
        XCTAssertEqual(TechnicalBarSlot.headingText(359.6, isValid: true), "000°", "반올림 360°는 000°")
        XCTAssertEqual(TechnicalBarSlot.headingText(-10, isValid: true), "350°")
        XCTAssertEqual(TechnicalBarSlot.headingText(123, isValid: false), "--", "무효한 방위가 숫자로 그려진다")
        XCTAssertEqual(TechnicalBarSlot.headingText(0, isValid: false), "--", "권한 거부·첫 콜백 전의 초기값 0.0이 000°로 그려진다")
        XCTAssertEqual(TechnicalBarSlot.headingText(.nan, isValid: true), "--")
        // 폭 예약 표본은 유효한 모든 값보다 좁지 않다(고정폭 숫자) — HDG 칸이 표본 폭으로 값 칸을 고정한다.
        let measure = TechnicalBarLayout.Measure.uiKit
        let sample = TechnicalBarLayout.valueWidth(.init(slot: .heading, value: TechnicalBarSlot.headingWidthSample), scale: 1, measure: measure)
        for deg in stride(from: 0, to: 360, by: 1) {
            let text = TechnicalBarSlot.headingText(Double(deg), isValid: true)
            XCTAssertLessThanOrEqual(TechnicalBarLayout.valueWidth(.init(slot: .heading, value: text), scale: 1, measure: measure), sample, text)
        }
        XCTAssertLessThanOrEqual(TechnicalBarLayout.valueWidth(.init(slot: .heading, value: "--"), scale: 1, measure: measure), sample)
    }

    // MARK: - 4. 다이빙 중 변경은 세션 종료 후

    /// 결정: 다이빙·Ready·복구 창 중 아이폰에서 바꾼 하단 바는 **세션이 끝난 뒤** 적용한다(다른 표시 설정과 같은 큐).
    ///   이유 — 바는 물속 결정의 입력(바텀타임)을 싣는다. 다이버는 물에 들어가기 전에 본 배치로 숫자를 읽는데,
    ///   경과시간이 있던 칸에 다이빙 중 조용히 MAX가 들어오면 24.3을 경과시간으로 읽을 수 있다.
    ///   (격리: setDivingActive(false)는 전체 적용을 다음 런루프로 미룬다 — 복원 전에 그 블록을 흘려보낸다.)
    func testABarChangeArrivingMidDiveWaitsForTheDiveToEnd() async {
        let m = WatchSettingsManager.shared
        let key = "WatchDisplayConfig"
        let savedActive = m.activeDisplayConfig
        let savedPending = m.pendingDisplayConfig
        let savedData = UserDefaults.standard.data(forKey: key)
        let wasDiving = m.isDivingActive
        defer {
            m.activeDisplayConfig = savedActive
            m.pendingDisplayConfig = savedPending
            if let savedData { UserDefaults.standard.set(savedData, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        XCTAssertFalse(wasDiving, "테스트 호스트가 다이빙 중이다 — 이 테스트의 전제가 깨졌다")

        let target: [TechnicalBarSlot] = TechnicalBarSlot.normalized(savedActive.technicalBarSlots) == [.maxDepth, .heading, .diveTime]
            ? [.heartRate, .diveTime, .avgDepth] : [.maxDepth, .heading, .diveTime]
        var incoming = savedActive
        incoming.technicalBarSlots = target

        m.setDivingActive(true)
        m.applyDisplayConfig(incoming)
        XCTAssertEqual(m.activeDisplayConfig.technicalBarSlots, savedActive.technicalBarSlots, "다이빙 중에 하단 바가 바뀌었다")
        XCTAssertEqual(m.pendingDisplayConfig?.technicalBarSlots, target, "다이빙 중 변경이 큐에 들어가지 않았다(유실)")

        m.setDivingActive(false)
        XCTAssertEqual(m.activeDisplayConfig.technicalBarSlots, target, "다이빙이 끝났는데 대기 중이던 하단 바가 적용되지 않았다")
        XCTAssertNil(m.pendingDisplayConfig)
        // setDivingActive(false)가 예약한 지연 전체 적용(schedulePendingFullApply)을 defer 복원 **전에** 실행시킨다 —
        //   메인 큐는 FIFO라 이 홉이 돌아올 때 그 블록은 이미 끝났다. 없으면 복원 뒤에 알림 게시·적용이 새어 나간다.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }

    /// 화면은 큐를 거친 설정(activeDisplayConfig)을 받는다 — settings.watchDisplayConfig(즉시 갱신)를 받으면 큐가 무의미하다.
    func testBothScubaCallSitesRenderTheQueuedConfig() throws {
        let dmv = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(dmv.components(separatedBy: "displayConfig: settingsManager.activeDisplayConfig,").count - 1, 2,
                       "손목 올림·AOD 두 호출부가 큐를 거친 표시 설정을 넘기지 않는다")
        XCTAssertFalse(dmv.contains("displayConfig: settingsManager.settings.watchDisplayConfig"))
        let mgr = compact(try source("watch Watch App/WatchSettingsManager.swift"))
        let apply = try slice(mgr, from: "func applyDisplayConfig(_ config: WatchDisplayConfig) {", to: "func applyPendingDisplayConfig()")
        XCTAssertTrue(apply.contains("if isDivingActive || isReadyActive || isRecoveryCandidateWindow { pendingDisplayConfig = validated"),
                      "다이빙·Ready·복구 창 큐잉 조건이 바뀌었다")
    }

    // MARK: - 5. 안전 격자는 고정

    func testTheSafetyGridIsNotSelectable() throws {
        let raw = Set(TechnicalBarSlot.allCases.map(\.rawValue))
        XCTAssertEqual(raw, ["waterTemp", "diveTime", "gasMix", "maxDepth", "avgDepth", "heartRate", "heading", "none"])
        for forbidden in ["depth", "ndl", "tts", "stop", "stopAt", "ascentRate", "ceiling", "deco", "alarm"] {
            XCTAssertFalse(raw.contains(forbidden), "안전 격자 칸(\(forbidden))이 선택지에 있다 — 숨기거나 옮길 수 있게 된다")
        }
        // 구성을 읽는 곳은 하단 바 한 곳뿐이다 — 격자(NDL·TTS·STOP AT·ASC RATE·알람 칩)는 구성과 무관하다.
        let v2 = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertEqual(v2.components(separatedBy: "technicalBarSlots").count - 1, 1,
                       "하단 바 밖에서 technicalBarSlots를 읽는다 — 격자가 구성에 따라 바뀔 수 있다")
        let hero = try slice(v2, from: "private var v5ReferenceMainContent: some View {", to: "private var v5CompassDepthPage: some View {")
        for fixed in ["v5ReferenceMetric( label: \"NDL\"", "v5ReferenceMetric( label: \"TTS\"", "v5ReferenceStopAt", "v5ReferenceAscRate",
                      "v5ReferenceBottomBar .frame(width: 160, height: 18) .position(x: 120, y: 227)"] {
            XCTAssertTrue(hero.contains(fixed), "히어로에서 \(fixed)가 사라졌거나 자리가 바뀌었다")
        }
    }

    /// 바는 폭 맞춤을 거치고, 값은 fixedSize(잘리지 않는다)·한 줄이며, 칸별 minimumScaleFactor는 없다.
    func testTheBarRendersThroughTheMeasuredLayout() throws {
        let v2 = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let bar = try slice(v2, from: "var v5ReferenceBottomBar: some View {", to: "var v5BarItems: [TechnicalBarLayout.Item?] {")
        XCTAssertTrue(bar.contains("let fit = TechnicalBarLayout.fit(v5BarItems, measure: .uiKit) let items = TechnicalBarLayout.renderedItems(v5BarItems, fit: fit) let scale = fit.scale return HStack(spacing: fit.barSpacing) {"),
                      "바가 세 단계 폭 맞춤(fit)으로 그리지 않는다")
        XCTAssertTrue(bar.contains(".padding(.leading, fit.leadingInset)"), "왼쪽 여백이 폭 맞춤 단계를 따르지 않는다")
        XCTAssertTrue(bar.contains(".padding(.trailing, TechnicalBarLayout.trailingInset)"), "마지막 칸의 코너 여백이 사라졌다")
        XCTAssertTrue(bar.contains(".padding(.trailing, items[2] == nil ? TechnicalBarLayout.trailingInset : 0)"))
        let slot = try slice(v2, from: "private func v5BarSlot(_ item: TechnicalBarLayout.Item, scale: CGFloat) -> some View {",
                             to: "private func v5BarColor(_ tone: TechnicalBarTone) -> Color {")
        XCTAssertTrue(slot.contains("Text(item.value) .font(v5BarValueFont(style, scale: scale)) .foregroundColor(v5BarValueColor(item.slot)) .lineLimit(1) .fixedSize()"),
                      "값이 한 줄 fixedSize가 아니다 — 폭이 모자라면 숫자가 잘린다")
        XCTAssertTrue(slot.contains(".font(.system(size: TechnicalBarLayout.markerSize, weight: .bold))"))
        XCTAssertTrue(slot.contains(".font(.system(size: TechnicalBarLayout.markerSize, weight: .heavy))"))
        // 2.2 (오너 결정 §4): 단위 — 값과 한 덩어리(기준선 정렬, 간격 1), 작은 회색 9pt, 배율 없음, 잘리지 않음.
        XCTAssertTrue(slot.contains("HStack(alignment: .firstTextBaseline, spacing: TechnicalBarLayout.unitSpacing) { Text(item.value)"))
        XCTAssertTrue(slot.contains("if let unit = item.unit { Text(unit) .font(.system(size: TechnicalBarLayout.unitSize, weight: .semibold)) .foregroundColor(DiveColors.v5LabelGray) .lineLimit(1) .fixedSize() }"),
                      "MAX/AVG 단위를 그리지 않는다(또는 줄어들거나 잘릴 수 있다)")
        XCTAssertFalse(bar.contains("minimumScaleFactor") || slot.contains("minimumScaleFactor"),
                       "칸별 축소가 돌아왔다 — 어느 칸이 줄지(또는 잘릴지) SwiftUI가 정하게 된다")
        // 2.2 (오너 결정 §2 — 의도한 변경): 바에는 상태 색을 받는 칸이 없다(GTR 예비압 이하 빨강이 GTR과 함께 빠졌다).
        //   종전 계약은 'GTR 상태 술어 뒤의 빨강 한 곳'이었다 — 이제 의미색은 0곳이다.
        let color = try slice(v2, from: "private func v5BarValueColor(_ slot: TechnicalBarSlot) -> Color {", to: "private func v5BarValueFont(")
        XCTAssertEqual(color.components(separatedBy: "DiveColors.v5Accent").count - 1, 0, "고정 의미색이 칠해졌다")
        // HDG 칸은 자기 관찰자가 그리고, 값 칸 폭은 폭 맞춤이 잰 표본 폭이다.
        let dispatch = try slice(v2, from: "private func v5BarSlot(_ item: TechnicalBarLayout.Item, scale: CGFloat) -> some View {",
                                 to: "private func v5BarStandardSlot(")
        XCTAssertTrue(dispatch.contains("if item.slot == .heading { V5BarHeadingCell(compassManager: compassManager,"))
        XCTAssertTrue(dispatch.contains("valueWidth: TechnicalBarLayout.valueWidth(item, scale: scale, measure: .uiKit))"),
                      "HDG 값 칸 폭이 폭 맞춤이 잰 폭과 다르다 — 이웃 칸이 흔들리거나 바가 넘친다")
        let cell = compact(try source("watch Watch App/Components/V5/V5BarHeadingCell.swift"))
        XCTAssertTrue(cell.contains(".lineLimit(1) .fixedSize() .frame(width: valueWidth, alignment: .leading)"))
        XCTAssertFalse(cell.contains("minimumScaleFactor"))
    }

    // MARK: - 7. 폭 모델 ↔ 실제 배치 (독립 교차 확인)

    /// ceil 없는 같은 UIFont 측정 — 모델의 **구조**(간격 수·여백·Spacer)를 실제 배치와 비교할 때 반올림 잡음을 뺀다.
    private let exactMeasure = TechnicalBarLayout.Measure(
        text: { string, size, weight, monospacedDigits in
            let w: UIFont.Weight
            switch weight {
            case .regular:  w = .regular
            case .semibold: w = .semibold
            case .bold:     w = .bold
            case .heavy:    w = .heavy
            }
            let font = monospacedDigits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: w)
                                        : UIFont.systemFont(ofSize: size, weight: w)
            return (string as NSString).size(withAttributes: [.font: font]).width
        },
        symbol: { name, size in
            let config = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
            return UIImage(systemName: name, withConfiguration: config)?.size.width ?? 0
        }
    )

    /// 폭 테스트(testEveryCombinationFitsTheBarAtOrAboveTheFloor)는 `requiredWidth`가 실제 HStack 배치와 같다고 가정한다 —
    ///   간격 계산이나 코너 여백이 모델과 뷰에서 **함께** 틀리면 그 테스트는 통과한다. 여기서는 워치의 실제 바 뷰
    ///   (`v5ReferenceBottomBar`)를 ImageRenderer로 이상 폭(fixedSize, Spacer 최소 0)에 그려 모델과 잰다.
    ///   (1) 구조: ceil 없는 측정 모델과 ±1.5pt. (2) 안전 방향: 화면이 쓰는 `.uiKit`(ceil) 모델은 실제 폭보다 작지 않다 —
    ///   작으면 배율이 모자라 fixedSize 값이 바 밖으로 나간다.
    func testTheWidthModelMatchesTheRenderedBar() async throws {
        try await MainActor.run {
            let compass = CompassManager()
            let long = GasEstimator.Estimate(remainingBar: 190, consumedBar: 10, gasTimeRemainingMin: 140, belowReserve: false)
            let cases: [(String, ScubaMainScreenV2)] = [
                ("기본", screen(config: .default, compass: compass)),
                ("최악(1시간+·99.9·99.9)", screen(config: config([.diveTime, .maxDepth, .avgDepth]), diveTime: "9:59:59",
                                              maxDepth: 99.9, avgDepth: 99.9, compass: compass)),
                // lane watchui 리뷰: 사이에 경과시간이 있는 MAX·AVG — 3b(경과시간 글리프 생략, 수심 값마다 자기 단위).
                ("MAX · 1시간+ · AVG", screen(config: config([.maxDepth, .diveTime, .avgDepth]), diveTime: "1:05:23",
                                             maxDepth: 99.9, avgDepth: 99.9, compass: compass)),
                ("가운데만", screen(config: config([.none, .diveTime, .none]), compass: compass)),
                ("마지막 칸 비움", screen(config: config([.heartRate, .diveTime, .none]), compass: compass)),
                ("HDG · 1시간+ · MAX", screen(config: config([.heading, .diveTime, .maxDepth]), diveTime: "1:05:23",
                                             maxDepth: 99.9, compass: compass)),
            ]
            var sawShrink = false
            var sawShared = false
            var sawUnmarkedTime = false
            for (name, s) in cases {
                let fit = TechnicalBarLayout.fit(s.v5BarItems, measure: measure)
                let items = TechnicalBarLayout.renderedItems(s.v5BarItems, fit: fit)
                let scale = fit.scale
                if scale < 1 { sawShrink = true }
                if fit.sharedUnit { sawShared = true }
                if fit.timeMarkerHidden { sawUnmarkedTime = true }
                let renderer = ImageRenderer(content: s.v5ReferenceBottomBar.fixedSize())
                renderer.scale = 4
                let image = try XCTUnwrap(renderer.cgImage, "\(name): 바를 그리지 못했다")
                let rendered = CGFloat(image.width) / renderer.scale
                // 왼쪽 여백은 이제 바 안에 있다(폭 맞춤 단계가 정한다) — 모델 폭 + 그 여백이 실제 폭이다.
                // HDG 칸은 값 칸을 화면이 쓰는 폭 모델(.uiKit, ceil)로 고정한다(방위가 바뀌어도 이웃이 흔들리지 않게) —
                //   구조 모델에서도 그 칸만은 그 폭이다.
                let headingReserve = items.compactMap { $0 }.filter { $0.slot == .heading }.reduce(CGFloat(0)) { acc, item in
                    acc + TechnicalBarLayout.valueWidth(item, scale: scale, measure: measure)
                        - TechnicalBarLayout.valueWidth(item, scale: scale, measure: exactMeasure)
                }
                let structural = fit.leadingInset + headingReserve
                    + TechnicalBarLayout.requiredWidth(items, scale: scale, barSpacing: fit.barSpacing, measure: exactMeasure)
                let conservative = fit.leadingInset
                    + TechnicalBarLayout.requiredWidth(items, scale: scale, barSpacing: fit.barSpacing, measure: measure)
                XCTAssertEqual(rendered, structural, accuracy: 1.5,
                               "\(name): 실제 바 \(rendered)pt ≠ 모델 \(structural)pt — 간격·여백·Spacer·단위 계산이 뷰와 다르다")
                XCTAssertGreaterThanOrEqual(conservative + 0.5, rendered,
                                            "\(name): 화면이 쓰는 폭 모델(\(conservative)pt)이 실제(\(rendered)pt)보다 작다 — 값이 바 밖으로 나간다")
                XCTAssertLessThanOrEqual(rendered, TechnicalBarLayout.frameWidth + 0.5, "\(name): 실제 바가 프레임 160pt를 넘는다")
                print("LANE-D bar \(name): rendered \(rendered) structural \(structural) conservative \(conservative) fit \(fit)")
            }
            XCTAssertTrue(sawShrink, "축소 경로를 한 번도 거치지 않았다 — 최악 사례가 최악이 아니다")
            // 단위 공유는 미터 설정에서만 필요하다(피트 값은 정수라 좁힘 단계로 든다) — 테스트 호스트가 피트면 건너뛴다.
            if WatchSettingsManager.shared.settings.depthUnit == .meters {
                XCTAssertTrue(sawShared, "단위 공유 단계를 한 번도 그리지 않았다 — 최악 사례(1시간+ · MAX · AVG, 미터)가 최악이 아니다")
                XCTAssertTrue(sawUnmarkedTime, "3b(경과시간 글리프 생략) 단계를 한 번도 그리지 않았다 — 실제 바 폭과 모델을 비교하지 못했다")
            }
        }
    }

    // MARK: - GTR은 바에 없다 · 포화 표기는 '>99' 하나

    /// 2.2 (오너 결정 2026-09-27 §2·§4): GTR은 바의 선택지가 아니고, GTR 포화 표기는 GasDisplay의 '>99' 하나다 — '~99+'는
    ///   워치·아이폰 어느 소스(주석 제외)에도 없다. 가스 페이지는 GasDisplay를 그대로 쓴다(GasPageEstimateTests).
    func testGTRIsNotABarOptionAndSaturatesOnlyAsGreaterThan99() throws {
        XCTAssertNil(TechnicalBarSlot(rawValue: "gtr"), "GTR이 바 선택지로 돌아왔다")
        XCTAssertEqual(GasDisplay.valueText(100), ">99")
        XCTAssertEqual(GasDisplay.valueText(600), ">99")
        let fm = FileManager.default
        var scanned = 0
        for dir in ["watch Watch App", "DiveComputer"] {
            let root = repoRoot().appendingPathComponent(dir)
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == "swift" {
                let text = compact(try String(contentsOf: url, encoding: .utf8))
                XCTAssertFalse(text.contains("~99+") || text.contains("~\\(GasDisplay.clampMinutes - 1)+"),
                               "\(url.lastPathComponent): '~99+' 표기가 남아 있다 — 오너 결정 §4는 '>99'로 통일했다")
                scanned += 1
            }
        }
        XCTAssertGreaterThan(scanned, 100, "소스를 거의 읽지 못했다")
        let v2 = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertFalse(v2.contains("v5BarGtr"), "바의 GTR 계산이 남아 있다")
    }

    private func renderPlural(_ key: String, _ loc: String, _ n: Int) throws -> String {
        let host = Bundle(for: DiveViewModel.self)
        let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), "\(loc).lproj 없음")
        let bundle = try XCTUnwrap(Bundle(path: path))
        let format = bundle.localizedString(forKey: key, value: "«missing»", table: nil)
        XCTAssertNotEqual(format, "«missing»", "\(loc): \(key) 없음")
        return String(format: format, locale: Locale(identifier: loc), n)
    }

    /// GTR 낭독은 복수형이 있는 .stringsdict 키로 — 종전 재사용 키(a11y.vnext.gas_format)는 'Gas 1 minutes'였다.
    ///   2.2 (오너 결정 §2): GTR이 바에서 빠지며 이 키는 가스 페이지 판독부의 VoiceOver가 쓴다.
    func testTheGTRVoiceOverCountIsPluralized() throws {
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "en", 1).contains("about 1 minute,"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "en", 5).contains("about 5 minutes,"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "ru", 1).contains("1 минута"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "ru", 3).contains("3 минуты"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "ru", 5).contains("5 минут,"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "pl", 1).contains("1 minuta"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "pl", 3).contains("3 minuty"))
        XCTAssertTrue(try renderPlural("a11y.bar.gtr_minutes", "pl", 5).contains("5 minut "))
        for loc in locales {
            for n in [0, 1, 2, 5, 21, 140] {
                let text = try renderPlural("a11y.bar.gtr_minutes", loc, n)
                XCTAssertTrue(text.contains("\(n)"), "\(loc) \(n): \(text)")
                XCTAssertFalse(text.contains("%") || text.contains("#@"), "\(loc): 풀리지 않은 지정자 — \(text)")
            }
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            XCTAssertFalse(strings.contains("\"a11y.bar.gtr_minutes\" = "), "\(loc): .strings에도 있다 — 한 곳에만 둔다")
        }
        let gasPage = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        XCTAssertTrue(gasPage.contains("String(format: \"a11y.bar.gtr_minutes\".localized, locale: .current, estimate.gasTimeRemainingMin)"),
                      "locale이 없으면 %#@…@ 복수 규칙이 풀리지 않는다")
        let v2 = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let bar = try slice(v2, from: "func v5BarA11yLabel(_ slot: TechnicalBarSlot) -> String {", to: "func v5BarA11yValue(")
        XCTAssertFalse(bar.contains("a11y.vnext.gas_format"), "하단 바가 복수형 없는 옛 키를 다시 쓴다")
    }
}
