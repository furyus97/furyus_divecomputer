//
//  DiveDesignSystem.swift
//  DiveComputer
//
//  DiveCore 디자인 시스템 — 아이폰 사본(워치는 `watch Watch App/DiveDesignSystem.swift`, 내용이 다르다).
//  iPhone: 시스템 라이트/다크를 따른다.
//
//  Datum 재지정 (UIRenewal.datumSurfaces, 오너 결정 2026-09-27 §1.1–§1.3):
//    공개 토큰 이름(`iphoneBg`, `statCyan` …)은 호출부를 바꾸지 않고 `static var X: Color { Datum.pick(slateX, Datum.Color.Y) }`
//    스위치가 됐다. 이전 값은 바로 아래 `fileprivate static let slateX`에 **원문 그대로** 남아 있다(감사 주석 포함) —
//    플래그가 꺼져 있으면 모든 화면이 이전과 바이트 단위로 같고, DatumTokenTests가 이전 hex로 고정한다.
//    Datum 쪽 값은 DiveComputer/Design/DatumTokens.swift. `slate*`를 직접 읽지 말 것 — 스위치를 우회한다.
//    Datum이 Release ON이 되고 레거시를 지우는 날(제안서 Phase 9)에는 `slate*`와 `Datum.pick`만 걷어내면 된다.
//

import SwiftUI

// MARK: - Color Palette

struct DiveColors {
    // === Backgrounds (always dark) ===
    static let background = Color.black
    static let surfaceCard = Color(white: 0.09)               // #171717
    static let surfaceElevated = Color(white: 0.13)            // #212121
    static let divider = Color(white: 0.22)                    // #383838

    // === Depth Zone Colors ===
    static let shallowMint = Color(red: 0.0, green: 1.0, blue: 0.8)    // #00FFCC  Mint (0-6m)

