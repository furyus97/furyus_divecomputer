//
//  ClassicTopBannerClockZoneTests.swift
//  watch Watch AppTests
//
//  2.2 (2026-09-28, fix/classic-truncation) — 클래식(미니멀, Datum 플래그 OFF) 상단 배너 세 개(알람 · 안전정지 미완료 · 배터리)가
//  **시스템 시계 밑에 글자를 그리지 않는다.**
//
//  결함(최종 통합 비평, 실오버레이 캡처로 재현): 배너가 화면 폭 전체의 띠(y 22부터)라 시계(울트라 3 캡처 글리프 x 162..192.5,
//  y 22.5..33.5 · 문서 205×251 캔버스 x 150..193, y 8..28) 밑으로 들어갔다. 터키어 정지 일시중지 지시 '5M DERİNLİĞİNE DÖNÜN 2:37'의
//  카운트다운 '2:37'이 시계 '8:40'에 덮였고 — 정지 카드가 숨는 그 순간 이것이 유일한 지시다 — 영어 'SAFETY STOP INCOMPLETE'의
//  'ETE'도 시계 밑이었다. 배터리 치명 문구는 한 줄 고정이라 de·it·pl·pt-BR·ru에서 9pt로도 넘쳐 말줄임됐다.
//
//  고친 배치(ClassicTopBannerLayout): 첫 줄은 헤더와 같은 시계 예약(x ≤ W − 63), 둘째 줄부터는 시계 아래(y ≥ 34) 전체 폭.
//  여기서 잰다: (1) 기하 — 첫 줄 상자가 시계 왼쪽에서 끝나고 둘째 줄이 시계 아래에서 시작하며, 가장 긴 배너도 수심 숫자 위에서
//  끝난다, (2) 14개 언어 × m/ft × 캔버스 폭 205·211 × 확인 표시 유무에서 모든 배너 문구가 말줄임·글자 단위 절단 없이 들어간다
//  (워치 런타임 UIFont 실측 — em 근사 금지), (3) 배선 — 세 배너가 Datum OFF 클래식에서만 이 배치를 쓰고 스택이 캔버스 좌표에 놓인다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class ClassicTopBannerClockZoneTests: XCTestCase {

    private typealias L = ClassicTopBannerLayout

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 캔버스 폭 — 문서의 울트라 49mm(205pt)와 이 레인의 울트라 3 시뮬레이터(211pt). legacyBody와 오버레이는 스케일되지 않는다.
    private let screenWidths: [CGFloat] = [205, 211]
    /// 시계 왼쪽 끝(글리프) — 205: 문서의 시계 영역 x 150. 211: 울트라 3 캡처 실측 x 162.
    private let clockLeft: [CGFloat: CGFloat] = [205: 150, 211: 162]
    /// 시계 아래끝 — 문서 y 28과 울트라 3 캡처 실측 y 33.5 중 큰 값을 올림.
    private let clockBottom: CGFloat = 34
    /// 수심 숫자 글리프 위끝 — 울트라 3 실오버레이 캡처 실측(y 65, '5.0'·'0'). 배너는 그보다 위에서 끝나야 한다.
    private let depthNumeralTop: CGFloat = 65

    // MARK: - 헬퍼 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 뺀 한 줄 소스 — 주석에 인용한 코드가 계약을 통과시키지 않게.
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

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func symbolWidth(_ name: String, _ size: CGFloat) throws -> CGFloat {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size.width
    }

    private func measure(_ s: String, scale: CGFloat = 1) -> CGFloat {
        let f = L.measuringFont.withSize(L.fontSize * scale)
        return (s as NSString).size(withAttributes: [.font: f]).width
    }

    /// 둘째 줄 이후의 줄 수 — 배너와 같은 끊기 규칙(공백 뒤 · 한중일 문자 사이)으로 탐욕 배치. SwiftUI는 하이픈 뒤에서도 끊을 수
    ///   있어 실제 줄 수는 이보다 같거나 적다. 한 낱말이 폭보다 넓으면(줄여야 들어가면) nil.
    private func restLineCount(_ text: String, width: CGFloat, scale: CGFloat = 1) -> Int? {
        var remaining = text
        var n = 0
        while !remaining.isEmpty {
            let l = L.split(remaining, headWidth: width, measure: { self.measure($0, scale: scale) })
            if l.headScaled || l.characterBreak { return nil }
            n += 1
            remaining = l.rest
            if n > 20 { return nil }
        }
        return n
    }

    private enum Banner { case alarm, incomplete, battery }

    /// 클래식 배너에 실제로 뜨는 문구(로케일 × 단위). 알람 배너는 `isDiving && level >= .warning`일 때만 그려진다 —
    ///   AlarmEngine 규칙 중 warning·critical인 것과 정지 일시중지(warning). 카운트다운은 정지 최대 3:00이라 3:00·2:59·0:08로 잰다.
    private func messages(_ locale: String, unit: DepthUnit) throws -> [(Banner, String)] {
        var out: [(Banner, String)] = []
        let alarmKeys = ["alarm.ascent_warning", "alarm.ascent_critical", "alarm.ndl_critical_msg", "alarm.ndl_zero",
                         "alarm.deco_required", "alarm.ceiling_violation", "alarm.ppo2_high", "alarm.ppo2_danger",
                         "alarm.cns_critical", "alarm.sensor_lost"]
        for k in alarmKeys { out.append((.alarm, try value(k, locale))) }
        for k in ["alarm.depth_sensor_limit_near", "alarm.depth_sensor_limit"] {
            out.append((.alarm, AlarmDepthText.resolve(try value(k, locale), type: .depthLimit, unit: unit)))
        }
        let token = AlarmDepthText.token(meters: DiveThresholds.safetyStopNominalDepth, unit: unit)
        for (m, s) in [(3, 0), (2, 59), (0, 8)] {
            out.append((.alarm, String(format: try value("alarm.safety_stop_return_fmt", locale), token, m, s)))
        }
        out.append((.incomplete, try value("alarm.safety_stop_incomplete", locale)))
        for k in ["battery.critical_warning", "battery.low_warning", "battery.caution_warning"] {
            out.append((.battery, String(format: try value(k, locale), 100)))
        }
        return out
    }

    private func iconWidth(_ b: Banner) -> CGFloat {
        b == .battery ? L.batteryIconWidth : L.alarmIconWidth
    }

    // MARK: - 1. 기하

    func testTheFirstLineEndsLeftOfTheClockOnBothCanvases() throws {
        for w in screenWidths {
            let headRight = L.outerInset + L.headBoxWidth(screenWidth: w)
            let clock = try XCTUnwrap(clockLeft[w])
            XCTAssertLessThanOrEqual(headRight, clock - 8, "W \(w): 첫 줄 상자가 x \(headRight)까지 — 시계(x \(clock)~)에 붙거나 밑으로 들어간다")
            XCTAssertLessThan(headRight, 149, "W \(w): 첫 줄 상자가 x 148을 넘는다")
            // 몸통은 전체 폭이지만 시계 아래에서만 그려진다(아래 둘째 줄 검사).
            XCTAssertEqual(L.outerInset + L.fullBoxWidth(screenWidth: w), w - L.outerInset)
        }
        XCTAssertGreaterThanOrEqual(L.fontSize * L.minimumScale, 8, "축소 바닥이 8pt 아래다")
    }

    /// 시계 예약은 헤더와 같은 값이다 — 헤더가 시계 칸을 바꾸면 배너도 따라 바꿔야 한다.
    func testTheClockReserveIsTheHeadersReserve() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let header = try slice(s, from: "private var headerSection: some View {", to: "var classicHeaderShowsStatusBadge: Bool {")
        XCTAssertTrue(header.contains("Spacer(minLength: 55) } .padding(.horizontal, 8)"), "헤더의 시계 예약이 바뀌었다 — 배너의 clockReserve를 다시 재라")
        XCTAssertEqual(L.clockReserve, 55 + 8)
    }

    func testTheSecondLineStartsBelowTheClock() {
        let secondLineTop = L.stackTop + L.paddingV + L.lineHeight
        XCTAssertGreaterThanOrEqual(secondLineTop, clockBottom,
                                    "둘째 줄이 y \(secondLineTop)에서 시작한다 — 시계(아래끝 y \(clockBottom)) 높이라 전체 폭을 쓰면 시계 밑이다")
        // 첫 줄은 헤더 행(y 16..32)에 있다 — 한 줄 배너는 DEPTH 라벨·원인 칩 행(y ≈ 42~50)을 덮지 않는다(종전과 같다).
        XCTAssertLessThanOrEqual(L.stackTop + L.boxHeight(restLines: 0, lineHeight: L.lineHeight), 42)
    }

    func testTheTallestBannerEndsAboveTheDepthNumeral() {
        let bottom = L.stackTop + L.boxHeight(restLines: L.restLineLimit, lineHeight: L.lineHeight)
        XCTAssertLessThanOrEqual(bottom, depthNumeralTop - 2, "세 줄 배너의 아래끝 y \(bottom) — 수심 숫자(y \(depthNumeralTop))를 덮는다")
    }

    func testTheIconSlotsHoldTheirSymbols() throws {
        for name in ["exclamationmark.triangle.fill", "exclamationmark.circle.fill"] {
            XCTAssertLessThanOrEqual(try symbolWidth(name, L.iconSize), L.alarmIconWidth, "\(name)가 아이콘 칸보다 넓다")
        }
        for name in ["exclamationmark.triangle.fill", "battery.25", "battery.50"] {
            XCTAssertLessThanOrEqual(try symbolWidth(name, L.iconSize), L.batteryIconWidth, "\(name)가 배터리 아이콘 칸보다 넓다")
        }
        XCTAssertLessThanOrEqual(try symbolWidth("checkmark", 8), L.checkWidth)
    }

    // MARK: - 2. 폭 — 14개 언어 × m/ft × 캔버스 폭 × 확인 표시

    func testEveryClassicBannerMessageFitsWithoutTruncation() throws {
        var scaledHeads: Set<String> = []
        var shrunkRests: [String] = []
        var worstRest = 0
        for loc in locales {
            for unit in [DepthUnit.meters, .feet] {
                for (banner, text) in try messages(loc, unit: unit) {
                    for w in screenWidths {
                        for ack in (banner == .alarm ? [false, true] : [false]) {
                            let headWidth = L.headTextWidth(screenWidth: w, iconWidth: iconWidth(banner), acknowledged: ack)
                            let lines = L.lines(for: text, iconWidth: iconWidth(banner), acknowledged: ack, screenWidth: w)
                            let tag = "\(loc) \(unit) W\(Int(w))\(ack ? " ack" : "") '\(text)'"
                            XCTAssertFalse(lines.characterBreak, "\(tag): 낱말 경계로 첫 줄을 만들지 못해 글자 단위로 잘랐다")
                            // 글자를 버리지 않는다.
                            XCTAssertEqual((lines.head + lines.rest).filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace }, tag)
                            if lines.headScaled {
                                XCTAssertLessThanOrEqual(measure(lines.head) * L.minimumScale, headWidth, "\(tag): 첫 낱말이 8pt에서도 넘친다")
                                scaledHeads.insert("\(loc) W\(Int(w))\(ack ? " ack" : "") \(lines.head)")
                            } else {
                                XCTAssertLessThanOrEqual(measure(lines.head), headWidth, "\(tag): 첫 줄 '\(lines.head)'이 폭을 넘는다 — 말줄임된다")
                            }
                            guard !lines.rest.isEmpty else { continue }
                            let restWidth = L.restTextWidth(screenWidth: w, iconWidth: iconWidth(banner))
                            if let n = restLineCount(lines.rest, width: restWidth), n <= L.restLineLimit {
                                worstRest = max(worstRest, n)
                            } else {
                                // 10pt로 넘치면 축소 바닥(8pt)에서라도 들어가야 한다 — 그리고 그런 문구는 없어야 한다(아래).
                                let floorLines = restLineCount(lines.rest, width: restWidth, scale: L.minimumScale)
                                XCTAssertNotNil(floorLines, "\(tag): 나머지의 한 낱말이 8pt에서도 폭보다 넓다")
                                XCTAssertLessThanOrEqual(floorLines ?? 99, L.restLineLimit, "\(tag): 8pt에서도 \(floorLines ?? 99)줄 — 잘린다")
                                shrunkRests.append(tag)
                            }
                        }
                    }
                }
            }
        }
        // 축소는 마지막 수단이다 — 실제 문구는 10pt 그대로 첫 줄 + 두 줄 안에 든다.
        XCTAssertEqual(shrunkRests, [], "10pt에서 둘째 줄 이후가 \(L.restLineLimit)줄을 넘어 축소되는 배너: \(shrunkRests)")
        // 첫 낱말이 첫 줄보다 넓어 줄어드는 경우는 205pt 캔버스의 폴란드어 'NIEBEZPIECZEŃSTWO:'(급상승 치명) 하나뿐이다 — 늘면 여기서 멈춘다.
        XCTAssertEqual(scaledHeads, ["pl W205 NIEBEZPIECZEŃSTWO:", "pl W205 ack NIEBEZPIECZEŃSTWO:", "pl W211 ack NIEBEZPIECZEŃSTWO:"],
                       "첫 낱말이 줄어드는 배너가 달라졌다: \(scaledHeads.sorted())")
        XCTAssertLessThanOrEqual(worstRest, L.restLineLimit)
        print("ClassicTopBannerClockZoneTests worst rest lines \(worstRest), scaled heads \(scaledHeads.sorted())")
    }

    /// 정지 일시중지 지시는 이 배너가 유일한 안내다(클래식은 정지 카드를 숨긴다) — 카운트다운까지 전부 보인다. 한 줄이면 시계 왼쪽,
    ///   두 줄이면 카운트다운이 시계 아래 줄에 있다. 캡처의 결함(터키어 '… DÖNÜN 2:37'의 카운트다운이 시계 밑)을 문자열로 고정한다.
    func testTheSafetyStopPauseInstructionKeepsItsCountdownOutOfTheClock() throws {
        for loc in locales {
            for unit in [DepthUnit.meters, .feet] {
                let token = AlarmDepthText.token(meters: DiveThresholds.safetyStopNominalDepth, unit: unit)
                let text = String(format: try value("alarm.safety_stop_return_fmt", loc), token, 2, 37)
                for w in screenWidths {
                    let lines = L.lines(for: text, iconWidth: L.alarmIconWidth, acknowledged: false, screenWidth: w)
                    XCTAssertTrue((lines.head + " " + lines.rest).contains("2:37"), "\(loc) \(unit) W\(Int(w)): 카운트다운이 사라졌다")
                    XCTAssertFalse(lines.headScaled || lines.characterBreak, "\(loc) \(unit) W\(Int(w)) '\(text)'")
                }
            }
        }
        let tr = String(format: try value("alarm.safety_stop_return_fmt", "tr"), "5M", 2, 37)
        let trLines = L.lines(for: tr, iconWidth: L.alarmIconWidth, acknowledged: false, screenWidth: 211)
        XCTAssertEqual(trLines.head, "5M DERİNLİĞİNE", "캡처로 확인한 터키어 배치가 달라졌다")
        XCTAssertEqual(trLines.rest, "DÖNÜN 2:37")
    }

    // MARK: - 3. 줄 나누기 규칙

    func testSplitTakesTheLongestFittingPrefixAndLosesNothing() {
        let w = L.headTextWidth(screenWidth: 205, iconWidth: L.alarmIconWidth, acknowledged: false) - 1
        let en = L.split("SAFETY STOP INCOMPLETE", headWidth: w, measure: { self.measure($0) })
        XCTAssertEqual(en, L.Lines(head: "SAFETY STOP", rest: "INCOMPLETE", headScaled: false, characterBreak: false))
        let short = L.split("RETURN TO 5M 2:37", headWidth: w, measure: { self.measure($0) })
        XCTAssertEqual(short, L.Lines(head: "RETURN TO 5M 2:37", rest: "", headScaled: false, characterBreak: false),
                       "영어 정지 일시중지 지시는 한 줄(시계 왼쪽)이다")
        let critical = L.split("GAUGE LIMIT 131FT — REDUCE DEPTH · USE BACKUP", headWidth: w, measure: { self.measure($0) })
        XCTAssertEqual(critical.head, "GAUGE LIMIT 131FT —")
        XCTAssertEqual(critical.rest, "REDUCE DEPTH · USE BACKUP", "둘째 줄 안내가 사라졌거나 바뀌었다")
    }

    /// 공백 없는 한중일 문장은 글자 사이에서 끊되, 행두 금지 문자로 줄을 시작하지 않는다.
    func testSplitBreaksSpacelessCJKBetweenCharactersButNotBeforeClosingMarks() {
        let text = "減圧停止を守ってください。浮上速度に注意してください"
        let w: CGFloat = 70
        let l = L.split(text, headWidth: w, measure: { self.measure($0) })
        XCTAssertFalse(l.characterBreak, "한중일 끊기가 글자 단위 비상 경로로 떨어졌다")
        XCTAssertFalse(l.headScaled)
        XCTAssertLessThanOrEqual(measure(l.head), w)
        XCTAssertEqual(l.head + l.rest, text)
        XCTAssertFalse(l.head.isEmpty || l.rest.isEmpty)
        for c in L.noBreakBefore { XCTAssertFalse(l.rest.hasPrefix(String(c)), "'\(c)'로 줄을 시작한다") }
        // '。' 바로 앞에서 끊기지 않는다 — 폭을 '…ください'까지로 잡아도 '。'는 앞 줄에 붙거나 둘 다 다음 줄로 간다.
        let upToPeriod = String(text.prefix(12))   // 減圧停止を守ってください
        let l2 = L.split(text, headWidth: measure(upToPeriod) + 0.5, measure: { self.measure($0) })
        XCTAssertNotEqual(l2.rest.first, "。")
    }

    /// 첫 낱말이 첫 줄보다 넓으면 버리지 않고 줄여서 둔다(8pt 바닥). 그래도 안 되면 글자 단위로 자른다 — 어느 쪽도 글자를 잃지 않는다.
    func testAnOverwideFirstWordIsScaledNotDropped() {
        let word = "NIEBEZPIECZEŃSTWO:"
        let natural = measure(word)
        let scaled = L.split(word + " GWAŁTOWNE", headWidth: natural * 0.9, measure: { self.measure($0) })
        XCTAssertEqual(scaled, L.Lines(head: word, rest: "GWAŁTOWNE", headScaled: true, characterBreak: false))
        let cut = L.split(word, headWidth: natural * 0.5, measure: { self.measure($0) })
        XCTAssertTrue(cut.characterBreak)
        XCTAssertEqual(cut.head + cut.rest, word)
    }

    // MARK: - 4. 적용 범위와 배선

    func testOnlyTheFlagOffClassicUsesTheClockNotch() {
        XCTAssertTrue(L.appliesClockNotch(useLegacyLayout: true, datum: false))
        // 2.2 추가 결정 5: Datum 클래식은 이 배치(채운 파인 상자)가 아니라 DatumTopBanner다(DatumTopBannerTests) — 기대값은 그대로.
        XCTAssertFalse(L.appliesClockNotch(useLegacyLayout: true, datum: true), "Datum 클래식이 채운 파인 상자(ClassicTopBanner)를 쓴다")
        XCTAssertFalse(L.appliesClockNotch(useLegacyLayout: false, datum: false), "V5는 이 배너를 그리지 않는다(칩으로 간다)")
        XCTAssertFalse(L.appliesClockNotch(useLegacyLayout: false, datum: true))
    }

    func testTheThreeClassicBannersUseTheClockNotchLayoutAndTheStackIsOnTheCanvas() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        // 2.2 (오너 결정 2026-09-28 추가 결정 5) — 의도적으로 바꾼 기대값: datum 입력이 UIRenewal.phase8Datum 직접 읽기에서
        //   DatumClassicGate.isOn(클래식 판정 한 곳)으로. 판정 값은 같다(DatumClassicGateTests가 도우미 본문을 고정한다).
        XCTAssertTrue(s.contains("private var classicClockNotchBanners: Bool { ClassicTopBannerLayout.appliesClockNotch(useLegacyLayout: settingsManager.activeDisplayConfig.useLegacyDiveLayout, datum: DatumClassicGate.isOn) }"))
        // 스택: 클래식(Datum OFF)은 캔버스 좌표(위 안전 영역 무시 + stackTop), V5는 종전 값(4, 무시 없음).
        //   2.2 추가 결정 5로 의도적으로 바꾼 기대값: Datum 클래식도 캔버스 세로 좌표다(DatumTopBannerLayout.headTop, 위 무시 —
        //   DatumTopBannerTests가 그 문장을 고정한다). Datum OFF 클래식의 값(stackTop 20 · .top · 좌우 여백 4)은 그대로다.
        //   2.2 리뷰(2026-09-28)로 의도적으로 바꾼 기대값: 좌우 안전 영역 무시는 스택이 아니라 Datum 배너 몸에서 하고(토스트는 종전 폭),
        //   그래서 Datum 클래식의 스택 좌우 여백은 0이다(classicTopBannerStackHorizontalPadding — Datum OFF·V5는 종전 4).
        XCTAssertTrue(s.contains("private var classicTopBannerStackTop: CGFloat { classicClockNotchBanners ? ClassicTopBannerLayout.stackTop : (datumClassicBanners ? DatumTopBannerLayout.headTop : 4) }"))
        XCTAssertTrue(s.contains("private var classicTopBannerIgnoredEdges: Edge.Set { (classicClockNotchBanners || datumClassicBanners) ? .top : [] }"))
        XCTAssertTrue(s.contains("private var classicTopBannerStackHorizontalPadding: CGFloat { datumClassicBanners ? 0 : ClassicTopBannerLayout.stackHorizontalPadding }"))
        XCTAssertTrue(s.contains(".padding(.top, classicTopBannerStackTop) .padding(.horizontal, classicTopBannerStackHorizontalPadding) .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) .ignoresSafeArea(edges: classicTopBannerIgnoredEdges) }"),
                      "상단 배너 스택이 캔버스 좌표에 놓이지 않는다 — 둘째 줄의 높이가 안전 영역에 따라 흔들린다")
        XCTAssertEqual(ClassicTopBannerLayout.stackHorizontalPadding, 4, "스택의 좌우 여백(토스트와 공유)이 바뀌었다")
        // 세 배너.
        let alarm = try slice(s, from: "private var alarmBannerTappable: some View {", to: "private var classicClockNotchBanners: Bool {")
        XCTAssertTrue(alarm.contains("if classicClockNotchBanners { ClassicTopBanner(text: alarmBanner.message, icon: level == .critical ? \"exclamationmark.triangle.fill\" : \"exclamationmark.circle.fill\", iconWidth: ClassicTopBannerLayout.alarmIconWidth, foreground: .black, background: bgColor.opacity(ClassicAlarmBannerFlash.backgroundFactor( isFlashing: alarmBanner.isFlashing, time: timeline.date.timeIntervalSinceReferenceDate)), acknowledged: isAcknowledged) } else {"),
                      "알람 배너가 시계를 비켜 가는 배치를 쓰지 않는다(또는 점멸·확인 표시를 잃었다)")
        // 2.2 추가 결정 5로 의도적으로 바꾼 기대값: else(= Datum 클래식)는 종전 띠(safetyStopIncompleteStrip, 지웠다) 대신 DatumTopBanner다.
        let incomplete = try slice(s, from: "private var safetyStopIncompleteBanner: some View {", to: "private var v5TopAlarm: ActiveAlarm? {")
        XCTAssertTrue(incomplete.contains("if classicClockNotchBanners { ClassicTopBanner(text: \"alarm.safety_stop_incomplete\".localized, icon: \"exclamationmark.triangle.fill\", iconWidth: ClassicTopBannerLayout.alarmIconWidth, foreground: .white, background: Color.orange.opacity(0.92)) } else { DatumTopBanner("))
        let battery = try slice(s, from: "private var batteryWarningBanner: some View {", to: "private var datumReadyModel: DatumReadyModel {")
        XCTAssertTrue(battery.contains("if classicClockNotchBanners { ClassicTopBanner(text: title, icon: icon, iconWidth: ClassicTopBannerLayout.batteryIconWidth, foreground: .black, background: color.opacity(0.9)) } else {"))
        // 세 배너의 게이트는 종전 그대로다(무엇이 언제 뜨는지는 바꾸지 않는다).
        XCTAssertTrue(s.contains("if alarmEngine.safetyStop.showIncompleteBanner && settingsManager.activeDisplayConfig.useLegacyDiveLayout { safetyStopIncompleteBanner"))
        XCTAssertTrue(s.contains("if isDiving && showBatteryWarning && settingsManager.activeDisplayConfig.useLegacyDiveLayout { batteryWarningBanner"))
        XCTAssertTrue(s.contains("if isDiving && alarmBanner.level >= .warning && !alarmBanner.message.isEmpty && settingsManager.activeDisplayConfig.useLegacyDiveLayout { alarmBannerTappable"))
    }

    /// 배너 뷰가 측정한 그 기하로 그린다 — 폭 검사가 다른 뷰를 재는 일이 없게.
    func testTheBannerViewDrawsTheMeasuredGeometry() throws {
        let v = compact(try source("watch Watch App/ClassicTopBanner.swift"))
        let body = try slice(v, from: "struct ClassicTopBanner: View {", to: ".accessibilityLabel(Text(text))")
        XCTAssertTrue(body.contains("let lines = L.lines(for: text, iconWidth: iconWidth, acknowledged: acknowledged, screenWidth: screenWidth)"))
        XCTAssertTrue(body.contains("let font = Font.system(size: L.fontSize, weight: .heavy, design: .rounded)"))
        XCTAssertTrue(body.contains("Image(systemName: icon) .font(.system(size: L.iconSize, weight: .bold)) .frame(width: iconWidth)"))
        XCTAssertTrue(body.contains("Text(lines.head) .font(font) .lineLimit(1) .minimumScaleFactor(L.minimumScale) .frame(width: L.headTextWidth(screenWidth: screenWidth, iconWidth: iconWidth, acknowledged: acknowledged), alignment: .leading)"),
                      "첫 줄이 측정한 폭과 다른 폭에 놓인다 — 시계 쪽으로 넘치거나 말줄임된다")
        XCTAssertTrue(body.contains("Text(lines.rest) .font(font) .lineLimit(L.restLineLimit) .minimumScaleFactor(L.minimumScale) .fixedSize(horizontal: false, vertical: true) .frame(width: L.restTextWidth(screenWidth: screenWidth, iconWidth: iconWidth), alignment: .leading) .padding(.leading, iconWidth + L.iconSpacing)"))
        XCTAssertTrue(body.contains(".padding(.horizontal, L.paddingH) .padding(.vertical, L.paddingV) .frame(width: lines.rest.isEmpty ? headBox : L.fullBoxWidth(screenWidth: screenWidth), alignment: .leading)"),
                      "한 줄 배너가 전체 폭으로 그려진다 — 배경이 시계 밑으로 간다")
        XCTAssertTrue(body.contains("ClassicTopBannerShape(headWidth: headBox, headHeight: L.paddingV + L.lineHeight, radius: L.cornerRadius) .fill(background)"))
        XCTAssertTrue(body.contains(".padding(.leading, L.outerInset - L.stackHorizontalPadding)"))
        XCTAssertTrue(v.contains("split(text, headWidth: headTextWidth(screenWidth: screenWidth, iconWidth: iconWidth, acknowledged: acknowledged) - 1, measure: measure)"))
        XCTAssertTrue(v.contains("let base = UIFont.systemFont(ofSize: fontSize, weight: .heavy) guard let d = base.fontDescriptor.withDesign(.rounded)"),
                      "측정 글꼴이 뷰 글꼴(10pt heavy rounded)과 다르다")
    }

    /// 파인 상자: 한 줄이면 첫 줄 상자 하나, 여러 줄이면 첫 줄 띠 + 전체 폭 몸통이고, 시계 칸(첫 줄 띠 오른쪽 위)은 비어 있다.
    func testTheNotchedShapeLeavesTheClockCornerEmpty() {
        let shape = ClassicTopBannerShape(headWidth: 132, headHeight: 15, radius: 6)
        let full = shape.path(in: CGRect(x: 0, y: 0, width: 185, height: 42))
        XCTAssertFalse(full.contains(CGPoint(x: 160, y: 5)), "시계 칸을 칠한다")
        XCTAssertTrue(full.contains(CGPoint(x: 60, y: 5)), "첫 줄 띠가 없다")
        XCTAssertTrue(full.contains(CGPoint(x: 160, y: 30)), "시계 아래 몸통이 없다")
        XCTAssertTrue(full.contains(CGPoint(x: 131, y: 16)), "띠와 몸통 사이가 끊겼다")
        let single = shape.path(in: CGRect(x: 0, y: 0, width: 132, height: 18))
        XCTAssertTrue(single.contains(CGPoint(x: 120, y: 9)))
    }
}
