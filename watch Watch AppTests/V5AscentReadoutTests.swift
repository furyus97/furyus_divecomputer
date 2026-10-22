//
//  V5AscentReadoutTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 워치 디자인 점검) — 상승 속도 판독값의 두 결함을 고정한다. 둘 다 시뮬레이터에서 재현했다.
//
//   1. 수심이 멈추면(수면의 0.0 m 등) 화면 자체 계산값이 마지막 값에 고정돼, 멈춘 다이버에게 0이 아닌 속도·화살표·
//      경고색이 다이브가 끝날 때까지 남았다(재현: 수면 0 m에서 2분 넘게 `340 m/min ↑` 빨강).
//   2. 3자리 값에서 글자가 잘렸다 — 피트는 100 ft/min(= 30.5 m/min)부터다. 히어로는 단위가 `ft/m…`,
//      정보 리스트는 **값이 `1…`**(재현: 118 ft/min).
//
//  폭 계약은 FreediveCompactLabelTests와 같은 방식 — 워치 런타임의 UIFont로 실제 조판 폭을 잰다(em 근사 금지).
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class V5AscentReadoutTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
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

    private func width(_ s: String, size: CGFloat, weight: UIFont.Weight) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width
    }

    // MARK: - 1. 출처: 멈춘 다이버에게는 0

    func testEngineRateWinsWheneverItIsNonZero() {
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: -0.3, localMps: -5.7, localAgeSec: 0.1), -0.3)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0.2, localMps: -5.7, localAgeSec: 100), 0.2)
    }

    /// 핵심: 엔진이 0이고 화면 자체 계산값이 오래됐으면 0이다 — 수면에서 마지막 상승 속도가 계속 표시되던 결함.
    func testAStaleLocalFallbackReadsAsZero() {
        let limit = V5AscentReadout.localFallbackMaxAgeSec
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -5.7, localAgeSec: limit + 0.01), 0,
                       "수심이 멈춘 뒤에도 마지막 상승 속도가 남는다")
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -5.7, localAgeSec: 150), 0)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0.005, localMps: 0.4, localAgeSec: 30), 0,
                       "엔진의 ~0(|v| ≤ 0.01)도 같은 경로다")
    }

    /// 신선한 폴백은 그대로 쓴다(디버그·엔진 데드밴드에서 화살표 유지라는 원래 목적). 경계는 포함.
    func testAFreshLocalFallbackIsStillUsed() {
        let limit = V5AscentReadout.localFallbackMaxAgeSec
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -0.2, localAgeSec: 0.1), -0.2)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: 0.3, localAgeSec: limit), 0.3)
        XCTAssertLessThanOrEqual(limit, 3.0, "폴백의 수명이 길어지면 멈춘 뒤에도 그만큼 화살표가 남는다")
    }

    /// 시계가 되감겼거나(음수) 계산이 깨졌으면(NaN) 신선하다고 볼 근거가 없다.
    // 계단 수심(엔진이 측정 쌍의 속도를 쓰는 구간)에서는 화면이 그린 수심의 변화로 속도를 만들지 않는다 — 그린 수심은 배달마다
    // 계단으로 움직여, 신선한 폴백이 그 계단을 속도로 읽는다. 엔진 값이 있으면 그대로다.
    func testNoLocalFallbackOnASparseStaircase() throws {
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -0.5, localAgeSec: 0.1, localAllowed: false), 0,
                       "계단 수심에서 화면 수심의 계단을 상승속도로 읽었다")
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: -0.12, localMps: -0.5, localAgeSec: 0.1, localAllowed: false), -0.12)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -0.5, localAgeSec: 0.1, localAllowed: true), -0.5)
        let s = SourceContractText.compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(s.components(separatedBy: "localAscentFallbackAllowed: sensorManager.sparseDepthRateMps == nil").count - 1, 2,
                       "본 화면과 AOD가 같은 규칙(계단 수심이면 폴백 없음)으로 화면에 넘기지 않는다")
    }

    func testABrokenAgeIsNotFresh() {
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -0.2, localAgeSec: -1), 0)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: -0.2, localAgeSec: .nan), 0)
    }

    // MARK: - 1b. 화면이 그린 수심에서 만드는 자체 속도 (LocalRate)

    // 그린 수심이 5 s 넘게 멈췄다 움직이면 그 사이의 변화는 속도가 아니다 — 기준을 다시 잡으면서 낡은 속도도 버린다.
    // 기준 시각만 다시 찍으면 방금 찍은 시각 때문에 낡은 값이 신선해 보여 effectiveRateMps가 엔진 ~0 위에 그대로 그린다.
    func testALocalRateDropsItsStaleValueWhenTheDrawnDepthFreezesForMoreThanFiveSeconds() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var local = V5AscentReadout.LocalRate(at: t0)
        local.note(depth: 20, at: t0)                                  // 기준을 잡는다(첫 값)
        local.note(depth: 20.5, at: t0.addingTimeInterval(1))          // 하강 0.5 m/s → EMA 0.25
        XCTAssertEqual(local.rateMps, 0.25, accuracy: 1e-12)
        local.note(depth: 21.5, at: t0.addingTimeInterval(2))          // 1 m/s → 0.625
        XCTAssertEqual(local.rateMps, 0.625, accuracy: 1e-12)
        // 6 s 멈췄다가 움직인다 — 기준만 다시 잡고 속도는 0에서 다시 시작한다.
        local.note(depth: 18, at: t0.addingTimeInterval(8))
        XCTAssertEqual(local.rateMps, 0, accuracy: 1e-12, "5 s 넘게 멈췄다 움직인 뒤에도 낡은 속도가 신선해 보인다")
        XCTAssertEqual(local.age(at: t0.addingTimeInterval(8)), 0, accuracy: 1e-12)
        XCTAssertEqual(V5AscentReadout.effectiveRateMps(engineMps: 0, localMps: local.rateMps, localAgeSec: local.age(at: t0.addingTimeInterval(8))), 0)
        // 그 뒤 정상적으로 이어진다.
        local.note(depth: 17.8, at: t0.addingTimeInterval(9))
        XCTAssertEqual(local.rateMps, -0.1, accuracy: 1e-12)
        // 너무 짧은 간격(< 0.1 s)은 갱신하지 않는다.
        local.note(depth: 10, at: t0.addingTimeInterval(9.05))
        XCTAssertEqual(local.rateMps, -0.1, accuracy: 1e-12)
        XCTAssertEqual(local.previousDepth, 17.8, accuracy: 1e-12)
    }

    // 속도를 그릴 수 없는 동안(계단 수심의 측정 속도 · '--')의 변화는 배우지 않는다 — 엔진이 일부러 읽지 않은 HK → CM 전환의 계단을 필터가
    // 따라가는 변화다. 배웠다면 창이 끝난 첫 틱들에 엔진 ~0 위로 그 꼬리가 상승 화살표·경고색으로 그려진다.
    func testALocalRateDoesNotLearnWhileTheRateCannotBeShown() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var local = V5AscentReadout.LocalRate(at: t0)
        local.note(depth: 8, at: t0)
        local.note(depth: 7.9, at: t0.addingTimeInterval(1))
        XCTAssertEqual(local.rateMps, -0.05, accuracy: 1e-12)
        // 엔진이 속도를 모른다고 하는 동안 그린 수심이 계단을 따라간다(7.9 → 6.6 → 6.4): 배우지 않고 기준과 속도를 다시 잡는다.
        local.note(depth: 6.6, at: t0.addingTimeInterval(2), allowed: false)
        XCTAssertEqual(local.rateMps, 0, accuracy: 1e-12, "못 그리는 틱의 계단이 자체 속도에 남았다")
        local.note(depth: 6.4, at: t0.addingTimeInterval(3), allowed: false)
        XCTAssertEqual(local.rateMps, 0, accuracy: 1e-12)
        XCTAssertEqual(local.previousDepth, 6.4, accuracy: 1e-12)
        // 그릴 수 있게 되면 그 틱의 변화부터 배운다(옛 계단은 섞이지 않는다).
        local.note(depth: 6.3, at: t0.addingTimeInterval(4), allowed: true)
        XCTAssertEqual(local.rateMps, -0.05, accuracy: 1e-12)
    }

    func testTheScreenKeepsItsLocalRateInOnePureStateAndSkipsNothing() throws {
        let s = SourceContractText.compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(s.contains("@State private var v5LocalAscent = V5AscentReadout.LocalRate()"), "화면의 자체 속도가 순수 상태가 아니다")
        XCTAssertTrue(s.contains(".onChange(of: depthMeters) { oldValue, newValue in v5LocalAscent.note(depth: newValue, at: Date(), allowed: localAscentFallbackAllowed && !ascentReadoutUnavailable) }"),
                      "그린 수심이 바뀔 때 순수 상태를 갱신하지 않거나, 속도를 그릴 수 없는 동안(계단 수심·'--')에도 배운다")
        XCTAssertFalse(s.contains("v5LocalAscentRateMps"))
        XCTAssertFalse(s.contains("v5PrevDepthAt"))
    }

    // MARK: - 2. 표시값과 글자 크기 단계

    func testDisplayValueIsARoundedMagnitudeSaturatingAtThreeDigits() {
        XCTAssertEqual(V5AscentReadout.displayInt(-35.6), 36)
        XCTAssertEqual(V5AscentReadout.displayInt(8.4), 8)
        XCTAssertEqual(V5AscentReadout.displayInt(-118.1), 118)
        XCTAssertEqual(V5AscentReadout.displayInt(-1122), 999, "4자리는 폭 예산 밖이다 — 1000 ft/min은 사람이 낼 수 없는 속도")
        XCTAssertEqual(V5AscentReadout.displayInt(.nan), 0)
        XCTAssertEqual(V5AscentReadout.displayInt(-.infinity), 0)
    }

    /// 2자리까지는 시안 크기 그대로(평소 화면은 바뀌지 않는다), 3자리에서만 한 단계 내려간다. 8pt 아래로는 가지 않는다.
    func testTypeSizesStepDownOnlyAtThreeDigits() {
        for text in ["0", "9", "36", "99", "--"] {
            XCTAssertEqual(V5AscentReadout.heroFit(valueText: text), .init(value: 17, unit: 9, arrow: 15), text)
            XCTAssertEqual(V5AscentReadout.listFit(valueText: text), .init(value: 22, unit: 9, arrow: 14), text)
        }
        for text in ["100", "118", "999"] {
            let h = V5AscentReadout.heroFit(valueText: text), l = V5AscentReadout.listFit(valueText: text)
            XCTAssertLessThan(h.value, 17); XCTAssertLessThan(l.value, 22)
            for size in [h.value, h.unit, h.arrow, l.value, l.unit, l.arrow] {
                XCTAssertGreaterThanOrEqual(size, 8, "\(text): 8pt 미만은 마스크 너머로 읽히지 않는다")
            }
        }
    }

    /// 폭 계약(같은 자로 재는 **상대** 비교): 3자리 단계의 최악값은 시안의 2자리 배치(`99` + 같은 단위)보다 넓지 않다.
    ///
    /// 시안 2자리 배치가 칸에 들어간다는 것은 캡처로 확인된 사실이다(`36 m/min ↑`의 오른쪽 끝이 콘텐츠 상자 끝과 일치).
    /// 절대 예산(66pt 등)과 직접 비교하지 않는 이유: UIFont 조판 폭과 SF Symbol 화살표 폭을 더한 값은 실제 렌더보다
    /// 약 6pt 크게 나온다(실측 64.2pt vs 계산 70.5pt) — 첫 판의 절대 비교는 멀쩡한 시안 배치까지 실패로 판정했다.
    /// 같은 자로 두 배치를 재면 그 오차는 상쇄된다.
    func testTheThreeDigitTierIsNoWiderThanTheBoardLayout() {
        func total(_ value: String, _ unit: String, _ fit: V5AscentReadout.Fit, spacing: CGFloat) -> CGFloat {
            width(value, size: fit.value, weight: .regular) + spacing + width(unit, size: fit.unit, weight: .medium) + spacing + fit.arrow
        }
        for unit in ["m/min", "ft/min"] {
            let heroBoard = total("99", unit, V5AscentReadout.heroFit(valueText: "99"), spacing: 3)
            let listBoard = total("99", unit, V5AscentReadout.listFit(valueText: "99"), spacing: 4)
            for value in ["100", "118", "888", "999"] {
                let hero = total(value, unit, V5AscentReadout.heroFit(valueText: value), spacing: 3)
                XCTAssertLessThanOrEqual(hero, heroBoard + 0.5, "히어로 \(value) \(unit): \(hero)pt > 시안 2자리 \(heroBoard)pt")
                // 리스트는 시안 2자리 배치에 여유가 있다: 캡처 실측에서 `36 m/min ↑`의 오른쪽 끝은 x 183.2, 행 헤어라인 끝은
                //   x 188.0 — 4.8pt가 남는다. 3자리 단계는 그 여유 안(+2pt)까지 허용한다(숫자를 필요 이상으로 줄이지 않는다).
                let list = total(value, unit, V5AscentReadout.listFit(valueText: value), spacing: 4)
                XCTAssertLessThanOrEqual(list, listBoard + 2.0, "리스트 \(value) \(unit): \(list)pt > 시안 2자리 \(listBoard)pt + 여유")
            }
        }
    }

    // MARK: - 배선 (소스)

    func testTheScreenRoutesEveryAscentReadoutThroughTheHelper() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(s.contains("V5AscentReadout.effectiveRateMps(engineMps: ascentRateMps, localMps: v5LocalAscent.rateMps, localAgeSec: v5LocalAscent.age(at: Date()), localAllowed: localAscentFallbackAllowed)"),
                      "표시용 상승 속도가 신선도 검사·계단 수심 차단을 거치지 않는다")
        XCTAssertFalse(s.contains("abs(ascentRateMps) > 0.01 ? ascentRateMps : v5LocalAscent.rateMps"), "옛 무조건 폴백이 돌아왔다")
        XCTAssertFalse(s.contains("Int(abs(v5AscentDisplayValue).rounded())"), "999 포화를 거치지 않는 표시값이 남아 있다")
        // 3차 점검(158): 안전정지 카드의 ASC도 공용 텍스트(v5AscentReferenceValueText — '--' 포함)를 거친다 — 날 displayInt는 그 한 곳뿐이다.
        XCTAssertEqual(s.components(separatedBy: "V5AscentReadout.displayInt(v5AscentDisplayValue)").count - 1, 1,
                       "히어로·리스트·안전정지 카드 공용 텍스트 한 곳")
        XCTAssertTrue(s.contains("Text(v5AscentReferenceValueText) .font(.system(size: 13, weight: .heavy, design: .monospaced))"),
                      "안전정지 카드의 ASC가 공용 텍스트를 거치지 않는다")
    }

    /// 값은 fixedSize — 폭이 모자라도 줄거나 잘리는 것은 숫자가 아니다. '--'이면 화살표도 없다.
    func testTheValueIsNeverTheElementThatGivesWay() throws {
        let s = compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        let hero = try slice(s, from: "private var v5ReferenceAscRate: some View {", to: ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)")
        XCTAssertTrue(hero.contains("let fit = V5AscentReadout.heroFit(valueText: v5AscentReferenceValueText)"))
        XCTAssertTrue(hero.contains("Text(v5AscentReferenceValueText) .font(.system(size: fit.value, weight: .regular))"))
        XCTAssertTrue(hero.contains(".lineLimit(1) .fixedSize() .layoutPriority(2)"))
        XCTAssertFalse(hero.contains("minimumScaleFactor"), "히어로 상승 속도 칸에 축소가 돌아왔다 — 어느 글자를 줄일지는 SwiftUI가 정한다")
        XCTAssertTrue(s.contains("fit: V5AscentReadout.listFit(valueText: v5AscentReferenceValueText)"), "리스트 행이 자릿수 단계를 받지 않는다")
        let sym = try slice(s, from: "var v5AscentSymbol: String? {", to: "var v5GasLabelText")
        XCTAssertTrue(sym.hasPrefix(" if ascentReadoutUnavailable { return nil }"), "'--' 옆에 방향 화살표가 그려진다")
    }
}
