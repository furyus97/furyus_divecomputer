//
//  LogNoFlyStatus.swift
//  DiveComputer (iPhone)
//
//  2.2 (오너 결정 §17-1, 2026-09-27): 로그 상세의 비행 제한 섹션이 **지금의 제한**을 말하게 한다.
//
//  결함: 섹션은 그 로그 자신의 `noFlyUntil`만 보고 활성/해제를 정했다. 같은 날 두 번째 다이브가 대기를
//    늘리면(NoFlyEngine은 단조 — 12 h 단일 → 18 h 반복), 첫 다이브의 값은 먼저 지나간다. 그 순간 첫 다이브의
//    상세는 초록 체크와 함께 'Min. Wait Ended'(최소 대기 종료)를 띄웠다 — 두 번째 다이브의 18 h가 아직 돌고
//    있는데. 다이버가 어느 로그를 열었는지에 따라 비행해도 된다고 읽을 수 있는 화면이었다.
//
//  규칙: 비행 제한은 로그가 아니라 다이버의 상태다. 지금 유효한 최소 대기 종료는 **모든 로그의 noFlyUntil과
//    Live Activity 종료 시각 중 가장 늦은 값**이다(SurfaceWidgetSync.makeSnapshot·위젯과 같은 정의 —
//    앞선 다이브의 더 짧은 대기가 뒤 다이브의 대기를 가리지 않는다). 그 값이 미래면 어느 로그를 열어도
//    '비행 제한'과 그 남은 시간을 보인다. 그 대기가 이 로그가 아닌 다른 다이브에서 오면 그렇다고 적는다.
//    모든 대기가 지나갔을 때만 '최소 대기 종료'를 보이고, 그때 날짜 행은 이 다이브 자신의 기록값이다.
//  계산은 바꾸지 않는다 — 워치가 계산해 보낸 값을 읽기만 한다. 가져온 다이브(ImportedDiveLog)는 `logs`에 없으므로
//    이 판정에 들어오지 않는다(오너 결정 §7 — 가져온 다이브는 비행금지 계산에 쓰지 않는다).
//

import Foundation

struct LogNoFlyStatus: Equatable {
    enum State: Equatable {
        /// 지금 비행 제한이 걸려 있다(어느 다이브에서 왔든).
        case active
        /// 어떤 다이브의 최소 대기도 남아 있지 않다.
        case ended
    }

    let state: State
    /// 섹션이 보이는 최소 대기 종료 — active면 지금 유효한(가장 늦은) 값, ended면 이 로그 자신의 기록값.
    let waitEnd: Date
    /// active인데 그 대기가 이 로그가 아니라 다른 다이브(또는 아직 로그로 저장되지 않은 Live Activity)에서 온다.
    let setByAnotherDive: Bool

    /// 같은 대기로 볼 오차 — 로그의 값과 Live Activity 종료 시각은 전송 경로가 달라 초 단위로 어긋날 수 있다
    ///   (NoFlyLiveActivityManager도 2초 이내를 같은 다이브로 본다). 1분 이내면 이 로그의 대기다.
    static let sameWaitTolerance: TimeInterval = 60

    /// - Parameters:
    ///   - logNoFlyUntil: 이 로그의 기록값.
    ///   - allNoFlyUntil: 로그북의 모든 기록값(이 로그 포함 여부와 무관).
    ///   - liveActivityEnd: Live Activity 매니저가 들고 있는 종료 시각(없으면 nil).
    static func evaluate(logNoFlyUntil: Date,
                         allNoFlyUntil: [Date],
                         liveActivityEnd: Date?,
                         now: Date) -> LogNoFlyStatus {
        let current = (allNoFlyUntil + [logNoFlyUntil] + [liveActivityEnd].compactMap { $0 }).max() ?? logNoFlyUntil
        guard current > now else {
            return LogNoFlyStatus(state: .ended, waitEnd: logNoFlyUntil, setByAnotherDive: false)
        }
        let another = current.timeIntervalSince(logNoFlyUntil) > sameWaitTolerance
        return LogNoFlyStatus(state: .active, waitEnd: current, setByAnotherDive: another)
    }
}
