//
//  Audit21G7iosplannerwidgetTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) G7 — iPhone 플래너 · No-Fly 위젯.
//
//   52  단위를 바꾸면 플래너가 반올림한 수심을 보여주면서 옛 값의 RDP 열로 조회했다
//       (미터 → 피트: 14 m가 "46 ft"인데 NDL 98 — 46 ft의 한계는 72).
//   53  MOD 캡션은 반올림, 판정은 정확한 double — EAN28 "40.0 m"인데 40 m 계획이 MOD 초과 오류.
//   56  연속 다이빙 행(.warning)만 있을 때 경고 카드 헤더가 회색 info로 남았다.
//   57  공기/나이트록스 버튼이 VoiceOver에 선택 상태를 알리지 않았다.
//   59  터키어 플래너 문구가 단위 자리표시자에 '’de' 어미를 붙였다('16 ft’de'는 비문).
//   60  피트 화면의 프로필 차트 수심축이 둥근 미터 눈금의 변환값(16/33/49/66 ft)이었다.
//   61  RDP 규칙 문구의 상승 속도가 "18m/Min." · "60ft/分钟"처럼 손으로 이어 붙인 표기였다.
//   62  나이트록스 연속 다이빙에서 "EAD 14.1 m → RDP 25 m 열"처럼 성립할 수 없는 안내가 떴다.
//  107  Dynamic Island compact trailing의 비행 가능 시각에 minimumScaleFactor가 없었다.
//
//  뷰의 private 계산 속성은 부를 수 없어서 판정을 DivePlannerView.swift의 순수 enum으로 옮겼고
//  (PlannerDepthGrid · PlannerMODLimit · PlannerWarningsHeader · PlannerDepthNote · PlannerDepthAxis ·
//  PlannerRDPText), 여기서는 그 함수를 표로 검사한다. 배선은 소스 계약으로 고정한다.
//
//  ⚠️ test 메서드에는 인자를 달지 않는다 — XCTest가 발견하지 못해 조용히 실행되지 않는다(CLAUDE.md).
//

import XCTest
import UIKit
@testable import DiveComputer

