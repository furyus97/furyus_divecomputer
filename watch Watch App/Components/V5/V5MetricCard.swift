//
//  V5MetricCard.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 새 시안 — 라벨 + 큰 숫자 + 단위 카드.
//  NDL, TTS, STOP AT, ASC RATE, TEMP, GAS 공용.
//

import SwiftUI

#if os(watchOS)

struct V5MetricCard: View {
    /// 좌측 상단 라벨 (예: "NDL", "TTS")
    let label: String
    /// 우측 상단 단위 (예: "min", "m/s")
    let unit: String?
    /// 중앙 값 텍스트 (예: "18", "0.6")
    let value: String
    /// 값 색상 (Day Mode: accent, Night Mode: red)
    let valueColor: Color
    /// 우측 화살표(증가/감소) 아이콘 SF Symbol — 선택
    let trailingSymbol: String?

    init(
        label: String,
        unit: String? = nil,
        value: String,
        valueColor: Color,
        trailingSymbol: String? = nil
    ) {
        self.label = label
        self.unit = unit
        self.value = value
        self.valueColor = valueColor
        self.trailingSymbol = trailingSymbol
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 상단 라벨 + 단위
            HStack(spacing: 4) {
                Text(label)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(DiveColors.v5LabelGray)
                    .kerning(0.5)
                Spacer(minLength: 0)
                if let unit {
                    Text(unit)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(DiveColors.v5LabelGray)
                }
            }

            // 값 + 화살표
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(DiveTypography.Watch.primaryValue)
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let sym = trailingSymbol {
                    Image(systemName: sym)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(valueColor)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DiveSpacing.v5CardPadding)
        .padding(.vertical, DiveSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("4 cards grid") {
    let blue = DiveColors.v5AccentBlue
    let green = DiveColors.v5AccentGreen
    return VStack(spacing: 4) {
        HStack(spacing: 4) {
            V5MetricCard(label: "NDL", unit: "min", value: "18", valueColor: green)
            V5MetricCard(label: "TTS", unit: "min", value: "32", valueColor: blue, trailingSymbol: "arrow.up")
        }
        HStack(spacing: 4) {
            V5MetricCard(label: "STOP AT", value: "15m / 2:00", valueColor: .white)
            V5MetricCard(label: "ASC RATE", unit: "m/s", value: "0.6", valueColor: blue, trailingSymbol: "arrow.up")
        }
    }
    .padding(8)
    .frame(width: 198, height: 130)
    .background(Color.black)
}

#endif
