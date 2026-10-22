//
//  DatumStatusInk.swift
//  DiveComputer (iPhone)
//
//  Datum 정리분(2026-09-28) — 오너 결정 2026-09-27 §1.1(액센트는 선택·주요 액션·정보 강조에만)·§1.3(빨강은 안전 의미,
//  초록은 안전 또는 명확한 완료가 아니면 제거). datum/foundation이 점수 링·'전체 기록'·3D 경로·심박·최소 대기 종료를 걷은 뒤
//  비교 페이지에 남아 있던 것들이다: 마이의 Pro 배지와 구독 행의 초록 선물 상자, 구독 화면의 초록 프로모 배너·체험 표시,
//  로그 상세의 채운 '스쿠버' 알약, AI 카드의 테두리, 로그북 최대 수심의 장식 액센트.
//
//  규칙(DatumTokens.swift 머리 주석과 같다): 모두 `datum:`을 받는 순수 함수다. 켠 쪽은 Datum.Color.*만 쓴다 — DiveColors의
//  재지정 토큰은 전역 플래그를 다시 읽어서, 테스트가 켠 쪽을 불러도 레거시 값이 돌아온다. 끈 쪽은 이 변경 전 호출부의 식을
//  그대로 돌려준다(플래그 OFF 화면 불변 — DatumPolishTests S1–S5가 고정하고, 끈 쪽의 이전 값은 S3이 리터럴로 고정한다).
//  계산·판정·문구는 건드리지 않는다.
//

#if os(iOS)
import SwiftUI

enum DatumStatusInk {

    // MARK: - 마이 · 아이덴티티 카드의 Pro 배지

    /// 구독 여부는 안전 판정도 완료 상태도 아니다. 초록 왕관·초록 알약 대신 '전체 기록' 배지와 같은 중립 칩
    ///   (글리프 text.secondary · 바탕 fill.track, DataProvenance.tint/badgeFill과 같은 짝). 'Pro' 글자는 종전처럼 text.primary.
    static func proBadgeGlyph(datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : DiveColors.statEmerald
    }

    static func proBadgeFill(datum: Bool) -> Color {
        datum ? Datum.Color.fillTrack : DiveColors.statEmerald.opacity(0.14)
    }

    // MARK: - 구독 상태의 색 역할 (마이 구독 행과 구독 화면 헤더가 함께 쓰는 표)

    /// 구독 상태는 안전 판정이 아니다 — Datum에서 상태색(clear · caution · critical, 감사를 거친 다이브 경보색)을 쓰지 않는다
    ///   (리뷰 2026-09-28: 첫 정리판은 만료·미구독·**로딩**을 caution으로 칠했고, 같은 로딩이 구독 화면 헤더에서는 중립이었다).
    ///   행과 헤더는 이 한 표에서 역할을 받고, 역할별 색만 각자의 자리에 맞게 고른다.
    enum SubscriptionInkRole: Equatable {
        /// 로딩 · 미구독 — 알릴 것도 할 일도 없다(중립).
        case quiet
        /// 체험 · 구독 중(무료 프로모 포함) — 이용 중.
        case entitled
        /// 만료 — 다이버가 할 일(구독 확인)이 있다. 위험은 아니다 → 정보 강조(액센트, §1.1).
        case actionNeeded
    }

    static func subscriptionRole(_ status: SubscriptionStatus) -> SubscriptionInkRole {
        switch status {
        case .loading, .notSubscribed: return .quiet
        case .inTrial, .active: return .entitled
        case .expired: return .actionNeeded
        }
    }

    // MARK: - 마이 · 구독 행 아이콘 (선물 상자 · 인증 · 왕관)

