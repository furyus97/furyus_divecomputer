//
//  SPGEditLearningTests.swift
//  DiveComputerTests
//
//  v2.1.1 (2026-09-25) — 로그 편집의 SPG 압력이 개인 SAC 기준(PersonalBaseline)에 **모델 값**을 가르치지 않는다.
//
//  결함(감사 확인, medium, 2.1부터 라이브): 편집 시트의 종료 칸은 워치 GasEstimator의 **추정** 종료압으로
//  미리 채워진다. 저장 payload 게이트가 `pressureIsValid && (wasEdited || 이미 실측)`이었고 wasEdited는
//  '두 칸 중 하나라도 바뀜'이라, 시작만 200 → 210으로 고친 저장이 추정 종료압과 한 쌍으로
//  `pressureUserEntered = true`(실측)가 됐다. 그 뒤 measuredSACToLearnOnSPGEntry가 그 SAC를 학습했다 —
//  표본이 없으면 α = 1이라 모델 값이 그대로 개인 기준이 되고, 들어간 표본은 뺄 수 없다.
//
//  고친 규칙(SPGPressureInput.savePayload): 실측은 **종료 칸을 다이버가 고쳤을 때**(또는 이미 실측일 때)만.
//  시작만 고친 저장은 시작압만 넘기고 updateDiveLog는 실측 표시·SAC·학습을 건드리지 않는다.
//  저장 차단·빨간 안내(sheetDecision)는 EditLogPressureGateTests가 그대로 고정한다.
//
//  updateDiveLog는 @MainActor 인스턴스 메서드이고 저장소·클라우드에 쓰므로 여기서 부르지 않는다.
//  대신 (1) 시트 판정을 순수 함수로 표 검사하고, (2) updateDiveLog의 승격 조건이 payload 모양
//  (`marksMeasured` = 둘 다 non-nil)과 같다는 것을 소스로 고정하고, (3) 그 결과 로그로 학습 함수를 돌린다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class SPGEditLearningTests: XCTestCase {

    private typealias Input = SPGPressureInput
    private typealias VM = iPhoneDiveViewModel

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    // MARK: - 픽스처

    /// 비합성 리포트(깊이 프로필 있음) — handleNewReport가 이미 세션을 센 다이브.
    private func report() -> DiveReport {
        DiveReport(diveDate: t0, diveScore: 80, summary: "", stressZones: [], sacProfiles: [],
                   riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: 25, duration: 1800, avgHR: 80, maxHR: 90,
                   depthProfile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)])
    }

    /// 25 m / 평균 15 m(2.5 ata) / 30분 / 12 L — SAC = (시작 − 종료) × 12 ÷ 2.5 ÷ 30.
    /// 기본값은 워치가 보낸 그대로의 로그: 시작 200(설정값), 종료 80(GasEstimator 추정), 실측 표시 없음.
    private func watchLog(start: Double = 200, end: Double = 80, userEntered: Bool? = nil) -> DiveLog {
        var tank = TankConfig()
        tank.volumeLiters = 12
        var l = DiveLog(date: t0, maxDepth: 25, avgDepth: 15, duration: 1800, avgSAC: 21,
                        startBar: start, endBar: end, tankConfig: tank, diveMode: .scuba)
        l.pressureUserEntered = userEntered
        return l
    }

    /// 시트가 하는 일 그대로 — 초기 스냅샷은 로그의 프리필(`> 1`이면 정수 문자열).
    private func sheetPayload(for log: DiveLog, start: String, end: String) -> Input.SavePayload {
        let s0 = log.startBar > 1 ? String(Int(log.startBar.rounded())) : ""
        let e0 = log.endBar > 1 ? String(Int(log.endBar.rounded())) : ""
        let decision = Input.sheetDecision(startText: start, endText: end,
                                           initialStartText: s0, initialEndText: e0)
        let ps = Input.parse(start), pe = Input.parse(end)
        return Input.savePayload(start: ps, end: pe,
                                 isValid: Input.validate(startBar: ps, endBar: pe) == .valid,
                                 wasEdited: decision.wasEdited,
                                 endWasEdited: decision.endWasEdited,
                                 alreadyUserEntered: log.pressureUserEntered == true)
    }

    /// updateDiveLog의 압력 반영을 payload 모양으로 적용한다(승격 조건의 동일성은 S1이 소스로 고정한다).
    /// SAC 재계산은 실측 한 쌍일 때만 — 학습 함수는 어차피 압력에서 다시 계산한다.
    private func applying(_ payload: Input.SavePayload, to log: DiveLog) -> DiveLog {
        var l = log
        if let s = payload.startBar, let e = payload.endBar {
            l.startBar = s; l.endBar = e; l.pressureUserEntered = true
        } else if let s = payload.startBar, log.pressureUserEntered != true {
            // v2.1.1 (리뷰 반영): 추정 종료압을 같은 폭만큼 옮긴다(S1이 소스의 같은 식·순서를 고정한다).
            l.endBar = Input.shiftedEstimatedEnd(oldStart: log.startBar, newStart: s, oldEnd: log.endBar)
            l.startBar = s
        }
        return l
    }

    /// 한 번의 편집 저장 → 학습할 SAC(없으면 nil). updateDiveLog가 편집 '이전'의 실측 여부를 잡는 것과 같다.
    private func learnedSAC(editing log: DiveLog, start: String, end: String) -> (DiveLog, Double?) {
        let wasUser = log.pressureUserEntered == true
        let saved = applying(sheetPayload(for: log, start: start, end: end), to: log)
        return (saved, VM.measuredSACToLearnOnSPGEntry(logID: saved.id, pressureWasUserEntered: wasUser,
                                                       reports: [report()], logs: [saved]))
    }

    // MARK: - 결함 그 자체

    /// L1 — 시작만 고친 저장: 실측이 아니고, 배우지 않는다. 시작압 정정 자체는 저장된다.
    func testL1_startOnlyEditIsNeitherMeasuredNorLearned() {
        let log = watchLog()
        let payload = sheetPayload(for: log, start: "210", end: "80")
        XCTAssertEqual(payload, Input.SavePayload(startBar: 210, endBar: nil),
                       "시작만 고쳤는데 추정 종료압까지 한 쌍으로 넘긴다 — 모델 값이 실측이 된다")
        XCTAssertFalse(payload.marksMeasured)

        let (saved, sac) = learnedSAC(editing: log, start: "210", end: "80")
        XCTAssertNotEqual(saved.pressureUserEntered, true, "추정 종료압이 실측으로 표시됐다")
        XCTAssertEqual(saved.startBar, 210, "다이버가 고친 시작압이 조용히 버려졌다")
        // v2.1.1 (리뷰 반영 — 이 줄의 기대값을 80 → 90으로 바꿨다): 추정 종료압은 '설정 시작압 − 모델 소모량'이라
        //   시작압을 +10 고치면 같은 폭만큼 옮겨야 한다. 80에 두면 사용량(추정)이 130 bar로 부풀고 SAC(120 bar 기준)와
        //   어긋난다 — 리뷰가 확인한 결함이다. 실측 표시가 붙지 않는 것(위)과 학습하지 않는 것(아래)은 그대로다.
        XCTAssertEqual(saved.endBar, 90, "추정 종료압이 시작압 정정 폭만큼 옮겨지지 않았다 — 사용량(추정)이 부풀고 SAC와 어긋난다")
        XCTAssertEqual(saved.startBar - saved.endBar, 120, "시작압 정정이 모델 소모량(사용량 추정)을 바꿨다")
        XCTAssertNil(sac, "워치 추정 종료압으로 만든 SAC를 개인 기준에 가르친다(표본은 지울 수 없다)")
        // 리포트 경로(handleNewReport)도 같은 표시를 본다 — 나중에 리포트가 도착해도 배우지 않는다.
        XCTAssertNil(VM.measuredSACForBaseline(matching: report(), logs: [saved]))
    }

    /// L1b — 결함이 실제로 해쳤던 것: 표본 0개 기준에 α = 1로 모델 값이 그대로 들어가던 경로가 닫혔다.
    func testL1b_emptyBaselineStaysAtPopulationDefaultAfterStartOnlyEdit() {
        var baseline = PersonalBaseline()
        XCTAssertEqual(baseline.sacSampleCount, 0)
        let before = baseline.avgSAC
        let (saved, sac) = learnedSAC(editing: watchLog(), start: "210", end: "80")
        if let sac {
            baseline = VM.baselineLearningMeasuredSACOnly(baseline, measuredSAC: sac,
                                                         maxDepth: saved.maxDepth, duration: saved.duration)
        }
        XCTAssertEqual(baseline.sacSampleCount, 0, "시작만 고친 저장이 표본이 됐다")
        XCTAssertEqual(baseline.avgSAC.bitPattern, before.bitPattern)
    }

    // MARK: - 실측이어야 하는 경우

    /// L2 — 종료만 고친 저장: SPG 판독이다. 실측이고 배운다.
    func testL2_endEditIsMeasuredAndLearned() throws {
        let log = watchLog()
        let payload = sheetPayload(for: log, start: "200", end: "90")
        XCTAssertEqual(payload, Input.SavePayload(startBar: 200, endBar: 90))
        XCTAssertTrue(payload.marksMeasured)

        let (saved, sac) = learnedSAC(editing: log, start: "200", end: "90")
        XCTAssertEqual(saved.pressureUserEntered, true)
        let learned = try XCTUnwrap(sac, "종료압을 적은 정상 흐름이 학습되지 않는다 — #41 결함 복귀")
        XCTAssertEqual(learned, 110 * 12 / 2.5 / 30, accuracy: 1e-9)
    }

    /// L3 — 두 칸 다 고친 저장: 실측.
    func testL3_bothEditedIsMeasured() throws {
        let log = watchLog()
        XCTAssertEqual(sheetPayload(for: log, start: "210", end: "90"), Input.SavePayload(startBar: 210, endBar: 90))
        let (saved, sac) = learnedSAC(editing: log, start: "210", end: "90")
        XCTAssertEqual(saved.pressureUserEntered, true)
        let learned = try XCTUnwrap(sac, "두 칸을 다 적은 저장이 학습되지 않는다")
        XCTAssertEqual(learned, 120 * 12 / 2.5 / 30, accuracy: 1e-9)
    }

    /// L4 — 아무것도 안 고침(위치·메모만 고친 저장): 압력은 그대로, 표시도 학습도 없다.
    func testL4_untouchedPressureChangesNothing() {
        let log = watchLog()
        XCTAssertEqual(sheetPayload(for: log, start: "200", end: "80"), .untouched)
        let (saved, sac) = learnedSAC(editing: log, start: "200", end: "80")
        XCTAssertEqual(saved.startBar, 200)
        XCTAssertEqual(saved.endBar, 80)
        XCTAssertNil(saved.pressureUserEntered)
        XCTAssertNil(sac)
    }

    /// L5 — 이미 실측이던 로그는 어떤 저장에도 실측으로 남고, 다시 배우지 않는다.
    ///   (시작만 고쳐도 한 쌍이다 — 그 종료압은 다이버가 전에 적은 판독이지 추정이 아니다.)
    func testL5_alreadyUserEnteredLogStaysMeasuredWithoutRelearning() {
        let log = watchLog(start: 200, end: 90, userEntered: true)
        for (s, e) in [("200", "90"), ("210", "90"), ("200", "95"), ("210", "95")] {
            let payload = sheetPayload(for: log, start: s, end: e)
            XCTAssertTrue(payload.marksMeasured, "이미 실측인 로그가 '\(s)'/'\(e)' 저장으로 실측 한 쌍을 잃는다")
            let (saved, sac) = learnedSAC(editing: log, start: s, end: e)
            XCTAssertEqual(saved.pressureUserEntered, true, "'\(s)'/'\(e)' 저장 뒤 실측 표시가 사라졌다")
            XCTAssertNil(sac, "이미 실측이던 로그를 '\(s)'/'\(e)'로 다시 편집했는데 또 배운다")
        }
    }

    // MARK: - 표 전체

    /// L6 — (시작 고침 × 종료 고침 × 이미 실측) 8조합. 실측 ⇔ 종료 고침 ∨ 이미 실측.
    ///   시작압은 무언가 고쳤거나 이미 실측일 때만 넘어간다.
    func testL6_payloadTableOverEveryEditCombination() {
        for startEdited in [false, true] {
            for endEdited in [false, true] {
                for user in [false, true] {
                    let log = watchLog(start: 200, end: 80, userEntered: user ? true : nil)
                    let s = startEdited ? "210" : "200"
                    let e = endEdited ? "90" : "80"
                    let p = sheetPayload(for: log, start: s, end: e)
                    let label = "시작 고침 \(startEdited) · 종료 고침 \(endEdited) · 이미 실측 \(user)"
                    XCTAssertEqual(p.marksMeasured, endEdited || user, label)
                    XCTAssertEqual(p.startBar != nil, startEdited || endEdited || user, label)
                    if p.marksMeasured {
                        XCTAssertEqual(p.startBar, Double(s), label)
                        XCTAssertEqual(p.endBar, Double(e), label)
                    }
                }
            }
        }
    }

    /// L7 — 유효하지 않은 쌍은 어떤 편집 신호에도 넘어가지 않는다(저장 차단은 sheetDecision이 따로 맡는다).
    func testL7_invalidPairsNeverReachThePayload() {
        for user in [false, true] {
            for (s, e) in [("3000", "700"), ("200", "250"), ("200", ""), ("", "80"), ("40", "10"), ("abc", "80")] {
                let p = sheetPayload(for: watchLog(userEntered: user ? true : nil), start: s, end: e)
                XCTAssertEqual(p, .untouched, "무효 입력 '\(s)'/'\(e)'(이미 실측 \(user))가 저장된다")
            }
        }
        // 호출부가 isValid를 잘못 넘겨도 함수가 다시 판정한다.
        XCTAssertEqual(Input.savePayload(start: 3000, end: 700, isValid: true, wasEdited: true,
                                         endWasEdited: true, alreadyUserEntered: false), .untouched)
    }

    /// L8 — endWasEdited는 종료 칸의 **숫자** 비교이고(공백만 바뀐 칸은 편집이 아니다), 기존 판정 세 칸은 그대로다.
    ///   같은 숫자를 다시 쳐도 실측이 되지 않는다(보수 쪽 선택 — savePayload 주석). 그것을 바꾸려면 이 단언을 고쳐라.
    func testL8_endWasEditedIsTheEndFieldOnlyAndLeavesOtherVerdictsAlone() {
        let startOnly = Input.sheetDecision(startText: "210", endText: "80", initialStartText: "200", initialEndText: "80")
        XCTAssertTrue(startOnly.wasEdited)
        XCTAssertFalse(startOnly.endWasEdited)
        XCTAssertFalse(startOnly.blocksSave)
        XCTAssertFalse(startOnly.hintIsError)

        let endOnly = Input.sheetDecision(startText: "200", endText: "90", initialStartText: "200", initialEndText: "80")
        XCTAssertTrue(endOnly.wasEdited)
        XCTAssertTrue(endOnly.endWasEdited)

        let retyped = Input.sheetDecision(startText: "200", endText: "80", initialStartText: "200", initialEndText: "80")
        XCTAssertFalse(retyped.endWasEdited, "프리필과 같은 문자열은 편집이 아니다")

        // 붙여넣기로 공백만 붙은 종료 칸 — 값은 여전히 워치 추정치다. 원문 비교면 실측으로 승격된다.
        let padded = Input.sheetDecision(startText: "210", endText: "80 ", initialStartText: "200", initialEndText: "80")
        XCTAssertFalse(padded.endWasEdited, "공백만 바뀐 종료 칸을 종료 편집으로 본다 — 추정 종료압이 실측이 된다")
        XCTAssertEqual(sheetPayload(for: watchLog(), start: "210", end: "80 "), Input.SavePayload(startBar: 210, endBar: nil))

        // 종료압 미기록(0 → 빈 칸)에 처음 적은 값은 종료 편집이다.
        let firstEntry = Input.sheetDecision(startText: "200", endText: "60", initialStartText: "200", initialEndText: "")
        XCTAssertTrue(firstEntry.endWasEdited)
        XCTAssertEqual(sheetPayload(for: watchLog(end: 0), start: "200", end: "60"),
                       Input.SavePayload(startBar: 200, endBar: 60))
    }

    // MARK: - 배선(소스)

    /// S1 — updateDiveLog의 승격은 **두 값이 모두 있을 때만**이고, 시작압만 정정하는 분기는 표시·SAC를 건드리지 않는다.
    func testS1_updateDiveLogPromotesOnlyAPair() throws {
        let src = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let start = try XCTUnwrap(src.range(of: "func updateDiveLog(id: UUID, location: String?, note: String, buddy: String,"))
        let end = try XCTUnwrap(src.range(of: "nonisolated static func measuredSACToLearnOnSPGEntry(",
                                          range: start.upperBound..<src.endIndex))
        let body = String(src[start.lowerBound..<end.lowerBound])

        XCTAssertEqual(body.components(separatedBy: "pressureUserEntered = true").count - 1, 1,
                       "실측 표시를 붙이는 곳이 하나가 아니다")
        let pair = try XCTUnwrap(body.range(of: "if let s = startBar, let e = endBar, "
                                            + "SPGPressureInput.validate(startBar: s, endBar: e) == .valid {"),
                                 "승격 분기가 두 값을 모두 요구하지 않는다")
        let promote = try XCTUnwrap(body.range(of: "logs[index].pressureUserEntered = true"))
        XCTAssertLessThan(pair.lowerBound, promote.lowerBound)

        let startOnly = try XCTUnwrap(body.range(of: "} else if let s = startBar, endBar == nil, !pressureWasUserEntered, "
                                                 + "SPGPressureInput.validate(startBar: s, endBar: logs[index].endBar) == .valid {"),
                                      "시작압만 정정하는 분기가 없다 — 시작만 고친 저장이 조용히 버려진다")
        XCTAssertLessThan(promote.lowerBound, startOnly.lowerBound, "실측 표시가 시작압 분기 안에 있다")
        let tail = try XCTUnwrap(body.range(of: "logs[index].modifiedDate = Date()", range: startOnly.upperBound..<body.endIndex))
        let branch = String(body[startOnly.upperBound..<tail.lowerBound])
        // v2.1.1 (리뷰 반영): 추정 종료압을 같은 폭만큼 옮긴 **뒤에** 시작압을 쓴다 — 순서가 바뀌면 옛 시작압이 사라져
        //   이동 폭이 0이 된다. 실측 표시·SAC는 여전히 쓰지 않는다.
        XCTAssertEqual(branch.trimmingCharacters(in: .whitespaces),
                       "logs[index].endBar = SPGPressureInput.shiftedEstimatedEnd(oldStart: logs[index].startBar, newStart: s, oldEnd: logs[index].endBar) logs[index].startBar = s }",
                       "시작압 분기가 시작압·추정 종료압 이동 말고 다른 것(실측 표시·SAC)을 쓰거나, 시작압을 먼저 덮는다: \(branch)")
    }

    /// S2 — 시트가 payload를 **한 곳**에서 얻고, 종료 편집 신호와 기존 실측 여부를 넘긴다.
    ///   종전 게이트(`pressureWasEdited || log.pressureUserEntered == true`)가 남으면 결함이 그대로다.
    func testS2_sheetSendsTheDerivedPayload() throws {
        let src = code(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(src.contains("SPGPressureInput.savePayload(start: parsedStart, end: parsedEnd, isValid: pressureIsValid, "
                                   + "wasEdited: pressureWasEdited, endWasEdited: pressureDecision.endWasEdited, "
                                   + "alreadyUserEntered: log.pressureUserEntered == true)"),
                      "시트가 payload에 종료 편집 신호(또는 초기 스냅샷 기반 판정)를 넘기지 않는다")
        XCTAssertEqual(src.components(separatedBy: "SPGPressureInput.savePayload(").count - 1, 1)
        XCTAssertTrue(src.contains("startBar: pressurePayload.startBar, endBar: pressurePayload.endBar)"),
                      "저장 버튼이 payload를 쓰지 않는다")
        XCTAssertFalse(src.contains("pressureWasEdited || log.pressureUserEntered"),
                       "'두 칸 중 하나라도 고침'으로 실측을 승격하는 옛 게이트가 남아 있다")
    }

    // MARK: - 리뷰 반영(v2.1.1): 추정 종료압 이동 · 재전송 병합

    /// L9 — 추정 종료압 이동 표: 같은 폭, 바닥 0, '값 없음'은 숫자로 바꾸지 않는다.
    func testL9_shiftedEstimatedEndTable() {
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 200, newStart: 230, oldEnd: 60), 90)
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 200, newStart: 180, oldEnd: 60), 40)
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 200, newStart: 150, oldEnd: 30), 0,
                       "음수 종료압 — 워치 추정기도 0에서 바닥이다")
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 200, newStart: 230, oldEnd: 0), 0,
                       "'값 없음'(크래시 복구·스텁의 0)이 숫자로 바뀌었다 — 모름이 추정치처럼 보인다")
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 200, newStart: 230, oldEnd: 1), 1)
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: 0, newStart: 230, oldEnd: 60), 60,
                       "기존 시작압이 없는데 옮겼다 — 기준 없는 이동")
        XCTAssertEqual(Input.shiftedEstimatedEnd(oldStart: .nan, newStart: 230, oldEnd: 60), 60)
    }

    /// M1 — 재전송 병합은 비어 있을 때만 채운다: 스텁의 0을 채우고, 다이버의 시작압 정정은 되돌리지 않는다.
    func testM1_resendFillsOnlyEmptyPressures() {
        XCTAssertEqual(Input.resendFill(current: 0, incoming: 200, userEntered: false), 200, "스텁 뒤의 full 로그가 압력을 채우지 않는다")
        XCTAssertEqual(Input.resendFill(current: 230, incoming: 200, userEntered: false), 230,
                       "재전송이 다이버의 시작압 정정을 워치 값으로 되돌렸다(iCloud까지 덮는다)")
        XCTAssertEqual(Input.resendFill(current: 90, incoming: 60, userEntered: false), 90, "옮긴 추정 종료압이 되돌아갔다")
        XCTAssertEqual(Input.resendFill(current: 0, incoming: 0, userEntered: false), 0)
        XCTAssertEqual(Input.resendFill(current: 0, incoming: 200, userEntered: true), 0,
                       "다이버가 적은 실측(종료 0 bar 포함)을 워치 추정이 덮었다")
        XCTAssertEqual(Input.resendFill(current: 150, incoming: 200, userEntered: true), 150)
    }

    /// M2 — 시작만 고친 로그를 워치가 다시 보내도 정정이 살아남는다(편집 → 재전송, 끝에서 끝까지).
    func testM2_startOnlyEditSurvivesAWatchResend() {
        let watch = watchLog(start: 200, end: 60)
        let (edited, _) = learnedSAC(editing: watch, start: "230", end: "60")
        XCTAssertEqual(edited.startBar, 230); XCTAssertEqual(edited.endBar, 90)
        let userPressure = edited.pressureUserEntered == true
        XCTAssertEqual(Input.resendFill(current: edited.startBar, incoming: watch.startBar, userEntered: userPressure), 230)
        XCTAssertEqual(Input.resendFill(current: edited.endBar, incoming: watch.endBar, userEntered: userPressure), 90)
    }

    /// S3 — addDiveLog의 병합이 그 규칙 하나로 시작·종료압을 정한다(옛 '들어오면 덮기'가 남지 않는다).
    func testS3_resendMergeUsesTheFillRule() throws {
        let src = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(src.contains("merged.startBar = SPGPressureInput.resendFill(current: merged.startBar, incoming: log.startBar, userEntered: userPressure)"))
        XCTAssertTrue(src.contains("merged.endBar = SPGPressureInput.resendFill(current: merged.endBar, incoming: log.endBar, userEntered: userPressure)"))
        XCTAssertFalse(src.contains("{ merged.startBar = log.startBar }"), "재전송이 시작압을 무조건 덮는 옛 규칙이 남아 있다")
        XCTAssertFalse(src.contains("{ merged.endBar = log.endBar }"), "재전송이 종료압을 무조건 덮는 옛 규칙이 남아 있다")
        XCTAssertTrue(src.contains("let userPressure = merged.pressureUserEntered == true"))
    }

    // MARK: - 소스 헬퍼

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `//` 줄 주석을 지우고 공백을 하나로 접는다(주석이 금지 문구를 인용해도 걸리지 않게).
    private func code(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
