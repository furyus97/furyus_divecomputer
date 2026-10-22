//
//  TechnicalBarSlot.swift
//  DiveComputer
//
//  2.2 (lane D, ★5 리뷰 요청 "테크니컬 화면 제한적 꾸미기"): 테크니컬(V5) 히어로 **하단 바 3칸** 선택.
//
//  워치 사본(watch Watch App/TechnicalBarSlot.swift)과 '공유 블록'이 글자 그대로 같다 — 설정 화면의
//  미리보기(WatchDisplayPreview)가 워치와 같은 표식·색·글꼴·폭 맞춤으로 바를 그리기 위해서다.
//  WatchDisplayPreviewTests가 두 블록을 대조한다. 아이폰 전용(선택지 이름·칸 교체)은 블록 아래에 있다.
//
//  고를 수 있는 것은 하단 바뿐이다. 안전 격자(수심·NDL·TTS·STOP AT·ASC RATE·알람 칩·감압 상태)는 고정이다.
//  경과시간은 바에서 빠지지 않는다 — 자리만 고른다(`requiredSlot`, 설정 화면에서는 그 칸이 잠긴 줄로 보인다).
//  이 값은 로컬 설정(UserDefaults)과 워치 설정 페이로드로만 오간다 — CloudKit 필드가 아니다.
//

import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#endif

// ── 공유 블록 시작 (워치 사본과 동일) ──

/// 테크니컬 히어로 하단 바의 한 칸에 올 수 있는 값.
///
/// 영속·WatchConnectivity 전송은 `rawValue` 문자열이다 — 케이스 이름을 바꾸면 저장된 선택이 사라진다.
/// 모르는 문자열(더 새 빌드가 추가한 선택지)은 `.none`으로 읽는다(`decodeTolerant`). 배열 디코드가 throw하면
/// 상위 AppSettings 디코드가 통째로 실패해 GF·ppO₂까지 기본값으로 돌아가므로, 절대 throw하지 않는다.
///
/// 2.2 (오너 결정 2026-09-27 §2): **GTR은 선택지에서 빠지고 HDG(방위)가 들어왔다.** GTR은 송신기 잔압이 아니라 추정치라
///   영구 핵심 계기 영역(이 바)에 두지 않는다 — 가스 페이지(크라운 페이지 4)에서 `EST`와 함께 준다. HDG는 워터락 중에도
///   히어로에서 방위를 보게 한다. HDG 칸만 CompassManager를 관찰하고(워치 V5BarHeadingCell), 방위가 무효면 '--'다.
enum TechnicalBarSlot: String, Codable, CaseIterable, Identifiable {
    case waterTemp
    case diveTime
    case gasMix
    case maxDepth
    case avgDepth
    case heartRate
    case heading
    case none

    var id: String { rawValue }

    static let slotCount = 3
    /// 종전 바 그대로 — 수온 · 경과시간 · 가스.
    static let defaultSlots: [TechnicalBarSlot] = [.waterTemp, .diveTime, .gasMix]

    /// **경과시간은 뺄 수 없다 — 자리만 고른다** (2.2 lane D 리뷰 차단 사유, 2026-09-26).
    ///   테크니컬(V5) 다이브 페이지에서 경과시간(바텀타임)을 그리는 곳은 이 바 하나뿐이다 — 페이지 3 정보 목록은
    ///   DEPTH·MAX·NDL·TTS·ASC RATE·TEMP·GAS 7행이고 TIME 행이 없다. 바에서 빼면 다이빙 중 바텀타임이 화면
    ///   어디에도 없게 된다. 바텀타임은 물속 결정(턴 압력·버디 체크·가스 계획)의 입력이라, 사용자가 다른 칸으로
    ///   옮길 수는 있어도 없앨 수는 없다(`normalized`가 정확히 한 번을 보장한다).
    static let requiredSlot: TechnicalBarSlot = .diveTime
    /// 경과시간이 빠진 저장본을 고칠 때 먼저 볼 자리 — 기본 배치에서의 자리(가운데).
    static let requiredSlotHomeIndex = 1

