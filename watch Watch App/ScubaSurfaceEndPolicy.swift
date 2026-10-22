//
//  ScubaSurfaceEndPolicy.swift
//  watch Watch App
//
//  v2.0.1 (오너 결정 2026-09-13 자동 종료): 스쿠버 다이브의 수면 자동 종료 — 순수 판정.
//
//  [오너 결정] 워터락이 켜진 수면에서는 다이버가 END DIVE를 누를 수 없다. 그래서 다이브 종료를
//  두 가지로 자동 인식한다.
//    (A) 워터락 해제(크라운 길게 누르기 — watchOS 9+; 회전은 watchOS 8 이하)가 다이브를 끝낸다.
//    (B) 물 밖에 2분 이상 있으면 다이브를 끝낸다.
//  배경(빌드 147, 수영장 현장 보고): 출수 뒤 벽을 잡거나 팔을 물 밖에 걸쳐 두면 60초 종료
//  카운트다운과 'NO DEPTH SENSOR'가 함께 뜨고, 길고 거친 진동이 반복됐다. 출수 확인창(.waterExit)은
//  손목이 물에 들락날락할 때마다 새로 열리며 .notification을 울렸고, 그 창만이 거짓 '수심 없음'
//  오버레이를 가리고 있었다 — 이 파일과 함께 그 확인창은 제거됐다.
//
//  [엔지니어링 가드] 어느 쪽도 다이버가 물속일 수 있는 동안에는 종료하지 않는다.
//    · 수심 가드: calcDepth > 1.2 m(DiveThresholds.reDescentDepth)이면 (A) 해제 엣지는 거부되고
//      무장되지 않으며, 무장 창은 취소되고, (B)는 발화하지 않는다. NaN 수심은 깊은 것으로 본다.
//      물속에서 페이지를 보려고 푼 해제는 이후 수면에 올라와도 다이브를 끝내지 않는다((B)가 처리).
//    · 센서 상실 hold / 수중 재부팅 복구 대기: 둘 다 isDiving == false라 호출부가 도달하지 않지만,
//      여기서도 가장 먼저 거부한다(2차 방어선). hold의 종료는 탭 → finalizeSensorLostHold(N₂ 보상
//      포함) 또는 DidEnd만 담당한다.
//    · 감압 의무: (A)는 거부, (B)는 보류(적립 시간은 유지). 수면 감압 위반 경보(10 s .failure·칩·
//      래치)는 호출부가 물 밖 증거에서도 반복한다. 안전정지 미완료는 가드가 아니다 — 1.2 m 이내에서는
//      안전정지를 끝낼 수 없어 막으면 종료가 영영 오지 않는다(종료 시 Skipped 기록·경고 진동은 그대로).
//    · '물 밖'은 CoreMotion의 **능동 보고**만 증거다. 침묵은 증거가 아니다(ScubaSurfaceExitEvidence).
//    · v2.1 (2026-09-25, 오너 실기기 보고): **물에 들어간 적 없는 다이브**(Ready에서 액션 버튼 두 번째 누름 =
//      갑판 수동 시작)도 (A)로 끝난다. 종전 R3는 입수 이력이 없으면 판정 자체를 하지 않아, 갑판에서 워터락을
//      풀어도 다이브가 끝나지 않았다(남는 종료는 FSM 300 s 수면 자동 종료뿐). 입수 이력이 없는 다이브의 수면
//      증거는 DidEnd가 있을 수 없으므로 `isPreEntryDry` — CM이 **지금** 깊이 없는 .notSubmerged를 능동 보고하고,
//      그 뒤 물 접촉 신호가 없었고, 이번 다이브에 DidBegin이 한 번도 없었다 — 이거나 일반 물 밖 증거다.
//      atLiveSurface는 쓰지 않는다(입수 전 신선도 시계는 keep-alive가 찍어 '수면'으로 보일 뿐이다).
//      hasSubmergedThisDive는 calcDepth > 1.2 m(3 s)에서만 서므로 물속에서도 거짓일 수 있다 — 입수 직후,
//      수심 파이프라인 침묵(동작·피트니스 거부·CM 사망), 0~1.2 m 수면 유영. 그래서 '입수 이력 없음'만으로는
//      끝내지 않는다. 수심 가드·hold/복구 거부·감압 거부·10 s 무장 창은 그대로 적용되고, (B)는 입수 이력이
//      있는 다이브에만 적용한다(갑판 3분 유예 — preEntryAbortSec — 는 불변).
//    · (B)의 2분은 CM 측정마다 적립한다(UI 틱이 아니다). AOD·백그라운드로 틱이 멈춰도 부풀지 않고,
//      물 튐은 멈출 뿐 되돌리지 않으며, 5 s 이상 연속 잠김·CM 수심 > 1.2 m·15 s 침묵은 0으로 되돌린다.
//
//  [해제 엣지는 OS 레벨에서만] 앱에는 워터락 해제 API가 없다(enableWaterLock만 호출). 따라서 OS의
//  true→false는 항상 앱 바깥(크라운)에서 온다. 반면 앱 플래그(sessionController.isWaterLockActive)에는
//  사용자 동작 없이 true→false로 바뀌는 쓰기 경로가 여럿 있다(synchronize의 3 s 요청 유예 만료,
//  reconcile, 불일치 정리, 복구 정리 …). 그 플래그에서 엣지를 뽑으면 다이버가 아무것도 하지 않았는데
//  다이브가 끝나는 '유령 엣지'가 생긴다. 엣지는 vm.osWaterLockActive / WKInterfaceDevice에서만 샘플한다.
//
//  이 파일은 Foundation만 쓴다 — 뷰·센서 의존 없음. 시뮬레이터에는 시스템 워터락도 CM도 없어
//  화면으로 재현할 수 없으므로 계약은 ScubaSurfaceEndPolicyTests가 고정한다.
//

