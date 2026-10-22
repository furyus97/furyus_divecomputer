//
//  DiveRuntimeSession.swift
//  watch Watch App
//
//  WKExtendedRuntimeSession 델리게이트 — 다이브 중 백그라운드 실행 유지.
//
//  v1.1.7 (2026-09 구조 정리): DiveMainView.swift에서 분리(파일 이동, 동작 불변).
//

import Foundation
import WatchKit

#if os(watchOS)

/// WKExtendedRuntimeSession의 delegate로 세션 만료/무효화 시 자동 재시작
class DiveRuntimeSessionDelegate: NSObject, WKExtendedRuntimeSessionDelegate {
    /// 중복 알림 방지 — willExpire와 didInvalidate가 연달아 호출될 수 있음
    private var hasPostedRestart = false

    /// 의도적 종료 시 true로 설정 → didInvalidateWith에서 재시작 알림 억제
    /// stopExtendedRuntimeSession()에서 invalidate() 호출 전에 true로 설정됨
    var isIntentionalInvalidation = false

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        hasPostedRestart = false
        isIntentionalInvalidation = false
        diveLog("✅ Extended Runtime Session did start")
    }

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        // v2.0.1 (감사 P1): **여기서 재시작을 요청하지 않는다.**
        //
        //   willExpire 시점에 이 세션은 아직 running이다. 앱당 확장 런타임 세션은 하나뿐이므로,
        //   지금 알림을 올리면 수신자가 참조를 버리고 곧바로 새 세션을 start()한다 → OS가 그것을
        //   .sessionInProgress로 즉시 무효화 → 새 델리게이트가 다시 알림 → 이번엔 5 s 쿨다운과
        //   분당 캡(3회)에 걸려 억제된다. 그 결과 **진짜 만료 때 재시작이 이미 억제된 상태**가 되어
        //   keep-alive가 사라진다. Ready는 워크아웃이 없어 이 세션이 유일한 keep-alive다.
        //
        //   재시작은 실제 무효화(didInvalidateWith)에서만 한다 — 그때는 슬롯이 비어 있다.
        guard !isIntentionalInvalidation else {
            diveLog("ℹ️ Extended Runtime Session will expire (intentional — ignored)")
            return
        }
        diveLog("⚠️ Extended Runtime Session will expire — restart deferred to didInvalidate")
    }

    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession, didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: (any Error)?) {
        let reasonStr: String
        switch reason {
        case .expired: reasonStr = "expired"
        case .sessionInProgress: reasonStr = "session in progress"
        case .error: reasonStr = "error"
        case .none: reasonStr = "none"
        case .resignedFrontmost: reasonStr = "resigned frontmost"
        case .suppressedBySystem: reasonStr = "suppressed by system"
        @unknown default: reasonStr = "unknown"
        }
        diveError("Extended Runtime Session invalidated: \(reasonStr), error: \(error?.localizedDescription ?? "none")")

        // 의도적 종료(stopExtendedRuntimeSession)인 경우 재시작하지 않음
        guard !isIntentionalInvalidation else {
            diveLog("ℹ️ Intentional invalidation — no restart notification posted")
            return
        }

        // v2.0.1 (감사 P1): 재시작하면 안 되는 사유 두 가지 — 둘 다 재시작이 무효화를 다시 부른다.
        //   · .sessionInProgress — 이미 다른 세션이 슬롯을 쥐고 있다. 지금 만들면 그것도 즉시 무효화된다.
        //   · .resignedFrontmost — 앱이 전면에서 내려갔다. 포그라운드 복귀(.active) 경로가 재수립한다.
        switch reason {
        case .sessionInProgress, .resignedFrontmost:
            diveLog("ℹ️ Runtime session invalidated (\(reasonStr)) — delegate does not restart")
            return
        default:
            break
        }

        // willExpire에서 이미 알림을 보냈으면 중복 방지
        guard !hasPostedRestart else { return }
        hasPostedRestart = true
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .ExtendedRuntimeSessionExpiring, object: nil)
        }
    }
}

#endif
