//
//  DataExportView.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): Me → '데이터 내보내기·가져오기' 화면, 로그 상세의 '이 다이브 내보내기' 시트.
//
//  내보내기는 **무료**다 — 이 화면은 구독 상태를 읽지 않는다. 구독 없이 강제 페이월에 있는 사용자도
//  PaywallView의 버튼으로 이 화면에 온다(자기 기록을 꺼내 가는 길을 결제 뒤에 두지 않는다). 그 진입에서는
//  가져오기 섹션을 숨긴다(showsImport: false) — 열어 볼 수 없는 로그북에 가져오게 하지 않는다.
//
//  개수·버튼·안내는 고른 형식으로 **실제로 파일에 들어가는 수**를 따른다(DiveLogExportSelection.exportedCount).
//  UDDF는 STA·DYN·DNF 세션을 실을 수 없어서, 그것만 고르면 버튼이 꺼지고, 섞여 있으면 공유 전에 알린다.
//

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import Combine   // v2.2 (io): UDDFOpenInbox(@Published)
import UIKit

// MARK: - Share sheet

/// 파일 URL을 시스템 공유 시트로 — SwiftUI .sheet()에 UIActivityViewController를 넣으면 빈 화면이 되는 문제가 있어
/// (DebugLogsView·DiveLogSharePreviewSheet와 같은 이유) 맨 위 뷰 컨트롤러에서 직접 띄운다.
enum ExportSharePresenter {
    /// 알림(alert)을 닫는 버튼에서 부를 때는 알림이 내려간 뒤에 띄운다 — 내려가는 알림 위에 띄우면 함께 닫히거나 실패한다.
    static func present(url: URL, afterDismissal: Bool) {
        guard afterDismissal else { present(url: url); return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            present(url: url)
        }
    }

    static func present(url: URL) {
        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let rootVC = scene.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene.windows.first?.rootViewController
        else { return }
        var topVC = rootVC
        while let presented = topVC.presentedViewController { topVC = presented }
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        topVC.present(activityVC, animated: true)
    }
}

enum DiveLogExportAppVersion {
    static var string: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }
}

// MARK: - Import outcome → plain-language message

/// 가져오기 결과 문구 — 순수 함수(테스트 대상). 개수 문구는 .stringsdict + locale.
enum UDDFImportOutcomeText {
    static func title(added: Int, duplicates: Int) -> String {
        added == 0 ? "import.result_nothing_title".localized : "import.result_title".localized
    }

    static func message(added: Int, duplicates: Int, unreadable: Int, incomplete: Bool, locale: Locale = .current) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(String(format: "import.result.added".localized, locale: locale, added)) }
        if duplicates > 0 { parts.append(String(format: "import.result.duplicates".localized, locale: locale, duplicates)) }
        if unreadable > 0 { parts.append(String(format: "import.result.unreadable".localized, locale: locale, unreadable)) }
        if incomplete { parts.append("import.result.incomplete".localized) }
        if added > 0 { parts.append("import.result.where".localized) }
        return parts.joined(separator: "\n")
    }
}

/// UDDF에서 빠진 프리다이빙 세션 안내 — 개수(.stringsdict + locale)와 이유.
enum UDDFSkippedSessionText {
    static func message(skipped: Int, locale: Locale = .current) -> String {
        String(format: "export.uddf_skipped_fmt".localized, locale: locale, skipped) + "\n" + "export.uddf_skipped_hint".localized
    }
}

// MARK: - Data export & import screen (Me)

