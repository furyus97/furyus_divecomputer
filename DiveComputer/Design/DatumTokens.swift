//
//  DatumTokens.swift
//  DiveComputer (iPhone)
//
//  Datum 디자인 언어 — 토큰 층. 오너 결정 2026-09-27 §1.1–§1.3(승인), 제안서 'DiveCore Datum'(2026-09-26) §토큰.
//
//  ━━━ 무엇이 어디에 있는가 ━━━
//  · Datum.Color.* — 코드가 부르는 이름. 값의 원본은 Assets.xcassets/Datum/*.colorset(Any / Dark / High Contrast) 한 곳이고,
//    DatumTokenTests가 제안서의 토큰 표와 hex 단위로 대조한다.
//  · 바탕·카드·패널·구분선은 에셋이 아니라 **시스템 시맨틱 색**이다(systemGroupedBackground · secondarySystemGroupedBackground ·
//    tertiarySystemGroupedBackground · separator). 오너 §1.2 "시스템 기본 배경 … 시스템 Material/background/separator 최대한
//    사용" — 시스템 색은 다크·고대비·시트(elevated) 변형을 스스로 갖고 있어 같은 hex를 에셋에 옮겨 적는 것보다 정확하다.
//    **세 단이 모두 시스템 색이고, 함께 base 레벨로 푼다.** 패널(bg.raised)을 #2C2C2E 고정 에셋으로 두었던 첫 판은 시트 안에서
//    한 단 올라간 카드(#2C2C2E)와 같은 색이 되어 카드 속 패널이 사라졌다(워치 설정 안내 STEP 패널, 페이월의 선택·비선택 티어 —
//    리뷰 2026-09-28). 두 번째 판은 세 단을 함께 올렸는데, 그러면 시트 안의 카드 위에서 state.critical이 AA에 못 미친다(4.36:1).
//    지금은 세 단 모두 인터페이스 레벨을 base로 고정해 푼다 — 시트 안에서도 페이지와 같은 세 단이다(Color.atBaseLevel 주석).
//    **세 단이 구분되는 것은 세 단이 모두 이 토큰일 때뿐이다.** 원시 시스템 바탕(`Color(.systemGroupedBackground)` 등)은 시트 안에서
//    한 단 올라가 base로 풀린 카드와 같은 색이 된다 — 페이월이 그랬다(바탕 #1C1C1E = 카드 #1C1C1E, 리뷰 2026-09-28). Datum 카드를
//    올리는 화면의 바탕은 반드시 이 토큰(bg.base)으로 칠하고, 원시 시스템 바탕은 `Datum.pick`의 끈 쪽에만 둔다
//    (DatumSheetSurfaceTests R3가 대상 전체를 훑고, R1이 실제 시트를 그려 잰다).
//    콘텐츠 위에 직접 만든 유리(material·blur)는 두지 않는다 — 이 파일에도 없다.
//  · 상태색(clear · caution · critical)은 감사를 거친 SlateColors 값 **그대로**다. 고대비 변형도 같은 값 — 안전 의미색을
//    이 레인에서 새로 만들지 않는다. 라이트의 중복 변형(ndlWarning #A16B09 · ndlDanger #DB373B · safe #2A8654)은 Datum에서
//    이 값들로 합쳐진다(제안서 '라이트 모드 중복은 caution·critical로 합칩니다'). 셋 다 더 진해지는 방향이라 대비는 오른다.
//  · 액센트 #4BA3EC(라이트 #0B6BB8, 색상각 207° — 워치 보드의 v5ReferenceBlue와 같은 색)는 선택 상태·주요 액션·정보
//    강조에만 쓴다(§1.1). 장식 채움·등급색으로 쓰지 않는다.
//  · 정체성 잉크(gas · nitrogen · oxygen · heart · temp)는 라벨·글리프·차트 계열에만 칠하고 **값(숫자)에는 칠하지 않는다**
//    (제안서 P03 '정체성은 라벨이, 상태는 숫자가'). 두 잉크는 더 좁다 — ink.heart는 심박 값에 칠하지 않고, ink.temp는
//    **수온을 선(차트 계열)으로 그릴 때만** 쓴다(수온 글리프·값은 중립, DiveColors.temperatureNonSeries). 상태색에서 색상각
//    20° 이상 떨어져 있다(DatumTokenTests의 색상각 가드) — 예: 심박(325°)은 critical(358°)과 33° 떨어져 경보로 읽히지 않는다(§1.3).
//
//  ━━━ 스위치 ━━━
//  이 파일은 값만 정의한다. 화면에 닿는 것은 DiveColors·SlateColors의 재지정(`Datum.pick`)과 몇몇 화면의 상태색 회수이고,
//  스위치는 색·배경 플래그 UIRenewal.datumSurfaces 하나다(2.2 Release ON, DEBUG 기본값도 ON — CLAUDE.md 'Debug builds must
//  render what ships'; `-uirDatumOff surfaces`로 끈다). 플래그가 꺼져 있으면 모든 재지정이 이전 값을 그대로 돌려준다
//  (DatumTokenTests가 그 플래그만 끈 채 이전 hex로 고정).
//
//  ━━━ 하지 않는 것 ━━━
//  계산 엔진·경보 규칙·판정 로직은 건드리지 않는다. 워치는 별도 사본이 필요하다(교차 타깃 규약) — 이 파일은 아이폰 전용.
//

