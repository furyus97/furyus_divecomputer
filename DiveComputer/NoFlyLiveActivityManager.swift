//
//  NoFlyLiveActivityManager.swift
//  DiveComputer
//
//  비행금지 시간 Live Activity / Dynamic Island 관리자
//  다이빙 종료 후 비행금지 카운트다운을 Dynamic Island + Lock Screen에 실시간 표시
//
//  ━━━ 아키텍처 ━━━
//  - 핵심 원칙: "종료 시각(endDate)" 기반 계산 — Timer 기반 감소 방식 금지
//  - remaining = max(0, endDate.timeIntervalSinceNow) 으로 항상 현재 시각 기준 계산
//  - 인앱 UI: 1초 단위 @Published 업데이트 (displayLink 역할)
//  - Live Activity: Text(date, style: .timer) 시스템 자동 카운트다운 (초 단위 정확)
//  - Progress bar: 60초마다 activity 업데이트 (시스템 제한 고려)
//  - Background: Timer 사용 금지 — Live Activity의 시스템 카운트다운만 작동
//  - v1.2 (2026-06 실사용 잔여): Live Activity는 시스템 캡(활성 8h / 잠금화면 12h)으로 밤사이
//    소멸 가능 → noFlyUntil 시각 로컬 알림 1건(provisional, 조용한 권한) + 재실행/포그라운드 시
//    활동이 캡으로 끝났으면 남은 시간 기준 재요청으로 보완
//

import Foundation
import ActivityKit
import Combine
import UserNotifications

#if os(iOS)

/// 비행금지 시간 Live Activity를 관리하는 싱글톤
///
/// **사용법:**
/// - `startNoFlyActivity(...)`: 다이빙 종료 시 호출
/// - `isActive` / `noFlyEndDate` / `remainingSeconds`: UI 바인딩용
/// - `refreshOnForeground()`: scenePhase == .active 시 호출
/// - `checkExistingActivities()`: 앱 launch 시 호출
final class NoFlyLiveActivityManager: ObservableObject {

    static let shared = NoFlyLiveActivityManager()

    // MARK: - Published State (인앱 UI 바인딩용)

    /// 비행금지 활성 여부
    @Published var isActive: Bool = false

    /// 비행금지 종료 시각 (Single Source of Truth)
    @Published var noFlyEndDate: Date? = nil

    /// 남은 시간 (초) — 매초 자동 갱신 (endDate 기반 계산)
    /// UI에서 이 값만 관찰하면 됨
    @Published var remainingSeconds: Int = 0

    /// 비행금지 전체 시간 (초) — progress bar 계산용
    @Published var totalNoFlySeconds: Int = 0

    // MARK: - Private

    private var currentActivity: Activity<NoFlyActivityAttributes>?
    private var displayTimer: Timer?          // 인앱 1초 UI 갱신 타이머
    private var activityUpdateTimer: Timer?   // Live Activity 60초 갱신 타이머
    /// 알림 권한 요청/add가 계정 삭제·새 다이브 뒤 늦게 완료돼 이전 알림을 되살리지 못하게 하는 generation.
    private var notificationScheduleGeneration: UInt64 = 0

    // UserDefaults keys (앱 재시작 시 복원용)
    private let kNoFlyEndDate = "NoFlyLiveActivity_EndDate"
    private let kNoFlyMaxDepth = "NoFlyLiveActivity_MaxDepth"
    private let kNoFlyDuration = "NoFlyLiveActivity_Duration"
    private let kNoFlyHours = "NoFlyLiveActivity_Hours"
    private let kNoFlyTotalSeconds = "NoFlyLiveActivity_TotalSeconds"

    private init() {}

    /// 양수 구간은 올림해 0.x초가 남았는데 0초/만료로 보이는 것을 막는다.
    /// nil은 실제 종료시각 도달(또는 경과)을 뜻한다.
    nonisolated static func displayRemainingSeconds(until endDate: Date, now: Date = Date()) -> Int? {
        let interval = endDate.timeIntervalSince(now)
        guard interval > 0 else { return nil }
        return max(1, Int(ceil(interval)))
    }

    // MARK: - Start Live Activity

