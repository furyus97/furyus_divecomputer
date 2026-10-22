//
//  DatumClassicGate.swift
//  DiveComputer
//
//  2.2 (오너 결정 2026-09-28 추가 결정 5): 워치 클래식(미니멀) 레이아웃이 Datum 재도안인가 — 아이폰 쪽의 **한 곳.**
//
//   · 켜짐: '다이빙 디스플레이'의 클래식은 칸 값만 고른다(테마 프리셋·액센트·개별 색 선택 숨김), 미리보기는
//     DatumClassicHeroPreview, 클래식 설명은 '색상 커스텀 가능'이 빠진 문구. v1 색 테마(DisplayColorTheme)는 classicDark로 그린다.
//   · 꺼짐(롤백 경로): 2.2(154)와 같다 — 테마 프리셋·액센트·개별 색 섹션, ClassicHeroPreview(사용자 색), 다섯 v1 테마 팔레트.
//   저장된 테마·색 값은 어느 쪽에서도 지우지 않는다 — 플래그를 끄면 사용자의 종전 선택이 그대로 돌아온다.
//
//  워치가 무엇을 그리는지는 워치의 같은 이름 도우미(watch Watch App/DatumClassicGate.swift)가 정한다. 두 타깃의 플래그는
//  같은 Release 값(ON)과 같은 DEBUG 인자(-uirLegacy · -uirDatumOff classic)로 함께 움직이므로 설정 화면과 워치 화면이 어긋나지 않는다.
//  2.2 (오너 추가 결정 3·5, 2026-09-28 — 화면별 플래그): 아이폰의 UIRenewal.datumClassic(워치 플래그의 짝)을 읽는 **유일한 곳**이다.
//  클래식 설정·미리보기는 그 플래그를 직접 읽지 않는다 — DatumClassicGateTests가 호출부를 고정한다. 같은 화면의 탭 바 아래 여백은
//  시스템 탭 바 술어(UIRenewal.usesSystemTabBar — phase2TodayIA && datumNavigation), 설정 화면 크롬의 색은 색·배경 플래그(datumSurfaces)를
//  따른다(클래식 판정이 아니다).
//

import Foundation

enum DatumClassicGate {
    static var isOn: Bool { UIRenewal.datumClassic }
}
