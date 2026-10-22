//
//  DiveCoordinator.swift
//  DiveComputer
//
//  DEPRECATED (v3.3): 1Hz 조율 로직이 실제로는 DiveMainView.tick1s()에 직접 구현됨.
//  이 파일은 sub-components를 묶어두는 DI 컨테이너 역할만 수행:
//    - stateEngine (DiveMainView가 직접 .tick 호출)
//    - coreEngine (DiveMainView가 직접 .tick 호출)
//    - presentation (DiveMainView가 직접 .update 호출)
//
//  v3.3 감사 결과: 이전 tick() 메서드는 어디서도 호출되지 않는 dead code였음 → 제거
//  v1.1.7 (2026-09 정리): 사용되지 않던 누적 상태(diveSeconds/maxDepth/avgDepth/depthSum/depthCount)와
//  리셋 메서드(resetForNewDive/resetAfterDive/resetAscentRate), 죽은 fusionPipeline 배선을 제거했다.
//  이 타입에 남은 것은 서브컴포넌트 소유와 isWaterlockActive 뿐이다 —
//  실제 다이브 상태는 DiveViewModel이, 조율은 DiveMainView.tick1s()가 갖고 있다.
//

import Foundation

#if os(watchOS)

// MARK: - DiveCoordinator

/// 1Hz 다이빙 조율자 — Layer 2의 중앙 조율
@MainActor
final class DiveCoordinator {

    // MARK: - Sub-components

    let stateEngine: DiveStateEngine
    let coreEngine: DiveCoreEngine
    let presentation: PresentationThrottle

    // MARK: - Internal State

    /// 워터락 활성 상태 — DiveMainView에서 sessionController.isWaterLockActive를 매 tick 반영
    var isWaterlockActive: Bool = false

    // MARK: - Init

    init() {
        self.stateEngine = DiveStateEngine()
        self.coreEngine = DiveCoreEngine()
        self.presentation = PresentationThrottle()
    }

}

#endif
