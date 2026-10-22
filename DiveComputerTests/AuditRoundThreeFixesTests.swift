//
//  AuditRoundThreeFixesTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 3라운드 확정분 — 아이폰) — 각 테스트 이름이 무엇을 막는지 말한다.
//
//   · R(t)는 **실제 표층 휴식**에서 온다. 기본값 24는 '반복 다이빙 아님' 센티널이지 계산값이 아니다.
//   · 플래너 '이전 다이빙 수심'도 표시 단위로 스텝을 밟는다 — 피트 사용자가 60 ft에 착지해야 한다.
//   · 필요 가스량은 그리는 프로파일의 평균 수심에서 적분하고, 예비는 한 번만 센다.
//   · 사진 앱 저장 실패는 경고 채널이다 — 편집본은 이미 저장돼 있으므로 '실패'로 읽히면 안 된다.
//

import XCTest
@testable import DiveComputer

final class AuditRoundThreeFixesTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// #filePath는 **헬퍼의 기본 인자**로만 받는다 — test 메서드에 달면 XCTest가 발견하지 못해
    /// 그 테스트가 조용히 실행되지 않는다(통과 목록에도 나타나지 않는다).
    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func scubaLog(start: Date, minutes: Double, mode: DiveMode = .scuba) -> DiveLog {
        DiveLog(id: UUID(), date: start, maxDepth: 25, avgDepth: 16,
                duration: minutes * 60, avgSAC: 17, startBar: 200, endBar: 60,
                tankConfig: TankConfig(), diveMode: mode, modifiedDate: start)
    }

    // MARK: - R(t) — 반복 다이빙 인자가 실제 표층 휴식에서 온다

    /// 결함의 본질: 세 호출부가 인자를 생략 → 기본값 24 → `guard surfaceIntervalHours < 24`가
    /// **항상** 0을 돌려줬다. 즉 사용자가 볼 수 있는 리포트 중 R(t)가 0이 아닌 것이 없었다.
    func testSentinelMatchesTheGuardInsideTheEngine() {
        XCTAssertEqual(DiveAnalysisEngine.noRepetitiveSurfaceIntervalHours, 24.0,
                       "센티널이 computeRepetitiveFactor의 guard(24)와 어긋나면 경계에서 거동이 갈린다")
    }

    func testNoPriorDiveMeansNotRepetitive() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: []), 24.0)
    }

    func testSurfaceIntervalIsMeasuredFromThePreviousDiveEnd() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        // 2시간 전에 시작해 40분간 지속 → 종료는 80분 전 → SI = 1.333h
        let prior = scubaLog(start: now.addingTimeInterval(-2 * 3600), minutes: 40)
        let si = DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [prior])
        XCTAssertEqual(si, 80.0 / 60.0, accuracy: 0.001,
                       """
                       표층 휴식이 '직전 다이브 **종료**부터'가 아니다. 시작 시각에서 재면 잠수 시간만큼 \
                       과대해져 R(t)가 낮게(= 덜 보수적으로) 나온다.
                       """)
        XCTAssertLessThan(si, 24.0, "센티널 미만이어야 R(t)가 0이 아니게 된다 — 이 결함의 핵심")
    }

    /// 프리다이브 세션은 스쿠버 감압 모델의 반복 인자 대상이 아니다.
    func testFreediveHistoryIsNotScubaRepetitiveHistory() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let free = scubaLog(start: now.addingTimeInterval(-3600), minutes: 20, mode: .freedive)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [free]), 24.0,
                       "프리다이브 세션이 스쿠버 반복 다이빙 이력으로 잡힌다")
    }

    /// 아직 끝나지 않은/미래의 로그는 '직전'이 아니다 — 음수 SI는 R(t)를 100으로 포화시킨다.
    func testDivesEndingAfterThisOneAreIgnored() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let later = scubaLog(start: now.addingTimeInterval(600), minutes: 30)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [later]), 24.0)

        // ⚠️ 위 단언만으로는 `end <= diveDate` 필터를 제거해도 통과한다 — 미래 로그 하나뿐이면
        //   음수 SI를 뒤의 `hours >= 0` 가드가 잡아 똑같이 24를 돌려주기 때문이다(뮤테이션 생존 확인).
        //   진짜 위험은 **미래 로그가 실제 직전 다이브를 가리는** 경우다: priorEnds.max()가 미래를
        //   고르면 음수가 되고, 실재하는 1.33 h 간격이 센티널 24로 뭉개져 R(t)가 다시 0이 된다(비보수).
        let realPrior = scubaLog(start: now.addingTimeInterval(-2 * 3600), minutes: 40)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [later, realPrior]),
                       80.0 / 60.0, accuracy: 0.001,
                       "미래(진행 중) 로그가 실제 직전 다이브를 가린다 — 반복 다이빙 인자가 통째로 사라진다")
    }

    func testTheMostRecentPriorDiveWins() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let old = scubaLog(start: now.addingTimeInterval(-10 * 3600), minutes: 40)
        let recent = scubaLog(start: now.addingTimeInterval(-2 * 3600), minutes: 40)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [old, recent]),
                       80.0 / 60.0, accuracy: 0.001, "가장 최근 종료가 아니라 다른 로그를 골랐다")
    }

    func testLongIntervalsClampToTheSentinel() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let old = scubaLog(start: now.addingTimeInterval(-40 * 3600), minutes: 40)
        XCTAssertEqual(DiveAnalysisEngine.surfaceIntervalHours(before: now, logs: [old]), 24.0,
                       "24h를 넘는 SI가 그대로 넘어가면 엔진 guard 밖 값이 흘러든다")
    }

    /// 순수 함수가 옳아도 **호출부가 넘기지 않으면** 결함은 그대로다 — 배선을 따로 고정한다.
    func testAllProductionCallSitesPassASurfaceInterval() throws {
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let wc = compact(try source("DiveComputer/WatchConnectivityManager.swift"))

        XCTAssertTrue(vm.contains("let surfaceIntervalHours = DiveAnalysisEngine.surfaceIntervalHours(before: log.date, logs: self.logs)"),
                      "단건 생성이 표층 휴식을 캡처하지 않는다")
        XCTAssertTrue(vm.contains("surfaceIntervalHours: surfaceIntervalHours)"), "단건 생성이 인자를 넘기지 않는다")
        XCTAssertTrue(vm.contains("surfaceIntervalHours: DiveAnalysisEngine.surfaceIntervalHours(before: log.date, logs: logs))"),
                      "일괄 생성이 인자를 넘기지 않는다")
        XCTAssertTrue(wc.contains("logs: iPhoneDiveViewModel.persistedLogsForSurfaceInterval())"),
                      """
                      워치 수신 경로가 영속 로그를 읽지 않는다. 빈 배열을 넘기면 SI가 항상 센티널 24가 \
                      되어 인자를 넘기는 형태만 남고 R(t)는 여전히 0이다 — 배선만 흉내 낸 상태다.
                      """)
        XCTAssertTrue(wc.contains("surfaceIntervalHours: si)"),
                      """
                      워치 수신 경로가 인자를 넘기지 않는다 — 이 경로가 자동 생성이라 사용자가 보는 \
                      리포트의 대부분이 여기서 만들어진다. 여기가 빠지면 R(t)는 사실상 계속 0이다.
                      """)

        XCTAssertFalse(vm.contains("engine.analyze(samples: samples, diveDate: logDate)"),
                       "인자 없는 호출 형태가 돌아왔다(기본값 24 → R(t) 항상 0)")
        XCTAssertFalse(wc.contains("engine.analyze(samples: samples, diveDate: diveDate)"),
                       "인자 없는 호출 형태가 돌아왔다(기본값 24 → R(t) 항상 0)")
    }

    // MARK: - 플래너 '이전 다이빙 수심' 슬라이더

    func testPreviousDepthSliderStepsInDisplayUnits() throws {
        let src = compact(try source("DiveComputer/DivePlannerView.swift"))
        XCTAssertTrue(src.contains("value: previousDepthInDisplayUnit, range: viewModel.settings.depthUnit == .feet ? 17...137 : 5...42, step: 1)"),
                      "이전 다이빙 수심 슬라이더가 표시 단위로 움직이지 않는다")
        XCTAssertFalse(src.contains("value: $previousDepth, range: 5...42, step: 1)"),
                       "미터 저장값에 직접 묶인 형태가 돌아왔다 — 피트 사용자가 정수 피트에 착지할 수 없다")
        XCTAssertTrue(src.contains("private var previousDepthInDisplayUnit: Binding<Double>"),
                      "표시 단위 바인딩이 없다")
    }

    /// 회귀 재현: 미터 스텝으로는 60 ft에 **어떤 값으로도** 도달할 수 없었다(18 m = 59, 19 m = 62).
    /// RDP 조회는 '같거나 다음 큰 값'이라, 60 ft를 59 ft로 넣으면 18 m 열이 잡혀 RNT가 줄고
    /// 조정 NDL이 늘어난다 — 덜 보수적인 방향의 입력 오차다.
    func testSixtyFeetWasUnreachableOnMetricStepsAndIsReachableNow() {
        let reachableOnMetricSteps = (5...42).contains { m in
            Int(UnitConversion.depthInFeet(fromMeters: Double(m)).rounded()) == 60
        }
        XCTAssertFalse(reachableOnMetricSteps,
                       "미터 스텝으로 60 ft에 도달할 수 있다면 이 회귀 서술을 다시 검토해야 한다")

        XCTAssertTrue((17.0...137.0).contains(60.0), "피트 범위가 60 ft를 담지 못한다")
        let meters = UnitConversion.depthInMeters(fromFeet: 60)
        XCTAssertTrue((5.0...42.0).contains(meters),
                      "60 ft(\(meters) m)가 RDP 표 범위를 벗어난다 — 범위 상·하한을 다시 맞춰야 한다")
    }

    // MARK: - 플래너 필요 가스량 / 탱크 부족 경고

    /// 화면이 그리는 프로파일(하강 → 바텀 → 상승 + 5 m 3분)의 시간가중 평균 수심 — 소스와 1:1.
    private func averageDepth(_ d: Double, _ t: Double) -> Double {
        let descentTime = d / 18.0, ascentTime = d / 9.0 + 3.0
        var pts: [(Double, Double)] = (0...5).map { i in
            let p = Double(i) / 5.0
            return (p * descentTime, p * d)
        }
        pts += [(descentTime, d), (descentTime + t, d)]
        let s = descentTime + t
        let raw: [(Double, Double)] = [(s, d), (s + (d - 5) / 9.0, 5), (s + (d - 5) / 9.0 + 3, 5), (s + ascentTime, 0)]
        for p in raw where pts.last?.0 != p.0 { pts.append(p) }
        var area = 0.0
        for (a, b) in zip(pts, pts.dropFirst()) where b.0 > a.0 {
            area += (a.1 + b.1) / 2.0 * (b.0 - a.0)
        }
        return area / (pts[pts.count - 1].0 - pts[0].0)
    }

    private func plannedGas(_ d: Double, _ t: Double, sac: Double = 15) -> Double {
        sac * ((averageDepth(d, t) / 10.0) + 1.0) * (t + d / 18.0 + (d / 9.0 + 3.0))
    }

    private func legacyGas(_ d: Double, _ t: Double, sac: Double = 15) -> Double {
        sac * ((d / 10.0) + 1.0) * (t + d / 18.0 + (d / 9.0 + 3.0)) * 1.5
    }

    func testRequiredAirIntegratesTheAverageDepthAndCountsReserveOnce() throws {
        let src = compact(try source("DiveComputer/DivePlannerView.swift"))
        XCTAssertTrue(src.contains("let ambientPressure = (averageDepth / 10.0) + 1.0"),
                      "필요 가스량이 평균 수심에서 적분되지 않는다 — 같은 화면의 '평균 수심' 행과 서로를 부정한다")
        XCTAssertFalse(src.contains("return sac * ambientPressure * totalTime * 1.5"),
                       "예비 계수 ×1.5가 돌아왔다 — 임계(80 %)와 이중으로 세어 평범한 계획에서 경고가 뜬다")
        XCTAssertTrue(src.contains("return sac * ambientPressure * totalTime"), "가스량 산식이 사라졌다")
    }

    /// 기본 화면(앱을 처음 열었을 때: 18 m / 40분, 기본 탱크 12 L·200 bar, SAC 15)에서 경고가 뜨면 안 된다.
    /// 실제로는 47 bar를 남기고 나오는 교과서적 다이브다.
    func testTheDefaultPlanNoLongerTripsTheTankWarning() {
        let usable = 12.0 * 200.0 * 0.8
        XCTAssertGreaterThan(legacyGas(18, 40), usable,
                             "종전 산식이 기본 화면에서 경고를 내지 않았다면 이 회귀 서술을 다시 검토해야 한다")
        XCTAssertLessThan(plannedGas(18, 40), usable,
                          "기본 화면에서 여전히 '탱크 용량 부족'이 뜬다 — cry-wolf가 그대로다")
    }

    /// 반대 방향(누락 경고 금지): 예비 20 %를 실제로 못 남기는 계획은 여전히 경고해야 한다.
    func testGenuinelyInsufficientPlansStillWarn() {
        XCTAssertGreaterThan(plannedGas(18, 50), 11.0 * 200.0 * 0.8, "11 L/200 bar · 18 m/50분은 실제로 부족하다")
        XCTAssertGreaterThan(plannedGas(25, 40), 12.0 * 200.0 * 0.8, "12 L/200 bar · 25 m/40분은 실제로 부족하다")
    }

    /// 표시값이 계획 소모량이 된 이상 라벨이 '예비 포함'이라고 말하면 안 된다.
    func testTheLabelNoLongerClaimsTheReserveIsIncluded() throws {
        let root = repoRoot().appendingPathComponent("DiveComputer")
        let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                       "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
        for loc in locales {
            let s = try String(contentsOf: root.appendingPathComponent("\(loc).lproj/Localizable.strings"),
                               encoding: .utf8)
            XCTAssertTrue(s.contains("\"planner.required_air\""), "\(loc)에 planner.required_air가 없다")
        }
        let en = try String(contentsOf: root.appendingPathComponent("en.lproj/Localizable.strings"), encoding: .utf8)
        XCTAssertFalse(en.contains("\"planner.required_air\" = \"Gas Needed (incl. reserve)\";"),
                       "영어 라벨이 여전히 '예비 포함'이라고 말한다 — 표시값은 계획 소모량이다")
        let ko = try String(contentsOf: root.appendingPathComponent("ko.lproj/Localizable.strings"), encoding: .utf8)
        XCTAssertFalse(ko.contains("예비 포함"), "한국어 라벨이 여전히 '예비 포함'이라고 말한다")
    }

    // MARK: - 사진 앱 저장 실패는 경고 채널

    func testPhotoSaveFailureUsesTheWarningChannelNotTheErrorChannel() throws {
        let src = try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift")
        guard let a = src.range(of: "private func saveToPhotoLibrary(_ image: UIImage) async {"),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else {
            return XCTFail("saveToPhotoLibrary를 찾지 못했다")
        }
        let body = String(src[a.upperBound..<e.lowerBound])
        XCTAssertFalse(body.contains("errorMessage"),
                       """
                       사진 저장 실패가 여전히 errorMessage다. 이 함수가 불릴 때 편집본은 이미 앱에 \
                       저장돼 있어, 오류 알럿이 뜨고 성공 배너가 억제되면 사용자는 내보내기 자체가 \
                       실패했다고 읽고 같은 4K 렌더를 반복한다(갤러리에는 편집본이 있다 — 화면끼리 모순).
                       """)
        XCTAssertEqual(body.components(separatedBy: "appendWarning(").count - 1, 3,
                       "권한 거부 2곳 + catch 1곳 = 3곳 모두 경고 채널이어야 한다")
    }

    func testWarningsAreAppendedSoTheUpscaleNoticeIsNotSwallowed() throws {
        let src = compact(try source("DiveComputer/PhotoEditor/PhotoEditorViewModel.swift"))
        XCTAssertTrue(src.contains("warningMessage = existing + \"\\n\" + text"),
                      """
                      경고를 덮어쓴다 — 업스케일 강등 경고와 사진 권한 경고가 같은 내보내기에서 함께 \
                      날 수 있고, 뒤엣것이 앞엣것을 지우면 '해상도가 낮아졌다'가 전달되지 않는다.
                      """)
    }
}
