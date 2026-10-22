//
//  NoFlyActivityAttributes.swift
//  Shared — iOS 앱(DiveComputer)과 Widget Extension(NoFlyWidget) 양쪽에서 사용.
//  ⚠️ 두 사본은 반드시 byte-identical 유지(Live Activity IPC 호환). 한쪽 수정 시 다른 쪽도 동일하게.
//
//  비행금지 시간 Dynamic Island / Live Activity 정의
//

import Foundation
import ActivityKit

/// 비행금지 시간 Live Activity 속성 정의
/// v1.1.2 (2026-06): nonisolated — 프로젝트 기본 격리(SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor)로
///   이 값 타입이 @MainActor로 추론돼 ActivityAttributes 적합성이 main-actor 격리되면,
///   ActivityKit의 nonisolated API(Activity<>.activities 등)에서 사용 시 경고 발생. nonisolated로
///   값 타입을 격리에서 제외해 경고 제거(필드 레이아웃 불변 — IPC byte 호환 유지).
nonisolated struct NoFlyActivityAttributes: ActivityAttributes {

    /// 동적 상태 (업데이트 가능)
    public struct ContentState: Codable, Hashable {
        /// 비행금지 남은 시간 (초)
        var remainingSeconds: Int
        /// 비행금지 종료 시각
        var noFlyEndDate: Date
    }

    /// 최대 수심 (m) — 다이빙 정보 표시용
    var maxDepth: Double
    /// 다이빙 시간 (초)
    var diveDuration: Int
    /// 비행금지 총 시간 (시간) — 레거시 호환용
    var noFlyHours: Int
    /// 비행금지 총 시간 (초) — 정확한 progress bar 계산용
    var totalSeconds: Int
    /// 깊이 표시 단위가 피트(임페리얼)인지 — v1.1.4 (2026-06). 옵셔널이라 구버전에서 생성된 활동도
    ///   디코드 안전(키 누락→nil→미터). 마지막 필드로 추가.
    var isImperial: Bool? = nil
}