    /// 옆 행들(text.secondary)과 같은 중립이 기본 — 초록은 완료 신호가 아니고, 이용 중인 것은 알릴 소식이 아니다.
    ///   할 일이 있는 만료만 액센트(정보 강조)다. 빨강·주의색은 쓰지 않는다(§1.3, 위 역할 표).
    static func subscriptionRowIcon(_ status: SubscriptionStatus, datum: Bool) -> Color {
        if datum {
            switch subscriptionRole(status) {
            case .quiet, .entitled: return Datum.Color.textSecondary
            case .actionNeeded: return Datum.Color.accent
            }
        }
        switch status {
        case .inTrial: return DiveColors.statEmerald
        case .active: return DiveColors.statEmerald
        case .expired: return DiveColors.statRose
        case .notSubscribed, .loading: return DiveColors.statAmber
        }
    }

    // MARK: - 구독 화면 · 무료 프로모 배너

    /// 선물 상자는 이 배너가 알리는 소식이다 — 정보 강조(액센트). 초록 틴트 바탕과 테두리는 걷고 보통 카드로 둔다
    ///   (Datum 카드는 테두리 없이 톤으로 분리된다 — GlassCardModifier).
    static func promoBannerGlyph(datum: Bool) -> Color {
        datum ? Datum.Color.accent : DiveColors.statEmerald
    }

    static func promoBannerFill(datum: Bool) -> Color {
        datum ? Datum.Color.bgCard : DiveColors.statEmerald.opacity(0.12)
    }

    /// Datum에서는 그리지 않는다(투명).
    static func promoBannerBorder(datum: Bool) -> Color {
        datum ? .clear : DiveColors.statEmerald.opacity(0.3)
    }

    // MARK: - 구독 화면 · 상태 헤더와 체험 진행

    /// 상태 헤더의 원·아이콘 색 — 위 역할 표를 행과 함께 쓴다. 헤더는 이 화면의 주제라 이용 중(체험 = 구독 중)도 액센트로
    ///   알리고, 만료는 할 일이 있어 액센트다(무엇인지는 글리프 exclamationmark와 제목이 말한다 — 색만으로 구분하지 않는다).
    ///   로딩·미구독은 종전과 같은 중립(3차 글자).
    static func subscriptionHeaderTint(_ status: SubscriptionStatus, datum: Bool) -> Color {
        if datum {
            switch subscriptionRole(status) {
            case .quiet: return Datum.Color.textTertiary
            case .entitled, .actionNeeded: return Datum.Color.accent
            }
        }
        switch status {
        case .loading: return DiveColors.iphoneLabelTertiary
        case .inTrial: return DiveColors.statEmerald
        case .active: return DiveColors.depth
        case .expired: return DiveColors.statRose
        case .notSubscribed: return DiveColors.iphoneLabelTertiary
        }
    }

    /// 상태 헤더 카드의 테두리 — 종전은 상태색 25 %. Datum 카드에는 테두리가 없다(투명).
    static func subscriptionHeaderBorder(_ status: SubscriptionStatus, datum: Bool) -> Color {
        datum ? .clear : subscriptionHeaderTint(status, datum: false).opacity(0.25)
    }

    /// 체험 진행 바와 'n일 남음' — 진행 표시는 완료 신호가 아니다(액센트).
    static func trialProgress(datum: Bool) -> Color {
        datum ? Datum.Color.accent : DiveColors.statEmerald
    }

    // MARK: - 로그 상세 · 모드 알약('스쿠버' / '프리다이빙')

    /// 모드는 식별 라벨이지 주요 액션이 아니다. 채운 파랑·주황 알약(흰 글자) 대신 '전체 기록'과 같은 중립 칩 — 모드는 글리프
    ///   (water.waves / wind)와 이름이 말한다. 채움은 fill.track, 글자·글리프는 text.secondary.
    static func modeChipFill(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? Datum.Color.fillTrack : DetailFillTokens.modeBadge(mode)
    }

    static func modeChipForeground(datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : .white
    }

    // MARK: - 로그북 행 · 모드 배지 (40pt 스퀘어클)

