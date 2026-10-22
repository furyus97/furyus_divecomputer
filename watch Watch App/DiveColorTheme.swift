//
//  DiveColorTheme.swift
//  watch Watch App
//
//  5개 색상 테마 정의 — DiveMainView에서 동적 적용
//  2.2 (오너 결정 2026-09-28 추가 결정 5): 155가 은퇴시켰던 네 팔레트(oceanBlue·garminStyle·mk3iStyle·highContrast)를
//  2.2(154)와 같게 되돌렸다 — 워치 Datum 클래식이 꺼진 롤백 경로는 154와 같아야 한다. 켜져 있으면 theme(for:)가
//  저장값과 무관하게 classicDark를 준다(DatumClassicGate 한 곳이 정한다). 이 파일은 아이폰·워치 두 사본이 같다.
//

import SwiftUI

// MARK: - Dive Color Theme

struct DiveColorTheme {
    // 배경
    let background: Color
    let surfaceCard: Color
    let surfaceElevated: Color
    let divider: Color

    // 주요 데이터 색상
    let depthColor: Color         // 수심 (히어로)
    let timeColor: Color          // 시간
    let maxDepthColor: Color      // 최대 수심
    let tempColor: Color          // 수온
    let heartRateColor: Color     // 심박수
    let ndlSafeColor: Color       // NDL 안전
    let ndlWarningColor: Color    // NDL 경고
    let ndlDangerColor: Color     // NDL 위험
    let ascentColor: Color        // 상승 속도
    let safetyStopColor: Color    // 안전 정지
    let decoColor: Color          // 감압 경고

    // Figma 강조 색상 (카드/보더용)
    let accentPrimary: Color      // 주 강조 (Cyan 계열)
    let accentSecondary: Color    // 보조 강조 (Orange 계열)
    let accentDanger: Color       // 위험 강조 (Red 계열)
    let accentSafe: Color         // 안전 강조 (Green 계열)
    let accentWarning: Color      // 경고 강조 (Yellow 계열)

    // 카드 보더
    let cardBackground: Color
    let cardBorderPrimary: Color
    let cardBorderSecondary: Color
    let cardBorderDanger: Color
    let cardBorderGray: Color

    // 라벨
    let labelPrimary: Color
    let labelSecondary: Color
    let labelTertiary: Color
}

// MARK: - Theme Factory

extension DiveColorTheme {

    /// 테마 enum으로부터 DiveColorTheme 인스턴스 생성
    ///   2.2 (추가 결정 5): Datum 클래식이 켜져 있으면(`datumClassic`, 기본값은 DatumClassicGate) 단일 디자인 — 저장값과 무관하게
    ///   classicDark. 꺼져 있으면 2.2(154)와 같이 저장된 테마의 팔레트다. 저장값은 바꾸지 않으므로 롤백하면 종전 팔레트가 돌아온다.
    static func theme(for style: DisplayColorTheme, datumClassic: Bool = DatumClassicGate.isOn) -> DiveColorTheme {
        if datumClassic { return classicDark }
        switch style {
        case .classicDark:  return classicDark
        case .oceanBlue:    return oceanBlue
        case .garminStyle:  return garminStyle
        case .mk3iStyle:    return mk3iStyle
        case .highContrast: return highContrast
        }
    }

    // MARK: - Classic Dark (현재 DiveColors 동일)