    // === Primary Data Colors (each metric = ONE consistent color) ===
    // Phase 1 (Pressure Slate): cyan 계열은 Pressure Cyan #16C7D9로 통일.
    //   maxDepth/temperature/heartRate/compass/shallowMint는 화면별 의미 재판정이 필요해
    //   Phase 2–4에서 처리(레거시 값 유지) — Phase 1은 안전 시맨틱·액센트만 재지정.
    static var depth: Color { Datum.pick(slateDepth, Datum.Color.accent) }   // Datum: Pressure Cyan → 보드 블루
    fileprivate static let slateDepth = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)   // #16C7D9  Pressure Cyan
    static let time = Color.white
    static var maxDepth: Color { Datum.pick(slateMaxDepth, Datum.Color.accent) }   // Datum: 주황 #FF9900 은퇴(제안서 '은퇴' 목록)
    fileprivate static let slateMaxDepth = Color(red: 1.0, green: 0.60, blue: 0.0)       // #FF9900  Orange (Phase 2–4 재판정)
    // v1.1.7 (2026-09 감사): #59BFFF는 밝은 표면 대비 2.03:1로 그래픽 최소 기준(3:1)에 미달했다.
    //   로그 상세의 수온 선이 라이트 모드에서 사실상 보이지 않아, 수심·수온 두 계열을 구분할 수 없었다.
    //   depthAdaptive와 같은 방식으로 표면에 따라 값을 바꾼다(다크 값 불변 — 계기 화면 영향 없음).
    static var temperature: Color { Datum.pick(slateTemperature, Datum.Color.inkTemp) }   // Datum: ink.temp
    fileprivate static let slateTemperature = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.35, green: 0.75, blue: 1.0, alpha: 1)                        // #59BFFF (어두운 표면, 10.3:1)
            : UIColor(red: 0x0D/255.0, green: 0x6B/255.0, blue: 0x9E/255.0, alpha: 1)     // #0D6B9E (밝은 표면, 5.8:1)
    })
    /// 수온 글리프·값 — 차트 계열(선·범례 점)이 **아닌** 곳. 플래그 OFF면 `temperature`와 같은 값(화면 불변)이고, Datum에서는
    ///   중립(text.secondary)이다: 제안서 ink.temp 행은 "수온을 선(추세 차트)으로 그릴 때만"이다. 차트 계열은 `temperature`.
    static var temperatureNonSeries: Color { Datum.pick(slateTemperature, Datum.Color.textSecondary) }
    static var heartRate: Color { Datum.pick(slateHeartRate, Datum.Color.inkHeart) }   // Datum: 일반 심박은 경보색이 아닌 마젠타 잉크(§1.3) — 계열·글리프 전용, 심박 값에는 쓰지 않는다
    fileprivate static let slateHeartRate = Color(red: 1.0, green: 0.30, blue: 0.30)     // #FF4D4D  Red (Phase 2–4 재판정)
    static let compass = Color(red: 1.0, green: 0.30, blue: 0.30)       // #FF4D4D  Red (North — 계기 관례 유지)
    static var surfaceInterval: Color { Datum.pick(slateSurfaceInterval, Datum.Color.inkNitrogen) }   // Datum: 수면 휴식 = 질소 잉크(제안서)
    fileprivate static let slateSurfaceInterval = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)  // #16C7D9


    // === NDL Status Colors === (Pressure Slate: clear/caution/critical)
    static let ndlSafe = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)     // #42D384  Clearance Green
    // v2.0 (2026-09, 전체 감사): 라이트 모드에서 이 두 토큰이 **읽히지 않았다**.
    //   iphoneCard는 라이트에서 흰색인데, 대비가 앰버 1.80:1 / 코랄 3.20:1로 WCAG AA(본문 4.5:1)에
    //   한참 못 미쳤다. 실제로 걸린 곳: ppO₂ 산소독성 경고 문구(SettingsView), 무비행 카드의 상태·잔여시간
    //   (DiveLogDetailView). 안전 경고가 안 보이는 것은 안 뜨는 것과 같다.
    //   iphoneLabelTertiary가 이미 쓰는 적응형(UIColor{traits}) 패턴으로 맞춘다 —
    //   다크는 그대로(9.44:1 / 5.32:1), 라이트만 색상(H)을 유지한 채 명도를 낮춰 4.5:1을 넘긴다.
    //   낮은 불투명도로 쓰이는 테두리·틴트 배경(0.08~0.4) 4곳은 같은 색이 조금 더 진해질 뿐이라 무해하다.
    static var ndlWarning: Color { Datum.pick(slateNdlWarning, Datum.Color.stateCaution) }   // Datum: 라이트 중복 #A16B09 → caution #8A5B00으로 합침(다크 불변)
    fileprivate static let slateNdlWarning = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0, alpha: 1)   // #FFB224 Stop Amber (9.44:1 on #0B1B26)
            : UIColor(red: 0xA1/255.0, green: 0x6B/255.0, blue: 0x09/255.0, alpha: 1)   // #A16B09 (4.54:1 on white)
    })
    static var ndlDanger: Color { Datum.pick(slateNdlDanger, Datum.Color.stateCritical) }   // Datum: 라이트 중복 #DB373B → critical #B21E27로 합침(다크 불변)
    fileprivate static let slateNdlDanger = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0, alpha: 1)   // #FF5156 Critical Coral (5.32:1)
            : UIColor(red: 0xDB/255.0, green: 0x37/255.0, blue: 0x3B/255.0, alpha: 1)   // #DB373B (4.54:1 on white)
    })

    // === Alert / Status === (단일 의미: red=critical, amber=caution/stop, green=clear, cyan=current)
    static let deco = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)        // #FF5156
    static let safetyStop = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)  // #FFB224
    static var ascent: Color { Datum.pick(slateAscent, Datum.Color.accent) }   // Datum: 정상 상승 = 현재값(보드 블루)
    fileprivate static let slateAscent = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)      // #16C7D9
    static let ascentDanger = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0) // #FF5156
    // v2.0 (감사): 위와 같은 이유 — 라이트에서 1.93:1이라 '비행 가능' 해제 문구가 흰 카드에서 안 보였다.
    static var safe: Color { Datum.pick(slateSafe, Datum.Color.stateClear) }   // Datum: 라이트 중복 #2A8654 → clear #187A4B로 합침(다크 불변)
    fileprivate static let slateSafe = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0, alpha: 1)   // #42D384 (8.82:1)
            : UIColor(red: 0x2A/255.0, green: 0x86/255.0, blue: 0x54/255.0, alpha: 1)   // #2A8654 (4.50:1 on white)
    })

    // === Tissue Loading === (clear/caution/critical 3단)
    static let tissueLoaded = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)
    static let tissueMid = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)
    static let tissueDeco = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)

    // === Labels (always dark: white-based) ===
    static let labelPrimary = Color(white: 0.95)
    static let labelSecondary = Color(white: 0.55)
    static let labelTertiary = Color(white: 0.35)

    // === iPhone-specific dark dashboard (Legacy — used on Watch) ===
    static let iPhoneBackground = Color(red: 0.04, green: 0.04, blue: 0.06)  // #0A0A0F
    static let iPhoneCard = Color(red: 0.10, green: 0.10, blue: 0.13)        // #1A1A21
    static let iPhoneCardBorder = Color(white: 0.18)                           // #2E2E2E

    // === iPhone Colors — DiveCore Design System ===
    //
    // v3.7: "라이트 우선, 다크 최소" 전략
    //   - 라이트 모드: DiveCore 브랜드 아이덴티티 집중 (커스텀 slate-blue 라벨 유지)
    //   - 다크 모드: Apple 시스템 시멘틱 컬러에 100% 위임 (iOS 스타일 가이드 준수)
    //
    // 근거: 다이빙 앱 실사용 시나리오 대부분은 햇빛 아래 (로그 작성, 계획, 리뷰).
    //      실제 다이빙 중에는 워치를 보지 iPhone이 아님 → 라이트 모드가 주 경험.
    //      다크 모드는 "기능만 잘 되면 OK" — Apple이 수년간 튜닝한 값을 그대로 사용.
    //
    // v1.1.4 (2026-07 프리미엄 리디자인): 라이트·다크 둘 다 프리미엄.
    //   다크 = OLED Pure Black 레이어(#000 → #171717 카드 → #1F1F1F elevated → Hero surface).
    //         그림자 없이 '레이어 대비'로 깊이 표현(HIG 다크모드 권장).
    //   라이트 = Apple Health 화이트 톤(cool gray L0 위에 순백 카드 + 미세 3단 그림자).
    //
    // Phase 1 (Pressure Slate, 2026-07): 다크 중성 그레이 램프 → 슬레이트 블루 램프로 재지정.
    //   Abyss #061018 (L0) → Surface #0B1B26 (L1) → Elevated #122837 (L2) → Hero #102532.
    //   라이트 L0 = Foam #F3F7F6. 그림자 전면 제거(플랫 + 헤어라인 보더) — 아래 카드 모디파이어 참조.
    #if os(iOS)
    // Background layer (L0): 페이지 배경
    static var iphoneBg: Color { Datum.pick(slateIphoneBg, Datum.Color.bgBase) }   // Datum: systemGroupedBackground
    fileprivate static let slateIphoneBg = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0, alpha: 1)   // Abyss #061018
            : UIColor(red: 0xF3/255.0, green: 0xF7/255.0, blue: 0xF6/255.0, alpha: 1)   // Foam #F3F7F6
    })
    // Background secondary (scroll bg)
    static var iphoneBgSecondary: Color { Datum.pick(slateIphoneBgSecondary, Datum.Color.bgBase) }   // Datum: systemGroupedBackground
    fileprivate static let slateIphoneBgSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x06/255.0, green: 0x10/255.0, blue: 0x18/255.0, alpha: 1)   // Abyss
            : UIColor.white
    })
    // Card layer (L1)
    static var iphoneCard: Color { Datum.pick(slateIphoneCard, Datum.Color.bgCard) }   // Datum: secondarySystemGroupedBackground
    fileprivate static let slateIphoneCard = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0, alpha: 1)   // Slate surface #0B1B26
            : UIColor.white
    })
    // Hero surface — Hero 카드만 한 단계 더 밝게(주목도)
    static var iphoneHeroSurface: Color { Datum.pick(slateIphoneHeroSurface, Datum.Color.bgCard) }   // Datum: 히어로 전용 표면 없음 — 카드와 같은 톤(깊이는 톤 3단)
    fileprivate static let slateIphoneHeroSurface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x10/255.0, green: 0x25/255.0, blue: 0x32/255.0, alpha: 1)   // #102532 hero surface
            : UIColor.white
    })
    // Card border: 다크=거의 안 보이는 헤어라인, 라이트=미세
    static let iphoneCardBorder = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.07)     // subtle hairline on OLED (레이어 대비 보조)
            : UIColor(white: 0.0, alpha: 0.06)
    })
    static var iphoneDivider: Color { Datum.pick(slateIphoneDivider, Datum.Color.separator) }   // Datum: 시스템 separator
    fileprivate static let slateIphoneDivider = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.09)
            : UIColor(white: 0.0, alpha: 0.06)
    })
    // Label Primary: 라이트에선 deep slate(Pressure Slate text), 다크에선 Apple .label
    static var iphoneLabelPrimary: Color { Datum.pick(slateIphoneLabelPrimary, Datum.Color.textPrimary) }   // Datum: text.primary
    fileprivate static let slateIphoneLabelPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.label                                              // v3.7: Apple 시스템
            : UIColor(red: 0x0B/255.0, green: 0x1B/255.0, blue: 0x26/255.0, alpha: 1)  // #0B1B26 deep slate
    })
    // Label Secondary — Phase 1: 라이트 #64748B(4.8:1) → #3D4C57(~8:1) 상향(햇빛 가독성)
    static var iphoneLabelSecondary: Color { Datum.pick(slateIphoneLabelSecondary, Datum.Color.textSecondary) }   // Datum: text.secondary
    fileprivate static let slateIphoneLabelSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel                                     // v3.7: Apple 시스템
            : UIColor(red: 0x3D/255.0, green: 0x4C/255.0, blue: 0x57/255.0, alpha: 1)  // #3D4C57 slate dim
    })
    // Label Tertiary
    // v2.0 (감사): 두 모드 모두 WCAG 4.5:1 미달이었다 — 이 토큰은 설정 섹션 헤더 28곳과
    //   페이월 약관·개인정보 링크·자동갱신 법적 고지에 쓰여 '보조 장식'이 아니라 본문·링크다.
    //   라이트 #94A3B8: 흰 카드 2.56:1 / Foam 배경 2.37:1 → #5B6B7A(5.48 / 5.08).
    //   다크 UIColor.tertiaryLabel(흰색 30% 합성 #50575D): Abyss 2.61:1 / 카드 2.39:1 → #7E8B97(5.50 / 5.03).
    //   Apple의 tertiaryLabel은 placeholder·비활성용이라 본문에 쓰면 어느 배경에서든 미달한다.
    //   secondary(#3D4C57 8.86:1 / 다크 흰색60% 7.19:1)와의 계조 차이는 유지된다.
    static var iphoneLabelTertiary: Color { Datum.pick(slateIphoneLabelTertiary, Datum.Color.textTertiary) }   // Datum: text.tertiary
    fileprivate static let slateIphoneLabelTertiary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x7E/255.0, green: 0x8B/255.0, blue: 0x97/255.0, alpha: 1)  // #7E8B97
            : UIColor(red: 0x5B/255.0, green: 0x6B/255.0, blue: 0x7A/255.0, alpha: 1)  // #5B6B7A
    })
    // Elevated (L2): 카드 위 카드 / 칩 배경 — 다크는 카드(#0B1B26)보다 한 단계 밝게
    static var iphoneElevated: Color { Datum.pick(slateIphoneElevated, Datum.Color.bgRaised) }   // Datum: bg.raised
    fileprivate static let slateIphoneElevated = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x12/255.0, green: 0x28/255.0, blue: 0x37/255.0, alpha: 1)   // #122837 (카드 위 레이어)
            : UIColor(white: 0.0, alpha: 0.035)
    })
    // Muted: 가라앉은 영역(트랙·비활성)
    static var iphoneMuted: Color { Datum.pick(slateIphoneMuted, Datum.Color.fillTrack) }   // Datum: fill.track
    fileprivate static let slateIphoneMuted = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.06)
            : UIColor(white: 0.0, alpha: 0.04)
    })

    // 차트 전용 — subtle grid / axis
    static var chartGrid: Color { Datum.pick(slateChartGrid, Datum.Color.grid) }   // Datum: line.grid
    fileprivate static let slateChartGrid = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.07)
            : UIColor(white: 0.0, alpha: 0.06)
    })
    static var chartAxis: Color { Datum.pick(slateChartAxis, Datum.Color.hairline) }   // Datum: line.hairline
    fileprivate static let slateChartAxis = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.14)
            : UIColor(white: 0.0, alpha: 0.12)
    })
    #else
    // Watch: always dark — v3.7: iOS systemGroupedBackground와 유사한 값 사용
    //   #000000 (bg) → #1C1C1E (card) → #2C2C2E (elevated) 계층
    static let iphoneBg = Color.black                                                // iOS systemGroupedBackground (dark)
    static let iphoneBgSecondary = Color.black
    static let iphoneCard = Color(red: 0.110, green: 0.110, blue: 0.118)             // #1C1C1E
    static let iphoneHeroSurface = Color(red: 0.145, green: 0.145, blue: 0.152)      // watch 미컴파일 브랜치
    static let iphoneCardBorder = Color.white.opacity(0.18)                           // iOS separator (dark)
    static let iphoneDivider = Color.white.opacity(0.18)
    static let iphoneLabelPrimary = Color.white                                       // iOS label (dark)
    static let iphoneLabelSecondary = Color(white: 0.92).opacity(0.60)                // iOS secondaryLabel
    static let iphoneLabelTertiary = Color(white: 0.92).opacity(0.30)                 // iOS tertiaryLabel
    static let iphoneElevated = Color(red: 0.173, green: 0.173, blue: 0.180)          // #2C2C2E
    static let iphoneMuted = Color.white.opacity(0.08)                                // iOS systemFill (dark)
    static let chartGrid = Color.white.opacity(0.12)
    static let chartAxis = Color.white.opacity(0.24)
    #endif

    // === DiveCore Accent Colors (Adaptive: light ↔ dark) ===
    // Phase 1 (Pressure Slate): 6색 rainbow → 4 시맨틱 + 1 중립.
    //   statCyan=current, statEmerald=clear, statAmber=caution, statRose=critical,
    //   statBlue/statViolet=중립 info 단일 톤(비안전 정보 — 색으로 의미를 나누지 않음).
    //   라이트는 흰 배경 AA deep variant. 값은 SlateTokens.swift와 동일 소스.
    #if os(iOS)
    static var statCyan: Color { Datum.pick(slateStatCyan, Datum.Color.accent) }   // Datum: current/action → 보드 블루
    fileprivate static let slateStatCyan = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0, alpha: 1)   // #16C7D9
            : UIColor(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0, alpha: 1)   // #0B7C8A
    })
    static let statEmerald = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0, alpha: 1)   // #42D384
            : UIColor(red: 0x18/255.0, green: 0x7A/255.0, blue: 0x4B/255.0, alpha: 1)   // #187A4B
    })
    static let statBlue = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0, alpha: 1)   // #7FA3B8 info
            : UIColor(red: 0x46/255.0, green: 0x60/255.0, blue: 0x6E/255.0, alpha: 1)   // #46606E info
    })
    static let statViolet = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0, alpha: 1)   // #7FA3B8 info (=statBlue)
            : UIColor(red: 0x46/255.0, green: 0x60/255.0, blue: 0x6E/255.0, alpha: 1)   // #46606E info (=statBlue)
    })
    static let statAmber = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0, alpha: 1)   // #FFB224
            : UIColor(red: 0x8A/255.0, green: 0x5B/255.0, blue: 0x00/255.0, alpha: 1)   // #8A5B00
    })
    static let statRose = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0, alpha: 1)   // #FF5156
            : UIColor(red: 0xB2/255.0, green: 0x1E/255.0, blue: 0x27/255.0, alpha: 1)   // #B21E27
    })
    // v1.2 (2026-06 UX): CTA 전용 프로미넌트 액센트 — 흰 글자 채움 버튼의 배경 시맨틱 토큰.
    //   라이트 #0E6B85: 흰 글자 대비 6.06:1 (WCAG AA) — EmptyStateView inline 선례를 토큰화 (시안 정체성 유지, 진한 톤)
    //   다크 #22D3EE: 기존 statCyan 다크 값 그대로 (다크 모드 변경 금지)
    // Phase 1 (Pressure Slate): CTA/선택 채움 배경 = 양 모드 동일 deep pressure-cyan #0B7C8A.
    //   흰 글자 대비 ~4.9:1 (WCAG AA). 기존 v1.2 판정(흰 글자 AA 채움 배경) 원칙 유지, 값만 슬레이트 계열로.
    static var accentProminent: Color { Datum.pick(slateAccentProminent, Datum.Color.accentFill) }   // Datum: CTA 채움 #0B6BB8
    fileprivate static let slateAccentProminent = Color(UIColor { _ in
        UIColor(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0, alpha: 1)          // #0B7C8A
    })
    static var depthProminent: Color { Datum.pick(slateDepthProminent, Datum.Color.accentFill) }   // Datum: CTA 채움 #0B6BB8
    fileprivate static let slateDepthProminent = Color(UIColor { _ in
        UIColor(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0, alpha: 1)          // #0B7C8A
    })
    // v2.1 (2026-09-22, 전체 점검): '완료' 상태 채움 버튼 — 양 모드 동일 #187A4B(흰 글자 5.3:1). statEmerald는 다크에서
    //   #42D384라 흰 글자가 1.9:1이었다(프로필·안전 정보의 '저장됨' 버튼). 상태를 알리는 채움이라 초록 계열은 유지한다.
    static let successProminent = Color(UIColor { _ in
        UIColor(red: 0x18/255.0, green: 0x7A/255.0, blue: 0x4B/255.0, alpha: 1)          // #187A4B
    })
    // v1.1.5 (2026-07): 적응형 전경 강조색 — 라이트/다크 양쪽에서 시인성 확보.
    //   Phase 1: 다크 #00E5FF → Pressure Cyan #16C7D9, 라이트 → deep variant #0B7C8A(흰 배경 ~4.9:1 AA).
    static var depthAdaptive: Color { Datum.pick(slateDepthAdaptive, Datum.Color.accent) }   // Datum: 보드 블루
    fileprivate static let slateDepthAdaptive = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0, alpha: 1)    // #16C7D9 (어두운 표면)
            : UIColor(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0, alpha: 1)    // #0B7C8A (밝은 표면)
    })
    #else
    // 미컴파일 데드 브랜치 — Phase 1 슬레이트 다크 값으로 동기화
    static let statCyan = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)
    static let statEmerald = Color(red: 0x42/255.0, green: 0xD3/255.0, blue: 0x84/255.0)
    static let statBlue = Color(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0)
    static let statViolet = Color(red: 0x7F/255.0, green: 0xA3/255.0, blue: 0xB8/255.0)
    static let statAmber = Color(red: 0xFF/255.0, green: 0xB2/255.0, blue: 0x24/255.0)
    static let statRose = Color(red: 0xFF/255.0, green: 0x51/255.0, blue: 0x56/255.0)
    static let accentProminent = Color(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0)  // 미컴파일 데드 브랜치
    static let depthProminent = Color(red: 0x0B/255.0, green: 0x7C/255.0, blue: 0x8A/255.0)   // 미컴파일 데드 브랜치
    static let successProminent = Color(red: 0x18/255.0, green: 0x7A/255.0, blue: 0x4B/255.0) // 미컴파일 데드 브랜치
    static let depthAdaptive = Color(red: 0x16/255.0, green: 0xC7/255.0, blue: 0xD9/255.0)    // 미컴파일 데드 브랜치
    #endif

    // === Card Constants ===
    // Phase 1 (Pressure Slate): 라운드 2단계로 제한 — 컨테이너 18 / 컨트롤 12 (SlateRadius와 동일).
    //   micro(4)는 차트 바·태그 등 4pt 그리드 최소 단위 액센트 전용(컨테이너/컨트롤에 사용 금지).
    // ⚠️ 뷰 파일에서 raw cornerRadius 숫자 금지 — 아래 토큰만 사용.
    static let cardRadius: CGFloat = 18
    static let cardRadiusSm: CGFloat = 12
    static let cardRadiusMicro: CGFloat = 4

    // === Depth Color (constant — safety signals use separate colors) ===
    static func depthColor(for depth: Double) -> Color {
        return DiveColors.depth
    }

    // === NDL Color ===
    static func ndlColor(for ndl: Int) -> Color {
        switch ndl {
        case 20...:   return DiveColors.ndlSafe
        case 10..<20: return DiveColors.ndlWarning
        default:      return DiveColors.ndlDanger
        }
    }

    // === Tissue Loading Color ===
    static func tissueColor(for loading: Double) -> Color {
        switch loading {
        case ..<0.6:    return DiveColors.tissueLoaded
        case 0.6..<0.85: return DiveColors.tissueMid
        default:        return DiveColors.tissueDeco
        }
    }

    // === Ascent Rate Color ===
    static func ascentColor(for rate: Double) -> Color {
        let absRate = abs(rate * 60) // m/min
        switch absRate {
        case ..<9:    return DiveColors.ascent
        case 9..<15:  return DiveColors.ndlWarning
        default:      return DiveColors.ascentDanger
        }
    }
}

