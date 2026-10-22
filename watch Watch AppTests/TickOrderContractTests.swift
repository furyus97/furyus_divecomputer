//
//  TickOrderContractTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 1Hz 틱의 **실행 순서** 계약 — 소스 수준 특성화.
//
//  왜 이런 형태인가: tick1s()는 SwiftUI View의 private 메서드라 호출할 수 없고, 그 안의
//  안전 계약 중 일부는 '값'이 아니라 '순서'다. 값 계약은 DiveTickPlanner로 뽑아 테스트했지만
//  순서는 코드 위치에만 존재했다 — 누가 두 블록을 맞바꿔도 216개 테스트가 전부 초록이었다.
//  그래서 소스를 읽어 호출 순서를 검사한다. 우아하지 않지만, 이 계약을 지킬 수 있는
//  유일한 자동 수단이고, 리팩터로 코드가 다른 파일로 옮겨가도 앵커만 갱신하면 계속 쓸 수 있다.
//
//  고정하는 순서와 그 이유:
//   1. 워터락 동기화가 가장 먼저 — 이후 모든 UI/전이 판단이 OS 상태를 단일 권위로 삼는다.
//   2. 갭 판정 → 갭 감압 보상. 갭 보상은 상태엔진보다 먼저 와야 그 구간의 조직 로딩이
//      이번 틱의 전이 판정에 반영된다.
//   3. 상태엔진 tick → 센서 상태 판정 → 코어엔진 tick.
//      센서 판정이 코어엔진보다 뒤면 AlarmEngine이 이전 틱의 센서 상태로 경보를 낸다.
//   4. 표시 스냅샷(DiveDisplayData) → 프레젠테이션 갱신. 스냅샷은 모든 @State 갱신 이후여야
//      한 프레임 뒤처지지 않는다(코드 주석이 명시하는 계약).
//   5. 감압 게이트 → 감압 디스패치가 **마지막**. 앞 단계에서 갱신된 수심·조직·상태를
//      모두 반영한 뒤 액터로 넘긴다.
//

import XCTest

final class TickOrderContractTests: XCTestCase {

    /// tick1s()가 들어 있는 소스를 **워치 타깃 전체에서** 찾는다.
    ///
    /// v1.1.7 (자기 감사): 처음에는 DiveMainView.swift만 열었는데, tick1s가 다른 파일로
    ///   옮겨가면 파일에서 찾지 못해 XCTSkip으로 **조용히 통과**했다. 즉 리팩터를 하는 바로 그
    ///   순간에 안전망이 사라지는 구조였다 — 이 테스트가 존재하는 이유와 정반대다.
    ///   이제 폴더 전체를 뒤지고, 못 찾으면 skip이 아니라 **실패**한다.
    private func tickSource(file: StaticString = #filePath) throws -> String {
        let testFile = URL(fileURLWithPath: "\(file)")
        let repoRoot = testFile.deletingLastPathComponent().deletingLastPathComponent()
        let watchDir = repoRoot.appendingPathComponent("watch Watch App")
        let fm = FileManager.default
        guard let e = fm.enumerator(at: watchDir, includingPropertiesForKeys: nil) else {
            XCTFail("워치 소스 폴더를 열 수 없다: \(watchDir.path)")
            return ""
        }
        for case let url as URL in e where url.pathExtension == "swift" {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.contains("func tick1s()") { return text }
        }
        XCTFail("tick1s()를 워치 타깃 어디에서도 찾지 못했다. "
                + "이름이 바뀌었다면 이 테스트의 앵커를 함께 갱신할 것 — "
                + "찾지 못했다고 조용히 통과시키면 순서 계약이 무방비가 된다.")
        return ""
    }

