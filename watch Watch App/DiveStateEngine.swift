//
//  DiveStateEngine.swift
//  DiveComputer
//
//  통합 5-Phase 상태머신 — DiveStateMachine + DiveSessionController 상태 로직 통합
//
//  Phase 다이어그램:
//
//    [idle] ←─ Action Button ─→ [armed]
//       │                         │
//       └──── depth>entryDepth, entrySustainSec ─→│
//                                 ↓
//                             [diving]  (ascend/safetyStop/deco = AlarmEngine 내부)
//                                 │
//                    depth<surfaceDepth, surfaceConfirmSec + |v|<maxV ──→ [surfacing]
//                    depth<surfaceDepth, emergencySurfaceSec ──→          │   ↑
//                                                     │   │
//                                   depth>reDescentDepth, reDescentSustainSec ─┘
//                                   surfaceAutoEndSec auto-end ──→ [postDive]
//
//  Dead Band (0.8~1.2m): 카운터 동결 — 증가도 리셋도 안 함
//  실제 값은 DiveThresholds.deadBandLow / deadBandHigh 참조 (v4.0.7 문서 드리프트 수정)
//
//  v2.2: 실기기 안정화 — Surface Hard Override + Waterlock 조건 강화
//  v2.3: 최종 잠금 — re-descent 2s sustain + surfacing min-hold 2s

import Foundation
import Combine

#if os(watchOS)

// MARK: - Phase

/// 다이빙 상태 Phase — 5단계 단순화
/// ascend/safetyStop/deco는 AlarmEngine이 diving 내부에서 처리
enum DivePhaseV2: String, Codable, CaseIterable {
    case idle        // 수면 대기
    case armed       // Ready Mode (Action Button)
    case diving      // 수중 활동 (상승/안전정지/감압 포함)
    case surfacing   // 수면 확인 카운트다운 (3분)
    case postDive    // 다이빙 종료, 정리
}

// MARK: - PostDive Reason

/// postDive 전이 원인 — DiveMainView의 DiveEndReason에 매핑
/// DiveStateEngine이 내부적으로 설정하며, 외부에서 종료 사유를 정확히 구분 가능
enum PostDiveReason: String {
    case surfaceTimeout = "Surface auto-end"            // 3분 수면 확인 완료
    case sensorLoss = "Sensor loss"                     // 센서 유실 (fast-path 또는 absolute)
    // v2.0.1 (2026-09 감사): 이 사유를 만들던 tickDiving의 '입수 전' 분기는 도달 불가라 삭제했다
    //   (hasEverSubmerged는 `.diving` 진입에서 항상 true — tickDiving §2 주석 참조).
    //   현재 엔진은 이 값을 생성하지 않는다. case 자체는 DiveMainView의 매핑 switch 완전성을 위해 남긴다.
    case surfaceOverride = "Surface override (pre-dive)" // (현재 미생성)
    case forceEnd = "Force end"                         // forceEnd() 직접 호출
    // v1.1.4 (2026-07, 안전 리뷰 P2): STUCK-SHALLOW 페일세이프 전용 사유 — 예전엔 .surfaceTimeout으로
    //   기록돼 사고/디버그 로그에서 '센서/필터 고착 강제 종료'와 '정상 수면 자동 종료'가 구분 불가였다.
    case stuckShallow = "Stuck-shallow failsafe (depth filter frozen)"
    case unknown = "Unknown"                            // 기본값 (엔진 외부에서 종료)
}

// MARK: - Waterlock Command

/// DiveSessionController에 전달할 워터락 명령
enum WaterlockCommand {
    case none       // 변경 없음
    case enable     // 워터락 ON + 워크아웃 시작
    case disable    // 워터락 OFF + 워크아웃 종료
}

// MARK: - Tick Input / Output

/// v1.1.5 (2026-07, 외부 리뷰 P1): 출수 증거 3-상태 — Bool은 '실제 출수'와 'CM 권한 거부/미지원/
///   초기 unknown/이벤트 누락'을 구분하지 못해, 얕은 수심에 실제로 머무는 중에도(증거 부재일 뿐)
///   강제 종료가 가능했다. 자동 종료는 오직 .confirmedExited(WaterSubmersionDidEnd 실관측)에서만.
enum WaterContactEvidence: String {
    case unknown          // CM 이벤트를 아직 못 받음 — 권한 거부/미지원/앱 재실행 직후/이벤트 누락
    case submerged        // WaterSubmersionDidBegin 관측 — 물속 증거
    case confirmedExited  // WaterSubmersionDidEnd 관측 — 독립적 출수 증거 (자동 종료 허용의 유일 근거)
}

/// 상태 엔진 1Hz 입력
struct StateEngineInput {
    let depth: Double           // DepthFusionPipeline.computeDepth (Kalman only, no snap)
    let velocity: Double        // DepthFusionPipeline.velocity (m/s, 양수=하강)
    let decoRequired: Bool
    let safetyStopActive: Bool  // AlarmEngine 안전정지 진행 중
    let isDebugMode: Bool
    let isSensorUnavailable: Bool  // 센서 유실 여부
    /// v1.1.5 (2026-07, 오너 결정 "독립적 출수 증거 없이는 자동 종료 금지"): 기본값 없음 —
    ///   모든 구성 지점이 증거 상태를 명시적으로 결정해야 한다(암묵 기본이 게이트를 무력화하는 실수 방지).
    let waterContactEvidence: WaterContactEvidence
    // 안전정지를 진행 중인 의무로 보는 수심 하한(AlarmEngine.safetyStopObligationFloor) — stuck-shallow 강제 종료의
    // 의무 판정과 의무 해제 엣지의 카운터 리셋이 쓴다. 감압 정지에서 이어지는 정지는 1.5 m부터 센다.
    var safetyStopObligationFloor: Double = DiveThresholds.safetyStopDepthRange.lowerBound
}

/// 상태 엔진 1Hz 출력
struct StateEngineOutput {
    let transition: (from: DivePhaseV2, to: DivePhaseV2)?
    let waterlockCommand: WaterlockCommand
    let isWaterlockReleaseSafe: Bool
}

// MARK: - DiveStateEngine