// MARK: - Typography Scale

struct DiveTypography {

    // === Watch Fonts (Apple Watch Ultra 49mm) ===
    struct Watch {
        /// Main depth display: 72pt bold monospaced (Ultra instrument feel)
        static let heroValue: Font = .system(size: 72, weight: .bold, design: .monospaced)
        /// Footer values (NDL, MAX, TEMP): 28pt bold monospaced
        static let primaryValue: Font = .system(size: 28, weight: .bold, design: .monospaced)
        /// Grid card values: 22pt bold monospaced
        static let secondaryValue: Font = .system(size: 22, weight: .bold, design: .monospaced)
        /// Units next to values ("M", "°C"): 14pt semibold
        static let unit: Font = .system(size: 14, weight: .semibold)
        /// Labels ("NDL", "MAX DEPTH"): 12pt bold — was 9pt!
        static let label: Font = .system(size: 12, weight: .bold)
        /// Status bar (time, heart rate): 13pt semibold monospaced
        static let statusBar: Font = .system(size: 13, weight: .semibold, design: .monospaced)
        /// Captions: 11pt medium
        static let caption: Font = .system(size: 11, weight: .medium)
        /// Smallest readable: 10pt medium
        static let micro: Font = .system(size: 10, weight: .medium)
    }

    // === iPhone Fonts (DiveCore Design System) ===
    //
    // v1.2 UX 고도화 (P0): 모든 iPhone 토큰을 Dynamic Type 텍스트 스타일에 매핑.
    //   • 사용자 글자 크기 설정을 따라 자동 스케일 (WCAG 1.4.4)
    //   • 큰 숫자(hero/score)는 사용처에서 .minimumScaleFactor(0.6~0.7)로 overflow 방지
    //
    // Phase 1 (Pressure Slate): 전역 rounded fitness 스타일 폐기 — 숫자 토큰은
    //   SF Pro 기본 디자인 + .monospacedDigit()(계기 정합: 값 변동 시 폭 고정).
    //
    // ⚠️ 규칙: 뷰 파일에서 raw `.system(size:)` / `cornerRadius:` / padding 정수 사용 금지 — 반드시 토큰 사용.
    // ⚠️ Watch 토큰은 위 그대로 고정 크기 유지 (수중 계기판 글랜스 가독성 — Dynamic Type 매핑 금지).
    struct Phone {
        /// v2.0 (감사): Dynamic Type 스케일 + 상한. 이 struct의 다른 18개 토큰은 전부 텍스트 스타일
        ///   기반이라 자동 스케일되는데, 2026-07 Premium 리디자인으로 들어온 아래 4개만 고정 크기라
        ///   같은 파일이 선언한 P0 규칙(WCAG 1.4.4)과 충돌했다 — 글자 크기를 키운 사용자에게
        ///   화면의 가장 큰 숫자만 그대로였다.
        ///   상한을 두는 이유: 접근성 크기에서 60pt가 두 배로 뛰면 minimumScaleFactor가 없는 호출부의
        ///   레이아웃이 깨진다. 1.3배까지만 키워 '반응은 하되 무너지지 않게' 한다.
        private static func scaled(_ size: CGFloat, cap: CGFloat) -> CGFloat {
            min(UIFontMetrics.default.scaledValue(for: size), cap)
        }

