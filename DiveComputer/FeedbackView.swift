//
//  FeedbackView.swift
//  DiveComputer
//
//  v4.0.4 (May 7) — 사용자 피드백 + 진단 로그 첨부 기능
//  사용자가 버그/기능 요청을 직접 보내고, 옵션으로 진단 정보 포함 가능.
//
//  데이터 수집 원칙: v1.2 (2026-06 audit V10-diag-disclosure) 실제 첨부 내용과 일치하도록 정정
//  - "진단 정보 포함" 토글로 첨부. v1.1.4부터 **기본 ON**이며 전송 전 끌 수 있다.
//    (v2.0 감사: 종전 주석은 "기본 OFF"라고 적혀 있었으나 코드는 true였다 — 실제 동작으로 정정.)
//  - 포함: 디바이스 모델, OS/앱 버전, 구독 상태(boolean), 로캘/시간대, 다이빙/프로젝트 개수,
//    앱 동작·에러 로그, 다이브 로그 JSON(수심·시간·**위치** 포함),
//    최근 다이브 수심·시간 타임라인 CSV 최대 3개 (DiveDebugLogger 수심 파이프라인 값 — 개발자 이메일로 전송)
//  - 미포함: 이름/이메일, **심박수(minHR)**, **버디 이름**, **자유 메모**
//    — 심박은 Apple 5.1.3(ii)·개인정보처리방침상 전송 금지, 버디는 제3자 이름, 메모는 내용 예측 불가.
//    sanitizedDiveLogsAttachment()가 첨부 사본에서만 제거한다(로컬 로그는 불변).
//    (v2.0 감사: 종전 주석은 GPS 위치도 "미포함"이라 했으나 실제로는 첨부된다 — 화면 고지와 함께 정정.)
//

#if os(iOS)
import SwiftUI
import MessageUI
import UIKit

