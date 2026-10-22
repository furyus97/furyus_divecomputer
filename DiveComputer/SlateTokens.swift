//
//  SlateTokens.swift
//  DiveComputer (iPhone)
//
//  "Pressure Slate" 시맨틱 토큰 — UX 리뉴얼 Phase 1 (승인: docs/ux-renewal/PROPOSAL-pressure-slate-v1.md)
//
//  단일 의미 원칙: red=critical, amber=caution/stop, green=confirmed/clear, cyan=current/action.
//  색상만으로 안전 상태를 구분하지 않는다 — 소비처는 항상 icon+label+shape+haptic을 병행할 것.
//  라이트 모드는 contrast-safe deep variant(WCAG AA)를 사용한다.
//  기존 DiveDesignSystem의 시맨틱 토큰들은 Phase 1에서 이 값들로 재지정된다(호출부 불변) —
//  신규 화면(Phase 2+)은 이 파일을 직접 소비한다.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Colors

enum SlateColors {
    #if os(iOS)
    /// 배경 — dark: Abyss / light: Foam
    static var bg: Color { Datum.pick(slateBg, Datum.Color.bgBase) }   // Datum: systemGroupedBackground
    fileprivate static let slateBg = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0, alpha: 1)   // Abyss #061018
            : UIColor(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0, alpha: 1)   // Foam #F3F7F6
    })
    /// 카드 표면
    static var surface: Color { Datum.pick(slateSurface, Datum.Color.bgCard) }   // Datum: secondarySystemGroupedBackground
    fileprivate static let slateSurface = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0, alpha: 1)   // #0B1B26
            : UIColor.white
    })
    /// 본문 텍스트 — dark: Foam / light: deep slate
    static var text: Color { Datum.pick(slateText, Datum.Color.textPrimary) }   // Datum: text.primary
    fileprivate static let slateText = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0, alpha: 1)
            : UIColor(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0, alpha: 1)
    })
    /// 보조 텍스트
    static var textDim: Color { Datum.pick(slateTextDim, Datum.Color.textSecondary) }   // Datum: text.secondary
    fileprivate static let slateTextDim = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0, alpha: 0.60)
            : UIColor(red: 0x3D/255.0, green: 0x4C/255.0, blue: 0x57/255.0, alpha: 1)   // #3D4C57
    })

    /// current/action — Pressure Cyan (light: deep variant, 흰 배경 위 AA)
    static var current: Color { Datum.pick(slateCurrent, Datum.Color.accent) }   // Datum: Pressure Cyan → 보드 블루
    fileprivate static let slateCurrent = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0, alpha: 1)   // #16C7D9
            : UIColor(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0, alpha: 1)   // #0B7C8A
    })
    /// confirmed/clear — Clearance Green
    static let clear = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0, alpha: 1)   // #42D384
            : UIColor(red: 0x18/255.0, green: 0x7A/255.0, blue: 0x4B/255.0, alpha: 1)   // #187A4B
    })
    /// caution/stop — Stop Amber
    static let caution = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0, alpha: 1)   // #FFB224
            : UIColor(red: 0x8A/255.0, green: 0x5B/255.0, blue: 0x00/255.0, alpha: 1)   // #8A5B00
    })
    /// critical — Critical Coral (critical 전용 — caution과 혼용 금지)
    static let critical = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0, alpha: 1)   // #FF5156
            : UIColor(red: 0xB2/255.0, green: 0x1E/255.0, blue: 0x27/255.0, alpha: 1)   // #B21E27
    })
    /// 중립 정보(비안전) — 구 statBlue/statViolet 계열의 rainbow 해소용 단일 톤
    static let info = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0, alpha: 1)   // #7FA3B8
            : UIColor(red: 0x46/255.0, green: 0x60/255.0, blue: 0x6E/255.0, alpha: 1)   // #46606E
    })
    /// CTA 채움 배경(흰 글자 AA) — 양 모드 동일 deep pressure-cyan
    static var ctaFill: Color { Datum.pick(slateCtaFill, Datum.Color.accentFill) }   // Datum: CTA 채움 #0B6BB8
    fileprivate static let slateCtaFill = Color(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0)     // #0B7C8A (흰 글자 ~4.6:1)
    #else
    // 미컴파일 데드 브랜치 — 이 파일은 iPhone 타깃 전용(watch 예외 9파일 목록에 없음).
    //   인덱서/타 플랫폼 대비 다크 값 고정 폴백 (watch용 토큰은 `watch Watch App/SlateTokens.swift`).
    static let bg = Color(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0)
    static let surface = Color(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0)
    static let text = Color(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0)
    static let textDim = Color(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0).opacity(0.60)
    static let current = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)
    static let clear = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)
    static let caution = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)
    static let critical = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)
    static let info = Color(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0)
    static let ctaFill = Color(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0)
    #endif

    /// 미디어·3D 씬 위 고정 다크 패널 — 모드 무관(항상 어두운 콘텐츠 위). blur/material 대체.
    static let overlayPanel = Color(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0).opacity(0.88)
    /// 미디어·3D 씬 위 고정 액센트 — 항상 다크 위이므로 Pressure Cyan 원색 고정.
    static var overlayAccent: Color { Datum.pick(slateOverlayAccent, Datum.Color.accentOnDark) }   // Datum: 어두운 미디어·3D 위 보드 블루 #4BA3EC
    fileprivate static let slateOverlayAccent = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)

    // Depth Rail (Phase 2+ 소비 — 값만 선정의)
    /// surface datum·눈금 — textDim 재사용
    static var railDatum: Color { textDim }
    /// safety-stop band 음영(3–6m)
    static let railBandOpacityDark: Double = 0.25
    static let railBandOpacityLight: Double = 0.20
}

// MARK: - Grid / Radius (4pt grid · Phone control 12 / container 18)

enum SlateGrid {
    static let s4: CGFloat = 4
    static let s8: CGFloat = 8
    static let s12: CGFloat = 12
    static let s16: CGFloat = 16
    static let s20: CGFloat = 20
    static let s24: CGFloat = 24
    static let s32: CGFloat = 32
}

enum SlateRadius {
    /// 컨트롤(버튼·칩·입력)
    static let control: CGFloat = 12
    /// 컨테이너(카드·시트 내 패널)
    static let container: CGFloat = 18
}

// MARK: - Typography
//
// 본문 = SF Pro Text(시스템 기본), 계측 데이터 = SF Mono 또는 monospacedDigit.
// 전역 rounded fitness 스타일 금지 — design: .rounded 사용 금지.

enum SlateType {
    /// 히어로 계측(수심 등) — 고정 크기 + 등폭 숫자
    static let metricHero = Font.system(size: 56, weight: .semibold).monospacedDigit()
    /// 보조 계측
    static let metric = Font.system(size: 28, weight: .semibold).monospacedDigit()
    /// 소형 계측(행 내 수치)
    static let metricSmall = Font.system(size: 17, weight: .semibold).monospacedDigit()
    /// 본문 (Dynamic Type)
    static let body = Font.body
    /// 라벨 (Dynamic Type)
    static let label = Font.footnote.weight(.semibold)
    /// 캡션
    static let caption = Font.caption
}
