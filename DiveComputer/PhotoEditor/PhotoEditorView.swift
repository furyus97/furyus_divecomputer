//
//  PhotoEditorView.swift
//  DiveComputer
//
//  DiveCore Studio — 메인 사진 에디터 뷰
//  이미지 프리뷰 + 모드 셀렉터 + 슬라이더 패널 + 하단바
//

#if os(iOS)

import SwiftUI

struct PhotoEditorView: View {
    @StateObject private var editorVM: PhotoEditorViewModel
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @Environment(\.dismiss) private var dismiss

    // v2.0 (2026-09, 사용성 감사): Photo Studio가 수심을 m, 수온을 °C로 하드코딩하고 있었다 —
    //   피트/화씨 사용자(미국·영국 다수)와 소수 구분자가 쉼표인 로케일 전부에서 틀린 표기가 된다.
    //   앱에는 이미 두 헬퍼가 있는데 이 화면만 String(format:)을 쓰고 있었다.
    private var settingsUnit: DepthUnit { viewModel.settings.depthUnit }
    private var settingsTempUnit: TemperatureUnit { viewModel.settings.temperatureUnit }

    @State private var showComparison = false
    @State private var showDiveLogPicker = false
    @State private var showExportSuccess = false
    @State private var isSaving = false

    init(project: PhotoProject, viewModel: iPhoneDiveViewModel) {
        self._editorVM = StateObject(wrappedValue: PhotoEditorViewModel(project: project))
        self.viewModel = viewModel
    }

    var body: some View {
        ZStack {
            DiveColors.iphoneBg.ignoresSafeArea()

            GeometryReader { geo in
                VStack(spacing: 0) {
                    // [1] 이미지 프리뷰
                    imagePreview
                        .frame(maxHeight: .infinity)

                    // [2] 모드 셀렉터
                    modeSelector
                        .padding(.top, DiveSpacing.md)

                    // [3] 슬라이더 패널 (모드별)
                    //   고정 260 캡 대신 화면 높이 비례로 배분 — Manual 모드의 ~10개 슬라이더가
                    //   비좁은 창에 몰리지 않도록 프리뷰와 컨트롤이 공간을 나눠 갖는다.
                    ScrollView(.vertical, showsIndicators: false) {
                        sliderPanel
                            .padding(.horizontal, DiveSpacing.xxl)
                            .padding(.vertical, DiveSpacing.md)
                    }
                    .frame(maxHeight: geo.size.height * 0.42)

                    // [3.5] 워터마크 옵션
                    watermarkOptionsBar
                        .padding(.horizontal, DiveSpacing.xxl)
                        .padding(.bottom, DiveSpacing.sm)

                    // [4] 하단 바
                    bottomBar
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("studio.title".localized)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        editorVM.resetToDefault()
                    } label: {
                        Label("photo.reset".localized, systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                // v2.1 (2026-09-22, 전체 점검): 아이콘만 있는 메뉴 — VoiceOver가 심볼 이름을 읽었다(로그북의 같은 메뉴와 같은 키).
                .accessibilityLabel("a11y.more_options".localized)
            }
        }
        .sheet(isPresented: $showComparison) {
            PhotoComparisonView(
                originalImage: editorVM.originalPreview,
                correctedImage: editorVM.previewImage,
                isPresented: $showComparison
            )
        }
        .sheet(isPresented: $showDiveLogPicker) {
            diveLogPickerSheet
        }
        .overlay {
            if showExportSuccess {
                exportSuccessBanner
            }
        }
        .alert(
            "common.error".localized,
            isPresented: Binding(
                get: { editorVM.errorMessage != nil },
                set: { if !$0 { editorVM.errorMessage = nil } }
            )
        ) {
            Button("common.ok".localized, role: .cancel) {
                editorVM.errorMessage = nil
            }
        } message: {
            Text(editorVM.errorMessage ?? "")
        }
        .alert(
            "common.notice".localized,
            isPresented: Binding(
                get: { editorVM.warningMessage != nil },
                set: { if !$0 { editorVM.warningMessage = nil } }
            )
        ) {
            Button("common.ok".localized, role: .cancel) {
                editorVM.warningMessage = nil
            }
        } message: {
            Text(editorVM.warningMessage ?? "")
        }
        .onAppear {
            editorVM.resolveDiveLog(from: viewModel.logs)
        }
        .onDisappear {
            // 자동 저장
            // v2.1 (2026-09-22, 전체 점검): 무조건 스냅샷을 통째로 쓰던 것 → 바뀐 게 있을 때만, 최신 저장본 위에
            //   이 편집기가 소유한 필드만 얹어 쓴다. 열려 있던 사이 배치 처리가 저장한 결과를 덮지 않는다.
            let changed = editorVM.saveProject()
            if changed || editorVM.hasUnpersistedExport {
                viewModel.updatePhotoProject(editorVM.persistableProject(latest: storedProject))
            }
        }
    }

    /// 저장소에 있는 이 프로젝트의 최신본(배치 처리 등 다른 경로가 갱신했을 수 있다).
    private var storedProject: PhotoProject? {
        viewModel.photoProjects.first(where: { $0.id == editorVM.project.id })
    }

    // MARK: - Image Preview

    private var imagePreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if let image = editorVM.showOriginal ? editorVM.originalPreview : editorVM.previewImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: geo.size.width, maxHeight: geo.size.height)
                }

