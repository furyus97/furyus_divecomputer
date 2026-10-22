//
//  WatchAppUpdateNoticeCard.swift
//  DiveComputer (iPhone)
//
//  2.2.2 (160): Today의 '워치에서 DiveCore를 열어 보세요' 안내 카드(2.2.2 리뷰 전에는 '업데이트하세요').
//
//  짝 워치 앱이 현재 버전을 보고하지 않았을 때(또는 이 아이폰 앱보다 낮은 빌드를 마지막으로 보고했을 때)만 TodayView가 그린다
//    (`PairedWatchAppVersion.showsUpdateNotice` — 워치가 페어링돼 있고 앱이 설치돼 있고 안내가 필요할 때). 아이폰이 가진 것은 워치 앱이 마지막으로 돌았을 때의
//    context뿐이라 '옛 버전이다'라고 단정하지 않는다: 문구는 '한 번 열어 보고, App Store가 업데이트를 권하면 설치하라'이다. 현재 버전이 보고되면 스스로 사라진다.
//    막는 화면이 아니다: 닫기·이동 버튼도 없다(워치를 쓰지 않는 사용자의 닫기는 오너 결정 — 빌드별로 한 번 닫는 방식이 후보).
//
//  Datum 규칙 — 중립 카드(premiumCard는 Datum에서 테두리 없는 톤 분리 카드), 글리프만 액센트(`DiveColors.depthAdaptive`는
//    Datum에서 액센트로 재지정된 토큰이라 플래그를 직접 읽지 않는다), 글자는 1·2차 레이블. 주의(amber)·위험(red)·채운 상태색을
//    쓰지 않는다 — 이것은 안전 판정이 아니라 설치 안내다(오너 결정 2026-09-27 §1.1·§1.3). 워치 준비 카드(watchHeroCard)는 amber를
//    쓰지만 그것은 연결이 끊긴 이슈이고, 이 카드는 이슈가 아니라 안내다.
//  다른 안전 콘텐츠(No-Fly 히어로·워치 준비·동기화 카드)의 위치와 순서를 바꾸지 않는다 — 보조 카드 스택 바로 뒤에 붙는다.
//

#if os(iOS)
import SwiftUI

struct WatchAppUpdateNoticeCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.sm) {
                Image(systemName: "applewatch")
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.depthAdaptive)
                    .accessibilityHidden(true)
                Text("today.watch_update.title".localized)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Text("today.watch_update.body".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .premiumCard(.compact)
        .accessibilityElement(children: .combine)
    }
}

#endif
