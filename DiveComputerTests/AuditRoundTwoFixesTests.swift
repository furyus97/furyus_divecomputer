//
//  AuditRoundTwoFixesTests.swift
//  DiveComputerTests
//
//  v2.0.1 (2026-09, 감사 2라운드 P2/P3 확정분) — 각 테스트 이름이 무엇을 막는지 말한다.
//
//   · 응급번호는 **기기 지역**에서 온다. 앱 언어가 아니다. 모르는 지역이면 번호를 지어내지 않는다.
//   · 사용자가 입력한 응급번호에도 통화 어포던스가 있다(종전엔 저장만 되고 걸 수단이 없었다).
//   · 자격증·혈액형 기본값은 비어 있다 — 입력한 적 없는 값이 인증 씰과 함께 뜨면 안 된다.
//   · 홈 통계 수심은 formatDepth 경유(피트 정수) — 같은 화면의 다른 카드와 어긋나면 안 된다.
//   · 공유 카드 시간축 두 라벨은 전체 길이 하나로 포맷을 정한다.
//   · 로그북 검색이 바뀌면 다중선택을 비운다 — 화면에 없는 다이브를 지우면 안 된다.
//   · 개발자 모드를 끄면 탭 카운터도 0으로 — 한 번 탭에 되살아나면 안 된다.
//

import XCTest
@testable import DiveComputer

final class AuditRoundTwoFixesTests: XCTestCase {

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 응급번호는 지역 기준

    func testEmergencyNumberComesFromRegion() {
        XCTAssertEqual(EmergencyNumbers.number(for: "KR"), "119")
        XCTAssertEqual(EmergencyNumbers.number(for: "US"), "911")
        XCTAssertEqual(EmergencyNumbers.number(for: "BR"), "192")
        XCTAssertEqual(EmergencyNumbers.number(for: "CN"), "120")
        XCTAssertEqual(EmergencyNumbers.number(for: "AU"), "000")
        XCTAssertEqual(EmergencyNumbers.number(for: "EG"), "123")
        XCTAssertEqual(EmergencyNumbers.number(for: "DE"), "112", "EU 단일 응급번호 경로")
        XCTAssertEqual(EmergencyNumbers.number(for: "kr"), "119", "지역 코드는 대소문자 무시")
    }

    /// 이 결함의 본질은 '틀린 번호'가 아니라 **모르면서 아는 척한 것**이었다.
    /// 표에 없는 지역에 아무 번호(예: 112)나 채우면 같은 부류의 결함이 된다.
    func testUnknownRegionInventsNothing() {
        XCTAssertNil(EmergencyNumbers.number(for: "ZZ"), "표에 없는 지역에 번호를 지어냈다")
        XCTAssertNil(EmergencyNumbers.number(for: ""))
        XCTAssertNil(EmergencyNumbers.number(for: nil))
    }