                // 렌더링 인디케이터
                if editorVM.isRendering {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            ProgressView()
                                .tint(DiveColors.statCyan)
                                .controlSize(.small)
                                .padding(DiveSpacing.sm)
                                .background(
                                    Circle()
                                        .fill(.black.opacity(0.4))
                                )
                            .padding(DiveSpacing.md)
                        }
                    }
                }

                // 수심 정보 배지 (수심 기반 모드)
                if editorVM.correctionMode == .depthBased, let depth = editorVM.params.estimatedDepth {
                    VStack {
                        HStack {
                            depthInfoBadge(depth: depth)
                            Spacer()
                        }
                        .padding(DiveSpacing.md)
                        Spacer()
                    }
                }

                // 워터마크 프리뷰 인디케이터 (경량 오버레이)
                if editorVM.watermarkSettings.enabled && !editorVM.showOriginal {
                    VStack {
                        Spacer()
                        watermarkPreviewIndicator
                            .padding(.horizontal, DiveSpacing.lg)
                            .padding(.bottom, DiveSpacing.sm)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.top, DiveSpacing.sm)
    }

    private func depthInfoBadge(depth: Double) -> some View {
        HStack(spacing: DiveSpacing.xs) {
            Image(systemName: "water.waves.and.arrow.down")
                .font(DiveTypography.Phone.caption)
            Text(UnitConversion.formatDepth(depth, unit: settingsUnit, fractionDigits: 0))
                .font(DiveTypography.Phone.caption)
                .monospacedDigit()
            Text("— \(DepthCorrectionModel.dominantColorDescription(depth: depth))")
                .font(DiveTypography.Phone.caption)
        }
        .foregroundColor(.white)
        .padding(.horizontal, DiveSpacing.sm)
        .padding(.vertical, DiveSpacing.xs)
        .background(Capsule().fill(.black.opacity(0.5)))
    }

    // MARK: - Mode Selector

    private var modeSelector: some View {
        HStack(spacing: DiveSpacing.sm) {
            ForEach(CorrectionMode.allCases) { mode in
                let isSelected = editorVM.correctionMode == mode

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        // v2.1 (2026-09-22, 전체 점검): 로그가 연결된 채 Depth로 돌아오면 수심 보정을 다시 적용한다
                        //   (PhotoEditorViewModel.selectCorrectionMode). 연결된 로그가 없을 때만 시트를 연다.
                        if editorVM.selectCorrectionMode(mode) {
                            showDiveLogPicker = true
                        }
                    }
                } label: {
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: mode.icon)
                            .font(DiveTypography.Phone.label)
                        Text(mode.localizedName)
                            .font(DiveTypography.Phone.label)
                    }
                    .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
                    .padding(.horizontal, DiveSpacing.md)
                    .padding(.vertical, DiveSpacing.sm)
                    .background(
                        Capsule().fill(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCard)
                    )
                    .overlay(
                        Capsule().stroke(isSelected ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                    )
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                // v2.1 (2026-09-22, 전체 점검): 선택 상태가 채움색으로만 전달돼 VoiceOver는 어느 모드인지 알 수 없었다.
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, DiveSpacing.xxl)
    }

    // MARK: - Slider Panel

    @ViewBuilder
    private var sliderPanel: some View {
        switch editorVM.correctionMode {
        case .auto:
            autoModePanel
        case .manual:
            manualModePanel
        case .depthBased:
            depthModePanel
        }
    }

    // --- Auto Mode ---
    private var autoModePanel: some View {
        VStack(spacing: DiveSpacing.lg) {
            // 보정 강도 프로파일 (Natural / Balanced / Enhanced)
            enhancementIntensitySelector

            // 수중환경 감지 방식 선택 (AI 자동 / 수동)
            autoWaterTypeToggle

            // AI 자동 감지 OFF → 수동 Water Type 선택 표시
            if !editorVM.params.autoWaterTypeDetection {
                waterTypeSelector
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // AI 분석 요약
            if let result = editorVM.analysisResult {
                analysisResultView(result: result)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: editorVM.params.autoWaterTypeDetection)
    }

    // --- Auto Water Type Toggle ---
    private var autoWaterTypeToggle: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "drop.fill", title: "photo.water_type".localized)

            HStack(spacing: DiveSpacing.sm) {
                // AI 자동 분석 버튼
                let isAuto = editorVM.params.autoWaterTypeDetection
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editorVM.toggleAutoWaterTypeDetection(true)
                    }
                } label: {
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: "sparkles")
                            .font(DiveTypography.Phone.caption)
                        Text("photo.water_type.auto".localized)
                            .font(DiveTypography.Phone.caption)
                    }
                    .foregroundColor(isAuto ? .white : DiveColors.iphoneLabelSecondary)
                    .padding(.horizontal, DiveSpacing.md)
                    .padding(.vertical, DiveSpacing.sm)
                    .background(
                        Capsule().fill(isAuto ? DiveColors.depthProminent : DiveColors.iphoneCard)
                    )
                    .overlay(
                        Capsule().stroke(isAuto ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                    )
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityAddTraits(isAuto ? .isSelected : [])

                // 수동 선택 버튼
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editorVM.toggleAutoWaterTypeDetection(false)
                    }
                } label: {
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: "hand.tap.fill")
                            .font(DiveTypography.Phone.caption)
                        Text("photo.water_type.manual".localized)
                            .font(DiveTypography.Phone.caption)
                    }
                    .foregroundColor(!isAuto ? .white : DiveColors.iphoneLabelSecondary)
                    .padding(.horizontal, DiveSpacing.md)
                    .padding(.vertical, DiveSpacing.sm)
                    .background(
                        Capsule().fill(!isAuto ? DiveColors.depthProminent : DiveColors.iphoneCard)
                    )
                    .overlay(
                        Capsule().stroke(!isAuto ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                    )
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityAddTraits(!isAuto ? .isSelected : [])

                Spacer()

                // AI 감지 결과 표시 (자동 모드)
                if isAuto, let result = editorVM.analysisResult {
                    HStack(spacing: DiveSpacing.xxs) {
                        Image(systemName: result.detectedWaterType.icon)
                            .font(DiveTypography.Phone.caption)
                        Text(result.detectedWaterType.localizedName)
                            .font(DiveTypography.Phone.caption)
                    }
                    .foregroundColor(DiveColors.statCyan)
                    .transition(.opacity)
                }
            }
        }
    }

    // --- Manual Mode ---
    private var manualModePanel: some View {
        VStack(spacing: DiveSpacing.md) {
            // 보정 강도 프로파일 (Manual에서도 캡 적용)
            enhancementIntensitySelector

            // Free 슬라이더 (3개)
            correctionSlider(label: "photo.slider.red".localized, value: $editorVM.params.redChannel, range: -1...1, icon: "drop.fill", color: Color(red: 1, green: 0.3, blue: 0.3))
            correctionSlider(label: "photo.slider.contrast".localized, value: $editorVM.params.contrast, range: -1...1, icon: "circle.lefthalf.filled", color: DiveColors.iphoneLabelPrimary)
            correctionSlider(label: "photo.slider.saturation".localized, value: $editorVM.params.saturation, range: -1...1, icon: "paintpalette.fill", color: DiveColors.statViolet)

            Rectangle()
                .fill(DiveColors.iphoneDivider)
                .frame(height: 1)

            correctionSlider(label: "photo.slider.color_temp".localized, value: $editorVM.params.colorTemperature, range: -1...1, icon: "thermometer.medium", color: DiveColors.statAmber)
            correctionSlider(label: "photo.slider.dehaze".localized, value: $editorVM.params.dehaze, range: 0...1, icon: "aqi.medium", color: DiveColors.statBlue)
            correctionSlider(label: "photo.slider.clarity".localized, value: $editorVM.params.clarity, range: 0...1, icon: "sparkles", color: DiveColors.statEmerald)
            correctionSlider(label: "photo.slider.denoise".localized, value: $editorVM.params.denoiseStrength, range: 0...1, icon: "waveform.path.ecg", color: DiveColors.statEmerald)
            correctionSlider(label: "photo.slider.brightness".localized, value: $editorVM.params.brightness, range: -1...1, icon: "sun.max.fill", color: DiveColors.statAmber)
            correctionSlider(label: "photo.slider.green".localized, value: $editorVM.params.greenChannel, range: -1...1, icon: "drop.fill", color: Color(red: 0.3, green: 0.8, blue: 0.3))
            correctionSlider(label: "photo.slider.blue".localized, value: $editorVM.params.blueChannel, range: -1...1, icon: "drop.fill", color: Color(red: 0.3, green: 0.5, blue: 1.0))

            Rectangle()
                .fill(DiveColors.iphoneDivider)
                .frame(height: 1)

            // AI 업스케일 선택기
            upscaleSelector

            // AI Auto 파이프라인 버튼
            aiAutoButton
        }
    }

    // --- Depth Mode ---
    private var depthModePanel: some View {
        VStack(spacing: DiveSpacing.lg) {
            // 보정 강도 프로파일 (Natural / Balanced / Enhanced)
            enhancementIntensitySelector

            // 연결된 DiveLog 정보
            if let log = editorVM.linkedDiveLog {
                linkedLogCard(log: log)
            } else {
                Button {
                    showDiveLogPicker = true
                } label: {
                    HStack {
                        Image(systemName: "link")
                        Text("photo.depth.select_log".localized)
                    }
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.statCyan)
                    .padding(.vertical, DiveSpacing.md)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(DiveColors.statCyan.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                    .overlay(
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .stroke(DiveColors.statCyan.opacity(0.2), lineWidth: 1)
                    )
                }
            }

            // Water Type 선택
            waterTypeSelector

            // 미세 조정 슬라이더
            correctionSlider(label: "photo.slider.red".localized, value: $editorVM.params.redChannel, range: -1...1, icon: "drop.fill", color: Color(red: 1, green: 0.3, blue: 0.3))
            correctionSlider(label: "photo.slider.color_temp".localized, value: $editorVM.params.colorTemperature, range: -1...1, icon: "thermometer.medium", color: DiveColors.statAmber)
        }
    }

    // MARK: - Water Type Selector

    private var waterTypeSelector: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "drop.fill", title: "photo.water_type".localized)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DiveSpacing.sm) {
                    ForEach(WaterType.allCases) { type in
                        let isSelected = editorVM.params.waterType == type
                        Button {
                            editorVM.changeWaterType(type)
                        } label: {
                            HStack(spacing: DiveSpacing.xs) {
                                Image(systemName: type.icon)
                                    .font(DiveTypography.Phone.caption)
                                Text(type.localizedName)
                                    .font(DiveTypography.Phone.caption)
                            }
                            .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
                            .padding(.horizontal, DiveSpacing.md)
                            .padding(.vertical, DiveSpacing.sm)
                            .background(
                                Capsule().fill(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCard)
                            )
                            .overlay(
                                Capsule().stroke(isSelected ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                            )
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: - Enhancement Intensity Selector

    private var enhancementIntensitySelector: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "dial.low.fill", title: "photo.enhancement_style".localized)

            HStack(spacing: DiveSpacing.sm) {
                ForEach(EnhancementIntensity.allCases) { intensity in
                    let isSelected = editorVM.params.enhancementIntensity == intensity

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            editorVM.params.enhancementIntensity = intensity
                        }
                    } label: {
                        VStack(spacing: DiveSpacing.xxs) {
                            Image(systemName: intensity.icon)
                                .font(DiveTypography.Phone.label)
                            Text(intensity.localizedName)
                                .font(DiveTypography.Phone.label)
                        }
                        .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, DiveSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                .fill(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCard)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                .stroke(isSelected ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                        )
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            // 현재 프로파일 설명
            Text(editorVM.params.enhancementIntensity.subtitle)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .padding(.leading, DiveSpacing.xxs)
        }
    }

    // MARK: - Correction Slider

    private func correctionSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, icon: String, color: Color) -> some View {
        let valueText = String(format: "%.0f", value.wrappedValue * 100)
        return VStack(spacing: DiveSpacing.xs) {
            HStack {
                Image(systemName: icon)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(color)
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
                Text(valueText)
                    .font(DiveTypography.Phone.label)
                    .monospacedDigit()
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .frame(width: EditorMetrics.sliderValueColumnWidth, alignment: .trailing)
            }

            // v2.1 (2026-09-22, 전체 점검): 이름 없는 슬라이더였고, VoiceOver는 값을 범위 비율로 읽었다
            //   (-1…1의 중립 0을 '50%'로 — 화면은 0). 이름과 화면에 찍힌 숫자를 그대로 준다.
            Slider(value: value, in: range)
                .tint(color)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(valueText))
        }
    }

    // MARK: - Analysis Result

    private func analysisResultView(result: UnderwaterAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "waveform", title: "photo.analysis.title".localized)

            HStack(spacing: DiveSpacing.lg) {
                analysisStatItem(label: "R", value: String(format: "%.0f%%", result.avgR * 100), color: Color(red: 1, green: 0.3, blue: 0.3))
                analysisStatItem(label: "G", value: String(format: "%.0f%%", result.avgG * 100), color: DiveColors.statEmerald)   // v2.1: 고정 연두(밝은 카드 2.1:1) → 적응형
                analysisStatItem(label: "B", value: String(format: "%.0f%%", result.avgB * 100), color: Color(red: 0.3, green: 0.5, blue: 1.0))
                Spacer()
                VStack(spacing: DiveSpacing.xxs) {
                    Image(systemName: result.detectedWaterType.icon)
                        .font(DiveTypography.Phone.secondaryValue)
                        .foregroundColor(DiveColors.statCyan)
                    Text(result.detectedWaterType.localizedName)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
            }
            .premiumCard(.compact)
        }
    }

    private func analysisStatItem(label: String, value: String, color: Color) -> some View {
        VStack(spacing: DiveSpacing.xxs) {
            Text(value)
                .font(DiveTypography.Phone.label)
                .monospacedDigit()
                .foregroundColor(color)
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
    }

    // MARK: - Linked Log Card

    private func linkedLogCard(log: DiveLog) -> some View {
        // v2.1 (2026-09-22, 전체 점검): 보정에 실제로 쓰인 수심(correctionDepth)을 표시한다. avgDepth를 그대로 찍어
        //   프리다이빙 세션(avgDepth 항상 0)은 '0 m · 흡수 0%'로 나왔다.
        let depth = DepthCorrectionModel.correctionDepth(for: log)
        return HStack(spacing: DiveSpacing.md) {
            Image(systemName: "water.waves")
                .font(DiveTypography.Phone.secondaryValue)
                .foregroundColor(DiveColors.statCyan)

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(log.location ?? DiveLocalTime.dateTime(log.date, date: .abbreviated, time: .omitted, in: log.displayTimeZone))
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                HStack(spacing: DiveSpacing.sm) {
                    Text(UnitConversion.formatDepth(depth, unit: settingsUnit, fractionDigits: 0))
                        .font(DiveTypography.Phone.caption)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.statCyan)
                    if let temp = log.waterTempAvg {
                        Text(UnitConversion.formatTemp(temp, unit: settingsTempUnit, fractionDigits: 0))
                            .font(DiveTypography.Phone.caption)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.temperatureNonSeries)   // Datum: 값에는 잉크를 칠하지 않는다
                    }
                }
                // v2.1: 'Red 45% absorbed' 영어 조각 → 번역 문장 + 로케일 퍼센트. 번역이 길어도 잘리지 않게 자체 줄에 둔다.
                Text(DepthCorrectionModel.redLossText(depth: depth))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button {
                showDiveLogPicker = true
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            // v2.1 (2026-09-22, 전체 점검): 아이콘만 있는 '다른 로그 연결' 버튼 — VoiceOver에 이름이 없었다.
            .accessibilityLabel("photo.depth.select_log".localized)
        }
        .premiumCard(.compact)
    }


    // MARK: - Upscale Selector

    private var upscaleSelector: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            SectionHeader(icon: "arrow.up.left.and.arrow.down.right", title: "photo.upscale".localized)

            HStack(spacing: DiveSpacing.sm) {
                ForEach(UpscaleRatio.allCases) { ratio in
                    let isSelected = editorVM.selectedUpscaleRatio == ratio
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            editorVM.selectedUpscaleRatio = ratio
                        }
                    } label: {
                        Text(ratio.label)
                            .font(DiveTypography.Phone.label)
                            .monospacedDigit()
                            .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, DiveSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .fill(isSelected ? DiveColors.depthProminent : DiveColors.iphoneCard)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .stroke(isSelected ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                            )
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - AI Auto Pipeline Button

    private var aiAutoButton: some View {
        Button {
            Task {
                await editorVM.applyFullAIPipeline()
            }
        } label: {
            HStack(spacing: DiveSpacing.sm) {
                if editorVM.isRunningAIPipeline {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                } else {
                    Image(systemName: "sparkles")
                        .font(DiveTypography.Phone.body)
                }
                Text("photo.ai_auto".localized)
                    .font(DiveTypography.Phone.body)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, DiveSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(DiveColors.accentProminent)
            )
        }
        .pressAnimation()
        .disabled(editorVM.isRunningAIPipeline)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: DiveSpacing.sm) {
            // Before/After 토글 (보조 컨트롤)
            Button {
                editorVM.showOriginal.toggle()
            } label: {
                VStack(spacing: DiveSpacing.xxs) {
                    Image(systemName: editorVM.showOriginal ? "eye.slash" : "eye")
                        .font(DiveTypography.Phone.secondaryValue)
                    Text(editorVM.showOriginal ? "photo.original".localized : "photo.corrected".localized)
                        .font(DiveTypography.Phone.microLabel)
                }
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }

            // 비교 뷰 (보조 컨트롤)
            Button {
                showComparison = true
            } label: {
                VStack(spacing: DiveSpacing.xxs) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(DiveTypography.Phone.secondaryValue)
                    Text("photo.compare".localized)
                        .font(DiveTypography.Phone.microLabel)
                }
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }

            // 내보내기 (기본 액션 — 채운 pill로 명확히 강조)
            Button {
                Task {
                    isSaving = true
                    // audit: 직전 stale 에러/경고가 정당한 성공을 가리지 않도록 export 시작 시 초기화.
                    editorVM.errorMessage = nil
                    editorVM.warningMessage = nil
                    let exported = await editorVM.exportImage()
                    // v1.1.7 (2026-09 감사): 내보내기 결과(editedImageID·upscaleRatio)는 exportImage 안에서
                    //   project에 기록되는데, 저장은 화면의 .onDisappear에만 있었다. 대용량 내보내기 중
                    //   사용자가 뒤로 밀면 .onDisappear가 기록 '전에' 실행돼, 파일은 남지만 프로젝트는
                    //   산출물을 가리키지 않는 상태가 됐다(갤러리에서 편집본 소실). 결과 직후 즉시 영속화한다.
                    //   v2.1 (2026-09-22, 전체 점검): 최신 저장본 위에 병합해 쓴다(persistableProject) — 이 편집기의
                    //   스냅샷이 다른 경로(배치)가 저장한 필드를 덮지 않게. 이 세션의 편집본 필드는 여기서 반영된다.
                    if exported != nil {
                        editorVM.saveProject()
                        viewModel.updatePhotoProject(editorVM.persistableProject(latest: storedProject))
                    }
                    // 성공 배너는 치명 에러가 없을 때만(업스케일 강등은 비치명 경고라 성공 배너 유지).
                    if exported != nil, editorVM.errorMessage == nil {
                        showExportSuccess = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            showExportSuccess = false
                        }
                    }
                    isSaving = false
                }
            } label: {
                HStack(spacing: DiveSpacing.xs) {
                    if isSaving || editorVM.isExporting {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                            .frame(width: EditorMetrics.exportSpinnerSize, height: EditorMetrics.exportSpinnerSize)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(DiveTypography.Phone.body)
                    }
                    Text("photo.export".localized)
                        .font(DiveTypography.Phone.label)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Capsule().fill(DiveColors.accentProminent))
                .contentShape(Capsule())
            }
            .pressAnimation()
            .disabled(isSaving || editorVM.isExporting)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
        .background(DiveColors.iphoneBg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(DiveColors.iphoneDivider)
                .frame(height: 1)
        }
    }

    // MARK: - Export Success Banner

    private var exportSuccessBanner: some View {
        VStack {
            Spacer()
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(DiveColors.statEmerald)
                Text("photo.export_success".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xl)
            .padding(.vertical, DiveSpacing.md)
            .background(
                Capsule().fill(DiveColors.iphoneCard)
                    .shadow(color: .black.opacity(0.2), radius: 8)
            )
            .padding(.bottom, DiveSpacing.xxxl * 3)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .animation(.spring(response: 0.3), value: showExportSuccess)
    }

    // MARK: - DiveLog Picker Sheet

    private var diveLogPickerSheet: some View {
        NavigationStack {
            Group {
                // v2.1 (2026-09-22, 전체 점검): 로그가 하나도 없으면 제목만 있는 빈 흰 목록이 떴다(Depth를 누르면 자동으로
                //   열린다). 무엇이 필요한지(워치로 기록한 다이브) 말해 준다.
                if viewModel.logs.isEmpty {
                    EmptyStateView(
                        icon: "water.waves.and.arrow.down",
                        title: "photo.depth.no_logs_title".localized,
                        message: "photo.depth.no_logs_message".localized
                    )
                    .padding(.horizontal, DiveSpacing.xxl)
                    .frame(maxHeight: .infinity, alignment: .center)
                } else {
                    diveLogPickerList
                }
            }
            .navigationTitle("photo.depth.select_log".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("photo.cancel".localized) {
                        showDiveLogPicker = false
                    }
                }
            }
        }
    }

    private var diveLogPickerList: some View {
        List {
            ForEach(viewModel.logs) { log in
                Button {
                    editorVM.applyDepthCorrection(diveLog: log)
                    viewModel.linkPhotoProject(editorVM.project.id, toDiveLog: log.id)
                    showDiveLogPicker = false
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                            Text(log.location ?? DiveLocalTime.dateTime(log.date, date: .abbreviated, time: .omitted, in: log.displayTimeZone))
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            HStack(spacing: DiveSpacing.sm) {
                                Text(UnitConversion.formatDepth(log.maxDepth, unit: settingsUnit))
                                    .font(DiveTypography.Phone.caption)
                                    .monospacedDigit()
                                Text("·")
                                Text(formatDuration(log.duration))
                                    .font(DiveTypography.Phone.caption)
                                if let temp = log.waterTempAvg {
                                    Text("·")
                                    Text(UnitConversion.formatTemp(temp, unit: settingsTempUnit, fractionDigits: 0))
                                        .font(DiveTypography.Phone.caption)
                                }
                            }
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    /// v2.1 (2026-09-22, 전체 점검): 하드코딩 "45min" → 지역화 단위(분/分/мин/dk). 앱의 다른 화면과 같은 '숫자 + 공백 + 단위'.
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        return "\(minutes) \("unit.min".localized)"
    }

    // MARK: - Watermark Options Bar

    private var watermarkOptionsBar: some View {
        VStack(spacing: DiveSpacing.sm) {
            // 메인 토글
            HStack {
                Image(systemName: "seal.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.statCyan)
                Text("photo.watermark.title".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
                Toggle("", isOn: $editorVM.watermarkSettings.enabled)
                    .labelsHidden()
                    .tint(DiveColors.statCyan)
            }

            // 토글 ON → 스타일 선택 + 로고 토글
            // v2.1 (2026-09-22, 전체 점검): 네 캡슐 + 로고 토글을 한 줄 HStack에 고정 폭으로 넣어, 가용 326pt에 en 377 ·
            //   ru 559pt가 필요했다(ko/zh만 들어갔다). lineLimit이 없어 캡슐 안에서 'Dive / Card'처럼 줄바꿈되거나 잘렸다.
            //   이제 스타일 캡슐은 가로 스크롤(waterTypeSelector와 같은 방식)에 두고 글자는 한 줄 고정 폭,
            //   로고 토글은 스크롤 밖 오른쪽에 고정 폭으로 둔다 — 어떤 로케일에서도 글자가 줄어들거나 잘리지 않는다.
            if editorVM.watermarkSettings.enabled {
                HStack(spacing: DiveSpacing.sm) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DiveSpacing.sm) {
                            // 스타일 캡슐 버튼
                            ForEach(WatermarkStyle.allCases) { style in
                                let isSelected = editorVM.watermarkSettings.style == style
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        editorVM.watermarkSettings.style = style
                                    }
                                } label: {
                                    HStack(spacing: DiveSpacing.xxs) {
                                        Image(systemName: style.icon)
                                            .font(DiveTypography.Phone.microLabel)
                                        Text(style.localizedName)
                                            .font(DiveTypography.Phone.microLabel)
                                            .lineLimit(1)
                                            .fixedSize()
                                    }
                                    .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
                                    .padding(.horizontal, DiveSpacing.sm)
                                    .padding(.vertical, DiveSpacing.xs)
                                    .background(
                                        Capsule().fill(isSelected ? DiveColors.depthProminent : DiveColors.iphoneElevated)
                                    )
                                    .overlay(
                                        Capsule().stroke(
                                            isSelected ? Color.clear : DiveColors.iphoneCardBorder,
                                            lineWidth: 1
                                        )
                                    )
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }

                    // 로고 토글
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            editorVM.watermarkSettings.showLogo.toggle()
                        }
                    } label: {
                        HStack(spacing: DiveSpacing.xxs) {
                            Image(systemName: editorVM.watermarkSettings.showLogo ? "checkmark.seal.fill" : "seal")
                                .font(DiveTypography.Phone.caption)
                            Text("photo.watermark.logo_toggle".localized)
                                .font(DiveTypography.Phone.microLabel)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .foregroundColor(editorVM.watermarkSettings.showLogo ? DiveColors.statCyan : DiveColors.iphoneLabelSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(editorVM.watermarkSettings.showLogo ? .isSelected : [])
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .premiumCard(.compact)
        .animation(.easeInOut(duration: 0.2), value: editorVM.watermarkSettings.enabled)
    }

    // MARK: - Watermark Preview Indicator

    private var watermarkPreviewIndicator: some View {
        // 이 인디케이터는 내보내기 워터마크의 축소 래스터 미리보기(WYSIWYG)라서
        // Dynamic Type로 스케일하면 결과물과 어긋난다 → 고정 치수는 의도적 예외이며
        // WatermarkPreviewMetrics로 명시해 stray magic number가 아님을 문서화한다.
        HStack(spacing: DiveSpacing.xs) {
            if editorVM.watermarkSettings.showLogo && editorVM.watermarkSettings.style != .logoOnly {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: WatermarkPreviewMetrics.logoStroke)
                        .frame(width: WatermarkPreviewMetrics.logoDiameter, height: WatermarkPreviewMetrics.logoDiameter)
                    Text("DC")
                        .font(.system(size: WatermarkPreviewMetrics.logoTextSize, weight: .heavy))
                        .foregroundColor(.white.opacity(0.4))
                }
            } else if editorVM.watermarkSettings.style == .logoOnly {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: WatermarkPreviewMetrics.logoStroke)
                        .frame(width: WatermarkPreviewMetrics.logoOnlyDiameter, height: WatermarkPreviewMetrics.logoOnlyDiameter)
                    Text("DC")
                        .font(.system(size: WatermarkPreviewMetrics.logoOnlyTextSize, weight: .heavy))
                        .foregroundColor(.white.opacity(0.4))
                }
            }

            if editorVM.watermarkSettings.style != .logoOnly {
                Text("DiveCore")
                    .font(.system(size: WatermarkPreviewMetrics.brandTextSize, weight: .bold))
                    .foregroundColor(.white.opacity(0.4))
            }

            // v1.1.4 (2026-07 실기기 피드백): 하드코딩 "22.3m • 41min" → 연결된 실제 다이브 로그 데이터.
            //   실제 내보내기(WatermarkDiveInfo.from)와 동일 포맷 사용 → 프리뷰=결과 일치.
            // v2.1 (2026-09-22, 전체 점검): 프리뷰는 수심·시간만 그렸는데 내보내기는 위치명과 모드까지 구웠다.
            //   이제 내보내기와 같은 조각 함수(detailedInfoParts, showLocation 반영)를 그대로 그린다.
            if editorVM.watermarkSettings.style == .detailed, let log = editorVM.linkedDiveLog {
                let info = WatermarkDiveInfo.from(log)
                Text("\u{2502}")
                    .font(.system(size: WatermarkPreviewMetrics.detailTextSize))
                    .foregroundColor(.white.opacity(0.2))
                Text(WatermarkRenderer.detailedInfoParts(info, showLocation: editorVM.watermarkSettings.showLocation)
                        .joined(separator: WatermarkRenderer.detailedInfoSeparator))
                    .font(.system(size: WatermarkPreviewMetrics.detailTextSize, weight: .medium))
                    .foregroundColor(.white.opacity(0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)   // 내보내기의 폭 맞춤 축소(fitScale)와 같은 방향
            }
        }
        .padding(.horizontal, DiveSpacing.sm)
        .padding(.vertical, DiveSpacing.xs)
        .background(Capsule().fill(.black.opacity(0.25)))
    }

    // MARK: - Editor Metrics

    /// 타입 스케일/스페이싱 토큰으로 표현할 수 없는 소형 레이아웃 상수 — 한 곳에서 명명해
    /// 정렬이 흔들리지 않게 한다 (디짓 컬럼 폭, 소형 컨트롤 크기).
    private enum EditorMetrics {
        /// 슬라이더 값(-100~100) 컬럼 폭 — 우측 정렬 숫자가 흔들리지 않도록 고정.
        static let sliderValueColumnWidth: CGFloat = 40
        /// 내보내기 진행 스피너의 소형 컨트롤 크기.
        static let exportSpinnerSize: CGFloat = 18
    }

    /// 내보내기 워터마크의 축소 미리보기 전용 고정 치수 — Dynamic Type 예외(WYSIWYG).
    private enum WatermarkPreviewMetrics {
        static let logoStroke: CGFloat = 0.8
        static let logoDiameter: CGFloat = 14
        static let logoOnlyDiameter: CGFloat = 18
        static let logoTextSize: CGFloat = 5
        static let logoOnlyTextSize: CGFloat = 6.5
        static let brandTextSize: CGFloat = 8
        static let detailTextSize: CGFloat = 7
    }
}
#endif
