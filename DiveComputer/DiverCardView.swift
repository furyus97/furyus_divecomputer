//
//  DiverCardView.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane F): Me → 다이버 카드. 다이브숍 카운터에서 보여 주는 화면이다 — 카드 한 장(가로 신용카드 비율),
//  그 아래 로그에서 계산한 다이브 이력, 카드 앞/뒤 사진(선택). 공유는 사용자가 누를 때만, 사진은 켤 때만 들어간다.
//  2.2 wave1(오너 결정 2026-09-27 §10): 공유 이미지의 자격증 번호도 **기본으로 빠진다** — 켜면 들어가고 마지막 선택을 기억한다.
//  카드 사진은 기기 백업에 포함되고(축소·재압축본), 화면을 열 때 초판 저장본을 정비한다(DiverCardPhotoStore.maintainStoredPhotos).
//
//  토큰만 쓴다(DiveColors · DiveTypography · DiveSpacing) — 토큰 기반 리디자인이 뒤따른다.
//

#if os(iOS)

import SwiftUI
import PhotosUI

// MARK: - Edit model (pure)

/// 편집 시트가 돌려주는 값. 적용 규칙은 `apply` 하나다(DiverCardTests).
struct DiverCardEdit: Equatable {
    var name: String
    var agency: String
    var level: String
    var certNumber: String
    var certDate: Date?

    init(profile: UserProfile) {
        name = profile.diverName
        agency = profile.certAgency
        level = profile.certLevel
        certNumber = profile.certNumber
        certDate = profile.certDate
    }

    /// 최신 저장 프로필에 편집을 얹는다 — 이 화면이 다루지 않는 필드(응급·보험·혈액형·의료메모·updatedAt)는 그대로.
    /// `cloudFieldsChanged`: 이름·단체·등급(iCloud 프로필 필드)이 바뀌었는가. 바뀌었을 때만 updatedAt을 올리고 동기화한다 —
    /// 번호·날짜는 이 기기 전용이라 올릴 것이 없고, 공연히 올리면 다른 기기의 더 최신 프로필 채택을 막을 수 있다.
    static func apply(_ edit: DiverCardEdit, to latest: UserProfile) -> (profile: UserProfile, cloudFieldsChanged: Bool) {
        var out = latest
        let name = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = edit.certNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = latest.diverName != name || latest.certAgency != edit.agency || latest.certLevel != edit.level
        out.diverName = name
        out.certAgency = edit.agency
        out.certLevel = edit.level
        out.certNumber = number
        out.certDate = edit.certDate
        return (out, changed)
    }
}

/// 편집 시트의 선택지 — ProfileSettingsView 피커와 같은 저장값(tag). 목록에 없는 기존 값(예전 빌드·자유 문자열)은
/// 시트가 그 값을 선택지로 하나 더 보여 준다(선택이 비어 보이지 않게).
enum DiverCardEditorOptions {
    static let agencyTags = ["PADI", "SSI", "NAUI", "SDI/TDI", "CMAS"]
    static let levelTags = ["Open Water", "Advanced Open Water", "Rescue Diver", "Divemaster", "Instructor"]
}

// MARK: - Card face

/// 카드 한 장 — ID-1 비율(85.60 × 53.98 mm). 데이터만 받는다(공유 이미지·전체 화면·목록이 같은 뷰를 쓴다).
struct DiverCardFace: View {
    static let aspectRatio: CGFloat = 85.60 / 53.98

    let name: String
    let certification: String?
    let certNumber: String?
    let certDate: String?
    /// nil이면 이니셜(또는 사람 아이콘).
    let avatar: UIImage?
    /// 자격증 번호 칸을 그리는가 — 공유 이미지에서 번호를 뺄 때(기본) 칸 자체를 그리지 않는다.
    /// '—'를 그리면 번호가 없는 다이버처럼 읽힌다. 화면·전체 화면 카드는 기본값(그린다) 그대로.
    var showsCertNumber: Bool = true

