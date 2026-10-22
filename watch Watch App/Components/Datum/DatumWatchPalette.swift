//
//  DatumWatchPalette.swift
//  watch Watch App
//
//  2.3 Datum (오너 결정 2026-09-27 §1) — 워치 쪽 Datum 표면이 쓰는 색 몇 가지.
//
//  새 색은 두 개뿐이다: 심박 잉크(#F07FC0)와 탭할 수 있는 플래터(#1C1C1E). 나머지는 이미 승인된 다이브 보드
//  팔레트(DiveColors.v5Reference* · 상태색)를 **별칭으로만** 가리킨다 — 보드 페이지 0–4의 픽셀은 바뀌지 않는다.
//
//  · 액센트는 보드 블루 #4BA3EC 하나다(§1.1 — iPhone·Watch 공통). 선택 상태·주요 행동·정보 강조에만 쓴다.
//  · 상태색(caution #FFB224 · critical #FF5156 · clear #42D384)은 **술어 뒤에서만** 칠한다(CLAUDE.md 'semantic colors are state-only').
//  · 심박은 빨강이 아니다(§1.7) — 빨강은 실제 경고 상태(ppO₂·상승·감압·센서 상실)용이다. #F07FC0은 critical(358°)에서
//    33°, caution(40°)·clear(147°)와도 20° 이상 떨어진 마젠타 계열이다(`DatumWatchPaletteTests`가 색상각을 잰다).
//    systemPink(#FF375F, 348°)는 critical과 10°라 경고와 섞여 읽혀 쓰지 않는다.
//  · 이 파일의 이름이 긴 것은 iPhone Datum 토큰 층(`Datum.*`, 다른 레인)과 타입 이름이 부딪치지 않게 하려는 것이다.
//

import SwiftUI

enum DatumWatchPalette {
    /// 액센트 — 보드 블루 #4BA3EC(= `DiveColors.v5ReferenceBlue`). 라벨·선택·주요 행동.
    static var accent: Color { DiveColors.v5ReferenceBlue }
    /// 계기 라벨 — 보드와 같은 파랑(라벨은 정체성, 값은 상태 — P03).
    static var label: Color { DiveColors.v5ReferenceBlue }
    /// 단위·보조 문구 — 보드 회색 #9AA0A6.
    static var unit: Color { DiveColors.v5LabelGray }
    /// 헤어라인 — 보드 규칙선(흰색 16 %).
    static var rule: Color { DiveColors.v5ReferenceRule }
    /// 가스 코드(AIR·EAN32) — 보드 가스 잉크 #92BFE0.
    static var gas: Color { DiveColors.v5ReferenceGas }
    /// caution(주의) — 술어 뒤에서만.
    static var caution: Color { DiveColors.v5AccentOrange }
    /// critical(위험) — 술어 뒤에서만.
    static var critical: Color { DiveColors.v5AccentRed }

    /// 심박 잉크 #F07FC0 — 경고가 아닌 모든 심박 표시(프리다이빙 보드, 클래식 머리줄, 로그 상세).
    static let heartRGB: (r: Double, g: Double, b: Double) = (0xF0 / 255.0, 0x7F / 255.0, 0xC0 / 255.0)
    static let heart = Color(red: heartRGB.r, green: heartRGB.g, blue: heartRGB.b)

    /// 탭할 수 있는 표면의 플래터 #1C1C1E(P04 — 면은 손이 닿는 곳에만). 다이브 계기에는 쓰지 않는다.
    static let platter = Color(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0)

    /// 2.1까지 워치 비보드 표면의 액센트 — Pressure Cyan #16C7D9(`DiveColors.figmaCyan`/`v5AccentBlue`의 원값).
    static let pressureCyanRGB: (r: Double, g: Double, b: Double) = (0x16 / 255.0, 0xC7 / 255.0, 0xD9 / 255.0)

    /// 워치 팔레트 플래그(UIRenewal.datumFreedivePalette)가 켜져 있으면 보드 블루, 아니면 종전 색 — 보드 밖 표면의 액센트 교체 한 곳(§1.1).
    ///   플래그가 꺼져 있으면 `legacy`를 그대로 돌려준다(오너 결정 §1.10 — 꺼지면 종전 그대로). 클래식은 이것을 쓰지 않는다
    ///   (DatumClassicGate.accent — 클래식 플래그 하나만 따른다).
    static func accent(legacy: Color) -> Color {
        UIRenewal.datumFreedivePalette ? accent : legacy
    }

    /// 경고가 아닌 심박 표시의 색 — 워치 팔레트 플래그가 켜져 있으면 마젠타, 아니면 종전 색.
    static func heart(legacy: Color) -> Color {
        UIRenewal.datumFreedivePalette ? heart : legacy
    }
}
