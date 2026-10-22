//
//  WatchSurfaceWidgetSync.swift
//  watch Watch App
//
//  v2.2 lane E (2026-09): 워치 앱 → App Group 스냅샷 기록(DiveCoreComplications의 유일한 데이터원).
//
//  - 최소 대기 종료 = NoFlyEngine 결과의 영속본(`DiveSessionStore.noFlyUntilTimestamp`)과 마지막 스쿠버 레코드의
//    `noFlyUntil` 중 늦은 쪽. 영속본은 만료되면 0으로 정리되므로(persistDiveState), 레코드 값이 '종료' 상태를
//    24 h 동안 보여 주는 근거가 된다. 비행금지 계산 자체는 건드리지 않는다(NoFlyEngine·미러 파일 무변경).
//  - 수면 휴식 = 가장 늦게 끝난 스쿠버 레코드의 endTime(레코드는 입수 임계 1.2 m 이상 다이브만 저장된다).
//  - 기록 시점: (1) 다이브 finalize 직후(DiveMainView), (2) 로그 저장·삭제로 `lastDive`가 바뀔 때,
//    (3) 앱이 활성/백그라운드로 바뀔 때, (4) 깊이 단위가 바뀔 때 — 단, 다이브·Ready·복구 창에서는 (3)(4)를
//    건너뛴다(틱 루프에 SwiftData 조회를 얹지 않는다). 컴플리케이션은 표시 전용이며 다이브 계기를 대신하지 않는다.
//  - 첫 실행 purge(백업 복원·개발 잔재 정리, WatchSettingsManager)도 스냅샷을 지운다 — 복원된 남의 기기 값이
//    첫 refresh 전까지 컴플리케이션에 남지 않게.
//  - 원격 계정 삭제는 스냅샷을 지운다(WatchConnectivityManager.performRemoteWipe).
//

import Foundation
import SwiftUI
import Combine
import WidgetKit

#if os(watchOS)

enum WatchSurfaceWidgetSync {

    /// 레코드에서 필요한 값만 — 순수 스냅샷 빌더의 입력(SwiftData 없이 테스트한다).
    nonisolated struct LastDive: Equatable, Sendable {
        let start: Date
        let end: Date
        let maxDepthMeters: Double
        let durationSeconds: Double
        let noFlyUntil: Date?
        /// 2.2 (lane timezone): 다이브 당시 시간대 — 컴플리케이션의 '마지막 다이브' 날짜를 현지 날짜로.
        var timeZone: DiveTimeZoneStamp = .unknown
    }

    /// 순수 — WatchSurfaceWidgetSyncTests.
    nonisolated static func makeSnapshot(noFlyUntilTimestamp: Double,
                                         lastDive: LastDive?,
                                         usesFeet: Bool,
                                         now: Date = Date()) -> SurfaceWidgetSnapshot {
        let persisted: Date? = noFlyUntilTimestamp > 0 ? Date(timeIntervalSince1970: noFlyUntilTimestamp) : nil
        let wait = [persisted, lastDive?.noFlyUntil].compactMap { $0 }.max()
        return SurfaceWidgetSnapshot(
            minimumWaitEnd: wait,
            lastDiveEnd: lastDive?.end,
            lastDiveStart: lastDive?.start,
            lastDiveMaxDepthMeters: lastDive?.maxDepthMeters,
            lastDiveDurationSeconds: lastDive?.durationSeconds,
            usesFeet: usesFeet,
            updatedAt: now,
            lastDiveTimeZone: lastDive?.timeZone)   // 2.2 (lane timezone)
    }

    /// 영속 상태를 읽어 스냅샷을 다시 쓴다. 표시 내용이 바뀐 경우에만 컴플리케이션을 리로드한다.
    @MainActor
    static func refresh() {
        // 스토어가 아직 열리지 않았으면 '다이브 없음'으로 덮어쓰지 않는다 — configure 뒤 lastDive 방출이 다시 부른다.
        guard DiveLogStore.shared.isConfigured else { return }
        let last = DiveLogStore.shared.latestScubaRecord().map {
            LastDive(start: $0.startTime, end: $0.endTime, maxDepthMeters: $0.maxDepth,
                     durationSeconds: $0.duration, noFlyUntil: $0.noFlyUntil, timeZone: $0.timeZoneStamp)
        }
        let snapshot = makeSnapshot(noFlyUntilTimestamp: DiveSessionStore.noFlyUntilTimestamp,
                                    lastDive: last,
                                    usesFeet: WatchSettingsManager.shared.settings.depthUnit == .feet)
        if SurfaceWidgetStore.save(snapshot) { reloadComplications() }
    }

    @MainActor private static var refreshScheduled = false

    /// 다음 런루프에서 한 번(연속 요청은 합친다) — @Published willSet 방출 시점의 이전 값을 읽지 않는다.
    @MainActor
    static func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor in
            // 앱 시작 직후엔 WatchRootView가 스토어를 아직 configure하지 않았을 수 있다 — 잠깐씩 기다렸다가 쓴다
            //   (레코드가 없는 사용자는 lastDive 방출이 nil→nil이라 다시 불리지 않는다).
            for _ in 0..<3 where !DiveLogStore.shared.isConfigured {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            refreshScheduled = false
            refresh()
        }
    }

    /// 원격 계정 삭제 — 스냅샷을 지운다.
    @MainActor
    static func clearForRemoteWipe() {
        if SurfaceWidgetStore.clear() { reloadComplications() }
    }

    @MainActor
    private static func reloadComplications() {
        WidgetCenter.shared.reloadTimelines(ofKind: SurfaceWidgetKind.minimumWait)
        WidgetCenter.shared.reloadTimelines(ofKind: SurfaceWidgetKind.surfaceInterval)
    }
}

/// 앱 루트에 붙인다. `onReceive`/`onChange`만 쓴다 — 스토어를 관찰해 루트를 다시 그리지 않는다.
struct WatchSurfaceWidgetSyncModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { WatchSurfaceWidgetSync.scheduleRefresh() }
            .onReceive(DiveLogStore.shared.$lastDive.map { $0?.id }.removeDuplicates()) { _ in
                WatchSurfaceWidgetSync.scheduleRefresh()
            }
            .onChange(of: scenePhase) { _, phase in
                // 다이브·Ready·복구 창에서는 건너뛴다 — finalize 경로가 따로 기록한다.
                guard phase != .inactive,
                      !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else { return }
                WatchSurfaceWidgetSync.scheduleRefresh()
            }
            // 깊이 단위(m/ft)가 바뀌면 바로 다시 쓴다 — 다음 활성 전환까지 컴플리케이션이 이전 단위로 남지 않게.
            //   다이브 중(아이폰이 설정을 밀어 준 경우)에는 건너뛴다 — finalize가 새 단위로 기록한다.
            .onReceive(WatchSettingsManager.shared.$settings.map { $0.depthUnit == .feet }.removeDuplicates().dropFirst()) { _ in
                guard !WatchSettingsManager.shared.isSessionOrRecoveryWindowActive else { return }
                WatchSurfaceWidgetSync.scheduleRefresh()
            }
    }
}

#endif