    static let classicDark = DiveColorTheme(
        background: .black,
        surfaceCard: Color(white: 0.09),
        surfaceElevated: Color(white: 0.13),
        divider: Color(white: 0.22),
        depthColor: Color(red: 0.0, green: 0.90, blue: 1.0),       // #00E5FF
        timeColor: .white,
        maxDepthColor: Color(red: 1.0, green: 0.60, blue: 0.0),    // #FF9900
        tempColor: Color(red: 0.0, green: 1.0, blue: 1.0),         // #00FFFF (figmaCyan)
        heartRateColor: Color(red: 1.0, green: 0.25, blue: 0.25),  // #FF4040
        ndlSafeColor: Color(red: 0.13, green: 0.85, blue: 0.32),   // #22D951
        ndlWarningColor: Color(red: 1.0, green: 0.84, blue: 0.0),  // #FFD600
        ndlDangerColor: Color(red: 1.0, green: 0.25, blue: 0.25),  // #FF4040
        ascentColor: Color(red: 0.0, green: 0.90, blue: 1.0),      // #00E5FF
        safetyStopColor: Color(red: 1.0, green: 0.75, blue: 0.0),  // #FFBF00
        decoColor: Color(red: 1.0, green: 0.20, blue: 0.20),       // #FF3333
        accentPrimary: Color(red: 0.0, green: 1.0, blue: 1.0),     // figmaCyan
        accentSecondary: Color(red: 1.0, green: 0.55, blue: 0.0),  // figmaOrange
        accentDanger: Color(red: 1.0, green: 0.25, blue: 0.25),    // figmaRed
        accentSafe: Color(red: 0.13, green: 0.85, blue: 0.32),     // figmaGreen
        accentWarning: Color(red: 1.0, green: 0.84, blue: 0.0),    // figmaYellow
        cardBackground: Color(white: 0.07),
        cardBorderPrimary: Color(red: 0.0, green: 0.55, blue: 0.55),
        cardBorderSecondary: Color(red: 0.78, green: 0.35, blue: 0.0),
        cardBorderDanger: Color(red: 0.75, green: 0.20, blue: 0.20),
        cardBorderGray: Color(white: 0.30),
        labelPrimary: Color(white: 0.95),
        labelSecondary: Color(white: 0.55),
        labelTertiary: Color(white: 0.35)
    )

    // MARK: - Ocean Blue (진한 남색 배경 + 푸른 강조)

    static let oceanBlue = DiveColorTheme(
        background: Color(red: 0.02, green: 0.05, blue: 0.15),
        surfaceCard: Color(red: 0.04, green: 0.08, blue: 0.20),
        surfaceElevated: Color(red: 0.06, green: 0.12, blue: 0.25),
        divider: Color(red: 0.10, green: 0.18, blue: 0.35),
        depthColor: Color(red: 0.30, green: 0.80, blue: 1.0),      // 밝은 하늘색
        timeColor: Color(white: 0.95),
        maxDepthColor: Color(red: 1.0, green: 0.70, blue: 0.20),   // 황금색
        tempColor: Color(red: 0.50, green: 0.85, blue: 1.0),       // 연한 하늘색
        heartRateColor: Color(red: 1.0, green: 0.40, blue: 0.40),  // 연한 빨강
        ndlSafeColor: Color(red: 0.20, green: 0.90, blue: 0.50),   // 해초 초록
        ndlWarningColor: Color(red: 1.0, green: 0.80, blue: 0.20), // 앰버
        ndlDangerColor: Color(red: 1.0, green: 0.30, blue: 0.30),  // 빨강
        ascentColor: Color(red: 0.30, green: 0.80, blue: 1.0),
        safetyStopColor: Color(red: 1.0, green: 0.80, blue: 0.20),
        decoColor: Color(red: 1.0, green: 0.25, blue: 0.25),
        accentPrimary: Color(red: 0.30, green: 0.75, blue: 1.0),
        accentSecondary: Color(red: 1.0, green: 0.70, blue: 0.20),
        accentDanger: Color(red: 1.0, green: 0.35, blue: 0.35),
        accentSafe: Color(red: 0.20, green: 0.90, blue: 0.50),
        accentWarning: Color(red: 1.0, green: 0.80, blue: 0.20),
        cardBackground: Color(red: 0.03, green: 0.06, blue: 0.18),
        cardBorderPrimary: Color(red: 0.15, green: 0.40, blue: 0.65),
        cardBorderSecondary: Color(red: 0.65, green: 0.45, blue: 0.10),
        cardBorderDanger: Color(red: 0.65, green: 0.20, blue: 0.20),
        cardBorderGray: Color(red: 0.12, green: 0.20, blue: 0.35),
        labelPrimary: Color(white: 0.93),
        labelSecondary: Color(red: 0.45, green: 0.55, blue: 0.70),
        labelTertiary: Color(red: 0.30, green: 0.38, blue: 0.50)
    )

