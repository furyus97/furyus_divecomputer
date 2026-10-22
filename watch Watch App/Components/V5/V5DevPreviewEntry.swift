//
//  V5DevPreviewEntry.swift
//  DiveComputer (Watch) — DEBUG ONLY
//
//  시뮬레이터 sign-in 우회 검증용. UserDefaults["V5DevPreview"] = true 일 때 활성.
//  WatchRootView에서 #if DEBUG 분기로 진입. 검증 끝나면 UserDefaults false로 reset.
//
//  런치 인자(전부 DEBUG 전용):
//    -V5DevPage N            크라운 페이지 0…4
//    -V5DevDeco YES          감압 의무 상태
//    -V5DevSafety YES        안전정지 인라인 카드
//    -V5DevAscentMps 5.7     **상승** 속도 m/s(양수로 준다 — 음수 인자는 NSArgumentDomain이 다음 옵션으로 읽어 버린다).
//    -V5DevDescentMps 0.55   하강 속도 m/s. 둘 다 3자리 값(≥100 m/min · ≥100 ft/min) 폭 검증용(v2.1)
//    -V5DevAlarm 1|2         알람 레벨(1 warning · 2 critical) + 원인 칩 `ASCENT`
//    -V5DevDepthLimitChip YES  원인 칩을 수심 한계 문구로(프로덕션과 같은 조립: alarm.depth_limit_fmt + 40M/131FT) — 폭 검증용
//    -V5DevLegacy YES        미니멀(클래식) 레이아웃
//    -V5DevUnavailable YES   수심 파생값 무효(`--`) 상태
//    -V5DevCNS 85 / -V5DevOTU 312   가스·탱크 페이지(4)의 CNS%·24h OTU(v2.2 lane B). 기본 23 / 48.
//    -V5DevO2Untracked YES   산소 노출 미추적(nil → '--') — 음수 인자는 다음 옵션으로 읽히므로 따로 둔다
//    -V5DevO2ModelRange YES  CNS 모델 범위 초과 표시(CNS 라벨 줄 끝의 빨간 삼각형) — 2.2 (2026-09-28): 시계 아래 간격 캡처용
//    2.3 Datum Ready 점검표(Ready 플래그 datumReady가 켜져 있을 때 — 2.2 기본값 ON, `-uirDatumOff ready`면 안 그린다 — DatumReadyOverlay를 계기 위에 그린다):
//    -V5DevReady YES         Ready 오버레이
//    -V5DevReadyAlerts deco,healthkit,sensor,motion,battery   이상 상태(ReadyPreDiveCheck에 넣을 입력)
//    -V5DevReadyBattery 8    배터리 % (기본 85 — 20 이하면 이상)
//    -V5DevReadyUnlocked YES 워터락 해제 상태(취소 버튼) · -V5DevReadyHeld YES 물속 무장 유지(안내·버튼 없음)
//    -V5DevReadyAutoStart 4  깊이 자동 시작 진행 초
//

import SwiftUI

#if os(watchOS)
#if DEBUG

struct V5DevPreviewEntry: View {
    @State private var pageIndex: Int = UserDefaults.standard.integer(forKey: "V5DevPage")

