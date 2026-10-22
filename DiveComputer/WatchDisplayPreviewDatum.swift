//
//  WatchDisplayPreviewDatum.swift
//  DiveComputer
//
//  2.3 Datum (오너 결정 2026-09-27 §1.6): '다이빙 디스플레이' 설정 미리보기의 클래식 히어로 — 워치 DatumClassicScreen과
//  같은 기하(205×251pt 캔버스, 확대 없음)·같은 색 역할(라벨 보드 블루 · 값 흰색 · 단위 회색 · 심박 마젠타)로 다시 그린다.
//  `DatumClassicGate.isOn`(→ `UIRenewal.datumClassic`)이 켜져 있을 때만 쓰인다(꺼져 있으면 종전 ClassicHeroPreview).
//
//  · 테마·액센트·수심 색은 읽지 않는다 — 워치 Datum 클래식도 읽지 않는다(테마 선택 은퇴).
//  · **MAX 링은 종전 그대로다(2.2 오너 추가 결정 5, 2026-09-28).** 종전 클래식 미리보기와 같은 ClassicRingPreview를 같은 크기(68pt)·
//    같은 자리(캔버스 오른쪽 끝에서 4pt, 종전 90pt 수심 구역의 가운데)에 그린다 — 링 색은 사용자 설정(model.ringColor), 표시 항목은
//    model.ring. 아래 줄은 페이지 점 바로 위까지(69pt 밴드, 점 y 241..246, 칸 내용은 밴드 세로 가운데) — 워치와 같은 기하.
//  · 칸의 라벨 코드·단위는 종전 미리보기 모델(WatchDisplayPreviewModel — 워치 labelFor/unitFor 표와 대조된다) 그대로.
//  · 기하 상수는 워치 DatumClassicLayout의 사본이다(교차 타깃 규약상 공유 파일이 없다) —
//    DatumWatchLaneContractTests가 두 소스의 숫자를 대조한다.
//  · 글꼴은 아이폰 시스템 글꼴(SF Pro)이라 워치(SF Compact)보다 조금 넓다 — 미리보기에서만 값이 한 단계 작아질 수 있다(보수 방향).
//

#if os(iOS)
import SwiftUI
import UIKit

/// 워치 `DatumClassicLayout`과 같은 숫자(대조 테스트로 고정).
enum DatumClassicPreviewLayout {
    static let canvasWidth: CGFloat = 205
    static let horizontalPadding: CGFloat = 8
    static let topInset: CGFloat = 16
    static let headerHeight: CGFloat = 16
    static let depthBandHeight: CGFloat = 88
    static let ruleBand: CGFloat = 3
    static let instrumentBandHeight: CGFloat = 42
    static let pageBandHeight: CGFloat = 69
    static let pageRuleInset: CGFloat = 3
    static let dotsTopGap: CGFloat = 4
    static let dotSize: CGFloat = 5
    static let headerMaxX: CGFloat = 142
    static let headerIconSlot: CGFloat = 15
    static let split: CGFloat = 120
    static let columnGap: CGFloat = 3
    static let cellInset: CGFloat = 6
    static let ringDiameter: CGFloat = 68
    static let ringTrailingInset: CGFloat = 4
    static let legacyDepthSectionHeight: CGFloat = 90

    static let titleSize: CGFloat = 13
    static let labelSize: CGFloat = 11
    static let unitSize: CGFloat = 9
    static let depthValueSize: CGFloat = 60
    static let instrumentValueSize: CGFloat = 22
    static let pageValueSize: CGFloat = 20
    static let reducedValueSize: CGFloat = 16

    static var contentWidth: CGFloat { canvasWidth - horizontalPadding * 2 }
    static var headerWidth: CGFloat { headerMaxX - horizontalPadding }
    static var depthColumnWidth: CGFloat { split - columnGap }
    static var pageCellWidth: CGFloat { contentWidth / 3 }
    static var depthBandTop: CGFloat { topInset + headerHeight }
    static var instrumentBandTop: CGFloat { depthBandTop + depthBandHeight + ruleBand }
    static var pageBandTop: CGFloat { instrumentBandTop + instrumentBandHeight + ruleBand }
    static var dotsTop: CGFloat { pageBandTop + pageBandHeight + dotsTopGap }
    static var pageRuleHeight: CGFloat { pageBandHeight - pageRuleInset * 2 }
    static var ringMinX: CGFloat { canvasWidth - ringTrailingInset - ringDiameter }
    static var ringMinY: CGFloat { depthBandTop + (legacyDepthSectionHeight - ringDiameter) / 2 }
}

/// Datum 팔레트의 아이폰 사본(워치 DatumWatchPalette · DiveColors.v5Reference*와 같은 값).
enum DatumPreviewPalette {
    static let label = PreviewPalette.v5Blue                                          // #4BA3EC
    static let unit = PreviewPalette.v5LabelGray                                      // #9AA0A6
    static let rule = PreviewPalette.v5Rule                                           // 흰색 16 %
    static let ndl = PreviewPalette.v5Green                                           // #94C868 (보드 NDL 정상)
    static let heart = Color(red: 0xF0 / 255.0, green: 0x7F / 255.0, blue: 0xC0 / 255.0)   // #F07FC0
}