#if os(iOS)
import SwiftUI
import UIKit

enum Datum {

    /// 재지정 스위치 — 플래그가 꺼져 있으면 `legacy`를 그대로 돌려준다. `datum`은 켜져 있을 때만 평가한다.
    /// `on`은 테스트가 두 경로를 모두 확인하려고 여는 인자다 — 앱 코드는 넘기지 않는다(기본값 = 플래그).
    @inline(__always)
    static func pick(_ legacy: SwiftUI.Color, _ datum: @autoclosure () -> SwiftUI.Color,
                     on: Bool = UIRenewal.datumSurfaces) -> SwiftUI.Color {
        on ? datum() : legacy
    }

    // MARK: - Color

    enum Color {
        // ── 표면: 시스템 시맨틱 색 (§1.2), **base 레벨로 푼다** ──
        //   2026-09-28(Release ON 전 대비 정리): 시트(elevated) 안에서 세 단이 한 단씩 올라가면 카드가 다크 #2C2C2E ·
        //   고대비 다크 #363638이 되고, 그 위의 state.critical(#FF5156, 감사 값으로 동결)이 4.36:1 · 3.77:1로 AA에 못 미쳤다 —
        //   시트 안의 빨간 경고·오류 글자가 흐려진다. 상태색을 바꾸지 않고 푸는 길은 카드를 올리지 않는 것이다. 카드만 멈추면
        //   시트 바탕(#1C1C1E)과 같은 색이 되어 카드가 사라지므로 **세 단을 함께** base 레벨로 푼다: 시트 안에서도 #000000 /
        //   #1C1C1E / #2C2C2E(고대비 #000000 / #242426 / #363638) — 페이지와 같은 세 단이고, 세 단을 모두 이 토큰으로 칠하면 서로
        //   구분된다(패널이 카드 속에서 사라졌던 첫 판의 결함도 생기지 않는다). 바탕만 원시 시스템 색으로 칠하면 그 바탕이 시트 안에서
        //   카드 색으로 올라간다 — 머리 주석, DatumSheetSurfaceTests. 플래그 OFF의 슬레이트 표면도 레벨과 무관한 고정값이라, 시트가 페이지와 같은 톤인
        //   것은 지금 출시본과 같다. 시트는 시스템의 표현(모서리·그래버·뒤 화면 흐림)으로 구분된다. 라이트는 두 레벨의 값이 같아
        //   바뀌는 것이 없다. 시스템이 직접 그리는 Form·List(자체 바탕을 쓰는 시트)는 이 토큰을 거치지 않으므로 시스템 그대로다.
        /// bg.base — 페이지 바탕. #F2F2F7 / #000000 (시트 안에서도)
        static let bgBase = SwiftUI.Color(uiColor: atBaseLevel(.systemGroupedBackground))
        /// bg.card — 카드·그룹 행. #FFFFFF / #1C1C1E (시트 안에서도 — 위의 state.critical 5.32:1)
        static let bgCard = SwiftUI.Color(uiColor: atBaseLevel(.secondarySystemGroupedBackground))
        /// 목록·카드 안 구분선 — 시스템 separator
        static let separator = SwiftUI.Color(uiColor: .separator)
        /// bg.raised — 카드 속 패널, 세그먼트 트랙. #F2F2F7 / #2C2C2E (시트 안에서도). 카드와 같이 base 레벨로 풀려 어느 화면에서나
        ///   카드와 한 단 떨어져 있다(위 주석).
        ///   글자: primary·secondary만 올린다. 3차 글자는 다크 raised 위에서 secondary로 대체한다(제안서 text.tertiary 행).
        static let bgRaised = SwiftUI.Color(uiColor: atBaseLevel(.tertiarySystemGroupedBackground))

