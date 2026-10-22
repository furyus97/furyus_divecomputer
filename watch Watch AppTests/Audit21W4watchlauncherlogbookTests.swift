//
//  Audit21W4watchlauncherlogbookTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 점검) W4 — 워치 런처·온보딩·설정·로그북·로그 상세.
//
//  두 종류의 결함을 고정한다.
//   1. **잘림.** 한 줄 + 축소는 보장이 아니었다 — 런처 비행금지 줄(9개 로케일에서 카운트다운 자체가 '…'),
//      설정 요약(DNF는 영어 포함 12개 로케일), 로그북 저장 실패 배너, 온보딩 PPO₂ 안전 문구.
//      폭은 근사하지 않는다(FreediveCompactLabelTests의 교훈) — 워치 런타임 UIFont(SF Compact)로 잰다.
//      줄 수는 공백 단위 탐욕 배치로 센다. SwiftUI는 하이픈·슬래시 뒤에서도 끊을 수 있어 실제 줄 수는 같거나 적다.
//   2. **없는 값·틀린 값을 실측처럼.** 로그 번호 재사용(삭제 후), NDL 99(무제한 센티넬)를 '99 min'으로,
//      샘플 없는 복구 로그의 '상승 0.0', 끝난 스쿠버 다이브의 'Recording…', 프리다이브 3페이지의 빈 카드.
//
//  #filePath는 헬퍼의 기본 인자로만 받는다 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

