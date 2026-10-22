//
//  FreediveStateEngine.swift
//  DiveComputer (Watch)
//
//  v1.2 (2026-06): 프리다이빙 수심 종목 상태 엔진 (스쿠버 DiveStateEngine과 별도).
//
//  스쿠버 엔진을 분기하지 않고 분리한 이유: 스쿠버 FSM은 "한 번의 긴 잠수"에 정밀 튜닝되어
//  (stuck-shallow 안전망·180초 자동종료·속도 게이트 히스테리시스) 프리다이브의 빠른 톱니파와
//  수면 정지(|v|≈0)에 오작동한다. 분기하면 스쿠버 회귀 위험.
//
//  역할: 1Hz로 수심을 받아 (a) 서브잠수 시작/종료 감지·카운트, (b) 현재 잠수 깊이/시간 추적,
//        (c) 수면휴식 타이머, (d) 세션 집계(최대수심·잠수수), (e) 안전 이벤트(블랙아웃/수면휴식부족/목표) emit.
//        감압/NDL/PPO2/안전정지는 프리다이브에 무의미 → 다루지 않는다.
//
//  ⚠️ 시간은 모두 wall-clock(Date) 기반 — 백그라운드로 1Hz tick이 멈춰도 복귀 시 정확.
//  ⚠️ 임계값은 FreediveThresholds 참조 (Ultra 실수중 튜닝 필요).
//
//  본 엔진은 자체 완결형(외부 의존 없음) — DiveMainView.tick1s 배선은 다음 단위에서.
//

import Foundation
import Combine

@MainActor
final class FreediveStateEngine: ObservableObject {

    // MARK: - Phase

    enum Phase: String {
        case surface     // 수면 (대기 또는 수면휴식 중)
        case diving      // 잠수 중 (하강~바닥~상승)
    }

    // MARK: - Published State

    @Published private(set) var phase: Phase = .surface
    @Published private(set) var diveCount: Int = 0
    /// 현재 잠수의 실시간 수심/시간 (phase == .diving 일 때만 유효)
    @Published private(set) var currentDepth: Double = 0
    @Published private(set) var currentDiveMaxDepth: Double = 0
    @Published private(set) var currentDiveElapsed: TimeInterval = 0
    /// 현재 잠수의 상승속도 (m/s, 양수=상승). 하강/바닥/정지=0. EMA 스무딩(스쿠버 DiveCoreEngine.swift:94-98 미러).
    @Published private(set) var ascentRate: Double = 0
    /// 직전 완료 잠수
    @Published private(set) var lastDiveMaxDepth: Double = 0
    @Published private(set) var lastDiveDuration: TimeInterval = 0
    /// 세션 집계
    @Published private(set) var sessionMaxDepth: Double = 0
    @Published private(set) var subDives: [FreediveSubDive] = []
    /// 현재 수면휴식 경과/권장 (phase == .surface 이고 잠수 1회 이상 후)
    @Published private(set) var surfaceIntervalElapsed: TimeInterval = 0
    /// v1.1.7: 현재 잠수의 1Hz 수심 샘플(진행 중 프로파일). 종료된 잠수는 subDives[].depthSamples.
    var currentDiveDepthSamples: [Double]? { depthBuffer.samples.isEmpty ? nil : depthBuffer.samples }
    /// v1.1.7: 현재 잠수의 심박 추이(bpm, 1Hz). 표시 전용.
    var heartRateSeries: [Double] { hrBuffer }
    /// v1.1.7: 이번 잠수 시작 시점의 심박(bpm). 시안 STATIC의 START HR.
    private(set) var startHeartRate: Int?
    @Published private(set) var recommendedSurfaceInterval: TimeInterval = 0

    // v1.1.6: 크래시/재부팅 복구 — 진행 중 세션의 서브잠수를 UserDefaults에 영속(정상 종료 시 clear).
    //   스쿠버는 완전한 수중-재부팅 복구가 있으나 프리다이브는 없어, 세션 도중 앱이 죽으면 누적 서브잠수 전량 유실됐다.
    // v2.0 (P0 세션 복구): 서브잠수(orphan)에 더해 '세션 자체'(활성 플래그·시작 시각·종목·설정 스냅샷·
    //   마지막 수면복귀 시각)를 세션 시작 시점부터 영속 — 첫 잠수 도중 프로세스가 죽어도 세션이
    //   유실되지 않고, 재실행 시 idle 창(sessionIdleEndSec) 이내면 세션을 '재개'한다(휴식 타이머 연속).
    //   진행 중이던 개별 잠수(종료 시각 없음)는 기록 불가 — 정직한 한계(문서 기재).
    // v2.1 (2026-08 Swift 6): nonisolated 복구 API가 읽는 불변 Sendable 키 — MainActor 격리 불필요.
    nonisolated private static let orphanSubDivesKey = "freediveOrphanSubDives_v1"
    nonisolated private static let orphanStartKey = "freediveOrphanSessionStart_v1"
    nonisolated private static let orphanDisciplineKey = "freediveOrphanDiscipline_v1"   // v2.0: 종목 태그도 복구
    nonisolated private static let sessionActiveKey = "freediveSessionActive_v1"         // v2.0 (P0): 세션 활성 플래그
    nonisolated private static let sessionSettingsKey = "freediveSessionSettings_v1"     // v2.0 (P0): 세션 설정 스냅샷(JSON)
    nonisolated private static let lastSurfaceKey = "freediveSessionLastSurface_v1"      // v2.0 (P0): 마지막 수면복귀(epoch)
    nonisolated private static let diveInProgressKey = "freediveDiveInProgress_v1"       // v2.0 (P0 후속): 진행 중 잠수 스냅샷
    nonisolated private static let sessionTimeZoneKey = "freediveSessionTimeZone_v1"     // 2.2 (lane timezone): 세션 시작 시의 시간대(JSON)

    /// v1.1.7 (2026-09, 출시 감사): 프리다이브 영속 키의 **단일 소스**. 최초 실행 퍼지
    ///   (WatchSettingsManager.purgeLegacySessionKeys)가 이 목록을 그대로 쓴다. 예전에는 이 키들이
    ///   퍼지 목록에 아예 없어서, iCloud/개발 복원으로 넘어온 남의 기기 세션이 살아남아 첫 실행 직후
    ///   프리다이브에 들어가면 남의 서브잠수가 '재개'되고 그대로 로그로 저장됐다 — 스쿠버 쪽에서
    ///   이미 두 번 실제 결함으로 나온 '키 이름 손으로 나열' 부류다. 키를 추가하면 여기만 고친다.
    nonisolated static var allPersistenceKeys: [String] {
        [orphanSubDivesKey, orphanStartKey, orphanDisciplineKey,
         sessionActiveKey, sessionSettingsKey, lastSurfaceKey, diveInProgressKey,
         sessionTimeZoneKey]
    }

    // MARK: - v2.0 (P0 후속) 진행 중 잠수 영속
    //
    // 완료된 서브잠수만 영속하면 '잠수 도중' 앱이 죽었을 때 그 잠수의 시작 시각·최대수심·프로파일이
    // 통째로 유실되고, 재실행이 강제 .surface라 같은 잠수를 새 잠수로 다시 감지할 수 있다(이중 계수).
    // 진행 중 잠수를 5초 주기로 스냅샷해, 재개 시 (a) 신선한 수심이 아직 깊으면 같은 잠수를 '계속'하고
    // (b) 수면이면 마지막 관측 시각(lastSampleAt)으로 정직하게 마감한다(incomplete 표시 — 추정 금지).

    /// 진행 중이던(미종료) 잠수의 영속 스냅샷 — 수중 앱 종료/재부팅 복구용.
    nonisolated struct InProgressDive: Codable {
        let startedAt: Date
        var maxDepth: Double
        var lastSampleAt: Date      // 마지막 실제 관측 시각 — 정직한 종료 상한(그 이후는 알 수 없음)
        var samples: [Double]       // 1Hz 프로파일(5초 주기 flush — 마지막 ≤5초는 유실 가능)
        var isManual: Bool          // STA/DYN/DNF 수동 타이머 — 재개 판정 불가라 복구 시 즉시 정직 마감
        // samples 가운데 이미 받은 측정의 반복인 초(FreediveSubDive.heldSampleIndices). 없으면 nil.
        var heldSampleIndices: [Int]? = nil
    }

    private var inProgressFlushedAt: Date?              // 5초 flush 스로틀
    private var pendingInterruptedDive: InProgressDive? // 재개 직후 '계속/마감' 판정 대기
    private var pendingInterruptedArmedAt: Date?        // 판정 타임아웃 기준(wall-clock)

    private func clearInProgress() {
        UserDefaults.standard.removeObject(forKey: Self.diveInProgressKey)
        inProgressFlushedAt = nil
    }

