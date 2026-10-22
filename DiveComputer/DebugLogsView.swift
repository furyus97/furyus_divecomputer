//
//  DebugLogsView.swift
//  DiveComputer
//
//  디버그 CSV 로그 목록 + 공유(Share Sheet) 기능
//  Watch에서 전송된 다이빙 센서 로그를 iPhone에서 확인/공유
//

import SwiftUI

struct DebugLogsView: View {

    @ObservedObject var logManager = DebugLogManager.shared

    @State private var showDeleteAllConfirm = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: DiveSpacing.xl) {

                // Header info
                headerSection

                if logManager.logFiles.isEmpty {
                    emptyState
                } else {
                    // Log file list
                    VStack(spacing: DiveSpacing.sm) {
                        ForEach(logManager.logFiles) { logFile in
                            logFileRow(logFile)
                        }
                    }

                    // Delete all button
                    deleteAllButton
                }
            }
            .padding(.horizontal, DiveSpacing.xxl)
            .padding(.bottom, DiveSpacing.xxxl)
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("debuglogs.nav_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            logManager.loadLogFiles()
        }
        .alert("debuglogs.delete_all_title".localized, isPresented: $showDeleteAllConfirm) {
            Button("debuglogs.delete_all_button".localized, role: .destructive) {
                logManager.deleteAllLogs()
            }
            Button("common.cancel".localized, role: .cancel) {}
        } message: {
            Text(String(format: "debuglogs.delete_all_confirm_format".localized, logManager.logFiles.count))
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(DiveColors.statCyan.opacity(0.10)) // Phase 1: 장식 그라디언트 → 단색 틴트
                        .frame(width: 40, height: 40)
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 18))
                        .foregroundColor(DiveColors.statCyan)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("debuglogs.section_title".localized)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text(String(format: "debuglogs.files_count_format".localized, logManager.logFiles.count, logManager.totalSizeFormatted))
                        .font(.system(size: 12))
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }

                Spacer()
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )

            // Explanation text
            Text("debuglogs.section_explanation".localized)
                .font(.system(size: 12))
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .lineSpacing(2)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: DiveSpacing.lg) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundColor(DiveColors.iphoneLabelTertiary.opacity(0.4))

            Text("debuglogs.empty_title".localized)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(DiveColors.iphoneLabelSecondary)

            Text("debuglogs.empty_subtitle".localized)
                .font(.system(size: 13))
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .padding(.vertical, DiveSpacing.xxxl * 2)
        .padding(.horizontal, DiveSpacing.xxl)
    }

    // MARK: - Log File Row

    private func logFileRow(_ logFile: DebugLogFile) -> some View {
        Button {
            shareCSV(logFile)
        } label: {
            HStack(spacing: DiveSpacing.md) {
                // File icon
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(DiveColors.statBlue.opacity(0.08))
                        .frame(width: 36, height: 36)
                    Image(systemName: "tablecells.fill")
                        .font(.system(size: 15))
                        .foregroundColor(DiveColors.statBlue)
                }

                // File info
                VStack(alignment: .leading, spacing: 3) {
                    Text(logFile.filename)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(logFile.receivedDateFormatted)
                            .font(.system(size: 11))
                            .foregroundColor(DiveColors.iphoneLabelTertiary)

                        Text("\u{00B7}")
                            .foregroundColor(DiveColors.iphoneLabelTertiary.opacity(0.5))

                        Text(logFile.fileSizeFormatted)
                            .font(.system(size: 11))
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }

                Spacer()

                // Share icon
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(DiveColors.statCyan.opacity(0.6))
            }
            .padding(DiveSpacing.md)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
        .contextMenu {
            Button {
                shareCSV(logFile)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }

            Button(role: .destructive) {
                logManager.deleteLog(logFile)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Delete All Button

    private var deleteAllButton: some View {
        Button {
            showDeleteAllConfirm = true
        } label: {
            HStack {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                Text("debuglogs.delete_all_button".localized)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundColor(DiveColors.statRose.opacity(0.7))
            .frame(maxWidth: .infinity)
            .padding(.vertical, DiveSpacing.md)
            .background(DiveColors.statRose.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .stroke(DiveColors.statRose.opacity(0.1), lineWidth: 1)
            )
        }
        .padding(.top, DiveSpacing.sm)
    }

    // MARK: - CSV Share (UIKit Direct Presentation)

    /// CSV 파일 공유 — UIActivityViewController를 UIKit으로 직접 present
    /// SwiftUI .sheet()는 UIActivityViewController와 호환 문제 발생 (빈 화면)
    private func shareCSV(_ logFile: DebugLogFile) {
        let url = logFile.fileURL
        let path = url.path

        // 1. 파일 존재 확인
        guard FileManager.default.fileExists(atPath: path) else {
            dlog("❌ Share: file not found — \(path)")
            return
        }

        // 2. 파일 읽기 가능 및 크기 확인 (0 bytes 방어)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            dlog("❌ Share: file empty or unreadable — \(logFile.filename)")
            return
        }
        dlog("📤 Share: \(logFile.filename) | \(data.count) bytes | path=\(path)")

        // 3. UIActivityViewController 생성 (fileURL 전달 — String 금지)
        let activityVC = UIActivityViewController(
            activityItems: [url],
            applicationActivities: nil
        )

        // 4. Root ViewController 탐색
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first,
            let rootVC = scene.windows.first?.rootViewController else {
            dlog("❌ Share: no root view controller available")
            return
        }

        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }

        // 5. iPad popover anchor 설정
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(
                x: topVC.view.bounds.midX,
                y: topVC.view.bounds.midY,
                width: 0, height: 0
            )
            popover.permittedArrowDirections = .any
        }

        // 6. Present
        topVC.present(activityVC, animated: true)
    }
}
