#if os(iOS)
import Foundation
import WatchConnectivity
import Combine
import SwiftUI
import CoreLocation

/// 다이버가 SPG에서 읽어 **직접 입력한** 시작·종료 압력의 타당성 판정 — 단위는 bar 고정.
///
/// v2.0.1 (감사 3라운드, F085): 종전 판정은 `start > 1, end >= 0, start > end`뿐이라 psi로 적은 3000/700이
///   그대로 bar로 저장되고 `pressureUserEntered = true`(실측) 표시가 붙었다. 그 SAC는 플래너 평균과
///   PersonalBaseline 학습의 입력이다. 이번 릴리스는 압력 단위 설정 UI를 두지 않으므로(오너 결정)
///   입력을 bar로 못박고 범위 밖을 거부한다. 편집 시트(EditDiveLogView)와 저장 경로(updateDiveLog)가
///   **이 함수 하나**를 쓴다 — 한쪽만 고치면 다른 쪽이 psi를 받는다(DiveLogUserPressureTests P8).
///
/// 범위 근거:
///   · 시작 50…350 bar — 레크리에이션 실린더의 최고 충전압은 300 bar(DIN)이고 350은 여유분이다.
///     psi 충전값(≈1500~4500)은 전부 넘는다. 50 bar 미만은 다이브 시작 충전이 아니다.
///     설정 스테퍼(100…300 bar)에서 온 추정 프리필은 항상 범위 안이라 위치만 고치는 저장을 막지 않는다.
///   · 종료 0 이상, 시작 **미만** — 같으면 소모량 0으로 SAC가 정의되지 않는다.
///   · 비유한 값(NaN/∞ — 붙여넣기)은 범위 밖으로 본다.
nonisolated enum SPGPressureInput {
    enum Verdict: Equatable {
        case valid
        case missing        // 한쪽이라도 비었다 — 소모량을 알 수 없다
        case outOfRange     // bar로 볼 수 없는 값(대개 psi 입력)
        case notDecreasing  // 종료 ≥ 시작
    }

    static let startBarRange: ClosedRange<Double> = 50...350

    static func validate(startBar: Double?, endBar: Double?) -> Verdict {
        guard let s = startBar, let e = endBar else { return .missing }
        guard s.isFinite, e.isFinite, startBarRange.contains(s), e >= 0 else { return .outOfRange }
        guard e < s else { return .notDecreasing }
        return .valid
    }

    /// 입력 칸 문자열 → 숫자. 편집 시트가 인라인으로 갖고 있던 식과 **같아야** 한다 —
    /// 버튼 판정과 저장 payload가 다른 파서를 쓰면 '저장은 되는데 압력만 조용히 빠지는' 상태가 생긴다.
    static func parse(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces))
    }

    /// 편집 시트(EditDiveLogView)가 두 압력 칸을 보고 내리는 판정.
    struct SheetDecision: Equatable {
        /// 다이버가 두 칸 중 하나라도 실제로 바꿨는가 — 저장 차단·빨간 안내의 기준.
        /// v2.1.1 (2026-09-25): '실측' 승격 기준은 이것이 **아니다**(→ endWasEdited, savePayload).
        let wasEdited: Bool
        /// v2.1.1 (2026-09-25): 다이버가 **종료** 칸을 실제로 바꿨는가 — 압력을 '실측'으로 승격하는 유일한 편집 신호.
        ///   종료 칸 프리필은 워치 GasEstimator의 **추정** 종료압이다. 시작만 고친 저장을 실측으로 올리면
        ///   소모량의 절반이 모델 값인 SAC가 PersonalBaseline에 들어간다(표본은 지울 수 없다).
        let endWasEdited: Bool
        /// 저장 버튼을 막는가.
        let blocksSave: Bool
        /// 안내 문구를 오류(빨강)로 보여주는가.
        let hintIsError: Bool
    }

    /// **저장 차단과 빨간 안내는 다른 질문이다.** 하나로 묶으면 둘 중 하나는 반드시 틀린다.
    ///
    /// v2.0.1 (핫픽스) 저장 차단 = '다이버가 고친 값이 틀렸을 때만'.
    ///   2.0 (148)부터 로그 종료압은 GasEstimator의 하한 0을 그대로 쓴다(ScubaLogGasEstimate.unknown = 0;
    ///   가스를 다 쓴 다이브와 복구 finalize). 프리필은 `endBar > 1`이라 종료 칸이 비고 판정은 `.missing`인데,
    ///   종전 조건(`입력 있음 && 유효하지 않음`)은 그것만으로 저장을 막았다 — 다이버가 한 글자도 넣지 않았는데
    ///   시트가 열리는 순간 저장이 꺼져 위치·메모·버디조차 고칠 수 없었다. 빠져나오려면 SPG 값을 지어내야 하고,
    ///   그 숫자는 pressureUserEntered = true로 저장돼 플래너 평균 SAC에 들어간다.
    ///
    /// 빨간 안내 = '값 자체가 틀렸으면 손대지 않아도'.
    ///   F085 판정 전(2.0 147)에 psi로 저장된 3000/700은 이미 '실측'으로 남아 있고,
    ///   DivePlannerView의 평균 SAC 필터(`avgSAC > 5.0`)는 그것을 거르지 못한다. 이 화면이 그 로그가
    ///   잘못됐다고 말하는 **유일한 곳**이므로, 잠금은 풀되 진단은 끄지 않는다.
    ///   손대지 않은 `.missing`만 초록이다 — 그것은 '틀린 값'이 아니라 '없는 값'이고 상세 화면도 `—`로 그린다.
    static func sheetDecision(startText: String, endText: String,
                              initialStartText: String, initialEndText: String) -> SheetDecision {
        let wasEdited = startText != initialStartText || endText != initialEndText
        // 입력 유무는 트림 **전** 원문으로 본다 — 공백만 남긴 칸은 다이버가 건드린 흔적이고, 파싱하면 nil이다.
        let hasInput = !(startText.isEmpty && endText.isEmpty)
        let verdict = validate(startBar: parse(startText), endBar: parse(endText))
        let isWrong = hasInput && verdict != .valid
        // v2.1.1 (2026-09-25): 종료 편집은 **숫자**로 비교한다 — 공백·앞자리 0만 바뀐 칸(붙여넣기)은 여전히
        //   워치 추정치이므로 실측 승격 신호가 되면 안 된다. 빈 칸 → 숫자(종료압 미기록에 처음 적음)는 편집이다.
        return SheetDecision(wasEdited: wasEdited,
                             endWasEdited: parse(endText) != parse(initialEndText),
                             blocksSave: isWrong && wasEdited,
                             hintIsError: isWrong && (wasEdited || verdict != .missing))
    }

    /// 편집 시트가 updateDiveLog에 넘기는 압력.
    ///   · 둘 다 non-nil — SPG 실측 한 쌍. updateDiveLog가 `pressureUserEntered = true`를 붙이고 SAC를 다시 계산한다.
    ///   · 시작만 non-nil — 시작압 정정. 값은 저장하지만 실측 표시·SAC·학습은 건드리지 않는다.
    ///   · 둘 다 nil — 압력은 그대로다.
    struct SavePayload: Equatable {
        let startBar: Double?
        let endBar: Double?
        static let untouched = SavePayload(startBar: nil, endBar: nil)
        /// 이 저장이 로그를 SPG 실측으로 표시하는가(updateDiveLog의 승격 조건과 같은 모양).
        var marksMeasured: Bool { startBar != nil && endBar != nil }
    }

    /// v2.1.1 (2026-09-25, 감사 — 2.1부터 라이브): **종료압을 다이버가 적었을 때만 실측이다.**
    ///
    /// 결함: 종전 payload 게이트는 `pressureIsValid && (wasEdited || 이미 실측)`이었고 wasEdited는 '두 칸 중 하나라도'였다.
    ///   종료 칸은 워치의 **추정** 종료압으로 미리 채워지므로, 시작만 200 → 210으로 고친 저장이 추정 종료압과 한 쌍으로
    ///   '실측'(pressureUserEntered = true)이 됐고, measuredSACToLearnOnSPGEntry가 그 SAC를 PersonalBaseline에 가르쳤다 —
    ///   표본이 없으면 α = 1이라 모델 값이 그대로 개인 기준이 되고, 한 번 들어간 표본은 뺄 수 없다.
    ///   CLAUDE.md: SAC 학습은 독립적으로 측정한 SPG 값만 쓴다.
    ///
    /// 규칙:
    ///   1. 판정이 `.valid`가 아니면 아무것도 넘기지 않는다(종전과 같다 — 차단·안내는 sheetDecision이 맡는다).
    ///   2. 이미 실측이던 로그, 또는 종료 칸을 고친 저장 → 한 쌍(실측). 이미 실측이면 updateDiveLog가 재학습을 막는다.
    ///   3. 시작 칸만 고친 저장 → 시작압만. 다이버가 읽은 숫자라 버리지 않는다(버리면 '저장'으로 닫히고 값이 조용히
    ///      사라진다 — v1.1.7이 지운 실패-를-성공처럼 보이기). 종료·소모량은 추정 태그를 유지한다.
    ///   4. 아무것도 안 고침 → 압력 없음.
    ///
    /// 알고 남긴 것: 종료 칸의 프리필과 **같은 숫자를 다시 타이핑**해도 문자열이 같으니 실측이 되지 않는다.
    ///   입력 흔적(onChange)으로 잡으면 '한 글자 넣었다 지운' 추정치도 실측이 된다 — 거짓 음성(추정 태그 유지)은
    ///   되돌릴 수 있고 거짓 양성(모델 값 학습)은 되돌릴 수 없으므로 보수 쪽을 골랐다. 명시적 '확인' 버튼은 오너 결정.
    static func savePayload(start: Double?, end: Double?, isValid: Bool,
                            wasEdited: Bool, endWasEdited: Bool,
                            alreadyUserEntered: Bool) -> SavePayload {
        guard isValid, let s = start, let e = end,
              validate(startBar: s, endBar: e) == .valid else { return SavePayload(startBar: nil, endBar: nil) }
        if alreadyUserEntered || endWasEdited { return SavePayload(startBar: s, endBar: e) }
        if wasEdited { return SavePayload(startBar: s, endBar: nil) }
        return SavePayload(startBar: nil, endBar: nil)
    }

    /// v2.1.1 (2026-09-25, 리뷰 반영): 시작압만 정정할 때 **추정** 종료압을 같은 폭만큼 옮긴다.
    ///
    ///   워치의 추정 종료압은 `설정 시작압 − 모델 소모량/용량`이다(ScubaLogGasEstimate.endBar → GasEstimator.remainingBar,
    ///   0에서 바닥). 시작압만 200 → 230으로 고치고 종료압(60, 200 기준)을 그대로 두면 카드가 '사용 170 bar(추정)'를
    ///   보인다 — 모델은 140 bar를 썼고 SAC는 140 기준 그대로라, 한 카드의 두 추정치가 서로 다른 소모량을 말한다.
    ///   같은 폭으로 옮기면 워치가 올바른 시작압으로 기록했을 값과 같다(바닥 0까지 선형).
    ///
    ///   옮기지 않는 경우: 종료압이 '값 없음'(≤ 1 bar — 크래시 복구·요약 스텁의 0, DiveLogGasDisplay.unknownEndBarCeiling과
    ///   같은 경계)이면 모름을 숫자로 바꾸지 않는다. 기존 시작압이 없으면(≤ 1) 옮길 기준이 없다.
    static func shiftedEstimatedEnd(oldStart: Double, newStart: Double, oldEnd: Double) -> Double {
        guard oldStart.isFinite, newStart.isFinite, oldEnd.isFinite,
              oldStart > 1, oldEnd > 1 else { return oldEnd }
        return max(0, oldEnd + (newStart - oldStart))
    }

    /// v2.1.1 (2026-09-25, 리뷰 반영): 워치 재전송 병합(addDiveLog)의 시작·종료압 규칙 — **비어 있을 때만 채운다.**
    ///   들어온 값이 '값 없음'(≤ 1 bar — 요약 스텁의 0)이면 버리고, 다이버가 적은 실측이면 덮지 않으며, 폰 값이 이미 있으면
    ///   그대로 둔다. 워치 한 기록의 압력은 다이브 뒤 바뀌지 않으므로 폰 값이 다르면 그것은 다이버의 시작압 정정이다.
    static func resendFill(current: Double, incoming: Double, userEntered: Bool) -> Double {
        (incoming > 1 && !userEntered && current <= 1) ? incoming : current
    }
}

/// v3.3: @MainActor로 isolate — AuthManager/SubscriptionManager와 일관성 확보
/// 이전: Task {}와 DispatchQueue.global() 콜백에서 @Published를 직접 변경 → Swift 6 strict concurrency 경고 가능
/// 수정: 전체 클래스 @MainActor → 비UI 무거운 작업(CloudKit, 분석)은 명시적 Task.detached로 분리
@MainActor
final class iPhoneDiveViewModel: ObservableObject {
    enum DataAccessState: Equatable {
        case inactive
        case ready
        case deleting
        case blockedByDifferentOwner
        case blockedUnresolvedLegacy
    }

    @Published private(set) var dataAccessState: DataAccessState = .inactive
    @Published var settings = AppSettings()
    @Published var tankConfig = TankConfig()
    @Published var logs: [DiveLog] = []
    /// v2.2 (lane A): 다른 컴퓨터·로그북에서 UDDF로 가져온 다이브 — `logs`와 **다른 타입, 다른 저장소**.
    ///   비행금지·조직 이력·PersonalBaseline·AI 리포트·CloudKit·워치 경로는 전부 `logs`만 읽는다(격리 이유는
    ///   ImportedDiveLog.swift 머리말). 로드·저장·삭제는 iPhoneDiveViewModel+ImportedLogs.swift.
    @Published var importedLogs: [ImportedDiveLog] = []
    /// 가져온 다이브 파일 로드 상태 — `.loaded`가 되기 전에는 가져오기·삭제가 파일을 쓰지 않는다(덮어쓰기 방지).
    @Published var importedLogsLoadState: ImportedLogsLoadState = .idle
    @Published var logDeletionMarkers: [DiveLogDeletionMarker] = []
    /// 리포트 삭제 툼스톤 — 로그(DiveLogDeletionMarker)와 동일 패턴.
    /// 클라우드 삭제가 실패/지연돼도 mergeReports 결과에서 부활하는 것을 로컬에서 차단.
    /// (DiveReport.id 는 CloudKit 라운드트립에서 안정 — 로그 id 와 별개이므로 별도 툼스톤 필요)
    @Published var reportDeletionMarkers: [DiveLogDeletionMarker] = []

    // Cloud sync state (UI overlay)
    @Published var isCloudSyncing: Bool = false
    /// v4.0.6 — 디바이스 마이그레이션: 첫 로그인 시 iCloud에서 모든 데이터 복원 중
    @Published var isRestoringFromiCloud: Bool = false
    @Published var restoreProgressMessage: String = ""

    /// v4.0.8 (audit fix M4/M7): CloudKit sync 결과를 UI에 노출.
    enum CloudSyncStatus: Equatable {
        case idle           // 아직 sync 안 함
        case syncing        // 진행 중
        case succeeded      // 마지막 sync 성공
        case offline(String)// v1.1.2: 일시적(네트워크/서버혼잡) 실패 — 로컬 저장됨·온라인 시 자동 재시도. 차분 표시(빨강/모달 아님).
        case failed(String) // 마지막 sync 실패 — 조치 필요(인증/용량 등)
    }
    @Published var cloudSyncStatus: CloudSyncStatus = .idle

    // v1.2 (2026-06 실사용 점검): saveLogs CloudKit 업로드 디바운스 상태 —
    //   Watch 메시지 폭주(귀가 시 transferUserInfo 큐 드레인) 시 호출당 동시 Task 생성 방지.
    private var cloudSyncDebounceTask: Task<Void, Never>?
    private var pendingCloudSyncWantsOverlay = false

    /// 현재 메모리에 로드된 자료의 해시된 소유자. raw Apple ID는 보관하지 않는다.
    private var activeOwnerToken: String?

    /// v2.2 (lane A): internal — 가져온 다이브의 비동기 로드(다른 파일의 확장)가 세대·소유자를 확인한다.
    struct DataWorkContext: Equatable {
        let generation: Int
        let ownerToken: String
    }

    private struct PendingOwnedReport {
        let report: DiveReport
        let context: DataWorkContext
        let expiresAt: Date
    }

    private var startupTasks: [Task<Void, Never>] = []
    private var singleReportGenerationTask: Task<Void, Never>?
    private var batchReportGenerationTask: Task<Void, Never>?
    private var reportCloudSyncTask: Task<Void, Never>?
    private var profileCloudSyncTask: Task<Void, Never>?
    private var pendingOwnedReports: [PendingOwnedReport] = []

    // v1.1.5 (2026-07, 외부 리뷰 P0): 데이터 세대 토큰 — 계정 삭제 '이전'에 시작돼 await에서 중단됐던
    //   CloudKit 동기화/복구/백업/디바운스 업로드가 삭제 '후' 재개되어, 지운 로그·리포트를 로컬과
    //   CloudKit에 되살리는 것을 차단한다(@MainActor는 await 경계의 교차 실행을 막지 못함).
    //   동기화 함수들은 진입 시 세대를 캡처하고, await 재개 후 변이/업로드 전에 대조한다.
    private var dataGeneration: Int = 0

    /// 계정 삭제 시작 전(AccountDeletionView) 호출 — CloudKit뿐 아니라
    /// 분석/지오코딩/스타트업 완료가 삭제 후 자료를 되살리지 못하게 전부 취소·무효화.
    func invalidateInFlightCloudWorkAfterAccountDeletion() {
        invalidateAllDataWork()
        if dataAccessState == .ready { dataAccessState = .deleting }
        dlog("🧨 In-flight cloud work invalidated (account deletion) — dataGeneration=\(dataGeneration)")
    }

    /// 계정 삭제가 실패했을 때는 동일 소유자의 로컬 자료를 그대로 재개한다.
    func resumeDataAccessAfterFailedAccountDeletion() {
        guard let owner = activeOwnerToken, AccountDataOwnership.activeOwnerToken == owner else { return }
        dataAccessState = .ready
    }

    /// 모든 영속 삭제가 성공한 후 메모리와 프로세스 owner context도 해제.
    func completeAccountDeletion() {
        deactivateDataAccess()
    }

    @discardableResult
    func activateDataAccess(for userID: String) -> Bool {
        let owner = AuthManager.ownerToken(for: userID)
        if activeOwnerToken == owner, dataAccessState == .ready,
           AccountDataOwnership.activeOwnerToken == owner {
            return true
        }

        invalidateAllDataWork()
        clearUserDataFromMemory()
        activeOwnerToken = nil

        switch AccountDataOwnership.authorize(userID: userID) {
        case .allowExisting, .claimEmptyStore:
            activeOwnerToken = owner
            dataAccessState = .ready
            loadUserDataForAuthorizedOwner()
            scheduleAuthorizedStartupWork()
            dlog("🔐 Local data owner authorized: \(owner.prefix(8))...")
            return true
        case .blockedByDifferentOwner:
            dataAccessState = .blockedByDifferentOwner
            dlog("⛔️ Local data access blocked — a different account owns this store")
            return false
        case .blockedUnresolvedLegacy:
            dataAccessState = .blockedUnresolvedLegacy
            dlog("⛔️ Legacy local data has no trusted owner — automatic claim blocked")
            return false
        }
    }

    func deactivateDataAccess() {
        invalidateAllDataWork()
        activeOwnerToken = nil
        AccountDataOwnership.deactivate()
        clearUserDataFromMemory()
        dataAccessState = .inactive
    }

    func isDataAccessAuthorized(for userID: String?) -> Bool {
        guard let userID else { return false }
        let owner = AuthManager.ownerToken(for: userID)
        return dataAccessState == .ready
            && activeOwnerToken == owner
            && AccountDataOwnership.activeOwnerToken == owner
    }

    func captureDataWorkContext() -> DataWorkContext? {
        guard dataAccessState == .ready,
              let owner = activeOwnerToken,
              AccountDataOwnership.activeOwnerToken == owner else { return nil }
        return DataWorkContext(generation: dataGeneration, ownerToken: owner)
    }

    func isCurrentDataWork(_ context: DataWorkContext) -> Bool {
        context.generation == dataGeneration
            && context.ownerToken == activeOwnerToken
            && context.ownerToken == AccountDataOwnership.activeOwnerToken
            && dataAccessState == .ready
    }

    @discardableResult
    private func cloudOwnerGateAllowsSync() -> Bool {
        guard !AccountDataOwnership.rejectedForeignCloudRecord else {
            hasPreparedCloudSync = false
            // v2.0 (2026-09, 전체 감사): 사용자가 읽는 본문인데 이 하나만 하드코딩 영어였다(14개 로케일 전부).
            cloudSyncStatus = .failed("cloud.error.foreign_owner".localized)
            dlog("⛔️ Cloud sync blocked — foreign data owner record detected")
            return false
        }
        return true
    }

    private func invalidateAllDataWork() {
        dataGeneration += 1
        cloudSyncDebounceTask?.cancel()
        cloudSyncDebounceTask = nil
        singleReportGenerationTask?.cancel()
        singleReportGenerationTask = nil
        batchReportGenerationTask?.cancel()
        batchReportGenerationTask = nil
        reportCloudSyncTask?.cancel()
        reportCloudSyncTask = nil
        profileCloudSyncTask?.cancel()
        profileCloudSyncTask = nil
        startupTasks.forEach { $0.cancel() }
        startupTasks.removeAll()
        pendingCloudSyncWantsOverlay = false
        hasPreparedCloudSync = false
        isPreparingCloudSync = false
        isGeneratingReport = false
        generatingReportLogIDs.removeAll()
        reportGenNeedsRerun = false
        pendingOwnedReports.removeAll()
        isCloudSyncing = false
        isRestoringFromiCloud = false
        restoreProgressMessage = ""
    }

    /// await 이전(base), CloudKit 병합 결과(merged), await 동안 계속 변한 현재 메모리(current)를
    /// 3-way로 합친다. 현재에서 새로 생기거나 수정/삭제된 항목이 stale fetch snapshot에 덮이지 않고,
    /// 양쪽 삭제 툼스톤은 newest-wins 합집합으로 유지된다.
    struct SyncState {
        var logs: [DiveLog]
        var reports: [DiveReport]
        var logDeletionMarkers: [DiveLogDeletionMarker]
        var reportDeletionMarkers: [DiveLogDeletionMarker]
    }

    /// v2.0.1 (감사 P1): 머지가 **내용을** 바꿨는가 — modifiedDate만 다른 경우는 '변경 없음'이다.
    ///
    ///   워치는 다이브를 두 번 보낸다(1차: 경로 없음 / 2차 ~30 s 뒤: 1 Hz 경로 + 출수 GPS).
    ///   2차가 머지돼도 modifiedDate가 업로드 워터마크를 넘지 못하면 디바운스 업로드의
    ///   `modifiedDate > lastUpload` 필터에서 빠져 경로가 CloudKit에 영영 올라가지 않는다.
    ///   그래서 '실제로 바뀐 머지'만 골라 시각을 올린다 — 안 바뀐 머지까지 올리면 매 재전송이
    ///   전체 업로드를 유발한다.
    ///
    ///   DiveLog는 Equatable이 아니므로(Identifiable, Codable) 인코딩으로 비교한다.
    ///   인코딩에 실패하면 **바뀐 것으로 본다** — 한 번 더 업로드하는 쪽이 유실보다 안전하다.
    nonisolated static func mergeChangedContent(before: DiveLog, after: DiveLog) -> Bool {
        var probe = after
        probe.modifiedDate = before.modifiedDate
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let a = try? encoder.encode(before), let b = try? encoder.encode(probe) else { return true }
        return a != b
    }

