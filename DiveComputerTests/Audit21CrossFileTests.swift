//
//  Audit21CrossFileTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — 그룹별 수정 뒤, 여러 파일에 걸쳐 남은 후속 작업.
//   1. 투데이 동기화 카드의 '다시 시도'가 약 7초 동안 아무 반응이 없었고, 계정 오류는 재시도로 풀리지 않았다.
//   2. 선택된 탭을 다시 눌러도 아무 일이 없었다(시스템 탭 바는 첫 화면으로 돌아간다). 플랜은 입력이 사라지므로 제외.
//   3. 만료 배너가 lineLimit(2)라 큰 글자에서 ru 문장이 잘렸다.
//   4. 프로필·안전 정보의 '저장됨' 버튼이 다크 모드에서 흰 글자 1.9:1(statEmerald #42D384 위).
//   5. 설정의 탱크 MOD가 반올림이라 한계보다 깊은 값을 적었다(플래너는 내림으로 고쳐졌다).
//

import XCTest
import UIKit
@testable import DiveComputer

@MainActor
final class Audit21CrossFileTests: XCTestCase {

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

    // MARK: 1. 동기화 재시도

    func testAnAccountErrorRoutesToBackupSettingsInsteadOfRetrying() {
        XCTAssertTrue(TodaySyncRetryRoute.opensBackupSettings(backupEnabled: true, iCloudAvailable: false),
                      "백업 켜짐 + iCloud 없음: 재시도는 같은 실패로 끝난다")
        XCTAssertFalse(TodaySyncRetryRoute.opensBackupSettings(backupEnabled: true, iCloudAvailable: true), "일시 오류는 재시도")
        XCTAssertFalse(TodaySyncRetryRoute.opensBackupSettings(backupEnabled: false, iCloudAvailable: false),
                       "백업을 끈 사용자는 이 카드에 오지 않는다(LOCAL ONLY) — 설정으로 보내지 않는다")
    }

    func testRetryShowsProgressAndCannotBeDoubleTapped() throws {
        let s = compact(try source("DiveComputer/TodayView.swift"))
        XCTAssertTrue(s.contains("guard !isRetryingSync else { return } isRetryingSync = true Task { await viewModel.prepareCloudSync(force: true) isRetryingSync = false }"))
        XCTAssertTrue(s.contains("syncActionLabel(Text(\"home.cloud_error.retry\".localized), busy: isRetryingSync)"))
        XCTAssertTrue(s.contains(".disabled(isRetryingSync)"))
        XCTAssertTrue(s.contains("if TodaySyncRetryRoute.opensBackupSettings(backupEnabled: CloudKitManager.shared.backupEnabled, iCloudAvailable: CloudKitManager.shared.isICloudAvailable) { NavigationLink { CloudBackupSettingsView(vm: viewModel) }"))
    }

    // MARK: 2. 탭 재탭

    func testReselectResetsEveryTabExceptPlan() {
        XCTAssertTrue(TabReselect.resetsRoot(tab: 0))
        XCTAssertTrue(TabReselect.resetsRoot(tab: 1))
        XCTAssertFalse(TabReselect.resetsRoot(tab: 2), "플랜을 다시 세우면 입력해 둔 수심·시간·가스가 사라진다")
        XCTAssertTrue(TabReselect.resetsRoot(tab: 3))
    }

    func testTheRenewalTabBarIsWiredToTheRootTokens() throws {
        let s = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(s.contains("onReselect: { i in if TabReselect.resetsRoot(tab: i) { tabRootTokens[i, default: 0] += 1 } }"))
        for tab in [0, 1, 3] {
            XCTAssertTrue(s.contains(".id(tabRootTokens[\(tab), default: 0])"), "탭 \(tab)의 루트에 토큰이 없다")
        }
        XCTAssertFalse(s.contains(".id(tabRootTokens[2, default: 0])"))
    }

    // MARK: 3. 만료 배너