import Foundation

// MARK: - 물 밖 증거

/// v2.0.1 (오너 결정 2026-09-13 자동 종료): CM이 **지금 물 밖**이라고 말하는가 — 상태 일치로만 판단한다.
///
///   DidEnd 알림과 측정 콜백은 서로 다른 CoreMotion 스트림이고 둘 사이 지연은 측정된 적이 없다.
///   그래서 '± 몇 초 안에 함께 왔는가' 같은 시간 창을 두지 않는다(실기기에서 도달 불가가 될 수 있다 —
///   프리다이브 idle 보류가 정확히 그렇게 무력화됐었다). 대신 **최신 CM 이벤트가 DidEnd이고**, 그 뒤로
///   물 접촉 신호(수락된 수심 샘플·잠김 측정·DidBegin)가 없었고(onset 열림), 최근 5 s 안에 깊이 없는
///   .notSubmerged 측정이 왔으며, onset 시점의 원시 수심이 1.2 m 이내일 때만 참이다.
enum ScubaSurfaceExitEvidence {
    /// 깊이 없는 .notSubmerged 측정의 최대 나이 — cmReportsOutOfWater와 같은 5 s.
    static let notSubmergedMaxAge: TimeInterval = 5.0
    /// onset 시점 원시 수심의 상한 — 오너 가드와 같은 재하강 임계.
    static let maxCredibleExitDepth: Double = DiveThresholds.reDescentDepth

    struct Input: Equatable {
        /// 스쿠버 추적이 켜져 있는가(프리다이브·복구 무장 경로에서는 절대 켜지지 않는다).
        let trackingEnabled: Bool
        let secondsSinceNotSubmergedReport: TimeInterval
        /// 이번 다이브의 최신 CM 이벤트가 DidEnd인가(DidBegin이 내린다).
        let lastEventWasExit: Bool
        /// 출수 onset이 열려 있는가 — 물 접촉 신호가 오면 닫힌다.
        let exitOnsetOpen: Bool
        let depthAtExitOnset: Double
    }

    static func isOutOfWater(_ i: Input) -> Bool {
        guard i.trackingEnabled, i.exitOnsetOpen, i.lastEventWasExit else { return false }
        // 음수 나이(시계 역행)·NaN은 신선하지 않다.
        guard i.secondsSinceNotSubmergedReport >= 0,
              i.secondsSinceNotSubmergedReport <= notSubmergedMaxAge else { return false }
        // NaN/∞ 수심은 믿을 수 없는 출수다.
        guard i.depthAtExitOnset.isFinite, i.depthAtExitOnset <= maxCredibleExitDepth else { return false }
        return true
    }

