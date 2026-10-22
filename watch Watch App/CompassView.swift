//
//  CompassView.swift
//  watch Watch App
//
//  프로페셔널 다이브 컴퓨터 나침반 — 회전 방위 다이얼 (Apple Compass / Shearwater Perdix 사용성 철학)
//  v1.1.4 (2026-07): 수평 테이프(CompassHeadingView) → 완전 원형 회전 다이얼로 재설계.
//
//  설계 원칙
//  • 상단 60%: 회전 다이얼. 헤딩 인디케이터(러버 라인 ▲)는 12시에 고정, 다이얼만 -heading으로 회전.
//  • 방위 숫자(354°)는 다이얼 '중심'에 고정 — 러버(▲) 바로 아래에 위치해 단일 시선 고정으로 읽힌다
//    (Apple Compass/Shearwater 방식). 다이얼은 폭 전체를 채워 물속·장갑·저시야에서도 눈금 판독.
//  • 북(N)은 DiveCore Cyan — 위험(빨강)과 색 충돌을 원천 차단(안전 색 분리).
//  • 눈금: 30°(길고 굵음)/10°(중간)/5°(짧고 옅음) 3단 길이, 완벽한 방사 정렬, 소수 눈금엔 숫자 없음.
//  • 눈금은 GPU 회전(rotationEffect)으로 부드럽게, 라벨은 항상 수직(빌보드)으로 유지해 뒤집히지 않음.
//  • CompassManager의 이미 평활화된 heading(SLERP·최단경로·지터억제, 30fps)을 그대로 소비 — 추가 필터 없음.
//  • Heading Lock UI는 구조적으로 완비(현재 ▲ / 목표 △), 기본은 비활성(targetHeading: nil).
//
//  구성 (재사용 컴포넌트)
//  CompassView ─ 컨테이너(30fps 격리: CompassManager만 관찰)
//    ├─ CompassDial ─ 회전 그룹
//    │    ├─ CompassTicks  ─ 방사 눈금(Canvas, GPU 회전)
//    │    └─ CompassLabels ─ N/E/S/W(+옵션 인터카디널), 수직 유지
//    ├─ HeadingIndicator     ─ 12시 고정 러버 ▲ (현재 헤딩)
//    ├─ HeadingLockIndicator ─ 링 위 목표 △ (Heading Lock, 기본 비활성)
//    └─ DepthDisplay         ─ 수심(주 지표) + NDL(보조)
//

import SwiftUI

#if os(watchOS)

// MARK: - Geometry (모든 위치는 동적 계산 — 하드코딩 좌표 없음)

/// 방위각(0=N, 시계방향)을 원 위의 점으로 변환. 12시가 0°(북), 3시가 90°(동).
private func compassPoint(center: CGPoint, radius: CGFloat, angleDeg: Double) -> CGPoint {
    let r = angleDeg * .pi / 180
    return CGPoint(x: center.x + radius * sin(r),
                   y: center.y - radius * cos(r))
}

/// 8방위 문자열 (N, NE, E, SE, S, SW, W, NW)
private func cardinal8(_ degrees: Double) -> String {
    let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    let idx = Int((degrees + 22.5) / 45.0) % 8
    return dirs[(idx + 8) % 8]
}

// MARK: - CompassTicks (방사 눈금 — Canvas, 절대각 렌더 후 컨테이너가 -heading 회전)