        /// 시스템 색을 인터페이스 레벨만 base로 고정해 푼다 — 모드(라이트·다크)·고대비·그 밖의 특성은 호출한 자리의 것을 그대로 쓴다.
        static func atBaseLevel(_ system: UIColor) -> UIColor {
            UIColor { traits in
                system.resolvedColor(with: traits.modifyingTraits { $0.userInterfaceLevel = .base })
            }
        }

        // ── 선: 에셋 ──
        /// line.hairline — 계기 밴드·차트 축. #0B1219 12% / #FFFFFF 14%
        static let hairline = DatumColorAsset.hairline.color
        /// line.datum — 0 m 기준선 전용.
        static let datumLine = DatumColorAsset.datumLine.color
        /// line.grid — 차트 격자.
        static let grid = DatumColorAsset.grid.color
        /// fill.track — 게이지·호·트랙. #787880 16% / 32%
        static let fillTrack = DatumColorAsset.fillTrack.color

        // ── 글자 ──
        /// text.primary · Datum Ink — #0B1219 / #F5F7F8
        static let textPrimary = DatumColorAsset.textPrimary.color
        /// text.secondary — 라벨·단위. #4A5560 / #AEB4BA (시스템 secondaryLabel은 약 3.5:1이라 쓰지 않는다)
        static let textSecondary = DatumColorAsset.textSecondary.color
        /// text.tertiary — 캡션·차트 축. #5F6A74 / #8E9499, 고대비 #454F59 / #C2C6CA.
        ///   다크 값은 제안서 표(#8A9096)보다 네 단계 밝다: 시트(elevated) 안의 카드가 #2C2C2E로 올라가는데 #8A9096은 그 위에서
        ///   4.32:1로 AA 미달이었다(리뷰 2026-09-28). #8E9499는 모든 레벨의 바탕·카드와 시트 밖 raised(#2C2C2E) 위에서 4.5:1 이상.
        ///   (표면을 base 레벨로 고정한 뒤로는 시트 안의 표면도 같은 세 단이라 #3A3A3C 위에 설 일이 없다. 규칙은 그대로 둔다:
        ///   다크 raised 위의 3차 글자는 secondary로 대체한다 — 제안서 규칙.)
        ///   고대비 다크도 같은 이유로 #B3B8BD → #C2C6CA(고대비 시트 카드 #363638 위 7:1).
        static let textTertiary = DatumColorAsset.textTertiary.color

        // ── 액센트 (§1.1) ──
        /// accent · Board Blue — tint·링크·선택·series.depth. #0B6BB8 / #4BA3EC
        static let accent = DatumColorAsset.accent.color
        /// accent.fill — CTA 채움(흰 글자 5.5:1). 두 모드 #0B6BB8
        static let accentFill = DatumColorAsset.accentFill.color

