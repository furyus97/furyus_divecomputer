//
//  SensorLostHoldCompensationOrderTests.swift
//  watch Watch AppTests
//
//  v2.0.2 (2026-09, 감사 4라운드) — 센서 상실 hold의 N₂ 보상이 **실제로 실행되는가**.
//
//  [결함 · 2.0.1 (148)에 탑재된 채로 돌고 있던 것] finalizeSensorLostHold가 본문 맨 앞에서
//  sessionController.clearSensorLostHold()를 부른다. 그 호출은 recoveredLastDepth를 0,
//  recoveredDiveStartTime을 nil로 지운다. hold 중에는 정의상 수심 샘플이 없어 calcDepth도
//  lastDepth도 0이므로(DiveCoreEngine.lastDepth = input.calcDepth), 바로 뒤에서 계산하는
//  holdDepth가 0이 되고 `guard holdDepth > DiveThresholds.surfaceConfirmDepth`(0.6 m)가 탈락한다 —
//  engine.compensateGap이 **한 번도** 실행되지 않고 "N₂ loading applied" 로그 줄은 도달 불가 코드다.
//  30 m에서 앱이 죽고 13분 더 머문 다이버의 조직 부하가 통째로 사라진다 → 다음 다이브 NDL 과대,
//  비행금지 24 h → 12/18 h(둘 다 비보수 = 부상 방향). P1 수정 전체가 무동작이었다.
//  같은 순서가 holdCompensationStart의 '다이브 시작보다 앞서지 않는다' 클램프도 함께 죽였다.
//
//  [결함 ② · 상한이 장식이 되는 형태] 끝점 상한을 계산해 두고 holdSeconds는 여전히 래칫(holdEnd)에서
//  계산하면, 순수 함수 표 테스트(SensorLostHoldWindowTests)는 전부 초록인 채 결함만 되살아난다.
//  그래서 여기서 **소비 지점**을 센다.
//
//  이 파일은 소스 텍스트만 본다 — 새 심볼은 문자열 안에만 등장하므로 수정 전에도 컴파일되고,
//  수정 전에는 T1·T2·T4·T5·T6이 실패한다(T3·T7은 함께 지키는 불변식이라 양쪽에서 통과한다).
//

import XCTest

final class SensorLostHoldCompensationOrderTests: XCTestCase {

    // MARK: - 소스 읽기

