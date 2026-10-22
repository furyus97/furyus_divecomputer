//
//  NoFlyLiveActivityWidget.swift
//  NoFlyWidget
//
//  DiveCore Live Activity — HUD 스타일 (deep ocean gradient + segmented gauge)
//  레이아웃 원칙:
//    - Compact 영역: 좁다 → 아이콘 + 짧은 시각(로캘 12/24h, 폭은 minimumScaleFactor로 보호)만
//    - Expanded leading/trailing: 1줄 미니멀 마크
//    - Expanded center/bottom + Lock Screen: 모든 데이터
//    - v2.2 lane E: `.supplementalActivityFamilies([.small])` — iOS 18+ 워치 Smart Stack에 같은 활동이 뜬다.
//      small 패밀리는 잠금화면 뷰 대신 SmallWatchActivityView(카운트다운 + 종료 시각)를 그린다.
//  문구 원칙(v2.2 lane E): '비행 안전/비행 가능'(FLY OK · TIME UNTIL FLIGHT SAFE · FLY AT)은 의학적 판정으로
//    읽혀 앱의 nofly.notification 문구('최소 대기 종료')와 어긋났다 → 전부 '최소 대기' 표현으로 교체.
//  색 원칙(v2.2, 오너 결정 2026-09-27 §6): 최소 대기 종료(isStale)는 **중립색**이다. 예전 Clearance Green(민트
//    #42D384)은 '비행해도 된다'는 성공 판정으로 읽혀 토큰째 지웠다 — 잠금화면·Dynamic Island(확장/축소/미니멀)·
//    워치 Smart Stack·위젯·컴플리케이션이 모두 같은 규칙이다(SurfaceWidgetViews 머리 주석과 동일). 체크 기호는
//    남겨도 되지만 중립색으로만 그린다. 제한 중(카운트다운)은 기존대로 Stop Amber + Pressure Cyan.
//

import WidgetKit
import SwiftUI
import ActivityKit

// MARK: - Design Tokens

private enum DC {
    // Color — Phase 1 (Pressure Slate): 슬레이트 팔레트로 값 재지정 (SlateTokens와 동일 소스)
    static let bgDeep = Color(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0)  // Abyss #061018
    static let bgMid  = Color(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0)  // Surface #0B1B26
    static let bgEdge = Color(red: 0x12/255.0, green: 0x28/255.0, blue: 0x37/255.0)  // Elevated #122837
    static let cyan   = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)  // Pressure Cyan #16C7D9
    // P2 재검증: teal 텍스트 대비 ≥4.5:1 — #0B7C8A(≈2.8:1)는 bgDeep 위 텍스트로 미달 → #1FA3B5(≈6.3:1).
    static let teal   = Color(red: 0x1F/255.0, green: 0xA3/255.0, blue: 0xB5/255.0)  // Teal text #1FA3B5
    static let amber  = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)  // Stop Amber #FFB224
    // v2.2 (§6, 2026-09-27): 종료 상태의 기호·링·게이지 색 — 중립(흰색 78%, SurfaceWidgetTokens.headerColor(.neutral)과
    //   같은 값). 종료 상태의 글자는 DC.label(흰색)이다(SurfaceWidgetTokens.valueColor(.neutral)과 같은 규칙).
    static let cleared = Color.white.opacity(0.78)
    static let critical = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0) // Critical Coral #FF5156
    static let label  = Color.white
    // P2 (2026-07 검증 리뷰): 일반 텍스트 대비 ≥4.5:1 보장 — 시스템 틴트/스탠바이 변형에서도
    //   여유가 있도록 60%→78%, 38%→58% 상향(캡션·보조 라벨이 실기기에서 워시아웃되던 문제).
    static let label2 = Color.white.opacity(0.78)
    static let label3 = Color.white.opacity(0.58)
    static let dim    = Color.white.opacity(0.10)
}

// MARK: - Widget

