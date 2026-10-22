//
//  PromoPlanHonestyTests.swift
//  DiveComputerTests
//
//  v2.0.2 — 무료 프로모 기간에 구독을 **지어내지도, 지우지도** 않는다.
//
//   · 2.0.1(148)의 setStatus는 프로모 중 activePlan을 .annual로 채웠다. 구매한 적 없는 사용자에게
//     '연간 플랜 + 실제 연간 가격' 세부 정보 카드, '구독 관리' 행(자기 상품이 없는 Apple 시트),
//     계정 삭제의 "구독은 자동으로 취소되지 않습니다" 경고가 한꺼번에 떴다 — 셋 다 거짓이고
//     같은 화면 위쪽의 프로모 배너("구독 없이 무료")와 정면으로 모순된다.
//   · 반대로 그 줄을 지우기만 하면 안 된다: 프로모 중엔 status가 늘 .active라
//     checkEntitlementStatus의 유예 분기 두 곳이 `if status.hasAccess { return }`에서 먼저 반환돼
//     도달 불가다. 그래서 오프라인으로 앱을 켠 실제 연·월 결제자가 플랜을 잃고 관리 행·삭제
//     경고가 사라진다(v2.0.1 감사 P2 인구, 결제가 계속되는 방향). → 구매 기록(유예 anchor)이
//     있을 때만 복원한다: SubscriptionManager.promoDisplayPlan.
//   · 상태 헤더 부제도 같은 원칙 — **플랜이 없을 때만** "구독 없음"이라고 말한다.
//   · 플랜이 없을 때의 이름·가격을 연간 상품으로 대체하지 않는다(Release에서 가격을 지어내지
//     않는다는 규칙과 같은 부류).
//

import XCTest
@testable import DiveComputer

final class PromoPlanHonestyTests: XCTestCase {

    // MARK: - 헬퍼 (테스트 메서드는 인자를 받지 않는다 — #filePath는 여기에만 둔다)

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다 — 줄바꿈/들여쓰기 변경에 흔들리지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private let locales = ["en", "ko", "ja", "zh-Hans", "zh-Hant", "de", "es",
                           "fr", "it", "nl", "pl", "pt-BR", "ru", "tr"]

    private var fixedNow: Date { Date(timeIntervalSince1970: 1_800_000_000) }
    private var day: TimeInterval { 24 * 60 * 60 }

    private func promoPlan(_ planRaw: String?, _ expiryOffsetDays: Double?) -> ActivePlan? {
        let expiry = expiryOffsetDays.map { fixedNow.addingTimeInterval($0 * day) }
        return SubscriptionManager.promoDisplayPlan(lastPaidExpiry: expiry,
                                                    lastPaidPlanRaw: planRaw,
                                                    now: fixedNow)
    }

    // MARK: - 1. 표시용 플랜은 '실제 구매 기록'에서만 나온다 (순수 함수 — StoreKit 무관)

    func testPromoDisplayPlanRestoresOnlyARealPurchaseAnchor() {
        // 구매한 적 없는 프로모 사용자 — 2.0.1이 여기에 '연간 플랜'을 붙여 세 화면이 거짓말했다.
        XCTAssertNil(promoPlan(nil, nil),
                     "구매 기록이 없는데 플랜이 생겼다 — 세부 정보 카드·'구독 관리' 행·계정 삭제 경고가 모두 거짓이 된다")
        XCTAssertNil(promoPlan("annual", nil), "만료 anchor 없이 플랜만으로 복원하면 안 된다")
        XCTAssertNil(promoPlan(nil, -3), "플랜 anchor 없이 만료시각만으로 복원하면 안 된다")

        // 오프라인 유예(만료 후 7일 이내)의 실제 결제자 — 관리 행/삭제 경고를 잃으면 안 된다.
        XCTAssertEqual(promoPlan("annual", -3), .annual,
                       "오프라인 유예 중인 연간 결제자가 플랜을 잃는다 — '구독 관리' 행과 계정 삭제의 자동취소 경고가 사라진다")
        XCTAssertEqual(promoPlan("monthly", -3), .monthly,
                       "월 결제자에게 연간 라벨/가격이 뜨거나 플랜이 사라진다")

        // 유예 창(7일)을 넘긴 옛 구독자 — 되살리지 않는다.
        XCTAssertNil(promoPlan("annual", -8), "유예 창을 넘긴 만료 구독이 되살아난다 — 취소할 것이 없는 사람에게 관리/취소 안내가 뜬다")

        // 미래-만료(StoreKit 일시 공백) — 아직 유효한 결제자.
        XCTAssertEqual(promoPlan("annual", 30), .annual, "미래-만료 방어가 프로모 경로에서 빠졌다")
        XCTAssertEqual(promoPlan("monthly", 30), .monthly, "미래-만료 방어가 프로모 경로에서 빠졌다")

        // 1일권·없음·알 수 없는 값은 이 경로의 도메인이 아니다(Non-Renewing은 Apple 관리 시트에 없다).
        XCTAssertNil(promoPlan("dayPass", 30), "1일권이 '관리 가능한 구독'으로 복원되면 빈 관리 시트가 열린다")
        XCTAssertNil(promoPlan("none", 30), "플랜 없음이 복원 대상이 되면 안 된다")
        XCTAssertNil(promoPlan("annual!", 30), "알 수 없는 raw 값이 플랜으로 해석된다")
    }

