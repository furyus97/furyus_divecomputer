//
//  Audit21W2watchscubascreenTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 점검) W2 — 스쿠버 다이브 화면(ScubaMainScreenV2·V5 컴포넌트) 결함 고정.
//
//   124/148/183  SURFACE 화면의 수면 휴식이 1시간 뒤에도 분:초('187:04')였다 → 1시간부터 시간·분.
//   126          V5: 구간 밖에서 멈춘 안전정지(6 m 아래 paused / 3 m 위 동결)에 STOP AT이 예정값 회색 '5m / 3:00'을 그렸다
//                → 엔진 잔여 '5m / 2:10'을 주황으로. (원인 칩과 호출부 배선은 W2 소유 밖 — crossFileNeeds.)
//   127          클래식 가스 카드가 설정 시작 압력을 '압력 200 bar' 초록으로 그렸다 → 시작값 라벨 + 중립 회색.
//   129/175      클래식 상승속도·NDL 카드: 36pt 프레임에 45pt 콘텐츠 → NDL ~12pt, NDL ≤ 5 경고 줄이 테두리 밖으로.
//   130          페이지 2의 '수면까지 총 N분'과 같은 페이지 TTS가 1분 달랐다.
//   131          수심 파생값 무효(hold 접힘·복구 대기) 중 V5 레일이 수면(0 m)과 같은 그림이었다.
//   132          같은 상태에서 V5 VoiceOver가 NDL '무제한'·TTS '0분'을 읽었다(화면은 '--').
//   134          클래식 심박 슬롯이 측정값 없음(0)을 빨간 '0 bpm'으로 찍었다.
//   136/178      클래식 SYSTEM INFO 라벨 7pt(8pt 하한 아래).
//   137          정지 수심 표기가 정지 시작 순간 '5m' → '5.0m'으로, 감압 카드는 '6.0'으로 바뀌었다.
//   179          클래식 MAX 링·하단 카드 값에 lineLimit이 없어 '1:05:23'이 두 줄로 갈라졌다.
//
//  폭·높이는 워치 런타임의 UIFont로 잰다(em 근사 금지 — CLAUDE.md). watchOS: @MainActor 객체(CompassManager)를 만드는
//  테스트는 async다. test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다.
//

import SwiftUI
import UIKit
import XCTest
@testable import watch_Watch_App

final class Audit21W2watchscubascreenTests: XCTestCase {

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func v2() throws -> String { try source("watch Watch App/ScubaMainScreenV2.swift") }
    private func count(_ needle: String, in hay: String) -> Int { hay.components(separatedBy: needle).count - 1 }

    /// `//` 주석 줄을 빼고 공백을 하나로 접는다(ClassicLayoutGeometryTests와 같은 규칙).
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
    private func number(after prefix: String, in s: String) throws -> CGFloat {
        let r = try XCTUnwrap(s.range(of: prefix), "앵커 없음: \(prefix)")
        let digits = s[r.upperBound...].prefix { $0.isNumber || $0 == "." }
        return CGFloat(try XCTUnwrap(Double(digits), "숫자 없음: \(prefix)"))
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 워치 Localizable.strings에서 키 하나의 값(로케일별).
    private func localized(_ key: String, _ locale: String) throws -> String {
        let text = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("\"\(key)\"") else { continue }
            let rest = t.dropFirst(key.count + 2)
            guard let q1 = rest.firstIndex(of: "\""), let q2 = rest.lastIndex(of: "\""), q1 < q2 else { continue }
            return String(rest[rest.index(after: q1)..<q2])
        }
        XCTFail("\(locale): \(key) 없음")
        return key
    }