struct NoFlyLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NoFlyActivityAttributes.self) { context in
            // v2.2 lane E: 워치 Smart Stack(small)과 잠금화면(medium)을 activityFamily로 가른다.
            ActivityFamilyRouter(context: context)
                .activityBackgroundTint(DC.bgDeep)
                .activitySystemActionForegroundColor(DC.cyan)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    DILeading(isCleared: context.isStale)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DITrailing()
                }
                DynamicIslandExpandedRegion(.center) {
                    DICenter(endDate: context.state.noFlyEndDate,
                             isCleared: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    DIBottom(
                        totalSeconds: context.attributes.totalSeconds,
                        endDate: context.state.noFlyEndDate,
                        maxDepth: context.attributes.maxDepth,
                        duration: context.attributes.diveDuration,
                        isImperial: context.attributes.isImperial ?? false,
                        isCleared: context.isStale
                    )
                }
            } compactLeading: {
                NoFlySlashIcon(iconSize: 13, slashHeight: 17, slashWidth: 1.8, isCleared: context.isStale)
            } compactTrailing: {
                // 카운트다운(H:MM:SS)은 좁아서 짤림 → 비행 가능 시각만 (v2.0.1부터 로캘 짧은 시각 — 12시간제면 AM/PM 포함)
                // v1.1.5 (2026-07): 해제(isStale) 시 체크 — 축소 pill이 확장/잠금화면의 해제 표시(v2.2: MIN. ENDED)와
                //   모순되지 않도록. 폭이 좁아 텍스트 대신 기호 사용.
                // v2.2 (§6): 체크는 중립색(DC.cleared) — 민트(성공 판정색)는 쓰지 않는다.
                if context.isStale {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(DC.cleared)
                } else {
                    // v2.1 (2026-09-22, 전체 점검): formatHM이 v2.0.1부터 로캘 짧은 시각(12/24h)이라 12시간제에서
                    //   더 길어졌는데, 이 호출부만 minimumScaleFactor가 빠져 있었다(formatHM 문서가 요구하는 폭 보호).
                    //   12pt 굵은 SF Mono 실측 최장: en_US "12:00 AM" 59.2pt · zh_TW "晚上10:00" 60.9pt ·
                    //   ko_KR "오전 12:00" 65.3pt · es_MX "12:00 a.m." 74.0pt — 6.1형 Dynamic Island의 compact
                    //   trailing 52.33pt(HIG)를 모두 넘는다. 0.6이면 최장도 44.4pt로 들어가고 가장 많이
                    //   줄어드는 es_MX도 약 8.5pt(0.71배)에서 멈춘다. 오전/오후를 떼는 짧은 형식은 쓰지 않는다 —
                    //   비행 가능 '시각'에서 AM/PM이 빠지면 12시간이 모호해진다.
                    Text(formatHM(context.state.noFlyEndDate))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(DC.cyan)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            } minimal: {
                NoFlySlashIcon(iconSize: 12, slashHeight: 15, slashWidth: 1.6, isCleared: context.isStale)
            }
            .keylineTint(context.isStale ? DC.cleared : DC.cyan)
        }
        // v2.2 lane E (iOS 18+): 페어링된 Apple Watch의 Smart Stack에도 같은 Live Activity를 띄운다.
        //   다이버가 폰을 드라이백에 넣은 채 손목에서 최소 대기를 확인할 수 있다.
        .supplementalActivityFamilies([.small])
    }
}

// MARK: - Reusable Icon

/// 비행기 + 빨간 대각선 슬래시 (국제 표준 "금지" 사인) — 모든 표시 모드 공통.
/// v1.1.5 (2026-07): isCleared(=context.isStale, 노플라이 해제)면 슬래시를 제거한 비행기로 —
///   축소 pill/미니멀이 해제 후에도 '비행금지'로 보이던 문제(확장·잠금화면의 해제 표시와 모순) 수정.
/// v2.2 (§6, 2026-09-27): 해제 비행기는 모든 표면에서 중립색(DC.cleared)이다. lane E는 새 Smart Stack 뷰에만
///   중립색을 넘기고 기존 표면은 민트로 남겼는데(오너 결정 대기), 오너가 민트 제거를 결정해 매개변수를 없앴다.
private struct NoFlySlashIcon: View {
    let iconSize: CGFloat
    let slashHeight: CGFloat
    let slashWidth: CGFloat
    var isCleared: Bool = false