    /// 정확히 3칸. 빠진 칸은 그 자리의 기본값(이미 다른 칸에 있으면 비움)으로 채우고,
    /// 같은 값이 두 번 나오면 뒤의 것을 비운다(`.none`은 여러 칸 가능).
    /// 그 뒤 경과시간이 없으면 넣는다 — 기본 자리(가운데)가 비어 있으면 거기, 아니면 첫 빈칸,
    /// 빈칸이 없으면 기본 자리를 덮는다. 그래서 결과에는 경과시간이 **정확히 한 번** 있다.
    static func normalized(_ slots: [TechnicalBarSlot]) -> [TechnicalBarSlot] {
        var out: [TechnicalBarSlot] = []
        for i in 0..<slotCount {
            var s = i < slots.count ? slots[i] : defaultSlots[i]
            if s != TechnicalBarSlot.none, out.contains(s) { s = TechnicalBarSlot.none }
            out.append(s)
        }
        if !out.contains(requiredSlot) {
            let home = requiredSlotHomeIndex
            let target = out[home] == TechnicalBarSlot.none ? home : (out.firstIndex(of: TechnicalBarSlot.none) ?? home)
            out[target] = requiredSlot
        }
        return out
    }

    /// 저장본의 문자열 배열 → 3칸. 키가 없으면 기본값, 은퇴한 선택지는 그 자리의 기본값(`legacyReplacement`), 모르는 값은 `.none`.
    ///   절대 throw하지 않는다 — 문자열 배열만 읽고, 어떤 문자열이든 칸 하나로 바뀐다.
    static func decodeTolerant(_ raw: [String]?) -> [TechnicalBarSlot] {
        guard let raw else { return defaultSlots }
        let known = raw.map { TechnicalBarSlot(rawValue: $0) }
        let kept = known.prefix(slotCount).compactMap { $0 }
        let slots = raw.indices.map { i -> TechnicalBarSlot in
            if let slot = known[i] { return slot }
            return retiredRawValues.contains(raw[i]) ? legacyReplacement(at: i, alreadyChosen: kept) : TechnicalBarSlot.none
        }
        return normalized(slots)
    }

    /// 2.2 (오너 결정 2026-09-27 §2): 바에서 빠진 옛 선택지 — `gtr`(2.2 TestFlight 154까지). 저장본(워치·아이폰 UserDefaults)과
    ///   아직 업데이트하지 않은 짝 기기가 보낸 설정 페이로드에 남아 있을 수 있다.
    static let retiredRawValues: Set<String> = ["gtr"]

    /// 은퇴한 선택지가 있던 자리의 대체 — **그 자리의 기본값**(왼쪽 수온 · 가운데 경과시간 · 오른쪽 가스). 그 값을 사용자가 이미
    ///   다른 칸에 골라 두었으면 비움 — 사용자가 고른 다른 칸은 하나도 옮기거나 지우지 않는다. 3칸 밖의 자리는 비움.
    ///   (경과시간이 없으면 뒤이은 `normalized`가 규칙대로 넣는다.)
    static func legacyReplacement(at index: Int, alreadyChosen: [TechnicalBarSlot]) -> TechnicalBarSlot {
        guard index >= 0, index < slotCount else { return TechnicalBarSlot.none }
        let positionDefault = defaultSlots[index]
        return alreadyChosen.contains(positionDefault) ? TechnicalBarSlot.none : positionDefault
    }
}

/// 값 앞의 표식 — 종전 바의 온도계·스톱워치 글리프와 같은 자리·같은 9pt.
/// 수심 두 칸(MAX/AVG)과 방위(HDG)는 글리프로 구분되지 않아 비로컬라이즈 계기 코드를 쓴다
/// (히어로의 NDL·TTS·STOP AT·ASC RATE, 클래식 카드의 MAX·AVG와 같은 규칙).
enum TechnicalBarMarker: Equatable {
    case symbol(String)
    case code(String)
    case none
}

