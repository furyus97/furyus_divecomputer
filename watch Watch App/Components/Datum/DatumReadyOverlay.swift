//
//  DatumReadyOverlay.swift
//  watch Watch App
//
//  2.3 Datum (오너 결정 2026-09-27 §1.9): Ready 화면 전면 재디자인 — **시각만**, `UIRenewal.datumReady` 뒤(2.2 Release ON).
//
//  "장식용 카드 중심이 아니라 실제 다이빙 전 확인 화면처럼. 우선순위 Mode → Gas → GF → Sensor 상태 → 주요 설정 → Start.
//   안전 관련 이상 상태가 있으면 Start보다 먼저. 정상 상태에서 초록 체크 남발 금지."
//
//  · 정상 상태는 점검표 한 장이다: 라벨(보드 블루) · 값(흰색) — 아이콘도 초록 체크도 없다. 값이 곧 점검 결과다.
//  · 이상 상태는 기존 술어에서만 온다(ReadyPreDiveCheck — 새 판정 없음): 감압 위반 잠금, HealthKit 꺼짐, 센서 준비 안 됨,
//    동작 및 피트니스 꺼짐(깊이 자동 시작이 동작하지 않는다), 배터리 20 % 이하(다이브 중 배터리 경고와 같은 문턱 5/10/20).
//    Start 블록 바로 위에, 위험도 순으로, 글리프 + 글자 + 상태색으로 그린다(색만으로 구분하지 않는다).
//  · **동작은 한 줄도 바뀌지 않는다.** 해제·취소·시간 초과·깊이 자동 시작·물속 무장 규칙은 DiveMainView의 동결된 코드가
//    그대로 결정하고, 이 뷰는 그 결과를 받아 그린다: 크라운 해제 안내는 `waterLocked && !heldInWater`일 때만, 취소 버튼은
//    `!waterLocked && !heldInWater`일 때만(종전 오버레이와 같은 술어 — 누를 수 없는 버튼·일어나지 않을 해제를 약속하지 않는다),
//    버튼의 동작은 종전 그대로 cancelReadyMode다. 깊이 자동 시작이 진행 중이면 두 안내 **대신** 진행률을 그린다(종전과 같다).
//  · 워터락 아래 표면이라 채운 면은 없다(P04) — 탭할 수 있는 취소 버튼만 플래터를 가진다.
//  · 세로 예산: 캔버스(251pt)에 직접 놓고(시계 행 아래 y 28부터) ViewThatFits가 [전체 → 축약 → 최소 → 이상만 → 이상만(셋)] 중
//    들어가는 첫 판을 고른다. 앞의 세 판은 **점검표의 앞부분(접두)**이다 — 오너 우선순위(Mode → Gas → GF → Sensor → 주요 설정)
//    그대로 뒤에서부터 접힌다(전체 5행 → 축약 Mode·Gas·GF → 최소 Mode·Gas). 뒤의 두 후보는 이상이 여럿 겹친 극단에서 점검표를
//    통째로 접는다 — 먼저 이상을 모두 그려 보고, 그래도 넘치면 위험도 순 앞의 셋만 그린다. 시작 방법·해제 안내는 어느 판에서도
//    빠지지 않고, 이상은 마지막 후보에서만 줄어든다.
//    `DatumReadyOverlayTests`가 14개 로케일 × 이상 조합 × 잠금 상태를 워치 글꼴로 재서 최소판이 들어가는지, 정상 상태는 전체판이
//    들어가는지, 각 판이 전체판의 접두인지 확인한다.
//  · 고른 판은 캔버스 높이를 다 쓴다(2.2 오너 추가 결정 5 — '하단 여백'): 시작 블록 · 취소 · 자동 해제가 캔버스 바닥으로 내려가고,
//    남는 높이는 점검표·이상과 시작 블록 사이로 간다. 종전 Ready처럼 취소 버튼이 화면 아래쪽에 있다. 다만 이 블록은 왼쪽 정렬이라
//    디스플레이 둥근 모서리 위에서 멈춘다 — 남는 높이 중 최대 bottomCornerLift만큼 바닥보다 위.
//  · 판을 놓는 높이는 **물리 화면 높이**다(2.2 리뷰 — screenHeight). 오버레이를 받는 틀의 높이를 쓰면 DiveMainView의 실오버레이에서
//    틀이 화면보다 약 5.5pt 길어(울트라 3 캡처: 위끝은 두 호스트에서 같고, 바닥 블록만 V5DevPreview보다 5.5pt 아래) 띄움 전 바닥 블록의
//    글자가 식(약 8.4pt)보다 낮은 화면 아래끝 위 3pt였고, ViewThatFits도 화면에 들어가지 않는 판을 고를 수 있었다. 이제 위끝 y 0 · 아래끝 화면 높이 − 6이 호스트와
//    무관하다(울트라 1·2 251 → 예산 217, 울트라 3 257 → 223).
//

