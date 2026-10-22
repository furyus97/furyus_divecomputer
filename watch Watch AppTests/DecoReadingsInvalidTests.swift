//
//  DecoReadingsInvalidTests.swift
//  watch Watch AppTests
//
//  오너 결정 2026-10-09 ("'--'로 표시하는 걸로 진행"): 수심을 오래 잃은 다이브의 NDL·TTS는 다이브 끝까지 '--'다.
//  수심이 멈춘 동안 조직은 멈춘 수심으로 적산되므로(실제 수심 미상), 센서가 돌아온 뒤의 초록 NDL은 유효한 값이 아니다.
//   [1] 판정(순수 DecoReadingsValidity): 누적 60 s(DiveThresholds.depthLossInvalidatesDecoAfterSec), 물속의 SENSOR LOST만 센다.
//       한 번의 상실은 30 s(depthLossEpisodeMinSec) 이상 이어져야 하고 그러면 전체가 센다 — 느린 HK 스트림의 5~15 s 조각은 쌓이지 않는다.
//       다이브 재개(수중 재부팅)는 앱이 죽어 있던 시간·복구 대기·센서 상실 hold(= 한 번에 적산된 구간)를 더한다.
//   [2] 래치의 생애: DiveViewModel · DiveSessionStore(영속·초기화 목록) · 다이브 시작 리셋 · 다이브 종료 정리 · 수중 재부팅 복원.
//   [3] 표시: NDL·TTS를 찍는 모든 면이 한 술어(decoReadingsInvalid → ndlTtsTextUnavailable)를 거친다 — '--' 중립 회색, ∞·초록·파랑·삼각형 없음.
//       바뀌지 않는 것: 엔진·조직 적산·알람·DECO 칩·STOP AT·정지 카드·로그·비행금지.
//

import SwiftUI
import XCTest
@testable import watch_Watch_App