    /// v2.1 (2026-09-25, 오너 실기기 보고): **입수 이력이 없는 다이브**의 '물 밖' 증거.
    ///   DidBegin이 없었으니 DidEnd도 있을 수 없다 — isOutOfWater의 DidEnd 래치 대신 '이번 다이브에 DidBegin이
    ///   한 번도 없었다'를 요구한다. 나머지는 같다: 추적 켜짐, 열린 onset(그 뒤 수락된 샘플·잠김 측정·DidBegin 없음),
    ///   5 s 이내의 깊이 없는 .notSubmerged, onset 시점 원시 수심 ≤ 1.2 m. 침묵은 증거가 아니다 —
    ///   CM이 죽었거나 동작·피트니스가 거부됐으면 보고가 없어 거짓이다.
    struct PreEntryInput: Equatable {
        let trackingEnabled: Bool
        let secondsSinceNotSubmergedReport: TimeInterval
        /// 이번 다이브에서 DidBegin을 한 번이라도 관측했는가(한 방향 래치 — 다이브 시작에서만 내린다).
        let submersionBeganThisDive: Bool
        let exitOnsetOpen: Bool
        let depthAtExitOnset: Double
    }

    static func isPreEntryDry(_ i: PreEntryInput) -> Bool {
        guard i.trackingEnabled, i.exitOnsetOpen, !i.submersionBeganThisDive else { return false }
        guard i.secondsSinceNotSubmergedReport >= 0,
              i.secondsSinceNotSubmergedReport <= notSubmergedMaxAge else { return false }
        guard i.depthAtExitOnset.isFinite, i.depthAtExitOnset <= maxCredibleExitDepth else { return false }
        return true
    }
}

// MARK: - (B) 물 밖 시간 적립

/// v2.0.1 (오너 결정 2026-09-13 자동 종료): '물 밖 2분'의 적립기 — CM 측정·이벤트 단위 순수 리듀서.
///
///   · 유효한 물 밖 측정은 직전 유효 측정 이후 간격을 더하되 한 간격에 5 s까지만 준다
///     (늦게 몰려온 백로그는 간격이 0에 가까워 오히려 덜 적립된다 — 침묵·서스펜드가 종료를 앞당길 수 없다).
///   · 물 튐(DidBegin, 잠김 측정, 미상 측정, 증거 없는 .notSubmerged)은 적립을 멈추고 **다리를 놓지 않는다**
///     — 튐 구간은 적립되지 않는다.
///   · 5 s 이상 연속 잠김, CM 수심 > 1.2 m, 두 측정 사이 15 s 초과 침묵 또는 시계 역행은 0으로 되돌린다.
enum ScubaOutOfWaterCredit {
    static let maxCreditPerGap: TimeInterval = 5
    static let silenceResetGap: TimeInterval = 15
    static let sustainedSubmersionReset: TimeInterval = 5

    enum MeasurementKind: Equatable {
        case notSubmerged
        case submerged
        case indeterminate
    }

    enum Event: Equatable {
        case cmMeasurement(at: Date, kind: MeasurementKind, depth: Double?, surfaceExitEvidence: Bool)
        case submersionBegan(at: Date)
        case submersionEnded(at: Date)
    }

    struct State: Equatable {
        var creditedSeconds: TimeInterval = 0
        var lastCreditedAt: Date? = nil
        var lastMeasurementAt: Date? = nil
        var submergedRunSince: Date? = nil
    }

    static func kind(for state: CMDepthLimitState) -> MeasurementKind {
        switch state {
        case .notSubmerged:
            return .notSubmerged
        case .submergedShallow, .submergedDeep, .approachingMaxDepth, .pastMaxDepth, .sensorDepthError:
            return .submerged
        case .unknown:
            return .indeterminate
        }
    }

