//
//  V5SurfaceModeView.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): Phase 7 — Surface Mode 화면.
//  다이빙 종료 후 (!isDiving && noFlyRemainingSeconds > 0) 자동 전환.
//  - 상단: "SURFACE" 헤더
//  - 중앙: NO-FLY TIME (v2.0.1부터 시간·분 단위 — formatNoFlyRemaining)
//  - 하단: SURFACE INTERVAL (사용자 결정 5.a — 다이빙 종료 후 경과시간. v2.1: 1시간부터 시간·분 — formatSurfaceInterval)
//  - 배경: 하단 물결 애니메이션 (TimelineView + sine wave)
//

import SwiftUI

#if os(watchOS)

struct V5SurfaceModeView: View {
    /// 비행금지 남은 시간 (초)
    let noFlyRemainingSeconds: Int
    /// 수면 휴식 경과 시간 (초) — 사용자 결정 5.a
    let surfaceIntervalSeconds: Int

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedWidth = 205 * scale
            let fittedHeight = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()

                ZStack(alignment: .topLeading) {
                    Color.black

                    // v5 f: 테두리 + 물방울 제거 (사용자 요청, 시스템 status bar 위임)

                    Text("label.surface".localized)
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundColor(DiveColors.v5AccentBlue)
                        .kerning(0.8)
                        .position(x: 102.5, y: 64)

                    Text("label.no_fly_time".localized)
                        .font(.system(size: 9, weight: .heavy))   // v2.0.1: 8pt는 마스크 너머 가독 하한 아래
                        .foregroundColor(DiveColors.v5LabelGray)
                        .kerning(0.2)
                        .position(x: 102.5, y: 94)

                    Text(Self.formatNoFlyRemaining(noFlyRemainingSeconds))
                        .font(.system(size: 32, weight: .regular, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .position(x: 102.5, y: 119)

                    Text("label.surface_interval".localized)
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .kerning(0.3)
                        .position(x: 102.5, y: 154)

                    // v2.1 (2026-09-22, 전체 점검): 1시간부터는 시간·분 단위(formatSurfaceInterval). 종전 m:ss는
                    //   3시간 뒤에 '187:04'였다 — 시계 시각이나 스톱워치로 읽히고, 바로 위 비행금지 값('10h 30min')과도,
                    //   다이브 요약의 SI(H:MM:SS)와도 형식이 달랐다. 한 줄 고정 — 단위가 긴 로케일(pl 'godz.')도 폭 안이다.
                    Text(Self.formatSurfaceInterval(surfaceIntervalSeconds))
                        .font(.system(size: 19, weight: .regular, design: .rounded))
                        .foregroundColor(DiveColors.v5AccentBlue)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .position(x: 102.5, y: 177)

                    waveLayer
                        .frame(width: 193, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .position(x: 102.5, y: 229)
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(
                    x: (geo.size.width - fittedWidth) / 2,
                    y: (geo.size.height - fittedHeight) / 2
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(format: "a11y.surface_mode_fmt".localized,
                                        Self.formatNoFlyRemaining(noFlyRemainingSeconds))))
    }

    /// v2.0.1 (감사): 비행금지 잔여는 **시간 길이**다. 종전 HH:MM("17:59")은 시계 시각으로 읽혀
    ///   '17시 59분까지'로 오독될 수 있었다. 단위를 붙이고(unit.hour / unit.minute — 분은 "min", 수심의
    ///   "m"과 겹치지 않게), 분은 올림한다 — 남은 시간이 있으면 0으로 보이지 않게(보수 방향).
    static func formatNoFlyRemaining(_ seconds: Int) -> String {
        let totalMinutes = Int((Double(max(0, seconds)) / 60).rounded(.up))
        let h = totalMinutes / 60, m = totalMinutes % 60
        let hu = "unit.hour".localized, mu = "unit.minute".localized
        return h > 0 ? "\(h)\(hu) \(m)\(mu)" : "\(m)\(mu)"
    }

    /// v2.1 (2026-09-22, 전체 점검): 수면 휴식 경과 — 1시간 미만은 m:ss(막 올라온 직후 초 단위로 흐르는 것이 보인다),
    ///   1시간부터는 비행금지 값과 같은 형식의 시간·분("3h 7min" / "3시간 7분"). 이 화면은 비행금지가 남아 있으면
    ///   최대 24시간까지 떠 있으므로 분:초로는 '600:00'까지 간다. 분은 **내림**한다 — 경과 시간을 부풀리지 않는다
    ///   (수면 휴식을 길게 보이면 잔류 질소를 적게 보는 방향이다. 비행금지 잔여가 올림인 것과 같은 보수 방향).
    static func formatSurfaceInterval(_ seconds: Int) -> String {
        let total = max(0, seconds)
        guard total >= 3600 else { return String(format: "%d:%02d", total / 60, total % 60) }
        let totalMinutes = total / 60
        let h = totalMinutes / 60, m = totalMinutes % 60
        return "\(h)\("unit.hour".localized) \(m)\("unit.minute".localized)"
    }

    // MARK: - Wave Layer

    /// 하단 물결 — TimelineView로 1fps 진행 (배터리 절약)
    private var waveLayer: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 6.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                WaveShape(phase: t * 0.6, amplitude: 6, frequency: 1.4)
                    .fill(DiveColors.v5AccentBlue.opacity(0.35))
                WaveShape(phase: t * 0.9 + 1.0, amplitude: 5, frequency: 1.9)
                    .fill(DiveColors.v5AccentBlue.opacity(0.22))
            }
        }
    }
}

private struct WaveShape: Shape {
    var phase: Double
    var amplitude: CGFloat
    var frequency: CGFloat

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.height * 0.45
        let step: CGFloat = 4

        p.move(to: CGPoint(x: 0, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: midY))

        var x: CGFloat = 0
        while x <= rect.width {
            let relX = x / rect.width
            let y = midY + sin(CGFloat(phase) + relX * .pi * 2 * frequency) * amplitude
            p.addLine(to: CGPoint(x: x, y: y))
            x += step
        }
        p.addLine(to: CGPoint(x: rect.width, y: rect.height))
        p.closeSubpath()
        return p
    }
}

#Preview("23:45 NO-FLY, 0:15 SI") {
    V5SurfaceModeView(
        noFlyRemainingSeconds: 23 * 3600 + 45 * 60,
        surfaceIntervalSeconds: 15
    )
    .frame(width: 198, height: 240)
}

#endif
