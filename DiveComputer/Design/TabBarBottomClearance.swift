//
//  TabBarBottomClearance.swift
//  DiveComputer (iPhone)
//
//  Datum 하단 여백(오너 결정 2026-09-28 '추가 결정 5' — "Datum에서 기존보다 하단에 여백이 생기는 문제를 고친다. 다른 Datum
//  화면도 같은 빈 여백이 있으면 함께 고친다"). 시스템 탭 바가 실제로 보일 때(UIRenewal.usesSystemTabBar = phase2TodayIA && datumNavigation —
//  탭 바 크롬 RenewalTabBarChrome이 읽는 것과 같은 술어)만 바뀐다.
//
//  무엇이 달라졌나(계측, iOS 26.5 · iPhone 17 Pro 402×874, 스크롤 끝 캡처의 픽셀 열):
//   · 두 경로에서 스크롤 끝 내용의 위치가 픽셀 단위로 같다 — 탭 안 스크롤 영역의 아래 경계는 둘 다 화면 아래에서 83pt다.
//   · 커스텀 DiveTabBar는 불투명하고 98.3pt 높이라 그 경계 위 15.3pt를 덮었다. 화면마다 둔 아래 여백 중 15pt가 바 뒤에
//     숨어 보이지 않았다(투데이의 16pt 여백은 통째로 숨어 지도 카드가 바에 붙어 보였다).
//   · 시스템 탭 바(리퀴드 글래스 캡슐)는 경계 5pt 아래에서 시작한다. 숨어 있던 15pt와 이 5pt가 함께 드러나, 같은 화면이
//     기존보다 약 20pt 일찍 끝나 보였다 — 내용 끝 → 바 위쪽 간격: 투데이 21 / 플랜 45 / 마이 26 / 로그 상세 21pt
//     (기존 0 / 25 / 6 / 0pt).
//
//  고치는 방법: 경계 아래(시스템 몫 5pt와 캡슐)는 건드리지 않는다 — 음수 여백이나 안전 영역 줄이기로 캡슐 밑까지 내리지
//  않는다. 기존 바가 덮던 몫(한 간격 단계, 16pt)만 각 화면이 둔 아래 여백에서 뺀다. 결과(같은 계측): 5 / 29 / 10 / 5pt —
//  기존과 남는 차이는 시스템의 5pt뿐이고, 내용은 늘 안전 영역 안에서 끝난다. 불투명 시스템 탭 바가 경계에 붙는 iOS 18에서는
//  기존과 거의 같은 값(0 / 24 / 5 / 0pt)이 될 것으로 본다 — 이 기계에 iOS 18 런타임이 없어 확인하지 못했다.
//
//  적용한 곳: 네 탭 루트 중 여백이 드러난 셋(투데이 · 플랜 · 마이)과, 탭 바가 보이는 채로 푸시되고 스크롤 루트가 ScrollView인
//  화면 전부(리뷰 2026-09-28 — 기존 바는 탭 안의 모든 화면 위에 있었으므로 모든 푸시 화면이 같은 몫을 가리고 있었다): 로그 상세 ·
//  AI 리포트 목록 · 리포트 상세 · 가져온 다이브 상세 · 구독 · 다이브 화면 설정 · 피드백 · 개인정보 처리방침 · 안전 고지 · 스튜디오(마이
//  안)과 그 안의 영상 편집기 · 일괄 처리 · 계정 삭제 · 워치 설정 안내. 워치 설정 안내는 투데이·첫 실행에서 시트로도 뜨므로 푸시될 때만(`pushedUnderTabBar`) 뺀다 —
//  시트에는 탭 바가 없다. 계정 삭제의 출시 경로는 프로필 설정 안의 푸시뿐이다(페이월 전면 모드의 시트는 DEBUG 캡처 훅만 그린다).
//  (리뷰 2026-09-28로 바로잡음: 종전 주석은 'datumNavigation이 켜져 있으면 늘 리뉴얼 4탭'이라 했지만, 그것은 두 플래그를 함께 끄는
//  DEBUG `-uirLegacy`에서만 맞다. Release에서 phase2TodayIA 한 줄만 되돌리면 datumNavigation은 켜진 채 레거시 5탭의 불투명
//  커스텀 바가 돌아온다 — 그래서 호출부는 datumNavigation이 아니라 두 플래그의 곱 UIRenewal.usesSystemTabBar를 읽는다. 스튜디오가
//  레거시 탭 루트로 그려질 때 이 값은 끈 쪽이다. DatumBottomClearanceTests B2가 이 배선을 고정한다.)
//  두지 않은 곳: 로그북 목록은 행이 경계에서 바로 끝나(간격 5pt = 시스템 몫) 뺄 여백이 없다. 마이 아래의 설정 폼들(Form/List —
//  다이브·워치·일반·프로필·안전 설정, 앱 정보, 내보내기, 다이버 카드, 여행)은 시스템 기본 목록 여백을 그대로 둔다 — 탭 바가 있는
//  iOS 설정형 화면의 기본 모양이고, 기존에는 바에 가려졌을 뿐이다. 사진 편집기는 스크롤 끝이 아니라 화면 아래에 고정된 편집 도구
//  막대로 끝나는 배치라(스크롤 여백이 없다), 개발자 화면은 출시 사용자가 보지 않아 그대로 둔다.
//  플래그를 끄면 모든 값이 이 변경 전과 같다(DatumBottomClearanceTests, 플래그 OFF 캡처 0 px 차이).
//

#if os(iOS)
import SwiftUI

enum TabBarBottomClearance {
    /// 커스텀 DiveTabBar가 탭 스크롤 영역의 아래 끝을 덮던 높이 — 계측 15.3pt(98.3 − 83)를 한 간격 단계로 둔다.
    static let legacyBarOverlap: CGFloat = DiveSpacing.lg

    /// 탭 안 화면의 아래 여백. 시스템 탭 바를 쓰면 기존 바가 덮던 몫만큼 줄인다(0 아래로는 내려가지 않는다).
    static func bottomPadding(legacy: CGFloat, systemTabBar: Bool) -> CGFloat {
        systemTabBar ? max(0, legacy - legacyBarOverlap) : legacy
    }

    /// insetGrouped 목록(마이)의 아래 내용 여백. 목록의 기본값은 계측 21.3pt라, 기존 바가 덮던 16pt를 뺀 값을 한 간격 단계로 둔다.
    static let systemTabBarListBottomMargin: CGFloat = DiveSpacing.xs
}

/// 목록의 아래 내용 여백 — 시스템 탭 바를 쓸 때만 바꾼다. 끄면 아무것도 덧대지 않는다(목록 기본값 그대로).
struct TabBarListBottomMargin: ViewModifier {
    let systemTabBar: Bool

    func body(content: Content) -> some View {
        if systemTabBar {
            content.contentMargins(.bottom, TabBarBottomClearance.systemTabBarListBottomMargin, for: .scrollContent)
        } else {
            content
        }
    }
}
#endif