import SwiftUI
import UIKit
#if os(watchOS)
import WatchKit
#endif

// MARK: - 이상 상태(순수)

/// Ready 점검의 안전 이상 — 위험도(critical > warning > caution) 순서로 그린다.
enum ReadyPreDiveSeverity: Int, Comparable {
    case caution = 1
    case warning = 2
    case critical = 3
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// 이상 줄의 상태색 — critical만 위험색(빨강), warning·caution은 주의색(주황). 뷰는 이 표만 읽는다(`DatumReadyOverlayTests`가
    ///   표로 고정한다). warning과 caution이 같은 색인 것은 알려진 한계다 — 두 단계의 차이는 정렬 순서에만 반영된다.
    var color: Color {
        switch self {
        case .critical: return DatumWatchPalette.critical
        case .warning, .caution: return DatumWatchPalette.caution
        }
    }
}

enum ReadyPreDiveAnomaly: Equatable {
    /// 감압 위반 잠금 중(`isDecoViolationLockout`).
    case decoViolationLockout
    /// 스쿠버인데 HealthKit이 꺼져 있다(`scubaHealthKitMissing` — 6 m 아래 수심을 잴 수 없다).
    case healthKitOff
    /// 센서 준비 상태가 다이빙 가능이 아니다(`DiveSensorReadiness.canEnterReadyMode == false`).
    case sensorNotReady(DiveSensorReadiness)
    /// 동작 및 피트니스 권한 거부(`isMotionPermissionDenied`) — CM 수심이 없어 **깊이 자동 시작이 동작하지 않는다**.
    case motionOff
    /// 배터리 20 % 이하 — 다이브 중 배터리 경고와 같은 문턱(≤ 5 % critical, ≤ 10 % warning, ≤ 20 % caution).
    case batteryLow(percent: Int)

    var severity: ReadyPreDiveSeverity {
        switch self {
        case .decoViolationLockout, .healthKitOff, .sensorNotReady: return .critical
        case .motionOff: return .warning
        case .batteryLow(let pct):
            if pct <= 5 { return .critical }
            if pct <= 10 { return .warning }
            return .caution
        }
    }

    /// 화면 문구 — 기존 키 재사용(새 키는 `ready.alert.motion_off` 하나: 기존 토스트 문장은 Ready 한 줄에 너무 길다).
    var text: String {
        switch self {
        case .decoViolationLockout: return "label.deco_violation".localized
        case .healthKitOff: return "predive.healthkit_off_hint".localized
        case .sensorNotReady(let r): return r.localizedDescription
        case .motionOff: return "ready.alert.motion_off".localized
        case .batteryLow(let pct):
            return String(format: (pct <= 10 ? "battery.low_warning" : "battery.caution_warning").localized, pct)
        }
    }

    /// 글리프 — critical은 팔각형, 그 외는 삼각형(상태 표시는 항상 글리프 + 글자).
    var symbol: String {
        severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill"
    }
}

enum ReadyPreDiveCheck {
    /// 배터리 문턱 — DiveMainView의 다이브 중 경고(0.05 / 0.10 / 0.20)와 같은 값.
    static let batteryCautionLevel: Float = 0.20

