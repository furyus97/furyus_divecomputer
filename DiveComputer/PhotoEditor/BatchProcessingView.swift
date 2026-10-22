//
//  BatchProcessingView.swift
//  DiveComputer
//
//  DiveCore Studio — 배치 처리 UI
//  작업 큐 + 진행률 + 설정 + 결과 표시
//

#if os(iOS)

import SwiftUI

struct BatchProcessingView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @ObservedObject private var batchProcessor = BatchProcessor.shared

    @State private var selectedProjects: Set<UUID> = []
    @State private var upscaleRatio: UpscaleRatio = .x1
    @State private var watermarkEnabled: Bool = true
    @State private var correctionMode: CorrectionMode = .auto

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: DiveSpacing.xxl) {
                headerSection
                settingsSection

                if !batchProcessor.jobs.isEmpty {
                    progressSection
                    jobsListSection
                } else {
                    projectSelectionSection
                }
            }
            .padding(.horizontal, DiveSpacing.xxl)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxxl, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("batch.title".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Text("batch.header".localized)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Text("batch.subtitle".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DiveSpacing.lg)
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(spacing: DiveSpacing.md) {
            HStack {
                SectionHeader(icon: "wand.and.stars", title: "photo.enhancement_style".localized)
                Spacer()
                Picker("", selection: $correctionMode) {
                    Text("photo.mode.auto".localized).tag(CorrectionMode.auto)
                    Text("photo.mode.manual".localized).tag(CorrectionMode.manual)
                }
                .pickerStyle(.segmented)
                .tint(DiveColors.depthProminent)
                .fixedSize()
            }

            // 업스케일 선택
            HStack {
                SectionHeader(icon: "arrow.up.left.and.arrow.down.right", title: "batch.upscale".localized)
                Spacer()
                HStack(spacing: DiveSpacing.xs) {
                    ForEach(UpscaleRatio.allCases) { ratio in
                        Button {
                            upscaleRatio = ratio
                        } label: {
                            Text(ratio.label)
                                .font(DiveTypography.Phone.label)
                                .foregroundColor(upscaleRatio == ratio ? .white : DiveColors.iphoneLabelSecondary)
                                .padding(.horizontal, DiveSpacing.md)
                                .frame(minHeight: 44)
                                .background(
                                    Capsule().fill(
                                        upscaleRatio == ratio
                                            ? AnyShapeStyle(DiveColors.depthProminent)
                                            : AnyShapeStyle(DiveColors.iphoneMuted)
                                    )
                                )
                                .contentShape(Capsule())
                        }
                        .pressAnimation()
                        // v2.1 (2026-09-22, 전체 점검): 선택 상태를 VoiceOver에도 전달한다.
                        .accessibilityAddTraits(upscaleRatio == ratio ? .isSelected : [])
                    }
                }
            }

            // 워터마크 토글
            Toggle(isOn: $watermarkEnabled) {
                Text("batch.watermark".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .tint(DiveColors.statCyan)

            if let warning = upscaleSafetyWarning {
                HStack(alignment: .top, spacing: DiveSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.statAmber)
                        .padding(.top, DiveSpacing.xxs)
                    Text(warning)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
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
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Progress

    private var progressSection: some View {
        VStack(spacing: DiveSpacing.md) {
            HStack {
                Text(batchProcessor.isProcessing ? "batch.processing".localized : "batch.queue".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
                Text("\(Int(batchProcessor.overallProgress * 100))%")
                    .font(DiveTypography.Phone.body)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundColor(DiveColors.statCyan)
            }

            ProgressView(value: batchProcessor.overallProgress)
                .tint(DiveColors.statCyan)

            HStack(spacing: DiveSpacing.md) {
                if batchProcessor.isProcessing {
                    Button("photo.cancel".localized) {
                        batchProcessor.cancel()
                    }
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.statRose)
                    .frame(minHeight: 44)
                    .pressAnimation()
                } else {
                    Button("batch.clear".localized) {
                        batchProcessor.clearAll()
                    }
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .frame(minHeight: 44)
                    .pressAnimation()
                }
                Spacer()
            }

            if let summary = batchProcessor.lastRunSummary, !batchProcessor.isProcessing {
                Text(summary)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

    // MARK: - Jobs List

    private var jobsListSection: some View {
        VStack(spacing: 0) {
            ForEach(Array(batchProcessor.jobs.enumerated()), id: \.element.id) { index, job in
                if index > 0 {
                    Divider()
                        .overlay(DiveColors.iphoneDivider)
                }
                HStack(spacing: DiveSpacing.md) {
                    // 썸네일
                    if let thumb = PhotoStorageManager.shared.loadThumbnail(for: job.id) {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                    } else {
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .fill(DiveColors.iphoneMuted)
                            .frame(width: 44, height: 44)
                    }

                    // 상태
                    VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                        Text(job.project.createdDate.formatted(date: .abbreviated, time: .omitted))
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        statusText(for: job.status)
                    }

                    Spacer()

                    Image(systemName: job.status.icon)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(statusColor(for: job.status))
                }
                .padding(.vertical, DiveSpacing.sm)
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

    // MARK: - Project Selection

    private var projectSelectionSection: some View {
        VStack(spacing: DiveSpacing.lg) {
            SectionHeader(icon: "photo.on.rectangle.angled", title: "batch.select_photos".localized)
                .frame(maxWidth: .infinity, alignment: .leading)

            if viewModel.photoProjects.isEmpty {
                EmptyStateView(icon: "photo.stack", title: "batch.empty".localized)
            } else {
                // 선택 가능한 프로젝트 목록
                ForEach(viewModel.photoProjects) { project in
                    Button {
                        if selectedProjects.contains(project.id) {
                            selectedProjects.remove(project.id)
                        } else {
                            selectedProjects.insert(project.id)
                        }
                    } label: {
                        HStack(spacing: DiveSpacing.md) {
                            Image(systemName: selectedProjects.contains(project.id) ? "checkmark.circle.fill" : "circle")
                                .imageScale(.large)
                                .foregroundColor(selectedProjects.contains(project.id) ? DiveColors.statCyan : DiveColors.iphoneLabelTertiary)

                            if let thumb = PhotoStorageManager.shared.loadThumbnail(for: project.id) {
                                Image(uiImage: thumb)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                            } else {
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .fill(DiveColors.iphoneMuted)
                                    .frame(width: 44, height: 44)
                            }

                            Text(project.createdDate.formatted(date: .abbreviated, time: .shortened))
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .pressAnimation()
                }

                // 처리 시작 버튼
                if !selectedProjects.isEmpty {
                    Button {
                        let selected = viewModel.photoProjects.filter { selectedProjects.contains($0.id) }
                        batchProcessor.enqueue(projects: selected)
                        // Auto=분석 자동생성 / Manual=각 프로젝트 저장 파라미터(processOne에서 결정). 이 값은 플레이스홀더.
                        let params = PhotoCorrectionParams()
                        Task {
                            await batchProcessor.startProcessing(
                                correctionParams: params,
                                correctionMode: correctionMode,
                                upscaleRatio: upscaleRatio,
                                watermarkSettings: WatermarkSettings(enabled: watermarkEnabled),
                                // v2.1 (2026-09-22, 전체 점검): 연결된 다이브 로그를 워터마크에 쓰도록 찾아 준다
                                //   ('상세'·'다이브 카드'가 배치에서 'DiveCore' 한 줄로 강등되던 것).
                                diveLogLookup: { id in viewModel.logs.first(where: { $0.id == id }) },
                                projectUpdater: { updated in
                                    viewModel.updatePhotoProject(updated)
                                },
                                projectLookup: { id in viewModel.photoProjects.first(where: { $0.id == id }) }
                            )
                        }
                    } label: {
                        HStack(spacing: DiveSpacing.sm) {
                            Image(systemName: "bolt.fill")
                            Text(String(format: "batch.process_count".localized, locale: .current, selectedProjects.count))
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
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func statusText(for status: BatchJobStatus) -> some View {
        switch status {
        case .queued:
            Text("batch.status.queued".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        case .processing:
            Text("batch.status.processing".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.statCyan)
        case .completed:
            Text("batch.status.completed".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.statEmerald)
        case .completedWithWarning(let msg):
            Text(msg)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.statAmber)
                .lineLimit(2)
        case .cancelled:
            Text("photo.cancel".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        case .failed(let msg):
            // v1.1.4 (2026-07 실기기 피드백): 한 줄 제한 → 2줄(원인이 잘려 복구 판단이 어렵던 문제).
            Text(String(format: "batch.status.failed".localized, msg))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.statRose)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusColor(for status: BatchJobStatus) -> Color {
        switch status {
        case .queued: return DiveColors.iphoneLabelTertiary
        case .processing: return DiveColors.statCyan
        case .completed: return DiveColors.statEmerald
        case .completedWithWarning: return DiveColors.statAmber
        case .cancelled: return DiveColors.iphoneLabelSecondary
        case .failed: return DiveColors.statRose
        }
    }

    private var upscaleSafetyWarning: String? {
        guard upscaleRatio != .x1, !selectedProjects.isEmpty else { return nil }

        let selected = viewModel.photoProjects.filter { selectedProjects.contains($0.id) }
        var reducedCount = 0

        for project in selected {
            guard let pixelSize = PhotoStorageManager.shared.imagePixelSize(filename: project.originalImageID) else { continue }
            let safeRatio = AIUpscaler.safeRatio(for: pixelSize, requested: upscaleRatio)
            if safeRatio != upscaleRatio {
                reducedCount += 1
            }
        }

        // v1.2: 하드코딩 영문/엔지니어 용어 제거 → 실제로 축소가 일어날 때만 로컬라이즈된 경고 노출.
        //   축소가 없으면(reducedCount == 0) 경고할 사안이 없으므로 표시하지 않음.
        guard reducedCount > 0 else { return nil }
        return String(format: "batch.warn.upscale_reduced".localized, upscaleRatio.label)
    }
}

#endif
