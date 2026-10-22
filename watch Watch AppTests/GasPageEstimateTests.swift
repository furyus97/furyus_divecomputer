//
//  GasPageEstimateTests.swift
//  watch Watch AppTests
//
//  2.2 (오너 결정 2026-09-27 §2·§4) — GTR은 하단 바에서 빠지고 가스 페이지(크라운 페이지 4)에만 남는다.
//  그 대신 가스 페이지가 GTR을 **추정치로** 분명히 말해야 한다:
//   1. 판독부 라벨 줄이 `EST` 코드로 시작한다(GAS TIME 앞). 값의 '~'는 포화 표기 '>99'에 없으므로 라벨이 그 몫을 진다.
//   2. `EST` + 로컬라이즈 라벨 + `min`이 14개 로케일에서 136pt에 축소 없이 든다 — 워치 런타임 UIFont로 잰다(em 근사 금지).
//   3. 값은 GasDisplay.valueText(단일 소스, '>99')이고, 'SPG로 확인' 하단 고지는 남아 있다.
//   4. VoiceOver는 GTR을 복수형 문장으로 '추정 · SPG 확인'과 함께, 클램프 전 실제 분으로 읽는다.
//   5. (lane watchui 리뷰 minor) 알람 원인 칩이 라벨 줄을 차지해도 `EST`는 칩 뒤에 남는다 — 칩은 오래 떠 있을 수 있고
//      그동안 값은 '>99'('~' 없음)일 수 있다. 칩은 히어로 라벨 줄(102pt)만큼의 폭을 그대로 받는다.
//
//  watchOS: @MainActor 객체를 만드는 테스트는 async. test… 메서드는 매개변수를 갖지 않는다(#filePath는 헬퍼에만).
//

import SwiftUI
import UIKit
import XCTest
@testable import watch_Watch_App

