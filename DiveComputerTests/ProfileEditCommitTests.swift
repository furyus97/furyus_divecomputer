//
//  ProfileEditCommitTests.swift
//  DiveComputerTests
//
//  2.2 (오너 결정 §17-2, 2026-09-27) — 프로필·안전 화면의 편집은 Back에도 저장되고, 유효하지 않은 값은 저장되지 않는다.
//
//  재현: 두 화면은 편집을 @State에만 두고 목록 맨 아래 '저장' 버튼에서만 썼다 — 이름·응급번호를 고치고 Back을 누르면
//  아무 경고 없이 버려졌다. 순수 규칙(ProfileEditCommit)과 두 화면의 배선(onDisappear·백그라운드·데이터 접근 게이트)을 고정한다.
//  #filePath는 헬퍼의 기본 인자로만 받는다.
//

import XCTest
@testable import DiveComputer

@MainActor
final class ProfileEditCommitTests: XCTestCase {

    private func profile(name: String = "Kim", level: String = "Open Water", agency: String = "PADI",
                         contact: String = "Mom 010", number: String = "112", provider: String = "DAN",
                         insurance: String = "A-1", blood: String = "O+", notes: String = "none") -> UserProfile {
        var p = UserProfile()
        p.diverName = name; p.certLevel = level; p.certAgency = agency; p.emergencyContact = contact
        p.emergencyNumber = number; p.insuranceProvider = provider; p.insuranceNumber = insurance
        p.bloodType = blood; p.medicalNotes = notes
        p.certNumber = "C-42"
        return p
    }

    // MARK: - 합치기

    /// 바꾼 소유 필드만 옮긴다 — 화면이 열려 있는 동안 iCloud가 바꾼 다른 필드(응급 연락처)와 다른 화면의 필드는 최신값 그대로.
    func testOnlyChangedOwnedFieldsAreMergedIntoTheLatestProfile() {
        let baseline = profile()
        var draft = baseline
        draft.diverName = "Kim Juseong"
        var latest = baseline
        latest.emergencyContact = "Dad 011"         // 열려 있는 동안 클라우드가 갱신
        latest.insuranceNumber = "B-2"              // 안전 화면 필드
        latest.certNumber = "C-99"                  // 다이버 카드(로컬 전용)
        let merged = ProfileEditCommit.merged(draft: draft, into: latest, baseline: baseline, screen: .profile)
        XCTAssertEqual(merged.diverName, "Kim Juseong", "바꾼 이름이 저장되지 않는다 — Back에서 사라지던 그 값")
        XCTAssertEqual(merged.emergencyContact, "Dad 011", "바꾸지 않은 필드를 화면을 열 때의 옛 값으로 되돌렸다")
        XCTAssertEqual(merged.insuranceNumber, "B-2", "프로필 화면이 안전 화면의 필드를 덮었다")
        XCTAssertEqual(merged.certNumber, "C-99", "다이버 카드 필드를 건드렸다")
    }

    func testTheSafetyScreenNeverWritesProfileFields() {
        let baseline = profile()
        var draft = baseline
        draft.diverName = "Changed elsewhere?"     // 안전 화면이 들고 있는 복사본에서 이름이 달라도
        draft.insuranceProvider = "DAN Europe"
        let merged = ProfileEditCommit.merged(draft: draft, into: baseline, baseline: baseline, screen: .safety)
        XCTAssertEqual(merged.diverName, "Kim")
        XCTAssertEqual(merged.insuranceProvider, "DAN Europe")
    }

    // MARK: - 유효하지 않은 값

    /// 치다 만 응급번호는 저장되지 않고(디스크의 값 유지), 같은 초안의 유효한 변경은 저장된다.
    func testAHalfTypedEmergencyNumberIsNeverWritten() {
        let baseline = profile(number: "+82 10 1234 5678")
        var draft = baseline
        draft.emergencyNumber = "+8"
        draft.insuranceNumber = "NEW-7"
        XCTAssertEqual(ProfileEditCommit.invalidFields(draft: draft, baseline: baseline, screen: .safety), [.emergencyNumber])
        let merged = ProfileEditCommit.merged(draft: draft, into: baseline, baseline: baseline, screen: .safety)
        XCTAssertEqual(merged.emergencyNumber, "+82 10 1234 5678", "부분 입력한 응급번호가 저장됐다 — 동기화되면 다이빙 중 쓸 번호가 망가진다")
        XCTAssertEqual(merged.insuranceNumber, "NEW-7", "유효한 변경까지 버렸다")
        XCTAssertTrue(ProfileEditCommit.hasCommittableChanges(draft: draft, baseline: baseline, screen: .safety))
        var onlyInvalid = baseline
        onlyInvalid.emergencyNumber = "+8"
        XCTAssertFalse(ProfileEditCommit.hasCommittableChanges(draft: onlyInvalid, baseline: baseline, screen: .safety),
                       "저장되지 않을 값만 바뀌었는데 '저장할 변경'으로 본다")
    }