/// 색 토큰 이름 — 워치는 DiveColors, 아이폰 미리보기는 PreviewPalette로 옮긴다(같은 16진 값).
enum TechnicalBarTone: Equatable {
    case blueLight   // v5ReferenceBlueLight — 종전 온도계 글리프
    case gray        // v5LabelGray — 종전 스톱워치 글리프
    case blue        // v5ReferenceBlue — 시안의 라벨 색(코드)
    case white       // 값
    case gas         // v5ReferenceGas — 종전 가스 라벨
}

enum TechnicalBarWeight: Equatable {
    case regular, semibold, bold, heavy
}

/// 값 글꼴 — 종전 바의 두 가지 그대로(계기 12.5 regular 고정폭 숫자 / 가스 13 semibold).
enum TechnicalBarValueStyle: Equatable {
    case instrument
    case gas

    var size: CGFloat {
        switch self {
        case .instrument: return 12.5
        case .gas:        return 13
        }
    }

    var weight: TechnicalBarWeight {
        switch self {
        case .instrument: return .regular
        case .gas:        return .semibold
        }
    }

    var monospacedDigits: Bool {
        switch self {
        case .instrument: return true
        case .gas:        return false
        }
    }
}

extension TechnicalBarSlot {
    var marker: TechnicalBarMarker {
        switch self {
        case .waterTemp: return .symbol("thermometer.medium")
        case .diveTime:  return .symbol("stopwatch")
        case .gasMix:    return .none
        case .maxDepth:  return .code("MAX")
        case .avgDepth:  return .code("AVG")
        case .heartRate: return .symbol("heart.fill")
        case .heading:   return .code(TechnicalBarSlot.headingCode)
        case .none:      return .none
        }
    }

    var markerTone: TechnicalBarTone {
        switch self {
        case .waterTemp: return .blueLight
        case .diveTime:  return .gray
        case .gasMix:    return .gas
        case .maxDepth:  return .blue
        case .avgDepth:  return .blue
        case .heartRate: return .gray
        case .heading:   return .blue
        case .none:      return .gray
        }
    }

    var valueStyle: TechnicalBarValueStyle {
        switch self {
        case .gasMix: return .gas
        default:      return .instrument
        }
    }

    /// 값 뒤에 수심 단위(m·ft)를 붙이는 칸 — 2.2 (오너 결정 §4): MAX/AVG는 단위와 함께('MAX 31.2m').
    var showsDepthUnit: Bool {
        self == .maxDepth || self == .avgDepth
    }

    /// HDG 칸의 표식 코드.
    static let headingCode = "HDG"

    /// HDG 칸의 값 — 나침반 페이지 판독부와 같은 3자리(`%03d`) + '°'. 방위가 무효면 '--'(CompassValidityTests:
    ///   무효한 방위를 정밀 방위처럼 그리지 않는다). 359.6°는 000°다.
    static func headingText(_ heading: Double, isValid: Bool) -> String {
        guard isValid, heading.isFinite else { return "--" }
        return String(format: "%03d°", headingDegrees(heading))
    }

    /// 0...359 정수 방위.
    static func headingDegrees(_ heading: Double) -> Int {
        guard heading.isFinite else { return 0 }
        return (Int(heading.rounded()) % 360 + 360) % 360
    }

    /// HDG 칸의 폭 예약 표본 — 숫자가 고정폭이라 유효한 모든 방위가 이 폭이고, '--'는 더 좁다.
    ///   화면(워치)은 라이브 방위를 관찰하지 않으므로 폭 맞춤은 이 표본으로 하고, HDG 칸이 값 칸을 이 폭으로 고정한다.
    static let headingWidthSample = "000°"

    /// 평상시 값 색. 이 바에는 상태 색을 받는 칸이 없다(GTR이 빠지며 '예비압 이하 빨강'도 빠졌다). HDG의 무효 '--'는
    ///   워치 칸이 흐린 회색으로 그린다(나침반 페이지와 같은 규칙).
    var valueTone: TechnicalBarTone {
        switch self {
        case .gasMix: return .gas
        default:      return .white
        }
    }
}