    /// #filePath는 **헬퍼의 기본 인자**로만 받는다 — test 메서드에 달면 XCTest가 발견하지 못해
    /// 그 테스트가 조용히 실행되지 않는다(실패도 하지 않고 통과 목록에도 나타나지 않는다).
    private func source(_ relative: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    /// 주석 전용 줄을 버리고 공백을 한 칸으로 접는다 — 기존 계약 파일들과 같은 정규화.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 주석 전용 줄만 버리고 들여쓰기·줄바꿈은 **그대로** 둔다.
    /// 정확한 소비 지점과 등장 횟수를 세야 하므로 압축하지 않는다 — 요점은 주석에 적힌 낱말이
    /// 개수에 섞이지 않게 하는 것이다(개수를 세면서 주석을 함께 세면 계약이 스스로 빨개진다).
    private func codeOnly(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// finalizeSensorLostHold의 본문(다음 doc 주석까지) — SensorLostHoldTissueTests와 같은 경계.
    private func holdFinalizeCode() throws -> String {
        let src = try source("watch Watch App/DiveMainView.swift")
        guard let a = src.range(of: "private func finalizeSensorLostHold() {"),
              let e = src.range(of: "\n    /// confirmEndDive", range: a.upperBound..<src.endIndex) else {
            XCTFail("finalizeSensorLostHold를 찾지 못했다 — 구조가 바뀌었다면 이 계약을 함께 옮겨라")
            return ""
        }
        return codeOnly(String(src[a.lowerBound..<e.lowerBound]))
    }

    private func offset(of needle: String, in haystack: String) -> Int? {
        haystack.range(of: needle).map { haystack.distance(from: haystack.startIndex, to: $0.lowerBound) }
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var n = 0
        var cursor = haystack.startIndex
        while let r = haystack.range(of: needle, range: cursor..<haystack.endIndex) {
            n += 1
            cursor = r.upperBound
        }
        return n
    }

    // MARK: - T1/T2 · 지우기 전에 읽는다 (148의 결함 그 자체)

    func testRecoveredDepthIsReadBeforeTheHoldStateIsCleared() throws {
        let body = try holdFinalizeCode()
        guard let depth = offset(of: "let holdDepth = sensorLimitLoadDepth(max(sessionController.recoveredLastDepth", in: body),
              let clear = offset(of: "sessionController.clearSensorLostHold()", in: body) else {
            return XCTFail("보상 수심 계산 또는 hold 해제 호출을 찾지 못했다 — 코드가 옮겨졌다면 이 계약을 함께 옮겨라")
        }
        XCTAssertLessThan(depth, clear, """
            clearSensorLostHold()가 recoveredLastDepth를 0으로 지운 **뒤에** 보상 수심을 읽는다. \
            hold 중에는 calcDepth·lastDepth도 0이므로 holdDepth = 0이 되고, \
            guard holdDepth > surfaceConfirmDepth(0.6 m)에 걸려 compensateGap이 한 번도 실행되지 않는다 \
            — hold 구간의 N₂ 로딩 0초(다음 다이브 NDL 과대·비행금지 과소 = 비보수).
            """)
    }

    func testTheWindowAnchorIsComputedBeforeTheHoldStateIsCleared() throws {
        let body = try holdFinalizeCode()
        guard let anchor = offset(of: "let holdAnchor = holdCompensationStart(", in: body),
              let clear = offset(of: "sessionController.clearSensorLostHold()", in: body) else {
            return XCTFail("보상 시작점 계산 또는 hold 해제 호출을 찾지 못했다")
        }
        XCTAssertLessThan(anchor, clear, """
            holdCompensationStart가 이미 nil이 된 recoveredDiveStartTime을 읽는다 — \
            '시작점은 다이브 시작보다 앞설 수 없다'는 클램프가 죽어, 이전 다이브의 낡은 \
            tissuesPN2SavedAt이 그대로 구간 시작점이 될 수 있다.
            """)
    }

    // MARK: - T3 · 그래도 해제는 정확히 한 번, 종료보다 먼저

    func testTheHoldStateIsClearedExactlyOnceAndBeforeTheDiveIsFinalized() throws {
        let body = try holdFinalizeCode()
        XCTAssertEqual(occurrences(of: "sessionController.clearSensorLostHold()", in: body), 1,
                       "hold 해제가 한 번이 아니다 — 경로마다 다른 순서가 생긴다")
        guard let clear = offset(of: "sessionController.clearSensorLostHold()", in: body),
              let g = offset(of: "guard holdSeconds > 0, holdDepth > DiveThresholds.surfaceConfirmDepth else {", in: body) else {
            return XCTFail("hold 해제 또는 보상 guard를 찾지 못했다")
        }
        XCTAssertLessThan(clear, g, """
            해제가 보상 guard보다 뒤에 있다 — guard의 조기 종료 경로가 hold를 풀지 못한 채 endDive로 가서 \
            'NO DEPTH SENSOR' 오버레이가 남는다.
            """)
    }

    // MARK: - T4 · 상한이 실제로 소비되는가

    func testHoldSecondsIsComputedFromTheBoundedEndAndNothingElseConsumesTheRatchet() throws {
        let body = try holdFinalizeCode()
        let call = "        let boundedHoldEnd = SensorLostHoldWindow.boundedEnd(\n"
            + "            holdEnd: holdEnd,\n"
            + "            holdStartedAt: sessionController.sensorLostHoldStartedAt,\n"
            + "            holdAnchor: holdAnchor,\n"
            + "            exitOnsetAt: sensorManager.cmExitOnsetAt,\n"
            + "            lastSubmergedReportAt: sensorManager.cmLastSubmergedReportAt)"
        XCTAssertTrue(body.contains(call), """
            끝점을 증거로 묶지 않거나 인자가 바뀌었다 — CM이 침묵하는 hold가 절대 상한(3 h)까지 \
            추정 수심으로 적재된다(갑판에 놓인 시계에 30 m 다이브가 청구된다).
            """)
        let consume = "        let holdSeconds = min(max(Int(boundedHoldEnd.timeIntervalSince(holdAnchor)), 0),\n"
            + "                              DiveThresholds.sensorLostHoldMaxCompensationSec)"
        XCTAssertTrue(body.contains(consume), """
            보상 초를 묶은 끝점에서 계산하지 않는다 — 상한을 계산해 놓고 래칫(holdEnd)을 그대로 적산하면 \
            표 테스트는 전부 초록인 채 결함만 되살아난다.
            """)
        XCTAssertEqual(occurrences(of: "holdEnd.timeIntervalSince(", in: body), 0,
                       "래칫 값이 여전히 직접 적산된다 — 묶은 끝점을 쓰지 않는다")
        XCTAssertEqual(occurrences(of: "holdEnd", in: body), 3, """
            코드에서 holdEnd가 3회(선언 1 + boundedEnd의 인자 레이블·인자 2)가 아니다. \
            래칫 값은 boundedEnd에 넘기는 것 말고는 소비되면 안 된다 — max(boundedHoldEnd, holdEnd) 같은 \
            형태가 들어오면 상한이 장식이 된다. 세는 대상은 주석을 뺀 코드 줄이므로, 이 계약을 고칠 때 \
            주석이 아니라 코드를 보라.
            """)
    }

    // MARK: - T5/T6 · '아직 수중'은 침묵이 아니라 능동 보고다

    func testTheInWaterEvidenceIsAPositiveSubmergedReportStampedByTheCMCallback() throws {
        let sensor = compact(try source("watch Watch App/DiveSensorManager.swift"))
        let stamp = "switch update.state { "
            + "case .submergedShallow, .submergedDeep, .approachingMaxDepth, .pastMaxDepth: "
            + "cmLastSubmergedReportAt = Date() "
            + "case .notSubmerged, .sensorDepthError, .unknown: break }"
        XCTAssertTrue(sensor.contains(stamp), """
            '아직 수중'의 증거가 CM의 **잠김 상태 능동 보고**에서 오지 않는다. \
            '출수 onset이 없다 + 스트림이 살아 있다'처럼 침묵으로 추론하면, 갑판의 .sensorDepthError나 \
            .unknown이 매 측정마다 '수중'으로 읽혀 증거 없음 예산이 사라지고 절대 상한까지 적재된다 \
            — 이 저장소의 계약은 '물 밖은 능동 증거, 침묵은 증거가 아니다'이고 그 반대편도 같다. \
            또한 이 값은 UI 틱이 아니라 CM 측정 콜백에서 찍혀야 한다(AOD·손목 내림으로 틱이 멈춰도 \
            구간이 줄지 않게).
            """)
    }

    func testTheExitOnsetIsExposedForTheHoldWithoutTheSurfaceTrackingGate() throws {
        let sensor = compact(try source("watch Watch App/DiveSensorManager.swift"))
        XCTAssertTrue(sensor.contains("var cmExitOnsetAt: Date? { exitOnsetAt }"), """
            hold가 쓸 출수 증거가 exitOnsetAt(물 접촉 신호가 닫는 자기종료 증거)에서 오지 않는다. \
            새 한 방향 래치를 만들면 hold 중 되잠수(duck-under)가 그것을 닫지 못해, 이후 구간의 로딩이 \
            통째로 사라진다.
            """)
    }

    // MARK: - T7 · 새 상한은 기존 래칫과 절대 상한을 **대체하지 않고 감싼다**

    func testTheRatchetLineAndTheAbsoluteCapSurvive() throws {
        let body = compact(try holdFinalizeCode())
        XCTAssertTrue(body.contains("let holdEnd = min(holdNow, max(vm.sensorLostHoldSubmergedUntil, holdAnchor))"),
                      "1 Hz 래칫이 사라졌다 — 증거 상한이 홀로 남으면 미래 시각·시계 역행 방어가 없다")
        XCTAssertTrue(body.contains("DiveThresholds.sensorLostHoldMaxCompensationSec"),
                      "절대 상한이 사라졌다 — 증거 상한과 다른 축이다(증거가 있어도 이 이상은 적재하지 않는다)")
    }

    // MARK: - T8 · hold 시작 시각은 **진입에서 한 번만** 찍는다

    /// 이 핀이 없으면 '매 틱 다시 찍기' 변형이 표 테스트를 전부 통과한 채 15분 예산을 무력화한다
    /// (기준점이 계속 now로 밀리므로 상한이 영원히 오지 않는다 — 증거 없는 hold가 다시 무제한이 된다).
    func testTheHoldStartTimestampHasExactlyOneWriter() throws {
        let controller = try source("watch Watch App/DiveSessionController.swift")
        let writes = controller.components(separatedBy: "sensorLostHoldStartedAt = ").count - 1
        XCTAssertEqual(writes, 1, """
            hold 시작 시각의 쓰기 지점이 \(writes)곳이다. 진입(sensorLostHoldActive = true) 한 곳이어야 한다 — \
            매 틱 다시 찍으면 '증거 없음 15분' 상한이 영원히 오지 않는다.
            """)
        XCTAssertTrue(controller.contains("private(set) var sensorLostHoldStartedAt: Date? = nil"),
                      "hold 시작 시각이 외부에서 쓰기 가능해졌다 — 컨트롤러 밖에서 밀면 같은 결과가 된다")
        // 진입 한 곳이 실제로 그 자리인지(플래그와 같은 문장 거리) — 다른 함수로 옮기면 진입 없이 찍힐 수 있다.
        let compactController = compact(controller)
        XCTAssertTrue(compactController.contains("sensorLostHoldActive = true"),
                      "hold 진입 지점을 찾지 못했다 — 이 테스트의 전제가 깨졌다")
        guard let entry = compactController.range(of: "sensorLostHoldActive = true"),
              let stamp = compactController.range(of: "sensorLostHoldStartedAt = Date()") else {
            return XCTFail("진입 또는 시작 시각 스탬프를 찾지 못했다")
        }
        XCTAssertLessThan(compactController.distance(from: entry.upperBound, to: stamp.lowerBound), 400,
                          "시작 시각 스탬프가 hold 진입에서 멀어졌다 — 진입하지 않고 찍히는 경로가 생길 수 있다")
    }

    /// 뷰가 hold 밖에서 기준점을 만들어 쓰지 않는지 — 컨트롤러 값을 그대로 넘겨야 한다.
    func testTheViewPassesTheControllerTimestampUnchanged() throws {
        let body = compact(try holdFinalizeCode())
        XCTAssertTrue(body.contains("holdStartedAt: sessionController.sensorLostHoldStartedAt"),
                      "뷰가 hold 시작 시각을 스스로 만든다 — 컨트롤러의 단일 쓰기 계약이 우회된다")
    }
}
