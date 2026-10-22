import SwiftUI

#if os(watchOS)

struct WatchSettingsView: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared
    @Environment(\.dismiss) private var dismiss

    private var isScubaMode: Bool {
        settingsManager.settings.diveMode == .scuba
    }

    /// 2.2 (오너 결정 §15): 이 워치가 스쿠버 다이브 컴퓨터를 제공하는가(WatchDepthCapability — Ultra만).
    private var scubaOffered: Bool { WatchDepthCapability.current.offersScuba }

    /// 스쿠버 전용 설정(알고리즘·가스·경보)을 그리는가 — 스쿠버를 제공하지 않는 워치에서는 쓸 곳이 없는 설정이라 숨긴다.
    ///   값은 지우지 않는다(아이폰과 동기화되는 설정 그대로).
    private var showsScubaSettings: Bool { isScubaMode && scubaOffered }

    /// 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치에서 스쿠버 행을 눌렀을 때의 설명.
    @State private var showScubaUnavailableAlert = false

    /// v1.1.7 (2026-09, 실기기 전 점검): 프리다이브 안전 고지는 아이폰에만 있었다. 워치에서 모드만
    ///   바꿔도 세션이 성립하므로, 아이폰 앱을 한 번도 열지 않은 기존 사용자는 얕은수심 블랙아웃
    ///   경고를 못 본 채 프리다이빙에 들어갈 수 있었다 — 고지 버전을 2로 올린 이유가 바로 그 항목이다.
    ///   워치에서 프리다이브를 처음 고르면 같은 문구를 1회 보여주고 동의를 받는다.
    private func selectDiveMode(_ mode: DiveMode) {
        if mode == .freedive,
           FreediveSafetyNotice.acceptedVersion < FreediveSafetyNotice.currentVersion {
            pendingFreediveModeSelection = true
        } else {
            settingsManager.settings.diveMode = mode
        }
    }

    // v1.1.7: 워치에서 프리다이브를 처음 고를 때 뜨는 안전 고지(아이폰 고지와 같은 문구).
    @State private var pendingFreediveModeSelection = false

    // v3.3: PPO₂ 위험 값 확인 alert 상태
    @State private var showPPO2DiveWarning: Bool = false
    @State private var pendingPPO2Dive: Double = 1.40
    @State private var showPPO2DecoWarning: Bool = false
    @State private var pendingPPO2Deco: Double = 1.60
    // v3.3: Reset 확인 alert
    @State private var showResetConfirmation: Bool = false
    // v4.0.9: 온보딩 재시작 확인 alert (실수 탭 방지)
    @State private var showOnboardingRestartConfirmation: Bool = false
    // v1.1.4 (2026-07): 온보딩을 opt-in 시트로 직접 제시 — 루트 게이트가 더 이상 온보딩을 자동 표시하지 않으므로
    //   (물속 갇힘 버그 수정) 여기서 튜토리얼을 fullScreenCover로 재생한다(hasCompletedOnboarding=false로 되돌리지 않음).
    @State private var showOnboardingTutorial: Bool = false
    // v1.2 (2026-06 실사용 잔여): 전송 완료된 상세 데이터 정리 (보존 정리 — 명시적 사용자 액션, 자동 삭제 금지)
    @State private var showCleanupConfirmation: Bool = false
    @State private var cleanupPreview: RetentionCleanupSummary? = nil
    @State private var showCleanupResult: Bool = false
    @State private var cleanupResult: RetentionCleanupSummary? = nil
    @State private var showCleanupNothing: Bool = false
    #if DEBUG
    @ObservedObject private var depthTestHooks = DepthTestHooks.shared   // 수영장 시험 훅(메모리 전용)
    #endif

    // v3.3: ChipButton 위험 레벨
    enum ChipDangerLevel {
        case normal
        case warning
    }

    /// 초 → "m:ss" (프리다이브 목표 시간 표시용)
    private func fsTimeLabel(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    /// 섭씨 → 사용자 단위 라벨(화씨 반영)
    private func fsTempLabel(_ c: Double) -> String {
        let u = settingsManager.settings.temperatureUnit
        return u == .fahrenheit ? String(format: "%.0f°F", UnitConversion.celsiusToFahrenheit(c)) : String(format: "%.0f°C", c)
    }

    /// 미터 목표 수심 → 사용자 단위 라벨(피트 반영)
    private func fsDepthLabel(_ meters: Double) -> String {
        let unit = settingsManager.settings.depthUnit
        if unit == .feet {
            return String(format: "%.0f%@", UnitConversion.depthInFeet(fromMeters: meters), unit.symbol)
        }
        return String(format: "%.0f%@", meters, unit.symbol)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {

                // ── Dive Mode (custom button picker) ──
                // v1.2 (2026-06 판정, 사용자 결정): 프리다이브 게이트 OFF면 모드 선택을 숨긴다
                //   (스쿠버 전용 출시 — 단일 모드라 선택 UI 불필요). 실수중 검증 후 게이트 ON 시 자동 노출.
                if FreediveThresholds.freediveEnabled {
                    settingsSection(title: "settings.dive_mode".localized) {
                        ForEach(DiveMode.allCases, id: \.self) { mode in
                            if mode == .scuba && !scubaOffered {
                                // 2.2 (오너 결정 §15): 고를 수 없는 스쿠버 행 — 이유를 부제로 적고, 누르면 설명한다.
                                scubaUnavailableOptionRow(isSelected: settingsManager.settings.diveMode == .scuba)
                            } else {
                                settingsOptionButton(
                                    label: mode.localizedName,
                                    isSelected: settingsManager.settings.diveMode == mode
                                ) {
                                    selectDiveMode(mode)
                                }
                            }
                        }
                    }
                }

                // ── Freedive discipline + goals/alarms (freedive only) ──
                if !isScubaMode {
                    settingsSection(title: "freedive.discipline.title".localized) {
                        ForEach(FreediveDiscipline.allCases, id: \.self) { d in
                            settingsOptionButton(
                                label: d.localizedName,
                                isSelected: settingsManager.settings.freediveDiscipline == d
                            ) {
                                settingsManager.settings.freediveDiscipline = d
                            }
                        }
                    }

                    settingsSection(title: "freedive.set.header".localized) {
                        let s = settingsManager.settings.freediveSettings
                        let disc = settingsManager.settings.freediveDiscipline
                        // 목표 값 (편집은 iPhone — 워치는 표시 + 종목/알람 토글)
                        // v1.1.7: 그 사실을 화면에도 적는다 — 값 행이 눌리지 않는 이유가 종전엔
                        //   소스 주석에만 있어, 워치에서 바꾸려다 고장으로 오해할 여지가 있었다.
                        Text("freedive.set.edit_on_phone".localized)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(DiveColors.v5LabelGray)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 2)
                        switch disc {
                        case .depth:
                            // v2.0: 수심 종목 스타일 표시 — 편집은 iPhone. (P3) 약어 대신 전체 설명 표기.
                            settingsRow(label: "freedive.set.depth_style".localized, value: s.depthStyle.localizedName)
                            settingsRow(label: "freedive.set.target_depth".localized, value: fsDepthLabel(s.targetDepth))
                            settingsRow(label: "freedive.set.max_time".localized, value: fsTimeLabel(s.maxDiveTime))
                        case .staticApnea:
                            settingsRow(label: "freedive.set.sta_target".localized, value: fsTimeLabel(s.staTargetTime))
                        case .dynamicApnea, .dynamicNoFins:
                            // v2.0: DYN/DNF — 목표(참고) + 풀 길이(거리 = 길이 × 랩)
                            settingsRow(label: "freedive.set.dyn_target".localized,
                                        value: "\(s.dynTargetDistance)\(s.dynPoolLengthIsYards ? "yd" : "m")")   // v1.1.7: 단위는 풀 단위
                            settingsRow(label: "freedive.set.pool_length".localized,
                                        value: "\(s.dynPoolLength)\(s.dynPoolLengthIsYards ? "yd" : "m")")   // v2.0 (UX): 야드 풀
                        }
                        // v1.1.7 (2026-09, 출시 감사): 수면휴식 하한·배수를 종목 무관하게 표시한다.
                        //   워치는 이 두 값에서 계산된 '권장 휴식' 카운트다운과 휴식 부족 경고를
                        //   화면에 띄우면서, 정작 그 근거가 되는 숫자는 어디에도 보여주지 않았다.
                        settingsRow(label: "freedive.set.si_min".localized, value: fsTimeLabel(s.minSurfaceInterval))
                        settingsRow(label: "freedive.set.si_multiplier".localized,
                                    value: "×\(UnitConversion.decimal(s.surfaceIntervalMultiplier, fractionDigits: 1))")
                        // 목표 도달 알람 토글 — 수심/STA만 발화. DYN/DNF(거리)는 측정 불가 → 토글 숨김.
                        if !disc.isDynamicFamily {
                            settingsOptionButton(label: "freedive.set.alarm_target".localized,
                                                 isSelected: s.enableTargetAlarm) {
                                settingsManager.settings.freediveSettings.enableTargetAlarm.toggle()
                            }
                        }
                        // 블랙아웃(SWB) 주의는 수심 경로에서만 판정 — 종목 게이트 유지.
                        if disc == .depth {
                            settingsOptionButton(label: "freedive.set.alarm_blackout".localized,
                                                 isSelected: s.enableBlackoutWarning) {
                                settingsManager.settings.freediveSettings.enableBlackoutWarning.toggle()
                            }
                        }
                        // v1.1.7 (2026-09, 출시 감사): 휴식 부족 경고는 beginDive에서 발화하고,
                        //   수동 타이머 종목(STA/DYN/DNF)도 같은 경로를 지난다. 종전에는 토글이
                        //   수심 종목에만 있어 STA/DYN 다이버가 받는 경고를 끌 수 없었다.
                        settingsOptionButton(label: "freedive.set.alarm_si".localized,
                                             isSelected: s.enableSurfaceIntervalWarning) {
                            settingsManager.settings.freediveSettings.enableSurfaceIntervalWarning.toggle()
                        }
                        // 2.2 (프리다이빙 알림): 정보 알림 켜기/끄기(기본 OFF). 간격 값은 위 안내대로 iPhone에서 편집한다.
                        //   수심 간격은 수심 종목에서만 판정한다(FreediveAlertPolicy.Config) — 종목 게이트를 맞춘다.
                        //   (리뷰) 문장형 버튼이라 간격은 아이폰과 같은 'n m' 표기(formatDepth, 정수) — 오른쪽 값 열의 '30m'(fsDepthLabel)과 다르다.
                        if disc == .depth {
                            settingsOptionButton(label: "\("freedive.alerts.depth".localized) · \(UnitConversion.formatDepth(s.depthIntervalMeters, unit: settingsManager.settings.depthUnit, fractionDigits: 0))",
                                                 isSelected: s.enableDepthIntervalAlert) {
                                settingsManager.settings.freediveSettings.enableDepthIntervalAlert.toggle()
                            }
                        }
                        settingsOptionButton(label: "\("freedive.alerts.time".localized) · \(fsTimeLabel(s.diveTimeIntervalSec))",
                                             isSelected: s.enableDiveTimeAlert) {
                            settingsManager.settings.freediveSettings.enableDiveTimeAlert.toggle()
                        }
                        settingsOptionButton(label: "\("freedive.alerts.rest".localized) · \(fsTimeLabel(s.restTimeAlertSec))",
                                             isSelected: s.enableRestTimeAlert) {
                            settingsManager.settings.freediveSettings.enableRestTimeAlert.toggle()
                        }
                    }
                }

                // ── Algorithm (scuba only) ──
                if showsScubaSettings {
                    settingsSection(title: "settings.algorithm".localized) {
                        // v4.0.8 (audit fix U4): 다이빙 중 GF 변경은 진행 다이빙에 적용되지 않음을 명시.
                        if settingsManager.isDivingActive {
                            HStack(spacing: 4) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(DiveColors.figmaOrange)
                                Text("settings.gf_locked_during_dive".localized)
                                    .font(DiveTypography.Watch.caption)
                                    .foregroundColor(DiveColors.figmaOrange)
                                    .lineLimit(2)
                            }
                            .padding(.bottom, 4)
                        }
                        ForEach(ConservativeLevel.allCases, id: \.self) { level in
                            settingsOptionButton(
                                // v1.1.5 (2026-07): rawValue("0 (70/85)" 등 내부 코드 잔재) 대신 현지화 displayName
                                //   ("GF 70/85 (공격적)"). 온보딩 완료 배지와 표기 통일. rawValue는 Codable 키로만 유지.
                                label: level.displayName,
                                isSelected: settingsManager.settings.conservativeLevel == level
                            ) {
                                settingsManager.settings.conservativeLevel = level
                            }
                            .opacity(settingsManager.isDivingActive ? 0.5 : 1.0)
                            .disabled(settingsManager.isDivingActive)
                        }

                        Rectangle().fill(Color(white: 0.15)).frame(height: 1)
                            .padding(.vertical, 4)

                        // Working PPO₂ — v3.3: 1.50 선택 시 위험 경고
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text("label.ppo2_dive".localized)
                                    .font(DiveTypography.Watch.label)
                                    .foregroundColor(DiveColors.v5LabelGray)
                                if settingsManager.settings.ppO2Dive >= 1.50 {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10))
                                        .foregroundColor(DiveColors.figmaOrange)
                                }
                            }
                            HStack(spacing: 4) {
                                ForEach([1.30, 1.40, 1.50], id: \.self) { value in
                                    settingsChipButton(
                                        label: UnitConversion.decimal(value, fractionDigits: 2),
                                        isSelected: settingsManager.settings.ppO2Dive == value,
                                        dangerLevel: value >= 1.50 ? .warning : .normal
                                    ) {
                                        if value >= 1.50 {
                                            showPPO2DiveWarning = true
                                            pendingPPO2Dive = value
                                        } else {
                                            settingsManager.settings.ppO2Dive = value
                                        }
                                    }
                                }
                            }
                            if settingsManager.settings.ppO2Dive >= 1.50 {
                                // v2.1 (2026-09-22, 전체 점검): lineLimit(2)가 es/fr/it/pl/pt-BR/ru(173pt에서 3줄)의
                                //   '숙련 다이버 전용' 꼬리를 '…'로 잘랐다 — 위험한 PPO₂를 고른 직후의 경고다.
                                //   설정은 스크롤 화면이라 줄 제한 없이 전부 보인다.
                                Text("settings.ppo2.dive_warning".localized)
                                    .font(DiveTypography.Watch.label)
                                    .foregroundColor(DiveColors.figmaOrange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        // Deco PPO₂
                        VStack(alignment: .leading, spacing: 4) {
                            Text("label.ppo2_deco".localized)
                                .font(DiveTypography.Watch.label)
                                .foregroundColor(DiveColors.v5LabelGray)
                            HStack(spacing: 4) {
                                ForEach([1.50, 1.60], id: \.self) { value in
                                    settingsChipButton(
                                        label: UnitConversion.decimal(value, fractionDigits: 2),
                                        isSelected: settingsManager.settings.ppO2Deco == value,
                                        dangerLevel: value >= 1.60 ? .warning : .normal
                                    ) {
                                        if value >= 1.60 {
                                            showPPO2DecoWarning = true
                                            pendingPPO2Deco = value
                                        } else {
                                            settingsManager.settings.ppO2Deco = value
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ── Gas (scuba only) ──
                if showsScubaSettings {
                    settingsSection(title: "settings.gas".localized) {
                        NavigationLink(destination: GasSelectionView()) {
                            HStack(spacing: 8) {
                                Image(systemName: "aqi.medium")
                                    .font(.system(size: 14))
                                    .foregroundColor(DiveColors.figmaCyan)

                                Text(settingsManager.tankConfig.tankType.localizedName)
                                    .font(DiveTypography.Watch.unit)
                                    .foregroundColor(.white)

                                Spacer()

                                if settingsManager.tankConfig.tankType == .nitrox {
                                    Text("EAN\(settingsManager.tankConfig.oxygenPercent)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundColor(DiveColors.figmaCyan)
                                        .monospacedDigit()
                                }

                                Image(systemName: "chevron.right")
                                    .font(DiveTypography.Watch.label)
                                    .foregroundColor(DiveColors.v5LabelGray)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // ── Water Type (해수/담수) ──
                settingsSection(title: "settings.water_type".localized) {
                    ForEach(DiveWaterType.allCases, id: \.self) { type in
                        settingsOptionButton(
                            label: type.localizedName,
                            isSelected: settingsManager.settings.waterType == type
                        ) {
                            settingsManager.settings.waterType = type
                        }
                    }
                }

                // ── Units ──
                settingsSection(title: "settings.units".localized) {
                    // Depth unit
                    HStack {
                        Text("settings.depth_unit".localized)
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(DiveColors.v5LabelGray)
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        ForEach(DepthUnit.allCases, id: \.self) { unit in
                            settingsChipButton(
                                label: unit.localizedName,
                                isSelected: settingsManager.settings.depthUnit == unit
                            ) {
                                settingsManager.settings.depthUnit = unit
                            }
                        }
                    }
                    .padding(.bottom, 6)

                    // Temperature unit
                    HStack {
                        Text("settings.temp_unit".localized)
                            .font(DiveTypography.Watch.label)
                            .foregroundColor(DiveColors.v5LabelGray)
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                            settingsChipButton(
                                label: unit.rawValue,
                                isSelected: settingsManager.settings.temperatureUnit == unit
                            ) {
                                settingsManager.settings.temperatureUnit = unit
                            }
                        }
                    }

                    // v1.1.2 (2026-06 audit P2): 압력단위(bar/psi) 피커 제거 — settings.pressureUnit이
                    //   실제 압력 표시(워치/iPhone 모두 'bar' 하드코딩)에 어디서도 반영되지 않는 no-op
                    //   컨트롤이라, 바꿔도 아무 변화가 없어 혼란만 줬다. 표시는 bar 고정. (psi 도입 시
                    //   UnitConversion.pressureInPSI로 표시 경로를 먼저 연결한 뒤 피커를 되살릴 것.)
                }

                // ── Alarms (scuba only — 프리다이브 알람은 위 종목 섹션에서 관리) ──
                if showsScubaSettings {
                    settingsSection(title: "settings.alarms".localized) {
                        // v1.1.5 (2026-07): 읽기 전용 → 스텝퍼 편집기(WatchAlarmSettingsView)로 연결.
                        //   기존엔 값만 보이고 탭 불가라 고장으로 오인됐고, 완성된 편집 뷰가 고아 상태였다.
                        //   알람 목표(시간/수심/최저수온)는 개인 리마인더로 deco 계산에 영향 없음 → 다이빙 중
                        //   변경 게이트 불필요(가스 선택 nav와 동일 패턴).
                        NavigationLink(destination: WatchAlarmSettingsView()) {
                            VStack(spacing: 0) {
                                settingsRow(label: "settings.target_time".localized, value: "\(settingsManager.settings.targetDiveTime)" + "unit.min_suffix".localized)
                                settingsRow(label: "settings.target_depth".localized, value: fsDepthLabel(settingsManager.settings.targetDepth))
                                settingsRow(label: "settings.min_temp".localized, value: fsTempLabel(settingsManager.settings.minTemperature))
                                HStack {
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(DiveTypography.Watch.label)
                                        .foregroundColor(DiveColors.v5LabelGray)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // ── Storage — 보존 정리 (v1.2 (2026-06 실사용 잔여)) ──
                // iPhone 전송이 확정되고 6개월 경과한 다이빙의 route/depth 상세 블롭만 정리.
                // 수중 화면·다이브 엔진 비접촉 — 다이빙 중에는 버튼 비활성.
                settingsSection(title: "settings.storage".localized) {
                    Button(action: {
                        let preview = DiveLogStore.shared.retentionCleanupPreview()
                        if preview.recordCount == 0 {
                            showCleanupNothing = true
                        } else {
                            cleanupPreview = preview
                            showCleanupConfirmation = true
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "internaldrive")
                                .font(.system(size: 12))
                            Text("settings.cleanup_synced".localized)
                                .font(DiveTypography.Watch.unit)
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .foregroundColor(settingsManager.isDivingActive ? DiveColors.v5LabelGray : DiveColors.figmaCyan)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                    .disabled(settingsManager.isDivingActive)

                    Text("settings.cleanup_synced.desc".localized)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(DiveColors.v5LabelGray)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }

                #if DEBUG
                // ── Developer / Debug (DEBUG 빌드 전용) ──
                settingsSection(title: "Developer") {
                    VStack(spacing: 6) {
                        HStack {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 12))
                                .foregroundColor(DiveColors.figmaOrange)
                            Text("Debug mode")
                                .font(DiveTypography.Watch.unit)
                                .foregroundColor(.white)
                            Spacer()
                            Toggle("", isOn: $settingsManager.debugModeEnabled)
                                .labelsHidden()
                                .tint(DiveColors.figmaOrange)
                        }

                        if settingsManager.debugModeEnabled {
                            HStack(alignment: .top, spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(DiveColors.figmaOrange.opacity(0.8))
                                Text("시뮬레이션 모드 활성화\n버튼으로 수심을 조절합니다\n워터락이 비활성화됩니다")
                                    .font(DiveTypography.Watch.caption)
                                    .foregroundColor(DiveColors.figmaOrange.opacity(0.8))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.top, 2)
                        }

                        // 수영장 시험 훅 — 실제 센서로 다이브한다(시뮬레이션 모드와 같이 켜지 않는다). 앱을 다시 켜면 모두 꺼진다.
                        depthTestToggle("CM limit 2 m", isOn: $depthTestHooks.cmLimit2m)
                        depthTestToggle("Skip workout", isOn: $depthTestHooks.skipWorkout)
                        depthTestToggle("Force HK pump", isOn: $depthTestHooks.forcePump)
                        Text("Pool test hooks · memory only\nCM limit turns off when the dive ends")
                            .font(DiveTypography.Watch.caption)
                            .foregroundColor(DiveColors.v5LabelGray)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                #endif

                // ── Reset ──
                VStack(spacing: 6) {
                    Button(action: {
                        showOnboardingRestartConfirmation = true
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise.circle")
                                .font(.system(size: 12))
                            Text("settings.restart_onboarding".localized)
                                .font(DiveTypography.Watch.unit)
                        }
                        .foregroundColor(settingsManager.isDivingActive ? DiveColors.v5LabelGray : DiveColors.figmaCyan)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(settingsManager.isDivingActive)

                    // v3.3: Reset Defaults는 확인 alert 필수 (오탭 방지)
                    Button(action: {
                        showResetConfirmation = true
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 12))
                            Text("settings.reset_defaults".localized)
                                .font(DiveTypography.Watch.unit)
                        }
                        .foregroundColor(DiveColors.figmaRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(DiveColors.figmaRed.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(settingsManager.isDivingActive)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)

                // ── Safety Disclaimer ──
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(DiveColors.figmaRed.opacity(0.7))
                    Text("disclaimer.not_certified".localized)
                        .font(DiveTypography.Watch.caption)
                        .foregroundColor(DiveColors.v5LabelGray)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
        }
        .background(Color.black)
        .navigationTitle("settings.title".localized)
        // v1.1.7: 워치에서 프리다이브를 처음 고를 때의 안전 고지(아이폰 고지 point5와 같은 문구)
        .alert("disclaimer.point5_title".localized, isPresented: $pendingFreediveModeSelection) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("disclaimer.accept".localized) {
                FreediveSafetyNotice.accept(version: FreediveSafetyNotice.currentVersion)
                settingsManager.settings.diveMode = .freedive
            }
        } message: {
            Text("disclaimer.point5_desc".localized)
        }
        // 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치 — 스쿠버 행의 설명(런처 설명 시트와 같은 문구).
        .alert("device.scuba_unavailable.title".localized, isPresented: $showScubaUnavailableAlert) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text("device.scuba_unavailable.body".localized)
        }
        // v3.3: PPO₂ Dive 위험 값 확인 alert (1.50 이상 = 산소 독성 위험)
        .alert("alert.ppo2_toxicity.title".localized, isPresented: $showPPO2DiveWarning) {
            Button("common.cancel".localized, role: .cancel) {
                pendingPPO2Dive = settingsManager.settings.ppO2Dive
            }
            Button("common.i_understand".localized, role: .destructive) {
                settingsManager.settings.ppO2Dive = pendingPPO2Dive
            }
        } message: {
            Text("alert.ppo2_dive.body".localized)
        }
        // v3.3: PPO₂ Deco 위험 값 확인 alert
        .alert("alert.ppo2_deco.title".localized, isPresented: $showPPO2DecoWarning) {
            Button("common.cancel".localized, role: .cancel) {
                pendingPPO2Deco = settingsManager.settings.ppO2Deco
            }
            Button("common.i_understand".localized, role: .destructive) {
                settingsManager.settings.ppO2Deco = pendingPPO2Deco
            }
        } message: {
            Text("alert.ppo2_deco.body".localized)
        }
        // v3.3: Reset Defaults 확인 alert (오탭 방지)
        .alert("alert.reset_defaults.title".localized, isPresented: $showResetConfirmation) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("common.reset".localized, role: .destructive) {
                settingsManager.resetToDefaults()
                #if os(watchOS)
                WKInterfaceDevice.current().play(.success)
                #endif
            }
        } message: {
            Text("alert.reset_defaults.body".localized)
        }
        // v4.0.9: 온보딩 재시작 확인 alert (실수 탭 방지)
        // v1.1.4 (2026-07): 확인 시 hasCompletedOnboarding을 false로 되돌리지 않고(루트가 더 이상 감지 안 함)
        //   튜토리얼을 opt-in 시트로 직접 연다 — 물속 갇힘 버그 재발 원천 차단.
        .alert("alert.restart_onboarding.title".localized, isPresented: $showOnboardingRestartConfirmation) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("common.restart".localized) {
                showOnboardingTutorial = true
            }
        } message: {
            Text("alert.restart_onboarding.body".localized)
        }
        // v1.1.4 (2026-07): 온보딩 튜토리얼 opt-in 재생 (비차단 — 완료/닫기 시 스스로 dismiss)
        .fullScreenCover(isPresented: $showOnboardingTutorial) {
            WatchOnboardingView()
        }
        // v1.2 (2026-06 실사용 잔여): 보존 정리 확인 — 대상 개수·확보 용량 추정 표시
        .alert("alert.cleanup_synced.title".localized, isPresented: $showCleanupConfirmation) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("common.clean_up".localized, role: .destructive) {
                let result = DiveLogStore.shared.performRetentionCleanup()
                cleanupResult = result
                showCleanupResult = true
                #if os(watchOS)
                WKInterfaceDevice.current().play(result.recordCount > 0 ? .success : .failure)
                #endif
            }
        } message: {
            Text(String(format: "alert.cleanup_synced.body".localized,
                        cleanupPreview?.recordCount ?? 0,
                        Double(cleanupPreview?.estimatedBytes ?? 0) / 1_048_576.0))
        }
        // 정리 결과 안내 (설정 화면의 기존 alert 패턴과 일관)
        .alert("alert.cleanup_synced.done.title".localized, isPresented: $showCleanupResult) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            if let result = cleanupResult, result.recordCount > 0 {
                Text(String(format: "alert.cleanup_synced.done.body".localized,
                            result.recordCount,
                            Double(result.estimatedBytes) / 1_048_576.0))
            } else {
                Text("alert.cleanup_synced.failed.body".localized)
            }
        }
        // 정리 대상 없음
        .alert("alert.cleanup_synced.none.title".localized, isPresented: $showCleanupNothing) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text("alert.cleanup_synced.none.body".localized)
        }
    }

    // MARK: - Helpers

    #if DEBUG
    // 수영장 시험 훅 한 줄 — 아이콘은 켜져 있으면 주황(상태 술어), 꺼져 있으면 회색.
    private func depthTestToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Image(systemName: DepthTestHooks.cmLimitChipIcon)
                .font(.system(size: 12))
                .foregroundColor(isOn.wrappedValue ? DiveColors.figmaOrange : DiveColors.v5LabelGray)
            Text(title)
                .font(DiveTypography.Watch.unit)
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(DiveColors.figmaOrange)
        }
    }
    #endif

    @ViewBuilder
    private func settingsSection(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(DiveTypography.Watch.caption)
                .foregroundColor(DiveColors.v5LabelGray)
                .padding(.horizontal, DiveSpacing.sm)

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(white: 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .padding(.horizontal, 8)
    }

    /// 2.2 (오너 결정 §15): 스쿠버를 제공하지 않는 워치의 스쿠버 행 — 흐린 라벨 + 'Apple Watch Ultra 필요' 부제.
    ///   고를 수 없다(누르면 설명). 이미 스쿠버로 저장돼 있으면 체크 표시는 그대로 둔다(저장값을 숨기지 않는다).
    private func scubaUnavailableOptionRow(isSelected: Bool) -> some View {
        Button {
            showScubaUnavailableAlert = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(DiveMode.scuba.localizedName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)
                    Text("device.scuba_unavailable.card".localized)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DiveTypography.Watch.unit)
                        .foregroundColor(DiveColors.v5LabelGray)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("device.scuba_unavailable.card".localized))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func settingsOptionButton(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                    // v1.1.4 (2026-07 실기기 피드백): 장갑/젖은 손 조작성 — 텍스트·터치타깃 확대(13→14pt, vpad 6→10).
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DiveTypography.Watch.unit)
                        .foregroundColor(DiveColors.figmaCyan)
                        // v1.2 (2026-06 정밀): 체크마크는 장식이므로 VoiceOver에서 숨김(선택 상태는 .isSelected trait로 전달)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? DiveColors.figmaCyan.opacity(0.12) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // v1.2 (2026-06 정밀): 선택이 시각적(체크마크/배경)으로만 표시되어 VoiceOver가 선택 상태를 알리지 못함 → .isSelected trait 추가
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func settingsChipButton(label: String, isSelected: Bool, dangerLevel: ChipDangerLevel = .normal, action: @escaping () -> Void) -> some View {
        // v3.3: dangerLevel로 위험한 값은 주황색 표시
        let selectedBg: Color = dangerLevel == .warning ? DiveColors.figmaOrange : DiveColors.figmaCyan
        let border: Color = dangerLevel == .warning ? DiveColors.figmaOrange : DiveColors.figmaCyan

        return Button(action: action) {
            Text(label)
                // v1.1.4 (2026-07 실기기 피드백): 칩 터치타깃·텍스트 확대(12→13pt, vpad 5→9) — 장갑/젖은 손 조작성.
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(isSelected ? .black : (dangerLevel == .warning ? DiveColors.figmaOrange : .white))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? selectedBg : Color(white: 0.15))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? border : (dangerLevel == .warning ? DiveColors.figmaOrange.opacity(0.5) : Color(white: 0.25)), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // v1.2 (2026-06 정밀): 선택이 배경 채움으로만 표시되어 VoiceOver가 선택 상태를 알리지 못함 → .isSelected trait 추가
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func settingsRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Watch.unit)
                .foregroundColor(.white)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .black, design: .monospaced))
                .foregroundColor(DiveColors.figmaCyan)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Alarm Settings Detail

struct WatchAlarmSettingsView: View {
    @StateObject private var settingsManager = WatchSettingsManager.shared

    /// 목표 수심 스테퍼가 다루는 **표시 단위** 값. 저장은 항상 미터다.
    ///
    /// v2.0.1 (감사 3라운드): v2.0이 step을 10 ft로 바꿨지만 **기준점**은 그대로였다. 기본값 30 m는
    ///   98.4 ft이므로 ±10 ft로는 18/28/…/98/108 ft에만 착지하고 60·80·100 ft에는 어떤 조작으로도
    ///   닿지 않는다 — 고치려던 결함이 격자만 옮긴 채 남아 있었다. set에서 표시 단위 격자로 스냅해
    ///   '어디서 시작하든 정수 격자에 수렴'하게 만든다(아이폰 플래너의 표시 단위 바인딩과 같은 방식).
    private var targetDepthInDisplayUnit: Binding<Double> {
        Binding(
            get: {
                let meters = settingsManager.settings.targetDepth
                return settingsManager.settings.depthUnit == .feet
                    ? UnitConversion.depthInFeet(fromMeters: meters)
                    : meters
            },
            set: { newValue in
                if settingsManager.settings.depthUnit == .feet {
                    let snapped = (newValue / 10).rounded() * 10
                    settingsManager.settings.targetDepth =
                        min(max(UnitConversion.depthInMeters(fromFeet: snapped), 5), 40)
                } else {
                    settingsManager.settings.targetDepth = min(max(newValue, 5), 40)
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("settings.target_dive_time".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(DiveColors.v5LabelGray)
                    Stepper(
                        value: $settingsManager.settings.targetDiveTime,
                        in: 10...120,
                        step: 5
                    ) {
                        Text("\(settingsManager.settings.targetDiveTime)" + "unit.min_suffix".localized)
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(DiveColors.figmaCyan)
                            .monospacedDigit()
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("settings.target_depth".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(DiveColors.v5LabelGray)
                    // v2.0 (감사): 값은 미터로 저장되는데 step이 항상 5 m라 피트 사용자는
                    //   16 → 33 → 49 → 66 → 82 → 98 → 115 → 131 ft로만 뛰어 100 ft·60 ft 같은
                    //   실제로 쓰는 값에 어떤 조작으로도 착지할 수 없었다. iPhone은 v1.1.7에
                    //   같은 결함을 고쳤는데(SettingsView.swift:562) 워치 사본에 미러가 빠져 있었다.
                    //   워치는 화면이 좁아 스텝이 iPhone(1 ft)보다 굵다 — 10 ft로 칸 수를 metric(8칸)과 맞춘다.
                    Stepper(
                        value: targetDepthInDisplayUnit,
                        in: settingsManager.settings.depthUnit == .feet ? 17...131 : 5...40,
                        step: settingsManager.settings.depthUnit == .feet ? 10 : 5
                    ) {
                        Text(settingsManager.settings.depthUnit == .feet
                             ? String(format: "%.0fft", UnitConversion.depthInFeet(fromMeters: settingsManager.settings.targetDepth))
                             : String(format: "%.0fm", settingsManager.settings.targetDepth))
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(DiveColors.figmaCyan)
                            .monospacedDigit()
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("settings.min_temp_alert".localized)
                        .font(DiveTypography.Watch.label)
                        .foregroundColor(DiveColors.v5LabelGray)
                    // v2.0 (감사): 같은 이유 — 1 °C 스텝은 °F에서 32 → 34 → 36 → 37 → 39 → 41처럼
                    //   간격이 2·2·1·2로 들쭉날쭉해진다(1 °C = 1.8 °F에 %.0f 반올림이 겹친 결과).
                    //   °F 사용자는 2 °F씩 정확히 움직이도록 한다.
                    Stepper(
                        value: $settingsManager.settings.minTemperature,
                        in: 0...30,
                        step: settingsManager.settings.temperatureUnit == .fahrenheit
                            ? 2.0 * 5.0 / 9.0
                            : 1
                    ) {
                        Text(settingsManager.settings.temperatureUnit == .fahrenheit
                             ? String(format: "%.0f°F", UnitConversion.celsiusToFahrenheit(settingsManager.settings.minTemperature))
                             : String(format: "%.0f°C", settingsManager.settings.minTemperature))
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(DiveColors.figmaCyan)
                            .monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color.black)
        .navigationTitle("settings.alarm_settings".localized)
    }
}

#Preview {
    NavigationStack {
        WatchSettingsView()
    }
}

#endif
