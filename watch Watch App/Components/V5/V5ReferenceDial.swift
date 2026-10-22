//
//  V5ReferenceDial.swift
//  DiveComputer (Watch)
//
//  v1.1.7 (2026-09, 레퍼런스 보드 정합): 다이브 페이지 2·3의 드로잉 컴포넌트.
//    (V5DepthDial은 v1.1.7에서 삭제 — 시안의 원형 계기는 수심 다이얼이 아니라 나침반 링이었고,
//     그 자리는 V5CompassDepthDial이 대신한다.)
//    - V5AscentChevrons : 상승속도 셰브런 스택. 시안 세 번째 변형의 우측 인디케이터.
//  둘 다 값만 받는 순수 뷰 — 상태/엔진 접근 없음. 색은 호출부가 상태 판정 후 넘긴다.
//

import SwiftUI

#if os(watchOS)


/// 상승속도 셰브런 스택 — `litCount`개가 `color`로 켜지고 나머지는 어둡게.
/// `pointsUp`이 false면 하강(셰브런 아래 방향).
struct V5AscentChevrons: View {
    let litCount: Int
    let total: Int
    let color: Color
    let pointsUp: Bool
    /// 글리프 크기 — 히어로 옆 기둥(17)과 소형 스택(15) 겸용.
    var glyphSize: CGFloat = 15
    /// 켜짐/꺼짐 경계에 흰 ◀ 마커를 그린다(시안 변형3의 위치 표시).
    var showsMarker: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            VStack(spacing: 3) {
                ForEach(0..<total, id: \.self) { i in
                    // 위에서부터 켜진다(상승 = 위로 쌓임). 하강이면 아래에서부터.
                    let lit = pointsUp ? i >= (total - litCount) : i < litCount
                    // v1.1.7 (2026-09, 감사): 켜진 칸을 균일하게 칠하지 않고 **먼 끝에서 마커 쪽으로
                    //   밝아지는 램프**로 그린다. 시안 변형3의 셰브런 기둥이 그렇게 그려져 있고, 균일한
                    //   단색은 다 켜졌을 때 통짜 막대로 보여 '얼마나'라는 계기의 본분을 잃는다.
                    let rank = pointsUp ? (i - (total - litCount)) : (litCount - 1 - i)   // 마커에서 먼 순서
                    let ramp = litCount > 1 ? 0.45 + 0.55 * (Double(rank) / Double(litCount - 1)) : 1.0
                    Image(systemName: pointsUp ? "chevron.up" : "chevron.down")
                        .font(.system(size: glyphSize, weight: .black))
                        .foregroundColor(lit ? color.opacity(max(0.45, min(1.0, ramp))) : DiveColors.v5ReferenceUnlit)
                        .frame(maxHeight: .infinity)
                }
            }
            if showsMarker {
                // 마커는 켜진 구간의 시작 칸에 맞춰 세로 정렬한다. litCount가 0이면 그리지 않는다
                // (정지 중에 '여기'를 가리키면 존재하지 않는 움직임을 시사한다).
                GeometryReader { geo in
                    let slot = geo.size.height / CGFloat(max(total, 1))
                    let idx = pointsUp ? CGFloat(total - litCount) : CGFloat(litCount - 1)
                    Image(systemName: "arrowtriangle.left.fill")
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(.white)
                        .position(x: 5, y: slot * (idx + 0.5))
                        .opacity(litCount > 0 ? 1 : 0)
                }
                .frame(width: 10)
            }
        }
        // 접근성은 호출부가 .accessibilityElement(children: .ignore) + 라벨/값으로 지정한다.
    }
}

#endif
