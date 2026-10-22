//
//  NDLStabilizer.swift
//  DiveComputer
//
//  NDL(No-Deco Limit) 표시값 안정화 엔진
//  DecoEngine의 raw NDL을 UI용 안정화된 표시값으로 변환
//
//  알고리즘: 5초 이동 최소값 + 단조 감소 즉시 반영 + 증가 5샘플 히스테리시스
//  - 5초 이동 창에서 최소값을 사용하여 순간적인 NDL 증가 방지
//  - 감소는 즉시 반영(안전 우선), 증가는 창의 5개 샘플이 모두 현재값보다 클 때만 허용
//  - v1.1.7 (2차 감사 P0): '한 번 유한값이면 ∞ 영구 차단' 규칙 폐기.
//    감압 에피소드로 NDL이 0까지 내려간 뒤 감압을 해소하면 엔진 raw NDL은 99(무제한)로 돌아오는데,
//    구 규칙은 그 99를 무시하고 표시값을 0에 영구 고착시켰다. 그 결과 (a) 다이브 내내 'NDL 0'이라는
//    사실과 다른 안전 숫자가 표시되고, (b) 알람 입력이 이 표시값이라(DiveCoreEngine: ndl: displayedNDL)
//    NDL-CRITICAL 알람의 해제 조건(ndl > 2)이 영원히 성립하지 않아 임계 알람이 다이브 내내 고착됐다.
//    → 99도 창에 넣어 동일한 증가 히스테리시스(5초 연속 무제한)로만 ∞ 복귀를 허용한다.
//    (감소 방향은 그대로 즉시 반영이므로 보수성은 유지 — 위험 방향으로는 1초 만에 내려간다.)
//

import Foundation

#if os(watchOS)

/// NDL 표시값 안정화 엔진
/// DecoEngine의 raw NDL → 안정화된 displayedNDL 변환
@MainActor
final class NDLStabilizer {

    // MARK: - Output

    /// 안정화된 NDL 표시값 (UI에서 직접 참조)
    private(set) var displayedNDL: Int = 99

    // MARK: - Internal State

    /// 5초 이동 창 (최소값 추적용)
    private var history: [Int] = []

    /// 이동 창 크기
    private let windowSize: Int = 5

    // MARK: - Public API

    /// 매 tick 호출 — raw NDL을 안정화된 표시값으로 변환
    /// - Parameters:
    ///   - rawNDL: DecoEngine에서 계산된 원시 NDL (0~99, 99=무한)
    ///   - isDiving: 다이빙 중 여부
    ///   - depth: 현재 수심 (m)
    func update(rawNDL: Int, isDiving: Bool, depth: Double) {
        // 다이빙 중이 아니거나 수면 근처 → 99로 리셋
        if !isDiving || depth <= 0.5 {
            displayedNDL = 99
            history.removeAll()   // 다이브 간 상태 오염 방지
            return
        }

        // v1.1.7: 무제한(99)도 유한값과 동일하게 창에 넣는다 — ∞ 복귀는 아래 증가 히스테리시스를
        //   통과해야만(=창의 5개 샘플이 모두 현재 표시값보다 큼 → 사실상 5초 연속 무제한) 이뤄진다.
        history.append(rawNDL)
        if history.count > windowSize {
            history.removeFirst()
        }
        let stableNDL = history.min() ?? rawNDL

        if displayedNDL >= 99 {
            // ∞ 표시 중: 유한값이 하나라도 들어오면 즉시 반영(안전 우선), 계속 무제한이면 99 유지
            displayedNDL = stableNDL
        } else if stableNDL < displayedNDL {
            // 감소: 즉시 적용 (안전 우선)
            displayedNDL = stableNDL
        } else if stableNDL > displayedNDL {
            // 증가(∞ 복귀 포함): 창의 모든 샘플이 현재값보다 클 때만 허용
            let allAbove = history.allSatisfy { $0 > displayedNDL }
            if allAbove && history.count >= windowSize {
                displayedNDL = stableNDL
            }
            // 그 외: 유지 (증가 억제)
        }
    }

    /// 다이빙 시작/종료 시 리셋
    func reset() {
        displayedNDL = 99
        history.removeAll()
    }
}

#endif