    var body: some View {
        // 프로덕션(DiveMainView.scubaUltraDiveComputerView)과 동일 컨테이너 재현:
        //   .frame(..., alignment: .top) + .ignoresSafeArea() → 전체 251pt, 상단 정렬.
        //   (이전엔 safe area를 존중해 ~214pt 컨테이너로 렌더되어 실기기와 레이아웃이 달랐음)
        scubaScreen
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.black.ignoresSafeArea())
            .ignoresSafeArea()
            .overlay {
                if UserDefaults.standard.bool(forKey: "V5DevReady") && UIRenewal.datumReady {
                    DatumReadyOverlay(model: Self.devReadyModel, onCancel: {})
                }
            }
    }

    /// 2.3 Datum: Ready 점검표 목업 — 이상 상태는 프로덕션과 같은 ReadyPreDiveCheck를 거친다.
    private static var devReadyModel: DatumReadyModel {
        let d = UserDefaults.standard
        let alerts = Set((d.string(forKey: "V5DevReadyAlerts") ?? "").split(separator: ",").map(String.init))
        let battery = d.object(forKey: "V5DevReadyBattery") != nil ? Float(d.integer(forKey: "V5DevReadyBattery")) / 100 : 0.85
        return DatumReadyModel(
            modeText: "dive_mode.scuba".localized,
            gasText: "EAN32",
            gfText: ConservativeLevel.normal.gfDisplayString,
            depthText: UnitConversion.decimal(0, fractionDigits: 1),
            depthUnit: WatchSettingsManager.shared.settings.depthUnit.symbol,
            waterText: "ready.water_sea".localized,
            anomalies: ReadyPreDiveCheck.anomalies(
                decoViolationLockout: alerts.contains("deco"),
                healthKitMissing: alerts.contains("healthkit"),
                sensorReadiness: alerts.contains("sensor") ? .permissionDenied : .ready,
                motionPermissionDenied: alerts.contains("motion"),
                batteryLevel: battery),
            remainingSeconds: 287,
            autoStartSeconds: d.integer(forKey: "V5DevReadyAutoStart"),
            autoStartRequired: DiveThresholds.scubaReadySustainSec,
            waterLocked: !d.bool(forKey: "V5DevReadyUnlocked"),
            heldInWater: d.bool(forKey: "V5DevReadyHeld"))
    }

    private var scubaScreen: some View {
        ScubaMainScreenV2(
            diveModeTitle: "DIVE MODE",
            depthFormatted: Self.devDepthFormatted,
            maxDepth: 32.4,
            ascentRateDisplay: Self.devAscentMps * 60.0,   // 프로덕션과 같은 계약: m/min, 음수 = 상승
            ndl: 18,
            ndlBlinking: false,
            diveTime: "12:34",
            avgDepth: 22.5,
            tempDisplay: 21,
            tankConfig: TankConfig(),
            gasEstimate: GasEstimator.estimate(tank: TankConfig(), usedLiters: 720, currentDepth: 18.5, heartRate: 78, baseline: PersonalBaseline()),   // 프리뷰 샘플
            heading: 210,
            gfLow: 0.70,
            gfHigh: 0.85,
            isDiving: true,
            decoRequired: UserDefaults.standard.bool(forKey: "V5DevDeco"),
            heartRate: 78,
            batteryLevel: 0.85,
            batteryIconName: "battery.75",
            batteryColor: .green,
            isReadyMode: false,
            bottomOverride: nil,
            bottomPageIndex: $pageIndex,
            displayConfig: .default,
            depthMeters: 18.5,
            firstStopDepth: 15,
            firstStopMinutes: 2,
            decoTotalMinutes: 26,
            ascentRateMps: Self.devAscentMps,
            isSafetyStopActive: UserDefaults.standard.bool(forKey: "V5DevSafety"),
            safetyStopRemainingSeconds: 137,  // 2:17 mock
            safetyStopDepth: 5,
            useLegacyLayout: UserDefaults.standard.bool(forKey: "V5DevLegacy"),
            alarmLevelRaw: UserDefaults.standard.integer(forKey: "V5DevAlarm"),
            depthSignalRaw: UserDefaults.standard.integer(forKey: "V5DevDepthSignal"),   // 1 낡음 · 2 끊김(숫자색은 -V5DevAlarm이 정한다)
            alarmFlashing: false,     // 캡처 결정성 — 깜빡임 위상이 프레임마다 달라지지 않게
            alarmCauseCode: UserDefaults.standard.integer(forKey: "V5DevAlarm") > 0
                ? (UserDefaults.standard.bool(forKey: "V5DevDepthLimitChip")
                    ? String(format: "alarm.depth_limit_fmt".localized,
                             AlarmDepthText.token(meters: DiveThresholds.sensorMaxDepthNominal,
                                                  unit: WatchSettingsManager.shared.settings.depthUnit))
                    : "ASCENT")
                : nil,
            alarmCauseIcon: UserDefaults.standard.integer(forKey: "V5DevAlarm") > 0
                ? (UserDefaults.standard.bool(forKey: "V5DevDepthLimitChip") ? "gauge" : "arrow.up") : nil,
            alarmCauseColor: UserDefaults.standard.integer(forKey: "V5DevAlarm") >= 2 ? DiveColors.figmaRed : DiveColors.v5AccentOrange,
            depthDerivedValuesUnavailable: UserDefaults.standard.bool(forKey: "V5DevUnavailable"),
            decoReadingsInvalid: UserDefaults.standard.bool(forKey: "V5DevDecoInvalid"),   // 수심 상실 래치: NDL·TTS '--'
            ascentRateUnknown: UserDefaults.standard.bool(forKey: "V5DevAscentUnknown"),     // ASC RATE '--'
            oxygenCNSPercent: Self.devOxygen("V5DevCNS", default: 23),
            oxygenOTU24h: Self.devOxygen("V5DevOTU", default: 48),
            oxygenModelRangeExceeded: UserDefaults.standard.bool(forKey: "V5DevO2ModelRange"),
            compassManager: CompassManager(),
            isDebugMode: false,
            onDebugTap: nil
        )
    }

    /// 목업 수심 18.5 m를 **프로덕션과 같은 규칙**으로 문자열화한다(PresentationThrottle.formatDepthStable: 피트는 정수,
    /// 미터는 소수 1자리, 로케일 구분자). v2.1 (2026-09-22): 종전에는 "18.5" 고정 문자열이라 피트 설정에서 미리보기가
    /// `18.5 ft`를 그렸다 — 실제 다이브는 `61`을 그린다. 검증 도구가 출시본과 다른 값을 보여 주면 없는 것보다 나쁘다.
    private static var devDepthFormatted: String {
        let meters = 18.5
        if WatchSettingsManager.shared.settings.depthUnit == .feet {
            return UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: meters), fractionDigits: 0)
        }
        return UnitConversion.decimal(meters, fractionDigits: 1)
    }

    /// v2.2 (lane B): 산소 노출 목업 — 인자가 없으면 기본값, `-V5DevO2Untracked YES`면 nil(추적 안 함 → '--').
    private static func devOxygen(_ key: String, default value: Double) -> Double? {
        let d = UserDefaults.standard
        if d.bool(forKey: "V5DevO2Untracked") { return nil }
        guard d.object(forKey: key) != nil else { return value }
        return d.double(forKey: key)
    }

    /// 엔진 규약의 속도(m/s, 음수 = 상승). 인자가 없으면 종전 목업값 −0.6 m/s(36 m/min 상승).
    private static var devAscentMps: Double {
        let d = UserDefaults.standard
        if d.object(forKey: "V5DevDescentMps") != nil { return abs(d.double(forKey: "V5DevDescentMps")) }
        if d.object(forKey: "V5DevAscentMps") != nil { return -abs(d.double(forKey: "V5DevAscentMps")) }
        return -0.6
    }
}

#endif
#endif