        // ── 상태 (SlateColors 감사 값 그대로) ──
        static let stateClear = DatumColorAsset.stateClear.color
        static let stateCaution = DatumColorAsset.stateCaution.color
        static let stateCritical = DatumColorAsset.stateCritical.color

        // ── 정체성 잉크 (라벨·글리프·계열 전용) ──
        static let inkGas = DatumColorAsset.inkGas.color
        static let inkNitrogen = DatumColorAsset.inkNitrogen.color
        static let inkOxygen = DatumColorAsset.inkOxygen.color
        /// 심박 — 경보가 아닌 색(마젠타 계열). 심박 **값**에는 칠하지 않고 글리프·계열에만.
        static let inkHeart = DatumColorAsset.inkHeart.color
        /// 수온 — 수온을 **선(차트 계열)**으로 그릴 때만. 수온 글리프·값은 중립(DiveColors.temperatureNonSeries).
        static let inkTemp = DatumColorAsset.inkTemp.color

        /// 3D 경로·미디어처럼 모드와 관계없이 어두운 면 위의 액센트 — accent 에셋을 **다크로 고정해** 푼다
        ///   (#4BA3EC, 고대비면 #7FC2F5). 값을 따로 적지 않는다 — 원본은 DatumAccent 컬러셋 하나.
        static let accentOnDark = SwiftUI.Color(uiColor: UIColor { traits in
            (DatumColorAsset.accent.resolvedUIColor ?? .magenta)
                .resolvedColor(with: UITraitCollection(traitsFrom: [traits, UITraitCollection(userInterfaceStyle: .dark)]))
        })
    }

    // MARK: - Ramp (면·그래픽 전용, 텍스트 금지)

    /// 데이터 램프 — 깊을수록 명도가 아니라 색상각(파랑 → 인디고·바이올렛)으로 구분하고 빨강으로 넘어가지 않는다.
    /// 앵커 0 · 6 · 18 · 30 · 40+ m(안전정지대 · OW · AOW · 레크리에이션·센서 한계), OKLab 보간.
    enum Ramp {
        struct Stop { let meters: Double; let hex: UInt32 }

        static let depthDark: [Stop] = [
            Stop(meters: 0, hex: 0xCFE9FB), Stop(meters: 6, hex: 0x8CC8F4), Stop(meters: 18, hex: 0x4BA3EC),
            Stop(meters: 30, hex: 0x3D7FE0), Stop(meters: 40, hex: 0x7A6FF0),
        ]
        static let depthLight: [Stop] = [
            Stop(meters: 0, hex: 0x5AAAE0), Stop(meters: 6, hex: 0x2F86CC), Stop(meters: 18, hex: 0x0B6BB8),
            Stop(meters: 30, hex: 0x16498C), Stop(meters: 40, hex: 0x3A2F8F),
        ]

        /// 수심(m)의 램프 색 sRGB(0…1). 음수·NaN·−∞는 0 m, 40 m 이상(+∞ 포함)은 마지막 앵커.
        static func depthRGB(meters: Double, dark: Bool) -> (r: Double, g: Double, b: Double) {
            let stops = dark ? depthDark : depthLight
            let m = meters.isNaN ? 0 : max(0, meters)
            guard let last = stops.last, m < last.meters else { return rgb(stops.last?.hex ?? 0) }
            var i = 0
            while i + 1 < stops.count && stops[i + 1].meters <= m { i += 1 }
            let a = stops[i], b = stops[min(i + 1, stops.count - 1)]
            let span = b.meters - a.meters
            let t = span > 0 ? (m - a.meters) / span : 0
            return OKLab.mix(rgb(a.hex), rgb(b.hex), t)
        }

        static func depth(meters: Double, dark: Bool) -> SwiftUI.Color {
            let c = depthRGB(meters: meters, dark: dark)
            return SwiftUI.Color(red: c.r, green: c.g, blue: c.b)
        }

