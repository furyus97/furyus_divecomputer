//
//  FreediveAlertCue.swift
//  watch Watch App
//
//  2.2 (2026-09) 프리다이빙 알림의 **보이는 쪽과 느끼는 쪽** — 짧은 한 줄 배너와 알림별 햅틱 패턴.
//
//  계약(FreediveAlertCueTests가 고정한다):
//   · 모달이 아니다. 3초 뒤 사라지고 `allowsHitTesting(false)`라 아래 컨트롤(STOP·랩 입력)의 탭을 삼키지 않는다.
//     워터락 중에는 어차피 탭이 막히므로, 알림은 **아무 조작도 요구하지 않는다.**
//   · 한 줄 고정(`lineLimit(1)`), 축소 없음. 라벨+값의 폭은 14개 로케일에서 워치 폰트로 재서
//     `FreediveAlertCueLayout.maxTextWidth` 안에 든다(가장 긴 값: 피트 목표 `328 ft`, 수동 상한 `20:00`).
//   · **화면 아래쪽 밴드**에 뜬다(페이지 점 위, 화면 하단에서 16pt). 첫 판은 위쪽(top 30 + 세이프 에어리어)이었는데,
//     울트라 시뮬레이터 캡처에서 그 자리가 수심 히어로 숫자 아랫부분과 DIVE TIME/PACE 라벨을 덮었다 — 하강 중
//     표지 알림이 가장 중요한 숫자를 3초 가린다. 아래 밴드는 모든 계기 페이지에서 보조 값(HR · MAX/AVG · START HR ·
//     LAST LAPS)이다. 시스템 시계(x 150..193, y 8..28)와는 당연히 겹치지 않는다.
//   · 채운 타일이 아니다 — 페이지와 같은 순수 검정 바탕에 종목색 헤어라인 테두리. 종목색은 페이지 정체성
//     (DEPTH 시안 · DYNAMIC 라임 · STATIC 앰버)이지 경고 색이 아니다. 경고(휴식 부족·센서 상실 등)는 종전
//     `freediveBanner`가 그대로 맡고, 그것이 떠 있으면 이 배너는 그리지 않는다(경고 우선).
//   · **경고가 이긴다 — 보이지 않는 진동은 설명 없는 진동이다**(2.2 리뷰). 경고 배너(warn/danger)·전체 화면
//     'NO DEPTH SENSOR'·세션 종료 확인이 떠 있으면 정보 알림(표지·시간·휴식)은 진동도 배너도 내지 않는다
//     (`FreediveAlertCueGate`). 엔진은 경고가 난 **그 tick**에만 미루므로, 3–5초 경고 배너 동안 다음 tick의 표지가
//     울리던 구멍을 뷰가 막는다. 목표 도달은 2.1까지 있던 알림이라 햅틱(.success)은 항상 울린다(배너는 가려질 수 있다).
//     오버레이 순서도 같은 계약이다: 이 배너는 DiveMainView 체인에서 전체 화면 경고·종료 확인 **아래**에 붙는다.
//   · 알림마다 햅틱 패턴이 다르고, 프리다이브 세션이 이미 쓰는 햅틱과 겹치지 않는다 — 잠수 시작·종료(start·stop),
//     시간 한계·상승 주의(directionUp), 휴식 부족(retry), 센서 상실·배터리 위험(failure), 배터리 주의·종료 확인·
//     잔류 질소(notification), 버튼·제어 페이지 탭(click). 2.2 첫 판은 시간 표지에 notification, 휴식에 click×3을 써
//     배터리 주의·버튼 탭과 겹쳤다(리뷰). 목표 도달만은 기존 `.success`를 그대로 쓴다(이미 있던 알림 — 복제하지 않고 확장).
//     남은 종류는 내비게이션 계열뿐이라 시간 표지·휴식은 그것을 쓴다 — **실기기에서 느낌을 확인해야 한다**(시뮬레이터는 진동이 없다).
//   · 블랙아웃을 감지한다고 말하지 않는다. 문구는 관찰 사실(지난 수심·경과 시간)뿐이다.
//

import SwiftUI
#if os(watchOS)
import WatchKit
#endif

// MARK: - 햅틱 패턴

