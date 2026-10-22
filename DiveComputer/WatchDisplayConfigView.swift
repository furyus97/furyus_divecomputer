//
//  WatchDisplayConfigView.swift
//  DiveComputer
//
//  iPhone에서 Watch 다이빙 화면 커스터마이징 설정 UI (v2)
//

#if os(iOS)
import SwiftUI
import UIKit

/// SwiftUI Color에서 P3/extended 색공간 안전하게 sRGB R/G/B 추출
private extension Color {
    func rgbComponents() -> (r: Double, g: Double, b: Double)? {
        // 1차: cgColor.components (sRGB 4-comp일 때만 신뢰)
        if let comps = self.cgColor?.components, comps.count >= 3 {
            return (Double(comps[0]), Double(comps[1]), Double(comps[2]))
        }
        // 2차: UIColor로 변환 후 getRed (P3 등도 sRGB로 자동 클램핑)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) {
            return (Double(r), Double(g), Double(b))
        }
        return nil
    }
}

struct WatchDisplayConfigView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize   // v2.1: 테마 카드 폭 측정용

    var body: some View {
        ScrollView {
            VStack(spacing: DiveSpacing.xl) {

                // v2.0.2 (오너 요청 2026-09-19): 선택 결과를 워치 모양 그대로 — 선택란만 있으면 무엇이 바뀌는지
                //   보이지 않았다. 레이아웃·테마·색·슬롯을 바꾸면 이 미리보기가 같이 바뀐다(WatchDisplayPreview).
                previewSection

                // v5 n (2026-05-28): 다이빙 화면 레이아웃 선택 (V5 새 디자인 / 기존 V4)
                layoutVariantSection

                // v5 o (2026-05-28): 색상/테마/슬롯/링 섹션은 CLASSIC 디자인 전용.
                // 2.2 (lane D, ★5 리뷰 요청): 테크니컬(V5)은 시안 팔레트·안전 격자가 고정이고 **하단 바 3칸만** 고른다.
                //   종전에는 테크니컬에서 고를 것이 없었다(이 자리가 비어 있었다).
                // 2.3 Datum (오너 결정 2026-09-27 §1.6): 클래식은 DiveCore 디자인 하나다 — 테마·액센트·개별 색 선택은
                //   은퇴했다(플래그 뒤). 워치 클래식도 그 색을 읽지 않는다. 고르는 것은 칸의 **값**(하단 3칸 · MAX 링 항목)과 MAX 링 색이다
                //   (2.2 추가 결정 5 — 링은 종전 그대로).
                //   저장된 테마·색 값은 지우지 않는다 — 플래그를 끄면(롤백) 사용자의 종전 선택이 그대로 돌아온다. 예외 하나: Datum에서 링 색을
                //   고르면 종전 섹션과 같은 쓰기 경로라(maxRingColorPickerRow → markCustomIfNeeded) 테마 라벨이 '사용자 지정'이 된다 — 워치는
                //   테마가 아니라 저장된 RGB를 읽으므로 색은 그대로이고, 링 색이 프리셋과 달라졌으니 롤백 뒤 그 라벨이 맞다(2.2 리뷰).
                //   플래그가 꺼져 있으면 아래 종전 분기 그대로다(TechnicalBarSlotConfigTests가 그 분기 문장을 고정한다).
                // 2.2 (오너 결정 2026-09-28 추가 결정 5): 판정은 DatumClassicGate 한 곳이다 — 꺼지면(롤백 경로) 테마 프리셋·액센트·
                //   개별 색 선택이 2.2(154)와 똑같이 돌아온다. 워치 클래식 화면·v1 테마 팔레트도 같은 스위치를 읽는다.
                if DatumClassicGate.isOn && vm.settings.watchDisplayConfig.useLegacyDiveLayout {
                    datumClassicFieldsSection
                } else if vm.settings.watchDisplayConfig.useLegacyDiveLayout {
                    themePresetSection
                    accentColorSection
                    individualColorsSection
                    scubaSettingsSection
                } else {
                    technicalBarSection
                }

                // MARK: - Alert Style (제거됨 — v1.1.5 2026-07)
                // 이 피커(진동만/색상/배너/전체)는 워치 알람 표출부에 소비처가 0건인 no-op이었다(감사 확인).
                //   설정이 거짓말을 하는 것을 막기 위해 제거 — v1.1.2에서 같은 이유로 압력단위(bar/psi) 피커를
                //   제거한 선례와 동일. 안전상으로도 '진동만' 등으로 시각 경보를 끌 수 없게 하는 fail-safe 방향.
                //   AlertDisplayStyle enum/필드는 하위호환 디코딩 위해 모델에 유지(항상 .all).

                // MARK: - Reset
                resetSection
            }
            .padding(.horizontal, DiveSpacing.xxl)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.dive_display".localized))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Preview (v2.0.2, 오너 요청)

    /// 현재 설정을 워치 히어로 페이지로 그린 미리보기 — 값은 예시, 단위·색·필드는 설정 그대로.
    private var previewModel: WatchDisplayPreviewModel {
        WatchDisplayPreviewModel(config: vm.settings.watchDisplayConfig,
                                 depthUnit: vm.settings.depthUnit,
                                 temperatureUnit: vm.settings.temperatureUnit)
    }

    private var previewSection: some View {
        let model = previewModel
        let layoutName = vm.settings.watchDisplayConfig.useLegacyDiveLayout
            ? "display.layout_classic".localized : "display.layout_v5".localized
        return VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.preview".localized)
            VStack(spacing: DiveSpacing.md) {
                WatchDisplayPreview(model: model)
                    .animation(.easeInOut(duration: 0.2), value: model)
                VStack(spacing: DiveSpacing.xxs) {
                    Text(layoutName)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text("display.preview_note".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DiveSpacing.sm)
            .premiumCard(.hero)
        }
    }

    // MARK: - Layout Variant Section (v5 n 2026-05-28)
    // 사용자 선택형 다이빙 화면 디자인 — V5 새 / 기존 V4

    private var layoutVariantSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.layout_variant".localized)

            Text("display.layout_variant_desc".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            HStack(spacing: DiveSpacing.md) {
                layoutVariantCard(legacy: false, icon: "square.grid.2x2.fill", title: "display.layout_v5".localized, subtitle: "display.layout_v5_desc".localized)
                // 2.3 Datum (§1.6): 클래식 설명에서 '색상 커스텀 가능'이 빠진다(색 선택 은퇴) — 플래그가 꺼지면 종전 문구.
                layoutVariantCard(legacy: true, icon: "rectangle.grid.1x2.fill", title: "display.layout_classic".localized,
                                  subtitle: (DatumClassicGate.isOn ? "display.layout_classic_desc_datum" : "display.layout_classic_desc").localized)
            }
        }
    }

    // v1.1.4 (2026-07 실기기 피드백): 프로토타입 느낌 완화 — 레이아웃 힌트 아이콘 + 설명 가독성(10pt→13pt·secondary),
    //   선택 제목 .white(라이트 모드 대비 문제) → labelPrimary(적응형). 선택은 아이콘/체크/테두리로 전달.
    private func layoutVariantCard(legacy: Bool, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = vm.settings.watchDisplayConfig.useLegacyDiveLayout == legacy
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                vm.settings.watchDisplayConfig.useLegacyDiveLayout = legacy
            }
            vm.settings.watchDisplayConfig.modifiedDate = Date()
            vm.saveSettings()
            vm.syncSettingsToWatch()
        } label: {
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundColor(isSelected ? DiveColors.depthProminent : DiveColors.iphoneLabelSecondary)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(DiveColors.depthProminent)
                    }
                }
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(subtitle)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DiveSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .fill(isSelected ? DiveColors.depthProminent.opacity(0.15) : DiveColors.iphoneCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        // v2.1 (2026-09-22, 전체 점검): 체크 아이콘은 VoiceOver가 읽는다는 보장이 없다 — 선택 특성을 명시한다.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Technical Bottom Bar (2.2 lane D)

    /// 칸 순서대로의 제목 키 — 워치 바의 왼쪽·가운데·오른쪽.
    static let technicalBarSlotTitleKeys = ["display.bar.slot_left", "display.bar.slot_center", "display.bar.slot_right"]

    /// 테크니컬 히어로 하단 바 3칸. 안전 격자는 고정이라 여기서 고를 수 없다는 것을 잠금 줄로 먼저 말한다.
    ///
    /// **경과시간은 뺄 수 없다 — 자리만 고른다** (레인 D 리뷰 차단 사유, 2026-09-26). 테크니컬 다이브 페이지에서
    ///   바텀타임을 그리는 곳은 이 바뿐이다(워치 페이지 3 정보 목록에 TIME 행이 없다). 그래서 경과시간이 있는 칸은
    ///   피커가 아니라 잠긴 줄로 그리고, 다른 칸의 피커에서 '다이빙 시간'을 고르면 두 칸이 자리를 맞바꾼다
    ///   (`TechnicalBarSlot.assigning`). 모델(`normalized`)도 정확히 한 번을 보장하므로 이 화면을 우회한 값도 워치에서 같다.
    private var technicalBarSection: some View {
        let slots = TechnicalBarSlot.normalized(vm.settings.watchDisplayConfig.technicalBarSlots)
        return VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.bar.section".localized)

            Text("display.bar.desc".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.sm) {
                Image(systemName: "lock.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                Text("display.bar.fixed_note".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(0..<TechnicalBarSlot.slotCount, id: \.self) { index in
                technicalBarPicker(index: index, current: slots[index])
            }

            // 경과시간은 항상 바에 남는다 — 왜 그 칸만 잠겨 있는지, 어떻게 옮기는지를 같은 화면에서 말한다.
            technicalBarNote(icon: "stopwatch", text: "display.bar.time_note".localized)
            // 2.2 (오너 결정 §2): GTR은 이 바에서 빠졌다(가스 페이지에서 EST와 함께) — 그 추정 고지도 여기서 빠졌다.
            //   HDG를 고르면 무엇을 보여 주고 언제 '--'가 되는지(방위를 믿을 수 없을 때) 같은 화면에서 말한다.
            if slots.contains(.heading) {
                technicalBarNote(icon: "location.north.line", text: "display.bar.heading_note".localized)
            }
            Text("display.bar.applies_after_dive".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 한 칸의 줄. 큰 글자 크기(접근성 크기)에서는 제목과 값을 두 줄로 쌓는다 — 한 줄에 두면 긴 선택지 이름
    ///   (de·ru의 GTR 등)이 메뉴 라벨에서 잘린다(v2.1 점검: 큰 글자는 작은 글꼴이 아니라 다른 배치).
    @ViewBuilder
    private func technicalBarPicker(index: Int, current: TechnicalBarSlot) -> some View {
        let title = Self.technicalBarSlotTitleKeys[index].localized
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    technicalBarRowTitle(title)
                    technicalBarRowValue(index: index, current: current, title: title)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: DiveSpacing.md) {
                    technicalBarRowTitle(title)
                    Spacer()
                    technicalBarRowValue(index: index, current: current, title: title)
                }
            }
        }
        .premiumCard(.compact)
    }

    private func technicalBarRowTitle(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.body)
            .foregroundColor(DiveColors.iphoneLabelPrimary)
    }

    /// 칸의 값. 경과시간 칸은 잠긴 줄(고를 수 없다), 나머지는 메뉴 피커.
    @ViewBuilder
    private func technicalBarRowValue(index: Int, current: TechnicalBarSlot, title: String) -> some View {
        if current == TechnicalBarSlot.requiredSlot {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "lock.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                Text(current.localizedName)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("\(title), \(current.localizedName)"))
            .accessibilityHint(Text("display.bar.time_note".localized))
        } else {
            // 메뉴 피커의 기본 라벨은 폭이 모자라면 선택지 이름을 잘랐다 — 캡처에서 "Gas Time Remaining (est.)"가
            //   "(est.)"(추정 고지)를 잃고 두 줄로 카드 밖까지 밀렸다. 라벨을 직접 그려 이름 전체를 줄바꿈으로 보인다.
            Menu {
                Picker(title, selection: technicalBarBinding(index: index, current: current)) {
                    ForEach(TechnicalBarSlot.allCases) { slot in
                        Text(slot.localizedName).tag(slot)
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.xs) {
                    Text(current.localizedName)
                        .font(DiveTypography.Phone.body)
                        .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DiveTypography.Phone.caption)
                }
                .foregroundColor(DiveColors.depthProminent)
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(current.localizedName))
        }
    }

    /// 칸 `index`의 선택 바인딩. 같은 값이 다른 칸에 있으면 자리를 맞바꾼다(TechnicalBarSlot.assigning) — 한 칸이
    ///   조용히 비지 않게. '다이빙 시간'을 고르면 경과시간이 이 칸으로 오고, 경과시간이 있던 칸은 이 칸의 값을 받는다.
    private func technicalBarBinding(index: Int, current: TechnicalBarSlot) -> Binding<TechnicalBarSlot> {
        Binding(
            get: { current },
            set: { newSlot in
                vm.settings.watchDisplayConfig.technicalBarSlots = TechnicalBarSlot.assigning(
                    newSlot, at: index, in: vm.settings.watchDisplayConfig.technicalBarSlots)
                persistDisplayConfig()  // 저장 + 워치 동기화(다이빙 중이면 워치가 세션 종료 후 적용)
            }
        )
    }

    private func technicalBarNote(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.sm) {
            Image(systemName: icon)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text(text)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Theme Preset Section

    private var themePresetSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.section.theme".localized)

            Text("display.theme_desc".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            // v2.1 (2026-09-22, 전체 점검): 카드 폭은 이 언어의 테마 이름 중 **가장 긴 단어**가 한 줄에 들어가는
            //   폭(최소 84pt)으로 모든 카드에 같게 주고, 이름은 줄 수 제한 없이 줄바꿈한다. 종전 84pt 고정 +
            //   lineLimit(1)에서는 9개 로케일에서 이름이 잘렸다('Классический тё…', 'Benutzerdefini…').
            let cardWidth = Self.themeCardWidth(names: WatchDisplayTheme.allCases.map(\.localizedName),
                                                font: themeNameFont)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: DiveSpacing.md) {
                    ForEach(WatchDisplayTheme.allCases) { theme in
                        themeCard(theme, width: cardWidth)
                    }
                }
                .padding(.horizontal, DiveSpacing.xs)
                .padding(.vertical, DiveSpacing.xxs)
            }
        }
    }

    /// 테마 이름 글꼴(DiveTypography.Phone.microLabel = caption·medium)을 현재 Dynamic Type 크기로 잰 UIFont.
    private var themeNameFont: UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let size = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).pointSize
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }

    /// v2.1 (전체 점검): 모든 이름의 가장 긴 단어가 한 줄에 들어가는 카드 폭. 단어 중간에서 끊기거나
    ///   말줄임되는 일이 없게 하는 하한이다(두 단어 이상의 이름은 단어 경계에서 줄바꿈한다).
    static func themeCardWidth(names: [String], font: UIFont, minimum: CGFloat = 84) -> CGFloat {
        let longestWord = names
            .flatMap { $0.split(separator: " ") }
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        return max(minimum, ceil(longestWord) + 2)
    }

    @ViewBuilder
    private func themeCard(_ theme: WatchDisplayTheme, width: CGFloat) -> some View {
        let isSelected = vm.settings.watchDisplayConfig.theme == theme
        let preset = theme.preset
        let accent = preset.map { Color(red: $0.accent.0, green: $0.accent.1, blue: $0.accent.2) }
            ?? vm.settings.watchDisplayConfig.accentColor
        let depth = preset.map { Color(red: $0.depth.0, green: $0.depth.1, blue: $0.depth.2) }
            ?? vm.settings.watchDisplayConfig.depthColor
        let ring = preset.map { Color(red: $0.maxRing.0, green: $0.maxRing.1, blue: $0.maxRing.2) }
            ?? vm.settings.watchDisplayConfig.maxRingColor

        Button {
            if theme != .custom {
                vm.settings.watchDisplayConfig.applyTheme(theme)
            } else {
                // custom 카드는 단순히 마커 — 색을 직접 만지면 자동 전환됨
                vm.settings.watchDisplayConfig.theme = .custom
            }
            persistDisplayConfig()  // v1.2 (2026-06 정밀): 테마 선택 저장+워치 동기화
        } label: {
            VStack(spacing: DiveSpacing.sm) {
                // 3색 미니어처 미리보기 (depth, ring, accent 순)
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(Color.black)
                        .frame(width: 76, height: 56)
                    HStack(spacing: 5) {
                        Circle().fill(depth).frame(width: 14, height: 14)
                        Circle().fill(ring).frame(width: 14, height: 14)
                        Circle().fill(accent).frame(width: 14, height: 14)
                    }
                    if theme == .custom {
                        Image(systemName: "slider.horizontal.3")
                            .font(.callout.weight(.semibold))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .stroke(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCardBorder,
                                lineWidth: isSelected ? 2 : 1)
                )

                Text(theme.localizedName)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(isSelected ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: width)
        }
        .pressAnimation()
        // v2.1 (전체 점검): 선택은 테두리 두께로만 보였다 — VoiceOver에 선택 특성을 전달한다.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Scuba Settings

    private var scubaSettingsSection: some View {
        VStack(spacing: DiveSpacing.xl) {
            // Bottom Card Fields
            bottomCardsSection(
                title: "display.section.scuba_cards".localized,
                desc: "display.scuba_cards_desc".localized,
                fields: Binding(
                    get: { vm.settings.watchDisplayConfig.bottomCardFields },
                    set: { newFields in
                        vm.settings.watchDisplayConfig.bottomCardFields = newFields
                        vm.settings.watchDisplayConfig = vm.settings.watchDisplayConfig.validated()
                        persistDisplayConfig()  // v1.2 (2026-06 정밀): 하단 카드 슬롯 저장+워치 동기화
                    }
                )
            )

            // MAX Ring Field
            maxRingSection
        }
    }

    // MARK: - 2.3 Datum 클래식 칸 선택 (DatumClassicGate → UIRenewal.datumClassic)

    /// 테마·액센트·수심 색 선택 대신 **값**을 고른다 — 하단 3칸과 수심 옆 MAX 링. 쓰기 경로는 종전 섹션과 같은 바인딩·validated()·
    ///   persistDisplayConfig()다(저장 + 워치 동기화, 다이빙 중이면 워치가 세션 종료 후 적용). 모델 필드도 같다
    ///   (bottomCardFields · maxRingField · maxRingColorR/G/B) — 새 영속 키 없음.
    /// 2.2 (오너 추가 결정 5, 2026-09-28): 워치 Datum 클래식이 MAX 링을 종전 그대로 되살렸으므로 링 섹션도 종전 것(maxRingSection —
    ///   링 표시 항목)을 그대로 쓰고, 링 색 선택(종전 '개별 색상'의 MAX 링 줄과 같은 행)을 그 아래에 둔다. 첫 Datum 재도안의 '보조 칸'
    ///   섹션(링이 없던 시절의 이름)은 지웠다. 테마·액센트·수심 색은 여전히 은퇴 상태다.
    private var datumClassicFieldsSection: some View {
        VStack(spacing: DiveSpacing.xl) {
            bottomCardsSection(
                title: "display.section.classic_fields".localized,
                desc: "display.classic_fields_desc".localized,
                fields: Binding(
                    get: { vm.settings.watchDisplayConfig.bottomCardFields },
                    set: { newFields in
                        vm.settings.watchDisplayConfig.bottomCardFields = newFields
                        vm.settings.watchDisplayConfig = vm.settings.watchDisplayConfig.validated()
                        persistDisplayConfig()
                    }
                )
            )
            VStack(alignment: .leading, spacing: DiveSpacing.md) {
                maxRingSection
                maxRingColorPickerRow(label: "display.pick_color".localized)
            }
        }
    }

    // MARK: - Accent Color Section

    // v2.1 (2026-09-22, 전체 점검): 첫 요소는 이름이 아니라 **로컬라이즈 키**다. 종전에는 영어 리터럴
    //   ("Cyan"…)을 `Text(String)`으로 그려 13개 로케일에서 영어로 보였고 VoiceOver도 영어로 읽었다.
    static let presetColorNameKeys = ["display.color.cyan", "display.color.blue", "display.color.green",
                                      "display.color.orange", "display.color.white"]
    private let presetColors: [(String, Color, Double, Double, Double)] = [
        ("display.color.cyan", Color(red: 0.20, green: 0.77, blue: 0.82), 0.20, 0.77, 0.82),
        ("display.color.blue", Color(red: 0.30, green: 0.50, blue: 1.0), 0.30, 0.50, 1.0),
        ("display.color.green", Color(red: 0.13, green: 0.85, blue: 0.32), 0.13, 0.85, 0.32),
        ("display.color.orange", Color(red: 1.0, green: 0.65, blue: 0.0), 1.0, 0.65, 0.0),
        ("display.color.white", Color(white: 0.95), 0.95, 0.95, 0.95),
    ]

    private var accentColorSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.section.accent_color".localized)

            // Color preview + picker
            HStack(spacing: DiveSpacing.lg) {
                // Preview swatch
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(vm.settings.watchDisplayConfig.accentColor)
                    .frame(width: 50, height: 50)
                    .overlay(
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                    )

                ColorPicker(
                    "display.pick_color".localized,
                    selection: Binding(
                        get: {
                            let c = vm.settings.watchDisplayConfig
                            return Color(red: c.accentRed, green: c.accentGreen, blue: c.accentBlue)
                        },
                        set: { newColor in
                            if let rgb = newColor.rgbComponents() {
                                vm.settings.watchDisplayConfig.accentRed = rgb.r
                                vm.settings.watchDisplayConfig.accentGreen = rgb.g
                                vm.settings.watchDisplayConfig.accentBlue = rgb.b
                                vm.settings.watchDisplayConfig.markCustomIfNeeded()
                                persistDisplayConfig()  // v1.2 (2026-06 정밀): 액센트 색상 저장+워치 동기화
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .premiumCard(.compact)

            // Preset color buttons
            // v2.1 (2026-09-22, 전체 점검): 이름이 번역되면서 길이가 언어마다 달라졌다(pl 'Pomarańczowy',
            //   ru 'Оранжевый'). 종전처럼 다섯 칸을 똑같이 나누면(375pt에서 칸당 약 54pt) 긴 이름이 잘리거나
            //   단어 중간에서 끊긴다. 이름은 자기 폭 그대로 두고 남는 폭을 칸 사이에 고르게 나눈다 — 한 줄에
            //   다 들어가지 않으면(큰 글자 크기) 잘라내지 않고 가로 스크롤로 넘긴다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(presetColors.indices, id: \.self) { index in
                        if index > 0 { Spacer(minLength: DiveSpacing.xs) }
                        presetColorButton(presetColors[index])
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DiveSpacing.md) {
                        ForEach(presetColors.indices, id: \.self) { index in
                            presetColorButton(presetColors[index])
                        }
                    }
                }
            }
            .padding(.horizontal, DiveSpacing.xs)
        }
    }

    private func presetColorButton(_ preset: (String, Color, Double, Double, Double)) -> some View {
        let isSelected = abs(vm.settings.watchDisplayConfig.accentRed - preset.2) < 0.05 &&
                         abs(vm.settings.watchDisplayConfig.accentGreen - preset.3) < 0.05 &&
                         abs(vm.settings.watchDisplayConfig.accentBlue - preset.4) < 0.05
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                vm.settings.watchDisplayConfig.accentRed = preset.2
                vm.settings.watchDisplayConfig.accentGreen = preset.3
                vm.settings.watchDisplayConfig.accentBlue = preset.4
            }
            vm.settings.watchDisplayConfig.markCustomIfNeeded()
            persistDisplayConfig()  // v1.2 (2026-06 정밀): 액센트 프리셋 저장+워치 동기화
        } label: {
            VStack(spacing: DiveSpacing.xs) {
                Circle()
                    .fill(preset.1)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle().stroke(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCardBorder,
                                        lineWidth: isSelected ? 2.5 : 1)
                    )
                Text(preset.0.localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(isSelected ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelTertiary)
                    .fixedSize()
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .pressAnimation()
        .accessibilityAddTraits(isSelected ? .isSelected : [])   // v2.1: 선택은 링 두께로만 보였다
    }

    // MARK: - Individual Colors Section

    private var individualColorsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.section.individual_colors".localized)

            // Depth color picker
            HStack(spacing: DiveSpacing.lg) {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(vm.settings.watchDisplayConfig.depthColor)
                    .frame(width: 36, height: 36)
                    .overlay(
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                    )

                ColorPicker(
                    "display.depth_color".localized,
                    selection: Binding(
                        get: {
                            let c = vm.settings.watchDisplayConfig
                            return Color(red: c.depthColorR, green: c.depthColorG, blue: c.depthColorB)
                        },
                        set: { newColor in
                            if let rgb = newColor.rgbComponents() {
                                vm.settings.watchDisplayConfig.depthColorR = rgb.r
                                vm.settings.watchDisplayConfig.depthColorG = rgb.g
                                vm.settings.watchDisplayConfig.depthColorB = rgb.b
                                vm.settings.watchDisplayConfig.markCustomIfNeeded()
                                persistDisplayConfig()  // v1.2 (2026-06 정밀): 수심 색상 저장+워치 동기화
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .premiumCard(.compact)

            // MAX Ring color picker
            maxRingColorPickerRow(label: "display.max_ring_color".localized)
        }
    }

    /// MAX 링 색 선택 한 줄 — 종전 '개별 색상' 섹션과 Datum 클래식의 링 섹션(2.2 추가 결정 5)이 같은 행을 쓴다(쓰기 경로 하나:
    ///   maxRingColorR/G/B + markCustomIfNeeded + 저장·워치 동기화). 라벨만 다르다 — 종전 섹션은 'MAX 링', 링 섹션 안에서는 '색상 선택'.
    ///   markCustomIfNeeded는 Datum 경로에서도 부른다(2.2 리뷰에서 검토): 테마는 프리셋 이름표일 뿐이고(applyTheme가 RGB를 한 번 채운다)
    ///   워치의 링 색은 저장된 RGB(maxRingColor)라, 부르지 않으면 롤백 뒤 설정이 프리셋 이름을 달고 프리셋과 다른 링 색을 보여 준다.
    private func maxRingColorPickerRow(label: String) -> some View {
        HStack(spacing: DiveSpacing.lg) {
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .fill(vm.settings.watchDisplayConfig.maxRingColor)
                .frame(width: 36, height: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )

            ColorPicker(
                label,
                selection: Binding(
                    get: {
                        let c = vm.settings.watchDisplayConfig
                        return Color(red: c.maxRingColorR, green: c.maxRingColorG, blue: c.maxRingColorB)
                    },
                    set: { newColor in
                        if let rgb = newColor.rgbComponents() {
                            vm.settings.watchDisplayConfig.maxRingColorR = rgb.r
                            vm.settings.watchDisplayConfig.maxRingColorG = rgb.g
                            vm.settings.watchDisplayConfig.maxRingColorB = rgb.b
                            vm.settings.watchDisplayConfig.markCustomIfNeeded()
                            persistDisplayConfig()  // v1.2 (2026-06 정밀): MAX 링 색상 저장+워치 동기화
                        }
                    }
                ),
                supportsOpacity: false
            )
            .font(DiveTypography.Phone.body)
            .foregroundColor(DiveColors.iphoneLabelPrimary)
        }
        .premiumCard(.compact)
    }

    // MARK: - Bottom Cards Section (Reusable)

    private func bottomCardsSection(
        title: String,
        desc: String,
        fields: Binding<[DiveDataField]>,
        availableFields: [DiveDataField] = DiveDataField.bottomCardAvailable,
        fixedNote: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader(title)

            Text(desc)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            // Fixed info
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "lock.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                Text(fixedNote ?? "display.fixed_fields_note".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }

            ForEach(0..<3, id: \.self) { index in
                cardFieldPicker(index: index, fields: fields, availableFields: availableFields)
            }
        }
    }

    private func cardFieldPicker(
        index: Int,
        fields: Binding<[DiveDataField]>,
        availableFields: [DiveDataField] = DiveDataField.bottomCardAvailable
    ) -> some View {
        let currentFields = fields.wrappedValue
        let currentField = index < currentFields.count ? currentFields[index] : DiveDataField.diveTime

        return HStack(spacing: DiveSpacing.md) {
            Text("display.slot".localized + " \(index + 1)")
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Spacer()

            Picker("", selection: Binding(
                get: { currentField },
                set: { newField in
                    var updated = fields.wrappedValue
                    while updated.count <= index { updated.append(.diveTime) }
                    updated[index] = newField
                    fields.wrappedValue = updated
                }
            )) {
                ForEach(availableFields) { field in
                    Text(field.localizedName).tag(field)
                }
            }
            .pickerStyle(.menu)
            .tint(DiveColors.depthProminent)
        }
        .premiumCard(.compact)
    }

    // MARK: - MAX Ring Section

    private var maxRingSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            sectionHeader("display.section.max_ring".localized)

            Text("display.max_ring_desc".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            HStack(spacing: DiveSpacing.md) {
                HStack(spacing: DiveSpacing.sm) {
                    ZStack {
                        Circle()
                            .stroke(vm.settings.watchDisplayConfig.maxRingColor, lineWidth: 2.5)
                            .frame(width: 34, height: 34)
                        Text("MAX")
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(vm.settings.watchDisplayConfig.maxRingColor)
                            .minimumScaleFactor(0.7)
                    }
                    Text("display.ring_field".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }

                Spacer()

                Picker("", selection: Binding(
                    get: { vm.settings.watchDisplayConfig.maxRingField },
                    set: { newField in
                        vm.settings.watchDisplayConfig.maxRingField = newField
                        persistDisplayConfig()  // v1.2 (2026-06 정밀): MAX 링 필드 저장+워치 동기화
                    }
                )) {
                    ForEach(DiveDataField.bottomCardAvailable) { field in
                        Text(field.localizedName).tag(field)
                    }
                }
                .pickerStyle(.menu)
                .tint(DiveColors.depthProminent)
            }
            .premiumCard(.compact)
        }
    }

    // MARK: - Alert Style Section — 제거됨 (v1.1.5 2026-07): 워치 소비처 0건 no-op 피커.
    //   호출부 주석 참조. AlertDisplayStyle enum/필드는 모델에 하위호환용으로 유지.

    // MARK: - Reset Section

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Button {
                vm.settings.watchDisplayConfig = WatchDisplayConfig.default
                persistDisplayConfig()  // v1.2 (2026-06 정밀): 기본값 리셋 저장+워치 동기화
            } label: {
                HStack {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.callout.weight(.semibold))
                    Text("display.reset_defaults".localized)
                        .font(DiveTypography.Phone.body)
                        .fontWeight(.semibold)
                }
                // v2.0.2 (디자인 검토): 앰버 채움은 이 화면에만 있던 1회성 스타일이었고, 앰버는 이 앱에서
                //   경고(안전정지·NDL 주의)에 쓰는 의미색이다. 설정 화면의 나머지 보조 컨트롤과 같은
                //   문법(카드 면 + 헤어라인 + 강조색 글자)으로 맞춘다. 되돌리기 동작은 그대로다.
                .foregroundColor(DiveColors.depthAdaptive)
                .frame(maxWidth: .infinity)
                .padding(DiveSpacing.lg)
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )
            }
            .pressAnimation()
        }
    }

    // MARK: - Helpers

    // v1.2 (2026-06 정밀): watchDisplayConfig 변경을 영구 저장 + 워치 동기화하는 단일 헬퍼.
    // 기존엔 layoutVariantCard에서만 modifiedDate/saveSettings/syncSettingsToWatch를 호출하고
    // 나머지 변경(테마/색상/슬롯/링/알림/리셋)은 @State만 갱신해 저장·동기화가 누락됐다.
    // 모든 쓰기 경로를 이 헬퍼로 일원화해 누락을 제거한다(동작은 reference와 동일).
    private func persistDisplayConfig() {
        vm.settings.watchDisplayConfig.modifiedDate = Date()
        vm.saveSettings()
        vm.syncSettingsToWatch()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
    }
}
#endif