    /// v2.0.2: 옛 기댓값 `"+82 119"` → `"82119"`는 **결함을 고정한 것**이었다.
    /// 행 라벨은 `+82 119`를 보여주면서 다이얼러에는 `82119`가 들어갔다 — 국가 코드 없이 다른 번호를 건다.
    /// 전체 입력 표와 `tel:` URL 형태는 DiveComputerTests/EmergencyDialStringTests가 본다.
    func testDialDigitsStripsFormattingButKeepsTheLeadingPlus() {
        XCTAssertEqual(EmergencyNumbers.dialDigits("+82 119"), "+82119", "국제 표기의 맨 앞 +를 버렸다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("119"), "119", "국내 단축번호에 +가 붙으면 걸리지 않는다")
        XCTAssertEqual(EmergencyNumbers.dialDigits("no digits"), "")
    }

    func testSettingsNoLongerDialsTheAppLanguageNumber() throws {
        let src = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertFalse(src.contains("\"settings.safety_local_emergency_number\".localized.filter { $0.isNumber }"),
                       """
                       걸리는 번호가 여전히 앱 언어에서 온다. `.localized`는 NSLocalizedString 순수 래퍼라 \
                       위치와 무관하다 — 한국어 사용자가 이집트에서 119를 건다.
                       """)
        XCTAssertTrue(src.contains("if let regionNumber = EmergencyNumbers.current {"),
                      "지역 기반 번호 경로가 없다")
        XCTAssertTrue(src.contains("EmergencyNumbers.dialDigits(profile.emergencyNumber)"),
                      "사용자가 입력한 번호에 통화 어포던스가 없다 — 앱이 아는 유일한 '그 사람의' 번호다")
    }

    // MARK: - 프로필 기본값

    func testProfileDefaultsClaimNothingTheUserDidNotEnter() {
        let p = UserProfile()
        XCTAssertTrue(p.certLevel.isEmpty, "입력한 적 없는 자격 등급이 기본값으로 들어간다")
        XCTAssertTrue(p.certAgency.isEmpty, "입력한 적 없는 교육기관이 기본값으로 들어간다 — 배지에 인증 씰과 함께 뜬다")
        XCTAssertTrue(p.bloodType.isEmpty, "아무도 고르지 않은 혈액형이 저장된다")
    }

    /// 구조체 기본값만 고치면 부족하다 — 디코더가 매 로드마다 옛 값으로 다시 채운다.
    func testDecoderDoesNotRefillClaims() throws {
        let empty = try JSONDecoder().decode(UserProfile.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.certLevel.isEmpty, "디코더가 certLevel을 다시 채운다")
        XCTAssertTrue(empty.certAgency.isEmpty, "디코더가 certAgency를 다시 채운다")
        XCTAssertTrue(empty.bloodType.isEmpty, "디코더가 bloodType을 다시 채운다")
    }

    /// 이미 'A+'가 저장된 사용자에게 필요한 것은 **되돌릴 수단**이다(기본값 변경은 신규에만 효과가 있다).
    func testBloodTypePickerOffersUnset() throws {
        let src = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(src.contains("Picker(\"\", selection: $profile.bloodType) { Text(\"cert.none\".localized).tag(\"\")"),
                      "혈액형 피커에 '미설정'(tag \"\")이 없다 — 기존 사용자는 A+를 지울 방법이 없다")
    }

    // MARK: - 표시 일관성

    func testHomeStatsRenderDepthThroughFormatDepth() throws {
        let src = compact(try source("DiveComputer/ImprovedHomeView.swift"))
        XCTAssertFalse(src.contains("UnitConversion.decimal(displayMaxDepth)"),
                       "홈 통계가 미리 변환한 값을 decimal(기본 1자리)로 찍는다 — 피트에서 '60.7 ft'가 되어 최근 다이브 카드('61 ft')와 어긋난다")
        XCTAssertTrue(src.contains("UnitConversion.formatDepth(maxDepthMeters, unit: viewModel.settings.depthUnit, withSymbol: false)"),
                      "최대 수심이 formatDepth 경유가 아니다")
        XCTAssertTrue(src.contains("UnitConversion.formatDepth(averageDepth, unit: viewModel.settings.depthUnit, withSymbol: false)"),
                      "평균 수심이 formatDepth 경유가 아니다")
    }

    func testShareCardTimeAxisUsesOneFormatForBothLabels() throws {
        let src = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        XCTAssertTrue(src.contains("private func formatMidTime(_ t: TimeInterval, total: TimeInterval) -> String"),
                      """
                      시간축 포맷이 각 값의 h 유무로 정해진다 — 60~119분 다이브에서 중간은 '45:00'(m:ss), \
                      끝은 '1:30'(h:mm)이 되어 마지막이 중간보다 이른 시각처럼 읽힌다.
                      """)
        XCTAssertTrue(src.contains("formatMidTime(log.duration / 2, total: log.duration)"), "중간 라벨이 전체 길이를 넘기지 않는다")
        XCTAssertTrue(src.contains("formatMidTime(log.duration, total: log.duration)"), "끝 라벨이 전체 길이를 넘기지 않는다")
    }

    // MARK: - 계정 삭제: 어느 저장소가 지워졌는지 구분

    /// 삭제 순서가 ① CloudKit → ② 로컬 파일이라, ②에서 실패하면 클라우드는 **이미 영구 삭제**된 뒤다.
    /// 종전 `Bool`은 둘을 합쳐 "iCloud 삭제 실패 · 로컬 보존"이라는 정반대 안내를 냈다.
    func testDeletionOutcomeDistinguishesWhichStoreWasErased() throws {
        // 세 갈래가 실제로 존재하는지(컴파일 수준으로도 고정된다).
        let all: [AuthManager.AccountDeletionOutcome] = [.success, .cloudDeleteFailed, .localCleanupFailed]
        XCTAssertEqual(all.count, 3)

        let auth = compact(try source("DiveComputer/AuthManager.swift"))
        XCTAssertTrue(auth.contains("func deleteAccount() async -> AccountDeletionOutcome {"),
                      "deleteAccount가 아직 Bool을 돌려준다 — 어느 저장소가 지워졌는지 호출자가 알 수 없다")
        XCTAssertTrue(auth.contains("return .cloudDeleteFailed"), "CloudKit 실패 갈래가 없다")
        XCTAssertTrue(auth.contains("return .localCleanupFailed"), "로컬 정리 실패 갈래가 없다")
    }

    /// 이 결함의 진짜 해악은 오안내보다 **부활**이다: 실패 경로가 데이터 접근을 다시 열어
    /// 남은 로컬 로그가 방금 지운 클라우드 데이터를 재업로드했다.
    func testLocalCleanupFailureDoesNotReopenDataAccess() throws {
        let src = try source("DiveComputer/AccountDeletionView.swift")
        guard let r = src.range(of: "case .localCleanupFailed:") else {
            return XCTFail("localCleanupFailed 분기가 없다 — 두 실패가 여전히 합쳐져 있다")
        }
        let branch = compact(String(src[r.lowerBound...].prefix(700)))
        XCTAssertFalse(branch.contains("resumeDataAccessAfterFailedAccountDeletion()"),
                       """
                       클라우드가 지워진 뒤의 실패 경로에서 데이터 접근을 다시 연다 — dataAccessState가 \
                       .ready로 돌아가면 남은 로컬 로그가 다음 동기화에서 삭제된 클라우드 데이터를 되살린다 \
                       (사용자가 삭제를 요청한 뒤 앱이 스스로 재업로드).
                       """)
        XCTAssertTrue(branch.contains("deletionLocalCleanupFailed = true"), "전용 안내 상태를 세우지 않는다")

        // 반대로, 아무것도 지워지지 않은 CloudKit 실패에서는 접근을 여는 것이 맞다.
        guard let c = src.range(of: "case .cloudDeleteFailed:") else { return XCTFail("cloudDeleteFailed 분기가 없다") }
        let cloudBranch = compact(String(src[c.lowerBound..<r.lowerBound]))
        XCTAssertTrue(cloudBranch.contains("resumeDataAccessAfterFailedAccountDeletion()"),
                      "아무것도 지워지지 않았는데 데이터 접근이 막힌 채로 남는다")
    }

    func testBothFailureMessagesExistInEveryLocale() throws {
        let locales = ["en", "ko", "ja", "zh-Hans", "zh-Hant", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "ru", "tr"]
        for loc in locales {
            let s = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            for key in ["delete_account.failed_local_title", "delete_account.failed_local_message"] {
                XCTAssertEqual(s.components(separatedBy: "\"\(key)\"").count - 1, 1,
                               "\(loc)에 \(key)가 정확히 1회 있어야 한다 — 없으면 키가 그대로 노출된다")
            }
        }
    }

    // MARK: - 구독 표시 게이트

    /// '구독 관리'는 Apple 관리 시트에 **실제로 나오는** 플랜에만 보여야 한다.
    /// 1일권(Non-Renewing)은 그 시트에 나오지 않으므로 행을 띄우면 빈 시트로 끝난다.
    /// 반대로 오프라인 유예 중인 연·월 구독자는 트랜잭션 객체가 없어 게이트에서 탈락했다.
    func testManageRowIsGatedOnAutoRenewingPlansOnly() throws {
        let sub = compact(try source("DiveComputer/SubscriptionManager.swift"))
        XCTAssertTrue(sub.contains("var hasManageableSubscription: Bool { activePlan == .annual || activePlan == .monthly }"),
                      "자동갱신 플랜 판정이 없다")
        XCTAssertTrue(sub.contains("var hasPaidPlan: Bool { activePlan != .none }"),
                      "유예 포함 유료 플랜 판정이 없다")

        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        XCTAssertTrue(view.contains("if subscriptionManager.hasManageableSubscription {"),
                      "'구독 관리' 행이 여전히 hasRealEntitlement로 게이트된다 — 1일권에 빈 관리시트가 열린다")
        XCTAssertTrue(view.contains("if subscriptionManager.hasPaidPlan { subscriptionDetailsCard }"),
                      "구독 세부 정보가 유예 중인 결제자에게 사라진다")

        let del = compact(try source("DiveComputer/AccountDeletionView.swift"))
        XCTAssertTrue(del.contains("if subscriptionManager.hasManageableSubscription { activeSubscriptionWarning }"),
                      """
                      계정 삭제의 '구독은 자동 취소되지 않습니다' 경고가 1일권에도 뜬다(갱신되지 않으므로 \
                      틀린 안내) — 그리고 유예 중인 연·월 구독자에게는 사라진다.
                      """)
    }

    /// 복원 결과 판정과 프로모 게이트는 **기존 의미(트랜잭션 객체 보유)를 유지해야 한다** —
    /// 표시 게이트만 플랜 기준으로 바뀌었다. 셋 다 hasRealEntitlement로 남아 있는지 고정한다.
    func testRestoreAndPromoGatesStillUseTheRealEntitlement() throws {
        let sub = compact(try source("DiveComputer/SubscriptionManager.swift"))
        XCTAssertTrue(sub.contains("let restored = PromoConfig.isFreeActive ? hasRealEntitlement : isPro"),
                      "복원 결과 판정이 바뀌었다 — 프로모 중 거짓 '복원 성공'이 되살아난다")
        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        XCTAssertTrue(view.contains("if PromoConfig.isFreeActive && !subscriptionManager.hasRealEntitlement {"),
                      "프로모 배너 게이트가 바뀌었다")
        XCTAssertTrue(view.contains("let restored = PromoConfig.isFreeActive ? subscriptionManager.hasRealEntitlement : subscriptionManager.isPro"),
                      "복원 결과 판정이 바뀌었다")
    }

    // MARK: - 사진에 구워지는 것 (되돌릴 수 없다)

    func testWatermarkDoesNotBakeLocationByDefault() throws {
        XCTAssertFalse(WatermarkSettings.default.showLocation,
                       """
                       사진 워터마크가 기본으로 다이브 사이트 위치명을 굽는다. log.location은 입수 GPS가 있으면 \
                       역지오코딩으로 자동으로 채워지므로 사용자가 입력한 적이 없고, 한 번 픽셀에 새겨지면 \
                       되돌릴 수 없다.
                       """)
        // 전제 확인: 공유 시트용 기본값은 장소 표시가 맞다 — 사진 합성 경로만 따로 꺼야 한다.
        XCTAssertTrue(ShareCardOptions.persistedUnits.showLocation,
                      "공유 카드 기본값이 바뀌었다 — 이 결함의 전제를 재검토할 것")

        let src = compact(try source("DiveComputer/PhotoEditor/WatermarkRenderer.swift"))
        XCTAssertTrue(src.contains("options.showLocation = settings.showLocation"),
                      "워터마크 설정이 카드 옵션으로 전달되지 않는다")
        XCTAssertFalse(src.contains("renderOverlay(for: log, size: image.size, scale: image.scale)"),
                       "옵션 없이 렌더한다 — 기본값(장소·가스·SAC·잔압 전부 표시)이 그대로 사진에 구워진다")
    }

    // MARK: - 되돌릴 수 없는 동작 / 되돌릴 수 있어야 하는 동작

    func testLogbookSelectionIsClearedWhenTheSearchChanges() throws {
        let src = compact(try source("DiveComputer/DiveLogListView.swift"))
        XCTAssertTrue(src.contains(".onChange(of: searchText) { _, _ in if !selectedLogIDs.isEmpty { selectedLogIDs.removeAll() } }"),
                      """
                      검색어가 바뀌어도 선택이 남는다 — '삭제 (n)'이 지금 화면에 없는 다이브를 지우고, \
                      확인창은 개수만 보여준다. 되돌릴 수 없는 동작이다.
                      """)
    }

    func testDeveloperModeOffResetsTheTapCounter() throws {
        let src = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(src.contains(".onChange(of: developerModeUnlocked) { _, unlocked in if !unlocked { licenseTapCount = 0 } }"),
                      """
                      개발자 모드를 꺼도 탭 카운터가 7에 남는다 — 라이선스 행을 한 번만 더 탭하면 \
                      8 >= 7로 다시 켜지고 워치의 10 Hz 진단 CSV까지 재활성된다.
                      """)
    }
}