        // === Premium 리디자인 (2026-07): 큰 숫자 + 작은 단위 ===
        /// 플래그십 Hero 숫자 (Dive Score 등) — 아주 크게
        static var heroNumber: Font { Font.system(size: scaled(60, cap: 78), weight: .bold).monospacedDigit() }
        /// Hero 옆 큰 지표 숫자 (Depth/Time)
        static var metricNumber: Font { Font.system(size: scaled(30, cap: 39), weight: .semibold).monospacedDigit() }
        /// 큰 숫자 옆 단위 ("m", "bpm", "min")
        static var unitLarge: Font { .system(size: scaled(17, cap: 22), weight: .semibold) }
        /// 큰 숫자 옆 단위 (작은 지표용)
        static var unitSmall: Font { .system(size: scaled(13, cap: 17), weight: .semibold) }

        /// Hero timer digits (no-fly timer) — largeTitle 기반
        static let heroValue: Font = Font.system(.largeTitle, weight: .bold).monospacedDigit()
        /// Score display (dive score gauge center)
        static let scoreValue: Font = Font.system(.title, weight: .bold).monospacedDigit()
        /// Primary stat values (core stats grid)
        static let primaryValue: Font = Font.system(.title2, weight: .semibold).monospacedDigit()
        /// Secondary values (hero side stats)
        static let secondaryValue: Font = Font.system(.title3, weight: .semibold).monospacedDigit()
        /// Stat values in summary
        static let statValue: Font = Font.system(.title3, weight: .semibold).monospacedDigit()
        /// Screen H1 heading — text titles (disclaimer / privacy / onboarding / sheet titles).
        /// v1.2 UX: non-rounded, Apple-native title2·bold. Use this (NOT scoreValue, a number token) for text headings.
        static let screenTitle: Font = .system(.title2, weight: .bold)
        /// Section titles
        static let sectionTitle: Font = .system(.headline)
        /// Card titles
        static let cardTitle: Font = .system(.headline)
        /// Body text
        static let body: Font = .system(.subheadline)
        /// Labels
        static let label: Font = .system(.footnote, weight: .semibold)
        /// Captions
        static let caption: Font = .system(.caption, weight: .medium)
        /// Section header — sentence case (uppercase·tracking은 안전 배지에만 허용)
        static let sectionHeader: Font = .system(.footnote, weight: .semibold)
        /// Micro labels (stat card labels)
        static let microLabel: Font = .system(.caption, weight: .medium)
        /// Unit text
        static let unitText: Font = .system(.caption2, design: .monospaced, weight: .medium)

