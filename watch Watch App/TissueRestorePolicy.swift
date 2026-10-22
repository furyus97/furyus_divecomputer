//
//  TissueRestorePolicy.swift
//  watch Watch App
//
//  앱 재시작 시 조직 분압을 어떻게 복원할지 — 순수 결정. 안전 직결 로직이다.
//
//  v1.1.7 (2026-09 특성화): 이 판정은 restorePersistedDiveState() 안에 인라인으로 있어
//    단위 테스트로 도달할 수 없었다. 잘못되면 결과가 조용하고 위험하다 —
//    표면 배출 크레딧을 과하게 주면 잔류 질소가 과소평가돼 다음 다이빙 NDL이 과대해지고,
//    수중 재부팅에 크레딧을 주면 실제로는 수중인데 배출된 것으로 계산돼
//    비행금지 시간이 과소 청구된다. 둘 다 '비보수' 방향이다.
//
//  계약:
//   T1. 수중 재부팅 후보(세션 상태가 diving/surfacing으로 남아 있음)에는
//       **표면 배출 크레딧을 주지 않는다.** 저장된 값을 그대로 쓴다 — 가장 보수적.
//   T2. 경과 시간이 유효(0 초과, 48h 미만)하면 해석적 배출을 적용한다.
//   T3. 48시간 이상 경과하면 완전 평형(새 다이빙과 동일)으로 본다.
//   T4. 경과 시간이 0 이하이거나 타임스탬프가 없으면(시계 역행·키 유실)
//       크레딧을 주지 않고 저장값을 그대로 쓴다 — 보수적 폴백.
//
//  ⚠️ 배출 산식(지수 감쇠) 자체는 여기 없다. 이 파일은 '어떤 처리를 할지'만 정한다.
//

import Foundation

#if os(watchOS)

enum TissueRestorePolicy {

    /// 복원 시 취할 처리.
    enum Action: Equatable {
        /// 저장값을 그대로 사용 (배출 크레딧 없음)
        case useSavedRaw(reason: RawReason)
        /// 경과 `minutes`분만큼 표면 배출을 적용
        case applySurfaceOffGassing(minutes: Double)
        /// 완전 평형으로 초기화
        case surfaceEquilibrium
    }

    enum RawReason: Equatable {
        /// 수중 재부팅 후보 — 크레딧 금지 (T1)
        case possibleUnderwaterReboot
        /// 경과 시간을 신뢰할 수 없음 (T4)
        case untrustedElapsed
    }

    /// 48시간 — 이 이상 지나면 완전 평형으로 본다.
    static let fullEquilibriumSeconds: TimeInterval = 48 * 3600

    /// - Parameters:
    ///   - mayResumeUnderwaterDive: 저장된 세션 상태가 diving/surfacing이라 수중 재부팅일 수 있는가
    ///   - elapsedSeconds: 조직 스냅샷 저장 시점부터 지금까지의 경과 초 (타임스탬프가 없으면 0)
    static func decide(mayResumeUnderwaterDive: Bool, elapsedSeconds: TimeInterval) -> Action {
        // T1 — 수중 재부팅 가능성이 조금이라도 있으면 경과 시간과 무관하게 크레딧 금지.
        if mayResumeUnderwaterDive {
            return .useSavedRaw(reason: .possibleUnderwaterReboot)
        }
        // T3 — 48h 이상은 완전 평형.
        if elapsedSeconds >= fullEquilibriumSeconds {
            return .surfaceEquilibrium
        }
        // T2 — 유효 구간.
        if elapsedSeconds > 0 {
            return .applySurfaceOffGassing(minutes: elapsedSeconds / 60.0)
        }
        // T4 — 시계 역행·타임스탬프 유실.
        return .useSavedRaw(reason: .untrustedElapsed)
    }
}

#endif
