//
//  TickArgumentContractTests.swift
//  watch Watch AppTests
//
//  v1.1.7 (2026-09) 1Hz 틱이 엔진에 넘기는 **인자**의 계약 — 소스 수준 특성화.
//
//  왜 필요한가: 순서 테스트(TickOrderContractTests)는 호출 순서만 본다. 인자는 보지 않는다.
//  그래서 아래 같은 편집이 전부 **컴파일되고, 순서가 유지되고, 233개 테스트를 통과**한다:
//    · CoreEngineInput(displayedNDL: displayedNDL) → (displayedNDL: ndl)
//        → NDLStabilizer를 우회해 원시 NDL이 알람에 들어간다(깜빡임·래치)
//    · CoreEngineInput(bypassSnapDepth: vm.bypassSnapDepth) → (bypassSnapDepth: depth)
//        → surface snap이 천장 위반 알람을 무력화한다(v4.0.8 S1이 고친 결함 재발)
//    · engine.tick(depthMeters: loadDepth) 에서 let loadDepth = calcDepth
//        → 스킵된 초의 더 깊은 수심이 유실돼 조직 로딩 과소(비보수)
//    · engine.tick(pAtm: currentPAtm) 에서 let currentPAtm = 1.0
//        → 고도에서 천장이 얕아지고 NDL이 길어진다(비보수 = 부상 방향)
//    · presentation.update(ascentRate: ascentRate)  (* 60.0 누락)
//        → 상승속도가 60배 작게 표시된다
//  985줄을 복붙하며 옮길 때 가장 나기 쉬운 오류 부류다. 여기서 두 겹으로 고정한다:
//    (1) 호출부의 `label: 식`  (2) 그 식이 캡처 변수면 `let 변수 = 원천` 까지.
//

import XCTest

final class TickArgumentContractTests: XCTestCase {

    // MARK: - 소스 파싱 헬퍼