    func testTheExpiredBannerGrowsInsteadOfTruncating() throws {
        let s = compact(try source("DiveComputer/ContentView.swift"))
        // v2.2 (2026-09-27, §13 — 의도적 앵커 변경): 배너가 기본 보관함 배너(archiveBanner)가 되며 문구 키를 상태로 고른다
        //   (만료 = paywall.expired_banner, 구매 이력 없음 = entitlement.archive_banner). 검사 내용(줄 수 제한 없음)은 그대로다.
        let a = try XCTUnwrap(s.range(of: "Text((hadSubscription ? \"paywall.expired_banner\" : \"entitlement.archive_banner\").localized)"))
        let after = String(s[a.upperBound...].prefix(260))
        XCTAssertFalse(after.contains(".lineLimit(2)"), "만료 배너가 두 줄에서 잘린다")
        XCTAssertTrue(after.contains(".fixedSize(horizontal: false, vertical: true)"))
    }

    // MARK: 4. '저장됨' 버튼 대비

    private func contrast(_ a: UIColor, _ b: UIColor) -> CGFloat {
        func lum(_ c: UIColor) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
            c.getRed(&r, green: &g, blue: &bl, alpha: &al)
            func ch(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(bl)
        }
        let l1 = lum(a), l2 = lum(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    func testTheSavedStateFillKeepsWhiteTextReadableInBothThemes() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let fill = UIColor(DiveColors.successProminent).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            XCTAssertGreaterThanOrEqual(contrast(fill, .white), 4.5, "\(style == .dark ? "다크" : "라이트"): 흰 글자 AA 미달")
        }
        let old = UIColor(DiveColors.statEmerald).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertLessThan(contrast(old, .white), 3.0, "전제: 옛 채움(statEmerald 다크)은 흰 글자가 읽히지 않았다")
        let s = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertEqual(s.components(separatedBy: ".background(showSaveConfirmation ? DiveColors.successProminent : DiveColors.accentProminent)").count - 1, 2,
                       "프로필·안전 정보, 두 저장 버튼")
        XCTAssertFalse(s.contains(".background(showSaveConfirmation ? DiveColors.statEmerald"))
    }

    // MARK: 5. 설정의 MOD

    func testTheSettingsMODIsRoundedDownLikeThePlanner() throws {
        let s = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(s.contains("UnitConversion.formatDepth(PlannerMODLimit.limitMeters(modMeters: calculateMOD(), unit: vm.settings.depthUnit), unit: vm.settings.depthUnit)"))
        XCTAssertFalse(s.contains("UnitConversion.formatDepth(calculateMOD(), unit: vm.settings.depthUnit)"), "반올림된 MOD가 남아 있다")
        // EAN32 @1.4 = 33.75 m = 110.7 ft — 적는 값이 한계보다 깊으면 안 된다.
        let mod = GasPhysics.maxOperatingDepth(fO2: 0.32, ppO2Max: 1.4)
        let shownFeet = UnitConversion.formatDepth(PlannerMODLimit.limitMeters(modMeters: mod, unit: .feet), unit: .feet, withSymbol: false)
        XCTAssertEqual(shownFeet.filter(\.isNumber), "110", "반올림이면 111 ft — MOD보다 깊다")
    }
}

/// 리뷰 지적(G3a): 자동 동기화 도중 백업을 끄면, 이미 날아가던 호출의 실패가 '동기화 실패'를 다시 써 넣었다.
@MainActor
final class Audit21BackgroundSyncStatusTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testAFailureAfterBackupWasTurnedOffReadsAsLocalOnly() {
        let failed = iPhoneDiveViewModel.CloudSyncStatus.failed("x")
        XCTAssertEqual(iPhoneDiveViewModel.backgroundSyncStatus(failed, backupEnabled: false), .idle)
        XCTAssertEqual(iPhoneDiveViewModel.backgroundSyncStatus(failed, backupEnabled: true), failed)
        let offline = iPhoneDiveViewModel.CloudSyncStatus.offline("y")
        XCTAssertEqual(iPhoneDiveViewModel.backgroundSyncStatus(offline, backupEnabled: false), .idle)
    }

    /// 자동 경로 네 곳(디바운스 업로드·fetch 실패·리포트 마커·prepareCloudSync catch)이 이 규칙을 거친다.
    func testTheFourBackgroundFailureWritesUseTheRule() throws {
        let vm = try source("DiveComputer/iPhoneDiveViewModel.swift")
        XCTAssertEqual(vm.components(separatedBy: "cloudSyncStatus = Self.backgroundSyncStatus(").count - 1, 4)
    }
}