    /// 2.2 통합 w1: reconcileSyncState의 'await 동안 이 기기에서 바뀌었나' 판정 — **결정적**이어야 한다.
    ///   종전에는 `JSONEncoder().encode(before) != encode(now)`였고 sortedKeys가 없었다. iOS 런타임의 JSONEncoder는 같은 값을
    ///   인코딩할 때마다 키 순서가 달라서(같은 DiveLog 200쌍 중 0쌍 일치 — 2.2 lane timezone 측정), base와 current에 모두 있는
    ///   항목은 늘 '바뀐 것'이 됐다. 그래서 mergeLogs가 고른 클라우드 승자(다른 기기의 편집)를 이 기기의 옛 사본으로 되돌렸고,
    ///   '교체' 복원은 공유 로그를 교체하지 않았다(SyncReconcileDeterminismTests). mergeChangedContent와 같은 sortedKeys 비교다.
    ///   인코딩에 실패하면 **바뀐 것으로 본다** — 이 기기 사본을 지키는 쪽이 유실보다 안전하다.
    nonisolated static func syncContentDiffers<T: Encodable>(_ a: T, _ b: T) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let x = try? encoder.encode(a), let y = try? encoder.encode(b) else { return true }
        return x != y
    }

    nonisolated static func reconcileSyncState(
        base: SyncState,
        merged: SyncState,
        current: SyncState
    ) -> SyncState {
        func newestMarkers(_ groups: [[DiveLogDeletionMarker]]) -> [DiveLogDeletionMarker] {
            var byID: [UUID: DiveLogDeletionMarker] = [:]
            for marker in groups.joined() {
                if let existing = byID[marker.id] {
                    if marker.deletedAt > existing.deletedAt { byID[marker.id] = marker }
                } else {
                    byID[marker.id] = marker
                }
            }
            return byID.values.sorted { $0.deletedAt > $1.deletedAt }
        }

        let logMarkers = newestMarkers([
            base.logDeletionMarkers, merged.logDeletionMarkers, current.logDeletionMarkers
        ])
        let reportMarkers = newestMarkers([
            base.reportDeletionMarkers, merged.reportDeletionMarkers, current.reportDeletionMarkers
        ])

        let baseLogs = Dictionary(base.logs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let currentLogs = Dictionary(current.logs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var resultLogs = Dictionary(merged.logs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in baseLogs.keys where currentLogs[id] == nil {
            resultLogs.removeValue(forKey: id) // await 중 로컬 삭제
        }
        for (id, now) in currentLogs {
            if let before = baseLogs[id] {
                // 2.2 통합 w1: await 동안 이 기기에서 바뀌었으면 이 기기 사본. 바뀌지 않았으면 병합·교체 결과의 사본을 쓰되,
                //   결과에 **없으면** 이 기기 사본을 남긴다 — '교체' 복원 결과는 iCloud 사본뿐이라, 업로드되지 않은 이 기기 로그가
                //   (판정이 결정적이 되는 순간) 사라진다. 삭제는 아래 툼스톤이 따로 지운다(다른 기기에서 지운 로그는 되살아나지 않는다).
                //   병합(fullSync)의 결과는 이 기기 로그를 모두 담으므로(mergeLogs는 로컬에서 시작) 그 경로는 달라지지 않는다.
                if syncContentDiffers(before, now) || resultLogs[id] == nil { resultLogs[id] = now }
            } else {
                resultLogs[id] = now // await 중 Watch 수신/신규 로그
            }
        }
        for id in logMarkers.map(\.id) { resultLogs.removeValue(forKey: id) }
        // 2.2 통합 w1: 결과가 클라우드 사본(병합의 클라우드 승자, 교체 복원)이면 CloudKit에 없는 이 기기 전용 값
        //   (산소 노출 기록·서브 잠수 심박·줄지 않은 수심 샘플)을 되돌려 싣는다 — 승자에 값이 없을 때만(SyncLocalOnlyFields).
        //   시간대는 아래 반환부의 carryingLocalStamps가 같은 이유로 맡는다.
        for (id, kept) in currentLogs {
            guard let winner = resultLogs[id] else { continue }
            resultLogs[id] = SyncLocalOnlyFields.carrying(into: winner, from: kept)
        }

        let baseReports = Dictionary(base.reports.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let currentReports = Dictionary(current.reports.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var resultReports = Dictionary(merged.reports.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in baseReports.keys where currentReports[id] == nil {
            resultReports.removeValue(forKey: id) // await 중 삭제/캡 축출
        }
        for (id, now) in currentReports {
            // 2.2 통합 w1: 이 기기에 있는 리포트는 **이 기기 사본**이다(await 중 생성·수신된 리포트 포함). 리포트는 불변(let)이고
            //   CloudKit 사본은 심박 파생 값(avgHR/maxHR·심박 급상승 존·riskTimeline·구간 심박…)을 뺀 투영이라, 같은 id의 클라우드
            //   사본이 더 새로울 수 없다 — mergeReports도 로컬을 지킨다. 종전 코드는 sortedKeys 없는 비교 덕에 우연히 이렇게 동작했고,
            //   판정을 결정적으로 고치면 '교체' 복원이 이 기기의 심박 파생 값을 지우게 된다. 그래서 규칙을 명시한다.
            //   iCloud에만 있는 리포트는 merged에서 온다. 삭제는 위(await 중 로컬 삭제)와 아래 툼스톤이 지운다.
            resultReports[id] = now
        }
        for id in reportMarkers.map(\.id) { resultReports.removeValue(forKey: id) }

        return SyncState(
            // 2.2 (lane timezone 리뷰 #1): 클라우드 사본에 시간대가 없을 수 있다(게이트 전에 올라간 로그·구버전 레코드 — 2.2 cloudon
            //   뒤에도) — 클라우드 사본으로 남은 로그에 이 기기(current)의
            //   시간대 기록을 되돌려 싣는다. '교체' 복원도 여기를 지난다(병합만 지키면 교체 복원이 기록을 지운다).
            logs: DiveTimeZoneMigration.carryingLocalStamps(into: resultLogs.values.sorted { $0.date > $1.date },
                                                            from: current.logs),
            reports: resultReports.values.sorted { $0.diveDate > $1.diveDate },
            logDeletionMarkers: logMarkers,
            reportDeletionMarkers: reportMarkers
        )
    }

    private var currentSyncState: SyncState {
        SyncState(
            logs: logs,
            reports: diveReports,
            logDeletionMarkers: logDeletionMarkers,
            reportDeletionMarkers: reportDeletionMarkers
        )
    }

    /// 네 컬렉션을 한 MainActor turn에서 함께 교체해 중간 상태를 UI/저장 작업이 관찰하지 않게 한다.
    private func applySyncStateAtomically(_ state: SyncState) {
        // 2.2 (lane timezone): 클라우드에서만 온 로그(새 기기 복원 — 클라우드 사본에 시간대가 없을 때)도 이 기기가 처음
        //   보는 순간의 시간대로 고정한다. 이 기기에 있던 기록은 reconcileSyncState가 이미 되돌려 실었다(carryingLocalStamps —
        //   병합·교체 복원·수동 백업 세 경로 모두).
        logs = DiveTimeZoneMigration.stampingLegacy(state.logs).logs
        diveReports = state.reports
        logDeletionMarkers = state.logDeletionMarkers
        reportDeletionMarkers = state.reportDeletionMarkers
    }

    // AI Analytics
    @Published var latestReport: DiveReport? = nil
    @Published var diveReports: [DiveReport] = []
    @Published var personalBaseline: PersonalBaseline = PersonalBaseline()

    // Watch 연결
    private let connectivity = WatchConnectivityManager.shared
    private var cancellables = Set<AnyCancellable>()
    private var hasPreparedCloudSync = false
    private var isPreparingCloudSync = false
    /// v4.0.6 (May 6) — 마지막 성공적인 CloudKit sync 시각 (foreground 재진입 retry용).
    /// 사용자 보고: "재설치 후 iCloud 로그가 복원 안 됨" → sync가 한 번 실패하면 retry 안 됐음.
    /// 30초 이상 지났으면 prepareCloudSync 재실행 허용 → 자연 retry 메커니즘.
    private var lastCloudSyncAt: Date? = nil

    /// Guard flag to prevent settings/tankConfig sync feedback loop.
    /// Set to true while applying settings received from the peer (Watch),
    /// so the $settings / $tankConfig Combine pipelines skip re-sending.
    private var isReceivingFromPeer = false
    
    // Watch 연결 상태 — v1.1.4 (2026-07 실기기): isReachable(양쪽 앱 동시 포그라운드일 때만 true)로 표시하던 것을
    //   '페어링 + 워치앱 설치' 기준으로 변경. isReachable은 순간적 도달성이라, 워치가 정상 연결돼 있어도(화면 꺼짐/
    //   백그라운드) "연결 안됨"으로 자주 떠 사용자에게 혼란을 줬다. 페어링+설치 상태면 큐 기반 전송
    //   (transferUserInfo/applicationContext)으로 동기화되므로 '연결됨'이 맞다. 실시간 도달성(sendMessage)은
    //   각 전송 함수 내부에서 isReachable로 별도 확인한다. (아래 setup에서 CombineLatest로 갱신)
    @Published private(set) var isWatchConnected: Bool = false
    
    // 통계 데이터 — v2.2 (io, 오너 결정 §7): 로그북 통계는 가져온 다이브를 포함한다(logbookStatSamples, 확장 파일).
    //   안전 계산(비행금지·조직·NDL·감압·CNS)은 이 값을 읽지 않고 `logs`만 읽는다(LogbookStatisticsIsolationTests).
    var totalDiveTime: TimeInterval {
        DiveAggregateStats.totalDiveTime(samples: logbookStatSamples)
    }
    
    var totalDives: Int {
        logbookStatSamples.count
    }
    
    var cumulativeDepth: Double {
        logs.reduce(0) { $0 + $1.maxDepth }
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    init() {
        setupWatchConnectivity()
        setupAnalyticsObservers()
        setupCloudBackupObserver()
    }

    /// v2.1 (2026-09-22, 전체 점검): iCloud 백업 토글을 동기화 표시에 반영한다.
    ///   토글(CloudBackupSettingsView)은 `CloudKitManager.setBackupEnabled`만 부르고 이 VM의 상태를 건드리지 않아,
    ///   끈 뒤에도 세션 내내 SYNCED·SYNC FAILED가 남고 새 다이브마다 백업 HUD가 떴다.
    ///   끄면 '로컬 전용'으로 내리고 HUD를 걷는다. 켜면 30초 throttle을 풀어, 토글이 부르는 prepareCloudSync가
    ///   실제로 돌아 상태를 다시 계산하게 한다 — 꺼져 있던 동안의 저장분은 올라가지 않았으므로 직전 성공은 근거가 아니다.
    ///   (@Published는 willSet에서 방출하므로 manager의 값이 아니라 전달된 값을 쓴다.)
    private func setupCloudBackupObserver() {
        CloudKitManager.shared.$backupEnabled
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.lastCloudSyncAt = nil
                } else {
                    self.cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable(
                        self.cloudSyncStatus, backupEnabled: false,
                        iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                        accountMessage: "cloud.error.account".localized)
                    self.pendingCloudSyncWantsOverlay = false
                    self.isCloudSyncing = false
                }
            }
            .store(in: &cancellables)
    }

    private func loadUserDataForAuthorizedOwner() {
        loadSettings()
        loadTankConfig()
        loadLogs()
        loadImportedLogs()   // v2.2 (lane A): 가져온 다이브 — 로컬 전용 별도 저장소, 메인 밖에서 읽는다
        loadLogDeletionMarkers()
        loadReportDeletionMarkers()
        loadReports()
        personalBaseline = .load()
        loadPhotoProjects()
        loadVideoProjects()
        // v1.1.7 (2차 감사 P0): 인증 전 도착해 보관된 워치 로그를 재투입 — 삭제 epoch/tombstone 게이트는
        //   addDiveLog 내부에서 그대로 재적용되므로 정책 우회가 아니다.
        drainPendingInboundLogs()
        drainPendingInboundDeletions()   // v1.1.7: 로그 재투입 뒤에 삭제 적용(순서 중요 — 되살아난 로그도 지운다)
        drainPendingInboundReports()
        drainPendingInboundPeerConfig()   // v2.0 (감사): 게이트 전에 도착한 워치 설정·탱크 재투입
        // v1.1.7 (2차 감사 P1): 이 기기에서 Live Activity가 한 번도 무장되지 않은 상태(재설치·기기 교체·
        //   iCloud 복원)에서 진행 중인 비행금지가 카드·Live Activity·해제 알림 어디에도 안 뜨던 문제 —
        //   로그의 noFlyUntil이 아직 미래면 로그 데이터로 무장한다(멱등 가드는 매니저가 보유).
        armNoFlyActivityFromLogsIfNeeded()
    }

    /// v1.1.7 (2차 감사 P1): 로그에 남아 있는 유효한 비행금지로 Live Activity/알림 체인을 무장.
    ///   - 이미 활성이면 아무것도 하지 않음(매니저의 ±2s 멱등 가드 + activityState 검사).
    ///   - '가장 최근의 noFlyUntil 보유 로그' 기준 — 홈 카드(recentNoFlyUntil)와 동일한 판정 소스.
    func armNoFlyActivityFromLogsIfNeeded() {
        guard captureDataWorkContext() != nil else { return }
        guard !NoFlyLiveActivityManager.shared.isActive else { return }
        guard let candidate = logs
            .filter({ $0.noFlyUntil != nil })
            .max(by: { $0.date < $1.date }),
              let noFlyUntil = candidate.noFlyUntil,
              noFlyUntil > Date() else { return }
        NoFlyLiveActivityManager.shared.startNoFlyActivity(
            maxDepth: candidate.maxDepth,
            diveDuration: Int(candidate.duration),
            noFlyUntil: noFlyUntil
        )
        dlog("✈️ No-fly armed from stored log (until \(noFlyUntil)) — activity/notification chain restored")
    }

    /// v1.1.7 (2차 감사 P0): 데이터 접근 준비 전 도착한 로그를 UserDefaults에 보관(중복 제거·상한).
    private func enqueuePendingInboundLog(_ log: DiveLog) {
        var queued: [DiveLog] = []
        if let data = UserDefaults.standard.data(forKey: Self.pendingInboundLogsKey),
           let decoded = try? JSONDecoder().decode([DiveLog].self, from: data) {
            queued = decoded
        }
        // v1.1.7 (2026-09, 실기기 전 감사): **덮어쓰지 않고 둘 다 보관한다.**
        //   워치는 같은 다이브를 두 번 보낸다 — 경로 없는 요약 stub과 경로·GPS·탱크·SAC·GF를 실은
        //   full 로그 — 그리고 도착 순서는 보장되지 않는다. 종전 `queued[idx] = log`는 나중에 온
        //   stub이 이미 큐에 있던 full 판본을 지워, 그 다이브의 무거운 필드가 영구히 사라졌다
        //   (워치는 전달 성공 시점에 '동기화 완료'로 표시하고 재전송하지 않는다).
        //   필드별 머지는 addDiveLog가 이미 정확히 하고 있으므로, 큐는 판본을 보존하기만 하고
        //   드레인이 도착 순서대로 addDiveLog에 넘긴다 — 머지 규칙의 단일 소스를 지킨다.
        //   같은 id의 판본은 2개까지만 둔다(요약 + full이 실제 패턴이고, 그 이상은 큐를 잠식한다).
        let sameId = queued.enumerated().filter { $0.element.id == log.id }
        if sameId.count >= 2, let oldestIdx = sameId.first?.offset {
            queued.remove(at: oldestIdx)
        }
        queued.append(log)
        if queued.count > Self.pendingInboundLogsCap {
            queued = Array(queued.suffix(Self.pendingInboundLogsCap))
        }
        if let encoded = try? JSONEncoder().encode(queued) {
            UserDefaults.standard.set(encoded, forKey: Self.pendingInboundLogsKey)
        }
    }

    /// v1.1.7 (2026-09, 감사): 접근 게이트 전에 도착한 **삭제 요청** 보관.
    ///   워치는 transferUserInfo 한 번으로 끝내고 재전송하지 않으므로, 여기서 버리면 사용자가 워치에서
    ///   지운 다이브가 아이폰과 iCloud에 되살아나 영원히 남는다.
    private func enqueuePendingInboundDeletion(_ id: UUID) {
        var queued = UserDefaults.standard.stringArray(forKey: Self.pendingInboundDeletionsKey) ?? []
        let s = id.uuidString
        guard !queued.contains(s) else { return }
        queued.append(s)
        if queued.count > Self.pendingInboundLogsCap {
            queued = Array(queued.suffix(Self.pendingInboundLogsCap))
        }
        UserDefaults.standard.set(queued, forKey: Self.pendingInboundDeletionsKey)
    }

    private func drainPendingInboundDeletions() {
        guard captureDataWorkContext() != nil else { return }
        let queued = UserDefaults.standard.stringArray(forKey: Self.pendingInboundDeletionsKey) ?? []
        guard !queued.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: Self.pendingInboundDeletionsKey)
        let ids = queued.compactMap { UUID(uuidString: $0) }
        guard !ids.isEmpty else { return }
        dlog("🗑 Draining \(ids.count) queued dive-log deletion(s) received before data access was ready")
        deleteDiveLogs(ids: Set(ids))
    }

    /// v1.1.7 (2026-09, 감사): 접근 게이트 전에 도착한 **실측 리포트** 보관.
    ///   워치는 샘플 파일을 didFinish(error: nil)에서 지우므로 재생성이 불가능하다 — 버리면 그 다이빙의
    ///   실측 기반 AI 리포트와 측정 수심 프로파일이 영구히 사라진다.
    private func enqueuePendingInboundReport(_ report: DiveReport) {
        var queued: [DiveReport] = []
        if let data = UserDefaults.standard.data(forKey: Self.pendingInboundReportsKey),
           let decoded = try? JSONDecoder().decode([DiveReport].self, from: data) {
            queued = decoded
        }
        if let idx = queued.firstIndex(where: { $0.id == report.id }) {
            queued[idx] = report
        } else {
            queued.append(report)
        }
        if queued.count > Self.pendingInboundLogsCap {
            queued = Array(queued.suffix(Self.pendingInboundLogsCap))
        }
        if let encoded = try? JSONEncoder().encode(queued) {
            UserDefaults.standard.set(encoded, forKey: Self.pendingInboundReportsKey)
        }
    }

    private func drainPendingInboundReports() {
        guard captureDataWorkContext() != nil else { return }
        guard let data = UserDefaults.standard.data(forKey: Self.pendingInboundReportsKey),
              let queued = try? JSONDecoder().decode([DiveReport].self, from: data),
              !queued.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: Self.pendingInboundReportsKey)
        dlog("📥 Draining \(queued.count) queued dive report(s) received before data access was ready")
        for report in queued { handleNewReport(report) }
    }

    /// 보관된 수신 로그 재투입 — 소유자 인증 완료 직후 1회. 비우고 나서 넣는다(재큐 루프 방지).
    private func drainPendingInboundLogs() {
        // 준비 상태를 '삭제 전에' 확인 — 반대 순서면 아직 준비 안 된 사이클에서 큐를 비워 유실된다.
        guard captureDataWorkContext() != nil else { return }
        guard let data = UserDefaults.standard.data(forKey: Self.pendingInboundLogsKey),
              let queued = try? JSONDecoder().decode([DiveLog].self, from: data),
              !queued.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: Self.pendingInboundLogsKey)
        dlog("📥 Draining \(queued.count) queued dive log(s) received before data access was ready")
        for log in queued {
            addDiveLog(log)
        }
    }

    private func clearUserDataFromMemory() {
        settings = AppSettings()
        tankConfig = TankConfig()
        logs = []
        importedLogs = []   // v2.2 (lane A)
        importedLogsLoadState = .idle
        logDeletionMarkers = []
        reportDeletionMarkers = []
        diveReports = []
        latestReport = nil
        personalBaseline = PersonalBaseline()
        photoProjects = []
        videoProjects = []
        studioPrunedProjectCount = 0
        cloudSyncStatus = .idle
        lastCloudSyncAt = nil
    }

    private func scheduleAuthorizedStartupWork() {
        guard let context = captureDataWorkContext() else { return }
        let locations = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.isCurrentDataWork(context) else { return }
            self.resolveAllMissingLocations()
            self.relocalizeLocationsIfLanguageChanged()
        }
        let reports = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self, self.isCurrentDataWork(context) else { return }
            if self.logsNeedingReportCount > 0 { self.generateMissingReports() }
        }
        startupTasks = [locations, reports]
    }
    
    // MARK: - Watch Connectivity
    
    private func setupWatchConnectivity() {
        // Watch로부터 다이빙 로그 받기 (NotificationCenter 단일 경로)
        // NOTE: Combine($receivedDiveLog) 경로 제거 — 중복 addDiveLog 호출 방지
        // v3.3: @MainActor class이므로 NotificationCenter 콜백에서 MainActor 메서드 호출하려면 Task 필요
        NotificationCenter.default.addObserver(
            forName: .DiveLogReceived,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let log = notification.object as? DiveLog {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // v1.1.7 (2차 감사 P0): 데이터 접근 준비 판정을 여기서 하지 않는다 — 여기서 막으면
                    //   addDiveLog의 보관 큐(pendingInboundDiveLogs)가 워치 로그를 영영 받지 못해,
                    //   워치가 'WCSession 전달 성공 = 동기화 완료'로 영구 마킹한 로그가 유실된다
                    //   (워치는 재전송하지 않고, 워치→CloudKit 직접 업로드 경로도 없음).
                    //   준비 전이면 addDiveLog가 큐에 보관하고 activateDataAccess 직후 자동 재투입한다.
                    let wasReady = self.captureDataWorkContext() != nil
                    self.addDiveLog(log)
                    if wasReady {
                        self.showLogReceivedNotification(log)
                        dlog("✅ Dive log received and saved: \(log.date)")
                    } else {
                        dlog("📥 Dive log received before data access — queued for replay: \(log.date)")
                    }
                }
            }
        }
        
        // Watch로부터 설정 받기 (Combine only — no duplicate NotificationCenter observer)
        connectivity.$receivedSettings
            .compactMap { $0 }
            .sink { [weak self] settings in
                guard let self = self else { return }
                // v2.0 (2026-09, 전체 감사): 게이트가 닫혀 있으면 **버리지 않고 보관**한다.
                //   WCM은 payload를 넘긴 직후 markPeerPayloadApplied로 신선도 기준선을 무조건 전진시키고,
                //   같은 내용이 재배달돼도 sentAt이 같아 shouldApplyPeerPayload가 스킵한다 — 복구 경로가 없다.
                //   콜드 스타트에서 큐된 applicationContext가 인증(getCredentialState 비동기 콜백)보다
                //   먼저 도착하는 것이 실제 흐름이라, 워치에서 바꾼 나이트록스 O₂%·보수도·상승률 경보가
                //   영영 아이폰에 도달하지 못했다. 다이브 로그는 pendingInboundDiveLogs.v1로 이미 막았는데
                //   설정·탱크에는 같은 보호가 없었다.
                guard self.captureDataWorkContext() != nil else {
                    self.persistPendingInbound(settings, forKey: Self.pendingInboundSettingsKey)
                    dlog("📥 Settings queued — data access not ready yet")
                    return
                }
                self.isReceivingFromPeer = true
                self.settings = settings
                self.saveSettings()
                // debounce(500ms)보다 길게 유지하여 피드백 루프 방지
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.isReceivingFromPeer = false
                }
                dlog("✅ Settings received from Watch")
            }
            .store(in: &cancellables)

        // Watch로부터 탱크 설정 받기 (Combine only — no duplicate NotificationCenter observer)
        connectivity.$receivedTankConfig
            .compactMap { $0 }
            .sink { [weak self] tankConfig in
                guard let self = self else { return }
                // v2.0 (감사): 설정과 같은 이유 — 게이트가 닫혀 있으면 보관한다(위 주석 참조).
                guard self.captureDataWorkContext() != nil else {
                    self.persistPendingInbound(tankConfig, forKey: Self.pendingInboundTankKey)
                    dlog("📥 Tank config queued — data access not ready yet")
                    return
                }
                self.isReceivingFromPeer = true
                self.tankConfig = tankConfig
                self.saveTankConfig()
                // debounce(500ms)보다 길게 유지하여 피드백 루프 방지
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.isReceivingFromPeer = false
                }
                dlog("✅ Tank config received from Watch")
            }
            .store(in: &cancellables)
        
        // NotificationCenter를 통한 로그 동기화 요청 처리
        NotificationCenter.default.addObserver(
            forName: .SyncLogsRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            dlog("📥 Watch requested log sync - sending settings and tank config")
            Task { @MainActor [weak self] in
                guard let self, self.captureDataWorkContext() != nil else { return }
                self.syncWithWatch()
            }
        }

        // v1.1.2 (2026-06): 워치에서 단건 삭제한 다이브 처리 — 기존 단건 삭제 경로(deleteDiveLogs)를 재사용.
        //   recordDeletionTombstones로 툼스톤 기록 + 로컬/CloudKit 삭제 + 매칭 리포트 삭제까지 한 번에 수행되며,
        //   addDiveLog의 툼스톤 게이트 덕분에 이후 워치 재전송으로 부활하지 않는다.
        NotificationCenter.default.addObserver(
            forName: .DiveLogDeletionReceived,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let id = notification.object as? UUID else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // v1.1.7 (2026-09, 감사): 게이트가 아직 안 열렸으면 **버리지 않고 보관**한다.
                //   워치는 삭제를 한 번만 보내고 재전송 레지스트리가 없다.
                guard self.captureDataWorkContext() != nil else {
                    self.enqueuePendingInboundDeletion(id)
                    dlog("🗑 Dive log deletion queued — data access not ready yet (id=\(id))")
                    return
                }
                self.deleteDiveLogs(ids: [id])
                dlog("🗑 Dive log deleted on iPhone from Watch deletion: \(id)")
            }
        }
        
        // 설정이 변경되면 Watch에 전송 (피어로부터 수신 중이면 무시하여 피드백 루프 방지)
        $settings
            .dropFirst() // 초기값 무시
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main) // 연속 변경 방지
            .sink { [weak self] settings in
                guard let self = self, !self.isReceivingFromPeer,
                      self.captureDataWorkContext() != nil else { return }
                self.connectivity.sendSettings(settings)
                self.saveSettings()
            }
            .store(in: &cancellables)

        // 탱크 설정이 변경되면 Watch에 전송 (피어로부터 수신 중이면 무시하여 피드백 루프 방지)
        $tankConfig
            .dropFirst()
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] config in
                guard let self = self, !self.isReceivingFromPeer,
                      self.captureDataWorkContext() != nil else { return }
                self.connectivity.sendTankConfig(config)
                self.saveTankConfig()
            }
            .store(in: &cancellables)
        
        // Watch 연결 복원 시 자동 동기화
        connectivity.$isReachable
            .filter { $0 } // Watch가 연결되었을 때만
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.captureDataWorkContext() != nil else { return }
                self.syncWithWatch()
            }
            .store(in: &cancellables)

        // v1.1.4 (2026-07 실기기): 연결 상태 라벨 = 페어링 + 워치앱 설치(순간 도달성 아님).
        // v2.1 (리뉴얼 캡처): `-promoWatchConnected`(DEBUG 전용)면 연결된 것으로 본다 — 아래 promoWatchConnectedOverride.
        Publishers.CombineLatest(connectivity.$isPaired, connectivity.$isWatchAppInstalled)
            .map { ($0 && $1) || Self.promoWatchConnectedOverride }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$isWatchConnected)
    }
    
    /// 📸 캡처 전용(DEBUG): `-promoWatchConnected`.
    /// 시뮬레이터는 워치와 페어링되지 않는다. 리뉴얼 Today는 그 상태를 히어로 1순위 이슈로 올리므로
    /// (`TodayView.watchIssue`), 훅 없이는 검토·스토어 캡처가 전부 'Apple Watch 준비 필요' 경고 카드로 찍힌다 —
    /// 실사용자 대부분이 보는 기본 상태(최근 다이빙 히어로)가 아니다. 레거시 홈은 이 값을 히어로에 쓰지 않아
    /// 같은 조건에서도 멀쩡해 보였고, 그래서 두 화면의 비교가 공정하지 않았다.
    /// Release에서는 항상 false다(인자 검사 자체가 컴파일되지 않는다).
    private static let promoWatchConnectedOverride: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-promoWatchConnected")
        #else
        return false
        #endif
    }()

    // MARK: - AI Analytics Observers

    private func setupAnalyticsObservers() {
        // Watch에서 전송된 1Hz 데이터 분석 완료 시 리포트 수신
        NotificationCenter.default.addObserver(
            forName: .DiveReportGenerated,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let report = notification.object as? DiveReport {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // v1.1.7 (2026-09, 감사): 게이트 전 도착분을 보관한다. 워치가 샘플 원본을 이미
                    //   지웠으므로 여기서 버리면 실측 리포트를 다시 만들 수 없다.
                    guard self.captureDataWorkContext() != nil else {
                        self.enqueuePendingInboundReport(report)
                        dlog("📥 Dive report queued — data access not ready yet (id=\(report.id))")
                        return
                    }
                    self.handleNewReport(report)
                }
            }
        }
    }

    /// 새 리포트 처리 (저장 + 베이스라인 업데이트)
    private func handleNewReport(_ report: DiveReport) {
        guard let context = captureDataWorkContext() else { return }
        // Watch 실측 분석 완료는 owner token을 payload에 실을 수 없다. 현재 소유자의
        // 로그와 정밀 매칭되는 경우에만 저장한다(로그보다 먼저 도착하면 owner-bound 보류 큐).
        guard reportMatchesCurrentLog(report) else {
            // WCSession 파일 도착 순서는 보장되지 않아 실측 samples가 로그보다 먼저 올 수 있다.
            // 현재 owner context와 함께 잠시 보류하고 addDiveLog에서 다시 매칭한다. 계정 전환/삭제 시
            // invalidateAllDataWork가 큐를 비우므로 이전 계정 완료가 새 계정으로 넘어가지 않는다.
            if !pendingOwnedReports.contains(where: { $0.report.id == report.id }) {
                pendingOwnedReports.append(PendingOwnedReport(
                    report: report, context: context, expiresAt: Date().addingTimeInterval(300)
                ))
            }
            dlog("⏳ AI report held until its owned dive log arrives")
            return
        }
        // 중복 리포트 체크: 같은 다이빙(시간+수심+시간길이)에 대한 리포트가 이미 있으면
        // 새로운 것으로 교체 (재생성 시 누적 방지)
        let isDuplicate: (DiveReport) -> Bool = { existing in
            let timeDiff = abs(existing.diveDate.timeIntervalSince(report.diveDate))
            let depthDiff = abs(existing.maxDepth - report.maxDepth)
            let durationDiff = abs(existing.duration - report.duration)
            return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30
        }
        // v1.2 (2026-06 실사용 점검): 실측(depthProfile != nil) 리포트가 이미 있으면
        //   합성(예시 프로필, depthProfile == nil) 리포트가 그것을 대체하지 못하게 차단.
        //   로그 수신(generateMissingReports)과 샘플 파일 수신(실측 분석)이 동시에 도착하는
        //   race에서 늦게 끝난 합성이 실데이터를 덮어쓰는 것 방지 — 실데이터 우선.
        if report.depthProfile == nil,
           diveReports.contains(where: { isDuplicate($0) && $0.depthProfile != nil }) {
            dlog("ℹ️ Synthetic report skipped — real-sample report already exists for this dive")
            return
        }
        // v1.2 (2026-06 점검9): dedup 교체(합성→실측 포함)로 폐기되는 구 리포트 UUID에 툼스톤 기록 —
        //   로컬에서만 제거하면 클라우드의 구본 레코드가 다음 mergeReports(ID 합집합)에서 부활해
        //   같은 다이브의 리포트가 클라우드에 증식한다(deleteReport와 동일 패턴).
        //   클라우드 측 레코드 삭제는 기존 마커 sync(saveLogs 디바운스/prepareCloudSync)가 수행.
        //   가드(replaced.id != report.id): 같은 리포트가 재전달되면 자기 자신을 툼스톤해
        //   다음 applyReportDeletionMarkers에서 소실되는 것을 방지.
        for replaced in diveReports.filter(isDuplicate) where replaced.id != report.id {
            recordReportDeletionTombstone(for: replaced.id)
        }
        diveReports.removeAll(where: isDuplicate)

        // 실제 저장된 로그에 매칭되지 않는 고아 리포트 정리
        diveReports.removeAll { rep in
            !logs.contains(where: { log in
                let timeDiff = abs(log.date.timeIntervalSince(rep.diveDate))
                let depthDiff = abs(log.maxDepth - rep.maxDepth)
                let durationDiff = abs(log.duration - rep.duration)
                return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30
            })
        }

        latestReport = report
        // 최대 50개 리포트만 보관
        // v1.2 (2026-06 점검9): 캡 축출 ID에 툼스톤 기록 — 클라우드 레코드를 안 지우면 축출분이
        //   다음 mergeReports(ID 합집합)에서 부활해 캡이 무력화되고 리포트가 클라우드에 무한 증식한다.
        //   클라우드 측 레코드 삭제는 기존 마커 sync(saveLogs 디바운스/prepareCloudSync)가 수행.
        // v2.1 (2026-09-22, 전체 점검 — 데이터 손실): 전에는 `insert(at: 0)` 뒤 **배열 끝**을 잘랐다. 배열은 동기화
        //   머지(다이브 날짜순 정렬)와 이 삽입(날짜 무관 맨 앞)이 섞여 순서가 보장되지 않으므로, 끝은 '가장 오래된 다이브'가
        //   아니었다. 리포트가 50개인 사용자가 51번째 이전 다이브의 상세에서 'AI 분석 생성'을 누르면 그 새 리포트는 맨 앞에
        //   들어가고, 다른 다이브의 리포트(워치 샘플로 만든 실측이어도)가 로컬과 iCloud에서 지워졌다. 이제 삽입·축출 모두
        //   다이브 날짜 기준(`Self.cappedReports`) — 축출되는 것은 언제나 가장 오래된 다이브의 리포트다.
        let capped = Self.cappedReports(diveReports + [report], cap: Self.reportCap)
        for evicted in capped.evicted {
            recordReportDeletionTombstone(for: evicted.id)
        }
        diveReports = capped.kept

        saveReports()

        // Personal Baseline 업데이트
        // v2.0.1 (감사 3라운드, 오너 결정 #4): 종전에는 여기서 리포트 SAC 프로파일의 **추정치 평균**을
        //   요약에 넣었다 — 그 추정은 baseline.avgSAC × 심박 비율이므로(computeSACProfiles) 학습하면
        //   baseline이 자기 출력으로 표류하는 순환의 입구였다. 이제 SAC 입력은 사용자가 SPG 압력을 입력한
        //   로그에서 다시 계산한 **실측**뿐이고, 요약은 아래 순수 함수 두 개가 만든다 —
        //   DiveAnalyticsTests 14a/14b가 실제 엔진과 함께 이 경로를 그대로 50회 돌린다.
        let session = Self.baselineSessionSummary(
            for: report,
            measuredSAC: Self.measuredSACForBaseline(matching: report, logs: logs),
            fallbackRestingHR: personalBaseline.restingHR)

        // P1 재검증: 합성 리포트는 개인 기저(PersonalBaseline) 학습에서 제외 —
        //   합성 HR/SAC/risk가 기저를 오염시키면 이후 실측 분석의 비교 기준이 왜곡된다.
        if !DiveReportPolicy.isSynthetic(report) {
            personalBaseline.update(with: session)
            personalBaseline.save()
        }

        dlog("📊 AI Report saved: score=\(report.diveScore), baseline updated (diveCount=\(personalBaseline.diveCount))")
    }

    /// 리포트 → PersonalBaseline 학습 요약. 순수 함수 — handleNewReport와 테스트가 같은 코드를 탄다.
    /// v2.0.1 (감사 3라운드, 오너 결정 #4): SAC 칸은 호출자가 넘긴 실측값(없으면 nil) 그대로다.
    ///   리포트 안의 추정 SAC는 여기서 읽지 않는다.
    nonisolated static func baselineSessionSummary(for report: DiveReport, measuredSAC: Double?,
                                                   fallbackRestingHR: Double) -> DiveSessionSummary {
        let avgRisk = report.riskTimeline.isEmpty ? 25.0 :
            Double(report.riskTimeline.reduce(0, +)) / Double(report.riskTimeline.count)
        // baselineHR: 유효한 HR이 있으면 사용
        let baselineHR = report.avgHR > 40 ? report.avgHR : fallbackRestingHR
        return DiveSessionSummary(maxDepth: report.maxDepth, duration: report.duration,
                                  baselineHR: baselineHR, avgRiskIndex: avgRisk,
                                  measuredSAC: measuredSAC)
    }

    /// 실측 SAC 표본의 최소 다이브 시간 — 15분.
    ///   SPG 판독 오차는 판독당 ±5 bar 안팎(시작·종료 합 10 bar)이다. 12 L 실린더·평균 2 ata에서
    ///   10 bar = 120 L이 15분이면 약 4 L/min(평소 SAC 20의 20 %)이고, 그보다 짧으면 판독 오차가 신호를 넘는다.
    nonisolated static let measuredSACMinimumDuration: TimeInterval = 15 * 60
    /// 실측 SAC 표본의 최소 최대수심 — 5 m. 그보다 얕으면 수영장·제한수역 스킬 세션이라
    ///   호흡이 평소 다이빙을 대표하지 않고(수면 대기·스킬 반복), 평균 수심 환산도 거의 1 ata라 구분력이 없다.
    nonisolated static let measuredSACMinimumMaxDepth: Double = 5.0

    /// PersonalBaseline이 학습할 **실측** SAC — 조건을 모두 만족할 때만 값, 아니면 nil(표본 아님).
    ///
    /// v2.0.1 (감사 3라운드, 오너 결정 #4) 표본 제외 기준:
    ///   1. 리포트와 매칭되는 로그가 **정확히 하나** — 모호하면 어느 다이브의 압력인지 모른다.
    ///      매칭 자체가 시간 ±300 s · 최대수심 ±1.5 m · **다이브 시간 ±30 s**를 요구하므로, 샘플 흐름이
    ///      로그보다 일찍 끊긴 업로드(크래시·복구로 잘린 다이브)는 여기서 빠진다. 합성 리포트는 호출부가 뺀다.
    ///   2. `pressureUserEntered == true` — 앱의 추정 압력(워치 GasEstimator·30 bar 클램프)이 아닌 SPG 판독.
    ///   3. 스쿠버 — 프리다이브에는 실린더가 없다.
    ///   4. 압력이 SPGPressureInput 판정을 통과 — 이 판정 이전에 저장된 psi 입력도 여기서 다시 거른다.
    ///   5. 다이브 시간 ≥ 15분, 최대수심 ≥ 5 m, 평균수심 > 0(표면 환산에 필요 — 0은 수심 결손).
    ///   6. SAC는 로그에 저장된 avgSAC가 아니라 **압력에서 다시 계산**한다(surfaceAirConsumption).
    ///   유효 범위(5~40 L/min) 판정은 PersonalBaseline.update 한 곳에서 한다(워치 사본과 같은 규칙).
    nonisolated static func measuredSACForBaseline(matching report: DiveReport, logs: [DiveLog]) -> Double? {
        let matches = logs.filter { log in
            abs(log.date.timeIntervalSince(report.diveDate)) < 300
                && abs(log.maxDepth - report.maxDepth) < 1.5
                && abs(log.duration - report.duration) < 30
        }
        guard matches.count == 1, let log = matches.first else { return nil }
        guard log.pressureUserEntered == true else { return nil }
        guard (log.diveMode ?? .scuba) != .freedive else { return nil }
        guard SPGPressureInput.validate(startBar: log.startBar, endBar: log.endBar) == .valid else { return nil }
        guard log.duration >= measuredSACMinimumDuration,
              log.maxDepth >= measuredSACMinimumMaxDepth,
              log.avgDepth > 0 else { return nil }
        return surfaceAirConsumption(startBar: log.startBar, endBar: log.endBar, tank: log.tankConfig,
                                     duration: log.duration, avgDepth: log.avgDepth)
    }

    private func reportMatchesCurrentLog(_ report: DiveReport) -> Bool {
        logs.contains { log in
            abs(log.date.timeIntervalSince(report.diveDate)) < 300
                && abs(log.maxDepth - report.maxDepth) < 1.5
                && abs(log.duration - report.duration) < 30
        }
    }

    private func consumePendingReportsMatchingCurrentLogs() {
        guard let context = captureDataWorkContext() else { return }
        let now = Date()
        let ready = pendingOwnedReports.filter {
            $0.context == context && $0.expiresAt > now && reportMatchesCurrentLog($0.report)
        }
        let readyIDs = Set(ready.map { $0.report.id })
        pendingOwnedReports.removeAll {
            $0.expiresAt <= now || $0.context != context || readyIDs.contains($0.report.id)
        }
        for item in ready { handleNewReport(item.report) }
    }

    /// 특정 리포트 삭제
    func deleteReport(_ report: DiveReport) {
        guard let context = captureDataWorkContext() else { return }
        // 툼스톤 먼저 기록 — 클라우드 삭제 실패/지연 시 다음 sync 머지에서의 부활 차단(로그와 동일 패턴).
        recordReportDeletionTombstone(for: report.id)
        diveReports.removeAll { $0.id == report.id }
        if latestReport?.id == report.id {
            latestReport = diveReports.first
        }
        saveReports()
        #if os(iOS)
        Task { [weak self] in
            guard let self, self.isCurrentDataWork(context), self.cloudOwnerGateAllowsSync() else { return }
            await CloudKitManager.shared.deleteDiveReport(id: report.id)
        }
        #endif
    }

    private func recordReportDeletionTombstone(for id: UUID) {
        var markerMap = Dictionary(uniqueKeysWithValues: reportDeletionMarkers.map { ($0.id, $0) })
        markerMap[id] = DiveLogDeletionMarker(id: id, deletedAt: Date())
        reportDeletionMarkers = Array(markerMap.values).sorted { $0.deletedAt > $1.deletedAt }
        saveReportDeletionMarkers()
    }

    /// 머지 결과에서 삭제된 리포트(부활분) 제거 — applyDeletionMarkersToLogs 의 리포트판.
    private func applyReportDeletionMarkers() {
        let deletedIDs = Set(reportDeletionMarkers.map(\.id))
        guard !deletedIDs.isEmpty else { return }
        diveReports.removeAll { deletedIDs.contains($0.id) }
        if let latest = latestReport, deletedIDs.contains(latest.id) {
            latestReport = diveReports.first
        }
    }

    func saveReportDeletionMarkers() {
        guard captureDataWorkContext() != nil else { return }
        if let encoded = try? JSONEncoder().encode(reportDeletionMarkers) {
            UserDefaults.standard.set(encoded, forKey: "diveReportDeletionMarkers")
        }
    }

    func loadReportDeletionMarkers() {
        guard captureDataWorkContext() != nil else { return }
        if let data = UserDefaults.standard.data(forKey: "diveReportDeletionMarkers"),
           let decoded = try? JSONDecoder().decode([DiveLogDeletionMarker].self, from: data) {
            reportDeletionMarkers = decoded
        }
    }

    // MARK: - Report Persistence

    func saveReports() {
        guard let context = captureDataWorkContext() else { return }
        if let encoded = try? JSONEncoder().encode(diveReports) {
            UserDefaults.standard.set(encoded, forKey: "diveReports")
        }
        #if os(iOS)
        // 첫 fullSync 성공 전에는 오래된 기기 복사본을 먼저 올리지 않는다(saveLogs와 동일 선병합 계약).
        guard hasPreparedCloudSync else { return }
        let snapshot = diveReports
        reportCloudSyncTask?.cancel()
        reportCloudSyncTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.isCurrentDataWork(context),
                  self.cloudOwnerGateAllowsSync() else { return }
            await CloudKitManager.shared.syncDiveReports(snapshot)
        }
        #endif
    }

    func loadReports() {
        guard captureDataWorkContext() != nil else { return }
        if let data = UserDefaults.standard.data(forKey: "diveReports") {
            do {
                let decoded = try JSONDecoder().decode([DiveReport].self, from: data)
                // v2.1 (2026-09-22, 전체 점검): 다이브 날짜 내림차순으로 정규화한다. 옛 저장본은 도착순(맨 앞 삽입)과
                //   동기화 머지(날짜순)가 섞여 있어, 목록·'최근 리포트'가 다이브 순서와 달랐다. 정렬 규칙은 캡과 같은
                //   단일 규칙(cappedReports, 같은 날짜는 기존 순서 유지)이고 여기서는 축출하지 않는다.
                let ordered = Self.dateOrderedReports(decoded)
                diveReports = ordered
                latestReport = ordered.first
                dlog("📊 loadReports: \(ordered.count) report(s) loaded")
            } catch {
                // v1.1.7: 디코드 실패를 조용히 삼키지 않는다(DEBUG 로그) — 리포트가 '없는 것처럼' 보이는 원인 추적용.
                dlog("⚠️ loadReports: decode failed — \(error)")
            }
        }
        // 로드 직후 고아/중복 리포트 정리
        cleanOrphanAndDuplicateReports()
    }

    /// 실제 로그에 매칭되지 않는 고아 리포트 + 중복 리포트 정리
    /// 로그가 삭제되었거나 재생성으로 누적된 리포트를 제거
    func cleanOrphanAndDuplicateReports() {
        let initialCount = diveReports.count
        guard initialCount > 0 else { return }

        // v1.1.4 (2026-06 정밀): logs가 비어 있으면 정리하지 않는다.
        //   diveLogs.json 로드가 일시적으로 실패하면 logs==[]가 되는데(리포트는 별도 'diveReports'
        //   스토어), 그 상태로 진행하면 아래 고아 필터가 '매칭 로그 없음'으로 모든 리포트를 삭제 대상으로
        //   분류→tombstone 기록→다음 sync에서 CloudKit의 리포트를 전 기기 영구 삭제한다(파일 글리치 한 번에
        //   크로스기기 데이터 소실). 비어 있을 땐 이번 사이클을 건너뛰면 다음 정상 로드 때 안전하게 정리된다.
        //   (진짜로 로그가 0개인 계정은 정리할 리포트도 없으므로 손해 없음.)
        guard !logs.isEmpty else { return }

        // 1. 중복 제거: 같은 다이빙을 가리키는 리포트가 여러 개면 하나만 유지.
        // v1.1.7 (감사 P1): '먼저 온 것 유지'는 합성(summary 기반, depthProfile 없음) 리포트가 실측 리포트를
        //   밀어내고, 밀린 실측 리포트는 tombstone까지 찍혀 클라우드에서도 영구 삭제되는 유실 경로였다
        //   (요약 선도착 → 합성 리포트 생성 → 샘플 늦게 도착 → 실측 리포트가 '중복'으로 삭제).
        //   → 실측(비합성, DiveReportPolicy.isSynthetic == false)을 항상 우선하고, 동급이면 기존 순서 유지.
        var deduplicated: [DiveReport] = []
        for report in diveReports {
            let dupIndex = deduplicated.firstIndex { existing in
                let timeDiff = abs(existing.diveDate.timeIntervalSince(report.diveDate))
                let depthDiff = abs(existing.maxDepth - report.maxDepth)
                let durationDiff = abs(existing.duration - report.duration)
                return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30
            }
            if let idx = dupIndex {
                // 실측이 합성을 대체 (반대 방향으로는 교체하지 않음)
                if DiveReportPolicy.isSynthetic(deduplicated[idx]) && !DiveReportPolicy.isSynthetic(report) {
                    deduplicated[idx] = report
                }
            } else {
                deduplicated.append(report)
            }
        }

        // 2. 고아 제거: 매칭되는 로그가 없는 리포트
        let cleaned = deduplicated.filter { rep in
            logs.contains { log in
                let timeDiff = abs(log.date.timeIntervalSince(rep.diveDate))
                let depthDiff = abs(log.maxDepth - rep.maxDepth)
                let durationDiff = abs(log.duration - rep.duration)
                return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30
            }
        }

        if cleaned.count != initialCount {
            // v1.2 (2026-06): record deletion tombstones for dropped dup/orphan reports so cloud copies do not resurrect via mergeReports id-union (Korean comment in file)
            let keptIDs = Set(cleaned.map { $0.id })
            for dropped in diveReports where !keptIDs.contains(dropped.id) {
                recordReportDeletionTombstone(for: dropped.id)
            }
            diveReports = cleaned
            latestReport = cleaned.first
            saveReports()
            dlog("🧹 Cleaned \(initialCount - cleaned.count) orphan/duplicate AI report(s) — \(cleaned.count) valid remain for \(logs.count) log(s)")
        }
    }

    // MARK: - Trend Analytics (개인 트렌드 계산)

    /// 최근 N회 다이빙 평균 점수
    func averageScore(last n: Int = 10) -> Double {
        // v1.1.7 (2차 감사): 합성(요약 기반, 실측 프로파일 없음) 리포트 제외 — DiveReportPolicy가
        //   "합성은 점수·트렌드·위험 집계 입력에서 완전히 제외"로 정의하는데 이 세 집계만 빠져 있었다.
        let recent = Array(DiveReportPolicy.scoringReports(diveReports).prefix(n))
        guard !recent.isEmpty else { return 0 }
        return Double(recent.map(\.diveScore).reduce(0, +)) / Double(recent.count)
    }

    /// 최근 N회 다이빙 점수 트렌드 (양수 = 향상)
    func scoreTrend(last n: Int = 10) -> Double {
        let recent = Array(DiveReportPolicy.scoringReports(diveReports).prefix(n))   // v1.1.7: 합성 제외
        guard recent.count >= 4 else { return 0 }
        let half = recent.count / 2
        let recentHalf = recent.prefix(half).map { Double($0.diveScore) }
        let olderHalf = recent.suffix(half).map { Double($0.diveScore) }
        let recentAvg = recentHalf.reduce(0, +) / Double(recentHalf.count)
        let olderAvg = olderHalf.reduce(0, +) / Double(olderHalf.count)
        return recentAvg - olderAvg
    }

    /// 최근 N회 평균 Risk Index
    func averageRiskIndex(last n: Int = 10) -> Double {
        let recent = Array(DiveReportPolicy.scoringReports(diveReports).prefix(n))   // v1.1.7: 합성 제외
        guard !recent.isEmpty else { return 0 }
        let avgRisks = recent.map { report -> Double in
            guard !report.riskTimeline.isEmpty else { return 0 }
            return Double(report.riskTimeline.reduce(0, +)) / Double(report.riskTimeline.count)
        }
        return avgRisks.reduce(0, +) / Double(avgRisks.count)
    }

    /// 가장 빈번한 스트레스 트리거
    func topStressTrigger() -> StressTrigger? {
        let allZones = diveReports.flatMap(\.stressZones)
        guard !allZones.isEmpty else { return nil }
        let counts = Dictionary(grouping: allZones, by: \.trigger).mapValues(\.count)
        return counts.max(by: { $0.value < $1.value })?.key
    }

    /// 리포트-로그 매칭 (날짜 + 수심 + 시간 복합 기준)
    /// 같은 날 여러 다이빙 시 잘못된 매칭 방지: 날짜(5분 이내) + maxDepth(±1.5m) + duration(±30초)
    /// v5 r (2026-05-29): 윈도우를 만족하는 후보 중 '가장 가까운' 1건 선택 (.first → 최근접).
    ///   리브어보드/연속 보트다이브에서 인접 다이브로 오매칭되는 것을 줄임.
    func report(for log: DiveLog) -> DiveReport? {
        diveReports
            .filter { report in
                let timeDiff = abs(report.diveDate.timeIntervalSince(log.date))
                let depthDiff = abs(report.maxDepth - log.maxDepth)
                let durationDiff = abs(report.duration - log.duration)
                return timeDiff < 300 && depthDiff < 1.5 && durationDiff < 30
            }
            .min { a, b in
                abs(a.diveDate.timeIntervalSince(log.date)) < abs(b.diveDate.timeIntervalSince(log.date))
            }
    }

    /// AI 분석 대상 로그 — 스쿠버만(프리다이브는 스쿠버 전용 엔진 대상 아님).
    var analyzableLogs: [DiveLog] { logs.filter { ($0.diveMode ?? .scuba) != .freedive } }

    /// v1.2 (2026-06 실사용 점검): 리포트 보관 캡(50 — handleNewReport)과 정합하는 생성 대상 윈도우.
    ///   기존엔 전체 로그가 대상이라, 로그가 50개를 넘는 사용자는 캡 밖 로그가 영원히 '리포트 없음'
    ///   상태 → 매 실행마다 재생성→캡 축출→재생성 churn(수백 건 AI 분석 + 새 UUID 리포트가
    ///   CloudKit에 실행마다 누적)이 발생했다. 최신 50개(분석 대상)만 생성/카운트해 모순 제거.
    var reportEligibleLogs: [DiveLog] {
        Array(analyzableLogs.sorted { $0.date > $1.date }.prefix(Self.reportCap))
    }

    /// 날짜 내림차순 배열에서 `date`가 들어갈 자리 — 같은 날짜는 기존 것 앞(최근 도착이 위). 순수 함수(LogInsertionOrderTests).
    nonisolated static func insertionIndex(for date: Date, in datesDescending: [Date]) -> Int {
        datesDescending.firstIndex { $0 <= date } ?? datesDescending.endIndex
    }

    /// 리포트 보관 캡 — 생성 윈도우(reportEligibleLogs)와 같은 수.
    nonisolated static let reportCap = 50

    /// 리포트 캡 적용 — **다이브 날짜 내림차순**으로 정렬하고, 넘치면 가장 오래된 다이브의 리포트부터 축출한다.
    /// 순수 함수: handleNewReport와 세 동기화 경로가 같은 규칙을 쓴다(ReportCapOrderTests).
    /// v2.1 (2026-09-22): 전에는 배열 끝을 잘랐고, 배열 순서가 날짜순이 아니어서 최근 다이브의 실측 리포트가 축출될 수 있었다.
    nonisolated static func cappedReports(_ reports: [DiveReport], cap: Int) -> (kept: [DiveReport], evicted: [DiveReport]) {
        // 같은 날짜는 원래 순서를 유지(안정 정렬) — 정렬만으로 기존 표시 순서가 흔들리지 않게.
        let sorted = reports.enumerated()
            .sorted { a, b in a.element.diveDate != b.element.diveDate ? a.element.diveDate > b.element.diveDate : a.offset < b.offset }
            .map(\.element)
        guard sorted.count > cap else { return (sorted, []) }
        return (Array(sorted.prefix(cap)), Array(sorted.dropFirst(cap)))
    }

    /// 저장소에서 읽은 리포트를 다이브 날짜 내림차순으로 — 캡과 같은 정렬 규칙(`cappedReports`)을 축출 없이 쓴다.
    /// v2.1 (2026-09-22, 전체 점검): 옛 저장본(도착순 맨 앞 삽입)을 로드할 때 정규화한다(loadReports).
    nonisolated static func dateOrderedReports(_ reports: [DiveReport]) -> [DiveReport] {
        cappedReports(reports, cap: .max).kept
    }

    /// 이 로그가 리포트 보관 윈도우(최신 50개 스쿠버 로그) 안에 있는가. 밖이면 생성해도 캡이 곧바로 축출한다.
    func isReportEligible(_ log: DiveLog) -> Bool {
        reportEligibleLogs.contains { $0.id == log.id }
    }

    /// 리포트가 아직 없는 분석 대상(스쿠버) 로그 수 — 빈상태 버튼/개수 표시용(캡 윈도우 내로 한정).
    var logsNeedingReportCount: Int { reportEligibleLogs.filter { report(for: $0) == nil }.count }

    // MARK: - Report Generation from DiveLog (시뮬레이션)

    /// DiveLog 메타데이터로부터 가상 1Hz 샘플을 생성하여 AI 리포트를 만듦
    /// Watch 1Hz 데이터가 없을 때 로그만으로 리포트를 생성할 수 있게 함
    @Published var isGeneratingReport: Bool = false

    /// v1.1.2 (2026-06): 로그별 생성 중 상태 — 단건 '새 AI 생성' 버튼이 자신의 로그 생성에만 스피너/비활성으로 반응하도록.
    ///   기존엔 단일 전역 isGeneratingReport를 읽어 배치/자동 생성 등 '아무 생성'에나 버튼이 돌던 문제를 해소.
    @Published var generatingReportLogIDs: Set<UUID> = []

    /// P2(audit): 리포트 생성 중 들어온 추가 트리거 표시 — 동기화로 로그가 길게 유입되는 동안
    /// 추가된 로그가 스냅샷에 빠져 리포트 없이 남던 문제 방지. 완료 후 한 번 더 generateMissingReports 실행.
    private var reportGenNeedsRerun = false

    func generateReport(from log: DiveLog) {
        guard let context = captureDataWorkContext() else { return }
        // v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 새 AI 리포트 '생성'은 Pro 전용(기존 리포트 열람은 자유).
        //   .expired만 차단 — .loading에서 막으면 앱 시작 직후 유료 사용자의 자동 생성이 막히는 회귀가 생긴다.
        //   (SubscriptionManager는 iOS 전용(#if os(iOS)) — 이 파일은 watchOS에도 컴파일되므로 가드 필요)
        // v2.2 (2026-09-27, §13): 권한 게이트 — `.expired`만 보던 비교는 구매 이력 없는 기본 보관함 사용자(.notSubscribed)를
        //   빠뜨렸다(루트 페이월이 가려 주던 동안엔 드러나지 않았다). 확인 중(.unresolved)은 종전처럼 막지 않는다(EntitlementGate).
        #if !os(watchOS)
        guard SubscriptionManager.shared.allows(.aiReportGeneration) else {
            dlog("ℹ️ 기본 보관함 — AI 리포트 생성은 Pro 필요")
            return
        }
        #endif
        // v1.2: AI 리포트 엔진은 스쿠버 전용 — 프리다이브 로그는 분석 대상 아님(수동 재생성 경로도 차단).
        guard log.diveMode != .freedive else {
            dlog("ℹ️ Freedive log — AI report skipped (scuba-only engine)")
            return
        }
        // 이미 매칭 리포트가 있으면 건너뛰기
        if report(for: log) != nil {
            dlog("⚠️ Report already exists for this log: \(log.date)")
            return
        }
        // v2.1 (2026-09-22): 보관 윈도우 밖 로그 — 만들어도 날짜순 캡이 바로 축출한다(상세 화면은 버튼 대신 안내를 보인다).
        guard isReportEligible(log) else {
            dlog("ℹ️ AI report skipped — log is older than the \(Self.reportCap) most recent scuba dives")
            return
        }

        // 중복 호출 가드 — 동시 트리거 race 방지. 실행 중 들어오면 재실행 예약(P2).
        guard !isGeneratingReport else { reportGenNeedsRerun = true; return }
        isGeneratingReport = true
        // v1.1.2 (2026-06): 이 로그를 in-flight로 표시 — 단건 버튼은 자신의 log.id만 보고 스피너/비활성 결정.
        generatingReportLogIDs.insert(log.id)

        // Capture main-thread-only state before dispatching to background
        let baseline = self.personalBaseline
        let logID = log.id
        let logDate = log.date
        let logMode = log.diveMode?.rawValue ?? "scuba"
        // v2.0.1 (감사 3라운드): 실제 표층 휴식을 함께 캡처한다 — 생략하면 기본값 24가 들어가 R(t)가 0이 된다.
        let surfaceIntervalHours = DiveAnalysisEngine.surfaceIntervalHours(before: log.date, logs: self.logs)

        // v3.3 컨벤션: 무거운 작업은 Task.detached로 분리, @Published 변경은 MainActor.run
        singleReportGenerationTask?.cancel()
        singleReportGenerationTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let samples = self.synthesizeSamples(from: log, baseline: baseline)
            // v1.1.2 (2026-06): 너무 짧거나 얕은 다이브는 synthesizeSamples == [] → analyze()가
            //   emptyReport(score 0 / maxDepth 0 / duration 0)를 반환한다. 이 빈 리포트를 저장하면
            //   목록에 점수 0 리포트가 남고 personalBaseline.update에 0-수심/0-시간 세션이 섞여
            //   baseline(avgMaxDepth/avgDuration)을 잘못 끌어내린다 → 생성·저장·baseline 반영 모두 스킵.
            guard !samples.isEmpty else {
                await MainActor.run { [weak self] in
                    guard let self, self.isCurrentDataWork(context) else { return }
                    self.isGeneratingReport = false
                    // v1.1.2 (2026-06 audit P1): 빈 샘플 스킵 경로에서도 in-flight 해제 필수 —
                    //   누락 시 짧은/얕은 다이브의 단건 'Generate' 버튼 스피너가 영구 회전.
                    self.generatingReportLogIDs.remove(logID)
                    dlog("ℹ️ AI report skipped — dive too short/shallow (no synthesizable samples)")
                    // P2: 스킵해도 대기 중 재실행 트리거는 유지.
                    if self.reportGenNeedsRerun { self.reportGenNeedsRerun = false; self.generateMissingReports() }
                }
                return
            }
            guard !Task.isCancelled else { return }
            let engine = DiveAnalysisEngine(baseline: baseline)
            let rawReport = engine.analyze(samples: samples, diveDate: logDate,
                                           surfaceIntervalHours: surfaceIntervalHours)
            // v3.4: 합성된 샘플 기반 리포트는 depthProfile을 nil로 → UI가 "예시 프로필" 경고 표시
            let report = DiveReport(
                diveDate: rawReport.diveDate,
                diveScore: rawReport.diveScore,
                summary: rawReport.summary,
                stressZones: rawReport.stressZones,
                sacProfiles: rawReport.sacProfiles,
                riskTimeline: rawReport.riskTimeline,
                recommendations: rawReport.recommendations,
                comparison: rawReport.comparison,
                maxDepth: rawReport.maxDepth,
                duration: rawReport.duration,
                avgHR: rawReport.avgHR,
                maxHR: rawReport.maxHR,
                scoreBreakdown: rawReport.scoreBreakdown,
                depthProfile: nil
            )
            await MainActor.run { [weak self] in
                guard let self, self.isCurrentDataWork(context) else { return }
                self.handleNewReport(report)
                self.isGeneratingReport = false
                // v1.1.2 (2026-06): 이 로그 생성 완료 — in-flight 해제(버튼 스피너 종료).
                self.generatingReportLogIDs.remove(logID)
                dlog("🤖 AI Report generated from dive log: score=\(report.diveScore), mode=\(logMode)")
                // P2: 생성 중 들어온 추가 트리거가 있으면 누락 로그를 한 번 더 처리.
                if self.reportGenNeedsRerun { self.reportGenNeedsRerun = false; self.generateMissingReports() }
            }
        }
    }

    /// 모든 로그에 대해 리포트가 없으면 자동 생성
    func generateMissingReports() {
        guard let context = captureDataWorkContext() else { return }
        // v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 일괄 생성도 동일 가드 (generateReport 주석 참조).
        // v2.2 (§13): 권한 게이트 — generateReport와 같은 판정(단일 소스).
        #if !os(watchOS)
        guard SubscriptionManager.shared.allows(.aiReportGeneration) else {
            dlog("ℹ️ 기본 보관함 — AI 리포트 일괄 생성 스킵")
            return
        }
        #endif
        // 중복 호출 가드 — init 자동 트리거 + 사용자 버튼 동시 호출 race 방지. 실행 중 들어오면 재실행 예약(P2).
        guard !isGeneratingReport else { reportGenNeedsRerun = true; return }
        isGeneratingReport = true

        // Capture main-thread-only state before dispatching to background
        // v1.2 (2026-06 실사용 점검): 전체 로그 → 캡 윈도우(reportEligibleLogs, 최신 50)로 한정 —
        //   캡(50) 밖 로그까지 순회하면 매 실행 재생성 churn + CloudKit 리포트 무한 증식(정의부 주석 참조).
        //   또한 오래된 것부터 처리(reversed)해 batch 종료 시 최신 다이브 리포트가 index 0에 남도록 —
        //   기존엔 최신부터 처리해 insert(at: 0) 누적으로 latestReport가 가장 오래된 다이브를 가리키고
        //   prefix(50) 캡이 최신 다이브 리포트를 축출했다.
        let logs = Array(self.reportEligibleLogs.reversed())
        let existingReports = self.diveReports
        let baseline = self.personalBaseline

        // v3.3 컨벤션: 무거운 작업은 Task.detached로 분리, @Published 변경은 MainActor.run
        batchReportGenerationTask?.cancel()
        batchReportGenerationTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self, !Task.isCancelled else { return }
            var newReports: [DiveReport] = []
            for log in logs {
                guard !Task.isCancelled else { return }
                // v1.2: 프리다이브는 스쿠버 전용 AI 엔진 대상 아님 — 자동/일괄 생성에서도 제외(가짜 점수 방지).
                if (log.diveMode ?? .scuba) == .freedive { continue }
                // report(for:)와 동일 기준(시간 300s + 수심 1.5m + 지속 30s) — 1시간 윈도우는 같은 날
                // 다중 다이브에서 리포트 없는 로그를 건너뛰는 오판 → 정밀 매칭으로 일치.
                let hasReport = existingReports.contains { r in
                    abs(r.diveDate.timeIntervalSince(log.date)) < 300
                    && abs(r.maxDepth - log.maxDepth) < 1.5
                    && abs(r.duration - log.duration) < 30
                }
                if !hasReport {
                    let samples = self.synthesizeSamples(from: log, baseline: baseline)
                    // v1.1.2 (2026-06): 합성 샘플이 없으면(너무 짧거나 얕은 다이브) analyze()가
                    //   빈 리포트(score 0 / maxDepth 0)를 반환 — 저장·baseline 반영을 막기 위해 생성 스킵.
                    //   newReports에 넣지 않으면 handleNewReport·saveReports·personalBaseline.update 모두 건너뜀.
                    guard !samples.isEmpty else {
                        dlog("ℹ️ AI report skipped (batch) — dive too short/shallow: \(log.date)")
                        continue
                    }
                    let engine = DiveAnalysisEngine(baseline: baseline)
                    let rawReport = engine.analyze(
                        samples: samples, diveDate: log.date,
                        surfaceIntervalHours: DiveAnalysisEngine.surfaceIntervalHours(before: log.date, logs: logs))
                    // v3.4: 합성된 샘플 기반 리포트는 depthProfile을 nil로 → UI가 "예시 프로필" 경고 표시
                    let report = DiveReport(
                        diveDate: rawReport.diveDate,
                        diveScore: rawReport.diveScore,
                        summary: rawReport.summary,
                        stressZones: rawReport.stressZones,
                        sacProfiles: rawReport.sacProfiles,
                        riskTimeline: rawReport.riskTimeline,
                        recommendations: rawReport.recommendations,
                        comparison: rawReport.comparison,
                        maxDepth: rawReport.maxDepth,
                        duration: rawReport.duration,
                        avgHR: rawReport.avgHR,
                        maxHR: rawReport.maxHR,
                        scoreBreakdown: rawReport.scoreBreakdown,
                        depthProfile: nil
                    )
                    newReports.append(report)
                }
            }
            // immutable로 캡쳐 — Swift 6 strict-concurrency 호환
            let finalReports = newReports
            await MainActor.run { [weak self] in
                guard let self, self.isCurrentDataWork(context) else { return }
                for report in finalReports {
                    self.handleNewReport(report)
                }
                self.isGeneratingReport = false
                if !finalReports.isEmpty {
                    dlog("🤖 Auto-generated \(finalReports.count) AI report(s) from existing logs")
                }
                // P2: 처리 중 동기화로 새 로그가 들어왔으면(스냅샷 이후) 한 번 더 실행해 누락 방지.
                if self.reportGenNeedsRerun { self.reportGenNeedsRerun = false; self.generateMissingReports() }
            }
        }
    }


    /// DiveLog → 가상 1Hz 샘플 생성 (수심 프로파일 시뮬레이션)
    /// v3.3: nonisolated + baseline 매개변수로 변경 → 백그라운드에서 호출 가능
    /// 이전: @MainActor 상태에서 self.personalBaseline을 직접 참조 → nonisolated context에서 호출 불가
    nonisolated private func synthesizeSamples(from log: DiveLog, baseline: PersonalBaseline) -> [DiveSample] {
        let totalSeconds = Int(log.duration)
        guard totalSeconds > 10 else { return [] }
        // 유효한 수심 데이터가 없으면 합성 불가
        guard log.maxDepth > 0.5 else { return [] }

        var samples: [DiveSample] = []
        let maxD = log.maxDepth
        let avgD = log.avgDepth

        // 수온
        let avgTemp = log.waterTempAvg ?? 22.0
        let minTemp = log.waterTempMin ?? (avgTemp - 2.0)
        let maxTemp = log.waterTempMax ?? (avgTemp + 2.0)

        // 기저 심박수 (랜덤 변동 추가) — v3.3: self.personalBaseline → baseline 매개변수
        let baseHR = Int(baseline.restingHR)

        // 시뮬레이션된 NDL (스쿠버용)
        let startNDL = maxD < 20 ? 60 : maxD < 30 ? 30 : 15

        for t in 0..<totalSeconds {
            let progress = Double(t) / Double(totalSeconds)

            // ── 수심 프로파일 시뮬레이션 ──
            let depth: Double
            // 스쿠버: 하강(15%) → 바텀(60%) → 상승(25%)
            if progress < 0.15 {
                depth = maxD * (progress / 0.15)
            } else if progress < 0.75 {
                let phase = (progress - 0.15) / 0.6
                // 바텀에서 avgDepth ~ maxDepth 사이 변동
                let bottomRange = maxD - avgD
                depth = avgD + bottomRange * (0.5 + sin(phase * .pi * 6) * 0.4)
            } else {
                // 상승 (안전정지 포함)
                let ascentProgress = (progress - 0.75) / 0.25
                if ascentProgress < 0.6 {
                    depth = maxD * (1.0 - ascentProgress / 0.6) * 0.9
                } else if ascentProgress < 0.85 {
                    // 5m 안전정지
                    depth = 5.0 + sin(ascentProgress * .pi) * 0.5
                } else {
                    depth = 5.0 * (1.0 - (ascentProgress - 0.85) / 0.15)
                }
            }

            let clampedDepth = max(0, min(maxD * 1.05, depth))

            // ── 상승/하강 속도 ──
            var ascentRate = 0.0
            if t > 0, let prevSample = samples.last {
                ascentRate = clampedDepth - prevSample.depth  // m/s (양수=하강, 음수=상승)
            }

            // ── 심박수 시뮬레이션 ──
            let depthFactor = clampedDepth / max(maxD, 1)
            let hrVariation = Int(depthFactor * 15)  // 깊을수록 HR 상승
            let randomJitter = Int.random(in: -3...3)
            let hr = max(55, min(160, baseHR + hrVariation + randomJitter + (progress > 0.7 ? 8 : 0)))

            // ── 수온 (수심 비례) ──
            let depthRatio = clampedDepth / max(maxD, 1)
            let temp = maxTemp - (maxTemp - minTemp) * depthRatio + Double.random(in: -0.3...0.3)

            // ── NDL 시뮬레이션 ──
            let ndlDecay = Double(startNDL) * (1.0 - depthFactor * 0.6)
            let ndl = max(0, Int(ndlDecay) - Int(progress * Double(startNDL) * 0.3))

            // ── 조직 부하 ──
            let tissueLoad = min(1.0, depthFactor * 0.4 + progress * 0.3)

            let sample = DiveSample(
                timestamp: Double(t),
                depth: clampedDepth,
                heartRate: hr,
                temperature: max(minTemp - 1, min(maxTemp + 1, temp)),
                heading: Double(Int.random(in: 0...359)),
                ascentRate: ascentRate,
                ndl: max(0, ndl),
                ceiling: clampedDepth > 20 && progress > 0.5 ? 3.0 : 0,
                tissueLoad: tissueLoad
            )
            samples.append(sample)
        }

        return samples
    }

    // MARK: - Synchronization
    
    /// Watch와 전체 동기화
    /// v1.2 (2026-06 실사용 점검): fullLogResend=true(설정의 "모든 데이터 동기화" 버튼)면
    /// Watch에 synced 마킹을 무시한 전체 재전송(syncRequest=allLogs)을 요청한다.
    /// iPhone 교체/앱 재설치 시 클라우드에 없던 Watch 로그의 유일한 복구 경로.
    /// 자동 호출(연결 복원 등)은 기존대로 fullLogResend=false — 매번 전체 재전송 방지.
    /// Watch 측 수신 시 마킹 초기화 후 재전송하며, iPhone addDiveLog는 id 멱등 머지라 안전.
    func syncWithWatch(fullLogResend: Bool = false) {
        guard captureDataWorkContext() != nil else { return }
        dlog("🔄 Starting sync with Watch...")

        // v1.1.2 (2026-06 audit P2): 재연결 자동 동기화에서 설정 푸시 제거.
        //   기존엔 매 재연결마다 iPhone 설정(단위 등)을 밀어, Watch에서 단독으로 바꾼 설정을 조용히
        //   되돌렸다(타임스탬프 없는 일방 덮어쓰기). iPhone 설정 변경은 $settings 옵저버(상단)가
        //   applicationContext로 전송하고 이는 재연결 시 최신값을 자동 전달하므로 여기 중복 푸시는 불필요.
        //   tankConfig를 재연결 동기화에서 제외한 것과 동일한 이유.

        // Watch → iPhone: 로그 동기화 요청
        let session = WCSession.default
        let message = ["syncRequest": fullLogResend ? "allLogs" : "logs"]
        if session.isReachable {
            session.sendMessage(message, replyHandler: { reply in
                dlog("✅ Sync request acknowledged")
            }, errorHandler: { error in
                dlog("❌ Sync request failed: \(error.localizedDescription)")
            })
        } else if fullLogResend {
            // 전체 재전송 요청은 보장 전달 — Watch 앱이 다음에 실행될 때 수신
            // (watch didReceiveUserInfo → handleReceivedMessage 경유)
            session.transferUserInfo(message)
            dlog("📤 Full resync request queued via transferUserInfo")
        }
    }
    
    /// Watch로 설정 전송
    // v1.1.4 (2026-07, 델타 감사 MED): 설정만 전송 — 예전엔 tankConfig까지 같이 밀어, 워치 디스플레이
    //   레이아웃 탭(WatchDisplayConfigView) 같은 '설정 편집'이 편집한 적 없는 탱크를 새 스탬프로 재푸시해
    //   그 사이 워치에서 바꾼 가스(O₂%)를 되돌릴 수 있었다(신선도 게이트는 새 스탬프라 통과). 탱크는
    //   실제 탱크 편집 경로와 아래 syncAllToWatch(명시적 수동 동기화)만 민다.
    func syncSettingsToWatch() {
        guard captureDataWorkContext() != nil else { return }
        connectivity.sendSettings(settings)
        dlog("📤 Settings sent to Watch")
    }

    /// 설정 화면의 수동 '워치와 동기화' 버튼 전용 — 사용자의 명시적 전체 재푸시 의도이므로
    /// 설정+탱크를 모두 새 스탬프로 전송(의도된 last-writer-wins).
    func syncAllToWatch() {
        guard captureDataWorkContext() != nil else { return }
        connectivity.sendSettings(settings)
        connectivity.sendTankConfig(tankConfig)
        dlog("📤 Settings + tank config sent to Watch (manual full sync)")
    }
    
    /// 로그 수신 알림 표시
    private func showLogReceivedNotification(_ log: DiveLog) {
        #if os(iOS)
        // UserNotifications 프레임워크 사용 가능
        dlog("📨 New dive log received: \(log.date)")
        // 실제 구현 시 UNUserNotificationCenter 사용
        #endif
    }
    
    // MARK: - Tank Config Persistence
    
    func saveTankConfig() {
        guard captureDataWorkContext() != nil else { return }
        if let encoded = try? JSONEncoder().encode(tankConfig) {
            UserDefaults.standard.set(encoded, forKey: "tankConfig")
        }
    }
    
    func loadTankConfig() {
        guard captureDataWorkContext() != nil else { return }
        if let data = UserDefaults.standard.data(forKey: "tankConfig"),
           let decoded = try? JSONDecoder().decode(TankConfig.self, from: data) {
            tankConfig = decoded
        }
    }
    
    // MARK: - Dive Log Management
    
    /// v1.1.2 (2026-06): 다이브 후 로그 편집 저장 — 사용자가 EditDiveLogView에서 수정한 위치명/메모/버디를
    ///   기존 로그에 반영하고 modifiedDate를 bump해 로컬 영속화 + 클라우드 증분 업로드(saveLogs)를 태운다.
    ///   (지오코딩 위치명 갱신 경로 L1026~ 및 photoIDs 갱신 경로와 동일 컨벤션: 값 변경 → modifiedDate bump → saveLogs.)
    func updateDiveLog(id: UUID, location: String?, note: String, buddy: String,
                       startBar: Double? = nil, endBar: Double? = nil) {
        guard captureDataWorkContext() != nil else { return }
        guard let index = logs.firstIndex(where: { $0.id == id }) else { return }
        // v2.1 (2026-09-22, 전체 점검): 이번 편집 '이전'의 실측 여부 — 개인 SAC 학습은 처음 입력될 때 한 번만(아래).
        let pressureWasUserEntered = logs[index].pressureUserEntered == true
        let trimmedLoc = location?.trimmingCharacters(in: .whitespacesAndNewlines)
        logs[index].location = (trimmedLoc?.isEmpty ?? true) ? nil : trimmedLoc
        logs[index].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        logs[index].buddy = buddy.trimmingCharacters(in: .whitespacesAndNewlines)

        // v2.0 (오너 결정): 다이버가 SPG에서 읽은 실제 압력. 트랜스미터가 없어 종전에는 종료압·
        //   소모량·SAC가 전부 추정치였고, 실제로 읽은 숫자를 적을 곳이 메모 칸밖에 없었다.
        //   값이 들어오면 SAC를 그 값으로 다시 계산하고 '추정' 태그를 뗀다.
        //   둘 다 유효할 때만 반영한다 — 한쪽만으로는 소모량을 알 수 없다.
        // v2.0.1 (감사 3라운드, F085): 종전 조건(`s > 1, e >= 0, s > e`)은 psi로 적은 3000/700도 통과시켜
        //   bar로 저장하고 '사용자 입력(실측)' 표시를 붙였다 — 그 SAC가 플래너 평균에 들어간다.
        //   편집 시트와 **같은 판정 함수**를 쓴다(SPGPressureInput). 거부된 입력은 표시·SAC 모두 건드리지 않는다.
        if let s = startBar, let e = endBar, SPGPressureInput.validate(startBar: s, endBar: e) == .valid {
            logs[index].startBar = s
            logs[index].endBar = e
            logs[index].pressureUserEntered = true
            if let sac = Self.surfaceAirConsumption(startBar: s, endBar: e,
                                                    tank: logs[index].tankConfig,
                                                    duration: logs[index].duration,
                                                    avgDepth: logs[index].avgDepth) {
                logs[index].avgSAC = sac
            }
        } else if let s = startBar, endBar == nil, !pressureWasUserEntered,
                  SPGPressureInput.validate(startBar: s, endBar: logs[index].endBar) == .valid {
            // v2.1.1 (2026-09-25): 시작압만 정정(SPGPressureInput.savePayload 규칙 3). 종료압은 여전히 워치 추정이므로
            //   실측 표시·SAC 재계산·개인 SAC 학습 어느 것도 하지 않는다 — 아래 학습 게이트는 pressureUserEntered를 본다.
            //   이미 실측인 로그에는 이 분기가 오지 않는다(시트가 한 쌍을 보낸다).
            // v2.1.1 (리뷰 반영): 추정 종료압을 같은 폭만큼 옮긴다(shiftedEstimatedEnd) — 그대로 두면 '사용량(추정)'이
            //   정정 폭만큼 부풀고 SAC와 어긋난다. 워치 재전송 병합은 시작·종료압을 **비어 있을 때만** 채우므로
            //   (addDiveLog) 이 정정을 되돌리지 않는다 — 새 영속 필드는 필요 없다.
            logs[index].endBar = SPGPressureInput.shiftedEstimatedEnd(oldStart: logs[index].startBar,
                                                                      newStart: s,
                                                                      oldEnd: logs[index].endBar)
            logs[index].startBar = s
        }
        logs[index].modifiedDate = Date()  // 증분 sync/merge가 편집을 누락하지 않도록 bump(위치/사진 갱신과 동일)
        saveLogs()

        // v2.1 (2026-09-22, 전체 점검): SPG 입력을 개인 SAC 기준(PersonalBaseline)에 학습시킨다.
        //   종전에는 학습 경로가 handleNewReport 하나뿐이었고, 그 시점에 `pressureUserEntered == true`여야 했다.
        //   그런데 실측 리포트는 워치 샘플 파일이 도착하는 순간 만들어진다 — 다이버가 로그를 열어 압력을 적기 전이다.
        //   그래서 정상 흐름(다이브 → 동기화 → 편집에서 SPG 입력)에서는 표본이 한 번도 들어가지 않아 sacSampleCount가 0에
        //   머물렀고, 리포트의 공기 소모 추정은 언제나 모집단 기본값(15 L/min)이었다(오너 결정 #4가 사실상 죽은 경로).
        //   학습은 SAC 칸만 — 심박·수심·시간·다이브 수는 handleNewReport가 이미 셌다(measuredSACToLearnOnSPGEntry 참조).
        if let sac = Self.measuredSACToLearnOnSPGEntry(logID: id,
                                                       pressureWasUserEntered: pressureWasUserEntered,
                                                       reports: diveReports, logs: logs) {
            personalBaseline = Self.baselineLearningMeasuredSACOnly(personalBaseline, measuredSAC: sac,
                                                                    maxDepth: logs[index].maxDepth,
                                                                    duration: logs[index].duration)
            personalBaseline.save()
            dlog("📊 SPG 실측 SAC 학습: \(sac) L/min (표본 \(personalBaseline.sacSampleCount)개)")
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 편집에서 SPG 압력이 **처음** 입력됐을 때 PersonalBaseline이 학습할 실측 SAC — 없으면 nil.
    ///
    /// 한 다이브의 SAC는 정확히 한 번만 학습된다. 두 경로가 순서에 따라 나눠 맡는다:
    ///   · 리포트가 먼저(보통): handleNewReport는 압력이 아직 추정이라 SAC 없이 세션을 셌다 → 여기서 SAC만 더한다.
    ///     그 리포트가 이미 있어야 하고(합성 리포트는 학습에서 제외되므로 비합성), 표본 기준은 handleNewReport와
    ///     같은 `measuredSACForBaseline`이다(15분·5 m·평균수심·SPG 판정·스쿠버·매칭 유일성).
    ///   · 압력이 먼저(샘플 전송 지연): 여기서는 학습하지 않는다 — 리포트가 도착하면 handleNewReport가
    ///     `pressureUserEntered == true`를 보고 SAC까지 학습한다. 여기서도 배우면 같은 다이브가 두 번 들어간다.
    ///   · 이미 실측이던 로그를 다시 편집(위치만 고친 저장도 압력을 다시 보낸다): 학습하지 않는다 — 재학습 금지.
    /// v2.1.1 (2026-09-25): 이 함수가 믿는 `pressureUserEntered == true`는 이제 **종료압을 다이버가 적었을 때만** 붙는다
    ///   (SPGPressureInput.savePayload). 2.1에서는 시작압만 고친 저장도 표시가 붙어, 워치의 추정 종료압으로 만든 SAC를
    ///   여기서 배웠다. 2.1 기간에 이미 들어간 표본은 구별할 방법이 없다(로그에 '어느 칸을 고쳤는가'가 남지 않는다).
    nonisolated static func measuredSACToLearnOnSPGEntry(logID: UUID, pressureWasUserEntered: Bool,
                                                         reports: [DiveReport], logs: [DiveLog]) -> Double? {
        guard !pressureWasUserEntered else { return nil }
        guard let log = logs.first(where: { $0.id == logID }), log.pressureUserEntered == true else { return nil }
        let learnedReport = reports.first { report in
            !DiveReportPolicy.isSynthetic(report)
                && abs(log.date.timeIntervalSince(report.diveDate)) < 300
                && abs(log.maxDepth - report.maxDepth) < 1.5
                && abs(log.duration - report.duration) < 30
        }
        guard let report = learnedReport else { return nil }
        return measuredSACForBaseline(matching: report, logs: logs)
    }

    /// v2.1 (2026-09-22, 전체 점검): PersonalBaseline에 **SAC 표본 하나만** 학습시킨 결과.
    ///   `update(with:)`는 세션 전체(심박·수심·시간·위험도·다이브 수)를 세므로 그대로 부르면 handleNewReport가 이미 센
    ///   다이브를 한 번 더 센다. SAC 규칙(유효 범위 5~40, 첫 표본 시드 → 누적 평균 → α 0.2)을 여기에 다시 적으면 두 사본이
    ///   갈라지므로, 사본에 `update`를 돌려 그 규칙을 그대로 쓰고 SAC 두 칸만 옮긴다. 나머지 칸은 입력 그대로다.
    ///   (update의 세션 가드 — 수심 0.5~200 m, 시간 30 s~4 h — 도 그대로 적용된다: handleNewReport와 같은 표본 자격.)
    nonisolated static func baselineLearningMeasuredSACOnly(_ baseline: PersonalBaseline, measuredSAC: Double,
                                                            maxDepth: Double, duration: TimeInterval) -> PersonalBaseline {
        var probe = baseline
        probe.update(with: DiveSessionSummary(maxDepth: maxDepth, duration: duration, baselineHR: 0,
                                              avgRiskIndex: -1, measuredSAC: measuredSAC))
        var learned = baseline
        learned.avgSAC = probe.avgSAC
        learned.sacSampleCount = probe.sacSampleCount
        return learned
    }

    /// 표면 환산 공기 소모율(L/min). 사용자가 입력한 실제 압력에서만 계산한다.
    ///   소모 기체량 = (시작압 − 종료압) × 탱크 용적. 그걸 평균 절대압으로 나눠 표면 기준으로 환산하고
    ///   다이브 시간으로 나눈다. 평균 수심이 0이거나 시간이 0이면 계산하지 않는다(나눗셈 정의 안 됨).
    /// v2.0.1 (감사 3라운드): nonisolated — 순수 계산이고, nonisolated인 measuredSACForBaseline이 동기 호출한다.
    nonisolated static func surfaceAirConsumption(startBar: Double, endBar: Double, tank: TankConfig,
                                      duration: TimeInterval, avgDepth: Double) -> Double? {
        guard duration > 0, tank.volumeLiters > 0, startBar > endBar else { return nil }
        let usedLiters = (startBar - endBar) * tank.volumeLiters
        let ata = 1.0 + max(0, avgDepth) / 10.0
        guard ata > 0 else { return nil }
        let minutes = duration / 60.0
        guard minutes > 0 else { return nil }
        return usedLiters / ata / minutes
    }

    /// v1.1.7 (2차 감사 P0): 데이터 접근 준비 전 도착한 워치 로그 보관 큐.
    ///   워치는 WCSession '전달 성공'만으로 해당 로그를 영구 synced 처리하고 재전송하지 않으므로,
    ///   여기서 버리면 다이브 로그가 영구 유실된다(앱 콜드 스타트에 큐된 전송이 먼저 도착하는 실제 흐름).
    private static let pendingInboundLogsKey = "pendingInboundDiveLogs.v1"
    private static let pendingInboundLogsCap = 100
    /// v1.1.7 (2026-09, 감사): 삭제 요청과 실측 리포트도 같은 이유로 보관해야 한다.
    ///   워치는 둘 다 '전달 성공'만으로 완료 처리하고 재전송 경로가 없다(삭제는 재시도 레지스트리 자체가
    ///   없고, 샘플 파일은 didFinish에서 원본을 지운다). 접근 게이트가 열리기 전에 도착하면 영구 유실된다.
    private static let pendingInboundDeletionsKey = "pendingInboundDiveLogDeletions.v1"
    private static let pendingInboundReportsKey = "pendingInboundDiveReports.v1"
    /// v2.0 (2026-09, 전체 감사): 설정·탱크도 같은 이유로 보관해야 한다 — WCM이 전달 직후 신선도 스탬프를
    ///   전진시키므로, 게이트가 닫힌 채 버리면 재배달이 스킵돼 영구 유실된다(다이브 로그와 같은 부류).
    private static let pendingInboundSettingsKey = "pendingInboundSettings.v1"
    private static let pendingInboundTankKey = "pendingInboundTankConfig.v1"

    /// 계정 삭제·소유권 판정이 알아야 하는 수신 보류 큐 키 — 단일 소스(CLAUDE.md의 DiveSessionStore 선례).
    static let pendingInboundQueueKeys = [
        "pendingInboundDiveLogs.v1",
        "pendingInboundDiveLogDeletions.v1",
        "pendingInboundDiveReports.v1",
        "pendingInboundSettings.v1",       // v2.0 (감사)
        "pendingInboundTankConfig.v1"      // v2.0 (감사)
    ]

    /// 게이트가 닫힌 동안 도착한 단일 payload를 영속 보관한다(마지막 값만 유지 — 설정·탱크는 누적이 아니라
    /// '최신 상태'라 큐가 아니라 슬롯이 맞다). 프로세스가 죽어도 다음 실행의 배수 경로가 재투입한다.
    private func persistPendingInbound<T: Encodable>(_ value: T, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else {
            dlog("❌ Failed to encode pending inbound payload for \(key)")
            return
        }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// v2.0 (감사): 보관된 설정·탱크 재투입. 로그 배수와 같은 시점(데이터 접근 활성 직후)에 돈다.
    ///   재투입은 워치 → 아이폰 방향이므로 isReceivingFromPeer로 되돌림 전송을 막는다.
    private func drainPendingInboundPeerConfig() {
        let defaults = UserDefaults.standard
        var applied = false
        if let data = defaults.data(forKey: Self.pendingInboundSettingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            defaults.removeObject(forKey: Self.pendingInboundSettingsKey)
            isReceivingFromPeer = true
            settings = decoded
            saveSettings()
            applied = true
            dlog("📤 Queued settings re-applied after data access opened")
        }
        if let data = defaults.data(forKey: Self.pendingInboundTankKey),
           let decoded = try? JSONDecoder().decode(TankConfig.self, from: data) {
            defaults.removeObject(forKey: Self.pendingInboundTankKey)
            isReceivingFromPeer = true
            tankConfig = decoded
            saveTankConfig()
            applied = true
            dlog("📤 Queued tank config re-applied after data access opened")
        }
        if applied {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.isReceivingFromPeer = false
            }
        }
    }

    func addDiveLog(_ log: DiveLog) {
        // 2.2 (lane timezone): 구 워치 빌드가 보낸 로그(시간대 없음)는 받는 순간 이 기기의 시간대로 한 번 고정한다 —
        //   받은 직후가 다이브 현지일 가능성이 가장 높은 순간이다(보류 큐에 넣기 전에 고정해, 나중에 꺼낼 때의 시간대가 아니다).
        //   병합에서는 기존의 더 믿을 만한 기록이 이긴다(DiveTimeZoneStamp.preferred).
        let log = DiveTimeZoneMigration.stampingLegacy(log)
        guard captureDataWorkContext() != nil else {
            // 소유자 인증 전이면 폐기하지 않고 보관 — activateDataAccess 직후 drainPendingInboundLogs가 재투입.
            enqueuePendingInboundLog(log)
            dlog("📥 Dive log queued — data access not ready yet (id=\(log.id))")
            return
        }
        // v1.1.5 (2026-07, 외부 리뷰): 계정 삭제 epoch 게이트 — 삭제 '이전'에 시작된 다이브가
        //   이미 배달 중이던 WCSession 전송(워치 wipe의 outstanding 취소가 못 막는 수 초급 레이스)으로
        //   삭제 후 도착하면 폐기한다(삭제 데이터 부활 + 다음 로그인 시 CloudKit 재업로드 차단).
        //   로그 고유 시각(log.date=시작 시각) 기준이라 배달 타이밍과 무관하고, 삭제 후 새 다이브(date > epoch)는
        //   정상 저장 — '워치 단독 다이빙 → 나중에 로그인' 정상 흐름을 깨지 않는다. 모든 수신 채널
        //   (sendMessage/transferFile/transferUserInfo/summary)이 이 단일 초크포인트를 지난다.
        //   삭제 시점에 진행 중이던 다이브(시작<epoch<종료)는 '삭제 우선'으로 폐기 — 사용자가 삭제를
        //   명령한 계정의 데이터이므로 프라이버시 방향(의도된 정책). CloudKit 복원/병합 경로는 logs 직접
        //   대입이라 이 게이트를 지나지 않음(재로그인 복원 데이터 오폐기 없음 — 리뷰 검증).
        // v1.1.5 후속: 사용자 범위 판정(deletionEpochApplies) — 다른 Apple 계정 로그인 시 게이트 비활성
        //   (기기 양도 후 새 사용자의 정상 과거 로그 보호). WCM 수신 진입점 게이트의 최종 방어선.
        if let epoch = AuthManager.deletionEpochApplies(),
           log.date.timeIntervalSince1970 < epoch {
            dlog("⚠️ Pre-deletion dive log dropped (deletion-epoch gate): \(log.id)")
            return
        }
        if logDeletionMarkers.contains(where: { $0.id == log.id }) {
            dlog("⚠️ Deleted dive log ignored by tombstone: \(log.id)")
            return
        }

        if let existingIndex = logs.firstIndex(where: { $0.id == log.id }) {
            // v1.1.2 (2026-06 audit P3): modifiedDate 게이트 제거. Watch 송신 로그엔 신뢰 가능한 updatedAt이
            //   없어 이 비교가 의도대로 동작 안 했고, route를 담은 2차 Watch 송신의 modifiedDate가 iPhone
            //   편집으로 bump된 기존 값보다 작으면 정당한 송신이 '무음 폐기'되는 함정이었다. 머지 본문이
            //   이미 필드별 보존(빈/기본일 때만 incoming 채택, iPhone 편집 우선)이라 항상 머지해도 안전·멱등.
            //   (CloudKit 동기 필드 추가는 프로덕션 스키마 재배포 필요라 회피 — 게이트 제거가 저위험.)
            do {
                // 필드별 머지 — Watch가 두 번 송신(1차 route 없음 → 2차 route 포함)할 때
                // 사용자가 iPhone에서 편집한 tankConfig/avgSAC/startBar/endBar/location을 보존
                var merged = logs[existingIndex]
                // modifiedDate는 뒤로 가지 않게 max (게이트 제거 후 stale 송신이 시각을 되돌리지 않도록)
                merged.modifiedDate = max(log.modifiedDate, logs[existingIndex].modifiedDate)
                // Route 데이터 — Watch가 채울 때만 (사용자 편집 불가)
                if let newSamples = log.routeSamples, !newSamples.isEmpty {
                    merged.routeSamples = newSamples
                    merged.routeMetrics = log.routeMetrics
                }
                // GPS — Watch가 새 값을 보낼 때만 갱신
                if let newExit = log.exitPoint { merged.exitPoint = newExit }
                if merged.entryPoint == nil, let newEntry = log.entryPoint {
                    merged.entryPoint = newEntry
                }
                // 위치명 — reverse geocoding이 늦게 도착 가능
                if (merged.location?.isEmpty ?? true),
                   let loc = log.location, !loc.isEmpty {
                    merged.location = loc
                }
                // v1.1.2 (2026-06): 메모/버디는 iPhone 수동 편집 전용 — 비어있을 때만 incoming 채택.
                //   사용자의 다이브 후 편집(modifiedDate bump됨)을 Watch 재송신/구사본이 덮어쓰지 않도록 보호.
                if merged.note.isEmpty, !log.note.isEmpty { merged.note = log.note }
                if merged.buddy.isEmpty, !log.buddy.isEmpty { merged.buddy = log.buddy }
                // 수온 — 새 값이 있고 기존이 없을 때만
                // v1.1.7 (2차 감사): nil일 때만 채우면, 먼저 도착한 요약 경로가 min/max/avg를 모두
                //   '평균값 하나'로 채워버린 뒤(워치 DiveLogStore.makeDiveLog) 나중에 오는 진짜 min/max를
                //   영원히 반영하지 못한다 → 더 낮은 min·더 높은 max는 채택(관측 범위 확장 방향).
                if let incomingMin = log.waterTempMin {
                    merged.waterTempMin = min(merged.waterTempMin ?? incomingMin, incomingMin)
                }
                if let incomingMax = log.waterTempMax {
                    merged.waterTempMax = max(merged.waterTempMax ?? incomingMax, incomingMax)
                }
                if merged.waterTempAvg == nil { merged.waterTempAvg = log.waterTempAvg }
                // v4.0.9: noFlyUntil은 timestamp 비교 — 더 미래(나중 계산) 값을 우선.
                // 이전: nil일 때만 갱신 → Watch가 새 다이빙으로 noFly를 재계산해도 stale 값 유지됨.
                // 수정: 새 값이 더 미래면 갱신 (NoFlyEngine은 누적 모델이라 값이 늘어나는 게 정상).
                if let newNoFly = log.noFlyUntil {
                    if merged.noFlyUntil == nil || newNoFly > (merged.noFlyUntil ?? .distantPast) {
                        merged.noFlyUntil = newNoFly
                    }
                }
                // v5 r (2026-05-29): 가스/소비 필드도 의미있는 값이 들어오면 채택.
                //   UUID 통일(Path A=실값 / Path B=0/기본값) 후 도착 순서에 따라 0값이 남는 회귀 방지.
                //   사용자가 iPhone에서 직접 편집한 값은 0보다 크므로 0/기본 incoming은 무시됨.
                // v2.0: 사용자가 직접 입력한 압력/SAC는 워치 재전송(추정치)이 덮지 않는다 —
                //   note·buddy에 이미 적용된 '아이폰 편집 우선' 규칙과 같다.
                // v2.1.1 (2026-09-25, 리뷰 반영): 시작·종료압은 **비어 있을 때만**(≤ 1 bar — 요약 스텁의 0) 채운다.
                //   워치의 한 기록의 압력은 다이브 뒤 바뀌지 않으므로, 폰 값이 이미 있으면 그것은 같은 값이거나 다이버가
                //   시작압만 정정한 값이다(그 저장은 실측 표시를 붙이지 않는다 — SPGPressureInput.savePayload 규칙 3).
                //   종전 '들어오면 덮기'는 설정의 '전체 다시 받기'·경로 2차 전송이 그 정정을 워치 값으로 되돌리고
                //   modifiedDate를 올려 iCloud까지 덮었다. note·buddy의 '아이폰 편집 우선' 규칙과 같은 모양이다.
                let userPressure = merged.pressureUserEntered == true
                if log.avgSAC > 0, !userPressure { merged.avgSAC = log.avgSAC }
                merged.startBar = SPGPressureInput.resendFill(current: merged.startBar, incoming: log.startBar, userEntered: userPressure)
                merged.endBar = SPGPressureInput.resendFill(current: merged.endBar, incoming: log.endBar, userEntered: userPressure)
                // v2.0 (2026-09, 전체 감사): 게이트가 기본 생성자 TankConfig()를 걸러내지 못했다.
                //   바깥 조건이 OR라 기본값(공기 21% · 12.0L · 200bar)이 `startBar 200 > 1`로 통과하고,
                //   안쪽 조건도 `merged.oxygenPercent == 21`만으로 통과해 **저장돼 있던 실제 에어 탱크
                //   설정이 기본값으로 교체**됐다(용량이 12L로 되돌아간다). 나이트록스만 안쪽 조건에
                //   막혀 보호되고, 가장 흔한 에어 다이브가 무방비였다.
                //   기본값을 실어 보내는 출처는 둘 다 실재한다 — 아이폰의 diveSummary 스텁 생성과
                //   워치의 폴백 재전송(v1.1.4 이전 레코드는 tankConfigData가 nil이라 TankConfig()).
                //   → '기본값과 완전히 같은 구성'은 정보가 없는 것으로 보고 채택하지 않는다.
                let incomingTankIsDefault = log.tankConfig == TankConfig()
                if !incomingTankIsDefault {
                    // 기존 값이 비어 있거나(압력 미설정) 그 자체가 기본값일 때만 교체
                    if merged.tankConfig.startBar <= 1 || merged.tankConfig == TankConfig() {
                        merged.tankConfig = log.tankConfig
                    }
                }
                // v1.2: 프리다이브 서브잠수 — Watch가 2회 송신(1차 서브잠수 없음 → 2차 포함)하므로,
                //   값이 들어온 쪽을 항상 채택해 도착 순서와 무관하게 서브잠수를 보존.
                if let subs = log.freediveSubDives, !subs.isEmpty {
                    merged.freediveSubDives = subs
                }
                // v2.0: 프리다이브 세션 메타(종목 태그/총 휴식) — 값이 들어온 쪽 보존(도착 순서 무관).
                // v2.0: 지점 표시 — 들어온 쪽에 있으면 채택(요약 stub이 full을 지우지 않게 비어 있으면 유지).
                if let marks = log.markers, !marks.isEmpty { merged.markers = marks }
                if let v = log.freediveDiscipline { merged.freediveDiscipline = v }
                if let v = log.freediveSurfaceRestTime { merged.freediveSurfaceRestTime = v }
                // v1.2: 다이브 시점 GF/감압 — 값이 들어온 쪽 보존(다중 송신 순서 무관).
                if let v = log.gfLow { merged.gfLow = v }
                if let v = log.gfHigh { merged.gfHigh = v }
                if let v = log.decoRequired { merged.decoRequired = v }
                // v2.2 (lane B): 워치 산소 노출 — 값이 들어온 쪽 보존(요약 스텁·구 빌드 전송은 nil이라 기존 값을 지우지 않는다).
                if let v = log.cnsPercent { merged.cnsPercent = v }
                if let v = log.otu { merged.otu = v }
                // 2.2 (lane timezone): 시간대는 더 믿을 만한 쪽(기록 > 가져옴 > 추정), 같은 순위면 기존 값 — 워치 재전송·
                //   요약 스텁의 도착 순서로 이미 찍힌 현지 시각이 바뀌지 않게. 모르는 incoming은 기존 값을 지우지 않는다.
                merged.timeZoneStamp = .preferred(existing: merged.timeZoneStamp, incoming: log.timeZoneStamp)
                if let v = log.o2ModelRangeExceeded { merged.o2ModelRangeExceeded = v }   // v2.2 (cns 레인)
                // v1.2: 요약 안전망(avgDepth=0)으로 먼저 생성된 뒤 full 로그가 오면 평균 수심 보정.
                if merged.avgDepth == 0, log.avgDepth > 0 { merged.avgDepth = log.avgDepth }
                // v1.2: 다이브 모드 — 값이 들어온 쪽 채택(summary가 모드 누락이어도 full로 보정, 프리다이브 유지).
                if let m = log.diveMode { merged.diveMode = m }
                // v2.0 (P1): 다이브 번호 — 요약 스텁(기본 1)으로 먼저 생성돼도 full 로그의 실제 번호로 보정.
                //   번호는 단조 증가하므로 더 큰 값 채택(스텁이 나중에 와도 실번호를 1로 되돌리지 않음).
                if log.totalDives > merged.totalDives { merged.totalDives = log.totalDives }
                // v2.0.1 (감사 P1): 머지가 **실제로 내용을 바꿨으면** modifiedDate를 지금으로 올린다.
                //   위의 `max(...)`만으로는 부족하다: 워치 2차 전송(1 Hz 경로 + 출수 GPS)의 modifiedDate는
                //   1차 전송 시각과 몇십 초밖에 차이가 없고, 그 사이 아이폰의 역지오코딩이 이미
                //   modifiedDate를 now로 올려놨을 수 있다. 그러면 머지 결과의 modifiedDate가 업로드
                //   워터마크보다 과거라, 디바운스 업로드의 `modifiedDate > lastUpload` 필터에서 빠진다 —
                //   경로·출수 GPS가 **자동 경로로는 CloudKit에 영영 올라가지 않는다**(화면은 SYNCED).
                //   DiveLog는 Equatable이 아니므로 modifiedDate를 맞춘 뒤 인코딩으로 비교한다.
                if Self.mergeChangedContent(before: logs[existingIndex], after: merged) {
                    merged.modifiedDate = max(merged.modifiedDate, Date())
                }
                logs[existingIndex] = merged
                saveLogs()
                consumePendingReportsMatchingCurrentLogs()
            }
            return
        }

        // 중복 방지: 같은 ID 또는 같은 시간(±30초)+같은 수심의 로그가 이미 있으면 무시
        // v1.2: 프리다이브(STA/DYN은 maxDepth=0)는 깊이 기반 휴리스틱이 서로 다른 세션을 오인하므로 제외.
        //   프리다이브 중복은 위의 ID 기반 머지에만 의존(짧은 세션 연속 저장 시 무음 폐기 방지).
        let isDuplicate = logs.contains { existing in
            if (existing.diveMode ?? .scuba) == .freedive || log.diveMode == .freedive { return false }
            let timeDiff = abs(existing.date.timeIntervalSince(log.date))
            let depthDiff = abs(existing.maxDepth - log.maxDepth)
            return timeDiff < 30 && depthDiff < 0.5
        }
        guard !isDuplicate else {
            dlog("⚠️ Duplicate dive log ignored: \(log.date)")
            return
        }
        // v2.1 (2026-09-22, 전체 점검): 날짜 순서를 지켜 넣는다. 전에는 무조건 맨 앞(`insert(at: 0)`)이라, 워치가
        //   밀린 다이브를 재전송하거나(오프라인 백로그·SyncLogsRequested) 오래된 로그가 늦게 도착하면 그 로그가
        //   맨 위에 섰다 — 투데이 '마지막 다이빙' 히어로가 옛 다이빙을 보이고, 로그북 순서가 어긋났다.
        //   정렬은 동기화 머지(reconcileSyncState)에서만 일어났다.
        logs.insert(log, at: Self.insertionIndex(for: log.date, in: logs.map(\.date)))
        saveLogs(showSyncOverlay: true)
        consumePendingReportsMatchingCurrentLogs()
        dlog("✅ Dive log added: \(log.date)")

        // GPS 좌표가 있고 위치 이름이 없으면 → reverse geocoding으로 도시 이름 해석
        if log.location == nil, let coord = log.entryPoint {
            resolveLocationName(for: log.id, coordinate: coord)
        }

        // 개선 1: 새 로그가 추가되면 자동으로 AI 분석 실행 (백그라운드)
        // v1.2: AI 리포트 엔진은 스쿠버 전용(감압/SAC/NDL 기반) — 프리다이브 로그엔 무의미한
        //   가짜 점수를 만들어내므로 자동 분석에서 제외.
        // v1.2 (audit): 기존엔 generateReport(from:)로 "이번 로그 1건"만 분석 → isGeneratingReport
        //   가드 때문에 동기화로 여러 로그가 연달아 들어오면 첫 로그만 리포트가 생기고 나머지가 누락됐다.
        //   debounce 후 generateMissingReports()로 교체 — 미분석 스쿠버 로그 전체를 한 번에 처리.
        if log.diveMode != .freedive, report(for: log) == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.generateMissingReports()
            }
        }
    }

    // MARK: - Reverse Geocoding (GPS → 도시 이름)

    /// GPS 좌표를 도시/지역 이름으로 변환하여 로그에 저장
    private func resolveLocationName(for logID: UUID, coordinate: DiveCoordinate) {
        guard let context = captureDataWorkContext() else { return }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        // 기기 지역이 아니라 앱 표시 언어를 따르도록 로케일 지정 (영어 앱 → 영어 지명)
        let appLocale = Locale(identifier: Locale.preferredLanguages.first ?? "en")
        // v1.2 (2026-06 실사용 점검): 같은 다이브 사이트(좌표 소수 2자리 ≈ 1km, 지명은 어차피 도시 단위)는
        //   세션 캐시로 재사용 — 언어 전환 일괄 재지오코딩 시 CLGeocoder 요청 수를 로그 수가 아닌
        //   사이트 수 수준으로 줄여 레이트리밋 실패(지명 부분 번역 고착)를 방지.
        let lang = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        let cacheKey = String(format: "%.2f,%.2f,%@", coordinate.latitude, coordinate.longitude, lang)
        if let cached = geocodeNameCache[cacheKey] {
            if let index = logs.firstIndex(where: { $0.id == logID }), logs[index].location != cached {
                logs[index].location = cached
                logs[index].modifiedDate = Date()  // v1.2: 델타 업로드 누락 방지(해석 경로와 동일 컨벤션)
                scheduleGeocodeSave()
            }
            return
        }
        let geocoder = CLGeocoder()

        geocoder.reverseGeocodeLocation(location, preferredLocale: appLocale) { [weak self] placemarks, error in
            DispatchQueue.main.async {
                guard let self = self, self.isCurrentDataWork(context) else { return }

                if let error = error {
                    dlog("📍 Reverse geocoding failed: \(error.localizedDescription)")
                    return
                }

                guard let placemark = placemarks?.first else {
                    dlog("📍 No placemark found for coordinate")
                    return
                }

                // 위치 이름 결정 우선순위:
                // 1. locality (도시: "Cebu", "제주시")
                // 2. subAdministrativeArea (군/구: "서귀포시")
                // 3. administrativeArea (도/주: "제주특별자치도", "Cebu")
                // 4. name (장소 이름)
                // 5. ocean/inlandWater (해양/수역 이름)
                let locationName: String? = {
                    if let locality = placemark.locality {
                        return locality
                    }
                    if let subAdmin = placemark.subAdministrativeArea {
                        return subAdmin
                    }
                    if let admin = placemark.administrativeArea {
                        return admin
                    }
                    if let name = placemark.name {
                        return name
                    }
                    if let ocean = placemark.ocean {
                        return ocean
                    }
                    if let water = placemark.inlandWater {
                        return water
                    }
                    return nil
                }()

                guard let name = locationName else {
                    dlog("📍 No location name resolved from placemark")
                    return
                }

                // 로그 업데이트
                self.geocodeNameCache[cacheKey] = name  // v1.2: 같은 사이트 재요청 제거(레이트리밋 방지)
                if let index = self.logs.firstIndex(where: { $0.id == logID }) {
                    guard self.logs[index].location != name else { return }
                    self.logs[index].location = name
                    // v1.2 (2026-06 실사용 점검): 델타 업로드가 위치명 변경을 누락하지 않도록 bump
                    //   (photoIDs 변경 bump와 동일 컨벤션). 동일 이름 재해석은 위 guard로 no-op — 불필요 재업로드 방지.
                    self.logs[index].modifiedDate = Date()
                    // 건당 saveLogs()(전체 JSON 재인코딩+sync Task) 대신 5초 합산 저장 — 일괄 재지오코딩 폭주 방지.
                    self.scheduleGeocodeSave()
                    dlog("📍 Location resolved: \(name) for dive on \(self.logs[index].date)")
                }
            }
        }
    }

    // v1.2 (2026-06 실사용 점검): 일괄 지오코딩용 세션 캐시 + 저장 스로틀 상태
    private var geocodeNameCache: [String: String] = [:]
    private var geocodeSaveGeneration = 0
    private var lastGeocodeSaveAt: Date = .distantPast

    /// 지오코딩 성공마다 saveLogs()를 직접 부르는 대신 5초 스로틀로 합산 저장.
    /// 선두 호출은 즉시 저장(다이브 직후 단건 지오코딩의 기존 동작 유지),
    /// 5초 내 연속 변경은 마지막 1회만 trailing 저장(세대 카운터로 구버전 예약 무효화).
    private func scheduleGeocodeSave() {
        guard let context = captureDataWorkContext() else { return }
        geocodeSaveGeneration += 1
        if Date().timeIntervalSince(lastGeocodeSaveAt) >= 5.0 {
            lastGeocodeSaveAt = Date()
            saveLogs()
            return
        }
        let gen = geocodeSaveGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self, self.isCurrentDataWork(context), self.geocodeSaveGeneration == gen else { return }
            self.lastGeocodeSaveAt = Date()
            self.saveLogs()
        }
    }

    /// 기존 로그 중 GPS 좌표가 있지만 위치 이름이 없는 로그들의 위치를 일괄 해석
    /// 앱 언어가 바뀌면 저장된 위치명을 현재 언어로 다시 역지오코딩 (예: 한국어 → 영어).
    /// 언어가 직전과 같으면 아무 것도 하지 않음 (UserDefaults 마커로 추적).
    func relocalizeLocationsIfLanguageChanged() {
        guard captureDataWorkContext() != nil else { return }
        let key = "dc_geocodeLang"
        let current = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        guard UserDefaults.standard.string(forKey: key) != current else { return }
        let targets = logs.filter { $0.entryPoint != nil }
        UserDefaults.standard.set(current, forKey: key)
        guard !targets.isEmpty else { return }
        dlog("📍 Re-localizing \(targets.count) location names → \(current)")
        for (i, log) in targets.enumerated() {
            guard let coord = log.entryPoint else { continue }
            // v1.2 (2026-06 실사용 점검): 0.5s 간격(분당 120건)은 CLGeocoder 스로틀 초과로 대량 실패
            //   → 마커 선기록 탓에 부분 번역이 영구 고착됐다. 1.5s(분당 40건)로 완화 —
            //   동일 사이트 로그는 세션 캐시가 네트워크 없이 즉시 처리하므로 체감 지연은 작다.
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.5) { [weak self] in
                self?.resolveLocationName(for: log.id, coordinate: coord)
            }
        }
    }

    func resolveAllMissingLocations() {
        guard captureDataWorkContext() != nil else { return }
        let logsNeedingLocation = logs.filter { $0.location == nil && $0.entryPoint != nil }
        guard !logsNeedingLocation.isEmpty else {
            dlog("📍 All logs already have location names")
            return
        }

        dlog("📍 Resolving locations for \(logsNeedingLocation.count) logs...")

        // Apple geocoding rate limit 방지: 순차 간격 요청
        // v1.2 (2026-06 실사용 점검): 0.5초(분당 120건)는 실측 스로틀 초과 — 1.5초(분당 40건)로 완화.
        for (index, log) in logsNeedingLocation.enumerated() {
            guard let coord = log.entryPoint else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 1.5) { [weak self] in
                self?.resolveLocationName(for: log.id, coordinate: coord)
            }
        }
    }

    /// 다이빙 로그 삭제 (IndexSet — 매칭 리포트도 함께 삭제)
    func deleteDiveLog(at offsets: IndexSet) {
        let ids = Set(offsets.map { logs[$0].id })
        deleteDiveLogs(ids: ids)
    }

    /// 특정 다이빙 로그 삭제 (매칭 리포트도 함께 삭제)
    func deleteDiveLog(_ log: DiveLog) {
        deleteDiveLogs(ids: [log.id])
    }

    /// 모든 다이빙 로그 삭제 (연관 리포트, 베이스라인도 초기화)
    func deleteAllDiveLogs() {
        guard let context = captureDataWorkContext() else { return }
        let allLogIDs = Set(logs.map(\.id))
        let reportsToDelete = diveReports
        recordDeletionTombstones(for: allLogIDs)
        // 리포트 삭제 툼스톤 먼저 기록 — 클라우드 삭제 실패/오프라인 시 다음 sync 머지에서 부활 차단(deleteReport와 동일 패턴).
        for report in reportsToDelete {
            recordReportDeletionTombstone(for: report.id)
        }
        logs.removeAll()
        saveLogs(allowEmpty: true)  // 명시적 전체삭제 — 빈 저장 허용

        // 연관 AI 리포트 연쇄 삭제
        diveReports.removeAll()
        latestReport = nil
        saveReports()
        #if os(iOS)
        Task { [weak self] in
            guard let self, self.isCurrentDataWork(context) else { return }
            for report in reportsToDelete {
                guard self.isCurrentDataWork(context) else { return }
                await CloudKitManager.shared.deleteDiveReport(id: report.id)
            }
        }
        #endif

        // 개인 베이스라인 초기화
        personalBaseline = PersonalBaseline()
        personalBaseline.save()

        dlog("🗑 All dive logs + reports + baseline cleared")
    }

    func addMockLog() {
        // 한국 인기 다이브 사이트 — 입수점은 ±0.005° 노이즈로 변동
        let sites: [(String, Double, Double)] = [
            ("제주 우도",    33.5050, 126.9530),
            ("제주 문섬",    33.2300, 126.5680),
            ("양양 죽도",    38.1010, 128.6530),
            ("속초 외옹치",  38.2030, 128.6020),
            ("강릉 정동진",  37.6900, 128.9220),
            ("거제 학동",    34.7440, 128.5550),
        ]
        let site = sites.randomElement()!
        let entry = DiveCoordinate(
            latitude:  site.1 + Double.random(in: -0.005...0.005),
            longitude: site.2 + Double.random(in: -0.005...0.005)
        )

        let durationSec = Int.random(in: 28...50) * 60
        let maxDepth = Double.random(in: 16...30)
        let mock = generateMockRoute(durationSec: durationSec, maxDepth: maxDepth, entry: entry)

        var log = DiveLog(
            date: Date(),
            maxDepth: maxDepth,
            avgDepth: maxDepth * Double.random(in: 0.55...0.70),
            duration: TimeInterval(durationSec),
            avgSAC: Double.random(in: 14.0...20.0),
            startBar: 200,
            endBar: Double.random(in: 50...80),
            tankConfig: tankConfig,
            location: site.0,
            totalDives: logs.count + 1,
            entryPoint: entry,
            exitPoint: mock.exit,
            waterTempMin: Double.random(in: 15.0...19.0),
            waterTempMax: Double.random(in: 20.0...24.0),
            waterTempAvg: Double.random(in: 18.0...22.0),
            diveMode: .scuba
        )
        log.routeSamples = mock.samples
        log.routeMetrics = mock.metrics
        addDiveLog(log)
    }

    // MARK: - Mock Route Generator (Developer Mode)

    private struct MockRouteResult {
        let samples: [DiveRouteSample]
        let metrics: DiveRouteMetrics
        let exit: DiveCoordinate
    }

    /// 개발자 모드 — 현실적인 다이브 경로 시뮬레이션
    /// 3가지 탐색 패턴(straight/loop/exploratory)을 랜덤 선택해서 다양성 부여
    private func generateMockRoute(durationSec: Int, maxDepth: Double, entry: DiveCoordinate) -> MockRouteResult {
        let pattern: ExplorationPattern = [.straight, .loop, .exploratory].randomElement()!

        // 다이브 프로파일 구간: descent → bottom → ascent → safety stop
        let descentDur = min(180, durationSec / 6)
        let safetyStop = 180
        let ascentDur = min(180, durationSec / 8)
        let bottomDur = max(60, durationSec - descentDur - ascentDur - safetyStop)

        var samples: [DiveRouteSample] = []
        samples.reserveCapacity(durationSec)
        var dx = 0.0, dy = 0.0
        var heading = Double.random(in: 0..<360)
        var activity = Double.random(in: 0.25...0.40)

        for t in 0..<durationSec {
            // 수심 프로파일
            let depth: Double
            if t < descentDur {
                depth = (Double(t) / Double(descentDur)) * maxDepth
            } else if t < descentDur + bottomDur {
                depth = maxDepth + Double.random(in: -2.5...0.5)
            } else if t < descentDur + bottomDur + ascentDur {
                let p = Double(t - descentDur - bottomDur) / Double(ascentDur)
                depth = maxDepth - p * (maxDepth - 5.0)
            } else {
                depth = 5.0 + Double.random(in: -0.4...0.4)
            }

            // heading 변화 (패턴별)
            switch pattern {
            case .straight:
                heading += Double.random(in: -1.5...1.5)
            case .loop:
                // 30분 1회전 페이스 + 노이즈
                heading += 360.0 / Double(durationSec) + Double.random(in: -3...3)
            case .exploratory:
                heading += Double.random(in: -18...18)
            }
            heading = heading.truncatingRemainder(dividingBy: 360)
            if heading < 0 { heading += 360 }

            // 활동성 — 천천히 변동
            activity += Double.random(in: -0.04...0.04)
            activity = min(0.85, max(0.10, activity))

            // 수영 속도: 기본 + 활동성 보너스
            let speed = 0.10 + activity * Double.random(in: 0.35...0.55)
            let rad = heading * .pi / 180
            dx += speed * sin(rad)
            dy += speed * cos(rad)

            samples.append(DiveRouteSample(
                t: t, heading: heading, depth: depth,
                dx: dx, dy: dy, activity: activity
            ))
        }

        // 출수 GPS = 추정 끝점 + 조류 drift + GPS 측정 오차
        let driftDx = Double.random(in: -25...25)
        let driftDy = Double.random(in: -25...25)
        let gpsNoiseDx = Double.random(in: -5...5)
        let gpsNoiseDy = Double.random(in: -5...5)
        let last = samples.last!
        let exitDx = last.dx + driftDx + gpsNoiseDx
        let exitDy = last.dy + driftDy + gpsNoiseDy
        let cosLat = max(0.0001, cos(entry.latitude * .pi / 180))
        let exit = DiveCoordinate(
            latitude:  entry.latitude  + exitDy / 111_000.0,
            longitude: entry.longitude + exitDx / (111_000.0 * cosLat)
        )

        let metrics = mockMetrics(samples: samples, drift: (driftDx, driftDy),
                                   durationSec: durationSec, pattern: pattern)

        return MockRouteResult(samples: samples, metrics: metrics, exit: exit)
    }

    private func mockMetrics(samples: [DiveRouteSample], drift: (Double, Double),
                              durationSec: Int, pattern: ExplorationPattern) -> DiveRouteMetrics {
        var pathLength = 0.0
        var maxSpeed = 0.0
        for i in 1..<samples.count {
            let stepDx = samples[i].dx - samples[i-1].dx
            let stepDy = samples[i].dy - samples[i-1].dy
            let step = (stepDx*stepDx + stepDy*stepDy).squareRoot()
            pathLength += step
            if step > maxSpeed { maxSpeed = step }
        }
        let last = samples.last!
        let displacement = (last.dx*last.dx + last.dy*last.dy).squareRoot()
        let tortuosity = displacement > 1 ? pathLength / displacement : 1.0
        let avgSpeed = pathLength / Double(durationSec)
        let avgActivity = samples.map(\.activity).reduce(0, +) / Double(samples.count)

        // drift 벡터의 방향(bearing) + 강도
        let driftMag = (drift.0*drift.0 + drift.1*drift.1).squareRoot()
        let driftMps = driftMag / Double(durationSec)
        var driftBearingRad = atan2(drift.0, drift.1)
        if driftBearingRad < 0 { driftBearingRad += 2 * .pi }
        let driftBearing = driftBearingRad * 180 / .pi

        return DiveRouteMetrics(
            pathLengthM: pathLength,
            displacementM: displacement,
            tortuosity: tortuosity,
            avgSpeedMps: avgSpeed,
            maxSpeedMps: maxSpeed,
            activityLevel: avgActivity,
            currentDriftBearing: driftBearing,
            currentDriftMps: driftMps,
            patternType: pattern
        )
    }

    // MARK: - Persistence
    
    /// 가장 최근의 noFlyUntil 보유 로그의 값 — 홈/투데이 No-Fly 히어로 공용 판정.
    /// v1.1.7 (2026-09 구조 정리): TodayView와 ImprovedHomeView에 글자 그대로 복제돼 있던 것을
    ///   단일 소스로 합쳤다. 값은 NoFlyEngine이 워치에서 계산해 보낸 것을 읽기만 한다(계산 불변).
    var recentNoFlyUntil: Date? {
        logs.filter { $0.noFlyUntil != nil }
            .max(by: { $0.date < $1.date })?
            .noFlyUntil
    }

    func saveSettings() {
        guard captureDataWorkContext() != nil else { return }
        if let encoded = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(encoded, forKey: "appSettings")
        }
    }
    
    func loadSettings() {
        guard captureDataWorkContext() != nil else { return }
        if let data = UserDefaults.standard.data(forKey: "appSettings"),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        }
    }
    
    /// v1.1.2 (2026-06): raw error를 일시성으로 분류 → .offline(자동 재시도, 차분) vs .failed(조치 필요).
    ///   친화 메시지 사용(원시 CKError "오류 4" 노출 금지). 해상/약전계 일시 실패를 빨간 '실패'로 안 띄움.
    /// 자동(백그라운드) 동기화가 await 뒤에 쓰는 상태 — 그 사이 사용자가 백업을 껐으면 실패 대신 `.idle`(LOCAL ONLY).
    /// v2.1 (2026-09-22, 전체 점검 리뷰): 백업 끄기 관찰자가 `.idle`로 바꾼 직후, 이미 날아가던 CloudKit 호출의 실패가
    ///   '동기화 실패'를 다시 써 넣었다 — 백업을 끈 사용자에게 빨간 실패 카드. 사용자가 직접 연 복원·수동 백업은 그대로 둔다.
    static func backgroundSyncStatus(_ status: CloudSyncStatus, backupEnabled: Bool) -> CloudSyncStatus {
        backupEnabled ? status : .idle
    }

    private func cloudStatus(for error: Error) -> CloudSyncStatus {
        let msg = CloudKitManager.friendlyErrorKey(for: error).localized
        return CloudKitManager.isTransient(error) ? .offline(msg) : .failed(msg)
    }

    /// raw error를 못 잡는 경로(dataFetchFailed 등) — CloudKitManager가 기록한 마지막 에러 분류 사용.
    private func cloudStatusFromLastError() -> CloudSyncStatus {
        let msg = CloudKitManager.shared.lastErrorFriendlyKey.localized
        return CloudKitManager.shared.lastErrorIsTransient ? .offline(msg) : .failed(msg)
    }

    /// v1.1.2: .failed/.offline 둘 다의 사용자 메시지(비어있으면 nil) — UI가 사유를 표시할 때 공용.
    var cloudSyncReason: String? {
        switch cloudSyncStatus {
        case .failed(let r), .offline(let r): return r.isEmpty ? nil : r
        default: return nil
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 클라우드에 닿지 못할 때(백업 꺼짐·iCloud 미가용) 동기화 표시가 말해도 되는 것.
    ///   · 백업 꺼짐 → `.idle`('로컬 전용' — 칩을 누르면 백업 설정으로 간다). 켜져 있던 동안의 성공·실패는 더 이상
    ///     이 기기의 백업 상태가 아니다. 종전에는 백업 토글이 이 상태를 건드리지 않아, 끈 뒤에도 세션 내내 초록
    ///     SYNCED나 'SYNC FAILED' 히어로 카드(누르면 아무 일도 없는 다시 시도)가 남았다.
    ///   · 백업 켜짐 + iCloud 미가용 → 이전의 `.succeeded`는 거짓이 된다 → 계정 안내 실패로 내린다.
    ///     이미 실패·오프라인·idle·진행 중은 그대로 둔다(더 구체적인 사유를 덮지 않는다).
    static func cloudSyncStatusWhenUnreachable(_ current: CloudSyncStatus, backupEnabled: Bool,
                                               iCloudAvailable: Bool, accountMessage: String) -> CloudSyncStatus {
        if !backupEnabled { return .idle }
        if !iCloudAvailable, current == .succeeded { return .failed(accountMessage) }
        return current
    }

    /// v2.1 (2026-09-22, 전체 점검): 'iCloud에 다이브 로그 동기화 중' HUD를 띄워도 되는가 — 이번 작업이 실제로 올릴 때만.
    ///   백업이 꺼져 있으면 동기화 호출은 전부 에러 없이 건너뛰고, iCloud 미가용이면 곧바로 실패하며, 첫 병합 전에는
    ///   saveLogs가 로그 업로드를 보류한다 — 셋 다 HUD의 문장이 거짓이 된다.
    nonisolated static func backupHUDApplies(requested: Bool, backupEnabled: Bool,
                                             iCloudAvailable: Bool, logUploadWillRun: Bool) -> Bool {
        requested && backupEnabled && iCloudAvailable && logUploadWillRun
    }

    /// v2.1 (2026-09-22, 전체 점검): 복원 오버레이('iCloud에서 다이브 기록을 가져오는 중' — 화면 전체를 막는다)를 띄울 만한가.
    ///   로컬이 비었다는 것만으로는 복원이 아니다 — 다이브를 아직 기록하지 않은 사용자도 비어 있다. 실제로 받아 올 수
    ///   있고(백업 켜짐 + iCloud 가용), 이 설치·로그인에서 아직 한 번도 동기화를 끝내지 않았을 때만이다.
    nonisolated static func restoreOverlayApplies(localIsEmpty: Bool, backupEnabled: Bool,
                                                  iCloudAvailable: Bool, firstSyncCompleted: Bool) -> Bool {
        localIsEmpty && backupEnabled && iCloudAvailable && !firstSyncCompleted
    }

    func saveLogs(showSyncOverlay: Bool = false, allowEmpty: Bool = false) {
        guard let context = captureDataWorkContext() else { return }
        // v1.1.4 (2026-07 실기기 데이터손실 P0, 심층 방어): 인메모리 logs가 비었는데(빈 .replace/일시적 로드실패/
        //   레이스) 디스크·레거시 저장소엔 로그가 있으면, 빈 배열로 덮어써 영구 삭제되는 것을 막는다.
        //   명시적 전체/선택 삭제(deleteAllDiveLogs/deleteDiveLogs)만 allowEmpty=true로 통과시킨다.
        if logs.isEmpty && !allowEmpty {
            if let url = Self.diveLogsFileURL(),
               let data = try? Data(contentsOf: url),
               let existing = try? JSONDecoder().decode([DiveLog].self, from: data),
               !existing.isEmpty {
                dlog("⛔️ saveLogs 거부 — 인메모리 0건이나 파일에 \(existing.count)건 존재. 빈 덮어쓰기 방지(데이터 보존).")
                DiagnosticLog.log("saveLogs REFUSED empty-over-\(existing.count) (data-loss guard fired)", "backup")
                return
            }
            if let data = UserDefaults.standard.data(forKey: "diveLogs"),
               let existing = try? JSONDecoder().decode([DiveLog].self, from: data),
               !existing.isEmpty {
                dlog("⛔️ saveLogs 거부 — 인메모리 0건이나 레거시 저장소에 \(existing.count)건 존재. 보존.")
                return
            }
        }
        // v1.2 (2026-06 실사용 잔여): 로컬 영속화 UserDefaults "diveLogs" 단일 키 → 파일 저장소 Stage 1 (무손실).
        //   루트 1Hz 포함 시 로그당 ~430KB — plist 기반 UserDefaults는 대용량 blob에 부적합(매 저장마다
        //   전체 plist 재직렬화). 마이그레이션/폴백 규칙은 persistLogsToFile 참조.
        if let encoded = try? JSONEncoder().encode(logs) {
            persistLogsToFile(encoded)
        }
        #if os(iOS)
        // CloudKit 동기화 — v1.2 (2026-06 실사용 점검): 호출당 1 Task → 2초 트레일링 디바운스.
        //   귀가 후 Watch가 큐에 쌓인 transferUserInfo를 한꺼번에 쏟아내면(미확인 로그는 매 실행
        //   재큐잉, DiveLogStore.syncUnsyncedToiPhone) 메시지마다 sync Task가 동시 다발로 떠서
        //   같은 로그 배치를 중복 업로드(rate-limit 위험)하고 풀스크린 오버레이가 반복 점멸했다.
        //   로컬 저장(파일 저장소 diveLogs.json, v1.2 Stage 1)은 위에서 이미 완료 — 지연되는 건 클라우드 업로드뿐.
        if showSyncOverlay { pendingCloudSyncWantsOverlay = true }
        let logSnapshot = logs
        let logMarkerSnapshot = logDeletionMarkers
        let reportMarkerSnapshot = reportDeletionMarkers
        cloudSyncDebounceTask?.cancel()
        // v1.1.4 (2026-06): [weak self] — implicit strong self capture 경고 해소(Swift6 대비). 디바운스 Task는
        //   다음 saveLogs에서 cancel되며, weak로 잡아도 self(@MainActor VM)는 장수명이라 동작 동일.
        cloudSyncDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }  // 더 최신 saveLogs가 이어받음
            // v1.1.5 P0: 대기 중 계정 삭제(cancel과 별개로 이중 방어) — 삭제 전 스냅샷 업로드 차단.
            guard self.isCurrentDataWork(context), self.cloudOwnerGateAllowsSync() else { return }
            // v2.1 (2026-09-22, 전체 점검): 백업이 꺼져 있으면 아래 세 동기화 호출은 모두 에러 없이 즉시 반환한다.
            //   종전에는 그래도 'iCloud에 백업 중' HUD를 띄우고, 이어서 .failed/.offline → .succeeded 승격까지 탔다 —
            //   아무것도 올라가지 않았는데 새 다이브마다 백업 중이라 말하고 칩은 '동기화됨'이 됐다. 이제 곧바로 끝내고
            //   상태는 '로컬 전용'(.idle)이다.
            let backupOn = CloudKitManager.shared.backupEnabled
            let wantsOverlay = pendingCloudSyncWantsOverlay
            pendingCloudSyncWantsOverlay = false
            guard backupOn else {
                cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable(
                    cloudSyncStatus, backupEnabled: false,
                    iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                    accountMessage: "cloud.error.account".localized)
                return
            }
            // v2.1: HUD('iCloud에 다이브 로그 동기화 중')는 이번 디바운스가 실제로 로그를 올릴 때만 —
            //   iCloud 미가용(업로드가 곧바로 실패)이나 첫 병합 전 보류(hasPreparedCloudSync == false)에는 띄우지 않는다.
            let showOverlay = Self.backupHUDApplies(
                requested: wantsOverlay,
                backupEnabled: backupOn,
                iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                logUploadWillRun: hasPreparedCloudSync)
            if showOverlay {
                isCloudSyncing = true
                // v1.1.2 (2026-06): 오버레이 상한 — 해상/약전계 느린 업로드에 HUD가 오래 떠 사용자를
                //   붙잡지 않도록 최대 3초 후 자동 숨김. 로컬 저장은 이미 완료됐고 업로드는 백그라운드로
                //   계속되며 결과는 홈 인디케이터(.offline/.succeeded)에 차분히 반영된다.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self, self.isCurrentDataWork(context) else { return }
                    self.isCloudSyncing = false
                }
            }
            do {
                // v1.2: throwing 변형 — 오프라인(보트)·계정 미가용 실패를 침묵시키지 않고
                //   홈 인디케이터(cloudSyncStatus)로 표면화. 가짜 '백업 완료' 착시 방지.
                // v1.2 (2026-06 실사용 점검): 첫 성공 fullSync 병합 '이전'에는 증분 로그 업로드 보류 —
                //   기기백업 복원 직후엔 lastCloudKitSyncDate가 과거로 되감겨, 병합 없는 업로드
                //   (.changedKeys+fresh record)가 stale 로컬본으로 클라우드의 더 새로운 수정
                //   (위치명·사진연결 등)을 영구 덮어쓸 수 있다 — 수동백업 P1과 동일한 선병합 원칙.
                //   보류분은 다음 성공 prepareCloudSync의 전체 업로드가 커버. 삭제 마커는 가산적 툼스톤이라 안전.
                if hasPreparedCloudSync {
                    try await CloudKitManager.shared.syncDiveLogsThrowing(logSnapshot)
                }
                guard isCurrentDataWork(context) else { return }
                // v2.0 (2026-09, 전체 감사): **throwing 변형으로 바꾼다.**
                //   종전에는 로그 업로드만 throwing이고 삭제 툼스톤 두 건은 에러를 삼키는 변형이었는데,
                //   바로 아래에서 cloudSyncStatus를 .failed/.offline → .succeeded로 승격했다.
                //   즉 툼스톤 동기화가 실패해(= 사용자가 지운 다이브가 클라우드에 그대로 남아 있는데)
                //   홈 화면은 '동기화됨' 체크마크를 표시했다 — 바로 위 주석이 막으려던
                //   '거짓 백업 착시'와 정면으로 어긋난다.
                //   throwing 변형은 이미 존재하고 prepareCloudSync가 쓰고 있다.
                _ = try await CloudKitManager.shared.syncDiveLogDeletionMarkersThrowing(logMarkerSnapshot)
                guard isCurrentDataWork(context) else { return }
                _ = try await CloudKitManager.shared.syncDiveReportDeletionMarkersThrowing(reportMarkerSnapshot)
                guard isCurrentDataWork(context) else { return }
                // v1.2 (2026-06 P3): 로그 업로드가 실제로 실행됐을 때만 .failed→.succeeded 승격.
                //   hasPreparedCloudSync==false면 위에서 로그 업로드를 보류했으므로 '동기화 완료'로
                //   표시하면 거짓 백업 착시(홈 인디케이터). 보류 시엔 기존 상태 유지.
                // v1.1.2: 일시 실패(.offline)도 이후 성공 시 .succeeded로 승격.
                if hasPreparedCloudSync {
                    switch cloudSyncStatus {
                    case .failed, .offline: cloudSyncStatus = .succeeded
                    default: break
                    }
                }
                if showOverlay {
                    // 최소 표시 시간 0.8초 보장 (너무 빨리 사라지지 않게)
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
            } catch {
                if !Task.isCancelled, isCurrentDataWork(context) {
                    // v1.1.2: 일시(네트워크) 실패는 .offline(차분·자동재시도), 조치필요는 .failed — 친화 메시지.
                    cloudSyncStatus = Self.backgroundSyncStatus(cloudStatus(for: error), backupEnabled: CloudKitManager.shared.backupEnabled)
                }
            }
            if showOverlay, isCurrentDataWork(context) { isCloudSyncing = false }
        }
        #endif
    }

    func loadLogs() {
        guard captureDataWorkContext() != nil else { return }
        // v1.2 (2026-06 실사용 잔여): 파일 저장소(Application Support/diveLogs.json) 우선,
        //   파일 없음·디코드 실패 시 레거시 UserDefaults "diveLogs" 키 폴백(업그레이드 1회차 경로).
        //   동기 로드 유지 — init 직후 logs.isEmpty 기반 신규기기 감지(prepareCloudSync/ContentView
        //   복원 로직) 시맨틱 무변경. 양쪽 다 없으면 logs == [] (신규 설치 → iCloud 복원 경로).
        if let fileURL = Self.diveLogsFileURL(),
           let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode([DiveLog].self, from: data) {
                logs = decoded
                stampLegacyTimeZonesAfterLoad()   // 2.2 (lane timezone)
                return
            }
            // v1.1.6 (유실 방지): 전체 배열 디코드 실패 시 레코드 단위로 복원 — 한 레코드 손상이 로그북 전체를
            //   날리지 않게(워치 DiveLogStore의 blob compactMap과 동일한 회복성). 부분 복원 시 손상 파일은
            //   격리해, 다음 저장이 이 파일을 새 짧은 배열로 덮어써 나머지 레코드를 영구 유실하는 것을 차단.
            if let salvaged = try? JSONDecoder().decode([FailableDecodable<DiveLog>].self, from: data) {
                let recovered = salvaged.compactMap { $0.value }
                if !recovered.isEmpty {
                    logs = recovered
                    Self.quarantineCorruptFile(fileURL)
                    // 2.2 (lane timezone): 손상 원본은 방금 .corrupt.json으로 격리됐다 — 여기서 쓰는 파일은 복원된 레코드만 담는다
                    //   (다음 saveLogs가 쓸 내용과 같다).
                    stampLegacyTimeZonesAfterLoad()
                    dlog("⚠️ diveLogs 부분 복원: \(recovered.count)/\(salvaged.count) 레코드 — 손상 파일 격리")
                    return
                }
            }
            // 구조적 손상(유효한 JSON 배열조차 아님) — 격리 후 레거시/빈 배열 폴백.
            Self.quarantineCorruptFile(fileURL)
        }
        if let data = UserDefaults.standard.data(forKey: "diveLogs"),
           let decoded = try? JSONDecoder().decode([DiveLog].self, from: data) {
            logs = decoded
            stampLegacyTimeZonesAfterLoad()   // 2.2 (lane timezone)
        }
    }

    /// 2.2 (lane timezone, 오너 결정 §8): 2.2 이전 로그의 시간대를 이 기기의 지금 시간대로 **한 번** 고정하고 곧바로 로컬에 쓴다.
    ///   곧바로 쓰는 이유: 다음 saveLogs를 기다리면, 앱을 열어 보기만 하고 여행을 떠난 사용자는 다음 실행에서 '그때의'
    ///   시간대로 다시 고정된다 — '한 번'이 아니게 된다. 로컬 파일 쓰기만 한다(persistLogsToFile — saveLogs의 로컬 단계와 같은
    ///   원자적 쓰기·레거시 키 검증 삭제 규칙). iCloud 업로드는 일으키지 않는다: date·modifiedDate는 바뀌지 않았다(2.2 cloudon 뒤
    ///   시간대가 CloudKit 필드가 됐어도 — 추정 하나로 이 기기 사본이 병합에서 이기게 하지 않는다. 다음 편집·수동 백업 때 함께 올라간다).
    private func stampLegacyTimeZonesAfterLoad() {
        let result = DiveTimeZoneMigration.stampingLegacy(logs)
        guard result.changed > 0 else { return }
        logs = result.logs
        if let encoded = try? JSONEncoder().encode(logs) {
            persistLogsToFile(encoded)
        }
        dlog("🕐 2.2 시간대 1회 고정: \(result.changed)건 — \(TimeZone.current.identifier)(추정, 절대 시각 불변)")
    }

    /// 영속된 다이브 로그를 **읽기만** 한다 — 배경 큐의 표층 휴식 계산용(격리·복구 부작용 없음).
    /// v2.0.1 (감사 3라운드): WatchConnectivityManager는 로그 목록에 접근할 수 없는데, 워치 다이브
    ///   수신 경로가 사용자가 보는 리포트의 대부분을 만든다. loadLogs()와 같은 저장소를 같은 순서로
    ///   읽되(파일 → 레거시 UserDefaults) 손상 격리는 하지 않는다 — 그 책임은 loadLogs 하나에 둔다.
    nonisolated static func persistedLogsForSurfaceInterval() -> [DiveLog] {
        if let url = diveLogsFileURL(), let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([DiveLog].self, from: data) {
            return decoded
        }
        if let data = UserDefaults.standard.data(forKey: "diveLogs"),
           let decoded = try? JSONDecoder().decode([DiveLog].self, from: data) {
            return decoded
        }
        return []
    }

    /// v1.1.6: 손상된 diveLogs.json을 diveLogs.corrupt.json으로 격리(덮어쓰기/유실 방지, 수동 복구 대비).
    nonisolated static func quarantineCorruptFile(_ url: URL) {
        let dst = url.deletingPathExtension().appendingPathExtension("corrupt.json")
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.moveItem(at: url, to: dst)
    }

    /// v1.2 (2026-06 실사용 잔여): diveLogs 파일 저장 경로 — Application Support/diveLogs.json.
    /// AuthManager.deleteAccount(계정삭제)에서도 이 경로를 삭제하므로 반드시 일치 유지.
    /// (Application Support는 기기/iCloud 백업 대상 — 기존 UserDefaults와 백업 동작 동일)
    nonisolated static func diveLogsFileURL() -> URL? {
        guard let dir = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        return dir.appendingPathComponent("diveLogs.json", isDirectory: false)
    }

    /// v1.2 (2026-06 실사용 잔여): diveLogs 로컬 영속화 — 원자적(.atomic) 파일 쓰기 + 무손실 마이그레이션.
    /// 불변식: 최신 로그 blob은 항상 최소 한 저장소에 존재하며, 파일과 레거시 키가 공존하면 파일이 더 새 것
    /// → loadLogs의 '파일 우선' 순서가 항상 최신본을 가리킨다.
    ///   1) 파일 쓰기 실패 시 레거시 UserDefaults 키로 폴백 저장(구버전 동작과 동일) — 유실 없음.
    ///   2) 레거시 키 제거(1회 마이그레이션)는 '재읽기 바이트 일치 + [DiveLog] 디코드' 검증 통과 후에만
    ///      (verify-before-delete). 검증은 레거시 키가 남아있는 동안만 수행 — 이후 저장은 검증 비용 0.
    ///   3) 폴백 저장 뒤 stale 파일 제거도 '키 재읽기 일치' 검증 후에만 — 불변식 복원.
    private func persistLogsToFile(_ encoded: Data) {
        let defaults = UserDefaults.standard
        guard let fileURL = Self.diveLogsFileURL() else {
            defaults.set(encoded, forKey: "diveLogs")  // Application Support 접근 불가(비정상) — 레거시 폴백
            return
        }
        do {
            try encoded.write(to: fileURL, options: [.atomic])
            if defaults.data(forKey: "diveLogs") != nil,
               let readBack = try? Data(contentsOf: fileURL),
               readBack == encoded,
               (try? JSONDecoder().decode([DiveLog].self, from: readBack)) != nil {
                defaults.removeObject(forKey: "diveLogs")
                dlog("✅ diveLogs 마이그레이션 완료 — UserDefaults → diveLogs.json (\(encoded.count) bytes)")
            }
        } catch {
            // 파일 쓰기 실패(디스크 부족 등) — 레거시 키로 최신본 보존(.atomic이라 기존 파일은 구본 그대로).
            defaults.set(encoded, forKey: "diveLogs")
            // stale 파일이 남으면 다음 loadLogs가 구본을 우선하므로, 폴백 '검증' 통과 시에만 제거.
            if defaults.data(forKey: "diveLogs") == encoded {
                try? FileManager.default.removeItem(at: fileURL)
            }
            dlog("⚠️ diveLogs 파일 쓰기 실패 — UserDefaults 폴백 저장: \(error.localizedDescription)")
        }
    }

    func saveLogDeletionMarkers() {
        guard captureDataWorkContext() != nil else { return }
        if let encoded = try? JSONEncoder().encode(logDeletionMarkers) {
            UserDefaults.standard.set(encoded, forKey: "diveLogDeletionMarkers")
        }
    }

    /// v1.1.2 (2026-06 prune): CloudKitManager가 클라우드 부재를 확인하고 영구 정리한 툼스톤 id를
    ///   로컬 스토어에서도 제거한다. 정리 대상은 캡(180일) 초과 + 클라우드 레코드 삭제가 throw 없이
    ///   끝나(멱등) 확실히 부재인 것뿐 — 아직 남아있는 삭제 의도(부활 차단용)는 절대 제거되지 않는다.
    ///   클라우드 툼스톤도 같은 사이클에 삭제됐으므로 다음 머지에서 되살아나지 않는다(무한 증식·RPC 폭주 종료).
    private func pruneLocalDeletionMarkers(logIDs: [UUID], reportIDs: [UUID]) {
        if !logIDs.isEmpty {
            let drop = Set(logIDs)
            logDeletionMarkers.removeAll { drop.contains($0.id) }
            saveLogDeletionMarkers()
        }
        if !reportIDs.isEmpty {
            let drop = Set(reportIDs)
            reportDeletionMarkers.removeAll { drop.contains($0.id) }
            saveReportDeletionMarkers()
        }
    }

    func loadLogDeletionMarkers() {
        guard captureDataWorkContext() != nil else { return }
        if let data = UserDefaults.standard.data(forKey: "diveLogDeletionMarkers"),
           let decoded = try? JSONDecoder().decode([DiveLogDeletionMarker].self, from: data) {
            logDeletionMarkers = decoded
            applyDeletionMarkersToLogs()
        }
    }

    #if os(iOS)
    func prepareCloudSync(force: Bool = false) async {
        guard let context = captureDataWorkContext(), cloudOwnerGateAllowsSync() else { return }
        // v4.0.6: 디바이스 마이그레이션 강화 — 최대 3회 retry + 진행 메시지
        var attempts = 0
        let maxAttempts = 3
        let retryDelays: [UInt64] = [2_000_000_000, 5_000_000_000]  // 2s, 5s

        while attempts < maxAttempts {
            await CloudKitManager.shared.refreshAccountStatus()
            guard isCurrentDataWork(context) else { return }
            if CloudKitManager.shared.backupEnabled && CloudKitManager.shared.isICloudAvailable {
                break
            }
            attempts += 1
            if attempts < maxAttempts {
                dlog("⏳ iCloud 미준비 — \(attempts)회차 retry (\(retryDelays[attempts - 1] / 1_000_000_000)s 대기)")
                try? await Task.sleep(nanoseconds: retryDelays[attempts - 1])
                guard isCurrentDataWork(context) else { return }
            } else {
                dlog("⚠️ iCloud 미준비 — 최대 retry 도달, 다음 foreground에서 재시도")
                // v2.1 (2026-09-22, 전체 점검): 닿지 못한 채 조용히 끝내지 않는다 — 백업이 꺼졌으면 '로컬 전용',
                //   iCloud가 사라졌으면 이전의 '동기화됨'은 더 이상 사실이 아니다(cloudSyncStatusWhenUnreachable).
                cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable(
                    cloudSyncStatus,
                    backupEnabled: CloudKitManager.shared.backupEnabled,
                    iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                    accountMessage: "cloud.error.account".localized)
                return
            }
        }

        guard !isPreparingCloudSync else { return }
        if !force, let last = lastCloudSyncAt, Date().timeIntervalSince(last) < 30 {
            return  // 최근 30초 이내 sync 완료 → skip
        }
        isPreparingCloudSync = true
        defer { isPreparingCloudSync = false }

        // 첫 로그인 후 데이터 복원 중인지 판별 (로컬 데이터 비어있음 = 새 디바이스)
        // v2.1 (2026-09-22, 전체 점검): 로컬이 비었다는 것만으로는 '새 기기'가 아니다 — 아직 다이브를 기록하지 않은
        //   사용자도 비어 있다. 종전에는 이 판정이 함수 맨 위에 있어, 다이브가 0개인 사용자가 앱을 열 때마다
        //   'iCloud에서 다이브 기록을 가져오는 중' 차단 오버레이가 떴다 — 백업이 꺼져 있거나 iCloud에 로그인하지 않은
        //   경우엔 위 계정 재시도 루프(2 s + 5 s) 내내, 30초 throttle로 곧바로 return하는 재진입에서도.
        //   이제 오버레이는 (1) 계정 확인을 통과해 실제로 받아 올 수 있고 (2) throttle·동시 호출 가드를 지나
        //   이 호출이 fullSync를 수행하며 (3) 이 설치(로그인)에서 아직 한 번도 동기화를 끝내지 않았을 때만 뜬다
        //   (restoreOverlayApplies). `cloudKitMigrationComplete`는 성공 사이클 끝에서 세워지고 로그아웃이 지운다.
        let isFreshDevice = logs.isEmpty && diveReports.isEmpty
        // v2.0 (2026-09, 전체 감사): **이 호출이 오버레이의 주인인가**를 기억한다.
        //   끄는 defer가 소유권과 무관하게 끄면, '다른 호출이 이미 복원을 수행 중'이라 먼저 return한 두 번째 호출이
        //   첫 번째가 켜 둔 복원 오버레이를 꺼 버려, 새 기기에서 첫 로그인 직후 데이터가 아직 안 왔는데 빈 화면이 드러났다.
        //   prepareCloudSync는 실제로 세 경로에서 거의 동시에 호출된다
        //   (RootView .task / authState 전이 0.5초 지연 강제 호출 / scenePhase .active).
        // v2.1: 오버레이를 isPreparingCloudSync를 쥔 뒤에만 켜므로 주인은 언제나 fullSync를 수행하는 이 호출이다.
        var ownsRestoreOverlay = false
        if Self.restoreOverlayApplies(
            localIsEmpty: isFreshDevice,
            backupEnabled: CloudKitManager.shared.backupEnabled,
            iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
            firstSyncCompleted: UserDefaults.standard.bool(forKey: "cloudKitMigrationComplete")) {
            ownsRestoreOverlay = true
            isRestoringFromiCloud = true
            restoreProgressMessage = "restore.cloud_fetching".localized
            // v4.0.7 (May 8): 사용자 보고 "구독 후 화면 멈춤" — 안전 타임아웃 12초
            // CloudKit이 응답하지 않거나 사용자가 iCloud에 접근 못하는 경우에도 UI를 풀어줌
            // v4.0.7+: 타임아웃 시 사용자에게 명시적 안내 (silent dismiss 방지)
            let timeoutContext = context
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, self.isCurrentDataWork(timeoutContext) else { return }
                if self.isRestoringFromiCloud {
                    // v4.0.8 (audit fix M6): 메시지 명료화 ("Taking longer than expected") +
                    //   표시 시간 1.5s → 4s — 사용자가 충분히 읽을 수 있도록.
                    self.restoreProgressMessage = "restore.taking_longer".localized
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard self.isCurrentDataWork(timeoutContext) else { return }
                    self.isRestoringFromiCloud = false
                    self.restoreProgressMessage = ""
                    dlog("⏱ Cloud sync 타임아웃 — 백그라운드에서 계속 진행, status indicator로 추적 가능")
                }
            }
        }
        defer {
            // v2.0 (감사): 내가 켠 오버레이만 끈다.
            if ownsRestoreOverlay {
                isRestoringFromiCloud = false
                restoreProgressMessage = ""
            }
        }

        let baseState = currentSyncState
        let syncResult = await CloudKitManager.shared.fullSync(
            localLogs: baseState.logs,
            localReports: baseState.reports,
            localDeletionMarkers: baseState.logDeletionMarkers
        )
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return }

        // v1.2 (2026-06 audit N4, P1): fetch 실패 사이클은 여기서 종료 — 병합 결과 저장도,
        //   리포트 마커 머지도, 아래 전체 재업로드도 모두 건너뛴다. 기존엔 실패가 []로
        //   둔갑해 "동기화 완료"로 마킹되고 로컬 전체가 재업로드돼, 오래된 기기의 기록이
        //   최신 클라우드 기록을 덮거나 삭제된 기록이 부활했다. throttle 미세팅 → 다음
        //   foreground에서 자동 재시도.
        if syncResult.dataFetchFailed {
            // v1.1.2 (2026-06): 일시(네트워크/서버혼잡) 실패는 .offline로 차분히, 조치필요는 .failed로.
            //   원시 CKError 대신 친화 메시지. 해상에서 흔한 일시 실패가 빨간 '동기화 실패'로 안 뜸.
            cloudSyncStatus = Self.backgroundSyncStatus(cloudStatusFromLastError(), backupEnabled: CloudKitManager.shared.backupEnabled)
            dlog("⚠️ Cloud sync 중단 — fetch 실패, 로컬 보존·재업로드 차단, 다음 foreground 재시도")
            return
        }

        // 리포트 삭제 툼스톤 크로스기기 동기화: 클라우드 마커 fetch→로컬 병합→업로드(+클라우드 리포트 삭제).
        //   타 기기에서 삭제한 리포트의 stale 로컬 사본을 제거하고, 우리 삭제도 전파. saveReports(아래)가
        //   재업로드하기 전에 applyReportDeletionMarkers로 부활분이 제거돼야 하므로 순서 중요.
        // v1.2 (2026-06 audit N4): 마커 fetch도 throwing — 실패가 []로 둔갑하면 타 기기에서
        //   삭제된 리포트가 부활한 채 아래에서 재업로드된다. 실패 시 이 사이클 중단(위와 동일).
        let cloudReportMarkers: [DiveLogDeletionMarker]
        do {
            cloudReportMarkers = try await CloudKitManager.shared.fetchDiveReportDeletionMarkersThrowing()
        } catch {
            cloudSyncStatus = Self.backgroundSyncStatus(cloudStatus(for: error), backupEnabled: CloudKitManager.shared.backupEnabled)
            dlog("⚠️ Cloud sync 중단 — 리포트 마커 fetch 실패, 재업로드 차단: \(error.localizedDescription)")
            return
        }
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return }
        let fetchedState = SyncState(
            logs: syncResult.logs,
            reports: syncResult.reports,
            logDeletionMarkers: syncResult.deletions,
            reportDeletionMarkers: cloudReportMarkers
        )
        applySyncStateAtomically(Self.reconcileSyncState(
            base: baseState,
            merged: fetchedState,
            current: currentSyncState
        ))
        applyReportDeletionMarkers()      // 삭제된 리포트가 클라우드에서 부활하는 것 차단(로그와 동일)
        cleanOrphanAndDuplicateReports()  // CloudKit 동기화 후 고아/중복 정리
        // v1.2 (audit): 클라우드 머지 후 50개 캡(L238) 재적용 — 머지로 50개를 넘기면
        //   캡이 무력화돼 매번 초과 리포트가 클라우드로 오르내리는 churn 발생.
        // v1.2 (2026-06 점검9): 캡 축출 ID 툼스톤 — 로컬만 잘라내면 클라우드 레코드가 남아
        //   다음 mergeReports에서 그대로 부활(캡 무력화·증식)한다. 새 마커는 아래 업로드 블록의
        //   syncDiveReportDeletionMarkersThrowing이 같은 사이클에서 클라우드 레코드 삭제+마커
        //   업로드까지 마무리한다. (mergeReports는 diveDate 내림차순 정렬 → dropFirst(50)은
        //   가장 오래된 초과분 = 기존 축출 대상과 동일)
        // v2.1: 캡은 handleNewReport와 같은 단일 규칙(다이브 날짜순, 가장 오래된 것부터 축출).
        let capped = Self.cappedReports(diveReports, cap: Self.reportCap)
        for evicted in capped.evicted {
            recordReportDeletionTombstone(for: evicted.id)
        }
        diveReports = capped.kept
        latestReport = diveReports.first
        saveLogs()
        saveReports()
        saveLogDeletionMarkers()
        // v1.1.7 (2차 감사 P1): iCloud 복원으로 방금 들어온 로그에 유효한 비행금지가 있으면 여기서도 무장 —
        //   재설치/기기 교체 직후엔 로컬 로그가 비어 있어 loadUserDataForAuthorizedOwner 시점엔 무장할 수 없다.
        armNoFlyActivityFromLogsIfNeeded()

        // v4.1.0 (audit fix F5): 이름-키 머지 폐기 → 프로필 전체에 대해 last-writer-wins(updatedAt).
        //   이전 버그: 이름이 같으면 클라우드의 더 새로운 의료/안전 필드를 무시(L1390 재업로드가 그걸 덮어씀).
        //   이제 클라우드가 더 최신이면 통째로 채택, 아니면 로컬 유지. fetch 실패(profileFetchFailed)면
        //   둘 다 손대지 않고 아래 재업로드도 건너뛴다(F2와 동일한 데이터 보존 원칙).
        let localProfile = UserProfile.load()
        var cloudIsNewer = false
        if let cloudProfile = syncResult.profile {
            if cloudProfile.updatedAt > localProfile.updatedAt {
                // bumpTimestamp:false — 클라우드의 updatedAt을 보존해 채택 후 핑퐁 재업로드를 막는다.
                cloudProfile.save(bumpTimestamp: false)
                // v1.2 (2026-06 audit V9): 사진 디스크 반영은 채택 시점에만(from(record:) 부작용 제거).
                //   - cloudPhotoData 있음 → 로컬 파일 갱신(기기 교체/타 기기 사진 변경 복원)
                //   - 레코드에 사진 자산 자체가 없음 → 타 기기에서의 명시적 삭제 의도 → 로컬 사진도 삭제
                //     (채택은 클라우드 updatedAt이 엄격히 더 최신일 때만이므로, 삭제는 항상 사용자의
                //      더 새로운 프로필이 운반한 의도다 — 단순 fetch로는 절대 삭제되지 않음)
                //   - 자산은 있는데 데이터를 못 읽음 → 보수적으로 로컬 사진 유지(아무것도 안 함)
                if let photoData = cloudProfile.cloudPhotoData {
                    UserProfile.saveProfilePhoto(photoData)
                } else if !cloudProfile.cloudRecordHasPhoto {
                    try? FileManager.default.removeItem(at: UserProfile.profilePhotoURL)
                }
                cloudIsNewer = true
                dlog("☁️ 프로필 복원(클라우드 최신): \(cloudProfile.diverName) / \(cloudProfile.certLevel)")
            }
        }
        // 진행 메시지 업데이트 (UI 피드백)
        // v2.1 (2026-09-22): 복원 오버레이를 켠 호출만 완료 문구를 쓴다(오버레이가 없으면 아무도 읽지 않는 문구다).
        if ownsRestoreOverlay {
            restoreProgressMessage = String(format: "restore.cloud_complete_format".localized, locale: .current, syncResult.logs.count)
        }

        // v4.0.8 (audit fix): 4단계 업로드 모두 성공해야만 sync 완료로 마킹.
        //   기존: 한 단계가 silent fail 해도 lastCloudSyncAt 마킹 → 30초 throttle로 재시도 차단,
        //        사용자는 "iCloud 백업 완료"로 인지하나 클라우드는 누락된 상태.
        //   수정: throwing 변형으로 부분 실패를 잡아내고, 실패 시 throttle 미세팅 →
        //        다음 foreground 진입 시 자동 재시도.
        cloudSyncStatus = .syncing  // v4.0.8 (M4/M7)
        // v1.2 (2026-06 실사용 점검): 업로드 델타화 — 기존엔 매 foreground sync마다 로그 '전체'를
        //   재업로드(.changedKeys + fresh CKRecord = 할당 필드 전부 전송)해, 로그가 수백 개로 쌓이면
        //   회당 수십 MB 업로드(여행지 로밍 요금·배터리·rate limit)가 발생했다.
        //   클라우드에 같은/더 새 modifiedDate가 이미 있는 로그는 건너뛴다.
        //   - 1초 허용오차: CloudKit 왕복 시 Date 정밀도 절삭(sub-ms)으로 로컬이 항상 '미세하게 더
        //     새것'이 되어 영구 재업로드되는 것을 방지. 실제 편집 간격은 sync 주기(≥30s)보다 짧을 수 없음.
        //   - 최초 1회는 전체 업로드 유지(baseline): V3(minHR 서버 잔존 제거)가 전체 재업로드
        //     덮어쓰기에 의존하므로, 스크럽이 한 번 성공한 뒤에만 델타 적용(성공 시 아래에서 플래그 마킹).
        //   - 수동 백업(runManualCloudBackup)은 의도적으로 전체 업로드 유지 — 복구/스크럽 안전판.
        let deltaBaselineKey = "cloudDeltaUploadBaselineDone.v1"
        let needsBaselineFullUpload = !UserDefaults.standard.bool(forKey: deltaBaselineKey)
        let logsToUpload: [DiveLog]
        if needsBaselineFullUpload {
            logsToUpload = logs
        } else {
            logsToUpload = logs.filter { log in
                guard let cloudModified = syncResult.cloudLogIndex[log.id] else { return true }
                return log.modifiedDate.timeIntervalSince(cloudModified) > 1.0
            }
        }
        guard isCurrentDataWork(context) else { return }
        do {
            let reportUploadSnapshot = diveReports
            let logMarkerSnapshot = logDeletionMarkers
            let reportMarkerSnapshot = reportDeletionMarkers
            try await CloudKitManager.shared.batchUploadDiveLogsThrowing(logsToUpload)
            guard isCurrentDataWork(context) else { return }
            try await CloudKitManager.shared.batchUploadDiveReportsThrowing(reportUploadSnapshot)
            guard isCurrentDataWork(context) else { return }
            // v1.1.2 (2026-06 prune): 클라우드 부재 확인 후 영구 정리된 툼스톤 id를 받아 로컬에서도 제거.
            let prunedLogTombstones = try await CloudKitManager.shared.syncDiveLogDeletionMarkersThrowing(logMarkerSnapshot)
            guard isCurrentDataWork(context) else { return }
            let prunedReportTombstones = try await CloudKitManager.shared.syncDiveReportDeletionMarkersThrowing(reportMarkerSnapshot)
            guard isCurrentDataWork(context) else { return }
            pruneLocalDeletionMarkers(logIDs: prunedLogTombstones, reportIDs: prunedReportTombstones)
            // v4.1.0 (audit fix F5): stale 로컬을 더 새로운/못 읽은 클라우드 위에 절대 덮어쓰지 않는다.
            //   - profileFetchFailed: 이번 사이클에 클라우드 프로필을 못 읽음 → 업로드 차단(둘 다 보존).
            //   - cloudIsNewer: 방금 클라우드를 채택함 → 다시 올릴 이유 없음(올리면 동일하거나 stale).
            //   그 외(로컬이 같거나 더 최신 & fetch 성공)일 때만 로컬을 올린다.
            if !syncResult.profileFetchFailed && !cloudIsNewer {
                try await CloudKitManager.shared.saveUserProfileThrowing(UserProfile.load())
            }
            guard isCurrentDataWork(context) else { return }
            // v2.1 (2026-09-22, 전체 점검): 업로드 도중 백업이 꺼졌으면 위 네 호출은 에러 없이 **건너뛰었다**
            //   (각각 `guard backupEnabled else { return }`). 그걸 '동기화 완료'로 표시·마킹하면 올라가지 않은 기록에
            //   SYNCED가 붙는다 — 상태는 '로컬 전용', throttle·완료 마킹은 하지 않는다(다시 켜면 곧바로 재시도).
            guard CloudKitManager.shared.backupEnabled else {
                cloudSyncStatus = Self.cloudSyncStatusWhenUnreachable(
                    cloudSyncStatus, backupEnabled: false,
                    iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                    accountMessage: "cloud.error.account".localized)
                return
            }
            hasPreparedCloudSync = true
            lastCloudSyncAt = Date()  // v4.0.6: 성공 시각 기록 → 30초 throttle 기준
            // v1.2 (2026-06 실사용 점검): 전체 업로드(baseline)가 한 번 '성공'해야만 델타 모드 진입 —
            //   실패 사이클에서는 마킹하지 않아 다음 foreground에 전체 업로드를 재시도한다.
            if needsBaselineFullUpload {
                UserDefaults.standard.set(true, forKey: deltaBaselineKey)
            }
            UserDefaults.standard.set(true, forKey: "cloudKitMigrationComplete")
            cloudSyncStatus = .succeeded  // v4.0.8 (M4/M7)
            dlog("☁️ Cloud sync 완료: 로그 \(logs.count)개, 리포트 \(diveReports.count)개")
            // v2.2 (io, 오너 결정 §7): 가져온 다이브는 자기 레코드 타입으로 따로 — 게이트(스키마 배포 전) OFF면 즉시 반환,
            //   실패해도 위 완료 표시는 그대로(상태 없는 계획이라 다음 동기화가 다시 시도한다).
            await syncImportedDives()
        } catch {
            // throttle 마킹 안 함 → 다음 foreground 에서 자동 재시도.
            cloudSyncStatus = Self.backgroundSyncStatus(cloudStatus(for: error), backupEnabled: CloudKitManager.shared.backupEnabled)  // v1.1.2: 일시성 분류(.offline) + 친화 메시지
            dlog("⚠️ Cloud sync 부분 실패 — throttle 미세팅, 다음 foreground 재시도: \(error.localizedDescription)")
        }
    }

    /// 복구 성공 여부를 반환해야 UI가 정확히 안내(prepareCloudSync/runManualCloudBackup 패턴과 동일).
    /// v1.2 (audit fix P2): 기존엔 Void 반환 → F2 fetch 실패로 조기 return 해도 SettingsView가 무조건 "복구 완료" 표시 + 동기화 타임스탬프 갱신.
    @discardableResult
    func restoreDiveLogsFromCloud(strategy: CloudRestoreStrategy) async -> Bool {
        guard let context = captureDataWorkContext(), cloudOwnerGateAllowsSync() else { return false }
        let baseState = currentSyncState
        // v4.0.9 (audit fix F2): fetch 에러 시 restoreDiveLogs가 nil을 반환한다.
        //   nil이면(.replace 중 네트워크/CloudKit 에러) 로컬을 절대 덮어쓰지 않고 그대로 둔다 — 데이터 유실 방지.
        guard let result = await CloudKitManager.shared.restoreDiveLogs(
            strategy: strategy,
            localLogs: baseState.logs,
            localReports: baseState.reports,
            localDeletionMarkers: baseState.logDeletionMarkers
        ) else {
            dlog("⚠️ 클라우드 복구 중단 — fetch 실패로 로컬 데이터 보존")
            // v1.1.2 (2026-06): 일시성 분류(.offline/.failed) + 친화 메시지(원시 CKError 노출 금지).
            cloudSyncStatus = cloudStatusFromLastError()
            return false
        }
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return false }
        // 리포트 삭제 툼스톤 크로스기기 동기화(prepareCloudSync와 동일) — 복구 시에도 타 기기 삭제 반영.
        // v1.2 (2026-06 audit N4): throwing + 로컬 반영 '이전'에 fetch — 실패가 []로 둔갑하면
        //   타 기기에서 삭제된 리포트가 복구 결과에 살아남아 재업로드된다. 실패 시 아무것도
        //   변형하지 않고 복구 실패로 종료(로컬 보존).
        let cloudReportMarkers: [DiveLogDeletionMarker]
        do {
            cloudReportMarkers = try await CloudKitManager.shared.fetchDiveReportDeletionMarkersThrowing()
        } catch {
            dlog("⚠️ 클라우드 복구 중단 — 리포트 마커 fetch 실패, 로컬 보존: \(error.localizedDescription)")
            // v1.1.4 (2026-07 RCA): 백업 경로와 동일 버그 — 사유 미설정 return을 분류·표면화(스키마 거부가
            //   "네트워크 확인"으로 오표시되던 것 방지). 로컬은 위 guard로 이미 보존됨.
            cloudSyncStatus = cloudStatus(for: error)
            return false
        }
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return false }
        applySyncStateAtomically(Self.reconcileSyncState(
            base: baseState,
            merged: SyncState(
                logs: result.logs,
                reports: result.reports,
                logDeletionMarkers: result.deletions,
                reportDeletionMarkers: cloudReportMarkers
            ),
            current: currentSyncState
        ))
        applyDeletionMarkersToLogs()
        applyReportDeletionMarkers()      // 복구 머지 후에도 삭제된 리포트 부활 차단
        cleanOrphanAndDuplicateReports()  // 복구 후 고아/중복 정리
        // v1.2 (audit): 복구 머지 후에도 50개 캡(L238) 재적용 — churn 방지.
        // v1.2 (2026-06 P3): 50개 캡 초과분도 삭제 툼스톤을 기록한 뒤 잘라낸다 — 안 그러면
        //   축출된 리포트가 다음 교차기기 동기에서 부활(캡 무력화·churn). prepareCloudSync(L1596) 패턴 미러.
        // v2.1: 캡은 handleNewReport와 같은 단일 규칙(다이브 날짜순, 가장 오래된 것부터 축출).
        let capped = Self.cappedReports(diveReports, cap: Self.reportCap)
        for evicted in capped.evicted {
            recordReportDeletionTombstone(for: evicted.id)
        }
        diveReports = capped.kept
        latestReport = diveReports.first
        saveLogs()
        saveReports()
        saveLogDeletionMarkers()
        let reportMarkerSnapshot = reportDeletionMarkers
        await CloudKitManager.shared.syncDiveReportDeletionMarkers(reportMarkerSnapshot)
        guard isCurrentDataWork(context) else { return false }
        // v1.2 (2026-06 정밀): 수동 복구도 선fetch+전체 머지/대체 후 saveLogs까지 완료했으므로
        //   이후 증분 업로드(saveLogs 게이트 L1384)가 안전 — prepareCloudSync가 타임아웃(L1497~)으로
        //   플래그를 못 세운 채 끝났더라도, 복구 후 저장된 신규 로그가 다음 prepareCloudSync까지
        //   업로드 보류되는 것을 막는다. runManualCloudBackup(L1808) 성공과 동일하게 게이트를 연다.
        hasPreparedCloudSync = true
        return true
    }

    /// 사용자가 명시적으로 "수동 백업" 누른 경로 — 실패 여부를 반환해야 UI가 정확히 안내.
    /// v4.0.8 (audit fix): 기존엔 non-throwing 변형으로 silent fail → SettingsView가 무조건 "백업 완료" 표시.
    /// v1.2 (2026-06 audit P1-수동백업): 업로드 '이전'에 클라우드를 병합한다.
    ///   기존: 로컬을 그대로 batchUpload(.changedKeys + fresh record = 할당 필드 전부 덮어씀) →
    ///   오래된 기기에서 누르면 타 기기의 최신 수정을 stale로 덮고, 타 기기에서 삭제된 로그를
    ///   재생성했다. 이제 prepareCloudSync와 동일하게 fullSync 병합(최신 우선) + 삭제마커 적용
    ///   후 병합 결과를 업로드한다. fetch 실패 시 업로드 차단(false) — 데이터 보존.
    @discardableResult
    func runManualCloudBackup() async -> Bool {
        guard let context = captureDataWorkContext(), cloudOwnerGateAllowsSync() else { return false }
        await CloudKitManager.shared.refreshAccountStatus()
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return false }
        guard CloudKitManager.shared.backupEnabled, CloudKitManager.shared.isICloudAvailable else {
            // v1.1.4 (2026-07 RCA): 계정/백업 미가용을 사유 없이 return하면 stale generic으로 오표시됨 → 계정 안내.
            cloudSyncStatus = .failed("cloud.error.account".localized)
            return false
        }

        // v1.2 (2026-06 점검): 자동 동기화(prepareCloudSync)와의 동시 진입 차단 — 같은 플래그를
        //   공유해 양방향 모두 막는다. 둘 다 @MainActor지만 await 지점에서 교차하면 병합 결과를
        //   서로 덮어쓸 수 있다. 진행 중이면 false(사용자는 잠시 후 재시도 — UI가 실패 안내).
        guard !isPreparingCloudSync else {
            dlog("⚠️ Manual backup 건너뜀 — 자동 동기화 진행 중, 잠시 후 재시도")
            // v1.1.4 (2026-07 RCA): 사유 미설정 return이라 동시-동기화 레이스가 "네트워크 확인" 폴백으로
            //   오표시됐다. 양성(자동 재시도됨)이므로 .offline(차분/amber)로 "진행 중, 잠시 후" 안내.
            cloudSyncStatus = .offline("cloud.msg_sync_in_progress".localized)
            return false
        }
        isPreparingCloudSync = true
        defer { isPreparingCloudSync = false }

        // 1) 선병합 — 클라우드 최신을 먼저 반영 (실패 시 업로드 자체를 중단)
        let baseState = currentSyncState
        let syncResult = await CloudKitManager.shared.fullSync(
            localLogs: baseState.logs,
            localReports: baseState.reports,
            localDeletionMarkers: baseState.logDeletionMarkers
        )
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return false }
        if syncResult.dataFetchFailed {
            dlog("⚠️ Manual backup 중단 — 클라우드 fetch 실패(병합 불가), stale 업로드 차단")
            // v1.1.2 (2026-06): 일시성 분류(.offline/.failed) + 친화 메시지.
            cloudSyncStatus = cloudStatusFromLastError()
            return false
        }
        let cloudReportMarkers: [DiveLogDeletionMarker]
        do {
            cloudReportMarkers = try await CloudKitManager.shared.fetchDiveReportDeletionMarkersThrowing()
        } catch {
            dlog("⚠️ Manual backup 중단 — 리포트 마커 fetch 실패: \(error.localizedDescription)")
            // v1.1.4 (2026-07 RCA): 이 경로가 사유 미설정 return이라, 스키마 거부(프로덕션 DiveReportDeletion
            //   미배포)가 홈/백업화면에서 "네트워크 확인" 폴백으로 오표시됐다. 실제 에러를 분류·표면화
            //   (비일시성 → 홈 RED + 백업화면에 진짜 사유). raw error 보유 → cloudStatus(for:) 사용.
            cloudSyncStatus = cloudStatus(for: error)
            return false
        }
        guard isCurrentDataWork(context), cloudOwnerGateAllowsSync() else { return false }
        applySyncStateAtomically(Self.reconcileSyncState(
            base: baseState,
            merged: SyncState(
                logs: syncResult.logs,
                reports: syncResult.reports,
                logDeletionMarkers: syncResult.deletions,
                reportDeletionMarkers: cloudReportMarkers
            ),
            current: currentSyncState
        ))
        applyDeletionMarkersToLogs()
        applyReportDeletionMarkers()
        cleanOrphanAndDuplicateReports()
        // v1.2 (2026-06 P3): 50개 캡 초과분도 삭제 툼스톤을 기록한 뒤 잘라낸다 — 안 그러면
        //   축출된 리포트가 다음 교차기기 동기에서 부활(캡 무력화·churn). prepareCloudSync(L1596) 패턴 미러.
        // v2.1: 캡은 handleNewReport와 같은 단일 규칙(다이브 날짜순, 가장 오래된 것부터 축출).
        let capped = Self.cappedReports(diveReports, cap: Self.reportCap)
        for evicted in capped.evicted {
            recordReportDeletionTombstone(for: evicted.id)
        }
        diveReports = capped.kept
        latestReport = diveReports.first
        saveLogs()
        saveReports()
        saveLogDeletionMarkers()

        // 프로필 LWW(prepareCloudSync와 동일): 클라우드가 최신이면 채택하고 재업로드 생략.
        let localProfile = UserProfile.load()
        var cloudProfileIsNewer = false
        if let cloudProfile = syncResult.profile, cloudProfile.updatedAt > localProfile.updatedAt {
            cloudProfile.save(bumpTimestamp: false)
            if let photoData = cloudProfile.cloudPhotoData {
                UserProfile.saveProfilePhoto(photoData)
            } else if !cloudProfile.cloudRecordHasPhoto {
                try? FileManager.default.removeItem(at: UserProfile.profilePhotoURL)
            }
            cloudProfileIsNewer = true
        }

        // 2) 병합 결과 업로드
        guard isCurrentDataWork(context) else { return false }
        do {
            let logUploadSnapshot = logs
            let reportUploadSnapshot = diveReports
            let logMarkerSnapshot = logDeletionMarkers
            let reportMarkerSnapshot = reportDeletionMarkers
            try await CloudKitManager.shared.batchUploadDiveLogsThrowing(logUploadSnapshot)
            guard isCurrentDataWork(context) else { return false }
            try await CloudKitManager.shared.batchUploadDiveReportsThrowing(reportUploadSnapshot)
            guard isCurrentDataWork(context) else { return false }
            // v1.1.2 (2026-06 prune): 수동 백업 경로도 정리된 툼스톤 id를 로컬에서 제거(prepareCloudSync 미러).
            let prunedLogTombstones = try await CloudKitManager.shared.syncDiveLogDeletionMarkersThrowing(logMarkerSnapshot)
            guard isCurrentDataWork(context) else { return false }
            let prunedReportTombstones = try await CloudKitManager.shared.syncDiveReportDeletionMarkersThrowing(reportMarkerSnapshot)
            guard isCurrentDataWork(context) else { return false }
            pruneLocalDeletionMarkers(logIDs: prunedLogTombstones, reportIDs: prunedReportTombstones)
            if !syncResult.profileFetchFailed && !cloudProfileIsNewer {
                try await CloudKitManager.shared.saveUserProfileThrowing(UserProfile.load())
            }
            guard isCurrentDataWork(context) else { return false }
            // v1.2 (2026-06 실사용 점검): 수동백업도 선병합+전체 업로드를 완료했으므로 이후 증분
            //   업로드(saveLogs 게이트)가 안전 — prepareCloudSync 성공과 동일하게 게이트를 연다.
            hasPreparedCloudSync = true
            return true
        } catch {
            // v1.1.2 (2026-06): 실패 사유 표면화 — 기존엔 'check your network' 일반 메시지로 가려져
            //   CloudKit 스키마 거부(미배포 필드/레코드타입) 등 진짜 원인을 진단할 수 없었다.
            //   실제 에러를 cloudSyncStatus에 실어 홈 'SYNC FAILED' 탭 + 백업 화면에서 확인 가능하게 한다.
            dlog("⚠️ Manual backup 부분 실패: \(error.localizedDescription)")
            cloudSyncStatus = cloudStatus(for: error)   // v1.1.2: 일시성 분류 + 친화 메시지
            return false
        }
    }

    /// 프로필 저장 후 CloudKit 자동 동기화 (오버레이 표시)
    func syncProfileToCloud() {
        guard let context = captureDataWorkContext(), cloudOwnerGateAllowsSync() else { return }
        profileCloudSyncTask?.cancel()
        profileCloudSyncTask = Task { [weak self] in
            guard let self, self.isCurrentDataWork(context) else { return }
            // v2.1 (2026-09-22, 전체 점검): 백업이 꺼져 있으면 saveUserProfile은 아무것도 올리지 않고, iCloud 미가용이면
            //   곧바로 실패한다 — 그때 'iCloud에 백업 중' HUD를 띄우면 거짓이다(saveLogs와 같은 판정).
            guard Self.backupHUDApplies(requested: true,
                                        backupEnabled: CloudKitManager.shared.backupEnabled,
                                        iCloudAvailable: CloudKitManager.shared.isICloudAvailable,
                                        logUploadWillRun: true) else {
                await CloudKitManager.shared.saveUserProfile(UserProfile.load())
                return
            }
            self.isCloudSyncing = true
            // v1.1.4 (2026-07 실기기): saveUserProfile은 non-throwing(fire-and-forget)이라, 내부 CloudKit
            //   저장이 계정상태 확인/네트워크 재시도로 오래 걸리거나 hang하면 아래 isCloudSyncing=false에
            //   도달하지 못해 "백업 중" 오버레이가 영구히 멈췄다(실기기 재현). saveLogs처럼 상한 캡을 둔다 —
            //   최대 6초 후 자동으로 오버레이를 숨기고(업로드는 백그라운드로 계속), 정상 완료 시엔 즉시 숨긴다.
            let cap = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard let self, self.isCurrentDataWork(context) else { return }
                self.isCloudSyncing = false
            }
            await CloudKitManager.shared.saveUserProfile(UserProfile.load())
            guard self.isCurrentDataWork(context) else { cap.cancel(); return }
            cap.cancel()
            try? await Task.sleep(nanoseconds: 300_000_000)  // 최소 표시(너무 빨리 사라지지 않게)
            self.isCloudSyncing = false
        }
    }

    func deleteDiveLogs(ids: Set<UUID>) {
        guard !ids.isEmpty, let context = captureDataWorkContext() else { return }

        let logsToDelete = logs.filter { ids.contains($0.id) }
        let reportsToDelete = logsToDelete.compactMap { report(for: $0) }
        recordDeletionTombstones(for: ids)

        logs.removeAll { ids.contains($0.id) }
        saveLogs(allowEmpty: true)  // 명시적 선택삭제 — 마지막 로그까지 지우면 빈 저장 허용

        for report in reportsToDelete {
            deleteReport(report)
        }

        let markerSnapshot = logDeletionMarkers
        Task { [weak self] in
            guard let self, self.isCurrentDataWork(context), self.cloudOwnerGateAllowsSync() else { return }
            await CloudKitManager.shared.refreshAccountStatus()
            guard self.isCurrentDataWork(context) else { return }
            guard CloudKitManager.shared.backupEnabled, CloudKitManager.shared.isICloudAvailable else { return }
            await CloudKitManager.shared.syncDiveLogDeletionMarkers(markerSnapshot)
        }

        dlog("🗑 Dive log(s) deleted: \(ids.count)")
    }

    private func recordDeletionTombstones(for ids: Set<UUID>) {
        var markerMap = Dictionary(uniqueKeysWithValues: logDeletionMarkers.map { ($0.id, $0) })
        let now = Date()
        for id in ids {
            markerMap[id] = DiveLogDeletionMarker(id: id, deletedAt: now)
        }
        logDeletionMarkers = Array(markerMap.values).sorted { $0.deletedAt > $1.deletedAt }
        saveLogDeletionMarkers()
        applyDeletionMarkersToLogs()
    }
    #else
    func prepareCloudSync() async {}
    @discardableResult func restoreDiveLogsFromCloud(strategy: CloudRestoreStrategy) async -> Bool { false }
    @discardableResult func runManualCloudBackup() async -> Bool { false }
    func deleteDiveLogs(ids: Set<UUID>) {}
    #endif

    private func applyDeletionMarkersToLogs() {
        let deletedIDs = Set(logDeletionMarkers.map(\.id))
        if !deletedIDs.isEmpty {
            logs.removeAll { deletedIDs.contains($0.id) }
        }
    }

    // MARK: - Photo Projects (DiveCore Studio)

    #if os(iOS)
    @Published var photoProjects: [PhotoProject] = []

    /// v1.2 (2026-06 실사용 점검): 기기 이전/복원 후 파일 소실로 정리된 Studio 프로젝트 수.
    /// DivePhotos/DiveVideos는 기기 백업 제외(isExcludedFromBackup) + CloudKit 미동기화라 복원 시
    /// 파일이 없을 수 있음 — 무음 삭제 대신 Studio 탭에서 1회 안내 후 0으로 리셋한다.
    @Published var studioPrunedProjectCount: Int = 0

    /// 사진 프로젝트 저장 (UserDefaults)
    func savePhotoProjects() {
        guard captureDataWorkContext() != nil else { return }
        do {
            let encoded = try JSONEncoder().encode(photoProjects)
            UserDefaults.standard.set(encoded, forKey: "photoProjects")
        } catch {
            dlog("❌ Failed to encode photoProjects: \(error)")
        }
    }

    /// 사진 프로젝트 로드
    func loadPhotoProjects() {
        guard captureDataWorkContext() != nil else { return }
        // v1.2 (2026-06 실사용 점검): 어떤 로드 경로로 끝나든 디스크의 고아 원본을 회수해
        //   메타데이터 유실 시 사진(수 GB)이 Studio에서 영구히 사라지지 않도록 한다.
        defer { recoverOrphanPhotoOriginals() }
        guard let data = UserDefaults.standard.data(forKey: "photoProjects") else {
            photoProjects = []
            return
        }
        do {
            let decoded = try JSONDecoder().decode([PhotoProject].self, from: data)
            let sanitized = sanitizePhotoProjects(decoded)
            photoProjects = sanitized
            if sanitized.count != decoded.count {
                // v1.2 (2026-06 실사용 점검): 기기 이전/복원 후 파일 소실로 정리된 수를 집계해 1회 안내
                studioPrunedProjectCount += decoded.count - sanitized.count
                savePhotoProjects()
            }
        } catch {
            // v1.2 (2026-06 실사용 점검): 블롭 전체 폐기는 모든 사진 파일을 고아로 만든다(회수 수단 없음).
            //   배열 디코드는 all-or-nothing이라 요소 1개만 깨져도 전체가 리셋되므로,
            //   ① 원본 블롭을 백업 키로 보존 ② 요소 단위 부분 디코드로 살릴 수 있는 프로젝트는 살린다.
            dlog("⚠️ Corrupted photoProjects payload, salvaging: \(error)")
            UserDefaults.standard.set(data, forKey: "photoProjectsCorruptedBackup")
            UserDefaults.standard.removeObject(forKey: "photoProjects")
            var salvaged: [PhotoProject] = []
            if let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                for element in rawArray {
                    guard let elementData = try? JSONSerialization.data(withJSONObject: element),
                          let project = try? JSONDecoder().decode(PhotoProject.self, from: elementData) else { continue }
                    salvaged.append(project)
                }
            }
            photoProjects = sanitizePhotoProjects(salvaged)
            if !photoProjects.isEmpty {
                savePhotoProjects()
            }
        }
    }

    /// 새 프로젝트 추가
    func addPhotoProject(_ project: PhotoProject) {
        guard captureDataWorkContext() != nil else { return }
        photoProjects.insert(project, at: 0) // 최신 순
        savePhotoProjects()
        dlog("📸 Photo project added: \(project.id)")
    }

    /// 프로젝트 업데이트
    func updatePhotoProject(_ project: PhotoProject) {
        guard captureDataWorkContext() != nil else { return }
        if let index = photoProjects.firstIndex(where: { $0.id == project.id }) {
            photoProjects[index] = project
            savePhotoProjects()
        }
    }

    /// 프로젝트 삭제
    func deletePhotoProject(_ project: PhotoProject) {
        guard captureDataWorkContext() != nil else { return }
        // 파일 삭제
        PhotoStorageManager.shared.deleteAllFiles(for: project)
        // DiveLog에서 photoIDs 연결 해제
        if let logID = project.linkedDiveLogID,
           let logIndex = logs.firstIndex(where: { $0.id == logID }) {
            logs[logIndex].photoIDs?.removeAll(where: { $0 == project.id })
            if logs[logIndex].photoIDs?.isEmpty == true {
                logs[logIndex].photoIDs = nil
            }
            logs[logIndex].modifiedDate = Date()   // 증분 sync/merge가 photoIDs 변경을 누락하지 않도록 bump
            saveLogs()
        }
        // 프로젝트 제거
        photoProjects.removeAll(where: { $0.id == project.id })
        savePhotoProjects()
        dlog("🗑 Photo project deleted: \(project.id)")
    }

    /// 프로젝트를 DiveLog에 연결
    func linkPhotoProject(_ projectID: UUID, toDiveLog logID: UUID) {
        guard captureDataWorkContext() != nil else { return }
        // DiveLog 업데이트
        if let logIndex = logs.firstIndex(where: { $0.id == logID }) {
            var ids = logs[logIndex].photoIDs ?? []
            if !ids.contains(projectID) {
                ids.append(projectID)
                logs[logIndex].photoIDs = ids
                logs[logIndex].modifiedDate = Date()   // 증분 sync/merge가 변경을 누락하지 않도록 bump(no-op 링크는 미bump)
            }
            saveLogs()
        }
        // 프로젝트 업데이트
        if let projIndex = photoProjects.firstIndex(where: { $0.id == projectID }) {
            photoProjects[projIndex].linkedDiveLogID = logID
            savePhotoProjects()
        }
    }

    /// DiveLog에 연결된 사진 프로젝트들 가져오기
    func photoProjects(for logID: UUID) -> [PhotoProject] {
        photoProjects.filter { $0.linkedDiveLogID == logID }
    }

    // MARK: - Video Projects (DiveCore Studio)

    @Published var videoProjects: [VideoProject] = []

    /// 비디오 프로젝트 저장 (UserDefaults)
    func saveVideoProjects() {
        guard captureDataWorkContext() != nil else { return }
        do {
            let encoded = try JSONEncoder().encode(videoProjects)
            UserDefaults.standard.set(encoded, forKey: "videoProjects")
        } catch {
            dlog("❌ Failed to encode videoProjects: \(error)")
        }
    }

    /// 비디오 프로젝트 로드
    func loadVideoProjects() {
        guard captureDataWorkContext() != nil else { return }
        // v1.2 (2026-06 실사용 점검): 사진과 동일 — 모든 로드 경로 끝에서 고아 영상 원본 회수.
        defer { recoverOrphanVideoOriginals() }
        guard let data = UserDefaults.standard.data(forKey: "videoProjects") else {
            videoProjects = []
            return
        }
        do {
            let decoded = try JSONDecoder().decode([VideoProject].self, from: data)
            let sanitized = sanitizeVideoProjects(decoded)
            videoProjects = sanitized
            if sanitized.count != decoded.count {
                // v1.2 (2026-06 실사용 점검): 영상도 동일 — 파일 소실 정리 수 집계(1회 안내용)
                studioPrunedProjectCount += decoded.count - sanitized.count
                saveVideoProjects()
            }
        } catch {
            // v1.2 (2026-06 실사용 점검): 블롭 백업 보존 + 요소 단위 부분 구제 (사진과 동일).
            dlog("⚠️ Corrupted videoProjects payload, salvaging: \(error)")
            UserDefaults.standard.set(data, forKey: "videoProjectsCorruptedBackup")
            UserDefaults.standard.removeObject(forKey: "videoProjects")
            var salvaged: [VideoProject] = []
            if let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                for element in rawArray {
                    guard let elementData = try? JSONSerialization.data(withJSONObject: element),
                          let project = try? JSONDecoder().decode(VideoProject.self, from: elementData) else { continue }
                    salvaged.append(project)
                }
            }
            videoProjects = sanitizeVideoProjects(salvaged)
            if !videoProjects.isEmpty {
                saveVideoProjects()
            }
        }
    }

    /// 새 비디오 프로젝트 추가
    func addVideoProject(_ project: VideoProject) {
        guard captureDataWorkContext() != nil else { return }
        videoProjects.insert(project, at: 0)
        saveVideoProjects()
        dlog("🎬 Video project added: \(project.id)")
    }

    /// 비디오 프로젝트 업데이트
    func updateVideoProject(_ project: VideoProject) {
        guard captureDataWorkContext() != nil else { return }
        if let index = videoProjects.firstIndex(where: { $0.id == project.id }) {
            videoProjects[index] = project
            saveVideoProjects()
        }
    }

    /// 비디오 프로젝트 삭제
    func deleteVideoProject(_ project: VideoProject) {
        guard captureDataWorkContext() != nil else { return }
        VideoStorageManager.shared.deleteAllFiles(for: project.id)
        videoProjects.removeAll(where: { $0.id == project.id })
        saveVideoProjects()
        dlog("🗑 Video project deleted: \(project.id)")
    }

    // MARK: - Studio Orphan Recovery

    /// v1.2 (2026-06 실사용 점검): 메타데이터(UserDefaults)에 참조되지 않는 원본 사진 파일을 '복구 프로젝트'로 재등록.
    ///   디코드 실패 리셋 등으로 메타데이터가 유실돼도 Documents/DivePhotos의 사진이 어떤 UI에서도
    ///   보이지 않는 고아로 영구 잔존하지 않도록 한다. 파일 삭제는 일절 하지 않음(보수적).
    ///   파일명 규약: 원본 \(id).jpg / 편집 \(id)_edited.jpg / 썸네일 \(id)_thumb.jpg (id == 프로젝트 UUID).
    private func recoverOrphanPhotoOriginals() {
        let referenced = Set(photoProjects.map(\.originalImageID))
        let orphans = PhotoStorageManager.shared.allOriginalFilenames()
            .filter { $0.hasSuffix(".jpg") && !referenced.contains($0) }
        guard !orphans.isEmpty else { return }
        for filename in orphans {
            let stem = String(filename.dropLast(4))  // ".jpg" 제거
            let id = UUID(uuidString: stem) ?? UUID()
            var project = PhotoProject(id: id, originalImageID: filename)
            let thumb = "\(id.uuidString)_thumb.jpg"
            if PhotoStorageManager.shared.thumbnailExists(filename: thumb) {
                project.thumbnailID = thumb
            }
            let edited = "\(id.uuidString)_edited.jpg"
            if PhotoStorageManager.shared.editedExists(filename: edited) {
                project.editedImageID = edited
            }
            // 다이브 로그의 photoIDs가 이 프로젝트 ID를 기억하고 있으면 로그 링크도 복원
            if let linkedLog = logs.first(where: { $0.photoIDs?.contains(id) == true }) {
                project.linkedDiveLogID = linkedLog.id
            }
            photoProjects.append(project)
        }
        photoProjects.sort { $0.modifiedDate > $1.modifiedDate }
        savePhotoProjects()
        dlog("🧹 Studio: \(orphans.count)개 고아 사진 원본을 프로젝트로 복구")
    }

    /// v1.2 (2026-06 실사용 점검): 고아 영상 원본 재등록 (사진과 동일한 회수 로직).
    ///   파일명 규약: 원본 \(id)_original.mp4 / 처리본 \(id)_processed.mp4 / 썸네일 \(id)_thumb.jpg.
    private func recoverOrphanVideoOriginals() {
        let referenced = Set(videoProjects.map(\.originalVideoURL))
        let orphans = VideoStorageManager.shared.allOriginalFilenames()
            .filter { $0.hasSuffix("_original.mp4") && !referenced.contains($0) }
        guard !orphans.isEmpty else { return }
        for filename in orphans {
            let stem = String(filename.dropLast("_original.mp4".count))
            let id = UUID(uuidString: stem) ?? UUID()
            var project = VideoProject(id: id, originalVideoURL: filename)
            let thumb = "\(id.uuidString)_thumb.jpg"
            if VideoStorageManager.shared.thumbnailExists(filename: thumb) {
                project.thumbnailID = thumb
            }
            let processed = "\(id.uuidString)_processed.mp4"
            if VideoStorageManager.shared.processedExists(filename: processed) {
                project.editedVideoURL = processed
                project.processingStatus = .completed
            }
            videoProjects.append(project)
        }
        videoProjects.sort { $0.modifiedDate > $1.modifiedDate }
        saveVideoProjects()
        dlog("🧹 Studio: \(orphans.count)개 고아 영상 원본을 프로젝트로 복구")
    }

    // MARK: - Studio Project Sanitizer

    private func sanitizePhotoProjects(_ projects: [PhotoProject]) -> [PhotoProject] {
        var out: [PhotoProject] = []
        for var p in projects {
            guard PhotoStorageManager.shared.originalExists(filename: p.originalImageID) else {
                continue
            }
            if let edited = p.editedImageID, !PhotoStorageManager.shared.editedExists(filename: edited) {
                p.editedImageID = nil
            }
            if let thumb = p.thumbnailID, !PhotoStorageManager.shared.thumbnailExists(filename: thumb) {
                p.thumbnailID = nil
            }
            out.append(p)
        }
        return out.sorted { $0.modifiedDate > $1.modifiedDate }
    }

    private func sanitizeVideoProjects(_ projects: [VideoProject]) -> [VideoProject] {
        guard let context = captureDataWorkContext() else { return [] }
        var out: [VideoProject] = []
        for var p in projects {
            guard VideoStorageManager.shared.originalExists(filename: p.originalVideoURL) else {
                continue
            }
            if let edited = p.editedVideoURL, !VideoStorageManager.shared.processedExists(filename: edited) {
                p.editedVideoURL = nil
                if p.processingStatus == .completed {
                    p.processingStatus = .idle
                }
            }
            // v2.0 (2026-09, 전체 감사): 진행 중 상태(.exporting/.processing)는 **프로세스가 살아 있을 때만**
            //   의미가 있다. 그런데 VideoEditorView의 .onDisappear가 persistEdits로 그 상태를 그대로
            //   UserDefaults에 영속하고, 이 정리 함수는 .completed만 되돌렸다.
            //   (v2.1 2026-09-22: 이제 VideoExportKeepAlive가 내보내기 중 자동 잠금을 끄고 백그라운드 진입 시 정직하게
            //   취소한다. 그래도 프로세스가 죽으면—jetsam·강제 종료—완료 콜백은 실행되지 않으므로 이 정리는 계속 필요하다.)
            //   긴 인코딩 중 프로세스가 사라지면 완료 콜백이 실행되지 않는다 —
            //   그러면 스튜디오 목록의 상태 배지가 실제 진행과 무관한 **무한 스피너로 영원히 남는다.**
            //   앱을 새로 띄운 시점에 '진행 중'인 인코딩은 존재할 수 없으므로 idle로 되돌린다.
            if p.processingStatus == .exporting || p.processingStatus == .processing
                || p.processingStatus == .importing {
                p.processingStatus = .idle
            }
            if let thumb = p.thumbnailID, !VideoStorageManager.shared.thumbnailExists(filename: thumb),
               let src = VideoStorageManager.shared.originalVideoURL(filename: p.originalVideoURL) {
                // iOS 18: generateThumbnail이 async(copyCGImage deprecated)로 전환됨 → 누락 썸네일
                //   복구는 동기 로드 경로를 막지 않도록 백그라운드에서 재생성 후 프로젝트만 갱신.
                p.thumbnailID = nil
                let projectID = p.id
                Task.detached(priority: .utility) { [weak self] in
                    let regenerated = await VideoStorageManager.shared.generateThumbnail(from: src, id: projectID)
                    guard let regenerated else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.isCurrentDataWork(context) else { return }
                        if let idx = self.videoProjects.firstIndex(where: { $0.id == projectID }) {
                            self.videoProjects[idx].thumbnailID = regenerated
                            self.saveVideoProjects()
                        }
                    }
                }
            }
            out.append(p)
        }
        return out.sorted { $0.modifiedDate > $1.modifiedDate }
    }

    #else
    func loadPhotoProjects() {} // watchOS stub
    func loadVideoProjects() {} // watchOS stub
    #endif
}

/// v1.1.6: 배열 요소 단위 디코드 래퍼 — 한 레코드가 손상돼도 나머지는 보존(로그북 전체 유실 방지).
private struct FailableDecodable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? decoder.singleValueContainer().decode(T.self)
    }
}
#endif
