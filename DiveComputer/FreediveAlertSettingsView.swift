//
//  FreediveAlertSettingsView.swift
//  DiveComputer
//
//  2.2 (2026-09) 프리다이빙 정보 알림 설정 — 다이브 모드 설정의 프리다이빙 영역에 한 섹션으로 붙는다.
//
//  알림 세 가지(수심 간격 · 잠수 시간 간격 · 휴식 시간)는 **전부 기본 OFF**이고 워치에서 진동 + 짧은 배너로만
//  알린다. 판정은 워치 `FreediveAlertPolicy`가 하고, 여기서는 값을 고르고 저장(→ WatchConnectivity 설정 동기화)만 한다.
//  워치는 세션을 시작할 때 설정을 고정하므로, 세션 도중 바꾼 값은 다음 세션부터 적용된다(엔진 sessionActive 잠금).
//
//  단위: 수심 간격은 미터로 저장하고, 스테퍼는 **표시 단위 격자**로 움직인다(미터 1 m, 피트 5 ft). 저장값이
//  격자 밖(예: 10 m = 32.8 ft)이어도 한 번 누르면 격자로 스냅한다 — 피트 사용자가 30·35·40 ft 같은 둥근 값에
//  닿을 수 있어야 한다(CLAUDE.md 단위 규칙, 워치 WatchAlarmSettingsView와 같은 방식).
//

import SwiftUI

// MARK: - 순수 스테퍼 규칙

enum FreediveAlertStepping {
    static let depthRangeMeters: ClosedRange<Double> = 3...50
    static let depthRangeFeet: ClosedRange<Double> = 10...160
    static let depthStepMeters: Double = 1
    static let depthStepFeet: Double = 5

    static let timeRange: ClosedRange<Int> = 15...600
    static let timeStep = 15
    static let restRange: ClosedRange<Int> = 30...900
    static let restStep = 15

    private static let epsilon = 1e-6

    /// 수심 간격 한 칸 이동 — 표시 단위 격자로 스냅한 뒤 한 칸, 범위로 자르고, 미터로 돌려준다.
    static func steppedDepthInterval(currentMeters: Double, unit: DepthUnit, up: Bool) -> Double {
        let step = unit == .feet ? depthStepFeet : depthStepMeters
        let range = unit == .feet ? depthRangeFeet : depthRangeMeters
        let current = currentMeters.isFinite ? currentMeters : 10
        let display = unit == .feet ? UnitConversion.depthInFeet(fromMeters: current) : current
        let next = up ? ((display / step + epsilon).rounded(.down) + 1) * step
                      : ((display / step - epsilon).rounded(.up) - 1) * step
        let clamped = min(max(next, range.lowerBound), range.upperBound)
        return unit == .feet ? UnitConversion.depthInMeters(fromFeet: clamped) : clamped
    }

    /// 이 방향으로 더 갈 수 있는가 — 범위 끝이면 스테퍼의 그 버튼에 nil을 넘겨 끈다(Stepper(onIncrement:onDecrement:)는
    ///   nil 클로저의 버튼을 비활성으로 그린다). 2.2 첫 판은 이 값을 클로저 안의 guard로만 써서, 끝에서도 버튼이 살아 있고
    ///   눌러도 아무 일이 없었다(리뷰).
    static func canStepDepth(currentMeters: Double, unit: DepthUnit, up: Bool) -> Bool {
        let range = unit == .feet ? depthRangeFeet : depthRangeMeters
        let display = unit == .feet ? UnitConversion.depthInFeet(fromMeters: currentMeters) : currentMeters
        return up ? display < range.upperBound - epsilon : display > range.lowerBound + epsilon
    }

    /// 초 단위 값 한 칸 이동 — 격자로 스냅, 범위로 자름.
    static func steppedSeconds(current: Int, step: Int, range: ClosedRange<Int>, up: Bool) -> Int {
        let snappedDown = (current / step) * step
        let next: Int
        if up {
            next = snappedDown + step
        } else {
            next = (current % step == 0) ? current - step : snappedDown
        }
        return min(max(next, range.lowerBound), range.upperBound)
    }

    /// 초 단위 값이 이 방향으로 더 갈 수 있는가(범위 끝이면 버튼을 끈다).
    static func canStepSeconds(current: Int, range: ClosedRange<Int>, up: Bool) -> Bool {
        up ? current < range.upperBound : current > range.lowerBound
    }

    /// m:ss
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 간격 표시 — 정수(10 m / 35 ft). 저장은 미터, 단위는 사용자 설정.
    static func depthIntervalText(_ meters: Double, unit: DepthUnit) -> String {
        UnitConversion.formatDepth(meters, unit: unit, fractionDigits: 0)
    }
}

