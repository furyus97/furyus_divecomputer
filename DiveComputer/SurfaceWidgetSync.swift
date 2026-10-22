//
//  SurfaceWidgetSync.swift
//  DiveComputer (iPhone)
//
//  v2.2 lane E (2026-09): 아이폰 앱 → App Group 스냅샷 기록(홈/잠금화면 위젯의 유일한 데이터원).
//
//  - 값은 전부 **기존 데이터에서 파생**한다: 최소 대기 종료 = 로그들의 noFlyUntil 최댓값과 Live Activity 매니저의
//    종료 시각 중 늦은 쪽(NoFlyEngine은 단조 — 절대 짧아지지 않음, 표시도 같은 규칙), 수면 휴식 = 마지막
//    스쿠버 로그의 `date + duration`(DiveAnalysisEngine.surfaceIntervalHours와 같은 정의, 프리다이브 제외).
//    CloudKit 필드는 추가하지 않는다.
//  - 계정 삭제·다른 소유자 차단 → 전부 지운다(개인정보). 로그아웃 → 최소 대기만 남긴다
//    (Live Activity가 로그아웃 뒤에도 비행금지를 계속 보여 주는 것과 같은 판단 — 안전 정보는 남기고 다이브 세부는 지운다).
//  - 표시 내용이 바뀐 기록에서만 WidgetCenter를 리로드한다(SurfaceWidgetStore.save가 판정).
//  - ⚠️ 알려진 한계(의도적으로 둠): 기록은 앱 루트 뷰의 onReceive(뷰 생명주기)에 달려 있고, 데이터 접근 활성화도
//    뷰의 onChange에서 일어난다. 그래서 앱이 **콜드 백그라운드**로 깨어나 워치 로그를 받으면(pendingInboundDiveLogs에
//    큐잉됨) 사용자가 앱을 열 때까지 위젯은 이전 스냅샷을 보인다 — 예: 이전 다이브의 '최소 대기 종료'나
//    '기록된 대기 없음'이 새 다이브의 대기 대신 남는다(그 사이 폰 위젯은 새 대기를 모른다). 한 번 기록된 대기를
//    줄이는 경로는 없다. Live Activity도 같은 한계를 갖는다(앱이 떠야 시작된다). 워치 컴플리케이션은 워치 앱이
//    finalize에서 직접 쓰므로 이 한계가 없다.
//

import Foundation
#if os(iOS)
import SwiftUI
import Combine
import WidgetKit

enum SurfaceWidgetSync {

    /// 로그 한 건의 종료 시각.
    nonisolated static func endDate(of log: DiveLog) -> Date {
        log.date.addingTimeInterval(max(0, log.duration))
    }

    /// 순수 — 로그·Live Activity 종료 시각·단위 설정으로 스냅샷을 만든다(SurfaceWidgetSyncTests).
    nonisolated static func makeSnapshot(logs: [DiveLog],
                                         liveActivityEnd: Date?,
                                         usesFeet: Bool,
                                         now: Date = Date()) -> SurfaceWidgetSnapshot {
        // 최소 대기: 가장 늦은 종료 시각 — 앞선 다이브의 더 짧은 대기가 뒤 다이브의 대기를 가리지 않는다.
        let wait = (logs.compactMap(\.noFlyUntil) + [liveActivityEnd].compactMap { $0 }).max()
        let lastScuba = logs
            .filter { ($0.diveMode ?? .scuba) != .freedive }
            .max { endDate(of: $0) < endDate(of: $1) }
        return SurfaceWidgetSnapshot(
            minimumWaitEnd: wait,
            lastDiveEnd: lastScuba.map(endDate(of:)),
            lastDiveStart: lastScuba?.date,
            lastDiveMaxDepthMeters: lastScuba?.maxDepth,
            lastDiveDurationSeconds: lastScuba?.duration,
            usesFeet: usesFeet,
            updatedAt: now,
            lastDiveTimeZone: lastScuba?.timeZoneStamp)   // 2.2 (lane timezone)
    }

    /// 데이터 접근이 준비된 상태에서 로그/설정/Live Activity가 바뀔 때 호출.
    @MainActor
    static func publish(logs: [DiveLog], usesFeet: Bool, liveActivityEnd: Date?) {
        commit(makeSnapshot(logs: logs, liveActivityEnd: liveActivityEnd, usesFeet: usesFeet))
    }