/// 30°/10°/5° 3단 눈금. heading 비의존(정적 렌더) → 부모 CompassDial이 rotationEffect로 회전(GPU, 60fps 컴포지팅).
struct CompassTicks: View {
    let diameter: CGFloat
    /// 북(0°) 눈금 색 — 기본 DiveCore Cyan. V5 야간 모드는 accent(빨강) 주입.
    var northColor: Color = DiveColors.figmaCyan

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = size.width / 2
            for d in stride(from: 0, to: 360, by: 5) {
                let isMajor = d % 30 == 0
                let isMedium = d % 10 == 0
                // 눈금 길이: 반경 비례(모든 워치 크기 대응)
                let len: CGFloat = isMajor ? R * 0.17 : (isMedium ? R * 0.11 : R * 0.055)
                let w: CGFloat = isMajor ? 2.5 : (isMedium ? 1.5 : 1.0)
                let color: Color = {
                    if d == 0 { return northColor }                    // 북 — DiveCore Cyan(주간)/accent(야간)
                    if isMajor { return Color.white.opacity(0.85) }
                    if isMedium { return Color.white.opacity(0.40) }
                    return Color.white.opacity(0.22)
                }()
                let outer = compassPoint(center: c, radius: R - 1, angleDeg: Double(d))
                let inner = compassPoint(center: c, radius: R - 1 - len, angleDeg: Double(d))
                var path = Path()
                path.move(to: outer)
                path.addLine(to: inner)
                ctx.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - CompassLabels (N/E/S/W + 옵션 인터카디널 — 항상 수직 유지)

/// 라벨은 화면각 φ=(방위−heading)에 직접 배치하고 글리프는 회전시키지 않는다(빌보드) → 뒤집히지 않음.
///   8개 항목이라 30fps 재배치도 매우 저렴. 북(N)은 Cyan, 나머지는 옅은 회색.
struct CompassLabels: View {
    let diameter: CGFloat
    let heading: Double
    var showIntercardinal: Bool = true
    /// 북(N) 라벨 색 — 기본 DiveCore Cyan. V5 야간 모드는 accent(빨강) 주입.
    var northColor: Color = DiveColors.figmaCyan

    private struct DialLabel: Identifiable { let id: Int; let deg: Double; let text: String; let major: Bool }
    private var labels: [DialLabel] {
        var arr: [DialLabel] = [
            .init(id: 0, deg: 0,   text: "N", major: true),
            .init(id: 1, deg: 90,  text: "E", major: true),
            .init(id: 2, deg: 180, text: "S", major: true),
            .init(id: 3, deg: 270, text: "W", major: true),
        ]
        if showIntercardinal {
            arr += [
                .init(id: 4, deg: 45,  text: "NE", major: false),
                .init(id: 5, deg: 135, text: "SE", major: false),
                .init(id: 6, deg: 225, text: "SW", major: false),
                .init(id: 7, deg: 315, text: "NW", major: false),
            ]
        }
        return arr
    }

    var body: some View {
        let R = diameter / 2
        let c = CGPoint(x: R, y: R)
        let labelR = R - R * 0.31
        ZStack {
            ForEach(labels) { l in
                Text(l.text)
                    .font(.system(size: l.major ? R * 0.22 : R * 0.13,
                                  weight: .heavy, design: .rounded))
                    .foregroundColor(l.text == "N"
                                     ? northColor
                                     : (l.major ? Color.white.opacity(0.90) : Color.white.opacity(0.42)))
                    .position(compassPoint(center: c, radius: labelR, angleDeg: l.deg - heading))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - CompassDial (회전 그룹: 눈금 GPU 회전 + 라벨 수직 유지)

struct CompassDial: View {
    let diameter: CGFloat
    let heading: Double
    var showIntercardinal: Bool = true
    var northColor: Color = DiveColors.figmaCyan

    var body: some View {
        ZStack {
            // 눈금: 정적 렌더 → -heading 회전(GPU 컴포지팅, 부드러움)
            CompassTicks(diameter: diameter, northColor: northColor)
                .rotationEffect(.degrees(-heading))
            // 라벨: heading으로 직접 배치, 수직 유지
            CompassLabels(diameter: diameter, heading: heading,
                          showIntercardinal: showIntercardinal, northColor: northColor)
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - HeadingIndicator (12시 고정 러버 라인 ▲ — 현재 헤딩, 절대 회전 안 함)

struct HeadingIndicator: View {
    let diameter: CGFloat
    /// 고정 러버는 중립 흰색 — 회전하는 북(N, Cyan/accent)과 색이 겹치지 않아 heading≈0°에서도 구분된다.
    var color: Color = .white

    var body: some View {
        // 아래를 향하는 삼각형을 다이얼 상단(12시)에 고정. 흰색 = 현재 헤딩 기준선(북과 색 분리).
        Triangle()
            .fill(color)
            .frame(width: max(12, diameter * 0.10), height: max(9, diameter * 0.08))
            .rotationEffect(.degrees(180))
            .offset(y: -diameter / 2 + max(6, diameter * 0.05))
            .shadow(color: .black.opacity(0.5), radius: 1, y: 0.5)
    }
}

// MARK: - HeadingLockIndicator (링 위 목표 △ — Heading Lock, 기본 비활성)

/// targetHeading이 있으면 목표 방위에 빈 삼각형(△)을 링 위에 표시하고 안쪽을 향하게 회전.
///   현재 헤딩(러버 ▲)과의 오차에 따라 색(정렬=Green / 벗어남=Orange)을 바꿔 코스 유지 보조.
///   기본 nil = 비활성(렌더 없음) — 기능은 나중에 활성화, UI는 이미 준비됨.
struct HeadingLockIndicator: View {
    let diameter: CGFloat
    let heading: Double
    let targetHeading: Double?

    /// 정렬 판정 임계값(±도)
    private let onCourseTolerance: Double = 5

    /// 원형 최단 오차(-180…180)
    private func shortestDelta(_ raw: Double) -> Double {
        var d = raw.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    var body: some View {
        if let target = targetHeading {
            marker(target: target)
        }
    }

    @ViewBuilder
    private func marker(target: Double) -> some View {
        let R = diameter / 2
        let c = CGPoint(x: R, y: R)
        let screenAngle = target - heading
        let onCourse = abs(shortestDelta(target - heading)) <= onCourseTolerance
        let markerColor = onCourse ? DiveColors.figmaGreen : DiveColors.figmaOrange

        Triangle()
            .stroke(markerColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            .frame(width: max(12, diameter * 0.095), height: max(10, diameter * 0.08))
            // 안쪽(중심)을 향하도록: 화면각 φ에서 180+φ 회전
            .rotationEffect(.degrees(180 + screenAngle))
            .position(compassPoint(center: c, radius: R - max(6, diameter * 0.05), angleDeg: screenAngle))
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - DepthDisplay (수심 = 주 지표, NDL = 보조 안전 지표)

/// 계층: 수심 숫자(대) → 단위(소) → DEPTH 라벨. NDL은 크기로 명확히 하위(안전 정보라 유지).
struct DepthDisplay: View {
    let depthText: String
    let depthUnit: String
    let depthColor: Color
    let ndlText: String
    let ndlColor: Color

    var body: some View {
        HStack(spacing: 0) {
            // 수심 (hero)
            VStack(spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(depthText)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(depthColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .animation(nil, value: depthText)
                    Text(depthUnit)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color(white: 0.6))
                }
                Text("label.depth".localized)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                    .tracking(1.5)
            }
            .frame(maxWidth: .infinity)

            Rectangle()
                .fill(Color(white: 0.15))
                .frame(width: 1, height: 34)

            // NDL (보조)
            VStack(spacing: 1) {
                Text(ndlText)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundColor(ndlColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .animation(nil, value: ndlText)
                Text("label.ndl".localized)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                    .tracking(1.5)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\("label.depth".localized) \(depthText) \(depthUnit), \("label.ndl".localized) \(ndlText)"))
    }
}

// MARK: - CompassView (컨테이너 — CompassManager만 관찰해 30fps를 이 뷰로 격리)

struct CompassView: View {
    @ObservedObject var compassManager: CompassManager

    // 1Hz 값(DiveMainView에서 주입) — heading(30fps)과 분리
    let depthText: String
    let depthUnit: String
    let depthColor: Color
    let ndlText: String
    let ndlColor: Color

    /// Heading Lock 목표 방위(nil = 비활성). UI는 준비됨.
    var targetHeading: Double? = nil

    private var heading: Double { compassManager.heading }

    /// 나침반 사용 가능 여부 — 미가용/권한 거부 시 다이얼 대신 안내.
    private var compassUsable: Bool {
        compassManager.isAvailable &&
        compassManager.permissionStatus != .denied &&
        compassManager.permissionStatus != .restricted &&
        compassManager.permissionStatus != .unavailable
    }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            let compassZoneH = H * 0.62
            // 다이얼 지름 = 나침반 존에 들어가는 최대 정사각(모든 워치 크기 동적 대응)
            let dia = max(80, min(W - 6, compassZoneH - 4))

            VStack(spacing: 0) {
                // ── 나침반 존 (상단 ~62%) ──
                ZStack {
                    if compassUsable {
                        CompassDial(diameter: dia, heading: heading, showIntercardinal: true)
                        HeadingLockIndicator(diameter: dia, heading: heading, targetHeading: targetHeading)
                        HeadingIndicator(diameter: dia)     // 12시 고정 러버
                        headingReadout(dia: dia)            // 중심 방위 숫자 + 8방위
                    } else {
                        compassUnavailable(dia: dia)
                    }
                }
                .frame(width: dia, height: dia)
                .frame(maxWidth: .infinity, maxHeight: compassZoneH, alignment: .center)

                // ── 수심 존 (하단 ~38%) ──
                DepthDisplay(depthText: depthText, depthUnit: depthUnit, depthColor: depthColor,
                             ndlText: ndlText, ndlColor: ndlColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    // MARK: 중심 방위 읽기 (러버 ▲ 바로 아래 — 단일 시선 고정)

    @ViewBuilder
    private func headingReadout(dia: CGFloat) -> some View {
        let deg = (Int(heading.rounded()) % 360 + 360) % 360
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(String(format: "%03d", deg))
                    .font(.system(size: dia * 0.26, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                Text("°")
                    .font(.system(size: dia * 0.12, weight: .bold, design: .rounded))
                    .foregroundColor(Color(white: 0.6))
            }
            Text(cardinal8(heading))
                .font(.system(size: dia * 0.15, weight: .heavy, design: .rounded))
                .foregroundColor(DiveColors.figmaCyan)
                .tracking(2)
        }
        // 러버(▲)와 시선을 맞추기 위해 중심에서 약간 위로
        .offset(y: -dia * 0.02)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(deg)°, \(cardinal8(heading))"))
    }

    // MARK: 나침반 미가용 상태

    @ViewBuilder
    private func compassUnavailable(dia: CGFloat) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "location.slash")
                .font(.system(size: dia * 0.22, weight: .semibold))
                .foregroundColor(Color(white: 0.35))
            Text(compassManager.permissionStatus == .denied || compassManager.permissionStatus == .restricted
                 ? "compass.permission_needed".localized
                 : "compass.unavailable".localized)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(white: 0.6))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 8)
        }
        .frame(width: dia, height: dia)
    }
}

#endif