@MainActor
final class Audit21W4watchlauncherlogbookTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App").appendingPathComponent(name),
                   encoding: .utf8)
    }

    /// 주석 줄을 걷어내고 공백을 한 칸으로 — 소스 계약 비교용.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func font(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    private func width(_ s: String, _ f: UIFont, kern: CGFloat = 0) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: f, .kern: kern]).width
    }

    /// 탐욕 줄바꿈 줄 수. 공백 없는 CJK는 글자 단위. 한 토큰이 폭보다 넓으면 nil(=단어 중간에서 끊긴다).
    private func lineCount(_ text: String, _ f: UIFont, width limit: CGFloat, locale: String) -> Int? {
        var lines = 0
        for paragraph in text.components(separatedBy: "\n") {
            let tokens: [String] = cjk.contains(locale) ? paragraph.map(String.init)
                                                        : paragraph.split(separator: " ").map(String.init)
            let joiner = cjk.contains(locale) ? "" : " "
            var current = ""
            lines += 1
            for t in tokens {
                if width(t, f) > limit { return nil }
                let candidate = current.isEmpty ? t : current + joiner + t
                if width(candidate, f) <= limit { current = candidate } else { lines += 1; current = t }
            }
        }
        return lines
    }

    // MARK: - #115 · #120 런처 비행금지 줄

    /// 라벨과 남은 시간은 각자 한 줄을 갖는다. 라벨은 축소 없이, 값은 fixedSize로 — 가장 긴 값 '23h 59min'.
    func testNoFlyStripLabelAndValueFitTheirOwnLinesInEveryLocale() throws {
        let column = LauncherLayout.noFlyTextColumnWidth
        let labelFont = font(LauncherLayout.noFlyLabelSize, .heavy)
        let valueFont = UIFont.monospacedSystemFont(ofSize: LauncherLayout.noFlyValueSize, weight: .bold)
        for loc in locales {
            let label = try value("label.no_fly_time", loc)
            XCTAssertLessThanOrEqual(width(label, labelFont), column,
                                     "\(loc) '\(label)': 비행금지 라벨이 한 줄 폭 \(column)pt를 넘는다")
            let longest = "23\(try value("unit.hour", loc)) 59\(try value("unit.minute", loc))"
            XCTAssertLessThanOrEqual(width(longest, valueFont), column,
                                     "\(loc) '\(longest)': 남은 비행금지 시간이 한 줄에 들어가지 않는다 — 요약을 닫은 뒤 유일한 표시다")
        }
    }

    func testNoFlyStripStacksLabelOverAFixedSizeValue() throws {
        let s = compact(try source("WatchRootView.swift"))
        let a = try XCTUnwrap(s.range(of: "@ViewBuilder private func noFlyStripBody(now: Date) -> some View {"))
        let body = String(s[a.upperBound...].prefix(1800))
        XCTAssertTrue(body.contains("VStack(alignment: .leading, spacing: 1) { Text(\"label.no_fly_time\".localized)"),
                      "라벨과 값이 다시 한 줄 HStack에 섰다 — 9개 로케일에서 둘 중 하나가 잘린다")
        XCTAssertTrue(body.contains(".lineLimit(1) .fixedSize() }"), "남은 시간이 fixedSize가 아니다 — 잘릴 수 있다")
        XCTAssertFalse(body.contains("Spacer(minLength: 4)"), "라벨과 값 사이 Spacer가 돌아왔다(한 줄 배치)")
    }

    /// 분 올림 — 남은 시간이 있으면 '0min'으로 보이지 않고, 다이브 화면 SURFACE와 같은 문구다.
    func testNoFlyTextRoundsUpAndMatchesTheSurfaceScreen() throws {
        let minute = "unit.minute".localized
        XCTAssertEqual(LauncherLayout.noFlyText(remainingSeconds: 30), "1\(minute)",
                       "창이 열려 있는 마지막 60초에 '0min'을 찍는다")
        XCTAssertEqual(LauncherLayout.noFlyText(remainingSeconds: 0.4), "1\(minute)")
        for s: TimeInterval in [1, 59, 60, 61, 119.5, 3599, 3600, 3601, 12 * 3600 + 30, 86_399] {
            XCTAssertEqual(LauncherLayout.noFlyText(remainingSeconds: s),
                           V5SurfaceModeView.formatNoFlyRemaining(Int(s.rounded(.up))),
                           "\(s)s: 런처와 SURFACE 화면이 같은 비행금지 시간을 다르게 말한다")
        }
        XCTAssertFalse(compact(try source("WatchRootView.swift")).contains("let h = total / 3600, m = (total % 3600) / 60"),
                       "분을 내림하던 런처 사본이 돌아왔다")
    }

    // MARK: - #119 · #180 · #182 런처 메뉴 행

    func testMenuRowTitlesFitOneLineAboveTheScaleFloor() throws {
        let f = font(LauncherLayout.menuRowTitleSize, .bold, rounded: true)
        let column = LauncherLayout.menuRowTextColumnWidth
        XCTAssertGreaterThanOrEqual(LauncherLayout.menuRowTitleSize * 0.7, 8, "8pt 하한")
        for loc in locales {
            for key in ["logbook.title", "settings.title"] {
                let t = try value(key, loc)
                XCTAssertLessThanOrEqual(width(t, f) * 0.7, column,
                                         "\(loc) '\(t)': 0.7배로 줄여도 \(column)pt 열에 들어가지 않는다 — '…'로 잘린다")
            }
        }
    }

    /// 설정 요약: 스쿠버(공기·EAN40)와 프리다이브 네 종목 — 모든 조합이 두 줄 안, 축소 없이.
    func testSettingsSummaryWrapsWithinTwoLinesForEveryModeAndLocale() throws {
        let f = font(LauncherLayout.menuRowSubtitleSize, .medium, rounded: true)
        let column = LauncherLayout.menuRowTextColumnWidth
        for loc in locales {
            let scuba = try value("dive_mode.scuba", loc), freedive = try value("dive_mode.freedive", loc)
            let combos: [[String]] = [
                [scuba, try value("gas.air", loc), "GF 40/85"],
                [scuba, "EAN40", "GF 40/85"],
                [freedive, try value("freedive.discipline.depth", loc)],
                [freedive, "STA"], [freedive, "DYN"], [freedive, "DNF"],
            ]
            for c in combos {
                let text = c.joined(separator: " · ")
                let n = try XCTUnwrap(lineCount(text, f, width: column, locale: loc),
                                      "\(loc) '\(text)': 한 단어가 요약 열보다 넓다")
                XCTAssertLessThanOrEqual(n, LauncherLayout.menuRowSubtitleLines,
                                         "\(loc) '\(text)': \(n)줄 — 가스·GF·종목이 잘린다")
            }
        }
    }

    func testSettingsSummaryUsesDisciplineCodesAndLocalizedAir() {
        let mode = DiveMode.freedive.localizedName
        XCTAssertEqual(LauncherLayout.settingsSummaryParts(mode: .freedive, discipline: .dynamicNoFins,
                                                           tankType: .air, oxygenPercent: 21, gfDisplay: "40/85"),
                       [mode, "DNF"], "DNF가 'Dynamic No-Fins (DNF)' 풀네임으로 돌아왔다 — 12개 로케일에서 잘렸다")
        XCTAssertEqual(LauncherLayout.settingsSummaryParts(mode: .freedive, discipline: .staticApnea,
                                                           tankType: .air, oxygenPercent: 21, gfDisplay: "40/85"),
                       [mode, "STA"])
        XCTAssertEqual(LauncherLayout.settingsSummaryParts(mode: .freedive, discipline: .depth,
                                                           tankType: .air, oxygenPercent: 21, gfDisplay: "40/85"),
                       [mode, FreediveDiscipline.depth.localizedName],
                       "수심 종목은 코드(CWT/CWTB/FIM)가 설정 하나로 정해지지 않는다 — 로컬라이즈된 이름")
        XCTAssertEqual(LauncherLayout.settingsSummaryParts(mode: .scuba, discipline: .depth,
                                                           tankType: .air, oxygenPercent: 21, gfDisplay: "40/85"),
                       [DiveMode.scuba.localizedName, "gas.air".localized, "GF 40/85"],
                       "공기가 'Air' 영어 리터럴이다 — gas.air(Luft/Воздух/공기…)")
        XCTAssertEqual(LauncherLayout.settingsSummaryParts(mode: .scuba, discipline: .depth,
                                                           tankType: .nitrox, oxygenPercent: 32, gfDisplay: "40/85")[1],
                       "EAN32")
    }

    func testMenuRowGivesTheTextColumnAllRemainingWidth() throws {
        let s = compact(try source("WatchRootView.swift"))
        let a = try XCTUnwrap(s.range(of: "private func menuRow(icon: String, title: String, subtitle: AnyView?) -> some View {"))
        let body = String(s[a.upperBound...].prefix(1400))
        XCTAssertFalse(body.contains("Spacer(minLength: DiveSpacing.xs)"),
                       "텍스트 열과 chevron 사이 Spacer가 돌아왔다 — 간격을 양쪽에 한 번씩 더 먹어 열이 ~95pt로 준다")
        XCTAssertTrue(body.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        let summary = compact(try source("WatchRootView.swift"))
        XCTAssertTrue(summary.contains(".lineLimit(LauncherLayout.menuRowSubtitleLines) .fixedSize(horizontal: false, vertical: true)"),
                      "설정 요약이 다시 한 줄 + 축소다")
        XCTAssertFalse(summary.contains(": \"Air\""), "런처 요약에 'Air' 영어 리터럴이 남아 있다")
        // 측정한 열 폭 = 뷰가 실제로 쓰는 숫자.
        XCTAssertEqual(LauncherLayout.menuRowTextColumnWidth,
                       LauncherLayout.cardWidth - 2 * LauncherLayout.menuRowHorizontalPadding
                       - LauncherLayout.menuRowIconWidth - 2 * LauncherLayout.menuRowSpacing
                       - LauncherLayout.menuRowChevronWidth)
    }

    // MARK: - #118 PPO₂ 안전 문구

    func testPPO2SafetyTextsAreNeverLineLimited() throws {
        let settings = compact(try source("WatchSettingsView.swift"))
        let w = try XCTUnwrap(settings.range(of: "Text(\"settings.ppo2.dive_warning\".localized)"))
        let warning = String(settings[w.upperBound...].prefix(220))
        XCTAssertFalse(warning.contains(".lineLimit("), "산소 독성 경고에 줄 제한이 돌아왔다 — 6개 로케일에서 '숙련 다이버 전용'이 잘린다")
        XCTAssertTrue(warning.contains(".fixedSize(horizontal: false, vertical: true)"))

        let onboarding = compact(try source("WatchOnboardingView.swift"))
        for key in ["onboarding.ppo2.desc", "onboarding.ppo2.deco_default"] {
            let r = try XCTUnwrap(onboarding.range(of: "Text(\"\(key)\".localized)"), key)
            let block = String(onboarding[r.upperBound...].prefix(260))
            XCTAssertFalse(block.contains(".lineLimit("), "\(key): 줄 제한이 NOAA 권장값을 자른다")
        }
        XCTAssertFalse(onboarding.contains(".multilineTextAlignment(.center) .lineLimit(3)"),
                       "PPO₂ 설명의 lineLimit(3)이 돌아왔다")
    }

    // MARK: - #121 · #123 · #182 온보딩

    func testOnboardingModeTitlesAreLocalizedAndFitOneLine() throws {
        let src = compact(try source("WatchOnboardingView.swift"))
        XCTAssertFalse(src.contains("Text(\"Scuba\")"), "온보딩 모드 제목이 영어 리터럴이다")
        XCTAssertFalse(src.contains("Text(\"Freediving\")"), "온보딩 모드 제목이 영어 리터럴이다")
        XCTAssertTrue(src.contains("Text(DiveMode.scuba.localizedName)"))
        XCTAssertTrue(src.contains("Text(DiveMode.freedive.localizedName)"))
        XCTAssertFalse(src.contains("? \"Air\" :"), "온보딩 가스 버튼에 'Air' 리터럴이 남아 있다")

        let f = font(OnboardingModeCardLayout.titleSize, .bold)
        let column = OnboardingModeCardLayout.textColumnWidth
        XCTAssertGreaterThanOrEqual(OnboardingModeCardLayout.titleSize * OnboardingModeCardLayout.titleMinimumScale, 8,
                                    "8pt 하한")
        for loc in locales {
            for key in ["dive_mode.scuba", "dive_mode.freedive"] {
                let t = try value(key, loc)
                XCTAssertLessThanOrEqual(width(t, f) * OnboardingModeCardLayout.titleMinimumScale, column,
                                         "\(loc) '\(t)': 한 줄 하한 축소로도 \(column)pt에 들어가지 않는다")
            }
        }
    }

    /// 설명은 감싸되 두 줄 안 — 페이지는 스크롤 없는 verticalPage 한 장이다.
    func testOnboardingModeDescriptionsWrapWithinTwoLines() throws {
        let f = font(OnboardingModeCardLayout.descriptionSize, .bold)
        for loc in locales {
            for key in ["onboarding.scuba_desc", "onboarding.freedive_desc"] {
                let t = try value(key, loc)
                let n = try XCTUnwrap(lineCount(t, f, width: OnboardingModeCardLayout.textColumnWidth, locale: loc),
                                      "\(loc) '\(t)': 한 단어가 열보다 넓다")
                XCTAssertLessThanOrEqual(n, 2, "\(loc) '\(t)': \(n)줄 — 카드가 페이지 밖으로 밀린다")
            }
        }
        let src = compact(try source("WatchOnboardingView.swift"))
        XCTAssertFalse(src.contains(".foregroundColor(DiveMode.freedive.primaryColor.opacity(0.85)) .lineLimit(1).minimumScaleFactor(0.7)"),
                       "프리다이브 설명이 다시 한 줄 0.7배(7pt, 8pt 하한 아래)다")
    }

    /// 트랜스미터가 없다 — 모드 카드가 '탱크 압력'을 기능으로 약속하면 안 된다.
    func testScubaModeCardPromisesAnEstimateNotTankPressure() throws {
        XCTAssertEqual(try value("onboarding.scuba_desc", "en"), "Decompression · Gas estimate")
        let oldPressureWords: [String: String] = [
            "en": "Tank Pressure", "ko": "탱크 압력", "de": "Flaschendruck", "ja": "タンク圧",
        ]
        for (loc, word) in oldPressureWords {
            XCTAssertFalse(try value("onboarding.scuba_desc", loc).contains(word),
                           "\(loc): 모드 카드가 여전히 탱크 압력을 약속한다 — 모든 압력은 GasEstimator 추정이다")
        }
    }

    /// 나이트록스를 고르면 정보 카드도 나이트록스를 말한다 — 그리고 공기 설명보다 길지 않다(페이지가 길어지지 않게).
    func testGasInfoCardFollowsTheSelectedGas() throws {
        let src = compact(try source("WatchOnboardingView.swift"))
        XCTAssertTrue(src.contains("Text(isNitrox ? \"gas.nitrox\".localized : \"onboarding.normal_air\".localized)"),
                      "가스 페이지 정보 카드가 가스와 무관하게 '일반 공기'를 그린다 — EAN32 바로 아래에서")
        XCTAssertTrue(src.contains("Text(isNitrox ? \"onboarding.nitrox_desc\".localized : \"onboarding.air_desc\".localized)"))

        let f = font(10, .semibold)
        let w = OnboardingModeCardLayout.gasCardTextWidth
        for loc in locales {
            let air = try XCTUnwrap(lineCount(try value("onboarding.air_desc", loc), f, width: w, locale: loc))
            let nitrox = try XCTUnwrap(lineCount(try value("onboarding.nitrox_desc", loc), f, width: w, locale: loc),
                                       "\(loc): 나이트록스 설명의 한 단어가 카드보다 넓다")
            XCTAssertLessThanOrEqual(nitrox, air, "\(loc): 나이트록스 설명이 공기 설명보다 길다 — MOD 행과 함께 페이지가 길어진다")
            XCTAssertTrue(try value("onboarding.nitrox_desc", loc).contains("MOD"), "\(loc): 설명이 아래 MOD 행을 가리키지 않는다")
        }
    }

    // MARK: - #162 · #168 로그 상세 2페이지

    func testSubDiveFallbackIsForFreediveSessionsOnly() throws {
        let s = compact(try source("DiveLogDetailView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var depthGraphPage: some View {"))
        let body = String(s[a.upperBound...].prefix(700))
        XCTAssertTrue(body.contains("if isFreedive { if !freediveUsesDepth || dive.depthSamples.count < 2 { freediveSubDiveCard }"),
                      "샘플이 2개 미만인 스쿠버 로그가 프리다이브 'Session / Recording…' 카드로 빠진다")
        XCTAssertTrue(body.contains("} else { scubaDepthGraph }"), "스쿠버는 항상 수심 그래프(빈 경우 그래프가 스스로 말한다)")
        XCTAssertFalse(s.contains("\"freedive.profile.pending\""),
                       "저장된 로그에 라이브 문구 'Recording…'이 남아 있다 — 끝난 다이브가 '기록 중'이라고 말한다")
        XCTAssertTrue(s.contains("emptyText: dive.depthProfileMovedToiPhone ? \"log.depth_on_iphone\".localized : \"log.no_depth_data\".localized"),
                      "보존 정리된 로그가 '수심 데이터 없음'이라고 말한다 — 정리는 로그를 지우지 않았다")
    }

    func testDepthGraphMaxLabelIsLocalized() throws {
        XCTAssertFalse(compact(try source("DepthGraphView.swift")).contains("\"Max \""),
                       "수심 그래프의 대표 수치 앞에 영어 'Max '가 남아 있다")
        let metric = DepthGraphView.maxDepthLabel(maxDepthMeters: 18.5, unit: .meters)
        XCTAssertEqual(metric, "label.max".localized + " " + UnitConversion.decimal(18.5, fractionDigits: 1) + "m")
        let feet = DepthGraphView.maxDepthLabel(maxDepthMeters: 18.0, unit: .feet)
        XCTAssertEqual(feet, "label.max".localized + " " + UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: 18.0),
                                                                                 fractionDigits: 0) + "ft",
                       "피트는 정수")
    }

    // MARK: - #163 · #173 로그 상세 3페이지 값

    func testNdlSentinelReadsAsUnlimitedAndUnknownAsDash() {
        XCTAssertEqual(DiveLogRecordText.ndlText(ndlMin: 99, known: true), "∞",
                       "99는 DecoEngine의 '무제한' 센티넬이다 — 라이브 화면은 ∞, 로그는 초록 '99 min'이었다")
        XCTAssertEqual(DiveLogRecordText.ndlText(ndlMin: 140, known: true), "∞")
        XCTAssertEqual(DiveLogRecordText.ndlText(ndlMin: 12, known: true), "12 min",
                       "NDL 단위는 리터럴 min — 오너 결정(InstrumentUnitConventionTests), 로그만 바꾸면 화면마다 갈라진다")
        XCTAssertEqual(DiveLogRecordText.ndlText(ndlMin: 99, known: false), "—",
                       "샘플 없이 저장된 로그(크래시 복구)는 NDL을 모른다")
    }

    func testMaxAscentPrintsWholeFeetAndDashWhenUnknown() {
        XCTAssertEqual(DiveLogRecordText.ascentText(metersPerMinute: 9.0, unit: .feet, known: true),
                       "\(UnitConversion.decimal(9.0 * UnitConversion.metersPerMinToFeetPerMin, fractionDigits: 0)) ft/min",
                       "피트 상승 속도에 소수가 붙는다('29.5 ft/min') — 같은 화면의 수심은 정수 피트")
        XCTAssertEqual(DiveLogRecordText.ascentText(metersPerMinute: 9.24, unit: .meters, known: true),
                       "\(UnitConversion.decimal(9.24, fractionDigits: 1)) m/min")
        XCTAssertEqual(DiveLogRecordText.ascentText(metersPerMinute: 0, unit: .meters, known: false), "—",
                       "샘플 없는 복구 로그가 '0.0 m/min'을 실측처럼 찍는다")
    }

    /// '모른다'는 샘플 배열이 **비어 있는 채로 저장된** 로그뿐 — 보존 정리(데이터 nil)는 요약이 실측이다.
    func testSampleDerivedSummaryKnowledge() {
        XCTAssertFalse(DiveLogRecordText.sampleDerivedSummaryIsKnown(depthSamplesData: Data("[]".utf8), sampleCount: 0),
                       "빈 버퍼로 저장된 복구 로그의 상승 0 · NDL 99를 실측으로 읽는다")
        XCTAssertTrue(DiveLogRecordText.sampleDerivedSummaryIsKnown(depthSamplesData: nil, sampleCount: 0),
                      "보존 정리는 1Hz 수심만 비운다 — 요약은 저장 당시 실측이다")
        XCTAssertTrue(DiveLogRecordText.sampleDerivedSummaryIsKnown(depthSamplesData: Data("[1]".utf8), sampleCount: 1800))
    }

    func testExtraStatsCardUsesTheKnownGateAndNeverCollapses() throws {
        let s = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(s.contains("value: logFmtAscent(dive.maxAscentRate, known: summaryKnown)"))
        XCTAssertTrue(s.contains("value: DiveLogRecordText.ndlText(ndlMin: dive.ndlMin, known: summaryKnown)"))
        XCTAssertFalse(s.contains("value: \"\\(dive.ndlMin) min\""), "NDL 99가 다시 '99 min'으로 찍힌다")
        XCTAssertTrue(s.contains("color: summaryKnown ? DiveColors.ndlColor(for: dive.ndlMin) : Color(white: 0.7))"),
                      "모르는 NDL('—')에 상태 색을 칠한다 — 의미 색은 상태 술어 뒤에서만")
    }

    // MARK: - #165 프리다이브 3페이지

    func testExtraPageIsBuiltOnlyWhenItHasContent() throws {
        XCTAssertFalse(DiveLogDetailPages.showsExtraPage(isFreedive: true, heartRateSampleCount: 0, hasLocation: false),
                       "프리다이브 세션(두 저장 지점 모두 heartRateSamples: [])의 3페이지가 회색 점 하나다")
        XCTAssertTrue(DiveLogDetailPages.showsExtraPage(isFreedive: true, heartRateSampleCount: 0, hasLocation: true),
                      "입수 GPS가 있으면 지도가 3페이지의 내용이다")
        XCTAssertFalse(DiveLogDetailPages.extraStatsHasRows(isFreedive: true, heartRateSampleCount: 0))
        XCTAssertTrue(DiveLogDetailPages.showsExtraPage(isFreedive: false, heartRateSampleCount: 0, hasLocation: false),
                      "스쿠버는 최대 상승 · 최저 NDL 행이 항상 있다")
        XCTAssertTrue(DiveLogDetailPages.extraStatsHasRows(isFreedive: true, heartRateSampleCount: 30))

        let s = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(s.contains("if DiveLogDetailPages.showsExtraPage(isFreedive: isFreedive, heartRateSampleCount: dive.heartRateSamples.count, hasLocation: dive.hasLocation) { extraInfoPage .tag(2) }"),
                      "3페이지가 내용과 무관하게 항상 만들어진다")
        XCTAssertTrue(s.contains("if extraStatsHasRows { extraStatsCard }"), "행 없는 통계 카드를 그린다")
    }

    // MARK: - #174 시작 시각 라벨

    func testStartTimeRowUsesADedicatedLabel() throws {
        let s = compact(try source("DiveLogDetailView.swift"))
        XCTAssertTrue(s.contains("detailRow(icon: \"clock\", label: \"log.start_time\".localized,"))
        XCTAssertFalse(s.contains("label: \"common.start\".localized"),
                       "시작 시각 행이 Start 버튼 동사(Iniciar/Démarrer/Başlat)로 라벨링된다")
        for loc in locales {
            XCTAssertNotEqual(try value("log.start_time", loc), try value("common.start", loc),
                              "\(loc): 시작 시각 라벨이 버튼 동사와 같다")
        }
    }

    // MARK: - #171 · #172 로그 행 표기

    func testDateCarriesTheYearOnlyOutsideTheCurrentYear() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        let now = cal.date(from: DateComponents(year: 2026, month: 9, day: 22, hour: 12))!
        let lastYear = cal.date(from: DateComponents(year: 2025, month: 9, day: 22, hour: 12))!
        let thisYear = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 12))!
        let yesterday = cal.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 23))!

        let old = DiveLogRecordText.relativeDate(lastYear, now: now, calendar: cal, locale: locale)
        XCTAssertTrue(old.contains("2025"), "작년 다이브가 연도 없이 '\(old)'이다 — 올해 같은 날과 구분되지 않는다")
        let recent = DiveLogRecordText.relativeDate(thisYear, now: now, calendar: cal, locale: locale)
        XCTAssertFalse(recent.contains("2026"), "올해 다이브에 연도가 붙었다('\(recent)') — 목록 행 폭만 먹는다")
        XCTAssertEqual(DiveLogRecordText.relativeDate(now, now: now, calendar: cal, locale: locale), "logbook.today".localized)
        XCTAssertEqual(DiveLogRecordText.relativeDate(yesterday, now: now, calendar: cal, locale: locale),
                       "logbook.yesterday".localized)
    }

    func testRowDurationNeverFloorsAShortSessionToZero() {
        XCTAssertEqual(DiveLogRecordText.rowDurationText(duration: 55, isFreedive: true), "0:55",
                       "55초 STA가 '0min'으로 찍힌다 — 같은 행의 대표값은 '0:55'")
        XCTAssertEqual(DiveLogRecordText.rowDurationText(duration: 119, isFreedive: true), "1:59",
                       "1:59가 '1min'으로 내림된다")
        XCTAssertEqual(DiveLogRecordText.rowDurationText(duration: 45, isFreedive: false), "0:45",
                       "1분 미만 스쿠버가 '0min'이다")
        XCTAssertEqual(DiveLogRecordText.rowDurationText(duration: 2700, isFreedive: false), "45\("unit.minute".localized)")
    }

    // MARK: - #164 로그 번호

    /// #1…#5에서 #2를 지우면 수는 4 — 종전 규칙(수 + 1)은 다음 다이브를 #5로 저장해 '#5'가 둘이 됐다.
    func testNextDiveNumberNeverReusesANumberAfterDelete() {
        XCTAssertEqual(DiveLogStore.nextDiveNumber(persistedMax: 5, queuedNumbers: []), 6,
                       "삭제로 생긴 빈 번호를 다시 쓴다 — 목록에 같은 번호가 둘")
        XCTAssertEqual(DiveLogStore.nextDiveNumber(persistedMax: nil, queuedNumbers: []), 1)
        XCTAssertEqual(DiveLogStore.nextDiveNumber(persistedMax: 5, queuedNumbers: [6]), 7,
                       "저장 대기 중인 다이브가 이미 받은 번호와 겹친다")
        XCTAssertEqual(DiveLogStore.nextDiveNumber(persistedMax: 3, queuedNumbers: [8, 4]), 9)
    }

    func testDiveNumberIsAssignedOnceAndCarriedThroughRetries() throws {
        let s = compact(try source("DiveLogStore.swift"))
        XCTAssertFalse(s.contains("let diveNumber = (fetchDiveCount() ?? 0) + 1"),
                       "로그 번호가 다시 '레코드 수 + 1'이다 — 삭제 후 번호가 겹친다")
        XCTAssertTrue(s.contains("let diveNumber = queued.diveNumber ?? nextDiveNumber(in: context)"),
                      "재시도·백업 flush가 번호를 새로 받는다 — 나중에 저장된 다이브보다 뒤 번호가 된다")
        XCTAssertTrue(s.contains("var pending = queued if !SwiftDataStoreHealth.isEphemeral { pending.diveNumber = diveNumber rememberDiveNumber(diveNumber, for: pending.id) }"),
                      "번호가 새겨지지 않거나, 인메모리 스토어에서 계산한 번호가 백업에 새겨진다(리뷰 반영)")
    }

    /// 새 필드는 옵셔널이라 구 빌드 백업(diveNumber 키 없음)이 그대로 디코드된다 — 백업이 유일본일 수 있다.
    func testLegacyPendingBackupWithoutDiveNumberStillDecodes() throws {
        let legacy = """
        {"startTime":780000000,"endTime":780002400,"duration":2400,"diveMode":"scuba","maxDepth":18.5,
         "avgDepth":11.2,"temperature":24,"maxAscentRate":8.4,"ndlMin":31,
         "depthSamples":[{"timestamp":0,"depth":0.5}],"heartRateSamples":[{"timestamp":0,"bpm":88}],
         "id":"6B1D2A40-1F55-4C57-9C2B-2B1E0E6D7A11","gfLow":40,"gfHigh":85}
        """
        let decoded = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.diveNumber, "구 백업은 번호가 없다 — 첫 저장 시도에서 받는다")
        XCTAssertEqual(decoded.ndlMin, 31)

        var numbered = decoded
        numbered.diveNumber = 7
        let round = try JSONDecoder().decode(DiveLogStore.PendingDiveLog.self, from: JSONEncoder().encode(numbered))
        XCTAssertEqual(round.diveNumber, 7, "백업에 번호가 실리지 않는다 — 다음 실행의 flush가 새 번호를 받는다")
    }

    // MARK: - #170 삭제 실패

    func testFailedDeleteIsSurfacedAndNotKoreanOnly() throws {
        let store = compact(try source("DiveLogStore.swift"))
        XCTAssertTrue(store.contains("func deleteDiveLog(id: UUID) -> Bool {"), "삭제가 성공 여부를 돌려주지 않는다")
        XCTAssertFalse(store.contains("다이브 로그를 삭제하지 못했습니다"), "삭제 실패 문구가 한국어 리터럴이다")
        XCTAssertFalse(store.contains("다이브 로그를 확인하지 못했습니다"), "삭제 실패 문구가 한국어 리터럴이다")
        let book = compact(try source("WatchLogbookView.swift"))
        XCTAssertTrue(book.contains("if let dive = pendingDeleteDive, !DiveLogStore.shared.deleteDiveLog(id: dive.id) { WKInterfaceDevice.current().play(.failure)"),
                      "삭제 실패가 조용히 삼켜진다 — 다이얼로그만 닫히고 행은 그대로")
        XCTAssertTrue(book.contains(".alert(\"logbook.delete.failed_title\".localized, isPresented: $showDeleteFailed)"))
    }

    // MARK: - #167 · #169 로그북 배너 · 빈 상태

    func testUnsavedBannerTextsWrapWithinTheirBudgetInEveryLocale() throws {
        let column = LogbookEmptyState.bannerTextColumnWidth
        let titleFont = font(10, .bold), retryFont = font(10, .medium)
        for loc in locales {
            let title = String(format: try value("logbook.unsaved.title", loc), 12)
            let retry = try value("logbook.unsaved.retry_now", loc)
            for (text, f) in [(title, titleFont), (retry, retryFont)] {
                let n = try XCTUnwrap(lineCount(text, f, width: column, locale: loc), "\(loc) '\(text)': 한 단어가 배너보다 넓다")
                XCTAssertLessThanOrEqual(n, LogbookEmptyState.bannerLines, "\(loc) '\(text)': \(n)줄")
            }
        }
        let s = compact(try source("WatchLogbookView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var unsavedDivesBanner: some View {"))
        // 배너 본문만 — 다음 선언(격리 고지 행, 자체 lineLimit(3))에서 자른다.
        let rest = s[a.upperBound...]
        let end = rest.range(of: "private var ")?.lowerBound ?? rest.endIndex
        let body = String(rest[..<end])
        XCTAssertFalse(body.contains(".lineLimit("), "배너 문구에 줄 제한이 돌아왔다 — de/fr/nl/ru/tr에서 '탭하여 재시도'가 잘린다")
        XCTAssertFalse(body.contains("Spacer()"), "배너 텍스트 열과 화살표 사이 Spacer가 돌아왔다")
    }

    func testEmptyStateScrollsAndYieldsToTheUnsavedBanner() throws {
        XCTAssertTrue(LogbookEmptyState.showsEmptyCopy(unsavedCount: 0))
        XCTAssertFalse(LogbookEmptyState.showsEmptyCopy(unsavedCount: 1),
                       "'기록 없음 — 첫 다이빙을 시작하세요'가 '저장 안 된 다이빙 1개' 배너 바로 아래에 뜬다")
        let s = compact(try source("WatchLogbookView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var emptyStateView: some View {"))
        let body = String(s[a.upperBound...].prefix(400))
        XCTAssertTrue(body.contains("GeometryReader { geo in ScrollView {"),
                      "빈 상태가 스크롤 없는 고정 높이다 — 이상 높이 ~244pt가 ~210pt에 들어가지 않는다")
        XCTAssertFalse(s.contains(".frame(width: geo.size.width, height: geo.size.height)"))
    }

    // MARK: - 새 키 · 바뀐 키 — 14개 로케일

    func testNewKeysExistInEveryLocale() throws {
        let keys = ["onboarding.nitrox_desc", "log.depth_on_iphone", "log.start_time",
                    "logbook.delete.failed_title", "logbook.delete.failed_body", "onboarding.scuba_desc"]
        for loc in locales {
            for key in keys {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc): \(key) 비어 있음")
                XCTAssertFalse(v.contains("%"), "\(loc): \(key)에 형식 지정자가 섞였다 — 호출부는 인자를 넘기지 않는다")
            }
        }
    }
}
