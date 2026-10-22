//
//  Audit21G3aiosviewmodelTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검) — G3a (iPhoneDiveViewModel)
//
//  #0  다이브가 0개인 사용자는 앱을 열 때마다 'iCloud와 동기화 중 / 다이브 기록을 가져오는 중' 차단 오버레이를 봤다.
//      판정이 `logs.isEmpty && diveReports.isEmpty` 하나였고 계정 재시도 루프(2 s + 5 s)·30초 throttle보다 **앞**에서
//      켜졌기 때문이다 — 백업이 꺼져 있거나 iCloud에 로그인하지 않았으면 약 7초 동안 앱 전체가 막혔다.
//      이제 계정 확인·throttle·동시 호출 가드를 지난 뒤, 이 설치·로그인에서 첫 동기화가 끝나기 전에만 뜬다.
//  #2  iCloud 백업이 꺼져 있거나 쓸 수 없는데도 Today가 iCloud 활동을 주장했다: 새 다이브마다 '백업 중' HUD,
//      끈 뒤에도 남는 SYNCED·SYNC FAILED, 동기화 호출이 조용히 건너뛰어졌는데 .succeeded로 승격.
//  #41 편집에서 적은 SPG 압력이 PersonalBaseline에 한 번도 들어가지 않았다 — 학습 경로가 리포트 도착 시점 하나였고,
//      실측 리포트는 다이버가 압력을 적기 **전**에 만들어진다. 그래서 리포트의 SAC 추정은 언제나 모집단 기본값이었다.
//  그룹 메모: 저장소에서 읽은 리포트를 다이브 날짜 내림차순으로 정규화한다(옛 저장본은 도착순).
//

import XCTest
@testable import DiveComputer

@MainActor
final class Audit21G3aiosviewmodelTests: XCTestCase {

    private typealias VM = iPhoneDiveViewModel

    // MARK: - #0 복원 오버레이

    /// 네 입력 16조합 전부 — 복원이 그럴듯할 때(비었음 + 백업 켜짐 + iCloud 가용 + 첫 동기화 전)만 뜬다.
    func test0a_restoreOverlayOnlyWhenARestoreIsPlausible() {
        for empty in [false, true] {
            for backup in [false, true] {
                for available in [false, true] {
                    for completed in [false, true] {
                        let shown = VM.restoreOverlayApplies(localIsEmpty: empty, backupEnabled: backup,
                                                             iCloudAvailable: available, firstSyncCompleted: completed)
                        XCTAssertEqual(shown, empty && backup && available && !completed,
                                       "empty=\(empty) backup=\(backup) available=\(available) completed=\(completed)")
                    }
                }
            }
        }
        // 결함의 핵심 두 경우를 이름으로 고정한다.
        XCTAssertFalse(VM.restoreOverlayApplies(localIsEmpty: true, backupEnabled: false,
                                                iCloudAvailable: false, firstSyncCompleted: false),
                       "백업이 꺼진 신규 사용자 — 가져올 것이 없는데 앱 전체를 막았다")
        XCTAssertFalse(VM.restoreOverlayApplies(localIsEmpty: true, backupEnabled: true,
                                                iCloudAvailable: true, firstSyncCompleted: true),
                       "이미 동기화를 마친 0-다이브 사용자 — 포그라운드마다 '다이브 기록을 가져오는 중'이 떴다")
    }

