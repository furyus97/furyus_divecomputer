//
//  SensorLostHoldWindow.swift
//  watch Watch App
//
//  v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): 센서 상실 hold의 N₂ 보상 구간 **끝점** — 순수 판정.
//
//  [문제] hold는 '다이버가 아직 수중이라고 추정'하는 상태다. 그 구간을 적재하지 않으면 다음 다이브
//  NDL이 과대해지고 비행금지가 짧아진다(비보수). 반대로 갑판에 방치된 hold를 전부 적재하면 하지도
//  않은 감압 의무 → surfacedWithDecoObligation 래치 → DECO VIOL → 24 h 비행금지가 만들어진다.
//
//  [오너 결정] 끝점은 CoreMotion의 **능동 신호**로 정한다. 침묵은 증거가 아니다.
//    · 물 밖 증거(깊이 없는 .notSubmerged가 연 출수 onset)가 있으면 → **그 onset 시각**.
//      onset은 물 접촉 신호(수락된 수심 샘플·잠김 측정·DidBegin)가 닫는 자기종료 증거다 —
//      한 방향 래치가 아니다(CLAUDE.md의 scubaSurfaceExitEvidence와 같은 '상태 합치' 계약).
//    · 물 밖 증거가 없고 CM이 잠김 상태를 **능동 보고**했다면 → 그 마지막 보고 시각까지.
//      침묵이 아니라 보고다 — .sensorDepthError/.unknown은 여기에 들어오지 않는다.
//    · CM 증거가 하나도 없으면(거부·미탑재·침묵) → hold 시작 + DiveThresholds.sensorLostHoldNoEvidenceMaxSec.
//
//  결과는 언제나 holdEnd 이하다(기존 1 Hz 래칫이 상한으로 남는다). 호출부
//  (DiveMainView.finalizeSensorLostHold)가 절대 상한 sensorLostHoldMaxCompensationSec으로 한 번 더 자른다.
//
//  SensorLostHoldWindowTests(표)와 SensorLostHoldCompensationOrderTests(순서·배선)가 고정한다.
//

import Foundation

enum SensorLostHoldWindow {

    /// - Parameters:
    ///   - holdEnd: 기존 1 Hz 래칫 `min(now, max(vm.sensorLostHoldSubmergedUntil, holdAnchor))`.
    ///     침묵도 수중으로 보는 값이라 이것만으로는 상한이 되지 못한다 — 여기서 증거로 다시 묶는다.
    ///   - holdStartedAt: hold 진입 시각. nil(진입이 시각을 남기지 않음)이면 holdAnchor로 대체 —
    ///     **더 이른** 기준이라 구간이 짧아지는 쪽, 즉 의무를 지어내지 않는 방향으로 실패한다.
    ///   - holdAnchor: 보상 구간의 시작점(조직 스냅샷 시각, tissuesPN2SavedAt).
    ///   - exitOnsetAt: 열려 있는 출수 onset의 시각(DiveSensorManager.cmExitOnsetAt).
    ///   - lastSubmergedReportAt: CM이 잠김 상태를 마지막으로 능동 보고한 시각
    ///     (DiveSensorManager.cmLastSubmergedReportAt).
    static func boundedEnd(holdEnd: Date,
                           holdStartedAt: Date?,
                           holdAnchor: Date,
                           exitOnsetAt: Date?,
                           lastSubmergedReportAt: Date?) -> Date {
        // 출수 증거가 있으면 **그 시각**이 끝점이다. onset보다 뒤에 물 접촉이 있었다면 onset은 이미
        //   nil이라 아래로 내려간다. min은 시계 역행·미래 시각 방어다.
        if let exit = exitOnsetAt { return min(holdEnd, exit) }
        let base = holdStartedAt ?? holdAnchor
        let noEvidenceLimit = base.addingTimeInterval(TimeInterval(DiveThresholds.sensorLostHoldNoEvidenceMaxSec))
        // 증거 없음 예산과 '마지막 잠김 보고' 중 **늦은** 쪽. 후자는 능동 증거이므로 예산을 연장한다 —
        //   이것이 없으면 CM이 멀쩡한 40 m/25 min 다이브도 15분에서 잘린다(비보수).
        return min(holdEnd, max(lastSubmergedReportAt ?? .distantPast, noEvidenceLimit))
    }
}
