//
//  DatumTopBannerTests.swift
//  watch Watch AppTests
//
//  2.2 오너 추가 결정 5(2026-09-28) — Datum 클래식을 켜기 전 필수 항목: 상단 배너 세 개(알람 · 안전정지 미완료 · 배터리)가 Datum이다.
//
//  결함(datum_compare classic_critical_on 실오버레이 캡처): Datum 화면 위에 종전의 **채운 띠**가 그대로 그려졌고, 스택이 안전 영역 기준
//  y 4라 **시계 밑으로** 들어가 치명 문구 끝이 시계에 가렸다. 고친 배치(DatumTopBanner): 채운 면 없이 상태색 글자·글리프·헤어라인,
//  첫 줄은 머리줄 자리(시계 왼쪽), 나머지는 시계 아래 — 줄 나누기는 155 수정의 ClassicTopBannerLayout.split.
//  여기서 잰다(워치 런타임 UIFont — em 근사 금지):
//   1. 기하 — 첫 줄은 시계 왼쪽 8pt 앞(205: x 150, 211: 울트라 3 캡처 x 162), 둘째 줄은 시계 아래(y ≥ 34), 한 줄 배너는 머리줄만 덮고
//      (원인 칩·수심 라벨은 보인다), 가장 긴 배너도 60pt 수심 숫자 위에서 끝나며, 가림막은 시계 칸을 칠하지 않는다.
//   2. 폭 — 14개 언어 × m/ft에서 모든 문구가 두 줄 안에 말줄임·축소·글자 단위 절단 없이 들어가고 글자를 잃지 않는다. 확인(탭)하면
//      앞 글리프가 체크로 바뀔 뿐 줄 나누기는 같다(종전 배너는 줄 끝 체크 자리만큼 글이 다시 흘러 pl·ru 몇 문구가 세 줄이 됐다).
//      정지 일시중지 지시의 카운트다운과 둘째 줄 안내가 남는다.
//   3. 상태색·점멸 — 색은 레벨 표에서만, 점멸은 수심 숫자와 같은 펄스(최저 0.72, 3:1 위)이고 가림막은 점멸하지 않는다.
//      치명은 수심 숫자의 빨강·펄스와 짝을 이룬다(보고서의 '종전만큼 눈에 띄는가' 판단의 근거).
//   4. 배선 — Datum 클래식의 세 else가 DatumTopBanner이고, 게이트·문구·탭 확인은 종전 그대로다.
//   5. 디스플레이 모서리 — 첫 줄의 앞 글리프는 왼쪽 위 둥근 모서리 옆이다. 두 화면(205 울트라 1·2 · 211 울트라 3)의 기기 화면 마스크로
//      잰 모서리 곡선 안에 글리프의 모든 픽셀(ImageRenderer로 그린 실제 SF Symbol)이 든다(첫 수정은 경고 원형 글리프의 위 왼쪽 호가
//      모서리 밖이었고, 들임 2는 울트라 3에서만 맞았다).
//   6. 같은 스택의 토스트·HealthKit 안내는 종전 자리다(위끝 y 20 · 좌우 여백 4) — y 17·좌우 안전 영역 무시는 Datum 배너만 쓴다.
//      치명 배터리(≤ 5 %) 배너는 점멸한다(채운 띠를 뺀 자리 — 수심 숫자가 따라 빨개지지 않는 유일한 치명 배너다).
//
//  의도적으로 바꾼 기대값: testAcknowledgingSwapsTheGlyphAndNeverReflowsTheText의 글리프 문장에 `.padding(.leading, L.glyphInset)`이
//  붙었다(모서리를 비키는 들임 — 글자 자리·폭은 그대로라 줄 나누기 기대값은 바뀌지 않는다).
//  2.2 리뷰(2026-09-28)로 의도적으로 바꾼 기대값: 모서리 표가 울트라 3 캡처 표 하나에서 두 화면의 마스크 PDF 표로 바뀌었다(울트라 3 값은
//  0.25pt 안에서 같고 몇 줄은 더 보수적이다). 들임 2 → 3·간격 2 → 1(합 4 그대로 — 줄 나누기 불변). 스택 문장이 바뀌었다 — 좌우 안전 영역
//  무시가 스택([.top, .horizontal])에서 배너 몸(`.ignoresSafeArea(edges: .horizontal)`)으로 옮겨 갔고 배너의 왼쪽 여백에서 스택 여백 4를
//  빼지 않는다(Datum 클래식의 스택 좌우 여백이 0이다). 배터리 배너 문장에 `flashing: batteryWarningLevel == .critical`이 붙었다.
//
//  watchOS: test… 메서드는 매개변수를 갖지 않고, #filePath는 private 헬퍼에만 둔다. 소스 계약은 주석을 뺀 compact 소스에서.
//

import XCTest
import SwiftUI
import UIKit
@testable import watch_Watch_App

final class DatumTopBannerTests: XCTestCase {

    private typealias L = DatumTopBannerLayout
    private typealias C = DatumClassicLayout

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let screenWidths: [CGFloat] = [205, 211]
    /// 시계 왼쪽 끝(글리프, 화면 좌표) — 205: 문서의 시계 영역 x 150. 211: 울트라 3 캡처 실측 x 162.
    private let clockLeft: [CGFloat: CGFloat] = [205: 150, 211: 162]
    /// 시계 아래끝 — 문서 y 28과 울트라 3 캡처 실측 y 33.5 중 큰 값을 올림.
    private let clockBottom: CGFloat = 34

