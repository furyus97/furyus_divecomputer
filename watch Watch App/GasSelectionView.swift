//
//  GasSelectionView.swift
//  DiveComputer
//
//  가스 선택 (공기 / 나이트록스) — 탱크 설정
//

import SwiftUI

#if os(watchOS)

struct GasSelectionView: View {
    @ObservedObject private var settingsManager = WatchSettingsManager.shared
    @State private var o2Percent: Double = 32

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // ── 가스 타입 선택 (탭 버튼) ──
                VStack(spacing: 6) {
                    Text("gas.type".localized)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 16) {
                        gasTypeButton(.air)
                        gasTypeButton(.nitrox)
                    }
                }

                // ── 나이트록스 O2% 설정 (Digital Crown) ──
                if settingsManager.tankConfig.tankType == .nitrox {
                    VStack(spacing: 8) {
                        // EAN 표시 + O2%
                        Text("EAN\(settingsManager.tankConfig.oxygenPercent)")
                            .font(.system(size: 28, weight: .black, design: .monospaced))
                            .foregroundColor(DiveColors.figmaCyan)
                            .monospacedDigit()

                        Text("O₂ \(settingsManager.tankConfig.oxygenPercent)%")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)

                        // Digital Crown 슬라이더
                        Slider(value: $o2Percent, in: 22...40, step: 1) {
                            Text("O2%")
                        }
                        .tint(DiveColors.figmaCyan)
                        .onChange(of: o2Percent) { _, newValue in
                            settingsManager.tankConfig.oxygenPercent = Int(newValue)
                        }

                        // +/- 버튼 (터치로도 조절 가능)
                        HStack(spacing: 16) {
                            Button {
                                adjustO2(-1)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundColor(DiveColors.figmaCyan)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Text("\(settingsManager.tankConfig.oxygenPercent)%")
                                .font(DiveTypography.Watch.secondaryValue)
                                .foregroundColor(.white)
                                .monospacedDigit()
                                .frame(width: 50)

                            Button {
                                adjustO2(1)
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundColor(DiveColors.figmaCyan)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        // MOD 표시
                        HStack(spacing: 4) {
                            Text("MOD")
                                .font(DiveTypography.Watch.label)
                                .foregroundColor(DiveColors.v5LabelGray)
                            // v2.0 (2026-09, 전체 감사): MOD는 **넘으면 안 되는 상한**이라 nearest 반올림이
                            //   비보수적이다(예: 33.7 m → "34 m"로 실제보다 깊게 적힌다). 내림으로 바꾸고,
                            //   아이폰과 같은 포맷 경로(UnitConversion.formatDepth)를 쓴다 —
                            //   종전에는 아이폰이 미터 1자리, 워치가 정수라 같은 탱크에 다른 숫자를 적었다.
                            //   (워치 UnitConversion에 formatDepth가 없어 같은 경로를 쓸 수 없던 것이
                            //    구조적 원인이었고, 이번에 그 함수를 워치에도 추가했다.)
                            Text(UnitConversion.formatDepth(floorToDisplayStep(calculateMOD()),
                                                            unit: settingsManager.settings.depthUnit))
                                .font(.system(size: 14, weight: .black, design: .monospaced))
                                .foregroundColor(DiveColors.figmaOrange)
                                .monospacedDigit()
                            // v2.0 (감사): %.2f는 C 로케일 고정 — 독일어·프랑스어에서 iPhone은 "1,40",
                            //   워치만 "1.40"으로 같은 안전 파라미터를 다르게 적었다.
                            Text("(PPO₂ \(UnitConversion.decimal(settingsManager.settings.ppO2Dive, fractionDigits: 2)))")
                                .font(DiveTypography.Watch.caption)
                                .foregroundColor(DiveColors.v5LabelGray)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 4)
                }

                // ── 현재 가스 요약 ──
                VStack(spacing: 4) {
                    Rectangle()
                        .fill(Color(white: 0.15))
                        .frame(height: 1)
                        .padding(.horizontal, 8)

                    HStack(spacing: 6) {
                        Image(systemName: "aqi.medium")
                            .foregroundColor(DiveColors.figmaCyan)
                            .font(.system(size: 12))

                        Text(gasDisplayName)
                            .font(DiveTypography.Watch.unit)
                            .foregroundColor(.white)

                        Spacer()

                        Text("N₂ \(100 - settingsManager.tankConfig.oxygenPercent)%")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(DiveColors.v5LabelGray)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 8)
        }
        .navigationTitle("gas.selection_title".localized)
        .onAppear {
            o2Percent = Double(settingsManager.tankConfig.oxygenPercent)
        }
    }

    // MARK: - Gas Type Button

    private func gasTypeButton(_ type: TankConfig.TankType) -> some View {
        let isSelected = settingsManager.tankConfig.tankType == type
        return Button {
            selectGasType(type)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: type == .air ? "wind" : "atom")
                    .font(.system(size: 16))
                Text(type.localizedName)
                    .font(.system(size: 11, weight: .bold))
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundColor(isSelected ? .black : .white)
            .background(isSelected ? DiveColors.figmaCyan : Color(white: 0.15))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func selectGasType(_ type: TankConfig.TankType) {
        settingsManager.tankConfig.tankType = type
        if type == .air {
            settingsManager.tankConfig.oxygenPercent = 21
            o2Percent = 21
        } else if settingsManager.tankConfig.oxygenPercent <= 21 {
            settingsManager.tankConfig.oxygenPercent = 32
            o2Percent = 32
        } else {
            o2Percent = Double(settingsManager.tankConfig.oxygenPercent)
        }
    }

    private func adjustO2(_ delta: Int) {
        let newValue = max(22, min(40, settingsManager.tankConfig.oxygenPercent + delta))
        settingsManager.tankConfig.oxygenPercent = newValue
        o2Percent = Double(newValue)
    }

    private func calculateMOD() -> Double {
        let fo2 = Double(settingsManager.tankConfig.oxygenPercent) / 100.0
        guard fo2 > 0 else { return 0 }
        return GasPhysics.maxOperatingDepth(fO2: fo2, ppO2Max: settingsManager.settings.ppO2Dive)
    }

    /// v2.0 (감사): 표시 단위의 최소 눈금으로 **내림**한다 — MOD는 상한이므로 올림은 비보수적이다.
    ///   미터는 0.1 m, 피트는 1 ft 단위(아이폰 표기 자릿수와 동일).
    private func floorToDisplayStep(_ meters: Double) -> Double {
        if settingsManager.settings.depthUnit == .feet {
            let ft = UnitConversion.depthInFeet(fromMeters: meters)
            return UnitConversion.depthInMeters(fromFeet: ft.rounded(.down))
        }
        return (meters * 10).rounded(.down) / 10
    }

    private func displayMOD() -> Double {
        let mod = calculateMOD()
        if settingsManager.settings.depthUnit == .feet {
            return UnitConversion.depthInFeet(fromMeters: mod)
        }
        return mod
    }

    private var depthUnitLabel: String {
        settingsManager.settings.depthUnit == .meters ? "m" : "ft"
    }

    private var gasDisplayName: String {
        if settingsManager.tankConfig.tankType == .air {
            return String(format: "%@ (O₂ 21%%)", "gas.normal_air".localized)
        } else {
            return "EAN\(settingsManager.tankConfig.oxygenPercent)"
        }
    }
}

#Preview {
    NavigationStack {
        GasSelectionView()
    }
}

#endif