    /// 기존 술어의 값만 받아 이상 목록을 만든다(위험도 내림차순, 같은 위험도는 선언 순서).
    ///   배터리 0 이하(모름 — 시뮬레이터·모니터링 꺼짐)는 이상이 아니다. debugOnly는 준비 완료로 본다(개발자 시뮬레이션).
    static func anomalies(decoViolationLockout: Bool,
                          healthKitMissing: Bool,
                          sensorReadiness: DiveSensorReadiness,
                          motionPermissionDenied: Bool,
                          batteryLevel: Float) -> [ReadyPreDiveAnomaly] {
        var list: [ReadyPreDiveAnomaly] = []
        if decoViolationLockout { list.append(.decoViolationLockout) }
        if healthKitMissing { list.append(.healthKitOff) }
        if !sensorReadiness.canEnterReadyMode { list.append(.sensorNotReady(sensorReadiness)) }
        if motionPermissionDenied { list.append(.motionOff) }
        if batteryLevel > 0, batteryLevel <= batteryCautionLevel {
            list.append(.batteryLow(percent: Int((batteryLevel * 100).rounded())))
        }
        // 안정 정렬 — 같은 위험도는 위 선언 순서를 유지한다.
        return list.enumerated()
            .sorted { a, b in a.element.severity != b.element.severity ? a.element.severity > b.element.severity : a.offset < b.offset }
            .map(\.element)
    }
}

// MARK: - 표시 모델

struct DatumReadyModel {
    /// 이 다이브가 **실제로 쓸 값**(종전 오버레이와 같은 pending 경로 — 아이폰에서 Ready 중 바꾼 가스·GF·수질).
    let modeText: String
    let gasText: String
    let gfText: String
    let depthText: String
    let depthUnit: String
    let waterText: String
    let anomalies: [ReadyPreDiveAnomaly]
    /// 자동 해제까지 남은 초(ReadyAutoCancelCountdown — 물 접촉 보류 중에도 0:00에 멈추지 않는다).
    let remainingSeconds: Int
    let autoStartSeconds: Int
    let autoStartRequired: Int
    /// OS 워터락(osWaterLockActive) — 앱 플래그가 아니다.
    let waterLocked: Bool
    /// 물속 마운트가 켠 Ready가 물 접촉 중(readyHeldInWater) — 해제·취소가 Ready를 끝내지 않는다.
    let heldInWater: Bool

    var autoStartInProgress: Bool { autoStartSeconds > 0 }
    var showsCrownHint: Bool { waterLocked && !heldInWater }
    var showsCancelButton: Bool { !waterLocked && !heldInWater }
    var countdownText: String { "\(remainingSeconds / 60):\(String(format: "%02d", remainingSeconds % 60))" }
}

// MARK: - 기하 · 글꼴

enum DatumReadyLayout {
    static let canvasHeight: CGFloat = 251
    static let topInset: CGFloat = 28          // 시스템 시계 행(y 8..28) 아래 — 종전 ReadyOverlayLayout과 같다
    static let bottomInset: CGFloat = 6
    /// 바닥 블록(시작 안내 · 취소 · 자동 해제)을 판 바닥에서 **남는 높이가 허락하는 만큼만** 더 띄우는 거리(2.2 오너 추가 결정 5).
    ///   블록은 왼쪽 정렬이라 첫 글자가 디스플레이 왼쪽 아래 둥근 모서리 옆이다. 띄우지 않은 첫 수정은 '대기 자동 해제'의 '대'가 모서리에
    ///   잘렸다(울트라 3 실오버레이 캡처, 마스크 밖 194 px).
    ///   필요한 높이는 화면마다 다르다(Xcode의 기기 화면 마스크 PDF로 잰 곡선 — DatumTopBannerTests.displayCorner): 울트라 3(211pt)은 글자가
    ///   x 13(캔버스 원점 3 + 여백 10)이라 화면 아래끝 위 21pt, 울트라 1·2(205pt)는 캔버스 원점이 0이라 글자가 x 10이고 23.25pt가 필요하다.
    ///   띄우지 않은 첫 글자 아래끝은 화면 아래끝 위 bottomInset 6 + 자동 해제 줄 아래끝에서 글리프 아래끝까지(DatumClassicFillTests가 워치
    ///   글꼴로 잰다 — 약 2.4pt) ≈ 8.4pt다(판이 물리 화면 높이에 놓인다 — screenHeight). 16이면 두 화면 모두 약 24.4pt로 곡선 안이다(205: 여유
    ///   약 1.1pt, 211: 약 3.4pt). 첫 수정의 18은 틀 높이에 놓여 울트라 3에서만 맞았다(실오버레이 21.0pt — 틀이 화면보다 5.5pt 길었다) —
    ///   울트라 1·2의 틀은 잰 적이 없다(2.2 리뷰). 남는 높이가 이보다 작은 판(이상이 겹친 판)은 남는 만큼만 뜬다 — 곧 위에 붙이던 첫
    ///   재도안과 같은 자리이고, 판을 고르는 이상 높이는 바뀌지 않는다(떠 있는 Spacer의 이상 높이 = 0).
    static let bottomCornerLift: CGFloat = 16
    /// 물리 화면 높이 — 판의 위끝(y 0)과 아래끝(이 값 − bottomInset)을 오버레이 틀이 아니라 화면에 맞춘다(위 머리 주석).
    static var currentScreenHeight: CGFloat {
        #if os(watchOS)
        return WKInterfaceDevice.current().screenBounds.height
        #else
        return canvasHeight
        #endif
    }
    static let horizontalPadding: CGFloat = 10
    static var availableHeight: CGFloat { canvasHeight - topInset - bottomInset }   // 217
    static var contentWidth: CGFloat { 205 - horizontalPadding * 2 }                // 185