struct DatumClassicHeroPreview: View {
    let model: WatchDisplayPreviewModel
    private typealias L = DatumClassicPreviewLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            header
                .frame(width: L.headerWidth, height: L.headerHeight, alignment: .leading)
                .offset(x: L.horizontalPadding, y: L.topInset)
            depthBand
                .frame(width: L.contentWidth, height: L.depthBandHeight, alignment: .topLeading)
                .offset(x: L.horizontalPadding, y: L.depthBandTop)
            ClassicRingPreview(model: model)
                .frame(width: L.ringDiameter, height: L.ringDiameter)
                .offset(x: L.ringMinX, y: L.ringMinY)
            hairline(y: L.instrumentBandTop - L.ruleBand / 2)
            instrumentBand
                .frame(width: L.contentWidth, height: L.instrumentBandHeight, alignment: .topLeading)
                .offset(x: L.horizontalPadding, y: L.instrumentBandTop)
            hairline(y: L.pageBandTop - L.ruleBand / 2)
            cardsBand
                .frame(width: L.contentWidth, height: L.pageBandHeight, alignment: .leading)
                .offset(x: L.horizontalPadding, y: L.pageBandTop)
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(i == 0 ? Color.white : Color.white.opacity(0.25))
                        .frame(width: i == 0 ? L.dotSize : L.dotSize - 1, height: i == 0 ? L.dotSize : L.dotSize - 1)
                }
            }
            .frame(width: L.canvasWidth, height: L.dotSize)
            .offset(y: L.dotsTop)
        }
        .frame(width: L.canvasWidth, height: 251, alignment: .topLeading)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(showsTitle: true)
            headerRow(showsTitle: false)
        }
    }

    private func headerRow(showsTitle: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "water.waves")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(DatumPreviewPalette.label)
                .frame(width: L.headerIconSlot, alignment: .leading)
            if showsTitle {
                Text("dive_mode.scuba".localized)
                    .font(.system(size: L.titleSize, weight: .semibold))
                    .foregroundColor(DatumPreviewPalette.label)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(spacing: 2) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(DatumPreviewPalette.heart)
                Text("\(WatchDisplayPreviewModel.sampleHeartRate)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.leading, 2)
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var depthBand: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    label("display.preview.depth".localized)
                    Text(model.depthUnitSymbol)
                        .font(.system(size: L.unitSize, weight: .bold))
                        .foregroundColor(DatumPreviewPalette.unit)
                }
                Text(model.depthText)
                    .font(.system(size: L.depthValueSize, weight: .semibold))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)   // 미리보기 전용(SF Pro가 워치 SF Compact보다 넓다) — 워치는 한 단계 내림으로 맞춘다
            }
            .frame(width: L.depthColumnWidth, alignment: .topLeading)
        }
    }

    private var instrumentBand: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                label("display.preview.ascent_rate".localized)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: (L.instrumentValueSize * 0.6).rounded(), weight: .bold))
                        .foregroundColor(DatumPreviewPalette.unit)
                    Text(UnitConversion.decimal(0, fractionDigits: 1))
                        .font(.system(size: L.instrumentValueSize, weight: .semibold))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    unit(model.ascentUnit)
                }
            }
            .padding(.horizontal, L.cellInset)
            .frame(width: L.split, alignment: .topLeading)
            rule(height: L.instrumentBandHeight - 6, top: 3)
            VStack(alignment: .leading, spacing: 0) {
                label("display.preview.ndl".localized)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(model.ndl)")
                        .font(.system(size: L.instrumentValueSize, weight: .semibold))
                        .foregroundColor(DatumPreviewPalette.ndl)
                        .monospacedDigit()
                    unit("min")
                }
            }
            .padding(.horizontal, L.cellInset)
            .frame(width: L.contentWidth - L.split - 0.7, alignment: .topLeading)
        }
    }

    private var cardsBand: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(model.cards.prefix(3).enumerated()), id: \.offset) { index, card in
                if index > 0 { rule(height: L.pageRuleHeight, top: 0) }
                cell(card, base: L.pageValueSize)
                    .frame(width: L.pageCellWidth - (index > 0 ? 0.7 : 0), alignment: .leading)
            }
        }
    }

    /// 한 칸 — 라벨 코드는 워치 labelFor 표(모델), 값은 흰색, 단위는 회색. 심박 라벨만 심박 잉크.
    private func cell(_ card: WatchDisplayPreviewModel.Card, base: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(card.label)
                .font(.system(size: L.labelSize, weight: .heavy))
                .foregroundColor(card.field == .heartRate ? DatumPreviewPalette.heart : DatumPreviewPalette.label)
                .lineLimit(1)
                .fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(card.value)
                    .font(.system(size: card.value.count >= 6 ? L.reducedValueSize : base, weight: .regular))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                if let u = card.unit { unit(u) }
            }
        }
        .padding(.leading, L.cellInset)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: L.labelSize, weight: .heavy))
            .foregroundColor(DatumPreviewPalette.label)
            .lineLimit(1)
            .fixedSize()
    }

    private func unit(_ text: String) -> some View {
        Text(text)
            .font(.system(size: L.unitSize, weight: .semibold))
            .foregroundColor(DatumPreviewPalette.unit)
            .lineLimit(1)
            .fixedSize()
    }

    private func rule(height: CGFloat, top: CGFloat) -> some View {
        Rectangle().fill(DatumPreviewPalette.rule).frame(width: 0.7, height: height).padding(.top, top)
    }

    private func hairline(y: CGFloat) -> some View {
        Rectangle().fill(DatumPreviewPalette.rule)
            .frame(width: L.contentWidth, height: 0.7)
            .offset(x: L.horizontalPadding, y: y)
    }
}
#endif
