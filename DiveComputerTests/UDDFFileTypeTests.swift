//
//  UDDFFileTypeTests.swift
//  DiveComputerTests
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §9) — `.uddf` 파일 형식의 정식 선언과 파일 열기.
//
//  고정하는 것
//  - 빌드된 앱의 Info.plist(UTImportedTypeDeclarations · CFBundleDocumentTypes · LSSupportsOpeningDocumentsInPlace)가
//    단일 권위 `UDDFFileType`의 상수와 같다 — 저장소의 DiveComputerInfo.plist가 아니라 **실제로 병합된** 번들을 읽는다.
//  - 확장자·MIME·식별자 리터럴은 UDDFFileType.swift 한 곳에만 있다.
//  - 파일 앱·공유 시트로 연 URL은 WindowGroup에서 받고, 메인 화면이 저장소가 준비된 뒤 같은 가져오기 흐름으로 처리한다.
//  - Inbox 사본만 지운다(원본은 절대 지우지 않는다).
//  - DiveCore가 내보낸 .uddf 파일을 파일 열기와 같은 경로(UDDFImportRunner)로 다시 읽으면 시각·프로파일·기체·장소·메모가 같다.
//

import XCTest
import UniformTypeIdentifiers
@testable import DiveComputer

final class UDDFFileTypeTests: XCTestCase {

    // MARK: - Source helpers (#filePath는 헬퍼에만)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 뺀 소스 — 금지 문구를 인용한 주석이 계약 검사를 속이지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("UDDFFileTypeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - Declaration (built bundle)

    private func declaration(in info: [String: Any]) throws -> [String: Any] {
        let imported = try XCTUnwrap(info["UTImportedTypeDeclarations"] as? [[String: Any]], "UTImportedTypeDeclarations가 없다")
        return try XCTUnwrap(imported.first { $0["UTTypeIdentifier"] as? String == UDDFFileType.identifier },
                             "\(UDDFFileType.identifier) 선언이 없다")
    }