    static func step(_ s: State, _ e: Event) -> State {
        var n = s
        switch e {
        case let .cmMeasurement(at, kind, depth, evidence):
            // 1. 침묵(> 15 s) 또는 시계 역행 → 0.
            if let last = n.lastMeasurementAt,
               at < last || at.timeIntervalSince(last) > silenceResetGap {
                n.creditedSeconds = 0
                n.lastCreditedAt = nil
                n.submergedRunSince = nil
            }
            // 2.
            n.lastMeasurementAt = at
            // 3. 5 s 이상 연속 잠김 → 0 (DidBegin 뒤 측정이 없다가 다음 측정에서 판정되는 경우 포함).
            if let run = n.submergedRunSince, at.timeIntervalSince(run) >= sustainedSubmersionReset {
                n.creditedSeconds = 0
                n.lastCreditedAt = nil
            }
            // 4. CM 수심 > 1.2 m → 0 (측정 종류 무관).
            if let d = depth, d.isFinite, d > DiveThresholds.reDescentDepth {
                n.creditedSeconds = 0
                n.lastCreditedAt = nil
            }
            // 5. 종류별.
            switch kind {
            case .notSubmerged where evidence:
                n.submergedRunSince = nil
                if let lastCredited = n.lastCreditedAt {
                    n.creditedSeconds += min(max(0, at.timeIntervalSince(lastCredited)), maxCreditPerGap)
                }
                n.lastCreditedAt = at
            case .notSubmerged:
                n.submergedRunSince = nil
                n.lastCreditedAt = nil
            case .submerged:
                n.lastCreditedAt = nil
                n.submergedRunSince = n.submergedRunSince ?? at
            case .indeterminate:
                n.lastCreditedAt = nil
            }
        case let .submersionBegan(at):
            n.lastCreditedAt = nil
            n.submergedRunSince = n.submergedRunSince ?? at
        case let .submersionEnded(at):
            if let run = n.submergedRunSince, at.timeIntervalSince(run) >= sustainedSubmersionReset {
                n.creditedSeconds = 0
            }
            n.submergedRunSince = nil
        }
        return n
    }
}

// MARK: - (A)+(B) 종료 판정

/// v2.0.1 (오너 결정 2026-09-13 자동 종료): 틱마다 한 번 — (A) 워터락 해제, (B) 물 밖 2분.
enum ScubaSurfaceEndPolicy {
    /// 수면 증거 없이 해제된 경우 증거를 기다리는 창(손목이 물에 잠긴 채 벽을 잡고 크라운을 길게 누른 경우).
    static let unlockArmWindow: TimeInterval = 10
    /// (B) 오너 결정: 물 밖 2분.
    static let outOfWaterEndSeconds: TimeInterval = 120

    /// OS 워터락 레벨 샘플 → 해제 엣지 래치.
    ///   출력 wasLocked는 항상 입력 isLocked, edgePending은 기존 값 OR (잠김 → 풀림).
    ///   앱의 재잠금이 뒤따라와도(F,T,T) 이미 래치된 엣지는 지워지지 않는다 — DidEnd에서 플래그가 내려간
    ///   직후 DidBegin 재잠금이 다음 틱보다 먼저 오는 경쟁을 막는다.
    static func sampleLock(wasLocked: Bool, isLocked: Bool, edgePending: Bool) -> (wasLocked: Bool, edgePending: Bool) {
        (wasLocked: isLocked, edgePending: edgePending || (wasLocked && !isLocked))
    }

    struct Input: Equatable {
        let now: Date
        let isDiving: Bool
        let isDiveEnding: Bool
        let hasSubmergedThisDive: Bool
        let sensorLostHoldActive: Bool
        let pendingUnderwaterRecovery: Bool
        let unlockEdgePending: Bool
        let osIsLocked: Bool
        let unlockArmedAt: Date?
        let calcDepth: Double
        let outOfWaterEvidence: Bool
        let atLiveSurface: Bool
        let outOfWaterCreditSeconds: TimeInterval
        /// v2.1 (2026-09-25): 입수 이력이 없는 다이브의 물 밖 증거(ScubaSurfaceExitEvidence.isPreEntryDry).
        ///   입수 이력이 있는 다이브에서는 읽지 않는다.
        let preEntryDryEvidence: Bool
        let decoRequired: Bool
    }

    enum UnlockRefusal: Equatable {
        case sensorLostHold
        case underwaterRecovery
        case depthAtUnlock
        case depthDuringWindow
        case reLockedBeforeSurfaceEvidence
        case windowExpired
        case decoObligation
    }

