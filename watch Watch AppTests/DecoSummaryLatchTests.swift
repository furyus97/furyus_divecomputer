//
//  DecoSummaryLatchTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 전체 감사 P1) — 요약 화면의 DECO 판정은 **다이브 단위 래치**여야 한다.
//
//  [결함] `summaryDecoViolated = decoRequired` — endDive 시점의 **순간** 감압 의무를 읽었다.
//    수면 off-gassing은 의무를 빠르게 해제한다(복제 시뮬: 24 m +2분 ≈ 24 s, 18 m +2분 ≈ 34 s,
//    30 m +5분 ≈ 50 s). 반면 endDive는 출수 이벤트 뒤 60 s 카운트다운, 또는 surfacing 180 s
//    프롬프트 + 60 s를 거쳐 호출된다. 즉 **정지를 생략하고 올라온 다이브일수록** 그 사이에
//    의무가 꺼져, 요약에 초록 'OK'로 찍혔다 — 다이버가 자기 위반을 확인할 유일한 화면에서.
//
//  [왜 decoWasRequiredThisDive를 쓰면 안 되나] 그 래치는 '다이브 중 한 번이라도 의무가 있었나'다.
//    정지를 모두 지킨 정상 감압 다이브도 참이므로, 그걸 쓰면 반대 방향으로 틀린다(거짓 VIOL).
//    필요한 것은 '**의무를 진 채 수면에 도달했는가**'라는 별도의 래치다.
//

import XCTest
@testable import watch_Watch_App

final class DecoSummaryLatchTests: XCTestCase {

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 요약이 읽는 값

    func testSummaryReadsTheLatchNotTheInstantaneousObligation() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertFalse(src.contains("summaryDecoViolated = decoRequired "),
                       """
                       요약 DECO가 endDive 시점의 순간 decoRequired를 읽는다. 수면 off-gassing이 \
                       카운트다운(60~300 s) 안에 의무를 해제하므로, 감압을 생략하고 올라온 다이브가 \
                       초록 'OK'로 요약된다.
                       """)
        XCTAssertTrue(src.contains("summaryDecoViolated = vm.surfacedWithDecoObligation || decoRequired"),
                      "요약이 '의무를 진 채 수면 도달' 래치를 읽지 않는다")
        XCTAssertFalse(src.contains("summaryDecoViolated = vm.decoWasRequiredThisDive"),
                       """
                       '한 번이라도 의무가 있었나' 래치를 쓰면 정지를 모두 지킨 정상 감압 다이브까지 \
                       VIOL로 찍힌다 — 반대 방향의 오보다.
                       """)
    }

    // MARK: - 래치가 세워지는 지점

    func testLatchIsSetWhileSurfacingWithAnObligation() throws {
        let src = try source("DiveMainView.swift")
        // v2.0.1 (오너 결정 2026-09-13 자동 종료): 블록을 **찾는 앵커만** 재고정한다 — 조건이
        //   `(phase == .surfacing || surfaceExitEvidence) && decoRequired`로 넓어졌다. (A)/(B) 자동 종료가 감압 의무 중
        //   거부·보류하는 동안, FSM이 .diving에 고착된 채 물 밖에 있는 다이버에게도 같은 반복 경보와 래치가 필요해서다.
        //   아래 두 단언(래치 세움 + 영속)은 그대로다 — 계약은 '수면 + 감압 의무 블록이 래치를 세운다'로 불변이고,
        //   조건 문자열 자체는 ScubaSurfaceEndWiringContractTests.testSurfaceDecoRepeatAlsoRunsUnderExitEvidence가 고정한다.
        guard let r = src.range(of: "if (vm.stateEngine.phase == .surfacing || surfaceExitEvidence) && decoRequired {") else {
            return XCTFail("surfacing + 감압 의무 블록을 찾지 못했다 — 래치를 세울 지점이 사라졌다")
        }
        let block = compact(String(src[r.lowerBound..<src.index(r.lowerBound, offsetBy: 600)]))
        XCTAssertTrue(block.contains("vm.surfacedWithDecoObligation = true"),
                      "수면 도달 시점에 래치를 세우지 않는다 — 요약은 이 순간의 사실을 알아야 한다")
        XCTAssertTrue(block.contains("DiveSessionStore.surfacedWithDecoObligation = true"),
                      "래치를 영속하지 않는다 — 크래시 뒤 finalize가 사실을 잊는다")
    }

    // MARK: - 다이브 단위 — 리셋과 재수화

    func testLatchIsResetAtDiveStartInBothMemoryAndStore() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("vm.surfacedWithDecoObligation = false"),
                      "다이브 시작에서 메모리 래치를 리셋하지 않는다 — 이전 다이브의 위반이 따라온다")
        XCTAssertTrue(src.contains("DiveSessionStore.surfacedWithDecoObligation = false"),
                      "다이브 시작에서 영속 래치를 리셋하지 않는다 — 다음 다이브가 계속 VIOL로 요약된다")
    }

    func testLatchIsRehydratedForRecoveryCandidates() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("if DiveSessionStore.surfacedWithDecoObligation { vm.surfacedWithDecoObligation = true"),
                      """
                      복구 후보에서 래치를 되살리지 않는다. 크래시 뒤 finalize는 새 vm(래치 false)으로 \
                      실행되므로, 감압을 생략한 다이브가 다시 초록 'OK'로 요약된다.
                      """)
    }

    // MARK: - 퍼지·원격 초기화 목록에 자동 포함되는가

    /// 이 레포에서 반복해서 터진 결함 부류: 키를 추가하고 초기화 목록에 넣는 것을 잊는다
    /// (tissuesPN2 vs tissuesPN2JSON, 존재하지 않던 NoFly 키 3개). DiveSessionStore.Key에
    /// 넣으면 두 목록이 자동으로 따라오므로, 여기서 '실제로 들어 있는지'를 확인한다.
    func testLatchKeyIsCoveredByThePurgeLists() {
        XCTAssertTrue(DiveSessionStore.allKeyStrings.contains("diveSession.surfacedWithDecoObligation"),
                      """
                      새 세션 키가 allKeyStrings에 없다 — 계정 삭제·원격 초기화·최초 실행 퍼지가 \
                      이 값을 남긴다. 남의 기기에서 넘어온 위반 표시가 첫 다이브 요약에 뜬다.
                      """)
    }

    func testLatchRoundTripsThroughTheStore() {
        let original = DiveSessionStore.surfacedWithDecoObligation
        defer { DiveSessionStore.surfacedWithDecoObligation = original }
        DiveSessionStore.surfacedWithDecoObligation = true
        XCTAssertTrue(DiveSessionStore.surfacedWithDecoObligation)
        DiveSessionStore.surfacedWithDecoObligation = false
        XCTAssertFalse(DiveSessionStore.surfacedWithDecoObligation)
    }
}
