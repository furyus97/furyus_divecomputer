//
//  EditLogPressureGateTests.swift
//  DiveComputerTests
//
//  v2.0.1 (핫픽스) — 로그 편집 시트의 압력 칸 판정 계약.
//
//  결함: 2.0 (148)부터 로그 종료압은 GasEstimator의 하한 0을 그대로 쓴다
//  (ScubaLogGasEstimate.unknown = 0 — 가스를 다 쓴 다이브, 그리고 누적 스냅샷이 없는 복구 finalize).
//  편집 시트 프리필은 `endBar > 1`이라 종료 칸이 비고, 판정은 `.missing`이며, 종전 canSave
//  (`pressureHasInput && !pressureIsValid`)는 그것만으로 저장을 막았다 — 다이버가 한 글자도 넣지
//  않았는데 시트가 열리는 순간 저장 버튼이 꺼지고 안내가 빨갰다. 위치·메모·버디도 못 고치고,
//  빠져나오려면 SPG 값을 지어내야 하는데 그 숫자는 pressureUserEntered = true로 저장되고
//  DivePlannerView의 평균 SAC(`avgSAC > 5.0` 필터)에 들어간다.
//
//  동시에 **꺼서는 안 되는** 것: F085 판정 전(2.0 147)에 psi로 저장된 3000/700은 이미 '실측'으로
//  남아 같은 플래너 평균을 오염시키고 있고(PersonalBaseline은 iPhoneDiveViewModel의 validate 게이트로
//  이미 막혀 있다), 이 시트의 빨간 안내가 그 로그가 잘못됐다고 말하는 유일한 화면이다.
//  그래서 판정은 두 축이다 — 저장 차단은 '다이버가 고친 값이 틀렸을 때만',
//  빨간 안내는 '값 자체가 틀렸으면 손대지 않아도'.
//
//  E7이 이 파일의 핵심이다. 시트가 순수 함수에 **무엇을 넘기는지**까지 고정하지 않으면,
//  initialStartText 자리에 현재 값을 넣는 한 줄(뮤테이션 M1)만으로 판정이 영원히 '안 고침'이 되어
//  저장 차단이 통째로 사라지는데(= v1.1.7 결함 복귀) 나머지 테스트는 전부 통과한다.
//

import XCTest
@testable import DiveComputer

final class EditLogPressureGateTests: XCTestCase {

    private typealias Input = SPGPressureInput

    private func decide(_ start: String, _ end: String,
                        from initialStart: String, _ initialEnd: String) -> Input.SheetDecision {
        Input.sheetDecision(startText: start, endText: end,
                            initialStartText: initialStart, initialEndText: initialEnd)
    }

    /// E1 — 결함 그 자체. 종료압 미기록(0) 로그의 프리필 '200 / 빈칸'을 손대지 않은 상태.
    func testE1_untouchedUnknownEndPressureNeverBlocksSave() {
        let d = decide("200", "", from: "200", "")
        XCTAssertFalse(d.wasEdited, "프리필 그대로인데 '고쳤다'로 본다")
        XCTAssertFalse(d.blocksSave,
                       "손대지 않은 추정 프리필이 저장을 막는다 — 위치·메모·버디조차 고칠 수 없다")
        XCTAssertFalse(d.hintIsError,
                       "없는 값(.missing)을 오류로 그리면 다이버가 SPG 숫자를 지어내고 그것이 실측으로 저장된다")
    }

    /// E2 — 손대지 않은 `.missing` 계열 프리필은 어떤 조합이든 저장을 막지 않는다.
    ///   (값 자체가 틀린 판정은 여기가 아니라 E4에서 다룬다 — 잠금 해제와 진단은 별개다.)
    func testE2_untouchedMissingPrefillNeverBlocksSave() {
        for (s, e) in [("200", ""), ("", "50"), ("", ""), (" ", ""), ("120", "")] {
            let d = decide(s, e, from: s, e)
            XCTAssertFalse(d.blocksSave, "프리필 '\(s)'/'\(e)'가 저장을 막는다")
            XCTAssertFalse(d.hintIsError, "프리필 '\(s)'/'\(e)'에 빨간 오류가 뜬다")
        }
        let valid = decide("200", "50", from: "200", "50")
        XCTAssertFalse(valid.blocksSave)
        XCTAssertFalse(valid.hintIsError)
    }

    /// E3 — v1.1.7 / F085: 다이버가 **고친** 값이 유효하지 않으면 계속 막는다.
    ///   막지 않으면 시트가 '저장'으로 닫히면서 압력만 조용히 버려진다 — 실패를 성공처럼 보여준다.
    func testE3_editedInvalidInputStillBlocksSave() {
        for (s, e) in [("3000", "700"), ("200", "250"), ("200", ""), ("40", "10"),
                       ("abc", "50"), ("200", " ")] {
            let d = decide(s, e, from: "200", "50")
            XCTAssertTrue(d.wasEdited, "'\(s)'/'\(e)'를 고쳤는데 '안 고침'으로 본다")
            XCTAssertTrue(d.blocksSave, "고친 값 '\(s)'/'\(e)'가 그대로 저장된다")
            XCTAssertTrue(d.hintIsError, "고친 값 '\(s)'/'\(e)'인데 안내가 초록이다")
        }
    }