    private func diveMainViewSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// tick1s() 본문(줄 배열).
    private func tick1sBody(_ source: String) -> [String] {
        let lines = source.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("func tick1s()") }) else {
            XCTFail("tick1s()를 찾지 못했다"); return []
        }
        var depth = 0, started = false
        for i in start..<lines.count {
            depth += lines[i].filter { $0 == "{" }.count
            depth -= lines[i].filter { $0 == "}" }.count
            if lines[i].contains("{") { started = true }
            if started && depth == 0 { return Array(lines[start...i]) }
        }
        XCTFail("tick1s() 본문 끝을 찾지 못했다"); return []
    }

    /// `opener`로 시작하는 호출 블록에서 `label: 식` 쌍을 뽑는다(후행 주석 제거).
    /// `occurrence`: 같은 opener가 여러 번이면 몇 번째 것인지(0-base).
    /// v2.1.1 (2026-09-25): 두 가지를 더 읽는다. 둘 다 기존 호출부의 파싱 결과를 바꾸지 않는다.
    ///   · opener **같은 줄**의 첫 인자(`readyUnlock(seen: vm.readyWaterLockSeen,`). 기존 opener 줄은 모두 `(`로
    ///     끝나 뒤가 비어 있다 — 비어 있으면 아무것도 읽지 않는다.
    ///   · 마지막 인자의 **짝 없는** 닫는 괄호(`calcDepth: calcDepth)` → `calcDepth`). 짝이 맞는 괄호
    ///     (`max(0.5, tickGap)`, `Date()`)는 그대로 둔다.
    private func callArguments(after opener: String, occurrence: Int = 0, in body: [String]) -> [String: String] {
        let starts = body.indices.filter { body[$0].contains(opener) }
        guard starts.count > occurrence else {
            XCTFail("'\(opener)' \(occurrence + 1)번째 호출을 찾지 못했다 (발견 \(starts.count)개)")
            return [:]
        }
        let start = starts[occurrence]
        var args: [String: String] = [:]
        // `label: expr,` 또는 `label: expr`
        func parsePair(_ fragment: String) {
            let t = fragment.trimmingCharacters(in: .whitespaces)
            guard let colon = t.firstIndex(of: ":") else { return }
            let label = String(t[..<colon]).trimmingCharacters(in: .whitespaces)
            var expr = String(t[t.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if expr.hasSuffix(",") { expr.removeLast() }
            expr = expr.trimmingCharacters(in: .whitespaces)
            while expr.hasSuffix(")"),
                  expr.filter({ $0 == ")" }).count > expr.filter({ $0 == "(" }).count {
                expr.removeLast()
                expr = expr.trimmingCharacters(in: .whitespaces)
            }
            if !label.isEmpty, !label.contains(" "), !expr.isEmpty { args[label] = expr }
        }
        var depth = 0
        for i in start..<body.count {
            let raw = body[i]
            // 후행 주석 제거
            let code = raw.components(separatedBy: "//").first ?? raw
            if i > start {
                parsePair(code)
            } else if let r = code.range(of: opener) {
                let rest = String(code[r.upperBound...])
                if !rest.trimmingCharacters(in: .whitespaces).isEmpty { parsePair(rest) }
            }
            depth += code.filter { $0 == "(" }.count
            depth -= code.filter { $0 == ")" }.count
            if i > start && depth <= 0 { break }
        }
        return args
    }

    /// tick1s 안의 `let name = expr` 원천 식(후행 주석 제거). 여러 번 선언되면 모두 반환.
    private func captureSources(of name: String, in body: [String]) -> [String] {
        body.compactMap { line in
            let code = (line.components(separatedBy: "//").first ?? line).trimmingCharacters(in: .whitespaces)
            let prefix = "let \(name) = "
            guard code.hasPrefix(prefix) else { return nil }
            return String(code.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
    }

    private func assertArg(_ args: [String: String], _ label: String, equals expected: String,
                           because reason: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(args[label], expected,
                       "인자 '\(label)'이 '\(expected)'가 아니라 '\(args[label] ?? "(없음)")'이다 — \(reason)",
                       file: file, line: line)
    }

    // MARK: - CoreEngineInput (AlarmEngine·NDL·천장 알람의 입력)

    func testCoreEngineInputArguments() throws {
        let body = tick1sBody(try diveMainViewSource())
        let a = callArguments(after: "let coreInput = CoreEngineInput(", in: body)
        XCTAssertGreaterThan(a.count, 15, "CoreEngineInput 인자를 제대로 파싱하지 못했다: \(a)")

        assertArg(a, "displayedNDL", equals: "displayedNDL",
                  because: "NDL 알람은 NDLStabilizer 출력을 먹어야 한다(CLAUDE.md 계약). 원시 ndl이면 깜빡임·래치.")
        assertArg(a, "bypassSnapDepth", equals: "vm.bypassSnapDepth",
                  because: "천장 위반 알람은 surface snap 비적용 수심으로 비교해야 한다(v4.0.8 S1). depth면 snap이 알람을 무력화.")
        assertArg(a, "calcDepth", equals: "calcDepth",
                  because: "감압/최대수심은 히스테리시스 없는 Kalman 출력을 써야 한다.")
        assertArg(a, "elapsedSeconds", equals: "max(0.5, tickGap)",
                  because: "상승속도 정규화의 하한 0.5s — 코얼레싱 시 0 나누기/폭주 방지.")
        assertArg(a, "sensorStatus", equals: "sensorStat",
                  because: "센서 상태는 DiveTickPlanner.sensorStatus 결과(S1~S4)여야 한다.")
        assertArg(a, "ppO2DiveLimit", equals: "settingsManager.settings.ppO2Dive",
                  because: "작업 한계(경고)는 사용자 설정 ppO2Dive.")
        assertArg(a, "ppO2DecoLimit", equals: "settingsManager.settings.ppO2Deco",
                  because: "절대 한계(치명)는 사용자 설정 ppO2Deco.")
        assertArg(a, "ndlEarlyWarningMinutes", equals: "settingsManager.settings.decoTimeRemaining",
                  because: "'무감압 시간 경고' 설정(저장 키는 legacy 이름)이 NDL 조기 경고 임계로 배선되어야 한다.")
        assertArg(a, "isDiving", equals: "isDiving", because: "알람 게이트의 기준 상태.")
        assertArg(a, "decoRequired", equals: "decoRequired", because: "감압 알람 트리거.")
        assertArg(a, "ceiling", equals: "ceiling", because: "천장 위반 비교 대상 — Baker 곡선 천장.")
        assertArg(a, "gfLow", equals: "gfLow", because: "GF 설정 그대로.")
        assertArg(a, "gfHigh", equals: "gfHigh", because: "GF 설정 그대로.")
        // 상승속도의 원천: 계단 수심이면 측정 쌍의 속도, 아니면 nil(1 Hz 틱 차분). nil 리터럴이면 HK 계단이 틱 차분으로 읽혀
        // 정상 상승에서 상승 치명이 계단마다 선다(빌드 139 다이브에서 15번). 다른 값이면 낡은 수심에 마지막 속도가 남는다.
        assertArg(a, "sparseDepthRateMps", equals: "sensorManager.sparseDepthRateMps",
                  because: "계단 수심의 상승속도는 측정 쌍의 속도(낡으면 0)여야 한다.")
        // SENSOR DELAY 에피소드의 '배달 주기를 넘긴 끊김' 판정. 통합 시계 나이면 늦게 오는 일상 주기가 주기마다 진동한다.
        assertArg(a, "depthDeliveryAge", equals: "sensorManager.timeSinceLastDepthDelivery",
                  because: "끊김 판정은 마지막 수락 측정이 도착한 뒤의 시간이어야 한다.")
    }

    // MARK: - v2.2 (lane B): 산소 노출(CNS%·OTU) 입력

    /// 산소 노출은 GF 앵커처럼 **호출부가 소유하고 매 틱 되돌려받는** 값이다. 아래 변이는 전부 컴파일되고 순수 테스트를 통과한다:
    ///   · `oxygenExposure: nil` → 적산도 CNS 알람도 조용히 꺼진다.
    ///   · `oxygenExposureSeconds: 1` → AOD 갭 동안의 노출이 빠진다(갭 보정 틱은 놓친 초 전체여야 한다 — 비보수).
    ///   · `let o2ExposureSeconds = …diveSeconds: 0…` / 워터마크를 `vm.lastGasDiveSeconds`로 → 적산 구간이 다른 값의 델타가 된다.
    ///   · `gapLoadDepth: calcDepth` → 갭 동안 더 깊었을 수 있는 구간을 재개 수심의 ppO₂로 과소 적산한다.
    func testOxygenExposureArguments() throws {
        let body = tick1sBody(try diveMainViewSource())
        let a = callArguments(after: "let coreInput = CoreEngineInput(", in: body)
        assertArg(a, "oxygenExposure", equals: "vm.oxygenExposure",
                  because: "산소 노출은 vm이 소유하고 매 틱 코어 엔진에 넘겨야 한다 — nil이면 적산·알람이 꺼진다.")
        assertArg(a, "oxygenExposureSeconds", equals: "o2ExposureSeconds",
                  because: "적산 초는 가스 적분과 같은 diveSeconds 델타(OxygenExposureTick.seconds)여야 한다.")
        assertArg(a, "oxygenExposureFloorDepth", equals: "o2ExposureFloorDepth",
                  because: "갭 보정 틱의 ppO₂ 하한은 조직·가스와 같은 보수 수심이어야 한다.")

        // 캡처 변수 → 원천. 두 원천 모두 두 줄에 걸쳐 있다 — 다음 줄까지 이어서 본다.
        func source(of name: String) -> String {
            guard let i = body.firstIndex(where: {
                ($0.components(separatedBy: "//").first ?? $0).trimmingCharacters(in: .whitespaces).hasPrefix("let \(name) = ")
            }) else { return "" }
            let lines = body[i...min(i + 1, body.count - 1)].map {
                ($0.components(separatedBy: "//").first ?? $0).trimmingCharacters(in: .whitespaces)
            }
            return lines.joined(separator: " ")
        }
        XCTAssertEqual(source(of: "o2ExposureSeconds"),
                       "let o2ExposureSeconds = OxygenExposureTick.seconds(isDiving: isDiving, diveSeconds: diveSeconds, lastIntegratedDiveSeconds: vm.lastO2ExposureDiveSeconds)",
                       "적산 초의 원천이 '다이브 중 diveSeconds − 산소 워터마크'가 아니다")
        XCTAssertEqual(source(of: "o2ExposureFloorDepth"),
                       "let o2ExposureFloorDepth = OxygenExposureTick.floorDepth(didCompensateGap: didCompensateGap, gapLoadDepth: pendingLoadDepthMax)",
                       "ppO₂ 하한의 원천이 갭 보정 틱의 보수 수심(pendingLoadDepthMax)이 아니다")
        XCTAssertEqual(captureSources(of: "o2ExposureSeconds", in: body).count, 1, "적산 초가 두 번 선언됐다")
        XCTAssertEqual(captureSources(of: "o2ExposureFloorDepth", in: body).count, 1)
    }

    // MARK: - 스쿠버 감압 디스패치 (tick1s 안의 engine.tick — gfAnchorDepthM가 있는 쪽)

    func testScubaDecoDispatchArguments() throws {
        let body = tick1sBody(try diveMainViewSource())
        // tick1s 안에서 'engine.tick(' 첫 등장 = 스쿠버 정상 디스패치(프리다이브는 별도 함수)
        let a = callArguments(after: "let result = await engine.tick(", in: body)
        XCTAssertGreaterThan(a.count, 7, "engine.tick 인자를 제대로 파싱하지 못했다: \(a)")

        // (1) 라벨 → 캡처 변수
        assertArg(a, "depthMeters", equals: "loadDepth",
                  because: "로딩 수심은 미적용 구간 최대(pendingLoadDepthMax)여야 한다.")
        assertArg(a, "dtSeconds", equals: "dtTissue",
                  because: "dt는 워터마크 기반 실경과여야 한다(고정 1이면 폐기된 초가 유실).")
        assertArg(a, "tissuesPN2", equals: "currentTissues", because: "디스패치 시점 조직 스냅샷.")
        assertArg(a, "fN2", equals: "currentFN2",
                  because: "스쿠버는 탱크 가스(수면이면 공기) — 프리다이브처럼 0.79 고정이면 나이트록스 로딩이 틀린다.")
        assertArg(a, "pAtm", equals: "currentPAtm", because: "고도 보정 수면 기압.")
        assertArg(a, "gfAnchorDepthM", equals: "currentGfAnchor",
                  because: "래치된 GF-Low 앵커를 되돌려줘야 한다 — 빠지면 매 틱 재계산돼 자기참조 결함 재발.")

        // (2) 캡처 변수 → 원천 식 — 이 겹이 없으면 `let currentPAtm = 1.0`이 통과한다.
        XCTAssertEqual(captureSources(of: "loadDepth", in: body).first, "pendingLoadDepthMax",
                       "loadDepth의 원천이 pendingLoadDepthMax가 아니다 — 상승 중 깊은 수심 유실(비보수)")
        XCTAssertEqual(captureSources(of: "currentPAtm", in: body).first, "diveSurfacePressureBar",
                       "currentPAtm의 원천이 diveSurfacePressureBar가 아니다 — 고도에서 NDL 과대(부상 방향)")
        XCTAssertEqual(captureSources(of: "currentGfAnchor", in: body).first, "vm.gfAnchorDepthM",
                       "currentGfAnchor의 원천이 vm.gfAnchorDepthM가 아니다 — 앵커 왕복이 끊긴다")
        XCTAssertEqual(captureSources(of: "currentTissues", in: body).first, "tissuesPN2",
                       "currentTissues의 원천이 tissuesPN2가 아니다")
        XCTAssertEqual(captureSources(of: "dtTissue", in: body).first,
                       "min(max(Int(now.timeIntervalSince(lastTissueAdvanceTime)), 1), 86400)",
                       "dtTissue의 원천이 워터마크(lastTissueAdvanceTime) 기반 [1, 24h] 클램프가 아니다")
        let fN2Src = captureSources(of: "currentFN2", in: body).first ?? ""
        XCTAssertTrue(fN2Src.contains("atSurfaceForGas") && fN2Src.contains("tankO2Percent") && fN2Src.contains("0.79"),
                      "currentFN2가 '수면이면 공기(0.79), 아니면 탱크 가스' 게이트가 아니다: \(fN2Src)")
    }

    // MARK: - 갭 보상 디스패치

    func testGapCompensationDispatchArguments() throws {
        let body = tick1sBody(try diveMainViewSource())
        let a = callArguments(after: "let result = await engine.compensateGap(", in: body)
        XCTAssertGreaterThan(a.count, 7, "compensateGap 인자를 제대로 파싱하지 못했다: \(a)")

        assertArg(a, "gfAnchorDepthM", equals: "gapGfAnchor",
                  because: "갭 경로도 앵커를 유지해야 한다 — 빠지면 갭 후 첫 틱에서 앵커가 재계산된다.")
        assertArg(a, "pAtm", equals: "gapPAtm", because: "갭 경로도 고도 보정 기압을 써야 한다.")
        assertArg(a, "tissuesPN2", equals: "gapTissues", because: "갭 시작 시점 조직.")
        assertArg(a, "missedSeconds", equals: "gapTissueSeconds", because: "놓친 초 전체를 보상해야 한다.")
        // v2.0 (2026-09, 전체 감사): 갭 경로의 fN2가 이 테스트에 없었고, 정확히 그 구멍으로 결함이 살아남았다 —
        //   정상 틱은 v1.1.7에 수면 게이트가 들어갔는데(아래 testDecoDispatchArguments가 고정) 갭 경로는
        //   탱크 나이트록스를 그대로 썼다. isDiving은 수면 surfacing 구간(최대 300초) 내내 참이라,
        //   그 구간의 갭이 EAN 흡기 분압으로 적분돼 실제보다 빠르게 탈기됐다(비보수).
        assertArg(a, "fN2", equals: "fN2", because: "갭 경로도 흡기 fN2를 명시적으로 넘겨야 한다.")

        XCTAssertEqual(captureSources(of: "gapGfAnchor", in: body).first, "vm.gfAnchorDepthM",
                       "gapGfAnchor의 원천이 vm.gfAnchorDepthM가 아니다")
        XCTAssertEqual(captureSources(of: "gapPAtm", in: body).first, "diveSurfacePressureBar",
                       "gapPAtm의 원천이 diveSurfacePressureBar가 아니다")

        // 갭 fN2의 '원천'까지 따라가 수면 게이트를 확인한다. 정상 틱의 currentFN2와 같은 규칙이어야 한다.
        let gapFN2Src = captureSources(of: "fN2", in: body).first ?? ""
        XCTAssertTrue(gapFN2Src.contains("gapAtSurfaceForGas")
                      && gapFN2Src.contains("tankO2") && gapFN2Src.contains("0.79"),
                      "갭 경로의 fN2가 '수면이면 공기(0.79), 아니면 탱크 가스' 게이트가 아니다: \(gapFN2Src)")
        // 판정 기준은 갭 구간의 **보수적 최대** 수심이어야 한다 — 재개 시점 수심(calcDepth)만 보면
        // 갭 중 수중이었던 구간이 공기로 계산돼 로딩이 줄어든다(비보수).
        let gapSurfSrc = captureSources(of: "gapAtSurfaceForGas", in: body).first ?? ""
        XCTAssertTrue(gapSurfSrc.contains("gapCalcDepth")
                      && gapSurfSrc.contains("DiveThresholds.surfaceConfirmDepth"),
                      "갭 수면 판정이 gapCalcDepth 기준이 아니다: \(gapSurfSrc)")
    }

    // MARK: - 프레젠테이션 갱신 (화면에 보이는 값)

    func testPresentationUpdateArguments() throws {
        let body = tick1sBody(try diveMainViewSource())
        let a = callArguments(after: "vm.presentation.update(", in: body)
        XCTAssertGreaterThan(a.count, 15, "presentation.update 인자를 제대로 파싱하지 못했다: \(a)")

        assertArg(a, "ndl", equals: "displayedNDL",
                  because: "화면 NDL은 안정화된 값이어야 한다 — 원시 ndl이면 매 초 튄다.")
        assertArg(a, "ascentRate", equals: "ascentRate * 60.0",
                  because: "m/s → m/min 변환. '* 60.0'이 빠지면 상승속도가 60배 작게 표시된다.")
        assertArg(a, "ceiling", equals: "ceiling", because: "표시 천장 = 알람 천장(같은 값이어야 계획/집행 일치).")
        assertArg(a, "decoRequired", equals: "decoRequired", because: "감압 배너 트리거.")
        assertArg(a, "phase", equals: "vm.stateEngine.phase", because: "FSM 단일 소스.")
        assertArg(a, "isWaterlockActive", equals: "sessionController.isWaterLockActive",
                  because: "OS 워터락 상태의 단일 권위(sessionController)여야 한다.")
    }

    // MARK: - 수면 자동 종료 · Ready 해제 (529faf3e가 판정을 좌우하게 만든 입력)

    /// v2.1.1 (2026-09-25, 테스트 보강): 529faf3e(오너 실기기 보고 — Ready·갑판 다이브가 워터락 해제로 끝나지 않던 문제)는
    ///   세 입력을 **종료 판정의 열쇠**로 만들었다. 순수 판정은 ScubaSurfaceEndPolicyTests·Audit21UnderwaterAutoMountTests가
    ///   표로 고정하지만, tick1s가 거기에 무엇을 넘기는지는 아무도 보지 않았다. 아래 변이는 전부 컴파일되고 표 테스트를 통과한다:
    ///    · `hasSubmergedThisDive: true`/`isDiving` → 갑판 시작 다이브가 '입수한 다이브'로 읽혀 해제로 끝나지 않는다(버그 재발),
    ///      `false`면 거꾸로 입수한 다이브의 해제가 입수 전 경로로 판정된다.
    ///    · `calcDepth: depth` → surface snap·히스테리시스가 걸린 **표시** 수심이 1.2 m 가드에 들어간다. 스냅이 얕게
    ///      읽는 구간에서 물속 해제가 수면 해제로 받아들여져 다이브가 끝난다(부상 방향). `calcDepth: 0` 같은 리터럴도 같다.
    ///    · `preEntryDryEvidence: surfaceExitEvidence`/`true` → '입수 전 물 밖'의 근거가 DidBegin 래치가 아닌 값이 된다.
    ///      증거 원천을 `let surfacePreEntryDryEvidence = true`로 바꾸는 변이는 라벨만 보면 통과하므로 원천까지 따라간다.
    ///    · Ready의 `osLocked: sessionController.isWaterLockActive` → 사용자 동작 없이 내려가는 앱 플래그가 Ready를 끝낸다
    ///      (529faf3e가 고친 원인 그 자체). `seen: true` → 이번 Ready에서 잠김을 본 적 없는(시뮬레이터·미잠금) 해제가 종료한다.
    ///    · Ready의 `calcDepth: depth`/리터럴 → 1.2 m보다 깊은 곳의 해제가 Ready를 끝낸다(곧 자동 시작될 다이브가 사라진다).
    func testSurfaceEndAndReadyUnlockArguments() throws {
        let body = tick1sBody(try diveMainViewSource())

        // (1) ScubaSurfaceEndPolicy.decide — 라벨 → 식
        let p = callArguments(after: "ScubaSurfaceEndPolicy.decide(.init(", in: body)
        XCTAssertGreaterThan(p.count, 12, "ScubaSurfaceEndPolicy.decide 인자를 제대로 파싱하지 못했다: \(p)")
        assertArg(p, "hasSubmergedThisDive", equals: "hasSubmergedThisDive",
                  because: "입수 이력이 (A)/(B)와 갑판 다이브 경로를 가른다 — 리터럴·isDiving이면 갑판 다이브가 끝나지 않거나 입수 다이브가 입수 전 경로로 끝난다.")
        assertArg(p, "calcDepth", equals: "calcDepth",
                  because: "1.2 m 재하강 가드는 스냅 없는 Kalman 출력이어야 한다 — 표시 depth·리터럴이면 물속 해제가 다이브를 끝낸다.")
        assertArg(p, "preEntryDryEvidence", equals: "surfacePreEntryDryEvidence",
                  because: "입수 전 물 밖 증거는 틱 지역값(센서 매니저의 CM 증거)이어야 한다.")
        assertArg(p, "osIsLocked", equals: "osWaterLockActive",
                  because: "잠김 레벨은 OS 값이어야 한다 — 앱 플래그는 사용자 동작 없이 내려간다.")

        // (2) 캡처 변수 → 원천 식. 한 번만 선언되어야 하고, 그 원천은 입수 전 증거(출수 증거가 아니다).
        XCTAssertEqual(captureSources(of: "surfacePreEntryDryEvidence", in: body), ["sensorManager.scubaPreEntryDryEvidence"],
                       "surfacePreEntryDryEvidence의 원천이 sensorManager.scubaPreEntryDryEvidence 하나가 아니다 — 리터럴·출수 증거면 갑판 다이브 종료 근거가 CM 능동 보고가 아니게 된다")

        // (3) Ready 해제 — 첫 인자는 opener와 같은 줄에 있다.
        let r = callArguments(after: "UnderwaterAutoMount.readyUnlock(", in: body)
        XCTAssertEqual(r.count, 4, "UnderwaterAutoMount.readyUnlock 인자를 제대로 파싱하지 못했다: \(r)")
        assertArg(r, "seen", equals: "vm.readyWaterLockSeen",
                  because: "이번 Ready에서 잠김을 실제 관측했는지의 래치 — 리터럴 true면 잠긴 적 없는 Ready가 끝난다.")
        assertArg(r, "osLocked", equals: "osWaterLockActive",
                  because: "Ready 해제도 OS 레벨만 본다 — 앱 플래그(sessionController.isWaterLockActive)가 529faf3e 결함의 원인이었다.")
        assertArg(r, "calcDepth", equals: "calcDepth",
                  because: "Ready 종료의 1.2 m 가드는 Kalman 출력이어야 한다 — 표시 depth·리터럴이면 깊은 곳의 해제가 Ready를 끝낸다.")
        assertArg(r, "keepArmedInWater", equals: "readyHeldInWater",
                  because: "물속 마운트가 켠 Ready의 물속 해제는 Ready를 유지해야 한다 — 리터럴 false면 물속 해제가 계기를 런처로 닫는다(v2.1.1 리뷰).")

        // (4) 두 호출의 `calcDepth`·`hasSubmergedThisDive`·`osWaterLockActive`는 뷰의 passthrough(vm.calcDepth /
        //     vm.hasSubmergedThisDive / vm.osWaterLockActive)여야 한다. tick1s 안의 지역 재선언(`let calcDepth = depth`)은
        //     라벨 단언을 그대로 통과시키므로 따로 막는다.
        for name in ["calcDepth", "hasSubmergedThisDive", "osWaterLockActive"] {
            let shadows = body.filter { line in
                let code = (line.components(separatedBy: "//").first ?? line).trimmingCharacters(in: .whitespaces)
                return code.hasPrefix("let \(name) ") || code.hasPrefix("var \(name) ")
                    || code.hasPrefix("let \(name):") || code.hasPrefix("var \(name):")
            }
            XCTAssertTrue(shadows.isEmpty, "tick1s가 '\(name)'를 지역으로 재선언했다 — 판정 입력이 뷰 원천에서 끊긴다: \(shadows)")
        }
        // osWaterLockActive는 틱 서두에서 OS로 샘플된다 — 그 쓰기 하나뿐이고, Ready 판정보다 앞이어야 이번 틱의 해제를 본다.
        // v2.1.1 (2026-09-25, 리뷰 보강): 줄 머리만 보면 `vm.osWaterLockActive = …`·`self.…`·한 줄 `if … { osWaterLockActive = false }`
        //   같은 두 번째 쓰기를 놓친다 — 줄 어디든 `osWaterLockActive = `(비교 `==`는 걸리지 않는다)를 센다.
        let osWrites = body.indices.filter { i in
            let code = body[i].components(separatedBy: "//").first ?? body[i]
            return code.contains("osWaterLockActive = ")
        }
        XCTAssertEqual(osWrites.map { body[$0].trimmingCharacters(in: .whitespaces) },
                       ["osWaterLockActive = WKInterfaceDevice.current().isWaterLockEnabled"],
                       "tick1s의 osWaterLockActive 쓰기가 OS 샘플 하나가 아니다")
        if let write = osWrites.first,
           let ready = body.firstIndex(where: { $0.contains("UnderwaterAutoMount.readyUnlock(") }) {
            XCTAssertLessThan(write, ready, "Ready 해제 판정이 이번 틱의 OS 샘플보다 먼저 돈다 — 한 틱 전 레벨을 읽는다")
        }
    }
}