struct DataExportView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    /// 가져오기 섹션을 보일지 — 강제 페이월에서 열 때는 끈다(열어 볼 수 없는 로그북에 가져오게 하지 않는다).
    var showsImport = true

    @State private var format: DiveLogExportFormat = .csv
    @State private var useDateRange = false
    @State private var rangeFrom: Date = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var rangeTo: Date = Date()
    @State private var includeImported = true
    @State private var isExporting = false
    @State private var showImporter = false
    @State private var isImporting = false
    @State private var alert: DataAlert?
    @State private var confirmDeleteAllImported = false

    private struct DataAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        /// 확인을 누른 뒤 할 일(예: UDDF에서 빠진 세션을 알린 뒤 공유 시트).
        var onConfirm: (() -> Void)? = nil
    }

    private var scope: DiveLogExportScope {
        useDateRange ? .dateRange(from: rangeFrom, to: rangeTo) : .all
    }

    private var selection: DiveLogExportSelection {
        DiveLogExportSelection.select(logs: viewModel.logs, imported: viewModel.importedLogs,
                                      scope: scope, includeImported: includeImported)
    }

    var body: some View {
        List {
            Section {
                ForEach(DiveLogExportFormat.allCases) { f in
                    ExportFormatRow(format: f, isSelected: format == f) { format = f }
                        .listRowBackground(DiveColors.iphoneCard)
                }
            } header: {
                sectionHeader("export.section.format".localized)
            }

            Section {
                Picker(selection: $useDateRange) {
                    Text("export.scope.all".localized).tag(false)
                    Text("export.scope.range".localized).tag(true)
                } label: {
                    Text("export.section.scope".localized)
                }
                .pickerStyle(.segmented)
                .listRowBackground(DiveColors.iphoneCard)

                if useDateRange {
                    DatePicker("export.range.from".localized, selection: $rangeFrom, displayedComponents: .date)
                        .font(DiveTypography.Phone.body)
                        .listRowBackground(DiveColors.iphoneCard)
                    DatePicker("export.range.to".localized, selection: $rangeTo, displayedComponents: .date)
                        .font(DiveTypography.Phone.body)
                        .listRowBackground(DiveColors.iphoneCard)
                }
                if !viewModel.importedLogs.isEmpty {
                    Toggle(isOn: $includeImported) {
                        Text("export.include_imported".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                    }
                    .tint(DiveColors.accentProminent)
                    .listRowBackground(DiveColors.iphoneCard)
                }
                // 개수는 고른 형식으로 **실제로 파일에 들어가는** 수 — UDDF는 STA·DYN·DNF 세션을 뺀다.
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(String(format: "export.count_fmt".localized, locale: .current, exportCount))
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .monospacedDigit()
                    if skippedCount > 0 {
                        Text(String(format: "export.uddf_skipped_fmt".localized, locale: .current, skippedCount))
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .listRowBackground(DiveColors.iphoneCard)
            } header: {
                sectionHeader("export.section.scope".localized)
            }

            Section {
                Button {
                    runExport()
                } label: {
                    HStack(spacing: DiveSpacing.sm) {
                        if isExporting {
                            ProgressView()
                        } else {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Text("export.action".localized)
                            .font(DiveTypography.Phone.body.weight(.semibold))
                    }
                    .foregroundColor(exportCount == 0 ? DiveColors.iphoneLabelTertiary : DiveColors.accentProminent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                // UDDF로 실을 다이브가 0개면(STA·DYN·DNF 세션만 골랐을 때) 빈 .uddf를 공유하지 않는다.
                .disabled(isExporting || exportCount == 0)
                .listRowBackground(DiveColors.iphoneCard)
            } footer: {
                footerText(noteKey(for: format).localized)
            }

            if showsImport {
                importSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("export.title".localized))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.ensureImportedLogsLoaded() }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: UDDFFileType.importableContentTypes,
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .alert(item: $alert) { a in
            if let onConfirm = a.onConfirm {
                return Alert(title: Text(a.title), message: Text(a.message),
                             dismissButton: .default(Text("common.ok".localized), action: onConfirm))
            }
            return Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("common.ok".localized)))
        }
        .confirmationDialog("import.delete_all_title".localized,
                            isPresented: $confirmDeleteAllImported,
                            titleVisibility: .visible) {
            Button("log.delete".localized, role: .destructive) { viewModel.deleteAllImportedDives() }
            Button("log.cancel".localized, role: .cancel) {}
        } message: {
            Text(ImportedDiveSyncCopy.deleteAllMessageKey(backupEnabled: CloudKitManager.shared.backupEnabled).localized)
        }
    }

    private var exportCount: Int { selection.exportedCount(for: format) }
    private var skippedCount: Int { format == .uddf ? selection.uddfSkippedSessionCount : 0 }

    /// 가져오기 — 파일을 끝까지 읽기 전(`canModifyImportedLogs == false`)에는 누를 수 없다(빈 메모리로 파일을 덮지 않게).
    private var importSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                HStack(spacing: DiveSpacing.lg) {
                    if isImporting {
                        ProgressView()
                            .frame(width: Self.rowIconSize, height: Self.rowIconSize)
                    } else {
                        // 아이콘 크기는 Me 화면의 행(settingsRow, .body)과 같게 둔다 — 이 화면은 그 행에서 들어온다.
                        Image(systemName: "square.and.arrow.down")
                            .font(.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .frame(width: Self.rowIconSize, height: Self.rowIconSize)
                    }
                    VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                        Text("import.action".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("import.action_desc".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, DiveSpacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isImporting || !viewModel.canModifyImportedLogs)
            .listRowBackground(DiveColors.iphoneCard)

            if !viewModel.importedLogs.isEmpty && viewModel.canModifyImportedLogs {
                Button(role: .destructive) {
                    confirmDeleteAllImported = true
                } label: {
                    Text(String(format: "import.delete_all_fmt".localized, locale: .current, viewModel.importedLogs.count))
                        .font(DiveTypography.Phone.body)
                        .frame(minHeight: 44)
                }
                .listRowBackground(DiveColors.iphoneCard)
            }
        } header: {
            sectionHeader("import.section".localized)
        } footer: {
            footerText(ImportedDiveSyncCopy.footerKey().localized)
        }
    }

    /// 40pt — Me 화면 행의 아이콘 칸과 같다.
    private static let rowIconSize: CGFloat = DiveSpacing.xxxl + DiveSpacing.sm

    private func noteKey(for format: DiveLogExportFormat) -> String {
        switch format {
        case .csv:  return "export.note.csv"
        case .uddf: return "export.note.uddf"
        case .json: return "export.note.json"
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DiveTypography.Phone.sectionHeader)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .textCase(nil)
    }

    private func footerText(_ text: String) -> some View {
        Text(text)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Export

    private func runExport() {
        let snapshot = selection
        let format = self.format
        let scope = self.scope
        let version = DiveLogExportAppVersion.string
        isExporting = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try DiveLogExportFile.write(selection: snapshot, format: format, scope: scope, appVersion: version) }
            }.value
            isExporting = false
            switch result {
            case .success(let output):
                if output.skippedFreediveSessions > 0 {
                    // UDDF에서 빠진 세션을 공유 **전에** 알린다 — 파일만 보고는 빠진 줄 모른다.
                    let url = output.url
                    alert = DataAlert(
                        title: "export.uddf_skipped_title".localized,
                        message: UDDFSkippedSessionText.message(skipped: output.skippedFreediveSessions),
                        onConfirm: { ExportSharePresenter.present(url: url, afterDismissal: true) })
                } else {
                    ExportSharePresenter.present(url: output.url)
                }
            case .failure:
                alert = DataAlert(title: "export.error_title".localized, message: "export.error_message".localized)
            }
        }
    }

    // MARK: Import

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure = result {
                alert = DataAlert(title: "import.error_title".localized,
                                  message: UDDFImportError.unreadableFile.messageKey.localized)
            }
            return
        }
        isImporting = true
        Task {
            // v2.2 (io): 파일 앱·공유 시트로 연 파일과 같은 흐름(UDDFImportFlow) — 결과 문구가 두 길에서 갈라지지 않게.
            let outcome = await UDDFImportFlow.run(url: url, viewModel: viewModel, discardInboxCopy: false)
            isImporting = false
            alert = DataAlert(title: outcome.title, message: outcome.message)
        }
    }
}