struct FeedbackView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    @Environment(\.dismiss) private var dismiss

    enum FeedbackType: String, CaseIterable, Identifiable {
        case bug = "bug"
        case feature = "feature"
        case general = "general"

        var id: String { rawValue }

        var localizedTitle: String {
            switch self {
            case .bug:     return "feedback.type.bug".localized
            case .feature: return "feedback.type.feature".localized
            case .general: return "feedback.type.general".localized
            }
        }

        var icon: String {
            switch self {
            case .bug:     return "ladybug.fill"
            case .feature: return "sparkles"
            case .general: return "bubble.left.fill"
            }
        }

        var color: Color {
            switch self {
            // v1.1.5 (2026-07 polish): de-rainbow — reserve accent for the one semantically-loaded case (bug),
            //   neutral-tint feature/general so the selection checkmark carries state, not a 3-way accent spread.
            case .bug:     return DiveColors.statRose
            case .feature: return DiveColors.iphoneLabelSecondary
            case .general: return DiveColors.iphoneLabelSecondary
            }
        }
    }

    @State private var selectedType: FeedbackType = .bug
    @State private var feedbackText: String = ""
    // v1.1.4 (2026-07): 기본 ON — 앱 정보의 피드백(항상 첨부)을 이 폼으로 통합. 버그 원인 파악에 필수인
    //   앱 동작·에러 진단 로그(diagnostic_log.txt, 개인정보 없음)와 다이브 로그를 첨부한다. 사용자는 전송 전
    //   토글로 끌 수 있고, 첨부 내용은 아래 안내에 투명하게 고지된다.
    @State private var includeDiagnostics: Bool = true
    @State private var showMailComposer: Bool = false
    @State private var showMailUnavailableAlert: Bool = false
    @State private var showThanksAlert: Bool = false
    // v2.1 (2026-09-22, 전체 점검): 메일 앱 미설정 + 진단 포함 → mailto:는 첨부를 싣지 못한다는 고지.
    @State private var showAttachmentsUnavailableAlert: Bool = false

    // TextEditor(UITextView)의 기본 lineFragmentPadding(5pt) — placeholder를 편집기 텍스트와 같은 x축에 정렬.
    private static let textEditorLineFragmentPadding: CGFloat = 5

    private var isFeedbackEmpty: Bool {
        feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        // v1.1.5 (2026-07): 내부 NavigationStack 제거 — ProfileTabView가 NavigationLink destination으로
        //   push하므로 중첩 스택이 됐다(취소 툴바가 내부 스택에 부착돼 불안정). 모디파이어는 부모 스택에 부착.
            ScrollView(showsIndicators: false) {
                VStack(spacing: DiveSpacing.xl) {
                    // 헤더 안내
                    headerSection

                    // 피드백 유형 선택
                    typeSelectionSection

                    // 내용 입력
                    descriptionSection

                    // 진단 정보 토글
                    diagnosticsSection

                    // 전송 버튼
                    sendButton
                }
                .padding(.horizontal, DiveSpacing.xl)
                .padding(.top, DiveSpacing.lg)
                // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바가 보이는 푸시 화면 — 기존 커스텀 바가 덮던 몫만 뺀다(TabBarBottomClearance).
                .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxxl, systemTabBar: UIRenewal.usesSystemTabBar))
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle("feedback.nav_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            // v1.1.5 (2026-07): 내부 NavigationStack 제거로 push되므로 시스템 뒤로가기 셰브런이 자동으로 붙는다.
            //   leading 커스텀 'Cancel'은 대체되지 않고 나란히 표시돼 중복이었다 → 제거(뒤로가기가 동일 역할).
            .sheet(isPresented: $showMailComposer) {
                MailComposeView(
                    subject: emailSubject(),
                    body: emailBody(attachmentsIncluded: true),
                    attachments: includeDiagnostics ? collectDiagnosticAttachments() : [],
                    onComplete: { result in
                        if result == .sent {
                            showThanksAlert = true
                        } else if result == .failed {
                            // v2.0 (감사): 종전에는 .failed가 아무 분기도 타지 않아, 전송이 실패해도
                            //   화면이 그냥 닫혔다 — 사용자는 보냈다고 믿는다. 메일 앱이 아예 없을 때
                            //   쓰던 '클립보드 복사' 폴백을 그대로 재사용해 내용을 잃지 않게 한다.
                            showMailUnavailableAlert = true
                        }
                    }
                )
            }
            .alert("feedback.mail_unavailable_title".localized, isPresented: $showMailUnavailableAlert) {
                Button("feedback.copy_to_clipboard".localized) {
                    UIPasteboard.general.string = "\(emailSubject())\n\n\(emailBody(attachmentsIncluded: false))"
                }
                Button("common.ok".localized, role: .cancel) {}
            } message: {
                Text("feedback.mail_unavailable_message".localized)
            }
            // v2.1 (2026-09-22, 전체 점검): mailto:는 첨부를 실을 수 없다. 종전에는 메일 앱이 설정되지 않은
            //   기기(Gmail·Outlook만 쓰는 사용자)에서 조용히 mailto:로 넘어가, 화면이 첨부된다고 나열한
            //   진단 로그·다이브 로그·CSV가 하나도 가지 않았다 — 사용자는 로그를 보냈다고 믿는다.
            //   보내기 전에 알리고, 파일을 공유 시트로 넘기거나(다른 메일 앱으로 첨부 가능) 본문만 보내게 한다.
            .alert("feedback.attachments_unavailable_title".localized, isPresented: $showAttachmentsUnavailableAlert) {
                Button("feedback.share_diagnostics".localized) {
                    shareDiagnostics()
                }
                Button("feedback.send_text_only".localized) {
                    openMailto()
                }
                Button("common.cancel".localized, role: .cancel) {}
            } message: {
                Text("feedback.attachments_unavailable_message".localized)
            }
            .alert("feedback.thanks_title".localized, isPresented: $showThanksAlert) {
                Button("common.ok".localized, role: .cancel) {
                    dismiss()
                }
            } message: {
                Text("feedback.thanks_message".localized)
            }
    }

    // MARK: - Sections

    private var headerSection: some View {
        VStack(spacing: DiveSpacing.md) {
            // v1.1.4 (2026-07 리뷰): 그라데이션 원+글로우 → 브랜드 틴트 배지(그라데이션/과한 그림자 제거, 아이콘 배지 규칙 일관).
            IconBadge(icon: "envelope.fill", color: DiveColors.statCyan, size: 64)

            Text("feedback.header_title".localized)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Text("feedback.header_subtitle".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DiveSpacing.md)
        }
        .padding(.vertical, DiveSpacing.lg)
    }

    private var typeSelectionSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            sectionHeader("feedback.type_title".localized)

            VStack(spacing: 0) {
                ForEach(FeedbackType.allCases) { type in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedType = type
                        }
                    } label: {
                        HStack(spacing: DiveSpacing.md) {
                            IconBadge(icon: type.icon, color: type.color, size: DiveSpacing.xxxl)

                            Text(type.localizedTitle)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)

                            Spacer()

                            Image(systemName: selectedType == type ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundColor(selectedType == type ? DiveColors.depthProminent : DiveColors.iphoneLabelTertiary)
                        }
                        .padding(.vertical, DiveSpacing.md)
                    }
                    .pressAnimation()

                    if type != FeedbackType.allCases.last {
                        // 인셋: 배지 폭(DiveSpacing.xxxl) + HStack 간격(md) — 두 값이 같은 토큰을 참조해 항상 정렬.
                        Divider().padding(.leading, DiveSpacing.xxxl + DiveSpacing.md)
                    }
                }
            }
            .premiumCard(.medium)
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            sectionHeader("feedback.description_title".localized)

            ZStack(alignment: .topLeading) {
                if feedbackText.isEmpty {
                    Text("feedback.description_placeholder".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .padding(.horizontal, DiveSpacing.sm + Self.textEditorLineFragmentPadding)
                        .padding(.vertical, DiveSpacing.lg)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $feedbackText)
                    .font(DiveTypography.Phone.body)
                    .scrollContentBackground(.hidden)
                    .padding(DiveSpacing.sm)
                    .frame(minHeight: 140)
            }
            .premiumCard(.medium)
        }
    }

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            sectionHeader("feedback.diagnostics_title".localized)

            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Toggle(isOn: $includeDiagnostics) {
                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("feedback.include_diagnostics".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("feedback.diagnostics_explainer".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            // v1.2 (2026-06 audit V10-diag-disclosure): 공개 문구가 길어져 3줄 제한 시 잘림 → 전체 표시 (고지 누락 방지)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(DiveColors.depthProminent)

                if includeDiagnostics {
                    Divider()
                        .padding(.vertical, DiveSpacing.xs)

                    diagnosticPreview
                }
            }
            .premiumCard(.medium)
        }
    }

    private var diagnosticPreview: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            diagnosticRow("•", "feedback.diag_app_version".localized + ": " + appVersionString)
            diagnosticRow("•", "feedback.diag_device".localized + ": " + deviceInfo)
            diagnosticRow("•", "feedback.diag_os".localized + ": iOS " + UIDevice.current.systemVersion)
            // v2.1 (2026-09-22, 전체 점검): 화면에는 번역된 상태를 보여 준다. 영어 subscriptionStateLabel은
            //   지원팀이 읽는 메일 본문·첨부 전용으로 남긴다(보내는 값은 그대로).
            diagnosticRow("•", "feedback.diag_subscription".localized + ": " + Self.localizedSubscriptionState(subscriptionManager.status))
            diagnosticRow("•", "feedback.diag_dive_count".localized + ": \(viewModel.logs.count)")
            diagnosticRow("•", "feedback.diag_app_log".localized)
            diagnosticRow("•", "feedback.diag_dive_logs_file".localized)
            let csvCount = DebugLogManager.shared.logFiles.count
            if csvCount > 0 {
                diagnosticRow("•", "feedback.diag_csv_logs".localized + ": \(min(csvCount, 3))")
            }
            // 2.2.2 (160): 워치 앱 버전 — 첨부의 'Watch app' 줄과 같은 값(WatchConnectivityManager가 받은 보고). 모르면 '아직 없음'.
            diagnosticRow("•", watchAppVersionRowText)
            // 첨부의 'Watch' 블록과 같은 저장본을 읽는다 — 블록이 실리면 모델·watchOS와 진단 줄을, 없으면 '아직 없음'.
            if let watchSummary = PairedWatchDepthDiagnostics.previewSummary(PairedWatchDepthDiagnostics.load()) {
                diagnosticRow("•", watchSummary.isEmpty
                              ? "feedback.diag_watch".localized
                              : "feedback.diag_watch".localized + ": " + watchSummary)
                diagnosticRow("•", "feedback.diag_watch_sensor".localized)
            } else {
                diagnosticRow("•", "feedback.diag_watch".localized + ": " + "feedback.diag_watch_none".localized)
            }
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "lock.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Text("feedback.diagnostics_no_pii".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }
            .padding(.top, DiveSpacing.xs)
        }
    }

    /// 미리보기의 '워치 앱 버전' 줄 — 보고된 버전·'보고 없음(2.2.2 미만이거나 업데이트 뒤 아직 안 열림)'·모름('아직 없음').
    ///   첨부에 실리는 영어 줄(`PairedWatchAppVersion.attachmentLine`)과 같은 상태에서 나온다.
    private var watchAppVersionRowText: String {
        let value = PairedWatchAppVersion.displayValue(WatchConnectivityManager.shared.pairedWatchAppVersion,
                                                       olderFormat: "watch.app_version.older_fmt".localized)
        return "watch.app_version.label".localized + ": " + (value ?? "feedback.diag_watch_none".localized)
    }

    private func diagnosticRow(_ bullet: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: DiveSpacing.sm) {
            Text(bullet)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            // 보내는 내용의 고지라 자르지 않는다 — 긴 로케일·큰 글자에서도 전부 보인다.
            Text(text)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    private var sendButton: some View {
        Button {
            handleSend()
        } label: {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "paperplane.fill")
                    .font(DiveTypography.Phone.cardTitle)
                Text("feedback.send_button".localized)
                    .font(DiveTypography.Phone.cardTitle)
            }
            // v1.1.5 (2026-07 polish): 비활성 시 white-on-pale 대신 muted 필 + tertiary 라벨 — 명확한 disabled 대비.
            .foregroundColor(isFeedbackEmpty ? DiveColors.iphoneLabelTertiary : .white)
            .frame(maxWidth: .infinity)
            // 전용 CTA 높이 토큰 부재 — 표준 컨트롤 높이(56)를 스페이싱 스케일로 합성.
            .frame(height: DiveSpacing.xxxl + DiveSpacing.xxl)
            // v1.1.4 (2026-07 리뷰): 그라데이션+글로우 CTA → 솔리드 accentProminent(앱 전체 주 CTA와 일관, AA 대비).
            .background(isFeedbackEmpty ? DiveColors.iphoneMuted : DiveColors.accentProminent)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        }
        .pressAnimation()
        .disabled(isFeedbackEmpty)
        .padding(.top, DiveSpacing.md)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            // 헤더 좌측 인셋을 premiumCard(.medium) 내부 패딩(lg)과 맞춰 카드 첫 행과 같은 세로선 공유.
            .padding(.leading, DiveSpacing.lg)
    }

    // MARK: - Send Logic

    /// v2.1 (2026-09-22, 전체 점검): 전송 경로 결정(순수 함수 — 테스트가 표로 고정한다).
    enum SendRoute: Equatable {
        /// 메일 작성기 — 첨부를 실을 수 있다.
        case composer
        /// mailto: 전에 '첨부를 실을 수 없다'를 먼저 알린다(진단 포함이 켜져 있다).
        case noticeBeforeMailto
        /// mailto: — 첨부할 것이 없다(진단 포함 꺼짐).
        case mailto
    }

    static func sendRoute(canSendMail: Bool, includeDiagnostics: Bool) -> SendRoute {
        if canSendMail { return .composer }
        return includeDiagnostics ? .noticeBeforeMailto : .mailto
    }

    private func handleSend() {
        guard !isFeedbackEmpty else { return }

        switch Self.sendRoute(canSendMail: MFMailComposeViewController.canSendMail(),
                              includeDiagnostics: includeDiagnostics) {
        case .composer:
            showMailComposer = true
        case .noticeBeforeMailto:
            showAttachmentsUnavailableAlert = true
        case .mailto:
            openMailto()
        }
    }

    /// Mail 앱 미구성 → mailto: URL fallback (본문만 — mailto:는 첨부를 실을 수 없다)
    private func openMailto() {
        if let url = makeMailtoURL() {
            UIApplication.shared.open(url) { success in
                if !success {
                    // Fallback 실패 → 클립보드 복사 안내
                    DispatchQueue.main.async {
                        self.showMailUnavailableAlert = true
                    }
                }
            }
        } else {
            showMailUnavailableAlert = true
        }
    }

    /// v2.1 (전체 점검): 메일 앱이 없을 때 진단 파일을 공유 시트로 넘긴다 — 본문(제목 포함)과 파일을 함께 넘겨,
    ///   사용자가 고른 메일 앱에서 support@furyus.dev로 보낼 수 있게 한다. 첨부는 메일 작성기와 **같은**
    ///   collectDiagnosticAttachments()(정제된 다이브 로그)에서 온다.
    private func shareDiagnostics() {
        let files = Self.writeShareFiles(collectDiagnosticAttachments())
        let text = "support@furyus.dev\n\n\(emailSubject())\n\n\(emailBody(attachmentsIncluded: true))"
        let items: [Any] = [text] + files.map { $0 as Any }
        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // SwiftUI .sheet()와 UIActivityViewController의 호환 문제(빈 화면) — DebugLogsView와 같이 UIKit으로 직접 띄운다.
        //   알림 버튼에서 호출되므로 닫히는 중인 알림 위에 띄우지 않게 다음 런루프에서, 닫히는 컨트롤러는 건너뛴다.
        DispatchQueue.main.async {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                  let rootVC = scene.windows.first?.rootViewController else { return }
            var topVC = rootVC
            while let presented = topVC.presentedViewController, !presented.isBeingDismissed { topVC = presented }
            if let popover = activityVC.popoverPresentationController {
                popover.sourceView = topVC.view
                popover.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.midY, width: 0, height: 0)
            }
            topVC.present(activityVC, animated: true)
        }
    }

    /// 공유용 임시 파일 — 매번 폴더를 비우고 다시 쓴다(이전 전송분이 섞이지 않게).
    static func writeShareFiles(_ attachments: [MailComposeView.Attachment]) -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DiveCoreFeedback", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return attachments.compactMap { att in
            let url = dir.appendingPathComponent(att.filename)
            return (try? att.data.write(to: url)) != nil ? url : nil
        }
    }

    private func emailSubject() -> String {
        return "[DiveCore \(selectedType.localizedTitle)] v\(appVersionString) (\(buildNumberString))"
    }

    /// 진단 요약 머리말 — 지원팀이 읽는 영어 본문. 파일이 실제로 따라갈 때만 'auto-attached'라고 쓴다.
    static func diagnosticHeader(attachmentsIncluded: Bool) -> String {
        attachmentsIncluded ? "DIAGNOSTIC INFO (auto-attached)"
                            : "DIAGNOSTIC INFO (summary only — files not attached)"
    }

    private func emailBody(attachmentsIncluded: Bool) -> String {
        var body = ""
        body += feedbackText
        body += "\n\n"
        body += "----------------------------------------\n"
        body += "\("feedback.email_signature".localized)\n"
        if includeDiagnostics {
            body += "\n----------------------------------------\n"
            // v2.1 (전체 점검): mailto:·클립보드 경로는 파일을 싣지 못하므로 'auto-attached'라고 쓰지 않는다.
            body += "\(Self.diagnosticHeader(attachmentsIncluded: attachmentsIncluded))\n"
            body += "----------------------------------------\n"
            body += "App Version: \(appVersionString) (\(buildNumberString))\n"
            body += "Device: \(deviceInfo)\n"
            body += "OS: iOS \(UIDevice.current.systemVersion)\n"
            body += "Subscription: \(subscriptionStateLabel)\n"
            body += "Dive Logs: \(viewModel.logs.count)\n"
            body += "Photo Projects: \(viewModel.photoProjects.count)\n"
            body += "Video Projects: \(viewModel.videoProjects.count)\n"
            body += "Locale: \(Locale.current.identifier)\n"
            body += "Timestamp: \(ISO8601DateFormatter().string(from: Date()))\n"
        }
        return body
    }

    private func makeMailtoURL() -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "support@furyus.dev"
        components.queryItems = [
            URLQueryItem(name: "subject", value: emailSubject()),
            URLQueryItem(name: "body", value: emailBody(attachmentsIncluded: false))
        ]
        return components.url
    }

    /// 첨부용 다이브 로그 사본 — 건강·제3자·자유기입 항목을 제거한다.
    ///
    /// v2.0 (2026-09, 전체 감사): 원본 diveLogs.json을 그대로 붙이면 심박(minHR)·버디 이름·자유 메모가
    ///   개발자 이메일로 나간다. Models+CloudKit이 사용자 본인의 iCloud에서도 minHR을 지우는 것과
    ///   같은 원칙(F1)을 여기에도 적용한다. 실패하면 **첨부하지 않는다** — 정제할 수 없으면 보내지 않는 쪽이
    ///   원본을 보내는 것보다 옳다(디코드 실패 시 원본 폴백 금지).
    private static func sanitizedDiveLogsAttachment() -> Data? {
        guard let url = iPhoneDiveViewModel.diveLogsFileURL(),
              let raw = try? Data(contentsOf: url), !raw.isEmpty,
              var logs = try? JSONDecoder().decode([DiveLog].self, from: raw) else { return nil }
        for i in logs.indices {
            logs[i].buddy = ""     // 제3자 이름
            logs[i].note = ""      // 자유 기입 — 내용 예측 불가
            if let subs = logs[i].freediveSubDives {
                logs[i].freediveSubDives = subs.map { sub in
                    var s = sub
                    s.minHR = nil  // HealthKit 파생 심박 — Apple 5.1.3(ii)·개인정보처리방침
                    return s
                }
            }
        }
        return try? JSONEncoder().encode(logs)
    }

    private func collectDiagnosticAttachments() -> [MailComposeView.Attachment] {
        var attachments: [MailComposeView.Attachment] = []

        // 텍스트 진단 정보 첨부 (.txt). 끝에 페어링된 워치의 수심 경로 진단(PairedWatchDepthDiagnostics)을 붙인다 —
        // 워치 모델·watchOS·마지막 워크아웃 실패 코드·HealthKit 수심 경로 통계가 이 한 통으로 온다.
        let watchBlock = PairedWatchDepthDiagnostics.feedbackBlock(PairedWatchDepthDiagnostics.load())
        // 2.2.2 (160): 워치 앱 버전 한 줄 — 'Watch' 블록 바로 앞. 아이폰 앱보다 옛 워치 앱이면 지원팀이 첨부만으로 알 수 있다.
        let watchAppLine = PairedWatchAppVersion.attachmentLine(WatchConnectivityManager.shared.pairedWatchAppVersion)
        let diagText = """
        DiveCore Diagnostic Report
        ============================
        Timestamp: \(ISO8601DateFormatter().string(from: Date()))
        App Version: \(appVersionString) (\(buildNumberString))
        Device: \(deviceInfo)
        OS: iOS \(UIDevice.current.systemVersion)
        Subscription: \(subscriptionStateLabel)
        Dive Logs: \(viewModel.logs.count)
        Photo Projects: \(viewModel.photoProjects.count)
        Video Projects: \(viewModel.videoProjects.count)
        Locale: \(Locale.current.identifier)
        Timezone: \(TimeZone.current.identifier)
        ============================
        \(watchAppLine)
        \(watchBlock)
        ============================
        """
        if let data = diagText.data(using: .utf8) {
            attachments.append(MailComposeView.Attachment(
                data: data,
                mimeType: "text/plain",
                filename: "divecore_diag.txt"
            ))
        }

        // v1.1.4 (2026-07): 앱 동작·에러 진단 로그(개인정보 없음) — 백업 실패 등 원인 파악의 핵심 트레일.
        let appLog = DiagnosticLog.shared.exportText()
        if let data = appLog.data(using: .utf8), appLog.count > 40 {
            attachments.append(MailComposeView.Attachment(
                data: data, mimeType: "text/plain", filename: "diagnostic_log.txt"
            ))
        }

        // v1.1.4 (2026-07): 다이브 로그 JSON(수심·시간·위치 포함) — 앱정보 피드백에서 통합. 데이터 관련 버그 재현용.
        // v2.0 (2026-09, 전체 감사): **원본 파일을 그대로 붙이지 않는다.** 종전에는 diveLogs.json을
        //   바이트 그대로 첨부해, 다음 세 가지가 개발자 메일함으로 나갔다 —
        //   (1) FreediveSubDive.minHR: HealthKit 파생 심박. 같은 값을 Models+CloudKit이 Apple 5.1.3(ii)를
        //       이유로 **사용자 본인의 iCloud에서조차** 지우는데(minHR = nil), 개발자 이메일로는 나갔다.
        //       배포된 개인정보처리방침(website/privacy.html)도 "심박수는 DiveCore 서버나 제3자에게
        //       전송되지 않습니다"라고 단언한다 — 방침 문구가 사실과 달랐다.
        //   (2) buddy: **제3자(동반 다이버)의 이름**. 화면 고지의 "이름은 포함되지 않습니다"는
        //       사용자 계정 이름을 뜻했지만, 읽는 사람은 이름 일반으로 읽는다.
        //   (3) note: 자유 기입 메모 — 무엇이 적혀 있을지 앱이 알 수 없다.
        //   수심·시간·위치는 화면에 고지돼 있고 버그 재현에 필요하므로 유지한다.
        //   토글 기본값이 ON이라 사용자가 아무것도 하지 않아도 나가는 경로였다.
        if let sanitized = Self.sanitizedDiveLogsAttachment() {
            attachments.append(MailComposeView.Attachment(
                data: sanitized, mimeType: "application/json", filename: "dive_logs.json"
            ))
        }

        // 최근 디버그 CSV 파일 (최대 3개)
        let csvFiles = DebugLogManager.shared.logFiles.prefix(3)
        for csv in csvFiles {
            if let data = try? Data(contentsOf: csv.fileURL), !data.isEmpty {
                attachments.append(MailComposeView.Attachment(
                    data: data,
                    mimeType: "text/csv",
                    filename: csv.filename
                ))
            }
        }

        return attachments
    }

    // MARK: - Diagnostic Helpers

    private var appVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var buildNumberString: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private var deviceInfo: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { id, element in
            guard let value = element.value as? Int8, value != 0 else { return id }
            return id + String(UnicodeScalar(UInt8(value)))
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }

    /// 지원팀이 읽는 메일 본문·첨부용(영어 고정). 화면에는 localizedSubscriptionState를 쓴다.
    private var subscriptionStateLabel: String {
        switch subscriptionManager.status {
        case .loading:       return "Loading"
        case .notSubscribed: return "None"
        case .inTrial(let days): return "Trial (\(days)d left)"
        case .active:        return "Active"
        case .expired:       return "Expired"
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 진단 미리보기 화면에 보이는 구독 상태 — 13개 로케일에서 영어가 섞이던 줄.
    static func localizedSubscriptionState(_ status: SubscriptionStatus) -> String {
        switch status {
        case .loading:             return "subscription.status_loading".localized
        case .notSubscribed:       return "feedback.diag_sub_none".localized
        case .inTrial(let days):   return String(format: "settings.subscription_trial_subtitle".localized, locale: .current, days)
        case .active:              return "feedback.diag_sub_active".localized
        case .expired:             return "feedback.diag_sub_expired".localized
        }
    }
}

// MARK: - MFMailComposeViewController SwiftUI Wrapper

struct MailComposeView: UIViewControllerRepresentable {
    struct Attachment {
        let data: Data
        let mimeType: String
        let filename: String
    }

    let subject: String
    let body: String
    let attachments: [Attachment]
    let onComplete: (MFMailComposeResult) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients(["support@furyus.dev"])
        vc.setSubject(subject)
        vc.setMessageBody(body, isHTML: false)
        for att in attachments {
            vc.addAttachmentData(att.data, mimeType: att.mimeType, fileName: att.filename)
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let parent: MailComposeView

        init(_ parent: MailComposeView) {
            self.parent = parent
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            parent.onComplete(result)
            controller.dismiss(animated: true)
        }
    }
}

#Preview {
    FeedbackView(viewModel: iPhoneDiveViewModel())
        .environmentObject(SubscriptionManager.shared)
}
#endif