/// 알림별 햅틱 — 한 가지 WKHapticType 또는 짧은 연타. 값 자체는 순수 데이터라 테스트가 비교할 수 있다.
nonisolated enum FreediveAlertHaptic: CaseIterable, Equatable {
    case depthMark      // 하강 중 간격 표지
    case targetReached  // 목표 수심·목표 시간(기존 알림)
    case diveTimeMark   // 수중 경과 간격
    case restReached    // 휴식 타이머 도달(수면)

    #if os(watchOS)
    /// 재생 순서. `underwaterDepthPrompt`는 쓰지 않는다 — '수중 수심 세션이 활성일 때만' 울려서 STA/DYN이나
    ///   세션 밖에서는 조용히 무시된다(정보 알림이 울리지 않는 것은 알림이 없는 것보다 나쁘다).
    var steps: [WKHapticType] {
        switch self {
        case .depthMark:     return [.directionDown]
        case .targetReached: return [.success]
        case .diveTimeMark:  return [.navigationGenericManeuver]   // watchOS 9+ (최소 배포 10.0)
        case .restReached:   return [.navigationLeftTurn]
        }
    }

    /// 연타 간격(초) — 워치가 두 탭을 하나로 뭉개지 않는 최소 간격보다 넉넉하게.
    static let stepGap: TimeInterval = 0.3

    @MainActor func play() {
        for (i, step) in steps.enumerated() {
            if i == 0 {
                WKInterfaceDevice.current().play(step)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.stepGap * Double(i)) {
                    WKInterfaceDevice.current().play(step)
                }
            }
        }
    }
    #endif
}

// MARK: - 배너 모델

/// 한 줄 배너 내용. 라벨은 로컬라이즈 키(대문자 계기어), 값은 표시 단위로 이미 포맷된 문자열.
struct FreediveAlertCue: Equatable {
    let labelKey: String
    let value: String
    let haptic: FreediveAlertHaptic

    /// 표시 시간(초) — 읽는 데 충분하고 계기를 오래 덮지 않게.
    static let displaySeconds: TimeInterval = 3

    static func depthMark(meters: Double, unit: DepthUnit) -> FreediveAlertCue {
        FreediveAlertCue(labelKey: "freedive.cue.depth", value: depthText(meters, unit), haptic: .depthMark)
    }

    static func targetDepth(meters: Double, unit: DepthUnit) -> FreediveAlertCue {
        FreediveAlertCue(labelKey: "freedive.cue.target", value: depthText(meters, unit), haptic: .targetReached)
    }

    static func targetTime(seconds: Int) -> FreediveAlertCue {
        FreediveAlertCue(labelKey: "freedive.cue.target", value: clock(seconds), haptic: .targetReached)
    }

    static func diveTime(seconds: Int) -> FreediveAlertCue {
        FreediveAlertCue(labelKey: "freedive.cue.time", value: clock(seconds), haptic: .diveTimeMark)
    }

    /// 라벨은 계기 페이지의 휴식 경과 칸과 **같은 키**(`freedive.compact.rest_time`, 'REST TIME')다. 2.2 첫 판의 'REST 2:00'은
    ///   '2:00 더 쉬어라'(제어 페이지의 'Rest left' 카운트다운)로도 읽혔다(리뷰). 값은 알림이 울린 휴식 경과다.
    static func rest(seconds: Int) -> FreediveAlertCue {
        FreediveAlertCue(labelKey: "freedive.compact.rest_time", value: clock(seconds), haptic: .restReached)
    }

    /// VoiceOver 알림 문구 — 화면의 라벨과 값을 그대로 읽는다(배너는 탭을 받지 않아 초점이 가지 않는다).
    var announcement: String { "\(labelKey.localized) \(value)" }

    /// 표지·목표는 정수로 적는다 — '10.0 m'가 아니라 '10 m'(피트는 원래 정수). 저장은 미터, 단위는 사용자 설정.
    static func depthText(_ meters: Double, _ unit: DepthUnit) -> String {
        UnitConversion.formatDepth(meters, unit: unit, fractionDigits: 0)
    }

