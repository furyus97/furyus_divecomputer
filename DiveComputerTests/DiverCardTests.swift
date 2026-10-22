//
//  DiverCardTests.swift
//  DiveComputerTests
//
//  2.2 (lane F) — 다이버 카드.
//
//  고정하는 계약:
//   D1  UserProfile의 새 필드(certNumber·certDate)는 2.1 저장본(두 키 없음)을 그대로 읽는다 — decodeIfPresent.
//       취득일은 달력 날짜(그날 12:00 UTC)로 저장하고 UTC로 찍는다 — 어느 시간대에서 고르고 보아도 같은 날짜.
//   D2  두 필드는 CloudKit 레코드에 **실리지 않는다**(프로덕션 스키마에 없다 — 실리면 프로필 업로드 전체가 거부된다),
//       그리고 더 최신 클라우드 프로필을 채택해도 사라지지 않는다(from(record:)가 로컬 값으로 시드).
//   D3  편집 적용: 이 화면이 다루지 않는 필드는 보존, 이름·단체·등급이 바뀔 때만 '클라우드 변경'.
//   D4  다이브 이력 계산 — 값이 없으면 nil(0을 측정값처럼 찍지 않는다), 프리다이빙 기록은 실측만.
//   D5  카드 사진: 기기 백업 **포함**(오너 결정 2026-09-27 §10 — 초판의 '백업 제외'를 의도적으로 뒤집었다) + 폴더째 삭제,
//       계정 삭제·빈 저장소 판정이 사진 저장소를 소비한다. 삭제 실패는 throw — 화면은 지워졌을 때만 사진을 뺀다.
//       초판이 단 백업 제외 표시는 저장이 지우고, 그 표시를 지우지 못해도 사진은 남긴다.
//   D6  새 문자열은 14개 로케일 전부, 개수 문구는 .stringsdict + locale.
//

import XCTest
import UIKit
import CloudKit
@testable import DiveComputer

final class DiverCardTests: XCTestCase {

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다(CLAUDE.md).
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 전체 줄 주석을 빼고 공백을 하나로 — 주석이 인용한 코드에 테스트가 속지 않게.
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

    // MARK: - D1 legacy decode

    /// 2.1(150) 빌드가 UserDefaults에 쓴 모양 그대로 — certNumber/certDate 키가 없다.
    func testD1_buildTwoOneProfileDecodesWithEmptyCardFields() throws {
        let json = """
        {"diverName":"Kim Dive","certLevel":"Advanced Open Water","certAgency":"PADI","emergencyContact":"010",
         "emergencyNumber":"119","insuranceProvider":"DAN","insuranceNumber":"D-1","bloodType":"A+",
         "medicalNotes":"none","updatedAt":780000000}
        """
        let p = try JSONDecoder().decode(UserProfile.self, from: Data(json.utf8))
        XCTAssertEqual(p.diverName, "Kim Dive")
        XCTAssertEqual(p.certAgency, "PADI")
        XCTAssertEqual(p.bloodType, "A+", "기존 필드는 그대로 남는다")
        XCTAssertEqual(p.updatedAt, Date(timeIntervalSinceReferenceDate: 780000000))
        XCTAssertEqual(p.certNumber, "", "2.1 저장본에는 번호가 없다 — 빈 값")
        XCTAssertNil(p.certDate, "2.1 저장본에는 날짜가 없다 — nil")
    }