    @MainActor private static var publishScheduled = false
    @MainActor private static var lastAccessState: iPhoneDiveViewModel.DataAccessState = .inactive

    /// 다음 런루프에서 **그때의** 상태로 한 번 기록한다(연속 변경은 하나로 합친다).
    ///   @Published는 willSet에서 방출하므로 즉시 읽으면 이전 값이다. 또 로그아웃·소유자 전환은
    ///   `logs = []`를 먼저 하고 상태를 나중에 바꾸므로, 즉시 기록하면 그 빈 목록이 위젯을 지운다 —
    ///   지연 후 `dataAccessState == .ready`를 다시 확인하면 그 경로는 저절로 걸러진다.
    @MainActor
    static func schedulePublish(viewModel: iPhoneDiveViewModel) {
        guard !publishScheduled else { return }
        publishScheduled = true
        Task { @MainActor [weak viewModel] in
            publishScheduled = false
            guard let viewModel, viewModel.dataAccessState == .ready else { return }
            publish(logs: viewModel.logs,
                    usesFeet: viewModel.settings.depthUnit == .feet,
                    liveActivityEnd: NoFlyLiveActivityManager.shared.noFlyEndDate)
        }
    }

    /// `$dataAccessState` 방출(새 값)마다 호출 — 이전 값은 여기서 기억한다.
    @MainActor
    static func dataAccessStateWillChange(to new: iPhoneDiveViewModel.DataAccessState,
                                          viewModel: iPhoneDiveViewModel) {
        let old = lastAccessState
        lastAccessState = new
        handleDataAccessChange(from: old, to: new)
        if new == .ready { schedulePublish(viewModel: viewModel) }
    }

    /// 데이터 접근 상태 전이에 따른 정리. `ready`로 돌아온 경우는 호출부가 `publish`를 부른다.
    @MainActor
    static func handleDataAccessChange(from old: iPhoneDiveViewModel.DataAccessState,
                                       to new: iPhoneDiveViewModel.DataAccessState) {
        switch new {
        case .deleting, .blockedByDifferentOwner, .blockedUnresolvedLegacy:
            // 계정 삭제·다른 Apple ID — 이전 소유자의 다이브를 잠금화면에 남기지 않는다.
            commit(nil)
        case .inactive where old == .ready:
            // 로그아웃 — 최소 대기(안전 정보)만 남긴다.
            commit(SurfaceWidgetStore.load()?.minimumWaitOnly())
        case .inactive, .ready:
            break
        }
    }

    @MainActor
    private static func commit(_ snapshot: SurfaceWidgetSnapshot?) {
        guard SurfaceWidgetStore.save(snapshot) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: SurfaceWidgetKind.minimumWait)
        WidgetCenter.shared.reloadTimelines(ofKind: SurfaceWidgetKind.surfaceInterval)
    }
}

/// 앱 루트에 붙여 위젯 스냅샷을 최신으로 유지한다. `onReceive`만 쓴다 — 뷰모델·매니저를 관찰(@ObservedObject)하면
///   Live Activity 매니저의 1초 카운트다운이 루트를 매초 다시 그린다.
struct SurfaceWidgetSyncModifier: ViewModifier {
    let viewModel: iPhoneDiveViewModel

    func body(content: Content) -> some View {
        content
            .onReceive(viewModel.$logs) { _ in
                SurfaceWidgetSync.schedulePublish(viewModel: viewModel)
            }
            .onReceive(viewModel.$settings.map { $0.depthUnit == .feet }.removeDuplicates()) { _ in
                SurfaceWidgetSync.schedulePublish(viewModel: viewModel)
            }
            .onReceive(NoFlyLiveActivityManager.shared.$noFlyEndDate.removeDuplicates()) { _ in
                SurfaceWidgetSync.schedulePublish(viewModel: viewModel)
            }
            .onReceive(viewModel.$dataAccessState.removeDuplicates()) { state in
                SurfaceWidgetSync.dataAccessStateWillChange(to: state, viewModel: viewModel)
            }
    }
}
#endif