    var body: some View {
        ZStack {
            Image(systemName: "airplane")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundColor(isCleared ? DC.cleared : DC.cyan)
            if !isCleared {
                Capsule()
                    .fill(DC.critical) // Phase 1: 글로우 제거, critical 단색
                    .frame(width: slashWidth, height: slashHeight)
                    .rotationEffect(.degrees(45))
            }
        }
    }
}

// MARK: - Dynamic Island Regions

private struct DILeading: View {
    let isCleared: Bool

    var body: some View {
        // 해제 후에는 확장 Island도 축소/미니멀과 같은 중립색 비행기로 전환한다(v2.2 §6: 민트 → 중립).
        ZStack {
            Circle()
                .stroke((isCleared ? DC.cleared : DC.cyan).opacity(0.40), lineWidth: 1.5)
                .frame(width: 30, height: 30)
            NoFlySlashIcon(iconSize: 15, slashHeight: 32, slashWidth: 2.5,
                           isCleared: isCleared)
        }
        .padding(.leading, 4)
    }
}

private struct DITrailing: View {
    var body: some View {
        // DiveCore 브랜드 마크 — waves 아이콘만 크게
        Image(systemName: "water.waves")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(DC.cyan) // Phase 1: 그라디언트 → 단색
            .padding(.trailing, 6)
    }
}

private struct DICenter: View {
    let endDate: Date
    let isCleared: Bool

    var body: some View {
        // ActivityKit snapshot 숫자로 10분 경계를 판단하면 앱 suspend 동안 색만 동결된다.
        // 비행금지 전 구간을 일관된 amber로 표시하고, 해제 여부만 system staleDate로 전환한다.
        let isRestricted = !isCleared
        VStack(spacing: 1) {
            Group {
                if isCleared {
                    // v2.2 lane E: 'FLY OK'(비행 가능 판정) → 'MIN. ENDED'(최소 대기 종료). 짧은 형태 —
                    //   Dynamic Island 확장 중앙은 좁다(앱의 nofly.clear와 같은 번역).
                    Text(nfL("MIN. ENDED"))
                        .foregroundColor(DC.label)   // v2.2 §6: 민트 → 중립(흰색)
                } else {
                    Text(timerInterval: countdownRange(endDate), countsDown: true)
                        .foregroundColor(isRestricted ? DC.amber : DC.label)
                }
            }
            .font(.system(size: 26, weight: .heavy, design: .monospaced))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if !isCleared {
                Text(nfL("TIME REMAINING"))
                    .font(.system(size: 7, weight: .bold, design: .rounded))
                    .tracking(1.6)
                    .foregroundColor(DC.label3)
            }
        }
        .padding(.top, 2)
    }
}

/// 깊이 표시 단위 변환 — Live Activity는 표시 단위를 attributes.isImperial로 전달받는다(위젯은 별도 프로세스라
///   AppSettings 직접 접근 불가). v1.1.4 (2026-06): 피트 사용자에게 'm' 대신 'ft' 표시.
private func nfDepthDisplay(_ meters: Double, imperial: Bool) -> (value: String, unit: String) {
    if imperial { return ("\(Int((meters * 3.28084).rounded()))", "ft") }
    // v1.1.7 (2차 감사): 미터는 절삭(Int)이라 앱 표시(반올림/소수 1자리)보다 최대 1m 얕게 나왔다 →
    //   피트 경로와 동일하게 반올림해 앱·위젯 숫자를 일치시킨다.
    return ("\(Int(meters.rounded()))", "m")
}

/// 위젯 라벨 현지화 — v1.1.4 (2026-06 언어 정밀). 위젯 익스텐션은 별도 번들이라 호스트 앱의 .localized를
///   못 읽는다 → NSLocalizedString(= 위젯 번들의 Localizable.strings 조회). 영어 문구를 키로 사용해 번역이
///   누락된 언어는 영어로 자연 폴백한다(원시 키 노출 없음).
private func nfL(_ key: String) -> String { NSLocalizedString(key, comment: "No-Fly widget label") }

private struct DIBottom: View {
    let totalSeconds: Int
    let endDate: Date
    let maxDepth: Double
    let duration: Int
    let isImperial: Bool
    let isCleared: Bool

