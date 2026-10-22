import Foundation
import SwiftData
import CoreLocation
import Combine

#if os(watchOS)

// MARK: - Retention Cleanup Summary (v1.2 (2026-06 실사용 잔여))

/// 보존 정리 미리보기/결과 — 대상 레코드 수와 확보(예상) 바이트.
/// nonisolated: 단순 값 타입 (Models.swift의 value type 컨벤션과 동일).
nonisolated struct RetentionCleanupSummary {
    let recordCount: Int
    let estimatedBytes: Int
}

// MARK: - Dive Log Store (SwiftData Manager)

@MainActor
class DiveLogStore: ObservableObject {
    static let shared = DiveLogStore()

    private var modelContext: ModelContext?

    @Published var lastDive: DiveLogRecord?

    /// v4.0.1 (Apr 28): 모든 재시도 실패 후 UserDefaults 백업으로만 보관된 다이빙 수.
    /// > 0이면 UI에 경고 배너 표시 (사용자가 수동으로 iCloud/저장소 문제 해결할 수 있도록).
    @Published var unsavedDivesCount: Int = 0

    /// v4.0.1: 마지막 저장 실패 메시지 (사용자 표시용).
    @Published var lastSaveErrorMessage: String? = nil

    // MARK: - Retry Infrastructure

    /// Serializable snapshot of a dive log save request. Used for retry queue
    /// and UserDefaults backup when SwiftData persistence fails.
    /// v2.1 (2026-09-22, 전체 점검): private → internal — 구 빌드 백업 JSON(diveNumber 키 없음)이 그대로
    ///   디코드되는지 테스트가 직접 확인한다(Audit21W4watchlauncherlogbookTests). 큐 자체(pendingSaves)는 여전히 private.
    struct PendingDiveLog: Codable {
        let startTime: Date
        let endTime: Date
        let duration: TimeInterval
        let diveMode: String
        let maxDepth: Double
        let avgDepth: Double
        let temperature: Double
        let maxAscentRate: Double
        let ndlMin: Int
        let entryLatitude: Double?
        let entryLongitude: Double?
        // v1.1.7 (2차 감사): var — 출수 GPS는 다이브 종료 30초 뒤 비동기로 확정되므로, 저장이 지연된
        //   대기 항목에 나중에 실어 줄 수 있어야 한다(updateLatestDiveRoute 참조).
        var exitLatitude: Double?
        var exitLongitude: Double?
        let depthSamples: [DepthSampleRecord]
        let heartRateSamples: [HeartSampleRecord]
        let id: UUID
        /// v4.0.8 (audit fix S3): 안전정지 완료 여부 — 옵셔널이라 기존 backup 디코드 시 nil로 자동 처리.
        var safetyStopCompleted: Bool? = nil
        /// Estimated Dive Route — 옵셔널이라 기존 backup 디코드 시 nil로 자동 처리
        var routeSamples: [DiveRouteSample]? = nil
        var routeMetrics: DiveRouteMetrics? = nil
        /// v1.2: 프리다이브 서브잠수 — 옵셔널이라 기존 backup 디코드 시 nil로 자동 처리
        var freediveSubDives: [FreediveSubDive]? = nil
        /// v2.0: 액션 버튼 지점 표시 — 옵셔널이라 기존 backup 디코드 안전
        var markers: [DiveMarker]? = nil
        /// v2.0: 프리다이브 세션 메타(종목 태그 + 총 수면휴식) — 옵셔널이라 기존 backup 디코드 안전
        var freediveDiscipline: String? = nil
        var freediveSurfaceRestTime: Double? = nil
        /// v1.1.4 (2026-07): 리치 필드 — 폴백 재전송에서도 무손실 보존(옵셔널이라 기존 backup 디코드 안전)
        var tankConfig: TankConfig? = nil
        var noFlyUntil: Date? = nil
        var gfLow: Int? = nil
        var gfHigh: Int? = nil
        var decoRequired: Bool? = nil
        var avgSAC: Double? = nil
        var startBar: Double? = nil
        var endBar: Double? = nil
        /// v2.2 (lane B): 산소 노출(종료 CNS % · 이번 다이브 OTU) — 옵셔널이라 구 백업(키 없음)은 nil로 디코드된다
        ///   (합성 디코더는 Optional에 decodeIfPresent를 쓴다 — OxygenExposureTrackingTests가 구 백업 JSON으로 고정).
        var cnsPercent: Double? = nil
        var otu: Double? = nil
        /// 2.2 (lane timezone): 다이브(세션) 시작 시의 시간대. 옵셔널이라 구 백업(키 없음)은 nil로 디코드되고,
        ///   DiveTimeZoneStamp의 디코더는 필드마다 관대하다(모르는 출처 = nil) — 백업 한 건이 통째로 버려지지 않는다.
        var timeZone: DiveTimeZoneStamp? = nil
        /// v2.2 (cns 레인): ppO₂가 CNS 모델 범위를 넘은 적이 있는가 — 옵셔널이라 구 백업(키 없음)은 nil로 디코드된다.
        var o2ModelRangeExceeded: Bool? = nil
        /// v2.1 (2026-09-22, 전체 점검): 이 다이브의 로그 번호 — **처음 저장을 시도할 때 한 번** 정하고 재시도·
        ///   백업 flush가 그대로 쓴다. 종전에는 저장이 성공하는 순간의 '레코드 수 + 1'이라, 나중 실행에서 flush된
        ///   백업이 그 사이 저장된 다이브보다 뒤 번호를 받았다. 옵셔널이라 구 백업(키 없음)은 nil로 디코드 →
        ///   첫 시도에서 번호를 받는다.
        var diveNumber: Int? = nil
    }

    /// In-memory retry queue. Kept in memory during the session so that an
    /// in-flight retry is never lost even if the final backup write fails.
    private var pendingSaves: [PendingDiveLog] = []

    /// 진행 중인 재시도 Task를 pending.id별로 보관 — 성공/수동재시도 시 취소해
    /// 같은 다이브가 중복 저장되는 것을 막는다(H7).
    private var retryTasks: [UUID: Task<Void, Never>] = [:]

    /// Retry delays in seconds: 5s, 15s, 60s (max 3 attempts).
    private let retryDelays: [TimeInterval] = [5, 15, 60]

    private static let backupKey = "DiveLogStore.pendingBackupLogs.v1"
    /// v4.0.2 (Apr 28): iPhone으로 전송 완료된 로그 ID 집합. UserDefaults에 영구 저장.
    /// SwiftData 마이그레이션 회피 + 단순 lookup 보장.
    private static let syncedIDsKey = "DiveLogStore.syncedToiPhoneIDs.v1"
    /// v1.1.7 (2차 감사): '경로(1Hz 수심 포함)를 담은 페이로드'가 iPhone에 도달한 로그 id 집합.
    ///   syncedIDsKey는 route 부착 '이전'의 첫 전송으로도 찍히므로 보존 정리의 근거가 될 수 없다.
    private static let routeSyncedIDsKey = "DiveLogStore.routeSyncedToiPhoneIDs.v1"
    /// 원격 계정 삭제가 ModelContext 준비 전이거나 save 실패 중 도착했을 때 다음 configure에서 재시도.
    private static let pendingDeleteAllKey = "DiveLogStore.pendingDeleteAll.v1"

