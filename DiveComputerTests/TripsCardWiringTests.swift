//
//  TripsCardWiringTests.swift
//  DiveComputerTests
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§10·§11) — 화면 연결과 문구.
//
//  고정하는 계약:
//   W1  (버튼은 잘리지 않고 세로로 물러난다) 여행 목록은 **저장된 여행만** 그린다(TripResolver.summaries) — 휴리스틱 묶음은 제안 카드로만 나오고, 묶기/닫기만 저장한다.
//       2.2 초판 이름도 목록을 열 때 저절로 여행이 되지 않는다 — 제안의 이름으로만(리뷰 2026-09-27).
//       상세는 저장된 여행 id로 찾는다. 이름 바꾸기·다이브 추가·빼기·나누기·합치기·해제가 모두 TripLibrary 조작을 거친다.
//   W2  공유 이미지의 자격증 번호는 스위치(기본 꺼짐, @AppStorage로 기억)를 거쳐서만 들어가고, 꺼져 있으면 칸 자체가 없다.
//   W3  카드 화면은 열 때 사진 정비를 거쳐 읽고(앱 시작 정비는 TripsCardMigrationTests), 사진 안내 문구·동기화는 게이트를 따른다.
//   W4  이 레인이 추가한 문자열 키는 모두 화면이 쓴다(문구 자체는 TripsCardStringsTests).
//

import XCTest
@testable import DiveComputer