/// 하단 바의 폭 맞춤 — 순수 함수. 측정기는 주입한다(워치·아이폰 모두 UIKit 측정기, 테스트도 같은 것).
///
/// 규칙: 표식(9pt)은 줄이지 않는다. 세 칸의 **값 글꼴만** 같은 배율로 줄이고, 바닥은 0.7(12.5 → 8.75pt,
/// 종전 minimumScaleFactor 바닥과 같다). 값은 fixedSize로 그리므로 잘리지 않는다 — 배율이 폭을 보장한다.
/// 종전처럼 칸마다 minimumScaleFactor를 달면 어느 형제가 줄지 SwiftUI가 정하고, 줄어든 게 아니라 잘린 쪽이
/// 숫자일 수 있다(CLAUDE.md, 상승속도 3자리 결함). 평상시 값(기본 3칸)은 배율 1 — 종전 바와 같은 크기다.
///
/// 2.2 (오너 결정 2026-09-27 §4 — MAX/AVG 단위): 단위까지 넣으면 가장 넓은 조합(1시간 넘은 경과시간 + MAX + AVG, 또는
/// + HDG)이 바닥 배율에서도 154pt를 넘는다. 그래서 폭 맞춤은 **세 단계**다(`fit`) — 앞 단계에서 들어가면 뒤로 가지 않는다.
///   1. 평상시: 왼쪽 여백 6(셀과 같은 x 46), 칸 사이 최소 6pt, 칸마다 단위. 기본 3칸은 여기서 배율 1 — 종전 바와 같은 그림.
///   2. 좁힘: 왼쪽 여백 0(격자 선의 시작 x 40), 칸 사이 최소 4pt. 여유가 있을 때는 Spacer가 남는 폭을 똑같이 나누므로
///      칸의 위치는 1단계와 같다 — 좁힘은 넘칠 때만 보인다.
///   3. 좁힘으로도 넘치고 MAX·AVG가 함께 있을 때 — 오너 결정 원문: "공간이 정말 부족하면 두 필드가 공유하는 단위를
///      **인접한 한 곳에** 명확히. 단위를 완전히 생략하지 말 것." 1시간 넘은 다이브에서 미터 설정으로 경과시간·MAX·AVG를
///      모두 고른 경우에만 온다. 두 수심 칸의 **배치**가 방법을 정한다(`fit`):
///      a. 이웃(바 순서상 붙어 있음): 단위를 한 번만, 두 번째 수심 칸 뒤에(`sharingUnit`). 두 값 사이에 다른 칸이 없어
///         그 단위가 두 값의 것으로 읽힌다 — 오너가 허용한 공유 단위.
///      b. 사이에 경과시간이 있음([MAX, 경과시간, AVG]): 공유하지 않는다. AVG 옆의 단위는 경과시간 너머의 MAX를 설명하지
///         못하고, MAX는 단위 없이 남는다(2.2 lane watchui 리뷰 major — 첫 버전이 이 배치에서도 공유해 'MAX 18.4 1:05:23
///         AVG 11.2m'를 그렸다). 대신 경과시간의 **스톱워치 글리프**를 뗀다(`hidingTimeMarker`) — h:mm:ss 모양이 곧
///         경과시간이라 글리프는 값이 이미 말하는 것을 되풀이할 뿐이고, 값·자리는 그대로다. 수심 두 칸은 각자 단위를 싣는다.
///         8pt 바닥(배율 0.64)까지 눌러도 각자 단위로는 들어가지 않았다(1시간+ · 99.9 m · 99.9 m = 161pt > 160pt) —
///         그래서 숫자를 8pt로 누르는 대신 되풀이 표식 하나를 뺀다.
///   어느 단계든 값 글꼴 바닥은 0.7(8.75pt)이고 값은 잘리지 않는다 — 모든 조합 × 14개 로케일 × m/ft를 TechnicalBarSlotTests가 잰다.
enum TechnicalBarLayout {
    /// 바 프레임 폭 — 격자와 같은 x 40~200.
    static let frameWidth: CGFloat = 160
    /// 평상시 왼쪽 여백 — 히어로 셀과 같은 왼쪽 가장자리(x 46).
    static let leadingInset: CGFloat = 6
    /// 평상시 가용 폭 — 바 프레임 160pt − 왼쪽 여백 6pt.
    static let contentWidth: CGFloat = 154
    /// 좁힘 단계의 바 HStack 간격 — 칸 사이 최소 거리가 6(3 + Spacer 0 + 3)에서 4pt가 된다. 칸 안(표식 ↔ 값) 간격은 그대로다.
    static let compactSpacing: CGFloat = 2
    /// 마지막 칸을 울트라 우하단 곡면 컷에서 당기는 여백(종전 가스 라벨의 .padding(.trailing, 10)).
    static let trailingInset: CGFloat = 10
    /// 바 HStack과 칸 안(표식 ↔ 값)의 간격 — 종전 바의 HStack(spacing: 3).
    static let spacing: CGFloat = 3
    static let markerSize: CGFloat = 9
    static let minimumValueScale: CGFloat = 0.7
    /// 2.2 (오너 결정 2026-09-27 §4): MAX/AVG 단위 — 'MAX 31.2m', 'AVG 18.4m'(피트면 ft). 단위를 생략하지 않는다.
    ///   히어로 수심 단위와 같은 규칙(작은 회색)이고, 표식처럼 줄이지 않는다 — 8pt는 마스크 너머로 읽히지 않는다.
    static let unitSize: CGFloat = 9
    /// 값과 단위 사이 — 붙여 읽히게(값·단위는 한 덩어리, 칸 사이 간격 3pt보다 좁다).
    static let unitSpacing: CGFloat = 1