        // === Legacy Instrument Style (logbook / pro dashboard) ===
        /// Stats value
        static let instrumentValue: Font = .system(.title3, design: .monospaced, weight: .bold)
        /// Stats label
        static let instrumentLabel: Font = .system(.caption, weight: .semibold)
        /// Section header
        static let instrumentHeader: Font = .system(.footnote, weight: .heavy)
    }
}

// MARK: - Spacing Scale

struct DiveSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

// MARK: - Reusable Components

/// DiveCore card modifier — bg + border + rounded corners
///
/// Phase 1 (Pressure Slate): 3단 그림자 전면 제거 — 플랫 표면 + 헤어라인 보더만으로 분리.
///   (다크: 레이어 대비, 라이트: 순백 카드 vs Foam 배경 대비 — 장식 그림자 금지 원칙)
struct GlassCardModifier: ViewModifier {
    var padding: CGFloat = DiveSpacing.xl

    @ViewBuilder
    func body(content: Content) -> some View {
        if UIRenewal.datumSurfaces {
            // Datum: 시스템 카드 표면(secondarySystemGroupedBackground) + 반경 20 continuous, 테두리·그림자 없음 —
            //   카드와 바탕의 톤 차이가 분리를 맡는다(제안서 '고도·재질'). 여백은 그대로 둔다(레이아웃·줄바꿈 불변).
            content
                .padding(padding)
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: Datum.Radius.card, style: .continuous))
        } else {
            content
                .padding(padding)
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )
        }
    }
}

