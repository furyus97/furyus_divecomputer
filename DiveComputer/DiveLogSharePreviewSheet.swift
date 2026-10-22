//
//  DiveLogSharePreviewSheet.swift
//  DiveComputer
//
//  공유 전 미리보기 + 토글 — 사용자가 어떤 정보 넣을지 선택 후 공유/저장
//

#if os(iOS)
import SwiftUI
import Combine

struct DiveLogSharePreviewSheet: View {
    let log: DiveLog
    // v5 r (2026-05-29): 사용자 단위 주입 (공유 카드가 피트/화씨 반영)
    var depthUnit: DepthUnit = .meters
    var temperatureUnit: TemperatureUnit = .celsius
    @Environment(\.dismiss) private var dismiss

    /// 아이콘 컬럼 폭 — 인셋 디바이더와 두 아이콘 프레임을 한 상수로 잠금
    private static let iconColumnWidth: CGFloat = 24
    /// 인셋 디바이더 시작선 — 로우 콘텐츠 스파인(패딩 + 아이콘폭 + 간격)과 정확히 일치
    private let dividerInset: CGFloat = DiveSpacing.lg + Self.iconColumnWidth + DiveSpacing.md

    @State private var options = ShareCardOptions()
    @State private var previewImage: UIImage?
    @State private var isRendering = false

    // 옵션 변경 디바운스
    @State private var renderTrigger = PassthroughSubject<Void, Never>()
    @State private var debounceCancel: AnyCancellable?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DiveSpacing.xl) {
                    previewSection
                    optionsSection
                }
                .padding(DiveSpacing.lg)
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle("share.preview.title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("common.cancel".localized) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        share()
                    } label: {
                        Label("share.share".localized, systemImage: "square.and.arrow.up")
                            .labelStyle(.titleAndIcon)
                            .font(DiveTypography.Phone.label)
                    }
                    .disabled(previewImage == nil)
                }
            }
        }
        .onAppear {
            options.depthUnit = depthUnit
            options.temperatureUnit = temperatureUnit
            setupDebounce()
            renderImage()
        }
        .onChange(of: options) { _, _ in
            renderTrigger.send()
        }
    }

    // MARK: - Preview

    @ViewBuilder private var previewSection: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .fill(DiveColors.iphoneElevated)
                .aspectRatio(4/5, contentMode: .fit)
            if let img = previewImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                    // Phase 1 (Pressure Slate): 장식 그림자 제거 — elevated 배경 대비로 분리.
            } else if isRendering {
                ProgressView()
            }
        }
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(spacing: 0) {
            sectionHeader("share.preview.options".localized)

            VStack(spacing: 0) {
                // 고정 안내 — 아이콘 폭/간격을 토글 로우와 맞춰 같은 스파인에 정렬
                // v2.1 (2026-09-22, 전체 점검): '수심 그래프·최대 수심·수온은 항상 표시' 고정 문구는 STA/DYN에서 거짓이었다
                //   (그래프 없음, 최대 수심 대신 대체값). 카드 본문과 같은 판정(ShareCardContent)으로 로그마다 만든다.
                HStack(spacing: DiveSpacing.md) {
                    Image(systemName: "lock.fill")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .frame(width: Self.iconColumnWidth)
                    Text(ShareCardContent.alwaysShownText(for: log))
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, DiveSpacing.lg)
                .padding(.vertical, DiveSpacing.md)

                // v2.1 (2026-09-22, 전체 점검): 토글은 카드가 이 로그에 실제로 그릴 수 있는 항목만 — 종전에는 11개를 항상
                //   보여, 프리다이브에서 6개(평균 수심·가스·SAC·압력·알고리즘·비행금지)가, 스쿠버에서도 데이터가 없으면
                //   SAC·압력·비행금지·위치가 스위치만 움직이고 미리보기는 그대로였다. 묶음(메타/메인/부가) 사이는 전폭 구분선.
                ForEach(Array(ShareCardContent.toggleGroups(for: log).enumerated()), id: \.offset) { _, group in
                    Divider()
                    ForEach(Array(group.enumerated()), id: \.element) { index, toggle in
                        if index > 0 { Divider().padding(.leading, dividerInset) }
                        toggleRow(toggle.titleKey.localized, toggle.icon, $options[dynamicMember: toggle.optionKeyPath])
                    }
                }
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(DiveTypography.Phone.sectionHeader)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            Spacer()
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.bottom, DiveSpacing.sm)
    }

    private func toggleRow(_ title: String, _ icon: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: DiveSpacing.md) {
            Image(systemName: icon)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.statCyan)
                .frame(width: Self.iconColumnWidth)
            Text(title)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(DiveColors.statCyan)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
        .contentShape(Rectangle())
        // 네이티브 설정 로우 기대치: 전체 행 탭으로 토글
        .onTapGesture { isOn.wrappedValue.toggle() }
    }

    // MARK: - Render

    private func setupDebounce() {
        debounceCancel = renderTrigger
            .debounce(for: .milliseconds(180), scheduler: DispatchQueue.main)
            .sink { renderImage() }
    }

    private func renderImage() {
        isRendering = true
        Task { @MainActor in
            // v4.0.9: spinner가 먼저 그려지도록 한 frame 양보 후 렌더 시작.
            // ImageRenderer는 @MainActor 필수라 background 분리는 불가능 — yield로 UX만 개선.
            await Task.yield()
            let img = DiveLogShareCard.renderImage(for: log, options: options)
            previewImage = img
            isRendering = false
        }
    }

    // MARK: - Share

    private func share() {
        guard let image = previewImage else { return }

        let activityVC = UIActivityViewController(
            activityItems: [image],
            applicationActivities: nil
        )

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first,
              let rootVC = scene.windows.first?.rootViewController else { return }
        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }

        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(x: topVC.view.bounds.midX,
                                         y: topVC.view.bounds.midY,
                                         width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        topVC.present(activityVC, animated: true)
    }
}

#endif