/// 보안 범위 파일 읽기 + 파싱(메인 밖).
enum UDDFImportRunner {
    static func parse(url: URL) async -> Result<UDDFImportResult, UDDFImportError> {
        let fileName = url.lastPathComponent
        return await Task.detached(priority: .userInitiated) { () -> Result<UDDFImportResult, UDDFImportError> in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > UDDFImporter.maxFileBytes {
                return .failure(.tooLarge)
            }
            // v2.2 (io): 파일 앱에서 제자리로 연 파일(iCloud Drive 등 파일 제공자)은 조정된 읽기로 — 아직 내려받지 않은
            //   자리표시자도 제공자가 내려받은 뒤에 읽는다. 로컬 파일에서는 그냥 읽기와 같다.
            guard let data = UDDFImportRunner.coordinatedRead(url) else { return .failure(.unreadableFile) }
            do {
                return .success(try UDDFImporter.parse(data: data, fileName: fileName))
            } catch let error as UDDFImportError {
                return .failure(error)
            } catch {
                return .failure(.notXML)
            }
        }.value
    }

    nonisolated private static func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [.withoutChanges],
                                                         error: &coordinationError) { readURL in
            data = try? Data(contentsOf: readURL)
        }
        return data
    }
}

// MARK: - Import flow (picker + document open)

