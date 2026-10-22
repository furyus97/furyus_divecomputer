//
//  DatumNavigation.swift
//  DiveComputer (iPhone)
//
//  Datum 첫 교체분(datum-nav, 오너 결정 2026-09-27 §1.4·§1.5) — UIRenewal.datumNavigation 뒤에서만 쓰인다.
//
//  · §1.4 탭 바: 커스텀 DiveTabBar를 **시스템 탭 바**로 되돌린다. iOS 26에서는 시스템이 Liquid Glass로, iOS 18에서는
//    보통의 시스템 탭 바로 그린다 — 앱은 글래스를 흉내 내지 않는다(배경·머티리얼·선택 알약을 직접 그리지 않는다).
//    4탭 구성과 순서, 재탭 시 루트 복귀(플랜 제외, TabReselect), -promoDestination 훅은 그대로다.
//    키보드: 시스템 탭 바는 키보드 뒤에 가려진다 — DiveTabBar가 keyboardWillShow로 흉내 내던 동작이 원래 이것이다.
//    배지: 리뉴얼 4탭에는 배지가 없다(DiveTabBar에도 없었다).
//  · §1.5 투데이: 브랜드 헤더(로고 + 'DiveCore')를 빼고 시스템 라지 타이틀 '투데이'(tab.today, 14개 언어)를 쓴다.
//    스크롤하면 시스템이 인라인 제목으로 접는다. 브랜드는 틴트·앱 아이콘·온보딩이 맡는다(Datum 제안서 결정 10).
//    본문의 좌우 여백도 그 제목과 같은 시스템 레이아웃 여백을 읽어 맞춘다(TodayContentGutter — SystemLayoutMargins.swift,
//    2026-09-28). 이 파일에는 두지 않는다: 여기는 탭 바·제목 크롬만 두고, 그리는 것이 없어야 한다(DatumNavigationTests).
//
//  플래그를 끄면 이 파일의 어떤 것도 화면에 영향을 주지 않는다 — DiveTabBar와 브랜드 헤더가 지금 그대로 그려진다.
//  색(틴트)은 여기서 바꾸지 않는다: 액센트 #4BA3EC 통일(§1.1)은 Datum 토큰 층의 몫이고, 탭 바는 기존 `.tint`를 그대로 받는다.
//    2.2 최종 통합에서 datum/foundation이 병합돼 그 토큰(DiveColors.depthAdaptive)이 플래그 뒤에서 Datum.Color.accent가 됐다 —
//    Datum 탭 바의 선택 색은 이제 옛 Pressure Cyan이 아니라 #4BA3EC(다크) / #0B6BB8(라이트)다. 사슬 전체(탭 바의 `.tint` 토큰 =
//    재지정된 토큰)는 DatumIntegrationContractTests I3이 고정한다.
//

#if os(iOS)

import SwiftUI

/// 시스템 탭 바가 보낸 선택 요청을 '다른 탭 선택'과 '이미 선택된 탭을 다시 누름'으로 가른다.
///   SwiftUI TabView는 선택된 탭을 다시 눌러도 selection 바인딩의 setter를 같은 값으로 부른다 — 그 호출이 재탭 신호다
///   (iOS 26.5 시뮬레이터에서 계측 빌드로 확인: 로그 탭 선택 → requested=1 current=0, 다시 누름 → requested=1 current=1.
///   iOS 18 런타임은 이 기계에 없어 확인하지 못했다 — iOS 18 기기에서 재탭 루트 복귀를 따로 확인해야 한다).
///   재탭은 선택을 바꾸지 않고 탭 루트를 다시 세우는 쪽으로만 간다(어느 탭이 다시 서는지는 TabReselect가 정한다).
///   이 판정의 위험은 사용자 탭이 아닌 같은 값 setter 호출이다 — 있으면 들어가 있던 상세가 예고 없이 루트로 돌아간다.
///   datum-nav 리뷰 반영(2026-09-28, iOS 26.5, 로그 상세에 들어간 상태, 계측 빌드): 홈으로 나갔다 설정 앱을 거쳐 복귀,
///   공유 미리보기 시트 → 시스템 공유 시트 열고 닫기, 화면 잠금 → 잠금 해제, 다크↔라이트·글자 크기 변경,
///   위젯 URL(simctl openurl로 같은 onOpenURL → promoTab = 0 경로) 어느 것도 setter를 부르지 않았고 상세가 그대로 남았다.
///   위젯 URL 뒤 로그 탭은 select(1)로 돌아와 상세가 유지됐고, 그다음 재탭만 requested=1 current=1로 루트 복귀했다.
///   iOS 18은 여전히 미확인이다.
enum SystemTabSelection {
    enum Outcome: Equatable {
        case select(Int)
        case reselect(Int)
    }

    static func route(current: Int, requested: Int) -> Outcome {
        requested == current ? .reselect(requested) : .select(requested)
    }
}

/// Datum 탭 아이콘(제안서 '차트 공통 · 아이콘': water.waves · book.pages · chart.line.downtrend.xyaxis · person.crop.circle).
///   시스템 탭 바가 채움 변형이 있는 심볼은 알아서 채운다. 플래그 OFF면 기존 아이콘(DiveTabBar.Item.renewal과 같은 값) —
///   그 경로에서는 시스템 탭 바가 숨겨져 있어 이 값이 화면에 나오지 않는다.
enum RenewalTabSymbol {
    static let datum = ["water.waves", "book.pages", "chart.line.downtrend.xyaxis", "person.crop.circle"]

    static func name(_ tab: Int, datum usesDatum: Bool) -> String {
        usesDatum ? datum[tab] : DiveTabBar.Item.renewal[tab].icon
    }
}

/// 리뉴얼 4탭의 하단 크롬. 시스템 탭 바를 쓸 때는 아무것도 덧대지 않는다 — 탭 바·키보드·안전 영역은 시스템 몫.
///   쓰지 않을 때(플래그 OFF)는 v1.1.4부터의 구성 그대로: 시스템 탭 바를 숨기고 DiveTabBar를 하단 안전 영역에 붙인다.
struct RenewalTabBarChrome<CustomBar: View>: ViewModifier {
    let usesSystemTabBar: Bool
    @ViewBuilder let customBar: () -> CustomBar

    func body(content: Content) -> some View {
        if usesSystemTabBar {
            content
        } else {
            content
                .toolbar(.hidden, for: .tabBar)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    customBar()
                }
        }
    }
}

/// 투데이 내비게이션 제목. 라지 타이틀이면 시스템 제목 '투데이' — 스크롤하면 시스템이 인라인으로 접는다.
///   아니면(플래그 OFF) 지금처럼 제목 없는 인라인 바 + 본문 첫 줄의 브랜드 헤더.
struct TodayTitleChrome: ViewModifier {
    let usesLargeTitle: Bool

    func body(content: Content) -> some View {
        if usesLargeTitle {
            content
                .navigationTitle(Text(TodayTitleChrome.titleKey.localized))
                .navigationBarTitleDisplayMode(.large)
        } else {
            content
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// 탭 이름과 같은 키 — 탭 바의 '투데이'와 화면 제목이 한 문자열이다(14개 언어).
    static let titleKey = "tab.today"
}

#endif