    /// 배선: 오버레이는 계정 루프·동시 호출 가드·throttle을 **모두 지난 뒤**에만 켜진다.
    func test0b_overlayIsRaisedOnlyAfterTheAccountLoopAndTheThrottle() throws {
        let body = try functionBody("func prepareCloudSync(force: Bool = false) async {",
                                    until: "func restoreDiveLogsFromCloud(")
        let loop = try position(of: "while attempts < maxAttempts {", in: body)
        let concurrent = try position(of: "guard !isPreparingCloudSync else { return }", in: body)
        let throttle = try position(of: "Date().timeIntervalSince(last) < 30 {", in: body)
        let acquire = try position(of: "isPreparingCloudSync = true", in: body)
        let raise = try position(of: "isRestoringFromiCloud = true", in: body)
        XCTAssertLessThan(loop, raise, "계정 재시도 루프(최대 7초) 동안 오버레이가 떠 있다")
        XCTAssertLessThan(concurrent, raise, "다른 호출이 동기화 중인데 오버레이를 켠다")
        XCTAssertLessThan(throttle, raise, "30초 throttle로 곧바로 return하는 재진입이 오버레이를 번쩍인다")
        XCTAssertLessThan(acquire, raise, "오버레이의 주인이 fullSync를 수행하는 호출이 아니다")
        XCTAssertEqual(body.components(separatedBy: "isRestoringFromiCloud = true").count - 1, 1)

        XCTAssertTrue(body.contains("if Self.restoreOverlayApplies("), "판정이 순수 함수를 거치지 않는다")
        XCTAssertTrue(body.contains("firstSyncCompleted: UserDefaults.standard.bool(forKey: \"cloudKitMigrationComplete\")"),
                      "첫 동기화 완료 표지를 보지 않는다 — 다이브 0개 사용자에게 매번 뜬다")
        XCTAssertFalse(body.contains("if isFreshDevice && !isPreparingCloudSync {"), "옛 판정이 남아 있다")
        XCTAssertFalse(body.contains("if isFreshDevice {"), "완료 문구가 오버레이 소유와 무관하게 쓰인다")
        XCTAssertTrue(body.contains("if ownsRestoreOverlay { restoreProgressMessage = String(format: \"restore.cloud_complete_format\""))
        // 전제: 성공 사이클이 그 표지를 세운다(세우지 않으면 오버레이가 영영 안 사라지는 게 아니라 매번 뜬다).
        XCTAssertTrue(body.contains("UserDefaults.standard.set(true, forKey: \"cloudKitMigrationComplete\")"))
    }

    // MARK: - #2 백업 꺼짐·iCloud 미가용에서의 표시

    func test2a_backupHUDOnlyWhenTheUploadActuallyRuns() {
        for requested in [false, true] {
            for backup in [false, true] {
                for available in [false, true] {
                    for upload in [false, true] {
                        XCTAssertEqual(VM.backupHUDApplies(requested: requested, backupEnabled: backup,
                                                           iCloudAvailable: available, logUploadWillRun: upload),
                                       requested && backup && available && upload,
                                       "requested=\(requested) backup=\(backup) available=\(available) upload=\(upload)")
                    }
                }
            }
        }
    }

    func test2b_statusWhenTheCloudIsUnreachable() {
        let msg = "account"
        let states: [VM.CloudSyncStatus] = [.idle, .syncing, .succeeded, .offline("o"), .failed("f")]
        for current in states {
            for available in [false, true] {
                XCTAssertEqual(VM.cloudSyncStatusWhenUnreachable(current, backupEnabled: false,
                                                                 iCloudAvailable: available, accountMessage: msg),
                               .idle, "백업이 꺼졌으면 '로컬 전용' — \(current)가 남으면 안 된다")
            }
            XCTAssertEqual(VM.cloudSyncStatusWhenUnreachable(current, backupEnabled: true,
                                                             iCloudAvailable: true, accountMessage: msg),
                           current, "닿을 수 있으면 상태를 건드리지 않는다")
        }
        XCTAssertEqual(VM.cloudSyncStatusWhenUnreachable(.succeeded, backupEnabled: true,
                                                         iCloudAvailable: false, accountMessage: msg),
                       .failed(msg), "iCloud가 사라졌는데 '동기화됨'이 남는다")
        for current in [VM.CloudSyncStatus.idle, .syncing, .offline("o"), .failed("f")] {
            XCTAssertEqual(VM.cloudSyncStatusWhenUnreachable(current, backupEnabled: true,
                                                             iCloudAvailable: false, accountMessage: msg),
                           current, "더 구체적인 사유(\(current))를 덮지 않는다")
        }
    }