/// 파일 한 개를 가져오는 전체 흐름 — Me → 데이터의 선택기와, 파일 앱·공유 시트·AirDrop으로 연 파일이 **같은 길**을 쓴다
/// (파싱 → 중복을 거른 병합 → 쉬운 말 결과). v2.2 (io, 오너 결정 §9).
enum UDDFImportFlow {
    struct Outcome: Equatable {
        let title: String
        let message: String
        /// 아무것도 바꾸지 못했다(파일 오류·저장소 미준비).
        let failed: Bool
    }

    /// - discardInboxCopy: 시스템이 이 앱의 Documents/Inbox에 복사해 준 사본이면 읽은 뒤 지운다(파일 열기 경로).
    ///   파일 앱의 원본(제자리 열기)은 Inbox 밖이라 지우지 않는다(UDDFFileType.isInboxCopy).
    @MainActor
    static func run(url: URL, viewModel: iPhoneDiveViewModel, discardInboxCopy: Bool) async -> Outcome {
        let parsed = await UDDFImportRunner.parse(url: url)
        if discardInboxCopy { UDDFFileType.removeIfInboxCopy(url) }
        return outcome(parsed: parsed) { viewModel.mergeImportedDives($0) }
    }

    /// 순수 판정 — 파싱 결과와 병합 결과(nil = 저장소 미준비, 아무것도 바꾸지 않았다)로 알림 문구를 만든다.
    @MainActor
    static func outcome(parsed: Result<UDDFImportResult, UDDFImportError>,
                        merge: ([ImportedDiveLog]) -> (added: Int, duplicates: Int)?) -> Outcome {
        switch parsed {
        case .failure(let error):
            return Outcome(title: "import.error_title".localized, message: error.messageKey.localized, failed: true)
        case .success(let imported):
            guard let merged = merge(imported.dives) else {
                // 파일을 읽는 사이 로그아웃·계정 전환이 있었거나 가져온 다이브 파일을 아직 읽지 못했다 — 아무것도 바꾸지 않았다.
                return Outcome(title: "import.error_title".localized, message: "import.error.not_ready".localized, failed: true)
            }
            return Outcome(
                title: UDDFImportOutcomeText.title(added: merged.added, duplicates: merged.duplicates),
                message: UDDFImportOutcomeText.message(added: merged.added, duplicates: merged.duplicates,
                                                       unreadable: imported.unreadableDiveCount,
                                                       incomplete: imported.fileWasIncomplete),
                failed: false)
        }
    }

    /// 여러 파일을 한 번에 열었을 때 한 알림으로 — 제목은 하나라도 성공했으면 결과 제목, 모두 실패했으면 오류 제목.
    static func combined(_ outcomes: [Outcome]) -> Outcome? {
        guard let first = outcomes.first else { return nil }
        guard outcomes.count > 1 else { return first }
        let title = outcomes.first(where: { !$0.failed })?.title ?? first.title
        let message = outcomes.map(\.message).joined(separator: "\n\n")
        return Outcome(title: title, message: message, failed: outcomes.allSatisfy(\.failed))
    }
}

// MARK: - Document open (Files · Share Sheet · AirDrop)