    /// E4 — 2.0 (147)이 psi로 저장한 3000/700: **잠금은 풀되 진단은 끄지 않는다.**
    ///   이 로그의 avgSAC는 DivePlannerView의 평균(`avgSAC > 5.0`)을 오염시키고 있고,
    ///   이 빨간 안내가 앱에서 그것을 말하는 유일한 화면이다.
    func testE4_untouchedOutOfRangePairUnlocksSaveButStaysRed() {
        let psi = decide("3000", "700", from: "3000", "700")
        XCTAssertFalse(psi.blocksSave,
                       "이미 저장된 값 때문에 위치·메모 수정이 막히면 안 된다")
        XCTAssertTrue(psi.hintIsError,
                      "손대지 않았다고 psi 진단까지 끄면, 그 실측 SAC가 틀렸다고 알려주는 화면이 하나도 없다")
        XCTAssertEqual(Input.validate(startBar: Input.parse("3000"), endBar: Input.parse("700")),
                       .outOfRange)

        let reversed = decide("100", "200", from: "100", "200")
        XCTAssertFalse(reversed.blocksSave)
        XCTAssertTrue(reversed.hintIsError, "종료 ≥ 시작(.notDecreasing)도 값 자체가 틀린 판정이다")
    }

    /// E5 — 두 칸을 모두 비우면 잠기지 않는다(빠져나갈 구멍).
    ///   다만 저장 payload는 `pressureIsValid`를 요구하므로 **이미 저장된 압력이 지워지지는 않는다**.
    ///   이 함수의 책임이 아니라는 것까지 적어 둔다 — E5를 '지우기가 저장된다'로 읽으면 안 된다.
    func testE5_clearingBothFieldsUnlocksSave() {
        let d = decide("", "", from: "200", "50")
        XCTAssertTrue(d.wasEdited, "지운 것도 편집이다")
        XCTAssertFalse(d.blocksSave)
        XCTAssertFalse(d.hintIsError)
        XCTAssertNotEqual(Input.validate(startBar: Input.parse(""), endBar: Input.parse("")), .valid,
                          "payload 게이트가 false라 기존 200/50은 그대로 남는다(지우기는 저장되지 않는다)")
    }

    /// E6 — parse는 시트가 인라인으로 갖고 있던 식과 같아야 한다(공백 트림, 실패 시 nil).
    ///   개행은 트림하지 않는다 — `.whitespacesAndNewlines`로 넓히면 시트의 종전 동작과 달라진다.
    func testE6_parseMatchesTheInlineExpressionItReplaced() {
        for text in ["200", " 200 ", "", "  ", "abc", "1e3", "-5", "200.5", "\n200"] {
            XCTAssertEqual(Input.parse(text), Double(text.trimmingCharacters(in: .whitespaces)),
                           "parse가 시트의 종전 식과 다르다: '\(text)'")
        }
    }

    /// E7 — 시트가 순수 함수에 **무엇을 넘기는지**. 인자 목록이 이 계약의 전부다.
    func testE7_sheetPassesTheInitialSnapshotNotTheCurrentText() throws {
        let src = try compactSource("DiveComputer/DiveLogDetailView.swift")
        XCTAssertTrue(src.contains("SPGPressureInput.sheetDecision(startText: startBarText, "
                                   + "endText: endBarText, initialStartText: initialStartBarText, "
                                   + "initialEndText: initialEndBarText)"),
                      "시트가 초기 스냅샷 대신 현재 값을 넘긴다 — 판정이 항상 '안 고침'이 되어 저장 차단이 사라진다")
        XCTAssertEqual(src.components(separatedBy: "SPGPressureInput.sheetDecision(").count - 1, 1,
                       "판정 호출이 두 군데다 — 버튼과 안내가 서로 다른 인자로 갈라질 수 있다")
    }

    /// E8 — 저장 버튼·빨간 안내·저장 payload가 **같은** 판정에서 나온다.
    func testE8_saveButtonHintAndPayloadShareOneDecision() throws {
        let src = try compactSource("DiveComputer/DiveLogDetailView.swift")
        XCTAssertTrue(src.contains("private var canSave: Bool { !(showsPressureFields && pressureDecision.blocksSave) }"),
                      "저장 버튼이 판정을 쓰지 않는다(또는 프리다이브 가드가 빠졌다)")
        XCTAssertTrue(src.contains("Text(pressureDecision.hintIsError"),
                      "빨간 안내가 판정을 쓰지 않는다 — '저장은 되는데 문구만 빨강'으로 갈라진다")
        // 문구와 색은 **같은** 술어여야 한다. 색만 다른 술어로 바꾸면(예: blocksSave) 손대지 않은
        // psi 로그가 빨간 문구를 초록으로 그려, 이 화면이 유일하게 하던 진단이 사라진다.
        XCTAssertTrue(src.contains("? DiveColors.statRose : DiveColors.iphoneLabelSecondary"),
                      "안내 색 표현이 바뀌었다 — 아래 개수 단언이 무의미해졌는지 확인하라")
        XCTAssertEqual(src.components(separatedBy: "pressureDecision.hintIsError").count - 1, 2,
                       "안내 문구와 색이 같은 술어를 쓰지 않는다 — 한쪽만 바꾸면 판정과 색이 갈라진다")
        XCTAssertTrue(src.contains("private var pressureWasEdited: Bool { pressureDecision.wasEdited }"),
                      "'고쳤는가'가 두 벌이다 — 버튼 게이트와 저장 payload 게이트가 표류한다")
        XCTAssertFalse(src.contains("pressureHasInput"),
                       "옛 술어가 뷰에 남아 있다 — 판정이 두 벌이면 다음 사람이 한쪽만 고친다")
    }

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func compactSource(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}