    struct Item: Equatable {
        let slot: TechnicalBarSlot
        let value: String
        /// 값 뒤의 단위 — MAX/AVG의 수심 단위(m·ft). 값보다 작은 회색 9pt로 그리고 배율을 받지 않는다(표식과 같은 바닥 규칙).
        ///   nil = 단위 없음(수온은 값 문자열에 °C/°F가 들어 있고, 경과시간·가스·심박·방위는 단위가 없다).
        var unit: String? = nil
        /// 표식을 그리는가 — 거짓은 폭 맞춤 3b단계의 경과시간뿐이다(`hidingTimeMarker`). 뷰와 폭 모델은 `marker`만 읽는다.
        var showsMarker: Bool = true

        /// 이 칸이 실제로 그리는 표식 — 뷰(워치 바·아이폰 미리보기)와 `requiredWidth`의 단일 소스.
        var marker: TechnicalBarMarker { showsMarker ? slot.marker : TechnicalBarMarker.none }
    }

    struct Measure {
        var text: (_ string: String, _ size: CGFloat, _ weight: TechnicalBarWeight, _ monospacedDigits: Bool) -> CGFloat
        var symbol: (_ name: String, _ size: CGFloat) -> CGFloat
    }

    /// 3칸 구성 → 그릴 칸(`nil` = 비움). MAX/AVG에는 수심 단위 기호가 붙는다(`showsDepthUnit`) — 호출부가 사용자 단위를 넘긴다.
    static func items(slots: [TechnicalBarSlot], depthUnitSymbol: String, value: (TechnicalBarSlot) -> String) -> [Item?] {
        TechnicalBarSlot.normalized(slots).map { slot in
            slot == TechnicalBarSlot.none
                ? nil
                : Item(slot: slot, value: value(slot), unit: slot.showsDepthUnit ? depthUnitSymbol : nil)
        }
    }

    static func markerWidth(_ marker: TechnicalBarMarker, measure: Measure) -> CGFloat {
        switch marker {
        case .symbol(let name): return measure.symbol(name, markerSize)
        case .code(let code):   return measure.text(code, markerSize, .heavy, false)
        case .none:             return 0
        }
    }

