//
//  WatchOverlayTextFitTests.swift
//  watch Watch AppTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — 다이브 화면 위에 뜨는 글자의 **폭·줄 계약**.
//
//  폴란드어 라이브 다이브(-promoDepth animate)를 3초 간격으로 녹화해서 찾은 결함과, 같은 계열을 코드에서 더 찾은 것:
//   1. 입수 스플래시 제목이 단어 중간에서 줄을 바꿨다 — pl `NURKOWANI / E`(캡처), ru `ПОГРУЖЕНИ / Е`.
//   2. 안전정지 미완료 배너가 두 줄에서 잘렸다 — pl `PRZYSTANEK BEZPIECZEŃSTWA NIEUKO…`(캡처), ru.
//   3. 차단 사유 토스트가 **영어에서도** 두 줄에서 잘렸다 — 잘린 쪽이 'Use your backup computer.' 같은 행동 지시였다.
//   4. 워치 로그북 카드의 개수 문구가 폴란드어에서 영어('5 dives')였다.
//
//  폭은 근사하지 않는다(FreediveCompactLabelTests의 교훈) — 워치 런타임의 UIFont(SF Compact)로 실제 조판 폭을 잰다.
//  줄바꿈은 공백 단위 탐욕 배치로 센다. SwiftUI는 하이픈·대시 뒤에서도 끊을 수 있어 실제 줄 수는 이보다 같거나 적다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class WatchOverlayTextFitTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
    private let cjk: Set<String> = ["ja", "zh-Hans", "zh-Hant"]

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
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

    // MARK: - 1. 입수 스플래시

    func testDiveStartSplashTitleFitsOnOneLineInEveryLocale() throws {
        let f = font(DiveStartSplash.titleSize, .black)
        XCTAssertGreaterThanOrEqual(DiveStartSplash.titleSize * DiveStartSplash.titleMinimumScale, 8, "8pt 하한")
        for loc in locales {
            let title = try value("label.diving", loc)
            // 트레일링 자간 1회분을 빼지 않는다 — 그만큼 보수적.
            let natural = width(title, f, kern: DiveStartSplash.titleTracking)
            let needed = DiveStartSplash.titleWidth / natural
            XCTAssertGreaterThanOrEqual(needed, DiveStartSplash.titleMinimumScale,
                                        "\(loc) '\(title)': 한 줄에 들어가려면 \(needed)배가 필요한데 하한은 \(DiveStartSplash.titleMinimumScale)")
        }
    }

    func testDiveStartSplashTitleIsPinnedToOneLine() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let a = try XCTUnwrap(s.range(of: "private var diveStartSplashView: some View {"))
        let body = String(s[a.upperBound...].prefix(1400))
        XCTAssertTrue(body.contains("Text(\"label.diving\".localized) .font(.system(size: DiveStartSplash.titleSize, weight: .black))"))
        XCTAssertTrue(body.contains(".tracking(DiveStartSplash.titleTracking) .lineLimit(1) .minimumScaleFactor(DiveStartSplash.titleMinimumScale)"),
                      "제목이 한 줄 고정이 아니다 — 긴 한 단어가 단어 중간에서 끊긴다")
        XCTAssertTrue(body.contains(".padding(.horizontal, DiveStartSplash.horizontalInset)"), "측정한 폭과 실제 폭이 다르다")
    }

    // MARK: - 2. 안전정지 미완료 배너
    //   2.2: 이 배너의 옛 띠(11pt · 세 줄)는 Datum 클래식 경로에만 남아 있다가 DatumTopBanner로 바뀌었다(추가 결정 5). 이제 두 클래식의
    //   배너는 ClassicTopBannerClockZoneTests(Datum OFF)와 DatumTopBannerTests(Datum)가 14개 언어 × m/ft로 잰다.

    // MARK: - 3. 차단 사유 토스트 · HealthKit 사전 안내

    /// 토스트에 들어가는 모든 문구. %@는 가장 긴 실제 값(피트 '20 ft')으로 채운다.
    private let toastKeys = [
        "toast.healthkit_required_freedive_depth", "permission.motion.denied.toast",
        "toast.workout_unavailable_depth_fmt", "toast.healthkit_required_scuba",
        "label.deco_violation", "toast.altitude_conservative", "predive.healthkit_off_hint",
        "sensor.status.ready", "sensor.status.permission_pending", "sensor.status.permission_denied",
        "sensor.status.debug", "sensor.status.unsupported",
    ]

    func testBlockToastsWrapWithinTheirLineBudget() throws {
        let f = font(11, .semibold)
        var worst = (0, "")
        for loc in locales {
            for key in toastKeys {
                var text = try value(key, loc)
                if text.contains("%@") { text = String(format: text, "20 ft") }
                let n = try XCTUnwrap(lineCount(text, f, width: WatchTopBannerText.toastTextWidth, locale: loc),
                                      "\(loc) \(key): 한 단어가 토스트 폭보다 넓다 — '\(text)'")
                if n > worst.0 { worst = (n, "\(loc) \(key)") }
                XCTAssertLessThanOrEqual(n, WatchTopBannerText.toastLines, "\(loc) \(key): \(n)줄 — '\(text)'")
            }
        }
        // 옛 두 줄 제한이 실제로 모자랐다는 사실 자체를 고정한다 — 누가 2로 되돌리면 위 단언이 먼저 깨지지만,
        //   측정 폭이 바뀌어 모든 문구가 두 줄에 들어가게 되면 이 테스트의 전제를 다시 볼 것.
        XCTAssertGreaterThan(worst.0, 2, "가장 긴 토스트가 두 줄 이하다 — 측정 폭 가정을 확인할 것 (\(worst.1))")
        // 2.2.2(160)에서 의도적으로 바꾼 기대값: 종전 영어 문구('No depth below 20 ft — workout failed. Use your backup computer.')는 세 줄이라
        //   두 줄 제한이면 행동 지시가 잘렸다 — 그래서 줄 수 예산(toastLines)이 생겼다. 오너가 문구를 줄였고('No new depth below %@ — use your
        //   backup computer.', 워크아웃 실패 절 삭제) 지금은 두 줄에 든다. 그 사실을 고정한다: 다시 두 줄을 넘으면 행동 지시가 잘릴 위험이 돌아온 것이다.
        //   (줄 수 예산이 필요하다는 전제는 위의 '가장 긴 토스트 > 2줄' 단언이 계속 지킨다.)
        let en = String(format: try value("toast.workout_unavailable_depth_fmt", "en"), "20 ft")
        XCTAssertLessThanOrEqual(try XCTUnwrap(lineCount(en, f, width: WatchTopBannerText.toastTextWidth, locale: "en")), 2,
                                 "영어 '\(en)'가 두 줄을 넘는다 — 'use your backup computer.'가 두 줄 제한에서 잘릴 수 있다")
    }

    func testOverlayTextsUseTheLineBudgetAndGrowVertically() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertEqual(s.components(separatedBy: ".lineLimit(WatchTopBannerText.toastLines) .fixedSize(horizontal: false, vertical: true)").count - 1, 2,
                       "차단 사유 토스트와 HealthKit 사전 안내, 두 곳")
        // 2.2 추가 결정 5로 의도적으로 지운 기대값: 안전정지 미완료 배너의 옛 띠(11pt · incompleteBannerLines)는 Datum 클래식 경로에만 남아
        //   있다가 DatumTopBanner로 바뀌었다 — 두 클래식의 이 배너는 ClassicTopBannerClockZoneTests와 DatumTopBannerTests가 잰다.
        XCTAssertFalse(s.contains("WatchTopBannerText.incompleteBannerLines"), "지운 옛 띠의 줄 수 예산이 다시 쓰인다")
        XCTAssertFalse(s.contains("Text(toast) .font(.system(size: 11, weight: .semibold)) .lineLimit(2)"), "옛 두 줄 제한")
    }

    /// 읽을 시간 — 글자 수에 비례, 3–6 s. 그리고 타이머는 자기 토스트만 지운다.
    func testToastDurationScalesWithLengthAndTheTimerClearsOnlyItsOwnToast() throws {
        XCTAssertEqual(WatchTopBannerText.toastDuration(for: "DECO VIOLATION"), 3.0)
        let long = String(format: try value("toast.workout_unavailable_depth_fmt", "en"), "20 ft")
        XCTAssertGreaterThan(WatchTopBannerText.toastDuration(for: long), 3.0)
        XCTAssertEqual(WatchTopBannerText.toastDuration(for: String(repeating: "x", count: 500)), 6.0)
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(s.contains("DispatchQueue.main.asyncAfter(deadline: .now() + WatchTopBannerText.toastDuration(for: message)) { if blockReasonToast == message { blockReasonToast = nil } }"),
                      "앞 토스트의 타이머가 새 토스트를 지운다")
    }

    // MARK: - 4. 로그북 카드 개수 문구

    func testLogbookCountIsTranslatedInEveryLocale() throws {
        let enOne = try value("logbook.dive_count_one", "en"), enOther = try value("logbook.dive_count_other", "en")
        for loc in locales where loc != "en" {
            XCTAssertNotEqual(try value("logbook.dive_count_one", loc), enOne, "\(loc): 영어 그대로")
            XCTAssertNotEqual(try value("logbook.dive_count_other", loc), enOther, "\(loc): 영어 그대로")
            XCTAssertEqual(try value("logbook.dive_count_other", loc).components(separatedBy: "%d").count - 1, 1, loc)
        }
    }
}