    static let blockSpacing: CGFloat = 4       // 블록 사이
    static let ruleGap: CGFloat = 3            // 헤어라인 위아래
    static let rowSpacing: CGFloat = 0
    /// 마지막 후보(alertsCapped)가 그리는 이상의 최대 개수 — 위험도 순 앞에서부터. 넷 이상이 겹치는 것은 Ready에서 일어날 수 없다
    ///   (감압 위반 잠금·HealthKit 꺼짐·센서 준비 안 됨은 enterReadyMode가 진입 자체를 막는다). 그래도 겹치면 해제 안내가
    ///   캔버스 밖으로 밀리지 않도록 여기서 자른다 — 남는 셋은 모두 다이빙을 막는 critical이다.
    static let maxAlertsInLastVariant = 3
    /// 라벨 열 — es 'PROFUNDIDAD'(10pt heavy ≈ 75pt)가 값과 4pt 떨어져 들어가는 폭.
    static let labelColumnWidth: CGFloat = 80
    static var valueColumnWidth: CGFloat { contentWidth - labelColumnWidth }        // 105
    static let glyphSlot: CGFloat = 16         // 이상·크라운 줄의 글리프 칸(글리프 + 간격)
    static var glyphTextWidth: CGFloat { contentWidth - glyphSlot }                 // 169

    static let titleSize: CGFloat = 17
    static let labelSize: CGFloat = 10
    static let valueSize: CGFloat = 14
    /// 값이 값 열에 들어가지 않으면 한 단계(fr 모드 이름 'Plongée bouteille') — 조용한 축소가 아니다.
    static let valueSizeReduced: CGFloat = 12
    static let alertSize: CGFloat = 11
    static let actionSize: CGFloat = 12
    static let hintSize: CGFloat = 11
    static let countdownLabelSize: CGFloat = 9
    static let countdownValueSize: CGFloat = 11
    static let autoStartSize: CGFloat = 11
    static let cancelSize: CGFloat = 13
    static let tickHeight: CGFloat = 12

    /// 판 — 들어가지 않으면 점검표의 **뒤쪽 행부터** 접는다(오너 결정 §1.9의 우선순위 Mode → Gas → GF → Sensor → 주요 설정).
    ///   앞의 세 판은 모두 전체판의 접두다: 축약은 Mode·Gas·GF, 최소는 Mode·Gas(가스는 최소판에서도 남는다).
    ///   시작·해제 안내는 어느 판에서도 남는다. `alertsOnly`와 `alertsCapped`는 이상이 여럿 겹친 극단(대부분은 Ready 진입
    ///   자체를 막는 조건이다)에서 점검표를 통째로 접는 뒤쪽 후보다 — `alertsOnly`는 이상을 모두 그리고, 그것도 넘칠 때만
    ///   마지막 후보 `alertsCapped`가 위험도 순 앞의 셋으로 자른다(이상을 자르는 것은 점검표 행을 모두 접은 뒤다).
    enum Variant: CaseIterable {
        case full, compact, minimal, alertsOnly, alertsCapped
        var rows: [Row] {
            switch self {
            case .full:         return [.mode, .gas, .gf, .depth, .water]
            case .compact:      return [.mode, .gas, .gf]
            case .minimal:      return [.mode, .gas]
            case .alertsOnly:   return []
            case .alertsCapped: return []
            }
        }
        /// 자동 해제 카운트다운 줄 — 최소판부터 접는다(해제는 계속 일어나고, 시작·해제 방법이 더 급하다).
        var showsCountdown: Bool { self == .full || self == .compact }
    }

