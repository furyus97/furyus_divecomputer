//
//  DiveTabBar.swift
//  DiveComputer
//
//  v1.1.4 (2026-07 프리미엄 리디자인): 커스텀 하단 탭 바.
//  iOS 26 시스템 탭 바의 '안드로이드식' 회색 선택 배경(리퀴드 글래스 pill)을 제거하고,
//  선택 표시를 tint(DiveCore Cyan) + 살짝 굵은 아이콘 + 미세 스프링 스케일(1.06)로만 표현.
//  그림자 없음 · 상단 헤어라인 구분선 + 화면 배경색으로 가볍게 분리(글래스모피즘 지양).
//
//  2.3 Datum(UIRenewal.datumNavigation, 오너 결정 2026-09-27 §1.4): 위 결정을 뒤집어 시스템 탭 바를 쓴다 — 플래그를 켜면
//  이 바는 그려지지 않는다(RenewalTabBarChrome, DatumNavigation.swift). 플래그 OFF 경로와 레거시 5탭은 계속 이 바를 쓴다.
//  Phase 9 정리(레거시 대 Datum parity 승인 후 Release ON) 때 삭제 후보.
//

import SwiftUI

struct DiveTabBar: View {
    @Binding var selection: Int
    // Phase 2 (Pressure Slate §C): 탭 구성을 주입식으로 — 기본값은 레거시 5탭(기존 호출부 불변),
    //   리뉴얼 4탭은 Item.renewal 전달. 선택 스타일·터치 타깃 로직은 공통.
    var items: [Item] = Item.legacy
    /// v2.1 (2026-09-22, 전체 점검): 이미 선택된 탭을 다시 눌렀을 때 — 시스템 탭 바의 '루트로 돌아가기'를 붙일 자리.
    ///   종전에는 `guard selection != i else { return }`로 재탭을 그냥 버렸다. 탭의 내비게이션 스택은 호출부(ContentView)가
    ///   소유하므로 여기서는 알리기만 한다. 기본값 nil — 기존 호출부 불변.
    var onReselect: ((Int) -> Void)? = nil
    // Dynamic Type: 아이콘 슬롯 높이도 사용자 글자 크기에 맞춰 스케일(고정 24pt → ScaledMetric).
    @ScaledMetric private var iconSlotHeight: CGFloat = 24
    /// v2.1 (2026-09-22, 전체 점검): 키보드가 떠 있는 동안 바를 접는다. 이 바는 TabView의 `safeAreaInset(edge: .bottom)`에
    ///   붙어 키보드 안전 영역을 따라가므로, 로그북 검색창에 포커스하면 키보드 바로 위에 ≈60pt로 올라타 목록을 가리고
    ///   입력 중에도 탭이 바뀌었다. 시스템 탭 바는 키보드 뒤에 가려진다 — 같은 결과가 되게 높이를 0으로 접는다.
    @State private var keyboardVisible = false

    struct Item {
        let icon: String
        let labelKey: String

        /// 레거시 5탭 (flag OFF 경로)
        static let legacy: [Item] = [
            .init(icon: "house.fill",              labelKey: "tab.home"),
            .init(icon: "book.fill",               labelKey: "tab.logbook"),
            .init(icon: "photo.stack.fill",        labelKey: "tab.studio"),
            .init(icon: "map.fill",                labelKey: "tab.planner"),
            .init(icon: "person.crop.circle.fill", labelKey: "tab.profile"),
        ]