    /// 로그 상세 헤더의 모드 칩과 같은 판단(리뷰 2026-09-28): 모드는 식별 라벨이다. 같은 모드가 상세에서는 중립 칩, 로그북에서는
    ///   액센트 배지로 보였다 — `DiveMode.primaryColor(datum:)`가 스쿠버를 액센트로 옮기면서 식별 표시까지 액센트가 번졌다.
    ///   Datum에서는 상세 칩과 같은 짝(바탕 fill.track · 글리프 text.secondary)이고, 스쿠버·프리다이빙은 글리프(water.waves · wind)가
    ///   구분한다. 끈 쪽은 변경 전 호출부의 식(`mode.primaryColor` · 그 14 %) 그대로다.
    static func logbookModeBadgeFill(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? Datum.Color.fillTrack : mode.primaryColor(datum: false).opacity(0.14)
    }

    static func logbookModeBadgeGlyph(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : mode.primaryColor(datum: false)
    }

    // MARK: - 투데이 · 최근 다이브 카드 (FigmaRecentDiveCard)

    /// 로그북 행과 같은 역할의 카드다(투데이 '최근 다이빙'). 모드 배지(IconBadge — 색 8 % 바탕 · 12 % 테두리 · 글리프)는 로그북
    ///   배지와 같은 중립 글리프 색을 받고, 수심 값은 옆의 시간 값과 같은 text.secondary다 — 값에 칠한 모드 색은 로그북 요약의 최대 수심
    ///   액센트와 같은 장식이다(logbookMaxDepthValue). 끈 쪽은 변경 전 식(`mode.primaryColor`) 그대로다.
    static func recentCardBadge(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? logbookModeBadgeGlyph(mode, datum: true) : mode.primaryColor(datum: false)
    }

    static func recentCardDepthValue(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : mode.primaryColor(datum: false)
    }

    // MARK: - 로그 상세 · 헤더의 장소·날짜 글리프

    /// 장소 핀과 달력 글리프는 옆 글자(장소 text.secondary · 날짜 text.primary)의 표지일 뿐 선택·주요 액션·정보 강조가 아니다
    ///   (§1.1). Datum에서는 장소 줄과 같은 중립(text.secondary). 끈 쪽은 변경 전 식(`modeColor`) 그대로.
    static func detailMetaGlyph(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : mode.primaryColor(datum: false)
    }

    // MARK: - 로그 상세 · 'AI 리포트 생성' 버튼 테두리

    /// 바로 위 AI 카드와 같은 판단 — Datum 카드는 테두리 없이 톤으로 분리된다(투명). 버튼의 아이콘·진행 표시는 이 화면의 주요
    ///   액션이라 모드 색(스쿠버 = 액센트)을 그대로 쓴다. 끈 쪽은 변경 전 식(`modeColor.opacity(0.3)`) 그대로.
    static func generateReportBorder(_ mode: DiveMode, datum: Bool) -> Color {
        datum ? .clear : mode.primaryColor(datum: false).opacity(0.3)
    }

    // MARK: - 로그 상세 · AI 카드 테두리

    /// 종전은 점수색 30 %(Datum에서는 액센트 30 %) 테두리 — 점수 링이 이미 점수를 말한다. Datum 카드는 테두리 없이 톤으로
    ///   분리된다(투명). 합성 리포트의 중립 테두리도 같은 이유로 걷는다.
    static func aiCardBorder(hideScore: Bool, score: Int, datum: Bool) -> Color {
        if datum { return .clear }
        return hideScore ? DiveColors.iphoneCardBorder
                         : DiveColors.scoreColor(for: score, datum: false).opacity(0.3)
    }

    // MARK: - 로그북 요약 · 최대 수심 값

    /// 세 칸(총 시간 · 최대 수심 · 평균 수심) 중 최대 수심만 브랜드 액센트였다 — 장식이다. Datum에서는 옆 두 값과 같은
    ///   중립(text.secondary, 두 값이 쓰는 iphoneLabelSecondary의 Datum 값)이다.
    static func logbookMaxDepthValue(datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : DiveColors.statCyan
    }
}
#endif