    var body: some View {
        HStack(spacing: 0) {
            // Depth Rail 시그니처 — 로그북 행의 레일과 같은 액센트 한 줄.
            Rectangle()
                .fill(DiveColors.statCyan)
                .frame(width: DiveSpacing.xs)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "water.waves")
                        .foregroundColor(DiveColors.statCyan)
                    Text("diver_card.title".localized)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .font(DiveTypography.Phone.label)

                Spacer(minLength: DiveSpacing.sm)

                HStack(alignment: .center, spacing: DiveSpacing.md) {
                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text(name.isEmpty ? "diver_card.no_name".localized : name)
                            .font(DiveTypography.Phone.screenTitle)
                            .foregroundColor(name.isEmpty ? DiveColors.iphoneLabelTertiary : DiveColors.iphoneLabelPrimary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                        Text(certification ?? "diver_card.no_cert".localized)
                            .font(DiveTypography.Phone.body.weight(.semibold))
                            .foregroundColor(certification == nil ? DiveColors.iphoneLabelTertiary : DiveColors.statCyan)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    avatarView
                }

                Spacer(minLength: DiveSpacing.sm)

                HStack(alignment: .top, spacing: DiveSpacing.xl) {
                    if showsCertNumber {
                        field(label: "diver_card.cert_number".localized, value: certNumber)
                    }
                    field(label: "diver_card.cert_date".localized, value: certDate)
                    Spacer(minLength: 0)
                }
            }
            .padding(DiveSpacing.lg)
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .background(DiveColors.iphoneHeroSurface)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private func field(label: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
            Text(label)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value ?? "—")
                .font(DiveTypography.Phone.body.weight(.semibold))
                .monospacedDigit()
                .foregroundColor(value == nil ? DiveColors.iphoneLabelTertiary : DiveColors.iphoneLabelPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    @ViewBuilder
    private var avatarView: some View {
        let size = DiveSpacing.xxxl * 2   // 64pt — Me 탭 아이덴티티 아바타와 같은 크기
        if let avatar {
            Image(uiImage: avatar)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
        } else {
            ZStack {
                Circle().fill(DiveColors.statCyan.opacity(0.16))
                if name.isEmpty {
                    Image(systemName: "person.fill")
                        .font(DiveTypography.Phone.primaryValue)
                        .foregroundColor(DiveColors.statCyan)
                } else {
                    Text(DiverCardText.initials(name))
                        .font(DiveTypography.Phone.primaryValue)
                        .foregroundColor(DiveColors.statCyan)
                }
            }
            .frame(width: size, height: size)
        }
    }

    private var accessibilityText: String {
        var parts = ["diver_card.title".localized]
        parts.append(name.isEmpty ? "diver_card.no_name".localized : name)
        parts.append(certification ?? "diver_card.no_cert".localized)
        if showsCertNumber, let certNumber { parts.append("diver_card.cert_number".localized + " " + certNumber) }
        if let certDate { parts.append("diver_card.cert_date".localized + " " + certDate) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Screen

struct DiverCardView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    @State private var profile = UserProfile.load()
    @State private var avatar: UIImage? = nil
    @State private var photos: [DiverCardPhotoSide: UIImage] = [:]
    @State private var frontItem: PhotosPickerItem? = nil
    @State private var backItem: PhotosPickerItem? = nil
    @State private var showEditor = false
    @State private var showShare = false
    @State private var presentingCard = false
    @State private var viewingPhoto: DiverCardPhotoSide? = nil
    @State private var confirmRemove: DiverCardPhotoSide? = nil
    @State private var photoSaveFailed = false
    @State private var photoRemoveFailed = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var stats: DiverHistoryStats { DiverHistoryStats.compute(viewModel.logs) }

    var body: some View {
        let stats = self.stats
        List {
            Section {
                VStack(spacing: DiveSpacing.md) {
                    cardFace(includeAvatar: true)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .onTapGesture { presentingCard = true }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(Text("diver_card.present".localized))
                    Button {
                        presentingCard = true
                    } label: {
                        Label("diver_card.present".localized, systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(DiveColors.accentProminent)
                    }
                    .buttonStyle(.borderless)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: DiveSpacing.sm, leading: 0, bottom: DiveSpacing.sm, trailing: 0))
                .listRowSeparator(.hidden)
            }

            historySection(stats)

            if stats.hasFreedivePB || stats.freediveSessionCount > 0 {
                freedivingSection(stats)
            }

            photosSection

            Section {
                EmptyView()
            } footer: {
                Text("diver_card.history_disclaimer".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("diver_card.title".localized))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("button.edit".localized) { showEditor = true }
                    .foregroundColor(DiveColors.accentProminent)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(DiveColors.accentProminent)
                }
                .accessibilityLabel(Text("diver_card.share".localized))
            }
        }
        .task { await reload() }
        .sheet(isPresented: $showEditor) {
            DiverCardEditor(edit: DiverCardEdit(profile: UserProfile.load())) { edit in
                saveEdit(edit)
            }
        }
        .sheet(isPresented: $showShare) {
            DiverCardShareSheet(profile: profile, stats: stats, depthUnit: viewModel.settings.depthUnit,
                                avatar: avatar, photos: photos)
        }
        .fullScreenCover(isPresented: $presentingCard) {
            DiverCardPresentation(card: cardFace(includeAvatar: true))
        }
        .fullScreenCover(item: $viewingPhoto) { side in
            DiverCardPhotoViewer(image: photos[side], title: side.labelKey.localized)
        }
        .onChange(of: frontItem) { _, item in importPhoto(item, side: .front) }
        .onChange(of: backItem) { _, item in importPhoto(item, side: .back) }
        .confirmationDialog("diver_card.photo_remove".localized,
                            isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible) {
            Button("diver_card.photo_remove".localized, role: .destructive) {
                if let side = confirmRemove {
                    // 지워졌을 때만 화면에서 뺀다 — 실패를 삼키면 화면에서만 사라지고 파일은 남는다(리뷰 F3).
                    do {
                        try DiverCardPhotoStore.delete(side)
                        photos[side] = nil
                    } catch {
                        photoRemoveFailed = true
                    }
                    // 지워졌을 때만 iCloud 자산도 지운다(게이트가 꺼져 있으면 아무것도 하지 않는다).
                    if photos[side] == nil { viewModel.deleteDiverCardPhotoFromCloud(side) }
                }
                confirmRemove = nil
            }
            Button("common.cancel".localized, role: .cancel) { confirmRemove = nil }
        }
        .alert("diver_card.photo_save_failed_title".localized, isPresented: $photoSaveFailed) {
            Button("common.ok".localized, role: .cancel) {}
        } message: {
            Text("diver_card.photo_save_failed".localized)
        }
        .alert("diver_card.photo_remove_failed_title".localized, isPresented: $photoRemoveFailed) {
            Button("common.ok".localized, role: .cancel) {}
        } message: {
            Text("diver_card.photo_remove_failed".localized)
        }
    }

    // MARK: Card

    private func cardFace(includeAvatar: Bool) -> DiverCardFace {
        DiverCardFace(name: profile.diverName,
                      certification: DiverCardText.certification(agency: profile.certAgency, storedLevel: profile.certLevel),
                      certNumber: DiverCardText.certNumber(profile.certNumber),
                      certDate: DiverCardText.certDate(profile.certDate),
                      avatar: includeAvatar ? avatar : nil)
    }

    // MARK: History

    private func historySection(_ stats: DiverHistoryStats) -> some View {
        let unit = viewModel.settings.depthUnit
        return Section {
            if stats.hasAnyDive {
                statRow("diver_card.stat.scuba_dives".localized, value: "\(stats.scubaDiveCount)")
                statRow("diver_card.stat.bottom_time".localized, value: DiverCardText.bottomTime(stats.scubaBottomTime))
                statRow("diver_card.stat.deepest".localized,
                        value: stats.deepestScubaM.map { UnitConversion.formatDepth($0, unit: unit) } ?? "—")
                statRow("diver_card.stat.last_dive".localized,
                        value: stats.lastDiveText ?? "—")
            } else {
                Text("diver_card.no_dives".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .listRowBackground(DiveColors.iphoneCard)
            }
        } header: {
            sectionHeader("diver_card.history_section".localized)
        }
    }

    private func freedivingSection(_ stats: DiverHistoryStats) -> some View {
        let unit = viewModel.settings.depthUnit
        return Section {
            statRow("diver_card.stat.freedive_sessions".localized, value: "\(stats.freediveSessionCount)")
            if let depth = stats.freediveDeepestM {
                statRow("diver_card.pb.depth".localized, value: UnitConversion.formatDepth(depth, unit: unit))
            }
            if let hold = stats.freediveLongestStaticSec {
                statRow("diver_card.pb.static".localized, value: DiverCardText.hold(hold))
            }
            if let distance = stats.freediveLongestDistance, let symbol = stats.freediveLongestDistanceUnit {
                statRow("diver_card.pb.distance".localized, value: "\(distance) \(symbol)")
            }
        } header: {
            sectionHeader("diver_card.freedive_section".localized)
        }
    }

    /// 라벨 왼쪽 · 값 오른쪽. 접근성 크기에서는 값이 라벨 아래로 내려간다(잘리지 않게).
    private func statRow(_ label: String, value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(label)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text(value)
                        .font(DiveTypography.Phone.body.weight(.semibold))
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .monospacedDigit()
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.sm) {
                    Text(label)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Spacer(minLength: DiveSpacing.sm)
                    Text(value)
                        .font(DiveTypography.Phone.body.weight(.semibold))
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .listRowBackground(DiveColors.iphoneCard)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .textCase(nil)
    }

    // MARK: Photos

    private var photosSection: some View {
        Section {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: DiveSpacing.lg) {
                        photoColumn(.front)
                        photoColumn(.back)
                    }
                } else {
                    HStack(alignment: .top, spacing: DiveSpacing.md) {
                        photoColumn(.front)
                        photoColumn(.back)
                    }
                }
            }
            .padding(.vertical, DiveSpacing.xs)
            .listRowBackground(DiveColors.iphoneCard)
        } header: {
            sectionHeader("diver_card.photos_section".localized)
        } footer: {
            // 백업 포함(오너 결정 §10). iCloud 자산 동기화가 배포되면(게이트) 그 사실을 말하는 문구로 바뀐다.
            Text(DiverCardCloudSync.recordTypeDeployed ? "diver_card.photos_cloud_note".localized
                                                       : "diver_card.photos_local_note".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
    }

    private func pickerBinding(_ side: DiverCardPhotoSide) -> Binding<PhotosPickerItem?> {
        side == .front ? $frontItem : $backItem
    }

    private func photoColumn(_ side: DiverCardPhotoSide) -> some View {
        VStack(spacing: DiveSpacing.sm) {
            if let image = photos[side] {
                Button {
                    viewingPhoto = side
                } label: {
                    DiverCardPhotoTile(image: image)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(side.labelKey.localized))
                .accessibilityHint(Text("diver_card.photo_view".localized))
            } else {
                PhotosPicker(selection: pickerBinding(side), matching: .images, photoLibrary: .shared()) {
                    // 버튼 라벨은 이상적 크기로 그려진다 — 폭을 채우려면 비율을 가진 빈 바탕 위에 내용을 얹는다.
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                        .fill(DiveColors.iphoneMuted)
                        .aspectRatio(DiverCardFace.aspectRatio, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            VStack(spacing: DiveSpacing.xs) {
                                Image(systemName: "plus.viewfinder")
                                    .font(DiveTypography.Phone.primaryValue)
                                    .foregroundColor(DiveColors.statCyan)
                                Text("diver_card.photo_add".localized)
                                    .font(DiveTypography.Phone.caption)
                                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                                    .multilineTextAlignment(.center)
                                    .minimumScaleFactor(0.7)
                            }
                            .padding(DiveSpacing.xs)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                                .strokeBorder(DiveColors.iphoneCardBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("\(side.labelKey.localized), \("diver_card.photo_add".localized)"))
            }
            Text(side.labelKey.localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .accessibilityHidden(true)
            if photos[side] != nil {
                HStack(spacing: DiveSpacing.md) {
                    PhotosPicker(selection: pickerBinding(side), matching: .images, photoLibrary: .shared()) {
                        Text("diver_card.photo_replace".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.accentProminent)
                    }
                    .buttonStyle(.borderless)
                    Button {
                        confirmRemove = side
                    } label: {
                        Text("diver_card.photo_remove_short".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.statRose)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func importPhoto(_ item: PhotosPickerItem?, side: DiverCardPhotoSide) {
        guard let item else { return }
        Task {
            defer {
                if side == .front { frontItem = nil } else { backItem = nil }
            }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                photoSaveFailed = true
                return
            }
            // 12 MP 디코드·축소·JPEG 인코딩은 메인 밖에서(아이폰 뷰모델 관례 — Task.detached).
            // 저장에 실패하면 그 면을 디스크에서 다시 읽는다 — 교체 중 실패는 이전 사진까지 지웠을 수 있고(save의 정리),
            // 화면이 디스크와 다른 사진을 계속 보여 주면 안 된다.
            let outcome: (saved: UIImage?, onDisk: UIImage?) = await Task.detached(priority: .userInitiated) {
                () -> (saved: UIImage?, onDisk: UIImage?) in
                if let image = UIImage(data: data),
                   let jpeg = DiverCardPhotoStore.preparedJPEG(from: image),
                   (try? DiverCardPhotoStore.save(jpeg, side: side)) != nil {
                    return (UIImage(data: jpeg), nil)
                }
                return (nil, DiverCardPhotoStore.load(side).flatMap(UIImage.init(data:)))
            }.value
            if let saved = outcome.saved {
                photos[side] = saved
                viewModel.syncDiverCardPhotoToCloud(side)
            } else {
                photos[side] = outcome.onDisk
                photoSaveFailed = true
            }
        }
    }

    // MARK: Load / save

    /// 화면을 열 때마다 — 프로필·사진을 다시 읽는다. 사진은 메인 밖에서: 먼저 정비(초판의 백업 제외 표시 정리 + 1800 px 저장본
    /// 재압축, 멱등)를 거친 뒤 읽는다. 그다음 iCloud와 맞춘다 — 로컬에 없는 면은 복원하고, 지운 면의 iCloud 사본은 지우고, 올린 적 없는
    /// 면은 올린다(DiverCardCloudSync 게이트가 꺼져 있거나 iCloud 백업이 꺼져 있으면 아무것도 안 함). 2.2 cloudon 리뷰: 사진이 두 면 다
    /// 있어도 부른다 — 게이트 전·백업 꺼짐·오프라인에 저장한 사진이 올라가는 곳이 여기다.
    private func reload() async {
        profile = UserProfile.load()
        avatar = UserProfile.loadProfilePhoto().flatMap(UIImage.init(data:))
        photos = await Self.loadPhotosAfterMaintenance()
        if await viewModel.reconcileDiverCardPhotosWithCloud() {
            photos = await Self.loadPhotosAfterMaintenance()
        }
    }

    private static func loadPhotosAfterMaintenance() async -> [DiverCardPhotoSide: UIImage] {
        await Task.detached(priority: .userInitiated) { () -> [DiverCardPhotoSide: UIImage] in
            DiverCardPhotoStore.maintainStoredPhotos()
            var loaded: [DiverCardPhotoSide: UIImage] = [:]
            for side in DiverCardPhotoSide.allCases {
                if let data = DiverCardPhotoStore.load(side), let image = UIImage(data: data) { loaded[side] = image }
            }
            return loaded
        }.value
    }

    private func saveEdit(_ edit: DiverCardEdit) {
        let result = DiverCardEdit.apply(edit, to: UserProfile.load())
        result.profile.save(bumpTimestamp: result.cloudFieldsChanged)
        profile = UserProfile.load()
        if result.cloudFieldsChanged {
            viewModel.syncProfileToCloud()
        }
    }
}

/// 카드 사진 한 장 — 카드 비율의 칸을 채우고(잘라 맞춤) 둥근 모서리로 자른다.
struct DiverCardPhotoTile: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .aspectRatio(DiverCardFace.aspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - Editor

struct DiverCardEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var edit: DiverCardEdit
    @State private var hasDate: Bool
    @State private var date: Date
    let onSave: (DiverCardEdit) -> Void

    init(edit: DiverCardEdit, onSave: @escaping (DiverCardEdit) -> Void) {
        _edit = State(initialValue: edit)
        _hasDate = State(initialValue: edit.certDate != nil)
        // 저장값(그날 12:00 UTC) → 현지 날짜. 그대로 넣으면 UTC−10에서는 전날이 선택된다(리뷰 F1).
        _date = State(initialValue: edit.certDate.map { DiverCertDate.pickerValue(fromStored: $0) } ?? Date())
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("settings.profile_name_placeholder".localized, text: $edit.name)
                        .font(DiveTypography.Phone.body)
                        .textContentType(.name)
                } header: {
                    Text("settings.profile_name".localized)
                }

                Section {
                    Picker("settings.profile_cert_agency".localized, selection: $edit.agency) {
                        Text("cert.none".localized).tag("")
                        ForEach(agencyOptions, id: \.self) { tag in Text(tag).tag(tag) }
                    }
                    Picker("settings.profile_cert_level".localized, selection: $edit.level) {
                        Text("cert.none".localized).tag("")
                        ForEach(levelOptions, id: \.self) { tag in
                            Text(UserProfile.certLevelDisplayName(forStoredTag: tag)).tag(tag)
                        }
                    }
                    TextField("diver_card.field.cert_number".localized, text: $edit.certNumber)
                        .font(DiveTypography.Phone.body)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Toggle("diver_card.field.cert_date".localized, isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker("diver_card.cert_date".localized, selection: $date,
                                   in: ...Date(), displayedComponents: .date)
                    }
                } header: {
                    Text("settings.profile_certification".localized)
                } footer: {
                    Text("diver_card.fields_local_note".localized)
                }
            }
            .tint(DiveColors.accentProminent)
            .navigationTitle(Text("diver_card.edit_title".localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("button.save".localized) {
                        var out = edit
                        // 고른 현지 날짜 → 그날 12:00 UTC(달력 날짜). 시각을 그대로 저장하면 시간대를 건너 하루가 움직인다.
                        out.certDate = hasDate ? DiverCertDate.storedValue(fromPicked: date) : nil
                        onSave(out)
                        dismiss()
                    }
                }
            }
        }
    }

    private var agencyOptions: [String] {
        var tags = DiverCardEditorOptions.agencyTags
        if !edit.agency.isEmpty && !tags.contains(edit.agency) { tags.append(edit.agency) }
        return tags
    }

    private var levelOptions: [String] {
        var tags = DiverCardEditorOptions.levelTags
        if !edit.level.isEmpty && !tags.contains(edit.level) { tags.append(edit.level) }
        return tags
    }
}

// MARK: - Present (full screen)

/// 카운터에서 보여 주는 전체 화면 — 세로로 들고 있어도 카드를 90° 돌려 화면 긴 변에 맞춘다.
struct DiverCardPresentation: View {
    let card: DiverCardFace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            DiveColors.iphoneBg.ignoresSafeArea()
            GeometryReader { geo in
                let portrait = geo.size.height > geo.size.width
                let long = portrait ? geo.size.height : geo.size.width
                let short = portrait ? geo.size.width : geo.size.height
                let inset = DiveSpacing.xxxl
                let width = max(0, min(long - inset * 2, (short - inset * 2) * DiverCardFace.aspectRatio))
                card
                    .environment(\.dynamicTypeSize, .accessibility1)
                    .frame(width: width, height: width / DiverCardFace.aspectRatio)
                    .rotationEffect(portrait ? .degrees(90) : .zero)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            Button("button.done".localized) { dismiss() }
                .font(DiveTypography.Phone.cardTitle)
                .foregroundColor(DiveColors.accentProminent)
                .padding(DiveSpacing.lg)
        }
    }
}

/// 카드 사진 한 장 전체 화면.
struct DiverCardPhotoViewer: View {
    let image: UIImage?
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                DiveColors.iphoneBg.ignoresSafeArea()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(DiveSpacing.lg)
                        .accessibilityLabel(Text(title))
                }
            }
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("button.done".localized) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Share

/// 공유 이미지의 내용 — 카드 + 이력 요약, 사진은 `includePhotos`일 때만(프로필 사진·카드 사진 모두).
struct DiverCardShareImage: View {
    let profile: UserProfile
    let stats: DiverHistoryStats
    let depthUnit: DepthUnit
    let includePhotos: Bool
    /// 자격증 번호 — 기본 꺼짐(DiverCardSharePreferences). 꺼져 있으면 번호 칸 자체가 없다.
    let includeCertNumber: Bool
    let avatar: UIImage?
    let photos: [DiverCardPhotoSide: UIImage]

    static let width: CGFloat = 390

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            DiverCardFace(name: profile.diverName,
                          certification: DiverCardText.certification(agency: profile.certAgency, storedLevel: profile.certLevel),
                          certNumber: DiverCardSharePreferences.sharedCertNumber(profile.certNumber, include: includeCertNumber),
                          certDate: DiverCardText.certDate(profile.certDate),
                          avatar: includePhotos ? avatar : nil,
                          showsCertNumber: includeCertNumber)
            if stats.hasAnyDive {
                VStack(spacing: DiveSpacing.sm) {
                    row("diver_card.stat.scuba_dives".localized, "\(stats.scubaDiveCount)")
                    row("diver_card.stat.bottom_time".localized, DiverCardText.bottomTime(stats.scubaBottomTime))
                    row("diver_card.stat.deepest".localized,
                        stats.deepestScubaM.map { UnitConversion.formatDepth($0, unit: depthUnit) } ?? "—")
                    row("diver_card.stat.last_dive".localized,
                        stats.lastDiveText ?? "—")
                }
                .premiumCard(.medium)
            }
            if includePhotos, !photos.isEmpty {
                HStack(spacing: DiveSpacing.md) {
                    ForEach(DiverCardPhotoSide.allCases) { side in
                        if let image = photos[side] {
                            DiverCardPhotoTile(image: image)
                        }
                    }
                }
            }
            Text("diver_card.history_disclaimer".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DiveSpacing.xl)
        .frame(width: Self.width)
        .background(DiveColors.iphoneBg)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Spacer(minLength: DiveSpacing.sm)
            Text(value)
                .font(DiveTypography.Phone.body.weight(.semibold))
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .monospacedDigit()
        }
    }
}

struct DiverCardShareSheet: View {
    let profile: UserProfile
    let stats: DiverHistoryStats
    let depthUnit: DepthUnit
    let avatar: UIImage?
    let photos: [DiverCardPhotoSide: UIImage]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    /// 사진은 기본으로 빠진다 — 켤 때만 들어간다.
    @State private var includePhotos = false
    /// 자격증 번호도 기본으로 빠진다 — 켜면 들어가고, 마지막 선택을 기억한다(오너 결정 2026-09-27 §10, 이 기기 UserDefaults).
    @AppStorage(DiverCardSharePreferences.includeCertNumberKey)
    private var includeCertNumber = DiverCardSharePreferences.includeCertNumberDefault
    @State private var rendered: UIImage? = nil

    private var hasAnyPhoto: Bool { avatar != nil || !photos.isEmpty }
    /// 번호가 없으면 스위치를 그리지 않는다(켜도 넣을 것이 없다).
    private var hasCertNumber: Bool { DiverCardText.certNumber(profile.certNumber) != nil }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Group {
                        if let rendered {
                            Image(uiImage: rendered)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
                                .accessibilityLabel(Text("diver_card.title".localized))
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if hasCertNumber {
                    Section {
                        Toggle("diver_card.share_include_cert_number".localized, isOn: $includeCertNumber)
                            .tint(DiveColors.accentProminent)
                            .listRowBackground(DiveColors.iphoneCard)
                    } footer: {
                        Text("diver_card.share_include_cert_number_desc".localized)
                    }
                }
                if hasAnyPhoto {
                    Section {
                        Toggle("diver_card.share_include_photos".localized, isOn: $includePhotos)
                            .tint(DiveColors.accentProminent)
                            .listRowBackground(DiveColors.iphoneCard)
                    } footer: {
                        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                            Text("diver_card.share_include_photos_desc".localized)
                            // 번호 스위치는 카드 면의 번호 칸만 뺀다 — 실물 카드 사진에 인쇄된 번호는 사진과 함께 나간다.
                            if DiverCardSharePreferences.cardPhotosMayShowCertNumber(
                                includePhotos: includePhotos, hasCardPhotos: !photos.isEmpty,
                                includesCertNumber: includeCertNumber && hasCertNumber) {
                                Text("diver_card.share_photos_show_cert_number".localized)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    if let rendered {
                        let image = Image(uiImage: rendered)
                        ShareLink(item: image,
                                  preview: SharePreview("diver_card.title".localized, image: image)) {
                            Label("share.share".localized, systemImage: "square.and.arrow.up")
                                .font(DiveTypography.Phone.cardTitle)
                                .foregroundColor(DiveColors.accentProminent)
                                .frame(maxWidth: .infinity)
                        }
                        .listRowBackground(DiveColors.iphoneCard)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("diver_card.share".localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                }
            }
            .onAppear(perform: render)
            .onChange(of: includePhotos) { _, _ in render() }
            .onChange(of: includeCertNumber) { _, _ in render() }
        }
    }

    private func render() {
        let content = DiverCardShareImage(profile: profile, stats: stats, depthUnit: depthUnit,
                                          includePhotos: includePhotos,
                                          includeCertNumber: includeCertNumber && hasCertNumber,
                                          avatar: avatar, photos: photos)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        rendered = renderer.uiImage
    }
}

#endif
