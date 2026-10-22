//
//  VideoEditorView.swift
//  DiveComputer
//
//  DiveCore Studio — 영상 편집기 UI
//  프리뷰 + 프레임 스크러버 + 슬라이더 + 해상도 선택 + 내보내기
//

#if os(iOS)

import SwiftUI
import AVKit

struct VideoEditorView: View {
    @StateObject private var editorVM: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    /// 16:9 대략 비율의 프리뷰 높이 — 화면 폭 대비 히어로로 읽히도록 고정.
    private let previewHeight: CGFloat = 220

    init(project: VideoProject, viewModel: iPhoneDiveViewModel) {
        _editorVM = StateObject(wrappedValue: VideoEditorViewModel(project: project, viewModel: viewModel))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: DiveSpacing.lg) {
                // 프리뷰 영역
                previewSection

                // 영상 재생 버튼
                playbackSection

                // 프레임 스크러버
                scrubberSection

                // 모드 선택
                modeSelector

                // 보정 슬라이더
                correctionSliders

                // 해상도 선택
                resolutionSelector

                // 워터마크 설정
                watermarkSection

                // 내보내기
                exportSection
            }
            .padding(.horizontal, DiveSpacing.xxl)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxxl, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("video.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            editorVM.persistEdits()
        }
        .fullScreenCover(isPresented: $editorVM.showVideoPlayer) {
            if let url = editorVM.playerURL {
                VideoPlayerView(url: url)
            }
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .fill(Color.black)

            if let preview = editorVM.previewImage {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white)
            }