    /// 2.2 리뷰(의도적 갱신): 하한 3 → 2. 첫 버전(41130bdc)은 '12'를 거절 목록에 두고 범위를 3...20으로 고정했는데,
    ///   두 자리 응급번호가 실제로 쓰인다 — 프랑스 SAMU 15·경찰 17·소방 18(다이빙 사고는 SAMU 15), 모로코 15·19,
    ///   알제리 14·17, 서·중앙아프리카의 17·18. 한 자리 공공 응급번호는 없으므로 첫 글자만 친 번호는 계속 거절한다.
    func testEmergencyNumberValidationTable() {
        let valid = ["", "   ", "112", "  119 ", "000", "+82 10-1234-5678", "(02) 555-0100", String(repeating: "1", count: 20),
                     "15", "17", "18", " 15 ", "14", "19", "12"]
        let invalid = ["+", "+8", "1", " 5 ", "abc", "Mom", "SAMU", String(repeating: "1", count: 21), "١١٢", "١٥"]
        for v in valid { XCTAssertTrue(ProfileEditCommit.isValidEmergencyNumber(v), "'\(v)'가 거절됐다") }
        for v in invalid { XCTAssertFalse(ProfileEditCommit.isValidEmergencyNumber(v), "'\(v)'가 저장 가능한 번호로 통과했다") }
        XCTAssertEqual(ProfileEditCommit.emergencyNumberDigitRange, 2...20)
    }

    /// 프랑스 다이버가 SAMU '15'를 넣고 Back — 저장되고 동기화 대상이 된다(리뷰 재현: 3자리 하한은 이 번호를 버렸다).
    func testAFrenchDiverSavesSamu15() {
        let baseline = profile(number: "112")
        for number in ["15", "17", "18"] {
            var draft = baseline
            draft.emergencyNumber = number
            XCTAssertTrue(ProfileEditCommit.invalidFields(draft: draft, baseline: baseline, screen: .safety).isEmpty, number)
            XCTAssertTrue(ProfileEditCommit.shouldAutoCommit(dataAccessReady: true, draft: draft, baseline: baseline, screen: .safety),
                          "\(number): Back에서 저장하지 않는다")
            XCTAssertEqual(ProfileEditCommit.merged(draft: draft, into: baseline, baseline: baseline, screen: .safety).emergencyNumber,
                           number, "\(number): 실제로 쓰이는 두 자리 응급번호를 버렸다")
        }
    }

    /// 옛 빌드가 저장한 번호(지금 규칙으로는 유효하지 않은 값)는 바꾸지 않는 한 거절도 안내도 없다 — 피커 필드와 같은 규칙.
    ///   바꾸면 그때 검증한다. 공백만 바꾼 것은 바꾼 것이 아니다.
    func testAStoredLegacyNumberIsNeitherRejectedNorFlaggedUntilEdited() {
        for legacy in ["SAMU", "1", "Mom's cell"] {
            let baseline = profile(number: legacy)
            var keep = baseline
            keep.insuranceNumber = "NEW-1"
            XCTAssertTrue(ProfileEditCommit.invalidFields(draft: keep, baseline: baseline, screen: .safety).isEmpty,
                          "'\(legacy)': 건드리지 않은 옛 번호에 안내가 붙는다 — 화면을 열 때마다 '입력하라'고 한다")
            XCTAssertEqual(ProfileEditCommit.merged(draft: keep, into: baseline, baseline: baseline, screen: .safety).emergencyNumber, legacy)
            var spaced = baseline
            spaced.emergencyNumber = " \(legacy) "
            XCTAssertTrue(ProfileEditCommit.invalidFields(draft: spaced, baseline: baseline, screen: .safety).isEmpty)
            var edited = baseline
            edited.emergencyNumber = legacy + "x"
            XCTAssertEqual(ProfileEditCommit.invalidFields(draft: edited, baseline: baseline, screen: .safety), [.emergencyNumber],
                           "'\(legacy)': 바꾼 번호를 검증하지 않는다")
        }
    }