    /// 다이빙 종료 후 비행금지 Live Activity 시작
    /// - Parameter originalTotalSec: 게이지 분모로 쓸 '원래' 비행금지 총 시간(초).
    ///   v1.1.2 (2026-06): 신규 시작 시엔 nil → 현재 남은 시간을 분모로 사용(기존 동작 유지).
    ///   앱 재시작 중간 복원(restoreFromPersistedData) 시엔 persist된 원래 총 시간을 넘겨
    ///   불변 attributes.totalSeconds(위젯 게이지 분모)가 남은 시간으로 줄어들지 않게 한다.
    func startNoFlyActivity(maxDepth: Double, diveDuration: Int, noFlyUntil: Date, originalTotalSec: Int? = nil) {
        // v1.1.4 (2026-07, 델타 감사 HIGH): 단조(monotonic) 가드 — 영속된 종료시각이 아직 미래이고 들어온
        //   값보다 2초 초과로 늦으면 전체 스킵. 워치는 로그를 최대 3채널(sendMessage/transferFile/
        //   transferUserInfo)로 보내므로 반복 다이브에서 '이전 다이브'의 지연 도착(배 위 무선 지연으로 큐잉된
        //   transferFile 등)이 더 짧은 noFlyUntil을 들고 올 수 있다 — 그대로 받으면 카운트다운/영속/해제
        //   알림이 전부 일찍 짧아진다(노플라이 과소보고 방향). 엔진 자체가 단조(기존보다 긴 값 유지)이므로
        //   표시층도 동일 규칙: 항상 더 늦은 종료시각이 승리.
        let persistedMonotonicTs = UserDefaults.standard.double(forKey: kNoFlyEndDate)
        if persistedMonotonicTs > 0 {
            let persistedEnd = Date(timeIntervalSince1970: persistedMonotonicTs)
            if persistedEnd.timeIntervalSinceNow > 0,
               persistedEnd.timeIntervalSince(noFlyUntil) > 2 {
                dlog("⏭️ Older/shorter no-fly payload ignored (incoming \(noFlyUntil) < persisted \(persistedEnd)) — keeping the longer countdown")
                return
            }
        }

        // v1.1.7 (2차 감사): 프로세스 메모리(currentActivity)가 아니라 '시스템에 살아 있는 활동'을 먼저 본다 —
        //   백그라운드 실행/재실행 후 두 번째 채널로 같은 다이브가 도착하면 currentActivity가 nil이라
        //   같은 비행금지에 대한 Live Activity가 잠금화면에 두 개 표시될 수 있었다(cleanupStaleActivities는
        //   '이미 만료된' 활동만 정리해 이 중복을 잡지 못한다). 같은 종료시각(±2s)의 활성 활동이 있으면
        //   그 참조를 채택하고 재시작하지 않는다.
        if currentActivity == nil,
           let existing = Activity<NoFlyActivityAttributes>.activities.first(where: {
               $0.activityState == .active
               && abs($0.content.state.noFlyEndDate.timeIntervalSince(noFlyUntil)) < 2
           }) {
            currentActivity = existing
            isActive = true
            noFlyEndDate = noFlyUntil
            ensureNoFlyClearNotificationScheduled(noFlyUntil: noFlyUntil)
            startActivityUpdateTimer(noFlyUntil: noFlyUntil)
            dlog("✈️ Adopted existing system Live Activity for this dive — no duplicate started")
            return
        }

        // 이미 활성화된 활동이 있으면 종료 후 새로 시작
        if currentActivity != nil {
            // v1.1.2 (2026-06 audit P2): idempotent — 같은 다이브(noFlyUntil)에 대해 이미 활동 중이면
            //   재시작하지 않는다. 다이브 로그가 sendMessage + transferUserInfo 두 경로로 도착하거나
            //   재전송되면 다이브당 2~3회 end+restart 되어 ActivityKit churn(Dynamic Island 깜빡임)이
            //   생겼다. 영속된 종료시각과 ±2s 내로 같으면 스킵, 다른 다이브일 때만 교체.
            // v1.1.4 (2026-07, 실사용 감사 HIGH): 이 가드는 dead code였다 — persistNoFlyData는
            //   timeIntervalSince1970(Double)로 저장(L623)하는데 여기선 `as? Date`로 읽어 항상 nil →
            //   워치가 로그를 2~3채널(sendMessage/transferFile/transferUserInfo)로 보내는 설계상 다이브당
            //   매번 end+restart churn이 발생했고, 백그라운드 도착 중복은 end만 성공하고 재시작이 실패해
            //   잠금화면 노플라이 카운트다운이 조용히 사라질 수 있었다. 복원 코드(restoreFromPersistedData,
            //   L642)와 동일하게 Double로 읽는다.
            let persistedTs = UserDefaults.standard.double(forKey: kNoFlyEndDate)
            // v1.1.4 (2026-07, 리뷰 P3): 같은 noFlyUntil이어도 activityState == .active일 때만 스킵 —
            //   시스템 캡(8h/12h) 등으로 활동이 이미 죽었는데 참조만 남은 경우, 스킵하면 포그라운드
            //   refresh 전까지 잠금화면 카운트다운이 재요청되지 않았다. 죽은 활동이면 아래 정리+재시작.
            if persistedTs > 0,
               abs(Date(timeIntervalSince1970: persistedTs).timeIntervalSince(noFlyUntil)) < 2,
               currentActivity?.activityState == .active {
                // 최초 알림 add가 일시 실패/앱 종료로 유실됐더라도 중복 로그 도착이 백업 알림을 복구한다.
                ensureNoFlyClearNotificationScheduled(noFlyUntil: noFlyUntil)
                dlog("✈️ No-fly Live Activity already active for this dive — skip restart")
                return
            }
            endActivityImmediately()
        }

        // 반복 다이브가 제한 종료시각을 E1→E2로 연장하면, E2 알림 add가 실패하거나 앱이
        // 직후 suspend돼도 E1의 "비행 가능" 알림이 먼저 울려서는 안 된다. 현재/영속 E1의
        // 정확한 ID는 새 비동기 예약보다 먼저 동기적으로 제거한다.
        let previousNotificationEnd: Date? = {
            if let current = noFlyEndDate { return current }
            return persistedMonotonicTs > 0 ? Date(timeIntervalSince1970: persistedMonotonicTs) : nil
        }()
        invalidateSupersededClearNotification(
            previousEndDate: previousNotificationEnd,
            replacingWith: noFlyUntil
        )

        // 기존 모든 활동 정리 (중복 방지)
        // v2.0 (감사): 만료분뿐 아니라 **다른 종료시각의 활성 활동**도 함께 종료한다 — 앱이 종료된
        //   상태에서 반복 다이빙이 도착하면 currentActivity가 nil이라 위 endActivityImmediately()가
        //   실행되지 않아, 이전 다이브의 더 짧은 카드가 새 카드와 나란히 남았다.
        cleanupStaleActivities(supersededBy: noFlyUntil)

        // 현재 남은 시간 (카운트다운/초기 ContentState용)
        guard let totalSeconds = Self.displayRemainingSeconds(until: noFlyUntil) else {
            dlog("⚠️ No-fly time already expired")
            return
        }

        // v1.1.2 (2026-06): 게이지 분모는 '원래 총 시간'. 복원 시 originalTotalSec(>0)를 우선,
        //   신규 시작이면 현재 남은 시간을 그대로 분모로 사용해 기존 동작과 동일하게 유지.
        let effectiveTotal = (originalTotalSec ?? 0) > 0 ? originalTotalSec! : totalSeconds

        let noFlyHours = Int(ceil(Double(effectiveTotal) / 3600.0))

        // UserDefaults에 저장 (앱 재시작 시 복원용)
        persistNoFlyData(
            endDate: noFlyUntil,
            maxDepth: maxDepth,
            diveDuration: diveDuration,
            noFlyHours: noFlyHours,
            totalSeconds: effectiveTotal
        )

        // ── 인앱 상태 설정 (endDate 기반) ──
        noFlyEndDate = noFlyUntil
        remainingSeconds = totalSeconds
        // v1.1.2 (2026-06): 인앱 게이지 분모도 원래 총 시간(effectiveTotal)으로 — 복원 시 줄어들지 않게
        totalNoFlySeconds = effectiveTotal
        isActive = true

        // ── 인앱 1초 타이머 시작 ──
        startDisplayTimer()

        // v1.2 (2026-06 실사용 잔여): 시스템 캡(8h/12h)으로 Live Activity가 밤사이 소멸해도
        //   비행 가능 시각을 놓치지 않도록 noFlyUntil 시각에 로컬 알림 1건 예약(동일 ID = 기존 예약 교체).
        //   provisional 권한 — 요청 UI 없는 조용한 알림, 사용자가 거부한 상태여도 무해(미전달).
        //   Live Activity 토글/areActivitiesEnabled와 무관하게 안전 백업 채널로 항상 예약.
        scheduleNoFlyClearNotification(noFlyUntil: noFlyUntil)

        // v1.2 (audit4): Live Activity 토글은 Dynamic Island/잠금화면 활동만 끈다.
        //   인앱 No-Fly 안전 카드(홈, ImprovedHomeView)는 토글과 무관하게 항상 표시되어야 하므로
        //   위의 persist/상태/타이머 설정은 이미 끝낸 뒤 이 지점에서만 ActivityKit 요청을 건너뛴다.
        //   (이전: 함수 최상단 early-return → persist/인앱 상태까지 모두 누락되어 안전카드가 사라짐)
        if let data = UserDefaults.standard.data(forKey: "appSettings"),
           let s = try? JSONDecoder().decode(AppSettings.self, from: data),
           s.enableLiveActivity == false {
            dlog("ℹ️ Live Activity disabled by user — in-app No-Fly countdown only (Dynamic Island/lock-screen skipped)")
            return
        }

        // ── Live Activity 시작 ──
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            dlog("⚠️ Live Activities are not enabled — in-app countdown only")
            return
        }

