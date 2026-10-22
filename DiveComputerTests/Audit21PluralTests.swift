//
//  Audit21PluralTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — 개수 문구의 복수형.
//
//  결함: 개수를 넣는 문구 여덟 개가 복수 규칙 없는 .strings 한 형태였다 — 영어 '1 dives'·'Free trial · 1 days left'·
//  'Process 1 Photos'·'1 laps', 러시아어·폴란드어는 5 이상의 형태('%d погружений', '%d nurkowań') 하나라 1과 2–4가 틀렸다.
//  모두 .stringsdict로 옮겼고, 호출부는 `String(format:locale:)`로 채운다 — locale이 없으면 %#@…@ 규칙이 풀리지 않는다
//  (SubscriptionView.localizedFormat 주석의 v2.0 교훈).
//

import XCTest
@testable import DiveComputer

final class Audit21PluralTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private static let keys = ["log.month_count_format", "log.subtitle_count_format", "log.delete_selected_title_multi",
                               "settings.subscription_trial_subtitle", "freedive.session.count", "restore.cloud_complete_format",
                               "batch.process_count", "freedive.subdive.laps_fmt"]
    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 앱 번들의 해당 로케일 lproj로 포맷을 가져와 그 로케일의 복수 규칙으로 채운다(시뮬레이터 언어와 무관).
    private func render(_ key: String, _ loc: String, _ args: CVarArg...) throws -> String {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), "\(loc).lproj 없음")
        let bundle = try XCTUnwrap(Bundle(path: path))
        let format = bundle.localizedString(forKey: key, value: "«missing»", table: nil)
        XCTAssertNotEqual(format, "«missing»", "\(loc): \(key) 없음")
        return String(format: format, locale: Locale(identifier: loc), arguments: args)
    }

    func testEnglishSingularAndPlural() throws {
        XCTAssertEqual(try render("log.month_count_format", "en", 1), "1 dive")
        XCTAssertEqual(try render("log.month_count_format", "en", 2), "2 dives")
        XCTAssertEqual(try render("settings.subscription_trial_subtitle", "en", 1), "Free trial · 1 day left")
        XCTAssertEqual(try render("batch.process_count", "en", 1), "Process 1 Photo")
        XCTAssertEqual(try render("log.delete_selected_title_multi", "en", 1), "Delete 1 Dive Log?")
        XCTAssertEqual(try render("freedive.subdive.laps_fmt", "en", 1, 25, "m"), "1 lap × 25m", "위치 인자(%1$#@laps@)가 풀린다")
        XCTAssertEqual(try render("freedive.subdive.laps_fmt", "en", 3, 25, "yd"), "3 laps × 25yd")
    }

    /// 러시아어·폴란드어: 1 / 2–4 / 5+ 가 서로 다른 형태.
    func testSlavicFormsFollowTheCount() throws {
        XCTAssertEqual(try render("log.month_count_format", "ru", 1), "1 погружение")
        XCTAssertEqual(try render("log.month_count_format", "ru", 3), "3 погружения")
        XCTAssertEqual(try render("log.month_count_format", "ru", 5), "5 погружений")
        XCTAssertEqual(try render("log.month_count_format", "ru", 21), "21 погружение")
        XCTAssertEqual(try render("log.month_count_format", "pl", 1), "1 nurkowanie")
        XCTAssertEqual(try render("log.month_count_format", "pl", 3), "3 nurkowania")
        XCTAssertEqual(try render("log.month_count_format", "pl", 5), "5 nurkowań")
        XCTAssertEqual(try render("freedive.subdive.laps_fmt", "ru", 2, 50, "m"), "2 отрезка × 50m")
    }

    /// 모든 키 × 모든 로케일이 1·2·5·21에서 수를 담아 풀린다(키 이름이나 %#@ 조각이 새지 않는다).
    func testEveryKeyResolvesInEveryLocale() throws {
        for loc in Self.locales {
            for key in Self.keys {
                for n in [1, 2, 5, 21] {
                    let s = key == "freedive.subdive.laps_fmt" ? try render(key, loc, n, 25, "m") : try render(key, loc, n)
                    XCTAssertTrue(s.contains("\(n)"), "\(loc) \(key) \(n): 수가 없다 — \(s)")
                    XCTAssertFalse(s.contains("%"), "\(loc) \(key): 지정자가 샜다 — \(s)")
                    XCTAssertFalse(s.contains("#@"), "\(loc) \(key): 복수 변수가 풀리지 않았다 — \(s)")
                }
            }
        }
    }

    /// .strings에서는 빠지고(두 곳에 있으면 어느 쪽이 쓰일지 헷갈린다), 호출부는 locale을 넘긴다.
    func testKeysLiveOnlyInStringsdictAndCallSitesPassTheLocale() throws {
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            for key in Self.keys {
                XCTAssertFalse(strings.contains("\"\(key)\" = "), "\(loc): \(key)가 .strings에도 남아 있다")
            }
        }
        let sites: [(String, String, Int)] = [
            ("DiveComputer/DiveLogListView.swift", "String(format: \"log.subtitle_count_format\".localized, locale: .current, count)", 2),
            ("DiveComputer/DiveLogListView.swift", "String(format: \"log.month_count_format\".localized, locale: .current, count)", 1),
            ("DiveComputer/DiveLogListView.swift", "String(format: \"log.delete_selected_title_multi\".localized, locale: .current, count)", 1),
            ("DiveComputer/DiveLogDetailView.swift", "String(format: \"freedive.session.count\".localized, locale: .current, subs.count)", 1),
            ("DiveComputer/DiveLogDetailView.swift", "String(format: \"freedive.subdive.laps_fmt\".localized, locale: .current,", 1),
            ("DiveComputer/MeView.swift", "return String(format: key.localized, locale: .current, daysRemaining)", 1),
            ("DiveComputer/FeedbackView.swift", "String(format: \"settings.subscription_trial_subtitle\".localized, locale: .current, days)", 1),
            ("DiveComputer/PhotoEditor/BatchProcessingView.swift", "String(format: \"batch.process_count\".localized, locale: .current, selectedProjects.count)", 1),
            ("DiveComputer/iPhoneDiveViewModel.swift", "String(format: \"restore.cloud_complete_format\".localized, locale: .current, syncResult.logs.count)", 1),
        ]
        for (file, needle, count) in sites {
            XCTAssertEqual(try source(file).components(separatedBy: needle).count - 1, count, "\(file): \(needle)")
        }
    }
}

