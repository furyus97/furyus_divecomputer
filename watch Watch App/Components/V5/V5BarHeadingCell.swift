//
//  V5BarHeadingCell.swift
//  watch Watch App
//
//  2.2 (오너 결정 2026-09-27 §2): 테크니컬(V5) 히어로 하단 바의 HDG 칸.
//
//  이 칸이 **유일하게** CompassManager를 관찰한다(나침반 페이지 V5CompassDepthPage · 클래식 카드 V5CompassCardContent와 같은
//  패턴). CompassManager는 다이빙 내내 30 Hz 보간 타이머를 돌리므로, ScubaMainScreenV2가 관찰하면 8,000줄짜리 body 전체가
//  초당 30번 다시 계산된다(CLAUDE.md) — 관찰은 이 작은 뷰에만 둔다. 화면은 CompassManager를 `let`으로 넘길 뿐이다.
//
//  계약(CompassValidityTests V9·V10, TechnicalBarSlotTests):
//   · 방위를 믿어도 될 때만 숫자를 그린다: `compassManager.isAvailable && compassManager.isHeadingValid` — 아니면 '--'를
//     흐린 회색으로(무효한 방위를 흰 정밀 방위처럼 그리지 않는다). VoiceOver도 같은 술어로 `compass.unavailable`을 읽는다.
//   · 값 칸 폭은 부모가 폭 맞춤으로 잰 표본('000°') 폭으로 고정한다 — 방위가 바뀌거나 '--'가 돼도 이웃 칸이 흔들리지 않고,
//     폭 맞춤이 잰 폭과 그린 폭이 같다(잘리지 않는다).
//   · 표식은 비로컬라이즈 코드 'HDG'(MAX·AVG와 같은 9pt heavy 파랑), 값은 바의 계기 글꼴(고정폭 숫자, 부모 배율).
//

import SwiftUI

struct V5BarHeadingCell: View {
    @ObservedObject var compassManager: CompassManager
    let markerColor: Color
    let valueFont: Font
    /// 값 칸 폭 — `TechnicalBarSlot.headingWidthSample`을 부모의 배율로 잰 폭.
    let valueWidth: CGFloat

    /// 지금 이 방위를 믿어도 되는가 — 나침반 페이지·클래식 카드와 **같은 술어**.
    private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }

    var body: some View {
        let heading = compassManager.heading
        let valid = headingIsValid
        HStack(spacing: TechnicalBarLayout.spacing) {
            Text(TechnicalBarSlot.headingCode)
                .font(.system(size: TechnicalBarLayout.markerSize, weight: .heavy))
                .foregroundColor(markerColor)
                .lineLimit(1)
                .fixedSize()
            Text(TechnicalBarSlot.headingText(heading, isValid: valid))
                .font(valueFont)
                .foregroundColor(valid ? .white : DiveColors.v5LabelGray)
                .lineLimit(1)
                .fixedSize()
                .frame(width: valueWidth, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("label.compass".localized))
        .accessibilityValue(valid
                            ? Text("\(TechnicalBarSlot.headingDegrees(heading))°, \(V5CompassCardContent.cardinal(heading))")
                            : Text("compass.unavailable".localized))
    }
}