    static func valueWidth(_ item: Item, scale: CGFloat, measure: Measure) -> CGFloat {
        let style = item.slot.valueStyle
        return measure.text(item.value, style.size * scale, style.weight, style.monospacedDigits)
    }

    /// 단위가 차지하는 폭(값과의 간격 포함) — 배율과 무관하다. 단위가 없으면 0.
    static func unitWidth(_ item: Item, measure: Measure) -> CGFloat {
        guard let unit = item.unit, !unit.isEmpty else { return 0 }
        return unitSpacing + measure.text(unit, unitSize, .semibold, false)
    }

    /// 배율 `scale`에서 바가 차지하는 폭 — 칸 사이 Spacer 두 개(최소 0)와 그 간격, 오른쪽 여백 포함(왼쪽 여백 제외).
    ///   `barSpacing`은 바 HStack의 간격이다(평상시 3, 좁힘 2). 칸 안의 표식 ↔ 값 간격은 언제나 `spacing`(3)이다.
    static func requiredWidth(_ items: [Item?], scale: CGFloat, barSpacing: CGFloat = spacing, measure: Measure) -> CGFloat {
        let present = items.compactMap { $0 }
        let children = present.count + 2
        var total = CGFloat(children - 1) * barSpacing + trailingInset
        for item in present {
            if item.marker != TechnicalBarMarker.none {
                total += markerWidth(item.marker, measure: measure) + spacing
            }
            total += valueWidth(item, scale: scale, measure: measure) + unitWidth(item, measure: measure)
        }
        return total
    }

    /// 주어진 폭에 들어가는 가장 큰 값 배율(바닥 0.7). 바닥에서도 넘치면 바닥을 돌려준다 — 판정은 호출부(`fit`)가 한다.
    static func valueScale(_ items: [Item?], barSpacing: CGFloat = spacing, available: CGFloat = contentWidth,
                           measure: Measure) -> CGFloat {
        guard requiredWidth(items, scale: 1, barSpacing: barSpacing, measure: measure) > available else { return 1 }
        var scale: CGFloat = 1
        while scale > minimumValueScale,
              requiredWidth(items, scale: scale, barSpacing: barSpacing, measure: measure) > available {
            scale = max(minimumValueScale, scale - 0.01)
        }
        return scale
    }

    /// 폭 맞춤 결과 — 값 배율과 배치 단계. 뷰(워치 바·아이폰 미리보기)는 이것대로 그린다.
    struct Fit: Equatable {
        let scale: CGFloat
        /// 좁힘 단계(왼쪽 여백 0, 칸 사이 최소 4pt).
        let compact: Bool
        /// MAX·AVG가 단위를 하나로 나눠 쓴다(`sharingUnit`) — 두 수심 칸이 이웃일 때만(3a단계).
        let sharedUnit: Bool
        /// 경과시간의 스톱워치 글리프를 뗐다(`hidingTimeMarker`) — 두 수심 칸 사이에 경과시간이 있을 때(3b단계).
        var timeMarkerHidden: Bool = false

        var barSpacing: CGFloat { compact ? TechnicalBarLayout.compactSpacing : TechnicalBarLayout.spacing }
        var leadingInset: CGFloat { compact ? 0 : TechnicalBarLayout.leadingInset }
        var availableWidth: CGFloat { TechnicalBarLayout.frameWidth - leadingInset }
    }