extension View {
    func glassCard(padding: CGFloat = DiveSpacing.xl) -> some View {
        modifier(GlassCardModifier(padding: padding))
    }
}

// MARK: - Premium Card Hierarchy (2026-07 리디자인)
// 정보 중요도에 따라 카드 크기/표면을 다르게 — 반복되는 "동일 카드" 느낌 제거.
// Phase 1 (Pressure Slate): 라운드는 컨테이너 18 / 컨트롤 12 2단계로 제한(hero 26·large 20·compact 14 폐기),
//   그림자 전면 제거 — 계층은 표면 밝기(다크)와 배경 대비(라이트)로만 표현.

enum DiveCardLevel {
    case hero, large, medium, compact
    var padding: CGFloat {
        switch self {
        case .hero: return DiveSpacing.xxl        // 24
        case .large: return DiveSpacing.xl        // 20
        case .medium: return DiveSpacing.lg       // 16
        case .compact: return DiveSpacing.md + 2  // 14
        }
    }
    var radius: CGFloat {
        switch self {
        case .hero, .large, .medium: return DiveColors.cardRadius     // 18 (컨테이너)
        case .compact: return DiveColors.cardRadiusSm                 // 12 (소형 컨트롤급)
        }
    }
    var surface: Color { self == .hero ? DiveColors.iphoneHeroSurface : DiveColors.iphoneCard }
}

