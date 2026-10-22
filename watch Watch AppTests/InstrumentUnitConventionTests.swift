//
//  InstrumentUnitConventionTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 감사 3라운드 #5) — 워치 계기의 시간 단위 표기 **관례**를 고정한다.
//
//  오너 결정: NDL/TTS의 `min` 은 **9개 지점 전부 유지**한다. 숫자만 두는 것보다 단위를 명시하는
//  편이 해석이 분명하고 안전하다. 그래서 이 배치는 코드를 바꾸지 않는다 — 이미 전부 `min` 이다.
//
//  이 테스트의 목적은 하나다: **부분 변경 방지.** 감사 발견은 "unit.minute 로 지역화하라"였는데,
//  그렇게 한 곳만 바꾸면 같은 다이브에서 '로그 상세 NDL = 12분' vs '다이브 중 NDL = 12 min' 이라는
//  새 불일치가 생긴다(발견이 든 근거 하나 — '같은 카드에 45분과 12 min이 섞인다' — 는 검증 결과
//  사실이 아니었다: durationMinutes 의 호출처는 로그북 목록 한 곳뿐이고 상세 화면은 쓰지 않는다).
//  전부 바꾸거나 전부 두거나여야 하며, 오너는 '전부 둔다'를 선택했다.
//

import XCTest
@testable import watch_Watch_App

final class InstrumentUnitConventionTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent("watch Watch App").appendingPathComponent(name),
                   encoding: .utf8)
    }

    /// 주석을 걷어낸 코드 줄만. `"min"` 은 주석에서도 인용되므로(예: ScubaMainScreenV2 의
    /// VoiceOver 설명 주석, V5MetricCard 의 파라미터 문서) 그대로 세면 개수가 부풀려진다.
    private func codeOnly(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// 계기에서 분 단위를 찍는 모든 지점 — 파일별 기대 개수.
    /// 값이 바뀌면 누군가 지점을 추가/삭제했다는 뜻이므로, 그때 관례를 다시 확인하라.
    private let sites: [(file: String, literalCount: Int)] = [
        ("ScubaMainScreenV2.swift", 7),                       // v5InfoRow ×2, v5StopPageStat ×2, v5ReferenceMetric ×2, Text("min") ×1
        ("DiveDisplayRenderer.swift", 1),                     // RenderedField(.ndl)
        ("Components/V5/V5MetricCard.swift", 2),              // #Preview 전용
    ]

    func testEveryInstrumentMinuteUnitUsesTheSameLiteral() throws {
        var total = 0
        for site in sites {
            let src = codeOnly(try source(site.file))
            let n = src.components(separatedBy: "\"min\"").count - 1
            XCTAssertEqual(n, site.literalCount, """
                \(site.file) 의 "min" 리터럴이 \(n)개다(기대 \(site.literalCount)). \
                지점이 늘거나 줄었다면 관례를 전부 다시 맞췄는지 확인하라 — 부분 변경은 금지다.
                """)
            total += n
        }
        XCTAssertEqual(total, 10, "계기의 분 단위 지점 총합이 바뀌었다")
    }

    /// 핵심 계약: NDL/TTS 자리에 지역화 키가 섞이면 안 된다(그 순간 부분 변경이 된다).
    func testNoInstrumentSiteLocalizesTheMinuteUnitOnItsOwn() throws {
        for site in sites {
            let src = codeOnly(try source(site.file))
            XCTAssertFalse(src.contains("unit: \"unit.minute\".localized"), """
                \(site.file) 의 계기 단위 하나가 지역화됐다. 한 곳만 바꾸면 '로그 상세 12분' vs \
                '다이브 중 12 min' 처럼 같은 개념이 화면마다 달라진다 — 9개 지점을 전부 바꾸거나 전부 두어라.
                """)
            XCTAssertFalse(src.contains("Text(\"unit.minute\".localized)"),
                           "\(site.file) 의 Text(\"min\") 하나가 지역화됐다 — 같은 이유로 금지")
        }
    }

    /// CLAUDE.md 규약: unit.minute 는 SI "min"이며 절대 "m"이 아니다(수심 m과 충돌).
    /// 이 관례를 지키는 한 리터럴 "min" 과 unit.minute 는 영어에서 같은 문자열이다.
    func testTheLocalizedMinuteKeyStillMeansMinNotMeters() throws {
        let en = try String(contentsOf: repoRoot()
            .appendingPathComponent("watch Watch App/en.lproj/Localizable.strings"), encoding: .utf8)
        XCTAssertTrue(en.contains("\"unit.minute\" = \"min\";"),
                      "unit.minute 가 \"min\" 이 아니다 — 수심 m 과 충돌하는 표기가 들어갔는지 확인하라")
    }
}
