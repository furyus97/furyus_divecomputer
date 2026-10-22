//
//  DiveEndPromptLogic.swift
//  watch Watch App
//
//  P1 재검증 (2026-07-20): 다이브 종료 확인창 상태 전이 — source(출처)와 resolution(종결 방식)을
//  분리한 순수 로직. DiveMainView는 이 함수들만 호출한다(뷰에 분기 로직 잔류 금지 — 단위 테스트 대상).
//  Dive/Deco 엔진 계산과 무관 — 확인창 UI 상태 전이와 종료 '사유 기록'만 다룬다.
//

import Foundation
import CoreGraphics

/// v2.1 (2026-09-22, 전체 점검): 다이브 종료 확인창의 **조판값** — 뷰(diveEndConfirmationView)와 테스트가 같은 값을 쓴다.
///
/// 결함 두 가지:
///   1. 세로: `VStack(spacing: 10)`에 선택 행(센서 상태 · 수심 · STILL SUBMERGED · 감압 위반 · 알람 문구)이 쌓이면 합이
///      251pt 캔버스를 넘었다 — 고착 얕은 수심 창은 290pt(it/pl/ru 305), 감압이 있는 수면 창은 256pt. 줄어들 수 있는
///      글자가 없어 위아래가 잘렸고, CONTINUE DIVE 버튼이 아래로 약 20pt 떨어졌으며 첫 줄은 시스템 시계 행에 들어갔다.
///   2. 가로: 감압 줄 'CEIL · STOP · TTS'가 상승률 글자와 한 줄(173pt)을 나눠 써서 0.75 하한에서도 넘쳐 TTS가 잘렸다.
///
/// 해법: 두 조판을 `ViewThatFits(in: .vertical)`로 둔다. 평소(수면 창, 감압 없음)는 종전 그대로(regular)이고, 넘치면
///   dense — 간격 4, 카운트다운을 제목 옆 한 줄로(22pt), 진행 막대 생략, 버튼 여백 5, 센서 상태 행 생략(진단 문구라 이
///   창에서 행동으로 이어지지 않는다). dense의 최악(수심 + STILL SUBMERGED + 감압 위반 + 감압 줄 + 두 줄 알람)이 14개
///   언어 모두 `availableHeight` 안에 드는지 테스트가 워치 폰트로 잰다. 감압 분기에서는 상승률을 빼 감압 줄이 한 줄을 다 쓴다.
enum DiveEndPromptLayout {
    struct Metrics: Equatable {
        let spacing: CGFloat
        let depthSize: CGFloat
        let countdownSize: CGFloat
        /// dense: 카운트다운을 제목 옆에 한 줄로.
        let countdownInline: Bool
        let showsProgressBar: Bool
        let buttonVerticalPadding: CGFloat
        let showsReadinessRow: Bool
    }

    static func regular(compact: Bool) -> Metrics {
        Metrics(spacing: compact ? 6 : 10, depthSize: compact ? 19 : 22, countdownSize: compact ? 26 : 32,
                countdownInline: false, showsProgressBar: true, buttonVerticalPadding: 10, showsReadinessRow: true)
    }

    static func dense(compact: Bool) -> Metrics {
        Metrics(spacing: 4, depthSize: compact ? 19 : 22, countdownSize: 22,
                countdownInline: true, showsProgressBar: false, buttonVerticalPadding: 5, showsReadinessRow: false)
    }

    static let canvasHeight: CGFloat = 251
    /// 시스템 시계 행(y 8..28) 아래에서 시작 — 넘친 첫 줄이 시계 밑으로 들어가던 자리.
    static let topInset: CGFloat = 28
    static let bottomInset: CGFloat = 6
    static let horizontalPadding: CGFloat = 16
    static var availableHeight: CGFloat { canvasHeight - topInset - bottomInset }   // 217
    static var rowWidth: CGFloat { 205 - horizontalPadding * 2 }                    // 173

    /// 계기 줄(11pt) — 11 × 0.75 = 8.25pt.
    static let instrumentMinimumScale: CGFloat = 0.75
    /// 알람 문구(10pt) — 두 줄까지, 바닥 8.0pt. 종전 0.75는 7.5pt로 8pt 하한 아래였다.
    static let alarmLines = 2
    static let alarmMinimumScale: CGFloat = 0.8
    /// 버튼 글자(14pt) — 14 × 0.75 = 10.5pt.
    static let buttonMinimumScale: CGFloat = 0.75
    /// dense의 제목(13pt)은 카운트다운 옆 한 줄 — 13 × 0.65 = 8.45pt.
    static let inlineTitleMinimumScale: CGFloat = 0.65
    static let inlineCountdownSpacing: CGFloat = 8

    /// 확인창 한 조판의 세로 합 — 뷰의 구조와 같은 식이다:
    ///   `VStack(spacing: 0) { Spacer(0); VStack(spacing: s) { 정보 행… }; Spacer(minLength: s); VStack(spacing: s) { 버튼… } }`.
    static func contentHeight(infoRowHeights: [CGFloat], buttonHeights: [CGFloat], spacing s: CGFloat) -> CGFloat {
        let info = infoRowHeights.reduce(0, +) + s * CGFloat(max(0, infoRowHeights.count - 1))
        let buttons = buttonHeights.reduce(0, +) + s * CGFloat(max(0, buttonHeights.count - 1))
        return info + s + buttons
    }

