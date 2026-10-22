//
//  UIRenewal.swift
//  DiveComputer (iPhone)
//
//  "Pressure Slate" 리뉴얼 phase feature flags — docs/ux-renewal/PROPOSAL-pressure-slate-v1.md §G.
//
//  v2.1 (2026-09-21, 오너 parity 매트릭스 승인): **Phase 2·3은 Release ON이다.** 출시 UI는 4탭(투데이/로그/플랜/마이)이고
//  DEBUG와 Release가 같은 화면을 그린다. 롤백 = 아래 두 `#else`를 false로(즉시, 코드 revert 불요) — 레거시 5탭 경로
//  (ImprovedHomeView · ProfileTabView · Studio 탭)는 Phase 7 정리 전까지 그대로 남아 있다. 엔진/모델은 어느 phase에도 비접촉.
//
//  DEBUG에서 레거시 경로 검증이 필요하면 런치 인자 `-uirLegacy`로 전체 OFF(Release에는 이 인자가 없다).
//  Phase 5 DiveBrief는 이번 전환에 포함되지 않는다 — DEBUG에서도 opt-in(`-uirDiveBrief`), Release OFF(아래 주석).
//  Datum(2.3 디자인 개편, 오너 결정 2026-09-27 §1.10)은 화면별 플래그 넷이다(오너 추가 결정 3·5, 2026-09-28) — Release ON,
//  DEBUG 기본값도 ON(출시본과 같다). `-uirLegacy`가 넷을 함께 끄고, `-uirDatumOff surfaces,classic`이 이름을 댄 화면만 끈다(아래 절).
//

import Foundation

enum UIRenewal {
    #if DEBUG
    private static let legacyOverride = ProcessInfo.processInfo.arguments.contains("-uirLegacy")
    /// Phase 5 opt-in — 워치의 같은 플래그가 `-uirVNext`로 켜지므로 그 인자도 받는다(한 인자로 양쪽이 같이 켜지게).
    private static let diveBriefOptIn = ProcessInfo.processInfo.arguments.contains("-uirDiveBrief")
        || ProcessInfo.processInfo.arguments.contains("-uirVNext")
    #endif

    /// Phase 2: iPhone 4탭 IA(Today/Logbook/Plan/Me) + 상태 기반 Today + Studio 강등(Me 라이브러리).
    /// 승인 조건 1: `.RealtimeDataReceived` 옵저버(Active Dive Hero ④)는 미승인 — 이번 리뉴얼 제외.
    static var phase2TodayIA: Bool {
        #if DEBUG
        return !legacyOverride
        #else
        return true     // v2.1: Release ON (오너 parity 승인 2026-09-21). 롤백은 여기를 false로.
        #endif
    }