    /// tick1s() 본문만 잘라낸다(중괄호 균형 기준).
    private func tick1sBody(_ source: String) throws -> [String] {
        let lines = source.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("func tick1s()") }) else {
            XCTFail("tick1s() 선언을 찾지 못했다")
            return []
        }
        var depth = 0, started = false
        for i in start..<lines.count {
            depth += lines[i].filter { $0 == "{" }.count
            depth -= lines[i].filter { $0 == "}" }.count
            if lines[i].contains("{") { started = true }
            if started && depth == 0 { return Array(lines[start...i]) }
        }
        XCTFail("tick1s() 본문의 끝을 찾지 못했다")
        return []
    }

    /// 각 앵커가 처음 등장하는 위치(없으면 nil).
    private func firstIndex(of needle: String, in body: [String]) -> Int? {
        body.firstIndex(where: { $0.contains(needle) })
    }

    func testEngineCallOrderIsPreserved() throws {
        let body = try tick1sBody(try tickSource())
        XCTAssertGreaterThan(body.count, 100, "tick1s 본문을 제대로 잘라내지 못했다")

        // (설명, 소스 앵커) — 이 순서대로 나타나야 한다.
        let contract: [(String, String)] = [
            ("워터락 동기화",       "synchronizeWaterLockState"),
            ("갭 판정",             "DiveTickPlanner.gapCompensationSeconds"),
            ("갭 감압 보상",        "engine.compensateGap"),
            // v2.0.1 (오너 결정 2026-09-13 자동 종료): 수면 자동 종료 판정은 상태엔진 틱 **앞**이다 — 종료한 틱은
            //   return으로 나머지를 건너뛴다(끝난 다이브로 FSM 전이·경보·감압 디스패치를 돌리지 않는다).
            ("수면 종료 정책",      "ScubaSurfaceEndPolicy.decide"),
            ("상태엔진 tick",       "stateEngine.tick("),
            ("센서 상태 판정",      "DiveTickPlanner.sensorStatus"),
            ("코어엔진 tick",       "coreEngine.tick("),
            ("표시 스냅샷 빌드",    "DiveDisplayData("),
            ("프레젠테이션 갱신",   "presentation.update("),
            ("감압 게이트",         "DiveTickPlanner.decoGate"),
            ("감압 디스패치",       "engine.tick("),
        ]

        var previous = -1
        var previousName = "(시작)"
        for (name, anchor) in contract {
            guard let idx = firstIndex(of: anchor, in: body) else {
                XCTFail("앵커를 찾지 못했다: \(name) — '\(anchor)'. 코드가 옮겨졌다면 이 테스트를 함께 갱신할 것")
                continue
            }
            XCTAssertGreaterThan(
                idx, previous,
                "실행 순서 위반: '\(previousName)' 다음에 '\(name)'이 와야 하는데 앞섰다 (+\(idx) vs +\(previous)). "
                + "이 순서는 안전 계약이다 — 바꾸려면 왜 안전한지 먼저 논증할 것.")
            previous = idx
            previousName = name
        }
    }

    /// H1의 소스 수준 확인 — 갭 보상과 정상 감압 디스패치가 같은 무조건 경로에 있으면 안 된다.
    func testDecoDispatchIsGatedNotUnconditional() throws {
        let body = try tick1sBody(try tickSource())
        guard let gateIdx = firstIndex(of: "DiveTickPlanner.decoGate", in: body),
              let dispatchIdx = firstIndex(of: "engine.tick(", in: body) else {
            return XCTFail("감압 게이트/디스패치 앵커를 찾지 못했다")
        }
        XCTAssertLessThan(gateIdx, dispatchIdx,
                          "감압 디스패치가 게이트보다 앞선다 — H1/H2 인터록이 무력화된다")

        // 게이트와 디스패치 사이에 조건 분기가 실제로 존재하는지(무조건 실행이 아닌지) 확인.
        let between = body[gateIdx...dispatchIdx].joined(separator: "\n")
        XCTAssertTrue(between.contains("decoGate.accumulatesLoadDepth")
                        || between.contains("decoGate.dispatches"),
                      "게이트 결과가 분기에 쓰이지 않는다 — 디스패치가 무조건 실행되고 있을 수 있다")
    }

    /// 표시 스냅샷은 프레젠테이션 갱신보다 먼저 만들어져야 한다(한 프레임 지연 방지).
    func testSnapshotIsBuiltBeforePresentationUpdate() throws {
        let body = try tick1sBody(try tickSource())
        guard let snap = firstIndex(of: "DiveDisplayData(", in: body),
              let pres = firstIndex(of: "presentation.update(", in: body) else {
            return XCTFail("스냅샷/프레젠테이션 앵커를 찾지 못했다")
        }
        XCTAssertLessThan(snap, pres, "스냅샷이 프레젠테이션 갱신보다 뒤면 표시가 한 틱 뒤처진다")
    }
}

// MARK: - 텍스트 순서 ≠ 런타임 순서 (v1.1.7 자기 감사로 추가)
//
// 위 순서 테스트의 한계: 앵커가 소스에서 나중에 적혔다는 것만 보고, 실제로 나중에 실행되는지는
// 보지 못한다. 누가 stateEngine.tick / coreEngine.tick을 Task {} 나 DispatchQueue.async {}로
// 감싸면 소스 순서는 그대로이고 테스트는 초록인데 런타임 순서는 깨진다.
// 985줄을 클래스로 옮기며 @MainActor 격리를 맞추는 작업이 정확히 그런 래핑을 유혹한다.
// 그래서 '동기 실행'이어야 하는 앵커가 비동기 클로저 안에 있지 않은지 직접 검사한다.
extension TickOrderContractTests {

