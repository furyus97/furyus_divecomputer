//
//  Audit21G3cioslogbookTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) G3c — 로그북 화면(DiveLogListView) 결함 9건을 고정한다.
//
//   15  당겨서 새로고침: throttle로 무동작 · 백업 끔/iCloud 없음에서 7초 스피너 · 빈 로그북에 전면 오버레이
//   17  VoiceOver: 장소가 있으면 날짜·시각이 발화에서 빠짐 · 선택 상태 미발화 · 이동처와 다른 힌트 · 요약 칸 3정거장
//   18  375pt 기기(SE 2/3, 12/13 mini)에서 행 날짜 잘림 — v2.1 parity 실측은 402pt에서만 했다
//   19  빈 로그북의 제목과 설명이 같은 문장
//   20  프리다이빙만 있는 계정에 '스쿠버 최대/평균 수심 0.0 m'
//   21  단건·전체 삭제 확인창이 iCloud(와 전체 삭제의 AI 리포트·개인 평균) 삭제를 말하지 않음
//   22  선택 모드 '선택 삭제 (n)'의 개수가 보이지도 읽히지도 않음
//   23  수심 없는 행(STA/DYN)이 레일 자리를 잃어 16pt 왼쪽으로 붙음
//   24  검색이 발음 구별 기호·터키어 İ를 구분('izmir' ≠ 'İzmir')
//
//  폭은 iOS 런타임의 UIFont로 잰다(em 근사 금지 — CLAUDE.md). 소스 계약은 주석 줄을 지운 뒤에만 본다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class Audit21G3cioslogbookTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - 헬퍼 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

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

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = \"") },
                                 "\(locale): \(key) 키가 없다 — 그 로케일은 키 이름이 화면에 찍힌다")
        return String(line.dropFirst("\"\(key)\" = \"".count).dropLast(2))
    }

    private func specifiers(_ s: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(\\d+\\$)?[@dfs]")
        return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
    }

    private var listSource: String { get throws { compact(try source("DiveComputer/DiveLogListView.swift")) } }

    private func log(mode: DiveMode = .scuba, maxDepth: Double, avgDepth: Double,
                     date: Date = Date(timeIntervalSince1970: 1_780_000_000)) -> DiveLog {
        DiveLog(date: date, maxDepth: maxDepth, avgDepth: avgDepth, duration: 2_400,
                avgSAC: 15, startBar: 200, endBar: 70, tankConfig: TankConfig(), diveMode: mode)
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    // MARK: - 15. 당겨서 새로고침

    func testRefreshOpensCloudSyncOnlyWithBackupOnAndICloudAvailable() {
        XCTAssertTrue(DiveLogRefreshPolicy.runsCloudSync(backupEnabled: true, iCloudAvailable: true))
        XCTAssertFalse(DiveLogRefreshPolicy.runsCloudSync(backupEnabled: false, iCloudAvailable: true),
                       "백업을 끈 사용자에게 iCloud 동기화(와 빈 로그북의 'iCloud와 동기화 중' 오버레이)를 연다")
        XCTAssertFalse(DiveLogRefreshPolicy.runsCloudSync(backupEnabled: true, iCloudAvailable: false),
                       "iCloud 미가용이면 prepareCloudSync가 2 s + 5 s 재시도 대기 동안 스피너만 돈다")
        XCTAssertFalse(DiveLogRefreshPolicy.runsCloudSync(backupEnabled: false, iCloudAvailable: false))
    }

    func testPullToRefreshForcesTheSyncAndGatesItOnTheCloudState() throws {
        let src = try listSource
        XCTAssertTrue(src.contains(".refreshable { await refreshLogbook() }"))
        XCTAssertFalse(src.contains(".refreshable { await viewModel.prepareCloudSync() }"),
                       "force 없는 호출이 돌아왔다 — 실행/포그라운드 동기화 30초 안의 당김은 throttle로 아무 일도 안 한다")
        // 끝 앵커는 코드여야 한다 — compact()가 `// MARK:` 줄을 지운다.
        let body = try slice(src, from: "func refreshLogbook() async {", to: "var headerSubtitle: String {")
        let backupGuard = try XCTUnwrap(body.range(of: "guard cloud.backupEnabled else { return }"),
                                        "백업이 꺼져 있으면 계정 확인도 동기화도 하지 않아야 한다")
        let refresh = try XCTUnwrap(body.range(of: "await cloud.refreshAccountStatus()"))
        let policy = try XCTUnwrap(body.range(of: "guard DiveLogRefreshPolicy.runsCloudSync(backupEnabled: cloud.backupEnabled, iCloudAvailable: cloud.isICloudAvailable) else { return }"))
        let sync = try XCTUnwrap(body.range(of: "await viewModel.prepareCloudSync(force: true)"),
                                 "사용자 요청 새로고침이 30초 throttle을 건너뛰지 않는다")
        XCTAssertLessThan(backupGuard.lowerBound, refresh.lowerBound)
        XCTAssertLessThan(refresh.lowerBound, policy.lowerBound, "계정 상태를 새로 읽은 뒤에 판정한다")
        XCTAssertLessThan(policy.lowerBound, sync.lowerBound, "판정 전에 동기화를 부른다 — 7초 스피너/오버레이가 돌아온다")
    }

    // MARK: - 17. VoiceOver

    /// 같은 장소에서 같은 날 두 번 — 라벨이 달라야 하고, 둘 다 날짜·시각과 장소를 말한다.
    func testRowLabelSpeaksTheDateAndTimeEvenWhenALocationExists() {
        let morning = Self.date(2026, 9, 5, 9, 10), afternoon = Self.date(2026, 9, 5, 13, 40)
        let a = DiveLogRowAccessibility.label(location: "Jeju-si", date: morning, depthText: "18.5 m",
                                              durationText: "45min", score: nil)
        let b = DiveLogRowAccessibility.label(location: "Jeju-si", date: afternoon, depthText: "18.5 m",
                                              durationText: "45min", score: nil)
        XCTAssertNotEqual(a, b, "같은 장소의 두 다이브가 VoiceOver에서 똑같이 들린다")
        for (label, when) in [(a, morning), (b, afternoon)] {
            let spoken = when.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: .current))
            XCTAssertTrue(label.contains(spoken), "날짜·시각이 발화에 없다: \(label)")
            XCTAssertTrue(label.hasPrefix("Jeju-si, "), "장소가 앞에 따로 붙지 않는다: \(label)")
            XCTAssertTrue(label.contains("18.5 m") && label.contains("45min"))
        }
    }

    /// 장소가 없으면 날짜만이 아니라 시각까지 — 같은 날의 다이브를 구분한다.
    func testRowLabelWithoutALocationIncludesTheTime() {
        let d1 = Self.date(2026, 9, 5, 9, 10), d2 = Self.date(2026, 9, 5, 13, 40)
        let a = DiveLogRowAccessibility.label(location: nil, date: d1, depthText: "—", durationText: "3min", score: nil)
        let b = DiveLogRowAccessibility.label(location: "", date: d2, depthText: "—", durationText: "3min", score: nil)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.contains(d1.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: .current))))
        XCTAssertFalse(b.hasPrefix(", "), "빈 장소가 쉼표만 남긴다: \(b)")
    }

    /// 점수 문구는 이동처와 맞는 a11y.dive_row_score — 리포트용 '탭하면 상세 리포트' 문구가 아니다.
    func testRowLabelScorePhraseDoesNotPromiseTheReport() {
        let d = Self.date(2026, 9, 5, 9, 10)
        let scored = DiveLogRowAccessibility.label(location: "Jeju-si", date: d, depthText: "18.5 m", durationText: "45min", score: 88)
        XCTAssertTrue(scored.contains(String(format: "a11y.dive_row_score".localized, 88)))
        XCTAssertTrue(scored.hasSuffix(DiveScoreLabel.label(for: 88)), "색각 이상 사용자를 위한 등급 문구가 빠졌다")
        XCTAssertFalse(scored.contains(String(format: "a11y.dive_score".localized, 88)),
                       "행은 로그 상세를 여는데 '탭하면 상세 리포트' 문구를 읽는다")
        let unscored = DiveLogRowAccessibility.label(location: "Jeju-si", date: d, depthText: "18.5 m", durationText: "45min", score: nil)
        XCTAssertFalse(unscored.contains(String(format: "a11y.dive_row_score".localized, 0)))
        XCTAssertTrue(scored.hasPrefix(unscored + ", "), "점수는 기본 라벨 뒤에 이어 붙는다")
    }

    func testRowAndSelectionAccessibilityIsWired() throws {
        let src = try listSource
        let card = try slice(src, from: "struct DiveLogCard", to: "enum DiveLogRowAccessibility")
        XCTAssertTrue(card.contains(".accessibilityLabel(Text(DiveLogRowAccessibility.label( location: hasLocation ? log.location : nil, date: log.date,"),
                      "행 라벨이 날짜 자리에 장소를 넣던 옛 조립으로 돌아갔다")
        XCTAssertFalse(card.contains("\"a11y.dive_score\""), "리포트용 점수 문구('탭하면 상세 리포트')가 돌아왔다")
        XCTAssertTrue(card.contains(".accessibilityAddTraits(showsChevron ? .isButton : [])"))
        XCTAssertTrue(card.contains(".accessibilityHint(showsChevron ? Text(\"a11y.dive_row_hint\".localized) : Text(\"\"))"))

        let row = try slice(src, from: "func logRow(_ log: DiveLog) -> some View {", to: "func toggleSelection(")
        XCTAssertTrue(row.contains(".foregroundColor(selectedLogIDs.contains(log.id) ? DiveColors.depthProminent : DiveColors.iphoneLabelTertiary) .accessibilityHidden(true)"),
                      "선택 체크 기호가 라벨 없이 VoiceOver에 노출된다")
        XCTAssertTrue(row.contains(".buttonStyle(.plain) .accessibilityAddTraits(selectedLogIDs.contains(log.id) ? .isSelected : [])"),
                      "선택 모드 행이 선택 상태를 알리지 않는다 — 되돌릴 수 없는 삭제 직전이다")

        let cell = try slice(src, from: "func summaryCell(label: String, value: String, unit: String, color: Color) -> some View {",
                             to: "func formatTotalTimeValue(")
        XCTAssertTrue(cell.contains(".frame(maxWidth: .infinity) .accessibilityElement(children: .combine)"),
                      "요약 칸이 라벨·값·단위 세 정거장으로 쪼개진다")
    }

    func testNewAccessibilityStringsExistInEveryLocale() throws {
        for loc in Self.locales {
            let score = try value("a11y.dive_row_score", loc)
            XCTAssertEqual(specifiers(score), ["%d"], "\(loc): 점수 자리: \(score)")
            XCTAssertNotEqual(score, try value("a11y.dive_score", loc), "\(loc): 리포트용 문구를 그대로 복사했다")
            let hint = try value("a11y.dive_row_hint", loc)
            XCTAssertFalse(hint.isEmpty)
            XCTAssertTrue(specifiers(hint).isEmpty, "\(loc): 힌트에 포맷 자리가 있다: \(hint)")
            // a11y.dive_row의 인자 순서(날짜, 수심, 시간)는 그대로다.
            XCTAssertEqual(specifiers(try value("a11y.dive_row", loc)).count, 3, "\(loc)")
        }
    }

    // MARK: - 18. 375pt 행 폭 (UIFont 실측)

    /// 기본 글자 크기(.large)의 텍스트 스타일 크기.
    private func size(_ style: UIFont.TextStyle) -> CGFloat {
        UIFontDescriptor.preferredFontDescriptor(withTextStyle: style,
                                                 compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
    }
    /// DiveTypography.Phone.caption(.caption medium) + .monospacedDigit()
    private var captionFont: UIFont { UIFont.monospacedDigitSystemFont(ofSize: size(.caption1), weight: .medium) }
    /// 행 제목: DiveTypography.Phone.body(.subheadline).weight(.semibold)
    private var titleFont: UIFont { UIFont.systemFont(ofSize: size(.subheadline), weight: .semibold) }

    private func width(_ s: String, _ f: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }

    private func symbolWidth(_ name: String, _ f: UIFont) throws -> CGFloat {
        try XCTUnwrap(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: f))).size.width
    }

    /// 한 행 안에서 이 폭의 가로 스택(간격 xs)을 그린다.
    private func hstack(_ pieces: [String], _ f: UIFont) -> CGFloat {
        pieces.map { width($0, f) }.reduce(0, +) + CGFloat(max(0, pieces.count - 1)) * DiveSpacing.xs
    }

    /// 375pt 기기에서 정보 열(제목·지표 줄)이 쓸 수 있는 폭 — 일반 모드와 선택 모드 중 좁은 쪽, 가장 넓은 점수 pill 기준.
    ///   행 여백 16+16 · 레일 자리 4+12(수심 없는 행도 자리를 둔다) · 배지 40+12 · 12+pill · (일반) 12+셰브론 / (선택) 체크+12.
    private func infoColumnBudget(screenWidth: CGFloat = 375) throws -> CGFloat {
        let content = screenWidth - 2 * DiveSpacing.lg
        let rail = DiveSpacing.xs + DiveSpacing.md
        let badge = DiveSpacing.xxxl + DiveSpacing.sm + DiveSpacing.md
        // v2.1 (2026-09-23, 오너 지시): pill에서 등급 기호를 뺐다 — 이제 숫자와 좌우 여백뿐이다(폭이 줄어 예산은 늘어난다).
        let pillNumber = UIFont.monospacedDigitSystemFont(ofSize: size(.subheadline), weight: .bold)
        var pill: CGFloat = 0
        for score in [100, 88, 69, 49] {
            pill = max(pill, 2 * DiveSpacing.sm + width("\(score)", pillNumber))
        }
        let chevron = DiveSpacing.md + (try symbolWidth("chevron.right", captionFont))
        let check = (try symbolWidth("checkmark.circle.fill", UIFont.systemFont(ofSize: size(.headline), weight: .semibold))) + DiveSpacing.md
        let normal = content - rail - badge - (DiveSpacing.md + pill) - chevron
        let selection = content - check - rail - badge - (DiveSpacing.md + pill)
        return min(normal, selection)
    }

    /// 가장 넓은 날짜: 두 자리 날짜(숫자는 등폭이지만 한 자리보다 넓다) × 12개월(월 약어 길이가 다르다) × 23:58.
    private static let worstDates: [Date] = (1...12).map { date(2026, $0, 28, 23, 58) }

    /// 한 줄 지표(수심 · 시간 · 날짜)가 375pt에서 넘치는 로케일이 실제로 있다 — 두 줄 후보가 필요한 이유(결함 재현).
    func testOneLineMetricsOverflowAt375ptSoTheFallbackIsNeeded() throws {
        let budget = try infoColumnBudget()
        var overflowing: [String] = []
        for loc in Self.locales {
            let minute = try value("unit.min", loc)
            for d in Self.worstDates {
                let date = DiveLogRowFormat.compactDateTime(d, locale: Locale(identifier: loc))
                if hstack(["18.5m", "·", "45\(minute)", "·", date], captionFont) > budget { overflowing.append(loc); break }
            }
        }
        XCTAssertFalse(overflowing.isEmpty,
                       "375pt 예산 모델이 결함(pt-BR '28 de mar., 2…')을 재현하지 못한다 — 예산 계산이 틀렸다(budget \(budget))")
    }

    /// 두 줄 후보의 각 줄은 14개 언어 모두, 가장 긴 값으로도 375pt 정보 열에 들어간다 — 잘리지 않는다.
    func testFallbackLinesFitThe375ptRowInEveryLocale() throws {
        let budget = try infoColumnBudget()
        XCTAssertGreaterThan(budget, 150, "예산이 비정상적으로 작다: \(budget)")
        var failures: [String] = []
        for loc in Self.locales {
            let locale = Locale(identifier: loc)
            let minute = try value("unit.min", loc)
            // 지표 첫 줄 — 3자리 시간, 미터(소수 1자리)와 피트(정수) 모두.
            for depth in ["38.5m", "126ft"] {
                let w = hstack([depth, "·", "125\(minute)"], captionFont)
                if w > budget { failures.append("\(loc) 지표 \(depth): \(Int(w)) > \(Int(budget))") }
            }
            for d in Self.worstDates {
                // 장소 있는 행: 둘째 줄의 날짜.
                let date = DiveLogRowFormat.compactDateTime(d, locale: locale)
                if width(date, captionFont) > budget { failures.append("\(loc) 날짜 '\(date)'") }
                // 장소 없는 행: 제목이 한 줄에 안 들어가면 날짜 / 시각 두 줄.
                if width(DiveLogRowFormat.titleDateTime(d, locale: locale), titleFont) > budget {
                    for part in [DiveLogRowFormat.titleDate(d, locale: locale), DiveLogRowFormat.titleTime(d, locale: locale)]
                    where width(part, titleFont) > budget {
                        failures.append("\(loc) 제목 '\(part)'")
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "375pt 행에서 잘리는 줄: \(failures.prefix(8))")
    }

    /// 장소 없는 행의 제목도 375pt에서 넘친다(ko·pt-BR·zh-Hant) — 두 줄 후보가 필요하다.
    func testNoLocationTitleOverflowsAt375ptInSomeLocale() throws {
        let budget = try infoColumnBudget()
        let overflowing = Self.locales.filter { loc in
            Self.worstDates.contains { width(DiveLogRowFormat.titleDateTime($0, locale: Locale(identifier: loc)), titleFont) > budget }
        }
        XCTAssertFalse(overflowing.isEmpty, "장소 없는 행 제목의 375pt 넘침이 재현되지 않는다(budget \(budget))")
    }

    func testTitleHelperMatchesTheOldTitleFormat() {
        let d = Self.date(2026, 3, 28, 23, 58)
        XCTAssertEqual(DiveLogRowFormat.titleDateTime(d), d.formatted(.dateTime.year().month().day().hour().minute()),
                       "장소 없는 행 제목의 한 줄 표기가 바뀌었다 — 이 수정은 넘칠 때만 두 줄로 나눈다")
    }

    func testRowLayoutFallsBackToTwoLinesInsteadOfTruncating() throws {
        let src = try listSource
        let card = try slice(src, from: "struct DiveLogCard", to: "enum DiveLogRowAccessibility")
        // 지표 줄: 한 줄 후보 → 날짜를 둘째 줄로 내린 후보.
        XCTAssertTrue(card.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.xs) { depthAndDuration if hasLocation { dot Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone))"),
                      "지표 줄의 첫 후보가 한 줄(수심 · 시간 · 날짜)이 아니다")
        XCTAssertTrue(card.contains("VStack(alignment: .leading, spacing: DiveSpacing.xxs) { HStack(spacing: DiveSpacing.xs) { depthAndDuration } if hasLocation { Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone)) .foregroundColor(DiveColors.iphoneLabelTertiary) .lineLimit(nil)"),
                      "두 줄 후보가 없다 — 375pt 기기에서 날짜가 '28 de mar., 2…'로 잘린다")
        // 장소 없는 행의 제목: 한 줄 → 날짜 / 시각.
        XCTAssertTrue(card.contains("ViewThatFits(in: .horizontal) { Text(title) .lineLimit(1) VStack(alignment: .leading, spacing: 0) { Text(DiveLogRowFormat.titleDate(log.date, timeZone: log.displayTimeZone)) Text(DiveLogRowFormat.titleTime(log.date, timeZone: log.displayTimeZone)) }"),
                      "장소 없는 행의 제목에 두 줄 후보가 없다")
    }

    // MARK: - 19. 빈 로그북

    func testEmptyLogbookMessageExplainsWhereDivesComeFrom() throws {
        let src = try listSource
        XCTAssertTrue(src.contains("EmptyStateView( icon: \"water.waves\", title: \"home.no_dives\".localized, message: \"log.empty_desc\".localized )"))
        XCTAssertFalse(src.contains("message: \"log.no_dives_yet\".localized"), "제목과 같은 문장이 설명으로 돌아왔다")
        for loc in Self.locales {
            let desc = try value("log.empty_desc", loc)
            XCTAssertNotEqual(desc, try value("home.no_dives", loc), "\(loc): 설명이 제목과 같다")
            XCTAssertNotEqual(desc, try value("log.no_dives_yet", loc), "\(loc)")
            XCTAssertTrue(desc.contains("Apple Watch"), "\(loc): 기록이 어디서 오는지 말하지 않는다: \(desc)")
            XCTAssertTrue(specifiers(desc).isEmpty)
        }
    }

    // MARK: - 20. 프리다이빙만 있는 계정

    func testSummaryDepthIsNilWithoutScubaLogs() {
        let freediveOnly = [log(mode: .freedive, maxDepth: 32, avgDepth: 0), log(mode: .freedive, maxDepth: 0, avgDepth: 0)]
        XCTAssertNil(DiveLogSummaryDepth.maxDepth(freediveOnly), "프리다이빙만 있는데 스쿠버 최대 수심이 값으로 나온다")
        XCTAssertNil(DiveLogSummaryDepth.averageDepth(freediveOnly))
        XCTAssertNil(DiveLogSummaryDepth.maxDepth([]))
        XCTAssertNil(DiveLogSummaryDepth.averageDepth([]))
        XCTAssertEqual(DiveLogSummaryDepth.valueText(nil, unit: .meters), "—")
        XCTAssertEqual(DiveLogSummaryDepth.valueText(nil, unit: .feet), "—")
    }

    func testSummaryDepthCountsScubaLogsOnly() throws {
        let mixed = [log(maxDepth: 18, avgDepth: 12), log(maxDepth: 30, avgDepth: 20), log(mode: .freedive, maxDepth: 42, avgDepth: 0)]
        XCTAssertEqual(DiveLogSummaryDepth.maxDepth(mixed), 30, "프리다이빙 42 m가 스쿠버 최대 수심에 섞였다")
        XCTAssertEqual(try XCTUnwrap(DiveLogSummaryDepth.averageDepth(mixed)), 16, accuracy: 1e-9)
        XCTAssertEqual(DiveLogSummaryDepth.valueText(30, unit: .feet),
                       UnitConversion.formatDepth(30, unit: .feet, withSymbol: false), "값이 있으면 사용자 단위로 변환한다")
    }

    func testSummaryCellsShowADashWithoutAUnitWhenThereIsNoValue() throws {
        let src = try listSource
        XCTAssertTrue(src.contains("value: DiveLogSummaryDepth.valueText(maxDepth, unit: unit), unit: maxDepth == nil ? \"\" : unit.symbol,"))
        XCTAssertTrue(src.contains("value: DiveLogSummaryDepth.valueText(avgDepth, unit: unit), unit: avgDepth == nil ? \"\" : unit.symbol,"))
        XCTAssertTrue(src.contains("if !unit.isEmpty { Text(unit)"), "'—' 옆에 'm'가 붙는다")
        XCTAssertFalse(src.contains("?.maxDepth ?? 0"), "스쿠버 로그가 없을 때 0.0 m로 찍던 폴백이 돌아왔다")
    }

    // MARK: - 21. 삭제 확인 문구

    func testDeleteConfirmationsDiscloseTheICloudDeletionInEveryLocale() throws {
        let aiMarkers = ["AI", "IA", "KI", "ИИ"]
        for loc in Self.locales {
            for key in ["log.delete_confirm", "log.delete_all_confirm", "log.delete_selected_message", "log.delete_selected_message_multi"] {
                let text = try value(key, loc)
                XCTAssertTrue(text.contains("iCloud"), "\(loc)/\(key): iCloud 백업에서도 지워진다는 말이 없다: \(text)")
            }
            let all = try value("log.delete_all_confirm", loc)
            XCTAssertTrue(aiMarkers.contains { all.contains($0) }, "\(loc): 전체 삭제가 AI 리포트까지 지운다는 말이 없다: \(all)")
            XCTAssertTrue(specifiers(try value("log.delete_confirm", loc)).isEmpty, "\(loc)")
            XCTAssertTrue(specifiers(all).isEmpty, "\(loc)")
            XCTAssertEqual(specifiers(try value("log.delete_selected_message_multi", loc)), ["%d"], "\(loc)")
        }
    }

    // MARK: - 22. 선택 개수

    func testSelectionCountIsVisibleAndSpoken() throws {
        let src = try listSource
        XCTAssertTrue(src.contains(".navigationTitle(Text(isSelectionMode ? selectionTitle : \"log.header_title\".localized))"),
                      "선택 모드에서 개수가 화면 어디에도 없다 — 툴바 Label은 아이콘만 그린다")
        XCTAssertTrue(src.contains("String(format: \"log.selected_count_format\".localized, selectedLogIDs.count)"))
        let toolbar = try slice(src, from: "var toolbarContent: some ToolbarContent {", to: "var selectionTitle: String {")
        XCTAssertTrue(toolbar.contains(".disabled(selectedLogIDs.isEmpty) .accessibilityLabel(String(format: \"log.delete_selected_format\".localized, selectedLogIDs.count))"),
                      "선택 삭제 버튼의 VoiceOver 라벨에 개수가 없다")
    }

    /// 선택 개수 제목은 모든 언어에서 큰 제목(34pt bold) 한 줄에 들어간다 — 세 자리 개수로도.
    func testSelectionTitleFitsTheLargeTitleInEveryLocale() throws {
        let large = UIFont.systemFont(ofSize: size(.largeTitle), weight: .bold)
        for loc in Self.locales {
            let format = try value("log.selected_count_format", loc)
            XCTAssertEqual(specifiers(format), ["%d"], "\(loc): \(format)")
            let title = String(format: format, 100)
            XCTAssertLessThanOrEqual(width(title, large), 375 - 2 * DiveSpacing.lg, "\(loc): '\(title)'가 큰 제목 폭을 넘는다")
        }
    }

    // MARK: - 23. 레일 자리

    func testNoDepthRowsKeepTheRailSlot() throws {
        let src = try listSource
        let card = try slice(src, from: "struct DiveLogCard", to: "enum DiveLogRowAccessibility")
        XCTAssertTrue(card.contains("if UIRenewal.phase3Provenance { if showsDepth { MiniDepthRail(maxDepth: log.maxDepth) .frame(height: badgeSize) } else { Color.clear .frame(width: DiveSpacing.xs, height: badgeSize) } }"),
                      "수심 없는 행이 레일 자리를 잃는다 — 배지·제목이 16pt 왼쪽으로 붙는다")
        XCTAssertFalse(card.contains("if UIRenewal.phase3Provenance && showsDepth {"))
        // 자리 폭이 레일 폭과 같아야 열이 맞는다.
        let rail = compact(try slice(try source("DiveComputer/DataProvenance.swift"), from: "struct MiniDepthRail: View {", to: "#endif"))
        XCTAssertTrue(rail.contains(".frame(width: 4)"), "MiniDepthRail 폭이 바뀌었다 — 빈 자리(DiveSpacing.xs)도 맞춰야 한다")
        XCTAssertEqual(DiveSpacing.xs, 4)
    }

    // MARK: - 24. 검색

    func testSearchIgnoresCaseAndDiacriticsAndTheTurkishDottedI() {
        let cases: [(String, String)] = [("İzmir", "izmir"), ("Kaş", "kas"), ("São Paulo", "sao paulo"),
                                         ("Cancún", "cancun"), ("Gökova", "gokova"), ("Jeju", "JEJU")]
        for (location, query) in cases {
            XCTAssertTrue(DiveLogSearch.matches(location: location, modeName: "Scuba", query: query),
                          "'\(query)'가 '\(location)'을 찾지 못한다 — 사용자는 기록이 없어졌다고 읽는다")
        }
        XCTAssertFalse(DiveLogSearch.matches(location: "Jeju", modeName: "Scuba", query: "busan"))
        XCTAssertTrue(DiveLogSearch.matches(location: nil, modeName: "Freediving", query: "free"), "모드 이름으로도 찾는다")
        XCTAssertTrue(DiveLogSearch.matches(location: nil, modeName: "Freediving", query: "  FREE "), "앞뒤 공백은 무시한다")
        XCTAssertFalse(DiveLogSearch.matches(location: nil, modeName: "Scuba", query: "jeju"))
        XCTAssertTrue(DiveLogSearch.matches(location: "Jeju", modeName: "Scuba", query: ""), "빈 검색어는 전체")
    }

    func testListFilterUsesTheLocaleAwareMatcher() throws {
        let src = try listSource
        let filter = try slice(src, from: "var filteredLogs: [DiveLog] {", to: "var monthGroups: [MonthGroup] {")
        XCTAssertTrue(filter.contains("DiveLogSearch.matches(location: log.location, modeName: (log.diveMode ?? .scuba).localizedName, query: q)"))
        XCTAssertFalse(filter.contains(".lowercased().contains("), "로케일을 모르는 lowercased() 매칭이 돌아왔다")
    }
}