    /// 감압 계기 줄. 상승률을 붙이지 않는다 — 붙이면 행 폭 173pt에 들어가지 않아 TTS가 잘렸다.
    /// ttsInvalid: 수심을 오래 잃은 다이브(DecoReadingsValidity) — TTS는 '--'다. 천장·정지는 엔진이 보고하는 의무라 그대로 둔다.
    static func decoInstrumentText(ceiling: String, stop: String, unit: String, ttsMinutes: Int, ttsInvalid: Bool = false) -> String {
        "CEIL \(ceiling)\(unit) · STOP \(stop)\(unit) · TTS \(ttsInvalid ? "--" : "\(ttsMinutes)")MIN"
    }
}

/// 다이빙 종료 사유 — 로그·사고 분석용 문자열(계산 무관).
/// (기존 DiveMainView 내부 enum을 승격 — 값·의미 불변, 테스트 가능하도록 톱레벨화)
enum DiveEndReason: String {
    case surfaceTimeout = "Surface auto-end (3min)"
    case manualConfirm = "Dive end confirmed by user"
    case forceEnd = "Force end (Action Button)"
    case sensorLoss = "Sensor loss timeout"
    case recoveryCleanup = "Recovery cleanup (surface reboot)"
    case sensorLostHold = "Sensor-lost hold ended (Crown unlock + tap / surface)"
    case stuckShallow = "Stuck-shallow failsafe (depth filter frozen)"
    // P1-1: 확인창 출처별 '사용자 확정' 사유 — 자동 만료와 명시 구분.
    // v2.0.1 (오너 결정 2026-09-13 자동 종료): promptWaterExit 삭제 — 출수 확인창(.waterExit)이 없어졌다.
    case promptSurfacing = "Confirmed from surfacing prompt"
    case promptStuckShallow = "Confirmed from stuck-shallow prompt"
    // P1 재검증: 확인창 '자동 만료' 사유 — 사용자 confirmed로 기록 금지.
    // v2.0.1 (오너 결정 2026-09-13 자동 종료): promptExpiredWaterExit → promptExpiredDoubleTap.
    //   이 값은 이제 레거시 더블탭 창(Release 기본 렌더러)의 만료와 도달 불가한 manual 만료만 뜻한다.
    case promptExpiredDoubleTap = "Auto-end: double-tap prompt expired (60s)"
    case promptExpiredSurfacing = "Auto-end: surfacing prompt expired (60s)"
    // v2.0.1 (오너 결정 2026-09-13 자동 종료): 확인창 없이 ScubaSurfaceEndPolicy가 끝낸 다이브.
    //   사용자 확정(manualConfirm·prompt*)과도, 확인창 만료와도 다른 값이어야 한다 — 사고 분석에서
    //   '다이버가 눌렀다'와 '기기가 판정했다'를 구분하는 유일한 기록이다(로그 텍스트 전용, 영속 필드 없음).
    case waterLockReleased = "Auto-end: Water Lock released at surface"
    case outOfWaterTimeout = "Auto-end: out of water 2 min"
}

/// 확인창 종결 방식 — 사용자 명시 확인 vs 60초 무응답 만료.
enum DiveEndPromptResolution {
    case userConfirmed
    case countdownExpired
}

enum DiveEndPromptLogic {

    /// 카운트다운 진행 여부 — 수동 창만 만료 없음.
    static func countdownRuns(source: DiveEndPromptSource) -> Bool {
        source != .manual
    }

    /// 확인창 자동 해제(다이빙 계속) 판정:
    /// - stuckShallow: 엔진 정지 카운터 리셋 '관측'만 해제 근거(수심 무관).
    /// - manual: 수심 조건으로 닫지 않음(명시 취소/hold만).
    /// - surfacing/legacyDoubleTap: 기존대로 재하강(수심 > reDescentDepth)이 해제.
    /// v2.0.1 (오너 결정 2026-09-13 자동 종료): waterExit 출처와 승격(promoteOnWaterExit) 삭제.
    ///   '고착 수심이 증거 기반 종료를 취소하면 안 된다 / 재입수는 멈춘다'는 의도는
    ///   ScubaSurfaceEndPolicy((B)는 CM 증거 + 적립, 물 튐은 멈춤·5 s 잠김은 리셋)로 옮겨 갔다.
    static func shouldDismiss(source: DiveEndPromptSource,
                              currentDepth: Double,
                              reDescentDepth: Double,
                              waterEvidence: WaterContactEvidence,
                              stuckCounterResolved: Bool) -> Bool {
        switch source {
        case .stuckShallow:
            return stuckCounterResolved
        case .manual:
            return false
        case .surfacing, .legacyDoubleTap:
            return currentDepth > reDescentDepth
        }
    }

    /// 최종 종료 사유 매핑 — resolution을 보존한다(자동 만료를 사용자 confirmed로 기록 금지).
    static func endReason(source: DiveEndPromptSource?,
                          resolution: DiveEndPromptResolution) -> DiveEndReason {
        switch resolution {
        case .userConfirmed:
            switch source {
            case .surfacing:    return .promptSurfacing
            case .stuckShallow: return .promptStuckShallow
            case .manual, .legacyDoubleTap, nil: return .manualConfirm
            }
        case .countdownExpired:
            switch source {
            case .stuckShallow: return .stuckShallow
            case .surfacing:    return .promptExpiredSurfacing
            case .legacyDoubleTap, .manual, nil:
                // manual은 만료가 없어 도달 불가(방어) — 레거시 더블탭 창의 만료.
                return .promptExpiredDoubleTap
            }
        }
    }
}