    /// 피커 값: 목록에 있는 값·빈 값은 되고, 목록에 없는 새 값은 안 된다. 이미 저장돼 있던 옛 자유 문자열은 그대로 둔다.
    func testPickerFieldsAcceptListedEmptyOrExistingValuesOnly() {
        let legacy = profile(level: "Master Scuba Diver", blood: "")
        var keep = legacy
        keep.diverName = "Lee"
        XCTAssertTrue(ProfileEditCommit.invalidFields(draft: keep, baseline: legacy, screen: .profile).isEmpty,
                      "옛 빌드가 쓴 자격 문자열을 되쓰는 것을 막았다")
        var bogus = legacy
        bogus.certLevel = "Bogus"
        bogus.certAgency = "XYZ"
        XCTAssertEqual(ProfileEditCommit.invalidFields(draft: bogus, baseline: legacy, screen: .profile), [.certLevel, .certAgency])
        let merged = ProfileEditCommit.merged(draft: bogus, into: legacy, baseline: legacy, screen: .profile)
        XCTAssertEqual(merged.certLevel, "Master Scuba Diver")
        var blood = legacy
        blood.bloodType = "Z+"
        XCTAssertEqual(ProfileEditCommit.invalidFields(draft: blood, baseline: legacy, screen: .safety), [.bloodType])
        blood.bloodType = ""
        XCTAssertTrue(ProfileEditCommit.invalidFields(draft: blood, baseline: legacy, screen: .safety).isEmpty)
        for tag in ProfileEditCommit.bloodTypeTags {
            var b = legacy; b.bloodType = tag
            XCTAssertFalse(ProfileEditCommit.invalidFields(draft: b, baseline: legacy, screen: .safety).contains(.bloodType), tag)
        }
    }

    // MARK: - 정규화

    func testWhitespaceIsTrimmedAndAWhitespaceOnlyEditIsNotAChange() {
        let baseline = profile()
        var spaced = baseline
        spaced.diverName = "Kim   "
        spaced.emergencyContact = "\nMom 010 "
        XCTAssertFalse(ProfileEditCommit.hasCommittableChanges(draft: spaced, baseline: baseline, screen: .profile),
                       "공백만 바꾼 것이 변경이다 — 화면을 떠날 때마다 저장·업로드한다")
        var renamed = baseline
        renamed.diverName = "  Park  "
        let merged = ProfileEditCommit.merged(draft: renamed, into: baseline, baseline: baseline, screen: .profile)
        XCTAssertEqual(merged.diverName, "Park")
    }

    // MARK: - 자동 저장 조건

    func testAutoCommitNeedsOpenDataAccessAndARealChange() {
        let baseline = profile()
        var edited = baseline
        edited.emergencyNumber = "119"
        XCTAssertTrue(ProfileEditCommit.shouldAutoCommit(dataAccessReady: true, draft: edited, baseline: baseline, screen: .safety))
        XCTAssertFalse(ProfileEditCommit.shouldAutoCommit(dataAccessReady: false, draft: edited, baseline: baseline, screen: .safety),
                       "데이터 접근이 닫혀 있는데(로그아웃·계정 삭제·다른 소유자) 프로필을 쓴다 — 지운 데이터가 되살아난다")
        XCTAssertFalse(ProfileEditCommit.shouldAutoCommit(dataAccessReady: true, draft: baseline, baseline: baseline, screen: .safety),
                       "바꾼 것이 없는데 떠날 때마다 저장·업로드한다")
    }