    // MARK: - 헬퍼

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[line.startIndex..<r.lowerBound]) }
                return String(line)
            }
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
    private func lineHeight(_ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        UIFont.systemFont(ofSize: size, weight: weight).lineHeight
    }
    private func rgb(_ color: Color) -> (r: Double, g: Double, b: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }
    /// 불투명도 `alpha`로 검정 위에 그린 색의 대비 — DatumClassicScreenTests와 같은 보수 모델(감마 부호화 공간 합성).
    private func contrastOnBlack(_ c: (r: Double, g: Double, b: Double), alpha: Double) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.r * alpha) + 0.7152 * lin(c.g * alpha) + 0.0722 * lin(c.b * alpha)
        return (l + 0.05) / 0.05
    }
    private func symbolWidth(_ name: String, _ size: CGFloat) throws -> CGFloat {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
        return try XCTUnwrap(UIImage(systemName: name, withConfiguration: cfg), "심볼 없음: \(name)").size.width
    }

    /// 디스플레이의 둥근 모서리 — 화면 가장자리(위 또는 아래)에서의 거리 d(pt) → 불투명 영역이 시작하는 x(pt). 위·아래 모서리가 같은 곡선이다.
    ///   출처: Xcode 시뮬레이터 기기 유형의 화면 마스크 PDF — `/Library/Developer/CoreSimulator/Profiles/DeviceTypes/<기기>.simdevicetype/
    ///   Contents/Resources/<uuid>.pdf`(울트라·울트라 2 공용 C8BD3869…, 410×502 px · 울트라 3 0CC6C6F9…, 422×514 px). 1pt당 8 px로 래스터화해
    ///   알파 ≥ 0.5인 첫 x를 1pt 간격으로 읽고, 위 왼쪽·아래 왼쪽 중 큰 값(보수)을 둔다. 표 사이는 직선 보간 — 곡선이 볼록이라 현이 곡선보다
    ///   안쪽이다(보수). 울트라 3 표는 `simctl io … screenshot --mask=alpha` 캡처로 잰 첫 판의 표와 0.25pt 안에서 같다.
    /// 2.2 리뷰(2026-09-28)로 의도적으로 바꾼 기대값: 첫 판은 울트라 3 캡처 표 하나로 두 화면을 다 쟀고 '울트라 1·2 마스크가 없다'고 적었다 —
    ///   마스크는 Xcode에 있고, 울트라 1·2 곡선은 약 1.5pt 더 모서리 쪽이지만 그 화면에는 캔버스 원점 보정(3pt)이 없어 글자가 3pt 더 왼쪽에 있다.
    ///   그래서 205 화면이 더 빠듯하다(Ready 자동 해제 줄은 x 10에서 화면 아래끝 위 23.25pt가 필요하다 — 울트라 3은 x 13에서 21pt).
    static let displayCornerUltra2: [(d: CGFloat, x: CGFloat)] = [
        (0, 73.25), (1, 51), (2, 43.88), (3, 39.25), (4, 35.75), (5, 33), (6, 30.5), (7, 28.38), (8, 26.5), (9, 24.75), (10, 23.12),
        (11, 21.75), (12, 20.38), (13, 19.12), (14, 18), (15, 17), (16, 15.88), (17, 15), (18, 14), (19, 13.25), (20, 12.38), (21, 11.62),
        (22, 10.88), (23, 10.12), (24, 9.5), (25, 8.88), (26, 8.38), (27, 7.75), (28, 7.25), (29, 6.75), (30, 6.25), (31, 5.88), (32, 5.38),
        (33, 5), (34, 4.62),
    ]
    static let displayCornerUltra3: [(d: CGFloat, x: CGFloat)] = [
        (0, 76.75), (1, 53.5), (2, 46.38), (3, 41.62), (4, 38), (5, 35.12), (6, 32.62), (7, 30.5), (8, 28.5), (9, 26.75), (10, 25.12),
        (11, 23.62), (12, 22.25), (13, 20.88), (14, 19.75), (15, 18.62), (16, 17.5), (17, 16.5), (18, 15.5), (19, 14.62), (20, 13.75), (21, 13),
        (22, 12.12), (23, 11.5), (24, 10.75), (25, 10.12), (26, 9.5), (27, 8.88), (28, 8.25), (29, 7.75), (30, 7.25), (31, 6.75), (32, 6.38),
        (33, 5.88), (34, 5.5),
    ]
    /// 화면 폭에 맞는 모서리 표 — 205pt는 울트라·울트라 2(49mm), 211pt는 울트라 3.
    static func displayCorner(screenWidth: CGFloat) -> [(d: CGFloat, x: CGFloat)] {
        screenWidth <= 205 ? displayCornerUltra2 : displayCornerUltra3
    }
    /// 가장자리에서 d만큼 떨어진 줄에서 불투명 영역이 시작하는 x(화면 좌표) — 표 사이는 직선 보간, 표 밖(d > 34)은 마지막 값(이 두 파일이
    ///   재는 점은 모두 d 34 안이거나, 그보다 먼 점에서는 마지막 값이 보수 방향이다 — 곡선은 d가 커질수록 x가 줄어든다).
    static func displayOpaqueMinX(distanceFromEdge d: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let t = displayCorner(screenWidth: screenWidth)
        if d <= t[0].d { return t[0].x }
        for i in 1..<t.count where d <= t[i].d {
            let a = t[i - 1], b = t[i]
            return a.x + (b.x - a.x) * (d - a.d) / (b.d - a.d)
        }
        return t[t.count - 1].x
    }
    /// SF Symbol을 뷰와 같은 글꼴로 그려 불투명 픽셀(알파 ≥ 0.5)의 중심을 pt로 돌려준다 — 폭·높이도 pt.
    @MainActor
    private func glyphPixels(_ name: String, scale: CGFloat = 4) throws -> (w: CGFloat, h: CGFloat, points: [CGPoint]) {
        let renderer = ImageRenderer(content: Image(systemName: name)
            .font(.system(size: L.iconSize, weight: .bold))
            .foregroundColor(.white))
        renderer.scale = scale
        let cg = try XCTUnwrap(renderer.cgImage, "\(name): ImageRenderer가 그리지 못했다")
        let w = cg.width, h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var points: [CGPoint] = []
        for row in 0..<h {
            for col in 0..<w where data[(row * w + col) * 4 + 3] >= 128 {
                // CGContext 메모리의 첫 행이 이미지의 위다(CGBitmapContext는 위에서 아래로 저장한다).
                points.append(CGPoint(x: (CGFloat(col) + 0.5) / scale, y: (CGFloat(row) + 0.5) / scale))
            }
        }
        return (CGFloat(w) / scale, CGFloat(h) / scale, points)
    }

    private enum Banner { case alarm, incomplete, battery }

    /// Datum 클래식 배너에 실제로 뜨는 문구 — ClassicTopBannerClockZoneTests와 같은 목록(알람 배너는 warning 이상: AlarmEngine 규칙 중
    ///   warning·critical인 것과 정지 일시중지 warning). 카운트다운은 정지 최대 3:00이라 3:00·2:59·0:08, 배터리는 가장 긴 100 %.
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
        b == .battery ? ClassicTopBannerLayout.batteryIconWidth : ClassicTopBannerLayout.alarmIconWidth
    }

    /// 수심 숫자(60pt semibold) 글리프의 위끝(캔버스 y) — 수심 밴드 위끝 + 라벨 줄 + (어센더 − 숫자 글리프 높이). 글리프 높이는 워치 글꼴의
    ///   장치 측정 경계 상자에서('8'의 오버슈트까지 — capHeight보다 크다, 보수 방향).
    private func depthNumeralGlyphTop() -> CGFloat {
        let font = UIFont.monospacedDigitSystemFont(ofSize: C.depthValueSize, weight: .semibold)
        let glyph = ["88.8", "41.0", "18.5", "0.0", "131"].map {
            ($0 as NSString).boundingRect(with: CGSize(width: 500, height: 200), options: [.usesLineFragmentOrigin, .usesDeviceMetrics],
                                          attributes: [.font: font], context: nil).height
        }.max() ?? font.capHeight
        return C.depthBandTop + lineHeight(C.labelSize, .heavy) + font.ascender - glyph
    }

    // MARK: - 1. 기하

    func testTheFirstLineStaysLeftOfTheClockAndTheRestStartsBelowIt() throws {
        XCTAssertEqual(L.headRightX, C.headerMaxX, "첫 줄 상자의 오른쪽 끝이 Datum 머리줄과 다르다")
        XCTAssertEqual(C.canvasWidth - L.headRightX, ClassicTopBannerLayout.clockReserve, "시계 예약이 155 수정(헤더 55 + 8)과 다르다")
        XCTAssertEqual(L.leftX, C.horizontalPadding, "배너 왼쪽 끝이 Datum 격자(x 8)와 다르다")
        for w in screenWidths {
            let clock = try XCTUnwrap(clockLeft[w])
            // 가림막은 오른쪽으로 번지지 않는다(backingBleedSide는 왼쪽만) — 첫 줄 상자의 오른쪽 끝이 곧 가림막의 오른쪽 끝이다.
            let headRight = L.canvasOriginX(screenWidth: w) + L.headRightX
            XCTAssertLessThanOrEqual(headRight, clock - 8, "W \(w): 첫 줄(가림막 포함)이 x \(headRight)까지 — 시계(x \(clock)~) 앞 8pt를 넘는다")
            // 한 줄 배너의 헤어라인도 첫 줄 상자 폭이다.
            let one = L.lines(for: "OK", iconWidth: ClassicTopBannerLayout.alarmIconWidth)
            XCTAssertEqual(L.ruleWidth(one), L.headBoxWidth)
            XCTAssertLessThanOrEqual(L.canvasOriginX(screenWidth: w) + L.leftX + L.headBoxWidth, clock - 8)
        }
        XCTAssertGreaterThanOrEqual(L.restTop, clockBottom, "둘째 줄이 y \(L.restTop)에서 시작한다 — 시계(아래끝 y \(clockBottom)) 높이라 내용 폭 전체를 쓰면 시계 밑이다")
        XCTAssertGreaterThan(L.restGap, 0, "첫 줄이 둘째 줄 자리까지 내려온다")
        // 첫 줄은 머리줄 행(y 16..32) 안이다.
        XCTAssertGreaterThanOrEqual(L.headTop, C.topInset)
        XCTAssertLessThanOrEqual(L.headTop + L.lineHeight, C.depthBandTop)
        // 글리프 칸이 심볼을 담는다 — 확인 체크도 알람 글리프 칸에 들어간다(글리프 자리를 쓴다).
        for name in ["exclamationmark.triangle.fill", "exclamationmark.circle.fill", L.acknowledgedIcon] {
            XCTAssertLessThanOrEqual(try symbolWidth(name, L.iconSize), ClassicTopBannerLayout.alarmIconWidth, name)
        }
        for name in ["exclamationmark.triangle.fill", "battery.25", "battery.50"] {
            XCTAssertLessThanOrEqual(try symbolWidth(name, L.iconSize), ClassicTopBannerLayout.batteryIconWidth, name)
        }
    }

    /// 한 줄 배너는 머리줄만 덮는다 — 가림막 아래끝이 원인 칩(수심 라벨 줄 가운데, 9pt heavy + 위아래 1.5)과 수심 라벨 글리프보다 위.
    func testAOneLineBannerCoversOnlyTheHeaderRow() {
        let bottom = L.headTop + L.height(restLines: 0) + L.backingBleedBottom
        let labelRow = lineHeight(C.labelSize, .heavy)
        let chipHeight = lineHeight(9, .heavy) + 3
        let chipTop = C.depthBandTop + (labelRow - chipHeight) / 2
        XCTAssertLessThan(bottom, chipTop, "한 줄 배너의 가림막 아래끝 y \(bottom) — 원인 칩(위끝 y \(chipTop))의 윗부분을 가린다")
        let label = UIFont.systemFont(ofSize: C.labelSize, weight: .heavy)
        let hangulTop = C.depthBandTop + label.ascender - ("수심" as NSString).boundingRect(
            with: CGSize(width: 200, height: 50), options: [.usesLineFragmentOrigin, .usesDeviceMetrics],
            attributes: [.font: label], context: nil).height
        XCTAssertLessThan(bottom, hangulTop, "한 줄 배너가 수심 라벨 글리프(위끝 y \(hangulTop))를 가린다")
        // 머리줄 글자(13pt 제목)는 가림막 안이다 — 위로는 행 위끝(16)까지, 아래로는 제목의 내림 획 끝(행 가운데 정렬의 줄 상자 아래끝 − 여유)까지.
        XCTAssertLessThanOrEqual(L.headTop - L.backingBleedTop, C.topInset, "가림막이 머리줄 위끝까지 덮지 않는다")
        let title = UIFont.systemFont(ofSize: C.titleSize, weight: .semibold)
        let titleBaseline = C.topInset + (C.headerHeight - title.lineHeight) / 2 + title.ascender
        XCTAssertGreaterThanOrEqual(bottom, titleBaseline + 2.6, "제목의 내림 획(fr 'Plongée'의 g)이 가림막 아래로 비친다")
    }

    /// 가장 긴 실제 배너(첫 줄 + 한 줄)도, 방어선인 세 줄 배너도 수심 숫자 글리프 위에서 끝난다.
    func testTheTallestBannerEndsAboveTheDepthNumeral() {
        let digitTop = depthNumeralGlyphTop()
        let real = L.headTop + L.height(restLines: 1) + L.backingBleedBottom
        let defensive = L.headTop + L.height(restLines: L.restLineLimit) + L.backingBleedBottom
        print("DATUM-BANNER numeral glyph top \(digitTop), two-line bottom \(real), three-line bottom \(defensive)")
        XCTAssertLessThanOrEqual(real, digitTop - 8, "두 줄 배너의 아래끝 y \(real) — 수심 숫자(y \(digitTop))에 가깝다")
        XCTAssertLessThan(defensive, digitTop, "세 줄 배너(방어선)의 아래끝 y \(defensive) — 수심 숫자(y \(digitTop))를 덮는다")
    }

    /// 가림막은 둘째 줄이 있으면 y 34(둘째 줄 위끝) 위에서 첫 줄 상자 밖을 칠하지 않는다 — 시계 칸에는 검정도 그리지 않는다.
    func testTheBackingLeavesTheClockCornerEmpty() {
        let head = L.restTop - L.headTop
        let multi = DatumTopBannerBackingShape(headWidth: L.headBoxWidth, headHeight: head, restWidth: L.fullBoxWidth,
                                               bleedTop: L.backingBleedTop, bleedBottom: L.backingBleedBottom, bleedSide: L.backingBleedSide)
        let h = L.height(restLines: 1)
        let p = multi.path(in: CGRect(x: 0, y: 0, width: L.fullBoxWidth, height: h))
        XCTAssertFalse(p.contains(CGPoint(x: L.headBoxWidth + 0.5, y: head - 1)), "시계 칸(첫 줄 상자 오른쪽, y 34 위)을 칠한다")
        XCTAssertFalse(p.contains(CGPoint(x: L.fullBoxWidth - 5, y: 2)), "시계 칸을 칠한다")
        XCTAssertTrue(p.contains(CGPoint(x: 60, y: 5)), "첫 줄 뒤를 가리지 않는다")
        XCTAssertTrue(p.contains(CGPoint(x: 60, y: -1)), "머리줄 위끝(첫 줄 위 번짐)을 가리지 않는다")
        XCTAssertTrue(p.contains(CGPoint(x: L.fullBoxWidth - 5, y: head + 2)), "둘째 줄 뒤를 가리지 않는다")
        XCTAssertTrue(p.contains(CGPoint(x: 60, y: head - 1)), "첫 줄과 둘째 줄 사이가 비친다")
        let single = DatumTopBannerBackingShape(headWidth: L.headBoxWidth, headHeight: head, restWidth: 0,
                                                bleedTop: L.backingBleedTop, bleedBottom: L.backingBleedBottom, bleedSide: L.backingBleedSide)
        let h1 = L.height(restLines: 0)
        let q = single.path(in: CGRect(x: 0, y: 0, width: L.headBoxWidth, height: h1))
        XCTAssertTrue(q.contains(CGPoint(x: 60, y: h1 + L.backingBleedBottom * 0.5)), "한 줄 배너가 헤어라인 아래 번짐까지 가리지 않는다")
        XCTAssertTrue(q.contains(CGPoint(x: 60, y: L.lineHeight + 0.5)), "글자와 헤어라인 사이로 머리줄이 비친다")
        XCTAssertFalse(q.contains(CGPoint(x: L.headBoxWidth + 0.5, y: 5)), "한 줄 배너가 시계 쪽으로 번진다")
        XCTAssertTrue(q.contains(CGPoint(x: -0.5, y: 5)), "가림막이 머리줄 물결 글리프의 왼쪽 끝을 덮지 않는다")
    }

    /// 첫 줄의 앞 글리프는 디스플레이 왼쪽 위 둥근 모서리 안에 든다 — 글리프마다 실제 픽셀을 모서리 곡선과 대조한다, 두 화면 모두. 첫 수정
    ///   (들임 0)은 경고 배너의 원형 글리프가 화면 y 19..22에서 곡선 밖이었다(울트라 3 캡처마다 마스크 밖 13 px). 들임 2는 울트라 3만 쟀고,
    ///   울트라 1·2(205 — 캔버스 원점 0이라 글리프가 x 10)에서는 원형·배터리 글리프가 여전히 곡선 밖이었다(2.2 리뷰).
    @MainActor
    func testTheLeadingGlyphClearsTheDisplayCorner() async throws {
        let glyphs: [(String, CGFloat)] = [
            ("exclamationmark.circle.fill", ClassicTopBannerLayout.alarmIconWidth),
            ("exclamationmark.triangle.fill", ClassicTopBannerLayout.alarmIconWidth),
            (L.acknowledgedIcon, ClassicTopBannerLayout.alarmIconWidth),
            ("battery.25", ClassicTopBannerLayout.batteryIconWidth),
            ("battery.50", ClassicTopBannerLayout.batteryIconWidth),
        ]
        for (name, slot) in glyphs {
            let g = try glyphPixels(name)
            XCTAssertFalse(g.points.isEmpty, "\(name): 픽셀이 없다")
            XCTAssertLessThanOrEqual(g.w, slot, "\(name): 글리프가 칸보다 넓다")
            for screenWidth in screenWidths {
                // 뷰와 같은 자리: 배너 틀은 화면 x 0부터(좌우 안전 영역을 스스로 무시) + (원점 + 8), 그 뒤 들임. 세로는 첫 줄 상자의 가운데.
                let left = L.canvasOriginX(screenWidth: screenWidth) + L.leftX + L.glyphInset
                let top = L.headTop + (L.lineHeight - g.h) / 2
                var worst = CGFloat.infinity
                var worstAt = CGPoint.zero
                for p in g.points {
                    let x = left + p.x, y = top + p.y
                    let margin = x - Self.displayOpaqueMinX(distanceFromEdge: y, screenWidth: screenWidth)
                    if margin < worst { worst = margin; worstAt = CGPoint(x: x, y: y) }
                }
                print("DATUM-BANNER corner W \(screenWidth) \(name): worst margin \(worst) pt at \(worstAt)")
                XCTAssertGreaterThanOrEqual(worst, 0, "W \(screenWidth) \(name): 글리프가 디스플레이 둥근 모서리 밖이다(\(worstAt)에서 \(-worst)pt) — 실기기에서 잘린다")
            }
        }
        // 들인 만큼 간격을 줄여 첫 줄 글자의 자리와 폭은 첫 수정과 같다(줄 나누기가 바뀌지 않는다).
        XCTAssertEqual(L.glyphInset + L.iconSpacing, 4, "글리프 들임 + 간격이 첫 수정의 간격(4)과 달라 첫 줄 글자 폭이 바뀐다")
        XCTAssertEqual(L.headTextWidth(iconWidth: ClassicTopBannerLayout.alarmIconWidth), L.headBoxWidth - ClassicTopBannerLayout.alarmIconWidth - 4)
    }

    // MARK: - 2. 폭 — 14개 언어 × m/ft × 확인 표시

    func testEveryDatumBannerMessageFitsInTwoLinesWithoutTruncation() throws {
        var twoLine = 0, oneLine = 0
        for loc in locales {
            for unit in [DepthUnit.meters, .feet] {
                for (banner, text) in try messages(loc, unit: unit) {
                    let icon = iconWidth(banner)
                    let lines = L.lines(for: text, iconWidth: icon)
                    let tag = "\(loc) \(unit) '\(text)'"
                    XCTAssertFalse(lines.fallback, "\(tag): 첫 낱말이 첫 줄에 들어가지 않는다(전부 둘째 줄로 밀렸다)")
                    XCTAssertEqual((lines.head + lines.rest).filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace },
                                   "\(tag): 글자를 잃었다")
                    XCTAssertLessThanOrEqual(L.measure(lines.head), L.headTextWidth(iconWidth: icon) - 1,
                                             "\(tag): 첫 줄 '\(lines.head)'이 폭을 넘는다 — 말줄임된다")
                    if lines.rest.isEmpty {
                        oneLine += 1
                    } else {
                        twoLine += 1
                        XCTAssertLessThanOrEqual(L.measure(lines.rest), L.restTextWidth - 1,
                                                 "\(tag): 둘째 줄 '\(lines.rest)'이 한 줄에 들어가지 않는다 — 세 줄이 되어 수심 숫자에 가깝다")
                    }
                }
            }
        }
        print("DATUM-BANNER one-line \(oneLine), two-line \(twoLine) (14 locales × m/ft)")
        XCTAssertGreaterThan(twoLine, 0, "두 줄 배너가 하나도 없다 — 측정 전제가 바뀌었다")
    }

    /// 확인(탭)은 줄 나누기를 바꾸지 않는다 — 체크는 앞 글리프 자리에 그린다(줄 나누기 함수에 확인 입력이 없다).
    func testAcknowledgingSwapsTheGlyphAndNeverReflowsTheText() throws {
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        XCTAssertTrue(v.contains("static func lines(for text: String, iconWidth: CGFloat, measure: (String) -> CGFloat = DatumTopBannerLayout.measure) -> Lines {"),
                      "줄 나누기가 확인 여부를 입력으로 받는다 — 탭하면 글이 다시 흐를 수 있다")
        let body = try slice(v, from: "struct DatumTopBanner: View {", to: ".accessibilityLabel(Text(text))")
        XCTAssertTrue(body.contains("Image(systemName: acknowledged ? L.acknowledgedIcon : icon) .font(.system(size: L.iconSize, weight: .bold)) .frame(width: iconWidth, alignment: .leading) .padding(.leading, L.glyphInset)"),
                      "확인하면 앞 글리프가 체크로 바뀌지 않는다(또는 글리프 칸이 아니다)")
        XCTAssertEqual(L.acknowledgedIcon, "checkmark", "확인 표시가 종전 배너의 체크가 아니다")
        XCTAssertEqual(body.components(separatedBy: "checkmark").count - 1, 0, "체크를 줄 끝에 따로 붙인다 — 글이 다시 흐른다")
    }

    /// 정지 일시중지 지시는 클래식에서 유일한 안내다(정지 카드가 숨는다) — 카운트다운까지 전부 보인다. 영어는 시계 왼쪽 한 줄이다.
    func testThePausedSafetyStopInstructionKeepsItsCountdown() throws {
        for loc in locales {
            for unit in [DepthUnit.meters, .feet] {
                let token = AlarmDepthText.token(meters: DiveThresholds.safetyStopNominalDepth, unit: unit)
                let text = String(format: try value("alarm.safety_stop_return_fmt", loc), token, 2, 37)
                let lines = L.lines(for: text, iconWidth: ClassicTopBannerLayout.alarmIconWidth)
                XCTAssertTrue((lines.head + " " + lines.rest).contains("2:37"), "\(loc) \(unit): 카운트다운이 사라졌다")
                XCTAssertTrue((lines.head + " " + lines.rest).contains(token), "\(loc) \(unit): 복귀 수심이 사라졌다")
                XCTAssertFalse(lines.fallback, "\(loc) \(unit) '\(text)'")
            }
        }
        let en = L.lines(for: "RETURN TO 5M 2:37", iconWidth: ClassicTopBannerLayout.alarmIconWidth)
        XCTAssertEqual(en, L.Lines(head: "RETURN TO 5M 2:37", rest: "", fallback: false), "영어 정지 일시중지 지시가 한 줄이 아니다(캡처: 한 줄)")
    }

    /// 둘째 줄 안내가 남는다 — 치명 수심 한계의 행동 지시('REDUCE DEPTH · USE BACKUP')가 시계 아래 줄에 온다.
    func testTheSecondLineGuidanceIsKept() throws {
        for unit in [DepthUnit.meters, .feet] {
            let text = AlarmDepthText.resolve(try value("alarm.depth_sensor_limit", "en"), type: .depthLimit, unit: unit)
            let lines = L.lines(for: text, iconWidth: ClassicTopBannerLayout.alarmIconWidth)
            XCTAssertFalse(lines.rest.isEmpty, "\(unit): 치명 수심 한계가 한 줄이다 — 전제가 바뀌었다")
            XCTAssertTrue(lines.rest.contains("USE BACKUP"), "\(unit): 둘째 줄 안내가 사라졌다 — '\(lines.head)' / '\(lines.rest)'")
            XCTAssertTrue(lines.rest.contains("REDUCE DEPTH") || lines.head.contains("REDUCE DEPTH"))
        }
        // 한국어(오너 캡처 로케일) — 캡처와 같은 배치.
        let ko = AlarmDepthText.resolve(try value("alarm.depth_sensor_limit", "ko"), type: .depthLimit, unit: .meters)
        let koLines = L.lines(for: ko, iconWidth: ClassicTopBannerLayout.alarmIconWidth)
        XCTAssertEqual(koLines.rest, "백업 컴퓨터", "캡처로 확인한 한국어 배치가 달라졌다: '\(koLines.head)' / '\(koLines.rest)'")
    }

    // MARK: - 3. 상태색 · 점멸

    func testTheToneTableFollowsTheLevel() {
        XCTAssertEqual(rgb(DatumTopBannerTone.alarm(.critical)).r, rgb(DatumWatchPalette.critical).r)
        XCTAssertTrue(rgb(DatumTopBannerTone.alarm(.critical)) == rgb(DatumWatchPalette.critical), "치명 배너가 위험색이 아니다")
        XCTAssertTrue(rgb(DatumTopBannerTone.alarm(.warning)) == rgb(DatumWatchPalette.caution), "경고 배너가 주의색이 아니다")
        XCTAssertTrue(rgb(DatumTopBannerTone.alarm(.caution)) == rgb(DatumWatchPalette.caution))
        XCTAssertTrue(rgb(DatumTopBannerTone.battery(.critical)) == rgb(DatumWatchPalette.critical), "배터리 ≤ 5 %가 위험색이 아니다")
        XCTAssertTrue(rgb(DatumTopBannerTone.battery(.warning)) == rgb(DatumWatchPalette.caution))
        XCTAssertTrue(rgb(DatumTopBannerTone.battery(.caution)) == rgb(DatumWatchPalette.caution))
        XCTAssertTrue(rgb(DatumTopBannerTone.safetyStopIncomplete) == rgb(DatumWatchPalette.caution), "정지 미완료가 주의색이 아니다")
    }

    /// 점멸은 수심 숫자와 같은 펄스(최저 0.72)를 글자·글리프·헤어라인에 — 최저점에서도 상태색이 검정 위 3:1 이상이고, 가림막(검정)은
    ///   펄스 밖이라 뒤가 비치지 않는다.
    func testTheFlashTroughStaysReadableAndTheBackingNeverFlashes() throws {
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        let body = try slice(v, from: "struct DatumTopBanner: View {", to: ".accessibilityLabel(Text(text))")
        XCTAssertTrue(body.contains(".foregroundColor(color) .modifier(DatumAlarmPulse(active: flashing)) .background(alignment: .topLeading) { DatumTopBannerBackingShape("),
                      "펄스가 글자에만 걸리고 가림막이 그 밖(뒤)에 있어야 한다")
        XCTAssertTrue(body.contains(".fill(Color.black) }"), "가림막이 순수 검정이 아니다")
        XCTAssertTrue(body.contains("Rectangle() .fill(color) .frame(width: rule, height: L.ruleThickness)"), "헤어라인이 상태색이 아니다")
        XCTAssertEqual(body.components(separatedBy: ".opacity(").count - 1, 0, "펄스 밖에서 불투명도를 따로 낮춘다")
        let trough = C.alarmPulseOpacity(at: 0.75 / C.alarmPulseHz)   // sin = −1
        XCTAssertEqual(trough, C.blinkTroughOpacity, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(trough, 0.72)
        for (name, colour) in [("critical", DatumWatchPalette.critical), ("caution", DatumWatchPalette.caution)] {
            let c = contrastOnBlack(rgb(colour), alpha: trough)
            XCTAssertGreaterThanOrEqual(c, 3.0, "\(name): 배너 점멸 최저점 대비 \(c):1")
        }
    }

    /// 치명은 수심 숫자의 빨강·펄스와 짝이다 — 같은 빨강, 같은 순간(배너 레벨 critical → 숫자 경보 수준 2, 배너 점멸 = 숫자 펄스).
    ///   종전 클래식은 치명 때 수심 숫자가 사용자 색 그대로였고 배너(채운 띠)만 알렸다. Datum은 채운 띠를 빼는 대신 화면에서 가장 큰
    ///   요소(60pt 수심)가 빨강으로 숨 쉰다 — 보고서의 판단 근거를 여기서 고정한다.
    func testACriticalBannerIsPairedWithTheRedPulsingNumeral() throws {
        XCTAssertTrue(rgb(DatumTopBannerTone.alarm(.critical)) == rgb(DiveColors.v5AccentRed), "치명 배너와 수심 숫자의 빨강이 다르다")
        let main = compact(try source("watch Watch App/DiveMainView.swift"))
        // 3차 점검(158): 수심 숫자의 경보 수준 = max(배너 레벨, 수심 신호) — 배너 매핑은 scubaDepthAlarmLevelRaw 한 곳이고 펄스는 배너 점멸 그대로다.
        XCTAssertTrue(main.contains("alarmLevelRaw: scubaDepthAlarmLevelRaw, depthSignalRaw: isDiving ? scubaDepthSignal.rawValue : 0, alarmFlashing: (isDiving && alarmBanner.isFlashing) || sessionController.sensorLostHoldActive,"),
                      "수심 숫자의 경보 수준·펄스가 배너 레벨·점멸에서 오지 않는다")
        XCTAssertTrue(main.contains("let banner = alarmBanner.level == .critical ? 2 : (alarmBanner.level == .warning ? 1 : 0) return scubaDepthSignal.alarmLevelRaw(base: banner)"),
                      "수심 숫자의 경보 수준의 기본값이 배너 레벨이 아니다")
        XCTAssertTrue(main.contains("color: DatumTopBannerTone.alarm(level), flashing: alarmBanner.isFlashing, acknowledged: isAcknowledged)"),
                      "배너의 점멸이 수심 숫자와 같은 입력(alarmBanner.isFlashing)이 아니다")
        let screen = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let body = try slice(screen, from: "private var datumClassicBody: some View {", to: "private var legacyBody: some View {")
        XCTAssertTrue(body.contains("depthColor: v5DepthAlarmColor, depthFlashing: alarmFlashing,"))
    }

    // MARK: - 4. 채운 면 없음 · 배선

    func testTheBannerHasNoFilledTile() throws {
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        for forbidden in ["RoundedRectangle(", "Capsule(", "design: .rounded", ".minimumScaleFactor(", ".shadow(", ".cornerRadius(", "opacity(0."] {
            XCTAssertFalse(v.contains(forbidden), "Datum 배너에 \(forbidden)")
        }
        // 칠하는 곳은 둘뿐 — 상태색 헤어라인과 검정 가림막.
        let fills = v.components(separatedBy: ".fill(").dropFirst().map { String($0.prefix(12)) }
        XCTAssertEqual(fills.sorted(), ["Color.black)", "color) .fram"].sorted(), "칠하는 곳이 헤어라인과 가림막 밖에도 있다: \(fills)")
    }

    func testTheThreeClassicBannersUseTheDatumBannerUnderTheFlag() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(s.contains("private var datumClassicBanners: Bool { settingsManager.activeDisplayConfig.useLegacyDiveLayout && !classicClockNotchBanners }"),
                      "Datum 배너 판정이 시계 비킴 판정의 여집합(클래식 한정)이 아니다")
        XCTAssertTrue(s.contains("private var classicTopBannerStackTop: CGFloat { classicClockNotchBanners ? ClassicTopBannerLayout.stackTop : (datumClassicBanners ? DatumTopBannerLayout.headTop : 4) }"),
                      "Datum 배너 스택이 첫 줄 위끝(캔버스 좌표)에 놓이지 않는다")
        XCTAssertTrue(s.contains("private var classicTopBannerIgnoredEdges: Edge.Set { (classicClockNotchBanners || datumClassicBanners) ? .top : [] }"),
                      "두 클래식의 스택이 캔버스 세로 좌표(위 안전 영역 무시)가 아니다 — 좌우 무시는 Datum 배너 몸에서 한다")
        let alarm = try slice(s, from: "private var alarmBannerTappable: some View {", to: "private var classicClockNotchBanners: Bool {")
        XCTAssertTrue(alarm.contains("} else { DatumTopBanner(text: alarmBanner.message, icon: level == .critical ? \"exclamationmark.triangle.fill\" : \"exclamationmark.circle.fill\", iconWidth: ClassicTopBannerLayout.alarmIconWidth, color: DatumTopBannerTone.alarm(level), flashing: alarmBanner.isFlashing, acknowledged: isAcknowledged) }"),
                      "Datum 알람 배너가 종전 문구·글리프·점멸·확인 표시를 받지 않는다")
        XCTAssertTrue(alarm.contains("alarmEngine.acknowledgeCurrentAlarm()"), "탭 확인이 사라졌다")
        XCTAssertTrue(alarm.contains(".buttonStyle(.plain) .accessibilityLabel(Text(String(format: \"a11y.alarm_banner\".localized, alarmBanner.message)))"))
        let incomplete = try slice(s, from: "private var safetyStopIncompleteBanner: some View {", to: "private var v5TopAlarm: ActiveAlarm? {")
        XCTAssertTrue(incomplete.contains("} else { DatumTopBanner(text: \"alarm.safety_stop_incomplete\".localized, icon: \"exclamationmark.triangle.fill\", iconWidth: ClassicTopBannerLayout.alarmIconWidth, color: DatumTopBannerTone.safetyStopIncomplete) }"))
        let battery = try slice(s, from: "private var batteryWarningBanner: some View {", to: "private var datumReadyModel: DatumReadyModel {")
        XCTAssertTrue(battery.contains("} else { DatumTopBanner(text: title, icon: icon, iconWidth: ClassicTopBannerLayout.batteryIconWidth, color: DatumTopBannerTone.battery(batteryWarningLevel), flashing: batteryWarningLevel == .critical) }"))
        // 종전 채운 띠(Datum 경로에만 남아 있던 else)가 없다.
        for gone in ["safetyStopIncompleteStrip", ".background(Color.orange.opacity(0.92)) .clipShape(RoundedRectangle(cornerRadius: 10))",
                     ".background(color.opacity(0.9)) .cornerRadius(8)", ".cornerRadius(6) .padding(.horizontal, 6) .padding(.top, 2)"] {
            XCTAssertFalse(s.contains(gone), "종전 채운 띠가 남았다: \(gone)")
        }
        // 게이트는 종전 그대로다(무엇이 언제 뜨는지는 바꾸지 않는다).
        XCTAssertTrue(s.contains("if isDiving && alarmBanner.level >= .warning && !alarmBanner.message.isEmpty && settingsManager.activeDisplayConfig.useLegacyDiveLayout { alarmBannerTappable"))
        XCTAssertTrue(s.contains("if alarmEngine.safetyStop.showIncompleteBanner && settingsManager.activeDisplayConfig.useLegacyDiveLayout { safetyStopIncompleteBanner"))
        XCTAssertTrue(s.contains("if isDiving && showBatteryWarning && settingsManager.activeDisplayConfig.useLegacyDiveLayout { batteryWarningBanner"))
    }

    /// 배너 뷰가 측정한 그 기하로 그린다 — 폭 검사가 다른 뷰를 재는 일이 없게.
    func testTheBannerViewDrawsTheMeasuredGeometry() throws {
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        let body = try slice(v, from: "struct DatumTopBanner: View {", to: ".accessibilityLabel(Text(text))")
        XCTAssertTrue(body.contains("let lines = L.lines(for: text, iconWidth: iconWidth)"))
        XCTAssertTrue(body.contains("let font = Font.system(size: L.fontSize, weight: .heavy)"))
        XCTAssertTrue(v.contains("static let measuringFont: UIFont = UIFont.systemFont(ofSize: fontSize, weight: .heavy)"), "측정 글꼴이 뷰 글꼴과 다르다")
        XCTAssertTrue(body.contains(".frame(width: L.headBoxWidth, height: L.lineHeight, alignment: .leading)"), "첫 줄이 측정한 상자 밖으로 나갈 수 있다(시계 쪽)")
        XCTAssertTrue(body.contains("Text(lines.rest) .font(font) .lineLimit(L.restLineLimit) .fixedSize(horizontal: false, vertical: true) .frame(width: L.fullBoxWidth, alignment: .leading) .padding(.top, L.restGap)"),
                      "둘째 줄이 내용 폭 전체로 시계 아래 y 34에서 시작하지 않는다")
        XCTAssertTrue(body.contains(".padding(.top, L.ruleGap)"))
        XCTAssertTrue(body.contains(".frame(maxWidth: .infinity, alignment: .leading) .padding(.leading, L.canvasOriginX(screenWidth: screenWidth) + L.leftX) .ignoresSafeArea(edges: .horizontal) .accessibilityElement(children: .ignore)"),
                      "배너 왼쪽 끝이 화면 x 0에서 잰 Datum 캔버스 격자(x 8)가 아니다 — 좌우 안전 영역을 배너가 스스로 무시해야 한다")
        XCTAssertTrue(v.contains("let l = ClassicTopBannerLayout.split(text, headWidth: headTextWidth(iconWidth: iconWidth) - 1, measure: measure)"), "155 수정의 줄 나누기를 쓰지 않는다")
        XCTAssertEqual(L.canvasOriginX(screenWidth: 205), 0)
        XCTAssertEqual(L.canvasOriginX(screenWidth: 211), 3, "울트라 3 캔버스 원점이 캡처 실측(헤어라인 x 11 = 3 + 8)과 다르다")
    }

    // MARK: - 5. 치명 배터리 · 같은 스택의 토스트 (2.2 리뷰)

    /// 치명 배터리(≤ 5 %) 배너는 점멸한다 — 채운 빨간 띠를 뺀 뒤 이 배너를 눈에 띄게 할 것이 달리 없다: 배터리는 엔진 알람이 아니라 수심
    ///   숫자의 경보 수준(alarmBanner에서만 온다)이 오르지 않고, 클래식은 'BATT n%' 칩을 그리지 않으며(batteryCriticalShown·칩 게이트가
    ///   V5 한정), 워터락 중에는 페이지 3의 빨간 배터리 값에 갈 수 없다. 주의(10·20 %)는 점멸하지 않는다. 점멸 최저점의 가독성은
    ///   testTheFlashTroughStaysReadableAndTheBackingNeverFlashes(위험색 3.71:1)가 잰다.
    func testTheCriticalBatteryBannerPulsesBecauseNothingElseTurnsRed() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let battery = try slice(s, from: "private var batteryWarningBanner: some View {", to: "private var datumReadyModel: DatumReadyModel {")
        XCTAssertTrue(battery.contains("color: DatumTopBannerTone.battery(batteryWarningLevel), flashing: batteryWarningLevel == .critical)"),
                      "치명 배터리 배너가 점멸하지 않는다 — 채운 띠 없이 정적인 10pt 글자와 1pt 헤어라인뿐이다")
        // 전제: 수심 숫자의 경보 수준과 펄스는 알람 배너에서만 온다(배터리는 거기 없다) — 바뀌면 이 판단을 다시 한다.
        XCTAssertTrue(s.contains("alarmLevelRaw: scubaDepthAlarmLevelRaw, depthSignalRaw: isDiving ? scubaDepthSignal.rawValue : 0, alarmFlashing: (isDiving && alarmBanner.isFlashing) || sessionController.sensorLostHoldActive,"))
        XCTAssertTrue(s.contains("let banner = alarmBanner.level == .critical ? 2 : (alarmBanner.level == .warning ? 1 : 0) return scubaDepthSignal.alarmLevelRaw(base: banner)"))
        // 전제: 클래식은 배터리를 원인 칩으로 그리지 않는다(칩 판정의 배터리 치명 입력이 V5 한정이고, 클래식 게이트가 .battery를 걸러낸다).
        XCTAssertTrue(s.contains("batteryCriticalShown: !settingsManager.activeDisplayConfig.useLegacyDiveLayout && showBatteryWarning && batteryWarningLevel == .critical,"))
        XCTAssertTrue(s.contains("if settingsManager.activeDisplayConfig.useLegacyDiveLayout, kind != .sensorLostHold, kind != .sensorDelay, kind != .cnsCaution, kind != .actionableWarning,"),
                      "클래식 칩 게이트가 바뀌었다 — 배터리가 칩으로도 보이면 이 점멸의 근거를 다시 본다")
        // 점멸은 배너 자체의 펄스(글자·글리프·헤어라인)로 — 수심 숫자와 같은 DatumAlarmPulse.
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        XCTAssertTrue(v.contains(".modifier(DatumAlarmPulse(active: flashing))"))
    }

    /// 같은 스택의 토스트(차단 사유)와 HealthKit 사전 안내는 Datum 클래식에서도 종전 자리다 — 위끝 y 20(Datum OFF와 같다), 좌우 여백 4
    ///   (좌우 안전 영역 안). 스택의 y 17과 좌우 여백 0은 Datum 배너의 것이고, 좌우 안전 영역은 배너가 제 몸에서 무시한다. 첫 판은 스택 전체를
    ///   캔버스 좌표로 옮겨 두 타일이 3pt 더 시계 영역으로 올라가고 좌우로 넓어졌다(울트라 3 캡처: 이제 Datum과 Datum OFF의 HealthKit 안내
    ///   타일 경계가 픽셀 단위로 같다 — x 6..204.5, y 20..48.5).
    func testTheToastsKeepTheirFormerPlaceInTheDatumClassic() throws {
        XCTAssertEqual(L.headTop + L.toastTopCompensation, ClassicTopBannerLayout.stackTop, "토스트 위끝이 종전(y 20)이 아니다")
        XCTAssertEqual(L.toastTopCompensation, 3)
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(s.contains("private var classicTopBannerStackHorizontalPadding: CGFloat { datumClassicBanners ? 0 : ClassicTopBannerLayout.stackHorizontalPadding }"),
                      "Datum 클래식 스택의 좌우 여백이 0이 아니다 — 배너가 안전 영역 경계에 닿지 않아 좌우 무시가 먹지 않는다")
        XCTAssertTrue(s.contains(".padding(.top, classicTopBannerStackTop) .padding(.horizontal, classicTopBannerStackHorizontalPadding) .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) .ignoresSafeArea(edges: classicTopBannerIgnoredEdges) }"))
        XCTAssertFalse(s.contains("[.top, .horizontal]"), "스택이 다시 좌우 안전 영역을 무시한다 — 토스트가 넓어진다")
        // 두 타일 모두 제 자리를 되돌린다 — 채운 타일의 clipShape 바로 뒤.
        XCTAssertEqual(s.components(separatedBy: ".clipShape(RoundedRectangle(cornerRadius: 8)) .modifier(DatumClassicToastPlacement(active: datumClassicBanners)) .transition(.move(edge: .top).combined(with: .opacity))").count - 1, 2,
                       "차단 사유 토스트와 HealthKit 안내 둘 다 종전 자리를 되돌리지 않는다")
        let v = compact(try source("watch Watch App/Components/Datum/DatumTopBanner.swift"))
        XCTAssertTrue(v.contains("content .padding(.horizontal, active ? ClassicTopBannerLayout.stackHorizontalPadding : 0) .padding(.top, active ? DatumTopBannerLayout.toastTopCompensation : 0)"),
                      "토스트 수식어가 종전 좌우 여백(4)과 위 3pt를 되돌리지 않는다(또는 Datum 밖에서도 움직인다)")
        XCTAssertTrue(v.contains(".ignoresSafeArea(edges: .horizontal)"), "배너가 좌우 안전 영역을 스스로 무시하지 않는다")
    }
}
