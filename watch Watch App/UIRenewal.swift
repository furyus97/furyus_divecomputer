//
//  UIRenewal.swift
//  watch Watch App
//
//  "Pressure Slate" 리뉴얼 phase feature flags(워치) — docs/ux-renewal/PROPOSAL-pressure-slate-v1.md §G.
//  Phase 4(VNext 렌더러) 전까지 소비처 없음 — 선언만. DEBUG 기본 ON/Release OFF 규칙은 iPhone과 동일.
//  2.2: Datum 화면별 플래그 셋(datumClassic · datumReady · datumFreedivePalette)은 Release ON이고 DEBUG 기본값도 ON이다(아래 절).
//

import Foundation

enum UIRenewal {
    #if DEBUG
    /// v2.0 (2026-09, 오너 보고): **기본값을 뒤집었다 — 이제 VNext는 opt-in이다.**
    ///
    /// 종전에는 DEBUG에서 VNext 렌더러가 기본 ON이고 `-uirLegacy`로만 끌 수 있었다. 그런데
    /// Release는 VNext를 쓰지 않는다(아래 false). 즉 **빌드해서 보는 화면과 사용자가 받는 화면이
    /// 달랐다.** 오너가 워치에서 "새 레퍼런스 디자인이 안 뜨고 이상한 다이빙뷰가 뜬다"고 한 것,
    /// "크라운 휠도 안 된다"고 한 것이 둘 다 이 한 가지 원인이다 —
    /// VNextDiveScreen에는 크라운 페이징이 아예 없다(digitalCrownRotation 0곳).
    /// 시안 재설계·바텀타임 복원·크라운 포커스 수정은 전부 ScubaMainScreenV2(V5)에 있는데,
    /// 디버그 빌드는 그 화면을 한 번도 그리지 않았다.
    ///
    /// 검증 도구의 기본값은 출시본과 같아야 한다. VNext를 보려면 `-uirVNext`를 붙인다.
    private static let vnextOptIn = ProcessInfo.processInfo.arguments.contains("-uirVNext")
    /// 2.2 (오너 추가 결정 3·5, 2026-09-28): 아이폰과 같은 `-uirLegacy` — 워치에서는 Datum 화면 셋을 모두 끈다(레거시 대조 캡처용).
    ///   VNext(phase4)는 이 인자와 무관하다(`-uirVNext` opt-in 그대로).
    private static let legacyOverride = ProcessInfo.processInfo.arguments.contains("-uirLegacy")
    #endif

    /// Phase 4: Watch VNext 렌더러(3-렌더러 병행: 클래식/V5/VNext) + 종료·요약 UX(승인 조건 2·3).
    /// DEBUG는 출시본과 동일하게 OFF가 기본 — `-uirVNext`로만 켠다. Release OFF(실기기 검증 전).
    static var phase4WatchRenderer: Bool {
        #if DEBUG
        return vnextOptIn
        #else
        return false
        #endif
    }
    /// Phase 5: DiveBrief 수신 표시(Ready 브리핑 카드) — 표시 전용 v1.
    /// phase4와 같은 이유로 기본 OFF(출시본과 동일) — `-uirVNext`로 함께 켠다.
    static var phase5DiveBrief: Bool {
        #if DEBUG
        return vnextOptIn
        #else
        return false
        #endif
    }
    // ── Datum (2.3 디자인 개편) — 화면별 플래그 — BEGIN ──
    /// 워치의 Datum 디자인(오너 결정 2026-09-27 §1.1·§1.6·§1.7·§1.9)은 **화면별 플래그 셋** 뒤에 있다 — 오너 추가 결정 3(2026-09-28):
    ///   "워치: 클래식 / Ready / 프리다이빙 색. 되돌리기는 화면별 플래그 한 줄." 추가 결정 5가 클래식도 Datum ON으로 정했다(MAX 링은 종전 그대로).
    ///   - datumClassic: 클래식(미니멀) 레이아웃 재도안 — DatumClassicScreen, Datum 상단 배너, 정지·감압 카드 타일 제거, v1 색 테마 고정.
    ///     읽는 곳은 DatumClassicGate 하나다(롤백 경로 = 2.2(154)의 테마·테마 선택). 아이폰 타깃의 같은 이름 플래그와 한 쌍이다.
    ///   - datumReady: Ready 오버레이 재도안(시각만 — 해제·취소·시간 초과·자동 시작·물속 무장 규칙은 동결).
    ///   - datumFreedivePalette: 워치 팔레트 — 경고가 아닌 심박 색(빨강 → 마젠타 #F07FC0, §1.7: 프리다이빙 보드·로그 상세)과
    ///     보드 밖 표면의 액센트(Pressure Cyan #16C7D9 → 보드 블루 #4BA3EC, §1.1: 로그북·로그 상세·그래프·지도, DiveColors의 보드 밖 토큰).
    ///     읽는 곳은 DatumWatchPalette의 accent(legacy:)·heart(legacy:) 둘이다. 오너 결정의 '프리다이빙 색'이 이 레인의 팔레트 작업 전체다.
    /// **Release는 셋 다 ON.** 롤백은 그 플래그의 `#else` 한 줄을 false로. DEBUG 기본값도 ON(출시본과 같다 — CLAUDE.md 'Debug builds must
    ///   render what ships'). `-uirLegacy`는 셋 다 끄고, `-uirDatumOff classic,ready`는 이름을 댄 화면만 끈다(`all`은 셋 다). 아이폰과 같은 인자다.
    static var datumClassic: Bool {
        #if DEBUG
        return datumDebugValue(.classic)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 5, 2026-09-28). 롤백은 여기와 아이폰 UIRenewal.datumClassic을 함께 false로.
        #endif
    }
    static var datumReady: Bool {
        #if DEBUG
        return datumDebugValue(.ready)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 3, 2026-09-28). 롤백은 여기를 false로.
        #endif
    }
    static var datumFreedivePalette: Bool {
        #if DEBUG
        return datumDebugValue(.freedivePalette)
        #else
        return true     // 2.2: Release ON (오너 추가 결정 3, 2026-09-28). 롤백은 여기를 false로.
        #endif
    }

    #if DEBUG
    /// DEBUG 전용 — Datum 화면 이름. `-uirDatumOff`의 값과 테스트 강제(datumTestOverride)가 쓴다. 출시 빌드에는 없다.
    enum DatumScreen: String, CaseIterable {
        case classic, ready, freedivePalette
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
    // P2 (2026-07 검증 리뷰): phase6A11y 플래그 제거 — Phase 6 표시분은 phase4WatchRenderer가
    //   게이트하고, 접근성 수정은 무플래그(순수 개선). 롤백 = 해당 커밋 revert.
}