/// 통합 다이빙 상태 엔진
///
/// DiveStateMachine (6-phase) + DiveSessionController (state logic) 통합
/// 모든 임계값은 DiveThresholds 참조
///
/// v2.2: Surface Hard Override — velocity 무관 강제 surfacing 전환
///       Waterlock Release 조건 강화 — surfacing + hasEverSubmerged 필수
/// v2.3: Re-descent 2s sustain — 경계값 순간 초과로 diving 복귀 방지
///       Surfacing min-hold 2s — 진입 직후 releaseSafe 카운트 지연
@MainActor
final class DiveStateEngine: ObservableObject {
    private struct TransitionProfile {
        let entryDepth: Double
        let entryResetDepth: Double
        let entrySustainSec: Int
        let entryMinVelocity: Double
        let surfaceDepth: Double
        let surfaceConfirmSec: Int
        let surfaceConfirmMaxVelocity: Double
        let emergencySurfaceSec: Int
        let surfaceAutoEndSec: Int
        let reDescentDepth: Double
        let reDescentSustainSec: Int
        let surfacingMinHoldSec: Int
    }

    // MARK: - Published State

    @Published private(set) var phase: DivePhaseV2 = .idle
    @Published private(set) var previousPhase: DivePhaseV2 = .idle
    @Published private(set) var surfacingSeconds: Int = 0
    @Published private(set) var hasEverSubmerged: Bool = false

    /// v4.0: UI에서 stuck-shallow 진행 시간 조회 (수동 end 다이얼로그 트리거용)
    /// stuckShallowDivingCounter는 private이므로 별도 노출.
    var stuckShallowDivingSecondsForUI: Int { stuckShallowDivingCounter }
    // 직전 틱에 이 엔진이 본 stuck-shallow 의무 — 종료 확인창이 '의무가 방금 풀린 틱'을 알아보는 데 쓴다.
    var stuckObligationPendingAtLastTick: Bool { wasStuckObligationPending }

    // stuck-shallow 종료 확인창을 이 틱에 열어도 되는가(DiveMainView.tick1s). 확인창 판정은 FSM 틱보다 앞에서 돈다 —
    // 의무가 방금 풀린 틱에 열면 FSM이 그 틱에 카운터를 지우기 전이라, 정지를 조용히 마친 다이버에게 쌓인 카운터로 확인창이 뜬다.
    static func stuckShallowPromptOpens(phaseIsDiving: Bool, depth: Double, stuckSeconds: Int,
                                        obligationPending: Bool, obligationPendingAtLastTick: Bool) -> Bool {
        phaseIsDiving && depth < 5.0 && stuckSeconds >= 60 && !obligationPending && !obligationPendingAtLastTick
    }

    /// v1.1.5 (2026-07): stuck-shallow 확인창에서 '계속 다이빙'을 명시 선택한 순간 카운터를 리셋 —
    ///   새 관찰 창(stuckShallowTimeoutSec)을 부여한다. 기존엔 버튼을 눌러도 엔진 카운터가 계속 누적돼
    ///   수십 초 뒤 강제 종료가 그대로 발화했다(사용자 선택 무시). Crown 해제+탭이 필요한 의도적 행위이므로
    ///   진짜 필터 고착 시 복구가 한 사이클 지연되는 대가는 수용(탈출 보장 유지).
    func resetStuckShallowCounter() {
        stuckShallowDivingCounter = 0
    }

    /// 마지막 postDive 전이 원인 — tick()에서 자동 설정
    /// DiveMainView에서 endDive(reason:) 매핑 시 참조
    @Published private(set) var lastPostDiveReason: PostDiveReason = .unknown

    // MARK: - Internal Counters

    /// 다이빙 진입 카운터 — depth > 1.4m 지속 시간
    private var entryCounter: Int = 0

    /// 수면 확인 카운터 — depth < 0.6m + |velocity| < 0.08 지속 시간
    private var surfaceCounter: Int = 0

    /// 비상 수면 카운터 — depth < 0.6m 절대 지속 시간 (속도 무관)
    /// v2.2: Surface Hard Override — velocity 조건 완전 무시
    private var emergencyCounter: Int = 0

    /// v2.3: 재하강 카운터 — surfacing 상태에서 depth > 1.4m 지속 시간
    /// 순간 초과 방지: 최소 2초 유지해야 diving 복귀
    private var reDescentCounter: Int = 0

    /// 워터락 해제 안전 카운터 — 해제 조건 연속 충족 시간
    private var waterlockReleaseCounter: Int = 0

    /// 센서 유실 자동 종료 카운터 (near-zero depth + unavailable)
    private var sensorLossCounter: Int = 0

    /// 센서 유실 절대 타임아웃 카운터 (수심 무관, unavailable만으로 카운트)
    /// v2.8: stale depth hold로 수심이 고정되어도 다이빙 종료 보장
    private var sensorLossAbsoluteCounter: Int = 0

    /// v2.9: 센서 고착 카운터 — surfacing에서 depth가 2.0~3.0m에 멈춘 경우
    private var stuckShallowCounter: Int = 0

    /// v4.0 (Apr 27): diving 상태에서 stuck-shallow 감지 카운터.
    /// 실제 해양 다이빙에서 발견된 버그: 수면 복귀 후 depth가 2.4m에 stuck →
    /// surfaceConfirmDepth(0.6m)에 도달 못 해 .diving에서 영원히 빠져나가지 못함.
    /// → diving 상태에서도 직접 stuck 감지 (얕은 수심 + 속도≈0이 stuckShallowTimeoutSec(v1.1.5: 150초) 지속) → postDive 강제 전환.
    private var stuckShallowDivingCounter: Int = 0

    /// v1.1.4 (2026-06, SAFETY): 직전 tick에 '정지 수심대(>=3.0m) 의무'가 걸려 있었는지.
    /// 안전정지/감압이 정지 수심대에서 막 완료(해제)되는 엣지를 잡아 stuckShallowDivingCounter를
    /// 리셋하기 위함 — 누적 카운터로 인한 '완료 즉시 3m 강제종료' 버그 방지. (tickDiving §4 참조)
    private var wasStuckObligationPending: Bool = false

    /// v4.0.1 (Apr 28): postDive 절대 타임아웃 카운터 (depth 무관).
    /// audit 결과 발견된 버그: postDiveSettlingCounter는 depth<0.6m 조건에서만 증가.
    /// 만약 watch에 물기/이슬이 남아 sensor가 0.7~1.1m로 오인하면 카운터 무한 리셋 → 영원히 postDive에 갇힘.
    /// 해결: depth 무관, postDive 진입 후 5분 (300초) 절대 경과 시 강제 .idle 복귀.
    private var postDiveAbsoluteCounter: Int = 0

