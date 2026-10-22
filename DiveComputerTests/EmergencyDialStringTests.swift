//
//  EmergencyDialStringTests.swift
//  DiveComputerTests
//
//  v2.0.2 (2026-09) — 화면에 보이는 응급 번호와 다이얼러에 들어가는 번호는 같아야 한다.
//
//   · 사용자가 입력한 국제 표기의 **맨 앞 `+` 하나**는 살아남는다. 148까지는 버려졌다.
//   · `*`, `#`, `,`, `;`는 계속 버린다 — 의도된 범위다. 그 결과값을 여기서 그대로 고정한다.
//   · 호출부는 RFC 3966의 opaque 형태 `tel:`를 쓴다. `tel://`면 `+`가 authority(host)로 들어간다.
//

import XCTest
@testable import DiveComputer

final class EmergencyDialStringTests: XCTestCase {

    // #filePath는 private 헬퍼에만 둔다 — 기본 인자를 가진 test 메서드는 XCTest가 아예 실행하지 않는다.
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

    // MARK: - 1) 오너에게 보고한 5개 문자열이 이 수정의 계약이다

    func testTheFiveReportedNumbersProduceTheDialledStringsWePromised() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("+82-2-790-0119"), "+8227900119",
                       "국제 표기의 맨 앞 +를 버렸다 — 해외에서 걸면 82가 로컬 접두로 먹혀 다른 번호로 나간다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("119"), "119",
                       "국내 단축번호에 +가 붙으면 걸리지 않는다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("+1 (919) 684-9111"), "+19196849111",
                       "DAN 24시간 응급선 — 이 칸의 대표값이 +1로 나가지 않는다")
        // 아래 두 줄은 **고쳐진 값이 아니라 148과 같은 값**이다. 내선/폴즈 표기를 어떻게 다룰지는
        // 오너 결정이고(`,` `;` `ext.` 모두 버려져 숫자가 이어 붙는다), 여기서 고정만 해 둔다.
        XCTAssertEqual(EmergencyNumbers.dialDigits("02-790-0119 ext. 5"), "0279001195",
                       "내선 처리를 바꿨다면 오너 결정인지 확인하고 이 기댓값을 함께 고쳐라")
        XCTAssertEqual(EmergencyNumbers.dialDigits("+82 10 1234 5678,,123"), "+821012345678123",
                       "DTMF 폴즈 처리를 바꿨다면 오너 결정인지 확인하고 이 기댓값을 함께 고쳐라")
    }

    // MARK: - 2) `+`는 맨 앞에서 하나만 살아난다

    func testPlusIsRestoredOnlyAtTheFrontAndOnlyOnce() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("82+119"), "82119",
                       "중간 +가 살아남으면 잘못된 URL이 된다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("++82 119"), "+82119",
                       "+가 중복으로 붙었다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("  +82 119"), "+82119",
                       "붙여넣은 앞 공백 때문에 국가 코드가 조용히 사라졌다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("\n+82 119"), "+82119",
                       "붙여넣기는 앞에 개행을 달고 온다 — 트림을 .whitespaces로 좁히면 여기서 +를 잃는다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("+"), "",
                       "숫자가 없는데 비어 있지 않으면 호출부 가드를 뚫고 tel:+ 가 만들어진다")
        XCTAssertEqual(EmergencyNumbers.dialDigits(""), "")
    }

    // MARK: - 3) 알려진 한계 — 괄호로 시작하는 국제 표기는 여전히 +를 잃는다(의도적 고정)

    /// '맨 앞의 +'라는 정의 그대로다. 넓히는 것은 별개 결정이므로 오늘 동작을 핀으로 남긴다.
    /// 이 핀이 `drop(while: { !$0.isNumber && $0 != "+" })` 류의 '조용한 확대' 뮤테이션을 잡는다.
    func testParenthesisedInternationalFormStillLosesItsPlus() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("(+82) 2 790 0119"), "8227900119",
                       "동작을 넓혔다면 의도한 결정인지 확인하라 — 이 핀은 그 확인을 강제하기 위한 것이다")
    }

    // MARK: - 4) `*` `#` `,` `;`는 계속 버린다(의도된 범위)

    /// `#`은 RFC 3986의 프래그먼트 구분자라 그대로 실으면 뒤가 잘려 조용히 다른 번호를 건다.
    /// `;`는 RFC 3966의 파라미터 구분자다. `,`/`;`는 내선 DTMF 페이로드이고 그 처리는 오너 결정이다.
    func testStarHashCommaAndSemicolonAreStillDropped() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("*100#"), "100")
        XCTAssertEqual(EmergencyNumbers.dialDigits("119,,1"), "1191")
        XCTAssertEqual(EmergencyNumbers.dialDigits("+82 2 790 0119;ext=5"), "+82279001195")
    }

    // MARK: - 5) 표에서 오는 지역 번호는 dialDigits를 지나도 값이 변하지 않는다

    func testRegionTableNumbersPassThroughDialDigitsUnchanged() throws {
        for code in ["KR", "US", "AU", "DE", "EG", "GB"] {
            let n = try XCTUnwrap(EmergencyNumbers.number(for: code), "표에서 \(code)가 사라졌다")
            XCTAssertEqual(EmergencyNumbers.dialDigits(n), n,
                           "지역 \(code)의 응급번호가 다이얼 직전에 바뀐다")
        }
        XCTAssertEqual(EmergencyNumbers.dialDigits(try XCTUnwrap(EmergencyNumbers.number(for: "AU"))), "000",
                       "선행 0이 사라지거나 +가 붙으면 000이 걸리지 않는다")
    }

    // MARK: - 6) 알려진 한계 — isNumber는 Nd뿐 아니라 Nl/No도 참이다

    /// 호출부의 `!digits.isEmpty`가 유일한 방어선이라고 주석에 적은 만큼, 그 가드가 무엇을
    /// 통과시키는지를 남겨 둔다. ASCII 숫자로 좁히거나 유니코드 숫자를 ASCII로 매핑하는 것은
    /// 별개 결정이다(좁히기만 하면 아랍-인도 숫자를 쓴 사용자의 버튼이 조용히 죽는다).
    func testNonAsciiNumeralsAreAKnownLimitOfTheEmptyGuard() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("٣"), "٣")
        XCTAssertEqual(EmergencyNumbers.dialDigits("½"), "½")
    }

    // MARK: - 7) tel: URL이 +를 그대로 싣는다

    func testTelURLKeepsThePlusUnescaped() throws {
        let digits = EmergencyNumbers.dialDigits("+82-2-790-0119")
        XCTAssertEqual(digits, "+8227900119")
        let url = try XCTUnwrap(URL(string: "tel:\(digits)"),
                                "tel: URL이 nil이다 — 이러면 응급 통화 버튼이 조용히 아무것도 하지 않는다")
        XCTAssertEqual(url.absoluteString, "tel:+8227900119")
        XCTAssertFalse(url.absoluteString.contains("%2B"),
                       "+를 퍼센트 인코딩하면 다이얼러에 %2B가 그대로 들어갈 수 있다")
    }

    // MARK: - 8) 호출부 드리프트 가드 — 두 곳 다 opaque 형태여야 한다

    func testSettingsBuildsTheOpaqueTelURLAtBothCallSites() throws {
        let src = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertFalse(src.contains(#"URL(string: "tel://\(digits)")"#),
                       """
                       authority 형태(tel://)로 돌아갔다. 이러면 국제 표기의 맨 앞 +가 host 파서를 탄다 — \
                       URL이 nil이 되면 응급 통화 버튼이 조용히 무반응이 된다.
                       """)
        let needle = #"if !digits.isEmpty, let url = URL(string: "tel:\(digits)") {"#
        XCTAssertTrue(src.contains(needle), "opaque 형태(tel:)의 호출부가 없다")
        XCTAssertEqual(src.components(separatedBy: needle).count - 1, 2,
                       "호출부는 사용자 입력 번호와 지역 번호 두 곳이다 — 한쪽만 고쳤다")
        XCTAssertTrue(src.contains("EmergencyNumbers.dialDigits(profile.emergencyNumber)"),
                      "사용자가 입력한 번호의 통화 경로가 사라졌다")
        XCTAssertTrue(src.contains("EmergencyNumbers.dialDigits(regionNumber)"),
                      "지역 번호가 dialDigits를 거치지 않는다")
    }
}
