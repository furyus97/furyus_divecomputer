//
//  V5CompassDepthDial.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 오너 시안의 **원형 계기** — 나침반 베젤 링 + 중앙 수심.
//
//  시안(MAIN LAYOUT VARIATIONS 2번째)을 확대 실측한 결과:
//   - 360° 전체 링. 바깥 밴드에 링을 따라 회전 배치된 방위 숫자 + 눈금,
//     안쪽 밴드에 촘촘한 방사 눈금.
//   - 안쪽 밴드는 **상단 중앙을 기준으로 ±60° 정도만 파랗게 밝다**. 히어로 수심 레일이
//     현재 수심 주변만 밝히는 것과 같은 언어 — 즉 상단이 값을 읽는 자리(인덱스)다.
//   - 중앙은 DEPTH(파랑 라벨) / 큰 흰 숫자 / m(회색). 하단은 NDL | AIR | TTS.
//
//  시안과의 의도적 편차 두 가지(둘 다 가독성 근거):
//   1. 베젤 라벨에 N/E/S/W를 넣고 나머지는 10° 단위 숫자(3, 6, 12 …)를 쓴다. 시안의 라벨은
//      확대해도 판독 불가(“68”, “00” 같은 무의미한 값)이라 옮길 원본이 없다. N/E/S/W + 10°
//      표기는 다이빙 나침반의 표준이고 워치 크기에서 읽힌다.
//   2. 시안이 링 **우측**에 둔 흰 ◀ 마커는 그리지 않는다. 이 링에서 값을 읽는 자리는
//      밝은 창이 중심을 잡은 **상단**이고, 오른쪽에 마커를 하나 더 두면 아무것도 가리키지
//      않는 두 번째 인덱스가 된다. 상단 인덱스(▼) 하나만 둔다.
//
//  ⚠️ 링은 heading만큼 **반대로** 돈다(방위 β는 화면각 β − heading). 그래야 현재 방위가
//     상단 인덱스 아래에 온다 — 다이빙 나침반의 관례이자, 방향을 틀었을 때 링이 손목과
//     같은 방향으로 도는 유일한 부호다. 부호를 뒤집으면 좌우가 반대로 읽힌다.
//

import SwiftUI

#if os(watchOS)

struct V5CompassDepthDial: View {
    /// 현재 방위(0~360, 정규화된 값).
    let heading: Double
    /// 인덱스 주변 '밝은 창'의 반각(도).
    var litWindow: Double = 60
    /// 지금 이 방위를 믿어도 되는가.
    ///
    /// v2.0 (2026-09, 전체 감사 2라운드): false면 링을 흐리게 그린다. 판독부만 `--°`로 고치고
    ///   링을 그대로 두면, 베젤이 특정 방향으로 정렬돼 있어 "북쪽을 보고 있다"는 같은 거짓말을
    ///   계속한다(권한 거부 시 heading은 초기값 0.0이라 항상 같은 방향으로 굳는다).
    ///   기하는 그대로 두고 불투명도만 낮춘다 — 레이아웃 계약(205x251 캔버스)에 영향 없음.
    var isValid: Bool = true

    /// 30°마다의 베젤 라벨. 기수점은 문자, 나머지는 10° 단위 숫자.
    private static let marks: [(deg: Double, text: String, cardinal: Bool)] = {
        var out: [(Double, String, Bool)] = []
        for d in stride(from: 0, to: 360, by: 30) {
            switch d {
            case 0:   out.append((0, "N", true))
            case 90:  out.append((90, "E", true))
            case 180: out.append((180, "S", true))
            case 270: out.append((270, "W", true))
            default:  out.append((Double(d), "\(d / 10)", false))
            }
        }
        return out
    }()