final class GasPageEstimateTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 뺀 한 줄 소스 — 계약 검사가 주석 속 인용을 코드로 착각하지 않게.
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

    private func localized(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음")
        return ""
    }

    private func width(_ s: String, size: CGFloat, weight: UIFont.Weight) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width)
    }

    // MARK: - 1·3. 라벨 줄과 값의 배선

    func testTheGTRReadoutLabelLeadsWithTheEstimateCode() throws {
        let src = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        let row = try slice(src, from: "HStack(alignment: .firstTextBaseline, spacing: V5TankReadout.spacing) {",
                            to: "Text(est.map { GasDisplay.valueText($0.gasTimeRemainingMin) }")
        let gtr = try slice(row, from: "} else if est != nil {", to: "} else {")
        let code = try XCTUnwrap(gtr.range(of: "Text(V5TankReadout.estimateCode)"), "GTR 라벨 줄에 EST 코드가 없다")
        let label = try XCTUnwrap(gtr.range(of: "Text(\"label.gas_est_time\".localized)"), "GTR 라벨이 없다")
        XCTAssertLessThan(code.lowerBound, label.lowerBound, "EST 코드는 GAS TIME 앞에 온다 — 먼저 읽히는 말이 '추정'이다")
        XCTAssertFalse(gtr.contains("minimumScaleFactor"), "GTR 라벨 줄이 축소된다 — 폭은 이 테스트의 실측이 보장한다")
        XCTAssertEqual(gtr.components(separatedBy: ".lineLimit(1) .fixedSize()").count - 1, 3, "세 조각 모두 한 줄 고정")
        XCTAssertEqual(V5TankReadout.estimateCode, "EST", "밴드 2의 'EST bar'와 같은 코드여야 한다")
        // 값은 GasDisplay 단일 소스('>99' 포화) — 페이지가 자체 포화 표기를 만들지 않는다.
        XCTAssertTrue(src.contains("Text(est.map { GasDisplay.valueText($0.gasTimeRemainingMin) } ?? \"\\(Int(tankConfig.startBar))\")"))
        // 트랜스미터가 없다는 고지는 이 화면이 존재하기 위한 조건이다(CLAUDE.md) — 그대로 남는다.
        XCTAssertTrue(src.contains("Text(est != nil ? \"label.gas_est_verify\".localized : \"label.tank_no_transmitter\".localized)"),
                      "가스 페이지의 'SPG로 확인' 고지가 사라졌다")
    }

    // MARK: - 2. 폭 (워치 런타임 UIFont)

    func testTheEstimateLabelRowFitsInEveryLocaleWithoutShrinking() throws {
        let code = width(V5TankReadout.estimateCode, size: V5TankReadout.labelSize, weight: .heavy)
        let unit = width("min", size: V5TankReadout.unitSize, weight: .bold)
        var worst: (CGFloat, String) = (0, "")
        for loc in locales {
            let label = try localized("label.gas_est_time", loc)
            let total = code + V5TankReadout.spacing + width(label, size: V5TankReadout.labelSize, weight: .heavy)
                + V5TankReadout.spacing + unit
            if total > worst.0 { worst = (total, "\(loc) '\(label)'") }
            XCTAssertLessThanOrEqual(total, V5TankReadout.width,
                                     "\(loc) 'EST \(label) min' = \(total)pt > \(V5TankReadout.width)pt — 잘리거나 시계 쪽으로 넘친다")
        }
        XCTAssertGreaterThan(worst.0, 40, "측정이 아무것도 재지 않았다")
        XCTAssertGreaterThanOrEqual(V5TankReadout.labelSize, 8, "8pt 하한")
        XCTAssertLessThanOrEqual(12 + V5TankReadout.width, 148, "라벨 줄이 x 148(시스템 시계·산소 노출 칸 헤어라인)을 넘는다")
        print("GAS-PAGE worst EST row \(worst.0)pt at \(worst.1)")
    }

    // MARK: - 5. 알람 칩이 떠 있어도 추정 표식은 남는다 (lane watchui 리뷰 minor)

    func testTheEstimateCodeStaysBesideAnAlarmChip() throws {
        let src = compact(try source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        let row = try slice(src, from: "HStack(alignment: .firstTextBaseline, spacing: V5TankReadout.spacing) {",
                            to: "Text(est.map { GasDisplay.valueText($0.gasTimeRemainingMin) }")
        let chip = try slice(row, from: "if let code = alarmCauseCode {", to: "} else if est != nil {")
        XCTAssertTrue(chip.contains("v5Flashing(v5AlarmCauseChip(code)) if est != nil { Text(V5TankReadout.estimateCode)"),
                      "알람 칩이 라벨 줄을 차지하면 EST가 사라진다 — '>99'가 추정 표식 없이 남는다")
        XCTAssertTrue(chip.contains(".font(.system(size: V5TankReadout.labelSize, weight: .heavy))"))
        XCTAssertTrue(chip.contains(".lineLimit(1) .fixedSize()"), "칩 옆 EST가 줄거나 잘릴 수 있다")
        XCTAssertFalse(chip.contains("minimumScaleFactor"))

        // 폭: 칩 뒤에 EST를 붙여도 칩은 히어로 라벨 줄만큼의 폭을 받는다 — 히어로에 드는 칩(그 폭이 칩의 예산)은 여기서 더 줄지 않는다.
        let hero = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let heroRow = try slice(hero, from: "private var v5ReferenceDepthReadout: some View {", to: "if alarmFlashing {")
        XCTAssertTrue(heroRow.contains(".frame(width: \(Int(V5TankReadout.heroChipRowWidth)), alignment: .leading)"),
                      "히어로 라벨 줄 폭이 V5TankReadout.heroChipRowWidth와 다르다 — 이 폭 검사의 전제가 깨졌다")
        let est = width(V5TankReadout.estimateCode, size: V5TankReadout.labelSize, weight: .heavy)
        let chipRoom = V5TankReadout.width - V5TankReadout.spacing - est
        XCTAssertGreaterThanOrEqual(chipRoom, V5TankReadout.heroChipRowWidth,
                                    "칩 뒤 EST(\(est)pt) 때문에 칩 자리 \(chipRoom)pt가 히어로(\(V5TankReadout.heroChipRowWidth)pt)보다 좁다")
        print("GAS-PAGE chip room beside EST \(chipRoom)pt (EST \(est)pt)")
    }

    /// 실제 그림으로도: 같은 칩이 떠 있을 때, 추정이 있으면(다이빙 중 GTR '>99') 라벨 줄에 칩 말고도 글자(EST)가 더 그려진다.
    ///   추정이 없을 때(다이빙 전)는 칩만 있다 — 두 그림의 라벨 줄 띠(x 12~148, y 20~42)에서 켜진 픽셀 수를 비교한다.
    func testTheEstimateCodeIsRenderedWhileAnAlarmChipOwnsTheLabelRow() async throws {
        try await MainActor.run {
            let long = GasEstimator.Estimate(remainingBar: 190, consumedBar: 10, gasTimeRemainingMin: 140, belowReserve: false)
            XCTAssertEqual(GasDisplay.valueText(long.gasTimeRemainingMin), ">99", "사례의 값이 '~' 없는 포화 표기가 아니다")
            for code in ["BATT 12%", AlarmCauseChipPolicy.cnsCode, AlarmCauseChipPolicy.sensorDelayCode] {
                let withEstimate = try litPixelsInLabelRow(screen(estimate: long, alarmCode: code).v5SwipeCardTank)
                let chipOnly = try litPixelsInLabelRow(screen(estimate: nil, alarmCode: code).v5SwipeCardTank)
                XCTAssertGreaterThan(chipOnly, 50, "\(code): 칩을 그리지 못했다 — 측정 띠가 라벨 줄이 아니다")
                XCTAssertGreaterThan(withEstimate, chipOnly + 30,
                                     "\(code): 칩이 떠 있는 동안 '>99' 옆 라벨 줄에 EST가 그려지지 않는다 (\(withEstimate) vs 칩만 \(chipOnly))")
            }
        }
    }

    @MainActor
    private func litPixelsInLabelRow<V: View>(_ view: V) throws -> Int {
        let scale: CGFloat = 2
        let renderer = ImageRenderer(content: view.frame(width: 205, height: 251))
        renderer.scale = scale
        let image = try XCTUnwrap(renderer.cgImage, "가스 페이지를 그리지 못했다")
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)
        // 비트맵 메모리의 0행은 그림의 맨 위다.
        var lit = 0
        for y in Int(20 * scale)..<min(h, Int(42 * scale)) {
            for x in Int(12 * scale)..<min(w, Int(148 * scale)) {
                let i = (y * w + x) * 4
                if max(data[i], data[i + 1], data[i + 2]) > 60 { lit += 1 }
            }
        }
        return lit
    }

    // MARK: - 4. VoiceOver

    @MainActor
    private func screen(estimate: GasEstimator.Estimate?, alarmCode: String? = nil) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: "18.5",
            maxDepth: 24.3,
            ascentRateDisplay: 0,
            ndl: 32,
            ndlBlinking: false,
            diveTime: "12:34",
            avgDepth: 14.2,
            tempDisplay: 24,
            tankConfig: TankConfig(),
            gasEstimate: estimate,
            heading: 0,
            gfLow: 0.4,
            gfHigh: 0.8,
            isDiving: true,
            decoRequired: false,
            heartRate: 96,
            batteryLevel: 0.8,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: .constant(0),
            displayConfig: .default,
            depthMeters: 18.5,
            compassManager: CompassManager()
        )
        s.alarmCauseCode = alarmCode
        return s
    }

    func testVoiceOverReadsTheGTRAsAnEstimateWithTheUnclampedMinutes() async {
        await MainActor.run {
            let long = GasEstimator.Estimate(remainingBar: 190, consumedBar: 10, gasTimeRemainingMin: 140, belowReserve: false)
            let label = screen(estimate: long).v5TankReadoutA11yLabel
            XCTAssertEqual(label, String(format: "a11y.bar.gtr_minutes".localized, locale: .current, 140),
                           "VoiceOver가 GTR 복수형 문장(추정 · SPG 확인)을 읽지 않는다")
            XCTAssertTrue(label.contains("140"), "화면의 '>99'가 아니라 클램프 전 실제 분을 읽어야 한다")
            XCTAssertFalse(label.contains(">99") || label.contains("~"), "기호를 읽는다: \(label)")

            let stopped = GasEstimator.Estimate(remainingBar: 190, consumedBar: 10, gasTimeRemainingMin: -1, belowReserve: false)
            XCTAssertEqual(screen(estimate: stopped).v5TankReadoutA11yLabel, "a11y.bar.gtr_unavailable".localized)

            let before = screen(estimate: nil).v5TankReadoutA11yLabel
            XCTAssertTrue(before.hasPrefix("label.tank_start".localized), "다이빙 전에는 설정 시작 압력을 읽는다: \(before)")
            XCTAssertTrue(before.hasSuffix("bar"))

            let alarmed = screen(estimate: long, alarmCode: "ASCENT").v5TankReadoutA11yLabel
            XCTAssertTrue(alarmed.hasPrefix("ASCENT, "), "라벨 줄을 대신한 알람 칩 코드를 먼저 읽지 않는다: \(alarmed)")
        }
        let src = compact(try! source("watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift"))
        XCTAssertTrue(src.contains(".accessibilityElement(children: .ignore) .accessibilityLabel(Text(v5TankReadoutA11yLabel))"),
                      "판독부가 VoiceOver 문장을 쓰지 않는다(기호 '~42'·'>99'를 그대로 읽는 .combine으로 돌아갔다)")
    }
}
