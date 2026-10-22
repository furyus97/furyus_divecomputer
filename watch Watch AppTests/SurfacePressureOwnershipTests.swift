//
//  SurfacePressureOwnershipTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 고도 보정 기압(diveSurfacePressureBar)의 소유권 회귀 잠금.
//
//  왜 이 테스트가 있는가:
//    이 값은 다이브 시작 시 `min(측정, 1.0)`으로 갱신되고, 매 틱 DecoEngine.tick(pAtm:)으로
//    넘어간다. DecoEngine의 증명대로 `pAtm ≤ 1.0 ⇒ 임계값 단조 하강 ⇒ NDL 비증가`이므로,
//    실제보다 **큰** pAtm을 쓰면 천장이 얕아지고 NDL이 길어진다 — 비보수 = 부상 방향.
//
//    이 값이 뷰 로컬 @State였을 때, tick1s를 코디네이터로 추출하면 코디네이터가 init 시점에
//    복사해 '다이브 시작 갱신 이전의 1.0'을 붙드는 경로가 열려 있었다(해발 2000m에서 0.79여야
//    할 값이 1.0). 소유권을 DiveViewModel로 옮겨 그 경로를 막았고, 이 테스트가 되돌아가는 것을
//    막는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class SurfacePressureOwnershipTests: XCTestCase {

    func testDefaultsToSeaLevel() {
        // 기존 출시 동작: 미설정 시 1.0(해수면) — 회귀하면 고도 보정이 조용히 켜진다.
        XCTAssertEqual(DiveViewModel().diveSurfacePressureBar, 1.0, accuracy: 1e-12)
    }

    func testValueIsOwnedByViewModelNotTheView() throws {
        // 뷰가 아니라 vm이 소유해야 코디네이터 추출 시 stale 복사본이 생기지 않는다.
        let vm = DiveViewModel()
        vm.diveSurfacePressureBar = 0.79       // 해발 약 2,000m
        XCTAssertEqual(vm.diveSurfacePressureBar, 0.79, accuracy: 1e-12,
                       "vm이 값을 보유하지 못하면 틱과 다이브 시작이 서로 다른 사본을 본다")
    }

    /// DiveMainView 소스를 읽는다.
    /// ⚠️ 이 헬퍼가 따로 있는 이유: 테스트 메서드에 기본값 매개변수(file: StaticString = #filePath)를
    ///   두면 XCTest가 인자 없는 메서드만 확실히 실행하므로 **조용히 건너뛸 수 있다**.
    ///   실제로 이 파일의 첫 판에서 그 실수를 했고, 회귀를 주입해도 테스트가 통과했다.
    private func diveMainViewSource() throws -> String {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile.deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// 소스 수준 잠금 — 뷰가 이 값을 자기 @State로 되돌리지 못하게 한다.
    func testViewDoesNotRedeclareItAsLocalState() throws {
        let view = try diveMainViewSource()
        XCTAssertFalse(view.contains("@State private var diveSurfacePressureBar"),
                       "diveSurfacePressureBar가 뷰 로컬 @State로 되돌아갔다 — "
                       + "코디네이터 추출 시 갱신 이전 값(1.0)을 붙드는 비보수 경로가 다시 열린다")
        XCTAssertTrue(view.contains("private var diveSurfacePressureBar: Double { get { vm.diveSurfacePressureBar }"),
                      "뷰의 접근자가 vm으로 위임하지 않는다")
    }

    /// 클램프 규약(≤ 1.0)이 살아 있는지 — 이것이 '보수 방향만' 보장의 근거다.
    func testDiveStartClampIsPresentInSource() throws {
        let view = try diveMainViewSource()
        XCTAssertTrue(view.contains("diveSurfacePressureBar = min(measuredBar, 1.0)"),
                      "다이브 시작 클램프가 사라졌다 — pAtm > 1.0이면 NDL이 늘어난다(비보수)")
        XCTAssertTrue(view.contains("diveSurfacePressureBar = min(savedSurfaceBar, 1.0)"),
                      "복원 경로의 클램프가 사라졌다")
    }
}