    enum UnlockDecision: Equatable {
        case none
        case armed
        case end
        case refused(UnlockRefusal)
    }

    enum OutOfWaterDecision: Equatable {
        case none
        case end
        case deferredForDeco
    }

    struct Output: Equatable {
        let unlock: UnlockDecision
        let outOfWater: OutOfWaterDecision
        let unlockArmedAt: Date?

        /// (A) 종료가 (B) 종료보다 우선한다.
        var endReason: DiveEndReason? {
            unlock == .end ? .waterLockReleased : (outOfWater == .end ? .outOfWaterTimeout : nil)
        }
    }

    static func decide(_ i: Input) -> Output {
        let edge = i.unlockEdgePending

        // R1/R2: hold·복구 대기는 무엇보다 먼저 거부한다(isDiving 확인보다 앞 — 거부 사유를 잃지 않게).
        if i.sensorLostHoldActive {
            return Output(unlock: edge ? .refused(.sensorLostHold) : .none, outOfWater: .none, unlockArmedAt: nil)
        }
        if i.pendingUnderwaterRecovery {
            return Output(unlock: edge ? .refused(.underwaterRecovery) : .none, outOfWater: .none, unlockArmedAt: nil)
        }
        // R3: 살아 있는 다이브만.
        //   v2.1 (2026-09-25, 오너 실기기 보고): 종전엔 입수 이력이 없으면 여기서 무판정이었다 — 갑판 수동 시작 뒤
        //   워터락을 풀어도 다이브가 끝나지 않았다. 입수 이력은 이제 '어떤 증거를 수면으로 보는가'만 가른다(R3′).
        if !i.isDiving || i.isDiveEnding {
            return Output(unlock: .none, outOfWater: .none, unlockArmedAt: nil)
        }

        let shallow = i.calcDepth.isFinite && i.calcDepth <= DiveThresholds.reDescentDepth
        // R3′: 입수 이력이 없는 다이브의 수면 증거는 CM의 능동 '물 밖' 보고뿐이다 — atLiveSurface는 쓰지 않는다
        //   (입수 전에는 keep-alive가 신선도 시계를 찍어 '살아 있는 수면'처럼 보일 뿐이다).
        let surface = i.hasSubmergedThisDive
            ? (i.outOfWaterEvidence || i.atLiveSurface)
            : (i.outOfWaterEvidence || i.preEntryDryEvidence)

        // R4: 재잠금은 무장을 조용히 취소한다.
        let armed: Date? = i.osIsLocked ? nil : i.unlockArmedAt

        // R5: 해제 판정.
        var unlock: UnlockDecision = .none
        var armedOut: Date? = nil
        if edge {
            if !shallow {
                unlock = .refused(.depthAtUnlock)
            } else if surface {
                unlock = i.decoRequired ? .refused(.decoObligation) : .end
            } else if !i.osIsLocked {
                unlock = .armed
                armedOut = i.now
            } else {
                unlock = .refused(.reLockedBeforeSurfaceEvidence)
            }
        } else if let armedAt = armed {
            let age = i.now.timeIntervalSince(armedAt)
            if !shallow {
                unlock = .refused(.depthDuringWindow)
            } else if surface {
                unlock = i.decoRequired ? .refused(.decoObligation) : .end
            } else if age < 0 || age > unlockArmWindow {
                unlock = .refused(.windowExpired)
            } else {
                unlock = .none
                armedOut = armedAt
            }
        }

        // R6: (B) — CM의 물 밖 증거만. 수면 상태(atLiveSurface)만으로는 (B)를 끝내지 않는다.
        //   입수 이력이 있는 다이브에만 — 갑판 수동 시작의 3분 유예(preEntryAbortSec)는 FSM이 지킨다.
        let outOfWater: OutOfWaterDecision
        if i.hasSubmergedThisDive && i.outOfWaterEvidence && shallow && i.outOfWaterCreditSeconds >= outOfWaterEndSeconds {
            outOfWater = i.decoRequired ? .deferredForDeco : .end
        } else {
            outOfWater = .none
        }

        return Output(unlock: unlock, outOfWater: outOfWater, unlockArmedAt: armedOut)
    }
}
