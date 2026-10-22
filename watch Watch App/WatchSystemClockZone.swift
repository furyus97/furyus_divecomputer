//
//  WatchSystemClockZone.swift
//  DiveComputer (Watch)
//
//  2.2 (2026-09-28, 스토어 캡처 중 발견): watchOS 시스템 시계가 **실제로** 차지하는 자리 — 시뮬레이터 캡처 실측.
//
//  앱은 시계 자리를 칠할 수 없다(CLAUDE.md '시스템 시계 아래에는 아무것도 그리지 않는다'). 그런데 그 자리를 문서는
//  'x 150..193, y 8..28'로 적어 왔고, 가스 페이지(크라운 4)의 산소 노출 칸(V5OxygenColumn)이 그 숫자를 믿고 y 30에서
//  시작했다 — 실제 시계 글자는 그보다 5pt 이상 아래까지 내려와, 'CNS' 라벨의 윗부분이 시계 숫자 밑에 붙어 그려졌다
//  (두 화면 모두 잉크가 1pt 겹쳤다). Datum 배너 레인이 울트라 3에서 같은 바닥을 쟀다(DatumTopBannerLayout.restTop = 34 —
//  '실측 33.5를 올림'; 그 33.5는 마지막 **진한** 픽셀 행의 시작이고, 여기 값은 옅은 안티에일리어싱 행의 끝까지다).
//
//  잰 방법: 2 px/pt 캡처(`xcrun simctl io … screenshot`)에서 시계 아래가 빈 페이지(크라운 3)를 찍고, x ≥ 145pt에서 위부터
//  첫 잉크 행 구간(max(r,g,b) > 40 — 안티에일리어싱 포함)을 잡는다. 위·아래 값은 그 픽셀 행들의 **바깥 경계**다(바닥 =
//  마지막 잉크 행의 끝). 시계 숫자는 비례폭이라 **가로 끝은 시각마다 움직인다**(12:01보다 12:20이 2pt 왼쪽 — 리뷰 실측) —
//  아래 x 값은 이날 잰 캡처들의 가장 넓은 범위이고, '1'이 없는 24시간제 시각(20:08 등)은 재지 못했다(울트라 1·2에서 약 x 145.5까지
//  갈 것으로 추정). **세로 바닥도 숫자 모양에 따라 최대 0.5pt 움직인다**(둥근 바닥 숫자 — 울트라 1·2 33.0~33.5, 울트라 3·4
//  34.0~34.5) — 값은 그 최대다. 시계 **왼쪽의 상태 아이콘**(아이폰 연결 끊김 등)은 이 상자에 들어 있지 않다: 울트라 4에서
//  x 138.0~149.5, y 21.5~35.0로 한 번 보였지만(시스템 알림이 떠 있던 상태) 평소 상태에서는 재지 않았다.
//  새 레이아웃이 시계 근처(x ≥ 145)에 글자를 두면 그 잉크 윗끝이 이 바닥 + `minimumClearance` 아래여야 한다 — 문서 숫자(y 28)를
//  다시 쓰지 말 것.
//
//  좌표는 **화면** pt다. ScubaMainScreenV2의 205×251 캔버스는 min(w/205, h/251)로 균일 확대되고 가로 가운데·세로 위에
//  놓이므로(울트라 3·4: 배율 1.0239, 원점 x 0.55 · y 0 — 캡처에서 밴드 헤어라인 y 101이 화면 103.4에 온다),
//  캔버스 좌표와 비교할 때는 `screenY(canvasY:)`로 바꾼다.
//

import CoreGraphics

nonisolated enum WatchSystemClockZone {

    /// 실측한 화면 하나. 값은 캡처(2 px/pt) 잉크 픽셀 행·열의 바깥 경계 — 반올림하지 않은 실측이다.
    struct Screen: Equatable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        /// 시계 글자 잉크의 위·아래 끝(화면 y, pt).
        let glyphTop: CGFloat
        let glyphBottom: CGFloat
        /// 시계 글자 잉크의 왼쪽·오른쪽 끝(화면 x, pt) — 시각(숫자 모양)에 따라 움직여 **경계로 쓰면 안 된다**. 이날 잰 캡처들의
        ///   가장 넓은 범위다(24시간제는 미측정 — 머리말).
        let glyphMinX: CGFloat
        let glyphMaxX: CGFloat

        /// ScubaMainScreenV2 캔버스(205×251)의 배율과 원점 — 뷰 코드와 같은 식(min(w/205, h/251), 가로 가운데·세로 위).
        var canvasScale: CGFloat { min(width / 205, height / 251) }
        var canvasOriginX: CGFloat { (width - 205 * canvasScale) / 2 }
        var canvasOriginY: CGFloat { (height - 251 * canvasScale) / 2 }

        /// 캔버스 좌표 → 화면 좌표.
        func screenX(canvasX: CGFloat) -> CGFloat { canvasOriginX + canvasX * canvasScale }
        func screenY(canvasY: CGFloat) -> CGFloat { canvasOriginY + canvasY * canvasScale }
        /// 시계 글자 바닥을 캔버스 좌표로(울트라 1·2 33.5, 울트라 3·4 ≈ 33.69).
        var canvasGlyphBottom: CGFloat { (glyphBottom - canvasOriginY) / canvasScale }
    }

    /// 울트라 1·2 49 mm(410×502 px = 205×251 pt) — 'DC-Ultra2-49' 시뮬레이터, 2026-09-28 캡처. 진한 행은 y 21.5~33.0,
    ///   33.0~33.5는 옅은 안티에일리어싱 행(최대 밝기 108/255).
    static let ultra2 = Screen(name: "Ultra 1/2 (205×251)", width: 205, height: 251,
                               glyphTop: 21.5, glyphBottom: 33.5, glyphMinX: 147.5, glyphMaxX: 188.5)
    /// 울트라 3 49 mm(422×514 px = 211×257 pt) — 울트라 4도 같은 화면·같은 값. 2026-09-28 캡처. 진한 행은 y 22.5~34.0,
    ///   34.0~34.5는 옅은 안티에일리어싱 행. 시계는 울트라 1·2보다 화면에서 정확히 1pt 아래에 있다.
    static let ultra3 = Screen(name: "Ultra 3/4 (211×257)", width: 211, height: 257,
                               glyphTop: 22.5, glyphBottom: 34.5, glyphMinX: 152.5, glyphMaxX: 193.5)

    /// 스쿠버 화면이 도는 모든 화면(런타임 게이트 — 울트라 전용, WatchDepthCapability).
    static let measuredScreens: [Screen] = [ultra2, ultra3]

    /// 시계 글자 잉크 바닥과 그 아래 첫 글자 잉크 윗끝 사이에 둘 최소 간격(화면 pt). 1.5pt는 2 px/pt 캡처에서 3 px —
    ///   두 글자의 안티에일리어싱 번짐(각 ≈ 0.5pt)이 닿지 않고 사이에 빈 행이 남는 거리다.
    static let minimumClearance: CGFloat = 1.5
}
