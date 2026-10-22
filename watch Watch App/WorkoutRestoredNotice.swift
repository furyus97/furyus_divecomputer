//
//  WorkoutRestoredNotice.swift
//  watch Watch App
//
//  'Depth readings resumed'(toast.dive_session_restored) — 권한 한계 아래에서 새 수심이 오지 않는다고 알린 뒤 수심이 실제로 돌아오면 다이버에게 알린다.
//  (키 이름과 타입 이름은 종전 'Dive session restored' 시절 그대로다 — 문구만 2.2.2에서 수심 이야기로 바꿨다.)
//
//  실패를 알리는 것은 깊은 수심원 경고(DeepSourceWarning — CoreMotion이 멈춘 뒤 새 수심 측정이 30 s 넘게 오지 않았을 때 다이브마다 한 번)다.
//  DiveMainView가 그 토스트 `toast.workout_unavailable_depth_fmt`와 실패 햅틱을 낸다. 그 경고는 수심에 대한 말이므로
//  복구도 수심으로 판정한다: 토스트 **뒤에 측정된** HealthKit 측정이 **수심이 됐을 때만** 이 캡슐이 알린다
//  (수락됐거나 한계 대역에서 CM 대신 쓰였다 — 0 근처로 버린 값이나 수심이 되지 못한 값은 아니다).
//  워크아웃이 활성이 된 것만으로는 알리지 않는다 — 워크아웃이 돌아도 수심이 오는지는 실기기에서 확인되지 않았다.
//  그것으로 알리면 경고 1초 뒤의 활성이 '백업을 쓰라'를 거두고 멈춘 수심 위에 '복구됨'을 띄운다.
//
//  계약(WorkoutRestoredNoticeTests가 고정한다):
//   · **실패 UI가 실제로 보였을 때만** 알린다. 토스트를 띄운 호출부가 `noteFailureToastShown(at:)`을 부른다 — 시작 시리즈의 실패
//     자체(갑판 포함)는 화면에 아무것도 내지 않으므로 기억을 세우지 않는다.
//   · 토스트 뒤에 측정된 새 HK 수심만 복구다. 토스트 전에 측정된 값은 늦게 도착해도 아니다 — 수심이 지금 흐른다는 증거가 아니다.
//   · 한 번만. 알린 순간 기억을 지운다. 워크아웃 정지(다이브·Ready·세션 종료 = stopDiveWorkout)도 지운다 — 앞 다이브의
//     실패가 다음 다이브의 수심을 '복구'라고 부르지 않게.
//   · 단일 햅틱 + 짧은 캡슐(3 s, 한 줄, 탭을 받지 않음). 채운 타일이 아니다 — 페이지와 같은 순수 검정 바탕에
//     DiveCore 파랑(#4BA3EC, v5ReferenceBlue) 헤어라인. 완료를 뜻하는 색은 쓰지 않는다 — 그 색은 안전 판정에만 쓴다.
//   · 화면 아래 밴드(프리다이브 정보 배너와 같은 자리, 페이지 점 위) — 위쪽은 수심 히어로다. 전체 화면 'NO DEPTH SENSOR'와
//     종료 확인은 이 캡슐을 덮는다(DiveMainView 체인에서 그것들보다 먼저 붙는다).
//   · 워터락 코드와 무관하다 — 들어온 HealthKit 수심만 본다.
//

import SwiftUI

// MARK: - 판정(순수)

/// '실패를 보여 줬는가'의 기억 — DiveSensorManager가 소유하고, HealthKit 측정이 수심이 되는 자리(수락, 한계 대역에서 CM 대신 쓰일 때)에서 묻는다.
nonisolated struct WorkoutRestoredNotice: Equatable {
    /// 실패 토스트가 다이버에게 보인 시각. 아직 복구를 알리지 않았으면 남아 있다.
    private(set) var failureShownAt: Date? = nil

    var failureShownToDiver: Bool { failureShownAt != nil }

    /// DiveMainView가 실패 토스트를 실제로 띄운 순간.
    mutating func noteFailureToastShown(at time: Date) {
        failureShownAt = time
    }

    /// HealthKit 측정이 수심이 됐다. 토스트 뒤에 측정됐으면 true — 'Depth readings resumed'(toast.dive_session_restored)를 알리고
    ///   기억을 지운다(한 번만). 토스트 전에 측정된 값(늦게 도착해도), 실패 UI가 없던 다이브의 측정은 false다.
    mutating func freshDepthArrived(measuredAt: Date) -> Bool {
        guard let shown = failureShownAt, measuredAt > shown else { return false }
        failureShownAt = nil
        return true
    }

    /// 워크아웃 정지 — 앞 다이브의 실패가 다음 다이브로 넘어가지 않게.
    mutating func reset() {
        failureShownAt = nil
    }
}

// MARK: - 기하

/// 205×251 울트라 캔버스 기준 캡슐 예산. WorkoutRestoredNoticeTests가 이 값으로 14개 로케일을 워치 UIFont로 잰다.
nonisolated enum WorkoutRestoredNoticeLayout {
    static let textSize: CGFloat = 12
    static let iconName = "checkmark.circle"
    static let iconSize: CGFloat = 11
    static let spacing: CGFloat = 5
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 6
    static let outerInset: CGFloat = 8
    /// 화면 하단에서 캡슐 아래 가장자리까지 — 페이지 점(하단 ~6pt)을 가리지 않는다(FreediveAlertCueLayout과 같은 자리).
    static let bottomInset: CGFloat = 16
    /// 아이콘 칸의 폭 예약(심볼 실측보다 넉넉히).
    static let iconSlot: CGFloat = 13
    /// 문구가 들어갈 수 있는 최대 폭.
    static var maxTextWidth: CGFloat { 205 - outerInset * 2 - horizontalPadding * 2 - iconSlot - spacing }
    static let displaySeconds: TimeInterval = 3
}

#if os(watchOS)

// MARK: - 뷰

struct WorkoutRestoredCapsule: View {
    var body: some View {
        HStack(spacing: WorkoutRestoredNoticeLayout.spacing) {
            Image(systemName: WorkoutRestoredNoticeLayout.iconName)
                .font(.system(size: WorkoutRestoredNoticeLayout.iconSize, weight: .bold))
                .foregroundColor(DiveColors.v5ReferenceBlue)
                .frame(width: WorkoutRestoredNoticeLayout.iconSlot)
            Text("toast.dive_session_restored".localized)
                .font(.system(size: WorkoutRestoredNoticeLayout.textSize, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, WorkoutRestoredNoticeLayout.horizontalPadding)
        .padding(.vertical, WorkoutRestoredNoticeLayout.verticalPadding)
        .background(Capsule().fill(Color.black))
        .overlay(Capsule().stroke(DiveColors.v5ReferenceBlue, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// DiveMainView 본문에 `.modifier`로 붙인다 — 본문에 오버레이를 직접 더하면 타입 검사 시간 한도를 넘는다
///   (FreediveAlertCueOverlay·FreediveSafetyNoticeGate와 같은 이유).
struct WorkoutRestoredOverlay: ViewModifier {
    let isVisible: Bool

    func body(content: Content) -> some View {
        content.overlay {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if isVisible {
                    WorkoutRestoredCapsule()
                        .padding(.horizontal, WorkoutRestoredNoticeLayout.outerInset)
                        .padding(.bottom, WorkoutRestoredNoticeLayout.bottomInset)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: isVisible)
        }
    }
}

#endif