/// 리뷰 지적(G3b #51): 프리다이빙만 있는 사용자의 '전체 보기'가 생성 버튼 없는 빈 목록으로 갔다.
final class Audit21ReportListLinkTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testViewAllAppearsOnlyWhenTheListHasSomethingToShow() throws {
        XCTAssertFalse(TodayPresentation.showsReportListLink(analyzableLogCount: 0, reportCount: 0), "프리다이빙 전용")
        XCTAssertTrue(TodayPresentation.showsReportListLink(analyzableLogCount: 3, reportCount: 0), "생성할 스쿠버 로그가 있다")
        XCTAssertTrue(TodayPresentation.showsReportListLink(analyzableLogCount: 0, reportCount: 2), "이전 리포트가 남아 있다")
        let today = try source("DiveComputer/TodayView.swift")
        XCTAssertTrue(today.contains("if TodayPresentation.showsReportListLink(analyzableLogCount: viewModel.analyzableLogs.count,"))
    }
}

/// 로그북 행 시각: 분은 늘 두 자리 — hourCycle을 덮어쓴 스타일의 `.minute()`는 9개 로케일에서 '10:5'를 만들었다.
final class Audit21RowTimeFormatTests: XCTestCase {
    func testMinutesAreZeroPaddedInEveryLocale() {
        var c = DateComponents(); c.year = 2026; c.month = 9; c.day = 4; c.hour = 10; c.minute = 5
        let date = Calendar(identifier: .gregorian).date(from: c)!
        for id in ["en_US", "ko_KR", "ja_JP", "zh_CN", "zh_TW", "de_DE", "fr_FR", "es_ES", "it_IT", "nl_NL", "pl_PL", "pt_BR", "ru_RU", "tr_TR"] {
            let s = DiveLogRowFormat.compactDateTime(date, locale: Locale(identifier: id))
            XCTAssertTrue(s.contains("10:05"), "\(id): '\(s)' — 분이 한 자리다")
        }
    }
}

/// 로그북 접근성 글자 크기(영어 AX2·독일어 AX5 캡처): 행의 제목·지표가 잘리고, 상단 요약 3열이 무너졌다.
final class Audit21LogbookAccessibilitySizeTests: XCTestCase {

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

    /// 접근성 크기에서는 배지·점수·셰브론이 위 줄, 정보 열은 그 아래 전체 폭.
    func testTheRowStacksAtAccessibilitySizes() throws {
        let s = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(s.contains("if dynamicTypeSize.isAccessibilitySize { VStack(alignment: .leading, spacing: DiveSpacing.sm) { HStack(spacing: DiveSpacing.md) { railSlot modeBadge Spacer(minLength: 0) scorePill chevron } infoColumn } } else { HStack(spacing: DiveSpacing.md) { railSlot modeBadge infoColumn scorePill chevron } }"))
        XCTAssertTrue(s.contains("Text(title) .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)"), "긴 장소명이 접근성 크기에서 잘린다")
    }

    func testTheSummaryBecomesAListAtAccessibilitySizes() throws {
        let s = compact(try source("DiveComputer/DiveLogListView.swift"))
        let a = try XCTUnwrap(s.range(of: "var statsSummary: some View {"))
        let body = String(s[a.upperBound...].prefix(2400))
        XCTAssertTrue(body.contains("if dynamicTypeSize.isAccessibilitySize { return AnyView(VStack(spacing: DiveSpacing.sm) { summaryListRow("))
        XCTAssertEqual(body.components(separatedBy: "summaryListRow(label: \"").count - 1, 3, "요약 세 항목 모두 목록 행(호출만 센다 — 정의는 label: String)")
        XCTAssertTrue(s.contains("Text(unit.isEmpty ? value : value + \" \" + unit) .font(DiveTypography.Phone.primaryValue) .foregroundColor(color) .monospacedDigit() .fixedSize()"), "값이 잘릴 수 있다")
    }
}
