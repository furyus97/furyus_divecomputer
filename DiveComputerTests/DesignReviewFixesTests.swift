//
//  DesignReviewFixesTests.swift
//  DiveComputerTests
//
//  v2.0.2 (2026-09 디자인 검토) — 아이폰 즉시 수정 4건을 고정한다.
//
//   · P5 로그 행: 부제에서 모드 텍스트를 빼고(배지가 모드), 시각은 24시간 압축 — 매 행 '9월 5일 오…' 잘림.
//   · P5 월 헤더: 숫자만 있던 다이빙 수에 단위(회) — '2026년 9월  8'이 날짜처럼 읽혔다.
//   · P4 상세 헤더: 다이빙 번호는 스탯이 아니라 배지, 세션 시간은 분 단위('46분 0초' → '46분').
//   · P8 디스플레이 설정: 앰버 1회성 버튼 → 표준 보조 버튼. P1 페이월 닫기 버튼: 헤어라인 + 그림자.
//

import XCTest
@testable import DiveComputer

final class DesignReviewFixesTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다.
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

    private static var sample: Date {
        var c = DateComponents(); c.year = 2026; c.month = 9; c.day = 5; c.hour = 0; c.minute = 53
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    // MARK: - P5 행 시각: 24시간 압축

    /// 12시간제 로케일에서 표식만 떼면 '12:53'이 남는다(00:53인지 정오인지 모름) — hourCycle을 바꿔야 한다.
    func testCompactDateTimeForcesA24HourClockInEveryHourCycle() {
        for id in ["ko_KR", "en_US", "ja_JP", "de_DE", "fr_FR"] {
            let s = DiveLogRowFormat.compactDateTime(Self.sample, locale: Locale(identifier: id))
            XCTAssertTrue(s.contains("00:53"), "\(id): 자정 53분이 '00:53'으로 나오지 않는다: \(s)")
            for marker in ["오전", "오후", "AM", "PM", "午前", "午後"] {
                XCTAssertFalse(s.contains(marker), "\(id): 12시간 표식이 남아 있다: \(s)")
            }
            XCTAssertFalse(s.contains("12:53"), "\(id): 표식만 떨어진 12시간 값이다: \(s)")
        }
        // 날짜 부분은 로케일 그대로다(한국어는 '9월 5일').
        XCTAssertTrue(DiveLogRowFormat.compactDateTime(Self.sample, locale: Locale(identifier: "ko_KR")).hasPrefix("9월 5일"))
    }

    /// 행 부제: 모드 텍스트가 없고, 시각은 압축 포맷을 거친다.
    func testRowSubtitleDropsTheModeTextAndUsesTheCompactTime() throws {
        let src = compact(try source("DiveComputer/DiveLogListView.swift"))
        let card = try slice(src, from: "struct DiveLogCard", to: "enum DiveLogRowFormat")
        XCTAssertFalse(card.contains("Text(mode.localizedName)"),
                       "행 부제에 모드 텍스트가 돌아왔다 — 배지가 이미 모드를 말하고, 그 폭 때문에 날짜가 잘린다")
        XCTAssertTrue(card.contains("Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone))"),
                      "행 시각이 압축 포맷을 거치지 않는다")
        // 부제의 시각 블록만 본다 — 장소 없는 행의 *제목*(전체 날짜·시각)은 로케일 그대로가 맞다.
        // 끝 앵커는 부제 HStack의 수식어다 — v2.1에서 그 안의 Spacer(minLength: 0)를 없앴기 때문에(아래 폭 테스트 참조)
        //   예전 앵커가 사라졌다. 단언 자체는 그대로다.
        let timeBlock = try slice(card, from: "if hasLocation { dot",
                                  to: ".font(DiveTypography.Phone.caption) .monospacedDigit() .lineLimit(1)")
        XCTAssertFalse(timeBlock.contains(".hour().minute()"), "행 부제 시각이 로케일 기본 12시간제로 돌아갔다")
        // 접근성 라벨은 그대로다(원래 모드가 없었으므로 손실 없음).
        XCTAssertTrue(card.contains("\"a11y.dive_row\".localized"))
    }

    /// v2.1 (리뉴얼 parity): 정보 열이 남는 폭을 전부 쓴다 — 따로 둔 Spacer는 HStack 간격까지 합쳐 32pt를 고정으로 먹었고,
    /// 리뉴얼의 수심 레일(16pt)이 더해지자 3자리 점수 행의 날짜가 14개 언어 중 7개에서 잘렸다(시뮬레이터 실측).
    /// 소스 고정은 약한 증거다 — 진짜 검증은 14개 언어 캡처 스윕이고, 이 테스트는 그 수정이 조용히 되돌려지는 것만 막는다.
    func testRowInfoColumnTakesTheFullWidthSoTheDateIsNotTruncated() throws {
        let src = compact(try source("DiveComputer/DiveLogListView.swift"))
        let card = try slice(src, from: "struct DiveLogCard", to: "enum DiveLogRowFormat")
        XCTAssertFalse(card.contains("Spacer(minLength: DiveSpacing.sm)"),
                       "정보 열과 점수 pill 사이의 Spacer가 돌아왔다 — 간격 12 + 8 + 12pt를 먹어 날짜가 잘린다")
        XCTAssertTrue(card.contains(".lineLimit(1) } .frame(maxWidth: .infinity, alignment: .leading)"),
                      "정보 열(VStack)이 남는 폭을 전부 쓰지 않는다")
        // 폭이 정말 모자랄 때 줄어드는 것은 날짜뿐이어야 한다 — pill·셰브론은 고정, 날짜만 우선순위가 낮다.
        XCTAssertTrue(card.contains(".background(Capsule().fill(DiveColors.scoreColor(for: score).opacity(0.15))) .fixedSize()"))
        XCTAssertTrue(card.contains("Text(DiveLogRowFormat.compactDateTime(log.date, timeZone: log.displayTimeZone)) .foregroundColor(DiveColors.iphoneLabelTertiary) .layoutPriority(-1)"))
    }

    // MARK: - P5 월 헤더 수

    func testMonthHeaderCountCarriesAUnitInEveryLocale() throws {
        let src = compact(try source("DiveComputer/DiveLogListView.swift"))
        let header = try slice(src, from: "func monthHeader(title: String, count: Int)", to: "func logRow(")
        XCTAssertTrue(header.contains("String(format: \"log.month_count_format\".localized, locale: .current, count)"),
                      "월 헤더가 숫자만 찍는다 — '2026년 9월 8'이 날짜처럼 읽힌다")
        XCTAssertFalse(header.contains("Text(\"\\(count)\")"))
        // v2.1 (2026-09-22, 전체 점검): 이 키는 복수형 규칙이 필요해(ru/pl 1·2–4·5+, en 1 dive) .stringsdict로 옮겼다 —
        //   .strings에서 찾던 검사를 stringsdict의 모든 복수 형태 검사로 바꾼다(의도는 같다: 모든 로케일에 수 자리가 있다).
        for loc in Self.locales {
            let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.stringsdict")
            let plist = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any], "\(loc): stringsdict 없음")
            let entry = try XCTUnwrap(plist["log.month_count_format"] as? [String: Any], "\(loc): log.month_count_format 키가 없다 — 그 로케일은 키 이름이 화면에 찍힌다")
            let forms = try XCTUnwrap(entry["count"] as? [String: String])
            XCTAssertNotNil(forms["other"], "\(loc): other 형태가 없다")
            for (category, value) in forms where !category.hasPrefix("NSString") {
                XCTAssertTrue(value.contains("%d"), "\(loc) \(category): 수 자리(%d)가 없다: \(value)")
            }
        }
    }

    // MARK: - P4 상세 헤더

    func testDetailHeaderMovesTheDiveNumberToABadgeAndDropsSeconds() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertFalse(src.contains("StatItem(title: \"log.dive_number\".localized"),
                       "다이빙 번호가 다시 스탯 칸에 섰다 — 60pt 수심 옆 17pt '8'은 위계가 아니라 잡음이다")
        XCTAssertTrue(src.contains("Text(\"#\\(log.totalDives)\")"), "제목 줄의 '#N' 배지가 없다")
        XCTAssertTrue(src.contains(".accessibilityLabel(Text(\"\\(\"log.dive_number\".localized) \\(log.totalDives)\"))"),
                      "배지의 VoiceOver 라벨이 종전 문구(log.dive_number)를 잃었다")
        XCTAssertTrue(src.contains("StatItem(title: \"log.time\".localized, value: formatSessionDuration(log.duration))"),
                      "헤더 시간이 분 단위 포맷을 쓰지 않는다")
        // 서브잠수 표의 초 표기(formatDuration)는 그대로 남아 있어야 한다.
        XCTAssertTrue(src.contains("private func formatDuration(_ seconds: TimeInterval) -> String"))
    }

    func testSessionDurationIsMinutesAtOrAboveOneMinute() {
        let minute = "unit.minute".localized, second = "unit.second".localized
        XCTAssertEqual(DiveLogDurationFormat.session(46 * 60), "46\(minute)")
        XCTAssertEqual(DiveLogDurationFormat.session(46 * 60 + 30), "46\(minute)", "1분 이상에서 초가 남았다")
        XCTAssertEqual(DiveLogDurationFormat.session(60), "1\(minute)")
        XCTAssertEqual(DiveLogDurationFormat.session(45), "45\(second)", "1분 미만은 초로 남겨야 한다(짧은 STA 세션)")
        XCTAssertEqual(DiveLogDurationFormat.session(-5), "0\(second)")
    }

    // MARK: - P8 · P1

    func testDisplayResetButtonUsesTheStandardSecondaryStyle() throws {
        // 원본에서 자른 뒤 접는다 — compact()는 주석 줄을 지우므로 `// MARK:` 앵커는 접기 전에만 있다.
        let raw = try source("DiveComputer/WatchDisplayConfigView.swift")
        let reset = compact(try slice(raw, from: "private var resetSection: some View", to: "// MARK: - Helpers"))
        XCTAssertFalse(reset.contains("statAmber"),
                       "초기화 버튼이 다시 앰버다 — 앰버는 이 앱의 경고 의미색이고, 이 화면에만 있던 1회성 스타일이다")
        XCTAssertTrue(reset.contains(".background(DiveColors.iphoneCard)"))
        XCTAssertTrue(reset.contains(".stroke(DiveColors.iphoneCardBorder, lineWidth: 1)"))
        XCTAssertTrue(reset.contains("WatchDisplayConfig.default"), "되돌리기 동작이 사라졌다")
    }

    func testPaywallCloseButtonIsSeparatedFromScrolledContent() throws {
        let src = compact(try source("DiveComputer/PaywallView.swift"))
        let close = try slice(src, from: "Image(systemName: \"xmark\")", to: ".buttonStyle(.plain)")
        XCTAssertTrue(close.contains(".overlay(Circle().stroke(DiveColors.iphoneCardBorder, lineWidth: 1))"),
                      "닫기 원의 헤어라인이 없다 — 기능 목록의 회색 타일 위에서 원이 묻힌다")
        XCTAssertTrue(close.contains(".shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 2)"))
        // Guideline 5.6 탈출 경로(44pt 탭 영역)는 그대로다.
        XCTAssertTrue(close.contains(".frame(width: 44, height: 44)"))
    }
}