    /// v4.0.9 (May 13): wall-clock 기반 postDive timeout — background로 1Hz tick이 멈춰도
    /// foreground 복귀 시 실제 경과 시간으로 즉시 force-idle 가능.
    /// counter(tick 기반)와 wall-clock 중 먼저 도달하는 쪽이 트리거.
    private var postDiveEnteredAt: Date? = nil

    /// v3.3: postDive 정착 카운터 — postDive 상태에서 수면 유지 후 idle로 자동 전환
    /// 이전 버그: postDive → idle 전환이 없어 2회차 다이빙 불가 (앱 재시작 필요)
    private var postDiveSettlingCounter: Int = 0

    /// 마지막 전이 이유 (디버그 로그용)
    private(set) var lastTransitionReason: String = ""

    private func profile() -> TransitionProfile {
        return TransitionProfile(
            entryDepth: DiveThresholds.diveEntryDepth,
            entryResetDepth: DiveThresholds.diveEntryResetDepth,
            entrySustainSec: DiveThresholds.diveEntrySustainSec,
            entryMinVelocity: DiveThresholds.diveEntryMinVelocity,
            surfaceDepth: DiveThresholds.surfaceConfirmDepth,
            surfaceConfirmSec: DiveThresholds.surfaceConfirmSec,
            surfaceConfirmMaxVelocity: DiveThresholds.surfaceConfirmMaxVelocity,
            emergencySurfaceSec: DiveThresholds.emergencySurfaceSec,
            surfaceAutoEndSec: DiveThresholds.surfaceAutoEndSec,
            reDescentDepth: DiveThresholds.reDescentDepth,
            reDescentSustainSec: DiveThresholds.reDescentSustainSec,
            surfacingMinHoldSec: DiveThresholds.surfacingMinHoldSec
        )
    }

    // MARK: - Public API

    /// 1Hz 상태 엔진 tick
    ///
    /// - Parameter input: 현재 센서/계산 상태
    /// - Returns: 전이 결과 + 워터락 명령 + 해제 안전 여부
    func tick(_ input: StateEngineInput) -> StateEngineOutput {
        var transition: (from: DivePhaseV2, to: DivePhaseV2)? = nil
        var waterlockCmd: WaterlockCommand = .none

        switch phase {
        case .idle:
            transition = tickIdle(input)

        case .armed:
            transition = tickArmed(input)

        case .diving:
            transition = tickDiving(input)

        case .surfacing:
            transition = tickSurfacing(input)

        case .postDive:
            transition = tickPostDive(input)
        }

        // 전이 실행
        if let t = transition {
            performTransition(from: t.from, to: t.to)

            // 워터락 명령 결정
            if t.to == .diving && t.from != .surfacing {
                // 새 다이빙 진입 (surfacing→diving 재하강은 워터락 이미 ON)
                waterlockCmd = .enable
            } else if t.to == .postDive {
                waterlockCmd = .disable
            }
        }

        // 워터락 해제 안전 판정
        let releaseSafe = evaluateWaterlockReleaseSafe(input)

        return StateEngineOutput(
            transition: transition,
            waterlockCommand: waterlockCmd,
            isWaterlockReleaseSafe: releaseSafe
        )
    }

    /// Action Button에 의한 Ready Mode 진입
    func armForDive() {
        guard phase == .idle else { return }
        performTransition(from: .idle, to: .armed, reason: "Action Button — Ready Mode")
    }

    /// Ready Mode 취소
    func cancelArmed() {
        guard phase == .armed else { return }
        performTransition(from: .armed, to: .idle, reason: "Ready Mode cancelled")
    }

    /// 강제 다이빙 종료 (endDive 파이프라인의 FSM 정리용 — 실제 호출은 항상 명시 사유를 넘긴다)
    /// - Parameter reason: 종료 사유 (상태 전이 로그에 기록). v1.1.4: 미배선 'Action Button 3s' 기본 문구 제거.
    func forceEnd(reason: String = "Force end (unified endDive pipeline)") {
        guard phase == .diving || phase == .surfacing else { return }
        lastPostDiveReason = .forceEnd
        performTransition(from: phase, to: .postDive, reason: reason)
    }

    /// v5 r (2026-05-29): 즉시 .diving 진입 (sustain 우회) — 두 용도:
    ///   (1) Action Button 2회차 수동 다이브 시작(화면 안내 "액션 버튼 → 다이빙"과 일치),
    ///   (2) debug 패널 수심 점프 시 즉시 진입.
    func forceEnterDiving(reason: String = "Manual start") {
        guard phase != .diving else { return }
        performTransition(from: phase, to: .diving, reason: reason)
    }

    /// v4.0.1 (Apr 28): 워치 재부팅 / 앱 재시작 후 이전 phase 복원
    /// DiveSessionController.restoreFromPersistence()에서 호출.
    /// 원래는 phase가 항상 .idle로 시작 → 수중 재부팅 시 surfacing 카운트다운 등 손실.
    /// 이 메서드는 영속된 phase를 직접 rehydrate하여 끊김 없는 복구 보장.
    /// 안전성: hasEverSubmerged도 함께 복원 (재하강 로직에 필수).
    func restorePhase(_ savedPhase: DivePhaseV2, hasEverSubmerged: Bool, surfacingSeconds: Int = 0) {
        // 비정상 상태 방어: idle/armed 복원은 거부 (시작 시점 자연 전이로 충분)
        guard savedPhase == .diving || savedPhase == .surfacing || savedPhase == .postDive else {
            return
        }
        self.previousPhase = .idle
        self.phase = savedPhase
        self.hasEverSubmerged = hasEverSubmerged
        self.surfacingSeconds = max(0, surfacingSeconds)
        // 카운터들은 새로 시작 (이전 카운트는 신뢰할 수 없음)
        resetCounters()
        // v4.0.9: postDive로 복원 시 wall-clock 시작점도 설정.
        // 이전엔 performTransition만 set하므로 restorePhase 경로에서 wall-clock 안전망이 무효였음.
        if savedPhase == .postDive {
            postDiveEnteredAt = Date()
        }
        diveLog("[StateEngine] 🔄 Phase restored: \(savedPhase.rawValue) (submerged=\(hasEverSubmerged), surfacingSec=\(surfacingSeconds))")
    }

