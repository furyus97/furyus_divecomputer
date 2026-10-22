//
//  StudioTabView.swift
//  DiveComputer
//
//  DiveCore Studio — 5번째 탭: Photo AI Edit / Video AI Edit 섹션
//  LazyVGrid 2열 + 임포트 + Empty State + 프로젝트 관리
//

#if os(iOS)

import SwiftUI
import AVFoundation

struct StudioTabView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    /// Phase 2 (Pressure Slate §C-4): Me 탭 '프로젝트 라이브러리'로 push 진입할 때 false —
    ///   자체 NavigationStack을 만들지 않고 부모 스택에 얹힌다(중첩 스택 금지).
    ///   기본 true = 기존 탭/프로모 직접 진입 경로 불변.
    var embedsNavigationStack: Bool = true

    @State private var showPhotoImportPicker = false
    @State private var showVideoImportPicker = false
    @State private var photoToDelete: PhotoProject? = nil
    @State private var videoToDelete: VideoProject? = nil
    @State private var showDeleteConfirmation = false
    /// v4.0.4 (May 7): Edit 모드 — 사용자 보고: "사진/영상 삭제 기능 없음"
    /// 기존 contextMenu(롱프레스)는 발견하기 어려워 명시적 Edit 토글로 보완
    @State private var isEditMode: Bool = false
    /// v1.2 (2026-06 실사용 점검): 기기 이전/복원으로 파일이 사라져 프로젝트가 정리된 경우 1회 안내
    @State private var showStudioPrunedNotice = false
    /// v1.1.5 (2026-07): 만료(.expired) read-only 티어에서 새 Studio 프로젝트 생성 시 페이월 라우팅.
    @State private var showExpiredPaywall = false
    // v2.0 (2026-09, 전체 감사): 임포트 저장 실패가 어떤 신호도 남기지 않고 버려졌다.
    //   피커 시트는 이미 닫힌 뒤라 사용자는 '실패'와 '아직 처리 중'을 구분할 수 없었고,
    //   같은 파일의 다른 실패 경로(만료 페이월·정리 안내)는 모두 알럿을 띄우는 것과 비대칭이었다.
    @State private var importFailureMessage: String? = nil
    /// v2.1 (2026-09-22, 전체 점검): 영상을 고른 뒤 프로젝트가 생길 때까지(아이클라우드 내려받기·복사·썸네일) 진행 표시.
    ///   종전에는 시트가 닫히고 수십 초 동안 아무것도 보이지 않아, 사용자는 실패로 알고 다시 가져오곤 했다.
    @State private var isImportingVideo = false

    private let columns = [
        GridItem(.flexible(), spacing: DiveSpacing.md),
        GridItem(.flexible(), spacing: DiveSpacing.md)
    ]

    /// v1.1.5 (2026-07): 새 Studio 프로젝트 생성(사진/영상 임포트 → AI 업스케일·영상처리)은 페이월이
    ///   광고하는 Pro 기능(paywall.feature.studio)이다. 만료(.expired) read-only 티어의 정책은
    ///   "열람은 자유, 새 Pro 액션은 페이월 라우팅"(ContentView 주석)이고 AI 리포트 생성은 실제로 그렇게
    ///   가드되는데, Studio만 게이트가 0건이라 만료자에게 무료 개방되던 비대칭을 해소한다. 기존 프로젝트 열람은 그대로 허용.
    /// v2.2 (2026-09-27, §13): 권한 게이트(`.studioNewProject`) — 구매 이력 없는 기본 보관함 사용자도 같은 페이월로.
    ///   기존 프로젝트 열람(`.existingStudioProjects`)은 기본 등급이라 여기서 막지 않는다.
    private func requestPhotoImport() {
        if !SubscriptionManager.shared.allows(.studioNewProject) { showExpiredPaywall = true }
        else { showPhotoImportPicker = true }
    }

    private func requestVideoImport() {
        if !SubscriptionManager.shared.allows(.studioNewProject) { showExpiredPaywall = true }
        else { showVideoImportPicker = true }
    }

    var body: some View {
        Group {
            if embedsNavigationStack {
                NavigationStack { studioContent }
            } else {
                studioContent
            }
        }
    }

    /// 스크롤 본문 — 자체 스택 유무와 무관한 공용 콘텐츠. navigationTitle/toolbar·시트·알럿은
    /// 여기 부착되어 임베드 경로(부모 스택)에서도 동일하게 동작한다.
    private var studioContent: some View {
        ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xxl) {
                    // 저장소 정보
                    storageInfoView

                    // v2.1: 영상 불러오는 중 — 빈 상태에서 첫 영상을 가져올 때도 보이도록 섹션 밖에 둔다.
                    if isImportingVideo {
                        importingVideoRow
                    }

                    if viewModel.photoProjects.isEmpty && viewModel.videoProjects.isEmpty {
                        emptyStateView
                    } else {
                        // Photo AI Edit 섹션
                        photoSection

                        // Video AI Edit 섹션
                        videoSection
                    }
                }
                .padding(.horizontal, DiveSpacing.xxl)
                // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
                .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxxl, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("studio.title".localized))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // v4.0.4: Edit/Done 토글 — 프로젝트가 1개 이상일 때만 노출
                if !viewModel.photoProjects.isEmpty || !viewModel.videoProjects.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isEditMode.toggle()
                            }
                        } label: {
                            Text(isEditMode ? "common.done".localized : "common.edit".localized)
                                .font(DiveTypography.Phone.body)
                                // v1.1.5 (2026-07): depth(#00E5FF)는 라이트 모드 ~1.4:1로 'Done'이 비가시였다.
                                //   depthAdaptive로 교체(다크는 동일 시안, 라이트는 딥틸) — 전면 마이그레이션 누락분.
                                .foregroundColor(isEditMode ? DiveColors.depthAdaptive : DiveColors.iphoneLabelSecondary)
                        }
                    }
                }
            }
        // v1.1.5 (2026-07): 만료 티어의 새 Studio 프로젝트 생성 → 페이월(AI 리포트와 동일 정책).
        .sheet(isPresented: $showExpiredPaywall) {
            PaywallView(subscriptionManager: SubscriptionManager.shared,
                        onClose: { showExpiredPaywall = false })
        }
        .sheet(isPresented: $showPhotoImportPicker) {
            PhotoImportPicker(isPresented: $showPhotoImportPicker, selectionLimit: 10) { images, failedLoads in
                importImages(images, failedLoads: failedLoads)
            }
        }
        .sheet(isPresented: $showVideoImportPicker) {
            // v2.1 (2026-09-22, 전체 점검): 시작·실패를 받는다 — 불러오기 실패가 dlog에만 남던 것을 알럿으로.
            VideoImportPicker(
                isPresented: $showVideoImportPicker,
                onLoadStarted: { isImportingVideo = true },
                onVideoSelected: { url in importVideo(url) },
                onFailure: { failure in
                    isImportingVideo = false
                    importFailureMessage = failure.messageKey.localized
                }
            )
        }
        .alert("studio.delete_confirm_title".localized, isPresented: $showDeleteConfirmation) {
            Button("studio.delete_confirm".localized, role: .destructive) {
                if let photo = photoToDelete {
                    viewModel.deletePhotoProject(photo)
                    photoToDelete = nil
                } else if let video = videoToDelete {
                    viewModel.deleteVideoProject(video)
                    videoToDelete = nil
                }
            }
            Button("studio.delete_cancel".localized, role: .cancel) {
                photoToDelete = nil
                videoToDelete = nil
            }
        } message: {
            Text("studio.delete_confirm_message".localized)
        }
        // v1.2 (2026-06 실사용 점검): 기기 이전/복원 후 sanitize가 파일 소실 프로젝트를 무음 삭제하던 문제 —
        // 정리된 프로젝트가 있으면 이유(백업 미포함)를 1회 알리고 카운터를 리셋한다.
        .onAppear {
            if viewModel.studioPrunedProjectCount > 0 {
                showStudioPrunedNotice = true
            }
            refreshStudioStorage()
        }
        // 프로젝트 추가/삭제 시에만 용량 재계산 (렌더 패스와 분리)
        .onChange(of: viewModel.photoProjects.count + viewModel.videoProjects.count) { _, _ in
            refreshStudioStorage()
        }
        // v2.0 (감사): 임포트 실패 알림 — 다른 실패 경로와 같은 방식(알럿)으로 알린다.
        .alert("studio.import_failed_title".localized,
               isPresented: Binding(get: { importFailureMessage != nil },
                                    set: { if !$0 { importFailureMessage = nil } })) {
            Button("common.ok".localized, role: .cancel) { importFailureMessage = nil }
        } message: {
            Text(importFailureMessage ?? "")
        }
        .alert("studio.pruned_title".localized, isPresented: $showStudioPrunedNotice) {
            Button("common.ok".localized) {
                viewModel.studioPrunedProjectCount = 0
            }
        } message: {
            Text("studio.pruned_message".localized)
        }
    }

    // MARK: - Storage Info

    /// 사진 + 영상 저장소 합산 크기(영상이 빠지면 실제보다 작게 표시됨). GB까지 표기.
    /// v1.2 (2026-06 실사용 잔여): body 내 동기 계산(파일트리 전체 열거)이 렌더마다 반복돼
    ///   라이브러리가 클수록 탭 진입/스크롤이 무거워지던 것 → onAppear/프로젝트 수 변경 시에만
    ///   백그라운드 재계산해 @State 캐시 표시.
    @State private var studioStorageText: String = ""

    private func refreshStudioStorage() {
        Task.detached(priority: .utility) {
            let bytes = PhotoStorageManager.shared.totalStorageSize + VideoStorageManager.shared.totalStorageSize
            let f = ByteCountFormatter()
            f.allowedUnits = [.useKB, .useMB, .useGB]
            f.countStyle = .file
            let text = f.string(fromByteCount: bytes)
            await MainActor.run { studioStorageText = text }
        }
    }

    private var storageInfoView: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            // 저장소 정보
            if !viewModel.photoProjects.isEmpty || !viewModel.videoProjects.isEmpty {
                HStack {
                    Text(String(format: "studio.projects_count_fmt".localized, locale: .current, viewModel.photoProjects.count + viewModel.videoProjects.count))   // v2.1: 복수형(.stringsdict) — 종전 "1 projects"
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Spacer()
                    Text(studioStorageText)
                        .font(DiveTypography.Phone.caption)
                        .monospacedDigit()
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }

            // v1.2 (2026-06 실사용 점검): Studio 파일은 기기 백업 제외(PhotoStorageManager/VideoStorageManager)
            // + CloudKit 미동기화 — 기기 이전 시 복원되지 않으므로 상시 고지하고 사진 앱 내보내기를 유도한다.
            HStack(alignment: .top, spacing: DiveSpacing.xs) {
                Image(systemName: "icloud.slash")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                // v2 폴리시: 데이터 유실(백업 미포함) 고지는 장식 캡션과 동급 tertiary였음 —
                //   결과의 무게에 맞춰 secondary로 승격(안전/경고색은 남용 않음)
                Text("studio.local_only_notice".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        // v1.1.4 (2026-07 프리미엄 리디자인): 빈 상태 완전 재설계 — Studio의 핵심 가치(수중 색 복원)를
        //   Before/After 프리뷰로 즉시 전달 + 기능 프리뷰 3종(AI 자동/수동/수심 기반). Apple Photos 온보딩 톤.
        VStack(spacing: DiveSpacing.xl) {
            Spacer().frame(height: DiveSpacing.md)

            // Before/After 히어로 — 물속에서 잃은 붉은색이 복원되는 변화를 시각화
            beforeAfterPreview

            VStack(spacing: DiveSpacing.sm) {
                Text("studio.empty_title".localized)
                    .font(DiveTypography.Phone.primaryValue)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text("studio.empty_subtitle".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .multilineTextAlignment(.center)
            }

            // 기능 프리뷰 — 무엇을 할 수 있는지(단일 grouped 카드, borderless 행)
            featurePreview

            ViewThatFits(in: .horizontal) {
                HStack(spacing: DiveSpacing.md) {
                    importPhotoButton
                    importVideoButton
                }

                VStack(spacing: DiveSpacing.md) {
                    importPhotoButton
                    importVideoButton
                }
            }

            Spacer().frame(height: DiveSpacing.xl)
        }
    }

    /// Before/After 프리뷰 — 수중 블루 캐스트(보정 전) → 붉은색 복원 따뜻한 톤(보정 후).
    ///   실제 사진 에셋 없이 그라데이션·심볼로 색보정 가치를 표현(자산 독립). 중앙 핸들은 Apple Photos 비교 톤.
    private var beforeAfterPreview: some View {
        ZStack {
            HStack(spacing: 0) {
                // Before — 물속에서 붉은색이 빠진 청록 캐스트
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 0.04, green: 0.20, blue: 0.32), Color(red: 0.02, green: 0.34, blue: 0.42)],
                        startPoint: .top, endPoint: .bottom
                    )
                    Image(systemName: "fish.fill")
                        .font(DiveTypography.Phone.heroValue)
                        .foregroundColor(.white.opacity(0.16))
                    VStack {
                        HStack {
                            beforeAfterPill("studio.before".localized, tint: .white.opacity(0.85))
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(DiveSpacing.sm)
                }

                // After — 붉은색/따뜻한 톤 복원 + 맑은 블루
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 0.09, green: 0.45, blue: 0.58), Color(red: 0.96, green: 0.58, blue: 0.36)],
                        startPoint: .top, endPoint: .bottom
                    )
                    Image(systemName: "fish.fill")
                        .font(DiveTypography.Phone.heroValue)
                        .foregroundColor(Color(red: 1.0, green: 0.52, blue: 0.30))
                    VStack {
                        HStack {
                            Spacer()
                            beforeAfterPill("studio.after".localized, tint: .white)
                        }
                        Spacer()
                    }
                    .padding(DiveSpacing.sm)
                }
            }

            // 중앙 비교 seam — 정적 구분선(드래그 어포던스 없음: fake 핸들 제거)
            Rectangle()
                .fill(Color.white.opacity(0.9))
                .frame(width: 2)
        }
        .frame(height: 180)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
        )
        .accessibilityElement()
        .accessibilityLabel(Text("\("studio.before".localized) / \("studio.after".localized)"))
    }

    private func beforeAfterPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(DiveTypography.Phone.microLabel)
            .foregroundColor(tint)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xxs)
            .background(Capsule().fill(Color.black.opacity(0.28)))
    }

    /// 기능 프리뷰 — AI 자동 / 수동 / 수심 기반 색보정 (기존 studio.feature.* 키 재사용).
    private var featurePreview: some View {
        VStack(spacing: 0) {
            // v1.1.5 크래프트: 3개는 동급 기능(peer capabilities)이라 단일 중립 tint로 통일 —
            //   "첫 행만 색칠하고 포기한" 느낌 제거. 구분선은 실제 텍스트 leading(패딩+아이콘+간격)에 정렬.
            featureRow(icon: "wand.and.stars", title: "studio.feature.auto".localized,
                       desc: "studio.feature.auto_desc".localized, tint: DiveColors.iphoneLabelSecondary)
            Divider().padding(.leading, DiveSpacing.lg + DiveSpacing.xxxl + DiveSpacing.md)
            featureRow(icon: "slider.horizontal.3", title: "studio.feature.manual".localized,
                       desc: "studio.feature.manual_desc".localized, tint: DiveColors.iphoneLabelSecondary)
            Divider().padding(.leading, DiveSpacing.lg + DiveSpacing.xxxl + DiveSpacing.md)
            featureRow(icon: "arrow.down.to.line", title: "studio.feature.depth".localized,
                       desc: "studio.feature.depth_desc".localized, tint: DiveColors.iphoneLabelSecondary)
        }
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
        )
    }

    private func featureRow(icon: String, title: String, desc: String, tint: Color) -> some View {
        HStack(spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: DiveSpacing.xxxl, height: DiveSpacing.xxxl)
                Image(systemName: icon)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(tint)
            }
            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(title)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(desc)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title). \(desc)"))
    }

    private var importPhotoButton: some View {
        Button {
            requestPhotoImport()   // v1.1.5: 만료 티어 페이월 게이트
        } label: {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(DiveTypography.Phone.label)
                Text("studio.import_photo".localized)
                    .font(DiveTypography.Phone.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .foregroundColor(.white)
            .padding(.horizontal, DiveSpacing.lg)
            .padding(.vertical, DiveSpacing.md)
            .frame(minHeight: 44)
            .background(
                // v1.1.4 (2026-06 디톡스 보정): 흰 글자 filled CTA는 AA 대비 토큰만 — statCyan(3.68:1) → accentProminent(6.07:1)
                // v1.1.5 크래프트: 사진 임포트를 단일 주(dominant) CTA로 filled 유지, 영상은 tinted 보조로 종속
                Capsule().fill(DiveColors.accentProminent)
            )
        }
        .buttonStyle(.plain)
    }

    private var importVideoButton: some View {
        Button {
            requestVideoImport()   // v1.1.5: 만료 티어 페이월 게이트
        } label: {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "video.fill")
                    .font(DiveTypography.Phone.label)
                Text("studio.import_video".localized)
                    .font(DiveTypography.Phone.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .foregroundColor(DiveColors.accentProminent)
            .padding(.horizontal, DiveSpacing.lg)
            .padding(.vertical, DiveSpacing.md)
            .frame(minHeight: 44)
            .background(
                // v1.1.5 크래프트: 임포트 위계 — 영상은 tinted 보조(subordinate)로, 주 CTA(사진 filled)와 무게 차등
                Capsule().fill(DiveColors.accentProminent.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Photo Section

    private var photoSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // 섹션 헤더
            // v2.1 (2026-09-22, 전체 점검): 제목 + Batch + Import를 한 줄에 고정해 de/es/ru/tr에서 354pt를 넘었다
            //   (de 380 · ru 417pt) — 제목이나 버튼 글자가 줄바꿈되거나 잘렸다. 한 줄에 들어가면 한 줄,
            //   아니면 버튼을 제목 아래로 내린다.
            ViewThatFits(in: .horizontal) {
                HStack {
                    SectionHeader(icon: "photo.fill", title: "studio.section.photo".localized)
                        .fixedSize()
                    Spacer()
                    photoSectionButtons
                }
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    SectionHeader(icon: "photo.fill", title: "studio.section.photo".localized)
                    photoSectionButtons
                }
            }

            // 사진 갤러리 그리드
            if viewModel.photoProjects.isEmpty {
                photoEmptyCard
            } else {
                photoGalleryGrid
            }
        }
    }

    private var photoSectionButtons: some View {
        HStack(spacing: DiveSpacing.sm) {
            // Batch 버튼 — v1.1.4 디톡스 보정: 회색 텍스트 → native .bordered(어포던스+넉넉한 hit target), 중립 tint
            if !viewModel.photoProjects.isEmpty {
                NavigationLink(destination: BatchProcessingView(viewModel: viewModel)) {
                    Label("studio.batch".localized, systemImage: "square.stack.3d.up.fill")
                        .font(DiveTypography.Phone.caption)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.bordered)
                .tint(DiveColors.iphoneLabelSecondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }

            // 임포트 버튼 — 주 액션이라 .bordered + 단일 브랜드 액센트(statCyan) tint (filled 남발 없이 어포던스 확보)
            Button {
                requestPhotoImport()   // v1.1.5: 만료 티어 페이월 게이트
            } label: {
                Label("studio.import".localized, systemImage: "plus")
                    .font(DiveTypography.Phone.caption)
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .tint(DiveColors.statCyan)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private var photoEmptyCard: some View {
        Button {
            requestPhotoImport()   // v1.1.5: 만료 티어 페이월 게이트
        } label: {
            HStack(spacing: DiveSpacing.md) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("studio.import_first".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text("studio.empty_subtitle".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private var photoGalleryGrid: some View {
        LazyVGrid(columns: columns, spacing: DiveSpacing.md) {
            ForEach(viewModel.photoProjects) { project in
                ZStack(alignment: .topTrailing) {
                    // v4.0.4: Edit 모드일 때 NavigationLink 비활성 (탭하면 카드 흔들림 효과만)
                    if isEditMode {
                        photoProjectCard(project: project)
                            .opacity(0.85)
                            .modifier(WiggleEffect(active: isEditMode))
                    } else {
                        NavigationLink(destination: PhotoEditorView(project: project, viewModel: viewModel)) {
                            photoProjectCard(project: project)
                        }
                        .buttonStyle(DiveButtonStyle())
                        .contextMenu {
                            Button(role: .destructive) {
                                photoToDelete = project
                                showDeleteConfirmation = true
                            } label: {
                                Label("photo.delete".localized, systemImage: "trash")
                            }
                        }
                    }

                    // Edit 모드일 때 빨간 X 버튼 (Apple Photos 스타일)
                    if isEditMode {
                        Button {
                            photoToDelete = project
                            showDeleteConfirmation = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .imageScale(.large)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.red)
                                // 흰 backing을 심볼 렌더 크기에 종속(raw 22 제거) — glyph보다 살짝 안쪽으로 inset해 halo 방지
                                .background(Circle().fill(.white).padding(3))
                                .frame(width: 44, height: 44)         // v4.0.6: HIG 44pt 최소 탭 영역
                                .contentShape(Rectangle())            // 투명 영역도 탭 가능
                        }
                        .buttonStyle(.plain)
                        // v2.1 (2026-09-22, 전체 점검): 아이콘만 있는 삭제 버튼을 VoiceOver가 심볼 이름('닫기')으로 읽었다.
                        .accessibilityLabel("photo.delete".localized)
                    }
                }
            }
        }
    }

    private func photoProjectCard(project: PhotoProject) -> some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(DiveColors.iphoneCard)

                // v1.2 (2026-06 audit P2): 동기 디스크 IO → 비동기 캐시 로드 (스타일/레이아웃 불변)
                AsyncStudioThumbnail(
                    cacheKey: "photo-\(project.id.uuidString)-\(project.modifiedDate.timeIntervalSince1970)",
                    load: { PhotoStorageManager.shared.loadThumbnail(for: project.id) }
                ) { thumb in
                    if let thumb {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 140, maxHeight: 140)
                            .clipped()
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: DiveColors.cardRadiusSm,
                                    bottomLeadingRadius: 0,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: DiveColors.cardRadiusSm
                                )
                            )
                    } else {
                        Image(systemName: "photo")
                            .font(DiveTypography.Phone.sectionTitle)
                            .foregroundColor(DiveColors.iphoneLabelTertiary.opacity(0.3))
                            .frame(height: 140)
                    }
                }

                if project.editedImageID != nil {
                    VStack {
                        HStack {
                            Spacer()
                            // v2 폴리시: 형제 duration/mode 캡슐과 동일한 black scrim backing —
                            //   밝은 수면 썸네일 위에서도 emerald 체크가 사라지지 않도록
                            Image(systemName: "checkmark.circle.fill")
                                .font(DiveTypography.Phone.label)
                                .foregroundColor(DiveColors.statEmerald)
                                .padding(DiveSpacing.xxs)
                                .background(Circle().fill(.black.opacity(0.5)))
                                .padding(DiveSpacing.xs)
                        }
                        Spacer()
                    }
                }

                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: project.correctionParams.correctionMode.icon)
                            .font(DiveTypography.Phone.unitText)
                        Text(project.correctionParams.correctionMode.localizedName)
                            .font(DiveTypography.Phone.unitText)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, DiveSpacing.xs)
                    .padding(.vertical, DiveSpacing.xxs)
                    .background(Capsule().fill(.black.opacity(0.5)))
                    .padding(DiveSpacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 140)

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(project.createdDate.formatted(date: .abbreviated, time: .omitted))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)

                if project.linkedDiveLogID != nil {
                    HStack(spacing: DiveSpacing.xxs) {
                        Image(systemName: "link")
                            .font(DiveTypography.Phone.microLabel)
                        Text("studio.linked".localized)
                            .font(DiveTypography.Phone.microLabel)
                    }
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Video Section

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // 섹션 헤더
            HStack {
                SectionHeader(icon: "video.fill", title: "studio.section.video".localized)

                Spacer()

                // v1.1.4 디톡스 보정: 회색 텍스트 → native .bordered + statCyan tint (어포던스 확보)
                Button {
                    requestVideoImport()   // v1.1.5: 만료 티어 페이월 게이트
                } label: {
                    Label("studio.import".localized, systemImage: "plus")
                        .font(DiveTypography.Phone.caption)
                }
                .buttonStyle(.bordered)
                .tint(DiveColors.statCyan)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }

            // 비디오 갤러리 그리드
            if viewModel.videoProjects.isEmpty {
                videoEmptyCard
            } else {
                videoGalleryGrid
            }
        }
    }

    private var videoEmptyCard: some View {
        Button {
            requestVideoImport()   // v1.1.5: 만료 티어 페이월 게이트
        } label: {
            HStack(spacing: DiveSpacing.md) {
                Image(systemName: "video.badge.plus")
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("studio.import_video".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text("studio.video_empty_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private var videoGalleryGrid: some View {
        LazyVGrid(columns: columns, spacing: DiveSpacing.md) {
            ForEach(viewModel.videoProjects) { project in
                ZStack(alignment: .topTrailing) {
                    if isEditMode {
                        videoProjectCard(project: project)
                            .opacity(0.85)
                            .modifier(WiggleEffect(active: isEditMode))
                    } else {
                        NavigationLink(destination: VideoEditorView(project: project, viewModel: viewModel)) {
                            videoProjectCard(project: project)
                        }
                        .buttonStyle(DiveButtonStyle())
                        .contextMenu {
                            Button(role: .destructive) {
                                videoToDelete = project
                                showDeleteConfirmation = true
                            } label: {
                                Label("photo.delete".localized, systemImage: "trash")
                            }
                        }
                    }

                    // Edit 모드 X 버튼
                    if isEditMode {
                        Button {
                            videoToDelete = project
                            showDeleteConfirmation = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .imageScale(.large)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.red)
                                // 흰 backing을 심볼 렌더 크기에 종속(raw 22 제거) — glyph보다 살짝 안쪽으로 inset해 halo 방지
                                .background(Circle().fill(.white).padding(3))
                                .frame(width: 44, height: 44)         // v4.0.6: HIG 44pt 최소 탭 영역
                                .contentShape(Rectangle())            // 투명 영역도 탭 가능
                        }
                        .buttonStyle(.plain)
                        // v2.1 (2026-09-22, 전체 점검): 아이콘만 있는 삭제 버튼을 VoiceOver가 심볼 이름('닫기')으로 읽었다.
                        .accessibilityLabel("photo.delete".localized)
                    }
                }
            }
        }
    }

    private func videoProjectCard(project: VideoProject) -> some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(DiveColors.iphoneCard)

                // v1.2 (2026-06 audit P2): 동기 디스크 IO → 비동기 캐시 로드 (스타일/레이아웃 불변)
                AsyncStudioThumbnail(
                    cacheKey: "video-\(project.thumbnailID ?? "none")",
                    load: { [thumbID = project.thumbnailID] in
                        thumbID.flatMap { VideoStorageManager.shared.loadThumbnail(filename: $0) }
                    }
                ) { thumb in
                    if let thumb {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 140, maxHeight: 140)
                            .clipped()
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: DiveColors.cardRadiusSm,
                                    bottomLeadingRadius: 0,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: DiveColors.cardRadiusSm
                                )
                            )
                    } else {
                        Image(systemName: "video")
                            .font(DiveTypography.Phone.sectionTitle)
                            .foregroundColor(DiveColors.iphoneLabelTertiary.opacity(0.3))
                            .frame(height: 140)
                    }
                }

                // 처리 상태 배지
                VStack {
                    Spacer()
                    HStack {
                        // 길이 배지 (v1.1.6: Int(NaN) 트랩 방지 — 지속시간 비유한값 방어)
                        let safeDur = project.durationSeconds.isFinite ? max(0, project.durationSeconds) : 0
                        let mins = Int(safeDur) / 60
                        let secs = Int(safeDur) % 60
                        HStack(spacing: DiveSpacing.xxs) {
                            Image(systemName: "play.fill")
                                .font(DiveTypography.Phone.unitText)
                            Text(String(format: "%d:%02d", mins, secs))
                                .font(DiveTypography.Phone.unitText)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, DiveSpacing.xs)
                        .padding(.vertical, DiveSpacing.xxs)
                        .background(Capsule().fill(.black.opacity(0.5)))

                        Spacer()

                        // 해상도 배지
                        if project.targetResolution != .original {
                            Text(project.targetResolution.rawValue)
                                .font(DiveTypography.Phone.unitText)
                                .foregroundColor(.white)
                                .padding(.horizontal, DiveSpacing.xs)
                                .padding(.vertical, DiveSpacing.xxs)
                                .background(Capsule().fill(.black.opacity(0.5)))
                        }
                    }
                    .padding(DiveSpacing.xs)
                }

                // 완료 배지
                if project.editedVideoURL != nil {
                    VStack {
                        HStack {
                            Spacer()
                            // v2 폴리시: 형제 duration/해상도 캡슐과 동일한 black scrim backing —
                            //   밝은 썸네일 위에서도 emerald 체크가 사라지지 않도록
                            Image(systemName: "checkmark.circle.fill")
                                .font(DiveTypography.Phone.label)
                                .foregroundColor(DiveColors.statEmerald)
                                .padding(DiveSpacing.xxs)
                                .background(Circle().fill(.black.opacity(0.5)))
                                .padding(DiveSpacing.xs)
                        }
                        Spacer()
                    }
                }
            }
            .frame(height: 140)

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(project.createdDate.formatted(date: .abbreviated, time: .omitted))
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)

                HStack(spacing: DiveSpacing.xs) {
                    statusBadge(project.processingStatus)
                }
            }
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    private func statusBadge(_ status: VideoProcessingStatus) -> some View {
        Group {
            switch status {
            case .completed:
                HStack(spacing: DiveSpacing.xxs) {
                    Image(systemName: "checkmark")
                        .font(DiveTypography.Phone.microLabel)
                        .imageScale(.small)
                    Text("video.status.exported".localized)
                        .font(DiveTypography.Phone.microLabel)
                }
                .foregroundColor(DiveColors.statEmerald)
            case .processing, .exporting:
                HStack(spacing: DiveSpacing.xxs) {
                    ProgressView().controlSize(.mini)
                    Text("video.status.processing".localized)
                        .font(DiveTypography.Phone.microLabel)
                }
                .foregroundColor(DiveColors.statAmber)
            case .failed:
                HStack(spacing: DiveSpacing.xxs) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(DiveTypography.Phone.microLabel)
                        .imageScale(.small)
                    Text("video.status.failed".localized)
                        .font(DiveTypography.Phone.microLabel)
                }
                // v1.1.5: 실패는 사용자가 가장 놓치면 안 되는 신호 — 불투명도 desaturation 대신 full-strength 시맨틱 red
                .foregroundColor(DiveColors.statRose)
            default:
                EmptyView()
            }
        }
    }

    // MARK: - Import Logic

    private func importImages(_ images: [UIImage], failedLoads: Int = 0) {
        // v1.1.2 (2026-06): 최대 10장 saveOriginal(JPEG 인코딩+썸네일+디스크 쓰기)을 메인 스레드에서
        // 동기 실행하면 UI가 멈춤. nonisolated PhotoStorageManager I/O를 백그라운드로 옮기고,
        // @Published 상태(addPhotoProject)는 MainActor로 복귀해서만 변경 — importVideo와 동일 패턴.
        let vm = viewModel
        let imagesToImport = images
        Task.detached(priority: .userInitiated) {
            var failedCount = failedLoads   // 피커에서 못 불러온 장수부터 시작
            // 배열 순서대로 처리하며 성공분만 순차 addPhotoProject → 기존 동기 루프와 최종 정렬 동일.
            for image in imagesToImport {
                let projectID = UUID()
                // v2.0.1 (감사 3라운드): 반복마다 오토릴리스 풀로 감싼다. saveOriginal은 jpegData(0.95)와
                //   썸네일 렌더를 돌려 그 장의 CGImage 디코드를 **강제**하고, 만들어진 비트맵이 풀에 남는다.
                //   이 파일에는 autoreleasepool이 한 곳도 없었는데 같은 서브시스템의 BatchProcessor·
                //   PhotoEditorViewModel·AIUpscaler·WatermarkRenderer는 전부 감싼다. 회수 지점이 없으면
                //   24 MP는 장당 약 96 MB, 48 MP는 약 190 MB가 루프가 끝날 때까지 쌓여 저메모리 기기에서
                //   jetsam으로 끝난다(그러면 새 임포트 실패 알럿조차 뜨지 못한다).
                let saved = autoreleasepool(invoking: {
                    PhotoStorageManager.shared.saveOriginal(image: image, id: projectID)
                })
                guard let filename = saved else {
                    failedCount += 1   // v2.0 (감사): 조용히 버리지 않고 세어 두었다가 사용자에게 알린다.
                    continue
                }
                let project = PhotoProject(
                    id: projectID,
                    originalImageID: filename,
                    thumbnailID: "\(projectID.uuidString)_thumb.jpg"
                )
                await MainActor.run {
                    vm.addPhotoProject(project)
                }
            }
            if failedCount > 0 {
                let n = failedCount
                await MainActor.run {
                    importFailureMessage = String(format: "studio.import_failed_photos".localized, n)
                }
            }
        }
    }

    private func importVideo(_ url: URL) {
        let projectID = UUID()
        guard let filename = VideoStorageManager.shared.saveOriginalVideo(from: url, id: projectID) else {
            try? FileManager.default.removeItem(at: url)   // 저장 실패 시에도 임시본(멀티-GB) 정리 — 누수 방지
            // v2.0 (감사): 조용히 return하지 않는다 — 사용자는 실패를 알 방법이 없었다.
            isImportingVideo = false
            importFailureMessage = "studio.import_failed_video".localized
            return
        }

        // 영상 메타데이터를 백그라운드에서 로드 (메인 스레드 블록 방지)
        let vm = viewModel
        Task.detached(priority: .userInitiated) {
            // 가져온 임시본은 saveOriginalVideo로 영구 복사 완료 + 여기서 duration/썸네일까지 읽고 나면
            // 더 이상 불필요 — temp에 방치하면 멀티-GB 클립이 디스크를 이중 점유(MED). 읽은 뒤 삭제.
            defer { try? FileManager.default.removeItem(at: url) }
            let asset = AVURLAsset(url: url)
            let durationCMTime = try? await asset.load(.duration)
            let duration = durationCMTime.map { CMTimeGetSeconds($0) } ?? 0

            // 썸네일 생성 (I/O 작업)
            let thumbID = await VideoStorageManager.shared.generateThumbnail(from: url, id: projectID)

            let project = VideoProject(
                id: projectID,
                originalVideoURL: filename,
                thumbnailID: thumbID,
                durationSeconds: duration.isFinite ? duration : 0
            )
            await MainActor.run {
                vm.addVideoProject(project)
                isImportingVideo = false
            }
        }
    }

    // MARK: - Importing Row (v2.1)

    private var importingVideoRow: some View {
        HStack(spacing: DiveSpacing.sm) {
            ProgressView()
                .tint(DiveColors.statCyan)
                .controlSize(.small)
            Text("studio.importing_video".localized)
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(DiveSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Wiggle Effect (v4.0.4 — Edit 모드 시각 피드백)
// Apple Photos 스타일의 미세한 흔들림 애니메이션 — 편집 가능 상태임을 명확히 시각화
private struct WiggleEffect: ViewModifier {
    let active: Bool
    @State private var rotation: Double = 0

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(active ? rotation : 0))
            .onAppear {
                if active { startWiggle() }
            }
            .onChange(of: active) { _, newValue in
                if newValue {
                    startWiggle()
                } else {
                    rotation = 0
                }
            }
    }

    private func startWiggle() {
        // 셀마다 진폭·주기·시작 위상을 살짝 흩뜨려(per-item jitter) 그리드가 한 판처럼 동조 기울지 않게 —
        //   Apple Photos의 유기적 흔들림 톤. (deterministic seed 불필요한 순수 시각 효과)
        let amplitude = Double.random(in: 0.5...0.9)
        let duration = Double.random(in: 0.11...0.14)
        let phaseDelay = Double.random(in: 0...0.12)
        withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true).delay(phaseDelay)) {
            rotation = amplitude
        }
    }
}