/// 파일 앱·공유 시트·AirDrop으로 연 .uddf의 대기열. **받는 곳과 처리하는 곳이 다르다**: URL은 WindowGroup의
/// onOpenURL이 받지만(앱이 그 파일로 차갑게 시작하면 로그인·소유권·구독 확인이 끝나기 전에 도착한다), 가져오기는
/// 로그북을 열어 볼 수 있는 메인 화면(ContentView)이 떠 있고 가져온 다이브 저장소를 끝까지 읽은 뒤에만 한다 —
/// Me → 데이터의 가져오기 버튼과 같은 조건(강제 페이월에서는 가져오기를 숨긴다 — PaywallView showsImport: false).
/// 메모리에만 둔다: 앱을 끄면 사라지고, 파일은 원래 자리에 그대로 있다.
@MainActor
final class UDDFOpenInbox: ObservableObject {
    static let shared = UDDFOpenInbox()

    @Published private(set) var pending: [URL] = []

    /// .uddf 파일 URL만 받는다(확장자 판정 — UDDFFileType.isUDDF). 위젯 딥링크 같은 다른 URL은 무시한다 —
    /// 그쪽 onOpenURL 처리기가 따로 있고, SwiftUI는 등록된 처리기를 모두 부른다.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard UDDFFileType.isUDDF(url) else { return false }
        if !pending.contains(url) { pending.append(url) }
        return true
    }

    func takeNext() -> URL? {
        pending.isEmpty ? nil : pending.removeFirst()
    }
}

/// 대기 중인 파일을 언제 처리할지 — 순수 판정(UDDFFileTypeTests).
enum UDDFDocumentOpen {
    enum Step: Equatable {
        /// 할 일 없음, 또는 조건이 갖춰지기를 기다린다.
        case wait
        /// 가져온 다이브 저장소를 (다시) 읽게 한다.
        case loadStore
        /// 지금 가져온다.
        case run
        /// 저장소를 다시 읽어도 읽을 수 없다 — 파일 하나를 '준비 안 됨'으로 알리고 버린다(무한 재시도 금지).
        case fail
    }

    static func step(hasPending: Bool,
                     isImporting: Bool,
                     dataAccessReady: Bool,
                     loadState: ImportedLogsLoadState,
                     retriedLoad: Bool) -> Step {
        guard hasPending, !isImporting, dataAccessReady else { return .wait }
        switch loadState {
        case .loaded:     return .run
        case .loading:    return .wait
        case .idle:       return .loadStore
        case .unreadable: return retriedLoad ? .fail : .loadStore
        }
    }
}

/// 메인 화면에 붙어 대기열을 비운다 — 저장소가 준비되면 한 파일씩 가져오고, 끝나면 한 알림으로 결과를 알린다.
struct UDDFDocumentOpenModifier: ViewModifier {
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @ObservedObject private var inbox = UDDFOpenInbox.shared
    @State private var isImporting = false
    @State private var retriedLoad = false
    @State private var outcomes: [UDDFImportFlow.Outcome] = []
    @State private var alert: DocumentOpenAlert?

    private struct DocumentOpenAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: advance)
            .onChange(of: inbox.pending) { _, _ in advance() }
            .onChange(of: viewModel.importedLogsLoadState) { _, _ in advance() }
            .onChange(of: viewModel.dataAccessState) { _, _ in advance() }
            .alert(item: $alert) { a in
                Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("common.ok".localized)))
            }
    }

    private func advance() {
        let step = UDDFDocumentOpen.step(hasPending: !inbox.pending.isEmpty,
                                         isImporting: isImporting,
                                         dataAccessReady: viewModel.dataAccessState == .ready,
                                         loadState: viewModel.importedLogsLoadState,
                                         retriedLoad: retriedLoad)
        switch step {
        case .wait:
            return
        case .loadStore:
            if viewModel.importedLogsLoadState == .unreadable { retriedLoad = true }
            viewModel.ensureImportedLogsLoaded()
        case .fail:
            _ = inbox.takeNext()
            retriedLoad = false
            outcomes.append(UDDFImportFlow.Outcome(title: "import.error_title".localized,
                                                   message: "import.error.not_ready".localized, failed: true))
            finishIfDrained()
        case .run:
            guard let url = inbox.takeNext() else { return }
            retriedLoad = false
            isImporting = true
            Task { @MainActor in
                let outcome = await UDDFImportFlow.run(url: url, viewModel: viewModel, discardInboxCopy: true)
                outcomes.append(outcome)
                isImporting = false
                finishIfDrained()
                advance()
            }
        }
    }

    private func finishIfDrained() {
        guard inbox.pending.isEmpty, let combined = UDDFImportFlow.combined(outcomes) else { return }
        outcomes = []
        alert = DocumentOpenAlert(title: combined.title, message: combined.message)
    }
}