    /// 진행 중 잠수 스냅샷 flush — 1Hz tick에서 호출되지만 5초 주기로만 실제 기록(UserDefaults 부하 제한).
    /// 시작 직후(inProgressFlushedAt == nil)에는 즉시 1회 기록해 '시작 시각'만은 절대 유실되지 않게 한다.
    private func flushInProgressIfDue(now: Date, isManual: Bool) {
        guard let start = diveStartedAt else { return }
        if let last = inProgressFlushedAt, now.timeIntervalSince(last) < 5 { return }
        inProgressFlushedAt = now
        let snap = InProgressDive(startedAt: start, maxDepth: currentDiveMaxDepth,
                                  lastSampleAt: now, samples: depthBuffer.samples, isManual: isManual,
                                  heldSampleIndices: depthBuffer.heldIndicesOrNil)
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: Self.diveInProgressKey)
        }
    }

    /// v2.0 (P0): 세션 메타 영속 — startSession에서 1회(활성+시작+종목+설정), 이후 서브잠수 기록마다 갱신.
    private func persistSessionMeta() {
        let d = UserDefaults.standard
        d.set(true, forKey: Self.sessionActiveKey)
        d.set((orphanSessionStart ?? Date()).timeIntervalSince1970, forKey: Self.orphanStartKey)
        if let tag = sessionLogTag { d.set(tag, forKey: Self.orphanDisciplineKey) }
        if let data = try? JSONEncoder().encode(settings) { d.set(data, forKey: Self.sessionSettingsKey) }
        // 2.2 (lane timezone): 세션 시작 시의 시간대 — 복구 로그가 (재실행이 귀국 뒤라도) 세션 당시 현지 시각을 적게.
        if let zone = sessionTimeZone, let data = try? JSONEncoder().encode(zone) {
            d.set(data, forKey: Self.sessionTimeZoneKey)
        }
    }

    /// 2.2 (lane timezone): 영속된 세션 시간대. 없거나(2.2 이전 세션) 디코드 실패면 nil — 저장 경로가 추정으로 적는다.
    nonisolated private static func loadSessionTimeZone(_ d: UserDefaults) -> DiveTimeZoneStamp? {
        d.data(forKey: sessionTimeZoneKey).flatMap { try? JSONDecoder().decode(DiveTimeZoneStamp.self, from: $0) }
    }

    private func persistOrphanState() {
        guard !subDives.isEmpty else { return }
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(subDives) {
            d.set(data, forKey: Self.orphanSubDivesKey)
            d.set((orphanSessionStart ?? sessionStartedAt ?? Date()).timeIntervalSince1970, forKey: Self.orphanStartKey)
            if let tag = sessionLogTag { d.set(tag, forKey: Self.orphanDisciplineKey) }   // v2.0
            // v2.0 (P0): 휴식 타이머 연속 재개용 — 마지막 수면복귀 시각도 영속
            if let last = lastSurfaceAt { d.set(last.timeIntervalSince1970, forKey: Self.lastSurfaceKey) }
        }
    }

    /// 앱 재실행 시 미완료(크래시/재부팅) 프리다이브 세션의 서브잠수 복구용.
    /// v2.0 (P0 후속): 진행 중이던 잠수 스냅샷도 반환 — 재개 창을 넘긴 stale 세션이라도 그 잠수의
    /// 증거(시작·최대수심·마지막 관측)는 로그로 보존한다(첫 잠수 도중 사망 시 subs가 비어도 복구 대상).
    /// nonisolated: UserDefaults+JSONDecoder만 사용(엔진 상태 무접촉) — WCM/설정 매니저 등 비-MainActor에서도 판독 가능.
    nonisolated static func loadOrphanState() -> (subDives: [FreediveSubDive], start: Date, disciplineTag: String?, inProgress: InProgressDive?, timeZone: DiveTimeZoneStamp?)? {
        let d = UserDefaults.standard
        let subs: [FreediveSubDive] = d.data(forKey: orphanSubDivesKey)
            .flatMap { try? JSONDecoder().decode([FreediveSubDive].self, from: $0) } ?? []
        let inProg: InProgressDive? = d.data(forKey: diveInProgressKey)
            .flatMap { try? JSONDecoder().decode(InProgressDive.self, from: $0) }
        guard !subs.isEmpty || inProg != nil else { return nil }
        // 시작 시각: orphanStartKey가 없으면(구버전/부분 기록) 진행 잠수의 시작으로 폴백.
        let startEpoch = d.double(forKey: orphanStartKey)
        let start = startEpoch > 0 ? Date(timeIntervalSince1970: startEpoch)
                                   : (inProg?.startedAt ?? Date(timeIntervalSince1970: startEpoch))
        return (subs, start, d.string(forKey: orphanDisciplineKey), inProg, loadSessionTimeZone(d))
    }

    nonisolated static func clearOrphanState() {
        let d = UserDefaults.standard
        d.removeObject(forKey: orphanSubDivesKey)
        d.removeObject(forKey: orphanStartKey)
        d.removeObject(forKey: orphanDisciplineKey)
        d.removeObject(forKey: sessionActiveKey)      // v2.0 (P0)
        d.removeObject(forKey: sessionSettingsKey)    // v2.0 (P0)
        d.removeObject(forKey: lastSurfaceKey)        // v2.0 (P0)
        d.removeObject(forKey: diveInProgressKey)     // v2.0 (P0 후속)
        d.removeObject(forKey: sessionTimeZoneKey)    // 2.2 (lane timezone)
    }

    // MARK: - v2.0 (P0) 세션 재개

    /// 재실행 복구용 영속 세션 스냅샷.
    nonisolated struct PersistedSession {
        let start: Date
        let disciplineTag: String?
        let settings: FreediveSettings?
        let lastSurfaceAt: Date?
        let subDives: [FreediveSubDive]
        let inProgress: InProgressDive?   // v2.0 (P0 후속): 진행 중이던 잠수(있으면 재개/정직 마감 판정)
        var timeZone: DiveTimeZoneStamp? = nil   // 2.2 (lane timezone): 세션 시작 시의 시간대(2.2 이전 세션은 nil)
    }

    /// idle 창(sessionIdleEndSec) 이내의 활성 세션이 영속돼 있으면 반환 — 재개 가능 판정의 단일 소스.
    /// 기준 시각 = 가장 최근의 활동 증거: 마지막 수면복귀 / 마지막 서브잠수 종료 / **진행 중 잠수의
    /// 마지막 관측**(v2.0 P0 후속 — 10분 넘게 진행 중이던 잠수 도중 크래시해도 재개 후보가 만료되지
    /// 않게) / 세션 시작 중 최댓값.
    /// 창을 넘긴 세션은 nil — 호출부가 기존 orphan-저장 경로로 로그만 보존한다.
    /// nonisolated: UserDefaults+JSONDecoder만 사용 — WatchSettingsManager의 수신-보류 판정 등
    /// 비-MainActor 컨텍스트에서도 호출 가능(엔진 인스턴스 상태 무접촉).
    nonisolated static func loadResumableSession(now: Date = Date()) -> PersistedSession? {
        let d = UserDefaults.standard
        guard d.bool(forKey: sessionActiveKey) else { return nil }
        let startEpoch = d.double(forKey: orphanStartKey)
        guard startEpoch > 0 else { return nil }
        let start = Date(timeIntervalSince1970: startEpoch)
        let subs: [FreediveSubDive] = d.data(forKey: orphanSubDivesKey)
            .flatMap { try? JSONDecoder().decode([FreediveSubDive].self, from: $0) } ?? []
        let inProg: InProgressDive? = d.data(forKey: diveInProgressKey)
            .flatMap { try? JSONDecoder().decode(InProgressDive.self, from: $0) }
        let lastSurf: Date? = {
            let t = d.double(forKey: lastSurfaceKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }()
        let anchor = [lastSurf, subs.compactMap(\.endedAt).max(), inProg?.lastSampleAt]
            .compactMap { $0 }.max() ?? start
        guard now.timeIntervalSince(anchor) >= 0,
              now.timeIntervalSince(anchor) <= Double(FreediveThresholds.sessionIdleEndSec) else { return nil }
        let settings = d.data(forKey: sessionSettingsKey)
            .flatMap { try? JSONDecoder().decode(FreediveSettings.self, from: $0) }
        return PersistedSession(start: start, disciplineTag: d.string(forKey: orphanDisciplineKey),
                                settings: settings, lastSurfaceAt: lastSurf, subDives: subs,
                                inProgress: inProg, timeZone: loadSessionTimeZone(d))
    }

    /// v2.0 (P0): 영속 세션 재개 — 완료된 서브잠수/휴식 타이머/세션 시작 시각을 그대로 이어간다.
    /// 진행 중이던 잠수(있었다면)는 종료 시각이 없어 복구 불가 — 유실을 기록으로 위조하지 않는다.
    func resumeSession(_ p: PersistedSession) {
        if let s = p.settings { settings = s }   // 세션 불변성: 원 세션의 설정 스냅샷 복원
        sessionActive = true
        sessionLogTag = p.disciplineTag
        idleEndEmittedAt = nil   // v1.1.7: 재개 = idle 래치 초기화(재개 창 안이므로 임계 미달)
        lastWaterActivityAt = nil
        phase = .surface
        subDives = p.subDives
        diveCount = p.subDives.count
        sessionMaxDepth = p.subDives.map(\.maxDepth).max() ?? 0
        lastDiveMaxDepth = p.subDives.last?.maxDepth ?? 0
        lastDiveDuration = p.subDives.last?.duration ?? 0
        orphanSessionStart = p.start
        sessionTimeZone = p.timeZone   // 2.2 (lane timezone): 재개 = 원 세션의 시간대를 잇는다(재개한 곳의 시간대가 아니다)
        // idle/휴식 기준: 마지막 수면복귀가 있으면 그 시각(휴식 연속), 없으면(첫 잠수 전 사망) 지금부터 재대기.
        // v1.1.7 (2026-09, 출시 감사): **가장 최근 증거**를 쓴다 — loadResumableSession이 재개 창을
        //   판정할 때 쓰는 anchor와 같은 규칙이다. ??로 영속값을 먼저 신뢰하면, 그 값이 어떤 이유로든
        //   뒤처졌을 때 휴식 타이머가 과대 복원돼 경고가 무장 해제되고 idle 종료가 즉시 발화한다.
        //   (영속 순서 자체는 위에서 고쳤지만, 구버전 블롭에서 올라오는 경로가 남아 있다.)
        lastSurfaceAt = [p.lastSurfaceAt,
                         p.subDives.compactMap(\.endedAt).max(),
                         p.inProgress?.lastSampleAt].compactMap { $0 }.max()
        sessionStartedAt = (lastSurfaceAt == nil) ? Date() : nil
        currentDepth = 0
        currentDiveMaxDepth = 0
        currentDiveElapsed = 0
        surfaceIntervalElapsed = 0
        diveStartedAt = nil
        pendingStartSince = nil
        pendingSurfaceSince = nil
        swbSince = nil
        sensorLostSince = nil
        sensorLostAnnounced = false
        awaitingFreshSurfaceOrSubmersion = false
        ascentRate = 0; ascentRateEMA = 0
        depthBuffer = DepthProfileBuffer()
        hrBuffer = []                  // v2.1 (2026-09-22, 전체 점검): 재개 — 진행 버퍼·스냅샷·보류 경고 초기화
        startHeartRate = nil
        preDiveSnapshot = nil
        pendingShortRestWarning = nil
        diveMarks = FreediveAlertPolicy.DiveMarks()
        // 2.2: 재개 시점에 이미 휴식 알림 시각을 넘겼으면 크래시 전에 울렸을 수 있다 — 다시 울리지 않는다(스테일 소음 방지).
        //   시각은 checkRestAlert와 같은 규칙(effectiveRestAlertSec — 권장 휴식보다 이르지 않게)으로 계산한다.
        restAlertFired = FreediveAlertPolicy.restAlreadyPassedAtResume(
            restAlertSec: effectiveRestAlertSec, lastSurfaceAt: lastSurfaceAt, now: Date())
        persistSessionMeta()   // 재개 후에도 활성 유지(다음 크래시 대비)

        // v2.0 (P0 후속): 진행 중이던 잠수 — 수동(STA/DYN/DNF)은 재개 판정이 불가하므로 즉시 정직 마감,
        //   수심 종목은 첫 신선한 증거(수심/출수 이벤트)로 '계속 vs 마감'을 판정한다(tick/confirm*).
        pendingInterruptedDive = nil
        pendingInterruptedArmedAt = nil
        if let ip = p.inProgress {
            if ip.isManual {
                appendInterruptedDive(ip)
            } else {
                pendingInterruptedDive = ip
                pendingInterruptedArmedAt = Date()
            }
        }
    }

    // MARK: - v2.0 (P0 후속) 중단 잠수 판정

    /// 중단(크래시/재부팅) 잠수의 정직 마감 — 마지막 관측 시각(lastSampleAt)으로 종료를 기록하고
    /// incomplete로 표시한다. 실제 출수는 그 이후 어느 시점(알 수 없음) — 관측을 넘어 추정하지 않는다.
    /// 유효성 필터(최소 시간·수심)는 정상 경로와 동일 — 크래시 직후 수초짜리 노이즈는 기록하지 않는다.
    private func appendInterruptedDive(_ ip: InProgressDive) {
        clearInProgress()
        let duration = max(0, ip.lastSampleAt.timeIntervalSince(ip.startedAt))
        let valid = duration >= Double(FreediveThresholds.minValidDiveSec)
            && (ip.isManual || ip.maxDepth >= FreediveThresholds.minValidDiveDepth)
        if valid {
            let si = lastSurfaceAt.map { max(0, ip.startedAt.timeIntervalSince($0)) } ?? 0
            var sub = FreediveSubDive(
                index: diveCount + 1,
                maxDepth: ip.maxDepth,
                duration: duration,
                surfaceIntervalBefore: si
            )
            sub.depthSamples = ip.samples.isEmpty ? nil : ip.samples
            sub.heldSampleIndices = ip.samples.isEmpty ? nil : ip.heldSampleIndices
            sub.incomplete = true                  // 관측 중단 마감 — 정상 기록과 구분
            sub.startedAt = ip.startedAt
            sub.endedAt = ip.lastSampleAt
            subDives.append(sub)
            diveCount += 1
            sessionMaxDepth = max(sessionMaxDepth, ip.maxDepth)
            lastDiveMaxDepth = ip.maxDepth
            lastDiveDuration = duration
        }
        // 휴식 기준: 마지막 관측 시각부터(그 이후는 수면으로 취급 — 마지막 증거 기반).
        if lastSurfaceAt.map({ ip.lastSampleAt > $0 }) ?? true { lastSurfaceAt = ip.lastSampleAt }
        // v1.1.7 (2026-09, 출시 감사): 영속은 lastSurfaceAt 갱신 **뒤에** 한다. 종전에는 갱신 전에
        //   저장해 freediveSessionLastSurface_v1이 항상 한 잠수 뒤처졌고, 재개 시 휴식 타이머가
        //   실제보다 한 사이클 길게 복원돼 (1) 수면휴식 부족 경고가 무장 해제되고
        //   (2) 첫 tick에서 곧바로 idle 자동종료 임계를 넘겼다.
        persistOrphanState()
        phase = .surface
        diveStartedAt = nil
        currentDiveElapsed = 0
        currentDiveMaxDepth = 0
    }

    /// 같은 잠수 '계속' — 재실행 후에도 신선한 수심이 여전히 잠수 깊이면 크래시 전 잠수를 이어간다
    /// (시작 시각·최대수심·프로파일 복원 — 크래시 구간 프로파일은 공백, 시간/최대수심은 연속).
    private func resumeInterruptedDive(_ ip: InProgressDive, now: Date) {
        clearInProgress()
        phase = .diving
        diveStartedAt = ip.startedAt
        currentDiveMaxDepth = ip.maxDepth
        depthBuffer = DepthProfileBuffer(samples: ip.samples, heldIndices: ip.heldSampleIndices ?? [])
        currentDiveElapsed = max(0, now.timeIntervalSince(ip.startedAt))
        sessionStartedAt = nil
        // 크래시 전 이미 도달/초과한 알람은 재발화하지 않는다(스테일 소음 방지).
        targetAlarmFiredThisDive = ip.maxDepth >= settings.targetDepth
        diveTimeAlarmFiredThisDive = currentDiveElapsed >= Double(settings.maxDiveTime)
        // 2.2: 이미 지난 수심·시간 표지도 다시 울리지 않는다.
        diveMarks = FreediveAlertPolicy.DiveMarks.resumed(maxDepth: ip.maxDepth, elapsed: currentDiveElapsed,
                                                          config: alertConfig(depthPath: true))
        // 2.2 (리뷰): 잠수가 이어지므로 다음 휴식은 새 휴식이다 — beginDive와 같게 래치를 푼다. resumeSession은 재실행이
        //   휴식 알림 시각보다 오래 걸렸으면 래치를 true로 두는데(마지막 관측 기준), 그대로 두면 이 잠수 뒤 휴식이 울리지 않는다.
        restAlertFired = false
        swbSince = nil
        pendingStartSince = nil
        pendingSurfaceSince = nil
        awaitingFreshSurfaceOrSubmersion = false
        ascentRate = 0; ascentRateEMA = 0
        // v2.1 (2026-09-22, 전체 점검): 크래시 전에 시작된 잠수를 잇는다 — 되돌릴 시작 전 상태가 없으므로 스냅샷을
        //   두지 않는다(endDive는 종전대로 수면 복귀를 기록). 휴식 부족 경고는 크래시 전 시작 시점의 몫이라 내지 않는다.
        preDiveSnapshot = nil
        pendingShortRestWarning = nil
        flushInProgressIfDue(now: now, isManual: false)   // 재개 즉시 새 스냅샷(다음 크래시 대비)
    }

    /// 판정 대기 중인 중단 잠수를 즉시 정직 마감 — 세션 종료/강제 마감 직전 호출(요약 누락 방지).
    func resolvePendingInterruptedDive() {
        guard let ip = pendingInterruptedDive else { return }
        pendingInterruptedDive = nil
        pendingInterruptedArmedAt = nil
        appendInterruptedDive(ip)
    }

    // MARK: - Settings

    private var settings: FreediveSettings

    /// v2.0: 세션 활성 여부 — startSession()~endSession() 사이 true.
    /// 활성 중에는 updateSettings를 무시해 임계값/목표가 세션 도중 바뀌지 않는다(iPhone 설정 동기화 이중 방어).
    /// @Published: DiveMainView body가 이 값으로 계기판/스타트업 화면을 분기하므로 자체 퍼블리시로 재렌더 보장
    /// (이전엔 setDivingActive의 짝-퍼블리시에 묵시 의존 — 견고성 강화).
    @Published private(set) var sessionActive: Bool = false

    /// v2.0: 이번 세션의 로그 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF) — orphan 복구·finalize 기록용 스냅샷.
    private(set) var sessionLogTag: String?

    init(settings: FreediveSettings = FreediveSettings()) {
        self.settings = settings
    }

    /// 설정 주입 — 세션 활성 중에는 무시(세션 시작 시 스냅샷 고정).
    /// WatchSettingsManager의 수신-보류(pendingSettings)가 1차 방어, 이 가드가 2차(벨트&서스펜더).
    func updateSettings(_ s: FreediveSettings) {
        guard !sessionActive else { return }
        self.settings = s
    }

    // MARK: - Internal (wall-clock 기반)

    private var diveStartedAt: Date?            // 현재 잠수 시작 시각
    // 진행 중인 잠수의 시작 시각(잠수 중이 아니면 nil) — 늦게 온 HealthKit 측정이 이 잠수의 것인지 가르는 데 쓴다.
    var currentDiveStartedAt: Date? { phase == .diving ? diveStartedAt : nil }
    private var lastSurfaceAt: Date?            // 마지막으로 수면 복귀한 시각 (수면휴식 기준)
    private var sessionStartedAt: Date?         // 세션 시작 시각 — 첫 잠수 전 무활동 idle 종료 기준(lastSurfaceAt 폴백)
    // v1.1.x: 크래시 복구 로그용 '진짜' 세션 시작 시각. sessionStartedAt은 첫 잠수 후 nil로 해제되므로(idle 기준 전환),
    //   그걸 그대로 쓰면 복구 로그가 마지막 서브잠수 종료 시각(≈미래)으로 찍힌다. 이 필드는 세션 내내 유지.
    private var orphanSessionStart: Date?
    /// 2.2 (lane timezone, 오너 결정 §8): 세션 시작 시의 시간대 — 세션 로그의 '현지 시각' 근거. startSession이 기록하고
    ///   persistSessionMeta가 영속, resumeSession이 되살린다. 2.2 이전에 시작한 세션을 재개했으면 nil.
    private(set) var sessionTimeZone: DiveTimeZoneStamp?
    private var sensorLostSince: Date?          // 잠수 중 센서 끊김 시작 시각 — P1 안전망(지속 끊김 시 세션 강제 종료)
    private var sensorLostAnnounced = false     // v2.0 (P1): 끊김 진입 1회 알림 플래그 — 복귀 시 재무장
    /// idle 자동종료 이벤트의 마지막 발화 시각.
    ///
    /// v1.1.7 (2026-09, 출시 감사): 임계는 '경과 ≥ 값'이라 한 번 넘으면 계속 참이고, 종전에는 매
    ///   tick(1 Hz)마다 .sessionIdleEnd를 새로 emit했다 — 호출부가 세션을 유지하기로 판단하는
    ///   경우(물속) 배너와 로그가 초당 한 번씩 갱신돼 계기 화면을 영구히 덮었다.
    /// v1.1.7 (2026-09, 2차 감사): 그때 넣은 Bool 래치는 **재무장이 되지 않았다.** 유지 판정에서도
    ///   래치가 소모돼, 다음 잠수가 있기 전까지 자동 종료가 영영 다시 걸리지 않았다 — 물에서 나온
    ///   다이버가 종료를 누르지 않으면 워크아웃과 Extended Runtime이 배터리가 닳을 때까지 살아 있고
    ///   세션 로그도 남지 않는다. 시각으로 바꿔 **idle 창마다 최대 1회** 재발화한다.
    private var idleEndEmittedAt: Date?
    private var pendingStartSince: Date?        // diveStartDepth 초과 지속 시작 시각 (sustain 판정)
    private var pendingSurfaceSince: Date?      // surfaceDepth 미만 지속 시작 시각 (잠수 종료 판정)
    /// Core Motion 출수 직후 남은 스테일 심수값으로 가짜 재잠수가 시작되지 않게 하는 래치.
    private var awaitingFreshSurfaceOrSubmersion = false
    private var swbSince: Date?                 // 블랙아웃 위험 조건 지속 시작
    private var targetAlarmFiredThisDive = false
    private var diveTimeAlarmFiredThisDive = false
    private var depthBuffer = DepthProfileBuffer()   // 현재 잠수의 1Hz 수심 샘플(프로파일). 종료 시 서브잠수에 첨부.
    /// 2.2 (프리다이빙 알림): 이번 잠수에서 울렸거나 소진된 표지 — beginDive마다 리셋(FreediveAlertPolicy).
    private var diveMarks = FreediveAlertPolicy.DiveMarks()
    /// 2.2: 이번 수면 휴식에서 휴식 알림이 이미 울렸는가 — beginDive·resumeInterruptedDive가 리셋, 탈락한 담금은 스냅샷으로 되돌린다.
    private var restAlertFired = false
    // v1.1.7 (2026-09): 심박 추적 — 시안 STATIC 페이지의 LOWEST/AVG/START HR과 추이 그래프에 필요하다.
    //   **표시 전용**이다. 어떤 경보·전이 판정도 이 값을 읽지 않으므로 엔진의 안전 계약과 무관하다.
    private var hrBuffer: [Double] = []
    private let maxHRSamples = 1200             // 수심 버퍼와 동일 상한(20분 @1Hz)
    private var ascentRateEMA: Double = 0       // 상승속도 EMA 내부 누산기(표시는 ascentRate). 스쿠버 alpha 0.3 미러.
    private let maxDepthSamples = 1200          // 안전 상한(20분 @1Hz) — 초과 시 가장 오래된 것 제거

    /// v2.1 (2026-09-22, 전체 점검): **잠수 시작 직전 상태의 스냅샷.** 유효성 필터(최소 시간·수심)에 탈락한
    ///   '잠수'는 기록되지 않는데, 종전에는 그것이 남기는 흔적은 그대로 남았다 — endDive/endManualDive가
    ///   유효성과 무관하게 lastSurfaceAt을 그 시각으로 옮겨 휴식 타이머가 0부터 다시 셌고(히어로 '0:04/2:00'
    ///   호박색, 회복 다이얼 재시작, 다음 서브잠수의 surfaceIntervalBefore도 그 담금부터), beginDive가 비운
    ///   수심·심박 버퍼 때문에 회복 화면이 담금의 2초 곡선을 직전 잠수 옆에 그렸다(STA는 직전 홀드의 심박
    ///   추이와 START HR이 지워졌다). 부이를 잡은 손목이 파도에 1 m 넘게 잠기거나, START/STOP이 3초 안에
    ///   연달아 눌리면 일어난다. 탈락한 잠수는 '없었던 일'로 되돌린다.
    private struct PreDiveSnapshot {
        let lastSurfaceAt: Date?
        let sessionStartedAt: Date?
        let idleEndEmittedAt: Date?
        let sessionMaxDepth: Double
        let depthBuffer: DepthProfileBuffer
        let hrBuffer: [Double]
        let startHeartRate: Int?
        let restAlertFired: Bool   // 2.2: 탈락한 담금이 휴식 알림을 다시 울리거나 지우지 않게
    }
    private var preDiveSnapshot: PreDiveSnapshot?
    /// v2.1 (2026-09-22, 전체 점검 리뷰): **탈락한 담금도 '물에 있었다'는 증거다.** 휴식 타이머는 스냅샷으로 되돌리지만
    ///   30분 idle 창은 이 시각부터 다시 센다 — 되돌림만 하면 파도 담금·짧은 머리 담그기가 idle 창을 더는 늦추지 않아,
    ///   물에서 활동 중인 세션이 첫 수면 복귀 기준으로 끝날 후보가 됐다. 영속하지 않는다(재개 판정은 영속 앵커 그대로).
    private var lastWaterActivityAt: Date?
    /// idle 종료 판정의 기준 시각 — 마지막 수면 복귀(없으면 세션 시작)와 탈락한 담금 중 늦은 쪽.
    private var idleReference: Date? {
        [lastSurfaceAt ?? sessionStartedAt, lastWaterActivityAt].compactMap { $0 }.max()
    }
    /// v2.1 (2026-09-22, 전체 점검): **보류된 수면휴식 부족 경고.** beginDive는 유효성이 정해지기 전에 불리므로,
    ///   거기서 곧바로 경고하면 잠수가 아닌 담금에도 .retry 햅틱과 배너가 떴다. 잠수가 유효성 기준을 확실히
    ///   채운 첫 tick에 1회 발화한다(수심 종목: 3초 경과 + 1.5 m 도달 + 아직 수면 아래 — 이때 이 잠수는 반드시
    ///   기록된다. 수동 종목: 3초 경과). 종전보다 약 2초 늦지만 여전히 하강 초입이다.
    private var pendingShortRestWarning: Event?

    /// v1.1.7 (2026-09): 현재 잠수의 심박을 1Hz로 기록한다(표시 전용).
    ///   호출부(DiveMainView 틱)가 유효한 bpm일 때만 넘긴다. 잠수 중이 아니면 무시한다.
    func recordHeartRate(_ bpm: Int) {
        guard bpm > 20, bpm < 260 else { return }
        guard phase == .diving || isManualDiveActive else { return }
        if startHeartRate == nil { startHeartRate = bpm }
        hrBuffer.append(Double(bpm))
        if hrBuffer.count > maxHRSamples { hrBuffer.removeFirst(hrBuffer.count - maxHRSamples) }
    }

    // MARK: - Input / Event

    struct Input {
        let depth: Double          // m (DepthFilter 출력)
        let velocity: Double       // m/s (양수 = 하강)
        let now: Date              // wall-clock
        let isSensorUnavailable: Bool
        // 새 측정이 한동안 도착하지 않았다(DiveSensorManager.isDepthHeld — 도착 뒤 5 s). 그 초의 값은 이미 받은 측정의 반복이다.
        // 프로파일에는 그대로 남기고(샘플 index = 잠수 시작 후 초) 반복이라고 표시한다 — 최대 수심·알림·수면 판정은 그대로.
        var isDepthHeld: Bool = false
    }

    /// 1Hz tick에서 발생한 이벤트 (DiveMainView가 햅틱/배너로 처리; AlarmEngine 인프라 재사용 예정)
    enum Event: Equatable {
        case diveStarted(index: Int)
        case diveEnded(FreediveSubDive)
        case targetDepthReached(Double)
        case diveTimeLimit(Int)
        case blackoutRisk                 // 상승 주의(구 SWB) — 보조 알림(감지/보장 아님, 사용자 문구는 '상승 주의')
        case surfaceIntervalShort(elapsed: Int, recommended: Int)  // 권장 미만 재하강 (해제 가능 경고)
        case sessionIdleEnd               // 수면 장시간 무활동 → 세션 종료 '후보'(호출부가 물속이면 보류 가능)
        /// v1.1.7 (2026-09, 실기기 전 점검): **조건 없는 강제 종료.** 종전에는 아래 두 경우도
        ///   .sessionIdleEnd로 알렸는데, 호출부가 '물속이면 세션 유지'를 판단하게 되면서
        ///   (1) 죽은 수심 센서와 (2) 폭주한 수동 타이머라는 두 안전망이 함께 무력화됐다 —
        ///   둘 다 '물속'이 정상 상태라 유지 분기를 타 워크아웃·런타임이 영영 살아남는다.
        ///   유휴(보류 가능)와 강제 종료(보류 불가)는 다른 사건이므로 이벤트를 분리한다.
        case sessionForceEnd
        case sensorLost                   // v2.0 (P1): 센서 신호 상실 진입 시 1회 — 즉시 시각/햅틱 경고용
        // 2.2 (2026-09, 프리다이빙 알림): 정보성 — 기본 OFF, 판정은 FreediveAlertPolicy.
        case depthMark(meters: Double)        // 하강 중 N m 표지를 이번 잠수에서 처음 지남
        case diveTimeMark(seconds: Int)       // 수중 N초 경과
        case restTimeReached(seconds: Int)    // 수면 휴식 타이머가 설정 시간에 닿음(휴식마다 1회)

        /// 2.2: 이 이벤트가 난 tick에는 정보 알림(수심·시간 표지)을 미룬다 — 햅틱이 겹치면 경고가 흐려진다.
        ///   `default` 없이 모든 경우를 적는다 — 새 이벤트를 더하면 여기서 분류를 강제받는다(표 테스트가 값을 고정).
        ///   잠수 시작·종료·목표·정보 알림 자신은 같은 tick에 표지와 겹치지 않거나(시작 tick엔 경과 0, 종료 tick은 수면)
        ///   정보 알림 규칙이 따로 다룬다(목표). 세션 종료 두 가지는 이후 tick이 없다.
        var preemptsInformationalAlerts: Bool {
            switch self {
            case .surfaceIntervalShort, .diveTimeLimit, .blackoutRisk, .sensorLost:
                return true
            case .diveStarted, .diveEnded, .targetDepthReached, .sessionIdleEnd, .sessionForceEnd,
                 .depthMark, .diveTimeMark, .restTimeReached:
                return false
            }
        }
    }

    // MARK: - Tick (1Hz)

    @discardableResult
    func tick(_ input: Input) -> [Event] {
        var events: [Event] = []
        currentDepth = max(0, input.depth)

        // v2.0 (P0 후속): 재개 직후 '진행 중이던 잠수' 판정 — 첫 신선한 수심이 아직 잠수 깊이면 같은
        //   잠수를 계속(이중 계수 방지), 수면이면 마지막 관측 시각으로 정직 마감. 신선한 증거가
        //   타임아웃까지 오지 않으면 마감(무한 대기 방지 — 이후 실제 하강은 새 잠수로 정상 감지).
        if let ip = pendingInterruptedDive {
            if !input.isSensorUnavailable {
                pendingInterruptedDive = nil
                pendingInterruptedArmedAt = nil
                if input.depth >= FreediveThresholds.diveStartDepth {
                    resumeInterruptedDive(ip, now: input.now)
                } else {
                    appendInterruptedDive(ip)
                }
            } else if let armed = pendingInterruptedArmedAt,
                      input.now.timeIntervalSince(armed)
                        >= Double(FreediveThresholds.interruptedDiveDecisionTimeoutSec) {
                pendingInterruptedDive = nil
                pendingInterruptedArmedAt = nil
                appendInterruptedDive(ip)
            }
        }

        // 센서 끊김: 스테일 수심으로 잠수 시작/종료를 오감지하지 않도록 감지 타이머만 리셋하고 상태 유지.
        if input.isSensorUnavailable {
            // v2.0 (P1): 끊김 '진입' 시 1회 즉시 이벤트 — 단, **잠수 중(.diving)에만**.
            //   Apple 문서상 수면에서는 depth 샘플이 없고 정지 시 측정 업데이트 자체가 멈출 수 있어,
            //   수면 대기/휴식 중 staleness는 정상이다 — 수면에서 경고하면 입수 전·긴 휴식마다 거짓
            //   빨간 경고+실패 햅틱이 발생한다(P1 오탐). 수면 안전망(idle 종료)은 그대로 동작.
            if phase == .diving, !sensorLostAnnounced {
                sensorLostAnnounced = true
                events.append(.sensorLost)
            }
            pendingStartSince = nil
            pendingSurfaceSince = nil
            swbSince = nil
            // P1 안전망 — v1.2 (2026-06 audit V8, SAFETY-CRITICAL): 잠수 중 센서가 지속 끊기면 수중/수면
            //   전환을 감지할 수 없어 세션이 무한히 .diving으로 남는다(워크아웃/런타임 계속 살아있음).
            //   기존엔 sensorLostEndSec(60s)에 last-known 수심과 무관하게 강제 종료했으나, stale 수심이
            //   깊으면(=다이버가 아직 수중일 수 있음 — DiveSensorManager는 다이빙 중 stale에도 마지막 유효
            //   수심을 유지) 워크아웃/워터락/Extended Runtime이 수중에서 해제되는 P1 버그. 스쿠버
            //   DiveStateEngine absolute-timeout과 동일 문제 → 동일 수정 미러:
            //   (a) last-known 수심이 surfaceDepth 미만(수면 추정)일 때만 sensorLostEndSec 강제 종료.
            //   (b) 깊으면 세션 유지 — 손실 타이머는 계속 누적해 stale 수심이 얕아지는 즉시 발화.
            //   (c) 프리다이브는 감압 의무가 없고 어떤 실제 잠수도 수분을 넘지 않으므로
            //       sensorLostAbsoluteEndSec(20분) 절대 상한에선 수심 무관 종료 — 죽은 센서 영구 고착 방지.
            if phase == .diving {
                if sensorLostSince == nil { sensorLostSince = input.now }
                let lostFor = input.now.timeIntervalSince(sensorLostSince!)
                let lastKnownShallow = input.depth < FreediveThresholds.surfaceDepth
                let shallowForceEnd = lostFor >= Double(FreediveThresholds.sensorLostEndSec) && lastKnownShallow
                let absoluteForceEnd = lostFor >= Double(FreediveThresholds.sensorLostAbsoluteEndSec)
                if shallowForceEnd || absoluteForceEnd {
                    // 진행 중 잠수를 마감(유효하면 서브잠수로 기록 + 프로파일 첨부) 후 세션 종료 — 첫 잠수 중
                    //   끊겨도 "유효 잠수 없음"으로 통째 유실되지 않도록(P1). 마감 시각은 끊김 시작 시점(추적
                    //   가능했던 마지막)으로 — 끊김 구간이 잠수시간에 섞이지 않게.
                    //   incomplete=true로 정상 기록과 구분(P3). endDive가 phase=.surface 전이까지 처리.
                    let lostAt = sensorLostSince!
                    sensorLostSince = nil
                    endDive(surfacedAt: lostAt, events: &events, incomplete: true)
                    events.append(.sessionForceEnd)   // v1.1.7: 죽은 센서 — 보류 불가
                }
            } else if phase == .surface {
                // 센서 끊김 중에도 수면 무활동 idle 자동종료는 동작해야 함 — 안 그러면 센서 끊긴 채 방치된
                //   세션이 영영 종료/저장 안 되고 워크아웃/Extended Runtime이 계속 살아있음(배터리/데이터유실).
                //   하강 감지(신선 depth 필요)만 스킵하고 wall-clock 휴식타이머/idle은 갱신(tickSurface와 동일).
                if let last = lastSurfaceAt {
                    surfaceIntervalElapsed = max(0, input.now.timeIntervalSince(last))
                    recommendedSurfaceInterval = max(
                        lastDiveDuration * settings.surfaceIntervalMultiplier,
                        Double(settings.minSurfaceInterval)
                    )
                }
                checkRestAlert(&events)   // 2.2: 휴식 타이머는 wall-clock — 센서가 끊겨도 유효
                if let idleRef = idleReference,
                   input.now.timeIntervalSince(idleRef) >= Double(FreediveThresholds.sessionIdleEndSec),
                   shouldEmitIdleEnd(at: input.now) {
                    events.append(.sessionIdleEnd)
                }
            }
            return events
        }
        sensorLostSince = nil   // 센서 복귀 — 손실 타이머 리셋
        sensorLostAnnounced = false   // v2.0 (P1): 복귀 → 다음 끊김에 다시 1회 알림

        switch phase {
        case .surface:
            tickSurface(input, &events)
        case .diving:
            tickDiving(input, &events)
        }
        return events
    }

    private func tickSurface(_ input: Input, _ events: inout [Event]) {
        // 수면휴식 경과/권장 갱신 (첫 잠수 후에만 의미 있음 → lastSurfaceAt 기준)
        if let last = lastSurfaceAt {
            surfaceIntervalElapsed = max(0, input.now.timeIntervalSince(last))
            // 권장 = max(직전 잠수시간 × 배수, 하한)
            recommendedSurfaceInterval = max(
                lastDiveDuration * settings.surfaceIntervalMultiplier,
                Double(settings.minSurfaceInterval)
            )
        }
        checkRestAlert(&events)   // 2.2: 휴식 시간 알림(아래 스테일 수심 대기 return보다 먼저)
        // 장시간 무활동 → 세션 종료 후보
        // audit: lastSurfaceAt은 첫 잠수 완료 전까지 nil이라, 잠수 없이 방치된 사전(pre-dive) 세션이
        //   자동 종료되지 않았다. sessionStartedAt을 폴백으로 써서 첫 잠수 전 세션도 idle 임계 후 종료.
        if let idleRef = idleReference,
           input.now.timeIntervalSince(idleRef) >= Double(FreediveThresholds.sessionIdleEndSec),
           shouldEmitIdleEnd(at: input.now) {
            events.append(.sessionIdleEnd)
        }

        // Core Motion이 출수를 확정한 직후에는 마지막 심수 샘플이 잠시 남을 수 있다. 새 입수 이벤트나
        // 신선한 얕은 수심을 확인하기 전까지는 그 스테일 값으로 다음 잠수를 시작하지 않는다.
        if awaitingFreshSurfaceOrSubmersion {
            if input.depth < FreediveThresholds.surfaceDepth {
                awaitingFreshSurfaceOrSubmersion = false
            } else {
                pendingStartSince = nil
                return
            }
        }

        // 하강 시작 감지: diveStartDepth 초과가 sustain 지속
        if input.depth >= FreediveThresholds.diveStartDepth {
            if pendingStartSince == nil { pendingStartSince = input.now }
            let held = input.now.timeIntervalSince(pendingStartSince!)
            if held >= Double(FreediveThresholds.diveStartSustainSec) {
                beginDive(at: pendingStartSince!, events: &events)
            }
        } else {
            pendingStartSince = nil
        }
    }

    private func tickDiving(_ input: Input, _ events: inout [Event]) {
        guard let start = diveStartedAt else { phase = .surface; return }
        currentDiveElapsed = max(0, input.now.timeIntervalSince(start))
        currentDiveMaxDepth = max(currentDiveMaxDepth, input.depth)
        sessionMaxDepth = max(sessionMaxDepth, currentDiveMaxDepth)
        // 수심 프로파일 1Hz 수집 — 매초 남긴다(샘플 index = 잠수 시작 후 초). 건너뛰면 그 뒤 샘플의 시각이 당겨져
        // 내보내기·그래프·평균 수심이 틀리고, 늦게 도착한 측정은 기록에서 빠진다. 새 측정 없이 반복된 초는 표시만 한다 —
        // 아이폰 분석이 그 구간을 측정된 바닥 시간·속도로 읽지 않게.
        appendDepthSample(input.depth, held: input.isDepthHeld)
        flushInProgressIfDue(now: input.now, isManual: false)   // v2.0 (P0 후속): 진행 잠수 5초 주기 영속
        // v2.1 (2026-09-22, 전체 점검): 보류된 휴식 부족 경고 — 이 잠수가 기록될 것이 확실해진 첫 tick에 1회.
        emitShortRestWarningIfConfirmed(depth: input.depth, &events)

        // 상승속도(표시용) — 스쿠버 DiveCoreEngine.swift:94-98 EMA 패턴 미러(alpha 0.3 + 데드존).
        // input.velocity는 +하강 → 상승(상향) 속도 = -velocity. 양수=상승, 0=하강·정지.
        let upMps = -input.velocity
        let alpha = 0.3
        ascentRateEMA = ascentRateEMA * (1.0 - alpha) + upMps * alpha
        // P3: 상승(양수)만 publish — 하강/바닥/정지는 0(속성명·주석과 의미 일치, 음수 노출 방지).
        ascentRate = ascentRateEMA > FreediveThresholds.ascentDisplayDeadzone ? ascentRateEMA : 0

        // 목표 수심 도달 (1회) — 지금 수심으로 판정한다. 최대 수심에는 늦게 온 측정(noteLateMaxDepth)이 섞여,
        // 그것으로 판정하면 이미 지나간 순간의 값이 상승 중에 목표 알림을 울린다.
        var targetFiredThisTick = false   // 2.2: 같은 tick의 간격 표지를 흡수한다(FreediveAlertPolicy)
        if settings.enableTargetAlarm, !targetAlarmFiredThisDive,
           input.depth >= settings.targetDepth {
            targetAlarmFiredThisDive = true
            targetFiredThisTick = true
            events.append(.targetDepthReached(settings.targetDepth))
        }

        // 잠수시간 한계
        if !diveTimeAlarmFiredThisDive, Int(currentDiveElapsed) >= settings.maxDiveTime {
            diveTimeAlarmFiredThisDive = true
            events.append(.diveTimeLimit(settings.maxDiveTime))
        }

        // 얕은수심 블랙아웃(SWB): 상승(velocity 음수=상향) 빠르게 + 위험 수심대 통과
        if settings.enableBlackoutWarning {
            let ascendingFast = (-input.velocity) > FreediveThresholds.swbAscentSpeed
            let nearSurface = input.depth <= FreediveThresholds.swbDangerDepth
            if ascendingFast && nearSurface {
                if swbSince == nil { swbSince = input.now }
                if input.now.timeIntervalSince(swbSince!) >= Double(FreediveThresholds.swbAscentSustainSec) {
                    events.append(.blackoutRisk)
                    swbSince = input.now  // 재무장 (연속 도배 방지: 다음 sustain까지 대기)
                }
            } else {
                swbSince = nil
            }
        }

        // 2.2 (프리다이빙 알림): 수심·시간 표지 — 경고 뒤에 판정해 같은 tick의 경고가 먼저 울리게 한다.
        //   시간 표지는 실제 수중(수면 수심 아래)에서만 — 수면 확정 2초 동안 '잠수 N초'가 울리지 않게.
        evaluateInformationalAlerts(depth: input.depth, submerged: input.depth >= FreediveThresholds.surfaceDepth,
                                    depthPath: true, targetFiredThisTick: targetFiredThisTick, &events)

        // 수면 복귀 → 잠수 종료
        if input.depth < FreediveThresholds.surfaceDepth {
            if pendingSurfaceSince == nil { pendingSurfaceSince = input.now }
            if input.now.timeIntervalSince(pendingSurfaceSince!) >= Double(FreediveThresholds.surfaceSustainSec) {
                endDive(surfacedAt: pendingSurfaceSince!, events: &events)
            }
        } else {
            pendingSurfaceSince = nil
        }
    }

    // MARK: - Transitions

    private func beginDive(at startTime: Date, events: inout [Event], manual: Bool = false) {
        // v2.1 (2026-09-22, 전체 점검): 이 잠수가 유효성 필터에 탈락하면 되돌릴 상태 — 아래에서 바꾸기 **전에** 찍는다.
        preDiveSnapshot = PreDiveSnapshot(
            lastSurfaceAt: lastSurfaceAt,
            sessionStartedAt: sessionStartedAt,
            idleEndEmittedAt: idleEndEmittedAt,
            sessionMaxDepth: sessionMaxDepth,
            depthBuffer: depthBuffer,
            hrBuffer: hrBuffer,
            startHeartRate: startHeartRate,
            restAlertFired: restAlertFired
        )
        idleEndEmittedAt = nil   // v1.1.7: 새 잠수 = idle 종료 후보 해제(다음 휴식에 다시 1회 발화)
        // 수면휴식 부족 경고 (직전 잠수가 있고, 권장 미만에 재하강)
        // v2.1 (2026-09-22, 전체 점검): 여기서 곧바로 내지 않고 **보류**한다 — 이 시점에는 이것이 잠수인지
        //   (유효성 필터를 통과할지) 모른다. 발화는 emitShortRestWarningIfConfirmed(tickDiving / tickManual).
        pendingShortRestWarning = nil
        if diveCount > 0, settings.enableSurfaceIntervalWarning,
           surfaceIntervalElapsed > 0, surfaceIntervalElapsed < recommendedSurfaceInterval {
            pendingShortRestWarning = .surfaceIntervalShort(
                elapsed: Int(surfaceIntervalElapsed),
                recommended: Int(recommendedSurfaceInterval)
            )
        }
        phase = .diving
        diveStartedAt = startTime
        sessionStartedAt = nil           // audit: 첫 잠수 시작 후엔 lastSurfaceAt가 idle 기준 → 폴백 해제
        currentDiveMaxDepth = 0
        currentDiveElapsed = 0
        depthBuffer = DepthProfileBuffer()   // 새 잠수 프로파일 시작
        hrBuffer = []                    // v1.1.7: 심박 추이도 잠수 단위
        startHeartRate = nil
        ascentRate = 0; ascentRateEMA = 0   // 새 잠수 — 상승속도 누산기 초기화
        targetAlarmFiredThisDive = false
        diveTimeAlarmFiredThisDive = false
        diveMarks = FreediveAlertPolicy.DiveMarks()   // 2.2: 표지는 잠수 단위
        restAlertFired = false                        // 2.2: 다음 휴식에서 다시 1회
        swbSince = nil
        pendingSurfaceSince = nil
        pendingStartSince = nil
        // v2.0 (P0 후속): 시작 즉시 1회 영속 — 첫 flush 주기(5초) 전에 죽어도 시작 시각은 남는다.
        inProgressFlushedAt = nil
        flushInProgressIfDue(now: startTime, isManual: manual)
        events.append(.diveStarted(index: diveCount + 1))
    }

    private func endDive(surfacedAt: Date, events: inout [Event], incomplete: Bool = false) {
        clearInProgress()   // v2.0 (P0 후속): 잠수 종료 — 진행 스냅샷 소거(완료 기록은 orphan 경로가 담당)
        let start = diveStartedAt ?? surfacedAt
        let duration = max(0, surfacedAt.timeIntervalSince(start))
        let maxD = currentDiveMaxDepth

        // 유효성: 너무 짧거나 얕으면 카운트 안 함 (파도/노이즈)
        let valid = duration >= Double(FreediveThresholds.minValidDiveSec)
            && maxD >= FreediveThresholds.minValidDiveDepth

        if valid {
            let si = lastSurfaceAt.map { max(0, start.timeIntervalSince($0)) } ?? 0
            var sub = FreediveSubDive(
                index: diveCount + 1,
                maxDepth: maxD,
                duration: duration,
                surfaceIntervalBefore: si
            )
            sub.depthSamples = depthBuffer.samples.isEmpty ? nil : depthBuffer.samples   // 수심 프로파일 첨부
            sub.heldSampleIndices = depthBuffer.heldIndicesOrNil
            // v1.1.7: 최저 심박 첨부 — 시안 STATIC의 LOWEST HR과 로그북 카드가 읽는다.
            if let lowest = hrBuffer.min() { sub.minHR = Int(lowest.rounded()) }
            sub.incomplete = incomplete ? true : nil   // 센서손실/강제종료 마감 표시(정상 기록과 구분)
            sub.startedAt = start                       // v2.0: 실제 시작/종료 시각 보존(추정 금지)
            sub.endedAt = surfacedAt
            subDives.append(sub)
            diveCount += 1
            lastDiveMaxDepth = maxD
            lastDiveDuration = duration
            events.append(.diveEnded(sub))
        }

        // 수면 복귀 — 수면휴식 타이머 리셋
        phase = .surface
        diveStartedAt = nil
        // v2.1 (2026-09-22, 전체 점검): 탈락한 잠수는 휴식 타이머를 리셋하지 않는다 — 시작 전 상태로 되돌린다.
        //   스냅샷이 없는 경로(크래시 재개로 이어 받은 잠수)는 종전대로 이 시각을 수면 복귀로 쓴다.
        if !valid, let snapshot = preDiveSnapshot {
            restorePreDiveState(snapshot, at: surfacedAt)
            lastWaterActivityAt = surfacedAt
        } else {
            lastSurfaceAt = surfacedAt
            surfaceIntervalElapsed = 0
        }
        preDiveSnapshot = nil
        pendingShortRestWarning = nil
        persistOrphanState()   // v1.1.7: lastSurfaceAt 갱신 뒤 영속(위 hydrateInterrupted 주석 참조)
        ascentRate = 0; ascentRateEMA = 0   // 수면 복귀 — 상승속도 0
        currentDiveElapsed = 0
        currentDiveMaxDepth = 0
        pendingStartSince = nil
        pendingSurfaceSince = nil
    }

    /// v2.1 (2026-09-22, 전체 점검): 유효성 필터에 탈락한 잠수를 '없었던 일'로 되돌린다 — preDiveSnapshot 주석.
    ///   휴식 경과는 스냅샷 값이 아니라 **되돌린 수면 복귀 시각부터 지금까지**로 다시 계산한다(첫 수면
    ///   복귀부터 계속 센다). 첫 잠수 전이었다면 수면 복귀가 없으므로 0이고, idle 기준은 세션 시작으로 돌아간다.
    private func restorePreDiveState(_ snapshot: PreDiveSnapshot, at now: Date) {
        lastSurfaceAt = snapshot.lastSurfaceAt
        sessionStartedAt = snapshot.sessionStartedAt
        idleEndEmittedAt = snapshot.idleEndEmittedAt
        sessionMaxDepth = snapshot.sessionMaxDepth
        depthBuffer = snapshot.depthBuffer
        hrBuffer = snapshot.hrBuffer
        startHeartRate = snapshot.startHeartRate
        restAlertFired = snapshot.restAlertFired
        surfaceIntervalElapsed = snapshot.lastSurfaceAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
    }

    /// v2.1 (2026-09-22, 전체 점검): 보류된 수면휴식 부족 경고를, 진행 중인 잠수가 **반드시 기록될** 때 1회 낸다.
    ///   - 수심 종목: 3초(minValidDiveSec) 경과 + 1.5 m(minValidDiveDepth) 도달 + 아직 수면 수심 아래.
    ///     수면 아래에 있으면 종료 시각(수면 도달 시점)은 지금 이후이므로 endDive의 유효성이 보장된다.
    ///   - 수동 종목(STA/DYN/DNF): 3초 경과 — endManualDive의 유효성은 시간만 본다.
    private func emitShortRestWarningIfConfirmed(depth: Double?, _ events: inout [Event]) {
        guard let warning = pendingShortRestWarning else { return }
        guard currentDiveElapsed >= Double(FreediveThresholds.minValidDiveSec) else { return }
        if let depth {
            guard currentDiveMaxDepth >= FreediveThresholds.minValidDiveDepth,
                  depth >= FreediveThresholds.surfaceDepth else { return }
        }
        pendingShortRestWarning = nil
        events.append(warning)
    }

    /// Core Motion이 `notSubmerged`를 보고한 경우 수심 필터의 2초 sustain을 기다리지 않고 수면을 확정한다.
    /// 실제 출수 이벤트이므로 스테일 수심보다 우선하며, 이미 수면이면 no-op이라 중복 이벤트에도 안전하다.
    @discardableResult
    func confirmSurface(now: Date) -> [Event] {
        // v2.0 (P0 후속): 출수 확정은 중단-잠수 판정에도 권위 있는 증거 — 대기 중이면 정직 마감.
        if sessionActive, pendingInterruptedDive != nil {
            resolvePendingInterruptedDive()
        }
        guard sessionActive, phase == .diving else { return [] }
        currentDepth = 0
        awaitingFreshSurfaceOrSubmersion = true
        var events: [Event] = []
        endDive(surfacedAt: now, events: &events)
        return events
    }

    /// Core Motion의 새 `submerged` 이벤트는 실제 재입수의 권위 있는 신호이므로 출수 후 래치를 해제한다.
    /// v2.0 (P0 후속): 중단-잠수 판정 대기 중이면 '아직 수중' 확정 신호 — 같은 잠수를 계속한다.
    func confirmSubmersion(now: Date = Date()) {
        if sessionActive, let ip = pendingInterruptedDive, !ip.isManual {
            pendingInterruptedDive = nil
            pendingInterruptedArmedAt = nil
            resumeInterruptedDive(ip, now: now)
        }
        awaitingFreshSurfaceOrSubmersion = false
    }

    /// 진행 중인 수심 종목 잠수를 즉시 마감(유효성 필터 통과 시 서브잠수로 기록 + 프로파일 첨부).
    /// 센서 손실/Action Button 강제 종료로 .diving 중 세션을 끝낼 때 진행 잠수가 유실되지 않도록(P1).
    /// 진행 중(.diving)이 아니면 no-op이라 이중 기록 안전.
    func forceFinalizeCurrentDive(now: Date) {
        // v2.0 (P0 후속): 재개 판정 대기 중인 중단 잠수도 여기서 정직 마감(세션 종료 경로 요약 누락 방지).
        resolvePendingInterruptedDive()
        guard phase == .diving else { return }
        var events: [Event] = []
        // 센서 끊김 시작 시점이 있으면 그때까지로 마감(끊김 구간 제외), 없으면 now. 강제 종료라 incomplete=true(P3).
        endDive(surfacedAt: sensorLostSince ?? now, events: &events, incomplete: true)
    }

    // 늦게 도착한 HealthKit 측정의 최대 수심을 진행 중인 잠수에 반영한다 — 이 잠수의 최대와 세션 최대만 올린다.
    // 샘플 배열·알림 표지·목표 알림은 건드리지 않는다: 지난 순간의 값이 상승 중에 알림을 다시 울리면 안 된다.
    // 잠수 중이 아니면 버린다(수면에서 받은 값을 다음 잠수의 최대로 넘기지 않는다). 올렸으면 true.
    @discardableResult
    func noteLateMaxDepth(_ depth: Double) -> Bool {
        guard phase == .diving, depth.isFinite, depth > currentDiveMaxDepth else { return false }
        currentDiveMaxDepth = depth
        sessionMaxDepth = max(sessionMaxDepth, depth)
        return true
    }

    // MARK: - Session control

    /// 세션 시작 (수면에서 프리다이브 모드 진입 시)
    /// - Parameter logTag: 이번 세션의 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF) — orphan 복구·로그 기록용 스냅샷.
    func startSession(logTag: String? = nil) {
        Self.clearOrphanState()         // v2.0 (P0): 이전 세션 잔재 제거 — 새 세션이 옛 orphan과 섞이지 않게
        idleEndEmittedAt = nil          // v1.1.7: 새 세션 = idle 래치 초기화
        lastWaterActivityAt = nil
        sessionActive = true            // v2.0: 세션 활성 — updateSettings 잠금
        sessionLogTag = logTag
        phase = .surface
        diveCount = 0
        subDives.removeAll()
        sessionMaxDepth = 0
        lastDiveMaxDepth = 0
        lastDiveDuration = 0
        currentDiveMaxDepth = 0
        currentDiveElapsed = 0
        surfaceIntervalElapsed = 0
        recommendedSurfaceInterval = 0
        diveStartedAt = nil
        lastSurfaceAt = nil
        sessionStartedAt = Date()   // audit: 첫 잠수 전 무활동 idle 종료 기준
        orphanSessionStart = Date() // v1.1.x: 복구 로그용 진짜 시작 시각(세션 내내 유지)
        sessionTimeZone = .capture(at: orphanSessionStart ?? Date(), source: .recordedAtDive)   // 2.2 (lane timezone)
        pendingStartSince = nil
        pendingSurfaceSince = nil
        awaitingFreshSurfaceOrSubmersion = false
        swbSince = nil
        sensorLostSince = nil
        sensorLostAnnounced = false      // v2.0 (P1): 세션 시작 — 센서 끊김 알림 재무장
        depthBuffer = DepthProfileBuffer()
        ascentRate = 0; ascentRateEMA = 0   // 세션 시작 — 상승속도 누산기 초기화
        currentDepth = 0
        pendingInterruptedDive = nil        // v2.0 (P0 후속): 새 세션 — 중단-잠수 판정 상태 초기화
        pendingInterruptedArmedAt = nil
        inProgressFlushedAt = nil
        hrBuffer = []                       // v2.1 (2026-09-22, 전체 점검): 새 세션 — 이전 세션의 심박·스냅샷·보류 경고를 넘기지 않는다
        startHeartRate = nil
        preDiveSnapshot = nil
        pendingShortRestWarning = nil
        diveMarks = FreediveAlertPolicy.DiveMarks()   // 2.2
        restAlertFired = false
        persistSessionMeta()   // v2.0 (P0): 세션 시작 즉시 영속 — 첫 잠수 도중 프로세스 사망에도 세션 재개 가능
    }

    /// v2.0: 세션 종료 — sessionActive 해제(updateSettings 잠금 해제). finalize 후 뷰가 호출.
    /// ⚠️ 중단-잠수 판정 대기가 남아 있으면 여기서 마감하지 않고 버린다 — 요약(sessionSummary)은 이미
    ///   확정됐고, 지금 append하면 finalize가 지운 orphan 블롭이 되살아나 다음 실행에 유령 세션이 된다.
    ///   호출 순서 계약: 뷰는 forceFinalizeCurrentDive(또는 resolvePendingInterruptedDive) → sessionSummary
    ///   → endSession 순서로 호출한다(DiveMainView.endFreediveSession).
    func endSession() {
        pendingInterruptedDive = nil
        pendingInterruptedArmedAt = nil
        clearInProgress()
        sessionActive = false
        UserDefaults.standard.set(false, forKey: Self.sessionActiveKey)   // v2.0 (P0): 재개 대상 아님 표시
    }

    /// 세션 종료 시 집계 스냅샷 (finalizeFreediveEnd에서 DiveLog로 변환)
    struct SessionSummary {
        let diveCount: Int
        let sessionMaxDepth: Double
        let longestDive: TimeInterval
        let totalDiveTime: TimeInterval
        let subDives: [FreediveSubDive]
        // v2.0: 실제 세션 시각 — 합산-추정 금지. totalSurfaceRestTime = 경과 − 총잠수시간.
        let startedAt: Date
        let endedAt: Date
        let totalSurfaceRestTime: TimeInterval
        let disciplineTag: String?
        /// 2.2 (lane timezone): 세션 시작 시의 시간대(2.2 이전에 시작한 세션을 재개했으면 nil).
        var timeZone: DiveTimeZoneStamp? = nil
    }

    func sessionSummary(endedAt: Date = Date()) -> SessionSummary {
        // 저장 maxDepth는 '기록된 유효 서브잠수' 기준으로 — 유효성 필터에 탈락한(너무 짧은) 잠수의
        // 일시 최대수심이 어떤 기록된 서브잠수보다 깊게 남는 불일치 방지.
        let recordedMax = subDives.map(\.maxDepth).max() ?? sessionMaxDepth
        let totalDive = subDives.reduce(0) { $0 + $1.duration }
        // v2.0: 실제 시작 시각(startSession에서 기록, 세션 내내 유지). 종료는 호출 시점(실제).
        let start = orphanSessionStart ?? sessionStartedAt ?? endedAt
        let elapsed = max(0, endedAt.timeIntervalSince(start))
        return SessionSummary(
            diveCount: diveCount,
            sessionMaxDepth: recordedMax,
            longestDive: subDives.map(\.duration).max() ?? 0,
            totalDiveTime: totalDive,
            subDives: subDives,
            startedAt: start,
            endedAt: endedAt,
            totalSurfaceRestTime: max(0, elapsed - totalDive),
            disciplineTag: sessionLogTag,
            timeZone: sessionTimeZone
        )
    }

    // MARK: - DYN/DNF 랩 거리 (수동 입력 — 실측만 기록)

    /// v2.0: 직전 완료 잠수에 랩 수 기록 — distance = poolLength × laps.
    /// laps == 0 은 기록 취소(전부 nil). 진행 중(.diving)이거나 기록된 잠수가 없으면 no-op.
    /// ⚠️ 워치 모션으로 거리를 '측정'하지 않는다 — 풀 길이 × 랩(사용자 입력)만이 유일한 거리 소스.
    @discardableResult
    func setLapsForLastDive(_ laps: Int, poolLength: Double, poolIsYards: Bool = false) -> FreediveSubDive? {
        guard phase == .surface, !subDives.isEmpty, laps >= 0, poolLength > 0 else { return nil }
        var sub = subDives[subDives.count - 1]
        if laps == 0 {
            sub.lapCount = nil
            sub.poolLength = nil
            sub.poolIsYards = nil
            sub.distance = nil
        } else {
            sub.lapCount = laps
            sub.poolLength = poolLength
            // v1.1.7: 저장은 m 고정, 표시 단위만 기록해 아이폰이 다이버가 센 숫자를 그대로 보여준다.
            sub.poolIsYards = poolIsYards ? true : nil
            sub.distance = Double(laps) * poolLength
        }
        subDives[subDives.count - 1] = sub
        persistOrphanState()   // 랩 기록도 크래시 복구에 포함
        return sub
    }

    // MARK: - Manual control (STA / DYN — 수심 센서 미사용)
    //
    // STA(정적)·DYN(다이나믹)은 수심 변화가 없어 자동 감지가 불가능하다.
    // 사용자가 화면을 탭해 직접 시작/정지하고, 그 사이 경과를 잠수 1회로 기록한다.
    // depth 종목의 beginDive/endDive와 동일한 집계 규칙(유효성 필터·휴식 타이머)을 재사용한다.

    /// 현재 수동 잠수 진행 중 여부 (UI 토글 표시용)
    var isManualDiveActive: Bool { phase == .diving }

    /// STA/DYN 수동 잠수 시작 (탭) — beginDive가 만든 이벤트를 **돌려준다**.
    ///
    /// v1.1.7 (2026-09, 실기기 전 감사): 종전에는 events를 지역 변수에 받고 버렸다. beginDive는
    ///   수면휴식이 권장치 미만일 때 .surfaceIntervalShort를 내는데, 수심 종목만 그 경고를 받고
    ///   STA/DYN/DNF는 한 번도 받지 못했다 — 반복 무호흡에서 휴식 부족은 바로 그 종목들의
    ///   위험 요인이다. 호출부(toggleFreediveManualTimer)가 이 결과를 handleFreediveEvent에 넘긴다.
    /// v2.1 (2026-09-22, 전체 점검): 휴식 부족 경고는 이제 여기서 나오지 않는다 — beginDive가 보류하고, 홀드가
    ///   3초(minValidDiveSec)를 넘긴 첫 tickManual이 낸다(START/STOP 연타는 기록되지 않는 '홀드'라 경고도 없다).
    ///   tickManual의 결과도 호출부가 handleFreediveEvent로 넘기므로 STA/DYN/DNF가 경고를 잃지 않는다.
    ///   이 함수가 돌려주는 것은 .diveStarted다.
    @discardableResult
    func startManualDive(now: Date) -> [Event] {
        guard phase == .surface else { return [] }
        var events: [Event] = []
        beginDive(at: now, events: &events, manual: true)
        return events
    }

    /// STA/DYN 수동 잠수 정지 (탭) — 유효 시 서브잠수로 기록 (DYN은 수집된 수심/프로파일 첨부)
    @discardableResult
    func endManualDive(now: Date, distance: Double? = nil, incomplete: Bool = false) -> FreediveSubDive? {
        guard phase == .diving, let start = diveStartedAt else { return nil }
        clearInProgress()   // v2.0 (P0 후속): 수동 잠수 종료 — 진행 스냅샷 소거
        let duration = max(0, now.timeIntervalSince(start))
        let valid = duration >= Double(FreediveThresholds.minValidDiveSec)
        var result: FreediveSubDive? = nil
        if valid {
            let si = lastSurfaceAt.map { max(0, start.timeIntervalSince($0)) } ?? 0
            var sub = FreediveSubDive(
                index: diveCount + 1,
                maxDepth: currentDiveMaxDepth,   // DYN: tickManual(captureDepth)로 수집된 실제 max / STA: 0
                duration: duration,
                surfaceIntervalBefore: si,
                distance: distance               // ⚠️ 실측(랩×풀길이)만 — 목표거리 전달 금지(setLapsForLastDive 사용)
            )
            sub.depthSamples = depthBuffer.samples.isEmpty ? nil : depthBuffer.samples   // DYN 수심 프로파일
            sub.heldSampleIndices = depthBuffer.heldIndicesOrNil
            if let lowest = hrBuffer.min() { sub.minHR = Int(lowest.rounded()) }   // v1.1.7
            sub.incomplete = incomplete ? true : nil   // 안전상한 강제 마감 표시(정상 기록과 구분)
            sub.startedAt = start                       // v2.0: 실제 시작/종료 시각 보존(추정 금지)
            sub.endedAt = now
            subDives.append(sub)
            diveCount += 1
            lastDiveMaxDepth = currentDiveMaxDepth
            lastDiveDuration = duration
            result = sub
        }
        phase = .surface
        diveStartedAt = nil
        // v2.1 (2026-09-22, 전체 점검): 3초 미만(START/STOP 연타·젖은 손 더블탭)은 기록되지 않으므로 휴식 타이머·
        //   직전 홀드의 심박 추이도 건드리지 않는다 — endDive와 같은 규칙(preDiveSnapshot 주석).
        if !valid, let snapshot = preDiveSnapshot {
            restorePreDiveState(snapshot, at: now)
            lastWaterActivityAt = now
        } else {
            lastSurfaceAt = now
            surfaceIntervalElapsed = 0
        }
        preDiveSnapshot = nil
        pendingShortRestWarning = nil
        persistOrphanState()   // v1.1.7: lastSurfaceAt 갱신 뒤 영속(위 hydrateInterrupted 주석 참조)
        currentDiveElapsed = 0
        currentDiveMaxDepth = 0
        currentDepth = 0
        return result
    }

    /// STA/DYN용 1Hz tick. DYN(captureDepth=true)은 현재/최대 수심 + 1Hz 프로파일을 수집.
    /// 수면 휴식 중 장시간 무활동이면 .sessionIdleEnd를 emit(P2) — depth tickSurface와 동일하게
    /// STA/DYN 수동 세션도 잊고 방치 시 divingActive/Extended Runtime/workout이 무한 유지되는 것 방지.
    /// v2.0 (P2): isSensorUnavailable — 끊긴 센서의 스테일 수심이 최대수심/프로파일에 계속 기록되지 않게
    /// 수심 수집을 중단하고, DYN/DNF(captureDepth)에서는 .sensorLost를 1회 emit(복귀 시 재무장).
    @discardableResult
    func tickManual(now: Date, depth: Double = 0, captureDepth: Bool = false, distance: Double? = nil,
                    isSensorUnavailable: Bool = false, isDepthHeld: Bool = false) -> [Event] {
        var events: [Event] = []
        if isSensorUnavailable {
            // v2.0 (P1 오탐 수정): 수면 휴식 중 staleness는 정상(Apple 문서) — **수영 중(.diving)에만** 1회 경고.
            if captureDepth, phase == .diving, !sensorLostAnnounced {
                sensorLostAnnounced = true
                events.append(.sensorLost)
            }
        } else {
            sensorLostAnnounced = false   // 복귀 → 다음 끊김에 다시 1회
        }
        if phase == .diving, let start = diveStartedAt {
            currentDiveElapsed = max(0, now.timeIntervalSince(start))
            emitShortRestWarningIfConfirmed(depth: nil, &events)   // v2.1 (2026-09-22, 전체 점검): 보류된 휴식 부족 경고
            if captureDepth, !isSensorUnavailable {
                currentDepth = max(0, depth)
                currentDiveMaxDepth = max(currentDiveMaxDepth, currentDepth)
                sessionMaxDepth = max(sessionMaxDepth, currentDiveMaxDepth)
                appendDepthSample(currentDepth, held: isDepthHeld)   // 매초 남기고 반복만 표시한다(tickDiving과 같은 규칙)
            }
            flushInProgressIfDue(now: now, isManual: true)   // v2.0 (P0 후속): 진행 타이머 5초 주기 영속
            // 실행 중 타이머 방치/착용 해제 안전망: 어떤 실제 STA/DYN 시도보다 긴 상한 초과 시 강제 마감
            //   (incomplete) + 세션 종료 emit → Extended Runtime/workout 무한 유지 + 비정상 장기 기록 방지.
            if currentDiveElapsed >= Double(FreediveThresholds.manualMaxDiveSec) {
                endManualDive(now: now, distance: distance, incomplete: true)   // DYN 목표거리 보존
                events.append(.sessionForceEnd)   // v1.1.7: 폭주한 수동 타이머 — 보류 불가
            } else if !isSensorUnavailable {
                // 2.2: 수동 타이머가 곧 '수중'. 센서 끊김(전체 화면 경고) 중엔 미룬다 — evaluateInformationalAlerts 주석.
                evaluateInformationalAlerts(depth: nil, submerged: true, depthPath: false,
                                            targetFiredThisTick: false, &events)
            }
        } else {
            // 수면 휴식 (수동 타이머 정지 상태)
            if captureDepth, !isSensorUnavailable { currentDepth = max(0, depth) }
            if let last = lastSurfaceAt {
                surfaceIntervalElapsed = max(0, now.timeIntervalSince(last))
                recommendedSurfaceInterval = max(
                    lastDiveDuration * settings.surfaceIntervalMultiplier,
                    Double(settings.minSurfaceInterval)
                )
            }
            checkRestAlert(&events)   // 2.2: 휴식 시간 알림
            // P2: 장시간 무활동 → 세션 종료 후보. lastSurfaceAt이 없으면(첫 잠수 전) sessionStartedAt 폴백.
            if let idleRef = idleReference,
               now.timeIntervalSince(idleRef) >= Double(FreediveThresholds.sessionIdleEndSec),
               shouldEmitIdleEnd(at: now) {
                events.append(.sessionIdleEnd)
            }
        }
        return events
    }

    // MARK: - 2.2 정보 알림 (판정은 FreediveAlertPolicy — 여기는 상태 보관과 이벤트 변환만)

    /// 이번 세션이 STA인가 — STA 목표 시간 알림(뷰가 발화)과 시간 표지가 겹치지 않게 예약하는 데만 쓴다.
    private var isStaticSession: Bool {
        sessionLogTag == FreediveDiscipline.staticApnea.logTag(depthStyle: .cwt)
    }

    private func alertConfig(depthPath: Bool) -> FreediveAlertPolicy.Config {
        FreediveAlertPolicy.Config(settings: settings, depthPath: depthPath,
                                   staticTarget: !depthPath && isStaticSession)
    }

    /// 수중 tick의 정보 알림 판정. STA/DYN/DNF는 수동 타이머가 곧 '수중'이고 수심 표지는 수심 종목 전용이다.
    ///   (2.2 리뷰) 수심을 기록하는 DYN/DNF에서 센서가 끊기면 뷰가 전체 화면 'NO DEPTH SENSOR'를 덮는다 — tickManual은
    ///   그 tick에 이것을 부르지 않는다(소진하지 않고 미룬다). 센서가 돌아오면 가장 최근 시간 표지 하나만 울린다.
    ///   수심 경로도 센서가 끊긴 tick은 tickDiving에 닿지 않으므로 같은 규칙이다.
    private func evaluateInformationalAlerts(depth: Double?, submerged: Bool, depthPath: Bool,
                                             targetFiredThisTick: Bool, _ events: inout [Event]) {
        let decision = FreediveAlertPolicy.evaluate(
            depth: depth, elapsed: currentDiveElapsed, submerged: submerged,
            config: alertConfig(depthPath: depthPath), marks: diveMarks,
            targetFiredThisTick: targetFiredThisTick,
            targetAnnounced: depthPath && targetAlarmFiredThisDive,
            warningThisTick: events.contains(where: { $0.preemptsInformationalAlerts }))
        diveMarks = decision.marks
        switch decision.alert {
        case .depthMark(let meters): events.append(.depthMark(meters: meters))
        case .timeMark(let seconds): events.append(.diveTimeMark(seconds: seconds))
        case nil: break
        }
    }

    /// 휴식 알림 시각(초) — 사용자 타이머, 단 휴식 부족 경고가 켜져 있으면 그 경고가 비교하는 권장 휴식보다 이르지 않게
    ///   (FreediveAlertPolicy.effectiveRestAlertSec). 권장은 세 수면 경로가 매 tick 갱신하는 recommendedSurfaceInterval과
    ///   같은 식으로 직접 계산한다 — 재개 직후(아직 갱신 전)에도 같은 값이 나오게.
    private var effectiveRestAlertSec: Int? {
        let recommended = settings.enableSurfaceIntervalWarning
            ? max(lastDiveDuration * settings.surfaceIntervalMultiplier, Double(settings.minSurfaceInterval))
            : nil
        return FreediveAlertPolicy.effectiveRestAlertSec(restAlertSec: alertConfig(depthPath: false).restAlertSec,
                                                         recommendedRest: recommended)
    }

    /// 수면 휴식 알림 — 세 수면 경로(tickSurface · 센서 끊김 수면 · tickManual 휴식)가 휴식 경과를 갱신한 직후 부른다.
    private func checkRestAlert(_ events: inout [Event]) {
        let target = effectiveRestAlertSec
        guard FreediveAlertPolicy.restAlertDue(restElapsed: surfaceIntervalElapsed, restAlertSec: target,
                                               hasRestTimer: lastSurfaceAt != nil,
                                               alreadyFired: restAlertFired), let seconds = target else { return }
        restAlertFired = true
        events.append(.restTimeReached(seconds: seconds))
    }

    /// idle 자동종료 emit 게이트 — idle 창마다 최대 1회. true면 발화 시각을 기록한다.
    private func shouldEmitIdleEnd(at now: Date) -> Bool {
        if let last = idleEndEmittedAt,
           now.timeIntervalSince(last) < Double(FreediveThresholds.sessionIdleEndSec) {
            return false
        }
        idleEndEmittedAt = now
        return true
    }

    // MARK: - Depth profile

    /// 현재 잠수의 수심 프로파일에 1Hz 샘플 추가(안전 상한 초과 시 가장 오래된 것 제거).
    private func appendDepthSample(_ d: Double, held: Bool) {
        depthBuffer.append(max(0, d), held: held, capacity: maxDepthSamples)
    }
}

// 현재 잠수의 1 Hz 프로파일 — 수심과, 그 초가 이미 받은 측정의 반복인지(반복인 샘플의 index).
nonisolated struct DepthProfileBuffer: Equatable {
    private(set) var samples: [Double] = []
    private(set) var heldIndices: [Int] = []

    init() {}

    // 영속 스냅샷에서 되살린다. 범위를 벗어난 index는 버린다.
    init(samples: [Double], heldIndices: [Int]) {
        self.samples = samples
        self.heldIndices = heldIndices.filter { samples.indices.contains($0) }
    }

    var heldIndicesOrNil: [Int]? { heldIndices.isEmpty ? nil : heldIndices }

    // 상한을 넘으면 가장 오래된 샘플을 버린다 — 표시한 index도 한 칸씩 당긴다.
    mutating func append(_ depth: Double, held: Bool, capacity: Int) {
        samples.append(depth)
        if held { heldIndices.append(samples.count - 1) }
        if samples.count > capacity {
            samples.removeFirst()
            heldIndices = heldIndices.compactMap { $0 > 0 ? $0 - 1 : nil }
        }
    }
}