        // v1.1.2 (2026-06): 불변 attributes.totalSeconds = 원래 총 시간(위젯 게이지 분모).
        //   초기 ContentState.remainingSeconds는 '현재 남은 시간'이라 복원 직후 게이지가 올바른 진행률을 표시.
        // v1.1.4 (2026-06 정밀): 위젯이 표시할 깊이 단위 결정 — appSettings.depthUnit이 .feet면 임페리얼.
        //   위젯 익스텐션은 별도 프로세스라 AppSettings에 직접 접근 불가 → attributes로 단위를 전달해야
        //   피트 사용자에게 'm' 대신 'ft'를 표시한다(기존: maxDepth를 무조건 "m"로 렌더).
        let isImperial: Bool = {
            if let data = UserDefaults.standard.data(forKey: "appSettings"),
               let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
                return s.depthUnit == .feet
            }
            return false
        }()

        let attributes = NoFlyActivityAttributes(
            maxDepth: maxDepth,
            diveDuration: diveDuration,
            noFlyHours: noFlyHours,
            totalSeconds: effectiveTotal,
            isImperial: isImperial
        )

        let initialState = NoFlyActivityAttributes.ContentState(
            remainingSeconds: totalSeconds,
            noFlyEndDate: noFlyUntil
        )

        let content = ActivityContent(state: initialState, staleDate: noFlyUntil)

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            currentActivity = activity
            dlog("✅ No-fly Live Activity started: \(activity.id), until \(noFlyUntil)")

            // Live Activity 주기적 업데이트 시작 (progress bar 갱신용, 60초 간격)
            startActivityUpdateTimer(noFlyUntil: noFlyUntil)
        } catch {
            dlog("❌ Failed to start Live Activity: \(error)")
        }
    }

    // MARK: - Display Timer (인앱 1초 갱신)

    /// 인앱 UI를 위한 1초 타이머
    /// remainingSeconds를 매초 endDate 기반으로 재계산
    private func startDisplayTimer() {
        displayTimer?.invalidate()

        // 즉시 1회 갱신
        recalculateRemaining()

        displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.recalculateRemaining()
            }
        }

        if let timer = displayTimer {
            RunLoop.current.add(timer, forMode: .common)
        }
    }

    /// endDate 기반으로 남은 시간 재계산 (Single Source of Truth)
    private func recalculateRemaining() {
        guard let endDate = noFlyEndDate else {
            remainingSeconds = 0
            if isActive { endActivity() }
            return
        }

        guard let remaining = Self.displayRemainingSeconds(until: endDate) else {
            remainingSeconds = 0
            endActivity(cancelClearNotification: false)
            return
        }
        remainingSeconds = remaining
    }

    private func stopDisplayTimer() {
        displayTimer?.invalidate()
        displayTimer = nil
    }

    // MARK: - Activity Update Timer (Live Activity 갱신)

    /// Live Activity의 progress bar를 60초마다 업데이트
    /// (Text(.timer) 카운트다운은 시스템이 자동 처리하므로 빈번할 필요 없음)
    private func startActivityUpdateTimer(noFlyUntil: Date) {
        activityUpdateTimer?.invalidate()

        activityUpdateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            let remaining = noFlyUntil.timeIntervalSinceNow
            if remaining <= 0 {
                self?.endActivity(cancelClearNotification: false)
            } else {
                self?.updateActivityContent(noFlyUntil: noFlyUntil)
            }
        }

        if let timer = activityUpdateTimer {
            RunLoop.current.add(timer, forMode: .common)
        }
    }

    private func stopActivityUpdateTimer() {
        activityUpdateTimer?.invalidate()
        activityUpdateTimer = nil
    }

    /// Live Activity 내용 업데이트 (progress bar용)
    private func updateActivityContent(noFlyUntil: Date) {
        guard let activity = currentActivity else { return }

        guard let remaining = Self.displayRemainingSeconds(until: noFlyUntil) else {
            endActivity(cancelClearNotification: false)
            return
        }

        let updatedState = NoFlyActivityAttributes.ContentState(
            remainingSeconds: remaining,
            noFlyEndDate: noFlyUntil
        )

        let content = ActivityContent(state: updatedState, staleDate: noFlyUntil)

        Task {
            await activity.update(content)
        }
    }

    // MARK: - End

    /// Live Activity 종료. 자연 만료는 해제 알림이 시스템에 전달될 기회를 보존하고,
    /// 사용자/테스트의 명시적 종료만 예약 알림을 취소한다.
    /// 재진입 안전: isActive == false이면 즉시 반환 (타이머 콜백 중복 호출 방어)
    func endActivity(cancelClearNotification: Bool = true) {
        guard isActive else { return }

        stopDisplayTimer()
        stopActivityUpdateTimer()
        if cancelClearNotification {
            cancelNoFlyClearNotification()
        }

        if let activity = currentActivity {
            let finalState = NoFlyActivityAttributes.ContentState(
                remainingSeconds: 0,
                noFlyEndDate: Date()
            )
            // v1.1.5 (2026-07): staleDate=nil이면 종료 후 최대 4시간 잔존하는 카드(dismissalPolicy .default)의
            //   context.isStale이 false로 남아, 위젯이 '비행 가능(FLY OK)' 대신 amber "0:00 / 비행 안전까지"를
            //   보여줬다(백그라운드 만료 경로의 FLY OK와 상반). 과거 staleDate로 즉시 stale 처리해 해제 상태를 신호한다.
            //   자연 만료와 DEBUG 명시 종료 모두 활동 자체는 해제 상태로 끝낸다. 둘의 차이는 위
            //   cancelClearNotification 플래그로 백업 알림을 보존/취소하는 데만 둔다.
            let content = ActivityContent(state: finalState, staleDate: Date())

            Task {
                await activity.end(content, dismissalPolicy: .default)
                dlog("✅ No-fly Live Activity ended")
            }
        }

        currentActivity = nil
        isActive = false
        noFlyEndDate = nil
        remainingSeconds = 0
        totalNoFlySeconds = 0
        clearPersistedData()
    }

    /// v1.1.2 (2026-06) liveactivity-toggle-safety: 설정의 'Live Activity' 토글 OFF 전용 —
    /// Dynamic Island/잠금화면 위젯(ActivityKit 활동)만 종료한다.
    /// endActivity()와 달리 백업 로컬 알림을 취소하지 않고, 인앱 No-Fly 안전 카드 상태
    /// (isActive/noFlyEndDate/remainingSeconds/totalNoFlySeconds)·1초 displayTimer·영속 데이터를 모두 보존한다.
    /// → 위젯을 꺼도 카드 카운트다운과 비행금지 해제 알림은 전체 기간 유지(안전 리마인더 약화 방지).
    /// 자연 만료 시엔 displayTimer의 recalculateRemaining()가 endActivity()를 호출해 정상 정리된다.
    func endLiveActivityOnly() {
        // 60초 위젯 갱신 타이머만 중지(인앱 1초 displayTimer는 유지 — 카드가 계속 카운트다운).
        stopActivityUpdateTimer()

        if let activity = currentActivity {
            let finalState = NoFlyActivityAttributes.ContentState(
                remainingSeconds: 0,
                noFlyEndDate: Date()
            )
            let content = ActivityContent(state: finalState, staleDate: nil)

            Task {
                await activity.end(content, dismissalPolicy: .immediate)
                dlog("\u{2705} No-fly Live Activity widget ended (in-app card + backup notification kept)")
            }
        }

        // ActivityKit 활동만 해제 — 카드/알림/영속 데이터는 손대지 않는다.
        currentActivity = nil
    }

    /// v1.1.2 (2026-06) liveactivity-toggle-safety: 설정의 'Live Activity' 토글 ON 전용 —
    /// 비행금지 기간이 아직 살아있으면(인앱 상태 기준) Dynamic Island/잠금화면 위젯만 재시작한다.
    /// 백업 알림은 이미 예약돼 있으므로 재예약하지 않는다(중복 방지). 카드 상태·displayTimer도 건드리지 않는다.
    func restartLiveActivityIfNeeded() {
        // 진행 중 No-Fly 가 없으면 할 일 없음.
        guard isActive, let endDate = noFlyEndDate else { return }
        let remaining = endDate.timeIntervalSinceNow
        guard remaining > 1 else { return }

        // 이미 위젯이 떠 있으면 중복 요청 방지.
        guard currentActivity == nil else { return }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            dlog("\u{2139}\u{FE0F} Live Activities not enabled — in-app No-Fly card continues, widget skipped")
            return
        }

        // 잠금화면/Dynamic Island에 남아있을 수 있는 기존(만료) 활동 정리 후 새로 요청.
        cleanupStaleActivities()

        let defaults = UserDefaults.standard
        let maxDepth = defaults.double(forKey: kNoFlyMaxDepth)
        let diveDuration = defaults.integer(forKey: kNoFlyDuration)
        let savedHours = defaults.integer(forKey: kNoFlyHours)
        let savedTotal = defaults.integer(forKey: kNoFlyTotalSeconds)

        let totalSeconds = savedTotal > 0 ? savedTotal : max(1, Int(remaining))
        let noFlyHours = savedHours > 0 ? savedHours : Int(ceil(Double(totalSeconds) / 3600.0))

        // v1.1.4 (2026-07, 리뷰 P3): 최초 시작(startNoFlyActivity)과 동일하게 깊이 단위를 전달 —
        //   이 재시작 경로(토글 재활성/포그라운드 재요청)만 isImperial이 빠져 있어, 위젯이 nil 폴백으로
        //   미터를 표시해 피트 사용자에게 MAX DEPTH가 잘못 보였다.
        let isImperial: Bool = {
            if let data = UserDefaults.standard.data(forKey: "appSettings"),
               let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
                return s.depthUnit == .feet
            }
            return false
        }()

        let attributes = NoFlyActivityAttributes(
            maxDepth: maxDepth > 0 ? maxDepth : 30.0,
            diveDuration: diveDuration > 0 ? diveDuration : 1800,
            noFlyHours: noFlyHours,
            totalSeconds: totalSeconds,
            isImperial: isImperial
        )

        let initialState = NoFlyActivityAttributes.ContentState(
            remainingSeconds: Self.displayRemainingSeconds(until: endDate) ?? 0,
            noFlyEndDate: endDate
        )

        let content = ActivityContent(state: initialState, staleDate: endDate)

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            currentActivity = activity
            startActivityUpdateTimer(noFlyUntil: endDate)
            dlog("\u{2705} No-fly Live Activity widget restarted: \(activity.id), until \(endDate)")
        } catch {
            dlog("\u{274C} Failed to restart Live Activity widget: \(error)")
        }
    }

    /// 즉시 종료 (새 활동 시작 전 기존 것 제거)
    private func endActivityImmediately() {
        stopDisplayTimer()
        stopActivityUpdateTimer()

        guard let activity = currentActivity else { return }

        let finalState = NoFlyActivityAttributes.ContentState(
            remainingSeconds: 0,
            noFlyEndDate: Date()
        )

        Task {
            await activity.end(
                ActivityContent(state: finalState, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }

        currentActivity = nil
        isActive = false
    }

    /// 계정 삭제용 — 실행 중 활동 즉시 종료 + 시스템에 남은 모든 활동 정리 + 영속 데이터 제거 (개인정보·GDPR).
    /// endActivity()의 `guard isActive` 조기반환에 의존하지 않고 무조건 클린업한다.
    func clearAllForAccountDeletion() {
        stopDisplayTimer()
        stopActivityUpdateTimer()
        // v1.2: 예약·전달된 비행금지 해제 알림도 모두 제거 (개인정보·GDPR)
        cancelNoFlyClearNotification(alsoDelivered: true)
        // 시스템에 등록된 모든 No-Fly 활동 종료(잠금화면/Dynamic Island 잔존 방지)
        for activity in Activity<NoFlyActivityAttributes>.activities {
            Task {
                let finalState = NoFlyActivityAttributes.ContentState(remainingSeconds: 0, noFlyEndDate: Date())
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            }
        }
        currentActivity = nil
        isActive = false
        noFlyEndDate = nil
        remainingSeconds = 0
        totalNoFlySeconds = 0
        clearPersistedData()
        dlog("🗑️ No-Fly Live Activity cleared for account deletion")
    }

    // MARK: - Local Notification (시스템 캡 보완, v1.2)

    /// 비행금지 해제 알림 identifier prefix. 종료시각을 suffix로 둬 비동기 add가 역순 완료돼도
    /// 오래된 Task가 더 최신 알림을 덮거나 제거하지 못하게 한다(legacy 고정 ID도 prefix에 포함).
    nonisolated private static let noFlyClearNotificationIDPrefix = "NoFlyClearNotification"

    nonisolated private static func noFlyClearNotificationID(for endDate: Date) -> String {
        let milliseconds = Int64((endDate.timeIntervalSince1970 * 1_000).rounded())
        return "\(noFlyClearNotificationIDPrefix).\(milliseconds)"
    }

    /// 더 늦은 No-Fly 종료시각을 수락하는 순간 이전의 조기-clear 알림을 제거한다.
    /// async 전체 열거는 add 성공 후의 보조 정리이고, 안전 경계는 이 정확-ID 동기 제거다.
    private func invalidateSupersededClearNotification(previousEndDate: Date?, replacingWith newEndDate: Date) {
        guard let previousEndDate, newEndDate.timeIntervalSince(previousEndDate) > 2 else { return }
        notificationScheduleGeneration &+= 1
        let ids = [
            Self.noFlyClearNotificationIDPrefix, // legacy fixed identifier
            Self.noFlyClearNotificationID(for: previousEndDate)
        ]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        dlog("♻️ Superseded no-fly clear notification removed before extension")
    }

    /// noFlyUntil 시각에 '비행금지 해제 — 비행 가능' 로컬 알림 1건 예약.
    /// Live Activity가 시스템 캡(활성 8h/잠금화면 12h)으로 밤사이 소멸해도 이 알림은 시스템이 보장 전달.
    /// - provisional 권한: 요청 다이얼로그 없이 조용히 알림센터로만 전달. 거부 상태면 granted=false로 무해 종료.
    /// - 트리거: UNTimeIntervalNotificationTrigger(절대 경과 시간) — 시간대 변경에도 noFlyUntil보다 일찍 울리지 않음(보수적).
    private func scheduleNoFlyClearNotification(noFlyUntil: Date) {
        guard noFlyUntil.timeIntervalSinceNow > 1 else { return }

        notificationScheduleGeneration &+= 1
        let generation = notificationScheduleGeneration
        let requestID = Self.noFlyClearNotificationID(for: noFlyUntil)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let center = UNUserNotificationCenter.current()
            // 조용한 권한 요청 — .provisional 포함 시 시스템 프롬프트 없음
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .provisional])) ?? false
            guard granted else {
                dlog("ℹ️ Notification permission unavailable — no-fly clear notification skipped")
                return
            }

            // 권한 sheet/시스템 응답을 기다리는 동안 계정 삭제·수동 종료·더 최신 다이브가
            // 발생했으면 이전 Task가 새 상태 위에 알림을 재등록하지 못하게 한다.
            guard self.notificationScheduleGeneration == generation,
                  self.isActive,
                  self.noFlyEndDate == noFlyUntil else {
                dlog("ℹ️ Stale no-fly notification scheduling task discarded")
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "nofly.notification.clear_title".localized
            content.body = "nofly.notification.clear_body".localized
            content.sound = .default

            // add 시점에 남은 시간 재계산 — 지연돼도 noFlyUntil보다 늦게(보수적으로) 발화
            let interval = max(1, noFlyUntil.timeIntervalSinceNow)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let request = UNNotificationRequest(
                identifier: requestID,
                content: content,
                trigger: trigger
            )

            do {
                try await center.add(request)
                guard self.notificationScheduleGeneration == generation,
                      self.isActive,
                      self.noFlyEndDate == noFlyUntil else {
                    // request마다 고유 ID라 이 Task 자신의 stale 예약만 안전하게 제거한다.
                    center.removePendingNotificationRequests(withIdentifiers: [requestID])
                    return
                }

                // add가 현재 generation으로 확정된 뒤에만 이전 다이브/legacy 예약을
                // 정리한다. getPending를 add 전 callback으로 시작하면, 그 사이 더 최신
                // 다이브가 예약한 ID까지 오래된 callback이 지우는 역순 완료 경합이 생긴다.
                let requests = await center.pendingNotificationRequests()
                guard self.notificationScheduleGeneration == generation,
                      self.isActive,
                      self.noFlyEndDate == noFlyUntil else { return }
                let staleIDs = requests.map(\.identifier).filter {
                    $0.hasPrefix(Self.noFlyClearNotificationIDPrefix) && $0 != requestID
                }
                if !staleIDs.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers: staleIDs)
                }
                dlog("✅ No-fly clear notification scheduled at \(noFlyUntil)")
            } catch {
                dlog("❌ Failed to schedule no-fly clear notification: \(error)")
            }
        }
    }

    /// 동일 Activity가 이미 살아 있어 start가 멱등 return하거나 앱이 기존 Activity를 adopt한 경우에도
    /// 정확한 종료 알림이 pending에 없으면 다시 예약한다. exact ID라 중복 호출은 한 건으로 수렴한다.
    private func ensureNoFlyClearNotificationScheduled(noFlyUntil: Date) {
        guard noFlyUntil.timeIntervalSinceNow > 1 else { return }
        let expectedID = Self.noFlyClearNotificationID(for: noFlyUntil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
            guard self.isActive, self.noFlyEndDate == noFlyUntil else { return }
            guard !requests.contains(where: { $0.identifier == expectedID }) else { return }
            dlog("🔁 Missing no-fly clear notification detected — rescheduling")
            self.scheduleNoFlyClearNotification(noFlyUntil: noFlyUntil)
        }
    }

    /// 예약된 비행금지 해제 알림 취소 (수동 종료 시) — alsoDelivered: 계정 삭제 시 전달된 알림까지 제거
    private func cancelNoFlyClearNotification(alsoDelivered: Bool = false) {
        notificationScheduleGeneration &+= 1
        let generation = notificationScheduleGeneration
        let center = UNUserNotificationCenter.current()
        // 현재 정확-ID와 legacy ID는 비동기 열거를 기다리지 않고 즉시 제거한다. 이후 새 다이브가
        // 시작돼 generation이 바뀌어 보조 cleanup이 중단돼도 이전 알림이 남지 않는다.
        var exactIDs = [Self.noFlyClearNotificationIDPrefix]
        if let endDate = noFlyEndDate {
            exactIDs.append(Self.noFlyClearNotificationID(for: endDate))
        }
        center.removePendingNotificationRequests(withIdentifiers: exactIDs)
        if alsoDelivered {
            center.removeDeliveredNotifications(withIdentifiers: exactIDs)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let requests = await center.pendingNotificationRequests()
            // cancel 후 새 다이브가 예약됐다면 이전 cancel Task는 새 ID를 지우지 않는다.
            guard self.notificationScheduleGeneration == generation else { return }
            let ids = requests.map(\.identifier).filter {
                $0.hasPrefix(Self.noFlyClearNotificationIDPrefix)
            }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
            if alsoDelivered {
                let notifications = await center.deliveredNotifications()
                guard self.notificationScheduleGeneration == generation else { return }
                let ids = notifications.map(\.request.identifier).filter {
                    $0.hasPrefix(Self.noFlyClearNotificationIDPrefix)
                }
                if !ids.isEmpty {
                    center.removeDeliveredNotifications(withIdentifiers: ids)
                }
            }
        }
    }

    // MARK: - Restore on App Launch

    /// 앱이 재시작될 때 기존 활동 복원
    /// v1.1.4 (2026-07, 리뷰 P2): 두 가지 보수화 —
    ///   (1) 순서 비보장 first-match 채택 → '가장 늦게 끝나는' 유효 활동 채택 + 나머지 전부 정리.
    ///       중복 전달/재시작 경합으로 짧은 활동과 긴 활동이 공존할 때, 짧은 것을 채택하면 그 만료 시
    ///       endActivity()→clearPersistedData()가 더 긴 실제 노플라이 저장값까지 조기 소거했다(과소보고 방향).
    ///   (2) 영속 종료시각(엔진 계산의 단일 진실)이 채택 활동보다 늦으면 활동이 과소 상태 —
    ///       그 활동을 폐기하고 restoreFromPersistedData()로 영속값 기준 새 활동을 재요청한다.
    ///   어느 경로도 노플라이를 짧게 만들지 않는다(항상 더 늦은 종료시각 채택).
    func checkExistingActivities() {
        let activities = Activity<NoFlyActivityAttributes>.activities

        if activities.isEmpty {
            // 활성 Activity 없음 — UserDefaults에 저장된 데이터가 있으면 새로 시작
            restoreFromPersistedData()
            return
        }

        // 가장 늦게 끝나는 유효(.active + 미만료) 활동 선택
        var best: Activity<NoFlyActivityAttributes>? = nil
        for activity in activities {
            let endDate = activity.content.state.noFlyEndDate
            if endDate.timeIntervalSinceNow > 0, activity.activityState == .active,
               endDate > (best?.content.state.noFlyEndDate ?? .distantPast) {
                best = activity
            }
        }

        // best 외 전부 종료 — 만료분, 시스템 캡(활성 8h/잠금화면 12h)으로 죽은 것(update 무시됨), 중복 잔존.
        for activity in activities where activity.id != best?.id {
            Task {
                let finalState = NoFlyActivityAttributes.ContentState(
                    remainingSeconds: 0,
                    noFlyEndDate: Date()
                )
                await activity.end(
                    ActivityContent(state: finalState, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
        }

        guard let adopted = best else {
            // 모든 활동이 만료됐거나 시스템 캡으로 끝남 — 영속 데이터 기준으로 재평가.
            // v1.2: 남은 시간이 있으면 restoreFromPersistedData()가 새 활동을 재요청하고,
            //   없으면 내부 guard가 clearPersistedData()로 정리한다 (이전: 무조건 clear → 캡 소멸 시 복원 불가).
            isActive = false
            remainingSeconds = 0
            restoreFromPersistedData()
            return
        }

        // 영속 종료시각과 대조 — 영속이 유의미하게 더 늦으면(±2s 초과) 채택 활동이 과소.
        let adoptedEnd = adopted.content.state.noFlyEndDate
        let persistedTs = UserDefaults.standard.double(forKey: kNoFlyEndDate)
        if persistedTs > 0,
           Date(timeIntervalSince1970: persistedTs).timeIntervalSince(adoptedEnd) > 2 {
            dlog("⚠️ Live Activity end (\(adoptedEnd)) is EARLIER than persisted no-fly — re-requesting from persisted truth")
            currentActivity = nil
            isActive = false
            // v1.1.4 (2026-07, 델타 감사 L6): end '완료 후' 재요청으로 직렬화 — 예전엔 end를 fire-and-forget
            //   Task로 던지고 곧바로 restoreFromPersistedData를 불러, 아직 살아있는(미종료) 기존 활동과
            //   새 요청이 잠깐 공존(이중 카운트다운)할 수 있었다(cleanupStaleActivities는 만료분만 정리).
            Task { [weak self] in
                let finalState = NoFlyActivityAttributes.ContentState(
                    remainingSeconds: 0,
                    noFlyEndDate: Date()
                )
                await adopted.end(
                    ActivityContent(state: finalState, staleDate: nil),
                    dismissalPolicy: .immediate
                )
                await MainActor.run {
                    self?.restoreFromPersistedData()
                }
            }
            return
        }

        // 유효한(가장 늦은) 활동 복원
        currentActivity = adopted
        isActive = true
        noFlyEndDate = adoptedEnd
        remainingSeconds = Self.displayRemainingSeconds(until: adoptedEnd) ?? 0
        totalNoFlySeconds = adopted.attributes.totalSeconds
        startDisplayTimer()
        startActivityUpdateTimer(noFlyUntil: adoptedEnd)
        ensureNoFlyClearNotificationScheduled(noFlyUntil: adoptedEnd)
        dlog("🔄 Restored no-fly Live Activity: \(adopted.id), remaining: \(remainingSeconds)s")
    }

    /// 앱이 foreground로 돌아올 때 호출 — 상태 동기화
    func refreshOnForeground() {
        // endDate 기반으로 즉시 재계산 (Timer 의존 X)
        recalculateRemaining()

        if let activity = currentActivity,
           let endDate = noFlyEndDate {
            let remaining = endDate.timeIntervalSinceNow

            if remaining <= 0 {
                endActivity(cancelClearNotification: false)
            } else if activity.activityState != .active {
                // v1.2: 백그라운드 중 시스템 캡(8h/12h)으로 활동이 끝남 — 남은 시간이 있으므로
                //   checkExistingActivities() 경로로 죽은 활동 정리 + 새 활동 재요청
                currentActivity = nil
                checkExistingActivities()
            } else {
                // 타이머가 suspend 상태에서 멈췄을 수 있으므로 재시작
                startDisplayTimer()
                startActivityUpdateTimer(noFlyUntil: endDate)
                // Live Activity 즉시 갱신
                updateActivityContent(noFlyUntil: endDate)
                ensureNoFlyClearNotificationScheduled(noFlyUntil: endDate)
            }
        } else if noFlyEndDate == nil {
            // currentActivity가 nil — UserDefaults에서 복원 시도
            checkExistingActivities()
        } else {
            // v1.1.4 (2026-07, 실사용 감사): currentActivity == nil인데 noFlyEndDate는 살아있는 케이스 —
            //   백그라운드 WCSession 도착 시 ActivityKit 시작이 실패(빈도 제한/시스템 거부)했거나 중복
            //   도착이 기존 활동만 end한 경우로, 포그라운드 복귀에도 잠금화면/Dynamic Island 카운트다운이
            //   재요청되지 않았다. 사용자가 Live Activity 토글을 끈 상태(endLiveActivityOnly)와 매니저
            //   상태만으로는 구분 불가하므로 토글 ON일 때만 재요청(토글 의도 존중). restartLiveActivityIfNeeded는
            //   isActive/remaining/중복 가드가 있어 멱등.
            let laEnabled: Bool = {
                if let data = UserDefaults.standard.data(forKey: "appSettings"),
                   let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
                    return s.enableLiveActivity
                }
                return true
            }()
            if laEnabled {
                restartLiveActivityIfNeeded()
            }
        }
    }

    // MARK: - Stale Activity Cleanup

    /// 잠금화면에 남을 수 있는 활동을 정리한다.
    ///
    /// - Parameter supersededBy: 지금 시작하려는 비행금지 종료시각. 주면 **그것과 다른 종료시각의
    ///   활성 활동도 함께 종료**한다(±2s 이내는 같은 다이브로 보고 남긴다). nil이면 만료분만 정리.
    ///
    /// v2.0 (2026-09, 전체 감사): 종전에는 만료분(`remaining <= 0`)만 정리했다. 그런데 반복 다이빙이
    ///   비행금지를 E1 → E2로 **연장**할 때 앱이 이미 시스템에 의해 종료된 상태였으면
    ///   (배 위에서 흔하다) currentActivity가 nil이라 위쪽 `endActivityImmediately()` 가드가 걸리지 않고,
    ///   E1은 아직 미래라 이 함수도 건드리지 않는다. 결과적으로 E1 카드가 살아 있는 채 E2 카드가
    ///   추가돼 **잠금화면에 서로 다른 비행 가능 시각 두 개**가 뜬다. 다이버가 짧은 쪽(E1)을 보면
    ///   비행금지를 과소평가한다 — 비보수 방향이다.
    ///   바로 아래 알림 경로는 같은 위험을 이미 invalidateSupersededClearNotification으로 막고
    ///   있었는데(E1 알림이 먼저 울리면 안 된다), Live Activity 쪽만 빠져 있었다.
    ///   앱을 다시 열면 checkExistingActivities가 정리하지만, 잠금화면은 앱을 열지 않고 보는 화면이다.
    private func cleanupStaleActivities(supersededBy: Date? = nil) {
        for activity in Activity<NoFlyActivityAttributes>.activities {
            let remaining = activity.content.state.noFlyEndDate.timeIntervalSinceNow
            let isSuperseded: Bool = {
                guard let target = supersededBy else { return false }
                return abs(activity.content.state.noFlyEndDate.timeIntervalSince(target)) >= 2
            }()
            if remaining <= 0 || isSuperseded {
                Task {
                    let finalState = NoFlyActivityAttributes.ContentState(
                        remainingSeconds: 0,
                        noFlyEndDate: Date()
                    )
                    await activity.end(
                        ActivityContent(state: finalState, staleDate: nil),
                        dismissalPolicy: .immediate
                    )
                }
            }
        }
    }

    // MARK: - Persistence (앱 재시작 시 복원)

    private func persistNoFlyData(endDate: Date, maxDepth: Double, diveDuration: Int, noFlyHours: Int, totalSeconds: Int) {
        let defaults = UserDefaults.standard
        defaults.set(endDate.timeIntervalSince1970, forKey: kNoFlyEndDate)
        defaults.set(maxDepth, forKey: kNoFlyMaxDepth)
        defaults.set(diveDuration, forKey: kNoFlyDuration)
        defaults.set(noFlyHours, forKey: kNoFlyHours)
        defaults.set(totalSeconds, forKey: kNoFlyTotalSeconds)
    }

    private func clearPersistedData() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: kNoFlyEndDate)
        defaults.removeObject(forKey: kNoFlyMaxDepth)
        defaults.removeObject(forKey: kNoFlyDuration)
        defaults.removeObject(forKey: kNoFlyHours)
        defaults.removeObject(forKey: kNoFlyTotalSeconds)
    }

    /// UserDefaults에서 비행금지 데이터 복원 → 새 Live Activity 시작
    private func restoreFromPersistedData() {
        let defaults = UserDefaults.standard
        let endTimestamp = defaults.double(forKey: kNoFlyEndDate)

        // v1.2: endDate 미존재 시에도 잔여 키 정리 (checkExistingActivities 만료 tail의 무조건 clear 의미 보존)
        guard endTimestamp > 0 else {
            clearPersistedData()
            return
        }

        let endDate = Date(timeIntervalSince1970: endTimestamp)
        let remaining = endDate.timeIntervalSinceNow

        guard remaining > 0 else {
            clearPersistedData()
            return
        }

        let maxDepth = defaults.double(forKey: kNoFlyMaxDepth)
        let diveDuration = defaults.integer(forKey: kNoFlyDuration)

        let savedTotal = defaults.integer(forKey: kNoFlyTotalSeconds)

        dlog("🔄 Restoring no-fly from persisted data: \(Int(remaining))s remaining")

        // v1.1.2 (2026-06): 원래 총 시간(savedTotal)을 분모로 넘겨 재시작 중간 복원에도
        //   게이지가 리셋/오작동하지 않게 한다 (savedTotal<=0이면 nil → 신규 시작과 동일 처리).
        startNoFlyActivity(
            maxDepth: maxDepth > 0 ? maxDepth : 30.0,
            diveDuration: diveDuration > 0 ? diveDuration : 1800,
            noFlyUntil: endDate,
            originalTotalSec: savedTotal > 0 ? savedTotal : nil
        )
    }
}

#endif