// MARK: - Format row

struct ExportFormatRow: View {
    let format: DiveLogExportFormat
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DiveSpacing.md) {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text(format.titleKey.localized)
                        .font(DiveTypography.Phone.body.weight(.semibold))
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text(format.descriptionKey.localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(DiveTypography.Phone.body.weight(.semibold))
                    .foregroundColor(DiveColors.accentProminent)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, DiveSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Single dive export (log detail / imported detail)

/// 한 다이브 내보내기 시트. 이 앱의 로그든 가져온 다이브든 selection 하나로 받는다(타입은 섞지 않는다).
struct SingleDiveExportSheet: View {
    let selection: DiveLogExportSelection
    let scope: DiveLogExportScope
    @Environment(\.dismiss) private var dismiss
    @State private var format: DiveLogExportFormat = .uddf
    @State private var isExporting = false
    @State private var showError = false

    private var formats: [DiveLogExportFormat] {
        // STA/DYN/DNF 세션은 UDDF에 실을 수 없다 — 고를 수 없게 한다(빈 파일을 내보내지 않는다). 전체 화면과 같은 판정.
        selection.exportedCount(for: .uddf) == 0 ? [.csv, .json] : DiveLogExportFormat.allCases
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(formats) { f in
                        ExportFormatRow(format: f, isSelected: format == f) { format = f }
                            .listRowBackground(DiveColors.iphoneCard)
                    }
                } footer: {
                    Text(noteKey.localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Button {
                        runExport()
                    } label: {
                        HStack(spacing: DiveSpacing.sm) {
                            if isExporting { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                            Text("export.action".localized)
                                .font(DiveTypography.Phone.body.weight(.semibold))
                        }
                        .foregroundColor(DiveColors.accentProminent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .disabled(isExporting)
                    .listRowBackground(DiveColors.iphoneCard)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle(Text("export.single_title".localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.done".localized) { dismiss() }
                }
            }
            .onAppear { if !formats.contains(format) { format = formats.first ?? .csv } }
            .alert("export.error_title".localized, isPresented: $showError) {
                Button("common.ok".localized, role: .cancel) {}
            } message: {
                Text("export.error_message".localized)
            }
        }
    }

    private var noteKey: String {
        switch format {
        case .csv:  return "export.note.csv"
        // 한 다이브 시트는 풀 프리다이빙 안내가 필요 없다 — STA/DYN/DNF 세션이면 UDDF를 고를 수조차 없다.
        case .uddf: return "export.note.uddf_single"
        case .json: return "export.note.json"
        }
    }

    private func runExport() {
        let snapshot = selection
        let format = self.format
        let scope = self.scope
        let version = DiveLogExportAppVersion.string
        isExporting = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try DiveLogExportFile.write(selection: snapshot, format: format, scope: scope, appVersion: version) }
            }.value
            isExporting = false
            switch result {
            case .success(let output): ExportSharePresenter.present(url: output.url)
            case .failure: showError = true
            }
        }
    }
}

/// 로그 상세 툴바의 '이 다이브 내보내기' 버튼 — 시트 상태를 스스로 들고 있어 상세 화면에는 한 줄만 더한다.
struct DiveLogExportToolbarButton: View {
    let log: DiveLog
    @State private var showSheet = false

    var body: some View {
        Button {
            showSheet = true
        } label: {
            // '내보내기'는 위쪽 화살표 — arrow.down.doc은 '다운로드'로 읽혔다(2.2 리뷰).
            Image(systemName: "arrow.up.doc")
                .foregroundColor(DiveColors.iphoneLabelPrimary)
        }
        .accessibilityLabel(Text("export.single_title".localized))
        .sheet(isPresented: $showSheet) {
            SingleDiveExportSheet(selection: DiveLogExportSelection(logs: [log], imported: []),
                                  scope: .single(log.id))
        }
    }
}
#endif
