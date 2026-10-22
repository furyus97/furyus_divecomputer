//
//  DatumClassicGate.swift
//  watch Watch App
//
//  2.2 (오너 결정 2026-09-28 추가 결정 5): 워치 클래식(미니멀) 레이아웃이 Datum 재도안으로 그려지는가 — **이 한 곳이 정한다.**
//
//   · 켜짐: 클래식은 DatumClassicScreen 하나(ScubaMainScreenV2.datumClassicBody). 사용자 색·테마를 읽지 않고,
//     v1 색 테마(DisplayColorTheme)도 classicDark로 그린다(DiveColorTheme.theme(for:)). 정지·감압 카드는 타일 없이.
//   · 꺼짐(롤백 경로): 2.2(154)와 같다 — legacyBody, 다섯 v1 테마 팔레트, 정지·감압 카드 타일,
//     155의 클래식 잘림·시계 수정(ClassicTopBannerLayout의 시계 비킴)은 그대로 적용된다.
//   저장된 테마·색 값은 어느 쪽에서도 지우지 않는다(DisplayColorTheme 디코드는 값을 보존한다) — 플래그를 끄면
//   사용자의 종전 선택이 그대로 돌아온다.
//
//  2.2 (오너 추가 결정 3·5, 2026-09-28 — 화면별 플래그): 워치 클래식 플래그 UIRenewal.datumClassic(Release ON)을 읽는 **유일한 곳**이다.
//  클래식만 되돌리려면 그 플래그의 `#else` 한 줄(두 타깃)만 false로 — 워치 Ready·팔레트 플래그와 아이폰 플래그는 그대로 남는다.
//  아이폰의 같은 이름 도우미(DiveComputer/DatumClassicGate.swift)가 '다이빙 디스플레이'의 테마 선택·미리보기를 같은 규칙으로 정한다.
//  클래식 경로는 UIRenewal.datumClassic을 직접 읽지 않고, **다른 화면의 플래그를 따르는 색 토큰도 거치지 않는다** — DiveColors.figmaCyan·
//  depth·ascent·surfaceInterval·v5AccentBlue·depthColor(for:)와 DatumWatchPalette.accent(legacy:)·heart(legacy:)는 워치 팔레트 플래그
//  (UIRenewal.datumFreedivePalette — 보드 밖 액센트 교체 §1.1)를 읽는다. 클래식 롤백 경로가 그런 토큰을 쓰면 클래식만 꺼도 그 자리에
//  보드 블루가 남는다. 클래식의 보드 밖 액센트는
//  아래 `accent` 하나다. DatumClassicGateTests가 호출부와, 클래식 롤백 경로 전체(본문·하위 뷰·카드·배너)에 플래그 토큰이 없음을 고정한다.
//

import SwiftUI

enum DatumClassicGate {
    static var isOn: Bool { UIRenewal.datumClassic }
}

extension DatumClassicGate {
    /// 클래식 경로의 보드 밖 액센트 — 켜지면 보드 블루 #4BA3EC, 꺼지면 2.2(154)의 Pressure Cyan #16C7D9.
    ///   클래식 3페이지(나침반 카드)의 방위 문자·테이프의 N/E/S/W 라벨·북쪽 빛·중앙 표지가 쓴다. 종전에는 DiveColors.figmaCyan이었고,
    ///   그 토큰은 워치 팔레트 플래그(datumFreedivePalette)를 따른다 — 화면별 플래그로 나뉜 뒤 그대로 두면 클래식만 끈 롤백에서
    ///   나침반만 보드 블루로 남는다(리뷰 지적 2026-09-28). 이 토큰은 클래식 플래그 하나만 따른다.
    static var accent: Color { isOn ? DatumWatchPalette.accent : DiveColors.pressureCyan }
}