    /// 방위 → 화면각(도, 상단 0 기준 시계방향). 링이 heading만큼 반대로 돈다.
    private func screenAngle(_ bearing: Double) -> Double {
        let a = (bearing - heading).truncatingRemainder(dividingBy: 360)
        return a < 0 ? a + 360 : a
    }
    /// 상단 인덱스로부터의 최단 각차(±180).
    private func offsetFromIndex(_ screen: Double) -> Double {
        var d = screen.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        return d
    }
    private func point(_ screenDeg: Double, radius: CGFloat, center: CGPoint) -> CGPoint {
        let rad = (screenDeg - 90) * .pi / 180        // 화면각 0 = 12시
        return CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let rOuter = size / 2                     // 바깥 눈금 바깥쪽
            let rLabel = rOuter - 15                  // 라벨 반지름
            let rInnerOut = rOuter - 26               // 안쪽 촘촘 눈금 바깥쪽
            let rInnerIn = rOuter - 38                // 안쪽 촘촘 눈금 안쪽

            ZStack {
                // ── 안쪽 촘촘 눈금(5°) — 인덱스 주변만 밝다 ──
                Canvas { ctx, _ in
                    for d in stride(from: 0.0, to: 360.0, by: 5.0) {
                        let sa = screenAngle(d)
                        let off = abs(offsetFromIndex(sa))
                        let lit = off <= litWindow
                        // 창 안에서도 인덱스에 가까울수록 밝게 — '지금 여기'가 한눈에 잡힌다.
                        // v1.1.7 (2026-09, 2차 대조): 램프를 평탄화했다. 종전 1 − off/(litWindow·1.6)은
                        //   ±60°에서 불투명도 0.37까지 떨어져 창의 바깥 3분의 1이 꺼진 눈금과 구별되지
                        //   않았다 — 창이 시안의 ±60°가 아니라 ±30°로 읽혔다. 이제 가장자리도 0.72다.
                        let color: Color = lit
                            ? (off < 3 ? DiveColors.v5ReferenceBlueBright
                                       : DiveColors.v5ReferenceBlue.opacity(max(0.72, 1.0 - off / (litWindow * 3.2))))
                            : DiveColors.v5ReferenceUnlit   // v1.1.7: 셰브런과 같은 '꺼짐' 토큰
                        let w: CGFloat = off < 3 ? 2.4 : 1.4
                        var path = Path()
                        path.move(to: point(sa, radius: rInnerIn, center: c))
                        path.addLine(to: point(sa, radius: rInnerOut, center: c))
                        ctx.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: w, lineCap: .butt))
                    }
                }

                // ── 바깥 눈금(10°마다 짧게, 30°마다 길게) ──
                Canvas { ctx, _ in
                    for d in stride(from: 0.0, to: 360.0, by: 10.0) {
                        let sa = screenAngle(d)
                        let isMajor = d.truncatingRemainder(dividingBy: 30) == 0
                        let len: CGFloat = isMajor ? 8 : 4
                        var path = Path()
                        path.move(to: point(sa, radius: rOuter, center: c))
                        path.addLine(to: point(sa, radius: rOuter - len, center: c))
                        ctx.stroke(path,
                                   with: .color(Color.white.opacity(isMajor ? 0.55 : 0.26)),
                                   style: StrokeStyle(lineWidth: isMajor ? 1.6 : 1.0, lineCap: .round))
                    }
                }

                // ── 베젤 라벨 ──
                //  숫자는 시안처럼 링을 따라 회전한다(하단에서는 뒤집혀 보이는 것까지 동일).
                //  기수점(N/E/S/W)만 **똑바로 세운다**: 90° 누운 "E"는 "m"으로 읽히고, 방위 문자는
                //  이 링에서 가장 먼저 찾는 기준점이라 판독 실패의 대가가 크다(시안에는 문자가 없다).
                ForEach(Array(Self.marks.enumerated()), id: \.offset) { _, m in
                    let sa = screenAngle(m.deg)
                    Text(m.text)
                        .font(.system(size: m.cardinal ? 12 : 10,
                                      weight: .heavy, design: .rounded))
                        .foregroundColor(m.cardinal ? DiveColors.v5ReferenceBlue
                                                    : Color.white.opacity(0.78))   // v1.1.7: 시안 베젤 숫자 ≈#C4C4C4
                        .monospacedDigit()
                        .rotationEffect(.degrees(m.cardinal ? 0 : sa))
                        .position(point(sa, radius: rLabel, center: c))
                }

                // ── 상단 인덱스 ▼ — 값을 읽는 자리 ──
                Triangle()
                    .fill(DiveColors.v5ReferenceBlueBright)
                    .frame(width: 10, height: 7)
                    .rotationEffect(.degrees(180))
                    .position(x: c.x, y: c.y - rOuter + 2)
            }
        }
        // v2.0 (감사): 무효 방위면 링 전체를 흐리게 — 기하는 그대로, 불투명도만.
        .opacity(isValid ? 1.0 : 0.28)
        .accessibilityHidden(true)   // 값은 페이지의 판독부가 말한다
    }
}

#endif