    func testD1_cardFieldsRoundTrip() throws {
        var p = UserProfile()
        p.certNumber = "OW-12345"
        p.certDate = Date(timeIntervalSinceReferenceDate: 700000000)
        let decoded = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded.certNumber, "OW-12345")
        XCTAssertEqual(decoded.certDate, p.certDate)
    }

    /// 리뷰 F1 — 서울에서 고른 '2019년 6월 15일'이 호놀룰루·칸쿤에서 '6월 14일'로 보이던 결함.
    /// 여러 시간대에서 하루의 처음·중간·끝에 고른 값을 저장하고, 모든 시간대의 편집기로 되돌려 본다.
    func testD1_certDateIsTheSameCalendarDayInEveryTimeZone() throws {
        let zones = ["Asia/Seoul", "Pacific/Honolulu", "America/Cancun", "Europe/Berlin",
                     "Pacific/Kiritimati", "Pacific/Pago_Pago"]   // UTC+14 · UTC−11 — 가장 먼 두 끝
        let en = Locale(identifier: "en_US")
        for pickZoneID in zones {
            let pickZone = try XCTUnwrap(TimeZone(identifier: pickZoneID))
            var pickCal = Calendar(identifier: .gregorian)
            pickCal.timeZone = pickZone
            for (hour, minute) in [(0, 5), (10, 0), (23, 55)] {
                let picked = try XCTUnwrap(pickCal.date(from: DateComponents(year: 2019, month: 6, day: 15,
                                                                             hour: hour, minute: minute)))
                let stored = DiverCertDate.storedValue(fromPicked: picked, in: pickZone)
                XCTAssertEqual(DiverCardText.certDate(stored, locale: en), "Jun 15, 2019", "\(pickZoneID) \(hour):\(minute)")
                for viewZoneID in zones {
                    let viewZone = try XCTUnwrap(TimeZone(identifier: viewZoneID))
                    var viewCal = Calendar(identifier: .gregorian)
                    viewCal.timeZone = viewZone
                    let inPicker = DiverCertDate.pickerValue(fromStored: stored, in: viewZone)
                    let ymd = viewCal.dateComponents([.year, .month, .day], from: inPicker)
                    XCTAssertEqual([ymd.year, ymd.month, ymd.day], [2019, 6, 15],
                                   "\(pickZoneID)에서 고른 날짜가 \(viewZoneID)의 편집기에서 다른 날로 보인다")
                    XCTAssertEqual(DiverCertDate.storedValue(fromPicked: inPicker, in: viewZone), stored,
                                   "편집기를 열고 저장만 해도 날짜가 움직이면 안 된다(\(viewZoneID))")
                }
            }
        }
        // 한 저장값을 서울에서 보든 호놀룰루에서 보든 같은 문자열 — 표시 시간대는 현재 시간대가 아니라 UTC 고정이다.
        XCTAssertEqual(DiverCertDate.formatStyle(locale: en).timeZone, TimeZone(secondsFromGMT: 0))

        let editor = compact(try source("DiveComputer/DiverCardView.swift"))
        XCTAssertTrue(editor.contains("edit.certDate.map { DiverCertDate.pickerValue(fromStored: $0) }"),
                      "편집기는 저장값을 현지 날짜로 되돌려 연다")
        XCTAssertTrue(editor.contains("out.certDate = hasDate ? DiverCertDate.storedValue(fromPicked: date) : nil"),
                      "편집기는 고른 날짜를 달력 날짜로 저장한다 — 시각이 붙은 순간을 그대로 저장하지 않는다")
    }

    // MARK: - D2 CloudKit

    func testD2_cardFieldsAreNeverWrittenToTheCloudRecord() {
        var p = UserProfile()
        p.diverName = "Kim"
        p.certNumber = "OW-12345"
        p.certDate = Date(timeIntervalSinceReferenceDate: 700000000)
        let record = p.toCKRecord()
        let keys = Set(record.allKeys())
        XCTAssertFalse(keys.contains("certNumber"), "프로덕션 UserProfile 스키마에 없는 필드 — 실리면 업로드 전체가 거부된다")
        XCTAssertFalse(keys.contains("certDate"))
        XCTAssertEqual(record["diverName"] as? String, "Kim", "기존 필드는 그대로 실린다")
    }

    func testD2_cloudAdoptionSeedsCardFieldsFromThisDevice() throws {
        let src = compact(try source("DiveComputer/Models+CloudKit.swift"))
        let fromRecord = try slice(src, from: "static func from(record: CKRecord) -> UserProfile?", to: "return profile }")
        XCTAssertTrue(fromRecord.contains("profile.certNumber = localForHealth.certNumber"),
                      "채택 경로가 로컬 번호를 시드하지 않으면 더 최신 클라우드 프로필 채택이 번호를 지운다")
        XCTAssertTrue(fromRecord.contains("profile.certDate = localForHealth.certDate"))
        XCTAssertFalse(src.contains("record[\"certNumber\"]"), "레코드 키로 쓰지도 읽지도 않는다")
        XCTAssertFalse(src.contains("record[\"certDate\"]"))
    }

    // MARK: - D3 edit apply

    private func sampleProfile() -> UserProfile {
        var p = UserProfile()
        p.diverName = "Kim Dive"
        p.certAgency = "PADI"
        p.certLevel = "Open Water"
        p.emergencyContact = "010-1234"
        p.bloodType = "B+"
        p.medicalNotes = "asthma (childhood)"
        p.updatedAt = Date(timeIntervalSinceReferenceDate: 780000000)
        return p
    }

    func testD3_localOnlyEditIsNotACloudChangeAndKeepsOtherFields() {
        let latest = sampleProfile()
        var edit = DiverCardEdit(profile: latest)
        edit.certNumber = "  OW-9  "
        edit.certDate = Date(timeIntervalSinceReferenceDate: 600000000)
        let result = DiverCardEdit.apply(edit, to: latest)
        XCTAssertFalse(result.cloudFieldsChanged, "번호·날짜는 이 기기 전용 — updatedAt을 올려 동기화할 이유가 없다")
        XCTAssertEqual(result.profile.certNumber, "OW-9", "앞뒤 공백은 저장하지 않는다")
        XCTAssertEqual(result.profile.certDate, Date(timeIntervalSinceReferenceDate: 600000000))
        XCTAssertEqual(result.profile.bloodType, "B+")
        XCTAssertEqual(result.profile.medicalNotes, "asthma (childhood)")
        XCTAssertEqual(result.profile.emergencyContact, "010-1234")
        XCTAssertEqual(result.profile.updatedAt, latest.updatedAt, "apply는 타임스탬프를 만지지 않는다(save가 결정)")
    }

    func testD3_nameAgencyOrLevelChangeIsACloudChange() {
        let latest = sampleProfile()
        for mutate in [{ (e: inout DiverCardEdit) in e.name = "Lee" },
                       { (e: inout DiverCardEdit) in e.agency = "SSI" },
                       { (e: inout DiverCardEdit) in e.level = "Rescue Diver" }] {
            var edit = DiverCardEdit(profile: latest)
            mutate(&edit)
            XCTAssertTrue(DiverCardEdit.apply(edit, to: latest).cloudFieldsChanged)
        }
        var untouched = DiverCardEdit(profile: latest)
        untouched.name = "  Kim Dive "
        XCTAssertFalse(DiverCardEdit.apply(untouched, to: latest).cloudFieldsChanged, "공백만 다른 이름은 변경이 아니다")
    }

    /// 카드 편집 시트의 선택지는 프로필 화면 피커와 같은 저장값이어야 한다 — 두 화면이 같은 필드를 쓴다.
    func testD3_editorOptionsMatchTheProfilePickers() throws {
        XCTAssertEqual(Set(DiverCardEditorOptions.levelTags), Set(UserProfile.certLevelKeysByStoredTag.keys),
                       "등급 저장값 → 번역 키 표와 같은 집합")
        let settings = try source("DiveComputer/SettingsView.swift")
        let regex = try NSRegularExpression(pattern: "\\.tag\\(\"([^\"]*)\"\\)")
        func tags(_ anchor: String) throws -> [String] {
            let picker = try slice(settings, from: anchor, to: ".labelsHidden()")
            return regex.matches(in: picker, range: NSRange(picker.startIndex..., in: picker)).compactMap {
                Range($0.range(at: 1), in: picker).map { String(picker[$0]) }
            }.filter { !$0.isEmpty }
        }
        XCTAssertEqual(try tags("Picker(\"\", selection: $profile.certAgency)"), DiverCardEditorOptions.agencyTags,
                       "프로필 화면의 단체 목록이 바뀌었다 — 다이버 카드 편집 시트(DiverCardEditorOptions)도 맞출 것")
        XCTAssertEqual(try tags("Picker(\"\", selection: $profile.certLevel)"), DiverCardEditorOptions.levelTags)
    }

    func testD3_screenSavesThroughApplyAndSyncsOnlyOnCloudChange() throws {
        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        let save = try slice(view, from: "private func saveEdit(_ edit: DiverCardEdit)", to: "struct DiverCardEditor: View")
        XCTAssertTrue(save.contains("DiverCardEdit.apply(edit, to: UserProfile.load())"), "최신 저장본 위에 얹는다(다른 화면의 수정 보존)")
        XCTAssertTrue(save.contains("save(bumpTimestamp: result.cloudFieldsChanged)"))
        XCTAssertTrue(save.contains("if result.cloudFieldsChanged { viewModel.syncProfileToCloud() }"))
    }

    // MARK: - D4 history stats

    private let tank = TankConfig()

    private func scuba(_ day: Double, depth: Double, minutes: Double) -> DiveLog {
        DiveLog(date: Date(timeIntervalSinceReferenceDate: 800_000_000 + day * 86_400), maxDepth: depth, avgDepth: depth / 2,
                duration: minutes * 60, avgSAC: 15, startBar: 200, endBar: 60, tankConfig: tank, diveMode: .scuba)
    }

    private func freedive(_ day: Double, tag: String, subs: [FreediveSubDive], maxDepth: Double = 0) -> DiveLog {
        var log = DiveLog(date: Date(timeIntervalSinceReferenceDate: 800_000_000 + day * 86_400), maxDepth: maxDepth,
                          avgDepth: 0, duration: subs.reduce(0) { $0 + $1.duration }, avgSAC: 0, startBar: 0, endBar: 0,
                          tankConfig: tank, diveMode: .freedive)
        log.freediveDiscipline = tag
        log.freediveSubDives = subs
        return log
    }

    func testD4_scubaHistory() {
        let logs = [scuba(0, depth: 18.2, minutes: 45), scuba(1, depth: 31.0, minutes: 38), scuba(3, depth: 12.0, minutes: 52)]
        let s = DiverHistoryStats.compute(logs)
        XCTAssertEqual(s.scubaDiveCount, 3)
        XCTAssertEqual(s.scubaBottomTime, (45 + 38 + 52) * 60)
        XCTAssertEqual(s.deepestScubaM, 31.0)
        XCTAssertEqual(s.lastDiveDate, logs[2].date)
        XCTAssertEqual(s.freediveSessionCount, 0)
        XCTAssertFalse(s.hasFreedivePB)
    }

    func testD4_emptyAndFreediveOnlyHaveNoScubaValues() {
        let empty = DiverHistoryStats.compute([])
        XCTAssertFalse(empty.hasAnyDive)
        XCTAssertNil(empty.deepestScubaM, "기록이 없으면 '0.0 m'가 아니라 값 없음")
        XCTAssertNil(empty.lastDiveDate)

        let sta = freedive(0, tag: "STA", subs: [FreediveSubDive(index: 1, maxDepth: 0, duration: 185, surfaceIntervalBefore: 0)])
        let s = DiverHistoryStats.compute([sta])
        XCTAssertTrue(s.hasAnyDive)
        XCTAssertEqual(s.scubaDiveCount, 0)
        XCTAssertNil(s.deepestScubaM, "프리다이빙만 있는 계정에 스쿠버 최대 수심을 찍지 않는다")
        XCTAssertEqual(s.freediveSessionCount, 1)
        XCTAssertEqual(s.freediveLongestStaticSec, 185)
        XCTAssertNil(s.freediveDeepestM, "STA는 수심 기록이 아니다")
    }

    func testD4_freedivePersonalBestsUseOnlyMeasuredCompleteDives() {
        var incomplete = FreediveSubDive(index: 2, maxDepth: 40, duration: 90, surfaceIntervalBefore: 120)
        incomplete.incomplete = true
        let cwt = freedive(0, tag: "CWT", subs: [FreediveSubDive(index: 1, maxDepth: 24.5, duration: 70, surfaceIntervalBefore: 0),
                                                 incomplete], maxDepth: 40)
        var measured = FreediveSubDive(index: 1, maxDepth: 0, duration: 80, surfaceIntervalBefore: 0)
        measured.lapCount = 3; measured.poolLength = 22.86; measured.distance = 68.58; measured.poolIsYards = true
        var target = FreediveSubDive(index: 2, maxDepth: 0, duration: 95, surfaceIntervalBefore: 150)
        target.distance = 150   // 구버전 '목표값' — 랩이 없으면 실측이 아니다
        let dyn = freedive(1, tag: "DYN", subs: [measured, target])
        let sta = freedive(2, tag: "STA", subs: [FreediveSubDive(index: 1, maxDepth: 0, duration: 125.4, surfaceIntervalBefore: 0)])

        let s = DiverHistoryStats.compute([cwt, dyn, sta])
        XCTAssertEqual(s.freediveSessionCount, 3)
        XCTAssertEqual(s.freediveDeepestM, 24.5, "센서 손실로 끝난 불완전 잠수의 40 m는 기록이 아니다")
        XCTAssertEqual(s.freediveLongestDistance, 75, "3 × 25 yd — 다이버가 센 숫자(야드)로")
        XCTAssertEqual(s.freediveLongestDistanceUnit, "yd")
        XCTAssertEqual(s.freediveLongestStaticSec, 125.4, "DYN의 95 s는 정지 기록이 아니다")
        XCTAssertEqual(s.scubaDiveCount, 0)
    }

    func testD4_cardTextFormatting() {
        XCTAssertNil(DiverCardText.certification(agency: "", storedLevel: ""))
        XCTAssertEqual(DiverCardText.certification(agency: "PADI", storedLevel: ""), "PADI")
        XCTAssertEqual(DiverCardText.certification(agency: "SSI", storedLevel: "Custom Level"), "SSI · Custom Level",
                       "표에 없는 저장값은 그대로")
        XCTAssertNil(DiverCardText.certNumber("   "))
        XCTAssertEqual(DiverCardText.certNumber(" 123 "), "123")
        XCTAssertNil(DiverCardText.certDate(nil))
        XCTAssertEqual(DiverCardText.hold(125.4), "2:05")
        XCTAssertEqual(DiverCardText.initials("kim dive"), "KD")
        let en = DiverCardText.bottomTime((3 * 60 + 25) * 60, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(en.contains("3") && en.contains("25"), en)
        XCTAssertFalse(DiverCardText.bottomTime(-5, locale: Locale(identifier: "en_US")).contains("-"))
    }

    // MARK: - D5 photos

    private func tempBase() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DiverCardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// 2026-09-27 의도적 변경: 이 테스트는 초판에서 '백업 제외'를 고정했다(testD5_photosAreExcludedFromBackupAndDeletable).
    /// 오너 결정 §10이 그 정책을 뒤집었으므로 기대값을 바꿨다 — 새 iPhone에서도 카드 사진이 남아야 한다.
    func testD5_photosAreIncludedInBackupAndDeletable() throws {
        let base = try tempBase()
        XCTAssertFalse(DiverCardPhotoStore.hasAnyPhoto(base: base))
        try DiverCardPhotoStore.save(Data([0xFF, 0xD8, 0xFF]), side: .front, base: base)
        XCTAssertTrue(DiverCardPhotoStore.hasAnyPhoto(base: base))
        XCTAssertEqual(DiverCardPhotoStore.load(.front, base: base), Data([0xFF, 0xD8, 0xFF]))
        XCTAssertNil(DiverCardPhotoStore.load(.back, base: base))

        let fileValues = try DiverCardPhotoStore.url(for: .front, base: base).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertNotEqual(fileValues.isExcludedFromBackup, true, "새 iPhone에서도 남도록 기기 백업에 포함한다")
        let dirValues = try DiverCardPhotoStore.directory(base: base).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertNotEqual(dirValues.isExcludedFromBackup, true, "폴더에 제외 표시가 있으면 안의 파일도 빠진다")
        XCTAssertEqual(DiverCardPhotoStore.directory(base: base).lastPathComponent, "DiverCard")

        try DiverCardPhotoStore.delete(.front, base: base)
        XCTAssertFalse(DiverCardPhotoStore.hasAnyPhoto(base: base))
        XCTAssertNoThrow(try DiverCardPhotoStore.delete(.front, base: base), "없는 파일 삭제는 성공")

        try DiverCardPhotoStore.save(Data([1]), side: .back, base: base)
        try DiverCardPhotoStore.deleteAll(base: base)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DiverCardPhotoStore.directory(base: base).path))
        XCTAssertNoThrow(try DiverCardPhotoStore.deleteAll(base: base), "없는 폴더 삭제는 성공")
    }

    /// 2.2 TestFlight 빌드가 폴더에 단 백업 제외 표시 — 다음 저장이 지운다.
    func testD5_saveClearsTheExclusionAnEarlierBuildLeft() throws {
        let base = try tempBase()
        var dir = DiverCardPhotoStore.directory(base: base)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try dir.setResourceValues(excluded)
        XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true, "전제")
        try DiverCardPhotoStore.save(Data([0xFF, 0xD8]), side: .back, base: base)
        dir.removeAllCachedResourceValues()
        XCTAssertNotEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(DiverCardPhotoStore.load(.back, base: base), Data([0xFF, 0xD8]))
    }

    func testD5_saveIfMissingNeverOverwritesALocalPhoto() throws {
        let base = try tempBase()
        XCTAssertTrue(try DiverCardPhotoStore.saveIfMissing(Data([1]), side: .front, base: base))
        XCTAssertFalse(try DiverCardPhotoStore.saveIfMissing(Data([2]), side: .front, base: base),
                       "iCloud 복원은 로컬 사진을 덮어쓰지 않는다")
        XCTAssertEqual(DiverCardPhotoStore.load(.front, base: base), Data([1]))
    }

    /// 리뷰 F3 — 삭제 실패를 `try?`로 삼키면 화면에서만 사라지고 신분 문서 이미지가 디스크에 남는다.
    func testD5_failedRemovalThrowsAndTheScreenRemovesOnlyOnSuccess() throws {
        let base = try tempBase()
        try DiverCardPhotoStore.save(Data([0xFF, 0xD8, 0xFF]), side: .front, base: base)
        let dir = DiverCardPhotoStore.directory(base: base)
        // 폴더를 읽기 전용으로 — 그 안의 파일을 지울 수 없다.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        XCTAssertThrowsError(try DiverCardPhotoStore.delete(.front, base: base), "삭제 실패를 알려야 한다")
        XCTAssertTrue(DiverCardPhotoStore.hasAnyPhoto(base: base), "전제: 파일은 남아 있다")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try DiverCardPhotoStore.delete(.front, base: base)
        XCTAssertFalse(DiverCardPhotoStore.hasAnyPhoto(base: base))

        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        XCTAssertTrue(view.contains("do { try DiverCardPhotoStore.delete(side) photos[side] = nil } catch { photoRemoveFailed = true }"),
                      "화면은 지워졌을 때만 사진을 빼고, 실패는 알린다")
        XCTAssertTrue(view.contains("photos[side] = outcome.onDisk"), "저장 실패 뒤 그 면은 디스크의 실제 상태를 보여 준다")
        // 2026-09-27 의도적 변경: 초판은 '백업 제외 표시에 실패하면 파일을 지운다'를 고정했다. 백업 포함으로 정책이 뒤집혀
        //   이제는 반대 — 백업 표시 정리에 실패해도 방금 저장한 사진을 지우지 않는다(실패의 결과는 이번 백업에서 빠지는 것뿐).
        let store = compact(try source("DiveComputer/DiverCard.swift"))
        let save = try slice(store, from: "static func save(_ jpegData: Data", to: "static func load(")
        XCTAssertTrue(save.contains("includeInBackup(dir) includeInBackup(fileURL)"), "저장은 폴더와 파일의 백업 제외 표시를 지운다")
        XCTAssertTrue(save.contains("options: [.atomic, .completeFileProtection]"), "완전 파일 보호는 그대로")
        XCTAssertFalse(save.contains("removeItem"), "백업 표시 실패로 사진을 지우지 않는다")
        XCTAssertFalse(save.contains("isExcludedFromBackup = true"), "백업에서 빼는 코드가 저장 경로에 남아 있다")
    }

    func testD5_preparedJPEGIsDownscaled() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: format).image { ctx in
            UIColor.gray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        let data = try XCTUnwrap(DiverCardPhotoStore.preparedJPEG(from: big))
        let out = try XCTUnwrap(UIImage(data: data))
        XCTAssertLessThanOrEqual(max(out.size.width * out.scale, out.size.height * out.scale), 1800)
        XCTAssertEqual(out.size.width / out.size.height, 4.0 / 3.0, accuracy: 0.01, "비율 유지")
    }

    func testD5_accountDeletionAndOwnershipConsumeTheStores() throws {
        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        let deletion = try slice(auth, from: "func deleteAccount", to: "static func deleteDiveLogFiles")
        let photos = try XCTUnwrap(deletion.range(of: "try DiverCardPhotoStore.deleteAll()"), "계정 삭제가 카드 사진을 지우지 않는다")
        let failure = try XCTUnwrap(deletion.range(of: "return .localCleanupFailed", range: photos.upperBound..<deletion.endIndex))
        XCTAssertLessThan(deletion.distance(from: photos.upperBound, to: failure.lowerBound), 260,
                          "사진 삭제 실패는 성공으로 숨기지 않고 로컬 정리 실패로 알린다")
        XCTAssertTrue(deletion.contains("for key in TripNameStore.allKeys { UserDefaults.standard.removeObject(forKey: key) }"),
                      "여행 이름(로컬 전용)도 계정 삭제가 지운다")
        XCTAssertTrue(deletion.contains("\"userProfile\""), "자격증 번호·취득일은 userProfile 안에 있다 — 그 키가 삭제 목록에 있어야 한다")

        let payload = try slice(auth, from: "static func hasLegacyLocalPayload", to: "static func stamp")
        XCTAssertTrue(payload.contains("if DiverCardPhotoStore.hasAnyPhoto() { return true }"),
                      "카드 사진만 남은 저장소를 새 Apple ID가 '빈 저장소'로 승계하면 이전 사용자의 자격증 사진이 보인다")
        XCTAssertTrue(payload.contains("if TripNameStore.allKeys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }"),
                      "여행 이름(사용자가 입력한 문자열)도 자료다 — TripNameStore 주석이 말하는 두 소비자 중 하나")
    }

    // MARK: - D6 strings

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func bundle(_ loc: String) throws -> Bundle {
        let host = Bundle(for: iPhoneDiveViewModel.self)
        let path = try XCTUnwrap(host.path(forResource: loc, ofType: "lproj"), "\(loc).lproj 없음")
        return try XCTUnwrap(Bundle(path: path))
    }

    /// 이 레인이 추가한 키 — 소스에서 쓰는 키를 모아 14개 로케일에 모두 있는지 본다.
    private func laneKeys() throws -> [String] {
        let files = ["DiveComputer/DiverCardView.swift", "DiveComputer/TripViews.swift", "DiveComputer/MeView.swift"]
        var keys = Set<String>()
        let regex = try NSRegularExpression(pattern: "\"((?:diver_card|trip|me\\.diver_card|log\\.mode)[a-z0-9_.]*)\"\\.localized")
        for f in files {
            let s = try source(f)
            for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                if let r = Range(m.range(at: 1), in: s) { keys.insert(String(s[r])) }
            }
        }
        for key in ["diver_card.photo_front", "diver_card.photo_back", "log.mode_all", "log.mode_trips"] { keys.insert(key) }
        return keys.sorted()
    }

    func testD6_everyNewKeyExistsInEveryLocale() throws {
        let keys = try laneKeys()
        XCTAssertGreaterThan(keys.count, 40, "키 수집이 비었다 — 정규식이 소스와 맞는지 확인")
        var missing: [String] = []
        for loc in Self.locales {
            let b = try bundle(loc)
            for key in keys {
                let value = b.localizedString(forKey: key, value: "\u{0}", table: nil)
                if value == "\u{0}" || value == key || value.isEmpty { missing.append("\(loc)/\(key)") }
            }
        }
        XCTAssertTrue(missing.isEmpty, "번역 누락: \(missing.prefix(10))")
    }

    func testD6_countStringsArePluralizedAndPassTheLocale() throws {
        func render(_ key: String, _ loc: String, _ n: Int) throws -> String {
            let fmt = try bundle(loc).localizedString(forKey: key, value: "«missing»", table: nil)
            XCTAssertNotEqual(fmt, "«missing»", "\(loc): \(key)")
            return String(format: fmt, locale: Locale(identifier: loc), n)
        }
        XCTAssertEqual(try render("trip.dive_count_format", "en", 1), "1 dive")
        XCTAssertEqual(try render("trip.dive_count_format", "en", 4), "4 dives")
        XCTAssertEqual(try render("trip.count_format", "en", 1), "1 trip")
        XCTAssertEqual(try render("trip.dive_count_format", "ru", 1), "1 погружение")
        XCTAssertEqual(try render("trip.dive_count_format", "ru", 3), "3 погружения")
        XCTAssertEqual(try render("trip.dive_count_format", "ru", 5), "5 погружений")
        XCTAssertEqual(try render("trip.count_format", "pl", 2), "2 wyjazdy")
        XCTAssertEqual(try render("trip.count_format", "pl", 5), "5 wyjazdów")
        XCTAssertEqual(try render("trip.dive_count_format", "ko", 7), "다이빙 7회")
        for loc in Self.locales {
            for key in ["trip.dive_count_format", "trip.count_format"] {
                XCTAssertFalse(try render(key, loc, 2).contains("%"), "\(loc)/\(key) 복수 규칙이 풀리지 않았다")
                let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
                XCTAssertFalse(strings.contains("\"\(key)\" ="), "\(loc): \(key)가 .strings와 .stringsdict 둘 다에 있다")
            }
        }
        let trips = compact(try source("DiveComputer/TripViews.swift"))
        XCTAssertTrue(trips.contains("String(format: \"trip.dive_count_format\".localized, locale: .current, count)"))
        XCTAssertTrue(trips.contains("String(format: \"trip.count_format\".localized, locale: .current, section.trips.count)"))
    }

    /// 카드의 짧은 라벨(번호·취득일)은 자기 칸에 축소 없이 한 줄로 들어가야 한다 — 가장 긴 로케일도.
    /// 예산은 카드 레이아웃에서 유도한다(리뷰: 종전 테스트는 caption1 regular를 근거 없는 140pt와 비교했다):
    ///  · 목록 — 지원하는 가장 좁은 iPhone(375pt)의 insetGrouped 행(좌우 16pt), 글자 크기는 xxLarge까지만 따른다.
    ///  · 전체 화면 — 같은 기기를 세로로 든 채 90° 돌린 카드(inset xxxl), 글자 크기 accessibility1.
    ///  카드 폭에서 레일(xs)과 좌우 패딩(lg)을 빼고, 두 칸이 xl 간격으로 나눈다. 글꼴은 microLabel(caption, medium).
    func testD6_cardLabelsFitTheirSlot() throws {
        func budget(cardWidth: CGFloat) -> CGFloat {
            (cardWidth - DiveSpacing.xs - 2 * DiveSpacing.lg - DiveSpacing.xl) / 2
        }
        let listCard: CGFloat = 375 - 2 * 16
        let screenLong: CGFloat = 667, screenShort: CGFloat = 375, inset = DiveSpacing.xxxl
        let presentedCard = min(screenLong - 2 * inset, (screenShort - 2 * inset) * DiverCardFace.aspectRatio)
        let cases: [(name: String, category: UIContentSizeCategory, budget: CGFloat)] = [
            ("list", .extraExtraLarge, budget(cardWidth: listCard)),
            ("present", .accessibilityMedium, budget(cardWidth: presentedCard)),
        ]
        var tooWide: [String] = []
        for c in cases {
            let base = UIFont.preferredFont(forTextStyle: .caption1,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: c.category))
            let font = UIFont.systemFont(ofSize: base.pointSize, weight: .medium)
            for loc in Self.locales {
                let b = try bundle(loc)
                for key in ["diver_card.cert_number", "diver_card.cert_date"] {
                    let text = b.localizedString(forKey: key, value: key, table: nil)
                    let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
                    if width > c.budget { tooWide.append("\(c.name) \(loc)/\(key)=\(Int(width))>\(Int(c.budget))") }
                }
            }
        }
        XCTAssertTrue(tooWide.isEmpty, "카드 라벨이 칸을 넘는다(축소·말줄임): \(tooWide)")

        // 예산의 근거가 된 레이아웃이 바뀌면 이 테스트도 다시 계산해야 한다.
        let view = compact(try source("DiveComputer/DiverCardView.swift"))
        let face = try slice(view, from: "struct DiverCardFace: View", to: "struct DiverCardView: View")
        for anchor in [".frame(width: DiveSpacing.xs)", ".padding(DiveSpacing.lg)", "HStack(alignment: .top, spacing: DiveSpacing.xl)",
                       "Text(label) .font(DiveTypography.Phone.microLabel)"] {
            XCTAssertTrue(face.contains(anchor), "카드 레이아웃 앵커가 바뀌었다: \(anchor)")
        }
        XCTAssertTrue(view.contains(".dynamicTypeSize(...DynamicTypeSize.xxLarge)"), "목록 카드의 글자 크기 상한")
        XCTAssertTrue(view.contains(".environment(\\.dynamicTypeSize, .accessibility1)"), "전체 화면 카드의 글자 크기")
        XCTAssertTrue(view.contains("let inset = DiveSpacing.xxxl"), "전체 화면 카드의 여백")
        let tokens = compact(try source("DiveComputer/DiveDesignSystem.swift"))
        XCTAssertTrue(tokens.contains("static let microLabel: Font = .system(.caption, weight: .medium)"), "microLabel 정의")
    }
}