    var body: some View {
        let isRestricted = !isCleared
        let depth = nfDepthDisplay(maxDepth, imperial: isImperial)

        VStack(spacing: 6) {
            DateDrivenGauge(totalSeconds: totalSeconds, endDate: endDate,
                            isCleared: isCleared, segmentCount: 24, height: 3)

            HStack(spacing: 0) {
                Metric(icon: "arrow.down.to.line.compact",
                       value: depth.value, unit: depth.unit, color: DC.cyan)
                Spacer(minLength: 6)
                Metric(icon: "timer",
                       value: "\(duration / 60)", unit: nfL("min"), color: DC.teal)   // v1.1.5: 하드코딩 "min" → 로컬라이즈
                Spacer(minLength: 6)
                FlyStamp(endDate: endDate, isUrgent: isRestricted)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

private struct Metric: View {
    let icon: String
    let value: String
    let unit: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(DC.label3)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundColor(color)
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundColor(DC.label2)
            }
        }
    }
}

private struct FlyStamp: View {
    let endDate: Date
    let isUrgent: Bool

    var body: some View {
        // v2.0 (2026-09, 전체 감사): 의미색이 뒤집혀 있었다. isUrgent는 '비행금지 활성'인데
        //   그때 mint(= Clearance Green, 이 위젯이 해제에 쓰는 바로 그 토큰) + 체크마크를 그렸고,
        //   실제로 해제되면 오히려 mint가 꺼졌다. 같은 위젯의 축소 pill은 해제 시에만 mint 체크를
        //   쓰므로 한 위젯 안에서 '초록 체크'가 정반대 두 가지를 뜻했다.
        //   → 제한 중에는 비행기 기호 + cyan(정보), 해제되면 체크마크 + mint(해제).
        // v2.2 (§6, 2026-09-27): 해제 쪽도 민트를 쓰지 않는다 — 체크마크는 중립색(DC.cleared), 시각은 흰색.
        HStack(spacing: 4) {
            Image(systemName: isUrgent ? "airplane" : "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(isUrgent ? DC.cyan : DC.cleared)
            Text(formatHM(endDate))
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(isUrgent ? DC.cyan : DC.label)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)   // 12시간제 최장 12:30 AM

        }
    }
}

// MARK: - Lock Screen / Banner

// MARK: - Activity family (v2.2 lane E)

/// iOS 18+: `.small`은 페어링된 워치의 Smart Stack에서 쓰는 작은 패밀리, 나머지는 잠금화면(`.medium`).
private struct ActivityFamilyRouter: View {
    let context: ActivityViewContext<NoFlyActivityAttributes>
    @Environment(\.activityFamily) private var activityFamily

    var body: some View {
        if activityFamily == .small {
            SmallWatchActivityView(context: context)
        } else {
            LockScreenView(context: context)
        }
    }
}

/// 워치 Smart Stack용 — 머리줄 + 카운트다운 + 최소 대기 종료 시각. 게이지·다이브 요약은 뺀다(공간이 없다).
///   카운트다운은 시스템 시계로 진행하고(Text(timerInterval:)), 해제 판정은 잠금화면과 같은 staleDate를 쓴다.
///   해제 상태는 **중립색**이다(체크마크 없음) — 새 위젯·컴플리케이션과 같은 원칙(v2.2 §6부터 모든 표면 공통)
///   (SurfaceWidgetViews 머리 주석: 해제색은 '비행해도 된다'는 판정으로 읽힌다). 해제 뒤의 시각 줄은 과거형
///   ('Ended at 09:00', 위젯과 같은 widget.min_wait.ended_at_fmt) — 현재형 'MIN. WAIT ENDS 09:00'은 시제가 틀렸다.
private struct SmallWatchActivityView: View {
    let context: ActivityViewContext<NoFlyActivityAttributes>

