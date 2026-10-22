//
//  LogbookStatisticsIsolationTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §7) — 가져온 다이브는 **일반 로그북 통계에는 들어가고**, 비행금지·조직 부하·NDL·
//  감압·CNS 이월 같은 **안전 계산에는 절대 들어가지 않는다**(trusted import 개념 전까지).
//
//  증명의 네 층
//  1. 구조: 통계 입력 `LogbookStatSample`에는 시각·프로파일·기체·위치가 없다 — 안전 계산은 그것 없이 돌 수 없다.
//  2. 소스: 두 목록을 합치는 곳은 vm.logbookStatSamples 한 곳이고, 그것을 읽는 파일이 고정돼 있다. 안전 계산 파일과
//     워치 타깃 전체는 가져온 다이브 이름도, 통계 다리도 언급하지 않는다.
//  3. 동작: 가져온 다이브를 넣으면 통계는 바뀐다. 안전 쪽은 **프로덕션 진입점**을 직접 부른다 — 비행금지 판정
//     (vm.recentNoFlyUntil), 리포트 생성의 R(t) 입력(vm.logs·vm.reportEligibleLogs), 워치 수신 경로의 R(t) 입력
//     (persistedLogsForSurfaceInterval — 실제 저장소에 가져온 다이브 파일을 둔 채로)이 그대로다.
//  4. 인자 계약: R(t)·위젯 스냅숏·로그 상세 CNS의 프로덕션 호출부가 넘기는 인자를 고정한다.
//     (io 리뷰 3: 이전 판은 R(t)·위젯·CNS를 테스트가 직접 넣은 `vm.logs`/로그로 다시 계산해 비교했다 — 구성상 바뀔 수 없는
//     값이라 실패할 수 없었다. 그런 단언은 지우고 3·4층으로 바꿨다. 가장 큰 보증은 여전히 1·2층 — 타입 분리와 소스 검사다.)
//

import XCTest
@testable import DiveComputer

final class LogbookStatisticsIsolationTests: XCTestCase {