final class Audit21G7iosplannerwidgetTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `//` 주석 줄을 빼고 공백을 하나로 접는다 — 설명 주석에 같은 식이 들어 있어도 속지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func plannerSource() throws -> String {
        compact(try source("DiveComputer/DivePlannerView.swift"))
    }

    private func localizable(_ locale: String) throws -> String {
        try source("DiveComputer/\(locale).lproj/Localizable.strings")
    }

    /// `"key" = "value";` 한 줄에서 값만.
    private func value(of key: String, in strings: String) -> String? {
        for line in strings.split(separator: "\n") where line.hasPrefix("\"\(key)\"") {
            guard let eq = line.range(of: "= \"") else { continue }
            var v = String(line[eq.upperBound...])
            if v.hasSuffix("\";") { v.removeLast(2) }
            return v
        }
        return nil
    }

    private func column(_ meters: Double) -> Int? { RDPTable.tableDepth(forDepthMeters: meters) }

    // MARK: - 52. 단위 변경 시 수심을 새 단위의 정수 격자로

    /// 감사가 열거한 사례: 미터 → 피트에서 표시 숫자와 조회 열이 갈렸다.
    func testF52_metricDepthsLandOnTheFeetGridAndLookUpTheColumnTheyShow() {
        // (저장된 미터, 격자 이동 후 피트)
        let cases: [(Double, Int)] = [(10, 33), (14, 46), (18, 60), (20, 66), (35, 115), (5, 17), (42, 137)]
        for (m, ft) in cases {
            let snapped = PlannerDepthGrid.snappedMeters(m, to: .feet)
            let shown = Int(UnitConversion.depthValue(snapped, unit: .feet).rounded())
            XCTAssertEqual(shown, ft, "\(m) m가 \(ft) ft 격자로 가지 않았다(\(shown) ft)")
            XCTAssertEqual(column(snapped), column(UnitConversion.depthInMeters(fromFeet: Double(ft))),
                           "\(ft) ft로 보이는 값이 같은 숫자를 슬라이더로 고른 것과 다른 열을 조회한다")
        }
        // 대표 회귀: 14 m 그대로면 "46 ft"로 보이며 14 m 열(NDL 98)을 쓴다 — 46 ft의 한계는 16 m 열(NDL 72).
        XCTAssertEqual(RDPTable.ndl(tableDepth: column(14)!), 98, "전제: 14 m 열의 NDL")
        XCTAssertEqual(Int(UnitConversion.depthValue(14, unit: .feet).rounded()), 46, "전제: 14 m는 46 ft로 표시된다")
        let snapped14 = PlannerDepthGrid.snappedMeters(14, to: .feet)
        XCTAssertEqual(RDPTable.ndl(tableDepth: column(snapped14)!), 72,
                       "46 ft로 보이는 계획이 여전히 표보다 긴 한계를 쓴다")
    }

    /// 피트 → 미터: 반올림하면 60 ft가 18 m 열로 얕아진다. 올림이라 어떤 값도 입력보다 얕아지지 않는다.
    func testF52_feetDepthsLandOnTheMetreGridWithoutGoingShallower() {
        for ft in 17...137 {
            let original = UnitConversion.depthInMeters(fromFeet: Double(ft))
            let snapped = PlannerDepthGrid.snappedMeters(original, to: .meters)
            XCTAssertEqual(snapped, snapped.rounded(), "\(ft) ft가 정수 미터 격자로 가지 않았다(\(snapped))")
            XCTAssertGreaterThanOrEqual(snapped, original - 1e-9, "\(ft) ft가 더 얕은 \(snapped) m로 내려갔다")
            XCTAssertTrue(PlannerDepthGrid.sliderRange(for: .meters).contains(snapped), "\(ft) ft → \(snapped) m가 범위 밖")
            XCTAssertGreaterThanOrEqual(column(snapped)!, column(original)!,
                                        "\(ft) ft의 조회 열이 얕아졌다 — NDL이 늘어나는 방향")
        }
        XCTAssertEqual(PlannerDepthGrid.snappedMeters(UnitConversion.depthInMeters(fromFeet: 60), to: .meters), 19,
                       "60 ft(18.288 m)는 19 m여야 한다 — 18 m로 반올림하면 20 m 열이 18 m 열이 된다")
        XCTAssertEqual(PlannerDepthGrid.snappedMeters(UnitConversion.depthInMeters(fromFeet: 132), to: .meters), 41,
                       "132 ft(40.23 m)는 41 m여야 한다 — '40 m'로 보이며 42 m 비상 전용 오류를 내던 모순")
    }

    /// 미터 → 피트 전수: 조회 열이 얕아지지 않고, 범위 안에 머문다.
    func testF52_everyMetreValueMovesToFeetWithoutAShallowerColumn() {
        for m in 5...42 {
            let snapped = PlannerDepthGrid.snappedMeters(Double(m), to: .feet)
            let feet = UnitConversion.depthValue(snapped, unit: .feet)
            XCTAssertEqual(feet, feet.rounded(), accuracy: 1e-4, "\(m) m가 정수 피트 격자에 있지 않다(\(feet))")
            XCTAssertTrue(PlannerDepthGrid.sliderRange(for: .feet).contains(feet.rounded()), "\(m) m → \(feet) ft가 범위 밖")
            XCTAssertGreaterThanOrEqual(column(snapped)!, column(Double(m))!, "\(m) m의 조회 열이 얕아졌다")
        }
    }

    /// 이미 격자 위의 값은 그대로 — 변환 왕복 오차(0.3048 × 3.28084 = 1.000000032)로 한 칸 올라가지 않는다.
    func testF52_valuesAlreadyOnTheGridStayPut() {
        for ft in 17...137 {
            let m = UnitConversion.depthInMeters(fromFeet: Double(ft))
            XCTAssertEqual(PlannerDepthGrid.snappedMeters(m, to: .feet), m, "\(ft) ft가 다른 칸으로 움직였다")
        }
        for m in 5...42 {
            XCTAssertEqual(PlannerDepthGrid.snappedMeters(Double(m), to: .meters), Double(m), "\(m) m가 다른 칸으로 움직였다")
        }
    }

    func testF52_plannerSnapsBothDepthsWhenTheUnitChanges() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains(".onChange(of: viewModel.settings.depthUnit) { _, newUnit in"),
                      "단위 변경을 받는 곳이 없다 — @State의 옛 미터값이 새 단위 화면에 남는다")
        XCTAssertTrue(src.contains("plannedDepth = PlannerDepthGrid.snappedMeters(plannedDepth, to: newUnit)"),
                      "목표 수심이 새 단위 격자로 옮겨지지 않는다")
        XCTAssertTrue(src.contains("previousDepth = PlannerDepthGrid.snappedMeters(previousDepth, to: newUnit)"),
                      "이전 다이빙 수심이 새 단위 격자로 옮겨지지 않는다")
    }

    /// 격자 이동의 범위는 두 슬라이더의 범위와 같아야 한다(한쪽만 바뀌면 격자 밖 값이 생긴다).
    func testF52_gridRangeMatchesBothSliderCallSites() throws {
        let src = try plannerSource()
        XCTAssertEqual(src.components(separatedBy: "range: viewModel.settings.depthUnit == .feet ? 17...137 : 5...42").count - 1, 2,
                       "두 수심 슬라이더의 범위 리터럴이 바뀌었다 — PlannerDepthGrid.sliderRange와 대조할 것")
        XCTAssertEqual(PlannerDepthGrid.sliderRange(for: .feet), 17...137)
        XCTAssertEqual(PlannerDepthGrid.sliderRange(for: .meters), 5...42)
    }

    /// 'RDP 열' 안내는 표시 단위로 비교한다. 미터 정수 수심에서는 종전 판정과 같다.
    func testF52_depthNoteComparesInTheDisplayedUnit() {
        let ft45 = UnitConversion.depthInMeters(fromFeet: 45)   // 13.72 m → 14 m(46 ft) 열
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: ft45, eadDepth: ft45, tableDepth: column(ft45),
                                                isNitrox: false, treatedAsContinuousDive: false, unit: .feet),
                       .roundedUp(tableDepth: 14),
                       "45 ft가 46 ft(14 m) 열로 올림되는데 안내가 없다")
        let ft59 = UnitConversion.depthInMeters(fromFeet: 59)   // 17.98 m → 18 m(59 ft) 열
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: ft59, eadDepth: ft59, tableDepth: column(ft59),
                                                isNitrox: false, treatedAsContinuousDive: false, unit: .feet),
                       .none, "59 ft는 59 ft 열이다 — 안내가 필요 없다")
        for m in 5...42 {
            let d = Double(m)
            let td = column(d)!
            let legacy: PlannerDepthNote = Double(td) != d.rounded() ? .roundedUp(tableDepth: td) : .none
            XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: d, eadDepth: d, tableDepth: td,
                                                    isNitrox: false, treatedAsContinuousDive: false, unit: .meters),
                           legacy, "\(m) m 미터 안내가 종전과 달라졌다")
        }
    }

    // MARK: - 53. MOD 캡션 = 판정 기준 (내림)

    /// 감사 재현: IEEE에서 EAN28 @1.4 = 39.99999999999999 m, EAN40 @1.4 = 24.999999999999996 m.
    func testF53_theCaptionedMetricMODIsNotItselfAnError() {
        for (o2, shown) in [(28, 40.0), (40, 25.0)] {
            let mod = GasPhysics.maxOperatingDepth(fO2: Double(o2) / 100, ppO2Max: 1.40)
            XCTAssertLessThan(mod, shown, "전제: EAN\(o2) MOD가 IEEE로 \(shown)보다 작게 나온다")
            XCTAssertEqual(PlannerMODLimit.limitMeters(modMeters: mod, unit: .meters), shown,
                           "EAN\(o2) 캡션이 \(shown) m가 아니다")
            XCTAssertFalse(PlannerMODLimit.exceeds(depthMeters: shown, modMeters: mod, unit: .meters),
                           "캡션의 \(shown) m를 그대로 계획하면 MOD 초과 오류가 난다")
            XCTAssertTrue(PlannerMODLimit.exceeds(depthMeters: shown + 1, modMeters: mod, unit: .meters),
                          "\(shown + 1) m는 MOD 초과여야 한다")
        }
    }

    /// 감사 재현: 피트에서는 반올림이 한계를 넘는 값을 적었다(EAN32 110.7 → "111 ft", 111 ft는 초과).
    func testF53_theFeetCaptionIsRoundedDownSoItNeverExceedsTheMOD() {
        let mod = GasPhysics.maxOperatingDepth(fO2: 0.32, ppO2Max: 1.40)
        XCTAssertEqual(Int(UnitConversion.depthInFeet(fromMeters: mod).rounded()), 111, "전제: 반올림하면 111 ft")
        let limit = PlannerMODLimit.limitMeters(modMeters: mod, unit: .feet)
        XCTAssertEqual(UnitConversion.depthValue(limit, unit: .feet), 110, accuracy: 1e-4, "EAN32 캡션이 110 ft가 아니다")
        XCTAssertFalse(PlannerMODLimit.exceeds(depthMeters: UnitConversion.depthInMeters(fromFeet: 110),
                                               modMeters: mod, unit: .feet))
        XCTAssertTrue(PlannerMODLimit.exceeds(depthMeters: UnitConversion.depthInMeters(fromFeet: 111),
                                              modMeters: mod, unit: .feet))
    }

    /// 전수(EAN21~40 × ppO₂ 1.2~1.6 × 두 단위): 적힌 값은 MOD를 넘지 않고, 그 값의 계획은 통과,
    /// 한 칸 더 깊으면 오류 — 캡션과 판정이 어긋나는 조합이 없다.
    func testF53_everyMixAgreesBetweenCaptionAndCheck() {
        var disagreements: [String] = []
        for o2 in 21...40 {
            for ppO2 in [1.2, 1.3, 1.4, 1.5, 1.6] {
                let mod = GasPhysics.maxOperatingDepth(fO2: Double(o2) / 100, ppO2Max: ppO2)
                let tag = "EAN\(o2)@\(ppO2)"

                let m = PlannerMODLimit.limitMeters(modMeters: mod, unit: .meters)
                if m > mod + 1e-6 { disagreements.append("\(tag) m: 캡션 \(m) > MOD \(mod)") }
                if m < mod - 0.1 - 1e-6 { disagreements.append("\(tag) m: 캡션 \(m)이 0.1 m 넘게 낮다") }
                if abs(m * 10 - (m * 10).rounded()) > 1e-9 { disagreements.append("\(tag) m: 0.1 m 격자 밖 \(m)") }
                let wholeM = (m + 1e-9).rounded(.down)
                if PlannerMODLimit.exceeds(depthMeters: wholeM, modMeters: mod, unit: .meters) {
                    disagreements.append("\(tag) m: 캡션 이하 \(wholeM) m가 오류")
                }
                if !PlannerMODLimit.exceeds(depthMeters: wholeM + 1, modMeters: mod, unit: .meters) {
                    disagreements.append("\(tag) m: 캡션 초과 \(wholeM + 1) m가 통과")
                }

                let fm = PlannerMODLimit.limitMeters(modMeters: mod, unit: .feet)
                let ft = UnitConversion.depthValue(fm, unit: .feet)
                if abs(ft - ft.rounded()) > 1e-4 { disagreements.append("\(tag) ft: 정수 아님 \(ft)") }
                if ft.rounded() > UnitConversion.depthInFeet(fromMeters: mod) + 1e-5 {
                    disagreements.append("\(tag) ft: 캡션 \(ft.rounded()) > MOD")
                }
                if PlannerMODLimit.exceeds(depthMeters: UnitConversion.depthInMeters(fromFeet: ft.rounded()),
                                           modMeters: mod, unit: .feet) {
                    disagreements.append("\(tag) ft: 캡션 값 \(ft.rounded()) ft가 오류")
                }
                if !PlannerMODLimit.exceeds(depthMeters: UnitConversion.depthInMeters(fromFeet: ft.rounded() + 1),
                                            modMeters: mod, unit: .feet) {
                    disagreements.append("\(tag) ft: 캡션 초과 \(ft.rounded() + 1) ft가 통과")
                }
            }
        }
        XCTAssertTrue(disagreements.isEmpty, "캡션과 판정이 어긋난다: \(disagreements.prefix(8))")
    }

    func testF53_everyMODCheckAndTheCaptionUseTheSameLimit() throws {
        let src = try plannerSource()
        XCTAssertFalse(src.contains("plannedDepth > maxOperatingDepth"),
                       "정확한 double과의 비교가 남아 있다 — 캡션(내림)과 판정이 다시 어긋난다")
        XCTAssertTrue(src.contains("PlannerMODLimit.exceeds(depthMeters: plannedDepth, modMeters: maxOperatingDepth,"),
                      "MOD 판정이 표시 한계를 쓰지 않는다")
        XCTAssertTrue(src.contains("UnitConversion.formatDepth(PlannerMODLimit.limitMeters(modMeters: maxOperatingDepth,"),
                      "MOD 캡션이 판정과 같은 내림 한계를 적지 않는다")
        // 선언 1 + 사용 4(오류 행 · depthAlert · planHasError · 히어로 문구)
        let hits = try source("DiveComputer/DivePlannerView.swift")
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                      && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }
            .filter { $0.contains("modExceeded") }
            .count
        XCTAssertEqual(hits, 5, "MOD 판정 지점 수가 바뀌었다(선언 1 + 사용 4 기대, 실제 \(hits))")
    }

    // MARK: - 56. 연속 다이빙 경고가 헤더를 amber로

    func testF56_continuousDiveWarningPromotesTheHeader() {
        // 감사 예: 12 m/20분 → 휴식 5분 → 12 m/20분. 합산 40분은 I 그룹이라 안전 정지 필수가 아니다.
        let rdp = RDPTable.evaluate(depthMeters: 12, bottomTimeMinutes: 20,
                                    previous: RDPTable.PreviousDive(depthMeters: 12, bottomTimeMinutes: 20, surfaceIntervalMinutes: 5))
        XCTAssertTrue(rdp.treatedAsContinuousDive, "전제: 휴식 5분은 연속 다이빙")
        XCTAssertFalse(rdp.safetyStopRequired, "전제: 다른 주의 행(안전 정지 필수)이 없다")
        XCTAssertNil(rdp.minimumSurfaceIntervalViolation, "전제: 최소 휴식 위반 행이 없다")
        XCTAssertTrue(rdp.isEvaluable && !rdp.exceedsNDL, "전제: 오류가 없는 계획")
        XCTAssertEqual(PlannerWarningsHeader.level(planHasError: false, tankInsufficient: false, rdp: rdp), .warning,
                       "amber 연속 다이빙 행 위에 헤더가 회색 info로 남는다")

        let single = RDPTable.evaluate(depthMeters: 12, bottomTimeMinutes: 20, previous: nil)
        XCTAssertEqual(PlannerWarningsHeader.level(planHasError: false, tankInsufficient: false, rdp: single), .info,
                       "경고가 없는 계획이 경보처럼 보인다")
        XCTAssertEqual(PlannerWarningsHeader.level(planHasError: false, tankInsufficient: true, rdp: single), .warning)
        XCTAssertEqual(PlannerWarningsHeader.level(planHasError: true, tankInsufficient: false, rdp: rdp), .error)
    }

    func testF56_warningsCardUsesTheSharedHeaderDecision() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains("let headerLevel = PlannerWarningsHeader.level(planHasError: planHasError,"),
                      "경고 카드 헤더가 공용 판정을 쓰지 않는다")
        XCTAssertFalse(src.contains("let hasWarning = tankInsufficient || rdp.safetyStopRequired || rdp.minimumSurfaceIntervalViolation != nil"),
                       "연속 다이빙이 빠진 종전 헤더 판정이 돌아왔다")
    }

    // MARK: - 57. 가스 버튼의 선택 상태

    func testF57_gasButtonsExposeTheSelectedTrait() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains(".accessibilityAddTraits(selectedGas == gas ? .isSelected : [])"),
                      "공기/나이트록스 버튼이 VoiceOver에 어느 쪽이 선택됐는지 알리지 않는다")
    }

    // MARK: - 59. 터키어 플래너 문구는 단위에 어미를 붙이지 않는다

    func testF59_turkishPlannerStringsAreSuffixFree() throws {
        let tr = try localizable("tr")
        let en = try localizable("en")
        for key in ["planner.safety_stop_required", "planner.emergency_deco_short", "planner.emergency_deco_long"] {
            guard let v = value(of: key, in: tr), let e = value(of: key, in: en) else {
                XCTFail("\(key)가 없다"); continue
            }
            XCTAssertFalse(v.contains("@’") || v.contains("@'"),
                           "tr \(key)가 자리표시자에 어미를 붙인다 — '16 ft’de'는 비문(fit → -te): \(v)")
            XCTAssertTrue(v.contains(" derinlikte "), "tr \(key)가 어미 없는 '… derinlikte' 형태가 아니다: \(v)")
            for spec in ["%1$@", "%2$@"] {
                XCTAssertEqual(v.contains(spec), e.contains(spec), "tr \(key)의 형식 지정자가 en과 다르다(\(spec))")
            }
            XCTAssertEqual(v.components(separatedBy: "@").count, e.components(separatedBy: "@").count,
                           "tr \(key)의 자리표시자 수가 en과 다르다")
        }
    }

    // MARK: - 60. 피트 수심축은 둥근 피트

    func testF60_feetAxisTicksAreRoundFeetCoveringThePlan() {
        for ft in 17...137 {
            let maxM = UnitConversion.depthInMeters(fromFeet: Double(ft))
            guard let ticks = PlannerDepthAxis.tickMeters(maxDepthMeters: maxM, unit: .feet) else {
                XCTFail("\(ft) ft에서 눈금이 없다"); continue
            }
            let feet = ticks.map { UnitConversion.depthValue($0, unit: .feet) }
            XCTAssertEqual(feet.first ?? -1, 0, accuracy: 1e-9, "\(ft) ft: 첫 눈금이 0이 아니다")
            XCTAssertTrue((3...6).contains(ticks.count), "\(ft) ft: 눈금 \(ticks.count)개")
            for f in feet {
                XCTAssertEqual(f / 5, (f / 5).rounded(), accuracy: 1e-4, "\(ft) ft: 둥글지 않은 눈금 \(f)")
                XCTAssertLessThanOrEqual(f, Double(ft) + 1e-4, "\(ft) ft: 데이터 밖 눈금 \(f)")
            }
            let step = feet.count > 1 ? feet[1] - feet[0] : 0
            XCTAssertGreaterThan((feet.last ?? 0) + step, Double(ft) - 1e-4, "\(ft) ft: 계획 수심 근처에 눈금이 없다")
        }
        XCTAssertNil(PlannerDepthAxis.tickMeters(maxDepthMeters: 18, unit: .meters),
                     "미터는 자동 눈금(이미 둥근 미터)을 유지한다")
    }

    func testF60_chartPassesTheFeetTicksToTheAxis() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains("if let ticks = PlannerDepthAxis.tickMeters(maxDepthMeters: plannedDepth, unit: viewModel.settings.depthUnit) {"),
                      "피트 눈금 계산이 차트에 연결되지 않았다")
        XCTAssertTrue(src.contains("AxisMarks(position: .leading, values: ticks)"),
                      "수심축이 계산한 눈금을 쓰지 않는다")
    }

    // MARK: - 61. RDP 상승 속도 표기

    func testF61_rdpAscentRateUsesTheSharedRateForm() throws {
        XCTAssertEqual(PlannerRDPText.ascentRate(unit: .meters), "18 m/min")
        XCTAssertEqual(PlannerRDPText.ascentRate(unit: .feet), "60 ft/min",
                       "피트는 RDP 인쇄값 60 ft/min이어야 한다(변환값 59가 아님)")
        XCTAssertEqual(PlannerRDPText.ascentRate(unit: .meters), UnitConversion.formatAscentRate(18, unit: .meters),
                       "앱의 공용 상승 속도 형식과 다르다")
        let src = try plannerSource()
        XCTAssertFalse(src.contains("\"\\(value)\\(unit.symbol)/\\(\"unit.min\".localized)\""),
                       "\"18m/Min.\"처럼 공백 없이 지역화 '분'을 이어 붙이던 표기가 돌아왔다")
        XCTAssertTrue(src.contains("PlannerRDPText.ascentRate(unit: viewModel.settings.depthUnit)"))
    }

    // MARK: - 62. 연속 다이빙의 열 안내

    func testF62_continuousDiveNoteDoesNotPairThisDivesEADWithTheDeeperDivesColumn() {
        let ead18 = RDPTable.equivalentAirDepth(depthMeters: 18, fO2: 0.32)   // 14.1 m
        let ead30 = RDPTable.equivalentAirDepth(depthMeters: 30, fO2: 0.32)   // 24.4 m
        let rdp = RDPTable.evaluate(depthMeters: ead18, bottomTimeMinutes: 10,
                                    previous: RDPTable.PreviousDive(depthMeters: ead30, bottomTimeMinutes: 15, surfaceIntervalMinutes: 5))
        XCTAssertTrue(rdp.treatedAsContinuousDive, "전제: 휴식 5분은 연속 다이빙")
        XCTAssertEqual(rdp.tableDepth, 25, "전제: 열은 더 깊은 이전 다이빙(EAD 24.4 m)의 25 m")
        XCTAssertEqual(column(ead18), 16, "전제: 이번 다이빙의 EAD 14.1 m는 16 m 열")
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: 18, eadDepth: ead18, tableDepth: rdp.tableDepth,
                                                isNitrox: true, treatedAsContinuousDive: true, unit: .meters),
                       .continuous(tableDepth: 25),
                       "\"EAD 14.1 m → RDP 25 m 열\"처럼 성립할 수 없는 매핑을 적는다")

        // 이번 다이빙이 더 깊으면 열이 이 다이빙의 것 — EAD 안내가 맞다.
        let rdpDeeper = RDPTable.evaluate(depthMeters: ead30, bottomTimeMinutes: 10,
                                          previous: RDPTable.PreviousDive(depthMeters: ead18, bottomTimeMinutes: 15, surfaceIntervalMinutes: 5))
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: 30, eadDepth: ead30, tableDepth: rdpDeeper.tableDepth,
                                                isNitrox: true, treatedAsContinuousDive: true, unit: .meters),
                       .ead(eadMeters: ead30, tableDepth: 25))

        // 공기도 같은 혼란: 18 m 목표 아래 "RDP 30 m 열"만 적혀 있었다.
        let air = RDPTable.evaluate(depthMeters: 18, bottomTimeMinutes: 10,
                                    previous: RDPTable.PreviousDive(depthMeters: 30, bottomTimeMinutes: 15, surfaceIntervalMinutes: 5))
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: 18, eadDepth: 18, tableDepth: air.tableDepth,
                                                isNitrox: false, treatedAsContinuousDive: true, unit: .meters),
                       .continuous(tableDepth: 30))

        // 연속이 아니면 종전 그대로(나이트록스 EAD 안내).
        let separate = RDPTable.evaluate(depthMeters: ead18, bottomTimeMinutes: 10,
                                         previous: RDPTable.PreviousDive(depthMeters: ead30, bottomTimeMinutes: 15, surfaceIntervalMinutes: 60))
        XCTAssertEqual(PlannerDepthNote.resolve(actualDepth: 18, eadDepth: ead18, tableDepth: separate.tableDepth,
                                                isNitrox: true, treatedAsContinuousDive: false, unit: .meters),
                       .ead(eadMeters: ead18, tableDepth: 16))
    }

    func testF62_continuousColumnStringExistsInEveryLocale() throws {
        let src = try plannerSource()
        XCTAssertTrue(src.contains("\"planner.continuous_column_format\".localized"),
                      "연속 다이빙 열 안내 문구가 쓰이지 않는다")
        XCTAssertTrue(src.contains("treatedAsContinuousDive: rdp.treatedAsContinuousDive"),
                      "열 안내가 연속 다이빙 여부를 받지 않는다")
        for loc in locales {
            let strings = try localizable(loc)
            guard let v = value(of: "planner.continuous_column_format", in: strings) else {
                XCTFail("\(loc)에 planner.continuous_column_format이 없다 — 키가 그대로 표시된다"); continue
            }
            XCTAssertEqual(v.components(separatedBy: "%@").count - 1, 1, "\(loc): %@가 정확히 하나여야 한다")
            XCTAssertFalse(v.contains("%1$") || v.contains("%d"), "\(loc): 형식 지정자가 다르다")
            if loc == "tr" { XCTAssertFalse(v.contains("@’") || v.contains("@'"), "tr: 단위에 어미를 붙이지 않는다") }
        }
    }

    // MARK: - 107. Dynamic Island compact trailing의 시각 폭

    /// compact trailing 블록에서 minimumScaleFactor 값을 읽는다.
    private func compactTrailingScaleFactor() throws -> Double? {
        let w = compact(try source("NoFlyWidget/NoFlyLiveActivityWidget.swift"))
        guard let start = w.range(of: "} compactTrailing: {"),
              let end = w.range(of: "} minimal: {", range: start.upperBound..<w.endIndex) else { return nil }
        let block = String(w[start.upperBound..<end.lowerBound])
        guard block.contains("Text(formatHM(context.state.noFlyEndDate))"),
              let s = block.range(of: ".minimumScaleFactor("),
              let e = block.range(of: ")", range: s.upperBound..<block.endIndex) else { return nil }
        return Double(block[s.upperBound..<e.lowerBound])
    }

    /// 로캘 짧은 시각(formatHM과 같은 설정)의 하루 중 최장 폭 — 12pt 굵은 SF Mono(위젯과 같은 글꼴).
    private func widestShortTime(localeID: String) -> (width: CGFloat, text: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: localeID)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateStyle = .none
        f.timeStyle = .short
        let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        var widest: (CGFloat, String) = (0, "")
        for minute in 0..<1440 {
            let s = f.string(from: Date(timeIntervalSince1970: Double(minute * 60)))
            let w = ceil((s as NSString).size(withAttributes: [.font: font]).width)
            if w > widest.0 { widest = (w, s) }
        }
        return widest
    }

    /// HIG의 6.1형 Dynamic Island compact leading/trailing 폭(가장 좁은 기기). 소스에서 결정할 수 없는
    /// 시스템 값이라 문서 수치를 쓴다 — 6.7형은 62.33pt로 더 넓다.
    private let compactTrailingWidth: CGFloat = 52.33

    func testF107_compactTrailingTimeFitsInTwelveHourLocales() throws {
        let scale = try XCTUnwrap(try compactTrailingScaleFactor(),
                                  "compact trailing의 비행 가능 시각에 minimumScaleFactor가 없다 — 12시간제에서 잘린다")
        // 전제(결함이 실재했다): 12시간제 최장 시각은 원래 크기로 slot을 넘는다.
        let us = widestShortTime(localeID: "en_US")
        XCTAssertGreaterThan(us.width, compactTrailingWidth,
                             "전제: en_US \(us.text.debugDescription) \(us.width)pt가 slot 안이라면 이 결함 서술을 재검토할 것")
        var overflow: [String] = []
        for id in ["en_US", "en_AU", "en_IN", "ko_KR", "zh_TW", "es_MX", "es_US", "ja_JP", "zh_CN",
                   "de_DE", "fr_FR", "it_IT", "nl_NL", "pl_PL", "pt_BR", "ru_RU", "tr_TR", "es_ES"] {
            let widest = widestShortTime(localeID: id)
            if widest.width * CGFloat(scale) > compactTrailingWidth {
                overflow.append("\(id) \(widest.text.debugDescription) \(widest.width)pt × \(scale)")
            }
        }
        XCTAssertTrue(overflow.isEmpty, "최소 배율에서도 compact trailing을 넘는다: \(overflow)")
        // 너무 작게 줄이지 않는다 — 12pt × 0.6 = 7.2pt가 하한.
        XCTAssertGreaterThanOrEqual(scale, 0.6, "배율 하한이 너무 낮다")
    }
}
