//
//  AODModalCoverageTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09) — 손목을 내린 다이버에게 응답을 요구하는 화면이 보이지 않던 구조적 공백.
//
//  DiveMainView.body는 최상위에서 세 갈래다: 프리다이브 / `isLuminanceReduced`(AOD) / 그 외
//  (scubaUltraDiveComputerView). 모달 우선순위는 **그 외** 쪽에만 온전히 있었고, AOD 분기는
//  sensorLostHoldActive 하나만 확인한 뒤 곧바로 계기 화면(aodMainView)을 그렸다.
//
//  그래서 손목을 내린 다이버에게 보이지 않던 것:
//    · diveEndConfirmationView — 60초 자동 종료 카운트다운이 도는 창. 안 그리면 응답 기회 없이 흐른다.
//    · decoViolationAlertView — 감압 의무 미완 수면 도달 경고. 하필 이 상태(finalize가 HK 콜백
//      ≤10초 안에서 돌고 그때는 워터락 중)에서 손목이 내려가 있을 확률이 높다.
//
//  이 공백은 코드베이스가 이미 한 번 밟았다 — DecoViolationOverlayLifecycleTests의 머리말이
//  "AOD에서는 body가 isLuminanceReduced 분기로 갈려 그 뷰가 뷰 계층에 들어오지도 않는다"고 적고 있다.
//  그때는 8초 타이머의 무장 위치만 옮겼고 구조적 공백은 남았다. v1.1.6이 sensorLostHoldView를
//  AOD에 넣은 것도 같은 형태의 수정이었다 — 즉 이 결함은 한 건씩 세 번 반복됐다.
//
//  그래서 이 테스트는 개별 뷰가 아니라 **집합**을 고정한다: 응답을 요구하거나 안전을 알리는 모달은
//  두 분기 모두에 있어야 한다. 새 모달을 메인 분기에만 추가하면 여기서 잡힌다.
//

import XCTest

final class AODModalCoverageTests: XCTestCase {

    /// 두 분기 모두에 있어야 하는 모달 — 응답을 요구하거나(카운트다운) 안전 사실을 알린다.
    private let mustAppearInBoth = [
        "sensorLostHoldView",
        "diveEndConfirmationView",
        "decoViolationAlertView",
    ]

    private func source(file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("watch Watch App").appendingPathComponent("DiveMainView.swift")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("DiveMainView.swift를 열 수 없다: \(url.path)")
            return ""
        }
        return text
    }

    /// body의 AOD 분기 본문. 주석은 걷어낸다 — 이 분기의 주석이 넣지 않은 뷰 이름들을 언급하므로
    ///   문자열 포함만 보면 오탐이 난다.
    private func aodBranchBody() throws -> String {
        let src = try source()
        guard let start = src.range(of: "} else if isLuminanceReduced {") else {
            XCTFail("AOD 분기를 찾지 못했다 — 조건식이 바뀌었다면 이 계약을 옮겨라")
            return ""
        }
        // 다음 최상위 else까지가 이 분기의 본문.
        guard let end = src.range(of: "\n            } else {", range: start.upperBound..<src.endIndex) else {
            XCTFail("AOD 분기의 끝을 찾지 못했다")
            return ""
        }
        return String(src[start.upperBound..<end.lowerBound])
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func mainBranchBody() throws -> String {
        let src = try source()
        guard let start = src.range(of: "var scubaUltraDiveComputerView: some View {") else {
            XCTFail("scubaUltraDiveComputerView를 찾지 못했다")
            return ""
        }
        // 모달 우선순위 Group만 보면 충분하다 — 첫 200줄.
        let tail = src[start.upperBound...]
        return String(tail.prefix(8000))
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testSafetyModalsAreRenderedInAODBranch() throws {
        let aod = try aodBranchBody()
        for view in mustAppearInBoth {
            XCTAssertTrue(aod.contains(view), """
                AOD 분기가 \(view)를 그리지 않는다. 손목을 내린 다이버는 이 화면을 볼 수 없고, \
                카운트다운이 도는 창이라면 응답할 기회 없이 시간이 흐른다. \
                (v1.1.6의 sensorLostHoldView 수정과 같은 형태의 공백이다.)
                """)
        }
    }

    func testSafetyModalsAlsoExistInMainBranch() throws {
        let main = try mainBranchBody()
        for view in mustAppearInBoth {
            XCTAssertTrue(main.contains(view),
                          "\(view)가 메인 분기에서 사라졌다 — 집합의 전제가 깨졌으니 목록을 갱신해라")
        }
    }

    /// 우선순위가 두 분기에서 같아야 한다. 순서가 어긋나면 같은 상태에서 다른 화면이 뜬다.
    func testModalPrecedenceMatchesBetweenBranches() throws {
        func order(_ body: String) -> [String] {
            mustAppearInBoth
                .compactMap { v in body.range(of: v).map { (v, body.distance(from: body.startIndex, to: $0.lowerBound)) } }
                .sorted { $0.1 < $1.1 }
                .map { $0.0 }
        }
        let a = order(try aodBranchBody())
        let m = order(try mainBranchBody())
        XCTAssertEqual(a, m, """
            모달 우선순위가 AOD와 메인 분기에서 다르다(AOD=\(a), 메인=\(m)). \
            두 조건이 동시에 참일 때 손목 각도에 따라 다른 화면이 뜬다.
            """)
    }

    /// 감압 위반의 8초 자동 해제는 뷰의 .onAppear가 아니라 세팅 지점에 있어야 한다.
    /// AOD에서도 뷰가 생성되게 바뀌었지만, 무장 위치를 되돌리면 안 된다 —
    /// 세팅 지점 무장이 어느 경로에서도 정확하고, .onAppear로 되돌리면 이중 무장이 된다.
    func testDecoViolationAutoDismissStaysArmedAtSetPoint() throws {
        let src = try source()
        guard let set = src.range(of: "showDecoViolationAlert = true") else {
            return XCTFail("감압 위반 세팅 지점을 찾지 못했다")
        }
        let window = String(src[set.upperBound...].prefix(1400))
        XCTAssertTrue(window.contains("asyncAfter") && window.contains("showDecoViolationAlert = false"),
                      """
                      8초 자동 해제가 세팅 지점에서 무장되지 않는다. .onAppear로 되돌리면 \
                      플래그가 true로 고착될 수 있고(과거 결함), 지금은 AOD에서도 뷰가 생성되므로 \
                      양쪽에 두면 이중 무장이 된다.
                      """)
    }
}