/// 스튜디오 리뷰 반영(2026-09-22): 프로젝트 개수 복수형 · 내보내기 도중 실패 문구.
final class Audit21StudioReviewFollowUpTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func render(_ key: String, _ loc: String, _ n: Int) throws -> String {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        let bundle = try XCTUnwrap(Bundle(path: try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"))))
        return String(format: bundle.localizedString(forKey: key, value: "«missing»", table: nil), locale: Locale(identifier: loc), n)
    }

    func testProjectCountIsPluralized() throws {
        XCTAssertEqual(try render("studio.projects_count_fmt", "en", 1), "1 project")
        XCTAssertEqual(try render("studio.projects_count_fmt", "en", 4), "4 projects")
        XCTAssertEqual(try render("studio.projects_count_fmt", "ru", 3), "3 проекта")
        XCTAssertEqual(try render("studio.projects_count_fmt", "pl", 5), "5 projektów")
        let studio = try source("DiveComputer/PhotoEditor/StudioTabView.swift")
        XCTAssertTrue(studio.contains("String(format: \"studio.projects_count_fmt\".localized, locale: .current,"))
        XCTAssertFalse(studio.contains("\\(\"studio.projects_count\".localized)"), "숫자 뒤에 복수 명사를 붙이던 옛 조립")
    }

    /// 준비 실패(reader/writer 설정)와 도중 실패(프레임 쓰기·오디오·마무리)를 구분한다.
    func testMidExportFailuresDoNotClaimASetupFailure() throws {
        let engine = try source("DiveComputer/PhotoEditor/VideoProcessingEngine.swift")
        XCTAssertEqual(engine.components(separatedBy: "?? msgWriter").count - 1, 1, "startWriting 가드 한 곳만 '준비 실패'")
        XCTAssertEqual(engine.components(separatedBy: "?? msgReader").count - 1, 1, "startReading 가드 한 곳만 '준비 실패'")
        XCTAssertEqual(engine.components(separatedBy: "?? msgEncode").count - 1, 4, "프레임 쓰기·오디오 두 곳·마무리")
        for loc in ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("\"video.err.encode\" = \""), "\(loc): video.err.encode 없음")
        }
    }
}

/// 스튜디오 리뷰 반영(2026-09-22): 배치는 작업 시작 시점의 저장본을 쓴다 — 대기 중 편집기 저장을 되돌리지 않는다.
final class Audit21BatchLatestProjectTests: XCTestCase {
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }
    func testEachJobStartsFromTheLatestStoredProject() throws {
        let processor = try source("DiveComputer/PhotoEditor/BatchProcessor.swift")
        XCTAssertTrue(processor.contains("let project = projectLookup?(jobs[index].project.id) ?? jobs[index].project"))
        XCTAssertFalse(processor.contains("            let project = jobs[index].project\n"), "대기열 스냅숏을 그대로 쓴다")
        let view = try source("DiveComputer/PhotoEditor/BatchProcessingView.swift")
        XCTAssertTrue(view.contains("projectLookup: { id in viewModel.photoProjects.first(where: { $0.id == id }) }"))
    }
}
