//
//  SlateTokens.swift
//  watch Watch App
//
//  "Pressure Slate" 시맨틱 토큰 — UX 리뉴얼 Phase 1 (승인: docs/ux-renewal/PROPOSAL-pressure-slate-v1.md)
//
//  Watch는 다크 고정(수중 가독성) — 라이트 변형 없음.
//  단일 의미 원칙: red=critical, amber=caution/stop, green=confirmed/clear, cyan=current/action.
//  색상만으로 안전 상태를 구분하지 않는다 — icon+label+shape+haptic 병행 필수.
//  기존 DiveDesignSystem(figma*/v5Accent*)은 Phase 1에서 이 값들로 재지정된다(호출부 불변) —
//  VNext 렌더러(Phase 4+)는 이 파일을 직접 소비한다.
//

import SwiftUI

// MARK: - Colors (다크 고정)

enum SlateColors {
    /// 배경 — Abyss
    static let bg = Color(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0)          // #061018
    /// 카드 표면
    static let surface = Color(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0)     // #0B1B26
    /// 본문 텍스트 — Foam
    static let text = Color(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0)        // #F3F7F6
    /// 보조 텍스트
    static let textDim = Color(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0).opacity(0.60)

    /// current/action — Pressure Cyan
    static let current = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)     // #16C7D9
    /// confirmed/clear — Clearance Green
    static let clear = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)       // #42D384
    /// caution/stop — Stop Amber
    static let caution = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)     // #FFB224
    /// critical — Critical Coral (critical 전용 — caution과 혼용 금지)
    static let critical = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)    // #FF5156

    // Global Safety Rail / Depth Rail (Phase 4+ 소비 — 값만 선정의)
    static var railDatum: Color { textDim }
    static let railBandOpacity: Double = 0.25
}

// MARK: - Grid / Radius (4pt grid · Watch control 8 / container 12)

enum SlateGrid {
    static let s4: CGFloat = 4
    static let s8: CGFloat = 8
    static let s12: CGFloat = 12
    static let s16: CGFloat = 16
    static let s20: CGFloat = 20
}

enum SlateRadius {
    /// 컨트롤(버튼·칩)
    static let control: CGFloat = 8
    /// 컨테이너(카드·패널)
    static let container: CGFloat = 12
}

// MARK: - Typography
//
// 본문 = SF Compact(시스템 기본), 계측 데이터 = 등폭 숫자(monospacedDigit).
// rounded fitness 스타일 금지 — 신규 코드에서 design: .rounded 사용 금지.
// (기존 레거시/V5 렌더러의 rounded 원시 호출부는 Phase 4 VNext 대체·Phase 7 정리에서 제거 —
//  수중 화면 레이아웃 불가침 원칙상 Phase 1에서 글꼴 메트릭을 건드리지 않는다.)

enum SlateType {
    /// 히어로 계측(수심)
    static let metricHero = Font.system(size: 54, weight: .semibold).monospacedDigit()
    /// 보조 계측(NDL·시간)
    static let metric = Font.system(size: 24, weight: .semibold).monospacedDigit()
    /// 소형 계측
    static let metricSmall = Font.system(size: 15, weight: .semibold).monospacedDigit()
    /// 라벨(계측 캡션)
    static let label = Font.system(size: 11, weight: .semibold)
    /// 본문
    static let body = Font.body
}
