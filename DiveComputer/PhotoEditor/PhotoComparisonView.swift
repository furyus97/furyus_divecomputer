//
//  PhotoComparisonView.swift
//  DiveComputer
//
//  DiveCore Studio — Before/After 비교 뷰
//  토글 방식 + 스와이프 스플릿 비교
//

#if os(iOS)

import SwiftUI

struct PhotoComparisonView: View {
    let originalImage: UIImage?
    let correctedImage: UIImage?
    @Binding var isPresented: Bool

    @State private var showOriginal = false
    @State private var splitPosition: CGFloat = 0.5  // 0.0~1.0

    var body: some View {
        NavigationStack {
            ZStack {
                DiveColors.iphoneBg.ignoresSafeArea()

                VStack(spacing: 0) {
                    // 비교 이미지 영역
                    GeometryReader { geo in
                        ZStack {
                            // 레터박스 여백을 중립 검정으로 — 에디터 프리뷰의 백킹 처리와 일치.
                            Color.black

                            // 보정 후 (전체 배경)
                            if let corrected = correctedImage {
                                Image(uiImage: corrected)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }

                            // 원본 (스플릿 마스크 적용)
                            if let original = originalImage {
                                Image(uiImage: original)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .mask(
                                        HStack(spacing: 0) {
                                            Rectangle()
                                                .frame(width: geo.size.width * splitPosition)
                                            Spacer(minLength: 0)
                                        }
                                    )
                            }

                            // 스플릿 라인
                            HStack(spacing: 0) {
                                Spacer()
                                    .frame(width: geo.size.width * splitPosition - 1)
                                Rectangle()
                                    .fill(.white)
                                    .frame(width: 2)
                                    .shadow(color: .black.opacity(0.5), radius: 2)
                                Spacer()
                            }

                            // 드래그 핸들
                            HStack(spacing: 0) {
                                Spacer()
                                    .frame(width: geo.size.width * splitPosition - 22)
                                Circle()
                                    .fill(.white)
                                    .frame(width: 44, height: 44)
                                    .shadow(color: .black.opacity(0.3), radius: 4)
                                    .overlay(
                                        HStack(spacing: DiveSpacing.xxs) {
                                            Image(systemName: "chevron.left")
                                                .font(DiveTypography.Phone.caption)
                                            Image(systemName: "chevron.right")
                                                .font(DiveTypography.Phone.caption)
                                        }
                                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                                    )
                                Spacer()
                            }

                            // 라벨
                            VStack {
                                HStack {
                                    Text("studio.before".localized)
                                        .font(DiveTypography.Phone.caption)
                                        .foregroundColor(.white)
                                        .padding(.horizontal, DiveSpacing.sm)
                                        .padding(.vertical, DiveSpacing.xs)
                                        .background(Capsule().fill(.black.opacity(0.5)))

                                    Spacer()

                                    Text("studio.after".localized)
                                        .font(DiveTypography.Phone.caption)
                                        .foregroundColor(.white)
                                        .padding(.horizontal, DiveSpacing.sm)
                                        .padding(.vertical, DiveSpacing.xs)
                                        .background(Capsule().fill(.black.opacity(0.5)))
                                }
                                .padding(.horizontal, DiveSpacing.lg)
                                .padding(.top, DiveSpacing.md)

                                Spacer()
                            }
                        }
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    // v1.1.6: geo.size.width==0(퇴화 레이아웃) 시 NaN → CoreAnimation 크래시 방지.
                                    guard geo.size.width > 0 else { return }
                                    splitPosition = min(max(value.location.x / geo.size.width, 0.05), 0.95)
                                }
                        )
                    }

                    // 하단 토글 버튼
                    HStack(spacing: DiveSpacing.xxl) {
                        let isBefore = splitPosition >= 0.9
                        let isAfter = splitPosition <= 0.1
                        let isSplit = !isBefore && !isAfter

                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                splitPosition = 0.95 // 거의 전체 원본
                            }
                        } label: {
                            VStack(spacing: DiveSpacing.xs) {
                                Image(systemName: "photo")
                                    .font(DiveTypography.Phone.primaryValue)
                                Text("photo.compare.before".localized)
                                    .font(DiveTypography.Phone.caption)
                            }
                            .foregroundColor(isBefore ? DiveColors.statCyan : DiveColors.iphoneLabelSecondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                splitPosition = 0.5 // 50/50
                            }
                        } label: {
                            VStack(spacing: DiveSpacing.xs) {
                                Image(systemName: "rectangle.split.2x1")
                                    .font(DiveTypography.Phone.primaryValue)
                                Text("photo.compare.split".localized)
                                    .font(DiveTypography.Phone.caption)
                            }
                            .foregroundColor(isSplit ? DiveColors.statCyan : DiveColors.iphoneLabelSecondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                splitPosition = 0.05 // 거의 전체 보정
                            }
                        } label: {
                            VStack(spacing: DiveSpacing.xs) {
                                Image(systemName: "wand.and.stars")
                                    .font(DiveTypography.Phone.primaryValue)
                                Text("photo.compare.after".localized)
                                    .font(DiveTypography.Phone.caption)
                            }
                            .foregroundColor(isAfter ? DiveColors.statCyan : DiveColors.iphoneLabelSecondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    .padding(.vertical, DiveSpacing.xl)
                    .frame(maxWidth: .infinity)
                    .background(DiveColors.iphoneBg)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("photo.compare.title".localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("photo.done".localized) {
                        isPresented = false
                    }
                    .foregroundColor(DiveColors.statCyan)
                }
            }
        }
    }
}
#endif