    // MARK: - 2. 프로모 분기는 접근만 열고, 플랜은 지어내지 않는다

    func testPromoBranchFabricatesNoPlan() throws {
        let sub = compact(try source("DiveComputer/SubscriptionManager.swift"))

        guard let start = sub.range(of: "if PromoConfig.isFreeActive { status = .active"),
              let end = sub.range(of: "} else { status = newStatus", range: start.upperBound..<sub.endIndex) else {
            return XCTFail("setStatus의 프로모 분기를 찾지 못했다 — 형태가 바뀌었으면 이 계약을 다시 세울 것")
        }
        let promoBranch = String(sub[start.upperBound..<end.lowerBound])

        // 무료 접근 부여는 그대로 — 없애면 프로모 사용자가 전면 페이월로 떨어진다.
        XCTAssertTrue(promoBranch.contains("isPro = true"),
                      "프로모 분기의 무료 접근 부여(isPro)가 사라졌다")

        for fabricated in [".annual", ".monthly", ".dayPass"] {
            XCTAssertFalse(promoBranch.contains(fabricated),
                           """
                           프로모 분기가 플랜(\(fabricated))을 지어낸다 — 구매한 적 없는 사용자에게 \
                           '플랜 + 실제 가격' 세부 정보 카드, '구독 관리' 행, 계정 삭제의 \
                           '구독은 자동 취소되지 않습니다' 경고가 한꺼번에 뜬다.
                           """)
        }
        // 복원은 **플랜이 비어 있을 때만** 한다. `activePlan == .none,` 항을 빼면 이미 확정된
        // 현재 플랜(1일권 포함)을 만료된 옛 구매 기록으로 덮어쓴다 — 나머지 단언은 전부 통과한다.
        XCTAssertTrue(promoBranch.contains("if activePlan == .none, let anchored = Self.promoDisplayPlan("),
                      "복원 가드에서 'activePlan == .none'이 빠졌다 — 현재 플랜을 옛 구매 기록이 덮어쓴다")
        XCTAssertTrue(promoBranch.contains("Self.promoDisplayPlan("),
                      """
                      프로모 분기가 구매 기록(유예 anchor) 복원을 하지 않는다 — 프로모 중엔 유예 분기가 \
                      status.hasAccess 조기반환으로 도달 불가라, 오프라인으로 앱을 켠 실제 연·월 결제자가 \
                      '구독 관리' 행과 계정 삭제 경고를 잃는다(v2.0.1 감사 P2).
                      """)

        // 가짜 대입을 파일 어디로 옮겨도(시드 포함) 잡는다.
        XCTAssertFalse(sub.contains("activePlan = .annual"),
                       "실제 엔타이틀먼트 판정 밖에서 연간 플랜을 대입한다")
        XCTAssertFalse(sub.contains("activePlan = .monthly"),
                       "실제 엔타이틀먼트 판정 밖에서 월간 플랜을 대입한다")
        XCTAssertTrue(sub.contains("@Published var activePlan: ActivePlan = .none"),
                      "activePlan의 초기값이 바뀌었다 — 프로모 분기 밖에서 플랜을 지어내는 변형이다")

        // 이 수정은 표시 게이트가 '플랜 기준'이라는 전제 위에 있다(2.0.1 감사 P2).
        XCTAssertTrue(sub.contains("var hasPaidPlan: Bool { activePlan != .none }"),
                      "유료 플랜 판정이 바뀌었다 — 이 수정의 전제가 무너진다")
        XCTAssertTrue(sub.contains("var hasManageableSubscription: Bool { activePlan == .annual || activePlan == .monthly }"),
                      "관리 가능 플랜 판정이 바뀌었다")
    }