            if editorVM.isRenderingPreview {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        ProgressView()
                            .tint(DiveColors.statCyan)
                            .padding(DiveSpacing.sm)
                    }
                }
            }
        }
        .frame(height: previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
    }

    // MARK: - Playback

    private var playbackSection: some View {
        // v2.1 (2026-09-22, 전체 점검): 두 버튼이 한 줄에 고정돼 ru 'Воспроизвести скорректированное'(약 399pt)가
        //   354pt 줄을 넘었다. 한 줄에 들어가면 한 줄, 아니면 세로로 쌓는다 — 번역을 줄이지 않고 구조로 해결한다.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DiveSpacing.sm) {
                playOriginalButton
                if editorVM.exportedVideoURL != nil { playExportedButton }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                playOriginalButton
                if editorVM.exportedVideoURL != nil { playExportedButton }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // 원본 재생
    private var playOriginalButton: some View {
        Button {
            editorVM.playOriginalVideo()
        } label: {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "play.circle")
                Text("video.play_original".localized)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(DiveTypography.Phone.label)
            .foregroundColor(DiveColors.iphoneLabelPrimary)
            .padding(.horizontal, DiveSpacing.md)
            .frame(minHeight: 44)
            .background(
                Capsule().fill(DiveColors.iphoneCard)
            )
            .overlay(
                Capsule().stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .pressAnimation()
    }

    // 보정 영상 재생 (내보내기 완료 시에만)
    private var playExportedButton: some View {
        Button {
            editorVM.playExportedVideo()
        } label: {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "play.circle.fill")
                Text("video.play_exported".localized)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(DiveTypography.Phone.label)
            .foregroundColor(DiveColors.statCyan)
            .padding(.horizontal, DiveSpacing.md)
            .frame(minHeight: 44)
            .background(
                Capsule().fill(DiveColors.statCyan.opacity(0.15))
            )
            .contentShape(Capsule())
        }
        .pressAnimation()
    }

    // MARK: - Scrubber

    private var scrubberSection: some View {
        VStack(spacing: DiveSpacing.xs) {
            HStack {
                SectionHeader(icon: "camera.viewfinder", title: "video.preview_frame".localized)
                Spacer()
                Text(formatTime(editorVM.previewTime))
                    .font(DiveTypography.Phone.caption)
                    .monospacedDigit()
                    .foregroundColor(DiveColors.statCyan)
            }

            Slider(value: $editorVM.previewTime, in: 0...max(0.1, editorVM.videoDuration))
                .tint(DiveColors.statCyan)
        }
        .padding(DiveSpacing.md)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Mode Selector

    private var modeSelector: some View {
        HStack(spacing: DiveSpacing.sm) {
            Button {
                editorVM.applyAutoCorrection()
            } label: {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "brain")
                    Text("video.ai_auto".localized)
                }
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.statCyan)
                .padding(.horizontal, DiveSpacing.md)
                .frame(minHeight: 44)
                .background(
                    Capsule().fill(DiveColors.iphoneMuted)
                )
                .contentShape(Capsule())
            }
            .pressAnimation()

            Spacer()

            Button {
                editorVM.resetParams()
            } label: {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("video.reset".localized)
                }
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .padding(.horizontal, DiveSpacing.md)
                .frame(minHeight: 44)
                .background(
                    Capsule().fill(DiveColors.iphoneMuted)
                )
                .contentShape(Capsule())
            }
            .pressAnimation()
        }
    }

    // MARK: - Correction Sliders

    private var correctionSliders: some View {
        VStack(spacing: DiveSpacing.md) {
            correctionSlider(label: "photo.slider.red".localized, value: $editorVM.params.redChannel, range: -1...1, icon: "r.circle", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.color_temp".localized, value: $editorVM.params.colorTemperature, range: -1...1, icon: "thermometer.medium", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.contrast".localized, value: $editorVM.params.contrast, range: -1...1, icon: "circle.lefthalf.filled", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.saturation".localized, value: $editorVM.params.saturation, range: -1...1, icon: "paintpalette", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.brightness".localized, value: $editorVM.params.brightness, range: -1...1, icon: "sun.max", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.dehaze".localized, value: $editorVM.params.dehaze, range: 0...1, icon: "cloud.fog", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.clarity".localized, value: $editorVM.params.clarity, range: 0...1, icon: "eye", color: DiveColors.statCyan)
            correctionSlider(label: "photo.slider.denoise".localized, value: $editorVM.params.denoiseStrength, range: 0...1, icon: "wand.and.rays", color: DiveColors.statCyan)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    private func correctionSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, icon: String, color: Color) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            HStack {
                Image(systemName: icon)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(color)
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
                Text(UnitConversion.decimal(value.wrappedValue, fractionDigits: 2))
                    .font(DiveTypography.Phone.caption)
                    .monospacedDigit()
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            // v2.1 (2026-09-22, 전체 점검): 이름 없는 슬라이더 — VoiceOver가 값을 범위 비율로 읽었다(0을 '50%').
            Slider(value: value, in: range)
                .tint(color)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(UnitConversion.decimal(value.wrappedValue, fractionDigits: 2)))
        }
    }

    // MARK: - Resolution Selector

    private var resolutionSelector: some View {
        VStack(spacing: DiveSpacing.sm) {
            SectionHeader(icon: "rectangle.on.rectangle", title: "video.output_resolution".localized)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: DiveSpacing.sm) {
                ForEach(VideoResolution.allCases) { resolution in
                    Button {
                        editorVM.setTargetResolution(resolution)
                    } label: {
                        HStack(spacing: DiveSpacing.xs) {
                            Image(systemName: resolution.icon)
                            Text(resolution.localizedName)
                        }
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(editorVM.project.targetResolution == resolution ? .white : DiveColors.iphoneLabelSecondary)
                        .padding(.horizontal, DiveSpacing.md)
                        .frame(minHeight: 44)
                        .background(
                            Capsule().fill(
                                editorVM.project.targetResolution == resolution
                                    ? AnyShapeStyle(DiveColors.depthProminent)
                                    : AnyShapeStyle(DiveColors.iphoneMuted)
                            )
                        )
                        .contentShape(Capsule())
                    }
                    .pressAnimation()
                    // v2.1 (2026-09-22, 전체 점검): 선택 상태를 VoiceOver에도 전달한다(채움색만으로는 알 수 없다).
                    .accessibilityAddTraits(editorVM.project.targetResolution == resolution ? .isSelected : [])
                }
            }
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Watermark

    private var watermarkSection: some View {
        VStack(spacing: DiveSpacing.md) {
            HStack {
                SectionHeader(icon: "drop.halffull", title: "batch.watermark".localized)
                Spacer()
                Toggle("", isOn: $editorVM.watermarkSettings.enabled)
                    .labelsHidden()
                    .tint(DiveColors.statCyan)
            }

            if editorVM.watermarkSettings.enabled {
                HStack(spacing: DiveSpacing.xs) {
                    ForEach(WatermarkStyle.videoSupported) { style in
                        Button {
                            editorVM.watermarkSettings.style = style
                        } label: {
                            HStack(spacing: DiveSpacing.xs) {
                                Image(systemName: style.icon)
                                Text(style.localizedName)
                            }
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(editorVM.watermarkSettings.style == style ? .white : DiveColors.iphoneLabelSecondary)
                            .padding(.horizontal, DiveSpacing.md)
                            .frame(minHeight: 44)
                            .background(
                                Capsule().fill(
                                    editorVM.watermarkSettings.style == style
                                        ? AnyShapeStyle(DiveColors.depthProminent)
                                        : AnyShapeStyle(DiveColors.iphoneMuted)
                                )
                            )
                            .contentShape(Capsule())
                        }
                        .pressAnimation()
                        .accessibilityAddTraits(editorVM.watermarkSettings.style == style ? .isSelected : [])
                    }
                }

                Toggle(isOn: $editorVM.watermarkSettings.showLogo) {
                    Text("photo.watermark.logo_toggle".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .tint(DiveColors.statCyan)
            }
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Export

    private var exportSection: some View {
        VStack(spacing: DiveSpacing.md) {
            // v2.1 (2026-09-22, 전체 점검): 내보내기 중 다시 연 화면도 진행 중인 작업을 보여 준다(isFollowingExternalExport).
            //   종전에는 Export 버튼만 보여, 누르면 'busy' 오류를 받거나 작업이 없는 줄 알았다.
            if editorVM.isExporting || editorVM.isFollowingExternalExport {
                VStack(spacing: DiveSpacing.sm) {
                    ProgressView(value: editorVM.exportProgress)
                        .tint(DiveColors.statCyan)
                    HStack {
                        Text(VideoProcessingEngine.shared.currentStatus)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                        Spacer()
                        Text("\(Int(editorVM.exportProgress * 100))%")
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundColor(DiveColors.statCyan)
                    }
                    Button("photo.cancel".localized) {
                        editorVM.cancelExport()
                    }
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.statRose)
                    .frame(minHeight: 44)
                    .pressAnimation()
                }
            } else {
                Button {
                    Task {
                        await editorVM.exportVideo()
                    }
                } label: {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: "square.and.arrow.up")
                        Text("video.export".localized)
                    }
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DiveSpacing.md)
                    .frame(minHeight: 44)
                    .background(
                        Capsule().fill(DiveColors.accentProminent)
                    )
                    .contentShape(Capsule())
                }
                .pressAnimation()
            }

            if editorVM.exportSuccess {
                // v2.1 (2026-09-22, 전체 점검): '사진 앱에 저장됨'은 실제로 저장됐을 때만. 저장에 실패하면 아래 경고와
                //   모순되지 않게 'DiveCore Studio에 저장됨'이라고 말한다.
                HStack(spacing: DiveSpacing.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(DiveColors.statEmerald)
                    Text(VideoExportMessages.exportSuccessLine(savedToPhotos: editorVM.exportSavedToPhotos))
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.statEmerald)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, DiveSpacing.xs)
            }

            if let warning = editorVM.photosSaveWarning {
                // v1.1.2 (2026-06 audit P2): Photos 저장 실패는 비치명 경고 — export 성공 표시와 공존.
                //   v1.2: 원시 주황 텍스트 → 아이콘+statAmber 카드(하단 오류 카드와 일관된 표현).
                HStack(alignment: .top, spacing: DiveSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.statAmber)
                        .padding(.top, DiveSpacing.xxs)
                    Text(warning)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DiveSpacing.md)
                .background(DiveColors.statAmber.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .stroke(DiveColors.statAmber.opacity(0.18), lineWidth: 1)
                )
            }

            if let error = editorVM.exportError {
                // v1.1.4 (2026-07 실기기 피드백): 11pt 원시 빨간 텍스트 → 아이콘+가독 카드(복구 여지 명확).
                //   내보내기는 재실행 가능하므로 오류를 분명히 보여주고 다시 시도하도록 유도.
                HStack(alignment: .top, spacing: DiveSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.statRose)
                    Text(error)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(DiveSpacing.md)
                .background(DiveColors.statRose.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).stroke(DiveColors.statRose.opacity(0.22), lineWidth: 1))
            }
        }
    }

    // MARK: - Helpers

    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

// MARK: - Video Player (Full Screen)

struct VideoPlayerView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

            // 닫기 버튼
            Button {
                player.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(radius: 4)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            // v2.1 (2026-09-22, 전체 점검): 아이콘만 있는 닫기 버튼 — VoiceOver에 이름을 준다.
            .accessibilityLabel("general.close".localized)
            .padding(.top, DiveSpacing.lg)
            .padding(.leading, DiveSpacing.xl)
        }
        .onAppear {
            player.play()
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }
}

#endif
