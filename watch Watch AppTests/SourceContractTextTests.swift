//
//  SourceContractTextTests.swift
//  watch Watch AppTests
//
//  소스 계약이 쓰는 주석 지우기(SourceContractText)를 고정한다 — 줄 끝 주석에 옛 문장을 숨긴 변이가 계약을 통과하지 않게.
//

import XCTest

final class SourceContractTextTests: XCTestCase {

    func testCompactStripsTrailingCommentsButKeepsStrings() {
        let src = """
            // 줄 전체 주석
            let freshnessStamp = now // let freshnessStamp = DepthAvailabilityPolicy.hkFreshnessStamp(receivedAt: now)
            let url = "https://example.com" // 뒤 주석
            let quoted = "a \\"//\\" b" + "c" // 끝
                // 들여쓴 주석
            let slash = 4 / 2
            """
        let c = SourceContractText.compact(src)
        XCTAssertEqual(c, "let freshnessStamp = now let url = \"https://example.com\" let quoted = \"a \\\"//\\\" b\" + \"c\" let slash = 4 / 2")
        XCTAssertFalse(c.contains("hkFreshnessStamp"), "줄 끝 주석에 숨긴 문장이 계약 텍스트에 남았다")
        XCTAssertFalse(c.contains("주석"))
        XCTAssertFalse(c.contains("끝"))
    }

    func testStripCommentsKeepsLineStructure() {
        let src = "a // x\n// y\nb"
        XCTAssertEqual(SourceContractText.stripComments(src), "a \n\nb")
    }
}