    // MARK: - Garmin Style (노란/주황 강조)

    static let garminStyle = DiveColorTheme(
        background: .black,
        surfaceCard: Color(white: 0.08),
        surfaceElevated: Color(white: 0.12),
        divider: Color(white: 0.20),
        depthColor: Color(red: 1.0, green: 0.85, blue: 0.0),       // 밝은 노란색
        timeColor: .white,
        maxDepthColor: Color(red: 1.0, green: 0.55, blue: 0.0),    // 주황
        tempColor: Color(red: 1.0, green: 0.75, blue: 0.30),       // 연한 주황
        heartRateColor: Color(red: 1.0, green: 0.30, blue: 0.30),  // 빨강
        ndlSafeColor: Color(red: 0.0, green: 0.85, blue: 0.35),    // 초록
        ndlWarningColor: Color(red: 1.0, green: 0.65, blue: 0.0),  // 진한 주황
        ndlDangerColor: Color(red: 1.0, green: 0.20, blue: 0.20),  // 빨강
        ascentColor: Color(red: 1.0, green: 0.85, blue: 0.0),
        safetyStopColor: Color(red: 1.0, green: 0.65, blue: 0.0),
        decoColor: Color(red: 1.0, green: 0.20, blue: 0.20),
        accentPrimary: Color(red: 1.0, green: 0.85, blue: 0.0),
        accentSecondary: Color(red: 1.0, green: 0.55, blue: 0.0),
        accentDanger: Color(red: 1.0, green: 0.25, blue: 0.25),
        accentSafe: Color(red: 0.0, green: 0.85, blue: 0.35),
        accentWarning: Color(red: 1.0, green: 0.65, blue: 0.0),
        cardBackground: Color(white: 0.06),
        cardBorderPrimary: Color(red: 0.60, green: 0.50, blue: 0.0),
        cardBorderSecondary: Color(red: 0.65, green: 0.35, blue: 0.0),
        cardBorderDanger: Color(red: 0.70, green: 0.18, blue: 0.18),
        cardBorderGray: Color(white: 0.25),
        labelPrimary: Color(white: 0.95),
        labelSecondary: Color(white: 0.50),
        labelTertiary: Color(white: 0.32)
    )

    // MARK: - MK3i Style (Shearwater — 초록 on 검정)

    static let mk3iStyle = DiveColorTheme(
        background: .black,
        surfaceCard: Color(white: 0.06),
        surfaceElevated: Color(white: 0.10),
        divider: Color(white: 0.18),
        depthColor: Color(red: 0.0, green: 1.0, blue: 0.0),        // 순수 초록
        timeColor: Color(red: 0.0, green: 0.90, blue: 0.0),
        maxDepthColor: Color(red: 0.0, green: 0.80, blue: 0.0),    // 짙은 초록
        tempColor: Color(red: 0.0, green: 0.85, blue: 0.0),
        heartRateColor: Color(red: 1.0, green: 0.30, blue: 0.30),  // 빨강 (심박은 항상 빨강)
        ndlSafeColor: Color(red: 0.0, green: 1.0, blue: 0.0),      // 밝은 초록
        ndlWarningColor: Color(red: 1.0, green: 0.85, blue: 0.0),  // 노랑
        ndlDangerColor: Color(red: 1.0, green: 0.20, blue: 0.20),  // 빨강
        ascentColor: Color(red: 0.0, green: 0.90, blue: 0.0),
        safetyStopColor: Color(red: 1.0, green: 0.85, blue: 0.0),
        decoColor: Color(red: 1.0, green: 0.20, blue: 0.20),
        accentPrimary: Color(red: 0.0, green: 1.0, blue: 0.0),
        accentSecondary: Color(red: 0.0, green: 0.70, blue: 0.0),
        accentDanger: Color(red: 1.0, green: 0.25, blue: 0.25),
        accentSafe: Color(red: 0.0, green: 1.0, blue: 0.0),
        accentWarning: Color(red: 1.0, green: 0.85, blue: 0.0),
        cardBackground: Color(white: 0.04),
        cardBorderPrimary: Color(red: 0.0, green: 0.50, blue: 0.0),
        cardBorderSecondary: Color(red: 0.0, green: 0.40, blue: 0.0),
        cardBorderDanger: Color(red: 0.65, green: 0.18, blue: 0.18),
        cardBorderGray: Color(white: 0.22),
        labelPrimary: Color(red: 0.0, green: 0.95, blue: 0.0),
        labelSecondary: Color(red: 0.0, green: 0.55, blue: 0.0),
        labelTertiary: Color(red: 0.0, green: 0.35, blue: 0.0)
    )