    init() {
        attemptRecoverBackupLogs()
    }

    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
        if UserDefaults.standard.bool(forKey: Self.pendingDeleteAllKey) {
            diveLog("🔁 DiveLogStore: 보류된 계정 전체 삭제 재시도")
            guard deleteAllLogs() else {
                // 삭제가 실패한 세션에서 backup flush/sync를 계속하면 삭제 대상 로그를
                // 다시 저장·전송한다. pending flag를 남기고 configure 후속 작업을 중단한다.
                return
            }
        }
        loadLastDive()
        // 2.2 (lane timezone): 2.2 이전 레코드의 시간대를 이 워치의 지금 시간대로 한 번 고정(추정, 절대 시각 불변).
        Self.stampLegacyRecordTimeZones(in: modelContext)
        // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 산소 노출 장부가 없으면(2.1.x에서 올라온 첫 실행 등) 최근 로그로 다시 계산한다.
        restoreOxygenLedgerIfNeeded()
        // Context is now available — retry any backup logs we restored pre-context.
        if !pendingSaves.isEmpty {
            diveLog("🔁 DiveLogStore: \(pendingSaves.count) pending log(s) awaiting save after context ready")
            flushPendingSaves()
        }
        // v4.0.2: 미동기화 로그 검사 → iPhone 전송 (Watch 재부팅 후 누락 방지)
        Task { @MainActor in
            // WCSession 활성화까지 잠시 대기 (앱 시작 직후엔 inactive)
            try? await Task.sleep(nanoseconds: 2_000_000_000) // 2s
            self.syncUnsyncedToiPhone()
        }
    }

    // MARK: - Save

    @discardableResult
    func saveDiveLog(
        startTime: Date,
        endTime: Date,
        duration: TimeInterval,
        diveMode: String,
        maxDepth: Double,
        avgDepth: Double,
        temperature: Double,
        maxAscentRate: Double,
        ndlMin: Int,
        entryCoordinate: DiveCoordinate?,
        exitCoordinate: DiveCoordinate?,
        depthSamples: [DepthSampleRecord],
        heartRateSamples: [HeartSampleRecord],
        safetyStopCompleted: Bool? = nil,  // v4.0.8 (audit fix S3)
        routeSamples: [DiveRouteSample]? = nil,
        routeMetrics: DiveRouteMetrics? = nil,
        freediveSubDives: [FreediveSubDive]? = nil,  // v1.2
        markers: [DiveMarker]? = nil,                // v2.0: 다이빙 중 액션 버튼 지점 표시
        freediveDiscipline: String? = nil,           // v2.0: 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF)
        freediveSurfaceRestTime: Double? = nil,      // v2.0: 총 수면휴식(s)
        // v1.1.4 (2026-07, 데이터손실 수정): 리치 필드 — 폴백 재전송 무손실 보존용
        tankConfig: TankConfig? = nil,
        noFlyUntil: Date? = nil,
        gfLow: Int? = nil,
        gfHigh: Int? = nil,
        decoRequired: Bool? = nil,
        avgSAC: Double? = nil,
        startBar: Double? = nil,
        endBar: Double? = nil,
        cnsPercent: Double? = nil,   // v2.2 (lane B): 산소 노출
        otu: Double? = nil,
        o2ModelRangeExceeded: Bool? = nil,   // v2.2 (cns 레인)
        // 2.2 (lane timezone): 다이브(세션) 시작 시 기록한 시간대 — 기본값을 두지 않는다. 새 저장 경로가 이 값을 빠뜨리면
        //   컴파일이 막혀야 한다(기본값이 있으면 '모름'이 조용히 저장된다). 통합 w1: 기본값 없는 마지막 매개변수로 둔다.
        timeZone: DiveTimeZoneStamp
    ) -> UUID {
        // v1.2 (2026-06 P2 fix): 저장한 record의 canonical id를 반환 — 호출부가 lastDive?.id를
        //   다시 읽지 않게 해, 저장 실패로 lastDive가 '이전 다이브'일 때 route/출수GPS가 엉뚱한
        //   레코드에 부착돼 과거 다이브를 손상시키던 것을 방지. pending.id는 재시도에서도 보존돼
        //   결국 이 id로 저장되므로, 즉시 저장 실패 시에도 부착 대상 id가 정확하다.
        let recordID = UUID()
        var pending = PendingDiveLog(
            startTime: startTime,
            endTime: endTime,
            duration: duration,
            diveMode: diveMode,
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            temperature: temperature,
            maxAscentRate: maxAscentRate,
            ndlMin: ndlMin,
            entryLatitude: entryCoordinate?.latitude,
            entryLongitude: entryCoordinate?.longitude,
            exitLatitude: exitCoordinate?.latitude,
            exitLongitude: exitCoordinate?.longitude,
            depthSamples: depthSamples,
            heartRateSamples: heartRateSamples,
            id: recordID,
            safetyStopCompleted: safetyStopCompleted,
            routeSamples: routeSamples,
            routeMetrics: routeMetrics,
            freediveSubDives: freediveSubDives,
            markers: markers,
            freediveDiscipline: freediveDiscipline,               // v2.0
            freediveSurfaceRestTime: freediveSurfaceRestTime,     // v2.0
            tankConfig: tankConfig,
            noFlyUntil: noFlyUntil,
            gfLow: gfLow,
            gfHigh: gfHigh,
            decoRequired: decoRequired,
            avgSAC: avgSAC,
            startBar: startBar,
            endBar: endBar,
            cnsPercent: cnsPercent,
            otu: otu,
            o2ModelRangeExceeded: o2ModelRangeExceeded
        )
        pending.timeZone = timeZone   // 2.2 (lane timezone): 다이브(세션) 시작 시의 시간대

        attemptSave(pending, attempt: 0)
        return recordID
    }

    // MARK: - Retry Logic

    /// Attempts to persist a pending dive log. On failure, schedules retries
    /// using `retryDelays`. If all retries fail, backs up to UserDefaults.
    private func attemptSave(_ queued: PendingDiveLog, attempt: Int) {
        guard let context = modelContext else {
            diveLog("❌ DiveLogStore: No model context — queuing for later")
            enqueuePending(queued)
            persistBackup()
            return
        }

        // v2.1 (2026-09-22, 전체 점검): 로그 번호는 '레코드 수 + 1'이 아니라 **지금까지 쓴 가장 큰 번호 + 1**이다.
        //   삭제는 다른 레코드를 재번호하지 않으므로, #1…#5에서 #2를 지우면 수가 4가 되어 다음 다이브가 #5로
        //   저장됐다 — 목록과 상세 제목에 '#5'가 둘. 다이버는 이 번호로 종이 로그·아이폰과 대조한다.
        //   번호는 한 번만 정해 PendingDiveLog에 싣는다(재시도가 뒤 번호를 받지 않게). 대기 중인 다이브가
        //   이미 받은 번호도 '쓴 번호'로 센다. 새 영속 키는 만들지 않는다(최초 실행 purge 목록 불변).
        let diveNumber = queued.diveNumber ?? nextDiveNumber(in: context)
        var pending = queued
        // 리뷰 반영(2026-09-22): 인메모리 폴백 스토어에서는 번호를 백업에 새기지 않는다 — 빈 RAM 스토어로 계산한 번호라
        //   다음 정상 실행의 flush가 이미 쓰인 번호(예: #1)를 그대로 가져가 번호가 겹친다. 그때는 실제 스토어로 다시 정한다.
        if !SwiftDataStoreHealth.isEphemeral {
            pending.diveNumber = diveNumber
            rememberDiveNumber(diveNumber, for: pending.id)
        }

        // 멱등성(H7): 같은 id로 이미 저장된 레코드가 있으면 중복 insert 금지.
        //   (지연 재시도 Task + 사용자 수동 재시도가 같은 pending을 저장하려는 경합 방어)
        let pendingID = pending.id
        if let existing = try? context.fetch(
            FetchDescriptor<DiveLogRecord>(predicate: #Predicate { $0.id == pendingID })
        ).first {
            diveLog("ℹ️ DiveLogRecord \(pendingID) already persisted — skipping duplicate save")
            // v1.1.4 (2026-07, 실사용 감사 MED): 인메모리 폴백 스토어에선 백업을 지우지 않는다 —
            //   RAM 저장 '성공'은 내구성이 아니어서, 여기서 removePending하면 UserDefaults 백업(유일한
            //   내구 사본)이 삭제돼 재실행 시 로그가 영구 유실된다. 백업을 남겨 두면 정상 스토어로 열린
            //   다음 실행에서 재플러시된다(unsavedDivesCount>0 → 로그북 배너로 사용자 인지 유지).
            if !SwiftDataStoreHealth.isEphemeral {
                removePending(id: pendingID)   // 보류 큐 제거 + 진행 중 재시도 Task 취소
                persistBackup()
            } else {
                // v1.1.4 (델타 감사 비평 갭): 인메모리에선 내구 사본 보장 — 큐에 없으면 넣고 백업 영속.
                enqueuePending(pending)
                persistBackup()
            }
            updateUnsavedFlags()
            sendRecordToiPhone(existing)   // iPhone 전송은 멱등(id dedup)이므로 안전하게 재시도
            return
        }

        let entryCoord = pending.entryLatitude.flatMap { lat in
            pending.entryLongitude.map { (lat, $0) }
        }

        let record = Self.makeRecord(from: pending, diveNumber: diveNumber)
        // Estimated Dive Route 첨부 (있을 때만)
        if let samples = pending.routeSamples, let metrics = pending.routeMetrics, !samples.isEmpty {
            record.setRoute(samples: samples, metrics: metrics)
        }

        context.insert(record)

        do {
            try context.save()
            lastDive = record
            diveLog("✅ DiveLogRecord #\(diveNumber) saved — \(String(format: "%.1f", pending.maxDepth))m, \(Int(pending.duration/60))min")

            // Remove from pending queue & backup on success.
            // v1.1.4 (2026-07, 실사용 감사 MED): 인메모리 폴백 스토어에선 백업 삭제 금지 — RAM 저장은
            //   내구성이 아니므로 UserDefaults 백업(pending)을 보존해 다음 정상 실행에서 재플러시한다.
            // v1.1.4 (2026-07, 델타 감사 비평 갭): '보존'만으론 부족했다 — 직행 저장 경로(saveDiveLog→
            //   attemptSave 1회차 성공)는 애초에 pending 큐에 들어간 적이 없어, RAM 저장 성공 시 내구
            //   사본이 0개였다(재실행 시 로그 유실). 인메모리에선 성공하더라도 명시적으로 큐에 넣고
            //   백업을 영속한다(enqueuePending은 id 중복 가드, 다음 정상 스토어 실행에서 멱등 재플러시).
            if !SwiftDataStoreHealth.isEphemeral {
                removePending(id: pending.id)
                persistBackup()
            } else {
                enqueuePending(pending)
                persistBackup()
                diveLog("⚠️ DiveLogStore: ephemeral (in-memory) store — dive backed up to UserDefaults for re-flush on next launch")
            }

            // v4.0.1: 저장 성공 시 경고 플래그 갱신
            updateUnsavedFlags()

            // v4.0.2 (Apr 28): SwiftData 저장 성공 즉시 iPhone에 전송
            // 이전: @State 기반 sendDiveLogToiPhone()만 호출 → Watch 재부팅 시 @State 잃어 미전송
            // 수정: SwiftData (영속) → DiveLog 변환 → WCSession 전송 → 마킹
            //       이중 안전망: @State 경로 + SwiftData 경로 모두 시도, iPhone에서 ID로 dedup
            sendRecordToiPhone(record)

            // Reverse geocode location name
            if let (lat, lon) = entryCoord {
                reverseGeocode(latitude: lat, longitude: lon, record: record)
            }
        } catch {
            // Rollback insert so the context isn't left with a phantom record.
            context.delete(record)
            diveLog("❌ DiveLogStore save error (attempt \(attempt + 1)/\(retryDelays.count + 1)): \(error)")

            enqueuePending(pending)
            // v4.0.1: 첫 실패부터 사용자에게 노출 (조용한 실패 방지)
            lastSaveErrorMessage = error.localizedDescription

            if attempt < retryDelays.count {
                let delay = retryDelays[attempt]
                persistBackup() // Persist in case the app crashes before retry fires.
                diveLog("⏳ DiveLogStore: retrying in \(Int(delay))s")
                let pendingCopy = pending
                // 재시도 Task를 id별로 보관 — 성공/수동재시도 시 취소해 중복 저장 방지(H7).
                retryTasks[pendingCopy.id]?.cancel()
                retryTasks[pendingCopy.id] = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    self.retryTasks[pendingCopy.id] = nil
                    // v2.0 (2026-09, 전체 감사): **스냅샷이 아니라 현재 pendingSaves 항목으로** 재시도한다.
                    //   경로·출수 GPS는 다이브 종료 ~30초 뒤에 도착해 updateLatestDiveRoute가
                    //   pendingSaves[idx]에 얹고 "will persist with the retry"라고 로그를 남긴다.
                    //   그런데 재시도가 실패 시점에 뜬 값 복사본(pendingCopy)을 쓰면 그 경로·출수 GPS가
                    //   레코드에 실리지 않고, 저장 성공 직후 removePending이 원본 항목을 지워 영구 유실된다.
                    //   재시도 지연은 [5, 15, 60]초라 마지막 재시도(누적 80초)는 경로 도착(~30초) 뒤다 —
                    //   즉 실제로 도달하는 창이다. enqueuePending은 같은 id를 덮어쓰지 않으므로
                    //   pendingSaves 쪽이 항상 최신이다.
                    let fresh = self.pendingSaves.first(where: { $0.id == pendingCopy.id }) ?? pendingCopy
                    self.attemptSave(fresh, attempt: attempt + 1)
                }
            } else {
                diveLog("💾 DiveLogStore: all retries exhausted — backing up to UserDefaults")
                persistBackup()
                // v4.0.1: 모든 재시도 실패 → 사용자 경고 활성화
                updateUnsavedFlags()
                // v2.0 (2026-09, 전체 감사): **로컬 저장 실패가 아이폰 전송까지 막으면 안 된다.**
                //   종전에는 저장 성공(또는 중복 발견) 경로에서만 sendRecordToiPhone을 불렀다.
                //   스쿠버는 finalizeScubaDiveEnd가 저장과 무관하게 별도로 전송하지만,
                //   **프리다이브는 v2.0에서 '단일화'되어 이 저장 성공 경로가 아이폰 전송의 유일한 채널이다**
                //   (크래시 복구 경로도 동일). 그래서 저장이 끝내 실패하면 그 세션은 아이폰에
                //   '한 번도' 도달하지 못했다 — 워치에는 CloudKit 경로가 없으므로 최종 유실이다.
                //   pending은 전송에 필요한 모든 필드를 이미 갖고 있다. 컨텍스트에 넣지 않은
                //   순수 값 레코드를 만들어 전송만 시도한다(로컬 백업은 위에서 이미 보존됐다).
                let unsavedRecord = Self.makeRecord(from: pending, diveNumber: diveNumber)
                sendRecordToiPhone(unsavedRecord)
            }
        }
    }

    /// v4.0.1: pendingSaves + UserDefaults 백업의 unsaved dive 수 갱신 → UI 배너용
    private func updateUnsavedFlags() {
        let backupCount = (UserDefaults.standard.array(forKey: Self.backupKey) as? [Data])?.count ?? 0
        let count = max(pendingSaves.count, backupCount)
        unsavedDivesCount = count
        if count == 0 {
            lastSaveErrorMessage = nil
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 다음 로그 번호 = max(저장된 가장 큰 번호, 대기 중 다이브가 받은 번호) + 1.
    private func nextDiveNumber(in context: ModelContext) -> Int {
        var descriptor = FetchDescriptor<DiveLogRecord>(
            sortBy: [SortDescriptor(\.diveNumber, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        let persistedMax = (try? context.fetch(descriptor))?.first?.diveNumber
        return Self.nextDiveNumber(persistedMax: persistedMax,
                                   queuedNumbers: pendingSaves.compactMap(\.diveNumber))
    }

    /// 순수 규칙 — 삭제로 생긴 빈 번호를 다시 쓰지 않고, 대기 중인 번호와도 겹치지 않는다.
    nonisolated static func nextDiveNumber(persistedMax: Int?, queuedNumbers: [Int]) -> Int {
        max(persistedMax ?? 0, queuedNumbers.max() ?? 0) + 1
    }

    /// 큐에 이미 있는 같은 다이브 항목에 번호를 새긴다 — 재시도(fresh)와 백업이 같은 번호를 쓴다.
    private func rememberDiveNumber(_ number: Int, for id: UUID) {
        guard let idx = pendingSaves.firstIndex(where: { $0.id == id }),
              pendingSaves[idx].diveNumber == nil else { return }
        pendingSaves[idx].diveNumber = number
    }

    private func enqueuePending(_ pending: PendingDiveLog) {
        if !pendingSaves.contains(where: { $0.id == pending.id }) {
            pendingSaves.append(pending)
        }
    }

    private func removePending(id: UUID) {
        retryTasks[id]?.cancel()   // 진행 중 재시도 Task 취소(H7) — 중복 저장 방지
        retryTasks[id] = nil
        pendingSaves.removeAll { $0.id == id }
    }

    /// Flush every pending save that isn't already in a retry loop (called
    /// after `configure` when the context finally becomes available).
    private func flushPendingSaves() {
        let snapshot = pendingSaves
        pendingSaves.removeAll()
        for pending in snapshot {
            attemptSave(pending, attempt: 0)
        }
    }

    /// v4.0.7 (May 8): 사용자 수동 재시도 — UI 배너 탭 시 호출
    /// pendingSaves 또는 UserDefaults 백업 모두 재시도
    func retryUnsavedSaves() {
        // UserDefaults 백업에서 복원 후 flush
        attemptRecoverBackupLogs()
        flushPendingSaves()
        // iPhone sync도 같이 시도
        syncUnsyncedToiPhone()
        diveLog("🔄 사용자 수동 재시도 — pendingSaves: \(pendingSaves.count)개")
    }

    // MARK: - UserDefaults Backup

    private func persistBackup() {
        let defaults = UserDefaults.standard
        if pendingSaves.isEmpty {
            defaults.removeObject(forKey: Self.backupKey)
            return
        }
        let encoder = JSONEncoder()
        let blobs: [Data] = pendingSaves.compactMap { try? encoder.encode($0) }
        defaults.set(blobs, forKey: Self.backupKey)
    }

    /// Called from `init()` — restores any logs left over from a prior session
    /// into the in-memory queue. Actual re-save is deferred until `configure`
    /// provides a `ModelContext`.
    private func attemptRecoverBackupLogs() {
        let defaults = UserDefaults.standard
        guard let blobs = defaults.array(forKey: Self.backupKey) as? [Data], !blobs.isEmpty else {
            return
        }
        let decoder = JSONDecoder()
        let recovered: [PendingDiveLog] = blobs.compactMap { try? decoder.decode(PendingDiveLog.self, from: $0) }
        if recovered.isEmpty {
            defaults.removeObject(forKey: Self.backupKey)
            return
        }
        pendingSaves = recovered
        unsavedDivesCount = recovered.count  // v4.0.1: 부팅 시점에 경고 활성화
        diveLog("♻️ DiveLogStore: recovered \(recovered.count) backup log(s) from UserDefaults")
    }

    // MARK: - iPhone Sync (v4.0.2 — 사용자 보고: iPhone에 다이빙 로그 안 나옴)

    /// 미동기화 로그 검사 → iPhone에 전송 (앱 시작 시 호출)
    func syncUnsyncedToiPhone() {
        guard !UserDefaults.standard.bool(forKey: Self.pendingDeleteAllKey) else {
            diveLog("⏭️ DiveLogStore: 계정 삭제 보류 중 — 로그 재전송 차단")
            return
        }
        let allLogs = fetchAllLogs()
        let synced = Set(UserDefaults.standard.stringArray(forKey: Self.syncedIDsKey) ?? [])
        let unsynced = allLogs.filter { !synced.contains($0.id.uuidString) }
        guard !unsynced.isEmpty else {
            diveLog("✅ DiveLogStore: 모든 로그 동기화 완료 (\(allLogs.count)개)")
            return
        }
        diveLog("📤 DiveLogStore: \(unsynced.count)개 미동기화 로그 → iPhone 전송 중")
        for record in unsynced {
            sendRecordToiPhone(record)
        }
    }

    /// SwiftData record → DiveLog 변환 후 iPhone에 전송
    /// v4.0.3 (Apr 28): 즉시 markSynced 호출 제거 → WCSession.didFinish callback에서만 호출.
    /// 이유: 전송 실패해도 synced 마킹되면 다음 syncUnsyncedToiPhone에서 재전송 안 됨 → 데이터 손실.
    /// 수정 후: 전송 성공 콜백 도착 시점에만 confirmSyncedToiPhone 호출 → 자동 재시도 가능.

    /// PendingDiveLog → DiveLogRecord. **컨텍스트에 넣지 않는다** — 호출부가 insert 여부를 정한다.
    ///
    /// v2.0 (2026-09, 전체 감사): 저장 성공 경로와 '재시도 소진 후 전송' 경로가 **같은 필드 집합**을
    ///   써야 한다. 두 곳에 생성자를 각각 두면 새 필드를 추가할 때 한쪽만 갱신돼 전송본에서
    ///   조용히 빠진다(이 저장소가 이미 여러 번 겪은 부류다).
    private static func makeRecord(from pending: PendingDiveLog, diveNumber: Int) -> DiveLogRecord {
        DiveLogRecord(
        id: pending.id,   // H7: pending.id 보존 → 멱등 dedup 가능
        date: pending.startTime,
        startTime: pending.startTime,
        endTime: pending.endTime,
        duration: pending.duration,
        diveMode: pending.diveMode,
        maxDepth: pending.maxDepth,
        avgDepth: pending.avgDepth,
        temperature: pending.temperature,
        maxAscentRate: pending.maxAscentRate,
        ndlMin: pending.ndlMin,
        entryLatitude: pending.entryLatitude,
        entryLongitude: pending.entryLongitude,
        exitLatitude: pending.exitLatitude,
        exitLongitude: pending.exitLongitude,
        depthSamples: pending.depthSamples,
        heartRateSamples: pending.heartRateSamples,
        diveNumber: diveNumber,
        safetyStopCompleted: pending.safetyStopCompleted,  // v4.0.8 (S3)
        freediveSubDives: pending.freediveSubDives,  // v1.2
        markers: pending.markers,                    // v2.0
        freediveDiscipline: pending.freediveDiscipline,             // v2.0
        freediveSurfaceRestTime: pending.freediveSurfaceRestTime,   // v2.0
        tankConfig: pending.tankConfig,   // v1.1.4: 리치 필드 영속
        noFlyUntil: pending.noFlyUntil,
        gfLow: pending.gfLow,
        gfHigh: pending.gfHigh,
        decoRequired: pending.decoRequired,
        avgSAC: pending.avgSAC,
        startBar: pending.startBar,
        endBar: pending.endBar,
        cnsPercent: pending.cnsPercent,   // v2.2 (lane B)
        otu: pending.otu,
        // 2.2 (lane timezone): 2.2 이전 빌드가 남긴 백업(시간대 없음)은 flush하는 지금의 시간대로 한 번 추정 고정.
        timeZone: DiveTimeZoneStamp.stampingLegacy(pending.timeZone ?? .unknown, diveStart: pending.startTime),
        o2ModelRangeExceeded: pending.o2ModelRangeExceeded   // v2.2 (cns 레인)
    )
    }

    private func sendRecordToiPhone(_ record: DiveLogRecord) {
        let log = makeDiveLog(from: record)
        WatchConnectivityManager.shared.sendDiveLog(log)
        diveLog("📤 DiveLog → iPhone (queued): \(record.diveNumber) #\(String(format: "%.1f", record.maxDepth))m")
    }

    /// v4.0.3: WCSession.didFinish(success) 콜백에서 호출됨 → 실제 전송 완료 시에만 마킹
    /// (이전 markSynced가 sendRecordToiPhone에서 즉시 호출되던 것을 분리)
    func confirmSyncedToiPhone(_ id: UUID) {
        var synced = Set(UserDefaults.standard.stringArray(forKey: Self.syncedIDsKey) ?? [])
        synced.insert(id.uuidString)
        UserDefaults.standard.set(Array(synced), forKey: Self.syncedIDsKey)
    }

    /// v1.1.7 (2차 감사): 경로를 담은 전송이 실제로 성공했을 때만 호출(WCM didFinish, metadata hasRoute).
    func confirmRouteSyncedToiPhone(_ id: UUID) {
        var routeSynced = Set(UserDefaults.standard.stringArray(forKey: Self.routeSyncedIDsKey) ?? [])
        routeSynced.insert(id.uuidString)
        UserDefaults.standard.set(Array(routeSynced), forKey: Self.routeSyncedIDsKey)
    }

    /// v1.2 (2026-06 실사용 점검): iPhone 교체·앱 재설치 복구 — synced 마킹을 무시한 전체 재전송.
    /// syncedToiPhoneIDs는 "어느 iPhone에" 전송됐는지 구분하지 않아, 새 iPhone으로 바꾸면
    /// 클라우드에 없던 로그가 영원히 도달 불가였다. iPhone 설정의 "모든 데이터 동기화"
    /// (syncRequest=allLogs) 수신 시 마킹을 초기화하고 모든 로그를 다시 보낸다.
    /// iPhone 측 addDiveLog는 id 기반 멱등 머지(사용자 편집 보존)라 중복 수신은 안전하다.
    /// 마킹 초기화는 영속되므로, modelContext 준비 전에 호출돼도 다음 configure()의
    /// startup syncUnsyncedToiPhone에서 전체 재전송이 이뤄진다.
    func resendAllLogsToiPhone() {
        UserDefaults.standard.removeObject(forKey: Self.syncedIDsKey)
        // v1.1.7 (2차 감사): route 전달 증거도 함께 초기화 — 새 iPhone에는 경로가 아직 없으므로
        //   재전송이 성공할 때까지 보존 정리가 워치 사본을 지우면 안 된다.
        UserDefaults.standard.removeObject(forKey: Self.routeSyncedIDsKey)
        diveLog("🔁 DiveLogStore: 전체 재전송 요청 — synced 마킹 초기화 후 재전송")
        syncUnsyncedToiPhone()
    }

    /// SwiftData @Model → Codable DiveLog 변환
    /// 누락 필드(tankConfig, avgSAC 등)는 합리적 기본값으로 채움.
    /// iPhone 측에서 동일 ID 발견 시 dedup 로직 적용.
    private func makeDiveLog(from record: DiveLogRecord) -> DiveLog {
        var entryPoint: DiveCoordinate? = nil
        if let lat = record.entryLatitude, let lon = record.entryLongitude {
            entryPoint = DiveCoordinate(latitude: lat, longitude: lon)
        }
        var exitPoint: DiveCoordinate? = nil
        if let lat = record.exitLatitude, let lon = record.exitLongitude {
            exitPoint = DiveCoordinate(latitude: lat, longitude: lon)
        }
        let mode = DiveMode(rawValue: record.diveMode) ?? .scuba
        // 수온 (가용 시): -99 sentinel은 무효
        let tempAvg: Double? = record.temperature > -99 ? record.temperature : nil

        // v1.1.4 (2026-07, 데이터손실 수정): 리치 필드를 record에 영속하므로 폴백 재전송도 무손실.
        //   (이전엔 avgSAC/startBar/endBar=0, tankConfig=Air 21%, noFly=nil로 손실 → Nitrox가 Air로 기록되던 위험.)
        //   구(舊) 레코드(마이그레이션 전)는 이 필드들이 nil → 기존처럼 안전한 기본값 폴백.
        var log = DiveLog(
            id: record.id,
            date: record.date,
            maxDepth: record.maxDepth,
            avgDepth: record.avgDepth,
            duration: record.duration,
            avgSAC: record.avgSAC ?? 0,
            startBar: record.startBar ?? 0,
            endBar: record.endBar ?? 0,
            tankConfig: record.tankConfig ?? TankConfig(),
            location: record.locationName,
            totalDives: record.diveNumber,
            entryPoint: entryPoint,
            exitPoint: exitPoint,
            // v2.0.1 (감사 3라운드 F064·F083): 레코드에는 평균 하나만 영속된다. 종전에는 그 평균을 최저·최고에
            //   복사해 '최저 = 최고 = 평균'이라는 측정된 적 없는 범위를 보냈다(프리다이브는 이 경로가 유일하다).
            //   모르면 보내지 않는다 — 아이폰 병합은 nil이 기존 실측 범위를 지우지 않는다(if let 병합).
            waterTempMin: nil,
            waterTempMax: nil,
            waterTempAvg: tempAvg,
            noFlyUntil: record.noFlyUntil,
            diveMode: mode
        )
        // GF / decoRequired (DiveLog init에 없는 post-init 필드 — 리치 전송과 동일하게 복원)
        if let gfLow = record.gfLow { log.gfLow = gfLow }
        if let gfHigh = record.gfHigh { log.gfHigh = gfHigh }
        if let deco = record.decoRequired { log.decoRequired = deco }
        // Estimated Dive Route (있을 때만)
        let samples = record.routeSamples
        if !samples.isEmpty {
            log.routeSamples = samples
            log.routeMetrics = record.routeMetrics
        }
        // v2.0: 액션 버튼 지점 표시 — record에 영속된 값을 전송 로그에 포함.
        //   워치는 CloudKit 경로가 없으므로 여기서 빠지면 지점은 이 워치에만 남는다.
        if let marks = record.markers, !marks.isEmpty {
            log.markers = marks
        }
        // v1.2: 프리다이브 서브잠수 — 같은 이유로 전송 로그에 포함
        if let subs = record.freediveSubDives, !subs.isEmpty {
            log.freediveSubDives = subs
        }
        // v2.0: 프리다이브 세션 메타(종목 태그 + 총 수면휴식) — iPhone/CloudKit까지 전 홉 왕복
        log.freediveDiscipline = record.freediveDiscipline
        log.freediveSurfaceRestTime = record.freediveSurfaceRestTime
        // v2.2 (lane B): 산소 노출 — 리치 전송과 같은 값(없으면 nil — 아이폰이 프로파일로 계산값을 표시한다)
        log.cnsPercent = record.cnsPercent
        log.otu = record.otu
        // 2.2 (lane timezone): 다이브 당시 시간대 — 폴백 재전송도 무손실(없으면 nil → 아이폰이 자기 규칙으로 처리).
        log.timeZoneStamp = record.timeZoneStamp
        log.o2ModelRangeExceeded = record.o2ModelRangeExceeded   // v2.2 (cns 레인)
        return log
    }

    // MARK: - Update (Estimated Dive Route 비동기 후처리)

    /// 지정 ID 다이브 로그에 출수 GPS + route 데이터를 첨부 + iPhone 재전송
    /// - 출수 GPS는 다이빙 종료 후 30초 비동기로 들어옴 — 그 사이 새 다이빙이 저장되면
    ///   lastDive가 바뀌므로 expectedID 일치 시에만 적용 (잘못된 로그에 부착 차단)
    func updateLatestDiveRoute(expectedRecordID: UUID,
                                exit: DiveCoordinate?,
                                samples: [DiveRouteSample],
                                metrics: DiveRouteMetrics) {
        // v1.1.7 (2차 감사): 대상 레코드를 lastDive가 아니라 '기대 ID로 직접 조회'한다.
        //   lastDive는 context.save() 성공 시에만 갱신되므로, 이번 다이브의 저장이 실패해 재시도 큐에
        //   들어가 있으면 lastDive가 '이전 다이브'를 가리켜 경로·출수 GPS가 통째로 폐기됐다(재시도 없음).
        //   ① 이미 영속됐으면 그 레코드에 부착(오부착 방지는 id 일치로 그대로 보장)
        //   ② 아직 저장 전이면 대기 큐 항목에 실어 두었다가 저장 재시도 때 함께 기록
        let targetID = expectedRecordID
        let persisted = try? modelContext?.fetch(
            FetchDescriptor<DiveLogRecord>(predicate: #Predicate { $0.id == targetID })
        ).first
        guard let record = persisted ?? nil else {
            if let idx = pendingSaves.firstIndex(where: { $0.id == expectedRecordID }) {
                if let exit {
                    pendingSaves[idx].exitLatitude = exit.latitude
                    pendingSaves[idx].exitLongitude = exit.longitude
                }
                if !samples.isEmpty {
                    pendingSaves[idx].routeSamples = samples
                    pendingSaves[idx].routeMetrics = metrics
                }
                persistBackup()
                diveLog("📦 DiveLogStore: route/exit stashed on pending save (\(samples.count) samples) — will persist with the retry")
            } else {
                diveLog("⚠️ DiveLogStore: record \(expectedRecordID) not persisted and not pending — route discarded")
            }
            return
        }
        if let exit = exit {
            record.exitLatitude = exit.latitude
            record.exitLongitude = exit.longitude
        }
        if !samples.isEmpty {
            record.setRoute(samples: samples, metrics: metrics)
        }
        do {
            try modelContext?.save()
            diveLog("✅ DiveLogStore: route attached (\(samples.count) samples, exit=\(exit != nil ? "yes" : "no"))")
            sendRecordToiPhone(record)
        } catch {
            // v2.0 (2026-09, 전체 감사): 여기서 실패하면 1Hz 수심 프로파일이 **영구 소실**됐다.
            //   같은 파일의 다른 실패 처리와 비대칭이었다 — 최초 저장은 [5,15,60]초 3회 재시도 +
            //   UserDefaults 백업을 하고, 이 함수의 '아직 저장 전' 분기조차 pendingSaves에 실어 둔다.
            //   그런데 이 catch는 rollback도, 재시도도, 사용자 경고도, 전송도 하지 않았다.
            //   최초 전송이 이미 성공해 synced로 마킹된 뒤라 syncUnsyncedToiPhone도 다시 보내지 않는다.
            //   게다가 이 save는 직전 줄의 setRoute가 최대 900KB를 레코드에 실은 직후라
            //   **다이브 전체에서 가장 큰 쓰기**이고 저장공간 압박에서 가장 먼저 실패할 지점이다.
            //   → 로컬 영속은 실패해도, 아이폰에는 경로를 실어 보낸다(그쪽엔 CloudKit 백업이 있다).
            //     사용자 경고 플래그도 함께 세워 조용한 실패로 두지 않는다.
            diveLog("❌ DiveLogStore: route update save failed: \(error) — sending to iPhone anyway")
            lastSaveErrorMessage = error.localizedDescription
            updateUnsavedFlags()
            sendRecordToiPhone(record)
        }
    }

    // MARK: - v2.2 (cns 레인): 산소 노출 장부 복원

    /// 장부가 없거나 손상됐으면 최근 24시간의 워치 로그로 잔류 CNS·24시간 OTU를 다시 계산해 저장한다(OxygenExposureRestore).
    ///   멱등이다 — 키가 이미 있으면 아무것도 하지 않는다. 컨텍스트가 붙기 전이면 쓰지 않는다(붙기 전의 '레코드 없음'은 사실이 아니다).
    ///   **fetch가 실패해도 쓰지 않는다**(리뷰 2026-09-27) — 같은 이유다: 실패한 fetch의 '레코드 없음'은 사실이 아니다. 종전에는
    ///   `try? … ?? []`가 그 실패를 '최근 다이브 없음'으로 바꿔 잔류 0·앎 장부를 저장했고, 키가 생겨 다시 복원하지도 않았다 — 직전
    ///   나이트록스 다이브의 잔류가 0으로 '정확하게' 찍히는, 오너 결정 §3이 금지한 허위 정확도였다. 쓰지 않으면 장부는 복원 전
    ///   (알 수 없음)으로 남고 다음 기회(다이브 시작·다음 실행)에 다시 시도한다.
    ///   저장 대기 중인 로그(pendingSaves — 아직 SwiftData에 없음)도 넣는다: 빠뜨리면 그 다이브의 노출을 0으로 가정하는 셈이다.
    ///   다이브 시작(performDiveStartInitialization)도 장부를 읽기 전에 부른다 — 퍼지·원격 초기화가 이 실행 중에 키를 지웠을 수 있다.
    @discardableResult
    func restoreOxygenLedgerIfNeeded(now: Date = Date()) -> Bool {
        guard DiveSessionStore.oxygenExposureLedgerNeedsRestore, let context = modelContext else { return false }
        guard let ledger = Self.restoredOxygenLedger(now: now, pending: pendingSaves, fetchRecordsEndedAfter: { since in
            try context.fetch(FetchDescriptor<DiveLogRecord>(predicate: #Predicate { $0.endTime > since }))
        }) else {
            diveLog("⚠️ O₂ ledger restore: log fetch failed — ledger left unrestored (unknown), retry at next dive start/launch")
            return false
        }
        DiveSessionStore.oxygenExposureLedger = ledger
        diveLog("🫧 O₂ ledger restored: residual \(ledger.isResidualKnown(at: now) ? String(format: "%.0f%%", ledger.residualCNS(at: now)) : "unknown (insufficient data)")")
        return true
    }

    /// 복원할 장부 — 최근 24시간 안에 끝난 레코드 + 아직 저장 대기인 로그. **fetch가 던지면 nil**(아무것도 쓰지 않는다 — 위 주석).
    ///   정적 함수로 두어 fetch 실패를 주입해 테스트한다(OxygenExposureRestoreTests).
    static func restoredOxygenLedger(now: Date, pending: [PendingDiveLog],
                                     fetchRecordsEndedAfter: (Date) throws -> [DiveLogRecord]) -> OxygenExposureLedger? {
        let records: [DiveLogRecord]
        do {
            records = try fetchRecordsEndedAfter(now.addingTimeInterval(-OxygenToxicity.cnsResetAfterSeconds))
        } catch {
            return nil
        }
        var dives = records.map(Self.oxygenRestoreDive(from:))
        let persistedIDs = Set(records.map(\.id))
        dives += pending.filter { !persistedIDs.contains($0.id) }.map(Self.oxygenRestoreDive(from:))
        return OxygenExposureRestore.ledger(from: dives, now: now)
    }

    /// SwiftData 레코드 → 복원 입력. 프로파일은 2초 수심 샘플, 없으면(보존 정리) 1 Hz 경로 수심.
    static func oxygenRestoreDive(from record: DiveLogRecord) -> OxygenRestoreDive {
        let depth = record.depthSamples.map { OxygenRestoreDive.Sample(seconds: $0.timestamp, depthMeters: $0.depth) }
        let profile = depth.count >= 2 ? depth
            : record.routeSamples.map { OxygenRestoreDive.Sample(seconds: Double($0.t), depthMeters: $0.depth) }
        return OxygenRestoreDive(start: record.startTime, end: record.endTime, durationSeconds: record.duration,
                                 isScuba: record.diveMode != DiveMode.freedive.rawValue,
                                 profile: profile, oxygenPercent: record.tankConfig?.oxygenPercent)
    }

    /// 저장 대기 항목 → 복원 입력(레코드와 같은 규칙).
    static func oxygenRestoreDive(from pending: PendingDiveLog) -> OxygenRestoreDive {
        let depth = pending.depthSamples.map { OxygenRestoreDive.Sample(seconds: $0.timestamp, depthMeters: $0.depth) }
        let profile = depth.count >= 2 ? depth
            : (pending.routeSamples ?? []).map { OxygenRestoreDive.Sample(seconds: Double($0.t), depthMeters: $0.depth) }
        return OxygenRestoreDive(start: pending.startTime, end: pending.endTime, durationSeconds: pending.duration,
                                 isScuba: pending.diveMode != DiveMode.freedive.rawValue,
                                 profile: profile, oxygenPercent: pending.tankConfig?.oxygenPercent)
    }

    // MARK: - Fetch

    /// 2.2 (lane timezone, 오너 결정 §8 마지막 항): 시간대가 없는 레코드(2.2 이전 저장본)를 이 워치의 지금 시간대로 **한 번**
    ///   고정한다 — 비워 두면 로그북 표시가 '지금 이 워치의 시간대'를 따라가 여행 중 과거 다이브 시각이 바뀐다.
    ///   옵셔널 세 필드만 채운다(절대 시각·샘플·다른 필드 불변). 후보만 가져온다(식별자·오프셋 둘 다 없는 레코드 — 고정 후에는
    ///   0건이라 매 실행 전체 레코드·경로 blob을 올리지 않는다). 저장이 실패하면 되돌리고 다음 실행에 다시 시도한다.
    ///   정적 함수 — 인메모리 컨테이너로 테스트한다(DiveTimeZoneMigrationWatchTests). 반환 = 새로 고정한 수.
    @discardableResult
    static func stampLegacyRecordTimeZones(in context: ModelContext?, zone: TimeZone = .current) -> Int {
        guard let context else { return 0 }
        let descriptor = FetchDescriptor<DiveLogRecord>(
            predicate: #Predicate { $0.timeZoneIdentifier == nil && $0.utcOffsetSeconds == nil }
        )
        guard let candidates = try? context.fetch(descriptor), !candidates.isEmpty else { return 0 }
        var changed = 0
        for record in candidates where !record.timeZoneStamp.isKnown {
            record.timeZoneStamp = DiveTimeZoneStamp.stampingLegacy(record.timeZoneStamp,
                                                                     diveStart: record.startTime, zone: zone)
            changed += 1
        }
        guard changed > 0 else { return 0 }
        do {
            try context.save()
            diveLog("🕐 2.2 시간대 1회 고정: \(changed)건 — \(zone.identifier)(추정, 절대 시각 불변)")
            return changed
        } catch {
            context.rollback()
            diveLog("⚠️ 2.2 시간대 고정 저장 실패 — 다음 실행에 재시도: \(error)")
            return 0
        }
    }

    func fetchAllLogs() -> [DiveLogRecord] {
        guard let context = modelContext else { return [] }
        let descriptor = FetchDescriptor<DiveLogRecord>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// v2.2 lane E: ModelContext가 붙었는가 — 붙기 전의 '레코드 없음'은 사실이 아니므로 스냅샷을 쓰지 않는다.
    var isConfigured: Bool { modelContext != nil }

    /// v2.2 lane E: 컴플리케이션 스냅샷용 — 가장 늦게 끝난 스쿠버 레코드 1건(프리다이브 세션 제외).
    ///   fetchLimit 1 — fetchAllLogs처럼 전 레코드(경로 blob 포함)를 올리지 않는다.
    func latestScubaRecord() -> DiveLogRecord? {
        guard let context = modelContext else { return nil }
        return Self.latestScubaRecord(in: context)
    }

    /// 선택 규칙 자체 — 컨텍스트를 받는 정적 함수로 두어 인메모리 컨테이너로 테스트한다
    ///   (SurfaceWidgetComplicationTests W5: predicate를 지우면 프리다이브 세션이, 정렬을 뒤집으면 가장 오래된
    ///   다이브가 '마지막 다이브'가 된다). 기준은 endTime — 수면 휴식은 다이브 종료부터 센다.
    static func latestScubaRecord(in context: ModelContext) -> DiveLogRecord? {
        let freedive = DiveMode.freedive.rawValue
        var descriptor = FetchDescriptor<DiveLogRecord>(
            predicate: #Predicate { $0.diveMode != freedive },
            sortBy: [SortDescriptor(\.endTime, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// 계정 삭제 — 워치 로컬 다이브 로그(SwiftData) 전부 + 백업/동기화 큐 제거(개인정보·GDPR).
    @discardableResult
    func deleteAllLogs() -> Bool {
        let defaults = UserDefaults.standard
        // 완료 전까지 플래그를 먼저 남겨 콜드 런치/저장 장애를 넘어 eventual wipe 보장.
        defaults.set(true, forKey: Self.pendingDeleteAllKey)
        // 미저장 백업/재시도 Task는 계정 삭제 즉시 폐기. SwiftData save가 일시 실패해도
        // 구 계정의 pending log가 돌아와 재저장되는 경로를 먼저 닫는다.
        pendingSaves.removeAll()
        retryTasks.values.forEach { $0.cancel() }
        retryTasks.removeAll()
        defaults.removeObject(forKey: Self.backupKey)
        defaults.removeObject(forKey: Self.syncedIDsKey)
        defaults.removeObject(forKey: Self.routeSyncedIDsKey)   // v1.1.7 (2차 감사): route 증거도 함께 정리
        updateUnsavedFlags()

        guard let context = modelContext else {
            lastDive = nil
            diveLog("⏳ DiveLogStore: ModelContext 준비 전 전체 삭제 보류 — configure 시 재시도")
            return false
        }

        do {
            let records = try context.fetch(FetchDescriptor<DiveLogRecord>())
            records.forEach { context.delete($0) }
            try context.save()
        } catch {
            context.rollback()
            loadLastDive()
            diveLog("❌ DiveLogStore: 전체 삭제 저장 실패 — pending 유지, 다음 configure에서 재시도: \(error)")
            return false
        }
        lastDive = nil
        defaults.removeObject(forKey: Self.pendingDeleteAllKey)
        updateUnsavedFlags()
        diveLog("🗑 DiveLogStore: 모든 로그·백업·동기화 큐 삭제(계정 삭제)")
        return true
    }

    // MARK: - Retention Cleanup (v1.2 (2026-06 실사용 잔여) — 명시적 사용자 액션, 자동 삭제 금지)

    /// 보존 정리 대상 경과 개월 수
    private static let retentionMonths = 6

    /// 정리 대상 레코드:
    ///   ① syncedToiPhoneIDs로 전송 확정 (WCSession transferFile didFinish success에서만 마킹 — v4.0.3)
    ///   ② endTime이 6개월 경과
    ///   ③ routeSamplesData 보유
    /// ③이 필요한 이유: iPhone 쪽 DiveLog 페이로드에는 스쿠버 depthSamples 필드가 없어, 1Hz 수심이
    ///   복원 가능한 유일한 사본은 전송된 routeSamples(depth 포함)뿐이다. route가 없는 레코드의
    ///   depthSamplesData는 유일본일 수 있으므로 정리 대상에서 제외한다 (데이터 손실 금지).
    /// ⚠️ heartRateSamplesData는 iPhone/클라우드에 사본이 없는 유일본 — 어떤 경우에도 삭제 금지.
    private func retentionCleanupCandidates() -> [DiveLogRecord] {
        let synced = Set(UserDefaults.standard.stringArray(forKey: Self.syncedIDsKey) ?? [])
        guard !synced.isEmpty else { return [] }
        let cutoff = Calendar.current.date(byAdding: .month, value: -Self.retentionMonths, to: Date())
            ?? .distantPast
        // v1.1.7 (2차 감사): synced(첫 전송)만으로는 route가 iPhone에 도달했다는 증거가 아니다 —
        //   route 부착 후 재전송이 실패했어도 id는 이미 synced에 있어, 워치의 유일한 1Hz 수심 사본을
        //   지울 수 있었다. route를 담은 전송이 성공했다는 별도 증거(routeSynced)를 요구한다.
        let routeSynced = Set(UserDefaults.standard.stringArray(forKey: Self.routeSyncedIDsKey) ?? [])
        return fetchAllLogs().filter { record in
            synced.contains(record.id.uuidString)
                && routeSynced.contains(record.id.uuidString)
                && record.endTime < cutoff
                && record.routeSamplesData != nil
        }
    }

    /// 정리 미리보기 — 확인 다이얼로그에 대상 개수·확보 용량 추정을 표시하기 위해 사용.
    func retentionCleanupPreview() -> RetentionCleanupSummary {
        let candidates = retentionCleanupCandidates()
        let bytes = candidates.reduce(0) { sum, record in
            sum + (record.routeSamplesData?.count ?? 0) + (record.depthSamplesData?.count ?? 0)
        }
        return RetentionCleanupSummary(recordCount: candidates.count, estimatedBytes: bytes)
    }

    /// 정리 실행 — 대상 레코드의 routeSamplesData/depthSamplesData만 nil 처리.
    /// 요약 필드·routeMetricsData·freediveSubDivesData·heartRateSamplesData·로그 자체는 보존.
    /// 저장 실패 시 rollback — 부분 정리 상태가 영속되지 않게 한다 (verify-before-delete).
    /// 정리된 레코드는 synced 마킹이 유지되므로 syncUnsyncedToiPhone이 재전송하지 않고,
    /// resendAllLogsToiPhone(전체 재전송)이 빈 route로 재전송해도 iPhone addDiveLog 머지는
    /// 비어있지 않은 routeSamples만 채택하므로 iPhone 사본을 덮어쓰지 않는다.
    @discardableResult
    func performRetentionCleanup() -> RetentionCleanupSummary {
        guard let context = modelContext else {
            return RetentionCleanupSummary(recordCount: 0, estimatedBytes: 0)
        }
        let candidates = retentionCleanupCandidates()
        guard !candidates.isEmpty else {
            return RetentionCleanupSummary(recordCount: 0, estimatedBytes: 0)
        }
        var freedBytes = 0
        for record in candidates {
            freedBytes += (record.routeSamplesData?.count ?? 0) + (record.depthSamplesData?.count ?? 0)
            record.routeSamplesData = nil
            record.depthSamplesData = nil
            // heartRateSamplesData는 유일본 — 여기서 절대 건드리지 않는다.
        }
        do {
            try context.save()
            diveLog("🧹 DiveLogStore: 보존 정리 — \(candidates.count)개 레코드, \(freedBytes / 1024)KB 확보")
            return RetentionCleanupSummary(recordCount: candidates.count, estimatedBytes: freedBytes)
        } catch {
            context.rollback()
            diveLog("❌ DiveLogStore: 보존 정리 저장 실패 — rollback: \(error)")
            return RetentionCleanupSummary(recordCount: 0, estimatedBytes: 0)
        }
    }

    /// 레코드 수. ⚠️ 로그 번호에 쓰지 말 것 — 삭제 후 번호가 겹친다(v2.1: nextDiveNumber 참조).
    func fetchDiveCount() -> Int? {
        guard let context = modelContext else { return nil }
        let descriptor = FetchDescriptor<DiveLogRecord>()
        return try? context.fetchCount(descriptor)
    }

    func loadLastDive() {
        guard let context = modelContext else { return }
        var descriptor = FetchDescriptor<DiveLogRecord>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        lastDive = (try? context.fetch(descriptor))?.first
    }

    // MARK: - Delete

    @discardableResult
    func deleteDiveLog(_ record: DiveLogRecord) -> Bool {
        deleteDiveLog(id: record.id)
    }

    /// v1.1.2 (2026-06): 워치에서 잘못 기록된 다이브 1건 삭제 — 부활 방지 포함.
    ///   ① SwiftData 로컬 삭제 + save (멱등: id로 fetch해 존재할 때만)
    ///   ② syncedToiPhoneIDs에서 제거 — resendAllLogsToiPhone(전체 재전송)이 삭제분을 되살리지 않게
    ///   ③ iPhone에 삭제 신호 전송 → iPhone이 DiveLogDeletionMarker(툼스톤) 기록 + 로컬/CloudKit 삭제.
    ///      iPhone addDiveLog는 툼스톤을 검사해 이후 어떤 재전송(파일/userInfo/큐 드레인)도 무시하므로 부활 불가.
    ///   ④ 오프라인 전송 큐에 남아있던 같은 id도 제거(연결 복원 시 drain되어 부활하는 것 차단).
    ///
    /// v2.1 (2026-09-22, 전체 점검): 성공 여부를 돌려준다. 실패는 호출부(로그북)가 .failure 햅틱 + 안내로
    ///   드러낸다 — 종전에는 다이얼로그만 닫히고 행이 그대로 남아 '삭제가 무시됐다'로 보였다. 오류 문구는
    ///   아무 화면도 읽지 않는 lastSaveErrorMessage에 **한국어 리터럴**로만 적혔다 → 로컬라이즈된 키.
    @discardableResult
    func deleteDiveLog(id: UUID) -> Bool {
        guard let context = modelContext else { return false }
        let targetID = id
        do {
            if let record = try context.fetch(
                FetchDescriptor<DiveLogRecord>(predicate: #Predicate { $0.id == targetID })
            ).first {
                context.delete(record)
                do {
                    try context.save()
                } catch {
                    // 로컬 삭제가 내구적으로 확정되지 않았다면 iPhone 툼스톤을 절대
                    // 보내지 않는다. 원격만 삭제되고 Watch 로그가 재실행 후 부활하는 불일치 차단.
                    context.rollback()
                    loadLastDive()
                    lastSaveErrorMessage = "logbook.delete.failed_body".localized
                    diveLog("❌ DiveLogStore: 단건 삭제 저장 실패 — rollback, iPhone 툼스톤 미전송: \(error)")
                    return false
                }
            }
        } catch {
            context.rollback()
            lastSaveErrorMessage = "logbook.delete.failed_body".localized
            diveLog("❌ DiveLogStore: 단건 삭제 fetch 실패 — iPhone 툼스톤 미전송: \(error)")
            return false
        }
        loadLastDive()
        // ②: 동기화 마킹 제거 → 전체 재전송 시 삭제분이 다시 올라가지 않게.
        var synced = Set(UserDefaults.standard.stringArray(forKey: Self.syncedIDsKey) ?? [])
        if synced.remove(id.uuidString) != nil {
            UserDefaults.standard.set(Array(synced), forKey: Self.syncedIDsKey)
        }
        // ①의 메모리 큐 정리(아직 저장 전이던 다이브를 삭제하는 경우 대비) + 진행 중 재시도 Task 취소.
        removePending(id: id)
        persistBackup()
        updateUnsavedFlags()
        // ③④: iPhone 툼스톤 동기화 + 오프라인 전송 큐 정리는 연결 매니저에 위임.
        WatchConnectivityManager.shared.sendDiveLogDeletion(id: id)
        diveLog("🗑 DiveLogStore: 워치 단건 삭제 — id=\(id.uuidString) (iPhone 툼스톤 동기화 요청)")
        return true
    }

    // MARK: - Reverse Geocode

    private func reverseGeocode(latitude: Double, longitude: Double, record: DiveLogRecord) {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        let geocoder = CLGeocoder()
        let recordID = record.persistentModelID

        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, error in
            guard let placemark = placemarks?.first else { return }

            let name = [placemark.locality, placemark.administrativeArea]
                .compactMap { $0 }
                .joined(separator: ", ")

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let ctx = self.modelContext,
                   let liveRecord = ctx.model(for: recordID) as? DiveLogRecord {
                    liveRecord.locationName = name.isEmpty ? nil : name
                    try? ctx.save()
                }
                self.loadLastDive()
                diveLog("📍 Location resolved: \(name)")
            }
        }
    }
}

#endif