struct PremiumCardModifier: ViewModifier {
    var level: DiveCardLevel = .medium
    @ViewBuilder
    func body(content: Content) -> some View {
        if UIRenewal.datumSurfaces {
            // Datum: 표면은 카드 한 톤(히어로 전용 표면 없음), 반경 20 continuous(compact는 컨트롤 12), 테두리 없음.
            content
                .padding(level.padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(level.surface)
                .clipShape(RoundedRectangle(cornerRadius: level == .compact ? Datum.Radius.control : Datum.Radius.card,
                                            style: .continuous))
        } else {
            content
                .padding(level.padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(level.surface)
                .clipShape(RoundedRectangle(cornerRadius: level.radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: level.radius, style: .continuous)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
                )
        }
    }
}

extension View {
    /// 정보 중요도 기반 프리미엄 카드 (hero/large/medium/compact)
    func premiumCard(_ level: DiveCardLevel = .medium) -> some View {
        modifier(PremiumCardModifier(level: level))
    }
}

/// 큰 숫자 + 작은 단위 (baseline 정렬) — Apple Fitness/Health 계열 표현.
/// 예) 20.3 m / 113 bpm — 숫자는 크게, 단위는 작고 회색으로.
struct MetricValue: View {
    let value: String
    var unit: String = ""
    var valueFont: Font = DiveTypography.Phone.metricNumber
    var unitFont: Font = DiveTypography.Phone.unitLarge
    var valueColor: Color = DiveColors.iphoneLabelPrimary
    var unitColor: Color = DiveColors.iphoneLabelTertiary
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(valueFont)
                .foregroundColor(valueColor)
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if !unit.isEmpty {
                Text(unit)
                    .font(unitFont)
                    .foregroundColor(unitColor)
            }
        }
    }
}

/// Card with 1px solid accent line at top
/// Phase 1 (Pressure Slate): 장식 그라디언트 폐기 — 단색 헤어라인.
struct CardAccentLine: ViewModifier {
    let color: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if UIRenewal.datumSurfaces {
            // Datum: 카드 윗선 장식은 그리지 않는다 — 상태는 카드 안의 글리프·문구·값 색이 말한다(P01, 장식 금지).
            content
        } else {
            legacy(content)
        }
    }

    private func legacy(_ content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(color.opacity(0.25))
                    .frame(height: 1)
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: DiveColors.cardRadius,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: DiveColors.cardRadius
                        )
                    )
            }
    }
}

extension View {
    /// Adds a subtle solid accent line at the top of a card
    func cardAccent(_ color: Color) -> some View {
        modifier(CardAccentLine(color: color))
    }
}

/// DiveCore icon badge — rounded square with tinted background
struct IconBadge: View {
    let icon: String
    let color: Color
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3)
                .fill(color.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.3)
                        .stroke(color.opacity(0.12), lineWidth: 1)
                )
                .frame(width: size, height: size)
            Image(systemName: icon)
                .font(.system(size: size * 0.45))
                .foregroundColor(color)
        }
    }
}

/// DiveCore Section Header — icon + sentence-case label
/// v1.2 UX 고도화 (P0): uppercase + tracking(1.5) 제거 — 대문자/자간은 안전 배지(NDL/DECO)에만 허용.
struct SectionHeader: View {
    let icon: String
    let title: String
    // v1.1.5 (2026-07): 기본색 tertiary(#94A3B8, 라이트 2.57:1 — 본문 AA 미달)에서 secondary(~4.8:1)로.
    //   기능적 섹션 제목이라 햇빛 아래에서도 읽혀야 함. 아이콘 0.7 감쇠도 제거(그래픽 3:1 확보).
    var color: Color = DiveColors.iphoneLabelSecondary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(color)
            Text(title)
                .font(DiveTypography.Phone.sectionHeader)
                .foregroundColor(color)
        }
    }
}

/// Score color helper — DiveCore design: emerald≥90, cyan≥70, amber≥50, red<50
extension DiveColors {
    /// Datum(datumSurfaces, 오너 §1.3 "점수 링 초록 → 액센트/중립"): 점수는 통계 지표이지 안전 판정이 아니다
    ///   (`dive_score.disclaimer`). 등급별 초록·주황·빨강을 걷고 **액센트 한 색**으로 그린다 — 등급은 문구
    ///   (`DiveScoreLabel.label`)와 숫자가 말한다(색으로만 전달하지 않는다는 v2.0 감사 조건은 그대로 충족).
    ///   점수 링·로그북 알약·리포트 히어로·홈 추세가 모두 이 함수를 거치므로 호출부는 바꾸지 않는다.
    static func scoreColor(for score: Int, datum: Bool = UIRenewal.datumSurfaces) -> Color {
        if datum { return Datum.Color.accent }
        switch score {
        case 90...: return statEmerald
        case 70..<90: return statCyan
        case 50..<70: return statAmber
        default: return statRose // Phase 1: raw #F87171 → critical 시맨틱 토큰으로 통일
        }
    }
}

// MARK: - Empty / Loading States (v1.2 P1 — 모든 데이터 탭에서 공용 사용)

/// 공용 빈 상태 뷰 — 아이콘 + 제목 + 설명 + 선택적 CTA.
/// 탭마다 제각각이던 빈 화면을 통일 (플래너/로그/AI/3D 경로 등).
struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: DiveSpacing.lg) {
            ZStack {
                Circle()
                    .fill(DiveColors.statCyan.opacity(0.10))
                    .frame(width: 72, height: 72)
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(DiveColors.statCyan)
            }
            VStack(spacing: DiveSpacing.xs) {
                Text(title)
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .multilineTextAlignment(.center)
                if let message {
                    Text(message)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(.white)
                        .padding(.horizontal, DiveSpacing.xl)
                        .padding(.vertical, DiveSpacing.md)
                        // v1.2 (2026-06 UX): inline #0E6B85 → accentProminent 토큰으로 통일 (렌더 값 동일 — 라이트 흰 글자 6.06:1)
                        .background(Capsule().fill(DiveColors.accentProminent))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xxxl)
        .accessibilityElement(children: .combine)
    }
}

/// 공용 로딩 상태 뷰 — 스피너 + 선택적 메시지
struct LoadingStateView: View {
    var message: String? = nil

