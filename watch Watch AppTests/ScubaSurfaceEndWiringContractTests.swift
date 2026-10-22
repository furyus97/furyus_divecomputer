//
//  ScubaSurfaceEndWiringContractTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (오너 결정 2026-09-13 자동 종료): 수면 자동 종료의 **배선** 계약 — 소스 수준 + 센서 매니저 행동.
//
//  순수 판정(ScubaSurfaceEndPolicy)은 ScubaSurfaceEndPolicyTests가 표로 고정한다. 그런데 이 기능의 안전은
//  판정만큼 입력이 어디서 오는가에 달려 있다:
//   · 해제 엣지가 앱 플래그에서 오면(사용자 동작 없이 내려가는 쓰기 경로가 여럿) 유령 종료가 생긴다.
//   · 틱에서 정책 위치가 프리다이브 분기 안이나 상태엔진 뒤로 가면, 또는 종료 뒤 return이 빠지면 끝난 다이브로 틱이 계속 돈다.
//   · 출수 onset이 물 접촉 신호에 닫히지 않으면 keep-alive 확장이 수중 SENSOR LOST를 침묵시킨다(상해 방향).
//   · 추적이 프리다이브·복구 경로에서 켜지면 FreediveStateEngine이 읽는 isUnavailable이 바뀐다.
//  tick1s()와 옵저버는 SwiftUI View의 private 코드라 직접 호출할 수 없어 소스를 읽는다(TickOrderContractTests와 같은 이유).
//  시뮬레이터에는 시스템 워터락도 CM도 없어 화면으로는 재현할 수 없다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class ScubaSurfaceEndWiringContractTests: XCTestCase {

    // MARK: - 소스 헬퍼

    private func watchDir(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("watch Watch App")
    }

    private func source(_ name: String) -> String {
        let url = watchDir().appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("소스를 열 수 없다: \(url.path)")
            return ""
        }
        return text
    }

    /// 주석 줄을 빼고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 주석 줄을 뺀 줄 목록.
    private func codeLines(_ s: String) -> [String] {
        s.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    }

    /// `start` 이후 `end` 직전까지.
    private func slice(_ s: String, from start: String, to end: String) -> String {
        guard let a = s.range(of: start),
              let b = s.range(of: end, range: a.upperBound..<s.endIndex) else {
            XCTFail("구간을 찾지 못했다: '\(start)' … '\(end)' — 코드가 옮겨졌다면 이 계약을 함께 옮겨라")
            return ""
        }
        return String(s[a.lowerBound..<b.lowerBound])
    }

    /// 함수 본문(4칸 들여쓴 닫는 중괄호까지).
    private func functionBody(_ s: String, _ signature: String) -> String {
        slice(s, from: signature, to: "\n    }\n")
    }

    /// tick1s() 본문 줄(중괄호 균형).
    private func tick1sLines(_ src: String) -> [String] {
        let lines = src.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("private func tick1s() {") }) else {
            XCTFail("tick1s()를 찾지 못했다")
            return []
        }
        var depth = 0
        for i in start..<lines.count {
            depth += lines[i].filter { $0 == "{" }.count
            depth -= lines[i].filter { $0 == "}" }.count
            if i > start && depth == 0 { return Array(lines[start...i]) }
        }
        XCTFail("tick1s() 본문 끝을 찾지 못했다")
        return []
    }

    private func firstIndex(_ needle: String, in lines: [String], after: Int = -1) -> Int? {
        guard after + 1 < lines.count else { return nil }
        return lines[(after + 1)...].firstIndex(where: {
            $0.contains(needle) && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        })
    }

    // MARK: - 해제 엣지는 OS 레벨에서만

    func testPolicyEdgeComesFromOsLevelNotAppFlag() {
        let main = source("DiveMainView.swift")
        let args = compact(slice(main, from: "ScubaSurfaceEndPolicy.decide(", to: "decoRequired: decoRequired))"))
        XCTAssertTrue(args.contains("osIsLocked: osWaterLockActive"),
                      "정책의 잠김 입력이 OS 레벨(osWaterLockActive)이 아니다")
        XCTAssertTrue(args.contains("unlockEdgePending: vm.scubaUnlockEdgePending"),
                      "정책의 해제 엣지가 OS 샘플 래치(vm.scubaUnlockEdgePending)가 아니다")
        // 설계 노트: 물 밖 증거는 틱마다 한 번 읽어 정책·확인창 게이트·수면 감압 경보가 같은 값을 보게 한다.
        XCTAssertTrue(args.contains("outOfWaterEvidence: surfaceExitEvidence"),
                      "정책의 물 밖 증거가 틱 지역값이 아니다 — 게이트·경보와 다른 값을 볼 수 있다")
        XCTAssertTrue(compact(main).contains("let surfaceExitEvidence = sensorManager.scubaSurfaceExitEvidence"),
                      "틱 지역 물 밖 증거가 센서 매니저의 CM 증거에서 오지 않는다")
        XCTAssertFalse(args.contains("sessionController.isWaterLockActive"),
                       "정책 입력에 앱 워터락 플래그가 들어갔다 — 사용자 동작 없이 내려가는 쓰기 경로가 유령 종료를 만든다")
        XCTAssertTrue(args.contains("atLiveSurface: vm.stateEngine.phase == .surfacing && calcDepth < DiveThresholds.surfaceConfirmDepth && !sensorManager.isStale && !sensorManager.isUnavailable"),
                      "atLiveSurface가 'surfacing + 0.6 m 미만 + 수심 라이브'가 아니다 — 죽은 수심의 0이 수면으로 읽힌다")

        let tick = compact(tick1sLines(main).joined(separator: "\n"))
        XCTAssertTrue(tick.contains("osWaterLockActive = WKInterfaceDevice.current().isWaterLockEnabled"))
        XCTAssertTrue(tick.contains("noteScubaOsWaterLock(osWaterLockActive)"), "틱이 OS 워터락 레벨을 샘플하지 않는다")

        // 모든 샘플 호출의 인자는 OS 값이어야 한다.
        let code = compact(main)
        var searchRange = code.startIndex..<code.endIndex
        var calls = 0
        while let r = code.range(of: "noteScubaOsWaterLock(", range: searchRange) {
            let rest = code[r.upperBound...]
            let isDecl = code[..<r.lowerBound].hasSuffix("func ")
            if !isDecl {
                calls += 1
                XCTAssertTrue(rest.hasPrefix("osWaterLockActive)") || rest.hasPrefix("WKInterfaceDevice.current().isWaterLockEnabled)"),
                              "noteScubaOsWaterLock에 OS 레벨이 아닌 값이 들어간다: \(rest.prefix(60))")
            }
            searchRange = r.upperBound..<code.endIndex
        }
        XCTAssertEqual(calls, 3, "샘플 지점은 틱·DidEnd·DidBegin 세 곳이어야 한다")

        let helper = compact(functionBody(main, "private func noteScubaOsWaterLock(_ isLocked: Bool) {"))
        XCTAssertTrue(helper.contains("ScubaSurfaceEndPolicy.sampleLock("), "샘플 헬퍼가 순수 래치를 쓰지 않는다")
        XCTAssertTrue(helper.contains("vm.scubaUnlockEdgePending = sampled.edgePending"))
        XCTAssertTrue(helper.contains("vm.scubaWasOsWaterLocked = sampled.wasLocked"))
    }

    // MARK: - 틱 안의 위치

    func testPolicyRunsAfterFreediveReturnBeforeStateEngineAndReturnsAfterEnd() {
        let lines = tick1sLines(source("DiveMainView.swift"))
        guard let freedive = firstIndex("if effectiveDiveMode == .freedive {", in: lines),
              let scuba = firstIndex("sessionController.sessionMode = .scuba", in: lines),
              let sampler = firstIndex("noteScubaOsWaterLock(osWaterLockActive)", in: lines),
              let decide = firstIndex("ScubaSurfaceEndPolicy.decide(", in: lines),
              let stateTick = firstIndex("stateEngine.tick(", in: lines) else {
            return XCTFail("틱 앵커를 찾지 못했다")
        }
        XCTAssertLessThan(freedive, scuba)
        XCTAssertLessThan(scuba, sampler, "OS 샘플이 프리다이브 early return 앞에 있다 — 프리다이브 세션에서 스쿠버 엣지를 만진다")
        XCTAssertLessThan(scuba, decide, "정책이 프리다이브 분기 안(또는 앞)에 있다")
        XCTAssertLessThan(sampler, decide, "정책이 OS 샘플보다 먼저 돈다 — 이번 틱의 해제를 한 틱 늦게 본다")
        XCTAssertLessThan(decide, stateTick, "정책이 상태엔진 틱 뒤에 있다")
        if let ready = firstIndex("if isReadyMode", in: lines, after: scuba) {
            XCTAssertLessThan(sampler, ready, "OS 샘플이 Ready 블록 안(또는 뒤)에 있다 — Ready 중 해제가 샘플되지 않는다")
        }
        if let hold = firstIndex("if sessionController.sensorLostHoldActive {", in: lines, after: scuba) {
            XCTAssertLessThan(sampler, hold, "OS 샘플이 hold 블록 뒤에 있다")
        }
        // 샘플 직후 다이빙이 아니면 엣지·무장을 버린다.
        let afterSampler = compact(lines[sampler...min(sampler + 6, lines.count - 1)].joined(separator: "\n"))
        XCTAssertTrue(afterSampler.contains("if !isDiving { vm.scubaUnlockEdgePending = false vm.scubaUnlockArmedAt = nil"),
                      "다이빙이 아닐 때 해제 엣지·무장을 버리지 않는다 — Ready·hold 중 해제가 다음 다이브로 넘어간다")

        // 종료 뒤 return.
        guard let end = firstIndex("endDive(reason: surfaceEndReason)", in: lines, after: decide) else {
            return XCTFail("정책 종료 호출을 찾지 못했다")
        }
        let next = lines[(end + 1)...min(end + 2, lines.count - 1)].map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertTrue(next.contains(where: { $0.hasPrefix("return") }),
                      "정책 종료 뒤 return이 없다 — 끝난 다이브로 틱(FSM 전이·경보·감압)이 계속 돈다")
        let block = compact(lines[decide...end].joined(separator: "\n"))
        XCTAssertTrue(block.contains("vm.scubaUnlockEdgePending = false"), "엣지를 소비하지 않는다 — 거부된 물속 해제가 다음 틱으로 넘어간다")
        XCTAssertTrue(block.contains("playHaptic(.notification)"), "자동 종료 순간의 알림 진동이 없다")
        XCTAssertTrue(block.contains("vm.diveEndPromptSource = nil"))
    }

    // MARK: - 옵저버

    func testDidEndObserverOpensNoPromptKeepsHoldFirstAndSamplesLock() {
        let main = source("DiveMainView.swift")
        let body = compact(slice(main, from: "forName: .WaterSubmersionDidEnd,", to: "WaterSubmersionManager.shared.republishCurrentState()"))
        XCTAssertFalse(body.contains("triggerDiveEndConfirmation"),
                       "DidEnd가 다시 종료 확인창을 연다 — 손목이 들락날락할 때마다 .notification과 60초 카운트다운이 반복된다")
        XCTAssertFalse(body.contains("promoteOnWaterExit"), "출수 승격이 돌아왔다")
        guard let hold = body.range(of: "} else if sessionController.sensorLostHoldActive { finalizeSensorLostHold()"),
              let scuba = body.range(of: "} else if isDiving && hasSubmergedThisDive {"),
              let sync = body.range(of: "sessionController.synchronizeWaterLockState()"),
              let sample = body.range(of: "if effectiveDiveMode == .scuba { noteScubaOsWaterLock(WKInterfaceDevice.current().isWaterLockEnabled) }") else {
            return XCTFail("DidEnd 옵저버 구조를 찾지 못했다(hold finalize / 스쿠버 분기 / 동기화 / 스쿠버 한정 OS 샘플)")
        }
        XCTAssertLessThan(hold.lowerBound, scuba.lowerBound, "hold finalize가 스쿠버 분기 뒤로 갔다 — hold 중 출수가 finalize되지 않는다")
        XCTAssertLessThan(sync.lowerBound, sample.lowerBound,
                          "OS 샘플이 워터락 동기화보다 앞이다 — 동기화로 앱 플래그가 내려간 뒤의 경쟁을 막지 못한다")
        XCTAssertTrue(body.contains("vm.waterContactEvidenceAt = Date()"), "DidEnd 관측 시각 스탬프가 사라졌다")

        let code = compact(main)
        XCTAssertFalse(code.contains(".waterExit)") || code.contains("source: .waterExit"),
                       "삭제된 .waterExit 출처가 뷰에 다시 나타났다")
    }

    func testDidBeginReLockSamplesFirstAndDefersOnlyWhileArmed() {
        let main = source("DiveMainView.swift")
        let body = compact(slice(main, from: "forName: .WaterSubmersionDidBegin,", to: "forName: .WaterSubmersionDidEnd,"))
        guard let sample = body.range(of: "noteScubaOsWaterLock("),
              let engage = body.range(of: "engageWaterLockOnly()") else {
            return XCTFail("DidBegin 옵저버에서 OS 샘플/재잠금을 찾지 못했다")
        }
        XCTAssertLessThan(sample.lowerBound, engage.lowerBound, "재잠금이 OS 샘플보다 먼저다 — 직전 해제 엣지를 틱이 못 본다")
        // v2.1 (2026-09-25, 리뷰 반영): 보류는 '입수 이력이 있는 다이브의 무장 창 동안'으로 더 좁혀졌다 — 갑판 수동 시작
        //   다이브의 무장 창 안에서 온 DidBegin은 물 튐이 아니라 입수 그 자체라 곧바로 다시 잠근다.
        XCTAssertTrue(body.contains("if vm.scubaUnlockArmedAt != nil && hasSubmergedThisDive { vm.scubaReLockSuppressedDuringUnlockWindow = true"),
                      "재잠금 보류가 '입수 이력 있는 다이브의 해제 무장 창 동안'으로 좁혀져 있지 않다")
        XCTAssertTrue(body.contains("} else { sessionController.engageWaterLockOnly()"),
                      "무장 창이 아닐 때 재잠금을 하지 않는다 — 물속에서 터치가 살아 있다")

        let tick = compact(tick1sLines(main).joined(separator: "\n"))
        XCTAssertTrue(tick.contains("let unlockWindowClosedWithoutEnd = surfaceEndArmedBefore != nil && surfaceEnd.unlockArmedAt == nil && surfaceEnd.endReason == nil"),
                      "무장 창이 종료 없이 닫혔는지 판정하지 않는다")
        XCTAssertTrue(tick.contains("if unlockWindowClosedWithoutEnd { if vm.scubaReLockSuppressedDuringUnlockWindow, vm.waterContactEvidence == .submerged, !sessionController.isWaterLockActive { sessionController.engageWaterLockOnly()"),
                      "보류한 재잠금을 틱이 복원하지 않는다 — 창이 닫힌 뒤 물속 터치 차단이 사라진다")
    }

    // MARK: - 센서 매니저: 추적 게이트 · onset

    func testKeepAliveWideningIsScubaGated() {
        let sensor = source("DiveSensorManager.swift")
        let sensorCode = compact(sensor)
        XCTAssertTrue(sensorCode.contains("} else if update.state == .notSubmerged, !depthSampleReceivedThisDive || rawDepth < DiveThresholds.surfaceConfirmDepth || scubaSurfaceExitEvidence {"),
                      "keep-alive 확장 조건이 바뀌었다")
        // v2.1.1 (2026-09-25, 테스트 보강): 구간을 scubaSurfaceExitEvidence **본문 하나**(4칸 들여쓴 닫는 중괄호까지)로
        //   좁혔다. 종전 끝 앵커 `var scubaOutOfWaterCreditSeconds`는 529faf3e가 그 사이에 넣은 scubaPreEntryDryEvidence
        //   (isPreEntryDry)까지 삼켰고, 그 속성도 trackingEnabled·secondsSinceNotSubmergedReport·exitOnsetOpen을 **같은
        //   문자열로** 넘긴다 — 아래 네 단언 중 세 개가 새 속성만으로도 통과했다. 예: scubaSurfaceExitEvidence 안을
        //   `secondsSinceNotSubmergedReport: 0`으로 바꾸면(출수 판정이 CM 측정 나이를 무시 → 물속 SENSOR LOST 침묵)
        //   옛 구간에선 새 속성의 원문이 contains를 만족시켜 초록이었다. 이제 구간은 isOutOfWater 호출의 `))` 다음
        //   `\n    }\n`에서 끝나므로 그 변이는 원문이 구간에 없어 실패한다. 안쪽 `.init(`의 줄들은 8칸 이상 들여써
        //   `\n    }\n`에 걸리지 않는다.
        let evidence = compact(functionBody(sensor, "var scubaSurfaceExitEvidence: Bool {"))
        XCTAssertFalse(evidence.contains("isPreEntryDry") || evidence.contains("submersionBeganThisDive"),
                       "물 밖 증거 구간이 scubaPreEntryDryEvidence까지 삼켰다 — 아래 입력 단언이 새 속성으로 통과할 수 있다")
        XCTAssertTrue(evidence.contains("ScubaSurfaceExitEvidence.isOutOfWater(.init("),
                      "scubaSurfaceExitEvidence가 단일 소스 isOutOfWater를 거치지 않는다")
        XCTAssertTrue(evidence.contains("trackingEnabled: scubaSurfaceExitTrackingEnabled"),
                      "물 밖 증거가 스쿠버 추적 플래그로 게이트되지 않는다 — 프리다이브의 isUnavailable이 바뀐다")
        XCTAssertTrue(evidence.contains("secondsSinceNotSubmergedReport: Date().timeIntervalSince(lastCMNotSubmergedAt)"))
        XCTAssertTrue(evidence.contains("lastEventWasExit: lastSubmersionEventWasExit"))
        XCTAssertTrue(evidence.contains("exitOnsetOpen: exitOnsetAt != nil"))
        XCTAssertTrue(evidence.contains("depthAtExitOnset: depthAtExitOnset"),
                      "onset 수심이 판정에 들어가지 않는다 — 1.2 m보다 깊은 onset도 출수로 읽힌다")

        // v2.1.1 (2026-09-25): 갑판 시작 다이브의 '물 밖' 증거도 같은 방식으로 자기 본문만 본다.
        //   이것이 CM 능동 보고가 아닌 값(예: `secondsSinceNotSubmergedReport: 0`, `submersionBeganThisDive: false`)을
        //   받으면 입수 직후의 워터락 해제가 다이브를 끝낸다(ScubaSurfaceEndPolicy가 이 값만 보고 종료를 허락한다).
        let preEntry = compact(functionBody(sensor, "var scubaPreEntryDryEvidence: Bool {"))
        XCTAssertFalse(preEntry.contains("lastEventWasExit") || preEntry.contains("scubaOutOfWaterCreditSeconds"),
                       "입수 전 물 밖 증거 구간이 다른 속성까지 삼켰다")
        XCTAssertTrue(preEntry.contains("ScubaSurfaceExitEvidence.isPreEntryDry(.init("),
                      "scubaPreEntryDryEvidence가 단일 소스 isPreEntryDry를 거치지 않는다")
        XCTAssertTrue(preEntry.contains("trackingEnabled: scubaSurfaceExitTrackingEnabled"),
                      "입수 전 물 밖 증거가 스쿠버 추적 플래그로 게이트되지 않는다")
        XCTAssertTrue(preEntry.contains("secondsSinceNotSubmergedReport: Date().timeIntervalSince(lastCMNotSubmergedAt)"),
                      "입수 전 물 밖 증거가 CM의 능동 .notSubmerged 보고 나이를 읽지 않는다 — 침묵이 증거가 된다")
        XCTAssertTrue(preEntry.contains("submersionBeganThisDive: submersionBeganThisDive"),
                      "입수 전 물 밖 증거가 이번 다이브의 DidBegin 래치를 읽지 않는다 — 입수한 다이브의 해제가 종료로 읽힌다")
        XCTAssertTrue(preEntry.contains("exitOnsetOpen: exitOnsetAt != nil"))
        XCTAssertTrue(preEntry.contains("depthAtExitOnset: depthAtExitOnset"))
        XCTAssertTrue(compact(slice(sensor, from: "var scubaOutOfWaterCreditSeconds: TimeInterval {", to: "\n    }\n"))
                        .contains("scubaSurfaceExitTrackingEnabled ? outOfWaterCredit.creditedSeconds : 0"))

        // 켜는 곳은 워치 타깃 전체에서 DiveMainView의 두 곳뿐.
        var total = 0
        if let e = FileManager.default.enumerator(at: watchDir(), includingPropertiesForKeys: nil) {
            for case let url as URL in e where url.pathExtension == "swift" {
                let text = compact((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                let n = text.components(separatedBy: "setScubaSurfaceExitTracking(true)").count - 1
                if n > 0 {
                    XCTAssertEqual(url.lastPathComponent, "DiveMainView.swift",
                                   "\(url.lastPathComponent)가 스쿠버 출수 추적을 켠다 — 프리다이브·복구 경로에서 켜지면 안 된다")
                }
                total += n
            }
        }
        XCTAssertEqual(total, 2, "스쿠버 출수 추적을 켜는 곳은 performDiveStartInitialization과 onDiveResume 두 곳이어야 한다")
        XCTAssertFalse(source("DiveSessionController.swift").contains("setScubaSurfaceExitTracking"),
                       "세션 컨트롤러(프리다이브 워크아웃·복구 무장)가 추적을 만진다")

        let main = source("DiveMainView.swift")
        let start = compact(functionBody(main, "private func performDiveStartInitialization() {"))
        if let a = start.range(of: "sensorManager.setDiveActive(true)"), let b = start.range(of: "sensorManager.setScubaSurfaceExitTracking(true)") {
            XCTAssertLessThan(a.lowerBound, b.lowerBound, "다이브 시작에서 추적이 setDiveActive(true)보다 먼저 켜진다")
        } else {
            XCTFail("performDiveStartInitialization이 setDiveActive(true) 뒤 추적을 켜지 않는다")
        }
        let resume = compact(slice(main, from: "sc.onDiveResume = { [self] elapsedSeconds in", to: "vm.routeEstimator.start()"))
        if let a = resume.range(of: "sensorManager.setDiveActive(true)"), let b = resume.range(of: "sensorManager.setScubaSurfaceExitTracking(true)") {
            XCTAssertLessThan(a.lowerBound, b.lowerBound, "재개에서 추적이 setDiveActive(true)보다 먼저 켜진다")
        } else {
            XCTFail("onDiveResume이 setDiveActive(true) 뒤 추적을 켜지 않는다")
        }

        // 끄는 곳: setDiveActive(false), hardResetDiveSession. resetSensorState는 건드리지 않는다.
        let setActive = functionBody(sensor, "func setDiveActive(_ active: Bool) {")
        guard let elseRange = setActive.range(of: "} else {") else { return XCTFail("setDiveActive의 else 분기를 찾지 못했다") }
        XCTAssertTrue(compact(String(setActive[elseRange.upperBound...])).contains("scubaSurfaceExitTrackingEnabled = false"),
                      "다이브 종료가 스쿠버 출수 추적을 끄지 않는다 — 다음 프리다이브 세션에 확장이 남는다")
        XCTAssertTrue(compact(functionBody(sensor, "func hardResetDiveSession(reason: String) {")).contains("scubaSurfaceExitTrackingEnabled = false"),
                      "세션 완전 초기화가 추적을 끄지 않는다")
        XCTAssertFalse(compact(functionBody(sensor, "func resetSensorState() {")).contains("scubaSurfaceExitTracking"),
                       "resetSensorState가 추적을 만진다 — stopDiveWorkout이 그것을 불러 다이브 도중 기능이 조용히 꺼진다")
    }

    func testExitOnsetClosesOnEveryWaterContactSignal() {
        let sensor = source("DiveSensorManager.swift")
        // 수락된 샘플.
        let record = functionBody(sensor, "private func recordAcceptedDepthSample(")
        let statements = codeLines(record).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        XCTAssertEqual(statements.last, "exitOnsetAt = nil",
                       "recordAcceptedDepthSample의 마지막 문장이 onset 닫기가 아니다 — 수락된 샘플 뒤에도 출수 증거가 남아 수중 SENSOR LOST가 침묵한다")

        // CM 이벤트.
        let begin = compact(slice(sensor, from: "forName: .WaterSubmersionDidBegin,", to: "forName: .WaterSubmersionDidEnd,"))
        XCTAssertTrue(begin.contains("self.exitOnsetAt = nil"), "DidBegin이 onset을 닫지 않는다")
        XCTAssertTrue(begin.contains("self.lastSubmersionEventWasExit = false"), "DidBegin이 출수 래치를 내리지 않는다")
        XCTAssertTrue(begin.contains(".submersionBegan(at: Date())"), "DidBegin이 물 밖 적립을 멈추지 않는다")
        let end = compact(slice(sensor, from: "forName: .WaterSubmersionDidEnd,", to: "deinit {"))
        XCTAssertTrue(end.contains("self.lastSubmersionEventWasExit = true"), "DidEnd가 출수 래치를 세우지 않는다")
        XCTAssertTrue(end.contains(".submersionEnded(at: Date())"))

        // 측정: 깊이 없는 .notSubmerged만 onset을 열고, 나머지는 닫는다 — keep-alive 분기보다 앞에서.
        let update = compact(functionBody(sensor, "func updateDepthFromSubmersion(_ update: CMDepthMeasurementUpdate) {"))
        let onset = "let isNilDepthNotSubmerged = update.state == .notSubmerged && update.depthMeters == nil if isNilDepthNotSubmerged { if exitOnsetAt == nil { exitOnsetAt = Date() depthAtExitOnset = rawDepth } } else { exitOnsetAt = nil }"
        guard let o = update.range(of: onset),
              let guardDepth = update.range(of: "guard let depthMeters = update.depthMeters, depthMeters.isFinite else {"),
              let keepAlive = update.range(of: "|| scubaSurfaceExitEvidence {") else {
            return XCTFail("updateDepthFromSubmersion의 onset 처리가 '깊이 없는 .notSubmerged만 열고 나머지는 닫는다'가 아니다")
        }
        XCTAssertLessThan(o.lowerBound, guardDepth.lowerBound, "onset 처리가 깊이 가드 뒤에 있다 — 깊이 있는 측정이 onset을 닫지 못한다")
        XCTAssertLessThan(o.lowerBound, keepAlive.lowerBound, "onset 처리가 keep-alive 분기 뒤에 있다 — 확장이 이전 측정의 증거를 읽는다")
        XCTAssertTrue(update.contains("surfaceExitEvidence: isNilDepthNotSubmerged && scubaSurfaceExitEvidence"),
                      "물 밖 적립이 이번 측정의 증거로 게이트되지 않는다")
        XCTAssertTrue(update.contains("if scubaSurfaceExitTrackingEnabled { outOfWaterCredit = ScubaOutOfWaterCredit.step("),
                      "물 밖 적립이 추적 중에만 진행되지 않는다")

        // 다이브 시작 리셋.
        let setActive = functionBody(sensor, "func setDiveActive(_ active: Bool) {")
        guard let ifActive = setActive.range(of: "if active {"),
              let elseRange = setActive.range(of: "} else {", range: ifActive.upperBound..<setActive.endIndex) else {
            return XCTFail("setDiveActive 분기를 찾지 못했다")
        }
        let activeBranch = compact(String(setActive[ifActive.upperBound..<elseRange.lowerBound]))
        for reset in ["lastSubmersionEventWasExit = false", "exitOnsetAt = nil", "outOfWaterCredit = ScubaOutOfWaterCredit.State()"] {
            XCTAssertTrue(activeBranch.contains(reset), "다이브 시작이 '\(reset)'를 하지 않는다 — 이전 다이브의 출수 증거가 넘어온다")
        }
    }

    /// 실제 DiveSensorManager로 상태 일치를 확인한다(소스 문자열이 아닌 행동).
    func testSensorManagerEvidenceFollowsCMStateAgreement() async throws {
        let sm = DiveSensorManager()
        sm.setDiveActive(true)
        sm.setScubaSurfaceExitTracking(true)
        func measure(_ depth: Double?, _ state: CMDepthLimitState) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: state,
                                                                  maximumDepthMeters: 6, measuredAt: Date()))
        }
        func waitFor(_ condition: @autoclosure () -> Bool) async throws {
            for _ in 0..<100 where !condition() {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        measure(0.4, .submergedShallow)
        measure(nil, .notSubmerged)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "DidEnd를 받기 전에 물 밖 증거가 섰다")

        NotificationCenter.default.post(name: .WaterSubmersionDidEnd, object: nil)
        try await waitFor(sm.scubaSurfaceExitEvidence)
        XCTAssertTrue(sm.scubaSurfaceExitEvidence, "DidEnd + 깊이 없는 .notSubmerged + 얕은 onset인데 물 밖 증거가 없다")

        measure(nil, .submergedShallow)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "잠김 측정 뒤에도 물 밖 증거가 남았다 — 수중 SENSOR LOST가 침묵한다")
        measure(nil, .notSubmerged)
        XCTAssertTrue(sm.scubaSurfaceExitEvidence, "다시 물 밖 측정이 왔는데 onset이 열리지 않았다")

        NotificationCenter.default.post(name: .WaterSubmersionDidBegin, object: nil)
        try await waitFor(!sm.scubaSurfaceExitEvidence)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "DidBegin 뒤에도 물 밖 증거가 남았다")
        measure(nil, .notSubmerged)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "최신 CM 이벤트가 DidBegin인데 물 밖 측정 하나로 증거가 섰다")

        NotificationCenter.default.post(name: .WaterSubmersionDidEnd, object: nil)
        try await waitFor(sm.scubaSurfaceExitEvidence)
        XCTAssertTrue(sm.scubaSurfaceExitEvidence)
        sm.setScubaSurfaceExitTracking(false)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "추적이 꺼졌는데(프리다이브) 물 밖 증거가 선다")
        XCTAssertEqual(sm.scubaOutOfWaterCreditSeconds, 0)

        sm.setScubaSurfaceExitTracking(true)
        sm.setDiveActive(false)
        XCTAssertFalse(sm.scubaSurfaceExitEvidence, "다이브 종료가 추적을 끄지 않는다")
    }

    // MARK: - 수면 감압 경보 · 확인창 게이트

    func testSurfaceDecoRepeatAlsoRunsUnderExitEvidence() {
        let code = compact(source("DiveMainView.swift"))
        guard let r = code.range(of: "if (vm.stateEngine.phase == .surfacing || surfaceExitEvidence) && decoRequired {") else {
            return XCTFail("수면 감압 경보가 물 밖 증거에서도 반복되지 않는다 — (A)/(B)가 보류하는 동안 경보가 없다")
        }
        let block = String(code[r.upperBound...].prefix(500))
        XCTAssertTrue(block.contains("vm.surfacedWithDecoObligation = true"), "감압 위반 래치가 빠졌다")
        XCTAssertTrue(block.contains("playHaptic(.failure)"), "10 s 강한 햅틱이 빠졌다")
        XCTAssertTrue(block.contains("label.deco_violation"), "DECO VIOLATION 칩이 빠졌다")
    }

    func testPromptsYieldOnlyWhenPolicyCanEnd() {
        let code = compact(source("DiveMainView.swift"))
        XCTAssertTrue(code.contains("let surfaceEndPolicyOwnsEnd = surfaceExitEvidence && calcDepth <= DiveThresholds.reDescentDepth"),
                      """
                      확인창 양보 조건이 '물 밖 증거 && calcDepth ≤ 1.2 m'가 아니다. 수심 조건이 빠지면 1.2 m 위에 고착된 \
                      다이브에서 stuck-shallow 창이 억제되고, 엔진의 150 s 강제 종료가 보이는 카운트다운 없이 발화한다.
                      """)
        XCTAssertTrue(code.contains("if isDiving && !showDiveEndConfirmation && !diveEndConfirmed && hasSubmergedThisDive && !surfaceEndPolicyOwnsEnd {"),
                      "확인창 트리거가 정책 양보 조건으로 게이트되지 않는다 — 벽에서 진동하는 60초 카운트다운이 돌아온다")
    }

    // MARK: - 상태 소유권

    func testSurfaceEndStateLivesOnViewModel() async {
        let vmSrc = compact(source("DiveViewModel.swift"))
        for decl in ["var scubaWasOsWaterLocked: Bool = false",
                     "var scubaUnlockEdgePending: Bool = false",
                     "var scubaUnlockArmedAt: Date? = nil",
                     "var scubaReLockSuppressedDuringUnlockWindow: Bool = false"] {
            XCTAssertTrue(vmSrc.contains(decl), "DiveViewModel에 '\(decl)'가 없다")
            XCTAssertFalse(vmSrc.contains("@Published \(decl)"), "'\(decl)'가 @Published다 — 매 틱 뷰 무효화")
        }
        let names = ["scubaWasOsWaterLocked", "scubaUnlockEdgePending", "scubaUnlockArmedAt", "scubaReLockSuppressedDuringUnlockWindow"]
        let main = source("DiveMainView.swift")
        for line in codeLines(main) where line.contains("@State") {
            for n in names {
                XCTAssertFalse(line.contains(n), "DiveMainView가 '\(n)'를 @State로 다시 선언했다 — tick1s 추출 시 코디네이터가 옛 값을 붙든다")
            }
        }
        let code = compact(main)
        XCTAssertEqual(code.components(separatedBy: "vm.scubaWasOsWaterLocked = WKInterfaceDevice.current().isWaterLockEnabled").count - 1, 2,
                       "다이브 시작·재개 두 곳이 OS를 새로 읽어 시드하지 않는다")
        var range = code.startIndex..<code.endIndex
        while let r = code.range(of: "scubaWasOsWaterLocked = ", range: range) {
            let rhs = code[r.upperBound...]
            XCTAssertTrue(rhs.hasPrefix("WKInterfaceDevice.current().isWaterLockEnabled") || rhs.hasPrefix("sampled.wasLocked"),
                          "scubaWasOsWaterLocked가 OS 읽기가 아닌 값으로 시드된다(영속 플래그 금지 — 재실행 직후 유령 엣지): \(rhs.prefix(60))")
            range = r.upperBound..<code.endIndex
        }

        let vm = DiveViewModel()
        XCTAssertFalse(vm.scubaWasOsWaterLocked, "재실행한 vm이 '잠김'으로 시작한다 — 첫 틱에 유령 해제 엣지가 생긴다")
        XCTAssertFalse(vm.scubaUnlockEdgePending)
        XCTAssertNil(vm.scubaUnlockArmedAt)
        XCTAssertFalse(vm.scubaReLockSuppressedDuringUnlockWindow)
    }
}