    /// 판이 그리는 이상 — 마지막 후보(alertsCapped)만 위험도 순 앞의 `maxAlertsInLastVariant`개로 자른다.
    static func shownAnomalies(_ all: [ReadyPreDiveAnomaly], variant: Variant) -> [ReadyPreDiveAnomaly] {
        variant == .alertsCapped ? Array(all.prefix(maxAlertsInLastVariant)) : all
    }

    /// 값의 글자 크기 — 값 열(105pt)에 들어가면 14pt, 아니면 한 단계(12pt). 워치 런타임 글꼴로 잰다.
    static func valueSize(for text: String, unitWidth: CGFloat = 0) -> CGFloat {
        let font = UIFont.monospacedDigitSystemFont(ofSize: valueSize, weight: .semibold)
        let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + unitWidth
        return w <= valueColumnWidth ? valueSize : valueSizeReduced
    }
    enum Row { case mode, gas, gf, depth, water }

    // MARK: 세로 합 — 뷰와 같은 구조의 식(테스트가 워치 글꼴의 줄 높이·줄 수로 채운다)

    static func lineHeight(_ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        ceil(UIFont.systemFont(ofSize: size, weight: weight).lineHeight)
    }
    static var titleHeight: CGFloat { lineHeight(titleSize, .semibold) }
    static var rowHeight: CGFloat { max(lineHeight(labelSize, .heavy), lineHeight(valueSize, .semibold)) }
    static var cancelButtonHeight: CGFloat { lineHeight(cancelSize, .bold) + 12 }
    static var countdownHeight: CGFloat { max(lineHeight(countdownLabelSize, .heavy), lineHeight(countdownValueSize, .semibold)) }
    static var autoStartHeight: CGFloat { tickHeight + 3 + lineHeight(autoStartSize, .heavy) }

    /// `VStack(spacing: blockSpacing) { 제목; 규칙선 블록(점검표); [이상들]; 시작 블록; [카운트다운] }` 과 같은 식.
    ///   - alertLines: 이상 하나당 줄 수, actionLines/hintLines: 시작 안내·크라운 안내 줄 수(자동 시작 중이면 무시).
    static func contentHeight(variant: Variant, alertLines: [Int], actionLines: Int, hintLines: Int?,
                              cancelButton: Bool, autoStart: Bool) -> CGFloat {
        var blocks: [CGFloat] = []
        blocks.append(titleHeight)
        let rows = CGFloat(variant.rows.count)
        if rows > 0 {
            blocks.append(ruleGap * 2 + 0.7 * 2 + rows * rowHeight + max(0, rows - 1) * rowSpacing)
        }
        if !alertLines.isEmpty {
            let alertLine = lineHeight(alertSize, .semibold)
            blocks.append(alertLines.reduce(0) { $0 + CGFloat($1) * alertLine } + CGFloat(alertLines.count - 1) * 3)
        }
        if autoStart {
            blocks.append(autoStartHeight)
        } else {
            var start = CGFloat(actionLines) * lineHeight(actionSize, .semibold)
            if let hintLines { start += 3 + CGFloat(hintLines) * lineHeight(hintSize, .medium) }
            blocks.append(start)
        }
        if cancelButton { blocks.append(cancelButtonHeight) }
        if variant.showsCountdown { blocks.append(countdownHeight) }
        return blocks.reduce(0, +) + blockSpacing * CGFloat(blocks.count - 1)
    }
}

// MARK: - 화면

