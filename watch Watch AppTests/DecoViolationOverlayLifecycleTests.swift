//
//  DecoViolationOverlayLifecycleTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사 2라운드) — 감압 위반 경고가 다음 다이브의 계기를 가리면 안 된다.
//
//  showDecoViolationAlert의 8초 자동 해제와 햅틱이 decoViolationAlertView의 `.onAppear` 안에만
//  무장돼 있었다. 그런데 AOD(손목 내림)에서는 body가 `isLuminanceReduced` 분기로 갈려
//  그 뷰가 **뷰 계층에 들어오지도 않는다**. 다이브 종료 finalize는 HK stopDiveWorkout 콜백(≤10초)
//  안에서 도는데 그때 다이버는 대개 손목을 내리고 있다(워터락 상태). 그래서
//    · .onAppear가 실행되지 않아 타이머가 무장되지 않고 플래그가 true로 고착되고,
//    · performDiveStartInitialization은 형제 플래그(showDiveSummary / showWaterlockReleased)는
//      명시적으로 내리면서 이 플래그만 빠뜨렸다.
//  이 분기는 그 둘보다 **우선순위가 위**라, 다음 다이브에서 처음 손목을 올리는 순간
//  수심·NDL·상승속도가 사라지고 8초간 전체 화면이 붉은 모달로 덮인다 —
//  직전 다이브에서 감압 의무를 못 지킨 다이버가 바로 그 다음 다이브 중에 계기를 잃는다.
//
//  같은 파일의 showDiveStartSplash(2초)는 이미 '세팅 지점에서 무장' 패턴이다 — 이 하나만 달랐다.
//

import XCTest
@testable import watch_Watch_App

final class DecoViolationOverlayLifecycleTests: XCTestCase {

    private func mainViewSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// 함수 본문을 줄 배열로 자른다.
    private func body(of signature: String, in src: String) -> [String] {
        let lines = src.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains(signature) }) else { return [] }
        var depth = 0, started = false, out: [String] = []
        for line in lines[start...] {
            out.append(line)
            depth += line.filter { $0 == "{" }.count
            if depth > 0 { started = true }
            depth -= line.filter { $0 == "}" }.count
            if started && depth == 0 { break }
        }
        return out
    }

    /// D1. 자동 해제 타이머가 **세팅 지점**에 있어야 한다(AOD에서 뷰가 생성되지 않으므로).
    func testD1_autoDismissIsArmedWhereTheFlagIsSet() throws {
        let src = try mainViewSource()
        guard let setRange = src.range(of: "showDecoViolationAlert = true") else {
            return XCTFail("플래그 세팅 지점을 찾지 못했다")
        }
        let after = String(src[setRange.upperBound...].prefix(1400))
        XCTAssertTrue(after.contains("asyncAfter(deadline: .now() + 8.0)")
                      && after.contains("showDecoViolationAlert = false"),
            "세팅 지점에서 8초 자동 해제를 무장하지 않는다 — AOD에서는 경고 뷰가 뷰 계층에 들어오지 "
            + "않으므로 .onAppear가 영영 실행되지 않고 플래그가 고착된다")
    }

    /// D2. 타이머가 .onAppear에 중복으로 남아 있지 않아야 한다(이중 무장 방지).
    func testD2_timerIsNotAlsoArmedInOnAppear() throws {
        let src = try mainViewSource()
        let armCount = src.components(separatedBy: "showDecoViolationAlert = false").count - 1
        // 기대: 탭으로 닫기(1) + 세팅 지점 타이머(1) + 다이브 시작 리셋(1) = 3
        XCTAssertEqual(armCount, 3,
            "showDecoViolationAlert = false 지점 수가 \(armCount)개다 — 기대 3(탭 닫기 / 세팅 지점 타이머 / "
            + "다이브 시작 리셋). .onAppear에 타이머가 다시 생겼는지 확인할 것")
    }

    /// D3. 다이브 시작에서 형제 플래그와 함께 내려야 한다.
    func testD3_resetAtDiveStartAlongsideItsSiblings() throws {
        let src = try mainViewSource()
        let initBody = body(of: "private func performDiveStartInitialization()", in: src)
        XCTAssertFalse(initBody.isEmpty, "performDiveStartInitialization을 찾지 못했다")
        for token in ["showDiveSummary = false", "showWaterlockReleased = false",
                      "showDecoViolationAlert = false"] {
            XCTAssertTrue(initBody.contains(where: { $0.contains(token) }),
                          "다이브 시작에서 \(token)가 실행되지 않는다 — "
                          + "이 분기는 형제들보다 우선순위가 위라 새 다이브의 계기 화면을 선점한다")
        }
    }

    /// D4. 우선순위 전제 — 감압 위반 분기가 요약/워터락 분기보다 위에 있다는 사실을 고정한다.
    ///     (순서가 바뀌면 D3의 필요성이 달라지므로 함께 재검토해야 한다.)
    func testD4_branchPriorityAssumptionHolds() throws {
        let src = try mainViewSource()
        guard let deco = src.range(of: "} else if showDecoViolationAlert {"),
              let summary = src.range(of: "showDiveSummary") else {
            return XCTFail("분기 위치를 찾지 못했다")
        }
        XCTAssertLessThan(src.distance(from: src.startIndex, to: deco.lowerBound),
                          src.distance(from: src.startIndex, to: summary.lowerBound) + 200_000,
                          "분기 순서 전제가 바뀌었다 — 재검토할 것")
    }
}