    var body: some View {
        VStack(spacing: DiveSpacing.md) {
            ProgressView()
                .tint(DiveColors.statCyan)
            if let message {
                Text(message)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xxxl)
    }
}

/// Dive score accessibility helpers — label + icon for color-blind users
public enum DiveScoreLabel {
    /// Returns a localized text label for a dive score (Excellent / Good / Caution / Warning).
    public static func label(for score: Int) -> String {
        switch score {
        case 90...: return "dive_score.label.excellent".localized
        case 70..<90: return "dive_score.label.good".localized
        case 50..<70: return "dive_score.label.caution".localized
        default: return "dive_score.label.warning".localized
        }
    }

    // v2.1 (2026-09-23, 오너 지시 "점은 지우는 게 좋겠다"): 등급 기호(symbolName — ●▲◆✕)를 삭제했다. 점수 원·pill·
    //   링 옆의 점이 정보가 아니라 장식으로 읽혔다. v2.0 감사가 요구한 '색 말고 다른 채널'은 등급 **문구**(label(for:))와
    //   점수 숫자, VoiceOver 라벨이 그대로 충족한다 — 어느 화면에서도 색만으로 등급을 말하지 않는다.
}

// MARK: - DiveMode Visual Identity

extension DiveMode {

    /// Primary mode color — card accents, chart lines, badges, depth values
    #if os(iOS)
    var primaryColor: Color { primaryColor(datum: UIRenewal.datumSurfaces) }

    /// Datum(2026-09-28, §1.1): 스쿠버의 #3B82F6/#2563EB는 보드 블루(#4BA3EC/#0B6BB8, 색상각 10° 차이)와 나란히 서는
    ///   두 번째 파랑이었다 — 로그 상세의 날짜·장소 글리프, 로그북 모드 배지, 리포트 액센트가 액센트와 한 색으로 모인다.
    ///   프리다이빙 주황은 모드 정체성이라 그대로 둔다(초록·빨강 정리 범위 밖 — 보고서의 남은 항목).
    func primaryColor(datum: Bool) -> Color {
        if datum && self == .scuba { return Datum.Color.accent }
        switch self {
        case .scuba:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1)   // #3B82F6
                    : UIColor(red: 0.145, green: 0.388, blue: 0.918, alpha: 1)   // #2563EB
            })
        case .freedive:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1.0, green: 0.549, blue: 0.169, alpha: 1)     // #FF8C2B
                    : UIColor(red: 0.831, green: 0.435, blue: 0.067, alpha: 1)   // #D46F11 (AA on white)
            })
        }
    }

    /// Secondary accent — subtle highlights, secondary stat colors
    var accentColor: Color {
        switch self {
        case .scuba:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1)   // #60A5FA
                    : UIColor(red: 0.114, green: 0.306, blue: 0.831, alpha: 1)   // #1D4ED8
            })
        case .freedive:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1.0, green: 0.667, blue: 0.337, alpha: 1)     // #FFAB56
                    : UIColor(red: 0.722, green: 0.357, blue: 0.043, alpha: 1)   // #B85B0B
            })
        }
    }
    #else
    var primaryColor: Color {
        switch self {
        case .scuba:      return Color(red: 0.231, green: 0.510, blue: 0.965)   // #3B82F6
        case .freedive:   return Color(red: 1.0, green: 0.549, blue: 0.169)     // #FF8C2B
        }
    }
    var accentColor: Color {
        switch self {
        case .scuba:      return Color(red: 0.376, green: 0.647, blue: 0.980)   // #60A5FA
        case .freedive:   return Color(red: 1.0, green: 0.667, blue: 0.337)     // #FFAB56
        }
    }
    #endif

    /// SF Symbol icon
    // v1.1.7 (2026-09 감사): 스쿠버 모드 글리프가 두 갈래였다 — 런처·인증게이트·로그북·모드 스위처는
    //   water.waves, 설정·온보딩·로그 상세는 bubbles.and.sparkles.fill. 같은 모드가 화면마다 다른 아이콘으로
    //   보였고, 후자는 이름 그대로 sparkles가 들어간 글리프라 다이브 계기에 어울리지 않았다.
    //   → 이미 다수를 차지하던 water.waves로 통일(프리다이브는 figure.water.fitness로 구분 유지).
    var icon: String {
        switch self {
        case .scuba:      return "water.waves"
        case .freedive:   return "wind"
        }
    }

    /// Compact badge label
    var badgeLabel: String {
        switch self {
        case .scuba:      return "SCUBA"
        case .freedive:   return "FREEDIVE"
        }
    }

    /// Chart area gradient
    var chartGradient: LinearGradient {
        LinearGradient(
            colors: [primaryColor.opacity(0.3), primaryColor.opacity(0.05)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Animated press button style (scale + opacity + haptic feedback)
struct DiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.75), value: configuration.isPressed)
            #if os(iOS)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed {
                    let generator = UIImpactFeedbackGenerator(style: .soft)
                    generator.impactOccurred(intensity: 0.4)
                }
            }
            #endif
    }
}

extension View {
    /// Adds press animation feedback (scale + opacity + soft haptic)
    func pressAnimation() -> some View {
        buttonStyle(DiveButtonStyle())
    }
}

// Phase 1 (Pressure Slate): AnimatedValueModifier 삭제 — 참조 0건 데드 코드였고,
//   라이브 수치에 암시적 애니메이션을 걸지 않는 원칙(E-4)과 상충.

// MARK: - String Localization Helper

extension String {
    // nonisolated: NSLocalizedString만 호출하는 순수 래퍼. DEFAULT_ACTOR_ISOLATION = MainActor
    //   하에서 nonisolated 데이터 그래프(DiveAnalytics 등)가 .localized를 호출하므로 nonisolated여야 한다.
    nonisolated var localized: String {
        return NSLocalizedString(self, comment: "")
    }
}