    /// 완전 리셋 (새 세션)
    func reset() {
        phase = .idle
        previousPhase = .idle
        surfacingSeconds = 0
        hasEverSubmerged = false
        lastTransitionReason = ""
        lastPostDiveReason = .unknown
        resetCounters()
    }

    /// 현재 phase가 수중(다이빙 중)인지
    var isDivingPhase: Bool {
        phase == .diving || phase == .surfacing
    }

    // MARK: - Phase Tick Handlers

    /// idle → diving: depth > entryDepth for entrySustainSec + velocity > entryMinVelocity
    private func tickIdle(_ input: StateEngineInput) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        return evaluateDiveEntry(input, fromPhase: .idle)
    }

    /// armed → diving: same as idle
    private func tickArmed(_ input: StateEngineInput) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        return evaluateDiveEntry(input, fromPhase: .armed)
    }

    /// diving → surfacing: 수면 확인 (다중 조건)
    /// diving → postDive: 센서 유실 자동 종료
    ///
    /// v2.2: Surface Hard Override — emergency 경로가 velocity 무관으로
    ///       surfaceConfirmDepth 이하 8초 지속 시 강제 surfacing
    private func tickDiving(_ input: StateEngineInput) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        let p = profile()
        // ── 입수 이력 추적 ──
        if !hasEverSubmerged && input.depth > p.entryDepth {
            hasEverSubmerged = true
        }

        // ── 1. 정상 수면 확인 (조건부) ──
        // depth < 0.6m + |velocity| < 0.08m/s → 6초 지속
        if input.depth < p.surfaceDepth {
            let velocityStable = abs(input.velocity) < p.surfaceConfirmMaxVelocity

            if velocityStable && hasEverSubmerged {
                surfaceCounter += 1
                if surfaceCounter >= p.surfaceConfirmSec {
                    surfaceCounter = 0
                    lastTransitionReason = "Surface confirmed: depth<\(p.surfaceDepth)m + stable \(p.surfaceConfirmSec)s"
                    return (from: .diving, to: .surfacing)
                }
            }
            // velocity 불안정이어도 emergencyCounter는 따로 증가

        } else if input.depth > p.entryDepth {
            // 확실히 수중 — 카운터 리셋
            surfaceCounter = 0
        }
        // Dead band (1.0~1.4m): surfaceCounter 동결

        // ── 2. Surface Hard Override (v2.2) ──
        // velocity 완전 무시, depth만으로 강제 surfacing
        // 실기기에서 velocity 노이즈로 정상 경로 실패 시 8초 후 강제 전환
        if input.depth < p.surfaceDepth {
            emergencyCounter += 1
            // v2.0.1 (2026-09 감사): **입수 전 중단 분기는 도달 불가라 삭제했다.**
            //   tickDiving은 phase == .diving일 때만 돈다. `.diving` 진입 경로는 performTransition 하나뿐이고,
            //   .surfacing이 아닌 곳에서 들어오면 거기서 hasEverSubmerged가 반드시 true가 된다
            //   (evaluateDiveEntry·forceEnterDiving[액션 버튼 수동 시작·Ready 자동 시작·디버그 점프]·restorePhase 전부).
            //   그래서 v2.0이 넣은 `hasEverSubmerged ? 8초 : 180초` 삼항의 거짓 가지는 단 한 번도 실행된 적이 없다.
            //
            //   [플래그를 '정직하게' false로 두면 안 되는 이유] 같은 플래그를 §1(수면 확정)·§4(STUCK-SHALLOW
            //   강제 종료)·evaluateWaterlockReleaseSafe가 함께 읽는다. 수동 시작을 '입수 아님'으로 표시하면
            //   수심이 0.6~1.2 m에 고착된 다이브에서 자동 종료가 하나도 남지 않는다(§1·§2는 < 0.6 m를 요구).
            //   v4.0 실해양 필드 버그('출수 후 2.4 m 고착 → 영원히 .diving')를 밴드만 옮겨 재현하는 셈이고,
            //   ScubaSurfaceEndPolicy도 R3에서 입수 이력이 없으면 무판정이라 탈출구가 아니다.
            //
            //   [그럼 오너가 요청한 '입수 전 3분'은 누가 주는가] .surfacing이다. 갑판 수동 시작은 6초 뒤 §1로
            //   .surfacing이 되고, 거기서 surfaceAutoEndSec(300초)까지 종료되지 않는다 — 요구치
            //   preEntryAbortSec(180초)보다 길다(실측 305틱). PreEntryAbortWindowTests가 엔진을 직접 돌려 고정한다.
            //   (CM이 침묵하는 구성에서는 아래 §3 센서 유실이 먼저 끝낸다 — 알려진 한계이고 오너 결정 대상이다.
            //    §3에 입수 이력 게이트를 다는 '수리'는 살아 있는 안전망을 끄는 것이므로 금지.)
            if emergencyCounter >= p.emergencySurfaceSec {
                emergencyCounter = 0
                lastTransitionReason = "Surface hard override: depth<\(p.surfaceDepth)m for \(p.emergencySurfaceSec)s (velocity ignored)"
                return (from: .diving, to: .surfacing)
            }
        } else {
            emergencyCounter = 0
        }

        // ── 3. 센서 유실 자동 종료 ──
        if input.isSensorUnavailable {
            // 3a. Fast-path: 센서 유실 + near-zero depth → 15초 후 종료
            // v1.1.7 (2026-09 감사): 아래 3b(absolute timeout)에는 감압/안전정지 의무 가드가 있는데
            //   이 fast-path에는 없어, 같은 '얕은 수심 + 센서 유실' 상황에서 15초 경로는 종료하고
            //   60초 경로는 거부하는 비대칭이 있었다. 3b의 판정 논리("의무 중에는 종료 금지 —
            //   수중/의무 상태에서 조직·감압 계산이 끊기면 안 됨")가 여기에도 그대로 적용된다.
            let fastPathObligationPending = input.decoRequired
                || (input.safetyStopActive && input.depth >= DiveThresholds.safetyStopDepthRange.lowerBound)
            if input.depth < p.surfaceDepth && !fastPathObligationPending {
                sensorLossCounter += 1
                if sensorLossCounter >= DiveThresholds.sensorLossAutoEndSec {
                    sensorLossCounter = 0
                    sensorLossAbsoluteCounter = 0
                    lastPostDiveReason = .sensorLoss
                    lastTransitionReason = "Sensor loss auto-end: unavailable + near-zero depth for \(DiveThresholds.sensorLossAutoEndSec)s"
                    return (from: .diving, to: .postDive)
                }
            } else {
                sensorLossCounter = 0
            }

            // 3b. Absolute timeout: 센서 유실 60초 누적 후 종료 — 단, 얕은 수심 + 의무 없음일 때만 발화.
            // v2.8: stale depth hold(Fix 1)로 수심이 깊게 고정될 수 있으므로 과거엔 수심 무관 강제 종료였음.
            // P1 (SAFETY-CRITICAL): 수심 고정값이 깊은데(=AT DEPTH) 종료하면 deco/조직 계산이 수중에서 중단됨.
            //   v4.1 STUCK-SHALLOW 가드와 동일 논리로, absolute timeout도 last-known depth가 surfaceDepth 미만이고
            //   감압/안전정지 의무가 없을 때만 .postDive 전환. 카운터는 계속 누적해 얕아지는 즉시 발화(영구 고착 방지).
            //   깊게 고정된 채 센서가 영영 안 돌아오면 다이빙 유지(보수적: 수중/의무 중 종료 금지). 수동 종료는 가능.
            sensorLossAbsoluteCounter += 1
            let sensorLossObligationPending = input.decoRequired
                || (input.safetyStopActive && input.depth >= DiveThresholds.safetyStopDepthRange.lowerBound)
            if sensorLossAbsoluteCounter >= DiveThresholds.sensorLossAbsoluteTimeoutSec
                && input.depth < p.surfaceDepth && !sensorLossObligationPending {
                sensorLossAbsoluteCounter = 0
                sensorLossCounter = 0
                lastPostDiveReason = .sensorLoss
                lastTransitionReason = "Sensor loss absolute timeout: unavailable for \(DiveThresholds.sensorLossAbsoluteTimeoutSec)s + shallow (depth \(String(format: "%.1f", input.depth))m < \(p.surfaceDepth)m, no obligation)"
                return (from: .diving, to: .postDive)
            }
        } else {
            sensorLossCounter = 0
            sensorLossAbsoluteCounter = 0
        }

        // ── 4. v4.0 STUCK-SHALLOW 안전망 (CRITICAL) ──
        // 실해양 테스트에서 발견된 버그: 수면 복귀 후 depth=2.4m stuck → 영원히 .diving에 갇힘.
        // 원인: depth 필터의 surfaceOffset이 freeze 상태에서 빠져나오지 못함 +
        //       state engine의 surfaceConfirmDepth=0.6m에 도달 못 함.
        //
        // v4.0.1 (Apr 28): audit 결과 반영 — 더 강건하게 + false-positive 방지
        //   - depth gate 3m → 5m: 필터가 3.5m에 oscillating 갇혀도 catch (안전 정지 5m 전후 케이스 커버)
        //   - velocity gate 0.08 → 0.05 m/s: 실 다이버 호흡으로 인한 ±0.3m 진동(rate ~0.1 m/s)과 명확히 구분
        //   - 타임아웃 유지: v1.1.5에서 90→150초(DiveThresholds.stuckShallowTimeoutSec) — 풀 강습/호버링 등
        //     '진짜 정지 다이버'도 조건 충족 가능함이 확인돼, UI 확인창(60s 트리거+60s 카운트다운)이
        //     반드시 먼저 보이도록 상향. 여전히 워터락 감금 방지 페일세이프로 유지
        //
        // 안전성 검토:
        // - 정상 다이빙 시 5m 이내에서도 호흡으로 ±0.05~0.1 m/s 자연 변동 → 카운터 리셋
        // - 안전 정지 (5m, 3분 정지) 시점에도 호흡 변동으로 |v|<0.05가 타임아웃 내내 연속 발생 거의 불가
        // - hasEverSubmerged 체크로 입수 전 워터락 트리거 방지
        // - 만약 false-trigger가 발생해도: 다이버는 5m 이내에 있으므로 안전 (감압 의무 X)
        // v4.0.9 (May 13): velocity gate hysteresis 추가.
        // 호흡 oscillation으로 |v|이 0.04~0.06 범위에서 흔들리면 카운터가 매 tick 리셋되어 timeout 영영 미달성 가능.
        // → 60s 이상 누적된 경우 velocity gate를 0.05 → 0.10으로 완화. 진짜 stuck은 통과, 호흡 노이즈도 흡수.
        // v4.1 (SAFETY-CRITICAL): 감압 의무/안전 정지 진행 중에는 STUCK-SHALLOW 강제 종료 금지.
        // 다이버가 3m 안전 정지 또는 감압 정지에서 타임아웃 내내 가만히 떠 있으면(|v|<gate)
        // 이 안전망이 다이빙을 종료시켜 deco/tissue 계산이 의무 도중 중단되는 버그.
        // input.decoRequired / input.safetyStopActive는 호출부(DiveMainView.tick1s)에서 채워짐.
        // 카운터는 계속 증가시켜 의무 해제 직후 즉시 트리거 가능(stuck 복구 지연 최소화).
        // v4.1.1 (regression fix): safetyStopActive는 '실제 정지 수심(>=3.0m)'에서만 블로킹한다.
        //   3m 미만에서 센서가 stuck되면 안전정지가 too-shallow로 동결돼 isCompleted가 영영 false →
        //   safetyStopActive가 영구 true가 되어 이 페일세이프를 무한 억제(원래 'diving 영구 고착' 재현).
        //   3m 미만에선 정당한 안전정지가 진행될 수 없으므로 블로킹 해제 → 트랩 차단.
        //   decoRequired는 off-gassing으로 자가 해제되므로 그대로 둠(영구 고착 없음, 긴 데코정지 보호).
        //   하한은 엔진이 정한다(safetyStopObligationFloor): 감압 정지에서 이어지는 정지는 1.5 m부터 센다 — 3 m 정지를
        //   2.7 m에서 하는 다이버의 정지가 의무에서 빠지면 종료 확인창이 정지 카드 위로 뜬다. 그 아래로 고착된 정지는 의무가 아니다.
        let obligationPending = input.decoRequired
            || (input.safetyStopActive && input.depth >= input.safetyStopObligationFloor)

        // v1.1.4 (2026-06, SAFETY-CRITICAL — 사용자 보고 버그):
        //   증상: 3m 안전정지가 '완료'되는 즉시 다이빙이 .postDive로 종료되고 워터락이 수중에서 풀림.
        //   원인: 안전정지 3분 내내 (depth<5 + |v|<gate)가 참이라 stuckShallowDivingCounter가 타임아웃을
        //         훌쩍 넘게 누적되는데, 완료 순간 safetyStopActive→false로 obligationPending이 풀려
        //         바로 아래 force-end가 그 즉시 발화(누적 카운터 때문에 단 1틱 만에 종료).
        //   수정: 의무가 '정지 수심대(>=3.0m)'에서 해제되는 엣지에 카운터를 리셋한다. 다이버는 실제로
        //         그 수심에 있고 곧 상승하므로, 해제 '이후' 새로 타임아웃만큼 정지 상태가 재확인돼야만 종료된다.
        //         정상 상승 시 |v|>gate로 카운터가 리셋되어 종료되지 않고, 수면 0m 도달 시 정상 surfacing
        //         경로로만 종료된다. 센서 고착 영역(<3.0m)에서의 의무 해제는 리셋하지 않아 즉시 발화 유지
        //         (testC/E·영구 고착 방지 불변).
        if wasStuckObligationPending && !obligationPending
            && input.depth >= input.safetyStopObligationFloor {
            stuckShallowDivingCounter = 0
        }
        wasStuckObligationPending = obligationPending

        let velocityGate: Double = stuckShallowDivingCounter >= 60 ? 0.10 : 0.05
        if hasEverSubmerged && input.depth < 5.0 && abs(input.velocity) < velocityGate {
            stuckShallowDivingCounter += 1
            // v1.1.5 (2026-07, 오너 결정 개정 — 3-상태): 강제 종료는 오직 .confirmedExited
            //   (WaterSubmersionDidEnd 실관측 = 독립적 출수 증거)에서만 발화한다.
            //   .submerged(물속 증거)와 .unknown(권한 거부/미지원/이벤트 누락 — 증거 부재)은 모두 보류 —
            //   증거 '부재'를 출수로 간주해 얕은 수심의 진짜 다이버를 종료하던 Bool 구현의 결함 수정.
            //   원래 필드 버그(출수 후 필터 2.4m 고착)는 출수 시 DidEnd가 발화해 .confirmedExited →
            //   기존대로 발화(페일세이프 유지). DidEnd를 놓친 엣지에서는 자동 종료가 영구 보류되지만
            //   수동 종료(Crown 해제+더블탭)·수면 surfacing 경로·~2분 주기 UI 리마인더가 살아 있다.
            if stuckShallowDivingCounter >= DiveThresholds.stuckShallowTimeoutSec && !obligationPending
                && input.waterContactEvidence == .confirmedExited {
                stuckShallowDivingCounter = 0
                lastPostDiveReason = .stuckShallow   // v1.1.4: 정상 수면 종료와 로그 구분(사고 분석용)
                lastTransitionReason = "STUCK-SHALLOW in diving: depth=\(String(format: "%.1f", input.depth))m, |v|<\(velocityGate) for \(DiveThresholds.stuckShallowTimeoutSec)s — depth filter likely stuck, force-end dive"
                return (from: .diving, to: .postDive)
            }
        } else {
            // 깊어졌거나 속도가 회복되면 카운터 리셋
            stuckShallowDivingCounter = 0
        }

        return nil
    }

    /// surfacing: 수면 카운트다운 (3분) / 재하강 감지
    ///
    /// v2.3: 재하강은 profile의 sustainSec 이상 유지 시에만 복귀
    private func tickSurfacing(_ input: StateEngineInput) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        let p = profile()
        // ── v2.3: 재하강 — depth > 1.4m, 최소 2초 유지 시 diving 복귀 ──
        // 경계값 순간 초과(1틱)로 surfacing→diving 토글 완전 차단
        if input.depth > p.reDescentDepth {
            reDescentCounter += 1
            if reDescentCounter >= p.reDescentSustainSec {
                reDescentCounter = 0
                surfacingSeconds = 0
                lastTransitionReason = "Re-descent: depth>\(p.reDescentDepth)m for \(p.reDescentSustainSec)s"
                return (from: .surfacing, to: .diving)
            }
        } else {
            reDescentCounter = 0
        }

        // ── 수면 카운트다운 ──
        // v3.1: surfaceAutoEndDepth (1.0m) — 사용자 요청으로 얕은 수심 기준 복원
        //   센서 잔류값(1.4m 등) 문제는 아래 stuck-shallow 감지(stuckShallowTimeoutSec 타임아웃)로 방어
        if input.depth < DiveThresholds.surfaceAutoEndDepth {
            surfacingSeconds += 1
            if surfacingSeconds >= p.surfaceAutoEndSec {
                lastPostDiveReason = .surfaceTimeout
                lastTransitionReason = "Surface auto-end: depth<\(DiveThresholds.surfaceAutoEndDepth)m for \(p.surfaceAutoEndSec)s"
                return (from: .surfacing, to: .postDive)
            }
        }

        // ── v3.1: 센서 고착 감지 (depth 1.0~2.2m 불감대에 멈춤) ──
        // surfaceAutoEndDepth(1.0m) ~ reDescentDepth+1.0m(2.2m) 범위에 걸리면
        // stuckShallowSurfacingTimeoutSec(90초) 후 출수 확정 시 종료 — 실 하드웨어 HK 센서 잔류값 대응
        // v1.1.5 (2026-07): diving 경로의 150s 상향(가시적 확인창 보장용)에 동반 지연시키지 않도록
        //   상수 분리 — 이 경로는 UI 확인창이 없고(다이버가 이미 물 밖일 가능성) 원래 지연 90s 유지.
        if input.depth >= DiveThresholds.surfaceAutoEndDepth && input.depth <= p.reDescentDepth + 1.0 {
            stuckShallowCounter += 1
            // v4.1 (SAFETY): 감압 의무 진행 중에는 surfacing STUCK-SHALLOW 강제 종료도 보류(diving 가드와 일관).
            //   v4.1.1: safetyStopActive는 실제 정지 수심(>=3.0m)에서만 블로킹 — stuck-shallow 영구 고착 방지.
            //   (이 surfacing 밴드는 1~2.2m라 사실상 safetyStopActive는 미블로킹, decoRequired만 자가해제까지 보류.)
            // v1.1.6 (2026-08, SAFETY): surfacing은 재하강 가능한 수중 상태이므로 수심 잔류값과
            //   타임아웃만으로 postDive를 확정하지 않는다. diving의 stuck-shallow 경로와 같이
            //   WaterSubmersionDidEnd의 독립적 출수 증거가 있을 때만 자동 종료한다. .unknown/.submerged에서는
            //   Crown+사용자 확인의 수동 종료 경로를 그대로 유지한다.
            if stuckShallowCounter >= DiveThresholds.stuckShallowSurfacingTimeoutSec
                && !(input.decoRequired || (input.safetyStopActive && input.depth >= DiveThresholds.safetyStopDepthRange.lowerBound))
                && input.waterContactEvidence == .confirmedExited {
                stuckShallowCounter = 0
                lastPostDiveReason = .stuckShallow   // v1.1.4: 정상 수면 종료와 로그 구분(사고 분석용)
                lastTransitionReason = "Stuck shallow timeout: depth ~\(String(format: "%.1f", input.depth))m for \(DiveThresholds.stuckShallowSurfacingTimeoutSec)s"
                return (from: .surfacing, to: .postDive)
            }
        } else {
            stuckShallowCounter = 0
        }

        // ── v2.8: 센서 유실 fast-path ──
        if input.isSensorUnavailable {
            // Fast-path: near-zero depth + 센서 유실 → 15초 후 종료
            // v2.0.1 (감사 P3): diving 경로(:422-424)와 절대 타임아웃(아래)에는 있는 의무 가드가
            //   여기에만 없었다. 감압 의무를 진 채 수면에 도달하면 phase는 .surfacing이고,
            //   DiveMainView가 10초마다 반복하는 '감압 위반' 강한 햅틱+위험 칩이 그 순간의 안전 채널이다.
            //   수면에서 CM이 침묵하고 HK도 멈추는 것은 흔한데(둘 다 물 밖), 그때 15초 만에 종료되면
            //   그 반복 경보가 끊긴다. 카운터는 계속 누적해 의무가 풀리는 즉시 발화한다(절대 타임아웃과 동일 관례).
            let fastPathObligationPending = input.decoRequired
                || (input.safetyStopActive && input.depth >= DiveThresholds.safetyStopDepthRange.lowerBound)
            if input.depth < p.surfaceDepth && !fastPathObligationPending {
                sensorLossCounter += 1
                if sensorLossCounter >= DiveThresholds.sensorLossAutoEndSec {
                    sensorLossCounter = 0
                    sensorLossAbsoluteCounter = 0
                    lastPostDiveReason = .sensorLoss
                    lastTransitionReason = "Sensor loss during surfacing: unavailable + near-zero depth for \(DiveThresholds.sensorLossAutoEndSec)s"
                    return (from: .surfacing, to: .postDive)
                }
            } else {
                sensorLossCounter = 0
            }

            // Absolute timeout: 센서 유실 60초 누적 → 단, 얕은 수심 + 의무 없음일 때만 강제 종료.
            // P1 (SAFETY-CRITICAL): surfacing은 재하강 가능 — 깊게 고정된 stale depth에서 종료하면
            //   수중에서 deco/조직 계산이 멈춤. diving 경로와 동일하게 surfaceDepth 미만 + 의무 없음 게이트.
            //   카운터는 계속 누적해 얕아지는 즉시 발화(영구 고착 방지).
            sensorLossAbsoluteCounter += 1
            let sensorLossObligationPending = input.decoRequired
                || (input.safetyStopActive && input.depth >= DiveThresholds.safetyStopDepthRange.lowerBound)
            if sensorLossAbsoluteCounter >= DiveThresholds.sensorLossAbsoluteTimeoutSec
                && input.depth < p.surfaceDepth && !sensorLossObligationPending {
                sensorLossAbsoluteCounter = 0
                sensorLossCounter = 0
                lastPostDiveReason = .sensorLoss
                lastTransitionReason = "Sensor loss absolute timeout (surfacing): unavailable for \(DiveThresholds.sensorLossAbsoluteTimeoutSec)s + shallow (depth \(String(format: "%.1f", input.depth))m, no obligation)"
                return (from: .surfacing, to: .postDive)
            }
        } else {
            sensorLossCounter = 0
            sensorLossAbsoluteCounter = 0
        }

        return nil
    }

    /// postDive → idle: 수면 정착 60초 후 자동 전환 (v3.3 추가)
    /// postDive → diving: 재다이빙 (depth > 1.4m for 3s)
    private func tickPostDive(_ input: StateEngineInput) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        let p = profile()

        // v3.3: 수면 정착 카운터 — 60초 동안 수면 유지 시 idle로 자동 전환
        // 이전 버그: postDive → idle 전환 없음 → armForDive() 차단 → 2회차 다이빙 불가
        if input.depth < p.surfaceDepth {
            postDiveSettlingCounter += 1
            if postDiveSettlingCounter >= DiveThresholds.postDiveToIdleSec {
                postDiveSettlingCounter = 0
                postDiveAbsoluteCounter = 0
                lastTransitionReason = "postDive settled: depth<\(p.surfaceDepth)m for \(DiveThresholds.postDiveToIdleSec)s → idle (ready for next dive)"
                return (from: .postDive, to: .idle)
            }
        } else {
            // 수심이 다시 깊어지면 정착 카운터 리셋
            postDiveSettlingCounter = 0
        }

        // v4.0.1 (Apr 28) + v4.0.9 (May 13): postDive 절대 타임아웃 (depth 무관, wall-clock 우선)
        // 센서 오작동/이슬/물기로 depth가 영원히 0.6m 이상 머물러도 5분 후 강제 idle 복귀.
        // wall-clock 사용: 1Hz tick이 background로 멈춰도 foreground 복귀 시 실제 경과 시간 반영.
        postDiveAbsoluteCounter += 1
        let timeoutSec = DiveThresholds.postDiveAbsoluteTimeoutSec
        let wallClockExceeded = postDiveEnteredAt.map {
            Date().timeIntervalSince($0) >= Double(timeoutSec)
        } ?? false
        if postDiveAbsoluteCounter >= timeoutSec || wallClockExceeded {
            postDiveSettlingCounter = 0
            postDiveAbsoluteCounter = 0
            lastTransitionReason = "postDive absolute timeout: \(timeoutSec)s elapsed (tick or wall-clock) → force idle"
            return (from: .postDive, to: .idle)
        }

        // 재다이빙 감지
        return evaluateDiveEntry(input, fromPhase: .postDive)
    }

    // MARK: - Shared Logic

    /// 다이빙 진입 공통 평가 (idle/armed/postDive에서 사용)
    ///
    /// depth > entryDepth + velocity > entryMinVelocity (하강 중) → entrySustainSec 지속 → diving
    /// Dead band (1.0~1.4m): 카운터 동결
    /// depth < 1.0m: 카운터 리셋
    private func evaluateDiveEntry(_ input: StateEngineInput, fromPhase: DivePhaseV2) -> (from: DivePhaseV2, to: DivePhaseV2)? {
        let p = profile()
        // v5 r (2026-05-29): debug 모드는 sensor sustain 불필요 — 1초 만에 진입
        // (테스터가 panel로 수심 점프 후 NDL/maxDepth 즉시 보이도록)
        let requiredSustain = input.isDebugMode ? 1 : p.entrySustainSec
        if input.depth > p.entryDepth {
            // Entry zone: >1.4m
            let isDescending = input.velocity > p.entryMinVelocity || input.isDebugMode
            if isDescending {
                entryCounter += 1
                if entryCounter >= requiredSustain {
                    entryCounter = 0
                    lastTransitionReason = "Dive entry: depth>\(p.entryDepth)m for \(requiredSustain)s\(input.isDebugMode ? " (debug fast-entry)" : "")"
                    return (from: fromPhase, to: .diving)
                }
            }
            // 하강 속도 미달: 카운터 증가 안함 (but 리셋도 안함)
        } else if input.depth < p.entryResetDepth {
            // Reset zone: <1.0m
            entryCounter = 0
        }
        // Dead band (1.0~1.4m): entryCounter 동결

        return nil
    }

    /// 워터락 해제 안전 여부 평가
    ///
    /// v2.4: Oceanic+ 동일 동작
    ///   - phase == .surfacing 또는 .armed 허용
    ///   - depth < 0.3m (실제 수면)
    ///   - !deco + !safetyStop
    ///   - surfacing min-hold 2초 유지
    private func evaluateWaterlockReleaseSafe(_ input: StateEngineInput) -> Bool {
        let p = profile()
        // surfacing 또는 armed에서만 허용 (diving/idle/postDive 차단)
        guard phase == .surfacing || phase == .armed else {
            waterlockReleaseCounter = 0
            return false
        }

        // 실제 입수 이력 확인 — 입수 없이는 차단
        guard hasEverSubmerged else {
            waterlockReleaseCounter = 0
            return false
        }

        // surfacing 최소 유지 시간 (armed에서는 즉시 허용)
        if phase == .surfacing {
            guard surfacingSeconds >= p.surfacingMinHoldSec else {
                waterlockReleaseCounter = 0
                return false
            }
        }

        // v2.4: depth < waterlockReleaseDepth (실제 수면) + 의무 없음
        let depthSafe = input.depth < DiveThresholds.waterlockReleaseDepth
        let noObligations = !input.decoRequired && !input.safetyStopActive

        if depthSafe && noObligations {
            waterlockReleaseCounter += 1
            return waterlockReleaseCounter >= DiveThresholds.waterlockReleaseSustainSec
        } else {
            waterlockReleaseCounter = 0
            return false
        }
    }

    // MARK: - Internal

    private func performTransition(from: DivePhaseV2, to: DivePhaseV2, reason: String? = nil) {
        previousPhase = phase
        phase = to

        if let reason = reason {
            lastTransitionReason = reason
        }

        // 카운터 리셋 (새 phase에서 깨끗하게 시작)
        resetCounters()

        // Phase 별 초기화
        switch to {
        case .idle:
            surfacingSeconds = 0
            hasEverSubmerged = false

        case .armed:
            break

        case .diving:
            if from != .surfacing {
                // 새 다이빙 — hasEverSubmerged를 세운다.
                // v2.0.1 (2026-09 감사): 종전 주석은 이 자리에서 진입 조건 자체가 입수를 증명한다고 적었다.
                //   (문구를 그대로 옮기지 않는다 — PreEntryAbortWindowTests가 그 문장의 재등장을 금지한다.)
                //   그 주장은 evaluateDiveEntry에만 참이었다. forceEnterDiving도 여기로 들어오며, 액션 버튼 수동
                //   시작은 수심 0 m의 갑판에서 일어난다(Ready 자동 시작은 1.2 m 10초 지속이라 오히려 더 강한
                //   증거, 디버그 점프는 증거 없음). 그 거짓 문장 하나가 tickDiving §2의 도달 불가 분기를 낳았다.
                //   그럼에도 true로 두는 것이 의도다 — 이 플래그는 '입수 증명'이 아니라 **수면/고착 안전망의
                //   무장 스위치**이기 때문이다(§1 수면 확정, §4 STUCK-SHALLOW 강제 종료, 워터락 해제 안전 판정).
                //   false로 두면 0.6~1.2 m 고착에서 자동 종료가 전부 사라진다(§2 주석 참조).
                hasEverSubmerged = true
                surfacingSeconds = 0
            }
            // surfacing→diving (재하강) 시 hasEverSubmerged 유지

        case .surfacing:
            surfacingSeconds = 1  // 첫 1초 카운트

        case .postDive:
            surfacingSeconds = 0
            postDiveEnteredAt = Date()  // wall-clock 시작
        }

        // postDive 떠날 때 wall-clock 종료
        if from == .postDive {
            postDiveEnteredAt = nil
        }

        diveLog("[StateEngine] \(from.rawValue) → \(to.rawValue): \(lastTransitionReason)")
    }

    private func resetCounters() {
        entryCounter = 0
        surfaceCounter = 0
        emergencyCounter = 0
        reDescentCounter = 0
        sensorLossCounter = 0
        sensorLossAbsoluteCounter = 0
        stuckShallowCounter = 0
        stuckShallowDivingCounter = 0           // v4.0
        postDiveSettlingCounter = 0
        postDiveAbsoluteCounter = 0             // v4.0.1
        // waterlockReleaseCounter는 phase 전환 시에도 리셋 (새 조건부터 다시 카운팅)
        waterlockReleaseCounter = 0
    }
}

#endif