        /// Phase 2 리뉴얼 4탭: Today/Logbook/Plan/Me
        static let renewal: [Item] = [
            .init(icon: "sun.max.fill",            labelKey: "tab.today"),
            .init(icon: "book.fill",               labelKey: "tab.logbook"),
            .init(icon: "map.fill",                labelKey: "tab.plan"),
            .init(icon: "person.crop.circle.fill", labelKey: "tab.me"),
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                tabButton(i)
            }
        }
        .padding(.top, DiveSpacing.sm)          // 8
        .padding(.bottom, DiveSpacing.xs)       // 4 (홈 인디케이터 위 여백은 safeAreaInset이 처리)
        .padding(.horizontal, DiveSpacing.xs)
        .background(barBackground)
        // 키보드가 떠 있으면 높이 0 · 투명 · 터치/VoiceOver 제외(keyboardVisible 주석). 뷰는 남겨 둬야 아래 알림을 계속 받는다.
        //   clipped()는 쓰지 않는다 — 평소에 홈 인디케이터 뒤까지 채우는 배경(ignoresSafeArea)을 잘라 버린다. 투명도로 충분하다.
        .frame(height: keyboardVisible ? 0 : nil, alignment: .top)
        .opacity(keyboardVisible ? 0 : 1)
        .allowsHitTesting(!keyboardVisible)
        .accessibilityHidden(keyboardVisible)
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        #endif
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // v2.0 (2026-09, 사용성 감사): 접근성 글자 크기에서는 탭 라벨을 감추고 대형 콘텐츠 뷰어에 맡긴다.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    @ViewBuilder
    private func tabButton(_ i: Int) -> some View {
        let selected = selection == i
        Button {
            // v2.1 (2026-09-22, 전체 점검): 재탭은 버리지 않고 호출부에 알린다(onReselect 주석).
            guard selection != i else {
                onReselect?(i)
                return
            }
            // Phase 6 (접근성): Reduce Motion 시 스프링 없이 즉시 전환.
            if reduceMotion {
                selection = i
            } else {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                    selection = i
                }
            }
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            #endif
        } label: {
            VStack(spacing: DiveSpacing.xs) {
                Image(systemName: items[i].icon)
                    // 선택 시 살짝 굵게 + 미세 스케일 — 회색 배경 pill 없음
                    // Dynamic Type 매핑(.title3): 사용자 글자 크기 설정을 따라 스케일.
                    .font(.system(.title3, weight: selected ? .semibold : .regular))
                    .symbolRenderingMode(.monochrome)
                    .scaleEffect(selected ? 1.06 : 1.0)
                    .frame(minHeight: iconSlotHeight)
                // v2.0 (2026-09, 사용성 감사): 접근성 글자 크기에서는 라벨을 **감춘다.**
                //   5개 탭이 화면 폭을 나눠 갖는데 접근성 크기의 라벨은 그 폭에 들어가지 않아,
                //   fr "Aujourd'hui" / nl "Logboeken" 같은 단어가 서너 글자로 잘렸다 —
                //   잘린 라벨은 읽히지도, 아이콘보다 낫지도 않다. 대신 길게 눌러 뜨는
                //   대형 콘텐츠 뷰어(시스템 HIG 표준)가 전체 라벨을 크게 보여준다.
                if !isAccessibilitySize {
                    Text(items[i].labelKey.localized)
                        // 고정 10pt → microLabel(Dynamic Type). 선택 시 굵기만 변화.
                        .font(DiveTypography.Phone.microLabel)
                        .fontWeight(selected ? .semibold : .medium)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            // v1.1.5 (2026-07): depth(#00E5FF)는 라이트 모드에서 대비 ~1.4:1로 선택 탭이 비선택보다 안 보였음.
            //   depthAdaptive(라이트 딥틸/다크 브라이트시안)로 교체 — 양쪽 모드에서 선택 탭 시인성 확보.
            .foregroundStyle(selected ? DiveColors.depthAdaptive : DiveColors.iphoneLabelSecondary)
            // 라벨을 감춘 상태에서도 길게 누르면 시스템이 전체 라벨을 크게 띄운다.
            .accessibilityShowsLargeContentViewer {
                Label(items[i].labelKey.localized, systemImage: items[i].icon)
            }
            // 네이티브 탭 아이템 최소 높이(49pt) 보장 — 44pt 터치 플로어 여유 확보.
            .frame(maxWidth: .infinity, minHeight: 49)
            .padding(.vertical, DiveSpacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(items[i].labelKey.localized))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// 화면 배경색 + 상단 헤어라인. 하단 안전영역까지 배경 확장(홈 인디케이터 뒤 채움).
    private var barBackground: some View {
        DiveColors.iphoneBg
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(DiveColors.iphoneCardBorder)
                    .frame(height: 0.5)
            }
            .ignoresSafeArea(edges: .bottom)
    }
}

/// 재탭이 탭 루트를 다시 세우는가 — 플랜(2)은 입력 중인 계획이 루트 뷰의 상태라 제외한다(TabReselectTests).
enum TabReselect {
    static func resetsRoot(tab: Int) -> Bool { tab != 2 }
}