    // MARK: - 3. 상태 헤더 부제가 같은 화면의 프로모 배너와 모순되지 않는다

    func testPromoStatusSubtitleDoesNotClaimASubscription() throws {
        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        let promoBranch = "if PromoConfig.isFreeActive && !subscriptionManager.hasPaidPlan { return \"subscription.status_promo_desc\".localized }"

        guard let promoRange = view.range(of: promoBranch) else {
            return XCTFail("프로모 사용자에게 여전히 '구독이 활성화되어 있습니다'라고 말한다 — 바로 위 배너(\"구독 없이 무료\")와 모순된다")
        }
        guard let genericRange = view.range(of: "return \"subscription.status_active_generic\".localized") else {
            return XCTFail("상태 부제의 일반 분기를 찾지 못했다 — 이 계약을 다시 세울 것")
        }
        XCTAssertTrue(promoRange.lowerBound < genericRange.lowerBound,
                      "프로모 분기가 일반 '구독 활성' 분기 뒤에 있어 도달하지 않는다")

        XCTAssertFalse(view.contains("if PromoConfig.isFreeActive && !subscriptionManager.hasRealEntitlement { return"),
                       """
                       부제가 hasRealEntitlement로 게이트된다 — 오프라인·미래-만료 유예 중인 실제 연·월 \
                       결제자는 트랜잭션 객체가 없어 이 조건이 참이 되고, 같은 화면이 그들에게 세부 정보 \
                       카드와 '구독 관리' 행을 그리는데 헤더만 '구독이 없습니다'라고 말하게 된다.
                       """)

        // 배너 게이트는 '진짜 결제 여부' 기준 그대로(AuditRoundTwoFixesTests가 고정하는 계약).
        XCTAssertTrue(view.contains("if PromoConfig.isFreeActive && !subscriptionManager.hasRealEntitlement { promoFreeBanner }"),
                      "배너 게이트까지 바꿨다 — 배너는 hasRealEntitlement 기준이 맞다")

        // 1일권 분기는 그대로 살아 있어야 한다(LocalizationCoverageTests L4와 같은 계약).
        XCTAssertTrue(view.contains("subscriptionManager.activePlan == .dayPass"),
                      "1일권 분기가 사라졌다")
    }

    // MARK: - 4. 새 문구는 14개 로케일 전부에 있어야 한다 (없으면 키가 화면에 그대로 노출된다)

    func testPromoStatusStringExistsInEveryLocale() throws {
        for loc in locales {
            let s = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertEqual(s.components(separatedBy: "\"subscription.status_promo_desc\"").count - 1, 1,
                           "\(loc)에 subscription.status_promo_desc가 정확히 1회 있어야 한다 — 없으면 키 문자열이 그대로 화면에 노출된다")
        }
    }

    // MARK: - 5. 플랜이 없으면 이름도 가격도 연간 상품으로 대체하지 않는다

    func testNonePlanHasNoAnnualFallbackLabelOrPrice() throws {
        let view = compact(try source("DiveComputer/SubscriptionView.swift"))
        guard let planStart = view.range(of: "private var planName: String {"),
              let priceStart = view.range(of: "private var priceDisplay: String {"),
              let renewalStart = view.range(of: "private var renewalLabel: String {") else {
            return XCTFail("planName/priceDisplay/renewalLabel 접근자를 찾지 못했다 — 이 계약을 다시 세울 것")
        }
        let planBody = String(view[planStart.upperBound..<priceStart.lowerBound])
        let priceBody = String(view[priceStart.upperBound..<renewalStart.lowerBound])

        XCTAssertFalse(planBody.contains("case .none: return subscriptionManager.annualProduct"),
                       "플랜 없음이 연간 상품 이름으로 표시된다 — 구매한 적 없는 사용자에게 '연간 구독 중'으로 읽힌다")
        XCTAssertTrue(planBody.contains("case .none: return \"—\""),
                      "플랜 없음의 이름이 정직한 값이 아니다")

        XCTAssertFalse(priceBody.contains("case .none: if let p = subscriptionManager.annualProduct"),
                       "플랜 없음이 연간 상품 가격으로 표시된다 — Release에서 가격을 지어내지 않는다는 규칙과 같은 결함")
        XCTAssertTrue(priceBody.contains("case .none: return \"—\""),
                      "플랜 없음의 가격이 정직한 값이 아니다")
    }
}