final class DecoReadingsInvalidTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - [1] 판정

    func testTheThresholdIsSixtySecondsAndOwnerTunable() {
        XCTAssertEqual(DiveThresholds.depthLossInvalidatesDecoAfterSec, 60)
    }

    func testWhatCountsAsDepthLoss() {
        // (센서 상실 판정, 멈춘 수심 m, 기대)
        let rows: [(String, Bool, Double, Bool)] = [
            ("25 m에서 SENSOR LOST", true, 25, true),
            ("재하강 문턱 바로 위(1.21 m)", true, 1.21, true),
            ("문턱 이하(1.2 m) — 갑판·벽에서의 센서 침묵은 세지 않는다", true, 1.2, false),
            ("수면(0 m)", true, 0, false),
            ("수심이 NaN이면 깊다고 본다", true, .nan, true),
            ("센서 상실이 아니면(낡음·정상) 세지 않는다", false, 25, false),
        ]
        for (name, unavailable, depth, expected) in rows {
            XCTAssertEqual(DecoReadingsValidity.countsAsDepthLoss(sensorUnavailable: unavailable, depthMeters: depth), expected, name)
        }
    }

    func testTheAccumulationIsElapsedTimeNotTickCount() {
        typealias Loss = DecoReadingsValidity.Loss
        // 한 번의 상실(이어진 구간)은 30 s에 닿는 순간 전체가 누적에 들어간다 — 시간은 틱 수가 아니라 경과 시간이다.
        var l = Loss()
        l = DecoReadingsValidity.advanced(l, tickSeconds: 4, counts: true)    // AOD가 4 s 만에 한 번 돌았다
        XCTAssertEqual(l, Loss(cumulative: 0, episode: 4), "30 s 미만의 상실이 누적에 들어갔다")
        l = DecoReadingsValidity.advanced(l, tickSeconds: 1, counts: false)
        XCTAssertEqual(l, Loss(cumulative: 0, episode: 0), "세지 않는 틱이 상실을 끝내지 않았다")
        for _ in 0..<29 { l = DecoReadingsValidity.advanced(l, tickSeconds: 1, counts: true) }
        XCTAssertEqual(l, Loss(cumulative: 0, episode: 29))
        l = DecoReadingsValidity.advanced(l, tickSeconds: 1, counts: true)
        XCTAssertEqual(l, Loss(cumulative: 30, episode: 30), "30 s에 닿은 상실이 통째로 들어가지 않았다")
        l = DecoReadingsValidity.advanced(l, tickSeconds: 1, counts: true)
        XCTAssertEqual(l, Loss(cumulative: 31, episode: 31), "자격을 얻은 상실의 다음 틱이 더해지지 않았다")
        // 정지 뒤 한 틱이 한 번에 60 s를 채우지 않는다(상한 10 s).
        let capped = DecoReadingsValidity.advanced(Loss(cumulative: 31, episode: 31), tickSeconds: 300, counts: true)
        XCTAssertEqual(capped, Loss(cumulative: 41, episode: 41))
        for bad in [Double.nan, -3, 0, .infinity] {
            XCTAssertEqual(DecoReadingsValidity.advanced(Loss(cumulative: 41, episode: 41), tickSeconds: bad, counts: true),
                           Loss(cumulative: 41, episode: 0), "tick \(bad): 잘못된 틱은 상실을 끝낸다(더하지 않는다)")
        }
        XCTAssertFalse(DecoReadingsValidity.isInvalid(accumulatedLossSeconds: 59.9))
        XCTAssertTrue(DecoReadingsValidity.isInvalid(accumulatedLossSeconds: 60))
    }

    // 1 Hz 틱 61번의 이어진 상실이 래치를 세우고, 30 s 이상인 상실 둘의 누적도 60 s에 닿으면 세운다(연속일 필요 없다).
    func testTheLatchSetsAtSixtySecondsCumulativeNotConsecutive() {
        func run(_ lossPattern: [Bool]) -> (latchedAt: Int?, seconds: Double) {
            var loss = DecoReadingsValidity.Loss()
            var latchedAt: Int? = nil
            for (i, isLoss) in lossPattern.enumerated() {
                let counts = DecoReadingsValidity.countsAsDepthLoss(sensorUnavailable: isLoss, depthMeters: 25)
                loss = DecoReadingsValidity.advanced(loss, tickSeconds: 1, counts: counts)
                if latchedAt == nil, DecoReadingsValidity.isInvalid(accumulatedLossSeconds: loss.cumulative) { latchedAt = i + 1 }
            }
            return (latchedAt, loss.cumulative)
        }
        XCTAssertEqual(run(Array(repeating: true, count: 59)).latchedAt, nil, "59 s로 래치가 섰다")
        XCTAssertEqual(run(Array(repeating: true, count: 61)).latchedAt, 60)
        // 30 s 상실 · 30 s 정상 · 30 s 상실 → 누적 60 s에 래치.
        let split = Array(repeating: true, count: 30) + Array(repeating: false, count: 30) + Array(repeating: true, count: 30)
        XCTAssertEqual(run(split).latchedAt, 90, "누적 60 s에 닿았는데 래치가 서지 않았다")
        // 짧은 상실(15 s)은 여러 번이어도 쌓이지 않는다.
        XCTAssertNil(run(Array(repeating: true, count: 15) + Array(repeating: false, count: 600)).latchedAt)
        let slivers = (0..<40).flatMap { _ in Array(repeating: true, count: 15) + Array(repeating: false, count: 25) }
        XCTAssertNil(run(slivers).latchedAt, "35~45 s에 하나씩 오는 느린 HK 스트림의 5~15 s 조각이 쌓여 래치를 세웠다")
        let justUnder = (0..<10).flatMap { _ in Array(repeating: true, count: 29) + Array(repeating: false, count: 3) }
        XCTAssertNil(run(justUnder).latchedAt, "29 s짜리 상실이 쌓여 래치를 세웠다")
        // 30 s 상실 둘은 하나씩 전체가 센다.
        XCTAssertEqual(run(Array(repeating: true, count: 30) + [false] + Array(repeating: true, count: 30)).latchedAt, 61)
    }

    // 다이브 재개: 앱이 죽어 있던 시간 + 복구 대기 + 센서 상실 hold가 한 번에 들어온다 — 틱의 10 s 상한을 거치지 않고,
    // 30 s 미만이면 세지 않으며, 틱에서 쌓던 누적에 더해진다.
    func testTheBlindIntervalOfAResumeCountsWhole() {
        typealias Loss = DecoReadingsValidity.Loss
        XCTAssertEqual(DecoReadingsValidity.afterBlindInterval(Loss(), blindSeconds: 320), Loss(cumulative: 320, episode: 0))
        XCTAssertTrue(DecoReadingsValidity.isInvalid(accumulatedLossSeconds: DecoReadingsValidity.afterBlindInterval(Loss(), blindSeconds: 60).cumulative))
        XCTAssertFalse(DecoReadingsValidity.isInvalid(accumulatedLossSeconds: DecoReadingsValidity.afterBlindInterval(Loss(), blindSeconds: 59).cumulative))
        XCTAssertEqual(DecoReadingsValidity.afterBlindInterval(Loss(cumulative: 20, episode: 20), blindSeconds: 29), Loss(cumulative: 20, episode: 20),
                       "30 s 미만의 공백이 세졌다")
        XCTAssertEqual(DecoReadingsValidity.afterBlindInterval(Loss(cumulative: 40, episode: 0), blindSeconds: 30), Loss(cumulative: 70, episode: 0),
                       "재개 전 틱에서 쌓은 누적에 공백이 더해지지 않았다")
        for bad in [Double.nan, -5, .infinity] {
            XCTAssertEqual(DecoReadingsValidity.afterBlindInterval(Loss(cumulative: 7, episode: 3), blindSeconds: bad), Loss(cumulative: 7, episode: 3), "blind \(bad)")
        }
    }

    // MARK: - [2] 래치의 생애

    func testTheLatchIsPersistedAndWipedWithTheOtherSessionKeys() {
        XCTAssertEqual(DiveSessionStore.Key.decoReadingsInvalid.rawValue, "diveSession.decoReadingsInvalid")
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains("diveSession.decoReadingsInvalid"),
                      "래치 키가 원격 초기화·최초 실행 퍼지 목록에 없다")
        let key = DiveSessionStore.Key.decoReadingsInvalid.rawValue
        let before = UserDefaults.standard.object(forKey: key)
        defer { if let before { UserDefaults.standard.set(before, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        DiveSessionStore.decoReadingsInvalid = false
        XCTAssertFalse(DiveSessionStore.decoReadingsInvalid)
        XCTAssertNil(UserDefaults.standard.object(forKey: key), "false는 키를 지운다(없으면 유효)")
        DiveSessionStore.decoReadingsInvalid = true
        XCTAssertTrue(DiveSessionStore.decoReadingsInvalid)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key))
        DiveSessionStore.decoReadingsInvalid = false
        XCTAssertFalse(DiveSessionStore.decoReadingsInvalid)
    }

    func testTheLatchLifecycleWiring() throws {
        let view = SourceContractText.compact(try source("watch Watch App/DiveMainView.swift"))
        // 틱: SENSOR LOST와 같은 판정 + 물속 문턱, 실제 경과 시간, 한 번 서면 영속.
        XCTAssertTrue(view.contains("DecoReadingsValidity.countsAsDepthLoss(sensorUnavailable: sensorStat == .unavailable, depthMeters: calcDepth)"),
                      "틱이 SENSOR LOST와 같은 판정(sensorStat)에서 세지 않는다")
        XCTAssertTrue(view.contains("let loss = DecoReadingsValidity.advanced(.init(cumulative: vm.depthLossSecondsThisDive, episode: vm.depthLossEpisodeSecondsThisDive), tickSeconds: tickGap, counts: countsAsLoss) vm.depthLossSecondsThisDive = loss.cumulative vm.depthLossEpisodeSecondsThisDive = loss.episode latchDecoReadingsIfDepthLossIsLong()"),
                      "틱이 상실 시간을 에피소드 규칙(advanced)으로 세지 않는다")
        XCTAssertTrue(view.contains("private func latchDecoReadingsIfDepthLossIsLong() { guard !vm.decoReadingsInvalidThisDive, DecoReadingsValidity.isInvalid(accumulatedLossSeconds: vm.depthLossSecondsThisDive) else { return } vm.decoReadingsInvalidThisDive = true DiveSessionStore.decoReadingsInvalid = true"),
                      "래치를 세우는 한 곳(틱·재개 공용)이 바뀌었다")
        // 다이브 재개: 공백(앱이 죽어 있던 시간 + 복구 대기 + hold)을 더하고 같은 래치 함수를 부른다 — 갭 보상 입력은 그대로다.
        let resume = try XCTUnwrap(view.range(of: "sc.onDiveResume = { [self] elapsedSeconds in"))
        let resumeTail = String(view[resume.upperBound...])
        let resumeEnd = try XCTUnwrap(resumeTail.range(of: "sc.onDiveEnd"))
        let resumeBody = String(resumeTail[..<resumeEnd.lowerBound])
        XCTAssertTrue(resumeBody.contains("let gapSeconds = max(0, Int(Date().timeIntervalSince(gapStart))) let resumedLoss = DecoReadingsValidity.afterBlindInterval( .init(cumulative: vm.depthLossSecondsThisDive, episode: vm.depthLossEpisodeSecondsThisDive), blindSeconds: Double(gapSeconds)) vm.depthLossSecondsThisDive = resumedLoss.cumulative vm.depthLossEpisodeSecondsThisDive = resumedLoss.episode latchDecoReadingsIfDepthLossIsLong()"),
                      "다이브 재개가 hold·앱이 죽어 있던 구간을 수심 상실로 더하지 않는다 — 가장 긴 상실이 '--' 없이 초록 NDL로 돌아온다")
        // 다이브 시작 리셋 · 다이브 종료의 영속본 정리 · 수중 재부팅 복원.
        XCTAssertTrue(view.contains("vm.decoReadingsInvalidThisDive = false vm.depthLossSecondsThisDive = 0 vm.depthLossEpisodeSecondsThisDive = 0 DiveSessionStore.decoReadingsInvalid = false"),
                      "다이브 시작이 래치와 상실 시간을 지우지 않는다 — 다음 다이브가 '--'로 시작한다")
        // 영속본을 지우는 곳은 정확히 둘(다이브 시작, 다이브 종료)이다.
        XCTAssertEqual(view.components(separatedBy: "DiveSessionStore.decoReadingsInvalid = false").count - 1, 2,
                       "다이브 종료가 영속본을 지우지 않거나 다른 곳이 지운다")
        XCTAssertTrue(view.contains("if DiveSessionStore.decoReadingsInvalid { vm.decoReadingsInvalidThisDive = true"),
                      "수중 재부팅 복원이 래치를 되살리지 않는다 — 복귀 뒤 NDL이 다시 초록으로 그려진다")
        // 엔진 입력은 래치를 모른다: 감압 틱 인자·알람 입력 무변경.
        let coreInput = try XCTUnwrap(view.range(of: "let coreInput = CoreEngineInput("))
        let tail = String(view[coreInput.upperBound...])
        let end = try XCTUnwrap(tail.range(of: "let coreOutput = coreEngine.tick(input: coreInput)"))
        XCTAssertFalse(tail[..<end.lowerBound].contains("decoReadingsInvalid"), "래치가 코어 엔진 입력으로 샜다 — 표시만 바꾼다")
        let vm = try source("watch Watch App/DiveViewModel.swift")
        XCTAssertTrue(vm.contains("@Published var decoReadingsInvalidThisDive: Bool = false"))
    }

    // MARK: - [3] 표시

    @MainActor
    private func screen(ndl: Int = 12, decoRequired: Bool = false, invalid: Bool = false, unavailable: Bool = false,
                        ascentUnknown: Bool = false, ascentRateMps: Double = 0) -> ScubaMainScreenV2 {
        var s = ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE", depthFormatted: "20.0", maxDepth: 30, ascentRateDisplay: 0, ndl: ndl, ndlBlinking: true,
            diveTime: "20:00", avgDepth: 18, tempDisplay: 20, tankConfig: TankConfig(),
            gasEstimate: GasEstimator.estimate(tank: TankConfig(), usedLiters: 500, currentDepth: 20, heartRate: 80, baseline: PersonalBaseline()),
            heading: 0, gfLow: 0.4, gfHigh: 0.85, isDiving: true, decoRequired: decoRequired, heartRate: 80, batteryLevel: 0.8,
            batteryIconName: "battery.75", batteryColor: .green, isReadyMode: false, bottomOverride: nil, bottomPageIndex: .constant(0),
            displayConfig: .default, depthMeters: 20, firstStopDepth: 9, firstStopMinutes: 2, decoTotalMinutes: 8,
            ascentRateMps: ascentRateMps, isSafetyStopActive: false, safetyStopRemainingSeconds: 0, safetyStopDepth: 5,
            compassManager: CompassManager(), isDebugMode: false, onDebugTap: nil)
        s.decoReadingsInvalid = invalid
        s.depthDerivedValuesUnavailable = unavailable
        s.ascentRateUnknown = ascentUnknown
        return s
    }

    @MainActor
    func testALatchedDiveDrawsNdlAndTtsAsDashesInNeutralGrayOnEveryAccessor() async {
        for (ndl, deco) in [(12, false), (99, false), (3, false), (0, true)] {
            let s = screen(ndl: ndl, decoRequired: deco, invalid: true)
            let label = "NDL \(ndl) deco \(deco)"
            XCTAssertEqual(s.v5NdlText, "--", label)
            XCTAssertEqual(s.v5TTSText, "--", label)
            XCTAssertEqual(s.classicNdlText, "--", label)
            XCTAssertFalse(s.v5NdlText.contains("∞") || s.classicNdlText.contains("∞"), "무제한 기호가 남았다")
            XCTAssertEqual(s.v5ReferenceNdlColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertEqual(s.v5ReferenceNdlListColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertEqual(s.v5NdlColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertEqual(s.classicNdlColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertEqual(s.v5TTSValueColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertEqual(s.v5TTSListColor, ScubaMainScreenV2.invalidDecoValueColor, label)
            XCTAssertNil(s.v5NdlWarningSymbol, "\(label): 숨긴 값에서 파생한 경고 삼각형이 남았다")
            XCTAssertNotEqual(ScubaMainScreenV2.invalidDecoValueColor, DiveColors.v5ReferenceGreen)
            XCTAssertNotEqual(ScubaMainScreenV2.invalidDecoValueColor, DiveColors.v5ReferenceBlueLight)
            XCTAssertEqual(ScubaMainScreenV2.invalidDecoValueColor, DiveColors.v5LabelGray)
            XCTAssertTrue(s.ndlTtsTextUnavailable)
        }
        // VoiceOver는 기존 '--'를 읽는다(새 문자열 없음).
        XCTAssertEqual(ScubaMainScreenV2.ndlA11yString(shownMinutes: 12, unavailable: true), "--")
        XCTAssertEqual(ScubaMainScreenV2.ttsA11yString(minutes: 4, unavailable: true), "--")
    }

    @MainActor
    func testAValidDiveIsUnchanged() async {
        let s = screen(ndl: 12, invalid: false)
        XCTAssertEqual(s.v5NdlText, "12")
        XCTAssertNotEqual(s.v5TTSText, "--")
        XCTAssertEqual(s.v5TTSValueColor, DiveColors.v5ReferenceBlueLight)
        XCTAssertEqual(s.v5TTSListColor, .white)
        XCTAssertEqual(s.v5ReferenceNdlColor, DiveColors.v5AccentOrange)
        XCTAssertEqual(screen(ndl: 99).v5NdlText, "∞")
        XCTAssertEqual(screen(ndl: 99).v5ReferenceNdlColor, DiveColors.v5ReferenceGreen)
        XCTAssertNotNil(screen(ndl: 3).v5NdlWarningSymbol)
        XCTAssertFalse(s.ndlTtsTextUnavailable)
    }

    // 엔진이 보고하는 의무는 하한이다 — 래치 중에도 STOP AT·DECO 우선·정지 문구가 그대로 보인다. '다음 정지'도 지우지 않는다.
    @MainActor
    func testAnObligationTheEngineReportsStaysVisibleWhileLatched() async {
        let valid = screen(ndl: 0, decoRequired: true, invalid: false)
        let latched = screen(ndl: 0, decoRequired: true, invalid: true)
        XCTAssertEqual(latched.v5ReferenceStopText, valid.v5ReferenceStopText, "래치가 STOP AT을 바꿨다")
        XCTAssertTrue(latched.v5ReferenceStopText.hasSuffix(" / 2:00"), latched.v5ReferenceStopText)
        XCTAssertEqual(latched.v5DecoPriority, valid.v5DecoPriority)
        XCTAssertTrue(latched.v5DecoPriority, "감압 중 STOP AT 라벨의 빨강이 사라졌다")
        XCTAssertEqual(latched.v5StopAtText, valid.v5StopAtText)
        // 다단계 총량은 TTS다 — 래치 중에는 줄을 그리지 않는다(유효할 때는 그린다).
        var multi = screen(ndl: 0, decoRequired: true, invalid: false)
        multi.decoTotalMinutes = 20
        XCTAssertNotNil(multi.v5DecoTotalLineText)
        multi.decoReadingsInvalid = true
        XCTAssertNil(multi.v5DecoTotalLineText, "래치 중 '수면까지 N분' 문구가 남았다")
    }

    // 수심 파생값 무효(hold·복구 대기)의 '--'는 종전 그대로 — 색과 경고 표식은 일부러 그대로 둔다(래치와 다르다).
    @MainActor
    func testTheHoldPathKeepsItsOwnBehaviour() async {
        let hold = screen(ndl: 3, unavailable: true)
        XCTAssertEqual(hold.v5NdlText, "--")
        XCTAssertEqual(hold.v5TTSText, "--")
        XCTAssertNotNil(hold.v5NdlWarningSymbol, "hold의 경고 삼각형이 사라졌다 — 센서가 죽어도 감압 의무는 사실이다")
        XCTAssertEqual(hold.v5ReferenceNdlColor, DiveColors.v5AccentRed)
        XCTAssertEqual(hold.v5TTSValueColor, DiveColors.v5ReferenceBlueLight)
    }

    // ASC RATE: 속도를 모르면 '--'(화살표·색·셰브런 없이) — 래치와 독립이다.
    @MainActor
    func testAnUnknownAscentRateDrawsDashesWithoutArrowOrChevrons() async {
        let known = screen(ascentRateMps: -0.2)
        XCTAssertNotEqual(known.v5AscentReferenceValueText, "--")
        XCTAssertNotNil(known.v5AscentSymbol)
        XCTAssertGreaterThan(known.v5AscentChevronCount, 0)
        let unknown = screen(ascentUnknown: true, ascentRateMps: -0.2)
        XCTAssertEqual(unknown.v5AscentReferenceValueText, "--")
        XCTAssertEqual(unknown.classicAscentValueText, "--")
        XCTAssertNil(unknown.v5AscentSymbol)
        XCTAssertNil(unknown.classicAscentSymbol)
        XCTAssertEqual(unknown.v5AscentChevronCount, 0)
        XCTAssertTrue(unknown.ascentReadoutUnavailable)
        // 속도를 모르는 것은 NDL·TTS를 가리지 않는다.
        XCTAssertNotEqual(unknown.v5NdlText, "--")
        XCTAssertFalse(unknown.ndlTtsTextUnavailable)
    }

    // 사양: 단위(ft)에서도 같은 글자 — '--'에는 단위 변환이 끼지 않는다.
    @MainActor
    func testTheDashesDoNotDependOnTheDepthUnit() async {
        let s = screen(invalid: true)
        XCTAssertEqual(s.v5TTSText, "--")
        XCTAssertEqual(s.v5NdlText, "--")
    }

    // MARK: - [3] 소스 계약: NDL·TTS의 날 읽기가 한 술어를 우회하지 않는다

    private struct Member {
        let name: String
        let text: String
    }

    // 4칸 들여쓴 멤버(var/func/let) 단위로 나눈다. 구조체·익스텐션의 최상위 멤버 선언이다.
    private func members(_ source: String) -> [Member] {
        let regex = try! NSRegularExpression(pattern: #"^ {4}(?:@ViewBuilder\s+)?(?:private |fileprivate |static |nonisolated |final )*(?:var|func|let) ([A-Za-z0-9_]+)"#)
        var out: [Member] = []
        var currentName: String? = nil
        var buffer: [String] = []
        func flush() { if let currentName { out.append(Member(name: currentName, text: buffer.joined(separator: "\n"))) } }
        for line in source.components(separatedBy: "\n") {
            let range = NSRange(line.startIndex..., in: line)
            if let m = regex.firstMatch(in: line, range: range), let r = Range(m.range(at: 1), in: line) {
                flush()
                currentName = String(line[r])
                buffer = []
            }
            buffer.append(line)
        }
        flush()
        return out
    }

    func testNoRawNdlOrTtsReadBypassesTheLatchOnTheScreen() throws {
        let raw = try source("watch Watch App/ScubaMainScreenV2.swift")
        let stripped = SourceContractText.stripComments(raw)
        // 날 값: 엔진 NDL(shownNdl)과 TTS 계산(v5ComputedTTS · decoTotalMinutes). 읽는 멤버는 아래 목록에 있어야 하고, 목록의 멤버는
        // 모두 래치 술어(decoReadingsInvalid 또는 ndlTtsTextUnavailable)를 본문에 가져야 한다.
        let guarded: Set<String> = ["v5ReferenceNdlColor", "v5ReferenceNdlListColor", "v5NdlColor", "v5NdlWarningSymbol", "v5NdlText",
                                    "classicNdlText", "classicNdlColor", "v5TTSText", "v5DecoTotalLineText", "ascentRateCard"]
        // 술어 없이 날 값을 읽어도 되는 멤버: 값을 정의하는 곳, 접근자 자신이 거치는 순수 계산, 감압 의무(엔진 보고) 판정.
        let neutral: Set<String> = ["shownNdl", "v5ComputedTTS", "v5NdlA11yValue", "v5TTSA11yValue", "v5HasDecoStop", "v5DepthOutOfRange"]
        var offenders: [String] = []
        for m in members(stripped) {
            let readsRaw = m.text.contains("shownNdl") || m.text.contains("v5ComputedTTS")
            guard readsRaw else { continue }
            if neutral.contains(m.name) { continue }
            if guarded.contains(m.name) {
                if !(m.text.contains("decoReadingsInvalid") || m.text.contains("ndlTtsTextUnavailable")) {
                    offenders.append("\(m.name): 날 값을 읽는데 래치 술어가 없다")
                }
                continue
            }
            offenders.append("\(m.name): 목록에 없는 멤버가 NDL·TTS 날 값을 읽는다")
        }
        XCTAssertTrue(offenders.isEmpty, offenders.joined(separator: "\n"))
        // 글자 접근자의 본문 고정.
        let compact = SourceContractText.compact(raw)
        XCTAssertTrue(compact.contains("var ndlTtsTextUnavailable: Bool { depthDerivedValuesUnavailable || decoReadingsInvalid }"))
        XCTAssertTrue(compact.contains("var v5TTSText: String { ndlTtsTextUnavailable ? \"--\" : \"\\(v5ComputedTTS)\" }"))
        XCTAssertTrue(compact.contains("Text(Self.ndlA11yString(shownMinutes: shownNdl, unavailable: ndlTtsTextUnavailable))"))
        XCTAssertTrue(compact.contains("Text(Self.ttsA11yString(minutes: v5ComputedTTS, unavailable: ndlTtsTextUnavailable))"))
        XCTAssertTrue(compact.contains("ndlTtsTextUnavailable ? Text(classicNdlText) : v5NdlA11yValue"))
    }

    func testTheComponentsNeverReadNdlOrTtsRaw() throws {
        for relative in ["watch Watch App/Components/V5/ScubaMainScreenV2+V5SwipeCards.swift",
                         "watch Watch App/Components/Datum/DatumClassicScreen.swift"] {
            let src = SourceContractText.stripComments(try source(relative))
            XCTAssertFalse(src.contains("shownNdl"), "\(relative): 컴포넌트가 NDL 날 값을 읽는다 — 호출부 접근자만 거쳐야 한다")
            XCTAssertFalse(src.contains("v5ComputedTTS"), "\(relative): 컴포넌트가 TTS 날 값을 읽는다")
        }
        // 컴포넌트는 글자·색·삼각형을 호출부에서 받는다 — 호출부의 값이 래치를 거친다.
        let host = SourceContractText.compact(try source("watch Watch App/ScubaMainScreenV2.swift"))
        XCTAssertTrue(host.contains("ndlText: classicNdlText, ndlColor: v5ReferenceNdlColor, ndlWarningSymbol: v5NdlWarningSymbol, ndlBlinking: ndlBlinking && !decoReadingsInvalid, ndlA11yValue: classicNdlA11yValue"),
                      "Datum 클래식이 NDL을 래치를 거치지 않고 받는다")
        XCTAssertTrue(host.contains("ttsText: v5TTSText, ttsA11yValue: v5TTSA11yValue,"))
        XCTAssertTrue(host.contains("ttsColor: v5TTSValueColor"))
    }

    // 문자열 리터럴(그 안의 `\( … )` 보간 포함)의 끝 다음 인덱스. start = 여는 따옴표의 인덱스.
    private func indexAfterString(_ chars: [Character], from start: Int) -> Int {
        var k = start + 1
        while k < chars.count {
            if chars[k] == "\\", k + 1 < chars.count {
                k = chars[k + 1] == "(" ? indexAfterBalanced(chars, from: k + 2) : k + 2
            } else if chars[k] == "\"" {
                return k + 1
            } else {
                k += 1
            }
        }
        return k
    }

    // 짝이 맞는 닫는 괄호 다음 인덱스. start = 여는 괄호 다음 인덱스(문자열 안의 괄호는 건너뛴다).
    private func indexAfterBalanced(_ chars: [Character], from start: Int) -> Int {
        var depth = 1
        var k = start
        while k < chars.count {
            if chars[k] == "\"" { k = indexAfterString(chars, from: k); continue }
            if chars[k] == "(" { depth += 1 } else if chars[k] == ")" { depth -= 1; if depth == 0 { return k + 1 } }
            k += 1
        }
        return k
    }

    // `name(` 호출 하나를 짝이 맞는 `)`까지 지운다(문자열 리터럴과 그 안의 `\( … )` 보간을 건너뛴다). 지운 호출 수를 함께 돌려준다.
    private func removingCalls(named name: String, from text: String) -> (text: String, removed: Int) {
        let chars = Array(text)
        let needle = Array(name + "(")
        var out = String()
        var removed = 0
        var i = 0
        while i < chars.count {
            if i + needle.count <= chars.count, Array(chars[i..<(i + needle.count)]) == needle {
                removed += 1
                i = indexAfterBalanced(chars, from: i + needle.count)
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return (out, removed)
    }

    // `Text(` 호출의 본문(짝이 맞는 `)` 앞까지, 문자열 안의 보간 포함)을 모두 모은다 — 글자를 그리는 자리에서 NDL·TTS 날 값을 읽는지 보려고.
    //   앞이 식별자 문자인 `…Text(`(다른 이름)은 건너뛴다.
    private func textCallBodies(in text: String) -> [String] {
        let chars = Array(text)
        let needle = Array("Text(")
        var bodies: [String] = []
        var i = 0
        while i + needle.count <= chars.count {
            let isCall = Array(chars[i..<(i + needle.count)]) == needle
                && (i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber || chars[i - 1] == "_"))
            guard isCall else { i += 1; continue }
            let end = indexAfterBalanced(chars, from: i + needle.count)
            bodies.append(String(chars[(i + needle.count)..<max(i + needle.count, end - 1)]))
            i = end
        }
        return bodies
    }

    func testTheDiveMainViewSurfacesThatPrintNdlOrTtsAreGuarded() throws {
        let raw = SourceContractText.stripComments(try source("watch Watch App/DiveMainView.swift"))
        let guardToken = "decoReadingsInvalidForDisplay"
        // 지금 그려지는 면: 종료 확인창의 계기 줄, 클래식 감압 카드(bottomOverride).
        let live: Set<String> = ["diveEndPromptContent", "decoBottomCard"]
        // 어디에서도 참조되지 않는 구 화면과 로그 줄. (본 화면·AOD의 호스트는 여기 없다 — 아래에서 VNext 호출만 빼고 본문 전체를 본다.)
        let unreachable: Set<String> = ["ndlFooterZone", "decoStopView", "compassView", "statsView", "tissueView",
                                        "applyDecoResult", "displayTTSMinutes", "decoStopMinutesDisplayText"]
        // 지금 그려지는 호스트: 본 화면(scubaUltraDiveComputerView), AOD 래퍼(aodMainView — VNext로 갈라지는 얇은 분기)와 **Release의 AOD 본문**(legacyAODMainView).
        //   VNext(opt-in `-uirVNext`, Release 꺼짐)로 넘기는 인자 목록은 그 렌더러의 입력일 뿐이다. 그 호출을 빼고 나머지를 본다 —
        //   호스트 통째로 면제하면 여기에 날 NDL·TTS 줄을 더해도 모든 테스트가 통과한다. 래퍼만 보면 AOD를 실제로 그리는 본문이 검사 밖에 남는다.
        let hosts = ["scubaUltraDiveComputerView", "aodMainView", "legacyAODMainView"]
        let tokens = ["displayedNDL >= 99", "decoStopMinutesDisplayText", "displayTTSMinutes", "decoInstrumentText"]
        // 글자를 그리는 `Text(` 호출 안에서 읽으면 안 되는 날 값. 호스트가 아닌 멤버(새로 더한 배지·오버레이 포함)도 이 표현을 `Text(` 안에서 읽으면 목록에 있어야 한다.
        let rawReadPattern = try NSRegularExpression(pattern: #"displayedNDL|decoStopMinutes|displayTTSMinutes|ttsMinutes|presentation\.ndl|\bndl\b"#)
        var offenders: [String] = []
        for m in members(raw) {
            let (text, removed) = removingCalls(named: "VNextDiveScreen", from: m.text)
            if hosts.contains(m.name) {
                // VNext 호출은 본 화면과 AOD 래퍼에 하나씩이고, AOD 본문에는 없다.
                let expectedVNextCalls = m.name == "legacyAODMainView" ? 0 : 1
                if removed != expectedVNextCalls { offenders.append("\(m.name): VNextDiveScreen 호출이 \(removed)개다(\(expectedVNextCalls)개여야 한다)") }
                // 호스트가 NDL·TTS를 직접 읽는 곳은 ScubaMainScreenV2로 넘기는 인자뿐이다 — 그 글자는 화면이 래치를 거쳐 그린다.
                let allowedNdl = m.name == "aodMainView" ? 0 : 1
                if text.components(separatedBy: "displayedNDL").count - 1 != text.components(separatedBy: "ndl: displayedNDL,").count - 1
                    || text.components(separatedBy: "ndl: displayedNDL,").count - 1 != allowedNdl {
                    offenders.append("\(m.name): displayedNDL을 `ndl: displayedNDL,` 인자 \(allowedNdl)곳 밖에서 읽는다")
                }
                let tts = text.components(separatedBy: "displayTTSMinutes").count - 1
                    + text.components(separatedBy: "ttsMinutes").count - 1
                    + text.components(separatedBy: "decoStopMinutesDisplayText").count - 1
                if tts != 0 { offenders.append("\(m.name): VNext 호출 밖에서 TTS를 읽는다") }
                let stopMinutes = text.components(separatedBy: "decoStopMinutes").count - 1
                let stopMinutesArgs = text.components(separatedBy: "decoTotalMinutes: decoStopMinutes,").count - 1
                if stopMinutes != stopMinutesArgs { offenders.append("\(m.name): decoStopMinutes를 `decoTotalMinutes:` 인자 밖에서 읽는다") }
            }
            // 호스트가 아닌 멤버가 `Text(` 안에서 NDL·TTS 날 값을 읽으면 — 토큰 표현이 없어도 — 목록에 있어야 한다.
            let printsRawInText = !hosts.contains(m.name) && textCallBodies(in: text).contains {
                rawReadPattern.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
            }
            guard printsRawInText || tokens.contains(where: { text.contains($0) }) else { continue }
            if live.contains(m.name) {
                if !text.contains(guardToken) { offenders.append("\(m.name): 그려지는 면인데 \(guardToken)를 거치지 않는다") }
            } else if !unreachable.contains(m.name) {
                offenders.append("\(m.name): 목록에 없는 멤버가 NDL·TTS를 찍는다")
            }
        }
        XCTAssertTrue(offenders.isEmpty, offenders.joined(separator: "\n"))
        // 세 호스트가 실제로 검사 대상이다(멤버를 못 찾아 아무것도 보지 않고 통과하지 않는다).
        let found = Set(members(raw).map(\.name))
        for host in hosts { XCTAssertTrue(found.contains(host), "\(host) 멤버를 찾지 못했다 — 이 검사가 아무것도 보지 않는다") }
        // 호출 제거기의 자체 확인: 중첩 괄호와 문자열 안의 괄호·보간을 건너뛴다.
        let probe = removingCalls(named: "F", from: "a F(x, g(\"y)\", \"\\(h(1))\"), z) b F(2) c")
        XCTAssertEqual(probe.removed, 2)
        XCTAssertEqual(probe.text, "a  b  c")
        // `Text(` 본문 추출기의 자체 확인: 보간과 중첩 호출을 한 본문으로 모으고, 다른 이름의 `…Text(`는 건너뛴다.
        let textProbe = textCallBodies(in: "x Text(\"a \\(f(1))\") y SubText(\"no\") z Text(g(\"b)\"))")
        XCTAssertEqual(textProbe, ["\"a \\(f(1))\"", "g(\"b)\")"])
        // AOD 래퍼는 VNext 호출을 빼면 `legacyAODMainView`로 가는 분기뿐이다 — 거기에 수식어·오버레이를 달아 날 값을 그리지 못한다.
        let wrapper = try XCTUnwrap(members(raw).first { $0.name == "aodMainView" })
        let wrapperShell = SourceContractText.compact(removingCalls(named: "VNextDiveScreen", from: wrapper.text).text)
        XCTAssertTrue(wrapperShell.hasPrefix("private var aodMainView: some View { if UIRenewal.phase4WatchRenderer { } else { legacyAODMainView } }"),
                      "AOD 래퍼가 VNext 분기와 legacyAODMainView 참조 말고 다른 것을 그린다: \(wrapperShell)")
        // 래퍼 멤버의 끝에는 다음 멤버의 `@ViewBuilder` 속성 줄이 딸려 올 수 있다(선언 순서에 따라 없을 수도 있다) — 그 밖의 본문은 없다.
        let wrapperRest = wrapperShell.dropFirst("private var aodMainView: some View { if UIRenewal.phase4WatchRenderer { } else { legacyAODMainView } }".count)
            .trimmingCharacters(in: .whitespaces)
        XCTAssertTrue(wrapperRest.isEmpty || wrapperRest == "@ViewBuilder", "AOD 래퍼 뒤에 다른 본문이 있다: \(wrapperShell)")
        let compact = SourceContractText.compact(raw)
        XCTAssertTrue(compact.contains("private var decoReadingsInvalidForDisplay: Bool { isDiving && vm.decoReadingsInvalidThisDive }"))
        XCTAssertTrue(compact.contains("ttsMinutes: displayTTSMinutes, ttsInvalid: decoReadingsInvalidForDisplay"))
        // 멤버 본문에 토큰이 하나라도 있으면 통과하던 틈: 그려지는 두 면의 글자와 색 표현식을 하나씩 고정한다.
        //   (래치 글자를 지워도 색 줄의 토큰이 남아 통과하던 변이를 막는다 — 글자·색 어느 한쪽만 지워도 실패한다.)
        XCTAssertTrue(compact.contains("Text(decoReadingsInvalidForDisplay ? \"--\" : decoStopMinutesDisplayText)"),
                      "클래식 감압 카드의 TOTAL 글자가 래치를 거치지 않는다 — 수심을 잃은 다이브가 총 감압 시간을 숫자로 그린다")
        XCTAssertTrue(compact.contains(".foregroundColor(decoReadingsInvalidForDisplay ? ScubaMainScreenV2.invalidDecoValueColor : (decoStopMinutes > 10 ? DiveColors.deco : DiveColors.ndlWarning))"),
                      "클래식 감압 카드의 TOTAL 색이 래치를 거치지 않는다")
        XCTAssertTrue(compact.contains("Text(\"NDL \\(decoReadingsInvalidForDisplay ? \"--\" : (displayedNDL >= 99 ? \"∞\" : \"\\(displayedNDL)\"))\")"),
                      "종료 확인창의 NDL 글자가 래치를 거치지 않는다 — 수심을 잃은 다이브가 NDL을 숫자로 그린다")
        XCTAssertTrue(compact.contains(".foregroundColor(decoReadingsInvalidForDisplay ? ScubaMainScreenV2.invalidDecoValueColor : DiveColors.ndlColor(for: displayedNDL))"),
                      "종료 확인창의 NDL 색이 래치를 거치지 않는다")
        // 두 호출부(본 화면·AOD) 모두 같은 입력을 넘긴다 — 합계가 아니라 **면마다**: 한 면에서 지우고 다른 면에 두 번 쓰는 변이를 막는다.
        let latchArgument = "decoReadingsInvalid: isDiving && vm.decoReadingsInvalidThisDive"
        let unknownArgument = "ascentRateUnknown: isDiving && vm.presentation.ascentRateUnknown"
        for host in ["scubaUltraDiveComputerView", "legacyAODMainView"] {
            let body = SourceContractText.compact(try XCTUnwrap(members(raw).first { $0.name == host }).text)
            XCTAssertEqual(body.components(separatedBy: latchArgument).count - 1, 1,
                           "\(host): ScubaMainScreenV2 호출이 래치를 넘기지 않는다 — 이 면이 NDL·TTS를 숫자로 그린다")
            XCTAssertEqual(body.components(separatedBy: unknownArgument).count - 1, 1,
                           "\(host): ScubaMainScreenV2 호출이 '속도 모름'을 넘기지 않는다")
        }
        XCTAssertEqual(compact.components(separatedBy: latchArgument).count - 1, 2,
                       "ScubaMainScreenV2 호출부 두 곳(본 화면·AOD)이 래치를 넘기지 않는다")
        XCTAssertEqual(compact.components(separatedBy: unknownArgument).count - 1, 2)
        XCTAssertEqual(DiveEndPromptLayout.decoInstrumentText(ceiling: "3.0", stop: "3", unit: "m", ttsMinutes: 4, ttsInvalid: true),
                       "CEIL 3.0m · STOP 3m · TTS --MIN", "종료 확인창 감압 줄이 TTS를 '--'로 그리지 않는다(천장·정지는 그대로)")
        XCTAssertEqual(DiveEndPromptLayout.decoInstrumentText(ceiling: "3.0", stop: "3", unit: "m", ttsMinutes: 4),
                       "CEIL 3.0m · STOP 3m · TTS 4MIN")
    }
}