        static func rgb(_ hex: UInt32) -> (r: Double, g: Double, b: Double) {
            (Double((hex >> 16) & 0xFF) / 255.0, Double((hex >> 8) & 0xFF) / 255.0, Double(hex & 0xFF) / 255.0)
        }
    }

    /// OKLab 보간(Björn Ottosson). sRGB 감마 ↔ 선형 ↔ LMS ↔ Lab.
    enum OKLab {
        static func mix(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double),
                        _ t: Double) -> (r: Double, g: Double, b: Double) {
            let t = max(0, min(1, t))
            let la = lab(a), lb = lab(b)
            return srgb((la.0 + (lb.0 - la.0) * t, la.1 + (lb.1 - la.1) * t, la.2 + (lb.2 - la.2) * t))
        }

        private static func toLinear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        private static func toGamma(_ v: Double) -> Double {
            let c = max(0, min(1, v))
            return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        }

        static func lab(_ c: (r: Double, g: Double, b: Double)) -> (Double, Double, Double) {
            let r = toLinear(c.r), g = toLinear(c.g), b = toLinear(c.b)
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }

        static func srgb(_ lab: (Double, Double, Double)) -> (r: Double, g: Double, b: Double) {
            let l = pow(lab.0 + 0.3963377774 * lab.1 + 0.2158037573 * lab.2, 3)
            let m = pow(lab.0 - 0.1055613458 * lab.1 - 0.0638541728 * lab.2, 3)
            let s = pow(lab.0 - 0.0894841775 * lab.1 - 1.2914855480 * lab.2, 3)
            return (toGamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                    toGamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                    toGamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
        }
    }

    // MARK: - Space · Radius

    /// 4pt 그리드. 카드 내부 16, 카드 간 12, 섹션 간 28–32, 제목–내용 8.
    enum Space {
        static let s4: CGFloat = 4, s8: CGFloat = 8, s12: CGFloat = 12, s16: CGFloat = 16
        static let s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32, s40: CGFloat = 40
    }

    /// 카드 20(continuous) · 컨트롤 12 · 썸네일 8. 칩은 Capsule.
    enum Radius {
        static let card: CGFloat = 20
        static let control: CGFloat = 12
        static let thumb: CGFloat = 8
    }
}

// MARK: - 에셋 이름 (한 곳)

/// Datum 컬러셋 — Assets.xcassets/Datum/<rawValue>.colorset. 이름을 코드에 흩지 않는다.
enum DatumColorAsset: String, CaseIterable {
    case hairline = "DatumHairline"
    case datumLine = "DatumLineDatum"
    case grid = "DatumLineGrid"
    case fillTrack = "DatumFillTrack"
    case textPrimary = "DatumTextPrimary"
    case textSecondary = "DatumTextSecondary"
    case textTertiary = "DatumTextTertiary"
    case accent = "DatumAccent"
    case accentFill = "DatumAccentFill"
    case stateClear = "DatumStateClear"
    case stateCaution = "DatumStateCaution"
    case stateCritical = "DatumStateCritical"
    case inkGas = "DatumInkGas"
    case inkNitrogen = "DatumInkNitrogen"
    case inkOxygen = "DatumInkOxygen"
    case inkHeart = "DatumInkHeart"
    case inkTemp = "DatumInkTemp"

    /// 에셋이 없으면 nil — 테스트가 모든 이름이 실제로 풀리는지 확인한다.
    var resolvedUIColor: UIColor? {
        UIColor(named: rawValue, in: Bundle(for: DatumBundleToken.self), compatibleWith: nil)
    }

    /// 코드에서 쓰는 색. 에셋이 빠지면 눈에 띄는 마젠타(출시 전에 테스트가 잡는다).
    var color: SwiftUI.Color {
        SwiftUI.Color(uiColor: resolvedUIColor ?? .magenta)
    }
}

/// 앱 번들을 찾기 위한 표식 — 테스트 호스트에서도 같은 번들을 가리킨다.
private final class DatumBundleToken {}
#endif
