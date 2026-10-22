//
//  RenewalOwnerDecisionsTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-21 오너 결정 3건) — 리뉴얼 Release 전환 전에 정한 것들을 고정한다.
//
//   1. 평균 수온·평균 SAC를 Today 통계 카드에 복원한다(SAC는 '추정' 라벨). 제안서는 홈 보조 행을 "로그북과 중복"
//      이라며 뺐지만 로그북에는 평균 수심만 있어, 두 값은 리뉴얼 어디에도 없었다.
//   2. 로그 상세의 AI 분석은 프로파일 바로 아래다. §C-5 원안(맨 끝)은 Full record 로그에서 4화면 스크롤이었다.
//   3. '부분 측정'은 이유를 말한다 — 로그북 행 태그는 없애고, 상세 뱃지를 탭하면 빠진 항목이 펼쳐진다.
//      (판정·항목 목록의 동작 테스트는 DataProvenanceTests.)
//

import XCTest
@testable import DiveComputer

final class RenewalOwnerDecisionsTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다 — 주석 속 문장이 단언을 통과시키지 못하게.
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

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func log(mode: DiveMode = .scuba, sac: Double, temp: Double?) -> DiveLog {
        DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: 18, avgDepth: 12, duration: 2_400,
                avgSAC: sac, startBar: 200, endBar: 70, tankConfig: TankConfig(),
                waterTempAvg: temp, diveMode: mode)
    }

    // MARK: - 1. 평균 수온 · 평균 SAC

    func testAverageWaterTempUsesOnlyLogsThatRecordedOne() throws {
        XCTAssertNil(DiveAggregateStats.averageWaterTempC([]))
        XCTAssertNil(DiveAggregateStats.averageWaterTempC([log(sac: 15, temp: nil)]), "수온이 하나도 없으면 값이 아니라 nil이다")
        let avg = try XCTUnwrap(DiveAggregateStats.averageWaterTempC([log(sac: 15, temp: 20), log(sac: 15, temp: nil),
                                                                       log(mode: .freedive, sac: 0, temp: 26)]))
        XCTAssertEqual(avg, 23, accuracy: 1e-9, "수온 없는 로그는 분모에서 빠지고, 수온은 모드와 무관하다")
    }

    /// '모름'(0)과 프리다이빙은 SAC 평균에 들어가지 않는다 — 들어가면 평균이 조용히 낮아진다.
    func testAverageSACSkipsUnknownAndFreedive() throws {
        XCTAssertNil(DiveAggregateStats.averageSAC([]))
        XCTAssertNil(DiveAggregateStats.averageSAC([log(sac: 0, temp: 20)]), "0 = 모름. 평균 0.0 L/min으로 찍히면 안 된다")
        XCTAssertNil(DiveAggregateStats.averageSAC([log(mode: .freedive, sac: 14, temp: 20)]))
        let avg = try XCTUnwrap(DiveAggregateStats.averageSAC([log(sac: 16, temp: 20), log(sac: 0, temp: 20),
                                                               log(sac: 18, temp: nil), log(mode: .freedive, sac: 40, temp: 20)]))
        XCTAssertEqual(avg, 17, accuracy: 1e-9, "다이브당 같은 가중치, 모름·프리다이빙 제외")
    }

    /// 경계는 로그 상세와 같은 한 곳(DiveLogGasDisplay) — 상세가 '—'로 찍는 값이 평균에 들어가면 두 화면이 어긋난다.
    func testAverageSACSharesTheUnknownBoundaryWithTheLogDetail() throws {
        let edge = DiveLogGasDisplay.unknownSACCeiling
        XCTAssertNil(DiveAggregateStats.averageSAC([log(sac: edge, temp: nil)]))
        XCTAssertEqual(DiveLogGasDisplay.averageSACText(edge), "—")
        let justAbove = try XCTUnwrap(DiveAggregateStats.averageSAC([log(sac: edge + 0.01, temp: nil)]))
        XCTAssertEqual(justAbove, edge + 0.01, accuracy: 1e-9)
        let s = compact(try source("DiveComputer/DiveAggregateStats.swift"))
        XCTAssertTrue(s.contains(".filter { $0 > DiveLogGasDisplay.unknownSACCeiling }"))
    }

    /// Today 통계 카드 배선: 값이 있을 때만 행이 생기고, SAC 라벨은 추정 표기를 담은 상세와 같은 키, 단위는 포맷터 경유.
    func testTodayStatsCardRestoresTheTwoRowsWithTheHedgedSACLabel() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let card = try slice(today, from: "private var statsCard: some View {", to: "private func todayStat")
        // v2.2 (io — 의도적 갱신, 오너 결정 2026-09-27 §7): 입력이 vm.logs에서 vm.logbookStatSamples(이 앱의 로그 +
        //   가져온 다이브)로 바뀌었다. 계산은 여전히 DiveAggregateStats 한 곳이고, [DiveLog] 경로와 같은 규칙이다.
        XCTAssertTrue(card.contains("let statSamples = viewModel.logbookStatSamples"))
        XCTAssertTrue(card.contains("let avgTempC = DiveAggregateStats.averageWaterTempC(samples: statSamples)"))
        XCTAssertTrue(card.contains("let avgSAC = DiveAggregateStats.averageSAC(samples: statSamples)"))
        XCTAssertTrue(card.contains("if let avgTempC {"), "수온이 없으면 행을 그리지 않는다")
        XCTAssertTrue(card.contains("if let avgSAC {"), "SAC가 없으면 행을 그리지 않는다")
        XCTAssertTrue(card.contains("label: \"log.avg_sac\".localized"),
                      "SAC 라벨은 '(추정)'을 담은 log.avg_sac여야 한다 — home.avg_sac_label은 헤지가 없다")
        XCTAssertFalse(card.contains("home.avg_sac_label"))
        XCTAssertTrue(card.contains("UnitConversion.formatTemp(avgTempC, unit: viewModel.settings.temperatureUnit"))
        XCTAssertTrue(card.contains("DiveLogGasDisplay.averageSACText(avgSAC)"))
        // 라벨이 실제로 14개 언어 모두에서 추정임을 말하는지 — 괄호 표기가 빠진 번역이 있으면 헤지가 사라진다.
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"log.avg_sac\"") }, "\(loc): log.avg_sac 없음")
            XCTAssertTrue(line.contains("(") || line.contains("（"), "\(loc): log.avg_sac에 추정 표기가 없다 — \(line)")
        }
    }

    /// 통계 카드의 3열 라벨은 두 줄까지 — 한 줄 고정이면 es·fr·pt-BR·ru에서 '스쿠버 최대 수심'이 잘린다(14개 언어 캡처로 확인).
    /// 소스 고정은 되돌림 방지용이고, 진짜 검증은 캡처다.
    func testTodayStatLabelsMayWrapInsteadOfTruncating() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let cell = try slice(today, from: "private func todayStat(value: String, unit: String, label: String) -> some View {",
                             to: ".accessibilityElement(children: .combine)")
        XCTAssertTrue(cell.contains(".lineLimit(2) .multilineTextAlignment(.center)"), "라벨이 다시 한 줄 고정이다 — 긴 언어에서 잘린다")
        XCTAssertTrue(cell.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertFalse(cell.contains(".lineLimit(1)"))
        let card = try slice(today, from: "private var statsCard: some View {", to: "private func todayStat")
        XCTAssertTrue(card.contains("HStack(alignment: .top, spacing: 0) { todayStat("), "두 줄 라벨에서 세 값의 줄이 어긋난다")
    }

    /// v2.1 (오너 결정 2026-09-22): 투데이 히어로의 평균 심박 — 스토어 7번 슬롯 부제("수심 · 시간 · 심박 · AI 점수")가 약속하는 값.
    /// **이 다이빙의** 리포트를 정책 함수로 걸러서만 그린다: 다른 다이빙의 심박이나 합성 리포트의 심박이 찍히면 안 된다.
    func testTodayHeroShowsTheMeasuredAverageHeartRateOfThatDive() throws {
        let today = compact(try source("DiveComputer/TodayView.swift"))
        let metrics = try slice(today, from: "private func latestDiveMetrics(_ log: DiveLog, spacing: CGFloat) -> some View {",
                                to: "private var recentDivesSection")
        XCTAssertTrue(metrics.contains("if let hr = DiveReportPolicy.displayableAverageHR(viewModel.report(for: log)) {"),
                      "심박이 이 로그의 리포트 + 정책 함수를 거치지 않는다")
        XCTAssertFalse(metrics.contains("latestReport"), "최근 생성된 리포트는 이 다이빙의 것이 아닐 수 있다")
        XCTAssertFalse(metrics.contains("\"--\""), "값이 없으면 자리를 비운다 — '--'는 값이 아니다")
        // 하트는 중립색 — 빨강 계열 토큰은 이 앱에서 위험 상태에만 쓴다. 단위 글자(bpm)는 화면에 없다: 긴 언어에서 줄이 접혔다.
        let heart = try slice(metrics, from: "Image(systemName: \"heart.fill\")", to: ".accessibilityElement(children: .ignore)")
        XCTAssertTrue(heart.contains(".foregroundColor(DiveColors.iphoneLabelTertiary)"))
        for token in ["statRose", "ndlDanger", ".red"] { XCTAssertFalse(heart.contains(token), "하트에 위험색 \(token)") }
        XCTAssertTrue(heart.contains("MetricValue(value: \"\\(hr)\") }"), "심박 값에 단위 글자가 다시 붙었다 — zh·de·ru에서 'bp / m'로 접힌다")
        // 값 줄은 접히지 않고, 넓은 간격이 안 들어가면 좁은 간격으로 간다.
        XCTAssertTrue(metrics.contains(".fixedSize(horizontal: true, vertical: false)"))
        let hero = try slice(today, from: "private func latestDiveHero(_ log: DiveLog) -> some View {", to: ".premiumCard(.hero)")
        // v2.1 (2026-09-22, 전체 점검 #6): 두 후보가 모두 폭 고정이라 둘 다 안 들어가면 마지막 후보가 넘쳤다 — 그 두 후보 구성이
        //   결함이었다. 두 줄 · 세로 쌓기 후보가 뒤에 붙는다(Audit21G3biostodayTests가 마지막 후보의 폭을 잰다).
        XCTAssertTrue(hero.contains("ViewThatFits(in: .horizontal) { latestDiveMetrics(log, spacing: DiveSpacing.xxl) latestDiveMetrics(log, spacing: DiveSpacing.md) latestDiveMetricsTwoRows(log) latestDiveMetricsStacked(log) }"))
    }

    // MARK: - 2. 상세의 AI 분석 위치

    func testRenewalDetailPutsTheAnalysisRightBelowTheProfile() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        // 끝 앵커는 레거시 분기의 첫 문장이다 — 리뉴얼 분기 안에도 `} else { noGPSHintBanner }`가 있어 `} else {`만으로는 못 자른다.
        let branch = try slice(src, from: "} else if UIRenewal.phase3Provenance {", to: "} else { aiSection")
        XCTAssertTrue(branch.hasPrefix(" profileChart aiSection detailsSection"),
                      "리뉴얼 상세의 순서가 프로파일 → AI 분석 → 세부가 아니다: \(branch.prefix(80))")
        XCTAssertEqual(branch.components(separatedBy: "aiSection").count - 1, 1, "AI 분석은 한 번만 — 맨 끝에 사본이 남으면 안 된다")
        XCTAssertTrue(branch.hasSuffix("linkedPhotosSection "), "마지막 섹션은 연결 사진이다(분석이 다시 끝으로 가면 4화면 스크롤)")
    }

    // MARK: - 3. '부분 측정'은 이유를 말한다

    func testTheLogbookRowCarriesNoProvenanceTag() throws {
        let list = compact(try source("DiveComputer/DiveLogListView.swift"))
        let card = try slice(list, from: "struct DiveLogCard", to: "enum DiveLogRowFormat")
        // 플래그 이름(UIRenewal.phase3Provenance)은 수심 레일 게이트에 남아 있으므로 'Provenance' 전체가 아니라 출처 타입·뷰만 본다.
        for forbidden in ["DataProvenance.", "ProvenanceRowTag", "ProvenanceBadge", "ProvenanceDisclosure", "provenance.short"] {
            XCTAssertFalse(card.contains(forbidden),
                           "로그북 행에 출처 표식(\(forbidden))이 돌아왔다 — 설명할 자리가 없는 곳의 '부분'은 결함 표시로 읽힌다")
        }
        XCTAssertTrue(card.contains("MiniDepthRail(maxDepth: log.maxDepth)"), "수심 레일(시그니처)은 그대로다")
        let prov = compact(try source("DiveComputer/DataProvenance.swift"))
        XCTAssertFalse(prov.contains("struct ProvenanceRowTag"))
        XCTAssertFalse(prov.contains("shortLabelKey"))
    }

    func testTheDetailBadgeDisclosesWhatIsMissing() throws {
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(detail.contains("if UIRenewal.phase3Provenance { ProvenanceDisclosure(log: log) }"))
        let prov = compact(try source("DiveComputer/DataProvenance.swift"))
        let view = try slice(prov, from: "struct ProvenanceDisclosure: View {", to: "struct MiniDepthRail")
        // Full record는 설명할 것이 없다 — 버튼이 아니라 그냥 뱃지.
        XCTAssertTrue(view.contains("if missing.isEmpty { ProvenanceBadge(provenance: provenance) } else { Button {"))
        XCTAssertTrue(view.contains("ForEach(missing) { item in"))
        XCTAssertTrue(view.contains("Text(item.titleKey.localized)") && view.contains("Text(item.hintKey.localized)"))
        XCTAssertTrue(view.contains("\"provenance.detail.footer\".localized"), "기록된 값은 그대로 측정값이라는 안심 문구가 빠졌다")
        XCTAssertTrue(view.contains(".frame(minHeight: 44"), "뱃지 버튼의 히트 타깃")
        XCTAssertTrue(view.contains(".accessibilityHint(Text(\"provenance.detail.a11y_hint\".localized))"))
        XCTAssertTrue(view.contains("if reduceMotion { expanded.toggle() }"), "동작 줄이기 설정을 따른다")
    }

    /// 새 문자열 11개 × 14개 언어 — 빠지면 화면에 키가 그대로 찍힌다. 포맷 지정자가 섞이면 크래시 후보다.
    func testEveryMissingItemStringExistsInAllLocales() throws {
        var keys = ["provenance.detail.title", "provenance.detail.footer", "provenance.detail.a11y_hint"]
        for item in DataProvenance.MissingItem.allCases { keys += [item.titleKey, item.hintKey] }
        XCTAssertEqual(keys.count, 11)
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let lines = strings.split(separator: "\n").map(String.init)
            for key in keys {
                let matches = lines.filter { $0.hasPrefix("\"\(key)\" = \"") }
                XCTAssertEqual(matches.count, 1, "\(loc): \(key) — \(matches.count)개")
                guard let line = matches.first else { continue }
                let value = line.dropFirst("\"\(key)\" = \"".count).dropLast(2)   // 끝의 `";`
                XCTAssertTrue(line.hasSuffix("\";"), "\(loc): \(key) 줄이 `\";`로 끝나지 않는다")
                XCTAssertGreaterThan(value.count, 1, "\(loc): \(key) 값이 비었다")
                XCTAssertFalse(value.contains("%"), "\(loc): \(key)에 포맷 지정자가 있다")
                XCTAssertFalse(value.contains("\""), "\(loc): \(key) 값 안에 이스케이프 안 된 따옴표")
                if loc != "en" && key.hasSuffix(".hint") {
                    let en = try source("DiveComputer/en.lproj/Localizable.strings")
                    XCTAssertFalse(en.contains(line), "\(loc): \(key)가 영어 원문 그대로다(번역 누락)")
                }
            }
        }
    }
}