    /// 워치 런타임 시스템 글꼴(SF Compact). `rounded`는 SwiftUI `design: .rounded`, `mono`는 `.monospacedDigit()`.
    private func font(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = false, mono: Bool = false) -> UIFont {
        var f = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        if rounded, let d = f.fontDescriptor.withDesign(.rounded) { f = UIFont(descriptor: d, size: size) }
        return f
    }
    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f, .kern: kern]).width
    }

    @MainActor
    private func screen(isDiving: Bool = true, decoRequired: Bool = false, ndl: Int = 30,
                        depthMeters: Double = 20, unavailable: Bool = false,
                        firstStopDepth: Double = 0, firstStopMinutes: Int = 0, decoTotalMinutes: Int = 0,
                        isSafetyStopActive: Bool = false, safetyStopPlanned: Bool = true,
                        safetyStopRemainingSeconds: Int = 0, safetyStopDepth: Double = 5,
                        engineRemaining: Int = 0, heartRate: Int = 80) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: unavailable ? "--" : "20.0",
            maxDepth: 30,
            ascentRateDisplay: 0,
            ndl: ndl,
            ndlBlinking: false,
            diveTime: "20:00",
            avgDepth: 18,
            tempDisplay: 20,
            tankConfig: TankConfig(),
            gasEstimate: nil,
            heading: 0,
            gfLow: 0.4,
            gfHigh: 0.85,
            isDiving: isDiving,
            decoRequired: decoRequired,
            heartRate: heartRate,
            batteryLevel: 0.8,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: .constant(0),
            displayConfig: .default,
            depthMeters: unavailable ? 0 : depthMeters,
            firstStopDepth: firstStopDepth,
            firstStopMinutes: firstStopMinutes,
            decoTotalMinutes: decoTotalMinutes,
            ascentRateMps: 0,
            isSafetyStopActive: isSafetyStopActive,
            plannedSafetyStopDepth: 5,
            plannedSafetyStopSeconds: 180,
            safetyStopPlanned: safetyStopPlanned,
            safetyStopRemainingSeconds: safetyStopRemainingSeconds,
            safetyStopDepth: safetyStopDepth,
            safetyStopEngineRemainingSeconds: engineRemaining,
            compassManager: CompassManager(),
            isDebugMode: false,
            onDebugTap: nil
        )
        s.depthDerivedValuesUnavailable = unavailable
        return s
    }

    // MARK: - 124/148/183: 수면 휴식 형식

    func testSurfaceIntervalSwitchesToHoursAndMinutesAtOneHour() {
        let hu = "unit.hour".localized, mu = "unit.minute".localized
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(0), "0:00")
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(-5), "0:00", "음수(시계 되감김)는 0이다")
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(15), "0:15")
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(3599), "59:59", "1시간 전까지는 막 올라온 직후처럼 초가 흐른다")
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(3600), "1\(hu) 0\(mu)")
        // 발견된 모양 그대로: 3시간 7분 4초는 '187:04'가 아니라 '3h 7min'.
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(3 * 3600 + 7 * 60 + 4), "3\(hu) 7\(mu)")
        // 분은 내림 — 경과를 부풀리지 않는다(59초가 남아도 올리지 않는다).
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(2 * 3600 + 5 * 60 + 59), "2\(hu) 5\(mu)")
        XCTAssertEqual(V5SurfaceModeView.formatSurfaceInterval(24 * 3600), "24\(hu) 0\(mu)", "비행금지 24 h 동안 화면이 떠 있다")
        // 같은 화면 비행금지 값과 같은 형식(숫자+단위, 사이에 공백 하나).
        XCTAssertEqual(V5SurfaceModeView.formatNoFlyRemaining(3 * 3600 + 7 * 60), V5SurfaceModeView.formatSurfaceInterval(3 * 3600 + 7 * 60))
    }

    func testSurfaceIntervalFitsTheScreenInEveryLocale() throws {
        let f = font(19, .regular, rounded: true, mono: true)
        let budget: CGFloat = 205 - 24   // 캔버스 205pt − 좌우 12pt(곡면 컷 안쪽)
        for loc in Self.locales {
            let text = "23\(try localized("unit.hour", loc)) 59\(try localized("unit.minute", loc))"
            XCTAssertLessThanOrEqual(width(text, f), budget, "\(loc) '\(text)'가 한 줄 폭을 넘는다")
        }
        let view = try source("watch Watch App/Components/V5/V5SurfaceModeView.swift")
        XCTAssertTrue(view.contains("Text(Self.formatSurfaceInterval(surfaceIntervalSeconds))"), "SURFACE INTERVAL이 새 형식을 쓰지 않는다")
        XCTAssertFalse(view.contains("formatMMSS"), "무한히 커지는 분:초 포맷터가 남았다")
    }

    // MARK: - 126: 구간 밖에서 멈춘 안전정지

    func testHeldSafetyStopIsTheEngineRemainderOnlyOutsideTheStopBand() {
        func held(_ remaining: Int = 130, pending: Bool = true, card: Bool = false, deco: Bool = false,
                  diving: Bool = true, depth: Double) -> Int? {
            ScubaMainScreenV2.heldSafetyStopSeconds(engineRemainingSeconds: remaining, stopPending: pending,
                                                    stopCardShown: card, decoRequired: deco,
                                                    isDiving: diving, depthMeters: depth)
        }
        // 발견된 두 모양: 6 m 아래로 가라앉음(엔진 paused), 3 m 위로 뜸(카운트 동결).
        XCTAssertEqual(held(depth: 7.5), 130, "6 m 아래 paused — 엔진은 2:10을 들고 있다")
        XCTAssertEqual(held(depth: 2.0), 130, "3 m 위 동결")
        XCTAssertEqual(held(depth: 0.3), 130, "수면 근처에서도 미완료 정지는 남은 시간 그대로")
        // 리뷰 반영(2026-09-22): 구간 안(양 끝 포함)에서도 잔여를 보인다 — 엔진이 카드를 켜기까지 1~2틱 동안 예정값
        //   '3:00'으로 튀지 않게. 대신 주의색은 구간 밖에서만(heldSafetyStopIsOutsideBand).
        for d in [3.0, 4.5, 5.0, 6.0] {
            XCTAssertEqual(held(depth: d), 130, "구간 안 \(d) m — 예정값으로 튀면 안 된다")
            XCTAssertFalse(ScubaMainScreenV2.heldSafetyStopIsOutsideBand(depthMeters: d), "구간 안 \(d) m를 '멈춤' 주황으로 칠한다")
        }
        for d in [2.0, 7.5] { XCTAssertTrue(ScubaMainScreenV2.heldSafetyStopIsOutsideBand(depthMeters: d)) }
        XCTAssertNil(held(card: true, depth: 7.5), "카드가 떠 있으면 카운트다운이 이미 보인다")
        XCTAssertNil(held(deco: true, depth: 7.5), "감압 의무 중 STOP AT은 감압 정지를 말한다")
        XCTAssertNil(held(0, depth: 7.5), "대기(pending)·완료는 엔진 잔여 0 — 예정값을 쓴다")
        XCTAssertNil(held(pending: false, depth: 7.5), "완료·불필요")
        XCTAssertNil(held(diving: false, depth: 7.5))
        XCTAssertNil(held(depth: .nan), "수심이 깨졌으면 판단하지 않는다")
    }

    func testTheHeroAndPageTwoShowTheHeldRemainderInCaution() async {
        await MainActor.run {
            let s = screen(depthMeters: 7.5, engineRemaining: 130)
            let expected = "\(s.v5StopDepthStr(5))\(s.unitSettings.depthUnit.symbol) / 2:10"
            XCTAssertEqual(s.v5ReferenceStopText, expected, "멈춘 정지가 예정값 '3:00'으로 보인다")
            XCTAssertFalse(s.v5ReferenceStopIsPlanned, "멈춘 정지가 '예정' 회색으로 칠해진다")
            XCTAssertEqual(s.v5ReferenceStopValueColor, DiveColors.v5AccentOrange)

            // 종전 입력(엔진 잔여 없음)은 종전 화면 그대로 — 예정값 회색.
            let planned = screen(depthMeters: 7.5, engineRemaining: 0)
            XCTAssertEqual(planned.v5ReferenceStopText, "\(planned.v5StopDepthStr(5))\(planned.unitSettings.depthUnit.symbol) / 3:00")
            XCTAssertTrue(planned.v5ReferenceStopIsPlanned)
            XCTAssertEqual(planned.v5ReferenceStopValueColor, DiveColors.v5LabelGray)

            // 진행 중 카드는 흰색, 감압 정지는 멈춘 안전정지보다 앞선다.
            XCTAssertEqual(screen(depthMeters: 4.5, isSafetyStopActive: true, safetyStopRemainingSeconds: 100,
                                  engineRemaining: 100).v5ReferenceStopValueColor, Color.white)
            let deco = screen(decoRequired: true, ndl: 0, depthMeters: 7.5, firstStopDepth: 6, firstStopMinutes: 2,
                              decoTotalMinutes: 4, engineRemaining: 130)
            XCTAssertEqual(deco.v5ReferenceStopText, deco.v5StopAtText)
            XCTAssertNotEqual(deco.v5ReferenceStopValueColor, DiveColors.v5AccentOrange)

            // 수심 파생값 무효면 '--'이고 주황도 아니다.
            let blank = screen(depthMeters: 7.5, unavailable: true, engineRemaining: 130)
            XCTAssertEqual(blank.v5ReferenceStopText, "--")
            XCTAssertNil(blank.v5HeldSafetyStopSeconds, "0으로 강제된 수심으로 '구간 밖'을 판단했다")
            XCTAssertEqual(blank.v5ReferenceStopValueColor, DiveColors.v5LabelGray, "무효 '--'의 색이 종전(회색)과 달라졌다")
        }
    }

    func testBothStopAtValueSitesUseTheOneColourPredicate() throws {
        let src = try v2()
        XCTAssertEqual(count(".foregroundColor(v5ReferenceStopValueColor)", in: src), 2, "히어로·페이지 2의 STOP AT 값이 같은 색 판정을 쓰지 않는다")
        XCTAssertEqual(count("v5ReferenceStopIsPlanned ? DiveColors.v5LabelGray : .white", in: src), 1,
                       "멈춘 정지를 모르는 옛 색 판정이 값 자리에 남았다")
        XCTAssertTrue(src.contains("var safetyStopEngineRemainingSeconds: Int = 0"))
    }

    // MARK: - 127: 클래식 가스 카드의 시작 압력

    func testClassicGasCardLabelsTheConfiguredStartPressureInANeutralColour() throws {
        let card = compact(try slice(try v2(), from: "private var gasCard: some View {", to: "// MARK: - Page 2: Compass"))
        XCTAssertTrue(card.contains("Text(\"label.tank_start\".localized)"), "설정 시작 압력에 '시작' 라벨이 없다")
        XCTAssertFalse(card.contains("\"gas.pressure\""), "고정 설정값이 '압력'(실시간 잔압처럼)으로 표시된다")
        let value = try slice(card, from: "Text(\"\\(Int(tankConfig.startBar.rounded()))\")", to: ".lineLimit(1)")
        XCTAssertFalse(value.contains("figmaGreen"), "변하지 않는 설정값에 '안전' 의미색(초록)을 칠했다")
        XCTAssertTrue(value.contains(".foregroundColor(dimColor)"))
    }

    /// 카드 콘텐츠 폭 173pt(205 − hPad 16 − 패딩 16): 왼쪽 O₂ 열 + 간격 4 + 오른쪽 시작 압력 열.
    func testClassicGasCardStartLabelFitsInEveryLocale() throws {
        let label = font(8, .medium, rounded: true)
        let big = font(22, .bold, rounded: true, mono: true)
        let left = max(width("40%", big), width("O₂ / N₂ 60%", label))
        let valueRow = width("300", big) + 2 + width("bar", label)
        for loc in Self.locales {
            let start = try localized("label.tank_start", loc)
            let right = max(width(start, label), valueRow)
            XCTAssertLessThanOrEqual(left + 4 + right, 173, "\(loc) '\(start)'가 가스 카드 폭을 넘는다")
        }
    }

    // MARK: - 129/175: 클래식 상승속도·NDL 카드

    /// 콘텐츠 높이 = 라벨 줄 + 행 간격 + 값 줄 + 위아래 여백 — 소스의 프레임 안에 **배율 1**로 들어가야 한다.
    func testClassicAscentCardContentFitsItsFrameAtFullSize() throws {
        let src = try v2()
        let legacy = compact(try slice(src, from: "private var legacyBody: some View {", to: "// MARK: - v5 Main Hero"))
        let frame = try number(after: "ascentRateCard .padding(.horizontal, hPad) .frame(height: ", in: legacy)
        let card = compact(try slice(src, from: "private var ascentRateCard: some View {", to: "// MARK: - Page 0"))
        let spacing = try number(after: "VStack(spacing: ", in: card)
        let vPad = try number(after: ".padding(.vertical, ", in: card)

        let labelLine = font(9, .medium, rounded: true).lineHeight
        let valueLine = [font(20, .bold, rounded: true, mono: true), font(18, .bold, rounded: true, mono: true),
                         font(9, .medium, rounded: true), font(8, .heavy, rounded: true)].map(\.lineHeight).max()!
        let content = labelLine + spacing + valueLine + 2 * vPad
        XCTAssertLessThanOrEqual(content, frame,
                                 "카드 콘텐츠 \(content)pt > 프레임 \(frame)pt — minimumScaleFactor가 NDL을 조용히 줄인다")
        // 종전 모양(36pt · 여백 5 · 간격 2)은 여기서 실패한다 — 테스트가 결함을 실제로 잡는지 확인.
        XCTAssertGreaterThan(labelLine + 2 + valueLine + 10, 36)
    }

    /// NDL 경고 단어는 세 번째 줄이 아니라 값 줄의 단위 자리에 있다.
    func testTheNdlWarningSitsInsideTheValueRow() throws {
        let card = compact(try slice(try v2(), from: "private var ascentRateCard: some View {", to: "// MARK: - Page 0"))
        // 3차 점검(158): 수심 상실 래치(decoReadingsInvalid)면 숨긴 값에서 파생한 경고 단어도 그리지 않는다.
        XCTAssertEqual(count("if shownNdl <= 5 && shownNdl < 99 && !decoReadingsInvalid {", in: card), 1)
        let warning = try XCTUnwrap(card.range(of: "if shownNdl <= 5 && shownNdl < 99 && !decoReadingsInvalid {"))
        let after = String(card[warning.upperBound...])
        let elseMin = try XCTUnwrap(after.range(of: "} else { Text(\" min\")"), "경고 단어가 단위 자리를 대신하지 않는다(세 번째 줄로 돌아갔다)")
        XCTAssertTrue(after[..<elseMin.lowerBound].contains(".lineLimit(1) .fixedSize()"), "경고 단어가 줄바꿈되거나 잘릴 수 있다")
        // VoiceOver 요소는 값+단위/경고 묶음에 붙는다 — 경고 상태에서도 NDL을 읽는다.
        XCTAssertTrue(card.contains(".accessibilityElement(children: .ignore) .accessibilityLabel(Text(\"a11y.ndl\".localized)) .accessibilityValue(classicNdlA11yValue)"))
    }

    /// 값 줄 폭(최악 조합): 3자리 피트 상승속도 + 단위 + 간격 + NDL 값 + 경고 단어 ≤ 카드 안쪽 165pt(205 − 16 − 24).
    func testTheClassicValueRowFitsWithTheWarningInEveryLocale() throws {
        let asc = font(18, .bold, rounded: true, mono: true)
        let ndlFont = font(20, .bold, rounded: true, mono: true)
        let unit = font(9, .medium, rounded: true)
        let warn = font(8, .heavy, rounded: true)
        let ascent = max(width("188.8", asc) + width(" ft/min", unit), width("88.8", asc) + width(" m/min", unit))
        for loc in Self.locales {
            for key in ["label.ndl_warning", "label.ndl_critical"] {
                let word = try localized(key, loc)
                let row = ascent + 4 + width("5", ndlFont) + 3 + width(word, warn)
                XCTAssertLessThanOrEqual(row, 165, "\(loc) \(key) '\(word)' — 값 줄 \(row)pt가 카드 폭을 넘는다")
            }
            // 라벨 줄: 화살표 칸 14 + 상승 속도 라벨 + 간격 4 + NDL 라벨(자간 0.5).
            let labelRow = 14 + width(try localized("label.ascent_rate", loc), unit, kern: 0.5) + 4
                + width(try localized("label.ndl", loc), unit, kern: 0.5)
            XCTAssertLessThanOrEqual(labelRow, 165, "\(loc) 라벨 줄 \(labelRow)pt")
        }
    }

    // MARK: - 130: 페이지 2 총량 문구 = TTS

    func testDecoTotalLineMatchesTheTTSOnTheSamePage() async {
        await MainActor.run {
            let s = screen(decoRequired: true, ndl: 0, depthMeters: 12, firstStopDepth: 6, firstStopMinutes: 3,
                           decoTotalMinutes: 11)
            let tts = Int(s.v5TTSText)
            XCTAssertNotNil(tts)
            XCTAssertEqual(s.v5ComputedTTS, 12, "11분 + 마지막 3 m → 수면 1분")
            XCTAssertEqual(s.v5DecoTotalLineText, String(format: "deco.total_fmt".localized, tts ?? -1),
                           "'수면까지 총 N분'과 같은 페이지 TTS가 다르다")
            XCTAssertNil(screen(decoRequired: true, ndl: 0, firstStopDepth: 6, firstStopMinutes: 3,
                                decoTotalMinutes: 3).v5DecoTotalLineText, "단일 정지뿐이면 문구가 없다(종전 조건 그대로)")
            XCTAssertNil(screen(decoRequired: false, decoTotalMinutes: 11).v5DecoTotalLineText)
        }
    }

    func testPageTwoUsesTheSharedTotalLine() throws {
        let src = try v2()
        XCTAssertTrue(src.contains("if let totalLine = v5DecoTotalLineText {"))
        XCTAssertFalse(src.contains("String(format: \"deco.total_fmt\".localized, decoTotalMinutes)"),
                       "총량 문구가 마지막 상승 구간을 뺀 decoTotalMinutes를 다시 쓴다")
    }

    // MARK: - 131: 무효 판독 중 레일

    func testTheDepthRailDimsAndDropsItsLevelWhenTheReadingIsInvalid() throws {
        XCTAssertEqual(V5ReferenceDepthGauge.railOpacity(isValid: true), 1.0)
        XCTAssertEqual(V5ReferenceDepthGauge.railOpacity(isValid: false), V5CompassCardContent.tapeOpacity(isValid: false),
                       "레일과 나침반 테이프의 '무효' 계수가 다르다")
        XCTAssertTrue(V5ReferenceDepthGauge.drawsLevel(isValid: true, fillHeight: 80))
        XCTAssertFalse(V5ReferenceDepthGauge.drawsLevel(isValid: false, fillHeight: 80), "무효 판독에 수위가 그려진다")
        XCTAssertFalse(V5ReferenceDepthGauge.drawsLevel(isValid: true, fillHeight: 0.3))

        let src = compact(try v2())
        let call = try slice(src, from: "V5ReferenceDepthGauge( currentDepth: depthMeters,", to: ".accessibilityHidden(true)")
        XCTAssertTrue(call.contains("isValid: !depthDerivedValuesUnavailable )"),
                      "히어로 레일이 무효 판독을 모른다 — 수면(0 m)과 같은 그림이 된다")
        XCTAssertTrue(src.contains("if Self.drawsLevel(isValid: isValid, fillHeight: fillHeight) {"))
        XCTAssertTrue(src.contains(".opacity(Self.railOpacity(isValid: isValid))"))
    }

    // MARK: - 132: V5 VoiceOver

    func testVoiceOverSpeaksTheScreensDashesWhenDepthIsUnavailable() {
        for minutes in [0, 4, 18, 99] {
            XCTAssertEqual(ScubaMainScreenV2.ndlA11yString(shownMinutes: minutes, unavailable: true), "--",
                           "화면은 '--'인데 NDL \(minutes)을 읽는다")
            XCTAssertEqual(ScubaMainScreenV2.ttsA11yString(minutes: minutes, unavailable: true), "--")
        }
        XCTAssertEqual(ScubaMainScreenV2.ndlA11yString(shownMinutes: 99, unavailable: false), "a11y.unlimited".localized)
        XCTAssertEqual(ScubaMainScreenV2.ndlA11yString(shownMinutes: 18, unavailable: false),
                       String(format: "a11y.minutes_value".localized, 18))
        XCTAssertEqual(ScubaMainScreenV2.ttsA11yString(minutes: 7, unavailable: false),
                       String(format: "a11y.minutes_value".localized, 7))
    }

    func testEveryV5NdlAndTtsVoiceOverSiteUsesTheSharedAccessors() throws {
        let src = try v2()
        XCTAssertTrue(src.contains("Text(Self.ndlA11yString(shownMinutes: shownNdl, unavailable: ndlTtsTextUnavailable))"))
        XCTAssertTrue(src.contains("Text(Self.ttsA11yString(minutes: v5ComputedTTS, unavailable: ndlTtsTextUnavailable))"))
        XCTAssertFalse(src.contains("String(format: \"a11y.minutes_value\".localized, v5ComputedTTS)"),
                       "페이지 2 TTS가 무효 상태에서도 멈춘 분 수를 읽는다")
        XCTAssertTrue(src.contains(".accessibilityValue(v5TTSA11yValue)"))
        XCTAssertTrue(compact(src).contains("value: v5TTSText, valueColor: v5TTSListColor, a11yValue: v5TTSA11yValue)"),
                      "정보 리스트 TTS 행이 '-- min'을 읽는다")
        XCTAssertTrue(src.contains("ndlA11yValue: v5NdlA11yValue,") && src.contains("ttsA11yValue: v5TTSA11yValue,"),
                      "나침반 페이지가 VoiceOver 값을 공용 접근자에서 받지 않는다")
        // 병합 후(2026-09-22): 주석은 빼고 코드만 본다 — 결함을 설명하는 주석이 옛 식별자를 인용해 검사가 실패했다.
        let page1 = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        XCTAssertFalse(page1.contains("ndlIsUnlimited"), "나침반 페이지가 무효 상태를 모르는 '무제한' 판정을 다시 한다")
        XCTAssertFalse(page1.contains("\"a11y.unlimited\""))
        XCTAssertTrue(page1.contains(".accessibilityValue(ndlA11yValue)") && page1.contains(".accessibilityValue(ttsA11yValue)"))
    }

    // MARK: - 134: 클래식 심박

    func testClassicHeartRateShowsDashesWithoutASample() throws {
        XCTAssertEqual(ScubaMainScreenV2.classicHeartRateText(0), "--", "측정 없음(0)이 빨간 '0 bpm'으로 보인다")
        XCTAssertEqual(ScubaMainScreenV2.classicHeartRateText(-1), "--")
        XCTAssertEqual(ScubaMainScreenV2.classicHeartRateText(72), "72")
        XCTAssertTrue(try v2().contains("case .heartRate:  return Self.classicHeartRateText(heartRate)"),
                      "클래식 슬롯·링이 심박 원값을 직접 찍는다")
    }

    // MARK: - 136/178: SYSTEM INFO 라벨

    func testSystemInfoLabelsAreAtLeastEightPointAndFit() throws {
        let cell = compact(try slice(try v2(), from: "struct SysInfoCell: View {", to: "// v4.0.7: Triangle"))
        let labelSize = try number(after: "Text(label) .font(.system(size: ", in: cell)
        XCTAssertGreaterThanOrEqual(labelSize, 8, "SYSTEM INFO 라벨이 8pt 하한 아래다")
        let valueFloor = 11 * (try number(after: ".minimumScaleFactor(", in: cell))
        XCTAssertGreaterThanOrEqual(valueFloor, 8, "값의 축소 바닥이 8pt 아래다")
        // 폭: 카드 콘텐츠 173pt에서 간격 4×2를 뺀 3칸.
        let cellWidth = (173 - 8) / 3.0
        for label in ["BATTERY", "GAS", "GF"] {
            XCTAssertLessThanOrEqual(width(label, font(labelSize, .bold), kern: 0.4), cellWidth, label)
        }
        // 높이: 카드(70) = 패딩 16 + 헤더 줄 + 간격 4 + 칸(여백 8 + 라벨 줄 + 1 + 값 줄).
        let header = max(font(9, .medium, rounded: true).lineHeight, font(10, .bold, rounded: true, mono: true).lineHeight)
        let cellHeight = 8 + font(labelSize, .bold).lineHeight + 1 + font(11, .heavy, rounded: true, mono: true).lineHeight
        XCTAssertLessThanOrEqual(16 + header + 4 + cellHeight, 70, "라벨을 키워 SYSTEM INFO 카드가 넘친다")
    }

    // MARK: - 137: 정지 수심 표기

    func testStopDepthKeepsOneFormatThroughTheStop() async {
        await MainActor.run {
            let planned = screen(depthMeters: 12)
            let active = screen(depthMeters: 5, isSafetyStopActive: true, safetyStopRemainingSeconds: 179)
            XCTAssertEqual(active.v5ReferenceStopText, "\(active.v5StopDepthStr(5))\(active.unitSettings.depthUnit.symbol) / 2:59")
            let prefix: (String) -> Substring = { $0.split(separator: "/").first ?? "" }
            XCTAssertEqual(prefix(planned.v5ReferenceStopText), prefix(active.v5ReferenceStopText),
                           "정지가 시작되는 순간 수심 표기가 바뀐다('5m' → '5.0m')")
            for d in [3.0, 5.0, 6.0, 15.0] {
                let str = planned.v5StopDepthStr(d)
                XCTAssertFalse(str.contains(".") || str.contains(","), "정지 수심 \(d) m에 소수 자리가 붙는다: \(str)")
            }
        }
    }

    func testTheDecoCardAndActiveStopUseTheIntegerStopDepth() throws {
        let src = try v2()
        XCTAssertTrue(src.contains("Text(v5StopDepthStr(safetyStopDepth))"), "감압 카드가 정지 수심을 소수로 찍는다")
        XCTAssertFalse(src.contains("v5DepthStr(safetyStopDepth)"), "정지 수심을 미터 소수 표기로 찍는 자리가 남았다")
    }

    // MARK: - 179: MAX 링·하단 카드 한 줄

    func testRingAndCompactCardValuesStayOnOneLine() throws {
        let src = compact(try v2())
        let ring = try slice(src, from: "struct MaxDepthRing: View {", to: "struct CompactMetricCard: View {")
        XCTAssertTrue(ring.contains("Text(value) .font(.system(size: 22, weight: .heavy, design: .rounded)) .foregroundColor(.white) .monospacedDigit() .lineLimit(1) .minimumScaleFactor(0.6)"),
                      "MAX 링 값에 한 줄 제한이 없다 — '1:05:23'이 두 줄로 갈라진다")
        let cardSrc = try slice(src, from: "struct CompactMetricCard: View {", to: "struct CompassTapeBar: View {")
        XCTAssertTrue(cardSrc.contains(".monospacedDigit() .lineLimit(1)"), "하단 카드 값에 한 줄 제한이 없다")

        // 한 줄 + 축소 바닥에서 1시간 넘는 다이브 시간이 링(68pt)·하단 칸(≈60pt)에 들어간다.
        let ringFloor = font(22 * 0.6, .heavy, rounded: true, mono: true)
        let cardFloor = font(16 * 0.7, .heavy, rounded: true, mono: true)
        for t in ["1:05:23", "9:59:59"] {
            XCTAssertLessThanOrEqual(width(t, ringFloor), 68, "링 \(t)")
            XCTAssertLessThanOrEqual(width(t, cardFloor), (189 - 8) / 3.0, "하단 칸 \(t)")
        }
    }
}