    /// Phase 3: 데이터 출처(provenance) UX — Logbook/Detail/Analysis 뱃지·5분할·합성 리포트 게이트.
    /// 승인 조건 4: 모델 변경 없음, 'Measured'→'Full record', 수온 "출처 미기록 · 센서 또는 추정".
    static var phase3Provenance: Bool {
        #if DEBUG
        return !legacyOverride
        #else
        return true     // v2.1: Release ON — Phase 2와 같이 켠다(상세 IA·출처 뱃지는 4탭 화면들과 한 세트로 검토됐다).
        #endif
    }
    /// Phase 4: Watch VNext 렌더러 — 미구현(선언만).
    static var phase4WatchRenderer: Bool { false }
    /// Phase 5: DiveBrief — Plan→Watch 버전드 스냅샷(표시 전용 v1, WC 신규 타입만).
    /// v2.1 (리뉴얼 전환 준비): DEBUG에서도 opt-in(`-uirDiveBrief`, 또는 워치와 같은 `-uirVNext`). 워치의 수신 표시는
    ///   `-uirVNext`로만 켜지는 미출시 경로다(watch UIRenewal.phase5DiveBrief). 아이폰만 기본 ON이면 디버그 빌드가
    ///   '받을 곳 없는 보내기 카드'를 그리고, parity 캡처에도 출시하지 않을 카드가 찍힌다 — 기본값이 출시본과 다른
    ///   검증 도구는 없는 것보다 나쁘다(CLAUDE.md 'Debug builds must render what ships'). Phase 2·3 전환과는 별개로,
    ///   이 플래그는 실기기에서 아이폰→워치 왕복을 확인한 뒤 양쪽을 함께 켠다.
    static var phase5DiveBrief: Bool {
        #if DEBUG
        return !legacyOverride && diveBriefOptIn
        #else
        return false
        #endif
    }
    // ── Datum (2.3 디자인 개편) — 화면별 플래그 — BEGIN ──
    /// Datum 디자인 언어(오너 결정 2026-09-27 §1, 제안서 'DiveCore Datum' 2026-09-26)는 **화면별 플래그** 뒤에 있다 — 오너 추가 결정 3
    ///   (2026-09-28): "플래그를 화면별로 나눠 Release에서 켠다(iPhone: 색·배경 / 탭 바·투데이 / 프로필 차트, 워치: 클래식 / Ready /
    ///   프리다이빙 색). 되돌리기는 화면별 플래그 한 줄." 추가 결정 5가 워치 클래식도 Datum ON으로 정했다.
    ///   - datumSurfaces: 색·배경 — 토큰 재지정(Datum.pick 기본값, DiveColors/SlateColors), 카드 표면, 안전 판정 밖 초록·빨강 회수,
    ///     상태 잉크(DatumStatusInk), 시트 바탕(PaywallView).
    ///   - datumNavigation: 시스템 탭 바(§1.4)·투데이 라지 타이틀과 본문 여백(§1.5)·탭 바 아래 여백(TabBarBottomClearance).
    ///   - datumProfileChart: 로그 상세 프로필 — 수심 차트 + 같은 시간축의 수온 띠(§1.8).
    ///   - datumClassic: 워치 클래식(미니멀)이 Datum 재도안인가 — 아이폰은 '다이빙 디스플레이'의 테마 선택·미리보기만 이것으로 가른다.
    ///     워치 타깃의 같은 이름 플래그와 한 쌍이다(같은 Release 값, 같은 DEBUG 인자). 읽는 곳은 DatumClassicGate 하나다.
    /// **Release는 넷 다 ON.** 롤백은 그 플래그의 `#else` 한 줄을 false로 — 호출부는 제 화면의 플래그만 읽으므로 한 화면만 돌아간다.
    ///   DEBUG 기본값은 출시본과 같다(CLAUDE.md 'Debug builds must render what ships'). `-uirLegacy`는 리뉴얼 전체(Datum 넷 포함)를 끄고,
    ///   `-uirDatumOff surfaces,classic`은 이름을 댄 화면만 끈다(`all`은 넷 다, `datum` 접두는 있어도 없어도 된다). 워치도 같은 인자를 읽는다.
    ///   UIRenewalFlagContractTests · DatumIntegrationContractTests I1이 선언 하나·Release 값·DEBUG 규칙을 고정한다.
    static var datumSurfaces: Bool {
        #if DEBUG
        return datumDebugValue(.surfaces)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 3, 2026-09-28). 롤백은 여기를 false로.
        #endif
    }
    static var datumNavigation: Bool {
        #if DEBUG
        return datumDebugValue(.navigation)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 3, 2026-09-28). 롤백은 여기를 false로.
        #endif
    }
    static var datumProfileChart: Bool {
        #if DEBUG
        return datumDebugValue(.profileChart)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 3, 2026-09-28). 롤백은 여기를 false로.
        #endif
    }
    static var datumClassic: Bool {
        #if DEBUG
        return datumDebugValue(.classic)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 5, 2026-09-28). 롤백은 여기와 워치 UIRenewal.datumClassic을 함께 false로.
        #endif
    }

    /// 시스템 탭 바가 실제로 보이는가 — 리뉴얼 4탭(phase2TodayIA) **이고** 탭 바 플래그(datumNavigation)가 켜져 있을 때만이다.
    ///   플래그가 아니라 두 플래그의 곱이다(선언이 늘지 않고, 롤백은 여전히 각 플래그의 `#else` 한 줄). 탭 바 크롬(RenewalTabBarChrome)과
    ///   재탭 바인딩, 탭 바 아래 여백(TabBarBottomClearance 호출부 · TabBarListBottomMargin)이 모두 이것을 읽는다 — 리뷰 2026-09-28:
    ///   여백이 datumNavigation만 읽으면, Release에서 phase2TodayIA 한 줄만 되돌렸을 때 레거시 5탭의 불투명 커스텀 바(98pt) 아래에서
    ///   푸시 화면(스튜디오 · 구독 · 피드백 · 계정 삭제 · 다이브 화면 설정 · 로그 상세 · 리포트 …)의 마지막 16pt가 바 뒤로 숨는다.
    static var usesSystemTabBar: Bool { phase2TodayIA && datumNavigation }

    #if DEBUG
    /// DEBUG 전용 — Datum 화면 이름. `-uirDatumOff`의 값과 테스트 강제(datumTestOverride)가 쓴다. 출시 빌드에는 없다.
    enum DatumScreen: String, CaseIterable {
        case surfaces, navigation, profileChart, classic
    }
    /// `-uirDatumOff a,b` — 끌 화면 이름(소문자, `datum` 접두 뗌). 인자가 없으면 빈 집합.
    static func datumOffNames(in arguments: [String]) -> Set<String> {
        guard let i = arguments.firstIndex(of: "-uirDatumOff"), arguments.indices.contains(i + 1) else { return [] }
        return Set(arguments[i + 1].split(separator: ",").map { raw -> String in
            let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
            return name.hasPrefix("datum") ? String(name.dropFirst(5)) : name
        })
    }
    private static let datumOffArgument = datumOffNames(in: ProcessInfo.processInfo.arguments)
    /// 테스트 전용 — 끈 경로(레거시)의 패리티 테스트가 한 테스트 동안 한 화면을 강제한다. 쓰는 테스트는 `defer`로 nil을 되돌린다.
    ///   런치 인자는 테스트 호스트에서 바꿀 수 없어서 따로 둔다. 메인 액터(타깃 기본 격리) 위에서만 읽고 쓴다.
    static var datumTestOverride: [DatumScreen: Bool] = [:]
    /// DEBUG 값: 테스트 강제 > `-uirLegacy`(전부 끔) > `-uirDatumOff`(이름을 댄 화면만 끔) > 기본 ON(출시본과 같다).
    static func datumDebugValue(_ screen: DatumScreen) -> Bool {
        if let forced = datumTestOverride[screen] { return forced }
        if legacyOverride { return false }
        return !(datumOffArgument.contains("all") || datumOffArgument.contains(screen.rawValue.lowercased()))
    }
    #endif
    // ── Datum — 화면별 플래그 — END ──

    // P2 (2026-07 검증 리뷰): phase6A11y 플래그 제거 — Phase 6은 별도 플래그가 아니라
    //   phase4WatchRenderer(런처/온보딩 표시분) + 무플래그 접근성 수정(탭바 Reduce Motion 등,
    //   순수 개선이라 게이트 불필요)으로 출하됨. 롤백 = 해당 커밋 revert. 문서 동기화 완료.
}