final class TripsCardWiringTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    // MARK: - W1 trips

    func testW1_theTripListDrawsOnlySavedTripsAndSavesOnlyOnAcceptOrDismiss() throws {
        let views = compact(try source("DiveComputer/TripViews.swift"))
        let list = try slice(views, from: "struct TripListSections: View {", to: "struct TripSuggestionItem: Identifiable {")
        XCTAssertTrue(list.contains("let summaries = TripResolver.summaries(library: library, logs: logs)"),
                      "여행 목록은 저장된 여행에서만 만든다")
        XCTAssertFalse(views.contains("TripGrouping.group("),
                       "화면이 휴리스틱 묶음을 여행으로 그리면 안 된다 — 묶음은 TripSuggestions를 거쳐 제안으로만")
        XCTAssertTrue(list.contains("TripSuggestions.compute(logs: logs, library: library,"))
        XCTAssertTrue(list.contains("@AppStorage(TripStore.key) private var libraryData: Data = Data()"))
        let accept = try slice(list, from: "private func accept(_ suggestion: TripSuggestion)", to: "private func dismiss(")
        XCTAssertTrue(accept.contains("guard updated.accept(suggestion, now: Date()) != nil else { return }"))
        XCTAssertTrue(accept.contains("TripStore.commit(updated, to: $libraryData)"))
        let dismiss = String(list[try XCTUnwrap(list.range(of: "private func dismiss(_ suggestion: TripSuggestion)")).lowerBound...])
        XCTAssertTrue(dismiss.contains("updated.dismiss(suggestion, now: Date())"))
        // 제안 카드의 두 버튼과 미리보기 화면의 두 버튼만 저장한다 — 이 밖에 accept/dismiss를 부르는 곳이 없다.
        XCTAssertEqual(views.components(separatedBy: ".accept(").count - 1, 2)
        XCTAssertEqual(views.components(separatedBy: ".dismiss(").count - 1, 2)
        // 미리보기는 열어 둔 사이 바뀐 제안의 최신 모양(current)으로 저장한다 — 그사이 이어진 다이브를 빠뜨리지 않게.
        let preview = try slice(views, from: "struct TripSuggestionPreview: View {", to: "struct TripDetailView: View {")
        XCTAssertTrue(preview.contains(".first { $0.id == suggestion.id }"))
        XCTAssertTrue(preview.contains("guard updated.accept(current, now: Date()) != nil else { return }"))
        XCTAssertTrue(preview.contains("updated.dismiss(current, now: Date())"))
    }

    func testW1_detailFollowsTheSavedTripAndEditsGoThroughTheLibrary() throws {
        let views = compact(try source("DiveComputer/TripViews.swift"))
        let detail = try slice(views, from: "struct TripDetailView: View {", to: "struct TripDivePickerSheet: View {")
        XCTAssertTrue(detail.contains("let tripID: UUID"))
        XCTAssertTrue(detail.contains("if let trip = library.trip(withID: tripID), let summary = summaries.first(where: { $0.id == tripID })"))
        for call in ["$0.rename(tripID, to: draftName)", "$0.addDives(ids, to: tripID)",
                     "$0.removeDives([diveID], from: tripID, now: Date())",
                     "$0.split(tripID, at: log.id, diveDates: TripResolver.diveDates(viewModel.logs), now: Date())",
                     "$0.merge(previous, into: tripID)", "$0.merge(next, into: tripID)",
                     "$0.deleteTrip(tripID, now: Date())"] {
            XCTAssertTrue(detail.contains(call), "상세 화면 조작이 빠졌다: \(call)")
        }
        XCTAssertTrue(detail.contains("if isLast { confirmUngroup = true }"),
                      "보이는 마지막 다이브를 빼면 여행이 없어진다 — 해제 확인을 거친다")
        let list = try slice(views, from: "struct TripListSections: View {", to: "struct TripSuggestionItem: Identifiable {")
        XCTAssertTrue(list.contains("updated.createTrip(name: name, diveIDs: ids, origin: .manual, now: Date())"),
                      "새 여행은 직접 만든 여행(.manual)")
    }

    /// 옛 이름 맵은 읽기만 하고, 목록을 여는 것만으로 여행을 저장하지 않는다(결정 §11, 리뷰 2026-09-27) — 이름은 제안의 힌트로만.
    func testW1_theLegacyNameMapIsReadOnlyAndNeverSavedWithoutATap() throws {
        let views = compact(try source("DiveComputer/TripViews.swift"))
        XCTAssertFalse(views.contains("TripNameStore.save("), "옛 이름 맵을 다시 쓰지 않는다 — 사용자가 입력한 이름의 원본")
        XCTAssertFalse(views.contains("TripNameStore.settingName("), "이름 바꾸기는 승인한 여행(TripLibrary.rename)이 맡는다")
        XCTAssertFalse(views.contains("legacyNamesData ="), "옛 맵의 @AppStorage 바인딩에 쓰지 않는다")
        XCTAssertFalse(views.contains("TripLegacyNameMigration"), "초판 이름을 목록을 열 때 여행으로 옮기던 이전이 돌아왔다")
        XCTAssertFalse(views.contains(".task(id: logs.count)"), "목록이 나타날 때 저장하는 길")
        let list = try slice(views, from: "struct TripListSections: View {", to: "struct TripSuggestionItem: Identifiable {")
        XCTAssertTrue(list.contains("legacyNames: TripNameStore.decode(legacyNamesData))"), "옛 이름은 제안의 힌트로 쓰인다")
        // 목록이 저장소에 쓰는 곳은 새 여행 만들기·묶기·닫기 셋뿐이다.
        XCTAssertEqual(list.components(separatedBy: "TripStore.commit(").count - 1, 3)
    }

    /// 버튼 글자는 잘리지 않는다(오너 상시 규칙) — 가로에 들어가지 않으면(de '묶기' = 'Zusammenfassen' × 큰 글자) 세로로.
    func testW1_suggestionButtonsFallBackToAColumnInsteadOfTruncating() throws {
        let views = compact(try source("DiveComputer/TripViews.swift"))
        let row = try slice(views, from: "struct TripSuggestionRow: View {", to: "struct TripSuggestionPreview: View {")
        XCTAssertTrue(row.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.sm) { acceptButton(fill: false) dismissButton(fill: false) } VStack(alignment: .leading, spacing: DiveSpacing.sm) { acceptButton(fill: true) dismissButton(fill: true) } }"))
        XCTAssertFalse(row.contains("lineLimit(1)"), "버튼 글자에 한 줄 제한을 걸면 긴 로케일에서 잘린다")
        let preview = try slice(views, from: "struct TripSuggestionPreview: View {", to: "struct TripDetailView: View {")
        XCTAssertTrue(preview.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.md) { dismissButton(current) acceptButton(current) } VStack(spacing: DiveSpacing.sm) { acceptButton(current) dismissButton(current) } }"))
    }

    // MARK: - W2 cert number in the share image

    func testW2_shareImageIncludesTheNumberOnlyThroughTheRememberedSwitch() throws {
        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        let image = try slice(view, from: "struct DiverCardShareImage: View {", to: "struct DiverCardShareSheet: View {")
        XCTAssertTrue(image.contains("certNumber: DiverCardSharePreferences.sharedCertNumber(profile.certNumber, include: includeCertNumber)"))
        XCTAssertTrue(image.contains("showsCertNumber: includeCertNumber)"), "꺼져 있으면 번호 칸 자체가 없다")
        XCTAssertFalse(image.contains("DiverCardText.certNumber(profile.certNumber)"), "번호를 스위치 없이 넣는 옛 경로")
        let sheet = try slice(view, from: "struct DiverCardShareSheet: View {", to: "#endif")
        XCTAssertTrue(sheet.contains("@AppStorage(DiverCardSharePreferences.includeCertNumberKey) private var includeCertNumber = DiverCardSharePreferences.includeCertNumberDefault"),
                      "마지막 선택을 기억한다 — 기본값은 단일 소스")
        XCTAssertTrue(sheet.contains("includeCertNumber: includeCertNumber && hasCertNumber"))
        XCTAssertTrue(sheet.contains(".onChange(of: includeCertNumber) { _, _ in render() }"), "스위치를 바꾸면 미리보기가 따라간다")
        let face = try slice(view, from: "struct DiverCardFace: View", to: "struct DiverCardView: View")
        XCTAssertTrue(face.contains("if showsCertNumber { field(label: \"diver_card.cert_number\".localized, value: certNumber) }"))
        XCTAssertTrue(face.contains("if showsCertNumber, let certNumber {"), "VoiceOver도 빠진 번호를 읽지 않는다")
        XCTAssertTrue(face.contains("var showsCertNumber: Bool = true"), "화면·전체 화면 카드는 번호를 그대로 보여 준다")
    }

    // MARK: - W3 photos

    func testW3_cardScreenRunsMaintenanceAndFollowsTheGate() throws {
        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        XCTAssertTrue(view.contains(".task { await reload() }"))
        XCTAssertTrue(view.contains("DiverCardPhotoStore.maintainStoredPhotos()"))
        XCTAssertTrue(view.contains("Text(DiverCardCloudSync.recordTypeDeployed ? \"diver_card.photos_cloud_note\".localized : \"diver_card.photos_local_note\".localized)"))
        XCTAssertTrue(view.contains("viewModel.syncDiverCardPhotoToCloud(side)"))
        XCTAssertTrue(view.contains("if photos[side] == nil { viewModel.deleteDiverCardPhotoFromCloud(side) }"))
        let sync = compact(try source("DiveComputer/DiverCardCloudSync.swift"))
        XCTAssertTrue(sync.contains("DiverCardCloudSync.recordTypeDeployed && captureDataWorkContext() != nil && !AccountDataOwnership.rejectedForeignCloudRecord"),
                      "게이트 + 데이터 접근 + 소유자 확인이 모두 된 때만 올린다")
    }

    // MARK: - W4 keys in use

    func testW4_everyNewKeyIsUsedBySource() throws {
        let views = try source("DiveComputer/TripViews.swift") + (try source("DiveComputer/DiverCardView.swift"))
        for key in TripsCardStringsTests.newKeys {
            XCTAssertTrue(views.contains("\"\(key)\""), "쓰이지 않는 새 키: \(key)")
        }
    }
}