    /// 세 단계 폭 맞춤 — 평상시 → 좁힘 → (MAX·AVG가 함께일 때) 좁힘 + 3a 단위 공유(이웃) 또는 3b 경과시간 글리프 생략(사이에
    ///   경과시간). 앞 단계에서 바닥 배율 안에 들어가면 그 단계다. 어느 단계든 수심 값마다 자기 단위가 있거나, 이웃한 수심 칸이
    ///   공유 단위를 싣는다 — 단위 없는 수심 값은 없다(TechnicalBarSlotTests가 모든 조합에서 잰다).
    static func fit(_ items: [Item?], measure: Measure) -> Fit {
        let regular = valueScale(items, measure: measure)
        if requiredWidth(items, scale: regular, measure: measure) <= contentWidth {
            return Fit(scale: regular, compact: false, sharedUnit: false)
        }
        let compactProbe = Fit(scale: 1, compact: true, sharedUnit: false)
        let compact = valueScale(items, barSpacing: compactProbe.barSpacing, available: compactProbe.availableWidth, measure: measure)
        let compactFits = requiredWidth(items, scale: compact, barSpacing: compactProbe.barSpacing, measure: measure)
            <= compactProbe.availableWidth
        let depth = depthUnitIndices(items)
        guard !compactFits, depth.count == 2 else {
            return Fit(scale: compact, compact: true, sharedUnit: false)
        }
        if depthSlotsAreAdjacent(items) {
            let shared = sharingUnit(items)
            let sharedScale = valueScale(shared, barSpacing: compactProbe.barSpacing, available: compactProbe.availableWidth,
                                         measure: measure)
            return Fit(scale: sharedScale, compact: true, sharedUnit: true)
        }
        let unmarked = hidingTimeMarker(items)
        let unmarkedScale = valueScale(unmarked, barSpacing: compactProbe.barSpacing, available: compactProbe.availableWidth,
                                       measure: measure)
        return Fit(scale: unmarkedScale, compact: true, sharedUnit: false, timeMarkerHidden: true)
    }

    /// 단위를 싣는 수심 칸(MAX·AVG)의 자리 — 바 순서.
    static func depthUnitIndices(_ items: [Item?]) -> [Int] {
        items.indices.filter { items[$0]?.slot.showsDepthUnit == true && items[$0]?.unit != nil }
    }

    /// 두 수심 칸이 바 순서상 **이웃**인가(자리 차이 1). 오너 결정 §4의 공유 단위는 "인접한 한 곳"이라 이웃일 때만 허용된다.
    static func depthSlotsAreAdjacent(_ items: [Item?]) -> Bool {
        let depth = depthUnitIndices(items)
        return depth.count == 2 && depth[1] - depth[0] == 1
    }

    /// 단위 공유(3a) — MAX와 AVG가 **이웃**이면 바 순서상 두 번째 수심 칸만 단위를 싣는다. 하나뿐이거나 사이에 다른 칸이
    ///   있으면 그대로 — 떨어진 두 값이 한쪽 단위를 나눠 쓰면 다른 쪽은 단위가 없는 셈이다.
    static func sharingUnit(_ items: [Item?]) -> [Item?] {
        guard depthSlotsAreAdjacent(items), let first = depthUnitIndices(items).first, let item = items[first] else { return items }
        var out = items
        out[first] = Item(slot: item.slot, value: item.value, unit: nil, showsMarker: item.showsMarker)
        return out
    }

    /// 경과시간 글리프 생략(3b) — 경과시간 칸의 스톱워치만 뗀다. 값·자리·다른 칸(수심 단위 포함)은 그대로다.
    static func hidingTimeMarker(_ items: [Item?]) -> [Item?] {
        items.map { item in
            guard let item, item.slot == TechnicalBarSlot.diveTime else { return item }
            return Item(slot: item.slot, value: item.value, unit: item.unit, showsMarker: false)
        }
    }

    /// 뷰가 그릴 칸 — 3a면 첫 수심 칸의 단위를, 3b면 경과시간의 글리프를 뗀다.
    static func renderedItems(_ items: [Item?], fit: Fit) -> [Item?] {
        var out = items
        if fit.sharedUnit { out = sharingUnit(out) }
        if fit.timeMarkerHidden { out = hidingTimeMarker(out) }
        return out
    }
}