    // MARK: - High Contrast (흰 on 검정 — 저시야용)

    static let highContrast = DiveColorTheme(
        background: .black,
        surfaceCard: Color(white: 0.05),
        surfaceElevated: Color(white: 0.10),
        divider: Color(white: 0.30),
        depthColor: .white,                                          // 순백
        timeColor: .white,
        maxDepthColor: .white,
        tempColor: Color(white: 0.90),
        heartRateColor: Color(red: 1.0, green: 0.30, blue: 0.30),  // 빨강 유지
        ndlSafeColor: .white,
        ndlWarningColor: Color(red: 1.0, green: 0.85, blue: 0.0),  // 노랑 유지
        ndlDangerColor: Color(red: 1.0, green: 0.20, blue: 0.20),  // 빨강 유지
        ascentColor: .white,
        safetyStopColor: Color(red: 1.0, green: 0.85, blue: 0.0),
        decoColor: Color(red: 1.0, green: 0.20, blue: 0.20),
        accentPrimary: .white,
        accentSecondary: Color(white: 0.85),
        accentDanger: Color(red: 1.0, green: 0.30, blue: 0.30),
        accentSafe: .white,
        accentWarning: Color(red: 1.0, green: 0.85, blue: 0.0),
        cardBackground: Color(white: 0.05),
        cardBorderPrimary: Color(white: 0.60),
        cardBorderSecondary: Color(white: 0.50),
        cardBorderDanger: Color(red: 0.75, green: 0.20, blue: 0.20),
        cardBorderGray: Color(white: 0.40),
        labelPrimary: .white,
        labelSecondary: Color(white: 0.65),
        labelTertiary: Color(white: 0.40)
    )
}

// MARK: - Theme-aware NDL Color Helper

extension DiveColorTheme {
    /// NDL 값에 따른 색상 반환 (안전/경고/위험)
    func ndlColor(for ndl: Int) -> Color {
        if ndl >= 10 {
            return ndlSafeColor
        } else if ndl >= 5 {
            return ndlWarningColor
        } else {
            return ndlDangerColor
        }
    }

    /// 필드 타입에 맞는 값 색상 반환
    func valueColor(for field: DiveDataField) -> Color {
        switch field {
        case .depth:        return depthColor
        case .maxDepth:     return maxDepthColor
        case .avgDepth:     return accentPrimary
        case .ndl:          return ndlSafeColor   // 동적으로 ndlColor(for:) 사용 권장
        case .diveTime:     return timeColor
        case .waterTemp:    return tempColor
        case .ascentRate:   return ascentColor
        case .heartRate:    return heartRateColor
        case .tissueLoad:       return accentPrimary
        case .safetyStop:       return safetyStopColor
        case .gf:               return accentPrimary
        }
    }

    /// 필드 타입에 맞는 카드 보더 색상 반환
    func borderColor(for field: DiveDataField) -> Color {
        switch field {
        case .depth, .avgDepth, .diveTime, .waterTemp, .ascentRate, .tissueLoad, .gf:
            return cardBorderPrimary
        case .maxDepth:
            return cardBorderSecondary
        case .ndl, .safetyStop:
            return accentSafe.opacity(0.5)
        case .heartRate:
            return cardBorderDanger
        }
    }
}