// MARK: - 섹션

struct FreediveAlertSettingsSection: View {
    @ObservedObject var vm: iPhoneDiveViewModel

    var body: some View {
        let s = vm.settings.freediveSettings
        let unit = vm.settings.depthUnit
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            // (1) 수심 간격 — 수심 종목만(워치도 수심 종목에서만 판정한다).
            if vm.settings.freediveDiscipline == .depth {
                Toggle(isOn: binding(\.enableDepthIntervalAlert)) {
                    Text("freedive.alerts.depth".localized).font(DiveTypography.Phone.body)
                }
                if s.enableDepthIntervalAlert {
                    Stepper(
                        onIncrement: FreediveAlertStepping.canStepDepth(currentMeters: s.depthIntervalMeters, unit: unit, up: true)
                            ? { update(\.depthIntervalMeters,
                                       FreediveAlertStepping.steppedDepthInterval(currentMeters: s.depthIntervalMeters, unit: unit, up: true)) }
                            : nil,
                        onDecrement: FreediveAlertStepping.canStepDepth(currentMeters: s.depthIntervalMeters, unit: unit, up: false)
                            ? { update(\.depthIntervalMeters,
                                       FreediveAlertStepping.steppedDepthInterval(currentMeters: s.depthIntervalMeters, unit: unit, up: false)) }
                            : nil
                    ) {
                        valueRow("freedive.alerts.interval".localized,
                                 FreediveAlertStepping.depthIntervalText(s.depthIntervalMeters, unit: unit))
                    }
                    caption("freedive.alerts.depth_note")
                }
            }

            // (2) 잠수 시간 간격 — 모든 종목.
            Toggle(isOn: binding(\.enableDiveTimeAlert)) {
                Text("freedive.alerts.time".localized).font(DiveTypography.Phone.body)
            }
            if s.enableDiveTimeAlert {
                secondsStepper(label: "freedive.alerts.interval".localized, keyPath: \.diveTimeIntervalSec,
                               current: s.diveTimeIntervalSec, step: FreediveAlertStepping.timeStep,
                               range: FreediveAlertStepping.timeRange)
            }

            // (3) 휴식 시간 — 모든 종목.
            Toggle(isOn: binding(\.enableRestTimeAlert)) {
                Text("freedive.alerts.rest".localized).font(DiveTypography.Phone.body)
            }
            if s.enableRestTimeAlert {
                secondsStepper(label: "freedive.alerts.rest_at".localized, keyPath: \.restTimeAlertSec,
                               current: s.restTimeAlertSec, step: FreediveAlertStepping.restStep,
                               range: FreediveAlertStepping.restRange)
                caption("freedive.alerts.rest_note")
            }

            Divider().overlay(DiveColors.iphoneDivider)
            caption("freedive.alerts.note")
        }
    }

    // MARK: - 바인딩 · 행

    /// FreediveSettings 필드 바인딩 — set 시 즉시 영속화(+ 워치 동기화). SettingsView.fsBinding과 같은 규칙.
    private func binding<T>(_ keyPath: WritableKeyPath<FreediveSettings, T>) -> Binding<T> {
        Binding(
            get: { vm.settings.freediveSettings[keyPath: keyPath] },
            set: { update(keyPath, $0) }
        )
    }

    private func update<T>(_ keyPath: WritableKeyPath<FreediveSettings, T>, _ value: T) {
        vm.settings.freediveSettings[keyPath: keyPath] = value
        vm.saveSettings()
    }

    /// 초 단위 스테퍼 — 격자로 스냅, 범위 끝의 버튼은 끈다(nil 클로저).
    private func secondsStepper(label: String, keyPath: WritableKeyPath<FreediveSettings, Int>,
                                current: Int, step: Int, range: ClosedRange<Int>) -> some View {
        Stepper(
            onIncrement: FreediveAlertStepping.canStepSeconds(current: current, range: range, up: true)
                ? { update(keyPath, FreediveAlertStepping.steppedSeconds(current: current, step: step, range: range, up: true)) }
                : nil,
            onDecrement: FreediveAlertStepping.canStepSeconds(current: current, range: range, up: false)
                ? { update(keyPath, FreediveAlertStepping.steppedSeconds(current: current, step: step, range: range, up: false)) }
                : nil
        ) {
            valueRow(label, FreediveAlertStepping.clock(current))
        }
    }

    private func valueRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(DiveTypography.Phone.body).foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Text(value).font(DiveTypography.Phone.body).monospacedDigit()
                .foregroundColor(DiveColors.depthAdaptive)
        }
    }

    private func caption(_ key: String) -> some View {
        Text(key.localized)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