    /// `anchor`가 tick1s 본문에서 비동기 클로저(Task/async) 안에 들어 있는가.
    private func isInsideAsyncClosure(_ anchor: String, in body: [String]) -> Bool? {
        guard let target = body.firstIndex(where: { $0.contains(anchor) }) else { return nil }
        // 본문 시작부터 target까지 훑으며, 아직 닫히지 않은 비동기 클로저가 있는지 센다.
        var asyncDepth = 0          // 열린 비동기 클로저의 중괄호 깊이 스택
        var openAsyncBraces: [Int] = []
        var depth = 0
        for i in 0..<target {
            let line = body[i]
            let opensAsync = line.contains("Task {") || line.contains("Task { @MainActor")
                || line.contains(".async {") || line.contains("asyncAfter")
            let before = depth
            depth += line.filter { $0 == "{" }.count
            depth -= line.filter { $0 == "}" }.count
            if opensAsync { openAsyncBraces.append(before) }
            // 닫힌 비동기 클로저 정리
            openAsyncBraces.removeAll { depth <= $0 }
        }
        asyncDepth = openAsyncBraces.count
        return asyncDepth > 0
    }

    func testSynchronousEnginesAreNotWrappedInAsyncClosures() throws {
        let body = try tick1sBody(try tickSource())
        // 이 셋은 틱 안에서 **동기로** 순서대로 실행되어야 한다.
        // (감압 액터 디스패치 engine.tick(만 의도적으로 Task 안이다 — 그건 검사 대상이 아니다.)
        for anchor in ["stateEngine.tick(", "coreEngine.tick(", "presentation.update("] {
            guard let wrapped = isInsideAsyncClosure(anchor, in: body) else {
                XCTFail("앵커를 찾지 못했다: \(anchor)")
                continue
            }
            XCTAssertFalse(wrapped,
                "'\(anchor)'가 비동기 클로저 안에 있다 — 소스 순서는 유지되지만 런타임 순서가 깨진다. "
                + "이 호출들은 같은 틱 안에서 동기로 순서대로 실행되어야 한다.")
        }
    }

    /// v2.2 (lane B): 산소 노출 왕복의 순서 — 적산 구간을 코어 엔진 **앞**에서 만들고, 결과를 코어 엔진 **뒤**·표시 스냅샷 **앞**에서
    ///   되돌려받는다. 갭 보정(과 그 diveSeconds 가산)보다 뒤여야 놓친 초가 이번 틱 적산에 들어간다. 되돌려받기는 동기여야 한다 —
    ///   비동기 클로저로 밀리면 다음 틱이 옛 상태로 다시 적산해 노출이 사라지거나(덮어쓰기) 두 번 쌓인다.
    func testOxygenExposureRoundTripIsOrderedAroundTheCoreEngine() throws {
        let body = try tick1sBody(try tickSource())
        func index(_ needle: String) -> Int? { body.firstIndex(where: { $0.contains(needle) }) }
        guard let gap = index("DiveTickPlanner.gapCompensationSeconds"),
              let seconds = index("let o2ExposureSeconds = OxygenExposureTick.seconds("),
              let floor = index("let o2ExposureFloorDepth = OxygenExposureTick.floorDepth("),
              let core = index("coreEngine.tick("),
              let writeBack = index("vm.oxygenExposure = coreOutput.oxygenExposure"),
              let watermark = index("vm.lastO2ExposureDiveSeconds = diveSeconds"),
              let snapshot = index("DiveDisplayData(") else {
            return XCTFail("산소 노출 왕복 앵커를 찾지 못했다 — 코드가 옮겨졌다면 이 테스트를 함께 갱신할 것")
        }
        XCTAssertLessThan(gap, seconds, "갭 보정보다 먼저 적산 구간을 만들면 놓친 초가 빠진다")
        XCTAssertLessThan(seconds, core)
        XCTAssertLessThan(floor, core)
        XCTAssertLessThan(core, writeBack, "코어 엔진 앞에서 되돌려받으면 한 틱 전 값이다")
        XCTAssertLessThan(writeBack, snapshot, "표시 스냅샷 뒤에서 되돌려받으면 한 틱 뒤처진다")
        XCTAssertLessThan(abs(watermark - writeBack), 3, "워터마크는 값과 같은 자리에서 함께 옮긴다")
        XCTAssertEqual(isInsideAsyncClosure("vm.oxygenExposure = coreOutput.oxygenExposure", in: body), false,
                       "산소 노출 되돌려받기가 비동기 클로저 안에 있다")
    }

    /// 감압 디스패치는 반대로 **비동기여야 한다**(메인 스레드 블로킹 방지).
    func testDecoDispatchStaysOffTheMainThread() throws {
        let body = try tick1sBody(try tickSource())
        guard let wrapped = isInsideAsyncClosure("engine.tick(", in: body) else {
            return XCTFail("감압 디스패치 앵커를 찾지 못했다")
        }
        XCTAssertTrue(wrapped,
            "감압 계산이 동기로 바뀌었다 — 16조직 × 200스텝 시뮬이 1Hz 메인 스레드를 막는다")
    }
}
