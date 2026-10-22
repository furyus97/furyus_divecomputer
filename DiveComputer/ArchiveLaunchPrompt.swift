//
//  ArchiveLaunchPrompt.swift
//  DiveComputer (iPhone)
//
//  2.2 통합 w2 (권한 레인 오너 질문 → 오케스트레이터 결정, 오너 결정 §13의 연장): 기본 보관함 사용자에게 **실행할 때 무엇을
//  자동으로 띄우는가**.
//
//  권한 레인(2.2 wave2)은 기본 보관함(.archiveBasic) 사용자 모두에게 실행당 1회 닫을 수 있는 페이월 시트를 자동으로 띄웠다.
//  구매한 적이 없는 사용자(프로모가 끝난 뒤 기록을 보러 들어온 사람)에게는 매 실행이 광고로 시작하는 셈이고, §13의
//  '과거 기록 접근은 막지 않는다'와 결이 어긋난다. 그래서:
//   · 구매 이력이 없는 보관함 사용자 — 자동 페이월을 띄우지 않는다. 페이월은 유료 기능(AI 리포트 생성, Studio 새 프로젝트,
//     워치 새 다이빙 안내)을 누르거나 상단 보관함 배너의 'Pro 받기'를 눌렀을 때만 뜬다.
//     대신 **프로모 기간에 이 기기에서 앱을 쓴 사람에게만, 프로모가 끝난 뒤 첫 실행에 한 번** 정보 알림을 띄운다
//     ('무료 기간이 끝났다 — 기록·상세·내보내기·iCloud 백업은 계속 쓸 수 있고, 새 AI 리포트·새 Studio 프로젝트·워치 새 다이빙에
//     Pro가 필요하다'). 프로모가 끝난 뒤 설치한 사람에게 '무료 기간이 끝났다'는 사실이 아니므로 띄우지 않는다.
//   · 구독 이력이 있는 만료 사용자 — 종전 동작 그대로(실행당 1회 닫을 수 있는 페이월, v1.2 2026-06). 이 결정은 구매하지 않은
//     사용자에 대한 것이라 바꾸지 않았다(오너 확인 항목).
//
//  상태는 키 하나(`entitlement.promoEndNotice.v1`): 없음 = 프로모 중에 이 기기에서 본 적 없음, "armed" = 프로모 중에 봤다(종료 뒤
//  안내 대상), "shown" = 안내를 띄웠다. 계정 삭제가 지운다(AuthManager, iOS 전용 블록). 기기 UX 상태라 iCloud에 올리지 않는다.
//

#if os(iOS)
import Foundation

nonisolated enum ArchiveLaunchPrompt {

    enum Decision: Equatable {
        case none
        /// 구독 이력이 있는 만료 사용자 — 종전 그대로 닫을 수 있는 페이월 시트.
        case paywall
        /// 구매 이력 없이 프로모를 쓰던 사용자 — 프로모 종료 뒤 한 번만 정보 알림.
        case promoEndedNotice
    }

    enum NoticeState: String, Equatable {
        case armed
        case shown
    }

    static let noticeStateKey = "entitlement.promoEndNotice.v1"

    /// 계정 삭제 목록이 소비하는 키(손으로 적지 않는다).
    static var allKeys: [String] { [noticeStateKey] }

    /// 실행당 한 번(메인 화면이 처음 나타날 때, 안전 고지가 닫힌 뒤) 무엇을 자동으로 띄울지 — 순수 함수.
    static func decide(access: EntitlementAccess, hadSubscription: Bool, promoActive: Bool,
                       noticeState: NoticeState?) -> Decision {
        guard access == .archiveBasic else { return .none }
        if hadSubscription { return .paywall }
        if !promoActive && noticeState == .armed { return .promoEndedNotice }
        return .none
    }

    /// 프로모 중에 이 기기에서 앱을 썼는지 기록한다 — 한 번 무장되면 프로모가 끝나도 그대로(안내를 띄울 때만 .shown).
    static func state(afterObservingPromoActive promoActive: Bool, current: NoticeState?) -> NoticeState? {
        (promoActive && current == nil) ? .armed : current
    }

    static func load(_ defaults: UserDefaults = .standard) -> NoticeState? {
        defaults.string(forKey: noticeStateKey).flatMap(NoticeState.init(rawValue:))
    }

    static func save(_ state: NoticeState?, _ defaults: UserDefaults = .standard) {
        if let state {
            defaults.set(state.rawValue, forKey: noticeStateKey)
        } else {
            defaults.removeObject(forKey: noticeStateKey)
        }
    }

    /// 실행할 때마다 부른다 — 프로모가 진행 중이면 무장한다(바뀔 때만 쓴다).
    static func notePromo(active: Bool, defaults: UserDefaults = .standard) {
        let current = load(defaults)
        let next = state(afterObservingPromoActive: active, current: current)
        if next != current { save(next, defaults) }
    }
}
#endif