    /// m:ss — 수동 타이머 상한(1200 s)이 `20:00`이라 분은 두 자리를 넘지 않는다.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - 표시 게이트(순수)

/// 정보 알림을 지금 내도 되는가 — **경고가 이긴다.** DiveMainView.presentFreediveCue가 매번 묻는다.
nonisolated enum FreediveAlertCueGate {
    nonisolated struct Decision: Equatable {
        /// 알림 햅틱을 재생한다.
        let playHaptic: Bool
        /// 배너 상태를 세운다(오버레이가 경고 배너 아래에서는 여전히 가린다).
        let showBanner: Bool
        /// VoiceOver에 알린다.
        let announce: Bool
    }

    /// - Parameters:
    ///   - isTarget: 목표 도달(2.1까지 있던 알림 — 햅틱은 항상, 2.1은 경고 배너를 덮어쓰기까지 했다).
    ///   - warningBannerShown: 경고 배너(warn/danger)가 떠 있다. info 배너(아직 물속·수면에서 종료)는 경고가 아니다.
    ///   - fullScreenWarningShown: 전체 화면 'NO DEPTH SENSOR'(백업 컴퓨터로 상승 지시)가 떠 있다.
    ///   - endPromptShown: 세션 종료 확인이 화면 전체를 덮고 있다.
    static func decide(isTarget: Bool, warningBannerShown: Bool, fullScreenWarningShown: Bool,
                       endPromptShown: Bool) -> Decision {
        let covered = warningBannerShown || fullScreenWarningShown || endPromptShown
        if isTarget { return Decision(playHaptic: true, showBanner: true, announce: !covered) }
        return covered ? Decision(playHaptic: false, showBanner: false, announce: false)
                       : Decision(playHaptic: true, showBanner: true, announce: true)
    }
}

// MARK: - 기하

/// 배너의 폭·위치 예산(205×251 울트라 캔버스). 테스트가 이 상수로 14개 로케일을 잰다.
nonisolated enum FreediveAlertCueLayout {
    /// 화면 하단에서 배너 아래 가장자리까지 — 페이지 점(하단 ~6pt)을 가리지 않는다. 세이프 에어리어를 무시한 화면 기준.
    static let bottomInset: CGFloat = 16
    static let outerInset: CGFloat = 8
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 5
    static let spacing: CGFloat = 6
    static let labelSize: CGFloat = 11
    static let valueSize: CGFloat = 20
    /// 라벨 + 값이 들어갈 수 있는 최대 글자 폭.
    static var maxTextWidth: CGFloat { 205 - outerInset * 2 - horizontalPadding * 2 - spacing }
}

#if os(watchOS)

// MARK: - 뷰

struct FreediveAlertCueView: View {
    let cue: FreediveAlertCue
    let accent: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FreediveAlertCueLayout.spacing) {
            Text(cue.labelKey.localized)
                .font(.system(size: FreediveAlertCueLayout.labelSize, weight: .heavy))
                .foregroundColor(accent)
                .lineLimit(1)
                .fixedSize()
            Text(cue.value)
                .font(.system(size: FreediveAlertCueLayout.valueSize, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(.white)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, FreediveAlertCueLayout.horizontalPadding)
        .padding(.vertical, FreediveAlertCueLayout.verticalPadding)
        .background(Capsule().fill(Color.black))
        .overlay(Capsule().stroke(accent, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// DiveMainView 본문에 `.modifier`로 붙인다 — 본문에 오버레이를 직접 더하면 타입 검사 시간 한도를 넘는다
///   (FreediveSafetyNoticeGate와 같은 이유).
struct FreediveAlertCueOverlay: ViewModifier {
    /// nil이면 아무것도 그리지 않는다. 호출부가 프리다이브 모드·경고 배너 부재를 판정해 넘긴다.
    let cue: FreediveAlertCue?
    let accent: Color

    func body(content: Content) -> some View {
        content.overlay {
            // 화면 전체(세이프 에어리어 무시) 기준으로 아래 밴드에 놓는다 — 계기 캔버스도 세이프 에어리어를 무시한다.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if let cue {
                    FreediveAlertCueView(cue: cue, accent: accent)
                        .padding(.horizontal, FreediveAlertCueLayout.outerInset)
                        .padding(.bottom, FreediveAlertCueLayout.bottomInset)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: cue)
        }
    }
}

#endif