    var body: some View {
        let isCleared = context.isStale
        let endDate = context.state.noFlyEndDate
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                NoFlySlashIcon(iconSize: 11, slashHeight: 15, slashWidth: 1.6, isCleared: isCleared)
                Text(nfL(isCleared ? "MIN. WAIT ENDED" : "NO FLY"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(DC.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if isCleared {
                Text(String(format: nfL("widget.min_wait.ended_at_fmt"), locale: .current, formatHM(endDate)))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(DC.label2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text(timerInterval: countdownRange(endDate), countsDown: true)
                    .font(.system(size: 24, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(DC.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                HStack(spacing: 4) {
                    Text(nfL("MIN. WAIT ENDS"))
                        .foregroundColor(DC.label3)
                    Text(formatHM(endDate))
                        .foregroundColor(DC.cyan)
                        .monospacedDigit()
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<NoFlyActivityAttributes>

    var body: some View {
        let totalSec = context.attributes.totalSeconds
        // v1.1.5 (2026-07): staleDate(=noFlyUntil) 도달 시 isStale → 카운트업 대신 "비행 가능" 표시.
        let isCleared = context.isStale
        // snapshot remainingSeconds가 아니라 시스템 staleDate만 의미 상태로 사용 — background 동결 방지.
        let isRestricted = !isCleared

        ZStack {
            BackgroundLayer()

            VStack(spacing: 12) {
                // snapshot remainingSeconds로는 정확한 임박 구간을 판정할 수 없다.
                // 전체 제한 기간을 "FINAL HOUR"로 오표시하지 않고 일관되게 ACTIVE로 표시한다.
                Header(isCleared: isCleared)

                HeroTimer(endDate: context.state.noFlyEndDate, isUrgent: isRestricted, isCleared: isCleared)

                DateDrivenGauge(totalSeconds: totalSec, endDate: context.state.noFlyEndDate,
                                isCleared: isCleared, segmentCount: 30, height: 5)

                DataRow(
                    maxDepth: context.attributes.maxDepth,
                    duration: context.attributes.diveDuration,
                    endDate: context.state.noFlyEndDate,
                    isUrgent: isRestricted,
                    isImperial: context.attributes.isImperial ?? false
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }
}

private struct BackgroundLayer: View {
    var body: some View {
        // Phase 1 (Pressure Slate): 장식 그라디언트·글로우 제거 — 플랫 Abyss.
        Rectangle().fill(DC.bgDeep)
    }
}

private struct Header: View {
    let isCleared: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke((isCleared ? DC.cleared : DC.cyan).opacity(0.40), lineWidth: 1.2)
                    .frame(width: 26, height: 26)
                NoFlySlashIcon(iconSize: 13, slashHeight: 28, slashWidth: 2.2,
                               isCleared: isCleared)
            }
            VStack(alignment: .leading, spacing: -2) {
                Text(nfL(isCleared ? "MIN. WAIT ENDED" : "NO FLY"))   // v2.2 lane E
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(2.4)
                    .foregroundColor(DC.label)   // v2.2 §6: 종료도 흰색(민트 제거)
                if !isCleared {
                    Text(nfL("ACTIVE"))
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(1.4)
                        .foregroundColor(DC.teal)
                }
            }
            Spacer()
            // DiveCore 브랜드 마크 — 아이콘 크게
            Image(systemName: "water.waves")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DC.cyan) // Phase 1: 그라디언트 → 단색
        }
    }
}

private struct HeroTimer: View {
    let endDate: Date
    let isUrgent: Bool
    let isCleared: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Group {
                if isCleared {
                    Text(nfL("MIN. ENDED"))   // v2.2 lane E: 'FLY OK' 판정 문구 교체
                        .foregroundColor(DC.label)   // v2.2 §6: 민트 → 중립(흰색)
                } else {
                    Text(timerInterval: countdownRange(endDate), countsDown: true)
                        .foregroundColor(isUrgent ? DC.amber : DC.label)
                }
            }
            .font(.system(size: 44, weight: .heavy, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(maxWidth: .infinity, alignment: .leading)
            // v2.2 lane E: 'TIME UNTIL FLIGHT SAFE'(비행 안전까지)는 의학적 판정 — '최소 대기 종료까지'로.
            Text(nfL(isCleared ? "MIN. WAIT ENDED" : "MIN. WAIT ENDS IN"))
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .tracking(1.8)
                .foregroundColor(DC.label3)
                .opacity(isCleared ? 0 : 1)
        }
    }
}

private struct DataRow: View {
    let maxDepth: Double
    let duration: Int
    let endDate: Date
    let isUrgent: Bool
    let isImperial: Bool

    var body: some View {
        let depth = nfDepthDisplay(maxDepth, imperial: isImperial)
        return HStack(spacing: 0) {
            DataCell(
                label: nfL("MAX DEPTH"),
                value: depth.value,
                unit: depth.unit,
                color: DC.cyan
            )

            divider

            DataCell(
                label: nfL("DURATION"),
                value: "\(duration / 60)",
                unit: nfL("min"),   // v1.1.5: 하드코딩 "min" → 로컬라이즈(앱 본체 unit.min과 표기 통일)
                color: DC.teal
            )

            divider

            // v2.0 (2026-09, 전체 감사): 위와 같은 이유 — 제한 중에 해제색(mint)을 쓰면 안 된다.
            //   제한 중에는 cyan(정보), 해제되면 mint(해제).
            // v2.2 (§6, 2026-09-27): 해제 쪽도 민트를 쓰지 않는다 — 흰색(중립).
            DataCell(
                label: nfL("MIN. WAIT ENDS"),   // v2.2 lane E: 'FLY AT'(비행 가능 시각) → 최소 대기 종료 시각
                value: formatHM(endDate),
                unit: "",
                color: isUrgent ? DC.cyan : DC.label
            )
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(DC.dim)
            .frame(width: 1, height: 30)
    }
}

private struct DataCell: View {
    let label: String
    let value: String
    let unit: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(DC.label3)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 18, weight: .heavy, design: .monospaced))
                    .foregroundColor(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(DC.label2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}

// MARK: - Date-driven Gauge

/// `remainingSeconds` snapshot과 host app Timer에 의존하지 않는 게이지.
/// ProgressView(timerInterval:)는 Live Activity host가 suspend돼도 시스템 시계로 진행한다.
private struct DateDrivenGauge: View {
    let totalSeconds: Int
    let endDate: Date
    let isCleared: Bool
    let segmentCount: Int
    let height: CGFloat

    var body: some View {
        Group {
            if isCleared {
                ProgressView(value: 1)
            } else {
                ProgressView(timerInterval: progressRange, countsDown: false)
            }
        }
        .progressViewStyle(.linear)
        .tint(isCleared ? DC.cleared : DC.amber)   // v2.2 §6: 종료 게이지는 중립색
        .labelsHidden()
        .frame(height: max(3, height))
        .mask(segmentMask)
    }

    private var progressRange: ClosedRange<Date> {
        let start = endDate.addingTimeInterval(-Double(max(1, totalSeconds)))
        return start...endDate
    }

    private var segmentMask: some View {
        HStack(spacing: 2) {
            ForEach(0..<max(1, segmentCount), id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .frame(height: height)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Helpers

/// 사용자의 12/24시간 설정을 따르는 짧은 시각 표기.
///
/// v2.0.1 (감사 3라운드): 종전에는 `HH:mm` + `en_US_POSIX`로 **로캘을 무시**했다. 폭을 보장하려는
///   의도였지만, 같은 시각을 앱 본체는 12시간제로 보여준다(SettingsView의 `Text(endDate, style: .time)`).
///   12시간제를 쓰는 사용자는 잠금화면·Dynamic Island에서만 낯선 24시간 표기를 봤다.
///   폭은 형식을 고정해서가 아니라 호출부의 lineLimit/minimumScaleFactor로 지킨다.
private func formatHM(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateStyle = .none
    f.timeStyle = .short
    return f.string(from: date)
}

/// 카운트다운 표시용 안전 구간 — v1.1.5 (2026-07): `Text(endDate, style: .timer)`는 만료 후
///   0:00부터 "카운트업"하는 버그가 있어(앱이 밤사이 종료돼 인앱 정리 타이머가 못 돌면 잠금화면에
///   증가하는 타이머가 남고, 같은 시각 해제 알림과 모순됨), `Text(timerInterval:countsDown:)`으로 교체.
///   timerInterval은 0:00에서 정지(음수 증가 없음)하며, endDate가 이미 과거면 0:00 고정 구간을 반환한다.
///   staleDate(=noFlyUntil) 도달 시 context.isStale=true가 되어 호출부가 "비행 가능"으로 전환한다.
private func countdownRange(_ endDate: Date) -> ClosedRange<Date> {
    let now = Date()
    return endDate > now ? now...endDate : endDate...endDate
}