    // MARK: - Helpers

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func swiftFiles(in folder: String) throws -> [URL] {
        let dir = repoRoot().appendingPathComponent(folder)
        return try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// ImportedDiveLogTests.isolationToken과 같은 패턴 + 통계 다리(logbookStatSample·LogbookStatSample).
    private static let importedToken = #"\bImportedDive\w*\b|\bimportedLogs\w*\b|\bUDDFImport\w*\b"#
    private static let bridgeToken = #"\blogbookStatSamples?\b|\bLogbookStatSample\b"#

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    private func scuba(_ offsetHours: Double, depth: Double, avg: Double, minutes: Double, temp: Double?, sac: Double,
                       noFly: Date? = nil) -> DiveLog {
        var log = DiveLog(date: t0.addingTimeInterval(offsetHours * 3600), maxDepth: depth, avgDepth: avg,
                          duration: minutes * 60, avgSAC: sac, startBar: 200, endBar: 70,
                          tankConfig: TankConfig(tankType: .nitrox, volumeLiters: 12, startBar: 200, oxygenPercent: 32),
                          waterTempAvg: temp, noFlyUntil: noFly, diveMode: .scuba)
        log.routeSamples = [0, 60, Int(minutes * 60) - 60, Int(minutes * 60)].map {
            DiveRouteSample(t: $0, heading: 0, depth: $0 == 0 || $0 == Int(minutes * 60) ? 0 : depth, dx: 0, dy: 0, activity: 0)
        }
        return log
    }

    private func imported(_ offsetHours: Double, depth: Double, avg: Double?, minutes: Double, temp: Double?, gas: Bool) -> ImportedDiveLog {
        ImportedDiveLog(sourceName: "Subsurface Divelog", sourceFileName: "trip.uddf",
                        date: t0.addingTimeInterval(offsetHours * 3600), duration: minutes * 60, maxDepth: depth,
                        avgDepth: avg, waterTempAvg: temp, oxygenPercent: gas ? 36 : nil, tankVolumeLiters: gas ? 12 : nil,
                        startBar: gas ? 210 : nil, endBar: gas ? 50 : nil,
                        samples: [ImportedDiveSample(t: 0, depth: 0), ImportedDiveSample(t: minutes * 30, depth: depth),
                                  ImportedDiveSample(t: minutes * 60, depth: 0)])
    }

    // MARK: - 1. Structure

    func testStatSampleCarriesNoTimeProfileGasOrPosition() {
        let sample = scuba(0, depth: 18, avg: 11, minutes: 40, temp: 20, sac: 16).logbookStatSample
        let labels = Mirror(reflecting: sample).children.compactMap(\.label)
        XCTAssertEqual(labels, ["duration", "maxDepth", "avgDepth", "waterTempAvg", "sac", "countsAsScuba"],
                       "통계 입력에 시각·프로파일·기체·위치를 넣으면 안전 계산의 입력이 될 수 있다 — 넣기 전에 격리를 다시 검토하라")
    }

    func testImportedScubaEvidenceRule() {
        XCTAssertTrue(imported(0, depth: 30, avg: 15, minutes: 50, temp: 26, gas: true).hasScubaEvidence)
        XCTAssertFalse(imported(0, depth: 30, avg: 15, minutes: 2, temp: 26, gas: false).hasScubaEvidence,
                       "기체·탱크 증거가 없는 잠수(프리다이빙일 수 있다)를 스쿠버 수심 통계에 넣지 않는다")
        var tankOnly = imported(0, depth: 30, avg: nil, minutes: 50, temp: nil, gas: false)
        tankOnly.tankVolumeLiters = 12
        XCTAssertTrue(tankOnly.hasScubaEvidence)
        var pressureSample = imported(0, depth: 30, avg: nil, minutes: 50, temp: nil, gas: false)
        pressureSample.samples[1].pressure = 150
        XCTAssertTrue(pressureSample.hasScubaEvidence)
        XCTAssertNil(imported(0, depth: 30, avg: 15, minutes: 50, temp: 26, gas: true).logbookStatSample.sac,
                     "가져온 다이브의 SAC를 새로 계산하지 않는다")
    }

    /// [DiveLog] 경로가 표본 경로로 바뀐 뒤에도 종전 식과 같은 값 — 바뀐 규칙을 조용히 들이지 않았다.
    func testDiveLogStatisticsMatchTheOriginalFormulasOverEveryCombination() {
        let modes: [DiveMode?] = [.scuba, nil, .freedive]
        let sacs: [Double] = [0, DiveLogGasDisplay.unknownSACCeiling, DiveLogGasDisplay.unknownSACCeiling + 0.01, 17.3]
        let temps: [Double?] = [nil, 19.5]
        let depths: [(Double, Double)] = [(0, 0), (0.04, 0), (18.4, 11.2), (41, 0)]
        var pool: [DiveLog] = []
        for m in modes { for sac in sacs { for temp in temps { for d in depths {
            pool.append(DiveLog(date: t0, maxDepth: d.0, avgDepth: d.1, duration: 1800 + Double(pool.count), avgSAC: sac,
                                startBar: 200, endBar: 70, tankConfig: TankConfig(), waterTempAvg: temp, diveMode: m))
        } } } }
        // 여러 부분집합(앞에서 k개, 뒤에서 k개, 한 칸 건너)으로 비교.
        var subsets: [[DiveLog]] = [[]]
        for k in stride(from: 1, through: pool.count, by: 7) {
            subsets.append(Array(pool.prefix(k)))
            subsets.append(Array(pool.suffix(k)))
        }
        subsets.append(pool.enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
        for logs in subsets {
            let temps = logs.compactMap(\.waterTempAvg)
            let oldTemp: Double? = temps.isEmpty ? nil : temps.reduce(0, +) / Double(temps.count)
            let sacs = logs.filter { ($0.diveMode ?? .scuba) != .freedive }.map(\.avgSAC).filter { $0 > DiveLogGasDisplay.unknownSACCeiling }
            let oldSAC: Double? = sacs.isEmpty ? nil : sacs.reduce(0, +) / Double(sacs.count)
            let scubaMaxRaw = logs.filter { ($0.diveMode ?? .scuba) != .freedive }.map(\.maxDepth).max()
            let oldScubaMax: Double? = { guard let m = scubaMaxRaw, m > 0.05 else { return nil }; return m }()
            let scubaLogs = logs.filter { ($0.diveMode ?? .scuba) != .freedive }
            let oldSummaryMax = scubaLogs.map(\.maxDepth).max()
            let oldSummaryAvg: Double? = scubaLogs.isEmpty ? nil : scubaLogs.reduce(0.0) { $0 + $1.avgDepth } / Double(scubaLogs.count)
            let oldTotal = logs.reduce(0) { $0 + $1.duration }

            let samples = logs.map(\.logbookStatSample)
            XCTAssertEqual(DiveAggregateStats.averageWaterTempC(samples: samples), oldTemp)
            XCTAssertEqual(DiveAggregateStats.averageSAC(samples: samples), oldSAC)
            XCTAssertEqual(DiveAggregateStats.scubaMaxDepthM(samples: samples), oldScubaMax)
            XCTAssertEqual(DiveLogSummaryDepth.maxDepth(samples: samples), oldSummaryMax)
            XCTAssertEqual(DiveLogSummaryDepth.averageDepth(samples: samples), oldSummaryAvg)
            XCTAssertEqual(DiveAggregateStats.totalDiveTime(samples: samples), oldTotal)
        }
    }

    // MARK: - 2. Source

    func testOnlyTheStatisticsSurfacesReadTheBridge() throws {
        let bridge = try NSRegularExpression(pattern: Self.bridgeToken)
        let allowed: Set<String> = [
            "DiveAggregateStats.swift",                 // 정의와 [DiveLog] → 표본
            "ImportedDiveLog.swift",                    // 가져온 다이브 → 표본
            "iPhoneDiveViewModel+ImportedLogs.swift",   // 두 목록을 합치는 유일한 곳
            "iPhoneDiveViewModel.swift",                // totalDives·totalDiveTime 두 줄만(아래)
            "TodayView.swift", "DiveLogListView.swift", // 통계 카드·로그북 요약
        ]
        var seen: Set<String> = []
        for url in try swiftFiles(in: "DiveComputer") {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            guard bridge.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { continue }
            seen.insert(url.lastPathComponent)
            XCTAssertTrue(allowed.contains(url.lastPathComponent), "통계 다리가 통계 밖 파일에 닿았다: \(url.lastPathComponent)")
        }
        XCTAssertEqual(seen, allowed, "검사가 실제 파일을 보고 있는지(자기 확인)")
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let vmLines = vm.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { bridge.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        XCTAssertEqual(vmLines, ["DiveAggregateStats.totalDiveTime(samples: logbookStatSamples)", "logbookStatSamples.count"],
                       "뷰모델 본문에서 통계 다리를 읽는 곳은 총 시간·총 다이브 두 줄뿐")
        let ext = compact(try source("DiveComputer/iPhoneDiveViewModel+ImportedLogs.swift"))
        // io 리뷰 — 의도적 갱신: 가져온 다이브는 이 앱의 로그와 중복인 것을 뺀 뒤에 합친다(아래 행동 테스트).
        XCTAssertTrue(ext.contains("logs.map(\\.logbookStatSample)\n            + ImportedDiveMerge.excludingAppLogDuplicates(importedLogs, logs: logs).map(\\.logbookStatSample)"))
        XCTAssertFalse(ext.contains("importedLogs.map(\\.logbookStatSample)"), "중복을 거르지 않은 가져온 다이브를 통계에 넣는다")
    }

    /// 안전 계산 파일(비행금지·Live Activity·위젯 최소 대기·NDL 분석/R(t)·CNS/OTU·RDP 플래너·워치 연결)은 가져온 다이브도,
    /// 통계 다리도 모른다. 워치 타깃 전체도 마찬가지 — 조직·NDL·감압·CNS 이월은 워치에서만 계산된다.
    func testSafetyComputationsNeverSeeImportedDivesOrTheBridge() throws {
        let imported = try NSRegularExpression(pattern: Self.importedToken)
        let bridge = try NSRegularExpression(pattern: Self.bridgeToken)
        let safetyFiles = ["NoFlyEngine.swift", "NoFlyLiveActivityManager.swift", "SurfaceWidgetSync.swift",
                           "DiveAnalytics.swift", "LogOxygenExposure.swift", "OxygenToxicity.swift", "RDPTable.swift",
                           "DivePlannerView.swift", "WatchConnectivityManager.swift", "DiveReportPolicy.swift"]
        for name in safetyFiles {
            let text = compact(try source("DiveComputer/\(name)"))
            let range = NSRange(text.startIndex..., in: text)
            XCTAssertNil(imported.firstMatch(in: text, range: range), "\(name)이 가져온 다이브를 안다")
            XCTAssertNil(bridge.firstMatch(in: text, range: range), "\(name)이 통계 표본을 읽는다")
            XCTAssertFalse(text.contains("totalDives") && name != "WatchConnectivityManager.swift",
                           "\(name)이 로그북 통계 수(가져온 다이브 포함)를 읽는다")
        }
        let watchFiles = try swiftFiles(in: "watch Watch App")
        XCTAssertGreaterThan(watchFiles.count, 50, "워치 소스 폴더를 못 찾으면 검사가 아무것도 안 하고 통과한다")
        for url in watchFiles {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            let range = NSRange(text.startIndex..., in: text)
            XCTAssertNil(imported.firstMatch(in: text, range: range), "워치 \(url.lastPathComponent)가 가져온 다이브를 안다")
            XCTAssertNil(bridge.firstMatch(in: text, range: range), "워치 \(url.lastPathComponent)가 통계 표본을 안다")
        }
        // 가져온 다이브를 이 앱의 DiveLog로 바꾸는 길이 없다 — 있으면 logs를 읽는 모든 안전 경로가 받을 수 있다.
        for name in ["ImportedDiveLog.swift", "UDDFImporter.swift", "ImportedDiveCloudSync.swift", "iPhoneDiveViewModel+ImportedLogs.swift",
                     "ImportedDiveLogViews.swift", "DataExportView.swift"] {
            let text = compact(try source("DiveComputer/\(name)"))
            XCTAssertFalse(text.contains("DiveLog(date:"), "\(name)이 DiveLog를 만든다")
            XCTAssertFalse(text.contains("logs.append") || text.contains("logs.insert") || text.contains("addDiveLog("),
                           "\(name)이 이 앱의 로그 목록에 넣는다")
        }
    }

    // MARK: - 3. Behaviour

    func testImportedDivesCountInTheLogbookStatistics() throws {
        let vm = iPhoneDiveViewModel()
        vm.logs = [scuba(-48, depth: 18, avg: 11, minutes: 40, temp: 20, sac: 16),
                   {
                       var f = scuba(-47, depth: 32, avg: 0, minutes: 4, temp: 24, sac: 0)
                       f.diveMode = .freedive
                       return f
                   }()]
        let before = (dives: vm.totalDives, time: vm.totalDiveTime,
                      max: DiveAggregateStats.scubaMaxDepthM(samples: vm.logbookStatSamples))
        XCTAssertEqual(before.dives, 2)
        XCTAssertEqual(before.max, 18)

        vm.importedLogs = [imported(-24, depth: 30, avg: 15, minutes: 50, temp: 26, gas: true),
                           imported(-23, depth: 40, avg: nil, minutes: 2, temp: nil, gas: false)]
        let samples = vm.logbookStatSamples
        XCTAssertEqual(vm.totalDives, 4, "가져온 다이브도 총 다이브에 든다")
        XCTAssertEqual(vm.totalDiveTime, (40 + 4 + 50 + 2) * 60, "총 시간에도")
        XCTAssertEqual(DiveAggregateStats.scubaMaxDepthM(samples: samples), 30,
                       "스쿠버 증거가 있는 30 m는 들고, 증거 없는 40 m 잠수는 스쿠버로 세지 않는다")
        XCTAssertEqual(try XCTUnwrap(DiveAggregateStats.averageWaterTempC(samples: samples)), (20 + 24 + 26) / 3, accuracy: 1e-9)
        XCTAssertEqual(DiveAggregateStats.averageSAC(samples: samples), 16, "가져온 다이브에는 SAC가 없다")
        XCTAssertEqual(try XCTUnwrap(DiveLogSummaryDepth.averageDepth(samples: samples)), (11 + 15) / 2, accuracy: 1e-9,
                       "평균 수심을 모르는 가져온 다이브는 0으로 세지 않는다")
        XCTAssertEqual(vm.logs.count, 2, "가져온 다이브는 이 앱의 로그 목록에 들어가지 않는다")
    }

    /// 가져온 뒤에 같은 다이브가 이 앱의 로그로 들어와도(새 기기에서 UDDF를 먼저 열고 iCloud 복원이 뒤에 끝난 경우) 한 번만 센다.
    func testADiveThatReachesTheLogsAfterItWasImportedIsCountedOnce() throws {
        let vm = iPhoneDiveViewModel()
        let twin = imported(-30, depth: 24, avg: 14, minutes: 45, temp: 27, gas: true)
        let other = imported(-27, depth: 12, avg: 8, minutes: 50, temp: 28, gas: true)
        vm.importedLogs = [twin, other]
        XCTAssertEqual(vm.totalDives, 2, "복원 전: 가져온 두 다이브")

        // iCloud 복원이 같은 다이브를 이 앱의 로그로 가져온다 — 시작 40초·시간 1분 차이(두 기록의 기준이 다르다).
        var own = scuba(-30, depth: 23.8, avg: 13.6, minutes: 44, temp: 26, sac: 15)
        own.date = twin.date.addingTimeInterval(40)
        vm.logs = [own]
        XCTAssertEqual(vm.totalDives, 2, "같은 다이브를 두 번 세지 않는다(이 앱의 로그 1 + 다른 가져온 다이브 1)")
        XCTAssertEqual(vm.totalDiveTime, (44 + 50) * 60, "총 시간도 한 번만")
        let samples = vm.logbookStatSamples
        XCTAssertEqual(DiveAggregateStats.scubaMaxDepthM(samples: samples), 23.8, "중복 쪽은 이 앱의 로그 값이 남는다")
        XCTAssertEqual(try XCTUnwrap(DiveAggregateStats.averageWaterTempC(samples: samples)), (26 + 28) / 2, accuracy: 1e-9)
        XCTAssertEqual(vm.importedLogs.count, 2, "가져온 목록 자체는 바꾸지 않는다 — 지울지는 사용자가 정한다")

        // 같은 날 3분 간격의 짧은 잠수들은 서로 다른 다이브다(가져오기 병합과 같은 비례 허용 오차).
        var shortOwn = scuba(-20, depth: 8, avg: 5, minutes: 1, temp: nil, sac: 0)
        shortOwn.date = t0.addingTimeInterval(-20 * 3600)
        vm.logs = [shortOwn]
        vm.importedLogs = [ImportedDiveLog(date: shortOwn.date.addingTimeInterval(180), duration: 60, maxDepth: 9)]
        XCTAssertEqual(vm.totalDives, 2, "3분 떨어진 1분짜리 잠수는 중복이 아니다")
    }

    /// 통계의 중복 제거는 가져오기 병합의 판정(isDuplicate)과 같은 결과를 낸다 — 창으로 좁힌 탐색이 경계에서 빠뜨리지 않는다.
    func testStatisticsDeduplicationMatchesTheImportRuleExactly() {
        let offsets: [Double] = [-400, -181, -180, -179.5, -60, -31, -30, -29, 0, 29, 30, 31, 60, 179.5, 180, 181, 400]
        let durations: [Double] = [0, 60, 119, 120, 600, 719, 720, 2700, 5400]
        let base = t0
        // 이 앱의 로그: 정렬되지 않은 순서로(함수가 스스로 정렬해야 한다), 서로 2시간씩 떨어뜨린다.
        var logs: [DiveLog] = []
        for (k, d) in durations.enumerated().reversed() {
            logs.append(DiveLog(date: base.addingTimeInterval(Double(k) * 7200), maxDepth: 18, avgDepth: 10, duration: d,
                                avgSAC: 0, startBar: 200, endBar: 70, tankConfig: TankConfig(), diveMode: .scuba))
        }
        var candidates: [ImportedDiveLog] = []
        for k in durations.indices { for off in offsets { for d in durations {
            candidates.append(ImportedDiveLog(date: base.addingTimeInterval(Double(k) * 7200 + off), duration: d, maxDepth: 18))
        } } }
        let expected = candidates.filter { c in
            !logs.contains { ImportedDiveDuplicateDetector.isDuplicate(startA: c.date, durationA: c.duration,
                                                                       startB: $0.date, durationB: $0.duration) }
        }
        let actual = ImportedDiveMerge.excludingAppLogDuplicates(candidates, logs: logs)
        XCTAssertEqual(actual.map(\.id), expected.map(\.id))
        XCTAssertLessThan(actual.count, candidates.count, "자기 확인 — 격자에 중복이 있다")
        XCTAssertGreaterThan(actual.count, 0, "자기 확인 — 격자에 중복이 아닌 것도 있다")
        XCTAssertEqual(ImportedDiveMerge.excludingAppLogDuplicates(candidates, logs: []).map(\.id), candidates.map(\.id))
    }

    /// 뷰모델의 안전 진입점 — 비행금지 판정과 리포트 생성(R(t))이 읽는 목록. 테스트가 계산을 흉내 내지 않고 뷰모델의 값을 읽는다.
    func testSafetyEntryPointsOnTheViewModelIgnoreImportedDives() throws {
        let vm = iPhoneDiveViewModel()
        let ownNoFly = t0.addingTimeInterval(-10 * 3600)
        let own = scuba(-30, depth: 18, avg: 11, minutes: 40, temp: 20, sac: 16, noFly: ownNoFly)
        vm.logs = [own]
        let before = (noFly: vm.recentNoFlyUntil, logs: vm.logs.map(\.id),
                      reportInput: vm.reportEligibleLogs.map(\.id), analyzable: vm.analyzableLogs.map(\.id))
        XCTAssertEqual(before.noFly, ownNoFly, "자기 확인 — 비행금지 판정이 이 앱의 로그를 읽는다")
        XCTAssertEqual(before.reportInput, [own.id], "자기 확인 — 리포트 생성 입력에 이 앱의 로그가 있다")

        // 다음 다이브 40분 전에 끝난 깊은 가져온 다이브 — 안전 경로에 들어가면 R(t)·최소 대기·마지막 다이브가 모두 바뀐다.
        vm.importedLogs = [imported(-1.5, depth: 38, avg: 25, minutes: 50, temp: 18, gas: true)]
        XCTAssertEqual(vm.totalDives, 2, "통계에는 들었다(전제)")
        XCTAssertEqual(vm.recentNoFlyUntil, before.noFly, "비행금지 판정은 가져온 다이브를 보지 않는다")
        XCTAssertEqual(vm.logs.map(\.id), before.logs, "한 건 리포트의 R(t)(surfaceIntervalHours(logs: self.logs))와 위젯 입력")
        XCTAssertEqual(vm.reportEligibleLogs.map(\.id), before.reportInput, "일괄 리포트의 R(t) 입력")
        XCTAssertEqual(vm.analyzableLogs.map(\.id), before.analyzable)
    }

    /// 워치 수신 경로의 R(t)는 `logs`에 접근하지 못해 저장소를 직접 읽는다 — 실제 저장소(테스트 호스트의 Application Support)에
    /// 가져온 다이브 파일이 있어도 그 읽기가 가져온 다이브를 내놓지 않는다. 기존 파일은 끝나면 그대로 되돌린다.
    func testWatchReceiveSurfaceIntervalReaderIgnoresTheImportedStore() throws {
        let url = try XCTUnwrap(ImportedDiveLogStore.fileURL())
        let saved = try? Data(contentsOf: url)
        addTeardownBlock {
            if let saved { try? saved.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
        }
        let before = iPhoneDiveViewModel.persistedLogsForSurfaceInterval()
        let dive = imported(-0.7, depth: 38, avg: 25, minutes: 30, temp: 18, gas: true)
        try JSONEncoder().encode([dive]).write(to: url, options: .atomic)
        XCTAssertEqual(ImportedDiveLogStore.load(from: url.deletingLastPathComponent()), .loaded([dive]),
                       "자기 확인 — 실제 저장소에 가져온 다이브가 있다")

        let after = iPhoneDiveViewModel.persistedLogsForSurfaceInterval()
        XCTAssertEqual(after.map(\.id), before.map(\.id), "워치 수신 R(t)의 입력이 가져온 다이브로 바뀌었다")
        XCTAssertFalse(after.contains { abs($0.date.timeIntervalSince(dive.date)) < 1 && $0.duration == dive.duration },
                       "가져온 다이브가 이 앱의 로그 모양으로 섞여 들어왔다")
    }

    /// 인자 계약 — R(t)·위젯 스냅숏·로그 상세 CNS의 호출부가 넘기는 목록. 가져온 다이브를 섞은 목록을 새로 만들어 넘기면
    /// (스캔한 안전 파일 밖에서라도) 여기서 걸린다.
    func testSafetyCallSitesPassOnlyTheAppsOwnLogs() throws {
        /// `name(` 호출마다 괄호 안 인자 문자열(정의는 뺀다).
        func calls(_ name: String, in text: String) -> [String] {
            var out: [String] = []
            var rest = text[...]
            while let r = rest.range(of: name + "(") {
                let before = rest[..<r.lowerBound]
                var depth = 1
                var i = r.upperBound
                while i < rest.endIndex, depth > 0 {
                    if rest[i] == "(" { depth += 1 } else if rest[i] == ")" { depth -= 1 }
                    i = rest.index(after: i)
                }
                if !before.hasSuffix("func ") { out.append(String(rest[r.upperBound..<rest.index(before: i)])) }
                rest = rest[i...]
            }
            return out
        }
        func logsArgument(_ args: String) -> String? {
            guard let r = args.range(of: "logs:") else { return nil }
            return args[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var surfaceInterval: [String] = []
        var oxygen: [String] = []
        for url in try swiftFiles(in: "DiveComputer") {
            let text = compact(try String(contentsOf: url, encoding: .utf8))
            for args in calls("surfaceIntervalHours", in: text) where args.contains("before") {
                surfaceInterval.append("\(url.lastPathComponent): \(logsArgument(args) ?? "?")")
            }
            for args in calls("LogOxygenExposure.resolve", in: text) {
                oxygen.append(args.trimmingCharacters(in: .whitespaces))
            }
        }
        XCTAssertEqual(surfaceInterval.sorted(), [
            "WatchConnectivityManager.swift: iPhoneDiveViewModel.persistedLogsForSurfaceInterval()",
            "iPhoneDiveViewModel.swift: logs",
            "iPhoneDiveViewModel.swift: self.logs",
        ], "R(t) 호출부가 이 앱의 로그 말고 다른 목록을 넘긴다")
        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let batch = try XCTUnwrap(vm.range(of: "func generateMissingReports() {"))
        XCTAssertTrue(String(vm[batch.upperBound...].prefix(1800)).contains("let logs = Array(self.reportEligibleLogs.reversed())"),
                      "일괄 리포트의 `logs`가 리포트 대상 로그(위 동작 테스트의 reportEligibleLogs)가 아니다")

        XCTAssertFalse(oxygen.isEmpty, "자기 확인 — CNS 호출부를 찾았다")
        XCTAssertEqual(Set(oxygen), ["log"], "CNS 판정은 로그 한 건만 받는다 — 이월 입력을 새로 넘기면 다시 검토하라")
        let o2 = compact(try source("DiveComputer/LogOxygenExposure.swift"))
        XCTAssertTrue(o2.contains("static func resolve(_ log: DiveLog) -> Resolved? {"))
        for hidden in ["iPhoneDiveViewModel", ".shared", "UserDefaults"] {
            XCTAssertFalse(o2.contains(hidden), "CNS 판정이 공유 상태(\(hidden))를 읽는다 — 가져온 다이브가 이월로 들어갈 길")
        }

        let widget = compact(try source("DiveComputer/SurfaceWidgetSync.swift"))
        XCTAssertEqual(calls("publish", in: widget).compactMap(logsArgument).map { $0.components(separatedBy: ",").first ?? $0 },
                       ["viewModel.logs"], "위젯 스냅숏의 입력은 이 앱의 로그만")
        XCTAssertEqual(calls("makeSnapshot", in: widget).compactMap(logsArgument).map { $0.components(separatedBy: ",").first ?? $0 },
                       ["logs"])
    }
}