struct DatumReadyOverlay: View {
    let model: DatumReadyModel
    let onCancel: () -> Void
    /// 판을 놓는 높이 — 물리 화면(DatumReadyLayout.currentScreenHeight). 테스트·미리보기만 바꾼다.
    var screenHeight: CGFloat = DatumReadyLayout.currentScreenHeight

    private typealias L = DatumReadyLayout

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(.full)
            content(.compact)
            content(.minimal)
            content(.alertsOnly)
            content(.alertsCapped)
        }
        .frame(width: L.contentWidth, alignment: .topLeading)
        .padding(.horizontal, L.horizontalPadding)
        .padding(.top, L.topInset)
        .padding(.bottom, L.bottomInset)
        // 2.2 리뷰: 판의 높이는 물리 화면 높이다 — 오버레이 틀이 화면보다 길어도(DiveMainView 실오버레이, 울트라 3에서 약 5.5pt) 바닥 블록이
        //   화면 아래끝 위 bottomInset + bottomCornerLift에 서고, ViewThatFits는 화면에 들어가는 판만 고른다. 위에 붙인다(두 호스트 모두
        //   틀의 위끝이 화면 위끝이다 — 캡처로 확인).
        .frame(height: screenHeight, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 캔버스(251pt)에 직접 놓는다 — 안전 영역 높이가 기기마다 달라 예산을 잴 수 없다(종전 오버레이와 같은 결정).
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
    }

    private func content(_ variant: L.Variant) -> some View {
        VStack(alignment: .leading, spacing: L.blockSpacing) {
            Text("READY")
                .font(.system(size: L.titleSize, weight: .semibold))
                .foregroundColor(DatumWatchPalette.accent)
                .kerning(0.6)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)

            if !variant.rows.isEmpty {
                checklist(variant.rows)
            }

            if !model.anomalies.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(L.shownAnomalies(model.anomalies, variant: variant).enumerated()), id: \.offset) { _, anomaly in
                        alertRow(anomaly)
                    }
                }
            }

            // 2.2 (오너 추가 결정 5, 2026-09-28 — '하단 여백'): 시작 블록부터 아래(시작 안내 · 취소 · 자동 해제)는 캔버스 바닥에 붙는다.
            //   첫 재도안은 판 전체를 위에 붙여 정상 상태에서 아래 약 40pt가 비었다(종전 Ready는 화면 전체를 쓰고 취소가 바닥에 있다).
            //   남는 높이는 점검표·이상과 시작 블록 사이로 간다 — 높이의 **이상값**은 그대로라(유연한 프레임의 이상 높이 = 내용)
            //   ViewThatFits가 고르는 판도, contentHeight 식도 바뀌지 않는다. 순서(점검표 → 이상 → Start)도 그대로다.
            //   바닥에 붙이되 디스플레이 둥근 모서리는 비킨다(bottomCornerLift): 블록 아래 Spacer가 남는 높이 중 최대 16pt를 가져간다.
            //   바깥 VStack(spacing: 0)이라 블록 사이 간격이 하나 더 생기지 않고, 블록 자체는 늘어나지 않아(글자 모두 세로 고정)
            //   Spacer만 남는 높이를 받는다 — 남는 높이가 16pt보다 작으면 그만큼만(첫 재도안처럼 위에 붙은 자리).
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: L.blockSpacing) {
                    startBlock

                    if model.showsCancelButton {
                        // 탭할 수 있는 유일한 표면 — 플래터(P04). 동작은 종전 그대로 cancelReadyMode.
                        Button(action: onCancel) {
                            Text("button.cancel".localized)
                                .font(.system(size: L.cancelSize, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 20)
                                .padding(.vertical, 6)
                                .background(DatumWatchPalette.platter)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if variant.showsCountdown {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("ready.auto_cancel".localized)
                                .font(.system(size: L.countdownLabelSize, weight: .heavy))
                                .lineLimit(1)
                                .fixedSize()
                            Text(model.countdownText)
                                .font(.system(size: L.countdownValueSize, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .fixedSize()
                        }
                        // 1분 미만이면 주의색 — 곧 자동 해제된다(상태 술어, 종전 오버레이와 같은 문턱).
                        .foregroundColor(model.remainingSeconds < 60 ? DatumWatchPalette.caution : DatumWatchPalette.unit)
                        .accessibilityElement(children: .combine)
                    }
                }
                Spacer(minLength: 0)
                    .frame(maxHeight: L.bottomCornerLift)
            }
            .frame(maxHeight: .infinity, alignment: .bottomLeading)
        }
        // 세로 fixedSize는 두지 않는다 — 두면 판이 이상 높이로 굳어 아래 블록이 바닥으로 내려가지 못한다. 여러 줄 글자는 각자
        //   `.fixedSize(horizontal: false, vertical: true)`라 줄지 않고, ViewThatFits는 이상 높이가 들어가는 판만 고른다.
    }

    // MARK: 점검표 — Mode → Gas → GF → Sensor(DEPTH, 실시간) → 주요 설정(WATER)

    private func checklist(_ rows: [L.Row]) -> some View {
        VStack(alignment: .leading, spacing: L.ruleGap) {
            rule
            VStack(alignment: .leading, spacing: L.rowSpacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    checkRow(row)
                }
            }
            rule
        }
    }

    @ViewBuilder
    private func checkRow(_ row: L.Row) -> some View {
        switch row {
        case .mode:  tableRow(label: "ready.check.mode".localized, value: model.modeText, color: .white)
        case .gas:   tableRow(label: "label.gas".localized, value: model.gasText, color: DatumWatchPalette.gas)
        case .gf:    tableRow(label: "GF", value: model.gfText, color: .white)
        case .depth: tableRow(label: "label.depth".localized, value: model.depthText, color: .white, unit: model.depthUnit)
        case .water: tableRow(label: "ready.check.water".localized, value: model.waterText, color: .white)
        }
    }

    private func tableRow(label: String, value: String, color: Color, unit: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(.system(size: L.labelSize, weight: .heavy))
                .foregroundColor(DatumWatchPalette.label)
                .lineLimit(1)
                .fixedSize()
                .frame(width: L.labelColumnWidth, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: L.valueSize(for: value), weight: .semibold))
                    .foregroundColor(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                if let unit {
                    Text(unit)
                        .font(.system(size: L.labelSize, weight: .semibold))
                        .foregroundColor(DatumWatchPalette.unit)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var rule: some View {
        Rectangle().fill(DatumWatchPalette.rule).frame(height: 0.7)
    }

    // MARK: 이상 — Start보다 먼저, 글리프 + 글자 + 상태색

    private func alertRow(_ anomaly: ReadyPreDiveAnomaly) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Image(systemName: anomaly.symbol)
                .font(.system(size: L.alertSize - 1, weight: .bold))
                .frame(width: L.glyphSlot, alignment: .leading)
            Text(anomaly.text)
                .font(.system(size: L.alertSize, weight: .semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(anomaly.severity.color)
        .accessibilityElement(children: .combine)
    }

    // MARK: 시작

    @ViewBuilder
    private var startBlock: some View {
        if model.autoStartInProgress {
            // 깊이 자동 시작 진행률 — 두 안내 **대신**(종전과 같다). 채움은 액센트(초록 금지 — 완료 상태가 아니다).
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    ForEach(0..<max(1, model.autoStartRequired), id: \.self) { i in
                        Capsule()
                            .fill(i < model.autoStartSeconds ? DatumWatchPalette.accent : DatumWatchPalette.rule)
                            .frame(width: 2.4, height: L.tickHeight)
                    }
                }
                Text(String(format: "ready.auto_start_fmt".localized, model.autoStartSeconds, model.autoStartRequired))
                    .font(.system(size: L.autoStartSize, weight: .heavy))
                    .foregroundColor(DatumWatchPalette.accent)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                // 주요 행동 — 액센트(§1.1: 액센트는 주요 행동에).
                Text("ready.action_button_hint".localized)
                    .font(.system(size: L.actionSize, weight: .semibold))
                    .foregroundColor(DatumWatchPalette.accent)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if model.showsCrownHint {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: L.hintSize - 1, weight: .bold))
                            .frame(width: L.glyphSlot, alignment: .leading)
                        Text("ready.crown_unlock_hint".localized)
                            .font(.system(size: L.hintSize, weight: .medium))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(DatumWatchPalette.unit)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