// MARK: - 비동기 썸네일 (v1.2 — 2026-06 audit P2)
//
// 그리드 셀이 View body에서 Data(contentsOf:)+UIImage 디코딩을 동기 실행해 사진/영상이
// 많아지면 스크롤이 끊기던 문제. NSCache 메모리 캐시 + 백그라운드 로드로 교체 —
// 호출부가 styled content 클로저를 그대로 유지하므로 레이아웃/디자인은 불변.
// cacheKey에 modifiedDate 등 변경 추적값을 포함해 편집 후 stale 썸네일 자동 무효화.

private enum StudioThumbnailCache {
    nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 200   // 300px 썸네일 기준 충분 + 메모리 압력 시 NSCache가 자동 축출
        return c
    }()
}

private struct AsyncStudioThumbnail<Content: View>: View {
    let cacheKey: String
    let load: @Sendable () -> UIImage?
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var image: UIImage?

    var body: some View {
        content(image)
            .task(id: cacheKey) {
                if let cached = StudioThumbnailCache.cache.object(forKey: cacheKey as NSString) {
                    image = cached
                    return
                }
                let loader = load
                let loaded = await Task.detached(priority: .userInitiated) { loader() }.value
                if let loaded {
                    StudioThumbnailCache.cache.setObject(loaded, forKey: cacheKey as NSString)
                }
                image = loaded
            }
    }
}

#Preview {
    StudioTabView(viewModel: iPhoneDiveViewModel())
}
#endif
