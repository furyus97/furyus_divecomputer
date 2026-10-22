//
//  AltitudePressureAdoptionTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09, 전체 감사 P0) — 고도 보정 기압이 '측정 없이 1.0'으로 굳지 않아야 한다.
//
//  [결함] 다이브 화면에 들어오면 @StateObject가 새 DiveSensorManager를 만들고
//  latestSurfacePressureBar는 nil이다 — 이 값은 CM 수면 기압 통지로만 채워진다. 물가에서
//  Ready → 액션 버튼으로 곧바로 시작하면 그 사이 통지가 한 번도 안 올 수 있고, 그러면 시작
//  스냅샷이 else 분기로 가서 pAtm을 1.0으로 **확정하고 다시 보지 않았다.**
//  입수 직후 첫 CM 측정이 0.79(해발 약 2,000 m)를 채워도 채택 경로가 없었다.
//
//  왜 P0인가: DecoEngine의 주석이 증명하듯 `pAtm ≤ 1.0 ⇒ 임계값 단조 하강 ⇒ NDL 비증가`다.
//  실제보다 **큰** pAtm(1.0)을 쓰면 천장이 얕아지고 NDL이 길어진다 — 비보수 = 부상 방향.
//
//  이 파일이 고정하는 것:
//   A1 미확정 플래그는 vm이 소유한다(뷰 로컬 @State면 코디네이터 추출 시 사본이 갈라진다 —
//      diveSurfacePressureBar가 정확히 그 이유로 vm으로 옮겨졌다).
//   A2 시작 스냅샷이 두 분기에서 플래그를 옳게 세우고/내린다.
//   A3 채택은 tick1s에서 폴링된다(@Published가 아니라 onChange가 불가능하다).
//   A4 채택은 **보수 방향으로만** — 같은 sanity 윈도우, min(측정, 1.0), 그리고 현재보다 낮을 때만.
//

import XCTest
@testable import watch_Watch_App

final class AltitudePressureAdoptionTests: XCTestCase {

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

    private func body(of signature: String, in src: String) -> String? {
        guard let a = src.range(of: signature),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else { return nil }
        return String(src[a.lowerBound..<e.upperBound])
    }

    // MARK: - A1 소유권

    func testProvisionalFlagIsOwnedByTheViewModel() throws {
        XCTAssertFalse(DiveViewModel().surfacePressureIsProvisional,
                       "기본값은 false여야 한다 — 정상(측정 있음) 경로가 뒤늦은 채택을 돌리면 안 된다")
        let view = try source("DiveMainView.swift")
        XCTAssertFalse(view.contains("@State private var surfacePressureIsProvisional"),
                       """
                       미확정 플래그가 뷰 로컬 @State다 — diveSurfacePressureBar가 vm으로 옮겨진 것과 \
                       같은 이유로(코디네이터 추출 시 사본 분기) vm이 소유해야 한다.
                       """)
    }

    // MARK: - A2 시작 스냅샷

    func testDiveStartMarksProvisionalOnlyWhenItFellBack() throws {
        let src = try source("DiveMainView.swift")
        guard let r = src.range(of: "if let measuredBar = sensorManager.latestSurfacePressureBar, (0.6...1.1).contains(measuredBar) {") else {
            return XCTFail("시작 스냅샷 분기를 찾지 못했다")
        }
        let block = compact(String(src[r.lowerBound..<src.index(r.lowerBound, offsetBy: 1200)]))
        XCTAssertTrue(block.contains("diveSurfacePressureBar = min(measuredBar, 1.0) vm.surfacePressureIsProvisional = false"),
                      "실측으로 확정했는데 미확정 표시를 내리지 않는다 — 이후 채택이 값을 다시 건드린다")
        XCTAssertTrue(block.contains("diveSurfacePressureBar = 1.0"), "폴백 대입이 사라졌다")
        XCTAssertTrue(block.contains("vm.surfacePressureIsProvisional = true"),
                      """
                      측정 없이 1.0으로 폴백했는데 미확정으로 표시하지 않는다 — 고도에서 pAtm 1.0이 \
                      다이브 내내 고정되고, 그 방향은 천장이 얕아지고 NDL이 길어지는 비보수다.
                      """)
    }