    /// 배선: saveLogs 디바운스는 백업이 꺼져 있으면 HUD도 업로드도 승격도 없이 '로컬 전용'으로 끝난다.
    func test2c_saveLogsDebounceHonoursTheBackupSwitch() throws {
        let body = try functionBody("func saveLogs(showSyncOverlay: Bool = false, allowEmpty: Bool = false) {",
                                    until: "func loadLogs() {")
        let backupGuard = try position(of: "guard backupOn else {", in: body)
        XCTAssertLessThan(backupGuard, try position(of: "isCloudSyncing = true", in: body),
                          "백업이 꺼져 있어도 HUD가 먼저 뜬다")
        XCTAssertLessThan(backupGuard, try position(of: "syncDiveLogsThrowing(logSnapshot)", in: body))
        XCTAssertLessThan(backupGuard, try position(of: "case .failed, .offline: cloudSyncStatus = .succeeded", in: body),
                          "건너뛴 업로드가 '동기화됨'으로 승격된다")
        XCTAssertTrue(body.contains("let backupOn = CloudKitManager.shared.backupEnabled"))
        XCTAssertTrue(body.contains("guard backupOn else { cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable( cloudSyncStatus, backupEnabled: false,"))
        XCTAssertTrue(body.contains("let showOverlay = Self.backupHUDApplies( requested: wantsOverlay, backupEnabled: backupOn, iCloudAvailable: CloudKitManager.shared.isICloudAvailable, logUploadWillRun: hasPreparedCloudSync)"),
                      "HUD가 실제 업로드 여부와 무관하게 뜬다")
    }

    /// 배선: 백업 토글이 VM 상태에 닿는다 — 끄면 '로컬 전용', 켜면 throttle을 풀어 재계산.
    func test2d_backupToggleReachesTheSyncStatus() throws {
        let src = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(src.contains("init() { setupWatchConnectivity() setupAnalyticsObservers() setupCloudBackupObserver() }"),
                      "관찰자가 init에서 설치되지 않는다")
        let body = try functionBody("private func setupCloudBackupObserver() {", until: "private func loadUserDataForAuthorizedOwner()")
        XCTAssertTrue(body.contains("CloudKitManager.shared.$backupEnabled"))
        XCTAssertTrue(body.contains("if enabled { self.lastCloudSyncAt = nil }"),
                      "다시 켜도 30초 throttle이 재동기화를 막는다")
        XCTAssertTrue(body.contains("self.cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable( self.cloudSyncStatus, backupEnabled: false,"),
                      "끈 뒤에도 SYNCED·SYNC FAILED가 남는다")
        XCTAssertTrue(body.contains("self.isCloudSyncing = false"))
        // @Published는 willSet에서 방출한다 — manager의 값을 다시 읽으면 옛 값이다.
        XCTAssertFalse(body.contains("backupEnabled: CloudKitManager.shared.backupEnabled"))
    }

    /// 배선: prepareCloudSync는 계정 루프를 포기할 때 상태를 갱신하고, 업로드 중 백업이 꺼졌으면 성공을 마킹하지 않는다.
    func test2e_prepareCloudSyncNeverMarksSkippedUploadsAsSynced() throws {
        let body = try functionBody("func prepareCloudSync(force: Bool = false) async {",
                                    until: "func restoreDiveLogsFromCloud(")
        let giveUp = try position(of: "최대 retry 도달", in: body)
        let giveUpBlock = String(body[body.index(body.startIndex, offsetBy: giveUp)...].prefix(420))
        XCTAssertTrue(giveUpBlock.contains("cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable("),
                      "iCloud에 닿지 못한 채 조용히 끝난다 — 이전의 SYNCED가 그대로 남는다")

        let lastUpload = try position(of: "saveUserProfileThrowing(UserProfile.load())", in: body)
        let midFlightGuard = try position(of: "guard CloudKitManager.shared.backupEnabled else {", in: body)
        let success = try position(of: "cloudSyncStatus = .succeeded", in: body)
        let throttleMark = try position(of: "lastCloudSyncAt = Date()", in: body)
        XCTAssertLessThan(lastUpload, midFlightGuard)
        XCTAssertLessThan(midFlightGuard, success, "건너뛴 업로드에 '동기화 완료'가 붙는다")
        XCTAssertLessThan(midFlightGuard, throttleMark, "건너뛴 사이클이 throttle을 세워 재개 동기화를 막는다")
    }

    /// 배선: 프로필 동기화의 HUD도 같은 판정을 거친다.
    func test2f_profileSyncHUDUsesTheSameRule() throws {
        let body = try functionBody("func syncProfileToCloud() {", until: "func deleteDiveLogs(ids: Set<UUID>) {")
        XCTAssertLessThan(try position(of: "guard Self.backupHUDApplies(", in: body),
                          try position(of: "self.isCloudSyncing = true", in: body),
                          "백업이 꺼져 있어도 프로필 저장이 '백업 중' HUD를 띄운다")
    }