#if canImport(UIKit)
extension TechnicalBarLayout.Measure {
    /// 시스템 글꼴(워치 SF Compact / 아이폰 SF Pro)로 잰 조판 폭. 실제 SwiftUI 렌더보다 약간 크게 나온다(보수 방향).
    static let uiKit = TechnicalBarLayout.Measure(
        text: { string, size, weight, monospacedDigits in
            let w: UIFont.Weight
            switch weight {
            case .regular:  w = .regular
            case .semibold: w = .semibold
            case .bold:     w = .bold
            case .heavy:    w = .heavy
            }
            let font = monospacedDigits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: w)
                                        : UIFont.systemFont(ofSize: size, weight: w)
            return ceil((string as NSString).size(withAttributes: [.font: font]).width)
        },
        symbol: { name, size in
            TechnicalBarLayout.Measure.symbolWidth(name: name, size: size)
        }
    )

    /// SF Symbol 폭은 (이름, 크기)마다 한 번만 잰다. `valueScale`은 배율을 찾으며 `requiredWidth`를 여러 번 부르는데,
    ///   그때마다 `UIImage`를 새로 만들면 넘치는 조합에서 매 body 평가(≈2 Hz)마다 이미지를 수십 개 만든다(레인 D 리뷰).
    ///   표식은 몇 가지 고정 글리프·고정 9pt뿐이라 캐시는 작다. 잠금은 테스트 스레드와 UI 스레드를 함께 견디기 위해서다.
    private static let symbolWidthLock = NSLock()
    private static var symbolWidths: [String: CGFloat] = [:]

    static func symbolWidth(name: String, size: CGFloat) -> CGFloat {
        let key = "\(name)|\(size)"
        symbolWidthLock.lock()
        let cached = symbolWidths[key]
        symbolWidthLock.unlock()
        if let cached { return cached }
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
        let width = ceil(UIImage(systemName: name, withConfiguration: config)?.size.width ?? size * 1.5)
        symbolWidthLock.lock()
        symbolWidths[key] = width
        symbolWidthLock.unlock()
        return width
    }
}
#endif

// ── 공유 블록 끝 ──

// MARK: - 아이폰 전용: 선택지 이름 · 칸 교체

extension TechnicalBarSlot {
    /// 설정 화면의 선택지 이름. 기존 필드 이름이 있는 다섯 가지는 클래식 카드 피커와 같은 문구를 쓴다.
    var localizationKey: String {
        switch self {
        case .waterTemp: return "display.field.water_temp"
        case .diveTime:  return "display.field.dive_time"
        case .gasMix:    return "display.bar.option.gas_mix"
        case .maxDepth:  return "display.field.max_depth"
        case .avgDepth:  return "display.field.avg_depth"
        case .heartRate: return "display.field.heart_rate"
        case .heading:   return "display.bar.option.heading"
        case .none:      return "display.bar.option.none"
        }
    }

    var localizedName: String { localizationKey.localized }

    /// 칸 `index`에 `slot`을 넣는다. 그 값이 다른 칸에 이미 있으면 **자리를 맞바꾼다** —
    /// 한 값이 두 칸에 있을 수 없고(`normalized`), 조용히 한 칸을 비우면 사용자가 고른 것이 사라진다.
    ///
    /// 경과시간(`requiredSlot`)은 뺄 수 없다: 다른 칸에서 경과시간을 고르면 맞바꿔 옮기고, 경과시간 칸에 바에 없는
    /// 값(또는 비움)을 넣으려는 요청은 **무시한다** — 그대로 받으면 `normalized`가 경과시간을 다시 넣으며 사용자가
    /// 고른 값을 덮거나 엉뚱한 칸을 비운다. 설정 화면은 그 칸을 잠긴 줄로 그려 이 요청 자체를 만들지 않는다.
    static func assigning(_ slot: TechnicalBarSlot, at index: Int, in slots: [TechnicalBarSlot]) -> [TechnicalBarSlot] {
        var out = normalized(slots)
        guard out.indices.contains(index) else { return out }
        if slot != TechnicalBarSlot.none, let other = out.firstIndex(of: slot), other != index {
            out[other] = out[index]
        } else if out[index] == requiredSlot, slot != requiredSlot {
            return out
        }
        out[index] = slot
        return normalized(out)
    }
}