    private func assertDeclarationMatchesTheAuthority(_ info: [String: Any], _ label: String) throws {
        let decl = try declaration(in: info)
        XCTAssertEqual(decl["UTTypeConformsTo"] as? [String], [UDDFFileType.conformsTo], "\(label): UDDF는 XML 문서다")
        XCTAssertEqual(decl["UTTypeDescription"] as? String, UDDFFileType.typeDescription, label)
        XCTAssertEqual(decl["UTTypeReferenceURL"] as? String, UDDFFileType.referenceURL, label)
        let tags = try XCTUnwrap(decl["UTTypeTagSpecification"] as? [String: Any], label)
        XCTAssertEqual(tags["public.filename-extension"] as? [String], [UDDFFileType.fileExtension], label)
        XCTAssertEqual(tags["public.mime-type"] as? [String], [UDDFFileType.mimeType], label)
        XCTAssertFalse((tags["public.mime-type"] as? [String] ?? []).contains("application/xml"),
                       "\(label): application/xml을 UDDF 태그로 쓰면 모든 XML이 UDDF가 된다")

        // 형식의 주인은 이 앱이 아니다 — Exported가 아니라 Imported.
        let exported = (info["UTExportedTypeDeclarations"] as? [[String: Any]]) ?? []
        XCTAssertFalse(exported.contains { $0["UTTypeIdentifier"] as? String == UDDFFileType.identifier },
                       "\(label): 남의 형식을 소유한다고 선언했다")

        let docTypes = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]], "\(label): CFBundleDocumentTypes가 없다")
        let doc = try XCTUnwrap(docTypes.first { ($0["LSItemContentTypes"] as? [String])?.contains(UDDFFileType.identifier) == true },
                                "\(label): 파일 앱·공유 시트에서 .uddf를 DiveCore로 열 수 없다")
        XCTAssertEqual(doc["CFBundleTypeName"] as? String, UDDFFileType.documentTypeName, label)
        XCTAssertEqual(doc["CFBundleTypeRole"] as? String, "Viewer", "\(label): 가져오기만 한다 — 편집자가 아니다")
        XCTAssertEqual(doc["LSHandlerRank"] as? String, "Default", label)
        // 문서 형식을 선언한 앱은 제자리 열기 여부를 밝혀야 한다(ITMS-90737). 제자리 열기 → 보안 범위 접근으로 읽는다.
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true, label)
    }

    func testBuiltAppDeclaresTheUDDFTypeExactlyAsTheAuthority() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(Bundle.main.bundleIdentifier, "furyus.dev.DiveComputer1", "테스트 호스트가 앱이 아니면 이 검사는 의미가 없다")
        try assertDeclarationMatchesTheAuthority(info, "빌드된 앱")
        // 생성된 키가 그대로 병합됐는지(INFOPLIST_FILE을 붙이면서 생성 Info.plist를 잃지 않았다).
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "DiveCore")
        XCTAssertEqual(info["NSSupportsLiveActivities"] as? Bool, true)
    }

    func testSourcePlistMatchesTheAuthorityAndIsWiredToTheAppTargetOnly() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("DiveComputerInfo.plist"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        try assertDeclarationMatchesTheAuthority(plist, "DiveComputerInfo.plist")
        let project = try source("DiveComputer.xcodeproj/project.pbxproj")
        XCTAssertEqual(project.components(separatedBy: "INFOPLIST_FILE = DiveComputerInfo.plist;").count - 1, 2,
                       "iPhone 앱 타깃의 Debug·Release 두 구성에만")
        // 동기화 폴더(DiveComputer/) 밖에 있어야 한다 — 안에 두면 리소스로도 복사돼 Info.plist가 둘이 된다.
        XCTAssertFalse(FileManager.default.fileExists(atPath: repoRoot().appendingPathComponent("DiveComputer/DiveComputerInfo.plist").path))
    }

    func testSystemResolvesTheExtensionAndMIMEToTheDeclaredType() throws {
        let byExtension = try XCTUnwrap(UTType(filenameExtension: UDDFFileType.fileExtension))
        XCTAssertEqual(byExtension.identifier, UDDFFileType.identifier, "설치된 앱의 선언이 .uddf 확장자를 차지해야 한다")
        XCTAssertTrue(byExtension.conforms(to: .xml))
        XCTAssertFalse(byExtension.isDynamic)
        XCTAssertEqual(UTType(mimeType: UDDFFileType.mimeType)?.identifier, UDDFFileType.identifier)
        XCTAssertEqual(UDDFFileType.declaredType.preferredFilenameExtension, UDDFFileType.fileExtension)
        XCTAssertEqual(UDDFFileType.declaredType.preferredMIMEType, UDDFFileType.mimeType)
        XCTAssertEqual(UTType(mimeType: "application/xml"), .xml, "일반 XML은 여전히 public.xml이다")
        // 가져오기 선택기: 선언한 형식이 맨 앞, XML·임의 데이터도 고를 수 있다(내용이 UDDF가 아니면 파서가 거절).
        let importable = UDDFFileType.importableContentTypes
        XCTAssertEqual(importable.first?.identifier, UDDFFileType.identifier)
        XCTAssertTrue(importable.contains(.xml))
        XCTAssertTrue(importable.contains(.data))
    }

    /// 확장자·MIME·식별자는 한 곳에서만 — 선택기와 내보내기와 선언이 서로 다른 문자열을 쓰는 일이 없게.
    func testExtensionMIMEAndIdentifierLiteralsLiveOnlyInTheAuthority() throws {
        let dir = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "소스 폴더를 못 찾으면 검사가 아무것도 안 하고 통과한다")
        var offenders: [String] = []
        var authoritySeen = false
        for url in files {
            // XML 루트 요소 이름 비교(<uddf>)는 파일 형식이 아니다 — 파서의 그 한 줄만 뺀다.
            let text = compact(try String(contentsOf: url, encoding: .utf8)).components(separatedBy: "\n")
                .filter { !(url.lastPathComponent == "UDDFImporter.swift" && $0.contains("guard name == \"uddf\" else {")) }
                .joined(separator: "\n")
            let hits = ["\"uddf\"", "\"application/x-uddf\"", "\"org.uddf.uddf\"", "filenameExtension: \"", "\".uddf\""]
                .filter { text.contains($0) }
            if url.lastPathComponent == "UDDFFileType.swift" {
                authoritySeen = hits.contains("\"uddf\"") && hits.contains("\"application/x-uddf\"") && hits.contains("\"org.uddf.uddf\"")
            } else if !hits.isEmpty {
                offenders.append("\(url.lastPathComponent): \(hits)")
            }
        }
        XCTAssertTrue(authoritySeen, "권위 파일을 찾지 못했다(자기 확인)")
        XCTAssertTrue(offenders.isEmpty, "UDDF 확장자·MIME 리터럴이 권위 밖에 있다: \(offenders)")
        XCTAssertEqual(DiveLogExportFormat.uddf.fileExtension, UDDFFileType.fileExtension)
        let view = compact(try source("DiveComputer/DataExportView.swift"))
        XCTAssertTrue(view.contains("allowedContentTypes: UDDFFileType.importableContentTypes,"))
        XCTAssertFalse(view.contains("enum UDDFFileTypes"), "옛 동적 형식 목록이 남아 있다")
    }

    // MARK: - URL judgement & Inbox

    func testIsUDDFJudgesFileURLsByExtension() {
        XCTAssertTrue(UDDFFileType.isUDDF(URL(fileURLWithPath: "/tmp/Trip.uddf")))
        XCTAssertTrue(UDDFFileType.isUDDF(URL(fileURLWithPath: "/tmp/Trip.UDDF")), "대소문자 무시")
        XCTAssertFalse(UDDFFileType.isUDDF(URL(fileURLWithPath: "/tmp/Trip.xml")))
        XCTAssertFalse(UDDFFileType.isUDDF(URL(fileURLWithPath: "/tmp/uddf")))
        XCTAssertFalse(UDDFFileType.isUDDF(URL(string: "divecore://widget/nofly")!), "위젯 딥링크는 파일이 아니다")
        XCTAssertFalse(UDDFFileType.isUDDF(URL(string: "https://example.com/a.uddf")!), "원격 URL은 받지 않는다")
        XCTAssertTrue(UDDFFileType.hasUDDFExtension("DiveCore-Logs-2026-09-27.uddf"))
        XCTAssertFalse(UDDFFileType.hasUDDFExtension("DiveCore-Logs-2026-09-27.csv"))
    }

    func testOnlyAnInboxCopyInsideTheAppContainerIsRemoved() throws {
        let docs = try tempDir().appendingPathComponent("Documents", isDirectory: true)
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appendingPathComponent("Trip.uddf")
        let original = docs.appendingPathComponent("Trip.uddf")
        let elsewhere = try tempDir().appendingPathComponent("Trip.uddf")
        for url in [copy, original, elsewhere] { try Data("<uddf/>".utf8).write(to: url) }

        XCTAssertTrue(UDDFFileType.isInboxCopy(copy, documentsDirectory: docs))
        XCTAssertFalse(UDDFFileType.isInboxCopy(original, documentsDirectory: docs))
        XCTAssertFalse(UDDFFileType.isInboxCopy(elsewhere, documentsDirectory: docs), "파일 앱의 제자리 원본")
        XCTAssertFalse(UDDFFileType.isInboxCopy(copy, documentsDirectory: nil))
        XCTAssertFalse(UDDFFileType.isInboxCopy(inbox.appendingPathComponent("Nested/Trip.uddf"), documentsDirectory: docs),
                       "Inbox 바로 아래 파일만")

        for url in [copy, original, elsewhere] { UDDFFileType.removeIfInboxCopy(url, documentsDirectory: docs) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "Inbox 사본은 가져온 뒤 지운다")
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.path), "원본은 절대 지우지 않는다")
    }

    // MARK: - Document open queue & decision

    func testInboxAcceptsOnlyUDDFFilesOnceEachInOrder() {
        let inbox = UDDFOpenInbox()
        let a = URL(fileURLWithPath: "/tmp/a.uddf"), b = URL(fileURLWithPath: "/tmp/b.UDDF")
        XCTAssertFalse(inbox.receive(URL(string: "divecore://widget/nofly")!))
        XCTAssertFalse(inbox.receive(URL(fileURLWithPath: "/tmp/a.csv")))
        XCTAssertTrue(inbox.receive(a))
        XCTAssertTrue(inbox.receive(b))
        XCTAssertTrue(inbox.receive(a), "같은 파일을 두 번 열어도 한 번만 가져온다")
        XCTAssertEqual(inbox.pending, [a, b])
        XCTAssertEqual(inbox.takeNext(), a)
        XCTAssertEqual(inbox.takeNext(), b)
        XCTAssertNil(inbox.takeNext())
    }

    func testDocumentOpenStepTable() {
        let states: [ImportedLogsLoadState] = [.idle, .loading, .loaded, .unreadable]
        for hasPending in [false, true] {
            for isImporting in [false, true] {
                for ready in [false, true] {
                    for state in states {
                        for retried in [false, true] {
                            let step = UDDFDocumentOpen.step(hasPending: hasPending, isImporting: isImporting,
                                                             dataAccessReady: ready, loadState: state, retriedLoad: retried)
                            let expected: UDDFDocumentOpen.Step
                            if !hasPending || isImporting || !ready {
                                expected = .wait
                            } else {
                                switch state {
                                case .loaded: expected = .run
                                case .loading: expected = .wait
                                case .idle: expected = .loadStore
                                case .unreadable: expected = retried ? .fail : .loadStore
                                }
                            }
                            XCTAssertEqual(step, expected, "pending=\(hasPending) importing=\(isImporting) ready=\(ready) \(state) retried=\(retried)")
                        }
                    }
                }
            }
        }
    }

    func testImportFlowOutcomesAreHonestAboutWhatChanged() throws {
        let dive = ImportedDiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), duration: 1800, maxDepth: 18)
        let parsed = UDDFImportResult(generatorName: "g", dives: [dive], unreadableDiveCount: 0, fileWasIncomplete: false)
        let notReady = UDDFImportFlow.outcome(parsed: .success(parsed)) { _ in nil }
        XCTAssertTrue(notReady.failed, "저장소가 준비되지 않으면 아무것도 바꾸지 않았다고 말한다")
        XCTAssertEqual(notReady.message, "import.error.not_ready".localized)
        let bad = UDDFImportFlow.outcome(parsed: .failure(.notUDDF)) { _ in XCTFail("오류 파일은 병합하지 않는다"); return nil }
        XCTAssertTrue(bad.failed)
        XCTAssertEqual(bad.message, UDDFImportError.notUDDF.messageKey.localized)
        var merged: [ImportedDiveLog] = []
        let ok = UDDFImportFlow.outcome(parsed: .success(parsed)) { merged = $0; return (added: 1, duplicates: 0) }
        XCTAssertFalse(ok.failed)
        XCTAssertEqual(merged, [dive])
        XCTAssertEqual(ok.title, UDDFImportOutcomeText.title(added: 1, duplicates: 0))

        XCTAssertNil(UDDFImportFlow.combined([]))
        XCTAssertEqual(UDDFImportFlow.combined([bad]), bad)
        let both = try XCTUnwrap(UDDFImportFlow.combined([bad, ok]))
        XCTAssertEqual(both.title, ok.title, "하나라도 가져왔으면 결과 제목")
        XCTAssertFalse(both.failed)
        XCTAssertTrue(both.message.contains(bad.message) && both.message.contains(ok.message))
        XCTAssertTrue(try XCTUnwrap(UDDFImportFlow.combined([bad, notReady])).failed)
    }

    /// 받는 곳(WindowGroup — 차가운 시작에도 있다)과 처리하는 곳(메인 화면)이 연결돼 있고, 두 가져오기 길이 한 흐름을 쓴다.
    func testOpenURLIsReceivedAtTheWindowAndImportedByTheMainScreen() throws {
        let content = compact(try source("DiveComputer/ContentView.swift"))
        let app = try XCTUnwrap(content.range(of: "struct DiveComputerApp: App {"))
        let root = try XCTUnwrap(content.range(of: "struct RootView: View {"))
        let receive = try XCTUnwrap(content.range(of: ".onOpenURL { url in _ = UDDFOpenInbox.shared.receive(url) }"),
                                    "파일 열기 URL을 받는 곳이 없다")
        XCTAssertTrue(app.upperBound < receive.lowerBound && receive.lowerBound < root.lowerBound,
                      "WindowGroup(앱 본문)에서 받아야 차가운 시작의 URL을 놓치지 않는다")
        let mainApp = try XCTUnwrap(content.range(of: "private var mainApp: some View {"))
        let renewal = try XCTUnwrap(content.range(of: "private var renewalTabs: some View {"))
        let handler = try XCTUnwrap(content.range(of: ".modifier(UDDFDocumentOpenModifier(viewModel: viewModel))"))
        XCTAssertTrue(mainApp.upperBound < handler.lowerBound && handler.lowerBound < renewal.lowerBound,
                      "처리는 메인 화면(두 탭 구성 모두를 감싸는 mainApp)에서 — 페이월·로그인 화면에서는 가져오지 않는다")
        XCTAssertEqual(content.components(separatedBy: "UDDFDocumentOpenModifier(").count - 1, 1)

        let view = compact(try source("DiveComputer/DataExportView.swift"))
        XCTAssertTrue(view.contains("let outcome = await UDDFImportFlow.run(url: url, viewModel: viewModel, discardInboxCopy: false)"),
                      "선택기 경로는 원본을 지우지 않는다")
        XCTAssertTrue(view.contains("let outcome = await UDDFImportFlow.run(url: url, viewModel: viewModel, discardInboxCopy: true)"),
                      "파일 열기 경로는 Inbox 사본을 지운다")
        XCTAssertTrue(view.contains("return outcome(parsed: parsed) { viewModel.mergeImportedDives($0) }"),
                      "병합은 뷰모델의 게이트(canModifyImportedLogs)를 거친다")
        XCTAssertTrue(view.contains("let scoped = url.startAccessingSecurityScopedResource()"), "제자리 파일은 보안 범위 접근으로 읽는다")
        XCTAssertTrue(view.contains("NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url"))
    }

    // MARK: - Round trip through the file (export → .uddf file → document-open reader)

    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000.25)

    private func scubaLog() -> DiveLog {
        var log = DiveLog(date: t0, maxDepth: 24.37, avgDepth: 13.81, duration: 2900, avgSAC: 15.2,
                          startBar: 210, endBar: 70,
                          tankConfig: TankConfig(tankType: .nitrox, volumeLiters: 12, startBar: 210, oxygenPercent: 32),
                          location: "Seogwipo — Munseom & \"Beomseom\"",
                          entryPoint: DiveCoordinate(latitude: 33.2267891, longitude: 126.5670123),
                          waterTempMin: 18.6, waterTempMax: 22.4, waterTempAvg: 20.1, diveMode: .scuba)
        log.pressureUserEntered = true
        log.buddy = "Min-ji"
        log.note = "Soft corals <3\n  Strong current at 18 m, turned early"
        log.routeSamples = [0, 2, 4, 7, 10, 11, 12, 20, 2890, 2900].enumerated().map { i, t in
            DiveRouteSample(t: t, heading: 90, depth: [0, 1.2, 3.55, 8, 12.25, 15, 18.75, 24.37, 5, 0][i],
                            dx: 0, dy: 0, activity: 0.1)
        }
        return log
    }

    func testExportedUDDFFileReimportsThroughTheDocumentOpenReaderWithIdenticalValues() async throws {
        let log = scubaLog()
        let second: DiveLog = {
            var l = scubaLog()
            l.id = UUID()
            l.date = t0.addingTimeInterval(3 * 3600)
            l.tankConfig = TankConfig(tankType: .air, volumeLiters: 10, startBar: 200, oxygenPercent: 21)
            l.location = "Jigwido"
            l.entryPoint = DiveCoordinate(latitude: 33.23, longitude: 126.58)
            l.note = "Second dive"
            return l
        }()
        let output = try DiveLogExportFile.write(selection: DiveLogExportSelection(logs: [log, second], imported: []),
                                                 format: .uddf, scope: .all, appVersion: "2.2 (154)", now: t0, timeZone: seoul)
        XCTAssertTrue(UDDFFileType.isUDDF(output.url), "내보낸 파일이 파일 열기가 받는 형식이다")
        XCTAssertEqual(UTType(filenameExtension: output.url.pathExtension)?.identifier, UDDFFileType.identifier)

        // 다른 시간대의 기기에서 열어도 파일의 오프셋을 따른다.
        let parsed = await UDDFImportRunner.parse(url: output.url)
        let result: UDDFImportResult
        switch parsed {
        case .success(let r): result = r
        case .failure(let e): return XCTFail("다시 읽지 못했다: \(e)")
        }
        XCTAssertEqual(result.generatorName, "DiveCore")
        XCTAssertEqual(result.unreadableDiveCount, 0)
        XCTAssertFalse(result.fileWasIncomplete)
        XCTAssertEqual(result.dives.count, 2)
        for (src, back) in zip([log, second], result.dives) {
            // 시각 — 파일은 초 단위다(소수 초는 규격에 없다).
            XCTAssertEqual(back.date.timeIntervalSince1970, src.date.timeIntervalSince1970.rounded(.down), accuracy: 0.0005)
            XCTAssertEqual(back.duration, src.duration)
            // 프로파일 — 각 샘플의 t와 수심(0.01 m 단위로 쓴다).
            let expected = try XCTUnwrap(src.routeSamples)
            XCTAssertEqual(back.samples.map(\.t), expected.map { Double($0.t) })
            XCTAssertEqual(back.samples.map(\.depth), expected.map { ($0.depth * 100).rounded() / 100 })
            XCTAssertEqual(back.maxDepth, src.maxDepth, accuracy: 0.005)
            // 기체
            XCTAssertEqual(back.oxygenPercent, Double(DiveLogExportFormatting.oxygenPercent(src.tankConfig)))
            XCTAssertEqual(back.heliumPercent, 0)
            XCTAssertEqual(back.gasLabel, DiveLogExportFormatting.gasName(oxygenPercent: DiveLogExportFormatting.oxygenPercent(src.tankConfig)))
            XCTAssertEqual(try XCTUnwrap(back.tankVolumeLiters), src.tankConfig.volumeLiters, accuracy: 0.001)
            // 장소
            XCTAssertEqual(back.siteName, src.location)
            XCTAssertEqual(try XCTUnwrap(back.latitude), try XCTUnwrap(src.entryPoint?.latitude), accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(back.longitude), try XCTUnwrap(src.entryPoint?.longitude), accuracy: 1e-6)
            // 메모 — 줄 단위(UDDF para), 앞뒤 공백은 para가 버린다.
            XCTAssertEqual(back.notes, src.note.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n"))
            XCTAssertEqual(back.buddy, src.buddy)
            XCTAssertEqual(back.sourceName, "DiveCore")
            XCTAssertEqual(back.sourceFileName, output.url.lastPathComponent)
        }
        XCTAssertEqual(result.dives.first?.notes, "Soft corals <3\nStrong current at 18 m, turned early")
    }
}