    // MARK: - #41 SPG 입력 → 개인 SAC 기준

    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    private func report(measured: Bool = true, maxDepth: Double = 25, duration: TimeInterval = 1800,
                        date: Date? = nil) -> DiveReport {
        DiveReport(diveDate: date ?? t0, diveScore: 80, summary: "", stressZones: [], sacProfiles: [],
                   riskTimeline: [], recommendations: [],
                   comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
                   maxDepth: maxDepth, duration: duration, avgHR: 80, maxHR: 90,
                   depthProfile: measured ? [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)] : nil)
    }

    /// 120 bar × 12 L ÷ 2.5 ata ÷ 30 min = 19.2 L/min (DiveAnalyticsTests 14c와 같은 픽스처).
    private func log(user: Bool? = true, start: Double = 200, end: Double = 80,
                     mode: DiveMode? = .scuba, date: Date? = nil) -> DiveLog {
        var tank = TankConfig()
        tank.volumeLiters = 12
        var l = DiveLog(date: date ?? t0, maxDepth: 25, avgDepth: 15, duration: 1800, avgSAC: 99,
                        startBar: start, endBar: end, tankConfig: tank, diveMode: mode)
        l.pressureUserEntered = user
        return l
    }

    /// SAC만 학습한다 — 심박·수심·시간·위험도·다이브 수는 handleNewReport가 이미 셌으므로 비트 단위로 그대로다.
    func test41a_sacOnlyLearningTouchesOnlyTheSACFields() throws {
        var b = PersonalBaseline()
        b.restingHR = 66; b.avgMaxDepth = 23; b.avgDuration = 2700; b.avgRiskIndex = 31; b.diveCount = 7
        let before = b

        let first = VM.baselineLearningMeasuredSACOnly(b, measuredSAC: 20, maxDepth: 25, duration: 1800)
        XCTAssertEqual(first.avgSAC, 20, accuracy: 1e-12, "첫 표본은 기본값을 대체한다(update와 같은 규칙)")
        XCTAssertEqual(first.sacSampleCount, 1)
        XCTAssertEqual(first.diveCount, before.diveCount, "다이브를 한 번 더 셌다")
        XCTAssertEqual(first.restingHR.bitPattern, before.restingHR.bitPattern)
        XCTAssertEqual(first.avgMaxDepth.bitPattern, before.avgMaxDepth.bitPattern)
        XCTAssertEqual(first.avgDuration.bitPattern, before.avgDuration.bitPattern)
        XCTAssertEqual(first.avgRiskIndex.bitPattern, before.avgRiskIndex.bitPattern)
        XCTAssertEqual(first.sacShallow.bitPattern, before.sacShallow.bitPattern)
        XCTAssertEqual(first.sacVeryDeep.bitPattern, before.sacVeryDeep.bitPattern)

        let second = VM.baselineLearningMeasuredSACOnly(first, measuredSAC: 30, maxDepth: 25, duration: 1800)
        XCTAssertEqual(second.avgSAC, 25, accuracy: 1e-12, "두 번째 표본은 누적 평균(α = 1/2)")
        XCTAssertEqual(second.sacSampleCount, 2)

        let outlier = VM.baselineLearningMeasuredSACOnly(second, measuredSAC: 45, maxDepth: 25, duration: 1800)
        XCTAssertEqual(outlier.avgSAC.bitPattern, second.avgSAC.bitPattern, "유효 범위(5~40) 밖은 학습하지 않는다")
        XCTAssertEqual(outlier.sacSampleCount, 2)

        // 세 번째 정상 표본이면 개인 기준이 확정된다 — 리포트가 모집단 기본값을 벗어나는 지점.
        let third = VM.baselineLearningMeasuredSACOnly(second, measuredSAC: 22, maxDepth: 25, duration: 1800)
        XCTAssertTrue(third.hasPersonalSAC)
        XCTAssertNotEqual(third.referenceSAC, PersonalBaseline.populationDefaultSAC)
    }

    /// 편집 경로가 학습할 때와 하지 않을 때.
    func test41b_spgEntryLearnsOnlyOnFirstEntryAfterTheReportCounted() throws {
        let l = log()
        let sac = try XCTUnwrap(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: false,
                                                                reports: [report()], logs: [l]),
                                "정상 흐름(리포트 → SPG 입력)에서 표본이 들어가지 않는다 — 이 결함 그대로")
        XCTAssertEqual(sac, 19.2, accuracy: 1e-9, "표본 기준은 handleNewReport와 같은 measuredSACForBaseline")

        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: true,
                                                     reports: [report()], logs: [l]),
                     "이미 실측이던 로그의 재편집(위치만 고친 저장도 압력을 다시 보낸다)이 다시 학습한다")
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: false,
                                                     reports: [], logs: [l]),
                     "리포트가 아직 없다 — 도착하면 handleNewReport가 SAC까지 배운다. 여기서도 배우면 두 번이다")
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: false,
                                                     reports: [report(measured: false)], logs: [l]),
                     "합성 리포트는 학습에서 제외된다 — 그 다이브는 세션으로 센 적이 없다")
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: false,
                                                     reports: [report(date: t0.addingTimeInterval(3600))], logs: [l]),
                     "다른 다이브의 리포트")
        let rejected = log(user: nil)
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: rejected.id, pressureWasUserEntered: false,
                                                     reports: [report()], logs: [rejected]),
                     "판정에서 거부된 입력(실측 표시가 붙지 않음)")
        let free = log(mode: .freedive)
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: free.id, pressureWasUserEntered: false,
                                                     reports: [report()], logs: [free]), "프리다이브")
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: UUID(), pressureWasUserEntered: false,
                                                     reports: [report()], logs: [l]), "없는 로그")
    }

    /// 두 경로를 production 순서대로 돌린다: 리포트 도착(handleNewReport의 두 헬퍼) → 편집에서 SPG 입력.
    /// 세 다이브면 개인 기준이 확정되고, 다이브 수는 세 번만 센다. 순서가 반대여도 한 다이브는 한 번이다.
    func test41c_bothOrdersLearnEachDiveExactlyOnce() throws {
        var b = PersonalBaseline()
        let sacs: [Double] = [18, 22, 20]
        for (i, target) in sacs.enumerated() {
            let date = t0.addingTimeInterval(Double(i) * 86_400)
            let r = report(date: date)
            var l = log(user: nil, start: 200, end: 60, date: date)     // 워치 추정 압력만 있는 로그
            // 1) 리포트 도착 — 압력은 아직 추정이라 SAC 없이 세션만 센다.
            b.update(with: VM.baselineSessionSummary(for: r, measuredSAC: VM.measuredSACForBaseline(matching: r, logs: [l]),
                                                     fallbackRestingHR: b.restingHR))
            XCTAssertEqual(b.sacSampleCount, i, "리포트 시점에는 표본이 없다")
            // 2) 편집에서 SPG 입력(updateDiveLog가 하는 일: 압력 반영 + 실측 표시) — 목표 SAC가 나오게 역산.
            let wasUser = l.pressureUserEntered == true
            l.startBar = 220
            l.endBar = 220 - target * 2.5 * 30 / 12
            l.pressureUserEntered = true
            let sac = try XCTUnwrap(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: wasUser,
                                                                    reports: [r], logs: [l]))
            XCTAssertEqual(sac, target, accuracy: 1e-9)
            b = VM.baselineLearningMeasuredSACOnly(b, measuredSAC: sac, maxDepth: l.maxDepth, duration: l.duration)
            // 3) 같은 로그를 다시 편집 — 학습 없음.
            XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: l.id, pressureWasUserEntered: true, reports: [r], logs: [l]))
        }
        XCTAssertEqual(b.diveCount, 3, "SPG 입력이 다이브를 한 번 더 셌다")
        XCTAssertEqual(b.sacSampleCount, 3)
        XCTAssertTrue(b.hasPersonalSAC, "정상 흐름으로 개인 SAC 기준에 도달하지 못한다")
        XCTAssertEqual(b.avgSAC, 20, accuracy: 1e-9)

        // 반대 순서(샘플 전송 지연): SPG 먼저 → 편집 경로는 배우지 않고, 리포트가 도착하면 handleNewReport가 한 번 배운다.
        var c = PersonalBaseline()
        let date = t0.addingTimeInterval(10 * 86_400)
        let early = log(date: date)
        XCTAssertNil(VM.measuredSACToLearnOnSPGEntry(logID: early.id, pressureWasUserEntered: false, reports: [], logs: [early]))
        let late = report(date: date)
        c.update(with: VM.baselineSessionSummary(for: late, measuredSAC: VM.measuredSACForBaseline(matching: late, logs: [early]),
                                                 fallbackRestingHR: c.restingHR))
        XCTAssertEqual(c.sacSampleCount, 1)
        XCTAssertEqual(c.diveCount, 1)
    }

    /// 배선: updateDiveLog가 편집 '이전'의 실측 여부를 잡고, 저장 뒤 SAC만 학습·저장한다.
    func test41d_updateDiveLogWiresTheLearning() throws {
        let body = try functionBody("func updateDiveLog(id: UUID, location: String?, note: String, buddy: String,",
                                    until: "nonisolated static func measuredSACToLearnOnSPGEntry(")
        let captured = try position(of: "let pressureWasUserEntered = logs[index].pressureUserEntered == true", in: body)
        let written = try position(of: "logs[index].pressureUserEntered = true", in: body)
        XCTAssertLessThan(captured, written, "편집 '이후' 값을 읽으면 첫 입력을 알 수 없다 — 매번 재학습하거나 영영 안 한다")
        let learn = try position(of: "Self.measuredSACToLearnOnSPGEntry(logID: id, pressureWasUserEntered: pressureWasUserEntered, reports: diveReports, logs: logs)", in: body)
        XCTAssertLessThan(written, learn)
        XCTAssertLessThan(learn, try position(of: "personalBaseline = Self.baselineLearningMeasuredSACOnly(", in: body))
        XCTAssertTrue(body.contains("personalBaseline.save()"), "학습 결과가 저장되지 않는다")
        XCTAssertFalse(body.contains("personalBaseline.update("), "세션 전체 update — 다이브를 한 번 더 센다")
    }

    // MARK: - 그룹 메모: 리포트 로드 순서

    func testLoadedReportsAreDiveDateOrderedWithoutEviction() {
        let day: TimeInterval = 86_400
        let a = report(date: t0.addingTimeInterval(-3 * day))
        let b = report(date: t0.addingTimeInterval(-1 * day))
        let c = report(date: t0.addingTimeInterval(-2 * day))
        let same1 = report(measured: false, date: t0.addingTimeInterval(-5 * day))
        let same2 = report(measured: true, date: t0.addingTimeInterval(-5 * day))
        // 옛 저장본의 도착순: 오래된 다이브의 리포트가 맨 앞에 끼어 있다.
        let stored = [a, b, same1, c, same2]
        XCTAssertEqual(VM.dateOrderedReports(stored).map(\.id), [b.id, c.id, a.id, same1.id, same2.id],
                       "다이브 날짜 내림차순, 같은 날짜는 저장 순서 유지")
        let many = (0..<(VM.reportCap + 10)).map { report(date: t0.addingTimeInterval(-Double($0) * day)) }
        XCTAssertEqual(VM.dateOrderedReports(Array(many.reversed())).count, many.count, "로드는 축출하지 않는다")
    }

    func testLoadReportsUsesTheDateOrder() throws {
        let body = try functionBody("func loadReports() {", until: "func cleanOrphanAndDuplicateReports() {")
        XCTAssertTrue(body.contains("let ordered = Self.dateOrderedReports(decoded) diveReports = ordered latestReport = ordered.first"))
        XCTAssertFalse(body.contains("diveReports = decoded"), "도착순 저장본을 그대로 쓴다")
        // 캡 축출 사이트는 여전히 셋(ReportCapOrderTests) — 로드가 네 번째가 되면 안 된다.
        XCTAssertFalse(body.contains("cap: Self.reportCap"))
    }

    // MARK: - helpers

    /// #filePath는 헬퍼의 기본 인자로만 받는다(test 메서드에 달면 XCTest가 발견하지 못한다).
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// `//` 줄 주석을 지우고 공백을 하나로 접는다(줄바꿈 차이에 흔들리지 않게).
    private func code(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func functionBody(_ start: String, until end: String) throws -> String {
        let src = code(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        let s = try XCTUnwrap(src.range(of: code(start)), "시작 표지를 찾지 못했다: \(start)")
        let e = try XCTUnwrap(src.range(of: code(end), range: s.upperBound..<src.endIndex), "끝 표지를 찾지 못했다: \(end)")
        return String(src[s.lowerBound..<e.lowerBound])
    }

    private func position(of needle: String, in haystack: String) throws -> Int {
        let r = try XCTUnwrap(haystack.range(of: code(needle)), "찾지 못했다: \(needle)")
        return haystack.distance(from: haystack.startIndex, to: r.lowerBound)
    }
}