    // MARK: - 배선

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from start: String, to end: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: start), start)
        let b = try XCTUnwrap(s.range(of: end, range: a.upperBound..<s.endIndex), end)
        return String(s[a.upperBound..<b.lowerBound])
    }

    func testBothScreensSaveWhenLeavingAndWhenBackgrounded() throws {
        let s = compact(try source("DiveComputer/SettingsView.swift"))
        let profileView = try slice(s, from: "struct ProfileSettingsView: View {", to: "struct SafetySettingsView: View {")
        let safetyView = try slice(s, from: "struct SafetySettingsView: View {", to: "struct AppInfoView: View {")

        XCTAssertTrue(profileView.contains(".onDisappear { commitProfileEdits(explicit: false) }"),
                      "프로필 화면이 떠날 때 저장하지 않는다 — Back에서 편집이 사라진다")
        XCTAssertTrue(profileView.contains("if phase == .background { commitProfileEdits(explicit: false) }"))
        XCTAssertTrue(profileView.contains("profile = UserProfile.load() baseline = profile"), "기준선을 화면을 열 때 잡지 않는다")
        XCTAssertTrue(safetyView.contains(".onDisappear { commitSafetyEdits(explicit: false) }"),
                      "안전 화면이 떠날 때 저장하지 않는다 — 응급번호·보험번호가 Back에서 사라진다")
        XCTAssertTrue(safetyView.contains("if phase == .background { commitSafetyEdits(explicit: false) }"))
        XCTAssertTrue(safetyView.contains("profile = UserProfile.load() baseline = profile"))

        for (name, view, screen) in [("commitProfileEdits", profileView, ".profile"), ("commitSafetyEdits", safetyView, ".safety")] {
            let body = try slice(view, from: "private func \(name)(explicit: Bool) -> ProfileSaveFeedback {", to: "vm.syncProfileToCloud()")
            XCTAssertTrue(body.contains("let ready = vm.captureDataWorkContext() != nil"), "\(name): 데이터 접근 게이트가 없다")
            XCTAssertTrue(body.contains("guard explicit ? ready : ProfileEditCommit.shouldAutoCommit(dataAccessReady: ready, draft: profile, baseline: baseline, screen: \(screen)) else { return feedback }"),
                          "\(name): 자동 저장이 ProfileEditCommit의 조건을 거치지 않는다")
            XCTAssertTrue(body.contains("ProfileEditCommit.merged(draft: profile, into: UserProfile.load(), baseline: baseline, screen: \(screen))"),
                          "\(name): 디스크의 최신 프로필 위에 합치지 않는다")
            XCTAssertTrue(body.contains("latest.save()"))
            XCTAssertTrue(body.contains("baseline = latest"), "\(name): 저장 뒤 기준선을 옮기지 않는다 — 두 번 저장한다")
        }
        // 필드를 직접 대입하던 옛 저장(검증 없음)이 돌아오면 안 된다.
        XCTAssertFalse(s.contains("latest.emergencyNumber = profile.emergencyNumber"))
        XCTAssertFalse(s.contains("latest.diverName = profile.diverName"))
        // 저장 버튼도 같은 합치기를 쓴다(2.2 리뷰: 그 결과를 그대로 보인다 — 아래 저장 결과 테스트).
        XCTAssertTrue(profileView.contains("private func saveProfile() { focusedField = nil let feedback = commitProfileEdits(explicit: true)"))
        XCTAssertTrue(safetyView.contains("private func saveSafety() { focusedField = nil saveFeedback = commitSafetyEdits(explicit: true)"))
        // 저장하지 못한 번호는 필드에 남기고 이유를 적는다 — 안내 조건은 저장 규칙과 같은 판정이다.
        XCTAssertTrue(safetyView.contains("if emergencyNumberInvalid { Text(\"settings.safety_emergency_number_invalid\".localized)"))
        XCTAssertTrue(safetyView.contains("private var emergencyNumberInvalid: Bool { ProfileEditCommit.invalidFields(draft: profile, baseline: baseline, screen: .safety).contains(.emergencyNumber) }"),
                      "안내 조건이 저장 규칙과 다르다 — 저장되는 번호에 안내가 붙거나, 버려지는 번호에 안내가 없다")
    }

    // MARK: - 저장 버튼 결과(2.2 리뷰)

    /// '저장됨'은 바꾼 것이 모두 쓰였을 때만 — 데이터 접근이 닫혀 아무것도 쓰지 않았거나 응급번호가 거절됐는데 '저장 완료!'가
    ///   뜨던 것(사용자는 저장된 줄 알고 떠나고, 다음에 열면 값이 없다).
    func testTheSaveButtonClaimsSavedOnlyWhenEverythingWasWritten() {
        typealias F = ProfileSaveFeedback
        XCTAssertEqual(F.after(dataAccessReady: true, rejected: []), .saved)
        XCTAssertEqual(F.after(dataAccessReady: true, rejected: [.emergencyNumber]), .partlySaved,
                       "응급번호를 빼고 저장했는데 '저장됨'이라고 한다")
        XCTAssertEqual(F.after(dataAccessReady: true, rejected: [.certLevel, .certAgency]), .partlySaved)
        for rejected in [[], [.emergencyNumber], [.bloodType]] as [Set<ProfileEditField>] {
            XCTAssertEqual(F.after(dataAccessReady: false, rejected: rejected), .notSaved,
                           "데이터 접근이 닫혀 아무것도 쓰지 않았는데 '저장됨'이라고 한다")
        }
        XCTAssertEqual(F.saved.labelKey, "settings.profile_saved")
        XCTAssertEqual(F.partlySaved.labelKey, "settings.profile_partly_saved")
        XCTAssertEqual(F.notSaved.labelKey, "settings.profile_not_saved")
        XCTAssertEqual(F.saved.symbolName, "checkmark.circle.fill")
        XCTAssertNotEqual(F.partlySaved.symbolName, F.saved.symbolName, "저장하지 못했는데 완료 체크를 보인다")
        XCTAssertNotEqual(F.notSaved.symbolName, F.saved.symbolName)
    }

    func testBothSaveButtonsShowTheCommitOutcome() throws {
        let s = compact(try source("DiveComputer/SettingsView.swift"))
        let profileView = try slice(s, from: "struct ProfileSettingsView: View {", to: "struct SafetySettingsView: View {")
        let safetyView = try slice(s, from: "struct SafetySettingsView: View {", to: "struct AppInfoView: View {")
        for (name, view, screen) in [("commitProfileEdits", profileView, ".profile"), ("commitSafetyEdits", safetyView, ".safety")] {
            XCTAssertTrue(view.contains("private var showSaveConfirmation: Bool { saveFeedback == .saved }"),
                          "\(name): 완료 색이 결과와 무관하게 켜진다")
            XCTAssertTrue(view.contains("Text(saveFeedback?.labelKey.localized ?? \"button.save\".localized)"))
            XCTAssertTrue(view.contains("Image(systemName: saveFeedback?.symbolName ?? \"square.and.arrow.down\")"))
            XCTAssertFalse(view.contains("showSaveConfirmation = true"), "\(name): 결과를 보지 않고 '저장됨'을 켠다")
            let body = try slice(view, from: "private func \(name)(explicit: Bool) -> ProfileSaveFeedback {", to: "return feedback }")
            XCTAssertTrue(body.contains("ProfileSaveFeedback.after("), "\(name): 결과를 저장 규칙에서 만들지 않는다")
            XCTAssertTrue(body.contains("dataAccessReady: ready"), "\(name): 데이터 접근 상태를 결과에 넣지 않는다")
            XCTAssertTrue(body.contains("ProfileEditCommit.invalidFields(draft: profile, baseline: baseline, screen: \(screen))"),
                          "\(name): 거절된 필드를 결과에 넣지 않는다")
        }
        XCTAssertTrue(profileView.contains("saveFeedback = feedback"))
    }

    // MARK: - 문구

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    /// 2.2 리뷰(의도적 갱신): 안내가 말하는 범위도 2~20자리. 첫 버전은 '3'과 '20'을 찾았는데 '20'에 '2'가 들어 있어
    ///   부분 문자열로는 가를 수 없다 — 앞뒤가 숫자가 아닌 독립된 수로 찾는다.
    func testTheInvalidNumberHintStatesTheRangeInEveryLocale() throws {
        func hasNumber(_ n: String, in s: String) -> Bool {
            s.range(of: "(?<![0-9])\(n)(?![0-9])", options: .regularExpression) != nil
        }
        let lower = String(ProfileEditCommit.emergencyNumberDigitRange.lowerBound)
        let upper = String(ProfileEditCommit.emergencyNumberDigitRange.upperBound)
        XCTAssertEqual([lower, upper], ["2", "20"])
        for loc in locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"settings.safety_emergency_number_invalid\"") },
                                     "\(loc): 키 없음")
            XCTAssertTrue(hasNumber(lower, in: String(line)) && hasNumber(upper, in: String(line)),
                          "\(loc): 허용 범위(\(lower)~\(upper)자리)를 말하지 않는다 — \(line)")
            XCTAssertFalse(hasNumber("3", in: String(line)), "\(loc): 옛 하한(3자리)을 말한다 — \(line)")
            XCTAssertFalse(line.contains("%"))
        }
    }

    /// 저장 결과 문구 두 개 — 14개 언어에 있고 번역돼 있으며 인자가 없다.
    func testTheSaveOutcomeLabelsExistInEveryLocale() throws {
        func value(_ key: String, _ loc: String) throws -> String {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try XCTUnwrap(strings.split(separator: "\n").first { $0.hasPrefix("\"\(key)\"") }, "\(loc): \(key) 없음")
            let eq = try XCTUnwrap(line.range(of: "= \""))
            let end = try XCTUnwrap(line.range(of: "\";", options: .backwards))
            return String(line[eq.upperBound..<end.lowerBound])
        }
        for key in ["settings.profile_partly_saved", "settings.profile_not_saved"] {
            for loc in locales {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc): \(key) 비어 있음")
                XCTAssertFalse(v.contains("%"), "\(loc): \(key) — 호출부는 인자를 넘기지 않는다")
                XCTAssertNotEqual(v, try value("settings.profile_saved", loc), "\(loc): \(key)가 '저장됨'과 같다")
                if loc != "en" { XCTAssertNotEqual(v, try value(key, "en"), "\(loc): \(key) 번역되지 않았다") }
            }
        }
    }
}