    // MARK: - A3 폴링 지점

    /// ⚠️ 이 테스트의 첫 판은 `src.contains("adoptDeferredSurfacePressureIfNeeded()")`만 봤는데,
    ///   그 문자열은 **함수 선언 자체**(`private func adoptDeferred…() {`)에도 들어 있어서
    ///   호출부를 통째로 지워도 통과했다(뮤테이션으로 확인됨). '선언됨'과 '호출됨'을 구분해야 한다.
    func testAdoptionIsPolledFromTheTick() throws {
        let src = compact(try source("DiveMainView.swift"))   // 주석 줄은 제거된 상태
        let name = "adoptDeferredSurfacePressureIfNeeded()"
        let occurrences = src.components(separatedBy: name).count - 1
        XCTAssertGreaterThanOrEqual(occurrences, 2,
                      """
                      선언만 있고 **호출이 없다**(코드에서 \(occurrences)회 등장 — 선언 1회뿐). \
                      latestSurfacePressureBar는 @Published가 아니라(측정마다 뷰 무효화를 피하려는 의도) \
                      onChange로 관찰할 수 없다 — 틱 폴링이 유일한 지점이다.
                      """)
        // 호출은 tick1s 본문 안이어야 한다(선언보다 뒤가 아니라, 틱 안).
        let tick = try XCTUnwrap(src.range(of: "private func tick1s() {"), "tick1s를 찾지 못했다")
        XCTAssertTrue(src[tick.upperBound...].contains(name),
                      "채택 호출이 tick1s 본문 안에 없다 — 다른 곳에서 부르면 폴링 주기가 보장되지 않는다")
    }

    // MARK: - A4 보수 방향

    func testAdoptionOnlyEverLowersPAtm() throws {
        let src = try source("DiveMainView.swift")
        let fn = compact(try XCTUnwrap(body(of: "private func adoptDeferredSurfacePressureIfNeeded() {", in: src)))
        XCTAssertTrue(fn.contains("guard vm.surfacePressureIsProvisional, isDiving else { return }"),
                      "미확정·다이브 중 게이트가 없다 — 실측으로 확정된 값을 덮거나 수면에서 돈다")
        XCTAssertTrue(fn.contains("(0.6...1.1).contains(measured)"),
                      "시작 스냅샷과 같은 sanity 윈도우를 쓰지 않는다 — 이상값이 pAtm에 들어간다")
        XCTAssertTrue(fn.contains("let adopted = min(measured, 1.0)"),
                      "min(측정, 1.0) 클램프가 없다 — pAtm > 1.0이면 NDL이 늘어난다(비보수)")
        XCTAssertTrue(fn.contains("guard adopted < diveSurfacePressureBar else { return }"),
                      """
                      '더 낮을 때만' 조건이 없다. 이게 빠지면 뒤늦은 측정이 pAtm을 **올릴** 수 있고, \
                      그 방향은 천장이 얕아지고 NDL이 길어지는 부상 방향이다.
                      """)
        XCTAssertTrue(fn.contains("UserDefaults.standard.set(diveSurfacePressureBar, forKey: \"diveSession.surfacePressureBar\")"),
                      "채택한 값을 영속하지 않는다 — 크래시 복구가 옛 1.0을 되살린다")
    }

    /// 한 번 유효 측정을 본 뒤에는 매 틱 재시도하지 않는다(더 낮지 않아 채택하지 않았더라도).
    func testFlagIsClearedOnceAValidMeasurementIsSeen() throws {
        let src = try source("DiveMainView.swift")
        let fn = try XCTUnwrap(body(of: "private func adoptDeferredSurfacePressureIfNeeded() {", in: src))
        let clearIdx = try XCTUnwrap(fn.range(of: "vm.surfacePressureIsProvisional = false")).lowerBound
        let lowerGuardIdx = try XCTUnwrap(fn.range(of: "guard adopted < diveSurfacePressureBar")).lowerBound
        XCTAssertLessThan(clearIdx, lowerGuardIdx,
                          "'더 낮을 때만' 가드보다 뒤에서 플래그를 내린다 — 값이 같으면 매 틱 다시 시도한다")
    }
}
